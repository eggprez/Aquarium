//  What the connection carries, as the stream itself shows it.
//
//  The engines hand in a reading only while they are reading the line flat
//  out — AVPlayer's bytes over its time spent transferring, mpv's cache
//  speed while the cache is filling — because a full buffer reads at the
//  stream's own rate and says nothing about the link. The readings are
//  jumpy, so two averages are kept, a quick one and a slow one, and the
//  lower of them is believed: quick to see a line fall away, slow to trust
//  one that has come back. A speed check, when one runs, replaces both.
//
//  Read for sizing a step down (`AdaptiveQuality.decide`), for the early
//  step down (`AdaptiveQuality.sample`), and as a free answer that can save
//  a speed check before a climb.
//
//  A climb asks a stricter question — not what the line carries now, but
//  what it can be counted on for — so `climbable` holds any figure to the
//  low end of the last minute and a half of readings. On a line that lurched
//  between 2 and 40 Mbps, a check or an average caught at 40 climbed to the
//  original and stalled when the line fell back; the low end remembers the
//  fall.

import Foundation

@MainActor
final class ThroughputEstimator {
    /// Seconds for a reading to count half as much as a fresh one.
    private let fastHalfLife: TimeInterval = 3
    private let slowHalfLife: TimeInterval = 15
    /// A gap longer than this between readings is weighted as this: a
    /// reading after a quiet minute is news, not a minute's worth of it.
    private let longestGap: TimeInterval = 5
    /// Readings before the averages are believed; one burst is not a line.
    private let readingsNeeded = 3
    /// An estimate nobody has added to for this long is history.
    let staleAfter: TimeInterval = 60

    /// How far back `climbable` looks, the share of readings it lets sit
    /// below its answer, and how many it needs before it says anything.
    /// mpv reads the line only while its cache fills, so a settled stream
    /// may have none in the last minute and a half; then it looks back
    /// `sparseSpan`, to the refill after the last switch, and settles for
    /// `sparseNeeded`. That is how long a slow spell holds a climb back.
    /// A speed check's own answers are kept for `checkSpan`: checks come
    /// minutes apart, and on a line that swings it is the last few of
    /// them that say a high one caught the top.
    private let recentSpan: TimeInterval = 90
    private let lowShare = 0.35
    private let recentNeeded = 8
    private let sparseSpan: TimeInterval = 600
    private let checkSpan: TimeInterval = 900
    private let sparseNeeded = 3

    private var fast: Double?
    private var slow: Double?
    private var readings = 0
    private var recent: [(at: Date, bitsPerSecond: Double, checked: Bool)] = []
    private(set) var lastReadingAt: Date?

    /// The time, for tests to move along.
    var clock: () -> Date = { Date() }

    /// One reading of what the line carried, in bits per second.
    func add(_ bitsPerSecond: Double) {
        guard bitsPerSecond > 0, bitsPerSecond.isFinite else { return }
        let now = clock()
        let gap = min(lastReadingAt.map { now.timeIntervalSince($0) } ?? longestGap, longestGap)
        fast = Self.blend(fast, bitsPerSecond, weight: gap, halfLife: fastHalfLife)
        slow = Self.blend(slow, bitsPerSecond, weight: gap, halfLife: slowHalfLife)
        readings += 1
        lastReadingAt = now
        remember(bitsPerSecond, at: now)
    }

    private func remember(_ bitsPerSecond: Double, at now: Date, checked: Bool = false) {
        recent.append((now, bitsPerSecond, checked))
        recent.removeAll { now.timeIntervalSince($0.at) > ($0.checked ? checkSpan : sparseSpan) }
    }

    /// `bitsPerSecond`, held to the low end of the recent readings when
    /// there are enough of them: the figure to size a climb by.
    func climbable(_ bitsPerSecond: Double) -> Double {
        let now = clock()
        func within(_ span: TimeInterval, checks: TimeInterval) -> [Double] {
            recent.filter { now.timeIntervalSince($0.at) <= ($0.checked ? checks : span) }.map(\.bitsPerSecond).sorted()
        }
        var values = within(recentSpan, checks: recentSpan)
        if values.count < recentNeeded { values = within(sparseSpan, checks: checkSpan) }
        guard values.count >= (values.count >= recentNeeded ? recentNeeded : sparseNeeded) else { return bitsPerSecond }
        let low = values[Int(Double(values.count - 1) * lowShare)]
        return min(bitsPerSecond, low)
    }

    /// A speed check's answer: measured on purpose, so it replaces what the
    /// averages had rather than being one more voice in them.
    func addCheck(_ bitsPerSecond: Double) {
        guard bitsPerSecond > 0, bitsPerSecond.isFinite else { return }
        fast = bitsPerSecond
        slow = bitsPerSecond
        readings = max(readings, readingsNeeded)
        lastReadingAt = clock()
        remember(bitsPerSecond, at: clock(), checked: true)
    }

    /// What the line carries, as far as anyone knows: nil until there are
    /// enough readings, and again once they have gone stale.
    var estimate: Double? {
        guard readings >= readingsNeeded, let fast, let slow, let at = lastReadingAt,
              clock().timeIntervalSince(at) < staleAfter else { return nil }
        return min(fast, slow)
    }

    /// Whether the estimate is younger than `seconds`.
    func isFresh(within seconds: TimeInterval) -> Bool {
        guard estimate != nil, let at = lastReadingAt else { return false }
        return clock().timeIntervalSince(at) < seconds
    }

    /// The network moved on, or a new title began: nothing here is about it.
    func reset() {
        fast = nil
        slow = nil
        readings = 0
        recent = []
        lastReadingAt = nil
    }

    private static func blend(_ old: Double?, _ new: Double, weight: TimeInterval, halfLife: TimeInterval) -> Double {
        guard let old else { return new }
        let keep = pow(0.5, weight / halfLife)
        return old * keep + new * (1 - keep)
    }
}
