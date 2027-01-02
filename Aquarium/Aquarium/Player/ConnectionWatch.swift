//  Whether the connection looks too slow for the original file, for the
//  warning shown while it plays with Auto off (2026-12-31).
//
//  Auto asks the same question of a stream it chose, and answers by stepping
//  down. Here the viewer picked the original, so nothing is moved: the answer
//  is a small badge. The judging is Auto's own, by a copy of its policy
//  (`AdaptiveQuality`) whose every "step down" is read as "too slow": stalls,
//  a read-ahead running dry, an opening with too little arriving. Frames
//  dropped and a hot device are left out: they say nothing of the line.
//
//  Two things are asked beside it, by the share of the line a stream may
//  take (`SpeedCheck.headroom`): what a speed check measured, and what the
//  stream's own readings show when they stay short. The readings are kept
//  apart from the player's (`ThroughputEstimator`), which may still hold a
//  transcode's, read at the pace of the server's encoder.
//
//  Said once: again only after the line has been seen to recover.

import Foundation

@MainActor
final class ConnectionWatch {
    /// How long the stream's own readings must stay short before they count.
    static let shortFor: TimeInterval = 10
    /// How long the stream must run clean before the line has recovered.
    static let recoveredAfter: TimeInterval = 60
    /// Read-ahead that counts as comfortable, as for Auto.
    static let healthyRunway: Double = 12

    private let policy = AdaptiveQuality()
    private let line = ThroughputEstimator()
    private(set) var isWatching = false
    /// Said already, and the line not seen to recover since.
    private(set) var warned = false
    private var shortSince: Date?
    private var clearSince: Date?

    /// The time, for tests to move along.
    var clock: () -> Date = { Date() } {
        didSet {
            policy.clock = clock
            line.clock = clock
        }
    }

    /// A stream of the original begins. `opening` is whether its picture is
    /// still to come: an opening is judged like one of Auto's.
    func begin(opening: Bool, handOverRunway: TimeInterval = AdaptiveQuality.handOverRunwayAV) {
        end()
        isWatching = true
        policy.handOverRunway = handOverRunway
        // Nothing is reopened here: too little arriving is said at once.
        policy.weighsNewStream = false
        policy.begin(inherited: false, ceiling: nil, powerCap: nil, checks: true, chosen: false, judged: opening)
    }

    func end() {
        isWatching = false
        warned = false
        shortSince = nil
        clearSince = nil
        policy.reset()
        line.reset()
    }

    /// Another network: what was seen of the last one says nothing of it.
    func noteNetworkChanged() {
        guard isWatching else { return }
        warned = false
        shortSince = nil
        clearSince = nil
        line.reset()
    }

    func noteOpened() { policy.noteOpened() }
    func noteSeek() { policy.noteSeek() }
    func noteStallEnded() { policy.noteStallEnded() }
    func addReading(_ bitsPerSecond: Double, over span: TimeInterval?) { line.add(bitsPerSecond, over: span) }

    // Each of these returns whether to warn now.

    /// What a speed check measured.
    func noteMeasured(_ bitsPerSecond: Double, needed: Double?) -> Bool {
        guard isWatching, let needed, needed > 0 else { return false }
        if Self.carries(bitsPerSecond, needed: needed) { return false }
        return warn()
    }

    func noteStall() -> Bool {
        policy.noteStall()
        return verdict()
    }

    /// A stall, or a still picture, `seconds` into it, with what arrived
    /// since the last look.
    func noteStillStalled(for seconds: TimeInterval, arriving: Double?, needed: Double?) -> Bool {
        if policy.judgesEarlyStall { _ = policy.noteEarlyStallReading(arriving, for: seconds, needed: needed) }
        _ = policy.noteStillStalled(for: seconds)
        return verdict()
    }

    /// No picture yet, `seconds` into the opening.
    func noteStillOpening(for seconds: TimeInterval, arriving: Double?, needed: Double?) -> Bool {
        if !policy.noteOpeningReading(arriving, for: seconds, needed: needed) {
            _ = policy.noteSlowOpening(for: seconds)
        }
        return verdict()
    }

    /// The position tick, as `AdaptiveQuality.sample` has it.
    func sample(position: Double, buffered: Double, paused: Bool, buffering: Bool, needed: Double?) -> Bool {
        guard isWatching else { return false }
        policy.sample(position: position, buffered: buffered, paused: paused, buffering: buffering,
                      droppedFrames: nil, throughput: line.estimate, needed: needed,
                      throughputIsFresh: line.isFresh(within: AdaptiveQuality.vetoReadingFresh))
        if verdict() { return true }

        let now = clock()
        let reading = line.estimate
        let short = reading.map { reading in needed.map { !Self.carries(reading, needed: $0) } ?? false } ?? false
        if short, !paused {
            let since = shortSince ?? now
            shortSince = since
            // By the readings' own clock: a burst of them followed by quiet
            // is one look at the line, not ten seconds of it.
            if let last = line.lastReadingAt, last.timeIntervalSince(since) >= Self.shortFor { return warn() }
        } else {
            shortSince = nil
        }

        if warned {
            let clean = !paused && !buffering && !short && (reading != nil || buffered - position >= Self.healthyRunway)
            if !clean {
                clearSince = nil
            } else if let since = clearSince {
                if now.timeIntervalSince(since) >= Self.recoveredAfter {
                    warned = false
                    clearSince = nil
                }
            } else {
                clearSince = now
            }
        }
        return false
    }

    /// Whether a line of `bitsPerSecond` carries a stream that takes
    /// `needed`, with the room Auto leaves.
    static func carries(_ bitsPerSecond: Double, needed: Double) -> Bool {
        needed <= bitsPerSecond * SpeedCheck.headroom
    }

    /// The policy's answer, if it has one.
    private func verdict() -> Bool {
        guard isWatching, policy.decide(currentBitrate: nil)?.isDrop == true else { return false }
        return warn()
    }

    private func warn() -> Bool {
        clearSince = nil
        shortSince = nil
        guard !warned else { return false }
        warned = true
        return true
    }
}
