// The music and audiobook queue.
//
// The queue lives here; mpv (src-tauri/src/audio.rs) only ever holds the song
// playing and the one after it. When mpv moves on it says so (`audio-track`)
// and this hands down the next one, which is what keeps the join gapless while
// shuffle, repeat, Play Next and the stations stay ordinary list operations.
//
// Video and music never play together: the backend stops one when the other
// starts, and this module just follows the events.
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import * as api from "./api";
import { artistLine, coverUrl, secondsOf, streamUrl } from "./musicApi";
import { callMain, isBrowseWindow } from "./windows";

export type Repeat = "off" | "all" | "one";

export interface AudioStatus {
  active: boolean;
  paused: boolean;
  position: number;
  duration: number;
  item_id: string;
  volume: number;
  mute: boolean;
  speed: number;
  buffering: boolean;
}

/** Something that can keep a queue going when it runs low — a station. */
export interface QueueSource {
  title: string;
  /** More songs to follow `history`. Empty when it has nothing left. */
  more(history: any[], count: number): Promise<any[]>;
  /** How a song it dealt went (a station that learns: stations.ts). */
  react?(song: any, kind: "finished" | "heardMost" | "skippedMid" | "skippedEarly" | "removed"): void;
  /** What it leans toward and away from now. */
  leading?(): { toward: { kind: string; name: string; weight: number }[]; away: { kind: string; name: string; weight: number }[] };
}

/** The songs a station dealt, as against ones the listener put in the queue:
 *  only these are re-dealt when it learns. */
const dealt = new WeakSet<object>();

/** What a skip at `position` of `duration` seconds says (stations.ts's rule). */
function skipReaction(position: number, duration: number): "heardMost" | "skippedMid" | "skippedEarly" {
  const frac = duration > 0 ? position / duration : 0;
  if (frac >= 0.8) return "heardMost";
  if (position < 30 || frac < 0.25) return "skippedEarly";
  return "skippedMid";
}

/**
 * Tell the station how a song it dealt went, then deal again: the songs it
 * dealt after the next one (mpv already holds that) go, and fresh ones
 * follow, leaning the way it now does.
 */
async function learn(song: any, kind: "finished" | "heardMost" | "skippedMid" | "skippedEarly" | "removed"): Promise<void> {
  const src = q.source;
  if (!src?.react || !song || !dealt.has(song)) return;
  src.react(song, kind);
  if (kind === "finished" || kind === "heardMost") return;
  await restation();
}

async function restation(): Promise<void> {
  if (!q.source || extending) return;
  const keepTo = q.index + 2;
  const before = q.items.length;
  q.items = q.items.filter((it, n) => n < keepTo || !dealt.has(it));
  if (q.original) q.original = q.original.filter((it) => q.items.includes(it));
  if (q.items.length !== before) {
    publishQueue();
    changed();
  }
  await topUp();
}

/** Learning stations only: what is leading the mix now. */
export function stationLeading(): ReturnType<NonNullable<QueueSource["leading"]>> | null {
  return q.source?.leading ? q.source.leading() : null;
}

interface Queue {
  items: any[];
  /** The order before shuffling, to put back when shuffle goes off. */
  original: any[] | null;
  index: number;
  title: string;
  repeat: Repeat;
  source: QueueSource | null;
  /** Audiobooks: skip by seconds, report chapters, keep a speed. */
  book: boolean;
  /** The queue is a mix built from downloads because the server was away.
   *  It stays that way when the server comes back, until another mix or
   *  another queue replaces it. */
  offlineMix: boolean;
}

const q: Queue = { items: [], original: null, index: -1, title: "", repeat: "off", source: null, book: false, offlineMix: false };
let status: AudioStatus = {
  active: false, paused: false, position: 0, duration: 0, item_id: "",
  volume: 100, mute: false, speed: 1, buffering: false,
};
/** Which item mpv has queued behind the current one, so the same answer
 *  isn't handed down twice (each hand-down clears mpv's prefetch). */
let queuedNext: string | null | undefined = undefined;
/** The song `audio_play` was just asked to start: the backend answers it with
 *  an `audio-track` of its own, which is not mpv moving on. */
let playEcho: string | null = null;
let extending = false;
const listeners = new Set<() => void>();

const VOLUME_KEY = "aquarium.music-volume";
const SPEED_KEY = "aquarium.book-speed";
const REPEAT_KEY = "aquarium.music-repeat";

function readNumber(key: string, fallback: number): number {
  try {
    const v = Number(localStorage.getItem(key));
    return Number.isFinite(v) && v > 0 ? v : fallback;
  } catch {
    return fallback;
  }
}
function writeValue(key: string, v: string): void {
  try {
    localStorage.setItem(key, v);
  } catch {
    // Storage unavailable: the choice lasts this session only.
  }
}

try {
  const r = localStorage.getItem(REPEAT_KEY);
  if (r === "all" || r === "one") q.repeat = r;
} catch {
  // Defaults stand.
}

// ---------- Reading ----------

export function onChange(fn: () => void): () => void {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

function changed(): void {
  for (const fn of listeners) {
    try {
      fn();
    } catch (e) {
      console.error(e);
    }
  }
}

export function getStatus(): AudioStatus {
  return status;
}

export function isActive(): boolean {
  return status.active && q.index >= 0;
}

export function current(): any | null {
  return q.items[q.index] ?? null;
}

export function queueState(): Readonly<Queue> {
  return q;
}

/** What plays after the current item, in order (the Up Next list). */
export function upNext(): any[] {
  return q.items.slice(q.index + 1);
}

export function isShuffled(): boolean {
  return q.original != null;
}

/** The chapter of the current audiobook at the playhead. */
export function currentChapter(): { name: string; index: number; start: number; end: number } | null {
  const item = current();
  const chapters: any[] = item?.Chapters ?? [];
  if (!q.book || !chapters.length) return null;
  const pos = status.position;
  let at = 0;
  for (let i = 0; i < chapters.length; i++) {
    if (secondsOf(chapters[i].StartPositionTicks) <= pos + 0.5) at = i;
  }
  const start = secondsOf(chapters[at].StartPositionTicks);
  const end = at + 1 < chapters.length ? secondsOf(chapters[at + 1].StartPositionTicks) : status.duration;
  return { name: chapters[at].Name || `Chapter ${at + 1}`, index: at, start, end };
}

/** Step through a book's chapters. Back goes to the top of this chapter, or
 *  to the one before when this one has only just started, the way a track
 *  skip works. A book with no chapter marks skips by seconds instead. */
export async function skipChapter(direction: 1 | -1): Promise<void> {
  const chapters: any[] = current()?.Chapters ?? [];
  if (!q.book || !chapters.length) return skip(direction > 0 ? 30 : -15);
  const starts = chapters.map((c) => secondsOf(c.StartPositionTicks));
  const pos = status.position;
  if (direction > 0) {
    const next = starts.find((s) => s > pos + 1);
    if (next != null) await seek(next);
    return;
  }
  const past = starts.filter((s) => s < pos - 3);
  await seek(past.length ? past[past.length - 1] : 0);
}

// ---------- Talking to the backend ----------

function trackOf(item: any): any {
  const local = (item as any).__localPath as string | undefined;
  return {
    item_id: item.Id,
    url: local ?? streamUrl(item),
    title: item.Name ?? "",
    artist: artistLine(item),
    album: item.Album ?? (item.Type === "AudioBook" ? item.SeriesName ?? "" : ""),
    album_artist: item.AlbumArtist ?? "",
    art_url: coverUrl(item, 600),
    duration: secondsOf(item.RunTimeTicks),
    track_number: item.IndexNumber ?? null,
    is_local: !!local,
  };
}

function followingIndex(): number | null {
  if (q.index + 1 < q.items.length) return q.index + 1;
  if (q.repeat === "all" && q.items.length) return 0;
  return null;
}

function soundCheck(): string {
  return api.getConfig()?.music_soundcheck === false ? "no" : "track";
}

function publishQueue(): void {
  const entries = q.items.map((i) => {
    const t = trackOf(i);
    t.url = "";
    return t;
  });
  invoke("audio_set_queue", {
    entries,
    index: Math.max(0, q.index),
    canNext: followingIndex() != null || !!q.source,
    canPrev: q.index > 0,
  }).catch(() => {});
}

/** `paused` brings the song up ready but silent, until Play is pressed. */
async function startAt(index: number, startSeconds?: number, paused = false): Promise<void> {
  const item = q.items[index];
  if (!item) return;
  // Moving on from a song before it ended is a skip, for a station that learns.
  const leaving = q.index >= 0 && index > q.index && status.active ? q.items[q.index] : null;
  const heard = { position: status.position ?? 0, duration: status.duration ?? 0 };
  q.index = index;
  if (leaving) void learn(leaving, skipReaction(heard.position, heard.duration));
  const s = api.getSession();
  const nextIdx = followingIndex();
  const next = nextIdx != null && sleepMode !== "track" ? q.items[nextIdx] : null;
  queuedNext = next?.Id ?? null;
  status = { ...status, active: true, paused, position: startSeconds ?? 0, item_id: item.Id, duration: secondsOf(item.RunTimeTicks) };
  changed();
  publishQueue();
  playEcho = item.Id;
  try {
    await invoke("audio_play", {
      req: {
        track: trackOf(item),
        next: next ? trackOf(next) : null,
        start_seconds: startSeconds ?? null,
        volume: readNumber(VOLUME_KEY, 100),
        speed: q.book ? readNumber(SPEED_KEY, 1) : 1,
        replaygain: soundCheck(),
        loop_file: q.repeat === "one",
        paused,
        server_url: s?.server ?? null,
        user_id: s?.userId ?? null,
        device_id: s?.deviceId ?? null,
      },
    });
  } catch (e: any) {
    playEcho = null;
    status = { ...status, active: false };
    changed();
    throw new Error(String(e?.message ?? e));
  }
  void topUp();
}

/** Hand mpv the item after the current one, if that changed. */
async function handDownNext(): Promise<void> {
  const nextIdx = followingIndex();
  const next = nextIdx != null && sleepMode !== "track" ? q.items[nextIdx] : null;
  const id = next?.Id ?? null;
  if (id === queuedNext) return;
  queuedNext = id;
  await invoke("audio_set_next", { next: next ? trackOf(next) : null }).catch(() => {});
}

// ---------- Keep playing when the queue ends ----------

/** What a queue is carried on with past its last song. */
export interface Autoplay {
  items: any[];
  /** A station to keep it going after that; null for a mix played as sent. */
  source: QueueSource | null;
  offlineMix?: boolean;
}

/** Builds that mix from the last song. Set once by the music views, which
 *  know the Mixes setting; this module stays clear of the station builder. */
let autoplayer: ((last: any) => Promise<Autoplay | null>) | null = null;
/** The last song a mix was last asked for: once for each, so a queue that
 *  couldn't be carried on isn't asked again every time its status changes. */
let autoplayTried: string | null = null;

export function setAutoplayer(fn: ((last: any) => Promise<Autoplay | null>) | null): void {
  autoplayer = fn;
}

/** Settings → Music → Keep playing when the queue ends. On unless turned off. */
export function autoplayOn(): boolean {
  return api.getConfig()?.music_autoplay !== false;
}

/**
 * On the last song of a queue of music, line up a mix of that song behind
 * it, so the music carries on when it ends (the Apple app's `autoplayMore`).
 * Done while the song plays rather than when it stops, so mpv has the next
 * one in hand and there is no gap. Not for audiobooks, a queue that repeats,
 * or one a station is already feeding.
 */
async function keepGoing(): Promise<void> {
  if (!autoplayer || extending || q.source || q.book || q.repeat !== "off" || !autoplayOn()) return;
  if (q.index < 0 || q.index !== q.items.length - 1) return;
  const last = q.items[q.index];
  if (last?.Type !== "Audio" || autoplayTried === last.Id) return;
  autoplayTried = last.Id;
  extending = true;
  try {
    const more = await autoplayer(last);
    const have = new Set(q.items.map((i) => i.Id));
    const fresh = (more?.items ?? []).filter((i) => i?.Id && !have.has(i.Id));
    if (fresh.length) await attachLocal(fresh);
    // The queue moved on while the mix was being built: it isn't wanted now.
    if (!more || !fresh.length || q.items[q.index] !== last || q.index !== q.items.length - 1 || q.source) return;
    q.items.push(...fresh);
    if (q.original) q.original.push(...fresh);
    q.source = more.source;
    q.offlineMix = !!more.offlineMix;
    if (q.title) q.title = "Autoplay";
    publishQueue();
    changed();
    await handDownNext();
  } catch (e) {
    console.error("autoplay", e);
  } finally {
    extending = false;
  }
}

/** A station keeps a few songs ahead of the playhead. */
async function topUp(): Promise<void> {
  if (!q.source) return keepGoing();
  if (extending || q.items.length - q.index > 5) return;
  extending = true;
  try {
    const more = await q.source.more(q.items, 20);
    const have = new Set(q.items.slice(Math.max(0, q.index - 50)).map((i) => i.Id));
    const fresh = more.filter((m) => !have.has(m.Id));
    for (const f of fresh) if (f && typeof f === "object") dealt.add(f);
    if (fresh.length) {
      q.items.push(...fresh);
      if (q.original) q.original.push(...fresh);
      publishQueue();
      changed();
      await handDownNext();
    }
  } catch (e) {
    console.error("station top-up", e);
  } finally {
    extending = false;
  }
}

// ---------- Downloaded copies ----------

/** Item id → downloaded file, so a downloaded song plays from disk even when
 *  started from a server page. Read at each start: the list is a directory
 *  scan, cheap next to opening a stream. */
async function attachLocal(items: any[]): Promise<void> {
  const list = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
  const paths = new Map<string, string>();
  for (const d of list) if (d?.status === "complete" && d.path) paths.set(d.item_id, d.path);
  for (const i of items) {
    const p = paths.get(i.Id);
    if (p) i.__localPath = p;
  }
}

// ---------- Starting things ----------

export interface PlayOptions {
  title?: string;
  shuffle?: boolean;
  source?: QueueSource | null;
  book?: boolean;
  startSeconds?: number;
  /** Built from downloads while offline (see `Queue.offlineMix`). */
  offlineMix?: boolean;
}

/** Play `items` from `start`, replacing the queue. */
export async function play(items: any[], start = 0, opts: PlayOptions = {}): Promise<void> {
  if (isBrowseWindow()) return callMain("audio.play", items, start, opts);
  const list = items.filter((i) => i && i.Id);
  if (!list.length) return;
  await attachLocal(list);
  autoplayTried = null;
  q.title = opts.title ?? "";
  q.source = opts.source ?? null;
  q.book = opts.book ?? list[0].Type === "AudioBook";
  q.offlineMix = !!opts.offlineMix;
  // A new queue: nothing in it is being left, so nothing is a skip.
  q.index = -1;
  if (q.source) for (const it of list.slice(1)) dealt.add(it);
  if (opts.shuffle) {
    const first = list[Math.max(0, Math.min(start, list.length - 1))];
    const rest = shuffled(list.filter((i) => i !== first));
    q.original = list;
    // "Shuffle" on a page starts anywhere; a song picked with shuffle on
    // starts with that song.
    q.items = start === 0 ? shuffled(list) : [first, ...rest];
    await startAt(0, opts.startSeconds);
  } else {
    q.original = null;
    q.items = list;
    await startAt(Math.max(0, Math.min(start, list.length - 1)), opts.startSeconds);
  }
}

/** Keep the current item playing and replace everything after it with
 *  `items` — an Instant Mix from the song that's on. */
export async function replaceUpNext(items: any[], opts: { title?: string; source?: QueueSource | null; offlineMix?: boolean } = {}): Promise<void> {
  if (isBrowseWindow()) return callMain("audio.replaceUpNext", items, opts);
  if (!isActive()) return play(items, 0, opts);
  const list = items.filter((i) => i && i.Id && i.Id !== q.items[q.index]?.Id);
  await attachLocal(list);
  q.items.splice(q.index + 1, Infinity, ...list);
  q.original = null;
  q.title = opts.title ?? q.title;
  q.source = opts.source ?? null;
  q.offlineMix = !!opts.offlineMix;
  if (q.source) for (const it of list) dealt.add(it);
  publishQueue();
  changed();
  await handDownNext();
  void topUp();
}

/** Put items straight after the current one. */
export async function playNext(items: any[]): Promise<void> {
  if (isBrowseWindow()) return callMain("audio.playNext", items);
  if (!isActive()) return play(items);
  await attachLocal(items);
  q.items.splice(q.index + 1, 0, ...items);
  if (q.original) q.original.push(...items);
  publishQueue();
  changed();
  await handDownNext();
}

/** Put items at the end of the queue. */
export async function playLater(items: any[]): Promise<void> {
  if (isBrowseWindow()) return callMain("audio.playLater", items);
  if (!isActive()) return play(items);
  await attachLocal(items);
  q.items.push(...items);
  if (q.original) q.original.push(...items);
  publishQueue();
  changed();
  await handDownNext();
}

/** The following song. Paused stays paused: a skip only plays on if the music
 *  was playing. */
export async function next(): Promise<void> {
  const i = followingIndex();
  if (i != null) return startAt(i, undefined, status.paused);
  if (q.source) {
    await topUp();
    const j = followingIndex();
    if (j != null) return startAt(j, undefined, status.paused);
  }
  await stop();
}

/** Back to the start of this one, or to the one before if it has barely begun. */
export async function previous(): Promise<void> {
  if (status.position > 3 || q.index <= 0) {
    await seek(0);
    return;
  }
  await startAt(q.index - 1, undefined, status.paused);
}

export async function jump(index: number): Promise<void> {
  if (index >= 0 && index < q.items.length) await startAt(index);
}

export async function stop(): Promise<void> {
  await invoke("audio_stop").catch(() => {});
  q.index = -1;
  q.items = [];
  q.original = null;
  q.source = null;
  q.offlineMix = false;
  status = { ...status, active: false };
  cancelSleep();
  publishQueue();
  changed();
}

// ---------- Editing the queue ----------

/** Remove an Up Next entry (an index into the whole queue). */
export async function removeAt(index: number): Promise<void> {
  if (index <= q.index || index >= q.items.length) return;
  const [gone] = q.items.splice(index, 1);
  if (q.original) {
    const at = q.original.indexOf(gone);
    if (at >= 0) q.original.splice(at, 1);
  }
  publishQueue();
  changed();
  await handDownNext();
  await learn(gone, "removed");
}

/** Move an Up Next entry from one place to another (whole-queue indices). */
export async function move(from: number, to: number): Promise<void> {
  if (from <= q.index || to <= q.index || from >= q.items.length || to >= q.items.length || from === to) return;
  const [it] = q.items.splice(from, 1);
  q.items.splice(to, 0, it);
  publishQueue();
  changed();
  await handDownNext();
}

export async function clearUpNext(): Promise<void> {
  q.items.splice(q.index + 1);
  q.original = null;
  q.source = null;
  q.offlineMix = false;
  publishQueue();
  changed();
  await handDownNext();
}

function shuffled<T>(list: T[]): T[] {
  const a = [...list];
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

export async function setShuffle(on: boolean): Promise<void> {
  if (on === isShuffled() || q.index < 0) return;
  const cur = q.items[q.index];
  if (on) {
    q.original = [...q.items];
    q.items = [cur, ...shuffled(q.items.filter((_, i) => i !== q.index))];
    q.index = 0;
  } else {
    const orig = q.original ?? q.items;
    q.original = null;
    q.items = orig;
    q.index = Math.max(0, orig.indexOf(cur));
  }
  publishQueue();
  changed();
  await handDownNext();
}

export async function cycleRepeat(): Promise<Repeat> {
  q.repeat = q.repeat === "off" ? "all" : q.repeat === "all" ? "one" : "off";
  writeValue(REPEAT_KEY, q.repeat);
  await invoke("audio_command", { cmd: ["set_property", "loop-file", q.repeat === "one" ? "inf" : "no"] }).catch(() => {});
  publishQueue();
  changed();
  await handDownNext();
  return q.repeat;
}

// ---------- Transport ----------

export async function togglePause(): Promise<void> {
  if (!isActive()) return;
  await invoke("audio_command", { cmd: ["cycle", "pause"] }).catch(() => {});
}

export async function seek(seconds: number): Promise<void> {
  if (!isActive()) return;
  status = { ...status, position: Math.max(0, seconds) };
  changed();
  await invoke("audio_command", { cmd: ["seek", Math.max(0, seconds), "absolute"] }).catch(() => {});
}

export async function skip(delta: number): Promise<void> {
  await seek(Math.min(status.duration || Infinity, status.position + delta));
}

export async function setVolume(v: number): Promise<void> {
  const vol = Math.max(0, Math.min(130, Math.round(v)));
  writeValue(VOLUME_KEY, String(vol || 1));
  status = { ...status, volume: vol };
  await invoke("audio_command", { cmd: ["set_property", "volume", vol] }).catch(() => {});
}

export async function setMute(m: boolean): Promise<void> {
  await invoke("audio_command", { cmd: ["set_property", "mute", m] }).catch(() => {});
}

export const BOOK_SPEEDS = [0.75, 1, 1.1, 1.25, 1.5, 1.75, 2];

export function bookSpeed(): number {
  return readNumber(SPEED_KEY, 1);
}

export async function setSpeed(s: number): Promise<void> {
  writeValue(SPEED_KEY, String(s));
  await invoke("audio_command", { cmd: ["set_property", "speed", s] }).catch(() => {});
}

export async function setSoundCheck(on: boolean): Promise<void> {
  await api.saveConfig({ music_soundcheck: on });
  await invoke("audio_command", { cmd: ["set_property", "replaygain", on ? "track" : "no"] }).catch(() => {});
}

export function soundCheckOn(): boolean {
  return api.getConfig()?.music_soundcheck !== false;
}

// ---------- Sleep timer ----------

let sleepMode: "off" | "time" | "track" = "off";
let sleepAt = 0;
let sleepTimer = 0;

export function sleepState(): { mode: "off" | "time" | "track"; at: number } {
  return { mode: sleepMode, at: sleepAt };
}

function cancelSleep(): void {
  if (sleepTimer) clearTimeout(sleepTimer);
  sleepTimer = 0;
  sleepMode = "off";
  sleepAt = 0;
}

/** Minutes, or "track" for the end of this song (or chapter, in a book). */
export async function setSleep(what: number | "track" | "off"): Promise<void> {
  cancelSleep();
  if (what === "off") {
    // Whatever was held back for "end of track" can follow again.
  } else if (what === "track") {
    sleepMode = "track";
    const ch = currentChapter();
    if (ch) {
      // A book is one long file: stop at the chapter's end instead.
      sleepAt = Date.now() + ((ch.end - status.position) / (status.speed || 1)) * 1000;
      sleepTimer = window.setTimeout(() => void pauseForSleep(), Math.max(1000, sleepAt - Date.now()));
    }
  } else {
    sleepMode = "time";
    sleepAt = Date.now() + what * 60_000;
    sleepTimer = window.setTimeout(() => void pauseForSleep(), what * 60_000);
  }
  await handDownNext();
  changed();
}

async function pauseForSleep(): Promise<void> {
  cancelSleep();
  if (!status.paused) await invoke("audio_command", { cmd: ["set_property", "pause", true] }).catch(() => {});
  await handDownNext();
  changed();
}

// ---------- Events from the backend ----------

let wired = false;

export async function wireAudio(onError: (msg: string) => void): Promise<void> {
  if (wired) return;
  wired = true;
  await listen<any>("audio-status", (ev) => {
    const p = ev.payload ?? {};
    if (p.active === false) {
      const ended = !!p.ended;
      status = { ...status, active: false, paused: false };
      if (ended) {
        // The queue ran out in mpv. Repeat-all and stations are handled before
        // that can happen, so this is the real end.
        q.index = -1;
        q.items = [];
        q.original = null;
        q.source = null;
        q.offlineMix = false;
        if (sleepMode === "track") cancelSleep();
      } else {
        q.index = -1;
      }
      publishQueue();
      changed();
      return;
    }
    status = { ...status, ...p };
    changed();
  });
  await listen<any>("audio-track", (ev) => {
    const id = ev.payload?.item_id;
    if (!id) return;
    const echo = playEcho === id;
    if (echo) playEcho = null;
    const prevIdx = q.index;
    const nextIdx = followingIndex();
    if (q.items[q.index]?.Id === id) {
      // The same song again is a move only when it is not the echo of `play`
      // and the next song is another copy of it: Repeat All on one song, or a
      // song queued twice running.
      if (echo || nextIdx == null || q.items[nextIdx]?.Id !== id) return;
      q.index = nextIdx;
    } else if (nextIdx != null && q.items[nextIdx]?.Id === id) q.index = nextIdx;
    else {
      const at = q.items.findIndex((i, n) => n > q.index && i.Id === id);
      if (at >= 0) q.index = at;
    }
    queuedNext = undefined;
    // mpv moved on by itself: the one before was heard to the end.
    if (!echo && prevIdx >= 0 && prevIdx !== q.index) void learn(q.items[prevIdx], "finished");
    status = { ...status, position: 0, item_id: id, duration: secondsOf(q.items[q.index]?.RunTimeTicks) };
    publishQueue();
    changed();
    void handDownNext().then(topUp);
  });
  await listen<any>("audio-error", (ev) => {
    const item = q.items.find((i) => i.Id === ev.payload?.item_id);
    onError(`Couldn't play ${item?.Name ?? "that track"}${ev.payload?.error ? ` (${ev.payload.error})` : ""}`);
  });
  await listen("audio-next", () => void next());
  await listen("audio-prev", () => void previous());
  await listen<any>("audio-goto", (ev) => void jump(Number(ev.payload?.index ?? -1)));
  // Video took over: the backend stopped us; mirror it.
  await listen<any>("player-status", (ev) => {
    if (ev.payload?.active && status.active) {
      status = { ...status, active: false };
      q.index = -1;
      changed();
    }
  });
}
