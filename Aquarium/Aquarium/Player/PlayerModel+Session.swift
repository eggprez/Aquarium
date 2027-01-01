//  The audio session, the route coming and going, and the app's lifecycle —
//  the parts of the model that are about the device rather than about
//  Jellyfin. Split out of `PlayerModel` so its one AVFoundation import is for
//  `AVAudioSession` only, which is one of the uses allowed outside `Engine/`.
//
//  Turning a television off while something is playing takes the audio route
//  with it: HDMI is the only output an Apple TV has, and when the set sleeps
//  the route disappears and the session is deactivated out from under us.
//  Waking the set brings the picture straight back; the sound does not,
//  because an interrupted session stays inactive until somebody activates it
//  again. These notifications are the ways the route can be lost, and each is
//  answered by putting the session back and asking the engine to rebuild its
//  audio against the route that now exists.

import Foundation
import OSLog
import QuartzCore

#if os(iOS) || os(tvOS)
import AVFoundation
#endif
#if os(tvOS)
import AVKit
#endif
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

extension PlayerModel {
    func configureAudioSession(activate: Bool = true) {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        // .moviePlayback keeps dialogue intelligible on a phone speaker and is
        // what lets AirPlay and the lock-screen transport work at all.
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        audioSessionConfigured = true
        if activate { activateAudioSession() }
        #endif
    }

    /// Every start of playback comes through here, so a title started before
    /// the first frame's deferred setup has run — from Siri, say — still
    /// gets the category before the session goes active.
    func reactivateAudioSession() {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        guard audioSessionConfigured, !Self.sessionNeedsVideoCategory(
            category: session.category, mode: session.mode, policy: session.routeSharingPolicy) else {
            configureAudioSession(activate: true)
            return
        }
        activateAudioSession()
        #endif
    }

    #if os(iOS) || os(tvOS)
    /// One at a time, in the order asked.
    nonisolated private static let sessionQueue = DispatchQueue(label: "aquarium.audio-session", qos: .userInitiated)

    /// Make the session active, off the main thread where the engine allows.
    ///
    /// `setActive` waits on the system's media server, and the first one of
    /// a launch can take most of a second. On the main thread that is a
    /// second in which the window can't turn and touches die, just as the
    /// player opens (a Duo held sideways, stuck upright, 2026-12-19).
    private func activateAudioSession() {
        if Self.activatesSessionOffMain(engine?.kind) {
            Self.sessionQueue.async { try? AVAudioSession.sharedInstance().setActive(true) }
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
    }

    /// AVPlayer makes the session active itself before it plays, so nothing
    /// is lost by not waiting. mpv's audio unit must not start into a
    /// session that isn't active yet, so for mpv it is waited for.
    nonisolated static func activatesSessionOffMain(_ kind: PlaybackEngineKind?) -> Bool {
        #if os(iOS)
        kind == .apple
        #else
        false
        #endif
    }
    #endif

    #if os(iOS) || os(tvOS)
    /// Whether the session is no longer the one a video wants. Music takes
    /// it for long-form audio (`MusicPlayer.activateSession`), which sends
    /// AirPlay sound only; the category was set once here and never again,
    /// so a film started after a song kept the song's session.
    nonisolated static func sessionNeedsVideoCategory(
        category: AVAudioSession.Category, mode: AVAudioSession.Mode, policy: AVAudioSession.RouteSharingPolicy
    ) -> Bool {
        category != .playback || mode != .moviePlayback || policy != .default
    }
    #endif

    /// Put the session back and give the engine a reason to rebuild its audio.
    func recoverAudio(rebuildingComposition: Bool = false) {
        #if os(iOS) || os(tvOS)
        guard isActive else { return }
        noteSoundOutput("restarting the sound")
        try? AVAudioSession.sharedInstance().setActive(true)
        audioWasInterrupted = false
        // A composition has no audible selection group to re-select in, so
        // the only way to repair a dead audio tap on one is to build the
        // stream again — which is what reopening at the current position does.
        if rebuildingComposition, audioDelayIsApplied {
            rebuildForAudioDelay()
            return
        }
        Task { await engine?.rebuildAudio() }
        #endif
    }

    #if os(iOS) || os(tvOS)
    /// Where the sound is going and how late it gets there, for the log: the
    /// picture is held back by exactly this, so when the two come apart it is
    /// the first thing to look at. The kind of output only, never its name,
    /// which has its owner's in it.
    func noteSoundOutput(_ why: String) {
        guard isActive else { return }
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map {
            "\($0.portType.rawValue)\($0.isSpatialAudioEnabled ? ", spatial" : "")"
        }.joined(separator: " + ")
        Self.log.notice("sound: \(why, privacy: .public) at \(self.position, format: .fixed(precision: 1), privacy: .public); to \(outputs, privacy: .public), \(Int((session.outputLatency * 1000).rounded()), privacy: .public) ms late, \(session.outputNumberOfChannels, privacy: .public) channels at \(Int(session.sampleRate), privacy: .public) Hz")
    }
    #endif

    func observeAudioRoute() {
        #if os(iOS) || os(tvOS)
        let centre = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        noteSoundOutput("player opened")

        routeObservers.append(centre.addObserver(
            forName: AVAudioSession.spatialPlaybackCapabilitiesChangedNotification, object: session, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteSoundOutput("spatial audio changed") }
        })

        routeObservers.append(centre.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                switch type {
                case .began:
                    self.noteSoundOutput("interrupted")
                    self.audioWasInterrupted = true
                case .ended:
                    self.recoverAudio(rebuildingComposition: true)
                @unknown default:
                    self.recoverAudio(rebuildingComposition: true)
                }
            }
        })

        routeObservers.append(centre.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                self.noteSoundOutput("output changed, reason \(raw ?? 0)")
                // AirPlay chosen from Control Center, or ended: the offset
                // goes or comes back with it.
                if self.refreshAirPlayHold() { return }
                switch raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) {
                case .newDeviceAvailable, .routeConfigurationChange, .override, .categoryChange:
                    // `oldDeviceUnavailable` is deliberately not here: it fires
                    // as the route is going away, and reactivating against a
                    // route that no longer exists is how you get a session that
                    // thinks it is live and isn't.
                    self.recoverAudio(rebuildingComposition: true)
                default:
                    break
                }
            }
        })

        routeObservers.append(centre.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.configureAudioSession(activate: false)
                self.recoverAudio(rebuildingComposition: true)
            }
        })
        #endif

        #if os(tvOS)
        // The television renegotiating HDMI for a frame-rate switch can leave
        // the audio output stalled, or holding the last mode's latency.
        routeObservers.append(NotificationCenter.default.addObserver(
            forName: .AVDisplayManagerModeSwitchEnd, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                Self.log.info("display mode switch ended; restarting audio output")
                self?.recoverAudio()
                self?.holdScreenAwake(reassert: true)
            }
        })
        #endif
    }

    /// The sleep timer's deadline, checked on every return to the foreground:
    /// the timer's own task cannot wake while the process is suspended.
    func observeForeground() {
        #if canImport(UIKit)
        let name = UIApplication.didBecomeActiveNotification
        #else
        let name = NSApplication.didBecomeActiveNotification
        #endif
        routeObservers.append(NotificationCenter.default.addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSleepDeadline() }
        })
    }

    /// Going to the background takes the drawable away from mpv; the video
    /// track is let go of on the way out and picked up on the way back, which
    /// keeps the picture from coming back black. On an iPhone or iPad the
    /// sound carries on meanwhile through the audio session — what
    /// AVPlayer's `continuesIfPossible` policy does for free — and only the
    /// Apple TV, which has no background audio to speak of, pauses.
    func observeLifecycle() {
        #if canImport(UIKit)
        let centre = NotificationCenter.default
        routeObservers.append(centre.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                #if os(tvOS)
                self.pause()
                #endif
                #if os(iOS)
                // The floating window is showing the frames: keep drawing.
                if self.pictureInPictureHoldsPicture { return }
                #endif
                if self.engine?.kind == .mpv {
                    Self.log.info("background: mpv picture decode off")
                    self.engine?.pictureDecode = false
                }
            }
        })
        routeObservers.append(centre.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                if self.engine?.kind == .mpv {
                    self.engine?.pictureDecode = true
                    #if os(tvOS)
                    self.recoverAudio()
                    #endif
                }
                self.checkSleepDeadline()
                self.holdScreenAwake(reassert: true)
            }
        })
        #endif
    }

    #if os(tvOS)
    /// Keeps the screensaver off while something is playing. AVPlayer did this
    /// itself; mpv draws into a layer tvOS knows nothing about, so the idle
    /// timer ran on through a film.
    func holdScreenAwake(reassert: Bool = false) {
        let playing = isActive && !isPaused
        let application = UIApplication.shared
        if application.isIdleTimerDisabled != playing || (reassert && playing) {
            application.isIdleTimerDisabled = playing
        }
    }

    /// On every position tick: writes the flag again every ten seconds.
    func keepScreenAwake() {
        let now = CACurrentMediaTime()
        guard now - lastAwakeAssert >= 10 else { return }
        lastAwakeAssert = now
        holdScreenAwake(reassert: true)
    }
    #elseif os(iOS)
    /// Keeps the screen from dimming and locking while a video plays, on
    /// either engine. AVPlayer is meant to hold it on by itself
    /// (`preventsDisplaySleepDuringVideoPlayback`) and was left to; the
    /// screen was reported dimming during a film (2026-12-19). Through
    /// `ScreenAwake` so the Downloads page's own hold and this one don't let
    /// go of each other.
    func holdScreenAwake(reassert: Bool = false) {
        ScreenAwake.hold("player", Self.keepsScreenOn(
            active: isActive, paused: isPaused, failed: errorMessage != nil,
            pictureElsewhere: (engine as? AVEngine)?.isPlayingExternally ?? false))
    }

    /// Not paused, not under an error nobody is there to read, and not while
    /// the picture is on a television over AirPlay.
    nonisolated static func keepsScreenOn(active: Bool, paused: Bool, failed: Bool, pictureElsewhere: Bool) -> Bool {
        active && !paused && !failed && !pictureElsewhere
    }

    /// On every position tick, so AirPlay starting or ending is caught.
    func keepScreenAwake() { holdScreenAwake() }
    #elseif os(macOS)
    /// The Mac twin: an activity that keeps the display awake while mpv
    /// plays, for the same reason as on the phone.
    func holdScreenAwake(reassert: Bool = false) {
        let wanted = isActive && !isPaused && engine?.kind == .mpv
        if wanted, displayAwake == nil {
            displayAwake = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing video")
        } else if !wanted, let activity = displayAwake {
            ProcessInfo.processInfo.endActivity(activity)
            displayAwake = nil
        }
    }

    func keepScreenAwake() { holdScreenAwake() }
    #else
    func holdScreenAwake(reassert: Bool = false) {}
    #endif

    /// The device's thermal state and Low Power Mode, and on a Mac whether
    /// it is on its battery. All arrive off the main thread. The Apple TV is
    /// on mains and never throttles a stream for power, but the thermal state
    /// still picks mpv's render profile.
    func observePower() {
        var names = [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange]
        #if os(macOS)
        PowerSource.startObserving()
        names.append(PowerSource.changed)
        #endif
        for name in names {
            routeObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.powerStateChanged() }
            })
        }
        #if DEBUG
        PowerDebugHook.start()
        #endif
    }

    func powerStateChanged() {
        refreshPowerProfile()
        guard adaptsQuality, prefs.powerAwareQuality, isActive, !isLocal, !isExternal else { return }
        let power = devicePower
        if adaptive.notePower(thermal: power.thermal, lowPower: power.lowPower, currentBitrate: currentBitrate) {
            maybeAdapt()
        }
    }

    /// Whether Auto steers this player's quality: the device's own setting
    /// (never synced — a phone's Auto once stepped down an Apple TV's
    /// streams), unless a rung was pinned for this sitting.
    var adaptsQuality: Bool {
        autoQualityOn && !qualityPinned
    }

    /// Auto is on and can be: the setting, while the server will convert
    /// video for this account. The setting itself is left as the person had
    /// it, so Auto is back the moment the server allows it. See
    /// `TranscodeAccess`.
    var autoQualityOn: Bool {
        TranscodeAccess.shared.rights.adaptiveQuality(wanted: prefs.adaptiveQuality)
    }

    /// Whether the server will make a smaller stream for this account.
    var canConvertVideo: Bool { TranscodeAccess.shared.rights.streamingQualityChoices }

    /// Whether a fresh stream is timed before it opens. The Apple TV has no
    /// row for it: under Auto it always is, and a server on the home network
    /// is skipped anyway.
    var checksSpeed: Bool {
        #if os(tvOS)
        true
        #else
        prefs.speedCheck
        #endif
    }

    /// What the speed check opens a fresh stream at: nil to leave the opening
    /// as it was, or the rung that fits — a transcode, at best the one at the
    /// file's own size (`Quality.autoFitting`). Only for a
    /// title nobody chose a quality for, under Auto, with the setting on.
    /// Autoplay's next episode inherits the rung the last one ended on and
    /// carries its memory forward; the next episode started by hand reuses
    /// that memory; a server on the home network is opened as it always was.
    /// Everything else is timed, with the quality pill turning meanwhile.
    func speedCheckedOpening(for item: BaseItem, options opts: StreamOptions, meta: StartMeta) async -> Int?? {
        guard adaptsQuality, checksSpeed, !opts.live else { return nil }
        let interface = client.lastInterface
        if meta.inherited {
            if let memory = speedMemory, memory.itemId != item.Id, memory.isFollowed(by: item, interface: interface) {
                speedMemory = memory.carried(to: item)
            }
            return nil
        }
        let source = Self.version(of: item, opts.mediaSourceId) ?? item.MediaSources?.first
        guard !opts.bitrateIsChosen, opts.maxBitrate == nil || opts.maxBitrate == Quality.autoTop(for: source) else { return nil }
        if let memory = speedMemory, memory.isFollowed(by: item, interface: interface) {
            speedMemory = memory.carried(to: item)
            Self.log.info("speed check: next episode, reusing \(Int(memory.bitsPerSecond / 1000)) kbps")
            return .some(Quality.autoFitting(memory.bitsPerSecond, source: source))
        }
        guard await !SpeedCheck.serverIsHome(prefs.session?.server, interface: interface) else {
            Self.log.info("speed check: server is on the home network, skipped")
            return nil
        }
        isCheckingSpeed = true
        defer { isCheckingSpeed = false }
        guard let measured = await client.measureThroughput() else {
            Self.log.info("speed check: no answer, opening as usual")
            return nil
        }
        speedMemory = SpeedMemory(item: item, bitsPerSecond: measured, interface: interface)
        let fit = Quality.autoFitting(measured, source: source)
        Self.log.info("speed check: \(Int(measured / 1000)) kbps, opening at \(Quality.label(for: fit), privacy: .public)")
        return .some(fit)
    }

    /// The connection's speed as far as anyone knows it now, for sizing a
    /// step down: what the engine is actually seeing arrive, and what was
    /// last remembered of the line (a check, a climb, a stall) while that
    /// is news. What the engine sees arriving is read whether or not the
    /// speed check is on: it costs nothing, and without it a stall on a
    /// 5 Mbps line stepped a 15 Mbps file down one rung, to a stream twice
    /// what the line carries, and sat frozen there.
    ///
    /// What arrives is the estimator's reading of the engine where it has
    /// one, and the engine's own figure where it hasn't yet. See
    /// `knownThroughput(remembered:reading:engine:at:)` for which is
    /// believed.
    var knownThroughput: Double? {
        guard let item else { return nil }
        let memory = checksSpeed && speedMemory?.itemId == item.Id ? speedMemory : nil
        let reading = throughput.estimate.flatMap { estimate in
            throughput.lastReadingAt.map { (bitsPerSecond: estimate, at: $0) }
        }
        return Self.knownThroughput(remembered: memory, reading: reading,
                                    engine: engine?.streamFacts.observedBitrate)
    }

    /// Which of the figures at hand sizes a step down. A fresh reading of
    /// the stream's own (`ThroughputEstimator.estimate`, which goes stale
    /// by itself) is believed over a remembered figure older than it, and a
    /// remembered figure is not believed at all past
    /// `SpeedCheck.stepMemory`: the smaller of an old one and today's, with
    /// no limit on its age, sized steps by the first slow minute for the
    /// rest of the title. One remembered since the reading was taken (the
    /// fall that just showed what the line carries) still counts beside it,
    /// the lower of the two. With no reading, the engine's own figure
    /// stands in for it.
    nonisolated static func knownThroughput(
        remembered: SpeedMemory?, reading: (bitsPerSecond: Double, at: Date)?, engine: Double?, at now: Date = Date()
    ) -> Double? {
        var figures: [Double?] = [reading?.bitsPerSecond ?? engine]
        if let remembered, reading.map({ remembered.at >= $0.at }) ?? true {
            figures.append(remembered.forStepDown(at: now))
        }
        return figures.compactMap { $0 }.filter { $0 > 0 }.min()
    }

    /// What the stream playing takes, in bits per second, for the early step
    /// down: what the engine says the stream declares, else the file's own
    /// rate, else the rung's ceiling. None for live TV, whose read-ahead is
    /// short by nature.
    var neededBitrate: Double? {
        guard !isLive, !isLocal, !isExternal else { return nil }
        if let declared = engine?.streamFacts.indicatedBitrate, declared > 0 { return declared }
        if !isTranscoding, let file = source?.mediaSource.Bitrate, file > 0 { return Double(file) }
        return currentBitrate.map(Double.init)
    }

    /// What the stream being opened takes, for judging its opening
    /// (`AdaptiveQuality.noteOpeningReading`): the rung asked for, or at
    /// Auto's top what the server may send under it (`autoTopCeiling`), and
    /// no more than the file's own rate with room for the sound, where
    /// that is known. Nothing has been read of the stream itself yet.
    var openingNeed: Double? {
        guard !isLive, !isLocal, !isExternal, let item, let rung = currentBitrate else { return nil }
        var need = autoTopCeiling(for: item, options: options) ?? rung
        if let file = source?.mediaSource.Bitrate, file > 0 { need = min(need, file + Quality.copyMargin) }
        return Double(need)
    }

    /// Ask the engine what the line carried since last time — once a second,
    /// whatever the tick rate. See `ThroughputEstimator`.
    func collectLinkReading() {
        guard !isLocal, !isExternal, let engine else { return }
        let now = Date()
        guard now.timeIntervalSince(lastLinkReadingAt) >= 1 else { return }
        lastLinkReadingAt = now
        if let reading = engine.takeLinkReading() {
            throughput.add(reading, over: engine.linkReadingSpan)
            if lineWatch.isWatching { lineWatch.addReading(reading, over: engine.linkReadingSpan) }
        }
    }

    // MARK: - Speed checks mid-stream

    /// The climb's speed check, when the policy wants one. A fresh enough
    /// reading of the stream's own that already shows room saves the check;
    /// otherwise it waits for the engine to stop fetching, so the check has
    /// the line to itself — or 20 seconds, on a line that never goes quiet.
    func maybeCheckSpeed() {
        // Not while one move is being made: `currentBitrate` already names
        // the stream being lined up, and the line is carrying two.
        guard adaptsQuality, isActive, !isLocal, !isExternal, !isLive, !speedCheckRunning,
              handingOverFrom == nil,
              adaptive.wantsSpeedCheck(currentBitrate: currentBitrate) else {
            speedCheckWaitingSince = nil
            return
        }
        if throughput.isFresh(within: AdaptiveQuality.freeReadingFresh), let estimate = throughput.estimate,
           case let free = throughput.climbable(estimate, troubledAt: adaptive.troubledAt),
           adaptive.noteCheck(free, currentBitrate: currentBitrate, free: true) {
            Self.log.info("speed check: the stream's own \(Int(free / 1000)) kbps has room; climbing")
            rememberClimb(on: free)
            speedCheckWaitingSince = nil
            maybeAdapt()
            return
        }
        let now = Date()
        let waiting = speedCheckWaitingSince ?? now
        speedCheckWaitingSince = waiting
        guard engine?.isFetching != true || now.timeIntervalSince(waiting) >= AdaptiveQuality.checkQuietWait else { return }
        speedCheckWaitingSince = nil
        runSpeedCheck(afterNetworkChange: false)
    }

    /// A climb was decided on `bitsPerSecond`, a reading of the stream's
    /// own: that is what is known of the line now, and what was remembered
    /// before (the slow spell the stream stepped down for, as often as not)
    /// is replaced by it. A check's own answer is remembered as it is made
    /// (`runSpeedCheck`).
    func rememberClimb(on bitsPerSecond: Double) {
        guard let item else { return }
        speedMemory = SpeedMemory(item: item, bitsPerSecond: bitsPerSecond, interface: client.lastInterface)
    }

    /// Time the line now, mid-stream, and hand what it found to the policy.
    func runSpeedCheck(afterNetworkChange: Bool) {
        speedCheckRunning = true
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            let measured = await self.client.measureThroughput()
            self.speedCheckRunning = false
            guard self.generation == mine, self.isActive, self.adaptsQuality else { return }
            guard let measured else {
                Self.log.info("speed check mid-stream: no answer")
                if !afterNetworkChange { self.adaptive.noteCheckUnavailable() }
                return
            }
            self.throughput.addCheck(measured)
            if let item = self.item {
                self.speedMemory = SpeedMemory(item: item, bitsPerSecond: measured, interface: self.client.lastInterface)
            }
            // A climb goes by what the line can be counted on for; a step
            // down after a network change by what it carries now.
            let figure = afterNetworkChange
                ? measured : self.throughput.climbable(measured, troubledAt: self.adaptive.troubledAt)
            // A top that takes more than its rung is climbed to only on what
            // the line holds over the longer test.
            if !afterNetworkChange, self.adaptive.wantsSustainedCheck(figure, currentBitrate: self.currentBitrate) {
                self.speedCheckRunning = true
                let held = await self.client.measureSustainedThroughput()
                self.speedCheckRunning = false
                guard self.generation == mine, self.isActive, self.adaptsQuality else { return }
                if let held {
                    self.throughput.addCheck(held)
                    if held < measured, let item = self.item {
                        self.speedMemory = SpeedMemory(item: item, bitsPerSecond: held, interface: self.client.lastInterface)
                    }
                    let moved = self.adaptive.noteSustainedCheck(min(held, figure), currentBitrate: self.currentBitrate)
                    Self.log.info("speed check mid-stream: \(Int(measured / 1000)) kbps, and \(Int(held / 1000)) kbps held over the longer test; \(moved ? "moving" : "staying", privacy: .public)")
                    if moved { self.maybeAdapt() }
                    return
                }
                Self.log.info("speed check mid-stream: the longer test gave no answer")
            }
            let moved = self.adaptive.noteCheck(
                figure, currentBitrate: self.currentBitrate, afterNetworkChange: afterNetworkChange, measured: measured)
            Self.log.info("speed check mid-stream: \(Int(measured / 1000)) kbps, \(moved ? "moving" : "staying", privacy: .public)")
            if moved { self.maybeAdapt() }
        }
    }

    /// Wi-Fi to cellular and back, or one network for another, while a
    /// stream plays.
    func observeNetwork() {
        routeObservers.append(NotificationCenter.default.addObserver(
            forName: JellyfinClient.interfaceChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.networkChanged() }
        })
    }

    /// Nothing measured on the old network holds. Under Auto, mid-stream,
    /// the checks start over, and where the speed check is on the new line
    /// is timed at once: a stream it can't carry steps straight down to one
    /// it can, while there is still picture in hand to do it over.
    func networkChanged() {
        throughput.reset()
        speedMemory = nil
        lineWatchNetworkChanged()
        guard adaptsQuality, isActive, !isLocal, !isExternal, !isLive else { return }
        adaptive.noteNetworkChanged()
        Self.log.info("network changed mid-stream")
        guard checksSpeed, !speedCheckRunning, buffered - position >= 8 else { return }
        runSpeedCheck(afterNetworkChange: true)
    }

    /// The rung a stream may open at right now, given the device's state.
    var powerCapBitrate: Int? {
        guard adaptsQuality, prefs.powerAwareQuality else { return nil }
        let power = devicePower
        return AdaptiveQuality.powerRung(thermal: power.thermal, lowPower: power.lowPower)
    }

    /// What the device says about its power right now: the thermal state,
    /// Low Power Mode, and on a Mac whether it is on its battery. Read in one
    /// place so a debug build can stand in for a device that is hot or
    /// unplugged — see `PowerDebugHook`.
    var devicePower: (thermal: ProcessInfo.ThermalState, lowPower: Bool, onBattery: Bool) {
        let info = ProcessInfo.processInfo
        var power = (thermal: info.thermalState, lowPower: info.isLowPowerModeEnabled, onBattery: PowerSource.onBattery)
        #if DEBUG
        if let thermal = PowerDebugHook.thermal { power.thermal = thermal }
        if let lowPower = PowerDebugHook.lowPower { power.lowPower = lowPower }
        if let onBattery = PowerDebugHook.onBattery { power.onBattery = onBattery }
        #endif
        return power
    }
}

#if DEBUG
/// Debug builds only: a device that is hot, in Low Power Mode or on its
/// battery, faked from the Mac, since a simulator is never any of them and
/// the Mac's own state can't be changed from a script without a password.
///
///     xcrun simctl spawn booted notifyutil -p aquarium.debug.thermal.serious
///     notifyutil -p aquarium.debug.battery.on          # the Mac app
///
/// Names: `thermal.<nominal|fair|serious|critical|real>`, `lowpower.<on|off|real>`,
/// `battery.<on|off|real>`; `real` hands the reading back to the device. Each
/// runs the same `powerStateChanged` a real change would, so the render
/// profile and the quality cap follow.
@MainActor
enum PowerDebugHook {
    static var thermal: ProcessInfo.ThermalState?
    static var lowPower: Bool?
    static var onBattery: Bool?
    private static var registered = false

    private static let names = [
        "thermal.nominal", "thermal.fair", "thermal.serious", "thermal.critical", "thermal.real",
        "lowpower.on", "lowpower.off", "lowpower.real",
        "battery.on", "battery.off", "battery.real",
    ]

    static func start() {
        guard !registered else { return }
        registered = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in names {
            CFNotificationCenterAddObserver(
                center, nil,
                { _, _, name, _, _ in
                    guard let raw = name?.rawValue as String? else { return }
                    Task { @MainActor in PowerDebugHook.received(raw) }
                },
                "aquarium.debug.\(name)" as CFString,
                nil, .deliverImmediately
            )
        }
    }

    private static func received(_ full: String) {
        let parts = full.split(separator: ".")
        guard parts.count == 4 else { return }
        let value = String(parts[3])
        switch parts[2] {
        case "thermal":
            thermal = switch value {
            case "nominal": .nominal
            case "fair": .fair
            case "serious": .serious
            case "critical": .critical
            default: nil
            }
        case "lowpower": lowPower = value == "real" ? nil : value == "on"
        case "battery": onBattery = value == "real" ? nil : value == "on"
        default: return
        }
        PlayerModel.log.notice("power hook: \(full, privacy: .public)")
        PlayerModel.shared.powerStateChanged()
    }
}
#endif
