//  A download the server's encode restarted in, going back over what it had
//  already sent: what is there twice is cut out, and nothing else is touched.

import XCTest
@testable import Aquarium

final class StreamTrimTests: XCTestCase {
    /// A package of segments named three seconds apart, whatever is in them,
    /// with an index that knows their lengths.
    private func package(_ segments: [[UInt8]]) throws -> URL {
        let package = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID().uuidString).movpkg")
        let stream = package.appendingPathComponent("0-4000000-ABC")
        try FileManager.default.createDirectory(at: stream, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try Data(StreamPackageFixture.initSegment).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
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
}
