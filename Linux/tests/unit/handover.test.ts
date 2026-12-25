// src/handover.ts: the decisions behind handing a quality move over — how far
// ahead the new stream is asked for, whether a move may be handed over at
// all, which segments the server is asked for and in what order, and what is
// done about a readying at each status tick — and `primeEncode`, which makes
// the requests through the backend. No mpv and no player here; the player's
// half is tests/unit/playback-handover.test.ts.
import { beforeEach, describe, expect, it } from "vitest";
import { invokeCalls, onInvoke, resetTauri } from "../helpers/tauri";
import {
  CLIMB_LIMIT,
  HAND_OVER_LEAD,
  HAND_OVER_LEAD_FLOOR,
  HAND_OVER_LEAD_UNTIMED,
  HAND_OVER_RUNWAY,
  PRIMER_USER_AGENT,
  RUN_DRY,
  SEEK_JUMP,
  canHandOver,
  handOverLead,
  parsePlaylist,
  primeEncode,
  primePlan,
  reachBack,
  readyingVerdict,
  STANDBY_CLEAR,
  STANDBY_LEAD,
  STANDBY_LEAD_FLOOR,
  STANDBY_LEAD_UNTIMED,
  standbyTarget,
  type Picture,
  type ReadyingLook,
} from "../../src/handover";
import { POLICY_NUMBERS } from "../../src/adaptive";

const playing = (over: Partial<Picture> = {}): Picture => ({
  active: true,
  paused: false,
  buffering: false,
  position: 600,
  runway: 30,
  duration: 6000,
  ...over,
});

describe("handOverLead", () => {
  it("is the Apple app's: ten seconds untimed, what the last one took and two, between five and twelve", () => {
    expect([HAND_OVER_LEAD, HAND_OVER_LEAD_FLOOR, HAND_OVER_LEAD_UNTIMED]).toEqual([12, 4, 10]);
    expect(handOverLead(60, null)).toBe(10);
    expect(handOverLead(60, 6)).toBe(8);
    expect(handOverLead(60, 1)).toBe(5);
    expect(handOverLead(60, 25)).toBe(12);
  });

  it("stays inside the read-ahead in hand, less two seconds, and never under four", () => {
    expect(handOverLead(9, null)).toBe(7);
    expect(handOverLead(5, null)).toBe(4);
    expect(handOverLead(4, 20)).toBe(4);
    // Nothing known of the read-ahead: what is expected.
    expect(handOverLead(0, null)).toBe(10);
  });
});

describe("canHandOver", () => {
  it("hands over a picture that is playing with read-ahead in hand", () => {
    expect(canHandOver(playing(), true)).toBe(true);
    expect(canHandOver(playing({ runway: HAND_OVER_LEAD_FLOOR }), true)).toBe(true);
  });

  it("cuts over when there is nothing playing to keep: still opening, stalled, paused, no read-ahead", () => {
    expect(canHandOver(playing(), false)).toBe(false);
    expect(canHandOver(playing({ buffering: true }), true)).toBe(false);
    expect(canHandOver(playing({ paused: true }), true)).toBe(false);
    expect(canHandOver(playing({ runway: 3.9 }), true)).toBe(false);
    expect(canHandOver(playing({ active: false }), true)).toBe(false);
    expect(canHandOver(playing({ position: 0.5 }), true)).toBe(false);
  });

  it("cuts over near the end, and where the length isn't known", () => {
    expect(canHandOver(playing({ position: 5957, duration: 6000 }), true)).toBe(true);
    expect(canHandOver(playing({ position: 5958, duration: 6000 }), true)).toBe(false);
    expect(canHandOver(playing({ duration: 0 }), true)).toBe(false);
  });
});

const MASTER = `#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1280x720
main.m3u8?PlaySessionId=p&api=1
`;

/** A variant playlist of `n` six-second segments, as Jellyfin writes one. */
function variant(n: number, length = 6): string {
  const lines = ["#EXTM3U", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-VERSION:7", `#EXT-X-TARGETDURATION:${length}`, '#EXT-X-MAP:URI="hls1/main/-1.mp4?PlaySessionId=p"'];
  for (let i = 0; i < n; i++) lines.push(`#EXTINF:${length}.000000, nodesc`, `hls1/main/${i}.mp4?PlaySessionId=p&runtimeTicks=${i * length * 1e7}`);
  lines.push("#EXT-X-ENDLIST");
  return lines.join("\r\n");
}

describe("parsePlaylist", () => {
  it("reads a master's variants and a variant's segments with where each starts", () => {
    expect(parsePlaylist(MASTER)).toEqual({ variants: ["main.m3u8?PlaySessionId=p&api=1"], segments: [] });
    const { variants, segments } = parsePlaylist(variant(3));
    expect(variants).toEqual([]);
    expect(segments.map((s) => [s.uri.split("?")[0], s.start, s.length])).toEqual([
      ["hls1/main/0.mp4", 0, 6],
      ["hls1/main/1.mp4", 6, 6],
      ["hls1/main/2.mp4", 12, 6],
    ]);
  });

  it("never takes the initialisation file, a comment or a line with no length for a segment", () => {
    const { segments } = parsePlaylist('#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\nstray.mp4\n#EXTINF:bad,\nnolength.mp4\n#EXTINF:4.5,\n\n  a.mp4  \n');
    expect(segments).toEqual([{ uri: "a.mp4", start: 0, length: 4.5 }]);
  });
});

describe("primePlan", () => {
  const segs = parsePlaylist(variant(100)).segments;
  const names = (uris: string[]): string[] => uris.map((u) => u.split("?")[0]!.replace("hls1/main/", ""));

  it("asks for the first two segments, then the one before the place: the order mpv's reader needs them in", () => {
    // Six-second segments: 310 s is in segment 51, and the encode is left
    // running from segment 50.
    const plan = primePlan(segs, 310)!;
    expect(names(plan.uris)).toEqual(["0.mp4", "1.mp4", "50.mp4"]);
    expect(plan.from).toBe(300);
    // mpv sent into segment 50 opens at the keyframe after it.
    expect(plan.opens).toBe(306);
  });

  it("never asks for the initialisation file, nor for a segment twice", () => {
    for (const place of [0, 5, 11, 13, 17, 19, 310, 5000]) {
      const plan = primePlan(segs, place)!;
      expect(plan.uris.some((u) => u.includes("-1.mp4"))).toBe(false);
      expect(new Set(plan.uris).size).toBe(plan.uris.length);
    }
  });

  it("near the top the first two are the place, and the encode runs on from them", () => {
    expect(primePlan(segs, 3)).toEqual({ uris: segs.slice(0, 2).map((s) => s.uri), from: 0, opens: 0, longest: 6 });
    expect(names(primePlan(segs, 13)!.uris)).toEqual(["0.mp4", "1.mp4"]);
    expect(primePlan(segs, 13)!.from).toBe(0);
    // The first place that needs a third request: segment 3, primed from 2.
    const plan = primePlan(segs, 18)!;
    expect(names(plan.uris)).toEqual(["0.mp4", "1.mp4", "2.mp4"]);
    expect(plan.from).toBe(12);
  });

  it("a place past the end is the last segment; a playlist with none has no plan", () => {
    const plan = primePlan(segs, 99_999)!;
    expect(names(plan.uris)).toEqual(["0.mp4", "1.mp4", "98.mp4"]);
    expect(plan.opens).toBe(594);
    expect(primePlan([], 10)).toBeNull();
    expect(primePlan(segs.slice(0, 1), 300)).toEqual({ uris: [segs[0]!.uri], from: 0, opens: 0, longest: 6 });
  });
});

describe("primeEncode", () => {
  const BASE = "http://jf.test:8096/videos/m1/";
  const asked = (): Array<{ url: string; range: string | null; userAgent: string }> =>
    invokeCalls("jf_stream_get").map((c) => c.args as any);

  beforeEach(() => resetTauri());

  /** A server that answers the playlists, and each segment with `segment(n)`. */
  function serve(segment: (n: number) => any = () => ({ status: 206, text: null })): void {
    onInvoke("jf_stream_get", async ({ url }: { url: string }) => {
      if (url.includes("master.m3u8")) return { status: 200, url, text: MASTER };
      if (url.includes("main.m3u8")) return { status: 200, url, text: variant(100) };
      return segment(Number(/main\/(-?\d+)\.mp4/.exec(url)![1]));
    });
  }

  it("reads the master and its one variant, then asks one byte of each segment in order, all with mpv's User-Agent", async () => {
    serve();
    expect(await primeEncode(`${BASE}master.m3u8?PlaySessionId=p`, 310)).toEqual({ from: 300, opens: 306, longest: 6 });
    const calls = asked();
    expect(calls.map((c) => c.url.replace(BASE, "").split("&")[0])).toEqual([
      "master.m3u8?PlaySessionId=p",
      "main.m3u8?PlaySessionId=p",
      "hls1/main/0.mp4?PlaySessionId=p",
      "hls1/main/1.mp4?PlaySessionId=p",
      "hls1/main/50.mp4?PlaySessionId=p",
    ]);
    expect(calls.map((c) => c.range)).toEqual([null, null, "bytes=0-0", "bytes=0-0", "bytes=0-0"]);
    expect(PRIMER_USER_AGENT).toBe("libmpv");
    expect(calls.every((c) => c.userAgent === PRIMER_USER_AGENT)).toBe(true);
  });

  it("asks for each segment only once the one before has been answered", async () => {
    const gates: Array<() => void> = [];
    serve(() => new Promise((r) => gates.push(() => r({ status: 206, text: null }))));
    const done = primeEncode(`${BASE}master.m3u8`, 310);
    for (let i = 0; i < 10; i++) await Promise.resolve();
    expect(asked().filter((c) => c.range).length).toBe(1);
    gates.shift()!();
    for (let i = 0; i < 10; i++) await Promise.resolve();
    expect(asked().filter((c) => c.range).length).toBe(2);
    gates.shift()!();
    for (let i = 0; i < 10; i++) await Promise.resolve();
    gates.shift()!();
    expect(await done).toEqual({ from: 300, opens: 306, longest: 6 });
  });

  it("a playlist that is itself the variant needs no second read", async () => {
    onInvoke("jf_stream_get", async ({ url }: { url: string }) =>
      url.includes(".m3u8") ? { status: 200, url, text: variant(100) } : { status: 200, text: null }
    );
    expect(await primeEncode(`${BASE}main.m3u8`, 3)).toEqual({ from: 0, opens: 0, longest: 6 });
    expect(asked()).toHaveLength(3);
  });

  it("resolves segments against the address that answered, after a redirect", async () => {
    onInvoke("jf_stream_get", async ({ url }: { url: string }) =>
      url.includes(".m3u8") ? { status: 200, url: "http://jf.test:8096/moved/main.m3u8", text: variant(4) } : { status: 206, text: null }
    );
    await primeEncode(`${BASE}main.m3u8`, 0);
    expect(asked()[1]!.url.startsWith("http://jf.test:8096/moved/hls1/main/0.mp4")).toBe(true);
  });

  it("says the playlist failed when it can't be had or read: no backend command, a refusal, two variants, no segments", async () => {
    // No handler: the bridge rejects, as a backend without the command would.
    expect(await primeEncode(`${BASE}master.m3u8`, 310)).toEqual({ failed: "playlist" });
    onInvoke("jf_stream_get", { status: 404, text: null });
    expect(await primeEncode(`${BASE}master.m3u8`, 310)).toEqual({ failed: "playlist" });
    onInvoke("jf_stream_get", { status: 200, text: `${MASTER}#EXT-X-STREAM-INF:BANDWIDTH=1\nlow.m3u8\n` });
    expect(await primeEncode(`${BASE}master.m3u8`, 310)).toEqual({ failed: "playlist" });
    onInvoke("jf_stream_get", { status: 200, text: "#EXTM3U\n" });
    expect(await primeEncode(`${BASE}master.m3u8`, 310)).toEqual({ failed: "playlist" });
    // A segment's answer has no text: never taken for a playlist.
    onInvoke("jf_stream_get", { status: 200, text: null });
    expect(await primeEncode(`${BASE}master.m3u8`, 310)).toEqual({ failed: "playlist" });
  });

  it("says a segment failed when one is refused or never answered, and asks for none after it", async () => {
    serve((n) => (n === 1 ? { status: 500, text: null } : { status: 206, text: null }));
    expect(await primeEncode(`${BASE}master.m3u8`, 310)).toEqual({ failed: "segment" });
    expect(asked().filter((c) => c.range)).toHaveLength(2);
    resetTauri();
    serve(() => {
      throw "offline|Server unreachable";
    });
    expect(await primeEncode(`${BASE}master.m3u8`, 310)).toEqual({ failed: "segment" });
  });

  it("asks for nothing more once it is no longer wanted", async () => {
    let alive = true;
    onInvoke("jf_stream_get", async ({ url }: { url: string }) => {
      if (url.includes("master.m3u8")) return { status: 200, url, text: MASTER };
      if (url.includes("main.m3u8")) return { status: 200, url, text: variant(100) };
      alive = false; // given up while the first segment was being asked for
      return { status: 206, text: null };
    });
    await primeEncode(`${BASE}master.m3u8`, 310, () => alive);
    expect(asked().filter((c) => c.range)).toHaveLength(1);
  });
});

describe("standbyTarget", () => {
  it("opens the second player five seconds ahead of the picture before one has been timed", () => {
    expect(standbyTarget(600, 594, null)).toBe(605);
  });

  it("then what the last one took and two seconds, between three and ten", () => {
    expect(standbyTarget(600, 594, 2.5)).toBe(604.5);
    expect(standbyTarget(600, 594, 0.2)).toBe(603);
    expect(standbyTarget(600, 594, 30)).toBe(610);
  });

  it("never before half a second past where it can be opened", () => {
    expect(standbyTarget(600, 606, null)).toBe(606.5);
    expect(standbyTarget(600, 604.5, null)).toBe(605);
    expect(standbyTarget(600, 604.6, null)).toBeCloseTo(605.1);
  });

  it("goes by the figures the plan gives", () => {
    expect([STANDBY_LEAD_FLOOR, STANDBY_LEAD, STANDBY_LEAD_UNTIMED, STANDBY_CLEAR]).toEqual([3, 10, 5, 0.5]);
  });
});

describe("reachBack", () => {
  it("one segment, to the keyframe before the place, and never to before the encode", () => {
    expect(reachBack(330, { from: 300, longest: 6 })).toBe(6);
    expect(reachBack(306, { from: 300, longest: 10.4 })).toBeCloseTo(5.9);
    // Cut over before the picture got to it; at the top there is nothing before.
    expect(reachBack(298, { from: 300, longest: 6 })).toBe(0);
    expect(reachBack(5, { from: 0, longest: 6 })).toBe(5);
  });
});

describe("readyingVerdict", () => {
  const look = (over: Partial<ReadyingLook> = {}): ReadyingLook => ({
    climb: false,
    ready: false,
    opens: null,
    // Without a second player, the readied stream is loaded.
    standby: "failed",
    forMs: 3000,
    lastPosition: 599,
    sinceLastMs: 1000,
    ...over,
  });

  it("waits while the stream is being readied and the picture plays on", () => {
    expect(readyingVerdict(look(), playing())).toBe("wait");
    expect(readyingVerdict(look({ climb: true }), playing())).toBe("wait");
  });

  it("loads a ready stream once the picture is where it can be opened, and waits until then", () => {
    expect(readyingVerdict(look({ ready: true, opens: 594 }), playing())).toBe("load");
    expect(readyingVerdict(look({ ready: true, opens: 600 }), playing())).toBe("load");
    expect(readyingVerdict(look({ ready: true, opens: 603 }), playing())).toBe("wait");
    expect(readyingVerdict(look({ ready: true, opens: null }), playing())).toBe("load");
  });

  it("drops the move when the viewer pauses, jumps either way, or playback ends", () => {
    for (const climb of [false, true]) {
      expect(readyingVerdict(look({ climb, ready: true, opens: 0 }), playing({ paused: true }))).toBe("drop");
      expect(readyingVerdict(look({ climb }), playing({ active: false }))).toBe("drop");
      expect(readyingVerdict(look({ climb }), playing({ position: 599 + 1 + SEEK_JUMP + 0.1 }))).toBe("drop");
      expect(readyingVerdict(look({ climb }), playing({ position: 597 }))).toBe("drop");
    }
    // Double speed, and a picture standing still, are not jumps.
    expect(readyingVerdict(look(), playing({ position: 601 }))).toBe("wait");
    expect(readyingVerdict(look(), playing({ position: 599 }))).toBe("wait");
    // A late tick is measured against the time it covers.
    expect(readyingVerdict(look({ sinceLastMs: 10_000 }), playing({ position: 609 }))).toBe("wait");
    expect(SEEK_JUMP).toBe(POLICY_NUMBERS.seekJump![0]);
  });

  it("a step down cuts over the moment the old stream stalls or runs out of read-ahead; a climb is given up", () => {
    expect(readyingVerdict(look(), playing({ buffering: true }))).toBe("cut");
    expect(readyingVerdict(look(), playing({ runway: RUN_DRY - 0.1 }))).toBe("cut");
    expect(readyingVerdict(look(), playing({ runway: RUN_DRY }))).toBe("wait");
    expect(readyingVerdict(look({ climb: true }), playing({ buffering: true }))).toBe("giveUp");
    expect(readyingVerdict(look({ climb: true }), playing({ runway: 1 }))).toBe("giveUp");
    // Even one that is ready: the line it was made on is gone.
    expect(readyingVerdict(look({ climb: true, ready: true, opens: 0 }), playing({ buffering: true }))).toBe("giveUp");
  });

  it("has a second player line up on a ready stream at once, wherever the picture is, and then waits for it", () => {
    for (const climb of [false, true]) {
      for (const from of [594, 603, null]) {
        expect(readyingVerdict(look({ climb, ready: true, from, standby: "none" }), playing())).toBe("lineUp");
        expect(readyingVerdict(look({ climb, ready: true, from, standby: "liningUp" }), playing())).toBe("wait");
      }
      expect(readyingVerdict(look({ climb, standby: "none" }), playing())).toBe("wait");
    }
  });

  it("a step down that runs dry with a second player lining up waits for it; a climb is given up", () => {
    for (const dry of [{ buffering: true }, { runway: 0 }]) {
      expect(readyingVerdict(look({ ready: true, opens: 594, standby: "liningUp" }), playing(dry))).toBe("wait");
      expect(readyingVerdict(look({ ready: true, opens: 594, standby: "none" }), playing(dry))).toBe("cut");
      expect(readyingVerdict(look({ ready: true, opens: 594, standby: "failed" }), playing(dry))).toBe("cut");
      expect(readyingVerdict(look({ climb: true, ready: true, opens: 594, standby: "liningUp" }), playing(dry))).toBe("giveUp");
    }
  });

  it("the limits, and a pause, a jump or a stop, count with a second player lining up too", () => {
    const up = { ready: true, opens: 594, standby: "liningUp" as const };
    expect(readyingVerdict(look({ ...up, climb: true, forMs: CLIMB_LIMIT }), playing())).toBe("giveUp");
    expect(readyingVerdict(look({ ...up, forMs: HAND_OVER_RUNWAY * 1000 }), playing())).toBe("cut");
    expect(readyingVerdict(look(up), playing({ paused: true }))).toBe("drop");
    expect(readyingVerdict(look(up), playing({ position: 700 }))).toBe("drop");
    expect(readyingVerdict(look(up), playing({ active: false }))).toBe("drop");
  });

  it("gives a climb thirty seconds and a step down the read-ahead the policy made it with", () => {
    expect(CLIMB_LIMIT).toBe(30_000);
    expect(readyingVerdict(look({ climb: true, forMs: 29_999 }), playing())).toBe("wait");
    expect(readyingVerdict(look({ climb: true, forMs: 30_000 }), playing())).toBe("giveUp");
    expect(readyingVerdict(look({ forMs: 30_000 }), playing())).toBe("wait");
    expect(readyingVerdict(look({ forMs: HAND_OVER_RUNWAY * 1000 }), playing())).toBe("cut");
    // The policy and the player go by the one figure.
    expect(POLICY_NUMBERS.handOverRunwayMPV).toEqual([HAND_OVER_RUNWAY]);
  });
});
