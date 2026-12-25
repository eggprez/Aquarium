//  The numbers Auto quality runs on, pinned. This app is the reference and
//  the Linux app a hand port of it (`Linux/src/adaptive.ts`,
//  `throughput.ts`, `playback.ts`); the two drifted once already (holds of
//  ten minutes here and five there, a climb sized at 0.75 of an opening's
//  share here and not there, a different ladder). The table below is word
//  for word the one in the Linux app's test,
//  `Linux/tests/unit/auto-shared-numbers.test.ts`: a number changed in one
//  app fails that app's test until the table is changed, and the table is
//  changed in both files or neither.
//
//  Times are seconds, sizes megabits a second (megabytes for the speed
//  check's downloads), read-aheads seconds, the rest shares or counts. What
//  the two apps do differently on purpose is not here; it is listed in
//  `Linux/TESTING.md` ("Auto quality: where Linux and Apple differ").

import XCTest
@testable import Aquarium

@MainActor
final class AutoSharedNumbersTests: XCTestCase {
    // BEGIN SHARED TABLE (identical in auto-shared-numbers.test.ts)
    private let shared = """
    ladderMbps 36 20 16 10 5 2.5
    ladderWidths 3840 2560 1920 1920 1280 854
    ladderHeights 2160 1440 1080 1080 720 480
    copyMarginMbps 1.5
    copyCeilingLimitMbps 120
    headroom 0.7
    climbShare 0.75
    stallWindow 60
    stallsToDrop 2
    sameStall 5
    longStall 8
    startupGrace 15
    switchCooldown 45
    manualGrace 90
    seekGrace 12
    seekRefillLimit 30
    seekJump 5
    dropWindow 20
    dropsToDrop 120
    healthyRunway 12
    upshiftAfter 300
    blindRetry 60
    vetoReadingFresh 45
    upshiftProbation 90
    holdTimes 600 1200 2400
    lowRunway 10
    drainBy 2
    drainSettle 5
    handOverRunwayMPV 40
    drainDeficit 1
    blindFall 0.15
    blindFloor 8
    blindShare 0.3
    trailSpan 6
    longTrailSpan 20
    longTrailSettle 15
    fallShowedFor 60
    lowStuck 20
    vanishRate 2.5
    vanishSlack 3
    refillMargin 1.2
    checkAfter 75
    checkBackoff 120 240 480 600
    freeReadingFresh 120
    checkQuietWait 20
    stepMemory 600
    lineMemory 14400
    slowOpening 25
    openingJudgedAfter 8
    earlyStallJudgedAfter 4
    speedCheckMB 8
    speedCheckShortRead 1.5
    speedCheckLongerMB 50
    fastHalfLife 3
    slowHalfLife 15
    longestGap 5
    readingsNeeded 3
    staleAfter 60
    recentSpan 90
    lowShare 0.35
    recentNeeded 8
    sparseSpan 600
    checkSpan 900
    sparseNeeded 3
    pairSpan 300
    pairAgreement 0.7
    """
    // END SHARED TABLE

    private func table() -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        for line in shared.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard let name = words.first else { continue }
            out[String(name)] = words.dropFirst().compactMap { Double($0) }
        }
        return out
    }

    func testTheNumbersAreTheOnesInTheTableEveryOneOfThem() {
        let mine = AdaptiveQuality().sharedNumbers
            .merging(ThroughputEstimator().sharedNumbers) { policy, _ in policy }
        let table = table()
        XCTAssertEqual(mine.keys.sorted(), table.keys.sorted())
        for (name, values) in table {
            let own = mine[name] ?? []
            XCTAssertEqual(own.count, values.count, name)
            for (a, b) in zip(own, values) { XCTAssertEqual(a, b, accuracy: 1e-9, name) }
        }
    }

    func testTheTableHasNoLineTwiceAndNothingThatIsNotANumber() {
        let lines = shared.split(separator: "\n")
        XCTAssertEqual(Set(lines.map { $0.split(separator: " ")[0] }).count, lines.count)
        for line in lines {
            let words = line.split(separator: " ").dropFirst()
            XCTAssertFalse(words.isEmpty, String(line))
            for word in words { XCTAssertNotNil(Double(word), String(line)) }
        }
    }

    /// The mpv figure the table names is the one the player gives the policy
    /// (`PlayerModel.configure` reads both from here).
    func testThePolicysOwnHandOverRunwayIsAVPlayersAndMpvsIsTwiceIt() {
        XCTAssertEqual(AdaptiveQuality.handOverRunwayAV, 20)
        XCTAssertEqual(AdaptiveQuality().handOverRunway, AdaptiveQuality.handOverRunwayAV)
        XCTAssertEqual(AdaptiveQuality.handOverRunwayMPV, 40)
    }
}
