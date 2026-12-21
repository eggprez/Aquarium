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
            throughputIsFresh: throughput.isFresh(within: 45)
        )
        maybeAdapt()
        maybeCheckSpeed()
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
        guard waiting else { endStall(); return }
        // The opening hold, a pause, or a stall already counted: none of
        // them is a new one.
        guard !stallCounted, !isOpening, !isPaused, adaptsQuality, isActive, !isLocal, !isExternal else { return }
        stallCounted = true
        Self.log.info("stall at \(Quality.label(for: self.currentBitrate), privacy: .public)")
        adaptive.noteStall()
        maybeAdapt()
        let mine = generation
        stallWatch?.cancel()
        stallWatch = Task { [weak self] in
            var stalledFor: TimeInterval = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isActive, self.stallCounted,
                      self.generation == mine else { return }
                // Paused by the viewer, the wait isn't the network's.
                if self.isPaused || self.isOpening { continue }
                // The clock has stopped, so the position tick that usually
                // asks the engine what the line carries has too.
                self.collectLinkReading()
                stalledFor += 1
                if self.adaptive.noteStillStalled(for: stalledFor) {
                    self.maybeAdapt()
                    return
                }
            }
        }
    }

    /// Two things the engine never reports, watched for on a clock of this
    /// model's own while Auto is choosing the quality.
    ///
    /// A picture that has stopped with the engine still saying "playing":
    /// AVPlayer does this on a stream far bigger than the line — no stall
    /// flag, no time ticks, so neither `noteBuffering` nor `sample` ever
    /// hears of it, and it sat frozen for a minute and a half. Counted here
    /// as the long stall it is.
    ///
    /// And a stream Auto stepped down to that won't open: see
    /// `AdaptiveQuality.noteSlowOpening`.
    func watchProgress() {
        progressWatch?.cancel()
        progressWatch = nil
        let afterAutoDrop = openingAfterAutoDrop
        openingAfterAutoDrop = false
        guard adaptsQuality, isActive, !isLocal, !isExternal, !isLive else { return }
        let mine = generation
        progressWatch = Task { [weak self] in
            var openingFor: TimeInterval = 0
            var frozenFor: TimeInterval = 0
            var last: Double = -1
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, self.isActive, self.generation == mine,
                      self.errorMessage == nil else { return }
                guard self.adaptsQuality else { continue }
                if self.isOpening {
                    frozenFor = 0
                    guard afterAutoDrop else { continue }
                    openingFor += 2
                    if self.adaptive.noteSlowOpening(for: openingFor) {
                        Self.log.notice("no picture \(Int(openingFor)) s after stepping down; stepping down again")
                        self.maybeAdapt()
                        return
                    }
                    continue
                }
                let shouldBeMoving = !self.isPaused && !self.isBuffering && !self.stallCounted
                    && self.duration > 0 && self.duration - self.position > 2
                if shouldBeMoving, abs(self.position - last) < 0.05 { frozenFor += 2 } else { frozenFor = 0 }
                last = self.position
                if frozenFor >= 8, self.adaptive.noteStillStalled(for: frozenFor) {
                    Self.log.notice("picture stopped for \(Int(frozenFor)) s with nothing reported; counted as a stall")
                    self.maybeAdapt()
                    return
                }
            }
        }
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
    /// down, with a cut.
    var offersSmallerStream: Bool {
        streamIsStarved && errorMessage == nil && handingOverFrom == nil
            && currentBitrate != Quality.choices.last?.maxBitrate
    }

    func endStall() {
        if stallCounted { Self.log.info("stall over") }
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

    func handleReachedEnd() {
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
        if !isLocal, !isExternal, duration > 0, position < duration - Self.earlyEndMargin {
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
