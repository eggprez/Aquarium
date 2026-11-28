//  When play, after a pause, reopens the stream instead of asking the engine
//  to carry on — see PlayerModel+Pause. Jellyfin stops an encode about a
//  minute after the last report for it, and the device may sleep meanwhile.

import XCTest
@testable import Aquarium

final class PauseRulesTests: XCTestCase {
    func testShortPauseResumesInPlace() {
        XCTAssertFalse(PlayerModel.shouldReopen(pausedFor: 30, sinceKeepAlive: 10, transcoding: true))
        XCTAssertFalse(PlayerModel.shouldReopen(pausedFor: 30, sinceKeepAlive: 10, transcoding: false))
    }

    func testTenMinutePauseReopensAnyStream() {
        XCTAssertTrue(PlayerModel.shouldReopen(pausedFor: 10 * 60, sinceKeepAlive: 5, transcoding: false))
        XCTAssertTrue(PlayerModel.shouldReopen(pausedFor: 10 * 60, sinceKeepAlive: 5, transcoding: true))
        XCTAssertFalse(PlayerModel.shouldReopen(pausedFor: 10 * 60 - 1, sinceKeepAlive: 5, transcoding: false))
    }

    func testUnansweredKeepAliveReopensOnlyATranscode() {
        // A direct stream has no encode for the server to stop.
        XCTAssertTrue(PlayerModel.shouldReopen(pausedFor: 120, sinceKeepAlive: 45, transcoding: true))
        XCTAssertFalse(PlayerModel.shouldReopen(pausedFor: 120, sinceKeepAlive: 45, transcoding: false))
        XCTAssertFalse(PlayerModel.shouldReopen(pausedFor: 120, sinceKeepAlive: 44, transcoding: true))
    }

    func testSleepReopensAnyStream() {
        XCTAssertTrue(PlayerModel.shouldReopen(pausedFor: 60, sinceKeepAlive: 5, transcoding: false, slept: 30))
        // A few seconds between the clocks is noise, not a sleep.
        XCTAssertFalse(PlayerModel.shouldReopen(pausedFor: 60, sinceKeepAlive: 5, transcoding: false, slept: 29))
    }

    func testKeepAliveIsInsideJellyfinsMinute() {
        XCTAssertLessThan(PlayerModel.pausedKeepAliveInterval, PlayerModel.encodeKeptFor)
        XCTAssertLessThan(PlayerModel.encodeKeptFor, 60)
    }

    func testEarlyEndMarginIsWiderThanTheMissingTail() {
        // Otherwise a missing last segment and an early end would hand the
        // stream back and forth.
        XCTAssertGreaterThan(PlayerModel.earlyEndMargin, PlayerModel.missingTailSlack)
    }
}
