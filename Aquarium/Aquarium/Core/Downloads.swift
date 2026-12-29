//  Offline downloads — the port of downloads.rs plus the batch queue that lived
//  in playback.ts.
//
//  Transfers run on a background URLSession, so a season keeps downloading with
//  the app suspended and survives being swapped out. Each download owns a folder
//  under Application Support holding the media file and a meta.json describing
//  it; that file is the only source of truth, which is what lets an interrupted
//  transfer be replayed after a relaunch.
//
//  Not built for tvOS: it has no storage a large file can be kept in — the
//  system evicts app data whenever it wants to — so the whole feature is
//  compiled out there rather than offered and then quietly broken.

import AVFoundation
import Foundation
import Network
import Observation
import os
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

#if !os(tvOS)

struct DownloadRecord: Codable, Identifiable, Hashable, Sendable {
    enum Status: String, Codable, Sendable {
        case queued, downloading, complete, error, canceled
    }

    var itemId: String
    /// "The Bear S01E03 · System" — what the row shows.
    var title: String
    var name: String
    var type: String?
    var series: String?
    var seriesId: String?
    var season: Int?
    var seasonId: String?
    var episode: Int?
    var year: Int?
    var runTimeTicks: Int64 = 0
    var quality: String = ""
    var fileName: String = ""
    /// How this was fetched. Old records predate the choice and were all
    /// progressive single-file transfers.
    var transport: JellyfinClient.DownloadTransport = .file
    /// Where an HLS download landed, relative to the app's home directory.
    /// AVFoundation picks the location for a downloaded stream and it must be
    /// addressed relatively — the absolute path changes between launches.
    var hlsPath: String?
    /// Where a stream download is being written while it runs, relative to
    /// the app's home directory as `hlsPath` is. AVFoundation says so as the
    /// transfer starts (iOS 18 and macOS 14 on); `hlsPath` is only written
    /// when it ends. Kept so the bytes on disk can be measured while the
    /// transfer is still going — the only count of them that survives the
    /// app being suspended or relaunched. See `measureStreamsSoon`.
    var partialPath: String?
    /// The copy this one is being made to replace, and what it takes up. It
    /// stays on the device until the new one is in, and is put back if the
    /// new one doesn't come. See `DownloadManager.downloadAgain`.
    var keptPath: String?
    var keptBytes: Int64?
    /// What a new copy had fetched when it had to stop for a while — the
    /// server gone, downloads paused — with the old copy put back to be
    /// watched meanwhile. The next go carries on from it. Why it was being
    /// made is kept beside it, since the old copy is not read through again.
    var remadePath: String?
    var remadeFor: String?
    /// How often the new copy has been put off by the server, and how far
    /// it had got the last time: one that gets no further is given up.
    var remakeTries: Int?
    var remadeFraction: Double?
    /// How many new copies have been begun and come to nothing: the disk
    /// filled, the server kept putting it off, what landed was no better.
    /// The fault stays on the record and another is begun when it can be,
    /// up to `DownloadManager.mostRemakeRounds` of them.
    var remakeRounds: Int?
    /// How far an HLS download has got, as a share of its duration. Segments
    /// arrive as time rather than as a share of a size nobody knows.
    var loadedFraction: Double?
    /// A stream's expected size, projected from the bytes on disk and the
    /// share of the running time they cover, and smoothed so it settles
    /// rather than swinging with every segment. See
    /// `DownloadManager.updateProjection`.
    var projectedBytes: Int64?
    /// Kept so a failed transfer can be replayed without the item it came from.
    var sourceURL: String = ""
    var estimatedBytes: Int64?
    var receivedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var status: Status = .queued
    var errorMessage: String?
    /// Watch state recorded locally while offline, pushed back when a server is
    /// reachable again.
    var positionTicks: Int64 = 0
    var played: Bool = false
    /// True once the local state has been written back to Jellyfin.
    var progressSynced: Bool = true
    /// Watched was taken off here and the server hasn't been told. A resume
    /// point alone can't say it — the server keeps its tick through a stopped
    /// report — so the sync un-marks it explicitly.
    var unplayedPending: Bool = false
    /// Bumped on every local change to the watch state, so a sync can tell
    /// whether what it sent is still what the record says.
    var progressRevision: Int = 0
    /// When the watch state last changed here, to weigh against the server's
    /// last play: an episode left at ten minutes offline and finished on the
    /// TV meanwhile is the TV's to say.
    var progressChangedAt: Date?
    /// The account that downloaded this. Watch state noted here is that
    /// account's, and goes to no one else's: with nothing to say whose it
    /// was, signing in as someone else sent it to them.
    var ownerUserId: String?
    /// Whose watch state the fields above hold, when it isn't the account
    /// that downloaded this. The file is everyone's on the device; where it
    /// was left is each account's own, and the others' wait on a shelf until
    /// they are signed in again. See `DownloadManager.adoptWatchState`.
    var watchedBy: String?
    /// How many times this has arrived as a file that wouldn't open. See
    /// `verifyAndComplete` — one such arrival is worth another try, two is a
    /// fault worth reporting.
    var verifyFailures: Int = 0
    /// The file arrived whole — every byte the server said it had — and
    /// AVFoundation still would not open it: a picture or a sound it does not
    /// decode, in a container the server called plain MP4. Kept, and played
    /// with mpv, which reads what AVFoundation won't. See `verifyAndComplete`
    /// and `PlayerModel.chooseEngine(forLocal:)`. Nil on older records.
    var needsMPV: Bool?
    /// Which of the title's files this is: the server's id for the version,
    /// and its name when there were several to choose from. Nil on records
    /// from before this was kept, which are the first version. See
    /// `DownloadVersions`.
    var mediaSourceId: String?
    var version: String?
    /// What is wrong with a finished stream that only downloading it again
    /// would cure, in words for the Downloads page. See `DownloadRepair`.
    var fault: String?
    /// Downloaded again for a fault. If the new copy has one too, it is how
    /// the server makes it, and nobody is asked to try a third time.
    var fetchedAgain: Bool?
    /// Not to be made again though no second copy is here: the person
    /// stopped the new one, or every go at it came to nothing. Kept apart
    /// from `fetchedAgain`, which is only said of a copy that landed.
    var keptAsIs: Bool?
    /// How many times in a row this has been put back in the queue by the app
    /// itself rather than by a tap — after a dropped connection, a stall, a
    /// server that went away mid-transfer. Reset whenever an attempt actually
    /// moves the transfer forward, so a download on a bad link gets as many
    /// goes as it needs, and one that fails the same way every time stops
    /// after a few. See `scheduleAutomaticRetry`.
    var autoRetries: Int = 0
    /// The address above is not to be asked for again as it stands: the
    /// server refused it, or every automatic go at it was used up, or there
    /// is nothing fetched that it would be needed to carry on. The next
    /// start asks the server about the item afresh and builds a new one —
    /// replayed, an item id, a source or a session gone stale on the server
    /// failed the same way at every Retry. See `DownloadManager.retry`.
    var askAfresh: Bool?
    /// This item's own artwork: an episode's still, a film's poster. Never
    /// borrowed from a parent — the two below are what a parent's artwork is
    /// for, and a row that quietly substituted one for the other is why every
    /// episode of a show used to look identical in the downloads list.
    var imageURL: String?
    /// The poster of the season an episode belongs to, where it has one.
    var seasonImageURL: String?
    var seriesImageURL: String?
    var createdAt: Date = .init()

    // A song or an audiobook — the album it came from, who made it, and its
    // place on the sleeve. Optional so records written before music existed
    // still decode.
    var album: String?
    var albumId: String?
    var artist: String?
    var track: Int?
    var disc: Int?

    /// Whether this is something the music player opens.
    var isAudio: Bool { type == "Audio" || type == "AudioBook" }

    /// The record as an item, for the music player and the rows that draw
    /// one: enough of the song to play it, name it and find its cover on
    /// disk, with no server behind any of it.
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
        item.UserData = UserData(PlaybackPositionTicks: positionTicks, Played: played)
        // The cover, on disk where it has been kept. Read back through the
        // image tags so `MusicArt` needs no special case: a `file:` URL in the
        // tag slot is decoded by the same loader as a server one.
        if let art = artURL { item.ExternalLogoURL = art }
        return item
    }

    /// A film or an episode as an item, for the player's Info page when
    /// nothing fuller is to hand: what it is called and where it sits in its
    /// show. See `DownloadItemInfo` for the description kept with it.
    var asVideoItem: BaseItem {
        var item = BaseItem()
        item.Id = itemId
        item.Name = name
        item.type = type ?? (isEpisode ? "Episode" : "Movie")
        item.SeriesName = series
        item.SeriesId = seriesId
        item.SeasonId = seasonId
        item.ParentIndexNumber = season
        item.IndexNumber = episode
        item.RunTimeTicks = runTimeTicks
        item.ProductionYear = year
        return item
    }

    var id: String { itemId }

    var isEpisode: Bool { type == "Episode" || (series != nil && type != "Movie") }

    /// Take the server's description of the item: its name, where it sits in
    /// its show or on its album, who made it, and where its pictures are.
    /// Nothing about the file on this device or what has been done with it —
    /// the quality, the bytes, the position — moves. Written when the record
    /// is made and again whenever the server is asked about it later, so a
    /// title fixed or a cover replaced on the server reaches the copy here.
    /// Returns whether anything was different.
    @MainActor
    @discardableResult
    mutating func describe(_ item: BaseItem) -> Bool {
        let before = self
        title = DownloadManager.displayTitle(item)
        name = item.title
        series = item.SeriesName
        seriesId = item.SeriesId
        season = item.ParentIndexNumber
        seasonId = item.SeasonId
        episode = item.IndexNumber
        year = item.ProductionYear
        // Three levels, stored separately, because the downloads screens
        // draw all three: the episode's own thumbnail on its row, the
        // season's poster on its heading, the show's on its tile. Which one a
        // view falls back to when the server has none is the view's decision,
        // not this one's.
        imageURL = (item.isAudio
            ? MusicArt.url(item, width: 600)
            : item.isEpisode
                ? Artwork.ownPrimary(item, width: 500)
                : Artwork.url(item, type: "Primary", width: 500))?.absoluteString
        seasonImageURL = item.isEpisode ? Artwork.seasonPoster(item, width: 500)?.absoluteString : nil
        seriesImageURL = item.isEpisode ? Artwork.seriesPoster(item, width: 500)?.absoluteString : nil
        album = item.Album
        albumId = item.AlbumId
        artist = item.isAudio ? (item.AlbumArtist ?? item.artistLine) : nil
        track = item.isAudio ? item.IndexNumber : nil
        disc = item.isAudio ? item.ParentIndexNumber : nil
        return self != before
    }

}

extension DownloadRecord {
    /// Decoded key by key, every one of them optional. In an extension so
    /// the memberwise initialiser is still made for us.
    ///
    /// Swift's own `init(from:)` would be shorter and is a trap here: it does
    /// *not* fall back to a property's default value when a key is missing, it
    /// throws. `meta.json` is the only record that a download exists — nothing
    /// else knows about it — and `loadRecords` drops a folder whose meta.json
    /// won't decode. So one field added to this struct in a later version is
    /// enough to make every download written by the previous one disappear
    /// without trace, which is exactly what it looks like from the outside: a
    /// transfer that was 86% done, an app relaunch, and an empty list.
    ///
    /// Only `itemId` is genuinely required, because a record that doesn't know
    /// what it is is not a record.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(String.self, forKey: .itemId)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? itemId
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? title
        type = try c.decodeIfPresent(String.self, forKey: .type)
        series = try c.decodeIfPresent(String.self, forKey: .series)
        seriesId = try c.decodeIfPresent(String.self, forKey: .seriesId)
        season = try c.decodeIfPresent(Int.self, forKey: .season)
        seasonId = try c.decodeIfPresent(String.self, forKey: .seasonId)
        episode = try c.decodeIfPresent(Int.self, forKey: .episode)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        runTimeTicks = try c.decodeIfPresent(Int64.self, forKey: .runTimeTicks) ?? 0
        quality = try c.decodeIfPresent(String.self, forKey: .quality) ?? ""
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        transport = try c.decodeIfPresent(JellyfinClient.DownloadTransport.self, forKey: .transport) ?? .file
        hlsPath = try c.decodeIfPresent(String.self, forKey: .hlsPath)
        partialPath = try c.decodeIfPresent(String.self, forKey: .partialPath)
        keptPath = try c.decodeIfPresent(String.self, forKey: .keptPath)
        keptBytes = try c.decodeIfPresent(Int64.self, forKey: .keptBytes)
        remadePath = try c.decodeIfPresent(String.self, forKey: .remadePath)
        remadeFor = try c.decodeIfPresent(String.self, forKey: .remadeFor)
        remakeTries = try c.decodeIfPresent(Int.self, forKey: .remakeTries)
        remadeFraction = try c.decodeIfPresent(Double.self, forKey: .remadeFraction)
        remakeRounds = try c.decodeIfPresent(Int.self, forKey: .remakeRounds)
        loadedFraction = try c.decodeIfPresent(Double.self, forKey: .loadedFraction)
        projectedBytes = try c.decodeIfPresent(Int64.self, forKey: .projectedBytes)
        sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL) ?? ""
        estimatedBytes = try c.decodeIfPresent(Int64.self, forKey: .estimatedBytes)
        receivedBytes = try c.decodeIfPresent(Int64.self, forKey: .receivedBytes) ?? 0
        totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
        status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .queued
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        positionTicks = try c.decodeIfPresent(Int64.self, forKey: .positionTicks) ?? 0
        played = try c.decodeIfPresent(Bool.self, forKey: .played) ?? false
        progressSynced = try c.decodeIfPresent(Bool.self, forKey: .progressSynced) ?? true
        unplayedPending = try c.decodeIfPresent(Bool.self, forKey: .unplayedPending) ?? false
        progressRevision = try c.decodeIfPresent(Int.self, forKey: .progressRevision) ?? 0
        progressChangedAt = try c.decodeIfPresent(Date.self, forKey: .progressChangedAt)
        ownerUserId = try c.decodeIfPresent(String.self, forKey: .ownerUserId)
        watchedBy = try c.decodeIfPresent(String.self, forKey: .watchedBy)
        verifyFailures = try c.decodeIfPresent(Int.self, forKey: .verifyFailures) ?? 0
        autoRetries = try c.decodeIfPresent(Int.self, forKey: .autoRetries) ?? 0
        askAfresh = try c.decodeIfPresent(Bool.self, forKey: .askAfresh)
        needsMPV = try c.decodeIfPresent(Bool.self, forKey: .needsMPV)
        mediaSourceId = try c.decodeIfPresent(String.self, forKey: .mediaSourceId)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        fault = try c.decodeIfPresent(String.self, forKey: .fault)
        fetchedAgain = try c.decodeIfPresent(Bool.self, forKey: .fetchedAgain)
        keptAsIs = try c.decodeIfPresent(Bool.self, forKey: .keptAsIs)
        imageURL = try c.decodeIfPresent(String.self, forKey: .imageURL)
        seasonImageURL = try c.decodeIfPresent(String.self, forKey: .seasonImageURL)
        seriesImageURL = try c.decodeIfPresent(String.self, forKey: .seriesImageURL)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .init()
        album = try c.decodeIfPresent(String.self, forKey: .album)
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        track = try c.decodeIfPresent(Int.self, forKey: .track)
        disc = try c.decodeIfPresent(Int.self, forKey: .disc)
    }

    /// A second download made to put the first right: a short plain file, or
    /// a stream with parts missing. Drawn with the fixing's striped bar.
    var isFixing: Bool { verifyFailures > 0 || fetchedAgain == true }

    /// Nothing more is to be tried for a fault in this download: the copy
    /// here is the second, or the one kept when a second was not to be had.
    var isNotMadeAgain: Bool { fetchedAgain == true || keptAsIs == true }

    /// Why the same title is downloading a second time. Without it the
    /// transfer restarts from nothing for no stated reason, which reads as a
    /// fault in the app rather than as the app putting one right.
    var fixingNote: String? {
        if verifyFailures > 0 { return "The first copy arrived incomplete — fetching it again" }
        if fetchedAgain == true, remadeFor == DownloadRepair.wontOpen { return "The first copy wouldn\u{2019}t open — downloading it again" }
        if fetchedAgain == true { return "Part of the first copy was missing — downloading it again" }
        return nil
    }

    /// The transfer in words: "42% · 1.2 GB / ~2.9 GB". The tilde is the whole
    /// disclosure: past that point the bar is full and the bytes are still
    /// climbing, and this is what says why.
    var progressText: String {
        let received = Format.bytes(receivedBytes)
        guard let total = progressTotal else { return received }
        let denominator = (total.estimated ? "~" : "") + Format.bytes(total.bytes)
        guard let fraction else { return "\(received) / \(denominator)" }
        return "\(Int(fraction * 100))% · \(received) / \(denominator)"
    }

    /// How far along, against the best figure available: the length the server
    /// gave where there is one, and this app's estimate otherwise.
    ///
    /// A transcode has no length — the server cannot know how big the file is
    /// until it has finished encoding it — so for most downloads the
    /// denominator is `estimatedBytes`, which is a projection from the bitrate
    /// the encode was asked for (see `JellyfinClient.estimateDownloadSize`). It
    /// is close, not exact, and a transfer that runs past it holds at the full
    /// bar while the byte count carries on: an encode is variable bitrate and
    /// the last word on its size is the file itself.
    ///
    /// Nil only when there is nothing at all to measure against — no length and
    /// nothing to estimate from — which is the one case the bar can't show a
    /// share of.
    var fraction: Double? {
        // An HLS download knows exactly where it is: the share of the running
        // time it has segments for. No estimate involved.
        if let loadedFraction { return min(1, max(0, loadedFraction)) }
        let total = totalBytes > 0 ? totalBytes : (estimatedBytes ?? 0)
        guard total > 0 else { return nil }
        return min(1, Double(receivedBytes) / Double(total))
    }

    /// The denominator `fraction` used, and whether it was a real length or an
    /// estimate — what the row writes next to the bar.
    ///
    /// For a stream the two halves of the row used to disagree with each
    /// other: the percentage came from time (segments loaded over running
    /// time) while the total beside it was the bitrate projection made before
    /// the transfer started, so "40% · 300 MiB / ~1.2 GiB" was an ordinary
    /// thing to see, with the bytes saying 25% and the bar saying 40. Once
    /// enough has arrived to project from, the total is instead what the bytes
    /// so far imply at this fraction — which by construction makes the
    /// percentage, the bar and the bytes one figure, and converges on the real
    /// size as the encode goes on. The bitrate estimate only covers the first
    /// moments, before there is anything to project from.
    var progressTotal: (bytes: Int64, estimated: Bool)? {
        if totalBytes > 0 { return (totalBytes, false) }
        // The smoothed projection, once there is one. Never less than what
        // has arrived: a total below the bytes received is a contradiction
        // on screen, whatever the arithmetic says.
        if let projectedBytes, projectedBytes > 0 { return (max(projectedBytes, receivedBytes), true) }
        if let loadedFraction, loadedFraction >= Self.projectableFraction, receivedBytes > 0 {
            let projected = Int64((Double(receivedBytes) / loadedFraction).rounded())
            return (max(projected, receivedBytes), true)
        }
        if let estimate = estimatedBytes, estimate > 0 { return (estimate, true) }
        return nil
    }

    /// How much of a stream has to have arrived before its size is projected
    /// from what came rather than from the bitrate it was asked for. One
    /// segment out of six hundred is not a sample; a few percent is.
    static let projectableFraction = 0.03

    /// How far through this you are, for the bar across the bottom of a tile.
    /// Nothing to draw for something untouched or already finished.
    var watchedFraction: Double? {
        guard !played, runTimeTicks > 0, positionTicks > 0 else { return nil }
        return min(1, Double(positionTicks) / Double(runTimeTicks))
    }

    var resumeSeconds: Double {
        // A file watched all the way through would otherwise "resume" in its
        // closing seconds; start it from the top instead. A book is done by
        // the server's rule, the watch's too: the last 90% of a twenty-hour
        // book is two hours, not its closing seconds.
        if played { return 0 }
        if type == "AudioBook" {
            if BookProgress.isFinished(positionTicks: positionTicks, runTimeTicks: runTimeTicks) { return 0 }
        } else if VideoProgress.isFinished(positionTicks: positionTicks, runTimeTicks: runTimeTicks) {
            return 0
        }
        return Double(positionTicks) / 10_000_000
    }
}

/// A download waiting its turn, held only in memory but persisted alongside the
/// records so closing the app mid-season doesn't silently drop what hadn't
/// started yet.
struct QueuedDownload: Codable, Hashable, Sendable, Identifiable {
    var itemId: String
    var title: String
    var series: String?
    var season: Int?
    var episode: Int?
    var quality: String
    /// A replay of something that already failed, rather than a first attempt.
    var isRetry: Bool = false
    /// Not before this. Set on a retry the app scheduled for itself, so a
    /// transfer that just lost its connection waits a little before asking
    /// again rather than hammering a link that is still down. Nil means now.
    var retryAt: Date?
    /// Why the app put this back in the queue, in the words the row shows.
    var reason: String?
    /// The item's type — "Audio", "AudioBook", "Episode" — so the Music and
    /// Audiobooks tabs can say how much of the queue is theirs without
    /// looking every entry up. Nil on entries queued before this was kept.
    var type: String?
    /// Fetch this as a stream even where the original file would do: the
    /// file was tried and wouldn't open. See `verifyAndComplete`. Nil on
    /// entries queued before this was kept.
    var asStream: Bool?
    /// The account that asked for this. It is that account's to fetch: under
    /// another it waits (see `DownloadManager.isHeld`). Nil on entries queued
    /// before this was kept, which go by their record's owner.
    var ownerUserId: String?
    /// The version asked for, as `DownloadRecord` keeps it. Nil on entries
    /// queued before this was kept, which go by their record's.
    var mediaSourceId: String?
    var version: String?
    var id: String { itemId }

    /// Whether the pump may start this yet.
    func isDue(at now: Date) -> Bool {
        guard let retryAt else { return true }
        return retryAt <= now
    }
}

/// A transfer, as the session it runs in and its number there. The file
/// session and the two stream sessions each number their own tasks from one,
/// so the number alone can name three different downloads at once.
struct DownloadTaskKey: Hashable, Sendable {
    var session: String
    var id: Int

    init(_ session: URLSession, _ task: URLSessionTask) {
        self.session = session.configuration.identifier ?? ""
        self.id = task.taskIdentifier
    }
}

@MainActor
@Observable
final class DownloadManager: NSObject {
    static let shared = DownloadManager()

    /// What a transfer did when it failed, in full, for Console. The row on
    /// screen gets the short version.
    /// The bundle identifier, which every persistent identifier below hangs
    /// off so a change to it is made in one place (the target's build
    /// settings) and nowhere else.
    nonisolated static let bundleID = Bundle.main.bundleIdentifier ?? "Aquarium"

    nonisolated static let log = Logger(subsystem: bundleID, category: "downloads")

    /// What the background sessions are named after: the bundle identifier,
    /// and in UI test mode a name of their own, so a test run never picks up
    /// the transfers of the copy in real use (the Mac shares one container).
    nonisolated static var sessionPrefix: String {
        #if DEBUG
        if TestRuntime.isUITest { return bundleID + ".uitest" }
        #endif
        return bundleID
    }

    private(set) var records: [DownloadRecord] = []
    private(set) var queue: [QueuedDownload] = [] {
        didSet { queuedIds = nil }
    }
    /// The ids in `queue`, worked out when first asked after a change.
    @ObservationIgnored private var queuedIds: Set<String>?
    /// Each record's status and nothing else, for a menu to read. `records`
    /// is a new list every time any download's progress is saved, every few
    /// seconds while one runs, and an open menu that read it was built again
    /// each time: a tap that landed as it was went nowhere. This changes when
    /// a download starts, stops, finishes or fails.
    private(set) var statuses: [String: DownloadRecord.Status] = [:]
    /// Bumped whenever `records` changes, for things that build something
    /// from the list and want to know when to build it again — see
    /// `OfflineMusic.songs`. Not observed itself: readers observe `records`.
    @ObservationIgnored private(set) var recordsRevision = 0
    /// The same, for records that aren't songs or audiobooks. The Downloads
    /// page groups films and episodes into shelves, and was regrouping them —
    /// a pass over every record — each time a song finished.
    @ObservationIgnored private(set) var videoRevision = 0
    /// Where each record is in `records`, by item id — counted from the *end*
    /// of the list. New records go in at the front, and counted from the front
    /// that moved every other record's place: the whole index was rebuilt for
    /// each song of a library being queued. `record(for:)` is asked
    /// from inside view bodies — once per song row, per render — and from
    /// loops over whole seasons, and it was a scan of every download each time.
    @ObservationIgnored private var recordIndex: [String: Int] = [:]
    /// See `status(matching:)`.
    @ObservationIgnored private var aliases: Aliases?
    /// The server's last-played date behind the watch state each record was
    /// last given from the server, this launch. See `resumeSeconds(of:asShownBy:)`.
    @ObservationIgnored private var serverPlayedAt: [String: Date] = [:]

    /// What a running transfer has fetched so far, twice a second.
    ///
    /// Kept apart from `records` because Observation tracks by property: every
    /// screen that reads `records` — the downloads list, the sidebar footer,
    /// every song row, a detail page's download button — used to redraw twice
    /// a second per transfer, to show a number only the transfer's own row
    /// draws. `records` now changes when a download's state does, and when its
    /// byte count is written to disk every ten seconds; the row reads this
    /// through `live(_:)`.
    private(set) var liveProgress: [String: LiveProgress] = [:]

    struct LiveProgress: Equatable {
        var received: Int64
        var total: Int64
        var fraction: Double?
        var projected: Int64? = nil
    }

    /// A record with its transfer's latest counts laid over it.
    func live(_ record: DownloadRecord) -> DownloadRecord {
        guard let progress = liveProgress[record.itemId] else { return record }
        var out = record
        out.receivedBytes = progress.received
        out.totalBytes = progress.total
        out.loadedFraction = progress.fraction
        out.projectedBytes = progress.projected
        return out
    }

    private var tasks: [DownloadTaskKey: String] = [:]  // session + task id → item id
    /// Tasks cancelled on purpose whose callbacks have yet to arrive. They
    /// answer to no item: the one they ran for may have been deleted, or be
    /// running again under a new task whose slot and status a late
    /// "cancelled" would otherwise take.
    @ObservationIgnored
    private var retiredTasks: Set<DownloadTaskKey> = []
    /// The retired tasks whose download was thrown away — deleted, stopped,
    /// or started over at another quality — rather than set aside to be
    /// finished from. What such a task reports it wrote is nobody's: the
    /// person said so. Without this, a 480p stream started over at 720p
    /// could, in the moment before the new transfer had a task, hand its
    /// package to the new record as the one to resume from.
    @ObservationIgnored
    private var abandonedTasks: Set<DownloadTaskKey> = []
    /// Tasks whose last word this process has already heard. The relaunch
    /// sweep and the stall sweep list the sessions' tasks and look each one
    /// up by the item id written on it, and that lookup *creates* the
    /// mapping it fails to find. A task whose completion had landed a moment
    /// before — the system replays what it held the instant a session is
    /// made, while `allTasks` is still being answered — was mapped and
    /// adopted again as a running transfer that nothing would ever finish.
    /// With Parallel downloads at one, that single phantom held the only
    /// slot: every song behind it read "picking it back up" and never
    /// moved, and Pause and Resume had nothing to act on.
    @ObservationIgnored
    private var completedTasks: Set<DownloadTaskKey> = []
    private var active: Set<String> = []
    private var pendingItems: [String: BaseItem] = [:]  // queued item id → the item
    /// A cancel that arrived while `resolveThenStart` was still asking the
    /// server for the item: there is no task and no record yet for `cancel`
    /// to act on, so without this, the fetch completing would start the
    /// transfer the person had just called off.
    ///
    /// Only ever for a fetch that is in flight — see `resolving`. Written on
    /// every cancel, an entry that no fetch was there to consume sat here
    /// until a later Retry happened to go through `resolveThenStart`, which
    /// then ate it and left the download queued for ever.
    private var cancelledResolves: Set<String> = []
    /// The items `resolveThenStart` is asking the server about right now.
    private var resolving: Set<String> = []

    /// How often a running transfer is allowed to redraw and, separately, how
    /// often it writes its byte count to disk.
    nonisolated private static let progressPublishInterval: TimeInterval = 0.5

    /// When each task's progress last crossed to the main actor. Progress
    /// arrives once per chunk written — thousands of callbacks for one film —
    /// and the throttle used to be applied after the hop, so every one of
    /// them was still a task and a main-actor enqueue. Checked here, in the
    /// delegate, under a lock, only the ones worth drawing make the trip.
    nonisolated private static let progressHops = OSAllocatedUnfairLock(initialState: [DownloadTaskKey: Date]())

    nonisolated private static func progressHopDue(_ task: DownloadTaskKey) -> Bool {
        let now = Date()
        return progressHops.withLock { hops in
            if let last = hops[task], now.timeIntervalSince(last) < progressPublishInterval { return false }
            hops[task] = now
            return true
        }
    }
    private static let progressPersistInterval: TimeInterval = 10

    @ObservationIgnored
    private var lastPersistAt: [String: Date] = [:]

    /// Bytes a stream download had already fetched before the task now
    /// running it was started. An `AVAssetDownloadTask` resumed from its
    /// package counts from zero; the record counts from the beginning.
    @ObservationIgnored
    private var streamByteBase: [String: Int64] = [:]

    /// When each running transfer last produced anything at all — written on
    /// every callback that reaches the main actor, which is at most twice a
    /// second (see `progressHopDue`). What it answers is whether the transfer
    /// is moving at all. See `sweepStalledTransfers`.
    @ObservationIgnored
    private var activityAt: [String: Date] = [:]

    /// The byte count each running task reported at the last sweep, so a
    /// transfer whose callbacks this process never saw can still be told from
    /// one that has genuinely stopped.
    @ObservationIgnored
    private var lastSeenBytes: [String: Int64] = [:]

    /// Whether a stream handed to the system has yet to be begun: nothing of
    /// it has come, not even a playlist, while another stream is arriving.
    ///
    /// The system is given a whole batch on the way out of the app
    /// (`handOffBeforeBackground`) and runs about three streams at a time. The
    /// rest sit at nothing, for an hour if need be, and there is nothing
    /// wrong with them: no encode has been asked for, and starting one again
    /// from behind would leave it at 0% until the app is next opened. One
    /// that has its playlist and no segment has begun, and isn't this.
    func isWaitingItsTurn(_ itemId: String) -> Bool {
        guard active.contains(itemId), let rec = record(for: itemId),
              rec.status == .downloading, rec.transport != .file, !hasBegun(rec)
        else { return false }
        let now = Date()
        return active.contains { other in
            guard other != itemId, let rec = record(for: other), rec.status == .downloading,
                  rec.transport != .file, hasBegun(rec), let last = activityAt[other]
            else { return false }
            return now.timeIntervalSince(last) < Self.stallLimit
        }
    }

    /// Whether the attempt now running has fetched anything, a playlist
    /// included. One picked up from an earlier attempt's package has that
    /// package's bytes and share from the start, and they say nothing about
    /// whether the system has got to it: only what comes on top does.
    private func hasBegun(_ record: DownloadRecord) -> Bool { fetched(record, atLeast: 0) }

    /// Whether the attempt now running has a segment, and not just the
    /// playlist a stream may fetch and then sit at.
    private func hasSegment(_ record: DownloadRecord) -> Bool { fetched(record, atLeast: Self.deafMargin) }

    private func fetched(_ record: DownloadRecord, atLeast margin: Int64) -> Bool {
        let rec = live(record), id = rec.itemId
        let from = pickedUpAt[id]
        if (rec.loadedFraction ?? 0) > (from?.fraction ?? 0) { return true }
        // The package as first measured in this attempt is where it was
        // picked up; the record's count can be ten seconds behind it.
        if let measured = measuredStreamBytes[id] {
            return measured > (from == nil ? 0 : attemptBaseBytes[id] ?? measured) + margin
        }
        return rec.receivedBytes > (from?.bytes ?? 0) + margin
    }

    /// Where a stream resumed from its package stood when this attempt began.
    /// Nothing for one started afresh, or adopted after a relaunch.
    @ObservationIgnored
    private var pickedUpAt: [String: (fraction: Double, bytes: Int64)] = [:]

    /// The size on disk of each running stream's package, as last measured.
    /// When there is one it is the byte count, and the task's own counter is
    /// not consulted — see `measureStreamsSoon`.
    @ObservationIgnored
    private var measuredStreamBytes: [String: Int64] = [:]
    @ObservationIgnored
    private var streamMeasurer: Task<Void, Never>?
    /// How often a running stream's package is measured. A feature-length
    /// package is a few thousand segment files; walking them is a few tens of
    /// milliseconds, off the main actor.
    private static let streamMeasureInterval: TimeInterval = 3

    /// How long a transfer may go without a byte before it is called stalled,
    /// and how often that is checked.
    ///
    /// This is the fault behind a download that sits at 86% and will not go on:
    /// nothing was watching for it, so the slot stayed claimed, the queue
    /// behind it stayed stopped, and the only way out was to force-quit the
    /// app — which is not a way out, because the record was mid-transfer and
    /// there was nothing on screen offering to pick it back up.
    private static let stallLimit: TimeInterval = 180
    private static let stallSweepInterval: TimeInterval = 60

    /// How many times the app will put a transfer back in the queue on its own
    /// before it stops and asks, and how long it waits before each go. The
    /// waits climb because the second failure in a row is evidence the first
    /// one wasn't a blip; the count resets whenever an attempt gets somewhere,
    /// so a long download over a link that keeps dropping is not bounded by
    /// this — only one that fails the same way from the same place is.
    private static let maxAutomaticRetries = 5
    private static let retryDelays: [TimeInterval] = [5, 15, 45, 120, 300]
    /// How much an attempt has to have fetched before it counts as having
    /// got somewhere. A task's byte count starts from zero on each attempt, so
    /// this is per attempt: a resume that pulls one more segment and dies is
    /// not progress, a resume that pulls a few megabytes is.
    private static let progressWorthResetting: Int64 = 4 << 20
    /// How long a transfer waiting for the network to come back is left
    /// before it is tried anyway, in case the path monitor never says so.
    private static let networkWaitFallback: TimeInterval = 90

    /// Whether the device currently has a route to anything at all. Not the
    /// same as `JellyfinClient.isOffline`, which is about the server answering;
    /// this is the radio. The stall sweep stops counting while it is down —
    /// three minutes without a byte on a phone that has walked out of Wi-Fi
    /// range is not a stalled transfer, it is a phone out of range — and the
    /// queue holds its retries until it is back.
    @ObservationIgnored
    private var pathIsSatisfied = true
    /// On cellular and nothing else: no Wi-Fi, no cable.
    @ObservationIgnored
    private var pathIsCellularOnly = false

    /// Wi-Fi only is on and cellular is all there is. Transfers wait for
    /// Wi-Fi by design then, and the stall sweep, seeing no bytes, cancelled
    /// them as stalled every three minutes until each had used up its retries
    /// and stopped for good, with nothing to start them again when Wi-Fi came
    /// back. Asked only this, not whether the path is "satisfied": a server on
    /// the local network, reached with no route to the internet, reads as
    /// unsatisfied, and downloads from it have always worked.
    var heldForWiFi: Bool { prefs.downloadsWiFiOnly && pathIsCellularOnly }

    /// A way out these downloads are allowed to use, for the stall sweep and
    /// the retry waits.
    private var hasDownloadRoute: Bool { pathIsSatisfied && !heldForWiFi }

    @ObservationIgnored
    private let pathMonitor = NWPathMonitor()

    /// Wakes the pump when the earliest scheduled retry falls due.
    @ObservationIgnored
    private var retryWake: Task<Void, Never>?

    /// Transfers the stall sweep has cancelled on purpose so they can be put
    /// back in the queue, keyed by the reason. The cancellation arrives at
    /// `didCompleteWithError` like any other failure, and this is what tells it
    /// apart from one the user asked for.
    @ObservationIgnored
    private var retryingAfterCancel: [String: String] = [:]

    private let prefs = Preferences.shared

    /// Never fill the volume to the last byte: a download that lands on a disk
    /// with nothing left takes the rest of the system down with it.
    static let spaceHeadroom: Int64 = 1 << 30

    @ObservationIgnored
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.background(withIdentifier: "\(Self.sessionPrefix).downloads")
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        // Left open here and decided per transfer instead: a session's
        // configuration is fixed at the moment it is built, and this one is
        // built once for the lifetime of the process, so reading the preference
        // here meant turning Wi-Fi-only on or off did nothing until the next
        // launch. See `start`.
        cfg.allowsCellularAccess = true
        // How many file transfers the system runs side by side. The hand-off
        // on the way to the background gives it the whole batch (see
        // `handOffBeforeBackground`), and left to itself it opened a
        // connection for every one: an album put away mid-download was six
        // songs each creeping along at a sixth of the link, none of them
        // finished, and a swipe-away then left six partial files. Capped,
        // the system runs a few and starts the next as each one lands —
        // without the app, which is the point of handing them over. The
        // Parallel downloads setting still raises it, for someone who has
        // asked for more; it is read once, when the session is made.
        cfg.httpMaximumConnectionsPerHost = max(Self.fileConnectionLimit, prefs.downloadConcurrency)
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    /// See `session`. Three is enough to fill a link with small files and
    /// few enough that each finishes while the batch goes on.
    private static let fileConnectionLimit = 3

    /// The session that fetches HLS downloads.
    ///
    /// Separate from the one above because it has to be: AVFoundation owns the
    /// whole transfer for a stream — it reads the manifest, fetches every
    /// segment, and stores the result where it chooses. What that buys is the
    /// thing the progressive endpoint could never give: a download that either
    /// arrives whole or fails. There is no silent short answer, because the
    /// manifest says how many segments there are.
    ///
    /// Two of them, because whether a transfer may use cellular data is fixed
    /// on the session's configuration and cannot be set per task the way it
    /// can on a plain download request. Before this, "Wi-Fi only" applied to
    /// file downloads and quietly not to streams — which are most downloads —
    /// so a phone that stepped out of Wi-Fi range carried on over cellular.
    /// The cellular one keeps the identifier the single session had, so the
    /// system hands back any transfer that was running under it.
    @ObservationIgnored
    private lazy var assetSession: AVAssetDownloadURLSession = makeAssetSession(
        identifier: "\(Self.sessionPrefix).streamdownloads", allowsCellular: true
    )

    @ObservationIgnored
    private lazy var wifiAssetSession: AVAssetDownloadURLSession = makeAssetSession(
        identifier: Self.wifiStreamSession, allowsCellular: false
    )

    /// The name of the stream session that is kept off cellular: a stream in
    /// any other may use it.
    nonisolated static var wifiStreamSession: String { "\(sessionPrefix).streamdownloads.wifi" }

    private var assetSessions: [AVAssetDownloadURLSession] { [assetSession, wifiAssetSession] }

    private func makeAssetSession(identifier: String, allowsCellular: Bool) -> AVAssetDownloadURLSession {
        let cfg = URLSessionConfiguration.background(withIdentifier: identifier)
        // Not discretionary, even though that is the only way to keep the
        // system's own Live Activity off (see AVAssetDownloadTask.h). A
        // discretionary stream fetches its playlist and then holds every
        // segment for "an optimal time" — on a phone off its charger, that
        // was never: movies sat at the playlist's 1.4 MB indefinitely. The
        // Live Activity's cancel button is handled in `classify`.
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        cfg.allowsCellularAccess = allowsCellular
        // One connection, so segments are asked for in order.
        //
        // Left to itself AVFoundation opens several at once and pulls segments
        // out of order — 2, 3, 1, 4 — which is harmless against a static host
        // and ruinous against this one: Jellyfin encodes a segment on demand,
        // and a request for one outside the range the running encode covers
        // kills that encode and starts another at the new offset. Parallel
        // fetching of an on-demand transcode is a queue of jobs killing each
        // other. In order, it is one encode read straight through.
        cfg.httpMaximumConnectionsPerHost = 1
        // A segment of a transcode is not sent until the server has encoded
        // it, and when the client has caught up with the encoder each request
        // sits open waiting for the next one to be written. On a server that
        // encodes slowly that wait can outlast the default minute, and a
        // timeout there fails a transfer that was doing exactly what it
        // should. Three minutes matches the stall limit: past that the sweep
        // has an opinion anyway.
        cfg.timeoutIntervalForRequest = Self.stallLimit
        return AVAssetDownloadURLSession(
            configuration: cfg,
            assetDownloadDelegate: self,
            delegateQueue: Self.assetDelegateQueue
        )
    }

    /// Where the stream sessions deliver: one serial queue of their own, not
    /// the main one. A stream reports progress per segment, and whatever the
    /// system held back while the app was away arrives in one go as it comes
    /// back — on the main queue that was a burst of work in front of the
    /// first touch. Progress hops to the main actor at most twice a second
    /// (`progressHopDue`); the few callbacks that must be on the record
    /// before the task's completion is read do so with `onMainNow`.
    nonisolated static let assetDelegateQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "aquarium.downloads.streams"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return q
    }()

    /// Runs `body` on the main actor before returning. A stream's "finished
    /// downloading to" has to be written before its completion, which comes
    /// next on the same serial queue, is handled — a hop that merely queued
    /// the work could land after the completion's own hop, which then found
    /// no package on the record (see `didFinishDownloadingTo`). Waiting here
    /// keeps that order. Main never waits on the stream queue, so this cannot
    /// deadlock; called on main (unit tests), it runs in place.
    nonisolated static func onMainNow(_ body: @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
        }
    }

    /// Every task the three sessions are carrying, each with the session it
    /// runs in — see `DownloadTaskKey`.
    private func everyTask() async -> [(session: URLSession, task: URLSessionTask)] {
        var out: [(session: URLSession, task: URLSessionTask)] = []
        for s in [session] + assetSessions.map({ $0 as URLSession }) {
            for task in await s.allTasks { out.append((s, task)) }
        }
        return out
    }

    /// The tasks that are still transfers: running, or made and not yet
    /// resumed. A task the system is cancelling, or has finished with, is
    /// listed by `allTasks` until its completion has been delivered, and it
    /// is about to be — adopting it as a running download claimed a slot
    /// for a transfer that was already over. The state is read after the
    /// listing comes back, so a task that completed in between reads as
    /// completed.
    private func liveTasks() async -> [(session: URLSession, task: URLSessionTask)] {
        await everyTask().filter { $0.task.state == .running || $0.task.state == .suspended }
    }

    /// A task this process has made for an item: whatever an earlier task
    /// under the same key had left behind is forgotten, and the key answers
    /// to this item from now on.
    private func register(_ task: URLSessionTask, in session: URLSession, for itemId: String) {
        let key = DownloadTaskKey(session, task)
        task.taskDescription = itemId
        completedTasks.remove(key)
        retiredTasks.remove(key)
        abandonedTasks.remove(key)
        wifiOnlyTasks.remove(key)
        tasks[key] = itemId
        #if canImport(UIKit)
        // Started with the app behind — see `restartDemotedTransfers`.
        if UIApplication.shared.applicationState == .background { startedBehind.insert(itemId) }
        #endif
    }

    /// Transfers this process started while the app was in the background:
    /// the next episode of a season, begun when the one before it landed
    /// overnight. A stream task resumed from the background may be demoted
    /// to discretionary (AVAssetDownloadTask.h), and a file task started
    /// there was seen to sit at nothing until the app was next in front —
    /// so these are checked when it is. See `restartDemotedTransfers`.
    @ObservationIgnored
    private var startedBehind: Set<String> = []

    /// The task's last callback has been handled; nothing it says afterwards
    /// — and no listing of it — is a transfer.
    private func noteCompleted(_ key: DownloadTaskKey) {
        tasks[key] = nil
        retiredTasks.remove(key)
        abandonedTasks.remove(key)
        wifiOnlyTasks.remove(key)
        // A music library is thousands of tasks in one run; the set is only
        // guarding against a listing made in the same instant, so it needn't
        // remember them all.
        if completedTasks.count >= 4096 { completedTasks.removeAll(keepingCapacity: true) }
        completedTasks.insert(key)
    }

    /// The completion handlers the system hands over when it relaunches the
    /// app to deliver a session's background events, one per session: all
    /// three can be woken at once, and a single slot lost all but the last.
    @ObservationIgnored
    private var backgroundCompletionHandlers: [String: () -> Void] = [:]

    func setBackgroundCompletionHandler(_ handler: @escaping () -> Void, for identifier: String) {
        backgroundCompletionHandlers[identifier] = handler
    }

    /// Items between their transfer ending and their record saying how it
    /// went: the file or package being opened and measured, which for a
    /// stream is a walk over thousands of segments. The record still reads
    /// `.downloading` all that while, with no task and nothing heard from it,
    /// so the stall sweep and the relaunch sweep took a download that had
    /// just finished for one that had stuck, and queued it again.
    @ObservationIgnored
    private var finishing: Set<String> = []
    /// Sessions whose "that's all the events" arrived while something above
    /// was still settling. Called back only once it has: told straight away,
    /// the system suspended the app mid-check, and a download that finished
    /// overnight came back in the morning as interrupted and started again.
    @ObservationIgnored
    private var eventsWaitingOnFinish: [String] = []

    /// The end of a transfer, checked and recorded with the app held awake
    /// for it, and with the sweeps kept off it until the record says how it
    /// went.
    private func settle(_ itemId: String, _ work: () async -> Void) async {
        finishing.insert(itemId)
        #if canImport(UIKit)
        let hold = BackgroundHold("DownloadFinish")
        #endif
        await work()
        finishing.remove(itemId)
        emptyResumes[itemId] = nil
        // What makes a finished film or episode whole offline — subtitles,
        // skip markers, the Info page — asked for while the app is still
        // held awake for the finish, and before the system is told it may
        // suspend it. In a task of its own that nobody waited for, a season
        // that finished in the background mostly never got them.
        if let rec = record(for: itemId), rec.status == .complete, !rec.isAudio {
            fetchingSidecars += 1
            await DownloadSidecars.fetchAfterFinish(itemId)
            fetchingSidecars -= 1
        }
        #if canImport(UIKit)
        hold.end()
        #endif
        if finishing.isEmpty, fetchingSidecars == 0 { releaseBackgroundEvents() }
    }

    /// Finished downloads whose small files are being fetched under the
    /// finish's own hold; the sessions' "that's all" waits for these too.
    @ObservationIgnored
    private var fetchingSidecars = 0

    /// Everything the app was woken for is done: the records and the queue go
    /// to disk now, before the system is told it may suspend the app. Left to
    /// the usual delayed write, a wake that started the next download and was
    /// suspended a moment later kept that item in the saved queue, and the
    /// next launch started it a second time.
    private func releaseBackgroundEvents() {
        guard !eventsWaitingOnFinish.isEmpty else { return }
        flushPersisted(inline: true)
        for identifier in eventsWaitingOnFinish {
            backgroundCompletionHandlers.removeValue(forKey: identifier)?()
        }
        eventsWaitingOnFinish.removeAll()
    }

    private override init() {
        super.init()
        Launch.mark("downloads init")
        records = Self.loadRecords()
        rebuildRecordIndex()
        queue = Self.loadQueue()
        pendingItems = Self.loadPendingItems()
        Self.emptyDiscarded()
        Launch.mark("downloads loaded: \(records.count) records")
        // Anything the last run left mid-transfer is picked back up; the
        // background session may already be doing it, in which case adopting it
        // here is what advances the queue when it lands.
        //
        // After the first frame. Asking the sessions what they hold is what
        // makes them — three background sessions, which on a phone is a round
        // trip each to the download daemon — and the moment they exist the
        // system replays every callback it held while the app was away, on
        // the main queue. Started from here, inside the app's `init`, all of
        // that ran before anything was drawn.
        Launch.afterFirstFrame { [weak self] in
            guard let self else { return }
            Task { await self.reconcile() }
            Task { await self.watchForStalls() }
        }
        watchConcurrency()
        adoptWatchState()
        watchSession()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let cellularOnly = path.usesInterfaceType(.cellular)
                && !path.usesInterfaceType(.wifi) && !path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor [weak self] in self?.pathChanged(satisfied: satisfied, cellularOnly: cellularOnly) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "aquarium.downloads.path"))
        // What `persistQueue` held back goes to disk before the app can be
        // suspended and reclaimed.
        #if canImport(UIKit)
        let backgrounded = UIApplication.didEnterBackgroundNotification
        #else
        let backgrounded = NSApplication.willTerminateNotification
        #endif
        NotificationCenter.default.addObserver(forName: backgrounded, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                DownloadManager.shared.wentBehind = true
                DownloadManager.shared.flushPersisted()
            }
        }
        #if os(iOS)
        // On the way out, while the app still counts as in front — see
        // `handOffBeforeBackground`.
        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                DownloadManager.shared.handOffBeforeBackground()
                DownloadManager.shared.stayAwakeForStreams()
            }
        }
        #endif
        // Everything downloaded before artwork was kept locally, filled in the
        // next time there is a network to fill it from. One pass, cheapest
        // priority, and each picture is skipped the moment it is found on disk.
        let existing = records
        Task.detached(priority: .background) {
            // Stopped at the first request that gets no answer at all. Away
            // from the server, every missing picture waited out the whole
            // request timeout in turn, one record after another.
            for record in existing {
                guard await DownloadArtwork.cache(record) else { break }
            }
        }
    }

    // MARK: - Storage layout

    static var root: URL {
        _ = rootPrepared
        let base = rootPath
        if !FileManager.default.fileExists(atPath: base.path) { prepareRoot() }
        return base
    }

    /// Once a launch, whether or not the directory was already there: the
    /// exclusion used to be set only by whoever created it, and `freeSpace`
    /// got there first on a fresh install and created it without.
    private nonisolated static let rootPrepared: Void = prepareRoot()

    private nonisolated static func prepareRoot() {
        let base = rootPath
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // Nothing under here belongs in a backup: the media is excluded
        // file by file when it lands, but the metadata, partial files and
        // resume data beside it used to ride along with the container.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = base
        try? url.setResourceValues(values)
    }

    /// Where the downloads live, as an address and nothing more.
    ///
    /// `root` and `folder(for:)` make the directory as a side effect of being
    /// asked where it is, which is right when something is about to be written
    /// there and wrong for the artwork lookups in `DownloadArtwork`: those are
    /// read from inside view bodies, several times per row, and a path helper
    /// that touches the disk on every draw is not one.
    nonisolated static var rootPath: URL {
        AppDirectory.url(.applicationSupportDirectory)
            // "FellyJin" is the pre-Aquarium name, kept so existing downloads are found
            .appendingPathComponent("FellyJin/Downloads", isDirectory: true)
    }

    /// The folder name for an item. A Jellyfin id is 32 hex characters and is
    /// used as is; an id from anywhere less trustworthy is escaped so it can
    /// only ever name one folder directly under the root.
    nonisolated static func folderName(for itemId: String) -> String {
        let name = JellyfinClient.pathId(itemId)
        return name.isEmpty ? "item" : name
    }

    nonisolated static func folderPath(for itemId: String) -> URL {
        rootPath.appendingPathComponent(folderName(for: itemId), isDirectory: true)
    }

    static func folder(for itemId: String) -> URL {
        let url = root.appendingPathComponent(folderName(for: itemId), isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// What a change of account owes the downloads: every task the sessions
    /// are still running carries the leaving account's token in its request,
    /// so every one of them stops. Nothing that was asked for is lost by it.
    /// What was waiting or arriving stays in the queue, in its order, as the
    /// leaving account's (see `isHeld`): it carries on when that account is
    /// signed in again, and waits on the Downloads page under any other. It
    /// used to be thrown away — the queue, the half-fetched files and all —
    /// by a switch that is one tap and says nothing of it.
    ///
    /// `tokenEnds` when the token is finished with: a sign-out, a sign-in
    /// the server stopped honouring. What a transfer had fetched can't be
    /// carried on then — a stream's package asks for its segments with the
    /// old token, and a file's resume data has the old request archived in
    /// it — so both go, and the download starts over when its account is
    /// back. A switch between accounts that both stay signed in keeps them.
    ///
    /// Finished downloads stay either way: they are the device's files and
    /// carry no credentials.
    func endSession(tokenEnds: Bool = true) {
        isEndingSession = true
        defer { isEndingSession = false }
        // The account the downloads were last made over to: the session
        // itself may be gone already (an expiry) or be the next one's (a
        // sign-in over another).
        let leaving = watchUser ?? JellyfinClient.shared.session?.userId
        // A copy being made again gives way to the one it was to replace,
        // which plays: put off, not given up, so it isn't called fetched
        // again and is asked for again by whoever it belongs to. Deleted
        // with the rest, a title that played fine was gone.
        for rec in records where rec.keptPath != nil && rec.status != .complete {
            putBackKept(rec.itemId, forGood: false, countsAsTry: false)
            guard tokenEnds, var back = record(for: rec.itemId), let begun = back.remadePath else { continue }
            if begun != back.hlsPath { Self.discard(Self.hlsURL(forRelativePath: begun)) }
            back.remadePath = nil
            back.remadeFraction = nil
            save(back)
        }
        wantingRoom.removeAll()
        // The transfers. A switch keeps what they had (the file session is
        // asked for resume data); their last words find the item already
        // back in the queue and change nothing.
        // The server is told to stop converting for each, under the leaving
        // account's sign-in while there still is one: with the app no
        // longer asking, it would otherwise convert to the end of its
        // time-out for nobody.
        for itemId in Set(tasks.values) {
            stopEncode(of: itemId)
            cancelTasks(for: itemId, keepingProgress: !tokenEnds)
            forgetProgressThrottle(itemId)
        }
        // Lookups still in flight put their entry back when they are
        // answered (`resolveThenStart`): the account they were for has gone.
        active.removeAll()
        retryingAfterCancel.removeAll()
        retryWake?.cancel()
        retryWake = nil
        // Whose it all is, said on anything from before that was kept.
        if let leaving {
            for i in queue.indices where owner(of: queue[i]) == nil { queue[i].ownerUserId = leaving }
        }
        // Settled here rather than by the cancels coming back: what was
        // arriving is waiting again, ahead of what had not started, in the
        // order it was asked for.
        let unfinished = records
            .filter { ($0.status == .downloading || $0.status == .queued) && !finishing.contains($0.itemId) }
            .sorted { $0.createdAt < $1.createdAt }
        for var rec in unfinished {
            if rec.ownerUserId == nil { rec.ownerUserId = leaving }
            rec.status = .queued
            rec.errorMessage = nil
            save(rec)
            if tokenEnds { discardPartialPackage(rec.itemId) }
            guard !queue.contains(where: { $0.itemId == rec.itemId }) else { continue }
            queue.insert(QueuedDownload(
                itemId: rec.itemId, title: rec.title, series: rec.series,
                season: rec.season, episode: rec.episode,
                quality: rec.quality, isRetry: true, type: rec.type, ownerUserId: rec.ownerUserId,
                mediaSourceId: rec.mediaSourceId, version: rec.version
            ), at: requeueIndex(for: rec))
        }
        persistQueue()
        persistPendingItems()
        guard tokenEnds else { return }
        let fm = FileManager.default
        if let folders = try? fm.contentsOfDirectory(at: Self.rootPath, includingPropertiesForKeys: nil) {
            for folder in folders {
                try? fm.removeItem(at: folder.appendingPathComponent("resume.data"))
            }
        }
    }

    /// Set while `endSession` runs, so that nothing it stops makes room for
    /// the next in the queue to start under the account being left.
    @ObservationIgnored
    private var isEndingSession = false

    // MARK: - Whose a waiting download is

    /// The account a queue entry belongs to: the one that asked for it, or
    /// failing that the one its record says downloaded it. Nil for what was
    /// queued before either was kept, which is anyone's.
    private func owner(of entry: QueuedDownload) -> String? {
        entry.ownerUserId ?? record(for: entry.itemId)?.ownerUserId
    }

    /// Whether a queue entry is another account's, and so waits: started
    /// here, it would be fetched under the wrong name, or by the address the
    /// other account was given. It carries on by itself when its account is
    /// signed in again; this one can take it over (`startHeld`) or remove it.
    func isHeld(_ entry: QueuedDownload) -> Bool {
        guard let owner = owner(of: entry) else { return false }
        return owner != JellyfinClient.shared.session?.userId
    }

    /// What a held entry's row says about why it is waiting. Nil for one
    /// that isn't held.
    func heldNote(for entry: QueuedDownload) -> String? {
        guard isHeld(entry), let owner = owner(of: entry) else { return nil }
        if let name = JellyfinClient.shared.accounts.first(where: { $0.userId == owner })?.userName, !name.isEmpty {
            return "Waiting for \(name), who asked for it"
        }
        return "Waiting for the account that asked for it"
    }

    /// Start another account's waiting download as the account signed in
    /// now. The server is asked about the item afresh, under this account,
    /// and builds its own address for it: nothing the other account was
    /// given is replayed, and what it had fetched is not carried on.
    func startHeld(_ itemId: String) {
        guard let i = queue.firstIndex(where: { $0.itemId == itemId }), isHeld(queue[i]),
              let me = JellyfinClient.shared.session?.userId else { return }
        takeOver(itemId)
        // The item as the other account was shown it is not this one's to
        // build from; `start` asks the server again.
        pendingItems[itemId] = nil
        persistPendingItems()
        queue[i].ownerUserId = me
        queue[i].isRetry = false
        queue[i].retryAt = nil
        queue[i].reason = nil
        persistQueue()
        pump()
    }

    /// Make an unfinished download of another account's this account's to
    /// fetch, from nothing: its package and resume data, which ask with the
    /// other account's token, and the address it was given all go.
    private func takeOver(_ itemId: String) {
        guard let rec = record(for: itemId), rec.status != .complete, !belongsToCurrentAccount(rec) else { return }
        // The item as the other account was shown it, too.
        pendingItems[itemId] = nil
        persistPendingItems()
        discardPartialPackage(itemId)
        _ = Self.takeResumeData(for: itemId)
        guard var mine = record(for: itemId) else { return }
        mine.ownerUserId = JellyfinClient.shared.session?.userId
        mine.watchedBy = nil
        mine.sourceURL = ""
        mine.autoRetries = 0
        save(mine)
    }

    /// The account changed, or was found out at launch: the watch state on
    /// the downloads becomes this account's, and what it had waiting in the
    /// queue carries on.
    func sessionChanged() {
        serverPlayedAt = [:]
        adoptWatchState()
        pump()
    }

    private func watchSession() {
        withObservationTracking {
            _ = prefs.session?.userId
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sessionChanged()
                self.watchSession()
            }
        }
    }

    func mediaURL(for record: DownloadRecord) -> URL? {
        guard record.status == .complete else { return nil }
        if let path = record.hlsPath {
            let url = Self.hlsURL(forRelativePath: path)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        guard !record.fileName.isEmpty else { return nil }
        let url = Self.folder(for: record.itemId).appendingPathComponent(record.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// A downloaded stream lives where AVFoundation put it, and only the path
    /// relative to the app's home directory survives a relaunch — the container
    /// itself is moved by the system between launches.
    nonisolated static func hlsURL(forRelativePath path: String) -> URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)
    }

    /// Where thrown-away packages and folders wait to be emptied. Beside the
    /// downloads, not under them: every folder under the root is read as a
    /// download.
    nonisolated static var discardPath: URL {
        rootPath.deletingLastPathComponent().appendingPathComponent("Discarded", isDirectory: true)
    }

    /// Throw away a stream package, or any folder of downloaded bytes,
    /// without waiting for it to go.
    ///
    /// A transcoded film is thousands of segment files, and taking them one
    /// by one was the main thread's work wherever a download was deleted,
    /// started over or replaced. The worst of them arrived with the app
    /// coming back from the background: a download started over at another
    /// quality, the old rung's late "finished" replayed on return, its
    /// package removed on the spot while the screen waited — on a phone in
    /// Low Power Mode, a frozen app.
    ///
    /// So the folder is moved aside — one rename, which leaves its address
    /// empty at once, as every caller expects — and emptied off the main
    /// thread. A rename that fails (another volume, a name already taken)
    /// falls back to removing it where it is, still off the main thread.
    nonisolated static func discard(_ url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let bin = discardPath
        try? fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let aside = bin.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = (try? fm.moveItem(at: url, to: aside)) != nil ? aside : url
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: target)
        }
    }

    /// Whatever a previous run moved aside and didn't live to empty.
    nonisolated static func emptyDiscarded() {
        Task.detached(priority: .background) {
            try? FileManager.default.removeItem(at: discardPath)
        }
    }

    /// The inverse: a location AVFoundation handed over, as the path relative
    /// to the home directory that `hlsURL` expects. AVFoundation hands over a
    /// URL relative to home, and `relativePath` is that; an absolute URL —
    /// which nothing promises it won't send — is cut down to the same form,
    /// so the two callbacks that report a package always agree on its name.
    nonisolated static func homeRelativePath(_ location: URL) -> String {
        if location.baseURL != nil { return location.relativePath }
        let full = location.path
        for home in [NSHomeDirectory(), URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path] {
            if full.hasPrefix(home + "/") { return String(full.dropFirst(home.count + 1)) }
        }
        return location.relativePath
    }

    /// Every record on disk, read as the manager is first touched — which is
    /// during the first frame, so it stays synchronous: a list that briefly
    /// read as empty would be believed by the offline screen and by the
    /// background session's own events, which can arrive at launch.
    ///
    /// Made cheap instead. The meta files are read and decoded side by side
    /// rather than one after another, and checking a finished file no longer
    /// creates its folder on the way (see `folderPath(for:)`).
    private static func loadRecords() -> [DownloadRecord] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: rootPath, includingPropertiesForKeys: nil),
              !dirs.isEmpty
        else { return [] }
        var found = [DownloadRecord?](repeating: nil, count: dirs.count)
        found.withUnsafeMutableBufferPointer { slots in
            // Each iteration writes only its own slot.
            nonisolated(unsafe) let slots = slots
            DispatchQueue.concurrentPerform(iterations: dirs.count) { index in
                let meta = dirs[index].appendingPathComponent("meta.json")
                guard let data = try? Data(contentsOf: meta),
                      let record = try? JSONDecoder().decode(DownloadRecord.self, from: data)
                else { return }
                slots[index] = verified(record)
            }
        }
        return found.compactMap { $0 }.sorted { $0.createdAt > $1.createdAt }
    }

    /// A record claiming to be finished, checked against the disk it claims to
    /// be on. One whose file has gone is a failure with a Retry on it, not a
    /// tile that looks downloaded and does nothing at all when tapped — which
    /// is what a missing file used to be, because the only thing that noticed
    /// was the player, and the player never opened to say so.
    private nonisolated static func verified(_ record: DownloadRecord) -> DownloadRecord {
        guard record.status == .complete else { return record }
        let present: Bool
        if let path = record.hlsPath {
            present = FileManager.default.fileExists(atPath: hlsURL(forRelativePath: path).path)
        } else {
            present = !record.fileName.isEmpty && FileManager.default.fileExists(
                atPath: folderPath(for: record.itemId).appendingPathComponent(record.fileName).path
            )
        }
        guard !present else { return record }
        var broken = record
        broken.status = .error
        broken.errorMessage = "The file is no longer on this device"
        broken.receivedBytes = 0
        return broken
    }

    /// The same finding, from the one other place it surfaces: something tapped
    /// a download whose file has since gone.
    func markMissing(_ itemId: String) {
        guard var rec = record(for: itemId), rec.status == .complete else { return }
        rec.status = .error
        rec.errorMessage = "The file is no longer on this device"
        rec.receivedBytes = 0
        save(rec)
    }

    /// `toDisk: false` updates what the screens show without re-encoding
    /// meta.json — for the byte counts of a running transfer, which change
    /// constantly and mean nothing after a relaunch.
    ///
    /// `quietly` puts the record in the list without telling the screens
    /// that the list changed — see `noteProgress`. Whoever reads the list
    /// next still gets it, and the revisions still move.
    private func save(_ record: DownloadRecord, toDisk: Bool = true, quietly: Bool = false) {
        if toDisk {
            // Encoded here, written elsewhere: the write is a file created,
            // filled and renamed, and a draining music library asks for three
            // of them per song. In order, on one queue, so the last state
            // saved is the one left on disk.
            let meta = Self.folder(for: record.itemId).appendingPathComponent("meta.json")
            if let data = try? JSONEncoder().encode(record) {
                Self.metaWriter.async { try? data.write(to: meta, options: .atomic) }
            }
        }
        recordsRevision &+= 1
        if !record.isAudio { videoRevision &+= 1 }
        if let i = index(of: record.itemId) {
            // The stored list itself, past the observation the macro wraps
            // `records` in.
            if quietly, records[i].status == record.status { _records[i] = record } else { records[i] = record }
        } else {
            records.insert(record, at: 0)
            // Counted from the end, so that this — the common change — moves
            // nobody else's place. See `recordIndex`.
            recordIndex[record.itemId] = records.count - 1
        }
        if statuses[record.itemId] != record.status { statuses[record.itemId] = record.status }
        // A transfer that has stopped — finished, failed, cancelled back to
        // the queue — is described by its record again.
        if record.status != .downloading { liveProgress[record.itemId] = nil }
        // Failed with an older copy still here. Looked at a turn later: most
        // failures are put back in the queue in the same breath.
        if record.status == .error, record.keptPath != nil {
            let itemId = record.itemId
            Task { @MainActor [weak self] in
                guard let self, self.record(for: itemId)?.status == .error, !self.isQueuedOrRunning(itemId) else { return }
                self.putBackKept(itemId, forGood: true)
            }
        }
    }

    /// Where meta.json files are written. Drained before the app is put away
    /// — see `flushPersisted`.
    private nonisolated static let metaWriter = DispatchQueue(label: "Aquarium.downloads.meta", qos: .utility)

    private func index(of itemId: String) -> Int? {
        guard let fromEnd = recordIndex[itemId] else {
            return records.firstIndex { $0.itemId == itemId }
        }
        let i = records.count - 1 - fromEnd
        guard i >= 0, i < records.count, records[i].itemId == itemId else {
            return records.firstIndex { $0.itemId == itemId }
        }
        return i
    }

    private func rebuildRecordIndex() {
        let last = records.count - 1
        recordIndex = Dictionary(
            records.enumerated().map { ($0.element.itemId, last - $0.offset) }, uniquingKeysWith: { first, _ in first }
        )
        let now = Dictionary(records.map { ($0.itemId, $0.status) }, uniquingKeysWith: { first, _ in first })
        if statuses != now { statuses = now }
    }

    private nonisolated static let queueKey = "download_queue"

    private static func loadQueue() -> [QueuedDownload] {
        guard let data = UserDefaults.standard.data(forKey: queueKey) else { return [] }
        return (try? JSONDecoder().decode([QueuedDownload].self, from: data)) ?? []
    }

    /// Held up while a batch is being added: a season is a hundred calls to
    /// `enqueue`, and writing the whole queue and every item it carries once per
    /// episode is a hundred rewrites of a file that only the last one matters.
    @ObservationIgnored
    private var isBatching = false

    /// Marks the queue for writing. Written a second later, once, however
    /// many changes land in between — see `flushPersisted`.
    private func persistQueue() {
        guard !isBatching else { return }
        queueNeedsWrite = true
        schedulePersist()
    }

    // Everything waiting on a download is written a second after the last
    // change rather than on every one. As a queued season drains, each start
    // used to re-encode and rewrite the queue and every item still waiting:
    // a hundred writes of a file that only the last one mattered for. The
    // write can't be lost to the app being put away — going to the background
    // writes it at once — only to a crash inside that second, which the
    // relaunch's reconcile already copes with.

    @ObservationIgnored private var queueNeedsWrite = false
    @ObservationIgnored private var pendingItemsNeedWrite = false
    @ObservationIgnored private var persistTask: Task<Void, Never>?

    private func schedulePersist() {
        guard persistTask == nil else { return }
        // A long queue is a big file, and a second apart is a lot of big
        // files; a whole music library draining gets five.
        let wait: Duration = queue.count > 200 ? .seconds(5) : .seconds(1)
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.flushPersisted(inline: false)
        }
    }

    /// The write before this one, so that two of them can't land out of order.
    @ObservationIgnored private var persistWrite: Task<Void, Never>?

    /// Writes whatever is marked.
    ///
    /// `inline` is for the app being put away, where the write has to have
    /// happened by the time this returns. Otherwise the encoding is done off
    /// the main actor: with a music library queued this is thousands of items,
    /// media sources and all, and it was a hitch in every scroll and every
    /// tap, once a second, for as long as the queue took to drain.
    func flushPersisted(inline: Bool = true) {
        if inline { Self.metaWriter.sync {} }
        persistTask?.cancel()
        persistTask = nil
        let queue = queueNeedsWrite ? self.queue : nil
        let items = pendingItemsNeedWrite ? pendingItems : nil
        queueNeedsWrite = false
        pendingItemsNeedWrite = false
        guard queue != nil || items != nil else { return }
        if inline {
            // Whatever is still being written is older than this, and must
            // not land after it.
            persistWrite?.cancel()
            persistWrite = nil
            Self.write(queue: queue, items: items)
            return
        }
        let earlier = persistWrite
        persistWrite = Task.detached(priority: .utility) {
            await earlier?.value
            guard !Task.isCancelled else { return }
            Self.write(queue: queue, items: items)
        }
    }

    private nonisolated static func write(queue: [QueuedDownload]?, items: [String: BaseItem]?) {
        if let queue, let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: queueKey)
        }
        if let items {
            if let data = try? JSONEncoder().encode(items) {
                try? data.write(to: pendingItemsFile, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: pendingItemsFile)
            }
        }
    }

    // The queue is only half of what a waiting download needs: the URL it will
    // be fetched from is built out of the item itself, and until now that item
    // was held in memory only. A relaunch — after a crash, or after the system
    // reclaimed a suspended app — brought the queue back with nothing to build
    // URLs from, and every entry was discarded on sight. It goes to disk with
    // the queue now, trimmed of the fields only a detail page reads.

    /// By `rootPath`: the directory exists by the time anything is queued,
    /// and this is read off the main actor.
    private nonisolated static var pendingItemsFile: URL {
        rootPath.appendingPathComponent("queued-items.json")
    }

    private static func loadPendingItems() -> [String: BaseItem] {
        guard let data = try? Data(contentsOf: pendingItemsFile) else { return [:] }
        return (try? JSONDecoder().decode([String: BaseItem].self, from: data)) ?? [:]
    }

    private func persistPendingItems() {
        guard !isBatching else { return }
        pendingItemsNeedWrite = true
        schedulePersist()
    }

    /// Everything a download URL and a record are built from, and nothing a
    /// hundred queued episodes should be carrying to disk.
    private static func trimmed(_ item: BaseItem) -> BaseItem {
        var out = item
        out.Overview = nil
        out.Taglines = nil
        out.Genres = nil
        out.People = nil
        out.Studios = nil
        out.BackdropImageTags = nil
        // Chapters, trickplay tiles and blur hashes play no part in a
        // download, and a song needs only its audio stream described: with a
        // music library queued, the file holding all of this was rewritten
        // every five seconds until the queue drained, and once more on the
        // main thread each time the app went to the background.
        out.Chapters = nil
        out.Trickplay = nil
        out.ImageBlurHashes = nil
        if item.type == "Audio" || item.type == "AudioBook" {
            out.MediaSources = item.MediaSources?.map { source in
                var kept = source
                kept.MediaStreams = source.MediaStreams?.filter { $0.type == "Audio" }
                return kept
            }
        }
        return out
    }

    // MARK: - Free space

    /// Free bytes on the volume downloads live on, or nil when it can't be told.
    /// Nonisolated, so a screen can ask off the main thread.
    nonisolated static func freeSpace() -> Int64? {
        _ = rootPrepared
        let base = rootPath
        let values = try? base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let v = values?.volumeAvailableCapacityForImportantUsage, v > 0 { return v }
        let legacy = try? FileManager.default.attributesOfFileSystem(forPath: base.path)
        return (legacy?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    /// Total estimated size of a set of items at one quality, or nil when none
    /// of them can be estimated.
    /// The rest of what is queued or running, by the same estimates the space
    /// check uses: a running transfer's remainder, and the whole of anything
    /// still waiting.
    var bytesStillToCome: Int64 {
        var sum: Int64 = 0
        for rec in records where rec.status == .downloading || rec.status == .queued {
            let whole = rec.totalBytes > 0 ? rec.totalBytes : (rec.projectedBytes ?? rec.estimatedBytes ?? 0)
            sum += max(0, whole - live(rec).receivedBytes)
        }
        for entry in queue where record(for: entry.itemId) == nil {
            guard let item = pendingItems[entry.itemId],
                  let e = Self.estimateTotal([item], quality: DownloadQualities.named(entry.quality)) else { continue }
            sum += e
        }
        return min(Int64.max / 4, sum)
    }

    static func estimateTotal(_ items: [BaseItem], quality: DownloadQuality) -> Int64? {
        var sum: Int64 = 0
        var known = false
        for item in items {
            guard let e = JellyfinClient.estimateDownloadSize(item: item, quality: quality) else { continue }
            known = true
            // Saturating: the sizes are the server's word, and a total past
            // what an Int64 holds is "too big", not a reason to trap. Held
            // under half the range so the headroom added to it fits too.
            sum = min(Int64.max / 2, sum + min(max(0, e), Int64.max / 4))
        }
        return known ? sum : nil
    }

    /// What a batch would need against what there is. Nil when either side is
    /// unknowable, which queues as before — this exists to catch the obvious
    /// failure, not to become a new way to fail.
    struct SpaceVerdict: Sendable {
        var needed: Int64
        var free: Int64
        var fits: Bool
        /// Rungs below the chosen one that would fit, cheapest fit first.
        var alternatives: [DownloadQuality]
    }

    static func checkSpace(for items: [BaseItem], quality: DownloadQuality) -> SpaceVerdict? {
        guard let need = estimateTotal(items, quality: quality), let disk = freeSpace() else { return nil }
        // What is free once everything already asked for has landed. Against
        // the disk alone, a second season queued before the first had arrived
        // was measured against room the first was about to fill.
        let free = max(0, disk - shared.bytesStillToCome)
        if need + spaceHeadroom <= free {
            return SpaceVerdict(needed: need, free: free, fits: true, alternatives: [])
        }
        let alternatives = DownloadQualities.all.filter { alt in
            guard alt.label != quality.label, let n = estimateTotal(items, quality: alt) else { return false }
            return n + spaceHeadroom <= free
        }
        return SpaceVerdict(needed: need, free: free, fits: false, alternatives: alternatives)
    }

    // MARK: - Queueing

    func record(for itemId: String) -> DownloadRecord? {
        index(of: itemId).map { records[$0] }
    }

    /// How a download stands, for a menu: see `statuses`. Nil with no record.
    func status(of itemId: String) -> DownloadRecord.Status? { statuses[itemId] }

    /// `status(of:)` for a menu that has the server's item in hand: a film
    /// or an episode the server has since given a new id is still on the
    /// device under its old one (`completeRecord(matching:)`), and the menu
    /// offered "Download" for it all the same, because it asked by id alone.
    ///
    /// Reads `statuses` and nothing else that is observed, as `status(of:)`
    /// does, so an open menu is rebuilt only when a download's state changes
    /// (which is also the only time this answer can).
    func status(matching item: BaseItem) -> DownloadRecord.Status? {
        if let known = statuses[item.Id] { return known }
        return aliasId(for: item) == nil ? nil : .complete
    }

    /// The id the finished download of `item` is kept under: its own, or the
    /// one it had when it was downloaded. Nil when it isn't downloaded.
    func downloadedId(matching item: BaseItem) -> String? {
        if let known = statuses[item.Id] { return known == .complete ? item.Id : nil }
        return aliasId(for: item)
    }

    /// Finished downloads by what they are, for `status(matching:)`: built
    /// once per change to the records, since a series' menu asks about every
    /// episode each time it is drawn.
    private struct Aliases {
        var revision: Int
        var user: String?
        var episodes: [String: String] = [:]
        var films: [String: [(ticks: Int64, id: String)]] = [:]
    }

    private func aliasId(for item: BaseItem) -> String? {
        let user = JellyfinClient.shared.session?.userId
        if aliases?.revision != recordsRevision || aliases?.user != user {
            var built = Aliases(revision: recordsRevision, user: user)
            // The stored list, not `records`: reading that would have every
            // menu redrawn each time a download's progress is saved.
            for rec in _records where rec.status == .complete && belongsToCurrentAccount(rec) {
                if rec.isEpisode, let series = rec.seriesId, let season = rec.season, let episode = rec.episode {
                    built.episodes["\(series)|\(season)|\(episode)"] = rec.itemId
                } else if rec.type == "Movie" {
                    built.films[rec.name, default: []].append((rec.runTimeTicks, rec.itemId))
                }
            }
            aliases = built
        }
        if item.isEpisode {
            guard let series = item.SeriesId, let season = item.ParentIndexNumber,
                  let episode = item.IndexNumber else { return nil }
            return aliases?.episodes["\(series)|\(season)|\(episode)"]
        }
        guard item.kind == "Movie", let runtime = item.RunTimeTicks, runtime > 0 else { return nil }
        return aliases?.films[item.title]?.first { abs($0.ticks - runtime) < 5 * 10_000_000 }?.id
    }

    /// The finished download of this film or episode: by its id, or failing
    /// that, by what it is. Deleted from the server and added back, an item
    /// comes back under a new id, and its download — still on the device,
    /// still playable — was never matched again: the title streamed instead,
    /// and Download was offered a second time.
    ///
    /// Strict about it, because a wrong match plays the wrong thing: only
    /// this account's downloads; an episode of the same series by id (two
    /// shows can share a name and an S1E1); a film of the same name and, to
    /// within a few seconds, the same length — the same file scanned again,
    /// not a remake.
    func completeRecord(matching item: BaseItem) -> DownloadRecord? {
        if let rec = record(for: item.Id) { return rec.status == .complete ? rec : nil }
        if item.isEpisode {
            guard let seriesId = item.SeriesId, let season = item.ParentIndexNumber,
                  let episode = item.IndexNumber else { return nil }
            return records.first {
                $0.status == .complete && $0.isEpisode && $0.seriesId == seriesId
                    && $0.season == season && $0.episode == episode && belongsToCurrentAccount($0)
            }
        }
        guard item.kind == "Movie", let runtime = item.RunTimeTicks, runtime > 0 else { return nil }
        return records.first {
            $0.status == .complete && $0.type == "Movie" && $0.name == item.title
                && abs($0.runTimeTicks - runtime) < 5 * 10_000_000 && belongsToCurrentAccount($0)
        }
    }

    /// A download found under an id the server no longer has; see
    /// `completeRecord(matching:)`. Moved over to the new id once the server
    /// has said the old one is gone — never on a guess — and only at the next
    /// launch, when nothing can be playing it.
    ///
    /// `confirmedGone` is for a caller the server has already told — the
    /// sync, whose request for the old id came back 404 — which needs no
    /// second asking.
    func noteFoundUnderNewId(_ oldId: String, newId: String, confirmedGone: Bool = false) {
        guard oldId != newId, pendingRekeys[oldId] == nil else { return }
        if confirmedGone {
            pendingRekeys[oldId] = newId
            return
        }
        Task {
            do {
                _ = try await JellyfinClient.shared.item(oldId)
            } catch APIError.server(let status, _) where status == 404 {
                pendingRekeys[oldId] = newId
            } catch {}
        }
    }

    private static let rekeysKey = "downloads.pendingRekeys"

    private var pendingRekeys: [String: String] = UserDefaults.standard
        .dictionary(forKey: DownloadManager.rekeysKey) as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(pendingRekeys, forKey: Self.rekeysKey) }
    }

    /// Moves a download over to the id its item has now, so its watch state
    /// goes to an item that exists. See `completeRecord(matching:)`.
    func rekey(_ oldId: String, to newId: String) {
        guard oldId != newId, record(for: newId) == nil, var rec = record(for: oldId),
              rec.status == .complete else { return }
        flushPersisted(inline: true)
        let from = Self.folderPath(for: oldId)
        let to = Self.folderPath(for: newId)
        guard (try? FileManager.default.moveItem(at: from, to: to)) != nil else { return }
        DownloadArtwork.forget(itemId: oldId)
        records.removeAll { $0.itemId == oldId }
        rebuildRecordIndex()
        if let states = shelvedProgress[oldId] {
            shelvedProgress[oldId] = nil
            shelvedProgress[newId] = states
        }
        rec.itemId = newId
        // Its files have new ids too; the name still says which it was.
        rec.mediaSourceId = nil
        rec.progressSynced = false
        rec.progressRevision += 1
        save(rec)
        Self.log.notice("Download \(oldId, privacy: .public) is now \(newId, privacy: .public) on the server")
    }

    func isQueuedOrRunning(_ itemId: String) -> Bool {
        if active.contains(itemId) { return true }
        if let queuedIds { return queuedIds.contains(itemId) }
        let ids = Set(queue.map(\.itemId))
        queuedIds = ids
        return ids.contains(itemId)
    }

    /// Where an item that isn't here yet has got to.
    enum TransferState: Sendable { case queued, downloading }

    /// For a row to draw: waiting, arriving, or neither. Reads `queue` so that
    /// a row asking is told when the queue changes — `isQueuedOrRunning`
    /// answers from its cached set and tells nobody.
    func transferState(of itemId: String) -> TransferState? {
        if active.contains(itemId) { return .downloading }
        guard !queue.isEmpty else { return nil }
        return isQueuedOrRunning(itemId) ? .queued : nil
    }

    /// How many songs — or audiobooks — are waiting or arriving.
    func audioBacklog(books: Bool) -> Int {
        let wanted = books ? "AudioBook" : "Audio"
        var n = 0
        for entry in queue where entry.type == wanted { n += 1 }
        for id in active where record(for: id)?.type == wanted { n += 1 }
        return n
    }

    /// Wait until one of these has a transfer in the system's hands (or is
    /// already here), for a caller that runs with the app behind and may be
    /// put to sleep when it returns: a shortcut. False when none got that
    /// far in time, or none can for now (paused, waiting for Wi-Fi).
    func waitUntilHandedOver(_ ids: [String], atMost seconds: TimeInterval = 8) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            let started = Set(tasks.values)
            if ids.contains(where: { started.contains($0) || record(for: $0)?.status == .complete }) { return true }
            if isPaused || heldForWiFi || !ids.contains(where: { isQueuedOrRunning($0) }) { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// Whether the signed-in account may download at all: the server's
    /// "allow media downloads" for it (`TranscodeRights.downloads`). Every
    /// menu that offers a download shows it greyed out as "Download Not
    /// Available" while this is false; this is what stands behind them, so
    /// that no route queues what the server would answer 403 to. What is
    /// already on the device, and what was queued before the server said
    /// no, is left alone.
    var mayDownload: Bool { TranscodeAccess.shared.rights.downloads }

    /// What to say when something asks for a download the account may not have.
    static let refusedNote = TranscodeRights.downloadRefusedNote

    /// Queue one item. The disk-space check is the caller's — the views run it
    /// so they can offer the smaller rungs in a dialog.
    /// False when it was already here or on its way, so the caller doesn't
    /// say it was queued.
    @discardableResult
    func enqueue(item: BaseItem, quality: DownloadQuality) -> Bool {
        guard mayDownload else { return false }
        guard completeRecord(matching: item) == nil, !isQueuedOrRunning(item.Id) else { return false }
        append(item, quality: quality)
        return true
    }

    /// Start again at another quality, for a download that is waiting or
    /// arriving: the person has come back to the Download menu — they forgot
    /// it was on its way, or want it at another rung — and chosen one. What
    /// had come down goes, as a stop would take it, and the item goes to the
    /// back of the queue at the new rung. False when there was nothing on its
    /// way to replace, so the caller doesn't say it was.
    @discardableResult
    func restart(item: BaseItem, quality: DownloadQuality) -> Bool {
        guard mayDownload, isQueuedOrRunning(item.Id) else { return false }
        cancel(item.Id)
        guard !isQueuedOrRunning(item.Id), completeRecord(matching: item) == nil else { return false }
        append(item, quality: quality)
        return true
    }

    /// The same for a season or a series: the episodes on their way start
    /// over at `quality`, the ones not asked for yet are queued at it, and the
    /// downloaded ones are left alone. All go in the order given.
    @discardableResult
    func restart(items: [BaseItem], quality: DownloadQuality) -> (restarted: Int, queued: Int) {
        guard mayDownload else { return (0, 0) }
        let arriving = items.filter { isQueuedOrRunning($0.Id) }
        stop(items: arriving)
        let result = enqueue(items: items, quality: quality)
        let restarted = Set(arriving.map(\.Id)).intersection(queue.map(\.itemId)).count
        return (restarted, result.queued - restarted)
    }

    /// Stop every episode of a season or a series that is on its way. Returns
    /// how many there were.
    @discardableResult
    func stop(items: [BaseItem]) -> Int {
        let arriving = items.filter { isQueuedOrRunning($0.Id) }
        // The waiting ones first: stopping a running one sets the queue going,
        // and it would start the next of these only for it to be stopped a
        // moment later.
        for item in arriving where !active.contains(item.Id) { cancel(item.Id) }
        for item in arriving where active.contains(item.Id) { cancel(item.Id) }
        return arriving.count
    }

    /// The queueing itself, for a caller that has already checked the item
    /// isn't downloaded or waiting.
    private func append(_ item: BaseItem, quality: DownloadQuality) {
        // Original when the server won't convert for this account: it sent
        // the whole file under a "480p" label otherwise. See `TranscodeAccess`.
        let quality = TranscodeAccess.shared.downloadQuality(quality)
        pendingItems[item.Id] = Self.trimmed(item)
        persistPendingItems()
        let version = DownloadVersions.noted(item)
        queue.append(QueuedDownload(
            itemId: item.Id,
            title: Self.displayTitle(item),
            series: item.SeriesName,
            season: item.ParentIndexNumber,
            episode: item.IndexNumber,
            quality: quality.label,
            type: item.type,
            ownerUserId: JellyfinClient.shared.session?.userId,
            mediaSourceId: version.id,
            version: version.name
        ))
        persistQueue()
        pump()
        if !isBatching { persistAdd() }
    }

    /// What was just asked for goes to disk now, not a second from now.
    ///
    /// Everything else about the queue is written on a delay
    /// (`schedulePersist`), and what that can lose to a crash is put right
    /// from the records at the next launch. An item just added has no
    /// record: until the write there was nothing anywhere to say it had been
    /// asked for, and a crash or a kill in that second, five with a long
    /// queue, lost it without a word.
    ///
    /// Once per add, and once for a whole batch (a season is one write, as
    /// it was). Written before this returns while the queue is short; a long
    /// one, a music library, is encoded off the main actor as its delayed
    /// writes are, started now.
    private func persistAdd() {
        queueNeedsWrite = true
        pendingItemsNeedWrite = true
        flushPersisted(inline: queue.count <= Self.addWrittenInline)
    }

    private static let addWrittenInline = 50

    /// Queue a batch, skipping anything already downloaded or already waiting.
    /// Returns how many were newly queued and how many were skipped.
    @discardableResult
    func enqueue(items: [BaseItem], quality: DownloadQuality) -> (queued: Int, skipped: Int) {
        guard mayDownload else { return (0, 0) }
        var queued = 0, skipped = 0
        isBatching = true
        // What is already waiting, worked out once. `isQueuedOrRunning`
        // rebuilds its set after every change to the queue, which for a batch
        // that changes it every time round — a whole music library — was the
        // queue read through once per song.
        var waiting = Set(queue.map(\.itemId)).union(active)
        for item in items {
            if completeRecord(matching: item) != nil || !waiting.insert(item.Id).inserted {
                skipped += 1
            } else {
                append(item, quality: quality)
                queued += 1
            }
        }
        isBatching = false
        persistQueue()
        persistPendingItems()
        pump()
        if queued > 0 { persistAdd() }
        return (queued, skipped)
    }

    /// Replay a download that stopped with an error. Retries go to the *front*
    /// of the queue — it is something the user already asked for and watched
    /// fail — but they still wait their turn, because firing a dozen stalled
    /// transfers at once is generally what stalled them.
    ///
    /// This is the person's Retry. It asks the server about the item again
    /// and builds a new address (`askAfresh`) whenever the stored one has
    /// been refused or has used up its automatic goes, and whenever nothing
    /// fetched would be lost by it. The stored address was replayed every
    /// time before: an item the server had since given a new id, a source
    /// it no longer had, a session it had forgotten, failed the same way at
    /// each press. Only a failure with part of the download still here, and
    /// no refusal behind it, carries on from the address it had, because
    /// what was fetched belongs to that address.
    func retry(_ itemId: String) { requeue(itemId, byPerson: true) }

    /// Whether there is anything on the device a new go could carry on
    /// from: a stream's package, a file's resume data.
    private func hasPartToCarryOn(_ rec: DownloadRecord) -> Bool {
        if rec.transport == .hls { return Self.partialPackage(of: rec) != nil }
        return FileManager.default.fileExists(atPath: Self.resumeDataFile(for: rec.itemId).path)
    }

    /// Put a failed download at the front of the queue: by the person
    /// (`retry`), or by the app for a copy it is fetching a second time,
    /// which replays what it has.
    private func requeue(_ itemId: String, byPerson: Bool) {
        guard record(for: itemId) != nil, !isQueuedOrRunning(itemId) else { return }
        // Another account's failure, asked for again by this one: this
        // account's to fetch now, from nothing (see `takeOver`).
        if JellyfinClient.shared.isSignedIn { takeOver(itemId) }
        guard var rec = record(for: itemId) else { return }
        rec.status = .queued
        rec.errorMessage = nil
        // A tap is a fresh start for the counter: the person has looked at
        // the failure and asked again, and gets the full run of automatic
        // goes behind that.
        rec.autoRetries = 0
        if byPerson, !hasPartToCarryOn(rec) { rec.askAfresh = true }
        save(rec)
        queue.insert(QueuedDownload(
            itemId: itemId, title: rec.title, series: rec.series,
            season: rec.season, episode: rec.episode,
            quality: rec.quality, isRetry: true, type: rec.type, ownerUserId: rec.ownerUserId,
            mediaSourceId: rec.mediaSourceId, version: rec.version
        ), at: 0)
        persistQueue()
        pump()
    }

    /// Say what is wrong with a finished download, or that nothing is. Nil is
    /// also what Keep says: it is as good as it will be.
    func noteFault(_ fault: String?, in itemId: String) {
        guard var rec = record(for: itemId), rec.status == .complete, rec.fault != fault else { return }
        rec.fault = fault
        // Kept as it is: what a new copy had fetched has nothing to wait for.
        if fault == nil { forgetRemake(&rec) }
        save(rec)
    }

    /// What happens to a download after its last byte is in, before it is
    /// done with: read through, and whatever is missing fetched again. The
    /// Downloads page lists it under Downloading meanwhile, with the striped
    /// bar, so nobody is left to find a fault and press a button about it.
    enum Finishing: Equatable, Sendable {
        case checking
        /// Fetching this many parts again, a segment at a time.
        case fixing(parts: Int)
        /// Parts still to fetch, stopped short — the server out of reach, or
        /// the title playing — and asked for again by itself. Shown until
        /// the download is whole, so a row gone means a download done.
        case waiting(parts: Int)
    }

    #if DEBUG
    /// Under a UI test, what each finished stream reads as once it has been
    /// looked over: "whole", or what is wrong with it.
    private(set) var verdictsForTests: [String: String] = [:]
    func noteVerdictForTests(_ verdict: String?, for itemId: String) { verdictsForTests[itemId] = verdict }
    #endif

    /// The downloads being finished off now, by item id — see `Finishing`.
    private(set) var finishingSteps: [String: Finishing] = [:]
    /// When each one's row went up, so a check that takes a moment doesn't
    /// flash a row on and off.
    @ObservationIgnored private var finishingSince: [String: Date] = [:]
    /// The shortest time a row stays up, so the step can be seen and read.
    /// Longer under a UI test, whose look at the screen comes once a second.
    nonisolated static var finishingShownFor: TimeInterval {
        #if DEBUG
        if TestRuntime.isUITest { return 4 }
        #endif
        return 1.5
    }

    /// Counts each step set, so a row held up to be seen is only taken down
    /// if no step has been set on it since.
    @ObservationIgnored private var finishingTurn: [String: Int] = [:]

    func setFinishing(_ phase: Finishing?, for itemId: String) {
        let turn = finishingTurn[itemId, default: 0] + 1
        finishingTurn[itemId] = turn
        guard let phase else {
            guard finishingSteps[itemId] != nil else { return }
            let shown = finishingSince[itemId].map { Date().timeIntervalSince($0) } ?? .infinity
            guard shown < Self.finishingShownFor else {
                finishingSteps[itemId] = nil
                finishingSince[itemId] = nil
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.finishingShownFor - shown))
                guard let self, self.finishingTurn[itemId] == turn else { return }
                self.finishingSteps[itemId] = nil
                self.finishingSince[itemId] = nil
            }
            return
        }
        if finishingSteps[itemId] == nil { finishingSince[itemId] = Date() }
        finishingSteps[itemId] = phase
    }

    /// A finished stream with parts missing, made again from the start: an
    /// encode of its own, in one go. False, and nothing touched, when it
    /// can't be — with no server in reach the damaged copy is the only one —
    /// or can't start now: paused, or on cellular with Wi-Fi only.
    ///
    /// The damaged copy is not thrown away for it. It is set aside
    /// (`keptPath`) until the new one has landed, and put back if that fails,
    /// is cancelled, or the server goes: a film with two seconds missing is
    /// worth more than no film.
    @discardableResult
    func downloadAgain(_ itemId: String) -> Bool {
        guard var rec = record(for: itemId), rec.status == .complete, rec.transport == .hls,
              !JellyfinClient.shared.isOffline, belongsToCurrentAccount(rec), !isQueuedOrRunning(itemId),
              !isPaused, !heldForWiFi, !rec.isNotMadeAgain,
              PlayerActions.active != .video, !MusicPlayer.shared.hasOpen(downloaded: itemId),
              let source = URL(string: rec.sourceURL)
        else { return false }
        // Nor into a disk that would fill part-way: the old copy stays until
        // the new one is in, so there has to be room for both. Left with its
        // fault, and begun by a later sweep once there is room.
        guard hasDiskRoom(toRemake: rec) else {
            Self.log.notice("\(itemId, privacy: .public): not made again yet — no room on the device for a second copy")
            return false
        }
        // Only when it can start at once. Waiting its turn in the queue it
        // was neither the old copy nor the new, and could not be watched
        // until whatever was ahead of it had finished. Asked for again when
        // there is room (`pump`).
        guard hasRoomNow(for: rec) else {
            wantingRoom.insert(itemId)
            return false
        }
        wantingRoom.remove(itemId)
        // What an earlier go had fetched, if the server went in the middle.
        let begun = rec.remadePath.flatMap {
            FileManager.default.fileExists(atPath: Self.hlsURL(forRelativePath: $0).path) ? $0 : nil
        }
        if let partial = rec.partialPath, partial != rec.hlsPath, partial != begun {
            Self.discard(Self.hlsURL(forRelativePath: partial))
        }
        rec.keptPath = rec.hlsPath
        rec.keptBytes = max(rec.receivedBytes, rec.totalBytes)
        Self.discard(Self.folder(for: itemId).appendingPathComponent(DownloadRepair.fileName))
        rec.hlsPath = nil
        rec.partialPath = begun
        rec.remadePath = nil
        rec.remadeFor = rec.fault ?? rec.remadeFor
        rec.loadedFraction = nil
        rec.projectedBytes = nil
        rec.receivedBytes = 0
        rec.totalBytes = 0
        rec.verifyFailures = 0
        rec.fault = nil
        rec.fetchedAgain = true
        // The server keeps an encode by its session: asked under the old one
        // it could hand back the same segments. Not when carrying on, which
        // asks for the rest of what this session began.
        if begun == nil { rec.sourceURL = JellyfinClient.withNewPlaySession(source).absoluteString }
        rec.status = .error
        save(rec)
        requeue(itemId, byPerson: false)
        // Not started after all: back to the copy there was.
        guard active.contains(itemId) else {
            putBackKept(itemId, forGood: false, countsAsTry: false)
            return false
        }
        watchCopiesBeingReplaced()
        return true
    }

    /// Downloads to be made again that had no room to start.
    @ObservationIgnored
    private var wantingRoom: Set<String> = []

    /// Free bytes on the downloads' volume as everything here measures it
    /// (`freeSpace`): what the system would clear for the asking counts.
    var freeBytes: Int64? {
        #if DEBUG
        if let freeBytesForTests { return freeBytesForTests }
        #endif
        return Self.freeSpace()
    }

    #if DEBUG
    /// What the device is said to have free, for a test of a full one.
    @ObservationIgnored var freeBytesForTests: Int64?
    #endif

    /// Kept free beyond what a transfer is expected to take.
    static let spareRoom: Int64 = 200_000_000

    /// Whether a second copy of a finished stream would fit beside the first.
    /// True where the free space can't be told.
    private func hasDiskRoom(toRemake rec: DownloadRecord) -> Bool {
        guard let free = freeBytes else { return true }
        return free > max(rec.receivedBytes, rec.totalBytes) + Self.spareRoom
    }

    /// Whether a download put at the front of the queue now would start now.
    private func hasRoomNow(for rec: DownloadRecord, reaping: Bool = true) -> Bool {
        if reaping { reapGhosts() }
        guard active.count < max(1, prefs.downloadConcurrency) else { return false }
        return !Self.isTranscode(quality: rec.quality, type: rec.type)
            || active.intersection(startedAsTranscode).count < prefs.transcodesAtOnce
    }

    /// The most times a new copy is put off by the server without getting
    /// any further before that go at it is given up.
    static let mostRemakes = 5

    /// The most new copies begun for one download that came to nothing —
    /// the disk filled, the server put it off `mostRemakes` times, what
    /// landed was worse — before the copy there is is kept for good. Each
    /// is an encode of the whole title on the server.
    static let mostRemakeRounds = 3

    /// Throw away what a new copy had fetched, and that one was wanted.
    private func forgetRemake(_ rec: inout DownloadRecord) {
        if let begun = rec.remadePath, begun != rec.hlsPath { Self.discard(Self.hlsURL(forRelativePath: begun)) }
        rec.remadePath = nil
        rec.remadeFor = nil
        rec.remakeTries = nil
        rec.remadeFraction = nil
    }

    /// A server that goes away in the middle of a transfer is not a failure
    /// anyone reports: the system asks again by itself, for minutes, and
    /// nothing else in the app need be talking to the server to notice. For
    /// a title being made again that is minutes without the copy it had, so
    /// one that has gone quiet has the server asked after. No answer, and
    /// `connectivityChanged` has nothing to wait for.
    private func watchCopiesBeingReplaced() {
        guard replacedCopyWatch == nil, records.contains(where: { $0.keptPath != nil }) else { return }
        replacedCopyWatch = Task { [weak self] in
            defer { self?.replacedCopyWatch = nil }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.replacedCopyLook)
                guard let self else { return }
                let waiting = self.records.filter { $0.keptPath != nil }
                guard !waiting.isEmpty else { return }
                let now = Date()
                let quiet = waiting.filter {
                    now.timeIntervalSince(self.activityAt[$0.itemId] ?? .distantPast) >= Self.replacedCopyQuiet
                        && !self.finishing.contains($0.itemId)
                }
                guard !quiet.isEmpty, !(await JellyfinClient.shared.checkOnline()),
                      JellyfinClient.shared.isOffline else { continue }
                for rec in quiet { self.putBackKept(rec.itemId, forGood: false) }
            }
        }
    }

    @ObservationIgnored private var replacedCopyWatch: Task<Void, Never>?
    private static let replacedCopyLook: Duration = .seconds(5)
    private static let replacedCopyQuiet: TimeInterval = 10

    /// The new copy isn't coming: the one it was to replace is the download
    /// again. `forGood` when this go at a new one is over. Otherwise it is
    /// only put off — the server went, downloads were paused, it lost its
    /// turn — and what it had fetched stays (`remadePath`) for the next go
    /// to carry on from: started over each time, a film on a line that came
    /// and went was never done. `countsAsTry` when it was the server that put
    /// it off; a few of those with nothing more fetched and it is for good.
    ///
    /// For good is not the same as done. A second copy that never landed
    /// was once put down as fetched (`fetchedAgain`), so the copy that would
    /// not open looked as good as it would get and was never made again.
    /// Now only `byPerson` — they stopped it — keeps the old copy as it is.
    /// A go that failed leaves the fault on the record, to be begun again by
    /// a later sweep when what stopped it has passed, `mostRemakeRounds`
    /// times at most.
    /// False when there is no older copy to go back to.
    @discardableResult
    func putBackKept(_ itemId: String, forGood: Bool, countsAsTry: Bool = true, byPerson: Bool = false) -> Bool {
        guard let kept = record(for: itemId)?.keptPath, record(for: itemId)?.status != .complete else { return false }
        guard FileManager.default.fileExists(atPath: Self.hlsURL(forRelativePath: kept).path) else {
            if var rec = record(for: itemId) {
                rec.keptPath = nil
                rec.keptBytes = nil
                save(rec)
            }
            return false
        }
        var forGood = forGood
        var tries = 0
        let reached = liveProgress[itemId]?.fraction ?? record(for: itemId)?.loadedFraction ?? 0
        if !forGood, let rec = record(for: itemId) {
            // Further than last time is not the same try over again.
            let further = reached > (rec.remadeFraction ?? 0) + 0.01
            tries = further ? 0 : (rec.remakeTries ?? 0)
            if countsAsTry { tries += 1 }
            if tries >= Self.mostRemakes { forGood = true }
        }
        stopTransfers(itemId, keepingPackage: !forGood)
        guard var rec = record(for: itemId) else { return false }
        let begun = forGood ? nil : [rec.partialPath, rec.hlsPath].compactMap { $0 }.first {
            $0 != kept && FileManager.default.fileExists(atPath: Self.hlsURL(forRelativePath: $0).path)
        }
        for path in Set([rec.hlsPath, rec.partialPath].compactMap { $0 }) where path != kept && path != begun {
            Self.discard(Self.hlsURL(forRelativePath: path))
        }
        measuredStreamBytes[itemId] = nil
        projectionFraction[itemId] = nil
        emptyResumes[itemId] = nil
        rec.hlsPath = kept
        rec.partialPath = nil
        rec.receivedBytes = rec.keptBytes ?? rec.receivedBytes
        rec.totalBytes = rec.receivedBytes
        rec.keptPath = nil
        rec.keptBytes = nil
        rec.projectedBytes = nil
        rec.loadedFraction = 1
        rec.verifyFailures = 0
        rec.autoRetries = 0
        rec.errorMessage = nil
        if forGood {
            let why = rec.remadeFor
            let rounds = (rec.remakeRounds ?? 0) + 1
            forgetRemake(&rec)
            // No second copy came of it.
            rec.fetchedAgain = nil
            if byPerson || why == nil || rounds >= Self.mostRemakeRounds {
                rec.fault = nil
                rec.keptAsIs = true
                rec.remakeRounds = nil
            } else {
                rec.fault = why
                rec.remakeRounds = rounds
            }
            awaitingPackage.remove(itemId)
        } else {
            rec.remadePath = begun
            rec.remakeTries = tries
            rec.remadeFraction = max(reached, rec.remadeFraction ?? 0)
            // Still wanted: the sweep starts it again from the record, with
            // no need to read the old copy through for what is known.
            rec.fault = rec.remadeFor
            rec.fetchedAgain = nil
            // Before iOS 18 a package's place is only told as its transfer
            // ends, which for one stopped here is in a moment.
            if begun == nil { awaitingPackage.insert(itemId) } else { awaitingPackage.remove(itemId) }
        }
        rec.status = .complete
        save(rec)
        let after = forGood ? (rec.keptAsIs == true ? "didn't come, and the one there was is kept" : "didn't come (go \(rec.remakeRounds ?? 0) of \(Self.mostRemakeRounds)); to be begun again")
            : "is put off"
        Self.log.notice("\(itemId, privacy: .public): the new copy \(after, privacy: .public); back to the one there was")
        return true
    }

    /// Put back with the new copy's package not yet known: see `putBackKept`.
    @ObservationIgnored
    private var awaitingPackage: Set<String> = []

    /// Where a transfer the app puts back goes: ahead of everything not yet
    /// started, but behind the others put back that were started before it.
    /// Each pushed onto the very front in turn, a pause over episodes 1, 2
    /// and 3 brought them back 3, 2, 1.
    private func requeueIndex(for rec: DownloadRecord) -> Int {
        queue.firstIndex { entry in
            guard entry.isRetry, let other = record(for: entry.itemId) else { return true }
            return other.createdAt > rec.createdAt
        } ?? queue.count
    }

    /// iOS cancelling a transfer itself, over and over, with nothing new
    /// arriving between one cancel and the next — suspected on a phone in Low
    /// Power Mode that "struggled to get going again" after the background.
    /// Each was picked back up two seconds later, uncounted, so nothing
    /// stopped it: cancel, requeue, start, cancel. Never written off for it (a swipe-away
    /// cancels every download, and those are picked back up — see the
    /// `.cancelled` case in `didCompleteWithError`), but each go that
    /// brought nothing waits longer than the last.
    func interruptionDelay(_ itemId: String, bytes: Int64) -> TimeInterval {
        let last = systemInterruptions[itemId]
        let count = last.map { bytes > $0.bytes ? 1 : $0.count + 1 } ?? 1
        systemInterruptions[itemId] = (count, bytes)
        return Self.interruptionDelays[min(count, Self.interruptionDelays.count) - 1]
    }

    static let interruptionDelays: [TimeInterval] = [2, 10, 30, 60]

    @ObservationIgnored
    private var systemInterruptions: [String: (count: Int, bytes: Int64)] = [:]

    /// Put a transfer that stopped through no fault of its own back in the
    /// queue, after a wait — the app's own retry, as against the one behind
    /// the button.
    ///
    /// This is what "resiliency" comes down to. A download over a connection
    /// that comes and goes used to end in one of two places: a row in the
    /// failed list with a Retry on it, or a bar that had stopped moving and
    /// nobody to say so. Now a dropped link, a request that timed out, a
    /// server that went away and came back, a transfer the stall sweep gave up
    /// on — each puts the download back at the front of the queue and, when
    /// it starts again, picks up from what had already arrived (see `start`).
    /// Nothing is asked of the person holding the phone unless the same thing
    /// keeps happening from the same place.
    ///
    /// `countsAsAttempt` is false when the failure was plainly the network's —
    /// the device has no route at all — because a phone with no signal is not
    /// evidence that the download is broken, and counting it would exhaust
    /// the retries on a long train journey. Those wait for the path to come
    /// back rather than for a timer.
    ///
    /// `carrying` is the entry being put back, when there was one and it
    /// says something the record doesn't (a lookup that failed before any
    /// record was made: that the file is to come as a stream).
    private func scheduleAutomaticRetry(
        _ itemId: String, reason: String, countsAsAttempt: Bool, after uncountedDelay: TimeInterval = 2,
        carrying entry: QueuedDownload? = nil
    ) {
        // Never a download that has finished: whatever thought it stuck was
        // looking at it from before it landed.
        guard var rec = record(for: itemId), rec.status != .complete, !isQueuedOrRunning(itemId) else { return }
        forgetProgressThrottle(itemId)
        lastSeenBytes[itemId] = nil

        // A copy being made again does not wait in the queue, where it is
        // neither the old one nor the new and nothing can be watched: paused,
        // held for Wi-Fi, set aside for another or failing, the old copy is
        // the download until the new one can go on (`DownloadRepair.sweep`).
        // Not for the app's own stop and start, which is back in a moment.
        if rec.keptPath != nil, reason != Self.reconnectReason, !(reason == Self.pausedReason && !isPaused),
           !(reason == Self.wifiOnlyReason && !heldForWiFi) {
            let own = [Self.pausedReason, Self.yieldedReason, Self.wifiOnlyReason].contains(reason) || !hasDownloadRoute
            if putBackKept(itemId, forGood: false, countsAsTry: countsAsAttempt && !own) {
                if !own { lookAgainAtRemakes() }
                pump()
                return
            }
        }

        let waitingForNetwork = !hasDownloadRoute
        if countsAsAttempt && !waitingForNetwork { rec.autoRetries += 1 }
        guard rec.autoRetries <= Self.maxAutomaticRetries else {
            rec.status = .error
            rec.errorMessage = "\(reason) — stopped after \(Self.maxAutomaticRetries) attempts"
            // Every go at this address has failed: a Retry asks the server
            // about the item again instead of for the same thing a seventh
            // time.
            rec.askAfresh = true
            save(rec)
            pump()
            return
        }

        let delay: TimeInterval
        let words: String?
        if reason == Self.pausedReason, !isPaused {
            // The pause was lifted before its cancel came back. Read as a
            // pause, the row said "Paused" under a running queue and waited
            // two seconds while something behind it took its place.
            delay = 0
            words = nil
        } else if reason == Self.wifiOnlyReason {
            // Stopped to be started again under Wi-Fi only (`keepOffCellular`).
            // On Wi-Fi that is at once; off it, the queue itself holds
            // until Wi-Fi is back (`pump`), and the row says why.
            delay = 0
            words = heldForWiFi ? reason : nil
        } else if waitingForNetwork {
            delay = Self.networkWaitFallback
            words = "\(reason) — waiting for a connection"
        } else {
            let attempt = max(0, min(rec.autoRetries - 1, Self.retryDelays.count - 1))
            delay = countsAsAttempt ? Self.retryDelays[attempt] : uncountedDelay
            words = countsAsAttempt ? "\(reason) — trying again" : reason
        }

        rec.status = .queued
        rec.errorMessage = words
        save(rec)
        queue.insert(QueuedDownload(
            itemId: itemId, title: rec.title, series: rec.series,
            season: rec.season, episode: rec.episode,
            quality: rec.quality, isRetry: entry?.isRetry ?? true,
            retryAt: Date().addingTimeInterval(delay), reason: words, type: rec.type ?? entry?.type,
            asStream: entry?.asStream, ownerUserId: rec.ownerUserId ?? entry?.ownerUserId,
            // What was asked for last, which a record left by an earlier
            // go may not be.
            mediaSourceId: entry?.mediaSourceId ?? rec.mediaSourceId,
            version: entry?.mediaSourceId == nil ? rec.version : entry?.version
        ), at: requeueIndex(for: rec))
        persistQueue()
        Self.log.notice("Requeued \(itemId, privacy: .public): \(words ?? reason, privacy: .public)")
        pump()
    }

    /// Downloads can't run for now — paused, no line they may use — so each
    /// copy being made again gives way to the one it was to replace, which
    /// can be watched. Not a try: nothing was wrong with it.
    private func putOffRemakes() {
        for rec in records where rec.keptPath != nil && rec.status != .complete {
            putBackKept(rec.itemId, forGood: false, countsAsTry: false)
        }
    }

    /// A new copy put off by a failure is asked for again after a while;
    /// nothing else would until the app next came to the front.
    private func lookAgainAtRemakes() {
        Task { @MainActor in
            try? await Task.sleep(for: Self.remakeWait)
            DownloadRepair.sweep()
        }
    }

    private static let remakeWait: Duration = .seconds(60)

    /// The radio came or went.
    private func pathChanged(satisfied: Bool, cellularOnly: Bool) {
        let was = hasDownloadRoute
        pathIsSatisfied = satisfied
        pathIsCellularOnly = cellularOnly
        if was, !hasDownloadRoute { putOffRemakes() }
        guard hasDownloadRoute, !was else { return }
        routeCameBack()
    }

    private func routeCameBack() {
        // Back. Anything that was holding for this goes now, and the running
        // transfers get their stall clock put back to zero: whatever they
        // failed to receive while the path was down was not their fault.
        let now = Date()
        for id in active { activityAt[id] = now }
        for i in queue.indices where queue[i].retryAt != nil { queue[i].retryAt = nil }
        for i in queue.indices where queue[i].reason == Self.wifiOnlyReason { queue[i].reason = nil }
        persistQueue()
        pump()
        // And whatever was being fixed.
        DownloadRepair.sweep()
    }

    /// Sleep until the earliest scheduled retry falls due, then pump. Replaced
    /// whenever the queue changes, so it always tracks the nearest one.
    private func armRetryWake() {
        retryWake?.cancel()
        retryWake = nil
        let now = Date()
        guard let soonest = queue.compactMap(\.retryAt).filter({ $0 > now }).min() else { return }
        let wait = soonest.timeIntervalSince(now)
        retryWake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.pump()
        }
    }

    @discardableResult
    func retryAllFailed() -> Int {
        let failed = records.filter { $0.status == .error }
        for rec in failed { retry(rec.itemId) }
        return failed.count
    }

    /// Taken out of the queue by the person. An entry that had already
    /// started once — put back by a pause, a stall, a relaunch — has a record
    /// and part of a file behind it; both go. Left behind, the record was
    /// shown nowhere and the partial file sat on disk for good.
    func cancelQueued(_ itemId: String) {
        removeFromQueue(itemId)
        if putBackKept(itemId, forGood: true, byPerson: true) { return }
        if let rec = record(for: itemId), rec.status != .complete { delete(itemId) }
    }

    private func removeFromQueue(_ itemId: String) {
        queue.removeAll { $0.itemId == itemId }
        pendingItems[itemId] = nil
        persistQueue()
        persistPendingItems()
    }

    // MARK: - Pausing

    /// Held by the person rather than by the network. Kept across launches:
    /// a paused queue that started itself again the next time the app was
    /// woken would not have been paused at all.
    private(set) var isPaused = UserDefaults.standard.bool(forKey: DownloadManager.pausedKey) {
        didSet { UserDefaults.standard.set(isPaused, forKey: Self.pausedKey) }
    }

    private static let pausedKey = "downloads.paused"

    /// For the toast that says something was queued: without it a download
    /// waited behind a pause set days ago — from the system's Live Activity,
    /// perhaps — with nothing to say why.
    var pausedNote: String { isPaused ? " · downloads are paused" : "" }
    /// What a transfer stopped by a pause says in its row, and how its
    /// cancellation is told from a stall's when it comes back round.
    private static let pausedReason = "Paused"
    /// What a transfer set aside by lowering Parallel downloads says, and why
    /// its cancellation isn't counted against it either.
    private static let yieldedReason = "Waiting for a free slot"

    /// Stop the queue where it is, or let it go again.
    ///
    /// Pausing takes the running transfers down the way the stall sweep does —
    /// cancelled so as to be carried on with, not written off — so each goes
    /// back to the front of the queue with what it had fetched, and nothing
    /// new starts until the pause is lifted. It is asked for from the
    /// Downloads page.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        Self.log.notice("Downloads \(paused ? "paused" : "resumed", privacy: .public)")
        if paused {
            putOffRemakes()
            for itemId in active where tasks.values.contains(itemId) && retryingAfterCancel[itemId] == nil {
                stopEncode(of: itemId, puttingOff: true)
                retryingAfterCancel[itemId] = Self.pausedReason
                cancelTasks(for: itemId, keepingProgress: true)
            }
        } else {
            for i in queue.indices where queue[i].reason?.hasPrefix(Self.pausedReason) == true {
                queue[i].retryAt = nil
                queue[i].reason = nil
            }
            persistQueue()
            pump()
            DownloadRepair.sweep()
        }
    }

    // MARK: - Handing the batch to the system

    /// The most the hand-off below starts at once. A season, comfortably;
    /// not a music library, which the system would take as many hundreds of
    /// simultaneous transfers.
    private static let handOffLimit = 16

    /// The app is about to leave the front. Start what is still waiting now,
    /// so the system carries the batch through without the app.
    ///
    /// The queue normally starts the next item when one lands. Behind, that
    /// means the system has to wake the app to do it, and a file transfer
    /// started from the background is one the system treats as
    /// discretionary: it may be put off for hours. So a batch left running
    /// used to finish the item that was arriving and then sit. Started here,
    /// while the app still counts as in front, the rest are already in the
    /// system's hands, and it runs them whether or not the app is woken.
    /// A stream started from the background is demoted to discretionary
    /// outright (see AVAssetDownloadTask.h), which on a phone off its charger
    /// means it sits; started here, it isn't.
    ///
    /// What still holds: a pause, Wi-Fi only, and retries waiting out a delay.
    /// What gives way is the Parallel downloads limit and the transcodes
    /// allowed at a time, for this batch: the extras run alongside until they
    /// land, and the pump starts nothing new until the count is back under
    /// it. Nothing running is set aside on the way back in; transcodes the
    /// system hadn't begun are (`bringBackWaitingTranscodes`).
    ///
    /// Asked on every resignation, which includes pulling down Control
    /// Centre: telling the two apart isn't possible here. Starting files
    /// early then is harmless. Transcodes are taken back the moment the app
    /// is in front again (`appBecameActive`), all but any that already have a
    /// segment.
    func handOffBeforeBackground() {
        guard !isPaused, !queue.isEmpty, !JellyfinClient.shared.isOffline, JellyfinClient.shared.isSignedIn,
              !heldForWiFi
        else { return }
        let now = Date()
        heldWhenResolved.removeAll()
        var started: [String] = []
        // Transcodes go too. They were held to their own limit here, so the
        // second was started from behind when the first landed, and the
        // server was never asked for it until the app was opened — with time
        // behind granted and all (2026-12-20, `DownloadContinuation`). The
        // system runs about three streams at once by itself, which is what
        // the server's encoder is asked for at the most. (Seen on iOS 27 only.)
        // Files — songs, originals — are all handed over, not a few at a
        // time: a transfer the app starts from the background, when one of
        // them lands, sits until the app is next in front (seen on the
        // simulator too), so holding any back meant holding them until
        // the phone was unlocked. What keeps six songs from crawling along
        // together is the session's connection limit — see `session` —
        // which has the system run them a few at a time without the app.
        //
        // An "Original quality" video that the server has to rewrap goes with
        // the files, though it is a job on the server too. Held back, it would
        // be started from behind, where a stream is demoted and sits at its
        // playlist until the app is opened; handed over, the system runs a
        // few at a time by itself (three running and five more handed over,
        // 2026-12-18: never more than three on the server at once), and a
        // copied picture costs the server little.
        while started.count < Self.handOffLimit,
              let i = queue.firstIndex(where: {
                  $0.isDue(at: now) && !isRemake($0) && !isHeld($0) && !waitsForEncodeStop($0)
              }) {
            let next = queue.remove(at: i)
            start(next)
            started.append(next.itemId)
        }
        guard !started.isEmpty else { return }
        persistQueue()
        Self.log.notice("Handed \(started.count) queued download(s) to the system on the way out")
        #if canImport(UIKit)
        // An item with nothing saved about it is looked up before it can
        // start (`resolveThenStart`); a little time behind to finish that.
        // Twenty seconds is well inside what the system grants, so the
        // timer is what ends it, as in LiveActivities.
        let hold = UIApplication.shared.beginBackgroundTask(withName: "DownloadHandOff")
        Task {
            try? await Task.sleep(for: .seconds(20))
            if hold != .invalid { UIApplication.shared.endBackgroundTask(hold) }
        }
        #endif
    }

    // MARK: - Parallel downloads

    /// Follows the Parallel downloads setting, from the Downloads page or
    /// from Settings, and the switch that holds transcodes to one.
    @ObservationIgnored
    private var wasHeldForWiFi = false
    @ObservationIgnored
    private var wasWiFiOnly = false

    private func watchConcurrency() {
        wasHeldForWiFi = heldForWiFi
        wasWiFiOnly = prefs.downloadsWiFiOnly
        withObservationTracking {
            _ = prefs.downloadConcurrency
            _ = prefs.transcodeConcurrency
            _ = prefs.downloadsWiFiOnly
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Wi-Fi only turned off on cellular: as good as Wi-Fi coming
                // back, and nothing else would have started the queue again.
                if self.wasHeldForWiFi, !self.heldForWiFi { self.routeCameBack() }
                if self.heldForWiFi { self.putOffRemakes() }
                // Wi-Fi only turned on, here or on another device (the
                // setting syncs): what is running was started when cellular
                // was allowed, and still is.
                if self.prefs.downloadsWiFiOnly, !self.wasWiFiOnly { self.keepOffCellular() }
                self.applyConcurrencyLimit()
                self.pump()
                self.watchConcurrency()
            }
        }
    }

    // MARK: Wi-Fi only, for what is already running

    /// Wi-Fi only is on: every transfer that may still use cellular is
    /// stopped, keeping what it has fetched, and started again under the
    /// rule. On Wi-Fi that is at once; off it, it waits with the rest of
    /// the queue until Wi-Fi is back (`heldForWiFi`).
    ///
    /// The setting was read only as a transfer started: a file's request
    /// says whether it may use cellular, a stream runs in one of two
    /// sessions that differ in nothing else, and neither can be changed
    /// once the task exists. So turning it on did nothing for a film
    /// already coming down, nor for the rest of a season the system had
    /// been handed, which carried on over cellular for as long as they
    /// took.
    ///
    /// What the map knows of is stopped now; what the system is carrying
    /// that this run hasn't heard from yet (handed over before a relaunch)
    /// is asked after and stopped when the answer comes.
    private func keepOffCellular() {
        guard prefs.downloadsWiFiOnly else { return }
        stopIfAllowedCellular(Set(tasks.keys))
        Task {
            var found: Set<DownloadTaskKey> = []
            for (session, task) in await liveTasks() {
                let key = DownloadTaskKey(session, task)
                let isStream = task is AVAssetDownloadTask
                guard itemId(
                    forTask: key, description: task.taskDescription,
                    // Never asked of a stream: see `didCompleteWithError`.
                    url: isStream ? nil : task.originalRequest?.url?.absoluteString
                ) != nil else { continue }
                if !isStream, task.currentRequest?.allowsCellularAccess == false { wifiOnlyTasks.insert(key) }
                found.insert(key)
            }
            guard prefs.downloadsWiFiOnly else { return }
            stopIfAllowedCellular(found)
        }
    }

    /// Of these tasks, stop the ones cellular is open to, to be started
    /// again: a stream in the session that allows it, a file whose request
    /// isn't known to forbid it.
    private func stopIfAllowedCellular(_ keys: Set<DownloadTaskKey>) {
        var open: Set<String> = []
        for key in keys where key.session != Self.wifiStreamSession && !wifiOnlyTasks.contains(key) {
            if let itemId = tasks[key] { open.insert(itemId) }
        }
        for itemId in open where retryingAfterCancel[itemId] == nil && !finishing.contains(itemId) {
            guard let rec = record(for: itemId), rec.status != .complete else { continue }
            Self.log.notice("\(itemId, privacy: .public) may use cellular and Wi-Fi only is on; starting it again without")
            // Waiting for Wi-Fi, which may be a while: the server needn't
            // go on converting meanwhile. On Wi-Fi it carries straight on.
            if heldForWiFi { stopEncode(of: itemId, puttingOff: true) }
            retryingAfterCancel[itemId] = Self.wifiOnlyReason
            cancelTasks(for: itemId, keepingProgress: true)
        }
    }

    /// File transfers whose request keeps them off cellular. A stream says
    /// so by the session it is in.
    @ObservationIgnored
    private var wifiOnlyTasks: Set<DownloadTaskKey> = []

    /// What a transfer stopped for Wi-Fi only says while it waits for Wi-Fi,
    /// and how its cancel is told from a failure when it comes back round.
    private static let wifiOnlyReason = "Waiting for Wi-Fi"

    /// What a file's resume data is to its next go, once it has been made
    /// to say whether cellular is allowed.
    enum FittedResumeData: Equatable {
        /// It already says what is wanted.
        case asIs
        /// Rewritten to say it.
        case changed(Data)
        /// Not in a form this can read.
        case unreadable
    }

    /// A file's resume data with the request inside it allowed cellular, or
    /// not.
    ///
    /// Resume data is the request the transfer was made with, archived, and
    /// a task made from it runs under that request whatever the setting has
    /// become since: a film stopped for Wi-Fi only and carried on from its
    /// resume data was allowed cellular again. There is no way to say
    /// otherwise as the task is made, so the archive is opened, the two
    /// requests in it changed, and it is closed again: a keyed archive of a
    /// dictionary holding each request as a keyed archive of its own.
    /// (Carried on from, with the change, against Jellyfin on macOS 27,
    /// 2026-12-23.) Apple documents none of this, so anything unexpected is
    /// `unreadable`, and data that already says what is wanted is handed
    /// back untouched.
    nonisolated static func resumeData(_ data: Data, allowingCellular: Bool) -> FittedResumeData {
        let rootKey = "NSKeyedArchiveRootObjectKey"
        guard let outer = try? NSKeyedUnarchiver(forReadingFrom: data) else { return .unreadable }
        outer.requiresSecureCoding = false
        outer.decodingFailurePolicy = .setErrorAndReturn
        let top = outer.decodeObject(forKey: rootKey) as? NSDictionary
        outer.finishDecoding()
        guard outer.error == nil, let dict = top?.mutableCopy() as? NSMutableDictionary else { return .unreadable }
        var seen = false, changed = false
        for key in ["NSURLSessionResumeCurrentRequest", "NSURLSessionResumeOriginalRequest"] {
            guard let blob = dict[key] as? Data else { continue }
            guard let inner = try? NSKeyedUnarchiver(forReadingFrom: blob) else { return .unreadable }
            inner.decodingFailurePolicy = .setErrorAndReturn
            let decoded = inner.decodeObject(of: [NSURLRequest.self, NSMutableURLRequest.self], forKey: rootKey)
            inner.finishDecoding()
            guard inner.error == nil, let request = decoded as? NSURLRequest else { return .unreadable }
            seen = true
            guard request.allowsCellularAccess != allowingCellular else { continue }
            guard let edited = request.mutableCopy() as? NSMutableURLRequest else { return .unreadable }
            edited.allowsCellularAccess = allowingCellular
            let archiver = NSKeyedArchiver(requiringSecureCoding: true)
            archiver.encode(edited, forKey: rootKey)
            archiver.finishEncoding()
            dict[key] = archiver.encodedData
            changed = true
        }
        guard seen else { return .unreadable }
        guard changed else { return .asIs }
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.encode(dict, forKey: rootKey)
        archiver.finishEncoding()
        return .changed(archiver.encodedData)
    }

    /// Brings the running transfers down to the limit when it's lowered.
    ///
    /// The limit used to be read only when deciding whether to start the
    /// next one, so going from 4 to 1 left all four running. The extras are
    /// set aside the way a pause sets them aside — kept, to carry on from
    /// where they got to — and go back to the front of the queue. The ones
    /// furthest along keep going.
    ///
    /// Lowering the number of transcodes at a time does the same to the
    /// running transcodes over it.
    private func applyConcurrencyLimit() {
        // A share for every transfer, from the live counts: some estimated,
        // some not, and the record's own counts up to ten seconds old, the
        // ranking set aside the wrong ones — a fraction weighed against a
        // byte count.
        func done(_ itemId: String) -> Double {
            guard let found = record(for: itemId) else { return 0 }
            let rec = live(found)
            if let fraction = rec.loadedFraction { return fraction }
            guard let total = rec.progressTotal?.bytes, total > 0 else { return 0 }
            return Double(rec.receivedBytes) / Double(total)
        }
        func setAside(_ itemId: String, because why: String) {
            Self.log.notice("Setting \(itemId, privacy: .public) aside: \(why, privacy: .public)")
            stopEncode(of: itemId, puttingOff: true)
            retryingAfterCancel[itemId] = Self.yieldedReason
            cancelTasks(for: itemId, keepingProgress: true)
        }
        var running = active.filter { tasks.values.contains($0) && retryingAfterCancel[$0] == nil }
        let transcodes = running.intersection(startedAsTranscode)
        for itemId in transcodes.sorted(by: { done($0) < done($1) }).dropLast(prefs.transcodesAtOnce) {
            setAside(itemId, because: "over the number of transcodes at a time")
            running.remove(itemId)
        }
        let excess = running.count - max(1, prefs.downloadConcurrency)
        guard excess > 0 else { return }
        for itemId in running.sorted(by: { done($0) < done($1) }).prefix(excess) {
            setAside(itemId, because: "Download limit lowered")
        }
    }

    /// The app is in front again, and the limit on transcodes with it: the
    /// ones handed over that have no segment yet go back to the head of
    /// the queue. One that has is left to finish — stopped, it would
    /// cost the server another encode and the sound a join.
    func bringBackWaitingTranscodes() {
        let running = active.intersection(startedAsTranscode)
            .filter { tasks.values.contains($0) && retryingAfterCancel[$0] == nil }
            .compactMap { record(for: $0) }
            .sorted { $0.createdAt < $1.createdAt }
        // Last, the ones still being looked up: they have no transfer to
        // stop, and are put back when the answer comes (`resolveThenStart`).
        let lookedUp = resolving.intersection(startedAsTranscode).subtracting(cancelledResolves)
        let back = Self.overTheLimit(
            begun: running.filter { hasSegment($0) }.count,
            waiting: running.filter { !hasSegment($0) }.map(\.itemId) + lookedUp.sorted(),
            limit: prefs.transcodesAtOnce)
        for itemId in back {
            if lookedUp.contains(itemId) {
                heldWhenResolved.insert(itemId)
                continue
            }
            Self.log.notice("Setting \(itemId, privacy: .public) aside: not begun, and back to the transcodes at a time")
            stopEncode(of: itemId, puttingOff: true)
            retryingAfterCancel[itemId] = Self.yieldedReason
            cancelTasks(for: itemId, keepingProgress: true)
        }
    }

    /// A transcode made again for a fault (`downloadAgain`), which is only
    /// asked for once more and so should come from an encode nothing breaks
    /// into. It waits for the app to be in front rather than run behind,
    /// beside others and perhaps unpinged.
    private func isRemake(_ entry: QueuedDownload) -> Bool {
        Self.isTranscode(quality: entry.quality, type: entry.type) && record(for: entry.itemId)?.fetchedAgain == true
    }

    /// Being looked up, and to wait in the queue rather than start when the
    /// answer comes. See `bringBackWaitingTranscodes`.
    @ObservationIgnored
    private var heldWhenResolved: Set<String> = []

    /// Of the transcodes not begun, in order, those there is no room for.
    nonisolated static func overTheLimit(begun: Int, waiting: [String], limit: Int) -> [String] {
        Array(waiting.dropFirst(max(0, limit - begun)))
    }

    /// Whether the server encodes this download as it sends it: a video at
    /// one of the transcoded rungs. Original quality is the file, or at most
    /// the same streams in a new wrapper, and songs ignore the rungs.
    private static func isTranscode(quality: String, type: String?) -> Bool {
        type != "Audio" && type != "AudioBook" && !DownloadQualities.named(quality).original
    }

    /// The items that went in as transcodes when they were started. Read only
    /// against `active`, so an entry outliving its transfer means nothing.
    private var startedAsTranscode: Set<String> = []

    /// Whether `entry` must wait for a running transcode to finish.
    private func waitsForTranscode(_ entry: QueuedDownload) -> Bool {
        Self.isTranscode(quality: entry.quality, type: entry.type)
            && active.intersection(startedAsTranscode).count >= prefs.transcodesAtOnce
    }

    @discardableResult
    func clearQueue() -> Int {
        let n = queue.count
        // Entries put back after a pause, a stall or a relaunch have records
        // and partial files behind them; those go with the entry, as they do
        // from a single row (see `cancelQueued`).
        let started = queue.map(\.itemId).filter { record(for: $0).map { $0.status != .complete } ?? false }
        queue.removeAll()
        pendingItems.removeAll()
        for itemId in started where !putBackKept(itemId, forGood: true, byPerson: true) { delete(itemId) }
        // Nothing left to hold back; what is queued next starts as usual.
        isPaused = false
        persistQueue()
        persistPendingItems()
        return n
    }

    /// The person stopping a download that hasn't finished. It goes, record,
    /// partial file and all: kept as a cancelled record, it was listed
    /// nowhere, could not be retried, sat on disk at whatever size it had
    /// reached, and made Shortcuts call the item downloaded.
    func cancel(_ itemId: String) {
        if let rec = record(for: itemId) {
            if rec.status != .complete, !putBackKept(itemId, forGood: true, byPerson: true) { delete(itemId) }
            return
        }
        stopTransfers(itemId)
    }

    private func stopTransfers(_ itemId: String, keepingPackage: Bool = false) {
        stopEncode(of: itemId, puttingOff: keepingPackage)
        removeFromQueue(itemId)
        // Abandoned, the package it was writing goes as its transfer ends.
        if !keepingPackage { abandonedTasks.formUnion(tasks.filter { $0.value == itemId }.keys) }
        systemInterruptions[itemId] = nil
        cancelTasks(for: itemId, keepingProgress: false)
        if resolving.contains(itemId) { cancelledResolves.insert(itemId) }
        active.remove(itemId)
        forgetProgressThrottle(itemId)
        retryingAfterCancel[itemId] = nil
        if var rec = record(for: itemId), rec.status == .downloading || rec.status == .queued {
            rec.status = .canceled
            save(rec)
        }
        pump()
    }

    // MARK: Telling the server to stop converting

    /// Tell the server to stop converting for a stream download that is
    /// stopping here: cancelled, deleted, paused, set aside to wait for a
    /// slot, put off, or stopped because its account is leaving.
    ///
    /// Nothing did. `JellyfinClient.stopTranscode` was there and the manager
    /// never called it, so a film cancelled a minute in went on being
    /// converted until the server's own time-out for an encode nobody pings,
    /// and a season cancelled together was a server at full load for nothing.
    ///
    /// Only this download's own: the play session its address carries, which
    /// the player never shares (it is given its own by the server). A record
    /// from before downloads carried one has none, and nothing is sent: with
    /// no session the server stops every encode the device has.
    ///
    /// Not for a stop the app makes only to start again at once on the same
    /// session (a stall, a reconnect): the stop could arrive after the new
    /// request and take the encode it had just started. For the stops above
    /// that can be followed quickly by a start, a pause lifted straight
    /// away, the start waits for the stop to have gone (`waitsForEncodeStop`).
    ///
    /// `ended` when the transfer has already stopped and the record no
    /// longer says it is arriving.
    ///
    /// `puttingOff` for a stop that only sets the download aside. A copy
    /// being made again is then left converting: it gives way to the copy
    /// it replaces and carries on under the same session as soon as it
    /// may, and would wait on the stop and be put off again for not
    /// starting. Unasked, the server stops it itself.
    private func stopEncode(of itemId: String, ended: Bool = false, puttingOff: Bool = false) {
        guard let rec = record(for: itemId), rec.transport == .hls, !(puttingOff && rec.keptPath != nil),
              ended || rec.status == .downloading || tasks.values.contains(itemId),
              belongsToCurrentAccount(rec), let url = URL(string: rec.sourceURL),
              JellyfinClient.shared.isSessionOrigin(url),
              let playSession = JellyfinClient.playSessionId(of: rec.sourceURL), !playSession.isEmpty,
              !encodeStops.contains(playSession),
              let sent = JellyfinClient.shared.stopDownloadTranscode(playSessionId: playSession)
        else { return }
        encodeStops.insert(playSession)
        Self.log.notice("\(itemId, privacy: .public): telling the server to stop converting")
        Task {
            await sent.value
            self.encodeStops.remove(playSession)
            self.pump()
        }
    }

    /// Play sessions the server is being told to stop converting for.
    @ObservationIgnored
    private var encodeStops: Set<String> = []

    /// Whether `entry` would carry on under a play session whose stop is
    /// still on its way to the server. It waits the moment that takes.
    private func waitsForEncodeStop(_ entry: QueuedDownload) -> Bool {
        guard !encodeStops.isEmpty, let rec = record(for: entry.itemId),
              let playSession = JellyfinClient.playSessionId(of: rec.sourceURL) else { return false }
        return encodeStops.contains(playSession)
    }

    /// Stop whatever the sessions are doing for one item.
    ///
    /// `keepingProgress` is the difference between a cancel someone asked for
    /// and one the app is doing so it can try again: the second kind asks the
    /// file session for resume data, and keeps the map entry so the completion
    /// that follows can still be matched to its item.
    private func cancelTasks(for itemId: String, keepingProgress: Bool) {
        let keys = Set(tasks.filter { $0.value == itemId }.keys)
        guard !keys.isEmpty else { return }
        if !keepingProgress {
            for key in keys { tasks[key] = nil }
            retiredTasks.formUnion(keys)
        }
        Task {
            // Matched on session and number together — see `DownloadTaskKey`.
            // A stream download keeps its package on cancel regardless; the
            // next attempt resumes from it.
            for (session, task) in await everyTask() where keys.contains(DownloadTaskKey(session, task)) {
                if keepingProgress, let download = task as? URLSessionDownloadTask {
                    if let data = await download.cancelByProducingResumeData() {
                        Self.keepResumeData(data, for: itemId)
                    }
                } else {
                    task.cancel()
                }
            }
        }
    }

    func delete(_ itemId: String) {
        // Read before cancelling: cancelling rewrites the record, and the path
        // of a downloaded stream is the only way back to bytes that live
        // outside this item's own folder.
        closePlayback(of: itemId)
        let existing = record(for: itemId)
        let streamPaths = Set([existing?.hlsPath, existing?.partialPath, existing?.keptPath, existing?.remadePath].compactMap { $0 })
        if let existing { keepOwedProgress(of: existing) }
        emptyResumes[itemId] = nil
        stopTransfers(itemId)
        for path in streamPaths {
            // And what was read of its joins, kept in Caches by its name.
            StreamSeams.forget(package: Self.hlsURL(forRelativePath: path))
            Self.discard(Self.hlsURL(forRelativePath: path))
        }
        // On the queue meta.json is written on, and waited for: a write still
        // queued (cancelling the transfer just saved the record) otherwise
        // lands while the folder is being removed and leaves it behind, with
        // meta.json in it, to come back as a download at the next launch.
        let folder = Self.folder(for: itemId)
        Self.metaWriter.sync { Self.discard(folder) }
        DownloadArtwork.forget(itemId: itemId)
        DownloadSidecars.forget(itemId)
        records.removeAll { $0.itemId == itemId }
        recordsRevision &+= 1
        videoRevision &+= 1
        rebuildRecordIndex()
        liveProgress[itemId] = nil
    }

    /// A download about to be deleted is the one playing: its playback ends
    /// first, properly. It used to be left on a file that was gone: the
    /// picture froze or an error card came up with nothing to try again
    /// from, where it had got to was lost with the record, and a sitting the
    /// server had heard start was never said to have stopped.
    ///
    /// The film or episode is stopped: where it got to goes on the record
    /// now, so that `keepOwedProgress` carries it to the server when the
    /// record is gone, and the sitting's own stopped report is sent with it.
    /// A song or a book carries on from the server where there is one (the
    /// music player's own answer to a copy it can't open), and moves on to
    /// the next track where there isn't.
    private func closePlayback(of itemId: String) {
        let player = PlayerModel.shared
        if player.isActive, player.isLocal, player.localRecordId == itemId {
            let position = player.position
            noteProgress(itemId: itemId, positionSeconds: position)
            let session = player.localSession
            player.localSession = nil
            let last = record(for: itemId)
            Self.log.notice("\(itemId, privacy: .public): deleted while playing; stopped at \(position, format: .fixed(precision: 1))")
            player.stop(reason: "download deleted")
            // A sitting the server heard start is closed by its own stopped
            // report, which says where it got to: nothing is left owing
            // unless that report fails (`OfflineProgress.end(_:deleted:)`).
            if let session, session.started, let last, !JellyfinClient.shared.isOffline {
                if !last.played, !last.unplayedPending { markSynced(itemId) }
                Task { await OfflineProgress.end(session, deleted: last) }
            }
        }
        MusicPlayer.shared.downloadWillBeDeleted(itemId)
    }

    /// Delete a set of downloads — a season, a series, everything. Returns how
    /// many were actually there to delete, which is what the confirmation says.
    @discardableResult
    func delete(_ itemIds: [String]) -> Int {
        var deleted = 0
        for id in itemIds where record(for: id) != nil {
            delete(id)
            deleted += 1
        }
        return deleted
    }

    /// Everything: the files, the failures, and anything still waiting its turn.
    @discardableResult
    func deleteEverything() -> Int {
        clearQueue()
        // And what is being looked up with no record yet: out of the queue,
        // so the clearing above passed it over, and not a record, so the
        // deleting below would. Left, it started a moment after everything
        // had been deleted, or, with the account gone meanwhile, was put
        // back in the queue to wait for it (`resolveThenStart`).
        for itemId in resolving.subtracting(cancelledResolves) where record(for: itemId) == nil {
            stopTransfers(itemId)
        }
        return delete(records.map(\.itemId))
    }

    /// Every download of one series, for the Downloads view's grouping and for
    /// shuffle.
    func episodes(ofSeries seriesId: String?, seriesName: String?) -> [DownloadRecord] {
        records.filter { rec in
            guard rec.status == .complete, rec.isEpisode else { return false }
            if let seriesId, let recId = rec.seriesId { return recId == seriesId }
            return rec.series != nil && rec.series == seriesName
        }.sorted {
            // The order the Downloads page shows them in, specials and
            // seasonless episodes last. With `season ?? 0` they came first,
            // so autoplay went from the last special back to S1E1.
            (DownloadGroups.seasonSortKey($0.season), $0.episode ?? 0)
                < (DownloadGroups.seasonSortKey($1.season), $1.episode ?? 0)
        }
    }

    // MARK: - The pump

    private func pump() {
        defer { armRetryWake() }
        // Download URLs are built against the live session; offline they would
        // all error out one after another and drain the queue.
        guard !JellyfinClient.shared.isOffline, JellyfinClient.shared.isSignedIn, !isPaused, !isEndingSession
        else { return }
        // Wi-Fi only, on cellular: nothing starts until Wi-Fi is back (see
        // `pathChanged`). Started anyway, a file download resumed from
        // resume data carried on over cellular — the request archived in it
        // still allowed it — and a stream sat taking up a slot.
        guard !heldForWiFi else { return }
        // Nothing counted as running without a transfer behind it: a slot
        // held by a phantom is a slot the queue never gets.
        reapGhosts()
        let now = Date()
        // The first entry that is *due*, not the first entry: a retry waiting
        // out its delay at the front of the queue must not hold up everything
        // behind it, and must not be started early either. Another account's
        // entry is passed over too: it waits for its account (`isHeld`).
        // A transcode over the number allowed at a time is passed over in
        // the same way, so a song or an original behind it still starts.
        while active.count < max(1, prefs.downloadConcurrency),
              let i = queue.firstIndex(where: {
                  $0.isDue(at: now) && !waitsForTranscode($0) && !isHeld($0) && !waitsForEncodeStop($0)
              }) {
            let next = queue.remove(at: i)
            persistQueue()
            start(next)
        }
        // Room left over, and a download that was to be made again when
        // there was some.
        if !wantingRoom.isEmpty {
            wantingRoom = wantingRoom.filter { record(for: $0).map { $0.status == .complete && $0.fault != nil } ?? false }
            if wantingRoom.contains(where: { id in record(for: id).map { hasRoomNow(for: $0, reaping: false) } ?? false }) {
                wantingRoom = []
                DownloadRepair.sweep()
            }
        }
    }

    /// Count this item as running, if it isn't already. Put in the set again
    /// for every progress report, twice a second, it told everything that
    /// reads the set, and an open Download menu was built again each time.
    private func claimSlot(_ itemId: String) {
        if !active.contains(itemId) { active.insert(itemId) }
    }

    /// Whether an item counted as running has a transfer behind it: a task
    /// in one of the sessions, or a lookup of the item in flight.
    private func hasTransfer(_ itemId: String) -> Bool {
        resolving.contains(itemId) || tasks.values.contains(itemId)
    }

    /// Items in `active` with nothing running for them, put back where they
    /// belong.
    ///
    /// `active` is memory, kept beside the sessions' tasks, and the two
    /// have drifted: a task adopted a second time after its completion had
    /// already been handled, a slot claimed for an item whose transfer was
    /// never made. A phantom there is worse than a lost download: it holds a
    /// slot against the Parallel downloads limit for as long as the process
    /// lives, so with the limit at one — the default — the whole queue sits
    /// behind it, and Pause and Resume, which act on tasks, change nothing.
    /// Reading the two against each other costs nothing, so it is done every
    /// time the pump runs and every time the stall sweep does.
    private func reapGhosts() {
        let ghosts = active.filter { !hasTransfer($0) }
        guard !ghosts.isEmpty else { return }
        for itemId in ghosts {
            Self.log.error("\(itemId, privacy: .public) was counted as running with no transfer behind it")
            active.remove(itemId)
            retryingAfterCancel[itemId] = nil
            forgetProgressThrottle(itemId)
        }
        for itemId in ghosts { requeueIfLost(itemId) }
    }

    /// An item the records say is waiting or arriving that nothing is
    /// doing anything about: not in the queue, not running, not being
    /// settled. Put back in the queue to be picked up, as a relaunch does.
    private func requeueIfLost(_ itemId: String) {
        guard let rec = record(for: itemId), rec.status == .downloading || rec.status == .queued,
              !isQueuedOrRunning(itemId), !finishing.contains(itemId)
        else { return }
        scheduleAutomaticRetry(itemId, reason: Self.interruptedReason, countsAsAttempt: false)
    }

    /// What a transfer the app lost track of says when it is put back: the
    /// process ended under it, or its slot was found held by nothing.
    private static let interruptedReason = "Interrupted — picking it back up"

    private func start(_ entry: QueuedDownload) {
        // Whoever it is started for is who it belongs to from here: the
        // lookup below can outlast the account (`resolveThenStart`).
        var entry = entry
        if entry.ownerUserId == nil {
            entry.ownerUserId = owner(of: entry) ?? JellyfinClient.shared.session?.userId
        }
        // A stale entry: the item is already running (adopted from the
        // system after a relaunch the saved queue didn't keep up with) or has
        // already landed. Started anyway, it ran as two transfers, the second
        // throwing away the package the first was writing — or it fetched a
        // finished download all over again.
        if record(for: entry.itemId)?.status == .complete {
            Self.log.notice("Skipping a stale queue entry for \(entry.itemId, privacy: .public)")
            pendingItems[entry.itemId] = nil
            return
        }
        if active.contains(entry.itemId) {
            if hasTransfer(entry.itemId) {
                Self.log.notice("Skipping a stale queue entry for \(entry.itemId, privacy: .public)")
                pendingItems[entry.itemId] = nil
                return
            }
            // Counted as running with nothing running. Dropped here, the
            // entry was gone from the queue for good and the record stayed
            // "queued" — shown nowhere, and started by nothing.
            Self.log.error("\(entry.itemId, privacy: .public) was counted as running with no transfer; starting it")
            active.remove(entry.itemId)
            retryingAfterCancel[entry.itemId] = nil
        }
        active.insert(entry.itemId)
        if Self.isTranscode(quality: entry.quality, type: entry.type) {
            startedAsTranscode.insert(entry.itemId)
        } else {
            startedAsTranscode.remove(entry.itemId)
        }
        forgetProgressThrottle(entry.itemId)
        // The clock the stall sweep measures against starts here, so a transfer
        // that never produces a single byte is caught too.
        activityAt[entry.itemId] = Date()

        let quality = DownloadQualities.named(entry.quality)

        var record: DownloadRecord
        var url: URL

        if entry.isRetry, let existing = self.record(for: entry.itemId), existing.askAfresh != true,
           let u = URL(string: existing.sourceURL),
           JellyfinClient.shared.isSessionOrigin(u), belongsToCurrentAccount(existing) {
            // A replay rebuilds nothing: the stored request is the only thing
            // that still knows the original URL and quality.
            //
            // Only against the server it was made for. A failed or cancelled
            // record outlives a sign-out, and replayed after signing in
            // somewhere else its URL would take the new server's token back to
            // the old one. Such a record falls through instead, and is rebuilt
            // from the item as this server knows it — or fails, if it doesn't.
            //
            // And only for the account it was made for. The address was the
            // server's answer to that account, and the package or resume
            // data beside it asks with that account's token; another
            // account's go is built afresh from what the server tells *it*.
            //
            // And not an address the server has refused or that has used up
            // its goes (`askAfresh`): that one is asked about again too.
            record = existing
            url = u
        } else if let item = pendingItems[entry.itemId],
                  let built = JellyfinClient.shared.downloadURL(item: item, quality: quality, asStream: entry.asStream ?? false) {
            // A fresh start over an old failure: whatever the old one had
            // fetched into a package is not being resumed, so it goes now
            // rather than sitting on disk with nothing pointing at it.
            let stale = self.record(for: entry.itemId)
            if let stale, stale.status != .complete {
                discardPartialPackage(stale.itemId)
                _ = Self.takeResumeData(for: stale.itemId)
            }
            // What the download will actually be, which is the original file
            // whenever the encode that was asked for would have come out larger
            // (see `JellyfinClient.effectiveQuality`). Resolved again here, not
            // just inside the URL builder, because the label goes on the record
            // and from there onto the screen: a row reading "1080p · 9 Mbps"
            // over a file that is the untouched original is a lie the retry
            // path would then replay.
            let quality = JellyfinClient.effectiveQuality(item: item, quality: quality)
            url = built.url
            record = DownloadRecord(
                itemId: item.Id,
                title: Self.displayTitle(item),
                name: item.title,
                type: item.kind,
                runTimeTicks: item.RunTimeTicks ?? 0,
                quality: quality.label,
                fileName: built.fileName,
                transport: built.transport,
                sourceURL: built.url.absoluteString,
                estimatedBytes: JellyfinClient.estimateDownloadSize(item: item, quality: quality),
                // Seed watch state from the server so an already-watched episode
                // shows its tick and resume point immediately.
                positionTicks: item.userData.positionTicks,
                played: item.userData.played
            )
            // The name, the album, the artwork addresses — everything the
            // server may later say differently. In one place so the refresh
            // that keeps them current (`adopt`) writes exactly what a fresh
            // download would.
            record.describe(item)
            record.ownerUserId = JellyfinClient.shared.session?.userId
            // The name it was chosen by, kept though the server may have
            // only that one version left.
            let version = DownloadVersions.noted(item)
            record.mediaSourceId = version.id
            record.version = version.name ?? entry.version
            // Built afresh while being made again — the stored request was
            // for another server's session — the copy it replaces is still
            // this record's: dropped here, it stayed on the device with
            // nothing pointing at it, and a failure had nothing to go back to.
            if let stale, stale.status != .complete, stale.keptPath != nil {
                record.keptPath = stale.keptPath
                record.keptBytes = stale.keptBytes
                record.fetchedAgain = stale.fetchedAgain
                record.remadeFor = stale.remadeFor
                record.remakeTries = stale.remakeTries
                record.remadeFraction = stale.remadeFraction
                record.remakeRounds = stale.remakeRounds
            }
            // Downloaded again: what an earlier copy still owed the server is
            // older than anything this one will say, and sent after it, it won.
            let me = record.ownerUserId
            owedProgress.removeAll { $0.itemId == item.Id && ($0.ownerUserId == nil || $0.ownerUserId == me) }
        } else {
            // Nothing to build a URL from. The slot stays claimed while the
            // item is fetched back, because releasing it here sends the pump
            // straight round the loop to discard the next entry, and the next,
            // until the queue is empty — which is what a relaunch used to do to
            // a season that was still waiting.
            //
            // Marked as being looked up here and now, not inside the task:
            // between this return and the task's first line the item was in
            // `active` with nothing to show for it, which is what a phantom
            // looks like — see `reapGhosts`.
            resolving.insert(entry.itemId)
            Task { await self.resolveThenStart(entry) }
            return
        }

        record.status = .downloading
        record.errorMessage = nil
        save(record)
        // Keep a copy of the artwork while there is still a server to ask. See
        // `DownloadArtwork`.
        let artworkRecord = record
        Task.detached(priority: .utility) { await DownloadArtwork.cache(artworkRecord) }
        pendingItems[entry.itemId] = nil
        persistPendingItems()

        if record.transport == .hls {
            startStream(record, url: url, resuming: entry.isRetry)
            return
        }

        // A replay picks up from where the last attempt stopped, if it left
        // anything behind to pick up from: the resume data URLSession hands
        // over when a transfer fails or is cancelled for it. Without this a
        // dropped connection at 90% meant fetching the 90% again.
        let task: URLSessionDownloadTask
        let wifiOnly = prefs.downloadsWiFiOnly
        var resumeData = entry.isRetry ? Self.takeResumeData(for: entry.itemId) : nil
        // The request archived in resume data is the one the next task runs
        // under, cellular allowed or not as it was when the transfer began:
        // made to say what the setting says now. Where it can't be, and
        // Wi-Fi only is on, the file starts over rather than carry on over
        // cellular.
        if let kept = resumeData {
            switch Self.resumeData(kept, allowingCellular: !wifiOnly) {
            case .asIs: break
            case .changed(let fitted): resumeData = fitted
            case .unreadable:
                if wifiOnly {
                    Self.log.notice("\(entry.itemId, privacy: .public): resume data can't be kept off cellular; starting the file over")
                    resumeData = nil
                }
            }
        }
        if let resumeData {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            var request = URLRequest(url: url)
            for (k, v) in JellyfinClient.shared.authHeaders(for: url) { request.setValue(v, forHTTPHeaderField: k) }
            request.allowsCellularAccess = !wifiOnly
            task = session.downloadTask(with: request)
        }
        // On the task as well as in the map. The map is memory, and memory does
        // not survive the app being terminated while the system carries on with
        // the transfer — which is the ordinary way a large download finishes.
        // What the task carries comes back with it.
        register(task, in: session, for: entry.itemId)
        if wifiOnly { wifiOnlyTasks.insert(DownloadTaskKey(session, task)) }
        task.resume()
    }

    /// Hand a stream download to AVFoundation.
    ///
    /// The token goes on the URL as `api_key`, because it is the only
    /// credential AVFoundation carries onto the segment requests; it is added
    /// here and never written to meta.json.
    ///
    /// A replay is handed the partly downloaded package rather than the URL.
    /// AVFoundation keeps what it has fetched of a stream in that package, and
    /// an asset made from the package's own location resumes the transfer:
    /// only the segments still missing are asked for, in order, and the
    /// server — which encodes on demand — picks the encode up at the first of
    /// them. Before this a retry started over from the first segment, and the
    /// package the failed attempt had filled was left on disk with nothing
    /// pointing at it.
    private func startStream(_ record: DownloadRecord, url: URL, resuming: Bool) {
        let asset: AVURLAsset
        // A new attempt measures its own package; the last one's figure
        // would otherwise stand until the first walk of the new one.
        measuredStreamBytes[record.itemId] = nil
        projectionFraction[record.itemId] = nil
        streamHeardAt[record.itemId] = (Date(), nil)
        if resuming, let partial = Self.partialPackage(of: record) {
            asset = AVURLAsset(url: partial)
            // The task about to start counts only what *it* pulls, from zero,
            // while the fraction it reports covers the whole package — so a
            // resume that picked up at 60% used to show the bar there and the
            // bytes starting again from nothing. What the earlier attempts
            // fetched is carried forward under the new count. See
            // `noteStreamProgress`.
            streamByteBase[record.itemId] = record.receivedBytes
            pickedUpAt[record.itemId] = (record.loadedFraction ?? 0, record.receivedBytes)
            Self.log.notice("Resuming stream \(record.itemId, privacy: .public) from its package")
        } else {
            streamByteBase[record.itemId] = nil
            pickedUpAt[record.itemId] = nil
            // Starting over: a package an earlier attempt was writing is not
            // this one's, and neither is the size projected from it.
            if record.partialPath != nil || record.projectedBytes != nil {
                var fresh = record
                if let old = fresh.partialPath, old != fresh.hlsPath {
                    Self.discard(Self.hlsURL(forRelativePath: old))
                }
                fresh.partialPath = nil
                fresh.projectedBytes = nil
                save(fresh)
            }
            // Records saved before downloads carried a session of their own
            // get one here; see `JellyfinClient.withPlaySession`.
            asset = AVURLAsset(url: JellyfinClient.shared.authorized(JellyfinClient.withPlaySession(url)))
        }
        let configuration = AVAssetDownloadConfiguration(asset: asset, title: record.title)
        let session = prefs.downloadsWiFiOnly ? wifiAssetSession : assetSession
        let task = session.makeAssetDownloadTask(downloadConfiguration: configuration)
        register(task, in: session, for: record.itemId)
        if resuming, Self.partialPackage(of: record) != nil { resumedHere.insert(DownloadTaskKey(session, task)) }
        task.resume()
    }

    /// Stream tasks this process started on a package an earlier attempt
    /// left — the only ones whose "fetched nothing" says anything about the
    /// package. See `didCompleteWithError`.
    @ObservationIgnored
    private var resumedHere: Set<DownloadTaskKey> = []

    /// Where a stream download's package is, if there is one on disk to
    /// resume from.
    private static func partialPackage(of record: DownloadRecord) -> URL? {
        // `hlsPath` when an attempt ended and said where; `partialPath` when
        // the app was gone before it could — a force-quit mid-transfer.
        for path in [record.hlsPath, record.partialPath].compactMap({ $0 }) {
            let url = hlsURL(forRelativePath: path)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// Throw away what a stream download had fetched so far, so the next
    /// attempt starts clean. For a package the server will no longer honour —
    /// a token that has changed, a transcode it has forgotten — resuming would
    /// fail the same way every time.
    private func discardPartialPackage(_ itemId: String) {
        guard var rec = record(for: itemId), rec.hlsPath != nil || rec.partialPath != nil else { return }
        for path in Set([rec.hlsPath, rec.partialPath].compactMap({ $0 })) {
            Self.discard(Self.hlsURL(forRelativePath: path))
        }
        rec.hlsPath = nil
        rec.partialPath = nil
        rec.loadedFraction = nil
        rec.projectedBytes = nil
        rec.receivedBytes = 0
        measuredStreamBytes[itemId] = nil
        save(rec)
    }

    /// Make a stream's next go what cancelling it and queueing it again does:
    /// no package to resume, and a play session of its own. The session is
    /// on the stored URL, so without a new one every retry asked the server
    /// for the same encode the last one had given up on.
    private func startOverClean(_ itemId: String) {
        emptyResumes[itemId] = nil
        // The session being left: nothing will ask it for anything again.
        stopEncode(of: itemId, ended: true)
        discardPartialPackage(itemId)
        guard var rec = record(for: itemId), let url = URL(string: rec.sourceURL) else { return }
        rec.sourceURL = JellyfinClient.withNewPlaySession(url).absoluteString
        save(rec)
        Self.log.notice("\(itemId, privacy: .public) starts over clean on a new play session")
    }

    // The resume data of a file download that stopped, kept beside the
    // download's metadata until a replay picks it up.

    nonisolated private static func resumeDataFile(for itemId: String) -> URL {
        folderPath(for: itemId).appendingPathComponent("resume.data")
    }

    /// Resume data has the original request archived inside it, Authorization
    /// header and all, so it is the one file here holding a credential: kept
    /// out of backups, and unreadable until the device has been unlocked once
    /// (not stricter — a transfer fails and is retried with the screen locked).
    nonisolated private static func keepResumeData(_ data: Data, for itemId: String) {
        var file = resumeDataFile(for: itemId)
        #if os(macOS)
        let options: Data.WritingOptions = .atomic
        #else
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #endif
        guard (try? data.write(to: file, options: options)) != nil else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    private static func takeResumeData(for itemId: String) -> Data? {
        let file = resumeDataFile(for: itemId)
        defer { try? FileManager.default.removeItem(at: file) }
        return try? Data(contentsOf: file)
    }

    /// A stream download that AVFoundation says is finished. Its bytes are a
    /// bundle of segments rather than one file, so what goes on the record is
    /// where it landed and how much room it takes.
    private func finishStream(_ itemId: String) async {
        guard var rec = record(for: itemId) else { return }
        guard let path = rec.hlsPath else {
            rec.status = .error
            rec.errorMessage = "The download finished with nowhere to put it"
            save(rec)
            return
        }
        let url = Self.hlsURL(forRelativePath: path)
        guard await Self.isPlayable(url, strict: false) else {
            Self.discard(url)
            guard var broken = record(for: itemId) else { return }
            broken.hlsPath = nil
            broken.loadedFraction = nil
            broken.receivedBytes = 0
            broken.verifyFailures += 1
            broken.status = .error
            save(broken)
            Self.log.error("\(itemId, privacy: .public) finished as a package that won't open (\(broken.verifyFailures))")
            // Once is worth a clean start, the way a file that won't open
            // gets one in `verifyAndComplete`. A package is most often left
            // like this by a transfer that was interrupted and carried on —
            // its segments from an encode the server stopped, and the rest
            // from the one it started in its place — and a copy made in one
            // go doesn't have that seam.
            if broken.verifyFailures <= 1 {
                requeue(itemId, byPerson: false)
                if var queued = record(for: itemId) {
                    queued.errorMessage = "The first copy wouldn't open"
                    save(queued)
                }
            } else {
                broken.errorMessage = "The download finished but wouldn't open, twice"
                save(broken)
            }
            return
        }
        var excluded = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)

        // A feature-length stream is thousands of segment files, each asked
        // for its size: seconds of work, and it used to be the main thread's,
        // at exactly the moment the row flips to finished.
        let size = await Task.detached(priority: .utility) { Self.sizeOnDisk(of: url) }.value
        // Read again: the checks above suspended, and the record may have been
        // deleted or changed in the meantime.
        guard var current = record(for: itemId), current.hlsPath == path else { return }
        // A copy made to replace another has more to answer than one with
        // nothing before it. "It opens" is asked of a folder with something
        // in it, and the copy it replaces opened too: that one is only
        // thrown away for a copy read through and found no worse.
        if let kept = current.keptPath, kept != path {
            let old = Self.hlsURL(forRelativePath: kept), wontOpen = current.remadeFor == DownloadRepair.wontOpen
            let verdict = await Task.detached(priority: .utility) {
                StreamSeams.verdict(onNewCopy: url, replacing: old, whichWontOpen: wontOpen)
            }.value
            guard let again = record(for: itemId), again.hlsPath == path else { return }
            current = again
            if let worse = verdict {
                Self.log.error("\(itemId, privacy: .public): the new copy is not taken — \(worse, privacy: .public); the one there was is kept")
                Self.discard(url)
                current.hlsPath = nil
                current.loadedFraction = nil
                current.receivedBytes = 0
                current.status = .error
                current.errorMessage = "The new copy was no better"
                // Failed with the older copy still here: put back, with its
                // fault, a turn from now (`save`).
                save(current)
                return
            }
        }
        rec = current
        if let partial = rec.partialPath, partial != path {
            Self.discard(Self.hlsURL(forRelativePath: partial))
        }
        // The new copy is in: the one it replaces goes.
        if let kept = rec.keptPath, kept != path {
            StreamSeams.forget(package: Self.hlsURL(forRelativePath: kept))
            Self.discard(Self.hlsURL(forRelativePath: kept))
        }
        rec.keptPath = nil
        rec.keptBytes = nil
        rec.remadeFor = nil
        rec.remakeTries = nil
        rec.remadeFraction = nil
        rec.remakeRounds = nil
        rec.partialPath = nil
        rec.projectedBytes = nil
        measuredStreamBytes[itemId] = nil
        rec.receivedBytes = size
        rec.totalBytes = size
        rec.loadedFraction = 1
        rec.status = .complete
        rec.errorMessage = nil
        rec.verifyFailures = 0
        save(rec)
        Self.keepFromPurge(url)
        // The subtitles, markers and description are fetched by `settle`
        // once this returns: after the transfer rather than beside it, so the
        // subtitle requests don't compete with the encode, and inside the
        // time the finish holds. See `DownloadSidecars`.
        // Whatever the server cut short on the way down is fetched again
        // now, while it is certainly in reach — in sight, under Downloading,
        // as the last step of the download. See `DownloadRepair`.
        setFinishing(.checking, for: itemId)
        Task { await DownloadRepair.mend(itemId, shown: true) }
    }

    /// Marks a downloaded stream as one to keep. AVFoundation's packages sit
    /// where the system may delete them when storage runs low, the ones left
    /// at default priority first; nothing here asked otherwise, so a season
    /// downloaded for a flight could be gone by the time it was wanted, found
    /// missing only when tapped. Files downloaded whole live in the app's own
    /// folder and are not at risk.
    nonisolated static func keepFromPurge(_ url: URL) {
        #if os(iOS)
        // The storage manager raises an exception, not an error, for a
        // package that is not there.
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let policy = AVMutableAssetDownloadStorageManagementPolicy()
        policy.priority = .important
        policy.expirationDate = .distantFuture
        AVAssetDownloadStorageManager.shared().setStorageManagementPolicy(policy, for: url)
        #endif
    }

    /// What a downloaded stream actually occupies — it is a directory of
    /// segments, so the answer has to be walked for.
    private nonisolated static func sizeOnDisk(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walk {
            let values = try? file.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return total
    }

    /// Ask the server to describe an item we no longer hold, then start it. A
    /// download that can't be described is left as a failure with a Retry on it
    /// rather than vanishing.
    private func resolveThenStart(_ entry: QueuedDownload) async {
        // `resolving` was marked by `start`, before this task was even
        // scheduled, so the slot it holds is accounted for from the first
        // instant — see `reapGhosts`.
        var item: BaseItem?
        var failure: (any Error)?
        do {
            item = try await JellyfinClient.shared.item(entry.itemId)
        } catch {
            failure = error
        }
        resolving.remove(entry.itemId)
        let held = heldWhenResolved.remove(entry.itemId) != nil
        guard cancelledResolves.remove(entry.itemId) == nil else {
            // Called off while its metadata was in flight — see
            // `cancelledResolves`. Neither started nor written off as failed.
            active.remove(entry.itemId)
            return
        }
        // The account it was being looked up for has gone meanwhile — signed
        // out, or switched for another. It goes back where it was to wait
        // for that account, and the answer, which may be the next account's
        // view of the item, is not kept.
        if isHeld(entry) {
            active.remove(entry.itemId)
            if !queue.contains(where: { $0.itemId == entry.itemId }) {
                queue.insert(entry, at: record(for: entry.itemId).map { requeueIndex(for: $0) } ?? 0)
                persistQueue()
            }
            pump()
            return
        }
        // The version it was asked for in, or that an earlier go was of. One
        // the server no longer has is said, not swapped for another.
        let noted = record(for: entry.itemId)
        let wanted = entry.mediaSourceId == nil
            ? (id: noted?.mediaSourceId, name: noted?.version) : (id: entry.mediaSourceId, name: entry.version)
        let found = item
        item = found?.withVersion(id: wanted.id, name: wanted.name)
        let versionGone = found != nil && item == nil
        if let item {
            pendingItems[entry.itemId] = Self.trimmed(item)
            persistPendingItems()
            active.remove(entry.itemId)
            // Paused while it was being looked up. A pause only stops what
            // has a task, and this had none yet, so it started under a page
            // that said "Paused". It waits at the head of the queue instead.
            if isPaused {
                queue.insert(entry, at: 0)
                persistQueue()
                return
            }
            // Handed over on the way out and still being looked up when the
            // app came back: there may be no room for it now.
            if held, waitsForTranscode(entry) {
                queue.insert(entry, at: record(for: entry.itemId).map { requeueIndex(for: $0) } ?? 0)
                persistQueue()
                pump()
                return
            }
            start(entry)
            return
        }
        active.remove(entry.itemId)
        var rec = record(for: entry.itemId) ?? DownloadRecord(
            itemId: entry.itemId,
            title: entry.title,
            name: entry.title,
            type: entry.type,
            series: entry.series,
            season: entry.season,
            episode: entry.episode,
            quality: entry.quality,
            ownerUserId: entry.ownerUserId,
            mediaSourceId: entry.mediaSourceId,
            version: entry.version
        )
        // The server wasn't reached, or isn't well: not an answer about the
        // item. Asked again by itself, with the waits a transfer that lost
        // its connection gets, and after the server is next heard from.
        // Every such moment used to end here as a failure with a Retry on
        // it, one for each episode of a season being looked up at the time.
        if !versionGone, let again = Self.lookupRetry(after: failure) {
            if record(for: entry.itemId) == nil {
                rec.status = .queued
                save(rec)
            }
            // Not counted against it once the server is known to be away:
            // nothing more is asked until it answers (`pump`), and then
            // everything waiting goes (`connectivityChanged`).
            scheduleAutomaticRetry(
                entry.itemId, reason: again.reason,
                countsAsAttempt: again.counts && !JellyfinClient.shared.isOffline, carrying: entry
            )
            return
        }
        // The copy it was to replace is still of that version, and stays.
        if versionGone, putBackKept(entry.itemId, forGood: true) {
            pump()
            return
        }
        rec.status = .error
        rec.errorMessage = versionGone
            ? DownloadVersions.gone(wanted.name ?? "chosen") : "Couldn't ask the server about this item"
        rec.mediaSourceId = wanted.id
        rec.version = wanted.name
        rec.askAfresh = true
        save(rec)
        pump()
    }

    /// Whether a lookup that failed is worth asking again without anyone
    /// pressing anything, and in what words: the server not reached, a
    /// time-out, a server that is up and unwell. Nil for its real answer,
    /// "no" (the item is gone, or isn't this account's to see), and for an
    /// answer that can't be read, which are failures to show.
    static func lookupRetry(after error: (any Error)?) -> (reason: String, counts: Bool)? {
        switch error {
        case is CancellationError:
            // The connections were reset under it: nothing about the server.
            return (interruptedReason, false)
        case let api as APIError:
            switch api {
            case .offline:
                return ("Couldn\u{2019}t reach the server", true)
            case .server(let status, _) where status >= 500 || status == 408 || status == 429:
                return ("Server answered \(status)", true)
            case .notConfigured, .auth:
                // Signed out under it. It waits for its account, as
                // `resolveThenStart` leaves it to (`isHeld`).
                return (interruptedReason, false)
            default:
                return nil
            }
        case let url as URLError where url.code != .cancelled:
            return ("Couldn\u{2019}t reach the server", true)
        default:
            return nil
        }
    }

    /// Which download a delegate callback belongs to.
    ///
    /// The in-memory map is only good for the run of the app that started the
    /// transfer. A background download that finished while the app was
    /// terminated — the normal end of any download big enough to be worth
    /// making — arrives at a delegate that has never seen the task, and
    /// answering "no idea" there is what threw the finished file away and left
    /// the record to be swept up as a failure a moment later. Neither of the
    /// other two answers depends on this process having been alive: the item id
    /// is written onto the task, and the URL it was started with is on the
    /// record.
    private func itemId(forTask key: DownloadTaskKey, description: String?, url: String?) -> String? {
        if let known = tasks[key] { return known }
        if retiredTasks.contains(key) || completedTasks.contains(key) { return nil }
        if let description, record(for: description) != nil {
            tasks[key] = description
            return description
        }
        if let url, let rec = records.first(where: { $0.sourceURL == url }) {
            tasks[key] = rec.itemId
            return rec.itemId
        }
        return nil
    }

    /// How long the sweep below waits for the system to deliver the events it
    /// was holding while the app wasn't running.
    private static let reconcileGrace: TimeInterval = 8

    /// After a relaunch: adopt whatever the background session is still doing,
    /// and mark as failed anything that claimed to be running but isn't.
    private func reconcile() async {
        Launch.mark("downloads reconcile")
        // Creating the session is what makes the system start replaying the
        // callbacks it held while the app was away, so this is also the moment
        // the backlog begins to arrive.
        // Only what is still a transfer. The listing also names every task
        // whose completion the system is about to replay — the ones a swipe
        // away cancelled, the ones that finished overnight — and adopting
        // those claimed slots for transfers that were already over.
        let running = await liveTasks()
        var live = Set<String>()
        for (session, task) in running {
            guard let itemId = itemId(
                forTask: DownloadTaskKey(session, task),
                description: task.taskDescription,
                // See `didCompleteWithError` — this property throws on a
                // stream download rather than answering.
                url: task is AVAssetDownloadTask ? nil : task.originalRequest?.url?.absoluteString
            ) else { continue }
            live.insert(itemId)
            active.insert(itemId)
            // What it is, for the one-transcode-at-a-time rule: that set is
            // memory, and an encode adopted after a relaunch was invisible to
            // it, so the pump started a second transcode beside it — two
            // encodes on the server for one device, each getting in the
            // other's way.
            if let rec = record(for: itemId), Self.isTranscode(quality: rec.quality, type: rec.type) {
                startedAsTranscode.insert(itemId)
            }
            // Whether the process that started this was in front at the time
            // is unknowable now, and the one that matters is the one that
            // wasn't: an episode started from the background by a run the
            // system then ended, demoted and sitting at its playlist. Marked
            // as started behind, it gets the same look when the app comes
            // forward — and one that is moving is left alone there.
            startedBehind.insert(itemId)
        }
        // Carried on by the system for an account that is no longer the one
        // signed in — it was switched away from, or signed out of, while the
        // app wasn't there to stop them. Stopped now and put back to wait
        // for that account, keeping what they have, as `endSession` would
        // have done.
        for itemId in live {
            guard var rec = record(for: itemId), rec.ownerUserId != nil, !belongsToCurrentAccount(rec),
                  rec.status != .complete, !finishing.contains(itemId) else { continue }
            Self.log.notice("\(itemId, privacy: .public) was running for an account that isn't signed in; held")
            // Settled here, as `endSession` does, rather than by the cancel
            // coming back: that finds the item waiting and changes nothing.
            active.remove(itemId)
            startedAsTranscode.remove(itemId)
            startedBehind.remove(itemId)
            cancelTasks(for: itemId, keepingProgress: true)
            forgetProgressThrottle(itemId)
            rec.status = .queued
            rec.errorMessage = nil
            save(rec)
            if !queue.contains(where: { $0.itemId == itemId }) {
                queue.insert(QueuedDownload(
                    itemId: itemId, title: rec.title, series: rec.series,
                    season: rec.season, episode: rec.episode,
                    quality: rec.quality, isRetry: true, type: rec.type, ownerUserId: rec.ownerUserId,
                    mediaSourceId: rec.mediaSourceId, version: rec.version
                ), at: requeueIndex(for: rec))
                persistQueue()
            }
        }
        // Cancelled downloads left by earlier builds, which kept them as
        // records no list shows, with their partial files still on disk.
        // After the adoption above, so nothing still running is mistaken
        // for one.
        for rec in records where rec.status == .canceled && !live.contains(rec.itemId) { delete(rec.itemId) }
        for rec in records where rec.keptPath != nil && rec.status == .error { putBackKept(rec.itemId, forGood: true) }
        // Being made again when the app went, and no longer: the copy there
        // was is the download until it can go on, not a row waiting in the
        // queue for a server that may be hours away.
        for rec in records where rec.keptPath != nil && rec.status != .complete && !live.contains(rec.itemId) {
            putBackKept(rec.itemId, forGood: false, countsAsTry: false)
        }
        // Wi-Fi only turned on while the app wasn't there to be told (the
        // setting syncs): what the system carried on with is looked at now.
        keepOffCellular()
        for (oldId, newId) in pendingRekeys { rekey(oldId, to: newId) }
        pendingRekeys = [:]
        // Streams finished by earlier builds, which never marked them to keep.
        // Off the main actor: a policy is a call into the storage manager
        // per package, and this is every downloaded stream, every launch.
        let kept = records.compactMap { rec in
            rec.status == .complete ? rec.hlsPath.map(Self.hlsURL(forRelativePath:)) : nil
        }
        if !kept.isEmpty {
            Task.detached(priority: .utility) { for url in kept { Self.keepFromPurge(url) } }
        }
        pump()
        // The streams that carried on while the app was gone have grown on
        // disk; count them now rather than at their next callback.
        measureStreamsSoon()
        Launch.mark("downloads reconciled")

        // Anything still claiming to be running is either a transfer the last
        // run genuinely lost, or one that finished without the app there to be
        // told. Those two look identical right now and different a second from
        // now, so the sweep waits: marking the second kind failed moments before
        // its file lands is how a download that had actually completed ended up
        // in the failed list.
        try? await Task.sleep(for: .seconds(Self.reconcileGrace))
        // Picked back up rather than written off. What was fetched before the
        // interruption is still on disk — the stream's package, the file's
        // resume data — and `start` resumes from it; the only thing a relaunch
        // used to add was a Retry button between the person and their
        // download. Not counted as an attempt: the app going away is not the
        // transfer's doing.
        for rec in records
        where rec.status == .downloading && !live.contains(rec.itemId) && !active.contains(rec.itemId)
            && !finishing.contains(rec.itemId) {
            scheduleAutomaticRetry(rec.itemId, reason: Self.interruptedReason, countsAsAttempt: false)
        }
        // And records that say "queued" with no queue entry behind them —
        // what an earlier build left when it dropped an entry it took for a
        // duplicate. Shown nowhere and started by nothing until now.
        requeueLostRecords()
        // The app came forward before there was anything adopted to look at,
        // so the look it takes then is taken now.
        Task { await settleAfterComingForward() }
        // And a retry that was waiting out its delay when the process ended:
        // its queue entry is back, but with a time in the past on it, which
        // the pump treats as now.
        pump()
    }

    /// Every record waiting on nothing — see `requeueIfLost`. A pass over
    /// the records, so it is asked at relaunch and once a minute, not on
    /// every pump.
    private func requeueLostRecords() {
        let lost = records.filter { rec in
            (rec.status == .downloading || rec.status == .queued) && !isQueuedOrRunning(rec.itemId)
                && !finishing.contains(rec.itemId)
        }
        for rec in lost { requeueIfLost(rec.itemId) }
    }

    /// A transfer said how far along it is.
    ///
    /// This arrives once per block written — tens of thousands of times for a
    /// film, and more again for a transcode, which the server sends in small
    /// chunks as it encodes. Acting on every one of them meant re-encoding
    /// meta.json and republishing the record to every screen observing it,
    /// thousands of times a second.
    ///
    /// That is survivable while the app is in front of you. It is not survivable
    /// when it isn't: the system holds a background session's callbacks while an
    /// app is suspended and delivers the backlog in one burst on the way back to
    /// the foreground, so a download left running with the screen off would come
    /// back to a main thread with an hour of accumulated writes queued on it —
    /// long enough for the watchdog to kill the app before it drew a frame.
    ///
    /// So: redraw twice a second, touch the disk every ten. Neither number
    /// changes what the transfer does, only how often it is talked about.
    private func noteTransfer(itemId: String, received: Int64, expected: Int64) {
        let now = Date()
        // What the stall sweep reads: the transfer is alive. Callbacks now
        // arrive here at most twice a second (see `progressHopDue`), which is
        // far inside the three minutes the sweep allows.
        activityAt[itemId] = now
        guard var rec = record(for: itemId), rec.status != .complete else { return }
        // The last word of a transfer already stopped and put back to wait
        // (an account change stops them all at once): taken as progress, it
        // showed the download as arriving again, with nothing arriving and
        // its entry still in the queue.
        if rec.status == .queued, !active.contains(itemId), queue.contains(where: { $0.itemId == itemId }) { return }
        rec.receivedBytes = received
        if expected > 0 { rec.totalBytes = expected }
        publish(&rec, received: received, at: now)
    }

    /// The counts go to `liveProgress` every time; the record changes only
    /// when its state does, or when the counts are due on disk.
    private func publish(_ rec: inout DownloadRecord, received: Int64, at now: Date) {
        liveProgress[rec.itemId] = LiveProgress(
            received: rec.receivedBytes, total: rec.totalBytes, fraction: rec.loadedFraction,
            projected: rec.projectedBytes
        )
        var stateChanged = false
        if rec.status != .downloading {
            rec.status = .downloading
            stateChanged = true
        }
        // Moving again, so the run of failures it may have had is over.
        if rec.autoRetries > 0, received > Self.progressWorthResetting {
            rec.autoRetries = 0
            stateChanged = true
        }
        let persist = lastPersistAt[rec.itemId].map { now.timeIntervalSince($0) >= Self.progressPersistInterval } ?? true
        if persist { lastPersistAt[rec.itemId] = now }
        guard persist || stateChanged else { return }
        save(rec, toDisk: persist)
    }

    /// A finished transfer, checked before it is called finished.
    ///
    /// A transcode is sent as it is being encoded, and the server cannot say how
    /// big it will be because it does not yet know. With no length to measure
    /// the transfer against, one that ends early ends *successfully* as far as
    /// URLSession is concerned: 200, connection closed, file handed over. What
    /// lands is an MP4 whose index was never written — the part ffmpeg writes
    /// last — and that is the file that sits in the list looking downloaded and
    /// then fails the moment the player opens it.
    ///
    /// Asking AVFoundation whether it can open the file is the only check worth
    /// anything here, and on a local file it costs a fraction of a second: it
    /// reads the header and the index, not the picture.
    ///
    /// A file that fails is fetched once more rather than reported. This is not
    /// optimism — it is what already worked by hand: deleting the download and
    /// asking again produced a file that played, and produced it much faster,
    /// because by then the server had finished the encode it was streaming the
    /// first time. The second attempt gets the finished one.
    ///
    /// Opening is not enough where the server did say how big the file is. An
    /// MP4 with its index in front opens, with a picture and a duration, when
    /// nearly half of it never came; so do a FLAC, an MP3 and an M4A (tried
    /// with 40% cut off each, 2026-12-20). So `stated` is asked first.
    private func verifyAndComplete(_ itemId: String, at url: URL, stated: Int64?) async {
        let isAudio = record(for: itemId)?.isAudio ?? false
        let arrived = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? -1
        let isShort = stated.map { arrived >= 0 && arrived < $0 } ?? false
        let playable = isShort ? false : await Self.isPlayable(url, audio: isAudio)
        guard var rec = record(for: itemId) else { return }
        if isShort {
            Self.log.error("\(itemId, privacy: .public) is short: \(arrived, privacy: .public) bytes of \(stated ?? 0, privacy: .public)")
        }

        if playable {
            rec.status = .complete
            rec.errorMessage = nil
            rec.verifyFailures = 0
            save(rec)
            // Its subtitles, markers and description: `settle`, next.
            return
        }

        let size = arrived
        if !isShort { Self.log.error(
            "\(itemId, privacy: .public) arrived as \(size) bytes of \(url.pathExtension, privacy: .public) that AVFoundation won't open (failure \(rec.verifyFailures + 1))"
        ) }
        // Whole, by the one measure that settles it: the server said how big
        // the file is, and that is how big it is. Then nothing was lost on the
        // way, and what AVFoundation objects to is the file itself — 10-bit
        // H.264, say, which it has never decoded, in an MP4 the server calls
        // playable. A season came down this way, twice over, and was thrown
        // away as "incomplete" each time. mpv plays it; the record says so.
        //
        // By what the server said this transfer would be, when it said. The
        // estimate made before the download began is the item's size as the
        // library had it, which is not always the file's: judged by that, a
        // file that came down whole was called incomplete, fetched whole a
        // second time and then rewrapped. The estimate only when the server
        // gave no length.
        let whole = !isShort && size > 0 && size == (stated ?? rec.estimatedBytes)
        if whole, !isAudio, PlayerModel.mpvAvailable {
            Self.log.notice("\(itemId, privacy: .public) is whole at \(size) bytes; kept for mpv")
            var noBackup = URLResourceValues()
            noBackup.isExcludedFromBackup = true
            var mutable = url
            try? mutable.setResourceValues(noBackup)
            rec.receivedBytes = size
            rec.totalBytes = size
            rec.status = .complete
            rec.errorMessage = nil
            rec.verifyFailures = 0
            rec.needsMPV = true
            save(rec)
            return
        }
        try? FileManager.default.removeItem(at: url)
        rec.receivedBytes = 0
        rec.totalBytes = 0
        rec.verifyFailures += 1
        rec.status = .error
        save(rec)

        // The same file a second time will not open either. A film or an
        // episode has another way down: the same bytes rewrapped by the
        // server into a stream, which is what every transcoded download
        // already is and which AVFoundation opens from disk. Ten episodes
        // of a season came down whole twice each as MP4s the server called
        // playable, were refused twice, and ended in the failed list.
        if !isShort, rec.verifyFailures == 2, !isAudio, rec.transport == .file {
            Self.log.notice("\(itemId, privacy: .public): the original file won't open; fetching it rewrapped as a stream")
            rec.status = .queued
            rec.errorMessage = "The original file wouldn't open — fetching it rewrapped"
            save(rec)
            queue.insert(QueuedDownload(
                itemId: itemId, title: rec.title, series: rec.series,
                season: rec.season, episode: rec.episode,
                quality: rec.quality, type: rec.type, asStream: true, ownerUserId: rec.ownerUserId,
                mediaSourceId: rec.mediaSourceId, version: rec.version
            ), at: 0)
            persistQueue()
            pump()
            return
        }

        if rec.verifyFailures <= 1 {
            // `retry` clears the message, which is right for a retry someone
            // pressed and wrong for one nobody asked for: this is the only
            // explanation there will be for the same episode downloading a
            // second time, and it has to survive into the row that shows it.
            requeue(itemId, byPerson: false)
            if var queued = record(for: itemId) {
                queued.errorMessage = "The first copy arrived incomplete"
                save(queued)
            }
        } else {
            // Every byte the server said it had, both times: nothing was lost
            // on the way, and "incomplete" would send someone looking at
            // their connection. The file on the server is the broken one — a
            // damaged FLAC left in a library folder came down whole twice and
            // was reported as cut short.
            rec.errorMessage = isShort ? "The file arrived incomplete twice" : whole
                ? "The file on the server is damaged and won't play"
                : "The file arrived incomplete twice and wouldn't open"
            save(rec)
            pump()
        }
    }

    /// How big the server said the whole file is: the total of a range it was
    /// asked to carry on from, or the length of a reply sent in one go. Nil
    /// where it didn't say, or where it says the size of something packed.
    nonisolated static func statedSize(_ response: HTTPURLResponse) -> Int64? {
        if let range = response.value(forHTTPHeaderField: "Content-Range") {
            return range.split(separator: "/").last.flatMap { Int64($0) }
        }
        let packed = response.value(forHTTPHeaderField: "Content-Encoding")?.lowercased() ?? "identity"
        guard response.statusCode == 200, packed == "identity", response.expectedContentLength > 0 else { return nil }
        return response.expectedContentLength
    }

    /// Whether AVFoundation can actually open what landed on disk.
    ///
    /// `strict` is for a single file arriving over one connection, where nothing
    /// but the bytes themselves says whether the whole thing came: there,
    /// `isPlayable` is not enough — a truncated MP4 can answer yes and have
    /// nothing in it — so a video track and a real duration are demanded too.
    ///
    /// A downloaded stream is not asked those questions. Its completeness was
    /// settled by the manifest before AVFoundation reported success, and a
    /// `.movpkg` is a package of segments rather than a movie: it does not
    /// answer `loadTracks` or `duration` the way a file does, and treating a
    /// blank answer as a fault threw away downloads that were perfectly good.
    ///
    /// `audio` is a song or an audiobook: the same test, asking for a sound
    /// track rather than a picture — a FLAC has no video track and never will.
    ///
    /// `@concurrent`: opening the asset is not main-actor work, and with a
    /// music library draining it is asked every second or so.
    @concurrent
    private nonisolated static func isPlayable(_ url: URL, strict: Bool = true, audio: Bool = false) async -> Bool {
        if !strict {
            // A downloaded stream is a folder of segments. AVURLAsset has been
            // seen to call anything at a .movpkg address playable, a plain
            // file of junk and a path with nothing at it included, so what is
            // there is looked at first.
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue,
                  let inside = try? FileManager.default.contentsOfDirectory(atPath: url.path), !inside.isEmpty
            else { return false }
        }
        let asset = AVURLAsset(url: url)
        do {
            guard try await asset.load(.isPlayable) else { return false }
            guard strict else { return true }
            guard try await !asset.loadTracks(withMediaType: audio ? .audio : .video).isEmpty else { return false }
            let duration = try await asset.load(.duration)
            return duration.isNumeric && duration.seconds > 0
        } catch {
            return false
        }
    }

    /// Same throttle as `noteTransfer`, and for the same reason: this arrives
    /// once per segment, and a season's worth of them delivered in one burst on
    /// the way back to the foreground is what the watchdog kills an app for.
    private func noteStreamProgress(itemId: String, fraction: Double, received: Int64) {
        let now = Date()
        activityAt[itemId] = now
        // The package is measured again at the next walk — see `checkHearing`.
        streamHeardAt[itemId] = (now, nil)
        guard var rec = record(for: itemId), rec.status != .complete else { return }
        // The live counts, not the record's: those are written to disk every
        // ten seconds and may be that far behind.
        rec = live(rec)
        // Never backwards within a package. Away from the front, the share is
        // filled in from the bytes on disk (see `applyMeasured`), and the
        // task's own account, coming back, can be a little lower: the bar
        // jumped ahead and then back. A package started over has its fraction
        // cleared first, so this doesn't hold a stale one up.
        rec.loadedFraction = max(rec.loadedFraction ?? 0, fraction)
        if let measured = measuredStreamBytes[itemId] {
            // The package on disk is the count. The task's own counter is
            // only good for the task that is running now, in this process: it
            // starts again from zero on a resume, is not carried across a
            // relaunch, and has been seen to stop moving after the app comes
            // back from the background — which, with the fraction still
            // climbing, is what made the projected total shrink.
            rec.receivedBytes = measured
        } else if received > 0 {
            // No measurement yet (the first seconds, or a system older than
            // iOS 18 that never says where the package is). The counter, but
            // never backwards.
            rec.receivedBytes = max(rec.receivedBytes, (streamByteBase[itemId] ?? 0) + received)
        }
        updateProjection(&rec)
        publish(&rec, received: received, at: now)
        measureStreamsSoon()
    }

    /// Move the smoothed projection towards what the bytes and the fraction
    /// now imply.
    ///
    /// Raw, `received / fraction` swings with the picture: a dark opening
    /// encodes small and projects a small film, an action scene the opposite.
    /// So the projection starts from the bitrate estimate and moves towards
    /// each new reading by how much more of the film the reading covers —
    /// most of the way over each tenth or so of the running time, and all of
    /// it near the end, when a reading says almost everything. Measured by
    /// the film rather than by the clock, so it settles the same whether
    /// readings come twice a second or once every few. Never below what has
    /// arrived.
    private func updateProjection(_ rec: inout DownloadRecord) {
        guard rec.transport != .file, rec.totalBytes == 0, rec.receivedBytes > 0,
              let fraction = rec.loadedFraction, fraction >= DownloadRecord.projectableFraction else { return }
        let f = min(1, fraction)
        let raw = Double(rec.receivedBytes) / f
        // A projection carried over a relaunch has no reading behind it in
        // this process; it is taken as up to date rather than jumped from.
        let last = projectionFraction[rec.itemId] ?? (rec.projectedBytes == nil ? 0 : f)
        projectionFraction[rec.itemId] = f
        let previous = Double(rec.projectedBytes ?? rec.estimatedBytes ?? Int64(raw))
        let weight = max(1 - exp(-max(0, f - last) / Self.projectionSpan), pow(f, 6))
        let next = previous + (raw - previous) * weight
        rec.projectedBytes = max(rec.receivedBytes, Int64(next.rounded()))
    }

    /// The share of the running time over which the projection mostly
    /// catches up with a new reading. See `updateProjection`.
    private static let projectionSpan = 0.12
    /// The fraction each stream's projection was last moved at.
    @ObservationIgnored private var projectionFraction: [String: Double] = [:]

    // MARK: - Measuring running streams on disk

    /// Measure every running stream's package every few seconds, for as long
    /// as any is running. Harmless to call often: one measurer at a time.
    func measureStreamsSoon() {
        guard streamMeasurer == nil else { return }
        streamMeasurer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                #if os(iOS)
                self.reportToContinuation()
                #endif
                let targets: [(itemId: String, path: String)] = self.records.compactMap { rec in
                    guard rec.status == .downloading, rec.transport != .file,
                          let path = rec.partialPath ?? rec.hlsPath else { return nil }
                    return (rec.itemId, path)
                }
                // Nothing to measure yet is not nothing to ping: before iOS
                // 18 a stream's first attempt has no path until it ends, and
                // breaking here left its encode unpinged the whole way,
                // stopped and restarted by the server every minute.
                if targets.isEmpty {
                    self.keepEncodesAlive()
                    let streaming = self.records.contains { $0.status == .downloading && $0.transport != .file }
                    if !streaming { break }
                    try? await Task.sleep(for: .seconds(Self.streamMeasureInterval))
                    continue
                }
                for target in targets {
                    let url = Self.hlsURL(forRelativePath: target.path)
                    let bytes = await Task.detached(priority: .utility) { Self.sizeOnDisk(of: url) }.value
                    self.applyMeasured(itemId: target.itemId, path: target.path, bytes: bytes)
                }
                self.keepEncodesAlive()
                try? await Task.sleep(for: .seconds(Self.streamMeasureInterval))
            }
            // Cancelled is the app coming forward, which starts another.
            guard !Task.isCancelled else { return }
            self?.streamMeasurer = nil
            #if os(iOS)
            self?.reportToContinuation()
            #endif
        }
    }

    #if os(iOS)
    /// The app is leaving the front: ask for the time to go on pinging the
    /// server while a stream is arriving. After the hand-off, so what it
    /// started counts. See `DownloadContinuation`.
    func stayAwakeForStreams(_ continuation: DownloadContinuation = .shared) {
        continuation.appIsLeaving(arriving, streaming: isStreaming, now: underWay)
    }

    private func reportToContinuation() {
        DownloadContinuation.shared.update(arriving, streaming: isStreaming, begun: hasStreamBegun || !resolving.isEmpty, now: underWay)
    }

    /// Whether a stream is arriving, or is being looked up to start.
    private var isStreaming: Bool {
        !resolving.isEmpty || records.contains { $0.status == .downloading && $0.transport != .file }
    }

    /// Whether any stream has begun, so that there is an encode to ping — or
    /// one that has landed is having its missing parts fetched, which needs
    /// the app awake as much.
    private var hasStreamBegun: Bool {
        // Only of downloads still here: one deleted mid-check may leave its step.
        finishingSteps.contains { id, step in
            if case .waiting = step { return false }
            return record(for: id)?.status == .complete
        } || active.contains { id in
            record(for: id).map { $0.status == .downloading && $0.transport != .file && hasBegun($0) } ?? false
        }
    }

    /// The downloads that have begun, first come first, for the card to name.
    private var underWay: [DownloadContinuationStatus.Arriving] {
        active.compactMap { record(for: $0) }
            .filter { $0.status == .downloading && hasBegun($0) }
            .sorted { $0.createdAt < $1.createdAt }
            .map { .init(name: $0.name, series: $0.series, episode: $0.episode) }
    }

    /// Everything running or waiting, by how much of it has arrived.
    private var arriving: [String: Double] {
        var out: [String: Double] = [:]
        for entry in queue { out[entry.itemId] = 0 }
        for id in active { out[id] = record(for: id).flatMap { live($0).loadedFraction } ?? 0 }
        return out
    }
    #endif

    /// Ping the server for every running stream download, every so often.
    ///
    /// Jellyfin stops an HLS encode a minute after its last ping, and segment
    /// requests are not pings. Unpinged, a ten-minute episode on a slow
    /// encoder was killed and restarted six times, each restart leaving a seam
    /// in the package where one encode's segments meet the next's. Only while
    /// the app runs — suspended, nothing pings, and the server restarts the
    /// encode at the next segment asked for, as it did before.
    private func keepEncodesAlive() {
        let now = Date()
        guard now.timeIntervalSince(lastEncodePing) >= Self.encodePingInterval else { return }
        lastEncodePing = now
        for id in encodesToPing {
            Task { await JellyfinClient.shared.pingTranscode(playSessionId: id) }
        }
    }

    /// The play sessions of the encodes that need keeping alive: those of
    /// the streams that have begun. One waiting its turn has no encode, and
    /// asking about ten of those only takes up connections.
    ///
    /// Before iOS 18 a stream may have begun without anything here knowing,
    /// so there the waiting ones are asked about too, after the others.
    var encodesToPing: [String] {
        var begun: [String] = [], waiting: [String] = []
        for rec in records where rec.status == .downloading && rec.transport != .file {
            guard let id = JellyfinClient.playSessionId(of: rec.sourceURL) else { continue }
            if isWaitingItsTurn(rec.itemId) { waiting.append(id) } else { begun.append(id) }
        }
        if #available(iOS 18.0, macOS 14.0, *) { return begun }
        return begun + waiting
    }

    @ObservationIgnored
    private var lastEncodePing = Date.distantPast
    /// Well inside the minute Jellyfin allows.
    private static let encodePingInterval: TimeInterval = 20

    @ObservationIgnored
    private var attemptBaseBytes: [String: Int64] = [:]
    /// Resumes of a stream in a row that failed before a single byte; see
    /// the transient case in `didCompleteWithError`.
    @ObservationIgnored
    private var emptyResumes: [String: Int] = [:]

    private func applyMeasured(itemId: String, path: String, bytes: Int64) {
        // Read again: the walk suspended, and the download may have finished,
        // failed or started over under another package meanwhile.
        guard var rec = record(for: itemId), rec.status == .downloading,
              (rec.partialPath ?? rec.hlsPath) == path, bytes > 0 else { return }
        let before = measuredStreamBytes[itemId]
        measuredStreamBytes[itemId] = bytes
        // What was on disk when this attempt was first measured: the package
        // carries every earlier attempt's segments, and counting those as
        // this one's progress reset the failure count on every resume, so a
        // stream that kept failing retried every five seconds for ever.
        if before == nil { attemptBaseBytes[itemId] = bytes }
        let now = Date()
        // Bytes landing on disk is the transfer alive, whether or not this
        // process heard a callback about it — see `sweepStalledTransfers`.
        if let before, bytes > before {
            activityAt[itemId] = now
            idleInFront[itemId] = nil
        } else if before != nil {
            idleInFront[itemId, default: 0] += Self.streamMeasureInterval
        }
        checkHearing(itemId, measured: bytes, at: now)
        if judgeIdle(itemId, rec: rec) { return }
        rec = live(rec)
        guard rec.receivedBytes != bytes else { return }
        rec.receivedBytes = bytes
        if heardSinceForward(itemId) {
            updateProjection(&rec)
        } else if let whole = rec.projectedBytes ?? rec.estimatedBytes, whole > 0 {
            // Nothing from the task since the app came forward (or since a
            // relaunch), so its fraction is the one from before it went: a
            // row reading 8% over 122 MiB of ~314. The bytes are current, so
            // the share is told from them against the size projected so far,
            // until the task speaks again — never backwards, and never done.
            // The projection is left alone: a fraction made from it would
            // only confirm it.
            rec.loadedFraction = max(rec.loadedFraction ?? 0, min(0.99, Double(bytes) / Double(whole)))
        }
        publish(&rec, received: bytes - (attemptBaseBytes[itemId] ?? bytes), at: now)
    }

    /// Whether the running stream has reported progress since the app last
    /// came forward. Its task, started in this process, counts as having.
    private func heardSinceForward(_ itemId: String) -> Bool {
        guard let heard = streamHeardAt[itemId] else { return false }
        return heard.at > cameForwardAt
    }

    /// The app came forward. Whatever the transfers did while it was away is
    /// on disk; measure it now rather than at the next callback, so the page
    /// opens on the true count instead of the one from before it left.
    func appBecameActive() {
        cameForwardAt = Date()
        // The stall clock starts again from here, as it does when the network
        // comes back. It doesn't run while the app is suspended, so a sweep
        // falling due the moment it came forward judged every transfer by an
        // hour of silence, before the package could be measured to show
        // otherwise, and cancelled healthy ones as stalled.
        for id in active { activityAt[id] = cameForwardAt }
        streamMeasurer?.cancel()
        streamMeasurer = nil
        measureStreamsSoon()
        // Never really away — Control Centre, a banner, the hinge: nothing was
        // held back to wait for, and each second is another encode begun.
        if !wentBehind { bringBackWaitingTranscodes() }
        wentBehind = false
        if !startedBehind.isEmpty || !active.isDisjoint(with: startedAsTranscode) {
            Task { await settleAfterComingForward() }
        }
        // Finished while the app was away, with too little time to fetch
        // what goes beside it. See `DownloadSidecars`.
        DownloadSidecars.sweep()
    }

    /// Whether the app has been in the background since it was last in front,
    /// rather than only inactive.
    @ObservationIgnored
    private var wentBehind = false

    /// How long the check below gives the system to deliver the callbacks
    /// it held while the app was away, before a transfer started behind is
    /// judged by what they say.
    private static let demotionGrace: TimeInterval = 4

    /// What the time behind left to put right, once the callbacks are in:
    /// transcodes back to their limit, and demoted transfers started again.
    private func settleAfterComingForward() async {
        try? await Task.sleep(for: .seconds(Self.demotionGrace))
        #if canImport(UIKit)
        guard UIApplication.shared.applicationState == .active else { return }
        #endif
        bringBackWaitingTranscodes()
        await restartDemotedTransfers()
    }

    /// Transfers started while the app was behind that have fetched nothing,
    /// started again now that it is in front.
    ///
    /// A season downloading overnight finishes one episode and starts the
    /// next from the background, and that one may be demoted to
    /// discretionary: it fetches its playlist, and then waits for a moment
    /// the system finds optimal — on a phone off its charger, never. In
    /// front, the row read 0% and did not move, and nothing here would have
    /// moved it: the stall sweep's clock is put back every time the app
    /// comes forward (above), so someone checking on it every few minutes
    /// kept it from ever being called stalled. Pause and Resume cured it,
    /// because a task started in front is not demoted. This is that, done
    /// by itself: the task is cancelled with what it has, and the one that
    /// takes over picks up from the package or the resume data.
    ///
    /// Only transfers with nothing to show. One that has fetched a segment
    /// or a byte is running, and a restart would only cost it a connection.
    private func restartDemotedTransfers() async {
        let suspects = startedBehind.intersection(active)
        startedBehind.removeAll()
        guard !suspects.isEmpty else { return }
        var received: [String: Int64] = [:]
        for (session, task) in await liveTasks() {
            guard let itemId = tasks[DownloadTaskKey(session, task)], suspects.contains(itemId) else { continue }
            received[itemId, default: 0] += task.countOfBytesReceived
        }
        for itemId in suspects {
            guard let rec = record(for: itemId), rec.status == .downloading,
                  tasks.values.contains(itemId), retryingAfterCancel[itemId] == nil
            else { continue }
            let moving: Bool
            if rec.transport == .hls {
                // A demoted stream still fetches its playlist, so bytes alone
                // don't say; a segment loaded does.
                let fraction = liveProgress[itemId]?.fraction ?? rec.loadedFraction ?? 0
                moving = fraction > 0 || (measuredStreamBytes[itemId] ?? 0) > Self.deafMargin
            } else {
                moving = (received[itemId] ?? 0) > 0
            }
            guard !moving else { continue }
            Self.log.notice("\(itemId, privacy: .public) was started behind and has fetched nothing; starting it in front")
            retryingAfterCancel[itemId] = Self.reconnectReason
            cancelTasks(for: itemId, keepingProgress: true)
        }
    }

    /// When each running stream last reported progress, and its package's
    /// size as first measured after that. See `checkHearing`.
    @ObservationIgnored
    private var streamHeardAt: [String: (at: Date, bytes: Int64?)] = [:]
    /// When the app last came forward. The callbacks the system held while it
    /// was away get this long to arrive before a quiet stream is judged.
    @ObservationIgnored
    private var cameForwardAt = Date.distantPast
    private static let deafLimit: TimeInterval = 20
    /// More than a segment or two, so a slow encoder that went quiet just
    /// after a segment whose callback was throttled is not mistaken for this.
    private static let deafMargin: Int64 = 8 << 20
    private static let reconnectReason = "Reconnecting"
    /// What a transfer that stopped moving says when it is put back, from
    /// the stall sweep or from `judgeIdle`.
    private static let stalledReason = "Stalled"

    /// A stream whose package keeps growing while its task says nothing.
    ///
    /// Seen on the iPhone after the app comes back from the background: the
    /// transfer carries on, and the package on disk grows, but no progress
    /// callback comes again and neither does the completion. The row sits at
    /// the fraction it had on the way out, and the download never finishes.
    /// A pause and resume always cured it: a new task on the same package is
    /// heard from, and finds nearly all of it already there. So this does the
    /// same by itself, once the app has been in front long enough for any
    /// held-back callbacks to have arrived.
    private func checkHearing(_ itemId: String, measured: Int64, at now: Date) {
        #if canImport(UIKit)
        guard UIApplication.shared.applicationState == .active else { return }
        #endif
        guard let heard = streamHeardAt[itemId] else { return }
        guard let base = heard.bytes else {
            streamHeardAt[itemId] = (heard.at, measured)
            return
        }
        guard now.timeIntervalSince(max(heard.at, cameForwardAt)) >= Self.deafLimit,
              measured - base >= Self.deafMargin,
              !isPaused, tasks.values.contains(itemId), retryingAfterCancel[itemId] == nil
        else { return }
        Self.log.notice("\(itemId, privacy: .public) went quiet with its package growing; reconnecting")
        streamHeardAt[itemId] = nil
        retryingAfterCancel[itemId] = Self.reconnectReason
        cancelTasks(for: itemId, keepingProgress: true)
    }

    /// How long each running stream's package has gone without growing
    /// while the app was in front to measure it, added up across trips to
    /// the background. The stall sweep's clock is put back every time the
    /// app comes forward (`appBecameActive`), which is right for a transfer
    /// the system ran while the app was away and wrong for one that has
    /// stopped: someone opening the app for half a minute at a time, as
    /// people do, kept that clock from ever reaching three minutes, and a
    /// download at 0% or 99% sat there for hours. This counts only the time
    /// the package was watched and found still, so it reaches the limit
    /// however the watching is split up.
    @ObservationIgnored
    private var idleInFront: [String: TimeInterval] = [:]

    /// How much of a stream's running time may be missing for it to count
    /// as finished when nothing more is coming, and how long nothing must
    /// have come. A Rick and Morty episode sat at 99.96% with 447 segments
    /// on disk, half a second short of its stated length: the server's
    /// playlist promised a sliver past where the encode ended, and the task
    /// asked for it for ever. Half a second of credits is not a download.
    private static let tailTolerance: TimeInterval = 2
    private static let tailIdleLimit: TimeInterval = 90

    /// A stream whose package has been still for long enough, in front, to
    /// be judged — see `idleInFront`. True when it was acted on.
    private func judgeIdle(_ itemId: String, rec: DownloadRecord) -> Bool {
        #if canImport(UIKit)
        guard UIApplication.shared.applicationState == .active else { return false }
        #endif
        guard let idle = idleInFront[itemId], tasks.values.contains(itemId), retryingAfterCancel[itemId] == nil,
              !finishing.contains(itemId)
        else { return false }
        let fraction = liveProgress[itemId]?.fraction ?? rec.loadedFraction ?? 0
        let runtime = Double(rec.runTimeTicks) / 10_000_000
        let missing = runtime > 0 && fraction > 0 ? (1 - fraction) * runtime : .infinity
        if missing <= Self.tailTolerance, idle >= Self.tailIdleLimit {
            Self.log.notice(
                "\(itemId, privacy: .public) has all but \(missing, format: .fixed(precision: 2)) s of its running time and nothing more has come for \(Int(idle)) s; keeping it as finished"
            )
            finishShort(itemId)
            return true
        }
        if idle >= Self.stallLimit {
            // The stall sweep's own verdict, by the same name, so it counts
            // against the same five goes: a package that will not grow
            // however often it is started again ends as a failure with a
            // Retry on it, not as a transfer restarted every three minutes
            // for ever.
            Self.log.notice("\(itemId, privacy: .public) has not grown in \(Int(idle)) s of watching; starting it again")
            idleInFront[itemId] = nil
            retryingAfterCancel[itemId] = Self.stalledReason
            cancelTasks(for: itemId, keepingProgress: true)
            return true
        }
        return false
    }

    /// Keep a stream that is all but a sliver complete as a finished
    /// download. Its task is retired, so its cancel is nobody's failure and
    /// puts nothing back in the queue, and the package it leaves is recorded
    /// the way a package AVFoundation reported finished would be.
    private func finishShort(_ itemId: String) {
        guard var rec = record(for: itemId) else { return }
        idleInFront[itemId] = nil
        if rec.hlsPath == nil, let partial = rec.partialPath {
            rec.hlsPath = partial
            save(rec)
        }
        cancelTasks(for: itemId, keepingProgress: false)
        active.remove(itemId)
        forgetProgressThrottle(itemId)
        Task {
            await settle(itemId) { await finishStream(itemId) }
            pump()
        }
    }

    private func forgetProgressThrottle(_ itemId: String) {
        startedBehind.remove(itemId)
        idleInFront[itemId] = nil
        attemptBaseBytes[itemId] = nil
        liveProgress[itemId] = nil
        lastPersistAt[itemId] = nil
        activityAt[itemId] = nil
        streamByteBase[itemId] = nil
        pickedUpAt[itemId] = nil
        measuredStreamBytes[itemId] = nil
        projectionFraction[itemId] = nil
        streamHeardAt[itemId] = nil
    }

    /// Watch for transfers that have stopped moving.
    private func watchForStalls() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Self.stallSweepInterval))
            guard !Task.isCancelled else { return }
            await sweepStalledTransfers()
        }
    }

    /// A transfer that has produced nothing for three minutes is finished with,
    /// whatever the session still thinks. Its task is cancelled, its slot is
    /// given back so the queue moves on, and the record is left as a failure
    /// with a Retry on it — which is a download you can see and act on, rather
    /// than a bar that never moves again.
    private func sweepStalledTransfers() async {
        // The books first: a slot held by nothing, a record waiting on
        // nothing. Before the route check, because neither needs a network
        // to be put right — only to be started, which the queue sees to.
        reapGhosts()
        requeueLostRecords()
        watchCopiesBeingReplaced()
        // No route, no verdict. The transfers are not stalled, the phone is
        // somewhere without signal, and the clock is put back when it returns
        // — see `pathChanged`.
        guard hasDownloadRoute else { return }
        let now = Date()
        // A stream the system has yet to begin is waiting, not stuck. Its
        // clock is put back at every sweep, so it has its full three minutes
        // when the one ahead of it lands.
        for id in active where isWaitingItsTurn(id) { activityAt[id] = now }
        var stalled = records.filter { rec in
            guard rec.status == .downloading, !finishing.contains(rec.itemId) else { return false }
            let last = activityAt[rec.itemId] ?? rec.createdAt
            return now.timeIntervalSince(last) >= Self.stallLimit
        }
        guard !stalled.isEmpty else { return }

        // Ask the session before writing anything off. The clock above stops
        // while the app is suspended and the callbacks that would have advanced
        // it are held by the system until it comes back — so on the way to the
        // foreground every background transfer looks three minutes idle, and a
        // sweep that trusted the clock alone would cancel the very downloads
        // that had been running happily all along. The byte count on the task
        // itself is kept up to date whether this process was listening or not.
        var live: [String: Int64] = [:]
        var fileMoving = false
        for (session, task) in await liveTasks() {
            guard let itemId = itemId(
                forTask: DownloadTaskKey(session, task),
                description: task.taskDescription,
                // See `didCompleteWithError`: this property raises rather than
                // answering on a stream download.
                url: task is AVAssetDownloadTask ? nil : task.originalRequest?.url?.absoluteString
            ) else { continue }
            let bytes = task.countOfBytesReceived
            live[itemId] = bytes
            if !(task is AVAssetDownloadTask), bytes != lastSeenBytes[itemId] ?? 0 { fileMoving = true }
        }
        stalled.removeAll { rec in
            guard let bytes = live[rec.itemId] else { return false }
            // A file transfer that hasn't begun while others are moving is
            // waiting its turn, not stuck: the file session runs a few at a
            // time (see `session`) and the system holds the rest, at zero,
            // until a connection frees. Judged by the clock alone, a season
            // of songs handed over together was called stalled twenty-five
            // at a time, every three minutes, each cancel counting against
            // the song's five goes.
            if rec.transport == .file, bytes == 0, fileMoving { return true }
            guard bytes != lastSeenBytes[rec.itemId] else { return false }
            // It moved. Put the clock back where the transfer actually is.
            lastSeenBytes[rec.itemId] = bytes
            activityAt[rec.itemId] = Date()
            return true
        }
        guard !stalled.isEmpty else { return }

        // Cancelled so as to be tried again, not written off. The task's
        // completion arrives at `didCompleteWithError` with the resume data
        // (for a file) or after the package has been noted (for a stream), and
        // that is where the transfer is put back in the queue — after the
        // cancel has landed, so a resume has something to resume from. A
        // transfer with no task to cancel is requeued straight away.
        let reason = Self.stalledReason
        for rec in stalled {
            // `stalled` was read before `await everyTask()` above; the item
            // may have finished, failed or been removed in that gap. Acting
            // on the stale copy regardless is how a download that had just
            // completed got put back in the queue as `.queued`.
            guard record(for: rec.itemId)?.status == .downloading else { continue }
            // A cancel the previous sweep sent that never came back — the map
            // held a task the session no longer had — is not sent again; the
            // transfer is requeued directly instead.
            let hasTask = tasks.values.contains(rec.itemId) && retryingAfterCancel[rec.itemId] == nil
            if hasTask {
                retryingAfterCancel[rec.itemId] = reason
                cancelTasks(for: rec.itemId, keepingProgress: true)
            } else {
                retryingAfterCancel[rec.itemId] = nil
                for id in tasks.filter({ $0.value == rec.itemId }).keys { tasks[id] = nil }
                active.remove(rec.itemId)
                scheduleAutomaticRetry(rec.itemId, reason: reason, countsAsAttempt: true)
            }
        }
        pump()
    }

    /// The queue restored from a previous run waits here until a server is back.
    func connectivityChanged(online: Bool) {
        guard online else {
            // Being made again when the server went: the copy there was is
            // the one to have while it is away.
            for rec in records where rec.keptPath != nil { putBackKept(rec.itemId, forGood: false) }
            // What needs no server is still done: a season that finished
            // with the phone locked, opened on a plane, is put in order here.
            DownloadRepair.sweep()
            return
        }
        // The server answered, which settles anything that was waiting on the
        // network more surely than the path monitor can.
        for i in queue.indices where queue[i].retryAt != nil { queue[i].retryAt = nil }
        persistQueue()
        adoptWatchState()
        pump()
        Task { await refreshDescriptions() }
        // And the downloads made before holes were looked for.
        DownloadRepair.sweep()
        // And the ones that finished with no server to give them their
        // subtitles, markers and description.
        DownloadSidecars.sweep(serverIsBack: true)
    }

    // MARK: - Keeping up with the server

    /// Ask the server about these downloads and take whatever it says about
    /// them — see `DownloadRecord.describe`. A download the server no longer
    /// has is simply not in the answer and is left exactly as it was: the
    /// file is still here and still plays, and its last known name is better
    /// than none. Returns the items the server did answer with, for whoever
    /// else wants them; throws when the server could not be asked at all.
    func describe(ids: [String]) async throws -> [BaseItem] {
        guard !ids.isEmpty else { return [] }
        let items = try await JellyfinClient.shared.itemsByIds(
            ids, fields: JellyfinClient.musicFields, countsForOffline: false
        )
        adopt(items)
        return items
    }

    /// Fresh descriptions for whichever of these items are downloaded here.
    /// A record whose picture now has a different tag has its saved copy
    /// replaced; one whose name or album moved is rewritten. Records still
    /// transferring are left alone — their description was written seconds
    /// ago from the same item.
    func adopt(_ items: [BaseItem]) {
        for item in items {
            guard var rec = record(for: item.Id), rec.status == .complete else { continue }
            let was = rec
            guard rec.describe(item) else { continue }
            save(rec)
            let pictures: [(DownloadArtwork.Kind, String?, String?)] = [
                (.primary, was.imageURL, rec.imageURL),
                (.season, was.seasonImageURL, rec.seasonImageURL),
                (.series, was.seriesImageURL, rec.seriesImageURL),
            ]
            // Only a picture the server now names differently is fetched
            // again. One it no longer names at all keeps the copy that is
            // here: a response that happened to come without image tags
            // would otherwise strip every cover on the device.
            let changed = pictures.compactMap { kind, before, after -> DownloadArtwork.Kind? in
                guard after != nil, DownloadArtwork.key(before) != DownloadArtwork.key(after) else { return nil }
                return kind
            }
            guard !changed.isEmpty else { continue }
            let replaced = rec
            Task.detached(priority: .utility) { await DownloadArtwork.replace(replaced, kinds: changed) }
        }
    }

    /// How long a description is trusted before the server is asked again.
    private static let describeEvery: TimeInterval = 6 * 3600

    /// When every film and episode here was last described. Kept across
    /// launches, as `OfflineMusicIndex.lastRefresh` is.
    private var lastDescribed: Date? {
        get { UserDefaults.standard.object(forKey: "downloads_described") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "downloads_described") }
    }

    @ObservationIgnored private var describing: Task<Void, Never>?

    /// Bring the films and episodes up to date with the server, a few times a
    /// day at most. Songs and books are not asked about here: the
    /// `OfflineMusicIndex` already asks the server about every one of them for
    /// its own facts, and routes that answer through `describe` so the one
    /// request serves both.
    func refreshDescriptions(force: Bool = false) async {
        let client = JellyfinClient.shared
        guard client.isSignedIn, !client.isOffline else { return }
        if let running = describing { return await running.value }
        let task = Task { [self] in
            let due = force || lastDescribed.map { Date().timeIntervalSince($0) > Self.describeEvery } ?? true
            guard due else { return }
            let ids = records.filter { !$0.isAudio && $0.status == .complete }.map(\.itemId)
            guard (try? await describe(ids: ids)) != nil else { return }
            lastDescribed = Date()
        }
        describing = task
        await task.value
        describing = nil
    }

    static func displayTitle(_ item: BaseItem) -> String {
        if item.isEpisode, let series = item.SeriesName {
            let label = item.episodeLabel.map { " · \($0)" } ?? ""
            return "\(series)\(label) · \(item.title)"
        }
        return item.title
    }

    // MARK: - Local watch state

    /// Record where a downloaded file was left. Written locally and flagged for
    /// sync; OfflineProgress pushes it back when the server is reachable.
    ///
    /// `quietly` is for the beat a playing video saves its place on, every
    /// ten seconds. Each one was a new `records` for every screen that reads
    /// the list: the page under the player, the tab bar's status line and
    /// the player's own controls were all worked out again, two or three
    /// frames late with a few hundred downloads, and a fade of the controls
    /// that fell on the beat stuttered. Only a downloaded copy has the beat,
    /// which is why a stream's controls never did (measured 2026-12-28). The
    /// place is still saved and still on disk; the screens hear of it at the
    /// next pause, at the end, or when the title becomes watched.
    func noteProgress(itemId: String, positionSeconds: Double, played: Bool? = nil, quietly: Bool = false) {
        guard var rec = currentAccountsRecord(for: itemId) else { return }
        let wasPlayed = rec.played
        rec.positionTicks = Int64(max(0, positionSeconds) * 10_000_000)
        let finished = rec.type == "AudioBook"
            ? BookProgress.isFinished(positionTicks: rec.positionTicks, runTimeTicks: rec.runTimeTicks)
            : VideoProgress.isFinished(positionTicks: rec.positionTicks, runTimeTicks: rec.runTimeTicks)
        if let played {
            if rec.played && !played { rec.unplayedPending = true }
            rec.played = played
        } else if rec.played, rec.isAudio, positionSeconds > 30, rec.runTimeTicks > 0, !finished {
            // A book finished once and started again: `resumeSeconds` ignores
            // the position of anything marked played, so without this it
            // would open at 0:00 every time from here on.
            rec.played = false
            rec.unplayedPending = true
        }
        if finished {
            rec.played = true
        }
        if rec.played { rec.unplayedPending = false }
        rec.progressSynced = false
        rec.progressRevision += 1
        rec.progressChangedAt = Date()
        save(rec, quietly: quietly && rec.played == wasPlayed)
    }

    /// `revision` is the one the sync read before it went to the server. If
    /// the record has moved on since — playback carried on during the await —
    /// it stays unsynced so the newer state goes next time.
    ///
    /// `quietly` as in `noteProgress`: the server's answer to a playing
    /// video's beat comes a moment after the beat.
    func markSynced(_ itemId: String, revision: Int? = nil, quietly: Bool = false) {
        guard var rec = record(for: itemId), holdsCurrentAccountsWatchState(rec) else { return }
        if let revision, rec.progressRevision != revision { return }
        rec.progressSynced = true
        rec.unplayedPending = false
        save(rec, quietly: quietly)
    }

    /// What the signed-in account has waiting to go to the server. Not every
    /// account's: another's can't be sent from here, and counted, the number
    /// never came down.
    var pendingSyncCount: Int {
        let owner = JellyfinClient.shared.session?.userId
        let records = tally.unsynced == 0 ? 0 : unsyncedRecords.count
        return records + owedProgress.filter { $0.ownerUserId == nil || $0.ownerUserId == owner }.count
    }

    /// Whether a record's watch state is the signed-in account's to send and
    /// receive. Records from before owners were kept count as anyone's.
    func belongsToCurrentAccount(_ rec: DownloadRecord) -> Bool {
        guard let owner = rec.ownerUserId else { return true }
        return owner == JellyfinClient.shared.session?.userId
    }

    var unsyncedRecords: [DownloadRecord] {
        records.filter { !$0.progressSynced && holdsCurrentAccountsWatchState($0) }
    }

    // MARK: Whose watch state a record holds

    /// Whether the watch state on a record is the signed-in account's: its
    /// to see, to send and to have overwritten by the server. The account
    /// that downloaded it, until another has watched it here (`watchedBy`);
    /// records from before either was kept count as anyone's.
    func holdsCurrentAccountsWatchState(_ rec: DownloadRecord) -> Bool {
        guard let holder = rec.watchedBy ?? rec.ownerUserId else { return true }
        return holder == JellyfinClient.shared.session?.userId
    }

    /// Where one account left a download, kept while another account's
    /// state is on the record.
    struct ShelvedProgress: Codable, Hashable, Sendable {
        var positionTicks: Int64
        var played: Bool
        var progressSynced: Bool
        var unplayedPending: Bool
        var changedAt: Date?
    }

    private static let watchUserKey = "downloads.watchUser"

    /// The account the records' watch state was last made over to: who to
    /// compare with at the next sign-in, and whose the queue is when a
    /// session has gone before anyone could ask it.
    @ObservationIgnored
    private var watchUser: String? = UserDefaults.standard.string(forKey: DownloadManager.watchUserKey) {
        didSet { UserDefaults.standard.set(watchUser, forKey: Self.watchUserKey) }
    }

    private nonisolated static var shelfFile: URL {
        rootPath.appendingPathComponent("watch-shelf.json")
    }

    /// Item id → account → where that account left it. Only for accounts
    /// other than the one whose state the record holds.
    @ObservationIgnored
    private(set) var shelvedProgress: [String: [String: ShelvedProgress]] = {
        guard let data = try? Data(contentsOf: DownloadManager.shelfFile) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: ShelvedProgress]].self, from: data)) ?? [:]
    }() {
        didSet {
            guard shelvedProgress != oldValue else { return }
            _ = Self.root
            if shelvedProgress.isEmpty {
                try? FileManager.default.removeItem(at: Self.shelfFile)
            } else if let data = try? JSONEncoder().encode(shelvedProgress) {
                try? data.write(to: Self.shelfFile, options: .atomic)
            }
        }
    }

    /// Make the watch state on the downloads the signed-in account's.
    ///
    /// The files are shared by everyone on the device; where each was left
    /// is not. One set of fields on the record served every account, so the
    /// second person to watch a download picked it up where the first had
    /// stopped, wrote their own place over it, and the first account's next
    /// sync sent that to the server under the first account's name. Now a
    /// record holds one account's state at a time. When another account
    /// arrives, what is there is put on a shelf under the account it belongs
    /// to — unsent changes and all, to be sent when that account is back —
    /// and the record takes what the arriving account left there before, or
    /// nothing, which the next refresh from the server fills in.
    ///
    /// Asked at launch and whenever the session changes; one pass over the
    /// records when the account really is a different one, nothing otherwise.
    func adoptWatchState() {
        guard let user = JellyfinClient.shared.session?.userId, user != watchUser else { return }
        var shelf = shelvedProgress
        for rec in records where !holdsCurrentAccountsWatchState(rec) {
            save(Self.madeOver(rec, to: user, shelf: &shelf))
        }
        shelvedProgress = shelf
        watchUser = user
    }

    /// `rec` with its watch state swapped for `user`'s. See `adoptWatchState`.
    private static func madeOver(
        _ rec: DownloadRecord, to user: String, shelf: inout [String: [String: ShelvedProgress]]
    ) -> DownloadRecord {
        var mine = rec
        var states = shelf[rec.itemId] ?? [:]
        if let holder = rec.watchedBy ?? rec.ownerUserId {
            let worthKeeping = rec.positionTicks > 0 || rec.played || !rec.progressSynced || rec.unplayedPending
            states[holder] = worthKeeping ? ShelvedProgress(
                positionTicks: rec.positionTicks, played: rec.played, progressSynced: rec.progressSynced,
                unplayedPending: rec.unplayedPending, changedAt: rec.progressChangedAt
            ) : nil
        }
        let left = states.removeValue(forKey: user)
        shelf[rec.itemId] = states.isEmpty ? nil : states
        mine.positionTicks = left?.positionTicks ?? 0
        mine.played = left?.played ?? false
        mine.progressSynced = left?.progressSynced ?? true
        mine.unplayedPending = left?.unplayedPending ?? false
        mine.progressChangedAt = left?.changedAt
        // A sync of the other account's state still on its way marks nothing.
        mine.progressRevision += 1
        mine.watchedBy = user == rec.ownerUserId ? nil : user
        return mine
    }

    /// The record, holding the signed-in account's watch state: made over
    /// first if it holds someone else's, so that what is about to be noted
    /// is filed under the account that did it.
    private func currentAccountsRecord(for itemId: String) -> DownloadRecord? {
        adoptWatchState()
        guard let rec = record(for: itemId) else { return nil }
        guard let user = JellyfinClient.shared.session?.userId, !holdsCurrentAccountsWatchState(rec) else { return rec }
        var shelf = shelvedProgress
        let mine = Self.madeOver(rec, to: user, shelf: &shelf)
        shelvedProgress = shelf
        save(mine)
        return mine
    }

    /// Watch state the server was still owed when its download was deleted.
    /// "Delete watched" goes for exactly the records most likely to be in
    /// that state — watched on a plane, deleted before landing — and deleting
    /// them used to take the only copy of that with them.
    struct OwedProgress: Codable, Hashable, Sendable {
        var itemId: String
        var positionTicks: Int64
        var played: Bool
        var unplayedPending: Bool
        var ownerUserId: String?
        var changedAt: Date?
    }

    private static let owedKey = "downloads.owedProgress"

    private(set) var owedProgress: [OwedProgress] = {
        guard let data = UserDefaults.standard.data(forKey: DownloadManager.owedKey) else { return [] }
        return (try? JSONDecoder().decode([OwedProgress].self, from: data)) ?? []
    }() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(owedProgress), forKey: Self.owedKey) }
    }

    func settleOwed(_ itemId: String) {
        owedProgress.removeAll { $0.itemId == itemId }
    }

    /// One entry, sent: an item can be owed by more than one account, and
    /// the others' stay until they are signed in.
    func settleOwed(_ entry: OwedProgress) {
        owedProgress.removeAll { $0.itemId == entry.itemId && $0.ownerUserId == entry.ownerUserId }
    }

    /// What goes with a record being deleted: its own unsent state, under
    /// the account whose it is, and the same for every account with unsent
    /// state on the shelf.
    /// `keepOwedProgress`, for a record already deleted whose closing report
    /// did not reach the server after all.
    func owe(_ rec: DownloadRecord) {
        guard record(for: rec.itemId) == nil else { return }
        keepOwedProgress(of: rec)
    }

    private func keepOwedProgress(of rec: DownloadRecord) {
        var owing: [OwedProgress] = []
        if !rec.progressSynced {
            owing.append(OwedProgress(
                itemId: rec.itemId, positionTicks: rec.positionTicks, played: rec.played,
                unplayedPending: rec.unplayedPending, ownerUserId: rec.watchedBy ?? rec.ownerUserId,
                changedAt: rec.progressChangedAt
            ))
        }
        if let states = shelvedProgress[rec.itemId] {
            for (user, state) in states where !state.progressSynced {
                owing.append(OwedProgress(
                    itemId: rec.itemId, positionTicks: state.positionTicks, played: state.played,
                    unplayedPending: state.unplayedPending, ownerUserId: user, changedAt: state.changedAt
                ))
            }
            shelvedProgress[rec.itemId] = nil
        }
        for entry in owing {
            settleOwed(entry)
            owedProgress.append(entry)
        }
    }

    /// Overwrite local watch state with the server's, without marking it dirty —
    /// this is the server telling us, not us telling the server. Records with
    /// unsynced local changes are left alone: those are newer.
    func applyServerState(itemId: String, positionTicks: Int64, played: Bool, playedAt: Date? = nil) {
        guard var rec = record(for: itemId), rec.progressSynced, holdsCurrentAccountsWatchState(rec) else { return }
        if let playedAt { serverPlayedAt[itemId] = playedAt }
        guard rec.positionTicks != positionTicks || rec.played != played else { return }
        rec.positionTicks = positionTicks
        rec.played = played
        save(rec)
    }

    /// Where a download started from a page resumes: where the record says,
    /// unless the page's item shows the title was played somewhere else
    /// since, and then where that left it.
    ///
    /// The record is brought up to date from the server at launch, on coming
    /// back to the app and when the Downloads page opens. Between those, an
    /// episode watched on to forty minutes on the television still opened
    /// here at the ten the record held, though the page it was started from
    /// had just drawn the forty.
    ///
    /// By the server's last-played date, since the item in hand may itself
    /// be the library copy, hours old: it wins only when that date is later
    /// than anything the record already knows, the last change made here
    /// and the last state taken from the server.
    func resumeSeconds(of record: DownloadRecord, asShownBy item: BaseItem) -> Double {
        guard !JellyfinClient.shared.isOffline, holdsCurrentAccountsWatchState(record),
              var rec = self.record(for: record.itemId),
              let played = Format.parseDate(item.userData.LastPlayedDate) else { return record.resumeSeconds }
        let known = max(rec.progressChangedAt ?? .distantPast, serverPlayedAt[rec.itemId] ?? .distantPast)
        guard played.timeIntervalSince(known) > BookProgress.clockSlack else { return rec.resumeSeconds }
        serverPlayedAt[rec.itemId] = played
        let data = item.userData
        guard rec.positionTicks != data.positionTicks || rec.played != data.played || !rec.progressSynced else {
            return rec.resumeSeconds
        }
        rec.positionTicks = data.positionTicks
        rec.played = data.played
        rec.unplayedPending = false
        rec.progressSynced = true
        rec.progressRevision += 1
        save(rec)
        return rec.resumeSeconds
    }

    /// The server's state taken over unsent local state, because the server's
    /// is newer: played somewhere else since this was last touched here.
    func takeServerState(itemId: String, positionTicks: Int64, played: Bool, revision: Int) {
        guard var rec = record(for: itemId), rec.progressRevision == revision else { return }
        rec.positionTicks = positionTicks
        rec.played = played
        rec.unplayedPending = false
        rec.progressSynced = true
        save(rec)
    }

    func setPlayed(_ itemId: String, played: Bool) {
        guard var rec = currentAccountsRecord(for: itemId) else { return }
        // Un-watching is something the server has to be told in so many
        // words; see `OfflineProgress.sync`.
        rec.unplayedPending = !played
        rec.played = played
        // Un-watched starts over too. Watched to the end, the position was
        // the full length, and the sync's stopped report at 100% had the
        // server mark it watched again straight after being told it wasn't.
        rec.positionTicks = 0
        rec.progressSynced = false
        rec.progressRevision += 1
        rec.progressChangedAt = Date()
        save(rec)
    }

    /// Transfers still to finish: those running and those waiting. The
    /// waiting ones have no record until they start, so a count of records
    /// said 2 for a season of twelve. Another account's (`isHeld`) are
    /// counted, as the Downloads page counts them under Up Next.
    var transfersToFinish: Int { tally.running.count + queue.count + betweenQueueAndTransfer }

    /// Items being looked up: out of the queue, with no transfer yet, so
    /// neither of the other two counts has them and the total dipped by one
    /// each time a download began. Not one that was called off meanwhile,
    /// nor one put back in the queue to wait (a change of account), which is
    /// counted there.
    private var betweenQueueAndTransfer: Int {
        guard !resolving.isEmpty else { return 0 }
        return resolving.subtracting(cancelledResolves).filter { itemId in
            record(for: itemId)?.status != .downloading && !queue.contains { $0.itemId == itemId }
        }.count
    }

    var totalBytesOnDisk: Int64 { tally.completeBytes + tally.partialBytes }

    /// What the Downloads page counts, counted once per change to the records
    /// rather than once per mention per redraw: with a music library on the
    /// device every one of these was a pass over thousands of records, and the
    /// page asked for a dozen of them each time a song finished.
    struct Tally {
        var running: [DownloadRecord] = []
        var failed: [DownloadRecord] = []
        /// Finished, with parts missing that a second download may have.
        var faulty: [DownloadRecord] = []
        var completeCount = 0
        var completeBytes: Int64 = 0
        /// What unfinished transfers already hold: a package or part of a file
        /// kept to carry on from. Freed by Delete All like the rest, and left
        /// out of the total that said how much it would free.
        var partialBytes: Int64 = 0
        /// Finished films and episodes that have been watched. Not songs or
        /// books: one that has been played is not one that is finished with.
        var watched: [DownloadRecord] = []
        var unsynced = 0
        /// Finished songs and audiobooks. The Downloads page has a door for
        /// each rather than a tile per record, and needs to know whether
        /// there is anything behind it.
        var songs = 0
        var books = 0
    }

    /// Finished downloads on their last step — being checked or fixed, or
    /// found wanting and waiting to be made again — in the records' order.
    var finishingRecords: [DownloadRecord] {
        let steps = finishingSteps
        let waiting = tally.faulty
        guard !steps.isEmpty || !waiting.isEmpty else { return [] }
        let ids = Set(steps.keys).union(waiting.map(\.itemId))
        return ids.compactMap { record(for: $0) }
            .filter { $0.status == .complete }
            .sorted { $0.createdAt < $1.createdAt }
    }

    var tally: Tally {
        // Read first, so whoever asks is told when the records change.
        let records = records
        if let kept = keptTally, kept.revision == recordsRevision { return kept.tally }
        var t = Tally()
        for record in records {
            if !record.progressSynced { t.unsynced += 1 }
            if record.status != .complete { t.partialBytes += record.receivedBytes }
            switch record.status {
            case .downloading: t.running.append(record)
            case .error: t.failed.append(record)
            case .complete:
                t.completeCount += 1
                if record.fault != nil { t.faulty.append(record) }
                t.completeBytes += max(record.receivedBytes, record.totalBytes)
                if record.played, !record.isAudio { t.watched.append(record) }
                if record.type == "Audio" { t.songs += 1 }
                if record.type == "AudioBook" { t.books += 1 }
            default: break
            }
        }
        // The records are newest first; the transfers read in the order they
        // were started, which is the order they were asked for. Newest first,
        // three episodes queued 1, 2, 3 were listed as downloading 3, 2, 1.
        t.running.reverse()
        keptTally = (recordsRevision, t)
        return t
    }

    @ObservationIgnored private var keptTally: (revision: Int, tally: Tally)?
}

// MARK: - URLSession delegate

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let id = DownloadTaskKey(session, downloadTask)
        guard Self.progressHopDue(id) else { return }
        let described = downloadTask.taskDescription
        let source = downloadTask.originalRequest?.url?.absoluteString
        let offCellular = downloadTask.currentRequest?.allowsCellularAccess == false
        Task { @MainActor in
            guard let itemId = self.itemId(forTask: id, description: described, url: source) else { return }
            // What a task from before this run says of itself (`keepOffCellular`).
            if offCellular { self.wifiOnlyTasks.insert(id) }
            // Adopting a transfer this run of the app didn't start also means
            // claiming its slot, so the pump doesn't run a second one alongside
            // it and blow past the concurrency the user asked for.
            self.claimSlot(itemId)
            self.noteTransfer(
                itemId: itemId,
                received: totalBytesWritten,
                expected: totalBytesExpectedToWrite
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let id = DownloadTaskKey(session, downloadTask)
        let described = downloadTask.taskDescription
        let source = downloadTask.originalRequest?.url?.absoluteString
        let http = downloadTask.response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let stated = http.flatMap(Self.statedSize)
        let signedAs = downloadTask.originalRequest?.value(forHTTPHeaderField: "Authorization")
        // The temporary file is gone as soon as this returns, so it has to be
        // moved here rather than after a hop onto the main actor.
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try? FileManager.default.moveItem(at: location, to: staged)

        Task { @MainActor in
            guard let itemId = self.itemId(forTask: id, description: described, url: source),
                  var rec = self.record(for: itemId)
            else {
                try? FileManager.default.removeItem(at: staged)
                self.noteCompleted(id)
                return
            }
            // The task is over here; its "complete" callback carries no
            // error and is not acted on, so this is where it is marked.
            self.noteCompleted(id)
            // An older task for an item that has started again on a new one;
            // see the same check in `didCompleteWithError`. Taken as the
            // item's own, it freed the running task's slot.
            if self.tasks.values.contains(itemId) {
                try? FileManager.default.removeItem(at: staged)
                return
            }
            self.retryingAfterCancel[itemId] = nil
            self.active.remove(itemId)
            self.forgetProgressThrottle(itemId)
            defer { self.pump() }

            guard (200..<300).contains(status) else {
                try? FileManager.default.removeItem(at: staged)
                // A server that is up but not well — a gateway timing out, a
                // reverse proxy between restarts — is worth asking again. One
                // that says no is not.
                if status >= 500 {
                    self.scheduleAutomaticRetry(itemId, reason: "Server answered \(status)", countsAsAttempt: true)
                    return
                }
                // Carried on from resume data under a sign-in that has been
                // replaced since (the account signed in again). Its request
                // is the old one; started over under the present sign-in, at
                // once and in its own place, and not a try: counted, the
                // wait let what was behind it take its slot. What starts
                // next carries the present sign-in, so this can't go round.
                if status == 401, let signedAs, let url = source.flatMap(URL.init(string:)),
                   let present = JellyfinClient.shared.authHeaders(for: url)["Authorization"], present != signedAs {
                    _ = Self.takeResumeData(for: itemId)
                    self.scheduleAutomaticRetry(
                        itemId, reason: "Server answered \(status)", countsAsAttempt: false, after: 0)
                    return
                }
                // Not found, timed out, too many at once: on a first go these
                // are as often the server catching up as a real refusal, and
                // the retry by hand that fixed them costs nothing to make here.
                //
                // 401 and 403 too: a token renewed since the transfer began
                // is put on afresh by the next start. And 416, resume data
                // the server no longer agrees with.
                if [401, 403, 404, 408, 416, 429].contains(status), rec.autoRetries == 0 {
                    // Resume data carries the old request, header and all,
                    // so these three can only be got past by starting over.
                    if [401, 403, 416].contains(status) { _ = Self.takeResumeData(for: itemId) }
                    self.scheduleAutomaticRetry(itemId, reason: "Server answered \(status)", countsAsAttempt: true)
                    return
                }
                rec.status = .error
                rec.errorMessage = "Server answered \(status)"
                // Refused: a Retry asks about the item again.
                rec.askAfresh = true
                self.save(rec)
                return
            }

            // A record restored from a run that never got as far as naming the
            // file still has somewhere to put it.
            if rec.fileName.isEmpty {
                rec.fileName = JellyfinClient.safeFileName(rec.name.isEmpty ? itemId : rec.name) + ".mp4"
            }
            let destination = Self.folder(for: itemId).appendingPathComponent(rec.fileName)
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.moveItem(at: staged, to: destination)
                var noBackup = URLResourceValues()
                // Media is re-downloadable; backing it up would blow out iCloud.
                noBackup.isExcludedFromBackup = true
                var mutable = destination
                try? mutable.setResourceValues(noBackup)
                let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? nil
                rec.receivedBytes = size ?? rec.receivedBytes
                rec.totalBytes = size ?? rec.totalBytes
                rec.errorMessage = nil
                // Deliberately not `.complete` yet — see `verifyAndComplete`.
                self.save(rec)
                self.finishing.insert(itemId)
                Task { await self.settle(itemId) { await self.verifyAndComplete(itemId, at: destination, stated: stated) } }
                return
            } catch {
                rec.status = .error
                rec.errorMessage = error.localizedDescription
            }
            self.save(rec)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        // The task is over; its entry in the progress throttle goes with it.
        let finished = DownloadTaskKey(session, task)
        Self.progressHops.withLock { $0[finished] = nil }
        // A stream download reports its success here and nowhere else — there is
        // no "finished downloading to" for the whole asset, only for the bundle
        // it was written into. A file download reports success elsewhere and
        // only reaches this with something to say.
        let isStream = task is AVAssetDownloadTask
        guard error != nil || isStream else { return }
        let id = DownloadTaskKey(session, task)
        let described = task.taskDescription
        // Never ask a stream download what it was asked for: reading
        // `originalRequest` on an AVAssetDownloadTask raises an Objective-C
        // exception rather than returning nil, and an exception through a
        // delegate callback takes the app with it. Those tasks carry the item
        // id on `taskDescription` anyway, which is what this is a fallback for.
        let source = isStream ? nil : task.originalRequest?.url?.absoluteString
        let failure = error.map(Self.classify)
        let received = task.countOfBytesReceived
        // A file download that stopped hands over the means to carry on from
        // where it was, and it hands it over here and nowhere else.
        let resumeData = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor in
            let resumedHere = self.resumedHere.remove(id) != nil
            guard let itemId = self.itemId(forTask: id, description: described, url: source) else {
                // The last word from a task cancelled on purpose; nothing
                // more will come from it.
                self.noteCompleted(id)
                return
            }
            self.noteCompleted(id)
            // A task that has already been replaced. After a relaunch the old
            // one's cancel can turn up once the item has started again on a
            // new task; handled as the item's own, it took the item out of the
            // running set and wrote it off under the transfer that was going.
            if self.tasks.values.contains(itemId) {
                Self.log.notice("\(itemId, privacy: .public): late word from a replaced task, ignored")
                return
            }
            if let resumeData { Self.keepResumeData(resumeData, for: itemId) }
            // A reconnect (see `checkHearing`) carries straight on with a new
            // task on the same package. Through the queue it was a row that
            // left Downloading for "Up next · Reconnecting" and came back two
            // seconds later; it stays where it is, with its counts.
            if failure != nil, self.retryingAfterCancel[itemId] == Self.reconnectReason {
                self.retryingAfterCancel[itemId] = nil
                if !self.isPaused, var rec = self.record(for: itemId), rec.status == .downloading,
                   rec.transport == .hls, let url = URL(string: rec.sourceURL),
                   JellyfinClient.shared.isSessionOrigin(url) {
                    rec = self.live(rec)
                    self.save(rec)
                    self.activityAt[itemId] = Date()
                    self.startStream(rec, url: url, resuming: true)
                    return
                }
                // Anything else — paused meanwhile, signed out — takes the
                // ordinary way back through the queue.
                self.retryingAfterCancel[itemId] = Self.reconnectReason
            }
            self.active.remove(itemId)
            self.forgetProgressThrottle(itemId)
            defer { self.pump() }

            guard let failure else {
                // A pause, stall or yield cancel that lost the race to the
                // finish. Left in place, the next run of this item was taken
                // for one already being cancelled: a pause passed it over.
                self.retryingAfterCancel[itemId] = nil
                await self.settle(itemId) { await self.finishStream(itemId) }
                return
            }
            guard let rec = self.record(for: itemId), rec.status != .complete else { return }
            Self.log.error(
                "\(itemId, privacy: .public) stopped after \(received) bytes: \(failure.detail, privacy: .private)"
            )

            // The stall sweep's own cancel, coming back round — or a pause's,
            // which is nobody's failure and is not counted as one.
            if let reason = self.retryingAfterCancel.removeValue(forKey: itemId) {
                // A stall sweep's cancel says the package didn't grow in three
                // minutes in front. On the phone (2026-10-27) an episode's
                // segment requests were dropped twenty seconds in, over and
                // over, while the episodes either side of it came down; every
                // go resumed the same package under the same play session and
                // got the same. Cancelled and queued again by hand — a new
                // record, a new session — it came down first time. Nothing
                // fetched at all, there is nothing to keep, so the next go
                // starts clean at once; a resume over something fetched gets
                // the same two strikes as the transient case below.
                if reason == Self.stalledReason, isStream, rec.transport == .hls {
                    let fetchedNothing = rec.receivedBytes == 0 && (self.measuredStreamBytes[itemId] ?? 0) == 0
                    if fetchedNothing {
                        self.startOverClean(itemId)
                    } else if resumedHere {
                        self.emptyResumes[itemId, default: 0] += 1
                        if self.emptyResumes[itemId, default: 0] >= 2 { self.startOverClean(itemId) }
                    }
                }
                self.scheduleAutomaticRetry(itemId, reason: reason, countsAsAttempt: ![Self.pausedReason, Self.yieldedReason, Self.reconnectReason, Self.wifiOnlyReason].contains(reason))
                return
            }

            switch failure.kind {
            case .cancelled where rec.status == .canceled:
                // Cancelled from the app, and the app was gone before the
                // task's cancel came back: `retiredTasks` didn't survive to
                // catch it. Still the person's cancel.
                break
            case .cancelled where !failure.fromSystemControls:
                // Not the app's own cancel — those are retired and never get
                // here — and not the system's stop button. What is left is iOS
                // cancelling the transfer itself, as it does to every one when
                // the app is swiped away. Taken as a cancel, each was written
                // off where it stood: missing from every list, and after a
                // few relaunches nothing was left of a whole batch. Picked
                // back up instead, like any other interruption.
                self.scheduleAutomaticRetry(
                    itemId, reason: "Interrupted — picking it back up", countsAsAttempt: false,
                    after: self.interruptionDelay(itemId, bytes: max(rec.receivedBytes, self.measuredStreamBytes[itemId] ?? 0))
                )
            case .cancelled:
                // The system's stop button means stop: left alone, the pump
                // would start the next in the queue and put the activity
                // straight back. Paused rather than cleared, so what was
                // waiting is still there to resume from the Downloads page —
                // this one too, in Up next with what it had fetched. Marked
                // cancelled, Resume never brought it back, and the next launch
                // threw its package away.
                self.setPaused(true)
                self.scheduleAutomaticRetry(itemId, reason: Self.pausedReason, countsAsAttempt: false)
            case .permanent:
                // Jellyfin starts encoding when the first request comes in,
                // and can answer it with a 404 before there's anything to
                // send — which AVFoundation reports as "not found on this
                // server". A retry by hand always worked, so one goes by
                // itself; a second "not found" is believed.
                if isStream, received == 0, failure.notFound, rec.autoRetries == 0 {
                    self.scheduleAutomaticRetry(itemId, reason: "The server wasn't ready", countsAsAttempt: true)
                    return
                }
                var broken = rec
                broken.status = .error
                broken.errorMessage = failure.summary
                if failure.refused { broken.askAfresh = true }
                self.save(broken)
            case .transient:
                // A resumed stream that fetched nothing at all before it
                // failed, on a network that is up, is a package the server
                // won't honour any more; the next go starts clean.
                //
                // Only a resume this process started. A task carried over
                // from before a relaunch reports nothing received to the new
                // process whatever it fetched, and the interruption the app's
                // exit caused arrives just after launch — before the package
                // has been measured — so that one looked exactly like this,
                // and a transfer the system had stopped at half way was
                // thrown away and begun again from nothing.
                //
                // And only the second time running. Once is as likely a server
                // still starting up behind a proxy that answers 502 meanwhile,
                // and a download at 80% was thrown away for it.
                if isStream, resumedHere, received == 0, (self.measuredStreamBytes[itemId] ?? 0) == 0,
                   rec.hlsPath != nil || rec.partialPath != nil, self.hasDownloadRoute, !failure.isConnectivity {
                    self.emptyResumes[itemId, default: 0] += 1
                    if self.emptyResumes[itemId, default: 0] >= 2 { self.startOverClean(itemId) }
                } else {
                    self.emptyResumes[itemId] = nil
                }
                self.scheduleAutomaticRetry(
                    itemId, reason: failure.summary,
                    countsAsAttempt: !failure.isConnectivity || self.hasDownloadRoute
                )
            }
        }
    }

    /// What a failed transfer's error amounts to.
    struct Failure: Sendable {
        enum Kind: Sendable { case cancelled, transient, permanent }
        var kind: Kind
        /// The network itself went away, as against the server or the file.
        var isConnectivity: Bool
        /// For the row.
        var summary: String
        /// For the log: every layer of the error, with its codes.
        var detail: String
        /// The server said there was nothing at the address. Permanent in
        /// the end, but on a stream's first request it is usually a transcode
        /// that hasn't written its first segment yet.
        var notFound: Bool = false
        /// Stopped from the system's Live Activity rather than from the app.
        var fromSystemControls: Bool = false
        /// The server turned the address down, as against this device
        /// having nowhere to put the file: asked again as it stands it is
        /// turned down again, so a Retry asks about the item afresh.
        var refused: Bool = false
    }

    /// Sort an error into "someone stopped it", "worth another go" and
    /// "no point". The chain of underlying errors is walked because the one
    /// AVFoundation hands over for a stream says nothing — "The operation
    /// could not be completed" — and the URL error underneath it says
    /// everything. Anything not recognised is treated as worth another go: a
    /// retry is cheap, a download stopped on a hunch is not, and the attempt
    /// limit stops it from going on forever.
    nonisolated static func classify(_ error: any Error) -> Failure {
        var layers: [NSError] = []
        var current: NSError? = error as NSError
        while let e = current, layers.count < 6 {
            layers.append(e)
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        let detail = layers.map { "\($0.domain) \($0.code): \($0.localizedDescription)" }.joined(separator: " ← ")
        let urlErrors = layers.filter { $0.domain == NSURLErrorDomain }.map { URLError.Code(rawValue: $0.code) }

        // The system's own Live Activity for stream downloads has a cancel
        // button, and what it hands back is Cocoa's user-cancelled rather
        // than URLError's: without this it read as a hiccup and every
        // download the person had just cancelled was started again.
        let systemCancel = layers.contains { $0.domain == NSCocoaErrorDomain && $0.code == NSUserCancelledError }
        if urlErrors.contains(.cancelled) || systemCancel {
            return Failure(
                kind: .cancelled, isConnectivity: false, summary: "Cancelled", detail: detail,
                fromSystemControls: systemCancel
            )
        }
        let connectivity: Set<URLError.Code> = [
            .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
            .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed,
            .callIsActive, .backgroundSessionWasDisconnected, .secureConnectionFailed,
        ]
        if let hit = urlErrors.first(where: connectivity.contains) {
            let words: String = switch hit {
            case .timedOut: "The server stopped answering"
            case .dataNotAllowed, .internationalRoamingOff: "Cellular data isn't allowed"
            default: "The connection was lost"
            }
            return Failure(kind: .transient, isConnectivity: true, summary: words, detail: detail)
        }
        let permanent: Set<URLError.Code> = [
            .userAuthenticationRequired, .badURL, .unsupportedURL, .fileDoesNotExist,
            .cannotCreateFile, .cannotWriteToFile, .noPermissionsToReadFile, .cannotOpenFile,
        ]
        if urlErrors.contains(where: permanent.contains) {
            let server: Set<URLError.Code> = [.userAuthenticationRequired, .badURL, .unsupportedURL, .fileDoesNotExist]
            return Failure(
                kind: .permanent, isConnectivity: false, summary: error.localizedDescription, detail: detail,
                notFound: urlErrors.contains(.fileDoesNotExist),
                refused: urlErrors.contains(where: server.contains)
            )
        }
        // AVFoundation says it in its own words for a stream, which read as a
        // hiccup and was retried five times over eight minutes.
        if layers.contains(where: {
            ($0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError)
                || ($0.domain == AVFoundationErrorDomain && $0.code == AVError.Code.diskFull.rawValue)
        }) {
            return Failure(kind: .permanent, isConnectivity: false, summary: "This device is out of space", detail: detail)
        }
        // Everything else — AVFoundation's own codes included, which do not
        // say whether the server refused or the link dropped — gets its goes
        // and then stops.
        let innermost = layers.last?.localizedDescription ?? error.localizedDescription
        return Failure(kind: .transient, isConnectivity: false, summary: innermost, detail: detail)
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let identifier = session.configuration.identifier ?? ""
        Task { @MainActor in
            self.eventsWaitingOnFinish.append(identifier)
            if self.finishing.isEmpty, self.fetchingSidecars == 0 { self.releaseBackgroundEvents() }
        }
    }
}

// MARK: - Artwork kept beside the media

/// The pictures a downloaded item is drawn with, saved next to it.
///
/// Every artwork address on a `DownloadRecord` is one of the server's, which is
/// fine while there is a server and exactly wrong the moment there isn't.
/// Left as they were, opening Downloads away from home put every tile through
/// `RemoteImage`'s retry passes against a host that cannot answer — three
/// attempts each, and on a network that is up but has no route out each attempt
/// waits the whole request timeout before failing. A screen of episodes took
/// the better part of a minute to draw pictures whose video was already on the
/// device.
enum DownloadArtwork {
    /// The three levels a downloads screen draws: the episode's own still, its
    /// season's poster, its series'. Named on disk rather than numbered so a
    /// folder can be read by a human.
    enum Kind: String {
        case primary, season, series
        var fileName: String { "art-\(rawValue)" }
    }

    static func file(itemId: String, kind: Kind) -> URL {
        DownloadManager.folderPath(for: itemId).appendingPathComponent(kind.fileName)
    }

    /// What to actually ask for: the copy on this device where there is one,
    /// the server's address where there isn't. A record written before this
    /// existed, or one whose picture the server never had, still points at the
    /// network — and still works, whenever the network is there.
    ///
    /// Read from inside view bodies, several times per row and again on every
    /// redraw, so whether the file is there is asked of the disk once per
    /// picture and remembered; `cache` and `forget` keep the answer true.
    static func resolve(itemId: String, kind: Kind, remote: String?) -> String? {
        let local = file(itemId: itemId, kind: kind)
        let key = "\(itemId)/\(kind.rawValue)"
        let present: Bool
        if let known = presence.withLock({ $0[key] }) {
            present = known
        } else {
            present = FileManager.default.fileExists(atPath: local.path)
            presence.withLock { $0[key] = present }
        }
        return present ? local.absoluteString : remote
    }

    /// Whether each picture is on disk, by "itemId/kind", as far as it has
    /// been asked.
    private static let presence = OSAllocatedUnfairLock(initialState: [String: Bool]())

    /// What names the picture in one of the server's addresses: the item and
    /// the image tag, with the host left out. Two addresses with the same key
    /// are the same picture even when the server is reached by a different
    /// name than it was at download time, which is not a reason to fetch
    /// every cover again. A season poster carries no tag (see
    /// `Artwork.seasonPoster`), so a change to one goes unnoticed here.
    static func key(_ remote: String?) -> String? {
        guard let remote, let parts = URLComponents(string: remote) else { return nil }
        let tag = parts.queryItems?.first { $0.name == "tag" }?.value ?? ""
        return "\(parts.path)#\(tag)"
    }

    /// The server has a different picture now: drop the copy here and the
    /// memory of there having been none, and fetch what it has.
    static func replace(_ record: DownloadRecord, kinds: [Kind]) async {
        for kind in kinds {
            let local = file(itemId: record.itemId, kind: kind)
            try? FileManager.default.removeItem(at: local)
            try? FileManager.default.removeItem(at: absentMarker(itemId: record.itemId, kind: kind))
            presence.withLock { $0["\(record.itemId)/\(kind.rawValue)"] = nil }
            // Already decoded at the old address — which is this same file.
            await ImageLoader.shared.forget(local)
        }
        await cache(record)
    }

    /// The item's folder is gone.
    static func forget(itemId: String) {
        presence.withLock { known in
            for kind in [Kind.primary, .season, .series] { known["\(itemId)/\(kind.rawValue)"] = nil }
        }
    }

    /// How long a picture the server said it didn't have is left alone before
    /// it is asked for again.
    private static let absentFor: TimeInterval = 7 * 24 * 3600

    private static func absentMarker(itemId: String, kind: Kind) -> URL {
        DownloadManager.folderPath(for: itemId).appendingPathComponent(kind.fileName + ".missing")
    }

    /// Recently told there is no such picture.
    private static func knownAbsent(itemId: String, kind: Kind) -> Bool {
        let marker = absentMarker(itemId: itemId, kind: kind)
        guard let written = (try? FileManager.default.attributesOfItem(atPath: marker.path))?[.modificationDate] as? Date
        else { return false }
        return Date().timeIntervalSince(written) < absentFor
    }

    private static func markAbsent(itemId: String, kind: Kind) {
        try? Data().write(to: absentMarker(itemId: itemId, kind: kind), options: .atomic)
    }

    /// Fetch and keep whichever of the three this record names. Idempotent:
    /// anything already on disk is left alone, so this can be called on every
    /// launch and on every download without re-fetching a thing.
    @discardableResult
    static func cache(_ record: DownloadRecord) async -> Bool {
        // Deleted while this was on its way: writing a picture would bring
        // the folder back with nothing in it that lists it, for good.
        let folder = DownloadManager.folderPath(for: record.itemId)
        guard FileManager.default.fileExists(atPath: folder.path) else { return true }
        let wanted: [(Kind, String?)] = [
            (.primary, record.imageURL),
            (.season, record.seasonImageURL),
            (.series, record.seriesImageURL),
        ]
        for (kind, remote) in wanted {
            guard let remote, let url = URL(string: remote), !url.isFileURL else { continue }
            let destination = file(itemId: record.itemId, kind: kind)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            // A picture the server answered "no" for — a show with no season
            // posters is the usual one — was asked for again on every launch,
            // for every such download, for good. It is left alone for a week
            // now. Only an answer counts: a request that got none is no
            // evidence and is tried again next time, as before.
            guard !knownAbsent(itemId: record.itemId, kind: kind) else { continue }
            // The same picture already fetched for another download — every
            // song of an album shares its cover — is copied rather than asked
            // for again. A copy on the same volume is a clone, taking no room.
            let pictureKey = key(remote)
            if let pictureKey, let earlier = fetched.withLock({ $0[pictureKey] }),
               FileManager.default.fileExists(atPath: earlier.path),
               (try? FileManager.default.copyItem(at: earlier, to: destination)) != nil {
                presence.withLock { $0["\(record.itemId)/\(kind.rawValue)"] = nil }
                continue
            }
            guard let (data, response) = try? await NetworkPrivacy.session.data(
                for: ImageLoader.imageRequest(url)
            ) else { return false }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                // A server that is struggling is not a server without the
                // picture.
                if http.statusCode < 500, http.statusCode != 429 { markAbsent(itemId: record.itemId, kind: kind) }
                continue
            }
            // Decoded before it is kept: a 200 carrying an error page is a file
            // that would sit on disk for good, standing in front of the address
            // that would have worked.
            guard !data.isEmpty, PlatformImage(data: data) != nil else {
                markAbsent(itemId: record.itemId, kind: kind)
                continue
            }
            guard FileManager.default.fileExists(atPath: folder.path),
                  (try? data.write(to: destination, options: .atomic)) != nil else { continue }
            presence.withLock { $0["\(record.itemId)/\(kind.rawValue)"] = nil }
            if let pictureKey { fetched.withLock { $0[pictureKey] = destination } }
            var excluded = destination
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
        }
        return true
    }

    /// Where each picture fetched in this run was put, by `key`, for the next
    /// download that names the same one.
    private static let fetched = OSAllocatedUnfairLock(initialState: [String: URL]())
}

extension DownloadRecord {
    /// The three addresses again, each resolved against this device first.
    /// Everything that draws a download reads these rather than the stored
    /// fields — see `DownloadArtwork`.
    var artURL: String? { DownloadArtwork.resolve(itemId: itemId, kind: .primary, remote: imageURL) }
    var seasonArtURL: String? {
        DownloadArtwork.resolve(itemId: itemId, kind: .season, remote: seasonImageURL)
    }
    var seriesArtURL: String? {
        DownloadArtwork.resolve(itemId: itemId, kind: .series, remote: seriesImageURL)
    }
}

// MARK: - Stream downloads

extension DownloadManager: AVAssetDownloadDelegate {
    /// Where the finished stream was put. AVFoundation chooses the location and
    /// this is the only time it says so, so it goes on the record here — as a
    /// path relative to the app's home directory, because the absolute one is
    /// not the same after the next launch.
    nonisolated func urlSession(
        _ session: URLSession,
        assetDownloadTask: AVAssetDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let id = DownloadTaskKey(session, assetDownloadTask)
        let described = assetDownloadTask.taskDescription
        let path = Self.homeRelativePath(location)
        // Written before this returns rather than from a task hopped onto the
        // main actor. A queued hop was harmful: the completion callback that
        // follows this one hops the same way, and if its hop landed first the
        // finish found no path on the record and reported the download as
        // having "nowhere to put it", with the whole package sitting on disk.
        Self.onMainNow {
            // A download cancelled on purpose still owns its package while
            // nothing else has started under its item — that is what a
            // Retry resumes from.
            var retiredOwner: String?
            if self.abandonedTasks.contains(id) {
                // Thrown away while it was being written: the package goes
                // with it, whatever is running under the item now.
                Self.discard(location)
                return
            }
            if self.retiredTasks.contains(id), let described, !self.tasks.values.contains(described) {
                retiredOwner = described
            }
            guard let itemId = self.itemId(forTask: id, description: described, url: nil) ?? retiredOwner,
                  var rec = self.record(for: itemId)
            else {
                // Nothing will ever point at this package: its download was
                // deleted, or replaced by a new transfer, while AVFoundation
                // was still writing it — mid-transfer the record had no path
                // to it for `delete` to remove. It goes now rather than
                // sitting on disk for good, unless the record names it (a
                // resume of this same package).
                if let described, self.record(for: described)?.hlsPath == path { return }
                Self.discard(location)
                return
            }
            // Already whole without it: the copy put back while this one was
            // being stopped (`putBackKept`).
            if rec.status == .complete, rec.hlsPath != path {
                // Unless it is only put off, and this is what it carries on
                // from.
                if rec.remadePath == path { return }
                if rec.remadePath == nil, self.awaitingPackage.remove(itemId) != nil {
                    rec.remadePath = path
                    self.save(rec)
                    return
                }
                Self.discard(location)
                return
            }
            if let old = rec.hlsPath, old != path {
                Self.discard(Self.hlsURL(forRelativePath: old))
            }
            rec.hlsPath = path
            self.save(rec)
        }
    }

    /// Where a stream is about to be written, as its transfer starts — iOS 18
    /// and macOS 14 on. Kept as `partialPath`, apart from `hlsPath`, which
    /// stays what it has always been: where an attempt *ended*. This is only
    /// so the bytes can be measured while it runs, and so a force-quit
    /// mid-transfer still leaves a package to resume from.
    @available(iOS 18.0, macOS 14.0, *)
    nonisolated func urlSession(
        _ session: URLSession,
        assetDownloadTask: AVAssetDownloadTask,
        willDownloadTo location: URL
    ) {
        let id = DownloadTaskKey(session, assetDownloadTask)
        let described = assetDownloadTask.taskDescription
        let path = Self.homeRelativePath(location)
        // Before this returns, for the same reason as `didFinishDownloadingTo`.
        Self.onMainNow {
            guard let itemId = self.itemId(forTask: id, description: described, url: nil),
                  var rec = self.record(for: itemId), rec.status != .complete else { return }
            if rec.partialPath != path {
                rec.partialPath = path
                self.save(rec)
            }
            self.measureStreamsSoon()
        }
    }

    /// Progress for a stream is time, not bytes: how much of the running time
    /// there are segments for. It is exact — no estimate, and nothing to
    /// overshoot.
    nonisolated func urlSession(
        _ session: URLSession,
        assetDownloadTask: AVAssetDownloadTask,
        didLoad timeRange: CMTimeRange,
        totalTimeRangesLoaded loadedTimeRanges: [NSValue],
        timeRangeExpectedToLoad: CMTimeRange
    ) {
        let expected = timeRangeExpectedToLoad.duration.seconds
        guard expected > 0 else { return }
        let loaded = loadedTimeRanges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let id = DownloadTaskKey(session, assetDownloadTask)
        guard Self.progressHopDue(id) else { return }
        let described = assetDownloadTask.taskDescription
        // Real bytes, not a projection — the task counts what it has pulled.
        let received = assetDownloadTask.countOfBytesReceived
        Task { @MainActor in
            guard let itemId = self.itemId(forTask: id, description: described, url: nil) else { return }
            self.claimSlot(itemId)
            self.noteStreamProgress(itemId: itemId, fraction: loaded / expected, received: received)
        }
    }
}

#if DEBUG
// Unit tests only (AquariumTests/Shared/Download…Tests.swift): the few
// things a test cannot bring about from outside. Nothing here does anything
// the manager doesn't already do for itself.
extension DownloadManager {
    /// A record put in the way a transfer's start puts one in.
    func seedForTests(_ record: DownloadRecord) { save(record) }
    /// Nothing on the shelf, and no account the records were made over to
    /// but the one signed in (nobody, signed out).
    func forgetWatchStateForTests() {
        shelvedProgress = [:]
        watchUser = JellyfinClient.shared.session?.userId
    }
    /// What the path monitor would say.
    func setRouteForTests(satisfied: Bool, cellularOnly: Bool) {
        pathChanged(satisfied: satisfied, cellularOnly: cellularOnly)
    }
    /// The once-a-minute stall sweep, now.
    func sweepForTests() async { await sweepStalledTransfers() }
    /// A progress callback arriving, as the session's delegate hands it on.
    func noteTransferForTests(_ itemId: String, received: Int64, expected: Int64) {
        noteTransfer(itemId: itemId, received: received, expected: expected)
    }
    func markTranscodeForTests(_ itemId: String) { startedAsTranscode.insert(itemId) }
    /// A stream the system says has finished, as its delegate hands it on.
    func finishStreamForTests(_ itemId: String) async { await finishStream(itemId) }
    #if os(iOS)
    var hasStreamBegunForTests: Bool { hasStreamBegun }
    #endif
    func forgetSweepForTests(_ itemId: String) { lastSeenBytes[itemId] = 0 }
    func silenceForTests(_ itemId: String) -> TimeInterval {
        activityAt[itemId].map { Date().timeIntervalSince($0) } ?? .infinity
    }
    /// This attempt was picked up from a package holding what the record says.
    func pickedUpForTests(_ itemId: String) {
        guard let rec = record(for: itemId) else { return }
        pickedUpAt[itemId] = (rec.loadedFraction ?? 0, rec.receivedBytes)
    }
    /// The record's own counts are the ones to go by.
    func forgetLiveForTests(_ itemId: String) { liveProgress[itemId] = nil }
    /// Nothing heard of this transfer for so long, and its task's count
    /// already looked at once.
    func quietForTests(_ itemId: String, for seconds: TimeInterval) {
        activityAt[itemId] = Date().addingTimeInterval(-seconds)
        lastSeenBytes[itemId] = 0
    }
    /// A requeued entry's wait run out and its transfer taken up again,
    /// with nobody signed in to start it.
    func takeUpRetryForTests(_ itemId: String) { removeFromQueue(itemId) }
    /// The queue and the items kept beside it, read from disk the way the
    /// next launch reads them.
    static func savedForTests() -> (queue: [QueuedDownload], items: [String: BaseItem]) {
        (loadQueue(), loadPendingItems())
    }
}
#endif

#endif

#if os(macOS)
import AppKit

extension DownloadManager {
    /// Opens the downloads folder in Finder, making it first if nothing has
    /// been downloaded yet — Finder can't show a folder that isn't there.
    @MainActor
    static func revealInFinder() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([root])
    }
}
#endif
