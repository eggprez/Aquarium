// src/downloadQueue.ts: what a failure means, whose an entry is, and how an
// entry is written down.
import { describe, expect, it } from "vitest";
import { heldReason, isHeldFor, isSignInRefused, itemForQueue, mayBeOutage } from "../../src/downloadQueue";

describe("mayBeOutage", () => {
  it("is true for what a server that is away causes", () => {
    for (const m of [
      "request failed: connection refused",
      "stream error: connection reset — trying again",
      "stalled: nothing for 90 seconds",
      "server returned 503 Service Unavailable — trying again",
    ])
      expect(mayBeOutage(m), m).toBe(true);
  });

  it("is false for what is wrong with the download itself", () => {
    for (const m of ["server returned 404 Not Found", "server returned 403 Forbidden", "No space left on device", "", undefined])
      expect(mayBeOutage(m), String(m)).toBe(false);
  });
});

it("isSignInRefused is a 401 and nothing else", () => {
  expect(isSignInRefused("server returned 401 Unauthorized")).toBe(true);
  expect(isSignInRefused("server returned 403 Forbidden")).toBe(false);
  expect(isSignInRefused(undefined)).toBe(false);
});

describe("whose an entry is", () => {
  it("holds it for anyone but its owner, and an old one with no owner for nobody", () => {
    expect(isHeldFor({ owner: "a" }, "a")).toBe(false);
    expect(isHeldFor({ owner: "a" }, "b")).toBe(true);
    expect(isHeldFor({ owner: "a" }, undefined)).toBe(true);
    expect(isHeldFor({}, "b")).toBe(false);
  });

  it("names the account when it is known", () => {
    expect(heldReason({ owner: "a", ownerName: "Ann" })).toBe("Waiting for Ann, who asked for it");
    expect(heldReason({ owner: "a" })).toBe("Waiting for the account that asked for it");
  });
});

describe("itemForQueue", () => {
  it("keeps what starting the download reads and drops the rest", () => {
    const audio = [1, 2].map((Index) => ({ Type: "Audio", Index, Language: "eng" }));
    const slim = itemForQueue({
      Id: "e1",
      Name: "Pilot",
      SeriesId: "s",
      RunTimeTicks: 5,
      ImageTags: { Primary: "t" },
      People: [{ Name: "Someone" }],
      Chapters: [{}],
      UserData: { PlaybackPositionTicks: 7, Played: false, Key: "k" },
      MediaSources: [{ Id: "m", Size: 9, Container: "mkv", MediaStreams: [{ Type: "Video" }, ...audio, { Type: "Subtitle" }] }],
    });
    expect(slim).toEqual({
      Id: "e1",
      Name: "Pilot",
      SeriesId: "s",
      RunTimeTicks: 5,
      ImageTags: { Primary: "t" },
      UserData: { PlaybackPositionTicks: 7, Played: false },
      MediaSources: [{ Id: "m", Size: 9, Container: "mkv", DefaultAudioStreamIndex: undefined, MediaStreams: audio }],
    });
  });

  it("keeps which of several versions was chosen, and nothing for a title with one", () => {
    const two = [{ Id: "b", Name: "1080p" }, { Id: "a", Name: "4K" }];
    const slim = itemForQueue({ Id: "x", DownloadVersion: "1080p", MediaSources: two });
    expect(slim.DownloadVersion).toBe("1080p");
    expect(slim.MediaSources.map((m: any) => m.Id)).toEqual(["b"]);
    // Written down again, it says the same.
    expect(itemForQueue(slim)).toEqual(slim);
    expect(itemForQueue({ Id: "x", MediaSources: two }).DownloadVersion).toBe("1080p");
    expect(itemForQueue({ Id: "x", MediaSources: [two[0]] }).DownloadVersion).toBeUndefined();
  });

  it("copes with an item that has nothing", () => {
    expect(itemForQueue({ Id: "x" })).toEqual({ Id: "x" });
    expect(itemForQueue(null)).toEqual({});
  });
});
