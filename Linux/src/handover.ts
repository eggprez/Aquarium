/**
 * Handing a quality move over: the new stream is made ready on the server
 * while the old one plays on, and only then swapped to.
 *
 * A move used to be a cut (`switchQuality` in playback.ts): the stream was
 * stopped and the new one started, so the picture stood still for the
 * server's encoder start and the first segment's download on every move. An
 * early step down, made because the read-ahead was running low, threw away
 * the read-ahead it was made to protect; a climb interrupted a picture that
 * was playing fine.
 *
 * The server is asked for the new stream at a place a little ahead of the
 * picture, and its encode is started from this side (`primeEncode`). Once the
 * segments mpv will ask for are there, the backend opens the stream in a
 * second player, paused behind the picture, and swaps to it as the picture
 * reaches it (`player_hand_over`, player/handover.rs; the Apple TV's
 * `MPVStandby`): no stop at all. Where that can't be done (picture in picture,
 * `"auto_two_players": false`) or comes to nothing, the one player is
 * reloaded onto the readied stream instead: a short stop, but with the wait
 * for the server taken out of it.
 *
 * What the priming has to know about Jellyfin, each learnt the hard way on
 * the Apple app (`EncodePrimer.swift`):
 * - It starts a wasted encode at the top of the film if an fMP4 stream's
 *   initialisation file is asked for before any segment.
 * - A segment from before the encode's first one starts the encode over.
 * - It files an encode by the User-Agent that asked for it, among other
 *   things: mpv has to give the same one, or it gets an encode of its own
 *   beside the primed one (`PRIMER_USER_AGENT`).
 * - It stops an encode nobody has read for about a minute, so the readying
 *   has a limit, and the old stream is read and reported until the swap.
 *
 * And about mpv: its HLS reader fetches a playlist's first two segments
 * whatever the place it is then sent to (measured on the Apple app,
 * 2026-12-10). So those two are asked for first, and then the place: the
 * server keeps the segments an encode has finished when it starts the encode
 * over somewhere else, so mpv's first two requests are answered from the
 * server's disk and its jump to the place lands in the running encode. And
 * sent to a place it starts from the first keyframe after it, so mpv is sent
 * back a little and decodes up to the place (`reachBack`): never to before the
 * encode's start, so a stream opens exactly from the second segment
 * of its encode on (`primePlan`'s `opens`).
 *
 * The decisions are pure functions (`handOverLead`, `canHandOver`,
 * `primePlan`, `standbyTarget`, `readyingVerdict`), tested without mpv in
 * tests/unit/handover.test.ts; playback.ts `moveQuality` runs them.
 */
import { invoke } from "@tauri-apps/api/core";

/** The furthest ahead of the picture a replacement stream is asked for (the
 *  Apple app's `PlayerModel.handoverLead`). */
export const HAND_OVER_LEAD = 12;
/** And the nearest. */
export const HAND_OVER_LEAD_FLOOR = 4;
/** Where it is asked for before any readying has been timed. */
export const HAND_OVER_LEAD_UNTIMED = 10;
/** How long a climb's new stream is given to be ready (the Apple app's
 *  `handoverLimit`). Past it the climb is given up: the stream playing is
 *  the one the line carries, so it stays. */
export const CLIMB_LIMIT = 30_000;
/**
 * The read-ahead a step down is made with in hand, in seconds: the policy's
 * early step down acts once the read-ahead would be empty inside this
 * (adaptive.ts `noteRunway`), and the player gives a step down's new stream
 * this long to be ready before cutting over. One figure for both, so the
 * policy never asks for a move the player has no time to hand over. The
 * Apple app's figure for its mpv engine (20 s on AVPlayer): mpv's reader
 * fetches a playlist's first two segments before the place, so a new stream
 * takes it longer to line up.
 */
export const HAND_OVER_RUNWAY = 40;
/** Read-ahead under this, in seconds, has run out for the purposes of a
 *  move: a step down cuts over now, a climb is given up. */
export const RUN_DRY = 2;
/** A title this near its end is not handed over (the Apple app's rule in
 *  `PlayerModel.play`). */
export const END_CLEARANCE = 30;
/** Position running this far ahead of the clock between two looks is a jump
 *  (the policy's `SEEK_JUMP`). */
export const SEEK_JUMP = 5;
/** How many segments before the place the encode is started: mpv is sent to
 *  where the picture is when the swap is made, and that can be a little
 *  short of the place. */
export const PRIME_LEAD_SEGMENTS = 1;
/** How many of a playlist's first segments mpv's reader fetches whatever the
 *  place. */
export const READER_FIRST_SEGMENTS = 2;
/**
 * The User-Agent the priming asks with, and mpv is told to use for a stream
 * that was primed. mpv's own default, written out: said by both sides rather
 * than left to what one build of mpv happens to send.
 */
export const PRIMER_USER_AGENT = "libmpv";

/**
 * How far ahead of the picture a replacement stream is asked for (the Apple
 * app's `handoverLead(runway:lastLineUp:)`): as near as it can be ready by —
 * what the last one took, in seconds, and a little — and inside the
 * read-ahead in hand, which is the time there is to ready it in.
 */
export function handOverLead(runway: number, lastLineUp: number | null): number {
  const expected = Math.min(
    Math.max(lastLineUp != null ? lastLineUp + 2 : HAND_OVER_LEAD_UNTIMED, HAND_OVER_LEAD_FLOOR + 1),
    HAND_OVER_LEAD
  );
  if (!(runway > 0)) return expected;
  return Math.min(expected, Math.max(runway - 2, HAND_OVER_LEAD_FLOOR));
}

/** How far ahead of the picture the second player is opened: at the nearest,
 *  at the furthest, and before any has been timed. */
export const STANDBY_LEAD_FLOOR = 3;
export const STANDBY_LEAD = 10;
export const STANDBY_LEAD_UNTIMED = 5;
/** And how far past the first place it can be opened at, at the least. */
export const STANDBY_CLEAR = 0.5;

/**
 * Where the second player is opened on a readied stream: far enough ahead
 * that it is ready by the time the picture gets there (what the last one
 * took, in seconds, and a little), and never before the first place it can be
 * opened at exactly (`primePlan`).
 */
export function standbyTarget(position: number, opens: number, lastStandbyLineUp: number | null): number {
  const lead =
    lastStandbyLineUp == null
      ? STANDBY_LEAD_UNTIMED
      : Math.min(Math.max(lastStandbyLineUp + 2, STANDBY_LEAD_FLOOR), STANDBY_LEAD);
  return Math.max(opens + STANDBY_CLEAR, position + lead);
}

/**
 * How far before `start` to send mpv's reader, in seconds, for the stream to
 * open at `start` and not at the keyframe after it, which skipped up to seven
 * seconds of the film. One segment back finds the keyframe before; further
 * would fetch more than is needed, on a line that may have nothing to spare.
 * Never to before the encode's start: that would start it over, as would its
 * very start, for which mpv asks for the segment before.
 */
export function reachBack(start: number, encode: { from: number; longest: number }): number {
  const first = encode.from > 0 ? encode.from + 0.1 : 0;
  return Math.max(Math.min(start - first, encode.longest), 0);
}

/** The picture as a status tick describes it. Times are seconds. */
export interface Picture {
  active: boolean;
  paused: boolean;
  buffering: boolean;
  position: number;
  /** Seconds read ahead of the picture. */
  runway: number;
  duration: number;
}

/**
 * Whether a move made now may be handed over rather than cut: the picture is
 * moving (`moving`: it has shown since the stream opened), with read-ahead
 * in hand, and not near the end. A stream still opening, stalled or paused
 * is cut over as before: there is nothing playing to keep.
 */
export function canHandOver(p: Picture, moving: boolean): boolean {
  return (
    p.active &&
    moving &&
    !p.paused &&
    !p.buffering &&
    p.position > 1 &&
    p.duration > 0 &&
    p.position + HAND_OVER_LEAD < p.duration - END_CLEARANCE &&
    p.runway >= HAND_OVER_LEAD_FLOOR
  );
}

// ---------- The playlist, and what to ask of it ----------

export interface Segment {
  uri: string;
  /** Where it starts in the film, in seconds. */
  start: number;
  length: number;
}

/** A playlist's variants (a master) or its segments (a variant), as written. */
export function parsePlaylist(text: string): { variants: string[]; segments: Segment[] } {
  const variants: string[] = [];
  const segments: Segment[] = [];
  let length: number | null = null;
  let variantNext = false;
  let elapsed = 0;
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) continue;
    if (line.startsWith("#EXTINF:")) {
      const n = parseFloat(line.slice(8));
      length = Number.isFinite(n) && n > 0 ? n : null;
    } else if (line.startsWith("#EXT-X-STREAM-INF")) {
      variantNext = true;
    } else if (!line.startsWith("#")) {
      if (variantNext) {
        variants.push(line);
        variantNext = false;
      } else if (length != null) {
        segments.push({ uri: line, start: elapsed, length });
        elapsed += length;
        length = null;
      }
    }
  }
  return { variants, segments };
}

/**
 * The segments to ask the server for, in order, to have a stream ready for
 * mpv at `place`: the first two (see the header), then the one a little
 * before the place, which is where the encode is left running. `from` is
 * where that one starts: mpv sent to anywhere from there on finds the encode
 * ahead of it; sent to before it, the server would start the encode over.
 * `opens` is the first place mpv can be opened at exactly: the start of the
 * segment after. Its reader takes the first keyframe after where it is sent,
 * and can't be sent to before the encode's own first one. Near the top of the
 * film the first two are the place, and the encode runs on from them. Null for
 * a playlist with no segments.
 */
export function primePlan(segments: Segment[], place: number): { uris: string[]; from: number; opens: number; longest: number } | null {
  if (!segments.length) return null;
  const longest = segments.reduce((most, s) => Math.max(most, s.length), 0);
  let at = segments.findIndex((s) => place < s.start + s.length);
  if (at < 0) at = segments.length - 1;
  at = Math.max(at - PRIME_LEAD_SEGMENTS, 0);
  const first = segments.slice(0, READER_FIRST_SEGMENTS);
  if (at < READER_FIRST_SEGMENTS) return { uris: first.map((s) => s.uri), from: 0, opens: 0, longest };
  return {
    uris: [...first.map((s) => s.uri), segments[at].uri],
    from: segments[at].start,
    opens: (segments[at + 1] ?? segments[at]).start,
    longest,
  };
}

interface StreamAnswer {
  status: number;
  /** The address that answered, after any redirect. */
  url?: string | null;
  /** The body, for a playlist; never for a segment. */
  text?: string | null;
}

/** What `primeEncode` came to: where the encode runs from and where it can be
 *  opened from, with its longest segment (`primePlan`), or why not. */
export type Primed =
  | { from: number; opens: number; longest: number }
  /** The playlist couldn't be had or read (no answer, more than one variant,
   *  no segments): this stream can't be readied from here at all, and the
   *  move is made as a cut, as every move used to be. */
  | { failed: "playlist" }
  /** A segment wasn't answered: the server or the line is struggling now. */
  | { failed: "segment" };

/**
 * Start the server's encode of the stream at `url` (its master playlist) for
 * mpv to open at `place`, and wait for it: resolves with where the encode
 * runs from once every segment of `primePlan` has been answered. `alive` is
 * asked before each request: a readying given up asks for nothing more (and
 * what this then resolves with is not read).
 *
 * The requests are made by the backend (`jf_stream_get`, server.rs
 * `stream_get`): it holds the token, and the page can neither send it nor
 * choose a User-Agent. One byte of each segment is asked for; answered is
 * enough, and the backend reads no more of it.
 */
export async function primeEncode(url: string, place: number, alive: () => boolean = () => true): Promise<Primed> {
  const get = (address: string, range?: string): Promise<StreamAnswer> =>
    invoke<StreamAnswer>("jf_stream_get", { url: address, range: range ?? null, userAgent: PRIMER_USER_AGENT });
  const ok = (a: StreamAnswer): boolean => a.status >= 200 && a.status < 300;
  let base = url;
  let plan: ReturnType<typeof primePlan>;
  try {
    let answer = await get(url);
    if (!ok(answer) || typeof answer.text !== "string") return { failed: "playlist" };
    base = answer.url || url;
    let list = parsePlaylist(answer.text);
    if (!list.segments.length) {
      // More than one variant, and which mpv takes is its own choice.
      if (list.variants.length !== 1 || !alive()) return { failed: "playlist" };
      const variant = new URL(list.variants[0], base).href;
      answer = await get(variant);
      if (!ok(answer) || typeof answer.text !== "string") return { failed: "playlist" };
      base = answer.url || variant;
      list = parsePlaylist(answer.text);
    }
    plan = primePlan(list.segments, place);
  } catch {
    return { failed: "playlist" };
  }
  if (!plan) return { failed: "playlist" };
  try {
    for (const uri of plan.uris) {
      if (!alive()) return { failed: "segment" };
      if (!ok(await get(new URL(uri, base).href, "bytes=0-0"))) return { failed: "segment" };
    }
  } catch {
    return { failed: "segment" };
  }
  return { from: plan.from, opens: plan.opens, longest: plan.longest };
}

// ---------- While a stream is being readied ----------

/** What to do about a readying at a status tick. */
export type Verdict =
  /** Nothing yet. */
  | "wait"
  /** The new stream is ready: have a second player line up on it. */
  | "lineUp"
  /** The new stream is ready, there is no second player for it, and the
   *  picture is at its place: load it. */
  | "load"
  /** A step down that can wait no longer: load what there is now, as a cut. */
  | "cut"
  /** A climb whose stream was not ready in time, or whose line fell as it
   *  began: the old stream plays on and the rung is held off. */
  | "giveUp"
  /** The viewer did something else (paused, jumped, stopped): the move is
   *  dropped, and nothing was learnt about the line. */
  | "drop";

/** A readying, as far as deciding about it goes. */
export interface ReadyingLook {
  climb: boolean;
  /** The new stream's segments have all been answered. */
  ready: boolean;
  /** The first place it can be opened at, once ready (`primePlan`). */
  opens: number | null;
  /** The second player: not asked for yet, lining up behind the picture, or
   *  not to be had for this move, which is then made by a reload. */
  standby: "none" | "liningUp" | "failed";
  /** How long the readying has run, in milliseconds. */
  forMs: number;
  /** The position at the look before this one, and how long ago that was. */
  lastPosition: number;
  sinceLastMs: number;
}

/**
 * The rules, in the order they are asked:
 * - Stopped, paused or jumped: dropped. The place chosen is no longer where
 *   the picture is going, and a paused picture needs no move; the server
 *   would stop an encode left waiting.
 * - The old stream stalled or ran out of read-ahead, or the limit passed: a
 *   step down cuts over now (it can only do better than the stream that ran
 *   out), a climb is given up (the line it was made on is gone). But a step
 *   down that runs dry with a second player lining up waits: the backend
 *   holds the old picture on its last frame and swaps the moment the new
 *   stream can play, or says within seconds that it can't.
 * - Ready: a second player is lined up on it. Without one it is loaded, once
 *   the picture has reached the first place it can be opened at. Before that
 *   mpv would skip ahead to there, or ask for a segment from before the encode,
 *   which starts it over.
 */
export function readyingVerdict(look: ReadyingLook, st: Picture): Verdict {
  if (!st.active || st.paused) return "drop";
  const moved = st.position - look.lastPosition;
  if (moved - look.sinceLastMs / 1000 > SEEK_JUMP || moved < -1) return "drop";
  const late = look.forMs >= (look.climb ? CLIMB_LIMIT : HAND_OVER_RUNWAY * 1000);
  const dry = st.buffering || st.runway < RUN_DRY;
  if (late || (dry && (look.climb || look.standby !== "liningUp"))) return look.climb ? "giveUp" : "cut";
  if (!look.ready) return "wait";
  if (look.standby === "none") return "lineUp";
  if (look.standby === "failed" && (look.opens == null || st.position >= look.opens)) return "load";
  return "wait";
}

/** How a move asked of the player ended (playback.ts `moveQuality`). */
export type MoveOutcome =
  /** Handed over: readied behind the picture, then swapped to or loaded. */
  | "made"
  /** Cut over, as every move used to be. */
  | "cut"
  /** A climb given up; the old stream plays on. */
  | "givenUp"
  /** The server couldn't be asked for the stream; the old one plays on. */
  | "notMade"
  /** Dropped for a pause, a jump or the end; the old stream, if any, plays on. */
  | "dropped"
  /** Something else was started first: another title, a pick, a soundtrack. */
  | "overtaken";
