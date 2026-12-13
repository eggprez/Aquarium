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

  it("reset forgets everything", () => {
    const { e } = estimator();
    e.addCheck(9_000_000);
    e.reset();
    expect(e.estimate).toBeNull();
    expect(e.climbable(20_000_000)).toBe(20_000_000);
  });
});
