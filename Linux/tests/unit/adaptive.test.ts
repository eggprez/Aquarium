// src/adaptive.ts: the policy that moves a stream down a rung when it stalls,
// drops frames or drains its read-ahead, and back up after a clean stretch
// (checked by a speed test when that is on, blind after five minutes when not).
// The rules and numbers are the Apple app's; see auto-shared-numbers.test.ts.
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
  handOver: true,
  switchQuality: null as any,
  switchToDownload: null as any,
  lines: [] as Array<number | null>,
  moves: [] as any[],
  outcome: null as null | ((b: number | undefined, meta: any, move: any) => Promise<string>),
}));

vi.mock("../../src/playback", async (importOriginal) => {
  const real: any = await importOriginal();
  return {
    ...real,
    getQualityState: () => m.q,
    isAdaptiveEnabled: () => m.enabled,
    speedCheckEnabled: () => m.checks,
    handOverEnabled: () => m.handOver,
    switchQuality: (...a: any[]) => m.switchQuality(...a),
    // Auto's moves go through moveQuality; unless a test says how one ended
    // (`m.outcome`), it is made at once, as a cut is.
    moveQuality: async (b: number | undefined, meta: any, move: any) => {
      m.moves.push(move);
      if (m.outcome) return m.outcome(b, meta, move);
      await m.switchQuality(b, meta);
      return "cut";
    },
    switchToDownload: (...a: any[]) => m.switchToDownload(...a),
    noteLine: (bps: number | null) => {
      m.lines.push(bps);
      real.noteLine(bps);
    },
  };
});

// The Apple app's ladder: 0 the original, 1 4K, 2 1440p, 3 and 4 the two
// 1080p rungs, 5 720p, 6 480p.
const RUNGS = [undefined, 36_000_000, 20_000_000, 16_000_000, 10_000_000, 5_000_000, 2_500_000];

/** `extra` is what playItem adds: `auto` for a rung Auto opened at on its own,
 *  `newTitle` for a title that follows another. */
const started = (inherited = false, continuation = false, extra: Record<string, any> = {}): void => {
  document.dispatchEvent(new CustomEvent("aquarium-player-started", { detail: { inherited, continuation, ...extra } }));
};

/** What the player knows of a file: its bitrate, and the picture's size the
 *  top rung goes by (4K from 30 Mbps up, 1080p under, unless given). */
const src = (sourceBitrate: number, width?: number, height?: number) => {
  const big = sourceBitrate >= 30_000_000;
  const w = width ?? (big ? 3840 : 1920);
  const h = height ?? (big ? 2160 : 1080);
  return { sourceBitrate, source: { Bitrate: sourceBitrate, MediaStreams: [{ Type: "Video", Width: w, Height: h }] } };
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
  m.handOver = true;
  m.q = { current: undefined, isLocal: false, live: false };
  switches = [];
  metas = [];
  m.lines = [];
  m.moves = [];
  m.outcome = null;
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

/** Open a title at rung `idx` as Auto opens one itself: a fresh start, nobody's pick. */
async function autoOpen(idx: number): Promise<void> {
  m.q = { ...m.q, current: RUNGS[idx] };
  pos = 0;
  started(false, false, { auto: true });
}

/** The next title, of `sourceBitrate`, carried in at rung `idx` (the next
 *  episode, one from the episode list, the queue). */
async function nextTitle(idx: number, sourceBitrate: number): Promise<void> {
  m.q = { ...m.q, current: RUNGS[idx], ...src(sourceBitrate) };
  pos = 0;
  started(true, true, { newTitle: true });
}

const wait = (ms: number) => vi.advanceTimersByTimeAsync(ms);
const tick = (fields: Record<string, any> = {}): void =>
  emitEvent("player-status", { active: true, position: pos, buffered: pos + 30, paused: false, buffering: false, ...fields });
const stall = (): void => emitEvent("player-stall", {});
/** Two stalls: mpv reporting the same one twice within 5 s is one stall, so
 *  the second comes just after that. */
async function twoStalls(): Promise<void> {
  stall();
  await wait(5_100);
  stall();
}

/** Play cleanly for `seconds`, one status tick every 10 s. */
async function playFor(seconds: number, fields: Record<string, any> = {}): Promise<void> {
  for (let s = 0; s < seconds; s += 10) {
    await wait(10_000);
    pos += 10;
    tick(fields);
  }
}

/** What a speed check reads. A figure at the cap of what 8 MB can show is
 *  read once more with a longer download (api.ts `probeBandwidth`); that read
 *  finds the same figure here and is not counted as another check. */
function onCheck(answer: () => any): void {
  let last: any = null;
  onInvoke("jf_bitrate_test", (a: any) => {
    if (a?.size > 8_000_000) return last;
    last = answer();
    return last;
  });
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
    expect(switches).toEqual([36_000_000]);
    expect(metas).toEqual([{ inherited: true, quiet: true }]);
    expect(toastTexts()).toContain("Buffering — switching to 36 Mbps · 4K");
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
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("after a switch of its own the policy waits 45 s before judging the new stream", async () => {
    await wire();
    await start(4, true);
    await wait(20_000);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([]);
    await wait(30_000);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  it("a quality the user just picked is watched after the start-up grace, without the 45 s cooldown", async () => {
    await wire();
    await start(4, false);
    await wait(16_000);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  // A freeze just after Auto's own step down used to stand until the 45 s
  // cooldown ran out (2026-12-23).
  async function steppedDown(): Promise<void> {
    await wire();
    await start(1);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    pos = 0;
    tick();
  }

  /** The picture stands for `seconds`, a status tick each second. */
  async function frozenFor(seconds: number): Promise<void> {
    for (let i = 0; i < seconds; i++) {
      await wait(1_000);
      tick({ buffering: true });
    }
    await wait(0);
  }

  it("a freeze 3 s after its own step down counts once the 15 s start-up grace is over", async () => {
    await steppedDown();
    await wait(3_000);
    pos += 3;
    tick();
    stall();
    tick({ buffering: true });
    await frozenFor(11);
    expect(switches).toEqual([20_000_000]);
    await frozenFor(1);
    expect(switches).toEqual([20_000_000, 16_000_000]);
  });

  it("a freeze 20 s after its own step down counts at 8 s, deep in the cooldown", async () => {
    await steppedDown();
    await playFor(20);
    stall();
    tick({ buffering: true });
    await frozenFor(7);
    expect(switches).toEqual([20_000_000]);
    await frozenFor(1);
    expect(switches).toEqual([20_000_000, 16_000_000]);
  });

  it("two short stalls after its own step down still wait out the cooldown", async () => {
    await steppedDown();
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
  });

  it("a long stall on an inherited stream that is no step down still waits out the cooldown", async () => {
    await wire();
    // The next episode, say: inherited, but nothing the policy stepped down to.
    await start(4, true);
    await playFor(20);
    stall();
    tick({ buffering: true });
    await frozenFor(10);
    expect(switches).toEqual([]);
    await frozenFor(16);
    expect(switches).toEqual([5_000_000]);
  });

  it("a rung picked by hand keeps its 90 s, long stall or not", async () => {
    await wire();
    m.q = { ...m.q, current: RUNGS[1] };
    started(false, true);
    await playFor(20);
    stall();
    tick({ buffering: true });
    await frozenFor(20);
    expect(switches).toEqual([]);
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
    expect(switches).toEqual([20_000_000]);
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
    await twoStalls();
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
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([]);
    // That refill over too, and 13 clean seconds after it, a stall counts.
    await wait(1_000);
    pos += 1;
    tick();
    await wait(13_000);
    pos += 13;
    tick();
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([36_000_000]);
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
    expect(switches).toEqual([20_000_000]);
  });

  it("a backward jump also counts as a seek", async () => {
    await wire();
    await start(0);
    await playFor(60);
    await wait(1_000);
    pos -= 40;
    tick();
    await twoStalls();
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
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([36_000_000]);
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
    await twoStalls();
    await wait(0);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([36_000_000]);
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
    await twoStalls();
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
    expect(switches).toEqual([16_000_000]);
    expect(toastTexts()).toContain("Playback can't keep up — switching to 16 Mbps · 1080p");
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
    await start(6);
    await playFor(20);
    const said: string[] = [];
    const seen = new MutationObserver(() => {
      for (const t of toastTexts()) if (t.startsWith("Still struggling") && !said.includes(t)) said.push(t);
    });
    seen.observe(document.getElementById("toasts")!, { childList: true, subtree: true });
    await twoStalls();
    await wait(0);
    expect(toastTexts().filter((t) => t.startsWith("Still struggling"))).toEqual([
      "Still struggling at 2.5 Mbps · 480p — the network or the server is the limit",
    ]);
    const shown = document.querySelectorAll("#toasts .toast").length;
    // The message goes away; two more stalls don't bring it back.
    await wait(20_000);
    const before = document.querySelectorAll("#toasts .toast").length;
    await twoStalls();
    await wait(0);
    seen.disconnect();
    expect(switches).toEqual([]);
    expect(shown).toBe(1);
    expect(document.querySelectorAll("#toasts .toast").length).toBe(before);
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
    await twoStalls();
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
    await twoStalls();
    await wait(0);
    expect(toDownload).toBe(1);
    expect(switches).toEqual([36_000_000]);

    m.switchToDownload = vi.fn(async () => {
      throw new Error("gone");
    });
    await wait(50_000);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([36_000_000, 20_000_000]);
  });
});

describe("Direct Play steps down onto a rung that is actually lighter", () => {
  it("skips transcode rungs at or above the source's own bitrate", async () => {
    await wire();
    m.q = { ...m.q, ...src(12_000_000) };
    await start(0);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([10_000_000]);
  });

  it("lands on the lowest rung when every rung is heavier than the source", async () => {
    await wire();
    m.q = { ...m.q, ...src(1_000_000, 640, 360) };
    await start(0);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([2_500_000]);
  });

  it("with no source bitrate just takes the next rung", async () => {
    await wire();
    await start(0);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([36_000_000]);
  });
});

describe("climbing back", () => {
  async function droppedOnce(): Promise<void> {
    await wire();
    await start(0);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([36_000_000]);
    pos = 0;
  }

  it("after five clean minutes with a healthy read-ahead it goes back up one rung", async () => {
    await wire();
    await start(1);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    pos = 0;
    await playFor(290);
    expect(switches).toEqual([20_000_000]);
    await playFor(20);
    expect(switches).toEqual([20_000_000, 36_000_000]);
    expect(metas[1]).toEqual({ inherited: true, quiet: true });
    expect(toastTexts()).toContain("Connection looks steady — back to 36 Mbps · 4K");
  });

  // Auto is transcode-only (2026-12-15): the climb from a transcode to the
  // file was the jarring one.
  it("under Auto it never climbs to the original, only to the top transcode", async () => {
    await droppedOnce();
    await playFor(640);
    expect(switches).toEqual([36_000_000]);
  });

  // A heavy file's top carries its own picture (2026-12-16): the climb to it
  // waits for a line that carries the file.
  it("a blind climb to a heavy file's top waits for a line that carries the file", async () => {
    await wire();
    m.q = { ...m.q, ...src(40_000_000) };
    await start(2, true);
    await playFor(320, { link_bps: 30_000_000 });
    expect(switches).toEqual([]);
  });

  it("and makes it once the line does", async () => {
    await wire();
    m.q = { ...m.q, ...src(40_000_000) };
    await start(2, true);
    await playFor(320, { link_bps: 80_000_000 });
    expect(switches).toEqual([36_000_000]);
  });

  it("the top is the transcode at the file's own rate", async () => {
    await wire();
    m.q = { ...m.q, ...src(8_000_000) };
    // On 720p by Auto's own step (a rung picked by hand is a ceiling).
    await start(5, true);
    await playFor(320);
    // Its top is the best 1080p rung. The 10 Mbps rung between would send the
    // same picture (it already leaves an 8 Mbps file untouched), so the climb
    // goes straight to the top.
    expect(switches).toEqual([16_000_000]);
    pos = 0;
    await playFor(640);
    expect(switches).toEqual([16_000_000]);
  });

  // A blind climb and a fresh reading (2026-12-23): at a steady 3 Mbps the
  // climb from 480p to 720p was made every five minutes and stalled each time.
  it("a fresh reading that won't carry the next rung stops a blind climb, and it is looked at again a minute on", async () => {
    await wire();
    await autoOpen(6);
    await playFor(320, { link_bps: 3_000_000 });
    expect(switches).toEqual([]);
    // Still short: stopped again, as often as it is asked.
    await playFor(180, { link_bps: 3_000_000 });
    expect(switches).toEqual([]);
    // The line comes good: a minute or so on, not another five, and with no
    // hold to wait out. (The slow average takes a little to believe it.)
    await playFor(90, { link_bps: 30_000_000 });
    expect(switches).toEqual([5_000_000]);
  });

  it("a fresh reading never causes a climb: still five clean minutes, still one rung", async () => {
    await wire();
    await autoOpen(6);
    await playFor(280, { link_bps: 100_000_000 });
    expect(switches).toEqual([]);
    await playFor(40, { link_bps: 100_000_000 });
    expect(switches).toEqual([5_000_000]);
  });

  it("a reading that has gone stale stops nothing: the climb is blind as before", async () => {
    await wire();
    await autoOpen(6);
    await playFor(30, { link_bps: 3_000_000 });
    await playFor(290);
    expect(switches).toEqual([5_000_000]);
  });

  it("never climbs above the rung the user picked", async () => {
    await wire();
    await start(4);
    await playFor(700);
    expect(switches).toEqual([]);
  });

  // A rung Auto opened at on its own was a ceiling too: one slow reading as
  // the title opened held it there for good (2026-12-23).
  it("a rung Auto opened at on its own is no ceiling: blind, it climbs a rung at a time", async () => {
    await wire();
    await autoOpen(6);
    await playFor(320);
    expect(switches).toEqual([5_000_000]);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([5_000_000, 10_000_000]);
  });

  it("an opening of Auto's own is not given the 90 s a pick is, after a downloaded file either", async () => {
    await wire();
    m.q = { ...m.q, current: RUNGS[1] };
    // The next episode after a downloaded one: a continuation, opened by Auto.
    started(false, true, { auto: true });
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
  });

  it("with Auto off as the stream opened, the rung is one that was picked", async () => {
    await wire();
    m.enabled = false;
    await autoOpen(4);
    m.enabled = true;
    await playFor(700);
    expect(switches).toEqual([]);
  });

  it("a thin read-ahead, buffering or a pause is not healthy", async () => {
    await droppedOnce();
    // Five seconds held ahead of the picture, steadily.
    for (let s = 0; s < 400; s += 10) {
      await wait(10_000);
      pos += 10;
      tick({ buffered: pos + 5 });
    }
    await playFor(400, { paused: true });
    expect(switches).toEqual([36_000_000]);
  });

  it("a rung that stalls within 90 s of climbing to it is held off for 10 minutes, then 20", async () => {
    await wire();
    await start(1);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([20_000_000, 36_000_000]);
    // Stalls again inside the probation, past the 45 s cooldown.
    pos = 0;
    await playFor(50);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000, 36_000_000, 20_000_000]);
    // Held for ten minutes (the Apple app's figure; it was five here): clean
    // stretches that end inside it don't climb.
    pos = 0;
    await playFor(580);
    expect(switches).toEqual([20_000_000, 36_000_000, 20_000_000]);
    // After it, the next clean look climbs again.
    for (let i = 0; i < 40 && switches.length < 4; i++) await playFor(10);
    expect(switches).toEqual([20_000_000, 36_000_000, 20_000_000, 36_000_000]);
    // A second failure is held twice as long.
    pos = 0;
    await playFor(50);
    await twoStalls();
    await wait(0);
    pos = 0;
    await playFor(1180);
    expect(switches.length).toBe(5);
    for (let i = 0; i < 40 && switches.length < 6; i++) await playFor(10);
    expect(switches.length).toBe(6);
  });

  it("a stall long after climbing does not lower the ceiling", async () => {
    await wire();
    await start(1);
    await playFor(20);
    await twoStalls();
    await wait(0);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([20_000_000, 36_000_000]);
    pos = 0;
    await playFor(200);
    await twoStalls();
    await wait(0);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([20_000_000, 36_000_000, 20_000_000, 36_000_000]);
  });

  it("a failed climb stays put quietly and does not start a probation", async () => {
    await droppedOnce();
    m.switchQuality = vi.fn(async () => {
      throw new Error("nope");
    });
    await playFor(310);
    expect(toastTexts()).not.toContain("Couldn't change quality automatically");
    expect(m.q.current).toBe(36_000_000);
  });

  it("an inherited start never moves the ceiling above what is playing", async () => {
    await wire();
    await start(4);
    // The same title reopened, inherited, at a better rung than the ceiling: the ceiling stays.
    await start(1, true);
    await playFor(400);
    expect(switches).toEqual([]);
  });
});

// The ceiling used to come along from the title before: a 4K film after a
// 1080p one could never reach 4K (2026-12-23).
describe("another title", () => {
  /** An 8 Mbps 1080p title (top 16 Mbps) opened by Auto at its top. */
  async function watchingSmall(): Promise<void> {
    await wire();
    m.q = { ...m.q, ...src(8_000_000) };
    await autoOpen(3);
    await playFor(60);
  }

  it("a bigger title after a smaller one climbs to its own top", async () => {
    await watchingSmall();
    await nextTitle(3, 30_000_000);
    await playFor(320);
    expect(switches).toEqual([20_000_000]);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([20_000_000, 36_000_000]);
  });

  it("with the speed check on, a check takes it there in one go", async () => {
    m.checks = true;
    let probes = 0;
    onCheck(() => {
      probes++;
      return 80_000_000;
    });
    await watchingSmall();
    expect(probes).toBe(0);
    await nextTitle(3, 30_000_000);
    await playFor(100, { fetching: false });
    await wait(0);
    expect(probes).toBe(1);
    expect(switches).toEqual([36_000_000]);
  });

  it("the same title reopened keeps its ceiling", async () => {
    await watchingSmall();
    // As after a long pause: inherited, the same title.
    m.q = { ...m.q, current: RUNGS[3], ...src(30_000_000) };
    started(true, true);
    await playFor(700);
    expect(switches).toEqual([]);
  });

  it("a smaller title after a bigger one climbs to its own top and no further", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(1);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    switches = [];
    // Carried in at 5 Mbps, under the 16 Mbps top of an 8 Mbps 1080p title.
    await nextTitle(5, 8_000_000);
    await playFor(320);
    expect(switches).toEqual([16_000_000]);
    pos = 0;
    await playFor(700);
    expect(switches).toEqual([16_000_000]);
  });

  it("keeps what earlier checks found: a check that found no room still has its wait to run", async () => {
    m.checks = true;
    let probes = 0;
    onCheck(() => {
      probes++;
      return 6_000_000; // fits 2.5 Mbps: no room above 5
    });
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(5);
    await playFor(90, { fetching: false });
    await wait(0);
    expect(probes).toBe(1);
    await nextTitle(5, 30_000_000);
    await playFor(90, { fetching: false });
    await wait(0);
    expect(probes).toBe(1);
    await playFor(40, { fetching: false });
    await wait(0);
    expect(probes).toBe(2);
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
    await twoStalls();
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
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  it("the end of playback resets the session's ceiling", async () => {
    await wire();
    await start(4);
    emitEvent("player-status", { active: false });
    // An inherited start after the reset may climb to the top again.
    await start(2, true);
    await wait(50_000);
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([36_000_000]);
  });

  it("a start with no quality state counts as the top rung, and Auto's top is a transcode", async () => {
    await wire();
    m.q = null;
    started(false);
    m.q = { current: 36_000_000, isLocal: false, live: false };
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
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([2_500_000]);
  });

  it("the opening probe's figure counts too", async () => {
    await wire();
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 9_000_000 } }));
    await start(0);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  // A remembered figure was believed for four hours (2026-12-23).
  it("an old slow figure no longer sizes a step an hour later", async () => {
    await wire();
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 9_000_000 } }));
    await start(1);
    await playFor(3600);
    await twoStalls();
    await wait(0);
    // One rung, not the 5 Mbps the opening check's 9 Mbps would size it to.
    expect(switches).toEqual([20_000_000]);
  });

  it("a recent one is still used, up to ten minutes", async () => {
    await wire();
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 9_000_000 } }));
    await start(1);
    await playFor(540);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([5_000_000]);
  });

  it("a fresh reading of the stream's own is believed over an older remembered figure", async () => {
    await wire();
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 9_000_000 } }));
    await start(1);
    // The line now reads 40 Mbps (the slow average is at 32 a minute in):
    // 0.7 of it fits the 20 Mbps rung, where 9 Mbps would have sized it to 5.
    await playFor(60, { link_bps: 40_000_000 });
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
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
    expect(switches).toEqual([20_000_000]);
  });
});

describe("the early step down", () => {
  it("a read-ahead draining towards empty on a line short of the stream steps down before it stalls", async () => {
    await wire();
    await start(4); // 10 Mbps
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
    await start(4);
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
    await start(4);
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

// Rules brought over from the Apple app's policy (2026-12-23): mpv says
// nothing of the line while its cache is full, and the read-ahead's own fall
// is then all there is to go by.
describe("a falling read-ahead with nothing read of the line", () => {
  /** `seconds` of ticks a second apart, the read-ahead moving by `perSecond`. */
  async function fall(from: number, perSecond: number, seconds: number): Promise<number> {
    let ahead = from;
    for (let i = 0; i < seconds && switches.length === 0; i++) {
      await wait(1_000);
      pos += 1;
      ahead += perSecond;
      tick({ buffered: pos + ahead });
      await wait(0);
    }
    return ahead;
  }

  async function steadyAt(ahead: number): Promise<void> {
    await wire();
    await start(4); // 10 Mbps
    for (let i = 0; i < 6; i++) {
      await wait(5_000);
      pos += 5;
      tick({ buffered: pos + ahead });
    }
    expect(switches).toEqual([]);
  }

  it("a steep fall, under 8 s and a fair share of where it stood, steps down before the stall", async () => {
    await steadyAt(12);
    // Half a second lost each second: under 8 s after nine of them.
    const ahead = await fall(12, -0.5, 14);
    expect(ahead).toBeLessThan(8);
    expect(ahead).toBeGreaterThan(5);
    // Sized by the fall: the line is carrying about half of 10 Mbps.
    expect(switches).toEqual([2_500_000]);
    expect(toastTexts()).toContain("Connection slowing — switching to 2.5 Mbps · 480p");
  });

  it("the same fall still well above the floor is mpv easing off a full cache: left alone", async () => {
    await steadyAt(40);
    await fall(40, -0.5, 30);
    expect(switches).toEqual([]);
  });

  it("a gentle fall is left alone until it is nearly gone", async () => {
    await steadyAt(12);
    // A tenth of a second each second: under the 0.15 a blind step asks for.
    await fall(12, -0.1, 35);
    expect(switches).toEqual([]);
  });

  it("a read-ahead that vanishes at once is the player letting go of it, not the line", async () => {
    await steadyAt(40);
    // 40 s to 4 s in one second: nothing plays that fast.
    await fall(40, -36, 1);
    await fall(4, 0, 30);
    expect(switches).toEqual([]);
  });

  it("a fall it did not act on still sizes the step a stall then asks for", async () => {
    await wire();
    await start(2); // 20 Mbps
    for (let i = 0; i < 6; i++) {
      await wait(5_000);
      pos += 5;
      tick({ buffered: pos + 40 });
    }
    // Half the stream's need is arriving: about 10 Mbps.
    await fall(40, -0.5, 12);
    expect(switches).toEqual([]);
    await twoStalls();
    await wait(0);
    // Not one rung (16 Mbps): what 10 Mbps carries.
    expect(switches).toEqual([5_000_000]);
  });
});

describe("one stall reported twice", () => {
  it("is one stall: reports within 5 s of each other do not add up", async () => {
    await wire();
    await start(1);
    await playFor(20);
    stall();
    stall();
    await wait(4_000);
    stall();
    await wait(0);
    expect(switches).toEqual([]);
    // A second stall, more than 5 s after the first, does.
    await wait(1_100);
    stall();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
  });
});

describe("the read-ahead a move needs", () => {
  // mpv's cut to another stream takes longer than AVPlayer's hand-over: the
  // Apple app asks 40 s of its mpv engine (20 s of AVPlayer), and so does
  // this one. It was 20 s here.
  it("a fall on a line short of the stream is acted on while 40 s is still held", async () => {
    await wire();
    await start(4); // 10 Mbps
    let ahead = 70;
    for (let i = 0; i < 6; i++) {
      await wait(5_000);
      pos += 5;
      tick({ link_bps: 6_000_000, buffered: pos + ahead });
    }
    let at = 0;
    for (let i = 0; i < 60 && switches.length === 0; i++) {
      await wait(1_000);
      pos += 1;
      ahead -= 1;
      tick({ link_bps: 6_000_000, buffered: pos + ahead });
      await wait(0);
      at = ahead;
    }
    expect(switches).toEqual([2_500_000]);
    // Empty in under 40 s at a second lost each second: stepped at about 40 s
    // held, not 20.
    expect(at).toBeLessThanOrEqual(40);
    expect(at).toBeGreaterThan(30);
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
    await twoStalls();
    await wait(0);
    switches = [];
    metas = [];
    m.q = { ...m.q, current: RUNGS[idx] };
    started(true);
    pos = 0;
  }

  it("after 75 clean seconds a speed check says how far to climb", async () => {
    let probes = 0;
    onCheck(() => {
      probes++;
      return 40_000_000; // a climb is sized at 0.75 of the 0.7: 21 Mbps, the 20 Mbps rung
    });
    await droppedTo(4);
    await playFor(70, { fetching: false });
    expect(probes).toBe(0);
    await playFor(20, { fetching: false });
    await wait(0);
    expect(probes).toBe(1);
    expect(switches).toEqual([20_000_000]);
  });

  // The Apple app's `climbShare`: a line right at a rung's need is one the
  // first dip takes back down again.
  it("a climb is sized more carefully than an opening: 30 Mbps opens at 20 Mbps but does not climb to it", async () => {
    const playback: any = await import("../../src/playback");
    expect(playback.fittingBitrate(30_000_000)).toBe(20_000_000);
    onCheck(() => 30_000_000); // 0.75 of 0.7 of it is 15.75 Mbps: short of the 16 Mbps rung too
    await droppedTo(4);
    await playFor(90, { fetching: false });
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("a check that finds no room waits two minutes, then four, before asking again", async () => {
    let probes = 0;
    onCheck(() => {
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
    onCheck(() => {
      probes++;
      return null;
    });
    await droppedTo(4);
    await playFor(90, { fetching: false, link_bps: 40_000_000 });
    await wait(0);
    expect(probes).toBe(0);
    expect(switches.length).toBe(1);
  });

  // The opening check read a slow line and Auto opened low; the line then
  // came good. No check was ever asked for again (2026-12-23).
  it("a rung the opening check chose is climbed from once a later check finds room", async () => {
    let probes = 0;
    onCheck(() => {
      probes++;
      return 80_000_000;
    });
    await wire();
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 3_000_000 } }));
    await autoOpen(6);
    await playFor(70, { fetching: false });
    expect(probes).toBe(0);
    await playFor(20, { fetching: false });
    await wait(0);
    expect(probes).toBe(1);
    expect(switches).toEqual([36_000_000]);
  });

  it("a rung picked by hand is not: no check is asked for", async () => {
    let probes = 0;
    onCheck(() => {
      probes++;
      return 60_000_000;
    });
    await wire();
    await start(6);
    await playFor(400, { fetching: false });
    await wait(0);
    expect(probes).toBe(0);
    expect(switches).toEqual([]);
  });

  // Two checks in a row (2026-12-23). The stream's readings from a slow spell
  // hold a fast check down; the check is asked again two minutes on (it was
  // four, then eight), and the second, agreeing, is believed.
  async function afterASlowSpell(answers: number[]): Promise<() => number> {
    let probes = 0;
    onCheck(() => answers[Math.min(probes++, answers.length - 1)]);
    await droppedTo(5);
    // mpv's cache refilling on a line of 2 Mbps, then full: no more readings.
    await playFor(30, { fetching: false, link_bps: 2_000_000 });
    await playFor(60, { fetching: false });
    await wait(0);
    return () => probes;
  }

  it("one fast check alone is not believed over slow readings, and is asked again two minutes on", async () => {
    const probes = await afterASlowSpell([60_000_000]);
    expect(probes()).toBe(1);
    expect(switches).toEqual([]);
    await playFor(110, { fetching: false });
    await wait(0);
    expect(probes()).toBe(1);
    expect(switches).toEqual([]);
  });

  it("a second that agrees is: the climb comes about two minutes after the first", async () => {
    const probes = await afterASlowSpell([80_000_000, 76_000_000]);
    await playFor(130, { fetching: false });
    await wait(0);
    expect(probes()).toBe(2);
    // The lower, 76 Mbps, carries the top with a climb's margin (39.9 Mbps).
    expect(switches).toEqual([36_000_000]);
  });

  it("a stall between the two cancels it", async () => {
    const probes = await afterASlowSpell([60_000_000, 56_000_000]);
    await playFor(30, { fetching: false });
    stall();
    await playFor(100, { fetching: false });
    await wait(0);
    expect(probes()).toBe(2);
    expect(switches).toEqual([]);
  });

  it("a second that disagrees is a line that swings", async () => {
    const probes = await afterASlowSpell([60_000_000, 20_000_000]);
    await playFor(130, { fetching: false });
    await wait(0);
    expect(probes()).toBe(2);
    expect(switches).toEqual([]);
  });

  // The figure a climb was made on replaces what was remembered (2026-12-23).
  it("a climb on a check refreshes the remembered figure, for a step down and for the next title", async () => {
    const noted: Array<number | null> = [];
    const playback: any = await import("../../src/playback");
    const noteLine = vi.spyOn(playback, "noteLine").mockImplementation((b: any) => void noted.push(b));
    onCheck(() => 40_000_000);
    await wire();
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 3_000_000 } }));
    await autoOpen(6);
    await playFor(90, { fetching: false });
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    expect(noted).toEqual([40_000_000]);
    noteLine.mockRestore();
    // Two stalls soon after: sized by the 40 Mbps the climb was made on (one
    // rung, to 16 Mbps), not the 3 Mbps remembered from the opening.
    pos = 0;
    await playFor(100, { fetching: false });
    stall();
    await wait(6_000);
    stall();
    await wait(0);
    expect(switches).toEqual([20_000_000, 16_000_000]);
  });

  it("a climb on the stream's own reading is remembered too", async () => {
    const noted: Array<number | null> = [];
    const playback: any = await import("../../src/playback");
    const noteLine = vi.spyOn(playback, "noteLine").mockImplementation((b: any) => void noted.push(b));
    onCheck(() => null);
    await droppedTo(4);
    await playFor(90, { fetching: false, link_bps: 40_000_000 });
    await wait(0);
    expect(switches.length).toBe(1);
    expect(noted).toEqual([40_000_000]);
    noteLine.mockRestore();
  });

  it("waits for mpv to stop fetching, or 20 s", async () => {
    let probes = 0;
    onCheck(() => {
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
    onCheck(() => {
      throw new Error("offline");
    });
    await droppedTo(4);
    await playFor(320, { fetching: false });
    await wait(0);
    expect(switches).toEqual([16_000_000]);
  });
});

// The Apple app's `wantsPausedCheck`. There is one mpv here and nothing to
// line a new stream up behind, so the check is made while paused and the
// climb after Play, as a hand-over: nothing is loaded under a paused picture.
describe("a check while paused", () => {
  beforeEach(() => {
    m.checks = true;
  });

  let probes: number;
  /** At 10 Mbps after a step down, with `played` seconds of clean play
   *  behind it (under the 75 the playing check waits for), then paused. */
  async function pausedAt(played: number, reads = 40_000_000): Promise<void> {
    probes = 0;
    onCheck(() => {
      probes++;
      return reads;
    });
    await wire();
    await start(0);
    await playFor(20);
    await twoStalls();
    await wait(0);
    switches = [];
    m.moves = [];
    m.q = { ...m.q, current: RUNGS[4] };
    started(true);
    pos = 0;
    await playFor(played, { fetching: false });
  }
  async function pausedFor(seconds: number, fields: Record<string, any> = {}): Promise<void> {
    for (let s = 0; s < seconds; s += 10) {
      await wait(10_000);
      tick({ paused: true, fetching: false, ...fields });
    }
    await wait(0);
  }

  it("times the line once the stream has been open 75 s, and loads nothing under the pause", async () => {
    await pausedAt(60);
    expect(probes).toBe(0);
    await pausedFor(10);
    expect(probes).toBe(0); // open 70 s
    await pausedFor(20);
    expect(probes).toBe(1);
    await pausedFor(600);
    expect(probes).toBe(1); // the climb is kept; the line is not timed again
    expect(switches).toEqual([]);
    expect(m.moves).toEqual([]);
  });

  it("the climb is made a few seconds after Play", async () => {
    await pausedAt(60);
    await pausedFor(40);
    expect(probes).toBe(1);
    await wait(1_000);
    pos += 1;
    tick({ fetching: false }); // playing again, read-ahead in hand
    await wait(0);
    expect(switches).toEqual([]);
    await wait(2_000);
    pos += 2;
    tick({ fetching: false });
    await wait(0);
    expect(switches).toEqual([]); // 2 s of clean play
    await wait(1_000);
    pos += 1;
    tick({ fetching: false });
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    expect(m.moves).toEqual([{ climb: true }]);
  });

  it("not until the read-ahead is back, when Play finds it short", async () => {
    await pausedAt(60);
    await pausedFor(40);
    for (let s = 0; s < 3; s++) {
      await wait(5_000);
      pos += 5;
      tick({ fetching: true, buffered: pos + 6 });
    }
    await wait(0);
    expect(switches).toEqual([]);
    await playFor(10, { fetching: false });
    await wait(0);
    expect(switches).toEqual([]); // the first tick with the read-ahead back
    await playFor(10, { fetching: false });
    await wait(0);
    expect(switches).toEqual([20_000_000]);
  });

  it("Play pressed more than five minutes after the check drops the climb; the stream climbs the usual way", async () => {
    await pausedAt(60);
    await pausedFor(40); // checked 30 s in
    await pausedFor(300);
    await playFor(60, { fetching: false });
    await wait(0);
    expect(switches).toEqual([]);
    expect(probes).toBe(1);
    await playFor(30, { fetching: false }); // 75 clean seconds: a check of its own
    await wait(0);
    expect(probes).toBe(2);
    expect(switches).toEqual([20_000_000]);
  });

  it("a check that finds no room waits its two minutes, paused or not", async () => {
    await pausedAt(60, 6_000_000);
    await pausedFor(40);
    expect(probes).toBe(1);
    await pausedFor(90);
    expect(probes).toBe(1);
    await pausedFor(30);
    expect(probes).toBe(2);
    expect(switches).toEqual([]);
  });

  it("not within 75 s of a stall", async () => {
    await pausedAt(100, 6_000_000); // the playing check ran at 75 s and found no room
    expect(probes).toBe(1);
    stall();
    await wait(200);
    await pausedFor(60);
    expect(probes).toBe(1);
  });

  it("waits for mpv to stop filling its cache, twenty seconds at most", async () => {
    await pausedAt(80 - 10);
    await pausedFor(10, { fetching: true }); // open 80 s, and wanted
    expect(probes).toBe(0);
    await pausedFor(10, { fetching: true });
    expect(probes).toBe(0);
    await pausedFor(10, { fetching: true });
    expect(probes).toBe(1);
  });

  it("is not made with the speed check off", async () => {
    m.checks = false;
    await pausedAt(60);
    await pausedFor(120);
    expect(probes).toBe(0);
  });

  it("nor with the hand-over switched off: a climb made as a cut is not made sooner", async () => {
    m.handOver = false; // `"auto_hand_over": false` in config.json
    await pausedAt(60);
    await pausedFor(120);
    expect(probes).toBe(0);
  });

  it("a step down wanted meanwhile takes the kept climb's place", async () => {
    await pausedAt(60);
    await pausedFor(40);
    expect(probes).toBe(1);
    await wait(1_000);
    pos += 1;
    tick({ fetching: false });
    await twoStalls();
    await wait(0);
    expect(switches.length).toBe(1);
    expect(switches[0]).toBeLessThan(10_000_000);
    expect(m.moves).toEqual([{ climb: false }]);
  });

  it("a check that ends just after a pause in play is kept the same way", async () => {
    await pausedAt(70);
    // The playing check is asked for at 80 s and answers once paused.
    let answer: (bps: number) => void = () => {};
    onInvoke("jf_bitrate_test", () => new Promise<number>((r) => (answer = r)));
    await wait(10_000);
    pos += 10;
    tick({ fetching: false });
    await wait(1_000);
    tick({ paused: true, fetching: false });
    answer(40_000_000);
    await wait(0);
    await pausedFor(20);
    expect(switches).toEqual([]);
    await playFor(20, { fetching: false });
    await wait(0);
    expect(switches).toEqual([20_000_000]);
  });
});

describe("a change of network", () => {
  it("is timed at once, and a line that can't carry the stream steps straight down", async () => {
    m.checks = true;
    onCheck(() => 4_000_000);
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
    onCheck(() => {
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
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    // The new stream sits at its opening position.
    for (let i = 0; i < 26; i++) {
      await wait(1_000);
      tick();
    }
    await wait(0);
    expect(switches).toEqual([20_000_000, 16_000_000]);
  });

  it("a stream that shows its picture is left to settle", async () => {
    await wire();
    await start(1);
    await playFor(20);
    await twoStalls();
    await wait(0);
    pos = 0;
    tick();
    for (let i = 0; i < 30; i++) {
      await wait(1_000);
      pos += 1;
      tick();
    }
    await wait(0);
    expect(switches).toEqual([20_000_000]);
  });
});

describe("a rung picked by hand", () => {
  it("is left alone for 90 s in the player", async () => {
    await wire();
    m.q = { ...m.q, current: RUNGS[1] };
    started(false, true);
    await playFor(60);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([]);
    await playFor(40);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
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
    await twoStalls();
    await wait(0);
    document.removeEventListener("aquarium-player-note", on);
    expect(notes).toEqual([{ text: "Buffering — switching to 20 Mbps · 1440p", hold: "move", up: false, short: "1440p" }]);
  });

  it("the floor message is flashed, not held", async () => {
    const notes: any[] = [];
    const on = (e: Event) => notes.push((e as CustomEvent).detail);
    document.addEventListener("aquarium-player-note", on);
    await wire();
    await start(6);
    await playFor(20);
    await twoStalls();
    await wait(0);
    document.removeEventListener("aquarium-player-note", on);
    expect(notes).toEqual(["Still struggling at 2.5 Mbps · 480p — the network or the server is the limit"]);
  });
});

describe("a draining read-ahead sizes its step by how fast it fell", () => {
  it("goes by the fall, not by a reading from before it", async () => {
    await wire();
    // Direct Play of a 15.6 Mbps file; mpv last read the line at 12 Mbps.
    m.q = { ...m.q, ...src(15_600_000) };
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

describe("Auto's own opening, judged before its first picture", () => {
  /** One status tick a second with no picture yet, each carrying `reading`. */
  async function openFor(seconds: number, reading?: number | null): Promise<void> {
    for (let i = 0; i < seconds; i++) {
      await wait(1_000);
      tick(reading == null ? {} : { link_bps: reading, fetching: true });
    }
    await wait(0);
  }

  it("eight seconds in with the line read too slow, reopens once at the rung the reading carries", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    await openFor(7, 3_000_000);
    expect(switches).toEqual([]);
    await openFor(1, 3_000_000);
    // 3 Mbps with room to spare carries the smallest rung.
    expect(switches).toEqual([2_500_000]);
    expect(metas[0]).toMatchObject({ inherited: true, quiet: true });
    // Remembered for the title after this one.
    expect(m.lines).toContain(3_000_000);
    // The stream it reopened is one stepped down to: judged no more by the
    // reading, and held to the 25 seconds.
    await openFor(20, 500_000);
    expect(switches).toEqual([2_500_000]);
  });

  it("sizes the reopen by the middle of what it read", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    await openFor(5);
    await openFor(1, 9_000_000);
    await openFor(1, 11_000_000);
    await openFor(1, 10_000_000);
    // 10 Mbps × 0.7 carries the 5 Mbps rung.
    expect(switches).toEqual([5_000_000]);
    expect(m.lines).toContain(10_000_000);
  });

  it("a line that carries the stream is left to open", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    await openFor(24, 40_000_000);
    expect(switches).toEqual([]);
  });

  it("with nothing read, nothing moves before 25 seconds; then one rung", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    await openFor(24);
    expect(switches).toEqual([]);
    await openFor(2);
    expect(switches).toEqual([16_000_000]);
  });

  it("a server slow to start is not a slow line: one low reading alone moves nothing", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    await openFor(12);
    await openFor(1, 2_000_000);
    await openFor(1, 60_000_000);
    await openFor(1, 60_000_000);
    expect(switches).toEqual([]);
    // And a tick with no reading starts the count over.
    await openFor(2, 2_000_000);
    await openFor(1);
    await openFor(2, 2_000_000);
    expect(switches).toEqual([]);
  });

  it("an opening that shows its picture is no longer judged", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    await openFor(5, 3_000_000);
    pos = 2;
    await openFor(10, 3_000_000);
    expect(switches).toEqual([]);
  });

  it("a paused opening is not judged", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    for (let i = 0; i < 30; i++) {
      await wait(1_000);
      tick({ link_bps: 3_000_000, fetching: true, paused: true });
    }
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("a rung picked by hand is left alone", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await start(2);
    await openFor(30, 3_000_000);
    expect(switches).toEqual([]);
  });

  it("an opening the speed check has just fitted to the line is left alone", async () => {
    await wire();
    m.checks = true;
    m.q = { ...m.q, ...src(30_000_000) };
    document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 30_000_000 } }));
    await autoOpen(2);
    await openFor(30, 3_000_000);
    expect(switches).toEqual([]);
  });

  it("the next title, carried in under Auto, is judged as an opening is", async () => {
    await wire();
    await autoOpen(2);
    await playFor(60);
    await nextTitle(2, 30_000_000);
    await openFor(8, 3_000_000);
    expect(switches).toEqual([2_500_000]);
  });

  it("a top that copies the file's picture is judged by what the copy takes", async () => {
    await wire();
    // A 60 Mbps file is heavier than every rung, so the top copies it: 61.5
    // Mbps with its sound. 60 Mbps arriving, with room to spare, carries the
    // 36 Mbps rung and not the copy.
    m.q = { ...m.q, ...src(60_000_000) };
    await autoOpen(1);
    await openFor(8, 60_000_000);
    expect(switches).toEqual([20_000_000]);
  });

  it("a downloaded file and a channel are not judged", async () => {
    await wire();
    m.q = { ...m.q, isLocal: true };
    await autoOpen(2);
    await openFor(30, 1_000_000);
    m.q = { ...m.q, isLocal: false, live: true };
    await autoOpen(2);
    await openFor(30, 1_000_000);
    expect(switches).toEqual([]);
  });
});

// mpv shows a first frame on one short segment and can stall straight after.
// The opening was never judged, there being a picture, and the stall was then
// waited out for the start-up grace.
describe("a judged opening that shows its picture and stalls within seconds", () => {
  /** Three seconds of opening, then the picture, then a stall reported. */
  async function pictureThenStall(open: () => Promise<void>): Promise<void> {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await open();
    for (let i = 0; i < 3; i++) {
      await wait(1_000);
      tick();
    }
    await wait(1_000);
    pos = 1;
    tick();
    stall();
  }
  /** One status tick a second with the picture stopped, each carrying `reading`. */
  async function stalledFor(seconds: number, reading?: number | null): Promise<void> {
    for (let i = 0; i < seconds; i++) {
      await wait(1_000);
      tick({ buffering: true, ...(reading == null ? {} : { link_bps: reading, fetching: true }) });
    }
    await wait(0);
  }

  it("four seconds stopped with the line read too slow, reopens once at the rung the reading carries", async () => {
    await pictureThenStall(() => autoOpen(2));
    await stalledFor(3, 3_000_000);
    expect(switches).toEqual([]);
    await stalledFor(1, 3_000_000);
    expect(switches).toEqual([2_500_000]);
    expect(metas[0]).toMatchObject({ inherited: true, quiet: true });
    expect(m.lines).toContain(3_000_000);
    // The stream it reopened is not judged again.
    pos = 2;
    tick();
    stall();
    await stalledFor(6, 500_000);
    expect(switches).toEqual([2_500_000]);
  });

  it("with nothing read, the long stall counts at eight seconds, inside the grace", async () => {
    await pictureThenStall(() => autoOpen(2));
    await stalledFor(7);
    expect(switches).toEqual([]);
    // Twelve seconds after the stream began: the grace used to hold this off.
    await stalledFor(1);
    expect(switches).toEqual([16_000_000]);
  });

  it("a line that carries the stream is not reopened on a reading", async () => {
    await pictureThenStall(() => autoOpen(2));
    await stalledFor(7, 40_000_000);
    expect(switches).toEqual([]);
  });

  it("a tick with no reading starts the count over", async () => {
    await pictureThenStall(() => autoOpen(2));
    await stalledFor(3, 3_000_000);
    await stalledFor(1);
    await stalledFor(2, 3_000_000);
    expect(switches).toEqual([]);
    await stalledFor(1, 3_000_000);
    expect(switches).toEqual([2_500_000]);
  });

  it("the next title, carried in under Auto, is judged the same way", async () => {
    await wire();
    await autoOpen(2);
    await playFor(60);
    await pictureThenStall(() => nextTitle(2, 30_000_000));
    await stalledFor(4, 3_000_000);
    expect(switches).toEqual([2_500_000]);
  });

  it("a rung picked by hand keeps its grace", async () => {
    await pictureThenStall(() => start(2));
    await stalledFor(10, 3_000_000);
    expect(switches).toEqual([]);
  });

  it("an opening the speed check fitted keeps its grace", async () => {
    m.checks = true;
    await pictureThenStall(() => {
      document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: 30_000_000 } }));
      return autoOpen(2);
    });
    // To the end of the start-up grace, fifteen seconds from the start.
    await stalledFor(10, 3_000_000);
    expect(switches).toEqual([]);
  });

  it("a switch of Auto's own keeps its grace", async () => {
    await pictureThenStall(() => start(2, true));
    await stalledFor(10, 3_000_000);
    expect(switches).toEqual([]);
  });

  it("a seek ends it", async () => {
    await pictureThenStall(() => autoOpen(2));
    await wait(1_000);
    pos = 600;
    tick();
    stall();
    await stalledFor(8, 3_000_000);
    expect(switches).toEqual([]);
  });

  it("a stall that begins after the grace is judged as any other", async () => {
    await wire();
    m.q = { ...m.q, ...src(30_000_000) };
    await autoOpen(2);
    for (let i = 0; i < 16; i++) {
      await wait(1_000);
      pos += 1;
      tick();
    }
    stall();
    await stalledFor(6, 3_000_000);
    expect(switches).toEqual([]);
  });
});

// Auto's moves are handed over where they can be (handover.ts, playback.ts
// `moveQuality`): the player readies the new stream behind the picture, which
// can take most of a minute, and then says how the move ended. The player's
// half is tests/unit/playback-handover.test.ts; this is what the policy does
// with each ending.
describe("a move handed over", () => {
  /** A move the player is still readying: `end(outcome)` says how it ended. */
  function held(): { asked: Array<number | undefined>; end: (outcome: string, begin?: boolean) => Promise<void> } {
    const asked: Array<number | undefined> = [];
    let finish: ((o: string) => void) | null = null;
    m.outcome = (b) =>
      new Promise<string>((r) => {
        asked.push(b);
        finish = r;
      });
    return {
      asked,
      end: async (outcome, begin = outcome === "made" || outcome === "cut") => {
        if (begin) {
          m.q = { ...m.q, current: asked[asked.length - 1] };
          started(true);
        }
        finish!(outcome);
        await wait(0);
      },
    };
  }
  /** At 1440p after a step down from 4K, with a climb back to 4K due on the next clean look. */
  async function aboutToClimb(): Promise<void> {
    await wire();
    await start(1);
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000]);
    pos = 0;
    await playFor(290);
  }
  let listening: Array<(e: Event) => void> = [];
  afterEach(() => {
    for (const on of listening.splice(0)) document.removeEventListener("aquarium-player-note", on);
  });
  const notes = (): any[] => {
    const seen: any[] = [];
    const on = (e: Event) => seen.push((e as CustomEvent).detail);
    document.addEventListener("aquarium-player-note", on);
    listening.push(on);
    return seen;
  };

  it("tells the player which way each move goes", async () => {
    await aboutToClimb();
    await playFor(20);
    expect(m.moves).toEqual([{ climb: false }, { climb: true }]);
  });

  it("decides nothing else while a stream is being readied, however the old one behaves", async () => {
    await wire();
    await start(1);
    await playFor(20);
    const move = held();
    await twoStalls();
    await wait(0);
    expect(move.asked).toEqual([20_000_000]);
    // Forty seconds of the old stream's last stalls and drained read-ahead.
    for (let i = 0; i < 4; i++) {
      await twoStalls();
      await wait(5_000);
      tick({ buffered: pos + 1 });
    }
    expect(move.asked).toEqual([20_000_000]);
    await move.end("made");
    // And they are not held against the new stream: it is in its cooldown,
    // watched afresh.
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(move.asked).toEqual([20_000_000]);
  });

  it("the old picture held still for a swap is not a stall of the stream swapped to", async () => {
    await wire();
    await start(1);
    await playFor(20);
    const move = held();
    await twoStalls();
    await wait(0);
    // Held on its last frame while the new stream lines up.
    stall();
    for (let i = 0; i < 6; i++) {
      tick({ buffering: true, buffered: pos });
      await wait(1_000);
    }
    m.q = { ...m.q, current: 20_000_000 };
    started(true, true, { handedOver: true });
    await move.end("made", false);
    // Its first seconds, with little read ahead yet.
    for (let i = 0; i < 20; i++) {
      pos += 1;
      tick({ buffered: pos + 3 + i });
      await wait(1_000);
    }
    expect(move.asked).toEqual([20_000_000]);
  });

  it("a stream swapped to has no opening to wait out: a picture that freezes ten seconds in is stepped down from sooner than after a reload", async () => {
    const steppedAfter = async (extra: Record<string, any>): Promise<number> => {
      const move = held();
      stall();
      await wait(5_100);
      stall();
      await wait(0);
      const before = move.asked.length;
      expect(before).toBe(1);
      m.q = { ...m.q, current: move.asked[0] };
      started(true, true, extra);
      await move.end("made", false);
      pos += 1;
      tick();
      await wait(1_000);
      pos += 1;
      tick();
      stall();
      let s = 0;
      while (move.asked.length === before && s < 60) {
        tick({ buffering: true });
        await wait(1_000);
        s++;
      }
      await move.end("notMade");
      return s;
    };
    await wire();
    await start(1);
    await playFor(20);
    const swapped = await steppedAfter({ handedOver: true });
    await start(1);
    await playFor(20);
    const reloaded = await steppedAfter({});
    expect(swapped).toBeLessThan(reloaded);
    expect(swapped).toBeLessThanOrEqual(10);
  });

  it("a stream swapped to keeps the title's ceiling and what the checks found: it is no fresh pick", async () => {
    await aboutToClimb();
    const move = held();
    await playFor(20);
    m.q = { ...m.q, current: 36_000_000 };
    started(true, true, { handedOver: true });
    await move.end("made", false);
    m.outcome = null;
    // Failing inside its probation holds the climb off, as a reloaded one's does.
    pos = 0;
    await playFor(40);
    await twoStalls();
    await wait(0);
    expect(switches.at(-1)).toBe(20_000_000);
    pos = 0;
    await playFor(580);
    expect(switches.filter((b) => b === 36_000_000)).toHaveLength(0);
    // And after the hold it may climb there again.
    for (let i = 0; i < 40 && switches.at(-1) !== 36_000_000; i++) await playFor(10);
    expect(switches.at(-1)).toBe(36_000_000);
  });

  it("the end-to-end run can ask for a step either way, made as any of Auto's is", async () => {
    await wire();
    await start(2);
    m.q = { ...m.q, ...src(60_000_000) };
    await playFor(20);
    emitEvent("test-auto-move", { up: false });
    await wait(0);
    expect(switches).toEqual([16_000_000]);
    emitEvent("test-auto-move", { up: true });
    await wait(0);
    expect(switches).toEqual([16_000_000, 20_000_000]);
    expect(m.moves).toEqual([{ climb: false }, { climb: true }]);
    m.q = { ...m.q, isLocal: true };
    emitEvent("test-auto-move", { up: false });
    await wait(0);
    expect(switches).toHaveLength(2);
  });

  it("a climb the player gave up is held off ten minutes, as one that stalled is, and says it is staying", async () => {
    await aboutToClimb();
    const seen = notes();
    const move = held();
    await playFor(20);
    expect(move.asked).toEqual([36_000_000]);
    await move.end("givenUp");
    expect(seen.at(-1)).toBe("Staying at 20 Mbps · 1440p");
    // Clean stretches that end inside the hold don't climb.
    pos = 0;
    await playFor(580);
    expect(move.asked).toEqual([36_000_000]);
    for (let i = 0; i < 40 && move.asked.length < 2; i++) await playFor(10);
    expect(move.asked).toEqual([36_000_000, 36_000_000]);
    // A second one given up is held twice as long.
    await move.end("givenUp");
    pos = 0;
    await playFor(1180);
    expect(move.asked.length).toBe(2);
    for (let i = 0; i < 40 && move.asked.length < 3; i++) await playFor(10);
    expect(move.asked.length).toBe(3);
  });

  it.each(["dropped", "notMade", "overtaken"])(
    "a climb that ended %s (a pause, a jump, no answer, something else started) is not held: nothing was learnt about the line",
    async (outcome) => {
      await aboutToClimb();
      const move = held();
      await playFor(20);
      expect(move.asked).toEqual([36_000_000]);
      await move.end(outcome);
      // The next five clean minutes ask again.
      pos = 0;
      await playFor(320);
      expect(move.asked).toEqual([36_000_000, 36_000_000]);
    }
  );

  it("a climb that was dropped leaves no probation behind: a stall soon after holds nothing off", async () => {
    await aboutToClimb();
    const move = held();
    await playFor(20);
    await move.end("dropped");
    m.outcome = null;
    // Two stalls inside what would have been the climb's 90 s.
    await playFor(20);
    await twoStalls();
    await wait(0);
    expect(switches).toEqual([20_000_000, 16_000_000]);
    // No hold: the blind climb comes after five clean minutes, not ten.
    pos = 0;
    await playFor(320);
    expect(switches).toEqual([20_000_000, 16_000_000, 20_000_000]);
  });

  it("a climb is on probation from when its stream starts, not from when it was decided", async () => {
    await aboutToClimb();
    const move = held();
    await playFor(20);
    // Readied for 25 s behind the picture, then made.
    await wait(25_000);
    await move.end("made");
    m.outcome = null;
    // A stall 80 s after the stream started (105 s after the decision) is
    // still the climb failing: the rung is held off.
    pos = 0;
    await playFor(70);
    await twoStalls();
    await wait(0);
    expect(switches.at(-1)).toBe(20_000_000);
    pos = 0;
    await playFor(580);
    expect(switches.filter((b) => b === 36_000_000)).toHaveLength(0);
  });

  it.each(["notMade", "dropped"])(
    "a step down that ended %s may be asked for again at once, and says it is staying",
    async (outcome) => {
      await wire();
      await start(1);
      await playFor(20);
      const seen = notes();
      const move = held();
      await twoStalls();
      await wait(0);
      await move.end(outcome);
      expect(seen.at(-1)).toBe("Staying at 36 Mbps · 4K");
      // No stream began, so there is no cooldown to wait out.
      await wait(6_000);
      await twoStalls();
      await wait(0);
      expect(move.asked).toEqual([20_000_000, 20_000_000]);
    }
  );

  it("a step down something else was started in place of says nothing, and leaves no mark on the stream that started", async () => {
    await wire();
    await start(1);
    await playFor(20);
    const seen = notes();
    const move = held();
    await twoStalls();
    await wait(0);
    const said = seen.length;
    // The next episode starts (inherited) before the player says so.
    m.q = { ...m.q, current: RUNGS[1] };
    await move.end("overtaken", true);
    m.outcome = null;
    expect(seen.length).toBe(said);
    // Not a stream the policy stepped down to: a long stall 20 s in waits
    // out the cooldown, as on any inherited stream.
    pos = 0;
    await playFor(20);
    stall();
    tick({ buffering: true });
    for (let i = 0; i < 10; i++) {
      await wait(1_000);
      tick({ buffering: true });
    }
    await wait(0);
    expect(switches).toEqual([]);
  });

  it("a step down overtaken before anything else began is simply not made", async () => {
    await wire();
    await start(1);
    await playFor(20);
    const move = held();
    await twoStalls();
    await wait(0);
    await move.end("overtaken");
    // The stream that then starts by hand is not taken for the step's.
    m.outcome = null;
    await start(2, true);
    await playFor(20);
    stall();
    tick({ buffering: true });
    for (let i = 0; i < 10; i++) {
      await wait(1_000);
      tick({ buffering: true });
    }
    await wait(0);
    expect(switches).toEqual([]);
  });
});
