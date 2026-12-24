//  What the stream's own downloads say the line carries: quick to see a line
//  fall away, slow to trust one that has come back, and nothing believed on
//  a single burst or once it has gone stale. And what a network change
//  throws away.

import XCTest
@testable import Aquarium

@MainActor
final class ThroughputEstimatorTests: XCTestCase {
    private func estimator() -> (ThroughputEstimator, (TimeInterval) -> Void) {
        let estimator = ThroughputEstimator()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        estimator.clock = { now }
        return (estimator, { now += $0 })
    }

    /// One reading a second for `seconds`.
    private func feed(_ estimator: ThroughputEstimator, _ advance: (TimeInterval) -> Void,
                      _ bitsPerSecond: Double, for seconds: Int) {
        for _ in 0..<seconds {
            advance(1)
            estimator.add(bitsPerSecond)
        }
    }

    func testNothingIsBelievedOnOneOrTwoReadings() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 10_000_000, for: 2)
        XCTAssertNil(estimator.estimate)
        feed(estimator, advance, 10_000_000, for: 1)
        XCTAssertEqual(estimator.estimate ?? 0, 10_000_000, accuracy: 1)
    }

    func testALineThatFallsAwayIsSeenWithinSeconds() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 20_000_000, for: 30)
        feed(estimator, advance, 2_000_000, for: 8)
        // The quick average has mostly moved; the slow one hasn't, and the
        // lower of the two is what counts.
        XCTAssertLessThan(estimator.estimate ?? .infinity, 5_000_000)
    }

    func testALineThatComesBackIsTrustedSlowly() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 2_000_000, for: 30)
        feed(estimator, advance, 20_000_000, for: 6)
        // The slow average holds it down: one good stretch isn't a good line.
        XCTAssertLessThan(estimator.estimate ?? .infinity, 10_000_000)
        feed(estimator, advance, 20_000_000, for: 60)
        XCTAssertGreaterThan(estimator.estimate ?? 0, 18_000_000)
    }

    func testAReadingAfterAQuietMinuteCountsAsNewsNotAMinutesWorth() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 10_000_000, for: 20)
        advance(50)
        estimator.add(2_000_000)
        // Weighted as a five-second gap, not fifty: the slow average barely moves.
        XCTAssertGreaterThan(estimator.estimate ?? 0, 3_000_000)
    }

    func testAnEstimateNobodyAddsToGoesStale() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 10_000_000, for: 5)
        advance(30)
        XCTAssertNotNil(estimator.estimate)
        XCTAssertTrue(estimator.isFresh(within: 120))
        XCTAssertFalse(estimator.isFresh(within: 20))
        advance(31)
        XCTAssertNil(estimator.estimate)
    }

    func testACheckReplacesWhatTheAveragesHad() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 2_000_000, for: 30)
        estimator.addCheck(25_000_000)
        XCTAssertEqual(estimator.estimate ?? 0, 25_000_000, accuracy: 1)
    }

    func testNonsenseReadingsAreIgnoredAndResetForgets() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 10_000_000, for: 5)
        estimator.add(0)
        estimator.add(-5)
        estimator.add(.infinity)
        XCTAssertEqual(estimator.estimate ?? 0, 10_000_000, accuracy: 1)
        estimator.reset()
        XCTAssertNil(estimator.estimate)
        XCTAssertNil(estimator.lastReadingAt)
    }

    // MARK: What a climb goes by

    func testAClimbOnALurchingLineGoesByItsLowEnd() {
        let (estimator, advance) = estimator()
        for second in 0..<60 {
            advance(1)
            estimator.add(second % 2 == 0 ? 4_000_000 : 40_000_000)
        }
        // A check caught at the top says 40; the last minute says 4 half the time.
        XCTAssertEqual(estimator.climbable(40_000_000), 4_000_000, accuracy: 1)
    }

    func testASteadyLineClimbsOnWhatItShows() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 20_000_000, for: 60)
        XCTAssertEqual(estimator.climbable(25_000_000), 20_000_000, accuracy: 1)
        XCTAssertEqual(estimator.climbable(18_000_000), 18_000_000, accuracy: 1, "never above the figure asked about")
    }

    func testWithFewReadingsLatelyItLooksBackFurther() {
        // mpv reads only while its cache fills: a settled stream's last
        // readings may be the refill after its last switch, minutes ago.
        let (estimator, advance) = estimator()
        feed(estimator, advance, 5_000_000, for: 3)
        advance(540)
        XCTAssertEqual(estimator.climbable(30_000_000), 5_000_000, accuracy: 1)
        advance(120)
        XCTAssertEqual(estimator.climbable(30_000_000), 30_000_000, accuracy: 1, "ten minutes on, they're history")
    }

    func testWhatSpeedChecksFoundIsRememberedLongerThanASlowSpell() {
        // Checks come minutes apart. On a line that swings, the last few
        // are what says a high one caught the top, so they outlast the ten
        // minutes a slow spell is held against a climb.
        let (estimator, advance) = estimator()
        estimator.addCheck(17_000_000)
        advance(260)
        estimator.addCheck(17_000_000)
        advance(500)
        estimator.addCheck(23_000_000)
        XCTAssertEqual(estimator.climbable(23_000_000), 17_000_000, accuracy: 1)
        advance(200)
        XCTAssertEqual(estimator.climbable(23_000_000), 23_000_000, accuracy: 1, "a quarter of an hour on, the first is history")
    }

    // MARK: Two speed checks in a row (2026-12-23)

    /// mpv at a small rung on a fast line reads nothing, so the dip's slow
    /// readings went on holding every check down for ten minutes.
    func testTwoChecksThatAgreeOutvoteOlderSlowReadings() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 2_000_000, for: 5)
        advance(120)
        estimator.addCheck(50_000_000)
        XCTAssertEqual(estimator.climbable(50_000_000), 2_000_000, accuracy: 1, "one fast check alone is not believed")
        advance(140)
        estimator.addCheck(47_000_000)
        XCTAssertEqual(estimator.climbable(47_000_000), 47_000_000, accuracy: 1)
        XCTAssertEqual(estimator.climbable(60_000_000), 47_000_000, accuracy: 1, "the lower of the two")
    }

    func testAStallBetweenTheTwoChecksCancelsIt() {
        let (estimator, advance) = estimator()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        let tick: (TimeInterval) -> Void = { advance($0); now += $0 }
        feed(estimator, tick, 2_000_000, for: 5)
        tick(120)
        estimator.addCheck(50_000_000)
        tick(60)
        let stalledAt = now
        tick(80)
        estimator.addCheck(50_000_000)
        XCTAssertEqual(estimator.climbable(50_000_000, troubledAt: stalledAt), 2_000_000, accuracy: 1)
        // Trouble from before the first of them is what they came after.
        XCTAssertEqual(estimator.climbable(50_000_000, troubledAt: stalledAt.addingTimeInterval(-100)),
                       50_000_000, accuracy: 1)
    }

    func testTwoChecksThatDisagreeAreALineThatSwings() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 2_000_000, for: 5)
        advance(120)
        estimator.addCheck(41_000_000)
        advance(140)
        estimator.addCheck(11_000_000)
        XCTAssertEqual(estimator.climbable(11_000_000), 2_000_000, accuracy: 1)
    }

    /// Checks in a row, 140 s apart as the policy makes them.
    private func check(_ estimator: ThroughputEstimator, _ advance: (TimeInterval) -> Void, _ megabits: [Double]) {
        for figure in megabits {
            advance(140)
            estimator.addCheck(figure * 1_000_000)
        }
    }

    /// Over eighty simulated lines that come and go, the pair rule took
    /// mpv's climbs that did not hold from 27% to 32%: 38 and 42 Mbps after
    /// 21, 3, 4 and 20 are a crest, not a line that came good.
    func testAPairAfterChecksThatDisagreeAmongThemselvesIsACrest() {
        let (estimator, advance) = estimator()
        check(estimator, advance, [21, 3, 4, 20, 38, 42])
        // The low end of all six, as before there was a pair rule.
        XCTAssertEqual(estimator.climbable(42_000_000), 4_000_000, accuracy: 1)
        // Two slower checks are enough, where they disagree.
        let (other, tick) = self.estimator()
        check(other, tick, [3, 12, 40, 41])
        XCTAssertEqual(other.climbable(41_000_000), 12_000_000, accuracy: 1)
    }

    func testAPairAfterSlowChecksThatAgreeIsALineThatCameGood() {
        let (estimator, advance) = estimator()
        check(estimator, advance, [3, 2.7, 3.2, 50, 48])
        XCTAssertEqual(estimator.climbable(48_000_000), 48_000_000, accuracy: 1)
        // One slow check alone has nothing to disagree with, and an earlier
        // check as fast as the pair is not held against it.
        let (other, tick) = self.estimator()
        check(other, tick, [45, 3, 50, 50])
        XCTAssertEqual(other.climbable(50_000_000), 50_000_000, accuracy: 1)
    }

    func testAnEarlierCheckThatHasBeenForgottenIsNotHeldAgainstAPair() {
        // Checks are kept fifteen minutes: 12 Mbps from longer ago than that
        // no longer says the line swings.
        let (estimator, advance) = estimator()
        check(estimator, advance, [12])
        advance(700)
        check(estimator, advance, [3, 50, 50])
        XCTAssertEqual(estimator.climbable(50_000_000), 50_000_000, accuracy: 1)
    }

    func testTwoChecksFarApartAreNotAPair() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 2_000_000, for: 5)
        advance(120)
        estimator.addCheck(50_000_000)
        advance(400)
        estimator.addCheck(50_000_000)
        XCTAssertEqual(estimator.climbable(50_000_000), 2_000_000, accuracy: 1)
    }

    func testWhatTheStreamShowedBetweenTheTwoChecksStillCounts() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 2_000_000, for: 5)
        advance(120)
        estimator.addCheck(50_000_000)
        advance(30)
        feed(estimator, advance, 6_000_000, for: 3)
        advance(110)
        estimator.addCheck(50_000_000)
        XCTAssertEqual(estimator.climbable(50_000_000), 6_000_000, accuracy: 1)
    }

    func testWithPlentyOfFreshReadingsTheyAreWhatCounts() {
        // AVPlayer reads with every segment: its last minute and a half is
        // the judge, pair of checks or not.
        let (estimator, advance) = estimator()
        estimator.addCheck(50_000_000)
        feed(estimator, advance, 4_000_000, for: 60)
        estimator.addCheck(50_000_000)
        XCTAssertEqual(estimator.climbable(50_000_000), 4_000_000, accuracy: 1)
    }

    // MARK: What sizes a step down (2026-12-23)

    private func memory(_ bitsPerSecond: Double, at: Date) -> SpeedMemory {
        var item = BaseItem()
        item.Id = "step-memory"
        return SpeedMemory(item: item, bitsPerSecond: bitsPerSecond, interface: .wifi, at: at)
    }

    func testAnOldSlowFigureNoLongerSizesAStepAnHourLater() {
        let then = Date(timeIntervalSince1970: 1_000_000)
        let slow = memory(3_000_000, at: then)
        XCTAssertNil(PlayerModel.knownThroughput(remembered: slow, reading: nil, engine: nil,
                                                 at: then.addingTimeInterval(3600)))
        XCTAssertEqual(PlayerModel.knownThroughput(remembered: slow, reading: nil, engine: 40_000_000,
                                                   at: then.addingTimeInterval(3600)), 40_000_000)
        XCTAssertNil(slow.forStepDown(at: then.addingTimeInterval(601)))
    }

    func testARecentFigureIsStillUsed() {
        let then = Date(timeIntervalSince1970: 1_000_000)
        let slow = memory(3_000_000, at: then)
        XCTAssertEqual(PlayerModel.knownThroughput(remembered: slow, reading: nil, engine: nil,
                                                   at: then.addingTimeInterval(300)), 3_000_000)
        XCTAssertEqual(PlayerModel.knownThroughput(remembered: slow, reading: nil, engine: 40_000_000,
                                                   at: then.addingTimeInterval(300)), 3_000_000, "the lower")
    }

    func testAFreshReadingIsBelievedOverAnOlderRememberedFigure() {
        let then = Date(timeIntervalSince1970: 1_000_000)
        let slow = memory(3_000_000, at: then)
        let reading = (bitsPerSecond: 20_000_000.0, at: then.addingTimeInterval(200))
        XCTAssertEqual(PlayerModel.knownThroughput(remembered: slow, reading: reading, engine: 9_000_000,
                                                   at: then.addingTimeInterval(205)), 20_000_000)
        // Remembered since the reading was taken, it counts beside it.
        let newer = memory(3_000_000, at: then.addingTimeInterval(202))
        XCTAssertEqual(PlayerModel.knownThroughput(remembered: newer, reading: reading, engine: nil,
                                                   at: then.addingTimeInterval(205)), 3_000_000)
    }

    func testAClimbOnAReadingRefreshesWhatIsRemembered() {
        let player = PlayerModel.shared
        var item = BaseItem()
        item.Id = "climb-memory"
        let (was, memory) = (player.item, player.speedMemory)
        defer { (player.item, player.speedMemory) = (was, memory) }
        player.item = item
        player.speedMemory = SpeedMemory(item: item, bitsPerSecond: 3_000_000, interface: .wifi,
                                         at: Date().addingTimeInterval(-3000))
        player.rememberClimb(on: 30_000_000)
        XCTAssertEqual(player.speedMemory?.bitsPerSecond, 30_000_000)
        XCTAssertEqual(player.speedMemory?.itemId, item.Id)
        XCTAssertLessThan(abs(player.speedMemory?.at.timeIntervalSinceNow ?? 100), 5, "and it is news again")
    }

    func testTooFewReadingsSayNothing() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 5_000_000, for: 2)
        XCTAssertEqual(estimator.climbable(30_000_000), 30_000_000, accuracy: 1)
        estimator.add(5_000_000)
        estimator.reset()
        XCTAssertEqual(estimator.climbable(30_000_000), 30_000_000, accuracy: 1, "reset forgets them too")
    }

    // MARK: A reading a long transfer made (2026-12-23)

    /// AVPlayer reads the line when a segment is whole. With the line at
    /// 4 Mbps under a 15.6 Mbps stream that is a reading every twenty
    /// seconds or so, each of them that long a look at the line.
    func testAReadingOfALongTransferCountsForTheTimeItTook() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 40_000_000, for: 60)
        advance(23)
        estimator.add(4_000_000, over: 23)
        advance(19)
        estimator.add(4_000_000, over: 19)
        XCTAssertLessThan(estimator.estimate ?? .infinity, 4_300_000)
        XCTAssertEqual(Quality.fitting(estimator.estimate ?? 0, source: nil), 2_500_000,
                       "the step down is sized for the line, not for a rung above it")
    }

    /// As it was, and still is for an engine that doesn't say: a reading
    /// after a gap counts for five seconds, and the same two leave the
    /// estimate near 8 Mbps, where the 5 Mbps rung fits.
    func testAReadingAfterAGapWithNoSpanCountsForFiveSeconds() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 40_000_000, for: 60)
        advance(23)
        estimator.add(4_000_000)
        advance(19)
        estimator.add(4_000_000)
        XCTAssertGreaterThan(estimator.estimate ?? 0, 7_000_000)
    }

    func testAReadingsSpanIsNeverMoreThanTheTimeSinceTheLast() {
        let (spanned, advanceSpanned) = estimator()
        let (plain, advancePlain) = estimator()
        feed(spanned, advanceSpanned, 40_000_000, for: 60)
        feed(plain, advancePlain, 40_000_000, for: 60)
        advanceSpanned(2)
        advancePlain(2)
        spanned.add(4_000_000, over: 300)
        plain.add(4_000_000)
        XCTAssertEqual(spanned.estimate ?? 0, plain.estimate ?? 1, accuracy: 1)
    }

    func testTheMeterSaysHowLongAReadingsTransferTook() {
        var meter = AVEngine.TransferMeter()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertNil(meter.reading(bytes: 1_000_000, transferSeconds: 2, at: start))
        XCTAssertNil(meter.span)
        let reading = meter.reading(bytes: 12_500_000, transferSeconds: 25, at: start.addingTimeInterval(23))
        XCTAssertEqual(reading ?? 0, 4_000_000, accuracy: 1)
        XCTAssertEqual(meter.span ?? 0, 23, accuracy: 0.001)
        XCTAssertNil(meter.reading(bytes: 12_501_000, transferSeconds: 25.1, at: start.addingTimeInterval(24)))
        XCTAssertNil(meter.span, "no reading, no span")
    }

    // MARK: A network change, in the player

    func testANetworkChangeForgetsWhatTheOldLineShowed() {
        let player = PlayerModel.shared
        for _ in 0..<5 { player.throughput.add(10_000_000) }
        var item = BaseItem()
        item.Id = "network-change"
        player.speedMemory = SpeedMemory(item: item, bitsPerSecond: 10_000_000, interface: .wifi)
        player.networkChanged()
        XCTAssertNil(player.throughput.estimate)
        XCTAssertNil(player.speedMemory, "the next episode mustn't reuse the old network's speed")
    }
}
