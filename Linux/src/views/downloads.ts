import { invoke, convertFileSrc } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import * as api from "../api";
import type { IconName } from "../icons";
import {
  playLocal,
  startLocalShuffle,
  syncOfflineProgress,
  getQueuedDownloads,
  cancelQueuedDownload,
  clearDownloadQueue,
  retryDownload,
  retryFailedDownloads,
  startHeldDownload,
  discardUnfinished,
  getDownloadConcurrency,
  setDownloadConcurrency,
  MAX_DOWNLOAD_CONCURRENCY,
  isTranscodeSerial,
  setTranscodeSerial,
  isDownloadsPaused,
  setDownloadsPaused,
  downloadHoldReason,
  freeSpace,
  isWaitingForTranscode,
  isTranscodeDownload,
  itemTitle,
  type PendingDownload,
} from "../playback";
import { versionedQuality } from "../downloadVersions";
import { Selection } from "../selection";
import {
  el,
  clear,
  asButton,
  art,
  toast,
  attachContextMenu,
  emptyState,
  icon,
  skeletonGrid,
  openDialog,
  openActionMenu,
  type MenuAction,
} from "../ui";


let openSeries: string | null = null;
let currentRoot: HTMLElement | null = null;
let queueListenerInstalled = false;
let playbackListenerInstalled = false;
let deleteKeyInstalled = false;
/** Guards the self-heal re-render below against stacking up on progress ticks. */
let healingQueueTab = false;
/** Downloads the page has already redrawn itself once to show. */
const healed = new Set<string>();
/** Bumped by every `renderDownloads`, so only the latest one paints. */
let renderSeq = 0;

// ---------- Helpers ----------

function isEpisode(dl: any): boolean {
  return dl.type === "Episode" || (!!dl.series && dl.type !== "Movie");
}

function completedSub(dl: any): string {
  const s: string[] = [];
  const quality = versionedQuality(dl.version, dl.quality);
  if (quality) s.push(quality);
  if (dl.size_bytes) s.push(api.bytesToText(dl.size_bytes));
  if (dl.played) s.push("watched");
  else if (dl.position_ticks > 0 && dl.run_time_ticks) {
    s.push(`resume at ${api.ticksToText(dl.position_ticks)}`);
  }
  return s.join(" · ");
}

function dlRow(
  posterPath: string | undefined,
  title: string,
  bodyExtra: (Node | null)[],
  actions: HTMLElement,
  posterExtra: (Node | null)[] = []
): HTMLElement {
  return el("div", { class: "dl-row" }, [
    el("div", { class: "dl-poster" }, [
      posterPath ? art(convertFileSrc(posterPath), title) : null,
      ...posterExtra,
    ]),
    el("div", { class: "dl-body" }, [el("h4", {}, [title]), ...bodyExtra]),
    actions,
  ]);
}

/**
 * How much of a group of episodes has been watched, 0–1. Played episodes
 * count as 1, an in-progress episode as its fraction — so one episode at 66%
 * already puts a strip on the series/season card.
 */
function watchFraction(eps: any[]): number {
  if (!eps.length) return 0;
  let sum = 0;
  for (const e of eps) {
    if (e.played) sum += 1;
    else if (e.position_ticks > 0 && e.run_time_ticks) {
      sum += Math.min(1, e.position_ticks / e.run_time_ticks);
    }
  }
  return sum / eps.length;
}

/** ✓ badge / watch-progress strip for a downloaded item's poster. */
function watchedOverlay(dl: any): (Node | null)[] {
  const pct =
    !dl.played && dl.position_ticks > 0 && dl.run_time_ticks
      ? Math.min(100, (dl.position_ticks / dl.run_time_ticks) * 100)
      : 0;
  return [
    pct > 1 ? el("div", { class: "progress-strip" }, [el("div", { style: `width:${pct}%` })]) : null,
    dl.played ? el("div", { class: "badge played" }, [icon("check")]) : null,
  ];
}

function libCard(opts: {
  posterPath?: string;
  title: string;
  sub: string;
  overlay?: boolean;
  /** ✓ badge (fully watched). */
  played?: boolean;
  /** 0–100 progress strip along the poster bottom. */
  progressPct?: number | null;
  onOpen: () => void;
  onDelete?: () => void;
  /** Renders a shuffle badge on the poster (series cards). */
  onShuffle?: () => void;
  /** Right-click menu contents. */
  actions?: () => MenuAction[];
  /** Title shown at the top of that menu. */
  menuTitle?: string;
  /** What the Delete key does while this card is selected: ask, then remove. */
  deletes?: () => void;
  /** The tile's id in the page's selection: a film's item id, "show:<name>". */
  selectId?: string;
}): HTMLElement {
  const pct = opts.progressPct ?? 0;
  const poster = el("div", { class: "card-poster" }, [
    art(opts.posterPath ? convertFileSrc(opts.posterPath) : null, opts.title),
    pct > 1 ? el("div", { class: "progress-strip" }, [el("div", { style: `width:${pct}%` })]) : null,
    opts.played ? el("div", { class: "badge played" }, [icon("check")]) : null,
    opts.overlay
      ? el("div", { class: "play-overlay" }, [
          el("button", { class: "pbtn", "aria-label": `Play ${opts.title}` }, [icon("play", 20)]),
        ])
      : null,
    opts.onDelete
      ? el("button", {
          class: "dl-del-badge",
          title: "Delete download",
          onClick: (ev: MouseEvent) => {
            ev.stopPropagation();
            opts.onDelete!();
          },
        }, [icon("close", 15)])
      : null,
    opts.onShuffle
      ? el("button", {
          class: "dl-shuffle-badge",
          title: "Shuffle play",
          onClick: (ev: MouseEvent) => {
            ev.stopPropagation();
            opts.onShuffle!();
          },
        }, [icon("shuffle", 14)])
      : null,
  ]);
  const card = el("div", {
    class: "card",
    "aria-label": opts.sub ? `${opts.title} — ${opts.sub}` : opts.title,
    ...(opts.selectId ? { "data-item-id": opts.selectId } : {}),
    onClick: opts.onOpen,
    ...asButton(opts.onOpen),
  }, [
    poster,
    el("div", { class: "card-title" }, [opts.title]),
    el("div", { class: "card-sub" }, [opts.sub]),
  ]);
  if (opts.actions) {
    attachContextMenu(card, opts.menuTitle ?? opts.title, opts.actions);
  }
  if (opts.deletes) markDeletable(card, opts.deletes);
  return card;
}

/** Remove a download with no question asked. For what never finished — a
 *  failed or paused transfer has nothing on disk worth a dialog. A finished
 *  copy it was to replace stays, and so do its markers. */
async function deleteDownload(dl: any, root: HTMLElement): Promise<void> {
  // A retry still waiting in the queue would otherwise bring it back.
  cancelQueuedDownload(dl.item_id);
  await discardUnfinished(dl.item_id);
  if (!dl.replacing) api.forgetMediaSegments(dl.item_id);
  toast("Download deleted");
  renderDownloads(root, { keepTab: true });
}

async function deleteMany(eps: any[], root: HTMLElement): Promise<void> {
  for (const ep of eps) {
    cancelQueuedDownload(ep.item_id);
    await invoke("download_delete", { itemId: ep.item_id }).catch(() => {});
    api.forgetMediaSegments(ep.item_id);
  }
  toast(eps.length === 1 ? "Download deleted" : `Deleted ${eps.length} downloads`);
  renderDownloads(root, { keepTab: true });
}

function plural(n: number, noun: string): string {
  return `${n} ${noun}${n === 1 ? "" : "s"}`;
}

function bytesOf(list: any[]): number {
  return list.reduce((sum, d) => sum + (d.size_bytes ?? 0), 0);
}

/** Ask before deleting, the way the Apple app's Manage menu does: what goes,
 *  how much space it frees, and a button that says exactly what it does. */
function confirmDeletion(opts: {
  title: string;
  message: string;
  confirm: string;
  run: () => void;
}): void {
  const p = document.createElement("p");
  p.textContent = opts.message;
  openDialog({
    title: opts.title,
    body: [p],
    actions: [
      { label: "Cancel", primary: true },
      { label: opts.confirm, danger: true, run: opts.run },
    ],
  });
}

const seasonTitle = (n: number): string => (n >= 0 ? `Season ${n}` : "Episodes");
const seasonOf = (ep: any): number => (typeof ep.season === "number" ? ep.season : -1);

/** "2 seasons · 14 episodes", as the Apple app counts a downloaded show. */
function showCounts(eps: any[]): string {
  const seasons = new Set(eps.map(seasonOf)).size;
  return `${plural(seasons, "season")} · ${plural(eps.length, "episode")}`;
}

/** "2 seasons · 14 episodes · 9.8 GB · 3 unwatched". */
function showSummary(eps: any[]): string {
  const parts = [showCounts(eps)];
  const bytes = bytesOf(eps);
  if (bytes) parts.push(api.bytesToText(bytes));
  const unwatched = eps.filter((e) => !e.played).length;
  if (unwatched) parts.push(`${unwatched} unwatched`);
  return parts.join(" · ");
}

/** "8 episodes · 4.1 GB", for a season's header and card. */
function seasonSummary(eps: any[]): string {
  const bytes = bytesOf(eps);
  return plural(eps.length, "episode") + (bytes ? ` · ${api.bytesToText(bytes)}` : "");
}

/** " (4.1 GB)", or nothing when the sizes aren't known. */
function sizeSuffix(list: any[]): string {
  const bytes = bytesOf(list);
  return bytes ? ` (${api.bytesToText(bytes)})` : "";
}

/**
 * Ask before deleting finished downloads, saying what goes: one title by
 * name, a season or a show by its episode count, and always the bytes. What
 * is on disk is not cheap to fetch again.
 *
 * `scope` names the group the records came from, when they are all of it.
 */
function confirmDelete(
  records: any[],
  root: HTMLElement,
  scope?: { series: string; season?: number }
): void {
  if (!records.length) return;
  const n = records.length;
  const run = (): void => void deleteMany(records, root);
  if (scope && scope.season != null) {
    confirmDeletion({
      title: `Delete ${plural(n, "episode")} of ${seasonTitle(scope.season)}${sizeSuffix(records)}?`,
      message: `${seasonTitle(scope.season)} of “${scope.series}” will be removed from this computer.`,
      confirm: `Delete ${plural(n, "Episode")}`,
      run,
    });
    return;
  }
  if (scope) {
    confirmDeletion({
      title: `Delete ${n === 1 ? "the episode" : `all ${n} episodes`} of “${scope.series}”${sizeSuffix(records)}?`,
      message: `${showCounts(records)} will be removed from this computer.`,
      confirm: `Delete ${plural(n, "Episode")}`,
      run,
    });
    return;
  }
  if (n === 1) {
    const d = records[0];
    const bits = [versionedQuality(d.version, d.quality), d.size_bytes ? api.bytesToText(d.size_bytes) : null].filter(Boolean);
    confirmDeletion({
      title: `Delete “${d.name ?? d.title ?? "this download"}”?`,
      message: (bits.length ? `${bits.join(" · ")} · ` : "") + "The file is removed from this computer.",
      confirm: "Delete",
      run,
    });
    return;
  }
  confirmDeletion({
    title: `Delete ${n} downloads${sizeSuffix(records)}?`,
    message: `${plural(n, "file")} will be removed from this computer.`,
    confirm: `Delete ${n} Downloads`,
    run,
  });
}

/** Films and episodes that have been watched to the end. */
function watchedDownloads(items: any[]): any[] {
  return items.filter((d) => d.status === "complete" && d.played);
}

function confirmDeleteWatched(items: any[], root: HTMLElement, where = "everything you've watched"): void {
  const watched = watchedDownloads(items);
  if (!watched.length) {
    toast("Nothing watched to delete");
    return;
  }
  confirmDeletion({
    title: `Delete ${where}?`,
    message: `${plural(watched.length, "item")} · ${api.bytesToText(bytesOf(watched))}`,
    confirm: `Delete ${plural(watched.length, "Download")}`,
    run: () => void deleteMany(watched, root),
  });
}

/** Every download, and the queue with it. */
async function deleteEverything(root: HTMLElement): Promise<void> {
  const dropped = clearDownloadQueue();
  const items = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
  for (const d of items.filter((d) => d.status === "downloading")) {
    await invoke("download_cancel", { itemId: d.item_id }).catch(() => {});
  }
  const ids = new Set<string>(items.map((d) => d.item_id));
  for (const id of ids) {
    await invoke("download_delete", { itemId: id }).catch(() => {});
    api.forgetMediaSegments(id);
  }
  toast(
    `Deleted ${plural(ids.size, "download")}` + (dropped ? ` · ${dropped} queued dropped` : ""),
    "ok"
  );
  renderDownloads(root, { keepTab: true });
}

/** Show downloads in Files, selected. */
function revealInFiles(ids: string[]): void {
  void invoke("downloads_reveal", { itemIds: ids }).catch((e) =>
    toast(`Couldn't show that in Files: ${e}`, "error")
  );
}

/** Show the downloads folder itself in Files. */
function showDownloadsFolder(): void {
  void invoke("downloads_reveal", { itemIds: [] }).catch((e) =>
    toast(`Couldn't show the downloads folder: ${e}`, "error")
  );
}

/** Each page's tile selection, and what its Delete key asks. */
const tileSelections = new WeakMap<HTMLElement, { selection: Selection; ask: () => void }>();

/**
 * Delete the shows and films behind some tiles, always confirmed (the Mac's
 * `deleteTiles`): one show or one film is asked about as itself, several as
 * "Delete 3 items?" with the files and bytes they come to.
 */
function deleteTiles(ids: string[], recordsOf: (id: string) => any[], root: HTMLElement): void {
  if (!ids.length) return;
  const shows = ids.filter((id) => id.startsWith("show:"));
  if (ids.length === 1 && shows.length === 1) {
    confirmDelete(recordsOf(ids[0]!), root, { series: shows[0]!.slice(5) });
    return;
  }
  const records = ids.flatMap(recordsOf);
  if (ids.length === 1) {
    confirmDelete(records, root);
    return;
  }
  confirmDeletion({
    title: `Delete ${ids.length} items?`,
    message: `${plural(records.length, "file")} · ${api.bytesToText(bytesOf(records))}`,
    confirm: `Delete ${ids.length} Items`,
    run: () => void deleteMany(records, root),
  });
}

/** What the Delete key does on each selectable card or row. */
const deleters = new WeakMap<HTMLElement, () => void>();

/** Mark a card or row as something the Delete key removes while it has
 *  focus (a click on it focuses it). `ask` opens the confirmation. */
function markDeletable(node: HTMLElement, ask: () => void): void {
  // The attribute is what the stylesheet and the key handler look for.
  node.dataset.dlIds = "";
  deleters.set(node, ask);
  if (!node.hasAttribute("tabindex")) node.tabIndex = 0;
}

/** Delete removes the selected card or row, after asking. Installed once. */
function installDeleteKey(): void {
  if (deleteKeyInstalled) return;
  deleteKeyInstalled = true;
  document.addEventListener("keydown", (ev) => {
    // Ctrl+A takes every tile, Esc lets go, as in a library.
    if ((ev.ctrlKey && ev.key.toLowerCase() === "a") || ev.key === "Escape") {
      const page = currentRoot?.querySelector<HTMLElement>(".dl-page");
      const tiles = page && document.contains(page) ? tileSelections.get(page) : undefined;
      const t = ev.target as HTMLElement | null;
      if (!tiles || document.querySelector(".dialog-scrim") || t?.closest("input, textarea, select, .menu")) return;
      if (ev.key === "Escape") {
        if (!tiles.selection.size) return;
        ev.preventDefault();
        tiles.selection.clear();
      } else if (page!.querySelector("[data-item-id]")) {
        ev.preventDefault();
        tiles.selection.selectAll();
      }
      return;
    }
    if (ev.key !== "Delete" || ev.defaultPrevented) return;
    const root = currentRoot;
    if (!root || !document.contains(root) || !root.querySelector(".dl-page")) return;
    if (document.querySelector(".dialog-scrim")) return;
    // Several tiles selected: the Delete key asks about all of them.
    const page = root.querySelector<HTMLElement>(".dl-page");
    const tiles = page ? tileSelections.get(page) : undefined;
    if (tiles && tiles.selection.size) {
      ev.preventDefault();
      tiles.ask();
      return;
    }
    const target = (document.activeElement as HTMLElement | null)?.closest<HTMLElement>("[data-dl-ids]");
    if (!target || !root.contains(target)) return;
    const ask = deleters.get(target);
    if (!ask) return;
    ev.preventDefault();
    ask();
  });
}

/** Episodes in watching order. */
function inOrder(eps: any[]): any[] {
  return [...eps].sort(
    (a, b) => (a.season ?? 0) - (b.season ?? 0) || (a.episode ?? 0) - (b.episode ?? 0)
  );
}

/** The episode "Play Next" means: the first one not watched to the end (an
 *  episode part-way through counts, and resumes), or null when all are. */
function nextUnwatched(eps: any[]): any | null {
  return inOrder(eps.filter((e) => e.status === "complete" && e.path)).find((e) => !e.played) ?? null;
}

/** Play Next when something's unwatched, otherwise Play from the start of the
 *  first episode. Null when nothing in the group is playable. */
function playNextAction(eps: any[]): MenuAction | null {
  const next = nextUnwatched(eps);
  if (next) {
    const code = next.episode != null ? ` (E${next.episode})` : "";
    return { label: `Play Next${code}`, icon: "play", run: () => playLocal(next) };
  }
  const first = inOrder(eps.filter((e) => e.status === "complete" && e.path))[0];
  return first
    ? { label: "Play from the Start", icon: "play", run: () => playLocal({ ...first, position_ticks: 0 }) }
    : null;
}

function playNextButton(eps: any[]): HTMLElement | null {
  const a = playNextAction(eps);
  if (!a) return null;
  const next = nextUnwatched(eps);
  return el("button", {
    class: "btn small primary",
    title: next ? "Play the Next Unwatched Episode" : "Play from the Start",
    onClick: () => void a.run?.(),
  }, [icon("play"), next ? "Play Next" : "Play"]);
}

/** Danger button that arms on first click ("Delete N episodes?") and only
 *  deletes on a second click within a few seconds. */
function deleteAllButton(
  label: string,
  count: number,
  onConfirm: () => void,
  noun = "episode",
  verb = "Delete"
): HTMLElement {
  const btn = el("button", { class: "btn small danger" }, [label]);
  let armed = false;
  let timer = 0;
  btn.addEventListener("click", () => {
    if (!armed) {
      armed = true;
      btn.textContent = `${verb} ${count} ${noun}${count === 1 ? "" : "s"}?`;
      timer = window.setTimeout(() => {
        armed = false;
        btn.textContent = label;
      }, 4000);
    } else {
      clearTimeout(timer);
      btn.textContent = "Working…";
      (btn as HTMLButtonElement).disabled = true;
      onConfirm();
    }
  });
  return btn;
}

/**
 * Empty the download queue: drop everything still waiting and cancel whatever
 * is mid-transfer. Files already downloaded are left alone.
 */
async function clearQueue(root: HTMLElement): Promise<void> {
  const dropped = clearDownloadQueue();
  // Re-read rather than trusting the render-time snapshot: the queue may have
  // started another item since this view was painted.
  const items = await invoke<any[]>("downloads_list").catch(() => []);
  const running = items.filter((d) => d.status === "downloading");
  for (const dl of running) {
    await invoke("download_cancel", { itemId: dl.item_id }).catch(() => {});
  }
  const bits = [
    running.length ? `${running.length} in progress cancelled` : null,
    dropped ? `${dropped} queued item${dropped === 1 ? "" : "s"} dropped` : null,
  ].filter(Boolean);
  toast(bits.length ? `Queue cleared · ${bits.join(" · ")}` : "Queue was already empty", "ok");
  renderDownloads(root, { keepTab: true });
}

// ---------- Context menus (downloaded items) ----------

/** Watched/unwatched for a downloaded file: writes meta.json and queues the
 *  change for the next server sync (same path playback progress takes). */
async function setLocalPlayed(dl: any, played: boolean, root: HTMLElement): Promise<void> {
  try {
    // Either way the resume point is cleared — that's what the toggle means.
    await invoke("progress_store_local", { itemId: dl.item_id, positionTicks: 0, played });
    document.dispatchEvent(new CustomEvent("aquarium-progress-queue"));
    dl.played = played;
    dl.position_ticks = 0;
    toast(played ? "Marked watched" : "Marked unwatched", "ok");
    renderDownloads(root, { keepTab: true });
  } catch (e: any) {
    toast(e.message ?? String(e), "error");
  }
}

/** Right-click actions for one downloaded item. */
function localActions(dl: any, root: HTMLElement): MenuAction[] {
  const out: MenuAction[] = [];
  if (dl.path) {
    const resume = !dl.played && dl.position_ticks > 0;
    if (resume) {
      out.push({
        label: `Resume (${api.ticksToText(dl.position_ticks)} in)`,
        icon: "play",
        run: () => playLocal(dl),
      });
      out.push({ label: "Play from start", run: () => playLocal({ ...dl, position_ticks: 0 }) });
    } else {
      out.push({ label: "Play", icon: "play", run: () => playLocal({ ...dl, position_ticks: 0 }) });
    }
  }
  out.push({
    label: dl.played ? "Mark unwatched" : "Mark watched",
    icon: "check",
    run: () => setLocalPlayed(dl, !dl.played, root),
  });
  if (dl.item_id && api.getSession()) {
    out.push({
      label: "Show details",
      icon: "library",
      run: () => {
        location.hash = `#/item/${dl.item_id}`;
      },
    });
  }
  if (dl.path) {
    out.push({ label: "Show in Files", icon: "folder", run: () => revealInFiles([dl.item_id]) });
  }
  out.push({
    label: "Delete download…",
    icon: "trash",
    danger: true,
    run: () => confirmDelete([dl], root),
  });
  return out;
}

/** Right-click actions for a group card (a series or a season). */
function groupActions(
  eps: any[],
  label: "series" | "season",
  root: HTMLElement,
  scope: { series: string; season?: number }
): MenuAction[] {
  const playable = eps.filter((e) => e.status === "complete" && e.path);
  const allPlayed = eps.every((e) => e.played);
  const watched = watchedDownloads(eps);
  return [
    playNextAction(eps),
    playable.length
      ? {
          label: label === "season" ? "Shuffle this season" : "Shuffle",
          icon: "shuffle",
          run: () => startLocalShuffle(playable),
        }
      : null,
    playable.length
      ? { label: "Show in Files", icon: "folder", run: () => revealInFiles(playable.map((e) => e.item_id)) }
      : null,
    {
      label: allPlayed ? `Mark ${label} unwatched` : `Mark ${label} watched`,
      icon: "check",
      run: async () => {
        for (const e of eps) {
          await invoke("progress_store_local", {
            itemId: e.item_id,
            positionTicks: 0,
            played: !allPlayed,
          }).catch(() => {});
          e.played = !allPlayed;
          e.position_ticks = 0;
        }
        document.dispatchEvent(new CustomEvent("aquarium-progress-queue"));
        toast(`Marked ${eps.length} episode${eps.length === 1 ? "" : "s"} ${allPlayed ? "unwatched" : "watched"}`, "ok");
        renderDownloads(root, { keepTab: true });
      },
    },
    watched.length && watched.length < eps.length
      ? {
          label: `Delete watched episodes (${watched.length})`,
          icon: "trash",
          danger: true,
          run: () => confirmDeleteWatched(eps, root, `the watched episodes of this ${label}`),
        }
      : null,
    { label: `Delete ${label}…`, icon: "trash", danger: true, run: () => confirmDelete(eps, root, scope) },
  ].filter(Boolean) as MenuAction[];
}

/** One icon of the header's group. Its name is its tooltip and its label. */
function toolButton(name: IconName, label: string, onClick: (btn: HTMLButtonElement) => void, title = label): HTMLButtonElement {
  const btn = el("button", { class: "dl-tool", title, "aria-label": label }, [icon(name)]) as HTMLButtonElement;
  btn.addEventListener("click", () => onClick(btn));
  return btn;
}

/** How many queued downloads run at once, and whether conversions run one at a
 *  time in a slot of their own or share that limit with original-quality files. */
function limitsButton(): HTMLElement {
  const times = (n: number): string => `${n} at a time`;
  const SERIAL = times(1);
  const SHARED = "Within the parallel limit";
  const tick = (on: boolean): IconName | undefined => (on ? "check" : undefined);
  const btn = toolButton("sliders", "Download limits", () => {
    const parallel = getDownloadConcurrency();
    const serial = isTranscodeSerial();
    const setSerial = (on: boolean) =>
      setTranscodeSerial(on).then(
        () => toast(on ? "Converting one download at a time" : "Conversions share the parallel limit", "ok"),
        () => toast("Couldn't save that setting", "error")
      );
    openActionMenu(btn, "Download limits", [
      {
        label: `Parallel: ${times(parallel)}`,
        submenu: {
          label: "Parallel downloads",
          items: () =>
            Array.from({ length: MAX_DOWNLOAD_CONCURRENCY }, (_, i) => i + 1).map((n) => ({
              label: times(n),
              icon: tick(n === parallel),
              run: () => {
                setDownloadConcurrency(n);
                toast(n === 1 ? "Downloading one at a time" : `Downloading up to ${n} at a time`, "ok");
              },
            })),
        },
      },
      {
        label: `Conversions: ${serial ? SERIAL : SHARED.toLowerCase()}`,
        // Nothing to choose for an account the server won't convert for.
        converts: true,
        submenu: {
          // Original-quality files never wait behind a conversion.
          label: "Conversions",
          items: () => [
            { label: SERIAL, icon: tick(serial), run: () => setSerial(true) },
            { label: SHARED, icon: tick(!serial), run: () => setSerial(false) },
          ],
        },
      },
    ]);
  });
  btn.setAttribute("aria-haspopup", "menu");
  return el("span", { class: "menu-wrap" }, [btn]);
}

// ---------- Tabs ----------

function renderTvTab(pane: HTMLElement, tv: any[], root: HTMLElement, repaint: () => void): void {
  clear(pane);

  // Group episodes by series name.
  const groups = new Map<string, any[]>();
  for (const dl of tv) {
    const key = dl.series ?? dl.title ?? dl.name ?? dl.item_id;
    (groups.get(key) ?? groups.set(key, []).get(key)!).push(dl);
  }

  // The show that was open has gone (its last episode deleted): back to the
  // whole page.
  if (openSeries && !groups.has(openSeries)) {
    openSeries = null;
    repaint();
    return;
  }

  if (!openSeries) {
    // Series grid.
    const grid = el("div", { class: "card-grid" });
    for (const [series, eps] of [...groups].sort((a, b) => a[0].localeCompare(b[0]))) {
      // Prefer the portrait series poster; fall back to an episode still.
      const poster =
        eps.find((e) => e.series_poster_path)?.series_poster_path ??
        eps.find((e) => e.poster_path)?.poster_path;
      const watched = eps.filter((e) => e.played).length;
      const frac = watchFraction(eps);
      grid.append(
        libCard({
          posterPath: poster,
          title: series,
          sub: seasonSummary(eps) + (watched ? ` · ${watched} watched` : ""),
          played: watched === eps.length,
          progressPct: frac > 0 && frac < 1 ? frac * 100 : null,
          onOpen: () => {
            openSeries = series;
                    repaint();
          },
          onShuffle: () => startLocalShuffle(eps),
          actions: () => groupActions(eps, "series", root, { series }),
          deletes: () => confirmDelete(eps, root, { series }),
          selectId: `show:${series}`,
        })
      );
    }
    pane.append(grid);
    return;
  }

  const series = openSeries;
  const eps = groups.get(series)!;
  const bySeason = new Map<number, any[]>();
  for (const ep of eps) {
    const s = seasonOf(ep);
    (bySeason.get(s) ?? bySeason.set(s, []).get(s)!).push(ep);
  }
  for (const list of bySeason.values()) {
    list.sort((a, b) => (a.episode ?? 0) - (b.episode ?? 0));
  }

  // The breadcrumb goes back to the whole page.
  const toAllShows = (): void => {
    openSeries = null;
    repaint();
  };

  // One show: every episode here, under its season's header, as the Mac's
  // downloaded show is (a list with sections, not a grid of seasons to open).
  pane.append(
    el("div", { class: "lib-crumb" }, [
      el("a", {
        onClick: toAllShows,
        ...asButton(toAllShows),
      }, [icon("arrow-left"), "All shows"]),
      el("span", {}, [openSeries]),
      el("span", { class: "row-actions" }, [
        playNextButton(eps),
        el("button", {
          class: "btn small",
          title: "Play every downloaded episode in random order",
          onClick: () => startLocalShuffle(eps),
        }, [icon("shuffle"), `Shuffle ${eps.length} episode${eps.length === 1 ? "" : "s"}`]),
        el("button", {
          class: "btn small",
          title: "Show these downloads in Files",
          onClick: () => revealInFiles(eps.map((e) => e.item_id)),
        }, [icon("folder"), "Show in Files"]),
        el("button", {
          class: "btn small danger",
          onClick: () => confirmDelete(eps, root, { series }),
        }, ["Delete series…"]),
      ]),
    ]),
    // "2 seasons · 14 episodes · 9.8 GB · 3 unwatched".
    el("p", { class: "dl-summary" }, [showSummary(eps)])
  );

  const list = el("div", { class: "dl-episodes" });
  for (const [n, seasonEps] of [...bySeason].sort((a, b) => a[0] - b[0])) {
    const head = el("div", { class: "dl-season-head", "data-season": String(n) }, [
      el("h3", { class: "season-group" }, [seasonTitle(n)]),
      el("span", { class: "dl-season-size" }, [seasonSummary(seasonEps)]),
      el("button", {
        class: "btn small",
        title: `Shuffle ${seasonTitle(n)}`,
        "aria-label": `Shuffle ${seasonTitle(n)}`,
        onClick: () => startLocalShuffle(seasonEps),
      }, [icon("shuffle")]),
      el("button", {
        class: "btn small danger",
        onClick: () => confirmDelete(seasonEps, root, { series, season: n }),
      }, ["Delete season…"]),
    ]);
    attachContextMenu(head, `${series} · ${seasonTitle(n)}`, () => groupActions(seasonEps, "season", root, { series, season: n }));
    list.append(head);
    for (const ep of seasonEps) list.append(episodeRow(ep, root));
  }
  pane.append(list);

  // Several episodes at once: Ctrl-click, Shift-click, Ctrl+A, Esc; the Delete
  // key and the menu act on all of them.
  const ordered = [...bySeason].sort((a, b) => a[0] - b[0]).flatMap(([, l]) => l);
  const selBtn = el("button", { class: "btn small lib-selected", hidden: "" }, [""]) as HTMLButtonElement;
  pane.querySelector(".lib-crumb .row-actions")?.prepend(selBtn);
  const selection: Selection = new Selection(list, () => ordered.map((e) => e.item_id), () => {
    selBtn.hidden = selection.size === 0;
    selBtn.textContent = `${selection.size} Selected`;
  });
  const chosen = (): any[] => ordered.filter((e) => selection.ids.has(e.item_id));
  // Worded as the show or the season when that's exactly what was picked.
  const wording = (picked: any[]): { series: string; season?: number } | undefined => {
    if (picked.length === eps.length) return { series };
    const n = seasonOf(picked[0]);
    if (picked.every((e) => seasonOf(e) === n) && picked.length === bySeason.get(n)?.length) return { series, season: n };
    return undefined;
  };
  const menu = (): MenuAction[] => episodeSelectionActions(chosen(), root, () => selection.clear(), wording(chosen()));
  selBtn.addEventListener("click", () => openActionMenu(selBtn, `${selection.size} Selected`, menu(), { fixed: true }));
  list.addEventListener("contextmenu", (ev) => {
    const row = (ev.target as Element).closest<HTMLElement>(".dl-row[data-item-id]");
    if (!row || selection.size < 2 || !selection.ids.has(row.dataset.itemId!)) return;
    ev.preventDefault();
    ev.stopPropagation();
    openActionMenu({ x: ev.clientX, y: ev.clientY }, `${selection.size} Selected`, menu());
  }, true);
  tileSelections.set(pane, { selection, ask: () => confirmDelete(chosen(), root, wording(chosen())) });
}

/** One downloaded episode as a row of the show's list. */
function episodeRow(ep: any, root: HTMLElement): HTMLElement {
  const code = ep.episode != null ? `${ep.episode}. ` : "";
  const actions = el("div", { class: "dl-actions" }, [
    ep.path
      ? el("button", { class: "btn small primary", onClick: () => playLocal(ep) }, [
          icon("play"),
          "Play",
        ])
      : null,
    el("button", { class: "btn small danger", onClick: () => confirmDelete([ep], root) }, ["Delete…"]),
  ]);
  const row = dlRow(
    ep.poster_path,
    `${code}${ep.name ?? ep.title ?? ep.item_id}`,
    [
      el("div", { class: "dl-sub" }, [completedSub(ep)]),
      ep.overview ? el("div", { class: "dl-overview" }, [ep.overview]) : null,
    ],
    actions,
    watchedOverlay(ep)
  );
  row.dataset.itemId = ep.item_id;
  // A double-click plays, as a Mac list row does.
  row.addEventListener("dblclick", (ev) => {
    if ((ev.target as Element).closest("button")) return;
    if (ep.path) playLocal(ep);
  });
  attachContextMenu(row, ep.name ?? ep.title ?? null, () => localActions(ep, root));
  markDeletable(row, () => confirmDelete([ep], root));
  return row;
}

/**
 * What a selection of a show's episodes is offered, as the Mac's list:
 * Play for one, one watched toggle for the lot (watched if any isn't), Show
 * in Files, Delete.
 */
export function episodeSelectionActions(
  records: any[],
  root: HTMLElement,
  clearSelection: () => void,
  wording?: { series: string; season?: number }
): MenuAction[] {
  if (!records.length) return [];
  const allPlayed = records.every((r) => r.played);
  const out: MenuAction[] = [];
  if (records.length === 1 && records[0].path) out.push({ label: "Play", icon: "play", run: () => playLocal(records[0]) });
  out.push({
    label: allPlayed ? "Mark Unwatched" : "Mark Watched",
    icon: allPlayed ? undefined : "check",
    run: async () => {
      for (const r of records) {
        await invoke("progress_store_local", { itemId: r.item_id, positionTicks: 0, played: !allPlayed }).catch(() => {});
        r.played = !allPlayed;
        r.position_ticks = 0;
      }
      document.dispatchEvent(new CustomEvent("aquarium-progress-queue"));
      toast(`${allPlayed ? "Marked unwatched" : "Marked watched"}: ${plural(records.length, "episode")}`, "ok");
      renderDownloads(root, { keepTab: true });
    },
  });
  out.push({ label: "Show in Files", icon: "folder", run: () => revealInFiles(records.map((r) => r.item_id)) });
  out.push({ label: `Delete ${plural(records.length, "Episode")}…`, icon: "trash", danger: true, run: () => confirmDelete(records, root, wording) });
  out.push({ label: "Clear Selection", run: clearSelection });
  return out;
}

function renderMoviesTab(pane: HTMLElement, movies: any[], root: HTMLElement): void {
  clear(pane);
  const grid = el("div", { class: "card-grid" });
  for (const dl of [...movies].sort((a, b) => (a.title ?? "").localeCompare(b.title ?? ""))) {
    const sub = [dl.year, dl.size_bytes ? api.bytesToText(dl.size_bytes) : null].filter(Boolean).join(" · ");
    const pct =
      !dl.played && dl.position_ticks > 0 && dl.run_time_ticks
        ? Math.min(100, (dl.position_ticks / dl.run_time_ticks) * 100)
        : null;
    grid.append(
      libCard({
        posterPath: dl.poster_path,
        title: dl.title ?? dl.name ?? dl.item_id,
        sub,
        played: !!dl.played,
        progressPct: pct,
        overlay: !!dl.path,
        onOpen: () => {
          if (dl.path) playLocal(dl);
        },
        onDelete: () => confirmDelete([dl], root),
        actions: () => localActions(dl, root),
        deletes: () => confirmDelete([dl], root),
        selectId: dl.item_id,
      })
    );
  }
  pane.append(grid);
}

function renderQueueTab(
  pane: HTMLElement,
  active: any[],
  errored: any[],
  waiting: PendingDownload[],
  root: HTMLElement
): void {
  clear(pane);
  if (!active.length && !errored.length && !waiting.length) {
    pane.append(
      emptyState({
        icon: "download",
        title: "The queue is empty",
        body: "Nothing is transferring right now. Downloads you start appear here with their progress, and resume automatically if they're interrupted.",
      })
    );
    return;
  }

  const held = downloadHoldReason();
  if (held && (active.length || waiting.length)) {
    pane.append(
      el("div", { class: "lib-crumb dl-hold" }, [
        el("span", {}, [held === "Downloads are paused" ? "Downloads are paused" : `${held} — downloads wait until there is one`]),
        isDownloadsPaused()
          ? el("span", { class: "row-actions" }, [
              el("button", { class: "btn small primary", onClick: () => void setDownloadsPaused(false) }, [
                icon("play"),
                "Resume all",
              ]),
            ])
          : null,
      ])
    );
  }

  const queued = active.length + waiting.length;
  if (queued) {
    pane.append(
      el("div", { class: "lib-crumb" }, [
        el("span", {}, [
          `${queued} download${queued === 1 ? "" : "s"} in the queue` +
            (active.length ? ` · ${active.length} running` : ""),
        ]),
        el("span", { class: "row-actions" }, [
          deleteAllButton("Clear queue", queued, () => clearQueue(root), "queued download", "Cancel"),
        ]),
      ])
    );
  }

  if (active.length) {
    pane.append(el("h3", { class: "season-group" }, ["Downloading"]));
    for (const dl of active) {
      const sub: string[] = [];
      const quality = versionedQuality(dl.version, dl.quality);
      if (quality) sub.push(quality);
      if (dl.estimated_bytes) sub.push(`of ~${api.bytesToText(dl.estimated_bytes)}`);
      const bar = el("div", { class: "dl-bar", "data-item": dl.item_id }, [el("div", { style: "width:0%" })]);
      const subLine = el("div", { class: "dl-sub", "data-sub": dl.item_id }, [sub.join(" · ")]);
      // Where it had got to, rather than 0% until its next report.
      const last = lastProgress.get(dl.item_id);
      if (last) paintProgress(last, bar.firstElementChild as HTMLElement, subLine);
      const actions = el("div", { class: "dl-actions" }, [
        el("button", {
          class: "btn small danger",
          onClick: () => invoke("download_cancel", { itemId: dl.item_id }),
        }, ["Cancel"]),
      ]);
      const row = dlRow(
        dl.poster_path,
        dl.title ?? dl.name ?? dl.item_id,
        [subLine, bar],
        actions
      );
      attachContextMenu(row, dl.title ?? dl.name ?? null, () => [
        {
          label: "Cancel download",
          danger: true,
          run: () => void invoke("download_cancel", { itemId: dl.item_id }),
        },
      ]);
      pane.append(row);
    }
  }

  if (waiting.length) {
    pane.append(el("h3", { class: "season-group" }, [`Up next · ${waiting.length}`]));
    waiting.forEach((p, i) => {
      const parts: string[] = [];
      if (p.series && p.season != null && p.episode != null) parts.push(`${p.series} · S${p.season}E${p.episode}`);
      else if (p.series) parts.push(p.series);
      // A retry replays the stored request, so its quality isn't known here —
      // saying "Waiting · retrying" reads as a stutter. Name what it is.
      if (p.reason) {
        const secs = p.retryAt ? Math.ceil((p.retryAt - Date.now()) / 1000) : 0;
        parts.push(secs > 0 ? `${p.reason} in ${secs < 90 ? `${secs}s` : `${Math.round(secs / 60)} min`}` : p.reason);
      } else if (isWaitingForTranscode(p)) {
        parts.push("Waiting for the transcode ahead of it");
      } else {
        parts.push(p.retry ? "Waiting · retry of a failed download" : `Waiting · ${p.quality}`);
      }
      const actions = el("div", { class: "dl-actions" }, [
        el("span", { class: "queue-pos" }, [`#${i + 1}`]),
        p.held
          ? el("button", {
              class: "btn small",
              title: "Download it as the account signed in now",
              onClick: () => void startHeldDownload(p.id),
            }, ["Start"])
          : null,
        el("button", { class: "btn small danger", onClick: () => cancelQueuedDownload(p.id) }, ["Remove"]),
      ]);
      const row = dlRow(undefined, p.title, [el("div", { class: "dl-sub" }, [parts.join(" · ")])], actions);
      attachContextMenu(row, p.title, () => [
        ...(p.held ? [{ label: "Start", run: () => void startHeldDownload(p.id) }] : []),
        { label: "Remove from queue", danger: true, run: () => cancelQueuedDownload(p.id) },
      ]);
      pane.append(row);
    });
  }

  if (errored.length) {
    const head = el("div", { class: "dl-group-head" }, [
      el("h3", { class: "season-group" }, [`Failed · ${errored.length}`]),
    ]);
    // One click to restart everything a network drop knocked out, instead of
    // one click per episode. Queued rather than fired at once, so the parallel
    // limit still applies.
    const retryable = errored.filter((d) => !d.unreadable);
    if (retryable.length > 1) {
      head.append(
        el(
          "button",
          {
            class: "btn small",
            onClick: async () => {
              const n = retryFailedDownloads(
                retryable.map((d) => ({
                  item_id: d.item_id,
                  title: d.title ?? d.name,
                  transcode: isTranscodeDownload(d),
                }))
              );
              toast(
                n ? `Retrying ${n} download${n === 1 ? "" : "s"}` : "Those are already retrying",
                n ? "ok" : "error"
              );
              renderDownloads(root, { keepTab: true });
            },
          },
          [`Retry all ${retryable.length}`]
        )
      );
    }
    pane.append(head);
    for (const dl of errored) {
      // Queued, not started: the parallel limit applies to a retry the same as
      // to a fresh download. It goes to the front of the queue, so with the
      // limit free it still starts immediately.
      const retry = (): void => {
        const queued = retryDownload(dl.item_id, dl.title ?? dl.name, isTranscodeDownload(dl));
        toast(
          queued ? "Queued for retry" : "That one is already retrying",
          queued ? "ok" : "error"
        );
        renderDownloads(root, { keepTab: true });
      };
      // With no record there is nothing to retry it from, and the file may be
      // whole: it can only be deleted, and that is asked about.
      const remove = (): void => (dl.unreadable ? confirmDelete([dl], root) : void deleteDownload(dl, root));
      const actions = el("div", { class: "dl-actions" }, [
        dl.unreadable
          ? null
          : el("button", { class: "btn small", onClick: retry }, [dl.status === "paused" ? "Resume" : "Retry"]),
        el("button", { class: "btn small danger", onClick: remove }, ["Delete"]),
      ]);
      const row = dlRow(
        dl.poster_path,
        dl.title ?? dl.name ?? dl.item_id,
        [el("div", { class: "dl-sub" }, [
          dl.status === "paused" ? "Paused" : `failed: ${dl.error ?? "unknown error"}`,
        ])],
        actions
      );
      attachContextMenu(row, dl.title ?? dl.name ?? null, () => [
        ...(dl.unreadable ? [] : [{ label: dl.status === "paused" ? "Resume download" : "Retry download", run: retry }]),
        { label: "Delete", danger: true, run: remove },
      ]);
      pane.append(row);
    }
  }
}

// ---------- Server watch-state refresh ----------

/**
 * When online, pull each downloaded item's watched/resume state from Jellyfin
 * into its local meta so the Downloads view matches the server. Items with
 * local progress still waiting to sync are skipped — local wins until pushed.
 * Returns true when anything changed (the caller re-renders).
 */
async function refreshWatchState(completed: any[]): Promise<boolean> {
  if (api.isOffline() || !api.getSession() || !completed.length) return false;
  const pending = new Set(await invoke<string[]>("progress_pending_ids").catch(() => []));
  const candidates = completed.filter((d) => !pending.has(d.item_id));
  if (!candidates.length) return false;
  const fresh = await api.getUserDataByIds(candidates.map((d) => d.item_id));
  let changed = false;
  for (const d of candidates) {
    const ud = fresh.get(d.item_id);
    if (!ud) continue; // item deleted on the server — keep local state
    const played = !!ud.Played;
    const pos = played ? 0 : ud.PlaybackPositionTicks ?? 0;
    if (played === !!d.played && pos === (d.position_ticks ?? 0)) continue;
    d.played = played;
    d.position_ticks = pos;
    changed = true;
    invoke("download_set_watch_state", {
      itemId: d.item_id,
      positionTicks: pos,
      played,
    }).catch(() => {});
  }
  return changed;
}

// ---------- Details refresh ----------

const DETAILS_AT_KEY = "aquarium-dl-details-at";
const DETAILS_EVERY_MS = 6 * 60 * 60 * 1000;

/**
 * Bring each download's name, overview and artwork up to date with the
 * server — a renamed episode, a better poster picked in the dashboard, an
 * overview the metadata agent filled in after the file was saved — at most
 * once every six hours. Also fetches subtitles for downloads saved before
 * they were kept. Returns true when anything changed.
 */
async function refreshDetails(completed: any[]): Promise<boolean> {
  if (api.isOffline() || !api.getSession() || !completed.length) return false;
  let last = 0;
  try {
    last = Number(localStorage.getItem(DETAILS_AT_KEY) ?? 0);
  } catch {
    // Unreadable: refresh.
  }
  if (Date.now() - last < DETAILS_EVERY_MS) return false;
  try {
    // Before the fetch, so a server that fails it isn't asked on every render.
    localStorage.setItem(DETAILS_AT_KEY, String(Date.now()));
  } catch {
    // Quota exceeded — the next render tries again.
  }

  const fresh = await api.getItemsByIds(
    completed.map((d) => d.item_id),
    "Overview,ProductionYear"
  );
  const byId = new Map(fresh.map((it: any) => [it.Id, it]));
  let changed = false;
  for (const d of completed) {
    const it = byId.get(d.item_id);
    if (!it) continue; // gone from the server: keep what's on disk
    const patch: Record<string, any> = {
      name: it.Name ?? d.name,
      title: itemTitle(it),
      overview: it.Overview ?? null,
      series: it.SeriesName ?? d.series ?? null,
      season: it.ParentIndexNumber ?? d.season ?? null,
      episode: it.IndexNumber ?? d.episode ?? null,
      year: it.ProductionYear ?? d.year ?? null,
      // One of several versions keeps its own length: the title's is the first's.
      run_time_ticks: (d.version ? d.run_time_ticks : null) ?? it.RunTimeTicks ?? d.run_time_ticks ?? null,
      image_tag: it.ImageTags?.Primary ?? null,
      series_image_tag: it.SeriesPrimaryImageTag ?? null,
    };
    const differs = Object.keys(patch).some((k) => (d[k] ?? null) !== patch[k]);
    // Artwork only when the server's tag moved (or there's none on disk). A
    // download from before tags were kept has none recorded: note it now.
    const posterUrl =
      !d.poster_path || (d.image_tag && d.image_tag !== patch.image_tag)
        ? api.imageUrl(it, "Primary", 500)
        : null;
    const seriesUrl =
      it.Type === "Episode" &&
      (!d.series_poster_path || (d.series_image_tag && d.series_image_tag !== patch.series_image_tag))
        ? api.seriesPosterUrl(it, 500)
        : null;
    if (!differs && !posterUrl && !seriesUrl) continue;
    await invoke("download_update_details", {
      itemId: d.item_id,
      patch,
      posterUrl,
      seriesPosterUrl: seriesUrl,
    }).catch(() => {});
    changed = true;
  }
  // Subtitles for anything saved before they were kept, or whose fetch had
  // gaps. One at a time: this is housekeeping, not something to wait on.
  for (const d of completed) {
    if (d.subtitles_settled === false) {
      await invoke("download_fetch_subtitles", { itemId: d.item_id }).catch(() => {});
    }
  }
  invoke("ui_log", { msg: `downloads: details refreshed (${completed.length} items, changed=${changed})` }).catch(() => {});
  return changed;
}

// ---------- Header controls ----------

/** Pause or resume every download. Shown while there's a queue to hold, and
 *  while paused (so the way out is always on the page). */
function pauseButton(hasQueue: boolean): HTMLElement | null {
  const paused = isDownloadsPaused();
  if (!paused && !hasQueue) return null;
  return el("button", {
    class: `dl-tool${paused ? " primary" : ""}`,
    "aria-label": paused ? "Resume all" : "Pause all",
    title: paused
      ? "Resume all: carry on with every download"
      : "Pause all: stop every download where it is; each picks up from there when resumed",
    onClick: async () => {
      await setDownloadsPaused(!paused);
      toast(paused ? "Downloads resumed" : "Downloads paused", "ok");
      if (currentRoot) renderDownloads(currentRoot, { keepTab: true });
    },
  }, [icon(paused ? "play" : "pause")]);
}

/** Push what was watched offline to the server. A dot says some is waiting. */
function syncButton(pending: number, root: HTMLElement): HTMLElement {
  const btn = toolButton(
    "refresh",
    pending > 0 ? `Sync now, ${pending} waiting` : "Sync now",
    async () => {
      await syncOfflineProgress(true);
      renderDownloads(root, { keepTab: true });
    },
    pending > 0 ? `Sync now: ${plural(pending, "watch state")} waiting to sync` : "Sync now: watch state is in sync"
  );
  btn.classList.toggle("waiting", pending > 0);
  return btn;
}

/** The Manage menu: the bulk actions, each asking first where it deletes. */
function manageButton(
  items: any[],
  waitingCount: number,
  errored: any[],
  root: HTMLElement
): HTMLElement {
  const btn = el("button", { class: "dl-tool", title: "Manage Downloads", "aria-label": "Manage Downloads", "aria-haspopup": "menu" }, [
    icon("more"),
  ]);
  btn.addEventListener("click", () => {
    const watched = watchedDownloads(items);
    const running = items.filter((d) => d.status === "downloading").length;
    const queued = waitingCount + running;
    openActionMenu(btn, null, [
      errored.length
        ? {
            label: `Retry All Failed (${errored.length})`,
            run: () => {
              const n = retryFailedDownloads(
                errored.map((d) => ({ item_id: d.item_id, title: d.title ?? d.name, transcode: isTranscodeDownload(d) }))
              );
              toast(n ? `Retrying ${plural(n, "download")}` : "Those are already retrying", n ? "ok" : "error");
            },
          }
        : null,
      queued
        ? {
            label: "Clear Queue…",
            run: () =>
              confirmDeletion({
                title: "Clear the queue?",
                message: `${plural(queued, "waiting download")} will be removed. Nothing already on this computer is affected.`,
                confirm: "Clear Queue",
                run: () => void clearQueue(root),
              }),
          }
        : null,
      watched.length
        ? { label: `Delete Watched Downloads… (${watched.length})`, icon: "trash", run: () => confirmDeleteWatched(items, root) }
        : null,
      items.length
        ? {
            label: "Delete All Downloads…",
            icon: "trash",
            danger: true,
            run: () =>
              confirmDeletion({
                title: "Delete every download?",
                message:
                  `${plural(items.length, "item")} · ${api.bytesToText(bytesOf(items))} will be removed from this computer, ` +
                  "and anything still queued is cancelled.",
                confirm: "Delete Everything",
                run: () => void deleteEverything(root),
              }),
          }
        : null,
    ]);
  });
  return el("span", { class: "menu-wrap" }, [btn]);
}

// ---------- Entry point ----------

export async function renderDownloads(
  root: HTMLElement,
  opts: { keepTab?: boolean } = {}
): Promise<void> {
  currentRoot = root;
  // `keepTab`: a refresh, which keeps an opened show open.
  if (!opts.keepTab) {
    healed.clear();
    openSeries = null;
  }

  // This view re-renders constantly — on every finished download, every queue
  // change, and after playback. Only the first paint gets a placeholder; a
  // refresh keeps the current content on screen until the new one is ready,
  // instead of flashing the whole page.
  let marker: Element | null = root.querySelector(".dl-page");
  if (!marker) {
    clear(root);
    marker = skeletonGrid(10);
    root.append(marker);
  }
  const seq = ++renderSeq;

  const [items, pending, free] = await Promise.all([
    invoke<any[]>("downloads_list"),
    invoke<number>("progress_pending"),
    freeSpace(),
  ]);
  // Navigated away while loading (the page that was here is gone), or a newer
  // refresh has started and will paint fresher data: either way, not ours to
  // draw over.
  if (seq !== renderSeq || !document.contains(marker)) return;
  const waiting = getQueuedDownloads();

  const completed = items.filter((d) => d.status === "complete");
  const tv = completed.filter(isEpisode);
  const movies = completed.filter((d) => !isEpisode(d));
  const active = items.filter((d) => d.status === "downloading");
  // A queued retry keeps `status: "error"` in meta.json until it actually
  // starts, so without this it renders twice — once under "Up next" and again
  // under "Failed", the second with a Retry button that does nothing because
  // it's already queued.
  const waitingIds = new Set(waiting.map((p) => p.id));
  const errored = items.filter(
    (d) => (d.status === "error" || d.status === "paused") && !waitingIds.has(d.item_id)
  );

  // Markers kept for a download deleted from a menu elsewhere in the app go
  // with it; anything on disk or still waiting keeps its own.
  api.pruneMediaSegments(new Set([...items.map((d) => d.item_id as string), ...waiting.map((p) => p.id)]));

  // "42 items · 120 GB · 310 GB free · Paused", as the Apple app's subtitle.
  const storage = [plural(completed.length, "item")];
  const onDisk = bytesOf(items);
  if (onDisk > 0) storage.push(api.bytesToText(onDisk));
  if (free != null) storage.push(`${api.bytesToText(free)} free`);
  if (isDownloadsPaused()) storage.push("Paused");

  clear(root);
  root.append(
    el("div", { class: "section-head dl-head" }, [
      el("div", { class: "dl-title" }, [
        el("h1", { class: "page-title" }, ["Downloads"]),
        el("p", { class: "dl-storage" }, [storage.join(" · ")]),
      ]),
      el("div", { class: "head-tools" }, [el("div", { class: "dl-tools", role: "group", "aria-label": "Downloads" }, [
        pauseButton(active.length + waiting.length > 0),
        toolButton("folder", "Show in Files", showDownloadsFolder, "Show the downloads folder in Files"),
        syncButton(pending, root),
        el("span", { class: "dl-tools-rule", "aria-hidden": "true" }),
        limitsButton(),
        manageButton(items, waiting.length, errored.filter((d) => !d.unreadable), root),
      ])]),
    ])
  );

  // One page, as the Apple app has it: the queue (what is downloading, up
  // next and failed) when there is one, then Shows, then Films. A show opened
  // from its tile takes the page until "All shows" brings it back.
  const pane = el("div", { class: "dl-pane dl-page" });

  // Several tiles at once, the Mac's tile selection: Ctrl-click, Shift-click,
  // Ctrl+A, Esc. The menu and the Delete key act on all of them.
  const tileRecords = (id: string): any[] =>
    id.startsWith("show:") ? tv.filter((d) => (d.series ?? d.title ?? d.name ?? d.item_id) === id.slice(5)) : movies.filter((d) => d.item_id === id);
  const selBtn = el("button", { class: "btn small lib-selected", hidden: "" }, [""]) as HTMLButtonElement;
  // The tiles live in a box of their own, so an opened show's rows (with a
  // selection of their own) aren't caught by this one.
  const tilesBox = el("div", { class: "dl-tiles" });
  const selection: Selection = new Selection(
    tilesBox,
    () => [...tilesBox.querySelectorAll<HTMLElement>(".card[data-item-id]")].map((n) => n.dataset.itemId!),
    () => {
      const n = selection.size;
      selBtn.hidden = n === 0;
      selBtn.textContent = `${n} Selected`;
    }
  );
  const tilesEntry = { selection, ask: () => deleteTiles([...selection.ids], tileRecords, root) };
  const tileMenu = (): MenuAction[] => {
    const ids = [...selection.ids];
    const records = ids.flatMap(tileRecords);
    return [
      { label: "Show in Files", icon: "folder", run: () => revealInFiles(records.map((d) => d.item_id)) },
      { label: `Delete ${plural(ids.length, "Item")}…`, icon: "trash", danger: true, run: () => deleteTiles(ids, tileRecords, root) },
      { label: "Clear Selection", run: () => selection.clear() },
    ];
  };
  selBtn.addEventListener("click", () => openActionMenu(selBtn, `${selection.size} Selected`, tileMenu(), { fixed: true }));
  // A right-click on one of several selected tiles acts on them all.
  tilesBox.addEventListener("contextmenu", (ev) => {
    const tile = (ev.target as Element).closest<HTMLElement>(".card[data-item-id]");
    if (!tile || selection.size < 2 || !selection.ids.has(tile.dataset.itemId!)) return;
    ev.preventDefault();
    ev.stopPropagation();
    openActionMenu({ x: ev.clientX, y: ev.clientY }, `${selection.size} Selected`, tileMenu());
  }, true);
  root.querySelector(".head-tools")?.prepend(selBtn);

  const section = (title: string, cls = ""): [HTMLElement, HTMLElement] => {
    const body = el("div", {});
    return [el("section", { class: `dl-section${cls}` }, [el("h3", { class: "season-group" }, [title]), body]), body];
  };

  function paint(): void {
    clear(pane);
    clear(tilesBox);
    selection.clear();
    if (openSeries) {
      // (If the show has gone, renderTvTab paints the whole page instead.)
      renderTvTab(pane, tv, root, paint);
      return;
    }
    tileSelections.set(pane, tilesEntry);
    pane.append(tilesBox);
    if (!active.length && !waiting.length && !errored.length && !tv.length && !movies.length) {
      tilesBox.append(
        emptyState({
          icon: "download",
          title: "No downloads",
          body: "Anything you download from a title's page, or from a right-click on a film, a season or a show, is kept on this computer and plays without the server, including when you're offline.",
          action: { label: "Browse Home", run: () => (location.hash = "#/home") },
        })
      );
      return;
    }
    if (active.length || waiting.length || errored.length) {
      const queue = el("section", { class: "dl-section dl-queue" });
      renderQueueTab(queue, active, errored, waiting, root);
      tilesBox.append(queue);
    }
    if (tv.length) {
      const [s, body] = section("Shows");
      renderTvTab(body, tv, root, paint);
      tilesBox.append(s);
    }
    if (movies.length) {
      const [s, body] = section("Films");
      renderMoviesTab(body, movies, root);
      tilesBox.append(s);
    }
  }

  root.append(pane);
  paint();

  // Reconcile watched state with the server in the background; repaint when
  // something actually changed and this view is still on screen.
  void refreshWatchState(completed)
    .then((changed) => {
      if (changed && document.contains(pane)) paint();
    })
    .catch(() => {});
  // Names, overviews and artwork, at most every six hours.
  void refreshDetails(completed)
    .then((changed) => {
      if (changed && document.contains(pane)) renderDownloads(root, { keepTab: true });
    })
    .catch(() => {});
  installDeleteKey();

  // Refresh the view when the in-memory batch queue changes (installed once).
  if (!queueListenerInstalled) {
    queueListenerInstalled = true;
    document.addEventListener("aquarium-download-queue", () => {
      if (currentRoot && document.contains(currentRoot) && currentRoot.querySelector(".dl-page")) {
        renderDownloads(currentRoot, { keepTab: true });
      }
    });
  }

  // Re-render when playback ends (installed once): watching a download
  // updates its meta.json, but this view was rendered before playback began —
  // without this, the ✓ / progress just watched never appears until the user
  // navigates away and back.
  if (!playbackListenerInstalled) {
    playbackListenerInstalled = true;
    let wasActive = false;
    void listen("player-status", (ev) => {
      const st = ev.payload as any;
      if (st.active) {
        wasActive = true;
        return;
      }
      if (!wasActive) return;
      wasActive = false;
      if (currentRoot && document.contains(currentRoot) && currentRoot.querySelector(".dl-page")) {
        renderDownloads(currentRoot, { keepTab: true });
      }
    });
  }
}

function etaText(seconds: number): string {
  if (!isFinite(seconds) || seconds <= 0) return "";
  // Rounded first: 119.7 s is "2m 0s", not "1m 60s".
  const s = Math.round(seconds);
  if (s < 60) return `${s}s left`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ${s % 60}s left`;
  return `${Math.floor(m / 60)}h ${m % 60}m left`;
}

/** The last report of each running transfer, for a row drawn between two. */
const lastProgress = new Map<string, any>();

/** Called from main.ts on download-progress events to update visible bars. */
export function updateDownloadProgress(payload: any, root: HTMLElement): void {
  if (["complete", "error", "canceled", "paused"].includes(payload.state)) {
    lastProgress.delete(payload.item_id);
    // A download finished: re-render so it moves into the right tab and the
    // next queued item appears. Only if the Downloads view is mounted.
    if (root.querySelector(".dl-page")) renderDownloads(root, { keepTab: true });
    return;
  }
  lastProgress.set(payload.item_id, payload);
  const bar = root.querySelector<HTMLElement>(`.dl-bar[data-item="${payload.item_id}"] > div`);
  const sub = root.querySelector<HTMLElement>(`[data-sub="${payload.item_id}"]`);

  // Progress for a download the Queue tab never drew a row for: the view was
  // rendered before this item's meta.json existed. Re-render once so it shows
  // up, instead of leaving the tab looking like the queue died.
  // Once per download: one whose row still doesn't come (its meta.json not
  // written yet) mustn't redraw the page on every tick.
  if (!bar && !openSeries && !healingQueueTab && !healed.has(payload.item_id) && root.querySelector(".dl-page")) {
    healed.add(payload.item_id);
    healingQueueTab = true;
    void renderDownloads(root, { keepTab: true }).finally(() => {
      healingQueueTab = false;
    });
    return;
  }
  paintProgress(payload, bar, sub);
}

function paintProgress(payload: any, bar: HTMLElement | null, sub: HTMLElement | null): void {
  const approx = payload.estimated ? "~" : "";
  const speed = payload.speed_bps ? `${api.bytesToText(payload.speed_bps)}/s` : "";

  if (payload.total) {
    const pct = Math.min(100, (payload.received / payload.total) * 100);
    if (bar) {
      bar.style.width = `${pct}%`;
      // Dimmed while the size wasn't known.
      bar.style.opacity = "";
    }
    if (sub) {
      const remaining =
        payload.speed_bps > 0 ? (payload.total - payload.received) / payload.speed_bps : NaN;
      sub.textContent = [
        `${pct.toFixed(0)}%`,
        `${api.bytesToText(payload.received)} of ${approx}${api.bytesToText(payload.total)}`,
        speed,
        etaText(remaining),
      ]
        .filter(Boolean)
        .join(" · ");
    }
  } else {
    // No size information at all — show an indeterminate shimmer.
    if (bar) {
      bar.style.width = "100%";
      bar.style.opacity = "0.35";
    }
    if (sub) {
      sub.textContent = [`${api.bytesToText(payload.received)} downloaded`, speed]
        .filter(Boolean)
        .join(" · ");
    }
  }
}
