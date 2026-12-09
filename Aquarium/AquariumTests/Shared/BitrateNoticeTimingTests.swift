//  When the "Quality up / Quality down" notice goes up and comes down
//  (2026-12-09). An Auto move is handed over: the old stream plays on for
//  twelve seconds while the new one is lined up. The notice used to go up as
//  the move was decided and come down four seconds later, long before
//  anything changed. It now goes up three seconds before the swap and stays
//  until the new stream is on screen.

import XCTest
@testable import Aquarium

@MainActor
final class BitrateNoticeTimingTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private let notice = PlayerModel.BitrateNotice(isUp: false, headline: "4 Mbps", detail: "Network slowed")

    override func setUp() async throws {
        player.isActive = false
        player.clearBitrateNotice()
        player.bitrateNoticeMinimum = 3
        player.position = 100
    }

    override func tearDown() async throws {
        player.clearBitrateNotice()
        player.bitrateNoticeMinimum = 3
        player.position = 0
    }

    /// Handed over, nothing shows until the swap is three seconds away.
    func testAHandedOverMoveIsAnnouncedThreeSecondsBeforeTheSwap() {
        player.announceMove(notice, handOverAt: 112)
        XCTAssertNil(player.bitrateNotice, "up twelve seconds early")
        player.raiseWaitingBitrateNotice(at: 105)
        XCTAssertNil(player.bitrateNotice, "up seven seconds early")
        player.raiseWaitingBitrateNotice(at: 108.9)
        XCTAssertNil(player.bitrateNotice)
        player.raiseWaitingBitrateNotice(at: 109)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
    }

    /// Up, it outlasts the old four seconds and goes when the swap is made.
    func testTheNoticeStaysUntilTheNewStreamIsSwappedIn() async {
        player.bitrateNoticeMinimum = 0.2
        player.announceMove(notice, handOverAt: 112)
        player.raiseWaitingBitrateNotice(at: 109)
        try? await Task.sleep(for: .seconds(4.5))
        XCTAssertEqual(player.bitrateNotice?.id, notice.id, "came down on a timer, before the stream changed")
        // A first frame from the old stream, after a seek, is not the swap.
        player.moveStreamAppeared(by: .firstFrame)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
        player.moveStreamAppeared(by: .handOver)
        XCTAssertNil(player.bitrateNotice)
    }

    /// A swap made before the notice went up (paused, the engine swaps at
    /// once) still says what changed, for the usual few seconds.
    func testASwapMadeEarlyStillShowsTheNotice() {
        player.announceMove(notice, handOverAt: 112)
        player.moveStreamAppeared(by: .handOver)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
        XCTAssertEqual(player.bitrateNoticeHold, .timed)
        XCTAssertNotNil(player.bitrateNoticeDismissal)
    }

    /// Cut over, the picture stops now: the notice is up now and waits for
    /// the new stream's first frame.
    func testACutOverMoveIsAnnouncedAtOnceAndHeldForTheFirstFrame() async {
        player.bitrateNoticeMinimum = 0.2
        player.announceMove(notice, handOverAt: nil)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
        try? await Task.sleep(for: .seconds(0.4))
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
        player.moveStreamAppeared(by: .firstFrame)
        XCTAssertNil(player.bitrateNotice)
    }

    /// A stream that appears at once leaves the notice up long enough to read.
    func testAStreamThatAppearsAtOnceLeavesTheNoticeReadable() async {
        player.bitrateNoticeMinimum = 0.6
        player.announceMove(notice, handOverAt: nil)
        player.moveStreamAppeared(by: .firstFrame)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id, "gone the moment it went up")
        try? await Task.sleep(for: .seconds(1.2))
        XCTAssertNil(player.bitrateNotice)
    }

    /// A hand-over that couldn't be made is loaded the ordinary way: the
    /// notice goes up then, and waits for that stream.
    func testAFailedHandOverShowsTheNoticeAndWaitsForTheFirstFrame() {
        player.bitrateNoticeMinimum = 0
        player.announceMove(notice, handOverAt: 112)
        player.moveBecameCutOver()
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
        player.moveStreamAppeared(by: .handOver)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
        player.moveStreamAppeared(by: .firstFrame)
        XCTAssertNil(player.bitrateNotice)
    }

    /// Clearing drops a notice still waiting, so it can't surface on the
    /// next stream.
    func testClearingDropsANoticeStillWaiting() {
        player.announceMove(notice, handOverAt: 112)
        player.clearBitrateNotice()
        player.raiseWaitingBitrateNotice(at: 200)
        XCTAssertNil(player.bitrateNotice)
    }
}
