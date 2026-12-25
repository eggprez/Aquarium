// src/throughput.ts: what the line carries, from mpv's cache readings and
// speed checks. The Apple app's ThroughputEstimatorTests, for the port.
import { describe, expect, it } from "vitest";
import { ThroughputEstimator } from "../../src/throughput";

function estimator(): { e: ThroughputEstimator; advance: (ms: number) => void } {
  let t = 1_000_000;
  const e = new ThroughputEstimator(() => t);
  return { e, advance: (ms) => (t += ms) };
}

describe("ThroughputEstimator", () => {
  it("says nothing until three readings are in", () => {
    const { e, advance } = estimator();
    e.add(10_000_000);
    advance(1000);
    e.add(10_000_000);
    expect(e.estimate).toBeNull();
    advance(1000);
    e.add(10_000_000);
    expect(e.estimate).toBeCloseTo(10_000_000);
  });

  it("ignores readings that aren't one", () => {
    const { e } = estimator();
    for (const v of [0, -5, NaN, Infinity]) e.add(v);
    expect(e.estimate).toBeNull();
  });

  it("is quick to see a line fall away and slow to trust one that comes back", () => {
    const { e, advance } = estimator();
    for (let i = 0; i < 10; i++) {
      e.add(20_000_000);
      advance(1000);
    }
    for (let i = 0; i < 5; i++) {
      e.add(2_000_000);
      advance(1000);
    }
    // Five seconds of a fallen line take the quick average most of the way.
    expect(e.estimate!).toBeLessThan(10_000_000);
    for (let i = 0; i < 3; i++) {
      advance(1000);
      e.add(20_000_000);
    }
    // The slow average holds it under the line's new speed for a while.
    expect(e.estimate!).toBeLessThan(17_000_000);
  });

  it("goes stale after a minute without a reading", () => {
    const { e, advance } = estimator();
    for (let i = 0; i < 3; i++) e.add(8_000_000);
    expect(e.isFresh(10_000)).toBe(true);
    advance(30_000);
    expect(e.isFresh(10_000)).toBe(false);
    expect(e.estimate).not.toBeNull();
    advance(31_000);
    expect(e.estimate).toBeNull();
  });

  it("a speed check replaces the averages and is believed at once", () => {
    const { e } = estimator();
    e.add(50_000_000);
    e.addCheck(6_000_000);
    expect(e.estimate).toBe(6_000_000);
  });

  it("a climb goes by the low end of the recent readings, not their peaks", () => {
    const { e, advance } = estimator();
    // A line lurching between 2 and 40 Mbps.
    for (let i = 0; i < 12; i++) {
      e.add(i % 2 ? 40_000_000 : 2_000_000);
      advance(5000);
    }
    expect(e.climbable(40_000_000)).toBe(2_000_000);
    // Never above the figure asked about.
    expect(e.climbable(1_000_000)).toBe(1_000_000);
  });

  it("with few readings lately it looks back to the last refill, and with none takes the figure", () => {
    const { e, advance } = estimator();
    expect(e.climbable(9_000_000)).toBe(9_000_000);
    e.add(5_000_000);
    e.add(6_000_000);
    e.add(7_000_000);
    advance(600_000);
    expect(e.climbable(30_000_000)).toBe(5_000_000);
    advance(400_000);
    expect(e.climbable(30_000_000)).toBe(30_000_000);
  });

  // The Apple app's figures: readings for ten minutes, checks for fifteen
  // (checks come two to ten minutes apart, so a shorter memory never held
  // enough of them to say anything). Both were five here.
  it("a reading is kept ten minutes and a speed check fifteen", () => {
    const { e, advance } = estimator();
    e.add(5_000_000);
    e.add(6_000_000);
    e.add(7_000_000);
    advance(590_000);
    expect(e.climbable(30_000_000)).toBe(5_000_000);
    advance(20_000);
    expect(e.climbable(30_000_000)).toBe(30_000_000);

    const checks = estimator();
    checks.e.addCheck(5_000_000);
    checks.e.addCheck(6_000_000);
    checks.e.addCheck(7_000_000);
    checks.advance(890_000);
    expect(checks.e.climbable(30_000_000)).toBe(5_000_000);
    checks.advance(20_000);
    expect(checks.e.climbable(30_000_000)).toBe(30_000_000);
  });

  // Two speed checks in a row (2026-12-23): a stream whose cache is full
  // reads nothing, so a dip's slow readings held every check down for minutes.
  const slowSpell = (e: ThroughputEstimator, advance: (ms: number) => void): void => {
    for (let i = 0; i < 5; i++) {
      advance(1000);
      e.add(2_000_000);
    }
    advance(120_000);
  };

  it("two checks in a row that agree outvote older slow readings; one alone does not", () => {
    const { e, advance } = estimator();
    slowSpell(e, advance);
    e.addCheck(50_000_000);
    expect(e.climbable(50_000_000)).toBe(2_000_000);
    advance(140_000);
    e.addCheck(47_000_000);
    expect(e.climbable(47_000_000)).toBe(47_000_000);
    // The lower of the two.
    expect(e.climbable(60_000_000)).toBe(47_000_000);
  });

  it("a stall or a step down between the two cancels it; trouble before the first does not", () => {
    let t = 1_000_000;
    const e = new ThroughputEstimator(() => t);
    slowSpell(e, (ms) => (t += ms));
    e.addCheck(50_000_000);
    const first = t;
    t += 140_000;
    e.addCheck(50_000_000);
    expect(e.climbable(50_000_000, first + 60_000)).toBe(2_000_000);
    expect(e.climbable(50_000_000, first - 60_000)).toBe(50_000_000);
  });

  // Checks in a row, 140 s apart as the policy makes them.
  const checksOf = (mbps: number[]): ThroughputEstimator => {
    const { e, advance } = estimator();
    for (const figure of mbps) {
      advance(140_000);
      e.addCheck(figure * 1_000_000);
    }
    return e;
  };

  it("a pair after checks that disagree among themselves is a crest, not a line that came good", () => {
    // The low end of all six, as before there was a pair rule.
    expect(checksOf([21, 3, 4, 20, 38, 42]).climbable(42_000_000)).toBe(4_000_000);
    // Two slower checks are enough, where they disagree.
    expect(checksOf([3, 12, 40, 41]).climbable(41_000_000)).toBe(12_000_000);
  });

  it("a pair after slow checks that agree is a line that came good", () => {
    expect(checksOf([3, 2.7, 3.2, 50, 48]).climbable(48_000_000)).toBe(48_000_000);
    // One slow check alone has nothing to disagree with, and an earlier check
    // as fast as the pair is not held against it.
    expect(checksOf([45, 3, 50, 50]).climbable(50_000_000)).toBe(50_000_000);
  });

  it("an earlier check that has been forgotten is not held against a pair", () => {
    const { e, advance } = estimator();
    e.addCheck(12_000_000);
    advance(700_000);
    for (const figure of [3, 50, 50]) {
      advance(140_000);
      e.addCheck(figure * 1_000_000);
    }
    expect(e.climbable(50_000_000)).toBe(50_000_000);
  });

  it("two checks that disagree, or too far apart, are not a pair", () => {
    const a = estimator();
    slowSpell(a.e, a.advance);
    a.e.addCheck(41_000_000);
    a.advance(140_000);
    a.e.addCheck(11_000_000);
    expect(a.e.climbable(11_000_000)).toBe(2_000_000);

    const b = estimator();
    slowSpell(b.e, b.advance);
    b.e.addCheck(50_000_000);
    b.advance(400_000);
    b.e.addCheck(50_000_000);
    expect(b.e.climbable(50_000_000)).toBe(2_000_000);
  });

  it("what the stream showed between the two checks still counts, and plenty of fresh readings are the judge as ever", () => {
    const a = estimator();
    slowSpell(a.e, a.advance);
    a.e.addCheck(50_000_000);
    a.advance(30_000);
    a.e.add(6_000_000);
    a.advance(110_000);
    a.e.addCheck(50_000_000);
    expect(a.e.climbable(50_000_000)).toBe(6_000_000);

    const b = estimator();
    b.e.addCheck(50_000_000);
    for (let i = 0; i < 60; i++) {
      b.advance(1000);
      b.e.add(4_000_000);
    }
    b.e.addCheck(50_000_000);
    expect(b.e.climbable(50_000_000)).toBe(4_000_000);
  });

  it("reset forgets everything", () => {
    const { e } = estimator();
    e.addCheck(9_000_000);
    e.reset();
    expect(e.estimate).toBeNull();
    expect(e.climbable(20_000_000)).toBe(20_000_000);
  });
});
