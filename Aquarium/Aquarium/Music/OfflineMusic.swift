//  Music with no server: what is known about the songs on this device, and
//  the smart features rebuilt on top of that.
//
//  Everything clever in the Music tab is the server's doing — it builds the
//  Instant Mix, it knows what was played most, it answers a smart playlist's
//  rule. With the server gone, the only music there is to play is what was
//  downloaded, and a `DownloadRecord` knows a song's name, album and artist
//  and nothing else: no genres, no play count, no star. That is enough to
//  list it and not enough to choose from it.
//
//  So two things live here. `OfflineMusicIndex` keeps the missing facts for
//  every downloaded song in one small file, filled in while there is a server
//  to ask and kept current by what is played on this device. `OfflineMusic`
//  answers the questions the server would have — a mix like this, the most
//  played, this rule, this search — from the downloads and those facts.
//
//  The facts are a sidecar rather than new fields on `DownloadRecord` on
//  purpose: a record is written once per song into its own meta.json, and a
//  refresh of three thousand play counts should be one file, not three
//  thousand.

import Foundation
import os
import Observation

#if !os(tvOS)

// MARK: - Facts

/// What a downloaded song's record doesn't say.
struct SongFacts: Codable, Hashable, Sendable {
    var genres: [String] = []
    var artists: [NameGuidPair] = []
    var albumArtists: [NameGuidPair] = []
    var favorite = false
    var playCount = 0
    var lastPlayed: Date?
    /// When the song was added to the library, as opposed to this device.
    var dateCreated: Date?
    var hasLyrics = false
    /// A star given or taken with no server in reach, still to be sent.
    var pendingFavorite: Bool?
    /// Nil until the server has been asked about this song at least once.
    var refreshedAt: Date?

    init() {}

    /// Key by key, for the reason `DownloadRecord` does it: the synthesised
    /// decoder throws on a missing key, and one field added later would
    /// empty the index written by the version before.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        genres = try c.decodeIfPresent([String].self, forKey: .genres) ?? []
        artists = try c.decodeIfPresent([NameGuidPair].self, forKey: .artists) ?? []
        albumArtists = try c.decodeIfPresent([NameGuidPair].self, forKey: .albumArtists) ?? []
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        lastPlayed = try c.decodeIfPresent(Date.self, forKey: .lastPlayed)
        dateCreated = try c.decodeIfPresent(Date.self, forKey: .dateCreated)
        hasLyrics = try c.decodeIfPresent(Bool.self, forKey: .hasLyrics) ?? false
        pendingFavorite = try c.decodeIfPresent(Bool.self, forKey: .pendingFavorite)
        refreshedAt = try c.decodeIfPresent(Date.self, forKey: .refreshedAt)
    }
}

/// One of the server's playlists, as it stood when last asked: its name and
/// the songs in it, in order. Offline it lists whichever of those are here.
struct SavedPlaylist: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var itemIds: [String]
}

/// The facts for every downloaded song, and the account's playlists, on disk
/// as one file per account.
///
/// Per account, because most of it is one account's: its stars, its play
/// counts, its playlists, and which of those it downloads whole. The files
/// are the device's, but kept in one index for everybody, the second
/// account to sign in saw the first one's stars, sent a star the first had
/// given offline to the server as its own, and lost the first one's
/// followed playlists the moment the server said it had never heard of
/// them. The index in memory is the signed-in account's, swapped when the
/// account changes (`syncAccount`).
@MainActor
@Observable
final class OfflineMusicIndex {
    static let shared = OfflineMusicIndex()

    private(set) var facts: [String: SongFacts] = [:]
    private(set) var playlists: [SavedPlaylist] = []
    /// The playlists downloaded whole, each with the songs it had when its
    /// new ones were last queued. A song that turns up in one later is
    /// downloaded on the refresh; one taken out is left where it is.
    @ObservationIgnored private var followed: [String: [String]] = [:]
    /// Bumped on every change, for pages that want to redraw from it.
    private(set) var revision = 0

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// When everything was last read back in full. Kept across launches: a
    /// full read is a request per fifty songs, and a launch is not a reason.
    @ObservationIgnored private var lastRefresh: Date? {
        get { UserDefaults.standard.object(forKey: refreshedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: refreshedKey) }
    }

    private var refreshedKey: String {
        account.map { "music_index_refreshed|\($0)" } ?? "music_index_refreshed"
    }

    /// The account (`SavedSession.accountKey`) what is in memory belongs to.
    @ObservationIgnored private var account: String?
    /// Something changed since the file was last written.
    @ObservationIgnored private var unsaved = false

    private nonisolated static var folder: URL {
        let dir = AppDirectory.url(.applicationSupportDirectory)
            // the pre-Aquarium name, kept so what is already on disk is found
            .appendingPathComponent("FellyJin", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The one file there was before the index was kept per account. It is
    /// taken over by the first account to open the index after that, and it
    /// is where the index is kept while nobody is signed in.
    private nonisolated static var sharedFile: URL { folder.appendingPathComponent("MusicIndex.json") }

    /// An account's own file: named for the account without spelling its
    /// server's address out in a file name.
    nonisolated static func file(for account: String?) -> URL {
        guard let account else { return sharedFile }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in account.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return folder.appendingPathComponent("MusicIndex-\(String(hash, radix: 16)).json")
    }

    /// Read an account's index off the main actor. An account with no file
    /// of its own yet takes over the one from before there were any.
    private nonisolated static func read(for account: String?) -> Task<Saved?, Never> {
        Task.detached(priority: .userInitiated) {
            // Behind any write still on its way: an account switched away
            // from and straight back reads what it had just before.
            writer.sync {}
            let mine = file(for: account)
            if account != nil, !FileManager.default.fileExists(atPath: mine.path),
               FileManager.default.fileExists(atPath: sharedFile.path) {
                try? FileManager.default.moveItem(at: sharedFile, to: mine)
            }
            guard let data = try? Data(contentsOf: mine) else { return nil }
            return try? JSONDecoder().decode(Saved.self, from: data)
        }
    }

    private struct Saved: Codable, Sendable {
        var facts: [String: SongFacts]?
        var playlists: [SavedPlaylist]?
        var followed: [String: [String]]?
    }

    /// The file being read, until it has been. Read off the main actor: the
    /// index is first touched at launch, and for a few thousand songs with
    /// their genres and artists it is a decode worth not waiting on.
    @ObservationIgnored private var loading: Task<Saved?, Never>?
    /// Changes asked for before the file was in, applied on top of it once it
    /// is. Applied to an empty index instead, a play counted in that moment
    /// would start from nought and the next save would write that over the
    /// real count.
    @ObservationIgnored private var waitingChanges: [@MainActor () -> Void] = []

    private init() {
        account = Preferences.shared.session?.accountKey
        loading = Self.read(for: account)
        watchAccount()
        Task { await self.ensureLoaded() }
    }

    /// Told when the signed-in account changes, so a page showing the index
    /// is redrawn with the new account's and not left on the old one's.
    private func watchAccount() {
        withObservationTracking {
            _ = Preferences.shared.session?.accountKey
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncAccount()
                self.watchAccount()
                await self.ensureLoaded()
            }
        }
    }

    /// Make what is in memory the signed-in account's. What the leaving
    /// account had not yet saved is written to its own file first; then the
    /// index is emptied and the arriving account's file is read. Called
    /// before anything is written or refreshed, as well as when the change
    /// is seen, so nothing of one account's is ever noted under another's.
    private func syncAccount() {
        let now = Preferences.shared.session?.accountKey
        guard now != account else { return }
        saveTask?.cancel()
        saveTask = nil
        if unsaved, loading == nil { write(to: account) }
        refreshTask?.cancel()
        refreshTask = nil
        account = now
        facts = [:]
        playlists = []
        followed = [:]
        // Asked for under the account that has gone.
        waitingChanges = []
        loading = Self.read(for: now)
        revision += 1
    }

    private func write(to account: String?) {
        unsaved = false
        let snapshot = Saved(facts: facts, playlists: playlists, followed: followed)
        let file = Self.file(for: account)
        Self.writer.async {
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
        }
    }

    /// One queue for every write, so two of the same file land in order.
    private nonisolated static let writer = DispatchQueue(label: "Aquarium.musicIndex", qos: .utility)

    /// Waits for the file, and applies it and anything that queued behind it.
    func ensureLoaded() async {
        syncAccount()
        guard let loading else { return }
        let saved = await loading.value
        // Another caller got here first, or the account changed meanwhile
        // and this was the last one's file.
        guard self.loading == loading else {
            if self.loading != nil { await ensureLoaded() }
            return
        }
        self.loading = nil
        if let saved {
            facts = saved.facts ?? [:]
            playlists = saved.playlists ?? []
            followed = saved.followed ?? [:]
        }
        let queued = waitingChanges
        waitingChanges = []
        for change in queued { change() }
        revision += 1
    }

    /// Runs `change` now, or once the file is in.
    private func whenLoaded(_ change: @escaping @MainActor () -> Void) {
        syncAccount()
        if loading == nil {
            change()
        } else {
            waitingChanges.append(change)
        }
    }

    // MARK: Writing

    /// Take what the server says about these songs. Counts only ever go up
    /// here: a play made on this device with no server to tell is one the
    /// server never counted, and its lower number would erase it.
    func note(_ items: [BaseItem]) {
        whenLoaded { [self] in apply(items) }
    }

    private func apply(_ items: [BaseItem]) {
        var changed = false
        for item in items where item.isSong {
            var f = facts[item.Id] ?? SongFacts()
            let before = f
            if let genres = item.Genres ?? item.GenreItems?.compactMap(\.Name), !genres.isEmpty { f.genres = genres }
            if let artists = item.ArtistItems, !artists.isEmpty { f.artists = artists }
            if let albumArtists = item.AlbumArtists, !albumArtists.isEmpty { f.albumArtists = albumArtists }
            if let data = item.UserData {
                if f.pendingFavorite == nil { f.favorite = data.isFavorite }
                f.playCount = max(f.playCount, data.PlayCount ?? 0)
                if let played = Format.parseDate(data.LastPlayedDate), played > (f.lastPlayed ?? .distantPast) {
                    f.lastPlayed = played
                }
            }
            if let added = Format.parseDate(item.DateCreated) { f.dateCreated = added }
            if let lyrics = item.HasLyrics { f.hasLyrics = lyrics }
            // Compared before the stamp below is set, or every refresh would
            // read as a change — `refreshedAt` always differs — and touch the
            // file and the revision for nothing. `facts` still takes the new
            // stamp either way, so a song already known isn't asked about again
            // this session even when nothing else about it moved.
            let contentChanged = f != before
            f.refreshedAt = Date()
            facts[item.Id] = f
            if contentChanged { changed = true }
        }
        if changed { touch() }
    }

    /// A song finished playing on this device. Only songs that are kept here
    /// are counted; the rest are the server's to remember.
    func notePlayed(_ itemId: String) {
        guard DownloadManager.shared.record(for: itemId) != nil else { return }
        let when = Date()
        whenLoaded { [self] in
            var f = facts[itemId] ?? SongFacts()
            f.playCount += 1
            f.lastPlayed = when
            facts[itemId] = f
            touch()
        }
    }

    /// This playlist was downloaded whole, with these songs in it.
    func follow(playlist id: String, itemIds: [String]) {
        whenLoaded { [self] in
            followed[id] = itemIds
            touch()
        }
    }

    func setFavorite(_ itemId: String, _ favorite: Bool, pending: Bool) {
        whenLoaded { [self] in
            var f = facts[itemId] ?? SongFacts()
            f.favorite = favorite
            f.pendingFavorite = pending ? favorite : nil
            facts[itemId] = f
            touch()
        }
    }

    private func touch() {
        revision += 1
        unsaved = true
        saveTask?.cancel()
        let mine = account
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            // A change of account has already written this (`syncAccount`).
            guard !Task.isCancelled, let self, self.account == mine, self.unsaved else { return }
            self.write(to: mine)
        }
    }

    // MARK: Refreshing

    private var downloadedSongIds: [String] {
        DownloadManager.shared.records
            .filter { $0.type == "Audio" && $0.status == .complete }
            .map(\.itemId)
    }

    private var downloadedBookIds: [String] {
        DownloadManager.shared.records
            .filter { $0.type == "AudioBook" && $0.status == .complete }
            .map(\.itemId)
    }

    /// Bring the facts up to date while there is a server to ask: send the
    /// stars that were waiting, then read back genres, counts and stars for
    /// everything downloaded — refreshing each download's name, album and
    /// cover on the way — and keep the words of any song that has them.
    ///
    /// Asked for at launch, on the way back online and after a download
    /// lands. It does the full read a few times a day at most; in between it
    /// only asks about songs it has never asked about.
    func refresh(force: Bool = false) async {
        await ensureLoaded()
        if let running = refreshTask { return await running.value }
        let task = Task { await runRefresh(force: force) }
        refreshTask = task
        await task.value
        // Not the one a change of account started meanwhile.
        if refreshTask == task { refreshTask = nil }
    }

    private func runRefresh(force: Bool) async {
        let client = JellyfinClient.shared
        guard client.isSignedIn, !client.isOffline else { return }
        // Everything below is asked as one account and kept as that
        // account's: an answer that comes back after the account has
        // changed is dropped, not written into the next one's index.
        let mine = account
        func still() -> Bool { mine == account && mine == client.session?.accountKey && !Task.isCancelled }
        guard still() else { return }

        for (id, f) in facts {
            guard let wanted = f.pendingFavorite else { continue }
            let sent = (try? await client.setFavorite(id, favorite: wanted)) != nil
            guard still() else { return }
            if sent {
                facts[id]?.pendingFavorite = nil
                touch()
            }
        }

        let ids = downloadedSongIds
        let kept = Set(ids)
        let stale = facts.keys.filter { !kept.contains($0) && facts[$0]?.pendingFavorite == nil }
        if !stale.isEmpty {
            for id in stale { facts[id] = nil }
            touch()
        }

        let due = force || lastRefresh.map { Date().timeIntervalSince($0) > 6 * 3600 } ?? true

        // A book's page is its chapters and its blurb, neither of which a
        // download record carries: the whole item is kept beside the file —
        // and kept again on the full read, so a blurb or a chapter list
        // corrected on the server reaches the copy here.
        let books = downloadedBookIds
        for id in books where due || !OfflineBooks.isKept(id) {
            guard still(), !client.isOffline else { break }
            if let full = try? await client.musicItem(id) { OfflineBooks.keep(full) }
        }
        guard still() else { return }

        // Through the download manager rather than straight to the server:
        // the same answer refreshes each download's own description — its
        // name, its album, its cover — on the way past (`DownloadManager.
        // describe`). The books ride along on the full read for that reason
        // alone; `note` has no use for them.
        //
        // Asked fifty at a time here, each on its own: a server that fails
        // one request of many would otherwise cost the whole read, and with
        // it the playlists and the lyrics below. A song in a fifty that
        // failed keeps no fresh stamp and is asked about again next time.
        let wanted = due ? ids + books : ids.filter { facts[$0]?.refreshedAt == nil }
        for start in stride(from: 0, to: wanted.count, by: 50) {
            guard still(), !client.isOffline else { break }
            let chunk = Array(wanted[start..<min(start + 50, wanted.count)])
            if let items = try? await DownloadManager.shared.describe(ids: chunk), still() { note(items) }
        }
        guard still() else { return }

        if due {
            lastRefresh = Date()
            // The playlists, and which songs are in each. Only the ones with
            // something downloaded in them are any use offline, but which
            // those are changes with every download, so all are kept.
            if let lists = try? await client.audioPlaylists() {
                guard still() else { return }
                var saved: [SavedPlaylist] = []
                var added: [String: [BaseItem]] = [:]
                for list in lists {
                    guard let entries = try? await client.playlistItems(playlistId: list.Id) else { continue }
                    guard still() else { return }
                    saved.append(SavedPlaylist(id: list.Id, name: list.title, itemIds: entries.map(\.Id)))
                    if let before = followed[list.Id].map({ Set($0) }) {
                        // Every song of it gone from the device: the person
                        // deleted the playlist's downloads, and wants no more
                        // of it. Followed regardless, its new songs kept
                        // arriving every six hours with nothing to stop them.
                        guard before.contains(where: { DownloadManager.shared.record(for: $0) != nil }) else {
                            followed[list.Id] = nil
                            touch()
                            continue
                        }
                        added[list.Id] = entries.filter { !before.contains($0.Id) }
                    }
                }
                if saved != playlists {
                    playlists = saved
                    touch()
                }
                // A followed playlist the server no longer has is let go; one
                // that only failed to list this time is kept for the next.
                let present = Set(lists.map(\.Id))
                for id in followed.keys where !present.contains(id) {
                    followed[id] = nil
                    touch()
                }
                await fetchAdded(added, in: saved)
                guard still() else { return }
            }
        }

        // The words, for downloaded songs that have them and haven't had them
        // kept yet. One request each, once.
        for id in ids where facts[id]?.hasLyrics == true && !OfflineLyrics.isKept(id) {
            guard still(), !client.isOffline else { break }
            if let found = try? await client.lyrics(itemId: id) { OfflineLyrics.keep(found, for: id) }
        }
    }
}

extension OfflineMusicIndex {
    /// Queue the songs added to followed playlists since they were last
    /// looked at, as the original file like the rest of them. Each playlist's
    /// record moves on to what it holds now, less any song that couldn't be
    /// queued — that one is tried again on the next refresh rather than
    /// forgotten. A playlist whose new songs don't fit on the device is left
    /// as it was, to be tried again too.
    fileprivate func fetchAdded(_ added: [String: [BaseItem]], in saved: [SavedPlaylist]) async {
        // An account the server won't let download any more: its playlists
        // are left as they were, their new songs to be fetched once it may.
        guard DownloadManager.shared.mayDownload else { return }
        let mine = account
        for (id, songs) in added {
            guard !Task.isCancelled, !JellyfinClient.shared.isOffline, mine == account else { return }
            guard let list = saved.first(where: { $0.id == id }) else { continue }
            let now = list.itemIds
            let fresh = songs.filter { DownloadManager.shared.record(for: $0.Id) == nil }
            var missed = Set<String>()
            if !fresh.isEmpty {
                let (full, _) = await MusicFiles.withSources(fresh)
                guard mine == account else { return }
                let got = Set(full.map(\.Id))
                missed = Set(fresh.map(\.Id)).subtracting(got)
                if let verdict = DownloadManager.checkSpace(for: full, quality: MusicFiles.quality), !verdict.fits {
                    // Said, once for each playlist each time it is looked at
                    // (a few times a day): left unsaid, a playlist kept on
                    // the device simply stopped keeping up, with nothing to
                    // show why.
                    AppModel.shared.toast(Self.noRoomNote(playlist: list.name, songs: full.count, verdict: verdict), tone: .error)
                    continue
                }
                note(full)
                DownloadManager.shared.enqueue(items: full, quality: MusicFiles.quality)
            }
            let next = now.filter { !missed.contains($0) }
            if followed[id] != next {
                followed[id] = next
                touch()
            }
        }
    }
}

extension OfflineMusicIndex {
    /// What is said when a followed playlist's new songs don't fit.
    nonisolated static func noRoomNote(playlist: String, songs: Int, verdict: DownloadManager.SpaceVerdict) -> String {
        let what = songs == 1 ? "1 new song in \(playlist) wasn't downloaded"
            : "\(songs) new songs in \(playlist) weren't downloaded"
        return "\(what): \(songs == 1 ? "it needs" : "they need") about \(Format.bytes(verdict.needed)) and there is \(Format.bytes(verdict.free)) free."
    }
}

// MARK: - Songs with their files

/// What a music download needs before it can be queued. Here rather than
/// beside `MusicDownloads`, which is iPhone and iPad only, because the
/// index's refresh queues the songs added to a followed playlist too.
enum MusicFiles {
    /// Music is always asked for as the original file — see `MusicDownloads`.
    @MainActor
    static var quality: DownloadQuality {
        DownloadQualities.all.first { $0.original } ?? DownloadQualities.all[0]
    }

    /// These songs with their media sources, and how many couldn't be given
    /// them. The list query leaves MediaSources out, and the download needs
    /// the container to decide file-or-encode — a song queued without them
    /// can't be fetched as its file and comes down as a 256k stream while
    /// labelled Original, so one still lacking them is left out and counted.
    ///
    /// Fetched fifty to a request rather than a request per song, which for
    /// an album was a dozen round trips before anything queued. Each fifty
    /// stands alone: one that fails is asked again once, and only if it fails
    /// again are its songs asked for one at a time — a single failed request
    /// used to throw away every other answer and fall back to hundreds. A
    /// song a batch that did answer left out is one the server has no file
    /// for, and asking again on its own won't find one.
    @MainActor
    static func withSources(_ songs: [BaseItem]) async -> (full: [BaseItem], missing: Int) {
        let client = JellyfinClient.shared
        let lacking = songs.filter { $0.MediaSources?.isEmpty != false }.map(\.Id)
        var fetched: [String: BaseItem] = [:]
        var unanswered = Set<String>()
        for start in stride(from: 0, to: lacking.count, by: 50) {
            let chunk = Array(lacking[start..<min(start + 50, lacking.count)])
            var batch = try? await client.songs(ids: chunk, detail: true)
            if batch == nil, !Task.isCancelled { batch = try? await client.songs(ids: chunk, detail: true) }
            guard let batch else {
                unanswered.formUnion(chunk)
                continue
            }
            for item in batch where item.MediaSources?.isEmpty == false { fetched[item.Id] = item }
        }
        var full: [BaseItem] = []
        var missing = 0
        for song in songs {
            if song.MediaSources?.isEmpty == false {
                full.append(song)
            } else if let found = fetched[song.Id] {
                full.append(found)
            } else if unanswered.contains(song.Id), !Task.isCancelled,
                      let single = try? await client.musicItem(song.Id), single.MediaSources?.isEmpty == false {
                full.append(single)
            } else {
                missing += 1
            }
        }
        return (full, missing)
    }
}

// MARK: - Lyrics on disk

/// A downloaded song's words, kept in its download folder so they go when it
/// does.
enum OfflineLyrics {
    private static func file(_ itemId: String) -> URL {
        DownloadManager.folderPath(for: itemId).appendingPathComponent("lyrics.json")
    }

    static func isKept(_ itemId: String) -> Bool {
        FileManager.default.fileExists(atPath: file(itemId).path)
    }

    /// Only for songs that are on this device: the folder is the download's.
    static func keep(_ lyrics: LyricsResponse, for itemId: String) {
        let folder = DownloadManager.folderPath(for: itemId)
        guard FileManager.default.fileExists(atPath: folder.path), !lyrics.lines.isEmpty,
              let data = try? JSONEncoder().encode(lyrics) else { return }
        try? data.write(to: file(itemId), options: .atomic)
    }

    static func load(_ itemId: String) -> LyricsResponse? {
        guard let data = try? Data(contentsOf: file(itemId)) else { return nil }
        return try? JSONDecoder().decode(LyricsResponse.self, from: data)
    }
}

// MARK: - Audiobooks on disk

/// A downloaded audiobook's full item — chapters, blurb, author — kept in its
/// download folder. The record beside it has the one thing that changes: how
/// far in the listener is.
enum OfflineBooks {
    private static func file(_ itemId: String) -> URL {
        DownloadManager.folderPath(for: itemId).appendingPathComponent("item.json")
    }

    static func isKept(_ itemId: String) -> Bool {
        FileManager.default.fileExists(atPath: file(itemId).path)
    }

    static func keep(_ book: BaseItem) {
        guard book.isAudiobook else { return }
        var slim = book
        slim.MediaSources = nil
        slim.UserData = nil
        let folder = DownloadManager.folderPath(for: book.Id)
        // The folder is made when the transfer starts, which may be after
        // this is called for a book that was only just queued.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(slim) { try? data.write(to: file(book.Id), options: .atomic) }
        revision.withLock { $0 &+= 1 }
    }

    /// Bumped whenever a book's saved item is written, so the list built from
    /// them knows to read them again. See `OfflineMusic.books`.
    static let revision = OSAllocatedUnfairLock(initialState: 0)

    static func saved(_ itemId: String) -> BaseItem? {
        guard let data = try? Data(contentsOf: file(itemId)) else { return nil }
        return try? JSONDecoder().decode(BaseItem.self, from: data)
    }
}

// MARK: - The library on this device

/// The questions the Music tab asks the server, answered from downloads.
@MainActor
enum OfflineMusic {
    /// Every downloaded song, as an item that carries what the index knows:
    /// its genres, its artists by id, its star and its play count. Rows, menus
    /// and the mix below all read those the way they would a server item's.
    ///
    /// Built once per change rather than on every access. The Discover page
    /// alone read it six times per load — each a pass over every download,
    /// an item built per song and its artwork looked for on disk — and loaded
    /// again every time a song finished. Both sources are still read on a
    /// cache hit, so a view asking is told when either changes.
    static var songs: [BaseItem] {
        let downloads = DownloadManager.shared
        let index = OfflineMusicIndex.shared
        let records = downloads.records
        let facts = index.facts
        let key = SongsKey(records: downloads.recordsRevision, facts: index.revision)
        if let builtSongs, builtSongs.key == key { return builtSongs.songs }
        let songs = records
            .filter { $0.type == "Audio" && $0.status == .complete }
            .map { item($0, facts: facts[$0.itemId]) }
        builtSongs = (key, songs)
        return songs
    }

    private struct SongsKey: Equatable {
        var records: Int
        var facts: Int
    }

    private static var builtSongs: (key: SongsKey, songs: [BaseItem])?

    static var hasSongs: Bool {
        DownloadManager.shared.records.contains { $0.type == "Audio" && $0.status == .complete }
    }

    private static let playedStamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static func item(_ record: DownloadRecord, facts: SongFacts?) -> BaseItem {
        var item = record.asItem
        guard let facts else { return item }
        if !facts.genres.isEmpty { item.Genres = facts.genres }
        if !facts.artists.isEmpty {
            item.ArtistItems = facts.artists
            item.Artists = facts.artists.compactMap(\.Name)
        }
        if !facts.albumArtists.isEmpty { item.AlbumArtists = facts.albumArtists }
        var data = item.UserData ?? UserData()
        data.IsFavorite = facts.favorite
        data.PlayCount = facts.playCount
        data.Played = facts.playCount > 0 || record.played
        // When it was last heard, the way the server would say it: Rediscover
        // leaves out what was played lately by reading this, and without it
        // every downloaded song counted as forgotten.
        if let heard = facts.lastPlayed { data.LastPlayedDate = Self.playedStamp.string(from: heard) }
        item.UserData = data
        item.HasLyrics = facts.hasLyrics
        return item
    }

    private static func facts(_ song: BaseItem) -> SongFacts { OfflineMusicIndex.shared.facts[song.Id] ?? SongFacts() }

    // MARK: Shelves

    static func recentlyPlayed(limit: Int = 40) -> [BaseItem] {
        songs.filter { facts($0).lastPlayed != nil }
            .sorted { (facts($0).lastPlayed ?? .distantPast) > (facts($1).lastPlayed ?? .distantPast) }
            .prefix(limit).map { $0 }
    }

    static func mostPlayed(limit: Int = 40) -> [BaseItem] {
        songs.filter { facts($0).playCount > 0 }
            .sorted { facts($0).playCount > facts($1).playCount }
            .prefix(limit).map { $0 }
    }

    static func favorites() -> [BaseItem] {
        songs.filter { facts($0).favorite }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Albums in the order they arrived on this device, newest first.
    static func recentlyDownloadedAlbums(limit: Int = 20) -> [BaseItem] {
        let index = OfflineMusicIndex.shared.facts
        return DownloadManager.shared.records
            .filter { $0.type == "Audio" && $0.status == .complete }
            .sorted { $0.createdAt > $1.createdAt }
            .map { item($0, facts: index[$0.itemId]) }
            .localAlbums().prefix(limit).map { $0 }
    }

    static func albumTracks(albumId: String) -> [BaseItem] {
        songs.filter { $0.AlbumId == albumId }.sortedByTrack()
    }

    static func songs(byArtist artist: BaseItem) -> [BaseItem] {
        let keys = artistKeys(id: artist.Id, name: artist.Name)
        return songs.filter { !artistKeys(of: $0).isDisjoint(with: keys) }
    }

    static func songs(inGenre name: String) -> [BaseItem] {
        let wanted = name.lowercased()
        return songs.filter { ($0.Genres ?? []).contains { $0.lowercased() == wanted } }
    }

    static var genres: [String] {
        Array(Set(songs.flatMap { $0.Genres ?? [] })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Everything an item stands for, as downloaded songs — what a menu's
    /// Play, Shuffle and Play Next fall back to with no server.
    static func songs(for item: BaseItem) -> [BaseItem] {
        if item.isSong { return songs.filter { $0.Id == item.Id } }
        if item.isAlbum { return albumTracks(albumId: item.Id) }
        if item.isArtist { return songs(byArtist: item) }
        if item.isMusicGenre { return songs(inGenre: item.title) }
        if item.isPlaylist { return playlistSongs(item.Id) }
        if item.isAudiobook { return book(item.Id).map { [$0] } ?? [] }
        return []
    }

    // MARK: Playlists

    /// The server's playlists that have something on this device in them.
    static var playlists: [(list: SavedPlaylist, songs: [BaseItem])] {
        let byId = Dictionary(songs.map { ($0.Id, $0) }, uniquingKeysWith: { a, _ in a })
        return OfflineMusicIndex.shared.playlists.compactMap { list in
            let here = list.itemIds.compactMap { byId[$0] }
            return here.isEmpty ? nil : (list, here)
        }
    }

    static func playlistSongs(_ playlistId: String) -> [BaseItem] {
        playlists.first { $0.list.id == playlistId }?.songs ?? []
    }

    /// A saved playlist as a row or a tile can draw it, under the cover of its
    /// first song.
    static func playlistItem(_ list: SavedPlaylist, songs: [BaseItem]) -> BaseItem {
        var item = BaseItem()
        item.Id = list.id
        item.Name = list.name
        item.type = "Playlist"
        item.MediaType = "Audio"
        item.ChildCount = songs.count
        item.ExternalLogoURL = songs.first?.ExternalLogoURL
        return item
    }

    // MARK: Audiobooks

    /// Every downloaded audiobook: the saved item where there is one, with
    /// this device's cover and this device's place in it.
    ///
    /// Built once per change. Each book is its saved item read off disk and
    /// decoded, and the audiobook pages read this list several times per
    /// redraw — the authors, the search, the shelves — and once per keystroke
    /// while searching. The records are still read on a cache hit, so a view
    /// asking is told when they change.
    static var books: [BaseItem] {
        let downloads = DownloadManager.shared
        let records = downloads.records
        let key = [downloads.recordsRevision, OfflineBooks.revision.withLock { $0 }]
        if let builtBooks, builtBooks.key == key { return builtBooks.books }
        let books = records
            .filter { $0.type == "AudioBook" && $0.status == .complete }
            .map(book)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        builtBooks = (key, books)
        return books
    }

    private static var builtBooks: (key: [Int], books: [BaseItem])?

    static func book(_ itemId: String) -> BaseItem? {
        guard let record = DownloadManager.shared.record(for: itemId), record.status == .complete,
              record.type == "AudioBook" else { return nil }
        return book(record)
    }

    private static func book(_ record: DownloadRecord) -> BaseItem {
        let plain = record.asItem
        guard var full = OfflineBooks.saved(record.itemId) else { return plain }
        full.UserData = plain.UserData
        full.ExternalLogoURL = plain.ExternalLogoURL
        if full.RunTimeTicks == nil { full.RunTimeTicks = plain.RunTimeTicks }
        return full
    }

    static var booksInProgress: [BaseItem] { books.filter { $0.progressFraction != nil } }

    static func books(byAuthor name: String) -> [BaseItem] {
        let wanted = name.lowercased()
        return books.filter { book in
            ([book.AlbumArtist] + (book.Artists ?? []).map(Optional.some) + (book.AlbumArtists ?? []).map(\.Name))
                .contains { $0?.lowercased() == wanted }
        }
    }

    static var authors: [String] {
        Array(Set(books.compactMap { $0.AlbumArtist ?? $0.Artists?.first }.filter { !$0.isEmpty }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func searchBooks(_ term: String) -> [BaseItem] {
        let needle = term.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        return books.filter {
            $0.title.localizedCaseInsensitiveContains(needle)
                || ($0.AlbumArtist ?? $0.artistLine).localizedCaseInsensitiveContains(needle)
        }
    }

    // MARK: Search

    static func search(_ term: String, limit: Int = 24) -> JellyfinClient.MusicSearchResults {
        let needle = term.trimmingCharacters(in: .whitespaces)
        var out = JellyfinClient.MusicSearchResults()
        guard !needle.isEmpty else { return out }
        func hit(_ text: String?) -> Bool { text?.localizedCaseInsensitiveContains(needle) ?? false }
        let all = songs
        out.songs = Array(all.filter { hit($0.Name) }.prefix(limit))
        out.albums = Array(all.filter { hit($0.Album) }.localAlbums().prefix(limit))
        out.artists = Array(all.localArtists().filter { hit($0.Name) }.prefix(limit))
        out.playlists = playlists.filter { hit($0.list.name) }.map { playlistItem($0.list, songs: $0.songs) }
        return out
    }

    // MARK: Smart playlists

    /// A rule, answered from what is on this device. The same reading of each
    /// field as `SmartPlaylist.resolve`, which asks the server.
    static func resolve(_ rule: SmartPlaylist) -> [BaseItem] {
        let index = OfflineMusicIndex.shared.facts
        let created = Dictionary(
            DownloadManager.shared.records.map { ($0.itemId, $0.createdAt) }, uniquingKeysWith: { a, _ in a }
        )
        func added(_ song: BaseItem) -> Date { index[song.Id]?.dateCreated ?? created[song.Id] ?? .distantPast }

        let wantedGenres = Set(rule.genres.map { $0.lowercased() })
        let wantedArtists = rule.artists.reduce(into: Set<String>()) { $0.formUnion(artistKeys(id: $1.Id, name: $1.Name)) }
        let cutoff = rule.addedWithinDays.map { Date().addingTimeInterval(-Double($0) * 86_400) }
        // Either way round, as the server path reads it.
        let yearA = rule.yearFrom ?? rule.yearTo, yearB = rule.yearTo ?? rule.yearFrom
        let from = yearA.flatMap { a in yearB.map { min(a, $0) } }
        let to = yearA.flatMap { a in yearB.map { max(a, $0) } }

        var out = songs.filter { song in
            let f = index[song.Id] ?? SongFacts()
            if !wantedGenres.isEmpty, wantedGenres.isDisjoint(with: f.genres.map { $0.lowercased() }) { return false }
            if !wantedArtists.isEmpty, wantedArtists.isDisjoint(with: artistKeys(of: song)) { return false }
            if let from, let to, from <= to {
                guard let year = song.ProductionYear, (from...to).contains(year) else { return false }
            }
            if let cutoff, added(song) < cutoff { return false }
            if rule.favoritesOnly, !f.favorite { return false }
            switch rule.played {
            case .any: break
            case .played: if !song.userData.played { return false }
            case .unplayed: if song.userData.played { return false }
            }
            if let floor = rule.minPlayCount, floor > 0, f.playCount < floor { return false }
            return true
        }

        func byName(_ a: BaseItem, _ b: BaseItem) -> Bool { a.title.localizedStandardCompare(b.title) == .orderedAscending }
        switch rule.sort {
        case .name: out.sort(by: byName)
        case .artist:
            out.sort {
                let a = ($0.AlbumArtist ?? "", $0.Album ?? ""), b = ($1.AlbumArtist ?? "", $1.Album ?? "")
                if a != b { return a < b }
                return ($0.ParentIndexNumber ?? 1, $0.IndexNumber ?? 0) < ($1.ParentIndexNumber ?? 1, $1.IndexNumber ?? 0)
            }
        case .recentlyAdded: out.sort { added($0) > added($1) }
        case .year: out.sort { ($0.ProductionYear ?? 0) > ($1.ProductionYear ?? 0) }
        case .recentlyPlayed: out.sort { (index[$0.Id]?.lastPlayed ?? .distantPast) > (index[$1.Id]?.lastPlayed ?? .distantPast) }
        case .mostPlayed: out.sort { (index[$0.Id]?.playCount ?? 0) > (index[$1.Id]?.playCount ?? 0) }
        case .random: out.shuffle()
        }
        return Array(out.prefix(rule.limit))
    }

    // MARK: - Instant Mix

    /// A station from one thing, built from downloads — the same ranking the
    /// server's stations get (see `StationRanker`), over what is here.
    static func mix(from seed: BaseItem, limit: Int = 100) -> [BaseItem] {
        guard let station = StationBuilder.local(from: seed, title: seed.title) else { return [] }
        var out: [BaseItem] = []
        if seed.isSong, let first = station.pool[seed.Id] { out.append(first) }
        return out + station.upcoming(count: limit - out.count, after: out)
    }

    // MARK: Artists, by id or by name

    /// The index knows artists by id; a record downloaded before there was an
    /// index knows a name. Both spellings, so either finds the other.
    static func artistKeys(id: String?, name: String?) -> Set<String> { MusicKeys.artist(id: id, name: name) }

    static func artistKeys(of song: BaseItem) -> Set<String> { MusicKeys.artists(of: song) }
}

extension Array where Element == BaseItem {
    /// `albumsInOrder`, for downloaded songs: the same shelf of covers, each
    /// carrying the cover file of the song it was made from.
    func localAlbums() -> [BaseItem] {
        let art = Dictionary(compactMap { s in s.AlbumId.map { ($0, s.ExternalLogoURL) } }, uniquingKeysWith: { a, _ in a })
        return albumsInOrder().map {
            var album = $0
            album.ExternalLogoURL = art[album.Id] ?? nil
            if album.AlbumArtist == nil, let song = first(where: { $0.AlbumId == album.Id }) {
                album.AlbumArtist = song.AlbumArtist
                album.Artists = song.AlbumArtist.map { [$0] }
            }
            return album
        }
    }

    /// The artists of these songs, one entry each, most songs first.
    func localArtists() -> [BaseItem] {
        var order: [String] = []
        var found: [String: (item: BaseItem, count: Int)] = [:]
        for song in self {
            let pair = song.AlbumArtists?.first ?? song.ArtistItems?.first
            guard let name = pair?.Name ?? song.AlbumArtist, !name.isEmpty else { continue }
            let key = name.lowercased()
            if found[key] == nil {
                var artist = BaseItem()
                artist.Id = pair?.Id ?? "local-artist:\(key)"
                artist.Name = name
                artist.type = "MusicArtist"
                artist.ExternalLogoURL = song.ExternalLogoURL
                found[key] = (artist, 0)
                order.append(key)
            }
            found[key]?.count += 1
        }
        return order.compactMap { found[$0] }.sorted { $0.count > $1.count }.map(\.item)
    }
}

#endif

// MARK: - One door for every mix

/// Where every mix is started: Listen Now, Shuffle All, Start Station,
/// Instant Mix in the player, CarPlay. A mix of one thing comes from the
/// source chosen in Settings (`MixSource`): the server's Instant Mix, or a
/// station built by `StationBuilder`. Without a server it is always the
/// station, from downloads.
@MainActor
enum MusicMixes {
    struct Started {
        var started: Bool
        /// Built on this device, from downloads only.
        var isLocal: Bool
    }

    static let shuffleAllTitle = "Shuffle All"
    /// How many songs Shuffle All asks the server for at a time.
    private static let shuffleDepth = 500

    /// Shuffle All: the whole library in a random order — no station, no
    /// learning, just a shuffle. From downloads when `localOnly` or offline,
    /// or when the server sends nothing.
    @discardableResult
    static func shuffleAll(localOnly: Bool = false) async -> Started {
        let client = JellyfinClient.shared
        if !localOnly, !client.isOffline {
            let q = JellyfinClient.MusicQuery(types: "Audio", sort: .random, limit: shuffleDepth)
            let songs = (try? await client.music(q).items)?.filter(\.isSong) ?? []
            if !songs.isEmpty {
                MusicPlayer.shared.play(songs, shuffle: true, title: shuffleAllTitle)
                return Started(started: true, isLocal: false)
            }
        }
        #if !os(tvOS)
        let songs = OfflineMusic.songs
        guard !songs.isEmpty else { return Started(started: false, isLocal: true) }
        MusicPlayer.shared.play(songs.shuffled(), shuffle: true, title: shuffleAllTitle)
        return Started(started: true, isLocal: true)
        #else
        return Started(started: false, isLocal: false)
        #endif
    }

    /// The server's Instant Mix of `seed`, when that is the source chosen,
    /// the server is in reach and the seed is something the server has —
    /// otherwise nil, and the caller builds Aquarium's. A server running the
    /// AudioMuse-AI plugin answers this with AudioMuse's mix on its own.
    /// A song seed is first and appears once.
    static func jellyfinMix(of seed: BaseItem, limit: Int = 100) async -> [BaseItem]? {
        let client = JellyfinClient.shared
        guard Preferences.shared.mixSource == .jellyfin, !client.isOffline,
              SpecialStation(seed: seed) == nil,
              !seed.Id.isEmpty, !seed.Id.hasPrefix("local-"), !seed.Id.hasPrefix(StationBuilder.genrePrefix)
        else { return nil }
        guard let mix = try? await client.instantMix(from: seed.Id, limit: limit) else { return nil }
        var songs = mix.filter { $0.isSong && $0.Id != seed.Id }
        if seed.isSong { songs.insert(seed, at: 0) }
        return songs.count > (seed.isSong ? 1 : 0) ? songs : nil
    }

    /// Instant Mix, from the player: what is playing keeps playing, and a mix
    /// of it replaces everything that was coming. Offline it is Aquarium's
    /// mix of the downloads, and says so — and stays that, back online, until
    /// Instant Mix is pressed again.
    @discardableResult
    static func instantMix(from song: BaseItem) async -> Started {
        let player = MusicPlayer.shared
        let title = "\(song.title) Mix"
        if let mix = await jellyfinMix(of: song) {
            player.replaceUpcoming(with: Array(mix.dropFirst()), title: title, station: nil, offlineFallback: false)
            return Started(started: true, isLocal: false)
        }
        guard let station = await StationBuilder.build(from: song, title: title) else {
            return Started(started: false, isLocal: JellyfinClient.shared.isOffline)
        }
        let first = station.pool[song.Id] ?? song
        let songs = station.upcoming(count: MusicPlayer.stationDepth, after: [first])
        guard !songs.isEmpty else { return Started(started: false, isLocal: station.isLocal) }
        player.replaceUpcoming(with: songs, title: title, station: station, offlineFallback: station.isLocal)
        return Started(started: true, isLocal: station.isLocal)
    }

    /// A mix of `seed` from the start, replacing the queue. `localOnly` builds
    /// Aquarium's from downloads even with the server in reach.
    @discardableResult
    static func startStation(from seed: BaseItem, title: String, localOnly: Bool = false) async -> Started {
        if !localOnly, let mix = await jellyfinMix(of: seed) {
            MusicPlayer.shared.play(mix, title: title)
            return Started(started: true, isLocal: false)
        }
        guard let station = await StationBuilder.build(from: seed, title: title, localOnly: localOnly) else {
            return Started(started: false, isLocal: localOnly || JellyfinClient.shared.isOffline)
        }
        var first: [BaseItem] = []
        if seed.isSong { first = [station.pool[seed.Id] ?? seed] }
        let songs = first + station.upcoming(count: MusicPlayer.stationDepth, after: first)
        guard !songs.isEmpty else { return Started(started: false, isLocal: station.isLocal) }
        // Only a fallback when downloads weren't what was asked for.
        MusicPlayer.shared.playStation(station, songs: songs, offlineFallback: station.isLocal && !localOnly)
        return Started(started: true, isLocal: station.isLocal)
    }
}
