/**
 * What the connection carries, as the stream itself shows it. The Apple app's
 * `ThroughputEstimator`, figures and all
 * (tests/unit/auto-shared-numbers.test.ts holds the figures to Apple's).
 *
 * The backend hands in a reading (`link_bps` on `player-status`) only while
 * mpv's cache is filling flat out, because a full cache reads at the stream's
 * own rate and says nothing about the link. The readings are jumpy, so two
 * averages are kept, a quick one and a slow one, and the lower of them is
 * believed: quick to see a line fall away, slow to trust one that has come
 * back. A speed check, when one runs, replaces both.
 *
 * Read for sizing a step down, for the early step down while the read-ahead
 * drains, and as a free answer that can save a speed check before a climb.
 *
 * A climb asks a stricter question — not what the line carries now, but what
 * it can be counted on for — so `climbable` holds any figure to the low end of
 * the last minute and a half of readings. On a line that lurched between 2
 * and 40 Mbps, a check or an average caught at 40 climbed to the original and
 * stalled when the line fell back; the low end remembers the fall.
 *
 * One thing outvotes that memory: two speed checks in a row. A stream whose
 * cache is full takes no readings, so the slow ones from a dip went on
 * counting for ten minutes while check after check read 50 Mbps. With too few
 * readings of late to go by, and the last two checks a few minutes apart and
 * agreeing, only what has been read since the first of them counts — the
 * checks themselves and anything the stream showed between them — unless the
 * picture stalled or stepped down in that time. One fast check alone is still
 * not believed over slow readings, nor two that disagree.
 *
 * Nor two that agree on a line the checks before them show swinging. A line
 * that came good was slow at one figure and is fast at another: the checks
 * from before the pair that read under it agree with each other (3, 3, then
 * 50, 50). One that swings was read at 21, 3, 4 and 20 before the 38 and 42:
 * where two or more of the earlier, lower checks disagree among themselves the
 * pair has only caught a crest, and the older readings count as ever. (Apple's
 * simulator, mpv engine, 240 half hours of lines that come and go: climbs not
 * held were 14 in 51 before the pair rule, 34 in 105 with it, 25 in 90 with
 * this.)
 */

/** Seconds for a reading to count half as much as a fresh one. */
const FAST_HALF_LIFE = 3;
const SLOW_HALF_LIFE = 15;
/** A gap longer than this between readings is weighted as this: a reading
 *  after a quiet minute is news, not a minute's worth of it. */
const LONGEST_GAP = 5;
/** Readings before the averages are believed; one burst is not a line. */
const READINGS_NEEDED = 3;
/** An estimate nobody has added to for this long is history (ms). */
export const STALE_AFTER = 60_000;

/** How far back `climbable` looks, the share of readings it lets sit below its
 *  answer, and how many it needs. mpv reads the line only while its cache
 *  fills, so a settled stream may have none in the last minute and a half;
 *  then it looks back `SPARSE_SPAN`, to the refill after the last switch, and
 *  settles for `SPARSE_NEEDED`. That is how long a slow spell holds a climb
 *  back where no pair of speed checks says otherwise (`PAIR_SPAN`). A speed
 *  check's own answers are kept for `CHECK_SPAN`: checks come minutes apart,
 *  and on a line that swings it is the last few of them that say a high one
 *  caught the top. */
const RECENT_SPAN = 90_000;
const LOW_SHARE = 0.35;
const RECENT_NEEDED = 8;
const SPARSE_SPAN = 600_000;
const CHECK_SPAN = 900_000;
const SPARSE_NEEDED = 3;
/** The last two checks, both made within this long, are a pair: see
 *  `climbable`. The policy asks again two minutes after a check that found
 *  room and was held down, so the second comes well inside it. */
const PAIR_SPAN = 300_000;
/** And they agree: the lower is at least this share of the higher. A check's
 *  own scatter is a tenth or so; 41 Mbps and then 11 is a line that swings,
 *  and the older readings are what say how low. */
const PAIR_AGREEMENT = 0.7;

export class ThroughputEstimator {
  private fast: number | null = null;
  private slow: number | null = null;
  private readings = 0;
  private recent: Array<{ at: number; bps: number; checked: boolean }> = [];
  lastReadingAt: number | null = null;

  /** The time in ms, for tests to move along. */
  constructor(private clock: () => number = () => Date.now()) {}

  /** One reading of what the line carried, in bits per second. */
  add(bps: number): void {
    if (!(bps > 0) || !Number.isFinite(bps)) return;
    const now = this.clock();
    const gap = Math.min(this.lastReadingAt == null ? LONGEST_GAP : (now - this.lastReadingAt) / 1000, LONGEST_GAP);
    this.fast = blend(this.fast, bps, gap, FAST_HALF_LIFE);
    this.slow = blend(this.slow, bps, gap, SLOW_HALF_LIFE);
    this.readings++;
    this.lastReadingAt = now;
    this.remember(bps, now);
  }

  private remember(bps: number, now: number, checked = false): void {
    this.recent.push({ at: now, bps, checked });
    this.recent = this.recent.filter((r) => now - r.at <= (r.checked ? CHECK_SPAN : SPARSE_SPAN));
  }

  /** `bps`, held to the low end of the recent readings when there are enough
   *  of them: the figure to size a climb by.
   *
   *  Where the last minute and a half has too few, and the last two speed
   *  checks are a pair (PAIR_SPAN, PAIR_AGREEMENT), it is held to the lowest of
   *  what has been read since the first of the two, and what came before is
   *  left out. `troubledAt` is when the picture last stalled or stepped down
   *  (adaptive.ts): a pair with that between them is not one, and the older
   *  readings count as ever. Nor is a pair that follows checks which disagree
   *  among themselves (`pairStart`). */
  climbable(bps: number, troubledAt: number | null = null): number {
    const now = this.clock();
    const within = (span: number, checks: number) =>
      this.recent
        .filter((r) => now - r.at <= (r.checked ? checks : span))
        .map((r) => r.bps)
        .sort((a, b) => a - b);
    let values = within(RECENT_SPAN, RECENT_SPAN);
    if (values.length < RECENT_NEEDED) {
      const first = this.pairStart(now, troubledAt);
      // The lowest of them, not the low end: there are too few to let any sit
      // below the answer.
      if (first != null) return Math.min(bps, ...this.recent.filter((r) => r.at >= first).map((r) => r.bps));
      values = within(SPARSE_SPAN, CHECK_SPAN);
    }
    const needed = values.length >= RECENT_NEEDED ? RECENT_NEEDED : SPARSE_NEEDED;
    if (values.length < needed) return bps;
    const low = values[Math.floor((values.length - 1) * LOW_SHARE)];
    return Math.min(bps, low);
  }

  /** When the first of the last two speed checks was made, where the two are
   *  a pair: both inside PAIR_SPAN, agreeing, no trouble since the first, and
   *  the checks before them not those of a line that swings. */
  private pairStart(now: number, troubledAt: number | null): number | null {
    const all = this.recent.filter((r) => r.checked);
    const checks = all.slice(-2);
    if (checks.length < 2) return null;
    const [first, second] = checks;
    if (now - first.at > PAIR_SPAN) return null;
    const lower = Math.min(first.bps, second.bps);
    if (lower < Math.max(first.bps, second.bps) * PAIR_AGREEMENT) return null;
    if (troubledAt != null && troubledAt >= first.at) return null;
    // The earlier checks still remembered (CHECK_SPAN) that read under the
    // pair, by the same measure of agreeing. One, or several that agree, are
    // the slow spell the line came out of; two that disagree are a line seen
    // at three figures or more, and the pair is a crest.
    const slower = all.slice(0, -2).filter((r) => r.bps < lower * PAIR_AGREEMENT).map((r) => r.bps);
    if (slower.length > 0 && Math.min(...slower) < Math.max(...slower) * PAIR_AGREEMENT) return null;
    return first.at;
  }

  /** A speed check's answer: measured on purpose, so it replaces what the
   *  averages had rather than being one more voice in them. */
  addCheck(bps: number): void {
    if (!(bps > 0) || !Number.isFinite(bps)) return;
    this.fast = bps;
    this.slow = bps;
    this.readings = Math.max(this.readings, READINGS_NEEDED);
    this.lastReadingAt = this.clock();
    this.remember(bps, this.clock(), true);
  }

  /** What the line carries, as far as anyone knows: null until there are
   *  enough readings, and again once they have gone stale. */
  get estimate(): number | null {
    if (this.readings < READINGS_NEEDED || this.fast == null || this.slow == null || this.lastReadingAt == null) {
      return null;
    }
    if (this.clock() - this.lastReadingAt >= STALE_AFTER) return null;
    return Math.min(this.fast, this.slow);
  }

  /** Whether the estimate is younger than `ms`. */
  isFresh(ms: number): boolean {
    return this.estimate != null && this.lastReadingAt != null && this.clock() - this.lastReadingAt < ms;
  }

  /** The network moved on, or a new title began: nothing here is about it. */
  reset(): void {
    this.fast = null;
    this.slow = null;
    this.readings = 0;
    this.recent = [];
    this.lastReadingAt = null;
  }
}

function blend(old: number | null, value: number, weight: number, halfLife: number): number {
  if (old == null) return value;
  const keep = Math.pow(0.5, weight / halfLife);
  return old * keep + value * (1 - keep);
}

/** The estimator's figures, in seconds where they are times, for
 *  tests/unit/auto-shared-numbers.test.ts: the same table is pinned in the
 *  Apple app (`AutoSharedNumbersTests`), so neither side is retuned alone. */
export const ESTIMATOR_NUMBERS: Record<string, number[]> = {
  fastHalfLife: [FAST_HALF_LIFE],
  slowHalfLife: [SLOW_HALF_LIFE],
  longestGap: [LONGEST_GAP],
  readingsNeeded: [READINGS_NEEDED],
  staleAfter: [STALE_AFTER / 1000],
  recentSpan: [RECENT_SPAN / 1000],
  lowShare: [LOW_SHARE],
  recentNeeded: [RECENT_NEEDED],
  sparseSpan: [SPARSE_SPAN / 1000],
  checkSpan: [CHECK_SPAN / 1000],
  sparseNeeded: [SPARSE_NEEDED],
  pairSpan: [PAIR_SPAN / 1000],
  pairAgreement: [PAIR_AGREEMENT],
};
