// What an account that can't transcode sees: every choice that needs the server
// to convert is blurred, dead, and says why (ui.ts, views/settings.ts), and the
// logo that heads the app is drawn without a filter.
import { readFileSync } from "node:fs";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { fresh, mockJellyfin, signIn } from "../helpers/api";

const WHY = "Transcode Not Available";

async function boot(may: boolean) {
  const api = await signIn();
  mockJellyfin([[/\/Users\/Me$/, () => ({ Policy: { EnableVideoPlaybackTranscoding: may } })]]);
  await api.refreshTranscodeRights(true);
  return { api, ui: await import("../../src/ui") };
}

beforeEach(() => {
  fresh();
  localStorage.removeItem("aquarium.transcode-rights");
  document.body.innerHTML = "";
});

describe("choices that need the server to convert", () => {
  it("in a menu: blurred with the reason, and a click does nothing", async () => {
    const { ui } = await boot(false);
    const run = vi.fn();
    const b = ui.qualityButton("1080p · 8 Mbps", true, run) as HTMLButtonElement;
    expect(b.classList.contains("no-transcode")).toBe(true);
    expect(b.disabled).toBe(true);
    expect(b.querySelector(".nt-label")!.textContent).toBe("1080p · 8 Mbps");
    expect(b.querySelector(".nt-why")!.textContent).toBe(WHY);
    b.click();
    expect(run).not.toHaveBeenCalled();
    // The file as it is needs nothing from the server.
    const o = ui.qualityButton("Original", false, run) as HTMLButtonElement;
    expect(o.disabled).toBe(false);
    o.click();
    expect(run).toHaveBeenCalledTimes(1);
  });

  it("in a nested action menu too", async () => {
    const { ui } = await boot(false);
    const run = vi.fn();
    const menu = document.createElement("div");
    ui.fillMenu(menu, null, [{ label: "Original", run }, { label: "720p", converts: true, run }]);
    const locked = menu.querySelectorAll<HTMLButtonElement>("button.no-transcode");
    expect(locked).toHaveLength(1);
    expect(locked[0]!.textContent).toContain(WHY);
    locked[0]!.click();
    expect(run).not.toHaveBeenCalled();
  });

  it("in a list box and on a settings row", async () => {
    const { ui } = await boot(false);
    const opt = ui.qualityOption("5", "720p", true);
    expect(opt.disabled).toBe(true);
    expect(opt.textContent).toBe(`720p — ${WHY}`);
    expect(ui.qualityOption("0", "Original", false).disabled).toBe(false);
    const { convertingRow } = await import("../../src/views/settings");
    const row = document.createElement("div");
    row.innerHTML = '<div><div class="lbl">Test speed</div></div><input type="checkbox">';
    convertingRow(row);
    expect(row.classList.contains("no-transcode")).toBe(true);
    expect(row.querySelector("input")!.disabled).toBe(true);
    expect(row.textContent).toContain(WHY);
  });

  it("are all live for an account that may", async () => {
    const { ui } = await boot(true);
    const run = vi.fn();
    const b = ui.qualityButton("1080p", true, run) as HTMLButtonElement;
    b.click();
    expect(run).toHaveBeenCalledTimes(1);
    expect(b.className).toBe("");
    expect(ui.qualityOption("5", "720p", true).textContent).toBe("720p");
  });
});

describe("the logo", () => {
  it("is drawn with no SVG filter, which the webview rasterises at half size on a 2x screen", () => {
    const svg = readFileSync("public/aquarium-logo.svg", "utf8");
    expect(svg).toContain("<svg");
    expect(svg).not.toMatch(/\sfilter=/);
  });
});
