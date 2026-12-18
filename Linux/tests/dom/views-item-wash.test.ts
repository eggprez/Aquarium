// The wash under a title page's header (src/views/item.ts detailWash), the
// Mac and iPad's blurred backdrop: drawn from the image's BlurHash, which
// jsdom can't decode (no canvas), so the decoder is a stand-in here.
import { describe, expect, it, vi } from "vitest";
import { $, episode, mount, movie } from "../helpers/views-core-item";

vi.mock("../../src/blurhash", () => ({
  blurhashUrl: (hash: string | null | undefined) => (hash ? `data:image/png;base64,${hash}` : null),
}));
vi.mock("../../src/playback", async (importOriginal) => {
  const real = await importOriginal<typeof import("../../src/playback")>();
  return { ...real, playItem: vi.fn(async () => {}) };
});

const HASH = "LEHV6nWB2yk8pyo0adR*.7kCMdnj";

describe("the wash under the header", () => {
  it("is the backdrop's BlurHash, still, in its own clipping frame", async () => {
    const { view, root } = await mount({
      item: movie({ BackdropImageTags: ["b1"], ImageBlurHashes: { Backdrop: { b1: HASH }, Primary: { p1: "Lposter" } } }),
    });
    await view.renderItem(root, "m1");
    const wash = $<HTMLElement>(".detail-hero.washed > .detail-backdrop-clip > .detail-wash", root)!;
    expect(wash.style.backgroundImage).toContain(HASH);
    expect(wash.getAttribute("aria-hidden")).toBe("true");
    // No moving picture behind it any more.
    expect($(".detail-backdrop", root)).toBeNull();
    const content = document.getElementById("content");
    if (content) {
      Object.defineProperty(content, "scrollTop", { value: 200, configurable: true });
      content.dispatchEvent(new Event("scroll"));
    }
    expect(wash.style.transform).toBe("");
  });

  it("an episode takes its show's, which the server lists under the episode", async () => {
    const { view, root } = await mount({
      item: episode(2, 4, {
        Id: "ep1",
        ParentBackdropItemId: "s1",
        ParentBackdropImageTags: ["sb9"],
        ImageBlurHashes: { Backdrop: { sb9: HASH } },
      }),
    });
    await view.renderItem(root, "ep1");
    expect($<HTMLElement>(".detail-wash", root)!.style.backgroundImage).toContain(HASH);
  });

  it("falls back to the poster's, and is left out when there is neither", async () => {
    const { view, root } = await mount({
      item: movie({ Id: "m7", BackdropImageTags: [], ImageTags: { Primary: "p1" }, ImageBlurHashes: { Primary: { p1: "Lposterhash" } } }),
    });
    await view.renderItem(root, "m7");
    expect($<HTMLElement>(".detail-wash", root)!.style.backgroundImage).toContain("Lposterhash");

    const bare = await mount({ item: movie({ Id: "m8", BackdropImageTags: [], ImageBlurHashes: undefined }) });
    await bare.view.renderItem(bare.root, "m8");
    expect($(".detail-wash", bare.root)).toBeNull();
    expect($(".detail-hero", bare.root)!.classList.contains("washed")).toBe(false);
  });
});
