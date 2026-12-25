// Glue between the Jellyfin API and the Rust/mpv player backend.
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import * as api from "./api";
import {
  canHandOver,
  handOverLead,
  primeEncode,
  reachBack,
  PRIMER_USER_AGENT,
  readyingVerdict,
  standbyTarget,
  type MoveOutcome,
  type Picture,
  type Primed,
} from "./handover";
import { heldReason, isHeldFor, isSignInRefused, itemForQueue, mayBeOutage, type Owned } from "./downloadQueue";
import { inNotedVersion, inVersion, versionChoices, versionedQuality, versionUnasked } from "./downloadVersions";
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
   *  the last stream (an automatic quality change, another soundtrack, the
   *  next episode, an episode picked from the in-player queue). Adaptive
   *  quality keeps what its checks found across these, and its ceiling within
   *  a title, so one bad stretch of network doesn't permanently pin a whole
   *  binge to 2.5 Mbps; another title's ceiling is that title's own top. */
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
    { resume: true, maxBitrate: np ? carriedBitrate(np, next) : undefined },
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
  // The rung the start will then ask for, or what is fetched here is thrown
  // away for not matching it.
  const maxBitrate = carriedBitrate(np, next);
  const startTicks = resumeEnabled() ? next.UserData?.PlaybackPositionTicks ?? 0 : 0;
  try {
    const src = await api.resolvePlayback(next.Id, {
      maxBitrate,
      forceTranscode: maxBitrate !== undefined,
      copiesUpTo: copiesUpTo(next, maxBitrate),
      sizeCap: sizeCapFor(copiesUpTo(next, maxBitrate) ?? maxBitrate),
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
  const canTranscode = api.canTranscode() && !np.isLocal && !np.opts.live && !!np.item?.Id && np.source?.playMethod !== "Transcode";
  if (canTranscode) {
    const top = QUALITY_CHOICES.map((q) => q.maxBitrate).find((b): b is number => typeof b === "number");
    toast("No picture in this stream — asking the server for one that plays");
    void playItem(np.item, { ...np.opts, maxBitrate: np.opts.maxBitrate ?? top, startSeconds: position }, { stream: true }).catch(() => {});
    return;
  }
  document.dispatchEvent(new CustomEvent("aquarium-no-picture", { detail: { text: noPictureDetail(lastTracks, api.canTranscode()) } }));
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
    // Inherited: the bitrate is the one that was playing, not a pick, so
    // adaptive quality keeps its ceiling and what its checks found.
    { stream: true, continuation: true, quiet: true, inherited: true }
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

/** Downloads whose file wouldn't open this run: not picked again over the
 *  server's copy until they have been fetched again. */
const unopenable = new Set<string>();

/** The finished download of a server item, or null when there isn't one. */
async function findDownload(itemId: string): Promise<any | null> {
  if (!itemId || unopenable.has(itemId)) return null;
  const items = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
  return items.find((d: any) => d.item_id === itemId && d.status === "complete" && d.path) ?? null;
}

/** Bytes asked for by the pre-flight bandwidth probe. The backend reads the
 *  body for a second and a half (three on a slow line) and stops, taking the
 *  median of quarter-second slices after a warm-up (server.rs `speed_rate`),
 *  so this is an upper bound, not a download anyone waits for in full. A line
 *  fast enough to bring all of it in before the read is up is read once more
 *  with a bigger one (api.ts `probeBandwidth`). */
const BITRATE_PROBE_BYTES = 8_000_000;
/** How much of the measured throughput to actually plan around (the Apple
 *  app's `SpeedCheck.headroom`). A number measured once, over Wi-Fi, on a link
 *  other things may also be using, is optimistic almost by definition —
 *  planning against all of it is exactly how a probe like this ends up causing
 *  the stall it was meant to avoid. */
export const HEADROOM = 0.7;

/** The file behind an item, as the server describes it: its bitrate and its
 *  streams, the picture's size among them. */
function sourceOf(item: any): any {
  return item?.MediaSources?.[0];
}

/**
 * The rung a fresh title opens at, from a bandwidth measurement taken now:
 * under Auto the best transcode the line carries, at most the one at the
 * file's own size (`autoFitting`); for a start that isn't Auto's (a chosen
 * soundtrack with Quality held), Direct Play when the line comfortably covers
 * the file, else the best rung it holds (`fittingBitrate`). Undefined
 * whenever there's nothing to go on: the setting is off, the probe failed, or
 * the server is on the home network, where the link is almost never the limit
 * and the check is skipped (`api.serverIsHome`, as the Apple app does).
 *
 * This only ever sets the *opening* rung. Whatever it picks, playback is
 * still watched live from there by adaptive.ts, which reacts to how the
 * stream actually behaves rather than to one measurement taken before it
 * started — and an opening no check fitted is judged as it opens.
 */
async function pickStartingBitrate(item: any, auto: boolean): Promise<number | undefined> {
  if (!speedCheckEnabled()) return undefined;
  if (await api.serverIsHome()) {
    invoke("ui_log", { msg: "speed check: server is on the home network, skipped" }).catch(() => {});
    return undefined;
  }
  const measured = await api.probeBandwidth(BITRATE_PROBE_BYTES);
  if (!measured) return undefined;
  // Adaptive quality keeps it: a stall on this stream steps straight down to
  // what the line carries rather than one rung at a time.
  document.dispatchEvent(new CustomEvent("aquarium-link-measured", { detail: { bps: measured } }));
  noteLine(measured);
  return auto ? autoFitting(measured, sourceOf(item)) : fittingBitrate(measured, sourceOf(item));
}

/** The sound and the container on top of the file's stated bitrate, so the
 *  server's video budget (the ceiling less the audio) still covers a picture
 *  it is copying. */
export const COPY_MARGIN = 1_500_000;
/** Past this an encode (a codec that can't be copied) asks too much. */
export const COPY_LIMIT = 120_000_000;

const rungBitrates = (): number[] =>
  QUALITY_CHOICES.map((q) => q.maxBitrate).filter((b): b is number => typeof b === "number");

/** The file's picture size, when the server knows it. */
export function pictureSize(source: any): { width: number; height: number } | null {
  const video = (source?.MediaStreams ?? []).find((st: any) => st?.Type === "Video");
  const width = Number(video?.Width);
  const height = Number(video?.Height);
  return width > 0 && height > 0 ? { width, height } : null;
}

/**
 * The rungs worth offering for a file (the Apple app's `Quality.choices(for:)`):
 * Direct, and nothing bigger than the file is. A rung fits when the file fills
 * it either way: a 1920×800 film is a 1080p film, though shorter than 1080.
 * The smallest rung stays whatever the file. Every rung when the file's size
 * isn't known.
 */
export function choicesFor(source: any): QualityChoice[] {
  const size = pictureSize(source);
  if (!size) return QUALITY_CHOICES;
  const smallest = QUALITY_CHOICES[QUALITY_CHOICES.length - 1];
  return QUALITY_CHOICES.filter(
    (q) =>
      q.maxBitrate === undefined ||
      q === smallest ||
      (q.maxWidth ?? Infinity) <= size.width ||
      (q.maxHeight ?? Infinity) <= size.height
  );
}

/**
 * Where Auto's ladder starts for a file: the best transcode at the file's own
 * picture size — the top rung `choicesFor` offers past Direct (the 4K rung
 * when the size isn't known). The Apple app's `Quality.autoTop`. Auto never
 * plays the original itself: a climb from a transcode to the file swapped the
 * whole delivery under the picture, and was the most jarring move it made
 * (2026-12-15). Direct is still there to pick by hand.
 */
export function autoTopBitrate(source?: any): number {
  const sized = choicesFor(source).find((q) => q.maxBitrate !== undefined);
  return sized?.maxBitrate ?? rungBitrates()[0];
}

/** What Auto's top asks the server for: its rung, or the file's own bitrate
 *  and room for the sound where that is more. Under it the server copies an
 *  H.264 picture into the stream untouched, where a 40 Mbps file under a
 *  16 Mbps rung was re-encoded. Held under `COPY_LIMIT`. */
export function autoTopCeiling(source?: any): number {
  const top = autoTopBitrate(source);
  const bitrate = Number(source?.Bitrate);
  if (!(bitrate > 0)) return top;
  return Math.max(top, Math.min(bitrate + COPY_MARGIN, COPY_LIMIT));
}

/** What Auto's top takes off the line where that is more than its rung — a
 *  heavy file whose picture is copied — else null. */
export function autoTopNeed(source?: any): number | null {
  const ceiling = autoTopCeiling(source);
  return ceiling > autoTopBitrate(source) ? ceiling : null;
}

/**
 * The best stream a line of `bps` carries with room to spare (the Apple app's
 * `Quality.fitting`): the original (undefined) when the file itself fits,
 * else the highest rung that does, else the smallest there is. With nothing
 * said of how big the file is, the original only where the line would carry
 * the biggest stream anyway: a slow reading is fitted to all the same, where
 * it used to be ignored and the title opened at the top.
 */
export function fittingBitrate(bps: number, source?: any): number | undefined {
  const budget = bps * HEADROOM;
  const rungs = rungBitrates();
  const bitrate = Number(source?.Bitrate);
  if (bitrate > 0) {
    if (bitrate <= budget) return undefined;
  } else if (rungs[0] <= budget) {
    return undefined;
  }
  return rungs.find((b) => b <= budget) ?? rungs[rungs.length - 1];
}

/** A rung Auto would open at or climb to, as Auto may have it: the original
 *  (undefined) is the top transcode, and nothing goes past the top. */
export function autoRung(maxBitrate: number | undefined, source?: any): number {
  const top = autoTopBitrate(source);
  if (maxBitrate === undefined || rungIndex(maxBitrate) <= rungIndex(top)) return top;
  return maxBitrate;
}

/** The rung Auto opens at on a line of `bps`: what `fittingBitrate` says, as
 *  Auto may have it, and the rung below the top where the top takes more than
 *  the line carries. */
export function autoFitting(bps: number, source?: any): number {
  const rung = autoRung(fittingBitrate(bps, source), source);
  const need = autoTopNeed(source);
  if (rung !== autoTopBitrate(source) || need == null || bps * HEADROOM >= need) return rung;
  return QUALITY_CHOICES[Math.min(rungIndex(rung) + 1, QUALITY_CHOICES.length - 1)].maxBitrate!;
}

/**
 * The smallest rung that still leaves this file as it is (the Apple app's
 * `Quality.untouchedRung`), as an index into the ladder: it and every rung
 * above it allow the file's own bitrate and picture size, so the server sends
 * the same picture whichever of them is asked for. Adaptive quality steps
 * down from here rather than from Direct Play. 0 when the file says too little
 * to tell.
 */
export function untouchedRung(source: any): number {
  const bitrate = Number(source?.Bitrate);
  const size = pictureSize(source);
  if (!(bitrate > 0) || !size) return 0;
  let last = 0;
  for (let i = 1; i < QUALITY_CHOICES.length; i++) {
    const q = QUALITY_CHOICES[i];
    if (q.maxBitrate == null || bitrate > q.maxBitrate) break;
    if (q.maxWidth == null || q.maxHeight == null || size.width > q.maxWidth || size.height > q.maxHeight) break;
    last = i;
  }
  return last;
}

/** The ceiling a stream at `maxBitrate` is asked for with: Auto's top welcomes
 *  the file's own picture; anything else is a cap that means what it says. */
function copiesUpTo(item: any, maxBitrate: number | undefined, live?: boolean): number | undefined {
  if (!isAdaptiveEnabled() || live || maxBitrate === undefined) return undefined;
  const source = sourceOf(item);
  return maxBitrate === autoTopBitrate(source) ? autoTopCeiling(source) : undefined;
}

/** How long a figure for the line is kept for the title after this one (the
 *  Apple app's `SpeedCheck.memoryLifetime`). */
export const LINE_MEMORY = 4 * 3600_000;
/** What was last learnt of the line: the opening probe, a speed check
 *  mid-stream, or the reading a climb was made on (adaptive.ts). */
let knownLine: { bps: number; at: number } | null = null;

/** Remember `bps` as what the line carries, or with null forget it: the
 *  network changed. */
export function noteLine(bps: number | null): void {
  knownLine = typeof bps === "number" && bps > 0 ? { bps, at: Date.now() } : null;
}

/** What is remembered of the line, while that is still news. */
function lineKnown(): number | null {
  return knownLine && Date.now() - knownLine.at < LINE_MEMORY ? knownLine.bps : null;
}

/**
 * The rung the next title opens at when it follows the one playing (the next
 * episode, one picked from the episode list, the queue): the Apple app's
 * `Quality.autoCarried`. After a downloaded file there is none to carry.
 * Under Auto, below its own top, the line was what held the title there, so
 * the rung is carried, and never past the new top. At its own top, a next
 * title whose top is the same or smaller opens at its own. One whose top is
 * bigger (a 4K film after a 1080p one) has never been tried on this line:
 * with the line known (`noteLine`), it opens at the best rung that carries
 * (`autoFitting`), no lower than the rung that was playing; with nothing
 * known, at the rung that was playing, and the policy climbs from there to
 * the new top (adaptive.ts `onStarted`). Opened at its top unasked, the 4K
 * stream was one a 20 Mbps line could not carry. With Quality held on a rung,
 * or a next title that comes without its file, the rung is carried as it is.
 */
export function carriedBitrate(np: NonNullable<typeof nowPlaying>, next: any): number | undefined {
  if (np.isLocal) return undefined;
  const rung = np.opts.maxBitrate;
  const source = sourceOf(next);
  if (!isAdaptiveEnabled() || rung === undefined || np.opts.live || !source) return rung;
  const top = autoTopBitrate(source);
  // Held under its top by the line: carried, and never past the new top.
  if (rungIndex(rung) > rungIndex(autoTopBitrate(sourceOf(np.item)))) {
    return rungIndex(rung) < rungIndex(top) ? top : rung;
  }
  if (rungIndex(top) >= rungIndex(rung)) return top;
  const line = lineKnown();
  if (line == null) return rung;
  const fit = autoFitting(line, source);
  return rungIndex(fit) > rungIndex(rung) ? rung : fit;
}

/** A stream made ready from here; `at` is null when it was cut over to before
 *  its segments had all come. */
type Encode = { at: { from: number; longest: number } | null };

/**
 * What the backend is asked to play for `src`, a server stream of `item`:
 * `player_play`'s request, and the `play` of `player_hand_over`'s, built in
 * one place so that a swap and a reload can't come to differ. `primed`: the
 * stream was made ready from here, and this is its encode. The server
 * files an encode by the User-Agent that asked for it, so mpv then asks with
 * the one the priming used, or it is given an encode of its own beside the one
 * made ready (handover.ts); and mpv is told how far back it may read, to open
 * at the place rather than at the keyframe after it (`reachBack`).
 */
function playRequest(
  item: any,
  src: api.PlaybackSource,
  how: { startSeconds: number | null; live: boolean; primed: Encode | null }
): Record<string, unknown> {
  const s = api.getSession();
  if (!s) throw new Error("Not logged in");
  return {
    url: src.url,
    ...(src.subtitles ? { subtitles: src.subtitles } : {}),
    title: itemTitle(item),
    start_seconds: how.startSeconds,
    volume,
    ...(how.primed ? { user_agent: PRIMER_USER_AGENT } : {}),
    ...(how.primed?.at && how.startSeconds ? { reach_back: reachBack(how.startSeconds, how.primed.at) } : {}),
    ctx: {
      item_id: item.Id,
      media_source_id: src.mediaSourceId,
      play_session_id: src.playSessionId,
      play_method: src.playMethod,
      server_url: s.server,
      user_id: s.userId,
      device_id: s.deviceId,
      is_local: false,
      live: how.live,
    },
  };
}

export async function playItem(
  item: any,
  opts: StreamOptions = {},
  meta: StartMeta = {}
): Promise<void> {
  if (isBrowseWindow()) return callMain("playItem", item, opts, meta);
  if (!api.getSession()) throw new Error("Not logged in");
  // The stream a hand-over readied for this very start (`loadReadied`).
  const ready = takeReadied(item.Id, opts.maxBitrate);
  // Anything else started while a quality move is being readied takes its
  // place.
  overtakeReadying();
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
  // Whether this start is another title carried on from the one playing, for
  // adaptive quality: its ceiling is then this title's top, not the last one's.
  const newTitle = !!meta.inherited && !!nowPlaying && (nowPlaying.serverItem?.Id ?? nowPlaying.item?.Id) !== item.Id;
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
  const ownOpening = fresh && isAdaptiveEnabled();
  // An account the server won't convert for gets the file, whatever was asked.
  const picked = !api.canTranscode()
    ? undefined
    : !fresh
    ? opts.maxBitrate
    : isAdaptiveEnabled() || opts.audio
      ? await pickStartingBitrate(item, ownOpening)
      : defaultBitrate();
  // Auto opens on a transcode, never the file: at best the one at the file's
  // own size (`autoTopBitrate`).
  const maxBitrate = ownOpening ? autoRung(picked, sourceOf(item)) : picked;
  // Set on the same object, not a copy: the identity checks below (recording
  // the source, the "This didn't play" card) compare against startedPlaying.
  // A transcode holds one soundtrack, so it is asked for the one the player
  // would pick (the prefetch above asks the same way); kept in the options so
  // a later quality switch carries it on.
  const audio = opts.audio ?? (maxBitrate !== undefined && !opts.live ? transcodeAudio(item) : undefined);
  if (nowPlaying === startedPlaying) nowPlaying.opts = { ...opts, maxBitrate, ...(audio ? { audio } : {}) };
  try {
    const src =
      ready?.src ||
      (!opts.live && !opts.audio && takePrefetched(item.Id, maxBitrate, startTicks)) ||
      (await api.resolvePlayback(item.Id, {
        maxBitrate,
        forceTranscode: maxBitrate !== undefined,
        copiesUpTo: copiesUpTo(item, maxBitrate, opts.live),
        sizeCap: sizeCapFor(copiesUpTo(item, maxBitrate, opts.live) ?? maxBitrate),
        live: opts.live,
        startTicks,
        audio,
      }));
    if (nowPlaying === startedPlaying) nowPlaying.source = src;
    invoke("ui_log", { msg: `playItem ${item.Id} method=${src.playMethod} startTicks=${startTicks} maxBitrate=${maxBitrate}` }).catch(() => {});
    await invoke("player_play", {
      req: playRequest(item, src, {
        startSeconds: startTicks > 0 ? startTicks / 10_000_000 : null,
        live: !!opts.live,
        primed: ready,
      }),
    });
    // `auto` marks a rung Auto opened at on its own, which is no ceiling for
    // its climb; `newTitle` a title that follows another (adaptive.ts).
    document.dispatchEvent(
      new CustomEvent("aquarium-player-started", {
        detail: {
          inherited: !!meta.inherited,
          continuation: !!meta.continuation,
          ...(ownOpening ? { auto: true } : {}),
          ...(newTitle ? { newTitle: true } : {}),
        },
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
  overtakeReadying();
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
  overtakeReadying();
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

/** Where the downloaded file playing was started from, in seconds. */
let localStart = 0;

/**
 * A downloaded file that wouldn't open (damaged, or gone from the disk) is
 * played from the server instead, from the same place. True when that is under
 * way; if it fails too, the card says what was wrong with the file.
 */
function streamInstead(np: NowPlaying, position: number, message: string): boolean {
  const id = np.isLocal ? np.download?.item_id : null;
  if (!id || autoplayPending || !api.getSession() || api.isOffline()) return false;
  unopenable.add(id);
  // Holds the player up, as between two episodes.
  autoplayPending = true;
  void (async () => {
    let started = false;
    try {
      const item = np.serverItem ?? (await api.getItem(id));
      // Something else was started meanwhile: that is what plays.
      if (nowPlaying === np) {
        toast(`The download of “${item.Name}” wouldn't open. Playing it from the server`);
        await playItem(item, { startSeconds: position }, { stream: true, continuation: true });
      }
      started = true;
    } catch (e: any) {
      invoke("ui_log", { msg: `download ${id} not streamed instead: ${e?.message ?? e}` }).catch(() => {});
      if (nowPlaying === np) showPlaybackError(message, np, position);
    }
    autoplayPending = false;
    if (!started) document.dispatchEvent(new CustomEvent("aquarium-autoplay-none"));
  })();
  return true;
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
  overtakeReadying();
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
  localStart = resumeTicks / 10_000_000;
  autoplayCancelled = false;
  nextPeek = null;
  tracksApplied = false;
  // Played with the server in reach: keep its intro and credits markers with
  // the download, for one saved before they were kept or analysed since.
  if (dl.item_id && s && !api.isOffline()) void api.keepMediaSegments(dl.item_id, versionIdOf(dl));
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
    if (nowPlaying === started) {
      const message = e?.message ?? String(e);
      if (!streamInstead(started, localStart, message)) showPlaybackError(message, started, localStart);
    }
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
      { resume: true, maxBitrate: carriedBitrate(np, next) },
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
    { resume: true, maxBitrate: carriedBitrate(np, next) },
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
    if (!alt.original && !api.canTranscode()) return false;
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

/** The id a download's markers and previews are kept under on the server, when
 *  the title has several versions. */
function versionIdOf(dl: any): string | undefined {
  return dl?.version && dl.media_source_id ? dl.media_source_id : undefined;
}

/** The same, for the download that is playing. */
export function playingVersionId(): string | undefined {
  return nowPlaying?.isLocal ? versionIdOf(nowPlaying.download) : undefined;
}

/**
 * Which version, for a title or once for a whole batch: asked every time, and
 * nothing to ask when nothing has several or a Download menu asked already.
 * Resolves to the items in the version chosen, or null if they backed out.
 */
function askVersion(items: any[]): Promise<any[] | null> {
  if (!versionUnasked(items)) return Promise.resolve(items);
  const choices = versionChoices(items);
  return new Promise((resolve) => {
    openDialog({
      title: "Which version do you want to download?",
      actions: [
        ...choices.map((c) => ({ label: c.label, run: () => resolve(items.map((i) => inVersion(i, c))) })),
        { label: "Cancel", run: () => resolve(null) },
      ],
      onDismiss: () => resolve(null),
    });
  });
}

/**
 * Download one item. It goes through the same queue as a season, so a pause,
 * the unmetered-only setting, one-transcode-at-a-time and the parallel limit
 * all hold for it too; with nothing in the way it starts at once.
 */
export async function startDownload(item: any, q: api.DownloadQuality): Promise<void> {
  if (isBrowseWindow()) {
    // Asked in the window the download was asked for in.
    const asked = await askVersion([item]);
    return asked ? callMain("startDownload", asked[0], q) : undefined;
  }
  ensureQueueBridge();
  if (isDownloadArriving(item.Id)) {
    toast(`“${item.Name}” is already in the download queue`);
    return;
  }
  const asked = await askVersion([item]);
  if (!asked) return;
  item = asked[0];
  const chosen = await resolveSpace([item], q, itemTitle(item));
  if (!chosen) return;
  addToQueue(item, chosen);
  notifyQueueChanged();
  await pumpQueue();
  if (dlQueue.some((e) => entryId(e) === item.Id)) {
    const why = downloadHoldReason();
    toast(`Queued: ${item.Name}${why ? ` · ${why.toLowerCase()}` : ""}`, "ok");
  }
}

/** Start one transfer now. Only the queue calls this. False when the
 *  disk-space question was turned down: nothing was started. */
async function beginDownload(
  item: any,
  q: api.DownloadQuality,
  spaceChecked = false
): Promise<boolean> {
  const chosen = spaceChecked ? q : await resolveSpace([item], q, itemTitle(item));
  if (!chosen) return false;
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
        // Which of several versions this is; absent for a title with one.
        ...(item.DownloadVersion
          ? { media_source_id: item.MediaSources?.[0]?.Id ?? null, version: item.DownloadVersion }
          : {}),
        // Whose it is, should it have to wait for them (`isHeldFor`).
        owner: api.getSession()?.userId ?? null,
        owner_name: api.getSession()?.userName ?? null,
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
  // Another version's are not this one's, and it may have none.
  if (item.DownloadVersion) api.forgetMediaSegments(item.Id);
  void api.keepMediaSegments(item.Id, item.DownloadVersion ? item.MediaSources?.[0]?.Id : undefined);
  toast(
    swapped
      ? `Download started: ${item.Name} (original file — smaller than a ${chosen.label} transcode)`
      : `Download started: ${item.Name} (${q.label})`,
    "ok"
  );
  return true;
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
type RetryEntry = Owned & {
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
  | (Owned & { kind?: "new"; item: any; q: api.DownloadQuality; spaceChecked?: boolean })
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
/** Who asked for each running transfer. */
const activeOwners = new Map<string, Owned>();
let dlBridgeReady = false;
/** Settled once the backend's word on a transfer can be heard. */
let dlListening: Promise<unknown> = Promise.resolve();
/** Checks under way of whether the server, or the sign-in, is still there after
 *  a failure (`waitOutOutage`, `recheckSignIn`). Nothing starts meanwhile: it
 *  would only fail the same way. */
let failureChecks = 0;
/** The connection is metered (GNetworkMonitor, via the backend). */
let dlMetered = false;
/** Wakes the pump when the soonest scheduled retry falls due. */
let retryWake = 0;

/** Paused from the Downloads page. Kept in config.json, so a pause holds
 *  across a restart. */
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
const SERVER_REASON = "Waiting for the server";

/** The account a download asked for now is asked for by. */
function askedBy(): Owned {
  const s = api.getSession();
  return s ? { owner: s.userId, ownerName: s.userName } : {};
}

/** The same, off a download's record. */
function recordOwner(dl: any): Owned {
  return dl?.owner ? { owner: dl.owner, ownerName: dl.owner_name ?? undefined } : {};
}

function isHeld(e: QueueEntry): boolean {
  return isHeldFor(e, api.getSession()?.userId);
}

/** A transfer is no longer running: its slot, and what was noted of it. */
function freeSlot(id: string): boolean {
  dlActiveTranscodes.delete(id);
  activeTitles.delete(id);
  activeSeries.delete(id);
  activeOwners.delete(id);
  return dlActive.delete(id);
}

/** Entries that waited for `reason` wait for nothing but their turn now. */
function clearReason(reason: string): boolean {
  let changed = false;
  for (const e of dlQueue) {
    if (isRetry(e) && e.reason === reason) {
      e.reason = undefined;
      e.retryAt = undefined;
      changed = true;
    }
  }
  return changed;
}

/** Why nothing new starts, or null when the queue is free to run. */
export function downloadHoldReason(): string | null {
  if (isDownloadsPaused()) return "Downloads are paused";
  if (unmeteredOnly() && dlMetered) return METERED_REASON;
  return null;
}

/**
 * Take the running transfers down without losing them: each stops keeping its
 * .part file and goes back to the front of the queue to carry on from it.
 * Used by Pause, by the connection turning metered, and when the account they
 * run under goes.
 */
function setAsideRunning(reason?: string): void {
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
      ...activeOwners.get(id),
    });
  }
  dlQueue.unshift(...back);
  notifyQueueChanged();
}

/** Titles of what is running, so an entry set aside can still be named. */
const activeTitles = new Map<string, string>();

/**
 * The account in use has gone: signed out, expired, or switched away from.
 * What was running is set aside for the one that asked, and `isHeld` keeps it
 * and everything waiting there until that account is back. Finished files are
 * the computer's and stay.
 */
export function holdDownloadsForAccount(): void {
  setAsideRunning();
}

/**
 * Start a download another account asked for, as the account signed in now.
 * Asked of the server afresh: this account may not be allowed it, and its
 * place in it is its own.
 */
export async function startHeldDownload(id: string): Promise<void> {
  const held = (e: QueueEntry): boolean => entryId(e) === id && isHeld(e);
  const entry = dlQueue.find(held);
  if (!entry || !api.getSession()) return;
  try {
    let item = await api.getItem(id);
    let q = isRetry(entry) ? null : entry.q;
    let version = isRetry(entry)
      ? null : { id: entry.item.MediaSources?.[0]?.Id, name: entry.item.DownloadVersion };
    if (!q) {
      const records = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
      const record = records.find((d: any) => d.item_id === id && d.status !== "complete");
      const label = record?.quality;
      version = { id: record?.media_source_id, name: record?.version };
      q = api.DOWNLOAD_QUALITIES.find((x) => x.label === label) ?? api.DOWNLOAD_QUALITIES[0]!;
    }
    item = inNotedVersion(item, version?.id, version?.name);
    if (!item) throw new Error(`the ${version?.name} version is no longer on the server`);
    const at = dlQueue.findIndex(held);
    if (at < 0) return;
    dlQueue.splice(at, 1, { item, q, ...askedBy() });
    notifyQueueChanged();
    void pumpQueue();
  } catch (e: any) {
    toast(`Couldn't start that download: ${e?.message ?? e}`, "error");
  }
}

/** Pause or resume every download. */
export async function setDownloadsPaused(paused: boolean): Promise<void> {
  ensureQueueBridge();
  if (paused === isDownloadsPaused()) return;
  await api.saveConfig({ downloads_paused: paused }).catch(() => {});
  invoke("ui_log", { msg: `downloads ${paused ? "paused" : "resumed"}` }).catch(() => {});
  if (paused) {
    setAsideRunning(PAUSED_REASON);
  } else {
    clearReason(PAUSED_REASON);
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
  if (clearReason(METERED_REASON)) notifyQueueChanged();
  void pumpQueue();
}

// The queue is persisted so closing the app mid-season doesn't silently drop
// the episodes that hadn't started yet (the backend's records only cover what
// was actually mid-transfer).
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

let queueUnsaved = false;

function saveQueue(): void {
  try {
    const kept = dlQueue.map((e) => (isRetry(e) ? e : { ...e, item: itemForQueue(e.item) }));
    localStorage.setItem(DL_QUEUE_KEY, JSON.stringify(kept));
    queueUnsaved = false;
  } catch {
    // Quota exceeded. Said once, not on every change to the queue.
    if (!queueUnsaved) toast("The download queue couldn't be saved, so it won't be here after a restart", "error");
    queueUnsaved = true;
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
  /** Another account asked for it, and it waits for them. */
  held?: boolean;
}

/**
 * The batch queue lives only in this module's memory, so `downloads_list`
 * (which reads on-disk meta) can't see items still waiting to start. The
 * Downloads view calls this to render the full queue, and listens for
 * `aquarium-download-queue` to refresh when it changes.
 */
export function getQueuedDownloads(): PendingDownload[] {
  return dlQueue.map((e): PendingDownload => {
    const hold = isHeld(e) ? { held: true, reason: heldReason(e), retryAt: undefined } : {};
    return isRetry(e)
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
          ...hold,
        }
      : {
          id: e.item.Id,
          title: e.item.Name ?? itemTitle(e.item),
          series: e.item.SeriesName ?? null,
          season: e.item.ParentIndexNumber ?? null,
          episode: e.item.IndexNumber ?? null,
          quality: versionedQuality(e.item.DownloadVersion, e.q.label),
          transcode: isTranscodeEntry(e),
          ...hold,
        };
  });
}

/** Whether an item is downloading or waiting to: what the Download menus
 *  ask before offering Stop Downloading and starting over. One held for
 *  another account isn't: this one can ask for it itself. */
export function isDownloadArriving(id: string): boolean {
  return dlActive.has(id) || dlQueue.some((e) => entryId(e) === id && !isHeld(e));
}

/** Whether an item is running or anywhere in the queue, held or not. */
function isInHand(id: string): boolean {
  return dlActive.has(id) || dlQueue.some((e) => entryId(e) === id);
}

/** Add a download to the end of the queue, its disk space already looked at.
 *  Asked for here, it no longer waits for whoever asked before. */
function addToQueue(item: any, q: api.DownloadQuality): void {
  const held = dlQueue.findIndex((e) => entryId(e) === item.Id);
  if (held >= 0) dlQueue.splice(held, 1);
  dlQueue.push({ item, q, spaceChecked: true, ...askedBy() });
}

/** The episodes of a series downloading or waiting to. */
export function arrivingInSeries(seriesId: string): string[] {
  const ids = new Set<string>();
  for (const e of dlQueue) if (!isRetry(e) && e.item?.SeriesId === seriesId && !isHeld(e)) ids.add(e.item.Id);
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
    if (isRetry(e)) await discardUnfinished(e.id);
  }
  await Promise.all(running.map((id) => cancelAndWait(id)));
  return new Set([...waiting.map(entryId), ...running]).size;
}

/** Throw away what an unfinished download has fetched. A finished copy it was
 *  to replace stays (`DlManager::discard`). */
export async function discardUnfinished(itemId: string): Promise<void> {
  await invoke("download_discard", { itemId }).catch(() => {});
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
  if (isBrowseWindow()) {
    const asked = await askVersion(items);
    if (!asked) return { queued: 0, skipped: 0, restarted: 0, cancelled: true };
    return callMain("redownload", asked, q);
  }
  ensureQueueBridge();
  const existing = await invoke<any[]>("downloads_list").catch(() => [] as any[]);
  const done = new Set(existing.filter((d: any) => d.status === "complete").map((d: any) => d.item_id));
  let wanted = items.filter((i) => !done.has(i.Id));
  const arriving = wanted.filter((i) => isDownloadArriving(i.Id));
  if (!wanted.length) return { queued: 0, skipped: items.length, restarted: 0 };
  const asked = await askVersion(wanted);
  if (!asked) return { queued: 0, skipped: 0, restarted: 0, cancelled: true };
  wanted = asked;
  const label =
    wanted.length === 1 ? itemTitle(wanted[0]) : `${wanted.length} episode${wanted.length === 1 ? "" : "s"}`;
  const chosen = await resolveSpace(wanted, q, label);
  if (!chosen) return { queued: 0, skipped: 0, restarted: 0, cancelled: true };
  await stopDownloads(arriving.map((i) => i.Id));
  // A record left by a failure or a pause outside the queue is no reason to
  // skip an item asked for again.
  const leftOver = new Set(existing.filter((d: any) => d.status !== "complete").map((d: any) => d.item_id));
  for (const i of wanted) {
    if (leftOver.has(i.Id)) await discardUnfinished(i.Id);
  }
  for (const i of wanted) {
    if (!isDownloadArriving(i.Id)) addToQueue(i, chosen);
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
  dropEntry(id);
}

function dropEntry(id: string): QueueEntry | null {
  const i = dlQueue.findIndex((e) => entryId(e) === id);
  if (i < 0) return null;
  const [gone] = dlQueue.splice(i, 1);
  notifyQueueChanged();
  return gone ?? null;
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
      ...askedBy(),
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
  for (const id of [...dlActive]) freeSlot(id);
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
  dlListening = listen("download-progress", (ev) => {
    const p = ev.payload as any;
    const terminal = ["complete", "error", "canceled", "paused"].includes(p.state);
    if (!terminal) return;
    const failed: Failed = {
      id: p.item_id,
      title: activeTitles.get(p.item_id) ?? p.item_id,
      message: p.message,
      retryIn: typeof p.retry_in === "number" ? p.retry_in : null,
      transcode: dlActiveTranscodes.has(p.item_id),
      owner: activeOwners.get(p.item_id) ?? {},
    };
    const wasOurs = freeSlot(p.item_id);
    endWaiters.get(p.item_id)?.();
    // Set aside in the same moment as its last byte arrived: it is here, and
    // carrying on would only fetch it again.
    if (p.state === "complete") {
      dropEntry(p.item_id);
      unopenable.delete(p.item_id);
    }
    // The backend's word on a failure includes whether to go again, and
    // when: a dropped link or a stall waits a few seconds and is put back,
    // climbing to five minutes, five times; a short copy is fetched again at
    // once. Anything it gives up on stays in Failed with a Retry button.
    if (p.state === "error") {
      if (failed.retryIn != null) scheduleAutomaticRetry(failed, failed.retryIn);
      if (mayBeOutage(failed.message)) void waitOutOutage(failed);
      else if (isSignInRefused(failed.message)) void recheckSignIn(failed);
    }
    if (wasOurs || p.state === "error") void pumpQueue();
  }).catch(() => {});
  // What an outage left waiting carries on when the server is back.
  document.addEventListener("aquarium-connectivity", (ev) => {
    if ((ev as CustomEvent).detail?.offline) return;
    if (clearReason(SERVER_REASON)) notifyQueueChanged();
    void pumpQueue();
    void catchUpExtras();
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

/** A transfer that ended in an error, as it was while it ran. */
interface Failed {
  id: string;
  title: string;
  message: string;
  /** Seconds until the backend would have it tried again; null for never. */
  retryIn: number | null;
  transcode: boolean;
  owner: Owned;
}

/** Put a failed download back at the front of the queue, unless it is there
 *  or running already. */
function putBack(f: Failed, how: { reason?: string; retryAt?: number; manual?: boolean }): boolean {
  if (isInHand(f.id)) return false;
  dlQueue.unshift({ kind: "retry", id: f.id, title: f.title, transcode: f.transcode, ...f.owner, ...how });
  notifyQueueChanged();
  return true;
}

/** Put a failed download back after a wait — the app's own retry, as against
 *  the one behind the Retry button. */
function scheduleAutomaticRetry(f: Failed, delaySeconds: number): void {
  if (isInHand(f.id)) return;
  invoke("ui_log", { msg: `download ${f.id}: retry in ${delaySeconds}s (${f.message})` }).catch(() => {});
  putBack(f, { reason: f.message, retryAt: Date.now() + delaySeconds * 1000 });
}

/**
 * A failure the server being away would explain. Asked whether it is: if so
 * the download waits for it like the rest of the queue, however long that
 * takes, with its attempts counted from the start again. They run out in eight
 * minutes, and a longer outage put every download in Failed one by one.
 */
async function waitOutOutage(f: Failed): Promise<void> {
  failureChecks++;
  const there = !!api.getSession() && (await api.checkOnline());
  failureChecks--;
  if (there) {
    void pumpQueue();
    return;
  }
  const e = dlQueue.find((x) => entryId(x) === f.id);
  if (!e) {
    // Scheduled above and gone since: someone took it out.
    if (f.retryIn == null) putBack(f, { reason: SERVER_REASON, manual: true });
    return;
  }
  if (!isRetry(e) || e.reason === PAUSED_REASON || e.reason === METERED_REASON) return;
  e.reason = SERVER_REASON;
  e.retryAt = undefined;
  e.manual = true;
  notifyQueueChanged();
}

/**
 * The server refused the sign-in a transfer went out with. Either the whole
 * session is over, which any request finds out (api.ts then signs out, and the
 * queue is held for this account), or only this download was refused, which is
 * a failure like any other.
 */
async function recheckSignIn(f: Failed): Promise<void> {
  // Already set aside, or asked for again: that entry is not this one's to take out.
  if (!putBack(f, { retryAt: Date.now() + 60_000 })) return;
  failureChecks++;
  const stands = await api.getUserDataByIds([f.id]).then(() => true, () => false);
  failureChecks--;
  if (stands) dropEntry(f.id);
  void pumpQueue();
}

let catchingUp = false;

/**
 * Fetch the subtitles and lyrics that finished downloads are without. They
 * come after the file, so quitting as one finished, or losing the server
 * then, left it with none. One at a time: this is housekeeping.
 */
async function catchUpExtras(): Promise<void> {
  const server = api.getSession()?.server;
  if (catchingUp || !server || api.isOffline()) return;
  catchingUp = true;
  try {
    for (const d of await invoke<any[]>("downloads_list").catch(() => [] as any[])) {
      if (d.status !== "complete" || d.subtitles_settled !== false) continue;
      // Another server's download: this one knows nothing of it.
      if (!String(d.request?.url ?? "").startsWith(`${server}/`)) continue;
      if (api.isOffline() || api.getSession()?.server !== server) break;
      await invoke("download_fetch_subtitles", { itemId: d.item_id }).catch(() => {});
    }
  } finally {
    catchingUp = false;
  }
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
    if (dlActive.has(entryId(e)) || isHeld(e)) return false;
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
  if (!api.getSession() || api.isOffline() || failureChecks || downloadHoldReason()) return;
  for (;;) {
    const at = nextStartable();
    if (at < 0) return;
    const next = dlQueue.splice(at, 1)[0]!;
    const id = entryId(next);
    dlActive.add(id);
    activeTitles.set(id, isRetry(next) ? next.title : itemTitle(next.item));
    if (!isRetry(next) && next.item?.SeriesId) activeSeries.set(id, next.item.SeriesId);
    if (isTranscodeEntry(next)) dlActiveTranscodes.add(id);
    activeOwners.set(id, next.owner ? { owner: next.owner, ownerName: next.ownerName } : askedBy());
    try {
      if (isRetry(next)) {
        // The backend rebuilds the request from meta.json and resumes from the
        // .part file a stalled or paused run left behind.
        await invoke("download_retry", { itemId: next.id, manual: !!next.manual });
      } else {
        // Turned down for want of disk space: nothing runs in this slot.
        if (!(await beginDownload(next.item, next.q, next.spaceChecked))) freeSlot(id);
      }
    } catch (e) {
      // Couldn't start (e.g. already in progress) — skip and continue, but say
      // so: silently dropping an episode looks exactly like a stalled queue.
      freeSlot(id);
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
 * Skips anything already downloaded or already queued; one that failed or was
 * left unfinished is asked for again. Returns how many were
 * newly queued vs. skipped so the caller can report it.
 */
export async function downloadSeason(
  episodes: any[],
  q: api.DownloadQuality
): Promise<BatchResult> {
  if (isBrowseWindow()) {
    const asked = await askVersion(episodes);
    if (!asked) return { queued: 0, skipped: 0, cancelled: true };
    return callMain("downloadSeason", asked, q);
  }
  ensureQueueBridge();
  const existing = await invoke<any[]>("downloads_list").catch(() => []);
  const existingIds = new Set(existing.filter((d: any) => d.status === "complete").map((d: any) => d.item_id));
  let fresh: any[] = [];
  let skipped = 0;
  for (const ep of episodes) {
    const dup =
      existingIds.has(ep.Id) ||
      isDownloadArriving(ep.Id);
    if (dup) skipped++;
    else fresh.push(ep);
  }

  // Sized against what will actually be queued, not what was asked for — half
  // an already-downloaded season shouldn't count towards the total.
  if (fresh.length) {
    const asked = await askVersion(fresh);
    if (!asked) return { queued: 0, skipped, cancelled: true };
    fresh = asked;
    const chosen = await resolveSpace(
      fresh,
      q,
      `${fresh.length} episode${fresh.length === 1 ? "" : "s"}`
    );
    if (!chosen) return { queued: 0, skipped, cancelled: true };
    q = chosen;
  }

  for (const ep of fresh) addToQueue(ep, q);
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
 * Bring back the batch queue saved by a previous run, with what was running
 * when that one ended in front of it. Called once at boot (after the session
 * is loaded) and again whenever an account signs in, which lets go of what was
 * held for it. Items that finished in the meantime are dropped, and a transfer
 * still running (the page was reloaded under it) is waited for.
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
  // failed transfer back in line.
  if (!Array.isArray(saved)) saved = [];
  ensureQueueBridge();
  // Before anything can start: one that failed unheard was never tried again.
  await dlListening;

  const existing = await invoke<any[]>("downloads_list").catch(() => []);
  // A finished copy with its replacement still to come isn't done with.
  const replacing = new Set(existing.filter((d: any) => d.replacing).map((d: any) => d.item_id));
  const done = new Set(
    existing.filter((d: any) => d.status === "complete" && !replacing.has(d.item_id)).map((d: any) => d.item_id)
  );
  for (const e of saved) {
    const id = e && entryId(e);
    if (id && !done.has(id) && !isInHand(id)) {
      // From before the queue knew whose an entry was: this account's.
      dlQueue.push(e.owner ? e : { ...e, ...askedBy() });
    }
  }
  // Mid-transfer when the app last closed. First in line, and through it like
  // anything else, so the holds and the parallel limit apply.
  const interrupted = existing.filter(
    (d: any) => d.status === "error" && d.error === "interrupted" && d.request?.url && !isInHand(d.item_id)
  );
  dlQueue.unshift(
    ...interrupted.map((d: any): RetryEntry => ({
      kind: "retry",
      id: d.item_id,
      title: d.title ?? d.name ?? d.item_id,
      transcode: isTranscodeDownload(d),
      ...(d.owner ? recordOwner(d) : askedBy()),
    }))
  );
  if (!api.isOffline()) clearReason(SERVER_REASON);
  notifyQueueChanged();
  void catchUpExtras();

  const active = existing.filter((d: any) => d.status === "downloading" && !dlActive.has(d.item_id));
  if (!active.length) {
    void pumpQueue();
    return;
  }
  for (const d of active) {
    dlActive.add(d.item_id);
    activeTitles.set(d.item_id, d.title ?? d.name ?? d.item_id);
    activeOwners.set(d.item_id, d.owner ? recordOwner(d) : askedBy());
    if (isTranscodeDownload(d)) dlActiveTranscodes.add(d.item_id);
  }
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
        freeSlot(d.item_id);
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
  /** The word the bar's signal meter shows ("1080p·16", "Original"). */
  short: string;
  /** The picture size that goes with the rung; none for Direct Play. */
  maxWidth?: number;
  maxHeight?: number;
}

/**
 * The transcode ladder, best-first: the Apple app's `Quality.choices`, rung
 * for rung (tests/unit/auto-shared-numbers.test.ts holds the two together).
 *
 * Every rung is a *total* stream cap — Jellyfin fits video, audio and container
 * inside it; the video target underneath each one is the cap less about
 * 0.8 Mbps for surround. They are set for a medium-high H.264 encode of
 * 24–30 fps live action on server hardware, which needs roughly a quarter more
 * bits than x264 would for the same picture. 50/60 fps wants about 1.4×, which
 * is what the second 1080p rung is there for.
 *
 * Each rung carries the picture size that goes with it, and the size is asked
 * for (`sizeCapFor`, api.ts `deviceProfile`): a server given nothing but a
 * small ceiling may encode the file at its own size and spend the bits badly.
 * The size is also what says where Auto's ladder starts for a file
 * (`autoTopBitrate`).
 */
export const QUALITY_CHOICES: QualityChoice[] = [
  { label: "Direct Play (original)", short: "Original" },
  { label: "36 Mbps · 4K", maxBitrate: 36_000_000, short: "4K", maxWidth: 3840, maxHeight: 2160 },
  { label: "20 Mbps · 1440p", maxBitrate: 20_000_000, short: "1440p", maxWidth: 2560, maxHeight: 1440 },
  { label: "16 Mbps · 1080p", maxBitrate: 16_000_000, short: "1080p·16", maxWidth: 1920, maxHeight: 1080 },
  { label: "10 Mbps · 1080p", maxBitrate: 10_000_000, short: "1080p·10", maxWidth: 1920, maxHeight: 1080 },
  { label: "5 Mbps · 720p", maxBitrate: 5_000_000, short: "720p", maxWidth: 1280, maxHeight: 720 },
  { label: "2.5 Mbps · 480p", maxBitrate: 2_500_000, short: "480p", maxWidth: 854, maxHeight: 480 },
];

/**
 * A stored bitrate moved onto the current ladder (the Apple app's
 * `Quality.snapped`). The rungs are not the ones earlier builds wrote: a
 * default of 35 or 18 Mbps saved under the old ladder matches nothing here,
 * and read as no rung at all it meant Direct Play. Snapping up to the smallest
 * rung that contains it keeps the picture size the person chose (35 Mbps was
 * 4K and becomes the 36 Mbps 4K rung, 18 Mbps the 20 Mbps 1440p one); anything
 * over the top rung is the top rung. Direct Play stays Direct Play.
 */
export function snappedBitrate(bitrate: number | undefined | null): number | undefined {
  if (typeof bitrate !== "number" || !Number.isFinite(bitrate) || bitrate <= 0) return undefined;
  const rungs = rungBitrates();
  if (rungs.includes(bitrate)) return bitrate;
  const above = rungs.filter((b) => b >= bitrate);
  return above.length ? Math.min(...above) : Math.max(...rungs);
}

/** Where a bitrate sits on the ladder: 0 is Direct Play, and a higher index is
 *  a smaller stream. One that isn't a rung is read as the rung `snappedBitrate`
 *  makes of it. */
export function rungIndex(bitrate: number | undefined | null): number {
  const rung = snappedBitrate(bitrate);
  const i = QUALITY_CHOICES.findIndex((q) => q.maxBitrate === rung);
  return i >= 0 ? i : 0;
}

/** The size cap that belongs with a bitrate ceiling (the Apple app's
 *  `Quality.cap`). One that isn't a rung — Auto's top raised to carry a heavy
 *  file's own picture — gets the cap of the largest rung that fits inside it,
 *  rather than no cap at all. Null for Direct Play. */
export function sizeCapFor(bitrate: number | undefined | null): { width: number; height: number } | null {
  if (typeof bitrate !== "number" || !(bitrate > 0)) return null;
  const sized = QUALITY_CHOICES.filter((q) => q.maxWidth != null && q.maxHeight != null);
  const match =
    sized.find((q) => q.maxBitrate === bitrate) ??
    sized.find((q) => (q.maxBitrate ?? Infinity) <= bitrate) ??
    sized[sized.length - 1];
  return match ? { width: match.maxWidth!, height: match.maxHeight! } : null;
}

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
  /** The file behind the stream as the server describes it (its bitrate and
   *  streams), for where Auto's ladder starts and what leaves it untouched. */
  source?: any;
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
    source: nowPlaying.serverItem?.MediaSources?.[0],
    download: dl ? String(dl.quality ?? "Original quality") : undefined,
  };
}

/** Label for the quality menus' row that plays the downloaded file. */
export function downloadedLabel(quality: string): string {
  return `Downloaded · ${quality}`;
}

/**
 * Restart what's playing as a stream at a new bitrate, keeping the position:
 * a cut. From a downloaded file this is how streaming starts: the file's
 * server item is fetched if playback didn't begin from one.
 *
 * A rung picked by hand (the Quality card, mpv's own menu) comes through
 * here and is cut over: the person asked, and a spinner at once says so,
 * where a hand-over would look like nothing happening for ten seconds. Auto's
 * own moves go through `moveQuality`, which hands over when it can.
 */
export async function switchQuality(maxBitrate?: number, meta: StartMeta = {}): Promise<void> {
  // A move asked for while another is being readied takes its place.
  overtakeReadying();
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
  overtakeReadying();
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

// ---------- Handing a quality move over ----------
// Auto's own moves. The rules and the reasons are in handover.ts; this is the
// part that holds the state: one readying at a time, and every other way a
// stream can start (`playItem`, `playLocal`, `playChannelUrl`,
// `playSyncTest`, `switchQuality`, `switchToDownload`, Auto turned off) takes
// its place with `overtakeReadying`, so a stream made ready for a move nobody
// wants any more is never loaded and its encode is stopped.

/**
 * Whether Auto's moves are handed over. On unless `"auto_hand_over": false`
 * is written into config.json (no control in Settings): the switch back to
 * cutting over on every move, for a machine or a server the hand-over
 * misbehaves on.
 */
export function handOverEnabled(): boolean {
  return api.getConfig()?.auto_hand_over !== false;
}

/**
 * Whether a readied stream is swapped to in a second player rather than
 * loaded into the one playing. On unless `"auto_two_players": false` is
 * written into config.json (the backend reads the same key).
 */
export function twoPlayersEnabled(): boolean {
  return api.getConfig()?.auto_two_players !== false;
}

/** A stream being made ready for a move, while the old one plays on. */
interface Readying {
  /** What was playing when the move was asked for, and still must be. */
  np: NowPlaying;
  maxBitrate: number;
  climb: boolean;
  meta: StartMeta;
  audio: StreamOptions["audio"];
  began: number;
  /** The new stream, once the server has been asked for it. */
  src: api.PlaybackSource | null;
  /** Its segments are there: `encode` is what `primeEncode` came to. */
  ready: boolean;
  encode: Extract<Primed, { from: number }> | null;
  /** The second player on it (`ReadyingLook.standby`). */
  standby: "none" | "liningUp" | "failed";
  /** Out of time with the second player still lining up: it has been told to
   *  stop, and the stream is loaded once it has. */
  cutting: boolean;
  /** Ended with the second player still lining up: what the move is called
   *  if the swap turns out not to have been made. */
  ending: MoveOutcome | null;
  /** The last look at the picture, for telling a jump from playing on. */
  lastPosition: number;
  lastAt: number;
  /** Decided, one way or another: nothing more is done about it. */
  over: boolean;
  /** Decided by loading or swapping to its stream: the encode is the one
   *  playing. */
  loaded: boolean;
  settle: (outcome: MoveOutcome) => void;
  fail: (e: unknown) => void;
}

let readying: Readying | null = null;
/** The stream a hand-over made ready, for the `playItem` that loads it. */
let readied: { itemId: string; maxBitrate: number; src: api.PlaybackSource; at: Encode["at"] } | null = null;
/** How long the last readying took, in seconds, for `handOverLead`. */
let lastLineUp: number | null = null;
/** The readying whose `player_hand_over` has not answered yet. The backend
 *  runs one at a time, and until it answers the swap may have been made. */
let inBackend: Readying | null = null;
/** How long the last second player took to line up, in seconds. */
let lastStandbyLineUp: number | null = null;
/** The picture at the last status tick; null with nothing playing. */
let picture: Picture | null = null;
/** Whether the stream playing has shown a moving picture since it opened:
 *  `pictureFrom` is where it stood at its first tick. */
let pictureOf: NowPlaying | null = null;
let pictureFrom = 0;
let pictureMoving = false;

function handOverLog(msg: string): void {
  invoke("ui_log", { msg: `hand-over: ${msg}` }).catch(() => {});
}

/** Stop the encode of a stream that was readied and will not be played. */
function releaseStream(src: api.PlaybackSource | null): void {
  if (src?.playMethod === "Transcode") void api.stopEncode(src.playSessionId);
}

function cancelHandOver(): void {
  invoke("player_hand_over_cancel").catch(() => {});
}

/**
 * End a readying without loading its stream. With the second player lining up
 * the backend is told to give up (unless it will see why for itself:
 * `cancel`), and what came of the move is settled when it answers
 * (`lineUp`). The swap may just have been made, and then the readied stream
 * is the one playing; and a player still reading a stream whose encode is
 * stopped would start another.
 */
function endReadying(r: Readying, outcome: MoveOutcome, cancel = true): void {
  if (r.over) return;
  r.over = true;
  if (readying === r) readying = null;
  if (inBackend === r) {
    r.ending = outcome;
    if (cancel) cancelHandOver();
    return;
  }
  releaseStream(r.src);
  handOverLog(`${outcome} after ${Math.round((Date.now() - r.began) / 100) / 10} s; the stream playing stays`);
  r.settle(outcome);
}

/** Something else is being started: a readying gives way to it. */
function overtakeReadying(): void {
  if (readying) endReadying(readying, "overtaken");
  // Whoever asked for the move is told before the next stream starts, not
  // when the backend answers. (Told once: a later word changes nothing.)
  if (inBackend?.ending) inBackend.settle("overtaken");
}

/** The viewer paused, jumped or stopped: the move being readied is dropped. */
function dropReadying(cancel = true): void {
  if (readying) endReadying(readying, "dropped", cancel);
}

/** The stream made ready for this start, if it is for this start. */
function takeReadied(itemId: string, maxBitrate: number | undefined): typeof readied {
  const r = readied;
  readied = null;
  // It is handed over in the same breath as the start it is for
  // (`loadReadied`), so anything else found here is not for this start.
  if (r && (r.itemId !== itemId || r.maxBitrate !== maxBitrate)) releaseStream(r.src);
  return r && r.itemId === itemId && r.maxBitrate === maxBitrate ? r : null;
}

/** Load a readying's stream where the picture is now, and stop the old one
 *  (`player_play` does both). `outcome` is what the move is then called. */
async function loadReadied(r: Readying, outcome: "made" | "cut"): Promise<void> {
  if (r.over || !r.src) return;
  r.over = true;
  r.loaded = true;
  if (readying === r) readying = null;
  handOverLog(
    `${outcome === "made" ? "loading the readied stream" : "cutting over to it"} at ${Math.round(lastPosition)} s, ${Math.round((Date.now() - r.began) / 100) / 10} s after it was asked for`
  );
  // `playItem` takes it as its first act, before anything else can start.
  readied = { itemId: r.np.item.Id, maxBitrate: r.maxBitrate, src: r.src, at: r.encode };
  try {
    await playItem(
      r.np.item,
      { ...r.np.opts, maxBitrate: r.maxBitrate, startSeconds: lastPosition, audio: r.audio },
      { ...r.meta, stream: true, continuation: true }
    );
    r.settle(outcome);
  } catch (e) {
    r.fail(e);
  }
}

/** A step down that can't wait for a server that hasn't answered yet: the
 *  plain cut, with a request of its own. */
function cutInstead(r: Readying): void {
  r.over = true;
  if (readying === r) readying = null;
  handOverLog("out of read-ahead before the server answered; cutting over");
  switchQuality(r.maxBitrate, r.meta).then(() => r.settle("cut"), r.fail);
}

/** What `player_hand_over` answers (player/handover.rs `HandOver`). */
interface HandOverAnswer {
  outcome: "made" | "failed" | "unavailable";
  at?: number;
  lined_up_ms?: number;
  why?: string;
}

/** Answers after which the stream must not be loaded either: the viewer
 *  paused or jumped, or what the move was for has stopped playing, and
 *  loading would start it again. */
const MOOT = new Set(["paused", "jumped", "cancelled", "gone", "nothing-playing", "another-title"]);

/** Have the backend line a second player up on a readying's stream and swap
 *  to it as the picture gets there. */
async function lineUp(r: Readying, position: number): Promise<void> {
  // The one before is still being wound down: asked again at the next tick.
  if (inBackend || !r.src) return;
  const from = r.encode?.from ?? 0;
  const target = standbyTarget(position, r.encode?.opens ?? from, lastStandbyLineUp);
  r.standby = "liningUp";
  inBackend = r;
  let answer: HandOverAnswer;
  try {
    answer = await invoke<HandOverAnswer>("player_hand_over", {
      req: {
        play: playRequest(r.np.item, r.src, { startSeconds: target, live: false, primed: { at: r.encode } }),
        target,
        floor: from,
        eager: !r.climb,
      },
    });
  } catch (e: any) {
    answer = { outcome: "unavailable", why: String(e?.message ?? e) };
  }
  inBackend = null;
  if (typeof answer.lined_up_ms === "number") lastStandbyLineUp = answer.lined_up_ms / 1000;
  if (answer.outcome === "made") return swapped(r, answer.at);
  r.standby = "failed";
  if (r.over) {
    releaseStream(r.src);
    handOverLog(`${r.ending} with the second player ${answer.why}; the stream playing stays`);
    r.settle(r.ending ?? "dropped");
    return;
  }
  const why = answer.why ?? "";
  if (r.cutting && why === "cancelled") return loadReadied(r, "cut");
  if (MOOT.has(why)) return endReadying(r, "dropped");
  handOverLog(`no swap (${why}); the readied stream will be loaded instead`);
  if (r.cutting) return loadReadied(r, "cut");
  if (picture) lookAtReadying(r, picture);
}

/**
 * The backend has swapped to a readying's stream: everything `playItem` notes
 * about a stream it starts is noted for this one. Called at the swap itself
 * (`player-handover`) and again when the command answers, a second or so
 * later, once the old player has gone; the first does it.
 */
function swapped(r: Readying, at: number | undefined): void {
  if (r.loaded) return;
  r.over = true;
  r.loaded = true;
  if (readying === r) readying = null;
  // Something else has been started since, and is about to replace it, or
  // playback has stopped. The backend reports the stream stopped then.
  if (nowPlaying !== r.np || !picture) {
    r.settle(r.ending ?? "overtaken");
    return;
  }
  const np = r.np;
  handOverLog(`swapped to ${r.maxBitrate}, ${Math.round((Date.now() - r.began) / 100) / 10} s after it was asked for`);
  np.opts = {
    ...np.opts,
    maxBitrate: r.maxBitrate,
    startSeconds: at ?? lastPosition,
    audio: r.audio ?? transcodeAudio(np.item),
  };
  np.source = r.src ?? undefined;
  // Whether this one shows a picture is watched afresh. Its tracks are not
  // chosen afresh: the backend carried the choice over.
  pictureWatch = null;
  tracksApplied = true;
  // The same title goes on: `handedOver` says there was no stop, so nothing
  // that waits for a picture, or puts the player's mode back, has to.
  document.dispatchEvent(
    new CustomEvent("aquarium-player-started", {
      detail: { inherited: !!r.meta.inherited, continuation: true, handedOver: true },
    })
  );
  r.settle("made");
}

/** Decide about a readying with the picture as it is now. */
function lookAtReadying(r: Readying, st: Picture): void {
  if (r.over) return;
  const t = Date.now();
  const verdict = readyingVerdict(
    { climb: r.climb, ready: r.ready, opens: r.encode?.opens ?? null, standby: r.standby, forMs: t - r.began, lastPosition: r.lastPosition, sinceLastMs: t - r.lastAt },
    st
  );
  r.lastPosition = st.position;
  r.lastAt = t;
  if (verdict === "lineUp") void lineUp(r, st.position);
  else if (verdict === "load") void loadReadied(r, "made");
  else if (verdict === "cut") {
    if (inBackend === r) {
      // Not under a swap that may be happening: once it has answered.
      if (!r.cutting) cancelHandOver();
      r.cutting = true;
    } else if (r.src) void loadReadied(r, "cut");
    else cutInstead(r);
  } else if (verdict === "giveUp") endReadying(r, "givenUp");
  else if (verdict === "drop") endReadying(r, "dropped");
}

/** Ask the server for a readying's stream at `place` and start its encode. */
async function makeReady(r: Readying, place: number): Promise<void> {
  const item = r.np.item;
  let src: api.PlaybackSource;
  try {
    const ceiling = copiesUpTo(item, r.maxBitrate);
    src = await api.resolvePlayback(item.Id, {
      maxBitrate: r.maxBitrate,
      forceTranscode: true,
      copiesUpTo: ceiling,
      sizeCap: sizeCapFor(ceiling ?? r.maxBitrate),
      startTicks: Math.floor(place * 10_000_000),
      audio: r.audio,
    });
  } catch (e: any) {
    // A move of Auto's own the server couldn't be asked for: nobody is
    // waiting on it, and the stream playing plays on.
    if (!r.over) handOverLog(`the server didn't answer: ${e?.message ?? e}`);
    endReadying(r, "notMade");
    return;
  }
  if (r.over) return releaseStream(src);
  r.src = src;
  // The file itself: there is no encode to make ready.
  if (src.playMethod !== "Transcode") return void loadReadied(r, "cut");
  const primed = await primeEncode(src.url, place, () => !r.over);
  if (r.over) {
    // Given up with a request still out, which may have started the encode
    // after it was stopped: stopped again.
    if (!r.loaded) releaseStream(src);
    return;
  }
  if ("failed" in primed) {
    handOverLog(`the new stream couldn't be readied (${primed.failed})`);
    // A segment unanswered is the line or the server struggling: a climb is
    // not made into that. Anything else is cut over, as moves used to be.
    if (r.climb && primed.failed === "segment") endReadying(r, "givenUp");
    else void loadReadied(r, "cut");
    return;
  }
  r.ready = true;
  r.encode = primed;
  lastLineUp = (Date.now() - r.began) / 1000;
  handOverLog(`ready in ${Math.round(lastLineUp * 10) / 10} s, from ${Math.round(primed.from)} s`);
  if (picture) lookAtReadying(r, picture);
}

/**
 * A quality move of Auto's own (adaptive.ts): handed over when the picture
 * is playing with read-ahead in hand (`canHandOver`), cut over as
 * `switchQuality` does otherwise, or with the hand-over switched off.
 *
 * Handed over, the stream playing plays on while the new one is asked for a
 * little ahead of the picture, its encode started and a second player lined up
 * on it (or, without one, the stream loaded); the promise is settled
 * only when the move has come to something, which can be most of a minute
 * later. `made` and `cut` mean the new stream has started (and announced
 * itself with `aquarium-player-started`); every other outcome means it has
 * not, and the caller is told why. Rejects, as `switchQuality` does, when a
 * stream that was loaded didn't play.
 */
export async function moveQuality(
  maxBitrate: number | undefined,
  meta: StartMeta,
  move: { climb: boolean }
): Promise<MoveOutcome> {
  const np = nowPlaying;
  const st = picture;
  if (
    !handOverEnabled() ||
    !np ||
    np.isLocal ||
    np.opts.live ||
    maxBitrate === undefined ||
    !st ||
    !canHandOver(st, pictureMoving && pictureOf === np)
  ) {
    await switchQuality(maxBitrate, meta);
    return "cut";
  }
  // A second move takes the first one's place.
  overtakeReadying();
  const lead = handOverLead(st.runway, lastLineUp);
  const place = st.position + lead;
  handOverLog(
    `${move.climb ? "climb" : "step down"} to ${maxBitrate}: asking at ${Math.round(place)} s, ${Math.round(lead * 10) / 10} s ahead with ${Math.round(st.runway)} s read ahead`
  );
  return new Promise<MoveOutcome>((settle, fail) => {
    const r: Readying = {
      np,
      maxBitrate,
      climb: move.climb,
      meta,
      audio: playingAudio(np),
      began: Date.now(),
      src: null,
      ready: false,
      encode: null,
      standby: twoPlayersEnabled() ? "none" : "failed",
      cutting: false,
      ending: null,
      lastPosition: st.position,
      lastAt: Date.now(),
      over: false,
      loaded: false,
      settle,
      fail,
    };
    readying = r;
    void makeReady(r, place);
  });
}

/** A status tick: the picture is noted for the next move, and a readying is
 *  decided about. */
function notePicture(st: any): void {
  if (!st.active) {
    picture = null;
    pictureOf = null;
    pictureMoving = false;
  } else {
    const position = typeof st.position === "number" ? st.position : 0;
    picture = {
      active: true,
      paused: !!st.paused,
      buffering: !!st.buffering,
      position,
      runway: Math.max((st.buffered ?? 0) - position, 0),
      duration: typeof st.duration === "number" ? st.duration : 0,
    };
    if (pictureOf !== nowPlaying) {
      pictureOf = nowPlaying;
      pictureFrom = position;
      pictureMoving = false;
    } else if (!pictureMoving && !st.buffering && position > pictureFrom + 0.5) {
      pictureMoving = true;
    }
  }
  const r = readying;
  if (r) lookAtReadying(r, picture ?? { active: false, paused: false, buffering: false, position: 0, runway: 0, duration: 0 });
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
  return adaptiveWanted() && api.canTranscode();
}

/** What was chosen, whether or not the account may have it now. */
export function adaptiveWanted(): boolean {
  return localStorage.getItem(ADAPTIVE_KEY) !== "off";
}

export function setAdaptiveEnabled(on: boolean): void {
  try {
    localStorage.setItem(ADAPTIVE_KEY, on ? "on" : "off");
  } catch {
    // Quota exceeded — the setting just won't survive a restart.
  }
  // A move Auto was readying is not wanted with Auto off.
  if (!on) overtakeReadying();
  document.dispatchEvent(new CustomEvent("aquarium-adaptive-changed"));
}

/**
 * The rung every stream opens at while Quality isn't Auto; undefined is
 * Direct, the original file. The Apple app's `defaultBitrate`.
 */
export function defaultBitrate(): number | undefined {
  // Snapped: a rung saved under an older ladder (35 or 18 Mbps) is the rung
  // of the same picture size on this one, where it used to read as Direct.
  return api.canTranscode() ? snappedBitrate(Number(api.getConfig()?.default_bitrate)) : undefined;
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
  const may = api.canTranscode();
  await openUoscMenu({
    title: "Quality",
    items: [
      {
        title: `Adapt to the connection: ${auto ? "on" : "off"}`,
        ...(may ? {} : { muted: true }),
        hint: !may ? api.TRANSCODE_UNAVAILABLE : auto ? "drops a rung when the stream stalls" : "stays where you put it",
        value: may ? "script-message aquarium-adaptive toggle" : "ignore",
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
        ...(may || c.maxBitrate === undefined ? {} : { muted: true, hint: api.TRANSCODE_UNAVAILABLE }),
        value: may || c.maxBitrate === undefined ? `script-message aquarium-quality ${c.maxBitrate ?? "direct"}` : "ignore",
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
    { resume: true, maxBitrate: carriedBitrate(np, ep) },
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
        const rung = arg === "direct" ? undefined : snappedBitrate(parseInt(arg, 10));
        // With Auto off the rung picked is the one kept for the next title.
        // With Auto on it is for this stream only, and Auto stays on with the
        // pick as the line it climbs back to: this menu, unlike the Quality
        // card (which turns Auto off, as the Apple app does), has its own
        // "Adapt to the connection" switch above the rungs, and that switch
        // is what turns Auto off here. Kept that way on purpose (decided with
        // the menu, 2026-12-06; looked at again in the 2026-12-23 audit).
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
  // A stream has started: whether its picture is moving is watched afresh
  // (the ticks while it was being opened were the stream before's).
  // After a swap it never stopped.
  document.addEventListener("aquarium-player-started", (ev) => {
    if ((ev as CustomEvent).detail?.handedOver) return;
    pictureOf = null;
    pictureMoving = false;
  });
  // The swap itself, ahead of `player_hand_over`'s answer: what the bar says
  // of the stream, and what the policy counts, change with the picture.
  await listen("player-handover", (ev) => {
    const p = ev.payload as any;
    if (p?.phase === "made" && inBackend) swapped(inBackend, p.at);
  });
  await listen("player-status", (ev) => {
    const st = ev.payload as any;
    playerRunning = !!st.active;
    if (st.active && typeof st.position === "number") lastPosition = st.position;
    notePicture(st);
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
          const message = st.error ?? "The stream couldn't be opened.";
          const position = np?.isLocal ? lastPosition || localStart : lastPosition;
          lastPosition = 0;
          lastTracks = [];
          if (np && streamInstead(np, position, message)) return;
          showPlaybackError(message, np, position);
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
  // Pause and a jump drop a move being readied at once, not at the next
  // status tick: loaded in between, the readied stream would start playing
  // over the pause, or where the picture was before the jump.
  // With a second player lining up the backend is left to see the pause for
  // itself: given up at the same moment, a picture it was holding would be let
  // go again after the press.
  pauseToggle: () => {
    dropReadying(false);
    return invoke("player_pause_toggle");
  },
  /**
   * Set an mpv property on the running player. Used by the settings that have
   * a visible effect you'd want to judge against the picture in front of you —
   * subtitle size, framing — so they take hold mid-episode instead of at the
   * next one. Rejects when nothing is playing; callers there simply don't care,
   * because the value is on its way to config.json either way.
   */
  setProp: (name: string, value: unknown) => mpvCommand(["set_property", name, value]),
  stop: () => {
    dropReadying();
    return invoke("player_stop");
  },
  seek: (seconds: number, absolute: boolean) => {
    dropReadying();
    return invoke("player_seek", { seconds, absolute });
  },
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
