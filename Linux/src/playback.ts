// Glue between the Jellyfin API and the Rust/mpv player backend.
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import * as api from "./api";
import { iptvUserAgent } from "./iptv";
import { expectsPicture, noPictureDetail, NoPictureWatch } from "./noPicture";
import { el, openDialog, toast } from "./ui";
import { callMain, isBrowseWindow } from "./windows";

// ---------- Audio level ----------
// mpv starts every session at 100% and forgets what came before, so the level
// is remembered here and handed to each new process on its command line — a
// session you turned down at 1am must not come back up at full volume.

const VOLUME_KEY = "aquarium.volume";
export const MAX_VOLUME = 130;

function loadVolume(): number {
  const v = parseFloat(localStorage.getItem(VOLUME_KEY) ?? "");
  return isFinite(v) && v >= 0 && v <= MAX_VOLUME ? v : 100;
}

let volume = loadVolume();

/** Last known audio level (0–130), for a new mpv session's `--volume`. */
export function getVolume(): number {
  return volume;
}

function rememberVolume(v: number): void {
  volume = Math.max(0, Math.min(MAX_VOLUME, Math.round(v)));
  try {
    localStorage.setItem(VOLUME_KEY, String(volume));
  } catch {
    // Quota exceeded — the level just won't survive a restart.
  }
}

/** mpv changed the level behind our back (its own keys, or the uosc overlay);
 *  keep the remembered value in step so the next session opens where this one
 *  left off. */
export function noteVolume(v: number): void {
  if (isFinite(v) && Math.round(v) !== volume) rememberVolume(v);
}

export interface StreamOptions {
  /** undefined = direct play; number = force transcode at this bitrate */
  maxBitrate?: number;
  resume?: boolean;
  live?: boolean;
  /** explicit start position, overrides resume */
  startSeconds?: number;
  /** The audio track to transcode with, as the server numbers it: the one mpv
   *  was playing when a smaller stream was asked for. Only ever for the same
   *  item (next episodes start from fresh options). */
  audio?: { mediaSourceId: string; index: number };
}

/**
 * How a stream came to be started, for the things that care about the
 * difference. Kept out of StreamOptions because it describes the *call*, not
 * the stream: it must not survive into the next one (nowPlaying.opts is spread
 * into quality switches).
 */
export interface StartMeta {
  /** The bitrate wasn't a fresh choice by the user — it was carried over from
   *  the last stream (an automatic quality change, the next episode, an episode
   *  picked from the in-player queue). Adaptive quality keeps its ceiling
   *  across these, so one bad stretch of network doesn't permanently pin a
   *  whole binge to 2.5 Mbps. */
  inherited?: boolean;
  /** Skip the "Starting…" toast because the caller says something better. */
  quiet?: boolean;
  /** The stream follows on from the one before it — the next episode, a
   *  quality switch, an episode from the in-player menu — rather than being
   *  something picked from the page. The player keeps its mode across a
   *  continuation (fullscreen stays fullscreen) and starts windowed otherwise. */
  continuation?: boolean;
  /** Stream from the server even when the item has been downloaded: the user
   *  picked a bitrate by hand (the in-player menu, the item page's "Stream
   *  as"). Also skips the starting-bitrate probe, since the choice is made. */
  stream?: boolean;
}

// What's currently playing, for the in-player quality/episode menus.
type NowPlaying = {
  /** The Jellyfin item when streaming; the download's meta.json record when
   *  playing from disk. */
  item: any;
  opts: StreamOptions;
  isLocal: boolean;
  queue: any[] | null;
  /** The Jellyfin item behind a downloaded file, when playback started from a
   *  server page (or it has been fetched since). Null for a file started from
   *  the Downloads view until a switch to streaming needs it. */
  serverItem: any | null;
  /** The finished download of whatever is playing, streamed or not — what
   *  the quality menu's "Downloaded" row switches back to. */
  download: any | null;
  /** How the server is sending it, for the stream info panel. */
  source?: api.PlaybackSource;
};
let nowPlaying: NowPlaying | null = null;
let lastPosition = 0;
// Set synchronously when a finished playback is about to autoplay its next
// episode, so the player bar/fullscreen stay up instead of tearing down.
let autoplayPending = false;

export function isAutoplayPending(): boolean {
  return autoplayPending;
}

/** Set when the user dismisses the Up Next card: this episode ends and stops
 *  there. Cleared whenever something new starts playing. */
let autoplayCancelled = false;

export function cancelAutoplay(): void {
  autoplayCancelled = true;
  document.dispatchEvent(new CustomEvent("aquarium-upnext-changed"));
}

export function isAutoplayCancelled(): boolean {
  return autoplayCancelled;
}

/** Undo a "stop after this one" — the sleep panel can turn it back off. */
export function resumeAutoplay(): void {
  autoplayCancelled = false;
  document.dispatchEvent(new CustomEvent("aquarium-upnext-changed"));
}

// ---------- Playback preferences ----------
// Settings → Playback. Read where they apply rather than cached, so a change
// takes hold on the next press without anything to invalidate.

/** How far the skip buttons, ←/→ and a double-tap jump, in seconds. */
export const SKIP_INTERVALS = [10, 15, 30];

export function skipInterval(): number {
  const v = Number(api.getConfig().player_skip_interval);
  return SKIP_INTERVALS.includes(v) ? v : 10;
}

/** Seconds the fullscreen controls stay up after the last pointer move. */
export const HIDE_AFTER_CHOICES = [2, 4, 6, 10];

export function hideControlsAfter(): number {
  const v = Number(api.getConfig().player_hide_after);
  return HIDE_AFTER_CHOICES.includes(v) ? v : 2;
}

/** Whether the time at the right of the timeline counts down. */
export function showsRemaining(): boolean {
  return api.getConfig().player_show_remaining === true;
}

export function setShowsRemaining(on: boolean): void {
  saveConfigSoon({ player_show_remaining: on });
  api.getConfig().player_show_remaining = on;
}

/** Off: the Up Next card still appears, it just doesn't start on its own. */
export function autoplayNextEnabled(): boolean {
  return api.getConfig().autoplay_next !== false;
}

/** Off: everything opens at the beginning, even what was started before. */
export function resumeEnabled(): boolean {
  return api.getConfig().resume_playback !== false;
}

// ---------- Up Next: the user's queue ----------
//
// Titles queued by hand with Play Next / Play Later. They play ahead of
// whatever the series would offer next, in order, and a queue started while
// nothing is playing starts at once.

let userQueue: any[] = [];

/** True while something is on screen (the last player-status said so). */
let playerRunning = false;

export function getUserQueue(): any[] {
  return userQueue;
}

function queueChanged(): void {
  nextPeek = null;
  document.dispatchEvent(new CustomEvent("aquarium-queue-changed"));
}

/** A season queues its episodes; films and episodes queue themselves. */
async function queueable(items: any[]): Promise<any[]> {
  const out: any[] = [];
  for (const item of items) {
    if (item.Type === "Season" && item.SeriesId) {
      out.push(...(await api.getEpisodes(item.SeriesId, item.Id).catch(() => [])));
    } else if (item.Type === "Movie" || item.Type === "Episode" || item.Type === "Video" || item.Type === "MusicVideo") {
      out.push(item);
    }
  }
  return out;
}

export async function queueNext(items: any[]): Promise<number> {
  if (isBrowseWindow()) return callMain("queueNext", items);
  const fresh = await queueable(items);
  if (!fresh.length) return 0;
  userQueue = [...fresh, ...userQueue.filter((q) => !fresh.some((f) => f.Id === q.Id))];
  queueChanged();
  startQueueIfIdle();
  return fresh.length;
}

export async function queueLater(items: any[]): Promise<number> {
  if (isBrowseWindow()) return callMain("queueLater", items);
  const fresh = await queueable(items);
  if (!fresh.length) return 0;
  userQueue = [...userQueue.filter((q) => !fresh.some((f) => f.Id === q.Id)), ...fresh];
  queueChanged();
  startQueueIfIdle();
  return fresh.length;
}

export function removeFromQueue(id: string): void {
  userQueue = userQueue.filter((q) => q.Id !== id);
  queueChanged();
}

export function clearQueue(): void {
  if (!userQueue.length) return;
  userQueue = [];
  queueChanged();
}

/** Play one queued title now; the ones ahead of it are passed over. */
export async function playQueued(id: string): Promise<void> {
  if (isBrowseWindow()) return callMain("playQueued", id);
  const i = userQueue.findIndex((q) => q.Id === id);
  if (i < 0) return;
  const next = userQueue[i];
  userQueue = userQueue.slice(i + 1);
  queueChanged();
  const np = nowPlaying;
  await playItem(
    next,
    { resume: true, maxBitrate: np && !np.isLocal ? np.opts.maxBitrate : undefined },
    { inherited: !!np && !np.isLocal, continuation: !!np }
  );
}

function startQueueIfIdle(): void {
  if (playerRunning || autoplayPending || !userQueue.length) return;
  const first = userQueue[0];
  userQueue = userQueue.slice(1);
  queueChanged();
  void playItem(first, { resume: true }).catch(() => {});
}

// ---------- Opening the next stream early ----------
//
// About 90 seconds before the end, the next title's PlaybackInfo is asked
// for and its stream opened on the server (`player_warm`), so the transcode
// is already running when autoplay — or Play now — reaches it, and mpv opens
// a stream that is ready instead of waiting on the server to start one.

const PREFETCH_LEAD = 90;
/** A prefetched PlaybackInfo older than this is asked for again. */
const PREFETCH_TTL_MS = 10 * 60_000;

let prefetched: {
  itemId: string;
  maxBitrate?: number;
  startTicks: number;
  src: api.PlaybackSource;
  at: number;
} | null = null;
/** The file a prefetch was last tried for, so it is tried once per file. */
let prefetchTriedFor: string | null = null;

async function maybePrefetch(st: any): Promise<void> {
  const np = nowPlaying;
  if (!np || np.opts.live || !(st.duration > 0)) return;
  const left = st.duration - (st.position ?? 0);
  if (left > PREFETCH_LEAD || left <= 5) return;
  const playingId = np.isLocal ? np.item.item_id : np.item.Id;
  if (!playingId || prefetchTriedFor === playingId) return;
  prefetchTriedFor = playingId;
  if (autoplayCancelled) return;
  const next = await peekNextEpisode().catch(() => null);
  // Only a server item streams; a downloaded next episode plays from disk.
  if (!next?.Id || nowPlaying !== np) return;
  if (await findDownload(next.Id)) return;
  const maxBitrate = np.isLocal ? undefined : np.opts.maxBitrate;
  const startTicks = resumeEnabled() ? next.UserData?.PlaybackPositionTicks ?? 0 : 0;
  try {
    const src = await api.resolvePlayback(next.Id, {
      maxBitrate,
      forceTranscode: maxBitrate !== undefined,
      copiesUpTo: copiesUpTo(next, maxBitrate),
      startTicks,
      audio: maxBitrate !== undefined ? transcodeAudio(next) : undefined,
    });
    if (nowPlaying !== np) return;
    prefetched = { itemId: next.Id, maxBitrate, startTicks, src, at: Date.now() };
    invoke("ui_log", { msg: `prefetch ${next.Id} method=${src.playMethod}` }).catch(() => {});
    await invoke("player_warm", { url: src.url }).catch((e) =>
      invoke("ui_log", { msg: `prefetch warm failed: ${e}` }).catch(() => {})
    );
  } catch (e) {
    invoke("ui_log", { msg: `prefetch failed: ${e}` }).catch(() => {});
  }
}

/** The prefetched source for this start, if it is still the right one. */
function takePrefetched(itemId: string, maxBitrate: number | undefined, startTicks: number): api.PlaybackSource | null {
  const p = prefetched;
  prefetched = null;
  if (!p || p.itemId !== itemId || p.maxBitrate !== maxBitrate || p.startTicks !== startTicks) return null;
  if (Date.now() - p.at > PREFETCH_TTL_MS) return null;
  return p.src;
}

// ---------- When playback fails ----------

/** What to offer when a stream didn't play: the same again, a smaller one,
 *  or giving up. Shown once the player has torn down, so the page is
 *  visible and the card can be an ordinary dialog. */
function showPlaybackError(message: string, np: NonNullable<typeof nowPlaying> | null, position: number): void {
  const canRetry = !!np && !np.opts.live && !!np.item;
  const smaller = np && !np.isLocal && !np.opts.live && np.item?.Id ? smallerStream(np.opts.maxBitrate) : null;
  const body = [el("p", {}, [message])];
  const actions: { label: string; primary?: boolean; run?: () => void }[] = [];
  if (np && (canRetry || np.opts.live)) {
    actions.push({
      label: "Try Again",
      primary: true,
      run: () => {
        if (np.opts.live && !np.serverItem) {
          void playChannelUrl(np.item).catch(() => {});
        } else if (np.isLocal) {
          void playLocal(np.item, { serverItem: np.serverItem, startSeconds: position }).catch(() => {});
        } else {
          void playItem(np.item, { ...np.opts, startSeconds: np.opts.live ? undefined : position }, { stream: true }).catch(() => {});
        }
      },
    });
  }
  if (smaller !== null && np) {
    actions.push({
      label: "Try a Smaller Stream",
      primary: !actions.length,
      run: () => {
        void playItem(np.item, { ...np.opts, maxBitrate: smaller, startSeconds: position }, { stream: true }).catch(() => {});
      },
    });
  }
  actions.push({ label: "Close", primary: !actions.length });
  openDialog({ title: "This didn't play", body, actions });
}

/** The next rung down from `current` (Direct Play counts as the top). */
function smallerStream(current: number | undefined): number | null {
  const rungs = QUALITY_CHOICES.map((q) => q.maxBitrate).filter((b): b is number => typeof b === "number");
  if (current === undefined) return rungs[1] ?? rungs[0] ?? null;
  const lower = rungs.find((b) => b < current);
  return lower ?? null;
}

// ---------- Saving settings ----------

/** Writing config.json is a file write with an fsync; a slider being dragged
 *  would issue one per pixel. The value on screen is already live — only the
 *  persisted copy is worth waiting for. */
const CONFIG_DEBOUNCE_MS = 300;
let configPending: Record<string, any> = {};
let configTimer = 0;

/** Save config keys, coalescing everything that arrives in the same moment. */
export function saveConfigSoon(patch: Record<string, any>): void {
  Object.assign(configPending, patch);
  clearTimeout(configTimer);
  configTimer = window.setTimeout(() => {
    const batch = configPending;
    configPending = {};
    configTimer = 0;
    void api.saveConfig(batch).catch(() => toast("Couldn't save that setting", "error"));
  }, CONFIG_DEBOUNCE_MS);
}

/**
 * Push a playback setting to the running player and to config.json at once.
 * The live half fails silently when nothing is playing, which is the common
 * case for a setting changed from the Settings page. `live`, when given, is
 * what the player is sent instead of the stored value — for a setting kept in
 * other units than the mpv property takes (the subtitle size is saved as a
 * font size and applied as `sub-scale`, a ratio).
 */
export function setLiveSetting(cfgKey: string, prop: string, value: unknown, live: unknown = value): void {
  void playerCtl.setProp(prop, live).catch(() => {});
  saveConfigSoon({ [cfgKey]: value });
}

// ---------- Sleep timer ----------
//
// Falling asleep to something is the normal way a media client gets used at
// night, and the two things anyone wants from it are "stop when this episode
// ends" and "stop in an hour". The first is autoplay cancellation, which
// already exists for the Up Next card; the second is a timer that stops
// playback outright. Both release the screen-wake inhibitor as a side effect of
// playback ending, so the machine can actually sleep afterwards.

let sleepAt: number | null = null;
let sleepTimer = 0;

/** When the sleep timer will fire, as a timestamp, or null if it isn't set. */
export function sleepDeadline(): number | null {
  return sleepAt;
}

export function cancelSleepTimer(): void {
  clearTimeout(sleepTimer);
  sleepTimer = 0;
  sleepAt = null;
  document.dispatchEvent(new CustomEvent("aquarium-sleep-changed"));
}

/** Stop playback in `minutes`. Replaces any timer already running. */
export function setSleepTimer(minutes: number): void {
  clearTimeout(sleepTimer);
  const ms = Math.max(1, minutes) * 60_000;
  sleepAt = Date.now() + ms;
  sleepTimer = window.setTimeout(() => {
    sleepTimer = 0;
    sleepAt = null;
    // Cancel autoplay first: stopping alone would end the file, and a natural
    // end is exactly what starts the next episode.
    cancelAutoplay();
    void playerCtl.stop().catch(() => {});
    toast("Sleep timer — playback stopped", "ok");
    document.dispatchEvent(new CustomEvent("aquarium-sleep-changed"));
  }, ms);
  document.dispatchEvent(new CustomEvent("aquarium-sleep-changed"));
}

// ---------- Remembered audio and subtitle tracks ----------
//
// The default-language settings decide what a *new* show opens with. This is
// the other half: when you override them for one series — the dub is bad, this
// one show needs subtitles — the next episode should already be set that way.
// Kept per series rather than globally, because that's the granularity the
// decision is actually made at.

interface TrackChoice {
  /** Language tag of the chosen audio track, if any. */
  audio?: string;
  /** Language tag of the chosen subtitle track, or "off" for none. */
  sub?: string;
}

/** Cleared when a new file starts: the first track list of a file is mpv's own
 *  choice, and it's the only one worth overriding rather than recording. */
let tracksApplied = false;

/** The current file's tracks, straight off mpv's own `track-list` — same
 *  shape as the IPC property (id, type, lang, title, selected, ...). What the
 *  player bar's audio/subtitle panels read to show the language in one click
 *  rather than opening uosc's own overlay. */
let lastTracks: any[] = [];

/** The no-picture watch for the playback in `nowPlaying`. */
let pictureWatch: { np: NowPlaying; watch: NoPictureWatch } | null = null;

/**
 * A video playing with sound and no picture (see `noPicture.ts`). A server
 * stream that isn't already a transcode is asked for again as one, quietly,
 * as the Apple app does: the server can send a version that plays. Anything
 * else is told what the stream holds, on a card above the bar.
 */
export function onNoPicture(np: NowPlaying | null, position: number): void {
  if (!np) return;
  invoke("ui_log", { msg: `no picture after ${position.toFixed(1)} s (${np.source?.playMethod ?? (np.isLocal ? "local" : "live")})` }).catch(() => {});
  const canTranscode = !np.isLocal && !np.opts.live && !!np.item?.Id && np.source?.playMethod !== "Transcode";
  if (canTranscode) {
    const top = QUALITY_CHOICES.map((q) => q.maxBitrate).find((b): b is number => typeof b === "number");
    toast("No picture in this stream — asking the server for one that plays");
    void playItem(np.item, { ...np.opts, maxBitrate: np.opts.maxBitrate ?? top, startSeconds: position }, { stream: true }).catch(() => {});
    return;
  }
  document.dispatchEvent(new CustomEvent("aquarium-no-picture", { detail: { text: noPictureDetail(lastTracks) } }));
}

export function getTracks(): any[] {
  return lastTracks;
}

function seriesTrackKey(): string | null {
  const np = nowPlaying;
  // Server episodes only. A downloaded file has been transcoded down to a
  // single audio track, and a film has no "next one" to carry a choice to.
  if (!np || np.isLocal || !np.item?.SeriesId) return null;
  return `aquarium.tracks.${np.item.SeriesId}`;
}

function readTrackChoice(key: string): TrackChoice | null {
  try {
    const raw = localStorage.getItem(key);
    const v = raw ? JSON.parse(raw) : null;
    return v && typeof v === "object" ? (v as TrackChoice) : null;
  } catch {
    return null;
  }
}

function writeTrackChoice(key: string, choice: TrackChoice): void {
  try {
    localStorage.setItem(key, JSON.stringify(choice));
  } catch {
    // Quota exceeded — the choice just won't carry to the next episode.
  }
}

/**
 * mpv reported the file's tracks. On the first report, re-apply whatever was
 * chosen for this series last time; on later ones, record what's selected now
 * (which is how a change made from the player's own track menus is captured —
 * those never go through this app).
 */
function onTrackList(tracks: any[]): void {
  lastTracks = Array.isArray(tracks) ? tracks : [];
  if (!lastTracks.length) return;
  const selected = (type: string): any => tracks.find((t) => t.type === type && t.selected);
  const key = seriesTrackKey();

  if (!tracksApplied) {
    tracksApplied = true;
    // The changes below produce another track list; that one is what gets
    // recorded, so there's nothing to write on this one.
    if (applyFirstTracks(tracks, key)) return;
  }
  if (!key) return;

  const audio = selected("audio")?.lang;
  const sub = selected("sub");
  writeTrackChoice(key, {
    ...(audio ? { audio } : {}),
    sub: sub ? (sub.lang ?? "und") : "off",
  });
}

/**
 * The first track list of a file: put back the audio track asked for (a
 * direct stream restarted from a transcode, where it was chosen), else what
 * was chosen for this series last time; and never open on a commentary when
 * the film's own track in that language is there. True when it changed one.
 */
function applyFirstTracks(tracks: any[], key: string | null): boolean {
  const audioTracks = tracks.filter((t) => t.type === "audio");
  const playing = audioTracks.find((t) => t.selected);
  let touched = false;
  const selectAudio = (want: any): void => {
    if (!want || want.selected || want === playing) return;
    void playerCtl.setTrack("audio", want.id).catch(() => {});
    touched = true;
  };
  const asked = nowPlaying?.source?.playMethod === "DirectStream" ? nowPlaying.opts.audio : undefined;
  const saved = key ? readTrackChoice(key) : null;
  if (asked) {
    selectAudio(audioTracks.find((t) => t["ff-index"] === asked.index && !t.external));
  } else if (saved?.audio) {
    const lang = saved.audio;
    selectAudio(
      audioTracks.find((t) => t.lang === lang && !api.isCommentaryTrack(t)) ?? audioTracks.find((t) => t.lang === lang)
    );
  } else if (playing && api.isCommentaryTrack(playing)) {
    selectAudio(audioTracks.find((t) => t.lang === playing.lang && !api.isCommentaryTrack(t)));
  }
  if (saved?.sub === "off") {
    if (tracks.some((t) => t.type === "sub" && t.selected)) {
      void playerCtl.setTrack("sub", "no").catch(() => {});
      touched = true;
    }
  } else if (saved?.sub) {
    const want = tracks.find((t) => t.type === "sub" && t.lang === saved.sub);
    if (want && !want.selected) {
      void playerCtl.setTrack("sub", want.id).catch(() => {});
      touched = true;
    }
  }
  return touched;
}

/** The audio a transcode of this item is asked for (see `api.streamAudioIndex`). */
function transcodeAudio(item: any): StreamOptions["audio"] {
  const id = item?.MediaSources?.[0]?.Id;
  const index = api.streamAudioIndex(item);
  return typeof id === "string" && index != null ? { mediaSourceId: id, index } : undefined;
}

/** One of the source's soundtracks, for the audio menus while a transcode plays. */
export interface StreamAudioTrack {
  /** The server's index for it. */
  index: number;
  title?: string;
  lang?: string;
  codec?: string;
  channels?: number;
  default: boolean;
  selected: boolean;
}

/**
 * Every soundtrack the file has, while a transcode plays, which carries only
 * the one it was asked for (so mpv's own track list has just that one).
 * Null for a direct stream, a download, or live TV, where mpv's list is the
 * whole story.
 */
export function streamAudioTracks(): StreamAudioTrack[] | null {
  const np = nowPlaying;
  const src = np?.source;
  if (!np || np.isLocal || np.opts.live || src?.playMethod !== "Transcode") return null;
  const ms = src.mediaSource;
  const streams: any[] = (ms?.MediaStreams ?? []).filter((st: any) => st?.Type === "Audio" && Number.isInteger(st.Index));
  if (!streams.length) return null;
  const current = np.opts.audio?.index ?? ms?.DefaultAudioStreamIndex ?? streams[0].Index;
  return streams.map((st) => ({
    index: st.Index,
    title: st.Title || undefined,
    lang: st.Language || undefined,
    codec: st.Codec || undefined,
    channels: typeof st.Channels === "number" ? st.Channels : undefined,
    default: !!st.IsDefault,
    selected: st.Index === current,
  }));
}

/**
 * Restart a transcode on another of the file's soundtracks, keeping the
 * position and the bitrate. Remembered for the series the way a pick from
 * mpv's own list is.
 */
export async function switchStreamAudio(index: number): Promise<void> {
  const np = nowPlaying;
  const src = np?.source;
  if (!np || np.isLocal || !src || src.playMethod !== "Transcode") return;
  const pos = lastPosition;
  invoke("ui_log", { msg: `audio-switch index=${index} lastPosition=${pos}` }).catch(() => {});
  const key = seriesTrackKey();
  const lang = (src.mediaSource?.MediaStreams ?? []).find((st: any) => st?.Index === index)?.Language;
  if (key && lang) writeTrackChoice(key, { ...(readTrackChoice(key) ?? { sub: "off" }), audio: lang });
  await playItem(
    np.item,
    { ...np.opts, startSeconds: np.opts.live ? undefined : pos, audio: { mediaSourceId: src.mediaSourceId, index } },
    { stream: true, continuation: true, quiet: true }
  );
}

/** What's on screen, for the Up Next card and the segment lookups. */
export function getNowPlaying(): { item: any; isLocal: boolean } | null {
  return nowPlaying ? { item: nowPlaying.item, isLocal: nowPlaying.isLocal } : null;
}

// The episode that would follow the current one, resolved once and kept until
// playback moves on. Finding it costs one or two requests, and the Up Next card
// asks on every status tick.
let nextPeek: { forId: string; item: any | null } | null = null;

/**
 * The next episode, without starting it — what the Up Next card names. Null
 * when there isn't one, when the item isn't an episode, or while a shuffle is
 * running (the next draw isn't decided until the current episode ends, and
 * naming one early would be a lie).
 */
export async function peekNextEpisode(): Promise<any | null> {
  const np = nowPlaying;
  if (userQueue.length) return userQueue[0];
  if (!np || isShuffling()) return null;
  const id = np.isLocal ? np.item.item_id : np.item.Id;
  if (!id) return null;
  const cached = nextPeek;
  if (cached && cached.forId === id) return cached.item;
  const server = nextFromServer(np);
  const isEpisode = server
    ? server.Type === "Episode" && server.SeriesId
    : isLocalEpisode(np.item);
  if (!isEpisode) {
    nextPeek = { forId: id, item: null };
    return null;
  }
  const found = server
    ? await findNextEpisode(server).catch(() => null)
    : await findNextLocalEpisode(np.item).catch(() => null);
  nextPeek = { forId: id, item: found };
  return found;
}

/** Start the next episode now rather than waiting for this one to run out. */
export async function playNextNow(): Promise<boolean> {
  const np = nowPlaying;
  if (!np || autoplayPending) return false;
  autoplayPending = true;
  try {
    return await autoplayNext(np);
  } finally {
    autoplayPending = false;
  }
}

export function itemTitle(item: any): string {
  if (item.Type === "Episode" && item.SeriesName) {
    const s = item.ParentIndexNumber, e = item.IndexNumber;
    const code = s != null && e != null ? ` Season ${s}, Episode ${e}` : "";
    return `${item.SeriesName}${code} · ${item.Name}`;
  }
  return item.Name ?? "Aquarium";
}

/** The finished download of a server item, or null when there isn't one. */
async function findDownload(itemId: string): Promise<any | null> {
  if (!itemId) return null;
  const items = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
  return items.find((d: any) => d.item_id === itemId && d.status === "complete" && d.path) ?? null;
}

/** Bytes asked for by the pre-flight bandwidth probe. The backend reads the
 *  body for a second and a half (three on a slow line) and stops, taking the
 *  median of quarter-second slices after a warm-up (server.rs `speed_rate`),
 *  so this is an upper bound that a fast line never runs out of, not a
 *  download anyone waits for in full. */
const BITRATE_PROBE_BYTES = 8_000_000;
/** How much of the measured throughput to actually plan around. A number
 *  measured once, over Wi-Fi, on a link other things may also be using, is
 *  optimistic almost by definition — planning against all of it is exactly
 *  how a probe like this ends up causing the stall it was meant to avoid. */
const BITRATE_PROBE_SAFETY = 0.7;

/**
 * Pick a starting rung from a fresh bandwidth measurement (under Auto,
 * `autoRung` then turns "Direct Play" into the top transcode): Direct Play when
 * the connection comfortably covers what the source is actually encoded at
 * (the one number Direct Play can't be capped by), else the best transcode
 * the measurement can plausibly hold. Undefined — Direct Play, unconditionally
 * — whenever there's nothing to go on: the probe failed, or the item carries
 * no bitrate of its own to compare against.
 *
 * This only ever sets the *opening* rung. Whatever it picks, playback is
 * still watched live from there by adaptive.ts, which reacts to how the
 * stream actually behaves rather than to one measurement taken before it
 * started.
 */
async function pickStartingBitrate(item: any): Promise<number | undefined> {
  if (!speedCheckEnabled()) return undefined;
  const measured = await api.probeBandwidth(BITRATE_PROBE_BYTES);
  if (!measured) return undefined;
  // Adaptive quality keeps it: a stall on this stream steps straight down to
  // what the line carries rather than one rung at a time.
  document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: measured } }));
  const budget = measured * BITRATE_PROBE_SAFETY;
  const source = item?.MediaSources?.[0]?.Bitrate;
  if (typeof source !== "number" || source <= 0 || source <= budget) return undefined;
  // QUALITY_CHOICES runs best-first after Direct Play (index 0), so the first
  // rung whose cap fits the budget is the best one that does.
  const rung = QUALITY_CHOICES.slice(1).find((q) => (q.maxBitrate ?? 0) <= budget);
  return (rung ?? QUALITY_CHOICES[QUALITY_CHOICES.length - 1]).maxBitrate;
}

/** The sound and the container on top of the file's stated bitrate, so the
 *  server's video budget (the ceiling less the audio) still covers a picture
 *  it is copying. */
export const COPY_MARGIN = 1_500_000;
/** Past this an encode (a codec that can't be copied) asks too much. */
export const COPY_LIMIT = 120_000_000;

const rungBitrates = (): number[] =>
  QUALITY_CHOICES.map((q) => q.maxBitrate).filter((b): b is number => typeof b === "number");

/**
 * Where Auto's ladder starts for a file: the transcode that carries the file's
 * own rate, so its own picture size — the smallest rung at or above the file's
 * bitrate and room for the sound (Jellyfin sizes the picture from the cap, and
 * copies an H.264 picture under it untouched). The top rung when the file is
 * bigger than every cap or says nothing of its size. Auto never plays the
 * original itself: a climb from a transcode to the file swapped the whole
 * delivery under the picture, and was the most jarring move it made
 * (2026-12-15). Direct is still there to pick by hand.
 */
export function autoTopBitrate(sourceBitrate?: number): number {
  const rungs = rungBitrates();
  if (!sourceBitrate || sourceBitrate <= 0) return rungs[0];
  const fits = rungs.filter((b) => b >= sourceBitrate + COPY_MARGIN);
  return fits.length ? Math.min(...fits) : rungs[0];
}

/** What Auto's top asks the server for: its rung, or the file's own bitrate
 *  and room for the sound where that is more (a file heavier than every rung),
 *  so its picture is copied rather than re-encoded (2026-12-16). */
export function autoTopCeiling(sourceBitrate?: number): number {
  const top = autoTopBitrate(sourceBitrate);
  if (!sourceBitrate || sourceBitrate <= 0) return top;
  return Math.max(top, Math.min(sourceBitrate + COPY_MARGIN, COPY_LIMIT));
}

/** A rung Auto would open at, as Auto may have it: the original (undefined)
 *  is the top transcode, nothing goes past the top, and a measured rung at the
 *  top of a file the top can't carry as it is (the probe said the line can't
 *  carry the file) is the rung below. */
export function autoRung(maxBitrate: number | undefined, sourceBitrate?: number): number {
  const top = autoTopBitrate(sourceBitrate);
  if (maxBitrate === undefined) return top;
  if (maxBitrate < top) return maxBitrate;
  if (autoTopCeiling(sourceBitrate) <= top) return top;
  const rungs = rungBitrates();
  return rungs[Math.min(rungs.indexOf(top) + 1, rungs.length - 1)];
}

/** The ceiling a stream at `maxBitrate` is asked for with: Auto's top welcomes
 *  the file's own picture; anything else is a cap that means what it says. */
function copiesUpTo(item: any, maxBitrate: number | undefined, live?: boolean): number | undefined {
  if (!isAdaptiveEnabled() || live || maxBitrate === undefined) return undefined;
  const source = item?.MediaSources?.[0]?.Bitrate;
  return maxBitrate === autoTopBitrate(source) ? autoTopCeiling(source) : undefined;
}

export async function playItem(
  item: any,
  opts: StreamOptions = {},
  meta: StartMeta = {}
): Promise<void> {
  if (isBrowseWindow()) return callMain("playItem", item, opts, meta);
  const s = api.getSession();
  if (!s) throw new Error("Not logged in");
  // Shuffle only ever covers downloaded files; streaming anything ends it.
  shuffleState = null;
  const startTicks =
    opts.startSeconds != null
      ? Math.max(0, Math.floor(opts.startSeconds * 10_000_000))
      : opts.resume && resumeEnabled()
        ? item.UserData?.PlaybackPositionTicks ?? 0
        : 0;
  // A finished download beats any stream: no server transcode, no network to
  // stall on. The quality menu can still move it to a stream (see
  // switchQuality), and adaptive quality falls back to it.
  const download = opts.live ? null : await findDownload(item.Id);
  if (download && !meta.stream) {
    if (!meta.quiet) toast(`Starting “${item.Name}” from downloads…`);
    await playLocal(download, {
      continuation: meta.continuation,
      inherited: meta.inherited,
      serverItem: item,
      startSeconds: startTicks / 10_000_000,
    });
    return;
  }
  // Keep the episode queue when switching quality or hopping episodes
  // within the same series.
  const keepQueue =
    nowPlaying?.queue && nowPlaying.serverItem?.SeriesId === item.SeriesId
      ? nowPlaying.queue
      : null;
  nowPlaying = { item, opts, isLocal: false, queue: keepQueue, serverItem: item, download };
  // Captured before the probe below, which is the only await between here and
  // using it: a later call — a fast double-press of Play, a quality switch —
  // would replace `nowPlaying` with its own object while this one is still in
  // flight, and the check further down is what stops this call clobbering it
  // on the way back.
  const startedPlaying = nowPlaying;
  autoplayCancelled = false;
  nextPeek = null;
  tracksApplied = false;
  if (!meta.quiet) toast(`Starting “${item.Name}”…`);
  // A fresh start with no quality already decided — by hand, or inherited
  // from the episode before it — gets a quick bandwidth check first, so a
  // slow remote connection doesn't have to buffer its way down from Direct
  // Play before landing on a bitrate it can actually hold. Run after the
  // toast above, not before it: "Starting…" shouldn't wait on a network round
  // trip of its own. Autoplay, a hand-picked quality, and live TV all already
  // know what they want and skip it.
  //
  // With Quality held on a rung rather than on Auto, that rung is where
  // every stream opens (Settings → Video → Streaming quality, or the last one
  // picked in the player's Quality card), and nothing is measured.
  const fresh = opts.maxBitrate === undefined && !meta.inherited && !meta.stream && !opts.live;
  const picked = !fresh
    ? opts.maxBitrate
    : isAdaptiveEnabled() || opts.audio
      ? await pickStartingBitrate(item)
      : defaultBitrate();
  // Auto opens on a transcode, never the file: at best the one at the file's
  // own size (`autoTopBitrate`).
  const maxBitrate = fresh && isAdaptiveEnabled()
    ? autoRung(picked, item?.MediaSources?.[0]?.Bitrate)
    : picked;
  // Set on the same object, not a copy: the identity checks below (recording
  // the source, the "This didn't play" card) compare against startedPlaying.
  // A transcode holds one soundtrack, so it is asked for the one the player
  // would pick (the prefetch above asks the same way); kept in the options so
  // a later quality switch carries it on.
  const audio = opts.audio ?? (maxBitrate !== undefined && !opts.live ? transcodeAudio(item) : undefined);
  if (nowPlaying === startedPlaying) nowPlaying.opts = { ...opts, maxBitrate, ...(audio ? { audio } : {}) };
  try {
    const src =
      (!opts.live && !opts.audio && takePrefetched(item.Id, maxBitrate, startTicks)) ||
      (await api.resolvePlayback(item.Id, {
        maxBitrate,
        forceTranscode: maxBitrate !== undefined,
        copiesUpTo: copiesUpTo(item, maxBitrate, opts.live),
        live: opts.live,
        startTicks,
        audio,
      }));
    if (nowPlaying === startedPlaying) nowPlaying.source = src;
    invoke("ui_log", { msg: `playItem ${item.Id} method=${src.playMethod} startTicks=${startTicks} maxBitrate=${maxBitrate}` }).catch(() => {});
    await invoke("player_play", {
      req: {
        url: src.url,
        ...(src.subtitles ? { subtitles: src.subtitles } : {}),
        title: itemTitle(item),
        start_seconds: startTicks > 0 ? startTicks / 10_000_000 : null,
        volume,
        ctx: {
          item_id: item.Id,
          media_source_id: src.mediaSourceId,
          play_session_id: src.playSessionId,
          play_method: src.playMethod,
          server_url: s.server,
          user_id: s.userId,
          device_id: s.deviceId,
          is_local: false,
          live: !!opts.live,
        },
      },
    });
    document.dispatchEvent(
      new CustomEvent("aquarium-player-started", {
        detail: { inherited: !!meta.inherited, continuation: !!meta.continuation },
      })
    );
  } catch (e: any) {
    invoke("ui_log", { msg: `playItem FAILED: ${e?.message ?? e}` }).catch(() => {});
    if (nowPlaying === startedPlaying) showPlaybackError(e?.message ?? String(e), startedPlaying, startTicks / 10_000_000);
    else toast(`Playback failed: ${e.message ?? e}`, "error");
    throw e;
  }
}

/** The frame rates the audio sync clips come in (mpv.rs SYNC_TEST_RATES). */
export const SYNC_TEST_RATES = [24, 25, 30, 50, 60] as const;

/** What the iPhone's Measure page reads for a clip: the rate on test and the
 *  delay in force, in mpv's sign (positive plays the sound later). The Apple
 *  app's `SyncCode`. */
export function syncCode(fps: number, delaySeconds: number): string {
  return `AQSYNC:1:${fps}:${Math.round(delaySeconds * 1000)}`;
}

/**
 * Settings › Audio › Test audio sync: one of the Apple app's sync clips (a
 * millisecond ruler whose line crosses 0 as the beep starts), looping, with
 * the card under the picture that moves the audio delay (main.ts).
 */
export async function playSyncTest(fps: number): Promise<void> {
  if (isBrowseWindow()) return callMain("playSyncTest", fps);
  shuffleState = null;
  const path = await invoke<string>("sync_test_clip", { fps });
  const item = { Id: `aquarium-sync-test-${fps}`, Name: `Audio sync test · ${fps} fps`, Type: "Video", __syncTest: fps };
  nowPlaying = { item, opts: {}, isLocal: true, queue: null, serverItem: null, download: null };
  autoplayCancelled = false;
  nextPeek = null;
  tracksApplied = false;
  // No ctx: nothing is reported to the server or kept as progress.
  await invoke("player_play", { req: { url: path, title: item.Name, start_seconds: null, volume } });
  await mpvCommand(["set_property", "loop-file", "inf"]).catch(() => {});
  document.dispatchEvent(new CustomEvent("aquarium-player-started", { detail: { inherited: false, continuation: false } }));
  document.dispatchEvent(new CustomEvent("aquarium-sync-test", { detail: { fps } }));
}

/**
 * Play a channel from a custom M3U playlist: mpv is pointed straight at the
 * provider's URL with no server in between.
 *
 * The context carries no `server_url`, which is what keeps the Jellyfin token
 * out of the request (see `http_auth_header` in player.rs) and stops playback
 * being reported to a server that has never heard of this channel. `live` still
 * has to be set, so the player bar shows Live rather than a scrubber.
 */
export async function playChannelUrl(
  ch: any,
  opts: { quiet?: boolean; continuation?: boolean } = {}
): Promise<void> {
  if (isBrowseWindow()) return callMain("playChannelUrl", ch, opts);
  shuffleState = null;
  nowPlaying = { item: ch, opts: { live: true }, isLocal: false, queue: null, serverItem: null, download: null };
  const started = nowPlaying;
  autoplayCancelled = false;
  nextPeek = null;
  tracksApplied = false;
  if (!opts.quiet) toast(`Starting “${ch.Name}”…`);
  // A channel is a session on the far end more often than it is a file, and
  // a cold one can take a good while to come up. The backend waits for it —
  // and retries, since the server has been seen answering a request made
  // while it was still starting with a 500 — so mpv only ever opens a
  // running stream. The second toast is there because the first has faded
  // by the time a slow one arrives, and silence reads as a failure. A quiet
  // caller (the guide's tuning screen) says all of this itself.
  const slow = opts.quiet
    ? 0
    : window.setTimeout(() => toast(`Still waiting for “${ch.Name}” to start…`), 5000);
  try {
    invoke("ui_log", { msg: `playChannelUrl ${ch.Id}` }).catch(() => {});
    // Some stream servers vary what they serve by the client they see; the
    // same string goes to the warm-up request and to mpv.
    const userAgent = iptvUserAgent();
    const url = await invoke<string>("resolve_stream", { url: ch.StreamUrl, userAgent }).finally(
      () => clearTimeout(slow)
    );
    // The user moved on to something else while the channel was starting.
    if (nowPlaying?.item !== ch) return;
    await invoke("player_play", {
      req: {
        url,
        title: ch.Name ?? "Live TV",
        start_seconds: null,
        volume,
        user_agent: userAgent,
        ctx: {
          item_id: ch.Id,
          is_local: false,
          live: true,
        },
      },
    });
    document.dispatchEvent(
      new CustomEvent("aquarium-player-started", { detail: { continuation: !!opts.continuation } })
    );
  } catch (e: any) {
    clearTimeout(slow);
    invoke("ui_log", { msg: `playChannelUrl FAILED: ${e?.message ?? e}` }).catch(() => {});
    if (nowPlaying === started) showPlaybackError(e?.message ?? String(e), started, 0);
    else toast(`Playback failed: ${e?.message ?? e}`, "error");
    throw e;
  }
}

export async function playLocal(
  dl: any,
  opts: {
    keepShuffle?: boolean;
    /** See StartMeta — the next episode of a binge or a switch, not a click. */
    continuation?: boolean;
    inherited?: boolean;
    /** The Jellyfin item this file is a copy of, when the caller has it. */
    serverItem?: any;
    /** Start here instead of the file's own saved position. */
    startSeconds?: number;
  } = {}
): Promise<void> {
  if (isBrowseWindow()) return callMain("playLocal", dl, opts);
  // Deliberately playing one item ends an in-progress shuffle; only the
  // shuffle's own draws (and its first episode) keep it alive.
  if (!opts.keepShuffle) shuffleState = null;
  const s = api.getSession();
  const resumeTicks =
    opts.startSeconds != null ? Math.floor(opts.startSeconds * 10_000_000) : dl.position_ticks ?? 0;
  const series = opts.serverItem?.SeriesId;
  nowPlaying = {
    item: dl,
    opts: {},
    isLocal: true,
    // The in-player episode list, kept across a switch or an episode hop.
    queue: series && nowPlaying?.serverItem?.SeriesId === series ? nowPlaying!.queue : null,
    serverItem: opts.serverItem ?? null,
    download: dl,
  };
  const started = nowPlaying;
  autoplayCancelled = false;
  nextPeek = null;
  tracksApplied = false;
  // Played with the server in reach: keep its intro and credits markers with
  // the download, for one saved before they were kept or analysed since.
  if (dl.item_id && s && !api.isOffline()) void api.keepMediaSegments(dl.item_id);
  try {
    await invoke("player_play", {
      req: {
        url: dl.path,
        title: dl.title ?? dl.name ?? "Downloaded item",
        start_seconds: resumeTicks > 0 ? resumeTicks / 10_000_000 : null,
        // Transcoded downloads have no duration in the container (saved from
        // a live mux), so give the player the real runtime from metadata.
        known_duration_seconds: dl.run_time_ticks > 0 ? dl.run_time_ticks / 10_000_000 : null,
        volume,
        ctx: {
          item_id: dl.item_id,
          is_local: true,
          live: false,
          // Enough for the backend to opportunistically sync progress if we
          // happen to be online; it reads the token from the keyring itself.
          server_url: s?.server ?? null,
          user_id: s?.userId ?? null,
          device_id: s?.deviceId ?? null,
        },
      },
    });
    document.dispatchEvent(
      new CustomEvent("aquarium-player-started", {
        detail: { inherited: !!opts.inherited, continuation: !!opts.continuation },
      })
    );
  } catch (e: any) {
    // The same card as a stream: Try Again reopens the file where it was.
    if (nowPlaying === started) showPlaybackError(e?.message ?? String(e), started, resumeTicks / 10_000_000);
    else toast(`Playback failed: ${e.message ?? e}`, "error");
  }
}

// ---------- Autoplay next episode ----------

/** Same heuristic the Downloads view uses to tell episodes from movies. */
function isLocalEpisode(dl: any): boolean {
  return dl.type === "Episode" || (!!dl.series && dl.type !== "Movie");
}

/** Do two downloaded episodes belong to the same series? Falls back to the
 *  series name for downloads saved before series_id was recorded. */
function sameSeries(ref: any, dl: any): boolean {
  return ref.series_id ? dl.series_id === ref.series_id : !!ref.series && dl.series === ref.series;
}

/** A file that's already been watched through would otherwise "resume" in its
 *  closing seconds — hand back a copy that starts from the top instead. */
function fromStart(dl: any): any {
  const done =
    dl.played || (dl.run_time_ticks > 0 && (dl.position_ticks ?? 0) / dl.run_time_ticks > 0.9);
  return done ? { ...dl, position_ticks: 0 } : dl;
}

/** Next episode on the server: next in season, else first of the next season. */
async function findNextEpisode(item: any): Promise<any | null> {
  const eps = await api.getEpisodes(item.SeriesId, item.SeasonId).catch(() => []);
  const i = eps.findIndex((e: any) => e.Id === item.Id);
  if (i >= 0 && i + 1 < eps.length) return eps[i + 1];
  const seasons = await api.getSeasons(item.SeriesId).catch(() => []);
  const si = seasons.findIndex((s: any) => s.Id === item.SeasonId);
  const nextSeason = si >= 0 ? seasons[si + 1] : null;
  if (!nextSeason) return null;
  const nextEps = await api.getEpisodes(item.SeriesId, nextSeason.Id).catch(() => []);
  return nextEps[0] ?? null;
}

/** Next downloaded episode of the same series, in (season, episode) order. */
async function findNextLocalEpisode(dl: any): Promise<any | null> {
  const items = await invoke<any[]>("downloads_list").catch(() => []);
  const eps = items.filter(
    (d: any) => d.status === "complete" && d.path && isLocalEpisode(d) && sameSeries(dl, d)
  );
  eps.sort(
    (a: any, b: any) =>
      (a.season ?? 0) - (b.season ?? 0) || (a.episode ?? 0) - (b.episode ?? 0)
  );
  const i = eps.findIndex((d: any) => d.item_id === dl.item_id);
  return i >= 0 ? eps[i + 1] ?? null : null;
}

// ---------- Shuffle (downloaded series) ----------

/** An in-progress shuffle over one downloaded series. */
interface ShuffleState {
  /** Any episode of the series, used to match the rest of the pool. */
  ref: any;
  /** Episodes already drawn in this pass. Cleared once every downloaded
   *  episode has played, so nothing repeats until it has to. */
  seen: Set<string>;
}

let shuffleState: ShuffleState | null = null;

/** True while shuffle is driving what plays next. */
export function isShuffling(): boolean {
  return shuffleState !== null;
}

/**
 * Start shuffling a downloaded series: plays a random episode now, and keeps
 * drawing random ones as each finishes (see autoplayNext) until playback is
 * stopped or something else is played. Works on however much of the show is
 * downloaded — there's no completeness requirement.
 */
export async function startLocalShuffle(eps: any[]): Promise<void> {
  if (isBrowseWindow()) return callMain("startLocalShuffle", eps);
  const pool = eps.filter((e) => e.status === "complete" && e.path);
  if (!pool.length) {
    toast("Nothing to shuffle — no playable downloads", "error");
    return;
  }
  const first = pool[Math.floor(Math.random() * pool.length)];
  shuffleState = { ref: first, seen: new Set([first.item_id]) };
  toast(`Shuffling ${first.series ?? "series"} · ${pool.length} episode${pool.length === 1 ? "" : "s"}`);
  await playLocal(fromStart(first), { keepShuffle: true });
}

/** Draw the next episode of the shuffled series, or null when it's spent. */
async function nextShuffledEpisode(current: any): Promise<any | null> {
  const st = shuffleState;
  if (!st) return null;
  // Re-read from disk every time so episodes downloaded (or deleted) mid-binge
  // join or leave the shuffle.
  const items = await invoke<any[]>("downloads_list").catch(() => []);
  const pool = items.filter(
    (d: any) => d.status === "complete" && d.path && isLocalEpisode(d) && sameSeries(st.ref, d)
  );
  if (!pool.length) return null;

  let choices = pool.filter((d: any) => !st.seen.has(d.item_id));
  if (!choices.length) {
    // Whole series has played — reshuffle, just never straight back into the
    // episode that only just ended.
    st.seen.clear();
    choices = pool.filter((d: any) => d.item_id !== current.item_id);
    if (!choices.length) return null; // one-episode series: nothing to move to
  }
  const next = choices[Math.floor(Math.random() * choices.length)];
  st.seen.add(next.item_id);
  return next;
}

/**
 * The server item to find the next episode from, or null to look among the
 * downloads instead. A downloaded file started from a server page walks the
 * server's episode list — the next one plays from disk if it's downloaded too
 * (playItem checks), and streams if not. One started from the Downloads view,
 * or a shuffle, stays within the downloads.
 */
function nextFromServer(np: NonNullable<typeof nowPlaying>): any | null {
  if (!np.isLocal) return np.item;
  return np.serverItem && !isShuffling() ? np.serverItem : null;
}

/** Returns true when a next episode was found and playback started. */
async function autoplayNext(np: NonNullable<typeof nowPlaying>): Promise<boolean> {
  if (userQueue.length) {
    const next = userQueue[0];
    userQueue = userQueue.slice(1);
    queueChanged();
    toast(`Up next: ${itemTitle(next)}`);
    await playItem(
      next,
      { resume: true, maxBitrate: np.isLocal ? undefined : np.opts.maxBitrate },
      { inherited: !np.isLocal, continuation: true, quiet: true }
    );
    return true;
  }
  const server = nextFromServer(np);
  if (!server) {
    const shuffling = isShuffling();
    const next = shuffling
      ? await nextShuffledEpisode(np.item)
      : await findNextLocalEpisode(np.item);
    if (!next) return false;
    toast(`${shuffling ? "Shuffle" : "Up next"}: ${next.title ?? next.name ?? "next episode"}`);
    // Start over instead of "resuming" at the end of an already-watched file.
    await playLocal(fromStart(next), { keepShuffle: true, continuation: true });
    return true;
  }
  const next = await findNextEpisode(server);
  if (!next) return false;
  toast(`Up next: ${itemTitle(next)}`);
  // After a downloaded file there's no bitrate to carry over, so a next
  // episode that has to stream gets the usual bandwidth probe.
  await playItem(
    next,
    { resume: true, maxBitrate: np.isLocal ? undefined : np.opts.maxBitrate },
    { inherited: !np.isLocal, continuation: true, quiet: true }
  );
  return true;
}

/**
 * Called (synchronously) from the player-status listener when playback ends.
 * Decides whether this end warrants autoplay and, if so, kicks it off.
 */
function maybeAutoplay(st: any): void {
  const np = nowPlaying;
  if (!np || autoplayPending) return;
  // Dismissing the Up Next card means "stop after this one".
  if (autoplayCancelled) {
    if (st.ended || st.requested_stop) shuffleState = null;
    return;
  }
  // Only a natural end-of-file counts: not user stop, not live, not mid-file.
  if (!st.ended || st.requested_stop) {
    // Stopping playback by hand is how you get out of a shuffle.
    if (st.requested_stop) shuffleState = null;
    return;
  }
  if (np.opts.live && !userQueue.length) return;
  if (!np.opts.live && (!(st.duration > 0) || st.position / st.duration < 0.9)) return;
  const playingId = np.isLocal ? np.item.item_id : np.item.Id;
  if (st.item_id && playingId && st.item_id !== playingId) return;
  if (!userQueue.length) {
    // Settings → Playback: the card still showed; it just doesn't start.
    if (!autoplayNextEnabled() && !isShuffling()) return;
    const server = nextFromServer(np);
    const isEpisode = server ? server.Type === "Episode" && server.SeriesId : isLocalEpisode(np.item);
    if (!isEpisode) return;
  }

  autoplayPending = true;
  void (async () => {
    let started = false;
    try {
      started = await autoplayNext(np);
    } catch (e) {
      invoke("ui_log", { msg: `autoplay failed: ${e}` }).catch(() => {});
    }
    autoplayPending = false;
    // Nothing next (or it failed): let the UI tear the player down normally.
    if (!started) {
      shuffleState = null;
      document.dispatchEvent(new CustomEvent("aquarium-autoplay-none"));
    }
  })();
}

// ---------- Disk space ----------

/** Never fill the volume to the last byte: a download that lands on a disk with
 *  nothing left takes the rest of the desktop down with it. */
const SPACE_HEADROOM = 1 << 30; // 1 GiB

/** Free bytes on the downloads volume, or null when the backend can't tell. */
export async function freeSpace(): Promise<number | null> {
  const v = await invoke<number | null>("disk_free").catch(() => null);
  return typeof v === "number" && v > 0 ? v : null;
}

/** Total estimated size of a set of items at one quality, or null when none of
 *  them can be estimated (a server that reports no size and no runtime). */
function estimateTotal(items: any[], q: api.DownloadQuality): number | null {
  let sum = 0;
  let known = false;
  for (const item of items) {
    // Per item, because the direct-file rule can substitute the original for
    // some episodes of a season and not others.
    const e = api.estimateDownloadSize(item, api.effectiveDownloadQuality(item, q));
    if (e == null) continue;
    known = true;
    sum += e;
  }
  return known ? sum : null;
}

/**
 * Gate a download on the disk having room for it.
 *
 * Resolves to the quality to go ahead with — the one asked for when it fits,
 * a smaller one if the user picks that instead — or null if they backed out.
 * Anything unknowable (no estimate, no free-space figure) queues as before:
 * this exists to catch the obvious failure, not to become a new way to fail.
 */
async function resolveSpace(
  items: any[],
  q: api.DownloadQuality,
  what: string
): Promise<api.DownloadQuality | null> {
  const need = estimateTotal(items, q);
  const free = await freeSpace();
  if (need == null || free == null || need + SPACE_HEADROOM <= free) return q;

  // Rungs below the chosen one that would actually fit, cheapest fit first.
  const alternatives = api.DOWNLOAD_QUALITIES.filter((alt) => {
    if (alt.label === q.label) return false;
    const n = estimateTotal(items, alt);
    return n != null && n + SPACE_HEADROOM <= free;
  });

  return new Promise((resolve) => {
    let settled = false;
    const done = (v: api.DownloadQuality | null): void => {
      if (settled) return;
      settled = true;
      resolve(v);
    };
    openDialog({
      title: "Not enough disk space",
      body: [
        `${what} at ${q.label} needs about ${api.bytesToText(need)}, and there is ` +
          `${api.bytesToText(free)} free where downloads are kept.`,
      ].map((text) => {
        const p = document.createElement("p");
        p.textContent = text;
        return p;
      }),
      actions: [
        ...alternatives.map((alt) => ({
          label: `Use ${alt.label} (~${api.bytesToText(estimateTotal(items, alt)!)})`,
          primary: alternatives[0] === alt,
          run: () => done(alt),
        })),
        { label: "Download anyway", danger: true, run: () => done(q) },
        { label: "Cancel", run: () => done(null) },
      ],
      onDismiss: () => done(null),
    });
  });
}

/**
 * Download one item. It goes through the same queue as a season, so a pause,
 * the unmetered-only setting, one-transcode-at-a-time and the parallel limit
 * all hold for it too; with nothing in the way it starts at once.
 */
export async function startDownload(item: any, q: api.DownloadQuality): Promise<void> {
  if (isBrowseWindow()) return callMain("startDownload", item, q);
  ensureQueueBridge();
  if (dlActive.has(item.Id) || dlQueue.some((e) => entryId(e) === item.Id)) {
    toast(`“${item.Name}” is already in the download queue`);
    return;
  }
  const chosen = await resolveSpace([item], q, itemTitle(item));
  if (!chosen) return;
  dlQueue.push({ item, q: chosen, spaceChecked: true });
  notifyQueueChanged();
  await pumpQueue();
  if (dlQueue.some((e) => entryId(e) === item.Id)) {
    const why = downloadHoldReason();
    toast(`Queued: ${item.Name}${why ? ` · ${why.toLowerCase()}` : ""}`, "ok");
  }
}

/** Start one transfer now. Only the queue calls this. */
async function beginDownload(
  item: any,
  q: api.DownloadQuality,
  spaceChecked = false
): Promise<void> {
  const chosen = spaceChecked ? q : await resolveSpace([item], q, itemTitle(item));
  if (!chosen) return;
  // Last stop before the request is built, so every path in — a single item, a
  // season, the queue restored from a previous run — gets the original file
  // whenever transcoding would only make it bigger.
  q = api.effectiveDownloadQuality(item, chosen);
  const swapped = q !== chosen;
  const { url, fileName } = api.buildDownload(item, q);
  const img = api.imageUrl(item, "Primary", 500);
  const seriesImg = item.Type === "Episode" ? api.seriesPosterUrl(item, 500) : null;
  const seasonImg = item.Type === "Episode" ? api.seasonPosterUrl(item, 500) : null;
  await invoke("download_start", {
    req: {
      item_id: item.Id,
      url,
      file_name: fileName,
      image_url: img,
      series_image_url: seriesImg,
      season_image_url: seasonImg,
      estimated_bytes: api.estimateDownloadSize(item, q),
      meta: {
        name: item.Name,
        title: itemTitle(item),
        type: item.Type,
        series: item.SeriesName ?? null,
        series_id: item.SeriesId ?? null,
        season: item.ParentIndexNumber ?? null,
        season_id: item.SeasonId ?? null,
        episode: item.IndexNumber ?? null,
        year: item.ProductionYear ?? null,
        run_time_ticks: item.RunTimeTicks ?? null,
        // Kept so the Downloads view has them offline; refreshed from the
        // server at most every six hours after that.
        overview: item.Overview ?? null,
        image_tag: item.ImageTags?.Primary ?? null,
        series_image_tag: item.SeriesPrimaryImageTag ?? null,
        quality: q.label,
        // Seed watch state from the server so an already-watched episode
        // shows its ✓ / resume point immediately; kept fresh afterwards by
        // the Downloads view's online refresh.
        position_ticks: item.UserData?.PlaybackPositionTicks ?? 0,
        played: !!item.UserData?.Played,
      },
    },
  });
  // Intro and credits markers go with the download, so Skip works offline.
  // The server's times fit a transcode as they are: both start at zero.
  void api.keepMediaSegments(item.Id);
  toast(
    swapped
      ? `Download started: ${item.Name} (original file — smaller than a ${chosen.label} transcode)`
      : `Download started: ${item.Name} (${q.label})`,
    "ok"
  );
}

/** Outcome of a batch queue. `cancelled` is the disk-space dialog being turned
 *  down, which is neither "queued nothing" nor "everything was already there" —
 *  callers stay quiet rather than reporting one of those. */
export interface BatchResult {
  queued: number;
  skipped: number;
  cancelled?: boolean;
}

// ---------- Batch (season) downloads ----------
// The backend starts every download_start immediately with no queueing, so a
// whole season fired at once would open N concurrent connections and hammer the
// server's transcoder. We throttle here: at most `dlConcurrency` downloads run
// at a time, advancing when the backend emits a terminal state for one of them.

/**
 * Either a new download, built from a live Jellyfin item, or a retry of one
 * that already failed. A retry can't carry an item: the failed download is
 * replayed by the backend from the `request` it stored in meta.json, which is
 * the only thing that still knows the original URL and quality. Both kinds
 * share the queue so a bulk retry obeys the same concurrency limit — firing
 * twelve stalled downloads at once is what got them stalled.
 */
type RetryEntry = {
  kind: "retry";
  id: string;
  title: string;
  /** Not before this (ms since the epoch): a retry the app scheduled itself,
   *  waiting out its back-off. */
  retryAt?: number;
  /** Why it is back in the queue, for its row ("Paused", "stalled … — trying
   *  again"). */
  reason?: string;
  /** Someone pressed Retry: the backend starts its attempt count over. */
  manual?: boolean;
  /** Fetches a server transcode rather than the original file. */
  transcode?: boolean;
};

type QueueEntry =
  | { kind?: "new"; item: any; q: api.DownloadQuality; spaceChecked?: boolean }
  | RetryEntry;

/** Queue entries predating the retry kind have no discriminant; they're all
 *  new downloads, so absent `kind` reads as "new". */
function isRetry(e: QueueEntry): e is RetryEntry {
  return e.kind === "retry";
}

/** Whether an entry will make the server transcode. */
function isTranscodeEntry(e: QueueEntry): boolean {
  return isRetry(e) ? !!e.transcode : !api.effectiveDownloadQuality(e.item, e.q).original;
}

/** Whether a download's stored meta.json fetches a transcode. */
export function isTranscodeDownload(dl: any): boolean {
  const url: string = dl?.request?.url ?? "";
  if (url) return !url.split("?")[0]!.endsWith("/Download");
  return dl?.quality !== "Original quality";
}

function entryId(e: QueueEntry): string {
  return isRetry(e) ? e.id : e.item?.Id;
}

const dlQueue: QueueEntry[] = [];
const dlActive = new Set<string>();
/** Called when a running transfer reports its end: how a stop waits for the
 *  backend, whose cancel only raises a flag the transfer looks at. */
const endWaiters = new Map<string, () => void>();
/** The series of each running episode, so a show's Download menu can tell
 *  what of it is on its way without fetching every season first. */
const activeSeries = new Map<string, string>();
/** The running downloads that are server transcodes, for "one transcode at a
 *  time". */
const dlActiveTranscodes = new Set<string>();
let dlBridgeReady = false;
/** The connection is metered (GNetworkMonitor, via the backend). */
let dlMetered = false;
/** Wakes the pump when the soonest scheduled retry falls due. */
let retryWake = 0;

/** Paused from the Downloads page. Kept in config.json, so a pause holds
 *  across a restart; the backend reads it too, and doesn't resume interrupted
 *  transfers while it's set. */
export function isDownloadsPaused(): boolean {
  return api.getConfig()?.downloads_paused === true;
}

function unmeteredOnly(): boolean {
  return api.getConfig()?.downloads_unmetered_only === true;
}

function transcodeSerial(): boolean {
  return api.getConfig()?.downloads_transcode_serial === true;
}

const PAUSED_REASON = "Paused";
const METERED_REASON = "Waiting for an unmetered connection";

/** Why nothing new starts, or null when the queue is free to run. */
export function downloadHoldReason(): string | null {
  if (isDownloadsPaused()) return "Downloads are paused";
  if (unmeteredOnly() && dlMetered) return METERED_REASON;
  return null;
}

/**
 * Take the running transfers down without losing them: each stops keeping its
 * .part file and goes back to the front of the queue to carry on from it.
 * Used by Pause and by the connection turning metered.
 */
function setAsideRunning(reason: string): void {
  const running = [...dlActive];
  if (!running.length) return;
  const back: RetryEntry[] = [];
  for (const id of running) {
    void invoke("download_pause", { itemId: id }).catch(() => {});
    if (dlQueue.some((e) => entryId(e) === id)) continue;
    back.push({
      kind: "retry",
      id,
      title: activeTitles.get(id) ?? id,
      reason,
      transcode: dlActiveTranscodes.has(id),
    });
  }
  dlQueue.unshift(...back);
  notifyQueueChanged();
}

/** Titles of what is running, so an entry set aside can still be named. */
const activeTitles = new Map<string, string>();

/** Pause or resume every download. */
export async function setDownloadsPaused(paused: boolean): Promise<void> {
  ensureQueueBridge();
  if (paused === isDownloadsPaused()) return;
  await api.saveConfig({ downloads_paused: paused }).catch(() => {});
  invoke("ui_log", { msg: `downloads ${paused ? "paused" : "resumed"}` }).catch(() => {});
  if (paused) {
    setAsideRunning(PAUSED_REASON);
  } else {
    for (const e of dlQueue) {
      if (isRetry(e) && e.reason === PAUSED_REASON) {
        e.reason = undefined;
        e.retryAt = undefined;
      }
    }
    notifyQueueChanged();
    void pumpQueue();
  }
}

/** Whether conversions get one slot of their own ("one conversion at a time"). */
export function isTranscodeSerial(): boolean {
  return transcodeSerial();
}

/** Turn "one conversion at a time" on or off, and let the queue act on it. */
export async function setTranscodeSerial(on: boolean): Promise<void> {
  ensureQueueBridge();
  await api.saveConfig({ downloads_transcode_serial: on });
  void pumpQueue();
}

/** A download setting changed in Settings: re-apply the holds. */
export function downloadPrefsChanged(): void {
  ensureQueueBridge();
  applyMeteredHold();
  void invoke("downloads_sync_keep_awake").catch(() => {});
  void pumpQueue();
}

function applyMeteredHold(): void {
  if (unmeteredOnly() && dlMetered) {
    setAsideRunning(METERED_REASON);
    return;
  }
  let changed = false;
  for (const e of dlQueue) {
    if (isRetry(e) && e.reason === METERED_REASON) {
      e.reason = undefined;
      e.retryAt = undefined;
      changed = true;
    }
  }
  if (changed) notifyQueueChanged();
  void pumpQueue();
}

// The queue is persisted so closing the app mid-season doesn't silently drop
// the episodes that hadn't started yet (the backend only resumes the one
// download that was actually mid-transfer).
const DL_QUEUE_KEY = "aquarium-dl-queue";
const DL_CONCURRENCY_KEY = "aquarium-dl-concurrency";

export const MAX_DOWNLOAD_CONCURRENCY = 6;

/** How many queued downloads may run at once (user setting, persisted). */
let dlConcurrency = ((): number => {
  const n = parseInt(localStorage.getItem(DL_CONCURRENCY_KEY) ?? "", 10);
  return n >= 1 && n <= MAX_DOWNLOAD_CONCURRENCY ? n : 1;
})();

export function getDownloadConcurrency(): number {
  return dlConcurrency;
}

/** Change the parallel-download limit. Raising it starts more right away;
 *  lowering it only takes effect as running downloads finish. */
export function setDownloadConcurrency(n: number): void {
  dlConcurrency = Math.max(1, Math.min(MAX_DOWNLOAD_CONCURRENCY, Math.floor(n)));
  try {
    localStorage.setItem(DL_CONCURRENCY_KEY, String(dlConcurrency));
  } catch {
    // Quota exceeded — the setting just won't survive a restart.
  }
  void pumpQueue();
}

function saveQueue(): void {
  try {
    localStorage.setItem(DL_QUEUE_KEY, JSON.stringify(dlQueue));
  } catch {
    // Quota exceeded — the queue just won't survive a restart.
  }
}

/** A season download waiting its turn (the backend runs one at a time). */
export interface PendingDownload {
  id: string;
  title: string;
  series: string | null;
  season: number | null;
  episode: number | null;
  quality: string;
  /** A re-run of a failed download rather than a first attempt. Its quality
   *  and episode numbering live in the stored meta, not here. */
  retry?: boolean;
  /** Why it's waiting, when that's more than its turn. */
  reason?: string;
  /** A scheduled retry's due time (ms since the epoch). */
  retryAt?: number;
  /** Will make the server transcode. */
  transcode: boolean;
}

/**
 * The batch queue lives only in this module's memory, so `downloads_list`
 * (which reads on-disk meta) can't see items still waiting to start. The
 * Downloads view calls this to render the full queue, and listens for
 * `aquarium-download-queue` to refresh when it changes.
 */
export function getQueuedDownloads(): PendingDownload[] {
  return dlQueue.map((e) =>
    isRetry(e)
      ? {
          id: e.id,
          title: e.title,
          series: null,
          season: null,
          episode: null,
          quality: "retrying",
          retry: true,
          reason: e.reason,
          retryAt: e.retryAt,
          transcode: !!e.transcode,
        }
      : {
          id: e.item.Id,
          title: e.item.Name ?? itemTitle(e.item),
          series: e.item.SeriesName ?? null,
          season: e.item.ParentIndexNumber ?? null,
          episode: e.item.IndexNumber ?? null,
          quality: e.q.label,
          transcode: isTranscodeEntry(e),
        }
  );
}

/** Whether an item is downloading or waiting to: what the Download menus
 *  ask before offering Stop Downloading and starting over. */
export function isDownloadArriving(id: string): boolean {
  return dlActive.has(id) || dlQueue.some((e) => entryId(e) === id);
}

/** The episodes of a series downloading or waiting to. */
export function arrivingInSeries(seriesId: string): string[] {
  const ids = new Set<string>();
  for (const e of dlQueue) if (!isRetry(e) && e.item?.SeriesId === seriesId) ids.add(e.item.Id);
  for (const [id, series] of activeSeries) if (series === seriesId && dlActive.has(id)) ids.add(id);
  return [...ids];
}

/**
 * Stop Downloading: everything of `ids` that is waiting or running goes, and
 * what it had fetched with it. A waiting entry that had already started once
 * (a retry, a pause) has a folder on disk, which is deleted; a running one is
 * cancelled and waited for — the backend removes its folder itself, and until
 * it says it has, a new transfer of the same item would share the folder.
 * Returns how many were stopped.
 */
export async function stopDownloads(ids: string[]): Promise<number> {
  const wanted = new Set(ids);
  const waiting = dlQueue.filter((e) => wanted.has(entryId(e)));
  const running = ids.filter((id) => dlActive.has(id));
  // The waiting ones first: a running one ending sets the pump going, and it
  // would start the next of these only for it to be stopped too.
  if (waiting.length) {
    for (let i = dlQueue.length - 1; i >= 0; i--) {
      if (wanted.has(entryId(dlQueue[i]!))) dlQueue.splice(i, 1);
    }
    notifyQueueChanged();
  }
  for (const e of waiting) {
    if (isRetry(e)) await invoke("download_delete", { itemId: e.id }).catch(() => {});
  }
  await Promise.all(running.map((id) => cancelAndWait(id)));
  return new Set([...waiting.map(entryId), ...running]).size;
}

function cancelAndWait(id: string, timeoutMs = 15000): Promise<void> {
  return new Promise((resolve) => {
    const done = () => {
      clearTimeout(timer);
      endWaiters.delete(id);
      resolve();
    };
    const timer = setTimeout(done, timeoutMs);
    endWaiters.set(id, done);
    invoke("download_cancel", { itemId: id }).catch(done);
  });
}

/**
 * Download again at another quality, for items some of which are on their way:
 * those are stopped and queued afresh at `q`, the others not yet asked for are
 * queued at it, and downloaded ones are left. The disk-space check runs first,
 * on everything that will come down, so turning it down stops nothing.
 */
export async function redownload(
  items: any[],
  q: api.DownloadQuality
): Promise<BatchResult & { restarted: number }> {
  if (isBrowseWindow()) return callMain("redownload", items, q);
  ensureQueueBridge();
  const existing = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
  const done = new Set(existing.filter((d: any) => d.status === "complete").map((d: any) => d.item_id));
  const wanted = items.filter((i) => !done.has(i.Id));
  const arriving = wanted.filter((i) => isDownloadArriving(i.Id));
  if (!wanted.length) return { queued: 0, skipped: items.length, restarted: 0 };
  const label =
    wanted.length === 1 ? itemTitle(wanted[0]) : `${wanted.length} episode${wanted.length === 1 ? "" : "s"}`;
  const chosen = await resolveSpace(wanted, q, label);
  if (!chosen) return { queued: 0, skipped: 0, restarted: 0, cancelled: true };
  await stopDownloads(arriving.map((i) => i.Id));
  // A record left by a failure or a pause outside the queue is no reason to
  // skip an item asked for again.
  const leftOver = new Set(existing.filter((d: any) => d.status !== "complete").map((d: any) => d.item_id));
  for (const i of wanted) {
    if (leftOver.has(i.Id)) await invoke("download_delete", { itemId: i.Id }).catch(() => {});
  }
  for (const i of wanted) {
    if (!isDownloadArriving(i.Id)) dlQueue.push({ item: i, q: chosen, spaceChecked: true });
  }
  notifyQueueChanged();
  void pumpQueue();
  return { queued: wanted.length - arriving.length, skipped: items.length - wanted.length, restarted: arriving.length };
}

/** What a Download menu says over its qualities when choosing one starts
 *  something over. */
export function redownloadWarning(episodes?: number): string {
  if (episodes === undefined) return "Choosing a quality stops the current download and downloads it again";
  return episodes === 1
    ? "Choosing a quality stops the episode downloading now and downloads it again"
    : `Choosing a quality stops the ${episodes} episodes downloading now and downloads them again`;
}

/** Remove a not-yet-started item from the batch queue. */
export function cancelQueuedDownload(id: string): void {
  const i = dlQueue.findIndex((e) => entryId(e) === id);
  if (i >= 0) {
    dlQueue.splice(i, 1);
    notifyQueueChanged();
  }
}

/**
 * Put retries at the *front* of the queue, and return the ids actually queued.
 *
 * Front rather than back because a retry is something the user already asked
 * for and watched fail — making it wait behind an untouched season is the
 * wrong order. But it does wait: `pumpQueue` is still the only thing that
 * starts a download, so the concurrency limit applies to retries exactly like
 * anything else. Retrying three stalled episodes with the limit set to 1 runs
 * them one at a time.
 *
 * Anything already running or already queued is skipped, so a double-click
 * can't queue the same download twice.
 */
function queueRetriesFirst(
  entries: { item_id: string; title?: string; transcode?: boolean }[]
): string[] {
  const fresh: QueueEntry[] = [];
  const queued: string[] = [];
  for (const d of entries) {
    if (!d?.item_id) continue;
    if (dlActive.has(d.item_id) || dlQueue.some((e) => entryId(e) === d.item_id)) continue;
    if (fresh.some((e) => entryId(e) === d.item_id)) continue;
    fresh.push({
      kind: "retry",
      id: d.item_id,
      title: d.title ?? d.item_id,
      manual: true,
      transcode: d.transcode,
    });
    queued.push(d.item_id);
  }
  if (fresh.length) {
    // Spliced in as one block so a bulk retry keeps the order it was listed in
    // rather than coming out reversed.
    dlQueue.unshift(...fresh);
    notifyQueueChanged();
    void pumpQueue();
  }
  return queued;
}

/**
 * Queue a retry for a single failed download. Returns false if it was already
 * running or already waiting.
 *
 * This used to call `download_retry` directly from the Downloads view, which
 * started the transfer there and then and ignored the concurrency limit
 * entirely — clicking Retry on three failed episodes with the limit set to 1
 * opened three connections, which is generally what had stalled them in the
 * first place.
 */
export function retryDownload(itemId: string, title?: string, transcode?: boolean): boolean {
  ensureQueueBridge();
  // A retry already waiting out its back-off: pressing Retry means now.
  const waiting = dlQueue.find((e) => entryId(e) === itemId);
  if (waiting && isRetry(waiting) && waiting.retryAt) {
    waiting.retryAt = undefined;
    waiting.manual = true;
    notifyQueueChanged();
    void pumpQueue();
    return true;
  }
  return queueRetriesFirst([{ item_id: itemId, title, transcode }]).length > 0;
}

/**
 * Queue a retry for every download that stopped with an error.
 *
 * A download that stalls for STALL_TIMEOUT (90s) gives up and lands in the
 * Failed group, so a network drop mid-season leaves a row of them that would
 * otherwise need clicking one at a time. These go through the same queue as
 * everything else: retrying a dozen at once would open a dozen connections and
 * strand them exactly as before. Returns how many were queued.
 */
export function retryFailedDownloads(
  failed: { item_id: string; title?: string; transcode?: boolean }[]
): number {
  ensureQueueBridge();
  return queueRetriesFirst(failed).length;
}

/** Drop every not-yet-started item. Returns how many were removed. Running
 *  downloads are the backend's business — the caller cancels those. */
export function clearDownloadQueue(): number {
  const n = dlQueue.length;
  dlQueue.length = 0;
  dlActive.clear();
  dlActiveTranscodes.clear();
  notifyQueueChanged();
  return n;
}

function notifyQueueChanged(): void {
  saveQueue();
  document.dispatchEvent(new CustomEvent("aquarium-download-queue"));
}

function ensureQueueBridge(): void {
  if (dlBridgeReady) return;
  dlBridgeReady = true;
  listen("download-progress", (ev) => {
    const p = ev.payload as any;
    const terminal = ["complete", "error", "canceled", "paused"].includes(p.state);
    if (!terminal) return;
    const wasOurs = dlActive.delete(p.item_id);
    activeSeries.delete(p.item_id);
    endWaiters.get(p.item_id)?.();
    const transcode = dlActiveTranscodes.delete(p.item_id);
    const title = activeTitles.get(p.item_id);
    activeTitles.delete(p.item_id);
    // The backend's word on a failure includes whether to go again, and
    // when: a dropped link or a stall waits a few seconds and is put back,
    // climbing to five minutes, five times; a short copy is fetched again at
    // once. Anything it gives up on stays in Failed with a Retry button.
    if (p.state === "error" && typeof p.retry_in === "number") {
      scheduleAutomaticRetry(p.item_id, title ?? p.item_id, p.message, p.retry_in, transcode);
    }
    if (wasOurs || p.state === "error") void pumpQueue();
  });
  // A queue restored while offline waits here until the server is back.
  document.addEventListener("aquarium-connectivity", (ev) => {
    if (!(ev as CustomEvent).detail?.offline) void pumpQueue();
  });
  void invoke<boolean>("network_metered")
    .then((m) => {
      dlMetered = !!m;
      applyMeteredHold();
    })
    .catch(() => {});
  listen("network-metered", (ev) => {
    dlMetered = !!ev.payload;
    applyMeteredHold();
  });
}

/** Put a failed download back at the front of the queue after a wait — the
 *  app's own retry, as against the one behind the Retry button. */
function scheduleAutomaticRetry(
  id: string,
  title: string,
  reason: string,
  delaySeconds: number,
  transcode: boolean
): void {
  if (dlActive.has(id) || dlQueue.some((e) => entryId(e) === id)) return;
  dlQueue.unshift({
    kind: "retry",
    id,
    title,
    reason,
    retryAt: Date.now() + delaySeconds * 1000,
    transcode,
  });
  invoke("ui_log", { msg: `download ${id}: retry in ${delaySeconds}s (${reason})` }).catch(() => {});
  notifyQueueChanged();
}

/** Sleep until the soonest scheduled retry falls due, then pump. */
function armRetryWake(): void {
  clearTimeout(retryWake);
  const now = Date.now();
  const due = dlQueue
    .map((e) => (isRetry(e) ? e.retryAt ?? 0 : 0))
    .filter((t) => t > now);
  if (!due.length) return;
  retryWake = window.setTimeout(() => void pumpQueue(), Math.min(...due) - now + 50);
}

/**
 * The next entry allowed to start now, or -1: the first one that is due (a
 * retry waiting out its back-off isn't) and has room. Normally every download
 * shares the parallel limit. With "one conversion at a time" on, conversions
 * get a single slot of their own and the limit counts originals only, so an
 * original never waits behind a conversion and two conversions never run.
 */
function nextStartable(): number {
  const now = Date.now();
  const serial = transcodeSerial();
  const transcodeRoom = serial ? dlActiveTranscodes.size === 0 : dlActive.size < dlConcurrency;
  const originalRoom = serial
    ? dlActive.size - dlActiveTranscodes.size < dlConcurrency
    : dlActive.size < dlConcurrency;
  return dlQueue.findIndex((e) => {
    if (dlActive.has(entryId(e))) return false;
    if (isRetry(e) && e.retryAt && e.retryAt > now) return false;
    return isTranscodeEntry(e) ? transcodeRoom : originalRoom;
  });
}

/** Whether a waiting entry is held back only by another transcode running. */
export function isWaitingForTranscode(p: PendingDownload): boolean {
  return transcodeSerial() && p.transcode && dlActiveTranscodes.size > 0;
}

async function pumpQueue(): Promise<void> {
  // Download URLs are built against the live session; offline they'd all just
  // error out one after another and drain the queue. The connectivity listener
  // in ensureQueueBridge re-pumps when the server comes back.
  armRetryWake();
  if (api.isOffline() || downloadHoldReason()) return;
  for (;;) {
    const at = nextStartable();
    if (at < 0) return;
    const next = dlQueue.splice(at, 1)[0]!;
    const id = entryId(next);
    dlActive.add(id);
    activeTitles.set(id, isRetry(next) ? next.title : itemTitle(next.item));
    if (!isRetry(next) && next.item?.SeriesId) activeSeries.set(id, next.item.SeriesId);
    if (isTranscodeEntry(next)) dlActiveTranscodes.add(id);
    try {
      if (isRetry(next)) {
        // The backend rebuilds the request from meta.json and resumes from the
        // .part file a stalled or paused run left behind.
        await invoke("download_retry", { itemId: next.id, manual: !!next.manual });
      } else {
        await beginDownload(next.item, next.q, next.spaceChecked);
      }
    } catch (e) {
      // Couldn't start (e.g. already in progress) — skip and continue, but say
      // so: silently dropping an episode looks exactly like a stalled queue.
      dlActive.delete(id);
      dlActiveTranscodes.delete(id);
      activeTitles.delete(id);
      toast(`Couldn't start ${isRetry(next) ? next.title : itemTitle(next.item)}: ${e}`, "error");
    }
    // Notify only once the backend has written meta.json. Any earlier and the
    // Downloads view re-reads `downloads_list` before this item exists on
    // disk — it has already been shifted off dlQueue, so it renders in neither
    // "Up next" nor "Downloading", and the progress ticks that follow only
    // patch a bar that was never drawn. The queue then looks dead until the
    // next terminal event, minutes later.
    notifyQueueChanged();
  }
}

/**
 * Queue a batch of items (a season's episodes) to download one at a time.
 * Skips anything already downloaded or already queued. Returns how many were
 * newly queued vs. skipped so the caller can report it.
 */
export async function downloadSeason(
  episodes: any[],
  q: api.DownloadQuality
): Promise<BatchResult> {
  if (isBrowseWindow()) return callMain("downloadSeason", episodes, q);
  ensureQueueBridge();
  const existing = await invoke<any[]>("downloads_list").catch(() => []);
  const existingIds = new Set(existing.map((d: any) => d.item_id));
  const fresh: any[] = [];
  let skipped = 0;
  for (const ep of episodes) {
    const dup =
      existingIds.has(ep.Id) ||
      dlActive.has(ep.Id) ||
      dlQueue.some((e) => entryId(e) === ep.Id);
    if (dup) skipped++;
    else fresh.push(ep);
  }

  // Sized against what will actually be queued, not what was asked for — half
  // an already-downloaded season shouldn't count towards the total.
  if (fresh.length) {
    const chosen = await resolveSpace(
      fresh,
      q,
      `${fresh.length} episode${fresh.length === 1 ? "" : "s"}`
    );
    if (!chosen) return { queued: 0, skipped, cancelled: true };
    q = chosen;
  }

  for (const ep of fresh) dlQueue.push({ item: ep, q });
  const queued = fresh.length;
  if (queued) notifyQueueChanged();
  void pumpQueue();
  return { queued, skipped };
}

/**
 * Queue every episode of a series. Seasons are fetched here unless the caller
 * already has them (the series page does). Returns the queue counts plus how
 * many seasons were walked, for the confirmation toast.
 */
export async function downloadSeries(
  seriesId: string,
  q: api.DownloadQuality,
  knownSeasons?: any[]
): Promise<BatchResult & { seasons: number }> {
  const seasons = knownSeasons ?? (await api.getSeasons(seriesId));
  const all: any[] = [];
  for (const season of seasons) {
    const eps = await api.getEpisodes(seriesId, season.Id).catch(() => []);
    all.push(...eps);
  }
  if (!all.length) throw new Error("No episodes found for this series");
  const res = await downloadSeason(all, q);
  return { ...res, seasons: seasons.length };
}

/**
 * Bring back the batch queue saved by a previous run. Called once at boot
 * (after the session is loaded): items that finished in the meantime are
 * dropped, and if the backend is already resuming an interrupted download we
 * wait for it instead of starting a second concurrent transfer.
 */
export async function restoreDownloadQueue(): Promise<void> {
  if (!api.getSession()) return;
  let saved: QueueEntry[] = [];
  try {
    saved = JSON.parse(localStorage.getItem(DL_QUEUE_KEY) ?? "[]");
  } catch {
    // Corrupted entry — drop it.
  }
  // Carried on with even when nothing was saved: the bridge is what puts a
  // failed transfer back in line, and what the backend resumed at launch has
  // to be adopted for that.
  if (!Array.isArray(saved)) saved = [];
  ensureQueueBridge();

  const existing = await invoke<any[]>("downloads_list").catch(() => []);
  const done = new Set(
    existing.filter((d: any) => d.status === "complete").map((d: any) => d.item_id)
  );
  for (const e of saved) {
    const id = e && entryId(e);
    if (id && !done.has(id) && !dlQueue.some((x) => entryId(x) === id)) {
      dlQueue.push(e);
    }
  }
  notifyQueueChanged();

  // resume_interrupted (backend) restarts whatever was mid-transfer at the
  // last exit. Adopt those as our active downloads so the bridge advances the
  // queue when they finish; only pump directly when nothing is running.
  const active = existing.filter((d: any) => d.status === "downloading");
  if (!active.length) {
    void pumpQueue();
    return;
  }
  for (const d of active) {
    dlActive.add(d.item_id);
    activeTitles.set(d.item_id, d.title ?? d.name ?? d.item_id);
    if (isTranscodeDownload(d)) dlActiveTranscodes.add(d.item_id);
  }
  // The backend resumed these before the holds were known here (a metered
  // connection is only checked from this side).
  const held = downloadHoldReason();
  if (held) setAsideRunning(held === METERED_REASON ? METERED_REASON : PAUSED_REASON);
  // A terminal event could slip past before our listener was registered,
  // which would stall the queue for good — recheck once shortly after.
  window.setTimeout(async () => {
    const now = await invoke<any[]>("downloads_list").catch(() => null);
    if (!now) return;
    let freed = false;
    for (const d of active) {
      if (!dlActive.has(d.item_id)) continue;
      if (!now.some((x: any) => x.item_id === d.item_id && x.status === "downloading")) {
        dlActive.delete(d.item_id);
        freed = true;
      }
    }
    if (freed) void pumpQueue();
  }, 5000);
}

// ---------- In-player menus (uosc bridge) ----------

export interface QualityChoice {
  label: string;
  maxBitrate?: number;
  /** The word the bar's signal meter shows ("1080p", "Original"). */
  short: string;
}

/**
 * The transcode ladder, best-first.
 *
 * Every rung is a *total* stream cap — Jellyfin fits video, audio and container
 * inside it — sized for the h264 the transcoding profile asks for at the point
 * where a careful viewer stops being able to fault it: roughly 2 Mbps of video
 * at 480p rising to 32 at 4K, plus audio. Going higher on h264 buys nothing
 * visible, which is why the old 20 Mbps 1080p rung is gone; the headroom now
 * pays for the 4K and 1440p rungs that weren't there at all.
 *
 * Jellyfin picks the resolution itself from the cap, so the resolution in each
 * label is a description of what comes back rather than something we ask for.
 * Rungs are spaced about 2x apart because the adaptive policy steps one at a
 * time — closer together and a struggling connection takes all evening to
 * reach a bitrate it can actually hold.
 */
export const QUALITY_CHOICES: QualityChoice[] = [
  { label: "Direct Play (original)", short: "Original" },
  { label: "35 Mbps · 4K", maxBitrate: 35_000_000, short: "4K" },
  { label: "18 Mbps · 1440p", maxBitrate: 18_000_000, short: "1440p" },
  { label: "10 Mbps · 1080p", maxBitrate: 10_000_000, short: "1080p" },
  { label: "5 Mbps · 720p", maxBitrate: 5_000_000, short: "720p" },
  { label: "2.5 Mbps · 480p", maxBitrate: 2_500_000, short: "480p" },
];

/** Quality of the current stream, for menus. Null when nothing is playing. */
export function getQualityState(): {
  current?: number;
  isLocal: boolean;
  live: boolean;
  /** What the source file itself is encoded at, when the server reports one.
   *  Direct Play sends this over the network uncapped — the adaptive policy
   *  uses it so a step down from Direct Play never lands on a transcode rung
   *  whose cap is no lighter than the original already was. */
  sourceBitrate?: number;
  /** The quality the item was downloaded at ("720p · 4.5 Mbps"), when there
   *  is a finished download of it — playing now or not. */
  download?: string;
} | null {
  if (!nowPlaying) return null;
  const bitrate = nowPlaying.serverItem?.MediaSources?.[0]?.Bitrate;
  const dl = nowPlaying.download;
  return {
    current: nowPlaying.isLocal ? undefined : nowPlaying.opts.maxBitrate,
    isLocal: nowPlaying.isLocal,
    live: !!nowPlaying.opts.live,
    sourceBitrate: typeof bitrate === "number" && bitrate > 0 ? bitrate : undefined,
    download: dl ? String(dl.quality ?? "Original quality") : undefined,
  };
}

/** Label for the quality menus' row that plays the downloaded file. */
export function downloadedLabel(quality: string): string {
  return `Downloaded · ${quality}`;
}

/**
 * Restart what's playing as a stream at a new bitrate, keeping the position.
 * From a downloaded file this is how streaming starts: the file's server item
 * is fetched if playback didn't begin from one.
 */
export async function switchQuality(maxBitrate?: number, meta: StartMeta = {}): Promise<void> {
  const np = nowPlaying;
  const pos = lastPosition;
  invoke("ui_log", { msg: `quality-switch maxBitrate=${maxBitrate} np=${!!np} local=${np?.isLocal} lastPosition=${pos}` }).catch(() => {});
  if (!np) return;
  if (np.isLocal) {
    const item = np.serverItem ?? (await api.getItem(np.item.item_id));
    // Something else started while the item was being fetched.
    if (nowPlaying !== np) return;
    await playItem(item, { maxBitrate, startSeconds: pos }, { ...meta, stream: true, continuation: true });
    return;
  }
  await playItem(
    np.item,
    {
      ...np.opts,
      maxBitrate,
      startSeconds: np.opts.live ? undefined : pos,
      audio: playingAudio(np),
    },
    { ...meta, stream: true, continuation: true }
  );
}

/**
 * The audio track mpv is playing, as the server numbers it, so a transcode
 * asked for from here keeps it rather than the file's default. Read off a
 * direct stream, where mpv has every track (mpv's `ff-index` is the file's
 * stream index, which is the server's `Index`, checked against the source's
 * own stream list); a transcode holds only the track it was asked for, so on
 * one the earlier choice stands.
 */
function playingAudio(np: NonNullable<typeof nowPlaying>): StreamOptions["audio"] {
  const src = np.source;
  if (src?.playMethod !== "DirectStream") return np.opts.audio;
  const t = lastTracks.find((t) => t?.type === "audio" && t.selected && !t.external);
  const index = t?.["ff-index"];
  if (typeof index !== "number" || !src.mediaSourceId) return undefined;
  const stream = (src.mediaSource?.MediaStreams ?? []).find((st: any) => st?.Index === index);
  if (stream?.Type !== "Audio") return undefined;
  if (t.lang && stream.Language && t.lang !== stream.Language) return undefined;
  return { mediaSourceId: src.mediaSourceId, index };
}

/**
 * Go from streaming back to the item's downloaded file, keeping the position.
 * False when there's no finished download to go to (it may have been deleted
 * since the stream started).
 */
export async function switchToDownload(meta: StartMeta = {}): Promise<boolean> {
  const np = nowPlaying;
  const pos = lastPosition;
  if (!np || np.isLocal || np.opts.live || !np.download) return false;
  const dl = await findDownload(np.item.Id);
  if (nowPlaying !== np) return false;
  if (!dl) {
    np.download = null;
    return false;
  }
  invoke("ui_log", { msg: `quality-switch to download ${dl.item_id} lastPosition=${pos}` }).catch(() => {});
  await playLocal(dl, {
    continuation: true,
    inherited: meta.inherited,
    serverItem: np.item,
    startSeconds: pos,
  });
  return true;
}

// ---------- Adaptive quality (preference) ----------
// The policy itself lives in adaptive.ts; the setting lives here so that both
// the in-player menu and the Settings page can read it without either of them
// importing the policy.

const ADAPTIVE_KEY = "aquarium.adaptive";

/**
 * Is a stream's opening quality chosen by timing a short download first
 * (`pickStartingBitrate`)? On unless turned off in Settings; off, a stream
 * opens at the original and adaptive quality steps it down if it has to.
 */
export function speedCheckEnabled(): boolean {
  return api.getConfig()?.speed_check !== false;
}

/**
 * May the player change transcode quality by itself when a stream stops
 * keeping up? On unless turned off: the thing it reacts to — a picture that
 * stops every few seconds to buffer — is worse than the switch it makes.
 */
export function isAdaptiveEnabled(): boolean {
  return localStorage.getItem(ADAPTIVE_KEY) !== "off";
}

export function setAdaptiveEnabled(on: boolean): void {
  try {
    localStorage.setItem(ADAPTIVE_KEY, on ? "on" : "off");
  } catch {
    // Quota exceeded — the setting just won't survive a restart.
  }
  document.dispatchEvent(new CustomEvent("aquarium-adaptive-changed"));
}

/**
 * The rung every stream opens at while Quality isn't Auto; undefined is
 * Direct, the original file. The Apple app's `defaultBitrate`.
 */
export function defaultBitrate(): number | undefined {
  const v = Number(api.getConfig()?.default_bitrate);
  return QUALITY_CHOICES.some((q) => q.maxBitrate === v) ? v : undefined;
}

/**
 * Hold every stream on one rung (undefined for Direct) until another is
 * picked: what choosing a rung means, in Settings and in the player's
 * Quality card alike. Auto is `setAdaptiveEnabled(true)`.
 */
export function holdQuality(maxBitrate: number | undefined): void {
  setAdaptiveEnabled(false);
  void api.saveConfig({ default_bitrate: maxBitrate ?? null }).catch(() => {});
}

function mpvCommand(cmd: any[]): Promise<void> {
  return invoke("player_mpv_command", { cmd });
}

function openUoscMenu(menu: any): Promise<void> {
  return mpvCommand(["script-message-to", "uosc", "open-menu", JSON.stringify(menu)]);
}

export async function showQualityMenu(): Promise<void> {
  const q = getQualityState();
  if (!q || q.live) {
    return openUoscMenu({
      title: "Quality",
      items: [{ title: "Nothing to change", value: "ignore", muted: true }],
    });
  }
  const current = q.current;
  const auto = isAdaptiveEnabled();
  await openUoscMenu({
    title: "Quality",
    items: [
      {
        title: `Adapt to the connection: ${auto ? "on" : "off"}`,
        hint: auto ? "drops a rung when the stream stalls" : "stays where you put it",
        value: "script-message aquarium-adaptive toggle",
      },
      ...(q.download
        ? [{
            title: downloadedLabel(q.download),
            hint: "plays from disk",
            active: q.isLocal,
            value: "script-message aquarium-quality download",
          }]
        : []),
      ...QUALITY_CHOICES.map((c) => ({
        title: c.label,
        active: !q.isLocal && c.maxBitrate === current,
        value: `script-message aquarium-quality ${c.maxBitrate ?? "direct"}`,
      })),
    ],
  });
}

/**
 * The season the playing episode belongs to, for the player's Up Next panel:
 * the server item behind what's playing (a download has one too) and every
 * episode of its season, fetched once and kept across quality switches and
 * hops within the series (see `nowPlaying.queue`). Null when what's playing
 * isn't an episode of anything.
 */
export async function getEpisodeQueue(): Promise<{ current: any; episodes: any[] } | null> {
  const np = nowPlaying;
  const cur = np?.serverItem;
  if (!np || !cur || cur.Type !== "Episode" || !cur.SeriesId) return null;
  if (!np.queue) {
    try {
      np.queue = await api.getEpisodes(cur.SeriesId, cur.SeasonId);
    } catch {
      np.queue = [];
    }
  }
  return { current: cur, episodes: np.queue ?? [] };
}

/** Start an episode picked from the Up Next panel. A continuation of what's
 *  playing, so fullscreen and the chosen bitrate carry over. */
export async function playQueuedEpisode(id: string): Promise<boolean> {
  const np = nowPlaying;
  const ep = np?.queue?.find((e: any) => e.Id === id);
  if (!np || !ep) return false;
  await playItem(
    ep,
    { resume: true, maxBitrate: np.isLocal ? undefined : np.opts.maxBitrate },
    { inherited: !np.isLocal, continuation: true }
  );
  return true;
}

export async function showEpisodeMenu(): Promise<void> {
  const queue = await getEpisodeQueue();
  if (!queue) {
    return openUoscMenu({
      title: "Up next",
      items: [{ title: "Not playing an episode", value: "ignore", muted: true }],
    });
  }
  const cur = queue.current;
  const pad = (n: any) => String(n ?? 0).padStart(2, "0");
  await openUoscMenu({
    title: `${cur.SeriesName ?? "Episodes"} — ${cur.SeasonName ?? "Season"}`,
    items: queue.episodes.map((ep: any) => ({
      title: `${ep.IndexNumber != null ? ep.IndexNumber + ". " : ""}${ep.Name}`,
      hint: `S${pad(ep.ParentIndexNumber)}E${pad(ep.IndexNumber)}${ep.UserData?.Played ? " ✓" : ""}`,
      active: ep.Id === cur.Id,
      value: `script-message aquarium-episode ${ep.Id}`,
    })),
  });
}

async function handlePlayerMessage(args: any[]): Promise<void> {
  const [name, arg] = args;
  switch (name) {
    case "aquarium-menu":
      if (arg === "quality") await showQualityMenu();
      else if (arg === "episodes") await showEpisodeMenu();
      break;
    case "aquarium-quality":
      if (arg === "download") {
        if (nowPlaying?.isLocal) break;
        if (!(await switchToDownload())) toast("The download isn't there anymore", "error");
      } else {
        const rung = arg === "direct" ? undefined : parseInt(arg, 10);
        // With Auto off the rung picked is the one kept for the next title.
        if (!isAdaptiveEnabled()) holdQuality(rung);
        await switchQuality(rung);
      }
      break;
    case "aquarium-adaptive": {
      const on = !isAdaptiveEnabled();
      setAdaptiveEnabled(on);
      toast(
        on
          ? "Quality will adapt when the connection can't keep up"
          : "Quality stays where you set it",
        "ok"
      );
      break;
    }
    case "aquarium-episode":
      await playQueuedEpisode(arg);
      break;
    case "aquarium-fullscreen":
      document.dispatchEvent(new CustomEvent("aquarium-fullscreen-toggle"));
      break;
    case "aquarium-fullscreen-exit":
      // ESC pressed inside mpv (it can hold keyboard focus after a
      // WM-level fullscreen) — exit fullscreen but never enter it.
      document.dispatchEvent(new CustomEvent("aquarium-fullscreen-exit"));
      break;
    case "aquarium-key":
    case "aquarium-gesture":
    case "aquarium-context":
      // Pointer, touch and keys over the picture: the player bar (main.ts)
      // owns what they do.
      document.dispatchEvent(new CustomEvent("aquarium-player-input", { detail: { name, arg, rest: args.slice(2) } }));
      break;
    case "aquarium-queue-play":
      await playQueued(arg);
      break;
    case "aquarium-chapter":
      await playerCtl.seek(parseFloat(arg), true);
      break;
    case "aquarium-stream-audio":
      await switchStreamAudio(parseInt(arg, 10));
      break;
    case "aquarium-ctl":
      document.dispatchEvent(new CustomEvent("aquarium-player-input", { detail: { name: "aquarium-ctl", arg } }));
      break;
    case "aquarium-play-local": {
      // Diagnostic hook (see AQUARIUM_TEST_PLAY in lib.rs): starts a
      // downloaded item through the real frontend path — unlike TEST_PLAY it
      // sets nowPlaying, so quality/episode menus and autoplay are exercised.
      const items = await invoke<any[]>("downloads_list").catch(() => []);
      const dl = items.find((d: any) => d.item_id === arg);
      if (dl?.path) await playLocal(dl);
      break;
    }
  }
}

// ---------- Coming back from a long pause ----------
// The backend keeps reporting progress every ten seconds while paused, which
// is what keeps the server's encode alive — but only while the machine is
// awake. Jellyfin stops an encode about a minute after its last report, so a
// laptop that slept on a paused transcode wakes to an encode that is gone,
// and mpv resuming finds the segments missing. Play then reopens the stream
// at the paused position instead, as it does after any very long pause.

/** The longest pause resumed in place; past it the stream is reopened. */
export const LONGEST_PLAIN_RESUME = 10 * 60_000;
/** A gap this long between heartbeats is the machine having slept: longer
 *  than the encode survives without a report. */
export const SLEEP_GAP = 45_000;
const HEARTBEAT = 5_000;

let pausedSince = 0;
let lastBeat = Date.now();
let sleptAt = 0;

/** Whether play after a pause should reopen the stream rather than let mpv
 *  carry on: after a pause of ten minutes or more, or one the machine slept
 *  through. */
export function shouldReopenAfterPause(pausedMs: number, slept: boolean): boolean {
  return slept || pausedMs >= LONGEST_PLAIN_RESUME;
}

function heartbeat(): void {
  const t = Date.now();
  if (t - lastBeat > SLEEP_GAP) sleptAt = t;
  lastBeat = t;
}

function notePause(st: any): void {
  const t = Date.now();
  if (!st.active) {
    pausedSince = 0;
    return;
  }
  if (st.paused) {
    if (!pausedSince) pausedSince = t;
    return;
  }
  if (!pausedSince) return;
  const since = pausedSince;
  pausedSince = 0;
  const np = nowPlaying;
  if (!np || np.isLocal || np.opts.live) return;
  const slept = sleptAt >= since;
  if (!shouldReopenAfterPause(t - since, slept)) return;
  invoke("ui_log", { msg: `resume after ${Math.round((t - since) / 1000)} s paused${slept ? " (slept)" : ""}: reopening at ${lastPosition}` }).catch(() => {});
  void switchQuality(np.opts.maxBitrate, { inherited: true, quiet: true });
}

/** Wire up player events; called once at boot. */
export async function registerPlayerBridge(): Promise<void> {
  setInterval(heartbeat, HEARTBEAT);
  await listen("player-status", (ev) => {
    const st = ev.payload as any;
    playerRunning = !!st.active;
    if (st.active && typeof st.position === "number") lastPosition = st.position;
    notePause(st);
    if (st.active) void maybePrefetch(st);
    if (st.active && nowPlaying) {
      if (pictureWatch?.np !== nowPlaying) {
        pictureWatch = { np: nowPlaying, watch: new NoPictureWatch(expectsPicture(nowPlaying.serverItem ?? nowPlaying.item)) };
      }
      if (pictureWatch.watch.feed(st)) onNoPicture(nowPlaying, lastPosition);
    }
    if (!st.active) {
      prefetchTriedFor = null;
      // mpv couldn't open what it was given, or the stream died under it.
      // Without this the player simply vanishes, which for a live channel
      // looks like nothing happened at all. ("redirect" is mpv having fallen
      // back to reading the address as a playlist after the real demuxer
      // refused it.)
      if (st.ended && !st.requested_stop && (st.error || st.reason === "redirect")) {
        const np = nowPlaying;
        const nearEnd = st.duration > 0 && st.position / st.duration >= 0.98;
        if (!nearEnd) {
          showPlaybackError(st.error ?? "The stream couldn't be opened.", np, lastPosition);
          lastPosition = 0;
          lastTracks = [];
          // A failure is not an ending: nothing next starts on its own.
          document.dispatchEvent(new CustomEvent("aquarium-autoplay-none"));
          return;
        }
      }
      // Runs before main.ts's status listener (registered first), so the
      // pending flag is visible when the player bar decides to tear down.
      maybeAutoplay(st);
      lastPosition = 0;
      lastTracks = [];
    }
  });
  await listen("player-message", (ev) => {
    const args = ev.payload as any[];
    if (Array.isArray(args)) {
      handlePlayerMessage(args).catch((e) => toast(String(e), "error"));
    }
  });
  // The file's audio and subtitle tracks, whenever mpv's list changes.
  await listen("player-tracks", (ev) => {
    try {
      onTrackList(ev.payload as any[]);
    } catch {
      // Never let a malformed track list break playback.
    }
  });
  // A media key, or the shell's own next button (see mpris.rs).
  await listen("mpris-next", () => {
    void playNextNow();
  });
}

export const SPEEDS = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];

/** How far one press of the subtitle-timing buttons shifts things, in seconds
 *  (mpv's own `z`/`Z` bindings use the same step). */
export const SUB_DELAY_STEP = 0.1;

export const playerCtl = {
  pauseToggle: () => invoke("player_pause_toggle"),
  /**
   * Set an mpv property on the running player. Used by the settings that have
   * a visible effect you'd want to judge against the picture in front of you —
   * subtitle size, framing — so they take hold mid-episode instead of at the
   * next one. Rejects when nothing is playing; callers there simply don't care,
   * because the value is on its way to config.json either way.
   */
  setProp: (name: string, value: unknown) => mpvCommand(["set_property", name, value]),
  stop: () => invoke("player_stop"),
  seek: (seconds: number, absolute: boolean) => invoke("player_seek", { seconds, absolute }),
  setTrack: (kind: "audio" | "sub", track: number | string) =>
    invoke("player_set_track", { kind, track }),
  /** Set the audio level (0–130). Remembered for the next session. */
  setVolume: (v: number) => {
    rememberVolume(v);
    return mpvCommand(["set_property", "volume", volume]);
  },
  setMute: (m: boolean) => mpvCommand(["set_property", "mute", m]),
  setSpeed: (s: number) => mpvCommand(["set_property", "speed", Math.max(0.25, Math.min(4, s))]),
  /** Shift subtitles in time; negative shows them earlier. */
  setSubDelay: (seconds: number) =>
    mpvCommand(["set_property", "sub-delay", Math.round(seconds * 100) / 100]),
  /** Shift the sound in time; positive plays it later. Saved, so the next
   *  file starts with it too (a headset's lag is the headset's, not the
   *  file's). */
  setAudioDelay: (seconds: number) => {
    const v = Math.max(-10, Math.min(10, Math.round(seconds * 1000) / 1000));
    saveConfigSoon({ audio_delay: v });
    api.getConfig().audio_delay = v;
    return mpvCommand(["set_property", "audio-delay", v]);
  },
};

/** One press of the audio-delay buttons and keys. */
export const AUDIO_DELAY_STEP = 0.05;

/** The stream as the server is sending it, for the stream info panel. */
export function getStreamSource(): api.PlaybackSource | null {
  return nowPlaying?.source ?? null;
}

export function getNowPlayingFull(): { item: any; isLocal: boolean; serverItem: any | null; live: boolean; maxBitrate?: number } | null {
  const np = nowPlaying;
  return np ? { item: np.item, isLocal: np.isLocal, serverItem: np.serverItem, live: !!np.opts.live, maxBitrate: np.opts.maxBitrate } : null;
}

export async function syncOfflineProgress(showToast = false): Promise<void> {
  const s = api.getSession();
  if (!s) return;
  const pending = await invoke<number>("progress_pending");
  if (pending === 0) {
    if (showToast) toast("Nothing to sync — all progress is up to date", "ok");
    return;
  }
  try {
    // No arguments: the backend takes the server and user from the config and
    // the token from the keyring.
    const res: any = await invoke("progress_sync");
    if (showToast || res.synced > 0) {
      toast(`Synced ${res.synced} item(s) to Jellyfin${res.failed ? `, ${res.failed} failed` : ""}`,
        res.failed ? "error" : "ok");
    }
  } catch {
    if (showToast) toast("Sync failed — server unreachable?", "error");
  }
  // The sidebar footer counts this queue; it read it before the sync ran.
  document.dispatchEvent(new CustomEvent("aquarium-progress-queue"));
}
