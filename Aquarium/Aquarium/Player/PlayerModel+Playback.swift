//  Starting, reopening and recovering streams, on every platform and either
//  engine. Lifted from the old AVPlayer `PlayerModel` with the AVFoundation
//  mechanics moved behind the engine — where it used to install an
//  `AVPlayerItem` and hang observers off it, it now builds an
//  `EngineLoadRequest` and lets the engine do that and report back — and with
//  what the old Apple TV model did on top folded in: the display asked to
//  match the film's frame rate before the file opens, the opening and seek
//  watchdogs that restart a stalled audio output, the sync clips, and the
//  black cover over the last title's final frame while the next one opens.
//  What differs by engine is asked of `capabilities`; what differs by
//  platform is the display, which only the Apple TV can switch.

import Foundation
import OSLog
import QuartzCore

extension PlayerModel {
    /// The furthest ahead of the playhead a replacement stream is opened.
    static let handoverLead: Double = 12
    /// And the nearest, and where it is opened before any has been timed.
    static let handoverLeadFloor: Double = 4
    static let handoverLeadUntimed: Double = 10

    /// How far ahead of the playhead a replacement stream is opened: the
    /// point the picture changes streams at, since a transcode begins where
    /// it was asked to and has nothing before it.
    ///
    /// As near as the new stream can be ready by — what the last one took to
    /// line up, and a little — so the change comes as soon as it can be made
    /// rather than a fixed twelve seconds on. And inside what the stream
    /// playing already holds (`runway`, seconds read ahead of the picture):
    /// that is the time there is to line the new one up in without the old
    /// one fetching another byte, which on a line that has just slowed is
    /// the whole point of changing. A stream that takes longer than this
    /// allows is not waited for at the point; the engine moves the point
    /// ahead of the picture once it is ready (`AVEngine.handOver`).
    static func handoverLead(runway: Double, lastLineUp: TimeInterval?) -> Double {
        let expected = min(max(lastLineUp.map { $0 + 2 } ?? handoverLeadUntimed, handoverLeadFloor + 1), handoverLead)
        guard runway > 0 else { return expected }
        return min(expected, max(runway - 2, handoverLeadFloor))
    }
    /// How close to the end the next title's stream is asked for.
    static let prefetchLead: Double = 90
    static let streamRecoveryLimit = 2
    /// Playing this long since the last recovery gives the budget back.
    nonisolated static let recoveryBudgetRefill: TimeInterval = 120

    private func streamHints(for source: MediaSource?) -> [EngineTrackHint] {
        guard let source else { return [] }
        return source.streams.compactMap { stream in
            guard let index = stream.Index, let type = stream.type else { return nil }
            let kind: EngineTrack.Kind
            switch type {
            case "Audio": kind = .audio
            case "Subtitle": kind = .subtitle
            default: return nil
            }
            return EngineTrackHint(
                fileIndex: index, kind: kind, title: stream.DisplayTitle, language: stream.Language,
                isForced: stream.isForced, isExternal: stream.IsExternal ?? false, isImage: stream.isImageSubtitle
            )
        }
    }

    func engineLoad(
        url: URL, startAt: Double, headers: [String: String], paused: Bool = false,
        live: Bool = false, loop: Bool = false, hints: [EngineTrackHint] = [], prepared: (any PreparedStream)? = nil,
        encoded: Bool = false
    ) {
        // The stream before has had its say about the connection, and a
        // stall counted on it ended with it.
        clearStarvation()
        stallLeftBehind()
        currentStreamURL = url
        lastVariantBitrate = nil
        // Already on AirPlay when the title starts: no offset from the top.
        refreshAirPlayHold(rebuilding: false)
        engine?.audioDelay = appliedAudioDelay
        #if os(tvOS)
        engine?.setDisplayRefreshRate(DisplayMatch.matchedRate)
        #endif
        var request = EngineLoadRequest(url: url, headers: headers, startAt: startAt, paused: paused, live: live)
        request.loop = loop
        request.hints = hints
        request.stereoOnly = prefs.stereoDownmix
        request.prepared = prepared
        request.primesEncode = encoded
        if let retried = tailRetryItemId, retried == item?.Id, !isLocal, !isExternal {
            request.readAhead = Self.missingTailReadAhead
        }
        awaitingLoad = false
        outgoingQuiesced = false
        // Watching together: what the group last said is carried out on
        // this stream once it has a frame up.
        if group != nil { groupOrderAwaitsFrame = true }
        // The session goes active before the sound starts. AVPlayer does
        // this itself; mpv's audio unit started into a session nothing had
        // activated, so the system never took the stage from whatever else
        // was playing — music carried on under the film, and the lock
        // screen's transport didn't show it. Only `resume` had activated it.
        if !paused { reactivateAudioSession() }
        // What the stream before had read ahead says nothing of this one.
        // Left standing, it had `watchOpening` take every change of stream
        // slower than its recovery point for a stalled audio output: a
        // download read to its end looked like 5,000 seconds in hand.
        buffered = 0
        engine?.load(request)
        // Every stream begins the way it was asked for. The engine only
        // reports a change of its pause flag, and mpv's doesn't change when
        // a file replaces one that was playing — while the model's did, when
        // the outgoing stream was quiesced.
        isPaused = paused
        isOpening = true
        if live { armLiveWatchdog() }
        watchOpening(generation)
    }

    /// The last title's final frame is still on the layer: covered until
    /// this one's first frame, and the engine told to stop rather than left
    /// playing it (with its sound) while the server builds the replacement.
    /// Only for a different title — the same one reopened for a track or a
    /// quality plays on until the new file is in — and only on an engine
    /// that would otherwise play on; AVPlayer is quiesced with its last
    /// frame left under the loading card, as it always was.
    private func coverOutgoingPicture(forNewTitle newTitle: Bool) {
        guard newTitle, engine?.capabilities.contains(.playsOnWhileReloading) == true else { return }
        engine?.stop()
        pictureIsStale = true
    }

    /// Ask the television to switch to the film's frame rate before the file
    /// opens: a switch blanks the set for a second or two, better spent
    /// before the first frame than over it. Nothing off the Apple TV.
    private func matchDisplay(to source: MediaSource?) async {
        #if os(tvOS)
        guard let video = source?.streams.first(where: { $0.type == "Video" }),
              let rate = video.RealFrameRate ?? video.AverageFrameRate else { return }
        displayRequested = true
        await DisplayMatch.request(
            rate: rate, codec: video.Codec,
            size: CGSize(width: video.Width ?? 0, height: video.Height ?? 0))
        #endif
    }

    // MARK: - Starting playback

    func play(item: BaseItem, options: StreamOptions = .init(), meta: StartMeta = .init()) async {
        #if !os(tvOS)
        // A copy on this device is played in preference to the server.
        if let record = downloadToPlay(for: item, options: options, meta: meta) {
            let start: Double = {
                if let explicit = options.startSeconds { return explicit.isFinite ? max(0, explicit) : 0 }
                // Where the page's item says it was left, when that is newer.
                return options.resume && prefs.resumePlayback
                    ? DownloadManager.shared.resumeSeconds(of: record, asShownBy: item) : 0
            }()
            playLocal(record, startAt: start)
            return
        }
        #endif

        // An engine the viewer asked for was asked for on the title before.
        if self.item?.Id != item.Id {
            engineOverride = nil
            returnsToMPV = false
            sdrTitleId = nil
        }

        // A rung asked for by hand on the way in holds for the sitting; any
        // other fresh start drops it. Reopens of the title (a quality, a
        // track, a recovery) and the next episode keep what there was.
        if !meta.inherited, self.item?.Id != item.Id || !isActive {
            qualityPinned = options.bitrateIsChosen
            sdrTitleId = nil
        }

        // Under Auto, a title that came without its media sources (a card in
        // a grid, a search result, the queue) learns them before anything is
        // worked out from them.
        var item = item
        if needsSources(item, options: options) {
            Self.sourceAsks &+= 1
            let ask = Self.sourceAsks, before = generation
            let learnt = await learnSources(of: item)
            // Overtaken while it was asked: a later start is the one wanted.
            guard ask == Self.sourceAsks, generation == before else { return }
            if let learnt { item = learnt }
        }

        var opts = options
        // A version belongs to its title: one carried over from another (the
        // episode before, by way of `options`) is not this one's.
        if let wanted = opts.mediaSourceId, opts.live
            || (self.item?.Id != item.Id && !(item.MediaSources?.contains { $0.Id == wanted } ?? false)) {
            opts.mediaSourceId = nil
        }
        // A server that won't convert video for this account sends the
        // original whatever is asked, so nothing else is asked for and the
        // player says so. Live TV is left alone: the server converts a
        // channel whatever the account's switches say.
        let converts = opts.live || canConvertVideo
        if !converts {
            opts.maxBitrate = nil
            opts.forceFullEncode = false
        } else if opts.maxBitrate == nil, !opts.bitrateIsChosen, !opts.live, let opening = prefs.openingBitrate,
           !meta.inherited {
            opts.maxBitrate = opening
        } else if adaptsQuality, opts.maxBitrate == nil, !opts.bitrateIsChosen, !opts.live, !meta.inherited {
            // Auto opens on a transcode, never the file: the top one, at the
            // file's own size, until the speed check says otherwise.
            opts.maxBitrate = Quality.autoTop(for: Self.version(of: item, opts.mediaSourceId))
        } else if meta.inherited {
            // Another title following this one: the rung comes with it as
            // far as it means the same thing there (`carriedBitrate`).
            opts.maxBitrate = carriedBitrate(to: item, options: opts)
        }
        // Whether this is the next title under Auto, for the policy: its
        // ceiling is this title's top, not the last one's.
        let followsAnother = meta.inherited && adaptsQuality && !opts.live && !isLocal && isActive
            && self.item != nil && self.item?.Id != item.Id
        let requestedBitrate = opts.maxBitrate
        if !opts.live, let cap = powerCapBitrate, Quality.rungIndex(opts.maxBitrate) < Quality.rungIndex(cap) {
            opts.maxBitrate = cap
        }

        if !opts.live, let source = Self.version(of: item, opts.mediaSourceId), !source.streams.isEmpty,
           (self.item?.Id != item.Id && !meta.leavingDownloadForTrack)
            || (opts.audioStreamIndex == nil && opts.subtitleStreamIndex == nil) {
            let wanted = preferredStreams(in: source, seriesId: item.SeriesId)
            opts.audioStreamIndex = wanted.audio
            opts.subtitleStreamIndex = wanted.subtitle
        }

        // Which engine, before the server is asked: the device profile is the
        // engine's. A change of engine is a plain reopen — the old picture
        // cannot be left up while the other engine's stream is built.
        let kind = chooseEngine(for: item, options: opts)
        let sameEngine = engine?.kind == kind

        // Whether there is a picture on screen right now, of this very title,
        // worth leaving there while its replacement is built.
        // Paused, a move of Auto's is lined up behind the still all the same
        // and made once the picture moves again.
        let pausedMove = meta.notice != nil && isPaused && group == nil && engine?.transport == .paused
        let streamIsPlaying = sameEngine && isActive && !isOpening && !isBuffering
            && errorMessage == nil && !isLocal && !isExternal && !isLive
            && (engine?.transport == .playing || pausedMove)
            && self.item?.Id == item.Id && !options.live

        guard let engine = makeEngine(kind) else {
            errorMessage = "The player couldn't start."
            isActive = true
            return
        }

        // The same title asked for again — another quality, another track —
        // is still the viewer's sitting: paused stays paused, and "Stop after
        // this episode" stays on. Both used to be lost to the reopen. Not
        // after an error, where asking again means play it. While an earlier
        // reopen is still on its way the pause flag is the quiesce's, not the
        // viewer's, and the answer is the one that reopen was given.
        let sameSitting = isActive && self.item?.Id == item.Id && !isLocal && !isExternal
        // Watching together, a title opens paused and the group says when.
        let staysPaused = !opts.live && (group?.holdsNewStreams == true
            || sameSitting && errorMessage == nil && (outgoingQuiesced ? reopensPaused : isPaused))
        let keepsStopAfter = sameSitting && autoplayCancelled
        reopensPaused = staysPaused
        // The same viewing, already counted by the server: the reopen must
        // not be reported as another start, or every quality, track or
        // recovery adds a play.
        let continuesViewing = sameSitting && !opts.live && viewing.continues(item.Id)

        MusicPlayer.shared.yield()
        shuffleSeries = nil
        errorMessage = nil
        clearStarvation()
        endLineWatch()
        noVideoTrack = false
        noVideoDetail = nil
        // A stream that failed while a move was being announced, or before
        // it could be, is reopened at the quality moved to: still said.
        let notice = meta.notice ?? (meta.recovering && self.item?.Id == item.Id ? unfinishedBitrateNotice : nil)
        clearBitrateNotice()

        let startSeconds = startSeconds(for: item, options: opts)

        let handoverLead = Self.handoverLead(runway: buffered - position, lastLineUp: lastHandoverLineUp)
        let canHandOver = streamIsPlaying && !meta.forTracks && !meta.atOnce
            && startSeconds > 1 && duration > 0
            && startSeconds + Self.handoverLead < duration - 30
        // Handed over, the notice waits until the swap is three seconds off.
        if let notice {
            announceMove(notice, handOverAt: canHandOver ? startSeconds + handoverLead : nil)
        }
        // And the pill and the Quality card stay on what is playing.
        if canHandOver, sameSitting { handingOverFrom = HandingOver(bitrate: currentBitrate) }
        // What is playing, for an Auto climb whose new stream can't be lined up.
        let climbingFrom = (options: self.options, bitrate: self.currentBitrate, tracksApplied: self.tracksApplied)

        if !canHandOver {
            let showedNothing = isOpening
            quiesceOutgoingStream()
            coverOutgoingPicture(forNewTitle: self.item?.Id != item.Id)
            // An opening given up on has no picture to leave up, and read on
            // it takes the line from the stream replacing it.
            if showedNothing, engine.capabilities.contains(.playsOnWhileReloading) { engine.stop() }
            // Whatever the engine says between now and the load is about the
            // file before, and would be taken for the new one's first frame.
            awaitingLoad = true
        }

        if self.item?.SeriesId != item.SeriesId { episodeQueue = nil }

        if self.item?.Id != item.Id {
            tailRetryItemId = nil
            setSelectedAudioTrack(nil)
            setSelectedSubtitleTrack(nil)
            pendingTrackChoice = nil
            transcodingForSubtitle = meta.carriesSubtitleTranscode && opts.forceTranscode
            endDrawnSubtitle()
            undrawableSubtitles = []
        }

        let outgoingReport = source != nil && !isLocal && !isExternal ? report(paused: true) : nil
        // The version the chosen tracks are counted in, which the server
        // has to be told or it ignores them: the item's own where it lists
        // one, else the one already playing when this is the same title.
        // Not for a channel, whose source is opened by the asking.
        // A version picked is the one asked for, and so played.
        let trackSourceId: String? = opts.live ? nil
            : opts.mediaSourceId
                ?? item.MediaSources?.first?.Id
                ?? (self.item?.Id == item.Id && !isLocal && !isExternal ? source?.mediaSourceId : nil)

        // The last title's clock belongs to the last title. Left in place,
        // a failed open shows it over this one, and Try again starts this one
        // at the last one's end.
        if self.item?.Id != item.Id {
            position = 0
            duration = 0
        }
        self.item = item
        self.options = opts
        self.isLocal = false
        self.isExternal = false
        self.externalChannel = nil
        if !meta.reopening { resetLiveRecovery() }
        endLocalSession()
        self.localRecordId = nil
        self.isLive = opts.live
        self.autoplayCancelled = keepsStopAfter
        self.tracksApplied = false
        self.wantedTracks = (opts.audioStreamIndex, opts.subtitleStreamIndex)
        self.upcoming = []
        self.upNextChecked = false
        self.upNextSettled = false
        self.prefetchAttempted = false
        self.title = Self.displayTitle(item)
        self.subtitle = item.isEpisode ? (item.SeriesName ?? "") : Format.itemSubtitle(item)
        self.artworkURL = Artwork.url(item, type: "Primary", width: 600)
        self.currentBitrate = opts.maxBitrate
        self.isActive = true
        #if !os(tvOS)
        if opts.live {
            PlaybackHandoff.shared.end()
        } else {
            PlaybackHandoff.shared.begin(item: item, position: startSeconds)
        }
        #endif
        self.isBuffering = !canHandOver
        if !meta.recovering && !meta.reopening {
            streamRecoveries = 0
            lastRecoveryAt = nil
        }
        generation &+= 1
        let mine = generation
        resolvingGeneration = mine
        linedUpSession = nil

        // The speed check, with the player up and its quality pill turning.
        // Not the ceiling: Auto may still climb past what it picked.
        let checkAsked = Date()
        let fit = await speedCheckedOpening(for: item, options: opts, meta: meta)
        // An opening of Auto's own choosing that no check has just fitted to
        // the line is judged while it opens (`AdaptiveQuality.judgesOpening`):
        // its top for a title started afresh, or the rung carried to the next
        // one. A fit made from what an earlier episode remembered is no fresh
        // look at the line, so that opening is judged too.
        let justChecked = fit != nil && (speedMemory?.at ?? .distantPast) >= checkAsked
        // And so is a stream reopened after it failed: the line that failed
        // it is the line it reopens on, and left unjudged it was given as
        // long as it took at the same rung, with a cooldown it hadn't earned
        // to follow.
        let judgedOpening = Self.opensJudged(
            auto: adaptsQuality, live: opts.live, justChecked: justChecked,
            ownChoice: !meta.inherited && !options.bitrateIsChosen, followsAnother: followsAnother,
            recovering: meta.followsFailure)
        if let fit {
            guard generation == mine else { return }
            var fitted = opts
            fitted.maxBitrate = fit
            if let cap = powerCapBitrate, Quality.rungIndex(fitted.maxBitrate) < Quality.rungIndex(cap) {
                fitted.maxBitrate = cap
            }
            // The engine was picked for the stream as it stood. A fit that
            // would have picked the other one is left alone rather than
            // played on the wrong engine.
            if chooseEngine(for: item, options: fitted) == kind {
                opts = fitted
                self.options = opts
                self.currentBitrate = opts.maxBitrate
            }
        }

        // The original by choice is timed too, only to say when the line
        // looks too slow for it.
        let lineMeasured = await lineCheckedOpening(
            for: item, fresh: !canHandOver && !sameSitting && !meta.followsFailure, inherited: meta.inherited)
        guard generation == mine else { return }

        let handoverTarget = startSeconds + handoverLead
        let requestedStart = canHandOver ? handoverTarget : startSeconds
        let requestedTicks = Int64(requestedStart * 10_000_000)
        SharePlayCoordinator.shared.playerStarted(item, at: requestedStart)
        SyncPlayCoordinator.shared.playerStarted(item, at: requestedStart)

        do {
            let src: PlaybackSource
            var prepared: (any PreparedStream)?
            if let ready = takePrefetched(for: item, options: opts, startTicks: requestedTicks, inherited: meta.inherited, engine: kind) {
                src = ready.source
                prepared = ready.prepared
            } else {
                let asked = opts
                func ask() async throws -> PlaybackSource {
                    try await client.resolvePlayback(
                        itemId: item.Id, maxBitrate: asked.maxBitrate,
                        forceTranscode: asked.forceTranscode || asked.forceFullEncode || asked.maxBitrate != nil,
                        live: asked.live, startTicks: requestedTicks, fullEncode: asked.forceFullEncode,
                        audioStreamIndex: asked.audioStreamIndex,
                        // A subtitle the app draws is left out of the stream.
                        subtitleStreamIndex: subtitleForStream(
                            asked.subtitleStreamIndex, item: item, sourceId: asked.mediaSourceId, engine: kind, live: asked.live),
                        mediaSourceId: trackSourceId,
                        copiesUpTo: autoTopCeiling(for: item, options: asked),
                        sdrOnly: keepsSDR(for: item, options: asked),
                        engine: kind
                    )
                }
                do {
                    src = try await ask()
                } catch where canHandOver && Self.isUnreachable(error) {
                    // One request lost — a pooled connection gone stale is
                    // enough — with the picture still playing: asked again.
                    try? await Task.sleep(for: .milliseconds(500))
                    guard generation == mine else { return }
                    src = try await ask()
                }
            }
            guard generation == mine else {
                prepared?.cancel()
                await release(src)
                return
            }
            resolvingGeneration = nil
            let previous = self.source
            let hints = streamHints(for: src.mediaSource)

            // A transcode, or the file itself where no audio offset has to be
            // built into it: the climb back to the original is a change of
            // stream like any other, and cut over it stood still while the
            // file opened.
            if canHandOver, src.isTranscode || appliedAudioDelay == 0 {
                awaitingLoad = false
                engine.audioDelay = appliedAudioDelay
                var request = EngineLoadRequest(
                    url: src.url, headers: client.authHeaders(for: src.url), startAt: handoverTarget)
                request.hints = hints
                request.stereoOnly = prefs.stereoDownmix
                request.eager = meta.notice?.isUp != true
                request.primesEncode = src.isTranscode
                let handoverBegan = Date()
                Self.log.info("handing over to \(Quality.label(for: opts.maxBitrate), privacy: .public) at \(handoverTarget, format: .fixed(precision: 1), privacy: .public), \(handoverLead, format: .fixed(precision: 1), privacy: .public) s ahead with \(self.buffered - self.position, format: .fixed(precision: 1), privacy: .public) s read ahead")
                request.onLinedUp = { [weak self] point in
                    // Ready after all: not thrown away for having been late.
                    self?.handOverGivenUp = false
                    guard let self, self.generation == mine else { return }
                    let took = Date().timeIntervalSince(handoverBegan)
                    self.lastHandoverLineUp = took
                    Self.log.info("hand-over lined up in \(took, format: .fixed(precision: 1), privacy: .public) s, opened \(handoverLead, format: .fixed(precision: 1), privacy: .public) s ahead")
                    self.moveLinedUp(at: point)
                }
                let isAutoMove = meta.inherited && meta.notice != nil
                request.isAbandoned = { [weak self] in
                    guard let self else { return true }
                    return self.handOverShouldYield
                        || (isAutoMove && (self.autoMoveShouldYield || self.handOverGivenUp))
                }
                handOverGivenUp = false
                linedUpSession = src.isTranscode ? src.playSessionId : nil
                let handOver = await engine.handOver(to: request, at: handoverTarget)
                if generation == mine { linedUpSession = nil }
                if handOver == .made {
                    // Overtaken while the new stream was being lined up: a
                    // later choice is on its way, and taking this one as the
                    // source put a stale stream in place and left the next
                    // to wait out a full reload.
                    guard generation == mine else {
                        await release(src)
                        return
                    }
                    currentStreamURL = src.url
                    self.source = src
                    self.isTranscoding = src.isTranscode
                    lastVariantBitrate = nil
                    setAudioDelayApplied(false)
                    if let previous, previous.isTranscode, previous.playSessionId != src.playSessionId {
                        await client.stopTranscode(playSessionId: previous.playSessionId)
                    }
                    moveStreamAppeared(by: .handOver)
                    // What was said of the connection was said of the
                    // stream just left, and a stall counted on it (the
                    // picture held for this swap) ended with it.
                    clearStarvation()
                    stallLeftBehind()
                    // The policy starts on the new stream now, while it is
                    // new: the two requests below can take seconds on the
                    // very line a step down was for, and begun after them it
                    // threw away the stalls of those seconds and timed the
                    // start-up grace and the cooldown from their end.
                    adaptive.begin(
                        inherited: meta.inherited, ceiling: requestedBitrate, powerCap: powerCapBitrate,
                        untouched: Quality.untouchedRung(for: src.mediaSource),
                        top: Quality.autoTop(for: src.mediaSource),
                        topNeed: noteSDRKept(for: item, options: opts) ? nil : Quality.autoTopNeed(for: src.mediaSource),
                        checks: checksSpeed,
                        chosen: qualityPinned, newTitle: followsAnother)
                    beginLineWatch()
                    await loadExtras(for: item)
                    guard generation == mine else { return }
                    await reportStreamOpened(item, paused: isPaused, continuesViewing: continuesViewing, outgoing: outgoingReport)
                    watchProgress()
                    return
                }
                // An Auto climb the line couldn't line up in time: the stream
                // playing is the one the line carries, so it stays. Cut over
                // to the bigger one instead, as a step down rightly is, and a
                // line that fell as the climb began froze the picture for
                // most of a minute while a 10 Mbps stream opened over 5.
                if generation == mine, handOver == .failed, meta.inherited, meta.notice?.isUp == true {
                    self.options = climbingFrom.options
                    self.currentBitrate = climbingFrom.bitrate
                    // The same stream with the same tracks on: left to look
                    // unsettled, it held the next change up for 20 s.
                    self.tracksApplied = climbingFrom.tracksApplied
                    clearBitrateNotice()
                    if handOverShouldYield || autoMoveShouldYield {
                        adaptive.noteClimbAbandoned()
                    } else {
                        adaptive.noteClimbFailed(currentBitrate: climbingFrom.bitrate)
                    }
                    Self.log.notice("climb not made; staying at \(Quality.label(for: climbingFrom.bitrate), privacy: .public)")
                    await release(src)
                    return
                }
                // A step down of Auto's that a further step down overtook
                // while it was being lined up (`autoMoveShouldYield`): not
                // cut over to. The stream it was leaving stays, stopped or
                // not, for the moment it takes the next one to be asked for;
                // the policy has already counted that one, so it is told
                // nothing about this.
                if generation == mine, handOver != .made, isAutoMove, handOverGivenUp {
                    Self.log.notice("picture held \(Int(Self.heldHandOverPatience)) s for the hand-over to \(Quality.label(for: requestedBitrate), privacy: .public); reopening there instead")
                }
                if generation == mine, handOver != .made, isAutoMove, autoMoveShouldYield {
                    self.options = climbingFrom.options
                    self.currentBitrate = climbingFrom.bitrate
                    self.tracksApplied = climbingFrom.tracksApplied
                    clearBitrateNotice()
                    Self.log.notice("step down to \(Quality.label(for: requestedBitrate), privacy: .public) given up for a further one")
                    await release(src)
                    return
                }
            }
            guard generation == mine else {
                prepared?.cancel()
                await release(src)
                return
            }
            if !canHandOver {
                await matchDisplay(to: src.mediaSource)
                guard generation == mine else {
                    prepared?.cancel()
                    await release(src)
                    return
                }
            }
            self.isBuffering = true
            self.source = src
            self.isTranscoding = src.isTranscode
            // Asked for no subtitle, the server may have painted its own
            // choice in all the same. Taken as the choice, so the menu ticks
            // what is on the screen and Off asks for a stream without it;
            // left alone, the menu said Off over a subtitle Off couldn't
            // remove (2026-11-29).
            if opts.subtitleStreamIndex == nil, let burned = src.burnedInSubtitle {
                self.options.subtitleStreamIndex = burned
                Self.log.info("the server painted subtitle \(burned) in unasked; taking it as the choice")
            }
            Self.log.notice("opening \(item.Id, privacy: .public) on \(kind.title, privacy: .public): \(src.isTranscode ? "transcode" : "original", privacy: .public), container \(src.mediaSource.Container ?? "none", privacy: .public)")
            #if DEBUG
            let sent = URLComponents(url: src.url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name.caseInsensitiveCompare("AudioStreamIndex") == .orderedSame }?.value ?? "none"
            Self.log.info("tracks asked: audio \(opts.audioStreamIndex.map(String.init) ?? "nil", privacy: .public) subtitle \(opts.subtitleStreamIndex.map(String.init) ?? "nil", privacy: .public); address says audio \(sent, privacy: .public); prefetched \(prepared != nil)")
            if let asked = opts.subtitleStreamIndex, asked >= 0,
               let wanted = src.mediaSource.subtitleStreams.first(where: { $0.Index == asked }) {
                Self.log.info("subtitle \(asked) comes as \(wanted.DeliveryMethod ?? "nothing said", privacy: .public), address \(wanted.DeliveryUrl == nil ? "none" : "given", privacy: .public)")
            }
            #endif

            if canHandOver { moveBecameCutOver() }
            // The hand-over fell through, and may have waited a while to: the
            // pause that counts is the one now, not the one it began under.
            let opensPaused = canHandOver ? isPaused : staysPaused
            let resumeAt = canHandOver ? max(startSeconds, position) : startSeconds
            expectedStart = !opts.live && resumeAt > 5 ? resumeAt : nil
            sameTitleReopenedAt = sameSitting ? Date() : nil
            let loadedAt = Date()
            engineLoad(
                url: src.url, startAt: opts.live ? 0 : resumeAt,
                headers: client.authHeaders(for: src.url), paused: opensPaused,
                live: opts.live, hints: hints, prepared: prepared, encoded: src.isTranscode)
            beginLineWatch(measured: lineMeasured)

            if let previous, previous.isTranscode, previous.playSessionId != src.playSessionId {
                stopTranscode(previous.playSessionId, onceLetGoBy: engine)
            }
            if let stale = previous?.mediaSource.LiveStreamId, !stale.isEmpty,
               stale != src.mediaSource.LiveStreamId {
                await client.closeLiveStream(id: stale)
            }
            await loadExtras(for: item)
            guard generation == mine else { return }
            await reportStreamOpened(item, paused: isPaused, continuesViewing: continuesViewing, outgoing: outgoingReport)
            adaptive.begin(
                inherited: meta.inherited, ceiling: requestedBitrate, powerCap: powerCapBitrate,
                untouched: Quality.untouchedRung(for: src.mediaSource),
                top: Quality.autoTop(for: src.mediaSource),
                topNeed: noteSDRKept(for: item, options: opts) ? nil : Quality.autoTopNeed(for: src.mediaSource),
                checks: checksSpeed,
                chosen: qualityPinned, newTitle: followsAnother,
                // Not once the picture is already up: these awaits can
                // outlast a quick opening.
                judged: judgedOpening && isOpening)
            watchProgress(openingSince: loadedAt)
        } catch {
            guard generation == mine else { return }
            resolvingGeneration = nil
            awaitingLoad = false
            clearBitrateNotice()
            // A move of Auto's own the server couldn't be asked for: nobody
            // is waiting on it, and the stream playing plays on. It was
            // stopped for "This didn't play" with eight seconds in hand
            // (2026-12-11). If that stream fails too, its own recovery says so.
            if canHandOver, meta.inherited, let move = meta.notice {
                self.options = climbingFrom.options
                self.currentBitrate = climbingFrom.bitrate
                self.tracksApplied = climbingFrom.tracksApplied
                adaptive.noteMoveNotMade(wasDown: !move.isUp)
                openingAfterAutoDrop = false
                Self.log.error("auto move not made, the server didn't answer; staying at \(Quality.label(for: climbingFrom.bitrate), privacy: .public): \(error.localizedDescription, privacy: .private)")
                return
            }
            if canHandOver { quiesceOutgoingStream() }
            if !canHandOver, let stale = source {
                source = nil
                isTranscoding = false
                // A reopen of the title being watched that failed is not the
                // end of watching it: the error card is still the viewing,
                // and closing it sends the one stopped report. Only a title
                // that this open was replacing ends here.
                let ends = outgoingReport != nil && !continuesViewing && viewing.close()
                Task {
                    if ends, let outgoingReport { await client.reportPlaybackStopped(outgoingReport) }
                    await release(stale)
                }
            }
            NowPlaying.shared.clear()
            pendingTrackChoice = nil
            Self.log.error(
                "start failed \(item.Id, privacy: .public) live=\(opts.live) reopening=\(meta.reopening): \(error.localizedDescription, privacy: .private)")
            errorMessage = error.localizedDescription
            isBuffering = false
            isOpening = false
        }
    }

    /// Whether an opening is judged while it opens
    /// (`AdaptiveQuality.judgesOpening`): Auto choosing, no speed check
    /// just made for it, and the rung either Auto's own for a title started
    /// afresh, carried to the next title, or asked for again after the
    /// stream failed.
    nonisolated static func opensJudged(
        auto: Bool, live: Bool, justChecked: Bool, ownChoice: Bool, followsAnother: Bool, recovering: Bool
    ) -> Bool {
        auto && !live && !justChecked && (ownChoice || followsAnother || recovering)
    }

    private static func isUnreachable(_ error: any Error) -> Bool {
        if case APIError.offline = error { return true }
        return false
    }

    /// Whether `item` is to learn its media sources before it is played.
    /// Lists leave them out (`JellyfinClient.listFields`), and a title
    /// played straight from one (a card's menu, a search result, the queue)
    /// was taken for a 4K file of unknown weight: Auto's top was 36 Mbps and
    /// so was the most the server might copy, so a heavier file was
    /// re-encoded and a 1080p title's pill read "4K". Only under Auto,
    /// which is what reads them before the stream is asked for, and never
    /// for a channel, with no server to ask, or for the title already
    /// playing: reopened for a quality or a recovery, it is not kept
    /// waiting on a question that went unanswered when it opened.
    func needsSources(_ item: BaseItem, options: StreamOptions) -> Bool {
        adaptsQuality && canConvertVideo && !options.live && !client.isOffline
            && item.MediaSources?.isEmpty != false
            && !(isActive && self.item?.Id == item.Id)
    }

    /// `item` with its media sources, asked of the server in one small
    /// request, or nil when the server doesn't say in time: the title then
    /// opens as it always did. What was learnt is kept a short while, so
    /// the stream fetched ahead for the next title and the start that
    /// follows ask once between them.
    func learnSources(of item: BaseItem) async -> BaseItem? {
        var learnt = item
        if let kept = Self.learntSources, kept.itemId == item.Id, Date().timeIntervalSince(kept.at) < 300 {
            learnt.MediaSources = kept.sources
            return learnt
        }
        let id = item.Id, patience = Self.sourcePatience
        let sources = await withTaskGroup(of: [MediaSource]?.self) { group in
            group.addTask { try? await JellyfinClient.shared.item(id).MediaSources }
            group.addTask {
                try? await Task.sleep(for: patience)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let sources, !sources.isEmpty else { return nil }
        Self.learntSources = (id, sources, Date())
        learnt.MediaSources = sources
        return learnt
    }

    /// How long a start waits to learn a title's sources.
    private static let sourcePatience: Duration = .seconds(4)
    /// The sources last learnt, and whose they are.
    static var learntSources: (itemId: String, sources: [MediaSource], at: Date)?
    /// Counts the starts that stopped to ask, so one overtaken gives way.
    private static var sourceAsks = 0

    /// The version of `item` asked for, else its first: the one whose tracks
    /// the track choice is made among.
    static func version(of item: BaseItem, _ mediaSourceId: String?) -> MediaSource? {
        mediaSourceId.flatMap { id in item.MediaSources?.first { $0.Id == id } } ?? item.MediaSources?.first
    }

    /// A start report is what adds to the server's PlayCount, so a stream
    /// reopened in the middle of a viewing only says where it is. A
    /// different title opened over one still being watched ends that one
    /// here, once, before this one starts. See `ViewingLedger`.
    private func reportStreamOpened(_ item: BaseItem, paused: Bool, continuesViewing: Bool,
                                    outgoing: PlaybackReport?) async {
        if !continuesViewing, let outgoing, outgoing.ItemId != item.Id, viewing.close() {
            await client.reportPlaybackStopped(outgoing)
        }
        switch viewing.streamOpened(itemId: item.Id, continuesViewing: continuesViewing) {
        case .progress: await client.reportPlaybackProgress(report(paused: paused))
        case .start: await client.reportPlaybackStart(report(paused: paused))
        }
    }

    // MARK: - Downloads

    #if !os(tvOS)
    private func downloadToPlay(for item: BaseItem, options: StreamOptions, meta: StartMeta) -> DownloadRecord? {
        guard !options.live, !meta.recovering, !meta.reopening, !meta.leavingDownloadForTrack else { return nil }
        // Watching together, everyone is on the server's stream: a download
        // is a different file to the coordinator, and plays to its own clock.
        if isWatchingTogether, !JellyfinClient.shared.isOffline { return nil }
        if isActive, !isLocal, self.item?.Id == item.Id { return nil }
        let askedForAStream = options.maxBitrate != nil || options.bitrateIsChosen
            || options.forceTranscode || options.forceFullEncode || options.mediaSourceId != nil
        if askedForAStream, !meta.inherited { return nil }
        guard let found = DownloadManager.shared.completeRecord(matching: item), !found.isAudio,
              DownloadManager.shared.mediaURL(for: found) != nil else { return nil }
        // Found by what it is rather than by id: the server may have it under
        // a new one now, and its watch state belongs there.
        if found.itemId != item.Id {
            DownloadManager.shared.noteFoundUnderNewId(found.itemId, newId: item.Id)
        }
        return found
    }

    /// The version a download is of, for the stream that takes over from it:
    /// the tracks and the place in it are that file's. Nil where the title
    /// had one version, or no longer has that one.
    static func versionDownloaded(_ itemId: String, in item: BaseItem) -> String? {
        guard let record = DownloadManager.shared.record(for: itemId), record.version != nil else { return nil }
        return item.withVersion(id: record.mediaSourceId, name: record.version)?.MediaSources?.first?.Id
    }

    func playLocal(_ record: DownloadRecord, keepShuffle: Bool = false, startAt: Double? = nil, paused: Bool = false) {
        guard let url = DownloadManager.shared.mediaURL(for: record) else {
            DownloadManager.shared.markMissing(record.itemId)
            AppModel.shared.toast(
                "That download isn't on this device any more — it's in Downloads under Failed, with a Retry on it",
                tone: .error)
            return
        }
        streamSwitchRequest = nil
        // The title already up, now from its download, keeps "Stop after
        // this episode"; anything else starts clean.
        let sameSitting = isActive && (localRecordId == record.itemId || item?.Id == record.itemId)
        if localRecordId != record.itemId {
            engineOverride = nil
            returnsToMPV = false
            sidecarOverlay = nil
        }
        let kind = chooseEngine(forLocal: record)
        guard makeEngine(kind) != nil else { return }
        Self.log.notice("opening download \(record.itemId, privacy: .public) on \(kind.title, privacy: .public): \(record.fileName, privacy: .public)")
        MusicPlayer.shared.yield()
        quiesceOutgoingStream()
        coverOutgoingPicture(forNewTitle: localRecordId != record.itemId)
        generation &+= 1
        externalResolve?.cancel(); externalResolve = nil
        externalChannel = nil
        resetLiveRecovery()
        releaseOutgoingServerStream()
        endLocalSession()
        localSession = OfflineProgress.Session(itemId: record.itemId)
        if keepShuffle { dealFromShuffle(record.itemId) } else { shuffleSeries = nil }
        errorMessage = nil
        noVideoTrack = false
        noVideoDetail = nil
        clearBitrateNotice()
        endLineWatch()
        item = nil
        source = nil
        options = .init()
        isLocal = true
        isExternal = false
        isLive = false
        isTranscoding = false
        localRecordId = record.itemId
        if !sameSitting { autoplayCancelled = false }
        tracksApplied = false
        wantedTracks = (nil, nil)
        setSelectedAudioTrack(nil)
        setSelectedSubtitleTrack(nil)
        pendingTrackChoice = nil
        transcodingForSubtitle = false
        endDrawnSubtitle()
        upcoming = []
        setUpNextLocalId(nil)
        upNextChecked = false
        upNextSettled = false
        title = record.title
        subtitle = record.series ?? ""
        artworkURL = (record.seriesArtURL ?? record.artURL).flatMap(URL.init(string:))
        currentBitrate = nil
        setChapters([])
        // The intro and credits markers kept with the download, so the skip
        // buttons work offline. See `DownloadSegments`.
        let folder = DownloadManager.folder(for: record.itemId)
        segments = record.isAudio ? [] : DownloadSegments.local(in: folder)
        trickplay = nil
        // What the Info page says about it: the description kept beside the
        // download, the library's copy, or what the record itself knows.
        fullItem = record.isAudio ? nil
            : DownloadItemInfo.local(in: folder) ?? LibraryIndex.shared.item(record.itemId) ?? record.asVideoItem
        isActive = true
        isBuffering = true
        localStart = startAt ?? record.resumeSeconds
        engineLoad(url: url, startAt: localStart, headers: [:], paused: paused)
        if paused { isPaused = true }
        Task { await refreshLocalUpNext(after: record) }
        // Downloads made before subtitles came with them get theirs the first
        // time they are played with a server in reach.
        if !record.isAudio, !JellyfinClient.shared.isOffline {
            Task { await DownloadSubtitles.fetch(itemId: record.itemId, into: folder) }
            // Likewise the markers, and asked again each time: a plugin may
            // have analysed the episode since it was downloaded.
            let mine = generation
            // And the description, which is also where the Subtitles card
            // learns of the tracks only the server can draw.
            Task {
                guard let described = await DownloadItemInfo.fetch(itemId: record.itemId, into: folder),
                      generation == mine, localRecordId == record.itemId else { return }
                fullItem = described
            }
            Task {
                let fetched = await DownloadSegments.fetch(itemId: record.markersId, into: folder)
                guard generation == mine, localRecordId == record.itemId, fetched != segments else { return }
                segments = fetched
                refreshCues()
            }
        }
    }

    func endLocalSession() {
        guard let session = localSession else { return }
        localSession = nil
        Task { await OfflineProgress.end(session) }
    }
    #else
    func endLocalSession() {}
    #endif

    // MARK: - IPTV channels

    func playExternal(
        title: String, subtitle: String, artworkURL: URL?, streamURL: URL,
        channel: BaseItem? = nil, reopening: Bool = false, startAt: Double = 0, paused: Bool = false
    ) {
        if externalChannel?.streamURL != streamURL {
            engineOverride = nil
            returnsToMPV = false
        }
        let kind = chooseEngine(forExternal: streamURL)
        guard makeEngine(kind) != nil else { return }
        Self.log.notice("opening external stream on \(kind.title, privacy: .public): \(streamURL.lastPathComponent, privacy: .public)")
        MusicPlayer.shared.yield()
        quiesceOutgoingStream()
        coverOutgoingPicture(forNewTitle: externalChannel?.streamURL != streamURL)
        releaseOutgoingServerStream()
        endLocalSession()
        shuffleSeries = nil
        errorMessage = nil
        noVideoTrack = false
        noVideoDetail = nil
        clearBitrateNotice()
        endLineWatch()
        item = nil
        source = nil
        options = StreamOptions(live: true)
        let carriedResolution = reopening && externalChannel?.streamURL == streamURL
            ? externalChannel?.resolvedURL : nil
        externalChannel = ExternalChannel(
            title: title, subtitle: subtitle, artworkURL: artworkURL, streamURL: streamURL,
            item: channel, resolvedURL: carriedResolution)
        if !reopening { resetLiveRecovery() }
        isLocal = false
        localRecordId = nil
        isLive = true
        isExternal = true
        autoplayCancelled = true
        tracksApplied = false
        wantedTracks = (nil, nil)
        setSelectedAudioTrack(nil)
        setSelectedSubtitleTrack(nil)
        pendingTrackChoice = nil
        transcodingForSubtitle = false
        endDrawnSubtitle()
        upcoming = []
        setUpNextLocalId(nil)
        upNextChecked = true
        upNextSettled = true
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        currentBitrate = nil
        setChapters([])
        segments = []
        trickplay = nil
        fullItem = nil
        isActive = true
        isBuffering = true
        generation &+= 1
        let mine = generation
        externalResolve?.cancel(); externalResolve = nil
        if let known = carriedResolution {
            engineLoad(url: known, startAt: startAt, headers: Self.externalHeaders(), paused: paused, live: true)
            if paused { isPaused = true }
            return
        }
        // A file by its extension — the debug URL, a playlist entry that is a
        // file — is opened as it is: the resolver walks HLS redirects, and
        // mpv reads anything it is handed.
        if kind == .mpv {
            engineLoad(url: streamURL, startAt: startAt, headers: Self.externalHeaders(), paused: paused, live: true)
            if paused { isPaused = true }
            return
        }
        externalResolve = Task { [weak self] in
            let resolved = await StreamResolver.resolve(streamURL)
            guard let self, !Task.isCancelled, self.generation == mine else { return }
            self.externalResolve = nil
            guard !resolved.isBareTransportStream else {
                // A transport stream on its own is the one thing a channel
                // can be that Apple's engine never opens — it reads MPEG-TS
                // inside an HLS playlist and nowhere else — so it is the one
                // live stream that needs mpv, and goes there: the policy's
                // rule for a `.ts` address, applied to an address that only
                // turned out to be one when read. Everything else live stays
                // on Apple's engine. The card is for a build or a setting
                // with no mpv to go to.
                if self.canSwitchEngine(to: .mpv) {
                    Self.log.notice("\(streamURL.lastPathComponent, privacy: .public) is a raw MPEG-TS stream; reopening on mpv")
                    self.engineOverride = .mpv
                    self.playExternal(title: title, subtitle: subtitle, artworkURL: artworkURL, streamURL: streamURL,
                                      channel: channel, reopening: true, startAt: startAt, paused: paused)
                    return
                }
                self.isBuffering = false
                self.errorMessage = "This channel is being sent as a raw MPEG-TS stream, which Apple's engine can't open \u{2014} it reads transport-stream segments inside an HLS playlist, but never a transport stream on its own. Set Settings → Video → Playback engine to Automatic, which plays such a channel through mpv, or set this channel's stream mode to HLS on the server sending it."
                return
            }
            self.externalChannel?.resolvedURL = resolved.url
            self.engineLoad(url: resolved.url, startAt: startAt, headers: Self.externalHeaders(), paused: paused, live: true)
            if paused { self.isPaused = true }
        }
    }

    static func externalHeaders() -> [String: String] {
        ["User-Agent": Preferences.shared.iptvUserAgentHeader]
    }

    // MARK: - The sync test

    /// One of the sync tests from Settings → Audio sync: a clip in the app, looped,
    /// opened the way a video is. The clip's rate picks the delay the Sync tab
    /// over it sets. The clips ship with the Apple TV build; elsewhere this
    /// only logs that they are missing.
    func playSyncTest(_ test: DelayRate) async {
        guard let url = Bundle.main.url(forResource: test.resource, withExtension: "mov") else {
            Self.log.error("\(test.resource, privacy: .public).mov is missing from the bundle")
            return
        }
        guard let engine = makeEngine(.mpv) else {
            errorMessage = "The player couldn't start."
            isActive = true
            return
        }
        MusicPlayer.shared.yield()
        quiesceOutgoingStream()
        releaseOutgoingServerStream()
        endLocalSession()
        shuffleSeries = nil
        engine.stop()
        pictureIsStale = true
        errorMessage = nil
        noVideoTrack = false
        noVideoDetail = nil
        clearBitrateNotice()
        endLineWatch()
        item = nil
        fullItem = nil
        source = nil
        options = StreamOptions()
        externalChannel = nil
        resetLiveRecovery()
        isLocal = false
        localRecordId = nil
        isExternal = true
        isLive = false
        isTranscoding = false
        syncTest = test
        autoplayCancelled = true
        tracksApplied = false
        wantedTracks = (nil, nil)
        setSelectedAudioTrack(nil)
        setSelectedSubtitleTrack(nil)
        pendingTrackChoice = nil
        transcodingForSubtitle = false
        endDrawnSubtitle()
        upcoming = []
        setUpNextLocalId(nil)
        upNextChecked = true
        upNextSettled = true
        title = "Audio Sync · \(test.name) delay"
        subtitle = "The beep should land on the flash"
        artworkURL = nil
        currentBitrate = nil
        setChapters([])
        segments = []
        trickplay = nil
        speed = 1
        isActive = true
        isBuffering = true
        generation &+= 1
        let mine = generation
        awaitingLoad = true
        #if os(tvOS)
        displayRequested = true
        await DisplayMatch.request(rate: test.clipRate, codec: "h264", size: CGSize(width: 1920, height: 1080))
        guard generation == mine else { return }
        #endif
        await awaitSurface()
        guard generation == mine else { return }
        // Read before the load: `audioDelay` follows the clip's rate.
        engineLoad(url: url, startAt: 0, headers: [:], loop: true)
    }

    /// mpv wants a drawable before its first file: the player screen is
    /// presented by `isActive`, and the layer is in it a frame or two later.
    private func awaitSurface() async {
        #if canImport(Libmpv)
        let deadline = ContinuousClock.now + .milliseconds(1500)
        // The layer mpv will draw into, which on an iPhone or iPad is the
        // sample layer unless something needs gpu-next.
        var surface: CALayer { mpvEngine?.drawingLayer ?? mpvLayer }
        while (surface.superlayer == nil || surface.bounds.width < 2 || surface.bounds.height < 2),
              ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(16))
        }
        #endif
    }

    // MARK: - Opening and seek watchdogs

    /// The television renegotiating HDMI for a frame-rate switch can leave the
    /// engine's audio output stalled with the file read and waiting: an
    /// opening or a seek that shows no frame with seconds of data in hand
    /// gets the output restarted once, on an engine that offers it
    /// (`.restartsAudioOutput`). Past `openingPatience` with still no frame,
    /// the stream is given up on.
    private static let openingPatience: Duration = .seconds(45)
    private static let recoveryPoint: Duration = .seconds(15)
    private static let seekPatience: Duration = .seconds(8)

    func watchOpening(_ mine: Int) {
        guard engine?.capabilities.contains(.restartsAudioOutput) == true else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.recoveryPoint)
            if let self, self.generation == mine, self.isActive, self.isOpening, self.errorMessage == nil,
               self.buffered - self.position > 3 {
                Self.log.notice("stalled with \(self.buffered - self.position, format: .fixed(precision: 1))s buffered; restarting audio output")
                self.reactivateAudioSession()
                await self.engine?.rebuildAudio()
                self.engine?.seek(to: self.position)
            }
            try? await Task.sleep(for: Self.openingPatience - Self.recoveryPoint)
            guard let self, self.generation == mine, self.isActive, self.isOpening,
                  self.errorMessage == nil else { return }
            Self.log.error("no first frame after \(Self.openingPatience, privacy: .public): \(self.title, privacy: .public)")
            if self.isLive { self.reopenCurrentLive(); return }
            self.generation &+= 1
            self.engine?.stop()
            self.errorMessage = "This is taking too long to start. The server may be struggling to prepare it."
            self.isBuffering = false
            self.isOpening = false
        }
    }

    func watchSeek(to target: Double) {
        seekWatch?.cancel(); seekWatch = nil
        guard engine?.capabilities.contains(.restartsAudioOutput) == true else { return }
        let mine = generation
        seekWatch = Task { [weak self] in
            try? await Task.sleep(for: Self.seekPatience)
            guard !Task.isCancelled, let self, self.generation == mine, self.isActive,
                  !self.isOpening, self.errorMessage == nil, self.buffered - target > 3 else { return }
            self.seekWatch = nil
            Self.log.notice("seek to \(target, format: .fixed(precision: 1)) stalled with \(self.buffered - target, format: .fixed(precision: 1))s buffered; restarting audio output")
            self.reactivateAudioSession()
            await self.engine?.rebuildAudio()
            self.engine?.seek(to: target)
        }
    }

    // MARK: - Quiescing

    func quiesceOutgoingStream() {
        engine?.quiesce()
        isPaused = true
        outgoingQuiesced = true
        isOpening = false
    }

    /// Stop the encode of the stream just replaced, once the engine is no
    /// longer reading it: stopped sooner, the server starts it again for the
    /// next segment asked for, and that encode outlives the player — three
    /// of them on a real server (2027-01-01).
    @discardableResult
    func stopTranscode(_ playSessionId: String, onceLetGoBy engine: any PlaybackEngine) -> Task<Void, Never> {
        Task {
            await engine.outgoingLetGo()
            await client.stopTranscode(playSessionId: playSessionId)
        }
    }

    func releaseOutgoingServerStream() {
        dropPrefetched()
        guard let outgoing = source else { return }
        let closing = viewing.close() ? report(paused: true) : nil
        source = nil
        Task {
            if let closing { await client.reportPlaybackStopped(closing) }
            await release(outgoing)
        }
    }

    // MARK: - Quality

    /// Reopen what is playing at `bitrate`. From a download it is the
    /// server's copy of the same title, looked up by the record's id, from
    /// where the download had got to. With no `meta` it is a choice made by
    /// hand, which cuts over at once; Auto passes its own and is handed over.
    func switchQuality(to bitrate: Int?, meta: StartMeta = StartMeta(atOnce: true)) async {
        if isLocal {
            #if !os(tvOS)
            guard let id = localRecordId else { return }
            let resume = position
            guard let streamed = try? await JellyfinClient.shared.item(id) else {
                AppModel.shared.toast("The server can't be reached, so the download plays on", tone: .error)
                return
            }
            guard isLocal, localRecordId == id else { return }
            var opts = StreamOptions()
            opts.maxBitrate = bitrate
            opts.bitrateIsChosen = true
            opts.startSeconds = resume
            opts.mediaSourceId = Self.versionDownloaded(id, in: streamed)
            await play(item: streamed, options: opts, meta: meta)
            #endif
            return
        }
        guard let item else { return }
        // Auto's moves wait their turn, and the one before may have ended
        // somewhere else than it set out for: a climb that couldn't be lined
        // up stays put. A move to the rung already playing is no move, and
        // reloading for it announced a change to where the viewer already was.
        // The policy counted the move as made when it decided it (a cooldown,
        // a climb on probation, the next stream marked as stepped down to):
        // told it was not, or those stood against a stream nothing happened to.
        if let move = meta.notice, Self.isNoMove(to: bitrate, from: currentBitrate, options: options) {
            Self.log.notice("auto move to \(Quality.label(for: bitrate), privacy: .public) dropped: already playing it")
            adaptive.noteMoveNotMade(wasDown: !move.isUp)
            if !move.isUp { openingAfterAutoDrop = false }
            return
        }
        var opts = options
        opts.maxBitrate = bitrate
        opts.bitrateIsChosen = true
        opts.forceTranscode = false
        opts.forceFullEncode = false
        // A stream given up on before its first picture (Auto, judging an
        // opening) has no place of its own yet: the one it was opened for.
        let place = isOpening && position < 1 ? startSeconds(for: item, options: options) : position
        opts.startSeconds = isLive ? nil : place
        let before = generation
        await play(item: item, options: opts, meta: meta)
        // `play` takes the next generation as it sets out. Any other number
        // here and this move was overtaken — it never set out, or something
        // asked later took its place while it waited on the server — and the
        // policy, which counted it as made, is told.
        if let move = meta.notice, meta.inherited, Self.wasOvertaken(from: before, to: generation) {
            Self.log.notice("auto move to \(Quality.label(for: bitrate), privacy: .public) overtaken before it was made")
            adaptive.noteMoveOvertaken(wasDown: !move.isUp)
        }
    }

    /// Whether a `play` asked for at generation `before` was overtaken, going
    /// by the generation it left behind: its own is the one after `before`.
    nonisolated static func wasOvertaken(from before: Int, to after: Int) -> Bool {
        after != before &+ 1
    }

    /// Whether an Auto move asks for the stream that is already playing.
    nonisolated static func isNoMove(to bitrate: Int?, from current: Int?, options: StreamOptions) -> Bool {
        bitrate == current && !options.forceTranscode && !options.forceFullEncode
    }

    func maybeAdapt() {
        guard adaptsQuality, !isLocal, !isExternal, isActive else { return }
        guard let decision = adaptive.decide(currentBitrate: currentBitrate, measured: knownThroughput) else { return }
        Self.log.notice("auto move: \(decision.isDrop ? "down" : "up", privacy: .public) to \(Quality.label(for: decision.bitrate), privacy: .public) from \(Quality.label(for: self.currentBitrate), privacy: .public), sized by \(decision.throughput.map { "\(Int($0 / 1000)) kbps" } ?? "nothing", privacy: .public)\(decision.sizing.isEmpty ? "" : " [\(decision.sizing)]", privacy: .public), \(decision.reason, privacy: .public), \(self.buffered - self.position, format: .fixed(precision: 1), privacy: .public) s read ahead")
        // What the stall showed of the connection, for the next episode.
        if let speed = decision.throughput, let item {
            speedMemory = SpeedMemory(item: item, bitsPerSecond: speed, interface: client.lastInterface)
        }
        // Auto's first choice is the copy on this device, so a stream that
        // has to give ground goes there before it goes to a smaller stream:
        // a download that finished while this played. The notice goes up
        // after the switch, which clears whatever was showing.
        #if !os(tvOS)
        if decision.isDrop, let record = downloadedCopy {
            playLocal(record, startAt: position)
            showBitrateNotice(BitrateNotice(isUp: false, headline: "Downloaded copy", detail: decision.reason))
            return
        }
        #endif
        guard decision.bitrate != currentBitrate else {
            AppModel.shared.toast(decision.message, tone: .error)
            return
        }
        openingAfterAutoDrop = decision.isDrop
        // Never the original: Auto stays on transcodes (see `Quality.autoTop`).
        let bitrate: Int? = decision.bitrate ?? Quality.autoTop(for: source?.mediaSource)
        let notice = BitrateNotice(
            isUp: !decision.isDrop,
            headline: bitrate == nil ? "Original" : Quality.shortLabel(for: bitrate),
            detail: decision.reason)
        // In turn with any change the viewer is making — see
        // `PlayerModel+ChangeQueue`. A step down from a stream still being
        // opened is from a stream judged too big to open: not waited for.
        let givesUp = decision.isDrop && isOpening
        Task {
            await changeQuality(to: bitrate, meta: StartMeta(inherited: true, quiet: true, notice: notice),
                                givesUpOpening: givesUp, givesWay: decision.isDrop)
        }
    }

    /// What the server may send at Auto's top: the file's own picture, up to
    /// `Quality.autoTopCeiling`. Nil anywhere else — a rung picked, or any
    /// rung under the top, is a cap that means what it says.
    func autoTopCeiling(for item: BaseItem, options opts: StreamOptions) -> Int? {
        guard adaptsQuality, !opts.live, !opts.forceFullEncode, let bitrate = opts.maxBitrate else { return nil }
        // An HDR title kept to SDR: its top is the server's conversion at
        // the rung's own bitrate, and the file's picture is not asked for.
        guard !keepsSDR(for: item, options: opts) else { return nil }
        let source = Self.version(of: item, opts.mediaSourceId) ?? item.MediaSources?.first
        return bitrate == Quality.autoTop(for: source) ? Quality.autoTopCeiling(for: source) : nil
    }

    /// Whether Auto asks the server for an SDR picture of this title
    /// whatever rung it asks for: an HDR title it has already shown as the
    /// server's SDR conversion (`sdrTitleId`), or is about to, with a rung
    /// the file's own picture does not fit under or a full re-encode.
    ///
    /// The file's HDR picture and the server's conversion of it are two
    /// different pictures. At Auto's top the server copies the file's, and
    /// the device shows the HDR itself (the Apple TV converts it for the
    /// screen its own way); at every rung under that the server converts
    /// it to SDR, and the two do not match. Going down is a change of
    /// colour that cannot be helped. Going back up was another, and the
    /// next step down a third. So once the conversion has been shown, the
    /// title stays on it: the top is then the server's conversion at the
    /// rung's bitrate (a real 36 Mbps 4K picture for a 4K film), and the
    /// colour changes once in a film at most.
    ///
    /// Never a rung picked by hand, a live channel, or an SDR file.
    func keepsSDR(for item: BaseItem, options opts: StreamOptions) -> Bool {
        Self.keepsSDR(auto: adaptsQuality, live: opts.live, held: sdrTitleId == item.Id, bitrate: opts.maxBitrate,
                      fullEncode: opts.forceFullEncode, source: Self.version(of: item, opts.mediaSourceId))
    }

    /// The rule of `keepsSDR(for:options:)`, with nothing of the player in it.
    nonisolated static func keepsSDR(auto: Bool, live: Bool, held: Bool, bitrate: Int?, fullEncode: Bool = false,
                                     source: MediaSource?) -> Bool {
        guard auto, !live, bitrate != nil, Quality.isHDR(source) else { return false }
        return held || fullEncode || Quality.autoConverts(bitrate, source: source)
    }

    /// The stream that just opened, as `keepsSDR` reads it: where it is the
    /// server's SDR conversion of an HDR title, the title is kept to SDR
    /// from here. Said once, when it begins.
    @discardableResult
    func noteSDRKept(for item: BaseItem, options opts: StreamOptions) -> Bool {
        guard keepsSDR(for: item, options: opts) else { return false }
        if sdrTitleId != item.Id {
            sdrTitleId = item.Id
            Self.log.notice("auto: an HDR title on the server's SDR conversion (\(Quality.label(for: opts.maxBitrate), privacy: .public)), kept to SDR for the rest of it")
        }
        return true
    }

    /// The rung `next` opens at when it follows the title playing: under
    /// Auto, the rung playing and no higher than the next title's top, or
    /// that top where this one was at its own — as far up towards a bigger
    /// top as the line is known to carry (`Quality.autoCarried`).
    /// Anything else — Auto off, a rung pinned, the same title reopened, a
    /// download — is the rung in `opts` as it stands. `play` and
    /// `prefetchNext` both ask here, so the stream fetched ahead is the one
    /// then asked for.
    func carriedBitrate(to next: BaseItem, options opts: StreamOptions) -> Int? {
        guard adaptsQuality, !opts.live, !isLocal, isActive, let current = item, current.Id != next.Id else {
            return opts.maxBitrate
        }
        let previous = source?.mediaSource ?? Self.version(of: current, options.mediaSourceId)
        return Quality.autoCarried(opts.maxBitrate, from: previous, to: Self.version(of: next, opts.mediaSourceId),
                                   line: carriedLine(from: current))
    }

    /// What is remembered of the line as the title after `current` is
    /// lined up: the last check, climb or stall of this title's, on the
    /// network it was taken on. The memory and not the stream's reading of
    /// the moment, which moves from second to second: the stream fetched
    /// ahead and the start that follows must come to the same rung.
    func carriedLine(from current: BaseItem) -> Double? {
        guard let memory = speedMemory, memory.itemId == current.Id, memory.interface == client.lastInterface,
              Date().timeIntervalSince(memory.at) < SpeedCheck.memoryLifetime else { return nil }
        return memory.bitsPerSecond
    }

    // MARK: - Choosing a quality

    /// What the player's Quality card, and the Mac's Quality menu, can be
    /// set to. The choice lives there and nowhere else: Settings has no
    /// quality of its own.
    enum QualitySelection: Hashable {
        /// The Linux app's Auto: the downloaded copy first, then the
        /// transcode at the file's own size (`Quality.autoTop`; never the
        /// original file itself), then each transcode below it, highest
        /// bitrate first — `Quality.choices` in order. A stream opens
        /// at the best of those there is, steps down the list when the
        /// connection struggles (`AdaptiveQuality`) and back up once it is
        /// steady.
        case auto
        /// The copy on this device, whatever the server could send.
        case downloaded
        /// One rung, kept: `nil` is Direct.
        case stream(Int?)
    }

    var qualitySelection: QualitySelection {
        if autoQualityOn, !qualityPinned { return .auto }
        return isLocal ? .downloaded : .stream(currentBitrate)
    }

    /// Whether the Quality card has anything to offer: a stream the server
    /// is choosing a bitrate for, or a download that could be swapped for
    /// one.
    var offersQualityChoice: Bool {
        offersQuality || (isLocal && localRecordId != nil)
    }

    #if !os(tvOS)
    /// The finished download of what is playing, if there is one. None on
    /// an Apple TV, which keeps no downloads.
    var downloadedCopy: DownloadRecord? {
        guard !isLive, !isExternal, let id = isLocal ? localRecordId : item?.Id,
              let record = DownloadManager.shared.record(for: id), !record.isAudio,
              DownloadManager.shared.mediaURL(for: record) != nil else { return nil }
        return record
    }
    #endif

    /// Auto and a fixed rung are remembered for the next stream; picking the
    /// download is about this title only — Auto would have picked it anyway,
    /// and a pinned rung still gives way to a download when a title opens.
    func chooseQuality(_ selection: QualitySelection) async {
        await runChange("quality choice") { await $0.applyQualityChoice(selection) }
    }

    /// The choice itself, now — in turn, from `chooseQuality`.
    func applyQualityChoice(_ selection: QualitySelection) async {
        // Auto picked again while it is already on asks for nothing: it used
        // to jump to the original, whatever Auto had settled on.
        if selection == .auto, qualitySelection == .auto {
            prefs.defaultBitrate = nil
            return
        }
        // A choice made here is the preference from now on, as it always
        // was; whatever the title page pinned gives way to it.
        // Nothing but the original while the server won't convert video: the
        // rows are greyed out, and a choice that reaches here some other way
        // changes nothing, so what the person had set is still set when the
        // server allows it again.
        if !canConvertVideo {
            switch selection {
            case .downloaded:
                break
            case .stream(nil):
                // The original is the one stream there is. From a download
                // it is asked about as ever; a rung still playing from
                // before the server stopped gives way to it.
                if !isLocal {
                    if currentBitrate != nil { await switchQuality(to: nil) }
                    return
                }
            default:
                return
            }
        }
        qualityPinned = false
        // A quality picked by hand is a new say on the picture, HDR or not.
        sdrTitleId = nil
        switch selection {
        case .auto:
            prefs.adaptiveQuality = true
            prefs.defaultBitrate = nil
            guard isActive, !isLocal else { return }
            #if !os(tvOS)
            if let record = downloadedCopy {
                playLocal(record, startAt: position, paused: isPaused)
                return
            }
            #endif
            // What is playing plays on, and Auto goes up from there once it
            // has seen the line carry more.
            adaptive.takeOver()
            endLineWatch()
            // Taken over on the server's SDR conversion of an HDR title:
            // kept there, and its top is the server's from now.
            if let item, noteSDRKept(for: item, options: options) { adaptive.topTakesItsRung() }
            watchProgress()
        case .downloaded:
            #if !os(tvOS)
            guard !isLocal, let record = downloadedCopy else { return }
            playLocal(record, startAt: position, paused: isPaused)
            #endif
        case .stream(let bitrate):
            // Away from a download only on a yes: it is the copy on this
            // device traded for a stream. Offline there is no stream to
            // trade it for, and the card doesn't offer one.
            if isLocal {
                #if !os(tvOS)
                if !JellyfinClient.shared.isOffline { streamSwitchRequest = .quality(bitrate) }
                #endif
                return
            }
            prefs.adaptiveQuality = false
            prefs.defaultBitrate = bitrate
            if currentBitrate != bitrate {
                await switchQuality(to: bitrate)
            } else {
                // Auto let go of the original it was holding.
                beginLineWatch()
            }
        }
    }

    // MARK: - Recovery

    /// How near the end a failure has to be to be taken for a missing tail.
    static let missingTailWindow: Double = 120
    /// How near the end one is simply taken as the end.
    static let missingTailSlack: Double = 20
    static let missingTailReadAhead: Double = 8

    /// The server lists a transcode's segments from the file's length before
    /// it has made any, and the file's length is its longest track: a
    /// subtitle track that runs a second past the picture adds a last segment
    /// the encode never produces. AVPlayer reads far ahead, finds it missing
    /// and fails the whole stream — forty seconds from the end after a seek,
    /// and again on every "Try again". So a server encode that fails inside
    /// its last two minutes is reopened once reading only a few seconds
    /// ahead, which plays to within a segment or two of the gap; and a
    /// failure that close to the end is the end, with whatever follows it.
    func recoverFromMissingTail(_ failure: EngineFailure) -> Bool {
        guard failure.duringPlayback, let item, isActive, errorMessage == nil,
              !isLive, !isLocal, !isExternal, isTranscoding, duration > 0 else { return false }
        let remaining = duration - position
        guard remaining <= Self.missingTailWindow else { return false }
        if remaining <= Self.missingTailSlack {
            Self.log.notice("stream failed \(Int(remaining)) s from the end; taking it as the end")
            handleReachedEnd()
            return true
        }
        guard tailRetryItemId != item.Id else { return false }
        tailRetryItemId = item.Id
        Self.log.notice("stream failed \(Int(remaining)) s from the end; reopening with a short read-ahead")
        isOpening = false
        isBuffering = true
        var opts = options
        opts.startSeconds = max(0, position)
        Task { await play(item: item, options: opts, meta: StartMeta(inherited: true, quiet: true, recovering: true)) }
        return true
    }

    func recoverFromStreamFailure() -> Bool {
        guard let item, isActive, !isLive, !isLocal else { return false }
        streamRecoveries = Self.recoveriesUsed(streamRecoveries, lastAt: lastRecoveryAt, now: Date())
        guard streamRecoveries < Self.streamRecoveryLimit else { return false }
        let wait = Self.recoveryWait(afterUsing: streamRecoveries)
        streamRecoveries += 1
        lastRecoveryAt = Date()
        let resume = position
        isOpening = false
        isBuffering = true
        var opts = options
        opts.startSeconds = max(0, resume)
        // With Auto choosing, a stream that has failed again since it was
        // last asked for is asked for a rung down, not a third time at the
        // size that failed twice (`AdaptiveQuality.stepDownAfterFailure`).
        var notice: BitrateNotice?
        if streamRecoveries > 1, adaptsQuality,
           let lower = adaptive.stepDownAfterFailure(currentBitrate: currentBitrate, measured: knownThroughput) {
            Self.log.notice("the stream failed again at \(Quality.label(for: self.currentBitrate), privacy: .public); auto move: down to \(Quality.label(for: lower), privacy: .public)")
            opts.maxBitrate = lower
            opts.bitrateIsChosen = true
            openingAfterAutoDrop = true
            notice = BitrateNotice(isUp: false, headline: Quality.shortLabel(for: lower), detail: "Connection slowed")
        }
        let mine = generation
        Task {
            // A line that just dropped usually needs a moment back; asked
            // at once, the second try failed the same way and spent the
            // budget. Closed or replaced meanwhile: nothing to recover.
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard isActive, generation == mine else { return }
            await play(item: item, options: opts,
                       meta: StartMeta(inherited: true, quiet: true, recovering: true, notice: notice))
        }
        return true
    }

    /// Recoveries used, with the budget given back after a stretch of good
    /// playback since the last one. The budget is for a stream failing over
    /// and over; a film on a poor line drops now and then for its whole
    /// length, and two recoveries for all of it ended it at the error card.
    nonisolated static func recoveriesUsed(_ used: Int, lastAt: Date?, now: Date) -> Int {
        guard let lastAt, now.timeIntervalSince(lastAt) >= recoveryBudgetRefill else { return used }
        return 0
    }

    /// How long a recovery waits before asking again.
    nonisolated static func recoveryWait(afterUsing used: Int) -> Double {
        used == 0 ? 1 : 3
    }

    @discardableResult
    func escalateToTranscode() -> Bool {
        guard let item, isActive, !isLocal, !isExternal, !isLive else { return false }
        guard let source, !source.isTranscode else { return false }
        guard !options.forceTranscode else { return false }
        let streams = source.mediaSource.streams
        if !streams.isEmpty, !streams.contains(where: { $0.type == "Video" }) { return false }
        let resume = position
        isOpening = false
        errorMessage = nil
        noVideoTrack = false
        noVideoDetail = nil
        isBuffering = true
        var opts = options
        opts.forceTranscode = true
        opts.startSeconds = max(0, resume)
        Task { await play(item: item, options: opts, meta: StartMeta(inherited: true, quiet: true, recovering: true)) }
        return true
    }

    func canReencodeForSyncValue() -> Bool {
        isActive && isTranscoding && !isLocal && !isExternal && item != nil
    }

    func reencodeForSync() async {
        // A full encode is the server converting video. Not a live channel's:
        // the server converts those whatever the account's switches say.
        guard canReencodeForSyncValue(), let item, isLive || canConvertVideo else { return }
        var opts = options
        opts.forceTranscode = true
        opts.forceFullEncode = true
        opts.startSeconds = isLive ? nil : position
        AppModel.shared.toast("Asking the server to re-encode this stream…")
        await play(item: item, options: opts, meta: StartMeta(inherited: true, quiet: true))
    }

    func diagnoseExternalStream() {
        guard isExternal, noVideoDetail == nil, noVideoTrack || errorMessage != nil,
              let url = currentStreamURL else { return }
        diagnosis?.cancel()
        diagnosis = Task { [weak self] in
            let finding = await StreamDiagnosis.inspect(hlsURL: url)
            guard !Task.isCancelled, let self, let finding, self.isExternal, self.currentStreamURL == url else { return }
            self.noVideoDetail = finding.message
            if finding.videoWillNotPlay { self.noVideoTrack = true }
        }
    }

    // MARK: - Live stall recovery

    static let liveStallLimit: TimeInterval = 28
    static let liveOpenLimit: TimeInterval = 60
    static let liveReopenLimit = 3
    static let liveRecoveryWindow: TimeInterval = 60
    static let liveEdgeGrace: TimeInterval = 10

    func armLiveWatchdog() {
        liveWatchdog?.cancel()
        isReopeningLive = false
        guard isLive, isActive else { liveWatchdog = nil; return }
        lastAdvance = (Date(), -1)
        jumpedForThisStall = false
        liveWatchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, self.checkLiveProgress() else { return }
            }
        }
    }

    private func checkLiveProgress() -> Bool {
        guard isActive, isLive, errorMessage == nil else { return false }
        guard engine?.transport != .paused, !isOpening else {
            lastAdvance = (Date(), lastAdvance?.position ?? -1)
            return true
        }
        let now = engine?.clock ?? -1
        guard let last = lastAdvance else {
            lastAdvance = (Date(), now)
            return true
        }
        if now > last.position + 0.25 {
            lastAdvance = (Date(), now)
            jumpedForThisStall = false
            if liveReconnects > 0, Date().timeIntervalSince(lastReopenAt) > Self.liveRecoveryWindow {
                liveReconnects = 0
            }
            return true
        }
        let limit: TimeInterval = jumpedForThisStall
            ? Self.liveEdgeGrace
            : (last.position <= 0 ? Self.liveOpenLimit : Self.liveStallLimit)
        guard Date().timeIntervalSince(last.at) >= limit else { return true }
        isBuffering = true
        if !jumpedForThisStall, engine?.jumpToLiveEdge(margin: 4) == true {
            jumpedForThisStall = true
            lastAdvance = (Date(), last.position)
            return true
        }
        Task { await self.reopenStalledLive() }
        return false
    }

    func reopenStalledLive() async {
        guard isActive, isLive, errorMessage == nil, !isReopeningLive else { return }
        isReopeningLive = true
        liveWatchdog?.cancel(); liveWatchdog = nil
        liveReconnects += 1
        lastReopenAt = Date()
        Self.log.notice("reopening live stream, attempt \(self.liveReconnects) of \(Self.liveReopenLimit)")
        guard liveReconnects <= Self.liveReopenLimit else {
            isReopeningLive = false
            isBuffering = false
            errorMessage = "This channel stopped sending data. Reopening it "
                + "\(Self.liveReopenLimit) times didn't bring it back — the server "
                + "sending the channel is the thing that has stopped."
            return
        }
        isBuffering = true
        engine?.stop()
        let mine = generation
        if let held = source {
            source = nil
            await release(held)
        }
        try? await Task.sleep(for: .seconds(0.6 * Double(liveReconnects)))
        guard generation == mine else { return }
        guard isActive, isLive, isReopeningLive else { isReopeningLive = false; return }
        if let channel = externalChannel {
            playExternal(
                title: channel.title, subtitle: channel.subtitle, artworkURL: channel.artworkURL,
                streamURL: channel.streamURL, channel: channel.item, reopening: true)
        } else if let item {
            await play(item: item, options: options, meta: StartMeta(reopening: true))
        }
    }

    func resetLiveRecovery() {
        liveWatchdog?.cancel(); liveWatchdog = nil
        isReopeningLive = false
        lastAdvance = nil
        liveReconnects = 0
        lastReopenAt = .distantPast
        jumpedForThisStall = false
        jumpedToEdgeAt = .distantPast
    }

    // MARK: - Resume point

    func startSeconds(for item: BaseItem, options opts: StreamOptions) -> Double {
        if let explicit = opts.startSeconds { return explicit.isFinite ? min(max(0, explicit), 30 * 86_400) : 0 }
        guard opts.resume, prefs.resumePlayback else { return 0 }
        let ticks = item.userData.positionTicks
        guard ticks > 0, let total = item.RunTimeTicks, total > 0 else { return 0 }
        return VideoProgress.isFinished(positionTicks: ticks, runTimeTicks: total) ? 0 : Double(ticks) / 10_000_000
    }
}
