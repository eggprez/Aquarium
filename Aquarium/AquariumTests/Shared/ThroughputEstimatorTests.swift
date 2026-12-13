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

    func testTooFewReadingsSayNothing() {
        let (estimator, advance) = estimator()
        feed(estimator, advance, 5_000_000, for: 2)
        XCTAssertEqual(estimator.climbable(30_000_000), 30_000_000, accuracy: 1)
        estimator.add(5_000_000)
        estimator.reset()
        XCTAssertEqual(estimator.climbable(30_000_000), 30_000_000, accuracy: 1, "reset forgets them too")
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
