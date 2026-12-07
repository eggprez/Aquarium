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
