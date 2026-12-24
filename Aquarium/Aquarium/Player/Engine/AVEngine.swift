//  AVPlayer, behind `PlaybackEngine`.
//
//  What AVFoundation gives back for free is everything mpv never could on a
//  phone: Picture in Picture, AirPlay, SharePlay, the sound carrying on in the
//  background, and hardware decode straight into the system compositor with
//  no shader pass. What it cannot do is open Matroska, decode DTS or TrueHD,
//  draw a picture subtitle, or move the sound against the picture on anything
//  but a file it was handed whole — and `capabilities` says so.
//
//  This file is the AVPlayer-shaped two thirds of what used to be
//  `PlayerModel`: installing an item and its observers, holding playback back
//  until a start position has been reached, the hand-over that puts a new
//  transcode on screen without the old one going black, the composition that
//  shifts the audio of a file, media selection, and the classification of
//  AVFoundation's failures into "ask for the stream again" and "this won't
//  play". Everything it decides is reported through `events`; everything it
//  is told is a command on the protocol. What any of it means for Jellyfin
//  stays in the model.

import AVFoundation
import CoreImage
import Combine
import Foundation
import OSLog

@MainActor
final class AVEngine: PlaybackEngine {
    nonisolated static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "avengine")

    let kind: PlaybackEngineKind = .apple

    let capabilities: EngineCapabilities = [
        .pictureInPicture, .airPlay, .sharePlay, .backgroundAudio, .handOver, .liveEdge,
    ]

    /// The ISO base-media family and QuickTime, over HTTP.
    let directContainers: Set<String> = ["mp4", "m4v", "mov", "3gp", "3g2"]

    let events: AsyncStream<EngineEvent>
    private let continuation: AsyncStream<EngineEvent>.Continuation

    /// Two players, one of them playing. The other is empty except while a
    /// stream is being changed: the replacement is opened and filled in it,
    /// started on the same clock as the picture reaches the point it begins
    /// at, and the two change places — see `handOver`.
    private let players = [AVPlayer(), AVPlayer()]
    private var front = 0
    /// The player that is playing, for the AVKit surfaces that draw it and
    /// for the SharePlay coordinator. Nothing else outside this file should
    /// touch it, and nothing should keep it: a hand-over changes which one
    /// it is, and says so through `onPlayerChanged`.
    var player: AVPlayer { players[front] }
    private var standby: AVPlayer { players[1 - front] }
    /// The picture is on a television over AirPlay, not on this screen.
    var isPlayingExternally: Bool { player.isExternalPlaybackActive }
    /// The playing player is another one from now.
    var onPlayerChanged: (@MainActor () -> Void)?
    /// `isPlayingExternally`, whenever it may have changed.
    var onExternalPlayback: (@MainActor (Bool) -> Void)?
    /// Whether something is tied to the playing player that a change of
    /// player would cut loose — Picture in Picture, a SharePlay session. A
    /// hand-over then stays inside the one player, at the cost of a pause
    /// as the streams change.
    var keepsPlayer: @MainActor () -> Bool = { false }
    /// The layers drawing the players, told when the two change places.
    private let surfaces = NSHashTable<AVPlayerPairLayer>.weakObjects()
    private var playerItem: AVPlayerItem?
    /// The asset the current stream came from, before any composition was
    /// built on top of it. The track lists and the chapters are read from
    /// this: a composition carries no media selection groups of its own.
    private var sourceAsset: AVAsset?
    private var currentURL: URL?
    private var loadedLive = false
    private var hints: [EngineTrackHint] = []
    /// The tracks the composition in the player was built around, by engine
    /// id; nil when the item is not a composition.
    private var composed: (audio: Int?, subtitle: Int?)?
    /// Counts the track switches asked for. A reading of the tracks that
    /// began before the latest switch is not sent on: it can finish after
    /// the switch and say the old track is still on. Turning subtitles off
    /// while another read was on its way ticked English in the menu over a
    /// picture with no subtitle (stress run, 2026-11-29). The switch's own
    /// reading, made once it has taken, is the one that counts.
    private var trackSwitches = 0

    /// Where the current stream has to be taken to once its asset is ready to
    /// be seeked; nil once that's done, or when it started from the top.
    ///
    /// While this is set the rate is deliberately zero and nothing reads that
    /// as a pause: it covers the whole window from `install` until the seek
    /// lands, because the seek itself is the slow part — a transcode has to
    /// be encoding at the offset before it can answer.
    private var pendingSeek: Double?
    private var holding: Bool { pendingSeek != nil }
    /// A stream is loaded whose encode is still being started, so no player
    /// has it yet — see `attachPlainly`.
    private var primingLoad = false
    /// Whether playback should run once the hold releases: the model's own
    /// intent, as distinct from the player's state.
    private var wantsPlay = true
    private var wantedRate: Double = 1
    private var hadFirstFrame = false
    /// Gives up on a seek that is never going to be answered and plays anyway.
    private var seekWatchdog: Task<Void, Never>?
    /// The place the item now held was aimed at before the player had it,
    /// and whether it was told to play under the hold (`playsUnderHold`).
    private var aimedAt: Double?
    private var toldToPlay = false
    /// Set while such an item, ready and at its place, is waited for to say
    /// it is playing, or to be asked once more. See `HeldOpening`.
    private var startWatch: AnyCancellable?
    /// Times running its clock has said it is somewhere else.
    private var readElsewhere = 0
    /// See `watchForPicture`.
    private var pictureWatchdog: Task<Void, Never>?

    /// The restarts in a downloaded stream and how late the sound has run
    /// since the last seek; see `StreamSeams`.
    private var seamSlip = SeamSlip()
    /// When the playhead was last looked at for it, on the system's clock.
    private var seamLookedAt: TimeInterval?
    /// Fires as playback reaches a hole in a downloaded stream.
    private var gapObserver: Any?

    private var timeObserver: Any?
    /// The player a time observer was added to, which is the one it has to
    /// be taken off: the playing player changes at a hand-over.
    private weak var timeObserverOwner: AVPlayer?
    private weak var gapObserverOwner: AVPlayer?
    private var statusObservers: Set<AnyCancellable> = []
    /// Lives as long as the engine does, unlike `statusObservers`, which is
    /// torn down and rebuilt around every item.
    private var speedObserver: Set<AnyCancellable> = []
    private var endObserver: NSObjectProtocol?
    private var failedEndObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?
    private var accessLogObserver: NSObjectProtocol?
    /// The variant bitrate last seen on this item, and when variant changes
    /// start to count: every stream feels its way up in its first seconds, and
    /// that is the stream opening, not the connection changing.
    private var lastVariantBitrate: Double?
    private var variantChangesCountFrom = Date.distantFuture
    private var lastReportedDuration: Double?
    private var lastReportedPaused: Bool?
    private var reportedBuffering = false
    private var droppedFramesSampledAt = Date.distantPast

    /// Bumped by every load, stop and quiesce, so work that resumes after an
    /// await — a composition being built, a hand-over waiting on a playlist
    /// — never lands on the stream that replaced the one it was started for.
    private var loadGeneration = 0

    private(set) var tracks: [EngineTrack] = []

    init() {
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
        for (index, player) in players.enumerated() {
            // Only the playing one may go out over AirPlay: the other would
            // take the television for a stream nobody is watching yet.
            player.allowsExternalPlayback = index == front
            #if os(iOS)
            player.usesExternalPlaybackWhileExternalScreenIsActive = true
            #endif
            player.defaultRate = Float(wantedRate)
            // Speed is chosen in AVKit's own control, which reports the
            // choice by way of `defaultRate`. Reported up so the model stays
            // the one place that knows the speed.
            player.publisher(for: \.defaultRate)
                .map(Double.init)
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak player] rate in
                    MainActor.assumeIsolated {
                        guard let self, player === self.player,
                              rate > 0, abs(rate - self.wantedRate) > 0.001 else { return }
                        self.wantedRate = rate
                        self.deliver(.rate(rate))
                    }
                }
                .store(in: &speedObserver)
            // The picture going to a television and coming back.
            player.publisher(for: \.isExternalPlaybackActive)
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.onExternalPlayback?(self.isPlayingExternally)
                    }
                }
                .store(in: &speedObserver)
        }
    }

    /// A layer that draws this engine's picture, and goes on drawing it
    /// across a hand-over.
    func makeSurfaceLayer() -> AVPlayerPairLayer {
        let layer = AVPlayerPairLayer(players: players, front: front)
        surfaces.add(layer)
        return layer
    }

    /// Whether `layer` is one of this engine's.
    func draws(on layer: AVPlayerPairLayer) -> Bool { surfaces.contains(layer) }

    func shutdown() {
        stop()
        speedObserver.removeAll()
        continuation.finish()
    }

    // MARK: - Streams

    /// `EngineLoadRequest.readAhead` for the stream now loaded; zero is
    /// AVFoundation's own choice.
    private var readAhead: Double = 0

    /// The access log's running totals as `takeLinkReading` last saw them,
    /// and what it makes of them.
    private var transfers = TransferMeter()
    /// When the access log last showed bytes moving, and its byte total then.
    private var lastTransferMovedAt = Date.distantPast
    /// The log's byte count when `takeOpeningReading` last looked, and when.
    private var lastArrival: (bytes: Int64, at: Date)?
    private var lastSeenBytes: Int64 = -1

    func load(_ request: EngineLoadRequest) {
        loadGeneration &+= 1
        primingLoad = false
        let mine = loadGeneration
        currentURL = request.url
        loadedLive = request.live
        readAhead = request.readAhead ?? 0
        hints = request.hints
        hadFirstFrame = false
        findSeams(in: request.url)
        // A stored offset is built into the stream as it opens rather than
        // applied to it a moment later, so nothing is ever handed to the
        // player at the wrong offset first.
        let delay = audioDelay
        guard delay != 0 else {
            attachPlainly(request)
            return
        }
        Task {
            let built = await Self.makeDelayedItem(
                url: request.url, headers: request.headers, delay: delay,
                audioIndex: request.audioTrack, subtitleIndex: request.subtitleTrack
            )
            guard loadGeneration == mine else { return }
            guard let built else {
                // This file won't compose — an audio track AVFoundation won't
                // hand over, a duration it can't read. It plays in step
                // rather than not at all, and the model is told so.
                attachPlainly(request, refusedDelay: true)
                return
            }
            sourceAsset = built.source
            composed = (built.audio, built.subtitle)
            install(built.item, startAt: request.startAt, paused: request.paused)
            deliver(.audioDelayApplied(delay, refused: false))
        }
    }

    private func attachPlainly(_ request: EngineLoadRequest, refusedDelay: Bool = false) {
        // An asset `prepare` already has reading its playlist is used as it
        // is; anything else is built here.
        let asset: AVURLAsset
        if let prepared = request.prepared as? AVPreparedStream, prepared.url == request.url {
            asset = prepared.asset
        } else {
            asset = AVURLAsset(url: request.url, options: Self.assetOptions(for: request))
        }
        guard Self.primes(request) else {
            open(asset, startAt: request.startAt, paused: request.paused, refusedDelay: refusedDelay)
            return
        }
        // The encode is started first, and the stream opened on it. Until
        // then this is a stream held at its position: play, pause and seek
        // are kept for it, and the one before says nothing more.
        let mine = loadGeneration
        teardownObservers()
        seekWatchdog?.cancel()
        seekWatchdog = nil
        player.pause()
        playerItem = nil
        wantsPlay = !request.paused
        pendingSeek = request.startAt
        primingLoad = true
        Task {
            let began = Date()
            let primed = await EncodePrimer.prime(request.url, headers: request.headers, at: request.startAt)
            guard loadGeneration == mine else { return }
            Self.log.info("encode \(primed ? "started" : "not started", privacy: .public) ahead of the player in \(Date().timeIntervalSince(began), format: .fixed(precision: 1), privacy: .public) s")
            primingLoad = false
            open(asset, startAt: pendingSeek ?? request.startAt, paused: !wantsPlay, refusedDelay: refusedDelay)
        }
    }

    private func open(_ asset: AVURLAsset, startAt: Double, paused: Bool, refusedDelay: Bool) {
        sourceAsset = asset
        composed = nil
        install(AVPlayerItem(asset: asset), startAt: startAt, paused: paused)
        deliver(.audioDelayApplied(0, refused: refusedDelay))
    }

    /// Whether the server's encode is started before the player is given
    /// the stream: one it makes, opened part-way in. From the top, the
    /// encode a player starts for itself is the right one.
    static func primes(_ request: EngineLoadRequest) -> Bool {
        request.primesEncode && !request.live && request.startAt > 1
            && request.url.pathExtension.lowercased() == "m3u8"
    }

    private static func assetOptions(for request: EngineLoadRequest) -> [String: Any] {
        assetOptions(request.headers, encoded: request.primesEncode)
    }

    private static func assetOptions(_ headers: [String: String], encoded: Bool) -> [String: Any] {
        var options: [String: Any] = [:]
        // Jellyfin's own transcode URLs carry their key, but a direct-play
        // URL is built by the model and deliberately doesn't — the token
        // rides the request instead, so it stays out of the server's
        // access log.
        if !headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = headers }
        // See `EncodePrimer.userAgent`.
        if encoded { options[AVURLAssetHTTPUserAgentKey] = EncodePrimer.userAgent }
        return options
    }

    /// Put a prepared item into the player. `inPlace` is an item the player
    /// already holds at the position it plays from — a hand-over's, as the
    /// players change places — which is neither replaced nor held for a seek.
    private func install(_ newItem: AVPlayerItem, startAt: Double, paused: Bool, inPlace: Bool = false) {
        teardownObservers()
        seekWatchdog?.cancel()
        seekWatchdog = nil
        // The sound carries on when the screen locks or the app goes behind
        // another — the thing the `audio` background mode is declared for.
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        // Zero is not "don't buffer" — it is AVFoundation deciding for itself,
        // and it reads a long way further ahead than a ceiling would allow.
        // A deep buffer is what rides out both a bad minute of Wi-Fi and an
        // encoder that falls momentarily behind real time. Live gets the
        // same: how far behind the broadcast you are is decided by where you
        // join the playlist, not by how much is downloaded ahead.
        // Unless the model asked for a ceiling: see `EngineLoadRequest.readAhead`.
        newItem.preferredForwardBufferDuration = readAhead
        // Left alone, AVPlayer joins a live stream at the edge and then,
        // after every rebuffer, resumes from where it stopped — so each stall
        // pushes the playhead further behind until it is behind the oldest
        // segment the server holds, which 404s. Preserving the offset makes
        // the player treat it as a target and quietly reclaim it after a
        // stall rather than banking the loss.
        if loadedLive {
            newItem.automaticallyPreservesTimeOffsetFromLive = true
            newItem.configuredTimeOffsetFromLive =
                CMTime(seconds: Self.liveOffsetFromLive, preferredTimescale: 1)
        }
        applySubtitleStyling(to: newItem)
        playerItem = newItem
        if !inPlace {
            if startAt > 1, !loadedLive { Self.aim(newItem, at: startAt) }
            let still = takeReloadStill()
            player.replaceCurrentItem(with: newItem)
            if let still { for surface in surfaces.allObjects { surface.hold(still: still, replacing: true) } }
        }
        player.volume = Float(volume)
        player.isMuted = isMuted
        tracks = []
        lastReportedDuration = nil
        lastReportedPaused = nil
        reportedBuffering = false
        droppedFramesSampledAt = .distantPast
        transfers.reset()
        lastTransferMovedAt = .distantPast
        lastArrival = nil
        lastSeenBytes = -1

        // A seek on the player can't be made yet. An HLS asset has no seekable
        // range until its playlist has been fetched, and a seek issued before
        // then is dropped without a word — the stream just plays from its
        // first segment. (The item was aimed there above, which saves the
        // fetch of the opening; this is still what says the picture is at
        // the place.) It's held here and made in `applyPendingSeek` once the
        // item is ready, with playback held back until then so the opening
        // seconds never flash up before the jump.
        pendingSeek = startAt > 1 && !inPlace ? startAt : nil
        aimedAt = pendingSeek
        toldToPlay = false
        readElsewhere = 0
        wantsPlay = !paused
        installObservers(on: newItem)
        if inPlace {
            // Already where it plays from, and playing unless paused.
            if paused { player.rate = 0 }
        } else if pendingSeek == nil {
            if wantsPlay { startPlaying() } else { player.rate = 0 }
        } else {
            // Explicitly, rather than by leaving the rate alone: the rate the
            // last stream was playing at carries over to the new item, and
            // the opening seconds would play under the hold.
            player.rate = 0
            if wantsPlay, playsUnderHold { startUnderHold() }
        }
    }

    /// Whether a stream held for its place is told to play all the same,
    /// which in Picture in Picture it has to be. Held at rate 0 there, with
    /// its place in the last half second of a segment and the next one not
    /// in yet, AVPlayer lets go of what it had made ready, and told to play
    /// it seeks to where it already is, throws away all it has and fetches
    /// from four or five segments back: 14 s more of a still picture on a
    /// 4 Mbps line (2026-12-24, and the same in a bare player on a page of
    /// its own, in Picture in Picture only). A stream that ran dry always
    /// stops there, at the end of a segment. Told to play from the first it
    /// waits for its buffer and starts at the place it was aimed at, and the
    /// hold ends there with no seek made: see `HeldOpening`.
    private var playsUnderHold: Bool {
        holding && !primingLoad && !loadedLive && playerItem != nil && player.currentItem === playerItem && isFloating
    }

    private var isFloating: Bool { surfaces.allObjects.contains { $0.isFloating?() ?? false } }

    /// How far behind the live edge a channel is asked to sit, in seconds:
    /// enough to absorb a segment that arrives late without being long
    /// enough for anyone to notice they are behind.
    private static let liveOffsetFromLive: Double = 20

    func stop() {
        loadGeneration &+= 1
        primingLoad = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        standby.replaceCurrentItem(with: nil)
        // And let go of the item and its asset, rather than holding them
        // until the next stream overwrites them: the socket closing is the
        // only signal a stream server gets that this client has gone.
        sourceAsset?.cancelLoading()
        sourceAsset = nil
        playerItem?.cancelPendingSeeks()
        playerItem = nil
        currentURL = nil
        composed = nil
        teardownObservers()
        removeGapObserver()
        pendingSeek = nil
        seekWatchdog?.cancel()
        seekWatchdog = nil
        tracks = []
    }

    /// Silence the item while its replacement is being asked for: paused, and
    /// with its observers gone, so it neither reports progress, nor ends, nor
    /// fails on behalf of whatever is opening. The item itself stays: its
    /// last frame is what is on screen under the loading card.
    func quiesce() {
        loadGeneration &+= 1
        primingLoad = false
        teardownObservers()
        player.pause()
        pendingSeek = nil
        seekWatchdog?.cancel()
        seekWatchdog = nil
        // Asked for now, while the stream that follows is being fetched:
        // an output has nothing to give at the moment it is added.
        if let item = player.currentItem, !surfaces.allObjects.isEmpty, reloadOutput?.item !== item {
            let output = Self.frameOutput()
            item.add(output)
            reloadOutput = (item, output)
        }
    }

    /// The item a reload is taking off, and what its last frame is read by.
    private var reloadOutput: (item: AVPlayerItem, output: AVPlayerItemVideoOutput)?

    /// The frame on screen as the player is given another stream, which
    /// blanks its layer: held under it until the new one draws. Without it
    /// a step down made after the file had run out showed seven seconds of
    /// black (2026-12-11). Nothing for a new title, whose player is emptied
    /// first.
    private func takeReloadStill() -> CGImage? {
        guard let (item, output) = reloadOutput else { return nil }
        reloadOutput = nil
        defer { item.remove(output) }
        return player.currentItem === item ? Self.still(from: output, of: item) : nil
    }

    func prepare(url: URL, headers: [String: String]) -> (any PreparedStream)? {
        let asset = AVURLAsset(url: url, options: Self.assetOptions(
            headers, encoded: url.pathExtension.lowercased() == "m3u8"))
        return AVPreparedStream(asset: asset)
    }

    // MARK: - Changing stream without losing the picture

    /// How long a hand-over may take to line its stream up before it is
    /// given up on, and how long it may then wait for the picture to reach
    /// the point the two change at.
    private static let handoverLimit: TimeInterval = 30
    private static let handoverWait: TimeInterval = 20
    /// How much of the new stream has to be in hand, in seconds from the
    /// point it takes over at, before it may.
    private static let handoverFilled: Double = 4
    /// How far ahead the stream being replaced goes on reading while the
    /// new one is lined up. It plays on from what it holds, and the line is
    /// left to the stream that needs it.
    private static let handoverOutgoingAhead: TimeInterval = 1
    /// How far ahead of the picture the change is moved when the new stream
    /// is ready only after the picture has passed the point it was opened
    /// at; more each time the picture gets there first.
    private static let handoverCatchUp: Double = 1
    /// What is enough of the new stream of a step down once its first
    /// place has been missed, and how long it may take to draw that far
    /// ahead of the picture before it is moved further on instead.
    static let handoverLateFilled: Double = 2
    /// The same where the stream being left is one of the server's. AVPlayer
    /// starts that one's next segment whatever it is told to read ahead, so
    /// until the change it takes half the line, and on a line of 4 Mbps a
    /// 2.5 Mbps stream then falls further behind the picture with every
    /// segment: two seconds were asked for, 1.9 were there, and 1.1 and 0.3
    /// the next times, until the old stream was out and the picture stopped
    /// for 2.9 s (2026-12-24). Changed at once, the whole line is its own.
    /// AVPlayer started on the clock with 0.7 s in hand plays straight on
    /// so long as the next segment is in by then.
    static let handoverStreamLateFilled: Double = 1.25
    private static let handoverGaining: TimeInterval = 8
    /// How far ahead of a paused picture the new stream is lined up again
    /// after a skip, and how far off the point may be before it is.
    private static let handoverPausedAhead: Double = 8
    private static let handoverFar: Double = 45
    /// With less than this left to play, the stream being replaced is as
    /// good as out.
    private static let handoverRunningDry: Double = 3
    /// And with less than this, it is stopped where it is until the new one
    /// can take over — see `heldForHandOver`.
    private static let handoverHoldAt: Double = 2
    /// How far short of the picture what the new stream has may end and
    /// still be worth waiting for: two of the server's segments. Moved
    /// instead, it throws that away and starts its fetch again.
    private static let handoverReach: Double = 6
    /// A picture stopped this close to the point the new stream was opened
    /// at is as good as there. Moving a stream that has not finished
    /// opening has it start its fetch again from segments back (a move of
    /// 0.2 s sent one from segment 45 to segment 40, 2026-12-11), which on
    /// the line a step down is made on is most of a minute.
    private static let handoverNear: Double = 1
    /// The stream being replaced has been stopped just short of the end of
    /// what it holds, with the new one not yet ready. Left to run dry it
    /// would start fetching again, flat out, at the bitrate the line has
    /// just stopped carrying, and take the line from the stream that is
    /// meant to replace it: a hand-over that would have cost a second's
    /// wait then cost half a minute. Stopped with a little still in hand it
    /// asks for nothing. To the model this is the stream buffering, which
    /// is what the viewer sees, and not a pause.
    private var heldForHandOver = false

    /// Put a new stream on screen without taking the old one off it first.
    ///
    /// A quality change is not a seek. It is the same picture at a different
    /// bitrate, and the ideal is that nothing visible happens at all. What
    /// stops that being free is the server: Jellyfin starts a fresh ffmpeg at
    /// the offset and has to write enough segments to hand over, which takes
    /// seconds and often tens of them. So the replacement is opened in the
    /// second player, which nothing is looking at, parked on the frame at
    /// `target` with a few seconds in hand behind it, and started on the
    /// host clock at the instant the old stream's own clock gets there. The
    /// two players then change places: the same frame, from the other
    /// stream, with no pause between them.
    ///
    /// The old stream plays on from what it already holds meanwhile and
    /// reads no further ahead, so the line is the new stream's. A stream
    /// ready only after the picture has passed `target` is moved to a
    /// second ahead of the picture and changed there, rather than waited
    /// for anywhere else; one the picture has run dry in front of is
    /// changed where the picture stands.
    ///
    /// Paused, nothing changes: the new stream is lined up a little ahead
    /// and waits there for as long as the pause lasts, and the change is
    /// made on the clock once the picture has played up to it. Made under
    /// the pause it was a still that jumped, and a stream that could start
    /// itself (2026-12-11).
    ///
    /// Returns whether the change was made. `false` leaves everything
    /// exactly as it was — the old stream is still installed and still
    /// playing.
    func handOver(to request: EngineLoadRequest, at target: Double) async -> EngineHandOver {
        // Picture in Picture, AirPlay and SharePlay each hold the player
        // itself, and would be left holding an empty one.
        let made: Bool
        if keepsPlayer() || player.isExternalPlaybackActive
            || isFloating {
            made = await handOverInPlace(to: request, at: target)
        } else {
            made = await handOverBetweenPlayers(to: request, at: target)
        }
        return made ? .made : .failed
    }

    private func handOverBetweenPlayers(to request: EngineLoadRequest, at target: Double) async -> Bool {
        let mine = loadGeneration
        guard let outgoing = playerItem else { return false }
        let asset = AVURLAsset(url: request.url, options: Self.assetOptions(for: request))
        let candidate = AVPlayerItem(asset: asset)
        candidate.preferredForwardBufferDuration = 0
        applySubtitleStyling(to: candidate)

        let back = standby
        back.isMuted = true
        back.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        // A start set on the host clock is refused by a player left to
        // decide for itself when to start.
        back.automaticallyWaitsToMinimizeStalling = false
        Self.aim(candidate, at: target)
        back.rate = 0
        // The player is given the stream once its encode is running where
        // it is wanted; the old stream is watched meanwhile.
        let opening = Opening()
        func open(at seconds: Double) {
            opening.task?.cancel()
            opening.task = Task { @MainActor in
                let began = Date()
                let primed = await EncodePrimer.prime(request.url, headers: request.headers, at: seconds)
                // Overtaken by another load, the player is no longer this
                // stream's to be put in.
                guard !Task.isCancelled,
                      self.playerItem === candidate || (self.loadGeneration == mine && self.playerItem === outgoing)
                else { return }
                Self.log.info("hand-over: encode \(primed ? "started" : "not started", privacy: .public) at \(seconds, format: .fixed(precision: 1), privacy: .public) in \(Date().timeIntervalSince(began), format: .fixed(precision: 1), privacy: .public) s")
                opening.done = true
                opening.doneAt = Date()
                back.replaceCurrentItem(with: candidate)
                // Already the playing player, if the old stream ran out.
                if self.player === back, self.playerItem === candidate, self.wantsPlay { self.startPlaying() }
            }
        }
        if Self.primes(request) {
            back.replaceCurrentItem(with: nil)
            open(at: target)
        } else {
            opening.done = true
            opening.doneAt = Date()
            back.replaceCurrentItem(with: candidate)
        }

        let outgoingAhead = outgoing.preferredForwardBufferDuration
        outgoing.preferredForwardBufferDuration = Self.handoverOutgoingAhead
        // A plain file takes no notice of that once it is short: it reads
        // flat out for as long as it is installed — see step 2a.
        let outgoingIsFile = currentURL.map { $0.pathExtension.lowercased() != "m3u8" } ?? false
        // A step down from one of the server's streams: its place, once
        // missed, is chosen by what each stream has (`afterMiss`).
        let stepsDownFromStream = request.eager && !outgoingIsFile
        let lateFilled = stepsDownFromStream ? Self.handoverStreamLateFilled : Self.handoverLateFilled
        // For the frame it stops on, should it come to that.
        var stillOutput: AVPlayerItemVideoOutput?
        if outgoingIsFile, request.eager {
            let output = Self.frameOutput()
            outgoing.add(output)
            stillOutput = output
        }
        defer { if let stillOutput, outgoing.outputs.contains(stillOutput) { outgoing.remove(stillOutput) } }
        var changed = false
        defer {
            if heldForHandOver {
                heldForHandOver = false
                if !changed, playerItem === outgoing, wantsPlay, !holding { startPlaying() }
            }
            if !changed {
                opening.task?.cancel()
                back.rate = 0
                back.replaceCurrentItem(with: nil)
                back.automaticallyWaitsToMinimizeStalling = true
                if playerItem === outgoing { outgoing.preferredForwardBufferDuration = outgoingAhead }
            }
        }

        // Woken by the candidate itself — its status and its buffer — with a
        // slow tick as the backstop for what no notification announces: the
        // deadline, and this hand-over being overtaken by another load.
        let (wakes, wakeUp) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let watches = [
            candidate.observe(\.status) { _, _ in wakeUp.yield() },
            candidate.observe(\.isPlaybackLikelyToKeepUp) { _, _ in wakeUp.yield() },
            candidate.observe(\.loadedTimeRanges) { _, _ in wakeUp.yield() },
        ]
        let backstop = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                wakeUp.yield()
            }
        }
        defer {
            watches.forEach { $0.invalidate() }
            backstop.cancel()
            wakeUp.finish()
        }
        var wake = wakes.makeAsyncIterator()

        var deadline = Date().addingTimeInterval(Self.handoverLimit)
        var linedUp = false
        var catchUp = Self.handoverCatchUp
        var retries = 0
        /// The first place was missed, and since when the last one has been.
        var late = false
        var passedAt: Date?
        /// When the candidate was last moved, for how long it takes to be
        /// ready at a new place: the seek and the filling both.
        var parkedAt: Date?
        /// Where the candidate was last moved to because the picture had
        /// stopped there, so it is moved once for each place.
        var stoodAt: Double?
        func stillMine() -> Bool { loadGeneration == mine && playerItem === outgoing }
        /// Paused by the viewer, or by the system — headphones pulled out —
        /// which `wantsPlay` hears nothing of.
        func isPaused() -> Bool {
            !wantsPlay || (player.timeControlStatus == .paused && !heldForHandOver && !holding)
        }

        // Where the candidate stands: the frame it will start from. Moving
        // it there is not waited for — on a slow line the seek alone is
        // most of the wait, and the old stream has to be watched meanwhile.
        let parking = Parking()
        // It was aimed at the target before the player had it, so that is
        // where it opens: nothing to move, and nothing to wait for but the
        // stream itself.
        parking.at = target
        parking.settled = true
        func park(at seconds: Double) {
            parking.at = seconds
            parking.settled = false
            parking.moves += 1
            parkedAt = Date()
            let move = parking.moves
            let began = Date()
            candidate.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                           toleranceBefore: .zero, toleranceAfter: .zero) { finished in
                Task { @MainActor in
                    guard parking.moves == move else { return }
                    parking.settled = finished
                    parking.failed = !finished
                    parking.took = Date().timeIntervalSince(began)
                    wakeUp.yield()
                }
            }
        }

        /// Since when the old picture has been asked to play and isn't.
        var notPlayingSince: Date?
        /// Whether the wait has been lengthened once for a new stream that
        /// is being filled where it is.
        var givenLonger = false

        /// The old stream is stopped as it comes to the end of what it
        /// holds — see `heldForHandOver`. At the point, that is, or with
        /// next to nothing left: a picture stopped short of the point would
        /// have the new stream moved back to it, which starts its encoder
        /// again.
        func holdIfNearlyOut(at now: Double, left: Double, point: Double) {
            guard request.eager, !heldForHandOver, wantsPlay, !holding, player.timeControlStatus == .playing,
                  left < Self.handoverHoldAt, now >= point - 0.3 || left < 0.6 else { return }
            Self.log.info("hand-over: the old stream is nearly out at \(now, format: .fixed(precision: 1), privacy: .public) and the new one isn't ready; holding the picture")
            heldForHandOver = true
            player.rate = 0
            reportBuffering(true)
        }

        while stillMine(), Date() < deadline {
            if candidate.status == .failed || parking.failed || request.isAbandoned?() == true { return false }
            let paused = isPaused()
            // Nothing is being waited for that anyone can see.
            if paused { deadline = max(deadline, Date().addingTimeInterval(Self.handoverLimit)) }
            let now = player.currentTime().seconds
            guard now.isFinite else { return false }
            let rate = max(wantedRate, 0.1)
            let outgoingLeft = Self.loaded(outgoing, from: now)
            let notPlaying = !paused && !holding && player.timeControlStatus != .playing
            notPlayingSince = notPlaying ? notPlayingSince ?? Date() : nil
            let starting = notPlaying && Self.isOnlyStarting(
                for: notPlayingSince.map { Date().timeIntervalSince($0) } ?? 0,
                left: outgoingLeft, held: heldForHandOver)
            let stopped = notPlaying && !starting

            // 1. The playlist has to be readable before anything can be
            //    asked of it; 2. then the candidate is parked at the point
            //    the change will happen at, and filled.
            var filled = 0.0
            var ready = false
            // What it has loaded is the test, not its `status`: a paused
            // stream on a slow line holds seconds of picture and goes on
            // reporting `.unknown` until it is told to play (measured
            // 2026-12-10 at 2 Mbps: 24 s loaded, still not "ready", and
            // started on the clock to the hundredth all the same). Waiting
            // for "ready" is what left a step down standing for 28 s with
            // the new stream in hand.
            if opening.done, parking.settled, let at = parking.at {
                filled = Self.loaded(candidate, from: at)
                var wanted = min(Self.handoverFilled, max(candidate.duration.seconds - at - 1, 0.5))
                var sure = candidate.isPlaybackLikelyToKeepUp || filled >= wanted * 3
                if request.eager {
                    // Away from a stream the line can't carry, a few seconds
                    // of the new one are enough; and once the old one has
                    // stopped, or is about to, a second of it is better
                    // than the wait.
                    sure = true
                    // The picture is at the place already: what is enough
                    // after a miss is enough now. Held to four seconds, a
                    // stream with 3.5 was left until the picture had used
                    // them up (2026-12-24).
                    if late || (stepsDownFromStream && now >= at - 0.35 * rate) {
                        wanted = min(wanted, lateFilled)
                    }
                    if stopped || outgoingLeft < Self.handoverRunningDry { wanted = min(wanted, 1) }
                }
                ready = filled >= wanted && sure
            }
            guard ready, let at = parking.at else {
                let point = parking.at ?? target
                // 2a. A plain file that has run out, or is about to, hands
                //     the line over with the picture. Held on its last
                //     frame it goes on reading as hard as it can — a file
                //     is one long request, and nothing asks it to stop —
                //     and the line is the one thing the new stream is
                //     waiting for: a 2.5 Mbps stream lining up behind a
                //     held 15.6 Mbps file on a 4 Mbps line was left a third
                //     of it, and the wait ran out the 30 s limit
                //     (2026-12-11). The new stream is put in front as it
                //     is, to finish opening with the line to itself.
                if request.eager, outgoingIsFile, !paused, !holding,
                   stopped || (outgoingLeft < Self.handoverHoldAt && (now >= point - 0.3 || outgoingLeft < 0.6)) {
                    Self.log.info("hand-over: the old file is out at \(now, format: .fixed(precision: 1), privacy: .public) with \(filled, format: .fixed(precision: 1), privacy: .public) s of the new stream in hand; the new stream takes the line")
                    request.onLinedUp?(nil)
                    guard stillMine() else { return false }
                    // The other player's layer comes forward with nothing
                    // drawn on it yet, and the file's goes blank as the
                    // file is let go: the frame the picture stopped on is
                    // held under both until the new stream draws one. (A
                    // new item put in the file's own player blanks it just
                    // the same, and throws away what the new stream had
                    // fetched: 6 s to a picture against 3, 2026-12-11.)
                    let still = Self.still(from: stillOutput, of: outgoing)
                    // Left where it was aimed unless the picture stopped
                    // well away: a second skipped, or a few played again,
                    // against a move that starts the fetch over.
                    if point - now > Self.handoverNear || now - point > Self.handoverNear * 4 {
                        candidate.seek(to: CMTime(seconds: now, preferredTimescale: 600),
                                       toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
                        if !opening.done { open(at: now) }
                    }
                    changePlayers(to: candidate, asset: asset, request: request, paused: false)
                    changed = true
                    if let still { for surface in surfaces.allObjects { surface.hold(still: still) } }
                    startPlaying()
                    return true
                }
                holdIfNearlyOut(at: now, left: outgoingLeft, point: point)
                // The old picture has stopped away from the point with
                // nothing of the new stream where it stands: the new one is
                // moved there rather than filled where the picture isn't.
                // Not one whose fetch is about to get there by itself.
                if request.eager, stopped, opening.done, parking.settled,
                   !(stepsDownFromStream && Self.willReach(now, from: point, end: Self.loadedEnd(candidate, holding: point))),
                   abs(point - now) > Self.handoverNear, Self.loaded(candidate, from: now) < 0.2,
                   stoodAt.map({ abs($0 - now) > 3 }) ?? true {
                    stoodAt = now
                    Self.log.info("hand-over: the picture stopped at \(now, format: .fixed(precision: 1), privacy: .public); moving the new stream there")
                    park(at: now)
                }
                _ = await wake.next()
                continue
            }
            // Not while the picture is past the point: the change is then
            // still some way off, and its notice stood for half a minute
            // over tries that missed (2026-12-12).
            let moving = !paused && !holding && player.timeControlStatus == .playing
            if !linedUp, !moving || (at - now) / rate >= 0.35 {
                linedUp = true
                deadline = max(deadline, Date().addingTimeInterval(Self.handoverWait))
                Self.log.info("hand-over: lined up at \(at, format: .fixed(precision: 1), privacy: .public) with \(filled, format: .fixed(precision: 1), privacy: .public) s in hand, picture at \(now, format: .fixed(precision: 1), privacy: .public)")
                request.onLinedUp?(moving || paused ? at : nil)
                guard stillMine() else { return false }
            }

            // 3. Paused, the new stream waits where it is — or, the viewer
            //    having skipped meanwhile, is lined up again ahead of there.
            if paused {
                let next = now + Self.handoverPausedAhead
                if at < now + 0.5 || at > now + Self.handoverFar, next < candidate.duration.seconds - 5 {
                    park(at: next)
                }
                _ = await wake.next()
                continue
            }
            //    Play was pressed this moment: the picture is about to move,
            //    and the change is still made at the point.
            if starting {
                _ = await wake.next()
                continue
            }
            //    A picture out of buffer will not reach the point: the
            //    change is made where it stands.
            guard player.timeControlStatus == .playing, !holding else {
                // With nothing of the new stream there yet but its fetch
                // about to get there, it is left to: moved past what it
                // has, it starts again from segments back.
                if stepsDownFromStream, Self.loaded(candidate, from: now) < min(1, max(candidate.duration.seconds - now - 1, 0.5)),
                   Self.willReach(now, from: at, end: Self.loadedEnd(candidate, holding: at)) {
                    _ = await wake.next()
                    continue
                }
                if abs(at - now) > 0.05 {
                    park(at: now)
                    continue
                }
                Self.log.info("hand-over: changed where the picture stood, at \(now, format: .fixed(precision: 1), privacy: .public)")
                changePlayers(to: candidate, asset: asset, request: request, paused: false)
                changed = true
                startPlaying()
                return true
            }

            let left = (at - now) / rate
            // The picture is at the point already, or past it: the new
            // stream was ready late. The point moves ahead of the picture,
            // into what the new stream has fetched since.
            if left < 0.35 {
                // Inside what it has fetched for choice: ready as soon as it
                // is there. Moved past that it fetches afresh, and on a line
                // that came and went the picture got there first four times
                // running (2026-12-12). Not there yet but gaining, it is
                // given a while to draw ahead of the picture.
                let near = min(max(parking.took + 0.75, catchUp), 3)
                let passed = passedAt ?? Date()
                passedAt = passed
                let far = Self.catchUp(after: catchUp, seek: parking.took,
                                       ready: (parkedAt ?? opening.doneAt).map { Date().timeIntervalSince($0) })
                let next: Double
                switch Self.afterMiss(
                    now: now, rate: rate, held: Self.loaded(candidate, from: now),
                    coming: Self.willReach(now, from: at, end: Self.loadedEnd(candidate, holding: at)),
                    near: near, far: far, left: stepsDownFromStream ? outgoingLeft : nil,
                    margin: request.eager ? lateFilled : Self.handoverFilled,
                    waited: Date().timeIntervalSince(passed)) {
                case .inside(let place):
                    Self.log.info("hand-over: the picture is past \(at, format: .fixed(precision: 1), privacy: .public); moving the change to \(place, format: .fixed(precision: 1), privacy: .public), inside what the new stream has")
                    late = true
                    passedAt = nil
                    catchUp = min(catchUp + 0.5, 3)
                    retries += 1
                    if retries <= 3 { deadline = max(deadline, Date().addingTimeInterval(Self.handoverWait)) }
                    park(at: place)
                    continue
                case .fill:
                    if stepsDownFromStream {
                        if !givenLonger {
                            givenLonger = true
                            deadline = max(deadline, Date().addingTimeInterval(outgoingLeft / rate + Self.handoverWait))
                        }
                        holdIfNearlyOut(at: now, left: outgoingLeft, point: at)
                    }
                    _ = await wake.next()
                    continue
                case .onward:
                    next = Self.retryPlace(from: now, lead: far * rate, left: request.eager ? outgoingLeft : nil)
                }
                passedAt = nil
                late = true
                catchUp = far + 0.5
                // Given until then, and the wait after: with the limit left
                // where it was, the try that would have made it was cut off
                // for a full reload with 43 s still in hand (2026-12-12).
                // Only so often: each try is longer than the last.
                retries += 1
                if retries <= 3 { deadline = max(deadline, Date().addingTimeInterval(catchUp + Self.handoverWait)) }
                Self.log.info("hand-over: ready after the picture passed \(at, format: .fixed(precision: 1), privacy: .public); moving the change to \(next, format: .fixed(precision: 1), privacy: .public)")
                park(at: next)
                continue
            }
            // 4. Wait for the picture to come within half a second of it.
            if left > 0.6 {
                try? await Task.sleep(for: .seconds(min(left - 0.5, 0.25)))
                continue
            }
            // 5. The change. The new stream is told to start from its parked
            //    frame at the host time the old one's clock will show that
            //    same frame, and the two are swapped as that time comes.
            let wait = (at - player.currentTime().seconds) / rate
            let host = CMClockGetTime(CMClockGetHostTimeClock())
            back.setRate(
                Float(rate), time: CMTime(seconds: at, preferredTimescale: 600),
                atHostTime: CMTimeAdd(host, CMTime(seconds: wait, preferredTimescale: 1_000_000)))
            try? await Task.sleep(for: .seconds(max(wait, 0)))
            guard stillMine() else { return false }
            guard !isPaused(), player.timeControlStatus == .playing else {
                // Paused or sought in that half second: line it up again.
                back.rate = 0
                park(at: at)
                continue
            }
            Self.log.info("hand-over: changed at \(at, format: .fixed(precision: 2), privacy: .public), on the clock")
            changePlayers(to: candidate, asset: asset, request: request, paused: false)
            changed = true
            return true
        }
        return false
    }

    /// A player told to play says it is waiting for a moment before it says
    /// it is playing, with plenty in hand. Read as a picture out of buffer,
    /// that moment had the new stream moved back to where the picture stood,
    /// and a change waiting under a pause was made a second early
    /// (2026-12-18). One that has stopped for want of anything to play has
    /// next to nothing left, and one that stays stopped is stuck whatever
    /// it holds. Held for the hand-over, it is stopped on purpose.
    static func isOnlyStarting(for waited: TimeInterval, left: Double, held: Bool) -> Bool {
        !held && left > 0.5 && waited < 1
    }

    /// How far ahead of the picture a change missed once is tried again:
    /// as long as the new stream took to be ready where it was last moved,
    /// and a little over. The seek alone says nothing of the filling: a
    /// server that took five and a half seconds each time was given under
    /// six, and missed by a hair again and again with the notice standing
    /// (2026-12-11).
    static func catchUp(after last: Double, seek: TimeInterval, ready: TimeInterval?) -> Double {
        max(last, min(seek + 0.75, 6), min((ready ?? 0) * 1.25 + 1, 15))
    }

    /// Where a missed change is tried next. No further on than the old
    /// stream has picture for (`left`): aimed past that, the picture stopped
    /// short of the place two seconds later and the new stream's fetch was
    /// started a third time, back where it stood (2026-12-12, a file; the
    /// same with a stream of the server's, 2026-12-24).
    static func retryPlace(from now: Double, lead: Double, left: Double?) -> Double {
        now + min(lead, max(left ?? lead, 0.5))
    }

    /// What is done about a change whose place the picture has passed.
    enum MissedChange: Equatable {
        /// Made a little ahead of the picture, in what the new stream has.
        case inside(Double)
        /// Left where it is: its fetch goes on, and is drawing ahead of the
        /// picture or will be there when the old stream runs out.
        case fill
        /// Tried again further on, the new stream starting its fetch there
        /// afresh.
        case onward
    }

    /// Inside what the new stream has for choice, `near` seconds ahead of
    /// the picture with `margin` in hand from there. Failing that it is
    /// given a while to draw ahead, and then tried `far` seconds on.
    ///
    /// `left` is what the old stream has to play, for a step down from one
    /// of the server's streams, and nil for any other change. The far place
    /// is then only for an old stream that will still be playing there. A
    /// 2.5 Mbps stream that had fetched up to the picture and was coming in
    /// about as fast as it played was sent 15 s on, with 3 s left to play:
    /// what it had was thrown away, the picture was held, and the stream
    /// reopened, 11 s stopped in all, six runs in ten (2026-12-24). Left to
    /// go on, it has the next seconds in hand by the time the old one is
    /// out. Close to that end, less in hand will do.
    static func afterMiss(now: Double, rate: Double, held: Double, coming: Bool, near: Double, far: Double,
                          left: Double?, margin: Double, waited: TimeInterval) -> MissedChange {
        var near = near * rate
        var margin = margin
        if let left, left < handoverRunningDry {
            near = min(near, max(left - 0.6, 0.5))
            margin = min(margin, 1)
        }
        if held - near >= margin { return .inside(now + near) }
        if waited < handoverGaining, held > 0 { return .fill }
        if let left, coming, left < far * rate + handoverRunningDry { return .fill }
        return .onward
    }

    /// Whether a stream filling from `point`, with what it has ending at
    /// `end` (nil for nothing yet), will come to `now` by itself soon
    /// enough to be waited for.
    static func willReach(_ now: Double, from point: Double, end: Double?) -> Bool {
        point <= now + handoverNear && now - max(end ?? point, point) <= handoverReach
    }

    /// For reading the frame an item stops on.
    private static func frameOutput() -> AVPlayerItemVideoOutput {
        AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
    }

    /// The frame `item` is showing, as a picture.
    private static func still(from output: AVPlayerItemVideoOutput?, of item: AVPlayerItem) -> CGImage? {
        guard let output,
              let buffer = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) else { return nil }
        let image = CIImage(cvPixelBuffer: buffer)
        return CIContext().createCGImage(image, from: image.extent)
    }

    /// A hand-over's encode being started, and whether the second player has
    /// the stream yet.
    @MainActor
    private final class Opening {
        var task: Task<Void, Never>?
        var done = false
        var doneAt: Date?
    }

    /// Where a hand-over's candidate has been sent, and whether it is there.
    @MainActor
    private final class Parking {
        var at: Double?
        var settled = false
        var failed = false
        var took: TimeInterval = 0
        var moves = 0
    }

    /// Point a stream at where it will play from before any player has it.
    ///
    /// A player given a stream reads it from the top — playlist, then the
    /// first segments — and only a seek made once it reports ready turns it
    /// round. On a transcode that is the server's encoder started at the
    /// beginning, three segments nobody will watch sent down the line, and
    /// the encoder started again at the real place: 3.8 s to be ready at
    /// five minutes in against 1.3 s aimed first, on a fast line, and on a
    /// slow one the whole of a hand-over's lead (2026-12-10: a 2.5 Mbps
    /// stream opened behind a starved 15.6 Mbps one spent 25 s on segments
    /// 0 to 6 and never reached the change point). A seek made on the item
    /// itself, before a player holds it, is kept and is where it opens.
    /// Where the stream has an initialisation file that is only half of it:
    /// see `EncodePrimer`.
    static func aim(_ item: AVPlayerItem, at seconds: Double) {
        item.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                  toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
    }

    /// Seconds of `item` loaded from `seconds` on, in the range that holds it.
    private static func loaded(_ item: AVPlayerItem, from seconds: Double) -> Double {
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            if range.start.seconds <= seconds + 0.05, range.end.seconds > seconds {
                return range.end.seconds - seconds
            }
        }
        return 0
    }

    /// Where what `item` has loaded in the range that holds `seconds` ends.
    private static func loadedEnd(_ item: AVPlayerItem, holding seconds: Double) -> Double? {
        let more = loaded(item, from: seconds)
        return more > 0 ? seconds + more : nil
    }

    /// The second player becomes the playing one, with `item` already in it
    /// at the position it plays from, and the player that was playing is
    /// emptied.
    private func changePlayers(to item: AVPlayerItem, asset: AVURLAsset, request: EngineLoadRequest, paused: Bool) {
        let outgoing = player
        let outgoingItem = outgoing.currentItem
        teardownObservers()
        loadGeneration &+= 1
        front = 1 - front
        // From here `player` is the one the new stream is in.
        outgoing.allowsExternalPlayback = false
        outgoing.isMuted = true
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        if abs(Double(player.defaultRate) - wantedRate) > 0.001 { player.defaultRate = Float(wantedRate) }
        currentURL = request.url
        loadedLive = request.live
        readAhead = request.readAhead ?? 0
        hints = request.hints
        hadFirstFrame = false
        findSeams(in: request.url)
        sourceAsset = asset
        composed = nil
        install(item, startAt: 0, paused: paused, inPlace: true)
        for surface in surfaces.allObjects { surface.bring(forward: player) }
        // The old stream is let go of once the new picture is the one
        // drawn: emptied in the same breath, its layer could go blank a
        // frame before the other is shown above it.
        outgoing.pause()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, outgoing === self.standby, outgoing.currentItem === outgoingItem else { return }
            outgoing.replaceCurrentItem(with: nil)
        }
        onPlayerChanged?()
        onExternalPlayback?(isPlayingExternally)
        deliver(.audioDelayApplied(0, refused: false))
    }

    /// The hand-over for when the player itself has to stay — see
    /// `keepsPlayer`. The replacement is prepared inside a player of its
    /// own that nothing is looking at, and installed in the playing one
    /// when the old stream's clock reaches the point the new one begins at,
    /// which costs the picture a pause of a second or so while it loads
    /// there.
    ///
    /// Returns whether the swap was made. `false` leaves everything exactly
    /// as it was — the old item is still installed and still playing.
    private func handOverInPlace(to request: EngineLoadRequest, at target: Double) async -> Bool {
        let mine = loadGeneration
        let asset = AVURLAsset(url: request.url, options: Self.assetOptions(for: request))
        let candidate = AVPlayerItem(asset: asset)
        candidate.preferredForwardBufferDuration = 0
        applySubtitleStyling(to: candidate)

        // Silent, and nothing is drawing it: this player exists only to make
        // AVFoundation fetch the playlist and fill a buffer, which an
        // `AVPlayerItem` will not do on its own.
        let preroll = AVPlayer()
        preroll.isMuted = true
        var deadline = Date().addingTimeInterval(Self.handoverLimit)
        if Self.primes(request) {
            await EncodePrimer.prime(request.url, headers: request.headers, at: target)
            guard loadGeneration == mine else { return false }
        }
        Self.aim(candidate, at: target)
        preroll.replaceCurrentItem(with: candidate)

        var ok = true

        // Woken by the candidate itself — its status and its buffer — rather
        // than by asking it every 150 ms for up to half a minute. The slow
        // tick is the backstop for what no notification announces: the
        // deadline, and this hand-over being overtaken by another load.
        let (wakes, wakeUp) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let statusWatch = candidate.observe(\.status) { _, _ in wakeUp.yield() }
        let bufferWatch = candidate.observe(\.isPlaybackLikelyToKeepUp) { _, _ in wakeUp.yield() }
        let backstop = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                wakeUp.yield()
            }
        }
        defer {
            statusWatch.invalidate()
            bufferWatch.invalidate()
            backstop.cancel()
            wakeUp.finish()
        }
        var wake = wakes.makeAsyncIterator()

        // 1. The playlist has to be readable before anything can be asked of it.
        while candidate.status == .unknown, Date() < deadline, ok {
            _ = await wake.next()
            ok = loadGeneration == mine
        }
        // 2. Move it to the point the swap will happen at and let it fill.
        if ok, candidate.status == .readyToPlay {
            let landed = await preroll.seek(
                to: CMTime(seconds: target, preferredTimescale: 600),
                toleranceBefore: .zero, toleranceAfter: .zero
            )
            ok = landed && loadGeneration == mine
            while ok, !candidate.isPlaybackLikelyToKeepUp, candidate.status == .readyToPlay,
                  Date() < deadline {
                _ = await wake.next()
                ok = loadGeneration == mine
            }
            ok = ok && candidate.isPlaybackLikelyToKeepUp
        } else {
            ok = false
        }
        if ok { request.onLinedUp?(target) }
        // 3. Wait for the picture to reach where the new stream starts —
        //    and, paused, for it to be moving again first.
        while ok, transport == .paused || ((clock ?? 0) < target - 0.2 && Date() < deadline) {
            if transport == .paused { deadline = max(deadline, Date().addingTimeInterval(Self.handoverWait)) }
            try? await Task.sleep(for: .milliseconds(250))
            ok = loadGeneration == mine && request.isAbandoned?() != true
        }

        preroll.replaceCurrentItem(with: nil)
        // Asked once more: with the picture at the place already, the wait
        // above never asks.
        guard ok, loadGeneration == mine, request.isAbandoned?() != true else { return false }

        // 4. The swap. Landing where the picture actually is rather than where
        //    it was expected to be: if step three ran out of time, the playhead
        //    is past the point this stream was opened at, and the seek below is
        //    still inside what has been fetched. Short of the target — paused,
        //    sought back, or out of time — it lands where the picture is, not
        //    ahead of it.
        let position = clock ?? 0
        let landing = position >= target - 0.2 ? max(target, position) : position
        let wasPaused = transport == .paused
        loadGeneration &+= 1
        currentURL = request.url
        loadedLive = request.live
        readAhead = request.readAhead ?? 0
        hints = request.hints
        hadFirstFrame = false
        findSeams(in: request.url)
        sourceAsset = asset
        composed = nil

        // A *new* item off the same asset, rather than the one that was
        // prerolled. "An AVPlayerItem cannot be associated with more than one
        // instance of AVPlayer" is an `NSInvalidArgumentException` thrown
        // straight through Swift, and `replaceCurrentItem(with: nil)` on the
        // preroll takes effect asynchronously, so the prerolled item is still
        // its when the next line would claim it. Building a second item costs
        // the swap a second of buffering and keeps everything the wait was
        // for: by now the server is ready, the playlist is fetched, and the
        // asset it is fetched into is this same one.
        let live = AVPlayerItem(asset: asset)
        live.preferredForwardBufferDuration = 0
        install(live, startAt: landing, paused: wasPaused)
        deliver(.audioDelayApplied(0, refused: false))
        return true
    }

    // MARK: - A manual audio offset
    //
    // There is no audio-delay control on AVPlayer, so the shift is made by
    // rebuilding the item as an `AVMutableComposition` with the audio track
    // inserted at a different time from the video. A composition is built
    // out of `AVAssetTrack`s, and an HLS asset has none — so the offset
    // reaches a direct play and a download, and cannot reach a transcode or
    // a live channel. `capabilities` says as much by leaving
    // `.audioDelayOnAnyStream` out.

    /// Seconds; positive plays the sound later than the picture. Read by the
    /// next `load`, which builds it in where it can.
    var audioDelay: Double = 0

    /// The item that carries the offset, or nil if this asset can't produce one.
    ///
    /// At composition time `c` the picture is the source's picture at `c`,
    /// and the sound is wanted from source time `c - delay`. Asking for the
    /// sound *later* therefore means starting the audio track further into
    /// the timeline and leaving the opening silent; asking for it *earlier*
    /// means throwing away the front of the audio and starting what is left
    /// at the top.
    private static func makeDelayedItem(
        url: URL, headers: [String: String], delay: Double,
        audioIndex: Int?, subtitleIndex: Int?
    ) async -> (item: AVPlayerItem, source: AVAsset, audio: Int?, subtitle: Int?)? {
        let asset = AVURLAsset(url: url, options: assetOptions(headers, encoded: false))
        guard let duration = try? await asset.load(.duration), duration > .zero,
              let video = (try? await asset.loadTracks(withMediaType: .video))?.first
        else { return nil }

        let audios = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        // The track lists the menus show are built from the audible *selection
        // group*, and the group's options come back in the same order as the
        // file's audio tracks — so the engine id indexes this too. Out of
        // range falls back to the first rather than failing.
        let audio = audioIndex.flatMap { audios.indices.contains($0) ? audios[$0] : nil } ?? audios.first
        guard let audio else { return nil }
        let usedAudio = audios.firstIndex(of: audio)

        let shift = CMTime(seconds: abs(delay), preferredTimescale: 600)
        guard duration > shift else { return nil }

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
                withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioTrack = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }

        let whole = CMTimeRange(start: .zero, duration: duration)
        do {
            try videoTrack.insertTimeRange(whole, of: video, at: .zero)
            if delay >= 0 {
                try audioTrack.insertTimeRange(
                    CMTimeRange(start: .zero, duration: duration - shift), of: audio, at: shift)
            } else {
                try audioTrack.insertTimeRange(
                    CMTimeRange(start: shift, duration: duration - shift), of: audio, at: .zero)
            }
        } catch {
            return nil
        }

        // Subtitles ride with the picture rather than the sound. Only the
        // chosen one is carried: every track in a composition is enabled, so
        // inserting them all would draw them all at once.
        let legible = ((try? await asset.loadTracks(withMediaType: .subtitle)) ?? [])
            + ((try? await asset.loadTracks(withMediaType: .text)) ?? [])
        var usedSubtitle: Int?
        if let subtitleIndex, legible.indices.contains(subtitleIndex) {
            let source = legible[subtitleIndex]
            if let track = composition.addMutableTrack(
                withMediaType: source.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? track.insertTimeRange(whole, of: source, at: .zero)
                usedSubtitle = subtitleIndex
            }
        }

        // Carried across by hand. A composition track starts out square and
        // upright whatever the source was, and a film shot in portrait plays
        // sideways without this.
        if let transform = try? await video.load(.preferredTransform) {
            videoTrack.preferredTransform = transform
        }

        let immutable = composition.copy() as? AVComposition ?? composition
        return (AVPlayerItem(asset: immutable), asset, usedAudio, usedSubtitle)
    }

    // MARK: - Transport

    func play() {
        wantsPlay = true
        if !holding { startPlaying() } else if playsUnderHold { startUnderHold() }
    }

    private func startUnderHold() {
        toldToPlay = true
        startPlaying()
    }

    func pause() {
        wantsPlay = false
        heldForHandOver = false
        player.pause()
        // It will not say it is playing now: opened as any paused stream is.
        if startWatch != nil { applyPendingSeek() }
    }

    /// Start the picture moving.
    ///
    /// `play()` rather than a rate written straight into the player.
    /// `automaticallyWaitsToMinimizeStalling` is the heuristic that holds a
    /// stream back until it has buffered enough to run without stopping, and
    /// it is built around `play()`; setting `rate` is a demand to start
    /// *now*, which on a live channel means starting on an all-but-empty
    /// buffer and stalling a second later. Only a speed that isn't 1× still
    /// needs the rate, and live never offers one.
    private func startPlaying() {
        if abs(wantedRate - 1) < 0.001 {
            player.play()
        } else {
            player.rate = Float(wantedRate)
        }
    }

    @discardableResult
    func seek(to seconds: Double) -> Bool {
        guard playerItem != nil || primingLoad else { return false }
        var target = max(0, seconds)
        // Before the item is ready the seek can't be made at all — an HLS
        // asset drops one issued before its playlist is in — so it becomes
        // the position the hold is waiting to jump to instead.
        if holding {
            pendingSeek = target
            // Past the seek the hold would have made: nothing else is left
            // to pick this one up.
            if startWatch != nil { applyPendingSeek() }
            return true
        }
        // A live playlist's seekable window slides forward as segments age
        // out of it; a target behind it is a segment the server no longer
        // holds.
        if loadedLive, let item = playerItem,
           let range = item.seekableTimeRanges.last?.timeRangeValue, range.duration > .zero {
            let clamped = CMTimeMinimum(
                CMTimeMaximum(CMTime(seconds: target, preferredTimescale: 600), range.start), range.end)
            target = clamped.seconds
        }
        hadFirstFrame = false
        seamSlip.reset()
        // Not in the player yet — a hand-over's stream waiting for its
        // encode: it opens there instead.
        if let item = playerItem, player.currentItem == nil {
            Self.aim(item, at: target)
            return true
        }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard let self, finished else { return }
            Task { @MainActor in
                self.hadFirstFrame = true
                self.deliver(.firstFrame)
            }
        }
        return true
    }

    @discardableResult
    func seek(by seconds: Double) -> Bool {
        guard let now = clock else { return false }
        return seek(to: now + seconds)
    }

    var rate: Double {
        get { wantedRate }
        set {
            wantedRate = newValue
            // The player's `defaultRate` is the documented two-way channel
            // between this and AVKit's own speed control: setting it moves
            // the tick in that menu, and the menu moving sets it back.
            if abs(Double(player.defaultRate) - newValue) > 0.001 {
                player.defaultRate = Float(newValue)
            }
            if wantsPlay, !holding, player.timeControlStatus != .paused {
                startPlaying()
            }
        }
    }

    var volume: Double = 1 {
        didSet { player.volume = Float(volume) }
    }

    var isMuted = false {
        didSet { player.isMuted = isMuted }
    }

    var transport: EngineTransport {
        if holding || heldForHandOver { return .waiting }
        switch player.timeControlStatus {
        case .paused: return .paused
        case .waitingToPlayAtSpecifiedRate: return .waiting
        case .playing: return .playing
        @unknown default: return .waiting
        }
    }

    var clock: Double? {
        if let pendingSeek { return pendingSeek }
        guard playerItem != nil else { return nil }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : nil
    }

    /// When the playhead was last thrown forward to the live edge: often
    /// enough to rescue the occasional stall, rarely enough that a channel
    /// which is genuinely dead gets reopened on the next tick instead of
    /// skipping forward for ever inside a window that isn't moving.
    private var jumpedToEdgeAt = Date.distantPast
    private static let liveEdgeJumpInterval: TimeInterval = 30

    func jumpToLiveEdge(margin: Double) -> Bool {
        guard let avItem = playerItem,
              Date().timeIntervalSince(jumpedToEdgeAt) > Self.liveEdgeJumpInterval,
              let range = avItem.seekableTimeRanges.last?.timeRangeValue,
              range.duration > .zero
        else { return false }
        // Not the very end: the last segment in a playlist is frequently still
        // being written, and landing on it is landing on the same stall again.
        let edge = CMTimeSubtract(range.end, CMTime(seconds: margin, preferredTimescale: 1))
        let target = CMTimeMaximum(edge, range.start)
        guard CMTimeCompare(target, player.currentTime()) > 0 else { return false }
        jumpedToEdgeAt = Date()
        player.seek(to: target, toleranceBefore: .positiveInfinity, toleranceAfter: .zero) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.wantsPlay else { return }
                self.startPlaying()
            }
        }
        return true
    }

    /// Re-select whichever audible option the item is already playing, which
    /// is the documented way to ask for a fresh audio mix without touching
    /// the stream. An `AVPlayer` that was decoding through an audio session
    /// that went away keeps a dead audio tap, and simply owning a live
    /// session again doesn't rebuild it; re-selecting the track makes
    /// AVFoundation tear the mix down and construct a new one against the
    /// route that now exists, and setting the rate afresh restarts the clock
    /// they share. Both are no-ops when the sound never went away.
    ///
    /// Does nothing to a composition, which has no audible selection group
    /// to re-select in; the model reloads one of those instead.
    func rebuildAudio() async {
        guard let avItem = playerItem else { return }
        if composed == nil,
           let group = try? await avItem.asset.loadMediaSelectionGroup(for: .audible),
           let current = avItem.currentMediaSelection.selectedMediaOption(in: group) {
            avItem.select(nil, in: group)
            avItem.select(current, in: group)
        }
        guard playerItem === avItem else { return }
        if wantsPlay, !holding {
            player.rate = Float(wantedRate)
        }
    }

    // MARK: - Tracks

    func selectAudio(trackID: Int?) {
        guard let avItem = playerItem, composed == nil, let trackID else { return }
        trackSwitches += 1
        Task {
            guard let group = try? await avItem.asset.loadMediaSelectionGroup(for: .audible),
                  group.options.indices.contains(trackID), playerItem === avItem else { return }
            avItem.select(group.options[trackID], in: group)
            await readTracks(on: avItem)
        }
    }

    func selectSubtitle(trackID: Int?) {
        guard let avItem = playerItem, composed == nil else { return }
        trackSwitches += 1
        Task {
            guard let group = try? await avItem.asset.loadMediaSelectionGroup(for: .legible),
                  playerItem === avItem else { return }
            if let trackID, group.options.indices.contains(trackID) {
                avItem.select(group.options[trackID], in: group)
            } else {
                avItem.select(nil, in: group)
            }
            // What was asked for and what took: a change that seems to do
            // nothing is otherwise impossible to tell from one still on its way.
            let now = avItem.currentMediaSelection.selectedMediaOption(in: group)?.displayName ?? "none"
            Self.log.notice("subtitle \(trackID.map(String.init) ?? "off", privacy: .public) of \(group.options.count) asked; showing \(now, privacy: .public)")
            await readTracks(on: avItem)
        }
    }

    /// AVFoundation adds no subtitle to a stream after the fact; the server
    /// has to put it in the manifest.
    func addExternalSubtitle(url: URL, language: String?, title: String?) {}

    private func readTracks(on avItem: AVPlayerItem) async {
        let switchesAtStart = trackSwitches
        // The original rather than the item's own asset: with an audio offset
        // in force the item is a composition, and a composition lists no
        // selectable tracks at all.
        let asset = sourceAsset ?? avItem.asset
        var list: [EngineTrack] = []

        // Every await below is a moment the item can be replaced in — a
        // quality change, the next episode — and what was read about this one
        // must not land on that.
        let audibleGroup = try? await asset.loadMediaSelectionGroup(for: .audible)
        let legibleGroup = try? await asset.loadMediaSelectionGroup(for: .legible)
        guard playerItem === avItem else { return }

        if let group = audibleGroup {
            let selected = composed == nil
                ? avItem.currentMediaSelection.selectedMediaOption(in: group).flatMap { group.options.firstIndex(of: $0) }
                : composed?.audio
            for (i, option) in group.options.enumerated() {
                list.append(EngineTrack(
                    id: i, kind: .audio, title: option.displayName, manifestName: await Self.manifestName(of: option),
                    language: option.extendedLanguageTag ?? option.locale?.identifier,
                    isSelected: i == selected
                ))
            }
        }
        if let group = legibleGroup {
            let selected = composed == nil
                ? avItem.currentMediaSelection.selectedMediaOption(in: group).flatMap { group.options.firstIndex(of: $0) }
                : composed?.subtitle
            for (i, option) in group.options.enumerated() {
                // AVFoundation lists a "CC" option for any HLS stream whose
                // manifest doesn't rule captions out, and the server's never
                // does: a row that ticks and shows nothing. Kept for a
                // channel, the one place captions do ride in the picture.
                if option.mediaType == .closedCaption, !loadedLive { continue }
                list.append(EngineTrack(
                    id: i, kind: .subtitle, title: option.displayName, manifestName: await Self.manifestName(of: option),
                    language: option.extendedLanguageTag ?? option.locale?.identifier,
                    isForced: option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
                        || option.displayName.localizedCaseInsensitiveContains("forced"),
                    isSelected: i == selected
                ))
            }
        }
        // A switch asked for while this was reading makes it out of date.
        guard trackSwitches == switchesAtStart else { return }
        tracks = Self.numbered(list, by: hints)
        deliver(.tracks(tracks))
    }

    /// The NAME a rendition has in the manifest, which AVFoundation keeps as
    /// the option's title metadata rather than as its display name.
    private static func manifestName(of option: AVMediaSelectionOption) async -> String? {
        let titles = AVMetadataItem.metadataItems(from: option.commonMetadata, filteredByIdentifier: .commonIdentifierTitle)
        guard let first = titles.first else { return nil }
        return try? await first.load(.stringValue)
    }

    /// Line the engine's tracks up with the server's numbering.
    ///
    /// Three ways, in the order they are trustworthy. The name is the
    /// strongest: Jellyfin writes each track's `DisplayTitle` into the HLS
    /// manifest as the rendition name, so on a transcode the two lists are
    /// describing themselves with the same string. Failing that, two lists of
    /// the same length are the same list — the direct-play case, where what
    /// AVFoundation can see *is* the file. Only then the language, which is
    /// the loosest: it cannot tell two English tracks apart, and picking the
    /// first is a better answer than reopening the stream to fetch a track
    /// already in it.
    static func numbered(_ tracks: [EngineTrack], by hints: [EngineTrackHint]) -> [EngineTrack] {
        var out = tracks
        for kind in [EngineTrack.Kind.audio, .subtitle] {
            let kindHints = hints.filter { $0.kind == kind }
            let indexes = out.indices.filter { out[$0].kind == kind }
            var taken = Set<Int>()
            for (position, hint) in kindHints.enumerated() {
                // A picture-based subtitle is never in a selection group: the
                // server paints it into the video or it isn't shown at all.
                if hint.isImage { continue }
                let match: Int? = {
                    if let title = hint.title, !title.isEmpty,
                       let found = indexes.first(where: {
                           !taken.contains($0)
                               && (out[$0].manifestName?.caseInsensitiveCompare(title) == .orderedSame
                                   || out[$0].title?.caseInsensitiveCompare(title) == .orderedSame)
                       }) {
                        return found
                    }
                    // An external track is a separate file on the server and
                    // is in no container this app was handed, so a
                    // same-length coincidence must not be read as a line-up.
                    if indexes.count == kindHints.count, !hint.isExternal, position < indexes.count,
                       !taken.contains(indexes[position]) {
                        return indexes[position]
                    }
                    guard let language = hint.language, !language.isEmpty else { return nil }
                    return indexes.first {
                        !taken.contains($0)
                            && Languages.matches(preference: language, tag: out[$0].language)
                            && out[$0].isForced == hint.isForced
                    }
                }()
                if let match {
                    out[match].fileIndex = hint.fileIndex
                    taken.insert(match)
                }
            }
        }
        return out
    }

    private func loadChapters(from asset: AVAsset) async -> [EngineChapter] {
        guard let locales = try? await asset.load(.availableChapterLocales), let locale = locales.first,
              let groups = try? await asset.loadChapterMetadataGroups(withTitleLocale: locale)
        else { return [] }
        var out: [EngineChapter] = []
        for (i, group) in groups.enumerated() {
            let start = group.timeRange.start.seconds
            let title = (try? await group.items
                .first(where: { $0.commonKey == .commonKeyTitle })?
                .load(.stringValue)) ?? nil
            out.append(EngineChapter(id: i, start: start, title: title ?? "Chapter \(i + 1)"))
        }
        return out
    }

    // MARK: - The picture and the sound

    /// AVPlayer honours `AVTextStyleRule` on WebVTT tracks, which is what every
    /// HLS stream from Jellyfin carries.
    var subtitleStyle = SubtitleStyle() {
        didSet {
            if let playerItem { applySubtitleStyling(to: playerItem) }
        }
    }

    private func applySubtitleStyling(to avItem: AVPlayerItem) {
        let scale = max(0.5, min(2.0, subtitleStyle.size / 100))
        var attributes: [String: Any] = [
            kCMTextMarkupAttribute_RelativeFontSize as String: scale * 100,
            kCMTextMarkupAttribute_ForegroundColorARGB as String: [1.0, 1.0, 1.0, 1.0],
        ]
        switch subtitleStyle.background {
        case .outline:
            attributes[kCMTextMarkupAttribute_BackgroundColorARGB as String] = [0.0, 0.0, 0.0, 0.0]
            attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] =
                kCMTextMarkupCharacterEdgeStyle_Uniform as String
        case .shadow:
            attributes[kCMTextMarkupAttribute_BackgroundColorARGB as String] = [0.0, 0.0, 0.0, 0.0]
            attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] =
                kCMTextMarkupCharacterEdgeStyle_DropShadow as String
        case .box:
            attributes[kCMTextMarkupAttribute_BackgroundColorARGB as String] = [0.75, 0.0, 0.0, 0.0]
            attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] =
                kCMTextMarkupCharacterEdgeStyle_None as String
        }
        if let rule = AVTextStyleRule(textMarkupAttributes: attributes) {
            avItem.textStyleRules = [rule]
        }
    }

    /// The surface that draws the player applies this as its video gravity.
    var framing: Framing = .fit
    var powerProfile: PowerProfile = .quality
    /// `continuesIfPossible` already drops the picture and keeps the sound
    /// when the app goes behind another; there is nothing to switch here.
    var pictureDecode = true

    func setDisplayRefreshRate(_ hertz: Double?) {}

    var streamFacts: EngineStreamFacts {
        var facts = EngineStreamFacts()
        guard let avItem = playerItem else { return facts }
        let size = avItem.presentationSize
        if size.width > 0, size.height > 0 {
            facts.width = Int(size.width)
            facts.height = Int(size.height)
        }
        if let event = avItem.accessLog()?.events.last {
            if event.indicatedBitrate > 0 { facts.indicatedBitrate = event.indicatedBitrate }
            if event.observedBitrate > 0 { facts.observedBitrate = event.observedBitrate }
            if event.numberOfStalls >= 0 { facts.stalls = event.numberOfStalls }
            if event.numberOfDroppedVideoFrames >= 0 {
                facts.droppedFrames = event.numberOfDroppedVideoFrames
            }
        }
        return facts
    }

    /// The bytes AVPlayer moved since the last reading over the time it
    /// spent moving them. `transferDuration` counts only the time a transfer
    /// was under way, so this is the line's speed while it was in use, even
    /// with the buffer full and segments fetched in bursts — unlike the
    /// log's `observedBitrate`, an average over the whole item that is slow
    /// to notice anything. Small deltas are left to add up: a few hundred
    /// kilobytes is mostly the connection getting going. A stream's first
    /// transfer is read another way: see `TransferMeter`.
    func takeLinkReading() -> Double? {
        guard let event = playerItem?.accessLog()?.events.last,
              event.numberOfBytesTransferred >= 0, event.transferDuration >= 0 else {
            transfers.reset()
            return nil
        }
        if event.numberOfBytesTransferred != lastSeenBytes {
            lastSeenBytes = event.numberOfBytesTransferred
            lastTransferMovedAt = Date()
        }
        return transfers.reading(bytes: event.numberOfBytesTransferred, transferSeconds: event.transferDuration,
                                 at: Date())
    }

    var linkReadingSpan: TimeInterval? { transfers.span }
    /// `transferDuration` stands still until a segment is whole.
    var linkReadingLags: Bool { true }

    /// The access log's running totals, look by look, turned into readings
    /// of the line: bytes over `transferDuration`, each since the last
    /// reading.
    ///
    /// But for a stream's first transfer. The log counts a transfer's time
    /// from when it was asked for, and adds it only once the transfer is
    /// whole: the first segment's includes however long the server took to
    /// start its encoder. On a line shaped to 50 Mbps, with the server ten
    /// seconds starting, the log showed nothing arriving for ten seconds,
    /// 15 MB in the next four, and then a `transferDuration` of 13.1 s: a
    /// reading of 9 Mbps, low enough to undersize a step, stop a climb or
    /// fail an opening the line carries (measured 2026-12-23). The byte
    /// count does move while a transfer is coming in, so until the log has
    /// counted a first transfer this meter times the arrival itself, as
    /// `takeOpeningReading` does: the bytes since the last look that found
    /// nothing new, over the clock since that look. The server's wait is
    /// then not in it, and the reading is 30 Mbps. It has to have seen the
    /// count rise at two looks or more: one that found a whole segment
    /// arrived since the last cannot say how long it took, and gives no
    /// reading where it used to give a low one.
    struct TransferMeter {
        /// The totals at the last reading, or at the first look.
        private var last: (bytes: Int64, seconds: Double)?
        /// The byte count at the last look.
        private var seen: Int64 = 0
        /// Before the first transfer is counted: the count and the time at
        /// the last look that found nothing new arriving, and how many
        /// looks in a row since have found some.
        private var quiet: (bytes: Int64, at: Date)?
        private var arrivals = 0
        /// The seconds of transfer the last reading given was taken over,
        /// by the log's count; nil when the last look gave none, and for a
        /// first transfer timed by the clock.
        private(set) var span: Double?

        mutating func reset() {
            self = TransferMeter()
        }

        /// One look at the log's totals. Bits per second, or nil when there
        /// is too little since the last reading to make one of.
        mutating func reading(bytes: Int64, transferSeconds: Double, at now: Date) -> Double? {
            defer { seen = bytes }
            span = nil
            guard let last, bytes >= last.bytes, transferSeconds >= last.seconds else {
                // The first look, or a new log event whose totals started over.
                self.last = (bytes, transferSeconds)
                quiet = (bytes, now)
                arrivals = 0
                return nil
            }
            // No transfer counted yet when the totals were last kept: what
            // has come in since is the stream's first, with the server's
            // wait in its `transferDuration`.
            if last.seconds == 0 {
                if bytes > seen { arrivals += 1 } else {
                    quiet = (bytes, now)
                    arrivals = 0
                }
                guard transferSeconds > 0 else { return nil }
                // Counted: from here on the log's own time is the measure.
                self.last = (bytes, transferSeconds)
                guard arrivals >= 2, let quiet, bytes - quiet.bytes >= Self.leastBytes else { return nil }
                return AVEngine.arrivalRate(bytes: bytes - quiet.bytes, over: now.timeIntervalSince(quiet.at))
            }
            let moved = bytes - last.bytes
            let seconds = transferSeconds - last.seconds
            guard moved >= Self.leastBytes, seconds >= 0.2 else { return nil }
            self.last = (bytes, transferSeconds)
            span = seconds
            return Double(moved) * 8 / seconds
        }

        private static let leastBytes: Int64 = 256 * 1024
    }

    var isFetching: Bool {
        Date().timeIntervalSince(lastTransferMovedAt) < 2
    }

    /// Before the first frame `takeLinkReading` has nothing to say: the
    /// log's `transferDuration` stays at zero until a whole segment is in,
    /// and then counts the wait for the server to make the segment as time
    /// spent transferring; `observedBitrate` averages over that wait too.
    /// What the log does keep up to date while a segment is still coming
    /// in is its byte count, so the reading here is that count's rise over
    /// the clock since the last call (measured 2026-12-23: a 12 MB first
    /// segment on a 3 Mbps line showed bytes climbing every second for 38
    /// seconds with `transferDuration` at zero throughout; one held back
    /// ten seconds by the server on a 50 Mbps line showed none until it
    /// came, then all of it in two). Nothing arriving is no reading.
    ///
    /// The same in the middle of a stream (measured 2026-12-24: 16 Mbps in
    /// 6 s segments, the line cut from 40 to 4 Mbps with 14 s read ahead).
    /// The count rose by half a megabyte every second, through the stall
    /// and out of it, while `transferDuration` stood still for 23 s.
    func takeOpeningReading() -> Double? {
        guard let event = playerItem?.accessLog()?.events.last, event.numberOfBytesTransferred >= 0 else {
            lastArrival = nil
            return nil
        }
        let now = (bytes: event.numberOfBytesTransferred, at: Date())
        defer { lastArrival = now }
        guard let last = lastArrival, now.bytes >= last.bytes else { return nil }
        return Self.arrivalRate(bytes: now.bytes - last.bytes, over: now.at.timeIntervalSince(last.at))
    }

    /// Bits per second for `bytes` arriving over `seconds` of the clock, or
    /// nil for too short a look or too little to call arriving: a playlist
    /// or a header is not the stream coming in.
    nonisolated static func arrivalRate(bytes: Int64, over seconds: TimeInterval) -> Double? {
        guard seconds >= 1, bytes >= 16 * 1024 else { return nil }
        return Double(bytes) * 8 / seconds
    }

    // MARK: - Observers

    private func installObservers(on avItem: AVPlayerItem) {
        timeObserverOwner = player
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: avItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.deliver(.ended(.finished)) }
        }

        // Where a mid-playback HLS failure actually shows up. An item whose
        // playlist or segments go bad twenty minutes in does not move to
        // `.failed` — it has been playing, so its status stays `readyToPlay`
        // — it posts this instead, with the CoreMedia code in the user info.
        failedEndObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: avItem, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error
                self?.fail(error, duringPlayback: true)
            }
        }

        lastVariantBitrate = nil
        variantChangesCountFrom = Date().addingTimeInterval(10)
        accessLogObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.newAccessLogEntryNotification,
            object: avItem, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                self?.noteVariantChange(note.object as? AVPlayerItem)
            }
        }

        stallObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification,
            object: avItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // A stream still being held open at its start position is not
                // a stream that can't keep up: the rate is deliberately 0 and
                // the buffer is empty because it hasn't been let play yet.
                guard let self, !self.holding else { return }
                self.reportBuffering(true)
            }
        }

        // Duration and track lists only become known once enough of the asset
        // has loaded, so they're read when the status flips rather than now.
        avItem.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated {
                    guard let self, self.playerItem === avItem else { return }
                    if status == .readyToPlay {
                        self.deliver(.fileLoaded)
                        self.applyPendingSeek()
                        self.watchForPicture(on: avItem)
                        Task {
                            await self.readTracks(on: avItem)
                            let chapters = await self.loadChapters(from: self.sourceAsset ?? avItem.asset)
                            guard self.playerItem === avItem else { return }
                            self.deliver(.chapters(chapters))
                        }
                    } else if status == .failed {
                        self.fail(avItem.error, duringPlayback: false)
                    }
                }
            }
            .store(in: &statusObservers)

        // Whether this stream has a picture, asked of the thing that would be
        // drawing it. `loadTracks` answers for a file and says nothing at all
        // about an HLS stream; `presentationSize` is the size of the picture
        // actually being presented, so a non-zero one settles the question.
        avItem.publisher(for: \.presentationSize)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] size in
                MainActor.assumeIsolated {
                    guard let self, self.playerItem === avItem, size != .zero else { return }
                    self.pictureWatchdog?.cancel()
                    self.pictureWatchdog = nil
                    self.deliver(.videoSize(size))
                }
            }
            .store(in: &statusObservers)

        avItem.publisher(for: \.isPlaybackLikelyToKeepUp)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] keepUp in
                MainActor.assumeIsolated {
                    guard let self, self.playerItem === avItem, keepUp else { return }
                    self.reportBuffering(false)
                }
            }
            .store(in: &statusObservers)

        avItem.publisher(for: \.isPlaybackBufferEmpty)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] empty in
                MainActor.assumeIsolated {
                    guard let self, self.playerItem === avItem, empty, self.wantsPlay, !self.holding else { return }
                    self.reportBuffering(true)
                }
            }
            .store(in: &statusObservers)
    }

    private func teardownObservers() {
        pictureWatchdog?.cancel()
        pictureWatchdog = nil
        startWatch = nil
        if let timeObserver { (timeObserverOwner ?? player).removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failedEndObserver { NotificationCenter.default.removeObserver(failedEndObserver) }
        failedEndObserver = nil
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        stallObserver = nil
        if let accessLogObserver { NotificationCenter.default.removeObserver(accessLogObserver) }
        accessLogObserver = nil
        statusObservers.removeAll()
    }

    private func reportBuffering(_ buffering: Bool) {
        guard buffering != reportedBuffering else { return }
        reportedBuffering = buffering
        deliver(.buffering(buffering))
    }

    /// Read a downloaded stream's seams for the stream now loading. Nothing
    /// to find in anything but a package on this device.
    private func findSeams(in url: URL) {
        seamSlip = SeamSlip()
        seamLookedAt = nil
        removeGapObserver()
        guard url.isFileURL, url.pathExtension.lowercased() == "movpkg" else { return }
        let mine = loadGeneration
        Task {
            let reading = await StreamSeams.seams(inPackage: url)
            guard loadGeneration == mine else { return }
            // Said on every opening: without it a log can't tell a download
            // with no joins from one whose joins were missed, nor either from
            // one that couldn't be read.
            guard let reading else {
                Self.log.error("download opened, and its timestamps could not be read: joins in its sound not looked for")
                return
            }
            let seams = reading.seams
            Self.log.notice("download opened with \(seams.count, privacy: .public) joins in its sound, \(reading.segments, privacy: .public) segments read: \(SeamSlip.summary(seams), privacy: .public)")
            guard !seams.isEmpty else { return }
            seamSlip.seams = seams
            watchForGaps()
        }
    }

    private var playheadSeen: (player: ObjectIdentifier, host: TimeInterval, at: Double, rate: Float)?

    private func removeGapObserver() {
        if let gapObserver { (gapObserverOwner ?? player).removeTimeObserver(gapObserver) }
        gapObserver = nil
    }

    /// Step over the holes in a downloaded stream as playback reaches them.
    ///
    /// A hole is a segment the server handed over half-written: neither its
    /// picture nor its sound is on this device past the point it was cut.
    /// Left to play, the sound of the next segment starts at once and runs
    /// that far ahead of a picture that has nothing to show. There is nothing
    /// there to wait for, so the playhead goes straight to where the stream
    /// picks up — a jump cut, which is what the hole honestly is.
    private func watchForGaps() {
        let starts = seamSlip.gapStarts
        guard !starts.isEmpty else { return }
        let times = starts.map { NSValue(time: CMTime(seconds: $0, preferredTimescale: 600)) }
        gapObserverOwner = player
        gapObserver = player.addBoundaryTimeObserver(forTimes: times, queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.stepOverGap() }
        }
    }

    private func stepOverGap() {
        guard !holding, player.timeControlStatus == .playing else { return }
        let now = player.currentTime().seconds
        guard now.isFinite, let landing = seamSlip.landing(past: now) else { return }
        Self.log.notice("hole in the download at \(now, format: .fixed(precision: 1), privacy: .public); stepping to \(landing, format: .fixed(precision: 1), privacy: .public)")
        seamSlip.reset()
        player.seek(to: CMTime(seconds: landing, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Put the sound back on the picture once a downloaded stream's seams
    /// have carried it far enough off.
    ///
    /// AVPlayer plays the audio either side of an encoder restart end to end,
    /// whether the two overlap or leave a hole, so each one crossed leaves
    /// the sound behind the picture or ahead of it (see `StreamSeams`). A
    /// seek makes it read the timestamps again, which is all skipping forward
    /// and back ever did to cure it; this is that seek, to the frame already
    /// showing. It costs a blink — about 70 ms on a package — so it waits
    /// until the slip is past what reads as in sync rather than spending one
    /// on every seam.
    private func reanchorIfSoundHasSlipped(at time: CMTime) {
        let now = ProcessInfo.processInfo.systemUptime
        let since = seamLookedAt.map { now - $0 } ?? 0
        seamLookedAt = now
        if since > SeamSlip.longestStep, player.timeControlStatus == .playing {
            Self.log.notice("playhead not looked at for \(since, format: .fixed(precision: 1), privacy: .public) s, now \(time.seconds, format: .fixed(precision: 1), privacy: .public)")
        }
        let before = seamSlip.slip
        defer {
            let slip = seamSlip.slip
            if slip != before, slip != 0 {
                Self.log.notice("passed a join at \(time.seconds, format: .fixed(precision: 1), privacy: .public); sound now \(Int((slip * 1000).rounded()), privacy: .public) ms out")
            }
        }
        guard time.seconds.isFinite, seamSlip.advance(to: time.seconds, played: since * max(1, wantedRate)) else { return }
        // Paused or waiting: it is made at the first look once playing.
        guard player.timeControlStatus == .playing else { return }
        let slip = seamSlip.slip
        seamSlip.reset()
        Self.log.notice("sound \(Int((abs(slip) * 1000).rounded()), privacy: .public) ms \(slip > 0 ? "late" : "early", privacy: .public) after seams; re-anchoring at \(time.seconds, format: .fixed(precision: 1), privacy: .public)")
        player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Say so in the log when the playhead moves by more or less than the
    /// time that went by. It is the sound's clock: a step in it that no seek
    /// made is the sound losing or gaining a piece, and nothing else recorded
    /// when that happened, only when the player was closed over it.
    private func noteUnevenPlayhead() {
        let host = ProcessInfo.processInfo.systemUptime, now = player.currentTime().seconds
        defer { playheadSeen = (ObjectIdentifier(player), host, now, player.rate) }
        guard let last = playheadSeen, last.player == ObjectIdentifier(player), last.rate == player.rate, player.rate > 0,
              now.isFinite, last.at.isFinite, player.timeControlStatus == .playing, !holding,
              let step = Self.unevenStep(from: last.at, to: now, in: host - last.host, rate: Double(player.rate)) else { return }
        Self.log.notice("playhead \(step > 0 ? "ahead of" : "behind", privacy: .public) the clock by \(Int((abs(step) * 1000).rounded()), privacy: .public) ms at \(now, format: .fixed(precision: 1), privacy: .public)")
    }

    /// How far a playhead got beyond the time that passed; nil for near
    /// enough. Less than this is the reading, not the playing.
    nonisolated static func unevenStep(from: Double, to: Double, in elapsed: Double, rate: Double) -> Double? {
        guard elapsed > 0, elapsed < 60 else { return nil }
        let step = (to - from) - elapsed * rate
        return abs(step) >= 0.04 ? step : nil
    }

    private func tick(_ time: CMTime) {
        guard let avItem = playerItem else { return }
        noteUnevenPlayhead()
        // A stream still opening at a position sits at the position it was
        // asked to start from, whatever the player's clock currently says.
        // Reading that clock would show 0:00 on the scrubber and report 0:00
        // to the server as this item's resume point.
        if !holding {
            deliver(.position(time.seconds.isFinite ? time.seconds : 0))
            reanchorIfSoundHasSlipped(at: time)
        }
        let d = avItem.duration.seconds
        // A live HLS stream has no meaningful duration; the seekable range
        // is what the scrubber can honestly offer.
        var duration: Double?
        if d.isFinite, d > 0 {
            duration = d
        } else if let range = avItem.seekableTimeRanges.last?.timeRangeValue {
            duration = loadedLive ? 0 : (range.start.seconds + range.duration.seconds)
        }
        if let duration, duration != lastReportedDuration {
            lastReportedDuration = duration
            deliver(.duration(duration))
        }
        if let loaded = avItem.loadedTimeRanges.last?.timeRangeValue {
            deliver(.cachedUntil(loaded.start.seconds + loaded.duration.seconds))
        }
        if !holding, !heldForHandOver {
            let paused = player.timeControlStatus == .paused
            if paused != lastReportedPaused {
                lastReportedPaused = paused
                deliver(.paused(paused))
            }
            // Both ways, every tick. Waiting is buffering; playing is not —
            // and the flags above don't always say so: a file on this device
            // has `isPlaybackLikelyToKeepUp` true from the start, so an empty
            // buffer reported as it began had nothing to clear it, and the
            // centre button span over a picture that was playing.
            switch player.timeControlStatus {
            case .waitingToPlayAtSpecifiedRate: reportBuffering(true)
            case .playing: reportBuffering(false)
            default: break
            }
        }
        // Frames given up on, as a running total. `accessLog()` hands back a
        // fresh copy of every event since the stream opened — a copy that
        // grows for the length of a film — so it is read every ten seconds
        // rather than twice a second.
        let now = Date()
        if now.timeIntervalSince(droppedFramesSampledAt) >= 10, !holding {
            droppedFramesSampledAt = now
            if let event = avItem.accessLog()?.events.last, event.numberOfDroppedVideoFrames >= 0 {
                deliver(.droppedFrames(event.numberOfDroppedVideoFrames))
            }
        }
    }

    /// Jump to the position this stream was started at, now that its asset can
    /// answer a seek.
    /// `again` when a stream told to play is looked at once more.
    private func applyPendingSeek(again: Bool = false) {
        startWatch = nil
        guard let target = pendingSeek else {
            hadFirstFrame = true
            deliver(.firstFrame)
            return
        }
        // Both answers below belong to the item this seek was made on, and
        // must not release the hold of whatever has replaced it since.
        let seekItem = playerItem.map { ObjectIdentifier($0) }
        let opening = opening(for: target)
        var seeks = false
        if case .seek = opening { seeks = true }
        // A transcode that has to be encoding at the offset before it can
        // serve it can take tens of seconds to answer, and a server that has
        // given up never answers at all. Either way the hold has to end. Not
        // put off by asking again, or it might never.
        if seeks || !again {
            seekWatchdog?.cancel()
            seekWatchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self, self.holding,
                      self.playerItem.map({ ObjectIdentifier($0) }) == seekItem else { return }
                self.releaseHold(at: nil)
            }
        }
        switch opening {
        case .open:
            Self.log.info("opened at its place, no seek: \(self.openingFigures(target), privacy: .public)")
            releaseHold(at: max(target, player.currentTime().seconds))
            return
        case .wait:
            readElsewhere = 0
            // Playing, or stopped by something other than this engine:
            // looked at again either way.
            askAgain(on: player.publisher(for: \.timeControlStatus).filter { $0 != .waitingToPlayAtSpecifiedRate })
            return
        case .askAgain:
            readElsewhere += 1
            askAgain(on: Just(()).delay(for: .milliseconds(100), scheduler: DispatchQueue.main))
            return
        case .seek(let reason):
            if toldToPlay {
                Self.log.notice("sought under the hold, \(reason, privacy: .public): \(self.openingFigures(target), privacy: .public)")
            }
        }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard let self else { return }
            Task { @MainActor in
                // The target is re-read: a seek made by the viewer during the
                // hold replaces it, and lands as this one's completion.
                guard finished, self.playerItem.map({ ObjectIdentifier($0) }) == seekItem,
                      let landed = self.pendingSeek else { return }
                if abs(landed - target) > 0.5 {
                    // Moved during the hold: make the new seek instead.
                    self.pendingSeek = nil
                    self.pendingSeek = landed
                    self.applyPendingSeek()
                    return
                }
                self.releaseHold(at: landed)
            }
        }
    }

    /// What to do about the place a stream was held for, now it is ready.
    enum HeldOpening: Equatable {
        /// It is playing there: no seek.
        case open
        /// It stands there and hasn't started: asked again when it does.
        case wait
        /// Its clock says somewhere else, which one reading doesn't settle.
        case askAgain
        case seek(String)
    }

    /// Whether a stream told to play under the hold is opening at the place
    /// it is held for, so that no seek is wanted.
    ///
    /// Such an item says it is ready only as it starts to play, and a seek
    /// to where it stands is then no small thing: made 5 ms after it had
    /// started, AVPlayer stopped it, dropped the 6 s it had and fetched
    /// again from five segments back, 17 s more of a still picture on a
    /// 4 Mbps line (2026-12-24). So the seek is for a stream that needs it:
    /// one that was not told to play, or was paused; one whose place the
    /// viewer has moved since; one whose aim was dropped, by its clock, read
    /// `elsewhere` times over. What it says it has loaded is not asked: in
    /// Picture in Picture that can begin a third of a second past the place
    /// it is playing at. Its clock starts a tenth of a second short of the
    /// place, for the sound to be on its way, and may have run on a little
    /// by the time it is asked.
    static func opening(at aimed: Double?, for target: Double, now: Double, toldToPlay: Bool,
                        status: AVPlayer.TimeControlStatus, elsewhere: Int) -> HeldOpening {
        if status == .paused { return .seek("paused") }
        guard let aimed, toldToPlay else { return .seek("not told to play") }
        if abs(target - aimed) >= 0.05 { return .seek("its place was moved") }
        guard now > aimed - 0.5, now < aimed + 3 else {
            return elsewhere < 2 ? .askAgain : .seek("its clock is somewhere else")
        }
        return status == .playing ? .open : .wait
    }

    private func opening(for target: Double) -> HeldOpening {
        guard let item = playerItem, player.currentItem === item else { return .seek("not in the player") }
        return Self.opening(at: aimedAt, for: target, now: player.currentTime().seconds,
                            toldToPlay: toldToPlay && wantsPlay, status: player.timeControlStatus,
                            elsewhere: readElsewhere)
    }

    /// The figures `opening` was judged by, and what is loaded, for the log.
    private func openingFigures(_ target: Double) -> String {
        let loaded = (playerItem?.loadedTimeRanges ?? []).map {
            String(format: "%.3f-%.3f", $0.timeRangeValue.start.seconds, $0.timeRangeValue.end.seconds)
        }
        return String(format: "aimed %.3f, wanted %.3f, clock %.3f, status %ld, loaded [%@]",
                      aimedAt ?? -1, target, player.currentTime().seconds, player.timeControlStatus.rawValue,
                      loaded.joined(separator: ", "))
    }

    /// Asks `applyPendingSeek` again when `sign` comes, unless the hold has
    /// ended or the item gone by then.
    private func askAgain<P: Publisher>(on sign: P) where P.Failure == Never {
        let asked = playerItem.map { ObjectIdentifier($0) }
        startWatch = sign.first().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.startWatch != nil, self.holding,
                      self.playerItem.map({ ObjectIdentifier($0) }) == asked else { return }
                self.applyPendingSeek(again: true)
            }
        }
    }

    /// Start playing the stream that was held open at a position.
    private func releaseHold(at target: Double?) {
        seekWatchdog?.cancel()
        seekWatchdog = nil
        startWatch = nil
        guard holding else { return }
        pendingSeek = nil
        if let target { deliver(.position(target)) }
        hadFirstFrame = true
        deliver(.firstFrame)
        // One already playing under the hold is not told again.
        if wantsPlay, player.timeControlStatus != .playing || abs(Double(player.rate) - wantedRate) > 0.001 {
            startPlaying()
        }
    }

    /// Give the stream a few seconds to produce a frame, then take silence for
    /// an answer. A backstop, not the main test: an HLS master playlist that
    /// advertises `RESOLUTION=1920x1080` gives the item that size whether or
    /// not a frame ever decodes, so the model's reading of the stream — see
    /// `StreamDiagnosis` — outranks anything measured here.
    private func watchForPicture(on avItem: AVPlayerItem) {
        pictureWatchdog?.cancel()
        guard avItem.presentationSize == .zero else { return }
        pictureWatchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.playerItem === avItem else { return }
            self.pictureWatchdog = nil
            guard avItem.presentationSize == .zero else { return }
            self.deliver(.noPicture)
        }
    }

    /// AVPlayer moving to another variant of the playlist it is reading.
    /// Most Jellyfin transcodes offer one variant and never get here; live
    /// TV, IPTV and a direct-streamed HLS source can offer several, and
    /// AVPlayer moves between them as the connection changes without asking
    /// anyone. Small wobbles are ignored — a step has to be at least 15%
    /// either way to be one somebody could see.
    private func noteVariantChange(_ avItem: AVPlayerItem?) {
        guard let rate = avItem?.accessLog()?.events.last?.indicatedBitrate, rate > 0 else { return }
        defer { lastVariantBitrate = rate }
        guard let previous = lastVariantBitrate, Date() >= variantChangesCountFrom else { return }
        let ratio = rate / previous
        guard ratio >= 1.15 || ratio <= 1 / 1.15 else { return }
        deliver(.variantChanged(bitsPerSecond: rate))
    }

    // MARK: - Failures

    private func fail(_ error: (any Error)?, duringPlayback: Bool) {
        Self.log.error(
            "stream failure live=\(self.loadedLive) duringPlayback=\(duringPlayback): \(error?.localizedDescription ?? "no error", privacy: .public) [\(Self.codes(of: error), privacy: .public)]")
        // What the player itself wrote down, which for a stream or a download
        // says more than the error does. No addresses: they carry the token.
        for event in playerItem?.errorLog()?.events.suffix(5) ?? [] {
            Self.log.error(
                "player's own log: \(event.errorDomain, privacy: .public) \(event.errorStatusCode, privacy: .public) \(event.errorComment ?? "", privacy: .private)")
        }
        pendingSeek = nil
        startWatch = nil
        seekWatchdog?.cancel()
        seekWatchdog = nil
        deliver(.failed(EngineFailure(
            message: error?.localizedDescription,
            duringPlayback: duringPlayback,
            isSessionLoss: Self.isRecoverableStreamFailure(error),
            isDisplayRefusal: Self.isDisplayRefusal(error)
        )))
    }

    /// An error and what is under it, as numbers: "Cannot open" is one
    /// sentence for a dozen different reasons.
    static func codes(of error: (any Error)?) -> String {
        var out: [String] = []
        var next = error.map { $0 as NSError }
        while let this = next, out.count < 5 {
            out.append("\(this.domain) \(this.code)")
            next = this.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return out.isEmpty ? "none" : out.joined(separator: " < ")
    }

    /// iOS won't send an HDR stream to a screen that is being recorded or
    /// mirrored. A stream has SDR versions in its playlist to use instead; a
    /// download holds only the one, and is refused as "Cannot open" with this
    /// code. The same file opens as soon as the recording stops (measured on
    /// an iPhone, 2026-12-21, where the recorder was the test tool's own).
    static func isDisplayRefusal(_ error: (any Error)?) -> Bool {
        var next = error.map { $0 as NSError }
        while let this = next {
            if this.domain == AVFoundationErrorDomain,
               this.code == AVError.Code.noCompatibleAlternatesForExternalDisplay.rawValue { return true }
            next = this.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// CoreMedia codes that mean the session went bad rather than the media
    /// being unplayable.
    ///
    /// -12889 is the player asking for a segment the playlist no longer
    /// lists. -12888 is its sibling, a playlist that stopped being updated.
    /// -12660 is a 403 on a segment, which on Jellyfin is a transcode whose
    /// session the server has already closed. -1102 is its 401. -12927 is the
    /// read itself failing part-way through — the connection went away
    /// between two reads of the same file. Deliberately a short list:
    /// anything not on it is treated as real, and a file that genuinely will
    /// not decode must reach the error card on its first try rather than
    /// after two silent retries.
    private static let recoverableMediaCodes: Set<Int> = [-12889, -12888, -12927, -12660, -1102]

    /// The URL-loading failures worth one more go: the connection dropped, the
    /// request timed out, the host went away for a moment. A secure handshake
    /// that failed is one of them: on a poor Wi-Fi line the handshake is cut
    /// off half way (-9816, the server's end closed with no notice), and it
    /// reads as a TLS error, not a lost connection. That error went straight
    /// to the error card mid-film (2026-12-13). A certificate the device
    /// refuses is not on the list: asking again gets the same certificate.
    private static let recoverableURLCodes: Set<Int> = [
        NSURLErrorNetworkConnectionLost,
        NSURLErrorTimedOut,
        NSURLErrorCannotConnectToHost,
        NSURLErrorResourceUnavailable,
        NSURLErrorSecureConnectionFailed,
        NSURLErrorNotConnectedToInternet,
        NSURLErrorDNSLookupFailed,
    ]

    /// The code is looked for on the error *and* on whatever it is wrapping.
    /// AVFoundation reports these as an `AVFoundationErrorDomain` failure with
    /// the CoreMedia one underneath, and the outer code says nothing useful.
    static func isRecoverableStreamFailure(_ error: (any Error)?) -> Bool {
        guard let error else { return false }
        var pending: [NSError] = [error as NSError]
        var seen = 0
        while seen < pending.count, seen < 4 {
            let next = pending[seen]
            seen += 1
            if next.domain == "CoreMediaErrorDomain", recoverableMediaCodes.contains(next.code) {
                return true
            }
            if next.domain == NSURLErrorDomain, recoverableURLCodes.contains(next.code) {
                return true
            }
            if let under = next.userInfo[NSUnderlyingErrorKey] as? NSError { pending.append(under) }
        }
        return false
    }

    private func deliver(_ event: EngineEvent) {
        continuation.yield(event)
    }
}

/// An asset already reading its playlist — see `AVEngine.prepare`. Reading
/// the playlist is what gets the server encoding, and what leaves the first
/// frame nothing to wait on.
final class AVPreparedStream: PreparedStream {
    let asset: AVURLAsset
    var url: URL { asset.url }

    init(asset: AVURLAsset) {
        self.asset = asset
        Task { _ = try? await asset.load(.isPlayable) }
    }

    func cancel() {
        asset.cancelLoading()
    }
}
