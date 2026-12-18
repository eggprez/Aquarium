// src/noPicture.ts: telling a stream with no picture from one still opening.
import { describe, expect, it } from "vitest";
import { expectsPicture, noPictureDetail, NoPictureWatch, NO_PICTURE_AFTER_S } from "../../src/noPicture";

describe("expectsPicture", () => {
  it("is false for music, audiobooks and radio, true for films, episodes, channels and downloads", () => {
    expect(expectsPicture({ Type: "Audio" })).toBe(false);
    expect(expectsPicture({ Type: "AudioBook" })).toBe(false);
    expect(expectsPicture({ MediaType: "Audio", Type: "Recording" })).toBe(false);
    expect(expectsPicture({ Type: "TvChannel", ChannelType: "Radio" })).toBe(false);
    expect(expectsPicture({ type: "Audio" })).toBe(false);
    expect(expectsPicture(null)).toBe(false);
    expect(expectsPicture({ Type: "Movie" })).toBe(true);
    expect(expectsPicture({ Type: "Episode" })).toBe(true);
    expect(expectsPicture({ Id: "c1", StreamUrl: "u" })).toBe(true);
    expect(expectsPicture({ type: "Movie" })).toBe(true);
  });
});

describe("noPictureDetail", () => {
  it("says sound only with no video track, and names the codec of one that won't decode", () => {
    expect(noPictureDetail([{ type: "audio" }])).toBe("There is no video track in it: the source is sending sound only.");
    expect(noPictureDetail([{ type: "video", codec: "mpeg2video" }])).toMatch(/^Its video \(MPEG2VIDEO\) couldn't be decoded/);
    // Cover art is not a picture track.
    expect(noPictureDetail([{ type: "video", codec: "mjpeg", albumart: true }])).toMatch(/sound only/);
    expect(noPictureDetail(undefined as any)).toMatch(/sound only/);
  });
});

describe("NoPictureWatch", () => {
  it(`fires once after ${NO_PICTURE_AFTER_S} s of playing time with no video output`, () => {
    const w = new NoPictureWatch(true);
    const fired: number[] = [];
    for (let t = 0; t <= 12; t++) if (w.feed({ position: t })) fired.push(t);
    expect(fired).toEqual([8]);
  });

  it("does not count paused or buffering time, or a seek", () => {
    const w = new NoPictureWatch(true);
    for (let t = 0; t <= 20; t++) expect(w.feed({ position: t, paused: true })).toBe(false);
    for (let t = 20; t <= 40; t++) expect(w.feed({ position: t, buffering: true })).toBe(false);
    expect(w.feed({ position: 500 })).toBe(false);
    expect(w.feed({ position: 506 })).toBe(false);
  });

  it("stands down for good once the picture is up, and never watches what has no picture", () => {
    const w = new NoPictureWatch(true);
    w.feed({ position: 0, vo_configured: true });
    let any = false;
    for (let t = 1; t <= 20; t++) any ||= w.feed({ position: t });
    expect(any).toBe(false);
    const music = new NoPictureWatch(false);
    for (let t = 0; t <= 20; t++) any ||= music.feed({ position: t });
    expect(any).toBe(false);
  });
});
