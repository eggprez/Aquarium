// Updating the app from its GitHub releases (src-tauri/src/updates.rs): the row
// in Settings › General › About, and the daily look for a new version.
//
// The daily look is off until it is turned on. It is the one request the app
// makes to somewhere the user didn't set up, so it is theirs to allow.
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import * as api from "./api";
import { el, clear, toast } from "./ui";

export const AUTO_KEY = "update_auto_check";
const LAST_KEY = "aquarium.update-checked-at";
const EVERY = 24 * 60 * 60 * 1000;

interface Found {
  latest: string;
  available: boolean;
  size: number;
  /** False for a copy that isn't the installed package: it is told, not offered. */
  installable: boolean;
  page: string;
}

type State =
  | { at: "idle" }
  | { at: "checking" }
  | { at: "current" }
  | { at: "found"; found: Found; error?: string }
  | { at: "installing"; found: Found; percent: number }
  | { at: "installed"; version: string }
  | { at: "failed"; error: string };

// Kept here rather than on the page: a download goes on, and a finished one
// still waits for its restart, after Settings is left and opened again.
let state: State = { at: "idle" };
const drawn = new Set<() => void>();

function become(s: State): void {
  state = s;
  for (const draw of [...drawn]) draw();
}

const words = (e: any): string => e?.message ?? String(e);

/** Ask GitHub for the latest release. Says nothing itself: the row shows it. */
export async function checkForUpdate(): Promise<void> {
  if (state.at === "checking" || state.at === "installing" || state.at === "installed") return;
  become({ at: "checking" });
  try {
    const found = await invoke<Found>("update_check");
    try {
      localStorage.setItem(LAST_KEY, String(Date.now()));
    } catch {
      // Asked again next time.
    }
    become(found.available ? { at: "found", found } : { at: "current" });
  } catch (e) {
    become({ at: "failed", error: words(e) });
  }
}

async function installUpdate(found: Found): Promise<void> {
  if (state.at === "installing") return;
  become({ at: "installing", found, percent: 0 });
  let stop: (() => void) | undefined;
  try {
    stop = await listen<{ done: number; total: number }>("update-progress", (ev) => {
      const { done, total } = ev.payload;
      if (state.at !== "installing" || !(total > 0)) return;
      const percent = Math.min(100, Math.floor((done / total) * 100));
      if (percent !== state.percent) become({ at: "installing", found, percent });
    });
    become({ at: "installed", version: await invoke<string>("update_install") });
    toast("The update is installed. Restart Aquarium to use it.", "ok");
  } catch (e) {
    // Still there to be tried again.
    become({ at: "found", found, error: words(e) });
    toast(words(e), "error");
  } finally {
    stop?.();
  }
}

/** The "Updates" row: what is known, and the one button that comes next. */
export function updateRow(row: (label: string, explain: string, control: Node | null) => HTMLElement): HTMLElement {
  const box = el("div", { class: "settings-actions" });
  const root = row("Updates", " ", box);
  const line = root.querySelector(".sub") as HTMLElement;
  line.setAttribute("role", "status");
  const button = (label: string, run?: () => unknown, primary = false): HTMLElement =>
    el("button", { class: `btn small${primary ? " primary" : ""}`, ...(run ? { onClick: () => void run() } : { disabled: "" }) }, [label]);
  const link = (label: string, page: string): HTMLElement =>
    button(label, () => invoke("open_web_link", { url: page }).catch((e) => toast(words(e), "error")));

  let shown = false;
  const draw = (): void => {
    // A page that has been left stops listening the first time it is told.
    if (root.isConnected) shown = true;
    else if (shown) {
      drawn.delete(draw);
      return;
    }
    clear(box);
    const s = state;
    const say = (text: string, ...buttons: HTMLElement[]): void => {
      if (line.textContent !== text) line.textContent = text;
      box.append(...buttons);
    };
    switch (s.at) {
      case "idle":
        return say("Asks GitHub whether a newer version has been released.", button("Check for Updates", checkForUpdate));
      case "checking":
        return say("Asking GitHub…", button("Checking…"));
      case "current":
        return say("You have the latest version.", button("Check Again", checkForUpdate));
      case "failed":
        return say(s.error, button("Try Again", checkForUpdate));
      case "found": {
        const mb = s.found.size > 0 ? ` (${Math.max(1, Math.round(s.found.size / 1e6))} MB)` : "";
        const news = link("What's New", s.found.page);
        if (!s.found.installable) {
          return say(`Version ${s.found.latest} is available. This copy wasn't installed from the .deb package, so it can't update itself.`, link("Open Download Page", s.found.page));
        }
        return say(
          s.error ?? `Version ${s.found.latest} is available${mb}. Installing asks for your password.`,
          news,
          button(s.error ? "Try Again" : "Install", () => installUpdate(s.found), true)
        );
      }
      case "installing":
        return say(
          s.percent < 100 ? `Downloading version ${s.found.latest}: ${s.percent}%` : `Installing version ${s.found.latest}…`,
          button("Installing…")
        );
      case "installed":
        return say(
          `Version ${s.version} is installed and starts the next time Aquarium opens. Restarting stops what's playing; downloads carry on afterwards.`,
          button("Restart Now", () => invoke("update_restart"), true)
        );
    }
  };
  drawn.add(draw);
  draw();
  return root;
}

/** Once the shell is up: look for a new version if that is turned on and it
 *  hasn't been done today. Only news is worth a word; a failure waits a day. */
export async function dailyUpdateCheck(): Promise<void> {
  if (api.getConfig()?.[AUTO_KEY] !== true || api.isOffline()) return;
  try {
    const since = Date.now() - Number(localStorage.getItem(LAST_KEY) ?? 0);
    if (since >= 0 && since < EVERY) return;
  } catch {
    // No memory of it: look.
  }
  await checkForUpdate();
  if (state.at === "found") toast(`Aquarium ${state.found.latest} is available. Install it in Settings › General.`, "info");
}
