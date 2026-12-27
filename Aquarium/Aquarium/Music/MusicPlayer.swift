//  The music player: a queue of songs and the thing that plays them.
//
//  Separate from `PlayerModel` on purpose. That one is a video player with a
//  decade of television and phone behaviour in it — hand-overs between
//  qualities, live-stream watchdogs, subtitle styling, an Up Next card — and
//  none of it is what a song needs. A song needs a queue, gapless joins
//  between tracks, shuffle and repeat, and a lock screen that shows the album
//  cover. The two share the server, the downloads, and the audio session, and
//  they take turns: starting one stops the other, so there is never a film
//  playing under a song.
//
//  Gapless playback is `AVQueuePlayer`'s to give and it only gives it when the
//  next item is already in the player, buffered, before the current one ends.
//  So the queue here is two deep on the player's side — the track playing and
//  the one after it — and as deep as the user likes on this side. Every
//  change to the queue below re-derives what the second slot should hold.

import AVFoundation
import Combine
import Foundation
import MediaPlayer
import Network
import Observation
import SwiftUI
import os

@MainActor
@Observable
final class MusicPlayer {
    static let shared = MusicPlayer()

    nonisolated static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "music")

    /// One place in the queue. A song can be queued twice, so the identity is
    /// the slot rather than the song.
    struct Entry: Identifiable, Hashable, Sendable {
        let id: UUID
        var item: BaseItem
        /// Dealt by the station playing, and so the station's to re-deal.
        /// Anything queued by hand, or moved by hand, is not.
        var fromStation = false
        init(_ item: BaseItem, fromStation: Bool = false) {
            id = UUID()
            self.item = item
            self.fromStation = fromStation
        }
        // The slot is the identity: a starred or chapter-filled copy of the
        // song is still the same place in the queue.
        static func == (a: Entry, b: Entry) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    enum RepeatMode: String, CaseIterable, Sendable {
        case off, all, one
        var next: RepeatMode {
            switch self {
            case .off: .all
            case .all: .one
            case .one: .off
            }
        }
    }

    // MARK: - Published state

    private(set) var queue: [Entry] = []
    private(set) var currentIndex: Int?
    /// Something is loaded: the mini player shows, the lock screen has a card.
    private(set) var isActive = false
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var errorMessage: String?
    private(set) var isTranscoding = false
    private(set) var isLocal = false
    /// Where the queue came from — an album's name, "Rock Mix", a playlist —
    /// for the top of the Now Playing screen.
    private(set) var queueTitle: String?
    /// Said to the system as it changes, as `repeatMode` is: the lock screen,
    /// CarPlay's shuffle button and a watch's all read the remote command
    /// centre, which otherwise only heard about it at the next track.
    private(set) var isShuffled = false {
        didSet { if isShuffled != oldValue { NowPlaying.shared.refreshCommandAvailability() } }
    }
    private(set) var sleepDeadline: Date?
    /// The audiobook's chapters, when the current item has them.
    private(set) var chapters: [ChapterInfo] = []
    /// The track reached the end of the queue and stopped; Play starts it over.
    private(set) var reachedEndOfQueue = false
    /// The station the queue is being dealt from, when it is one. It re-deals
    /// Up Next after every song finished or skipped. Nil for an album, a
    /// playlist or anything else picked by hand.
    private(set) var station: LiveStation? {
        didSet {
            // Shuffle and repeat mean nothing to a station, which deals for
            // itself; the lock screen's controls follow.
            if station !== oldValue { NowPlaying.shared.refreshCommandAvailability() }
        }
    }

    /// How many songs a station keeps queued ahead.
    static let stationDepth = 25

    /// What is queued is a mix built from this device's downloads because
    /// the server couldn't be reached when it was asked for. The player says
    /// so. It stays until something else is played: coming back online
    /// doesn't swap the mix for the server's — Instant Mix is pressed again
    /// for that.
    private(set) var mixIsOfflineFallback = false

    var repeatMode: RepeatMode {
        didSet {
            Preferences.shared.musicRepeat = repeatMode.rawValue
            prepareNext()
            NowPlaying.shared.refreshCommandAvailability()
        }
    }

    /// Playback rate. Kept at 1 for music and remembered for audiobooks, where
    /// 1.25× is the speed most people actually listen at.
    var speed: Double = 1 {
        didSet {
            player.defaultRate = Float(speed)
            if isPlaying { player.rate = Float(speed) }
            // Every chapter and every file of a book sets the speed again as
            // it starts, almost always to what it already was. That used to
            // be a defaults write, an iCloud write and a Now Playing post each
            // time — and the caller posts Now Playing itself straight after.
            guard speed != oldValue else { return }
            if current?.isAudiobook == true { Preferences.shared.audiobookSpeed = speed }
            updateNowPlaying()
        }
    }

    static let speeds: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2]

    var current: BaseItem? { currentEntry?.item }
    var currentEntry: Entry? {
        guard let i = currentIndex, queue.indices.contains(i) else { return nil }
        return queue[i]
    }
    /// What comes after this, in order.
    var upNext: [Entry] {
        guard let i = currentIndex, i + 1 <= queue.count else { return [] }
        return Array(queue[(i + 1)...])
    }

    /// Whether anything is queued after this, without copying the rest of
    /// the queue out to find out — which is what `upNext.isEmpty` does.
    var hasUpNext: Bool {
        guard let i = currentIndex else { return false }
        return i + 1 < queue.count
    }
    /// `upNext.count`, the same way.
    var upNextCount: Int {
        guard let i = currentIndex else { return 0 }
        return max(0, queue.count - i - 1)
    }
    var artworkURL: URL? { current.flatMap { MusicArt.url($0, width: 600) } }

    var hasNext: Bool {
        guard let i = currentIndex else { return false }
        return repeatMode == .all || i + 1 < queue.count
    }
    var hasPrevious: Bool { (currentIndex ?? 0) > 0 || position > 3 }

    // MARK: - Internals

    let player = AVQueuePlayer()

    /// A queue entry turned into something the player can hold.
    private struct Prepared {
        let entryId: UUID
        /// What it is, kept here rather than looked up: by the time a track
        /// is closed, `currentIndex` may already point at the next one.
        let item: BaseItem
        let avItem: AVPlayerItem
        let source: PlaybackSource?
        let isLocal: Bool
        var isTranscode: Bool { source?.isTranscode ?? false }
    }

    private var currentPrepared: Prepared?
    private var nextPrepared: Prepared?

    /// Whether the copy of this item on the device is loaded here: playing,
    /// or made ready to follow what is. Its files are then in the player's
    /// hands, and nothing may rewrite or replace them (`DownloadRepair`,
    /// `DownloadManager.downloadAgain`).
    func hasOpen(downloaded itemId: String) -> Bool {
        #if DEBUG
        if heldForTests.contains(itemId) { return true }
        #endif
        return [currentPrepared, nextPrepared].contains { $0?.isLocal == true && $0?.item.Id == itemId }
    }

    #if !os(tvOS)
    /// The copy of this item on the device is about to be deleted
    /// (`DownloadManager.delete`), and may be the one in the player's hands.
    ///
    /// Made ready to follow what is playing: taken out, and made ready again
    /// once the copy is gone, from the server. Playing: closed as any track
    /// is on its way out (a book's place goes on the record first, to follow
    /// it to the server), then opened again where it was, from the server,
    /// paused if it was paused. With no server in reach there is nothing to
    /// carry on from: the next track plays, or, with none, the player stops.
    func downloadWillBeDeleted(_ itemId: String) {
        if let next = nextPrepared, next.isLocal, next.item.Id == itemId {
            nextTask?.cancel()
            if player.items().contains(where: { $0 === next.avItem }) { player.remove(next.avItem) }
            nextPrepared = nil
            // A turn later: the record is still here until the delete that
            // called this returns, and `prepare` would find the copy again.
            Task { self.prepareNext() }
        }
        guard let playing = currentPrepared, playing.isLocal, playing.item.Id == itemId else { return }
        Self.log.info("the download playing is being deleted: \(itemId, privacy: .public)")
        if client.isOffline {
            if let i = currentIndex, let next = nextIndex(after: i), next != i, queue[next].item.Id != itemId {
                currentIndex = next
                startCurrent()
            } else {
                stop()
            }
            return
        }
        startCurrent(startAt: position, paused: !isPlaying)
    }
    #endif

    #if DEBUG
    /// Downloads a test says are loaded here, where no file a player would
    /// open is behind them.
    var heldForTests: Set<String> = []
    #endif
    private var nextTask: Task<Void, Never>?
    /// The order before shuffle was turned on, so turning it off restores it.
    private var unshuffled: [Entry]?
    /// Counted like `PlayerModel.generation`: work that resumes after an await
    /// checks it is still describing the stream that was asked for.
    private var generation = 0
    private var isSwitching = false
    /// Set by `skipNext` before it hands the player its prepared slot, so the
    /// advance that follows knows the outgoing track was cut short rather than
    /// finished — and reports where it actually got to instead of its end.
    private var skippedByUser = false
    /// Seconds of the current track actually played — seeks not counted —
    /// which is what a skip or a finish is judged on.
    private var heardSeconds = 0.0
    private var lastTickPosition: Double?
    /// The track whose leaving has been learned from, so two ways out of one
    /// track don't count twice.
    private var learnedFrom: ObjectIdentifier?
    /// How the next `startCurrent` leaves the track playing.
    private var leaveAs: Leaving = .other
    private var restationPending = false
    private var timeObserver: Any?
    private var itemObservers: Set<AnyCancellable> = []
    private var playerObservers: Set<AnyCancellable> = []
    private var notificationObservers: [NSObjectProtocol] = []
    private var lastReportAt = Date.distantPast
    private var lastNowPlayingRate: Double = -1
    /// Where Now Playing was last told playback was, and when; the system runs
    /// its clock forward from there. See `tick`.
    private var nowPlayingAnchor: (position: Double, at: Date, duration: Double)?
    private var consecutiveFailures = 0
    private var sleepTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var artworkFor: URL?
    /// Autoplay past the end of the queue has been asked for once already
    /// for this queue; a mix that came back empty is not asked for again.
    private var autoplayTried = false
    /// The current entry played to its end and nothing followed. Anything
    /// queued since is what Play opens — see `resume`.
    private var currentRanOut = false
    /// Paused by someone rather than by the system, so an interruption that
    /// ends doesn't start what they stopped, and a track still opening comes
    /// up paused (see `install`).
    private var userPaused = false
    private var interruptedWhilePlaying = false
    /// Whether a skip should leave the next track paused: the listener paused
    /// it, or the system did and nothing is about to start it again. A track
    /// still opening, or one that failed, is not paused.
    private var staysPausedOnSkip: Bool {
        if userPaused { return true }
        return currentPrepared != nil && !isPlaying && !isBuffering
            && !interruptedWhilePlaying && errorMessage == nil
    }

    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    /// Whether the current network is one to be careful on — cellular, a
    /// personal hotspot. Read when a stream is opened, so the choice between
    /// lossless and AAC follows the network the song actually goes over.
    @ObservationIgnored private var isExpensivePath = false

    private var client: JellyfinClient { .shared }
    private var prefs: Preferences { .shared }

    private static let reportInterval: TimeInterval = 10

    private init() {
        Launch.mark("music player init")
        repeatMode = RepeatMode(rawValue: Preferences.shared.musicRepeat) ?? .off
        player.actionAtItemEnd = .advance
        player.allowsExternalPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        player.publisher(for: \.currentItem)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.syncWithPlayer() }
            }
            .store(in: &playerObservers)
        player.publisher(for: \.timeControlStatus)
            .sink { [weak self] status in
                Task { @MainActor [weak self] in self?.timeControlChanged(status) }
            }
            .store(in: &playerObservers)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive || path.usesInterfaceType(.cellular)
            Task { @MainActor [weak self] in self?.isExpensivePath = expensive }
        }
        pathMonitor.start(queue: DispatchQueue(label: "aquarium.music.path"))
        observeAudioSession()
        NotificationCenter.default.publisher(for: EqualizerLive.changed)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.equalizerChanged() }
            }
            .store(in: &playerObservers)
        Task.detached(priority: .utility) { StationSession.forgetOldTaste() }
    }

    // MARK: - Starting a queue

    /// Play these, from `index`, replacing whatever was queued. `position`
    /// opens the first of them at a point in seconds — a chapter, or zero for
    /// "start over" — rather than where it was left; a `seek` sent after this
    /// returns is lost, because the item is not in the player yet.
    func play(
        _ items: [BaseItem], startingAt index: Int = 0, shuffle: Bool = false, title: String? = nil,
        at position: Double? = nil
    ) {
        let playable = items.filter { $0.isAudio || $0.isSong || $0.isAudiobook }
        guard !playable.isEmpty else {
            AppModel.shared.toast("Nothing here to play", tone: .error)
            return
        }
        var entries = playable.map { Entry($0) }
        var start = min(max(0, index), entries.count - 1)
        unshuffled = nil
        isShuffled = false
        if shuffle {
            let chosen = entries.remove(at: start)
            unshuffled = [chosen] + entries
            entries.shuffle()
            entries.insert(chosen, at: 0)
            start = 0
            isShuffled = true
        }
        queue = entries
        currentIndex = start
        queueTitle = title
        station = nil
        mixIsOfflineFallback = false
        autoplayTried = false
        reachedEndOfQueue = false
        startCurrent(startAt: position)
    }

    /// Play a station's first songs and keep dealing from it.
    func playStation(_ station: LiveStation, songs: [BaseItem], offlineFallback: Bool = false) {
        play(songs, title: station.title)
        guard !queue.isEmpty else { return }
        for i in queue.indices { queue[i].fromStation = true }
        self.station = station
        mixIsOfflineFallback = offlineFallback
    }

    /// Instant Mix from the player: what is playing carries on, and `items`
    /// take the place of everything that was coming after it. With a
    /// `station`, the station keeps dealing them as songs are skipped; without
    /// one (the server's Instant Mix) they play in the order given.
    func replaceUpcoming(
        with items: [BaseItem], title: String, station: LiveStation?, offlineFallback: Bool
    ) {
        let entries = items.filter { $0.isAudio || $0.isSong }.map { Entry($0, fromStation: station != nil) }
        guard !entries.isEmpty else { return }
        guard isActive, let c = currentIndex, queue.indices.contains(c) else {
            if let station {
                playStation(station, songs: items, offlineFallback: offlineFallback)
            } else {
                play(items, title: title)
            }
            return
        }
        queue = Array(queue[...c]) + entries
        unshuffled = nil
        isShuffled = false
        queueTitle = title
        self.station = station
        mixIsOfflineFallback = offlineFallback
        autoplayTried = false
        reachedEndOfQueue = false
        prepareNext()
        updateNowPlaying()
    }

    /// Everything after the current track, in order, then these.
    func playLater(_ items: [BaseItem]) {
        let entries = items.filter(\.isAudio).map { Entry($0) }
        guard !entries.isEmpty else { return }
        if !isActive || currentIndex == nil {
            play(items)
            return
        }
        queue.append(contentsOf: entries)
        unshuffled?.append(contentsOf: entries)
        reachedEndOfQueue = false
        prepareNext()
    }

    /// These, and then everything that was already coming.
    func playNext(_ items: [BaseItem]) {
        let entries = items.filter(\.isAudio).map { Entry($0) }
        guard !entries.isEmpty else { return }
        guard isActive, let i = currentIndex else {
            play(items)
            return
        }
        queue.insert(contentsOf: entries, at: i + 1)
        if unshuffled != nil, let cur = currentEntry, let j = unshuffled?.firstIndex(of: cur) {
            unshuffled?.insert(contentsOf: entries, at: j + 1)
        }
        reachedEndOfQueue = false
        prepareNext()
    }

    /// The whole queue from one of its own entries. A list drawn a while ago
    /// (CarPlay's Up Next) can hold an entry that has since gone: a station
    /// re-deals its slots after every song. The song tapped is still what
    /// was asked for, so it plays: from its place in Up Next when it is
    /// still queued, else put straight after this one.
    func skip(to entry: Entry) {
        guard let i = queue.firstIndex(of: entry) ?? upNextIndex(of: entry.item) else {
            guard isActive, currentIndex != nil, entry.item.isAudio else { return }
            playNext([entry.item])
            if let c = currentIndex, queue.indices.contains(c + 1) { skip(to: queue[c + 1]) }
            return
        }
        // Jumping ahead past what is playing is passing on it.
        if let c = currentIndex, i > c { leaveAs = .skipped }
        currentIndex = i
        reachedEndOfQueue = false
        startCurrent()
    }

    /// Where `item` first comes in Up Next, as an index into the queue.
    private func upNextIndex(of item: BaseItem) -> Int? {
        guard let c = currentIndex, c + 1 < queue.count else { return nil }
        return queue[(c + 1)...].firstIndex { $0.item.Id == item.Id }
    }

    func remove(_ entry: Entry) {
        guard let i = queue.firstIndex(of: entry) else { return }
        unshuffled?.removeAll { $0 == entry }
        if let station, entry.item.isSong {
            station.session.note(entry.item, .removed)
            scheduleRestation()
        }
        if i == currentIndex {
            queue.remove(at: i)
            if queue.isEmpty {
                stop()
            } else {
                currentIndex = min(i, queue.count - 1)
                startCurrent()
            }
            return
        }
        queue.remove(at: i)
        if let c = currentIndex, i < c { currentIndex = c - 1 }
        prepareNext()
    }

    /// Reorder within Up Next. Offsets are into `upNext`, not the whole queue.
    func moveUpNext(fromOffsets: IndexSet, toOffset: Int) {
        guard let c = currentIndex else { return }
        var rest = upNext
        // Put somewhere by hand, so it stays there.
        for i in fromOffsets where rest.indices.contains(i) { rest[i].fromStation = false }
        rest.move(fromOffsets: fromOffsets, toOffset: toOffset)
        queue = Array(queue[...c]) + rest
        prepareNext()
    }

    func clearUpNext() {
        guard let c = currentIndex else { return }
        queue = Array(queue[...c])
        unshuffled = nil
        station = nil
        prepareNext()
    }

    func toggleShuffle() {
        guard let c = currentIndex else { return }
        if isShuffled {
            // Back to the order things were in, with the playhead still on
            // the same song.
            if let original = unshuffled, let cur = currentEntry {
                let known = Set(queue.map(\.id))
                // A set each way: `original.contains` per entry was a scan of
                // the whole original queue for every song in this one.
                let wasThere = Set(original.map(\.id))
                let restored = original.filter { known.contains($0.id) }
                    + queue.filter { !wasThere.contains($0.id) }
                queue = restored
                currentIndex = restored.firstIndex(of: cur) ?? 0
            }
            unshuffled = nil
            isShuffled = false
        } else {
            unshuffled = queue
            let before = Array(queue[..<c])
            let cur = queue[c]
            var after = Array(queue[(c + 1)...])
            after.shuffle()
            queue = before + [cur] + after
            isShuffled = true
        }
        prepareNext()
    }

    // MARK: - Transport

    func togglePlayPause() {
        if reachedEndOfQueue {
            restartFromTop()
            return
        }
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        userPaused = true
        player.pause()
        isPlaying = false
        updateNowPlaying()
        Task { await reportNow() }
    }

    func resume() {
        guard isActive else { return }
        if reachedEndOfQueue {
            restartFromTop()
            return
        }
        userPaused = false
        // Nothing in the player — the queue ran out, or gave up on a track,
        // and something has been queued since. Open it rather than spin.
        if !isBuffering, currentPrepared == nil || player.currentItem == nil
            || player.currentItem?.status == .failed, let i = currentIndex {
            // Past the one that ended, or the one it gave up on; a give-up
            // with nothing after it tries that track again.
            let target: Int? = currentRanOut ? nextIndex(after: i)
                : errorMessage != nil ? (nextIndex(after: i) ?? i) : i
            guard let target, queue.indices.contains(target) else { return }
            currentIndex = target
            startCurrent()
            return
        }
        activateSession()
        player.playImmediately(atRate: Float(speed))
        isPlaying = true
        updateNowPlaying()
        Task { await reportNow() }
    }

    private func restartFromTop() {
        guard !queue.isEmpty else { return }
        currentIndex = 0
        reachedEndOfQueue = false
        startCurrent()
    }

    func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration - 0.25) : seconds)
        position = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    func seek(by delta: Double) { seek(to: position + delta) }

    func skipNext() {
        guard let i = currentIndex else { return }
        // A book moves by chapter: a stray double-tap on the AirPods must not
        // end it, or send its resume point back to the start.
        if current?.isAudiobook == true {
            skipChapter(1)
            return
        }
        // Paused stays paused, whichever way the next track comes up.
        let paused = staysPausedOnSkip
        if paused { userPaused = true }
        // Asked for, so repeat-one steps aside.
        let target = nextIndex(after: i, byUser: true)
        // The prepared item is already buffered: hand the player its own
        // next slot and let the bookkeeping follow, as it does at a track's
        // natural end.
        if let next = nextPrepared, let target, queue[target].id == next.entryId,
           player.items().contains(where: { $0 === next.avItem }) {
            skippedByUser = true
            player.advanceToNextItem()
            if !paused { player.playImmediately(atRate: Float(speed)) }
            return
        }
        guard let target else {
            // Reported where it was skipped, not as heard to the end — an
            // external Next (the lock screen, CarPlay, AirPods, the Watch)
            // reaches here on the last track as readily as the button does.
            reachedEnd(skippedAt: position)
            return
        }
        leaveAs = .skipped
        currentIndex = target
        startCurrent(paused: paused)
    }

    func skipPrevious() {
        guard let i = currentIndex else { return }
        if current?.isAudiobook == true {
            skipChapter(-1)
            return
        }
        let paused = staysPausedOnSkip
        if position > 3 || i == 0 {
            seek(to: 0)
            if !isPlaying, !paused { resume() }
            return
        }
        currentIndex = i - 1
        startCurrent(paused: paused)
    }

    /// The audiobook's chapter that `position` is inside.
    var currentChapter: ChapterInfo? {
        chapters.last { $0.startSeconds <= position + 0.5 }
    }

    func skipChapter(_ direction: Int) {
        guard !chapters.isEmpty else {
            seek(by: direction > 0 ? 30 : -15)
            return
        }
        if direction > 0, let next = chapters.first(where: { $0.startSeconds > position + 1 }) {
            seek(to: next.startSeconds)
        } else if direction < 0 {
            // Back to the top of this chapter, or the one before it when
            // this one has only just started — the way a track skip works.
            let past = chapters.filter { $0.startSeconds < position - 3 }
            seek(to: past.last?.startSeconds ?? 0)
        }
    }

    func stepSpeed(_ direction: Int) {
        let i = Self.speeds.firstIndex { abs($0 - speed) < 0.001 } ?? Self.speeds.firstIndex(of: 1)!
        speed = Self.speeds[min(max(i + direction, 0), Self.speeds.count - 1)]
    }

    /// Take everything down. What is owed to the server is paid on the way,
    /// unless `tellServer` is false: the account it's owed under has gone, and
    /// the closing reports would carry the new account's token. The task is
    /// those reports, for a caller that must wait until they have gone out.
    @discardableResult
    func stop(tellServer: Bool = true, accountGone: Bool = false) -> Task<Void, Never>? {
        guard isActive || !queue.isEmpty else { return nil }
        Self.log.info("stop at \(self.position, format: .fixed(precision: 1))")
        generation &+= 1
        learn(.other)
        let closing = closingReport(notingLocally: !accountGone)
        let closingSource = currentPrepared?.source
        let nextSource = nextPrepared?.source
        nextTask?.cancel()
        nextTask = nil
        isSwitching = true
        player.pause()
        player.removeAllItems()
        isSwitching = false
        teardownItemObservers()
        currentPrepared = nil
        nextPrepared = nil
        cancelSleepTimer()
        queue = []
        currentIndex = nil
        unshuffled = nil
        isShuffled = false
        isActive = false
        isPlaying = false
        isBuffering = false
        position = 0
        duration = 0
        chapters = []
        queueTitle = nil
        station = nil
        mixIsOfflineFallback = false
        errorMessage = nil
        reachedEndOfQueue = false
        clearNowPlaying()
        guard tellServer else { return nil }
        return Task {
            if let closing { await client.reportPlaybackStopped(closing) }
            if let closingSource, closingSource.isTranscode {
                await client.stopTranscode(playSessionId: closingSource.playSessionId)
            }
            if let nextSource, nextSource.isTranscode {
                await client.stopTranscode(playSessionId: nextSource.playSessionId)
            }
        }
    }

    /// The video player is about to start: get out of its way.
    func yield() {
        guard isActive else { return }
        stop()
    }

    /// A star set from the Now Playing screen, reflected in the queue's own
    /// copy of the song so the button doesn't snap back.
    func markFavorite(_ itemId: String, _ favorite: Bool) {
        for i in queue.indices where queue[i].item.Id == itemId {
            var data = queue[i].item.UserData ?? UserData()
            data.IsFavorite = favorite
            queue[i].item.UserData = data
        }
    }

    // MARK: - Sleep timer

    func setSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        let deadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepDeadline = deadline
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(minutes * 60)))
            guard let self, !Task.isCancelled else { return }
            self.pause()
            self.sleepDeadline = nil
        }
    }

    func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepDeadline = nil
    }

    // MARK: - Opening the current entry

    /// Open whatever `currentIndex` points at, from the top or from its
    /// resume point, replacing what the player holds. `paused` brings it up
    /// ready but silent, until Play is pressed.
    private func startCurrent(startAt: Double? = nil, paused: Bool = false) {
        guard let entry = currentEntry else {
            stop()
            return
        }
        // The other player, if it is up, comes down first: two things making
        // sound at once is never what anyone meant.
        if PlayerModel.shared.isActive { PlayerModel.shared.stop(reason: "music started") }

        generation &+= 1
        let mine = generation
        learn(leaveAs)
        leaveAs = .other
        let closing = closingReport()
        let previousSource = currentPrepared?.source
        nextTask?.cancel()
        nextTask = nil
        let stale = nextPrepared
        nextPrepared = nil
        // The old track and its prepared next come out now, not when the new
        // one resolves: until then nothing plays, and `tick` — which only
        // follows `currentPrepared` — writes nobody's position.
        isSwitching = true
        player.pause()
        player.removeAllItems()
        isSwitching = false
        teardownItemObservers()
        currentPrepared = nil
        currentRanOut = false
        userPaused = paused

        isActive = true
        isBuffering = true
        isPlaying = false
        errorMessage = nil
        reachedEndOfQueue = false
        position = startAt ?? 0
        duration = entry.item.runtimeSeconds
        chapters = entry.item.Chapters ?? []
        speed = entry.item.isAudiobook ? prefs.audiobookSpeed : 1
        // Silent for now, so another app's sound is left alone; `resume`
        // takes the session when Play is pressed.
        if !paused { activateSession() }
        updateNowPlaying()

        Task {
            if let closing { await client.reportPlaybackStopped(closing) }
            if let previousSource, previousSource.isTranscode {
                await client.stopTranscode(playSessionId: previousSource.playSessionId)
            }
            if let stale, stale.entryId != entry.id, let src = stale.source, src.isTranscode {
                await client.stopTranscode(playSessionId: src.playSessionId)
            }
        }

        Task {
            // A prepared next slot that happens to be this very entry — the
            // user pressed Next while it was still resolving, or repeat-one
            // wrapped — is reused rather than resolved twice.
            let prepared: Prepared
            if let stale, stale.entryId == entry.id, stale.avItem.status != .failed {
                prepared = stale
            } else {
                do {
                    prepared = try await prepare(entry)
                } catch {
                    guard generation == mine else { return }
                    failedToOpen(entry, error: error)
                    return
                }
            }
            guard generation == mine else {
                if let src = prepared.source { await release(src) }
                return
            }
            install(prepared, startAt: resumePoint(for: entry.item, explicit: startAt))
            await client.reportPlaybackStart(report(paused: userPaused))
            // The full item, for an audiobook's chapters, which the list
            // query doesn't carry.
            if entry.item.isAudiobook, entry.item.Chapters == nil {
                var full = client.isOffline ? nil : try? await client.musicItem(entry.item.Id)
                #if !os(tvOS)
                // A downloaded book keeps its chapters beside it, for when
                // there is nobody to ask.
                if full == nil { full = OfflineMusic.book(entry.item.Id) }
                #endif
                guard generation == mine, let full else { return }
                chapters = full.Chapters ?? []
                if let i = currentIndex, queue.indices.contains(i) { queue[i].item = full }
            }
        }
    }

    /// Where to open an item: an audiobook where it was left, a song at the
    /// top, anything at the point explicitly asked for.
    func resumePoint(for item: BaseItem, explicit: Double?) -> Double {
        if let explicit { return max(0, explicit) }
        #if !os(tvOS)
        if let record = DownloadManager.shared.record(for: item.Id), record.status == .complete,
           item.isAudiobook {
            return record.resumeSeconds
        }
        #endif
        guard item.isAudiobook else { return 0 }
        let ticks = item.userData.positionTicks
        guard ticks > 0, let total = item.RunTimeTicks, total > 0 else { return 0 }
        let f = Double(ticks) / Double(total)
        return f > 0.98 ? 0 : Double(ticks) / 10_000_000
    }

    private func install(_ prepared: Prepared, startAt: Double) {
        isSwitching = true
        player.pause()
        player.removeAllItems()
        currentPrepared = prepared
        player.insert(prepared.avItem, after: nil)
        isSwitching = false
        isLocal = prepared.isLocal
        isTranscoding = prepared.isTranscode
        applyGain(for: currentEntry?.item)
        installItemObservers(on: prepared.avItem)
        consecutiveFailures = 0
        if startAt > 0.5 {
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
        }
        // Paused before it opened, or while it was opening.
        if userPaused {
            isPlaying = false
            updateNowPlaying()
        } else {
            player.playImmediately(atRate: Float(speed))
            isPlaying = true
        }
        Self.log.info(
            "playing \(prepared.entryId, privacy: .public) local=\(prepared.isLocal) transcode=\(prepared.isTranscode) at=\(startAt, format: .fixed(precision: 1))")
        prepareNext()
    }

    /// Turn an entry into a player item: the file on this device when it is
    /// downloaded, else whatever the server says to stream.
    private func prepare(_ entry: Entry) async throws -> Prepared {
        let item = entry.item
        #if !os(tvOS)
        if let record = DownloadManager.shared.record(for: item.Id), record.status == .complete,
           let url = DownloadManager.shared.mediaURL(for: record) {
            let avItem = AVPlayerItem(url: url)
            await equalize(avItem)
            return Prepared(entryId: entry.id, item: item, avItem: avItem, source: nil, isLocal: true)
        }
        #endif
        // On a cellular link, unless told otherwise, a lossless file is asked
        // for as AAC: a FLAC album is a gigabyte and a phone plan is not.
        let cap: Int? = (isExpensivePath && !prefs.losslessOnCellular) ? 384_000 : nil
        let src = try await client.resolvePlayback(itemId: item.Id, maxBitrate: cap, audio: true)
        let asset = AVURLAsset(url: src.url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": client.authHeaders(for: src.url),
        ])
        let avItem = AVPlayerItem(asset: asset)
        avItem.preferredForwardBufferDuration = 15
        await equalize(avItem)
        return Prepared(entryId: entry.id, item: item, avItem: avItem, source: src, isLocal: false)
    }

    /// Puts the equalizer on a new item's sound when it is on, before the
    /// item plays, so a song does not change tone a moment in.
    private func equalize(_ avItem: AVPlayerItem) async {
        guard Equalizer.shared.active != nil else { return }
        let attached = await EqualizerTap.attach(to: avItem)
        Self.log.info("equalizer \(attached ? "on this song" : "not on this song: no audio track to filter (a converted stream)", privacy: .public)")
    }

    /// The equalizer was switched or changed. A change of profile reaches
    /// the songs already equalized by itself; this is for the switch going
    /// on over songs prepared without it, and going off.
    private func equalizerChanged() {
        let on = Equalizer.shared.active != nil
        for avItem in [currentPrepared?.avItem, nextPrepared?.avItem].compactMap({ $0 }) {
            if !on {
                avItem.audioMix = nil
            } else if avItem.audioMix == nil {
                Task { await EqualizerTap.attach(to: avItem) }
            }
        }
    }

    private func release(_ src: PlaybackSource) async {
        if src.isTranscode { await client.stopTranscode(playSessionId: src.playSessionId) }
    }

    /// Which entry follows `i`, given the repeat mode. Nil at the end.
    /// `byUser` is a Next pressed: repeat-one only repeats a track that ends.
    private func nextIndex(after i: Int, byUser: Bool = false) -> Int? {
        switch repeatMode {
        case .one where !byUser: return i
        case .all: return queue.isEmpty ? nil : (i + 1) % queue.count
        case .off, .one: return i + 1 < queue.count ? i + 1 : nil
        }
    }

    /// Make the player's second slot hold what the queue says comes next.
    private func prepareNext() {
        guard let i = currentIndex, let cur = currentPrepared else { return }
        let target = nextIndex(after: i).map { queue[$0] }
        // Already right.
        if let target, let next = nextPrepared, next.entryId == target.id,
           repeatMode != .one || next.avItem !== cur.avItem {
            return
        }
        nextTask?.cancel()
        // Whatever was in the slot is not what comes next any more.
        if let old = nextPrepared {
            if player.items().contains(where: { $0 === old.avItem }) { player.remove(old.avItem) }
            nextPrepared = nil
            if let src = old.source { Task { await release(src) } }
        }
        guard let target else { return }
        let mine = generation
        nextTask = Task {
            guard let prepared = try? await prepare(target) else { return }
            guard !Task.isCancelled, generation == mine, currentPrepared?.avItem === cur.avItem else {
                if let src = prepared.source { await release(src) }
                return
            }
            // Two slots and no more: anything else the player has picked up
            // (it shouldn't) is cleared before the new second slot goes in.
            for extra in player.items() where extra !== cur.avItem { player.remove(extra) }
            if player.canInsert(prepared.avItem, after: cur.avItem) {
                player.insert(prepared.avItem, after: cur.avItem)
                nextPrepared = prepared
            } else if let src = prepared.source {
                await release(src)
            }
        }
    }

    // MARK: - Stations, and what steers them

    private enum Leaving { case finished, skipped, other }

    /// The track playing is on its way out: tell the station, if one is
    /// playing, how much of it was heard and how it ended. Called at every
    /// way out, before the report. Outside a station nothing is learned.
    private func learn(_ how: Leaving) {
        guard let prepared = currentPrepared else { return }
        let key = ObjectIdentifier(prepared.avItem)
        guard learnedFrom != key else { return }
        learnedFrom = key
        let heard = heardSeconds
        heardSeconds = 0
        lastTickPosition = nil
        guard let station, prepared.item.isSong,
              let reaction = ListenReaction(
                  heard: heard, duration: duration,
                  finished: how == .finished, skipped: how == .skipped
              )
        else { return }
        station.session.note(prepared.item, reaction)
        scheduleRestation()
    }

    /// Re-deal once whatever is under way has settled — `currentIndex` has
    /// usually still to move when a track's leaving is learned.
    private func scheduleRestation() {
        guard station != nil, !restationPending else { return }
        restationPending = true
        Task {
            restationPending = false
            restation()
        }
    }

    /// Deal Up Next again from the station's pool, with everything it now
    /// knows. Songs queued or moved by hand keep their places; the station's
    /// own slots around them are refilled, and topped up to `stationDepth`.
    /// The next song is left alone when it is already buffered and still
    /// wanted, so the join into it stays gapless.
    private func restation() {
        guard let station, !isShuffled, let c = currentIndex, queue.indices.contains(c) else { return }
        let head = Array(queue[...c])
        let tail = Array(queue[(c + 1)...])

        var keep: Entry?
        if let first = tail.first, first.fromStation, nextPrepared?.entryId == first.id,
           !station.session.passed.contains(first.item.Id) {
            keep = first
        }
        let pinned = tail.filter { !$0.fromStation }
        let history = head.map(\.item) + (keep.map { [$0.item] } ?? [])
        let exclude = Set(history.map(\.Id)).union(pinned.map(\.item.Id))
        let slots = tail.filter(\.fromStation).count
        let want = max(Self.stationDepth, slots) - (keep == nil ? 0 : 1)
        let fresh = station.upcoming(count: want, after: history, exclude: exclude)

        // The same song keeps its queue entry, so the list doesn't redraw
        // every row for a song that only moved.
        var existing: [String: Entry] = [:]
        for e in tail where e.fromStation && e.id != keep?.id { existing[e.item.Id] = existing[e.item.Id] ?? e }
        var dealt = fresh.map { existing.removeValue(forKey: $0.Id) ?? Entry($0, fromStation: true) }
        if let keep { dealt.insert(keep, at: 0) }

        var next = dealt.makeIterator()
        var newTail: [Entry] = []
        for e in tail {
            if !e.fromStation {
                newTail.append(e)
            } else if let n = next.next() {
                newTail.append(n)
            }
        }
        while let n = next.next() { newTail.append(n) }
        queue = head + newTail
        prepareNext()

        // Running low: reach for more like what is playing now.
        if let playing = current, station.remaining(excluding: Set(queue.map(\.item.Id))) < 15 {
            Task {
                // Only when it found something: a pool that can't grow would
                // otherwise ask again after every deal, for ever.
                let grew = await StationBuilder.widen(station, from: playing)
                if grew, self.station === station { scheduleRestation() }
            }
        }
    }

    // MARK: - Following the player

    /// The player's current item changed. Either it advanced into the slot we
    /// prepared, or it ran out.
    private func syncWithPlayer() {
        guard !isSwitching else { return }
        let live = player.currentItem
        if let cur = currentPrepared, live === cur.avItem { return }
        if let next = nextPrepared, live === next.avItem {
            advanced(into: next)
            return
        }
        if live == nil, currentPrepared != nil {
            // The next track wasn't in the player in time — its prepare failed
            // or was still running. The queue isn't over: open it the long way.
            if let i = currentIndex, let target = nextIndex(after: i) {
                learn(skippedByUser ? .skipped : .finished)
                if skippedByUser {
                    skippedByUser = false
                } else {
                    // Ran out rather than cut short: reported at its end.
                    position = duration
                    #if !os(tvOS)
                    if let heard = current, heard.isSong { OfflineMusicIndex.shared.notePlayed(heard.Id) }
                    #endif
                }
                currentIndex = target
                startCurrent(startAt: 0, paused: userPaused)
                return
            }
            reachedEnd()
        }
    }

    private func advanced(into next: Prepared) {
        guard let i = currentIndex else { return }
        learn(skippedByUser ? .skipped : .finished)
        // A track that ran out is reported at its end, which is what makes the
        // server count it as played; one that was skipped is reported where
        // it was left, so a song heard for ten seconds is not "played".
        let finished = closingReport(position: skippedByUser ? position : duration)
        let heardToTheEnd = !skippedByUser
        skippedByUser = false
        let finishedSource = currentPrepared?.source
        // A book part skipped keeps the place `closingReport` just saved.
        let finishedLocalId = isLocal && (heardToTheEnd || currentEntry?.item.isAudiobook != true)
            ? currentEntry?.item.Id : nil
        #if !os(tvOS)
        // Heard to the end: counted here as well as on the server, so Top
        // Songs and the stations built from it keep up with no server.
        if heardToTheEnd, let heard = currentEntry?.item, heard.isSong {
            OfflineMusicIndex.shared.notePlayed(heard.Id)
        }
        #endif
        teardownItemObservers()
        currentPrepared = next
        nextPrepared = nil
        let target = queue.firstIndex { $0.id == next.entryId } ?? nextIndex(after: i) ?? i
        currentIndex = target
        isLocal = next.isLocal
        isTranscoding = next.isTranscode
        position = 0
        duration = currentEntry?.item.runtimeSeconds ?? 0
        chapters = currentEntry?.item.Chapters ?? []
        if let item = currentEntry?.item, item.isAudiobook { speed = prefs.audiobookSpeed } else if speed != 1 { speed = 1 }
        applyGain(for: currentEntry?.item)
        installItemObservers(on: next.avItem)
        isPlaying = player.timeControlStatus != .paused
        updateNowPlaying()
        Self.log.info("advanced to \(next.entryId, privacy: .public)")
        Task {
            if let finished { await client.reportPlaybackStopped(finished) }
            if let finishedSource, finishedSource.isTranscode {
                await client.stopTranscode(playSessionId: finishedSource.playSessionId)
            }
            #if !os(tvOS)
            if let finishedLocalId {
                DownloadManager.shared.noteProgress(itemId: finishedLocalId, positionSeconds: 0, played: heardToTheEnd ? true : nil)
            }
            #endif
            await client.reportPlaybackStart(report(paused: userPaused))
        }
        prepareNext()
    }

    /// The last track ended and nothing was queued after it — or, with
    /// `skippedAt`, was skipped at that position with nothing after it.
    private func reachedEnd(skippedAt: Double? = nil) {
        learn(skippedAt == nil ? .finished : .skipped)
        let finished = closingReport(position: skippedAt ?? duration)
        let finishedSource = currentPrepared?.source
        #if !os(tvOS)
        if skippedAt == nil, let heard = current, heard.isSong { OfflineMusicIndex.shared.notePlayed(heard.Id) }
        #endif
        if skippedAt != nil {
            // A song that ran out has already stopped by itself. One skipped
            // is still in the player, and left there it went on playing
            // under a screen that said the queue had ended at 0:00.
            isSwitching = true
            player.pause()
            player.removeAllItems()
            isSwitching = false
        }
        teardownItemObservers()
        currentPrepared = nil
        nextPrepared = nil
        currentRanOut = true
        isPlaying = false
        isBuffering = false
        Task {
            if let finished { await client.reportPlaybackStopped(finished) }
            if let finishedSource, finishedSource.isTranscode {
                await client.stopTranscode(playSessionId: finishedSource.playSessionId)
            }
        }
        // Keep going with something like it, once, when asked to.
        if prefs.musicAutoplay, !autoplayTried, let last = current, last.isSong {
            autoplayTried = true
            Task { await autoplayMore(after: last) }
            return
        }
        position = 0
        reachedEndOfQueue = true
        updateNowPlaying()
    }

    /// Carry on past the end with a mix of the last song, from the source
    /// chosen in Settings: the server's Instant Mix as it comes, or a station
    /// grown from it, which learns from skips like any other.
    private func autoplayMore(after last: BaseItem) async {
        let mine = generation
        let history = queue.map(\.item)
        let fromServer = await MusicMixes.jellyfinMix(of: last)?.filter { song in !history.contains { $0.Id == song.Id } }
        let built = fromServer?.isEmpty == false ? nil : await StationBuilder.build(from: last, title: "Autoplay")
        guard generation == mine, currentPrepared == nil else { return }
        let more = fromServer?.isEmpty == false
            ? fromServer ?? []
            : built?.upcoming(count: Self.stationDepth, after: history) ?? []
        guard !more.isEmpty, let i = currentIndex else {
            position = 0
            reachedEndOfQueue = true
            updateNowPlaying()
            return
        }
        queue.append(contentsOf: more.map { Entry($0, fromStation: built != nil) })
        station = built
        if queueTitle != nil { queueTitle = "Autoplay" }
        currentIndex = i + 1
        startCurrent(paused: userPaused)
    }

    private func failedToOpen(_ entry: Entry, error: any Error) {
        Self.log.error("failed to open \(entry.item.Id, privacy: .public): \(error.localizedDescription, privacy: .private)")
        consecutiveFailures += 1
        isBuffering = false
        isPlaying = false
        if consecutiveFailures >= 3 {
            errorMessage = error.localizedDescription
            AppModel.shared.toast("Couldn't play \(entry.item.title): \(error.localizedDescription)", tone: .error)
            return
        }
        AppModel.shared.toast("Skipped \(entry.item.title) — it couldn't be opened", tone: .error)
        guard let i = currentIndex, let next = nextIndex(after: i), next != i else {
            errorMessage = error.localizedDescription
            return
        }
        currentIndex = next
        startCurrent(paused: userPaused)
    }

    // MARK: - Observers

    private func installItemObservers(on avItem: AVPlayerItem) {
        teardownItemObservers()
        avItem.publisher(for: \.status)
            .sink { [weak self] status in
                Task { @MainActor [weak self] in self?.itemStatusChanged(status, of: avItem) }
            }
            .store(in: &itemObservers)
        let failed = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: avItem, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
            Task { @MainActor [weak self] in
                guard let self, self.currentPrepared?.avItem === avItem else { return }
                self.streamFailed(error)
            }
        }
        notificationObservers.append(failed)
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
            ) { [weak self] time in
                Task { @MainActor [weak self] in self?.tick(time) }
            }
        }
    }

    private func teardownItemObservers() {
        itemObservers.removeAll()
        for o in notificationObservers { NotificationCenter.default.removeObserver(o) }
        notificationObservers.removeAll()
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, of avItem: AVPlayerItem) {
        guard currentPrepared?.avItem === avItem else { return }
        switch status {
        case .readyToPlay:
            isBuffering = false
            duration = Self.settledDuration(
                stream: avItem.duration.seconds, server: currentEntry?.item.runtimeSeconds ?? 0,
                position: position, current: duration)
            updateNowPlaying()
        case .failed:
            streamFailed(avItem.error as NSError?)
        default:
            break
        }
    }

    private func streamFailed(_ error: NSError?) {
        guard let entry = currentEntry else { return }
        let described = error?.localizedDescription ?? "The stream stopped"
        Self.log.error("stream failed \(entry.item.Id, privacy: .public): \(described, privacy: .private)")
        failedToOpen(entry, error: APIError.message(described))
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        guard isActive else { return }
        switch status {
        case .playing:
            isPlaying = true
            isBuffering = false
        case .waitingToPlayAtSpecifiedRate:
            isBuffering = true
        case .paused:
            isPlaying = false
        @unknown default:
            break
        }
        updateNowPlayingRateIfChanged()
    }

    /// The track length to show. The stream's own reading wins when it
    /// roughly agrees with the server's, since it is the more exact of the
    /// two (a transcode can come out a little longer or shorter). An MP3 with
    /// a bad VBR header can make AVFoundation read a length far too short.
    /// On a live track that put the scrubber at the end within seconds,
    /// with no time left while it played on. So a reading far off the
    /// server's, or one the playhead has already passed, is not trusted.
    nonisolated static func settledDuration(
        stream: Double, server: Double, position: Double, current: Double
    ) -> Double {
        guard stream.isFinite, stream > 0 else { return current }
        guard server > 0 else {
            // Nothing to check against: take the stream's word, unless
            // playback has already run past it.
            return stream + 1 < position ? max(current, position) : stream
        }
        if stream + 1 < position { return server }
        return abs(stream - server) <= max(5, server * 0.1) ? stream : server
    }

    private func tick(_ time: CMTime) {
        guard isActive, let avItem = currentPrepared?.avItem, player.currentItem === avItem else { return }
        position = time.seconds.isFinite ? max(0, time.seconds) : 0
        // Played, not jumped to: a seek moves the clock further than one tick.
        if let last = lastTickPosition, isPlaying {
            let step = position - last
            if step > 0, step < 2 { heardSeconds += step }
        }
        lastTickPosition = position
        duration = Self.settledDuration(
            stream: avItem.duration.seconds, server: currentEntry?.item.runtimeSeconds ?? 0,
            position: position, current: duration)
        let now = Date()
        // Only when the lock screen's own clock has gone wrong — a seek, a
        // stall, a duration that settled late. It used to be re-posted once a
        // second, a cross-process write from the main actor, to say what the
        // system had already worked out. Pauses, speed and track changes post
        // the whole card themselves (see `updateNowPlaying`).
        let rate = nowPlayingRate
        let isStale: Bool = {
            guard let anchor = nowPlayingAnchor else { return true }
            let expected = anchor.position + rate * now.timeIntervalSince(anchor.at)
            return abs(expected - position) > 1.5 || abs(anchor.duration - duration) > 1
        }()
        if isStale {
            nowPlayingAnchor = (position, now, duration)
            updateNowPlayingElapsed()
        }
        if now.timeIntervalSince(lastReportAt) >= Self.reportInterval {
            lastReportAt = now
            Task { await reportNow() }
        }
    }

    // MARK: - Reporting

    private func report(paused: Bool, position override: Double? = nil) -> PlaybackReport {
        PlaybackReport(
            itemId: currentPrepared?.item.Id ?? current?.Id ?? "",
            mediaSourceId: currentPrepared?.source?.mediaSourceId,
            playSessionId: currentPrepared?.source?.playSessionId,
            positionSeconds: override ?? position,
            isPaused: paused,
            isTranscode: isTranscoding,
            rate: speed,
            volume: 1
        )
    }

    /// The stopped report for what is playing now, or nil when nothing is
    /// owed — a local file, or nothing at all.
    ///
    /// A downloaded file is reported too, the same as a streamed one: the
    /// server is what keeps play counts and "recently played", and a song
    /// heard from the device's own copy was still heard. The record on disk
    /// is told as well, which is what carries an audiobook's position across
    /// a stretch with no server — see `OfflineProgress`.
    ///
    /// `notingLocally` is false when the account has already been replaced
    /// (a stop with `accountGone`): the record is the next account's to
    /// write on by then, and where this one left a book would be filed as
    /// the next one's.
    private func closingReport(position override: Double? = nil, notingLocally: Bool = true) -> PlaybackReport? {
        // The track being closed, not whatever `currentIndex` was moved to
        // before this was called: a jump in the queue used to report the
        // song jumped *to* as stopped at the old one's position.
        guard let item = currentPrepared?.item else { return nil }
        if isLocal, notingLocally {
            #if !os(tvOS)
            // Position matters for a book; a song counts as played only once
            // it got most of the way — the same 92% the record itself uses.
            let at = override ?? position
            let heard = duration > 0 && at / duration > 0.92
            DownloadManager.shared.noteProgress(
                itemId: item.Id, positionSeconds: item.isAudiobook ? at : 0,
                played: item.isAudiobook || !heard ? nil : true
            )
            #endif
        }
        return report(paused: true, position: override)
    }

    private func reportNow() async {
        guard isActive, current != nil else { return }
        if isLocal {
            #if !os(tvOS)
            if let item = current, item.isAudiobook {
                DownloadManager.shared.noteProgress(itemId: item.Id, positionSeconds: position)
            }
            #endif
            // With no server in reach the report simply fails; the record
            // above is what survives that.
            guard !client.isOffline else { return }
        }
        lastReportAt = Date()
        await client.reportPlaybackProgress(report(paused: !isPlaying))
    }

    // MARK: - Audio session

    private func activateSession() {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? session.setActive(true)
        #endif
    }

    private func observeAudioSession() {
        #if os(iOS) || os(tvOS)
        let centre = NotificationCenter.default
        centre.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let options = (info[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                switch type {
                case .began:
                    // Judged by intent, not `isPlaying`, which the player's
                    // own pause may already have cleared.
                    self.interruptedWhilePlaying = !self.userPaused && !self.reachedEndOfQueue
                        && self.currentPrepared != nil
                    self.isPlaying = false
                    self.updateNowPlaying()
                case .ended:
                    let wasPlaying = self.interruptedWhilePlaying
                    self.interruptedWhilePlaying = false
                    if options.contains(.shouldResume), wasPlaying, !self.userPaused { self.resume() }
                @unknown default:
                    break
                }
            }
        }
        centre.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .oldDeviceUnavailable else { return }
            // Headphones pulled out: the speaker must not take over mid-song.
            Task { @MainActor [weak self] in
                guard let self, self.isActive, self.isPlaying else { return }
                self.pause()
            }
        }
        #endif
    }

    /// ReplayGain, as the server measured it, applied as a plain level. Only
    /// ever turns a track *down*: a positive gain would need headroom this
    /// player doesn't have.
    private func applyGain(for item: BaseItem?) {
        guard prefs.normalizeVolume, let gain = item?.NormalizationGain, gain < 0 else {
            player.volume = 1
            return
        }
        player.volume = Float(max(0.2, pow(10, gain / 20)))
    }

    // MARK: - The lock screen

    private func updateNowPlaying() {
        guard isActive, let item = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: nowPlayingRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        let artist = item.artistLine
        if !artist.isEmpty { info[MPMediaItemPropertyArtist] = artist }
        if let album = item.Album, !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let i = currentIndex {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = i
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        }
        if let chapter = currentChapter?.Name, !chapter.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = chapter
        }
        if let existing = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork],
           artworkFor == artworkURL {
            info[MPMediaItemPropertyArtwork] = existing
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        lastNowPlayingRate = nowPlayingRate
        nowPlayingAnchor = (position, Date(), duration)
        if artworkFor != artworkURL {
            artworkFor = artworkURL
            loadArtwork(artworkURL)
        }
        NowPlaying.shared.refreshCommandAvailability()
    }

    private func updateNowPlayingElapsed() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else {
            updateNowPlaying()
            return
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = nowPlayingRate
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// The rate the lock screen, CarPlay and a watch run their clocks at.
    /// Nothing while the stream is stalled: a buffering player still says
    /// "playing", and posted at full speed the system's clock ran on through
    /// the stall and then jumped back when the next tick corrected it.
    private var nowPlayingRate: Double { isPlaying && !isBuffering ? speed : 0 }

    private func updateNowPlayingRateIfChanged() {
        let rate = nowPlayingRate
        guard rate != lastNowPlayingRate else { return }
        updateNowPlaying()
    }

    private func loadArtwork(_ url: URL?) {
        artworkTask?.cancel()
        guard let url else { return }
        artworkTask = Task {
            guard let image = await ImageLoader.shared.load(url), !Task.isCancelled, artworkFor == url else { return }
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = artwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    private func clearNowPlaying() {
        artworkTask?.cancel()
        artworkFor = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }
}

// MARK: - Artwork

/// Where a song's, an album's or an artist's picture comes from.
///
/// A song usually has no picture of its own: its cover is the album's, and
/// the server says so by putting the album's tag on the song rather than by
/// giving the song a tag. `Artwork.url` would ask for the song's own image and
/// get a 404.
enum MusicArt {
    static func url(_ item: BaseItem, width: Int = 400) -> URL? {
        // A downloaded song carries its cover as a file on this device — see
        // `DownloadRecord.asItem` — and that wins over anything the server
        // could be asked for, which offline is nothing.
        if let raw = item.ExternalLogoURL, let local = URL(string: raw) { return local }
        if let own = item.ImageTags?["Primary"], !own.isEmpty {
            return Artwork.url(item, type: "Primary", width: width)
        }
        // A song's cover is its album's; so is a station seed's that was
        // built from a song — see `ListenNowView.stations`.
        if let albumId = item.AlbumId, let tag = item.AlbumPrimaryImageTag, !tag.isEmpty,
           let server = Preferences.shared.session?.server {
            let q = [
                URLQueryItem(name: "maxWidth", value: String(width)),
                URLQueryItem(name: "tag", value: tag),
                URLQueryItem(name: "quality", value: "90"),
            ]
            return URL(string: "\(server)/Items/\(JellyfinClient.pathId(albumId))/Images/Primary?\(JellyfinClient.encode(q))")
        }
        if item.isSong || item.isAudiobook { return nil }
        return Artwork.url(item, type: "Primary", width: width)
    }

    static func hash(_ item: BaseItem) -> String? {
        if let tag = item.ImageTags?["Primary"] ?? item.AlbumPrimaryImageTag,
           let hash = item.ImageBlurHashes?["Primary"]?[tag], hash.count > 5 {
            return hash
        }
        return nil
    }

    /// An artist's wide picture, for the top of their page.
    static func backdrop(_ item: BaseItem, width: Int = 1200) -> URL? {
        Artwork.url(item, type: "Backdrop", width: width)
    }
}
