// src/main.ts: what the player bar's pills open. A card (Info, Audio,
// Subtitles, Quality, More) is drawn in `#player-cards`, above the bar,
// through a hole of its own shape the backend leaves in the video; a strip (Up Next, Channels,
// Chapters, Picture, the delays) is drawn inside the bar itself.
import { afterEach, describe, expect, it, vi } from "vitest";
import { emitEvent, flush, invokeCalls, onInvoke } from "../helpers/tauri";
import {
  bootPlayer,
  buttonNamed,
  CHANNEL,
  click,
  EP1,
  EP3,
  EPISODE,
  fakeTimers,
  MOVIE,
  propSets,
  sendTracks,
  settle,
  startPlaying,
  teardownShell,
  toasts,
} from "../helpers/main-shell";

afterEach(teardownShell);

const $ = (id: string): HTMLElement => document.getElementById(id)!;
const texts = (root: ParentNode | null, sel: string): string[] => [...(root?.querySelectorAll(sel) ?? [])].map((n) => n.textContent ?? "");

// ---------- Cards, in the band above the bar ----------

function card(): HTMLElement | null {
  return document.querySelector("#player-cards .pb-card");
}

function openCard(btn: string): HTMLElement {
  click($(btn));
  return card()!;
}

/** Every row as [title, detail]. */
function rows(): Array<[string, string]> {
  return [...(card()?.querySelectorAll(".pb-card-row") ?? [])].map((r) => [
    r.querySelector(".pb-card-title")!.textContent ?? "",
    r.querySelector(".pb-card-detail")?.textContent ?? "",
  ]);
}

function rowTitles(): string[] {
  return rows().map((r) => r[0]);
}

function row(title: string): HTMLButtonElement {
  const hit = [...card()!.querySelectorAll<HTMLButtonElement>(".pb-card-row")].find((r) => r.querySelector(".pb-card-title")!.textContent === title);
  if (!hit) throw new Error(`no row titled "${title}"`);
  return hit;
}

function pickRow(title: string): void {
  click(row(title));
}

/** The ticked rows' titles; each carries the tick as well as the class. */
function ticked(): string[] {
  const sel = [...(card()?.querySelectorAll(".pb-card-row.selected") ?? [])];
  for (const r of sel) expect(r.querySelector(".pb-card-tick")).not.toBeNull();
  expect(card()?.querySelectorAll(".pb-card-tick").length ?? 0).toBe(sel.length);
  return sel.map((r) => r.querySelector(".pb-card-title")!.textContent ?? "");
}

function cardNotes(): string[] {
  return texts(card(), ".pb-card-note");
}

function chips(): string[] {
  return texts(card(), ".pb-chip");
}

function chipsOn(): string[] {
  return texts(card(), ".pb-chip.on");
}

function pickChip(label: string): void {
  click(buttonNamed(label, card()!));
}

/** A card reached through a row of the More card. */
function openFromMore(title: string): HTMLElement {
  openCard("pb-more");
  pickRow(title);
  return card()!;
}

/** The pills lit as open. */
function litPills(): string[] {
  return [...$("player-bar").querySelectorAll(".pb-pill.on")].map((p) => p.id).filter((id) => id !== "pb-fill");
}

describe("card and strip frames", () => {
  it("keeps an open card over its pill and inside the window when the window is tiled", async () => {
    let resized = (): void => {};
    const RealObserver = globalThis.ResizeObserver;
    const realWidth = window.innerWidth;
    (globalThis as any).ResizeObserver = class {
      constructor(private cb: () => void) {}
      observe(target: Element) {
        if (target.id === "player-cards") resized = () => this.cb();
      }
      unobserve() {}
      disconnect() {}
    };
    let pill = 1200;
    const rect = vi.spyOn(HTMLElement.prototype, "getBoundingClientRect").mockImplementation(function (this: HTMLElement) {
      const [left, width] = this.id === "pb-more" ? [pill, 40] : this.classList.contains("pb-card") ? [0, 340] : [0, 0];
      return { left, top: 0, right: left + width, bottom: 0, width, height: 0, x: left, y: 0, toJSON() {} } as DOMRect;
    });
    try {
      window.innerWidth = 1440;
      await startPlaying();
      const c = openCard("pb-more");
      expect(c.style.marginLeft).toBe("1050px"); // centred on the pill
      window.innerWidth = 720;
      pill = 640;
      resized();
      expect(c.style.marginLeft).toBe("360px"); // 20px from the right edge
    } finally {
      rect.mockRestore();
      window.innerWidth = realWidth;
      globalThis.ResizeObserver = RealObserver;
    }
  });

  it("opens one card at a time above the bar, with its title and a Close, and cuts only the card's own shape out of the picture", async () => {
    await startPlaying();
    let cardTop = 412.2;
    // jsdom lays nothing out; give the card a place for the backend to cut.
    const rect = vi.spyOn(HTMLElement.prototype, "getBoundingClientRect").mockImplementation(function (this: HTMLElement) {
      // The strip the card sits in is as wide as the window; the card isn't.
      const [left, top, width, height] = this.id === "player-cards" ? [0, 400, 1440, 324.2]
        : this.classList.contains("pb-card") ? [900.4, cardTop, 340, 712 - cardTop] : [0, 0, 0, 0];
      return { left, top, right: left + width, bottom: top + height, width, height, x: left, y: top, toJSON() {} } as DOMRect;
    });
    try {
      const holes = () => invokeCalls("player_set_card_hole").map((c) => c.args.hole);
      const hole = { x: 900, y: 412, w: 340, h: 300, radius: 0 };
      const c = openCard("pb-subs");
      // Outside the bar, which clips its content.
      expect(c.parentElement).toBe($("player-cards"));
      expect($("player-cards").parentElement).toBe(document.body);
      expect($("player-bar").contains(c)).toBe(false);
      expect($("player-cards").classList.contains("hidden")).toBe(false);
      expect(c.dataset.card).toBe("subs");
      expect(c.getAttribute("role")).toBe("dialog");
      expect(c.getAttribute("aria-label")).toBe("Subtitles");
      expect(c.querySelector(".pb-card-head h4")!.textContent).toBe("Subtitles");
      expect(litPills()).toEqual(["pb-subs"]);
      expect(holes()).toEqual([hole]);
      openCard("pb-audio");
      expect(document.querySelectorAll(".pb-card")).toHaveLength(1);
      expect(card()!.dataset.card).toBe("audio");
      expect(litPills()).toEqual(["pb-audio"]);
      // One card for another in the same place: nothing to say.
      expect(holes()).toEqual([hole]);
      // The window made taller moves the card, and the hole with it.
      cardTop = 462.2;
      window.dispatchEvent(new Event("resize"));
      const moved = { ...hole, y: 462, h: 250 };
      expect(holes()).toEqual([hole, moved]);
      cardTop = 412.2;
      window.dispatchEvent(new Event("resize"));
      expect(holes()).toEqual([hole, moved, hole]);
      // The same pill again closes it: the picture comes back over the card
      // first, and the card is taken away once it has.
      click($("pb-audio"));
      expect(litPills()).toEqual([]);
      expect(holes()).toEqual([hole, moved, hole, null]);
      await flush();
      expect(card()).toBeNull();
      expect($("player-cards").classList.contains("hidden")).toBe(true);
      openCard("pb-audio");
      expect(holes()).toEqual([hole, moved, hole, null, hole]);
      click(card()!.querySelector(".pb-card-close")!);
      await flush();
      expect(card()).toBeNull();
      expect(holes()).toEqual([hole, moved, hole, null, hole, null]);
    } finally {
      rect.mockRestore();
    }
  });

  it("opens the episodes as a card like any other, and nothing over the bar's own controls", async () => {
    await startPlaying();
    const c = openCard("pb-episodes");
    expect(c.parentElement).toBe($("player-cards"));
    expect(c.dataset.card).toBe("episodes");
    expect(c.querySelector("h4")!.textContent).toBe("Up Next");
    expect(litPills()).toEqual(["pb-episodes"]);
    openCard("pb-audio");
    expect(document.querySelectorAll(".pb-card")).toHaveLength(1);
    expect(litPills()).toEqual(["pb-audio"]);
    // The bar holds its controls and no more, whatever is open.
    expect($("player-bar").querySelector(".pb-queue-tile, .pb-float, .pb-card")).toBeNull();
    openCard("pb-episodes");
    click($("pb-episodes"));
    await flush();
    expect(card()).toBeNull();
    expect(litPills()).toEqual([]);
  });

  it("lights the More pill for the cards it leads to", async () => {
    await startPlaying();
    openCard("pb-more");
    expect(litPills()).toEqual(["pb-more"]);
    pickRow("Subtitle and audio delay");
    expect(card()!.dataset.card).toBe("tune");
    expect(litPills()).toEqual(["pb-more"]);
    click(card()!.querySelector(".pb-card-close")!);
    expect(litPills()).toEqual([]);
  });
});

describe("audio and subtitle tracks", () => {
  it("lists each audio track by title, language or number with what it is underneath, the playing one ticked, and switches", async () => {
    await startPlaying();
    sendTracks([
      { id: 1, type: "audio", lang: "eng", selected: true, codec: "eac3", "demux-channel-count": 6, default: true },
      { id: 2, type: "audio", lang: "jpn", title: "Commentary", codec: "aac", "demux-channel-count": 2 },
      { id: 3, type: "audio", "demux-channel-count": 1, external: true },
      { id: 4, type: "audio", lang: "xx", "audio-channels": 8 },
      { id: 5, type: "audio", lang: "123", "demux-channel-count": 3, forced: true },
      { id: 6, type: "audio", lang: "und" },
    ]);
    openCard("pb-audio");
    // A tag Intl can't name (or "und", which names nothing) is shown as it
    // came; a track with no tag at all gets its number. A named track says
    // its language underneath; an unnamed one already has.
    expect(rows()).toEqual([
      ["English", "EAC3 · 5.1 · Default"],
      ["Commentary", "Japanese · AAC · Stereo"],
      ["Track 3", "Mono · External"],
      ["xx", "7.1"],
      ["123", "3 ch · Forced"],
      ["und", ""],
    ]);
    expect(ticked()).toEqual(["English"]);
    pickRow("Commentary");
    expect(invokeCalls("player_set_track").at(-1)!.args).toEqual({ kind: "audio", track: 2 });
    await flush();
    expect(card()).toBeNull();
  });

  // Regression: a transcode carries one soundtrack, so mpv's list had only
  // the one the server picked (Zootopia's English commentary) and the card
  // offered nothing else.
  it("lists every soundtrack of the file while a transcode plays, and restarts the stream on the one picked", async () => {
    const streams = [
      { Index: 0, Type: "Video" },
      { Index: 1, Type: "Audio", Language: "eng", Title: "Commentary", Codec: "ac3", Channels: 2 },
      { Index: 2, Type: "Audio", Language: "eng", Title: "English", Codec: "flac", Channels: 8 },
      { Index: 3, Type: "Audio", Language: "ita", Codec: "flac", Channels: 6, IsDefault: true },
    ];
    const shell = await bootPlayer({
      config: { audio_lang: "eng" },
      routes: [
        [
          /\/Items\/[^/]+\/PlaybackInfo/,
          (a: any) => ({
            PlaySessionId: "ps-1",
            MediaSources: [
              { Id: "ms-heat", Container: "mkv", DefaultAudioStreamIndex: 1, MediaStreams: streams, TranscodingUrl: `/videos/heat/master.m3u8?AudioStreamIndex=${a.body.AudioStreamIndex}` },
            ],
          }),
        ],
      ],
    });
    const film = { ...MOVIE, MediaSources: [{ Id: "ms-heat", DefaultAudioStreamIndex: 1, MediaStreams: streams }] };
    await shell.play(film, {}, { maxBitrate: 2_500_000 });
    // mpv sees only the transcode's one track.
    sendTracks([{ id: 1, type: "audio", lang: "eng", title: "English", selected: true }]);
    openCard("pb-audio");
    expect(rows()).toEqual([
      ["Commentary", "English · AC3 · Stereo"],
      ["English", "English · FLAC · 7.1"],
      ["Italian", "FLAC · 5.1 · Default"],
    ]);
    expect(ticked()).toEqual(["English"]);
    const infos = (): any[] => invokeCalls("jf_request").filter((c) => /PlaybackInfo/.test(c.args.path));
    expect(infos().at(-1)!.args.body.AudioStreamIndex).toBe(2);
    pickRow("Italian");
    await flush();
    await settle();
    expect(infos().at(-1)!.args.body).toMatchObject({ MediaSourceId: "ms-heat", AudioStreamIndex: 3, MaxStreamingBitrate: 2_500_000 });
    expect(invokeCalls("player_set_track")).toEqual([]);
    openCard("pb-audio");
    expect(ticked()).toEqual(["Italian"]);
  });

  it("says when no audio tracks have been reported", async () => {
    await startPlaying();
    openCard("pb-audio");
    expect(cardNotes()).toEqual(["No audio tracks reported yet."]);
    expect(rows()).toEqual([]);
  });

  it("toasts a failed switch", async () => {
    await startPlaying();
    sendTracks([{ id: 1, type: "audio", lang: "eng" }, { id: 3, type: "sub", lang: "eng" }]);
    onInvoke("player_set_track", () => Promise.reject("no player"));
    openCard("pb-audio");
    pickRow("English");
    openCard("pb-subs");
    pickRow("English");
    openCard("pb-subs");
    pickRow("Off");
    await flush();
    expect(toasts()).toEqual(["no player", "no player", "no player"]);
  });

  it("lists subtitles with Off first, ticked when none is on", async () => {
    await startPlaying();
    sendTracks([{ id: 3, type: "sub", lang: "fre", codec: "ass", forced: true }, { id: 4, type: "sub", title: "Signs" }]);
    openCard("pb-subs");
    expect(rows()).toEqual([["Off", ""], ["French", "ASS · Forced"], ["Signs", ""]]);
    expect(ticked()).toEqual(["Off"]);
    pickRow("Signs");
    expect(invokeCalls("player_set_track").at(-1)!.args).toEqual({ kind: "sub", track: 4 });
    sendTracks([{ id: 3, type: "sub", lang: "fre", selected: true }]);
    openCard("pb-subs");
    expect(ticked()).toEqual(["French"]);
    pickRow("Off");
    expect(invokeCalls("player_set_track").at(-1)!.args).toEqual({ kind: "sub", track: "no" });
  });

  it("says when the file has no subtitles, still offering Off", async () => {
    await startPlaying();
    openCard("pb-subs");
    expect(cardNotes()).toEqual(["No subtitles for this file."]);
    expect(rowTitles()).toEqual(["Off"]);
    expect(ticked()).toEqual(["Off"]);
  });
});

describe("the More card", () => {
  it("gathers speed, the sleep timer, stopping after this episode and the ways into the strips", async () => {
    await startPlaying({}, { duration: 1500, chapters: [{ time: 300, title: "Middle" }] });
    const c = openCard("pb-more");
    expect(c.querySelector(".pb-card-head h4")!.textContent).toBe("More");
    expect(texts(c, ".pb-card-section")).toEqual(["Speed", "Sleep timer", "This player"]);
    expect(chips()).toEqual(["0.5×", "0.75×", "Normal", "1.25×", "1.5×", "1.75×", "2×", "15 min", "30 min", "60 min", "90 min"]);
    expect(rows()).toEqual([
      ["Stop after this episode", "Otherwise next: Archer · Season 1: Episode 3 · The Third One"],
      ["Chapters", "2 in this file"],
      ["Subtitle and audio delay", ""],
    ]);
  });

  it("leaves Chapters out for a file with none, and says what stopping means with nothing next", async () => {
    await startPlaying({}, {}, MOVIE);
    openCard("pb-more");
    expect(rows()).toEqual([
      ["Stop after this episode", "Play this one to the end, then stop"],
      ["Subtitle and audio delay", ""],
    ]);
  });

  it("offers a channel the sleep timer and the line-up, and nothing that needs a timeline or adjusts the picture", async () => {
    const shell = await bootPlayer();
    await shell.playChannel(CHANNEL);
    const c = openCard("pb-more");
    expect(texts(c, ".pb-card-section")).toEqual(["Sleep timer"]);
    expect(chips()).toEqual(["15 min", "30 min", "60 min", "90 min"]);
    // The picture controls were removed on 2026-12-12.
    expect(rows()).toEqual([
      ["Change channel", "Page Up and Page Down step through them"],
    ]);
    pickRow("Change channel");
    expect(card()!.dataset.card).toBe("channels");
  });
});

describe("speed and delays", () => {
  it("sets speed from the More card's chips, the one in force lit, in step with mpv", async () => {
    const shell = await startPlaying();
    shell.status({ speed: 1 });
    openCard("pb-more");
    expect(chipsOn()).toEqual(["Normal"]);
    pickChip("1.5×");
    expect(propSets("speed")).toEqual([1.5]);
    // A chip leaves the card open, and follows what mpv says.
    expect(card()!.dataset.card).toBe("more");
    shell.status({ speed: 1.5 });
    expect(chipsOn()).toEqual(["1.5×"]);
  });

  it("steps subtitle and audio delay, and keeps its readouts in step with mpv", async () => {
    const shell = await startPlaying();
    shell.status({ speed: 1, sub_delay: 0, audio_delay: 0 });
    const p = openFromMore("Subtitle and audio delay");
    expect(p.dataset.card).toBe("tune");
    const values = () => [...p.querySelectorAll(".pb-step-value")].map((v) => v.textContent);
    expect(values()).toEqual(["0.0s", "0 ms"]);
    const minus = [...p.querySelectorAll("button")].filter((b) => b.textContent === "−");
    const plus = [...p.querySelectorAll("button")].filter((b) => b.textContent === "+");
    const resets = [...p.querySelectorAll("button")].filter((b) => b.textContent === "Reset");
    click(plus[0]!);
    click(minus[0]!);
    expect(propSets("sub-delay")).toEqual([0.1, -0.1]);
    click(resets[0]!);
    expect(propSets("sub-delay").at(-1)).toBe(0);
    shell.status({ sub_delay: 0.3 });
    expect(values()[0]).toBe("+0.3s");
    shell.status({ sub_delay: -0.2 });
    expect(values()[0]).toBe("-0.2s");

    // Audio delay: each press a step, the readout follows at once, and the
    // press is quiet (the panel is the readout).
    click(plus[1]!);
    expect(values()[1]).toBe("+50 ms");
    click(plus[1]!);
    expect(values()[1]).toBe("+100 ms");
    click(minus[1]!);
    expect(values()[1]).toBe("+50 ms");
    click(resets[1]!);
    expect(values()[1]).toBe("0 ms");
    expect(propSets("audio-delay")).toEqual([0.05, 0.1, 0.05, 0]);
    expect($("pb-state").textContent).not.toContain("Audio delay");
    shell.status({ audio_delay: -0.25 });
    expect(values()[1]).toBe("-250 ms");
  });
});

describe("sleep", () => {
  it("stops at the end of this episode, and can be told not to", async () => {
    const shell = await startPlaying();
    openCard("pb-more");
    expect(ticked()).toEqual([]);
    pickRow("Stop after this episode");
    expect(shell.playback.isAutoplayCancelled()).toBe(true);
    // The card stays, redrawn to show it.
    expect(card()!.dataset.card).toBe("more");
    expect(ticked()).toEqual(["Stop after this episode"]);
    pickRow("Stop after this episode");
    expect(shell.playback.isAutoplayCancelled()).toBe(false);
    expect(ticked()).toEqual([]);
    await flush();
    expect(card()!.dataset.card).toBe("more");
  });

  it("sets a timer, says how long is left, and cancels it", async () => {
    const shell = await startPlaying();
    fakeTimers();
    openCard("pb-more");
    pickChip("15 min");
    expect(shell.playback.sleepDeadline()).not.toBeNull();
    // Said in the bar: a toast would be on the page, under the picture.
    expect($("pb-state").textContent).toBe("Stopping in 15 min");
    expect(toasts()).toEqual([]);
    // The card stays, the durations giving way to the timer that is running.
    expect(rows()[0]).toEqual(["Stopping in 15 min", "Click to cancel"]);
    expect(ticked()).toEqual(["Stopping in 15 min"]);
    expect(chips()).not.toContain("15 min");
    vi.advanceTimersByTime(14.5 * 60_000);
    click($("pb-more"));
    openCard("pb-more");
    expect(rows()[0]).toEqual(["Stopping in under a minute", "Click to cancel"]);
    pickRow("Stopping in under a minute");
    expect(shell.playback.sleepDeadline()).toBeNull();
    expect(card()!.dataset.card).toBe("more");
    expect(ticked()).toEqual([]);
    expect(chips().slice(-4)).toEqual(["15 min", "30 min", "60 min", "90 min"]);
  });
});

describe("chapters", () => {
  it("is not offered for a file that has none", async () => {
    await startPlaying();
    openCard("pb-more");
    expect(rowTitles()).not.toContain("Chapters");
  });

  it("lists the chapters from the start, lights the one playing, and jumps to one", async () => {
    const shell = await startPlaying({}, { position: 400, duration: 1500, chapters: [{ time: 300, title: "Middle" }, { time: 900, title: "" }] });
    const p = openFromMore("Chapters");
    expect(p.dataset.card).toBe("chapters");
    expect(rows()).toEqual([["Chapter 1", "0:00"], ["Middle", "5:00"], ["Chapter 3", "15:00"]]);
    const playing = () => texts(p, ".pb-card-row.selected .pb-card-title");
    expect(playing()).toEqual(["Middle"]);
    // Half a second early still counts as in it.
    shell.status({ position: 899.6 });
    expect(playing()).toEqual(["Chapter 3"]);
    pickRow("Chapter 1");
    await flush();
    expect(card()).toBeNull();
    expect(invokeCalls("player_seek").at(-1)!.args).toEqual({ seconds: 0, absolute: true });
  });
});

describe("stream info", () => {
  const PROPS = {
    "file-format": "mkv",
    "video-format": "hevc",
    "container-fps": "23.976000",
    "audio-codec-name": "eac3",
    "audio-params/channel-count": "6",
    "audio-params/samplerate": "48000",
    "video-params/w": "1920",
    "video-params/h": "1080",
    "video-bitrate": "7000000",
    "audio-bitrate": "640000",
    "hwdec-current": "vaapi",
    "current-vo": "libmpv",
    "demuxer-cache-duration": "41.6",
    "cache-speed": "2500000",
  };

  function cells(): Record<string, string> {
    const out: Record<string, string> = {};
    for (const label of card()!.querySelectorAll(".pb-info-grid .pb-info-label")) {
      const value = label.nextElementSibling!;
      expect(value.classList.contains("pb-info-value")).toBe(true);
      out[label.textContent!] = value.textContent!;
    }
    return out;
  }

  async function infoFor(props: Record<string, any>, status: Record<string, any> = {}): Promise<Record<string, string>> {
    await startPlaying({ invokes: { player_get_properties: props } }, status);
    openCard("pb-info");
    await settle();
    return cells();
  }

  it("lists how it is coming down, what is on the server and how it is playing", async () => {
    const c = await infoFor(PROPS, { dropped_frames: 3, position: 100, duration: 1500, chapters: [{ time: 60, title: "Act one" }] });
    expect(card()!.classList.contains("wide")).toBe(true);
    expect(texts(card(), ".pb-card-section")).toEqual(["Coming down", "On the server", "Playing"]);
    expect(Object.keys(c)).toEqual([
      "Delivery", "Bitrate", "Buffer",
      "Source", "Container",
      "Video", "Audio", "Resolution", "Decoder", "Engine", "Stalls", "Dropped frames", "Position", "Chapter", "Sleep timer",
    ]);
    expect(c).toMatchObject({
      Position: "1:40 · 23:20 left",
      Chapter: "Act one",
      "Sleep timer": "Off",
      Container: "mkv",
      Video: "HEVC · 23.976 fps",
      Audio: "EAC3 · 6 ch · 48 kHz",
      Resolution: "1920×1080",
      Bitrate: "7.6 Mbps · arriving at 20.0 Mbps",
      Engine: "mpv 0.41 · vo=libmpv",
      Decoder: "Hardware (vaapi)",
      Buffer: "42 s ahead",
      Stalls: "0",
      "Dropped frames": "3",
    });
  });

  it("counts stalls in this file, and refreshes its live values with the status", async () => {
    let props: Record<string, any> = PROPS;
    const shell = await startPlaying({ invokes: { player_get_properties: () => props } });
    emitEvent("player-stall", {});
    emitEvent("player-stall", {});
    openCard("pb-info");
    await settle();
    expect(cells().Stalls).toBe("2");
    props = { ...PROPS, "hwdec-current": "no" };
    shell.status({ dropped_frames: 9 });
    await settle();
    expect(cells().Decoder).toBe("Software (CPU)");
    expect(cells()["Dropped frames"]).toBe("9");
  });

  it("fills dashes for what mpv could not say, and reads the codec name when there is no format", async () => {
    const c = await infoFor({});
    expect(c.Video).toBe("–");
    expect(c.Audio).toBe("–");
    expect(c.Resolution).toBe("–");
    expect(c.Bitrate).toBe("–");
    expect(c.Decoder).toBe("–");
    expect(c.Buffer).toBe("–");
    teardownShell();
    const c2 = await infoFor({ "video-codec": "h264 (High)", "video-bitrate": "500000", "cache-speed": "0" });
    expect(c2.Video).toBe("h264");
    expect(c2.Bitrate).toBe("500 kbps");
  });

  it("says what mpv is when the backend cannot", async () => {
    const shell = await startPlaying({ invokes: { player_get_properties: () => Promise.reject(new Error("no player")), app_info: {} } });
    void shell;
    openCard("pb-info");
    await settle();
    expect(cells().Engine).toBe("mpv");
  });

  it("leads with what is playing: the episode under its show, and its facts", async () => {
    const item = { ...EPISODE, ProductionYear: 2009, OfficialRating: "TV-MA", CommunityRating: 8.64, Genres: ["Comedy", "Action", "Spy", "Animation"], Overview: "Archer goes rogue." };
    await startPlaying({ invokes: { player_get_properties: {} } }, {}, item);
    const c = openCard("pb-info");
    expect(c.querySelector(".pb-info-top h3")!.textContent).toBe("The Second One");
    expect(c.querySelector(".pb-info-kicker")!.textContent).toBe("Archer · S1 E2");
    expect(c.querySelector(".pb-info-facts")!.textContent).toBe("2009 · 25 min · TV-MA · ★ 8.6 · Comedy, Action, Spy");
    expect(c.querySelector(".pb-info-overview")!.textContent).toBe("Archer goes rogue.");
  });

  it("gives an episode with no production year the year it first aired", async () => {
    const item = { ...EPISODE, ProductionYear: undefined, PremiereDate: "2009-09-17T00:00:00.0000000Z" };
    await startPlaying({ invokes: { player_get_properties: {} } }, {}, item);
    const c = openCard("pb-info");
    expect(c.querySelector(".pb-info-facts")!.textContent!.startsWith("2009 · ")).toBe(true);
  });

  it("says what the sleep timer is doing", async () => {
    const shell = await startPlaying({ invokes: { player_get_properties: {} } });
    shell.playback.cancelAutoplay();
    openCard("pb-info");
    await settle();
    expect(cells()["Sleep timer"]).toBe("Stopping after this episode");
    shell.playback.setSleepTimer(30);
    shell.status();
    await settle();
    expect(cells()["Sleep timer"]).toBe("Stopping in 30 min");
    shell.playback.cancelSleepTimer();
  });

  it("names direct play and the source's own bitrate", async () => {
    const c = await infoFor({});
    expect(c.Delivery).toBe("Direct play");
    expect(c.Source).toBe("8.0 Mbps");
    expect(c.Container).toBe("mkv");
  });

  it("names a transcode, its cap and the server's reasons, and a remux", async () => {
    const tx = (reasons: string) => ({
      PlaySessionId: "ps",
      MediaSources: [
        {
          Id: "ep-2",
          Container: "mkv",
          SupportsDirectPlay: false,
          SupportsDirectStream: false,
          TranscodingUrl: `/videos/ep-2/master.m3u8?TranscodeReasons=${reasons}`,
        },
      ],
    });
    let reasons = "VideoCodecNotSupported,AudioCodecNotSupported";
    const shell = await bootPlayer({ routes: [[/\/PlaybackInfo/, () => tx(reasons)]] });
    await shell.play(EPISODE, {}, { maxBitrate: 5_000_000 });
    openCard("pb-info");
    await settle();
    expect(cells().Delivery).toBe("Transcode · capped at 5.0 Mbps (VideoCodecNotSupported, AudioCodecNotSupported)");
    reasons = "ContainerNotSupported";
    await shell.play(EPISODE);
    click($("pb-info"));
    openCard("pb-info");
    await settle();
    expect(cells().Delivery).toBe("Remux (ContainerNotSupported)");
  });

  it("says a download plays from this device", async () => {
    const shell = await bootPlayer();
    await shell.playLocal({ item_id: "dl-1", path: "/v/a.mkv", title: "A" });
    openCard("pb-info");
    await settle();
    expect(cells().Delivery).toBe("Playing from this device");
    expect(cells().Source).toBe("Downloaded file");
  });

  it("has nothing to say about delivery between files: the card goes with the bar", async () => {
    onInvoke("player_get_properties", {});
    const shell = await startPlaying();
    openCard("pb-info");
    await settle();
    // The status that ends one file and the bar's own next draw.
    emitEvent("player-status", { active: false, requested_stop: true });
    await settle();
    void shell;
    expect(card()).toBeNull();
  });

  it("says a custom channel comes straight from the playlist", async () => {
    onInvoke("player_get_properties", {});
    const shell = await bootPlayer();
    await shell.playChannel(CHANNEL);
    openCard("pb-info");
    await settle();
    expect(cells().Delivery).toBe("Live, straight from the playlist");
  });

  it("counts stalls per file", async () => {
    onInvoke("player_get_properties", {});
    const shell = await startPlaying();
    emitEvent("player-stall", {});
    await shell.play(MOVIE);
    openCard("pb-info");
    await settle();
    expect(cells().Stalls).toBe("0");
  });

  it("stops refreshing once the card is closed", async () => {
    onInvoke("player_get_properties", {});
    const shell = await startPlaying();
    openCard("pb-info");
    await settle();
    // Open, it asks again with every status.
    const first = invokeCalls("player_get_properties").length;
    shell.status();
    await settle();
    const n = invokeCalls("player_get_properties").length;
    expect(n).toBe(first + 1);
    click($("pb-info"));
    shell.status();
    await settle();
    expect(invokeCalls("player_get_properties").length).toBe(n);
  });
});

describe("quality", () => {
  const pill = (): string => $("pb-quality").querySelector(".pb-pill-label")!.textContent ?? "";

  it("lists Auto, then Direct and the rungs, with what is playing said and ticked, and switches to a capped stream", async () => {
    const shell = await startPlaying();
    openCard("pb-quality");
    // Adapting is on to begin with: Auto holds the tick, and says what it
    // is playing; the rung itself says so too, unticked.
    expect(rows()).toEqual([
      ["Auto", "Playing now · Direct Play (original)"],
      ["Direct (original)", "Playing now"],
      ["36 Mbps · 4K", ""],
      ["20 Mbps · 1440p", ""],
      ["16 Mbps · 1080p", ""],
      ["10 Mbps · 1080p", ""],
      ["5 Mbps · 720p", ""],
      ["2.5 Mbps · 480p", ""],
    ]);
    expect(ticked()).toEqual(["Auto"]);
    expect(cardNotes()).toHaveLength(1);
    expect(cardNotes()[0]).toMatch(/^Auto drops to a smaller stream/);
    expect(pill()).toBe("Auto");
    const before = invokeCalls("player_play").length;
    pickRow("5 Mbps · 720p");
    await settle();
    expect(card()).toBeNull();
    expect(invokeCalls("player_play").length).toBe(before + 1);
    expect(shell.playback.getQualityState()!.current).toBe(5_000_000);
    // A rung picked by hand is a choice to stay on it.
    // …for this stream and every one after it, until another is picked.
    expect(shell.playback.defaultBitrate()).toBe(5_000_000);
    expect(shell.playback.isAdaptiveEnabled()).toBe(false);
    shell.status();
    expect(pill()).toBe("720p");
    openCard("pb-quality");
    expect(ticked()).toEqual(["5 Mbps · 720p"]);
    expect(rows().filter((r) => r[1])).toEqual([
      ["Auto", "Moves between the rungs as the connection allows"],
      ["5 Mbps · 720p", "Playing now · transcoding"],
    ]);
  });

  it("turns adapting off for a rung picked by hand, and back on from Auto", async () => {
    const shell = await startPlaying();
    expect(shell.playback.isAdaptiveEnabled()).toBe(true);
    openCard("pb-quality");
    // The rung already playing: nothing restarts, it just stays there now.
    const n = invokeCalls("player_play").length;
    pickRow("Direct (original)");
    await settle();
    expect(shell.playback.isAdaptiveEnabled()).toBe(false);
    expect(invokeCalls("player_play").length).toBe(n);
    shell.status();
    expect(pill()).toBe("Direct");
    openCard("pb-quality");
    expect(ticked()).toEqual(["Direct (original)"]);
    pickRow("Auto");
    expect(shell.playback.isAdaptiveEnabled()).toBe(true);
    // Said in the bar: a toast would be on the page, under the picture.
    expect($("pb-state").textContent).toBe("Quality: Auto");
    expect(toasts()).toEqual([]);
    expect(invokeCalls("player_play").length).toBe(n);
    openCard("pb-quality");
    expect(ticked()).toEqual(["Auto"]);
  });

  it("says a live channel's quality is the channel's", async () => {
    const shell = await bootPlayer();
    await shell.playChannel(CHANNEL);
    openCard("pb-quality");
    expect(cardNotes()).toEqual(["Live TV — quality is set by the channel."]);
    expect(rows()).toEqual([]);
  });

  it("toasts a stream that would not start", async () => {
    await startPlaying();
    onInvoke("player_play", () => Promise.reject(new Error("mpv gone")));
    openCard("pb-quality");
    pickRow("5 Mbps · 720p");
    await settle();
    expect(toasts().some((t) => t.startsWith("Couldn't start the stream: mpv gone"))).toBe(true);
  });

  describe("with a download of what is playing", () => {
    const DL = { item_id: "ep-2", status: "complete", path: "/v/ep2.mkv", quality: "720p · 4.5 Mbps", title: "Archer" };

    it("offers the download as a row of its own under Auto, and goes back to it", async () => {
      const shell = await startPlaying({ downloads: [DL] });
      // A server item with a finished download plays from disk by default;
      // this one was started as a stream.
      openCard("pb-quality");
      expect(rows().slice(0, 3)).toEqual([
        ["Auto", "Playing now · Direct Play (original)"],
        ["Downloaded", "720p · 4.5 Mbps"],
        ["Direct (original)", "Playing now"],
      ]);
      expect(ticked()).toEqual(["Auto"]);
      pickRow("Downloaded");
      await settle();
      expect(invokeCalls("player_play").at(-1)!.args.req.url).toBe("/v/ep2.mkv");
      expect(shell.playback.getQualityState()!.isLocal).toBe(true);
      shell.status();
      expect(pill()).toBe("Downloaded");
      // A download plays as it was saved: its card holds the one row.
      openCard("pb-quality");
      expect(rows()).toEqual([["Downloaded", "720p · 4.5 Mbps"]]);
      expect(ticked()).toEqual(["Downloaded"]);
      expect(cardNotes()).toEqual([]);
      // Picking it while on it does nothing more.
      const n = invokeCalls("player_play").length;
      pickRow("Downloaded");
      await settle();
      expect(invokeCalls("player_play").length).toBe(n);
    });

    it("says when the download has gone, or failed to start", async () => {
      const downloads = [DL];
      const shell = await startPlaying({ invokes: { downloads_list: () => downloads } });
      void shell;
      downloads.length = 0;
      openCard("pb-quality");
      // The row was offered from what was known at the start.
      pickRow("Downloaded");
      await settle();
      expect(toasts()).toContain("The download isn't there anymore");
    });

    it("a download that won't open says so on the error card", async () => {
      let calls = 0;
      const shell = await startPlaying({
        invokes: {
          downloads_list: () => {
            calls++;
            return [DL];
          },
        },
      });
      void calls;
      vi.spyOn(shell.playback, "switchToDownload");
      onInvoke("player_play", () => Promise.reject(new Error("bad file")));
      openCard("pb-quality");
      pickRow("Downloaded");
      await settle();
      const card = document.querySelector(".dialog-scrim");
      expect(card?.textContent).toContain("This didn't play");
      expect(card?.textContent).toContain("bad file");
    });

    it("offers no streams from a download, online or off", async () => {
      let up = true;
      const shell = await bootPlayer({ ping: () => up, downloads: [DL] });
      await shell.playLocal(DL);
      openCard("pb-quality");
      expect(rows()).toEqual([["Downloaded", "720p · 4.5 Mbps"]]);
      expect(ticked()).toEqual(["Downloaded"]);
      click($("pb-quality"));
      up = false;
      await shell.api.checkOnline();
      openCard("pb-quality");
      expect(rows()).toEqual([["Downloaded", "720p · 4.5 Mbps"]]);
      expect(cardNotes()).toEqual([]);
    });
  });
});

describe("the Up Next list", () => {
  it("shows the season with the playing episode marked, what follows it, and what was watched", async () => {
    await startPlaying();
    const p = openCard("pb-episodes");
    expect(cardNotes()).toEqual(["Loading episodes…"]);
    await settle();
    expect(p.querySelector("h4")!.textContent).toBe("Archer · Season 1");
    const tiles = [...p.querySelectorAll<HTMLButtonElement>(".pb-queue-tile")];
    expect(tiles.map((t) => t.title)).toEqual(["1. The First One", "2. The Second One", "3. The Third One", ""]);
    expect(tiles.map((t) => t.querySelector(".pb-queue-status")!.textContent)).toEqual(["Watched", "Playing", "Up next", ""]);
    expect(tiles[0]!.classList.contains("watched")).toBe(true);
    expect(tiles[0]!.querySelector(".pb-queue-status .ico")).not.toBeNull();
    expect(tiles[1]!.classList.contains("playing")).toBe(true);
    expect(tiles[1]!.getAttribute("aria-current")).toBe("true");
    expect(tiles[1]!.querySelector(".pb-queue-now")).not.toBeNull();
    expect(tiles[2]!.querySelector(".pb-queue-status")!.classList.contains("live")).toBe(true);
    // The playing tile closes the panel; another starts that episode.
    click(tiles[1]!);
    await flush();
    expect(card()).toBeNull();
    openCard("pb-episodes");
    await settle();
    click(card()!.querySelectorAll<HTMLButtonElement>(".pb-queue-tile")[2]!);
    await settle();
    expect(invokeCalls("player_play").at(-1)!.args.req.ctx.item_id).toBe("ep-3");
  });

  it("shows minutes for an unwatched episode that is not next", async () => {
    const shell = await startPlaying({}, {}, EP1);
    void shell;
    openCard("pb-episodes");
    await settle();
    const tiles = [...card()!.querySelectorAll(".pb-queue-tile")];
    expect(tiles.map((t) => t.querySelector(".pb-queue-status")!.textContent)).toEqual(["Playing", "Up next", "22 min", ""]);
  });

  it("says so for something that is not an episode, or a season with nothing else", async () => {
    const shell = await startPlaying({}, {}, MOVIE);
    openCard("pb-episodes");
    await settle();
    expect(cardNotes()).toEqual(["Not playing an episode"]);
    click($("pb-episodes"));
    await shell.play({ ...EPISODE, SeasonId: "season-1" });
    const empty = await startPlaying({ episodes: [] });
    void empty;
    openCard("pb-episodes");
    await settle();
    expect(cardNotes()).toEqual(["No other episodes in this season"]);
  });

  it("says the queue needs the server while offline", async () => {
    let up = true;
    const shell = await startPlaying({ ping: () => up, episodes: () => Promise.reject(new Error("x")) });
    up = false;
    await shell.api.checkOnline();
    openCard("pb-episodes");
    await settle();
    expect(cardNotes()).toEqual(["Offline — the queue needs the server"]);
  });

  it("leads with titles queued by hand, which play, come off on right-click, and clear together", async () => {
    const shell = await startPlaying();
    await shell.playback.queueNext([{ Id: "q-1", Type: "Movie", Name: "Heat" }, { Id: "q-2", Type: "Episode", SeriesName: "Other", Name: "Pilot" }]);
    openCard("pb-episodes");
    await settle();
    const tiles = () => [...card()!.querySelectorAll<HTMLButtonElement>(".pb-queue-tile")];
    expect(tiles().slice(0, 2).map((t) => t.querySelector(".pb-queue-name")!.textContent)).toEqual(["Heat", "Other · Pilot"]);
    expect(tiles().slice(0, 2).map((t) => t.querySelector(".pb-queue-status")!.textContent)).toEqual(["Up next · queued", "Queued"]);
    // With a queue, the series' next episode is no longer "Up next".
    expect(tiles()[4]!.querySelector(".pb-queue-status")!.textContent).toBe("22 min");

    const ctx = new MouseEvent("contextmenu", { bubbles: true, cancelable: true });
    tiles()[1]!.dispatchEvent(ctx);
    expect(ctx.defaultPrevented).toBe(true);
    expect(shell.playback.getUserQueue().map((i) => i.Id)).toEqual(["q-1"]);
    await settle();
    expect(tiles().filter((t) => t.classList.contains("queued"))).toHaveLength(1);

    click(tiles()[0]!);
    await settle();
    expect(invokeCalls("player_play").at(-1)!.args.req.ctx.item_id).toBe("q-1");

    await shell.playback.queueNext([{ Id: "q-3", Type: "Movie", Name: "Ronin" }]);
    openCard("pb-episodes");
    pickRow("Clear Up Next");
    expect(shell.playback.getUserQueue()).toEqual([]);
    expect(toasts()).toContain("Up Next cleared");
    await flush();
    expect(card()).toBeNull();
  });

  it("shows just the queue for something that is not an episode", async () => {
    const shell = await startPlaying({}, {}, MOVIE);
    await shell.playback.queueNext([{ Id: "q-1", Type: "Movie", Name: "Ronin" }]);
    openCard("pb-episodes");
    await settle();
    expect(cardNotes()).toEqual([]);
    expect(card()!.querySelectorAll(".pb-queue-list .pb-queue-tile.queued")).toHaveLength(1);
  });

  it("toasts a queued title or an episode that would not start", async () => {
    const shell = await startPlaying();
    await shell.playback.queueNext([{ Id: "q-1", Type: "Movie", Name: "Heat" }]);
    onInvoke("player_play", () => Promise.reject(new Error("mpv gone")));
    openCard("pb-episodes");
    await settle();
    click(card()!.querySelector<HTMLButtonElement>(".pb-queue-tile.queued")!);
    await settle();
    expect(toasts().some((t) => t.includes("mpv gone"))).toBe(true);
  });

  it("draws nothing into a panel that was closed while the season loaded", async () => {
    let release: (v: any) => void = () => {};
    await startPlaying({ episodes: () => new Promise((r) => (release = r)) });
    const p = openCard("pb-episodes");
    click($("pb-episodes"));
    release(EP3 ? [EP1, EPISODE] : []);
    await settle();
    expect(p.querySelector(".pb-queue-list")).toBeNull();
  });
});

describe("channels", () => {
  it("opens the line-up as a card while a channel plays", async () => {
    const shell = await bootPlayer();
    await shell.playChannel(CHANNEL);
    const p = openCard("pb-channels");
    expect(p.dataset.card).toBe("channels");
    expect(p.querySelector("h4")!.textContent).toBe("Channels");
  });
});

describe("an account the server won't convert for", () => {
  const me = (may: boolean) => [/\/Users\/Me$/, () => ({ Policy: { EnableVideoPlaybackTranscoding: may } })] as [RegExp, any];

  it("blurs Auto and every rung in the Quality card, says why, and plays the file", async () => {
    const shell = await startPlaying({ routes: [me(false)] });
    expect(shell.api.canTranscode()).toBe(false);
    openCard("pb-quality");
    const locked = [...card()!.querySelectorAll<HTMLButtonElement>(".pb-card-row.no-transcode")];
    expect(locked).toHaveLength(shell.playback.QUALITY_CHOICES.length); // Auto, and every rung but Direct
    for (const r of locked) {
      expect(r.disabled).toBe(true);
      expect(r.querySelector(".nt-label")).not.toBeNull();
      expect(r.querySelector(".pb-card-detail")!.textContent).toBe("Transcode Not Available");
    }
    expect(row("Direct (original)").disabled).toBe(false);
    expect(ticked()).toEqual(["Direct (original)"]);
    expect(cardNotes()[0]).toContain("can't use transcoding");
  });

  it("offers them again, in the open card, the moment the server will", async () => {
    let may = false;
    const shell = await startPlaying({ routes: [[/\/Users\/Me$/, () => ({ Policy: { EnableVideoPlaybackTranscoding: may } })]] });
    openCard("pb-quality");
    expect(row("Auto").disabled).toBe(true);
    may = true;
    await shell.api.refreshTranscodeRights(true);
    expect(card()!.dataset.card).toBe("quality");
    expect(row("Auto").disabled).toBe(false);
    expect(card()!.querySelector(".no-transcode")).toBeNull();
  });
});
