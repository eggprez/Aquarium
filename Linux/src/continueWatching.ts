// Continue Watching's two Settings switches, shared by Home (which thins
// the row) and Settings (which shows the switches). The Apple app's
// `HomeRows.continueWatching` and `Preferences.hidesContinueKind` follow
// the same rules.

import * as api from "./api";

/** Whether Settings leaves movies (`"movies"`) or TV episodes (`"shows"`)
 *  out of Continue Watching. A switch never set follows the single
 *  `hide_continue_watching` it replaced, so an upgrade keeps Home as it was. */
export function continueWatchingHides(kind: "movies" | "shows", cfg: any = api.getConfig()): boolean {
  const own = cfg?.[`hide_continue_${kind}`];
  return typeof own === "boolean" ? own : cfg?.hide_continue_watching === true;
}

/** Continue Watching less what Settings hides: episodes are TV shows,
 *  everything else counts as a movie. Both hidden leaves nothing, and the
 *  row is left off Home. */
export function shownContinueWatching(resume: any[], cfg: any = api.getConfig()): any[] {
  const movies = continueWatchingHides("movies", cfg);
  const shows = continueWatchingHides("shows", cfg);
  if (!movies && !shows) return resume;
  return resume.filter((item) => (item?.Type === "Episode" ? !shows : !movies));
}

/** Whether Settings has Home clear old unfinished episodes (`home_clear_abandoned`,
 *  the Apple app's key). Off by default: it writes to the account's watch state. */
export function clearsAbandoned(cfg: any = api.getConfig()): boolean {
  return cfg?.home_clear_abandoned === true;
}

/** How long an episode left partway through keeps counting as one being
 *  watched once Next Up has moved past it. */
export const RECENT_WINDOW_MS = 30 * 24 * 60 * 60 * 1000;

/** Where an episode sits in its show: season, then episode. Specials are
 *  season zero and sort first. */
function order(item: any): [number, number] {
  return [item?.ParentIndexNumber ?? 0, item?.IndexNumber ?? 0];
}

function isJustBefore(episode: any, nextUp: any): boolean {
  const [season, index] = order(episode);
  const [targetSeason, targetIndex] = order(nextUp);
  if (season === targetSeason) return targetIndex - index === 1;
  return targetSeason - season === 1 && targetIndex <= 1;
}

/** Whether an in-progress episode behind Next Up is still one being watched:
 *  the one just before it (the season before, when Next Up starts a season),
 *  or anything played inside `RECENT_WINDOW_MS`. */
export function standsIn(episode: any, nextUp: any, now: number = Date.now()): boolean {
  if (isJustBefore(episode, nextUp)) return true;
  if (!api.hasPlayedDate(episode)) return false;
  return now - Date.parse(episode.UserData.LastPlayedDate) < RECENT_WINDOW_MS;
}

/**
 * The in-progress episodes Home has given up on, as the Apple app's
 * `HomeRows.abandoned`: each behind where Next Up has got to for its show and
 * no longer standing in for it (see `standsIn`). Only episodes behind Next Up:
 * one skipped ahead to is deliberate, and a show Next Up has nothing for gives
 * no point to measure from.
 */
export function abandonedEpisodes(resume: any[], nextUp: any[], now: number = Date.now()): any[] {
  const bySeries = new Map<string, any>();
  for (const item of nextUp) {
    if (item?.Type !== "Episode" || !item.SeriesId || bySeries.has(item.SeriesId)) continue;
    bySeries.set(item.SeriesId, item);
  }
  return resume.filter((item) => {
    if (item?.Type !== "Episode" || !item.SeriesId) return false;
    const target = bySeries.get(item.SeriesId);
    if (!target || target.Id === item.Id) return false;
    const [s, e] = order(item);
    const [ts, te] = order(target);
    const behind = s < ts || (s === ts && e < te);
    return behind && !standsIn(item, target, now);
  });
}

/**
 * Have the server forget the abandoned episodes. Each is its own request and
 * its own failure: one the server won't clear stays until the next load tries
 * again. Returns the ids it cleared.
 */
export async function clearAbandoned(resume: any[], nextUp: any[], now: number = Date.now()): Promise<Set<string>> {
  const cleared = new Set<string>();
  for (const item of abandonedEpisodes(resume, nextUp, now)) {
    try {
      await api.clearProgress(item.Id);
      cleared.add(item.Id);
    } catch {
      // Left for the next load.
    }
  }
  return cleared;
}
