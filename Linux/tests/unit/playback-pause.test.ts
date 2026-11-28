// src/playback.ts: coming back from a long pause. Jellyfin stops an encode
// about a minute after its last progress report, and the backend's paused
// reports stop while the machine sleeps, so play reopens the stream at the
// paused position after a sleep or a pause of ten minutes or more.
import { afterEach, describe, expect, it, vi } from "vitest";
import { boot, mockServer, movie, plays, settle, status, teardown } from "../helpers/playback";

const LONGEST_PLAIN_RESUME = 10 * 60_000;

afterEach(teardown);

describe("the reopen rule", () => {
  it("reopens after ten minutes or a sleep, and not before", async () => {
    const { pb } = await boot();
    expect(pb.shouldReopenAfterPause(LONGEST_PLAIN_RESUME - 1, false)).toBe(false);
    expect(pb.shouldReopenAfterPause(LONGEST_PLAIN_RESUME, false)).toBe(true);
    expect(pb.shouldReopenAfterPause(5_000, true)).toBe(true);
    expect(pb.LONGEST_PLAIN_RESUME).toBe(LONGEST_PLAIN_RESUME);
    // A sleep is a gap longer than an encode outlives its last report.
    expect(pb.SLEEP_GAP).toBeGreaterThanOrEqual(45_000);
  });
});

describe("play after a pause", () => {
  async function pausedAt(seconds: number) {
    const booted = await boot();
    mockServer();
    await booted.pb.playItem(movie("m1"));
    await settle();
    status({ position: seconds, duration: 6000, paused: false });
    status({ position: seconds, duration: 6000, paused: true });
    return booted;
  }

  it("a short pause carries on in place", async () => {
    await pausedAt(300);
    await vi.advanceTimersByTimeAsync(60_000);
    status({ position: 300, duration: 6000, paused: false });
    await settle();
    expect(plays()).toHaveLength(1);
  });

  it("a ten-minute pause reopens at the paused position", async () => {
    await pausedAt(300);
    await vi.advanceTimersByTimeAsync(LONGEST_PLAIN_RESUME);
    status({ position: 300, duration: 6000, paused: false });
    await settle();
    expect(plays()).toHaveLength(2);
    expect(plays()[1].ctx.item_id).toBe("m1");
    expect(JSON.stringify(plays()[1])).toContain("300");
  });

  it("a pause the machine slept through reopens, however short", async () => {
    await pausedAt(300);
    // The clock jumps with no heartbeat in between: the machine was asleep.
    vi.setSystemTime(Date.now() + 2 * 60_000);
    await vi.advanceTimersByTimeAsync(5_000);
    status({ position: 300, duration: 6000, paused: false });
    await settle();
    expect(plays()).toHaveLength(2);
  });
});
