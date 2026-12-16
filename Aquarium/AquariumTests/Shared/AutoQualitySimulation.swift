//  A line, a read-ahead and a stream, simulated second by second, with the
//  real `AdaptiveQuality` and `ThroughputEstimator` steering it the way the
//  player does (`PlayerModel+Events.onPositionTick`, `maybeAdapt`,
//  `maybeCheckSpeed`, the stall watch). For running Auto over lines no QA
//  proxy can hold still long enough to repeat: one that wobbles around the
//  point where a rung changes, one that swings through the whole ladder.
//
//  What it models, and how roughly:
//  - The line: a bits-per-second figure each second from a seeded trace.
//  - The stream: a 1080p file of 15.6 Mbps (QA Show E04), so every rung
//    from 16 Mbps up sends it untouched, and Auto's best is 16 Mbps: it never
//    goes to the original itself. A transcode lands at 80% of its
//    rung's ceiling, as VideoToolbox does on the QA server.
//  - The read-ahead: filled at the line's rate up to the engine's target,
//    drained a second a second while playing. Empty is a stall; it plays
//    again at `resumeAt` seconds.
//  - The engines' readings: AVPlayer's for every second it fetched
//    anything, mpv's only while its cache is under three quarters full.
//    Either is the line's rate with ±20% noise.
//  - A switch: the server takes `serverStart` to begin the new encode, then
//    one segment has to arrive before the first frame. Handed over (the old
//    stream was playing), the old picture plays on meanwhile; otherwise it
//    is a cut and the wait is a stall.
//  - A speed check: two seconds, the line's mean over them ±10%.

import Foundation
@testable import Aquarium

@MainActor
final class AutoQualitySimulation {
    enum Engine { case av, mpv }

    struct Report: CustomStringConvertible {
        var name = ""
        var seconds = 0
        var ups = 0
        var downs = 0
        var stalls = 0
        var stalledSeconds = 0
        /// A step down within two minutes of a climb: a climb the line couldn't hold.
        var flaps = 0
        /// Climbs whose new stream was not ready in `climbLimit`, given up.
        var failedClimbs = 0
        var checks = 0
        /// Seconds spent at each rung, by short label.
        var timeAt: [String: Int] = [:]
        /// Mean of what was actually playing, in Mbps.
        var meanMbps = 0.0
        /// Mean of the line, in Mbps.
        var lineMbps = 0.0
        var log: [String] = []

        var switches: Int { ups + downs }
        var stalledShare: Double { seconds > 0 ? Double(stalledSeconds) / Double(seconds) : 0 }

        var description: String {
            let rungs = Quality.choices.map(\.short).compactMap { name in
                timeAt[name].map { "\(name) \(Int((Double($0) / Double(max(seconds, 1)) * 100).rounded()))%" }
            }.joined(separator: ", ")
            return String(format: "%@: line %.1f Mbps, played %.1f Mbps; %d up / %d down (%d flaps, %d given up), %d checks; "
                + "%d stalls, %d s stalled (%.1f%%); %@",
                name, lineMbps, meanMbps, ups, downs, flaps, failedClimbs, checks, stalls, stalledSeconds,
                stalledShare * 100, rungs)
        }
    }

    // The stream.
    let fileBitrate = 15_600_000.0
    let untouched = Quality.choices.firstIndex { $0.maxBitrate == 16_000_000 }!
    /// Auto's best for it: the 1080p transcode, never the file itself.
    let top = 16_000_000
    var transcodeFill = 0.8
    // The engines.
    let engine: Engine
    var readahead: Double { engine == .av ? 40 : 20 }
    let resumeAt = 3.0
    let serverStart = 3.0
    let segment = 6.0
    /// How long a climb's stream is waited for (`AVEngine.handoverLimit`).
    let climbLimit = 30.0

    let policy = AdaptiveQuality()
    let estimator = ThroughputEstimator()
    private var now = Date(timeIntervalSinceReferenceDate: 0)
    private var rng: SplitMix

    let line: (Int) -> Double
    let checks: Bool
    /// Seconds to log second by second, for working out a run.
    var trace: Range<Int>?

    // The player's state.
    private(set) var bitrate: Int?
    private var position = 0.0
    private var buffer = 0.0
    private var buffering = false
    private var stalledFor = 0.0
    private var stallCounted = false
    private var opening: (rung: Int?, ready: Double, downloaded: Double, handOver: Bool, first: Bool)?
    private var openingAfterDrop = false
    private var openingFor = 0.0
    private var checkWaitingSince: Int?
    private var checkDue: (at: Int, from: Int, afterNetworkChange: Bool)?
    private var lastUpAt: Int?

    private(set) var report = Report()

    init(engine: Engine, checks: Bool, seed: UInt64, line: @escaping (Int) -> Double) {
        self.engine = engine
        self.checks = checks
        self.line = line
        rng = SplitMix(seed: seed)
        policy.clock = { [unowned self] in now }
        estimator.clock = { [unowned self] in now }
    }

    private func noise(_ spread: Double) -> Double { 1 + (rng.unit() * 2 - 1) * spread }

    /// What the stream playing takes off the line.
    private func consumption(_ rung: Int?) -> Double {
        guard let rung, Quality.rungIndex(rung) > untouched else { return fileBitrate }
        return Double(rung) * transcodeFill
    }

    /// The player's `neededBitrate`: the playlist's declared rate for a
    /// transcode, the file's own for the original.
    private func needed(_ rung: Int?) -> Double {
        guard let rung, Quality.rungIndex(rung) > untouched else { return fileBitrate }
        return Double(rung)
    }

    /// Run for `seconds`, opening the way Auto does with the speed check on
    /// (a check, then the rung that fits), or at `start` when given.
    func run(_ name: String, seconds: Int, start: Int?? = nil) -> Report {
        report = Report(name: name)
        var source = MediaSource()
        source.Bitrate = Int(fileBitrate)
        let fit = checks ? Quality.fitting(line(0), source: source) : nil
        let opening: Int? = start ?? fit.map { Quality.rungIndex($0) > Quality.rungIndex(top) ? $0 : top } ?? top
        bitrate = opening
        policy.begin(inherited: false, ceiling: top, powerCap: nil, untouched: untouched, top: top, checks: checks)
        open(opening, handOver: false, at: 0)

        var lineTotal = 0.0
        var playedTotal = 0.0
        for t in 0..<seconds {
            now = Date(timeIntervalSinceReferenceDate: TimeInterval(t + 1))
            let rate = max(line(t), 1)
            lineTotal += rate
            tick(t, rate: rate)
            let label = Quality.choices[Quality.rungIndex(bitrate)].short
            report.timeAt[label, default: 0] += 1
            if !buffering { playedTotal += consumption(bitrate) }
        }
        report.seconds = seconds
        report.lineMbps = lineTotal / Double(seconds) / 1e6
        report.meanMbps = playedTotal / Double(max(seconds - report.stalledSeconds, 1)) / 1e6
        return report
    }

    private func open(_ rung: Int?, handOver: Bool, at t: Int) {
        opening = (rung, Double(t) + serverStart, 0, handOver, t == 0)
        openingFor = 0
        if !handOver {
            buffer = 0
            buffering = true
        }
    }

    private func tick(_ t: Int, rate: Double) {
        var budget = rate // bits this second
        var fetched = false

        // A stream being opened takes the line first.
        if var next = opening {
            openingFor += 1
            if next.handOver, !openingAfterDrop, openingFor >= climbLimit {
                opening = nil
                report.failedClimbs += 1
                report.log.append("\(t)s climb to \(label(next.rung)) given up")
                policy.noteClimbFailed(currentBitrate: bitrate)
                return
            }
            if Double(t) >= next.ready {
                let size = segment * consumption(next.rung)
                let take = min(budget, size - next.downloaded)
                next.downloaded += take
                budget -= take
                fetched = take > 0
                if next.downloaded >= size {
                    // First frame of the new stream.
                    opening = nil
                    bitrate = next.rung
                    buffer = segment
                    if buffering { endStall() }
                    buffering = false
                    // A switch of the policy's own: the player passes the
                    // rung it opened as the one asked for. The title's own
                    // opening began at the start.
                    if !next.first {
                        policy.begin(inherited: true, ceiling: next.rung, powerCap: nil, untouched: untouched,
                                     top: top, checks: checks)
                    }
                    policy.noteOpened()
                } else {
                    opening = next
                }
            } else {
                opening = next
            }
            if opening != nil {
                if next.handOver, !buffering {
                    // The old picture plays on from what it has.
                    play(t)
                } else {
                    report.stalledSeconds += 1
                }
                if openingAfterDrop, Int(openingFor) % 2 == 0, policy.noteSlowOpening(for: openingFor) {
                    adapt(t)
                }
                if engine == .av, fetched { estimator.add(rate * noise(0.2)) }
                return
            }
        }

        // Fill the read-ahead.
        let want = readahead - buffer
        if want > 0 {
            let seconds = min(want, budget / consumption(bitrate))
            buffer += seconds
            fetched = seconds > 0.01
        }
        let reads: Bool = {
            guard fetched else { return false }
            switch engine {
            case .av: return true
            case .mpv: return buffer < readahead * 0.75
            }
        }()
        if reads { estimator.add(rate * noise(0.2)) }

        play(t)

        // The stall watch.
        if buffering {
            stalledFor += 1
            if stallCounted, policy.noteStillStalled(for: stalledFor) { adapt(t) }
        }

        if let trace, trace.contains(t) {
            report.log.append("\(t)s · line \(String(format: "%.1f", rate / 1e6)) est \(estimator.estimate.map { String(format: "%.1f", $0 / 1e6) } ?? "–") buffer \(String(format: "%.1f", buffer))\(buffering ? " stalled" : "")")
        }
        // onPositionTick.
        policy.sample(position: position, buffered: position + buffer, paused: false,
                      buffering: buffering, droppedFrames: 0,
                      throughput: estimator.estimate, needed: needed(bitrate))
        adapt(t)
        maybeCheck(t, fetching: buffer < readahead - 0.5)
        finishCheck(t)
    }

    private func play(_ t: Int) {
        if buffering {
            report.stalledSeconds += 1
            if buffer >= resumeAt { endStall() }
            return
        }
        if buffer >= 1 {
            buffer -= 1
            position += 1
        } else {
            position += buffer
            buffer = 0
            buffering = true
            stalledFor = 0
            report.stalls += 1
            report.log.append("\(t)s stall at \(label(bitrate))")
            if opening == nil {
                stallCounted = true
                policy.noteStall()
                adapt(t)
            }
        }
    }

    private func endStall() {
        buffering = false
        stalledFor = 0
        if stallCounted { policy.noteStallEnded() }
        stallCounted = false
    }

    private func label(_ rung: Int?) -> String { Quality.choices[Quality.rungIndex(rung)].short }

    /// `maybeAdapt`.
    private func adapt(_ t: Int) {
        guard opening == nil,
              let decision = policy.decide(currentBitrate: bitrate, measured: estimator.estimate),
              decision.bitrate != bitrate else { return }
        let handOver = !buffering
        if decision.isDrop {
            report.downs += 1
            if let up = lastUpAt, t - up < 120 { report.flaps += 1 }
        } else {
            report.ups += 1
            lastUpAt = t
        }
        report.log.append("\(t)s \(decision.isDrop ? "down" : "up") \(label(bitrate)) → \(label(decision.bitrate))"
            + " (\(decision.reason); line \(Int(line(t) / 1e6)) Mbps, est \(estimator.estimate.map { String(Int($0 / 1e6)) } ?? "–"), buffer \(Int(buffer)) s)")
        openingAfterDrop = decision.isDrop
        open(decision.bitrate, handOver: handOver, at: t)
    }

    /// `maybeCheckSpeed`.
    private func maybeCheck(_ t: Int, fetching: Bool) {
        guard opening == nil, checkDue == nil, policy.wantsSpeedCheck(currentBitrate: bitrate) else {
            checkWaitingSince = nil
            return
        }
        if estimator.isFresh(within: 120), let estimate = estimator.estimate,
           case let free = estimator.climbable(estimate),
           policy.noteCheck(free, currentBitrate: bitrate, free: true) {
            report.log.append("\(t)s free reading \(Int(free / 1e6)) Mbps has room")
            checkWaitingSince = nil
            adapt(t)
            return
        }
        let waiting = checkWaitingSince ?? t
        checkWaitingSince = waiting
        guard !fetching || t - waiting >= 20 else { return }
        checkWaitingSince = nil
        checkDue = (t + 2, t, false)
    }

    /// `runSpeedCheck`'s answer.
    private func finishCheck(_ t: Int) {
        guard let due = checkDue, t >= due.at else { return }
        checkDue = nil
        report.checks += 1
        let measured = (due.from..<due.at).map(line).reduce(0, +) / Double(due.at - due.from) * noise(0.1)
        estimator.addCheck(measured)
        guard opening == nil else { return }
        let figure = due.afterNetworkChange ? measured : estimator.climbable(measured)
        let moved = policy.noteCheck(figure, currentBitrate: bitrate, afterNetworkChange: due.afterNetworkChange, measured: measured)
        report.log.append("\(t)s check \(Int(measured / 1e6)) Mbps at \(label(bitrate)): \(moved ? "moving" : "staying")")
        if moved { adapt(t) }
    }
}

// MARK: - Lines

/// A seeded generator, so every run of a scenario is the same run.
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

enum Lines {
    /// A line that breathes around `center`: a slow swell of ±`swing`
    /// (a fraction) every `period` seconds, and second-to-second jitter of
    /// ±`jitter` on top.
    static func wobble(center: Double, swing: Double, period: Double, jitter: Double, seed: UInt64) -> (Int) -> Double {
        var rng = SplitMix(seed: seed)
        let shake = (0..<7200).map { _ in 1 + (rng.unit() * 2 - 1) * jitter }
        return { t in center * (1 + swing * sin(Double(t) / period * 2 * .pi)) * shake[t % shake.count] }
    }

    /// A line that jumps between `levels`, holding each for 10 to `longest`
    /// seconds — mobile data on the move.
    static func lurches(levels: [Double], longest: Int, seed: UInt64) -> (Int) -> Double {
        var rng = SplitMix(seed: seed)
        var steps: [Double] = []
        while steps.count < 7200 {
            let level = levels[Int(rng.next() % UInt64(levels.count))]
            let hold = 10 + Int(rng.next() % UInt64(max(longest - 9, 1)))
            steps += Array(repeating: level, count: hold)
        }
        return { t in steps[min(t, steps.count - 1)] }
    }

    /// A random walk in log space around `center`, reverting to it, with
    /// moves of up to ±`step` a second: a line that drifts anywhere from a
    /// fifth of `center` to five times it.
    static func drift(center: Double, step: Double, seed: UInt64) -> (Int) -> Double {
        var rng = SplitMix(seed: seed)
        var level = log(center)
        let home = log(center)
        let values = (0..<7200).map { _ -> Double in
            level += (rng.unit() * 2 - 1) * step + (home - level) * 0.01
            level = min(max(level, home - log(5)), home + log(5))
            return exp(level)
        }
        return { t in values[min(t, values.count - 1)] }
    }

    /// A good line with a short hole every `every` seconds.
    static func holes(base: Double, hole: Double, lasting: Int, every: Int) -> (Int) -> Double {
        { t in t % every >= every - lasting ? hole : base }
    }
}
