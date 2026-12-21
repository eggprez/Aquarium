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
    /// which has the old lengths in mind.
    @discardableResult
    static func trimRepeats(in package: URL) -> Int {
        guard let read = examine(package),
              let initData = try? Data(contentsOf: fragmentFiles(in: package).initSegment) else { return 0 }
        let picture = track("vide", inInitSegment: initData), sound = audioTrack(inInitSegment: initData)
        let indexFile = fragmentFiles(in: package).initSegment.deletingLastPathComponent().appendingPathComponent(PackageIndex.fileName)
        var cut = 0
        for found in repeats(read) {
            var limits: [UInt32: Double] = [:]
            if let picture, let at = found.picture { limits[picture.id] = at }
            // The second telling can open on a stretch the title has no sound for.
            if let sound, let at = found.sound ?? found.picture { limits[sound.id] = at }
            let tracks = [picture, sound].compactMap { $0 }
            guard limits.count == tracks.count else { continue }

            // Back to where there is enough before the join for every file
            // from there to it.
            func start(_ n: Int) -> Double { (read.hasPicture ? read.parts[n].held.picture : read.parts[n].held.soundSpan)?.start ?? .infinity }
            let join = found.picture ?? found.sound ?? 0
            var first = found.index - 1
            while first > 0, (join - start(first)) / Double(found.index - first) < smallestPiece { first -= 1 }
            let count = found.index - first
            let from = start(first), piece = (join - from) / Double(count)
            guard piece >= smallestPiece else { continue }

            let files = read.parts[first..<found.index].map(\.file)
            var samples: [Sample] = []
            var laidOut = true
            // The server leaves the sound out of a segment the title has none
            // for, closing credits say, and that plays: so may one made here.
            let quiet = read.hasPicture && read.parts[first..<found.index].contains { $0.held.sound.isEmpty }
            for file in files {
                guard let data = try? Data(contentsOf: file), let held = Self.samples(in: data, tracks: tracks) else {
                    laidOut = false
                    break
                }
                samples += held
            }
            guard laidOut else { continue }
            samples = samples.filter { $0.middle < limits[$0.track.id] ?? 0 }
            // Made and read back before any is written: a join half cut would
            // be worse than one left alone.
            var made: [Data] = []
            for n in 0..<count {
                let low = n == 0 ? -Double.infinity : from + Double(n) * piece
                let high = n == count - 1 ? Double.infinity : from + Double(n + 1) * piece
                guard let data = segment(of: samples.filter { $0.middle >= low && $0.middle < high }, tracks: tracks, quiet: quiet) else { break }
                made.append(data)
            }
            guard made.count == count, var index = try? String(contentsOf: indexFile, encoding: .utf8) else { continue }
            for (file, data) in zip(files, made) {
                guard let changed = PackageIndex.index(index, settingLengthOf: file.lastPathComponent, to: data.count) else {
                    laidOut = false
                    break
                }
                index = changed
            }
            guard laidOut else { continue }
            for (file, data) in zip(files, made) where laidOut {
                laidOut = (try? data.write(to: file, options: .atomic)) != nil
            }
            // Stopped part-way, `PackageIndex.settle` puts the lengths right
            // from the files the next time the package is looked at.
            if laidOut { try? index.write(to: indexFile, atomically: true, encoding: .utf8) }
            PackageIndex.settle(indexFile.deletingLastPathComponent())
            if laidOut { cut += 1 }
        }
        if cut > 0 { forget(package: package) }
        return cut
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
        /// Its middle, in seconds: a sample is on the side most of it lies.
        var middle: Double { (Double(at + Int64(offset)) + Double(length) / 2) / track.timescale }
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
                    guard count >= 0, field + count * row <= trun.body.upperBound else { return nil }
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
                        time += Int64(length)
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
        func moof(mediaAt start: Int) -> [UInt8] {
            var media = start
            var body = box("mfhd", be(0) + be(1))
            for run in runs {
                var rows: [UInt8] = []
                for sample in run {
                    rows += be(sample.length) + be(UInt32(sample.data.count)) + be(sample.flags) + be(UInt32(bitPattern: sample.offset))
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

    private static func box(_ type: String, _ body: [UInt8]) -> [UInt8] { be(UInt32(body.count + 8)) + Array(type.utf8) + body }
    private static func be(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }
}
