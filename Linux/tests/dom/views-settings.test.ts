// The Settings page (src/views/settings.ts), drawn into jsdom with the real
// api.ts and ui.ts behind it on the mock bridge. What a setting does once
// saved belongs to other modules, so those edges are spies: the playback
// controls (setLiveSetting, setProp, adaptive quality, the download queue),
// the Live TV line-up and source cache, and the theme.
import { beforeEach, describe, expect, it, vi } from "vitest";
import { flush, invokeCalls, onInvoke, onInvokes, signIn } from "../helpers/tauri";

vi.mock("../../src/playback", async (importOriginal) => {
  const real: any = await importOriginal();
  return {
    ...real,
    isAdaptiveEnabled: vi.fn(() => true),
    adaptiveWanted: vi.fn(() => true),
    setAdaptiveEnabled: vi.fn(),
    holdQuality: vi.fn(),
    defaultBitrate: vi.fn(() => undefined),
    setLiveSetting: vi.fn(),
    downloadPrefsChanged: vi.fn(),
    playSyncTest: vi.fn(async () => {}),
    playerCtl: { ...real.playerCtl, setProp: vi.fn(async () => {}) },
  };
});

vi.mock("../../src/lineup", () => ({
  cachedLineup: vi.fn(() => undefined),
  loadLineup: vi.fn(async () => []),
  refreshNow: vi.fn(async () => []),
}));

vi.mock("../../src/iptv", async (importOriginal) => {
  const real: any = await importOriginal();
  return {
    ...real,
    isCustom: vi.fn(() => false),
    lastRead: vi.fn(() => null),
    describe: vi.fn(async () => ({ channels: 0, matched: 0, programs: 0 })),
    invalidate: vi.fn(),
  };
});

vi.mock("../../src/theme", () => ({
  getThemePref: vi.fn(() => "dark"),
  setThemePref: vi.fn(async () => {}),
}));

import * as playback from "../../src/playback";
import * as lineup from "../../src/lineup";
import * as iptv from "../../src/iptv";
import * as theme from "../../src/theme";
import { renderSettings } from "../../src/views/settings";

const pb = vi.mocked(playback);
const ln = vi.mocked(lineup);
const tv = vi.mocked(iptv);
const th = vi.mocked(theme);

const settle = (): Promise<void> => flush(60);

let root: HTMLElement;
let onLogout: ReturnType<typeof vi.fn>;

interface World {
  config?: Record<string, any>;
  info?: Record<string, any>;
  accounts?: any[] | (() => any);
  devices?: any[] | (() => any);
}

async function mount(world: World = {}): Promise<HTMLElement> {
  const api = await signIn(world.config ?? {});
  // api.ts keeps its offline flag across tests; start every page online.
  onInvoke("jf_ping", true);
  await api.checkOnline();
  onInvokes({
    app_info: () => world.info ?? { version: "1.2.3", mpv: "mpv 0.41.0", downloads_dir: "/home/u/Videos/Aquarium" },
    accounts_list: () => (typeof world.accounts === "function" ? world.accounts() : world.accounts ?? []),
    audio_devices: () => (typeof world.devices === "function" ? world.devices() : world.devices ?? []),
  });
  root = document.createElement("div");
  root.id = "content";
  document.body.append(root);
  onLogout = vi.fn();
  await renderSettings(root, onLogout);
  await settle();
  return root;
}

/** One of the page's panes: the id is what follows `#/settings/`. */
function pane(id: string): HTMLElement {
  const p = root.querySelector<HTMLElement>(`#settings-pane-${id}`);
  if (!p) throw new Error(`no pane "${id}"`);
  return p;
}

/** A block by its heading. Several panes have a block of the same name
 *  (Language, Appearance, Playing), so those are asked for with their pane. */
function block(title: string, paneId?: string): HTMLElement {
  const within: ParentNode = paneId ? pane(paneId) : root;
  const b = [...within.querySelectorAll<HTMLElement>(".settings-block")].find((x) => x.querySelector("h3")?.textContent === title);
  if (!b) throw new Error(`no block "${title}"`);
  return b;
}

function blockTitles(paneId: string): (string | null)[] {
  return [...pane(paneId).querySelectorAll(".settings-block > h3")].map((h) => h.textContent);
}

/** The row whose label is `label`, anywhere on the page (or in `within`). */
function rowNamed(label: string, within: ParentNode = root): HTMLElement {
  const lbl = [...within.querySelectorAll<HTMLElement>(".settings-row .lbl")].find((l) => l.textContent === label);
  if (!lbl) throw new Error(`no row "${label}"`);
  return lbl.closest(".settings-row") as HTMLElement;
}

/** Video › Streaming quality. */
function videoQuality(): HTMLSelectElement {
  return rowNamed("Streaming quality", pane("video")).querySelector("select")!;
}

function selectIn(label: string): HTMLSelectElement {
  return rowNamed(label).querySelector("select")!;
}

/** The on/off switch in the row named `label`: a checkbox with the switch role. */
function switchIn(label: string): HTMLInputElement {
  const input = rowNamed(label).querySelector<HTMLInputElement>('input[type=checkbox][role="switch"]');
  if (!input) throw new Error(`no switch in "${label}"`);
  return input;
}

function flip(input: HTMLInputElement, on: boolean): void {
  input.checked = on;
  input.dispatchEvent(new Event("change", { bubbles: true }));
}

/** The radio buttons of a segmented control, by value. */
function segments(label: string): Record<string, HTMLInputElement> {
  const group = rowNamed(label).querySelector('[role="radiogroup"]');
  if (!group) throw new Error(`no segmented control in "${label}"`);
  return Object.fromEntries([...group.querySelectorAll<HTMLInputElement>("input[type=radio]")].map((r) => [r.value, r]));
}

function pick(select: HTMLSelectElement, value: string): void {
  select.value = value;
  select.dispatchEvent(new Event("change", { bubbles: true }));
}

function button(text: string, within: ParentNode = root): HTMLButtonElement {
  const b = [...within.querySelectorAll<HTMLButtonElement>("button")].find((x) => x.textContent === text);
  if (!b) throw new Error(`no button "${text}"`);
  return b;
}

function dialogButton(text: string): HTMLButtonElement {
  return button(text, document.querySelector(".dialog")!);
}

function toasts(): string[] {
  return [...document.querySelectorAll("#toasts > *")].map((t) => t.textContent ?? "");
}

/** The config patches saved through `config_save`, in order. */
function saved(): Record<string, any>[] {
  return invokeCalls("config_save").map((c) => c.args.cfg);
}

function deferred<T = any>(): { promise: Promise<T>; resolve: (v: T) => void } {
  let resolve!: (v: T) => void;
  const promise = new Promise<T>((r) => (resolve = r));
  return { promise, resolve };
}

beforeEach(() => {
  vi.clearAllMocks();
  document.body.innerHTML = '<div id="toasts"></div>';
  pb.isAdaptiveEnabled.mockReturnValue(true);
  pb.adaptiveWanted.mockReturnValue(true);
  tv.isCustom.mockReturnValue(false);
  tv.lastRead.mockReturnValue(null);
  ln.cachedLineup.mockReturnValue(undefined);
  th.getThemePref.mockReturnValue("dark");
  // The page opens on the pane last looked at, and on the one in the address.
  localStorage.removeItem("aquarium.settings-pane");
  history.replaceState(null, "", "#/settings");
});

describe("page", () => {
  it("draws every pane, with its blocks in order", async () => {
    await mount();
    expect(root.querySelector("h1")!.textContent).toBe("Settings");
    expect([...root.querySelectorAll('[role="tablist"] [role="tab"]')].map((t) => t.textContent)).toEqual([
      "General",
      "Account",
      "Video",
      "Audio",
      "Subtitles",
      "Music",
      "Live TV",
      "Storage",
    ]);
    expect([...root.querySelectorAll(".settings-pane")].map((p) => p.id)).toEqual(
      ["general", "account", "video", "audio", "subtitles", "music", "livetv", "storage"].map((id) => `settings-pane-${id}`)
    );
    expect(blockTitles("general")).toEqual(["Appearance", "Home", "Next Up", "Keyboard", "About", "Mode"]);
    expect(blockTitles("account")).toEqual(["Accounts", "Server", "Requests", "Quick Connect", "Sign out"]);
    expect(blockTitles("video")).toEqual(["Quality", "Picture", "Player", "Playing"]);
    expect(blockTitles("audio")).toEqual(["Language", "Output"]);
    expect(blockTitles("subtitles")).toEqual(["Language", "Appearance"]);
    expect(blockTitles("music")).toEqual(["Playing", "Mixes", "Stations"]);
    expect(blockTitles("livetv")).toEqual(["Source"]);
    expect(blockTitles("storage")).toEqual(["Downloads", "Library Copy"]);
    // Every block is in a pane.
    expect(root.querySelectorAll(".settings-block")).toHaveLength(root.querySelectorAll(".settings-pane > .settings-block").length);
    // Where downloads are kept is a row of the Downloads block.
    expect(rowNamed("Kept in", block("Downloads")).textContent).toContain("/home/u/Videos/Aquarium");
    expect(root.querySelector(".about-version")!.textContent).toBe("v1.2.3");
    expect(root.querySelector(".about-name .wordmark")!.getAttribute("aria-label")).toBe("Aquarium");
    expect(root.querySelector(".about-name .wordmark .wm-i")).not.toBeNull();
    expect(rowNamed("mpv").textContent).toContain("Running mpv 0.41.0");
  });

  it("names its rows and choices as the Apple app's Settings does", async () => {
    await mount();
    const labels = (id: string): (string | null)[] => [...pane(id).querySelectorAll(".settings-row .lbl")].map((l) => l.textContent);
    const options = (label: string): (string | null)[] => [...selectIn(label).options].map((o) => o.textContent);
    // Account: who is signed in first, the connection under it, signing out last.
    expect(labels("account").slice(-1)).toEqual(["Sign out"]);
    expect([...block("Server").querySelectorAll(".settings-row .lbl")].map((l) => l.textContent)).toEqual([
      "Signed in as",
      "Server",
      "Connection",
      "Server identity",
      "Sign-in saved in",
      "Status",
    ]);
    expect(labels("audio")).toEqual(["Audio language", "Output device", "Convert surround to stereo", "Audio delay", "Test audio sync", "Night mode"]);
    expect(labels("subtitles")).toEqual(["Language", "Forced subtitles only", "Text size", "Position", "Background"]);
    expect(options("Language").slice(0, 3)).toEqual(["File's choice", "Never", "Forced only"]);
    expect(labels("music")).toEqual(["Sound check", "Keep playing when the queue ends", "Mixes made by", "Station names in Latin letters", "Station mix"]);
    expect(options("Source")).toEqual(["Jellyfin", "Custom playlist (M3U + XMLTV)"]);
    expect(options("Auto-refresh")).toEqual(["Off", "15 minutes", "30 minutes", "1 hour", "3 hours", "6 hours", "12 hours", "24 hours"]);
    expect(labels("livetv").slice(-1)).toEqual(["Refresh channels and guide now"]);
    expect(labels("storage").slice(0, 2)).toEqual(["Download quality", "Downloads at once"]);
    expect(labels("video").slice(0, 2)).toEqual(["Streaming quality", "Test connection speed before playing"]);
    expect(labels("video")).toContain("Battery saver");
  });

  it("still draws when the backend cannot say anything about itself", async () => {
    onInvoke("app_info", () => Promise.reject(new Error("no backend")));
    await signIn();
    root = document.createElement("div");
    document.body.append(root);
    onInvokes({ accounts_list: [], audio_devices: () => Promise.reject(new Error("no mpv")) });
    await renderSettings(root, vi.fn());
    expect(root.querySelector(".about-version")!.textContent).toBe("");
    expect(rowNamed("mpv").textContent).toContain("Running libmpv2");
    // libmpv runs in the app now; there is no "mpv binary" to blame.
    expect(rowNamed("Output device").textContent).toContain("sound outputs couldn't be listed");
    expect(rowNamed("Output device").textContent).not.toContain("binary");
    expect([...selectIn("Output device").options].map((o) => o.textContent)).toEqual(["Automatic"]);
  });
});

describe("panes", () => {
  const tab = (id: string): HTMLButtonElement => root.querySelector<HTMLButtonElement>(`#settings-tab-${id}`)!;
  const shown = (): string[] =>
    [...root.querySelectorAll<HTMLElement>(".settings-pane")].filter((p) => !p.hasAttribute("hidden")).map((p) => p.id);

  it("opens on General, one pane showing, each tab tied to its panel", async () => {
    await mount();
    expect(shown()).toEqual(["settings-pane-general"]);
    expect(tab("general").getAttribute("aria-selected")).toBe("true");
    expect(tab("general").classList.contains("active")).toBe(true);
    expect(tab("general").tabIndex).toBe(0);
    expect(tab("video").getAttribute("aria-selected")).toBe("false");
    expect(tab("video").tabIndex).toBe(-1);
    expect(tab("video").getAttribute("aria-controls")).toBe("settings-pane-video");
    expect(pane("video").getAttribute("aria-labelledby")).toBe("settings-tab-video");
    expect(pane("video").getAttribute("role")).toBe("tabpanel");
    // Opening the page does not rewrite the address.
    expect(location.hash).toBe("#/settings");
  });

  it("shows the pane whose tab is clicked, puts it in the address and remembers it", async () => {
    await mount();
    tab("video").click();
    expect(shown()).toEqual(["settings-pane-video"]);
    expect(tab("video").getAttribute("aria-selected")).toBe("true");
    expect(tab("general").getAttribute("aria-selected")).toBe("false");
    expect(tab("general").classList.contains("active")).toBe(false);
    expect(location.hash).toBe("#/settings/video");
    expect(localStorage.getItem("aquarium.settings-pane")).toBe("video");
    // The next visit, with no pane in the address, opens where this one left off.
    history.replaceState(null, "", "#/settings");
    await mount();
    expect(shown()).toEqual(["settings-pane-video"]);
  });

  it("opens on the pane asked for, else the one in the address, else General for an unknown one", async () => {
    await signIn();
    onInvokes({ app_info: {}, accounts_list: [], audio_devices: [] });
    const draw = async (asked?: string): Promise<string[]> => {
      root = document.createElement("div");
      document.body.append(root);
      await renderSettings(root, vi.fn(), asked);
      return shown();
    };
    history.replaceState(null, "", "#/settings/livetv");
    expect(await draw()).toEqual(["settings-pane-livetv"]);
    expect(await draw("Storage")).toEqual(["settings-pane-storage"]);
    localStorage.removeItem("aquarium.settings-pane");
    history.replaceState(null, "", "#/settings/nowhere");
    expect(await draw()).toEqual(["settings-pane-general"]);
  });

  it("steps through the panes with the arrows, Home and End, wrapping at the ends", async () => {
    await mount();
    const list = root.querySelector<HTMLElement>('[role="tablist"]')!;
    const key = (k: string): boolean => list.dispatchEvent(new KeyboardEvent("keydown", { key: k, bubbles: true, cancelable: true }));
    expect(key("ArrowDown")).toBe(false);
    expect(shown()).toEqual(["settings-pane-account"]);
    expect(document.activeElement).toBe(tab("account"));
    key("ArrowRight");
    expect(shown()).toEqual(["settings-pane-video"]);
    key("ArrowUp");
    key("ArrowLeft");
    expect(shown()).toEqual(["settings-pane-general"]);
    key("ArrowUp");
    expect(shown()).toEqual(["settings-pane-storage"]);
    key("ArrowDown");
    expect(shown()).toEqual(["settings-pane-general"]);
    key("End");
    expect(shown()).toEqual(["settings-pane-storage"]);
    key("Home");
    expect(shown()).toEqual(["settings-pane-general"]);
    // Any other key is left alone.
    expect(key("a")).toBe(true);
    expect(shown()).toEqual(["settings-pane-general"]);
  });
});

describe("stale-page guards (regression: a963a95 Settings stops after its awaits if the page moved on)", () => {
  async function overtakenAt(cmd: "app_info" | "accounts_list" | "audio_devices"): Promise<HTMLElement> {
    await signIn();
    onInvokes({ app_info: {}, accounts_list: [], audio_devices: [] });
    const gate = deferred<any>();
    onInvoke(cmd, () => gate.promise);
    const page = document.createElement("div");
    document.body.append(page);
    const render = renderSettings(page, vi.fn());
    await settle();
    // The user navigated away: another page now owns the container.
    page.innerHTML = '<div class="other-page">Home</div>';
    gate.resolve(cmd === "app_info" ? {} : []);
    await render;
    return page;
  }

  it("draws nothing once the page has moved on during the first request", async () => {
    const page = await overtakenAt("app_info");
    expect(page.innerHTML).toBe('<div class="other-page">Home</div>');
  });

  it("draws nothing more once the page has moved on while accounts load", async () => {
    const page = await overtakenAt("accounts_list");
    expect(page.innerHTML).toBe('<div class="other-page">Home</div>');
  });

  it("draws nothing more once the page has moved on while audio outputs load", async () => {
    const page = await overtakenAt("audio_devices");
    expect(page.innerHTML).toBe('<div class="other-page">Home</div>');
  });
});

describe("server", () => {
  it("names the server and the account, and says the link is encrypted, pinned and in the keyring", async () => {
    await mount({ info: { server_secure: true, server_pinned: true, token_storage: "keyring" } });
    const server = block("Server");
    expect(rowNamed("Server", server).querySelector(".settings-value")!.textContent).toBe("http://jf.test:8096");
    expect(rowNamed("Signed in as", server).querySelector(".settings-value")!.textContent).toBe("tester");
    expect(rowNamed("Connection").querySelector(".sync-pill")!.className).toBe("sync-pill ok");
    expect(rowNamed("Connection").textContent).toContain("HTTPS");
    expect(rowNamed("Server identity").textContent).toContain("Pinned");
    expect(rowNamed("Sign-in saved in").textContent).toContain("Keyring");
    expect(server.textContent).not.toContain("Unfinished sign-out");
    const status = rowNamed("Status").querySelector(".sync-pill")!;
    expect(status.className).toBe("sync-pill ok");
    expect(status.textContent).toBe("Connected");
  });

  it("warns about plain HTTP, an unpinned server, a token in the config file and an unfinished sign-out", async () => {
    await mount({ info: { revocation_pending: true } });
    expect(rowNamed("Connection").querySelector(".sync-pill")!.className).toBe("sync-pill warn");
    expect(rowNamed("Connection").textContent).toContain("Not encrypted");
    expect(rowNamed("Server identity").textContent).toContain("Unpinned");
    expect(rowNamed("Sign-in saved in").textContent).toContain("Config file");
    expect(rowNamed("Unfinished sign-out").textContent).toContain("Pending");
  });

  it("says Not connected with no session", async () => {
    onInvoke("config_load", { device_id: "d" });
    const api = await import("../../src/api");
    await api.loadConfig();
    onInvokes({ app_info: {}, accounts_list: [], audio_devices: [] });
    root = document.createElement("div");
    document.body.append(root);
    await renderSettings(root, vi.fn());
    expect(block("Server").textContent).toContain("Not connected");
    // The Status row and the Seerr block are for a signed-in account only.
    expect(block("Server").textContent).not.toContain("Status");
    // Nor is there anything to sign out of.
    expect(root.textContent).not.toContain("Sign out…");
    expect(blockTitles("account")).toEqual(["Accounts", "Server", "Quick Connect"]);
  });

  it("asks before signing out, and does nothing on Cancel", async () => {
    await mount();
    onInvoke("jf_logout", { revoked: true });
    const out = button("Sign out…");
    out.click();
    expect(document.querySelector(".dialog h2")!.textContent).toBe("Sign out of http://jf.test:8096?");
    expect(document.querySelector(".dialog")!.textContent).toContain("Downloads stay where they are");
    dialogButton("Cancel").click();
    await settle();
    expect(invokeCalls("jf_logout")).toHaveLength(0);
    expect(out.disabled).toBe(false);
    expect(out.textContent).toBe("Sign out…");
    expect(onLogout).not.toHaveBeenCalled();
  });

  it("signs out and returns to the sign-in screen when the server confirms", async () => {
    await mount();
    onInvoke("jf_logout", { revoked: true });
    const out = button("Sign out…");
    out.click();
    dialogButton("Sign Out").click();
    expect(out.disabled).toBe(true);
    expect(out.textContent).toBe("Signing out…");
    await settle();
    expect(onLogout).toHaveBeenCalledTimes(1);
    expect(toasts()).toEqual([]);
  });

  it("says when the server could not be told, and whether it will keep trying", async () => {
    await mount();
    onInvoke("jf_logout", { revoked: false, pending: true });
    button("Sign out…").click();
    dialogButton("Sign Out").click();
    await settle();
    expect(toasts().at(-1)).toContain("Aquarium will keep retrying");
    expect(onLogout).toHaveBeenCalledTimes(1);

    await mount();
    onInvoke("jf_logout", { revoked: false, pending: false });
    button("Sign out…").click();
    dialogButton("Sign Out").click();
    await settle();
    expect(toasts().at(-1)).toContain("Revoke this device in Jellyfin");
  });

  it("still leaves when signing out fails outright", async () => {
    await mount();
    onInvoke("jf_logout", () => Promise.reject("io|disk"));
    button("Sign out…").click();
    dialogButton("Sign Out").click();
    await settle();
    expect(toasts().at(-1)).toBe("Sign out failed");
    expect(onLogout).toHaveBeenCalledTimes(1);
  });
});

describe("accounts", () => {
  const ACCOUNTS = [
    { key: "k1", server: "http://jf.test:8096", server_name: "Reef", user_id: "u1", user_name: "tester", current: true },
    { key: "k2", server: "https://other.test", user_id: "u2", user_name: "", current: false },
  ];

  it("lists every account on the device, the one in use marked, and Add Account last", async () => {
    await mount({ accounts: ACCOUNTS });
    const rows = [...block("Accounts").querySelectorAll(".settings-row")];
    expect(rows).toHaveLength(3);
    expect(rows[0]!.textContent).toContain("tester");
    expect(rows[0]!.textContent).toContain("Reef");
    expect(rows[0]!.textContent).toContain("In use");
    expect(rows[1]!.textContent).toContain("Unnamed user");
    expect(rows[1]!.textContent).toContain("other.test");
    expect(rows[2]!.textContent).toContain("Add Account…");
  });

  it("asks the shell to switch, and to add an account", async () => {
    await mount({ accounts: ACCOUNTS });
    const switched = vi.fn();
    const added = vi.fn();
    document.addEventListener("aquarium-account-switch", switched);
    document.addEventListener("aquarium-add-account", added);
    button("Switch").click();
    expect(switched.mock.calls[0]![0].detail).toEqual({ key: "k2" });
    button("Add Account…").click();
    expect(added).toHaveBeenCalledTimes(1);
    document.removeEventListener("aquarium-account-switch", switched);
    document.removeEventListener("aquarium-add-account", added);
  });

  it("signs another account out of the device after asking, and redraws the list", async () => {
    let list = ACCOUNTS;
    await mount({ accounts: () => list });
    onInvoke("account_forget", (a: { key: string }) => {
      list = ACCOUNTS.filter((x) => x.key !== a.key);
      return { revoked: true };
    });
    button("Sign Out of This Device").click();
    expect(document.querySelector(".dialog h2")!.textContent).toBe("Sign  out of this device?");
    expect(document.querySelector(".dialog")!.textContent).toContain("Their session on other.test is ended");
    dialogButton("Sign Out").click();
    await settle();
    expect(invokeCalls("account_forget")[0]!.args).toEqual({ key: "k2" });
    expect(block("Accounts").querySelectorAll(".settings-row")).toHaveLength(2);
    expect(toasts()).toEqual([]);
  });

  it("says when the other account's session could not be ended, or the removal failed", async () => {
    await mount({ accounts: ACCOUNTS });
    onInvoke("account_forget", { revoked: false });
    button("Sign Out of This Device").click();
    dialogButton("Sign Out").click();
    await settle();
    expect(toasts().at(-1)).toBe("Removed here, but the server couldn't be reached to end that session.");

    onInvoke("account_forget", () => Promise.reject("config|Keyring locked"));
    button("Sign Out of This Device").click();
    dialogButton("Sign Out").click();
    await settle();
    expect(toasts().at(-1)).toBe("Keyring locked");
  });

  it("does nothing on Cancel", async () => {
    await mount({ accounts: ACCOUNTS });
    button("Sign Out of This Device").click();
    dialogButton("Cancel").click();
    await settle();
    expect(invokeCalls("account_forget")).toHaveLength(0);
  });

  it("stops redrawing the list once the page is gone", async () => {
    let list = ACCOUNTS;
    await mount({ accounts: () => list });
    const gate = deferred<any[]>();
    onInvoke("account_forget", { revoked: true });
    button("Sign Out of This Device").click();
    onInvoke("accounts_list", () => gate.promise);
    dialogButton("Sign Out").click();
    await settle();
    const block0 = block("Accounts");
    root.remove();
    gate.resolve([]);
    await settle();
    expect(block0.querySelectorAll(".settings-row")).toHaveLength(3);
  });
});

describe("Quick Connect", () => {
  function qc(): { input: HTMLInputElement; approve: HTMLButtonElement; outcome: HTMLElement } {
    const row = rowNamed("Approve a sign-in code");
    return {
      input: row.querySelector("input")!,
      approve: button("Approve…", row),
      outcome: row.querySelector<HTMLElement>(".sub[hidden], .qc-outcome")!,
    };
  }

  function type(input: HTMLInputElement, text: string): void {
    input.value = text;
    input.dispatchEvent(new Event("input"));
  }

  it("takes six digits only before Approve can be pressed", async () => {
    await mount();
    const { input, approve } = qc();
    expect(approve.disabled).toBe(true);
    type(input, "12a3");
    expect(input.value).toBe("123");
    expect(approve.disabled).toBe(true);
    type(input, "1234567");
    expect(input.value).toBe("123456");
    expect(approve.disabled).toBe(false);
  });

  it("cannot approve while offline", async () => {
    await mount();
    onInvoke("jf_ping", false);
    const api = await import("../../src/api");
    await api.checkOnline();
    const { input, approve } = qc();
    type(input, "123456");
    expect(approve.disabled).toBe(true);
  });

  it("asks before approving, and says the other device is signing in", async () => {
    await mount();
    const { input, approve, outcome } = qc();
    onInvoke("jf_request", { status: 200, body: true });
    type(input, "123456");
    // Enter with fewer digits does nothing; with six it asks.
    approve.click();
    expect(document.querySelector(".dialog h2")!.textContent).toBe("Sign another device in as tester?");
    dialogButton("Approve 123456").click();
    await settle();
    expect(invokeCalls("jf_request").at(-1)!.args.path).toBe("/QuickConnect/Authorize?code=123456");
    expect(input.value).toBe("");
    expect(outcome.textContent).toBe("The other device is signing in now.");
    expect(outcome.className).toBe("sub qc-outcome ok");
    expect(outcome.hasAttribute("hidden")).toBe(false);
    expect(approve.disabled).toBe(true);
    // Typing again hides the last outcome.
    type(input, "9");
    expect(outcome.hasAttribute("hidden")).toBe(true);
  });

  it("says an unknown code is unknown, and shows a failure", async () => {
    await mount();
    const { input, outcome } = qc();
    type(input, "123456");
    onInvoke("jf_request", { status: 404, body: null });
    input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter" }));
    dialogButton("Approve 123456").click();
    await settle();
    expect(outcome.className).toBe("sub qc-outcome warn");
    expect(outcome.textContent).toContain("The server doesn't know that code");
    expect(qc().approve.disabled).toBe(false);

    onInvoke("jf_request", { status: 403, body: null });
    input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter" }));
    dialogButton("Approve 123456").click();
    await settle();
    expect(outcome.className).toBe("sub qc-outcome bad");
    expect(outcome.textContent).toBe("This account isn't allowed to approve Quick Connect requests");
  });

  it("ignores Enter and other keys without six digits", async () => {
    await mount();
    const { input } = qc();
    type(input, "12");
    input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter" }));
    input.dispatchEvent(new KeyboardEvent("keydown", { key: "a" }));
    expect(document.querySelector(".dialog")).toBeNull();
  });
});

describe("appearance and Next Up", () => {
  it("applies the theme at once, and says when it could not be saved", async () => {
    await mount();
    const theme = segments("Theme");
    expect(Object.keys(theme)).toEqual(["auto", "light", "dark"]);
    expect(Object.values(theme).filter((r) => r.checked).map((r) => r.value)).toEqual(["dark"]);
    expect(Object.values(theme).map((r) => r.closest("label")!.textContent)).toEqual(["Match system", "Light", "Dark"]);
    theme.light!.click();
    await settle();
    expect(th.setThemePref).toHaveBeenCalledTimes(1);
    expect(th.setThemePref).toHaveBeenCalledWith("light");
    th.setThemePref.mockRejectedValueOnce(new Error("disk"));
    theme.auto!.click();
    await settle();
    expect(toasts().at(-1)).toBe("Couldn't save appearance setting");
  });

  it("saves a toggle as a boolean the moment it changes", async () => {
    await mount({ config: { hide_continue_shows: true } });
    const sw = switchIn("Hide TV shows in Continue Watching");
    expect(sw.checked).toBe(true);
    expect(switchIn("Hide movies in Continue Watching").checked).toBe(false);
    // Named by its row, and described by the row's sentence.
    const row = rowNamed("Hide TV shows in Continue Watching");
    expect(sw.getAttribute("aria-labelledby")).toBe(row.querySelector(".lbl")!.id);
    expect(sw.getAttribute("aria-describedby")).toBe(row.querySelector(".sub")!.id);
    flip(sw, false);
    await settle();
    expect(saved().at(-1)).toEqual({ hide_continue_shows: false });
    flip(sw, true);
    await settle();
    expect(saved().at(-1)).toEqual({ hide_continue_shows: true });
  });

  it("has Clear old unfinished episodes under Home, off until switched on, saved as home_clear_abandoned", async () => {
    await mount({ config: {} });
    const sw = switchIn("Clear old unfinished episodes");
    expect(sw.checked).toBe(false);
    expect(rowNamed("Clear old unfinished episodes").querySelector(".sub")!.textContent).toContain("haven't touched it for a month");
    flip(sw, true);
    await settle();
    expect(saved().at(-1)).toEqual({ home_clear_abandoned: true });
    await mount({ config: { home_clear_abandoned: true } });
    expect(switchIn("Clear old unfinished episodes").checked).toBe(true);
  });

  it("starts both Continue Watching switches on for someone who had hidden the whole row (regression: split into movies and TV shows)", async () => {
    await mount({ config: { hide_continue_watching: true } });
    expect(switchIn("Hide movies in Continue Watching").checked).toBe(true);
    expect(switchIn("Hide TV shows in Continue Watching").checked).toBe(true);
    flip(switchIn("Hide movies in Continue Watching"), false);
    await settle();
    expect(saved().at(-1)).toEqual({ hide_continue_movies: false });
  });

  it("says when a setting could not be saved", async () => {
    await mount();
    onInvoke("config_save", () => Promise.reject(new Error("disk")));
    flip(switchIn("Show rewatches"), true);
    pick(selectIn("Skip by"), "30");
    await settle();
    expect(toasts()).toEqual(["Couldn't save that setting", "Couldn't save that setting"]);
  });

  it("lists Next Up's day limits shortest first with Forever last, and treats unset in-progress as on", async () => {
    await mount();
    const days = selectIn("Keep shows on Next Up for");
    const values = [...days.options].map((o) => o.value);
    expect(values.at(-1)).toBe("0");
    expect(values.slice(0, -1).map(Number)).toEqual([...values.slice(0, -1).map(Number)].sort((a, b) => a - b));
    expect(days.value).toBe("0");
    pick(days, "30");
    await settle();
    expect(saved().at(-1)).toEqual({ next_up_days: "30" });
    expect(switchIn("Show part-watched episodes").checked).toBe(true);
    expect(switchIn("Show rewatches").checked).toBe(false);
    flip(switchIn("Show part-watched episodes"), false);
    await settle();
    expect(saved().at(-1)).toEqual({ next_up_in_progress: false });
  });
});

describe("playback", () => {
  it("reads defaults for unset keys", async () => {
    await mount();
    expect(switchIn("Resume where I left off").checked).toBe(true);
    expect(switchIn("Autoplay next episode").checked).toBe(true);
    expect(selectIn("Skip by").value).toBe("10");
    expect(selectIn("Hide player controls after").value).toBe("2");
    expect(switchIn("Show time remaining").checked).toBe(false);
    expect(selectIn("Hardware decoding").value).toBe("auto");
    expect(switchIn("Smooth motion").checked).toBe(false);
    expect(videoQuality().value).toBe("auto");
    expect(switchIn("Test connection speed before playing").checked).toBe(true);
    expect(switchIn("Test connection speed before playing").disabled).toBe(false);
  });

  it("reflects saved values", async () => {
    pb.isAdaptiveEnabled.mockReturnValue(false);
    await mount({
      config: { resume_playback: false, autoplay_next: false, player_skip_interval: 30, player_hide_after: 6, hwdec: "vaapi" },
    });
    expect(switchIn("Resume where I left off").checked).toBe(false);
    expect(switchIn("Autoplay next episode").checked).toBe(false);
    expect(selectIn("Skip by").value).toBe("30");
    expect(selectIn("Hide player controls after").value).toBe("6");
    expect(selectIn("Hardware decoding").value).toBe("vaapi");
    // Not Auto, and no rung held: the original.
    expect(videoQuality().value).toBe("direct");
    expect(switchIn("Test connection speed before playing").disabled).toBe(true);
  });

  it("offers Auto, the original and every rung as the default quality, and shows the one held", async () => {
    pb.isAdaptiveEnabled.mockReturnValue(false);
    pb.defaultBitrate.mockReturnValue(10_000_000);
    await mount();
    const q = videoQuality();
    expect([...q.options].map((o) => o.value)).toEqual([
      "auto",
      ...playback.QUALITY_CHOICES.map((c) => (c.maxBitrate === undefined ? "direct" : String(c.maxBitrate))),
    ]);
    expect([...q.options].slice(0, 2).map((o) => o.textContent)).toEqual(["Auto", "Direct (original)"]);
    expect(q.value).toBe("10000000");
    expect(q.selectedOptions[0]!.textContent).toBe(playback.QUALITY_CHOICES.find((c) => c.maxBitrate === 10_000_000)!.label);
  });

  it("holds a rung or the original for every stream, and goes back to Auto", async () => {
    await mount();
    pick(videoQuality(), "10000000");
    expect(pb.holdQuality).toHaveBeenLastCalledWith(10_000_000);
    // With a rung held nothing is measured, so that switch is out of reach.
    expect(switchIn("Test connection speed before playing").disabled).toBe(true);
    pick(videoQuality(), "direct");
    expect(pb.holdQuality).toHaveBeenLastCalledWith(undefined);
    expect(pb.setAdaptiveEnabled).not.toHaveBeenCalled();
    pick(videoQuality(), "auto");
    expect(pb.setAdaptiveEnabled).toHaveBeenLastCalledWith(true);
    expect(pb.holdQuality).toHaveBeenCalledTimes(2);
    expect(switchIn("Test connection speed before playing").disabled).toBe(false);
    await settle();
    expect(saved()).toEqual([]);
  });

  it("reports the decoder the last stream used", async () => {
    await mount();
    expect(rowNamed("Last decoded with").textContent).toContain("Not measured yet");
    localStorage.setItem("aquarium.hwdec-last", "vaapi");
    await mount();
    const pill = rowNamed("Last decoded with").querySelector(".sync-pill")!;
    expect(pill.textContent).toBe("VAAPI (GPU)");
    expect(pill.className).toBe("sync-pill ok");
    localStorage.setItem("aquarium.hwdec-last", "no");
    await mount();
    expect(rowNamed("Last decoded with").querySelector(".sync-pill")!.className).toBe("sync-pill warn");
    expect(rowNamed("Last decoded with").textContent).toContain("Software (CPU)");
    localStorage.setItem("aquarium.hwdec-last", "d3d11va");
    await mount();
    expect(rowNamed("Last decoded with").querySelector(".sync-pill")!.textContent).toBe("d3d11va");
  });

  it("says not measured when storage cannot be read", async () => {
    const get = vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new Error("denied");
    });
    try {
      await mount();
      expect(rowNamed("Last decoded with").textContent).toContain("Not measured yet");
    } finally {
      get.mockRestore();
    }
  });

  it("reads battery saver from old true/false configs and the newer words", async () => {
    for (const [stored, want] of [
      [undefined, "auto"],
      [true, "on"],
      ["on", "on"],
      [false, "off"],
      ["off", "off"],
      ["auto", "auto"],
    ] as const) {
      await mount({ config: stored === undefined ? {} : { battery_render: stored } });
      expect(selectIn("Battery saver").value, String(stored)).toBe(want);
    }
    pick(selectIn("Battery saver"), "on");
    await settle();
    expect(saved().at(-1)).toEqual({ battery_render: "on" });
  });
});

describe("Live TV", () => {
  it("hides the playlist rows for Jellyfin's Live TV and shows them for a custom source", async () => {
    await mount();
    const custom = block("Source", "livetv").querySelector<HTMLElement>(".settings-sub")!;
    expect(custom.style.display).toBe("none");
    const nav = vi.fn();
    document.addEventListener("aquarium-nav-refresh", nav);
    pick(selectIn("Source"), "custom");
    await settle();
    expect(custom.style.display).toBe("");
    expect(saved().at(-1)).toEqual({ livetv_source: "custom" });
    expect(tv.invalidate).toHaveBeenCalled();
    // The sidebar's Live TV entry depends on the source.
    expect(nav).toHaveBeenCalledTimes(1);
    document.removeEventListener("aquarium-nav-refresh", nav);
  });

  it("opens with the custom rows shown when the source is custom", async () => {
    await mount({ config: { livetv_source: "custom", livetv_m3u: "http://tv.test/a.m3u", livetv_xmltv: "http://tv.test/g.xml", livetv_user_agent: "Kodi" } });
    expect(block("Source", "livetv").querySelector<HTMLElement>(".settings-sub")!.style.display).toBe("");
    expect(rowNamed("M3U playlist").querySelector("input")!.value).toBe("http://tv.test/a.m3u");
    expect(rowNamed("XMLTV guide").querySelector("input")!.value).toBe("http://tv.test/g.xml");
    expect(rowNamed("User agent").querySelector("input")!.value).toBe("Kodi");
    expect(rowNamed("User agent").querySelector("input")!.placeholder).toBe(iptv.DEFAULT_USER_AGENT);
  });

  it("saves the user agent (empty as unset) and drops the cached line-up", async () => {
    await mount();
    const ua = rowNamed("User agent").querySelector("input")!;
    ua.value = "  Kodi/20 ";
    ua.dispatchEvent(new Event("change"));
    await settle();
    expect(saved().at(-1)).toEqual({ livetv_user_agent: "Kodi/20" });
    expect(tv.invalidate).toHaveBeenCalledTimes(1);
    ua.value = "  ";
    ua.dispatchEvent(new Event("change"));
    await settle();
    expect(saved().at(-1)).toEqual({ livetv_user_agent: null });
    onInvoke("config_save", () => Promise.reject(new Error("disk")));
    ua.dispatchEvent(new Event("change"));
    await settle();
    expect(toasts().at(-1)).toBe("Couldn't save that setting");
  });

  it("offers guide refresh intervals with the current one chosen", async () => {
    await mount({ config: { livetv_refresh_min: 60 } });
    const sel = selectIn("Auto-refresh");
    expect(sel.value).toBe("60");
    expect(sel.options).toHaveLength(8);
  });

  it("says how many channels came from the server, or nothing before they have", async () => {
    await mount();
    const line = () => rowNamed("Refresh channels and guide now").querySelectorAll(".sub")[1]!.textContent;
    expect(line()).toBe("");
    ln.cachedLineup.mockReturnValue([{}, {}]);
    await mount();
    expect(line()).toBe("2 channels from the server.");
    ln.cachedLineup.mockReturnValue([{}]);
    await mount();
    expect(line()).toBe("1 channel from the server.");
  });

  it("describes the last read of a custom playlist, artwork included", async () => {
    tv.isCustom.mockReturnValue(true);
    await mount();
    const line = () => rowNamed("Refresh channels and guide now").querySelectorAll(".sub")[1]!.textContent!;
    expect(line()).toBe("Not read yet this session — open Live TV, or Refresh now.");

    const at = new Date(2026, 10, 12, 14, 14).getTime();
    tv.lastRead.mockReturnValue({ at, channels: 124, withLogos: 98, matched: 100, programs: 3410 });
    await mount();
    expect(line()).toMatch(/^Last read: 124 channels · 98 with artwork · 3,410 programmes in the guide · .+\.$/);

    tv.lastRead.mockReturnValue({ at, channels: 1, withLogos: 1, matched: 1, programs: 1 });
    await mount();
    expect(line()).toMatch(/^Last read: 1 channel · all with artwork · 1 programme in the guide/);

    tv.lastRead.mockReturnValue({ at, channels: 3, withLogos: 0, matched: 0, programs: 0 });
    await mount();
    expect(line()).toContain("no channel artwork — the playlist has no tvg-logo and the guide no <icon>");
  });

  it("Refresh now reads the line-up again and says so, or shows what went wrong", async () => {
    await mount();
    const btn = button("Refresh now");
    const gate = deferred<any[]>();
    ln.refreshNow.mockReturnValueOnce(gate.promise);
    btn.click();
    expect(btn.disabled).toBe(true);
    expect(btn.textContent).toBe("Refreshing…");
    ln.cachedLineup.mockReturnValue([{}, {}, {}]);
    gate.resolve([]);
    await settle();
    expect(btn.disabled).toBe(false);
    expect(btn.textContent).toBe("Refresh now");
    expect(toasts().at(-1)).toBe("Live TV refreshed");
    expect(rowNamed("Refresh channels and guide now").textContent).toContain("3 channels from the server.");

    ln.refreshNow.mockRejectedValueOnce(new Error("guide 500"));
    btn.click();
    await settle();
    expect(toasts().at(-1)).toBe("Couldn't refresh Live TV");
    expect(rowNamed("Refresh channels and guide now").textContent).toContain("guide 500");
    ln.refreshNow.mockRejectedValueOnce("plain");
    btn.click();
    await settle();
    expect(rowNamed("Refresh channels and guide now").textContent).toContain("plain");
  });

  it("Load sources saves both addresses, loads them and reports what came back", async () => {
    await mount({ config: { livetv_source: "custom" } });
    rowNamed("M3U playlist").querySelector("input")!.value = " http://tv.test/a.m3u ";
    rowNamed("XMLTV guide").querySelector("input")!.value = "";
    tv.describe.mockResolvedValueOnce({ channels: 12, matched: 9, programs: 2400 });
    const btn = button("Load sources");
    btn.click();
    expect(btn.textContent).toBe("Checking…");
    await settle();
    expect(saved().at(-1)).toEqual({ livetv_m3u: "http://tv.test/a.m3u", livetv_xmltv: null });
    expect(tv.invalidate).toHaveBeenCalled();
    expect(ln.refreshNow).toHaveBeenCalled();
    const status = rowNamed("Check and load").querySelector(".sub")!;
    expect(status.textContent).toBe("12 channels · 2,400 programmes across 9 of them.");
    expect(toasts().at(-1)).toBe("Live TV source loaded");
    expect(btn.textContent).toBe("Load sources");
    expect(btn.disabled).toBe(false);

    tv.describe.mockResolvedValueOnce({ channels: 3, matched: 0, programs: 0 });
    ln.refreshNow.mockRejectedValueOnce(new Error("ignored"));
    btn.click();
    await settle();
    expect(status.textContent).toBe("3 channels · no guide data matched.");

    tv.describe.mockRejectedValueOnce(new Error("404 on the playlist"));
    btn.click();
    await settle();
    expect(status.textContent).toBe("404 on the playlist");
    expect(toasts().at(-1)).toBe("Couldn't load that source");
    tv.describe.mockRejectedValueOnce("plain");
    btn.click();
    await settle();
    expect(status.textContent).toBe("plain");
  });

  describe("Check artwork", () => {
    function stubImages(): HTMLImageElement[] {
      const made: HTMLImageElement[] = [];
      vi.stubGlobal("Image", function FakeImage() {
        const img = document.createElement("img");
        made.push(img);
        return img;
      } as any);
      return made;
    }

    it("loads every logo and counts loaded, unnamed and failing ones", async () => {
      await mount({ config: { livetv_source: "custom" } });
      const made = stubImages();
      ln.loadLineup.mockResolvedValueOnce([
        { Name: "One", LogoUrl: "http://logo.test/1.png" },
        { Name: "Two", LogoUrl: "http://logo.test/2.png" },
        { Name: "Three" },
        { Id: "c4", ImageTags: { Primary: "t" } },
        { Name: "Five", LogoUrl: "http://logo.test/5.png" },
        { Name: "Six", LogoUrl: "http://logo.test/6.png" },
        { Name: "Seven", LogoUrl: "http://logo.test/7.png" },
      ]);
      const btn = button("Check artwork");
      btn.click();
      expect(btn.textContent).toBe("Checking…");
      await settle();
      expect(made.map((i) => i.getAttribute("src"))).toEqual([
        "http://logo.test/1.png",
        "http://logo.test/2.png",
        expect.stringContaining("/Items/c4/Images/Primary?maxWidth=160"),
        "http://logo.test/5.png",
        "http://logo.test/6.png",
        "http://logo.test/7.png",
      ]);
      Object.defineProperty(made[0]!, "naturalWidth", { value: 64 });
      made[0]!.dispatchEvent(new Event("load"));
      // A load that decoded nothing is a failure.
      made[1]!.dispatchEvent(new Event("load"));
      made[2]!.dispatchEvent(new Event("error"));
      for (const img of made.slice(3)) img.dispatchEvent(new Event("error"));
      await settle();
      const status = rowNamed("Check channel artwork").querySelectorAll(".sub")[1]!;
      expect(status.textContent).toBe("1 of 7 channel logos loaded · 1 name no logo · 5 wouldn't load (Two, Channel 4, Five, …).");
      expect(btn.textContent).toBe("Check artwork");
      expect(btn.disabled).toBe(false);
    });

    it("gives up on a logo whose host never answers", async () => {
      vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
      await mount({ config: { livetv_source: "custom" } });
      const made = stubImages();
      ln.loadLineup.mockResolvedValueOnce([{ Name: "Slow", LogoUrl: "http://slow.test/1.png" }]);
      button("Check artwork").click();
      await settle();
      expect(rowNamed("Check channel artwork").querySelectorAll(".sub")[1]!.textContent).toBe("");
      vi.advanceTimersByTime(8000);
      await settle();
      expect(made).toHaveLength(1);
      expect(rowNamed("Check channel artwork").querySelectorAll(".sub")[1]!.textContent).toBe(
        "0 of 1 channel logos loaded · 1 wouldn't load (Slow)."
      );
    });

    it("reports progress while checking, and a failure to load the line-up", async () => {
      await mount({ config: { livetv_source: "custom" } });
      const made = stubImages();
      ln.loadLineup.mockResolvedValueOnce([{ Name: "A", LogoUrl: "http://l/a" }, { Name: "B", LogoUrl: "http://l/b" }]);
      button("Check artwork").click();
      await settle();
      Object.defineProperty(made[0]!, "naturalWidth", { value: 1 });
      made[0]!.dispatchEvent(new Event("load"));
      await settle();
      const status = rowNamed("Check channel artwork").querySelectorAll(".sub")[1]!;
      expect(status.textContent).toBe("Checking 1 of 2…");
      Object.defineProperty(made[1]!, "naturalWidth", { value: 1 });
      made[1]!.dispatchEvent(new Event("load"));
      await settle();
      expect(status.textContent).toBe("2 of 2 channel logos loaded.");

      ln.loadLineup.mockRejectedValueOnce(new Error("no playlist"));
      button("Check artwork").click();
      await settle();
      expect(status.textContent).toBe("no playlist");
      ln.loadLineup.mockRejectedValueOnce("plain");
      button("Check artwork").click();
      await settle();
      expect(status.textContent).toBe("plain");
    });
  });
});

describe("languages, subtitles, audio and music", () => {
  it("offers the language lists, both ISO codes where two are in use", async () => {
    await mount({ config: { audio_lang: "fre,fra", sub_lang: "off" } });
    const audio = selectIn("Audio language");
    expect(audio.value).toBe("fre,fra");
    expect(audio.options[0]!.textContent).toBe("File's choice");
    const subs = selectIn("Language");
    expect(subs.value).toBe("off");
    expect([...subs.options].slice(0, 2).map((o) => o.value)).toEqual(["", "off"]);
    pick(audio, "jpn");
    await settle();
    expect(saved().at(-1)).toEqual({ audio_lang: "jpn" });
    expect(switchIn("Forced subtitles only").checked).toBe(false);
    // Each language is in the pane it belongs to.
    expect(block("Language", "audio").contains(audio)).toBe(true);
    expect(block("Language", "subtitles").contains(subs)).toBe(true);
  });

  it("applies the subtitle size and position as they are dragged", async () => {
    await mount({ config: { sub_pos: 90 } });
    // Shown as a percentage of the size a track asks for; kept as mpv's font
    // size, where 38 is that size.
    const size = rowNamed("Text size").querySelector("input")!;
    expect(size.value).toBe("100");
    expect(rowNamed("Text size").querySelector(".settings-value")!.textContent).toBe("100%");
    size.value = "150";
    size.dispatchEvent(new Event("input"));
    // Saved as the font size prefs.rs reads; sent live as sub-scale, the one
    // mpv applies to styled ASS/SSA subtitles too (regression: sub-font-size
    // left those at their script's size).
    expect(pb.setLiveSetting).toHaveBeenLastCalledWith("sub_font_size", "sub-scale", 57, 1.5);
    expect(size.style.getPropertyValue("--fill")).toBe("75%");
    expect(rowNamed("Text size").querySelector(".settings-value")!.textContent).toBe("150%");
    expect(size.getAttribute("aria-valuetext")).toBe("150%");

    const pos = rowNamed("Position");
    expect(pos.querySelector("input")!.value).toBe("90");
    expect(pos.querySelector(".settings-value")!.textContent).toBe("10 up");
    pos.querySelector("input")!.value = "100";
    pos.querySelector("input")!.dispatchEvent(new Event("input"));
    expect(pos.querySelector(".settings-value")!.textContent).toBe("Bottom");
  });

  it("reads a saved subtitle size back as a percentage, onto the nearest step and inside the range", async () => {
    await mount({ config: { sub_font_size: 57 } });
    expect(rowNamed("Text size").querySelector("input")!.value).toBe("150");
    expect(rowNamed("Text size").querySelector(".settings-value")!.textContent).toBe("150%");
    await mount({ config: { sub_font_size: 40 } });
    expect(rowNamed("Text size").querySelector("input")!.value).toBe("105");
    await mount({ config: { sub_font_size: 80 } });
    expect(rowNamed("Text size").querySelector("input")!.value).toBe("180");
    await mount({ config: { sub_font_size: 20 } });
    expect(rowNamed("Text size").querySelector("input")!.value).toBe("60");
  });

  it("mirrors the subtitle background onto a running player", async () => {
    await mount();
    const bg = selectIn("Background");
    expect(bg.value).toBe("outline");
    pick(bg, "box");
    await settle();
    expect(saved().at(-1)).toEqual({ sub_bg: "box" });
    expect(pb.playerCtl.setProp).toHaveBeenCalledWith("sub-back-color", "#C0000000");
    expect(pb.playerCtl.setProp).toHaveBeenCalledWith("sub-border-size", "0");
    expect(pb.playerCtl.setProp).toHaveBeenCalledWith("sub-shadow-offset", "0");
    vi.mocked(pb.playerCtl.setProp).mockClear();
    vi.mocked(pb.playerCtl.setProp).mockRejectedValue(new Error("nothing playing"));
    pick(bg, "shadow");
    await settle();
    expect(pb.playerCtl.setProp).toHaveBeenCalledWith("sub-border-size", "1.5");
    expect(pb.playerCtl.setProp).toHaveBeenCalledWith("sub-shadow-offset", "2");
    // An unknown value falls back to the outline.
    vi.mocked(pb.playerCtl.setProp).mockClear();
    const opt = document.createElement("option");
    opt.value = "weird";
    bg.append(opt);
    pick(bg, "weird");
    expect(pb.playerCtl.setProp).toHaveBeenCalledWith("sub-border-size", "3");
    vi.mocked(pb.playerCtl.setProp).mockResolvedValue(undefined as any);
  });

  it("lists the audio outputs mpv reports, without its own auto entry", async () => {
    await mount({
      devices: [
        { name: "auto", description: "Autoselect" },
        { name: "pulse/hdmi", description: "HDMI" },
        { name: "pulse/usb" },
        { description: "nameless" },
        null,
      ],
      config: { audio_device: "pulse/hdmi" },
    });
    const out = selectIn("Output device");
    expect([...out.options].map((o) => [o.value, o.textContent])).toEqual([
      ["", "Automatic"],
      ["pulse/hdmi", "HDMI"],
      ["pulse/usb", "pulse/usb"],
    ]);
    expect(out.value).toBe("pulse/hdmi");
    expect(rowNamed("Output device").textContent).toContain("Where sound plays");
    expect(block("Output", "audio").contains(out)).toBe(true);
    expect(switchIn("Convert surround to stereo").checked).toBe(false);
    // Night mode is an audio filter, so it sits with the audio settings
    // (regression: it was in Video › Picture, and Audio pointed there).
    expect(switchIn("Night mode").checked).toBe(false);
    expect(block("Output", "audio").contains(switchIn("Night mode"))).toBe(true);
    expect(pane("video").textContent).not.toContain("Night mode");
    expect(pane("audio").textContent).not.toContain("under Video");
    flip(switchIn("Night mode"), true);
    await settle();
    expect(saved().at(-1)).toEqual({ night_mode: true });
  });

  it("shows a saved output that isn't connected rather than a blank choice", async () => {
    await mount({ devices: [{ name: "pulse/hdmi", description: "HDMI" }], config: { audio_device: "pulse/usb-dac" } });
    const out = selectIn("Output device");
    expect(out.value).toBe("pulse/usb-dac");
    expect(out.selectedOptions[0]!.textContent).toBe("pulse/usb-dac (not connected)");
    expect([...out.options].map((o) => o.value)).toEqual(["", "pulse/hdmi", "pulse/usb-dac"]);
    // With no list at all, it is still there, as what was saved.
    await mount({ devices: [], config: { audio_device: "pulse/usb-dac" } });
    expect(selectIn("Output device").value).toBe("pulse/usb-dac");
    expect(selectIn("Output device").selectedOptions[0]!.textContent).toBe("pulse/usb-dac (saved)");
    // Nothing extra for Automatic, for mpv's own "auto", or for a listed one.
    for (const audio_device of ["", "auto", "pulse/hdmi"]) {
      await mount({ devices: [{ name: "pulse/hdmi", description: "HDMI" }], config: { audio_device } });
      expect(selectIn("Output device").options.length).toBe(2);
    }
  });

  it("turns Forced subtitles off where the Subtitles choice leaves it nothing to do", async () => {
    await mount({ config: { sub_lang: "off", subs_forced_only: true } });
    const forced = switchIn("Forced subtitles only");
    expect(forced.disabled).toBe(true);
    expect(rowNamed("Forced subtitles only").textContent).toContain("Not used with Never or Forced only");
    pick(selectIn("Language"), "eng");
    await settle();
    expect(forced.disabled).toBe(false);
    // It applies with no language chosen too (prefs.rs), so the text no longer
    // says a language is needed.
    expect(rowNamed("Forced subtitles only").textContent).toContain("same language as the subtitles");
    expect(rowNamed("Forced subtitles only").textContent).not.toContain("With a subtitle language chosen");
    pick(selectIn("Language"), "forced");
    await settle();
    expect(forced.disabled).toBe(true);
    pick(selectIn("Language"), "");
    await settle();
    expect(forced.disabled).toBe(false);
    await mount({ config: { sub_lang: "forced" } });
    expect(switchIn("Forced subtitles only").disabled).toBe(true);
    await mount();
    expect(switchIn("Forced subtitles only").disabled).toBe(false);
  });

  it("picks who builds a music mix", async () => {
    await mount();
    const mixes = selectIn("Mixes made by");
    expect(block("Mixes", "music").contains(mixes)).toBe(true);
    expect([...mixes.options].map((o) => [o.value, o.textContent])).toEqual([
      ["aquarium", "Aquarium"],
      ["jellyfin", "Jellyfin Instant Mix"],
    ]);
    expect(rowNamed("Mixes made by").textContent).toContain("Offline, it's always Aquarium's");
    expect(mixes.value).toBe("aquarium");
    pick(mixes, "jellyfin");
    await settle();
    expect(saved().at(-1)).toEqual({ music_mix_source: "jellyfin" });
  });
});

describe("picture", () => {
  it("offers Framing alone: the picture controls were removed", async () => {
    // Brightness, contrast, saturation, gamma, zoom, aspect ratio and Reset
    // picture were removed from every app on 2026-12-12.
    await mount({ config: { pic_brightness: 10, video_zoom: 0.2, video_aspect: "4:3" } });
    expect(segments("Framing").fit).toBeTruthy();
    const names = [...document.querySelectorAll(".settings-row")].map((r) => r.textContent ?? "");
    for (const gone of ["Brightness", "Contrast", "Saturation", "Gamma", "Zoom", "Aspect ratio", "Reset picture"]) {
      expect(names.some((n) => n.includes(gone)), gone).toBe(false);
    }
    expect(vi.mocked(pb.playerCtl.setProp)).not.toHaveBeenCalledWith("video-aspect-override", expect.anything());
  });
});

describe("music: keep playing and romanized names", () => {
  it("reads both as on unless turned off, and saves each", async () => {
    await mount();
    expect(switchIn("Keep playing when the queue ends").checked).toBe(true);
    expect(switchIn("Station names in Latin letters").checked).toBe(true);
    flip(switchIn("Keep playing when the queue ends"), false);
    flip(switchIn("Station names in Latin letters"), false);
    await settle();
    expect(saved()).toEqual([{ music_autoplay: false }, { music_romanize: false }]);

    await mount({ config: { music_autoplay: false, music_romanize: false } });
    expect(switchIn("Keep playing when the queue ends").checked).toBe(false);
    expect(switchIn("Station names in Latin letters").checked).toBe(false);
    flip(switchIn("Keep playing when the queue ends"), true);
    await settle();
    expect(saved().slice(-1)).toEqual([{ music_autoplay: true }]);
  });

  it("puts each in the block the Apple app does", async () => {
    await mount();
    expect(rowNamed("Keep playing when the queue ends", block("Playing", "music"))).toBeTruthy();
    expect(rowNamed("Station names in Latin letters", block("Stations", "music"))).toBeTruthy();
  });
});

describe("downloads", () => {
  it("saves each download setting and tells the queue, reading keep-awake as on unless turned off", async () => {
    await mount({ config: { downloads_unmetered_only: true } });
    expect(switchIn("Only download on unmetered connections").checked).toBe(true);
    expect(switchIn("One conversion at a time").checked).toBe(false);
    expect(switchIn("Keep the laptop awake while downloading").checked).toBe(true);
    flip(switchIn("Keep the laptop awake while downloading"), false);
    flip(switchIn("One conversion at a time"), true);
    await settle();
    expect(saved().slice(-2)).toEqual([{ downloads_keep_awake: false }, { downloads_transcode_serial: true }]);
    expect(pb.downloadPrefsChanged).toHaveBeenCalledTimes(2);

    await mount({ config: { downloads_keep_awake: false } });
    expect(switchIn("Keep the laptop awake while downloading").checked).toBe(false);
  });

  it("offers a download audio language, the playback one until picked, and saves it", async () => {
    await mount();
    const sel = rowNamed("Download audio language", pane("storage")).querySelector("select")!;
    expect(sel.value).toBe("");
    expect(sel.options[0]!.textContent).toBe("Same as playback");
    expect(sel.options.length).toBeGreaterThan(5);
    pick(sel, "jpn");
    await settle();
    expect(saved()).toEqual([{ download_audio_lang: "jpn" }]);
    root.remove();
    await mount({ config: { download_audio_lang: "jpn" } });
    expect(rowNamed("Download audio language", pane("storage")).querySelector("select")!.value).toBe("jpn");
  });

  it("offers every download quality as the default, the original until one is picked", async () => {
    const api = await import("../../src/api");
    await mount();
    const q = rowNamed("Download quality", pane("storage")).querySelector("select")!;
    expect([...q.options].map((o) => o.value)).toEqual(api.DOWNLOAD_QUALITIES.map((d) => d.label));
    expect(q.value).toBe(api.DOWNLOAD_QUALITIES[0]!.label);
    const second = api.DOWNLOAD_QUALITIES[1]!.label;
    pick(q, second);
    await settle();
    expect(saved()).toEqual([{ download_quality: second }]);

    // jsdom answers an #id lookup from the document's first match, so the
    // page before goes before the next is drawn.
    root.remove();
    await mount({ config: { download_quality: second } });
    expect(rowNamed("Download quality", pane("storage")).querySelector("select")!.value).toBe(second);
    // A label this build doesn't know (an older config) reads as the original.
    root.remove();
    await mount({ config: { download_quality: "8K" } });
    expect(rowNamed("Download quality", pane("storage")).querySelector("select")!.value).toBe(api.DOWNLOAD_QUALITIES[0]!.label);
  });
});

describe("Library Copy", () => {
  it("the switch starts a sync and says how it went; Delete Copy asks first, then empties it", async () => {
    localStorage.removeItem("aquarium.library-copy");
    await mount();
    onInvoke("jf_request", (a: any) => ({
      status: 200,
      body: String(a.path).startsWith("/UserViews")
        ? { Items: [{ Id: "m", Name: "Films", CollectionType: "movies" }] }
        : { Items: [{ Id: "m1", Name: "Brazil", Type: "Movie" }], TotalRecordCount: 1 },
    }));
    const row = rowNamed("Keep a copy of my library");
    const sw = row.querySelector<HTMLInputElement>("input[role=switch]")!;
    expect(sw.checked).toBe(false);
    const status = () => rowNamed("Kept on this computer").querySelector(".lib-copy-status")!.textContent;
    expect(status()).toBe("Off: library pages need the server.");
    const btn = (label: string) =>
      [...rowNamed("Kept on this computer").querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent === label)!;
    expect(btn("Sync Now").disabled).toBe(true);
    sw.checked = true;
    sw.dispatchEvent(new Event("change"));
    await flush();
    await flush();
    expect(localStorage.getItem("aquarium.library-copy")).toBe("on");
    expect(status()).toBe("1 item · Synced just now");
    expect(btn("Delete Copy…").disabled).toBe(false);
    btn("Delete Copy…").click();
    expect(document.querySelector(".dialog-scrim h2, .dialog-scrim h3")?.textContent).toBe("Delete the library copy?");
    [...document.querySelectorAll<HTMLButtonElement>(".dialog-scrim button")].find((b) => b.textContent === "Delete Copy")!.click();
    await flush();
    expect(status()).toBe("Not synced yet.");
    localStorage.removeItem("aquarium.library-copy");
  });
});

describe("basic and advanced modes (the Apple app's SettingsMode)", () => {
  it("advanced by default: every row in its place, and the switch on at the foot of General", async () => {
    await mount();
    const sw = rowNamed("Advanced mode", pane("general")).querySelector<HTMLInputElement>("input")!;
    expect(sw.checked).toBe(true);
    expect(root.querySelector(".settings-advanced")).toBeNull();
    expect(rowNamed("Hardware decoding").classList.contains("held")).toBe(false);
  });

  it("basic: each pane's advanced rows sit greyed and fixed under Advanced at its foot", async () => {
    await mount({ config: { settings_advanced_mode: false } });
    const video = pane("video");
    const adv = video.querySelector<HTMLDetailsElement>("details.settings-advanced")!;
    expect(adv.open).toBe(false);
    expect(adv.querySelector("summary")?.textContent).toBe("Advanced");
    expect(adv.querySelector("p.sub")?.textContent).toMatch(/^Aquarium sets these for you in basic mode/);
    expect(video.lastElementChild).toBe(adv);
    const hw = rowNamed("Hardware decoding", video);
    expect(adv.contains(hw)).toBe(true);
    expect(hw.classList.contains("held")).toBe(true);
    expect(hw.querySelector("select")!.disabled).toBe(true);
    expect(adv.contains(rowNamed("Streaming quality", video))).toBe(true);
    // Basic rows stay where they were.
    expect(adv.contains(rowNamed("Advanced mode", pane("general")))).toBe(false);
    expect(pane("audio").querySelector(".settings-advanced")!.contains(rowNamed("Night mode"))).toBe(true);
    expect(pane("storage").querySelector(".settings-advanced")!.contains(rowNamed("Keep a copy of my library"))).toBe(true);
  });

  it("turning advanced off keeps the person's values and sets the basics; on again brings them back", async () => {
    const api = await signIn({ hwdec: "vaapi", music_mix_source: "aquarium", night_mode: true, audio_delay: 0.2 });
    onInvoke("jf_request", { status: 200, body: { Items: [], TotalRecordCount: 0 } });
    const mode = await import("../../src/settingsMode");
    const pb = await import("../../src/playback");
    // playback.ts is mocked in this file: Auto reads as off, and turning it on is a call.
    vi.mocked(pb.adaptiveWanted).mockReturnValue(false);
    vi.mocked(pb.setAdaptiveEnabled).mockClear();
    await mode.setAdvancedMode(false);
    let cfg = api.getConfig();
    expect(cfg.settings_advanced_mode).toBe(false);
    expect(cfg.hwdec).toBeNull();
    expect(cfg.music_mix_source).toBe("jellyfin");
    expect(cfg.subs_forced_only).toBe(true);
    expect(cfg.settings_own_advanced).toMatchObject({ hwdec: "vaapi", music_mix_source: "aquarium", night_mode: true, audio_delay: 0.2, __adaptive: false });
    expect(vi.mocked(pb.setAdaptiveEnabled).mock.calls).toEqual([[true]]);
    // The patch sent deletes the advanced keys (null) rather than writing values of its own.
    expect(invokeCalls("config_save").at(-1)!.args.cfg).toMatchObject({ hwdec: null, night_mode: null });
    await mode.setAdvancedMode(true);
    cfg = api.getConfig();
    expect(cfg).toMatchObject({ settings_advanced_mode: true, hwdec: "vaapi", music_mix_source: "aquarium", night_mode: true, audio_delay: 0.2, settings_own_advanced: null });
    expect(vi.mocked(pb.setAdaptiveEnabled).mock.calls.at(-1)).toEqual([false]);
    vi.mocked(pb.adaptiveWanted).mockReturnValue(true);
    localStorage.removeItem("aquarium.library-copy");
  });
});

describe("Audio › Test audio sync", () => {
  it("offers each of the clips' frame rates and plays the one picked", async () => {
    await mount();
    const r = rowNamed("Test audio sync", pane("audio"));
    const buttons = [...r.querySelectorAll<HTMLButtonElement>(".sync-rates button")];
    expect(buttons.map((b) => b.textContent)).toEqual(["24", "25", "30", "50", "60"]);
    expect(buttons[2].getAttribute("aria-label")).toBe("Test audio sync at 30 fps");
    buttons[2].click();
    expect(pb.playSyncTest).toHaveBeenCalledWith(30);
  });

  it("says why when the clip won't play", async () => {
    await mount();
    pb.playSyncTest.mockRejectedValueOnce(new Error("No sync clip for 24 fps is installed"));
    rowNamed("Test audio sync", pane("audio")).querySelector<HTMLButtonElement>(".sync-rates button")!.click();
    await settle();
    expect(document.querySelector("#toasts")?.textContent ?? document.body.textContent).toContain("No sync clip for 24 fps is installed");
  });
});

