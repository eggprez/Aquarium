/**
 * Adaptive quality: move the stream down a rung when the connection or the
 * machine stops keeping up, and back up when it recovers.
 *
 * mpv reports when it stalls for cache, how many frames it has thrown away,
 * and (while its cache fills flat out) how fast the line is reading; the
 * backend forwards all three; `switchQuality` restarts the stream at another
 * bitrate from the same position. This is what watches them. The policy is
 * the Apple app's `AdaptiveQuality` (1.7), thresholds included.
 *
 * Three rules move it down: repeated stalls, or one long one; frames being
 * dropped, which buffering can't fix; and, before either, a read-ahead that
 * keeps shrinking while less arrives than the stream needs — caught while
 * there is still picture in hand. A stall steps straight down to the rung the
 * measured line carries rather than one at a time. Going up, with the speed
 * check on, a short check after a clean minute and a quarter says how far the
 * line can climb; without it a long clean stretch climbs one rung blind. A
 * rung that failed on the way up is held off for five minutes, then ten, then
 * twenty: long enough not to spend the evening rediscovering it, short enough
 * that a line that lurched once isn't held at 480p for the rest of the film.
 * A change of network starts the checks over.
 */
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { toast } from "./ui";
import * as api from "./api";
import { ThroughputEstimator } from "./throughput";
import {
  getQualityState,
  autoTopBitrate,
  autoTopCeiling,
  COPY_MARGIN,
  isAdaptiveEnabled,
  QUALITY_CHOICES,
  speedCheckEnabled,
  switchQuality,
  switchToDownload,
} from "./playback";

// QUALITY_CHOICES runs best-first: index 0 is Direct Play, the last entry is
// the smallest stream on offer. "Down" is therefore towards a higher index.
const LOWEST = QUALITY_CHOICES.length - 1;

/** Stalls this close together mean the stream, not a blip. */
const STALL_WINDOW = 60_000;
const STALLS_TO_DROP = 2;
/** One stall this long is damning on its own — nobody waits it out twice. */
const LONG_STALL = 8_000;
/** Every stream buffers as it opens; that isn't evidence of anything. */
const STARTUP_GRACE = 15_000;
/** After a switch of our own, say nothing until the new stream has settled. */
const SWITCH_COOLDOWN = 45_000;
/** A rung picked by hand in the player is left alone for this long. The
 *  first stretch of a fresh transcode is rough however good the line is;
 *  judged on that, a deliberate move up the ladder was walked straight back
 *  down, which is overruling the person watching. */
const MANUAL_GRACE = 90_000;
/** A seek empties the cache, so the stall that follows is our own doing.
 *  Counted from the seek, and again from when the picture comes back after
 *  it: the buffer is still thin for a while once it does. */
const SEEK_GRACE = 12_000;
/** The refill a seek causes isn't judged a long stall unless it runs this
 *  long. On a transcode every jump outside the buffer waits for the server to
 *  restart the encode; timed against the 8 s limit, skipping dropped the
 *  quality. */
const SEEK_REFILL_LIMIT = 30_000;
/** Position running this far ahead of the clock between two status ticks is a
 *  jump, whoever made it (mpv's own keys and the uosc overlay seek without
 *  telling the frontend). Measured against elapsed time rather than as a bare
 *  delta: a stalled stream stands still while the clock moves, and that must
 *  not read as a seek — it's the very thing being watched for. */
const SEEK_JUMP = 5;
/** Dropped frames are counted per window rather than in total: a handful over
 *  an hour is normal, the same number in twenty seconds is a slideshow. */
const DROP_WINDOW = 20_000;
const DROPS_TO_DROP = 120;
/** Read-ahead that counts as comfortable, in seconds of video. */
const HEALTHY_RUNWAY = 12;
/** Without speed checks, how long it has to stay comfortable before trying a
 *  better rung. */
const UPSHIFT_AFTER = 5 * 60_000;
/** A stall this soon after moving up means the rung is out of reach. */
const UPSHIFT_PROBATION = 90_000;
/** How long a rung that failed that way is held off: longer each time. */
const HOLD_TIMES = [5 * 60_000, 10 * 60_000, 20 * 60_000];

// The early step down: a read-ahead running out with the picture still
// moving. Down by DRAIN_BY or more over at least DRAIN_SETTLE, less arriving
// than DRAIN_DEFICIT of what the stream needs, and either under LOW_RUNWAY
// seconds or falling fast enough to be empty inside HAND_OVER_RUNWAY — so a
// seek's thin buffer or a server slow to start a segment doesn't count. And
// a read-ahead that never gets off the floor: under LOW_RUNWAY for LOW_STUCK
// straight, on a line without REFILL_MARGIN over what the stream needs.
const LOW_RUNWAY = 10;
const DRAIN_BY = 2;
const DRAIN_SETTLE = 5_000;
const HAND_OVER_RUNWAY = 20;
const DRAIN_DEFICIT = 1.0;
const LOW_STUCK = 20_000;
const REFILL_MARGIN = 1.2;

// The checked climb. A clean CHECK_AFTER asks for a check; one that finds no
// room waits longer each time before asking again.
const CHECK_AFTER = 75_000;
const CHECK_BACKOFF = [120_000, 240_000, 480_000, 600_000];
/** A reading of the stream's own this young can stand in for a check. */
const FREE_READING_FRESH = 120_000;
/** A check waits for mpv to stop fetching, so it has the line to itself — or
 *  this long, on a line that never goes quiet. */
const CHECK_QUIET_WAIT = 20_000;
/** Bytes asked for; the backend reads only a second or three of them. */
const CHECK_BYTES = 8_000_000;
/** The share of a measured speed a stream is allowed (Apple's
 *  `SpeedCheck.headroom`, Linux's `BITRATE_PROBE_SAFETY`). */
const HEADROOM = 0.7;
/** How long a check's figure is believed for sizing a step down. */
const CHECK_MEMORY = 4 * 3600_000;
/** A stream this policy stepped down to that still has no picture after this
 *  long is itself too big for the line: one rung wasn't enough. */
const SLOW_OPENING = 25_000;
/** Network changes closer together than this are one change. */
const NETWORK_SETTLE = 5_000;

type DropReason = "stall" | "drops" | "drain" | "network";

/** Best rung the policy may climb back to — the one the user asked for. */
let ceiling = 0;
/** The smallest rung that still sends this stream's file untouched (its cap at
 *  or above the source's own bitrate): every rung from Direct Play down to it
 *  is the same stream, so it is read as this rung. */
let untouched = 0;
/** The best rung Auto may be at: the transcode at the file's own size
 *  (`autoTopBitrate`). Nothing climbs past it to the original. */
let top = 0;
/** What the top stream takes off the line where that is more than its rung —
 *  a heavy file whose own picture is copied (`autoTopCeiling`). Nothing climbs
 *  to the top on a line that can't carry it. */
let topNeed: number | null = null;
/** Whether this stream may time the line before a climb. */
let checks = false;
let failedChecks = 0;
let nextCheckAt = 0;
let hold: { index: number; until: number } | null = null;
let holds = 0;
/** The rung a check found room for, for the climb to go to. */
let climbTarget: number | null = null;
/** The rung a check after a network change found the line can carry. */
let downTarget: number | null = null;
let lastCheck: { bps: number; at: number } | null = null;

let streamStartedAt = 0;
let lastSwitchAt = 0;
/** The last switch was the policy's own climb: a stall in its cooldown is the
 *  climb failing, not a new stream settling, and counts. */
let lastSwitchWasClimb = false;
let manualUntil = 0;
let lastSeekAt = 0;
let lastPosition = 0;
let lastStatusAt = 0;
let stallTimes: number[] = [];
let stallSince = 0;
/** When the stall mpv last reported began, until it ends. */
let stallStartedAt = 0;
let healthySince = 0;
let dropSample: { at: number; frames: number } | null = null;
let lastUpshiftAt = 0;
let drainSince = 0;
let drainFrom = 0;
/** What the line was carrying as the read-ahead ran down, worked out from how
 *  fast it fell, for sizing the step that follows. mpv's readings come while
 *  its cache fills, and a cache refilling a big stream on a line that has just
 *  slowed reports from before the fall: the step went one rung down to a
 *  stream still twice what the line carried, and stalled there. */
let drainShowed: number | null = null;
let lowSince = 0;
let lowFrom = 0;
/** This stream is one the policy stepped down to; see SLOW_OPENING. */
let awaitingPicture = false;
let openPosition: number | null = null;
let slowOpeningNoted = false;
let lastDecisionWasDrop = false;
/** A switch is in flight: its own restart must not trigger another. */
let switching = false;
/** Said "this is as low as it goes" once for this stream. */
let floorNoted = false;
let wantDown = false;
let wantUp = false;
let urgentDown = false;
let lastReason: DropReason = "stall";
let checkRunning = false;
let checkWaitingSince = 0;
let lastNetworkChangeAt = 0;
/** Bumped by every stream, so a speed check outlived by its stream is dropped. */
let generation = 0;
/** The fetch state and read-ahead from the last status tick. */
let fetching = false;
let lastRunway = 0;

const throughput = new ThroughputEstimator(() => Date.now());
/** The opening probe's figure, until the stream it was taken for starts. */
let openingMeasure: { bps: number; at: number } | null = null;

const now = (): number => Date.now();

/** A bitrate that isn't one of ours (a rung from an older build, a default
 *  from Settings) is read as the rung it would snap to: the smallest at or
 *  above it, else the largest. Read as Direct Play, a "step down" from
 *  7 Mbps asked for 35. */
function rungIndex(maxBitrate?: number): number {
  if (maxBitrate == null) return 0;
  const exact = QUALITY_CHOICES.findIndex((q) => q.maxBitrate === maxBitrate);
  if (exact >= 0) return exact;
  let best = -1;
  QUALITY_CHOICES.forEach((q, i) => {
    if (q.maxBitrate != null && q.maxBitrate >= maxBitrate) {
      if (best < 0 || q.maxBitrate < QUALITY_CHOICES[best].maxBitrate!) best = i;
    }
  });
  return best >= 0 ? best : 1;
}

/** The smallest rung whose cap is at or above `source`: from Direct Play down
 *  to it, the file goes out as it is. 0 when there is no such rung or nothing
 *  says how big the file is. */
function untouchedRung(source?: number): number {
  if (!source) return 0;
  let last = 0;
  for (let i = 1; i < QUALITY_CHOICES.length; i++) {
    const cap = QUALITY_CHOICES[i].maxBitrate;
    if (cap == null || cap < source) break;
    last = i;
  }
  return last;
}

/** Where the stream playing actually sits. */
function effectiveIndex(idx: number): number {
  return Math.max(idx, untouched);
}

/** The best rung a line of `bps` carries with room to spare. */
function fittingIndex(bps: number): number {
  const budget = bps * HEADROOM;
  const top = QUALITY_CHOICES[1]?.maxBitrate ?? 0;
  if (top <= budget) return 0;
  const i = QUALITY_CHOICES.findIndex((q) => q.maxBitrate != null && q.maxBitrate <= budget);
  return i >= 0 ? i : LOWEST;
}

/** The best rung the line may climb to: the ceiling, or a held-off rung. */
function bestAllowed(): number {
  let best = Math.max(ceiling, top);
  if (hold && now() < hold.until) best = Math.max(best, hold.index);
  return best;
}

/** The rung `bps` carries, no better than the line allows. Anything that sends
 *  the file untouched is read as the best allowed. */
function target(bps: number): number {
  const fit = Math.max(fittingIndex(bps), bestAllowed());
  const goal = fit <= untouched ? bestAllowed() : fit;
  return carries(goal, bps) ? goal : Math.min(goal + 1, LOWEST);
}

/** Whether a line of `bps` carries the stream at `idx`: only ever in doubt at
 *  a top that takes more than its rung. No reading is no doubt. */
function carries(idx: number, bps: number | null): boolean {
  if (idx !== top || topNeed == null || bps == null) return true;
  return bps * HEADROOM >= topNeed;
}

/** What the line is known to carry, for sizing a step down. */
function measured(): number | null {
  const known = [throughput.estimate, lastCheck && now() - lastCheck.at < CHECK_MEMORY ? lastCheck.bps : null];
  const values = known.filter((v): v is number => typeof v === "number" && v > 0);
  return values.length ? Math.min(...values) : null;
}

/** Everything that belongs to one stream rather than to the session. */
function resetStream(): void {
  stallTimes = [];
  stallSince = 0;
  stallStartedAt = 0;
  healthySince = 0;
  dropSample = null;
  lastPosition = 0;
  lastStatusAt = 0;
  lastSeekAt = 0;
  floorNoted = false;
  drainSince = 0;
  drainShowed = null;
  lowSince = 0;
  climbTarget = null;
  downTarget = null;
  wantDown = false;
  wantUp = false;
  urgentDown = false;
  slowOpeningNoted = false;
  openPosition = null;
  checkWaitingSince = 0;
}

function resetChecks(): void {
  failedChecks = 0;
  nextCheckAt = 0;
  hold = null;
  holds = 0;
}

/**
 * The rung playing right now, or null when the policy has no business acting:
 * turned off, nothing playing, a downloaded file (no server to ask for another
 * bitrate), or live TV (restarting a live stream costs more than it saves).
 */
function currentRung(): number | null {
  if (!isAdaptiveEnabled()) return null;
  const q = getQualityState();
  if (!q || q.isLocal || q.live) return null;
  return rungIndex(q.current);
}

/** What the stream playing takes, in bits per second: the rung's cap, or the
 *  file's own rate where that is lower or there is no cap. */
function neededBitrate(): number | null {
  const q = getQualityState();
  if (!q) return null;
  const caps = [q.current, q.sourceBitrate].filter((v): v is number => typeof v === "number" && v > 0);
  return caps.length ? Math.min(...caps) : null;
}

/** True while anything recent would make a stall someone else's fault. */
function settling(): boolean {
  const t = now();
  return (
    switching ||
    t < manualUntil ||
    t - streamStartedAt < STARTUP_GRACE ||
    (t - lastSwitchAt < SWITCH_COOLDOWN && !lastSwitchWasClimb) ||
    t - lastSeekAt < SEEK_GRACE
  );
}

/** A stall that began this soon after a seek — or was under way when one was
 *  noticed — is the seek's refill rather than the connection. */
function isSeekRefill(start: number): boolean {
  return start > 0 && start < lastSeekAt + SEEK_GRACE;
}

function holdClimb(index: number): void {
  hold = { index, until: now() + HOLD_TIMES[Math.min(holds, HOLD_TIMES.length - 1)] };
  holds++;
}

/** Say what the policy just did. A toast sits on the page, which the picture
 *  covers, so the player bar is told as well (`aquarium-player-note`). A move
 *  to another stream is held in the bar until that stream shows. */
function note(text: string, kind?: "ok" | "error" | "info", move?: { up: boolean; short: string }): void {
  toast(text, kind as any);
  // A move carries which way and to what, for the bar's signal meter (the
  // Apple app's: bars filling or emptying, then the quality's short name).
  document.dispatchEvent(
    new CustomEvent("aquarium-player-note", { detail: move ? { text, hold: "move", ...move } : text })
  );
}

function log(msg: string): void {
  invoke("ui_log", { msg: `adaptive: ${msg}` }).catch(() => {});
}

function queueDown(reason: DropReason): void {
  wantDown = true;
  wantUp = false;
  lastReason = reason;
}

function queueUp(): void {
  wantUp = true;
  wantDown = false;
}

/** Make the move the policy wants, if any. */
async function act(): Promise<void> {
  if (switching) return;
  const idx = currentRung();
  if (idx === null) {
    wantDown = wantUp = urgentDown = false;
    return;
  }
  if (wantDown) {
    wantDown = false;
    const urgent = urgentDown;
    urgentDown = false;
    if (!urgent && settling()) return;
    await stepDown(lastReason, idx);
  } else if (wantUp) {
    wantUp = false;
    await stepUp(idx);
  }
}

async function stepDown(reason: DropReason, idx: number): Promise<void> {
  const canKeepUp = reason === "drops";
  // A downloaded copy can't stall on the network at all, so it beats any
  // lower rung. Nothing climbs back from it: a file on disk isn't watched.
  if (getQualityState()?.download) {
    note(
      canKeepUp
        ? "Playback can't keep up — switching to the downloaded copy"
        : "Buffering — switching to the downloaded copy",
      undefined,
      { up: false, short: "Downloaded" }
    );
    switching = true;
    try {
      if (await switchToDownload({ inherited: true, quiet: true })) return;
    } catch {
      // Fall through to the ladder.
    } finally {
      switching = false;
    }
  }

  if (idx >= LOWEST) {
    // Nothing left to give. Say so once — a picture that keeps stopping with
    // no explanation reads as a broken app rather than a struggling network.
    if (!floorNoted) {
      floorNoted = true;
      note(
        `Still struggling at ${QUALITY_CHOICES[idx].label} — the network or the server is the limit`,
        "error"
      );
    }
    return;
  }

  // Below whatever still sends the file untouched: stepping onto a rung that
  // isn't lighter than what just stalled would change nothing but the server's
  // load. Then, with a measured line, straight to the rung it carries.
  let next = Math.min(effectiveIndex(idx) + 1, LOWEST);
  if (downTarget != null) {
    next = Math.max(next, downTarget);
    downTarget = null;
  } else if (!canKeepUp) {
    const figures = [measured(), reason === "drain" ? drainShowed : null].filter((v): v is number => v != null);
    if (figures.length) next = Math.max(next, fittingIndex(Math.min(...figures)));
  }
  drainShowed = null;
  next = Math.min(next, LOWEST);
  // A stall straight after climbing means that rung is beyond this connection.
  // Hold the climb here, longer each time — but not for good.
  if (lastUpshiftAt && now() - lastUpshiftAt < UPSHIFT_PROBATION) holdClimb(next);
  lastUpshiftAt = 0;
  lastSwitchWasClimb = false;
  // A line that just fell is a different line: the waits earlier checks
  // earned don't hold.
  failedChecks = 0;
  nextCheckAt = 0;

  const label = QUALITY_CHOICES[next].label;
  const text = {
    drops: `Playback can't keep up — switching to ${label}`,
    stall: `Buffering — switching to ${label}`,
    drain: `Connection slowing — switching to ${label}`,
    network: `Network changed — switching to ${label}`,
  }[reason];
  log(`${reason}: ${QUALITY_CHOICES[idx].label} -> ${label}`);
  note(text, undefined, { up: false, short: QUALITY_CHOICES[next].short });
  switching = true;
  lastDecisionWasDrop = true;
  try {
    await switchQuality(QUALITY_CHOICES[next].maxBitrate, { inherited: true, quiet: true });
  } catch {
    note("Couldn't change quality automatically", "error");
  } finally {
    switching = false;
  }
}

async function stepUp(idx: number): Promise<void> {
  const checked = climbTarget;
  climbTarget = null;
  // Already the original file: there is nothing better to climb to.
  if (idx <= untouched) return;
  // A check says how far; blind, one rung.
  let next = checked ?? effectiveIndex(idx) - 1;
  // Every rung from here up is the original, so climb straight to the best of
  // them the line allows rather than one at a time.
  if (next <= untouched) next = bestAllowed();
  if (checked == null && !carries(next, measured())) next += 1;
  if (next >= effectiveIndex(idx) || next < bestAllowed() || next < 0) return;
  if (checked == null && settling()) return;

  const label = QUALITY_CHOICES[next].label;
  log(`climb: ${QUALITY_CHOICES[idx].label} -> ${label}`);
  note(`Connection looks steady — back to ${label}`, undefined, { up: true, short: QUALITY_CHOICES[next].short });
  switching = true;
  lastUpshiftAt = now();
  lastSwitchWasClimb = true;
  // No check is wanted until the new stream has had its own clean stretch;
  // the old one's readings would ask for the same climb again.
  nextCheckAt = now() + CHECK_AFTER;
  lastDecisionWasDrop = false;
  try {
    await switchQuality(QUALITY_CHOICES[next].maxBitrate, { inherited: true, quiet: true });
  } catch {
    // Staying put is a perfectly good outcome for a switch nobody asked for.
    lastUpshiftAt = 0;
    lastSwitchWasClimb = false;
  } finally {
    switching = false;
  }
}

// ---------- Speed checks ----------

/** Whether to time the line now, to see how far it can climb. */
function wantsSpeedCheck(idx: number): boolean {
  if (!checks || !healthySince || settling()) return false;
  const t = now();
  if (t - healthySince < CHECK_AFTER || t < nextCheckAt) return false;
  return idx > untouched && effectiveIndex(idx) > bestAllowed();
}

/** What a check found. Queues a move and returns true when there is room for
 *  one. `free` marks a reading that cost nothing — what the stream itself
 *  showed — which may save a check but never counts as a failed one.
 *  `afterNetworkChange` lets a line that can no longer carry the stream step
 *  straight down to what it can. */
function noteCheck(bps: number, idx: number, opts: { free?: boolean; afterNetworkChange?: boolean } = {}): boolean {
  const index = effectiveIndex(idx);
  const goal = target(bps);
  if (goal < index && idx > untouched && (opts.afterNetworkChange || !settling())) {
    climbTarget = goal;
    failedChecks = 0;
    nextCheckAt = 0;
    queueUp();
    return true;
  }
  if (opts.afterNetworkChange && goal > index) {
    downTarget = goal;
    urgentDown = true;
    queueDown("network");
    return true;
  }
  if (opts.free) return false;
  // No room: wait longer before asking again.
  nextCheckAt = now() + CHECK_BACKOFF[Math.min(failedChecks, CHECK_BACKOFF.length - 1)];
  failedChecks++;
  return false;
}

function maybeCheckSpeed(idx: number): void {
  if (checkRunning || !wantsSpeedCheck(idx)) {
    checkWaitingSince = 0;
    return;
  }
  const estimate = throughput.estimate;
  if (throughput.isFresh(FREE_READING_FRESH) && estimate != null) {
    const free = throughput.climbable(estimate);
    if (noteCheck(free, idx, { free: true })) {
      log(`the stream's own ${Math.round(free / 1000)} kbps has room; climbing`);
      checkWaitingSince = 0;
      void act();
      return;
    }
  }
  const t = now();
  if (!checkWaitingSince) checkWaitingSince = t;
  if (fetching && t - checkWaitingSince < CHECK_QUIET_WAIT) return;
  checkWaitingSince = 0;
  void runSpeedCheck(false);
}

/** Time the line now, mid-stream, and hand what it found to the policy. */
async function runSpeedCheck(afterNetworkChange: boolean): Promise<void> {
  checkRunning = true;
  const mine = generation;
  let bps: number | null = null;
  try {
    bps = await api.probeBandwidth(CHECK_BYTES);
  } finally {
    checkRunning = false;
  }
  const idx = currentRung();
  if (mine !== generation || idx === null) return;
  if (!bps) {
    log("speed check mid-stream: no answer");
    // This stream climbs the old way, blind after a long clean stretch.
    if (!afterNetworkChange) checks = false;
    return;
  }
  throughput.addCheck(bps);
  lastCheck = { bps, at: now() };
  // A climb goes by what the line can be counted on for; a step down after a
  // network change by what it carries now.
  const figure = afterNetworkChange ? bps : throughput.climbable(bps);
  const moved = noteCheck(figure, idx, { afterNetworkChange });
  log(`speed check mid-stream: ${Math.round(bps / 1000)} kbps, ${moved ? "moving" : "staying"}`);
  if (moved) void act();
}

// ---------- Signals ----------

/** mpv stopped the picture to refill its cache. */
function onStall(): void {
  if (currentRung() === null) return;
  const t = now();
  stallStartedAt = t;
  if (settling()) return;
  log(`stall at ${QUALITY_CHOICES[currentRung()!].label}`);
  stallTimes = stallTimes.filter((s) => t - s < STALL_WINDOW);
  stallTimes.push(t);
  if (stallTimes.length >= STALLS_TO_DROP) {
    stallTimes = [];
    queueDown("stall");
    void act();
  }
}

/** The early step down — see LOW_RUNWAY. */
function noteRunway(runway: number, t: number, paused: boolean, buffering: boolean): void {
  const needed = neededBitrate();
  const speed = throughput.estimate;
  if (paused || buffering || !needed) {
    drainSince = 0;
    lowSince = 0;
    return;
  }
  if (runway < LOW_RUNWAY) {
    // Climbing back off the floor is not stuck on it: watch afresh.
    if (!lowSince || runway > lowFrom + DRAIN_BY) {
      lowSince = t;
      lowFrom = runway;
    }
    if (t - lowSince >= LOW_STUCK && speed != null && speed < needed * REFILL_MARGIN && !settling()) {
      lowSince = 0;
      drainSince = 0;
      stallTimes = [];
      queueDown("drain");
      return;
    }
  } else {
    lowSince = 0;
  }
  if (!drainSince || runway > drainFrom + 1) {
    // Starting to fall, or filling again: watch from here.
    drainSince = t;
    drainFrom = runway;
    return;
  }
  const elapsed = (t - drainSince) / 1000;
  const fell = drainFrom - runway;
  if (elapsed < DRAIN_SETTLE / 1000 || fell < DRAIN_BY || speed == null || speed >= needed * DRAIN_DEFICIT) return;
  if (settling()) return;
  const emptyIn = runway / (fell / elapsed);
  if (emptyIn >= HAND_OVER_RUNWAY && runway >= LOW_RUNWAY) return;
  drainSince = 0;
  stallTimes = [];
  // The fall is itself a reading of the line: a read-ahead losing `fell`
  // seconds in `elapsed` is being filled at that much less than the stream
  // takes.
  drainShowed = needed * Math.max(1 - fell / elapsed, 0.05);
  queueDown("drain");
}

function onStatus(st: any): void {
  if (!st.active) {
    resetStream();
    resetChecks();
    ceiling = 0;
    untouched = 0;
    top = 0;
    topNeed = null;
    lastUpshiftAt = 0;
    lastSwitchWasClimb = false;
    manualUntil = 0;
    awaitingPicture = false;
    lastCheck = null;
    throughput.reset();
    return;
  }
  const idx = currentRung();
  if (idx === null) return;
  const t = now();
  fetching = !!st.fetching;
  if (typeof st.link_bps === "number") throughput.add(st.link_bps);

  // Seeks: both the frontend's and mpv's, spotted the same way. Forward, the
  // picture outruns the clock; backward, it goes somewhere no amount of waiting
  // takes it. Everything in between — paused, stalled, playing — is not a seek.
  const pos = st.position ?? 0;
  const elapsed = lastStatusAt ? (t - lastStatusAt) / 1000 : 0;
  const moved = pos - lastPosition;
  if (lastStatusAt && (moved - elapsed > SEEK_JUMP || moved < -1)) lastSeekAt = t;
  lastPosition = pos;
  lastStatusAt = t;

  // A stream this policy stepped down to that shows no picture is itself too
  // big for the line. Once per stream, without waiting out the cooldown.
  if (openPosition === null) openPosition = pos;
  if (awaitingPicture) {
    if (pos > (openPosition ?? pos) + 0.5) awaitingPicture = false;
    else if (!st.paused && !slowOpeningNoted && t - streamStartedAt >= SLOW_OPENING) {
      slowOpeningNoted = true;
      awaitingPicture = false;
      urgentDown = true;
      queueDown("stall");
      void act();
      return;
    }
  }

  // A single stall that never ends counts on its own — waiting for a second
  // one means waiting for this one to finish, and it may not. A seek's refill
  // is given longer.
  if (st.buffering && !st.paused) {
    if (!stallSince) stallSince = t;
    else {
      const start = stallStartedAt || stallSince;
      const limit = isSeekRefill(start) ? SEEK_REFILL_LIMIT : LONG_STALL;
      if (t - start >= limit && !settling()) {
        stallSince = 0;
        stallTimes = [];
        queueDown("stall");
      }
    }
  } else {
    // The stall is over. One a seek caused starts the seek's grace again from
    // here, so the thin buffer just after it isn't held against the stream.
    if (!st.buffering && stallStartedAt) {
      if (isSeekRefill(stallStartedAt)) lastSeekAt = t;
      stallStartedAt = 0;
    }
    stallSince = 0;
  }

  // Frames given up on. Sampled as a rate: this is the machine failing to
  // decode what it's been sent, which a smaller stream fixes and a bigger
  // buffer does not.
  const frames = typeof st.dropped_frames === "number" ? st.dropped_frames : null;
  if (frames !== null && !st.paused) {
    if (!dropSample) dropSample = { at: t, frames };
    else if (t - dropSample.at >= DROP_WINDOW) {
      const delta = frames - dropSample.frames;
      dropSample = { at: t, frames };
      if (delta >= DROPS_TO_DROP && !settling()) queueDown("drops");
    }
  }

  const runway = (st.buffered ?? 0) - pos;
  lastRunway = runway;
  noteRunway(runway, t, !!st.paused, !!st.buffering);

  // Health, for the climb back. Paused doesn't count: a cache that fills while
  // nothing is playing says nothing about whether it can be kept full.
  const healthy = !st.paused && !st.buffering && runway >= HEALTHY_RUNWAY;
  if (!healthy) healthySince = 0;
  else {
    if (!healthySince) healthySince = t;
    // With checks, the climb waits for one.
    if (!checks && t - healthySince >= UPSHIFT_AFTER && !settling()) {
      healthySince = 0;
      queueUp();
    }
  }

  if (wantDown || wantUp) void act();
  else maybeCheckSpeed(idx);
}

function onStarted(ev: Event): void {
  const detail = (ev as CustomEvent).detail ?? {};
  const inherited = !!detail.inherited;
  const q = getQualityState();
  const idx = q ? rungIndex(q.current) : 0;
  generation++;
  resetStream();
  // With room for the sound, as the server reckons a copy (`COPY_MARGIN`).
  untouched = untouchedRung(q?.sourceBitrate ? q.sourceBitrate + COPY_MARGIN : undefined);
  top = isAdaptiveEnabled() ? rungIndex(autoTopBitrate(q?.sourceBitrate)) : 0;
  const ceilingBps = autoTopCeiling(q?.sourceBitrate);
  topNeed = isAdaptiveEnabled() && ceilingBps > autoTopBitrate(q?.sourceBitrate) ? ceilingBps : null;
  checks = speedCheckEnabled();
  streamStartedAt = now();
  // A rung somebody chose starts the checks over; our own switches keep what
  // earlier checks found.
  if (!inherited) {
    resetChecks();
    lastSwitchWasClimb = false;
  }
  awaitingPicture = inherited && lastDecisionWasDrop;
  lastDecisionWasDrop = false;
  // Only our own switches earn the cooldown; a user who just picked a quality
  // shouldn't have to wait 45 seconds for the policy to start watching it.
  lastSwitchAt = inherited ? streamStartedAt : 0;
  // A rung picked by hand in the player is given long enough to prove itself.
  manualUntil = !inherited && detail.continuation ? streamStartedAt + MANUAL_GRACE : 0;
  // Picking a quality by hand is the user redrawing the line the policy climbs
  // back to. Anything inherited keeps the line where it was, but can't leave it
  // below what's actually playing.
  ceiling = inherited ? Math.min(ceiling, idx) : idx;
  // The opening probe measured the line this stream opened on.
  if (openingMeasure && now() - openingMeasure.at < 60_000) {
    throughput.addCheck(openingMeasure.bps);
    lastCheck = openingMeasure;
  }
  openingMeasure = null;
}

/** The desktop's network changed. Nothing measured on the old one holds; mid-
 *  stream, the checks start over and, with the speed check on, the new line is
 *  timed at once: a stream it can't carry steps straight down to one it can,
 *  while there is still picture in hand. */
function onNetworkChanged(payload: any): void {
  if (!payload?.available) return;
  const t = now();
  if (t - lastNetworkChangeAt < NETWORK_SETTLE) return;
  lastNetworkChangeAt = t;
  throughput.reset();
  lastCheck = null;
  if (currentRung() === null || !lastStatusAt) return;
  resetChecks();
  healthySince = 0;
  drainSince = 0;
  lowSince = 0;
  log("network changed mid-stream");
  if (checks && !checkRunning && lastRunway >= 8) void runSpeedCheck(true);
}

/** Wire the policy to the player. Called once at boot. */
export async function registerAdaptiveQuality(): Promise<void> {
  document.addEventListener("aquarium-player-started", onStarted);
  document.addEventListener("aquarium-link-measured", (ev) => {
    const bps = (ev as CustomEvent).detail?.bps;
    if (typeof bps === "number" && bps > 0) openingMeasure = { bps, at: now() };
  });
  await listen("player-stall", () => onStall());
  await listen("player-status", (ev) => onStatus(ev.payload as any));
  await listen("network-changed", (ev) => onNetworkChanged(ev.payload));
}
