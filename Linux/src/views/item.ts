import * as api from "../api";
import { blurhashUrl } from "../blurhash";
import { attachSelection } from "../selection";
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import {
  playItem,
  startDownload,
  downloadSeason,
  downloadSeries,
  QUALITY_CHOICES,
  isDownloadArriving,
  arrivingInSeries,
  stopDownloads,
  redownload,
  redownloadWarning,
} from "../playback";
import {
  el,
  clear,
  asButton,
  art,
  openMenu,
  toast,
  attachContextMenu,
  openActionMenu,
  queueActions,
  askAddToNextUp,
  itemActions,
  downloadLabel,
  versionPages,
  emptyState,
  errorState,
  skeletonDetail,
  skeletonRow,
  skeletonRows,
  scrollRow,
  section,
  cardRow,
  icon,
  noartIcon,
  heroTitle,
  ambientTint,
} from "../ui";
import { getCached, setCached, itemSignature } from "../cache";
import { tmdbIdOf } from "../seerr";
import { seerrItemHooks, seerrLikeThis } from "./requests";

interface ItemData {
  item: any;
  seasons: any[];
  playTarget: any;
}

const itemCacheKey = (id: string): string => `item:${id}`;

/**
 * Fetches everything a detail page needs and caches it under the item's id.
 * Exported so a card can warm this before it's ever clicked — see
 * `prefetch.ts`, which calls this while a card sits under keyboard focus or
 * the pointer, so pressing Enter usually finds the page already in cache.
 *
 * Deduplicated: a prefetch and the page's own load landing on the same id at
 * nearly the same moment share one request rather than firing two.
 */
const inFlight = new Map<string, Promise<ItemData>>();

export function fetchItemData(itemId: string): Promise<ItemData> {
  const existing = inFlight.get(itemId);
  if (existing) return existing;
  const p = (async (): Promise<ItemData> => {
    const item = await api.getItem(itemId);
    // A series needs its seasons and its next episode before the hero can be
    // drawn, so both are fetched here and the page paints in one go rather
    // than growing a play button a second after the artwork.
    let seasons: any[] = [];
    let playTarget: any = null;
    if (item.Type === "Series") {
      // Seasons and Next Up don't depend on each other, so they go out
      // together rather than chaining another round trip onto the hero.
      const [seasonList, nextUp] = await Promise.all([
        api.getSeasons(item.Id).catch(() => []),
        api.getSeriesNextUp(item.Id).catch(() => null),
      ]);
      seasons = seasonList;
      playTarget = nextUp ?? (await firstUnplayedEpisode(item.Id, seasons));
    }
    const data: ItemData = { item, seasons, playTarget };
    setCached(itemCacheKey(itemId), data);
    return data;
  })().finally(() => inFlight.delete(itemId));
  inFlight.set(itemId, p);
  return p;
}

function itemDataSignature(d: ItemData): string {
  // The TMDB id is part of it: a page cached before the item carried one is
  // drawn again once it does, so what Seerr adds to the page can appear.
  return `${itemSignature([d.item, d.playTarget, ...d.seasons])}|${tmdbIdOf(d.item) ?? ""}`;
}

function metaChips(item: any): HTMLElement {
  const bits: (HTMLElement | string)[] = [];
  if (api.releaseYear(item)) bits.push(el("span", {}, [String(api.releaseYear(item))]));
  if (item.RunTimeTicks) bits.push(el("span", {}, [api.ticksToText(item.RunTimeTicks)]));
  if (item.OfficialRating) bits.push(el("span", { class: "chip" }, [item.OfficialRating]));
  if (item.CommunityRating) {
    bits.push(el("span", { class: "meta-rating" }, [icon("star"), item.CommunityRating.toFixed(1)]));
  }
  for (const g of (item.Genres ?? []).slice(0, 4)) bits.push(el("span", { class: "chip" }, [g]));
  return el("div", { class: "detail-meta" }, bits);
}

/**
 * What the file on the server actually is — "1080p · HEVC · EAC3 · 5.1 · 8.4
 * GiB". The Quality menu right below it offers a bitrate ladder; without this
 * there was nothing on the page saying what the ladder was measured against.
 */
function sourceLine(item: any): HTMLElement | null {
  const bits = api.mediaSummary(item);
  return bits.length ? el("div", { class: "detail-source" }, [bits.join(" · ")]) : null;
}

/** "Directed by …", "Written by …" — one line, from the People list. */
function crewLine(people: any[]): HTMLElement | null {
  const names = (type: string): string[] =>
    people.filter((p) => p.Type === type).map((p) => p.Name).filter(Boolean).slice(0, 3);
  const parts = [
    names("Director").length ? `Directed by ${names("Director").join(", ")}` : null,
    names("Writer").length ? `Written by ${names("Writer").join(", ")}` : null,
  ].filter(Boolean);
  return parts.length ? el("div", { class: "detail-crew" }, [parts.join("  ·  ")]) : null;
}

/** One cast member: headshot, name, and the part they played. */
function personCard(p: any): HTMLElement {
  const img = p.PrimaryImageTag
    ? api.imageUrl({ Id: p.Id, PrimaryImageTag: p.PrimaryImageTag }, "Primary", 240)
    : null;
  // Their own page (person.ts): who they are and what of theirs is here. A
  // credit with no id — rare, from a hand-edited NFO — searches the name.
  const open = (): void => {
    location.hash = p.Id ? `#/person/${p.Id}` : `#/search/${encodeURIComponent(p.Name)}`;
  };
  return el(
    "div",
    {
      class: "person-card",
      role: "button",
      tabindex: "0",
      "aria-label": p.Name,
      onClick: open,
      onKeydown: (ev: KeyboardEvent) => {
        if (ev.key !== "Enter" && ev.key !== " ") return;
        ev.preventDefault();
        open();
      },
    },
    [
      el("div", { class: "person-photo" }, [art(img, () => noartIcon("people", 26))]),
      el("div", { class: "person-name" }, [p.Name ?? ""]),
      el("div", { class: "person-role" }, [p.Role ? `as ${p.Role}` : p.Type ?? ""]),
    ]
  );
}

/**
 * Everything below the hero. A movie's page used to stop at the play buttons
 * and leave the rest of the window empty; a series at least had its seasons.
 * Cast comes off the item we already loaded, so it paints immediately —
 * "More like this" is a second request and lands when it lands.
 */
function detailExtras(root: HTMLElement, item: any): void {
  // Directors and writers lead, then the cast: the Apple page's Cast & Crew.
  const people: any[] = item.People ?? [];
  const seen = new Set<string>();
  const once = (p: any): boolean => {
    const k = `${p.Id ?? p.Name}:${p.Type}`;
    return !seen.has(k) && !!seen.add(k);
  };
  const crew = people.filter((p) => p.Type === "Director" || p.Type === "Writer").filter(once);
  const cast = people.filter((p) => p.Type === "Actor" || p.Type === "GuestStar").filter(once);
  if (cast.length || crew.length) {
    root.append(
      section(
        crew.length ? "Cast & Crew" : "Cast",
        scrollRow(el("div", { class: "card-row" }, [...crew.slice(0, 6), ...cast.slice(0, 24)].map(personCard)))
      )
    );
  }

  const slot = section("More like this", skeletonRow(7));
  root.append(slot);
  void api
    .getSimilar(item.Id)
    .then((items) => {
      if (!document.contains(slot)) return;
      // No recommendations is the common case for a thin library; the section
      // disappears rather than sitting there empty.
      if (!items.length) slot.remove();
      else slot.replaceWith(section("More like this", cardRow(items)));
    })
    .catch(() => slot.remove());

  // And from Seerr, what is like it but not here yet.
  const likeThis = seerrLikeThis(item, (id) => api.getItem(id));
  if (likeThis) root.append(likeThis);
}

/** The first of a title's web trailers with an address a browser can open
 *  (nearly always YouTube), or null. The Apple app's `Trailers.remote`. */
export function remoteTrailer(item: any): string | null {
  for (const t of item?.RemoteTrailers ?? []) {
    const raw = typeof t?.Url === "string" ? t.Url.trim() : "";
    if (/^https?:\/\/[^/\s]+/i.test(raw)) return raw;
  }
  return null;
}

/** Whether a film or show has a trailer to offer: a file on the server, or
 *  one on the web. */
export function hasTrailer(item: any): boolean {
  if (item?.Type !== "Movie" && item?.Type !== "Series") return false;
  return (item.LocalTrailerCount ?? 0) > 0 || remoteTrailer(item) != null;
}

/** A trailer file on the server plays in the app; otherwise the web one opens
 *  in the browser, as the Apple app hands it to the system. */
export async function playTrailer(item: any): Promise<void> {
  if ((item.LocalTrailerCount ?? 0) > 0) {
    const local = (await api.localTrailers(item.Id).catch(() => []))[0];
    if (local) {
      await playItem(local, { resume: false }, { stream: true });
      return;
    }
  }
  const url = remoteTrailer(item);
  if (!url) {
    toast("That trailer couldn't be found", "error");
    return;
  }
  try {
    await invoke("open_web_link", { url });
  } catch (e: any) {
    toast(String(e?.message ?? e), "error");
  }
}

function trailerButton(item: any): HTMLElement | null {
  if (!hasTrailer(item)) return null;
  return el("button", {
    class: "btn",
    title: (item.LocalTrailerCount ?? 0) > 0 ? "Play the trailer" : "Open the trailer in your browser",
    onClick: () => void playTrailer(item),
  }, [icon("play"), "Trailer"]);
}

/** The star on a title's page: in or out of Favorites, said either way. */
function favoriteButton(item: any): HTMLElement {
  const btn = el("button", {
    class: "btn",
    onClick: async () => {
      const next = !item.UserData?.IsFavorite;
      try {
        await api.setFavorite(item.Id, next);
        item.UserData = item.UserData ?? {};
        item.UserData.IsFavorite = next;
        sync();
      } catch (e: any) {
        toast(e.message ?? String(e), "error");
      }
    },
  });
  const sync = (): void => {
    const on = !!item.UserData?.IsFavorite;
    btn.title = on ? "Remove from Favorites" : "Add to Favorites";
    btn.classList.toggle("active", on);
    btn.replaceChildren(icon(on ? "star" : "star-outline"), on ? "Favorite" : "Favorite");
  };
  sync();
  return btn;
}

function playButtons(item: any): HTMLElement {
  const actions = el("div", { class: "detail-actions" });
  const resumeTicks = item.UserData?.PlaybackPositionTicks ?? 0;

  if (resumeTicks > 0) {
    const left = api.remainingText(item.RunTimeTicks, resumeTicks);
    actions.append(
      el("button", { class: "btn primary", onClick: () => playItem(item, { resume: true }) }, [
        icon("play"),
        left ? `Resume (${left} left)` : "Resume",
      ]),
      el("button", { class: "btn", onClick: () => playItem(item, { resume: false }) }, ["Play from start"])
    );
  } else {
    actions.append(
      el("button", { class: "btn primary", onClick: () => playItem(item, { resume: false }) }, [
        icon("play"),
        "Play",
      ])
    );
  }

  // Up Next: queue it to play after what's on now.
  const queue = queueActions(item);
  if (queue.length) {
    const uWrap = el("div", { class: "menu-wrap" });
    const uBtn = el("button", { class: "btn", title: "Play next, or later, after what's playing" }, ["Up Next", icon("chevron-down")]);
    uBtn.addEventListener("click", () => openActionMenu(uBtn, null, queue));
    uWrap.append(uBtn);
    actions.append(uWrap);
  }

  // Stream quality menu
  const qWrap = el("div", { class: "menu-wrap" });
  const qBtn = el("button", { class: "btn" }, ["Quality", icon("chevron-down")]);
  qBtn.addEventListener("click", () =>
    openMenu(qBtn, (menu) => {
      menu.append(el("div", { class: "menu-label" }, ["Stream as"]));
      // The same ladder the in-player menu and the adaptive policy use: a
      // second copy here drifted from it the moment either one changed.
      for (const q of QUALITY_CHOICES) {
        menu.append(
          el("button", {
            onClick: () => {
              menu.remove();
              // An explicit bitrate streams even when the item is downloaded.
              playItem(item, { resume: true, maxBitrate: q.maxBitrate }, { stream: true });
            },
          }, [q.label])
        );
      }
    })
  );
  qWrap.append(qBtn);
  actions.append(qWrap);

  // Download menu
  const dWrap = el("div", { class: "menu-wrap" });
  const dBtn = el("button", { class: "btn", id: "item-download" }, [icon("download"), "Download", icon("chevron-down")]);
  watchDownloadButton(dBtn, item.Id);
  dBtn.addEventListener("click", () =>
    openMenu(dBtn, (menu) => {
      if (isDownloadArriving(item.Id)) {
        startOverChoices(menu, [item], [item.Id], redownloadWarning(), (q, [it]) => downloadLabel(it, q));
        return;
      }
      menu.append(el("div", { class: "menu-label" }, ["Download as"]));
      versionPages(menu, [item], ([it]) => {
        for (const q of api.downloadQualityChoices()) {
          menu.append(
            el("button", {
              onClick: async () => {
                menu.remove();
                try {
                  await startDownload(it, q);
                } catch (e: any) {
                  toast(`Download failed to start: ${e.message ?? e}`, "error");
                }
              },
            }, [downloadLabel(it, q)])
          );
        }
      });
    })
  );
  dWrap.append(dBtn);
  actions.append(dWrap);

  // Watched toggle
  const watchBtn = el("button", {
    class: "btn",
    onClick: async () => {
      try {
        await api.markPlayed(item.Id, !item.UserData?.Played);
        item.UserData = item.UserData ?? {};
        item.UserData.Played = !item.UserData.Played;
        syncWatchBtn();
      } catch (e: any) {
        toast(e.message ?? String(e), "error");
      }
    },
  });
  // The label carries an icon now, so it's rebuilt rather than assigned to.
  const syncWatchBtn = (): void => {
    const on = !!item.UserData?.Played;
    watchBtn.title = on ? "Mark unwatched" : "Mark watched";
    watchBtn.replaceChildren(...(on ? [icon("check"), "Watched"] : ["Mark watched"]));
  };
  syncWatchBtn();
  actions.append(watchBtn, favoriteButton(item));
  const trailer = trailerButton(item);
  if (trailer) actions.append(trailer);
  // Right-clicking the hero reaches everything else (favorites, go to series…).
  (actions as any).__syncWatchLabel = syncWatchBtn;

  return actions;
}

/**
 * Drift the backdrop against the page as it scrolls. The detail page opens as a
 * full-width still and then turns into a list; without this the artwork slides
 * away at exactly the speed of the text on top of it, and the whole thing reads
 * as one flat sheet moving. At 0.4× the backdrop hangs back and the page comes
 * over it.
 *
 * The listener retires itself once the hero is gone, which is how a view that
 * never gets an explicit teardown call cleans up after itself.
 */
/**
 * The hash a title page's wash is drawn from: the backdrop's (an episode's
 * is its show's, which the server lists with the episode), else the
 * poster's. Null leaves the page on its plain background.
 */
export function washHash(item: any): string | null {
  const backdrops = item?.ImageBlurHashes?.Backdrop;
  if (backdrops && typeof backdrops === "object") {
    const tags: string[] = [...(item.BackdropImageTags ?? []), ...(item.ParentBackdropImageTags ?? [])];
    for (const tag of tags) {
      const h = backdrops[tag];
      if (typeof h === "string" && h.length > 5) return h;
    }
  }
  return api.imageHash(item, "Primary");
}

/**
 * The backdrop as a wash under the header, the way the Mac and iPad draw it:
 * colour rather than a picture, dimmed, and gone by the foot of the header.
 * It is the image's BlurHash, decoded to a 32 px picture and stretched, so it
 * costs no download, no blur filter and nothing on scroll (the moving 1600 px
 * backdrop it replaces repainted the whole page every frame of a scroll).
 */
export function detailWash(item: any): HTMLElement | null {
  const url = blurhashUrl(washHash(item), 32);
  if (!url) return null;
  return el("div", { class: "detail-wash", "aria-hidden": "true", style: `background-image:url("${url}")` });
}

export type DownloadButtonState = "done" | "busy" | "failed" | null;

/**
 * Where a title's file is, for its Download button, as the Apple app's says:
 * on its way (queued, running or paused) wins over an older copy, then a
 * finished file, then a failed one. Null is nothing here: plain "Download".
 */
export function downloadButtonState(id: string, records: any[], arriving: boolean): DownloadButtonState {
  if (arriving) return "busy";
  const mine = records.filter((d) => d?.item_id === id);
  if (mine.some((d) => d.status === "complete" && d.path)) return "done";
  if (mine.some((d) => d.status === "downloading" || d.status === "paused")) return "busy";
  if (mine.some((d) => d.status === "error")) return "failed";
  return null;
}

const DOWNLOAD_BUTTON: Record<Exclude<DownloadButtonState, null> | "none", { label: string; icon: "download" | "check" | "error" }> = {
  none: { label: "Download", icon: "download" },
  done: { label: "Downloaded", icon: "check" },
  busy: { label: "Downloading…", icon: "download" },
  failed: { label: "Download Failed", icon: "error" },
};

function paintDownloadButton(btn: HTMLElement, st: DownloadButtonState): void {
  const key = st ?? "none";
  if (btn.dataset.state === key) return;
  btn.dataset.state = key;
  const look = DOWNLOAD_BUTTON[key];
  btn.replaceChildren(icon(look.icon), look.label, icon("chevron-down"));
}

/**
 * Keep a title page's Download button saying what is here, from the
 * backend's list and the queue, until the button leaves the page. The
 * listeners retire themselves then.
 */
function watchDownloadButton(btn: HTMLElement, id: string): void {
  let unlisten: (() => void) | null = null;
  let gone = false;
  let t = 0;
  const refresh = async (): Promise<void> => {
    if (gone) return;
    // Built off the page and painted once before it lands; gone only after that.
    if (btn.isConnected === false && btn.dataset.state !== undefined) {
      gone = true;
      document.removeEventListener("aquarium-download-queue", soon);
      unlisten?.();
      return;
    }
    const records = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
    paintDownloadButton(btn, downloadButtonState(id, records ?? [], isDownloadArriving(id)));
  };
  const soon = (): void => {
    clearTimeout(t);
    t = window.setTimeout(() => void refresh(), 300);
  };
  document.addEventListener("aquarium-download-queue", soon);
  void listen("download-progress", (ev) => {
    const state = (ev.payload as any)?.state;
    if ((ev.payload as any)?.item_id === id && ["complete", "error", "canceled", "paused"].includes(state)) soon();
  })
    .then((u) => {
      if (gone) u();
      else unlisten = u;
    })
    .catch(() => {});
  void refresh();
}

/** "S2E4", or "" when the episode carries no numbering. */
function epCode(ep: any): string {
  const s = ep.ParentIndexNumber, e = ep.IndexNumber;
  return s != null && e != null ? `S${s}E${e}` : "";
}

/**
 * Fallback for the series play button when the server's Next Up is empty — a
 * show that was never started, or one it considers finished. Picks the first
 * unwatched episode of the first season, else that season's opener.
 */
async function firstUnplayedEpisode(seriesId: string, seasons: any[]): Promise<any | null> {
  const first = seasons[0];
  if (!first) return null;
  const eps = await api.getEpisodes(seriesId, first.Id).catch(() => []);
  return eps.find((e: any) => !e.UserData?.Played) ?? eps[0] ?? null;
}

/**
 * Hero actions for a series: a caption naming what's next plus the buttons to
 * start it. Without this a series page is a dead end — you have to pick a
 * season and hunt for the episode you were on.
 */
function seriesHeroActions(target: any | null): (HTMLElement | null)[] {
  if (!target) return [null, el("div", { class: "detail-actions" })];

  const resumeTicks = target.UserData?.PlaybackPositionTicks ?? 0;
  const code = epCode(target);
  const left = resumeTicks > 0 ? api.remainingText(target.RunTimeTicks, resumeTicks) : "";

  const caption = el("div", { class: "detail-nextup" }, [
    resumeTicks > 0 ? "Resume · " : "Next up · ",
    el("strong", {}, [[code, target.Name].filter(Boolean).join(" · ")]),
    left ? ` — ${left} left` : "",
  ]);

  const actions = el("div", { class: "detail-actions" });
  if (resumeTicks > 0) {
    actions.append(
      el("button", { class: "btn primary", onClick: () => playItem(target, { resume: true }) }, [
        icon("play"),
        `Resume${code ? ` ${code}` : ""}`,
      ]),
      el("button", { class: "btn", onClick: () => playItem(target, { resume: false }) }, [
        "Play from start",
      ])
    );
  } else {
    actions.append(
      el("button", { class: "btn primary", onClick: () => playItem(target, { resume: false }) }, [
        icon("play"),
        `Play${code ? ` ${code}` : ""}`,
      ])
    );
  }
  return [caption, actions];
}

function episodeRow(ep: any): HTMLElement {
  const img = api.imageUrl(ep, "Primary", 400);
  const pct =
    ep.UserData?.PlaybackPositionTicks && ep.RunTimeTicks
      ? Math.min(100, (ep.UserData.PlaybackPositionTicks / ep.RunTimeTicks) * 100)
      : 0;
  const code = ep.IndexNumber != null ? `${ep.IndexNumber}. ` : "";

  const dlBtn = el("button", { class: "btn small icon", title: "Download", "aria-label": "Download" }, [
    icon("download"),
  ]);
  const dlWrap = el("div", { class: "menu-wrap" }, [dlBtn]);
  dlBtn.addEventListener("click", (ev) => {
    ev.stopPropagation();
    openMenu(dlBtn, (menu) => {
      if (isDownloadArriving(ep.Id)) {
        startOverChoices(menu, [ep], [ep.Id], redownloadWarning(), (q, [it]) => downloadLabel(it, q));
        return;
      }
      menu.append(el("div", { class: "menu-label" }, ["Download as"]));
      versionPages(menu, [ep], ([it]) => {
        for (const q of api.downloadQualityChoices()) {
          menu.append(
            el("button", {
              onClick: () => {
                menu.remove();
                startDownload(it, q).catch((e) => toast(String(e), "error"));
              },
            }, [downloadLabel(it, q)])
          );
        }
      });
    });
  });

  const played = !!ep.UserData?.Played;
  // Original air date, in whatever format the desktop is set to. It's the one
  // piece of context that says where an episode sits in a show's life, and the
  // rows had room for it.
  const aired = ep.PremiereDate
    ? new Date(ep.PremiereDate).toLocaleDateString(undefined, {
        day: "numeric",
        month: "short",
        year: "numeric",
      })
    : "";
  const meta = [api.ticksToText(ep.RunTimeTicks), aired].filter(Boolean).join("  ·  ");

  const play = (): void => {
    playItem(ep, { resume: true });
  };

  // Compact, as the Mac's season list is: a still the height of two lines,
  // the name on one, and runtime, air date and the start of the overview on
  // the other. Play and Download come up under the pointer or focus.
  const row = el("div", {
    class: `ep-row${played ? " watched" : ""}`,
    role: "button",
    tabindex: "0",
    "aria-label": `Play ${code}${ep.Name ?? ""}`,
    // Read by the selection (Ctrl-click, Shift-click) and by prefetch.
    "data-item-id": ep.Id,
    title: ep.Overview ?? "",
    // A double-click plays, as a Mac list row does; a single click on the
    // still does too.
    onDblclick: (ev: MouseEvent) => {
      if ((ev.target as Element).closest("button, .ep-thumb")) return;
      play();
    },
    onKeydown: (ev: KeyboardEvent) => {
      if (ev.key !== "Enter" && ev.key !== " ") return;
      if (ev.target !== ev.currentTarget) return; // a button inside the row
      ev.preventDefault();
      play();
    },
  }, [
    el("div", { class: "ep-thumb", onClick: play }, [
      art(img, () => noartIcon("play")),
      pct > 1
        ? el("div", { class: "progress-strip" }, [el("div", { style: `width:${pct}%` })])
        : null,
      el("div", { class: "play-overlay" }, [el("span", { class: "pbtn" }, [icon("play", 14)])]),
    ]),
    el("div", { class: "ep-body" }, [
      el("h4", {}, [`${code}${ep.Name}`, played ? icon("check", 14) : null]),
      el("div", { class: "ep-line" }, [
        el("span", { class: "card-sub" }, [meta]),
        ep.Overview ? el("span", { class: "ep-overview" }, [ep.Overview]) : null,
      ]),
    ]),
    el("div", { class: "ep-actions" }, [
      el("button", { class: "btn small primary", onClick: () => playItem(ep, { resume: true }) }, [
        icon("play"),
        "Play",
      ]),
      dlWrap,
    ]),
  ]);
  attachContextMenu(row, ep.Name ?? null, () =>
    itemActions(ep, { onChanged: () => row.replaceWith(episodeRow(ep)), includeDetails: true })
  );
  return row;
}

/** A season's quality row: the rung and about what all its episodes weigh. */
function seasonLabel(eps: any[], q: api.DownloadQuality): string {
  const total = eps.reduce((sum, ep) => {
    const e = api.estimateDownloadSize(ep, api.effectiveDownloadQuality(ep, q));
    return e == null ? sum : sum + e;
  }, 0);
  return total > 0 ? `${q.label} · ${q.original ? "" : "~"}${api.bytesToText(total)}` : q.label;
}

/**
 * A Download menu opened again on something already on its way: a red Stop
 * Downloading first, where a long list of rungs can't push it out of sight,
 * then the rungs under a warning that choosing one stops what is coming down
 * and downloads it again. `items` (or a way to fetch them) is everything the
 * menu is for; `arriving` the ids of it on their way now. Items to hand that
 * have several versions are offered by version first (`versionPages`), and
 * `label` is given them in the version whose qualities it names.
 */
export function startOverChoices(
  menu: HTMLElement,
  items: any[] | (() => Promise<any[]>),
  arriving: string[],
  warning: string,
  label: (q: api.DownloadQuality, items: any[]) => string
): void {
  menu.append(
    el("button", {
      class: "danger",
      "data-testid": "download-stop",
      onClick: async () => {
        menu.remove();
        const stopped = await stopDownloads(arriving);
        toast(stopped === 1 ? "Download stopped" : `Stopped ${stopped} downloads`, "ok");
      },
    }, [icon("close"), "Stop Downloading"]),
    el("div", { class: "menu-label", "data-testid": "download-redo-warning" }, [warning])
  );
  versionPages(menu, typeof items === "function" ? [] : items, (known) => {
    for (const q of api.downloadQualityChoices()) {
      menu.append(
        el("button", {
          onClick: async () => {
            menu.remove();
            try {
              const list = typeof items === "function" ? await items() : known;
              const r = await redownload(list, q);
              if (r.cancelled) return;
              const total = r.queued + r.restarted;
              if (!total) toast("Everything is already downloaded");
              else if (list.length === 1) toast(`Downloading again · ${q.label}`, "ok");
              else toast(`Downloading ${total} episode${total === 1 ? "" : "s"} again · ${q.label}`, "ok");
            } catch (e: any) {
              toast(`Download failed to start: ${e.message ?? e}`, "error");
            }
          },
        }, [label(q, known)])
      );
    }
  });
}

function seasonDownloadBar(eps: any[]): HTMLElement {
  const btn = el("button", { class: "btn small" }, [
    icon("download"),
    `Download season · ${eps.length} ep`,
  ]);
  btn.addEventListener("click", () =>
    openMenu(btn, (menu) => {
      const arriving = eps.filter((ep) => isDownloadArriving(ep.Id)).map((ep) => ep.Id);
      if (arriving.length) {
        startOverChoices(menu, eps, arriving, redownloadWarning(arriving.length), (q, list) => seasonLabel(list, q));
        return;
      }
      menu.append(el("div", { class: "menu-label" }, ["Download all episodes as"]));
      versionPages(menu, eps, (eps) => {
        for (const q of api.downloadQualityChoices()) {
          const label = seasonLabel(eps, q);
          menu.append(
            el("button", {
              onClick: async () => {
                menu.remove();
                try {
                  const { queued, skipped, cancelled } = await downloadSeason(eps, q);
                  if (cancelled) return;
                  if (queued) {
                    toast(
                      `Queued ${queued} episode${queued === 1 ? "" : "s"}` +
                        (skipped ? `, skipped ${skipped} already downloaded` : ""),
                      "ok"
                    );
                  } else {
                    toast("All episodes are already downloaded or queued");
                  }
                } catch (e: any) {
                  toast(`Season download failed: ${e.message ?? e}`, "error");
                }
              },
            }, [label])
          );
        }
      });
    })
  );
  return el("div", { class: "season-actions" }, [
    el("div", { class: "menu-wrap" }, [btn]),
  ]);
}

/** "Download whole show" bar above the season tabs. Episode lists are fetched
 *  lazily (one request per season) only once a quality is picked, so opening a
 *  series page costs nothing extra. */
function seriesDownloadBar(item: any, seasons: any[]): HTMLElement {
  const label = `Download series · ${seasons.length} season${seasons.length === 1 ? "" : "s"}`;
  const btn = el("button", { class: "btn small" }, [icon("download"), label]);

  async function queueWholeSeries(q: api.DownloadQuality): Promise<void> {
    btn.disabled = true;
    btn.textContent = "Collecting episodes…";
    try {
      const { queued, skipped, cancelled } = await downloadSeries(item.Id, q, seasons);
      if (cancelled) return;
      if (queued) {
        toast(
          `Queued ${queued} episode${queued === 1 ? "" : "s"} from ${seasons.length} season${seasons.length === 1 ? "" : "s"}` +
            (skipped ? `, skipped ${skipped} already downloaded` : ""),
          "ok"
        );
      } else {
        toast("Every episode is already downloaded or queued");
      }
    } catch (e: any) {
      toast(`Series download failed: ${e.message ?? e}`, "error");
    } finally {
      btn.disabled = false;
      btn.replaceChildren(icon("download"), label);
    }
  }

  btn.addEventListener("click", () =>
    openMenu(btn, (menu) => {
      const arriving = arrivingInSeries(item.Id);
      if (arriving.length) {
        // The episodes themselves are fetched only once a quality is chosen,
        // as for a first download.
        startOverChoices(menu, async () => {
          const all: any[] = [];
          for (const season of seasons) all.push(...(await api.getEpisodes(item.Id, season.Id).catch(() => [])));
          return all;
        }, arriving, redownloadWarning(arriving.length), (q) => q.label);
        return;
      }
      menu.append(el("div", { class: "menu-label" }, ["Download every episode as"]));
      for (const q of api.downloadQualityChoices()) {
        menu.append(
          el("button", {
            onClick: () => {
              menu.remove();
              void queueWholeSeries(q);
            },
          }, [q.label])
        );
      }
    })
  );

  return el("div", { class: "season-actions" }, [el("div", { class: "menu-wrap" }, [btn])]);
}

/** Everything from the hero down. Rebuilt on the first paint of an item and on
 *  any later paint whose data actually changed — a revisit that found nothing
 *  new never reaches this at all. */
function paintItem(page: HTMLElement, data: ItemData): void {
  clear(page);
  const root = page;
  const { item, seasons, playTarget } = data;

  // Episodes get their series' backdrop for a nicer hero.
  const backdropSource =
    item.BackdropImageTags?.length ? item :
    item.ParentBackdropItemId
      ? { Id: item.ParentBackdropItemId, BackdropImageTags: item.ParentBackdropImageTags ?? [] }
      : item;
  // Only read for its colour now (the poster's glow); a small copy does that.
  const backdrop = api.imageUrl(backdropSource, "Backdrop", 400);
  const poster = api.imageUrl(item, "Primary", 500);

  let title = item.Name;
  let subtitle = "";
  if (item.Type === "Episode") {
    title = item.Name;
    const s = item.ParentIndexNumber, e = item.IndexNumber;
    subtitle = `${item.SeriesName ?? ""}${s != null ? ` · Season ${s}` : ""}${e != null ? `, Episode ${e}` : ""}`;
  }

  // Series get "play what's next" buttons; everything else gets the full
  // play/quality/download/watched bar.
  const actionBar = item.Type !== "Series" ? playButtons(item) : null;
  const actionNodes = actionBar ? [actionBar] : seriesHeroActions(playTarget);
  // A show's page can put it on Next Up, on the server (see api.addToNextUp).
  if (!actionBar) {
    const bar = actionNodes[actionNodes.length - 1];
    bar?.append(
      el("button", { class: "btn", title: "Put this show on Next Up, here and in Jellyfin's other apps", onClick: () => askAddToNextUp(item) }, [icon("episodes"), "Add to Next Up…"]),
      favoriteButton(item)
    );
    const trailer = trailerButton(item);
    if (trailer) bar?.append(trailer);
  }

  // The wash gets its own clipping frame. Putting the clip on the hero itself
  // would cut off the Quality and Download dropdowns, which open inside it.
  const wash = detailWash(item);
  // The subtitle under an episode's title names its series and opens it.
  const toSeries = (): void => {
    if (item.SeriesId) location.hash = `#/item/${item.SeriesId}`;
  };
  const hero = el("div", { class: `detail-hero${wash ? " washed" : ""}` }, [
    wash ? el("div", { class: "detail-backdrop-clip" }, [wash]) : null,
    el("div", { class: "detail-inner" }, [
      el("div", { class: "detail-poster" }, [art(poster, title ?? "?", { lazy: false })]),
      el("div", { class: "detail-info" }, [
        // An episode's heading is the episode's own name, and the logo art
        // Jellyfin hands back for it is the *series'* — so title art is only
        // right where the heading and the artwork name the same thing.
        item.Type === "Episode"
          ? el("h1", { class: "detail-title" }, [title ?? ""])
          : heroTitle(item, title ?? "", "detail-title"),
        subtitle
          ? el("div", {
              class: "detail-meta clickable",
              onClick: toSeries,
              ...(item.SeriesId ? asButton(toSeries) : {}),
            }, [subtitle])
          : null,
        metaChips(item),
        item.Taglines?.[0] ? el("div", { class: "detail-tagline" }, [item.Taglines[0]]) : null,
        item.Overview ? el("p", { class: "detail-overview" }, [item.Overview]) : null,
        crewLine(item.People ?? []),
        item.Studios?.length
          ? el("div", { class: "detail-crew" }, [item.Studios.slice(0, 3).map((s: any) => s.Name).filter(Boolean).join("  ·  ")])
          : null,
        sourceLine(item),
        ...actionNodes,
      ]),
    ]),
  ]);
  // Right-click anywhere on the hero for the same menu the cards use.
  attachContextMenu(hero, item.Name ?? null, () =>
    itemActions(item, { onChanged: () => (actionBar as any)?.__syncWatchLabel?.() })
  );
  ambientTint(hero, backdrop ?? poster);
  root.append(hero);

  // What Seerr adds, where one is connected: seasons of this show, or films
  // of this collection, that aren't in the library and can be asked for.
  // Nothing at all otherwise.
  const requests = seerrItemHooks(item);
  if (requests) root.append(requests);

  if (item.Type !== "Series") {
    detailExtras(root, item);
    return;
  }

  {
    if (!seasons.length) {
      root.append(
        emptyState({
          icon: "episodes",
          title: "No seasons for this show",
          body: "Jellyfin has the series but no episodes filed under it. A library scan on the server usually fixes this.",
        })
      );
      return;
    }
    const tabs = el("div", { class: "season-tabs" });
    const epList = el("div", { class: "ep-list" });
    const seasonBar = el("div", { class: "season-bar" }, [tabs]);
    root.append(seriesDownloadBar(item, seasons), seasonBar, epList);

    // Several episodes at once, as the Mac's season list: Ctrl-click,
    // Shift-click, Ctrl+A, Esc, and Mark as Watched / Unwatched for them all.
    let seasonEps: any[] = [];
    const countText = (): string => {
      const watched = seasonEps.filter((ep: any) => ep.UserData?.Played).length;
      return `${seasonEps.length} episode${seasonEps.length === 1 ? "" : "s"} · ${watched} watched`;
    };
    const { selection: epSel, button: epSelBtn } = attachSelection({
      grid: epList,
      items: () => seasonEps,
      watchedOnly: true,
      after: () => {
        for (const node of epList.querySelectorAll<HTMLElement>(".ep-row[data-item-id]")) {
          const ep = seasonEps.find((e) => e.Id === node.dataset.itemId);
          if (ep) node.replaceWith(episodeRow(ep));
        }
        const count = epList.querySelector(".ep-count");
        if (count) count.textContent = countText();
        epSel.paint();
      },
    });

    async function showSeason(season: any, btn: HTMLElement): Promise<void> {
      tabs.querySelectorAll(".btn").forEach((b) => b.classList.remove("active"));
      btn.classList.add("active");
      clear(epList);
      seasonEps = [];
      epSel.clear();
      const loading = skeletonRows(5, "ep-row", "ep-thumb");
      epList.append(loading);
      const eps = await api.getEpisodes(item.Id, season.Id).catch(() => []);
      // A faster second click on another season already owns the list.
      if (!document.contains(loading)) return;
      clear(epList);
      if (!eps.length) {
        epList.append(
          emptyState({
            icon: "episodes",
            title: "This season is empty",
            body: `Jellyfin lists ${season.Name ?? "this season"} but has no episodes in it yet.`,
          })
        );
        return;
      }
      seasonEps = eps;
      epList.append(el("div", { class: "ep-count" }, [countText()]), seasonDownloadBar(eps));
      for (const ep of eps) epList.append(episodeRow(ep));
    }

    // Open on the season the play button would start from, so the episode
    // you're actually on is the one on screen.
    // A season asked for by name (its own link, "Go to Season") wins.
    const asked = pendingSeason?.series === item.Id ? seasons.findIndex((s: any) => s.Id === pendingSeason!.season) : -1;
    pendingSeason = null;
    const targetSeason = seasons.findIndex((s: any) => s.Id === playTarget?.SeasonId);
    const openIdx = asked >= 0 ? asked : targetSeason >= 0 ? targetSeason : 0;
    seasons.forEach((season: any, idx: number) => {
      const btn = el("button", { class: "btn small" }, [season.Name ?? `Season ${season.IndexNumber}`]);
      btn.addEventListener("click", () => showSeason(season, btn));
      // Right-click a season for Play Season Next / Later.
      attachContextMenu(btn, season.Name ?? null, () => queueActions({ ...season, SeriesId: season.SeriesId ?? item.Id }));
      tabs.append(btn);
      if (idx === openIdx) showSeason(season, btn);
    });
    // "3 Selected" after the season tabs, while something is.
    seasonBar.append(epSelBtn);
  }

  // Cast and recommendations sit below the season list, where they don't push
  // the episodes off the first screen.
  detailExtras(root, item);
}

/** A season's own address opens its show with that season showing. */
let pendingSeason: { series: string; season: string } | null = null;

function toSeasonOfShow(item: any): boolean {
  if (item?.Type !== "Season" || !item.SeriesId) return false;
  pendingSeason = { series: item.SeriesId, season: item.Id };
  // Replaced, so Back leaves the show rather than bouncing through here.
  location.replace(`#/item/${item.SeriesId}`);
  return true;
}

export async function renderItem(root: HTMLElement, itemId: string): Promise<void> {
  clear(root);
  const page = el("div", {});
  root.append(page);
  if (toSeasonOfShow(getCached<ItemData>(itemCacheKey(itemId))?.item)) return;

  // A page reached with its data already cached — a revisit, or a card that
  // sat under focus long enough for `prefetch.ts` to warm it — paints
  // instantly instead of behind a skeleton. Either way the real fetch still
  // runs behind it, so a resume position or a newly aired episode picked up
  // since the cache was written is never more than one visit stale.
  const cached = getCached<ItemData>(itemCacheKey(itemId));
  if (cached) {
    paintItem(page, cached);
  } else {
    page.append(skeletonDetail());
  }

  let data: ItemData;
  try {
    data = await fetchItemData(itemId);
  } catch (e: any) {
    if (!document.contains(page)) return; // navigated away while loading
    if (!cached) {
      clear(page);
      page.append(errorState("This page didn't load", e, () => void renderItem(root, itemId)));
    }
    return;
  }
  if (!document.contains(page)) return; // navigated away while loading
  if (toSeasonOfShow(data.item)) return;
  if (!cached || itemDataSignature(cached) !== itemDataSignature(data)) {
    paintItem(page, data);
  }
}
