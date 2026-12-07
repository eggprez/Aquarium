// Continue Watching's two Settings switches: movies and TV shows hidden
// apart, and the old single switch carried over to both.
import { describe, expect, it } from "vitest";
import { continueWatchingHides, shownContinueWatching } from "../../src/continueWatching";

const row = [
  { Id: "film", Type: "Movie" },
  { Id: "ep", Type: "Episode" },
  { Id: "clip", Type: "Video" },
  { Id: "ep2", Type: "Episode" },
];
const ids = (items: any[]): string[] => items.map((i) => i.Id);

describe("shownContinueWatching", () => {
  it("keeps the row as it came with nothing hidden", () => {
    expect(ids(shownContinueWatching(row, {}))).toEqual(["film", "ep", "clip", "ep2"]);
  });
  it("leaves out episodes with TV shows hidden, and everything else with movies hidden", () => {
    expect(ids(shownContinueWatching(row, { hide_continue_shows: true }))).toEqual(["film", "clip"]);
    expect(ids(shownContinueWatching(row, { hide_continue_movies: true }))).toEqual(["ep", "ep2"]);
  });
  it("empties the row with both hidden", () => {
    expect(shownContinueWatching(row, { hide_continue_movies: true, hide_continue_shows: true })).toEqual([]);
  });
});

describe("continueWatchingHides", () => {
  it("hides neither on a fresh config", () => {
    expect(continueWatchingHides("movies", {})).toBe(false);
    expect(continueWatchingHides("shows", undefined)).toBe(false);
  });
  it("carries the old single switch over to both", () => {
    expect(continueWatchingHides("movies", { hide_continue_watching: true })).toBe(true);
    expect(continueWatchingHides("shows", { hide_continue_watching: true })).toBe(true);
  });
  it("lets a switch that has been set overrule the old one", () => {
    const cfg = { hide_continue_watching: true, hide_continue_movies: false };
    expect(continueWatchingHides("movies", cfg)).toBe(false);
    expect(continueWatchingHides("shows", cfg)).toBe(true);
  });
});
