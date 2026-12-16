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
//  Three rules move it down: repeated stalls, or one long one; frames being
//  dropped, which buffering can't fix; and, before either, a read-ahead that
//  keeps shrinking while less arrives than the stream needs — caught while
//  there is still picture in hand, so the switch is handed over rather than
//  cut over. Going up, where the speed check is on, a short check after a
//  clean minute and a quarter says how far the line can climb; without it a
//  long clean stretch climbs one rung blind. A rung that failed on the way up
//  is held off for five minutes, then ten, then twenty: long enough not to
//  spend the evening rediscovering it, short enough that a line that lurched
//  once isn't held at 480p for the rest of the film.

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
    private let sameStall: TimeInterval = 5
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
    /// How long a rung that failed that way is held off: longer each time.
    /// The climb is the one move nobody needs: three in one film were given
    /// up on the way, each with the line carrying two streams for most of a
    /// minute first (2026-12-11, from 300 s).
    private let holdTimes: [TimeInterval] = [600, 1200, 2400]
    /// The share of what a reading says a climb may be sized by, on top of
    /// `SpeedCheck.headroom`: while it is made the line carries the new
    /// stream beside the old, and it is what the line does for the rest of
    /// the film that counts. An opening and a step down still go by the
    /// headroom alone.
    private static let climbShare = 0.75
    private var holds = 0
    /// The best rung the climb may reach until `until`.
    private var hold: (index: Int, until: Date)?

    // The early step down: a read-ahead running out with the picture still
    // moving. Down by `drainBy` or more over at least `drainSettle`, less
    // arriving than `drainDeficit` of what the stream needs, and either
    // under `lowRunway` seconds or falling fast enough to be empty inside
    // `handOverRunway` — so a seek's thin buffer or a server that is merely
    // slow to start a segment doesn't count, and a line that falls off a
    // cliff is caught while a 40-second read-ahead still has enough picture
    // left to hand the switch over. Watching only under ten seconds, for
    // fifteen, a full buffer draining at nearly a second a second had gone
    // before the fifteen were up; one draining slowly on a line just short
    // of the stream was caught with three seconds left. Both were stalls.
    //
    // And a read-ahead that isn't falling but never gets off the floor:
    // under `lowRunway` for `lowStuck` straight, on a line without
    // `refillMargin` over what the stream needs to build it back up. A line
    // carrying the stream's own rate held one at four seconds for a minute,
    // and the next dip was a stall. One climbing back up isn't stuck.
    private let lowRunway: Double = 10
    private let drainBy: Double = 2
    private let drainSettle: TimeInterval = 5
    /// Longer for an engine whose new stream takes longer to line up: mpv's
    /// reader fetches a playlist's first two segments before the place, and
    /// on a 4 Mbps line a 480p stream took 15 s to be ready — asked for with
    /// ten seconds in hand, the picture stood for five (2026-12-11). Set as
    /// an engine becomes the one playing (`PlayerModel.configure`).
    var handOverRunway: TimeInterval = 20
    private let drainDeficit = 1.0
    /// How steeply the read-ahead must fall, in seconds a second, to be
    /// taken for a slow line when the engine has no reading of it. Above
    /// what a hovering read-ahead wanders by, and no more: a line carrying
    /// three quarters of the file falls a quarter of a second a second,
    /// and stalls all the same.
    private let blindFall = 0.15
    /// And how far down it must have come: clear of where a plain file's
    /// read-ahead hovers on a good line (ten to twelve seconds), and far
    /// enough into the fall that its newest seconds are all fall — caught
    /// at ten, half the window was still hovering and a 4 Mbps line was
    /// read as carrying 9.8.
    private let blindFloor: Double = 8
    /// And by how much of where it stood. A file's read-ahead is so many
    /// bytes, so a heavier file hovers lower — one of 22 Mbps around eight
    /// seconds, where the hover's own wander (a second or two, and as
    /// steep as half a second a second while it lasts) would pass for a
    /// fall by the two rules above.
    private let blindShare = 0.3
    /// What the last steady fall of the read-ahead showed the line carrying.
    private var fallShowed: (at: Date, bitsPerSecond: Double)?
    /// The read-ahead over the last `trailSpan` seconds of steady play.
    private var trail: [(at: Date, runway: Double)] = []
    private let trailSpan: TimeInterval = 6
    /// And over the last `longTrailSpan`, for how soon a read-ahead with
    /// readings of the line will be empty. Long enough that a hole of a few
    /// seconds in a good line, as steep as any fall while it lasts, is
    /// spread thin; short enough that a line gone for good shows at its
    /// full slope, which the fall averaged from when it began does not —
    /// a read-ahead that had eased down for a minute first read as half as
    /// steep as it was, and the step came with half the picture left it
    /// could have had (2026-12-11, Apple TV).
    private var longTrail: [(at: Date, runway: Double)] = []
    private let longTrailSpan: TimeInterval = 20
    private let longTrailSettle: TimeInterval = 15
    private let fallShowedFor: TimeInterval = 60
    private let lowStuck: TimeInterval = 20
    /// A read-ahead falls a second a second at most, twice that at double
    /// speed, give or take a segment's worth of rounding: past this it was
    /// thrown away rather than played.
    private let vanishRate: Double = 2.5
    private let vanishSlack: Double = 3
    private let refillMargin = 1.2
    private var drainSince: Date?
    /// What the line was carrying as the read-ahead ran down, worked out
    /// from how fast it fell, for sizing the step that follows. The
    /// engine's own readings come a segment at a time, and a segment of a
    /// big stream on a line that has just slowed takes most of the
    /// read-ahead to arrive: the step was sized by a figure from before the
    /// fall, went one rung down to a stream still twice what the line
    /// carried, and stalled again there (2026-12-10).
    private var drainShowed: Double?
    private var drainFrom: Double = 0
    private var lowSince: Date?
    private var lowFrom: Double = 0

    // The checked climb, where the speed check is on (`checks`). A clean
    // `checkAfter` asks for a check; one that finds no room waits longer
    // each time before asking again.
    private let checkAfter: TimeInterval = 75
    private let checkBackoff: [TimeInterval] = [120, 240, 480, 600]
    private var checks = false
    private var failedChecks = 0
    private var nextCheckAt = Date.distantPast
    /// The rung a check found room for, for `decide` to climb to.
    private var climbTarget: Int?
    /// The rung a check after a network change found the line can carry.
    private var downTarget: Int?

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
    /// The best rung Auto may be at: the transcode at the file's own size
    /// (`Quality.autoTop`). Nothing climbs past it to the original.
    private var top = 0
    /// What the top stream takes off the line where that is more than its
    /// rung says — a heavy file whose own picture is copied
    /// (`Quality.autoTopNeed`). Nothing climbs to the top on a line that
    /// can't carry it.
    private var topNeed: Int?
    private var streamStartedAt = Date.distantPast
    private var lastSwitchAt = Date.distantPast
    /// The last switch was the policy's own climb: a stall in its cooldown
    /// is the climb failing, not a new stream settling, and counts.
    private var lastSwitchWasClimb = false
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
    ///
    /// `checks` is whether the speed check may time the line before a climb
    /// — the player's `checksSpeed`.
    ///
    /// `chosen` is whether somebody picked this rung. A title Auto opened at
    /// what it measured is not owed the time a pick is given: a line that
    /// fell in the first minute and a half left the picture standing until
    /// that ran out (35 s, 2026-12-11).
    ///
    /// `top` is the bitrate of the best rung Auto may be at — see `top`.
    func begin(inherited: Bool, ceiling requested: Int?, powerCap capBitrate: Int?, untouched: Int = 0,
               top topBitrate: Int? = nil, topNeed: Int? = nil, checks: Bool = false, chosen: Bool = true) {
        let index = rungIndex(requested)
        powerCap = capBitrate.map(rungIndex)
        self.untouched = untouched
        top = topBitrate.map(rungIndex) ?? 0
        self.topNeed = topNeed
        self.checks = checks
        resetStream()
        // A title, or a rung, somebody chose starts the checks over; our own
        // switches keep what earlier checks found.
        if !inherited {
            resetChecks()
            lastSwitchWasClimb = false
        }
        streamStartedAt = clock()
        // A climb is on probation from when its stream is on screen: lined
        // up over a pause, that can be minutes after it was decided.
        if lastSwitchWasClimb, lastUpshiftAt != nil { lastUpshiftAt = streamStartedAt }
        lastSwitchAt = inherited ? streamStartedAt : .distantPast
        // A rung nobody chose is watched from the off; one that was chosen gets
        // long enough to prove itself first.
        manualUntil = inherited || !chosen ? .distantPast : streamStartedAt.addingTimeInterval(manualGrace)
        // Picking a quality by hand is the user redrawing the line the policy
        // climbs back to. Anything inherited keeps the line where it was, but
        // can't leave it below what's actually playing.
        ceiling = inherited ? min(ceiling, index) : index
    }

    /// Auto switched on over a stream at a rung picked by hand. The stream
    /// stays, and is the policy's from now: the rung is neither the top of
    /// what may be climbed to nor owed the time a pick is given to prove
    /// itself, and nothing found while it was held counts.
    func takeOver() {
        resetStream()
        resetChecks()
        ceiling = 0
        manualUntil = .distantPast
        lastUpshiftAt = nil
        lastSwitchWasClimb = false
    }

    func reset() {
        resetStream()
        resetChecks()
        ceiling = 0
        untouched = 0
        top = 0
        topNeed = nil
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
        drainSince = nil
        drainShowed = nil
        lowSince = nil
        climbTarget = nil
        downTarget = nil
    }

    private func resetChecks() {
        failedChecks = 0
        nextCheckAt = .distantPast
        hold = nil
        holds = 0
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
            || (now.timeIntervalSince(lastSwitchAt) < switchCooldown && !lastSwitchWasClimb)
            || now.timeIntervalSince(lastSeekAt) < seekGrace
    }

    // MARK: - Signals

    /// The player stopped the picture to refill its buffer.
    func noteStall() {
        let now = clock()
        stallStartedAt = now
        guard !settling else { return }
        stallTimes = stallTimes.filter { now.timeIntervalSince($0) < stallWindow }
        // One hiccup, reported twice: AVPlayer stops, starts for a frame or
        // two and stops again, and half a second's wait on a 12 Mbps line
        // counted as the two stalls that give the original up (2026-12-11).
        if let last = stallTimes.last, now.timeIntervalSince(last) < sameStall { return }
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
    /// `throughput` is what the line is carrying (`ThroughputEstimator`) and
    /// `needed` what the stream playing takes; with both, a read-ahead that
    /// keeps running down is caught before it runs out.
    func sample(position: Double, buffered: Double, paused: Bool, buffering: Bool, droppedFrames: Int?,
                throughput: Double? = nil, needed: Double? = nil, throughputIsFresh: Bool = true) {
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

        let runway = buffered - position
        noteRunway(runway, at: now, throughput: throughput, needed: needed,
                   blind: throughput == nil || !throughputIsFresh)

        // Health, for the climb back. Paused doesn't count: a buffer that fills
        // while nothing is playing says nothing about whether it can be kept
        // full.
        let healthy = !isPaused && !isBuffering && runway >= healthyRunway
        guard healthy else {
            healthySince = nil
            return
        }
        if healthySince == nil { healthySince = now }
        // With checks, the climb waits for one: see `wantsSpeedCheck`.
        if !checks, let since = healthySince, now.timeIntervalSince(since) >= upshiftAfter, !settling {
            healthySince = nil
            queueStepUp()
        }
    }

    /// The early step down — see `lowRunway`.
    private func noteRunway(_ runway: Double, at now: Date, throughput: Double?, needed: Double?,
                            blind: Bool = false) {
        guard !isPaused, !isBuffering, let needed, needed > 0 else {
            drainSince = nil
            lowSince = nil
            trail = []
            longTrail = []
            return
        }
        // Gone faster than it can be played: not a line falling behind but
        // the player letting go of what it held and fetching afresh, which
        // AVPlayer does with a plain file now and then. 25 s became 1 s
        // between two samples on a steady 12 Mbps line, and the original
        // was left for 480p (2026-12-11). Watched afresh from here; a real
        // shortage goes on to stall, which has its own rule.
        if let last = trail.last,
           last.runway - runway > now.timeIntervalSince(last.at) * vanishRate + vanishSlack {
            drainSince = nil
            lowSince = nil
            trail = []
            longTrail = []
        }
        trail.append((now, runway))
        longTrail.append((now, runway))
        longTrail.removeAll { now.timeIntervalSince($0.at) > longTrailSpan }
        trail.removeAll { now.timeIntervalSince($0.at) > trailSpan }
        if runway < lowRunway {
            // Climbing back off the floor is not stuck on it: watch afresh.
            if lowSince == nil || runway > lowFrom + drainBy {
                lowSince = now
                lowFrom = runway
            }
            if let since = lowSince, now.timeIntervalSince(since) >= lowStuck,
               let throughput, throughput < needed * refillMargin, !settling {
                lowSince = nil
                drainSince = nil
                stallTimes = []
                queueStepDown(reason: .drain)
                return
            }
        } else {
            lowSince = nil
        }
        guard let since = drainSince, runway <= drainFrom + 1 else {
            // Starting to fall, or filling again: watch from here.
            drainSince = now
            drainFrom = runway
            return
        }
        let elapsed = now.timeIntervalSince(since)
        let fell = drainFrom - runway
        // How fast it is falling now, over the last few seconds rather than
        // since it was last higher: a read-ahead that hovered at its
        // ceiling for a minute before the line went would otherwise have
        // its fall spread over the minute and read as gentle.
        var falling: Double?
        if let first = trail.first, case let span = now.timeIntervalSince(first.at), span >= drainSettle {
            falling = (first.runway - runway) / span
            // And over its newest half, the steeper of the two: the first
            // seconds of the window are often from before the line went,
            // and a fall read as gentler than it is sizes the step too
            // big (5 Mbps picked for a 4 Mbps line, 2026-12-11).
            if let mid = trail.first(where: { now.timeIntervalSince($0.at) <= trailSpan / 2 }),
               case let half = now.timeIntervalSince(mid.at), half >= trailSpan / 3 {
                falling = max(falling ?? 0, (mid.runway - runway) / half)
            }
        }
        guard elapsed >= drainSettle, fell >= drainBy else { return }
        // Only where there is nothing else to go by: with readings, a hole
        // of a few seconds in a good line falls just as steeply, and the
        // readings are what tell the two apart.
        let rate = blind ? max(falling ?? 0, fell / elapsed) : fell / elapsed
        // A steady fall says what the line is carrying whether or not the
        // engine does: kept a while, for sizing a step a stall then asks for.
        if blind { fallShowed = (now, needed * max(1 - rate, 0.05)) }
        guard !settling else { return }
        if !blind, let throughput, throughput < needed * drainDeficit {
            // The line's own readings say it is short. Fresh ones: a
            // reading kept from the stream before says nothing of this
            // one — two minutes after a climb from 480p to the file, what
            // the 480p stream had shown passed for the file's line being
            // short, and a full read-ahead resettling was taken for a
            // fall (stepped down with 66 s in hand, 2026-12-11).
        } else if blind {
            // No reading of the line to go by. A plain file is fetched in
            // one long request the engine reports nothing of: on a 15.6 Mbps
            // original the estimate stayed empty, the read-ahead (which sits
            // near eleven seconds for such a file on any line) ran out in
            // fifteen with this rule silent, and the stall's own step came
            // 33 s later, a rung at a time (2026-12-11). The fall is the
            // reading then, taken only when it is steep and already under
            // the floor — an engine easing off a full read-ahead on a good
            // line lets it fall too, but not to there.
            guard rate >= blindFall, runway < blindFloor, fell >= drainFrom * blindShare else { return }
        } else {
            return
        }
        var emptyRate = rate
        if let first = longTrail.first, case let span = now.timeIntervalSince(first.at), span >= longTrailSettle {
            emptyRate = max(rate, (first.runway - runway) / span)
        }
        let emptyIn = runway / emptyRate
        guard emptyIn < handOverRunway || runway < lowRunway else { return }
        drainSince = nil
        stallTimes = []
        // The fall is itself a reading of the line: a read-ahead losing
        // `fell` seconds in `elapsed` is being filled at that much less
        // than the stream takes.
        drainShowed = needed * max(1 - rate, 0.05)
        queueStepDown(reason: .drain)
    }

    // MARK: - Speed checks

    /// Whether the player should time the line now, to see how far it can
    /// climb: checks on, a clean `checkAfter`, past any wait a check that
    /// found no room left, and somewhere left to climb.
    func wantsSpeedCheck(currentBitrate: Int?) -> Bool {
        guard checks, let since = healthySince, !settling else { return false }
        let now = clock()
        guard now.timeIntervalSince(since) >= checkAfter, now >= nextCheckAt else { return false }
        return rungIndex(currentBitrate) > untouched && effectiveIndex(currentBitrate) > bestAllowed
    }

    /// The same, of a stream that is paused. The line is idle, so there is no
    /// better time to look, and a climb lined up now is made unseen once the
    /// picture moves again; but a paused picture shows nothing of how the
    /// line holds, so the stream must have played a while without a stall.
    func wantsPausedCheck(currentBitrate: Int?) -> Bool {
        let now = clock()
        guard checks, !settling, stallStartedAt == nil, now >= nextCheckAt,
              now.timeIntervalSince(streamStartedAt) >= checkAfter,
              stallTimes.allSatisfy({ now.timeIntervalSince($0) >= checkAfter }) else { return false }
        return rungIndex(currentBitrate) > untouched && effectiveIndex(currentBitrate) > bestAllowed
    }

    /// The best rung the line may climb to: the ceiling, or the device's
    /// cap or a held-off rung where either is lower.
    private var bestAllowed: Int {
        var best = max(ceiling, top, powerCap ?? 0)
        if let hold, clock() < hold.until { best = max(best, hold.index) }
        return best
    }

    /// The rung `bitsPerSecond` carries, no better than the line allows.
    /// Anything that sends the file untouched is read as the best allowed.
    private func target(for bitsPerSecond: Double, climbing: Bool = false) -> Int {
        let bitsPerSecond = climbing ? bitsPerSecond * Self.climbShare : bitsPerSecond
        let fit = max(rungIndex(Quality.fitting(bitsPerSecond, source: nil)), bestAllowed)
        let goal = fit <= untouched ? bestAllowed : fit
        return carries(goal, bitsPerSecond) ? goal : min(goal + 1, lowest)
    }

    /// Whether a line of `bitsPerSecond` carries the stream at `index`: only
    /// ever in doubt at a top that takes more than its rung. No reading is
    /// no doubt — a blind climb is blind.
    private func carries(_ index: Int, _ bitsPerSecond: Double?) -> Bool {
        guard index == top, let need = topNeed, let bitsPerSecond else { return true }
        return bitsPerSecond * SpeedCheck.headroom >= Double(need)
    }

    /// What a speed check found. Queues a climb when there is room for one
    /// and returns true. `free` marks a reading that cost nothing — what the
    /// stream itself showed — which may save a check but never counts as a
    /// failed one. `afterNetworkChange` lets a line that can no longer carry
    /// the stream step straight down to what it can. `measured` is what the
    /// check itself read, where `bitsPerSecond` was held below it by slower
    /// readings from earlier.
    @discardableResult
    func noteCheck(_ bitsPerSecond: Double, currentBitrate: Int?, free: Bool = false,
                   afterNetworkChange: Bool = false, measured: Double? = nil) -> Bool {
        let index = effectiveIndex(currentBitrate)
        let goal = target(for: bitsPerSecond)
        let climb = target(for: bitsPerSecond, climbing: true)
        if climb < index, rungIndex(currentBitrate) > untouched, afterNetworkChange || !settling {
            climbTarget = climb
            failedChecks = 0
            nextCheckAt = .distantPast
            queueStepUp()
            return true
        }
        if afterNetworkChange, goal > index {
            downTarget = goal
            urgentDown = true
            queueStepDown(reason: .network)
            return true
        }
        guard !free else { return false }
        // The check itself found room and only an earlier slow spell said
        // no: ask again soon, so the climb comes when that spell is
        // forgotten and not a long wait after it. Room for a climb, with its
        // share: a reading short of that would be refused every time.
        if let measured, target(for: measured, climbing: true) < index {
            nextCheckAt = clock().addingTimeInterval(checkBackoff[0])
            return false
        }
        // No room: wait longer before asking again.
        let wait = checkBackoff[min(failedChecks, checkBackoff.count - 1)]
        failedChecks += 1
        nextCheckAt = clock().addingTimeInterval(wait)
        return false
    }

    /// The player couldn't line up the stream a climb asked for before its
    /// hand-over gave up, and stayed where it was: the line fell as the
    /// climb began. Held off like a climb that stalled.
    func noteClimbFailed(currentBitrate: Int?) {
        holdClimb(at: effectiveIndex(currentBitrate))
        lastUpshiftAt = nil
        lastSwitchWasClimb = false
    }

    /// A climb given up for something the viewer asked for: nothing was
    /// learnt about the line.
    /// A move that was never made because the server couldn't be asked for
    /// it. Nothing has changed, so nothing is settling: what asked for a
    /// step down may ask again as soon as it next sees cause.
    func noteMoveNotMade(wasDown: Bool) {
        guard wasDown else { return noteClimbAbandoned() }
        lastSwitchAt = .distantPast
    }

    func noteClimbAbandoned() {
        lastUpshiftAt = nil
        lastSwitchWasClimb = false
    }

    private func holdClimb(at index: Int) {
        hold = (index, clock().addingTimeInterval(holdTimes[min(holds, holdTimes.count - 1)]))
        holds += 1
    }

    /// The check couldn't run — no answer from the server. This stream
    /// climbs the old way, blind after a long clean stretch.
    func noteCheckUnavailable() {
        checks = false
    }

    /// The device moved to another network: nothing learnt on the old one
    /// holds, and the checks start over.
    func noteNetworkChanged() {
        resetChecks()
        healthySince = nil
        drainSince = nil
        lowSince = nil
    }

    // MARK: - Decisions

    private enum DropReason { case stall, drops, drain, network }

    /// `fallShowed` while it is still news.
    private var recentFall: Double? {
        guard let fallShowed, clock().timeIntervalSince(fallShowed.at) < fallShowedFor else { return nil }
        return fallShowed.bitsPerSecond
    }

    private var lastReason: DropReason = .stall
    private var lastReasonWasDrop: Bool { lastReason == .drops }
    private var wantDown = false
    private var wantUp = false

    private func queueStepDown(reason: DropReason) {
        wantDown = true
        wantUp = false
        lastReason = reason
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
                lastSwitchWasClimb = false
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
            if let checked = downTarget {
                downTarget = nil
                next = max(next, checked)
            } else if !lastReasonWasDrop,
                      let speed = [measured(), lastReason == .drain ? drainShowed : nil, recentFall].compactMap({ $0 }).min() {
                let fit = rungIndex(Quality.fitting(speed, source: nil))
                if fit > next { next = fit }
                sizedBy = speed
            }
            drainShowed = nil
            next = min(next, lowest)
            // A stall straight after climbing means that rung is beyond this
            // connection. Hold the climb here, longer each time, so the
            // policy doesn't spend the evening rediscovering it every five
            // minutes — but not for good: a line that lurched once may not
            // lurch again.
            if let up = lastUpshiftAt, clock().timeIntervalSince(up) < upshiftProbation {
                holdClimb(at: next)
            }
            lastUpshiftAt = nil
            lastSwitchAt = clock()
            lastSwitchWasClimb = false
            // A line that just fell is a different line: the waits that
            // checks at the old rung earned don't hold, or a lurch down left
            // it ten minutes at 480p after the line came back.
            failedChecks = 0
            nextCheckAt = .distantPast
            let label = Quality.choices[next].label
            let message: String
            let reason: String
            switch lastReason {
            case .drops:
                message = "Playback can't keep up — switching to \(label)"
                reason = "Playback couldn't keep up"
            case .stall:
                message = "Buffering — switching to \(label)"
                reason = "Connection slowed"
            case .drain:
                message = "Connection slowing — switching to \(label)"
                reason = "Connection slowed"
            case .network:
                message = "Network changed — switching to \(label)"
                reason = "Network changed"
            }
            return Decision(
                bitrate: Quality.choices[next].maxBitrate,
                message: message,
                isDrop: true,
                reason: reason,
                throughput: sizedBy
            )
        }

        if wantUp {
            wantUp = false
            let checked = climbTarget
            climbTarget = nil
            // Already the original file: there is nothing better to climb to.
            guard rungIndex(currentBitrate) > untouched else { return nil }
            // A check says how far; blind, one rung.
            var next = checked ?? index - 1
            // Every rung from here up is the original, so climb straight to
            // the best of them the line allows rather than one at a time.
            if next <= untouched { next = bestAllowed }
            if checked == nil, !carries(next, measured()) { next += 1 }
            guard next < index, next >= bestAllowed, next >= 0,
                  checked != nil || !settling else { return nil }
            lastUpshiftAt = clock()
            lastSwitchAt = clock()
            lastSwitchWasClimb = true
            // The climb takes some seconds to make, with the old stream
            // still playing and this policy still its judge: no check is
            // wanted until the new stream has had its own clean stretch.
            // Without this the next tick's reading asked for the same
            // climb again, and again — 48 times in one twelve-second
            // hand-over on the Apple TV (2026-12-10).
            nextCheckAt = clock().addingTimeInterval(checkAfter)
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
