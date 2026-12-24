//  The player: Jellyfin on one side, an engine on the other.
//
//  One class for iPhone, iPad, Mac and Apple TV. It owns the Jellyfin half of
//  playing something — which stream to ask for, where it resumes, what to
//  report, which track the viewer wants, what comes next, the queue, the sleep
//  timer, Now Playing, Live TV recovery — and drives a `PlaybackEngine` for the
//  decoding. The engine is AVPlayer (`AVEngine`) or libmpv (`MPVEngine`),
//  chosen per stream by `EnginePolicy` (`PlayerModel+Engine`): AVPlayer by
//  default on anything with a battery, mpv when the file or the viewer asks
//  for something AVPlayer cannot give, mpv always on the Apple TV. The
//  AVPlayer engine lives for the life of the app, since SharePlay and the
//  AirPlay picker want its player before anything plays; the mpv handle is
//  made when a stream needs it and destroyed when the player comes down.
//
//  Everything outside the player — the library, the guide, Settings, the Now
//  Playing card — calls `PlayerModel.shared.play(item:)` and never learns which
//  engine is underneath. Each engine reports through one `AsyncStream` of
//  `EngineEvent`s, drained in `handle` below; the Jellyfin orchestration hangs
//  off that one stream rather than off either engine's own observers.
//
//  The file is split: this one holds the state, the engine wiring, the event
//  handling and the transport; `PlayerModel+Playback` starts and recovers
//  streams on every platform; `PlayerModel+Engine` chooses the engine and
//  hands a stream from one to the other; `PlayerModel+Tracks` the track menus,
//  subtitles and the audio offset; `PlayerModel+Extras` the queue, Up Next,
//  reporting and the read-outs; `PlayerModel+Chrome` what the shared chrome
//  asks. One shape on every platform: the Apple TV has a queue like the rest,
//  no downloads (so `isLocal` is simply false there), and the few things that
//  are its alone — the display's frame rate, the screensaver, the sync clips'
//  code — sit behind the one `#if os(tvOS)` each needs.

import Foundation
import OSLog

#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Call-shaped values

/// How a stream came to be started, for the things that care about the
/// difference. Kept apart from the options because it describes the *call*, not
/// the stream — it must not survive into the next one.
struct StartMeta: Sendable {
    /// The bitrate wasn't a fresh choice by the user, it carried over from the
    /// last stream. Adaptive quality keeps its ceiling across these, so one bad
    /// stretch of network doesn't pin a whole binge to 1.5 Mbps.
    var inherited: Bool = false
    var quiet: Bool = false
    /// The stall watchdog opening a live stream again rather than anyone
    /// choosing to play something. Must not be counted as a fresh start, or
    /// the budget of attempts resets on every attempt.
    var reopening: Bool = false
    /// The player quietly reopening after the session behind it went bad.
    var recovering: Bool = false
    /// Try again, on the error card.
    var triedAgain: Bool = false
    /// The line this opens on is the one that just failed the title: Auto
    /// watches the opening (`PlayerModel.opensJudged`).
    var followsFailure: Bool { recovering || triedAgain }
    /// Autoplay carrying a subtitle-forced transcode into the next episode,
    /// and with it the way back to direct play once that subtitle is off.
    var carriesSubtitleTranscode: Bool = false
    /// The same title reopened for a different audio or subtitle track. Loaded
    /// straight away rather than handed over: a hand-over opens the new
    /// stream some seconds ahead and swaps when the playhead gets there,
    /// which for a quality change is seamless and for a subtitle is those
    /// seconds of the old stream with none, under a menu saying it is on.
    var forTracks: Bool = false
    /// A download left for the server's stream of the same title, for a
    /// soundtrack the download doesn't carry: the stream is wanted though a
    /// copy is on the device, and the track asked for stands though the
    /// title is, to the player, a new one.
    var leavingDownloadForTrack: Bool = false
    /// A quality somebody picked from the menu, as against one Auto moved
    /// to. Loaded straight away for the same reason: handed over, the old
    /// stream played on for many seconds while the new one was
    /// lined up behind it, and a choice that changes nothing for that long
    /// reads as a choice that didn't take. Auto's own moves, which nobody
    /// is waiting on, are still handed over without a break in the picture.
    var atOnce: Bool = false
    /// The one change of quality made as sharing begins, which
    /// the hold that stops every other move lets through. See
    /// `PlayerModel.pickForSharing`.
    var forSharing: Bool = false
    /// Adaptive quality's announcement of the move this stream is. The start
    /// clears whatever notice was up, so it is shown from there: put up
    /// before the reopen, it was cleared again before it was ever drawn.
    var notice: PlayerModel.BitrateNotice?
}

struct StreamOptions: Sendable {
    /// nil = direct play; a number forces a transcode at that bitrate.
    var maxBitrate: Int?
    /// Whether `maxBitrate` is an answer or an absence, so "direct play" and
    /// "nobody said" aren't confused — see the long note this replaces.
    var bitrateIsChosen: Bool = false
    var forceTranscode: Bool = false
    /// Make the server encode picture and sound together rather than copying
    /// either bitstream through — the one lever that reaches a transcode
    /// desync at its cause. Implies `forceTranscode`.
    var forceFullEncode: Bool = false
    var resume: Bool = true
    var live: Bool = false
    /// Explicit start position, overriding resume.
    var startSeconds: Double?
    /// The tracks this stream was asked for, in the server's own numbering.
    /// `nil` leaves it to the server; `-1` for the subtitle means none.
    var audioStreamIndex: Int?
    var subtitleStreamIndex: Int?
    /// Which of the title's versions (its media sources), where it has
    /// several and one was picked. `nil` leaves it to the server, which
    /// plays the first. Carried through a reopen of the same title; dropped
    /// for any other, whose versions are its own.
    var mediaSourceId: String?
}

/// One entry in a track menu. `avIndex` (here, the engine's track id) says the
/// track is in the stream that is playing and choosing it costs a frame;
/// `serverIndex` says the server has it and this stream does not, and choosing
/// it costs a new stream.
struct TrackOption: Identifiable, Hashable, Sendable {
    var serverIndex: Int?
    var avIndex: Int?
    var label: String
    var language: String?
    var isForced: Bool
    /// On a download: a track the copy on this device doesn't hold in any
    /// form, to be had only by leaving it for the server's stream.
    var streamOnly = false
    /// A subtitle file the engine fetches and adds with the stream left
    /// playing (mpv), so picking it, though not in the stream, reopens nothing.
    var addedAsFile = false

    /// A text subtitle the app fetches as a file and draws over Apple's
    /// player itself, the stream left playing. See
    /// `PlayerModel+DrawnSubtitles`.
    var drawnByApp = false

    var needsNewStream: Bool { avIndex == nil }
    /// Picking it asks the server for a new stream.
    var reopensStream: Bool { needsNewStream && !addedAsFile && !drawnByApp }
    var id: Int { serverIndex ?? -(( avIndex ?? 0) + 1) }
}

#if !os(tvOS)
/// Something picked on a download that the download can't give: a soundtrack
/// or a subtitle it doesn't carry, or one of the server's qualities. Each
/// means leaving the copy on this device for a stream, which is asked first.
enum StreamSwitch: Equatable, Sendable {
    case audio(TrackOption)
    case subtitle(TrackOption)
    /// A rung of the Quality card: `nil` is Direct.
    case quality(Int?)
}

/// One of a download's subtitle files, read into lines: which download and
/// which of its files, so it is shown over that download and no other.
struct SidecarOverlay: Equatable, Sendable {
    var recordId: String
    var index: Int
    var cues: [SubtitleCue]
}
#endif

/// One selectable track as the engine lists it, the shape the menus are
/// built on, made from `EngineTrack` on every engine.
struct PlayerTrack: Identifiable, Hashable, Sendable {
    var id: Int
    var label: String
    var language: String?
    var isForced: Bool
}

struct Chapter: Identifiable, Hashable, Sendable {
    var id: Int
    var start: Double
    var title: String
}

@MainActor
@Observable
final class PlayerModel {
    static let shared = PlayerModel()

    /// Every way the player comes down is written here with why.
    /// `log show --predicate 'subsystem == "<bundle id>"'`.
    nonisolated static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "player")

    // MARK: - Published state

    var isActive = false {
        didSet {
            holdScreenAwake()
            #if !os(tvOS)
            // A download's fixing stands aside while the player is up; what
            // it left is finished now. See `DownloadRepair`.
            if oldValue, !isActive { DownloadRepair.sweep() }
            #endif
        }
    }
    var isPaused = false {
        didSet {
            holdScreenAwake()
            pausedStateChanged(from: oldValue)
        }
    }
    /// When the stream was paused, and when the server last answered for
    /// it while paused — see `PlayerModel+Pause`.
    @ObservationIgnored var pausedAt: Date?
    /// The system's uptime at the pause, which stops while the device
    /// sleeps — see `sleptSincePause`.
    @ObservationIgnored var pausedUptime: TimeInterval = 0
    @ObservationIgnored var lastKeepAliveAt = Date.distantPast
    @ObservationIgnored var pausedKeepAlive: Task<Void, Never>?
    /// Looks for a better quality while paused — see `watchPausedLine`.
    @ObservationIgnored var pausedClimb: Task<Void, Never>?
    /// The server session of a stream lined up behind the one playing.
    @ObservationIgnored var linedUpSession: String?
    /// Changes asked for that have not had their turn yet.
    @ObservationIgnored var changesWaiting = 0
    /// Of those, Auto's steps down: a stream being brought in ahead of one
    /// makes way for it — see `autoMoveShouldYield`.
    @ObservationIgnored var dropsWaiting = 0
    /// The picture has been held too long for the stream being lined up:
    /// see `heldHandOverPatience`.
    @ObservationIgnored var handOverGivenUp = false
    /// The stream failed while paused and is waiting for play to reopen it.
    @ObservationIgnored var failedWhilePaused = false
    /// The outgoing stream has been stopped for a reopen and nothing is
    /// loaded yet: `isPaused` is true because of that, not because anyone
    /// paused. See `play(item:options:meta:)`.
    var outgoingQuiesced = false
    /// Whether the reopen now on its way was asked to come back paused.
    var reopensPaused = false
    /// When the title already playing was last reopened — for a quality, a
    /// track, a recovery — or nil for a fresh start. See `handleStreamFailure`.
    var sameTitleReopenedAt: Date?
    /// The viewing the server has been sent a start report for, which every
    /// stopped report has to close: one start and one stop a viewing, and a
    /// reopen of the same title — quality, track, recovery — reports
    /// progress instead. See `ViewingLedger` and `reportStreamOpened`.
    var viewing = ViewingLedger()
    /// A quality chosen on the way in — the title page's Play at a Set
    /// Quality — held for this sitting: the player shows that rung rather
    /// than Auto, and Auto doesn't climb away from it. The saved preference
    /// is left as it was, so the next title opens the way it always would.
    /// See `qualitySelection` and `autoChoosesOpening`.
    var qualityPinned = false
    /// SharePlay or AirPlay, while either is on and for a moment after: Auto
    /// then holds the rung it opened at. See `PlayerModel+Sharing`.
    var sharedAs: Sharing?
    /// The picture is on an AirPlay television, as AVPlayer says it: not the
    /// sound's route, which `pictureIsOnAirPlay` goes by.
    var pictureIsExternal = false
    /// The rung playing was picked by hand while sharing, over Auto: it is
    /// the cap it says it is, until the sharing ends.
    @ObservationIgnored var rungPickedWhileShared = false
    /// Sharing began over this title and its rung is yet to be settled.
    @ObservationIgnored var sharingPickDue = false
    /// The last pick made ahead of sharing, on the reopen that led to it.
    @ObservationIgnored var sharingPickMade: (itemId: String, at: Date)?
    /// How long the stream has been out of data while that pick waits.
    @ObservationIgnored var sharingDryFor: TimeInterval = 0
    /// And the most that was seen arriving meanwhile, in bits per second.
    @ObservationIgnored var sharingDryRate: Double?
    /// Sharing has stopped, and is waited out before Auto goes on.
    @ObservationIgnored var sharingEnd: Task<Void, Never>?
    /// The title whose stream failed near its end and was reopened reading
    /// only a little way ahead. See `recoverFromMissingTail`.
    var tailRetryItemId: String?
    /// Waiting on the network, or opening: the spinner.
    var isBuffering = false
    /// Between asking for a stream and its first frame.
    var isOpening = false
    var position: Double = 0
    var duration: Double = 0
    /// How far ahead the cache reaches, in stream seconds.
    var buffered: Double = 0
    var title = ""
    var subtitle = ""
    var isLive = false
    /// A channel from an M3U playlist rather than Jellyfin: no session on the
    /// other end, so nothing is reported for it.
    var isExternal = false
    var errorMessage: String? { didSet { holdScreenAwake() } }

    var item: BaseItem?
    var artworkURL: URL?
    /// The whole item, fetched while the stream opens, for the Info panel.
    var fullItem: BaseItem?
    var trickplay: TrickplayInfo?
    var segments: [MediaSegment] = [] { didSet { refreshCues() } }

    /// The episodes the series has left after this one, in order, across
    /// seasons — as many as the Up Next list shows (`PlayerModel.upNextLimit`).
    /// Empty until `refreshUpNext` has looked, and for anything but an episode.
    var upcoming: [BaseItem] = [] { didSet { refreshCues() } }
    /// The one that plays next by itself.
    var upNext: BaseItem? { upcoming.first }
    /// How many titles the Up Next list shows at most.
    static let upNextLimit = 5
    var isStartingNext = false
    var autoplayCancelled = false { didSet { refreshCues() } }
    /// The intro or credits sequence the playhead is in, if any.
    var activeSegment: MediaSegment?
    /// Whether the Up Next card should be on screen.
    var shouldShowUpNext = false

    var sleepDeadline: Date?
    /// The quality rung the stream was asked for; nil for the original file.
    var currentBitrate: Int?
    var isTranscoding = false

    /// The picture's display size, once there is one.
    var videoSize: CGSize = .zero
    var frameRate: Double?
    /// `videotoolbox`, or `no` when the engine is decoding in software.
    var decoder: String?
    var droppedFrames = 0

    /// What the engine found in the stream, as last reported.
    var tracks: [EngineTrack] = []

    var speed: Double = 1 { didSet { engine?.rate = speed } }

    // Watching together — see PlayerModel+Group.swift.
    /// The group that owns the transport, while one does.
    @ObservationIgnored weak var group: (any GroupTransport)?
    /// What the group last asked for.
    @ObservationIgnored var groupOrder: GroupOrder?
    /// The order has to be carried out (again) at the stream's next first
    /// frame: it arrived, or the stream was reopened, with nothing open.
    @ObservationIgnored var groupOrderAwaitsFrame = false
    /// A jump the group ordered hasn't put a frame up yet.
    @ObservationIgnored var groupSeekLanding = false
    @ObservationIgnored var groupPlayTask: Task<Void, Never>?
    @ObservationIgnored var groupDriftTask: Task<Void, Never>?
    var volume: Double = 1 {
        didSet {
            engine?.volume = volume
            Preferences.shared.volume = volume
        }
    }

    static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    static func speedName(_ rate: Double) -> String {
        rate == 1 ? "Normal" : "\(rate.formatted())×"
    }

    /// Whether what the surface shows belongs to something else. An engine
    /// leaves its last frame on the layer when a file stops, so a new title
    /// would open over the last one's final frame without this. Cleared by
    /// the new title's first frame; the screen covers the picture while it
    /// is set.
    var pictureIsStale = true

    /// A download playing from this device. Never on the Apple TV, which has
    /// no downloads; the chrome reads it all the same.
    var isLocal = false
    /// Where the download now open was asked to start: its place, should it
    /// not open at all and no position ever come from it.
    var localStart: Double = 0
    /// The asset turned out to have no video track once it was ready — an
    /// IPTV channel carrying a codec no Apple platform decodes.
    var noVideoTrack = false
    /// What the stream turned out to contain, once it has been looked at — see
    /// `StreamDiagnosis`.
    var noVideoDetail: String?
    /// The size of the picture being shown; the Mac's player window takes its
    /// shape from it.
    var pictureSize: CGSize = .zero
    var isMuted = false { didSet { engine?.isMuted = isMuted } }

    /// The AVPlayer engine, which exists from init so its `player` is there
    /// for the AirPlay picker and the SharePlay coordinator before anything
    /// plays. Reached as `(engine as? AVEngine)?.player` while it is the one
    /// playing, and as `appleEngine.player` by the AirPlay picker, which
    /// needs an `AVPlayer` whichever engine is on. On the Apple TV it is
    /// never the one playing.
    let appleEngine = AVEngine()
    /// Counts the times `appleEngine.player` became another player — a
    /// hand-over passes the picture from one of the engine's two to the
    /// other — for the Mac's AirPlay picker, which holds the player.
    var applePlayerChanges = 0
    /// How long the last hand-over's stream took to line up, which is what
    /// the next one's is opened ahead of the picture by: see `handoverLead`.
    @ObservationIgnored var lastHandoverLineUp: TimeInterval?

    #if canImport(Libmpv)
    /// The surface mpv draws into, hosted by `VideoSurface` while the mpv
    /// engine is the one playing. One for the life of the app; the handle
    /// drawing into it is made per stream.
    let mpvLayer = MPVMetalLayer()
    #if os(iOS)
    /// The surface mpv draws into for Picture in Picture's sake, and which
    /// of the two it is drawing into — what `VideoSurface` hosts. See
    /// `applyMPVOutput`.
    let mpvSampleLayer = MPVSampleBufferLayer()
    var mpvOutput: MPVOutput = .metal
    #endif
    #endif
    #if os(iOS)
    /// Picture in Picture is starting or up: the picture is the floating
    /// window's, so going to the background mustn't let go of the video track.
    var pictureInPictureHoldsPicture = false {
        didSet {
            // The floating window shows the sample layer as it is framed, so
            // Fill goes off for as long as the window is up: see `applyFraming`.
            if oldValue != pictureInPictureHoldsPicture, engine?.kind == .mpv { applyFraming() }
        }
    }
    #endif

    // MARK: - Internals

    var engine: (any PlaybackEngine)?
    #if canImport(Libmpv)
    /// The mpv handle, while a stream is on it. Made by `makeEngine(.mpv)`,
    /// destroyed by `finish` so nothing of mpv runs while the app browses.
    var mpvEngine: MPVEngine?
    #endif
    /// One task per engine, for the engine's life: an `AsyncStream` ends when
    /// the task reading it is cancelled, so the AVPlayer engine's — which
    /// lives for the app — is never cancelled, and the mpv engine's ends when
    /// its handle is destroyed.
    private var engineEventsTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// An engine the viewer asked for on this title — the Picture tab's
    /// "switch for this title", Picture in Picture's hand-over — carried
    /// through its reopens and dropped when the title changes.
    var engineOverride: PlaybackEngineKind?
    /// The stream was on mpv until Picture in Picture or AirPlay asked for
    /// AVPlayer; when that ends it goes back.
    var returnsToMPV = false
    /// Software decode was already answered on this stream.
    var softwareDecodeHandled = false

    var source: PlaybackSource?
    var options = StreamOptions()
    /// Whichever tracks the stream opening was asked for, applied once the
    /// engine lists what is in it.
    var wantedTracks: (audio: Int?, subtitle: Int?) = (nil, nil)
    var tracksApplied = false
    var upNextSettled = false
    var upNextChecked = false
    var autoplayInFlight = false
    var sleepTask: Task<Void, Never>?
    var lastReportAt = Date.distantPast
    /// Bumped by everything that starts or ends a stream, so work begun for one
    /// stream never lands on the next. Read before an await, compared after.
    var generation = 0
    /// Between a stream being asked for and its going to the engine: whatever
    /// the engine says then is about the file before, and would be taken for
    /// the new one's first frame, tracks and position.
    var awaitingLoad = false
    /// The just-chosen tracks, waiting for the stream opened for them.
    var pendingTrackChoice: (audio: Int?, subtitle: Int?)?
    /// Set when a subtitle forced this stream to be one the server builds, so
    /// turning it off can hand the direct play back.
    var transcodingForSubtitle = false

    /// Registered for the life of the player, unlike the per-stream work.
    var routeObservers: [NSObjectProtocol] = []
    /// The address the current stream is really being read from — what a
    /// reopen for an audio offset and `StreamDiagnosis` are pointed at.
    var currentStreamURL: URL?
    /// The start still waiting on the server for its stream, so a reopen
    /// for an audio offset doesn't put the old stream back under a new title.
    var resolvingGeneration: Int?
    /// The connection isn't keeping up with this stream.
    var streamIsStarved = false
    var recentWaits: [Date] = []
    @ObservationIgnored var starveWatch: Task<Void, Never>?
    /// Whether subtitles are lifted clear of a transport bar.
    var subtitlesRaised = false
    /// A text subtitle of the server's title that the app is drawing over
    /// Apple's player itself. See `PlayerModel+DrawnSubtitles`.
    var drawnSubtitle: DrawnSubtitle?
    /// Subtitles whose file the server wouldn't hand over, as "item|index":
    /// those go back to being part of the stream.
    var undrawableSubtitles: Set<String> = []
    @ObservationIgnored var drawnSubtitleFetch: Task<Void, Never>?
    /// The picture is on an AirPlay screen, where the app can draw nothing.
    var pictureIsOnAirPlay = false
    #if !os(tvOS)
    /// A download's subtitle file being drawn by the app itself, over an
    /// engine that can't take a file in. See `SubtitleFileOverlay`.
    var sidecarOverlay: SidecarOverlay?
    /// Something picked on a download that only a stream can give, waiting
    /// on the answer to "switch to streaming?". See `StreamSwitch`.
    var streamSwitchRequest: StreamSwitch?
    #endif

    var client: JellyfinClient { .shared }
    var prefs: Preferences { .shared }

    let adaptive = AdaptiveQuality()
    /// What the line carries, from what the stream itself shows. See
    /// `ThroughputEstimator`.
    let throughput = ThroughputEstimator()
    /// A speed check is timing the line mid-stream — see `maybeCheckSpeed`.
    @ObservationIgnored var speedCheckRunning = false
    /// When a wanted check started waiting for the engine to stop fetching.
    @ObservationIgnored var speedCheckWaitingSince: Date?
    /// When the engine was last asked what the line carried.
    @ObservationIgnored var lastLinkReadingAt = Date.distantPast
    /// A stall has been counted for adaptive quality and the engine hasn't
    /// said it is over yet — see `noteBuffering`.
    @ObservationIgnored var stallCounted = false
    /// Times a stall that goes on. See `noteBuffering`.
    @ObservationIgnored var stallWatch: Task<Void, Never>?
    /// When `lookAtWait` last looked; nil when its next look only marks
    /// where the count of bytes stands.
    @ObservationIgnored var lastWaitLookAt: Date?
    /// The watch for what the engine doesn't report. See `watchProgress`.
    @ObservationIgnored var progressWatch: Task<Void, Never>?
    /// The stream now being opened is one Auto stepped down to.
    @ObservationIgnored var openingAfterAutoDrop = false
    /// The speed check is timing the connection before this stream opens;
    /// the quality pill turns a wheel meanwhile.
    var isCheckingSpeed = false
    /// What the last stream learnt about the connection, for the episode
    /// after it — see `SpeedMemory`. Outlives stopping, so the next episode
    /// started by hand still finds it.
    @ObservationIgnored var speedMemory: SpeedMemory?
    /// What Now Playing was last told, so its clock is only re-anchored when
    /// it would otherwise be wrong.
    var nowPlayingAnchor: (position: Double, rate: Double, at: Date, duration: Double)?
    /// A change of bitrate the connection caused: on screen a few seconds,
    /// then gone.
    struct BitrateNotice: Equatable, Identifiable, Sendable {
        let id = UUID()
        var isUp: Bool
        var headline: String
        var detail: String
    }
    var bitrateNotice: BitrateNotice?
    @ObservationIgnored var bitrateNoticeDismissal: Task<Void, Never>?
    struct WaitingNotice: Sendable {
        var notice: BitrateNotice
        /// The position it goes up at; nil for one that waits for `arrival`.
        var showAt: Double?
        /// What says the stream it announces is on screen.
        var arrival: BitrateNoticeHold
        var linedUp = false
    }
    /// What the notice on screen is waiting for before it goes.
    enum BitrateNoticeHold: Equatable, Sendable {
        /// Nothing: its own few seconds.
        case timed
        /// The stream it announces being swapped in under the picture.
        case handOver
        /// The stream it announces putting up its first frame.
        case firstFrame
    }
    @ObservationIgnored var bitrateNoticeHold: BitrateNoticeHold = .timed
    @ObservationIgnored var bitrateNoticeShownAt: Date?
    /// The notice of a move being handed over, not yet up: the old stream
    /// plays on for some seconds first, and a notice put up as the move was
    /// decided was gone again long before anything changed. It goes up when
    /// the playhead reaches `showAt`.
    @ObservationIgnored var bitrateNoticeWaiting: WaitingNotice?
    /// The quality on screen while a hand-over lines the next one up behind
    /// it. `currentBitrate` is the move's from the moment it is decided, and
    /// the pill and the Quality card said so for up to half a minute before
    /// the picture changed — and went back without a word when a climb
    /// couldn't be lined up, so the next try announced a quality the player
    /// had seemed to be at already (reported on aeroplane Wi-Fi, 2026-12-09).
    struct HandingOver: Equatable, Sendable { var bitrate: Int? }
    var handingOverFrom: HandingOver?
    /// What is on screen, as against what has been asked for.
    var playingBitrate: Int? { handingOverFrom.map(\.bitrate) ?? currentBitrate }
    /// The least a held notice stays up, for a stream that appears at once.
    @ObservationIgnored var bitrateNoticeMinimum: Double = 3

    #if !os(tvOS)
    /// The download playing now, as the server hears about it.
    @ObservationIgnored var localSession: OfflineProgress.Session?
    #endif
    var localRecordId: String?
    var episodeQueue: [BaseItem]?
    /// Titles queued by hand, played ahead of what the series would offer.
    var queue: [BaseItem] = [] {
        didSet {
            refreshCues()
            NowPlaying.shared.refreshCommandAvailability()
        }
    }
    func setQueue(_ q: [BaseItem]) { queue = q }
    var upNextLocalId: String? { didSet { refreshCues() } }
    func setUpNextLocalId(_ id: String?) { upNextLocalId = id }

    /// The next title's stream, asked for before this one ends.
    var prefetched: PrefetchedNext?
    var prefetchAttempted = false
    struct PrefetchedNext {
        var itemId: String
        var source: PlaybackSource
        var prepared: (any PreparedStream)?
        var maxBitrate: Int?
        var forceTranscode: Bool
        var audioStreamIndex: Int?
        var subtitleStreamIndex: Int?
        var startTicks: Int64
        /// The engine the stream was asked for with.
        var engine: PlaybackEngineKind
    }
    /// The series being shuffled over downloaded episodes.
    var shuffleSeries: DownloadShuffleState?
    struct DownloadShuffleState {
        var seriesId: String?
        var seriesName: String?
        /// What plays after this one, already shuffled: dealt once, so the
        /// Up Next card and list can say what is really coming instead of
        /// the next episode in order. Refilled, reshuffled, when it runs out.
        var order: [String]
        /// The downloads this shuffle draws from: a season's, when it was
        /// started from a season. Nil is every download of the series.
        var pool: Set<String>? = nil
    }

    /// Set while an interruption is in force, so a route change in the same
    /// breath doesn't recover twice.
    var audioWasInterrupted = false
    /// Whether the item now in the player is a composition carrying an offset.
    var audioDelayIsApplied = false
    func setAudioDelayApplied(_ applied: Bool) { audioDelayIsApplied = applied }
    /// AirPlay is in use or being chosen, so the saved offset is left out:
    /// see `refreshAirPlayHold`.
    var airPlayHoldsDelay = false
    /// The player's AirPlay picker is on screen.
    @ObservationIgnored var airPlayPickerOpen = false

    /// A channel that came from a custom M3U playlist rather than Jellyfin.
    struct ExternalChannel {
        var title: String
        var subtitle: String
        var artworkURL: URL?
        var streamURL: URL
        var item: BaseItem?
        /// Where the resolver last found this channel's stream, so a reopen
        /// doesn't walk the redirect chain again.
        var resolvedURL: URL?
    }
    var externalChannel: ExternalChannel?
    var externalResolve: Task<Void, Never>?

    // Live stall recovery.
    var liveWatchdog: Task<Void, Never>?
    var lastAdvance: (at: Date, position: Double)?
    var liveReconnects = 0
    var lastReopenAt = Date.distantPast
    var isReopeningLive = false
    var jumpedToEdgeAt = Date.distantPast
    var jumpedForThisStall = false

    // Quiet reopen after the session behind a stream failed.
    var streamRecoveries = 0
    var lastRecoveryAt: Date?

    /// Reading what a channel with no picture actually contains.
    var diagnosis: Task<Void, Never>?

    /// The variant bitrate last seen, for the notice when it steps.
    var lastVariantBitrate: Double?
    var isResyncing = false
    func setBitrateNotice(_ notice: BitrateNotice?) { bitrateNotice = notice }

    // Non-tvOS track menus are built on these.
    var audioTracks: [PlayerTrack] = []
    var subtitleTracks: [PlayerTrack] = []
    var selectedAudioTrack: Int?
    var selectedSubtitleTrack: Int?
    var chapters: [Chapter] = []
    func setAudioTracks(_ a: [PlayerTrack]) { audioTracks = a }
    func setSubtitleTracks(_ s: [PlayerTrack]) { subtitleTracks = s }
    func setSelectedAudioTrack(_ i: Int?) { selectedAudioTrack = i }
    func setSelectedSubtitleTrack(_ i: Int?) { selectedSubtitleTrack = i }
    func setChapters(_ c: [Chapter]) { chapters = c }

    /// Which of the sync clips is playing, by the rate it sets the delay for.
    var syncTest: DelayRate?
    var isSyncTest: Bool { syncTest != nil }
    /// The opening or the seek being watched for a stalled audio output —
    /// see `watchOpening` and `watchSeek`.
    var seekWatch: Task<Void, Never>?
    /// Where the stream now opening was asked to start, for the check at
    /// its first frame — see `holdStartingPoint`.
    @ObservationIgnored var expectedStart: Double?
    /// The last subtitle, sound track or quality change asked for; the next
    /// waits for it — see `PlayerModel+ChangeQueue`.
    @ObservationIgnored var changeChain: Task<Void, Never>?
    /// The latest subtitle pick still waiting its turn (`.some(nil)` is
    /// Off), and the latest sound track: what the menus tick meanwhile, so
    /// the tick follows the finger while the work follows in order.
    var queuedSubtitle: TrackOption.ID??
    var queuedAudio: TrackOption.ID?
    #if os(tvOS)
    /// Whether the display has been asked to match this stream's frame rate.
    var displayRequested = false
    var lastAwakeAssert: CFTimeInterval = 0
    #endif
    #if os(macOS)
    /// The activity holding the display awake while mpv plays.
    var displayAwake: (any NSObjectProtocol)?
    #endif

    /// Whether the audio session has been given this app's category. Set
    /// after the first frame, or by the first playback — see
    /// `reactivateAudioSession`. Setting it is a round trip to the audio
    /// server, and it used to happen in this init, inside the app's own.
    @ObservationIgnored var audioSessionConfigured = false

    private init() {
        Launch.mark("player init")
        volume = prefs.volume
        #if !os(tvOS)
        // The Apple TV's engine is made per stream; the others have AVPlayer
        // standing by for the AirPlay picker and SharePlay.
        engine = appleEngine
        wireEngineEvents(for: appleEngine)
        configure(appleEngine)
        #endif
        // A SharePlay session coordinates the player it was given; and the
        // Mac's AirPlay picker has to be shown the player that is playing.
        appleEngine.keepsPlayer = { SharePlayCoordinator.shared.isActive }
        appleEngine.onPlayerChanged = { [weak self] in self?.applePlayerChanges += 1 }
        appleEngine.onExternalPlayback = { [weak self] external in
            guard let self, self.pictureIsExternal != external else { return }
            self.pictureIsExternal = external
            self.sharingChanged()
        }
        observeForeground()
        observePower()
        observeNetwork()
        NowPlaying.shared.attach(to: self)
        Launch.afterFirstFrame { [self] in
            if !audioSessionConfigured { configureAudioSession(activate: false) }
        }
        observeAudioRoute()
        observeLifecycle()
        Launch.mark("player init done")
    }

    /// The engine of `kind`, made if it isn't there, with the event stream
    /// pointed at `handle`. The AVPlayer engine exists from init; the mpv
    /// handle is made here and kept for the session, so a title reopened for
    /// a track or a quality plays on until the new file is in. Asking for the
    /// other kind shuts the mpv handle down. Nil when the kind cannot be made
    /// on this build.
    @discardableResult
    func makeEngine(_ kind: PlaybackEngineKind) -> (any PlaybackEngine)? {
        switch kind {
        case .apple:
            #if os(tvOS)
            Self.log.error("AVPlayer is not an engine on the Apple TV")
            return nil
            #else
            // Asked first: tearing mpv down leaves AVPlayer in `engine`, and
            // it was then never told the speed, the volume or the framing.
            let changes = engine !== appleEngine
            tearDownMPV()
            if changes {
                engine = appleEngine
                configure(appleEngine)
            }
            return appleEngine
            #endif
        case .mpv:
            #if canImport(Libmpv)
            if let mpvEngine { return mpvEngine }
            #if os(iOS)
            let sampleLayer: Any? = mpvSampleLayer
            #else
            let sampleLayer: Any? = nil
            #endif
            guard let made = MPVEngine(layer: mpvLayer, sampleLayer: sampleLayer, tuning: mpvTuning) else {
                Self.log.error("mpv could not be created")
                return nil
            }
            appleEngine.stop()
            mpvEngine = made
            engine = made
            #if os(iOS)
            made.onRequirementsChanged = { [weak self] in self?.applyMPVOutput() }
            #endif
            wireEngineEvents(for: made)
            configure(made)
            Self.log.info("mpv engine made (\(self.mpvTuning.demuxerMaxBytes, privacy: .public) cache)")
            return made
            #else
            Self.log.error("mpv is not in this build")
            return nil
            #endif
        }
    }

    /// What every engine is told as it becomes the one playing.
    private func configure(_ engine: any PlaybackEngine) {
        engine.volume = volume
        engine.isMuted = isMuted
        engine.rate = speed
        refreshSubtitleStyling()
        applyFraming()
        refreshPowerProfile()
        // mpv's new stream is slower to line up — see `handOverRunway`.
        adaptive.handOverRunway = engine.kind == .mpv
            ? AdaptiveQuality.handOverRunwayMPV : AdaptiveQuality.handOverRunwayAV
        NowPlaying.shared.attach(to: self)
    }

    /// Destroy the mpv handle, if there is one. On an iPhone, iPad or Mac the
    /// AVPlayer engine is the one left in `engine`, so the AirPlay picker and
    /// SharePlay have their player; on the Apple TV nothing is.
    func tearDownMPV() {
        #if canImport(Libmpv)
        guard let mpvEngine else { return }
        #if os(iOS)
        mpvEngine.hintContentFrameRate(nil)
        mpvOutput = .metal
        #endif
        mpvEngine.shutdown()
        engineEventsTasks[ObjectIdentifier(mpvEngine)] = nil
        self.mpvEngine = nil
        Self.log.info("mpv engine destroyed")
        #if os(tvOS)
        engine = nil
        #else
        engine = appleEngine
        #endif
        #endif
    }

    private func wireEngineEvents(for engine: any PlaybackEngine) {
        let id = ObjectIdentifier(engine)
        engineEventsTasks[id]?.cancel()
        let events = engine.events
        engineEventsTasks[id] = Task { [weak self, weak engine] in
            for await event in events {
                guard let self, let engine else { return }
                self.handle(event, from: engine)
            }
        }
    }

    // MARK: - Engine events

    private func handle(_ event: EngineEvent, from source: any PlaybackEngine) {
        // Only the engine playing is listened to: the AVPlayer engine is
        // still wired while mpv has the stream, and says nothing of interest.
        guard source === engine, isActive, !awaitingLoad else { return }
        switch event {
        case .position(let seconds):
            keepScreenAwake()
            position = seconds
            // The first frame is the usual way the cover comes off; a stream
            // whose engine says nothing of one comes out from under it on
            // its first tick of playing.
            if pictureIsStale, !isOpening, !isBuffering, seconds > 0 {
                Self.log.info("cover off on the first tick of playing")
                pictureIsStale = false
            }
            refreshCues()
            maybeReport()
            checkSleepDeadline()
            NowPlaying.shared.updateElapsed(seconds, rate: isPaused ? 0 : speed)
            onPositionTick(seconds)

        case .duration(let seconds):
            let d = seconds.isFinite ? max(0, seconds) : 0
            if d != duration { duration = d }
            refreshCues()

        case .paused(let paused):
            guard paused != isPaused else { return }
            isPaused = paused
            NowPlaying.shared.update(from: self)
            Task { await reportNow() }

        case .buffering(let waiting):
            isBuffering = waiting || isOpening
            noteBuffering(waiting)
            if !isOpening { group?.streamStalled(waiting) }

        case .seeking:
            break

        case .cachedUntil(let seconds):
            if seconds.isFinite { buffered = seconds }

        case .tracks(let list):
            tracks = list
            onTracks(list)

        case .chapters(let list):
            onChapters(list)

        case .videoSize(let size):
            videoSize = size
            if pictureSize != size { pictureSize = size }
            noVideoTrack = false

        case .frameRate(let rate):
            frameRate = rate > 0 ? rate : nil
            onFrameRate(rate)

        case .decoder(let name):
            if name != decoder {
                Self.log.info("decoder: \(name, privacy: .public) (\(self.engine?.kind.title ?? "no engine", privacy: .public))")
            }
            decoder = name
            onDecoder(name)

        case .droppedFrames(let count):
            droppedFrames = count

        case .variantChanged(let bitsPerSecond):
            onVariantChanged(bitsPerSecond)

        case .rate(let rate):
            if abs(rate - speed) > 0.001 { speed = rate }

        case .audioDelayApplied(let delay, let refused):
            onAudioDelayApplied(delay, refused: refused)

        case .fileLoaded:
            break

        case .firstFrame:
            onFirstFrame()
            groupStreamSettled()

        case .noPicture:
            onNoPicture()

        case .ended(let reason):
            if case .finished = reason { handleReachedEnd() }

        case .failed(let failure):
            handleStreamFailure(failure)
        }
    }

    private func onFirstFrame() {
        Self.log.notice("first frame on \(self.engine?.kind.title ?? "-", privacy: .public) (was opening: \(self.isOpening, privacy: .public), cover: \(self.pictureIsStale, privacy: .public))")
        if isOpening {
            isOpening = false
            adaptive.noteOpened()
            NowPlaying.shared.update(from: self)
        }
        isBuffering = false
        pictureIsStale = false
        if !awaitingLoad { moveStreamAppeared(by: .firstFrame) }
        seekWatch?.cancel(); seekWatch = nil
        holdScreenAwake(reassert: true)
        holdStartingPoint()
    }

    /// A stream opened part-way through — the same title in another quality
    /// or with other tracks, or a download handed over to the server — has
    /// to be where it was asked to be. Reported on a phone and an iPad: going
    /// from a download to the server's stream started the title again from
    /// the beginning (2026-11-29). Looked at once, a moment after the first
    /// frame, so a seek the viewer makes afterwards is theirs.
    private func holdStartingPoint() {
        guard let want = expectedStart else { return }
        expectedStart = nil
        let opened = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, self.generation == opened, let engine = self.engine,
                  let clock = engine.clock, clock.isFinite else { return }
            guard clock < want - 8 else { return }
            Self.log.notice("opened at \(Int(clock))s, asked for \(Int(want))s: moving there")
            engine.seek(to: want)
        }
    }

    // MARK: - Starting and stopping state

    /// Everything that belongs to one stream, cleared before the next opens.
    func resetStreamState() {
        errorMessage = nil
        position = 0
        duration = 0
        buffered = 0
        isPaused = false
        tracks = []
        segments = []
        trickplay = nil
        upcoming = []
        upNextSettled = false
        upNextChecked = false
        tracksApplied = false
        activeSegment = nil
        shouldShowUpNext = false
        videoSize = .zero
        frameRate = nil
        decoder = nil
        droppedFrames = 0
        endStall()
        streamIsStarved = false
        recentWaits = []
        softwareDecodeHandled = false
        syncTest = nil
        seekWatch?.cancel(); seekWatch = nil
        #if os(tvOS)
        displayRequested = false
        #endif
        noVideoTrack = false
        noVideoDetail = nil
        audioTracks = []
        subtitleTracks = []
        selectedAudioTrack = nil
        selectedSubtitleTrack = nil
        chapters = []
        clearBitrateNotice()
    }

    /// Give back what a source holds on the server: its encode, and the tuner
    /// behind a live channel.
    func release(_ src: PlaybackSource) async {
        if src.isTranscode { await client.stopTranscode(playSessionId: src.playSessionId) }
        if let id = src.mediaSource.LiveStreamId, !id.isEmpty {
            await client.closeLiveStream(id: id)
        }
    }

    // MARK: - Transport

    func togglePlayPause() { isPaused ? resume() : pause() }

    /// Pause, play and jump are the viewer's. While people are watching
    /// together they are asked of the group, which answers everyone at once
    /// (`follow`); otherwise they are done.
    func pause() {
        if let group { group.viewerPaused() } else { pauseNow() }
    }

    func resume() {
        if let group { group.viewerResumed() } else { resumeNow() }
    }

    /// Pause this stream, whoever asked.
    func pauseNow() {
        engine?.pause()
        isPaused = true
        postNowPlayingRate()
        Task { await reportNow() }
    }

    func resumeNow() {
        reactivateAudioSession()
        // Paused long enough that the encode, or the connection, may be gone:
        // reopen where it stopped instead of asking the engine to carry on.
        if isPaused, reopenAfterLongPause() { return }
        engine?.play()
        isPaused = false
        postNowPlayingRate()
        Task { await reportNow() }
    }

    func seek(to seconds: Double) {
        guard isActive else { return }
        let target = duration > 0 ? min(max(0, seconds), duration - 0.5) : max(0, seconds)
        if let group {
            group.viewerSeeked(to: target)
            return
        }
        adaptive.noteSeek()
        position = target
        engine?.seek(to: target)
        refreshCues()
        watchSeek(to: target)
    }

    func seek(by delta: Double) { seek(to: position + delta) }

    func stepSpeed(_ direction: Int) {
        let current = Self.speeds.firstIndex { abs($0 - speed) < 0.001 } ?? Self.speeds.firstIndex(of: 1)!
        let next = min(max(current + direction, 0), Self.speeds.count - 1)
        speed = Self.speeds[next]
    }

    /// `tellServer` false is for a stream whose account has already gone: its
    /// closing reports would be sent with the new account's token.
    @discardableResult
    func stop(reason: String = "stop", tellServer: Bool = true) -> Task<Void, Never> {
        // Closing the player is leaving Watch Together.
        SharePlayCoordinator.shared.playerClosed()
        SyncPlayCoordinator.shared.playerClosed()
        return Task { await finish(userRequested: true, reason: reason, tellServer: tellServer) }
    }

    /// `generation`, for a caller outside that has to act on the stream it saw
    /// and not on whatever has replaced it since.
    var streamGeneration: Int { generation }

    func stop(reason: String, ifStill generation: Int) {
        guard self.generation == generation else { return }
        stop(reason: reason)
    }

    /// Take the player down, then settle with the server. The player comes
    /// down first, synchronously, before anything is awaited, so a start
    /// racing it has a clean board.
    func finish(userRequested: Bool, reason: String = "ended", tellServer: Bool = true) async {
        guard isActive else { return }
        Self.log.info(
            "finish: \(reason, privacy: .public) live=\(self.isLive) external=\(self.isExternal) position=\(self.position, format: .fixed(precision: 1)) error=\(self.errorMessage ?? "none", privacy: .public)")
        generation &+= 1

        let finalPosition = position
        // The viewing ends here whether or not the server is told; a stream
        // that never got as far as its start report owes no stopped one.
        let viewingWasOpen = viewing.close()
        let closingReport = isExternal || isLocal || !tellServer || !viewingWasOpen
            ? nil : report(paused: true, position: finalPosition)
        let closingLocalId = localRecordId
        #if !os(tvOS)
        let closingLocalSession = localSession
        localSession = nil
        #endif
        dropPrefetched()
        let closingSource = tellServer ? source : nil

        engine?.stop()
        pictureIsStale = true
        #if os(tvOS)
        engine?.setDisplayRefreshRate(nil)
        DisplayMatch.reset()
        #endif
        // Nothing of mpv runs while the app browses.
        tearDownMPV()
        engineOverride = nil
        returnsToMPV = false
        cancelSleepTimer()
        resetLiveRecovery()
        NowPlaying.shared.clear()
        resetStreamState()
        adaptive.reset()
        #if !os(tvOS)
        PlaybackHandoff.shared.end()
        #endif
        episodeQueue = nil
        localRecordId = nil
        externalChannel = nil
        externalResolve?.cancel(); externalResolve = nil
        if userRequested { shuffleSeries = nil }
        isActive = false
        isBuffering = false
        isOpening = false
        item = nil
        fullItem = nil
        source = nil
        isExternal = false
        isLive = false
        isTranscoding = false
        pendingTrackChoice = nil
        transcodingForSubtitle = false
        endDrawnSubtitle()
        undrawableSubtitles = []
        position = 0
        duration = 0

        #if !os(tvOS)
        // Not when the account has already been replaced (`tellServer` is
        // false for that alone): noted now, where this account left a
        // download would be filed as the next one's. Its last beat stands.
        if let closingLocalId, tellServer {
            DownloadManager.shared.noteProgress(itemId: closingLocalId, positionSeconds: finalPosition)
            if let closingLocalSession {
                Task { await OfflineProgress.end(closingLocalSession) }
            } else {
                Task { await OfflineProgress.sync() }
            }
        }
        #else
        _ = closingLocalId
        #endif

        let liveStreamId = closingSource?.mediaSource.LiveStreamId
        async let reported: Void = {
            guard let closingReport else { return }
            await client.reportPlaybackStopped(closingReport)
        }()
        async let encodeStopped: Void = {
            guard let closingSource, closingSource.isTranscode else { return }
            await client.stopTranscode(playSessionId: closingSource.playSessionId)
        }()
        async let liveClosed: Void = {
            guard let liveStreamId, !liveStreamId.isEmpty else { return }
            await client.closeLiveStream(id: liveStreamId)
        }()
        _ = await (reported, encodeStopped, liveClosed)
        if closingReport != nil {
            Task { await LibraryIndex.shared.sync(minimumGap: 5) }
            #if os(tvOS)
            Task { await TopShelf.refresh() }
            #endif
        }
    }

    func retry() async {
        resetLiveRecovery()
        errorMessage = nil
        // Try again plays. Left paused, the reopen below would read as the
        // same sitting paused (`staysPaused`) and come back paused.
        isPaused = false
        noVideoTrack = false
        noVideoDetail = nil
        if let channel = externalChannel {
            playExternal(title: channel.title, subtitle: channel.subtitle,
                         artworkURL: channel.artworkURL, streamURL: channel.streamURL, channel: channel.item)
            return
        }
        if let item {
            var opts = options
            opts.startSeconds = position > 1 ? position : nil
            await play(item: item, options: opts, meta: Self.tryAgainMeta)
        }
    }

    /// How Try again starts the title: the quality it had, watched as it
    /// opens. Unwatched, a line too slow for that quality failed the same
    /// way at every press.
    nonisolated static let tryAgainMeta = StartMeta(inherited: true, triedAgain: true)

    var canRetry: Bool { externalChannel != nil || item != nil }

    // MARK: - Helpers

    static func displayTitle(_ item: BaseItem) -> String {
        if item.isEpisode, let series = item.SeriesName {
            let label = item.episodeLabel.map { " · \($0)" } ?? ""
            return "\(series)\(label) · \(item.title)"
        }
        return item.title
    }

    /// `23.976 fps`, `25 fps`, `59.94 fps`.
    static func frameRateName(_ rate: Double, unit: String = "fps") -> String {
        "\(rate.formatted(.number.precision(.fractionLength(0...3)))) \(unit)"
    }

    var secondsRemaining: Double {
        duration > 0 ? max(0, duration - position) : .infinity
    }

    func refreshCues() {
        let segment = currentSegment()
        if segment != activeSegment { activeSegment = segment }
        let due = upNextIsDue()
        if due != shouldShowUpNext { shouldShowUpNext = due }
    }

    /// How close to the end of a file counts as *at* the end.
    static let segmentTailSlack: Double = 1.5

    private func currentSegment() -> MediaSegment? {
        guard duration > 0 else { return nil }
        return segments.first {
            guard position >= $0.start, position < $0.end - 1 else { return false }
            return $0.isOutro || $0.end < duration - Self.segmentTailSlack
        }
    }

    func skipSegment() {
        guard let segment = activeSegment else { return }
        guard segment.end < duration - Self.segmentTailSlack else {
            handleReachedEnd()
            return
        }
        seek(to: segment.end)
    }

    /// The item behind what is on screen, wherever it came from.
    var infoItem: BaseItem? { fullItem ?? item ?? externalChannel?.item }

    /// Whether anything waits behind what is playing: the hand-made queue,
    /// the series' next episode, or the next download. A film on its own and
    /// a show's last episode have nothing to stop before.
    var hasUpNext: Bool { !queue.isEmpty || upNext != nil || upNextLocalId != nil }

    /// What "stop after this" is called: an episode where it is one.
    var stopAfterTitle: String {
        var episode = item?.isEpisode == true
        #if !os(tvOS)
        if isLocal, let id = localRecordId { episode = DownloadManager.shared.record(for: id)?.isEpisode == true }
        #endif
        return episode ? "Stop after this episode" : "Stop after this"
    }
}
