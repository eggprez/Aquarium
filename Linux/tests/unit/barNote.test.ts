// src/barNote.ts: the player bar's state-badge note. Flashed notes go after a
// moment; a quality move's note stays until the stream it announces shows.
import { describe, expect, it } from "vitest";
import { BarNote, FLASH_MS, MOVE_MAX_MS, MOVE_MIN_MS } from "../../src/barNote";

function note(): { n: BarNote; advance: (ms: number) => void } {
  let t = 5_000_000;
  return { n: new BarNote(() => t), advance: (ms) => (t += ms) };
}

describe("BarNote", () => {
  it("a flashed note goes after its moment", () => {
    const { n, advance } = note();
    n.flash("Subtitles off");
    expect(n.showing).toBe(true);
    expect(n.text).toBe("Subtitles off");
    advance(FLASH_MS);
    expect(n.showing).toBe(false);
  });

  it("a move's note stays while the new stream opens, however long", () => {
    const { n, advance } = note();
    n.holdForMove("Buffering — switching to 5 Mbps · 720p");
    n.streamStarted();
    n.status({ active: true, position: 600 });
    for (let i = 0; i < 20; i++) {
      advance(1000);
      expect(n.status({ active: true, position: 600, buffering: i < 10 })).toBe(false);
    }
    expect(n.held).toBe(true);
    expect(n.showing).toBe(true);
  });

  it("goes once the picture moves, after at least three seconds", () => {
    const { n, advance } = note();
    n.holdForMove("Connection looks steady — back to 18 Mbps · 1440p");
    n.streamStarted();
    n.status({ active: true, position: 600 });
    advance(1000);
    expect(n.status({ active: true, position: 601 })).toBe(true);
    expect(n.showing).toBe(true);
    advance(MOVE_MIN_MS - 1000);
    expect(n.showing).toBe(false);
  });

  it("a stream that took longer than three seconds lets it go at once", () => {
    const { n, advance } = note();
    n.holdForMove("x");
    n.streamStarted();
    n.status({ active: true, position: 0 });
    advance(8000);
    n.status({ active: true, position: 2 });
    expect(n.showing).toBe(false);
  });

  it("ticks before the move's stream has started don't count", () => {
    const { n, advance } = note();
    n.holdForMove("x");
    n.status({ active: true, position: 10 });
    advance(1000);
    expect(n.status({ active: true, position: 20 })).toBe(false);
    expect(n.held).toBe(true);
  });

  it("paused by the viewer once open counts as shown", () => {
    const { n } = note();
    n.holdForMove("x");
    n.streamStarted();
    n.status({ active: true, position: 50 });
    expect(n.status({ active: true, position: 50, paused: true })).toBe(true);
  });

  it("a stream that never shows lets it go after a minute", () => {
    const { n, advance } = note();
    n.holdForMove("x");
    n.streamStarted();
    advance(MOVE_MAX_MS);
    expect(n.showing).toBe(false);
  });

  it("a flash replaces a held note, and clear empties it", () => {
    const { n } = note();
    n.holdForMove("x");
    n.flash("+10 s");
    expect(n.held).toBe(false);
    expect(n.text).toBe("+10 s");
    n.clear();
    expect(n.showing).toBe(false);
  });
});
