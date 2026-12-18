// src/libraryCopy.ts: the Library Copy — a first full sync, then only what
// changed (MinDateLastSaved plus a user-data sweep), and the answers it gives
// with no server.
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { clearCache } from "../../src/cache";
import * as copy from "../../src/libraryCopy";

const VIDEO = ["movies", "tvshows", null];

interface Server {
  views: any[];
  /** Items by library id. */
  lib: Record<string, any[]>;
  saved: Record<string, number>;
  calls: string[];
  fail?: boolean;
}

function server(): Server {
  return {
    views: [
      { Id: "films", Name: "Films", CollectionType: "movies" },
      { Id: "shows", Name: "Shows", CollectionType: "tvshows" },
      { Id: "music", Name: "Music", CollectionType: "music" },
    ],
    lib: {
      films: [
        { Id: "m1", Name: "Brazil", Type: "Movie", ProductionYear: 1985, UserData: { Played: true } },
        { Id: "m2", Name: "Alien", Type: "Movie", ProductionYear: 1979, Genres: ["Horror"], UserData: { Played: false, IsFavorite: true } },
        { Id: "m3", Name: "Casablanca", SortName: "Casablanca", Type: "Movie", ProductionYear: 1942, UserData: {} },
      ],
      shows: [
        { Id: "s1", Name: "Alpha", Type: "Series", UserData: { UnplayedItemCount: 2 } },
        { Id: "se1", Name: "Season 1", Type: "Season", SeriesId: "s1", IndexNumber: 1 },
        { Id: "se0", Name: "Specials", Type: "Season", SeriesId: "s1", IndexNumber: 0 },
        { Id: "e2", Name: "Two", Type: "Episode", SeriesId: "s1", SeasonId: "se1", ParentIndexNumber: 1, IndexNumber: 2 },
        { Id: "e1", Name: "One", Type: "Episode", SeriesId: "s1", SeasonId: "se1", ParentIndexNumber: 1, IndexNumber: 1 },
      ],
    },
    saved: {},
    calls: [],
  };
}

/** A tiny Jellyfin: /UserViews and /Items with the parameters the copy uses. */
function fetcher(srv: Server) {
  return async (path: string): Promise<any> => {
    srv.calls.push(path);
    if (srv.fail) throw new Error("Server unreachable");
    const url = new URL(`http://x${path}`);
    const q = url.searchParams;
    if (url.pathname === "/UserViews") return { Items: srv.views };
    const ids = q.get("Ids");
    let items: any[] = ids
      ? Object.values(srv.lib).flat().filter((it) => ids.split(",").includes(it.Id))
      : srv.lib[q.get("ParentId")!] ?? [];
    const since = q.get("MinDateLastSaved");
    if (since) items = items.filter((it) => (srv.saved[it.Id] ?? 0) > Date.parse(since));
    const lean = q.get("Fields") === "";
    const start = Number(q.get("StartIndex") ?? 0);
    const limit = Number(q.get("Limit") ?? 1e9);
    const page = items.slice(start, start + limit).map((it) => (lean ? { Id: it.Id, Type: it.Type, UserData: it.UserData } : structuredClone(it)));
    return { Items: page, TotalRecordCount: items.length };
  };
}

beforeEach(() => {
  localStorage.clear();
  clearCache();
});
afterEach(() => {
  localStorage.clear();
  clearCache();
});

describe("the Library Copy", () => {
  it("is off until turned on, and answers nothing then", async () => {
    const srv = server();
    await copy.sync(fetcher(srv), "u1", VIDEO);
    expect(srv.calls).toEqual([]);
    expect(copy.status()).toMatchObject({ enabled: false, ready: false, items: 0 });
    expect(copy.libraryItems("films")).toBeNull();
    expect(copy.isStale()).toBe(false);
  });

  it("turned on, keeps every film, show, season and episode of the video libraries, not music", async () => {
    const srv = server();
    await copy.setEnabled(true, fetcher(srv), "u1", VIDEO);
    expect(copy.status()).toMatchObject({ enabled: true, ready: true, items: 8, syncing: false, error: null });
    expect(srv.calls.some((c) => c.includes("ParentId=music"))).toBe(false);
    expect(copy.views()!.map((v) => v.Id)).toEqual(["films", "shows"]);
    expect(copy.isStale()).toBe(false);
    expect(copy.isStale(Date.now() + copy.STALE_MS + 1)).toBe(true);
  });

  it("answers a library grid with the sort, order, filters, search and paging the grid asks for", async () => {
    await copy.setEnabled(true, fetcher(server()), "u1", VIDEO);
    const names = (q: any) => copy.libraryItems("films", q)!.Items.map((i) => i.Name);
    expect(names({})).toEqual(["Alien", "Brazil", "Casablanca"]);
    expect(names({ sortBy: "ProductionYear,SortName", sortOrder: "Descending" })).toEqual(["Brazil", "Alien", "Casablanca"]);
    expect(names({ unwatched: true })).toEqual(["Alien", "Casablanca"]);
    expect(names({ favorites: true })).toEqual(["Alien"]);
    expect(names({ genre: "Horror" })).toEqual(["Alien"]);
    expect(names({ searchTerm: "bra" })).toEqual(["Brazil"]);
    expect(copy.libraryItems("films", { startIndex: 1, limit: 1 })).toEqual({ Items: [expect.objectContaining({ Name: "Brazil" })], TotalRecordCount: 3 });
    // A show's library lists shows, not their seasons and episodes.
    expect(copy.libraryItems("shows")!.Items.map((i) => i.Id)).toEqual(["s1"]);
    expect(copy.libraryItems("nowhere")).toBeNull();
  });

  it("answers a show's seasons and a season's episodes in order, and one item", async () => {
    await copy.setEnabled(true, fetcher(server()), "u1", VIDEO);
    expect(copy.seasons("s1")!.map((s) => s.Name)).toEqual(["Specials", "Season 1"]);
    expect(copy.episodes("s1", "se1")!.map((e) => e.Name)).toEqual(["One", "Two"]);
    expect(copy.item("m2")?.Name).toBe("Alien");
    expect(copy.seasons("nope")).toBeNull();
  });

  it("after the first sync asks only for what changed, then sweeps user data, additions and deletions", async () => {
    const srv = server();
    const f = fetcher(srv);
    await copy.setEnabled(true, f, "u1", VIDEO);
    srv.calls = [];
    // A rename (metadata saved), a watched flag (not metadata), an addition and a deletion.
    srv.lib.films[0] = { ...srv.lib.films[0], Name: "Brazil (Director's Cut)" };
    srv.saved.m1 = Date.now() + 60_000;
    srv.lib.films[2] = { ...srv.lib.films[2], UserData: { Played: true } };
    srv.lib.films.push({ Id: "m4", Name: "Dune", Type: "Movie", UserData: {} });
    srv.lib.shows = srv.lib.shows.filter((it) => it.Id !== "e2");
    await copy.sync(f, "u1", VIDEO);
    expect(srv.calls.filter((c) => c.includes("MinDateLastSaved"))).toHaveLength(2);
    expect(srv.calls.filter((c) => c.includes("Fields=&"))).toHaveLength(2);
    expect(srv.calls.filter((c) => c.includes("Ids=m4"))).toHaveLength(1);
    expect(copy.item("m1")?.Name).toBe("Brazil (Director's Cut)");
    expect(copy.item("m3")?.UserData).toEqual({ Played: true });
    expect(copy.item("m4")?.Name).toBe("Dune");
    expect(copy.item("e2")).toBeNull();
    expect(copy.status().items).toBe(8);
  });

  it("keeps what it had when a sync fails, says why, and runs one sync at a time", async () => {
    const srv = server();
    const f = fetcher(srv);
    await copy.setEnabled(true, f, "u1", VIDEO);
    srv.fail = true;
    await copy.sync(f, "u1", VIDEO);
    expect(copy.status()).toMatchObject({ ready: true, items: 8, error: "Server unreachable" });
    srv.fail = false;
    srv.calls = [];
    const a = copy.sync(f, "u1", VIDEO);
    const b = copy.sync(f, "u1", VIDEO);
    expect(copy.status().syncing).toBe(true);
    await Promise.all([a, b]);
    expect(srv.calls.filter((c) => c.startsWith("/UserViews"))).toHaveLength(1);
    expect(copy.status().error).toBeNull();
  });

  it("turned off, deletes what it kept; Delete alone keeps the setting", async () => {
    const f = fetcher(server());
    await copy.setEnabled(true, f, "u1", VIDEO);
    copy.wipe();
    expect(copy.status()).toMatchObject({ enabled: true, ready: false, items: 0 });
    await copy.sync(f, "u1", VIDEO);
    await copy.setEnabled(false, f, "u1", VIDEO);
    expect(copy.status()).toMatchObject({ enabled: false, ready: false, items: 0 });
  });
});

describe("api.ts answering from the Library Copy when the server can't", () => {
  it("library grids, seasons, episodes and items come from the copy on a failed request, and only then", async () => {
    const { fresh, onInvoke, signIn } = await import("../helpers/api");
    fresh();
    const api = await signIn();
    const srv = server();
    const f = fetcher(srv);
    let down = false;
    onInvoke("jf_request", async (a: any) => {
      if (down) throw new Error("Server unreachable");
      return { status: 200, body: await f(a.path) };
    });
    await api.setLibraryCopy(true);
    // Online: the server's answer, not the copy's.
    srv.lib.films = [{ Id: "m9", Name: "Only on the server", Type: "Movie" }];
    expect((await api.getLibraryItems("films")).Items.map((i: any) => i.Name)).toEqual(["Only on the server"]);
    down = true;
    expect((await api.getLibraryItems("films", { sortBy: "SortName" })).Items.map((i: any) => i.Name)).toEqual(["Alien", "Brazil", "Casablanca"]);
    expect((await api.getSeasons("s1")).map((s: any) => s.Name)).toEqual(["Specials", "Season 1"]);
    expect((await api.getEpisodes("s1", "se1")).map((e: any) => e.Name)).toEqual(["One", "Two"]);
    expect((await api.getItem("m2")).Name).toBe("Alien");
    // What the copy doesn't hold still fails as it did.
    await expect(api.getItem("zzz")).rejects.toThrow("Server unreachable");
    await expect(api.getLibraryItems("music")).rejects.toThrow("Server unreachable");
  });
});

describe("Settings' Library Copy line", () => {
  it("says off, syncing (with the library and count), what is kept and when, or why not", async () => {
    const { libraryCopyLine } = await import("../../src/views/settings");
    const base = { enabled: true, ready: true, items: 1234, syncedAt: 0, syncing: false, progress: null, error: null };
    expect(libraryCopyLine({ ...base, enabled: false })).toBe("Off: library pages need the server.");
    expect(libraryCopyLine({ ...base, syncing: true, progress: { library: "Films", done: 500 } })).toBe("Syncing Films… 500 items");
    expect(libraryCopyLine({ ...base, syncedAt: 1000 }, 1000 + 5 * 60_000)).toBe("1,234 items · Synced 5 min ago");
    expect(libraryCopyLine({ ...base, syncedAt: 0 }, 3 * 3_600_000)).toBe("1,234 items · Synced 3 hours ago");
    expect(libraryCopyLine({ ...base, syncedAt: 0, error: "offline" }, 20_000)).toBe("1,234 items · Synced just now · last try failed: offline");
    expect(libraryCopyLine({ ...base, ready: false, items: 0, syncedAt: null, error: "500" })).toBe("Couldn't sync: 500");
    expect(libraryCopyLine({ ...base, ready: false, items: 0, syncedAt: null })).toBe("Not synced yet.");
  });
});
