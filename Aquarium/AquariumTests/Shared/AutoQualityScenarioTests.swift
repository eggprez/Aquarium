//  Auto on lines that won't sit still, run through `AutoQualitySimulation`:
//  half an hour each, on AVPlayer's long read-ahead and mpv's short one.
//  A line that wobbles around the point where a rung changes must not make
//  it flap; one that lurches through the whole ladder must not make it
//  stall. Every run is seeded, so a failure here is the same run every time:
//  `report.log` says what happened second by second.
//
//  `stalls` counts only stalls mid-play; the opening's wait is not one.

import XCTest
@testable import Aquarium

@MainActor
final class AutoQualityScenarioTests: XCTestCase {
    private let mbps = 1_000_000.0
    private let halfHour = 1800

    private func run(_ name: String, _ line: @escaping (Int) -> Double, engine: AutoQualitySimulation.Engine,
                     checks: Bool = true, start: Int?? = nil, fill: Double = 0.8,
                     seconds: Int? = nil) -> AutoQualitySimulation.Report {
        let sim = AutoQualitySimulation(engine: engine, checks: checks, seed: 99, line: line)
        sim.transcodeFill = fill
        let report = sim.run("\(name) [\(engine)]", seconds: seconds ?? halfHour, start: start)
        print(report)
        report.log.forEach { print("    " + $0) }
        return report
    }

    private var engines: [AutoQualitySimulation.Engine] { [.av, .mpv] }

    // MARK: Around a rung's changeover

    func testAroundTenMbpsAutoSettlesAt720pAndStaysThere() {
        // 720p needs 7.1 Mbps of line and 1080p·10 needs 14.3, so a line
        // breathing between 7.5 and 12.5 belongs at 720p the whole time.
        for engine in engines {
            for (period, seed) in [(90.0, 1 as UInt64), (20, 2)] {
                let line = Lines.wobble(center: 10 * mbps, swing: 0.25, period: period, jitter: 0.2, seed: seed)
                let report = run("10 Mbps ±25% every \(Int(period)) s", line, engine: engine)
                XCTAssertEqual(report.switches, 0, report.description)
                XCTAssertEqual(report.stalls, 0, report.description)
                XCTAssertEqual(report.timeAt["720p"], halfHour, report.description)
            }
        }
    }

    func testA1080pStreamTheLineCarriesIsLeftAlone() {
        // Carried over at 1080p·10, say from the episode before: the encode
        // runs at 8 Mbps, which a line averaging 10 holds with its dips.
        for engine in engines {
            let line = Lines.wobble(center: 10 * mbps, swing: 0.25, period: 90, jitter: 0.2, seed: 1)
            let report = run("1080p·10 on 10 Mbps ±25%", line, engine: engine, start: .some(10_000_000))
            XCTAssertEqual(report.switches, 0, report.description)
            XCTAssertEqual(report.stalls, 0, report.description)
        }
    }

    func testA1080pStreamTheLineCannotCarryStepsDownOnceBeforeItStalls() {
        // The same line under an encode that fills all of its 10 Mbps: one
        // step down, caught while the read-ahead still had picture in it,
        // and no climb back to try it again.
        for engine in engines {
            let line = Lines.wobble(center: 10 * mbps, swing: 0.25, period: 90, jitter: 0.2, seed: 1)
            let report = run("full 1080p·10 on 10 Mbps ±25%", line, engine: engine, start: .some(10_000_000), fill: 1)
            XCTAssertEqual(report.downs, 1, report.description)
            XCTAssertEqual(report.ups, 0, report.description)
            XCTAssertEqual(report.stalls, 0, report.description)
        }
    }

    func testAtThe1080pClimbPointItNeverFlaps() {
        // 14 Mbps is just under what 1080p·10 asks of the line. Whatever it
        // decides, it decides once.
        for engine in engines {
            for (swing, period, seed) in [(0.2, 120.0, 3 as UInt64), (0.4, 45, 4)] {
                let line = Lines.wobble(center: 14 * mbps, swing: swing, period: period, jitter: 0.25, seed: seed)
                let report = run("14 Mbps ±\(Int(swing * 100))%", line, engine: engine)
                XCTAssertLessThanOrEqual(report.switches, 1, report.description)
                XCTAssertEqual(report.flaps, 0, report.description)
                XCTAssertEqual(report.stalls, 0, report.description)
            }
        }
    }

    // MARK: Lines that swing through the ladder

    func testALineLurchingBetween2And40MbpsNeverStalls() {
        let levels = [2.0, 4, 8, 12, 20, 40].map { $0 * mbps }
        for engine in engines {
            for (longest, seed) in [(90, 5 as UInt64), (30, 6)] {
                let line = Lines.lurches(levels: levels, longest: longest, seed: seed)
                let report = run("lurches 2–40 Mbps, held up to \(longest) s", line, engine: engine)
                XCTAssertEqual(report.stalls, 0, report.description)
                XCTAssertLessThanOrEqual(report.flaps, 1, report.description)
                XCTAssertLessThanOrEqual(report.switches, 6, report.description)
            }
        }
    }

    func testALineDriftingFromATenthToFiveTimesItsMeanNeverStalls() {
        for engine in engines {
            let report = run("drift around 10 Mbps", Lines.drift(center: 10 * mbps, step: 0.15, seed: 7), engine: engine)
            XCTAssertEqual(report.stalls, 0, report.description)
            XCTAssertEqual(report.flaps, 0, report.description)
        }
    }

    func testShortHolesInAGoodLineAreRiddenOut() {
        // Eight seconds at 1.5 Mbps every minute is a tunnel, not a slow
        // line: the read-ahead covers it and Auto's top plays on (the 1080p
        // transcode, which sends this file's own picture; 2026-12-15).
        for engine in engines {
            let line = Lines.holes(base: 25 * mbps, hole: 1.5 * mbps, lasting: 8, every: 60)
            let report = run("25 Mbps with 8 s holes", line, engine: engine)
            XCTAssertEqual(report.switches, 0, report.description)
            XCTAssertEqual(report.stalls, 0, report.description)
            XCTAssertEqual(report.timeAt["1080p·16"], halfHour, report.description)
        }
    }

    func testWithTheSpeedCheckOffALurchingLineStillDoesNotLoop() {
        // Blind, the climb is one rung every five minutes and can't see a
        // line coming; it stalls more, but it mustn't spend the film
        // bouncing between two rungs.
        let line = Lines.lurches(levels: [2.0, 4, 8, 12, 20, 40].map { $0 * mbps }, longest: 90, seed: 5)
        let blind = run("lurches, speed check off", line, engine: .av, checks: false)
        let checked = run("lurches, speed check on", line, engine: .av)
        XCTAssertLessThanOrEqual(blind.switches, 10, blind.description)
        // Blind used to stall twice more, both times in an opening nobody
        // judged; with that judged (2026-12-23) neither run stalls, and
        // what is left to compare is the time without a picture.
        XCTAssertLessThanOrEqual(checked.stalls, blind.stalls)
        XCTAssertLessThan(checked.stalledSeconds, blind.stalledSeconds)
    }

    // MARK: Back to the top after a slow spell (2026-12-23)

    /// How long the picture may take to be back at the top once the line
    /// is: mpv's engine, which reads nothing of the line while its cache is
    /// full, sat ten minutes at 480p with check after check reading 50 Mbps.
    private func bound(_ engine: AutoQualitySimulation.Engine) -> Int { engine == .av ? 150 : 300 }

    func testAfterADipTheTopIsBackWithinFiveMinutes() {
        // 50 Mbps, with 50 seconds at 1 Mbps ten minutes in.
        for engine in engines {
            let report = run("dip then recover", { (600..<650).contains($0) ? 1e6 : 50e6 }, engine: engine)
            let back = report.secondsUntil(16_000_000, after: 650)
            XCTAssertNotNil(back, report.description)
            XCTAssertLessThanOrEqual(back ?? .max, bound(engine), report.description)
            XCTAssertEqual(report.ups, 1, report.description)
            XCTAssertEqual(report.flaps, 0, report.description)
        }
    }

    func testAfterASlowSpellTheTopIsBackWithinFiveMinutes() {
        // 3 Mbps for three minutes, then 50: opened at the top as a title
        // carried from the one before is, and stepped down from it.
        for engine in engines {
            let report = run("slow spell then recover", { $0 < 180 ? 3e6 : 50e6 }, engine: engine,
                             start: .some(16_000_000))
            let back = report.secondsUntil(16_000_000, after: 180)
            XCTAssertNotNil(back, report.description)
            XCTAssertLessThanOrEqual(back ?? .max, bound(engine), report.description)
            XCTAssertEqual(report.ups, 1, report.description)
            XCTAssertEqual(report.flaps, 0, report.description)
        }
    }

    func testAfterASlowSpellItOpenedInTheTopIsBackWithinFiveMinutes() {
        // The same line, opened by the speed check: at 480p, with a slow
        // check on record before the line comes good.
        for engine in engines {
            let report = run("slow opening then recover", { $0 < 180 ? 3e6 : 50e6 }, engine: engine)
            let back = report.secondsUntil(16_000_000, after: 180)
            XCTAssertNotNil(back, report.description)
            XCTAssertLessThanOrEqual(back ?? .max, bound(engine), report.description)
            XCTAssertEqual(report.downs, 0, report.description)
            XCTAssertEqual(report.stalls, 0, report.description)
        }
    }

    // MARK: Blind climbs (2026-12-23)

    func testOnASteadySlowLineWithChecksOffItDoesNotClimbIntoAStall() {
        // 3 Mbps carries 480p and no more. Blind, the climb to 720p was
        // made after five clean minutes, stalled, and was back down in 25
        // seconds; and again after each hold. AVPlayer reads the line as it
        // plays, and the reading says no.
        let report = run("steady 3 Mbps, speed check off", { _ in 3e6 }, engine: .av, checks: false,
                         start: .some(2_500_000))
        XCTAssertEqual(report.flaps, 0, report.description)
        XCTAssertEqual(report.switches, 0, report.description)
        XCTAssertEqual(report.stalls, 0, report.description)
    }

    func testOnALineThatComesGoodWithChecksOffItStillClimbs() {
        // The reading only ever says no: once the line carries the next
        // rung, the blind climb is made as before, a rung at a time.
        let report = run("3 Mbps then 50, speed check off", { $0 < 400 ? 3e6 : 50e6 }, engine: .av, checks: false,
                         start: .some(2_500_000))
        XCTAssertNotNil(report.secondsUntil(16_000_000, after: 400), report.description)
        XCTAssertEqual(report.downs, 0, report.description)
        XCTAssertEqual(report.stalls, 0, report.description)
    }

    // MARK: Opens at the top on a slow line (2026-12-23)

    /// Auto's top opened with no speed check, on a steady line that can't
    /// carry it. Left to open, the first picture came after 34 seconds at
    /// 3 Mbps and stalled on from there: 47 of the first 60 seconds had no
    /// picture, 28 at 6 Mbps and 15 at 10. Judged while it opens, the
    /// stream is reopened at the rung the line carries eight seconds in.
    /// Four minutes of it: what a blind climb does after five clean ones
    /// is another test's.
    func testOpensAtTheTopOnASlowLine() {
        for engine in engines {
            for (line, rung) in [(3.0, 2_500_000), (6.0, 2_500_000), (10.0, 5_000_000)] {
                let report = run("opens at the top on \(Int(line)) Mbps", { _ in line * self.mbps }, engine: engine,
                                 checks: false, seconds: 240)
                XCTAssertLessThanOrEqual(report.darkSeconds(before: 60), 14, report.description)
                XCTAssertEqual(report.shown.first?.bitrate, rung, report.description)
                XCTAssertLessThanOrEqual(report.shown.first?.at ?? .max, 14, report.description)
                // One move, made before there was a picture to stall.
                XCTAssertEqual(report.downs, 1, report.description)
                XCTAssertEqual(report.stalls, 0, report.description)
            }
        }
    }

    /// An engine with nothing to say of what is arriving (an mpv still
    /// opening its playlist) has only the limit on a slow opening: nothing
    /// moves before 25 seconds, and an opening that shows its picture
    /// sooner is left to.
    func testWithNoReadingOfTheOpeningOnlyTheSlowOpeningLimitMovesIt() {
        func opened(on line: Double) -> AutoQualitySimulation.Report {
            let sim = AutoQualitySimulation(engine: .av, checks: false, seed: 99) { _ in line * self.mbps }
            sim.readsWhileOpening = false
            return sim.run("no reading, \(Int(line)) Mbps", seconds: 120)
        }
        let slow = opened(on: 3)
        XCTAssertEqual(slow.log.first?.hasPrefix("25s down"), true, slow.description + " " + (slow.log.first ?? ""))
        XCTAssertLessThanOrEqual(slow.darkSeconds(before: 60), 32, slow.description)
        let quicker = opened(on: 6)
        XCTAssertEqual(quicker.shown.first?.bitrate, 16_000_000, quicker.description)
        XCTAssertEqual(quicker.shown.first?.at, 18, quicker.description)
    }

    /// A line that carries the top is opened as it always was.
    func testAnOpeningTheLineCarriesIsNotReopened() {
        for engine in engines {
            let report = run("opens at the top on 30 Mbps", { _ in 30 * self.mbps }, engine: engine, checks: false,
                             seconds: 240)
            XCTAssertEqual(report.shown.first?.bitrate, 16_000_000, report.description)
            XCTAssertEqual(report.switches, 0, report.description)
            XCTAssertEqual(report.stalls, 0, report.description)
        }
    }

    /// A line that carries the top at its own rate, short of the headroom:
    /// the picture is nearly there, and is waited for rather than swapped
    /// for a new stream's wait.
    func testAnOpeningNearlyReadyIsNotReopened() {
        for engine in engines {
            let report = run("opens at the top on 22 Mbps", { _ in 22 * self.mbps }, engine: engine, checks: false,
                             seconds: 120)
            XCTAssertEqual(report.shown.first?.bitrate, 16_000_000, report.description)
            XCTAssertEqual(report.downs, 0, report.description)
            XCTAssertEqual(report.stalls, 0, report.description)
            // Barely over the stream's rate it is shown too, and a
            // read-ahead that stays thin is stepped down from later, behind
            // the picture.
            let barely = run("opens at the top on 17 Mbps", { _ in 17 * self.mbps }, engine: engine, checks: false,
                             seconds: 120)
            XCTAssertEqual(barely.shown.first?.bitrate, 16_000_000, barely.description)
            XCTAssertEqual(barely.stalls, 0, barely.description)
        }
    }

    /// With the speed check on the rung was fitted to the line, and that
    /// opening is not judged over again.
    func testAnOpeningTheSpeedCheckFittedIsLeftAlone() {
        for engine in engines {
            let report = run("fitted to 3 Mbps", { _ in 3 * self.mbps }, engine: engine, seconds: 240)
            XCTAssertEqual(report.shown.first?.bitrate, 2_500_000, report.description)
            XCTAssertEqual(report.downs, 0, report.description)
        }
    }

    // MARK: A first frame shown early, then a stall (2026-12-23)

    /// An engine that shows its first frame with half a second of the
    /// stream in (mpv, on one short segment) and stalls straight after.
    private func earlyFrame(_ name: String, on line: Double, engine: AutoQualitySimulation.Engine,
                            reads: Bool = true) -> AutoQualitySimulation.Report {
        let sim = AutoQualitySimulation(engine: engine, checks: false, seed: 99) { _ in line * self.mbps }
        sim.firstFrameAfter = 0.5
        sim.readsWhileOpening = reads
        let report = sim.run("\(name), \(Int(line)) Mbps [\(engine)]", seconds: 240)
        print(report)
        report.log.forEach { print("    " + $0) }
        return report
    }

    /// The opening was never judged, there being a picture, and the stall
    /// that followed was waited out for the start-up grace: on 3 Mbps the
    /// second picture came 23 seconds in, with 22 of the first 60 dark
    /// (28 s and 21 at 6 Mbps, 31 s and 13 at 10). Looked at as the
    /// opening was, it is reopened four seconds into the stall.
    func testAnEarlyFirstFrameThenAStallIsReopenedOnWhatIsArriving() {
        for engine in engines {
            for (line, rung) in [(3.0, 2_500_000), (6.0, 2_500_000), (10.0, 5_000_000)] {
                let report = earlyFrame("early frame", on: line, engine: engine)
                XCTAssertEqual(report.shown.first?.bitrate, 16_000_000, report.description)
                XCTAssertLessThanOrEqual(report.shown.first?.at ?? .max, 5, report.description)
                let second = report.shown.dropFirst().first
                XCTAssertEqual(second?.bitrate, rung, report.description)
                XCTAssertLessThanOrEqual(second?.at ?? .max, 12, report.description)
                XCTAssertLessThanOrEqual(report.darkSeconds(before: 60), 11, report.description)
                XCTAssertEqual(report.downs, 1, report.description)
                XCTAssertEqual(report.stalls, 1, report.description)
            }
        }
    }

    /// With nothing read of what is arriving, the one long stall counts at
    /// its usual eight seconds and not when the grace is over: the second
    /// picture at 15 seconds on 3 Mbps, where it was 23. Stalls shorter
    /// than that are counted as they always were, once the grace is over.
    func testWithNoReadingAnEarlyStallCountsAtEightSeconds() {
        for engine in engines {
            let slow = earlyFrame("early frame, no reading", on: 3, engine: engine, reads: false)
            XCTAssertEqual(slow.shown.dropFirst().first?.bitrate, 2_500_000, slow.description)
            XCTAssertLessThanOrEqual(slow.shown.dropFirst().first?.at ?? .max, 16, slow.description)
            XCTAssertLessThanOrEqual(slow.darkSeconds(before: 60), 15, slow.description)
            XCTAssertEqual(slow.downs, 1, slow.description)
            let shortStalls = earlyFrame("early frame, no reading", on: 10, engine: engine, reads: false)
            XCTAssertEqual(shortStalls.shown.dropFirst().first?.at, 31, shortStalls.description)
        }
    }

    func testAnEarlyFirstFrameOnALineThatCarriesTheStreamIsLeftAlone() {
        for engine in engines {
            let report = earlyFrame("early frame", on: 30, engine: engine)
            XCTAssertEqual(report.switches, 0, report.description)
            XCTAssertEqual(report.stalls, 0, report.description)
            XCTAssertEqual(report.timeAt["1080p·16"], 240, report.description)
        }
    }

    // MARK: A stall before the line has been read (2026-12-24)

    /// 16 Mbps in Picture in Picture: 14 s read ahead, a whole segment at a
    /// time, and a line that falls from 40 to `line` Mbps a minute in.
    private func fallsInPictureInPicture(to line: Double, looks: Bool = true) -> AutoQualitySimulation.Report {
        let sim = AutoQualitySimulation(engine: .av, checks: false, seed: 99) { t in (t < 60 ? 40 : line) * self.mbps }
        sim.readahead = 14
        sim.wholeSegments = true
        sim.looksAtWaits = looks
        let report = sim.run("PiP, 40 to \(Int(line)) Mbps, looks \(looks)", seconds: 300, start: .some(16_000_000))
        print(report)
        report.log.forEach { print("    " + $0) }
        return report
    }

    /// The read-ahead is gone before the first segment at 4 Mbps is in, so
    /// the only reading of the line is from before the fall: the step was
    /// to 1080p·10, and the next to 720p, with the picture still for 95 s
    /// on an iPad simulator. What is arriving says 480p at once.
    func testAStallBeforeASlowSegmentIsInGoesStraightToWhatTheLineCarries() {
        for line in [3.0, 4.0] {
            let report = fallsInPictureInPicture(to: line)
            XCTAssertEqual(report.downs, 1, report.description)
            XCTAssertEqual(report.stalls, 1, report.description)
            XCTAssertEqual(report.shown.map(\.bitrate), [16_000_000, 2_500_000], report.description)
            XCTAssertLessThanOrEqual(report.darkSeconds.filter { $0 >= 60 }.count, 20, report.description)
        }
    }

    /// The same run without the looks, so that the one above is known to be
    /// about them.
    func testWithoutTheLooksTheSameStallIsSizedByTheOldLine() {
        let report = fallsInPictureInPicture(to: 4, looks: false)
        XCTAssertEqual(report.shown.dropFirst().first?.bitrate == 2_500_000, false, report.description)
        XCTAssertGreaterThan(report.darkSeconds.filter { $0 >= 60 }.count, 30, report.description)
    }

    /// A good line that drops out for longer than the read-ahead lasts: the
    /// stall is real and long, but nothing arriving is no figure to go by.
    func testAHoleInAGoodLineIsNotReadAsASlowOne() {
        let sim = AutoQualitySimulation(engine: .av, checks: false, seed: 99) { t in
            (60..<90).contains(t) ? 0 : 40 * self.mbps
        }
        sim.readahead = 14
        sim.wholeSegments = true
        let report = sim.run("a hole in 40 Mbps", seconds: 200, start: .some(16_000_000))
        XCTAssertGreaterThan(report.stalls, 0, report.description)
        XCTAssertFalse(report.shown.contains { $0.bitrate == 2_500_000 }, report.description)
    }

    // MARK: Climbs that don't hold

    /// Half an hour each on forty lines that come and go, as an aeroplane's
    /// Wi-Fi does: how often Auto goes up only to come back down, or gives
    /// up on the way. Three climbs in one film were given up on 2026-12-11.
    func testClimbsOnALineThatComesAndGoesMostlyHold() {
        for engine in engines {
            var ups = 0, bad = 0, stalls = 0, played = 0.0
            for seed in 1...20 as ClosedRange<UInt64> {
                for line in [Lines.lurches(levels: [1.5, 3, 6, 10, 18].map { $0 * mbps }, longest: 180, seed: seed),
                             Lines.drift(center: 7 * mbps, step: 0.2, seed: seed)] {
                    let sim = AutoQualitySimulation(engine: engine, checks: true, seed: seed, line: line)
                    let report = sim.run("comes and goes", seconds: halfHour)
                    ups += report.ups
                    bad += report.flaps + report.failedClimbs
                    stalls += report.stalls
                    played += report.meanMbps / 40
                }
            }
            print("CLIMBS [\(engine)]: \(ups) up, \(bad) that didn't hold, \(stalls) stalls, \(String(format: "%.2f", played)) Mbps played")
            // 73 up and 16 that didn't hold on AVPlayer, when a climb was
            // sized like an opening.
            XCTAssertLessThanOrEqual(Double(bad), max(Double(ups) * 0.2, 1), "\(engine)")
            XCTAssertLessThanOrEqual(bad, 8, "\(engine)")
        }
    }

    /// Forty lines that lurch through the whole ladder, on mpv, which reads
    /// little of the line and so goes by its speed checks. Two checks in a
    /// row that agree are believed over older readings (how the top comes
    /// back within five minutes of a dip, above); on these lines two such
    /// are often only a crest, and that rule alone took the climbs from 11
    /// with 1 not held to 22 with 10. Not believed where the checks before
    /// them disagree among themselves (`ThroughputEstimator.pairStart`):
    /// 16 climbs, 3 not held.
    func testOnLurchingLinesTwoChecksThatCaughtACrestAreNotClimbedOn() {
        var ups = 0, bad = 0
        for seed in 1...40 as ClosedRange<UInt64> {
            let line = Lines.lurches(levels: [2.0, 4, 8, 12, 20, 40].map { $0 * mbps }, longest: 90, seed: seed)
            let sim = AutoQualitySimulation(engine: .mpv, checks: true, seed: seed, line: line)
            let report = sim.run("lurches", seconds: halfHour)
            ups += report.ups
            bad += report.flaps + report.failedClimbs
        }
        print("CRESTS [mpv]: \(ups) up, \(bad) that didn't hold")
        XCTAssertLessThanOrEqual(bad, 5)
        XCTAssertLessThanOrEqual(Double(bad), Double(ups) * 0.25)
        // And the rule still climbs more than it did without the pair.
        XCTAssertGreaterThanOrEqual(ups, 13)
    }
}
