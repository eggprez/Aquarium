// "Open in New Window": a second webview window that browses and nothing else.
//
// The main window owns everything that exists once per app: the video
// surface (surface.rs and video_thread.rs live in it alone), the player and
// music queues, the download queue, MPRIS and the desktop integration. A
// second webview runs the same frontend, so each of those would be wired a
// second time and would answer every backend event twice. A browse window
// (label `browse-N`, opened by `open_route_window` in lib.rs) skips that
// wiring (see `boot` and `showShell` in main.ts) and hands anything that would
// play, queue or download to the main window instead: `callMain` sends the
// call as a `browse-call` event, the main window runs it (`serveBrowseWindows`)
// and answers with `browse-reply`, so the caller's own toasts and error
// handling work as they do at home.
//
// What the windows share is the backend's (config.json, merged key by key in
// `config::merge`, and the keyring) and the webview's origin storage (the
// IndexedDB screen cache, whose writes are whole-record puts in transactions,
// and localStorage). A browse window never writes the last route, never
// clears the cache and never signs anyone out; an account change in the main
// window closes the browse windows instead (`closeBrowseWindows`).
import { invoke } from "@tauri-apps/api/core";
import { emitTo, listen } from "@tauri-apps/api/event";

/** The main window's label (tauri.conf.json's one window). */
export const MAIN_LABEL = "main";
/** Browse windows are `browse-1`, `browse-2`, … */
export const BROWSE_PREFIX = "browse-";

/** This webview's window label, as the Tauri runtime injected it. */
export function windowLabel(): string {
  return (window as any).__TAURI_INTERNALS__?.metadata?.currentWindow?.label ?? MAIN_LABEL;
}

/** This is a second window: it browses, and the main window plays. */
export function isBrowseWindow(): boolean {
  return windowLabel().startsWith(BROWSE_PREFIX);
}

/**
 * The route a browse window opened on, from the script lib.rs runs before the
 * page (`window.__AQUARIUM_ROUTE__`). Null in the main window, or for
 * anything that isn't an in-app route.
 */
export function openingRoute(): string | null {
  const r = (window as any).__AQUARIUM_ROUTE__;
  return typeof r === "string" && r.startsWith("#/") ? r : null;
}

/** Open `route` in a window of its own. `title` names the window. */
export async function openInNewWindow(route: string, title?: string): Promise<void> {
  if (!route.startsWith("#/")) return;
  await invoke("open_route_window", { route, title: title ?? null });
}

/** Close every browse window: the account they browse as is no longer the one in use. */
export function closeBrowseWindows(): void {
  invoke("close_route_windows").catch(() => {});
}

// ---------- Calls into the main window ----------

interface CallMsg {
  id: number;
  from: string;
  name: string;
  args: unknown[];
}
interface ReplyMsg {
  id: number;
  ok: boolean;
  value?: unknown;
  error?: string;
}

let nextId = 1;
const pending = new Map<number, { resolve: (v: any) => void; reject: (e: Error) => void }>();
let replies: Promise<unknown> | null = null;

/**
 * Turn arguments into what survives the trip as JSON: functions (a station's
 * `more`, a callback) are dropped by JSON anyway, so an object that carries
 * one becomes null rather than a husk that looks usable on the far side.
 */
export function wireSafe(v: unknown): unknown {
  if (typeof v === "function") return undefined;
  if (Array.isArray(v)) return v.map((x) => (typeof x === "function" ? null : wireSafe(x)));
  if (v && typeof v === "object") {
    if (Object.values(v).some((x) => typeof x === "function")) return null;
    const out: Record<string, unknown> = {};
    for (const [k, x] of Object.entries(v)) out[k] = wireSafe(x);
    return out;
  }
  return v;
}

/** Run `name` in the main window with `args`; resolves with what it returned. */
export async function callMain<T = unknown>(name: string, ...args: unknown[]): Promise<T> {
  if (!replies) {
    replies = listen("browse-reply", (ev) => {
      const r = ev.payload as ReplyMsg;
      const p = pending.get(r?.id);
      if (!p) return;
      pending.delete(r.id);
      if (r.ok) p.resolve(r.value);
      else p.reject(new Error(r.error ?? "The main window couldn't do that"));
    });
  }
  await replies;
  const id = nextId++;
  const msg: CallMsg = { id, from: windowLabel(), name, args: wireSafe(args) as unknown[] };
  const done = new Promise<T>((resolve, reject) => pending.set(id, { resolve, reject }));
  try {
    await emitTo(MAIN_LABEL, "browse-call", msg);
  } catch (e: any) {
    pending.delete(id);
    throw new Error(e?.message ?? String(e));
  }
  return done;
}

export type Handler = (...args: any[]) => unknown;

/**
 * The main window's side: run what browse windows ask for, from `table`, and
 * answer the window that asked. Names not in the table are refused, so a
 * browse window can only reach what was meant to be reachable.
 */
export async function serveBrowseWindows(table: Record<string, Handler>): Promise<void> {
  await listen("browse-call", async (ev) => {
    const m = ev.payload as CallMsg;
    if (!m || typeof m.name !== "string" || typeof m.from !== "string") return;
    const reply = (r: Omit<ReplyMsg, "id">): void => {
      emitTo(m.from, "browse-reply", { id: m.id, ...r }).catch(() => {});
    };
    const fn = Object.prototype.hasOwnProperty.call(table, m.name) ? table[m.name] : undefined;
    if (!fn) {
      reply({ ok: false, error: `Not available from this window: ${m.name}` });
      return;
    }
    try {
      const value = await fn(...(Array.isArray(m.args) ? m.args : []));
      reply({ ok: true, value: wireSafe(value) });
    } catch (e: any) {
      reply({ ok: false, error: e?.message ?? String(e) });
    }
  });
}
