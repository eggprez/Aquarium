// src/windows.ts and src/browseServe.ts: "Open in New Window". A browse
// window (label browse-N) hands plays, queueing and downloads to the main
// window over `browse-call` / `browse-reply`; the main window runs them where
// the player is. One jsdom is one webview, so these tests play each side in
// turn by setting the label the Tauri runtime would have injected.
import { afterEach, describe, expect, it, vi } from "vitest";
import { emitEvent, emitTo, invokeCalls, listenerCount, onInvoke } from "../helpers/tauri";
import { boot, lastPlay, mockServer, movie, settle, teardown } from "../helpers/playback";

type Windows = typeof import("../../src/windows");

function asWindow(label: string | null): void {
  if (label == null) delete (window as any).__TAURI_INTERNALS__;
  else (window as any).__TAURI_INTERNALS__ = { metadata: { currentWindow: { label } } };
}

async function windows(): Promise<Windows> {
  return import("../../src/windows");
}

afterEach(() => {
  asWindow(null);
  delete (window as any).__AQUARIUM_ROUTE__;
  teardown();
  // windows.ts keeps its reply listener once made; resetTauri drops listeners.
  vi.resetModules();
});

describe("which window this is", () => {
  it("is the main window unless its label says browse-", async () => {
    const w = await windows();
    asWindow(null);
    expect(w.windowLabel()).toBe("main");
    expect(w.isBrowseWindow()).toBe(false);
    asWindow("main");
    expect(w.isBrowseWindow()).toBe(false);
    asWindow("browse-4");
    expect(w.isBrowseWindow()).toBe(true);
  });

  it("opens on the route lib.rs handed it, and only an in-app one", async () => {
    const w = await windows();
    expect(w.openingRoute()).toBeNull();
    (window as any).__AQUARIUM_ROUTE__ = "#/lib/abc";
    expect(w.openingRoute()).toBe("#/lib/abc");
    (window as any).__AQUARIUM_ROUTE__ = "https://example.com";
    expect(w.openingRoute()).toBeNull();
  });

  it("asks the backend for the window, and for nothing but an in-app route", async () => {
    const w = await windows();
    onInvoke("open_route_window", () => "browse-1");
    await w.openInNewWindow("#/item/x", "Film");
    await w.openInNewWindow("https://example.com");
    expect(invokeCalls("open_route_window").map((c) => c.args)).toEqual([{ route: "#/item/x", title: "Film" }]);
    onInvoke("close_route_windows", null);
    w.closeBrowseWindows();
    expect(invokeCalls("close_route_windows")).toHaveLength(1);
  });
});

describe("wireSafe", () => {
  it("keeps data and drops what can't cross as JSON", async () => {
    const { wireSafe } = await windows();
    expect(wireSafe([{ Id: "a", UserData: { Played: true } }, 2, "x", null])).toEqual([
      { Id: "a", UserData: { Played: true } },
      2,
      "x",
      null,
    ]);
    // A station is an object of functions: it arrives as null, not as a husk
    // whose `more` is missing.
    const station = { title: "Mix", more: async () => [] };
    expect(wireSafe([[{ Id: "s" }], 0, { title: "Mix", source: station }])).toEqual([
      [{ Id: "s" }],
      0,
      { title: "Mix", source: null },
    ]);
    expect(wireSafe([() => 1])).toEqual([null]);
  });
});

describe("callMain and serveBrowseWindows", () => {
  it("runs the call in the main window and answers the window that asked", async () => {
    const w = await windows();
    const playItem = vi.fn(async (item: any) => `playing ${item.Id}`);
    await w.serveBrowseWindows({ playItem });
    asWindow("browse-2");
    await expect(w.callMain("playItem", { Id: "m1" }, { resume: true })).resolves.toBe("playing m1");
    expect(playItem).toHaveBeenCalledWith({ Id: "m1" }, { resume: true });
    // Sent to the main window, answered to browse-2.
    expect(emitTo.mock.calls.map((c) => [c[0], c[1]])).toEqual([
      ["main", "browse-call"],
      ["browse-2", "browse-reply"],
    ]);
  });

  it("brings the main window's error back to the caller", async () => {
    const w = await windows();
    await w.serveBrowseWindows({
      startDownload: async () => {
        throw new Error("Not enough space");
      },
    });
    asWindow("browse-1");
    await expect(w.callMain("startDownload", { Id: "x" }, "original")).rejects.toThrow("Not enough space");
  });

  it("refuses anything the table doesn't name", async () => {
    const w = await windows();
    await w.serveBrowseWindows({ playItem: async () => {} });
    asWindow("browse-1");
    await expect(w.callMain("toString")).rejects.toThrow("Not available from this window: toString");
    await expect(w.callMain("jf_logout")).rejects.toThrow("Not available");
  });
});

describe("the guards in playback.ts and audio.ts", () => {
  it("a browse window asks which version itself, before the main window is asked for the download", async () => {
    const { pb, api } = await boot();
    mockServer();
    const w = await windows();
    const seen: any[] = [];
    await w.serveBrowseWindows({ startDownload: async (...x: any[]) => void seen.push(x) });
    asWindow("browse-1");
    const film = { Id: "m1", Type: "Movie", Name: "F", MediaSources: [{ Id: "m1", Name: "4K" }, { Id: "hd", Name: "1080p" }] };
    const done = pb.startDownload(film, api.DOWNLOAD_QUALITIES[0]!);
    await vi.waitFor(() => expect(document.querySelector(".dialog")).not.toBeNull());
    expect(seen).toEqual([]);
    [...document.querySelectorAll<HTMLButtonElement>(".dialog button")].find((b) => b.textContent === "1080p")!.click();
    await done;
    expect(seen[0][0]).toMatchObject({ Id: "m1", DownloadVersion: "1080p" });
  });

  it("a browse window's Play goes to the main window; nothing starts here", async () => {
    const { pb } = await boot();
    mockServer();
    const w = await windows();
    const seen: any[] = [];
    await w.serveBrowseWindows({ playItem: async (...a: any[]) => void seen.push(a), queueNext: async () => 1 });
    asWindow("browse-1");
    await pb.playItem(movie("m1"), { resume: true });
    await expect(pb.queueNext([movie("m2")])).resolves.toBe(1);
    expect(invokeCalls("player_play")).toHaveLength(0);
    expect(seen).toEqual([[movie("m1"), { resume: true }, {}]]);
    expect(emitTo.mock.calls.filter((c) => c[1] === "browse-call").map((c) => c[2].name)).toEqual([
      "playItem",
      "queueNext",
    ]);
  });

  it("the main window plays what a browse window sent, with the real playItem, and raises itself", async () => {
    const { pb } = await boot();
    mockServer();
    const w = await windows();
    const { browseCalls } = await import("../../src/browseServe");
    const raise = vi.fn();
    const table = browseCalls(raise);
    // The table's playItem is the module's own, run in this window.
    await w.serveBrowseWindows({ ...table, playItem: (...a: any[]) => (raise(), pb.playItem(...(a as [any]))) });
    expect(listenerCount("browse-call")).toBe(1);
    emitEvent("browse-call", { id: 7, from: "browse-3", name: "playItem", args: [movie("m1"), {}, {}] });
    await settle();
    expect(lastPlay().ctx.item_id).toBe("m1");
    expect(raise).toHaveBeenCalled();
    const reply = emitTo.mock.calls.find((c) => c[1] === "browse-reply")!;
    expect(reply[0]).toBe("browse-3");
    expect(reply[2]).toMatchObject({ id: 7, ok: true });
  });

  it("covers every entry point that is guarded", async () => {
    const { browseCalls } = await import("../../src/browseServe");
    const names = Object.keys(browseCalls(() => {})).sort();
    const { readFileSync } = await import("node:fs");
    const { resolve } = await import("node:path");
    const guarded = ["src/playback.ts", "src/audio.ts", "src/views/musicCommon.ts"]
      .flatMap((f) => [...readFileSync(resolve(__dirname, "../..", f), "utf8").matchAll(/callMain\("([^"]+)"/g)])
      .map((m) => m[1])
      .sort();
    expect(guarded).toEqual(names);
  });

  it("a station started in a browse window arrives without its source", async () => {
    const w = await windows();
    const audio = await import("../../src/audio");
    const got: any[] = [];
    await w.serveBrowseWindows({ "audio.play": async (...a: any[]) => void got.push(a) });
    asWindow("browse-1");
    await audio.play([{ Id: "s1", Type: "Audio" }], 0, { title: "Mix", source: { title: "Mix", more: async () => [] } });
    expect(got).toEqual([[[{ Id: "s1", Type: "Audio" }], 0, { title: "Mix", source: null }]]);
    expect(invokeCalls("audio_play")).toHaveLength(0);
  });
});
