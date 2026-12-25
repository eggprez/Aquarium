// src/downloadVersions.ts: which version of a title to download. What there is
// to ask, for one title and for a batch, and the item put in the one chosen.
import { describe, expect, it } from "vitest";
import {
  inNotedVersion,
  inVersion,
  versionChoices,
  versionLabel,
  versionUnasked,
  versionedQuality,
  versionsOf,
} from "../../src/downloadVersions";

const source = (id: string, name: string | null, height = 0, extra: Record<string, any> = {}): any => ({
  Id: id,
  Name: name,
  RunTimeTicks: 100,
  MediaStreams: height ? [{ Type: "Video", Height: height, Width: Math.round((height * 16) / 9) }] : [],
  ...extra,
});
const title = (id: string, ...sources: any[]): any => ({ Id: id, Type: "Movie", RunTimeTicks: 100, MediaSources: sources });
const labels = (items: any[]): string[] => versionChoices(items).map((c) => c.label);

describe("one title", () => {
  const film = title("f", source("a", "4K HDR", 2160), source("b", "1080p", 1080, { RunTimeTicks: 90 }));

  it("asks nothing for one version, for none, or for music and audiobooks", () => {
    expect(versionChoices([title("f", source("a", "4K HDR"))])).toEqual([]);
    expect(versionChoices([{ Id: "f", Type: "Movie" }])).toEqual([]);
    for (const Type of ["Audio", "AudioBook"]) expect(versionsOf({ ...film, Type })).toEqual([]);
    expect(versionUnasked([title("f", source("a", "4K HDR"))])).toBe(false);
  });

  it("offers each version by the server's name, else its container", () => {
    expect(labels([film])).toEqual(["4K HDR", "1080p"]);
    expect(versionLabel({ Id: "x", Container: "mkv" })).toBe("MKV");
    expect(versionLabel({ Id: "x" })).toBe("Version");
  });

  it("puts the one chosen first, with its length, and leaves the item alone", () => {
    const chosen = inVersion(film, versionChoices([film])[1]!);
    expect(chosen.MediaSources.map((m: any) => m.Id)).toEqual(["b", "a"]);
    expect(chosen).toMatchObject({ Id: "f", RunTimeTicks: 90, DownloadVersion: "1080p" });
    expect(versionUnasked([chosen])).toBe(false);
    expect(film.MediaSources[0].Id).toBe("a");
    expect(film.DownloadVersion).toBeUndefined();
    expect(versionUnasked([film])).toBe(true);
  });

  it("tells two versions of one name apart by their ids", () => {
    const twins = title("f", source("a", "1080p"), source("b", "1080p"));
    expect(inVersion(twins, versionChoices([twins])[1]!).MediaSources[0].Id).toBe("b");
  });
});

describe("a batch", () => {
  it("offers each name found once, and an episode without the one chosen keeps its first", () => {
    const eps = [
      title("1", source("1a", "4K"), source("1b", "1080p")),
      title("2", source("2a", "1080p"), source("2b", "4K")),
      title("3", source("3a", "Only")),
      title("4", source("4a", "1080p"), source("4b", "Remux")),
    ];
    expect(labels(eps)).toEqual(["4K", "1080p", "Remux"]);
    const got = eps.map((e) => inVersion(e, versionChoices(eps)[0]!));
    expect(got.map((e) => e.MediaSources[0].Id)).toEqual(["1a", "2b", "3a", "4a"]);
    expect(got.map((e) => e.DownloadVersion)).toEqual(["4K", "4K", undefined, "1080p"]);
  });

  it("offers picture sizes when no two episodes share a name", () => {
    const eps = [
      title("1", source("1a", "Show S01E01 x265", 2160), source("1b", "Show S01E01 web", 1080)),
      title("2", source("2a", "Show S01E02 web", 1080), source("2b", "Show S01E02 x265", 2160)),
    ];
    expect(labels(eps)).toEqual(["4K", "1080p"]);
    expect(eps.map((e) => inVersion(e, versionChoices(eps)[0]!).MediaSources[0].Id)).toEqual(["1a", "2b"]);
  });

  it("falls back to the names when the sizes say nothing either", () => {
    const eps = [title("1", source("1a", "A", 1080), source("1b", "B", 1080)), title("2", source("2a", "C"), source("2b", "D"))];
    expect(labels(eps)).toEqual(["A", "B", "C", "D"]);
  });

  it("offers the only episode with several versions its names", () => {
    expect(labels([title("1", source("1a", "X")), title("2", source("2a", "Cut A", 2160), source("2b", "Cut B", 1080))])).toEqual([
      "Cut A",
      "Cut B",
    ]);
  });
});

describe("a noted version", () => {
  const film = title("f", source("a", "4K"), source("b", "1080p"));

  it("is found by id, else by name; none noted is the first; one that has gone is nothing", () => {
    expect(inNotedVersion(film, "b", "1080p").MediaSources[0].Id).toBe("b");
    expect(inNotedVersion(film, "old-id", "1080p").MediaSources[0].Id).toBe("b");
    expect(inNotedVersion(film, null, null)).toBe(film);
    expect(inNotedVersion(film, "zz", "Remux")).toBeNull();
  });

  it("goes in front of the quality on a row", () => {
    expect(versionedQuality("1080p", "Original quality")).toBe("1080p · Original quality");
    expect(versionedQuality(undefined, "Original quality")).toBe("Original quality");
  });
});
