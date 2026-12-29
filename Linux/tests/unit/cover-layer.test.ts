// Regression: a one-pixel line of the last song's cover stayed down the right
// side of Now Playing's. jsdom can't paint, so this only holds the rule that
// cures it in place; the picture itself is on the manual checklist.
import { readFileSync } from "node:fs";
import { expect, it } from "vitest";

it("gives Now Playing's cover a layer of its own", () => {
  const css = readFileSync("src/music.css", "utf8");
  const rule = css.match(/^\.np-cover \{[^}]*\}/m)![0];
  expect(rule).toMatch(/will-change:\s*transform/);
});
