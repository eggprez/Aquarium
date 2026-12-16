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
                     checks: Bool = true, start: Int?? = nil, fill: Double = 0.8) -> AutoQualitySimulation.Report {
        let sim = AutoQualitySimulation(engine: engine, checks: checks, seed: 99, line: line)
        sim.transcodeFill = fill
        let report = sim.run("\(name) [\(engine)]", seconds: halfHour, start: start)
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
        XCTAssertLessThan(checked.stalls, blind.stalls)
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
}
