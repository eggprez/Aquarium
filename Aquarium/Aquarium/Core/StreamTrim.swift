//  Cutting out what a downloaded stream holds twice.
//
//  When the server's encode is stopped and started again part-way through a
//  download, the new one is told to begin at the time the server's list
//  gives for the next segment. The old one was not keeping to that list: a
//  title at 23.976 frames a second is cut every 72 frames, which is 3.003 s,
//  where the list says 3. By twenty minutes in it is over a second behind
//  the list, so the new encode begins over a second before the old one had
//  got to, and that stretch is in the package twice.
//
//  AVPlayer plays the picture and the sound of it differently. Measured on
//  two episodes from a phone (2026-12-21), each with its joins where the
//  sound had been heard to slip: in step before the join, 1.25 s and 1.45 s
//  apart after it, and so for good, until the player was opened again.
//
//  Nothing the server could send would help: a segment asked for again comes
//  from an encode begun at the list's time, and overlaps its other neighbour
//  instead. But nothing is missing either. So the second telling is kept, and
//  the first one's end is cut where the second begins: the segment is written
//  again with the samples up to there and no others.
//
//  Two things that do not work, both tried on the same episodes. Taking the
//  samples out of the segment's table of contents and leaving their bytes
//  where they were: in step afterwards, but the sound skipped and dropped out
//  for half a second on the way. And a repeat longer than a segment, which an
//  encode fifty minutes in makes, leaves segments with nothing in them: a
//  package with an empty one never starts, and one with them taken off its
//  list loses the sound for seconds. So what is left is shared out among all
//  the files there were, whichever of them it was in. A segment that starts
//  between key frames plays on from the one before, and can be sought into.

import Foundation

extension StreamSeams {
    /// Picture there twice for longer than this is cut. An encoder's restart
    /// alone gives the picture none, and its sound 50 to 90 ms, which
    /// `SeamSlip` sees to.
    static let smallestRepeat = 0.1
    /// Further back than this is not a restart but some other package's
    /// segment, and not for cutting.
    static let largestRepeat = 30.0

    /// A place where a stream goes back over what it has already played.
    struct Repeat: Equatable {
        /// The first segment of the second telling.
        var index: Int
        /// Where it begins, in seconds: its picture and its sound.
        var picture: Double?
        var sound: Double?
        var length: Double
    }

    /// The places a package repeats itself. Not at the last segment: one a
    /// restarted encode writes as its last sliver lies wholly inside what
    /// went before it, and cutting back to it would lose the ending.
    static func repeats(_ read: Examination) -> [Repeat] {
        let parts = read.parts
        var found: [Repeat] = []
        var end: Double?
        for (n, part) in parts.enumerated() {
            let picture = part.held.picture, sound = part.held.soundSpan
            guard let span = read.hasPicture ? picture : sound else { continue }
            if let end, n < parts.count - 1 {
                let length = end - span.start
                // And it has to carry on past where the first one stopped.
                if length >= smallestRepeat, length <= largestRepeat,
                   parts[n...].contains(where: { ((read.hasPicture ? $0.held.picture : $0.held.soundSpan)?.end ?? 0) >= end }) {
                    found.append(Repeat(index: n, picture: picture?.start, sound: sound?.start, length: length))
                }
            }
            end = span.end
        }
        return found
    }

    /// Cut every repeat out of a package. How many were. Not under a player,
    /// which has the old lengths in mind: `busy` is asked again just before
    /// each cut is written, since reading a film through takes long enough
    /// for one to have been opened meanwhile.
    ///
    /// The package is read afresh after each cut. Read once, the second cut
    /// was worked out from where the first had since moved things.
    @discardableResult
    static func trimRepeats(in package: URL, unless busy: () -> Bool = { false }) -> Int {
        var cut = 0
        // A join is tried once: one that can't be cut cleanly is the player's
        // (`SeamSlip`), and one that has been is not cut twice.
        var tried: Set<String> = []
        for _ in 0..<mostRepeats {
            // Each cut holds whole segments in memory, and what Foundation
            // lends out is only given back as a pool drains: one for each,
            // or a long title's cuts were all held until the last.
            let went: Bool = autoreleasepool {
                guard let read = examine(package),
                      let found = repeats(read).first(where: { !tried.contains(read.parts[$0.index].file.lastPathComponent) })
                else { return false }
                tried.insert(read.parts[found.index].file.lastPathComponent)
                if trim(found, of: read, in: package, unless: busy) { cut += 1 }
                return true
            }
            if !went { break }
        }
        if cut > 0 { forget(package: package) }
        return cut
    }

    /// More joins than a download has restarts; a stop for the loop above.
    static let mostRepeats = 200

    /// Cut one repeat out. False, with every file as it was, when it can't be
    /// done without harm.
    private static func trim(_ found: Repeat, of read: Examination, in package: URL, unless busy: () -> Bool) -> Bool {
        let fragments = fragmentFiles(in: package)
        guard let initData = try? Data(contentsOf: fragments.initSegment) else { return false }
        let picture = track("vide", inInitSegment: initData), sound = audioTrack(inInitSegment: initData)
        let indexFile = fragments.initSegment.deletingLastPathComponent().appendingPathComponent(PackageIndex.fileName)
        let tracks = [picture, sound].compactMap { $0 }
        guard !tracks.isEmpty, picture == nil || found.picture != nil else { return false }

        // Back to where there is enough before the join for every file
        // from there to it.
        func start(_ n: Int) -> Double { (read.hasPicture ? read.parts[n].held.picture : read.parts[n].held.soundSpan)?.start ?? .infinity }
        let join = found.picture ?? found.sound ?? 0
        var first = found.index - 1
        while first > 0, (join - start(first)) / Double(found.index - first) < smallestPiece { first -= 1 }
        let count = found.index - first
        let from = start(first)
        guard (join - from) / Double(count) >= smallestPiece else { return false }

        let files = read.parts[first..<found.index].map(\.file)
        // The server leaves the sound out of a segment the title has none
        // for, closing credits say, and that plays: so may one made here.
        let quiet = read.hasPicture && read.parts[first..<found.index].contains { $0.held.sound.isEmpty }
        // Each track's samples in the order they are decoded, and how many
        // of the picture's come before each file.
        var seen: [Sample] = [], heard: [Sample] = [], opens: [Int] = []
        for file in files {
            guard let data = try? Data(contentsOf: file), let held = Self.samples(in: data, tracks: tracks) else { return false }
            opens.append(seen.count)
            seen += held.filter { $0.track.id == picture?.id }
            heard += held.filter { $0.track.id == sound?.id }
        }

        // Where the first telling stops. The picture first: it can only be
        // cut between two frames neither of which needs the other.
        var pictureEnds: Double?
        if let picture {
            guard let next = try? Data(contentsOf: read.parts[found.index].file),
                  let second = Self.samples(in: next, tracks: tracks)?.filter({ $0.track.id == picture.id }),
                  let keep = cut(seen, before: second) else { return false }
            pictureEnds = keep < seen.count ? Double(seen[keep].at) / picture.timescale : nil
            seen = Array(seen[..<keep])
            guard !seen.isEmpty else { return false }
        }
        // The second telling can open on a stretch the title has no sound for.
        if sound != nil {
            guard let limit = found.sound ?? pictureEnds ?? found.picture else { return false }
            heard = Array(heard.prefix { $0.middle < limit })
        }

        // Shared out among the files there were. With a picture, at places
        // in its decoding order: a file is then a run of frames as they were
        // decoded, with their times as they were.
        var edges: [Double] = []
        var pieces: [[Sample]] = []
        if picture != nil {
            guard let places = split(seen, into: count, opens: opens, from: from) else { return false }
            for n in 0..<count {
                pieces.append(Array(seen[places[n]..<(n + 1 < count ? places[n + 1] : seen.count)]))
                if n > 0 { edges.append(Double(seen[places[n]].at) / seen[places[n]].track.timescale) }
            }
        } else {
            let piece = (join - from) / Double(count)
            // Never past where the file began: see the writing below.
            edges = (1..<count).map { min(from + Double($0) * piece, start(first + $0)) }
            pieces = Array(repeating: [], count: count)
        }
        for n in 0..<count {
            let low = n == 0 ? -Double.infinity : edges[n - 1]
            let high = n == count - 1 ? Double.infinity : edges[n]
            pieces[n] += heard.filter { $0.middle >= low && $0.middle < high }
        }
        // Made and read back before any is written: a join half cut would
        // be worse than one left alone.
        var made: [Data] = []
        for piece in pieces {
            guard let data = segment(of: piece, tracks: tracks, quiet: quiet),
                  let back = Self.samples(in: data, tracks: tracks), back.count == piece.count,
                  zip(back, piece).allSatisfy({ $0.at == $1.at && $0.offset == $1.offset && $0.data.count == $1.data.count })
            else { return false }
            made.append(data)
        }
        guard var index = try? String(contentsOf: indexFile, encoding: .utf8),
              files.allSatisfy({ PackageIndex.entry(for: $0.lastPathComponent, in: index) != nil }),
              !busy() else { return false }
        // The last file first. Each new file begins no later than the old one
        // of its name did, so stopped part-way the old files before it and
        // the new ones from it hold everything between them, some of it
        // twice — a repeat, which the next look cuts. First to last, the same
        // stop left a hole nothing could fill. Each file's length goes in the
        // index as it is written; stopped between the two, `PackageIndex.settle`
        // puts it right from the file the next time the package is looked at.
        var whole = true
        for (file, data) in zip(files, made).reversed() {
            guard (try? data.write(to: file, options: .atomic)) != nil,
                  let changed = PackageIndex.index(index, settingLengthOf: file.lastPathComponent, to: data.count) else {
                whole = false
                break
            }
            index = changed
            try? index.write(to: indexFile, atomically: true, encoding: .utf8)
        }
        PackageIndex.settle(indexFile.deletingLastPathComponent())
        return whole
    }

    /// The most picture a cut may cost, in seconds. Frames coded to lean on
    /// the one after them go when that one goes; more than a few, and the
    /// join is better left to the player.
    static let mostLost = 0.25

    /// How many of a first telling's frames, in the order they are decoded,
    /// stay ahead of a second telling. Nil when no cut leaves both whole.
    ///
    /// Frames are not stored in the order they are shown. One shown between
    /// two others is stored after both, and can't be decoded without them: so
    /// what is kept is everything decoded before some frame, never a choice
    /// by when each is shown. Chosen that way (build 28), a frame was kept
    /// whose reference had gone, the ones after it were timed a frame early,
    /// and two that were nowhere else were dropped.
    static func cut(_ first: [Sample], before second: [Sample]) -> Int? {
        guard let opening = second.first, !first.isEmpty else { return nil }
        let scale = opening.track.timescale
        // The very same frame, decoded at the very same time: not a second
        // telling but the first carried on, in a file written by a cut here
        // that was stopped before the files ahead of it were (see `trim`).
        // What is before that frame is all that is wanted of them.
        if let same = first.firstIndex(where: { $0.at == opening.at }), same > 0,
           first[same].data == opening.data, first[same].offset == opening.offset {
            return same
        }
        guard opening.isKey else { return nil }
        // A picture sent on as it was (no encode) restarts on a key frame of
        // the file's own, and the first telling has that very frame: cut
        // there, the two tellings are the file again, to the byte, whatever
        // is coded around it. Looked for near where it should be, since a
        // still picture's key frames can all be alike.
        let near = first.indices.filter {
            first[$0].isKey && first[$0].data.count >= 16 && first[$0].data == opening.data
                && abs(Double(first[$0].shown &- opening.shown)) / scale < 1
        }
        if let same = near.min(by: { abs(first[$0].shown &- opening.shown) < abs(first[$1].shown &- opening.shown) }), same > 0 {
            return same
        }
        // Otherwise by when they are shown, and the second telling has to
        // stand by itself: nothing in it shown before its opening frame,
        // which would have leant on what is being cut away.
        let limit = Double(opening.shown) / scale
        guard second.allSatisfy({ $0.shown >= opening.shown }),
              let keep = first.firstIndex(where: { $0.shownMiddle >= limit }), keep > 0 else { return nil }
        // What is decoded after that frame and shown before it goes with it.
        let lost = first[keep...].filter { $0.shownMiddle < limit }.reduce(0.0) { $0 + Double($1.length) / scale }
        return lost <= mostLost ? keep : nil
    }

    /// Where to part `count` files' worth of picture, as places in its
    /// decoding order; the first is 0. Each as near its share as a clean
    /// place allows — one where everything before is shown before everything
    /// after — and never past `opens`, where the old file of that number
    /// began: see the order the files are written in.
    static func split(_ samples: [Sample], into count: Int, opens: [Int], from: Double) -> [Int]? {
        guard count >= 1, opens.count == count, let last = samples.last else { return nil }
        guard count > 1 else { return [0] }
        let scale = last.track.timescale
        let end = Double(last.at) / scale + Double(last.length) / scale
        let piece = (end - from) / Double(count)
        // The latest shown of all up to each place, and the earliest from it.
        var before = [Int64](repeating: .min, count: samples.count + 1)
        var after = [Int64](repeating: .max, count: samples.count + 1)
        for n in samples.indices { before[n + 1] = max(before[n], samples[n].shown) }
        for n in samples.indices.reversed() { after[n] = min(after[n + 1], samples[n].shown) }
        var places = [0]
        for n in 1..<count {
            let least = places[n - 1] + 1
            guard least < samples.count else { return nil }
            let wanted = from + Double(n) * piece
            let clean = (least..<samples.count).first { Double(samples[$0].at) / scale >= wanted && before[$0] < after[$0] }
            let place = min(clean ?? samples.count, max(opens[n], least))
            guard place < samples.count else { return nil }
            places.append(place)
        }
        return places
    }

    /// No file is left with less than this in it, in seconds.
    static let smallestPiece = 0.5

    /// One frame of picture or of sound, with its bytes.
    struct Sample {
        var track: Track
        /// When it is decoded, how long it lasts and how much later than it
        /// is decoded it is shown, in the track's own time.
        var at: Int64
        var length: UInt32
        var offset: Int32
        var flags: UInt32
        var data: Data
        /// When it is shown, in the track's own time. Not what a player shows
        /// it at, which the header may shift for the whole track alike.
        var shown: Int64 { at &+ Int64(offset) }
        /// A frame that needs no other to be decoded.
        var isKey: Bool { flags & 0x1_0000 == 0 }
        /// Its middle, in seconds: a sample is on the side most of it lies.
        var shownMiddle: Double { (Double(shown) + Double(length) / 2) / track.timescale }
        /// The same for sound, which is heard in the order it is stored.
        var middle: Double { shownMiddle }
    }

    /// Every sample in a segment, as ffmpeg lays one out; nil for one laid
    /// out in a way this doesn't know.
    static func samples(in data: Data, tracks: [Track]) -> [Sample]? {
        let bytes = [UInt8](data)
        var found: [Sample] = []
        var from = 0
        for moof in boxes(in: bytes, 0..<bytes.count) {
            defer { from = moof.body.upperBound }
            guard moof.type == "moof" else { continue }
            for traf in boxes(in: bytes, moof.body) where traf.type == "traf" {
                let parts = boxes(in: bytes, traf.body)
                guard parts.allSatisfy({ ["tfhd", "tfdt", "trun"].contains($0.type) }),
                      let tfhd = parts.first(where: { $0.type == "tfhd" }), tfhd.body.count >= 8,
                      let track = tracks.first(where: { $0.id == u32(bytes, tfhd.body.lowerBound + 4) }),
                      let tfdt = parts.first(where: { $0.type == "tfdt" }), tfdt.body.count >= 8
                else { return nil }
                let head = u32(bytes, tfhd.body.lowerBound) & 0xFF_FFFF
                // Offsets counted from the `moof`, not from the file.
                guard head & 0x2_0000 != 0, head & 0x1 == 0 else { return nil }
                var at = tfhd.body.lowerBound + 8
                if head & 0x2 != 0 { at += 4 }
                func usual(_ flag: UInt32) -> UInt32? {
                    guard head & flag != 0, at + 4 <= tfhd.body.upperBound else { return nil }
                    defer { at += 4 }
                    return u32(bytes, at)
                }
                let usualLength = usual(0x8) ?? track.defaultDuration
                let usualSize = usual(0x10), usualFlags = usual(0x20)
                var time: Int64
                if bytes[tfdt.body.lowerBound] == 1 {
                    guard tfdt.body.count >= 12 else { return nil }
                    time = Int64(bitPattern: u64(bytes, tfdt.body.lowerBound + 4))
                } else {
                    time = Int64(u32(bytes, tfdt.body.lowerBound + 4))
                }
                for trun in parts where trun.type == "trun" {
                    guard trun.body.count >= 12 else { return nil }
                    let flags = u32(bytes, trun.body.lowerBound) & 0xFF_FFFF, count = Int(u32(bytes, trun.body.lowerBound + 4))
                    guard flags & 0x1 != 0 else { return nil }
                    var media = from + Int(Int32(bitPattern: u32(bytes, trun.body.lowerBound + 8)))
                    var field = trun.body.lowerBound + 12
                    var firstFlags: UInt32?
                    if flags & 0x4 != 0 { firstFlags = u32(bytes, field); field += 4 }
                    let row = [UInt32(0x100), 0x200, 0x400, 0x800].filter { flags & $0 != 0 }.count * 4
                    guard count >= 0, row == 0 ? count <= bytes.count : count <= (trun.body.upperBound - field) / row else { return nil }
                    for n in 0..<count {
                        func next(_ flag: UInt32) -> UInt32? {
                            guard flags & flag != 0 else { return nil }
                            defer { field += 4 }
                            return u32(bytes, field)
                        }
                        let length = next(0x100) ?? usualLength
                        guard let size = (next(0x200) ?? usualSize).map(Int.init) else { return nil }
                        // The first one's own come before the run's usual.
                        let own = next(0x400)
                        guard let how = (n == 0 ? firstFlags : nil) ?? own ?? usualFlags else { return nil }
                        let offset = Int32(bitPattern: next(0x800) ?? 0)
                        guard media >= 0, media + size <= bytes.count else { return nil }
                        found.append(Sample(track: track, at: time, length: length, offset: offset, flags: how,
                                            data: Data(bytes[media..<(media + size)])))
                        media += size
                        time &+= Int64(length)
                    }
                }
            }
        }
        return found.isEmpty ? nil : found
    }

    /// A segment holding these samples and nothing else. Nil when a track
    /// would have none, which no player will start — unless it is the sound,
    /// and `quiet` says there is none there to have.
    static func segment(of samples: [Sample], tracks: [Track], quiet: Bool = false) -> Data? {
        var runs = tracks.map { track in samples.filter { $0.track.id == track.id } }
        if quiet, let picture = runs.first, !picture.isEmpty { runs.removeAll(where: \.isEmpty) }
        guard !runs.isEmpty, runs.allSatisfy({ !$0.isEmpty }) else { return nil }
        // Each sample lasts until the next is decoded, which is what puts the
        // next where it was: a run can cross from one file into another that
        // did not begin quite where the first ended.
        var lengths: [[UInt32]] = []
        for run in runs {
            var each: [UInt32] = []
            for (sample, next) in zip(run, run.dropFirst()) {
                let (length, over) = next.at.subtractingReportingOverflow(sample.at)
                guard !over, length > 0, length <= Int64(UInt32.max) else { return nil }
                each.append(UInt32(length))
            }
            lengths.append(each + [run[run.count - 1].length])
        }
        func moof(mediaAt start: Int) -> [UInt8] {
            var media = start
            // The 2 is this way of cutting: see `Segment.miscut`.
            var body = box("mfhd", be(0) + be(trimmerMark))
            for (run, lengths) in zip(runs, lengths) {
                var rows: [UInt8] = []
                for (sample, length) in zip(run, lengths) {
                    rows += be(length) + be(UInt32(sample.data.count)) + be(sample.flags) + be(UInt32(bitPattern: sample.offset))
                }
                let at = UInt64(bitPattern: run[0].at)
                body += box("traf",
                            box("tfhd", be(0x2_0000) + be(run[0].track.id))
                            + box("tfdt", be(0x100_0000) + be(UInt32(at >> 32)) + be(UInt32(truncatingIfNeeded: at)))
                            // Version 1: a sample can be shown before it is decoded.
                            + box("trun", be(0x100_0F01) + be(UInt32(run.count)) + be(UInt32(media)) + rows))
                media += run.reduce(0) { $0 + $1.data.count }
            }
            return box("moof", body)
        }
        var out = Data(box("styp", Array("msdh".utf8) + be(0) + Array("msdhmsix".utf8)))
        out.append(contentsOf: moof(mediaAt: moof(mediaAt: 0).count + 8))
        let media = runs.joined().reduce(0) { $0 + $1.data.count }
        out.append(contentsOf: be(UInt32(media + 8)) + Array("mdat".utf8))
        for sample in runs.joined() { out.append(sample.data) }
        return out
    }

    /// What a file cut here says for its number. Build 28 wrote 1, and cut
    /// by when frames are shown.
    static let trimmerMark: UInt32 = 2

    private static func box(_ type: String, _ body: [UInt8]) -> [UInt8] { be(UInt32(body.count + 8)) + Array(type.utf8) + body }
    private static func be(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }
}
