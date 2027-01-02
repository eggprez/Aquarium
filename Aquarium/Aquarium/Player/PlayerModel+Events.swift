//  The Jellyfin reactions to engine events. `PlayerModel.handle` turns the
//  engine's one event stream into these, which is where the player's own
//  behaviour — Up Next, prefetch, adaptive quality, the lock-screen clock,
//  reaching the end, a stream failing — actually lives. Split from the core so
//  that file stays the state and the plumbing.

import Foundation
import OSLog

extension PlayerModel {
    /// Everything a position tick drives beyond the clock itself.
    func onPositionTick(_ seconds: Double) {
        raiseWaitingBitrateNotice(at: seconds)
        #if !os(tvOS)
        if isActive { PlaybackHandoff.shared.update(position: position) }
        #endif

        // The Up Next card appears over the closing stretch rather than at the
        // very end — by the time the file runs out the decision is already made.
        if upNext == nil, upNextLocalId == nil, !upNextChecked, duration > 0, duration - seconds < 90 {
            upNextChecked = true
            Task { await refreshUpNext() }
        }

        // The next title's stream, ahead of time.
        if !prefetchAttempted, prefetched == nil, !isLocal, !isLive, !isExternal,
           prefs.autoplayNext, !autoplayCancelled, duration > 0, duration - seconds < Self.prefetchLead,
           let next = queue.first ?? upNext {
            prefetchAttempted = true
            Task { await prefetchNext(next) }
        }

        // Adaptive quality, and the lock-screen clock's anchor.
        collectLinkReading()
        adaptive.sample(
            position: seconds, buffered: buffered, paused: isPaused,
            buffering: isBuffering, droppedFrames: droppedFrames,
            // Not while a stream is being handed over: the one playing has
            // stopped reading ahead to leave the line to its replacement,
            // and a read-ahead running down on purpose is not a line
            // falling behind.
            throughput: throughput.estimate, needed: handingOverFrom == nil ? neededBitrate : nil,
            throughputIsFresh: throughput.isFresh(within: AdaptiveQuality.vetoReadingFresh),
            runwayCap: engine?.runwayCap, duration: isLive ? nil : duration
        )
        maybeAdapt()
        maybeCheckSpeed()
        sampleLineWatch(at: seconds)
        refreshNowPlayingAnchor()
    }

    func onFrameRate(_ rate: Double) {
        #if os(iOS)
        // A ProMotion panel is asked to run at the film's rate while mpv
        // draws it; AVPlayer's layer arranges that for itself.
        if let mpv = engine as? MPVEngine { mpv.hintContentFrameRate(rate > 0 ? rate : nil) }
        #endif
        #if os(tvOS)
        guard rate > 0 else { return }
        engine?.audioDelay = audioDelay
        // A stream the server couldn't say the rate of is matched once mpv has
        // read it; it is already playing, so the switch lands over the picture.
        guard !displayRequested else { return }
        displayRequested = true
        let size = videoSize
        Task {
            let switched = await DisplayMatch.request(rate: rate, codec: nil, size: size)
            if switched { await engine?.rebuildAudio() }
            engine?.setDisplayRefreshRate(DisplayMatch.matchedRate)
            engine?.audioDelay = audioDelay
        }
        #endif
    }

    func onVariantChanged(_ bitsPerSecond: Double) {
        let up = lastVariantBitrate.map { bitsPerSecond > $0 } ?? true
        lastVariantBitrate = bitsPerSecond
        showBitrateNotice(BitrateNotice(
            isUp: up,
            headline: String(format: "%.1f Mbps", bitsPerSecond / 1_000_000),
            detail: up ? "Network improved" : "Network slowed"
        ))
    }

    /// The engine waiting on the network, told to adaptive quality: the
    /// stall counted as it starts, and timed while it lasts. Both were lost
    /// when the engines moved behind `PlaybackEngine`, and nothing else can
    /// do the timing — a stalled stream's clock stops, and the position
    /// ticks `AdaptiveQuality.sample` rides on stop with it.
    func noteBuffering(_ waiting: Bool) {
        noteStarvation(waiting)
        noteLineStall(waiting)
        guard waiting else { endStall(); return }
        // The opening hold, a pause, or a stall already counted: none of
        // them is a new one.
        guard !stallCounted, !isOpening, !isPaused, adaptsQuality, isActive, !isLocal, !isExternal else {
            if let why = stallNotCountedReason { Self.log.notice("stall not counted: \(why, privacy: .public)") }
            return
        }
        stallCounted = true
        // Before the policy hears of it: what it says here is why this
        // stall, by itself, moves nothing.
        let grace = adaptive.graceInForce()
        Self.log.notice("stall at \(Quality.label(for: self.currentBitrate), privacy: .public)\(grace.map { "; not counted towards a step down: \($0)" } ?? "", privacy: .public)")
        adaptive.noteStall()
        maybeAdapt()
        // A stall in the first seconds of picture of an opening Auto judged
        // is not waited out (`AdaptiveQuality.noteEarlyStallReading`): what
        // is arriving is looked at every two seconds, as it was before the
        // picture. Any other stall is looked at the same way, to size the
        // step it may ask for (`AdaptiveQuality.noteWaitReading`). The first
        // look only marks where the count of bytes stands.
        let early = adaptive.judgesEarlyStall
        markWait()
        let mine = generation
        stallWatch?.cancel()
        stallWatch = Task { [weak self] in
            var stalledFor: TimeInterval = 0
            var gaveUpHandOver = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isActive, self.stallCounted,
                      self.generation == mine else { return }
                // Paused by the viewer, the wait isn't the network's.
                if self.isPaused || self.isOpening {
                    self.lastWaitLookAt = nil
                    continue
                }
                // The clock has stopped, so the position tick that usually
                // asks the engine what the line carries has too.
                self.collectLinkReading()
                stalledFor += 1
                // The picture held for a stream being lined up, and still
                // held: `heldHandOverPatience`.
                // Once a stall: a stream that lines up after that is taken
                // (`play` clears this when it does).
                if !gaveUpHandOver, stalledFor >= Self.heldHandOverPatience, self.handingOverFrom != nil {
                    gaveUpHandOver = true
                    self.handOverGivenUp = true
                }
                if Int(stalledFor) % 2 == 0 {
                    let arriving = self.lookAtWait(needed: self.neededBitrate)
                    // For the diagnostic log: whether a frozen stream is
                    // still arriving, and how fast, is the one thing that
                    // says which end the freeze is at. The first half minute
                    // of a stall; after that it has said what it can.
                    if stalledFor <= 30 {
                        Self.log.notice("stalled \(Int(stalledFor)) s at \(Quality.label(for: self.currentBitrate), privacy: .public): \(arriving.map { "\(Int($0 / 1000)) kbps" } ?? "nothing read", privacy: .public) arriving, \(self.neededBitrate.map { "\(Int($0 / 1000)) kbps" } ?? "an unknown rate", privacy: .public) needed, \(self.buffered - self.position, format: .fixed(precision: 1), privacy: .public) s read ahead")
                    }
                    if early, self.judgeEarlyStall(after: stalledFor, arriving: arriving) { return }
                }
                if self.adaptive.noteStillStalled(for: stalledFor) {
                    self.maybeAdapt()
                    return
                }
                // Said once, when a stall first runs long with a grace
                // holding it off, and what the grace is.
                if Int(stalledFor) == Int(self.adaptive.longStallSeconds),
                   let why = self.adaptive.graceInForce(forLongStall: true) {
                    Self.log.notice("stalled \(Int(stalledFor)) s at \(Quality.label(for: self.currentBitrate), privacy: .public); no step down yet: \(why, privacy: .public)")
                }
            }
        }
    }

    /// Three things the engine never reports, watched for on a clock of
    /// this model's own while Auto is choosing the quality.
    ///
    /// A picture that has stopped with the engine still saying "playing":
    /// AVPlayer does this on a stream far bigger than the line — no stall
    /// flag, no time ticks, so neither `noteBuffering` nor `sample` ever
    /// hears of it, and it sat frozen for a minute and a half. Counted here
    /// as the long stall it is.
    ///
    /// A stream Auto stepped down to that won't open: see
    /// `AdaptiveQuality.noteSlowOpening`.
    ///
    /// And an opening of Auto's own choosing the line can't carry
    /// (`AdaptiveQuality.judgesOpening`): what is arriving is looked at
    /// every two seconds until the first picture, and the same limit on a
    /// slow opening holds for it. `openingSince` is when the engine was
    /// given the stream, where that was before now.
    func watchProgress(openingSince: Date? = nil) {
        progressWatch?.cancel()
        progressWatch = nil
        let afterAutoDrop = openingAfterAutoDrop
        openingAfterAutoDrop = false
        if isActive { Self.log.notice("\(self.autoStateForLog, privacy: .public)") }
        guard adaptsQuality, isActive, !isLocal, !isExternal, !isLive else { return }
        let mine = generation
        let began = openingSince ?? Date()
        // The first look only marks where the count of bytes stands.
        if isOpening { markWait() }
        progressWatch = Task { [weak self] in
            var frozenFor: TimeInterval = 0
            var last: Double = -1
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, self.isActive, self.generation == mine,
                      self.errorMessage == nil else { return }
                guard self.adaptsQuality else { continue }
                if self.isOpening {
                    frozenFor = 0
                    let judged = self.adaptive.judgesOpening
                    guard afterAutoDrop || judged else { continue }
                    let openingFor = Date().timeIntervalSince(began)
                    // Opened paused (watching together, the group says
                    // when): nobody is waiting on this picture yet.
                    if self.isPaused {
                        self.lastWaitLookAt = nil
                    } else {
                        let arriving = self.lookAtWait(needed: self.openingNeed)
                        if judged, self.judgeOpening(after: openingFor, arriving: arriving) { return }
                    }
                    if self.adaptive.noteSlowOpening(for: openingFor) {
                        Self.log.notice("no picture \(Int(openingFor)) s \(afterAutoDrop ? "after stepping down" : "into the opening", privacy: .public); stepping down")
                        self.maybeAdapt()
                        return
                    }
                    continue
                }
                let shouldBeMoving = !self.isPaused && !self.isBuffering && !self.stallCounted
                    && self.duration > 0 && self.duration - self.position > 2
                if shouldBeMoving, abs(self.position - last) < 0.05 { frozenFor += 2 } else { frozenFor = 0 }
                last = self.position
                // Looked at like a stall the engine did report.
                if frozenFor == 2 { self.markWait() } else if frozenFor > 2 { self.lookAtWait(needed: self.neededBitrate) }
                if frozenFor >= 8, self.adaptive.noteStillStalled(for: frozenFor) {
                    Self.log.notice("picture stopped for \(Int(frozenFor)) s with nothing reported; counted as a stall")
                    self.maybeAdapt()
                    return
                }
            }
        }
    }

    /// A wait begins: the next `lookAtWait` counts from here.
    func markWait() {
        lastWaitLookAt = Date()
        adaptive.noteWaitReading(nil, needed: nil)
        _ = engine?.takeOpeningReading()
    }

    /// What has arrived since the last look, of a stream the picture is
    /// waiting on, told to the policy for sizing a step down. Nil when
    /// nothing has, and when this look is not one: the first after a pause,
    /// or after a gap (the app suspended, the Mac asleep), whose bytes over
    /// that whole time would read as a slow line.
    ///
    /// The policy is not told of an engine whose own reading keeps up, nor
    /// while another stream is being lined up: the two share the line, and
    /// each shows only its part.
    @discardableResult
    func lookAtWait(needed: Double?) -> Double? {
        let now = Date()
        let since = lastWaitLookAt.map { now.timeIntervalSince($0) }
        lastWaitLookAt = now
        let seen = engine?.takeOpeningReading()
        let arriving = since.map { $0 < Self.longestWaitLook } == true ? seen : nil
        let tells = engine?.linkReadingLags == true && handingOverFrom == nil
        adaptive.noteWaitReading(tells ? arriving : nil, needed: needed)
        return arriving
    }

    /// Looks are two seconds apart, give or take a busy machine.
    static let longestWaitLook: TimeInterval = 5

    /// One look at an opening Auto is judging, `seconds` in with no picture
    /// yet: `arriving` is what the engine saw come in since the last look
    /// (`PlaybackEngine.takeOpeningReading`). True when the policy has seen
    /// enough: the stream is being reopened at the rung that rate fits, and
    /// the rate remembered (`maybeAdapt`) for the title after this one. The
    /// line's estimate is not told of these looks: the first of a run can
    /// have caught only the start of what was arriving.
    @discardableResult
    func judgeOpening(after seconds: TimeInterval, arriving: Double?) -> Bool {
        let waited = adaptive.waitsForNearlyReady
        guard adaptive.noteOpeningReading(arriving, for: seconds, needed: openingNeed) else {
            if !waited, adaptive.waitsForNearlyReady {
                Self.log.notice("no picture \(Int(seconds)) s into the opening with \(Int((arriving ?? 0) / 1000)) kbps arriving, \(Int((self.openingNeed ?? 0) / 1000)) needed; nearly ready, waiting a little longer")
            }
            return false
        }
        Self.log.notice("no picture \(Int(seconds)) s into the opening with \(Int((arriving ?? 0) / 1000)) kbps arriving; reopening at what that carries")
        maybeAdapt()
        return true
    }

    /// The same look, at an opening Auto judged that showed its first
    /// picture and stalled within seconds of it, `seconds` into the stall.
    /// True when the policy has seen enough and the stream is being
    /// reopened at the rung that rate fits.
    @discardableResult
    func judgeEarlyStall(after seconds: TimeInterval, arriving: Double?) -> Bool {
        guard adaptive.noteEarlyStallReading(arriving, for: seconds, needed: openingNeed) else { return false }
        Self.log.notice("picture stopped \(Int(seconds)) s, just after an opening Auto chose, with \(Int((arriving ?? 0) / 1000)) kbps arriving; reopening at what that carries")
        maybeAdapt()
        return true
    }

    /// A stream the connection can't carry: one wait of eight seconds, or
    /// three in a minute. Said once, with the way out, rather than left as a
    /// spinner: Auto may be off, or at the bottom of what it can try.
    private func noteStarvation(_ waiting: Bool) {
        starveWatch?.cancel()
        guard !isOpening, !isPaused, !isLive, !isLocal, !isExternal, isActive else { return }
        let mine = generation
        guard waiting else {
            // Running clean for a while, the notice has said its piece.
            starveWatch = Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let self, self.generation == mine else { return }
                self.streamIsStarved = false
            }
            return
        }
        let now = Date()
        recentWaits = recentWaits.filter { now.timeIntervalSince($0) < 60 } + [now]
        if recentWaits.count >= 3 { streamIsStarved = true }
        starveWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.generation == mine, self.isBuffering else { return }
            self.streamIsStarved = true
        }
    }

    /// A new stream is in, with nothing yet held against it.
    func clearStarvation() {
        starveWatch?.cancel()
        starveWatch = nil
        recentWaits = []
        if streamIsStarved { streamIsStarved = false }
    }

    /// Whether to say the connection can't keep up, and offer less. Not
    /// while Auto is already bringing a stream in behind the picture: the
    /// offer is what is being done, and taken then it went a rung further
    /// down, with a cut. Nor over the original picked by hand: there the
    /// slow-connection badge says it, with no words (2027-01-01).
    var offersSmallerStream: Bool {
        streamIsStarved && errorMessage == nil && handingOverFrom == nil && !playsOriginalByChoice
            && currentBitrate != Quality.choices.last?.maxBitrate
    }

    /// Why a wait the engine reported is not a stall Auto counts, for the
    /// log: nil for the waits nobody would count (a stream opening, a
    /// download, a stream that isn't the server's, a player closed).
    var stallNotCountedReason: String? {
        guard isActive, !isOpening, !isLocal, !isExternal else { return nil }
        if stallCounted { return "one is already being timed" }
        if isPaused { return "paused" }
        if !prefs.adaptiveQuality { return "Auto is off" }
        if !autoQualityOn { return "Auto is on but the server won't convert video for this account" }
        if qualityPinned { return "the quality is held at \(Quality.label(for: currentBitrate)), picked by hand" }
        return nil
    }

    /// What Auto is doing with the stream that just began, for the log: a
    /// title that never stepped down is then known to have had Auto on, or
    /// not, without asking the viewer.
    var autoStateForLog: String {
        let rung = Quality.label(for: currentBitrate)
        if isLocal { return "auto: not in use, a downloaded copy is playing" }
        if isExternal || isLive { return "auto: not in use on this kind of stream" }
        if !prefs.adaptiveQuality { return "auto: off in Settings; held at \(rung)" }
        if !autoQualityOn { return "auto: on in Settings, but the server won't convert video for this account; at \(rung)" }
        if qualityPinned { return "auto: on in Settings, but this title is held at \(rung), picked by hand" }
        return "auto: on, at \(rung), speed check \(checksSpeed ? "on" : "off")"
    }

    /// The stream a stall was counted on has been replaced. The engine says
    /// a wait is over only on the stream it began on: with the stream
    /// swapped under a stall (a hand-over that held the picture, a reopen
    /// for a step down), nothing ever said so, the stall stayed counted,
    /// and the next wait on the new stream was taken for the same one:
    /// not counted, not timed, and not seen by the frozen-picture watch
    /// either, however long it lasted. A step down made for a stall was
    /// therefore followed by a stall Auto could not see, which is the one
    /// that says the step was too small. In every build up to 2026-12-23.
    func stallLeftBehind() {
        guard stallCounted || stallWatch != nil else { return }
        Self.log.notice("stall over: its stream was replaced")
        adaptive.noteStallEnded()
        stallCounted = false
        stallWatch?.cancel()
        stallWatch = nil
    }

    func endStall() {
        if stallCounted { Self.log.notice("stall over") }
        adaptive.noteStallEnded()
        stallCounted = false
        stallWatch?.cancel()
        stallWatch = nil
    }

    func onAudioDelayApplied(_ delay: Double, refused: Bool) {
        setAudioDelayApplied(delay != 0 && !refused)
        if refused {
            AppModel.shared.toast("This file's sound can't be shifted — playing it in step", tone: .error)
        }
    }

    func onNoPicture() {
        noVideoTrack = true
        // A server item playing sound with no picture is a video codec this
        // device can't decode, and there is something to be done about it: the
        // server can send a version that plays. Asked for silently.
        if escalateToTranscode() { return }
        diagnoseExternalStream()
    }

    func handleStreamFailure(_ failure: EngineFailure) {
        // A live stream that dies while playing is the live reopener's — it
        // has its own budget and re-resolves the address from the playlist.
        if failure.duringPlayback, isLive, isActive, errorMessage == nil {
            if isReopeningLive { return }
            Self.log.notice("live stream failed mid-play: \(failure.message ?? "no error", privacy: .public); reopening")
            isBuffering = true
            reopenCurrentLive()
            return
        }
        Self.log.error(
            "stream failure live=\(self.isLive) external=\(self.isExternal) duringPlayback=\(failure.duringPlayback): \(failure.message ?? "no error", privacy: .public)")
        // Failed while paused — the engine reading ahead into a network the
        // screensaver or a sleep took away, or an encode the server stopped.
        // Recovering now would only fail too (it did: "Can't reach" with the
        // network still down, leaving an error where the paused picture was,
        // and nothing for play to resume). Stay paused, and reopen at this
        // position when play is pressed.
        if isPaused, deferFailureToResume() { return }
        // The last segment of a server encode, listed and never made.
        if recoverFromMissingTail(failure) { return }
        // A session that went bad rather than unplayable media — ask again.
        if failure.isSessionLoss, recoverFromStreamFailure() { return }
        // A title that was playing a moment ago, reopened at its position,
        // failing within seconds of the reopen: not a file that won't play.
        // The server starts one encode for the playlist and replaces it with
        // another at the position asked for, and now and then the player is
        // still reading the first when it is deleted (seen as -19602, on
        // about one quality change in four on a 15 Mbps file). Asked again,
        // it plays. Within the same budget as any other recovery.
        if failure.duringPlayback, !isLocal, !isExternal, isTranscoding,
           let reopened = sameTitleReopenedAt, Date().timeIntervalSince(reopened) < 10,
           recoverFromStreamFailure() {
            Self.log.notice("failed \(Date().timeIntervalSince(reopened), format: .fixed(precision: 1)) s after a reopen; asking again")
            return
        }
        #if !os(tvOS)
        if leaveDownloadThatWontOpen(failure) { return }
        #endif
        // Not a session fault — the stream itself. If the server sent the
        // original file, it has another way to send it.
        if escalateToTranscode() { return }
        errorMessage = failure.message ?? "This stream couldn't be played"
        diagnoseExternalStream()
        isBuffering = false
        isOpening = false
    }

    #if !os(tvOS)
    /// A stream download the player can't open at all: played from the server
    /// instead, from the same place, and made again once the player is closed
    /// (`DownloadRepair.noteWontOpen`). With no server in reach there is only
    /// the error to show, which says what will be done about it.
    private func leaveDownloadThatWontOpen(_ failure: EngineFailure) -> Bool {
        guard !failure.duringPlayback, isLocal, let id = localRecordId,
              let record = DownloadManager.shared.record(for: id), record.transport == .hls, !record.isAudio
        else { return false }
        let again = DownloadRepair.noteWontOpen(id, displayRefused: failure.isDisplayRefusal)
        let words = Self.wontOpenWords(failure, again: again)
        func giveUp() {
            errorMessage = words.error
            isBuffering = false
            isOpening = false
        }
        guard !JellyfinClient.shared.isOffline else {
            giveUp()
            return true
        }
        let resume = localStart, opened = generation, wasPaused = isPaused
        isBuffering = true
        Task {
            let streamed = try? await JellyfinClient.shared.item(id)
            guard generation == opened, isActive, isLocal, localRecordId == id else { return }
            guard let streamed else { return giveUp() }
            var opts = StreamOptions()
            opts.startSeconds = resume
            opts.mediaSourceId = Self.versionDownloaded(id, in: streamed)
            await play(item: streamed, options: opts, meta: StartMeta(leavingDownloadForTrack: true))
            guard isActive, !isLocal, errorMessage == nil else { return }
            if wasPaused { pause() }
            AppModel.shared.toast(words.toast)
        }
        return true
    }

    /// What is said of a download that won't open: on the error card with no
    /// server in reach, and in passing when the server's copy plays instead.
    static func wontOpenWords(_ failure: EngineFailure, again: Bool) -> (error: String, toast: String) {
        if failure.isDisplayRefusal {
            return ("This download is in HDR, which can\u{2019}t be shown while the screen is being recorded or mirrored. Stop that and open it again.",
                    "HDR downloads can\u{2019}t be shown while the screen is being recorded or mirrored, so this is playing from the server.")
        }
        if again {
            return ("This download won\u{2019}t open. It will be downloaded again when the server can be reached.",
                    "This download won\u{2019}t open, so it\u{2019}s playing from the server. It will be downloaded again.")
        }
        return (failure.message ?? "This download won\u{2019}t open.",
                "This download won\u{2019}t open, so it\u{2019}s playing from the server.")
    }
    #endif

    /// Reopen whatever live stream is playing.
    func reopenCurrentLive() {
        Task { await reopenStalledLive() }
    }

    /// Whether an end reported at `position` is a stream cut off rather than
    /// a title finished: well short of the length of something streamed.
    /// Never when the viewer `asked` for the end: credits that run to the
    /// last second are skipped from minutes away, and taken for a stream
    /// cut off, the skip reopened it where it was, then a quality lower,
    /// and only a third press went on (2027-01-01).
    nonisolated static func endsEarly(asked: Bool, streamed: Bool, position: Double, duration: Double) -> Bool {
        !asked && streamed && duration > 0 && position < duration - earlyEndMargin
    }

    /// The title is over: what follows it, or the player closed. `asked` is
    /// the viewer skipping to the end, as distinct from the engine getting
    /// there — see `endsEarly`.
    func handleReachedEnd(asked: Bool = false) {
        // A live stream has no end to reach. Getting this for one means the
        // playlist stopped — reopen it rather than drop back to the guide.
        if isLive, isActive {
            Self.log.notice("live stream reported its end; reopening")
            reopenCurrentLive()
            return
        }
        // A stream that "ends" well short of its length didn't: the engine ran
        // out of segments — an encode the server stopped while the picture was
        // paused, then a resume past what it had made. Ending here closed the
        // player, or started the next episode, in the middle of a film. Reopen
        // at the playhead instead, within the usual recovery budget. (A tail
        // inside `missingTailSlack` ends through `recoverFromMissingTail`,
        // well inside this margin, so the two don't chase each other.)
        if Self.endsEarly(asked: asked, streamed: !isLocal && !isExternal, position: position, duration: duration) {
            Self.log.notice("stream ended at \(self.position, format: .fixed(precision: 1)) of \(self.duration, format: .fixed(precision: 1)); reopening there")
            if recoverFromStreamFailure() { return }
        }
        position = duration
        Task {
            guard !autoplayCancelled, prefs.autoplayNext else {
                await finish(userRequested: false)
                return
            }
            guard !autoplayInFlight else { return }
            autoplayInFlight = true
            let started = await advanceToNext()
            autoplayInFlight = false
            if !started { await finish(userRequested: false) }
        }
    }
}
