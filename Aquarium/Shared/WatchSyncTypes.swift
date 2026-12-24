//  What the iPhone app and the Apple Watch app say to each other.
//
//  WatchConnectivity carries property lists, so everything here is one
//  Codable value encoded as JSON and put under a single key — see
//  `WatchSync.pack` — which keeps the two sides free to add a field without
//  the other side choking on it. Every field is optional on the wire for the
//  same reason `BaseItem`'s are.
//
//  Three kinds of traffic:
//
//  - The **phone's context**: who is signed in and what the watch should keep
//    mirrored. Sent as the application context, so only the latest matters
//    and it is waiting for the watch whenever it next wakes.
//  - The **watch's context**: what is on the watch, in groups a person would
//    delete by — an album, a playlist, a book. Also the application context,
//    the other way.
//  - **Messages**: a delete or a download asked for from the phone, and the
//    listening the watch has done, sent as a queued transfer when the phone
//    is away and as a live message when it is in reach.
//
//  Compiled into the iOS app and the watch app. Nothing in here imports
//  WatchConnectivity: it is the vocabulary, not the transport.

import CryptoKit
import Foundation

enum WatchSync {
    /// The one key under which a payload travels.
    static let key = "aquarium"

    static func pack<T: Encodable>(_ value: T) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(value) else { return [:] }
        return [key: data]
    }

    static func unpack<T: Decodable>(_ type: T.Type, from dictionary: [String: Any]) -> T? {
        guard let data = dictionary[key] as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Phone → watch

/// The sign-in, handed over so nothing is typed on a wrist.
struct WatchCredentials: Codable, Hashable, Sendable {
    var server: String
    var userId: String
    var userName: String
    var serverId: String?
    var token: String
}

/// What the phone wants kept on the watch without anyone asking each time:
/// the audiobooks that are part-way through, and the playlists picked for it.
/// Ids only — the watch asks the server for the rest when it has a network,
/// which is the only time it could download anything anyway.
struct WatchMirrorPlan: Codable, Hashable, Sendable {
    var bookIds: [String] = []
    var playlistIds: [String] = []
    /// Everything "Download to Apple Watch" was tapped for on the phone —
    /// an album, a book, an artist, a song — and not since taken off. The
    /// phone keeps this list and sends it with every plan; the watch checks
    /// it against what it holds on every pass and fetches what is missing,
    /// so a download cut short by a dead link or a killed app is picked up
    /// again rather than lost. Playlists go through `playlistIds` instead.
    var wants: [WatchDownloadRequest] = []
}

extension WatchMirrorPlan {
    private enum CodingKeys: String, CodingKey { case bookIds, playlistIds, wants }

    /// Key by key, for the same reason as `PhoneContext`.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookIds = try c.decodeIfPresent([String].self, forKey: .bookIds) ?? []
        playlistIds = try c.decodeIfPresent([String].self, forKey: .playlistIds) ?? []
        wants = try c.decodeIfPresent([WatchDownloadRequest].self, forKey: .wants) ?? []
    }
}

struct PhoneContext: Codable, Sendable {
    var revision: Int
    /// Nil means signed out: the watch forgets its token and shows sign-in.
    var credentials: WatchCredentials?
    var mirror = WatchMirrorPlan()
    var sentAt = Date()
    /// Whether the server lets the account in `credentials` download, so
    /// that the watch doesn't fetch for itself what the phone would refuse
    /// to. Nil from a phone too old to say, or one the server hasn't told
    /// yet, and then read as allowed.
    var mayDownload: Bool?
}

extension PhoneContext {
    private enum CodingKeys: String, CodingKey { case revision, credentials, mirror, sentAt, mayDownload }

    /// Key by key, so a side of the link one field behind — a phone that
    /// hasn't sent `mirror` or `sentAt` yet — doesn't fail the whole context
    /// over it. A synthesized `init(from:)` would: a default value in Swift
    /// isn't a default on the wire, only `Optional` gets that for free.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = try c.decode(Int.self, forKey: .revision)
        credentials = try c.decodeIfPresent(WatchCredentials.self, forKey: .credentials)
        mirror = try c.decodeIfPresent(WatchMirrorPlan.self, forKey: .mirror) ?? WatchMirrorPlan()
        sentAt = try c.decodeIfPresent(Date.self, forKey: .sentAt) ?? Date()
        mayDownload = try c.decodeIfPresent(Bool.self, forKey: .mayDownload)
    }
}

// MARK: - Watch → phone

/// One row of the watch's storage as the phone lists it. A song sits under
/// its album; a book and a playlist stand on their own. The phone deletes by
/// group, and the watch resolves the group to files.
struct WatchStorageGroup: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case album, playlist, book, songs
        var label: String {
            switch self {
            case .album: "Album"
            case .playlist: "Playlist"
            case .book: "Audiobook"
            case .songs: "Songs"
            }
        }
        var symbol: String {
            switch self {
            case .album: "square.stack"
            case .playlist: "music.note.list"
            case .book: "book"
            case .songs: "music.note"
            }
        }
    }

    var id: String
    var kind: Kind
    var title: String
    var subtitle: String?
    var count: Int
    var bytes: Int64
    /// How many of the group's items have landed, against `count`: an album
    /// still arriving reads "4 of 12".
    var complete: Int
}

struct WatchInventory: Codable, Hashable, Sendable {
    var groups: [WatchStorageGroup] = []
    var itemCount = 0
    var totalBytes: Int64 = 0
    var freeBytes: Int64?
    /// Downloads queued or running.
    var inFlight = 0
    /// The list was cut to fit the message; the totals are still whole.
    var truncated = false
}

extension WatchInventory {
    private enum CodingKeys: String, CodingKey { case groups, itemCount, totalBytes, freeBytes, inFlight, truncated }

    /// Key by key, for the same reason as `PhoneContext`: a default value in
    /// Swift isn't a default on the wire for the synthesized decoder.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groups = try c.decodeIfPresent([WatchStorageGroup].self, forKey: .groups) ?? []
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
        freeBytes = try c.decodeIfPresent(Int64.self, forKey: .freeBytes)
        inFlight = try c.decodeIfPresent(Int.self, forKey: .inFlight) ?? 0
        truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
    }
}

struct WatchContext: Codable, Sendable {
    var revision: Int
    var inventory: WatchInventory
    /// The items the watch has asked the phone for and is still waiting on.
    /// Whatever else the phone has queued for the watch, it drops: an ask
    /// the watch has since cancelled, or one left over from an old plan.
    /// Nil from a watch too old to say.
    var awaitingPhone: [String]?
    /// Every playlist the watch keeps, however it was asked for: what the
    /// phone's "Kept on the watch" switches show. Apart from the inventory,
    /// which is cut to fit a message. Nil from a watch too old to say.
    var playlistIds: [String]?
    /// How far each of the plan's `wants` has got on the watch, by
    /// `WatchDownloadRequest.key`. Nil from a watch too old to say.
    var wants: [WatchWantState]?
    /// Sends in pieces the watch holds part of: what it has of each, so the
    /// phone sends only the rest when a send is started again. Nil from a
    /// watch too old to say.
    var partials: [WatchPartial]?
    /// Whether the watch is signed in to the same account the phone last sent.
    var signedIn: Bool
    var sentAt = Date()
}

/// What the watch holds of one send in pieces — see `WatchFileTransfer.sendKey`.
struct WatchPartial: Codable, Hashable, Sendable {
    var itemId: String
    var send: String
    /// Pieces joined in order from the first: 0..<`inPlace` are held.
    var inPlace: Int
    /// Later pieces that arrived ahead of their turn and wait beside them.
    var parked: [Int] = []

    func holds(_ piece: Int) -> Bool { piece < inPlace || parked.contains(piece) }
}

/// Where one of the plan's wants stands on the watch.
struct WatchWantState: Codable, Hashable, Sendable, Identifiable {
    var key: String
    /// How many items it comes to, and how many of them have landed.
    var count: Int
    var complete: Int
    /// Items the watch has given up on for now; retried on a later pass.
    var failed = 0
    /// The watch doesn't know what the want comes to — the phone's list
    /// never arrived and the server couldn't be asked — so the phone sends
    /// it again.
    var needsContents = false

    var id: String { key }
}

extension WatchContext {
    private enum CodingKeys: String, CodingKey { case revision, inventory, awaitingPhone, playlistIds, wants, partials, signedIn, sentAt }

    /// Key by key, for the same reason as `PhoneContext`.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = try c.decode(Int.self, forKey: .revision)
        inventory = try c.decode(WatchInventory.self, forKey: .inventory)
        awaitingPhone = try c.decodeIfPresent([String].self, forKey: .awaitingPhone)
        playlistIds = try c.decodeIfPresent([String].self, forKey: .playlistIds)
        wants = try c.decodeIfPresent([WatchWantState].self, forKey: .wants)
        partials = try c.decodeIfPresent([WatchPartial].self, forKey: .partials)
        signedIn = try c.decode(Bool.self, forKey: .signedIn)
        sentAt = try c.decodeIfPresent(Date.self, forKey: .sentAt) ?? Date()
    }
}

// MARK: - Messages, either way

/// Something asked for from the phone.
struct WatchDownloadRequest: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case album, playlist, book, song, artist, genre

        var label: String {
            switch self {
            case .album: "Album"
            case .playlist: "Playlist"
            case .book: "Audiobook"
            case .song: "Song"
            case .artist: "Artist"
            case .genre: "Genre"
            }
        }

        var symbol: String {
            switch self {
            case .album: "square.stack"
            case .playlist: "music.note.list"
            case .book: "book"
            case .song: "music.note"
            case .artist: "music.mic"
            case .genre: "guitars"
            }
        }
    }
    var kind: Kind
    var id: String
    var title: String

    /// One name for the want on both sides: "album:abc123".
    var key: String { "\(kind.rawValue):\(id)" }

    /// The reason a record on the watch carries for being there because of
    /// this want — what a later delete of the want takes with it.
    var reason: String {
        switch kind {
        case .book: "book"
        case .song: "song"
        case .album: "album:\(id)"
        case .playlist: "playlist:\(id)"
        case .artist: "artist:\(id)"
        case .genre: "genre:\(id)"
        }
    }
}

/// Listening done on the watch, to be told to the server. One per stop,
/// pause, track change or finish, and one a minute while a book plays;
/// `played` is the one that counts as a play. `at` is when it was heard: a
/// book's position is dropped, not sent, if the book has been played
/// anywhere since — see `BookProgress.isStale`.
struct WatchProgressEvent: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var itemId: String
    var positionTicks: Int64
    /// Finished. For a book, done; for a song, heard to the end.
    var played: Bool
    var isAudiobook: Bool
    /// Streamed from the server rather than played from the watch's copy. The
    /// server counted the play itself when the stream started, so a finished
    /// stream is told as a stopped report at its end rather than as another
    /// play — see `WatchProgressEvent.deliver`.
    var streamed = false
    var at = Date()
    /// `SavedSession.accountKey` of whoever was signed in on the watch. Nil on
    /// an event from a build before this existed.
    var accountKey: String?

    /// Whether this can go to the server under `account`. An event is only ever
    /// sent under its own account: the server files it under whoever's token it
    /// arrives with.
    func belongs(to account: String?) -> Bool {
        accountKey == nil || accountKey == account
    }
}

enum WatchMessage: Codable, Sendable {
    // Phone → watch
    case deleteGroup(kind: WatchStorageGroup.Kind, id: String)
    case deleteAll
    case download(WatchDownloadRequest)
    case requestInventory
    /// Send the watch's log over as a file — see `WatchFileTransfer.logsKind`.
    case requestLogs
    /// How far the phone has got fetching an item for the watch, 0...1.
    case fetchProgress(itemId: String, fraction: Double)
    /// The phone could not fetch this; the watch may try itself.
    case fetchFailed(itemId: String, reason: String)
    /// A want taken off the list on the phone: the watch lets go of what
    /// was there for it alone. The plan stops naming it in the same breath.
    case deleteWant(WatchDownloadRequest)
    /// An item the phone was fetching or sending, cancelled by hand on the
    /// phone's Transfers page. The watch stops waiting for it and treats it
    /// as cancelled there too — declined for any want that names it — or
    /// its next pass would ask the phone for it all over again.
    case cancelled(itemId: String)
    // Watch → phone
    case progress([WatchProgressEvent])
    /// Fetch this item and hand it over as a file. The watch's own radio
    /// only reaches the server over Wi‑Fi; through the phone it goes as a
    /// file transfer, which runs in the background on both ends.
    case fetch(itemId: String)
    /// The same for a whole list at once: a playlist's worth of songs asked
    /// for one message at a time swamps the link.
    case fetchMany(itemIds: [String])
    case cancelFetch(itemId: String)
    /// A playlist was taken off the watch there: the phone stops keeping it
    /// there too, or the next plan would put it straight back.
    case playlistRemoved(id: String)
    /// A want's album or book was taken off on the watch: the phone drops
    /// the want (by `WatchDownloadRequest.key`), or the next check would
    /// put it straight back.
    case wantRemoved(key: String)
    /// A file the phone handed over is on the watch, opened and measured:
    /// the phone may let go of its copy. Until this, or a context that no
    /// longer lists the item as awaited, the phone keeps the file, so one
    /// lost on the way is sent again and not fetched from the server again.
    case landed(itemId: String)
    /// A file or a piece from the phone didn't survive the trip: it failed
    /// its checksum, couldn't be kept, or the whole file measured short.
    /// With a `piece`, only that piece is sent again; without, and with no
    /// `send`, the phone's own copy is suspect and it fetches afresh.
    case arrivedBad(itemId: String, send: String?, piece: Int?, reason: String)
    /// Send me the sign-in and the plan now, in the reply. The application
    /// context is the usual way; this is for a watch that missed it.
    case requestContext
    /// A slice of the watch's log, sent while the phone is in reach: the
    /// whole file, LZFSE-compressed, cut into pieces small enough for a
    /// message. A file transfer carries it when the phone is away.
    case logs(WatchLogChunk)
    // The remote: the watch driving the phone's player
    /// Phone → watch: what the phone is playing now, or nil for nothing.
    /// Sent whenever it changes while the watch is in reach, and in the
    /// reply to `requestPlayback`.
    case phonePlayback(PhonePlaybackState?)
    /// Watch → phone: send me what you are playing, in the reply.
    case requestPlayback
    /// Watch → phone: do this to the player.
    case remote(RemoteCommand)
    /// Watch → phone: read this from the server for me, in the reply. For
    /// when the watch's own requests to the server are failing and the
    /// phone is in reach. A GET of a path on the account both are signed in
    /// to, and nothing else: the phone refuses any other server or user.
    /// The answer comes LZFSE-compressed in pieces small enough for a
    /// message; `piece` 0 makes the request, and the rest are asked for by
    /// the same `id`.
    case relayGet(path: String, server: String, userId: String, id: String, piece: Int)
}

/// The sizes of a relayed answer — see `WatchMessage.relayGet`.
enum WatchRelay {
    /// The most of a packed answer one reply carries.
    static let pieceBytes = 40 * 1024
    /// The most pieces an answer may take; a longer one is refused.
    static let mostPieces = 16

    static func pack(_ data: Data) -> Data? { try? (data as NSData).compressed(using: .lzfse) as Data }
    static func unpack(_ data: Data) -> Data? { try? (data as NSData).decompressed(using: .lzfse) as Data }

    /// The paths the phone will read for a watch: the lists and single
    /// items its screens ask for. Nothing that changes anything, and no
    /// file, picture or stream.
    static func allows(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("..") else { return false }
        let parts = path.components(separatedBy: "?")[0].split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        switch parts.count {
        case 1: return ["Items", "MusicGenres"].contains(parts[0])
        case 2: return (parts[0] == "Items" && !parts[1].isEmpty) || parts == ["Artists", "AlbumArtists"] || parts == ["UserItems", "Resume"]
        case 3: return parts == ["System", "Info", "Public"] || (parts[0] == "Playlists" && !parts[1].isEmpty && parts[2] == "Items")
        default: return false
        }
    }
}

// MARK: - The remote

/// What the phone's player is doing, for the watch to show and drive.
/// `position` is where it was at `at`; a watch drawing it later adds the
/// time since when `isPlaying`, so the phone needn't send every second.
struct PhonePlaybackState: Codable, Hashable, Sendable {
    var itemId: String
    var title: String
    var subtitle: String?
    var isAudiobook = false
    var isVideo = false
    var isPlaying = false
    var position: Double = 0
    var duration: Double = 0
    var speed: Double = 1
    var hasNext = false
    var hasPrevious = false
    var upNextCount = 0
    /// What is queued is a mix the phone built from its downloads because
    /// it was offline when Instant Mix was pressed.
    var isOfflineMix = false
    /// The chapter a book is in, when it has them.
    var chapter: String?
    /// The phone's output volume, 0...1, so the watch can show it move.
    var volume: Double?
    /// A small JPEG of the cover. Sent with the first state of an item and
    /// on request, not with every update: a message is a few kilobytes and
    /// the cover is most of them.
    var artwork: Data?
    var at = Date()
}

extension PhonePlaybackState {
    private enum CodingKeys: String, CodingKey {
        case itemId, title, subtitle, isAudiobook, isVideo, isPlaying, position, duration, speed
        case hasNext, hasPrevious, upNextCount, isOfflineMix, chapter, volume, artwork, at
    }

    /// Key by key, for the same reason as `PhoneContext`.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(String.self, forKey: .itemId)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        isAudiobook = try c.decodeIfPresent(Bool.self, forKey: .isAudiobook) ?? false
        isVideo = try c.decodeIfPresent(Bool.self, forKey: .isVideo) ?? false
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        hasNext = try c.decodeIfPresent(Bool.self, forKey: .hasNext) ?? false
        hasPrevious = try c.decodeIfPresent(Bool.self, forKey: .hasPrevious) ?? false
        upNextCount = try c.decodeIfPresent(Int.self, forKey: .upNextCount) ?? 0
        isOfflineMix = try c.decodeIfPresent(Bool.self, forKey: .isOfflineMix) ?? false
        chapter = try c.decodeIfPresent(String.self, forKey: .chapter)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume)
        artwork = try c.decodeIfPresent(Data.self, forKey: .artwork)
        at = try c.decodeIfPresent(Date.self, forKey: .at) ?? Date()
    }

    /// Where the player is now, if it has kept going since `at`.
    func position(now: Date = Date()) -> Double {
        guard isPlaying else { return position }
        let elapsed = max(0, now.timeIntervalSince(at)) * speed
        return duration > 0 ? min(duration, position + elapsed) : position + elapsed
    }

    /// The same state without the cover, for a comparison that asks whether
    /// anything worth sending changed.
    var withoutArtwork: PhonePlaybackState {
        var copy = self
        copy.artwork = nil
        copy.at = Date(timeIntervalSince1970: 0)
        return copy
    }
}

/// What the watch can ask the phone's player to do.
enum RemoteCommand: Codable, Hashable, Sendable {
    case play, pause, togglePlayPause
    case next, previous
    case seekTo(Double)
    case seekBy(Double)
    case setSpeed(Double)
    /// A mix of the song playing in place of what comes after it.
    case instantMix
}

struct WatchLogChunk: Codable, Sendable {
    /// One export; every chunk of it carries the same id.
    var id: String
    var name: String
    var index: Int
    var count: Int
    var data: Data
}

/// What a watch download is fetched as. The server's own file when the watch
/// can play it and it isn't much bigger than the encode would be: an .m4b
/// audiobook sent as it sits on disk arrives at once, with a length, and
/// can't be cut short. An encode comes from the progressive stream, which
/// sends while ffmpeg is still writing, with no length — a long book there
/// can sit at nothing for as long as the server takes, or end early.
enum WatchDownloadSource {
    static let playableContainers: Set<String> = ["m4a", "m4b", "mp4", "mp3", "aac"]
    static let playableCodecs: Set<String> = ["aac", "mp3", "alac"]

    /// The extension the server's own file keeps, or nil to have it encoded.
    static func originalExtension(for item: BaseItem, encodedBytes: Int64) -> String? {
        guard let source = item.MediaSources?.first else { return nil }
        let names = (source.Container ?? "").lowercased().split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
        guard let container = names.first(where: { playableContainers.contains($0) }) else { return nil }
        if let codec = source.audioStreams.first?.Codec?.lowercased(), !codec.isEmpty, !playableCodecs.contains(codec) { return nil }
        if let size = source.Size, encodedBytes > 0, size > encodedBytes * 3 / 2 { return nil }
        return container == "mp4" ? "m4a" : container
    }

    /// The query for the server's own file, sent untouched with its length.
    static func originalQuery(for item: BaseItem, deviceId: String) -> [URLQueryItem] {
        var q = [URLQueryItem(name: "static", value: "true"), URLQueryItem(name: "deviceId", value: deviceId)]
        if let source = item.MediaSources?.first {
            if let id = source.Id { q.append(URLQueryItem(name: "mediaSourceId", value: id)) }
            if let tag = source.ETag { q.append(URLQueryItem(name: "Tag", value: tag)) }
        }
        return q
    }
}

/// The metadata on a file the phone hands the watch.
enum WatchFileTransfer {
    /// The reason in a `.fetchFailed` when the account may not download at
    /// all. The watch knows it by these words, and doesn't fetch the item
    /// itself as it does when the phone gives up for any other reason.
    static let mayNotDownload = "This server doesn't let your account download. Whoever runs the server can change that."

    /// What a file is: absent for an audio item, `logsKind` for a log,
    /// `playlistKind` for a kept playlist's songs (a `WatchPlaylistContents`,
    /// named by `playlistKey` rather than `itemKey`, which means audio),
    /// `booksKind` for the books in progress (a `WatchBooksContents`),
    /// `downloadKind` for a download asked for on the phone.
    static let kindKey = "kind"
    static let logsKind = "logs"
    static let playlistKind = "playlist"
    static let playlistKey = "playlistId"
    static let booksKind = "books"
    /// A "Download to Watch" from the phone, songs and all: a
    /// `WatchDownloadContents`.
    static let downloadKind = "download"
    static let itemKey = "item"
    static let bytesKey = "bytes"
    static let secondsKey = "seconds"
    /// The file's extension: the server's own file when the watch can play
    /// it (an .m4b, an .mp3), an .m4a when the phone had it encoded.
    static let extensionKey = "ext"
    /// A file past `pieceBytes` goes over in pieces of that size, each its
    /// own transfer: a book is hundreds of megabytes, and one transfer that
    /// large has taken the watch down with it (a Neural Engine timeout
    /// panic on watchOS 27.0, three times in a row, as each one started).
    /// A piece carries the send it belongs to, its place, and the count.
    static let sendKey = "send"
    static let pieceKey = "piece"
    static let piecesKey = "pieces"
    static let pieceBytesKey = "pieceBytes"
    ///
    /// Four megabytes: a piece lost on the way is sent again alone, so its
    /// size is what an interruption costs. At sixteen, most songs went as
    /// one transfer and a book lost a quarter of an hour's sending at a time.
    static let pieceBytes: Int64 = 4 * 1024 * 1024
    /// The SHA-256 of this transfer's file — one piece, or a whole file
    /// that went in one — in hex. Checked on the watch before the file is
    /// believed; absent from a phone too old to send it.
    static let shaKey = "sha"

    /// A file's SHA-256 in hex, read a megabyte at a time.
    static func sha256(of file: URL) -> String? {
        guard let input = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? input.close() }
        var hasher = SHA256()
        while let data = try? input.read(upToCount: 1024 * 1024), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// A kept playlist's songs as the phone found them on the server, sent so
/// the watch needn't ask: its own way to the server can fail for hours — a
/// certificate it won't take, a server only the phone's network reaches.
struct WatchPlaylistContents: Codable, Sendable {
    var id: String
    var name: String
    var imageTag: String?
    var songs: [BaseItem]
    /// Sent by the phone's Sync Now: the watch matches the list as its own
    /// Sync Now would, songs cancelled by hand included. Absent otherwise,
    /// and from a phone that doesn't know of it.
    var syncNow: Bool?
}

/// The books in progress as the phone found them, chapters and all, sent
/// for the same reason.
struct WatchBooksContents: Codable, Sendable {
    var books: [BaseItem]
}

/// A download asked for on the phone, with what it comes to — an album's
/// tracks, an artist's songs, a book with its chapters — looked up there.
struct WatchDownloadContents: Codable, Sendable {
    var request: WatchDownloadRequest
    var items: [BaseItem]
}

extension BaseItem {
    /// Only what the watch keeps of an item: a playlist's worth of media
    /// sources and blur hashes is most of the file.
    var forWatch: BaseItem {
        var s = self
        s.MediaSources = nil
        s.People = nil
        s.Studios = nil
        s.ImageBlurHashes = nil
        s.Genres = nil
        s.GenreItems = nil
        s.Taglines = nil
        s.BackdropImageTags = nil
        s.ParentBackdropImageTags = nil
        return s
    }
}

/// The reply a live message gets. A queued transfer gets none.
struct WatchReply: Codable, Sendable {
    var ok: Bool
    var note: String?
    /// The answer to `requestContext`.
    var context: PhoneContext?
    /// For `progress`: the events the server has had, or that it had
    /// something newer than. The rest the phone keeps and sends when it can;
    /// the watch keeps them too until a later reply names them. Nil from a
    /// phone too old to say, whose `ok` meant it had taken the lot.
    var delivered: [UUID]?
    /// The answer to `requestPlayback`: nil when nothing is playing, or
    /// from a phone too old to say.
    var playback: PhonePlaybackState?
    /// The answer to `relayGet`: one piece of the packed body, and how many
    /// pieces there are in all.
    var body: Data?
    var pieces: Int?
}

// MARK: - Watching rules

/// When a film or episode counts as watched. One rule for marking it played and
/// for declining to resume it, so nothing sits between the two: left in that
/// gap, an episode stopped 38 minutes into 42 was neither watched nor resumed,
/// and opened at 0:00. The rule is the server's, so the two agree.
enum VideoProgress {
    /// Jellyfin marks a video played when it is stopped past this much of it:
    /// its MaxResumePct, 90 unless changed.
    static let finishedFraction = 0.9

    static func isFinished(positionTicks: Int64, runTimeTicks: Int64) -> Bool {
        runTimeTicks > 0 && positionTicks > 0 && Double(positionTicks) / Double(runTimeTicks) > finishedFraction
    }
}

// MARK: - Listening rules, both ends

/// When a book counts as finished, and which of two accounts of it is the
/// newer. The watch and the phone decide with the same rules, and the rules
/// are the server's, so all three agree.
enum BookProgress {
    /// Jellyfin calls a book finished with less than this left: its
    /// MaxAudiobookResume, five minutes unless changed.
    static let finishWindow: TimeInterval = 5 * 60
    /// A watch, a phone and a server keep nearly the same time, not exactly.
    static let clockSlack: TimeInterval = 5

    static func isFinished(position: Double, duration: Double) -> Bool {
        duration > 0 && position > 0 && duration - position < finishWindow
    }

    static func isFinished(positionTicks: Int64, runTimeTicks: Int64) -> Bool {
        isFinished(position: Double(positionTicks) / 10_000_000, duration: Double(runTimeTicks) / 10_000_000)
    }

    /// A position heard at `eventAt` is old news when the book was started
    /// somewhere else after it: sent now, it would take someone back.
    static func isStale(eventAt: Date, serverLastPlayed: Date?) -> Bool {
        guard let serverLastPlayed else { return false }
        return serverLastPlayed.timeIntervalSince(eventAt) > clockSlack
    }

    /// Whether a record takes the server's word. Yes when everything heard
    /// locally has reached the server, or when the server's last play is
    /// later than the last local change.
    static func takesServer(synced: Bool, localChangedAt: Date?, serverLastPlayed: Date?) -> Bool {
        if synced { return true }
        guard let serverLastPlayed else { return false }
        guard let localChangedAt else { return true }
        return serverLastPlayed.timeIntervalSince(localChangedAt) > clockSlack
    }

    /// The server's `LastPlayedDate`. It writes seven places of fractional
    /// seconds, which `ISO8601DateFormatter` won't read, and some servers
    /// leave off the zone, which is UTC.
    static func date(fromServer text: String?) -> Date? {
        guard var s = text?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        var fraction = 0.0
        if let dot = s.firstIndex(of: ".") {
            let rest = s[s.index(after: dot)...]
            let digits = rest.prefix { $0.isNumber }
            fraction = Double("0." + digits) ?? 0
            s = String(s[..<dot]) + String(rest.dropFirst(digits.count))
        }
        if !s.hasSuffix("Z"), s.range(of: #"[+-]\d\d:?\d\d$"#, options: .regularExpression) == nil { s += "Z" }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s).map { $0.addingTimeInterval(fraction) }
    }
}
