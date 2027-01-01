//  A climb that fails, and a top that takes more than its rung.
//
//  From one film on an Apple TV (2026-12-31): an 87 Mbps 4K file, whose top
//  under Auto is the server's copy of its picture at that weight, on a line
//  that read 170 Mbps for a second and a half and held a good deal less. The
//  top was climbed to three times on the short check, froze within twenty
//  seconds each time, and each time the step down was sized by the trickle
//  arriving while the picture stood: 1440p, then 720p, then 480p, on a line
//  that had carried 1440p for a quarter of an hour.
//
//  So: a climb that fails goes back to the rung it left, and the climb is held
//  under the rung that failed; a heavy top is climbed to only on the longer
//  test, is given up for the title once it has failed, and is never a step
//  down from the file itself.

import XCTest
@testable import Aquarium

@MainActor
final class AutoHeavyTopTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 0)
    private var position = 1000.0

    /// The film of the report: its top is the 4K rung, and takes 88.8 Mbps.
    /// (A light film here is a 4K one whose top takes no more than its rung.)
    private let top = 36_000_000
    private let need = 88_800_000

    private func advance(_ seconds: TimeInterval) {
        now += seconds
        position += seconds
    }

    /// A policy on a clock the test moves, two minutes into a stream at
    /// `playing`: past every grace an opening is given.
    private func policy(playing: Int?, heavy: Bool = true) -> AdaptiveQuality {
        _ = playing  // The rung is the player's to say, on every call; Auto draws no line of its own.
        let policy = AdaptiveQuality()
        policy.clock = { [unowned self] in self.now }
        policy.begin(inherited: false, ceiling: nil, powerCap: nil, top: top,
                     topNeed: heavy ? need : nil, checks: true)
        advance(120)
        return policy
    }

    /// Our own move to `bitrate`, opened.
    private func moved(_ policy: AdaptiveQuality, to bitrate: Int, heavy: Bool = true) {
        policy.begin(inherited: true, ceiling: bitrate, powerCap: nil, top: top,
                     topNeed: heavy ? need : nil, checks: true)
        policy.noteOpened()
    }

    private func playHealthy(_ policy: AdaptiveQuality, for seconds: Int) {
        for _ in stride(from: 0, to: seconds, by: 10) {
            policy.sample(position: position, buffered: position + 30, paused: false, buffering: false,
                          droppedFrames: nil)
            advance(10)
        }
        policy.sample(position: position, buffered: position + 30, paused: false, buffering: false,
                      droppedFrames: nil)
    }

    /// Two stalls, the second sixteen seconds and more into the stream.
    private func stallTwice(_ policy: AdaptiveQuality) {
        advance(16)
        policy.noteStall()
        advance(6)
        policy.noteStall()
    }

    // MARK: A climb that fails goes back where it came from

    func testAClimbThatStallsGoesBackToTheRungItLeftAndNotTheRungBetween() {
        let policy = policy(playing: 5_000_000, heavy: false)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000, heavy: false)
        stallTwice(policy)
        // 1080p is the next rung down; 720p is what played before the climb.
        let decision = policy.decide(currentBitrate: 20_000_000)
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.bitrate, 5_000_000)
    }

    func testAnOrdinaryRungThatFailsIsStillSizedByALineThatFellFurther() {
        // The line lurched from 40 Mbps to 2 as the climb was made: it does
        // not carry the rung it left either, and the reading is of the line.
        let policy = policy(playing: 5_000_000, heavy: false)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000, heavy: false)
        stallTwice(policy)
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000, measured: 2_000_000)?.bitrate, 2_500_000)
    }

    func testTheClimbIsHeldUnderTheRungThatFailedAndNotAtTheRungGoneBackTo() {
        let policy = policy(playing: 5_000_000, heavy: false)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000, heavy: false)
        stallTwice(policy)
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 5_000_000)
        moved(policy, to: 5_000_000, heavy: false)
        playHealthy(policy, for: 80)
        // The rungs between are still there to climb to; 1440p is not.
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        XCTAssertTrue(policy.noteCheck(200_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 16_000_000)
    }

    func testAfterTheHoldTheRungThatFailedMayBeTriedAgain() {
        let policy = policy(playing: 16_000_000, heavy: false)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 16_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 36_000_000)
        moved(policy, to: 36_000_000, heavy: false)
        stallTwice(policy)
        // Four rungs up, and back all four.
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000)?.bitrate, 16_000_000)
        moved(policy, to: 16_000_000, heavy: false)
        playHealthy(policy, for: 200)
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 16_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 20_000_000, "held under 4K for now")
        moved(policy, to: 20_000_000, heavy: false)
        playHealthy(policy, for: 500)
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 20_000_000), "ten minutes on, it may look again")
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 36_000_000)
    }

    func testAClimbThatCouldNotBeLinedUpIsHeldUnderTheRungTried() {
        let policy = policy(playing: 5_000_000, heavy: false)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
        policy.noteClimbFailed(currentBitrate: 5_000_000)
        playHealthy(policy, for: 200)
        XCTAssertTrue(policy.noteCheck(200_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 16_000_000)
    }

    func testAStreamThatFailedJustAfterAClimbGoesBackToo() {
        let policy = policy(playing: 5_000_000, heavy: false)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000, heavy: false)
        advance(20)
        XCTAssertEqual(policy.stepDownAfterFailure(currentBitrate: 20_000_000, measured: nil), 5_000_000)
    }

    func testAHeavyTopThatFailedToPlayGoesBackWhateverWasMeasured() {
        let policy = policy(playing: 20_000_000)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 36_000_000)
        moved(policy, to: 36_000_000)
        advance(20)
        XCTAssertEqual(policy.stepDownAfterFailure(currentBitrate: 36_000_000, measured: 1_000_000), 20_000_000)
    }

    // MARK: A top that takes more than its rung

    func testAShortCheckClimbsOnlyToTheRungUnderAHeavyTop() {
        let policy = policy(playing: 5_000_000)
        playHealthy(policy, for: 80)
        // 250 Mbps for a second and a half: room for 88.8 twice over.
        XCTAssertTrue(policy.noteCheck(250_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
    }

    func testTheLongerTestIsAskedForOnlyWhereTheTopIsHeavyAndInReach() {
        let heavy = policy(playing: 20_000_000)
        XCTAssertTrue(heavy.wantsSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        XCTAssertFalse(heavy.wantsSustainedCheck(100_000_000, currentBitrate: 20_000_000), "no room for it anyway")
        XCTAssertFalse(heavy.wantsSustainedCheck(250_000_000, currentBitrate: 36_000_000), "already there")
        let light = policy(playing: 20_000_000, heavy: false)
        XCTAssertFalse(light.wantsSustainedCheck(250_000_000, currentBitrate: 20_000_000))
    }

    func testTheLongerTestWithRoomClimbsToTheHeavyTop() {
        let policy = policy(playing: 20_000_000)
        playHealthy(policy, for: 80)
        XCTAssertFalse(policy.noteCheck(250_000_000, currentBitrate: 20_000_000, free: true), "not on the stream's own reading")
        XCTAssertTrue(policy.noteSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        let decision = policy.decide(currentBitrate: 20_000_000)
        XCTAssertEqual(decision?.bitrate, 36_000_000)
        XCTAssertEqual(decision?.isDrop, false)
    }

    func testTheLongerTestShortOfTheTopHoldsItOffForTenMinutes() {
        let policy = policy(playing: 20_000_000)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
        // 169 is what 88.8 takes with a climb's share; the line held 100.
        XCTAssertFalse(policy.noteSustainedCheck(100_000_000, currentBitrate: 20_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 20_000_000))
        playHealthy(policy, for: 500)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 20_000_000), "not timed for it again meanwhile")
        playHealthy(policy, for: 120)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
    }

    func testTheLongerTestShortOfTheTopStillClimbsToTheRungUnderIt() {
        let policy = policy(playing: 5_000_000)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteSustainedCheck(100_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
    }

    func testAShortCheckUnderAHeavyTopWaitsLongerEachTimeAndDoesNotAskEveryTwoMinutes() {
        // The longer test gave no answer, so the short one stands alone.
        let policy = policy(playing: 20_000_000)
        playHealthy(policy, for: 80)
        XCTAssertFalse(policy.noteCheck(250_000_000, currentBitrate: 20_000_000, measured: 250_000_000))
        playHealthy(policy, for: 130)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000), "two minutes the first time")
        XCTAssertFalse(policy.noteCheck(250_000_000, currentBitrate: 20_000_000, measured: 250_000_000))
        playHealthy(policy, for: 130)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 20_000_000), "four the second")
        playHealthy(policy, for: 120)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
    }

    /// The film of the report, from 1440p: up on the longer test, a freeze.
    private func climbedToTheTopAndFroze() -> AdaptiveQuality {
        let policy = policy(playing: 20_000_000)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 36_000_000)
        moved(policy, to: 36_000_000)
        stallTwice(policy)
        return policy
    }

    func testAHeavyTopThatFailsGoesBackTo1440pAndNotTo720p() {
        let policy = climbedToTheTopAndFroze()
        // 9 Mbps trickled in while it stood: that was the step to 720p.
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000, measured: 9_000_000)?.bitrate, 20_000_000)
    }

    func testAHeavyTopThatFailsIsGivenUpForTheRestOfTheFilm() {
        let policy = climbedToTheTopAndFroze()
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000)
        // An hour and a half on, past every hold there is.
        playHealthy(policy, for: 5400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
        XCTAssertFalse(policy.wantsSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        XCTAssertFalse(policy.noteSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 20_000_000))
    }

    func testGivenUpItCanStillBeClimbedBackToFromLowerDown() {
        let policy = climbedToTheTopAndFroze()
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 5_000_000)
        playHealthy(policy, for: 3000)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        XCTAssertTrue(policy.noteCheck(250_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000, "to 1440p, and no further")
    }

    func testAHeavyTopThatCouldNotBeLinedUpIsGivenUpToo() {
        let policy = policy(playing: 20_000_000)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 36_000_000)
        policy.noteClimbFailed(currentBitrate: 20_000_000)
        playHealthy(policy, for: 5400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
    }

    func testAClimbGivenUpForTheViewerGivesNothingUp() {
        let policy = policy(playing: 20_000_000)
        playHealthy(policy, for: 80)
        XCTAssertTrue(policy.noteSustainedCheck(250_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 36_000_000)
        policy.noteClimbAbandoned()
        playHealthy(policy, for: 200)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
    }

    func testTheNextFilmHasATopOfItsOwn() {
        let policy = climbedToTheTopAndFroze()
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000)?.bitrate, 20_000_000)
        policy.begin(inherited: true, ceiling: 20_000_000, powerCap: nil, top: top, topNeed: need, checks: true,
                     newTitle: true)
        policy.noteOpened()
        playHealthy(policy, for: 3000)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
        XCTAssertTrue(policy.noteSustainedCheck(250_000_000, currentBitrate: 20_000_000))
    }

    func testAHeavyTopThatGivesGroundSoonAfterItOpenedIsGivenUp() {
        // Opened there on the home network, with no check: two minutes in.
        let policy = policy(playing: 36_000_000)
        stallTwice(policy)
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000)
        playHealthy(policy, for: 5400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
    }

    func testAHeavyTopThatPlayedAWhileBeforeAStallIsNotGivenUp() {
        let policy = policy(playing: 36_000_000)
        playHealthy(policy, for: 600)
        stallTwice(policy)
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000)
        playHealthy(policy, for: 200)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
        XCTAssertTrue(policy.wantsSustainedCheck(250_000_000, currentBitrate: 20_000_000))
    }

    func testALightTopThatGivesGroundSoonAfterItOpenedIsNot() {
        let policy = policy(playing: 36_000_000, heavy: false)
        stallTwice(policy)
        XCTAssertEqual(policy.decide(currentBitrate: 36_000_000)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000, heavy: false)
        playHealthy(policy, for: 200)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
    }

    // MARK: The file itself under Auto

    func testTheFileStallingDoesNotStepDownToACopyOfTheSameWeight() {
        // Auto taken over from Original: the file plays on until something
        // moves it. "4K" under it is the same 87 Mbps.
        let policy = policy(playing: nil)
        stallTwice(policy)
        let decision = policy.decide(currentBitrate: nil)
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000)
        playHealthy(policy, for: 5400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 20_000_000), "and that copy is not climbed to later")
    }

    func testTheFileFailingDoesNotReopenAsACopyOfTheSameWeight() {
        let policy = policy(playing: nil)
        XCTAssertEqual(policy.stepDownAfterFailure(currentBitrate: nil, measured: nil), 20_000_000)
    }

    func testALightFileStallingStepsToItsTopAsEver() {
        let policy = policy(playing: nil, heavy: false)
        stallTwice(policy)
        XCTAssertEqual(policy.decide(currentBitrate: nil)?.bitrate, 36_000_000)
    }

    // MARK: The longer test's arithmetic

    func testTheLongerTestIsTheSlowestOfItsDownloads() {
        XCTAssertEqual(SpeedCheck.sustained([180_000_000, 60_000_000, 150_000_000]), 60_000_000)
        XCTAssertNil(SpeedCheck.sustained([]))
    }

    func testADownloadIsAnAverageOverAllOfItsSeconds() {
        // 100 MB in five seconds, whatever second of it nothing came in.
        XCTAssertEqual(SpeedCheck.pieceRate(bytes: 100_000_000, seconds: 5), 160_000_000)
        XCTAssertNil(SpeedCheck.pieceRate(bytes: 200_000, seconds: 2), "too little to say")
        // All of it in a tenth of a second is a very fast line, not no answer.
        XCTAssertEqual(SpeedCheck.pieceRate(bytes: 100_000_000, seconds: 0.1), 8_000_000_000)
        XCTAssertNil(SpeedCheck.pieceRate(bytes: 100_000_000, seconds: 0))
    }

    func testTheLongerTestRunsEightSecondsOrSixHundredMegabytes() {
        XCTAssertTrue(SpeedCheck.wantsAnotherPiece(seconds: 4.7, bytes: 100_000_000))
        XCTAssertFalse(SpeedCheck.wantsAnotherPiece(seconds: 8.1, bytes: 170_000_000))
        XCTAssertFalse(SpeedCheck.wantsAnotherPiece(seconds: 4.8, bytes: 600_000_000))
    }
}
