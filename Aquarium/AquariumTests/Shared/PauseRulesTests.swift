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

    // MARK: Skip Credits is not a stream cut off (2027-01-01)

    func testAnEndWellShortOfTheLengthIsAStreamCutOff() {
        XCTAssertTrue(PlayerModel.endsEarly(asked: false, streamed: true, position: 1665, duration: 1840))
        XCTAssertFalse(PlayerModel.endsEarly(asked: false, streamed: true, position: 1839, duration: 1840))
        XCTAssertFalse(PlayerModel.endsEarly(asked: false, streamed: false, position: 1665, duration: 1840))
    }

    func testAnEndTheViewerAskedForIsTheEnd() {
        XCTAssertFalse(PlayerModel.endsEarly(asked: true, streamed: true, position: 1665, duration: 1840))
    }

    /// Credits from 1653 s to the last of 1840: one press leaves the title,
    /// and none of it is counted as the stream failing.
    @MainActor
    func testSkippingLongCreditsEndsTheTitleAtTheFirstPress() async throws {
        let player = PlayerModel.shared
        try XCTSkipIf(player.isActive, "something is playing in the host app")
        let (cancelled, recoveries) = (player.autoplayCancelled, player.streamRecoveries)
        defer { (player.autoplayCancelled, player.streamRecoveries) = (cancelled, recoveries) }
        var item = BaseItem()
        item.Id = "long-credits"
        player.item = item
        player.isActive = true
        // Nothing follows, so the end closes the player.
        player.autoplayCancelled = true
        player.streamRecoveries = 0
        player.duration = 1840
        player.position = 1665
        player.segments = [MediaSegment(type: "Outro", start: 1653.5, end: 1839.97)]
        player.refreshCues()
        XCTAssertNotNil(player.activeSegment)
        player.skipSegment()
        for _ in 0..<40 where player.isActive { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(player.streamRecoveries, 0, "the skip was taken for a stream cut off")
        XCTAssertFalse(player.isActive, "the title went on after Skip Credits")
        if player.isActive { await player.finish(userRequested: true) }
    }

    #if canImport(Libmpv)
    /// A Metal layer keeps its last frame: the next opening gets another.
    @MainActor
    func testAClosedPlayerLeavesNoLayerWithItsPictureOn() async throws {
        let player = PlayerModel.shared
        try XCTSkipIf(player.isActive, "something is playing in the host app")
        guard player.makeEngine(.mpv) != nil else { throw XCTSkip("no mpv here") }
        let used = player.mpvLayer
        player.isActive = true
        await player.finish(userRequested: true)
        XCTAssertFalse(player.mpvLayer === used, "the next title would open over this one's last frame")
        XCTAssertTrue(player.pictureIsStale)
    }
    #endif
}
