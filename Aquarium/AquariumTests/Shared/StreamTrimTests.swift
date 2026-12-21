//  A download the server's encode restarted in, going back over what it had
//  already sent: what is there twice is cut out, and nothing else is touched.

import XCTest
@testable import Aquarium

final class StreamTrimTests: XCTestCase {
    /// A package of segments named three seconds apart, whatever is in them,
    /// with an index that knows their lengths.
    private func package(_ segments: [[UInt8]], header: [UInt8] = StreamPackageFixture.initSegment) throws -> URL {
        let package = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID().uuidString).movpkg")
        let stream = package.appendingPathComponent("0-4000000-ABC")
        try FileManager.default.createDirectory(at: stream, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try Data(header).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
        var index = "<StreamInfo><MediaSegments>"
        for (n, bytes) in segments.enumerated() {
            let name = "(\(n * 3))_(0)_(3.00001).frag"
            try Data(bytes).write(to: stream.appendingPathComponent(name))
            index += #"<SEG Dur="3.0" Len="\#(bytes.count)" Off="0" PATH="\#(name)" SeqNum="\#(n)" URL="http://x/\#(n).mp4"/>"#
        }
        try (index + "</MediaSegments></StreamInfo>")
            .write(to: stream.appendingPathComponent(PackageIndex.fileName), atomically: true, encoding: .utf8)
        return package
    }

    /// An encode that has run on past the list by `drift` before a second one
    /// starts at the list's own time. The first segment makes up the drift a
    /// long encode builds up a little at a time.
    private func drifted(_ drift: Double, before: Int = 6, after: Int = 6) -> [[UInt8]] {
        (0..<before).map { StreamPackageFixture.encoded(from: $0 == 0 ? 0 : Double($0) * 3 + drift, seconds: $0 == 0 ? 3 + drift : 3, mark: UInt8($0)) }
            + (before..<(before + after)).map { StreamPackageFixture.encoded(from: Double($0) * 3, seconds: 3, mark: UInt8($0)) }
    }

    private func joins(_ package: URL) throws -> [(picture: Double, sound: Double)] {
        let parts = try XCTUnwrap(StreamSeams.examine(package)).parts.map(\.held)
        return try zip(parts, parts.dropFirst()).map {
            (try XCTUnwrap($1.picture).start - XCTUnwrap($0.picture).end, try XCTUnwrap($1.soundSpan).start - XCTUnwrap($0.soundSpan).end)
        }
    }

    private func assertMeets(_ package: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        for (n, join) in try joins(package).enumerated() {
            XCTAssertEqual(join.picture, 0, accuracy: 0.03, "picture at \(n)", file: file, line: line)
            XCTAssertEqual(join.sound, 0, accuracy: 0.03, "sound at \(n)", file: file, line: line)
        }
        let folder = StreamSeams.fragmentFiles(in: package).initSegment.deletingLastPathComponent()
        let index = try String(contentsOf: folder.appendingPathComponent(PackageIndex.fileName), encoding: .utf8)
        for segment in StreamSeams.fragmentFiles(in: package).segments {
            let size = try Data(contentsOf: segment).count
            let entry = try XCTUnwrap(index.components(separatedBy: "<SEG ").first { $0.contains(segment.lastPathComponent) })
            XCTAssertTrue(entry.contains("Len=\"\(size)\""), "the index has the length it is now", file: file, line: line)
        }
    }

    /// As on the phone (2026-12-21): 1.1 s of an episode there twice, which
    /// no check saw, and the sound 1.25 s off the picture from there on.
    func testAStretchThereTwiceIsSeenAndCutOut() throws {
        let made = try package(drifted(1.125))
        let read = try XCTUnwrap(StreamSeams.examine(made))
        XCTAssertEqual(StreamSeams.repeats(read).map(\.index), [6])
        XCTAssertEqual(try XCTUnwrap(StreamSeams.repeats(read).first).length, 1.125, accuracy: 0.03)
        let untouched = try StreamSeams.fragmentFiles(in: made).segments.enumerated().filter { $0.offset != 5 }.map { try Data(contentsOf: $0.element) }

        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1)
        try assertMeets(made)
        let after = StreamSeams.fragmentFiles(in: made).segments
        XCTAssertEqual(try after.enumerated().filter { $0.offset != 5 }.map { try Data(contentsOf: $0.element) }, untouched)
        let now = try XCTUnwrap(StreamSeams.examine(made))
        XCTAssertEqual(StreamSeams.faults(now), [])
        XCTAssertEqual(StreamSeams.damaged(now), [])
        XCTAssertEqual(StreamSeams.astray(now), [], "past the join or before it, nothing is out of place")
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0, "once")
    }

    /// What is kept is the samples themselves, in order, with their key
    /// frame, and none of what was cut is left in the file.
    func testWhatIsKeptIsUnharmed() throws {
        let made = try package(drifted(1.125))
        let file = StreamSeams.fragmentFiles(in: made).segments[5]
        let tracks = [StreamSeams.Track(id: 1, timescale: 16000, defaultDuration: 0), StreamSeams.Track(id: 2, timescale: 48000, defaultDuration: 0)]
        let before = try XCTUnwrap(StreamSeams.samples(in: Data(contentsOf: file), tracks: tracks))
        XCTAssertEqual(before.filter { $0.track.id == 1 }.count, 75)
        StreamSeams.trimRepeats(in: made)
        let data = try Data(contentsOf: file)
        let after = try XCTUnwrap(StreamSeams.samples(in: data, tracks: tracks))
        for id in [UInt32(1), 2] {
            let was = before.filter { $0.track.id == id }, now = after.filter { $0.track.id == id }
            XCTAssertLessThan(now.count, was.count)
            XCTAssertEqual(now.map(\.data), was.prefix(now.count).map(\.data))
            XCTAssertEqual(now.map(\.at), was.prefix(now.count).map(\.at))
            XCTAssertEqual(now.map(\.flags), was.prefix(now.count).map(\.flags))
        }
        XCTAssertEqual(after.first?.flags, 0x200_0000, "still opens on its key frame")
        // Bytes nothing points to, left in, had the sound drop out.
        let rows = after.count * 16, media = after.reduce(0) { $0 + $1.data.count }
        XCTAssertLessThan(data.count, rows + media + 300)
    }

    /// Fifty minutes in, it goes back further than a segment is long. No
    /// file may be left with nothing in it: a package with one never starts.
    func testARepeatLongerThanASegmentLeavesNoneEmpty() throws {
        for drift in [3.0, 3.5, 6.1, 7.4] {
            let made = try package(drifted(drift))
            XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1, "\(drift)")
            try assertMeets(made)
            let read = try XCTUnwrap(StreamSeams.examine(made))
            XCTAssertEqual(StreamSeams.faults(read), [])
            XCTAssertEqual(StreamSeams.damaged(read), [])
            XCTAssertEqual(StreamSeams.astray(read), [])
            for part in read.parts {
                let picture = try XCTUnwrap(part.held.picture)
                XCTAssertGreaterThan(picture.end - picture.start, 0.4)
            }
        }
    }

    /// Over closing credits with no sound, as in one of the episodes: the
    /// server leaves the sound out of those segments, and it is still cut.
    func testARepeatOverASilentStretchIsCutOut() throws {
        var segments = drifted(1.125)
        for n in 3..<9 {
            let start = Double(n) * 3 + (n < 6 ? 1.125 : 0)
            segments[n] = StreamPackageFixture.encoded(from: start, seconds: 3, mark: UInt8(n), sound: false)
        }
        let made = try package(segments)
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1)
        let read = try XCTUnwrap(StreamSeams.examine(made))
        XCTAssertEqual(StreamSeams.repeats(read), [])
        XCTAssertEqual(StreamSeams.faults(read), [])
        XCTAssertEqual(StreamSeams.astray(read), [])
        XCTAssertEqual(try XCTUnwrap(read.parts[5].held.picture).end, 18, accuracy: 0.03)
    }

    /// An hour in, the stream is seconds past its list, and a segment asked
    /// for again comes at the list's time. Taken because it had the sound the
    /// one there lacked, it repeated 2.9 s and left out the next 2.9 (seen on
    /// the phone, 2026-12-21).
    func testACopyFromAnotherTimeIsNotPutInForItsSound() throws {
        var segments = drifted(2.9)
        segments[3] = StreamPackageFixture.encoded(from: 11.9, seconds: 3, mark: 3, sound: false)
        let made = try package(segments)
        let silent = try XCTUnwrap(StreamSeams.damaged(in: made).first)
        XCTAssertEqual(silent.file.lastPathComponent, "(9)_(0)_(3.00001).frag")
        XCTAssertFalse(StreamSeams.replace(silent, with: Data(StreamPackageFixture.encoded(from: 9, seconds: 3, mark: 9))))
        XCTAssertFalse(StreamSeams.replace(silent, with: Data(StreamPackageFixture.encoded(from: 9, seconds: 6, mark: 9))))
        XCTAssertTrue(StreamSeams.replace(silent, with: Data(StreamPackageFixture.encoded(from: 11.9, seconds: 3, mark: 9))))
        XCTAssertEqual(StreamSeams.damaged(in: made), [])
    }

    /// The last sliver starting back in what went before it is how a
    /// restarted encode ends; cutting back to it would lose the ending. Nor
    /// is it a reason to call the segments before it out of place, which had
    /// 361 good ones of an episode asked for again.
    func testTheLastSliverIsLeftAlone() throws {
        var segments: [[UInt8]] = []
        for n in 0..<8 {
            let start: Double = Double(n) * 3 + (n < 2 ? 0 : 1.2)
            segments.append(StreamPackageFixture.encoded(from: start, seconds: n == 1 ? 4.2 : 3, mark: UInt8(n)))
        }
        segments.append(StreamPackageFixture.encoded(from: 20.2, seconds: 3, mark: 8))
        let made = try package(segments)
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0)
        XCTAssertEqual(StreamSeams.astray(try XCTUnwrap(StreamSeams.examine(made))), [])
    }

    /// An encoder's priming, a sound a few hundredths over: the player's.
    func testAnOrdinaryJoinIsLeftAlone() throws {
        XCTAssertEqual(StreamSeams.trimRepeats(in: try package(drifted(0.05))), 0)
        XCTAssertEqual(StreamSeams.trimRepeats(in: try package(drifted(0))), 0)
    }

    /// Laid out some other way, it is left as it was.
    func testASegmentItCannotReadIsNotTouched() throws {
        var segments = drifted(1.125)
        segments[5] = StreamPackageFixture.segment(audioStart: Int64(16.125 * 48000), frames: 141)
        let made = try package(segments)
        let files = StreamSeams.fragmentFiles(in: made).segments
        let before = try files.map { try Data(contentsOf: $0) }
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    /// One not yet cut out — no server, so not looked over — is still a join
    /// the player re-anchors at. Counted as the last sliver wherever it was,
    /// it was a join nobody had heard of.
    func testThePlayerKnowsOfOneNotYetCutOut() async throws {
        let made = try package(drifted(1.125))
        let read = await StreamSeams.seams(inPackage: made)
        let seam = try XCTUnwrap(read?.seams.first { $0.overlap > 1 })
        XCTAssertEqual(seam.overlap, 1.125, accuracy: 0.03)
        var slip = SeamSlip(seams: read?.seams ?? [])
        XCTAssertFalse(slip.advance(to: 18))
        XCTAssertTrue(stride(from: 18.5, through: 21, by: 0.5).contains { slip.advance(to: $0) })
        StreamSeams.trimRepeats(in: made)
        let now = await StreamSeams.seams(inPackage: made)
        XCTAssertEqual(now?.seams.filter { abs($0.overlap) > SeamSlip.tolerableEarly }, [])
    }

    // MARK: Frames stored in another order than they are shown

    private typealias Frame = StreamPackageFixture.Frame

    private func coded(_ frames: [Frame], decodedFrom: Int, shown: Range<Int>) -> [UInt8] {
        StreamPackageFixture.coded(frames, decodedFrom: decodedFrom, soundFrom: Double(shown.lowerBound) / 25,
                                   soundSeconds: Double(shown.count) / 25)
    }

    /// A conversion of a film with frames drawn from the ones either side,
    /// 75 to a segment, each segment beginning on a key frame: the first
    /// telling `drift` frames late by the time a second starts, at segment
    /// `before`, where the list says. `run`: how many frames to each one
    /// that the rest of its run are drawn from.
    private func reencoded(drift: Int, before: Int = 6, after: Int = 4, run: Int = 3) -> [[UInt8]] {
        let first = (0..<before).map { k -> [UInt8] in
            let shown = (k == 0 ? 0 : 75 * k + drift)..<(75 * (k + 1) + drift)
            return coded(StreamPackageFixture.stored(shown, mark: 1, run: run), decodedFrom: shown.lowerBound, shown: shown)
        }
        let second = (before..<(before + after)).map { k -> [UInt8] in
            let shown = (75 * k)..<(75 * (k + 1))
            return coded(StreamPackageFixture.stored(shown, mark: 2, run: run), decodedFrom: shown.lowerBound, shown: shown)
        }
        return first + second
    }

    /// A film sent on as it is, a key frame every second, its groups "open":
    /// the two frames shown before each key frame are stored after it. Cut
    /// at its own key frames, the first telling `drift` frames late (whole
    /// seconds) and the second from the key frame at the list's time — its
    /// frames the film's own again, unless `mark` says it was made afresh.
    private func rewrapped(drift: Int, before: Int = 6, after: Int = 4, mark: UInt8 = 0) -> (segments: [[UInt8]], film: [Frame]) {
        var film: [Frame] = [], place: [Int: Int] = [:]
        for key in stride(from: 0, to: 75 * (before + after), by: 25) {
            place[key] = film.count
            film += StreamPackageFixture.stored(key..<(key + 25), leading: true)
        }
        func segment(_ shown: Range<Int>, mark: UInt8) -> [UInt8] {
            let from = place[shown.lowerBound] ?? 0, to = place[shown.upperBound] ?? film.count
            return coded(film[from..<to].map { Frame(shown: $0.shown, isKey: $0.isKey, mark: mark) }, decodedFrom: from, shown: shown)
        }
        let first = (0..<before).map { segment(($0 == 0 ? 0 : 75 * $0 + drift)..<(75 * ($0 + 1) + drift), mark: 0) }
        let second = (before..<(before + after)).map { segment((75 * $0)..<(75 * ($0 + 1)), mark: mark) }
        return (first + second, film)
    }

    /// Each segment's pictures as they are stored.
    private func pictures(_ package: URL) throws -> [[StreamSeams.Sample]] {
        let files = StreamSeams.fragmentFiles(in: package)
        let header = try Data(contentsOf: files.initSegment)
        let tracks = [StreamSeams.track("vide", inInitSegment: header), StreamSeams.audioTrack(inInitSegment: header)].compactMap { $0 }
        return try files.segments.map { file in
            try XCTUnwrap(StreamSeams.samples(in: try Data(contentsOf: file), tracks: tracks)).filter { $0.track.id == 1 }
        }
    }

    private func frame(_ sample: StreamSeams.Sample) -> Int {
        let bytes = [UInt8](sample.data)
        return Int(bytes[1]) | Int(bytes[2]) << 8
    }

    /// Which sample it is, when it is decoded and when shown: all a decoder
    /// goes by.
    private func told(_ samples: [StreamSeams.Sample]) -> [String] {
        samples.map { "\([UInt8]($0.data.prefix(4))) at \($0.at) shown \($0.shown)" }
    }

    /// What a decoder needs of a package: each frame decoded after the one
    /// before it, and no two shown at once.
    private func assertDecodes(_ package: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let all = try pictures(package).flatMap { $0 }
        for (a, b) in zip(all, all.dropFirst()) {
            XCTAssertLessThan(a.at, b.at, "decoded in order", file: file, line: line)
        }
        XCTAssertEqual(Set(all.map(\.shown)).count, all.count, "none shown at another's time", file: file, line: line)
    }

    /// As most films on the phone are (173 of 177 sent on as they were,
    /// 2026-12-21): cut by when frames are shown, one was kept whose
    /// reference had gone, the ones after it were a frame early, and two
    /// that were nowhere else were dropped. What is kept is what was
    /// decoded before the first frame of the second telling's time.
    func testFramesStoredOutOfOrderAreCutInTheOrderTheyAreDecoded() throws {
        let made = try package(reencoded(drift: 28))
        let before = try pictures(made)
        let files = StreamSeams.fragmentFiles(in: made).segments
        let untouched = try files.enumerated().filter { $0.offset != 5 }.map { try Data(contentsOf: $0.element) }

        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1)
        let after = try pictures(made)
        XCTAssertEqual(try files.enumerated().filter { $0.offset != 5 }.map { try Data(contentsOf: $0.element) }, untouched)
        XCTAssertEqual(told(after[5]), Array(told(before[5]).prefix(after[5].count)),
                       "every frame kept has before it all that were before it: none is left without what it is drawn from")
        // Frame 451 is stored ahead of 449 and 450, which are drawn from it.
        // It is the second telling's now, so 449 can't be kept: one frame.
        XCTAssertEqual(Set(403..<450).subtracting(after[5].map(frame)).sorted(), [449])
        try assertDecodes(made)
        let now = try XCTUnwrap(StreamSeams.examine(made))
        XCTAssertEqual(StreamSeams.repeats(now), [])
        XCTAssertEqual(StreamSeams.faults(now), [])
        XCTAssertFalse(now.parts.contains { $0.held.isMiscut })
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0, "once")
    }

    /// The same with more there twice than a segment holds: shared among
    /// three files, each a run of frames as they were decoded, parted where
    /// nothing on one side is shown among those on the other.
    func testFramesStoredOutOfOrderAreSharedOutWhole() throws {
        let made = try package(reencoded(drift: 153))
        let before = try pictures(made)
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1)
        let after = try pictures(made)
        let shared = Array(after[3...5])
        XCTAssertEqual(told(shared.flatMap { $0 }), Array(told(before[3]).prefix(shared.reduce(0) { $0 + $1.count })),
                       "with the times they had: a file starts where its first frame was decoded")
        XCTAssertEqual(Set(378..<450).subtracting(shared.flatMap { $0 }.map(frame)).sorted(), [448, 449])
        for (a, b) in zip(shared, shared.dropFirst()) {
            XCTAssertGreaterThan(a.count, 10)
            XCTAssertLessThan(try XCTUnwrap(a.map(\.shown).max()), try XCTUnwrap(b.map(\.shown).min()), "a clean place to part them")
        }
        try assertDecodes(made)
        let now = try XCTUnwrap(StreamSeams.examine(made))
        XCTAssertEqual(StreamSeams.repeats(now), [])
        XCTAssertEqual(StreamSeams.faults(now), [])
        XCTAssertEqual(StreamSeams.astray(now), [])
    }

    /// A film sent on as it is restarts on one of its own key frames, and
    /// the first telling has that frame: cut there, the film is whole again
    /// to the byte — the frames stored after the key frame and shown before
    /// it too, which the first telling's end can't be cut around by time.
    func testAFilmSentOnAsItIsIsCutAtItsOwnKeyFrame() throws {
        for drift in [25, 175] {
            let (segments, film) = rewrapped(drift: drift)
            let made = try package(segments)
            XCTAssertEqual(StreamSeams.repeats(try XCTUnwrap(StreamSeams.examine(made))).count, 1, "\(drift)")
            XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1, "\(drift)")
            let all = try pictures(made).flatMap { $0 }
            XCTAssertEqual(all.map(frame), film.map(\.shown), "every frame once, in the order the film has them (\(drift))")
            XCTAssertEqual(all.map(\.at), (0..<film.count).map { Int64($0) * StreamPackageFixture.frameTicks })
            try assertDecodes(made)
            XCTAssertEqual(StreamSeams.faults(try XCTUnwrap(StreamSeams.examine(made))), [])
            XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0)
        }
    }

    /// A second telling that opens on frames drawn from the first — and is
    /// not the first's own frames — can't be joined to it anywhere: left
    /// byte for byte, for the player to step over (`SeamSlip`).
    func testASecondTellingThatLeansOnTheFirstIsLeftAlone() throws {
        let made = try package(rewrapped(drift: 25, mark: 2).segments)
        let files = StreamSeams.fragmentFiles(in: made).segments
        let before = try files.map { try Data(contentsOf: $0) }
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual(StreamSeams.repeats(try XCTUnwrap(StreamSeams.examine(made))).count, 1, "still known of")
    }

    /// Eleven frames drawn from one stored ahead of them: a cut there would
    /// cost ten, and that is worse than the join.
    func testACutThatWouldCostTooManyFramesIsNotMade() throws {
        let made = try package(reencoded(drift: 28, run: 12))
        let files = StreamSeams.fragmentFiles(in: made).segments
        let before = try files.map { try Data(contentsOf: $0) }
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    /// Stopped between two of the files a cut is shared among — the app
    /// closed, the phone out of power — what is there is some of it twice
    /// and none of it missing, and the next look finishes it. Written first
    /// file to last, the same stop left four seconds nothing could fill.
    func testACutStoppedPartWayLeavesNothingMissing() throws {
        for reorder in [true, false] {
            let made = try package(reorder ? reencoded(drift: 153) : drifted(6.1))
            let files = StreamSeams.fragmentFiles(in: made).segments
            let before = try files.map { try Data(contentsOf: $0) }
            let whole = try package(reorder ? reencoded(drift: 153) : drifted(6.1))
            XCTAssertEqual(StreamSeams.trimRepeats(in: whole), 1)

            // The middle of the three can't be written: a folder in its place.
            let stopped = StreamSeams.trimRepeats(in: made) {
                try? FileManager.default.removeItem(at: files[4])
                try? FileManager.default.createDirectory(at: files[4].appendingPathComponent("in the way"), withIntermediateDirectories: true)
                return false
            }
            XCTAssertEqual(stopped, 0)
            try FileManager.default.removeItem(at: files[4])
            try before[4].write(to: files[4])
            XCTAssertEqual(try Data(contentsOf: files[3]), before[3], "the first is not written before the last")
            XCTAssertNotEqual(try Data(contentsOf: files[5]), before[5])
            let left = try XCTUnwrap(StreamSeams.examine(made))
            XCTAssertFalse(StreamSeams.faults(left).contains { if case .missing = $0 { true } else { false } }, "\(reorder)")

            XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1, "\(reorder)")
            XCTAssertEqual(told(try pictures(made).flatMap { $0 }), told(try pictures(whole).flatMap { $0 }),
                           "as if it had never been stopped (\(reorder))")
            let now = try XCTUnwrap(StreamSeams.examine(made))
            XCTAssertEqual(StreamSeams.repeats(now), [])
            XCTAssertEqual(StreamSeams.faults(now), [])
            if !reorder { try assertMeets(made) }
        }
    }

    /// A film opened while its download was being read through: nothing is
    /// written under the player.
    func testNothingIsWrittenOnceThePlayerHasIt() throws {
        let made = try package(drifted(1.125))
        let files = StreamSeams.fragmentFiles(in: made).segments
        let before = try files.map { try Data(contentsOf: $0) }
        XCTAssertEqual(StreamSeams.trimRepeats(in: made) { true }, 0)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    /// Two restarts in one download, each cut from the package as the cut
    /// before it left it.
    func testSeveralRepeatsAreEachCutOut() throws {
        var segments = drifted(1.125, before: 6, after: 6)
        // A second conversion that drifts too, and a third at the list's time.
        for n in 7..<12 { segments[n] = StreamPackageFixture.encoded(from: Double(n) * 3 + 0.75, seconds: 3, mark: UInt8(n)) }
        segments[6] = StreamPackageFixture.encoded(from: 18, seconds: 3.75, mark: 6)
        segments += (12..<16).map { StreamPackageFixture.encoded(from: Double($0) * 3, seconds: 3, mark: UInt8($0)) }
        let made = try package(segments)
        XCTAssertEqual(StreamSeams.repeats(try XCTUnwrap(StreamSeams.examine(made))).map(\.index), [6, 12])
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 2)
        try assertMeets(made)
        XCTAssertEqual(StreamSeams.faults(try XCTUnwrap(StreamSeams.examine(made))), [])
    }

    /// Run starts written the short way, four bytes each.
    func testShortRunTimesAreRead() throws {
        var segments = drifted(1.125)
        for n in 0..<6 {
            let start: Double = n == 0 ? 0 : Double(n) * 3 + 1.125
            segments[n] = StreamPackageFixture.encoded(from: start, seconds: n == 0 ? 4.125 : 3, mark: UInt8(n), shortTimes: true)
        }
        let made = try package(segments)
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1)
        try assertMeets(made)
        XCTAssertEqual(StreamSeams.faults(try XCTUnwrap(StreamSeams.examine(made))), [])
    }

    /// A title with no picture at all.
    func testSoundAloneIsCutOut() throws {
        var segments: [[UInt8]] = []
        for n in 0..<12 {
            let drift: Double = n > 0 && n < 6 ? 1.125 : 0
            let seconds: Double = n == 0 ? 4.125 : 3
            segments.append(StreamPackageFixture.encoded(from: Double(n) * 3 + drift, seconds: seconds, mark: UInt8(n), picture: false))
        }
        let made = try package(segments, header: StreamPackageFixture.soundOnlyInitSegment)
        XCTAssertEqual(StreamSeams.repeats(try XCTUnwrap(StreamSeams.examine(made))).map(\.index), [6])
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 1)
        let parts = try XCTUnwrap(StreamSeams.examine(made)).parts.map(\.held)
        for (a, b) in zip(parts, parts.dropFirst()) {
            let gap: Double = try XCTUnwrap(b.soundSpan).start - XCTUnwrap(a.soundSpan).end
            XCTAssertEqual(gap, 0, accuracy: 0.03)
        }
        XCTAssertEqual(StreamSeams.trimRepeats(in: made), 0)
    }

    /// A sample lasts until the next is decoded, whatever it said of itself:
    /// so a run crossing a place where the times step keeps every frame's.
    func testASegmentMadeHereKeepsEachFramesTime() throws {
        let header = Data(StreamPackageFixture.initSegment)
        let picture = try XCTUnwrap(StreamSeams.track("vide", inInitSegment: header))
        let samples = [Int64(0), 640, 1920, 2560].enumerated().map {
            StreamSeams.Sample(track: picture, at: $0.element, length: 640, offset: 1280, flags: $0.offset == 0 ? 0x200_0000 : 0x101_0000,
                               data: Data([UInt8](repeating: UInt8($0.offset), count: 20)))
        }
        let made = try XCTUnwrap(StreamSeams.segment(of: samples, tracks: [picture]))
        XCTAssertEqual(StreamSeams.samples(in: made, tracks: [picture])?.map(\.at), [0, 640, 1920, 2560])
        // Two decoded at once can't be written.
        var twice = samples
        twice[2].at = 640
        XCTAssertNil(StreamSeams.segment(of: twice, tracks: [picture]))
    }

    /// Times and lengths that can't be: read without the sums running over,
    /// which stopped the app.
    func testImpossibleTimesAreReadWithoutRunningOver() throws {
        let header = Data(StreamPackageFixture.initSegment)
        let tracks = [try XCTUnwrap(StreamSeams.track("vide", inInitSegment: header)), try XCTUnwrap(StreamSeams.audioTrack(inInitSegment: header))]
        var bytes = StreamPackageFixture.encoded(from: 3, seconds: 3, mark: 1)
        // The picture run starts at the end of time, and each frame lasts as
        // long as four bytes can say.
        let moof = Data(bytes)
        let tfdt = try XCTUnwrap(moof.range(of: Data("tfdt".utf8))).upperBound + 4
        bytes.replaceSubrange(tfdt..<(tfdt + 8), with: [0x7F] + [UInt8](repeating: 0xFF, count: 7))
        let tfhd = try XCTUnwrap(moof.range(of: Data("tfhd".utf8))).upperBound + 8
        bytes.replaceSubrange(tfhd..<(tfhd + 4), with: [UInt8](repeating: 0xFF, count: 4))
        let read = try XCTUnwrap(StreamSeams.samples(in: Data(bytes), tracks: tracks))
        XCTAssertEqual(read.filter { $0.track.id == 1 }.count, 75)
        _ = read.map { ($0.shown, $0.shownMiddle) }

        var segments = drifted(1.125)
        segments[5] = bytes
        let made = try package(segments)
        _ = StreamSeams.trimRepeats(in: made)
        _ = StreamSeams.examine(made).map(StreamSeams.faults)
    }

    // MARK: What build 28 cut wrongly

    /// Build 28's cut of a film whose frames are stored out of order: the
    /// frame the last two were drawn from taken out from before them, and
    /// they a frame early, on top of another's time. Found, so the title is
    /// downloaded again; a cut of its that did no harm is not, nor anything
    /// the server sent or this build cut.
    func testWhatBuild28CutWronglyIsFound() throws {
        let shown = 403..<478
        let stored = StreamPackageFixture.stored(shown, mark: 1)
        var all: [(frame: Frame, offset: Int32)] = []
        for (n, frame) in stored.enumerated() {
            let late: Int = frame.shown + 2 - shown.lowerBound - n
            all.append((frame, Int32(late * 640)))
        }
        // As that build chose: every frame shown before the second telling.
        let kept = all.filter { $0.frame.shown < 448 }
        XCTAssertNotEqual(kept.map(\.frame), Array(stored.prefix(kept.count)), "one from the middle went")
        var segments = reencoded(drift: 28)
        segments[5] = StreamPackageFixture.cutByBuild28(kept, decodedFrom: shown.lowerBound)
        let harmed = try XCTUnwrap(StreamSeams.examine(try package(segments)))
        XCTAssertEqual(harmed.parts.map(\.held.isMiscut), [false, false, false, false, false, true, false, false, false, false])
        XCTAssertTrue(StreamSeams.faults(harmed).contains { if case .miscut = $0 { true } else { false } })

        // Cut where nothing was drawn from what went: no harm, and none found.
        let clean = Array(all.prefix(46))
        segments[5] = StreamPackageFixture.cutByBuild28(clean, decodedFrom: shown.lowerBound)
        let unharmed = try XCTUnwrap(StreamSeams.examine(try package(segments)))
        XCTAssertFalse(unharmed.parts.contains { $0.held.isMiscut })

        // As the server sent it, repeat and all.
        let sent = try XCTUnwrap(StreamSeams.examine(try package(reencoded(drift: 28))))
        XCTAssertFalse(sent.parts.contains { $0.held.isMiscut })
    }
}
