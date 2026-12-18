// Several titles at once on a library page: the Mac app's selection
// (`MediaGrid`'s ⌘ and ⇧ clicks, ⌘A) and its `LibrarySelectionMenu`. On Linux a
// plain click still opens a title, as it does everywhere else in this app;
// Ctrl-click adds or takes one away, Shift-click takes the run from the last
// one clicked, Ctrl+A takes everything loaded, Esc lets go.

import * as api from "./api";
import { el, openActionMenu, toast, type MenuAction } from "./ui";

/** Which of the four actions a selection is offered, as the Mac's
 *  `LibrarySelectionMenu.offers`: only what would change something. */
export interface Offers {
  markWatched: boolean;
  markUnwatched: boolean;
  addFavorite: boolean;
  removeFavorite: boolean;
}

export function selectionOffers(chosen: any[]): Offers {
  return {
    markWatched: chosen.some((i) => !i?.UserData?.Played),
    markUnwatched: chosen.some((i) => !!i?.UserData?.Played),
    addFavorite: chosen.some((i) => !i?.UserData?.IsFavorite),
    removeFavorite: chosen.some((i) => !!i?.UserData?.IsFavorite),
  };
}

/**
 * Ask the server for each in turn (it has no bulk call), keep the items'
 * own copies in step, and say how many failed. Returns how many changed.
 */
export async function applyToSelection(
  items: any[],
  kind: "watched" | "unwatched" | "favorite" | "unfavorite"
): Promise<number> {
  const played = kind === "watched";
  const fav = kind === "favorite";
  const todo = items.filter((i) =>
    kind === "watched" || kind === "unwatched"
      ? !!i.UserData?.Played !== played
      : !!i.UserData?.IsFavorite !== fav
  );
  let failed = 0;
  for (const item of todo) {
    try {
      if (kind === "watched" || kind === "unwatched") await api.markPlayed(item.Id, played);
      else await api.setFavorite(item.Id, fav);
      item.UserData = item.UserData ?? {};
      if (kind === "watched" || kind === "unwatched") item.UserData.Played = played;
      else item.UserData.IsFavorite = fav;
    } catch {
      failed++;
    }
  }
  if (failed) {
    const what = {
      watched: "Couldn't mark as watched",
      unwatched: "Couldn't mark as unwatched",
      favorite: "Couldn't add to Favorites",
      unfavorite: "Couldn't remove from Favorites",
    }[kind];
    toast(`${what}: ${failed} of ${todo.length} item${todo.length === 1 ? "" : "s"} couldn't be updated`, "error");
  }
  return todo.length - failed;
}

/** The menu over a selection: what can be done to all of it, then letting go. */
export function selectionActions(
  chosen: any[],
  after: () => void,
  clearSelection: () => void,
  /** A season's episodes offer watched state only, as the Mac's list does. */
  watchedOnly = false
): MenuAction[] {
  const o = selectionOffers(chosen);
  if (watchedOnly) o.addFavorite = o.removeFavorite = false;
  const run = (kind: Parameters<typeof applyToSelection>[1]) => async () => {
    await applyToSelection(chosen, kind);
    after();
  };
  const out: MenuAction[] = [];
  if (o.markWatched) out.push({ label: "Mark as Watched", icon: "check", run: run("watched") });
  if (o.markUnwatched) out.push({ label: "Mark as Unwatched", run: run("unwatched") });
  if (o.addFavorite) out.push({ label: "Add to Favorites", icon: "star", run: run("favorite") });
  if (o.removeFavorite) out.push({ label: "Remove from Favorites", icon: "star-outline", run: run("unfavorite") });
  out.push({ label: "Clear Selection", run: clearSelection });
  return out;
}

/**
 * The selected ids on one page, drawn onto whatever in `root` carries a
 * `data-item-id` (cards in the grid, rows in the list), so switching between
 * the two keeps it.
 */
export class Selection {
  readonly ids = new Set<string>();
  private anchor: string | null = null;

  constructor(
    private readonly root: HTMLElement,
    /** The page's items in order, for Shift's run and Ctrl+A. */
    private readonly order: () => string[],
    private readonly changed: () => void
  ) {
    // Capture: ahead of the card's own click, which would open it.
    root.addEventListener("click", (ev) => this.onClick(ev), true);
  }

  get size(): number {
    return this.ids.size;
  }

  private onClick(ev: MouseEvent): void {
    if (!ev.ctrlKey && !ev.shiftKey) return;
    const target = (ev.target as Element | null)?.closest<HTMLElement>("[data-item-id]");
    if (!target || !this.root.contains(target)) return;
    // Not the play button on a poster: that still plays.
    if ((ev.target as Element).closest(".pbtn")) return;
    ev.preventDefault();
    ev.stopPropagation();
    this.toggleFrom(target.dataset.itemId!, ev.shiftKey && !ev.ctrlKey ? "extend" : "toggle");
  }

  /** Ctrl's toggle, or Shift's run from the last one clicked. */
  toggleFrom(id: string, how: "toggle" | "extend"): void {
    if (how === "extend" && this.anchor) {
      const order = this.order();
      const a = order.indexOf(this.anchor);
      const b = order.indexOf(id);
      if (a >= 0 && b >= 0) {
        for (const x of order.slice(Math.min(a, b), Math.max(a, b) + 1)) this.ids.add(x);
        this.paint();
        return;
      }
    }
    if (this.ids.has(id)) this.ids.delete(id);
    else this.ids.add(id);
    this.anchor = id;
    this.paint();
  }

  selectAll(): void {
    for (const id of this.order()) this.ids.add(id);
    this.paint();
  }

  clear(): void {
    if (!this.ids.size && !this.anchor) return;
    this.ids.clear();
    this.anchor = null;
    this.paint();
  }

  /** Mark what is selected; call again after new cards or rows are drawn. */
  paint(): void {
    this.root.querySelectorAll<HTMLElement>("[data-item-id]").forEach((n) => {
      const on = this.ids.has(n.dataset.itemId!);
      n.classList.toggle("selected", on);
      if (on) n.setAttribute("aria-selected", "true");
      else n.removeAttribute("aria-selected");
    });
    this.changed();
  }
}

/**
 * Selection on a page of titles, wired the way the library and Favourites
 * share it: the "N Selected" button (the Mac's toolbar menu, only there while
 * something is), a right-click on one of several selected acting on all of
 * them, Ctrl+A and Esc while the page is up. `after` redraws once a change to
 * several has gone through.
 */
export function attachSelection(opts: {
  grid: HTMLElement;
  items: () => any[];
  after: () => void;
  watchedOnly?: boolean;
}): { selection: Selection; button: HTMLButtonElement } {
  const { grid, items, after } = opts;
  const button = el("button", { class: "btn small lib-selected", hidden: "" }, [""]) as HTMLButtonElement;
  const selection: Selection = new Selection(grid, () => items().map((i) => i.Id), () => {
    const n = selection.size;
    button.hidden = n === 0;
    button.textContent = `${n} Selected`;
    button.title = `Act on the ${n} selected item${n === 1 ? "" : "s"}`;
  });
  const menu = (): MenuAction[] =>
    selectionActions(items().filter((i) => selection.ids.has(i.Id)), after, () => selection.clear(), opts.watchedOnly);
  button.addEventListener("click", () => openActionMenu(button, `${selection.size} Selected`, menu(), { fixed: true }));
  grid.addEventListener("contextmenu", (ev) => {
    const target = (ev.target as Element).closest<HTMLElement>("[data-item-id]");
    if (!target || selection.size < 2 || !selection.ids.has(target.dataset.itemId!)) return;
    ev.preventDefault();
    ev.stopPropagation();
    openActionMenu({ x: ev.clientX, y: ev.clientY }, `${selection.size} Selected`, menu());
  }, true);
  const onKey = (ev: KeyboardEvent): void => {
    if (!grid.isConnected) {
      document.removeEventListener("keydown", onKey);
      return;
    }
    const t = ev.target as HTMLElement | null;
    if (t && (t.closest("input, textarea, select, [contenteditable='true']") || t.closest(".dialog, .menu"))) return;
    if ((ev.ctrlKey || ev.metaKey) && !ev.altKey && ev.key.toLowerCase() === "a" && items().length) {
      ev.preventDefault();
      selection.selectAll();
    } else if (ev.key === "Escape" && selection.size) {
      ev.preventDefault();
      selection.clear();
    }
  };
  document.addEventListener("keydown", onKey);
  return { selection, button };
}
