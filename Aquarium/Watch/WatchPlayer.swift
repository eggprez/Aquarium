//  The watch's player: a queue of songs or one book, and the thing that
//  plays them.
//
//  A cut-down cousin of the phone's `MusicPlayer`. The next downloaded song
//  is lined up behind the one playing (`lineUpNext`), so the sound never
//  stops between them: with the wrist down, watchOS suspends the app the
//  moment it does. Anything else is opened by hand at the end of each item.
//  The lock-screen card and the crown's transport are wired to the same
//  controls the screen has. A downloaded item plays from its file; anything
//  else is streamed.
//
//  Listening is written two ways. The record on the watch is told where a
//  book was left, so it opens there with no network. And `WatchSyncQueue` is
//  given an event for the server — a position for a book, a play for a song
//  heard to its end — which goes by way of the phone when it is in reach.

import AVFoundation
import Combine
import Foundation
import MediaPlayer
import Observation
import WidgetKit
import os

@MainActor
@Observable
final class WatchPlayer: NSObject {
    static let shared = WatchPlayer()

    nonisolated static let log = Logger(subsystem: "scottai.FellyJin.watchkitapp", category: "player")

    struct Entry: Identifiable, Hashable, Sendable {
        let id: UUID
        var item: BaseItem
        init(_ item: BaseItem) { id = UUID(); self.item = item }
        static func == (a: Entry, b: Entry) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    // MARK: State

    private(set) var queue: [Entry] = []
    private(set) var currentIndex: Int?
    private(set) var isActive = false
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var errorMessage: String?
    private(set) var isLocal = false
    private(set) var isTranscoding = false
    private(set) var queueTitle: String?
    private(set) var chapters: [ChapterInfo] = []
    private(set) var isShuffled = false
    /// Bumped by every `play`, so the shell can bring the player page up.
    private(set) var playRequests = 0

    /// Playback rate. Kept at 1 for music and remembered for books.
    var speed: Double = 1 {
        didSet {
            guard speed != oldValue else { return }
            if isPlaying { player.rate = Float(speed) }
            if current?.isAudiobook == true { UserDefaults.standard.set(speed, forKey: "watch_book_speed") }
            updateNowPlaying()
        }
    }
    static let speeds: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2]

    var current: BaseItem? { currentEntry?.item }
    var currentEntry: Entry? {
        guard let i = currentIndex, queue.indices.contains(i) else { return nil }
        return queue[i]
    }
    var hasNext: Bool { (currentIndex ?? 0) + 1 < queue.count }
    var hasPrevious: Bool { (currentIndex ?? 0) > 0 || position > 3 }
    var upNextCount: Int { max(0, queue.count - ((currentIndex ?? -1) + 1)) }

    var currentChapter: ChapterInfo? {
        chapters.last { $0.startSeconds <= position + 0.5 }
    }

    // MARK: Internals

    let player = AVQueuePlayer()
    /// The next song's file, already in the player behind the current one.
    private(set) var linedUp: (entry: Entry, item: AVPlayerItem)?
    /// How long before the end the next song is lined up.
    static let lineUpLead: Double = 30
    private var stream: WatchStream?
    private var generation = 0
    private var timeObserver: Any?
    private var observers: Set<AnyCancellable> = []
    private var endObserver: NSObjectProtocol?
    private var lastReportAt = Date.distantPast
    private var lastLocalNoteAt = Date.distantPast
    private var lastEventAt = Date.distantPast
    private var artworkTask: Task<Void, Never>?
    private var artworkFor: URL?
    private var snapshotTask: Task<Void, Never>?
    private var userPaused = false
    /// Whether a skip should leave the next item paused: the listener paused
    /// this one, or the system did. One still opening, or one that failed, is
    /// not paused.
    private var staysPausedOnSkip: Bool {
        userPaused || (player.currentItem != nil && !isPlaying && !isBuffering && errorMessage == nil)
    }
    private var startedReport = false
    /// The item this play has already been counted as heard for — see `note`.
    private var countedPlay: String?
    /// Whether `position` is where the item really is: false from opening
    /// until the seek to the resume point has landed. Until then nothing is
    /// written down — a pause while the route picker is up would otherwise
    /// save a book's place as 0:00.
    private var positionKnown = false

    // Holding on to a stream — see `recoverStream`.
    /// Times this item's stream has been opened again since it last played
    /// steadily.
    private(set) var streamRecoveries = 0
    private var lastRecoveryAt = Date.distantPast
    private var recoveryTask: Task<Void, Never>?
    private var stallTask: Task<Void, Never>?
    private var failObserver: NSObjectProtocol?
    /// Where the open in hand was asked to start, for opening it again
    /// before the seek has landed.
    private var openingAt: Double?
    /// How long a stream may sit waiting for data before it is opened again.
    static let stallPatience: TimeInterval = 30

    private var client: JellyfinClient { .shared }
    private var downloads: WatchDownloads { .shared }

    private override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        player.publisher(for: \.timeControlStatus)
            .sink { [weak self] status in
                Task { @MainActor [weak self] in self?.timeControlChanged(status) }
            }
            .store(in: &observers)
        wireRemoteCommands()
        observeInterruptions()
    }

    // MARK: - Starting

    /// Play these, from `index`, replacing the queue. `position` opens the
    /// first at a point — a chapter — instead of where it was left.
    func play(_ items: [BaseItem], startingAt index: Int = 0, shuffle: Bool = false, title: String? = nil, at position: Double? = nil) {
        let playable = items.filter(\.isAudio)
        guard !playable.isEmpty else { return }
        var entries = playable.map(Entry.init)
        var start = min(max(0, index), entries.count - 1)
        isShuffled = false
        if shuffle {
            let chosen = entries.remove(at: start)
            entries.shuffle()
            entries.insert(chosen, at: 0)
            start = 0
            isShuffled = true
        }
        closeCurrent(finished: false)
        queue = entries
        currentIndex = start
        queueTitle = title
        playRequests &+= 1
        startCurrent(startAt: position)
    }

    func playLater(_ items: [BaseItem]) {
        let entries = items.filter(\.isAudio).map(Entry.init)
        guard !entries.isEmpty else { return }
        if !isActive { return play(items) }
        queue.append(contentsOf: entries)
    }

    func skip(to entry: Entry) {
        guard let i = queue.firstIndex(of: entry) else { return }
        closeCurrent(finished: false)
        currentIndex = i
        startCurrent()
    }

    // MARK: - Transport

    func togglePlayPause() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        userPaused = true
        player.pause()
        isPlaying = false
        note(finished: false)
        updateNowPlaying()
        Task { await reportLive(started: false) }
    }

    func resume() {
        guard isActive else { return }
        userPaused = false
        // A stream left paused long enough is dead by the time it is wanted
        // again: the server ends the transcode and the connection goes.
        // Opened again where it stood, not played into a failed item.
        if stream != nil || errorMessage != nil, !currentIsOnWatch,
           player.currentItem == nil || player.currentItem?.status == .failed || errorMessage != nil {
            streamRecoveries = 0
            startCurrent(startAt: positionKnown ? position : openingAt, recovering: true)
            return
        }
        Task {
            guard await activateSession() else { return }
            player.playImmediately(atRate: Float(speed))
            isPlaying = true
            updateNowPlaying()
            // Skipped to while paused: the server hears it start now.
            if positionKnown, !startedReport { await reportLive(started: true) }
        }
    }

    func seek(to seconds: Double) {
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        position = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    func seek(by delta: Double) { seek(to: position + delta) }

    func skipNext() {
        guard let i = currentIndex else { return }
        guard i + 1 < queue.count else {
            // The end of the queue: stop where we are.
            stop()
            return
        }
        let paused = staysPausedOnSkip
        closeCurrent(finished: false)
        currentIndex = i + 1
        startCurrent(paused: paused)
    }

    func skipPrevious() {
        guard let i = currentIndex else { return }
        if position > 3 || i == 0 {
            seek(to: 0)
            return
        }
        let paused = staysPausedOnSkip
        closeCurrent(finished: false)
        currentIndex = i - 1
        startCurrent(paused: paused)
    }

    func skipChapter(_ direction: Int) {
        guard !chapters.isEmpty else { return seek(by: direction > 0 ? 30 : -15) }
        if direction > 0 {
            if let next = chapters.first(where: { $0.startSeconds > position + 1 }) { seek(to: next.startSeconds) } else { skipNext() }
        } else {
            let current = currentChapter
            if let current, position - current.startSeconds > 3 {
                seek(to: current.startSeconds)
            } else if let current, let i = chapters.firstIndex(of: current), i > 0 {
                seek(to: chapters[i - 1].startSeconds)
            } else {
                seek(to: 0)
            }
        }
    }

    /// One speed up or down. Up from the fastest goes round to the slowest,
    /// as the phone remote's button does; down stops at the slowest.
    func stepSpeed(_ direction: Int) {
        let i = Self.speeds.firstIndex(of: speed) ?? 1
        let up = i + direction
        let next = up >= Self.speeds.count ? 0 : max(0, up)
        speed = Self.speeds[next]
    }

    func stop() {
        closeCurrent(finished: false)
        generation &+= 1
        recoveryTask?.cancel()
        stallTask?.cancel()
        stallTask = nil
        streamRecoveries = 0
        player.pause()
        emptyPlayer()
        teardownItemObservers()
        queue = []
        currentIndex = nil
        isActive = false
        isPlaying = false
        isBuffering = false
        position = 0
        duration = 0
        chapters = []
        stream = nil
        clearNowPlaying()
        writeSnapshot()
    }

    // MARK: - Opening

    /// `paused` brings the item up ready but silent, until Play is pressed.
    private func startCurrent(startAt: Double? = nil, recovering: Bool = false, paused: Bool = false) {
        guard let entry = currentEntry else { return stop() }
        userPaused = paused
        generation &+= 1
        let mine = generation
        recoveryTask?.cancel()
        stallTask?.cancel()
        stallTask = nil
        openingAt = startAt
        let counted = countedPlay
        if !recovering { streamRecoveries = 0 }
        // The first of the minute's notes a minute from now, not at the first
        // tick, when there is nothing yet to say.
        lastEventAt = Date()
        player.pause()
        emptyPlayer()
        teardownItemObservers()
        let old = stream
        stream = nil
        startedReport = false
        // The same play, opened again: what it was already counted for stands.
        countedPlay = recovering ? counted : nil
        positionKnown = false

        WatchLog.note("player", "opening \(entry.item.Id) \"\(entry.item.title)\" \(entry.item.isAudiobook ? "book" : "song") at \(Int(startAt ?? 0))s, queue \(queue.count), \(WatchLog.memory)")
        isActive = true
        isBuffering = true
        isPlaying = false
        errorMessage = nil
        position = startAt ?? 0
        duration = entry.item.runtimeSeconds
        chapters = entry.item.Chapters ?? downloads.record(for: entry.item.Id)?.chapters ?? []
        speed = entry.item.isAudiobook ? (UserDefaults.standard.object(forKey: "watch_book_speed") as? Double ?? 1) : 1
        updateNowPlaying()
        writeSnapshot()

        if let old, old.isTranscode { Task { await client.stopTranscode(playSessionId: old.playSessionId) } }

        Task {
            // Paused, nothing is about to sound: `resume` activates, and asks
            // for a route if there is none, when Play is pressed.
            var activated = paused
            if !paused { activated = await activateSession() }
            guard activated else {
                guard generation == mine else { return }
                WatchLog.error("player", "no audio session: nowhere to play, or refused")
                errorMessage = "Choose where to play, then try again"
                isBuffering = false
                return
            }
            let avItem: AVPlayerItem
            if let record = downloads.record(for: entry.item.Id), let url = downloads.mediaURL(for: record) {
                avItem = AVPlayerItem(url: url)
                isLocal = true
                isTranscoding = false
            } else {
                do {
                    let src = try await client.stream(for: entry.item)
                    guard generation == mine else {
                        if src.isTranscode { await client.stopTranscode(playSessionId: src.playSessionId) }
                        return
                    }
                    // A direct file is let in by its header. A transcode has
                    // none and carries the token in its address instead,
                    // which a server's logs can see — the deliberate
                    // trade-off described at `JellyfinClient.authorized`.
                    let asset = AVURLAsset(url: src.url, options: src.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": src.headers])
                    avItem = AVPlayerItem(asset: asset)
                    avItem.preferredForwardBufferDuration = 20
                    stream = src
                    isLocal = false
                    isTranscoding = src.isTranscode
                } catch {
                    guard generation == mine else { return }
                    failedToOpen(error)
                    return
                }
            }
            guard generation == mine else { return }
            // A book opens where it was last left anywhere: the server is
            // asked first, briefly, and the record takes its word unless
            // the watch has newer listening of its own.
            var opening = entry.item
            if startAt == nil, opening.isAudiobook,
               let fresh = await WatchActions.refreshBookPositions(ids: [opening.Id], timeout: .seconds(2.5)).first {
                guard generation == mine else { return }
                opening.UserData = fresh.UserData
            }
            let resumeAt = resumePoint(for: opening, explicit: startAt)
            install(avItem, startAt: resumeAt)
            // A book's chapters come with the full item; a list row hasn't got them.
            if entry.item.isAudiobook, chapters.isEmpty, !client.isOffline, let full = try? await client.item(entry.item.Id) {
                guard generation == mine else { return }
                chapters = full.Chapters ?? []
                if let i = currentIndex, queue.indices.contains(i) { queue[i].item = full }
            }
        }
    }

    /// A book with a record opens from the record: it has the watch's own
    /// listening, and the server's whenever that is newer, brought in just
    /// before. The item handed in may be a list row loaded an hour ago.
    func resumePoint(for item: BaseItem, explicit: Double?) -> Double {
        if let explicit { return max(0, explicit) }
        guard item.isAudiobook else { return 0 }
        if let record = downloads.record(for: item.Id) { return record.resumeSeconds }
        let ticks = item.userData.positionTicks
        guard ticks > 0, !item.userData.played, let total = item.RunTimeTicks, total > 0 else { return 0 }
        return BookProgress.isFinished(positionTicks: ticks, runTimeTicks: total) ? 0 : Double(ticks) / 10_000_000
    }

    /// Put the item in and start it once it is at `startAt`. Playing before
    /// the seek lands plays a moment of the top, and reports it as where
    /// the book is.
    private func install(_ avItem: AVPlayerItem, startAt: Double) {
        emptyPlayer()
        player.insert(avItem, after: nil)
        installItemObservers(on: avItem)
        position = max(0, startAt)
        // Paused before it opened, or while it was opening.
        isPlaying = !userPaused
        updateNowPlaying()
        let mine = generation
        guard startAt > 0.5 else { return begin(mine) }
        // A seek that says when it's done throws if the item isn't ready.
        Task {
            while avItem.status == .unknown {
                guard generation == mine else { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard generation == mine, avItem.status == .readyToPlay else { return }
            _ = await player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            begin(mine)
        }
    }

    private func begin(_ mine: Int) {
        guard generation == mine else { return }
        positionKnown = true
        guard !userPaused else {
            isBuffering = false
            return
        }
        player.playImmediately(atRate: Float(speed))
        Task { await reportLive(started: true) }
    }

    private func emptyPlayer() {
        linedUp = nil
        player.removeAllItems()
    }

    // MARK: - From one downloaded song into the next

    /// Put the next song's file in the player behind this one, near the end.
    /// Opened only once this one had ended, the next song left a silence, and
    /// with the wrist down the watch suspended the app in it: the next song
    /// was up but silent until Play was pressed. Only a song on the watch: a
    /// stream has to be asked for, and a book opens at its own place.
    private func lineUpNext() {
        guard linedUp == nil, let i = currentIndex, queue.indices.contains(i + 1),
              let playing = player.currentItem, playing.status == .readyToPlay,
              current?.isAudiobook == false, duration > 0, duration - position <= Self.lineUpLead else { return }
        let next = queue[i + 1]
        guard !next.item.isAudiobook, let record = downloads.record(for: next.item.Id),
              let url = downloads.mediaURL(for: record) else { return }
        let item = AVPlayerItem(url: url)
        guard player.canInsert(item, after: playing) else { return }
        player.insert(item, after: playing)
        linedUp = (next, item)
    }

    /// The song lined up is playing, or about to: make it the current one
    /// without touching the player. False when there is none to go into.
    private func goIntoLinedUp() -> Bool {
        guard let next = linedUp, let i = currentIndex, queue.indices.contains(i + 1),
              queue[i + 1] == next.entry, next.item.status != .failed, !userPaused else { return false }
        linedUp = nil
        currentIndex = i + 1
        generation &+= 1
        recoveryTask?.cancel()
        stallTask?.cancel()
        stallTask = nil
        streamRecoveries = 0
        openingAt = nil
        lastEventAt = Date()
        teardownItemObservers()
        let old = stream
        stream = nil
        startedReport = false
        countedPlay = nil
        let item = next.entry.item
        WatchLog.note("player", "straight into \(item.Id) \"\(item.title)\" song, queue \(queue.count), \(WatchLog.memory)")
        isLocal = true
        isTranscoding = false
        isBuffering = false
        isPlaying = true
        errorMessage = nil
        position = 0
        positionKnown = true
        duration = item.runtimeSeconds
        chapters = []
        installItemObservers(on: next.item)
        updateNowPlaying()
        writeSnapshot()
        if let old, old.isTranscode { Task { await client.stopTranscode(playSessionId: old.playSessionId) } }
        return true
    }

    private func failedToOpen(_ error: Error) {
        // Nothing plays on behind a song that failed.
        if let linedUp { player.remove(linedUp.item) }
        linedUp = nil
        if fileWontPlay(error) { return }
        if recoverStream(after: error) { return }
        isBuffering = false
        isPlaying = false
        if case APIError.offline = error, !currentIsOnWatch {
            // Lists may be coming through the phone; a stream can't.
            errorMessage = client.viaPhone
                ? "The watch can't reach the server by itself right now. Download this to play it here."
                : "Can't reach the server. What is on the watch still plays."
        } else {
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
        WatchLog.error("player", "open failed: \(self.errorMessage ?? "")")
        updateNowPlaying()
    }

    // MARK: - A download that won't play

    /// The file on the watch wouldn't open, or stopped part-way: a
    /// download that came down wrong, or was damaged since. It goes, and is
    /// fetched again (`WatchDownloads.wontPlay`); meanwhile this plays from
    /// the server when the watch can reach it, and otherwise says what is
    /// happening, in place of AVFoundation's "Cannot Open". True when this
    /// was a file on the watch and has been dealt with.
    private func fileWontPlay(_ error: Error) -> Bool {
        guard isLocal, let item = current, currentIsOnWatch else { return false }
        let again = downloads.wontPlay(item.Id, why: error.localizedDescription)
        isLocal = false
        if client.isSignedIn, !client.isOffline, isActive, !userPaused {
            // No longer on the watch, so this opens it from the server.
            WatchLog.note("player", "\(item.Id) wouldn't play from the watch: playing it from the server")
            startCurrent(startAt: positionKnown ? position : openingAt)
            return true
        }
        isBuffering = false
        isPlaying = false
        errorMessage = Self.wontPlayMessage(fetchingAgain: again)
        WatchLog.error("player", "open failed: \(self.errorMessage ?? "")")
        updateNowPlaying()
        return true
    }

    /// What is said when a download wouldn't play and the server can't be
    /// reached to play it from.
    nonisolated static func wontPlayMessage(fetchingAgain: Bool) -> String {
        fetchingAgain
            ? "This download wouldn't play. It has been removed and is being downloaded again."
            : "This won't play from the watch. It has been removed; try downloading it again later."
    }

    // MARK: - Holding on to a stream

    /// Whether what is current plays from a file on the watch.
    private var currentIsOnWatch: Bool {
        guard let id = current?.Id, let record = downloads.record(for: id) else { return false }
        return downloads.mediaURL(for: record) != nil
    }

    /// The wait before opening a stream again for the `n`th time, or nil
    /// when it has been tried enough.
    nonisolated static func recoveryDelay(_ n: Int) -> TimeInterval? {
        switch n {
        case 1: 1
        case 2: 3
        case 3: 8
        default: nil
        }
    }

    /// Whether opening again could help: not when the server said no.
    nonisolated static func canRecover(from error: Error?) -> Bool {
        switch error as? APIError {
        case .auth, .notConfigured: false
        case .server(let status, _): status >= 500
        default: true
        }
    }

    /// A stream failed to open, failed part-way, or sat waiting for data
    /// past its patience. Opened again where it stood, a few times with a
    /// growing wait: a watch changes networks under a stream, and the same
    /// request a moment later, on new connections, usually works. True when
    /// another try is on its way.
    @discardableResult
    private func recoverStream(after error: Error?) -> Bool {
        guard isActive, !userPaused, current != nil, !currentIsOnWatch, Self.canRecover(from: error),
              let delay = Self.recoveryDelay(streamRecoveries + 1) else { return false }
        streamRecoveries += 1
        lastRecoveryAt = Date()
        let at = positionKnown ? position : openingAt
        WatchLog.note("player", "stream trouble (\(error?.localizedDescription ?? "stalled")): opening again in \(Int(delay))s, try \(streamRecoveries), at \(Int(at ?? 0))s")
        isBuffering = true
        errorMessage = nil
        client.resetConnections()
        let mine = generation
        recoveryTask?.cancel()
        recoveryTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, generation == mine, isActive, !userPaused else { return }
            startCurrent(startAt: at, recovering: true)
        }
        return true
    }

    /// A stream waiting for data: looked at again after its patience.
    private func watchStall() {
        guard stream != nil, stallTask == nil else { return }
        let mine = generation
        stallTask = Task {
            try? await Task.sleep(for: .seconds(Self.stallPatience))
            guard !Task.isCancelled, generation == mine else { return }
            stallTask = nil
            guard isBuffering, !userPaused, player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
            recoverStream(after: nil)
        }
    }

    // MARK: - Following the player

    private func installItemObservers(on avItem: AVPlayerItem) {
        let mine = generation
        avItem.publisher(for: \.status)
            .sink { [weak self] status in
                Task { @MainActor [weak self] in
                    // By generation, as below: the player drops a lined-up
                    // song that fails, and it would go unsaid.
                    guard let self, self.generation == mine else { return }
                    if status == .failed {
                        self.failedToOpen(avItem.error ?? APIError.message("This couldn't be played"))
                    } else if status == .readyToPlay {
                        let d = avItem.duration.seconds
                        if d.isFinite, d > 0 { self.duration = d }
                    }
                }
            }
            .store(in: &observers)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: avItem, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == mine else { return }
                self.itemEnded()
            }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: avItem, queue: .main
        ) { [weak self] note in
            let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                // By generation: with a song lined up, the player may have
                // moved on to it already.
                guard let self, self.generation == mine else { return }
                self.failedToOpen(APIError.message(message ?? "This stopped part-way"))
            }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                // Not the last song's clock, read as the next one's.
                guard let self, self.generation == mine, self.player.currentItem === avItem else { return }
                self.tick(time.seconds)
            }
        }
    }

    private func teardownItemObservers() {
        observers.removeAll()
        // The player's own status stream stays.
        player.publisher(for: \.timeControlStatus)
            .sink { [weak self] status in
                Task { @MainActor [weak self] in self?.timeControlChanged(status) }
            }
            .store(in: &observers)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        guard isActive else { return }
        switch status {
        case .playing:
            isBuffering = false
            isPlaying = true
            stallTask?.cancel()
            stallTask = nil
        case .waitingToPlayAtSpecifiedRate:
            isBuffering = true
            watchStall()
        case .paused:
            isBuffering = false
            if !userPaused, player.currentItem != nil, player.currentItem?.status == .readyToPlay {
                // Paused by the system — headphones off, a route gone.
                isPlaying = false
            }
        @unknown default:
            break
        }
        updateNowPlayingRate()
    }

    func tick(_ seconds: Double) {
        guard isActive, positionKnown, seconds.isFinite else { return }
        position = seconds
        lineUpNext()
        let now = Date()
        // A minute of steady playing since the last trouble: the next
        // trouble starts its count again.
        if streamRecoveries > 0, isPlaying, !isBuffering, now.timeIntervalSince(lastRecoveryAt) > 60 { streamRecoveries = 0 }
        if isPlaying, now.timeIntervalSince(lastReportAt) >= 10 {
            lastReportAt = now
            Task { await reportLive(started: false) }
        }
        if let item = current, item.isAudiobook, isPlaying {
            if now.timeIntervalSince(lastLocalNoteAt) >= 5 {
                lastLocalNoteAt = now
                downloads.noteProgress(itemId: item.Id, positionSeconds: seconds)
                writeSnapshot()
            }
            if now.timeIntervalSince(lastEventAt) >= 60 {
                lastEventAt = now
                // A stream has its live session telling the server as it goes.
                // Sent as well, this goes through as a stopped report, which
                // ends that session and looks like one stop after another.
                if stream == nil { note(finished: false, periodic: true) }
            }
        }
    }

    private func itemEnded() {
        guard isActive else { return }
        closeCurrent(finished: true)
        if goIntoLinedUp() { return }
        if let i = currentIndex, i + 1 < queue.count {
            currentIndex = i + 1
            startCurrent()
        } else {
            stop()
        }
    }

    // MARK: - Telling

    /// The item on its way out: the record and the queue are told how far it
    /// got, and whether it counts as heard.
    private func closeCurrent(finished: Bool) {
        guard isActive, current != nil, positionKnown || finished else { return }
        note(finished: finished)
        if stream != nil {
            let s = stream
            let report = (current?.Id ?? "", Int64(position * 10_000_000))
            Task { [client] in
                _ = try? await client.reportStopped(itemId: report.0, positionTicks: report.1, mediaSourceId: s?.mediaSourceId, playSessionId: s?.playSessionId)
            }
        }
    }

    /// Where a book is now, for the server, while it plays on: the app
    /// going to the background may be the last chance.
    func checkpoint() {
        guard isActive, isPlaying, current?.isAudiobook == true else { return }
        note(finished: false, periodic: true)
    }

    /// One event for the server, and the local note. A song counts as heard
    /// when it played to its end or nearly. A book is a position until it is
    /// done by the server's own rule — under five minutes left — and the
    /// once-a-minute note is only ever a position: the server makes a
    /// position that close to the end "played" by itself.
    ///
    /// Counted once per play. A pause in the closing stretch — the last
    /// tenth of a song, a book's last five minutes — is already "heard", and
    /// the end arriving afterwards said so a second time: a played event is
    /// a play on the server's count, and the queue keeps every one of them,
    /// so the count went up by two.
    func note(finished: Bool, periodic: Bool = false) {
        guard let item = current, positionKnown || finished else { return }
        let total = duration > 0 ? duration : item.runtimeSeconds
        let at = finished ? total : position
        let ticks = Int64(max(0, at) * 10_000_000)
        let counted = countedPlay == item.Id
        if item.isAudiobook {
            let heard = finished || (!periodic && BookProgress.isFinished(position: at, duration: total))
            downloads.noteProgress(itemId: item.Id, positionSeconds: at, played: heard ? true : nil)
            if !(heard && counted) {
                WatchSyncQueue.shared.add(WatchProgressEvent(
                    itemId: item.Id, positionTicks: heard ? Int64(total * 10_000_000) : ticks,
                    played: heard, isAudiobook: true, streamed: stream != nil
                ))
            }
            if heard { countedPlay = item.Id }
        } else if finished || (total > 0 && at / total > 0.9) {
            downloads.noteProgress(itemId: item.Id, positionSeconds: 0, played: true)
            if !counted {
                WatchSyncQueue.shared.add(WatchProgressEvent(
                    itemId: item.Id, positionTicks: Int64(total * 10_000_000),
                    played: true, isAudiobook: false, streamed: stream != nil
                ))
            }
            countedPlay = item.Id
        }
        lastEventAt = Date()
        writeSnapshot()
    }

    /// The live session, for a stream: the server's dashboard, and the
    /// transcode kept alive.
    private func reportLive(started: Bool) async {
        guard let item = current, let stream else { return }
        if started { startedReport = true } else if !startedReport { return }
        await client.reportPlaying(
            started: started, itemId: item.Id, positionTicks: Int64(position * 10_000_000),
            paused: !isPlaying, stream: stream, rate: speed
        )
    }

    // MARK: - Audio session

    /// watchOS wants long-form audio activated with a route to play to, and
    /// asks the person to pick one when there isn't.
    private func activateSession() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            return try await session.activate(options: [])
        } catch {
            WatchLog.error("player", "audio session: \(error.localizedDescription)")
            return false
        }
    }

    private func observeInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                switch type {
                case .began:
                    self.isPlaying = false
                    self.updateNowPlaying()
                case .ended:
                    if options.contains(.shouldResume), !self.userPaused { self.resume() }
                @unknown default: break
                }
            }
        }
    }

    // MARK: - The lock screen and the crown

    private func wireRemoteCommands() {
        let centre = MPRemoteCommandCenter.shared()
        centre.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        centre.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        centre.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause(); return .success }
        centre.nextTrackCommand.addTarget { [weak self] _ in self?.skipNext(); return .success }
        centre.previousTrackCommand.addTarget { [weak self] _ in self?.skipPrevious(); return .success }
        centre.skipForwardCommand.preferredIntervals = [30]
        centre.skipBackwardCommand.preferredIntervals = [15]
        centre.skipForwardCommand.addTarget { [weak self] event in
            self?.seek(by: (event as? MPSkipIntervalCommandEvent)?.interval ?? 30); return .success
        }
        centre.skipBackwardCommand.addTarget { [weak self] event in
            self?.seek(by: -((event as? MPSkipIntervalCommandEvent)?.interval ?? 15)); return .success
        }
        centre.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: e.positionTime); return .success
        }
        centre.changePlaybackRateCommand.supportedPlaybackRates = Self.speeds.map { NSNumber(value: $0) }
        centre.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            self?.speed = Double(e.playbackRate); return .success
        }
        refreshCommands()
    }

    private func refreshCommands() {
        let centre = MPRemoteCommandCenter.shared()
        let book = current?.isAudiobook == true
        centre.nextTrackCommand.isEnabled = !book && hasNext
        centre.previousTrackCommand.isEnabled = !book
        centre.skipForwardCommand.isEnabled = book
        centre.skipBackwardCommand.isEnabled = book
        centre.changePlaybackRateCommand.isEnabled = book
    }

    private func updateNowPlaying() {
        guard isActive, let item = current else { return }
        refreshCommands()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: nowPlayingRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        let artist = item.artistLine
        if !artist.isEmpty { info[MPMediaItemPropertyArtist] = artist }
        if let album = item.Album, !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if let chapter = currentChapter?.Name, !chapter.isEmpty { info[MPMediaItemPropertyAlbumTitle] = chapter }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let i = currentIndex {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = i
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        }
        let art = artworkURL
        if let existing = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork], artworkFor == art {
            info[MPMediaItemPropertyArtwork] = existing
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        if artworkFor != art {
            artworkFor = art
            loadArtwork(art)
        }
    }

    /// The rate the system's clock runs at. Nothing during a stall: the
    /// player still says "playing" while it waits for data, and posted at
    /// full speed the clock ran on through the stall and then jumped back.
    private var nowPlayingRate: Double { isPlaying && !isBuffering ? speed : 0 }

    private func updateNowPlayingRate() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return updateNowPlaying() }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = nowPlayingRate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        writeSnapshot()
    }

    var artworkURL: URL? { current.flatMap { WatchImages.url(for: $0, width: 320) } }

    private func loadArtwork(_ url: URL?) {
        artworkTask?.cancel()
        guard let url else { return }
        artworkTask = Task {
            guard let image = await WatchImages.shared.load(url), !Task.isCancelled, artworkFor == url else { return }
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

    // MARK: - The Smart Stack

    /// What the widget shows: this, while something is up; the book most
    /// recently left otherwise. Written a moment after the last change.
    func writeSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            let snapshot: ListeningSnapshot?
            if isActive, let item = current {
                snapshot = ListeningSnapshot(
                    itemId: item.Id, title: item.title,
                    subtitle: item.isAudiobook ? (currentChapter?.Name ?? item.artistLine) : item.artistLine,
                    isAudiobook: item.isAudiobook, isPlaying: isPlaying,
                    position: position, duration: duration > 0 ? duration : item.runtimeSeconds
                )
            } else if let book = downloads.booksInProgress.first {
                snapshot = ListeningSnapshot(
                    itemId: book.itemId, title: book.name, subtitle: book.artist ?? "",
                    isAudiobook: true, isPlaying: false,
                    position: Double(book.positionTicks) / 10_000_000, duration: Double(book.runTimeTicks) / 10_000_000
                )
            } else {
                snapshot = nil
            }
            ListeningSnapshot.write(snapshot)
            guard Self.worthRedrawing(snapshot, over: snapshotShown) else { return }
            snapshotShown = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// The snapshot the Smart Stack was last asked to redraw for.
    private var snapshotShown: ListeningSnapshot?

    /// Whether a new snapshot changes what the card shows. A book notes its
    /// place every five seconds, and each note used to be a redraw of every
    /// widget — a watch's widget budget spent on moving a progress bar by a
    /// few pixels' worth of nothing. The file is still written each time, so
    /// whatever redraw comes next reads the latest place.
    static func worthRedrawing(_ new: ListeningSnapshot?, over old: ListeningSnapshot?) -> Bool {
        guard let new, let old else { return new != nil || old != nil }
        if new.itemId != old.itemId || new.title != old.title || new.subtitle != old.subtitle
            || new.isPlaying != old.isPlaying || new.isAudiobook != old.isAudiobook {
            return true
        }
        // The bar is all a position moves: a hundredth of the way, or a
        // minute, whichever is longer.
        return abs(new.position - old.position) >= max(60, new.duration / 100)
            || abs(new.duration - old.duration) >= 1
    }

    #if DEBUG
    // MARK: - Unit-test seams (DEBUG only)

    /// Unit tests only: the state `play` would reach once the item opened
    /// and its seek landed, without opening anything: a queue, the item at
    /// `index` current at `position`. `positionKnown: false` is the moment
    /// before the seek lands. `streamed` marks it as played from the server.
    func testLoad(_ items: [BaseItem], index: Int = 0, position: Double = 0, duration: Double? = nil,
                  playing: Bool = true, positionKnown: Bool = true, streamed: Bool = false) {
        generation &+= 1
        queue = items.map(Entry.init)
        currentIndex = items.isEmpty ? nil : min(max(0, index), items.count - 1)
        isActive = !items.isEmpty
        isPlaying = playing
        isBuffering = false
        errorMessage = nil
        self.position = position
        let item = currentIndex.map { items[$0] }
        self.duration = duration ?? item?.runtimeSeconds ?? 0
        chapters = item?.Chapters ?? []
        countedPlay = nil
        userPaused = !playing
        self.positionKnown = positionKnown
        stream = streamed ? WatchStream(url: URL(string: "http://stub.invalid/stream")!, headers: [:], isTranscode: false,
                                        mediaSourceId: "", playSessionId: "test") : nil
        lastLocalNoteAt = .distantPast
        lastEventAt = .distantPast
        lastReportAt = .distantPast
    }

    /// Unit tests only: the file being played from the watch failed, as
    /// the player item would report it.
    func testFailLocalFile(_ error: Error = APIError.message("Cannot Open")) {
        isLocal = true
        failedToOpen(error)
    }

    /// Unit tests only: as if nothing had ever played. Silent: nothing is
    /// noted or reported.
    func testReset() {
        generation &+= 1
        positionKnown = false
        isActive = false
        isLocal = false
        player.pause()
        emptyPlayer()
        queue = []
        currentIndex = nil
        isPlaying = false
        isBuffering = false
        position = 0
        duration = 0
        chapters = []
        stream = nil
        countedPlay = nil
        errorMessage = nil
        isShuffled = false
        queueTitle = nil
        speed = 1
    }
    #endif
}
