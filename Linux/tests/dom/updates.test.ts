// The updater's row in Settings and the daily look (src/updates.ts).
import { beforeEach, describe, expect, it, vi } from "vitest";
import { emitEvent, flush, invokeCalls, onInvoke, signIn } from "../helpers/tauri";

const FOUND = { current: "1.0.0", latest: "9.1.0", available: true, size: 19_000_000, installable: true, page: "https://github.com/eggprez/Aquarium/releases/latest" };

let updates: typeof import("../../src/updates");
let row: HTMLElement;

const line = (): string => row.querySelector(".sub")!.textContent!;
const buttons = (): string[] => [...row.querySelectorAll("button")].map((b) => b.textContent!);
const press = async (label: string): Promise<void> => {
  [...row.querySelectorAll("button")].find((b) => b.textContent === label)!.click();
  await flush(20);
};
const toasts = (): string => document.getElementById("toasts")!.textContent!;

async function open(): Promise<void> {
  const settings = await import("../../src/views/settings");
  row = updates.updateRow(settings.row);
  document.body.append(row);
}

beforeEach(async () => {
  // The state outlives the page, so each test takes a fresh copy of it.
  vi.resetModules();
  localStorage.clear();
  document.body.innerHTML = '<div id="toasts"></div>';
  const api = await signIn({});
  onInvoke("jf_ping", true);
  await api.checkOnline();
  updates = await import("../../src/updates");
  await open();
});

describe("the Updates row", () => {
  it("asks nobody until the button is pressed, then says this is the latest", async () => {
    onInvoke("update_check", { ...FOUND, available: false });
    expect(buttons()).toEqual(["Check for Updates"]);
    expect(invokeCalls("update_check")).toHaveLength(0);
    await press("Check for Updates");
    expect(line()).toBe("You have the latest version.");
    expect(buttons()).toEqual(["Check Again"]);
  });

  it("shows why a check failed and tries again", async () => {
    onInvoke("update_check", () => Promise.reject("Couldn't reach GitHub"));
    await press("Check for Updates");
    expect(line()).toBe("Couldn't reach GitHub");
    onInvoke("update_check", FOUND);
    await press("Try Again");
    expect(line()).toContain("Version 9.1.0 is available (19 MB)");
  });

  it("downloads, installs and offers the restart, also after Settings was left and opened again", async () => {
    let finish!: (v: string) => void;
    onInvoke("update_check", FOUND);
    onInvoke("update_install", () => new Promise<string>((r) => (finish = r)));
    onInvoke("update_restart", null);
    await press("Check for Updates");
    expect(buttons()).toEqual(["What's New", "Install"]);
    await press("Install");
    emitEvent("update-progress", { done: 50, total: 200 });
    expect(line()).toBe("Downloading version 9.1.0: 25%");
    expect(row.querySelector("button")!.disabled).toBe(true);
    row.remove();
    await open();
    emitEvent("update-progress", { done: 200, total: 200 });
    expect(line()).toBe("Installing version 9.1.0…");
    finish("9.1.0");
    await flush(20);
    expect(line()).toContain("Version 9.1.0 is installed");
    expect(invokeCalls("update_restart")).toHaveLength(0);
    // A look for updates now would only find the version that's waiting.
    await updates.checkForUpdate();
    expect(buttons()).toEqual(["Restart Now"]);
    await press("Restart Now");
    expect(invokeCalls("update_restart")).toHaveLength(1);
  });

  it("keeps the update on offer when the password prompt is closed", async () => {
    onInvoke("update_check", FOUND);
    onInvoke("update_install", () => Promise.reject("The update wasn't installed: the password prompt was closed"));
    await press("Check for Updates");
    await press("Install");
    expect(line()).toContain("prompt was closed");
    expect(toasts()).toContain("prompt was closed");
    expect(buttons()).toEqual(["What's New", "Try Again"]);
  });

  it("points a copy that isn't the package at the download page", async () => {
    onInvoke("update_check", { ...FOUND, installable: false });
    onInvoke("open_web_link", null);
    await press("Check for Updates");
    expect(buttons()).toEqual(["Open Download Page"]);
    await press("Open Download Page");
    expect(invokeCalls("open_web_link")[0].args.url).toBe(FOUND.page);
  });
});

describe("the daily look", () => {
  it("is off until turned on", async () => {
    onInvoke("update_check", FOUND);
    await updates.dailyUpdateCheck();
    expect(invokeCalls("update_check")).toHaveLength(0);
  });

  it("tells of a new version, once a day", async () => {
    await signIn({ update_auto_check: true });
    onInvoke("update_check", FOUND);
    await updates.dailyUpdateCheck();
    expect(toasts()).toContain("Aquarium 9.1.0 is available");
    await updates.dailyUpdateCheck();
    expect(invokeCalls("update_check")).toHaveLength(1);
    localStorage.setItem("aquarium.update-checked-at", String(Date.now() - 25 * 3600 * 1000));
    await updates.dailyUpdateCheck();
    expect(invokeCalls("update_check")).toHaveLength(2);
  });

  it("says nothing when there is no news or no answer", async () => {
    await signIn({ update_auto_check: true });
    onInvoke("update_check", () => Promise.reject("Couldn't reach GitHub"));
    await updates.dailyUpdateCheck();
    onInvoke("update_check", { ...FOUND, available: false });
    await updates.dailyUpdateCheck();
    expect(toasts()).toBe("");
  });
});
