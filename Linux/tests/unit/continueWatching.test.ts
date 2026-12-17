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

describe("abandonedEpisodes (the Apple app's HomeRows.abandoned)", () => {
  const NOW = Date.parse("2026-12-17T12:00:00Z");
  const DAY = 24 * 3600_000;
  const ep = (id: string, series: string, s: number, e: number, playedDaysAgo?: number) => ({
    Id: id,
    Type: "Episode",
    SeriesId: series,
    ParentIndexNumber: s,
    IndexNumber: e,
    UserData: playedDaysAgo == null ? {} : { LastPlayedDate: new Date(NOW - playedDaysAgo * DAY).toISOString() },
  });
  const abandoned = async (resume: any[], nextUp: any[]) =>
    ids((await import("../../src/continueWatching")).abandonedEpisodes(resume, nextUp, NOW));

  it("gives up on an episode well behind Next Up, left untouched for over a month", async () => {
    expect(await abandoned([ep("old", "a", 1, 2, 40)], [ep("nu", "a", 1, 6)])).toEqual(["old"]);
  });
  it("keeps one played inside the month, or with no date at all only when it is just before", async () => {
    expect(await abandoned([ep("recent", "a", 1, 2, 29)], [ep("nu", "a", 1, 6)])).toEqual([]);
    expect(await abandoned([ep("undated", "a", 1, 2)], [ep("nu", "a", 1, 6)])).toEqual(["undated"]);
  });
  it("keeps the episode just before Next Up, also across a season's start", async () => {
    expect(await abandoned([ep("prev", "a", 1, 5, 90)], [ep("nu", "a", 1, 6)])).toEqual([]);
    expect(await abandoned([ep("finale", "a", 1, 10, 90)], [ep("nu", "a", 2, 1)])).toEqual([]);
    // Two seasons back is not just before.
    expect(await abandoned([ep("far", "a", 1, 10, 90)], [ep("nu", "a", 3, 1)])).toEqual(["far"]);
  });
  it("leaves an episode ahead of Next Up, Next Up's own episode, a show Next Up has nothing for, and films", async () => {
    expect(await abandoned([ep("ahead", "a", 2, 3, 90)], [ep("nu", "a", 1, 6)])).toEqual([]);
    expect(await abandoned([ep("nu", "a", 1, 6, 90)], [ep("nu", "a", 1, 6)])).toEqual([]);
    expect(await abandoned([ep("other", "b", 1, 1, 90)], [ep("nu", "a", 1, 6)])).toEqual([]);
    expect(await abandoned([{ Id: "film", Type: "Movie", UserData: {} }], [ep("nu", "a", 1, 6)])).toEqual([]);
  });
  it("measures from the first Next Up entry for a show", async () => {
    expect(await abandoned([ep("x", "a", 1, 3, 90)], [ep("nu1", "a", 1, 4), ep("nu2", "a", 1, 9)])).toEqual([]);
  });
});

describe("clearsAbandoned", () => {
  it("is off unless switched on", async () => {
    const { clearsAbandoned } = await import("../../src/continueWatching");
    expect(clearsAbandoned({})).toBe(false);
    expect(clearsAbandoned({ home_clear_abandoned: "yes" })).toBe(false);
    expect(clearsAbandoned({ home_clear_abandoned: true })).toBe(true);
  });
});
