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
//  - An opening Auto judges (`AdaptiveQuality.judgesOpening`, with the
//    speed check off): the player's watch looks every two seconds at what
//    arrived since its last look, the bytes over the clock ±20%, nothing
//    while the server is still starting the encode, and the 25-second
//    limit on a slow opening holds as it does after a step down. Both
//    engines are given the reading: mpv's cache is empty, so by the rule
//    above it reads. (A real mpv answers only once it has the playlist
//    open; how long it then goes without a picture is not modelled.)
//  - An engine that shows its first frame early (`firstFrameAfter`): mpv
//    with one short segment in, which then stalls on a line that can't
//    carry the stream. The player's stall watch looks every two seconds at
//    what arrived, as the opening's watch does
//    (`AdaptiveQuality.noteEarlyStallReading`).
//  - AVPlayer a segment at a time (`wholeSegments`): the read-ahead grows
//    and the line is read only as each 6 s segment comes whole, and the
//    next is asked for once there is room for it. In between only the byte
//    count moves, which the player looks at every two seconds of a stall
//    and of an opening after a step down (`AdaptiveQuality.noteWaitReading`).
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
        /// Each stream as its first frame showed: the second, and its rung.
        var shown: [(at: Int, bitrate: Int?)] = []
        /// The seconds that had no moving picture, in order.
        var darkSeconds: [Int] = []

        /// Seconds without a moving picture before `second`.
        func darkSeconds(before second: Int) -> Int { darkSeconds.filter { $0 < second }.count }

        var switches: Int { ups + downs }

        /// How long after `second` the picture was next at `bitrate`, counted
        /// from the first frame of the stream that brought it there. Nil
        /// when it never was again.
        func secondsUntil(_ bitrate: Int, after second: Int) -> Int? {
            shown.first { $0.at >= second && $0.bitrate == bitrate }.map { $0.at - second }
        }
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
    lazy var readahead: Double = engine == .av ? 40 : 20
    /// See the top of the file.
    var wholeSegments = false
    private var inFlight: (bits: Double, seconds: Double)?
    let resumeAt = 3.0
    let serverStart = 3.0
    let segment = 6.0
    /// How much of a stream must be in before its first frame shows:
    /// a whole segment, or less for an engine that shows one early.
    var firstFrameAfter = 6.0
    /// Whether the engine says what is arriving for a stream with no picture
    /// yet. Off, it is an mpv still opening its playlist: nothing to read,
    /// and only the limit on a slow opening to go by.
    var readsWhileOpening = true
    /// Whether a stall, and an opening after a step down, are looked at.
    /// Off, it is the player as it was up to 2026-12-24.
    var looksAtWaits = true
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
    /// Bits that arrived for the stream being opened since the watch last
    /// looked (`PlaybackEngine.takeOpeningReading`).
    private var arrivedSinceLook = 0.0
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
        // Auto's own opening, as the player marks it: not a rung somebody
        // picked, so it is watched from the off. Where a test names the
        // rung, it is the one carried from the title before.
        // With no check to fit it to the line, the opening is judged.
        policy.begin(inherited: false, ceiling: top, powerCap: nil, untouched: untouched, top: top, checks: checks,
                     chosen: false, judged: !checks)
        open(opening, handOver: false, at: 0)

        var lineTotal = 0.0
        var playedTotal = 0.0
        var dark: [Int] = []
        for t in 0..<seconds {
            now = Date(timeIntervalSinceReferenceDate: TimeInterval(t + 1))
            let rate = max(line(t), 1)
            lineTotal += rate
            let stalledBefore = report.stalledSeconds
            tick(t, rate: rate)
            if report.stalledSeconds > stalledBefore { dark.append(t) }
            let label = Quality.choices[Quality.rungIndex(bitrate)].short
            report.timeAt[label, default: 0] += 1
            if !buffering { playedTotal += consumption(bitrate) }
        }
        report.seconds = seconds
        report.darkSeconds = dark
        report.lineMbps = lineTotal / Double(seconds) / 1e6
        report.meanMbps = playedTotal / Double(max(seconds - report.stalledSeconds, 1)) / 1e6
        return report
    }

    private func open(_ rung: Int?, handOver: Bool, at t: Int) {
        opening = (rung, Double(t) + serverStart, 0, handOver, t == 0)
        openingFor = 0
        inFlight = nil
        arrivedSinceLook = 0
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
                let size = firstFrameAfter * consumption(next.rung)
                let take = min(budget, size - next.downloaded)
                next.downloaded += take
                arrivedSinceLook += take
                budget -= take
                fetched = take > 0
                if next.downloaded >= size {
                    // First frame of the new stream.
                    opening = nil
                    bitrate = next.rung
                    report.shown.append((t, next.rung))
                    buffer = firstFrameAfter
                    if buffering { endStall() }
                    buffering = false
                    // A switch of the policy's own: the player passes the
                    // rung it opened as the one asked for. The title's own
                    // opening began at the start, and a stream reopened
                    // while it was still opening as it was asked for.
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
                // `watchProgress`, every two seconds of an opening.
                // Only of a stream being cut to: handed over, the player is
                // not opening, it is playing the old one.
                if !next.handOver, Int(openingFor) % 2 == 0, openingAfterDrop || policy.judgesOpening {
                    var asked = false
                    if !policy.judgesOpening {
                        lookAtWait(needed(next.rung))
                        arrivedSinceLook = 0
                    }
                    if policy.judgesOpening {
                        // The look before this one marked where the count stood.
                        let arriving = readsWhileOpening && openingFor >= 4 && arrivedSinceLook > 0
                            ? arrivedSinceLook / 2 * noise(0.2) : nil
                        arrivedSinceLook = 0
                        asked = policy.noteOpeningReading(arriving, for: openingFor, needed: needed(next.rung))
                    }
                    if asked || policy.noteSlowOpening(for: openingFor) { adapt(t, reopening: true) }
                }
                if engine == .av, fetched, !wholeSegments { estimator.add(rate * noise(0.2)) }
                return
            }
            if wholeSegments { estimator.add(rate * noise(0.2), over: firstFrameAfter * consumption(bitrate) / rate) }
        }

        // Fill the read-ahead.
        let want = readahead - buffer
        if wholeSegments {
            fetchSegment(rate: budget)
        } else if want > 0 {
            let seconds = min(want, budget / consumption(bitrate))
            buffer += seconds
            arrivedSinceLook += seconds * consumption(bitrate)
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
            if stallCounted {
                // The stall watch's look at a judged opening that stalled
                // just after its first frame, every two seconds.
                var asked = false
                if !policy.judgesEarlyStall, engine == .av, Int(stalledFor) % 2 == 0 {
                    lookAtWait(needed(bitrate))
                    arrivedSinceLook = 0
                }
                if policy.judgesEarlyStall, Int(stalledFor) % 2 == 0 {
                    let arriving = readsWhileOpening && arrivedSinceLook > 0 ? arrivedSinceLook / 2 * noise(0.2) : nil
                    arrivedSinceLook = 0
                    asked = policy.noteEarlyStallReading(arriving, for: stalledFor, needed: needed(bitrate))
                }
                if asked || policy.noteStillStalled(for: stalledFor) { adapt(t) }
            }
        }

        if let trace, trace.contains(t) {
            report.log.append("\(t)s · line \(String(format: "%.1f", rate / 1e6)) est \(estimator.estimate.map { String(format: "%.1f", $0 / 1e6) } ?? "–") buffer \(String(format: "%.1f", buffer))\(buffering ? " stalled" : "")")
        }
        // onPositionTick.
        policy.sample(position: position, buffered: position + buffer, paused: false,
                      buffering: buffering, droppedFrames: 0,
                      throughput: estimator.estimate, needed: needed(bitrate),
                      throughputIsFresh: estimator.isFresh(within: 45))
        adapt(t)
        maybeCheck(t, fetching: buffer < readahead - 0.5)
        finishCheck(t)
    }

    /// The player's look at a wait (`PlayerModel.lookAtWait`).
    private func lookAtWait(_ needed: Double) {
        guard engine == .av, looksAtWaits else { return }
        // Under 16 KB is nothing arriving, as `AVEngine.arrivalRate` has it.
        let some = arrivedSinceLook >= 16 * 1024 * 8
        policy.noteWaitReading(some ? arrivedSinceLook / 2 * noise(0.1) : nil, needed: needed)
    }

    /// A second of the segment on its way, where the read-ahead grows by
    /// whole ones, and the line's reading once it is in.
    private func fetchSegment(rate: Double) {
        if inFlight == nil, buffer <= readahead { inFlight = (0, 0) }
        guard var part = inFlight else { return }
        let size = segment * consumption(bitrate)
        let take = min(rate, size - part.bits)
        part.bits += take
        part.seconds += take / rate
        arrivedSinceLook += take
        guard part.bits >= size else { inFlight = part; return }
        inFlight = nil
        buffer += segment
        estimator.add(size / part.seconds * noise(0.1), over: part.seconds)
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
                // The watch's first look marks where the count stands.
                arrivedSinceLook = 0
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

    /// `maybeAdapt`. `reopening` is a move asked for while the stream is
    /// still opening: it is the rung being opened that is given up, and
    /// with no picture playing the new one is a cut.
    private func adapt(_ t: Int, reopening: Bool = false) {
        guard opening == nil || reopening else { return }
        if reopening, let next = opening { bitrate = next.rung }
        guard let decision = policy.decide(currentBitrate: bitrate, measured: estimator.estimate),
              decision.bitrate != bitrate else { return }
        let handOver = !buffering && !reopening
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
        if reopening {
            // The player tells the policy of a stream as it is loaded
            // (`play`); the simulator otherwise does at its first frame.
            policy.begin(inherited: true, ceiling: decision.bitrate, powerCap: nil, untouched: untouched,
                         top: top, checks: checks)
            opening?.first = true
        }
    }

    /// `maybeCheckSpeed`.
    private func maybeCheck(_ t: Int, fetching: Bool) {
        guard opening == nil, checkDue == nil, policy.wantsSpeedCheck(currentBitrate: bitrate) else {
            checkWaitingSince = nil
            return
        }
        if estimator.isFresh(within: 120), let estimate = estimator.estimate,
           case let free = estimator.climbable(estimate, troubledAt: policy.troubledAt),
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
        let figure = due.afterNetworkChange ? measured : estimator.climbable(measured, troubledAt: policy.troubledAt)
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
