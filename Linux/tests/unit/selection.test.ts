// src/selection.ts: what a selection of several titles is offered (the Mac
// app's LibrarySelectionMenu.offers), asking the server for each in turn, and
// the Selection model: Ctrl-click, Shift-click from the anchor, all, none.
import { beforeEach, describe, expect, it, vi } from "vitest";

const calls: string[] = [];
let failOn = new Set<string>();
vi.mock("../../src/api", () => ({
  markPlayed: vi.fn(async (id: string, played: boolean) => {
    if (failOn.has(id)) throw new Error("no");
    calls.push(`played ${id} ${played}`);
  }),
  setFavorite: vi.fn(async (id: string, fav: boolean) => {
    if (failOn.has(id)) throw new Error("no");
    calls.push(`fav ${id} ${fav}`);
  }),
}));
const toast = vi.fn();
vi.mock("../../src/ui", () => ({ toast: (...a: any[]) => toast(...a) }));

import { Selection, applyToSelection, selectionActions, selectionOffers } from "../../src/selection";

const item = (id: string, ud: any = {}) => ({ Id: id, UserData: { ...ud } });

beforeEach(() => {
  calls.length = 0;
  failOn = new Set();
  toast.mockClear();
});

describe("selectionOffers", () => {
  it("offers only what would change something", () => {
    expect(selectionOffers([item("a"), item("b")])).toEqual({
      markWatched: true, markUnwatched: false, addFavorite: true, removeFavorite: false,
    });
    expect(selectionOffers([item("a", { Played: true, IsFavorite: true })])).toEqual({
      markWatched: false, markUnwatched: true, addFavorite: false, removeFavorite: true,
    });
    const mixed = selectionOffers([item("a", { Played: true }), item("b", { IsFavorite: true })]);
    expect(Object.values(mixed).every(Boolean)).toBe(true);
  });

  it("the menu lists those, then Clear Selection", () => {
    const labels = selectionActions([item("a", { Played: true })], () => {}, () => {}).map((a) => a.label);
    expect(labels).toEqual(["Mark as Unwatched", "Add to Favorites", "Clear Selection"]);
  });
});

describe("applyToSelection", () => {
  it("asks for each title that would change, one at a time, and keeps their state in step", async () => {
    const items = [item("a"), item("b", { Played: true }), item("c")];
    expect(await applyToSelection(items, "watched")).toBe(2);
    expect(calls).toEqual(["played a true", "played c true"]);
    expect(items.every((i) => i.UserData.Played)).toBe(true);
    calls.length = 0;
    expect(await applyToSelection(items, "favorite")).toBe(3);
    expect(calls).toEqual(["fav a true", "fav b true", "fav c true"]);
    expect(toast).not.toHaveBeenCalled();
  });

  it("says how many it couldn't change, and leaves those as they were", async () => {
    failOn = new Set(["b"]);
    const items = [item("a", { IsFavorite: true }), item("b", { IsFavorite: true })];
    expect(await applyToSelection(items, "unfavorite")).toBe(1);
    expect(items[0]!.UserData.IsFavorite).toBe(false);
    expect(items[1]!.UserData.IsFavorite).toBe(true);
    expect(toast).toHaveBeenCalledWith("Couldn't remove from Favorites: 1 of 2 items couldn't be updated", "error");
  });
});

describe("Selection", () => {
  const ids = ["a", "b", "c", "d", "e"];
  let root: HTMLElement;
  let changed: number;
  let sel: Selection;
  let opened: string[];

  beforeEach(() => {
    document.body.textContent = "";
    root = document.createElement("div");
    opened = [];
    for (const id of ids) {
      const card = document.createElement("div");
      card.dataset.itemId = id;
      card.addEventListener("click", () => opened.push(id));
      const play = document.createElement("button");
      play.className = "pbtn";
      play.addEventListener("click", () => opened.push(`play ${id}`));
      card.append(play);
      root.append(card);
    }
    document.body.append(root);
    changed = 0;
    sel = new Selection(root, () => ids, () => changed++);
  });

  const node = (id: string) => root.querySelector<HTMLElement>(`[data-item-id="${id}"]`)!;
  const clickOn = (id: string, init: MouseEventInit = {}) =>
    node(id).dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, ...init }));
  const marked = () => ids.filter((id) => node(id).classList.contains("selected"));

  it("a plain click still opens the title and selects nothing", () => {
    clickOn("b");
    expect(opened).toEqual(["b"]);
    expect(sel.size).toBe(0);
  });

  it("Ctrl-click adds and takes away without opening; Shift-click takes the run from the last one", () => {
    clickOn("b", { ctrlKey: true });
    clickOn("d", { ctrlKey: true });
    expect(marked()).toEqual(["b", "d"]);
    expect(node("b").getAttribute("aria-selected")).toBe("true");
    clickOn("b", { ctrlKey: true });
    expect(marked()).toEqual(["d"]);
    expect(node("b").hasAttribute("aria-selected")).toBe(false);
    // The run starts from the last one Ctrl-clicked (b), as in Finder.
    clickOn("a", { shiftKey: true });
    expect(marked()).toEqual(["a", "b", "d"]);
    clickOn("e", { shiftKey: true });
    expect(marked()).toEqual(["a", "b", "c", "d", "e"]);
    expect(opened).toEqual([]);
    expect(changed).toBeGreaterThan(0);
  });

  it("Shift-click with nothing clicked yet selects just that one", () => {
    clickOn("c", { shiftKey: true });
    expect(marked()).toEqual(["c"]);
  });

  it("the play button on a poster still plays under Ctrl", () => {
    node("c").querySelector<HTMLButtonElement>(".pbtn")!.dispatchEvent(
      new MouseEvent("click", { bubbles: true, cancelable: true, ctrlKey: true })
    );
    expect(opened).toEqual(["play c", "c"]);
    expect(sel.size).toBe(0);
  });

  it("selectAll takes every title, clear lets go of them, and paint marks cards drawn later", () => {
    sel.selectAll();
    expect(marked()).toEqual(ids);
    sel.clear();
    expect(marked()).toEqual([]);
    sel.toggleFrom("e", "toggle");
    const fresh = document.createElement("div");
    fresh.dataset.itemId = "e";
    node("e").replaceWith(fresh);
    sel.paint();
    expect(fresh.classList.contains("selected")).toBe(true);
  });
});
