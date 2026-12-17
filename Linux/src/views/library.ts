import * as api from "../api";
import {
  el,
  clear,
  emptyState,
  errorState,
  icon,
  itemCard,
  skeletonCards,
  skeletonGrid,
  openActionMenu,
  type IconName,
} from "../ui";
import { getCached, setCached, itemSignature } from "../cache";
import * as m from "../musicApi";
import { shelf, musicCard, songList } from "./musicCommon";
import { seerrItemHooks, seerrSearchSection } from "./requests";
import * as thumbs from "../thumbSize";
import { Selection, selectionActions } from "../selection";
import * as listView from "../libraryList";

const PAGE = 60;
/** Placeholder cards to show while the first page of results is in flight. */
const SKELETONS = 18;

const SORTS: [string, string][] = [
  ["SortName|Ascending", "A – Z"],
  ["SortName|Descending", "Z – A"],
  ["DateCreated|Descending", "Recently added"],
  ["PremiereDate|Descending", "Release date"],
  ["CommunityRating|Descending", "Rating"],
  ["Runtime|Descending", "Runtime"],
  ["Random|Ascending", "Shuffle"],
];

/** Per-library view settings. Coming back to a library you sorted by
 *  "Recently added" and re-sorting it A–Z every time is pure friction. */
interface LibPrefs {
  sort: string;
  unwatched: boolean;
  favorites: boolean;
  genre: string;
  /** The sort, the other way round. */
  reverse: boolean;
}

const prefsKey = (libId: string): string => `aquarium.lib.${libId}`;

function loadPrefs(libId: string): LibPrefs {
  const fallback: LibPrefs = { sort: "SortName|Ascending", unwatched: false, favorites: false, genre: "", reverse: false };
  try {
    const raw = JSON.parse(localStorage.getItem(prefsKey(libId)) ?? "{}");
    return {
      sort: SORTS.some(([v]) => v === raw.sort) ? raw.sort : fallback.sort,
      unwatched: !!raw.unwatched,
      favorites: !!raw.favorites,
      genre: typeof raw.genre === "string" ? raw.genre : "",
      reverse: !!raw.reverse,
    };
  } catch {
    return fallback;
  }
}

function savePrefs(libId: string, prefs: LibPrefs): void {
  try {
    localStorage.setItem(prefsKey(libId), JSON.stringify(prefs));
  } catch {
    // Quota exceeded — settings just won't survive a restart.
  }
}

/**
 * Smaller, a slider and Bigger: the grid's poster size, as the Mac app's
 * library toolbar has it. The same value as Ctrl+− / Ctrl+= / Ctrl+0, so the
 * keys move the slider too.
 */
export function thumbSizeControl(): HTMLElement {
  const smaller = el("button", { class: "btn icon small", title: "Smaller (Ctrl+−)", "aria-label": "Smaller" }, [icon("photo", 12)]) as HTMLButtonElement;
  const bigger = el("button", { class: "btn icon small", title: "Bigger (Ctrl+=)", "aria-label": "Bigger" }, [icon("photo", 18)]) as HTMLButtonElement;
  const slider = el("input", {
    type: "range",
    min: String(thumbs.THUMB_MIN),
    max: String(thumbs.THUMB_MAX),
    step: "0.05",
    title: "Thumbnail size",
    "aria-label": "Thumbnail size",
  }) as HTMLInputElement;
  const wrap = el("div", { class: "thumb-size" }, [smaller, slider, bigger]);
  const sync = (v: number = thumbs.thumbSize()): void => {
    slider.value = String(v);
    smaller.disabled = !thumbs.canShrink(v);
    bigger.disabled = !thumbs.canGrow(v);
  };
  smaller.addEventListener("click", () => sync(thumbs.smaller()));
  bigger.addEventListener("click", () => sync(thumbs.bigger()));
  slider.addEventListener("input", () => sync(thumbs.setThumbSize(Number(slider.value))));
  // Keys pressed elsewhere; the listener goes with the control.
  const onChange = (ev: Event): void => {
    if (!wrap.isConnected) {
      document.removeEventListener(thumbs.THUMB_EVENT, onChange);
      return;
    }
    sync((ev as CustomEvent).detail);
  };
  document.addEventListener(thumbs.THUMB_EVENT, onChange);
  sync();
  return wrap;
}

/** A filter that reads as on/off at a glance, rather than a checkbox. */
function toggleChip(
  label: string,
  active: boolean,
  onToggle: (next: boolean) => void,
  glyph?: IconName
): HTMLElement {
  const btn = el("button", { class: `btn small${active ? " active" : ""}` }, [
    glyph ? icon(glyph) : null,
    label,
  ]);
  btn.addEventListener("click", () => {
    active = !active;
    btn.classList.toggle("active", active);
    onToggle(active);
  });
  return btn;
}

export async function renderLibrary(root: HTMLElement, libId: string): Promise<void> {
  clear(root);

  // The library's name and collection type barely ever change, so a revisit
  // skips straight past the request that would otherwise gate every part of
  // the page behind a skeleton. It's refreshed quietly either way, just
  // without anything on screen waiting on the answer.
  const libMetaKey = `libmeta:${libId}`;
  let lib = getCached<any>(libMetaKey) ?? null;
  if (!lib) {
    const placeholder = skeletonGrid(SKELETONS);
    root.append(placeholder);
    lib = await api.getItem(libId).catch(() => null);
    if (!document.contains(placeholder)) return;
    if (lib) setCached(libMetaKey, lib);
  } else {
    void api.getItem(libId).then((fresh) => setCached(libMetaKey, fresh)).catch(() => {});
  }

  // The Collections view lists the collections; one collection lists its
  // films and shows, not the seasons and episodes a recursive query would
  // also find inside the shows.
  const includeTypes =
    lib?.CollectionType === "movies" ? "Movie" :
    lib?.CollectionType === "tvshows" ? "Series" :
    lib?.CollectionType === "boxsets" ? "BoxSet" :
    lib?.Type === "BoxSet" ? "Movie,Series,Video,MusicVideo" : "";

  const prefs = loadPrefs(libId);
  let [sortBy, sortOrder] = prefs.sort.split("|");
  let startIndex = 0;
  let total = 0;
  let loading = false;
  let generation = 0;
  // Everything paged in for the current sort/filter combination, mirrored
  // into the cache after every successful load so a revisit can replay the
  // whole thing instead of just the first page.
  let loadedItems: any[] = [];
  // What the name filter holds. Not remembered: a library that reopened on
  // last week's search would look like most of it had gone missing.
  let term = "";
  const order = (): string =>
    prefs.reverse ? (sortOrder === "Ascending" ? "Descending" : "Ascending") : sortOrder;
  const cacheKey = (): string =>
    `lib:${libId}:${sortBy}|${order()}:${prefs.unwatched ? 1 : 0}:${prefs.favorites ? 1 : 0}:${prefs.genre}:${term}`;
  const noun = includeTypes === "Movie" ? "film" : includeTypes === "Series" ? "show" : "item";
  const countText = (n: number): string => (n ? `${n} ${noun}${n === 1 ? "" : "s"}` : "");

  clear(root);
  const count = el("span", { class: "lib-count" }, [""]);
  const head = el("div", { class: "section-head" }, [
    el("div", { class: "lib-head" }, [
      el("h1", { class: "page-title" }, [lib?.Name ?? "Library"]),
      count,
    ]),
  ]);
  // The name, the count and the filter bar stay put while the grid scrolls.
  const sticky = el("div", { class: "lib-sticky" }, [head]);
  root.append(sticky);

  // ---- Filter bar ----
  const bar = el("div", { class: "filter-bar" });

  const sortSel = el("select", { class: "control", title: "Sort order" }) as HTMLSelectElement;
  for (const [value, label] of SORTS) sortSel.append(el("option", { value }, [label]));
  sortSel.value = prefs.sort;
  sortSel.addEventListener("change", () => setSort(sortSel.value, prefs.reverse));
  bar.append(sortSel);

  // The sort the other way round, for any of them.
  const reverseChip = toggleChip("Reverse", prefs.reverse, (on) => setSort(prefs.sort, on));
  bar.append(reverseChip);

  /** One place for the sort to change, from the menu, Reverse or a list heading. */
  function setSort(sort: string, reverse: boolean): void {
    prefs.sort = sort;
    prefs.reverse = reverse;
    [sortBy, sortOrder] = sort.split("|");
    sortSel.value = sort;
    reverseChip.classList.toggle("active", reverse);
    savePrefs(libId, prefs);
    paintListHead();
    void loadPage(true);
  }

  // Narrow the library by name, as the Apple app's filter field does.
  const filter = el("input", {
    type: "search",
    class: "control lib-filter",
    placeholder: `Filter ${lib?.Name ?? "library"}`,
    "aria-label": `Filter ${lib?.Name ?? "library"} by name`,
  }) as HTMLInputElement;
  let filterTimer = 0;
  filter.addEventListener("input", () => {
    clearTimeout(filterTimer);
    filterTimer = window.setTimeout(() => {
      const next = filter.value.trim();
      if (next === term) return;
      term = next;
      void loadPage(true);
    }, 250);
  });

  bar.append(
    toggleChip("Unwatched", prefs.unwatched, (on) => {
      prefs.unwatched = on;
      savePrefs(libId, prefs);
      void loadPage(true);
    }),
    toggleChip(
      "Favorites",
      prefs.favorites,
      (on) => {
        prefs.favorites = on;
        savePrefs(libId, prefs);
        void loadPage(true);
      },
      "star"
    )
  );

  const genreSel = el("select", { class: "control", title: "Filter by genre", hidden: "" }) as HTMLSelectElement;
  genreSel.addEventListener("change", () => {
    prefs.genre = genreSel.value;
    savePrefs(libId, prefs);
    void loadPage(true);
  });
  // Grid or list, the Mac's View ▸ as Icons / as List. Poster size only
  // means something in the grid.
  let layout = listView.libraryLayout();
  const sizeCtl = thumbSizeControl();
  const layoutBtn = (which: listView.Layout, label: string, glyph: IconName): HTMLButtonElement =>
    el("button", {
      class: "btn icon small",
      title: label,
      "aria-label": label,
      "aria-pressed": String(layout === which),
      "data-layout": which,
      onClick: () => setLayout(which),
    }, [icon(glyph, 16)]) as HTMLButtonElement;
  const layoutSwitch = el("div", { class: "lib-layout", role: "group", "aria-label": "View as" }, [
    layoutBtn("grid", "View as grid", "grid"),
    layoutBtn("list", "View as list", "list"),
  ]);
  // "3 Selected", the Mac's toolbar menu: only there while something is.
  const selBtn = el("button", { class: "btn small lib-selected", hidden: "" }, [""]) as HTMLButtonElement;
  bar.append(genreSel, filter, selBtn, layoutSwitch, sizeCtl);
  const listHead = el("div", { class: "lib-list-head-wrap" });
  sticky.append(bar, listHead);

  function paintListHead(): void {
    clear(listHead);
    if (layout === "list") {
      listHead.append(listView.listHeader({ sort: prefs.sort, reverse: prefs.reverse }, (n) => setSort(n.sort, n.reverse)));
    }
  }

  function setLayout(next: listView.Layout): void {
    if (next === layout) return;
    layout = next;
    listView.setLibraryLayout(next);
    for (const b of layoutSwitch.querySelectorAll<HTMLElement>("button")) {
      b.setAttribute("aria-pressed", String(b.dataset.layout === next));
    }
    applyLayout();
    redraw();
  }

  function applyLayout(): void {
    grid.className = layout === "list" ? "lib-list" : "card-grid";
    sizeCtl.hidden = layout === "list";
    paintListHead();
  }

  // Genres are a nice-to-have: the control only appears once (and if) the
  // server answers, so a failure costs nothing.
  void api
    .getGenres(libId, includeTypes)
    .then((genres) => {
      if (!genres.length || !document.contains(genreSel)) return;
      genreSel.append(el("option", { value: "" }, ["All genres"]));
      for (const g of genres) genreSel.append(el("option", { value: g }, [g]));
      // A remembered genre that no longer exists falls back to "all".
      genreSel.value = genres.includes(prefs.genre) ? prefs.genre : "";
      if (genreSel.value !== prefs.genre) {
        prefs.genre = genreSel.value;
        savePrefs(libId, prefs);
      }
      genreSel.toggleAttribute("hidden", false);
    })
    .catch(() => {});

  /** Reset every filter (not the sort) and reload — the action offered by the
   *  "nothing matches" state, which is otherwise a dead end. */
  function clearFilters(): void {
    prefs.unwatched = false;
    prefs.favorites = false;
    prefs.genre = "";
    term = "";
    filter.value = "";
    savePrefs(libId, prefs);
    genreSel.value = "";
    for (const chip of bar.querySelectorAll(".btn.active")) chip.classList.remove("active");
    void loadPage(true);
  }

  const grid = el("div", { class: "card-grid" });

  /** A title as the layout draws it. A row or card redrawn after a menu
   *  action keeps its selection mark. */
  const draw = (item: any): HTMLElement =>
    (layout === "list"
      ? listView.listRow(item, () => selection.paint())
      : itemCard(item, { onChanged: () => selection.paint() })) as HTMLElement;

  /** Every loaded title drawn again, in place: a layout switch, or after a
   *  change to several at once. */
  function redraw(): void {
    if (!loadedItems.length) return;
    clear(grid);
    for (const item of loadedItems) grid.append(draw(item));
    selection.paint();
  }

  // Ctrl-click, Shift-click, Ctrl+A, Esc: several at once.
  const selection = new Selection(grid, () => loadedItems.map((i) => i.Id), () => {
    const n = selection.size;
    selBtn.hidden = n === 0;
    selBtn.textContent = `${n} Selected`;
    selBtn.title = `Act on the ${n} selected item${n === 1 ? "" : "s"}`;
  });
  const chosen = (): any[] => loadedItems.filter((i) => selection.ids.has(i.Id));
  const selectionMenu = (): ReturnType<typeof selectionActions> =>
    selectionActions(chosen(), () => {
      setCached(cacheKey(), { items: loadedItems, total });
      redraw();
    }, () => selection.clear());
  selBtn.addEventListener("click", () => openActionMenu(selBtn, `${selection.size} Selected`, selectionMenu(), { fixed: true }));
  // A right-click on one of several selected acts on all of them, as the
  // Mac's table does; on anything else it is that title's own menu.
  grid.addEventListener("contextmenu", (ev) => {
    const target = (ev.target as Element).closest<HTMLElement>("[data-item-id]");
    if (!target || selection.size < 2 || !selection.ids.has(target.dataset.itemId!)) return;
    ev.preventDefault();
    ev.stopPropagation();
    openActionMenu({ x: ev.clientX, y: ev.clientY }, `${selection.size} Selected`, selectionMenu());
  }, true);
  const onKey = (ev: KeyboardEvent): void => {
    if (!grid.isConnected) {
      document.removeEventListener("keydown", onKey);
      return;
    }
    const t = ev.target as HTMLElement | null;
    if (t && (t.closest("input, textarea, select, [contenteditable='true']") || t.closest(".dialog, .menu"))) return;
    if ((ev.ctrlKey || ev.metaKey) && !ev.altKey && ev.key.toLowerCase() === "a" && loadedItems.length) {
      ev.preventDefault();
      selection.selectAll();
    } else if (ev.key === "Escape" && selection.size) {
      ev.preventDefault();
      selection.clear();
    }
  };
  document.addEventListener("keydown", onKey);
  const moreWrap = el("div", { class: "load-more" });
  const moreBtn = el("button", { class: "btn" }, ["Load more"]) as HTMLButtonElement;
  moreWrap.append(moreBtn);
  root.append(grid, moreWrap);
  applyLayout();
  // A collection opens here rather than on a detail page, so this is where
  // Seerr's "Missing From This Collection" row goes, under what is here.
  if (lib?.Type === "BoxSet") {
    const missing = seerrItemHooks(lib);
    if (missing) root.append(missing);
  }

  async function loadPage(reset = false): Promise<void> {
    // Infinite scroll can fire this repeatedly, so an in-flight page swallows
    // the extras — but a sort or filter change must never be dropped that way.
    // It supersedes instead: `generation` makes the older reply a no-op.
    if (loading && !reset) return;
    const gen = ++generation;
    loading = true;
    if (reset) {
      startIndex = 0;
      loadedItems = [];
      // Re-filtering swaps the cards for placeholders rather than emptying the
      // grid, so the page keeps its height. Match however many cards are on
      // screen — a fixed count would make a small library visibly grow and
      // then shrink again. Nothing to match on the first load.
      const onScreen = grid.querySelectorAll(".card, .lib-row").length;
      clear(grid);
      grid.append(...(layout === "list" ? listView.skeletonRows(onScreen || SKELETONS) : skeletonCards(onScreen || SKELETONS)));
      selection.clear();
    }
    moreBtn.disabled = true;
    moreBtn.textContent = "Loading…";
    try {
      const r = await api.getLibraryItems(libId, {
        startIndex,
        limit: PAGE,
        includeTypes,
        sortBy,
        sortOrder: order(),
        searchTerm: term || undefined,
        unwatched: prefs.unwatched,
        favorites: prefs.favorites,
        genre: prefs.genre || undefined,
      });
      // A newer sort/filter already owns the grid — this reply is stale.
      if (gen !== generation) return;
      if (reset) clear(grid);
      total = r.TotalRecordCount ?? 0;
      const items = r.Items ?? [];
      loadedItems.push(...items);
      for (const item of items) grid.append(draw(item));
      if (selection.size) selection.paint();
      startIndex += PAGE;
      count.textContent = countText(total);
      moreWrap.style.display = startIndex < total ? "" : "none";
      // Kept in step with what's actually on screen, so a revisit — or the
      // freshness check below — always compares against what this session
      // last showed rather than something a page reset already moved past.
      setCached(cacheKey(), { items: loadedItems, total });
    } catch (e: any) {
      // Filters and sorting are driven from here too, where nothing else
      // would catch this.
      if (gen !== generation) return;
      if (reset) clear(grid);
      grid.append(errorState("Couldn't load this library", e, () => void loadPage(reset)));
      moreWrap.style.display = "none";
    } finally {
      // The superseding call owns these; leave them to it.
      if (gen === generation) {
        loading = false;
        moreBtn.disabled = false;
        moreBtn.textContent = "Load more";
      }
    }
    if (!grid.children.length) {
      const filtered = prefs.unwatched || prefs.favorites || prefs.genre || term;
      grid.append(
        filtered
          ? emptyState({
              icon: "search",
              title: "Nothing matches these filters",
              body: "Try widening the selection — or clear the filters to see the whole library again.",
              action: { label: "Clear filters", run: clearFilters },
            })
          : emptyState({
              icon: "library",
              title: "This library is empty",
              body: "Nothing here yet. Add media to this library in Jellyfin and it will show up after the next scan.",
            })
      );
    }
  }

  /**
   * A cheap check that a cached grid, already painted, is still right: refetch
   * just the first page and compare it against what the cache said page one
   * was. A library that hasn't changed costs one small request and touches
   * nothing on screen; one that has gets a real reload — same as any other
   * filter change, just triggered by the server instead of a click.
   *
   * Runs against `generation` rather than driving its own reset, so a real
   * `loadPage` that starts while this is in flight (a filter change, another
   * revalidation) makes this one a no-op instead of the two racing.
   */
  async function revalidateFirstPage(cachedItems: any[], cachedTotal: number): Promise<void> {
    const gen = generation;
    try {
      const r = await api.getLibraryItems(libId, {
        startIndex: 0,
        limit: PAGE,
        includeTypes,
        sortBy,
        sortOrder: order(),
        searchTerm: term || undefined,
        unwatched: prefs.unwatched,
        favorites: prefs.favorites,
        genre: prefs.genre || undefined,
      });
      if (gen !== generation) return;
      const changed =
        itemSignature(r.Items ?? []) !== itemSignature(cachedItems.slice(0, PAGE)) ||
        (r.TotalRecordCount ?? 0) !== cachedTotal;
      if (changed) void loadPage(true);
    } catch {
      // Offline, or the server hiccuped — the cached grid stays exactly as
      // it was rather than being torn down over a failed freshness check.
    }
  }

  moreBtn.addEventListener("click", () => void loadPage());

  // Infinite scroll: the button stays as a fallback (and as the "you've
  // reached the end" marker), but scrolling to it is enough to load more.
  if (typeof IntersectionObserver !== "undefined") {
    const io = new IntersectionObserver(
      (entries) => {
        if (!entries.some((e) => e.isIntersecting)) return;
        if (loading || startIndex >= total) return;
        void loadPage();
      },
      { root: document.getElementById("content"), rootMargin: "400px" }
    );
    io.observe(moreWrap);
  }

  // A cached grid paints in full immediately — no skeleton, no network wait —
  // and is checked for freshness quietly behind it. Nothing cached (the first
  // visit this session, or a library seen for the first time) falls back to
  // the normal load, skeleton and all.
  const cachedPage = getCached<{ items: any[]; total: number }>(cacheKey());
  if (cachedPage?.items.length) {
    loadedItems = cachedPage.items.slice();
    total = cachedPage.total;
    startIndex = loadedItems.length;
    for (const item of loadedItems) grid.append(draw(item));
    count.textContent = countText(total);
    moreWrap.style.display = startIndex < total ? "" : "none";
    void revalidateFirstPage(loadedItems, total);
  } else {
    await loadPage(true);
  }
}

// ---------- Search ----------

const SEARCH_PAGE = 48;

/** What the search page narrows to: everything, or one kind. */
const SCOPES: [string, string][] = [["", "All"], ["Movie", "Films"], ["Series", "Shows"], ["Episode", "Episodes"]];
let searchScope = "";

const GROUPS: { type: string; label: string; wide?: boolean }[] = [
  { type: "Movie", label: "Movies" },
  { type: "Series", label: "TV Shows" },
  { type: "Episode", label: "Episodes", wide: true },
];

/**
 * The server's order, made to read like a search, as the Apple app's
 * `SearchView.ranked`. Jellyfin answers `searchTerm` in no order worth
 * keeping ("star" put South Park's "Starvin' Marvin" ahead of Star Wars), so:
 * the title itself, then a title that starts with the term as a word, then
 * the term as a word inside the title, then the start of a word, then inside
 * a word, then anything the server matched some other way (a show's name on
 * one of its episodes). Films and shows go ahead of episodes within a tier,
 * and the server's order breaks ties.
 */
export function rankSearch(items: any[], query: string): any[] {
  const term = query.trim().toLowerCase();
  if (!term) return items.slice();
  const isLetter = (c: string | undefined): boolean => !!c && /\p{L}/u.test(c);
  const tier = (item: any): number => {
    const name = String(item?.Name ?? "").toLowerCase();
    if (name === term) return 0;
    let best = 5;
    for (let at = name.indexOf(term); at >= 0; at = name.indexOf(term, at + 1)) {
      const start = at === 0 || !isLetter(name[at - 1]);
      const end = at + term.length === name.length || !isLetter(name[at + term.length]);
      const rank = at === 0 && start && end ? 1 : start && end ? 2 : start ? 3 : 4;
      best = Math.min(best, rank);
    }
    return best;
  };
  return items
    .map((item, offset) => ({ item, offset, t: tier(item), ep: item?.Type === "Episode" ? 1 : 0 }))
    .sort((a, b) => a.t - b.t || a.ep - b.ep || a.offset - b.offset)
    .map((x) => x.item);
}

/** The one title called exactly `term`, or null when none is or two are (a
 *  film and its remake are a choice to make, not one to have made). */
export function exactMatch(items: any[], term: string): any | null {
  const want = term.trim().toLowerCase();
  if (!want) return null;
  const hits = items.filter((i) => String(i?.Name ?? "").toLowerCase() === want);
  return hits.length === 1 ? hits[0] : null;
}

// Return in the search field: open the title that is exactly the term. The
// results for it may be on screen already or still on their way.
let lastSearch: { term: string; items: any[] } | null = null;
let exactWanted: string | null = null;

/** Return in the search field. Opens the exact match now if this term's
 *  results are on screen, else once they land. */
export function openExactMatch(term: string): void {
  const t = term.trim();
  if (lastSearch && lastSearch.term === t) {
    exactWanted = null;
    const hit = exactMatch(lastSearch.items, t);
    if (hit) location.hash = `#/item/${hit.Id}`;
    return;
  }
  exactWanted = t;
}

export async function renderSearch(root: HTMLElement, term: string): Promise<void> {
  clear(root);
  lastSearch = null;
  // A Return for some other term, left over from a search never finished.
  if (exactWanted !== term.trim()) exactWanted = null;
  // Landing here from a link, a recent search or the Back button leaves the
  // box empty otherwise — the results would claim a query the UI doesn't show.
  const input = document.getElementById("search-input") as HTMLInputElement | null;
  if (input && input.value.trim() !== term) input.value = term;

  const count = el("span", { class: "lib-count" }, [""]);
  const heading = el("div", { class: "section-head" }, [
    el("div", { class: "lib-head" }, [
      el("h1", { class: "page-title" }, [`Search: “${term}”`]),
      count,
    ]),
  ]);
  const placeholder = skeletonGrid(12);
  // One kind at a time, when the answer is forty episodes and one film.
  const scopes = el("div", { class: "filter-bar search-scopes", role: "tablist", "aria-label": "Show" });
  // Music and audiobook hits sit above the films, as on the Apple app's
  // Search page; only under All.
  const musicBox = el("div", { class: "search-music" });
  root.append(heading, scopes, musicBox, placeholder);
  void m.searchMusic(term, 12).then((r) => {
    if (!document.contains(musicBox)) return;
    const parts = [
      shelf("Artists", r.artists.map((a: any) => musicCard(a))),
      shelf("Albums", r.albums.map((a: any) => musicCard(a))),
      r.songs.length
        ? el("section", { class: "mu-shelf" }, [
            el("div", { class: "section-head" }, [el("h2", {}, ["Songs"])]),
            songList(r.songs.slice(0, 6), { lead: "art", showAlbum: true }),
          ])
        : null,
    ].filter(Boolean) as HTMLElement[];
    musicBox.append(...parts);
  }).catch(() => {
    // No music library, or the server didn't answer: the films stand alone.
  });

  let startIndex = 0;
  let total = 0;
  const found: any[] = [];

  const results = el("div", {});
  const moreWrap = el("div", { class: "load-more" });
  const moreBtn = el("button", { class: "btn" }, ["Load more"]) as HTMLButtonElement;
  moreWrap.append(moreBtn);

  /** Redraw grouped by type — a flat mixed grid makes you hunt for the show
   *  among forty episodes of it. */
  function paint(): void {
    clear(results);
    clear(scopes);
    for (const [type, label] of SCOPES) {
      const n = type ? found.filter((i) => i.Type === type).length : found.length;
      if (type && !n) continue;
      scopes.append(el("button", {
        class: `btn small${searchScope === type ? " active" : ""}`,
        role: "tab",
        "aria-selected": searchScope === type ? "true" : "false",
        onClick: () => {
          searchScope = type;
          paint();
        },
      }, [label]));
    }
    // A scope with nothing in this search falls back to everything.
    if (searchScope && !found.some((i) => i.Type === searchScope)) searchScope = "";
    musicBox.style.display = searchScope ? "none" : "";
    for (const g of GROUPS) {
      if (searchScope && g.type !== searchScope) continue;
      const items = found.filter((i) => i.Type === g.type);
      if (!items.length) continue;
      results.append(
        el("div", { class: "section" }, [
          el("div", { class: "section-head" }, [
            el("h2", {}, [`${g.label} · ${items.length}`]),
          ]),
          el("div", { class: "card-grid" }, items.map((i) => itemCard(i, { wide: g.wide }))),
        ])
      );
    }
    // Anything the server returned that isn't one of the three known types.
    const rest = found.filter((i) => !GROUPS.some((g) => g.type === i.Type));
    if (rest.length && !searchScope) {
      results.append(
        el("div", { class: "section" }, [
          el("div", { class: "section-head" }, [el("h2", {}, ["Other"])]),
          el("div", { class: "card-grid" }, rest.map((i) => itemCard(i))),
        ])
      );
    }
  }

  // Why the last page didn't arrive, so a search that failed outright isn't
  // drawn as one that found nothing.
  let failure: any = null;

  async function loadPage(): Promise<void> {
    moreBtn.disabled = true;
    moreBtn.textContent = "Loading…";
    try {
      const r = await api.search(term, { startIndex, limit: SEARCH_PAGE });
      // Ranked within the page only: re-sorting everything would move the
      // cards already on screen out from under the pointer.
      const known = new Set(found.map((i) => i.Id));
      found.push(...rankSearch(r.Items.filter((i: any) => !known.has(i.Id)), term));
      total = r.TotalRecordCount;
      startIndex += SEARCH_PAGE;
      failure = null;
    } catch (e) {
      failure = e;
      total = found.length;
    } finally {
      moreBtn.disabled = false;
      moreBtn.textContent = "Load more";
    }
    count.textContent = total ? `${total} result${total === 1 ? "" : "s"}` : "";
    moreWrap.style.display = startIndex < total ? "" : "none";
    paint();
  }

  await loadPage();
  // A newer keystroke already owns the page.
  if (!document.contains(placeholder)) return;
  placeholder.remove();
  lastSearch = { term: term.trim(), items: found };
  if (exactWanted === term.trim()) {
    exactWanted = null;
    const hit = exactMatch(found, term);
    if (hit) {
      location.hash = `#/item/${hit.Id}`;
      return;
    }
  }

  if (!found.length && failure) {
    root.append(errorState("Search didn't go through", failure, () => void renderSearch(root, term)));
    return;
  }
  // Search, carried on past the library: what a connected Seerr server knows
  // by the same name that isn't here yet. Under the results, and under "No
  // results", which is the case it exists for.
  const elsewhere = seerrSearchSection(term);
  if (!found.length) {
    root.append(
      emptyState({
        icon: "search",
        title: `No results for “${term}”`,
        body: "Check the spelling, or try a shorter search — Aquarium matches titles across movies, shows and episodes.",
        action: {
          label: "Clear search",
          run: () => {
            const input = document.getElementById("search-input") as HTMLInputElement | null;
            if (input) input.value = "";
            location.hash = "#/home";
          },
        },
      })
    );
    if (elsewhere) root.append(elsewhere);
    return;
  }
  root.append(results, moreWrap);
  if (elsewhere) root.append(elsewhere);
  moreBtn.addEventListener("click", () => void loadPage());
}
