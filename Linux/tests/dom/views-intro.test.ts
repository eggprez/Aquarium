// The first-run intro (src/views/intro.ts): the Apple app's Intro, on the
// mock bridge. Quality, theme and Live TV edges are spies.
import { afterEach, describe, expect, it, vi } from "vitest";
import { flush, invokeCalls, onInvoke, signIn } from "../helpers/tauri";

vi.mock("../../src/playback", async (importOriginal) => {
  const real: any = await importOriginal();
  return {
    ...real,
    isAdaptiveEnabled: vi.fn(() => true),
    setAdaptiveEnabled: vi.fn(),
    holdQuality: vi.fn(),
    defaultBitrate: vi.fn(() => undefined),
  };
});
vi.mock("../../src/theme", () => ({
  getThemePref: vi.fn(() => "dark"),
  setThemePref: vi.fn(async () => {}),
}));

import * as playback from "../../src/playback";
import { modeAfterSkip, openIntro, shouldShowIntro, stepsFor } from "../../src/views/intro";

const pb = vi.mocked(playback);

const intro = (): HTMLElement => document.getElementById("intro")!;
const heading = (): string => intro().querySelector("h1")!.textContent ?? "";
const button = (label: string): HTMLButtonElement => {
  const b = [...intro().querySelectorAll<HTMLButtonElement>("button")].find((x) => x.textContent === label);
  if (!b) throw new Error(`no button "${label}"`);
  return b;
};

async function start(config: Record<string, any>, newcomer: boolean, me: any = { Policy: { EnableVideoPlaybackTranscoding: true } }) {
  const api = await signIn(config);
  onInvoke("jf_request", (args: any) =>
    args.path.startsWith("/Users/Me") ? { status: 200, body: me } : { status: 200, body: { Items: [], TotalRecordCount: 0 } }
  );
  const done = openIntro({ newcomer });
  await flush(20);
  return { api, done };
}

afterEach(() => {
  document.getElementById("intro")?.remove();
  localStorage.removeItem("aquarium.library-copy");
});

describe("the intro's plan", () => {
  it("has the Mac's screens for each mode", () => {
    expect(stepsFor(false)).toEqual(["mode", "quality", "languages", "seerr", "downloads"]);
    expect(stepsFor(true)).toEqual(["mode", "quality", "downloads", "languages", "appearance", "livetv", "seerr"]);
  });
  it("opens once per computer", () => {
    expect(shouldShowIntro({})).toBe(true);
    expect(shouldShowIntro({ intro_done: true })).toBe(false);
  });
  it("a skip leaves a newcomer basic and anyone else as they were", () => {
    expect(modeAfterSkip(true, false, true)).toBe(false);
    expect(modeAfterSkip(true, true, true)).toBe(true);
    expect(modeAfterSkip(false, false, true)).toBe(true);
  });
});

describe("the intro on screen", () => {
  it("a newcomer is welcomed on Basic and walks the five basic screens to Done", async () => {
    const { api, done } = await start({}, true);
    expect(heading()).toBe("Welcome to Aquarium");
    expect(intro().textContent).toContain("1 of 5");
    expect(intro().textContent).toContain("Aquarium makes the technical choices for you.");
    button("Continue").click();
    expect(heading()).toBe("Streaming quality");
    expect(intro().textContent).toContain("Your account can use transcoding on this server.");
    button("Continue").click();
    expect(heading()).toBe("Your language");
    const lang = intro().querySelector<HTMLSelectElement>("select")!;
    lang.value = "spa";
    lang.dispatchEvent(new Event("change"));
    expect(api.getConfig()).toMatchObject({ audio_lang: "spa", sub_lang: "spa" });
    button("Continue").click();
    expect(heading()).toBe("Requests with Seerr");
    button("Back").click();
    expect(heading()).toBe("Your language");
    button("Continue").click();
    button("Continue").click();
    expect(heading()).toBe("Downloads");
    button("Done").click();
    await done;
    expect(document.getElementById("intro")).toBeNull();
    expect(api.getConfig()).toMatchObject({ intro_done: true, settings_advanced_mode: false });
  });

  it("choosing Advanced brings its seven screens, with quality, theme and Live TV source", async () => {
    const { api, done } = await start({}, true);
    const adv = intro().querySelector<HTMLInputElement>('input[type=radio][value="advanced"]')!;
    adv.checked = true;
    adv.dispatchEvent(new Event("change"));
    expect(intro().textContent).toContain("1 of 7");
    expect(intro().textContent).toContain("Every setting is yours to change.");
    button("Continue").click();
    const q = intro().querySelector<HTMLSelectElement>("select")!;
    q.value = "direct";
    q.dispatchEvent(new Event("change"));
    expect(pb.holdQuality).toHaveBeenCalledWith(undefined);
    for (const h of ["Downloads", "Languages", "Appearance", "Live TV", "Requests with Seerr"]) {
      button("Continue").click();
      expect(heading()).toBe(h);
    }
    button("Done").click();
    await done;
    expect(api.getConfig()).toMatchObject({ intro_done: true });
    expect(api.getConfig().settings_advanced_mode).not.toBe(false);
  });

  it("says so when the account can't transcode", async () => {
    await start({}, true, { Policy: { EnableVideoPlaybackTranscoding: false } });
    button("Continue").click();
    await flush(10);
    expect(intro().textContent).toContain("Your account can't use transcoding on this server");
  });

  it("someone updating is asked on the mode they have, and a skip changes nothing", async () => {
    const { api, done } = await start({}, false);
    expect(heading()).toBe("Set up Aquarium your way");
    expect(intro().textContent).toContain("1 of 7");
    button("Skip Setup").click();
    await done;
    expect(api.getConfig().intro_done).toBe(true);
    expect(api.getConfig().settings_advanced_mode).not.toBe(false);
    expect(invokeCalls("config_save").some((c: any) => c.args.cfg.settings_own_advanced)).toBe(false);
  });
});
