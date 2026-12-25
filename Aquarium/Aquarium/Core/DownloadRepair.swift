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
//  A segment can also be damaged with nothing to show for it at its edges: cut
//  off part-way through its media, saved with no sound at all, or with the
//  sound stopping and starting again inside it. The first two were tried on a
//  Mac (2026-12-19): the player would not start a stream with one ahead of
//  it. Those are found by reading each file through (`damaged`) and fetched
//  again the same way, before the holes are looked for.
//
//  Then the whole of it is looked at. Every segment's name is its place in
//  the server's list — start and length — and every segment of a good
//  download sits within a few hundredths of a second of it. One that doesn't
//  (`astray`: what shows as a stretch missing or played twice) is fetched
//  again and kept if the copy sits where it belongs; one the index names
//  but that was never saved (`absent`) is fetched from the address the index
//  kept for it. All of it a segment at a time, with the download in place
//  and playable throughout.
//
//  Only what nothing can be asked for has the download made again from the
//  start (`DownloadRecord.fault`): a stretch no segment is named for, or one
//  damaged in a package whose index can't be read. The damaged copy stays
//  until the new one is in (`DownloadManager.downloadAgain`). A package this
//  can't read at all is left alone: it opened when it finished, and a layout
//  not known here would have every download on the device fetched twice. Once: a second copy with the same fault
//  is how the server makes it. A segment asked for again that comes back the
//  same is how the server makes it too, and is kept.
//
//  What is *not* a fault, from 76 finished downloads read on 2026-12-20: the
//  last segment starting seconds back (5 of them; a restarted encode writes
//  its last sliver there), a frame's width of picture either way where two
//  encodes meet, and an end up to a second off the list's.
//
//  Run when a stream download finishes, and once for each download made
//  before this existed, the next time its server is in reach.

import Foundation
import os
#if os(iOS)
import UIKit
#endif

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

    /// Where the header the segments are read against came from; nil if the
    /// index doesn't say.
    static func headerURL(in index: String) -> URL? {
        guard let open = index.range(of: "<ISEG "),
              let close = index.range(of: ">", range: open.upperBound..<index.endIndex) else { return nil }
        return attribute("URL", in: index[index.index(before: open.upperBound)..<close.lowerBound])
            .flatMap { URL(string: unescaped($0)) }
    }

    /// Put right what being killed between a segment and its line in the
    /// index leaves behind: a length that is no longer the file's, and the
    /// copy that was on its way in. In 2,309 segments of 126 packages the
    /// system wrote, not one length differed from its file's.
    static func settle(_ folder: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return }
        for file in files where file.lastPathComponent.hasPrefix(".mending-") { try? fm.removeItem(at: file) }
        let sizes = Dictionary(files.compactMap { file in
            (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { (file.lastPathComponent, $0) }
        }, uniquingKeysWith: { first, _ in first })
        let indexFile = folder.appendingPathComponent(fileName)
        guard let index = try? String(contentsOf: indexFile, encoding: .utf8) else { return }
        var pieces = index.components(separatedBy: "<SEG "), changed = false
        for n in pieces.indices.dropFirst() {
            guard let close = pieces[n].firstIndex(of: ">") else { continue }
            let tag = " " + pieces[n][..<close]
            guard let name = attribute("PATH", in: tag[...]), let size = sizes[name],
                  let said = attribute("Len", in: tag[...]).flatMap({ Int($0) }), said != size,
                  attribute("Off", in: tag[...]) ?? "0" == "0",
                  let old = tag.range(of: #" Len="[0-9]+""#, options: .regularExpression) else { continue }
            pieces[n] = String(tag.replacingCharacters(in: old, with: " Len=\"\(size)\"").dropFirst()) + String(pieces[n][close...])
            changed = true
        }
        if changed { try? pieces.joined(separator: "<SEG ").write(to: indexFile, atomically: true, encoding: .utf8) }
    }

    /// The file names of the segments the index names, in its order.
    static func paths(in index: String) -> [String] {
        index.components(separatedBy: "<SEG ").dropFirst().compactMap { attribute("PATH", in: Substring(" " + $0)) }
    }

    /// How many segments the index names.
    static func count(in index: String) -> Int {
        index.components(separatedBy: "<SEG ").count - 1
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

    /// A package read through once: every segment's own account of itself,
    /// in playing order.
    struct Examination {
        struct Part {
            var file: URL
            var held: Segment
        }
        var parts: [Part]
        var hasSound: Bool
        var hasPicture: Bool
        /// The file names of the segments the package's index names; nil if
        /// it has none.
        var listed: [String]?
        /// How many that is.
        var indexed: Int? { listed?.count }
        /// Where the server's list of segments ends.
        var listedEnd: Double?

        var soundEnd: Double? { parts.compactMap { $0.held.soundSpan?.end }.max() }
        var pictureEnd: Double? { parts.compactMap { $0.held.picture?.end }.max() }
        var end: Double? { [soundEnd, pictureEnd].compactMap { $0 }.max() }
        /// How far short of the list the media stops, if by enough to matter.
        var shortfall: Double? {
            guard let end, let listedEnd, listedEnd - end > StreamSeams.looseEnd else { return nil }
            return listedEnd - end
        }
    }

    /// The end of a stream and the end of its list are never quite the same.
    static let looseEnd = 3.0

    /// Read a package through. Nil when it can't be: nothing in it, a header
    /// that names no track, or a file that won't open. That is not the same as
    /// finding nothing wrong, and was once recorded as if it were.
    static func examine(_ package: URL) -> Examination? {
        let fragments = fragmentFiles(in: package)
        guard !fragments.segments.isEmpty, let initData = try? Data(contentsOf: fragments.initSegment) else { return nil }
        let sound = audioTrack(inInitSegment: initData), picture = track("vide", inInitSegment: initData)
        guard sound != nil || picture != nil else { return nil }
        var parts: [Examination.Part] = []
        for file in fragments.segments {
            guard let held = read(file, sound: sound, picture: picture) else { return nil }
            parts.append(.init(file: file, held: held))
        }
        let index = try? String(contentsOf: fragments.initSegment.deletingLastPathComponent()
            .appendingPathComponent(PackageIndex.fileName), encoding: .utf8)
        return Examination(
            parts: parts, hasSound: sound != nil, hasPicture: picture != nil,
            listed: index.map(PackageIndex.paths(in:)),
            listedEnd: fragments.segments.last.flatMap { endTime(ofFragmentNamed: $0.lastPathComponent) })
    }

    /// The holes in a package's sound, in playing order.
    static func cutShort(in package: URL) -> [CutShort] {
        examine(package).map(cutShort) ?? []
    }

    static func cutShort(_ read: Examination) -> [CutShort] {
        cutShort(read.parts.map { ($0.file, $0.held.soundSpan) })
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

    /// A segment that is not what the server meant to send.
    struct Damaged: Equatable {
        var file: URL
        /// What its header says it holds, where that can be read.
        var start: Double?
        var end: Double?
        /// Where the sound of the segment before it stops.
        var previousEnd: Double?
        /// Asked for first, and not used: see `CutShort.leadIn`.
        var leadIn: URL?
        /// The last segment of a stream that stops short: a copy has to run
        /// on past this to be worth having.
        var hasToPass: Double?
    }

    /// The segments of a package that are cut off, have no sound or no
    /// picture, or lose the sound part-way through — and the last one, if the
    /// stream stops short of its end. The last may be without either: one
    /// often runs on a little past the other.
    static func damaged(in package: URL) -> [Damaged] {
        examine(package).map(damaged) ?? []
    }

    static func damaged(_ read: Examination) -> [Damaged] {
        let parts = read.parts
        return parts.indices.compactMap { n in
            let held = parts[n].held, isLast = n == parts.count - 1
            let silent = read.hasSound && held.sound.isEmpty && !isLast
            let blind = read.hasPicture && held.picture == nil && !isLast
            let stopsShort = isLast && read.shortfall != nil
            guard silent || blind || stopsShort || held.sound.count > 1 || !held.isWhole else { return nil }
            return Damaged(file: parts[n].file, start: held.sound.first?.start, end: held.sound.last?.end,
                           previousEnd: n > 0 ? parts[n - 1].held.sound.last?.end : nil,
                           leadIn: n > 0 ? parts[n - 1].file : nil,
                           hasToPass: stopsShort ? read.end : nil)
        }
    }

    /// How far a segment's media sits from where its name puts it. The name
    /// is the server's own list — start and length — and in 76 finished
    /// conversions read on 2026-12-20 every segment but the last was within
    /// 0.08 s of it. Not so a film sent without re-encoding: see `astray`. Nil for a name that says nothing.
    static func offPlace(_ span: (start: Double, end: Double), name: String) -> Double? {
        guard let start = startTime(ofFragmentNamed: name), let end = endTime(ofFragmentNamed: name) else { return nil }
        return max(abs(span.start - start), abs(span.end - end))
    }

    /// A segment there but not where it belongs: from an encode that had
    /// the time wrong, or holding only part of its stretch. What shows as a
    /// stretch missing or played twice is one of these.
    struct Astray: Equatable {
        var file: URL
        /// How far it is from its place now.
        var off: Double
        /// Asked for first, and not used: see `CutShort.leadIn`.
        var leadIn: URL?
    }

    /// The segments more than `smallestFault` from their place, judged on
    /// the picture where there is one — and only where the title breaks for
    /// it. A film sent without re-encoding is cut at its own key frames, and
    /// the server's list can name a cut seconds from where it was made: the
    /// segments either side are both "out of place" and join without a gap.
    /// Nothing is wrong with them, and one fetched alone comes back cut at
    /// the named place, which took two seconds out of the film (2026-12-20).
    /// So a run of them is looked at from its edges.
    ///
    /// Not the last: a restarted encode writes its last sliver seconds back,
    /// and the last is `damaged`'s.
    static func astray(_ read: Examination) -> [Astray] {
        let parts = read.parts
        return outOfPlace(read).filter { $0.count <= longestRun }.flatMap { run in
            (run.lowerBound..<run.lowerBound + run.count).map { k in
                Astray(file: parts[k].file, off: run.offs[k - run.lowerBound], leadIn: k > 0 ? parts[k - 1].file : nil)
            }
        }
    }

    /// The longest run of segments out of place that is fetched a segment at
    /// a time. A conversion drifts: each of its segments runs a few
    /// thousandths over what the list says, and an hour in every one of them
    /// is seconds "out of place" and nothing is wrong with any. One real
    /// break among them — a piece once fetched to the list's time, in an
    /// episode of 1,083 segments — had the 110 after it fetched again, each
    /// as healthy as before, and the break still there: the server sends
    /// them at the list's times, so the break only moves along (2026-12-21).
    /// A few out of place are a piece gone astray; more are how it was made.
    static let longestRun = 10

    /// How many long runs out of place have a break at an edge: what
    /// `astray` leaves alone. A stretch missing there can't be had a segment
    /// at a time — see `longestRun` — only by the download made again.
    static func adrift(_ read: Examination) -> Int {
        outOfPlace(read).filter { $0.count > longestRun }.count
    }

    /// Each run of segments out of place with a break at one edge or both,
    /// as places in `read.parts`, and how far out each segment is.
    private static func outOfPlace(_ read: Examination) -> [(lowerBound: Int, count: Int, offs: [Double])] {
        let parts = read.parts
        let spans = parts.map { read.hasPicture ? $0.held.picture : $0.held.soundSpan }
        let offs = parts.indices.map { n in
            n == parts.count - 1 ? nil : spans[n].flatMap { offPlace($0, name: parts[n].file.lastPathComponent) }
                .flatMap { $0 > smallestFault ? $0 : nil }
        }
        func breaks(before n: Int) -> Bool {
            guard n < parts.count, let span = spans[n] else { return true }
            guard n > 0 else {
                return abs(span.start - (startTime(ofFragmentNamed: parts[0].file.lastPathComponent) ?? 0)) > smallestFault
            }
            guard let previous = spans[n - 1] else { return true }
            // The last starting back in what went before it is the last's
            // own doing: taken for a break in the run it ends, 361 good
            // segments of an episode were to be fetched again (2026-12-21).
            if n == parts.count - 1, span.start < previous.end { return false }
            return breakBetween((parts[n - 1].file, previous), (parts[n].file, span)) > smallestFault
        }
        var out: [(lowerBound: Int, count: Int, offs: [Double])] = []
        var n = 0
        while n < parts.count {
            guard offs[n] != nil else { n += 1; continue }
            var end = n + 1
            while end < parts.count, offs[end] != nil, !breaks(before: end) { end += 1 }
            if breaks(before: n) || breaks(before: end) {
                out.append((n, end - n, (n..<end).map { offs[$0] ?? 0 }))
            }
            n = end
        }
        return out
    }

    /// How far the join of two segments is from what the list says lies
    /// between them: nothing for two side by side, a missing one's length
    /// where one is missing.
    private static func breakBetween(_ a: (file: URL, span: (start: Double, end: Double)),
                                     _ b: (file: URL, span: (start: Double, end: Double))) -> Double {
        let named = endTime(ofFragmentNamed: a.file.lastPathComponent).flatMap { end in
            startTime(ofFragmentNamed: b.file.lastPathComponent).map { $0 - end }
        } ?? 0
        return abs((b.span.start - a.span.end) - named)
    }

    /// A segment the index names that was never saved. The index still has
    /// the address it is fetched from.
    struct Absent: Equatable {
        var file: URL
        var leadIn: URL?
    }

    static func absent(in package: URL) -> [Absent] {
        let initSegment = fragmentFiles(in: package).initSegment
        let folder = initSegment.deletingLastPathComponent()
        guard initSegment.pathExtension == "initfrag",
              let index = try? String(contentsOf: folder.appendingPathComponent(PackageIndex.fileName), encoding: .utf8)
        else { return [] }
        let files = PackageIndex.paths(in: index).map { folder.appendingPathComponent($0) }
        return files.indices.compactMap { n in
            FileManager.default.fileExists(atPath: files[n].path) ? nil
                : Absent(file: files[n], leadIn: n > 0 ? files[n - 1] : nil)
        }
    }

    /// Stretches no segment is named for — the server's list skips them —
    /// so there is nothing to ask for a segment at a time. Only a download
    /// made again from the start can fill one.
    static func unaskable(_ read: Examination) -> Int {
        let names = Set(read.parts.map(\.file.lastPathComponent)).union(read.listed ?? [])
        let spans = names.compactMap { name in
            startTime(ofFragmentNamed: name).flatMap { start in endTime(ofFragmentNamed: name).map { (start, $0) } }
        }.sorted { $0.0 < $1.0 }
        return zip(spans, spans.dropFirst()).filter { $1.0 - $0.1 > smallestFault }.count
    }

    /// Something wrong with a stream as it stands.
    enum Fault: Equatable {
        /// Picture and sound (or the picture alone) gone for this long.
        case missing(at: Double, seconds: Double)
        /// Played twice.
        case repeated(at: Double, seconds: Double)
        /// A segment the server cut off, every time it was asked.
        case cutOff(at: Double)
        /// Segments the index names that were never saved.
        case absent(Int)
        /// The stream stops this long before its list does.
        case endsEarly(seconds: Double)
        /// A repeat cut out by build 28 in a way that harmed the picture
        /// there: see `Segment.isMiscut`.
        case miscut(at: Double)

        var at: Double? {
            switch self {
            case .missing(let at, _), .repeated(let at, _), .cutOff(let at), .miscut(let at): at
            case .absent, .endsEarly: nil
            }
        }
    }

    /// A jump in the picture smaller than this is not worth anybody's second
    /// download: the player steps over it.
    static let smallestFault = 1.0

    /// What is wrong with a stream as it stands. Judged on the picture, where
    /// there is one: a stretch where only the sound is missing is most often
    /// missing from the title itself.
    static func faults(_ read: Examination) -> [Fault] {
        var found: [Fault] = []
        var previousEnd: Double?
        for (n, part) in read.parts.enumerated() {
            let isLast = n == read.parts.count - 1
            // One with nothing in it shows as the hole it leaves.
            guard let span = read.hasPicture ? part.held.picture : part.held.soundSpan else { continue }
            if !part.held.isWhole, !isLast { found.append(.cutOff(at: span.start)) }
            if part.held.isMiscut { found.append(.miscut(at: span.end)) }
            if let previousEnd {
                let gap = span.start - previousEnd
                if gap >= smallestFault { found.append(.missing(at: previousEnd, seconds: gap)) }
                // The last sliver starts back in what went before it.
                if gap <= -smallestFault, !isLast { found.append(.repeated(at: previousEnd, seconds: -gap)) }
            }
            previousEnd = span.end
        }
        if let indexed = read.indexed, indexed > read.parts.count { found.append(.absent(indexed - read.parts.count)) }
        if let short = read.shortfall { found.append(.endsEarly(seconds: short)) }
        return found
    }

    /// The faults in a line, for the Downloads page. Nil for none.
    static func describe(_ faults: [Fault]) -> String? {
        func length(_ seconds: Double) -> String {
            // The times come from the file: `Format.whole` rather than
            // `Int`, which stops the app on one too large to hold.
            let n = Format.whole(seconds.rounded())
            return n < 90 ? "\(max(1, n)) second\(n > 1 ? "s" : "")" : "\(Format.whole((seconds / 60).rounded())) minutes"
        }
        // A segment never saved leaves a hole as well: said once, as the hole.
        let placed = faults.filter { $0.at != nil }
        guard let first = placed.first ?? faults.first else { return nil }
        if placed.count > 1, let at = first.at {
            return "\(placed.count) parts are missing or damaged, the first at \(Format.clock(at))"
        }
        switch first {
        case .missing(let at, let seconds): return "About \(length(seconds)) missing at \(Format.clock(at))"
        case .repeated(let at, let seconds): return "About \(length(seconds)) played twice at \(Format.clock(at))"
        case .cutOff(let at), .miscut(let at): return "A damaged part at \(Format.clock(at))"
        case .absent(let n): return "\(n) part\(n == 1 ? "" : "s") of it missing"
        case .endsEarly(let seconds): return "The last \(length(seconds)) missing"
        }
    }

    /// How much of a title its faults cost, in seconds, near enough to set
    /// one copy against another: a part cut off or never saved counts as
    /// a segment's worth.
    static func harm(_ faults: [Fault]) -> Double {
        faults.reduce(0) { sum, fault in
            switch fault {
            case .missing(_, let seconds), .repeated(_, let seconds), .endsEarly(let seconds): sum + max(0, seconds)
            case .cutOff, .miscut: sum + 3
            case .absent(let n): sum + 3 * Double(max(0, n))
            }
        }
    }

    /// Whether a copy downloaded to replace another may take its place: nil
    /// when it may, else why not. The old one is thrown away on the answer,
    /// and "AVFoundation calls it playable" is said of nearly any folder.
    ///
    /// A new copy that can't be read through, where the old one can, is not
    /// taken; nor one that has lost more than the old had (by more than a
    /// second: the same fault again is how the server makes it, and is
    /// taken as the second and last copy). When the old one is being
    /// replaced because no player would open it, any copy that reads through
    /// is better. A layout neither reads in is left to the player's word.
    static func verdict(onNewCopy new: URL, replacing old: URL, whichWontOpen: Bool) -> String? {
        let was = examine(old)
        guard let now = examine(new) else {
            return was == nil ? nil : "it can\u{2019}t be read through"
        }
        guard !whichWontOpen, let was else { return nil }
        let before = harm(faults(was)), after = harm(faults(now))
        guard after > before + smallestFault else { return nil }
        return "more of it is missing or damaged (\(Format.whole(after.rounded())) s against \(Format.whole(before.rounded())) s)"
    }

    /// Put a fresh copy in place of a damaged segment, if the copy is whole
    /// and gives up none of the sound that was there.
    static func replace(_ damaged: Damaged, with data: Data) -> Bool {
        replace(damaged.file, with: data, whole: true) { span in
            if let pass = damaged.hasToPass, span.end < pass + smallestRepair { return false }
            if let start = damaged.start ?? damaged.previousEnd, span.start > start + smallestRepair { return false }
            if let end = damaged.end, span.end < end - smallestRepair { return false }
            return true
        }
    }

    /// Put a fetched copy where its name says it belongs: in place of one
    /// astray, if it sits nearer its place, or where one was never saved.
    /// It has to be whole, hold one run of sound, and sit within
    /// `smallestFault` of its place.
    static func place(_ file: URL, with data: Data) -> Bool {
        let folder = file.deletingLastPathComponent()
        let indexFile = folder.appendingPathComponent(PackageIndex.fileName)
        let tracks = tracks(in: folder)
        guard tracks.sound != nil || tracks.picture != nil,
              let index = try? String(contentsOf: indexFile, encoding: .utf8),
              let changed = PackageIndex.index(index, settingLengthOf: file.lastPathComponent, to: data.count)
        else { return false }
        func off(_ segment: Segment) -> Double? {
            (tracks.picture != nil ? segment.picture : segment.soundSpan)
                .flatMap { offPlace($0, name: file.lastPathComponent) }
        }
        let fresh = folder.appendingPathComponent(".mending-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fresh) }
        guard (try? data.write(to: fresh)) != nil,
              let copy = read(fresh, sound: tracks.sound, picture: tracks.picture), copy.isWhole,
              tracks.sound == nil || copy.sound.count == 1,
              let now = off(copy), now <= smallestFault
        else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path) {
            func span(_ segment: Segment?) -> (start: Double, end: Double)? {
                tracks.picture != nil ? segment?.picture : segment?.soundSpan
            }
            let held = read(file, sound: tracks.sound, picture: tracks.picture)
            if let before = held.flatMap(off), now > before - smallestRepair { return false }
            // Nearer its name but torn from its neighbours is no repair: the
            // more joins come out broken than were. Counted, not measured: a
            // neighbour can be far out of its own place, and fixed next.
            if let old = span(held), let new = span(copy) {
                let named = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                    .compactMap { url in startTime(ofFragmentNamed: url.lastPathComponent).map { (url, $0) } }
                    .sorted { $0.1 < $1.1 }.map(\.0)
                let at = named.firstIndex { $0.lastPathComponent == file.lastPathComponent }
                func torn(_ mine: (start: Double, end: Double)) -> Int {
                    guard let at else { return 0 }
                    var count = 0
                    if at > 0, let other = span(read(named[at - 1], sound: tracks.sound, picture: tracks.picture)),
                       breakBetween((named[at - 1], other), (file, mine)) > smallestFault {
                        count += 1
                    }
                    if at + 1 < named.count, let other = span(read(named[at + 1], sound: tracks.sound, picture: tracks.picture)),
                       breakBetween((file, mine), (named[at + 1], other)) > smallestFault {
                        count += 1
                    }
                    return count
                }
                if torn(new) > torn(old) { return false }
            }
            guard (try? fm.replaceItemAt(file, withItemAt: fresh)) != nil else { return false }
        } else {
            guard (try? fm.moveItem(at: fresh, to: file)) != nil else { return false }
        }
        try? changed.write(to: indexFile, atomically: true, encoding: .utf8)
        return true
    }

    /// The same hole as it is now, after a segment beside it was replaced;
    /// nil once there is none.
    static func reread(_ short: CutShort) -> CutShort? {
        guard let track = tracks(in: short.file.deletingLastPathComponent()).sound else { return short }
        let spans = [short.file, short.next].map { ($0, audioSpan(ofSegment: $0, track: track)) }
        guard spans.allSatisfy({ $0.1 != nil }) else { return short }
        var now = cutShort(spans).first
        now?.leadIn = short.leadIn
        return now
    }

    private static func tracks(in folder: URL) -> (sound: Track?, picture: Track?) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
              let initSegment = files.first(where: { $0.pathExtension == "initfrag" }),
              let initData = try? Data(contentsOf: initSegment)
        else { return (nil, nil) }
        return (audioTrack(inInitSegment: initData), track("vide", inInitSegment: initData))
    }

    /// Whether segments made with this header can be read with the package's:
    /// the same kinds of track, described the same way. An encode made months
    /// later, by another encoder or from another file, can fall on the same
    /// times to the frame and still not decode against the first one's header.
    static func sameHeader(_ data: Data, as package: URL) -> Bool {
        guard let mine = try? Data(contentsOf: fragmentFiles(in: package).initSegment) else { return false }
        let ours = descriptions(inInitSegment: mine)
        return !ours.isEmpty && ours == descriptions(inInitSegment: data)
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

    /// How far the picture would jump, back or on, at the two joins of a
    /// segment that held `span` of it, in seconds altogether.
    private static func picture(of file: URL, picture track: Track?, tornBy span: (start: Double, end: Double)) -> Double {
        let folder = file.deletingLastPathComponent()
        let named = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { url in startTime(ofFragmentNamed: url.lastPathComponent).map { (url, $0) } }
            .sorted { $0.1 < $1.1 }.map(\.0)
        guard let at = named.firstIndex(where: { $0.lastPathComponent == file.lastPathComponent }) else { return 0 }
        var torn = 0.0
        if at > 0, let other = read(named[at - 1], sound: nil, picture: track)?.picture {
            torn += breakBetween((named[at - 1], other), (file, span))
        }
        // Not to the last, which starts back in what went before it.
        if at + 2 < named.count, let other = read(named[at + 1], sound: nil, picture: track)?.picture {
            torn += breakBetween((file, span), (named[at + 1], other))
        }
        return torn
    }

    private static func replace(_ file: URL, with data: Data, whole: Bool = false, if better: ((start: Double, end: Double)) -> Bool) -> Bool {
        let folder = file.deletingLastPathComponent()
        let indexFile = folder.appendingPathComponent(PackageIndex.fileName)
        let tracks = tracks(in: folder)
        guard tracks.sound != nil || tracks.picture != nil,
              let index = try? String(contentsOf: indexFile, encoding: .utf8),
              let changed = PackageIndex.index(index, settingLengthOf: file.lastPathComponent, to: data.count)
        else { return false }

        // Read as a segment before it is trusted as one.
        let fresh = folder.appendingPathComponent(".mending-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fresh) }
        guard (try? data.write(to: fresh)) != nil,
              let copy = read(fresh, sound: tracks.sound, picture: tracks.picture), copy.isWhole,
              !whole || tracks.sound == nil || copy.sound.count == 1,
              let span = tracks.sound == nil ? copy.picture : copy.soundSpan, better(span)
        else { return false }
        // Nor may it cost any of the picture.
        if tracks.picture != nil {
            guard let seen = copy.picture else { return false }
            if let old = read(file, sound: nil, picture: tracks.picture)?.picture,
               seen.start > old.start + smallestRepair || seen.end < old.end - smallestRepair { return false }
            // Nor tear it from its neighbours. A stream has run on seconds
            // past its list an hour in, and a copy comes at the list's time:
            // one taken for its sound alone went back 2.9 s over the segment
            // before it, and left 2.9 s out after (2026-12-21).
            if let old = read(file, sound: nil, picture: tracks.picture)?.picture,
               picture(of: file, picture: tracks.picture, tornBy: seen)
                > picture(of: file, picture: tracks.picture, tornBy: old) + smallestRepeat { return false }
        }

        // The file, then the index. Between the two the index gives the old
        // length for a longer file, which reads as the short segment did; the
        // other order would promise bytes that are not there.
        guard (try? FileManager.default.replaceItemAt(file, withItemAt: fresh)) != nil else { return false }
        try? changed.write(to: indexFile, atomically: true, encoding: .utf8)
        return true
    }
}

#if DEBUG
extension StreamSeams {
    /// Break a package the ways a transfer can — see `TestLaunch.downloadDamage`.
    static func damageForTests(_ package: URL, _ plan: String) {
        let fragments = fragmentFiles(in: package)
        let files = fragments.segments, fm = FileManager.default
        let indexFile = fragments.initSegment.deletingLastPathComponent().appendingPathComponent(PackageIndex.fileName)
        for step in plan.split(separator: ",") {
            let parts = step.split(separator: ":")
            // The header every segment is read against: no player opens it.
            if step == "header" {
                if let data = try? Data(contentsOf: fragments.initSegment) { try? Data(count: data.count).write(to: fragments.initSegment) }
                continue
            }
            guard parts.count == 2, let n = Int(parts[1]), files.indices.contains(n) else { continue }
            let file = files[n]
            switch parts[0] {
            case "cut":
                if let data = try? Data(contentsOf: file) { try? data.prefix(data.count / 2).write(to: file) }
            case "drop":
                try? fm.removeItem(at: file)
            case "move":
                if n >= 3, let other = try? Data(contentsOf: files[n - 3]) { try? other.write(to: file) }
            case "unlist":
                try? fm.removeItem(at: file)
                if var index = try? String(contentsOf: indexFile, encoding: .utf8),
                   let path = index.range(of: "PATH=\"\(file.lastPathComponent)\""),
                   let open = index.range(of: "<SEG ", options: .backwards, range: index.startIndex..<path.lowerBound),
                   var close = index.range(of: ">", range: path.upperBound..<index.endIndex) {
                    // `<SEG … />` in a real package; `<SEG …></SEG>` in a made one.
                    if index[close.upperBound...].hasPrefix("</SEG>") {
                        close = close.lowerBound..<index.index(close.upperBound, offsetBy: 6)
                    }
                    index.removeSubrange(open.lowerBound..<close.upperBound)
                    try? index.write(to: indexFile, atomically: true, encoding: .utf8)
                }
            default: break
            }
        }
    }
}
#endif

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
        /// It could not be read through, so nothing is known about it either
        /// way. Nil in notes from before this was told from "nothing wrong".
        var unread: Bool?

        /// The most times one download is looked over. Each look at a short
        /// segment is an encode on the server, started and thrown away.
        static let maxTries = 3

        /// Only a segment the server could not be asked for is worth asking
        /// for again, and a package that couldn't be read worth opening again
        /// — it may have been that the device was locked. Only a few times.
        var worthAnotherTry: Bool { (left > noBetter || unread == true) && tries < Self.maxTries }

        /// Nothing more to do for this download. One looked over by an older
        /// way of mending is looked over again by the present one, found
        /// whole or not: the older way did not know of every kind of damage.
        var isSettled: Bool { version == DownloadRepair.version && !worthAnotherTry }
    }

    static let fileName = "repair.json"
    /// Bumped when the mending gets better at it. 1 only ever asked for the
    /// segment before a hole; 2 only looked at where segments meet; 3 only
    /// looked at the sound, and called a package it couldn't read whole.
    /// 4 (build 28) cut repeats out by when frames are shown, which harmed
    /// the picture of a film that stores them in another order, and fetched
    /// a drifted conversion's good segments again for one break among them.
    nonisolated static let version = 5

    static func note(in folder: URL) -> Note? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(Note.self, from: data)
    }

    private static var busy = false
    /// A sweep was asked for while one was running. It used to be dropped:
    /// a download with room at last to be made again (`DownloadManager.pump`)
    /// then waited for the next launch. Run once more when this one ends.
    private static var sweepAgain = false
    /// A sweep found the server away and left the rest unasked. The next
    /// look that does reach it has the sweep run again for them.
    private static var serverAway = false
    /// The copies known to need nothing more, so a sweep of thousands of
    /// downloads doesn't open a note for each.
    private static var settledCopies: Set<String> = []
    /// Copies whose parts came from an address that is not the server's
    /// and can't be said to be the same server's, against the server signed
    /// in to when that was found: not looked at again while it is the one.
    private static var elsewhere: [String: String] = [:]

    /// Look over every finished stream download not yet looked over, one at
    /// a time. Cheap to call often: asked for while one is running, it runs
    /// once more after it.
    ///
    /// Not held back for the server. What only reads and rewrites the files
    /// here — an index put right, a stretch there twice cut out — is done
    /// offline, paused and held for Wi-Fi alike: a season that finished with
    /// the phone locked and was opened on a plane used to stay as it landed.
    /// Only the asking waits (`mayAsk`).
    static func sweep() {
        let manager = DownloadManager.shared
        guard !busy else {
            sweepAgain = true
            return
        }
        busy = true
        Task {
            defer {
                busy = false
                if sweepAgain {
                    sweepAgain = false
                    sweep()
                }
            }
            // Found wanting when it couldn't be made again — offline, or
            // something playing: made again now.
            for record in manager.records where record.status == .complete && record.fault != nil {
                remake(record.itemId)
            }
            // Until the server is found away: after that the rest have only
            // what needs no server done, and are not each left to find it
            // away for themselves, a time-out apiece.
            var asking = true
            for record in manager.records where record.status == .complete {
                // Another account's, or the one now playing, is passed over:
                // it says nothing about the ones behind it.
                guard let path = record.hlsPath, !settledCopies.contains(path),
                      manager.belongsToCurrentAccount(record), !isOpen(record.itemId) else { continue }
                if let server = elsewhere[path], server == JellyfinClient.shared.session?.server { continue }
                // Asked a moment ago and the server not reached: its own
                // asking again (`askAgain`) has the wait in hand, and a sweep
                // — there is one at every launch, return to the front and
                // change of line — does not cut it short.
                if unreached.contains(record.itemId), let due = nextAsk[record.itemId], due > Date() { continue }
                let folder = DownloadManager.folder(for: record.itemId)
                // Looked over already, unless the server could not be asked
                // last time. A segment the server sent back no better is not
                // asked for again: every ask is an encode started at that
                // spot and stopped, and the answer does not change. Asked on
                // every launch, that was two encodes thrown away each time.
                if let note = note(in: folder), note.isSettled {
                    settledCopies.insert(path)
                    #if DEBUG
                    if TestRuntime.isUITest { await tellForTests(record.itemId) }
                    #endif
                    continue
                }
                // Locked, none of them can be read.
                if await mend(record.itemId, asking: asking) == nil, !filesCanBeRead { return }
                if asking, unreached.contains(record.itemId) {
                    asking = false
                    serverAway = true
                }
            }
        }
    }

    /// Locked, a phone's files can't be opened at all.
    private static var filesCanBeRead: Bool {
        #if os(iOS)
        return UIApplication.shared.isProtectedDataAvailable
        #else
        return true
        #endif
    }

    /// Whether the server can be asked for anything now: in reach, over a line
    /// downloads may use, with nobody having paused them, the phone unlocked,
    /// nothing being streamed and room to put what comes. With the disk full
    /// a good copy could not be saved, and would be put down as no better
    /// than the bad one.
    private static var mayAsk: Bool {
        let manager = DownloadManager.shared
        guard filesCanBeRead, !JellyfinClient.shared.isOffline, !manager.isPaused, !manager.heldForWiFi,
              !isStreaming else { return false }
        return hasRoom
    }

    /// Room for a few segments of the largest film there is, by the same
    /// measure the downloads themselves go by (`DownloadManager.freeSpace`):
    /// what the system would clear for the asking counts as free. Counted
    /// without it, a phone with gigabytes to give was "full" and nothing was
    /// fetched. Asked of the system at most every few seconds; a pass asks
    /// this before every part.
    private static var hasRoom: Bool {
        let manager = DownloadManager.shared
        #if DEBUG
        if let said = manager.freeBytesForTests { return said > DownloadManager.spareRoom }
        #endif
        if let seen = roomSeen, Date().timeIntervalSince(seen.at) < 10 { return seen.enough }
        let enough = manager.freeBytes.map { $0 > DownloadManager.spareRoom } ?? true
        roomSeen = (Date(), enough)
        return enough
    }

    private static var roomSeen: (at: Date, enough: Bool)?

    /// Mend one download. Nil when it could not be looked at now — offline,
    /// another account's, something playing — and is worth another try.
    /// `shown`: it has just finished, and the Downloads page shows it being
    /// checked and fixed (`DownloadManager.Finishing`). The sweep's looks at
    /// older downloads only show once there is something to fix.
    ///
    /// One at a time for a download: it is asked for as the download finishes
    /// and by the sweep, and the two came together — the same segments
    /// fetched twice, from two encodes side by side. The second to ask waits
    /// for the first and gets its answer.
    ///
    /// `asking` false does only what needs no server — see `sweep`.
    @discardableResult
    static func mend(_ itemId: String, shown: Bool = false, asking: Bool = true) async -> Note? {
        let manager = DownloadManager.shared
        if shown, waiting[itemId] == nil { manager.setFinishing(.checking, for: itemId) }
        defer {
            // Stopped short with parts still to fetch: shown waiting, and
            // asked for again by itself. Otherwise the row goes.
            if let left = waiting[itemId], manager.record(for: itemId)?.status == .complete {
                manager.setFinishing(.waiting(parts: left), for: itemId)
                askAgain(itemId)
            } else {
                waiting[itemId] = nil
                if shown || manager.finishingSteps[itemId] != nil { manager.setFinishing(nil, for: itemId) }
            }
        }
        if let running = underWay[itemId] { return await running.value }
        let work = Task {
            let note = await lookOver(itemId, asking: asking)
            #if DEBUG
            if TestRuntime.isUITest { await tellForTests(itemId) }
            #endif
            return note
        }
        underWay[itemId] = work
        defer { underWay[itemId] = nil }
        return await work.value
    }

    private static var underWay: [String: Task<Note?, Never>] = [:]

    /// Downloads stopped short with this many parts still to fetch — see
    /// `DownloadManager.Finishing.waiting`.
    private static var waiting: [String: Int] = [:]
    private static var askingAgain: Set<String> = []
    /// How many times running each has been asked for again with nothing to
    /// show for it: the wait grows with it.
    private static var askTurn: [String: Int] = [:]
    /// When each is next asked for by itself, and which were last stopped
    /// by the server not being reached: those a sweep leaves to their wait.
    private static var nextAsk: [String: Date] = [:]
    private static var unreached: Set<String> = []
    /// How long before a download stopped short is asked for again: soon,
    /// then less often, while it stays out of reach.
    /// Every ask is an encode started on the server, so one that answers
    /// everything but these is down to once an hour within the half-hour.
    static var askAgainAfter: [Duration] = [
        .seconds(5), .seconds(10), .seconds(20), .seconds(40), .seconds(60), .seconds(120),
        .seconds(300), .seconds(900), .seconds(3600),
    ]

    #if DEBUG
    /// Whether this download is being asked for again by itself.
    static func asksAgainForTests(_ itemId: String) -> Bool { askingAgain.contains(itemId) }
    /// How many times one has been started for each, ever.
    private(set) static var pollersStartedForTests: [String: Int] = [:]
    #endif

    /// Ask for the rest again, after a wait, for as long as the download is
    /// waiting and on the device. Nothing else need notice the server is back:
    /// a cut that never takes the app offline would otherwise leave the
    /// parts missing until the next launch.
    ///
    /// One for a download, whoever asks. Each look ends by calling this, the
    /// looks made from here among them: the marker used to be given up just
    /// before such a look, which then started a second asker, and taken away
    /// again as the first ended, which let a third start beside the second.
    /// Now the one asker holds it from first wait to last, and goes round.
    private static func askAgain(_ itemId: String) {
        guard askingAgain.insert(itemId).inserted else { return }
        #if DEBUG
        pollersStartedForTests[itemId, default: 0] += 1
        #endif
        Task {
            defer {
                askingAgain.remove(itemId)
                nextAsk[itemId] = nil
            }
            while waiting[itemId] != nil {
                let turn = askTurn[itemId, default: 0]
                askTurn[itemId] = turn + 1
                let wait = askAgainAfter[min(turn, askAgainAfter.count - 1)]
                nextAsk[itemId] = Date().addingTimeInterval(Double(wait.components.seconds) + Double(wait.components.attoseconds) / 1e18)
                try? await Task.sleep(for: wait)
                guard waiting[itemId] != nil, DownloadManager.shared.record(for: itemId)?.status == .complete else {
                    waiting[itemId] = nil
                    unreached.remove(itemId)
                    if DownloadManager.shared.finishingSteps[itemId] != nil { DownloadManager.shared.setFinishing(nil, for: itemId) }
                    return
                }
                nextAsk[itemId] = nil
                _ = await mend(itemId)
            }
        }
    }

    /// The most parts one look asks the server for. Each is a request the
    /// server starts an encode to answer; past this many, a part at a time is
    /// the whole title fetched the slow way — a film whose sound stops
    /// minutes before its picture had every segment after that asked for,
    /// each to come back the same. More than this is how the title is made,
    /// or more than piecing will mend: see `settle`.
    static let mostParts = 60

    /// Kept beside a download while it is being looked over, and taken away
    /// when the look ends. Found there at the start of a look, the last one
    /// never ended — the app was closed in the middle, or the package
    /// stopped it. It holds how many times running that has happened while
    /// the package was being read (0 once the reading was done).
    static let begunName = "repair-began"
    /// A package that has stopped this many looks while being read is not
    /// read again by this way of looking: it was opened at every launch,
    /// and took the app down or hung the repair for every other download at
    /// each one.
    static let mostUnfinished = 2

    private static func unfinished(in folder: URL) -> Int? {
        (try? String(contentsOf: folder.appendingPathComponent(begunName), encoding: .utf8))
            .map { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
    }

    private static func noteBegun(_ count: Int?, in folder: URL) {
        let file = folder.appendingPathComponent(begunName)
        guard let count else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? Data("\(count)".utf8).write(to: file, options: .atomic)
    }

    private static func lookOver(_ itemId: String, asking: Bool = true) async -> Note? {
        let manager = DownloadManager.shared
        let client = JellyfinClient.shared
        // Not for the server being away: what is done first needs none.
        guard let record = manager.record(for: itemId), record.status == .complete,
              let path = record.hlsPath, manager.belongsToCurrentAccount(record),
              !isOpen(itemId)
        else { return nil }
        // Locked, the files can't be opened, and that would be taken for a
        // package that can't be read — which, a few times over, has it made
        // again. Looked at once the phone is open.
        guard filesCanBeRead else { return nil }
        let package = DownloadManager.hlsURL(forRelativePath: path)
        let folder = DownloadManager.folder(for: itemId)
        #if DEBUG
        if TestRuntime.isUITest, record.fetchedAgain != true, let plan = TestLaunch.argument(TestLaunch.downloadDamage) {
            let mark = folder.appendingPathComponent("damaged-for-test")
            if !FileManager.default.fileExists(atPath: mark.path) {
                FileManager.default.createFile(atPath: mark.path, contents: nil)
                StreamSeams.damageForTests(package, plan)
                log.notice("\(itemId, privacy: .public): damaged for a test — \(plan, privacy: .public)")
            }
        }
        #endif

        // How the last look at it ended, if it didn't.
        let left = unfinished(in: folder)
        // Known to want only what the server has, with the server not to be
        // asked: nothing to read it through again for. Not after a look that
        // never ended, which may have left a file and its index apart.
        if left == nil, !(asking && mayAsk), let known = note(in: folder), known.version == version,
           known.unread != true, known.left > known.noBetter, known.tries < Note.maxTries {
            return known
        }
        if let left, left >= mostUnfinished {
            log.error("\(itemId, privacy: .public): the last \(left, privacy: .public) looks at it stopped while it was being read; kept as it is and not read again")
            let note = Note(version: version, mended: 0, left: 0, tries: Note.maxTries, unread: true)
            keep(note, in: folder)
            noteBegun(nil, in: folder)
            return note
        }
        noteBegun((left ?? 0) + 1, in: folder)
        defer { noteBegun(nil, in: folder) }

        // First, and with no server: a look or a cut stopped between a file
        // and its line in the index is put right here, offline as well.
        await Task.detached(priority: .utility) {
            PackageIndex.settle(StreamSeams.fragmentFiles(in: package).initSegment.deletingLastPathComponent())
        }.value

        // What is there twice first: it needs no server, and a segment past
        // one reads as out of its place, which fetching it would not cure.
        guard !isOpen(itemId) else { return nil }
        let cut = await Task.detached(priority: .utility) {
            // Asked again as each cut is about to be written: reading a film
            // through takes long enough for it to have been opened meanwhile.
            StreamSeams.trimRepeats(in: package) {
                DispatchQueue.main.sync { MainActor.assumeIsolated { isOpen(itemId) } }
            }
        }.value
        if cut > 0 { log.notice("\(itemId, privacy: .public): \(cut, privacy: .public) stretches there twice, cut out") }

        let earlier = note(in: folder).flatMap { $0.version == version ? $0.tries : nil } ?? 0
        guard let before = await read(package) else {
            log.error("\(itemId, privacy: .public): could not be checked — its segments can't be read (try \(earlier + 1, privacy: .public))")
            let note = Note(version: version, mended: 0, left: 0, tries: earlier + 1, unread: true)
            keep(note, in: folder)
            // Kept as it is, however often. It opened when it finished; that
            // this can't read it says as much about this as about the file.
            return note
        }
        let damaged = StreamSeams.damaged(before)
        let astray = StreamSeams.astray(before)
        let absent = await Task.detached(priority: .utility) { StreamSeams.absent(in: package) }.value
        // Read through, and it stopped nothing: from here a look cut off is
        // one the app was closed on, and counts against nothing.
        noteBegun(0, in: folder)
        // A hole beside a segment out of place is that segment's: put back
        // where it belongs, there is no hole. Nor is there one between two
        // segments the list doesn't have side by side: what is between them
        // is a segment never saved, fetched above.
        // Out of place as the package is when asked, not as it was at first:
        // by the first list, a hole left beside a segment since put right
        // was still "that segment's" and was never looked at.
        func holes(_ read: StreamSeams.Examination) -> [StreamSeams.CutShort] {
            let astrayFiles = Set(StreamSeams.astray(read).map(\.file))
            return StreamSeams.cutShort(read).filter { hole in
                guard !astrayFiles.contains(hole.file), !astrayFiles.contains(hole.next) else { return false }
                guard let end = StreamSeams.endTime(ofFragmentNamed: hole.file.lastPathComponent),
                      let start = StreamSeams.startTime(ofFragmentNamed: hole.next.lastPathComponent) else { return true }
                return abs(start - end) <= StreamSeams.smallestFault
            }
        }
        var short = holes(before)
        let runtime = Double(record.runTimeTicks) / 10_000_000
        log.notice("\(itemId, privacy: .public): checked \(before.parts.count, privacy: .public) of \(before.indexed ?? before.parts.count, privacy: .public) segments; sound to \(before.soundEnd ?? 0, format: .fixed(precision: 1), privacy: .public) s, picture to \(before.pictureEnd ?? 0, format: .fixed(precision: 1), privacy: .public) s, list to \(before.listedEnd ?? 0, format: .fixed(precision: 1), privacy: .public) s, title \(runtime, format: .fixed(precision: 1), privacy: .public) s")
        guard !short.isEmpty || !damaged.isEmpty || !astray.isEmpty || !absent.isEmpty else {
            let note = Note(version: version, mended: 0, left: 0, tries: earlier + 1)
            waiting[itemId] = nil
            settle(before, in: itemId, at: path)
            keep(note, in: folder)
            remake(itemId)
            return note
        }
        let parts = short.count + damaged.count + astray.count + absent.count
        guard parts <= mostParts else {
            log.error("\(itemId, privacy: .public): \(parts, privacy: .public) parts wanting (\(short.count, privacy: .public) holes, \(damaged.count, privacy: .public) damaged, \(astray.count, privacy: .public) out of place, \(absent.count, privacy: .public) never saved) — too many to ask for one at a time")
            let note = Note(version: version, mended: 0, left: parts, noBetter: parts, tries: earlier + 1)
            waiting[itemId] = nil
            settle(before, in: itemId, at: path, pastPiecing: parts, holes: short.count)
            keep(note, in: folder)
            remake(itemId)
            return note
        }
        // Nothing asked for on this look: said once, not found out a part at
        // a time.
        let mayAskNow = asking && mayAsk
        if mayAskNow { manager.setFinishing(.fixing(parts: parts), for: itemId) }
        log.notice("\(itemId, privacy: .public): \(short.count, privacy: .public) holes, \(short.reduce(0) { $0 + $1.missing }, format: .fixed(precision: 1), privacy: .public) s of sound missing, \(damaged.count, privacy: .public) damaged, \(astray.count, privacy: .public) out of place, \(absent.count, privacy: .public) never saved; fetching them again")

        // An encode of its own, so stopping it afterwards stops nothing else.
        let session = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var mended = 0, noBetter = 0, changed = false
        // The server has no more of the end than this: not a fault of the
        // download's, and no reason to make it again.
        var endIsAllThereIs = false
        // The last few segments fetched. Two holes side by side — the usual
        // case, one encode after another refused — share theirs, and asking
        // for one a second time would have the server start over at it.
        var recent: [(file: URL, data: Data)] = []
        // Stopped by a player or by the server going is not a try: the rest
        // is asked for when it can be, however often that happens. A server
        // that answers, even with an error, has had its try.
        var stoppedShort = !mayAskNow
        // The server asked and not reached: nothing more is asked on this
        // look. Each part used to find that out for itself, a minute and a
        // half of waiting apiece.
        var away = false
        // The parts came from an address that is not the server's, and the
        // download is not known to be this server's: nothing can be asked.
        var foreign = false
        var askedServer = false
        // The account that downloaded it is the one signed in, so the server
        // is the same one wherever it is now reached.
        let sameServer = record.ownerUserId != nil
        unreached.remove(itemId)
        func took(_ answer: Answer) -> Data? {
            switch answer {
            case .data(let data):
                // Reached, with a sweep having left others unasked.
                if serverAway {
                    serverAway = false
                    sweep()
                }
                return data
            case .refused: return nil
            case .away:
                away = true
                stoppedShort = true
                return nil
            case .elsewhere:
                foreign = true
                stoppedShort = true
                return nil
            }
        }
        // Not under a player: it has the old file open and its length in mind.
        func mayGoOn() -> Bool {
            let may = asking && !away && !foreign && mayAsk && !isOpen(itemId) && manager.record(for: itemId)?.hlsPath == path
            if !may { stoppedShort = true }
            return may
        }
        // Whether this encode's segments can be read with the header the
        // package has; nil until the first one is in, since asked for before
        // it the header has the server start an encode at the beginning.
        var headerFits: Bool?
        func fits() async -> Bool? {
            if let headerFits { return headerFits }
            askedServer = true
            guard let header = took(await fetchHeader(of: package, session: session, sameServer: sameServer)) else { return nil }
            let same = await Task.detached(priority: .utility) { header.isEmpty || StreamSeams.sameHeader(header, as: package) }.value
            if !same { log.error("\(itemId, privacy: .public): the server makes it differently now; its parts don't fit this copy") }
            headerFits = same
            return same
        }
        func fresh(_ file: URL) async -> Data? {
            if let kept = recent.first(where: { $0.file == file }) { return kept.data }
            guard mayGoOn() else { return nil }
            askedServer = true
            // The server not reached is the server gone, not an answer.
            guard let data = took(await fetch(file, session: session, sameServer: sameServer)) else { return nil }
            recent = recent.suffix(2) + [(file, data)]
            return data
        }
        /// One segment fetched again — one early first — and put where it
        /// belongs if the copy is better. Nil when it could not be asked.
        func refetch(_ file: URL, leadIn: URL?, put: @escaping @Sendable (Data) -> Bool) async -> Bool? {
            guard mayGoOn() else { return nil }
            if let leadIn, await fresh(leadIn) == nil { return nil }
            guard let copy = await fresh(file), let same = await fits(), mayGoOn() else { return nil }
            guard same else { return false }
            return await Task.detached(priority: .utility) { put(copy) }.value
        }
        func count(_ outcome: Bool?) {
            guard let outcome else { return }
            if outcome { changed = true; mended += 1 } else { noBetter += 1 }
        }
        // Never saved first: the segments either side are measured against
        // them.
        for found in absent {
            count(await refetch(found.file, leadIn: found.leadIn) { StreamSeams.place(found.file, with: $0) })
        }
        // Then the damaged and those out of place together, in playing
        // order, so the server's encode runs forward through them.
        let damagedFiles = Set(damaged.map(\.file))
        let outOfPlace = astray.filter { !damagedFiles.contains($0.file) }
        enum Job { case damaged(StreamSeams.Damaged), astray(StreamSeams.Astray) }
        let jobs: [Job] = (damaged.map(Job.damaged) + outOfPlace.map(Job.astray)).sorted {
            func start(_ job: Job) -> Double {
                let file = switch job { case .damaged(let d): d.file; case .astray(let a): a.file }
                return StreamSeams.startTime(ofFragmentNamed: file.lastPathComponent) ?? 0
            }
            return start($0) < start($1)
        }
        for job in jobs {
            switch job {
            case .damaged(let found):
                let outcome = await refetch(found.file, leadIn: found.leadIn) { StreamSeams.replace(found, with: $0) }
                if outcome == false, found.hasToPass != nil { endIsAllThereIs = true }
                count(outcome)
            case .astray(let found):
                count(await refetch(found.file, leadIn: found.leadIn) { StreamSeams.place(found.file, with: $0) })
            }
        }
        // With those back, the holes beside them may have gone, or only now
        // have an edge to be measured from.
        if changed, let now = await read(package) { short = holes(now) }
        let total = absent.count + jobs.count + short.count
        for found in short {
            guard mayGoOn() else { break }
            // The hole before this one may have been mended by replacing a
            // segment this one is measured from.
            guard let hole = await Task.detached(priority: .utility, operation: { StreamSeams.reread(found) }).value else {
                mended += 1
                continue
            }
            // In order, from one segment early — see the top of the file.
            if let leadIn = hole.leadIn, await fresh(leadIn) == nil { continue }
            guard let before = await fresh(hole.file), let same = await fits(), mayGoOn() else { continue }
            guard same else { noBetter += 1; continue }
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
        // Only an encode that was started: offline this was a request sent
        // to nobody for every download looked at.
        if askedServer, !away { await client.stopTranscode(playSessionId: session) }
        guard manager.record(for: itemId)?.hlsPath == path else {
            waiting[itemId] = nil
            return nil
        }
        if changed { StreamSeams.forget(package: package) }

        let note = Note(version: version, mended: mended, left: total - mended,
                        noBetter: noBetter, tries: stoppedShort ? earlier : earlier + 1)
        if away { unreached.insert(itemId) }
        if foreign {
            // Not a try, and not asked after by itself: no wait changes whose
            // address it is. Looked at again under another sign-in, or at
            // the next launch.
            log.error("\(itemId, privacy: .public): its parts came from an address that is not this server\u{2019}s, and it is not known to be this server\u{2019}s download; nothing asked, and not counted as a try")
            if let server = client.session?.server { elsewhere[path] = server }
            waiting[itemId] = nil
        } else if asking || waiting[itemId] != nil {
            // A sweep that has stopped asking leaves the rest unlisted: they
            // are looked at again when the server answers one of them.
            waiting[itemId] = stoppedShort && note.left > note.noBetter ? note.left - note.noBetter : nil
        }
        if mended > 0 || waiting[itemId] == nil {
            askTurn[itemId] = nil
            if waiting[itemId] == nil { unreached.remove(itemId) }
        }
        log.notice("\(itemId, privacy: .public): mended \(mended, privacy: .public) of \(total, privacy: .public), \(noBetter, privacy: .public) no better, try \(note.tries, privacy: .public)")
        // Not while the server may yet send the missing parts.
        if !note.worthAnotherTry, let after = changed ? await read(package) : before {
            settle(after, in: itemId, at: path, endIsAllThereIs: endIsAllThereIs)
        }
        keep(note, in: folder)
        remake(itemId)
        return note
    }

    /// The last word on a download, once every part that could be asked for
    /// has been: what is still wrong goes in the log, and only a stretch
    /// nothing asked for could fill has it made again.
    ///
    /// `pastPiecing`: more parts were wanting than are asked for one at a
    /// time (`mostParts`), so none was. Where that shows — a stretch gone,
    /// a part cut off, `holes` in the sound — one encode made in one go is
    /// the cure; where nothing shows (segments with no sound in them, by
    /// the hundred) it is how the title is, and it is kept.
    private static func settle(_ read: StreamSeams.Examination, in itemId: String, at path: String,
                               endIsAllThereIs: Bool = false, pastPiecing: Int? = nil, holes: Int = 0) {
        let faults = StreamSeams.faults(read).filter {
            if case .endsEarly = $0 { return !endIsAllThereIs }
            return true
        }
        // With no list of its parts, nothing could be asked for. Nor can a
        // stretch missing from a conversion that has drifted from its list:
        // see `StreamSeams.longestRun`.
        let missing = faults.contains { if case .missing = $0 { true } else { false } }
        let unaskable = StreamSeams.unaskable(read) > 0 || (read.listed ?? []).isEmpty && !faults.isEmpty
            || missing && StreamSeams.adrift(read) > 0
            // What build 28 cut wrongly is in no segment the server has to
            // send: the frames either side were cut to fit each other.
            || faults.contains { if case .miscut = $0 { true } else { false } }
            || pastPiecing != nil && (!faults.isEmpty || holes > 0)
        let said = StreamSeams.describe(faults) ?? pastPiecing.map { "\($0) parts of it missing or damaged" } ?? "Part of it missing"
        report(faults, unfixable: unaskable ? said : nil, in: itemId, at: path)
    }

    /// What is put down against a download the player can't open.
    nonisolated static let wontOpen = "This copy won\u{2019}t open"

    /// The player couldn't open this download at all. Every check reads a
    /// package's own headers, and one that reads as whole can still be one
    /// AVPlayer refuses: it said "Cannot open" at every tap and nothing
    /// ever came of it. (Not an HDR one the screen can't be given just now:
    /// see `AVEngine.isDisplayRefusal`.) So it is put down as a
    /// fault, and made again once the player is closed (`sweep`). Once: true
    /// when it will be, false when the copy that won't open is already the
    /// second, or it can't be told from a phone that is locked.
    @discardableResult
    static func noteWontOpen(_ itemId: String, displayRefused: Bool = false) -> Bool {
        // Refused for the screen, not the copy, which is a good one.
        guard !displayRefused else {
            log.notice("\(itemId, privacy: .public): not opened, as the screen can't be given HDR; kept as it is")
            return false
        }
        let manager = DownloadManager.shared
        guard let record = manager.record(for: itemId), record.status == .complete, record.transport == .hls,
              !record.isNotMadeAgain else { return false }
        #if os(iOS)
        guard UIApplication.shared.isProtectedDataAvailable else { return false }
        #endif
        log.error("\(itemId, privacy: .public): won't open; to be downloaded again")
        manager.noteFault(wontOpen, in: itemId)
        return true
    }

    /// A download found wanting in a way a segment at a time can't put right
    /// is made again from the start, by itself — once. The second copy's
    /// faults are the server's own and are not reported (`report`). Left on
    /// the record for the sweep when it can't be done now: with no server in
    /// reach, or something playing, the damaged copy is kept.
    private static func remake(_ itemId: String) {
        let manager = DownloadManager.shared
        guard let record = manager.record(for: itemId), record.status == .complete,
              let fault = record.fault, !record.isNotMadeAgain else { return }
        if manager.downloadAgain(itemId) {
            log.notice("\(itemId, privacy: .public): downloading it again — \(fault, privacy: .public)")
        } else {
            log.notice("\(itemId, privacy: .public): to be downloaded again when it can be — \(fault, privacy: .public)")
        }
    }

    /// A player has this download's files in hand: the video player with
    /// this title up, or the music player with it loaded — playing, or
    /// made ready to follow what is. A song or an audiobook that came as a
    /// stream was rewritten, and swapped for a new copy, under the music
    /// player, which nothing here asked about. With the title up in the
    /// video player it counts however it is being played: a change of
    /// quality part-way goes back to the copy here.
    static func isOpen(_ itemId: String) -> Bool {
        let player = PlayerModel.shared
        if player.isActive, (player.item?.id ?? itemId) == itemId { return true }
        return MusicPlayer.shared.hasOpen(downloaded: itemId)
    }

    /// The video player is streaming something: the encode a fix asks for
    /// is one the server makes beside the one being watched, over the same
    /// line. Nothing is asked meanwhile; what needs no server goes on.
    /// Another download playing, or music, uses little of the server.
    private static var isStreaming: Bool {
        let player = PlayerModel.shared
        return player.isActive && !player.isLocal
    }

    #if DEBUG
    /// The package read afresh, whatever the look before said of it: a UI
    /// test asks this, not whether a row went away.
    private static func tellForTests(_ itemId: String) async {
        guard let record = DownloadManager.shared.record(for: itemId), record.status == .complete, let path = record.hlsPath else {
            return DownloadManager.shared.noteVerdictForTests(nil, for: itemId)
        }
        let package = DownloadManager.hlsURL(forRelativePath: path)
        let verdict = await Task.detached { () -> String in
            guard let read = StreamSeams.examine(package) else { return "unread" }
            let wrong = [
                ("holes", StreamSeams.cutShort(read).count), ("damaged", StreamSeams.damaged(read).count),
                ("astray", StreamSeams.astray(read).count), ("absent", StreamSeams.absent(in: package).count),
                ("unnamed", StreamSeams.unaskable(read)), ("faults", StreamSeams.faults(read).count),
            ].filter { $0.1 > 0 }
            return wrong.isEmpty ? "whole" : wrong.map { "\($0.1) \($0.0)" }.joined(separator: ", ")
        }.value
        DownloadManager.shared.noteVerdictForTests(verdict, for: itemId)
    }
    #endif

    private static func read(_ package: URL) async -> StreamSeams.Examination? {
        await Task.detached(priority: .utility) { StreamSeams.examine(package) }.value
    }

    /// Say what is still wrong with a download. Only `unfixable` — what a
    /// part at a time can't put right — goes on its record, which has it
    /// downloaded again; the rest was asked for and came back the same,
    /// which is how the server makes it, and is only logged.
    private static func report(_ faults: [StreamSeams.Fault], unfixable: String?, in itemId: String, at path: String) {
        let manager = DownloadManager.shared
        // The one that was read, still: it may have been deleted meanwhile,
        // or be on its way down again.
        guard let record = manager.record(for: itemId), record.status == .complete, record.hlsPath == path else { return }
        // That it won't open is not something reading it through can take back.
        var unfixable = unfixable ?? (record.fault == wontOpen ? wontOpen : nil)
        #if DEBUG
        if TestRuntime.isUITest, let pretend = TestLaunch.argument(TestLaunch.downloadFault) { unfixable = pretend }
        #endif
        if let said = unfixable ?? StreamSeams.describe(faults) {
            let why = unfixable == nil ? " — as the server sends it; kept"
                : record.fetchedAgain == true ? " — as the last copy was; not made again"
                : record.keptAsIs == true ? " — kept as it is; not made again" : ""
            log.error("\(itemId, privacy: .public): \(said, privacy: .public)\(why, privacy: .public) (\(String(describing: faults.prefix(10)), privacy: .public))")
        }
        manager.noteFault(record.isNotMadeAgain ? nil : unfixable, in: itemId)
    }

    /// What came of asking the server for a part.
    private enum Answer {
        case data(Data)
        /// It answered, and not with the part: a try.
        case refused
        /// Not reached.
        case away
        /// The address is not the server's, nor known to be the same
        /// server's old one: nothing was asked.
        case elsewhere
    }

    /// The segment again, from where the package says it came from — as this
    /// session, not with the token it was first fetched with, which the
    /// package wrote down and may have outlived.
    private static func fetch(_ file: URL, session: String, sameServer: Bool) async -> Answer {
        // The index of a long film is megabytes of text.
        let entry = await Task.detached(priority: .utility) { () -> PackageIndex.Entry? in
            let indexFile = file.deletingLastPathComponent().appendingPathComponent(PackageIndex.fileName)
            return (try? String(contentsOf: indexFile, encoding: .utf8))
                .flatMap { PackageIndex.entry(for: file.lastPathComponent, in: $0) }
        }.value
        guard let entry else { return .refused }
        return await fetch(from: entry.url, session: session, sameServer: sameServer)
    }

    /// The header of the encode the segments are being fetched from. Empty
    /// if the package doesn't say where its own came from.
    private static func fetchHeader(of package: URL, session: String, sameServer: Bool) async -> Answer {
        let url = await Task.detached(priority: .utility) { () -> URL? in
            let indexFile = StreamSeams.fragmentFiles(in: package).initSegment.deletingLastPathComponent()
                .appendingPathComponent(PackageIndex.fileName)
            return (try? String(contentsOf: indexFile, encoding: .utf8)).flatMap(PackageIndex.headerURL(in:))
        }.value
        guard let url else { return .data(Data()) }
        return await fetch(from: url, session: session, sameServer: sameServer)
    }

    /// An address the package kept, as the same request to the server where
    /// it is now: its scheme, host, port and the path it is served under,
    /// with what follows from the item on as it was. Nil for an address
    /// that is not a segment's.
    nonisolated static func rebased(_ address: URL, onto server: URL) -> URL? {
        guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false),
              let base = URLComponents(url: server, resolvingAgainstBaseURL: false), base.host != nil else { return nil }
        let path = parts.percentEncodedPath
        // Whatever the old address was served under goes; the new one's stays.
        guard let from = ["/videos/", "/audio/"]
            .compactMap({ path.range(of: $0, options: [.caseInsensitive, .backwards])?.lowerBound }).max() else { return nil }
        var under = base.percentEncodedPath
        while under.hasSuffix("/") { under.removeLast() }
        parts.scheme = base.scheme
        parts.host = base.host
        parts.port = base.port
        parts.percentEncodedPath = under + path[from...]
        return parts.url
    }

    /// The looks that have said their parts were asked for at a new address.
    private static var toldOfMove: Set<String> = []

    private static func fetch(from address: URL, session: String, sameServer: Bool) async -> Answer {
        let client = JellyfinClient.shared
        var address = address
        if !client.isSessionOrigin(address) {
            // The server at another address — a new name for it, a change
            // from the house's line to the one outside. This used to answer
            // "asked, and no good" without asking anything or saying so, and
            // three launches used up the download's tries. The same server's
            // is asked where the server is now; any other is not asked, and
            // is nobody's try.
            guard sameServer, let server = client.session.flatMap({ URL(string: $0.server) }),
                  let moved = rebased(address, onto: server), client.isSessionOrigin(moved) else { return .elsewhere }
            if toldOfMove.count > 100 { toldOfMove = [] }
            if toldOfMove.insert(session).inserted {
                log.notice("its parts were fetched from another address of this server; asked for at the one it has now")
            }
            address = moved
        }
        guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false) else { return .refused }
        let kept = (parts.percentEncodedQuery ?? "").split(separator: "&").filter {
            let name = $0.lowercased()
            return !name.hasPrefix("apikey=") && !name.hasPrefix("api_key=") && !name.hasPrefix("playsessionid=")
        }
        parts.percentEncodedQuery = (kept + ["PlaySessionId=\(session)"]).joined(separator: "&")
        guard let url = parts.url else { return .refused }
        var request = URLRequest(url: client.authorized(url))
        // The server has to start an encode and write a segment and the one
        // after before it answers.
        request.timeoutInterval = 90
        do {
            // Never the shared session: the address carries the token, and
            // a cached segment is megabytes kept twice.
            let (data, response) = try await NetworkPrivacy.session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            // A proxy answering for a server that is down or starting up.
            if let status, [502, 503, 504].contains(status) { return .away }
            guard status == 200, !data.isEmpty else { return .refused }
            return .data(data)
        } catch {
            return .away
        }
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
        unread = try c.decodeIfPresent(Bool.self, forKey: .unread)
    }
}
#endif
