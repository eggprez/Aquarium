/**
 * Music with the server away, beyond the downloads themselves (the Apple
 * app's `OfflineMusicLibrary` and `PendingFavorites`):
 *
 * - The playlists, saved as names and song ids at most every six hours while
 *   online, so a playlist page can list its downloaded songs with no server.
 * - Favourites set while offline (or while the server refuses), kept here and
 *   sent when the connection comes back.
 */
import * as api from "./api";
import * as m from "./musicApi";

export const PLAYLISTS_KEY = "aquarium.music-saved-playlists";
export const FAV_PENDING_KEY = "aquarium.music-fav-pending";
export const SNAPSHOT_EVERY_MS = 6 * 60 * 60 * 1000;

export interface SavedPlaylist {
  Id: string;
  Name: string;
  ids: string[];
}

function read<T>(key: string, fallback: T): T {
  try {
    return (JSON.parse(localStorage.getItem(key) ?? "null") as T) ?? fallback;
  } catch {
    return fallback;
  }
}

function write(key: string, value: unknown): void {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // Storage full: offline pages just know less.
  }
}

/** The playlists as last saved (none before the first save). */
export function savedPlaylists(): SavedPlaylist[] {
  return read<{ at: number; lists: SavedPlaylist[] }>(PLAYLISTS_KEY, { at: 0, lists: [] }).lists ?? [];
}

let snapshotting: Promise<void> | null = null;

/**
 * Save the playlists' names and songs, when online and the last save is six
 * hours old (or `force`). One at a time; failures leave the last save alone.
 */
export function snapshotPlaylists(force = false, now = Date.now()): Promise<void> {
  if (api.isOffline()) return Promise.resolve();
  const at = read<{ at: number }>(PLAYLISTS_KEY, { at: 0 }).at ?? 0;
  if (!force && now - at < SNAPSHOT_EVERY_MS) return Promise.resolve();
  snapshotting ??= (async () => {
    try {
      const lists = await m.audioPlaylists();
      const out: SavedPlaylist[] = [];
      for (const p of lists) {
        const items = await m.playlistItems(p.Id);
        out.push({ Id: p.Id, Name: p.Name ?? "", ids: items.map((i) => i.Id) });
      }
      write(PLAYLISTS_KEY, { at: now, lists: out });
    } catch {
      // Keep what was saved before.
    } finally {
      snapshotting = null;
    }
  })();
  return snapshotting;
}

/** Favourites waiting for the server: id → favourite or not. */
export function pendingFavorites(): Record<string, boolean> {
  return read<Record<string, boolean>>(FAV_PENDING_KEY, {});
}

/**
 * Mark a song, album, artist or playlist a favourite or not. Offline, or when
 * the server can't be reached, it is kept and sent later; the answer says
 * which ("saved" or "queued").
 */
export async function setMusicFavorite(id: string, favorite: boolean): Promise<"saved" | "queued"> {
  if (!api.isOffline()) {
    try {
      await api.setFavorite(id, favorite);
      const pending = pendingFavorites();
      if (id in pending) {
        delete pending[id];
        write(FAV_PENDING_KEY, pending);
      }
      return "saved";
    } catch (e: any) {
      // A refusal is an answer; only an unreachable server queues.
      if (!api.isOffline() && !/network|connect|timed out|unreachable/i.test(String(e?.message ?? e))) throw e;
    }
  }
  write(FAV_PENDING_KEY, { ...pendingFavorites(), [id]: favorite });
  return "queued";
}

/** Send the queued favourites; each one sent leaves the queue. */
export async function flushFavorites(): Promise<number> {
  if (api.isOffline()) return 0;
  const pending = pendingFavorites();
  let sent = 0;
  for (const [id, fav] of Object.entries(pending)) {
    try {
      await api.setFavorite(id, fav);
      delete pending[id];
      sent++;
    } catch {
      // Try again next time the connection comes back.
    }
  }
  write(FAV_PENDING_KEY, pending);
  return sent;
}

let wired = false;

/** Flush the queue and refresh the playlist save whenever the server is back. */
export function wireMusicOffline(): void {
  if (wired) return;
  wired = true;
  document.addEventListener("aquarium-connectivity", (e) => {
    if ((e as CustomEvent).detail?.offline) return;
    void flushFavorites();
    void snapshotPlaylists();
  });
}
