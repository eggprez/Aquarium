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
        // cooldown: the climb failing, not a new stream settling. Back to
        // the rung it left (`AutoHeavyTopTests`).
        let decision = policy.decide(currentBitrate: 20_000_000)
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.bitrate, 5_000_000)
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
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, 5_000_000)
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil, checks: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 200)
        // Held under 1440p, the rung that failed: 1080p is still there.
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, checks: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 200)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 16_000_000), "held at 1080p for now")
        playHealthy(policy, advance, position, for: 210)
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
        // Held under the 1440p it could not line up, not at 720p.
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, checks: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 200)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 16_000_000), "held at 1080p for now")
        playHealthy(policy, advance, position, for: 210)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 16_000_000))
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

    // MARK: A blind climb and a fresh reading (2026-12-23)

    /// Healthy playback with the line read at `throughput` on every sample.
    private func playHealthy(_ policy: AdaptiveQuality, _ advance: (TimeInterval) -> Void,
                             _ position: () -> Double, for seconds: Int, reading throughput: Double,
                             fresh: Bool = true) {
        for _ in stride(from: 0, to: seconds, by: 10) {
            policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false,
                          droppedFrames: nil, throughput: throughput, needed: 2_500_000, throughputIsFresh: fresh)
            advance(10)
        }
        policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false,
                      droppedFrames: nil, throughput: throughput, needed: 2_500_000, throughputIsFresh: fresh)
    }

    /// At a steady 3 Mbps the climb from 480p to 720p was made every time
    /// its wait ran out, stalled, and came back down.
    func testAFreshReadingThatWillNotCarryTheNextRungStopsABlindClimb() {
        let (policy, advance, position) = runningPolicy(checks: false)
        playHealthy(policy, advance, position, for: 310, reading: 3_000_000)
        XCTAssertNil(policy.decide(currentBitrate: 2_500_000), "3 Mbps carries 2.1: not 720p")
    }

    func testAStoppedBlindClimbIsLookedAtAgainAMinuteOnAndIsNotAFailedClimb() {
        let (policy, advance, position) = runningPolicy(checks: false)
        playHealthy(policy, advance, position, for: 310, reading: 3_000_000)
        XCTAssertNil(policy.decide(currentBitrate: 2_500_000))
        // The line comes good: a minute on, not another five, and with no
        // hold to wait out.
        playHealthy(policy, advance, position, for: 40, reading: 30_000_000)
        XCTAssertNil(policy.decide(currentBitrate: 2_500_000), "not yet")
        playHealthy(policy, advance, position, for: 20, reading: 30_000_000)
        XCTAssertEqual(policy.decide(currentBitrate: 2_500_000)?.bitrate, 5_000_000)
    }

    func testAStoppedBlindClimbIsStoppedAgainWhileTheLineIsShort() {
        let (policy, advance, position) = runningPolicy(checks: false)
        playHealthy(policy, advance, position, for: 310, reading: 3_000_000)
        for _ in 0..<5 {
            XCTAssertNil(policy.decide(currentBitrate: 2_500_000))
            playHealthy(policy, advance, position, for: 60, reading: 3_000_000)
        }
        XCTAssertNil(policy.decide(currentBitrate: 2_500_000))
    }

    func testAFreshReadingNeverCausesAClimb() {
        // A line reading 100 Mbps: still five clean minutes, still one rung.
        let (policy, advance, position) = runningPolicy(checks: false)
        playHealthy(policy, advance, position, for: 200, reading: 100_000_000)
        XCTAssertNil(policy.decide(currentBitrate: 2_500_000))
        playHealthy(policy, advance, position, for: 110, reading: 100_000_000)
        XCTAssertEqual(policy.decide(currentBitrate: 2_500_000)?.bitrate, 5_000_000, "one rung, as ever")
    }

    func testAReadingThatHasGoneStaleStopsNothing() {
        let (policy, advance, position) = runningPolicy(checks: false)
        playHealthy(policy, advance, position, for: 310, reading: 3_000_000, fresh: false)
        XCTAssertEqual(policy.decide(currentBitrate: 2_500_000)?.bitrate, 5_000_000, "blind, as before")
    }

    // MARK: Trouble, for the estimator's two checks in a row (2026-12-23)

    func testAStallAStepDownAndANetworkChangeAreTroubleAndASeeksRefillIsNot() {
        var now = Date(timeIntervalSinceReferenceDate: 0)
        let policy = AdaptiveQuality()
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: nil, powerCap: nil, checks: true)
        XCTAssertNil(policy.troubledAt)
        now += 120
        policy.noteSeek()
        policy.noteStall()
        XCTAssertNil(policy.troubledAt, "a seek's refill")
        policy.noteStallEnded()
        now += 60
        policy.noteStall()
        XCTAssertEqual(policy.troubledAt, now)
        policy.noteStallEnded()
        now += 300
        // A read-ahead running out on a slow line: the early step down.
        policy.sample(position: 1000, buffered: 1009, paused: false, buffering: false,
                      droppedFrames: nil, throughput: 3_000_000, needed: 8_000_000)
        now += 8
        policy.sample(position: 1008, buffered: 1013, paused: false, buffering: false,
                      droppedFrames: nil, throughput: 3_000_000, needed: 8_000_000)
        XCTAssertEqual(policy.troubledAt, now)
        now += 100
        policy.noteNetworkChanged()
        XCTAssertEqual(policy.troubledAt, now)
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

    // MARK: A freeze just after a step down (2026-12-23)

    /// Steps 1080p down to 720p on two stalls, and opens the new stream.
    private func steppedDown() -> (AdaptiveQuality, (TimeInterval) -> Void, () -> Double) {
        let (policy, advance, position) = runningPolicy()
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.bitrate, 5_000_000)
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil)
        policy.noteOpened()
        return (policy, advance, position)
    }

    /// The picture stops three seconds into the stream a step down opened.
    /// It used to stand until the 45-second cooldown ran out, 42 s frozen.
    func testAFreezeThreeSecondsAfterAStepDownCountsOnceTheStartUpGraceIsOver() {
        let (policy, advance, _) = steppedDown()
        advance(3)
        policy.noteStall()
        for second in 1...11 {
            advance(1)
            XCTAssertFalse(policy.noteStillStalled(for: TimeInterval(second)), "\(3 + second) s in: still opening")
        }
        advance(1)
        XCTAssertTrue(policy.noteStillStalled(for: 12), "15 s in, 12 s frozen")
        let decision = policy.decide(currentBitrate: 5_000_000)
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.bitrate, 2_500_000)
    }

    /// And one that starts past the start-up grace counts at eight seconds,
    /// as on a settled stream (`testALongStallWithNoSkipStillStepsDownAtEightSeconds`).
    func testAFreezeTwentySecondsAfterAStepDownCountsAtEightSeconds() {
        let (policy, advance, _) = steppedDown()
        advance(20)
        policy.noteStall()
        advance(7)
        XCTAssertFalse(policy.noteStillStalled(for: 7))
        advance(1)
        XCTAssertTrue(policy.noteStillStalled(for: 8), "28 s after the step, deep in the cooldown")
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 2_500_000)
    }

    /// The same freeze as the engine's samples report it.
    func testAFreezeAfterAStepDownIsCaughtFromTheSamplesToo() {
        let (policy, advance, position) = steppedDown()
        advance(20)
        let at = position()
        func frozen() {
            policy.sample(position: at, buffered: at, paused: false, buffering: true, droppedFrames: nil)
        }
        frozen()
        advance(7)
        frozen()
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000))
        advance(1)
        frozen()
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 2_500_000)
    }

    /// The cooldown still holds off everything but the long stall: dropped
    /// frames here (two short stalls are `testStallsJustAfterAStepDownStillWaitOutTheCooldown`).
    func testDroppedFramesJustAfterAStepDownStillWaitOutTheCooldown() {
        let (policy, advance, position) = steppedDown()
        advance(16)
        policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false, droppedFrames: 0)
        advance(20)
        policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false, droppedFrames: 500)
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000))
    }

    /// A skip on the stepped-down stream is still the skip's refill.
    func testASkipsRefillAfterAStepDownIsStillGivenItsTime() {
        let (policy, advance, _) = steppedDown()
        advance(20)
        policy.noteSeek()
        advance(1)
        policy.noteStall()
        advance(12)
        XCTAssertFalse(policy.noteStillStalled(for: 12))
    }

    /// An inherited start that is no step down of the policy's (the next
    /// episode, a reopen) keeps the whole cooldown, as it always did.
    func testALongStallOnAnInheritedStreamThatIsNoStepDownStillWaitsOutTheCooldown() {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil)
        policy.noteOpened()
        now += 30
        XCTAssertFalse(policy.noteStillStalled(for: 9))
        now += 16
        XCTAssertTrue(policy.noteStillStalled(for: 25))
    }

    /// A step down the server couldn't be asked for opened no stream: the
    /// next inherited start is not one the policy stepped down to.
    func testAStepDownNotMadeDoesNotMarkTheNextStream() {
        let (policy, advance, _) = runningPolicy()
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertNotNil(policy.decide(currentBitrate: 10_000_000))
        policy.noteMoveNotMade(wasDown: true)
        policy.begin(inherited: true, ceiling: 10_000_000, powerCap: nil)
        policy.noteOpened()
        advance(30)
        XCTAssertFalse(policy.noteStillStalled(for: 9), "cooling down like any inherited start")
    }

    // MARK: A move overtaken before it was made (2026-12-23)

    /// A step down decided, then overtaken with nothing begun since: no
    /// stream was opened, so there is no cooldown to wait out.
    func testAStepDownOvertakenWithNothingBegunLeavesNoCooldown() {
        let (policy, advance, _) = runningPolicy()
        func stallTwice() { policy.noteStall(); advance(6); policy.noteStall() }
        stallTwice()
        XCTAssertNotNil(policy.decide(currentBitrate: nil))
        advance(6)
        stallTwice()
        XCTAssertNil(policy.decide(currentBitrate: nil), "cooling down")
        policy.noteMoveOvertaken(wasDown: true)
        advance(6)
        stallTwice()
        XCTAssertNotNil(policy.decide(currentBitrate: nil))
    }

    /// Overtaken by a stream that began meanwhile (a reopen for another
    /// track, say): that stream took the step down's mark as it began, and
    /// is not the one the step asked for. It keeps the cooldown any
    /// inherited start has; a long stall on it waits that out.
    func testAStepDownOvertakenByAnotherStreamDoesNotMarkThatStream() {
        let (policy, advance, _) = runningPolicy()
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertNotNil(policy.decide(currentBitrate: 10_000_000))
        advance(2)
        policy.begin(inherited: true, ceiling: 10_000_000, powerCap: nil)
        policy.noteOpened()
        policy.noteMoveOvertaken(wasDown: true)
        advance(30)
        XCTAssertFalse(policy.noteStillStalled(for: 9), "cooling down like any inherited start")
    }

    /// And without being told, that stream is taken for the stepped-down-to
    /// one (what the rule above is there to undo).
    func testWithoutBeingToldTheOvertakingStreamIsTakenForTheStepDown() {
        let (policy, advance, _) = runningPolicy()
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertNotNil(policy.decide(currentBitrate: 10_000_000))
        advance(2)
        policy.begin(inherited: true, ceiling: 10_000_000, powerCap: nil)
        policy.noteOpened()
        advance(30)
        XCTAssertTrue(policy.noteStillStalled(for: 9))
    }

    /// A climb overtaken is on no probation: a stall soon after is not a
    /// failed climb, and holds nothing.
    func testAClimbOvertakenIsNotOnProbation() {
        let (policy, advance, position) = runningPolicy(checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(40_000_000, currentBitrate: 5_000_000))
        XCTAssertNotNil(policy.decide(currentBitrate: 5_000_000))
        policy.noteMoveOvertaken(wasDown: false)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
    }

    // MARK: Another title (2026-12-23)

    /// Auto at the top of a title whose top is `top`, some minutes in.
    private func watching(top: Int, at bitrate: Int) -> (AdaptiveQuality, (TimeInterval) -> Void, () -> Double) {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: top, powerCap: nil, top: top, checks: true, chosen: false)
        if bitrate != top {
            // Stepped down by the policy since: the ceiling stays the top.
            policy.begin(inherited: true, ceiling: bitrate, powerCap: nil, top: top, checks: true, chosen: false)
        }
        policy.noteOpened()
        now += 600
        var position = 1000.0
        return (policy, { now += $0; position += $0 }, { position })
    }

    /// A 1080p episode, then a 4K one by auto-advance, carried in at the
    /// 1080p rung: the ceiling was the smaller title's top, no check was
    /// ever wanted and none could move it.
    func testABiggerTitleAfterASmallerOneMayClimbToItsOwnTop() {
        let (policy, advance, position) = watching(top: 16_000_000, at: 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, top: 36_000_000, checks: true,
                     chosen: false, newTitle: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 16_000_000))
        XCTAssertTrue(policy.noteCheck(200_000_000, currentBitrate: 16_000_000))
        let decision = policy.decide(currentBitrate: 16_000_000)
        XCTAssertEqual(decision?.bitrate, 36_000_000)
        XCTAssertEqual(decision?.isDrop, false)
    }

    /// The same with the speed check off: the blind climb goes on up.
    func testABiggerTitleAfterASmallerOneClimbsBlindToo() {
        let (policy, advance, position) = watching(top: 16_000_000, at: 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, top: 36_000_000, checks: false,
                     chosen: false, newTitle: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 320)
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 20_000_000)
    }

    /// Reopened, the same title keeps the line where it was: only another
    /// title redraws it.
    func testTheSameTitleReopenedKeepsItsCeiling() {
        let (policy, advance, position) = watching(top: 16_000_000, at: 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, top: 36_000_000, checks: true, chosen: false)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 16_000_000))
    }

    /// A 4K film stepped down to 720p, then a 1080p one carried in at 720p:
    /// it climbs to its own top and not past it.
    func testASmallerTitleAfterABiggerOneClimbsToItsOwnTopAndNoFurther() {
        let (policy, advance, position) = watching(top: 36_000_000, at: 5_000_000)
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil, top: 16_000_000, checks: true,
                     chosen: false, newTitle: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
        XCTAssertTrue(policy.noteCheck(500_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, checks: true, chosen: false)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 16_000_000), "at its top")
    }

    /// What earlier checks found comes along: a check that found no room
    /// still has its wait to run on the next title.
    func testTheNextTitleKeepsWhatEarlierChecksFound() {
        let (policy, advance, position) = watching(top: 36_000_000, at: 5_000_000)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.noteCheck(5_000_000, currentBitrate: 5_000_000), "no room: wait two minutes")
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil, top: 36_000_000, checks: true,
                     chosen: false, newTitle: true)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 5_000_000), "the wait still runs")
        playHealthy(policy, advance, position, for: 60)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 5_000_000))
    }

    // MARK: The first opening, judged (2026-12-23)

    /// Auto's own opening at the top of a 1080p title, no speed check used.
    private func judgedOpening(judged: Bool = true, chosen: Bool = false) -> AdaptiveQuality {
        let policy = AdaptiveQuality()
        policy.begin(inherited: false, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, chosen: chosen,
                     judged: judged)
        return policy
    }

    /// On a 3 Mbps line the 1080p stream showed its first picture after 35
    /// seconds, and stalled on to 480p from there.
    func testAnOpeningTheLineCannotCarryIsReopenedAtTheRungThatFits() {
        let policy = judgedOpening()
        XCTAssertTrue(policy.judgesOpening)
        XCTAssertFalse(policy.noteOpeningReading(3_100_000, for: 4, needed: 16_000_000), "too soon")
        XCTAssertFalse(policy.noteOpeningReading(2_900_000, for: 6, needed: 16_000_000), "too soon")
        XCTAssertTrue(policy.noteOpeningReading(3_000_000, for: 8, needed: 16_000_000))
        let decision = policy.decide(currentBitrate: 16_000_000)
        XCTAssertEqual(decision?.bitrate, 2_500_000, "3 Mbps carries 480p")
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.throughput, 3_000_000, "remembered for the title after this one")
    }

    func testTheReopenIsSizedByTheOpeningAndNotByAnOlderFigure() {
        let policy = judgedOpening()
        _ = policy.noteOpeningReading(10_000_000, for: 6, needed: 16_000_000)
        XCTAssertTrue(policy.noteOpeningReading(10_500_000, for: 8, needed: 16_000_000))
        // 10 Mbps carries 720p; the 2 Mbps the title before left behind
        // is not this opening's.
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000, measured: 2_000_000)?.bitrate, 5_000_000)
    }

    func testAnOpeningIsReopenedOnceAndTheReopenedStreamIsOneSteppedDownTo() {
        let policy = judgedOpening()
        _ = policy.noteOpeningReading(3_000_000, for: 6, needed: 16_000_000)
        XCTAssertTrue(policy.noteOpeningReading(3_000_000, for: 8, needed: 16_000_000))
        XCTAssertFalse(policy.noteOpeningReading(3_000_000, for: 10, needed: 16_000_000), "asked twice")
        XCTAssertNotNil(policy.decide(currentBitrate: 16_000_000))
        // The stream it asked for, as the player begins it.
        policy.begin(inherited: true, ceiling: 2_500_000, powerCap: nil, top: 16_000_000, chosen: false)
        XCTAssertFalse(policy.judgesOpening)
        XCTAssertFalse(policy.noteOpeningReading(500_000, for: 8, needed: 2_500_000))
        XCTAssertFalse(policy.noteOpeningReading(500_000, for: 10, needed: 2_500_000), "judged a second time")
        // And the limit on a slow opening holds for it as after any step.
        XCTAssertTrue(policy.noteSlowOpening(for: 26))
    }

    func testAtLeastOneRungDownAndNeverAboveTheTop() {
        // Just short of carrying the 10 Mbps a 1080p stream takes here.
        let policy = judgedOpening()
        _ = policy.noteOpeningReading(14_000_000, for: 6, needed: 10_000_000)
        XCTAssertFalse(policy.noteOpeningReading(14_200_000, for: 8, needed: 10_000_000), "nearly ready")
        XCTAssertTrue(policy.noteOpeningReading(14_100_000, for: 14, needed: 10_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 5_000_000)
    }

    // MARK: An opening that is nearly ready (2027-01-02)

    /// Auto's 4K copy of a 17.5 Mbps film, with 24 Mbps arriving: the
    /// resume after two hours paused (2027-01-01).
    private func nearlyReadyOpening() -> AdaptiveQuality {
        let policy = AdaptiveQuality()
        policy.begin(inherited: false, ceiling: 36_000_000, powerCap: nil, top: 36_000_000, chosen: false, judged: true)
        XCTAssertFalse(policy.noteOpeningReading(22_000_000, for: 6, needed: 19_000_000))
        XCTAssertFalse(policy.noteOpeningReading(23_849_000, for: 8, needed: 19_000_000))
        XCTAssertTrue(policy.waitsForNearlyReady)
        XCTAssertNil(policy.decide(currentBitrate: 36_000_000))
        return policy
    }

    func testAnOpeningNearlyReadyIsWaitedForAndKept() {
        let policy = nearlyReadyOpening()
        XCTAssertFalse(policy.noteOpeningReading(23_000_000, for: 10, needed: 19_000_000))
        // Its picture, three seconds after it used to be given up.
        policy.noteOpened()
        XCTAssertFalse(policy.waitsForNearlyReady)
        XCTAssertNil(policy.decide(currentBitrate: 36_000_000))
    }

    func testTheWaitIsNoLongerThanANewStreamTakes() {
        // Whether the bytes go on arriving or stop.
        for arriving in [23_000_000, nil] as [Double?] {
            let policy = nearlyReadyOpening()
            XCTAssertFalse(policy.noteOpeningReading(arriving, for: 10, needed: 19_000_000))
            XCTAssertFalse(policy.noteOpeningReading(arriving, for: 12, needed: 19_000_000))
            XCTAssertTrue(policy.noteOpeningReading(arriving, for: 14, needed: 19_000_000))
            let decision = policy.decide(currentBitrate: 36_000_000)
            XCTAssertEqual(decision?.isDrop, true)
            XCTAssertEqual(decision?.throughput ?? 0, 23_000_000, accuracy: 1_000_000, "sized by what arrived")
            XCTAssertFalse(policy.noteOpeningReading(arriving, for: 16, needed: 19_000_000), "asked twice")
        }
    }

    func testALineThatPicksUpInTheWaitIsAnOpeningTheLineCarries() {
        let policy = nearlyReadyOpening()
        XCTAssertFalse(policy.noteOpeningReading(60_000_000, for: 10, needed: 19_000_000))
        XCTAssertFalse(policy.waitsForNearlyReady)
        XCTAssertFalse(policy.noteOpeningReading(60_000_000, for: 14, needed: 19_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 36_000_000))
    }

    /// Under the film's own rate the picture would stop as it started.
    func testALineUnderTheStreamsOwnRateIsNotWaitedFor() {
        let policy = judgedOpening()
        _ = policy.noteOpeningReading(18_000_000, for: 6, needed: 19_000_000)
        XCTAssertTrue(policy.noteOpeningReading(18_500_000, for: 8, needed: 19_000_000))
        XCTAssertFalse(policy.waitsForNearlyReady)
    }

    /// A server slow to start whose bytes come just before the limit on a
    /// slow opening.
    func testTheSlowOpeningLimitLeavesANearlyReadyOneItsWait() {
        let policy = judgedOpening()
        XCTAssertFalse(policy.noteOpeningReading(23_000_000, for: 22, needed: 19_000_000))
        XCTAssertFalse(policy.noteOpeningReading(23_000_000, for: 24, needed: 19_000_000))
        XCTAssertFalse(policy.noteSlowOpening(for: 26))
        XCTAssertTrue(policy.noteSlowOpening(for: 30))
    }

    /// And the picture, once shown, is not given up at the first short stall
    /// for the same reading: the next segment is sooner than a new stream.
    func testAnEarlyStallOnALineAtTheStreamsOwnRateIsLeftToTheLongStall() {
        let (policy, advance) = firstPicture()
        advance(1)
        policy.noteStall()
        for seconds in stride(from: 2.0, through: 6, by: 2) {
            advance(2)
            XCTAssertFalse(policy.noteEarlyStallReading(20_000_000, for: seconds, needed: 16_000_000))
            XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
        }
        advance(2)
        XCTAssertTrue(policy.noteStillStalled(for: 8))
    }

    func testAnOpeningTheLineCarriesIsLeftToOpen() {
        let policy = judgedOpening()
        for seconds in stride(from: 4.0, through: 24, by: 2) {
            XCTAssertFalse(policy.noteOpeningReading(40_000_000, for: seconds, needed: 16_000_000))
        }
        XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
    }

    /// With nothing read of the line the opening has the limit a step down's
    /// stream has, and nothing sooner.
    func testWithNoReadingNothingMovesBeforeTheSlowOpeningLimit() {
        let policy = judgedOpening()
        for seconds in stride(from: 2.0, through: 24, by: 2) {
            XCTAssertFalse(policy.noteOpeningReading(nil, for: seconds, needed: 16_000_000))
            XCTAssertFalse(policy.noteSlowOpening(for: seconds))
            XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
        }
        XCTAssertTrue(policy.noteSlowOpening(for: 26))
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 10_000_000, "one rung, as that rule steps")
        XCTAssertFalse(policy.judgesOpening)
    }

    /// A server slow to start its encoder on a fast line: nothing arrives,
    /// then a burst whose first look caught only its start.
    func testNoBytesArrivingIsNotASlowReading() {
        let policy = judgedOpening()
        for seconds in stride(from: 2.0, through: 12, by: 2) {
            XCTAssertFalse(policy.noteOpeningReading(nil, for: seconds, needed: 16_000_000))
        }
        // One look that found a little, alone, is not believed.
        XCTAssertFalse(policy.noteOpeningReading(2_000_000, for: 14, needed: 16_000_000))
        // And the next shows the line for what it is.
        XCTAssertFalse(policy.noteOpeningReading(60_000_000, for: 16, needed: 16_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
    }

    func testALookThatFoundNothingStartsTheCountOver() {
        let policy = judgedOpening()
        XCTAssertFalse(policy.noteOpeningReading(2_000_000, for: 8, needed: 16_000_000))
        XCTAssertFalse(policy.noteOpeningReading(nil, for: 10, needed: 16_000_000))
        XCTAssertFalse(policy.noteOpeningReading(2_000_000, for: 12, needed: 16_000_000), "one look since the gap")
        XCTAssertTrue(policy.noteOpeningReading(2_000_000, for: 14, needed: 16_000_000))
    }

    func testARungPickedByHandOrFittedByACheckIsNotJudged() {
        // A pick, and a stream the speed check has just fitted: the player
        // marks neither as judged.
        for policy in [judgedOpening(judged: false, chosen: true), judgedOpening(judged: false)] {
            XCTAssertFalse(policy.judgesOpening)
            XCTAssertFalse(policy.noteOpeningReading(1_000_000, for: 8, needed: 16_000_000))
            XCTAssertFalse(policy.noteOpeningReading(1_000_000, for: 10, needed: 16_000_000))
            XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
        }
    }

    func testOnceThePictureIsUpTheOpeningIsNoLongerJudged() {
        let policy = judgedOpening()
        _ = policy.noteOpeningReading(3_000_000, for: 6, needed: 16_000_000)
        policy.noteOpened()
        XCTAssertFalse(policy.judgesOpening)
        XCTAssertFalse(policy.noteOpeningReading(3_000_000, for: 8, needed: 16_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
    }

    func testAutoTakingOverAStreamAlreadyPlayingJudgesNothing() {
        let policy = judgedOpening()
        policy.takeOver()
        XCTAssertFalse(policy.judgesOpening)
    }

    // MARK: What is arriving sizes a step made for a wait (2026-12-24)

    /// A 16 Mbps stream that has played for a minute and stalled for eight
    /// seconds, with a look at what arrived every two; the line was read at
    /// 40 Mbps before.
    private func stepAfterAStall(_ looks: [Double?], needed: Double? = 16_000_000,
                                 during: (AdaptiveQuality, Int) -> Void = { _, _ in }) -> AdaptiveQuality.Decision? {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, chosen: false)
        now += 60
        policy.noteStall()
        for (index, look) in looks.enumerated() {
            now += 2
            during(policy, index)
            policy.noteWaitReading(look, needed: needed)
        }
        _ = policy.noteStillStalled(for: Double(looks.count * 2))
        return policy.decide(currentBitrate: 16_000_000, measured: 40_000_000)
    }

    func testAStallIsSizedByWhatIsArrivingAndNotByTheLineBefore() {
        let decision = stepAfterAStall([4_400_000, 3_900_000, 4_000_000, 4_200_000])
        XCTAssertEqual(decision?.bitrate, 2_500_000)
        XCTAssertEqual(decision?.throughput, 4_200_000, "and that is what is remembered of the line")
    }

    /// The first look can still hold some of the line as it was.
    func testAFastFirstLookIsForgotten() {
        XCTAssertEqual(stepAfterAStall([38_000_000, 4_000_000, 4_000_000, 4_000_000])?.bitrate, 2_500_000)
    }

    /// Looks that are not of the line leave the step as it always was: one
    /// rung, the 40 Mbps read before saying no more than that.
    func testALowLookThatIsNotTheLinesDoesNotSizeAStep() {
        // A server slow with its encoder: nothing, then the start of a burst.
        XCTAssertEqual(stepAfterAStall([nil, nil, nil, 2_000_000])?.bitrate, 10_000_000)
        XCTAssertEqual(stepAfterAStall([2_000_000, nil, 1_000_000, 1_500_000])?.bitrate, 10_000_000)
        // A segment caught at both ends, on a line that carries the stream.
        XCTAssertEqual(stepAfterAStall([nil, 3_000_000, 40_000_000, 2_000_000])?.bitrate, 10_000_000)
        // The same on a line a little short of the stream: sized by the look
        // that saw all of it.
        XCTAssertEqual(stepAfterAStall([nil, 5_000_000, 20_000_000, 3_000_000])?.throughput, 20_000_000)
        // A plain file, of which the engine reports nothing.
        XCTAssertEqual(stepAfterAStall([nil, nil, nil, nil])?.bitrate, 10_000_000)
        // Nothing known of what the stream takes.
        XCTAssertEqual(stepAfterAStall([4_000_000, 4_000_000, 4_000_000, 4_000_000], needed: nil)?.bitrate, 10_000_000)
    }

    /// A skip mid-stall asks for another part of the stream: what came in
    /// before it is forgotten. Long enough here to be past the seek's own
    /// allowance.
    func testASkipStartsTheLooksOver() {
        let looks: [Double?] = Array(repeating: 4_000_000, count: 15) + [nil, 4_000_000, 4_000_000]
        XCTAssertEqual(stepAfterAStall(looks)?.bitrate, 10_000_000)
        let skipped = stepAfterAStall(Array(repeating: 4_000_000, count: 18)) { policy, index in
            if index == 16 { policy.noteSeek() }
        }
        XCTAssertNil(skipped, "a seek two looks ago: its own refill")
    }

    /// The next stall starts with none of the last one's looks.
    func testLooksEndWithTheirStall() {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, chosen: false)
        now += 60
        policy.noteStall()
        for _ in 0..<3 { policy.noteWaitReading(3_000_000, needed: 16_000_000) }
        now += 6
        policy.noteStallEnded()
        now += 10
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000, measured: 40_000_000)?.bitrate, 10_000_000)
    }

    /// A stream stepped down to that shows no picture is judged the same
    /// way: 40 Mbps was still the figure 26 s after the first step.
    func testAStepDownThatWillNotOpenIsSizedByWhatIsArriving() {
        func next(_ look: Double?) -> Int? {
            let policy = AdaptiveQuality()
            var now = Date(timeIntervalSinceReferenceDate: 0)
            policy.clock = { now }
            policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, top: 16_000_000)
            for _ in 0..<13 {
                now += 2
                policy.noteWaitReading(look, needed: 10_000_000)
            }
            XCTAssertTrue(policy.noteSlowOpening(for: 26))
            return policy.decide(currentBitrate: 10_000_000, measured: 40_000_000)?.bitrate
        }
        XCTAssertEqual(next(4_000_000), 2_500_000)
        XCTAssertEqual(next(nil), 5_000_000, "a server that sends nothing says nothing of the line")
        XCTAssertEqual(next(30_000_000), 5_000_000, "nor does a line that carries it")
    }

    // MARK: A judged opening's first seconds of picture (2026-12-23)

    /// An opening whose first picture showed five seconds in, with a clock
    /// to move along: Auto's own, judged, unless said otherwise.
    private func firstPicture(judged: Bool = true, chosen: Bool = false, inherited: Bool = false,
                              newTitle: Bool = false) -> (AdaptiveQuality, (TimeInterval) -> Void) {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: inherited, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, chosen: chosen,
                     newTitle: newTitle, judged: judged)
        now += 5
        policy.noteOpened()
        return (policy, { now += $0 })
    }

    /// mpv shows its first frame on one short segment and stalls straight
    /// after: the stall was waited out for the whole start-up grace.
    func testAStallJustAfterAJudgedOpeningsFirstPictureIsReopenedOnWhatIsArriving() {
        let (policy, advance) = firstPicture()
        advance(1)
        policy.noteStall()
        XCTAssertTrue(policy.judgesEarlyStall)
        advance(2)
        XCTAssertFalse(policy.noteEarlyStallReading(3_100_000, for: 2, needed: 16_000_000), "too soon")
        advance(2)
        XCTAssertTrue(policy.noteEarlyStallReading(2_900_000, for: 4, needed: 16_000_000))
        let decision = policy.decide(currentBitrate: 16_000_000, measured: 1_000_000)
        XCTAssertEqual(decision?.bitrate, 2_500_000, "3 Mbps carries 480p")
        XCTAssertEqual(decision?.isDrop, true)
        XCTAssertEqual(decision?.throughput, 3_100_000, "sized by what arrived, and remembered")
        // Once.
        XCTAssertFalse(policy.judgesEarlyStall)
        advance(2)
        XCTAssertFalse(policy.noteEarlyStallReading(2_900_000, for: 6, needed: 16_000_000))
    }

    func testAnEarlyStallOnALineThatCarriesTheStreamIsNotReopenedOnAReading() {
        let (policy, advance) = firstPicture()
        advance(1)
        policy.noteStall()
        for seconds in stride(from: 2.0, through: 6, by: 2) {
            advance(2)
            XCTAssertFalse(policy.noteEarlyStallReading(40_000_000, for: seconds, needed: 16_000_000))
            XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
        }
        // A look that found nothing arriving starts the run over.
        let (other, tick) = firstPicture()
        tick(1)
        other.noteStall()
        tick(2)
        XCTAssertFalse(other.noteEarlyStallReading(3_000_000, for: 2, needed: 16_000_000))
        tick(2)
        XCTAssertFalse(other.noteEarlyStallReading(nil, for: 4, needed: 16_000_000))
        tick(2)
        XCTAssertFalse(other.noteEarlyStallReading(3_000_000, for: 6, needed: 16_000_000), "one look since the gap")
    }

    /// With no reading of what is arriving, the one long stall counts at
    /// its usual eight seconds: it used to wait for the grace to end.
    func testWithNoReadingAnEarlyStallCountsAsALongStallAtEightSeconds() {
        let (policy, advance) = firstPicture()
        advance(1)
        policy.noteStall()
        for seconds in 1...7 {
            advance(1)
            XCTAssertFalse(policy.noteStillStalled(for: TimeInterval(seconds)))
            XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
        }
        advance(1)
        XCTAssertTrue(policy.noteStillStalled(for: 8), "nine seconds after the first picture, inside the grace")
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 10_000_000, "one rung, as that rule steps")
        XCTAssertFalse(policy.judgesEarlyStall)
    }

    /// The same, where the engine's own samples are what report the stall.
    func testAnEarlyStallSeenInTheSamplesCountsAtEightSecondsToo() {
        let (policy, advance) = firstPicture()
        for _ in 0...8 {
            advance(1)
            policy.sample(position: 0.5, buffered: 0.5, paused: false, buffering: true, droppedFrames: nil)
        }
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 10_000_000)
    }

    /// The next title under Auto is judged too, and the cooldown its start
    /// inherits holds an early stall off no more than the grace does.
    func testAnEarlyStallOnTheNextTitleIsNotHeldOffByTheCooldownEither() {
        let (policy, advance) = firstPicture(inherited: true, newTitle: true)
        advance(1)
        policy.noteStall()
        advance(2)
        _ = policy.noteEarlyStallReading(3_000_000, for: 2, needed: 16_000_000)
        advance(2)
        XCTAssertTrue(policy.noteEarlyStallReading(3_000_000, for: 4, needed: 16_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 16_000_000)?.bitrate, 2_500_000)
    }

    /// A rung picked by hand, a stream a speed check fitted and the
    /// policy's own switch are not judged openings: a stall in their first
    /// seconds waits the grace out as it always did.
    func testOnlyAJudgedOpeningLosesItsGrace() {
        for (policy, advance) in [firstPicture(judged: false, chosen: true), firstPicture(judged: false),
                                  firstPicture(judged: false, inherited: true)] {
            advance(1)
            policy.noteStall()
            XCTAssertFalse(policy.judgesEarlyStall)
            advance(2)
            XCTAssertFalse(policy.noteEarlyStallReading(1_000_000, for: 2, needed: 16_000_000))
            advance(2)
            XCTAssertFalse(policy.noteEarlyStallReading(1_000_000, for: 4, needed: 16_000_000))
            advance(4)
            XCTAssertFalse(policy.noteStillStalled(for: 8))
            XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
        }
    }

    func testASeekEndsIt() {
        let (policy, advance) = firstPicture()
        advance(1)
        policy.noteSeek()
        advance(1)
        policy.noteStall()
        XCTAssertFalse(policy.judgesEarlyStall)
        advance(4)
        XCTAssertFalse(policy.noteEarlyStallReading(1_000_000, for: 2, needed: 16_000_000))
        XCTAssertFalse(policy.noteEarlyStallReading(1_000_000, for: 4, needed: 16_000_000))
        advance(4)
        XCTAssertFalse(policy.noteStillStalled(for: 8))
    }

    func testAStallThatBeginsAfterTheGraceIsJudgedAsAnyOther() {
        let (policy, advance) = firstPicture()
        advance(16)
        policy.noteStall()
        XCTAssertFalse(policy.judgesEarlyStall)
        advance(2)
        XCTAssertFalse(policy.noteEarlyStallReading(1_000_000, for: 2, needed: 16_000_000))
        advance(2)
        XCTAssertFalse(policy.noteEarlyStallReading(1_000_000, for: 4, needed: 16_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
    }

    func testTheStreamAnEarlyStallReopenedIsNotJudgedAgain() {
        let (policy, advance) = firstPicture()
        advance(1)
        policy.noteStall()
        advance(8)
        XCTAssertTrue(policy.noteStillStalled(for: 8))
        XCTAssertNotNil(policy.decide(currentBitrate: 16_000_000))
        policy.noteStallEnded()
        // The stream it asked for, as the player begins it and it shows.
        policy.begin(inherited: true, ceiling: 10_000_000, powerCap: nil, top: 16_000_000, chosen: false)
        advance(4)
        policy.noteOpened()
        advance(1)
        policy.noteStall()
        XCTAssertFalse(policy.judgesEarlyStall)
        advance(8)
        XCTAssertFalse(policy.noteStillStalled(for: 8), "its own start-up grace holds")
    }

    // MARK: A step down still being brought in (2026-12-23)

    /// An iPad's line fell from 40 to 4 Mbps: the 720p stream Auto asked
    /// for was still being brought in when the stream being left ran dry,
    /// and the picture sat stopped for the 26 seconds left of the cooldown
    /// before the next step was asked for.
    func testALongStallWhileAStepDownIsBeingBroughtInIsNotHeldOffByTheCooldown() {
        let (policy, advance, _) = runningPolicy()
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.bitrate, 5_000_000)
        // No `begin`: the 5 Mbps stream has not arrived.
        advance(19)
        policy.noteStall()
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000), "one short stall in the cooldown moves nothing")
        advance(7)
        XCTAssertFalse(policy.noteStillStalled(for: 7))
        advance(1)
        XCTAssertTrue(policy.noteStillStalled(for: 8))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 2_500_000)
    }

    /// Two short stalls in that time are still the cooldown's.
    func testShortStallsWhileAStepDownIsBeingBroughtInStillWaitOutTheCooldown() {
        let (policy, advance, _) = runningPolicy()
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertNotNil(policy.decide(currentBitrate: 10_000_000))
        advance(10)
        policy.noteStall()
        advance(6)
        policy.noteStall()
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000))
    }

    /// With the lowest rung the one being brought in, the stall is not
    /// answered with "still struggling at 480p": 480p has not played yet.
    func testALongStallWhileTheLowestRungIsBeingBroughtInSaysNothingOfTheFloor() {
        let (policy, advance, _) = runningPolicy()
        let lowest = Quality.choices.last?.maxBitrate
        let above = Quality.choices[Quality.choices.count - 2].maxBitrate
        policy.noteStall()
        advance(5)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: above)?.bitrate, lowest)
        advance(10)
        policy.noteStall()
        advance(8)
        XCTAssertTrue(policy.noteStillStalled(for: 8))
        XCTAssertNil(policy.decide(currentBitrate: lowest))
        // Once it is playing and stalls on, it is said.
        policy.begin(inherited: true, ceiling: lowest, powerCap: nil)
        policy.noteOpened()
        advance(20)
        XCTAssertTrue(policy.noteStillStalled(for: 9))
        XCTAssertEqual(policy.decide(currentBitrate: lowest)?.reason, "Lowest quality")
    }

    // MARK: The grace in force, for the log

    func testTheGraceInForceIsNamed() {
        var now = Date(timeIntervalSinceReferenceDate: 0)
        let policy = AdaptiveQuality()
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: 5_000_000, powerCap: nil, chosen: true)
        XCTAssertTrue(policy.graceInForce()?.contains("picked by hand") == true)
        policy.begin(inherited: false, ceiling: nil, powerCap: nil, chosen: false)
        XCTAssertTrue(policy.graceInForce()?.contains("start-up grace") == true)
        now += 120
        XCTAssertNil(policy.graceInForce())
        policy.noteSeek()
        XCTAssertTrue(policy.graceInForce()?.contains("seek") == true)
        now += 60
        policy.noteStall()
        now += 5
        policy.noteStall()
        XCTAssertNotNil(policy.decide(currentBitrate: 10_000_000))
        XCTAssertTrue(policy.graceInForce()?.contains("cooldown") == true)
        XCTAssertNil(policy.graceInForce(forLongStall: true), "a long stall is not held off while the step is brought in")
    }

    // MARK: A stream that fails instead of stalling

    func testAStreamThatFailedAgainIsAskedForARungDown() {
        let (policy, advance, _) = runningPolicy()
        XCTAssertEqual(policy.stepDownAfterFailure(currentBitrate: 10_000_000, measured: nil), 5_000_000)
        // Counted as a step down: a long stall on the stream that follows
        // is not held off by the cooldown.
        policy.begin(inherited: true, ceiling: 5_000_000, powerCap: nil)
        policy.noteOpened()
        advance(16)
        XCTAssertTrue(policy.noteStillStalled(for: 9))
    }

    func testAFailedStreamIsSizedByWhatTheLineShowed() {
        let (policy, _, _) = runningPolicy()
        let fit = Quality.fitting(2_000_000, source: nil)
        XCTAssertEqual(policy.stepDownAfterFailure(currentBitrate: 16_000_000, measured: 2_000_000), fit)
        XCTAssertLessThan(fit ?? .max, 5_000_000)
    }

    func testAFailedStreamAtTheLowestRungHasNowhereToGo() {
        let (policy, _, _) = runningPolicy()
        XCTAssertNil(policy.stepDownAfterFailure(currentBitrate: Quality.choices.last?.maxBitrate, measured: nil))
    }
}
