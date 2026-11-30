//  Adaptive quality: move the stream down a rung when the connection or the
//  device stops keeping up, and back up when it recovers.
//
//  A direct port of adaptive.ts. The signals it watches are different — mpv
//  reported cache stalls and dropped frames over an IPC socket, AVFoundation
//  through `AVPlayerItemAccessLog` and the buffer-empty flag — but the policy
//  is the same one, thresholds included. The engine behind the player reads
//  those signals now and hands them in through `sample`, so nothing here is
//  tied to a particular one.
//
//  It only ever reacts to what has already gone wrong: no probing, no
//  prediction. Two rules move it down (repeated stalls, or one long one; and
//  frames being dropped, which buffering can't fix), one rule moves it back up
//  (a long clean stretch with a healthy read-ahead), and a rung that failed on
//  the way up is never tried again for the rest of the session.

import Foundation

@MainActor
final class AdaptiveQuality {
    struct Decision: Sendable {
        var bitrate: Int?
        var message: String
        var isDrop: Bool
        /// The cause in a few words, for the badge that announces a move.
        var reason: String
        /// The connection speed a stall step-down was sized by, for the
        /// next episode to remember.
        var throughput: Double? = nil
    }

    /// Quality.choices runs best-first: index 0 is direct play, the last entry
    /// is the smallest stream on offer. "Down" is therefore a higher index.
    private var lowest: Int { Quality.choices.count - 1 }

    /// Stalls this close together mean the stream, not a blip.
    private let stallWindow: TimeInterval = 60
    private let stallsToDrop = 2
    /// One stall this long is damning on its own — nobody waits it out twice.
    private let longStall: TimeInterval = 8
    /// Every stream buffers as it opens; that isn't evidence of anything.
    private let startupGrace: TimeInterval = 15
    /// After a switch of our own, say nothing until the new stream has settled.
    private let switchCooldown: TimeInterval = 45
    /// A rung the user picked by hand is left alone for this long.
    ///
    /// Switching quality makes the server open a fresh transcode and seek it to
    /// the current position, and the first stretch of one is rough however good
    /// the connection is. Judged on that, a deliberate move up the ladder was
    /// condemned almost immediately and walked back down — which is not
    /// adapting to the connection, it is overruling the person watching.
    private let manualGrace: TimeInterval = 90
    /// A seek empties the buffer, so the stall that follows is our own doing.
    /// Counted from the seek, and again from the moment the picture comes back
    /// after it: the buffer is still thin for a while once it does.
    private let seekGrace: TimeInterval = 12
    /// The refill a seek causes is not judged as a long stall unless it goes
    /// on this long. Skipping faster than the stream can buffer is ordinary
    /// use, and on a transcode every jump outside the buffer waits for the
    /// server to restart the encode at the new spot. The grace above only
    /// covered when such a stall *began*; it was then timed from its start,
    /// and as the grace ran out the same refill was read as an eight-second
    /// stall and the quality dropped.
    private let seekRefillLimit: TimeInterval = 30
    /// Position running this far ahead of the clock between two samples is a
    /// jump. Measured against elapsed time rather than as a bare delta: a
    /// stalled stream stands still while the clock moves, and that must not read
    /// as a seek — it's the very thing being watched for.
    private let seekJump: Double = 5
    /// Dropped frames are counted per window rather than in total: a handful
    /// over an hour is normal, the same number in twenty seconds is a slideshow.
    private let dropWindow: TimeInterval = 20
    private let dropsToDrop = 120
    /// Read-ahead that counts as comfortable, in seconds of video.
    private let healthyRunway: Double = 12
    /// How long it has to stay comfortable before trying a better rung.
    private let upshiftAfter: TimeInterval = 5 * 60
    /// A stall this soon after moving up means the rung is out of reach.
    private let upshiftProbation: TimeInterval = 90

    /// Best rung the policy may climb back to — the one the user actually asked
    /// for, lowered permanently when a climb turns out to be beyond the line.
    private var ceiling = 0
    /// The rung the device itself can afford right now, as an index into the
    /// ladder — see `notePower`. Nil when it can afford any of them.
    private var powerCap: Int?
    /// The smallest rung that still sends this stream's file untouched — see
    /// `Quality.untouchedRung`. Anything from direct play down to it is the
    /// same stream, so it is read as this rung.
    private var untouched = 0
    private var streamStartedAt = Date.distantPast
    private var lastSwitchAt = Date.distantPast
    /// While this is in the future, the rung playing was chosen by hand and the
    /// policy keeps out of it.
    private var manualUntil = Date.distantPast
    private var lastSeekAt = Date.distantPast
    private var lastUpshiftAt: Date?
    private var lastPosition: Double = 0
    private var lastSampleAt: Date?
    private var stallTimes: [Date] = []
    private var stallSince: Date?
    private var healthySince: Date?
    private var dropSample: (at: Date, frames: Int)?
    /// A stream this policy stepped down to that still has no picture after
    /// this long is itself too big for the connection: the step was one rung
    /// and the line needed three. Waiting it out was two minutes of black.
    private let slowOpening: TimeInterval = 25
    /// Said so once for this stream, and the step it asks for skips the
    /// cooldown the policy's own switch started.
    private var slowOpeningNoted = false
    private var urgentDown = false
    /// Said "this is as low as it goes" once for this stream.
    private var floorNoted = false
    private var pendingDecision: Decision?

    private var isPaused = false
    private var isBuffering = false
    /// When the stall the player last reported began, until it ends.
    private var stallStartedAt: Date?

    /// The time, for tests to move along.
    var clock: () -> Date = { Date() }

    /// A stall that began this soon after a seek — or was under way when one
    /// came — is the seek's refill rather than the connection.
    private func isSeekRefill(startedAt start: Date) -> Bool {
        start < lastSeekAt.addingTimeInterval(seekGrace)
    }

    /// How long a stall that began at `start` has to run to count on its own.
    private func longStallLimit(startedAt start: Date) -> TimeInterval {
        isSeekRefill(startedAt: start) ? seekRefillLimit : longStall
    }

    // MARK: - Lifecycle

    /// A new stream started. `inherited` marks one whose bitrate carried over
    /// from the last rather than being chosen; only our own switches earn the
    /// cooldown, because a user who just picked a quality shouldn't wait 45
    /// seconds for the policy to start watching it.
    ///
    /// `powerCap` is the rung the device can afford as the stream opens — see
    /// `powerRung`. It used to be learnt only from the notification that the
    /// device's state had *changed*, so a phone already in Low Power Mode when
    /// playback began had no cap here at all: every five minutes the policy
    /// climbed towards the ceiling, the start capped the climb straight back
    /// to the rung that was playing, and the same stream was torn down and
    /// reopened for nothing.
    func begin(inherited: Bool, ceiling requested: Int?, powerCap capBitrate: Int?, untouched: Int = 0) {
        let index = rungIndex(requested)
        powerCap = capBitrate.map(rungIndex)
        self.untouched = untouched
        resetStream()
        streamStartedAt = clock()
        lastSwitchAt = inherited ? streamStartedAt : .distantPast
        // A rung nobody chose is watched from the off; one that was chosen gets
        // long enough to prove itself first.
        manualUntil = inherited ? .distantPast : streamStartedAt.addingTimeInterval(manualGrace)
        // Picking a quality by hand is the user redrawing the line the policy
        // climbs back to. Anything inherited keeps the line where it was, but
        // can't leave it below what's actually playing.
        ceiling = inherited ? min(ceiling, index) : index
    }

    func reset() {
        resetStream()
        ceiling = 0
        untouched = 0
        lastUpshiftAt = nil
        manualUntil = .distantPast
    }

    // MARK: - The device

    /// The rungs a device in this state is held to. Decoding and drawing a
    /// 4K stream is what heats a phone up, and the thermal manager answers by
    /// throttling the clocks — which is when frames start being dropped. The
    /// policy already catches that, a minute late and after the slideshow.
    /// Easing off at the warning instead keeps the picture smooth and the
    /// phone cooler, and the usual climb brings it back once things settle.
    ///
    /// Low Power Mode is the person asking for the battery to last; a 1080p
    /// stream at a third of the bits is a fair reading of that.
    static func powerRung(thermal: ProcessInfo.ThermalState, lowPower: Bool) -> Int? {
        var cap: Int?
        if lowPower { cap = 10_000_000 }
        switch thermal {
        case .serious: cap = min(cap ?? .max, 10_000_000)
        case .critical: cap = min(cap ?? .max, 5_000_000)
        default: break
        }
        return cap
    }

    /// The device's state changed. True when the stream playing is now above
    /// what it can afford and `decide` has a step down ready — a change the
    /// caller is expected to act on at once rather than at the next tick.
    func notePower(thermal: ProcessInfo.ThermalState, lowPower: Bool, currentBitrate: Int?) -> Bool {
        let cap = Self.powerRung(thermal: thermal, lowPower: lowPower).flatMap(rungIndex)
        powerCap = cap
        guard let cap, effectiveIndex(currentBitrate) < cap else { return false }
        powerReason = lowPower && thermal != .serious && thermal != .critical ? .lowPower : .heat
        wantPowerDrop = true
        return true
    }

    private enum PowerReason { case heat, lowPower }
    private var powerReason: PowerReason = .heat
    private var wantPowerDrop = false

    /// The stream is finally playing. The opening hold — fetching the playlist,
    /// waiting for a transcode to reach the position it was seeked to — can run
    /// to tens of seconds, and none of it says anything about whether this rung
    /// can be sustained, so the startup grace is measured from here.
    func noteOpened() {
        streamStartedAt = clock()
        stallTimes = []
        stallSince = nil
        dropSample = nil
        wantDown = false
        wantUp = false
    }

    /// Everything that belongs to one stream rather than to the session.
    private func resetStream() {
        stallTimes = []
        stallSince = nil
        stallStartedAt = nil
        healthySince = nil
        dropSample = nil
        lastPosition = 0
        lastSampleAt = nil
        lastSeekAt = .distantPast
        floorNoted = false
        slowOpeningNoted = false
        urgentDown = false
        pendingDecision = nil
    }

    /// A bitrate that isn't one of ours — a rung from an older build, one
    /// synced from a device on another version — is read as the rung that
    /// `Quality.snapped` would turn it into. Read as direct play, as it was, a
    /// "step down" from 7 Mbps asked for 36.
    private func rungIndex(_ bitrate: Int?) -> Int {
        let rung = Quality.snapped(bitrate)
        return Quality.choices.firstIndex { $0.maxBitrate == rung } ?? 0
    }

    /// Where the stream playing actually sits: any rung that sends the file
    /// untouched is the same stream as the smallest of them.
    private func effectiveIndex(_ bitrate: Int?) -> Int {
        max(rungIndex(bitrate), untouched)
    }

    /// True while anything recent would make a stall someone else's fault.
    private var settling: Bool {
        let now = clock()
        return now < manualUntil
            || now.timeIntervalSince(streamStartedAt) < startupGrace
            || now.timeIntervalSince(lastSwitchAt) < switchCooldown
            || now.timeIntervalSince(lastSeekAt) < seekGrace
    }

    // MARK: - Signals

    /// The player stopped the picture to refill its buffer.
    func noteStall() {
        let now = clock()
        stallStartedAt = now
        guard !settling else { return }
        stallTimes = stallTimes.filter { now.timeIntervalSince($0) < stallWindow }
        stallTimes.append(now)
        if stallTimes.count >= stallsToDrop {
            stallTimes = []
            queueStepDown(reason: .stall)
        }
    }

    func noteSeek() {
        lastSeekAt = clock()
    }

    /// The stall reported by `noteStall` is over. One a seek caused starts the
    /// seek's grace again from here, so the thin buffer just after it isn't
    /// held against the stream either.
    func noteStallEnded() {
        if let start = stallStartedAt, isSeekRefill(startedAt: start) { lastSeekAt = clock() }
        stallStartedAt = nil
    }

    /// A stall counted by `noteStall` is still going, `seconds` into it. Called
    /// by the player on a timer of its own: a stalled stream's clock stops, and
    /// `sample` stops with it, so the long-stall rule there could never fire
    /// for the stall that needed it most. Returns whether a step down is now
    /// queued for `decide`.
    func noteStillStalled(for seconds: TimeInterval) -> Bool {
        let start = clock().addingTimeInterval(-seconds)
        guard seconds >= longStallLimit(startedAt: start), !settling else { return false }
        stallSince = nil
        stallTimes = []
        queueStepDown(reason: .stall)
        return true
    }

    /// The stream the policy last stepped down to has been opening for
    /// `seconds` with no picture yet. Returns whether a further step down is
    /// now queued for `decide` — once per stream, and without waiting out
    /// the cooldown, which exists to let a new stream settle and has nothing
    /// to say about one that can't even start.
    func noteSlowOpening(for seconds: TimeInterval) -> Bool {
        guard seconds >= slowOpening, !slowOpeningNoted else { return false }
        slowOpeningNoted = true
        urgentDown = true
        queueStepDown(reason: .stall)
        return true
    }

    /// One sample of the player's state, taken on every time tick. `paused`
    /// is the model's own intent, as distinct from a stall; `buffering` is
    /// the engine waiting on the network; `droppedFrames` is the running
    /// total the engine reports, or nil where it can't measure it.
    func sample(position: Double, buffered: Double, paused: Bool, buffering: Bool, droppedFrames: Int?) {
        let now = clock()
        isPaused = paused
        isBuffering = buffering

        // Seeks, spotted rather than reported: forward, the picture outruns the
        // clock; backward, it goes somewhere no amount of waiting takes it.
        // Everything in between — paused, stalled, playing — is not a seek.
        if let last = lastSampleAt {
            let elapsed = now.timeIntervalSince(last)
            let moved = position - lastPosition
            if moved - elapsed > seekJump || moved < -1 { lastSeekAt = now }
        }
        lastPosition = position
        lastSampleAt = now

        // A single stall that never ends counts on its own — waiting for a
        // second one means waiting for this one to finish, and it may not.
        if isBuffering, !isPaused {
            if stallSince == nil {
                stallSince = now
            } else if let since = stallSince, now.timeIntervalSince(since) >= longStallLimit(startedAt: since), !settling {
                stallSince = nil
                stallTimes = []
                queueStepDown(reason: .stall)
            }
        } else {
            stallSince = nil
        }

        // Frames given up on. Sampled as a rate: this is the device failing to
        // decode what it's been sent, which a smaller stream fixes and a bigger
        // buffer does not. The engine reports a running total; the delta over
        // a window is what matters.
        if !isPaused, let frames = droppedFrames, frames >= 0 {
            if dropSample == nil {
                dropSample = (now, frames)
            } else if let sample = dropSample, now.timeIntervalSince(sample.at) >= dropWindow {
                let delta = frames - sample.frames
                dropSample = (now, frames)
                if delta >= dropsToDrop, !settling { queueStepDown(reason: .drops) }
            }
        }

        // Health, for the climb back. Paused doesn't count: a buffer that fills
        // while nothing is playing says nothing about whether it can be kept
        // full.
        let runway = buffered - position
        let healthy = !isPaused && !isBuffering && runway >= healthyRunway
        guard healthy else {
            healthySince = nil
            return
        }
        if healthySince == nil { healthySince = now }
        if let since = healthySince, now.timeIntervalSince(since) >= upshiftAfter, !settling {
            healthySince = nil
            queueStepUp()
        }
    }

    // MARK: - Decisions

    private enum DropReason { case stall, drops }

    private var lastReasonWasDrop = false
    private var wantDown = false
    private var wantUp = false

    private func queueStepDown(reason: DropReason) {
        wantDown = true
        wantUp = false
        lastReasonWasDrop = reason == .drops
    }

    private func queueStepUp() {
        wantUp = true
        wantDown = false
    }

    /// The move the policy wants to make, or nil. Returns at most one decision
    /// per event, and starts the cooldown as it hands it over — the caller is
    /// expected to act on it.
    ///
    /// `measured` is the connection's speed where the speed check is on and
    /// knows it. A stall then steps straight down to the rung that speed
    /// carries rather than one at a time: at 3 Mbps the original went to
    /// 720p, took over a minute to show a picture, and stalled on to 480p.
    /// Read only for that step — it is asked for on every tick.
    func decide(currentBitrate: Int?, measured: @autoclosure () -> Double? = nil) -> Decision? {
        let index = effectiveIndex(currentBitrate)

        // The device's own limit comes first and waits for nothing — not the
        // startup grace, not a rung picked by hand. A phone at its thermal
        // limit is going to drop frames whatever anyone chose.
        if wantPowerDrop {
            wantPowerDrop = false
            if let cap = powerCap, index < cap {
                lastSwitchAt = clock()
                lastUpshiftAt = nil
                let label = Quality.choices[cap].label
                return Decision(
                    bitrate: Quality.choices[cap].maxBitrate,
                    message: powerReason == .heat
                        ? "This device is running hot — easing to \(label)"
                        : "Low Power Mode — easing to \(label)",
                    isDrop: true,
                    reason: powerReason == .heat ? "Device running hot" : "Low Power Mode"
                )
            }
        }

        if wantDown {
            wantDown = false
            let urgent = urgentDown
            urgentDown = false
            guard urgent || !settling else { return nil }
            guard index < lowest else {
                // Nothing left to give. Say so once — a picture that keeps
                // stopping with no explanation reads as a broken app rather
                // than a struggling network.
                guard !floorNoted else { return nil }
                floorNoted = true
                return Decision(
                    bitrate: currentBitrate,
                    message: "Still struggling at \(Quality.choices[index].label) — the network or the server is the limit",
                    isDrop: true,
                    reason: "Lowest quality"
                )
            }
            var next = index + 1
            var sizedBy: Double?
            if !lastReasonWasDrop, let speed = measured() {
                let fit = rungIndex(Quality.fitting(speed, source: nil))
                if fit > next { next = fit }
                sizedBy = speed
            }
            // A stall straight after climbing means that rung is beyond this
            // connection. Pin the ceiling here so the policy doesn't spend the
            // evening rediscovering it every five minutes.
            if let up = lastUpshiftAt, clock().timeIntervalSince(up) < upshiftProbation {
                ceiling = next
            }
            lastUpshiftAt = nil
            lastSwitchAt = clock()
            let label = Quality.choices[next].label
            return Decision(
                bitrate: Quality.choices[next].maxBitrate,
                message: lastReasonWasDrop
                    ? "Playback can't keep up — switching to \(label)"
                    : "Buffering — switching to \(label)",
                isDrop: true,
                reason: lastReasonWasDrop ? "Playback couldn't keep up" : "Connection slowed",
                throughput: sizedBy
            )
        }

        if wantUp {
            wantUp = false
            // Already the original file: there is nothing better to climb to.
            guard rungIndex(currentBitrate) > untouched else { return nil }
            var next = index - 1
            // Every rung from here up is the original, so climb straight to
            // the best of them the line allows rather than one at a time.
            if next <= untouched { next = max(ceiling, powerCap ?? 0) }
            guard next < index, next >= ceiling, next >= (powerCap ?? 0), next >= 0, !settling else { return nil }
            lastUpshiftAt = clock()
            lastSwitchAt = clock()
            return Decision(
                bitrate: Quality.choices[next].maxBitrate,
                message: "Connection looks steady — back to \(Quality.choices[next].label)",
                isDrop: false,
                reason: "Connection improved"
            )
        }

        return nil
    }
}

// MARK: - The power source

#if os(macOS)
import IOKit.ps
#endif

/// Whether the machine is running on its battery — a Mac's question; a phone
/// always is and an Apple TV never. `changed` is posted on the main queue
/// when a Mac is plugged in or unplugged, for the mpv engine's render profile.
enum PowerSource {
    static let changed = Notification.Name("aquarium.powerSource.changed")

    static var onBattery: Bool {
        #if os(macOS)
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        else { return false }
        return type == kIOPSBatteryPowerValue
        #elseif os(tvOS)
        return false
        #else
        return true
        #endif
    }

    #if os(macOS)
    private nonisolated(unsafe) static var source: CFRunLoopSource?

    /// Start posting `changed`. Idempotent.
    @MainActor
    static func startObserving() {
        guard source == nil else { return }
        let callback: IOPowerSourceCallbackType = { _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: PowerSource.changed, object: nil) }
        }
        guard let made = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), made, .commonModes)
        source = made
    }
    #endif
}
