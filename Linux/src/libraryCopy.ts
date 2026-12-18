/**
 * The library, kept on this computer: the Apple app's Library Copy
 * (`Core/LibraryIndex.swift`), for the video libraries.
 *
 * With "Keep a copy of my library" on, every film, show, season and episode
 * the account can see is written to IndexedDB once (through `cache.ts`, so it
 * belongs to the signed-in account and goes at sign-out), and from then on only
 * what changed is asked for:
 *
 * - `MinDateLastSaved` brings the items whose metadata was saved since the last
 *   sync, with every field: only the handful that changed.
 * - Watched state and favourites don't move an item's DateLastSaved, and a
 *   deletion leaves nothing to ask for, so each library also gets one light
 *   sweep: every id with its user data and no other fields. What the sweep
 *   lists that the copy lacks is fetched by id; what the copy has that the
 *   sweep doesn't list is gone.
 *
 * The cursor is wound back ten minutes from this computer's clock when the sync
 * started (the Apple app reads the server's clock; jf_request doesn't hand back
 * headers), so a clock that disagrees with the server's, or a save landing
 * while a sync runs, is fetched twice rather than missed.
 *
 * What it answers: library grids, a show's seasons, a season's episodes, one
 * item, and the list of libraries, when the server can't be asked (api.ts
 * falls back to it). Linux's screens already paint at once from their own
 * cache; what the copy adds is the whole library with no server, pages never
 * opened before included.
 */
import { getCached, invalidateCache, setCached } from "./cache";
import type { LibraryQuery } from "./api";

const KEY = "library-copy";
const PREF = "aquarium.library-copy";
/** Items kept: what the grids, a show's page and its seasons are made of. */
const TYPES = "Movie,Series,Season,Episode";
const FIELDS =
  "PrimaryImageAspectRatio,Overview,Genres,UserData,SeriesPrimaryImage,ChildCount,RecursiveItemCount,ProductionYear,RunTimeTicks,OfficialRating,CommunityRating,ParentId,PremiereDate,DateCreated,SortName,SeriesId,SeasonId,IndexNumber,ParentIndexNumber";
const PAGE = 500;
const BY_ID_CHUNK = 100;
/** How far the cursor is wound back from when a sync started. */
export const CURSOR_MARGIN_MS = 10 * 60_000;
/** A sync is due again after this long (checked when the window is focused). */
export const STALE_MS = 30 * 60_000;

interface Copy {
  v: 1;
  cursor: string | null;
  syncedAt: number;
  views: any[];
  items: Record<string, any>;
  /** Every kept item under each library, by id. */
  members: Record<string, string[]>;
}

export interface CopyStatus {
  enabled: boolean;
  ready: boolean;
  items: number;
  syncedAt: number | null;
  syncing: boolean;
  progress: { library: string; done: number } | null;
  error: string | null;
}

type Fetch = (path: string) => Promise<any>;

let syncing: Promise<void> | null = null;
let progress: { library: string; done: number } | null = null;
let lastError: string | null = null;

function load(): Copy | null {
  const c = getCached<Copy>(KEY);
  return c && c.v === 1 ? c : null;
}

function announce(): void {
  document.dispatchEvent(new CustomEvent("aquarium-library-copy"));
}

export function isEnabled(): boolean {
  try {
    return localStorage.getItem(PREF) === "on";
  } catch {
    // Storage that can't be read: as if never turned on.
    return false;
  }
}

export function status(): CopyStatus {
  const c = load();
  return {
    enabled: isEnabled(),
    ready: !!c?.syncedAt,
    items: c ? Object.keys(c.items).length : 0,
    syncedAt: c?.syncedAt || null,
    syncing: !!syncing,
    progress,
    error: lastError,
  };
}

/** Turn the copy on (and start filling it) or off (and delete it). */
export function setEnabled(on: boolean, fetch: Fetch, userId: string, videoTypes: (string | null | undefined)[]): Promise<void> {
  if (on) {
    localStorage.setItem(PREF, "on");
    announce();
    return sync(fetch, userId, videoTypes);
  }
  localStorage.removeItem(PREF);
  wipe();
  return Promise.resolve();
}

/** Delete what is kept. The setting is left as it is. */
export function wipe(): void {
  invalidateCache(KEY);
  lastError = null;
  announce();
}

/** Whether a sync is due: on, and never synced or last synced `STALE_MS` ago. */
export function isStale(now = Date.now()): boolean {
  if (!isEnabled()) return false;
  const c = load();
  return !c?.syncedAt || now - c.syncedAt > STALE_MS;
}

/** Every page of `path` (a /Items query without StartIndex/Limit). */
async function allPages(fetch: Fetch, path: string, onPage?: (n: number) => void): Promise<any[]> {
  const out: any[] = [];
  for (let start = 0; ; start += PAGE) {
    const r = await fetch(`${path}&StartIndex=${start}&Limit=${PAGE}`);
    const items: any[] = r?.Items ?? [];
    out.push(...items);
    onPage?.(out.length);
    const total = typeof r?.TotalRecordCount === "number" ? r.TotalRecordCount : null;
    if (items.length < PAGE || (total !== null && out.length >= total)) return out;
  }
}

/**
 * Bring the copy up to date: the whole of each video library the first time,
 * what changed after that. One at a time; a second call while one runs waits
 * for it.
 */
export function sync(fetch: Fetch, userId: string, videoTypes: (string | null | undefined)[]): Promise<void> {
  if (!isEnabled()) return Promise.resolve();
  if (syncing) return syncing;
  syncing = run(fetch, userId, videoTypes).finally(() => {
    syncing = null;
    progress = null;
    announce();
  });
  announce();
  return syncing;
}

async function run(fetch: Fetch, userId: string, videoTypes: (string | null | undefined)[]): Promise<void> {
  const old = load();
  const started = Date.now();
  try {
    const views: any[] = ((await fetch(`/UserViews?userId=${userId}`))?.Items ?? []).filter((v: any) =>
      videoTypes.includes(v.CollectionType)
    );
    const items: Record<string, any> = { ...(old?.items ?? {}) };
    const members: Record<string, string[]> = {};
    const since = old?.cursor ?? null;
    for (const view of views) {
      const base = `/Items?userId=${userId}&ParentId=${view.Id}&Recursive=true&IncludeItemTypes=${TYPES}`;
      progress = { library: view.Name ?? "", done: 0 };
      announce();
      const tick = (n: number) => {
        progress = { library: view.Name ?? "", done: n };
        announce();
      };
      const known = old?.members?.[view.Id];
      if (!since || !known) {
        const all = await allPages(fetch, `${base}&Fields=${FIELDS}`, tick);
        for (const it of all) items[it.Id] = it;
        members[view.Id] = all.map((it) => it.Id);
        continue;
      }
      // What changed, in full.
      const changed = await allPages(fetch, `${base}&Fields=${FIELDS}&MinDateLastSaved=${encodeURIComponent(since)}`);
      for (const it of changed) items[it.Id] = it;
      // Every id with its user data: watched state, favourites, deletions.
      const sweep = await allPages(fetch, `${base}&Fields=&EnableImages=false&EnableUserData=true`, tick);
      const missing: string[] = [];
      for (const it of sweep) {
        const have = items[it.Id];
        if (have) have.UserData = it.UserData ?? have.UserData;
        else missing.push(it.Id);
      }
      for (let i = 0; i < missing.length; i += BY_ID_CHUNK) {
        const ids = missing.slice(i, i + BY_ID_CHUNK).join(",");
        const r = await fetch(`/Items?userId=${userId}&Ids=${ids}&Fields=${FIELDS}`);
        for (const it of r?.Items ?? []) items[it.Id] = it;
      }
      members[view.Id] = sweep.map((it) => it.Id);
    }
    // Anything no library lists any more is gone.
    const listed = new Set(Object.values(members).flat());
    for (const id of Object.keys(items)) if (!listed.has(id)) delete items[id];
    setCached<Copy>(KEY, {
      v: 1,
      cursor: new Date(started - CURSOR_MARGIN_MS).toISOString(),
      syncedAt: Date.now(),
      views,
      items,
      members,
    });
    lastError = null;
  } catch (e: any) {
    // What was kept stays; the next sync starts from the same cursor.
    lastError = e?.message ?? String(e);
  }
}

// ---------- Answers ----------

const sortName = (it: any): string => String(it.SortName ?? it.Name ?? "").toLowerCase();

function sortValue(it: any, key: string): number | string {
  switch (key) {
    case "DateCreated":
      return Date.parse(it.DateCreated ?? "") || 0;
    case "PremiereDate":
      return Date.parse(it.PremiereDate ?? "") || (it.ProductionYear ? Date.UTC(it.ProductionYear, 0) : 0);
    case "ProductionYear":
      return it.ProductionYear ?? 0;
    case "CommunityRating":
      return it.CommunityRating ?? 0;
    case "Runtime":
      return it.RunTimeTicks ?? 0;
    case "DatePlayed":
      return Date.parse(it.UserData?.LastPlayedDate ?? "") || 0;
    default:
      return sortName(it);
  }
}

function compare(a: any, b: any, key: string): number {
  const x = sortValue(a, key);
  const y = sortValue(b, key);
  if (x < y) return -1;
  if (x > y) return 1;
  return key === "SortName" ? 0 : sortName(a) < sortName(b) ? -1 : sortName(a) > sortName(b) ? 1 : 0;
}

const unwatched = (it: any): boolean =>
  it.Type === "Series" ? (it.UserData?.UnplayedItemCount ?? 1) > 0 : !it.UserData?.Played;

/** A library grid page from the copy, or null when it can't answer. */
export function libraryItems(parentId: string, q: LibraryQuery = {}): { Items: any[]; TotalRecordCount: number } | null {
  const c = load();
  const ids = c?.members[parentId];
  if (!c || !ids) return null;
  const types = (q.includeTypes ?? "Movie,Series").split(",");
  const term = q.searchTerm?.toLowerCase();
  let list = ids
    .map((id) => c.items[id])
    .filter((it) => it && types.includes(it.Type))
    .filter((it) => !q.unwatched || unwatched(it))
    .filter((it) => !q.favorites || it.UserData?.IsFavorite)
    .filter((it) => !q.genre || (it.Genres ?? []).includes(q.genre))
    .filter((it) => !term || String(it.Name ?? "").toLowerCase().includes(term));
  const key = (q.sortBy ?? "SortName").split(",")[0]!;
  if (key === "Random") list = list.sort(() => Math.random() - 0.5);
  else list.sort((a, b) => compare(a, b, key));
  if (q.sortOrder === "Descending" && key !== "Random") list.reverse();
  const start = q.startIndex ?? 0;
  return { Items: list.slice(start, start + (q.limit ?? 60)), TotalRecordCount: list.length };
}

export function item(id: string): any | null {
  return load()?.items[id] ?? null;
}

export function seasons(seriesId: string): any[] | null {
  const c = load();
  if (!c?.syncedAt) return null;
  const list = Object.values(c.items).filter((it) => it.Type === "Season" && it.SeriesId === seriesId);
  return list.length ? list.sort((a, b) => (a.IndexNumber ?? 0) - (b.IndexNumber ?? 0)) : null;
}

export function episodes(seriesId: string, seasonId: string): any[] | null {
  const c = load();
  if (!c?.syncedAt) return null;
  const list = Object.values(c.items).filter(
    (it) => it.Type === "Episode" && it.SeriesId === seriesId && (it.SeasonId === seasonId || it.ParentId === seasonId)
  );
  return list.length
    ? list.sort((a, b) => (a.ParentIndexNumber ?? 0) - (b.ParentIndexNumber ?? 0) || (a.IndexNumber ?? 0) - (b.IndexNumber ?? 0))
    : null;
}

/** The video libraries as last synced. */
export function views(): any[] | null {
  const c = load();
  return c?.syncedAt ? c.views : null;
}
