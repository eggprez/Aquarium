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

    // MARK: Stepping down before the picture stops

    /// A policy on a clock the test moves, settled, playing `bitrate`.
    private func runningPolicy(checks: Bool = false, ceiling: Int? = nil)
        -> (AdaptiveQuality, (TimeInterval) -> Void, () -> Double) {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: ceiling, powerCap: nil, checks: checks)
        now += 120
        var position = 1000.0
        return (policy, { now += $0; position += $0 }, { position })
    }

    func testAReadAheadRunningDownOnASlowLineStepsDownBeforeItStalls() {
        let (policy, advance, position) = runningPolicy()
        policy.sample(position: position(), buffered: position() + 9, paused: false, buffering: false,
                      droppedFrames: nil, throughput: 3_000_000, needed: 8_000_000)
        advance(8)
        policy.sample(position: position(), buffered: position() + 7.5, paused: false, buffering: false,
                      droppedFrames: nil, throughput: 3_000_000, needed: 8_000_000)
        XCTAssertNil(policy.decide(currentBitrate: 10_000_000), "too soon: one dip isn't a trend")
        advance(8)
        policy.sample(position: position(), buffered: position() + 6, paused: false, buffering: false,
                      droppedFrames: nil, throughput: 3_000_000, needed: 8_000_000)
        let decision = policy.decide(currentBitrate: 10_000_000, measured: 3_000_000)
        // Sized by the line: 3 Mbps carries the 480p rung, not just 720p.
        XCTAssertEqual(decision?.bitrate, 2_500_000)
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.reason, "Connection slowed")
        XCTAssertEqual(decision?.message.hasPrefix("Connection slowing"), true)
    }

    func testAReadAheadRunningDownWithTheLineKeepingUpIsLeftAlone() {
        // A server slow to start a segment, say: the line itself is fine.
        let (policy, advance, position) = runningPolicy()
        for runway in [9.0, 7.5, 6, 5] {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 12_000_000, needed: 8_000_000)
            advance(8)
        }
        XCTAssertNil(policy.decide(currentBitrate: 10_000_000))
    }

    func testAReadAheadFillingAgainIsLeftAlone() {
        let (policy, advance, position) = runningPolicy()
        for runway in [6.0, 7, 8.5, 9.5] {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 3_000_000, needed: 8_000_000)
            advance(8)
        }
        XCTAssertNil(policy.decide(currentBitrate: 10_000_000))
    }

    func testWithoutAMeasureOfWhatTheStreamNeedsNothingIsCaughtEarly() {
        // Live TV, whose read-ahead is short by nature, passes no need.
        let (policy, advance, position) = runningPolicy()
        for runway in [9.0, 7, 5, 3] {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 1_000_000, needed: nil)
            advance(8)
        }
        XCTAssertNil(policy.decide(currentBitrate: 10_000_000))
    }

    func testAFullReadAheadFallingOffACliffStepsDownWhileThereIsPictureLeftToHandOver() {
        // 40 seconds in hand, the line down to 2 Mbps under a 15.6 Mbps
        // original: it drains at nearly a second a second, and is caught with
        // well over the ten seconds the old rule waited for.
        let (policy, advance, position) = runningPolicy()
        var runway = 40.0
        var caughtAt: Double?
        for _ in 0..<40 where caughtAt == nil {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 2_000_000, needed: 15_600_000)
            if policy.decide(currentBitrate: nil, measured: 2_000_000) != nil { caughtAt = runway }
            advance(1)
            runway -= 0.87
        }
        XCTAssertGreaterThan(caughtAt ?? 0, 14)
    }

    func testAStepDownForARunningDownReadAheadIsSizedByHowFastItFell() {
        // The engine's last reading is from before the line slowed (a big
        // segment still on its way reports nothing), and says 12 Mbps. The
        // read-ahead losing three quarters of a second every second under a
        // 15.6 Mbps original says about 4: the step goes to what 4 carries,
        // not one rung down to a stream the line cannot fill either.
        let (policy, advance, position) = runningPolicy()
        var runway = 40.0
        var decision: AdaptiveQuality.Decision?
        for _ in 0..<40 where decision == nil {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 12_000_000, needed: 15_600_000)
            decision = policy.decide(currentBitrate: nil, measured: 12_000_000)
            advance(1)
            runway -= 0.75
        }
        XCTAssertNotNil(decision)
        XCTAssertLessThanOrEqual(decision?.bitrate ?? .max, 4_000_000)
    }

    func testAReadAheadStuckNearTheFloorStepsDown() {
        // A line carrying just the stream's own rate holds the read-ahead at
        // four seconds: not falling, but one dip from a stall.
        let (policy, advance, position) = runningPolicy()
        for second in 0..<25 {
            policy.sample(position: position(), buffered: position() + 4 + Double(second % 2) * 0.5, paused: false,
                          buffering: false, droppedFrames: nil, throughput: 10_000_000, needed: 10_000_000)
            advance(1)
        }
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.reason, "Connection slowed")
    }

    func testAReadAheadLowButRefillingFastIsLeftAlone() {
        let (policy, advance, position) = runningPolicy()
        for second in 0..<25 {
            policy.sample(position: position(), buffered: position() + 4 + Double(second % 2) * 0.5, paused: false,
                          buffering: false, droppedFrames: nil, throughput: 20_000_000, needed: 10_000_000)
            advance(1)
        }
        XCTAssertNil(policy.decide(currentBitrate: 10_000_000))
    }

    // MARK: A climb that fails

    /// Climbs from 720p to 1440p on a check, and opens the new stream.
    private func climbed() -> (AdaptiveQuality, (TimeInterval) -> Void, () -> Double) {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(30_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 20_000_000)
        policy.begin(inherited: true, ceiling: 20_000_000, powerCap: nil, checks: true)
        policy.noteOpened()
        return (policy, advance, position)
    }

    func testStallsJustAfterItsOwnClimbCountDespiteTheCooldown() {
        let (policy, advance, _) = climbed()
        advance(16)
        policy.noteStall()
        advance(6)
        policy.noteStall()
        // Twenty-two seconds after the switch, deep in the 45-second
        // cooldown: the climb failing, not a new stream settling.
        let decision = policy.decide(currentBitrate: 20_000_000)
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.bitrate, 16_000_000)
    }

    func testStallsJustAfterAStepDownStillWaitOutTheCooldown() {
        let (policy, advance, _) = runningPolicy()
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.bitrate, 5_000_000)
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil)
        policy.noteOpened()
        advance(16)
        policy.noteStall()
        advance(6)
        policy.noteStall()
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000))
    }

    func testAClimbThatFailsIsHeldOffForFiveMinutesNotForGood() {
        let (policy, advance, position) = climbed()
        advance(20)
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, checks: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 200)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 16_000_000), "held at 1080p for now")
        playHealthy(policy, advance, position, for: 110)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 16_000_000), "five minutes on, it may look again")
    }

    func testAClimbThatCouldNotBeLinedUpIsHeldOffToo() {
        // The hand-over gave up; the player stayed at 720p.
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(30_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.isDrop, false)
        policy.noteClimbFailed(currentBitrate: 5_000_000)
        playHealthy(policy, advance, position, for: 200)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "held at 720p for now")
        playHealthy(policy, advance, position, for: 110)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
    }

    func testAStepDownStartsTheCheckWaitsOver() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000))
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000))
        // Four minutes to wait now — until the line falls and it steps down.
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 2_500_000)
        policy.begin(inherited: true, ceiling: 2_500_000, powerCap: nil, checks: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 2_500_000))
    }

    // MARK: The checked climb

    /// Healthy playback, a sample every ten seconds, for `seconds`.
    private func playHealthy(_ policy: AdaptiveQuality, _ advance: (TimeInterval) -> Void,
                             _ position: () -> Double, for seconds: Int) {
        for _ in stride(from: 0, to: seconds, by: 10) {
            policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false,
                          droppedFrames: nil)
            advance(10)
        }
        policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false,
                      droppedFrames: nil)
    }

    func testACleanMinuteAndAQuarterBelowTheCeilingAsksForACheck() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 60)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        playHealthy(policy, advance, position, for: 20)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        // At the original there is nothing to climb to.
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: nil))
    }

    func testWithTheSettingOffNoCheckIsAskedForAndTheClimbIsBlind() {
        let (policy, advance, position) = runningPolicy(checks: false)
        playHealthy(policy, advance, position, for: 90)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000), "blind, the climb still waits five minutes")
        playHealthy(policy, advance, position, for: 220)
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 10_000_000, "one rung, blind")
    }

    func testWithChecksTheBlindFiveMinuteClimbIsGone() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 320)
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000))
    }

    func testACheckWithRoomClimbsAsFarAsTheLineCarriesInOneGo() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        // 30 Mbps, 21 to spend: from 720p straight to 1440p.
        XCTAssertTrue(policy.noteCheck(30_000_000, currentBitrate: 5_000_000))
        let decision = policy.decide(currentBitrate: 5_000_000)
        XCTAssertEqual(decision?.bitrate, 20_000_000)
        XCTAssertEqual(decision?.isDrop, false)
    }

    func testWhileAClimbIsBeingMadeNoOtherCheckIsWanted() {
        // The player goes on asking on every tick while the new stream is
        // lined up, already naming the rung it is going to.
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 2_500_000))
        XCTAssertTrue(policy.noteCheck(8_000_000, currentBitrate: 2_500_000))
        XCTAssertEqual(policy.decide(currentBitrate: 2_500_000)?.bitrate, 5_000_000)
        // Ten seconds a turn: a minute of lining up and settling in.
        for _ in 0..<6 {
            playHealthy(policy, advance, position, for: 1)
            XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        }
        // And asked for again once the new stream has had its stretch.
        playHealthy(policy, advance, position, for: 30)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
    }

    func testACheckNeverClimbsPastWhatWasAskedFor() {
        let (policy, advance, position) = runningPolicy(checks: true, ceiling: 10_000_000)
        // Our own step down to 720p keeps the line at 10 Mbps.
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil, checks: true)
        advance(60)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(100_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 10_000_000)
    }

    func testACheckWithNoRoomWaitsLongerEachTime() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000))
        playHealthy(policy, advance, position, for: 110)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "two minutes after the first")
        playHealthy(policy, advance, position, for: 20)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000))
        playHealthy(policy, advance, position, for: 230)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "four minutes after the second")
        playHealthy(policy, advance, position, for: 20)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
    }

    func testAFreeReadingWithNoRoomCostsNoWait() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000, free: true))
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "the real check still runs")
    }

    func testACheckThatCannotRunFallsBackToTheBlindClimb() {
        let (policy, advance, position) = runningPolicy(checks: true)
        policy.noteCheckUnavailable()
        playHealthy(policy, advance, position, for: 310)
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 10_000_000)
    }

    // MARK: A network change

    func testANewLineThatCannotCarryTheStreamStepsStraightDownAtOnce() {
        let policy = AdaptiveQuality()
        policy.begin(inherited: true, ceiling: nil, powerCap: nil, checks: true)
        policy.noteNetworkChanged()
        // Mid-cooldown, and still it goes: 2 Mbps carries only the smallest.
        XCTAssertTrue(policy.noteCheck(2_000_000, currentBitrate: 10_000_000, afterNetworkChange: true))
        let decision = policy.decide(currentBitrate: 10_000_000)
        XCTAssertEqual(decision?.bitrate, 2_500_000)
        XCTAssertEqual(decision?.reason, "Network changed")
    }

    func testANetworkChangeStartsTheChecksOver() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000))
        policy.noteNetworkChanged()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "the old network's wait doesn't hold")
    }
}
