// src/main.ts as a second window ("Open in New Window", windows.ts): it opens
// on the route it was asked for, keeps its own Back trail, and wires none of
// what exists once per app; whatever it plays goes to the main window. And the
// main window's side: it serves those calls, and closes the browse windows
// when the account changes.
import { afterEach, describe, expect, it } from "vitest";
import { emitEvent, emitTo, invokeCalls, listenerCount } from "../helpers/tauri";
import { bootShell, settle, teardownShell, win } from "../helpers/main-shell";

afterEach(teardownShell);

const $ = (id: string): HTMLElement => document.getElementById(id)!;
const MOVIE = { Id: "m1", Name: "Film", Type: "Movie", RunTimeTicks: 60_000_000_000 };

describe("a browse window", () => {
  it("opens on its route, with no sidebar, and wires nothing of the main window's", async () => {
    const shell = await bootShell({ window: { label: "browse-1", route: "#/lib/lib-movies" }, pending: 2 });
    expect(location.hash).toBe("#/lib/lib-movies");
    expect(shell.views.library.mock.calls.at(-1)?.[1]).toBe("lib-movies");
    expect(document.body.classList.contains("browse-window")).toBe(true);
    // No player, music, adaptive-quality or download-queue wiring, no quit
    // guard, and no serving of other windows.
    for (const ev of ["player-status", "player-pip", "player-mouse", "quit-requested", "audio-next", "mpris-next", "browse-call"]) {
      expect(listenerCount(ev), ev).toBe(0);
    }
    // Nor the once-per-app jobs: the intro, the offline-progress push, the
    // remembered route.
    expect(shell.views.intro).not.toHaveBeenCalled();
    expect(invokeCalls("progress_sync")).toHaveLength(0);
    await shell.go("#/favorites");
    expect(localStorage.getItem("aquarium.last-route")).toBeNull();
  });

  it("goes Back through its own pages, and its first page is where the trail starts", async () => {
    const shell = await bootShell({ window: { label: "browse-2", route: "#/lib/lib-movies" } });
    expect($("back-btn").hidden).toBe(true);
    await shell.go("#/item/m1");
    expect($("back-btn").hidden).toBe(false);
    $("back-btn").click();
    await settle();
    expect(location.hash).toBe("#/lib/lib-movies");
    expect($("back-btn").hidden).toBe(true);
  });

  it("sends Play to the main window instead of starting a player here", async () => {
    const shell = await bootShell({ window: { label: "browse-1", route: "#/item/m1" } });
    void shell.playback.playItem(MOVIE, { resume: false });
    await settle();
    expect(invokeCalls("player_play")).toHaveLength(0);
    const sent = emitTo.mock.calls.find((c) => c[1] === "browse-call")!;
    expect(sent[0]).toBe("main");
    expect(sent[2]).toMatchObject({ from: "browse-1", name: "playItem", args: [MOVIE, { resume: false }, {}] });
  });

  it("closes itself when the session runs out, rather than signing anyone out", async () => {
    await bootShell({ window: { label: "browse-1", route: "#/favorites" } });
    win.close.mockClear();
    document.dispatchEvent(new CustomEvent("aquarium-auth-expired"));
    expect(win.close).toHaveBeenCalled();
    expect($("login-root").classList.contains("hidden")).toBe(true);
  });
});

describe("the main window", () => {
  it("plays what a browse window sends, comes forward for it, and answers that window", async () => {
    await bootShell({ routes: [[/\/PlaybackInfo/, { PlaySessionId: "ps", MediaSources: [{ Id: "m1", Container: "mkv", SupportsDirectPlay: true, SupportsDirectStream: true }] }]] });
    expect(listenerCount("browse-call")).toBe(1);
    win.setFocus.mockClear();
    emitEvent("browse-call", { id: 3, from: "browse-1", name: "playItem", args: [MOVIE, { resume: false }, { stream: true, quiet: true }] });
    await settle(10);
    expect(win.setFocus).toHaveBeenCalled();
    expect(invokeCalls("player_play").at(-1)?.args.req.ctx.item_id).toBe("m1");
    const reply = emitTo.mock.calls.find((c) => c[1] === "browse-reply")!;
    expect(reply[0]).toBe("browse-1");
    expect(reply[2]).toMatchObject({ id: 3, ok: true });
  });

  it("closes the browse windows when the account they browse as goes", async () => {
    await bootShell({});
    expect(invokeCalls("close_route_windows")).toHaveLength(0);
    document.dispatchEvent(new CustomEvent("aquarium-auth-expired"));
    expect(invokeCalls("close_route_windows")).toHaveLength(1);
  });
});
