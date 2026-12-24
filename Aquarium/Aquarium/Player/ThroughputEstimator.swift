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
//
//  One thing outvotes that memory: two speed checks in a row. A stream whose
//  buffer is full takes no readings (mpv's, always, at a small rung on a fast
//  line), so the slow ones from a dip went on counting for ten minutes while
//  check after check read 50 Mbps. With too few readings of late to go by,
//  and the last two checks a few minutes apart and agreeing, only what has
//  been read since the first of them counts — the checks themselves and
//  anything the stream showed between them — unless the picture stalled or
//  stepped down in that time. One fast check alone is still not believed
//  over slow readings, nor two that disagree.
//
//  Nor two that agree on a line the checks before them show swinging. A line
//  that came good was slow at one figure and is fast at another: the checks
//  from before the pair that read under it agree with each other (3, 3, then
//  50, 50). One that swings was read at 21, 3, 4 and 20 before the 38 and 42:
//  where two or more of the earlier, lower checks disagree among themselves
//  the pair has only caught a crest, and the older readings count as ever.
//  Without this the pair rule took mpv's climbs that were not held, over 240
//  simulated half hours of lines that come and go, from 14 in 51 to 34 in
//  105; with it, 25 in 90, and a line that came good is back at the top as
//  soon.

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
    /// `sparseNeeded`. That is how long a slow spell holds a climb back
    /// where no pair of speed checks says otherwise (`pairSpan`).
    /// A speed check's own answers are kept for `checkSpan`: checks come
    /// minutes apart, and on a line that swings it is the last few of
    /// them that say a high one caught the top.
    private let recentSpan: TimeInterval = 90
    private let lowShare = 0.35
    private let recentNeeded = 8
    private let sparseSpan: TimeInterval = 600
    private let checkSpan: TimeInterval = 900
    private let sparseNeeded = 3
    /// The last two checks, both made within this long, are a pair: see
    /// `climbable`. The policy asks again two minutes after a check that
    /// found room and was held down (`AdaptiveQuality.noteCheck`), so the
    /// second comes well inside it.
    private let pairSpan: TimeInterval = 300
    /// And they agree: the lower is at least this share of the higher. A
    /// check's own scatter is a tenth or so; 41 Mbps and then 11 is a line
    /// that swings, and the older readings are what say how low.
    private let pairAgreement = 0.7

    /// The figures the Linux app's port shares (`Linux/src/throughput.ts`),
    /// by name, for `AutoSharedNumbersTests` — see
    /// `AdaptiveQuality.sharedNumbers`. Seconds, shares and counts.
    var sharedNumbers: [String: [Double]] {
        [
            "fastHalfLife": [fastHalfLife],
            "slowHalfLife": [slowHalfLife],
            "longestGap": [longestGap],
            "readingsNeeded": [Double(readingsNeeded)],
            "staleAfter": [staleAfter],
            "recentSpan": [recentSpan],
            "lowShare": [lowShare],
            "recentNeeded": [Double(recentNeeded)],
            "sparseSpan": [sparseSpan],
            "checkSpan": [checkSpan],
            "sparseNeeded": [Double(sparseNeeded)],
            "pairSpan": [pairSpan],
            "pairAgreement": [pairAgreement],
        ]
    }

    private var fast: Double?
    private var slow: Double?
    private var readings = 0
    private var recent: [(at: Date, bitsPerSecond: Double, checked: Bool)] = []
    private(set) var lastReadingAt: Date?

    /// The time, for tests to move along.
    var clock: () -> Date = { Date() }

    /// One reading of what the line carried, in bits per second.
    ///
    /// `span` is how long the engine spent moving the bytes the reading is
    /// of, where it knows. AVPlayer's reading comes when a segment is whole:
    /// on a line far under the stream that is one reading in twenty
    /// seconds, and it is twenty seconds' worth of the line, not the five a
    /// reading after a quiet spell is given (`longestGap`). Weighted as
    /// five, the two readings an iPad had 42 seconds after its line fell
    /// from 40 to 4 Mbps left the estimate at 7.9 Mbps, and the step down
    /// went to a 5 Mbps stream the line could not bring in: the picture
    /// stopped for the next step (measured 2026-12-23). Never more than the
    /// time since the last reading, which is all that can have gone by.
    func add(_ bitsPerSecond: Double, over span: TimeInterval? = nil) {
        guard bitsPerSecond > 0, bitsPerSecond.isFinite else { return }
        let now = clock()
        let since = lastReadingAt.map { now.timeIntervalSince($0) }
        var gap = min(since ?? longestGap, longestGap)
        if let span, span.isFinite, let since { gap = max(gap, min(span, since)) }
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
    ///
    /// Where the last minute and a half has too few, and the last two speed
    /// checks are a pair (`pairSpan`, `pairAgreement`), it is held to the
    /// lowest of what has been read since the first of the two, and what
    /// came before is left out. `troubledAt` is when the picture last
    /// stalled or stepped down (`AdaptiveQuality.troubledAt`): a pair with
    /// that between them is not one, and the older readings count as ever.
    /// Nor is a pair that follows checks which disagree among themselves
    /// (`pairStart`).
    func climbable(_ bitsPerSecond: Double, troubledAt: Date? = nil) -> Double {
        let now = clock()
        func within(_ span: TimeInterval, checks: TimeInterval) -> [Double] {
            recent.filter { now.timeIntervalSince($0.at) <= ($0.checked ? checks : span) }.map(\.bitsPerSecond).sorted()
        }
        var values = within(recentSpan, checks: recentSpan)
        var needed = recentNeeded
        if values.count < recentNeeded {
            if let first = pairStart(at: now, troubledAt: troubledAt) {
                // The lowest of them, not the low end: there are too few
                // to let any sit below the answer.
                return min(bitsPerSecond, recent.filter { $0.at >= first }.map(\.bitsPerSecond).min() ?? bitsPerSecond)
            } else {
                values = within(sparseSpan, checks: checkSpan)
                needed = values.count >= recentNeeded ? recentNeeded : sparseNeeded
            }
        }
        guard values.count >= needed else { return bitsPerSecond }
        let low = values[Int(Double(values.count - 1) * lowShare)]
        return min(bitsPerSecond, low)
    }

    /// When the first of the last two speed checks was made, where the two
    /// are a pair: both inside `pairSpan`, agreeing, no trouble since the
    /// first, and the checks before them not those of a line that swings.
    private func pairStart(at now: Date, troubledAt: Date?) -> Date? {
        let checks = recent.filter(\.checked).suffix(2)
        guard checks.count == 2, let first = checks.first, let second = checks.last,
              now.timeIntervalSince(first.at) <= pairSpan,
              case let lower = min(first.bitsPerSecond, second.bitsPerSecond),
              lower >= max(first.bitsPerSecond, second.bitsPerSecond) * pairAgreement
        else { return nil }
        if let troubledAt, troubledAt >= first.at { return nil }
        // The earlier checks still remembered (`checkSpan`) that read under
        // the pair, by the same measure of agreeing. One, or several that
        // agree, are the slow spell the line came out of; two that disagree
        // are a line seen at three figures or more, and the pair is a crest.
        let slower = recent.filter(\.checked).dropLast(2).map(\.bitsPerSecond).filter { $0 < lower * pairAgreement }
        if let lowest = slower.min(), let highest = slower.max(), lowest < highest * pairAgreement { return nil }
        return first.at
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
