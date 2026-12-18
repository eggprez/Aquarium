// src/adaptive.ts: the policy that moves a stream down a rung when it stalls,
// drops frames or drains its read-ahead, and back up after a clean stretch
// (checked by a speed test when that is on, blind after five minutes when not).
//
// The player half (src/playback.ts) is replaced by a stand-in whose quality
// state the tests set, and whose switchQuality behaves like the real one: the
// stream restarts at the new rung and announces itself as an inherited start.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { emitEvent, onInvoke } from "../helpers/tauri";

const m = vi.hoisted(() => ({
  q: null as any,
  enabled: true,
  checks: false,
  switchQuality: null as any,
  switchToDownload: null as any,
}));

vi.mock("../../src/playback", async (importOriginal) => {
  const real: any = await importOriginal();
  return {
    ...real,
    getQualityState: () => m.q,
    isAdaptiveEnabled: () => m.enabled,
    speedCheckEnabled: () => m.checks,
    switchQuality: (...a: any[]) => m.switchQuality(...a),
    switchToDownload: (...a: any[]) => m.switchToDownload(...a),
  };
});

const RUNGS = [undefined, 35_000_000, 18_000_000, 10_000_000, 5_000_000, 2_500_000];

const started = (inherited = false, continuation = false): void => {
  document.dispatchEvent(new CustomEvent("aquarium-player-started", { detail: { inherited, continuation } }));
};

let switches: Array<number | undefined>;
let metas: any[];
let toDownload: number;
let pos: number;

beforeEach(async () => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.setSystemTime(10_000_000);
  document.body.innerHTML = '<div id="toasts"></div>';
  m.enabled = true;
  m.checks = false;
  m.q = { current: undefined, isLocal: false, live: false };
  switches = [];
  metas = [];
  toDownload = 0;
  pos = 0;
  m.switchQuality = vi.fn(async (b: number | undefined, meta: any) => {
    switches.push(b);
    metas.push(meta);
    m.q = { ...m.q, current: b };
    started(true);
  });
  m.switchToDownload = vi.fn(async () => {
    toDownload++;
    return false;
  });
});

let registered: Array<(e: Event) => void> = [];
afterEach(() => {
  for (const fn of registered.splice(0)) document.removeEventListener("aquarium-player-started", fn);
});

async function wire(): Promise<void> {
  const spy = vi.spyOn(document, "addEventListener");
  const { registerAdaptiveQuality } = await import("../../src/adaptive");
  await registerAdaptiveQuality();
  for (const c of spy.mock.calls) if (c[0] === "aquarium-player-started") registered.push(c[1] as any);
  spy.mockRestore();
}

/** Start a stream at rung `idx`, as the user (or, with `inherited`, the app) chose it. */
async function start(idx: number, inherited = false): Promise<void> {
  m.q = { ...m.q, current: RUNGS[idx] };
  pos = 0;
  started(inherited);
}

const wait = (ms: number) => vi.advanceTimersByTimeAsync(ms);
const tick = (fields: Record<string, any> = {}): void =>
  emitEvent("player-status", { active: true, position: pos, buffered: pos + 30, paused: false, buffering: false, ...fields });
const stall = (): void => emitEvent("player-stall", {});

/** Play cleanly for `seconds`, one status tick every 10 s. */
async function playFor(seconds: number, fields: Record<string, any> = {}): Promise<void> {
  for (let s = 0; s < seconds; s += 10) {
    await wait(10_000);
    pos += 10;
    tick(fields);
  }
}

const toastTexts = (): string[] => [...document.querySelectorAll("#toasts .toast")].map((t) => t.textContent ?? "");

describe("stalls", () => {
  it("two stalls within a minute move the stream down one rung, quietly and as an inherited start", async () => {
    await wire();
    await start(0);
    await playFor(20);
    stall();
    await wait(30_000);
    stall();
    await wait(0);
    expect(switches).toEqual([35_000_000]);
    expect(metas).toEqual([{ inherited: true, quiet: true }]);
    expect(toastTexts()).toContain("Buffering — switching to 35 Mbps · 4K");
  });

  it("one stall is a blip", async () => {
    await wire();
    await start(0);
    await playFor(20);
    stall();
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("two stalls more than a minute apart do not add up", async () => {
    await wire();
    await start(0);
    await playFor(20);
    stall();
    await wait(61_000);
    stall();
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("buffering while a stream opens is not evidence (15 s start-up grace)", async () => {
    await wire();
    await start(0);
    await wait(5_000);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("after a switch of its own the policy waits 45 s before judging the new stream", async () => {
    await wire();
    await start(3, true);
    await wait(20_000);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([]);
    await wait(30_000);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  it("a quality the user just picked is watched after the start-up grace, without the 45 s cooldown", async () => {
    await wire();
    await start(3, false);
    await wait(16_000);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  it("a single stall that lasts 8 s moves down on its own", async () => {
    await wire();
    await start(1);
    await playFor(20);
    tick({ buffering: true });
    await wait(4_000);
    tick({ buffering: true });
    expect(switches).toEqual([]);
    await wait(4_000);
    tick({ buffering: true });
    await wait(0);
    expect(switches).toEqual([18_000_000]);
  });

  it("a stall that ends before 8 s starts the count again", async () => {
    await wire();
    await start(1);
    await playFor(20);
    tick({ buffering: true });
    await wait(6_000);
    tick({ buffering: false });
    await wait(1_000);
    tick({ buffering: true });
    await wait(6_000);
    tick({ buffering: true });
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("a stall straight after a seek is the seek's doing (12 s grace), whoever seeked", async () => {
    await wire();
    await start(0);
    await playFor(30);
    // Forward: the picture moved 300 s in 1 s of clock.
    await wait(1_000);
    pos += 300;
    tick();
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([]);
    // The picture back 13 s on: the grace runs again from here, so stalls
    // 5 s later (18 s after the seek) are still the seek's.
    await wait(13_000);
    pos += 13;
    tick();
    await wait(5_000);
    pos += 5;
    tick();
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([]);
    // That refill over too, and 13 clean seconds after it, a stall counts.
    await wait(1_000);
    pos += 1;
    tick();
    await wait(13_000);
    pos += 13;
    tick();
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([35_000_000]);
  });

  it("a seek's refill is given 30 s before it counts as a long stall", async () => {
    await wire();
    await start(1);
    await playFor(30);
    await wait(1_000);
    pos += 300;
    tick();
    stall();
    for (let i = 0; i < 25; i++) {
      await wait(1_000);
      tick({ buffering: true });
    }
    await wait(0);
    expect(switches).toEqual([]);
    for (let i = 0; i < 6; i++) {
      await wait(1_000);
      tick({ buffering: true });
    }
    await wait(0);
    expect(switches).toEqual([18_000_000]);
  });

  it("a backward jump also counts as a seek", async () => {
    await wire();
    await start(0);
    await playFor(60);
    await wait(1_000);
    pos -= 40;
    tick();
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("a stalled stream standing still while the clock moves is not a seek (regression: elapsed-time seek detection)", async () => {
    await wire();
    await start(0);
    await playFor(20);
    // Position frozen for 30 s of clock: moved - elapsed is very negative but
    // the picture never went backwards.
    await wait(30_000);
    tick({ buffering: true });
    await wait(1_000);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([35_000_000]);
  });

  it("a stall while its own switch is still in flight is ignored", async () => {
    await wire();
    await start(0);
    await playFor(20);
    let finish!: () => void;
    m.switchQuality = vi.fn(
      (b: number) =>
        new Promise<void>((r) => {
          switches.push(b);
          finish = r;
        })
    );
    stall();
    stall();
    await wait(0);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([35_000_000]);
    finish();
    await wait(0);
  });

  it("says so when the automatic switch fails", async () => {
    await wire();
    await start(0);
    await playFor(20);
    m.switchQuality = vi.fn(async () => {
      throw new Error("server said no");
    });
    stall();
    stall();
    await wait(0);
    expect(toastTexts()).toContain("Couldn't change quality automatically");
  });
});

describe("dropped frames", () => {
  it("120 frames dropped in 20 s move down, with a message about keeping up", async () => {
    await wire();
    await start(2);
    await playFor(20, { dropped_frames: 0 });
    await wait(20_000);
    pos += 20;
    tick({ dropped_frames: 150 });
    await wait(0);
    expect(switches).toEqual([10_000_000]);
    expect(toastTexts()).toContain("Playback can't keep up — switching to 10 Mbps · 1080p");
  });

  it("a handful over a long time is normal", async () => {
    await wire();
    await start(2);
    await playFor(20, { dropped_frames: 0 });
    let frames = 0;
    for (let i = 0; i < 10; i++) {
      frames += 50;
      await playFor(20, { dropped_frames: frames });
    }
    expect(switches).toEqual([]);
  });

  it("frames counted while paused are ignored, and a tick without a count is skipped", async () => {
    await wire();
    await start(2);
    await playFor(20, { dropped_frames: 0 });
    await wait(20_000);
    tick({ dropped_frames: 500, paused: true });
    tick({});
    await wait(0);
    expect(switches).toEqual([]);
  });
});

describe("the bottom rung", () => {
  it("at the lowest rung it says once that the network is the limit, and does nothing else", async () => {
    await wire();
    await start(5);
    await playFor(20);
    stall();
    stall();
    await wait(1_000);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([]);
    expect(toastTexts().filter((t) => t.startsWith("Still struggling"))).toEqual([
      "Still struggling at 2.5 Mbps · 480p — the network or the server is the limit",
    ]);
  });
});

describe("the downloaded copy", () => {
  it("is taken before any lower rung when there is one", async () => {
    await wire();
    m.q = { ...m.q, download: "720p · 4.5 Mbps" };
    m.switchToDownload = vi.fn(async (meta: any) => {
      expect(meta).toEqual({ inherited: true, quiet: true });
      toDownload++;
      return true;
    });
    await start(0);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(toDownload).toBe(1);
    expect(switches).toEqual([]);
    expect(toastTexts()).toContain("Buffering — switching to the downloaded copy");
  });

  it("dropped frames say the same thing their own way", async () => {
    await wire();
    m.q = { ...m.q, download: "Original quality" };
    m.switchToDownload = vi.fn(async () => true);
    await start(0);
    await playFor(20, { dropped_frames: 0 });
    await wait(20_000);
    pos += 20;
    tick({ dropped_frames: 400 });
    await wait(0);
    expect(toastTexts()).toContain("Playback can't keep up — switching to the downloaded copy");
  });

  it("falls through to the ladder when the download has gone, or the switch throws", async () => {
    await wire();
    m.q = { ...m.q, download: "Original quality" };
    await start(0);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(toDownload).toBe(1);
    expect(switches).toEqual([35_000_000]);

    m.switchToDownload = vi.fn(async () => {
      throw new Error("gone");
    });
    await wait(50_000);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([35_000_000, 18_000_000]);
  });
});

describe("Direct Play steps down onto a rung that is actually lighter", () => {
  it("skips transcode rungs at or above the source's own bitrate", async () => {
    await wire();
    m.q = { ...m.q, sourceBitrate: 12_000_000 };
    await start(0);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([10_000_000]);
  });

  it("lands on the lowest rung when every rung is heavier than the source", async () => {
    await wire();
    m.q = { ...m.q, sourceBitrate: 1_000_000 };
    await start(0);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([2_500_000]);
  });

  it("with no source bitrate just takes the next rung", async () => {
    await wire();
    await start(0);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([35_000_000]);
  });
});

describe("climbing back", () => {
  async function droppedOnce(): Promise<void> {
    await wire();
    await start(0);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([35_000_000]);
    pos = 0;
  }

  it("after five clean minutes with a healthy read-ahead it goes back up one rung", async () => {
    await wire();
    await start(1);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([18_000_000]);
    pos = 0;
    await playFor(290);
    expect(switches).toEqual([18_000_000]);
    await playFor(20);
    expect(switches).toEqual([18_000_000, 35_000_000]);
    expect(metas[1]).toEqual({ inherited: true, quiet: true });
    expect(toastTexts()).toContain("Connection looks steady — back to 35 Mbps · 4K");
  });

  // Auto is transcode-only (2026-12-15): the climb from a transcode to the
  // file was the jarring one.
  it("under Auto it never climbs to the original, only to the top transcode", async () => {
    await droppedOnce();
    await playFor(640);
    expect(switches).toEqual([35_000_000]);
  });

  // A heavy file's top carries its own picture (2026-12-16): the climb to it
  // waits for a line that carries the file.
  it("a blind climb to a heavy file's top waits for a line that carries the file", async () => {
    await wire();
    m.q = { ...m.q, sourceBitrate: 40_000_000 };
    await start(2, true);
    await playFor(320, { link_bps: 30_000_000 });
    expect(switches).toEqual([]);
  });

  it("and makes it once the line does", async () => {
    await wire();
    m.q = { ...m.q, sourceBitrate: 40_000_000 };
    await start(2, true);
    await playFor(320, { link_bps: 80_000_000 });
    expect(switches).toEqual([35_000_000]);
  });

  it("the top is the transcode at the file's own rate", async () => {
    await wire();
    m.q = { ...m.q, sourceBitrate: 8_000_000 };
    // On 720p by Auto's own step (a rung picked by hand is a ceiling).
    await start(4, true);
    await playFor(320);
    expect(switches).toEqual([10_000_000]);
    pos = 0;
    await playFor(640);
    expect(switches).toEqual([10_000_000]);
  });

  it("never climbs above the rung the user picked", async () => {
    await wire();
    await start(3);
    await playFor(700);
    expect(switches).toEqual([]);
  });

  it("a thin read-ahead, buffering or a pause is not healthy", async () => {
    await droppedOnce();
    await playFor(400, { buffered: 5 });
    await playFor(400, { paused: true });
    expect(switches).toEqual([35_000_000]);
  });

  it("a rung that stalls within 90 s of climbing to it is held off for 5 minutes, then 10", async () => {
    await wire();
    await start(1);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([18_000_000]);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([18_000_000, 35_000_000]);
    // Stalls again inside the probation, past the 45 s cooldown.
    pos = 0;
    await playFor(50);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([18_000_000, 35_000_000, 18_000_000]);
    // Held for five minutes: the clean stretch that ends inside it doesn't climb.
    pos = 0;
    await playFor(290);
    expect(switches).toEqual([18_000_000, 35_000_000, 18_000_000]);
    // After it, the next clean five minutes climbs again.
    for (let i = 0; i < 40 && switches.length < 4; i++) await playFor(10);
    expect(switches).toEqual([18_000_000, 35_000_000, 18_000_000, 35_000_000]);
    // A second failure is held twice as long.
    pos = 0;
    await playFor(50);
    stall();
    stall();
    await wait(0);
    pos = 0;
    await playFor(590);
    expect(switches.length).toBe(5);
    await playFor(320);
    expect(switches.length).toBe(6);
  });

  it("a stall long after climbing does not lower the ceiling", async () => {
    await wire();
    await start(1);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([18_000_000, 35_000_000]);
    pos = 0;
    await playFor(200);
    stall();
    stall();
    await wait(0);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([18_000_000, 35_000_000, 18_000_000, 35_000_000]);
  });

  it("a failed climb stays put quietly and does not start a probation", async () => {
    await droppedOnce();
    m.switchQuality = vi.fn(async () => {
      throw new Error("nope");
    });
    await playFor(310);
    expect(toastTexts()).not.toContain("Couldn't change quality automatically");
    expect(m.q.current).toBe(35_000_000);
  });

  it("an inherited start never moves the ceiling above what is playing", async () => {
    await wire();
    await start(3);
    // The next episode, inherited, at a better rung than the ceiling: the ceiling stays.
    await start(1, true);
    await playFor(400);
    expect(switches).toEqual([]);
  });
});

describe("when it stays out of the way", () => {
  it.each([
    ["turned off", () => (m.enabled = false)],
    ["nothing playing", () => (m.q = null)],
    ["a downloaded file", () => (m.q = { isLocal: true, live: false })],
    ["live TV", () => (m.q = { live: true, isLocal: false })],
  ])("%s", async (_name, set) => {
    await wire();
    await start(0);
    set();
    await playFor(20, { dropped_frames: 0 });
    stall();
    stall();
    tick({ buffering: true });
    await wait(10_000);
    tick({ buffering: true, dropped_frames: 999 });
    await wait(30_000);
    tick({ dropped_frames: 2000 });
    await wait(0);
    expect(switches).toEqual([]);
    expect(toDownload).toBe(0);
  });

  it("an unknown bitrate reads as the rung it snaps to, not as Direct Play", async () => {
    await wire();
    m.q = { ...m.q, current: 7_777_777 };
    started(false);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  it("the end of playback resets the session's ceiling", async () => {
    await wire();
    await start(3);
    emitEvent("player-status", { active: false });
    // An inherited start after the reset may climb to the top again.
    await start(2, true);
    await wait(50_000);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([35_000_000]);
  });

  it("a start with no quality state counts as the top rung, and Auto's top is a transcode", async () => {
    await wire();
    m.q = null;
    started(false);
    m.q = { current: 35_000_000, isLocal: false, live: false };
    await playFor(320);
    expect(switches).toEqual([]);
  });
});

describe("sizing a step down by the measured line", () => {
  it("a stall steps straight to the rung the line carries, from the stream's own readings", async () => {
    await wire();
    await start(0);
    // mpv's cache filling at about 4 Mbps: 0.7 of it fits the 2.5 Mbps rung.
    for (let i = 0; i < 4; i++) {
      await wait(5_000);
      pos += 5;
      tick({ link_bps: 4_000_000 });
    }
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([2_500_000]);
  });

  it("the opening probe's figure counts too", async () => {
    await wire();
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 9_000_000 } }));
    await start(0);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  it("dropped frames step one rung whatever the line", async () => {
    await wire();
    await start(1);
    for (let i = 0; i < 4; i++) {
      await wait(5_000);
      pos += 5;
      tick({ link_bps: 3_000_000, dropped_frames: 0 });
    }
    await wait(20_000);
    pos += 20;
    tick({ dropped_frames: 500 });
    await wait(0);
    expect(switches).toEqual([18_000_000]);
  });
});

describe("the early step down", () => {
  it("a read-ahead draining towards empty on a line short of the stream steps down before it stalls", async () => {
    await wire();
    await start(3); // 10 Mbps
    let ahead = 30;
    for (let i = 0; i < 6; i++) {
      await wait(5_000);
      pos += 5;
      tick({ link_bps: 6_000_000, buffered: pos + ahead });
    }
    expect(switches).toEqual([]);
    // Falling 3 s a second from 30 s: empty well inside 20 s.
    for (let i = 0; i < 4 && switches.length === 0; i++) {
      await wait(2_000);
      pos += 2;
      ahead -= 6;
      tick({ link_bps: 6_000_000, buffered: pos + ahead });
      await wait(0);
    }
    // Sized by the line: 0.7 of 6 Mbps fits the 2.5 Mbps rung.
    expect(switches).toEqual([2_500_000]);
    expect(toastTexts()).toContain("Connection slowing — switching to 2.5 Mbps · 480p");
  });

  it("a draining read-ahead on a line that carries the stream is left alone", async () => {
    await wire();
    await start(3);
    let ahead = 30;
    for (let i = 0; i < 6; i++) {
      await wait(5_000);
      pos += 5;
      tick({ link_bps: 20_000_000, buffered: pos + ahead });
    }
    for (let i = 0; i < 8; i++) {
      await wait(2_000);
      pos += 2;
      ahead -= 3;
      tick({ link_bps: 20_000_000, buffered: pos + ahead });
    }
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("a read-ahead stuck under 10 s for 20 s on a line without room to refill steps down", async () => {
    await wire();
    await start(3);
    for (let i = 0; i < 4; i++) {
      await wait(5_000);
      pos += 5;
      tick({ link_bps: 11_000_000, buffered: pos + 30 });
    }
    for (let i = 0; i < 6; i++) {
      await wait(5_000);
      pos += 5;
      tick({ link_bps: 11_000_000, buffered: pos + 5 });
      await wait(0);
    }
    expect(switches).toEqual([5_000_000]);
  });
});

describe("the checked climb", () => {
  beforeEach(() => {
    m.checks = true;
  });

  async function droppedTo(idx: number): Promise<void> {
    await wire();
    await start(0);
    await playFor(20);
    m.q = { ...m.q };
    stall();
    stall();
    await wait(0);
    switches = [];
    metas = [];
    m.q = { ...m.q, current: RUNGS[idx] };
    started(true);
    pos = 0;
  }

  it("after 75 clean seconds a speed check says how far to climb", async () => {
    let probes = 0;
    onInvoke("jf_bitrate_test", () => {
      probes++;
      return 30_000_000; // 0.7 of it fits 18 Mbps
    });
    await droppedTo(4);
    await playFor(70, { fetching: false });
    expect(probes).toBe(0);
    await playFor(20, { fetching: false });
    await wait(0);
    expect(probes).toBe(1);
    expect(switches).toEqual([18_000_000]);
  });

  it("a check that finds no room waits two minutes, then four, before asking again", async () => {
    let probes = 0;
    onInvoke("jf_bitrate_test", () => {
      probes++;
      return 6_000_000; // fits 2.5 Mbps: no room above 5
    });
    await droppedTo(4);
    await playFor(90, { fetching: false });
    await wait(0);
    expect(probes).toBe(1);
    await playFor(110, { fetching: false });
    expect(probes).toBe(1);
    await playFor(20, { fetching: false });
    await wait(0);
    expect(probes).toBe(2);
    await playFor(220, { fetching: false });
    expect(probes).toBe(2);
    await playFor(30, { fetching: false });
    await wait(0);
    expect(probes).toBe(3);
    expect(switches).toEqual([]);
  });

  it("the stream's own fresh readings can stand in for a check", async () => {
    let probes = 0;
    onInvoke("jf_bitrate_test", () => {
      probes++;
      return null;
    });
    await droppedTo(4);
    await playFor(90, { fetching: false, link_bps: 40_000_000 });
    await wait(0);
    expect(probes).toBe(0);
    expect(switches.length).toBe(1);
  });

  it("waits for mpv to stop fetching, or 20 s", async () => {
    let probes = 0;
    onInvoke("jf_bitrate_test", () => {
      probes++;
      return 6_000_000;
    });
    await droppedTo(4);
    await playFor(100, { fetching: true });
    expect(probes).toBe(0);
    await playFor(10, { fetching: true });
    await wait(0);
    expect(probes).toBe(1);
  });

  it("a server that doesn't answer the check climbs the old way, blind", async () => {
    onInvoke("jf_bitrate_test", () => {
      throw new Error("offline");
    });
    await droppedTo(4);
    await playFor(320, { fetching: false });
    await wait(0);
    expect(switches).toEqual([10_000_000]);
  });
});

describe("a change of network", () => {
  it("is timed at once, and a line that can't carry the stream steps straight down", async () => {
    m.checks = true;
    onInvoke("jf_bitrate_test", () => 4_000_000);
    await wire();
    await start(1);
    await playFor(30);
    emitEvent("network-changed", { available: true });
    await wait(0);
    await wait(0);
    expect(switches).toEqual([2_500_000]);
    expect(toastTexts()).toContain("Network changed — switching to 2.5 Mbps · 480p");
  });

  it("going offline is not a change to act on", async () => {
    m.checks = true;
    let probes = 0;
    onInvoke("jf_bitrate_test", () => {
      probes++;
      return 4_000_000;
    });
    await wire();
    await start(1);
    await playFor(30);
    emitEvent("network-changed", { available: false });
    await wait(0);
    expect(probes).toBe(0);
  });
});

describe("a step down that can't open", () => {
  it("with no picture 25 s after the policy's own step down, steps again at once", async () => {
    await wire();
    await start(1);
    await playFor(20);
    m.switchQuality = vi.fn(async (b: number | undefined, meta: any) => {
      switches.push(b);
      metas.push(meta);
      m.q = { ...m.q, current: b };
      started(true);
    });
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([18_000_000]);
    // The new stream sits at its opening position.
    for (let i = 0; i < 26; i++) {
      await wait(1_000);
      tick();
    }
    await wait(0);
    expect(switches).toEqual([18_000_000, 10_000_000]);
  });

  it("a stream that shows its picture is left to settle", async () => {
    await wire();
    await start(1);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    pos = 0;
    tick();
    for (let i = 0; i < 30; i++) {
      await wait(1_000);
      pos += 1;
      tick();
    }
    await wait(0);
    expect(switches).toEqual([18_000_000]);
  });
});

describe("a rung picked by hand", () => {
  it("is left alone for 90 s in the player", async () => {
    await wire();
    m.q = { ...m.q, current: RUNGS[1] };
    started(false, true);
    await playFor(60);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([]);
    await playFor(40);
    stall();
    stall();
    await wait(0);
    expect(switches).toEqual([18_000_000]);
  });
});

describe("a move's notice", () => {
  it("is held in the bar until the new stream shows, not flashed", async () => {
    const notes: any[] = [];
    const on = (e: Event) => notes.push((e as CustomEvent).detail);
    document.addEventListener("aquarium-player-note", on);
    await wire();
    await start(1);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    document.removeEventListener("aquarium-player-note", on);
    expect(notes).toEqual([{ text: "Buffering — switching to 18 Mbps · 1440p", hold: "move", up: false, short: "1440p" }]);
  });

  it("the floor message is flashed, not held", async () => {
    const notes: any[] = [];
    const on = (e: Event) => notes.push((e as CustomEvent).detail);
    document.addEventListener("aquarium-player-note", on);
    await wire();
    await start(5);
    await playFor(20);
    stall();
    stall();
    await wait(0);
    document.removeEventListener("aquarium-player-note", on);
    expect(notes).toEqual(["Still struggling at 2.5 Mbps · 480p — the network or the server is the limit"]);
  });
});

describe("a draining read-ahead sizes its step by how fast it fell", () => {
  it("goes by the fall, not by a reading from before it", async () => {
    await wire();
    // Direct Play of a 15.6 Mbps file; mpv last read the line at 12 Mbps.
    m.q = { ...m.q, sourceBitrate: 15_600_000 };
    await start(0);
    // Filling while the stream settles in, so the fall is timed from its top.
    let ahead = 32;
    for (let i = 0; i < 4; i++) {
      await wait(5_000);
      pos += 5;
      ahead += 2;
      tick({ link_bps: 12_000_000, buffered: pos + ahead });
    }
    // Losing three quarters of a second every second: about 3.9 Mbps arriving.
    for (let i = 0; i < 40 && switches.length === 0; i++) {
      await wait(1_000);
      pos += 1;
      ahead -= 0.75;
      tick({ link_bps: 12_000_000, buffered: pos + ahead });
      await wait(0);
    }
    // 12 Mbps alone would have sized it to 5 Mbps.
    expect(switches).toEqual([2_500_000]);
  });
});
