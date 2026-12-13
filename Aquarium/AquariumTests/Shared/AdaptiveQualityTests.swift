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

    func testAnEngineSlowToLineUpIsGivenMoreOfTheReadAheadToDoItIn() {
        // The Apple TV's second player took 15 s to have a 480p stream
        // ready on a 4 Mbps line; told with ten seconds in hand the picture
        // stood for five. With forty seconds allowed for the hand-over the
        // same fall is caught with the picture to cover it.
        func caught(allowing runwayAllowed: TimeInterval?) -> Double {
            let (policy, advance, position) = runningPolicy()
            if let runwayAllowed { policy.handOverRunway = runwayAllowed }
            var runway = 60.0
            for _ in 0..<70 {
                policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                              droppedFrames: nil, throughput: 4_000_000, needed: 15_600_000)
                if policy.decide(currentBitrate: nil, measured: 4_000_000) != nil { return runway }
                advance(1)
                runway -= 0.74
            }
            return 0
        }
        let usual = caught(allowing: nil)
        XCTAssertGreaterThan(usual, 10)
        XCTAssertLessThan(usual, 16)
        XCTAssertGreaterThan(caught(allowing: 40), 25)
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

    // A plain file: one long request the engine reports nothing of, with a
    // read-ahead that sits near eleven seconds on any line.

    func testWithNoReadingOfTheLineASteepFallUnderTheFloorStepsDown() {
        let (policy, advance, position) = runningPolicy()
        var runway = 11.0
        var caught: (runway: Double, decision: AdaptiveQuality.Decision)?
        for _ in 0..<20 where caught == nil {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 15_600_000)
            if let decision = policy.decide(currentBitrate: nil, measured: nil) { caught = (runway, decision) }
            advance(1)
            runway -= 0.75
        }
        XCTAssertGreaterThan(caught?.runway ?? 0, 5, "with picture left to hand over")
        // Sized by the fall: a quarter of 15.6 Mbps carries only the lowest rung.
        XCTAssertEqual(caught?.decision.bitrate, 2_500_000)
        XCTAssertEqual(caught?.decision.reason, "Connection slowed")
    }

    func testTheFallIsCaughtAfterAMinuteOfHovering() {
        // As it happens: the read-ahead sits at its ceiling while the line
        // is good, and the fall is measured from when it began, not from
        // the last time the read-ahead was higher (the first build of this
        // rule passed its test and missed a real one for that, 2026-12-11).
        let (policy, advance, position) = runningPolicy()
        func feed(_ runway: Double) -> AdaptiveQuality.Decision? {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 15_600_000)
            defer { advance(1) }
            return policy.decide(currentBitrate: nil, measured: nil)
        }
        for second in 0..<60 { XCTAssertNil(feed([10.6, 11.0, 11.3, 11.9, 11.2, 10.4][second % 6])) }
        var runway = 10.8
        var caught: (runway: Double, decision: AdaptiveQuality.Decision)?
        for _ in 0..<14 where caught == nil {
            if let decision = feed(runway) { caught = (runway, decision) }
            runway -= 0.75
        }
        XCTAssertGreaterThan(caught?.runway ?? 0, 4.5, "with picture left to hand over")
        XCTAssertEqual(caught?.decision.bitrate, 2_500_000)
    }

    func testAFallThatBeganInsideTheWindowIsNotReadAsGentler() {
        // Caught five seconds after the line went, the six-second window
        // still holds a second of hovering: sized by the fall's newest half.
        let (policy, advance, position) = runningPolicy()
        func feed(_ runway: Double) -> AdaptiveQuality.Decision? {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 15_600_000)
            defer { advance(0.5) }
            return policy.decide(currentBitrate: nil, measured: nil)
        }
        for _ in 0..<40 { XCTAssertNil(feed(9.6)) }
        var runway = 9.6
        var decision: AdaptiveQuality.Decision?
        for _ in 0..<24 where decision == nil {
            runway -= 0.375
            decision = feed(runway)
        }
        XCTAssertEqual(decision?.bitrate, 2_500_000)
    }

    func testWithNoReadingOfTheLineASlowFallIsCaughtUnderTheFloor() {
        // A 4.4 Mbps file on a 3.2 Mbps line: a quarter of a second a second.
        let (policy, advance, position) = runningPolicy()
        var runway = 40.0
        var caught: (runway: Double, decision: AdaptiveQuality.Decision)?
        for _ in 0..<160 where caught == nil {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 4_400_000)
            if let decision = policy.decide(currentBitrate: nil, measured: nil) { caught = (runway, decision) }
            advance(1)
            runway -= 0.27
        }
        XCTAssertLessThan(caught?.runway ?? 99, 8, "not while there is plenty in hand")
        XCTAssertGreaterThan(caught?.runway ?? 0, 6)
        XCTAssertEqual(caught?.decision.bitrate, 2_500_000)
    }

    func testWithNoReadingOfTheLineAReadAheadHoveringIsLeftAlone() {
        let (policy, advance, position) = runningPolicy()
        for runway in [10.6, 11.0, 11.3, 11.2, 11.7, 11.9, 11.2, 10.4, 10.6, 9.9, 10.8, 11.4, 9.6, 10.9] {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 15_600_000)
            XCTAssertNil(policy.decide(currentBitrate: nil, measured: nil))
            advance(4)
        }
    }

    func testWithNoReadingOfTheLineAHeavyFileHoveringLowIsLeftAlone() {
        // A read-ahead is so many bytes: at 22 Mbps it hovers under the
        // floor, sawing up and down by more than a second as it does.
        let (policy, advance, position) = runningPolicy()
        let saw = [8.4, 8.1, 7.7, 7.3, 6.9, 6.5, 6.4, 7.6, 8.3, 8.4, 8.0, 7.5, 7.1, 6.6, 6.4, 7.9]
        for turn in 0..<160 {
            policy.sample(position: position(), buffered: position() + saw[turn % saw.count], paused: false,
                          buffering: false, droppedFrames: nil, throughput: nil, needed: 22_000_000)
            XCTAssertNil(policy.decide(currentBitrate: nil, measured: nil))
            advance(0.5)
        }
    }

    func testAStaleLowReadingDoesNotMakeAFullReadAheadResettlingAFall() {
        // After a climb from a small stream to the file: the only reading
        // is the small stream's, and the file's read-ahead drops by a
        // third in a moment as it settles.
        let (policy, advance, position) = runningPolicy()
        for runway in [95.0, 96, 97, 96, 95, 94, 66, 65, 64, 63, 62, 61, 60, 59, 58, 57] {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: 900_000, needed: 4_400_000, throughputIsFresh: false)
            XCTAssertNil(policy.decide(currentBitrate: nil, measured: nil))
            advance(1)
        }
    }

    func testWithNoReadingOfTheLineAFullReadAheadEasingDownIsLeftAlone() {
        // An engine that has read as far ahead as it means to stops, and
        // the read-ahead falls a second a second until it reads again.
        let (policy, advance, position) = runningPolicy()
        for second in 0..<90 {
            policy.sample(position: position(), buffered: position() + 60 - Double(second % 30), paused: false,
                          buffering: false, droppedFrames: nil, throughput: nil, needed: 4_400_000)
            XCTAssertNil(policy.decide(currentBitrate: nil, measured: nil))
            advance(1)
        }
    }

    func testAStallAfterAFallWithNoReadingIsSizedByTheFall() {
        // The fall was too quick to catch (a seek's thin read-ahead, say):
        // the stall's step still goes by what it showed, not one rung.
        let (policy, advance, position) = runningPolicy()
        var runway = 20.0
        for _ in 0..<7 {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 15_600_000)
            advance(1)
            runway -= 0.75
        }
        XCTAssertNil(policy.decide(currentBitrate: nil, measured: nil), "still well above the floor")
        policy.noteStall()
        advance(9)
        XCTAssertTrue(policy.noteStillStalled(for: 9))
        XCTAssertEqual(policy.decide(currentBitrate: nil, measured: nil)?.bitrate, 2_500_000)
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
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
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

    /// Auto picked over a quality chosen by hand: that quality was as far as
    /// the policy would climb, so left to itself it could never go up.
    func testTakingOverFromAFixedQualityMayClimbPastIt() {
        let (policy, advance, position) = runningPolicy(checks: true, ceiling: 5_000_000)
        playHealthy(policy, advance, position, for: 400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "held at what was picked")
        policy.takeOver()
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000), "nothing changes at once")
        playHealthy(policy, advance, position, for: 400)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
    }

    func testAClimbThatFailsIsHeldOffForTenMinutesNotForGood() {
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
        playHealthy(policy, advance, position, for: 410)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 16_000_000), "ten minutes on, it may look again")
    }

    func testAClimbThatCouldNotBeLinedUpIsHeldOffToo() {
        // The hand-over gave up; the player stayed at 720p.
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.isDrop, false)
        policy.noteClimbFailed(currentBitrate: 5_000_000)
        playHealthy(policy, advance, position, for: 200)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "held at 720p for now")
        playHealthy(policy, advance, position, for: 410)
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
        // 40 Mbps, 21 to spend on a climb: from 720p straight to 1440p.
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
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
        XCTAssertTrue(policy.noteCheck(10_000_000, currentBitrate: 2_500_000))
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

    func testACheckHeldBackOnlyByAnEarlierSlowSpellAsksAgainSoon() {
        // The check read 30 Mbps; the estimator held it to 5 for a slow
        // spell minutes ago. Each such check waits two minutes, never
        // longer, so the climb comes when the spell is forgotten.
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        for _ in 0..<4 {
            XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000, measured: 30_000_000))
            playHealthy(policy, advance, position, for: 110)
            XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
            playHealthy(policy, advance, position, for: 20)
            XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "two minutes on, every time")
        }
        XCTAssertTrue(policy.noteCheck(30_000_000, currentBitrate: 5_000_000, measured: 30_000_000))
    }

    func testACheckShortOfAClimbsShareIsNoRoomAndWaitsLonger() {
        // 16 Mbps would open 10 Mbps but is short of what climbing to it
        // asks: not room held back by a slow spell, so the second wait is
        // the longer one. Asked every two minutes it climbed on a lucky
        // reading, on a line that couldn't hold it (2026-12-12).
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.noteCheck(16_000_000, currentBitrate: 5_000_000, measured: 16_000_000))
        playHealthy(policy, advance, position, for: 130)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        XCTAssertFalse(policy.noteCheck(16_000_000, currentBitrate: 5_000_000, measured: 16_000_000))
        playHealthy(policy, advance, position, for: 130)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "four minutes after the second")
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

    // MARK: A climb is sized with more to spare

    func testAClimbNeedsMoreRoomThanAnOpeningDoes() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        // 15 Mbps would open 1080p·10; climbing there asks for 19.
        XCTAssertEqual(Quality.fitting(15_000_000, source: nil), 10_000_000)
        XCTAssertFalse(policy.noteCheck(15_000_000, currentBitrate: 5_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000))
        XCTAssertTrue(policy.noteCheck(20_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 10_000_000)
    }

    // MARK: Paused

    func testPausedItLooksForRoomOnlyAfterACleanStretch() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        policy.sample(position: position(), buffered: position() + 30, paused: true, buffering: false, droppedFrames: nil)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "the playing rule needs play")
        XCTAssertTrue(policy.wantsPausedCheck(currentBitrate: 5_000_000))
        XCTAssertFalse(policy.wantsPausedCheck(currentBitrate: nil), "nothing above the original")
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000))
        XCTAssertFalse(policy.wantsPausedCheck(currentBitrate: 5_000_000), "asked again at once")
    }

    func testPausedJustAfterAStallItDoesNotLook() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        policy.noteStall()
        policy.noteStallEnded()
        XCTAssertFalse(policy.wantsPausedCheck(currentBitrate: 5_000_000))
    }

    func testPausedWithTheSpeedCheckOffItDoesNotLook() {
        let (policy, advance, position) = runningPolicy(checks: false)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.wantsPausedCheck(currentBitrate: 5_000_000))
    }

    func testAClimbGivenUpForTheViewerIsNotHeldAgainstTheLine() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertNotNil(policy.decide(currentBitrate: 5_000_000))
        policy.noteClimbAbandoned()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
    }

    /// A title Auto opened itself, on a line that falls at once.
    func testAStreamAutoPickedIsNotGivenTheTimeAPickIs() {
        for chosen in [true, false] {
            let policy = AdaptiveQuality()
            var now = Date(timeIntervalSinceReferenceDate: 0)
            policy.clock = { now }
            policy.begin(inherited: false, ceiling: nil, powerCap: nil, checks: true, chosen: chosen)
            policy.noteOpened()
            now += 40
            XCTAssertEqual(policy.noteStillStalled(for: 9), !chosen, "chosen: \(chosen)")
        }
    }

    /// AVPlayer let go of 25 s of a plain file at once on a good line, and
    /// Auto left the original for 480p (2026-12-11).
    func testAReadAheadThrownAwayIsNotASlowLine() {
        let (policy, advance, position) = runningPolicy()
        func sample(_ runway: Double) {
            policy.sample(position: position(), buffered: position() + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 4_400_000)
        }
        for _ in 0..<40 { sample(26); advance(0.5) }
        for runway in [1.3, 0.8, 2.9, 4, 6, 9, 12, 15] { sample(runway); advance(0.5) }
        XCTAssertNil(policy.decide(currentBitrate: nil))
        // One really running out is still caught.
        for step in 0..<60 { sample(max(15 - Double(step) * 0.4, 0.5)); advance(0.5) }
        XCTAssertNotNil(policy.decide(currentBitrate: nil))
    }

    /// One wait, reported twice in half a second, is one stall.
    func testAStallReportedTwiceIsOneStall() {
        let (policy, advance, _) = runningPolicy()
        policy.noteStall()
        policy.noteStallEnded()
        advance(0.1)
        policy.noteStall()
        policy.noteStallEnded()
        XCTAssertNil(policy.decide(currentBitrate: nil))
        advance(10)
        policy.noteStall()
        XCTAssertNotNil(policy.decide(currentBitrate: nil), "a second one is")
    }

    /// A step down the server couldn't be asked for leaves no cooldown.
    func testAStepDownNotMadeCanBeAskedForAgain() {
        let (policy, advance, _) = runningPolicy()
        func stallTwice() { policy.noteStall(); advance(6); policy.noteStall() }
        stallTwice()
        XCTAssertNotNil(policy.decide(currentBitrate: nil))
        advance(6)
        stallTwice()
        XCTAssertNil(policy.decide(currentBitrate: nil), "cooling down")
        policy.noteMoveNotMade(wasDown: true)
        advance(6)
        stallTwice()
        XCTAssertNotNil(policy.decide(currentBitrate: nil))
    }
}
