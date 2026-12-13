/**
 * What the connection carries, as the stream itself shows it. The Apple app's
 * `ThroughputEstimator`, figures and all.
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
 *  settles for `SPARSE_NEEDED`. */
const RECENT_SPAN = 90_000;
const LOW_SHARE = 0.35;
const RECENT_NEEDED = 8;
const SPARSE_SPAN = 900_000;
const SPARSE_NEEDED = 3;

export class ThroughputEstimator {
  private fast: number | null = null;
  private slow: number | null = null;
  private readings = 0;
  private recent: Array<{ at: number; bps: number }> = [];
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

  private remember(bps: number, now: number): void {
    this.recent.push({ at: now, bps });
    this.recent = this.recent.filter((r) => now - r.at <= SPARSE_SPAN);
  }

  /** `bps`, held to the low end of the recent readings when there are enough
   *  of them: the figure to size a climb by. */
  climbable(bps: number): number {
    const now = this.clock();
    const within = (span: number) =>
      this.recent.filter((r) => now - r.at <= span).map((r) => r.bps).sort((a, b) => a - b);
    let values = within(RECENT_SPAN);
    if (values.length < RECENT_NEEDED) values = within(SPARSE_SPAN);
    const needed = values.length >= RECENT_NEEDED ? RECENT_NEEDED : SPARSE_NEEDED;
    if (values.length < needed) return bps;
    const low = values[Math.floor((values.length - 1) * LOW_SHARE)];
    return Math.min(bps, low);
  }

  /** A speed check's answer: measured on purpose, so it replaces what the
   *  averages had rather than being one more voice in them. */
  addCheck(bps: number): void {
    if (!(bps > 0) || !Number.isFinite(bps)) return;
    this.fast = bps;
    this.slow = bps;
    this.readings = Math.max(this.readings, READINGS_NEEDED);
    this.lastReadingAt = this.clock();
    this.remember(bps, this.clock());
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
