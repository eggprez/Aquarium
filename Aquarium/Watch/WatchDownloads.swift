//  What is kept on the watch, and how it gets there.
//
//  Every download is one AAC file at 128 kbps in its own folder, beside a
//  meta.json that is the record of it and an art.jpg for its cover. The
//  record is the only source of truth — the folder is what is read at launch
//  — which is what lets a transfer be picked up after the app was put away.
//
//  Transfers run on a background URLSession so a book keeps arriving with the
//  wrist down. The system wakes the app for the session's events through
//  `WatchDelegate`, and one transfer runs at a time: a watch's radio and a
//  server's encoder are both better at one thing than six.
//
//  A transcode has no length the server can promise, and a stream that ends
//  early looks exactly like one that finished. So every file that lands is
//  opened and its length compared with the item's: short by more than a few
//  percent and it is thrown away and asked for again, up to three times.
//
//  Nothing here is deleted without being asked. The phone can ask, through
//  `WatchLink`, and so can the person; nothing else can.

import AVFoundation
import Foundation
import Network
import Observation
import WatchKit
import os

// MARK: - The record

struct WatchRecord: Codable, Identifiable, Hashable, Sendable {
    enum Status: String, Codable, Sendable { case queued, downloading, complete, error }

    var itemId: String
    var name: String
    /// "Audio" or "AudioBook".
    var type: String
    var album: String?
    var albumId: String?
    var artist: String?
    var track: Int?
    var disc: Int?
    var year: Int?
    var runTimeTicks: Int64 = 0
    var imageTag: String?
    var albumImageTag: String?
    var fileName = "audio.m4a"
    var bytes: Int64 = 0
    var estimatedBytes: Int64 = 0
    var status: Status = .queued
    var errorMessage: String?
    /// Failed only because it didn't fit: tried again by the pump once
    /// there is room, which no other failure is.
    var lackedSpace = false
    var attempts = 0
    /// Why this is here: "book", "song", "album:<id>", "playlist:<id>". A
    /// group deleted takes its reason away; a record with none left goes.
    var reasons: Set<String> = []
    /// The server has given a place or a finish for this book at some time:
    /// a 0 from it after that is someone starting over, not its
    /// minimum-resume rule.
    var serverHasHeldPlace = false
    /// Put here by the mirror plan rather than a tap. Waits for Wi-Fi.
    var automatic = false
    /// Being fetched by the phone and handed over as a file, rather than
    /// by this watch's own radio. Set when the phone was asked, and moved
    /// on each time the phone shows it is still at it — progress, a piece
    /// arriving — so patience runs from the phone's last word, not the ask.
    var relayAskedAt: Date?
    var createdAt = Date()
    /// Listening, kept here so a book opens where it was left with no server.
    var positionTicks: Int64 = 0
    var played = false
    var lastPlayedAt: Date?
    /// Whether the server has heard everything noted here. Cleared by each
    /// note, set once the server has taken an event at least as new as it.
    var progressSynced = true
    /// When the listening here last moved, for weighing it against the
    /// server's last play.
    var localChangedAt: Date?
    var chapters: [ChapterInfo]?
    var overview: String?

    var id: String { itemId }
    var isAudiobook: Bool { type == "AudioBook" }

    init(item: BaseItem, reasons: Set<String>, automatic: Bool) {
        itemId = item.Id
        name = item.title
        type = item.kind == "AudioBook" ? "AudioBook" : "Audio"
        album = item.Album
        albumId = item.AlbumId
        artist = item.artistLine.isEmpty ? nil : item.artistLine
        track = item.IndexNumber
        disc = item.ParentIndexNumber
        year = item.ProductionYear
        runTimeTicks = item.RunTimeTicks ?? 0
        imageTag = item.ImageTags?["Primary"] ?? item.PrimaryImageTag
        albumImageTag = item.AlbumPrimaryImageTag
        estimatedBytes = JellyfinClient.estimatedBytes(for: item)
        self.reasons = reasons
        self.automatic = automatic
        positionTicks = item.userData.positionTicks
        played = item.userData.played
        serverHasHeldPlace = positionTicks > 0 || played
        chapters = item.Chapters
        overview = item.Overview
    }

    /// Key by key, so a field added later never empties the folder written
    /// by the build before.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(String.self, forKey: .itemId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "Audio"
        album = try c.decodeIfPresent(String.self, forKey: .album)
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        track = try c.decodeIfPresent(Int.self, forKey: .track)
        disc = try c.decodeIfPresent(Int.self, forKey: .disc)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        runTimeTicks = try c.decodeIfPresent(Int64.self, forKey: .runTimeTicks) ?? 0
        imageTag = try c.decodeIfPresent(String.self, forKey: .imageTag)
        albumImageTag = try c.decodeIfPresent(String.self, forKey: .albumImageTag)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? "audio.m4a"
        bytes = try c.decodeIfPresent(Int64.self, forKey: .bytes) ?? 0
        estimatedBytes = try c.decodeIfPresent(Int64.self, forKey: .estimatedBytes) ?? 0
        status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .queued
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        lackedSpace = try c.decodeIfPresent(Bool.self, forKey: .lackedSpace) ?? false
        attempts = try c.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        reasons = try c.decodeIfPresent(Set<String>.self, forKey: .reasons) ?? ["song"]
        serverHasHeldPlace = try c.decodeIfPresent(Bool.self, forKey: .serverHasHeldPlace) ?? false
        automatic = try c.decodeIfPresent(Bool.self, forKey: .automatic) ?? false
        relayAskedAt = try c.decodeIfPresent(Date.self, forKey: .relayAskedAt)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        positionTicks = try c.decodeIfPresent(Int64.self, forKey: .positionTicks) ?? 0
        played = try c.decodeIfPresent(Bool.self, forKey: .played) ?? false
        lastPlayedAt = try c.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        progressSynced = try c.decodeIfPresent(Bool.self, forKey: .progressSynced) ?? true
        localChangedAt = try c.decodeIfPresent(Date.self, forKey: .localChangedAt)
        chapters = try c.decodeIfPresent([ChapterInfo].self, forKey: .chapters)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
    }

    /// The record as an item, for the player and the rows: enough to play
    /// it, name it and find its cover, with no server behind any of it.
    var asItem: BaseItem {
        var item = BaseItem()
        item.Id = itemId
        item.Name = name
        item.type = type
        item.MediaType = "Audio"
        item.Album = album
        item.AlbumId = albumId
        item.AlbumArtist = artist
        if let artist, !artist.isEmpty { item.Artists = [artist] }
        item.IndexNumber = track
        item.ParentIndexNumber = disc
        item.RunTimeTicks = runTimeTicks
        item.ProductionYear = year
        item.Chapters = chapters
        item.Overview = overview
        if let imageTag { item.ImageTags = ["Primary": imageTag] }
        item.AlbumPrimaryImageTag = albumImageTag
        item.UserData = UserData(PlaybackPositionTicks: positionTicks, Played: played)
        let art = WatchDownloads.artFile(itemId)
        if FileManager.default.fileExists(atPath: art.path) { item.ExternalLogoURL = art.absoluteString }
        return item
    }

    /// Where a book opens: where it was left, or the top once it is done.
    var resumeSeconds: Double {
        if played { return 0 }
        if isAudiobook {
            if BookProgress.isFinished(positionTicks: positionTicks, runTimeTicks: runTimeTicks) { return 0 }
        } else if runTimeTicks > 0, Double(positionTicks) / Double(runTimeTicks) > 0.98 {
            return 0
        }
        return Double(positionTicks) / 10_000_000
    }

    var progressFraction: Double? {
        guard !played, runTimeTicks > 0, positionTicks > 0 else { return nil }
        return min(1, Double(positionTicks) / Double(runTimeTicks))
    }
}

/// A playlist as the watch keeps it: its name and its songs, in order.
struct WatchPlaylist: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var itemIds: [String]
    var automatic = false
    var imageTag: String?
}

// MARK: - The store

@MainActor
@Observable
final class WatchDownloads: NSObject {
    static let shared = WatchDownloads()

    nonisolated static let log = Logger(subsystem: "scottai.FellyJin.watchkitapp", category: "downloads")
    nonisolated static let sessionIdentifier = "scottai.FellyJin.watchkitapp.downloads"

    private(set) var records: [WatchRecord] = []
    private(set) var playlists: [WatchPlaylist] = []
    /// Bytes so far for the transfer running, by item.
    private(set) var liveBytes: [String: (received: Int64, expected: Int64)] = [:]
    private(set) var revision = 0
    /// The last mirror plan the phone sent.
    private(set) var plan = WatchMirrorPlan()
    private(set) var isOnWiFi = true
    private(set) var hasNetwork = true
    /// Whether the path monitor has spoken yet. Until it has, `isOnWiFi`
    /// is a guess, and a pump on the guess cancelled the phone's fetch at
    /// launch and started the watch's own over Bluetooth.
    private var pathKnown = false
    private(set) var mirrorNote: String?

    var onChange: (() -> Void)?

    private var byId: [String: Int] = [:]
    /// Task identifiers → item, kept across launches so a relaunch can tell
    /// which transfer the session's events are about. Behind a lock: the
    /// session's delegate asks from its own queue.
    @ObservationIgnored nonisolated private let taskMap = OSAllocatedUnfairLock(initialState: [Int: String]())
    /// Bytes last passed on for each transfer, so the session's stream of
    /// reports is thinned before it reaches the main thread.
    @ObservationIgnored nonisolated private let lastReported = OSAllocatedUnfairLock(initialState: [String: Int64]())
    /// Each item's meta.json generation, moved on by every write and every
    /// removal of its folder, which happen under this lock. A background
    /// write lands only if nothing has been written or removed for its item
    /// since it was scheduled: a cancel right after queueing used to lose the
    /// race to enqueue's detached write, leaving a meta.json that brought the
    /// cancelled item back at the next launch.
    private nonisolated static let metaGeneration = OSAllocatedUnfairLock(initialState: [String: Int]())
    private var tasks: [Int: String] {
        get { taskMap.withLock { $0 } }
        set { taskMap.withLock { $0 = newValue } }
    }
    private var active: String?
    private var mirrorTask: Task<Void, Never>?
    /// Kept playlists' songs, and the books in progress, as the phone last
    /// sent them.
    private var phoneLists: [String: WatchPlaylistContents] = [:]
    private var phoneBooks: [String: BaseItem] = [:]
    /// Items the phone gave up on, and when: fetched by this watch itself
    /// while it has a network, and asked of the phone again once that
    /// fails too, or after an hour.
    private var phoneGaveUp: [String: Date] = [:]
    private static let phoneGaveUpFor: TimeInterval = 60 * 60
    /// Items the phone has shown progress on since launch: asked for and
    /// under way, not merely asked for.
    private var phoneWorking: Set<String> = []
    /// Bumped when the plan changes, so a mirror pass still working from the
    /// old plan stops queueing, and its end doesn't clear the new one's task.
    private var mirrorGeneration = 0
    /// When each playlist was last matched to the server's, so a wrist
    /// raised every minute doesn't fetch every list every time.
    private var playlistSyncedAt: [String: Date] = [:]
    private static let playlistSyncInterval: TimeInterval = 10 * 60
    /// Playlists taken off here, and when. A plan the phone built before it
    /// heard still names them, and would put them straight back; the phone
    /// is given a while to catch up before its word counts again.
    private var droppedPlaylists: [String: Date] = [:]
    private static let dropGrace: TimeInterval = 10 * 60
    /// What each of the plan's wants comes to — see `WatchMirrorPlan.wants`
    /// — as the phone sent it or the server said, by the want's key. Kept
    /// on disk so a pass can check a want against the records with neither.
    private var wantContents: [String: WatchDownloadContents] = [:]
    /// Wants taken off here, and when: given the same grace as a playlist
    /// before the phone's plan, which may still name them, counts again.
    private var droppedWants: [String: Date] = [:]
    /// Items cancelled by hand while a want still names them. A want is
    /// checked on every pass, and without this the song cancelled from the
    /// queue was straight back in it. Cleared when the want is asked for
    /// again from the phone.
    private var declined: Set<String> = []
    /// When a want's failed item was last queued again: once an hour, not
    /// on every raise of the wrist.
    private var wantRetriedAt: [String: Date] = [:]
    private static let wantRetryInterval: TimeInterval = 60 * 60
    /// Things a background wake is still doing — a file being measured, the
    /// next transfer being started — before the app may be put back to sleep.
    private var settling = 0
    private var pendingItems: [String: BaseItem] = [:]
    private let pathMonitor = NWPathMonitor()
    private var backgroundCompletion: (() -> Void)?
    #if DEBUG
    /// Unit tests only: see `testSetNetwork`.
    @ObservationIgnored var testPinsNetwork = false
    /// Unit tests only: the pump asks the phone as usual but never starts a
    /// transfer of the watch's own.
    @ObservationIgnored var testHoldsOwnTransfers = false
    #endif

    @ObservationIgnored private var session: URLSession!

    private override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        config.timeoutIntervalForResource = 6 * 60 * 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        // One file, not a folder each: with fifteen hundred songs the scan
        // was fifteen hundred opens on the main thread at every launch, and
        // watchOS ended launches that took that long — a watch app that
        // dies on the way up can't take a file handed to it either.
        let launch = Self.loadIndex()
        records = launch?.records ?? Self.loadRecords()
        reindex()
        checkAgainstFolders(indexedAt: launch?.writtenAt)
        playlists = Self.loadPlaylists()
        if let data = UserDefaults.standard.data(forKey: "watch_tasks"),
           let saved = try? JSONDecoder().decode([Int: String].self, from: data) {
            tasks = saved
        }
        if let data = UserDefaults.standard.data(forKey: "watch_plan"),
           let saved = try? JSONDecoder().decode(WatchMirrorPlan.self, from: data) {
            plan = saved
        }
        if let data = UserDefaults.standard.data(forKey: "watch_dropped_playlists"),
           let saved = try? JSONDecoder().decode([String: Date].self, from: data) {
            droppedPlaylists = saved
        }
        if let data = UserDefaults.standard.data(forKey: "watch_dropped_wants"),
           let saved = try? JSONDecoder().decode([String: Date].self, from: data) {
            droppedWants = saved
        }
        declined = Set(UserDefaults.standard.stringArray(forKey: "watch_declined_items") ?? [])
        wantContents = Self.loadWants()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            // Wi‑Fi of the watch's own. Through the phone the path is
            // neither Wi‑Fi nor cellular, and the phone is the better carrier.
            // Wired is the Simulator's word for the Mac's connection; a watch
            // has no such thing, so it costs nothing to count it.
            let wifi = (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)) && !path.isExpensive
            let up = path.status == .satisfied
            WatchLog.note("downloads", "network: \(up ? "up" : "down") via \(path.availableInterfaces.map { "\($0.type)" }.joined(separator: ",")) expensive=\(path.isExpensive)")
            Task { @MainActor [weak self] in
                guard let self else { return }
                #if DEBUG
                guard !self.testPinsNetwork else { return }
                #endif
                let gained = up && !self.hasNetwork
                let first = !self.pathKnown
                self.pathKnown = true
                self.isOnWiFi = wifi
                self.hasNetwork = up
                if gained || first { self.pump() }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "aquarium.watch.path"))
        // Anything the session still has running is picked up; anything the
        // records say was running and the session has forgotten goes back
        // in the queue.
        rejoin()
    }

    // MARK: - Storage layout

    nonisolated static var root: URL {
        let base = AppDirectory.url(.applicationSupportDirectory)
            .appendingPathComponent("Aquarium/Watch", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    nonisolated static func folder(_ itemId: String) -> URL {
        root.appendingPathComponent(JellyfinClient.pathId(itemId), isDirectory: true)
    }

    nonisolated static func artFile(_ itemId: String) -> URL { folder(itemId).appendingPathComponent("art.jpg") }

    private nonisolated static var playlistsFile: URL { root.appendingPathComponent("playlists.json") }

    private nonisolated static func loadRecords() -> [WatchRecord] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [WatchRecord] = []
        for dir in dirs {
            let meta = dir.appendingPathComponent("meta.json")
            guard let data = try? Data(contentsOf: meta),
                  var record = try? JSONDecoder().decode(WatchRecord.self, from: data) else { continue }
            if record.status == .complete {
                let file = dir.appendingPathComponent(record.fileName)
                if !fm.fileExists(atPath: file.path) {
                    record.status = .error
                    record.errorMessage = "The file is no longer on the watch"
                    record.bytes = 0
                }
            }
            out.append(record)
        }
        return out.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: The index

    /// Every record in one file, for launch. The folders stay the truth:
    /// the index is written a moment after each change and can be behind
    /// them, so launch reads it and then checks it against the folders off
    /// the main thread — see `checkAgainstFolders`.
    private nonisolated static var indexFile: URL { root.appendingPathComponent("records.json") }
    /// Moved on by each index write asked for, and by a reset: an older
    /// write still on its way doesn't land over a newer one.
    private nonisolated static let indexGeneration = OSAllocatedUnfairLock(initialState: 0)

    nonisolated static func loadIndex() -> (records: [WatchRecord], writtenAt: Date)? {
        let file = indexFile
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode([WatchRecord].self, from: data),
              let at = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        return (saved, at)
    }

    @ObservationIgnored private var indexTask: Task<Void, Never>?

    /// Write the index: a few seconds after the last change, or now.
    private func writeIndex(now: Bool = false) {
        indexTask?.cancel()
        indexTask = Task { [weak self] in
            if !now { try? await Task.sleep(for: .seconds(3)) }
            guard !Task.isCancelled, let self else { return }
            let snapshot = self.records
            let generation = Self.indexGeneration.withLock { g in g += 1; return g }
            let file = Self.indexFile
            await Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                Self.indexGeneration.withLock { g in
                    guard g == generation else { return }
                    try? data.write(to: file, options: .atomic)
                }
            }.value
        }
    }

    /// What the folders say that the index didn't: records written after
    /// it, records it never had, folders that have gone, and finished
    /// records whose file is no longer there.
    struct FolderCheck: Sendable {
        var newer: [WatchRecord] = []
        var gone: [String] = []
        var fileMissing: [String] = []
        var partials: [WatchPartial] = []
    }

    nonisolated static func checkFolders(against known: [WatchRecord], indexedAt: Date?) -> FolderCheck {
        let fm = FileManager.default
        var check = FolderCheck()
        let dirs = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        let present = Set(dirs.map(\.lastPathComponent))
        var knownFolders = Set<String>()
        for r in known {
            let dir = folder(r.itemId)
            knownFolders.insert(dir.lastPathComponent)
            guard present.contains(dir.lastPathComponent) else { check.gone.append(r.itemId); continue }
            if r.status == .complete, !fm.fileExists(atPath: dir.appendingPathComponent(r.fileName).path) {
                check.fileMissing.append(r.itemId)
            }
            if r.status == .downloading, r.relayAskedAt != nil, let held = WatchLink.heldSend(in: dir, itemId: r.itemId) {
                check.partials.append(held)
            }
        }
        // With no index the records came from the folders just now.
        guard let indexedAt else { return check }
        for dir in dirs {
            let meta = dir.appendingPathComponent("meta.json")
            let written = (try? meta.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            // A few seconds' slack: the index and a record written in the
            // same breath can carry either order of dates.
            guard !knownFolders.contains(dir.lastPathComponent) || (written.map { $0 > indexedAt.addingTimeInterval(-5) } ?? false) else { continue }
            guard let data = try? Data(contentsOf: meta),
                  let record = try? JSONDecoder().decode(WatchRecord.self, from: data) else { continue }
            check.newer.append(record)
        }
        return check
    }

    /// After launch, off the main thread: the records are checked against
    /// the folders and brought into line. Only a record nothing has touched
    /// since launch is changed — what this run has written is newer than
    /// anything the folders said when the check began.
    private func checkAgainstFolders(indexedAt: Date?) {
        let known = records
        Task { [weak self] in
            let check = await Task.detached(priority: .utility) { Self.checkFolders(against: known, indexedAt: indexedAt) }.value
            self?.apply(check)
        }
    }

    func apply(_ check: FolderCheck) {
        let touched = Self.metaGeneration.withLock { Set($0.keys) }
        var changedAny = false
        for record in check.newer where !touched.contains(record.itemId) {
            if let i = byId[record.itemId] {
                guard records[i] != record else { continue }
                records[i] = record
            } else {
                records.append(record)
                byId[record.itemId] = records.count - 1
            }
            changedAny = true
        }
        let gone = Set(check.gone).subtracting(touched)
        if !gone.isEmpty {
            records.removeAll { gone.contains($0.itemId) }
            changedAny = true
        }
        if changedAny {
            records.sort { $0.createdAt > $1.createdAt }
            reindex()
        }
        for itemId in check.fileMissing where !touched.contains(itemId) {
            guard let i = byId[itemId], records[i].status == .complete else { continue }
            var r = records[i]
            r.status = .error
            r.errorMessage = "The file is no longer on the watch"
            r.bytes = 0
            save(r)
            changedAny = true
        }
        for held in check.partials where partials[held.itemId] == nil { partials[held.itemId] = held }
        guard changedAny else { return }
        WatchLog.note("downloads", "the folders differed from the index: \(check.newer.count) newer, \(gone.count) gone, \(check.fileMissing.count) without their file")
        changed()
        pump()
    }

    private nonisolated static var wantsFile: URL { root.appendingPathComponent("wants.json") }

    private nonisolated static func loadWants() -> [String: WatchDownloadContents] {
        guard let data = try? Data(contentsOf: wantsFile) else { return [:] }
        return (try? JSONDecoder().decode([String: WatchDownloadContents].self, from: data)) ?? [:]
    }

    /// Written off the main thread: an artist's worth of items is a few
    /// hundred kilobytes.
    private func saveWants() {
        guard let data = try? JSONEncoder().encode(wantContents) else { return }
        let file = Self.wantsFile
        Task.detached(priority: .utility) { try? data.write(to: file, options: .atomic) }
    }

    private nonisolated static func loadPlaylists() -> [WatchPlaylist] {
        guard let data = try? Data(contentsOf: playlistsFile) else { return [] }
        return (try? JSONDecoder().decode([WatchPlaylist].self, from: data)) ?? []
    }

    private func reindex() {
        byId = [:]
        for (i, r) in records.enumerated() { byId[r.itemId] = i }
    }

    private func save(_ record: WatchRecord) {
        if let i = byId[record.itemId] {
            records[i] = record
        } else {
            records.insert(record, at: 0)
            reindex()
        }
        let itemId = record.itemId
        let folder = Self.folder(itemId)
        let data = try? JSONEncoder().encode(record)
        Self.metaGeneration.withLock { g in
            g[itemId, default: 0] += 1
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data?.write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
        }
        changed()
    }

    private func savePlaylists() {
        if let data = try? JSONEncoder().encode(playlists) { try? data.write(to: Self.playlistsFile, options: .atomic) }
        changed()
    }

    private func persistTasks() {
        UserDefaults.standard.set(try? JSONEncoder().encode(tasks), forKey: "watch_tasks")
    }

    private func changed() {
        revision &+= 1
        writeIndex()
        onChange?()
    }

    /// What this watch holds of the sends in pieces under way, by item:
    /// told to the phone, which then sends only the rest when a send is
    /// started again. Filled as pieces arrive, and from the folders at launch.
    private var partials: [String: WatchPartial] = [:]
    @ObservationIgnored private var partialsToldAt = Date.distantPast

    /// For the context: the partial sends of items still awaited.
    var partialsHeld: [WatchPartial] {
        partials.values.filter { record(for: $0.itemId)?.relayAskedAt != nil }
            .sorted { $0.itemId < $1.itemId }.prefix(40).map { $0 }
    }

    // MARK: - Reading

    func record(for itemId: String) -> WatchRecord? {
        byId[itemId].map { records[$0] }
    }

    func isComplete(_ itemId: String) -> Bool { record(for: itemId)?.status == .complete }

    /// The watch's own transfer is being set up for this item.
    func isStarting(_ itemId: String) -> Bool { active == itemId && liveBytes[itemId] == nil }

    func isQueuedOrRunning(_ itemId: String) -> Bool {
        guard let r = record(for: itemId) else { return false }
        return r.status == .queued || r.status == .downloading
    }

    func mediaURL(for record: WatchRecord) -> URL? {
        guard record.status == .complete else { return nil }
        let url = Self.folder(record.itemId).appendingPathComponent(record.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// How far a running transfer has got, 0...1, against the estimate.
    func fraction(_ itemId: String) -> Double? {
        guard let live = liveBytes[itemId] else { return nil }
        let expected = live.expected > 0 ? live.expected : (record(for: itemId)?.estimatedBytes ?? 0)
        guard expected > 0 else { return nil }
        return min(0.99, Double(live.received) / Double(expected))
    }

    var complete: [WatchRecord] { records.filter { $0.status == .complete } }
    var inFlight: [WatchRecord] { records.filter { $0.status == .queued || $0.status == .downloading } }

    /// What the phone was asked for and hasn't delivered: all it should be
    /// fetching for this watch.
    var awaitingPhone: [String] { records.filter { $0.status == .downloading && $0.relayAskedAt != nil }.map(\.itemId) }
    var failed: [WatchRecord] { records.filter { $0.status == .error } }
    var books: [WatchRecord] { complete.filter(\.isAudiobook).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    var songs: [WatchRecord] { complete.filter { !$0.isAudiobook } }
    var totalBytes: Int64 { complete.reduce(0) { $0 + $1.bytes } }

    /// Books started and not finished, most recently heard first.
    var booksInProgress: [WatchRecord] {
        books.filter { $0.progressFraction != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }

    /// The albums the downloaded songs belong to, one entry each.
    var albums: [BaseItem] { songs.map(\.asItem).albumsInOrder().sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }

    func albumTracks(albumId: String) -> [BaseItem] {
        songs.filter { $0.albumId == albumId }.map(\.asItem).sortedByTrack()
    }

    func playlistSongs(_ list: WatchPlaylist) -> [BaseItem] {
        list.itemIds.compactMap { record(for: $0) }.filter { $0.status == .complete }.map(\.asItem)
    }

    nonisolated static func freeBytes() -> Int64? {
        #if DEBUG
        if let testFreeBytes { return testFreeBytes }
        #endif
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    // MARK: - Queueing

    /// Keep these. `reason` says what they were asked for as, and decides
    /// what a later delete of that thing takes with it.
    @discardableResult
    func enqueue(_ items: [BaseItem], reason: String, automatic: Bool = false) -> Int {
        // One pass, one index rebuild, one note to the phone, and the
        // records' files written off the main thread: a playlist of
        // fifteen hundred songs queued one save at a time held the main
        // thread long enough for the watch to kill the app part-way.
        var queued = 0
        var fresh: [WatchRecord] = []
        var touched: [WatchRecord] = []
        var seen = Set<String>()
        for item in items where item.isAudio && seen.insert(item.Id).inserted {
            if var existing = record(for: item.Id) {
                var changed = false
                if !existing.reasons.contains(reason) { existing.reasons.insert(reason); changed = true }
                if existing.automatic, !automatic { existing.automatic = false; changed = true }
                if existing.status == .error { existing.status = .queued; existing.errorMessage = nil; existing.attempts = 0; changed = true; queued += 1 }
                if existing.chapters == nil, let chapters = item.Chapters { existing.chapters = chapters; changed = true }
                if changed { records[byId[item.Id]!] = existing; touched.append(existing) }
                continue
            }
            let record = WatchRecord(item: item, reasons: [reason], automatic: automatic)
            pendingItems[item.Id] = item
            fresh.append(record)
            queued += 1
        }
        if !fresh.isEmpty {
            records.insert(contentsOf: fresh, at: 0)
            reindex()
        }
        if !fresh.isEmpty || !touched.isEmpty {
            Self.writeMeta(fresh + touched)
            changed()
        }
        WatchLog.note("downloads", "queued \(queued) of \(items.count) as \(reason)\(automatic ? " (automatic)" : ""), \(records.count) records, \(WatchLog.memory)")
        pump()
        return queued
    }

    /// Each record to its folder, in the background: the caller has already
    /// put them in `records`, which is what the app reads.
    /// Each write is skipped if the item was written or removed after this
    /// call (`metaGeneration`).
    private nonisolated static func writeMeta(_ list: [WatchRecord]) {
        let encoded: [(String, Data)] = list.compactMap { r in (try? JSONEncoder().encode(r)).map { (r.itemId, $0) } }
        let generations: [Int] = metaGeneration.withLock { g in
            encoded.map { itemId, _ in
                g[itemId, default: 0] += 1
                return g[itemId]!
            }
        }
        Task.detached(priority: .utility) {
            for ((itemId, data), generation) in zip(encoded, generations) {
                let folder = folder(itemId)
                metaGeneration.withLock { g in
                    guard g[itemId] == generation else { return }
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? data.write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
                }
            }
        }
    }

    func retry(_ itemId: String) {
        guard var r = record(for: itemId), r.status == .error else { return }
        r.status = .queued
        r.errorMessage = nil
        r.attempts = 0
        r.relayAskedAt = nil
        ownRetryAt[itemId] = nil
        ownNetworkFailures[itemId] = nil
        save(r)
        pump()
    }

    func retryAllFailed() {
        for r in failed { retry(r.itemId) }
    }

    /// Cancel and forget a download that hasn't finished.
    func cancel(_ itemId: String) {
        WatchLog.note("downloads", "cancel \(itemId)")
        if active == itemId { cancelActiveTask() }
        if record(for: itemId)?.relayAskedAt != nil { WatchLink.shared.send(.cancelFetch(itemId: itemId)) }
        // A song or book wanted on its own is a want of its own: gone with
        // it. One of an album's or an artist's is declined, not the want.
        dropWant("song:\(itemId)", keepingFiles: false, tellPhone: true)
        dropWant("book:\(itemId)", keepingFiles: false, tellPhone: true)
        // So is one of a kept playlist's: the list stays, this song stays off.
        if wantContents.values.contains(where: { $0.items.contains { $0.Id == itemId } })
            || playlists.contains(where: { $0.itemIds.contains(itemId) }) {
            declined.insert(itemId)
            persistDeclined()
        }
        removeFolder(itemId)
    }

    private func persistDeclined() {
        UserDefaults.standard.set(Array(declined), forKey: "watch_declined_items")
    }

    // MARK: - Deleting

    func delete(_ itemId: String) {
        if active == itemId { cancelActiveTask() }
        if record(for: itemId)?.relayAskedAt != nil { WatchLink.shared.send(.cancelFetch(itemId: itemId)) }
        removeFolder(itemId)
        for i in playlists.indices { playlists[i].itemIds.removeAll { $0 == itemId } }
        savePlaylists()
        // The room freed may be what something turned away was waiting for.
        pump()
    }

    /// Take away one reason for these records to be here; whatever has none
    /// left is deleted. What a group's delete does.
    private func withdraw(reason: String, from itemIds: [String]) {
        for id in itemIds {
            guard var r = record(for: id) else { continue }
            r.reasons.remove(reason)
            if r.reasons.isEmpty {
                if active == id { cancelActiveTask() }
                if r.relayAskedAt != nil, r.status != .complete { WatchLink.shared.send(.cancelFetch(itemId: id)) }
                removeFolder(id)
            } else {
                save(r)
            }
        }
    }

    func deleteBook(_ itemId: String) {
        dropWant("book:\(itemId)", keepingFiles: false, tellPhone: true)
        delete(itemId)
    }

    func deleteAlbum(_ albumId: String) {
        let ids = records.filter { $0.albumId == albumId && !$0.isAudiobook }.map(\.itemId)
        // Wanted as this album, or as a song of it: those wants go. Wanted
        // as part of an artist or a genre: that want goes too — the phone
        // would otherwise put the album straight back — but the artist's
        // other albums stay, as albums of their own.
        dropWant("album:\(albumId)", keepingFiles: false, tellPhone: true)
        forgetWants(among: ids)
        // Songs kept for an album, or on their own, go with the album; songs
        // that are also in a kept playlist stay for it.
        for id in ids {
            guard var r = record(for: id) else { continue }
            r.reasons.remove("album:\(albumId)")
            r.reasons.remove("song")
            if r.reasons.isEmpty {
                if active == id { cancelActiveTask() }
                removeFolder(id)
            } else {
                save(r)
            }
        }
        pump()
    }

    /// `fromPhone`: the phone's own switch, which it already knows about —
    /// told back, a reply crossing a switch turned on again turned it off.
    func deletePlaylist(_ playlistId: String, fromPhone: Bool = false) {
        guard let list = playlists.first(where: { $0.id == playlistId }) else { return }
        withdraw(reason: "playlist:\(playlistId)", from: list.itemIds)
        playlists.removeAll { $0.id == playlistId }
        // Kept again later, it comes whole: its cancelled songs too.
        if !declined.isDisjoint(with: list.itemIds) {
            declined.subtract(list.itemIds)
            persistDeclined()
        }
        playlistSyncedAt[playlistId] = nil
        savePlaylists()
        dropped([playlistId], tellPhone: !fromPhone)
        pump()
    }

    /// Playlists taken off the watch here: the phone is told, so its
    /// "Kept on the watch" switch goes off and its plan stops naming them,
    /// and until it has caught up its plan's word on them is set aside.
    private func dropped(_ playlistIds: [String], tellPhone: Bool = true) {
        guard !playlistIds.isEmpty else { return }
        let now = Date()
        for id in playlistIds {
            droppedPlaylists[id] = now
            if tellPhone { WatchLink.shared.send(.playlistRemoved(id: id)) }
        }
        persistDropped()
    }

    private func persistDropped() {
        droppedPlaylists = droppedPlaylists.filter { Date().timeIntervalSince($0.value) < Self.dropGrace }
        UserDefaults.standard.set(try? JSONEncoder().encode(droppedPlaylists), forKey: "watch_dropped_playlists")
        droppedWants = droppedWants.filter { Date().timeIntervalSince($0.value) < Self.dropGrace }
        UserDefaults.standard.set(try? JSONEncoder().encode(droppedWants), forKey: "watch_dropped_wants")
    }

    // MARK: - Wants

    /// A want let go of. Its records lose the want's reason, and whatever is
    /// left with none goes — unless `keepingFiles`, when a finished song
    /// stays as its album's, or on its own: what the hand took off was one
    /// album of an artist, not the artist's other albums. `tellPhone` when
    /// it was taken off here, so the phone's list lets it go too.
    private func dropWant(_ key: String, keepingFiles: Bool, tellPhone: Bool) {
        guard let contents = wantContents.removeValue(forKey: key) else { return }
        saveWants()
        let reason = contents.request.reason
        var letGo = 0
        for item in contents.items {
            declined.remove(item.Id)
            wantRetriedAt[item.Id] = nil
            guard var r = record(for: item.Id), r.reasons.contains(reason) else { continue }
            r.reasons.remove(reason)
            if r.reasons.isEmpty, keepingFiles, r.status == .complete {
                r.reasons.insert(r.albumId.flatMap { $0.isEmpty ? nil : "album:\($0)" } ?? "song")
            }
            if r.reasons.isEmpty {
                if active == item.Id { cancelActiveTask() }
                if r.relayAskedAt != nil, r.status != .complete { WatchLink.shared.send(.cancelFetch(itemId: item.Id)) }
                removeFolder(item.Id)
                letGo += 1
            } else {
                save(r)
            }
        }
        persistDeclined()
        if tellPhone {
            droppedWants[key] = Date()
            persistDropped()
            WatchLink.shared.send(.wantRemoved(key: key))
        }
        WatchLog.note("downloads", "want \(key) dropped\(tellPhone ? " here" : " by the phone"): \(letGo) of \(contents.items.count) items let go")
        changed()
    }

    /// A group cancelled by hand: its own want, and the artist and genre
    /// wants its records are here for, are let go of — the records kept —
    /// or the want would bring it straight back.
    func forgetWants(for kind: WatchStorageGroup.Kind, id: String, among itemIds: [String]) {
        switch kind {
        case .album: dropWant("album:\(id)", keepingFiles: true, tellPhone: true)
        case .book: dropWant("book:\(id)", keepingFiles: true, tellPhone: true)
        case .playlist, .songs: break
        }
        forgetWants(among: itemIds)
    }

    /// The artist and genre wants these records are here for are let go
    /// of, the records themselves kept: for a group taken off or cancelled
    /// by hand, whose want would otherwise bring it back.
    func forgetWants(among itemIds: [String]) {
        var keys = Set<String>()
        for id in itemIds {
            guard let r = record(for: id) else { continue }
            for reason in r.reasons where reason.hasPrefix("artist:") || reason.hasPrefix("genre:") { keys.insert(reason) }
            if wantContents["song:\(id)"] != nil { keys.insert("song:\(id)") }
        }
        for key in keys { dropWant(key, keepingFiles: true, tellPhone: true) }
    }

    /// A want taken off the list on the phone.
    func deleteWant(_ request: WatchDownloadRequest) {
        dropWant(request.key, keepingFiles: false, tellPhone: false)
        pump()
    }

    private func isDroppedWant(_ key: String) -> Bool {
        droppedWants[key].map { Date().timeIntervalSince($0) < Self.dropGrace } ?? false
    }

    /// What a want comes to, asked of the server. Nil when it couldn't be.
    private func lookUp(_ request: WatchDownloadRequest) async -> WatchDownloadContents? {
        let client = JellyfinClient.shared
        guard client.isSignedIn, !client.isOffline else { return nil }
        let items: [BaseItem]?
        switch request.kind {
        case .song, .book: items = (try? await client.item(request.id)).map { [$0] }
        case .album: items = try? await client.albumTracks(albumId: request.id)
        case .playlist: items = try? await client.playlistItems(playlistId: request.id)
        case .artist: items = try? await client.songs(artistId: request.id)
        case .genre: items = try? await client.songs(genreId: request.id)
        }
        guard let items else {
            WatchLog.error("downloads", "\(request.kind.rawValue) \(request.id) not looked up: the server didn't answer")
            return nil
        }
        return WatchDownloadContents(request: request, items: items.filter(\.isAudio).map(\.forWatch))
    }

    /// Every want in the plan checked against the records: an item with no
    /// record, or one failed an hour or more ago, is queued; one declined
    /// by hand is left. A want whose contents never came is asked of the
    /// server, and reported to the phone when that fails too. How many
    /// were queued.
    private func checkWants(generation: Int) async -> Int {
        var queued = 0
        for want in plan.wants where want.kind != .playlist && !isDroppedWant(want.key) {
            var contents = wantContents[want.key]
            if contents == nil, let found = await lookUp(want) {
                guard !Task.isCancelled, mirrorGeneration == generation else { return queued }
                contents = found
                wantContents[want.key] = found
                saveWants()
                // The phone hears it has its contents, and stops sending them.
                changed()
                WatchLog.note("downloads", "want \(want.key) looked up on the server: \(found.items.count) items")
            }
            guard !Task.isCancelled, mirrorGeneration == generation else { return queued }
            guard let contents else { continue }
            let now = Date()
            var missing: [BaseItem] = []
            for item in contents.items where !declined.contains(item.Id) {
                guard let r = record(for: item.Id) else { missing.append(item); continue }
                if r.status == .error, !r.lackedSpace {
                    guard wantRetriedAt[item.Id].map({ now.timeIntervalSince($0) > Self.wantRetryInterval }) ?? true else { continue }
                    wantRetriedAt[item.Id] = now
                    missing.append(item)
                } else if !r.reasons.contains(want.reason) {
                    // Here for something else: claimed for this want too,
                    // so the other thing's delete doesn't take it.
                    missing.append(item)
                }
            }
            guard !missing.isEmpty else { continue }
            let n = enqueue(missing, reason: want.reason)
            queued += n
            WatchLog.note("downloads", "want \(want.key): \(missing.count) of \(contents.items.count) not here, \(n) queued")
        }
        return queued
    }

    /// Where each of the plan's wants stands, for the phone.
    func wantStates() -> [WatchWantState] {
        plan.wants.filter { $0.kind != .playlist }.map { want in
            guard let contents = wantContents[want.key] else {
                return WatchWantState(key: want.key, count: 0, complete: 0, needsContents: true)
            }
            var complete = 0
            var failed = 0
            for item in contents.items {
                switch record(for: item.Id)?.status {
                case .complete: complete += 1
                case .error: failed += 1
                default: break
                }
            }
            return WatchWantState(key: want.key, count: contents.items.count, complete: complete, failed: failed)
        }
    }

    /// The plan's playlists, less those just taken off here.
    var plannedPlaylistIds: [String] {
        plan.playlistIds.filter { id in droppedPlaylists[id].map { Date().timeIntervalSince($0) >= Self.dropGrace } ?? true }
    }

    /// Loose songs: those here for no album, playlist or book.
    func deleteLooseSongs() {
        let loose = songs.filter { $0.reasons == ["song"] }.map(\.itemId)
        for id in loose {
            dropWant("song:\(id)", keepingFiles: false, tellPhone: true)
            removeFolder(id)
        }
        pump()
    }

    func deleteEverything() {
        cancelActiveTask()
        for key in wantContents.keys {
            droppedWants[key] = Date()
            WatchLink.shared.send(.wantRemoved(key: key))
        }
        wantContents = [:]
        persistDropped()
        declined = []
        persistDeclined()
        for r in records { removeFolder(r.itemId, quiet: true) }
        records = []
        reindex()
        dropped(Array(Set(playlists.map(\.id) + plan.playlistIds)))
        playlists = []
        playlistSyncedAt = [:]
        tasks = [:]
        persistTasks()
        try? FileManager.default.removeItem(at: Self.root)
        savePlaylists()
    }

    private func removeFolder(_ itemId: String, quiet: Bool = false) {
        let folder = Self.folder(itemId)
        Self.metaGeneration.withLock { g in
            g[itemId, default: 0] += 1
            try? FileManager.default.removeItem(at: folder)
        }
        pendingItems[itemId] = nil
        liveBytes[itemId] = nil
        partials[itemId] = nil
        lastReported.withLock { $0[itemId] = nil }
        WatchImages.forget(itemId)
        guard !quiet else { return }
        if let i = byId[itemId] {
            records.remove(at: i)
            reindex()
        }
        changed()
    }

    // MARK: - Listening

    /// Where a file was left, and whether it is finished. Written locally;
    /// the server hears through `WatchSyncQueue`.
    func noteProgress(itemId: String, positionSeconds: Double, played: Bool? = nil) {
        guard var r = record(for: itemId) else { return }
        r.positionTicks = Int64(max(0, positionSeconds) * 10_000_000)
        let finished = r.isAudiobook
            ? BookProgress.isFinished(positionTicks: r.positionTicks, runTimeTicks: r.runTimeTicks)
            : r.runTimeTicks > 0 && Double(r.positionTicks) / Double(r.runTimeTicks) > 0.98
        if let played {
            r.played = played
        } else if r.played, r.isAudiobook, positionSeconds > 30, !finished {
            // Started again after finishing.
            r.played = false
        }
        if finished { r.played = true }
        let now = Date()
        r.lastPlayedAt = now
        r.localChangedAt = now
        r.progressSynced = false
        save(r)
    }

    /// The server has taken an event heard at `at`. The record is in step
    /// unless it has moved on since.
    func markSynced(itemId: String, through at: Date) {
        guard var r = record(for: itemId), !r.progressSynced else { return }
        if let changed = r.localChangedAt, changed.timeIntervalSince(at) > 1 { return }
        r.progressSynced = true
        save(r)
    }

    /// Books whose listening the server hasn't had and nothing queued will
    /// tell it: the app put away between the last note and the next event.
    /// One event each, from the record, dated when it was heard.
    func unsentBookEvents(except pending: Set<String>) -> [WatchProgressEvent] {
        let playing = WatchPlayer.shared.isActive ? WatchPlayer.shared.current?.Id : nil
        return records.filter { $0.isAudiobook && !$0.progressSynced && !pending.contains($0.itemId) && $0.itemId != playing }
            .map { r in
                WatchProgressEvent(
                    itemId: r.itemId, positionTicks: r.played ? r.runTimeTicks : r.positionTicks,
                    played: r.played, isAudiobook: true, at: r.localChangedAt ?? Date()
                )
            }
    }

    /// How much of a book Jellyfin keeps no place for: its MinAudiobookResume.
    private static let serverEarlyWindow: TimeInterval = 5 * 60

    /// The server's word on a book — a chapter listened to on the phone last
    /// night — taken unless the watch has something newer to say: listening
    /// still queued, or noted since the server last heard and later than the
    /// book was last started anywhere else.
    func applyServerState(itemId: String, positionTicks: Int64, played: Bool, lastPlayed: Date?) {
        guard var r = record(for: itemId) else { return }
        guard !WatchSyncQueue.shared.hasPending(for: itemId) else { return }
        guard BookProgress.takesServer(synced: r.progressSynced, localChangedAt: r.localChangedAt, serverLastPlayed: lastPlayed) else {
            WatchLog.note("downloads", "keeping the watch's place in \(itemId): newer than the server's")
            return
        }
        if positionTicks > 0 || played, !r.serverHasHeldPlace {
            r.serverHasHeldPlace = true
            save(r)
        }
        // Jellyfin stores no place for the first part of a book
        // (MinAudiobookResume, five minutes unless changed): a place sent from
        // early on reads back as 0, dated or, if the book was only ever
        // reported stopped, not. That 0 is a reset only if the server has
        // held a place for this book before, or the watch is past that part.
        if positionTicks == 0, !played, !r.played, !r.serverHasHeldPlace, r.positionTicks > 0,
           Double(r.positionTicks) / 10_000_000 < Self.serverEarlyWindow {
            WatchLog.note("downloads", "keeping the watch's place in \(itemId): the server keeps none this early")
            if !r.progressSynced {
                r.progressSynced = true
                save(r)
            }
            return
        }
        guard r.positionTicks != positionTicks || r.played != played || !r.progressSynced else { return }
        r.positionTicks = positionTicks
        r.played = played
        r.progressSynced = true
        save(r)
    }

    // MARK: - The pump

    /// How long a phone is given, from its last word, before the watch
    /// tries by itself.
    private static let relayPatience: TimeInterval = 20 * 60
    /// How long after launch "the phone is away" means anything.
    private static let phoneSettles: TimeInterval = 60
    @ObservationIgnored private var launchedAt = Date()
    @ObservationIgnored private var lookedAgainAfterLaunch = false
    /// How long the phone may be silent on an item before it is asked
    /// again, doubling with each ask up to the longest. The phone can lose
    /// an ask — killed with a send half queued — and a real watch, whose
    /// path monitor always says down, never takes the item back to fetch
    /// itself; without asking again it waits forever.
    private static let reaskFirst: TimeInterval = 5 * 60
    private static let reaskLongest: TimeInterval = 60 * 60
    /// Items asked of the phone again since launch: how many times, and when last.
    @ObservationIgnored private var relayReasks: [String: (count: Int, at: Date)] = [:]

    /// Whether this watch can fetch by itself. The path monitor's word when
    /// it says yes — and when it says no, the server's: an answer to one of
    /// the watch's own requests in the last ten minutes. On a real watch
    /// the monitor says "down" all day, with requests going through.
    var ownRouteOpen: Bool {
        #if DEBUG
        // A test that pins the network down means it, unless it says the
        // server's word counts.
        if testPinsNetwork, !testProbesOwnRoute { return pathKnown && hasNetwork }
        #endif
        return (pathKnown && hasNetwork) || JellyfinClient.shared.answeredDirectly(within: Self.ownRouteTrust)
    }
    private static let ownRouteTrust: TimeInterval = 10 * 60
    @ObservationIgnored private var ownRouteProbedAt = Date.distantPast
    #if DEBUG
    /// Unit tests only: let a pinned-down network be probed.
    @ObservationIgnored var testProbesOwnRoute = false
    #endif

    /// Ask the server whether the watch's own route works, at most every
    /// five minutes, and run the pump again if it does.
    private func probeOwnRoute() {
        #if DEBUG
        guard !testPinsNetwork || testProbesOwnRoute else { return }
        #endif
        guard Date().timeIntervalSince(ownRouteProbedAt) > 5 * 60 else { return }
        ownRouteProbedAt = Date()
        Task {
            guard await JellyfinClient.shared.checkDirect() else { return }
            WatchLog.note("downloads", "the monitor says no network, but the server answers: fetching here")
            pump()
        }
    }

    /// When a download of the watch's own that failed may be tried again.
    @ObservationIgnored private var ownRetryAt: [String: Date] = [:]
    /// Failures of the network kind in a row, per item: they wait longer
    /// each time and are never the end of it — a watch out of range is a
    /// queue waiting, not a failed download.
    @ObservationIgnored private var ownNetworkFailures: [String: Int] = [:]
    @ObservationIgnored private var ownRetryWake: Task<Void, Never>?
    /// How many times the server may refuse or cut a download short before
    /// it is marked failed.
    static let ownAttempts = 5

    /// The wait before try `n + 1` of a download of the watch's own: half a
    /// minute, doubling, to half an hour.
    nonisolated static func ownBackoff(failures n: Int) -> TimeInterval {
        min(30 * 60, 30 * pow(2, Double(max(0, n - 1))))
    }

    private func scheduleOwnRetryWake() {
        guard let due = ownRetryAt.values.min() else { return }
        ownRetryWake?.cancel()
        ownRetryWake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, due.timeIntervalSinceNow + 0.5)))
            guard !Task.isCancelled else { return }
            self?.pump()
        }
    }

    /// Start the next transfer, if there is one and something can carry it.
    ///
    /// With a phone app to ask, everything is asked of the phone: it
    /// fetches on its own connection and hands the file across, a transfer
    /// that runs in the background on both ends, in reach or not. The
    /// watch's own session fetches one item at a time and only while the
    /// app is awake, which watchOS allows now and then; and on a real watch
    /// the path monitor says "down" all day and its requests to the server
    /// fail for hours at a stretch. It used to fetch for itself whenever
    /// the monitor said Wi‑Fi, and on a relaunch took back everything the
    /// phone was carrying to do so: the phone's queue emptied, and the
    /// items waited on the watch for wakes that never came. Now an item is
    /// taken back only when the phone has been away past its patience, or
    /// has given up on it, and only while this watch has a network.
    /// Without a phone app at all the watch fetches for itself as before:
    /// cellular carries what was asked for by hand, never the mirror's.
    func pump() {
        guard JellyfinClient.shared.isSignedIn else { return }
        let link = WatchLink.shared
        let canFetchItself = ownRouteOpen
        if !canFetchItself, Date().timeIntervalSince(launchedAt) > Self.phoneSettles,
           records.contains(where: { r in
               r.status == .downloading && active != r.itemId && !link.isPhoneReachable
                   && r.relayAskedAt.map { Date().timeIntervalSince($0) > Self.relayPatience } ?? false
           }) {
            // The phone has been away past its patience and the monitor
            // says there is no network. The monitor says that all day on a
            // real watch, so the server is asked; if it answers, the pump
            // runs again and takes these back.
            probeOwnRoute()
        }
        if canFetchItself {
            // The takeback below waits for the phone's word to settle; look
            // again then, if nothing else has called by that time.
            if !lookedAgainAfterLaunch, Date().timeIntervalSince(launchedAt) <= Self.phoneSettles {
                lookedAgainAfterLaunch = true
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.phoneSettles + 1))
                    self?.pump()
                }
            }
            for var r in records where r.status == .downloading && r.relayAskedAt != nil && active != r.itemId {
                let quiet = Date().timeIntervalSince(r.relayAskedAt!)
                // Not on the phone's word in the first moments of a launch:
                // the session reads "away" until it has settled, and that was
                // enough to take items back from a phone sitting right there.
                guard quiet > Self.relayPatience, !link.isPhoneReachable,
                      Date().timeIntervalSince(launchedAt) > Self.phoneSettles else { continue }
                WatchLog.note("downloads", "\(r.itemId): the phone has been away \(Int(quiet / 60)) min; fetching it here")
                link.send(.cancelFetch(itemId: r.itemId))
                phoneGaveUp[r.itemId] = Date()
                r.status = .queued
                r.relayAskedAt = nil
                save(r)
            }
        }
        reaskPhone()
        // Asked-for things first, then the mirror's, oldest ask first.
        let candidates = makeRoom(for: records.filter { $0.status == .queued || ($0.status == .error && $0.lackedSpace) }
            .sorted { a, b in
                if a.automatic != b.automatic { return !a.automatic }
                return a.createdAt < b.createdAt
            })
        let now = Date()
        func phoneGaveUpOn(_ id: String) -> Bool {
            phoneGaveUp[id].map { now.timeIntervalSince($0) < Self.phoneGaveUpFor } ?? false
        }
        let forPhone = link.hasCompanion ? candidates.filter { !phoneGaveUpOn($0.itemId) } : []
        if !forPhone.isEmpty {
            // Every queued item goes to the phone at once: its queue is the
            // reliable one, and it downloads a few at a time on its own. One
            // message carries them all, a few hundred at a time.
            var asked: [WatchRecord] = []
            for var r in forPhone where r.relayAskedAt == nil {
                r.status = .downloading
                r.relayAskedAt = Date()
                records[byId[r.itemId]!] = r
                asked.append(r)
            }
            if !asked.isEmpty {
                Self.writeMeta(asked)
                changed()
                let ids = asked.map(\.itemId)
                if ids.count == 1 {
                    link.send(.fetch(itemId: ids[0]))
                } else {
                    for start in stride(from: 0, to: ids.count, by: 200) {
                        link.send(.fetchMany(itemIds: Array(ids[start..<min(start + 200, ids.count)])))
                    }
                }
                WatchLog.note("downloads", "asked the phone for \(ids.count) items")
            }
        }
        // What is left for this watch: with no phone app to ask, or given
        // up on by the phone.
        let mine = candidates.filter { r in
            (!link.hasCompanion || phoneGaveUpOn(r.itemId)) && (!r.automatic || isOnWiFi || link.hasCompanion)
        }
        guard canFetchItself else {
            // Work only this watch can do, and a monitor that says no.
            if !mine.isEmpty { probeOwnRoute() }
            return
        }
        guard active == nil else { return }
        #if DEBUG
        guard !testHoldsOwnTransfers else { return }
        #endif
        // One that failed a moment ago waits its turn out; the others go.
        guard let next = mine.first(where: { ownRetryAt[$0.itemId].map { $0 <= now } ?? true }) else {
            scheduleOwnRetryWake()
            return
        }
        settling += 1
        Task {
            await start(next)
            settling -= 1
        }
    }

    /// Sync Now on the watch: everything the phone was asked for is asked
    /// for again this minute, whatever the back-off says, and anything the
    /// phone gave up on goes back to it.
    func syncNow() {
        relayReasks = [:]
        phoneGaveUp = [:]
        let link = WatchLink.shared
        let awaiting = awaitingPhone
        if link.hasCompanion, !awaiting.isEmpty {
            for start in stride(from: 0, to: awaiting.count, by: 200) {
                link.send(.fetchMany(itemIds: Array(awaiting[start..<min(start + 200, awaiting.count)])))
            }
            WatchLog.note("downloads", "sync now: asked the phone again for \(awaiting.count) items")
        }
        pump()
        mirror(force: true)
    }

    /// Items the phone has gone quiet on are asked for again, whatever the
    /// path monitor says: with the phone in reach after a few minutes'
    /// silence, out of reach once its patience has run out, and less often
    /// each time. An item the phone is still working on costs it nothing
    /// to be asked for again; one it lost starts over.
    private func reaskPhone() {
        let link = WatchLink.shared
        guard link.hasCompanion else { return }
        let now = Date()
        var again: [String] = []
        for r in records where r.status == .downloading && active != r.itemId {
            guard let asked = r.relayAskedAt else { continue }
            let quiet = now.timeIntervalSince(asked)
            let last = relayReasks[r.itemId]
            let wait = min(Self.reaskLongest, Self.reaskFirst * pow(2, Double(last?.count ?? 0)))
            let sinceLast = last.map { now.timeIntervalSince($0.at) } ?? quiet
            guard quiet > wait, sinceLast > wait, link.isPhoneReachable || quiet > Self.relayPatience else { continue }
            relayReasks[r.itemId] = ((last?.count ?? 0) + 1, now)
            again.append(r.itemId)
        }
        guard !again.isEmpty else { return }
        if again.count == 1 {
            link.send(.fetch(itemId: again[0]))
        } else {
            for start in stride(from: 0, to: again.count, by: 200) {
                link.send(.fetchMany(itemIds: Array(again[start..<min(start + 200, again.count)])))
            }
        }
        WatchLog.note("downloads", "asked the phone again for \(again.count) items it has gone quiet on")
    }

    /// The app is being put away. Everything waiting is already the
    /// phone's when there is one; a pump now catches anything queued since
    /// the last.
    func handOffToPhone() {
        pump()
        // Put away, the app may not run again before it is ended: the index
        // is written now rather than in a few seconds.
        writeIndex(now: true)
    }

    /// Space kept free for watchOS and everything else on the watch.
    private static let spareBytes: Int64 = 500 * 1024 * 1024

    /// The queued items that fit, in order; what doesn't fit is failed now
    /// with the sizes, rather than downloaded for an hour and refused at
    /// the end. What is already on its way has its room taken first. Items
    /// failed here before come back in as candidates, and are queued again
    /// once something has been deleted and they fit.
    private func makeRoom(for candidates: [WatchRecord]) -> [WatchRecord] {
        guard let free = Self.freeBytes() else { return candidates.filter { $0.status == .queued } }
        let coming = records.filter { $0.status == .downloading }
            .reduce(Int64(0)) { sum, r in sum + max(0, r.estimatedBytes - (liveBytes[r.itemId]?.received ?? 0)) }
        var room = free - Self.spareBytes - coming
        var fitting: [WatchRecord] = []
        for var r in candidates {
            if r.estimatedBytes <= room {
                room -= max(0, r.estimatedBytes)
                if r.status == .error || r.lackedSpace {
                    // Turned away for room before, and there is room now.
                    if r.status == .error { WatchLog.note("downloads", "room for \(r.itemId) now: queued again") }
                    r.status = .queued
                    r.errorMessage = nil
                    r.lackedSpace = false
                    save(r)
                }
                fitting.append(r)
                continue
            }
            // Already turned away for room: written down once, not on every
            // pass that finds the watch still full.
            if r.status == .error { continue }
            let size = ByteCountFormatter.string(fromByteCount: r.estimatedBytes, countStyle: .file)
            let left = ByteCountFormatter.string(fromByteCount: max(0, free - Self.spareBytes), countStyle: .file)
            WatchLog.error("downloads", "no room for \(r.itemId): needs \(size), \(left) usable")
            r.status = .error
            r.errorMessage = "Not enough space: needs \(size), \(left) free"
            r.lackedSpace = true
            save(r)
        }
        return fitting
    }

    /// How far the phone has got with an item it is fetching.
    func notePhoneProgress(itemId: String, fraction: Double) {
        guard let r = record(for: itemId), r.status == .downloading, r.relayAskedAt != nil else { return }
        let expected = r.estimatedBytes > 0 ? r.estimatedBytes : 1
        liveBytes[itemId] = (Int64(Double(expected) * max(0, min(1, fraction))), expected)
        phoneStillAtIt(itemId)
    }

    /// The phone is still fetching or sending an item: its patience starts
    /// again. Written down at most once a minute.
    ///
    /// With `partial`, a piece has just arrived and this is what is now
    /// held of its send. A piece for something no longer awaited — landed
    /// already, or deleted — is the phone still sending what it needn't:
    /// what arrived goes, and the phone is told the item is done with.
    func phoneStillAtIt(_ itemId: String, partial: WatchPartial? = nil) {
        if partial != nil {
            let r = record(for: itemId)
            if r == nil || r?.status == .complete {
                WatchLink.removeIncoming(in: Self.folder(itemId))
                partials[itemId] = nil
                if r != nil { WatchLink.shared.send(.landed(itemId: itemId)) }
                return
            }
        }
        phoneWorking.insert(itemId)
        relayReasks[itemId] = nil
        if let partial {
            partials[itemId] = partial
            // Told to the phone now and then, not with every piece.
            if Date().timeIntervalSince(partialsToldAt) > 30 {
                partialsToldAt = Date()
                WatchLink.shared.publishInventory()
            }
        }
        guard var r = record(for: itemId), r.status == .downloading, let asked = r.relayAskedAt,
              Date().timeIntervalSince(asked) > 60 else { return }
        r.relayAskedAt = Date()
        save(r)
    }

    /// The phone gave up on an item. The watch tries itself when it has a
    /// network, and otherwise says why; the phone is asked again after an
    /// hour, or on the next Sync Now.
    func phoneFailed(itemId: String, reason: String) {
        WatchLog.error("downloads", "phone gave up on \(itemId): \(reason)")
        guard var r = record(for: itemId), r.relayAskedAt != nil else { return }
        r.relayAskedAt = nil
        liveBytes[itemId] = nil
        lastReported.withLock { $0[itemId] = nil }
        phoneGaveUp[itemId] = Date()
        if ownRouteOpen, isOnWiFi || !r.automatic {
            r.status = .queued
            save(r)
            pump()
        } else {
            r.status = .error
            r.errorMessage = reason
            save(r)
        }
    }

    /// A file the phone handed over, set down in the item's folder by the
    /// link under a name of its own. It takes the audio file's place only
    /// here, once it is wanted.
    func receivedFromPhone(itemId: String, at url: URL, bytes: Int64) async {
        partials[itemId] = nil
        guard let r = record(for: itemId) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        if r.status == .complete {
            // Arrived twice — a phone that resent, or a watch that fetched
            // for itself in the meantime. The file already here stays, and
            // the phone is told again that it has landed: the first word
            // may be what never arrived.
            try? FileManager.default.removeItem(at: url)
            WatchLink.shared.send(.landed(itemId: itemId))
            return
        }
        let folder = Self.folder(itemId)
        let destination = folder.appendingPathComponent("audio.\(url.pathExtension)")
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("audio.") {
            try? FileManager.default.removeItem(at: old)
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            // Left asked of the phone, which is asked again once it has
            // been quiet a while.
            WatchLog.error("downloads", "couldn't put the phone's file for \(itemId) in place: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: url)
            return
        }
        relayReasks[itemId] = nil
        await landed(itemId: itemId, at: destination, bytes: bytes, fromPhone: true)
    }

    private func start(_ record: WatchRecord) async {
        guard active == nil else { return }
        active = record.itemId
        var item = pendingItems[record.itemId]
        // The download address wants the media source; a record restored
        // from disk has to ask the server again.
        if item?.MediaSources?.isEmpty != false {
            item = try? await JellyfinClient.shared.item(record.itemId)
        }
        guard active == record.itemId else { return }
        var rec = self.record(for: record.itemId) ?? record
        if let item {
            if rec.chapters == nil { rec.chapters = item.Chapters }
            if rec.runTimeTicks == 0 { rec.runTimeTicks = item.RunTimeTicks ?? 0 }
            if rec.estimatedBytes == 0 { rec.estimatedBytes = JellyfinClient.estimatedBytes(for: item) }
        }
        guard let (request, fileExtension) = JellyfinClient.shared.downloadRequest(for: item ?? rec.asItem) else {
            rec.status = .error
            rec.errorMessage = "Not signed in"
            save(rec)
            active = nil
            return
        }
        rec.status = .downloading
        rec.relayAskedAt = nil
        rec.errorMessage = nil
        save(rec)
        // Cut off part-way last time, and the system kept what it had: carry
        // on from there. The data is used once — if it is no good the task
        // fails at once, and the next try starts from the top.
        var task = session.downloadTask(with: request)
        var ext = fileExtension
        if let kept = Self.resumeDataFile(rec.itemId), let data = try? Data(contentsOf: kept) {
            let keptExt = kept.pathExtension
            Self.removeResumeData(rec.itemId)
            if !keptExt.isEmpty, !data.isEmpty {
                task = session.downloadTask(withResumeData: data)
                ext = keptExt
                WatchLog.note("downloads", "\(rec.itemId): carrying on from where it was cut off")
            }
        }
        // Kept on the task, so it survives a relaunch with it.
        task.taskDescription = ext
        tasks[task.taskIdentifier] = rec.itemId
        persistTasks()
        liveBytes[rec.itemId] = (0, rec.estimatedBytes)
        task.resume()
        WatchLog.note("downloads", "downloading \(rec.itemId) attempt \(rec.attempts) as .\(ext)\(ext == "m4a" ? "" : " (the server's file)")")
    }

    private func cancelActiveTask() {
        guard let id = active else { return }
        session.getAllTasks { tasks in
            for task in tasks where self.taskItem(task) == id { task.cancel() }
        }
        active = nil
        liveBytes[id] = nil
    }

    private nonisolated func taskItem(_ task: URLSessionTask) -> String? {
        taskMap.withLock { $0[task.taskIdentifier] }
    }

    /// At launch: the session's live tasks stand; records marked downloading
    /// with no task behind them are queued again.
    private func rejoin() {
        session.getAllTasks { live in
            Task { @MainActor in
                let running = Set(live.compactMap { self.tasks[$0.taskIdentifier] })
                for var r in self.records where r.status == .downloading {
                    if running.contains(r.itemId) {
                        self.active = r.itemId
                    } else if r.relayAskedAt == nil {
                        r.status = .queued
                        self.save(r)
                    }
                    // Asked of the phone: still the phone's, until it is
                    // delivered or the pump loses patience.
                }
                self.tasks = self.tasks.filter { running.contains($0.value) }
                self.persistTasks()
                self.pump()
            }
        }
    }

    /// The system woke the app for the background session. Held until the
    /// session says its events are delivered, and then until what they set
    /// going is done: let go as soon as the events were in, the app slept
    /// with the file still being measured and the next transfer not yet
    /// started, and the queue sat until somebody opened the app.
    func handleBackgroundEvents(completion: @escaping () -> Void) {
        backgroundCompletion = completion
        _ = session
    }

    private func releaseBackgroundWake() {
        guard let completion = backgroundCompletion else { return }
        backgroundCompletion = nil
        Task {
            // A moment first: the landing the last event set off may not
            // have started yet. Then up to twenty seconds for it to settle.
            try? await Task.sleep(for: .milliseconds(300))
            for _ in 0..<80 where settling > 0 { try? await Task.sleep(for: .milliseconds(250)) }
            if settling > 0 { WatchLog.note("downloads", "background wake let go with \(settling) things unfinished") }
            WatchDelegate.scheduleRefresh()
            completion()
        }
    }

    // MARK: - Landing

    /// A file has arrived. Opened and measured before it is believed.
    ///
    /// From the phone, the phone is told how it went: landed, and it lets
    /// go of its copy; short, and it throws its copy away, since a file
    /// whose every piece passed its checksum and still measures short was
    /// short when the phone had it.
    func landed(itemId: String, at url: URL, bytes: Int64, fromPhone: Bool = false) async {
        settling += 1
        defer { settling -= 1 }
        guard var rec = record(for: itemId) else {
            try? FileManager.default.removeItem(at: url)
            finishActive(itemId)
            return
        }
        let asset = AVURLAsset(url: url)
        let seconds = (try? await asset.load(.duration))?.seconds ?? 0
        let expected = Double(rec.runTimeTicks) / 10_000_000
        let whole = seconds.isFinite && seconds > 0 && (expected <= 0 || seconds >= expected * 0.97)
        if !whole {
            try? FileManager.default.removeItem(at: url)
            WatchLog.error("downloads", "\(itemId) arrived short: \(seconds)s of \(expected)s")
            if fromPhone {
                WatchLink.shared.send(.arrivedBad(itemId: itemId, send: nil, piece: nil, reason: "It measured \(Format.whole(seconds))s of \(Format.whole(expected))s on the watch"))
            }
            rec.relayAskedAt = nil
            rec.attempts += 1
            Self.removeResumeData(itemId)
            if rec.attempts < 3 {
                rec.status = .queued
                rec.errorMessage = nil
            } else {
                rec.status = .error
                rec.errorMessage = "The file arrived incomplete"
            }
            save(rec)
            finishActive(itemId)
            return
        }
        WatchLog.note("downloads", "\(itemId) landed: \(Int(seconds))s, \(bytes / 1024)KB")
        phoneGaveUp[itemId] = nil
        ownRetryAt[itemId] = nil
        ownNetworkFailures[itemId] = nil
        Self.removeResumeData(itemId)
        rec.fileName = url.lastPathComponent
        rec.status = .complete
        rec.bytes = bytes
        rec.relayAskedAt = nil
        rec.errorMessage = nil
        if rec.runTimeTicks == 0, seconds.isFinite { rec.runTimeTicks = Int64(seconds * 10_000_000) }
        var excluded = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        save(rec)
        if fromPhone { WatchLink.shared.send(.landed(itemId: itemId)) }
        pendingItems[itemId] = nil
        finishActive(itemId)
        await cacheArt(for: rec)
    }

    /// Why a download of the watch's own ended without a file.
    enum OwnFailure: Sendable {
        /// The connection: dropped, timed out, no route. Waited out.
        case network
        /// The server answered, and not with the file. Counted.
        case server
        /// Asking again would get the same answer.
        case permanent
    }

    func failed(itemId: String, message: String, kind: OwnFailure = .server) {
        guard var rec = record(for: itemId) else { finishActive(itemId); return }
        let hasCompanion = WatchLink.shared.hasCompanion
        if kind != .network { rec.attempts += 1 }
        WatchLog.error("downloads", "\(itemId) failed (\(kind), attempt \(rec.attempts)): \(message)")
        if hasCompanion {
            // This watch couldn't fetch it; the phone gets the next try.
            phoneGaveUp[itemId] = nil
            WatchLog.note("downloads", "\(itemId): asking the phone next")
        }
        if kind == .permanent || (kind == .server && rec.attempts >= Self.ownAttempts) {
            rec.status = .error
            rec.errorMessage = message
            ownRetryAt[itemId] = nil
            ownNetworkFailures[itemId] = nil
            Self.removeResumeData(itemId)
        } else {
            rec.status = .queued
            if !hasCompanion {
                // Nobody else to ask: this watch again, after a wait that
                // grows. A failure of the network is never counted out.
                let n = kind == .network ? (ownNetworkFailures[itemId] ?? 0) + 1 : rec.attempts
                if kind == .network { ownNetworkFailures[itemId] = n }
                ownRetryAt[itemId] = Date().addingTimeInterval(Self.ownBackoff(failures: n))
                WatchLog.note("downloads", "\(itemId): trying again in \(Int(Self.ownBackoff(failures: n)))s")
            }
        }
        save(rec)
        finishActive(itemId)
        scheduleOwnRetryWake()
    }

    // MARK: Picking a download up where it stopped

    /// What the system hands back when a download is cut off part-way: the
    /// way to carry on from there. Kept beside the item, named for the
    /// file's extension.
    nonisolated static func resumeDataFile(_ itemId: String) -> URL? {
        ((try? FileManager.default.contentsOfDirectory(at: folder(itemId), includingPropertiesForKeys: nil)) ?? [])
            .first { $0.lastPathComponent.hasPrefix("resume.") }
    }

    nonisolated static func keepResumeData(_ data: Data, itemId: String, fileExtension: String) {
        removeResumeData(itemId)
        try? FileManager.default.createDirectory(at: folder(itemId), withIntermediateDirectories: true)
        try? data.write(to: folder(itemId).appendingPathComponent("resume.\(fileExtension)"), options: .atomic)
    }

    nonisolated static func removeResumeData(_ itemId: String) {
        if let file = resumeDataFile(itemId) { try? FileManager.default.removeItem(at: file) }
    }

    private func finishActive(_ itemId: String) {
        if active == itemId { active = nil }
        liveBytes[itemId] = nil
        lastReported.withLock { $0[itemId] = nil }
        tasks = tasks.filter { $0.value != itemId }
        persistTasks()
        pump()
    }

    /// The cover, kept beside the file so the row draws with no server.
    private func cacheArt(for record: WatchRecord) async {
        let file = Self.artFile(record.itemId)
        guard !FileManager.default.fileExists(atPath: file.path),
              let url = JellyfinClient.shared.imageURL(for: record.asItem, width: 200) else { return }
        var req = URLRequest(url: url)
        for (k, v) in JellyfinClient.shared.authHeaders() { req.setValue(v, forHTTPHeaderField: k) }
        guard let (data, response) = try? await NetworkPrivacy.session.data(for: req),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              !data.isEmpty else { return }
        try? data.write(to: file, options: .atomic)
        WatchImages.forget(record.itemId)
        changed()
    }

    // MARK: - The mirror

    /// Keep the phone's plan and act on it when there is a network.
    func apply(plan: WatchMirrorPlan) {
        if plan != self.plan {
            self.plan = plan
            UserDefaults.standard.set(try? JSONEncoder().encode(plan), forKey: "watch_plan")
            mirrorTask?.cancel()
            mirrorTask = nil
            mirrorGeneration += 1
        }
        // A plan that no longer names a playlist taken off here: the phone
        // has caught up, and its word counts again.
        let caughtUp = droppedPlaylists.keys.filter { !plan.playlistIds.contains($0) }
        let named = Set(plan.wants.map(\.key))
        let caughtUpWants = droppedWants.keys.filter { !named.contains($0) }
        if !caughtUp.isEmpty || !caughtUpWants.isEmpty {
            for id in caughtUp { droppedPlaylists[id] = nil }
            for key in caughtUpWants { droppedWants[key] = nil }
            persistDropped()
        }
        // What the phone asked for by itself and no longer does is dropped
        // from the queue; what already arrived stays until removed by hand.
        let planned = Set(plannedPlaylistIds)
        let wanted = Set(plan.bookIds + playlists.filter { planned.contains($0.id) || !$0.automatic }.flatMap(\.itemIds))
        for r in inFlight where r.automatic && !wanted.contains(r.itemId) && r.reasons.allSatisfy({ $0 == "book" || $0.hasPrefix("playlist:") }) {
            cancel(r.itemId)
        }
        mirror()
    }

    /// Fetch what the plan names and queue whatever is missing, and match
    /// every playlist on the watch to the server's — the plan's and those
    /// downloaded by hand alike. Books come with their chapters.
    ///
    /// `force` (Sync Now) matches every playlist whenever it was last
    /// looked at, and queues again any of its songs not on the watch.
    ///
    /// Not held back by `hasNetwork`: on a watch the path monitor reports
    /// no network all day (it is for audio streaming only there), and the
    /// playlists the phone sends need none.
    func mirror(force: Bool = false) {
        guard mirrorTask == nil, JellyfinClient.shared.isSignedIn else { return }
        let plan = plan
        let planned = plannedPlaylistIds
        let lists = planned + playlists.map(\.id).filter { !planned.contains($0) }
        guard !plan.bookIds.isEmpty || !lists.isEmpty || !plan.wants.isEmpty else { return }
        let generation = mirrorGeneration
        mirrorTask = Task {
            defer { if mirrorGeneration == generation { mirrorTask = nil } }
            let client = JellyfinClient.shared
            var queued = await checkWants(generation: generation)
            guard !Task.isCancelled else { return }
            let missingBooks = plan.bookIds.filter { record(for: $0) == nil }
            if !missingBooks.isEmpty {
                for id in missingBooks {
                    var book = phoneBooks[id]
                    if book == nil { book = try? await client.item(id) }
                    guard let book, book.isAudiobook else { continue }
                    guard !Task.isCancelled else { return }
                    queued += enqueue([book], reason: "book", automatic: true)
                }
            }
            for id in lists {
                let known = playlists.contains { $0.id == id }
                if !force, known, let at = playlistSyncedAt[id], Date().timeIntervalSince(at) < Self.playlistSyncInterval { continue }
                guard let added = await syncPlaylist(id, planned: planned.contains(id), force: force) else { continue }
                guard !Task.isCancelled else { return }
                queued += added
            }
            mirrorNote = queued > 0 ? "Queued \(queued) for the watch" : nil
            pump()
        }
    }

    /// The mirror's pass done, or `limit` gone by: what a background wake
    /// holds for, so the server's answer is heard and the phone asked.
    func mirrorSettled(within limit: Duration) async {
        let deadline = ContinuousClock.now + limit
        while mirrorTask != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// One playlist made to match the server's: songs added there are
    /// queued, and songs taken out there leave the watch — unless an album,
    /// another playlist or a tap of their own still keeps them. A song
    /// cancelled by hand is left off, except by `force` (Sync Now); any
    /// other song of the list with no record here is queued — a list can
    /// be saved with songs whose records never were, when the app is killed
    /// part-way, and those were once left off for good. Nil when the server
    /// couldn't be asked, or the list went while it was being asked.
    private func syncPlaylist(_ id: String, planned: Bool, force: Bool) async -> Int? {
        let songs: [BaseItem]
        var name: String?
        var imageTag: String?
        if let given = phoneLists[id] {
            // The phone's word, as fresh as anything the server would say.
            songs = given.songs
            name = given.name
            imageTag = given.imageTag
        } else {
            let client = JellyfinClient.shared
            guard let asked = try? await client.playlistItems(playlistId: id) else { return nil }
            songs = asked
            if let named = try? await client.item(id) {
                name = named.title
                imageTag = named.ImageTags?["Primary"]
            }
        }
        guard !Task.isCancelled else { return nil }
        // Looked at again after the waits: taken off meanwhile, it stays off.
        let existing = playlists.first { $0.id == id }
        guard existing != nil || (planned && plannedPlaylistIds.contains(id)) else { return nil }
        var list = existing ?? WatchPlaylist(id: id, name: "Playlist", itemIds: [], automatic: true)
        if let name {
            list.name = name
            list.imageTag = imageTag
        }
        let audio = songs.filter(\.isAudio)
        let before = Set(existing?.itemIds ?? [])
        let now = audio.map(\.Id)
        let gone = before.subtracting(now)
        list.itemIds = now
        if let i = playlists.firstIndex(where: { $0.id == id }) { playlists[i] = list } else { playlists.append(list) }
        playlistSyncedAt[id] = Date()
        savePlaylists()
        if !gone.isEmpty {
            WatchLog.note("downloads", "playlist \(id): \(gone.count) songs gone from the server's list")
            withdraw(reason: "playlist:\(id)", from: Array(gone))
        }
        if force, !declined.isDisjoint(with: now) {
            declined.subtract(now)
            persistDeclined()
        }
        let wanted = audio.filter { !declined.contains($0.Id) }
        let missing = wanted.filter { before.contains($0.Id) && record(for: $0.Id) == nil }.count
        if missing > 0 {
            WatchLog.note("downloads", "playlist \(id): \(missing) songs of the list had no record here; queued\(force ? " (sync now)" : "")")
        }
        let added = enqueue(wanted, reason: "playlist:\(id)", automatic: list.automatic)
        if existing != nil, added > 0 || !gone.isEmpty {
            WatchLog.note("downloads", "playlist \(id) matched to the server: \(added) queued, \(gone.count) gone")
        }
        return added
    }

    /// A playlist's songs as the phone found them. Matched now, in place of
    /// asking the server: a pass already waiting on the server is dropped
    /// for this one. Kept for later passes until the phone sends it again.
    func receivedFromPhone(playlist: WatchPlaylistContents) {
        phoneLists[playlist.id] = playlist
        playlistSyncedAt[playlist.id] = nil
        mirrorTask?.cancel()
        mirrorTask = nil
        mirrorGeneration += 1
        // Sync Now on the phone is Sync Now here: songs cancelled by hand
        // come back too.
        mirror(force: playlist.syncNow == true)
    }

    /// The books in progress as the phone found them: queued from these,
    /// not asked of the server.
    func receivedFromPhone(books: WatchBooksContents) {
        for book in books.books { phoneBooks[book.Id] = book }
        mirrorTask?.cancel()
        mirrorTask = nil
        mirrorGeneration += 1
        mirror()
    }

    /// Keep a whole playlist by hand: saved, and every song queued.
    func keep(playlist: BaseItem, songs: [BaseItem]) {
        var list = playlists.first { $0.id == playlist.Id }
            ?? WatchPlaylist(id: playlist.Id, name: playlist.title, itemIds: [], automatic: false)
        list.name = playlist.title
        list.itemIds = songs.map(\.Id)
        list.automatic = false
        list.imageTag = playlist.ImageTags?["Primary"]
        if let i = playlists.firstIndex(where: { $0.id == playlist.Id }) { playlists[i] = list } else { playlists.append(list) }
        playlistSyncedAt[playlist.Id] = Date()
        if droppedPlaylists.removeValue(forKey: playlist.Id) != nil { persistDropped() }
        savePlaylists()
        enqueue(songs, reason: "playlist:\(playlist.Id)")
    }

    // MARK: - What the phone is told

    /// The watch's storage as the phone lists it: a group per book, per
    /// playlist and per album, each byte counted once — a song in a kept
    /// playlist is the playlist's, not its album's.
    func inventory() -> WatchInventory {
        var groups: [WatchStorageGroup] = []
        for book in records where book.isAudiobook {
            groups.append(WatchStorageGroup(
                id: book.itemId, kind: .book, title: book.name, subtitle: book.artist,
                count: 1, bytes: book.bytes, complete: book.status == .complete ? 1 : 0
            ))
        }
        var claimed = Set<String>()
        for list in playlists {
            let members = list.itemIds.compactMap { record(for: $0) }
            claimed.formUnion(members.map(\.itemId))
            groups.append(WatchStorageGroup(
                id: list.id, kind: .playlist, title: list.name, subtitle: "\(list.itemIds.count) songs",
                count: list.itemIds.count, bytes: members.reduce(0) { $0 + $1.bytes },
                complete: members.filter { $0.status == .complete }.count
            ))
        }
        var byAlbum: [String: [WatchRecord]] = [:]
        var loose: [WatchRecord] = []
        for song in records where !song.isAudiobook && !claimed.contains(song.itemId) {
            if let albumId = song.albumId, !albumId.isEmpty { byAlbum[albumId, default: []].append(song) } else { loose.append(song) }
        }
        for (albumId, songs) in byAlbum {
            groups.append(WatchStorageGroup(
                id: albumId, kind: .album, title: songs[0].album ?? "Album", subtitle: songs[0].artist,
                count: songs.count, bytes: songs.reduce(0) { $0 + $1.bytes },
                complete: songs.filter { $0.status == .complete }.count
            ))
        }
        if !loose.isEmpty {
            groups.append(WatchStorageGroup(
                id: "songs", kind: .songs, title: "Songs", subtitle: nil,
                count: loose.count, bytes: loose.reduce(0) { $0 + $1.bytes },
                complete: loose.filter { $0.status == .complete }.count
            ))
        }
        groups.sort { a, b in
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        var inventory = WatchInventory(
            groups: groups, itemCount: complete.count, totalBytes: totalBytes,
            freeBytes: Self.freeBytes(), inFlight: inFlight.count
        )
        // Kept under the size a message may be.
        while let data = try? JSONEncoder().encode(inventory), data.count > 50_000, !inventory.groups.isEmpty {
            inventory.groups.removeLast()
            inventory.truncated = true
        }
        return inventory
    }

    /// A delete asked for from the phone.
    func delete(group kind: WatchStorageGroup.Kind, id: String) {
        switch kind {
        case .book: deleteBook(id)
        case .album: deleteAlbum(id)
        case .playlist: deletePlaylist(id, fromPhone: true)
        case .songs: deleteLooseSongs()
        }
    }

    /// A download asked for from the phone: fetch what it names and queue it.
    func download(_ request: WatchDownloadRequest) async {
        guard let contents = await lookUp(request) else { return }
        keep(request, items: contents.items)
    }

    /// A download from the phone, with what it comes to — looked up there,
    /// or here by `download(_:)` when the phone couldn't. The want is
    /// written down with its items, and checked on every pass from now on
    /// until it is taken off — see `checkWants`.
    func keep(_ request: WatchDownloadRequest, items: [BaseItem]) {
        if request.kind == .playlist {
            var list = BaseItem()
            list.Id = request.id
            list.Name = request.title
            list.type = "Playlist"
            keep(playlist: list, songs: items)
            return
        }
        let audio = items.filter(\.isAudio)
        wantContents[request.key] = WatchDownloadContents(request: request, items: audio.map(\.forWatch))
        saveWants()
        // Asked for again: a song cancelled from it last time is wanted now.
        let ids = Set(audio.map(\.Id))
        if !declined.isDisjoint(with: ids) {
            declined.subtract(ids)
            persistDeclined()
        }
        for id in ids { wantRetriedAt[id] = nil }
        if droppedWants.removeValue(forKey: request.key) != nil { persistDropped() }
        enqueue(audio, reason: request.reason)
    }
}

#if DEBUG
// MARK: - Unit-test seams (DEBUG only; nothing here runs unless a test sets it)

extension WatchDownloads {
    /// Unit tests only: the room the watch reports, in place of the disk's.
    nonisolated(unsafe) static var testFreeBytes: Int64?

    /// Unit tests only: the network as if the path monitor had said so, and
    /// held there (the monitor's later word is ignored until `testReset`).
    /// Unit tests only: as if the app had launched just now.
    func testSetJustLaunched() {
        launchedAt = Date()
    }

    func testSetNetwork(known: Bool = true, up: Bool, wifi: Bool) {
        testPinsNetwork = true
        pathKnown = known
        hasNetwork = up
        isOnWiFi = wifi
    }

    /// Unit tests only: change a record in place, as time or the disk would
    /// have (an ask made an hour ago, a file gone).
    func testUpdate(_ itemId: String, _ change: (inout WatchRecord) -> Void) {
        guard let i = byId[itemId] else { return }
        change(&records[i])
        changed()
    }

    /// Unit tests only: a record gone with its list none the wiser — what a
    /// kill part-way through queueing a long playlist leaves behind.
    func testLoseRecord(_ itemId: String) {
        try? FileManager.default.removeItem(at: Self.folder(itemId))
        guard let i = byId[itemId] else { return }
        records.remove(at: i)
        reindex()
    }

    /// Unit tests only: when a want's item was last queued again.
    func testSetWantRetried(_ itemId: String, at date: Date?) { wantRetriedAt[itemId] = date }

    /// Unit tests only: when a want was taken off here.
    func testSetDroppedWant(_ key: String, at date: Date?) { droppedWants[key] = date }

    /// Unit tests only: the items cancelled by hand while a want names them.
    var testDeclined: Set<String> { declined }

    /// Unit tests only: what each want comes to, as kept on disk.
    var testWantContents: [String: WatchDownloadContents] { wantContents }

    /// Unit tests only: forget everything — records, files, playlists, the
    /// plan, the wants and every note kept about them — and stop holding
    /// the network.
    func testReset() {
        // Tests run long after the launch moment unless one says otherwise.
        launchedAt = .distantPast
        lookedAgainAfterLaunch = true
        cancelActiveTask()
        mirrorTask?.cancel()
        mirrorTask = nil
        mirrorGeneration += 1
        indexTask?.cancel()
        Self.indexGeneration.withLock { $0 += 1 }
        Self.metaGeneration.withLock { $0 = [:] }
        try? FileManager.default.removeItem(at: Self.root)
        records = []
        reindex()
        playlists = []
        liveBytes = [:]
        partials = [:]
        partialsToldAt = .distantPast
        plan = WatchMirrorPlan()
        mirrorNote = nil
        phoneLists = [:]
        phoneBooks = [:]
        phoneGaveUp = [:]
        ownRetryAt = [:]
        ownNetworkFailures = [:]
        ownRetryWake?.cancel()
        ownRouteProbedAt = .distantPast
        testProbesOwnRoute = false
        phoneWorking = []
        playlistSyncedAt = [:]
        droppedPlaylists = [:]
        wantContents = [:]
        droppedWants = [:]
        declined = []
        wantRetriedAt = [:]
        pendingItems = [:]
        relayReasks = [:]
        tasks = [:]
        lastReported.withLock { $0 = [:] }
        for key in ["watch_tasks", "watch_plan", "watch_dropped_playlists", "watch_dropped_wants", "watch_declined_items"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        testPinsNetwork = false
        testHoldsOwnTransfers = false
        Self.testFreeBytes = nil
        changed()
    }
}
#endif

// MARK: - URLSession delegate

extension WatchDownloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let itemId = taskItem(downloadTask) else { return }
        // The session reports every chunk; the rings and bars need a step
        // of half a percent or so, and every report redraws the pages.
        let step = max(Int64(65_536), totalBytesExpectedToWrite / 200)
        let due = lastReported.withLock { last -> Bool in
            let previous = last[itemId] ?? 0
            let finished = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
            guard finished || totalBytesWritten - previous >= step else { return false }
            last[itemId] = totalBytesWritten
            return true
        }
        guard due else { return }
        // A line every tenth of the way, with the memory left: the number
        // a download that died part-way is judged by.
        let tenth = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite / 10 : Int64(8 * 1024 * 1024)
        if tenth > 0, (totalBytesWritten - bytesWritten) / tenth != totalBytesWritten / tenth {
            WatchLog.note("downloads", "\(itemId) at \(totalBytesWritten / 1024)KB of \(totalBytesExpectedToWrite / 1024)KB, \(WatchLog.memory)")
        }
        Task { @MainActor in
            let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (self.liveBytes[itemId]?.expected ?? 0)
            self.liveBytes[itemId] = (totalBytesWritten, expected)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let itemId = taskItem(downloadTask) else {
            try? FileManager.default.removeItem(at: location)
            return
        }
        // Moved here and now: the system deletes the temporary file when this
        // returns.
        let folder = Self.folder(itemId)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("audio.\(downloadTask.taskDescription ?? "m4a")")
        try? FileManager.default.removeItem(at: destination)
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        var moved = false
        if (200..<300).contains(status) {
            moved = (try? FileManager.default.moveItem(at: location, to: destination)) != nil
        }
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? 0
        WatchLog.note("downloads", "\(itemId) finished: HTTP \(status), \(bytes / 1024)KB, moved=\(moved), \(WatchLog.memory)")
        Task { @MainActor in
            if moved {
                await self.landed(itemId: itemId, at: destination, bytes: bytes)
            } else {
                if status == 401 { JellyfinClient.shared.noteSignInRefused() }
                self.failed(
                    itemId: itemId,
                    message: status == 401 ? "The watch's sign-in was refused" : (status == 404 ? "It is no longer on the server" : "Server error \(status)"),
                    kind: status == 404 ? .permanent : .server
                )
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        guard let itemId = taskItem(task) else { return }
        let code = (error as? URLError)?.code
        WatchLog.error("downloads", "\(itemId) task ended: \(error.localizedDescription) (\(code.map { String($0.rawValue) } ?? "?"))")
        // Cut off part-way, the system may hand back the way to carry on.
        if code != .cancelled, let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data, !resume.isEmpty {
            Self.keepResumeData(resume, itemId: itemId, fileExtension: task.taskDescription ?? "m4a")
        }
        Task { @MainActor in
            if code == .cancelled { self.finishActive(itemId); return }
            self.failed(itemId: itemId, message: error.localizedDescription, kind: code == nil ? .server : .network)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in self.releaseBackgroundWake() }
    }
}
