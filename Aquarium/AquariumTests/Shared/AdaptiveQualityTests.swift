//  Adaptive quality's reading of which rungs leave a file untouched, and the
//  power cap that acts on it at once.

import XCTest
@testable import Aquarium

@MainActor
final class AdaptiveQualityTests: XCTestCase {
    private func source(bitrate: Int?, width: Int?, height: Int?) -> MediaSource {
        var s = MediaSource(Container: "mkv", MediaStreams: [
            MediaStream(Index: 0, type: "Video", Codec: "h264"),
        ])
        s.Bitrate = bitrate
        s.MediaStreams?[0].Width = width
        s.MediaStreams?[0].Height = height
        return s
    }

    private func index(of bitrate: Int?) -> Int { Quality.rungIndex(bitrate) }

    // MARK: Quality.untouchedRung

    func testModest1080pFileIsUntouchedDownToTheSmaller1080pRung() {
        let s = source(bitrate: 6_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.untouchedRung(for: s), index(of: 10_000_000))
    }

    func testHeavy4KFileIsUntouchedOnlyAtThe4KRung() {
        let s = source(bitrate: 30_000_000, width: 3840, height: 2160)
        XCTAssertEqual(Quality.untouchedRung(for: s), index(of: 36_000_000))
    }

    func testFileOverEveryRungIsUntouchedOnlyAsDirectPlay() {
        let s = source(bitrate: 80_000_000, width: 3840, height: 2160)
        XCTAssertEqual(Quality.untouchedRung(for: s), 0)
    }

    func testSmallFileIsUntouchedOnEveryRung() {
        let s = source(bitrate: 1_500_000, width: 720, height: 480)
        XCTAssertEqual(Quality.untouchedRung(for: s), Quality.choices.count - 1)
    }

    func testFileThatSaysTooLittleSkipsNothing() {
        XCTAssertEqual(Quality.untouchedRung(for: nil), 0)
        XCTAssertEqual(Quality.untouchedRung(for: source(bitrate: nil, width: 1920, height: 1080)), 0)
        XCTAssertEqual(Quality.untouchedRung(for: source(bitrate: 6_000_000, width: nil, height: nil)), 0)
    }

    // MARK: The power cap

    func testLowPowerLeavesAnOriginalAlreadyUnderTheCapAlone() {
        let adaptive = AdaptiveQuality()
        adaptive.begin(inherited: false, ceiling: nil, powerCap: nil, untouched: index(of: 10_000_000))
        XCTAssertFalse(adaptive.notePower(thermal: .nominal, lowPower: true, currentBitrate: nil))
    }

    func testLowPowerStepsAnOriginalOverTheCapStraightToIt() {
        let adaptive = AdaptiveQuality()
        adaptive.begin(inherited: false, ceiling: nil, powerCap: nil, untouched: 0)
        XCTAssertTrue(adaptive.notePower(thermal: .nominal, lowPower: true, currentBitrate: nil))
        let decision = adaptive.decide(currentBitrate: nil)
        XCTAssertEqual(decision?.bitrate, 10_000_000)
        XCTAssertEqual(decision?.isDrop, true)
    }

    // MARK: A stream that won't open after a step down

    func testASlowOpeningAfterAStepDownStepsAgainWithoutWaitingOutTheCooldown() {
        let policy = AdaptiveQuality()
        // Inherited, as our own switch is: the cooldown has just started.
        policy.begin(inherited: true, ceiling: nil, powerCap: nil)
        XCTAssertFalse(policy.noteSlowOpening(for: 10))
        XCTAssertTrue(policy.noteSlowOpening(for: 26))
        // Sized by what is arriving: 5 Mbps carries the 2.5 Mbps rung.
        let decision = policy.decide(currentBitrate: 10_000_000, measured: 5_000_000)
        XCTAssertEqual(decision?.bitrate, 2_500_000)
        XCTAssertEqual(decision?.isDrop, true)
    }

    func testASlowOpeningIsSaidOncePerStream() {
        let policy = AdaptiveQuality()
        policy.begin(inherited: true, ceiling: nil, powerCap: nil)
        XCTAssertTrue(policy.noteSlowOpening(for: 30))
        _ = policy.decide(currentBitrate: 10_000_000)
        XCTAssertFalse(policy.noteSlowOpening(for: 60))
    }

    // MARK: Skipping ahead or back

    /// A policy on a clock the test moves, past the startup grace.
    private func settledPolicy() -> (AdaptiveQuality, (TimeInterval) -> Void) {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: nil, powerCap: nil)
        now += 120
        return (policy, { now += $0 })
    }

    func testTheRefillAfterASkipIsNotReadAsASlowConnection() {
        let (policy, advance) = settledPolicy()
        policy.noteSeek()
        advance(1)
        policy.noteStall()
        // Timed on, past the seek's grace: it used to drop here, at 13 s.
        for second in 1...20 {
            advance(1)
            XCTAssertFalse(policy.noteStillStalled(for: TimeInterval(second)), "stepped down \(second) s into a skip's refill")
        }
        XCTAssertNil(policy.decide(currentBitrate: 10_000_000))
    }

    func testSkippingAgainWhileStillBufferingIsNotReadAsASlowConnection() {
        let (policy, advance) = settledPolicy()
        policy.noteSeek()
        advance(1)
        policy.noteStall()
        for second in 1...20 {
            advance(1)
            if second % 5 == 0 { policy.noteSeek() }
            XCTAssertFalse(policy.noteStillStalled(for: TimeInterval(second)))
        }
    }

    func testTheThinBufferJustAfterASkipsRefillIsNotHeldAgainstIt() {
        let (policy, advance) = settledPolicy()
        policy.noteSeek()
        advance(1)
        policy.noteStall()
        advance(15)
        policy.noteStallEnded()
        // Two short waits soon after the picture came back.
        advance(3)
        policy.noteStall()
        advance(1)
        policy.noteStallEnded()
        advance(3)
        policy.noteStall()
        XCTAssertNil(policy.decide(currentBitrate: 10_000_000))
    }

    func testARefillThatNeverEndsStillStepsDown() {
        let (policy, advance) = settledPolicy()
        policy.noteSeek()
        advance(1)
        policy.noteStall()
        advance(30)
        XCTAssertTrue(policy.noteStillStalled(for: 30))
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.isDrop, true)
    }

    func testALongStallWithNoSkipStillStepsDownAtEightSeconds() {
        let (policy, advance) = settledPolicy()
        policy.noteStall()
        advance(7)
        XCTAssertFalse(policy.noteStillStalled(for: 7))
        advance(1)
        XCTAssertTrue(policy.noteStillStalled(for: 8))
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.isDrop, true)
    }
}
