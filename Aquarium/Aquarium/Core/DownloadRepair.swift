//  Putting back what a downloaded stream is missing.
//
//  A transcoded download can come out with holes in it — see `StreamSeams`
//  for how: the server's encode is stopped while the download is waiting on
//  the segment being written, and the server hands that segment over as far
//  as it had got. The download carries on from the next segment and finishes
//  as if nothing had happened, a second or three short at that spot.
//  `AVAssetDownloadTask` gives no say in any of it; the segments are fetched
//  by the system, out of this process, and it takes whatever it is served.
//
//  There is a second way to a hole, and the two look alike from outside. A
//  restarted encode that copies the picture and encodes the sound — every
//  "Original quality" download the device can't open as a file — is started
//  by the server half a second past the segment's first picture, so that the
//  seek lands on the right keyframe. The picture is carried from the keyframe;
//  the sound only from the half second. Here it is the segment *after* the
//  hole that is short, at its front, and every restart leaves one. Measured
//  against a Jellyfin server: sound missing from 120.12 to 120.58 s in the
//  first segment of the new encode, and nothing missing in the ones after it.
//
//  What either leaves behind can be mended. A package keeps an index of its
//  segments (`StreamInfoBoot.xml`): for each, the file it was saved as, how
//  long that file is, and the address it came from. Asked for again, in
//  order, from an encode that nothing stops half-way, they come back whole —
//  all but the first, which is short at its front for the reason above. So
//  the asking starts one segment early, with one that is thrown away, and
//  goes on across the hole: the segment before it and the segment after.
//  Whichever is the better copy is put in place of the one there, with its
//  length corrected in the index, and the package plays straight through.
//
//  The mended spot still has a seam either side — the new segment is from a
//  different encode than its neighbours — but those are overlaps of a few
//  hundredths of a second, which the player already puts right as it passes.
//
//  Run when a stream download finishes, and once for each download made
//  before this existed, the next time its server is in reach.

import Foundation
import os

// MARK: - The package's index

/// The part of a package's index that names its segments.
enum PackageIndex {
    static let fileName = "StreamInfoBoot.xml"

    struct Entry: Equatable {
        /// Where the segment was fetched from.
        var url: URL
        /// The length the index believes the file to be.
        var length: Int
    }

    /// The index's entry for the segment saved as `name`.
    static func entry(for name: String, in index: String) -> Entry? {
        guard let tag = tag(for: name, in: index),
              let address = attribute("URL", in: index[tag]), let url = URL(string: unescaped(address)),
              let length = attribute("Len", in: index[tag]).flatMap({ Int($0) })
        else { return nil }
        return Entry(url: url, length: length)
    }

    /// The index with the segment saved as `name` given a new length; nil if
    /// it has no such segment.
    static func index(_ index: String, settingLengthOf name: String, to length: Int) -> String? {
        guard let tag = tag(for: name, in: index),
              let old = index[tag].range(of: #"Len="[0-9]+""#, options: .regularExpression)
        else { return nil }
        var changed = index
        changed.replaceSubrange(old, with: "Len=\"\(length)\"")
        return changed
    }

    /// The `<SEG … >` element whose `PATH` is `name`.
    private static func tag(for name: String, in index: String) -> Range<String.Index>? {
        guard let path = index.range(of: "PATH=\"\(name)\""),
              let open = index.range(of: "<SEG ", options: .backwards, range: index.startIndex..<path.lowerBound),
              let close = index.range(of: ">", range: path.upperBound..<index.endIndex),
              // Nothing closes between the two: the PATH is this element's own.
              index.range(of: ">", range: open.upperBound..<path.lowerBound) == nil
        else { return nil }
        return open.lowerBound..<close.upperBound
    }

    private static func attribute(_ name: String, in tag: Substring) -> String? {
        guard let start = tag.range(of: " \(name)=\""),
              let end = tag.range(of: "\"", range: start.upperBound..<tag.endIndex)
        else { return nil }
        return String(tag[start.upperBound..<end.lowerBound])
    }

    private static func unescaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - Finding and mending

extension StreamSeams {
    /// A hole between one segment's sound and the next one's.
    struct CutShort: Equatable {
        /// The segment before the hole, and where its audio runs from and to.
        var file: URL
        var start: Double
        var end: Double
        /// How much is missing after it, in seconds.
        var missing: Double
        /// The segment after the hole, and the same of it.
        var next: URL
        var nextStart: Double
        var nextEnd: Double
        /// The segment ahead of `file`, which the server is asked for first
        /// and whose copy is not used; nil at the start of the stream.
        var leadIn: URL?
    }

    /// Less than this is a frame or two at an encoder's edge, which a fresh
    /// copy of the segment would not bring back.
    static let smallestRepair = 0.1

    /// The holes in a package's sound, in playing order.
    static func cutShort(in package: URL) -> [CutShort] {
        guard let spans = audioSpans(fragmentFiles(in: package)) else { return [] }
        return cutShort(spans)
    }

    static func cutShort(_ spans: [(file: URL, span: (start: Double, end: Double)?)]) -> [CutShort] {
        var found: [CutShort] = []
        for (n, (earlier, later)) in zip(spans, spans.dropFirst()).enumerated() {
            guard let a = earlier.span, let b = later.span else { continue }
            let missing = b.start - a.end
            if (smallestRepair...largestHole).contains(missing) {
                found.append(CutShort(
                    file: earlier.file, start: a.start, end: a.end, missing: missing,
                    next: later.file, nextStart: b.start, nextEnd: b.end,
                    leadIn: n > 0 ? spans[n - 1].file : nil))
            }
        }
        return found
    }

    /// The same hole as it is now, after a segment beside it was replaced;
    /// nil once there is none.
    static func reread(_ short: CutShort) -> CutShort? {
        guard let track = track(in: short.file.deletingLastPathComponent()) else { return short }
        let spans = [short.file, short.next].map { ($0, audioSpan(ofSegment: $0, track: track)) }
        guard spans.allSatisfy({ $0.1 != nil }) else { return short }
        var now = cutShort(spans).first
        now?.leadIn = short.leadIn
        return now
    }

    private static func track(in folder: URL) -> AudioTrack? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
              let initSegment = files.first(where: { $0.pathExtension == "initfrag" }),
              let initData = try? Data(contentsOf: initSegment)
        else { return nil }
        return audioTrack(inInitSegment: initData)
    }

    /// Put a freshly fetched copy of the segment before a hole in place of the
    /// one there, if it runs on into the hole. False, and nothing changed, if
    /// the copy is no better than what is there.
    static func replace(_ short: CutShort, with data: Data) -> Bool {
        replace(short.file, with: data) { span in
            // It has to start where the short one did — a copy short at its
            // own front would only move the hole — and run on past where
            // that one stopped.
            (short.start - largestOverlap...short.start + smallestRepair).contains(span.start)
                && span.end >= short.end + short.missing / 2
        }
    }

    /// The same for the segment after the hole, if the copy starts further
    /// back into it and gives up nothing at its end.
    static func replaceNext(_ short: CutShort, with data: Data) -> Bool {
        replace(short.next, with: data) { span in
            span.start >= short.end - largestOverlap
                && span.start <= short.nextStart - short.missing / 2
                && span.end >= short.nextEnd - smallestRepair
        }
    }

    private static func replace(_ file: URL, with data: Data, if better: ((start: Double, end: Double)) -> Bool) -> Bool {
        let folder = file.deletingLastPathComponent()
        let indexFile = folder.appendingPathComponent(PackageIndex.fileName)
        guard let track = track(in: folder),
              let index = try? String(contentsOf: indexFile, encoding: .utf8),
              let changed = PackageIndex.index(index, settingLengthOf: file.lastPathComponent, to: data.count)
        else { return false }

        // Read as a segment before it is trusted as one.
        let fresh = folder.appendingPathComponent(".mending-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fresh) }
        guard (try? data.write(to: fresh)) != nil,
              let span = audioSpan(ofSegment: fresh, track: track), better(span)
        else { return false }

        // The file, then the index. Between the two the index gives the old
        // length for a longer file, which reads as the short segment did; the
        // other order would promise bytes that are not there.
        guard (try? FileManager.default.replaceItemAt(file, withItemAt: fresh)) != nil else { return false }
        try? changed.write(to: indexFile, atomically: true, encoding: .utf8)
        return true
    }
}

// MARK: - Doing it for a download

#if !os(tvOS)
@MainActor
enum DownloadRepair {
    private static let log = Logger(subsystem: "scottai.FellyJin", category: "downloads")

    /// What was found in a download and done about it, kept beside it so it
    /// is looked over once.
    struct Note: Codable {
        var version: Int
        var mended: Int
        /// Still short: the server could not be asked, or did no better.
        var left: Int
        /// Of `left`, the ones the server did send again and whose copy was
        /// no better. Asking again gets the same answer from a fresh encode,
        /// so these are never asked for again.
        var noBetter: Int = 0
        /// How many times this download has been looked over.
        var tries: Int = 1

        /// The most times one download is looked over. Each look at a short
        /// segment is an encode on the server, started and thrown away.
        static let maxTries = 3

        /// Only a segment the server could not be asked for is worth asking
        /// for again, and only a few times.
        var worthAnotherTry: Bool { left > noBetter && tries < Self.maxTries }

        /// Nothing more to do for this download. One that was found whole, or
        /// mended, stays so; one left with a hole by an older way of mending
        /// is looked over again by the present one.
        var isSettled: Bool { left == 0 || (version == DownloadRepair.version && !worthAnotherTry) }
    }

    static let fileName = "repair.json"
    /// Bumped when the mending gets better at it. 1 only ever asked for the
    /// segment before a hole.
    nonisolated static let version = 2

    static func note(in folder: URL) -> Note? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(Note.self, from: data)
    }

    private static var busy = false

    /// Look over every finished stream download not yet looked over, one at
    /// a time. Cheap to call often: it does nothing while it is already
    /// running, while offline, or while something is playing.
    static func sweep() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            let manager = DownloadManager.shared
            for record in manager.records where record.status == .complete && record.hlsPath != nil {
                let folder = DownloadManager.folder(for: record.itemId)
                // Looked over already, unless the server could not be asked
                // last time. A segment the server sent back no better is not
                // asked for again: every ask is an encode started at that
                // spot and stopped, and the answer does not change. Asked on
                // every launch, that was two encodes thrown away each time.
                if let note = note(in: folder), note.isSettled { continue }
                guard await mend(record.itemId) != nil else { return }
            }
        }
    }

    /// Mend one download. Nil when it could not be looked at now — offline,
    /// another account's, something playing — and is worth another try.
    ///
    /// One at a time for a download: it is asked for as the download finishes
    /// and by the sweep, and the two came together — the same segments
    /// fetched twice, from two encodes side by side. The second to ask waits
    /// for the first and gets its answer.
    @discardableResult
    static func mend(_ itemId: String) async -> Note? {
        if let running = underWay[itemId] { return await running.value }
        let work = Task { await lookOver(itemId) }
        underWay[itemId] = work
        defer { underWay[itemId] = nil }
        return await work.value
    }

    private static var underWay: [String: Task<Note?, Never>] = [:]

    private static func lookOver(_ itemId: String) async -> Note? {
        let manager = DownloadManager.shared
        let client = JellyfinClient.shared
        guard let record = manager.record(for: itemId), record.status == .complete,
              let path = record.hlsPath, manager.belongsToCurrentAccount(record),
              !client.isOffline, PlayerActions.active == nil
        else { return nil }
        let package = DownloadManager.hlsURL(forRelativePath: path)
        let folder = DownloadManager.folder(for: itemId)

        let earlier = note(in: folder).flatMap { $0.version == version ? $0.tries : nil } ?? 0
        let short = await Task.detached(priority: .utility) { StreamSeams.cutShort(in: package) }.value
        guard !short.isEmpty else {
            let note = Note(version: version, mended: 0, left: 0, tries: earlier + 1)
            keep(note, in: folder)
            return note
        }
        log.notice("\(itemId, privacy: .public): \(short.count, privacy: .public) holes, \(short.reduce(0) { $0 + $1.missing }, format: .fixed(precision: 1), privacy: .public) s of sound missing; fetching the segments around them again")

        // An encode of its own, so stopping it afterwards stops nothing else.
        let session = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var mended = 0, noBetter = 0, changed = false
        // The last few segments fetched. Two holes side by side — the usual
        // case, one encode after another refused — share theirs, and asking
        // for one a second time would have the server start over at it.
        var recent: [(file: URL, data: Data)] = []
        func fresh(_ file: URL) async -> Data? {
            if let kept = recent.first(where: { $0.file == file }) { return kept.data }
            guard let data = await fetch(file, session: session) else { return nil }
            recent = recent.suffix(2) + [(file, data)]
            return data
        }
        for found in short {
            // Not under a player: it has the old file open and its length in mind.
            func mayGoOn() -> Bool {
                !client.isOffline && PlayerActions.active == nil && manager.record(for: itemId)?.hlsPath == path
            }
            guard mayGoOn() else { break }
            // The hole before this one may have been mended by replacing a
            // segment this one is measured from.
            guard let hole = await Task.detached(priority: .utility, operation: { StreamSeams.reread(found) }).value else {
                mended += 1
                continue
            }
            // In order, from one segment early — see the top of the file.
            if let leadIn = hole.leadIn, await fresh(leadIn) == nil { continue }
            guard let before = await fresh(hole.file), mayGoOn() else { continue }
            if await Task.detached(priority: .utility, operation: { StreamSeams.replace(hole, with: before) }).value {
                changed = true
            }
            guard let rest = await Task.detached(priority: .utility, operation: { StreamSeams.reread(hole) }).value else {
                mended += 1
                continue
            }
            guard let after = await fresh(hole.next), mayGoOn() else { continue }
            if await Task.detached(priority: .utility, operation: { StreamSeams.replaceNext(rest, with: after) }).value {
                changed = true
            }
            if await Task.detached(priority: .utility, operation: { StreamSeams.reread(rest) }).value == nil {
                mended += 1
            } else {
                noBetter += 1
            }
        }
        await client.stopTranscode(playSessionId: session)
        if changed { StreamSeams.forget(package: package) }

        let note = Note(version: version, mended: mended, left: short.count - mended,
                        noBetter: noBetter, tries: earlier + 1)
        log.notice("\(itemId, privacy: .public): mended \(mended, privacy: .public) of \(short.count, privacy: .public), \(noBetter, privacy: .public) no better, try \(note.tries, privacy: .public)")
        keep(note, in: folder)
        return note
    }

    /// The segment again, from where the package says it came from — as this
    /// session, not with the token it was first fetched with, which the
    /// package wrote down and may have outlived.
    private static func fetch(_ file: URL, session: String) async -> Data? {
        let client = JellyfinClient.shared
        let indexFile = file.deletingLastPathComponent().appendingPathComponent(PackageIndex.fileName)
        guard let index = try? String(contentsOf: indexFile, encoding: .utf8),
              let entry = PackageIndex.entry(for: file.lastPathComponent, in: index),
              client.isSessionOrigin(entry.url),
              var parts = URLComponents(url: entry.url, resolvingAgainstBaseURL: false)
        else { return nil }
        let kept = (parts.percentEncodedQuery ?? "").split(separator: "&").filter {
            let name = $0.lowercased()
            return !name.hasPrefix("apikey=") && !name.hasPrefix("api_key=") && !name.hasPrefix("playsessionid=")
        }
        parts.percentEncodedQuery = (kept + ["PlaySessionId=\(session)"]).joined(separator: "&")
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: client.authorized(url))
        // The server has to start an encode and write a segment and the one
        // after before it answers.
        request.timeoutInterval = 90
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty
        else { return nil }
        return data
    }

    private static func keep(_ note: Note, in folder: URL) {
        guard FileManager.default.fileExists(atPath: folder.path),
              let data = try? JSONEncoder().encode(note) else { return }
        var url = folder.appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

// Notes kept before tries were counted: those builds tried again on every
// launch, so a note of theirs has had its tries.
extension DownloadRepair.Note {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        mended = try c.decode(Int.self, forKey: .mended)
        left = try c.decode(Int.self, forKey: .left)
        noBetter = try c.decodeIfPresent(Int.self, forKey: .noBetter) ?? 0
        tries = try c.decodeIfPresent(Int.self, forKey: .tries) ?? Self.maxTries
    }
}
#endif
