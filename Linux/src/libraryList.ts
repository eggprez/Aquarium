// A library as a list: the Mac app's `LibraryTable`, beside the poster grid.
// Title (with a small poster and a star for a favourite), year, runtime,
// rating, score and watched state, one row a title. The headings sort, and
// sorting stays the server's job: a heading picks one of the library's own
// sorts and the page asks again, so a long list is sorted as a whole and not
// just the pages already loaded.

import * as api from "./api";
import { el, art, icon, progressPct, attachContextMenu, itemActions } from "./ui";

export type Layout = "grid" | "list";
/** Where each page keeps its layout, as the Mac app's `libraryLayout` (every
 *  library) and `favoritesLayout`. */
export const LIBRARY_LAYOUT = "aquarium.lib-layout";
export const FAVORITES_LAYOUT = "aquarium.favorites-layout";

/** Grid or list, as kept under `key`. */
export function libraryLayout(key = LIBRARY_LAYOUT): Layout {
  return localStorage.getItem(key) === "list" ? "list" : "grid";
}

export function setLibraryLayout(layout: Layout, key = LIBRARY_LAYOUT): void {
  if (layout === "list") localStorage.setItem(key, "list");
  else localStorage.removeItem(key);
}

/** The Grid / List pair of buttons, the Mac's View segmented control. */
export function layoutSwitch(current: Layout, onChange: (layout: Layout) => void): HTMLElement {
  const wrap = el("div", { class: "lib-layout", role: "group", "aria-label": "View as" });
  const pick = (which: Layout): void => {
    if (which === current) return;
    current = which;
    for (const b of wrap.querySelectorAll<HTMLElement>("button")) {
      b.setAttribute("aria-pressed", String(b.dataset.layout === which));
    }
    onChange(which);
  };
  for (const [which, label] of [["grid", "View as grid"], ["list", "View as list"]] as const) {
    wrap.append(
      el("button", {
        class: "btn icon small",
        title: label,
        "aria-label": label,
        "aria-pressed": String(current === which),
        "data-layout": which,
        onClick: () => pick(which),
      }, [icon(which, 16)])
    );
  }
  return wrap;
}

/** A heading that sorts, and the library sort it stands for. Sorts with no
 *  column (recently added, shuffle) show no arrow anywhere. */
export interface Column {
  label: string;
  cls: string;
  sort?: string;
}

export const COLUMNS: Column[] = [
  { label: "Title", cls: "c-title", sort: "SortName|Ascending" },
  { label: "Year", cls: "c-year", sort: "PremiereDate|Descending" },
  { label: "Runtime", cls: "c-runtime", sort: "Runtime|Descending" },
  { label: "Rated", cls: "c-rated" },
  { label: "Score", cls: "c-score", sort: "CommunityRating|Descending" },
  { label: "Watched", cls: "c-watched" },
];

/**
 * What a click on a heading does to (sort, reverse): a new column takes its
 * own natural direction; the column already sorting turns round.
 */
export function headingClick(
  column: Column,
  current: { sort: string; reverse: boolean }
): { sort: string; reverse: boolean } | null {
  if (!column.sort) return null;
  if (column.sort === current.sort) return { sort: current.sort, reverse: !current.reverse };
  return { sort: column.sort, reverse: false };
}

/** The heading row; `current` draws the arrow on the column that sorts. */
export function listHeader(
  current: { sort: string; reverse: boolean },
  onSort: (next: { sort: string; reverse: boolean }) => void,
  /** The sorts this page offers; a column whose sort isn't one doesn't sort. */
  offered?: string[]
): HTMLElement {
  const row = el("div", { class: "lib-list-head", role: "row" });
  for (const c of COLUMNS) {
    const col = c.sort && offered && !offered.includes(c.sort) ? { ...c, sort: undefined } : c;
    const on = !!col.sort && col.sort === current.sort;
    // Ascending reads ▲: the natural order of the column, flipped by Reverse.
    const asc = on && (current.sort.endsWith("|Ascending") !== current.reverse);
    if (!col.sort) {
      row.append(el("span", { class: `lib-col ${col.cls}`, role: "columnheader" }, [col.label]));
      continue;
    }
    row.append(
      el(
        "button",
        {
          class: `lib-col ${col.cls}${on ? " sorted" : ""}`,
          role: "columnheader",
          "aria-sort": on ? (asc ? "ascending" : "descending") : "none",
          title: `Sort by ${col.label.toLowerCase()}`,
          onClick: () => {
            const next = headingClick(col, current);
            if (next) onSort(next);
          },
        },
        [col.label, on ? el("span", { class: "lib-sort-arrow", "aria-hidden": "true" }, [asc ? "▲" : "▼"]) : null]
      )
    );
  }
  return row;
}

/** Where a row goes when opened: a collection to its grid, the rest to their page. */
export function openHashFor(item: any): string {
  return item.Type === "BoxSet" ? `#/lib/${item.Id}` : `#/item/${item.Id}`;
}

/** One title as a row. Opens like a card; right-click has the card's menu. */
export function listRow(item: any, onChanged?: (item: any, next: HTMLElement) => void): HTMLElement {
  const title = item.Name ?? "";
  const year = api.releaseYear(item);
  const pct = progressPct(item);
  const played = !!item.UserData?.Played;
  const fav = !!item.UserData?.IsFavorite;
  const open = (): void => {
    location.hash = openHashFor(item);
  };
  const row = el(
    "div",
    {
      class: "lib-row",
      role: "row",
      tabindex: "0",
      "aria-label": [title, year ? String(year) : ""].filter(Boolean).join(", "),
      "data-item-id": item.Id,
      title: item.SeriesName ? `${title} — ${item.SeriesName}` : title,
      onClick: open,
      onKeydown: (ev: KeyboardEvent) => {
        if (ev.key !== "Enter" && ev.key !== " ") return;
        if (ev.target !== ev.currentTarget) return;
        ev.preventDefault();
        open();
      },
    },
    [
      el("span", { class: "lib-cell c-title" }, [
        el("span", { class: "lib-thumb" }, [
          art(api.imageUrl(item, "Primary", 80), title, { hash: api.imageHash(item, "Primary") }),
        ]),
        el("span", { class: "lib-name" }, [title]),
        fav ? el("span", { class: "lib-fav", title: "Favorite", "aria-label": "Favorite" }, [icon("star", 12)]) : null,
      ]),
      el("span", { class: "lib-cell c-year" }, [year ? String(year) : "—"]),
      el("span", { class: "lib-cell c-runtime" }, [item.RunTimeTicks ? api.ticksToText(item.RunTimeTicks) : "—"]),
      el("span", { class: "lib-cell c-rated" }, [item.OfficialRating ?? ""]),
      el("span", { class: "lib-cell c-score" }, [
        item.CommunityRating ? Number(item.CommunityRating).toFixed(1) : "—",
      ]),
      el("span", { class: "lib-cell c-watched" }, [
        played
          ? el("span", { class: "lib-watched", title: "Watched", "aria-label": "Watched" }, [icon("check", 14)])
          : pct != null && pct > 1
            ? el("span", { class: "lib-progress", title: `${Math.round(pct)}% watched` }, [
                el("span", { style: `width:${pct}%` }),
              ])
            : null,
      ]),
    ]
  );
  const refresh = (): void => {
    const next = listRow(item, onChanged);
    row.replaceWith(next);
    onChanged?.(item, next);
  };
  attachContextMenu(row, title || null, () => itemActions(item, { onChanged: refresh, includeDetails: true }));
  return row;
}

/** Placeholder rows while a page is in flight: still, no animation. */
export function skeletonRows(count: number): HTMLElement[] {
  return Array.from({ length: count }, () => el("div", { class: "lib-row skeleton", "aria-hidden": "true" }));
}
