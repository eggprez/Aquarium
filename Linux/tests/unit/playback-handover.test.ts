// src/playback.ts `moveQuality`: a quality move of Auto's own, handed over —
// the new stream asked for a little ahead of the picture and its encode
// started while the old one plays on, then loaded — or cut over as every
// move used to be. And everything that can happen while a stream is being
// readied: each must leave no stale load and no stray encode on the server.
//
// The backend is the mocked bridge: `jf_stream_get` answers the playlists and
// the segments (held back until a test lets them go), `player_play` records
// what mpv was given. What a real server and a real mpv do with it is on the
// manual checklist (TESTING.md).
import { afterEach, describe, expect, it, vi } from "vitest";
import { clearInvokeCalls, invokeCalls, mockJellyfin, onInvoke, type JfArgs } from "../helpers/tauri";
import { SERVER, boot, download, lastPlay, movie, playbackInfos, plays, recordEvents, settle, status, teardown } from "../helpers/playback";

afterEach(teardown);

const FILM = 6000;
/** A 1080p file, so Auto's top is the 16 Mbps rung and nothing is a copy. */
const film = (id = "m1") =>
  movie(id, { MediaSources: [{ Id: `ms-${id}`, Bitrate: 30_000_000, MediaStreams: [{ Type: "Video", Width: 1920, Height: 1080 }] }] });

let sessions = 0;
/** PlaybackInfo with a play session of its own each time, and the DELETE that stops an encode. */
function server(opts: { fail?: () => boolean; hold?: Array<() => void> } = {}): void {
  sessions = 0;
  mockJellyfin([
    [
      /^\/Items\/[^/]+\/PlaybackInfo/,
      async (a: JfArgs) => {
        if (opts.hold) await new Promise<void>((r) => opts.hold!.push(r));
        if (opts.fail?.()) return { __status: 500, body: null };
        const itemId = a.path.split("/")[2]!;
        const n = ++sessions;
        return {
          PlaySessionId: `ps-${n}`,
          MediaSources: [
            { Id: `ms-${itemId}`, Container: "mkv", TranscodingUrl: `/videos/${itemId}/master.m3u8?VideoBitrate=${a.body.MaxStreamingBitrate}&PlaySessionId=ps-${n}` },
          ],
        };
      },
    ],
    [/^\/Videos\/ActiveEncodings/, { __status: 204 }],
  ]);
}

/** The encodes the app asked the server to stop, by play session. */
const stopped = (): string[] =>
  invokeCalls("jf_request")
    .filter((c) => c.args.method === "DELETE" && /ActiveEncodings/.test(c.args.path))
    .map((c) => new URLSearchParams(c.args.path.split("?")[1]).get("playSessionId")!);

const variant = (): string => {
  const lines = ["#EXTM3U"];
  for (let i = 0; i < 1000; i++) lines.push("#EXTINF:6.0,", `hls1/main/${i}.mp4?PlaySessionId=x`);
  return lines.join("\n");
};

/** Segment requests waiting for an answer; `answer()` lets the oldest go. */
let waiting: Array<(a: any) => void> = [];
const segmentsAsked = (): string[] =>
  invokeCalls("jf_stream_get")
    .filter((c) => c.args.range)
    .map((c) => /main\/(\d+)\.mp4/.exec(c.args.url)![1]!);

/** The stream side of the server. With `held`, segments wait for `answer()`. */
function streams(held = false, segmentStatus = 206): void {
  waiting = [];
  onInvoke("jf_stream_get", async ({ url, range }: { url: string; range: string | null }) => {
    if (url.includes("master.m3u8")) return { status: 200, url, text: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?PlaySessionId=x\n" };
    if (!range) return { status: 200, url, text: variant() };
    if (!held) return { status: segmentStatus, text: null };
    return new Promise((r) => waiting.push(r));
  });
}
async function answer(n = 1, a: any = { status: 206, text: null }): Promise<void> {
  for (let i = 0; i < n; i++) {
    waiting.shift()!(a);
    await settle();
  }
}

let pos = 0;
/** A status tick of a picture playing on with `runway` seconds read ahead. */
function tick(fields: Record<string, any> = {}, runway = 30): void {
  status({ position: pos, buffered: pos + runway, duration: FILM, paused: false, buffering: false, ...fields });
}
/** Play on for `seconds`, a tick a second. */
async function playOn(seconds: number, fields: Record<string, any> = {}, runway = 30): Promise<void> {
  for (let i = 0; i < seconds; i++) {
    await vi.advanceTimersByTimeAsync(1000);
    pos += 1;
    tick(fields, runway);
  }
}

/** A film playing at 16 Mbps, ten minutes in, its picture moving. */
async function playing(config: Record<string, any> = {}, opts: Parameters<typeof server>[0] = {}) {
  // Several of these tests start over more than once; each start counts its
  // own requests.
  clearInvokeCalls();
  const booted = await boot({ config });
  server(opts);
  streams();
  await booted.pb.playItem(film(), { maxBitrate: 16_000_000, startSeconds: 600 }, { stream: true });
  pos = 600;
  tick();
  await playOn(3);
  return booted;
}

const AUTO = { inherited: true, quiet: true };

describe("a move handed over", () => {
  it("asks for the new stream ahead of the picture, readies it while the old one plays, then loads it where the picture is", async () => {
    const { pb } = await playing();
    streams(true);
    const seen = recordEvents("aquarium-player-started");
    let outcome: string | null = null;
    void pb.moveQuality(5_000_000, AUTO, { climb: false }).then((o) => (outcome = o));
    await settle();

    // Asked for ten seconds ahead (nothing timed yet), at the new rung.
    expect(playbackInfos().at(-1)!.body).toMatchObject({ MaxStreamingBitrate: 5_000_000, StartTimeTicks: 613 * 1e7 });
    // The old stream is not touched while the new one is readied.
    expect(plays()).toHaveLength(1);
    expect(segmentsAsked()).toEqual(["0"]);
    await playOn(2);
    await answer();
    expect(segmentsAsked()).toEqual(["0", "1"]);
    await playOn(2);
    await answer();
    // 613 s is in segment 102; the encode is left running from 101.
    expect(segmentsAsked()).toEqual(["0", "1", "101"]);
    expect(plays()).toHaveLength(1);
    expect(outcome).toBeNull();
    await playOn(2);
    await answer();

    // Ready, and the picture (609 s) is past where the encode runs from (606 s).
    expect(outcome).toBe("made");
    expect(plays()).toHaveLength(2);
    expect(lastPlay()).toMatchObject({
      url: `${SERVER}/videos/m1/master.m3u8?VideoBitrate=5000000&PlaySessionId=ps-2`,
      start_seconds: 609,
      user_agent: "libmpv",
      ctx: { play_session_id: "ps-2", play_method: "Transcode" },
    });
    // One PlaybackInfo for the move, not a second at the swap.
    expect(playbackInfos()).toHaveLength(2);
    expect(seen.map((e) => e.detail)).toEqual([{ inherited: true, continuation: true }]);
    expect(pb.getQualityState()!.current).toBe(5_000_000);
    // The stream playing is the one readied: its encode is not stopped.
    expect(stopped()).toEqual([]);
  });

  it("waits for the picture to reach where the encode runs from before loading", async () => {
    const { pb } = await playing();
    // Read-ahead of 60 s and nothing timed: asked ten seconds ahead, at
    // 613 s; primed from segment 101, which starts at 606 s.
    let outcome: string | null = null;
    void pb.moveQuality(5_000_000, AUTO, { climb: true }).then((o) => (outcome = o));
    await settle();
    // Ready at once (the segments are answered straight away), at 603 s.
    expect(outcome).toBeNull();
    expect(plays()).toHaveLength(1);
    await playOn(2);
    expect(plays()).toHaveLength(1);
    await playOn(1);
    await settle();
    expect(outcome).toBe("made");
    expect(lastPlay().start_seconds).toBe(606);
  });

  it("times the readying, and asks the next one nearer for it", async () => {
    const { pb } = await playing();
    streams(true);
    const first = pb.moveQuality(5_000_000, AUTO, { climb: false });
    await settle();
    await playOn(1);
    await answer(3);
    await playOn(4);
    expect(await first).toBe("made");
    // One second to ready: the next is asked five seconds ahead, the nearest
    // it ever is, of where the picture stands.
    pos = 700;
    tick();
    await playOn(2);
    streams();
    void pb.moveQuality(2_500_000, AUTO, { climb: false });
    await settle();
    expect(playbackInfos().at(-1)!.body.StartTimeTicks).toBe(707 * 1e7);
  });

  it("keeps the soundtrack and the rung's picture size, as a cut does", async () => {
    const { pb } = await playing();
    void pb.moveQuality(5_000_000, AUTO, { climb: false });
    await settle();
    const body = playbackInfos().at(-1)!.body;
    expect(body.EnableDirectPlay).toBe(false);
    expect(JSON.stringify(body.DeviceProfile)).toContain("1280");
  });
});

describe("a move cut over, as before", () => {
  async function expectCut(pb: any, before: number): Promise<void> {
    expect(plays()).toHaveLength(before + 1);
    expect(lastPlay().start_seconds).toBe(pos);
    expect(lastPlay()).not.toHaveProperty("user_agent");
    expect(invokeCalls("jf_stream_get")).toHaveLength(0);
    expect(pb.getQualityState()!.current).toBe(5_000_000);
  }

  it("with the hand-over switched off in config.json", async () => {
    const { pb } = await playing({ auto_hand_over: false });
    expect(pb.handOverEnabled()).toBe(false);
    expect(await pb.moveQuality(5_000_000, AUTO, { climb: false })).toBe("cut");
    await expectCut(pb, 1);
  });

  it("is on unless switched off", async () => {
    const { pb } = await playing();
    expect(pb.handOverEnabled()).toBe(true);
  });

  it("when the picture is stalled, paused, out of read-ahead or near the end", async () => {
    for (const fields of [{ buffering: true }, { paused: true }, { buffered: 603 + 3 }, { position: 5990, buffered: 5999 }]) {
      const { pb } = await playing();
      if ("position" in fields) pos = 5990;
      tick(fields);
      expect(await pb.moveQuality(5_000_000, AUTO, { climb: false })).toBe("cut");
      await expectCut(pb, 1);
      teardown();
    }
  });

  it("when the stream is still opening: no picture of its own has moved yet", async () => {
    const { pb } = await boot();
    server();
    streams();
    await pb.playItem(film(), { maxBitrate: 16_000_000, startSeconds: 600 }, { stream: true });
    pos = 600;
    // Ticks, with read-ahead, but the position has not moved.
    tick();
    tick();
    expect(await pb.moveQuality(5_000_000, AUTO, { climb: false })).toBe("cut");
    await expectCut(pb, 1);
  });

  it("to the original: there is no encode to make ready", async () => {
    const { pb } = await playing();
    expect(await pb.moveQuality(undefined, AUTO, { climb: true })).toBe("cut");
    expect(invokeCalls("jf_stream_get")).toHaveLength(0);
    expect(plays()).toHaveLength(2);
  });

  it("when the playlist can't be had: the stream already asked for is loaded, with no second request", async () => {
    const { pb } = await playing();
    onInvoke("jf_stream_get", () => {
      throw "unknown command";
    });
    for (const climb of [false, true]) {
      const infos = playbackInfos().length;
      const n = plays().length;
      expect(await pb.moveQuality(5_000_000, AUTO, { climb })).toBe("cut");
      expect(plays()).toHaveLength(n + 1);
      expect(playbackInfos()).toHaveLength(infos + 1);
      expect(lastPlay().start_seconds).toBe(pos);
      pos += 50;
      tick();
      await playOn(2);
    }
    // The streams loaded are the ones playing: nothing is stopped.
    expect(stopped()).toEqual([]);
  });

  it("a step down whose segment is refused is cut over; a climb's is given up, and its encode stopped", async () => {
    const { pb } = await playing();
    streams(false, 500);
    expect(await pb.moveQuality(5_000_000, AUTO, { climb: false })).toBe("cut");
    expect(plays()).toHaveLength(2);
    pos += 50;
    tick();
    await playOn(2);
    expect(await pb.moveQuality(16_000_000, AUTO, { climb: true })).toBe("givenUp");
    expect(plays()).toHaveLength(2);
    expect(stopped()).toEqual(["ps-3"]);
    expect(pb.getQualityState()!.current).toBe(5_000_000);
  });
});

describe("while a stream is being readied", () => {
  /** A step down (or a climb) under way, its first segment asked for and not yet answered. */
  async function readying(climb = false, opts: Parameters<typeof server>[0] = {}) {
    const booted = await playing({}, opts);
    streams(true);
    let outcome: string | null = null;
    let failed: unknown = null;
    const move = booted.pb.moveQuality(5_000_000, AUTO, { climb });
    move.then(
      (o) => (outcome = o),
      (e) => (failed = e)
    );
    await settle();
    return { ...booted, outcome: () => outcome, failed: () => failed };
  }
  /** Nothing of the readied stream is ever loaded, however its requests end. */
  async function expectNeverLoaded(n: number): Promise<void> {
    while (waiting.length) await answer();
    await playOn(3);
    expect(plays().filter((p) => p.ctx?.play_session_id === "ps-2")).toHaveLength(0);
    expect(plays()).toHaveLength(n);
  }

  it("a step down cuts over to the stream being readied the moment the old one stalls", async () => {
    const r = await readying();
    await playOn(2);
    pos += 1;
    tick({ buffering: true }, 0);
    await settle();
    expect(r.outcome()).toBe("cut");
    expect(lastPlay()).toMatchObject({ start_seconds: 606, ctx: { play_session_id: "ps-2" }, user_agent: "libmpv" });
    expect(playbackInfos()).toHaveLength(2);
    // The requests still out come back to a stream that is playing: it is
    // not stopped, and not loaded twice.
    while (waiting.length) await answer();
    expect(plays()).toHaveLength(2);
    expect(stopped()).toEqual([]);
  });

  it("a step down cuts over when the read-ahead runs out, and after forty seconds", async () => {
    const a = await readying();
    await playOn(1, {}, 1.5);
    await settle();
    expect(a.outcome()).toBe("cut");
    teardown();
    const b = await readying();
    await playOn(39);
    expect(b.outcome()).toBeNull();
    await playOn(1);
    await settle();
    expect(b.outcome()).toBe("cut");
    expect(lastPlay().ctx.play_session_id).toBe("ps-2");
  });

  it("a step down out of read-ahead before the server has answered cuts over with a request of its own", async () => {
    const hold: Array<() => void> = [];
    const booted = await boot();
    server({ hold });
    streams();
    const first = booted.pb.playItem(film(), { maxBitrate: 16_000_000, startSeconds: 600 }, { stream: true });
    await settle();
    hold.shift()!();
    await first;
    pos = 600;
    tick();
    await playOn(3);
    let outcome: string | null = null;
    void booted.pb.moveQuality(5_000_000, AUTO, { climb: false }).then((o) => (outcome = o));
    await settle();
    expect(hold).toHaveLength(1);
    pos += 1;
    tick({ buffering: true }, 0);
    await settle();
    // The cut's own request; both are then answered.
    expect(hold).toHaveLength(2);
    hold.splice(0).forEach((go) => go());
    await settle();
    expect(outcome).toBe("cut");
    expect(plays()).toHaveLength(2);
    // The stream nobody will play is let go, whichever of the two it was.
    const playingNow = lastPlay().ctx.play_session_id;
    expect(stopped()).toEqual([playingNow === "ps-2" ? "ps-3" : "ps-2"]);
    expect(invokeCalls("jf_stream_get")).toHaveLength(0);
  });

  it("a climb is given up when the old stream stalls, runs low, or thirty seconds pass: nothing is cut", async () => {
    for (const end of [
      async () => {
        pos += 1;
        tick({ buffering: true });
      },
      async () => playOn(1, {}, 1),
      async () => playOn(30),
    ]) {
      const r = await readying(true);
      await playOn(1);
      expect(r.outcome()).toBeNull();
      await end();
      await settle();
      expect(r.outcome()).toBe("givenUp");
      expect(r.pb.getQualityState()!.current).toBe(16_000_000);
      expect(stopped()).toContain("ps-2");
      await expectNeverLoaded(1);
      // Stopped again once the request that was out came back: it may have
      // started the encode after the first stop.
      expect(stopped().filter((s) => s === "ps-2").length).toBeGreaterThanOrEqual(2);
      teardown();
    }
  });

  it("pausing drops the move: the old stream plays on, the new one's encode is stopped", async () => {
    for (const climb of [false, true]) {
      const r = await readying(climb);
      await playOn(1);
      tick({ paused: true });
      await settle();
      expect(r.outcome()).toBe("dropped");
      expect(stopped()).toContain("ps-2");
      await expectNeverLoaded(1);
      teardown();
    }
  });

  it("a jump, forward or back, drops the move", async () => {
    for (const to of [900, 300]) {
      const r = await readying();
      await playOn(1);
      await vi.advanceTimersByTimeAsync(1000);
      pos = to;
      tick();
      await settle();
      expect(r.outcome()).toBe("dropped");
      expect(stopped()).toContain("ps-2");
      await expectNeverLoaded(1);
      teardown();
    }
  });

  it("the bar's pause and seek drop the move at once, before any tick says so", async () => {
    for (const press of [(pb: any) => pb.playerCtl.pauseToggle(), (pb: any) => pb.playerCtl.seek(30, false)]) {
      const r = await readying();
      await answer(2);
      await press(r.pb);
      await settle();
      expect(r.outcome()).toBe("dropped");
      // The last segment is answered before the next tick: nothing is loaded.
      await expectNeverLoaded(1);
      teardown();
    }
  });

  it("the title ending, or Stop, drops the move", async () => {
    const r = await readying();
    status({ active: false, ended: true, requested_stop: true });
    await settle();
    expect(r.outcome()).toBe("dropped");
    expect(stopped()).toContain("ps-2");
    while (waiting.length) await answer();
    expect(plays()).toHaveLength(1);
  });

  it("a second move takes the first one's place", async () => {
    const r = await readying();
    let second: string | null = null;
    void r.pb.moveQuality(2_500_000, AUTO, { climb: false }).then((o) => (second = o));
    await settle();
    expect(r.outcome()).toBe("overtaken");
    expect(stopped()).toEqual(["ps-2"]);
    // The first one's request, then the second's three.
    await answer(4);
    await playOn(6);
    await settle();
    expect(second).toBe("made");
    expect(plays()).toHaveLength(2);
    expect(lastPlay().ctx.play_session_id).toBe("ps-3");
    expect(r.pb.getQualityState()!.current).toBe(2_500_000);
  });

  it("a rung picked by hand takes its place, and is a cut", async () => {
    const r = await readying();
    await r.pb.switchQuality(10_000_000);
    expect(r.outcome()).toBe("overtaken");
    expect(stopped()).toContain("ps-2");
    expect(lastPlay()).toMatchObject({ ctx: { play_session_id: "ps-3" } });
    expect(lastPlay()).not.toHaveProperty("user_agent");
    await expectNeverLoaded(2);
    expect(r.pb.getQualityState()!.current).toBe(10_000_000);
  });

  it("another soundtrack, another title, the downloaded copy, a channel and the sync test each take its place", async () => {
    const starts: Array<(pb: any, state: any) => Promise<unknown>> = [
      (pb) => pb.switchStreamAudio(3),
      (pb) => pb.playItem(film("m2"), {}, { stream: true, inherited: true }),
      async (pb, state) => {
        state.downloads = [download("m1")];
        return pb.playLocal(download("m1"));
      },
      (pb) => pb.playChannelUrl({ Id: "c1", Name: "One", StreamUrl: "http://tv.test/1" }),
      (pb) => pb.playSyncTest(24),
    ];
    for (const start of starts) {
      const r = await readying();
      onInvoke("resolve_stream", "http://tv.test/1");
      onInvoke("sync_test_clip", "/clips/24.mp4");
      const n = plays().length;
      await start(r.pb, r.state);
      await settle();
      expect(r.outcome()).toBe("overtaken");
      expect(stopped()).toContain("ps-2");
      while (waiting.length) await answer();
      await settle();
      expect(plays().filter((p) => p.ctx?.play_session_id === "ps-2")).toHaveLength(0);
      expect(plays()).toHaveLength(n + 1);
      teardown();
    }
  });

  it("turning Auto off takes its place: the move was Auto's", async () => {
    const r = await readying();
    r.pb.setAdaptiveEnabled(false);
    await settle();
    expect(r.outcome()).toBe("overtaken");
    expect(stopped()).toContain("ps-2");
    await expectNeverLoaded(1);
  });

  it("a server that can't be asked leaves the old stream playing", async () => {
    let fail = false;
    const booted = await playing({}, { fail: () => fail });
    fail = true;
    expect(await booted.pb.moveQuality(5_000_000, AUTO, { climb: false })).toBe("notMade");
    expect(plays()).toHaveLength(1);
    expect(booted.pb.getQualityState()!.current).toBe(16_000_000);
    expect(document.querySelector(".dialog")).toBeNull();
    expect(stopped()).toEqual([]);
  });

  it("a readied stream mpv then can't open fails as a cut's does", async () => {
    const r = await readying();
    onInvoke("player_play", () => {
      throw "mpv said no";
    });
    await answer(3);
    await playOn(4);
    await settle();
    expect(r.outcome()).toBeNull();
    expect(String((r.failed() as any)?.message ?? r.failed())).toContain("mpv said no");
  });
});
