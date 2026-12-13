//  When the "Quality up / Quality down" notice goes up and comes down
//  (2026-12-09). An Auto move is handed over: the old stream plays on for
//  some seconds while the new one is lined up. The notice used to go up as
//  the move was decided and come down four seconds later, long before
//  anything changed. It now goes up three seconds before the swap and stays
//  until the new stream is on screen. A climb's goes up only with the new
//  picture (2026-12-11).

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
        player.moveLinedUp(at: 112)
        XCTAssertNil(player.bitrateNotice, "up many seconds early")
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
        player.moveLinedUp(at: 112)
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

    /// A move is not announced until its stream is ready to swap in: a climb
    /// the line can't carry is given up without a word, where it used to
    /// say "Quality up" and then stay where it was.
    func testAMoveNotYetLinedUpIsNotAnnounced() {
        player.announceMove(notice, handOverAt: 112)
        player.raiseWaitingBitrateNotice(at: 111)
        XCTAssertNil(player.bitrateNotice, "announced a stream that isn't ready")
        // Given up: nothing was ever shown.
        player.clearBitrateNotice()
        XCTAssertNil(player.bitrateNotice)
    }

    /// Lined up late, past the three-second mark, it goes up as it is ready.
    func testAMoveLinedUpLateIsAnnouncedThen() {
        player.announceMove(notice, handOverAt: 112)
        player.position = 111
        player.raiseWaitingBitrateNotice(at: 111)
        XCTAssertNil(player.bitrateNotice)
        player.moveLinedUp(at: 112)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
    }

    /// The new stream was late and the change was put off: the notice goes
    /// by where it is made, not where it was first asked for. One stood for
    /// 33 s over tries that missed (2026-12-12).
    func testAChangePutOffIsAnnouncedBeforeWhereItIsMade() {
        player.announceMove(notice, handOverAt: 112)
        player.position = 118
        player.moveLinedUp(at: 130)
        XCTAssertNil(player.bitrateNotice, "up twelve seconds early")
        player.raiseWaitingBitrateNotice(at: 126.5)
        XCTAssertNil(player.bitrateNotice)
        player.raiseWaitingBitrateNotice(at: 127)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
    }

    /// The old file ran out and the change is made there and then.
    func testAChangeMadeAtOnceIsAnnouncedAtOnce() {
        player.announceMove(notice, handOverAt: 112)
        player.position = 104
        player.moveLinedUp(at: nil)
        XCTAssertEqual(player.bitrateNotice?.id, notice.id)
    }

    /// While the next stream is lined up the pill and the Quality card stay
    /// on the one playing; they used to claim the new one for up to half a
    /// minute, and go back without a word when a climb was given up.
    func testTheQualityShownStaysOnWhatIsPlayingUntilTheSwap() {
        player.currentBitrate = 4_000_000
        player.handingOverFrom = .init(bitrate: 1_500_000)
        XCTAssertEqual(player.playingBitrate, 1_500_000)
        player.moveStreamAppeared(by: .handOver)
        XCTAssertEqual(player.playingBitrate, 4_000_000)

        // From the original (no bitrate) down to a transcode.
        player.handingOverFrom = .init(bitrate: nil)
        XCTAssertNil(player.playingBitrate)
        // A hand-over that falls back to an ordinary load shows the new one.
        player.moveBecameCutOver()
        XCTAssertEqual(player.playingBitrate, 4_000_000)

        // A climb given up clears it too.
        player.handingOverFrom = .init(bitrate: 1_500_000)
        player.clearBitrateNotice()
        XCTAssertNil(player.handingOverFrom)
        player.currentBitrate = nil
    }

    /// An Auto move that, by its turn, asks for the rung already playing is
    /// dropped rather than reloaded and announced.
    func testAnAutoMoveToTheRungAlreadyPlayingIsNoMove() {
        var options = StreamOptions()
        XCTAssertTrue(PlayerModel.isNoMove(to: 4_000_000, from: 4_000_000, options: options))
        XCTAssertTrue(PlayerModel.isNoMove(to: nil, from: nil, options: options))
        XCTAssertFalse(PlayerModel.isNoMove(to: 4_000_000, from: 1_500_000, options: options))
        XCTAssertFalse(PlayerModel.isNoMove(to: nil, from: 4_000_000, options: options))
        // Leaving a forced transcode of the original is a move.
        options.forceTranscode = true
        XCTAssertFalse(PlayerModel.isNoMove(to: nil, from: nil, options: options))
    }

    private let climb = PlayerModel.BitrateNotice(isUp: true, headline: "1080p", detail: "Network improved")

    /// "Upgrading to 1080p" over a picture that stayed at 720p: the swap
    /// fell through after the notice was up (2026-12-11).
    func testAClimbIsAnnouncedOnlyOnceItsPictureIsThere() {
        player.announceMove(climb, handOverAt: 112)
        player.moveLinedUp(at: 112)
        player.raiseWaitingBitrateNotice(at: 111.9)
        XCTAssertNil(player.bitrateNotice, "lined up is not swapped in")
        player.moveStreamAppeared(by: .firstFrame)
        XCTAssertNil(player.bitrateNotice, "the old stream's frame after a seek")
        player.moveStreamAppeared(by: .handOver)
        XCTAssertEqual(player.bitrateNotice?.id, climb.id)
        XCTAssertEqual(player.bitrateNoticeHold, .timed, "for its usual few seconds")
        XCTAssertNotNil(player.bitrateNoticeDismissal)
    }

    func testAClimbLinedUpAndThenGivenUpIsNeverAnnounced() {
        player.announceMove(climb, handOverAt: 112)
        player.moveLinedUp(at: 112)
        player.raiseWaitingBitrateNotice(at: 111.9)
        player.clearBitrateNotice()
        player.moveStreamAppeared(by: .firstFrame)
        XCTAssertNil(player.bitrateNotice)
    }

    func testACutOverClimbWaitsForItsFirstFrame() {
        player.announceMove(climb, handOverAt: nil)
        XCTAssertNil(player.bitrateNotice)
        player.moveStreamAppeared(by: .firstFrame)
        XCTAssertEqual(player.bitrateNotice?.id, climb.id)
    }

    /// What a recovery carries over: the notice of a move not on screen yet,
    /// shown or still waiting, and nothing that has had its say.
    func testAMoveStaysUnfinishedUntilItsStreamAppears() {
        XCTAssertNil(player.unfinishedBitrateNotice)
        player.announceMove(notice, handOverAt: 112)
        XCTAssertEqual(player.unfinishedBitrateNotice?.id, notice.id, "waiting")
        player.moveLinedUp(at: 112)
        player.raiseWaitingBitrateNotice(at: 109)
        XCTAssertEqual(player.unfinishedBitrateNotice?.id, notice.id, "up, the swap still to come")
        player.moveStreamAppeared(by: .handOver)
        XCTAssertNil(player.unfinishedBitrateNotice)
        player.showBitrateNotice(notice)
        XCTAssertNil(player.unfinishedBitrateNotice, "one that only announces itself")
    }

    /// Clearing drops a notice still waiting, so it can't surface on the
    /// next stream.
    func testClearingDropsANoticeStillWaiting() {
        player.announceMove(notice, handOverAt: 112)
        player.moveLinedUp(at: 112)
        player.clearBitrateNotice()
        player.raiseWaitingBitrateNotice(at: 200)
        XCTAssertNil(player.bitrateNotice)
    }
}
