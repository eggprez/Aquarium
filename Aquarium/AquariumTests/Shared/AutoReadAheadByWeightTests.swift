//
//  AutoReadAheadByWeightTests.swift
//  AquariumTests
//
//  The read-ahead, by what the stream weighs. mpv's is a size in bytes, so a
//  heavy film has few seconds of it: 150 MiB is fourteen seconds at 87 Mbps,
//  and the rules that call ten seconds "low" and twelve "healthy" took a
//  full cache for a line falling behind (a real Apple TV, 2026-12-31). The
//  cache grows with the stream where there is the memory for it (Apple TV
//  and Mac), the two figures are shares of what it can hold where there is
//  not, a full cache gives no reading of the line, and the end of the film
//  in hand is not a read-ahead running down.
//

import XCTest
@testable import Aquarium

@MainActor
final class AutoReadAheadByWeightTests: XCTestCase {
    private let mib: Int64 = 1 << 20

    // MARK: The cache, sized to the stream

    func testACacheThatHoldsTwelveSecondsGrowsToHoldThirty() {
        let tuning = MPVEngine.Tuning.plugged
        // 120 MiB ahead is 12 s: 10 MiB a second, about 84 Mbps.
        let size = tuning.grown(from: 150 * mib, heldBytes: 120 * mib, heldSeconds: 12)
        XCTAssertEqual(size, 330 * mib, "thirty seconds and a tenth over")
    }

    func testItGrowsNoFurtherThanTheMost() {
        let tuning = MPVEngine.Tuning.plugged
        XCTAssertEqual(tuning.grown(from: 150 * mib, heldBytes: 140 * mib, heldSeconds: 7), 400 * mib)
        XCTAssertNil(tuning.grown(from: 400 * mib, heldBytes: 390 * mib, heldSeconds: 19), "already there")
    }

    func testACacheWithSecondsEnoughIsLeftAlone() {
        let tuning = MPVEngine.Tuning.plugged
        XCTAssertNil(tuning.grown(from: 150 * mib, heldBytes: 145 * mib, heldSeconds: 77))
    }

    func testALineStillFillingItSaysNothingOfItsSize() {
        let tuning = MPVEngine.Tuning.plugged
        // Five seconds in hand because that is all that has arrived.
        XCTAssertNil(tuning.grown(from: 150 * mib, heldBytes: 50 * mib, heldSeconds: 5))
        XCTAssertNil(tuning.grown(from: 150 * mib, heldBytes: 140 * mib, heldSeconds: 2), "too little to weigh it by")
    }

    func testItDoesNotGrowByASliver() {
        let tuning = MPVEngine.Tuning.plugged
        XCTAssertNil(tuning.grown(from: 330 * mib, heldBytes: 300 * mib, heldSeconds: 29.5))
    }

    func testAPhonesCacheStaysAsItIs() {
        let tuning = MPVEngine.Tuning.handheld
        XCTAssertNil(tuning.grown(from: 64 * mib, heldBytes: 62 * mib, heldSeconds: 6))
    }

    func testHowMuchOfAStreamACacheHolds() {
        XCTAssertEqual(MPVEngine.Tuning.holds(150 * mib, heldBytes: 100 * mib, heldSeconds: 10) ?? 0, 15, accuracy: 0.001)
        XCTAssertNil(MPVEngine.Tuning.holds(150 * mib, heldBytes: 20 * mib, heldSeconds: 2))
        XCTAssertNil(MPVEngine.Tuning.holds(150 * mib, heldBytes: 0, heldSeconds: 10))
    }

    // MARK: The rules, where the cache is small

    private func runningPolicy(checks: Bool = false)
        -> (AdaptiveQuality, (TimeInterval) -> Void, () -> Double) {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: nil, powerCap: nil, checks: checks)
        now += 120
        var position = 1000.0
        return (policy, { now += $0; position += $0 }, { position })
    }

    /// A minute of a read-ahead sitting at `runway`, on a line reading no
    /// more than the stream takes; the step down, if one came.
    private func hover(at runway: Double, cap: Double?) -> AdaptiveQuality.Decision? {
        let (policy, advance, position) = runningPolicy()
        for _ in 0..<60 {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 88_000_000, needed: 88_500_000, runwayCap: cap)
            if let decision = policy.decide(currentBitrate: 36_000_000, measured: nil) { return decision }
            advance(1)
        }
        return nil
    }

    func testAFullSmallCacheIsNotAReadAheadStuckLow() {
        // Six seconds is all 64 MiB holds of this film; 5.5 of them is full.
        XCTAssertNil(hover(at: 5.5, cap: 6))
    }

    func testTheSameSecondsWithRoomForMoreAreStuckLow() {
        XCTAssertEqual(hover(at: 5.5, cap: nil)?.isDrop, true)
        XCTAssertEqual(hover(at: 5.5, cap: 30)?.isDrop, true, "a cache that holds thirty is not full at five")
    }

    func testASmallCacheNearlyEmptyIsStillLow() {
        XCTAssertEqual(hover(at: 2, cap: 6)?.isDrop, true)
    }

    func testAFullSmallCacheCountsAsPlayingCleanly() {
        // Healthy is what lets a climb be looked into: with tests on, the
        // policy asks for one after its clean stretch.
        func asksForACheck(cap: Double?) -> Bool {
            let (policy, advance, position) = runningPolicy(checks: true)
            for _ in 0..<90 {
                policy.sample(position: position(), buffered: position() + 5.5, paused: false, buffering: false,
                              droppedFrames: nil, runwayCap: cap)
                advance(1)
            }
            return policy.wantsSpeedCheck(currentBitrate: 5_000_000)
        }
        XCTAssertTrue(asksForACheck(cap: 6))
        XCTAssertFalse(asksForACheck(cap: nil), "five seconds of a cache with room is not playing cleanly")
    }

    // MARK: The end of the film

    func testTheEndOfTheFilmInHandIsNotAReadAheadRunningDown() {
        let (policy, advance, _) = runningPolicy()
        // Twenty-five seconds from the end with the rest already fetched:
        // the read-ahead can only shrink.
        var position = 695.0
        var stepped = false
        while position < 718 {
            policy.sample(position: position, buffered: 716, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 62_000_000, needed: 88_500_000, duration: 720)
            if policy.decide(currentBitrate: 36_000_000, measured: nil) != nil { stepped = true }
            advance(1)
            position += 1
        }
        XCTAssertFalse(stepped)
    }

    func testTheSameReadAheadMidFilmStillStepsDown() {
        let (policy, advance, _) = runningPolicy()
        var position = 300.0
        var stepped = false
        while position < 323 {
            policy.sample(position: position, buffered: 321, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 62_000_000, needed: 88_500_000, duration: 720)
            if policy.decide(currentBitrate: 36_000_000, measured: nil) != nil { stepped = true }
            advance(1)
            position += 1
        }
        XCTAssertTrue(stepped)
    }
}
