//  The seams an interrupted transcode leaves in a download, read back out of
//  fragmented MP4, and the tally that decides when the player re-anchors.

import XCTest
@testable import Aquarium

final class StreamSeamsTests: XCTestCase {
    // MARK: Building a package

    private var initSegment: [UInt8] { StreamPackageFixture.initSegment }
    private func segment(audioStart start: Int64, frames: UInt32) -> [UInt8] {
        StreamPackageFixture.segment(audioStart: start, frames: frames)
    }

    private func package(_ segments: [[UInt8]]) throws -> URL {
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent("seams-\(UUID().uuidString).movpkg")
        let stream = package.appendingPathComponent("0-4000000-ABC")
        try FileManager.default.createDirectory(at: stream, withIntermediateDirectories: true)
        try Data(initSegment).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
        for (n, bytes) in segments.enumerated() {
            try Data(bytes).write(to: stream.appendingPathComponent("(\(n * 3))_(0)_(3.003).frag"))
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        return package
    }

    // MARK: Reading it

    // MARK: What a file may say of itself

    private func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    /// A box may give its length as a 64-bit number. One as long as a number
    /// can be, anywhere but the very start, overflowed the sum that checked
    /// it and stopped the app; the repair sweep reads segments at launch.
    func testABoxLongerThanAnyFileIsWhereReadingStops() {
        let free = be32(8) + Array("free".utf8)
        let endless = be32(1) + Array("mdat".utf8) + [0x7F] + [UInt8](repeating: 0xFF, count: 7) + [1, 2, 3, 4]
        let found = StreamSeams.boxes(in: free + endless, 0..<(free.count + endless.count))
        XCTAssertEqual(found.map(\.type), ["free"])
        let larger = be32(1) + Array("mdat".utf8) + [UInt8](repeating: 0xFF, count: 8)
        XCTAssertEqual(StreamSeams.boxes(in: free + larger, 0..<(free.count + larger.count)).map(\.type), ["free"],
                       "nor one past what a signed number holds")
        XCTAssertEqual(StreamSeams.boxes(in: endless, 0..<endless.count).map(\.type), [], "nor first in the file")
        // A 64-bit length that fits is still read.
        let fits = be32(1) + Array("mdat".utf8) + [UInt8](repeating: 0, count: 7) + [20] + [1, 2, 3, 4]
        let read = StreamSeams.boxes(in: free + fits, 0..<(free.count + fits.count))
        XCTAssertEqual(read.map(\.type), ["free", "mdat"])
        XCTAssertEqual(read.last?.body, 24..<28)
    }

    /// A fragment may say it starts at any 64-bit time. With a hole in it,
    /// the hole's end was worked out with a sum that could not wrap.
    func testAFragmentAtTheEndOfTimeDoesNotStopTheApp() throws {
        let made = try package([
            segment(audioStart: 0, frames: 141),
            StreamPackageFixture.segment(audioStart: Int64.max - 50 * 1024, frames: 121,
                                         long: (frame: 100, length: 21_008), picture: 0..<3000, noPicture: true),
        ])
        _ = StreamSeams.scan(StreamSeams.fragmentFiles(in: made))
        _ = StreamSeams.cutShort(in: made)
    }

    /// The lengths in a fault come from the file. One too large for a whole
    /// number stopped the app as the Downloads page wrote its line.
    func testAFaultOfAnyLengthCanBeDescribed() {
        for seconds in [1e19, 1e300, .infinity, .nan, -1e19] {
            XCTAssertNotNil(StreamSeams.describe([.missing(at: seconds, seconds: seconds)]), "\(seconds)")
            XCTAssertNotNil(StreamSeams.describe([.repeated(at: 10, seconds: seconds)]))
            XCTAssertNotNil(StreamSeams.describe([.endsEarly(seconds: seconds)]))
            XCTAssertNotNil(StreamSeams.describe([.cutOff(at: seconds), .cutOff(at: seconds)]))
        }
        XCTAssertEqual(StreamSeams.describe([.missing(at: 3852, seconds: 12)]), "About 12 seconds missing at 1:04:12")
    }

    func testInitSegmentNamesTheSoundTrack() {
        XCTAssertEqual(StreamSeams.audioTrack(inInitSegment: Data(initSegment)),
                       StreamSeams.Track(id: 2, timescale: 48000, defaultDuration: 0))
        XCTAssertNil(StreamSeams.audioTrack(inInitSegment: Data([0, 1, 2, 3])))
    }

    func testFragmentNamesSortByTheirStart() throws {
        XCTAssertEqual(StreamSeams.startTime(ofFragmentNamed: "(126.793)_(0)_(7.92501).frag"), 126.793)
        XCTAssertNil(StreamSeams.startTime(ofFragmentNamed: "StreamInfoBoot.xml"))
        // 0, 3, … 30: by number, where a sort by name would put 12 before 3.
        let made = try package((0..<11).map { segment(audioStart: Int64($0) * 144_000, frames: 1) })
        let files = StreamSeams.fragmentFiles(in: made)
        XCTAssertEqual(files.segments.map(\.lastPathComponent).prefix(3),
                       ["(0)_(0)_(3.003).frag", "(3)_(0)_(3.003).frag", "(6)_(0)_(3.003).frag"])
        XCTAssertEqual(files.segments.last?.lastPathComponent, "(30)_(0)_(3.003).frag")
    }

    func testOneEncodeHasNoSeams() throws {
        // Starts a priming's length before zero, as the server's does, and
        // every segment picks up on the sample the last one ended at.
        let made = try package([
            segment(audioStart: -2112, frames: 143),
            segment(audioStart: -2112 + 143 * 1024, frames: 141),
            segment(audioStart: -2112 + 284 * 1024, frames: 141),
        ])
        XCTAssertEqual(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)), [])
    }

    func testRestartedEncodeOverlapsWhereItRestarted() throws {
        // The third segment comes from a new encoder: its audio starts at
        // 5.956 s where the second's ended at 6.0147 s.
        let end = Int64(-2112 + 284 * 1024)
        let made = try package([
            segment(audioStart: -2112, frames: 143),
            segment(audioStart: -2112 + 143 * 1024, frames: 141),
            segment(audioStart: 285_888, frames: 144),
            segment(audioStart: 285_888 + 144 * 1024, frames: 141),
        ])
        let seams = try XCTUnwrap(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)))
        XCTAssertEqual(seams.count, 1)
        XCTAssertEqual(seams[0].time, Double(end) / 48000, accuracy: 0.0001)
        XCTAssertEqual(seams[0].overlap, Double(end - 285_888) / 48000, accuracy: 0.0001)
    }

    func testASegmentCutShortLeavesAHole() throws {
        // The second segment was handed over half-written: 20 frames of
        // sound where 141 belong, and the third starts where it should.
        let second = Int64(141 * 1024)
        let made = try package([
            segment(audioStart: 0, frames: 141),
            segment(audioStart: second, frames: 20),
            segment(audioStart: second * 2, frames: 141),
        ])
        let seams = try XCTUnwrap(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)))
        XCTAssertEqual(seams.count, 1)
        XCTAssertEqual(seams[0].time, Double(second + 20 * 1024) / 48000, accuracy: 0.0001)
        XCTAssertEqual(seams[0].overlap, -Double(121 * 1024) / 48000, accuracy: 0.0001)
        XCTAssertEqual(seams[0].resume, Double(second * 2) / 48000, accuracy: 0.0001)
        XCTAssertTrue(seams[0].isGap)
    }

    /// The title itself has no sound for 0.42 s. The segments still meet
    /// exactly, so a look at their ends alone said nothing was wrong while
    /// the sound ran 416 ms ahead (The Diplomat, 2026-12-19).
    func testAHoleInsideASegmentIsFound() throws {
        let made = try package([
            segment(audioStart: 0, frames: 141),
            StreamPackageFixture.segment(audioStart: 141 * 1024, frames: 121, long: (frame: 100, length: 21_008)),
            segment(audioStart: 261 * 1024 + 21_008, frames: 141),
        ])
        let seams = try XCTUnwrap(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)))
        XCTAssertEqual(seams.count, 1)
        XCTAssertEqual(seams[0].time, Double(242 * 1024) / 48000, accuracy: 0.0001)
        XCTAssertEqual(seams[0].overlap, -Double(21_008 - 1024) / 48000, accuracy: 0.0001)
        var slip = SeamSlip(seams: seams)
        XCTAssertFalse(slip.advance(to: 5))
        XCTAssertFalse(slip.advance(to: 5.6), "not before the hole is over")
        XCTAssertTrue(slip.advance(to: 6.0))
        XCTAssertEqual(StreamSeams.cutShort(in: made), [], "nothing for the server to send again")
    }

    /// The picture over a long one is there, so it is played, not skipped;
    /// and one at the very end of a segment is still seen.
    func testALongHoleInsideASegmentIsNotSteppedOver() throws {
        let made = try package([
            StreamPackageFixture.segment(audioStart: 0, frames: 50, long: (frame: 49, length: 97 * 1024)),
            segment(audioStart: 146 * 1024, frames: 141),
        ])
        let seams = try XCTUnwrap(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)))
        XCTAssertEqual(seams.count, 1)
        XCTAssertEqual(seams[0].overlap, -Double(96 * 1024) / 48000, accuracy: 0.0001)
        XCTAssertFalse(seams[0].isGap)
        XCTAssertEqual(SeamSlip(seams: seams).gapStarts, [])
    }

    /// A file timed in milliseconds wavers by a few from frame to frame.
    func testAFrameALittleLongIsNotAHole() throws {
        let made = try package([
            StreamPackageFixture.segment(audioStart: 0, frames: 141, long: (frame: 20, length: 1072)),
            segment(audioStart: 141 * 1024 + 48, frames: 141),
        ])
        XCTAssertEqual(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)), [])
    }

    func testAMissingStretchOrAMisplacedEndIsNotASeam() throws {
        // Twenty seconds of nothing is a segment that isn't there, and five
        // seconds of sound twice is the sliver a restart leaves at the end.
        let made = try package([
            segment(audioStart: 0, frames: 141),
            segment(audioStart: 1_104_384, frames: 141),
            segment(audioStart: 1_008_768, frames: 141),
        ])
        XCTAssertEqual(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)), [])
    }

    /// The last of "His Girl Friday": a whole frame and one cut to fit the
    /// end. Not a hole, and nothing to ask the server for.
    func testAFrameCutToFitTheEndDoesNotMakeAHoleOfTheOneBeforeIt() throws {
        let made = try package([
            segment(audioStart: 0, frames: 141),
            StreamPackageFixture.segment(audioStart: 141 * 1024, frames: 2, long: (frame: 1, length: 64)),
        ])
        XCTAssertEqual(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)), [])
        XCTAssertEqual(StreamSeams.damaged(in: made), [])
    }

    func testReadingSaysHowManySegmentsAndNothingReadIsNotNothingWrong() async throws {
        let made = try package((0..<4).map { segment(audioStart: Int64($0) * 141 * 1024, frames: 141) })
        let reading = await StreamSeams.seams(inPackage: made)
        XCTAssertEqual(reading, .init(seams: [], segments: 4))
        let again = await StreamSeams.seams(inPackage: made)
        XCTAssertEqual(again, reading, "and the same from what was kept")
        StreamSeams.forget(package: made)

        try Data("junk".utf8).write(to: made.appendingPathComponent("0-4000000-ABC/(ABC)_(0).initfrag"))
        let unread = await StreamSeams.seams(inPackage: made)
        XCTAssertNil(unread)
        XCTAssertNil(StreamSeams.examine(made))
        XCTAssertNil(StreamSeams.examine(FileManager.default.temporaryDirectory.appendingPathComponent("none.movpkg")))
    }

    // MARK: The whole of it

    private static let length = Int64(141 * 1024)
    /// Segments 3.008 s long, each where it belongs but for those given.
    private func stream(_ count: Int, _ odd: [Int: [UInt8]] = [:]) throws -> URL {
        try package((0..<count).map { odd[$0] ?? segment(audioStart: Int64($0) * Self.length, frames: 141) })
    }
    private func faults(_ package: URL) throws -> [StreamSeams.Fault] {
        StreamSeams.faults(try XCTUnwrap(StreamSeams.examine(package)))
    }

    func testAWholeStreamHasNoFaults() throws {
        XCTAssertEqual(try faults(try stream(6)), [])
        XCTAssertNil(StreamSeams.describe([]))
    }

    /// More than ten seconds gone was "not a seam", and so not mentioned.
    func testALongStretchMissingIsAFault() throws {
        let made = try package([0, 1, 7, 8].map { segment(audioStart: $0 * Self.length, frames: 141) })
        XCTAssertEqual(StreamSeams.cutShort(in: made), [])
        let found = try faults(made)
        guard case .missing(let at, let seconds)? = found.first, found.count == 1 else { return XCTFail("\(found)") }
        XCTAssertEqual(at, 6.016, accuracy: 0.001)
        XCTAssertEqual(seconds, 15.04, accuracy: 0.001)
        XCTAssertEqual(StreamSeams.describe(found), "About 15 seconds missing at 0:06")
    }

    func testAStretchPlayedTwiceIsAFaultButNotTheLastSliver() throws {
        // A restart that goes back three segments: the server before 10.11.
        let again = try package([0, 1, 2, 3, 1, 2, 3].map { segment(audioStart: $0 * Self.length, frames: 141) })
        let found = try faults(again)
        // It falls short of its list by as much; the repeat is what is told.
        guard case .repeated(_, let seconds)? = found.first, found.count == 2 else { return XCTFail("\(found)") }
        XCTAssertEqual(seconds, 9.024, accuracy: 0.001)
        XCTAssertEqual(StreamSeams.describe(found), "About 9 seconds played twice at 0:12")
        // Five good downloads in 76 end on a segment from five seconds back.
        XCTAssertEqual(try faults(try stream(5, [4: segment(audioStart: 2 * Self.length, frames: 141)])), [])
    }

    func testPictureMissingWhileTheSoundRunsOnIsFound() throws {
        let frozen = StreamPackageFixture.segment(
            audioStart: 2 * Self.length, frames: 141, picture: (2 * Self.length)..<(2 * Self.length + 24_000))
        let made = try stream(5, [2: frozen])
        XCTAssertEqual(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)), [], "nothing wrong with its sound")
        let found = try faults(made)
        guard case .missing(_, let seconds)? = found.first, found.count == 1 else { return XCTFail("\(found)") }
        XCTAssertEqual(seconds, 2.508, accuracy: 0.001)
        // With none at all, it is worth asking for that segment again.
        let blind = try stream(5, [2: StreamPackageFixture.segment(audioStart: 2 * Self.length, frames: 141, noPicture: true)])
        XCTAssertEqual(StreamSeams.damaged(in: blind).map(\.file.lastPathComponent), ["(6)_(0)_(3.003).frag"])
    }

    /// What real encodes do where they meet, and a title with a silent stretch.
    func testAFrameEitherWayOrSoundAloneMissingIsNotAFault() throws {
        let late = Self.length + 2016
        XCTAssertEqual(try faults(try stream(4, [1: segment(audioStart: late, frames: 139)])), [])
        let quiet = StreamPackageFixture.segment(audioStart: Self.length + 96 * 1024, frames: 45, picture: Self.length..<(2 * Self.length))
        XCTAssertEqual(try faults(try stream(4, [1: quiet])), [], "the picture is all there")
    }

    func testAStreamThatStopsShortAsksForItsEnd() throws {
        // The list says 12.003 s; the last segment stops at 4 frames.
        let made = try stream(4, [2: segment(audioStart: 2 * Self.length, frames: 20),
                                  3: segment(audioStart: 2 * Self.length + 20 * 1024, frames: 4)])
        let read = try XCTUnwrap(StreamSeams.examine(made))
        XCTAssertEqual(read.listedEnd ?? 0, 12.003, accuracy: 0.001)
        XCTAssertEqual(read.shortfall ?? 0, 12.003 - 6.528, accuracy: 0.001)
        XCTAssertEqual(StreamSeams.damaged(read).map(\.file.lastPathComponent), ["(9)_(0)_(3.003).frag"])
        XCTAssertEqual(StreamSeams.describe(StreamSeams.faults(read)), "The last 5 seconds missing")
    }

    func testSegmentsTheIndexNamesAndThePackageLacksAreCounted() throws {
        let made = try stream(1)
        try index.write(to: made.appendingPathComponent("0-4000000-ABC").appendingPathComponent(PackageIndex.fileName),
                        atomically: true, encoding: .utf8)
        XCTAssertEqual(PackageIndex.count(in: index), 2)
        XCTAssertEqual(try faults(made), [.absent(1)])
        XCTAssertEqual(StreamSeams.describe([.absent(1)]), "1 part of it missing")
        XCTAssertEqual(StreamSeams.describe([.absent(3)]), "3 parts of it missing")
        XCTAssertEqual(StreamSeams.describe([.missing(at: 60, seconds: 2), .cutOff(at: 90), .absent(1)]),
                       "2 parts are missing or damaged, the first at 1:00")
    }

    // MARK: The tally

    private let seams = [StreamSeam(time: 10, overlap: 0.07), StreamSeam(time: 20, overlap: 0.07),
                         StreamSeam(time: 30, overlap: 0.07)]

    /// A playhead that keeps time is not mentioned; one that skips is.
    func testOnlyAPlayheadOutOfStepWithTheClockIsNoted() throws {
        XCTAssertNil(AVEngine.unevenStep(from: 100, to: 100.51, in: 0.5, rate: 1))
        XCTAssertNil(AVEngine.unevenStep(from: 100, to: 101, in: 0.5, rate: 2))
        XCTAssertEqual(try XCTUnwrap(AVEngine.unevenStep(from: 100, to: 100.7, in: 0.5, rate: 1)), 0.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(AVEngine.unevenStep(from: 100, to: 100.4, in: 0.5, rate: 1)), -0.1, accuracy: 0.001)
        XCTAssertNil(AVEngine.unevenStep(from: 100, to: 100, in: 600, rate: 1), "asleep, not slipping")
    }

    func testOneSeamIsLeftAloneAndTheSecondIsNot() {
        var slip = SeamSlip(seams: seams)
        var asked: [Double] = []
        for t in stride(from: 0.0, through: 25, by: 0.5) where slip.advance(to: t) { asked.append(t) }
        // Half a second on: the first look at the playhead that is clear of it.
        XCTAssertEqual(asked.first, 20.5)
        XCTAssertEqual(slip.slip, 0.14, accuracy: 0.0001)
    }

    func testASeekStartsTheCountAgain() {
        var slip = SeamSlip(seams: seams)
        for t in stride(from: 9.0, through: 11, by: 0.5) { _ = slip.advance(to: t) }
        XCTAssertEqual(slip.slip, 0.07, accuracy: 0.0001)
        // Skipped back ten seconds without telling it: a step backwards.
        XCTAssertFalse(slip.advance(to: 1))
        XCTAssertEqual(slip.slip, 0)
        // And a jump forwards over two seams is not playing across them.
        XCTAssertFalse(slip.advance(to: 31))
        XCTAssertEqual(slip.slip, 0)
        slip.reset()
        XCTAssertFalse(slip.advance(to: 19.9))
        XCTAssertFalse(slip.advance(to: 20.4))
        XCTAssertEqual(slip.slip, 0.07, accuracy: 0.0001)
    }

    /// The main thread held up across a seam: the look after it is late, the
    /// step is long, and it is still playback.
    func testALateLookStillCountsTheSeamItPassed() {
        var slip = SeamSlip(seams: [StreamSeam(time: 10, overlap: 0.12)])
        XCTAssertFalse(slip.advance(to: 9.5, played: 0.5))
        XCTAssertTrue(slip.advance(to: 11.9, played: 2.4), "a stall was taken for a seek, and the slip forgotten")
        // The same step with no time for it to have been played in is a seek.
        var jumped = SeamSlip(seams: [StreamSeam(time: 10, overlap: 0.12)])
        XCTAssertFalse(jumped.advance(to: 9.5, played: 0.5))
        XCTAssertFalse(jumped.advance(to: 24.5, played: 0.5))
        XCTAssertEqual(jumped.slip, 0)
    }

    func testTheJoinsAreListedForTheLog() {
        XCTAssertEqual(SeamSlip.summary([]), "none")
        let seams = [StreamSeam(time: 10.2, overlap: 0.12), StreamSeam(time: 99.7, overlap: -2.9)]
        XCTAssertEqual(SeamSlip.summary(seams), "10s 120 ms, 100s -2900 ms")
        XCTAssertEqual(SeamSlip.summary(seams, most: 1), "10s 120 ms, and 1 more")
    }

    /// Paused just past a seam: the correction waits, and isn't dropped.
    func testACorrectionThatCannotBeMadeYetIsStillDue() {
        var slip = SeamSlip(seams: [StreamSeam(time: 10, overlap: 0.12)])
        XCTAssertFalse(slip.advance(to: 10, played: 0.5))
        XCTAssertTrue(slip.advance(to: 10.4, played: 0.4))
        XCTAssertTrue(slip.advance(to: 10.4, played: 40), "paused")
        XCTAssertTrue(slip.advance(to: 10.9, played: 0.5), "playing again")
        slip.reset()
        XCTAssertFalse(slip.advance(to: 11.4, played: 0.5))
    }

    func testSoundAheadIsPutRightSoonerThanSoundBehind() {
        // 70 ms late is left alone; 70 ms early is not.
        var slip = SeamSlip(seams: [StreamSeam(time: 10, overlap: -0.07)])
        var asked: [Double] = []
        for t in stride(from: 0.0, through: 15, by: 0.5) where slip.advance(to: t) { asked.append(t) }
        // The far edge of a hole is where the sound resumes, 10.07.
        XCTAssertEqual(asked.first, 10.5)
    }

    func testOverlapsAndHolesCancel() {
        var slip = SeamSlip(seams: [StreamSeam(time: 10, overlap: 0.09), StreamSeam(time: 13, overlap: -0.05)])
        for t in stride(from: 9.0, through: 15, by: 0.5) { XCTAssertFalse(slip.advance(to: t)) }
        XCTAssertEqual(slip.slip, 0.04, accuracy: 0.0001)
    }

    func testALongHoleIsSteppedOver() {
        let slip = SeamSlip(seams: [StreamSeam(time: 102.14, overlap: -2.9), StreamSeam(time: 60, overlap: -0.03)])
        XCTAssertEqual(slip.gapStarts, [102.14])
        XCTAssertNil(slip.landing(past: 60.0), "a short hole is played across and re-anchored after")
        XCTAssertNil(slip.landing(past: 101.0))
        let landing = try? XCTUnwrap(slip.landing(past: 102.14))
        XCTAssertEqual(landing ?? 0, 105.04 + 0.27, accuracy: 0.0001)
        XCTAssertNil(slip.landing(past: 105.1))
        // Landed there, the hole is behind the playhead and is not counted.
        var after = slip
        XCTAssertFalse(after.advance(to: 105.31))
        XCTAssertFalse(after.advance(to: 105.81))
        XCTAssertEqual(after.slip, 0)
    }

    // MARK: Mending

    private let index = """
    <StreamInfo>
      <MediaInitializationSegments>
        <ISEG Len="1331" Off="0" PATH="(ABC)_(0).initfrag" SeqNum="0" URL="http://host/hls1/main/-1.mp4?a=1&amp;b=2"></ISEG>
      </MediaInitializationSegments>
      <MediaSegments>
        <SEG Dur="3.000011" Len="834017" Off="0" PATH="(0)_(0)_(3.003).frag" SeqNum="0" Tim="0.000000" URL="http://host/hls1/main/0.mp4?a=1&amp;b=2"></SEG>
        <SEG Dur="3.000011" Len="58909" Off="0" PATH="(3)_(0)_(3.003).frag" SeqNum="1" Tim="3.000000" URL="http://host/hls1/main/1.mp4?a=1&amp;b=2"></SEG>
      </MediaSegments>
    </StreamInfo>
    """

    func testIndexNamesWhereASegmentCameFrom() {
        let entry = PackageIndex.entry(for: "(3)_(0)_(3.003).frag", in: index)
        XCTAssertEqual(entry?.url.absoluteString, "http://host/hls1/main/1.mp4?a=1&b=2")
        XCTAssertEqual(entry?.length, 58909)
        XCTAssertNil(PackageIndex.entry(for: "(6)_(0)_(3.003).frag", in: index))
    }

    func testIndexTakesANewLengthForOneSegmentOnly() throws {
        let changed = try XCTUnwrap(PackageIndex.index(index, settingLengthOf: "(3)_(0)_(3.003).frag", to: 827598))
        XCTAssertEqual(PackageIndex.entry(for: "(3)_(0)_(3.003).frag", in: changed)?.length, 827598)
        XCTAssertEqual(PackageIndex.entry(for: "(0)_(0)_(3.003).frag", in: changed)?.length, 834017)
        XCTAssertTrue(changed.contains("Len=\"1331\""))
        XCTAssertNil(PackageIndex.index(index, settingLengthOf: "(9)_(0)_(3.003).frag", to: 1))
    }

    func testAShortSegmentIsReplacedByAWholeOne() throws {
        let second = Int64(141 * 1024)
        let made = try package([
            segment(audioStart: 0, frames: 141),
            segment(audioStart: second, frames: 20),
            segment(audioStart: second * 2, frames: 141),
        ])
        let stream = made.appendingPathComponent("0-4000000-ABC")
        try index.write(to: stream.appendingPathComponent(PackageIndex.fileName), atomically: true, encoding: .utf8)

        let short = StreamSeams.cutShort(in: made)
        XCTAssertEqual(short.map(\.file.lastPathComponent), ["(3)_(0)_(3.003).frag"])
        XCTAssertEqual(short.first?.missing ?? 0, Double(121 * 1024) / 48000, accuracy: 0.0001)

        // A copy no longer than the one there is turned down, and nothing moves.
        XCTAssertFalse(StreamSeams.replace(short[0], with: Data(segment(audioStart: second, frames: 20))))
        XCTAssertEqual(StreamSeams.cutShort(in: made).count, 1)

        let whole = Data(segment(audioStart: second, frames: 141))
        XCTAssertTrue(StreamSeams.replace(short[0], with: whole))
        XCTAssertEqual(StreamSeams.cutShort(in: made), [])
        XCTAssertEqual(StreamSeams.scan(StreamSeams.fragmentFiles(in: made)), [])
        let after = try String(contentsOf: stream.appendingPathComponent(PackageIndex.fileName), encoding: .utf8)
        XCTAssertEqual(PackageIndex.entry(for: "(3)_(0)_(3.003).frag", in: after)?.length, whole.count)
        // Nothing left lying in the package for the player to trip on.
        let names = try FileManager.default.contentsOfDirectory(atPath: stream.path)
        XCTAssertEqual(names.filter { $0.hasPrefix(".mending") }, [])
    }

    func testASegmentShortAtItsFrontIsReplacedByOneThatStartsWhereItShould() throws {
        // What a restarted encode leaves: its first segment has the picture
        // from the start and the sound from half a second in.
        let length = Int64(141 * 1024), lost = Int64(21 * 1024)
        let made = try package([
            segment(audioStart: 0, frames: 141),
            segment(audioStart: length + lost, frames: 120),
            segment(audioStart: length * 2, frames: 141),
        ])
        let stream = made.appendingPathComponent("0-4000000-ABC")
        try index.write(to: stream.appendingPathComponent(PackageIndex.fileName), atomically: true, encoding: .utf8)
        let hole = try XCTUnwrap(StreamSeams.cutShort(in: made).first)
        XCTAssertEqual(hole.file.lastPathComponent, "(0)_(0)_(3.003).frag")
        XCTAssertEqual(hole.next.lastPathComponent, "(3)_(0)_(3.003).frag")
        XCTAssertNil(hole.leadIn, "nothing ahead of the first segment")

        // The segment before it was whole all along.
        XCTAssertFalse(StreamSeams.replace(hole, with: Data(segment(audioStart: 0, frames: 141))))
        // A copy short in the same way, and one that gives up its end.
        XCTAssertFalse(StreamSeams.replaceNext(hole, with: Data(segment(audioStart: length + lost, frames: 120))))
        XCTAssertFalse(StreamSeams.replaceNext(hole, with: Data(segment(audioStart: length, frames: 100))))
        XCTAssertEqual(StreamSeams.reread(hole), hole, "and nothing changed")

        XCTAssertTrue(StreamSeams.replaceNext(hole, with: Data(segment(audioStart: length, frames: 141))))
        XCTAssertNil(StreamSeams.reread(hole))
        XCTAssertEqual(StreamSeams.cutShort(in: made), [])
    }

    func testACopyThatCostsThePictureIsTurnedDown() throws {
        let short = segment(audioStart: Self.length, frames: 20)
        let made = try stream(3, [1: short])
        try index.write(to: made.appendingPathComponent("0-4000000-ABC").appendingPathComponent(PackageIndex.fileName),
                        atomically: true, encoding: .utf8)
        let hole = try XCTUnwrap(StreamSeams.cutShort(in: made).first)
        let blind = StreamPackageFixture.segment(audioStart: Self.length, frames: 141, noPicture: true)
        XCTAssertFalse(StreamSeams.replace(hole, with: Data(blind)))
        let late = StreamPackageFixture.segment(audioStart: Self.length, frames: 141, picture: (Self.length + 24_000)..<(2 * Self.length))
        XCTAssertFalse(StreamSeams.replace(hole, with: Data(late)))
        XCTAssertTrue(StreamSeams.replace(hole, with: Data(segment(audioStart: Self.length, frames: 141))))
    }

    func testACopyShortAtItsOwnFrontDoesNotReplaceTheSegmentBeforeAHole() throws {
        // It runs on into the hole, and would open another behind it.
        let length = Int64(141 * 1024)
        let made = try package([
            segment(audioStart: 0, frames: 141),
            segment(audioStart: length, frames: 60),
            segment(audioStart: length * 2, frames: 141),
        ])
        try index.write(to: made.appendingPathComponent("0-4000000-ABC").appendingPathComponent(PackageIndex.fileName),
                        atomically: true, encoding: .utf8)
        let hole = try XCTUnwrap(StreamSeams.cutShort(in: made).first)
        XCTAssertEqual(hole.leadIn?.lastPathComponent, "(0)_(0)_(3.003).frag")
        XCTAssertFalse(StreamSeams.replace(hole, with: Data(segment(audioStart: length + 21 * 1024, frames: 120))))
    }
}
