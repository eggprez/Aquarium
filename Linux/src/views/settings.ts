import { invoke } from "@tauri-apps/api/core";
import * as api from "../api";
import * as audio from "../audio";
import * as iptv from "../iptv";
import * as libraryCopy from "../libraryCopy";
import * as settingsMode from "../settingsMode";
import { cachedLineup, loadLineup, refreshNow as refreshLineup } from "../lineup";
import { getMixPoints, presetName } from "../stations";
import { el, clear, toast, openDialog, wordmark, qualityOption } from "../ui";
import {
  isAdaptiveEnabled,
  setAdaptiveEnabled,
  speedCheckEnabled,
  defaultBitrate,
  holdQuality,
  QUALITY_CHOICES,
  playerCtl,
  AUDIO_DELAY_STEP,
  setLiveSetting,
  downloadPrefsChanged,
  getDownloadConcurrency,
  setDownloadConcurrency,
  MAX_DOWNLOAD_CONCURRENCY,
  playSyncTest,
  SYNC_TEST_RATES,
} from "../playback";
import { getThemePref, setThemePref, type ThemePref } from "../theme";
import { openMixDialog } from "./music";
import { clearsAbandoned, continueWatchingHides } from "../continueWatching";
import { seerrSettingsBlock } from "./seerrSettings";
import { AUTO_KEY, checkForUpdate, updateRow } from "../updates";

// ---------- Panes ----------

/**
 * The panes: the same groups, under the same names and in the same order, as
 * the Apple app's Settings (a list of pages on a phone, tabs on a Mac). The
 * blocks and rows inside each are named and ordered as they are there too. The id is
 * what follows `#/settings/` in the address, so a pane can be linked to.
 */
const PANES = [
  ["general", "General"],
  ["account", "Account"],
  ["video", "Video"],
  ["audio", "Audio"],
  ["subtitles", "Subtitles"],
  ["music", "Music"],
  ["livetv", "Live TV"],
  ["storage", "Storage"],
] as const;
type PaneId = (typeof PANES)[number][0];

const PANE_KEY = "aquarium.settings-pane";

function isPane(v: unknown): v is PaneId {
  return PANES.some(([id]) => id === v);
}

/** The pane to open on: the one asked for, else the one in the address, else
 *  the one last looked at. */
function startingPane(asked?: string): PaneId {
  const fromHash = location.hash.match(/^#\/settings\/([^/?]+)/)?.[1];
  let remembered: string | null = null;
  try {
    remembered = localStorage.getItem(PANE_KEY);
  } catch {
    // No memory of it; General will do.
  }
  for (const v of [asked, fromHash, remembered]) {
    const id = v?.toLowerCase();
    if (isPane(id)) return id;
  }
  return "general";
}

// ---------- Rows and controls ----------

let rowSeq = 0;

/**
 * One labelled setting. Every row on this page is a name, a sentence saying
 * what the setting actually does, and a control — the sentence being the part
 * that stops a settings page from being a list of words you have to guess at.
 * The control is tied to both, so a screen reader announces a switch by the
 * row's name rather than as "switch, on". `extra` goes under the sentence: a
 * status line the row's own button fills in.
 */
export function row(label: string, explain: string, control: Node | null, extra: Node | null = null): HTMLElement {
  const id = `set-${++rowSeq}`;
  const lbl = el("div", { class: "lbl", id: `${id}-l` }, [label]);
  const sub = explain ? el("div", { class: "sub", id: `${id}-s` }, [explain]) : null;
  if (control instanceof HTMLElement) {
    const field = control.matches("input, select, [role=radiogroup]")
      ? control
      : control.querySelector("input, select");
    if (field && !field.hasAttribute("aria-label")) {
      field.setAttribute("aria-labelledby", lbl.id);
      if (sub) field.setAttribute("aria-describedby", sub.id);
    }
  }
  return el("div", { class: "settings-row" }, [el("div", {}, [lbl, sub, extra]), control]);
}

/** A row that only means something when the server converts: blurred and dead,
 *  and saying so, for an account it won't convert for. */
export function convertingRow(r: HTMLElement): HTMLElement {
  if (api.canTranscode()) return r;
  r.classList.add("no-transcode");
  r.title = api.TRANSCODE_NOTE;
  r.querySelectorAll<HTMLInputElement | HTMLSelectElement>("input, select, button").forEach((c) => (c.disabled = true));
  r.querySelector(".lbl")!.after(el("div", { class: "nt-why" }, [api.TRANSCODE_UNAVAILABLE]));
  return r;
}

/** A sentence on its own at the foot of a block. */
function note(text: string, control: Node | null = null): HTMLElement {
  return el("div", { class: "settings-row" }, [el("div", { class: "sub" }, [text]), control]);
}

function block(title: string, rows: (Node | null)[], cls = ""): HTMLElement {
  return el("div", { class: `settings-block${cls ? ` ${cls}` : ""}` }, [el("h3", {}, [title]), ...rows]);
}

function saveFailed(): void {
  toast("Couldn't save that setting", "error");
}

/** A `<select>` bound to one config key, saved the moment it changes. */
export function choice(
  cfg: any,
  key: string,
  options: [value: string, label: string][],
  onPicked?: (value: string) => void
): HTMLSelectElement {
  const select = el("select", {
    class: "control md",
    onChange: (ev: Event) => {
      const value = (ev.target as HTMLSelectElement).value;
      void api.saveConfig({ [key]: value }).catch(saveFailed);
      onPicked?.(value);
    },
  }, options.map(([value, label]) => el("option", { value }, [label]))) as HTMLSelectElement;
  select.value = typeof cfg[key] === "string" ? cfg[key] : options[0]![0];
  return select;
}

/**
 * Battery saver. Stored as "auto" / "on" / "off"; configs from
 * before Automatic existed hold a plain true/false, which still mean on and
 * off. Unset is Automatic.
 */
function batteryRenderChoice(cfg: any): HTMLSelectElement {
  const v = cfg.battery_render;
  const current = v === true || v === "on" ? "on" : v === false || v === "off" ? "off" : "auto";
  const select = choice({ battery_render: current }, "battery_render", [
    ["auto", "Automatic — on battery or power saver"],
    ["off", "Off — best picture"],
    ["on", "Always — lighter on the GPU"],
  ]);
  return select;
}

/**
 * An on/off switch: a real checkbox, so Space flips it and Tab reaches it,
 * drawn as a track and a thumb.
 */
export function switchControl(on: boolean, onChange: (on: boolean) => void): HTMLElement {
  const input = el("input", { type: "checkbox", role: "switch", class: "switch-input" }) as HTMLInputElement;
  input.checked = on;
  input.addEventListener("change", () => onChange(input.checked));
  return el("label", { class: "switch" }, [input, el("span", { class: "switch-track", "aria-hidden": "true" })]);
}

/** A switch bound to one true/false config key. */
export function toggle(cfg: any, key: string, onPicked?: (value: boolean) => void): HTMLElement {
  return switchControl(cfg[key] === true, (on) => {
    void api.saveConfig({ [key]: on }).catch(saveFailed);
    onPicked?.(on);
  });
}

/**
 * A choice between a few things that are all worth seeing at once. Radio
 * buttons underneath, so the arrow keys move along it.
 */
export function segmented<T extends string>(
  options: [value: T, label: string][],
  current: T,
  onPicked: (value: T) => void
): HTMLElement {
  const name = `seg-${++rowSeq}`;
  return el("div", { class: "segmented", role: "radiogroup" }, options.map(([value, label]) => {
    const input = el("input", { type: "radio", name, value }) as HTMLInputElement;
    input.checked = value === current;
    input.addEventListener("change", () => {
      if (input.checked) onPicked(value);
    });
    return el("label", { class: "segment" }, [input, el("span", {}, [label])]);
  }));
}

/**
 * A slider that applies to the running player as it moves and saves once the
 * movement stops. `format` turns the slider's number into what the readout
 * says. `scale` turns it into the value that is stored and sent to mpv, and
 * `unscale` reads a stored value back onto the slider, for a setting shown in
 * other units than it is kept in. `live` is what the running player is sent,
 * when that differs from what is stored.
 */
function slider(
  cfg: any,
  key: string,
  prop: string,
  range: { min: number; max: number; step?: number; fallback: number },
  format: (v: number) => string,
  scale: (v: number) => number = (v) => v,
  unscale: (stored: number) => number = (v) => v,
  live?: (v: number) => number
): { control: HTMLElement; reset: () => void } {
  const apply = (v: number): void =>
    live ? setLiveSetting(key, prop, scale(v), live(v)) : setLiveSetting(key, prop, scale(v));
  const stored = Number(cfg[key]);
  const initial =
    cfg[key] != null && isFinite(stored)
      ? Math.max(range.min, Math.min(range.max, unscale(stored)))
      : range.fallback;
  const readout = el("span", { class: "settings-value" }, [format(initial)]);
  // `pb-range` carries the app's slider look (the two-tone track is drawn from
  // a `--fill` custom property rather than by the browser).
  const input = el("input", {
    type: "range",
    class: "pb-range settings-range",
    min: String(range.min),
    max: String(range.max),
    step: String(range.step ?? 1),
    value: String(initial),
  }) as HTMLInputElement;
  const paint = (v: number): void => {
    const pct = ((v - range.min) / (range.max - range.min)) * 100;
    input.style.setProperty("--fill", `${Math.max(0, Math.min(100, pct))}%`);
    readout.textContent = format(v);
    input.setAttribute("aria-valuetext", format(v));
  };
  paint(initial);
  input.addEventListener("input", () => {
    const v = parseFloat(input.value);
    paint(v);
    apply(v);
  });
  return {
    control: el("div", { class: "settings-slider" }, [input, readout]),
    reset: () => {
      input.value = String(range.fallback);
      paint(range.fallback);
      apply(range.fallback);
    },
  };
}

/**
 * Languages offered for the audio and subtitle defaults, as mpv matches them:
 * the values are the language tags carried in the media itself. Several
 * languages have two ISO codes in circulation (French is both `fre` and `fra`)
 * and files in the wild use either, so both are listed — mpv takes a preference
 * list and stops at the first track that matches any entry.
 */
export const LANGUAGES: [code: string, name: string][] = [
  ["eng", "English"],
  ["spa", "Spanish"],
  ["fre,fra", "French"],
  ["ger,deu", "German"],
  ["ita", "Italian"],
  ["por", "Portuguese"],
  ["dut,nld", "Dutch"],
  ["swe", "Swedish"],
  ["nor", "Norwegian"],
  ["dan", "Danish"],
  ["fin", "Finnish"],
  ["pol", "Polish"],
  ["cze,ces", "Czech"],
  ["hun", "Hungarian"],
  ["gre,ell", "Greek"],
  ["rus", "Russian"],
  ["ukr", "Ukrainian"],
  ["tur", "Turkish"],
  ["ara", "Arabic"],
  ["heb", "Hebrew"],
  ["hin", "Hindi"],
  ["jpn", "Japanese"],
  ["kor", "Korean"],
  ["chi,zho", "Chinese"],
  ["tha", "Thai"],
  ["vie", "Vietnamese"],
];

/** How the app last saw a stream actually being decoded (see main.ts). */
function lastDecoder(): string | null {
  try {
    return localStorage.getItem("aquarium.hwdec-last");
  } catch {
    return null;
  }
}

const DECODER_NAMES: Record<string, string> = {
  vaapi: "VAAPI (GPU)",
  "vaapi-copy": "VAAPI (GPU, copy-back)",
  nvdec: "NVDEC (GPU)",
  "nvdec-copy": "NVDEC (GPU, copy-back)",
  vulkan: "Vulkan (GPU)",
  drm: "DRM (GPU)",
  no: "Software (CPU)",
};

// The player's remembered Fit / Fill (see `fillOn` in main.ts, which reads the
// same key when a film starts).
const FILL_KEY = "aquarium.fill";

function fillDefault(): boolean {
  try {
    return localStorage.getItem(FILL_KEY) === "1";
  } catch {
    return false;
  }
}

function setFillDefault(on: boolean): void {
  try {
    localStorage.setItem(FILL_KEY, on ? "1" : "0");
  } catch {
    // Not remembered, that's all.
  }
  // Whatever is playing now follows, and so does the player bar's Fill pill.
  void playerCtl.setProp("panscan", on ? 1 : 0).catch(() => {});
  document.getElementById("pb-fill")?.classList.toggle("on", on);
}

/** The picker's steps, in milliseconds: half a second either way. */
const AUDIO_DELAY_MAX_MS = 500;

function audioDelayName(ms: number): string {
  if (ms === 0) return "In step";
  return ms < 0 ? `Sound ${-ms} ms earlier` : `Sound ${ms} ms later`;
}

/**
 * The saved audio delay, the one the player's own − / + buttons move. Its
 * steps are theirs; a value set from the keyboard beyond the half second
 * offered here is listed as well, so opening Settings never changes it.
 */
function audioDelayChoice(cfg: any): HTMLSelectElement {
  const stepMs = Math.round(AUDIO_DELAY_STEP * 1000);
  const saved = Number(cfg.audio_delay);
  const current = isFinite(saved) ? Math.round(saved * 1000) : 0;
  const values: number[] = [];
  for (let ms = -AUDIO_DELAY_MAX_MS; ms <= AUDIO_DELAY_MAX_MS; ms += stepMs) values.push(ms);
  if (!values.includes(current)) {
    values.push(current);
    values.sort((a, b) => a - b);
  }
  const select = el("select", {
    class: "control md",
    onChange: () => {
      // Saves it and, when something is playing, moves the sound there and
      // then; with nothing playing the second half fails, which is fine.
      void playerCtl.setAudioDelay(parseInt(select.value, 10) / 1000).catch(() => {});
    },
  }, values.map((ms) => el("option", { value: String(ms) }, [audioDelayName(ms)]))) as HTMLSelectElement;
  select.value = String(current);
  return select;
}

const FORCED_EXPLAIN =
  "When the audio is in the same language as the subtitles, shows only the forced subtitles.";
const FORCED_UNUSED =
  "Not used with Never or Forced only above.";

/**
 * The Forced subtitles only switch, which only means something when the
 * Language choice leaves mpv to pick a track: with “Never” nothing is picked and with
 * “Forced only” only forced tracks are (prefs.rs drops it in both). It is
 * turned off there, saying why, rather than left to do nothing.
 */
function forcedSubtitlesRow(cfg: any): { row: HTMLElement; sync: (subLang: string) => void } {
  const control = toggle(cfg, "subs_forced_only");
  const r = row("Forced subtitles only", FORCED_EXPLAIN, control);
  const input = control.querySelector("input") as HTMLInputElement;
  const sub = r.querySelector(".sub") as HTMLElement;
  const sync = (subLang: string): void => {
    const unused = subLang === "off" || subLang === "forced";
    input.disabled = unused;
    sub.textContent = unused ? FORCED_UNUSED : FORCED_EXPLAIN;
  };
  sync(typeof cfg.sub_lang === "string" ? cfg.sub_lang : "");
  return { row: r, sync };
}

// Subtitle size is kept as mpv's font size, where 38 is the size a track asks
// for; the slider shows it as a percentage of that, as the Apple app does, and
// the player is sent the same percentage as `sub-scale` (see prefs.rs).
const SUB_FONT_BASE = 38;

/** How downloads behave on this laptop: how many at once, the network they
 *  use, the server's encoder, whether the machine stays up for them, and
 *  where they are kept. */
/** "Synced 5 min ago". */
function syncedAgo(at: number, now = Date.now()): string {
  const min = Math.round((now - at) / 60_000);
  if (min < 1) return "Synced just now";
  if (min < 60) return `Synced ${min} min ago`;
  const h = Math.round(min / 60);
  if (h < 24) return `Synced ${h} hour${h === 1 ? "" : "s"} ago`;
  const d = Math.round(h / 24);
  return `Synced ${d} day${d === 1 ? "" : "s"} ago`;
}

/** What the copy holds and where its sync has got to, in a line. */
export function libraryCopyLine(st: libraryCopy.CopyStatus, now = Date.now()): string {
  if (!st.enabled) return "Off: library pages need the server.";
  if (st.syncing) {
    return st.progress?.library
      ? `Syncing ${st.progress.library}… ${st.progress.done.toLocaleString()} items`
      : "Syncing…";
  }
  if (st.error && !st.ready) return `Couldn't sync: ${st.error}`;
  if (!st.ready) return "Not synced yet.";
  const parts = [`${st.items.toLocaleString()} item${st.items === 1 ? "" : "s"}`, syncedAgo(st.syncedAt!, now)];
  if (st.error) parts.push(`last try failed: ${st.error}`);
  return parts.join(" · ");
}

/**
 * The Library Copy (libraryCopy.ts), as the Apple app's Settings has it: the
 * switch, what is kept, Sync Now and Delete.
 */
function libraryCopyBlock(): HTMLElement {
  const line = el("div", { class: "sub lib-copy-status" }, [""]);
  const syncBtn = el("button", { class: "btn small", onClick: () => void api.syncLibraryCopy() }, ["Sync Now"]) as HTMLButtonElement;
  const deleteBtn = el("button", {
    class: "btn small danger",
    onClick: () =>
      openDialog({
        title: "Delete the library copy?",
        body: [el("p", {}, ["Library pages go back to needing the server until the next sync."])],
        actions: [
          { label: "Cancel" },
          { label: "Delete Copy", danger: true, run: () => libraryCopy.wipe() },
        ],
      }),
  }, ["Delete Copy…"]) as HTMLButtonElement;
  const sw = switchControl(libraryCopy.isEnabled(), (on) => void api.setLibraryCopy(on));
  const paint = (): void => {
    const st = libraryCopy.status();
    line.textContent = libraryCopyLine(st);
    syncBtn.disabled = !st.enabled || st.syncing || api.isOffline();
    deleteBtn.disabled = !st.ready || st.syncing;
  };
  const onChange = (): void => {
    if (!document.contains(line)) {
      document.removeEventListener("aquarium-library-copy", onChange);
      return;
    }
    paint();
  };
  document.addEventListener("aquarium-library-copy", onChange);
  paint();
  return block("Library Copy", [
    row(
      "Keep a copy of my library",
      "Every film, show, season and episode is kept on this computer, so library pages open with the server out of reach. After the first sync only what changed is fetched.",
      sw
    ),
    row("Kept on this computer", "", el("div", { class: "row-actions" }, [syncBtn, deleteBtn]), line),
  ]);
}

function downloadsBlock(cfg: any, downloadsDir: string): HTMLElement {
  const changed = (): void => downloadPrefsChanged();
  const parallel = el("select", {
    class: "control md",
    onChange: () => setDownloadConcurrency(parseInt(parallel.value, 10)),
  }, Array.from({ length: MAX_DOWNLOAD_CONCURRENCY }, (_, i) =>
    el("option", { value: String(i + 1) }, [i === 0 ? "1 at a time" : `${i + 1} at a time`])
  )) as HTMLSelectElement;
  parallel.value = String(getDownloadConcurrency());
  const quality = el("select", {
    class: "control md",
    onChange: () => void api.saveConfig({ download_quality: quality.value }).catch(saveFailed),
  }, api.DOWNLOAD_QUALITIES.map((q) => qualityOption(q.label, q.label, !q.original))) as HTMLSelectElement;
  quality.value = api.defaultDownloadQuality().label;
  return block("Downloads", [
    row(
      "Download quality",
      "Every Download menu offers this first. A conversion that would be bigger than the original is swapped for it.",
      quality
    ),
    row(
      "Downloads at once",
      "With one conversion at a time on, this counts original-quality files, and a conversion runs beside them.",
      parallel
    ),
    convertingRow(row(
      "One conversion at a time",
      "The server converts one download at a time, in a slot of its own, so original-quality files never wait behind it.",
      toggle(cfg, "downloads_transcode_serial", changed)
    )),
    convertingRow(row(
      "Download audio language",
      "A converted download keeps one soundtrack: this one when the file has it. Original-quality files keep every soundtrack.",
      choice(cfg, "download_audio_lang", [
        ["", "Same as playback"],
        ...LANGUAGES.map(([code, name]) => [code, name] as [string, string]),
      ])
    )),
    row(
      "Only download on unmetered connections",
      "Downloads pause on a hotspot or any network marked metered, and carry on afterwards.",
      toggle(cfg, "downloads_unmetered_only", changed)
    ),
    row(
      "Keep the laptop awake while downloading",
      "The screen still dims and locks.",
      // On unless turned off, so the switch reads an unset key as on.
      toggle({ downloads_keep_awake: cfg.downloads_keep_awake !== false }, "downloads_keep_awake", changed)
    ),
    row(
      "Kept in",
      downloadsDir,
      el("button", {
        class: "btn small",
        onClick: () =>
          void invoke("downloads_reveal", { itemIds: [] }).catch((e) =>
            toast(typeof e === "string" ? e : "Couldn't open the downloads folder", "error")
          ),
      }, ["Show in Files"])
    ),
  ]);
}

/**
 * Settings, a pane at a time. `pane` is the part of the address after
 * `#/settings/`; without it the address is read here, and failing that the
 * pane last looked at opens.
 */
export async function renderSettings(root: HTMLElement, onLogout: () => void, pane?: string): Promise<void> {
  clear(root);
  const s = api.getSession();
  const cfg = api.getConfig();
  // Put on the page before the first await, so a render that has since been
  // navigated away from (or overtaken by a newer one) can tell, and stops
  // instead of appending its blocks to someone else's page.
  const title = el("h1", { class: "page-title" }, ["Settings"]);
  root.append(title);
  const info: any = await invoke("app_info").catch(() => ({}));
  if (!document.contains(title)) return;

  // ---------- The pane list and the panes ----------
  const tabs = new Map<PaneId, HTMLButtonElement>();
  const panels = new Map<PaneId, HTMLElement>();
  let shown: PaneId | null = null;

  const show = (id: PaneId, byHand: boolean): void => {
    if (id === shown) return;
    shown = id;
    for (const [pid, tab] of tabs) {
      const on = pid === id;
      tab.classList.toggle("active", on);
      tab.setAttribute("aria-selected", String(on));
      // One stop in the Tab order for the whole list; the arrows move in it.
      tab.tabIndex = on ? 0 : -1;
      panels.get(pid)!.toggleAttribute("hidden", !on);
    }
    try {
      localStorage.setItem(PANE_KEY, id);
    } catch {
      // The pane just isn't remembered.
    }
    if (!byHand) return;
    // The address follows the pane without a navigation of its own: the page
    // is not rebuilt, and Back still leaves Settings in one step.
    history.replaceState(history.state, "", `#/settings/${id}`);
    root.scrollTo({ top: 0, behavior: "instant" as ScrollBehavior });
  };

  const paneList = el("div", { class: "settings-panes", role: "tablist", "aria-label": "Settings" });
  const paneBody = el("div", { class: "settings-pane-body" });
  for (const [id, name] of PANES) {
    const tab = el("button", {
      class: "settings-pane-tab",
      type: "button",
      role: "tab",
      id: `settings-tab-${id}`,
      "aria-controls": `settings-pane-${id}`,
      onClick: () => show(id, true),
    }, [name]) as HTMLButtonElement;
    const panel = el("section", {
      class: "settings-pane",
      role: "tabpanel",
      id: `settings-pane-${id}`,
      "aria-labelledby": `settings-tab-${id}`,
      hidden: "",
    });
    tabs.set(id, tab);
    panels.set(id, panel);
    paneList.append(tab);
    paneBody.append(panel);
  }
  // The list is a column in a wide window and a strip in a narrow one, so
  // either pair of arrows steps through it.
  paneList.addEventListener("keydown", (ev) => {
    const order = PANES.map(([id]) => id);
    const at = order.indexOf(shown ?? "general");
    let to = -1;
    if (ev.key === "ArrowDown" || ev.key === "ArrowRight") to = (at + 1) % order.length;
    else if (ev.key === "ArrowUp" || ev.key === "ArrowLeft") to = (at - 1 + order.length) % order.length;
    else if (ev.key === "Home") to = 0;
    else if (ev.key === "End") to = order.length - 1;
    if (to < 0) return;
    ev.preventDefault();
    show(order[to]!, true);
    tabs.get(order[to]!)!.focus();
  });
  root.append(el("div", { class: "settings-layout" }, [paneList, paneBody]));
  show(startingPane(pane), false);
  const into = (id: PaneId, ...blocks: (Node | null)[]): void => {
    panels.get(id)!.append(...blocks.filter((b): b is Node => b != null));
  };

  // ---------- General ----------
  // Appearance is applied immediately, no Save needed.
  into(
    "general",
    block("Appearance", [
      row(
        "Theme",
        "The player's controls are always dark.",
        segmented<ThemePref>(
          [
            ["auto", "Match system"],
            ["light", "Light"],
            ["dark", "Dark"],
          ],
          getThemePref(),
          (value) => {
            void setThemePref(value).catch(() => toast("Couldn't save appearance setting", "error"));
          }
        )
      ),
    ]),
    block("Home", [
      row(
        "Hide movies in Continue Watching",
        "Leaves movies off the row. They still resume where you stopped.",
        toggle({ hide_continue_movies: continueWatchingHides("movies", cfg) }, "hide_continue_movies")
      ),
      row(
        "Hide TV shows in Continue Watching",
        "Leaves episodes off the row. Next Up still has your shows.",
        toggle({ hide_continue_shows: continueWatchingHides("shows", cfg) }, "hide_continue_shows")
      ),
      row(
        "Clear old unfinished episodes",
        "Forgets where you stopped in an episode once you're more than one episode past it and haven't touched it for a month. It stays unwatched.",
        toggle({ home_clear_abandoned: clearsAbandoned(cfg) }, "home_clear_abandoned")
      ),
    ]),
    // Next Up: what the server's Next Up offers, and for how long. Sent with
    // every Next Up request, so the row follows at once.
    block("Next Up", [
      row(
        "Keep shows on Next Up for",
        "Counted from when you last watched the show. Applies in other Jellyfin apps too.",
        choice(
          { next_up_days: String(cfg.next_up_days ?? "0") },
          "next_up_days",
          api.NEXT_UP_DAY_CHOICES.map((d) => [String(d), api.nextUpDaysLabel(d)] as [string, string]).sort((a, b) =>
            a[0] === "0" ? 1 : b[0] === "0" ? -1 : Number(a[0]) - Number(b[0])
          )
        )
      ),
      row(
        "Show part-watched episodes",
        "Off, an episode you've started appears only in Continue Watching.",
        toggle({ next_up_in_progress: cfg.next_up_in_progress !== false }, "next_up_in_progress")
      ),
      row(
        "Show rewatches",
        "Offers the next episode of a show you're watching again, even if you've seen it.",
        toggle(cfg, "next_up_rewatching")
      ),
    ]),
    block("Keyboard", [
      note(
        "Space pause · ←/→ seek · ↑/↓ volume · m mute · [ / ] speed · z / Z subtitle delay · f fullscreen · Esc exit. Media keys work too."
      ),
    ]),
    block(
      "About",
      [
        el("div", { class: "about-row" }, [
          el("img", { src: "/aquarium-logo.svg", alt: "", width: "48", height: "48" }),
          el("div", {}, [
            el("div", { class: "about-name" }, [
              wordmark(),
              el("span", { class: "about-version" }, [info.version ? `v${info.version}` : ""]),
            ]),
            el("div", { class: "sub" }, ["A lightweight Jellyfin client. Playback engine: mpv."]),
          ]),
        ]),
        updateRow(row),
        row(
          "Check for updates daily",
          "Asks GitHub once a day while Aquarium is in use, and tells you when there's a new version. Nothing installs by itself.",
          toggle(cfg, AUTO_KEY, (on) => {
            if (on) void checkForUpdate();
          })
        ),
        row(
          "mpv",
          `Running ${info.mpv ?? "libmpv2"}, linked in-process — no separate mpv install needed.`,
          null
        ),
      ],
      "about-block"
    )
  );

  // ---------- Account ----------
  const signOut = async (btn: HTMLButtonElement): Promise<void> => {
    btn.disabled = true;
    btn.textContent = "Signing out…";
    try {
      const res = await api.logout();
      // Signing out only means something if the server agrees. When it
      // can't be reached the token is still live over there, and the
      // user is the one who needs to know that.
      if (!res.revoked) {
        toast(
          res.pending
            ? "Signed out here, but the server couldn't be reached to end the session — Aquarium will keep retrying."
            : "Signed out here, but the session could not be ended on the server. Revoke this device in Jellyfin → Dashboard → Devices.",
          "error"
        );
      }
    } catch {
      toast("Sign out failed", "error");
    }
    onLogout();
  };
  const serverName = s?.server ?? "this server";
  const offline = api.isOffline();
  const pill = (ok: boolean, text: string, dot = false): HTMLElement =>
    el("span", { class: `sync-pill${ok ? " ok" : " warn"}` }, [
      dot ? el("span", { class: "status-dot", "aria-hidden": "true" }) : null,
      text,
    ]);
  const serverBlock = block("Server", [
    s
      ? row(
          "Signed in as",
          "What you watch here is recorded against this account.",
          el("span", { class: "settings-value" }, [s.userName])
        )
      : null,
    row(
      "Server",
      s ? "The address Aquarium talks to." : "No Jellyfin server is signed in.",
      el("span", { class: "settings-value" }, [s?.server ?? "Not connected"])
    ),
    // Whether the link to the server is encrypted. A LAN-only server over
    // plain HTTP is a defensible choice; not knowing which one you have is
    // not, and this used to be invisible.
    row(
      "Connection",
      info.server_secure
        ? "Encrypted with HTTPS."
        : "Not encrypted. Anyone on the network can see your sign-in and what you watch.",
      pill(!!info.server_secure, info.server_secure ? "HTTPS" : "HTTP")
    ),
    // The server's own id, recorded at sign-in. Re-checked before the app
    // authenticates, so an edited config.json can't quietly redirect the
    // token to somewhere else.
    row(
      "Server identity",
      info.server_pinned
        ? "Aquarium won't sign in if a different server answers at this address."
        : "Recorded the next time this server answers.",
      pill(!!info.server_pinned, info.server_pinned ? "Pinned" : "Unpinned")
    ),
    // Where the access token actually lives. It used to be written in
    // plaintext into config.json; it now goes to the desktop keyring, and
    // when that isn't available the user deserves to know it fell back.
    row(
      "Sign-in saved in",
      info.token_storage === "keyring"
        ? "Your sign-in is kept in the desktop keyring."
        : "No keyring is available, so your sign-in is in ~/.config/aquarium/config.json. Install or unlock one (gnome-keyring, KWallet) to secure it.",
      pill(info.token_storage === "keyring", info.token_storage === "keyring" ? "Keyring" : "Config file")
    ),
    s
      ? row(
          "Status",
          "Offline means the server didn't answer the last time Aquarium asked.",
          pill(!offline, offline ? "Offline" : "Connected", true)
        )
      : null,
    // A previous sign-out never got confirmed by the server, so that token is
    // still valid over there. The retry runs at every launch, but the user
    // may want to kill it from the Jellyfin dashboard rather than wait.
    info.revocation_pending
      ? row(
          "Unfinished sign-out",
          "A previous sign-out couldn't reach the server, so that session may still be active. Aquarium retries at every launch; to end it now, remove this device in Jellyfin → Dashboard → Devices.",
          pill(false, "Pending")
        )
      : null,
  ]);
  // Last on the pane, as it is on a phone: the one row here that undoes the rest.
  const signOutBlock = block("Sign out", [
    row(
      "Sign out",
      "Ends your session on the server. Downloads stay.",
      el("button", {
        class: "btn danger",
        onClick: (ev: Event) => {
          const btn = ev.currentTarget as HTMLButtonElement;
          // One click used to end the session. It is asked first now, as
          // anything that needs a password to undo should be.
          openDialog({
            title: `Sign out of ${serverName}?`,
            body: [
              el("p", {}, [
                "Your session on the server is ended and this account is forgotten on this device. Downloads stay where they are; signing in again asks for the password.",
              ]),
            ],
            actions: [
              { label: "Cancel", primary: true },
              { label: "Sign Out", danger: true, run: () => void signOut(btn) },
            ],
          });
        },
      }, ["Sign out…"])
    ),
  ]);

  // Accounts: everyone signed in on this device, switched between without a
  // password, each with its own token in the keyring. First on the pane, above
  // the facts about the connection, as in the Apple app: who is signed in is
  // what the pane is opened to change.
  const accountsBlock = block("Accounts", []);
  into("account", accountsBlock, serverBlock);
  const drawAccounts = async (): Promise<void> => {
    const list = await api.listAccounts();
    if (!document.contains(accountsBlock)) return;
    accountsBlock.querySelectorAll(".settings-row").forEach((n) => n.remove());
    for (const a of list) {
      const where = a.server_name || a.server.replace(/^https?:\/\//, "");
      const controls = a.current
        ? el("span", { class: "sync-pill ok" }, ["In use"])
        : el("div", { class: "settings-actions" }, [
            el("button", {
              class: "btn small",
              title: "Sign in as this account. Switching is instant and needs no password.",
              onClick: () => document.dispatchEvent(new CustomEvent("aquarium-account-switch", { detail: { key: a.key } })),
            }, ["Switch"]),
            el("button", {
              class: "btn small danger",
              onClick: () =>
                openDialog({
                  title: `Sign ${a.user_name} out of this device?`,
                  body: [el("p", {}, [`Their session on ${where} is ended and the account is removed from this device. The account in use isn't touched.`])],
                  actions: [
                    { label: "Cancel", primary: true },
                    {
                      label: "Sign Out",
                      danger: true,
                      run: async () => {
                        try {
                          const r = await api.forgetAccount(a.key);
                          if (!r.revoked) toast("Removed here, but the server couldn't be reached to end that session.", "error");
                        } catch (e: any) {
                          toast(e.message ?? "Couldn't sign that account out", "error");
                        }
                        void drawAccounts();
                      },
                    },
                  ],
                }),
            }, ["Sign Out of This Device"]),
          ]);
      accountsBlock.append(row(a.user_name || "Unnamed user", where, controls));
    }
    accountsBlock.append(
      row(
        "Add account",
        "Sign in to another user or server without signing this one out.",
        el("button", {
          class: "btn small",
          onClick: () => document.dispatchEvent(new CustomEvent("aquarium-add-account")),
        }, ["Add Account…"])
      )
    );
  };
  await drawAccounts();
  if (!document.contains(title)) return;

  // Requests: a Seerr server beside this Jellyfin server, signed in to with
  // the account in use (views/seerrSettings.ts).
  if (s) into("account", seerrSettingsBlock());

  // Quick Connect, the approving side: a device signing in to this server
  // shows a code, and entering it here signs that device in as this user.
  const qcInput = el("input", {
    class: "control md qc-code",
    type: "text",
    inputmode: "numeric",
    autocomplete: "off",
    placeholder: "6-digit code",
    maxlength: "6",
    "aria-label": "Quick Connect code",
  }) as HTMLInputElement;
  const qcOutcome = el("div", { class: "sub", hidden: "" });
  const qcButton = el("button", { class: "btn small", disabled: "" }, ["Approve…"]) as HTMLButtonElement;
  const qcSay = (text: string, tone: "ok" | "warn" | "bad") => {
    qcOutcome.textContent = text;
    qcOutcome.className = `sub qc-outcome ${tone}`;
    qcOutcome.removeAttribute("hidden");
  };
  qcInput.addEventListener("input", () => {
    // Digits only, and the six of them.
    const digits = qcInput.value.replace(/\D/g, "").slice(0, 6);
    if (digits !== qcInput.value) qcInput.value = digits;
    qcButton.disabled = digits.length !== 6 || api.isOffline();
    qcOutcome.setAttribute("hidden", "");
  });
  const qcConfirm = () => {
    const code = qcInput.value;
    if (code.length !== 6) return;
    openDialog({
      title: `Sign another device in as ${s?.userName ?? "you"}?`,
      body: [el("p", {}, ["Only approve a code you can see on your own device's screen right now. Whoever holds the device showing it gets full access to your account."])],
      actions: [
        { label: "Cancel", primary: true },
        {
          label: `Approve ${code}`,
          run: async () => {
            qcButton.disabled = true;
            try {
              if (await api.authorizeQuickConnect(code)) {
                qcInput.value = "";
                qcSay("The other device is signing in now.", "ok");
              } else {
                qcSay("The server doesn't know that code. Check the digits, or ask for a new code — they expire after ten minutes.", "warn");
              }
            } catch (e: any) {
              qcSay(e.message ?? String(e), "bad");
            }
            qcButton.disabled = qcInput.value.length !== 6;
          },
        },
      ],
    });
  };
  qcButton.addEventListener("click", qcConfirm);
  qcInput.addEventListener("keydown", (ev) => {
    if (ev.key === "Enter") qcConfirm();
  });
  into(
    "account",
    block("Quick Connect", [
      row(
        "Approve a sign-in code",
        "Enter the code another device shows at sign-in to sign it in as you.",
        el("div", { class: "settings-actions" }, [qcInput, qcButton]),
        qcOutcome
      ),
    ])
  );
  if (s) into("account", signOutBlock);

  // ---------- Video ----------
  // What the last stream was actually decoded with. Asking for hardware
  // decoding and getting it are different things — mpv falls back to the CPU
  // without saying so, and the only symptom is a hot, loud machine.
  const seen = lastDecoder();
  const decoderPill = seen
    ? el("span", { class: `sync-pill${seen === "no" ? " warn" : " ok"}` }, [
        DECODER_NAMES[seen] ?? seen,
      ])
    : el("span", { class: "sync-pill" }, ["Not measured yet"]);

  const framing = segmented<"fit" | "fill">(
    [
      ["fit", "Fit"],
      ["fill", "Fill"],
    ],
    fillDefault() ? "fill" : "fit",
    (v) => setFillDefault(v === "fill")
  );

  // Only Auto measures anything: with a rung held there is nothing to decide.
  const speedCheckRow = convertingRow(row(
    "Test connection speed before playing",
    "Starts at the quality your connection can carry instead of stepping down to it.",
    toggle({ speed_check: speedCheckEnabled() }, "speed_check")
  ));
  const speedCheckInput = speedCheckRow.querySelector("input") as HTMLInputElement;
  const defaultQuality = el("select", {
    class: "control md",
    onChange: () => {
      const v = defaultQuality.value;
      if (v === "auto") setAdaptiveEnabled(true);
      else holdQuality(v === "direct" ? undefined : parseInt(v, 10));
      speedCheckInput.disabled = v !== "auto";
    },
  }, [
    qualityOption("auto", "Auto", true),
    ...QUALITY_CHOICES.map((q) =>
      q.maxBitrate === undefined
        ? qualityOption("direct", "Direct (original)", false)
        : qualityOption(String(q.maxBitrate), q.label, true)
    ),
  ]) as HTMLSelectElement;
  defaultQuality.value = isAdaptiveEnabled() ? "auto" : defaultBitrate() === undefined ? "direct" : String(defaultBitrate());
  speedCheckInput.disabled = defaultQuality.value !== "auto";

  into(
    "video",
    block("Quality", [
      // The same choice as the player's Quality card, and kept in the same
      // place: Auto, or one rung held for every stream.
      row(
        "Streaming quality",
        "Auto adjusts to the connection. A quality picked here or in the player holds every stream there until you pick another.",
        defaultQuality
      ),
      speedCheckRow,
    ]),
    block("Picture", [
      row(
        "Framing",
        "Fill removes black bars by cropping the edges of the picture.",
        framing
      ),
    ]),
    block("Player", [
      row(
        "Hardware decoding",
        "Decodes video on the GPU. Change it only if a file plays badly.",
        choice(cfg, "hwdec", [
          ["auto", "Automatic (recommended)"],
          ["vaapi", "VAAPI — AMD, Intel"],
          ["nvdec", "NVDEC — NVIDIA"],
          ["vulkan", "Vulkan"],
          ["off", "Off — decode on the processor"],
        ])
      ),
      row(
        "Last decoded with",
        seen
          ? "What the most recent stream used. Software means no GPU decoder would take the file."
          : "Play something to see which decoder was used.",
        decoderPill
      ),
      row(
        "Smooth motion",
        "Blends frames to match the display's refresh rate, for smoother panning shots. Turn it off if playback stutters or the fans spin up.",
        toggle(cfg, "smooth_motion")
      ),
      row(
        "Battery saver",
        "Simpler picture processing to save power. Automatic uses it on battery or in power-saver mode.",
        batteryRenderChoice(cfg)
      ),
      row(
        "Skip by",
        "For the skip buttons, ← and →, and a double-tap on either side of the picture.",
        choice({ player_skip_interval: String(cfg.player_skip_interval ?? "10") }, "player_skip_interval", [
          ["10", "10 seconds"],
          ["15", "15 seconds"],
          ["30", "30 seconds"],
        ])
      ),
      row(
        "Hide player controls after",
        "In fullscreen, after the pointer last moved.",
        choice({ player_hide_after: String(cfg.player_hide_after ?? "2") }, "player_hide_after", [
          ["2", "2 seconds"],
          ["4", "4 seconds"],
          ["6", "6 seconds"],
          ["10", "10 seconds"],
        ])
      ),
      row(
        "Show time remaining",
        "Instead of the total length. Clicking the time in the player switches it too.",
        toggle(cfg, "player_show_remaining")
      ),
    ]),
    block("Playing", [
      row(
        "Resume where I left off",
        "Off, everything starts from the beginning.",
        toggle({ resume_playback: cfg.resume_playback !== false }, "resume_playback")
      ),
      row(
        "Autoplay next episode",
        "Off, the Up Next card still appears but waits for you.",
        toggle({ autoplay_next: cfg.autoplay_next !== false }, "autoplay_next")
      ),
    ])
  );

  // ---------- Subtitles ----------
  // Which track a file opens with, before anyone touches anything. Applies to
  // the next thing that starts playing, not to what's on screen now.
  // Saved as a font size against mpv's 38 (what prefs.rs reads), applied as
  // `sub-scale`: sub-font-size only reaches plain-text tracks, while
  // sub-scale resizes styled ASS/SSA subtitles as well.
  const subSize = slider(
    cfg,
    "sub_font_size",
    "sub-scale",
    { min: 60, max: 180, step: 5, fallback: 100 },
    (v) => `${Math.round(v)}%`,
    (pct) => Math.round(SUB_FONT_BASE * pct) / 100,
    // A size saved before this was a percentage lands on the nearest step,
    // or the end of the range; it is only rewritten if the slider is moved.
    (size) => Math.round(((size / SUB_FONT_BASE) * 100) / 5) * 5,
    (pct) => pct / 100
  );
  const forcedRow = forcedSubtitlesRow(cfg);
  const subPos = slider(
    cfg,
    "sub_pos",
    "sub-pos",
    { min: 60, max: 100, fallback: 100 },
    (v) => (v >= 99 ? "Bottom" : `${Math.round(100 - v)} up`)
  );
  into(
    "subtitles",
    block("Language", [
      row(
        "Language",
        "Forced only shows just signs and foreign dialogue. Never keeps subtitles off even when a file turns them on.",
        choice(cfg, "sub_lang", [
          ["", "File's choice"],
          ["off", "Never"],
          ["forced", "Forced only"],
          ...LANGUAGES.map(([code, name]) => [code, name] as [string, string]),
        ], (v) => forcedRow.sync(v))
      ),
      forcedRow.row,
      note(
        "A track you change during an episode is remembered for that series."
      ),
    ]),
    block("Appearance", [
      row(
        "Text size",
        "100% is the size the subtitles ask for.",
        subSize.control
      ),
      row(
        "Position",
        "Lifts subtitles off the bottom edge.",
        subPos.control
      ),
      row(
        "Background",
        "A solid strip stays readable over bright scenes.",
        choice(cfg, "sub_bg", [
          ["outline", "Outline"],
          ["shadow", "Drop shadow"],
          ["box", "Solid strip"],
        ], (value) => {
          // `choice` has already saved the setting; this only mirrors it onto a
          // running player, using the same three properties prefs.rs passes on
          // the command line for the next one.
          const spec: Record<string, [back: string, border: string, shadow: string]> = {
            outline: ["#00000000", "3", "0"],
            shadow: ["#00000000", "1.5", "2"],
            box: ["#C0000000", "0", "0"],
          };
          const [back, border, shadow] = spec[value] ?? spec.outline!;
          void playerCtl.setProp("sub-back-color", back).catch(() => {});
          void playerCtl.setProp("sub-border-size", border).catch(() => {});
          void playerCtl.setProp("sub-shadow-offset", shadow).catch(() => {});
        })
      ),
    ])
  );

  // ---------- Music ----------
  const mixPreset = el("span", { class: "settings-value" }, [presetName(getMixPoints())]);
  into(
    "music",
    block("Playing", [
      row(
        "Sound check",
        "Plays quiet and loud tracks at a similar level. The same switch as Sound Check in the music player.",
        switchControl(audio.soundCheckOn(), (on) => {
          void audio.setSoundCheck(on).catch(saveFailed);
        })
      ),
      row(
        "Keep playing when the queue ends",
        "Carries on with a mix based on the last song.",
        // On unless turned off, so it can't go through `toggle`, which reads
        // a missing key as off.
        switchControl(cfg.music_autoplay !== false, (on) => {
          void api.saveConfig({ music_autoplay: on }).catch(saveFailed);
        })
      ),
    ]),
    block("Mixes", [
      row(
        "Mixes made by",
        "Aquarium builds its own mix. Jellyfin Instant Mix plays the server's as it is.",
        choice(cfg, "music_mix_source", [
          ["aquarium", "Aquarium"],
          ["jellyfin", "Jellyfin Instant Mix"],
        ]),
        note(
          "Offline, it's always Aquarium's, from your downloads."
        )
      ),
    ]),
    block("Stations", [
      row(
        "Station names in Latin letters",
        "Names a station after its artist in Latin letters where a reliable spelling exists.",
        switchControl(cfg.music_romanize !== false, (on) => {
          void api.saveConfig({ music_romanize: on }).catch(saveFailed);
        })
      ),
      row(
        "Station mix",
        "Twenty points to share between what stations favour.",
        el("div", { class: "settings-actions" }, [
          mixPreset,
          el("button", {
            class: "btn small",
            onClick: () => {
              openMixDialog();
              // The dialog saves for itself and says nothing on closing, so
              // the name beside the button is read again once focus is back
              // here — a moment after, because its Save is still on its way
              // to the config when the dialog hands focus back.
              window.addEventListener(
                "focusin",
                () => {
                  window.setTimeout(() => {
                    mixPreset.textContent = presetName(getMixPoints());
                  }, 400);
                },
                { once: true }
              );
            },
          }, ["Station Mix…"]),
        ])
      ),
    ])
  );

  // ---------- Live TV ----------
  // Either Jellyfin's own Live TV, or the user's own playlist and guide. The
  // second exists because a tuner Jellyfin is unhappy with still works
  // perfectly well when mpv is pointed straight at it.
  const m3uInput = el("input", {
    class: "control lg",
    type: "text",
    placeholder: "https://example.com/playlist.m3u",
    value: cfg.livetv_m3u ?? "",
  }) as HTMLInputElement;

  const xmltvInput = el("input", {
    class: "control lg",
    type: "text",
    placeholder: "https://example.com/guide.xml.gz  (optional)",
    value: cfg.livetv_xmltv ?? "",
  }) as HTMLInputElement;

  const uaInput = el("input", {
    class: "control lg",
    type: "text",
    placeholder: iptv.DEFAULT_USER_AGENT,
    value: cfg.livetv_user_agent ?? "",
    spellcheck: "false",
  }) as HTMLInputElement;
  uaInput.addEventListener("change", () => {
    void api
      .saveConfig({ livetv_user_agent: uaInput.value.trim() || null })
      .then(() => iptv.invalidate())
      .catch(saveFailed);
  });

  const refreshChoice = choice(
    { livetv_refresh_min: String(iptv.refreshMinutes()) },
    "livetv_refresh_min",
    [
      ["0", "Off"],
      ["15", "15 minutes"],
      ["30", "30 minutes"],
      ["60", "1 hour"],
      ["180", "3 hours"],
      ["360", "6 hours"],
      ["720", "12 hours"],
      ["1440", "24 hours"],
    ]
  );

  const liveStatus = el("div", { class: "sub" }, [""]);
  const customRows = el("div", { class: "settings-sub" });

  /** "Last read: 124 channels · 98 with artwork · 3,410 programmes in the
   *  guide · 2:14 PM". A column of blank logos has two causes — the artwork
   *  wouldn't load, or the playlist never named any — and this tells them
   *  apart. */
  const lastReadLine = el("div", { class: "sub" }, [""]);
  const syncLastRead = (): void => {
    if (!iptv.isCustom()) {
      const n = cachedLineup()?.length;
      lastReadLine.textContent = n != null ? `${n} channel${n === 1 ? "" : "s"} from the server.` : "";
      return;
    }
    const r = iptv.lastRead();
    if (!r) {
      lastReadLine.textContent = "Not read yet this session — open Live TV, or Refresh now.";
      return;
    }
    const art =
      r.withLogos === 0
        ? "no channel artwork — the playlist has no tvg-logo and the guide no <icon>"
        : r.withLogos < r.channels
          ? `${r.withLogos} with artwork`
          : "all with artwork";
    const when = new Date(r.at).toLocaleString([], { weekday: "short", hour: "numeric", minute: "2-digit" });
    lastReadLine.textContent =
      `Last read: ${r.channels} channel${r.channels === 1 ? "" : "s"} · ${art} · ` +
      `${r.programs.toLocaleString()} programme${r.programs === 1 ? "" : "s"} in the guide · ${when}.`;
  };

  const refreshNow = async (btn: HTMLButtonElement): Promise<void> => {
    btn.disabled = true;
    const was = btn.textContent;
    btn.textContent = "Refreshing…";
    try {
      await refreshLineup();
      syncLastRead();
      toast("Live TV refreshed", "ok");
    } catch (e: any) {
      lastReadLine.textContent = e?.message ?? String(e);
      toast("Couldn't refresh Live TV", "error");
    } finally {
      btn.disabled = false;
      btn.textContent = was;
    }
  };

  /** Load every channel's logo the way the guide does and count what came
   *  back, so "why are my logos blank" has an answer rather than a guess. */
  const artStatus = el("div", { class: "sub" }, [""]);
  const checkArtwork = async (btn: HTMLButtonElement): Promise<void> => {
    btn.disabled = true;
    const was = btn.textContent;
    btn.textContent = "Checking…";
    artStatus.textContent = "";
    try {
      const channels = await loadLineup();
      const r = await probeArtwork(channels, (done, total) => {
        artStatus.textContent = `Checking ${done} of ${total}…`;
      });
      const parts = [`${r.loaded} of ${r.channels} channel logos loaded`];
      if (r.missing) parts.push(`${r.missing} name no logo`);
      if (r.failed.length) {
        const some = r.failed.slice(0, 3).join(", ");
        parts.push(`${r.failed.length} wouldn't load (${some}${r.failed.length > 3 ? ", …" : ""})`);
      }
      artStatus.textContent = parts.join(" · ") + ".";
    } catch (e: any) {
      artStatus.textContent = e?.message ?? String(e);
    } finally {
      btn.disabled = false;
      btn.textContent = was;
    }
  };

  const syncLiveRows = (v: string): void => {
    customRows.style.display = v === "custom" ? "" : "none";
  };

  const sourceSelect = choice(
    cfg,
    "livetv_source",
    [
      ["jellyfin", "Jellyfin"],
      ["custom", "Custom playlist (M3U + XMLTV)"],
    ],
    (v) => {
      syncLiveRows(v);
      iptv.invalidate();
      syncLastRead();
      document.dispatchEvent(new CustomEvent("aquarium-nav-refresh"));
    }
  );

  /** Save both addresses, then actually load them and say what came back —
   *  a playlist that saves fine and resolves to nothing is the failure worth
   *  catching here rather than on the Live TV page. */
  const checkSources = async (btn: HTMLButtonElement): Promise<void> => {
    btn.disabled = true;
    const was = btn.textContent;
    btn.textContent = "Checking…";
    liveStatus.textContent = "";
    try {
      await api.saveConfig({
        livetv_m3u: m3uInput.value.trim() || null,
        livetv_xmltv: xmltvInput.value.trim() || null,
      });
      iptv.invalidate();
      const r = await iptv.describe();
      // The guide and the player's Channels panel read the new line-up.
      await refreshLineup().catch(() => {});
      syncLastRead();
      const guide = r.programs
        ? `${r.programs.toLocaleString()} programmes across ${r.matched} of them`
        : "no guide data matched";
      liveStatus.textContent = `${r.channels} channels · ${guide}.`;
      toast("Live TV source loaded", "ok");
    } catch (e: any) {
      liveStatus.textContent = e?.message ?? String(e);
      toast("Couldn't load that source", "error");
    } finally {
      btn.disabled = false;
      btn.textContent = was;
    }
  };

  customRows.append(
    row(
      "M3U playlist",
      "The channel list, as a URL or a file path. Streams play directly, without your Jellyfin server.",
      m3uInput
    ),
    row(
      "XMLTV guide",
      "Optional. The schedule, as a URL or a file path, matched to channels by tvg-id.",
      xmltvInput
    ),
    row(
      "User agent",
      `Leave empty unless your provider asks for a specific one. Empty sends ${iptv.DEFAULT_USER_AGENT}.`,
      uaInput
    ),
    row(
      "Auto-refresh",
      "How often the playlist and guide are read again while the app is open.",
      refreshChoice
    ),
    row(
      "Check channel artwork",
      "Loads every channel's logo and reports which came back.",
      el("button", {
        class: "btn",
        onClick: (ev: Event) => void checkArtwork(ev.currentTarget as HTMLButtonElement),
      }, ["Check artwork"]),
      artStatus
    ),
    row(
      "Check and load",
      "",
      el("button", {
        class: "btn primary",
        onClick: (ev: Event) => void checkSources(ev.currentTarget as HTMLButtonElement),
      }, ["Load sources"]),
      liveStatus
    )
  );
  syncLiveRows(cfg.livetv_source === "custom" ? "custom" : "jellyfin");
  syncLastRead();

  into(
    "livetv",
    block("Source", [
      row(
        "Source",
        "Jellyfin uses the server's own Live TV. Your own playlist replaces it entirely.",
        sourceSelect
      ),
      customRows,
      row(
        "Refresh channels and guide now",
        "Reads both again straight away.",
        el("button", {
          class: "btn",
          onClick: (ev: Event) => void refreshNow(ev.currentTarget as HTMLButtonElement),
        }, ["Refresh now"]),
        lastReadLine
      ),
    ])
  );

  // ---------- Storage ----------
  into("storage", downloadsBlock(cfg, info.downloads_dir ?? ""), libraryCopyBlock());

  // ---------- Audio ----------
  // Last, because it waits on mpv for the list of outputs and nothing else
  // on the page should wait with it.
  const devices = await invoke<any[]>("audio_devices").catch(() => [] as any[]);
  if (!document.contains(title)) return;
  const deviceOptions: [string, string][] = [
    ["", "Automatic"],
    ...devices
      .filter((d) => d?.name && d.name !== "auto")
      .map((d) => [String(d.name), String(d.description ?? d.name)] as [string, string]),
  ];
  // A saved output that isn't in the list (unplugged, or the list couldn't be
  // read) still gets a line of its own: a select set to a value it doesn't
  // offer shows blank, and choosing anything would silently forget it.
  const savedDevice = typeof cfg.audio_device === "string" ? cfg.audio_device : "";
  if (savedDevice && savedDevice !== "auto" && !deviceOptions.some(([value]) => value === savedDevice)) {
    deviceOptions.push([
      savedDevice,
      devices.length ? `${savedDevice} (not connected)` : `${savedDevice} (saved)`,
    ]);
  }
  into(
    "audio",
    block("Language", [
      row(
        "Audio language",
        "Used when a video has more than one soundtrack, and for converted downloads unless Download audio language is set.",
        choice(cfg, "audio_lang", [
          ["", "File's choice"],
          ...LANGUAGES.map(([code, name]) => [code, name] as [string, string]),
        ])
      ),
    ]),
    block("Output", [
      row(
        "Output device",
        devices.length
          ? "Where sound plays, without going through the system settings."
          : "The sound outputs couldn't be listed, so only the system default is offered.",
        choice(cfg, "audio_device", deviceOptions)
      ),
      row(
        "Convert surround to stereo",
        "Helps when dialogue is too quiet on headphones or laptop speakers.",
        toggle(cfg, "stereo_downmix")
      ),
      row(
        "Audio delay",
        "Corrects the lip-sync lag a television, soundbar or wireless headset adds. Not used for music or audiobooks.",
        audioDelayChoice(cfg)
      ),
      row(
        "Test audio sync",
        "Plays a test clip at a frame rate: a ruler whose line crosses 0 as the beep starts, so where the line is when you hear it is how far out the sound is. Loud, and it flashes. The card under the picture moves the delay as it plays.",
        el("div", { class: "sync-rates" }, SYNC_TEST_RATES.map((fps) =>
          el("button", {
            class: "btn small",
            "aria-label": `Test audio sync at ${fps} fps`,
            onClick: () => void playSyncTest(fps).catch((e) => toast(String(e?.message ?? e), "error")),
          }, [`${fps}`])
        ))
      ),
      row(
        "Night mode",
        "Brings quiet dialogue and loud effects closer together. Films and episodes only, from the next one that starts.",
        toggle(cfg, "night_mode")
      ),
      note(
        "Output and stereo apply from the next thing that plays; the delay applies at once."
      ),
    ])
  );

  // ---------- Basic or advanced ----------
  // The last block of General, as on the Apple app; then, in basic mode,
  // each pane's advanced rows go greyed under "Advanced" at its foot.
  into(
    "general",
    block("Mode", [
      row(
        "Advanced mode",
        "Off, each page shows the basics, and its other settings are under Advanced at the foot of the page, set for you. Your own choices are kept and come back when you turn this on.",
        switchControl(settingsMode.isAdvanced(cfg), (on) => {
          void settingsMode
            .setAdvancedMode(on)
            .then(() => renderSettings(root, onLogout, "general"))
            .catch(saveFailed);
        })
      ),
      row(
        "Run Setup Again",
        "The first-run screens, with what is set now filled in.",
        el("button", {
          class: "btn small",
          onClick: () =>
            void import("./intro").then(({ openIntro }) =>
              openIntro({ newcomer: false }).then(() => renderSettings(root, onLogout, "general"))
            ),
        }, ["Run Setup Again…"])
      ),
    ])
  );
  if (!settingsMode.isAdvanced(cfg)) holdAdvancedRows(panels);
}

/**
 * Basic mode: move every advanced row (settingsMode.ADVANCED_ROWS) of each
 * pane into a closed "Advanced" section at the pane's foot, greyed and not
 * to be changed, with a line saying where they can be. A block left with
 * nothing in it goes.
 */
export function holdAdvancedRows(panels: Map<string, HTMLElement>): void {
  for (const panel of panels.values()) {
    const rows = [...panel.querySelectorAll<HTMLElement>(".settings-row")].filter((r) =>
      settingsMode.ADVANCED_ROWS.includes(r.querySelector(".lbl")?.textContent ?? "")
    );
    if (!rows.length) continue;
    const blocks = new Set(rows.map((r) => r.closest(".settings-block")));
    for (const r of rows) {
      r.classList.add("held");
      r.querySelectorAll<HTMLInputElement | HTMLSelectElement | HTMLButtonElement | HTMLTextAreaElement>(
        "input, select, button, textarea"
      ).forEach((c) => (c.disabled = true));
    }
    const section = el("details", { class: "settings-block settings-advanced" }, [
      el("summary", {}, ["Advanced"]),
      el("p", { class: "sub" }, [settingsMode.BASIC_NOTE]),
      ...rows,
    ]);
    for (const b of blocks) {
      if (b && !b.querySelector(".settings-row")) b.remove();
    }
    panel.append(section);
  }
}

/**
 * Fetch every channel's logo through an `<img>`, as the guide would, a few at
 * a time and each with a deadline: one host that never answers must not hold
 * the report up for the whole line-up.
 */
async function probeArtwork(
  channels: any[],
  progress: (done: number, total: number) => void
): Promise<{ channels: number; loaded: number; missing: number; failed: string[] }> {
  const TIMEOUT_MS = 8000;
  const PARALLEL = 8;
  let loaded = 0, missing = 0, done = 0;
  const failed: string[] = [];
  const urls = channels.map((ch) => (ch.LogoUrl ?? (ch.ImageTags?.Primary ? api.imageUrl(ch, "Primary", 160) : null)) as string | null);

  const one = (url: string): Promise<boolean> =>
    new Promise((resolve) => {
      const img = new Image();
      const timer = window.setTimeout(() => finish(false), TIMEOUT_MS);
      const finish = (ok: boolean): void => {
        clearTimeout(timer);
        img.onload = img.onerror = null;
        resolve(ok);
      };
      img.onload = () => finish(img.naturalWidth > 0);
      img.onerror = () => finish(false);
      img.src = url;
    });

  let next = 0;
  const worker = async (): Promise<void> => {
    while (next < channels.length) {
      const i = next++;
      const url = urls[i];
      if (!url) missing++;
      else if (await one(url)) loaded++;
      else failed.push(channels[i].Name ?? `Channel ${i + 1}`);
      progress(++done, channels.length);
    }
  };
  await Promise.all(Array.from({ length: PARALLEL }, worker));
  return { channels: channels.length, loaded, missing, failed };
}
