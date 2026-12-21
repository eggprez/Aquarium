//  Which track length the music player shows when the stream's own reading
//  and the server's runtime disagree. A live MP3 whose header made
//  AVFoundation read a length of a few seconds pinned the scrubber to the
//  end with "-0:00" while the song played on (2026-12-20).

import XCTest
@testable import Aquarium

final class MusicDurationTests: XCTestCase {
    private func settle(stream: Double, server: Double, position: Double = 0, current: Double = 0) -> Double {
        MusicPlayer.settledDuration(stream: stream, server: server, position: position, current: current)
    }

    func testAgreeingStreamLengthWins() {
        XCTAssertEqual(settle(stream: 103, server: 101.5), 103)
    }

    func testFarTooShortStreamLengthKeepsServer() {
        // The reported track: server 1:41, stream a few seconds.
        XCTAssertEqual(settle(stream: 4, server: 101.5, position: 2), 101.5)
    }

    func testStreamLengthThePlayheadHasPassedKeepsServer() {
        XCTAssertEqual(settle(stream: 100, server: 101.5, position: 104), 101.5)
    }

    func testFarTooLongStreamLengthKeepsServer() {
        XCTAssertEqual(settle(stream: 900, server: 101.5), 101.5)
    }

    func testNoServerLengthTakesStream() {
        XCTAssertEqual(settle(stream: 200, server: 0), 200)
    }

    func testNoServerLengthAndPlayheadPastStreamNeverShrinksBelowPlayhead() {
        XCTAssertEqual(settle(stream: 4, server: 0, position: 30, current: 0), 30)
    }

    func testUnreadableStreamLengthKeepsCurrent() {
        XCTAssertEqual(settle(stream: .nan, server: 101.5, current: 101.5), 101.5)
        XCTAssertEqual(settle(stream: 0, server: 101.5, current: 101.5), 101.5)
    }
}
