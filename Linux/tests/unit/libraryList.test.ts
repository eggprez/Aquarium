// src/libraryList.ts: the Mac app's LibraryTable on Linux — the layout kept
// for every library, and what a click on a column heading does to the sort.
import { beforeEach, describe, expect, it } from "vitest";
import { COLUMNS, FAVORITES_LAYOUT, headingClick, libraryLayout, listHeader, openHashFor, setLibraryLayout } from "../../src/libraryList";

beforeEach(() => localStorage.clear());

const col = (label: string) => COLUMNS.find((c) => c.label === label)!;

describe("the layout", () => {
  it("is the grid until List is chosen, and is kept", () => {
    expect(libraryLayout()).toBe("grid");
    setLibraryLayout("list");
    expect(libraryLayout()).toBe("list");
    expect(localStorage.getItem("aquarium.lib-layout")).toBe("list");
    setLibraryLayout("grid");
    expect(libraryLayout()).toBe("grid");
    expect(localStorage.getItem("aquarium.lib-layout")).toBeNull();
  });
});

it("Favourites keeps its own", () => {
  setLibraryLayout("list", FAVORITES_LAYOUT);
  expect(libraryLayout(FAVORITES_LAYOUT)).toBe("list");
  expect(libraryLayout()).toBe("grid");
});

it("a heading whose sort the page doesn't offer doesn't sort", () => {
  const head = listHeader({ sort: "SortName|Ascending", reverse: false }, () => {}, ["SortName|Ascending", "Runtime|Descending"]);
  const buttons = [...head.querySelectorAll("button")].map((b) => b.textContent!.replace(/[▲▼]/g, ""));
  expect(buttons).toEqual(["Title", "Runtime"]);
});

describe("headingClick", () => {
  it("a new column sorts its natural way; the column already sorting turns round", () => {
    expect(headingClick(col("Year"), { sort: "SortName|Ascending", reverse: true })).toEqual({
      sort: "PremiereDate|Descending", reverse: false,
    });
    expect(headingClick(col("Title"), { sort: "SortName|Ascending", reverse: false })).toEqual({
      sort: "SortName|Ascending", reverse: true,
    });
    expect(headingClick(col("Score"), { sort: "CommunityRating|Descending", reverse: true })).toEqual({
      sort: "CommunityRating|Descending", reverse: false,
    });
  });

  it("Rated and Watched don't sort, as on the Mac", () => {
    expect(headingClick(col("Rated"), { sort: "SortName|Ascending", reverse: false })).toBeNull();
    expect(headingClick(col("Watched"), { sort: "SortName|Ascending", reverse: false })).toBeNull();
  });
});

it("a collection opens as its grid, anything else its page", () => {
  expect(openHashFor({ Id: "b1", Type: "BoxSet" })).toBe("#/lib/b1");
  expect(openHashFor({ Id: "m1", Type: "Movie" })).toBe("#/item/m1");
});
