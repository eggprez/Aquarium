//  Intro and credits markers for a download, kept beside it.
//
//  The skip buttons come from the server's media segments, which a streamed
//  item fetches as it opens. A download has no server to ask on a plane, so
//  its segments are fetched when the transfer finishes and kept as a small
//  file in its folder; playing it online asks again, in case a plugin has
//  analysed the episode since. A file download and an HLS one both start at
//  zero, so the server's times fit either as they are.

#if !os(tvOS)
import Foundation

enum DownloadSegments {
    static let fileName = "segments.json"

    /// The segments kept beside a download; empty when it has none.
    static func local(in folder: URL) -> [MediaSegment] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return [] }
        return (try? JSONDecoder().decode([MediaSegment].self, from: data)) ?? []
    }

    /// Ask the server and keep what it says. An empty answer never replaces
    /// segments already kept. Nothing is written once the folder has gone —
    /// the download deleted mid-fetch.
    @MainActor @discardableResult
    static func fetch(itemId: String, into folder: URL) async -> [MediaSegment] {
        // The play path: whether the item is there for this account is not
        // known here, so a "no such thing" is not noted.
        await ask(itemId: itemId, into: folder, noteNone: false).segments
    }

    /// What the server said when asked.
    enum Answer: Equatable, Sendable {
        /// Its list, empty when it has none for the item.
        case list
        /// No such thing: a server from before markers, or an item it does
        /// not have.
        case none
        /// The server in trouble (a 5xx), or no answer at all: nothing
        /// learned, and worth asking again.
        case fault
        case unreached
    }

    /// `fetch`, saying also how the server answered. That it has answered is
    /// noted beside the download (`DownloadSidecars`): with no markers there
    /// is no file to show they were ever asked for, and every catch-up asked
    /// again. A "no such thing" is noted only when `noteNone` is set, by a
    /// caller that knows the item itself is there.
    @MainActor
    static func ask(
        itemId: String, into folder: URL, countsForOffline: Bool = true, noteNone: Bool = true
    ) async -> (segments: [MediaSegment], answer: Answer) {
        let fetched: [MediaSegment]
        do {
            fetched = try await JellyfinClient.shared.mediaSegmentsFromServer(
                itemId: itemId, countsForOffline: countsForOffline)
        } catch {
            switch DownloadSidecars.failure(error) {
            case .refused: break
            case .fault: return (local(in: folder), .fault)
            case .unreached: return (local(in: folder), .unreached)
            }
            if noteNone { DownloadSidecars.noteSegmentsAsked(in: folder) }
            return (local(in: folder), .none)
        }
        guard !fetched.isEmpty else {
            DownloadSidecars.noteSegmentsAsked(in: folder)
            return (local(in: folder), .list)
        }
        guard FileManager.default.fileExists(atPath: folder.path),
              let data = try? JSONEncoder().encode(fetched) else { return (fetched, .list) }
        var url = folder.appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return (fetched, .list)
    }
}
#endif
