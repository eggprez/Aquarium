//  Fixes from the 2026-11-03 seven-device QA pass that reached main late
//  (ported 2026-11-28): an Original download that has to be encoded keeps
//  the source's size, and mpv's end of file short of the length is a lost
//  connection rather than the end of the film.

import XCTest
@testable import Aquarium

final class QAPortFixesTests: XCTestCase {
    private func source(codec: String, width: Int?, height: Int?) -> MediaSource {
        var video = MediaStream(Index: 0, type: "Video", Codec: codec)
        video.Width = width
        video.Height = height
        return MediaSource(Container: "mkv", MediaStreams: [video, MediaStream(Index: 1, type: "Audio", Codec: "aac")],
                           DefaultAudioStreamIndex: 1)
    }

    // MARK: Original downloads

    func testOriginalOfH264OrHEVCIsCopiedAsItIs() {
        XCTAssertNil(DownloadQualities.encodeOfOriginal(source: source(codec: "h264", width: 1920, height: 1080)))
        XCTAssertNil(DownloadQualities.encodeOfOriginal(source: source(codec: "HEVC", width: 3840, height: 2160)))
    }

    func testOriginalThatMustBeEncodedKeepsTheSourceSize() throws {
        let q = try XCTUnwrap(DownloadQualities.encodeOfOriginal(source: source(codec: "vp9", width: 1280, height: 720)))
        XCTAssertEqual(q.maxWidth, 1280)
        XCTAssertEqual(q.maxHeight, 720)
        // The lowest rung that holds 720p.
        XCTAssertEqual(q.videoBitrate, 4_500_000)
        XCTAssertFalse(q.original)
    }

    func testOriginalBiggerThanEveryRungTakesTheTopRate() throws {
        let q = try XCTUnwrap(DownloadQualities.encodeOfOriginal(source: source(codec: "av1", width: 7680, height: 4320)))
        XCTAssertEqual(q.maxWidth, 7680)
        XCTAssertEqual(q.videoBitrate, 34_000_000)
    }

    func testOriginalWithoutASizeIsLeftToTheServer() {
        XCTAssertNil(DownloadQualities.encodeOfOriginal(source: source(codec: "vp9", width: nil, height: nil)))
        XCTAssertNil(DownloadQualities.encodeOfOriginal(source: nil))
    }

    // MARK: mpv's early end of file

    func testEndOfFileAtTheEndIsTheEnd() {
        XCTAssertFalse(StreamEnd.stoppedShort(at: 5990, of: 6000))
        // Containers overstate a long film's length by up to 1 %.
        XCTAssertFalse(StreamEnd.stoppedShort(at: 5945, of: 6000))
        // A short one gets 15 s.
        XCTAssertFalse(StreamEnd.stoppedShort(at: 290, of: 300))
    }

    func testEndOfFileMidFilmIsALostConnection() {
        XCTAssertTrue(StreamEnd.stoppedShort(at: 1200, of: 6000))
        XCTAssertTrue(StreamEnd.stoppedShort(at: 5900, of: 6000))
        XCTAssertTrue(StreamEnd.stoppedShort(at: 280, of: 300))
    }

    func testUnknownClockIsNeverShort() {
        XCTAssertFalse(StreamEnd.stoppedShort(at: -1, of: 6000))
        XCTAssertFalse(StreamEnd.stoppedShort(at: 100, of: 0))
    }
}
