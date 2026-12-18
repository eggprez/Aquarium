// src/thumbSize.ts: the grids' poster size, the Mac app's View ▸ Bigger,
// Smaller and Actual Size (MacViewOptions): its range, its steps, kept on
// this machine and applied as --thumb-scale.
import { beforeEach, describe, expect, it, vi } from "vitest";

let t: typeof import("../../src/thumbSize");
const scale = (): string => document.documentElement.style.getPropertyValue("--thumb-scale");

beforeEach(async () => {
  vi.resetModules();
  localStorage.clear();
  document.documentElement.style.removeProperty("--thumb-scale");
  t = await import("../../src/thumbSize");
});

describe("thumbSize", () => {
  it("is 1 when never set, or when what was saved isn't a size", () => {
    expect(t.thumbSize()).toBe(1);
    localStorage.setItem("aquarium.thumb-size", "banana");
    expect(t.thumbSize()).toBe(1);
    localStorage.setItem("aquarium.thumb-size", "-2");
    expect(t.thumbSize()).toBe(1);
  });

  it("reads a saved size back, clamped to 0.6–1.6", () => {
    localStorage.setItem("aquarium.thumb-size", "9");
    expect(t.thumbSize()).toBe(1.6);
    localStorage.setItem("aquarium.thumb-size", "0.1");
    expect(t.thumbSize()).toBe(0.6);
    localStorage.setItem("aquarium.thumb-size", "1.3");
    expect(t.thumbSize()).toBe(1.3);
  });
});

describe("Bigger, Smaller and Actual Size", () => {
  it("step by 0.15, stop at the ends, and seven presses each way land on exactly 1", () => {
    const up: number[] = [];
    for (let i = 0; i < 8; i++) up.push(t.bigger());
    expect(up.slice(0, 4)).toEqual([1.15, 1.3, 1.45, 1.6]);
    expect(up.at(-1)).toBe(1.6);
    expect(t.canGrow()).toBe(false);
    for (let i = 0; i < 4; i++) t.smaller();
    expect(t.thumbSize()).toBe(1);
    for (let i = 0; i < 9; i++) t.smaller();
    expect(t.thumbSize()).toBe(0.6);
    expect(t.canShrink()).toBe(false);
    expect(t.actualSize()).toBe(1);
  });

  it("snaps a slider value back onto the steps", () => {
    t.setThumbSize(1.07);
    expect(t.bigger()).toBe(1.15);
    t.setThumbSize(1.07);
    expect(t.smaller()).toBe(0.85);
  });

  it("saves, applies --thumb-scale and tells the page", () => {
    const seen: number[] = [];
    document.addEventListener(t.THUMB_EVENT, (e) => seen.push((e as CustomEvent).detail));
    t.setThumbSize(1.3);
    expect(localStorage.getItem("aquarium.thumb-size")).toBe("1.3");
    expect(scale()).toBe("1.3");
    expect(seen).toEqual([1.3]);
  });

  it("applyThumbSize puts the saved size on the page at start", () => {
    localStorage.setItem("aquarium.thumb-size", "0.75");
    t.applyThumbSize();
    expect(scale()).toBe("0.75");
  });
});
