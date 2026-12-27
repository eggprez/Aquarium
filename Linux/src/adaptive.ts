/**
 * Adaptive quality: move the stream down a rung when the connection or the
 * machine stops keeping up, and back up when it recovers.
 *
 * mpv reports when it stalls for cache, how many frames it has thrown away,
 * and (while its cache fills flat out) how fast the line is reading; the
 * backend forwards all three; `moveQuality` (playback.ts) moves the stream to
 * another bitrate, handing over where it can: the new stream is made ready
 * on the server while the old one plays on, and loaded only then
 * (handover.ts). A move made with the picture stalled or still opening is a
 * cut, the stream restarted at the same position. This is what watches the
 * signals and decides the moves. The policy is
 * a hand port of the Apple app's `AdaptiveQuality`, and the Apple app is the
 * reference: its rules and figures are the ones kept here, and
 * tests/unit/auto-shared-numbers.test.ts pins the figures the two share, so
 * one side can't be retuned without the other. What differs on purpose is
 * listed in TESTING.md ("Auto quality: where Linux and Apple differ").
 *
 * Three rules move it down: repeated stalls, or one long one; frames being
 * dropped, which buffering can't fix; and, before either, a read-ahead that
 * keeps shrinking while less arrives than the stream needs — caught while
 * there is still picture in hand. A stall steps straight down to the rung the
 * measured line carries rather than one at a time. Going up, with the speed
 * check on, a short check after a clean minute and a quarter says how far the
 * line can climb; without it a long clean stretch climbs one rung blind,
 * unless a fresh reading of the line says the rung won't fit. A rung that
 * failed on the way up is held off for ten minutes, then twenty, then forty:
 * long enough not to spend the evening rediscovering it, short enough that a
 * line that lurched once isn't held at 480p for the rest of the film. A climb
 * whose new stream could not be made ready in time has failed the same way,
 * without the picture ever stopping for it (`noteClimbFailed`).
 * A change of network starts the checks over.
 *
 * While a move is being handed over the policy decides nothing else
 * (`switching`): the stream playing is on its way out, and what it does in
 * its last seconds is the player's to act on (a stall cuts a step down over
 * at once and gives a climb up). The player says how the move ended, and a
 * move that came to nothing is taken back (`noteMoveNotMade`,
 * `noteMoveOvertaken`, `noteClimbAbandoned`).
 *
 * An opening of Auto's own choosing that no speed check fitted to the line
 * is judged before its first picture: eight seconds in, with mpv reading the
 * line too slow for the stream, it is reopened once at the rung the reading
 * carries; with nothing read, it has the 25 seconds a step down's stream has.
 *
 * Picking a rung in the Quality card turns Auto off (playback.ts
 * `holdQuality`), as in the Apple app. mpv's own Quality menu has an Adapt
 * switch of its own, so a rung picked there with Auto on is the one hand pick
 * this policy still sees: it is the line climbed back to, and is left alone
 * for a minute and a half first.
 */
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { toast } from "./ui";
import * as api from "./api";
import { ThroughputEstimator } from "./throughput";
import { HAND_OVER_RUNWAY, type MoveOutcome } from "./handover";
import {
  getQualityState,
  autoTopBitrate,
  autoTopNeed,
  COPY_LIMIT,
  COPY_MARGIN,
  fittingBitrate,
  handOverEnabled,
  HEADROOM,
  LINE_MEMORY,
  noteLine,
  isAdaptiveEnabled,
  moveQuality,
  QUALITY_CHOICES,
  rungIndex,
  speedCheckEnabled,
  switchToDownload,
  untouchedRung,
} from "./playback";

// QUALITY_CHOICES runs best-first: index 0 is Direct Play, the last entry is
// the smallest stream on offer. "Down" is therefore towards a higher index.
const LOWEST = QUALITY_CHOICES.length - 1;

/** Stalls this close together mean the stream, not a blip. */
const STALL_WINDOW = 60_000;
const STALLS_TO_DROP = 2;
/** One hiccup, reported twice: the picture stops, starts for a frame or two
 *  and stops again. Reports this close together are one stall, or half a
 *  second's wait counted as the two that give a rung up. */
const SAME_STALL = 5_000;
/** One stall this long is damning on its own — nobody waits it out twice. */
const LONG_STALL = 8_000;
/** Every stream buffers as it opens; that isn't evidence of anything. (Of one
 *  opened too big it is: see `openedJudged`.) */
const STARTUP_GRACE = 15_000;
/** The same for a stream swapped to behind the picture (`handedOver`): it was
 *  open, and holding seconds, before it was shown. */
const SWAPPED_GRACE = 5_000;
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
/** A blind climb a fresh reading said no to is looked at again this soon:
 *  nothing was tried and nothing failed, so there is no hold to serve, only a
 *  line to look at again once it has had time to change. */
const BLIND_RETRY = 60_000;
/** A reading of the stream's own this young may say no to a blind climb (the
 *  Apple player's `throughputIsFresh`). */
const VETO_READING_FRESH = 45_000;
/** A stall this soon after moving up means the rung is out of reach. */
const UPSHIFT_PROBATION = 90_000;
/** How long a rung that failed that way is held off: longer each time. The
 *  climb is the one move nobody needs: three in one film were given up on the
 *  way, each with the picture stopped while it was tried (Apple, 2026-12-11,
 *  from five minutes). */
const HOLD_TIMES = [10 * 60_000, 20 * 60_000, 40 * 60_000];
/** The share of what a reading says a climb may be sized by, on top of
 *  HEADROOM: it is what the line does for the rest of the film that counts,
 *  and a climb that fails costs a stall and a hold. An opening and a step
 *  down still go by the headroom alone. */
const CLIMB_SHARE = 0.75;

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
// HAND_OVER_RUNWAY is handover.ts's: the read-ahead a step down is made with
// in hand is the time the player gives its new stream to be ready.
const DRAIN_DEFICIT = 1.0;
const LOW_STUCK = 20_000;
const REFILL_MARGIN = 1.2;
/** With no fresh reading of the line (mpv takes none while its cache holds
 *  more than half a minute, player.rs `link_reading`), the fall itself is the
 *  reading. How steeply the read-ahead must fall, in seconds a second, to be
 *  taken for a slow line: above what a hovering read-ahead wanders by, and no
 *  more — a line carrying three quarters of the stream falls a quarter of a
 *  second a second, and stalls all the same. */
const BLIND_FALL = 0.15;
/** And how far down it must have come, in seconds: far enough into the fall
 *  that its newest seconds are all fall. */
const BLIND_FLOOR = 8;
/** And by how much of where it stood. */
const BLIND_SHARE = 0.3;
/** The read-ahead over the last TRAIL_SPAN of steady play, for how fast it is
 *  falling now rather than since it was last higher. */
const TRAIL_SPAN = 6_000;
/** And over the last LONG_TRAIL_SPAN, for how soon a read-ahead with readings
 *  of the line will be empty: long enough that a hole of a few seconds in a
 *  good line is spread thin, short enough that a line gone for good shows at
 *  its full slope. Believed once it spans LONG_TRAIL_SETTLE. */
const LONG_TRAIL_SPAN = 20_000;
const LONG_TRAIL_SETTLE = 15_000;
/** How long what a blind fall showed the line carrying is kept, for sizing a
 *  step a stall then asks for. */
const FALL_SHOWED_FOR = 60_000;
/** A read-ahead falls a second a second at most, twice that at double speed,
 *  give or take a segment's worth of rounding: past VANISH_RATE seconds a
 *  second and VANISH_SLACK seconds it was thrown away rather than played. */
const VANISH_RATE = 2.5;
const VANISH_SLACK = 3;

// The checked climb. A clean CHECK_AFTER asks for a check; one that finds no
// room waits longer each time before asking again.
const CHECK_AFTER = 75_000;
const CHECK_BACKOFF = [120_000, 240_000, 480_000, 600_000];
/** A reading of the stream's own this young can stand in for a check. */
const FREE_READING_FRESH = 120_000;
/** A check waits for mpv to stop fetching, so it has the line to itself — or
 *  this long, on a line that never goes quiet. */
const CHECK_QUIET_WAIT = 20_000;
/** Bytes asked for; the backend reads only a second or three of them, and a
 *  line that brings them all in early is read once more with a bigger lot
 *  (api.ts `probeBandwidth`). */
const CHECK_BYTES = 8_000_000;
// The check while paused (the Apple app's `wantsPausedCheck`). A paused
// stream leaves the line idle, so there is no better time to time it; but
// there is one mpv here and nothing to line a new stream up behind, and a
// stream loaded under a paused picture would start playing. So the check is
// made while paused and the climb it finds room for is kept: made once Play
// has been pressed and the picture has run clean for PAUSED_CLIMB_AFTER_PLAY,
// as a hand-over (playback.ts `moveQuality`), where without the check it
// waited a clean CHECK_AFTER and then for a check. Nothing is asked of the
// server for it while paused but the check's own download, so there is no
// second encode to keep alive. One check finds room in a pause, and no other
// is made while its climb is kept. Off with the hand-over (`auto_hand_over`):
// a climb made as a cut is not worth making sooner.
/** How long after Play a climb found while paused is made. */
const PAUSED_CLIMB_AFTER_PLAY = 3_000;
/** How long what a paused check found is believed. Play pressed later than
 *  this after it finds the climb dropped, and the stream climbs the usual
 *  way: the line was timed too long ago to move on. */
const PAUSED_CLIMB_KEPT = 300_000;
/** How long a remembered figure (a check, or the reading a climb was made on)
 *  is believed for sizing a step down. A step sized by it is taken at once:
 *  believed for four hours, an opening check of 9 Mbps sent a stall an hour
 *  later, on a line by then carrying 35, two rungs further than it needed. */
const STEP_MEMORY = 10 * 60_000;
/** A stream this policy stepped down to that still has no picture after this
 *  long is itself too big for the line: one rung wasn't enough. */
const SLOW_OPENING = 25_000;
/** A reading taken with the opening probe is the stream's for this long. */
const OPENING_FIT_FRESH = 60_000;
/** An opening of Auto's own choosing is judged from this long in. On a
 *  3 Mbps line the 1080p top showed its first picture after 34 seconds and
 *  stalled on from there (the Apple app's simulation, 2026-12-23). */
const OPENING_JUDGED_AFTER = 8_000;
/** Status ticks in a row that must each carry a reading: one alone can be the
 *  first trickle of a burst. A tick with none starts the count over, so a
 *  server slow to start its encoder on a fast line is never read as slow. */
const OPENING_READINGS = 3;
/** A judged opening that showed its picture and stalled inside its start-up
 *  grace is looked at the same way once the picture has stood this long: see
 *  `openedJudged`. */
const EARLY_STALL_JUDGED_AFTER = 4_000;
/** Network changes closer together than this are one change. */
const NETWORK_SETTLE = 5_000;

type DropReason = "stall" | "drops" | "drain" | "network";

/** Best rung the policy may climb back to: a rung picked by hand, else the
 *  title's top. */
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
/** What was last remembered of the line: a check's answer, or the reading a
 *  climb was made on. */
let lastCheck: { bps: number; at: number } | null = null;
/** When the picture last stalled, or the policy last stepped down or was told
 *  the network changed (0 for never): the line was not what a speed check
 *  before then said it was. `ThroughputEstimator.climbable` lets two checks in
 *  a row outvote older readings only where none of this came between them. A
 *  seek's refill is not trouble. */
let troubledAt = 0;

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
/** The picture is paused, as of the last status tick. */
let pausedNow = false;
/** When a climb that is wanted was first kept back for a paused picture. */
let climbKeptSince = 0;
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
/** The read-ahead at each status tick of steady play: see TRAIL_SPAN. */
let trail: Array<{ at: number; runway: number }> = [];
let longTrail: Array<{ at: number; runway: number }> = [];
/** What the last steady fall of the read-ahead, with no reading of the line
 *  to go by, showed the line carrying. */
let fallShowed: { at: number; bps: number } | null = null;
/** This stream is one the policy stepped down to; see SLOW_OPENING. */
let awaitingPicture = false;
let openPosition: number | null = null;
let slowOpeningNoted = false;
/** This opening is Auto's own choice, fitted to the line by no speed check:
 *  judged until its first picture, and reopened at most once. */
let judgesOpening = false;
/** The stream playing showed its first picture as a judged opening. mpv shows
 *  a first frame on one short segment and can stall straight after: the
 *  opening was never judged, there being a picture, and the stall was then
 *  waited out for the start-up grace, which exists because every stream
 *  buffers as it opens and says nothing of one opened too big. So on such a
 *  stream a stall that begins inside STARTUP_GRACE is not held off by it.
 *  What mpv reads arriving is looked at as it was before the picture: with
 *  the picture stopped for EARLY_STALL_JUDGED_AFTER and the same run of
 *  readings saying the line does not carry the stream, it is reopened once at
 *  the rung that rate fits; with no reading, one long stall counts at its
 *  usual LONG_STALL. A seek ends it, and nothing else earns it: a rung picked
 *  by hand, a stream a speed check fitted and the policy's own moves keep
 *  their grace. */
let openedJudged = false;
let openingReadings: number[] = [];
/** What a judged opening showed arriving, for sizing its reopen. */
let openingShowed: number | null = null;
let lastDecisionWasDrop = false;
/** The stream playing is one the policy stepped down to. A long stall on it
 *  counts once its start-up grace is over, cooldown or not — see `settling`. */
let steppedDownTo = false;
/** The step down queued is for one long stall, so `act` holds it to the same
 *  rule that queued it. */
let longStallDown = false;
/** A move is in flight — being handed over behind the picture, which can
 *  take most of a minute, or being cut over: nothing else is decided until
 *  the player says how it ended, and the old stream's last seconds are not
 *  counted (`settling`). */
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
/** The start-up grace of the stream playing. */
let startupGrace = STARTUP_GRACE;
/** Bumped by every stream, so a speed check outlived by its stream is dropped. */
let generation = 0;
/** The fetch state and read-ahead from the last status tick. */
let fetching = false;
let lastRunway = 0;

const throughput = new ThroughputEstimator(() => Date.now());
/** The opening probe's figure, until the stream it was taken for starts. */
let openingMeasure: { bps: number; at: number } | null = null;

const now = (): number => Date.now();

/** Where the stream playing actually sits. */
function effectiveIndex(idx: number): number {
  return Math.max(idx, untouched);
}

/** The best rung a line of `bps` carries with room to spare, whatever the
 *  file (playback.ts `fittingBitrate`): Direct Play where it would carry the
 *  biggest stream there is. */
function fittingIndex(bps: number): number {
  return rungIndex(fittingBitrate(bps));
}

/** The best rung the line may climb to: the ceiling, or a held-off rung. */
function bestAllowed(): number {
  let best = Math.max(ceiling, top);
  if (hold && now() < hold.until) best = Math.max(best, hold.index);
  return best;
}

/** The rung `bps` carries, no better than the line allows. Anything that sends
 *  the file untouched is read as the best allowed. `climbing` sizes it by
 *  CLIMB_SHARE of the figure. */
function target(bps: number, climbing = false): number {
  if (climbing) bps *= CLIMB_SHARE;
  const fit = Math.max(fittingIndex(bps), bestAllowed());
  const goal = fit <= untouched ? bestAllowed() : fit;
  return carries(goal, bps) ? goal : Math.min(goal + 1, LOWEST);
}

/** Whether a line of `bps` carries the stream at `idx`: only ever in doubt at
 *  a top that takes more than its rung. No reading is no doubt. (A fresh
 *  reading short of the rung itself stops a blind climb in `stepUp`.) */
function carries(idx: number, bps: number | null): boolean {
  if (idx !== top || topNeed == null || bps == null) return true;
  return bps * HEADROOM >= topNeed;
}

/** What the line is known to carry, for sizing a step down. A fresh reading
 *  of the stream's own (the estimate, which goes stale by itself) is believed
 *  over a remembered figure older than it, and a remembered figure is not
 *  believed at all past STEP_MEMORY. One remembered since the reading was
 *  taken still counts beside it, the lower of the two. */
function measured(): number | null {
  const reading = throughput.estimate;
  const known: Array<number | null> = [reading];
  if (
    lastCheck &&
    now() - lastCheck.at < STEP_MEMORY &&
    (reading == null || lastCheck.at >= (throughput.lastReadingAt ?? 0))
  ) {
    known.push(lastCheck.bps);
  }
  const values = known.filter((v): v is number => typeof v === "number" && v > 0);
  return values.length ? Math.min(...values) : null;
}

/** A figure for the line to remember: for sizing a step down here, and for
 *  the title after this one (`noteLine` in playback.ts). */
function rememberLine(bps: number): void {
  lastCheck = { bps, at: now() };
  noteLine(bps);
}

/** Everything that belongs to one stream rather than to the session. */
function resetStream(): void {
  stallTimes = [];
  stallSince = 0;
  stallStartedAt = 0;
  healthySince = 0;
  pausedNow = false;
  climbKeptSince = 0;
  dropSample = null;
  lastPosition = 0;
  lastStatusAt = 0;
  lastSeekAt = 0;
  floorNoted = false;
  drainSince = 0;
  drainShowed = null;
  lowSince = 0;
  trail = [];
  longTrail = [];
  climbTarget = null;
  downTarget = null;
  wantDown = false;
  wantUp = false;
  urgentDown = false;
  longStallDown = false;
  slowOpeningNoted = false;
  judgesOpening = false;
  openedJudged = false;
  openingReadings = [];
  openingShowed = null;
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

/** What the stream at rung `idx` takes, in bits per second: the rung's cap, or
 *  the file's own rate where that is lower or there is no cap; and at a top
 *  that copies the file's picture, what the copy takes (`topNeed`), which is
 *  more than the rung says. Read for the early step down and for judging an
 *  opening alike. */
function neededBitrate(idx: number): number | null {
  const q = getQualityState();
  if (!q) return null;
  if (idx === top && topNeed != null) {
    return q.sourceBitrate ? Math.min(topNeed, q.sourceBitrate + COPY_MARGIN) : topNeed;
  }
  const caps = [q.current, q.sourceBitrate].filter((v): v is number => typeof v === "number" && v > 0);
  return caps.length ? Math.min(...caps) : null;
}

/** A look at a judged opening with no picture yet: `reading` is what mpv says
 *  is arriving (`link_bps`, sent only while its cache is filling flat out and
 *  bytes are coming in). True when the stream is to be reopened smaller. */
function judgeOpening(reading: number | null, openingFor: number, idx: number): boolean {
  if (!readsTooSmall(reading, openingFor >= OPENING_JUDGED_AFTER, idx)) return false;
  judgesOpening = false;
  return true;
}

/** One reading of what is arriving for a stream being judged, added to the
 *  run of them. True when the run is long enough, `ready` says it has been
 *  watched long enough, and the best of it does not carry the stream at rung
 *  `idx` with the usual headroom; the middle of the run is then kept for
 *  sizing the reopen (`openingShowed`). A tick with no reading starts the run
 *  over. */
function readsTooSmall(reading: number | null, ready: boolean, idx: number): boolean {
  if (reading == null || !(reading > 0)) {
    openingReadings = [];
    return false;
  }
  openingReadings.push(reading);
  const need = neededBitrate(idx);
  if (!ready || openingReadings.length < OPENING_READINGS || need == null) return false;
  if (Math.max(...openingReadings) * HEADROOM >= need) return false;
  openingShowed = [...openingReadings].sort((a, b) => a - b)[Math.floor(openingReadings.length / 2)];
  openingReadings = [];
  return true;
}

/** Whether a stall that began at `start` is one in the first seconds of
 *  picture of an opening that was judged — see `openedJudged`. */
function isEarlyStall(start: number): boolean {
  return openedJudged && start > 0 && start - streamStartedAt < STARTUP_GRACE;
}

/**
 * True while anything recent would make a stall someone else's fault.
 *
 * Asked of one long stall (`forLongStall`) on a stream the policy stepped down
 * to, the cooldown doesn't hold it off: a picture frozen for eight seconds is
 * not a new stream settling, it is a step that wasn't big enough, and waiting
 * the cooldown out left it frozen for up to 42 seconds. The stream's own
 * start-up grace still does (but for a judged opening: `isEarlyStall`), and a
 * rung picked by hand and a seek as ever; and the cooldown still holds off two
 * short stalls and everything else.
 */
function settling(forLongStall = false): boolean {
  const t = now();
  const coolingDown =
    t - lastSwitchAt < SWITCH_COOLDOWN && !lastSwitchWasClimb && !(forLongStall && steppedDownTo);
  return (
    switching ||
    t < manualUntil ||
    t - streamStartedAt < startupGrace ||
    coolingDown ||
    t - lastSeekAt < SEEK_GRACE
  );
}

/** A stall that began this soon after a seek — or was under way when one was
 *  noticed — is the seek's refill rather than the connection. */
function isSeekRefill(start: number): boolean {
  return start > 0 && start < lastSeekAt + SEEK_GRACE;
}

/** `fallShowed` while it is still news. */
function recentFall(): number | null {
  return fallShowed && now() - fallShowed.at < FALL_SHOWED_FOR ? fallShowed.bps : null;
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

function queueDown(reason: DropReason, forLongStall = false): void {
  troubledAt = now();
  wantDown = true;
  wantUp = false;
  climbKeptSince = 0;
  lastReason = reason;
  longStallDown = forLongStall;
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
    wantDown = wantUp = urgentDown = longStallDown = false;
    return;
  }
  if (wantDown) {
    wantDown = false;
    const urgent = urgentDown;
    urgentDown = false;
    const forLongStall = longStallDown;
    longStallDown = false;
    if (!urgent && settling(forLongStall)) return;
    await stepDown(lastReason, idx);
  } else if (wantUp) {
    if (!climbMayBeMade()) return;
    wantUp = false;
    await stepUp(idx);
  }
}

/**
 * Whether a climb that is wanted may be made now. Never under a paused
 * picture: the new stream would start playing, and a move then is a cut
 * (handover.ts `canHandOver`). It stays wanted, and is made once the picture
 * has run clean for PAUSED_CLIMB_AFTER_PLAY after Play; or is dropped, when
 * what it was found on is by then older than PAUSED_CLIMB_KEPT.
 */
function climbMayBeMade(): boolean {
  const t = now();
  if (pausedNow) {
    if (!climbKeptSince) climbKeptSince = t;
    return false;
  }
  if (!climbKeptSince) return true;
  if (t - climbKeptSince > PAUSED_CLIMB_KEPT) {
    log("the climb found while paused was found too long ago; dropped");
    climbKeptSince = 0;
    wantUp = false;
    climbTarget = null;
    return false;
  }
  if (!healthySince || t - healthySince < PAUSED_CLIMB_AFTER_PLAY) return false;
  climbKeptSince = 0;
  return true;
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
  } else if (openingShowed != null) {
    // A judged opening is sized by what it showed arriving and nothing else,
    // and the figure kept for the title after this one.
    next = Math.max(next, fittingIndex(openingShowed));
    rememberLine(openingShowed);
  } else if (!canKeepUp) {
    const figures = [measured(), reason === "drain" ? drainShowed : null, recentFall()].filter(
      (v): v is number => v != null
    );
    if (figures.length) next = Math.max(next, fittingIndex(Math.min(...figures)));
  }
  drainShowed = null;
  openingShowed = null;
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
  const decidedAt = generation;
  try {
    const outcome = await moveQuality(QUALITY_CHOICES[next].maxBitrate, { inherited: true, quiet: true }, { climb: false });
    noteOutcome(outcome, false, idx, decidedAt);
  } catch {
    // No stream was opened: the next one to start is not this step's.
    lastDecisionWasDrop = false;
    note("Couldn't change quality automatically", "error");
  } finally {
    switching = false;
  }
}

/**
 * How a move the player was asked for ended (playback.ts `moveQuality`).
 * Made, by a hand-over or a cut, there is nothing to take back: the new
 * stream announced itself and was begun on (`onStarted`). Anything else and
 * the stream the move was decided on is still playing, or something else is:
 * what the decision marked is taken back, and the bar's "switching to…",
 * held for a stream that is not coming, is replaced.
 */
function noteOutcome(outcome: MoveOutcome, climb: boolean, from: number, decidedAt: number): void {
  if (outcome === "made" || outcome === "cut") {
    // A climb is on probation from when its stream starts, not from when it
    // was decided: readied behind the picture, that can be half a minute on.
    if (climb) lastUpshiftAt = now();
    return;
  }
  log(`${climb ? "climb" : "step down"} ${outcome}; staying at ${QUALITY_CHOICES[from]?.label}`);
  if (outcome === "givenUp") noteClimbFailed(from);
  else if (outcome === "overtaken") noteMoveOvertaken(!climb, decidedAt);
  else noteMoveNotMade(!climb);
  // Not when something else is starting: that has its own things to say.
  if (outcome !== "overtaken" && currentRung() !== null) {
    document.dispatchEvent(new CustomEvent("aquarium-player-note", { detail: `Staying at ${QUALITY_CHOICES[from].label}` }));
  }
}

/** The player couldn't make a climb's stream ready before its hand-over gave
 *  up, and stayed where it was: the line fell as the climb began. Held off
 *  like a climb that stalled (the Apple app's `noteClimbFailed`). */
function noteClimbFailed(from: number): void {
  holdClimb(effectiveIndex(from));
  noteClimbAbandoned();
}

/** A climb given up for something the viewer did: nothing was learnt about
 *  the line. */
function noteClimbAbandoned(): void {
  lastUpshiftAt = 0;
  lastSwitchWasClimb = false;
}

/** A move that was never made: the server couldn't be asked for it, or the
 *  viewer paused or jumped while it was being readied. Nothing has changed,
 *  so nothing is settling: what asked for a step down may ask again as soon
 *  as it next sees cause. */
function noteMoveNotMade(wasDown: boolean): void {
  if (!wasDown) return noteClimbAbandoned();
  lastDecisionWasDrop = false;
}

/** A move that something else was started in place of (another title, a
 *  rung picked by hand, another soundtrack). Where no stream has begun since
 *  the decision nothing changed, as for `noteMoveNotMade`. Where one has, it
 *  took the decision's marks for its own as it began, and they are taken
 *  back: it is not the stream a step down asked for, nor one a climb put on
 *  probation. */
function noteMoveOvertaken(wasDown: boolean, decidedAt: number): void {
  if (generation === decidedAt) return noteMoveNotMade(wasDown);
  if (!wasDown) return noteClimbAbandoned();
  steppedDownTo = false;
  awaitingPicture = judgesOpening;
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
  // Blind is for when there is nothing to go by. A fresh reading of the line
  // that doesn't carry the rung says no: at a steady 3 Mbps the climb from
  // 480p to 720p was made every time its wait ran out, stalled, and came
  // straight back down. It never says yes (that is a check's to say), and a
  // climb it stops is not one that failed: no hold, and the same clean
  // stretch asks again in BLIND_RETRY. On a transcode the reading can be the
  // server's encoder rather than the line (player.rs `link_reading`); an
  // encoder that slow at this rung would not keep up at the next either.
  const rung = QUALITY_CHOICES[next].maxBitrate;
  const reading = throughput.isFresh(VETO_READING_FRESH) ? throughput.estimate : null;
  if (checked == null && reading != null && rung != null && reading * HEADROOM < rung) {
    healthySince = now() + BLIND_RETRY - UPSHIFT_AFTER;
    return;
  }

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
  const decidedAt = generation;
  try {
    const outcome = await moveQuality(QUALITY_CHOICES[next].maxBitrate, { inherited: true, quiet: true }, { climb: true });
    noteOutcome(outcome, true, idx, decidedAt);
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
 *  straight down to what it can. `measured` is what the check itself read,
 *  where `bps` was held below it by slower readings from earlier. */
function noteCheck(
  bps: number,
  idx: number,
  opts: { free?: boolean; afterNetworkChange?: boolean; measured?: number } = {}
): boolean {
  const index = effectiveIndex(idx);
  const goal = target(bps);
  const climb = target(bps, true);
  if (climb < index && idx > untouched && (opts.afterNetworkChange || !settling())) {
    climbTarget = climb;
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
  // The check itself found room and only an earlier slow spell said no: ask
  // again soon. Two such checks in a row that agree are believed over the
  // spell (`ThroughputEstimator.climbable`), so the climb comes minutes after
  // the line does and not a long back-off later. Room for a climb, with its
  // share: a reading short of that would be refused every time.
  if (opts.measured != null && target(opts.measured, true) < index) {
    nextCheckAt = now() + CHECK_BACKOFF[0];
    return false;
  }
  // No room: wait longer before asking again.
  nextCheckAt = now() + CHECK_BACKOFF[Math.min(failedChecks, CHECK_BACKOFF.length - 1)];
  failedChecks++;
  return false;
}

/**
 * The same, of a stream that is paused (the Apple app's `wantsPausedCheck`).
 * A paused picture shows nothing of how the line holds, so the stream must
 * have been open a while and gone a clean CHECK_AFTER without a stall.
 */
function wantsPausedCheck(idx: number): boolean {
  if (!checks || !handOverEnabled() || settling() || stallStartedAt) return false;
  const t = now();
  if (t < nextCheckAt || t - streamStartedAt < CHECK_AFTER) return false;
  if (troubledAt && t - troubledAt < CHECK_AFTER) return false;
  return idx > untouched && effectiveIndex(idx) > bestAllowed();
}

/** A status tick of a paused stream: time the line if there is cause to. What
 *  the check finds room for is kept until Play (`climbMayBeMade`). */
function maybeCheckPaused(idx: number, buffering: boolean): void {
  if (checkRunning || buffering || !wantsPausedCheck(idx)) {
    checkWaitingSince = 0;
    return;
  }
  // mpv goes on filling its cache for a while after a pause: the check waits
  // for the line as it does in play.
  const t = now();
  if (!checkWaitingSince) checkWaitingSince = t;
  if (fetching && t - checkWaitingSince < CHECK_QUIET_WAIT) return;
  checkWaitingSince = 0;
  void runSpeedCheck(false);
}

function maybeCheckSpeed(idx: number): void {
  if (checkRunning || !wantsSpeedCheck(idx)) {
    checkWaitingSince = 0;
    return;
  }
  const estimate = throughput.estimate;
  if (throughput.isFresh(FREE_READING_FRESH) && estimate != null) {
    const free = throughput.climbable(estimate, troubledAt || null);
    if (noteCheck(free, idx, { free: true })) {
      log(`the stream's own ${Math.round(free / 1000)} kbps has room; climbing`);
      // What is known of the line now, in place of whatever slow spell was
      // remembered before.
      rememberLine(free);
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
  rememberLine(bps);
  // A climb goes by what the line can be counted on for; a step down after a
  // network change by what it carries now.
  const figure = afterNetworkChange ? bps : throughput.climbable(bps, troubledAt || null);
  const moved = noteCheck(figure, idx, { afterNetworkChange, measured: bps });
  log(`speed check mid-stream: ${Math.round(bps / 1000)} kbps, ${moved ? "moving" : "staying"}`);
  if (moved) void act();
}

// ---------- Signals ----------

/** mpv stopped the picture to refill its cache. */
function onStall(): void {
  if (currentRung() === null) return;
  const t = now();
  stallStartedAt = t;
  if (!isSeekRefill(t)) troubledAt = t;
  // A stall to be judged by what arrives is judged on its own readings.
  if (isEarlyStall(t)) openingReadings = [];
  if (settling()) return;
  log(`stall at ${QUALITY_CHOICES[currentRung()!].label}`);
  stallTimes = stallTimes.filter((s) => t - s < STALL_WINDOW);
  // One hiccup, reported twice, is one stall.
  if (stallTimes.length && t - stallTimes[stallTimes.length - 1] < SAME_STALL) return;
  stallTimes.push(t);
  if (stallTimes.length >= STALLS_TO_DROP) {
    stallTimes = [];
    queueDown("stall");
    void act();
  }
}

/** The early step down — see LOW_RUNWAY. */
function noteRunway(runway: number, t: number, paused: boolean, buffering: boolean, idx: number): void {
  const needed = neededBitrate(idx);
  const speed = throughput.estimate;
  // Nothing fresh read of the line: the fall is all there is to go by.
  const blind = speed == null || !throughput.isFresh(VETO_READING_FRESH);
  if (paused || buffering || !needed) {
    drainSince = 0;
    lowSince = 0;
    trail = [];
    longTrail = [];
    return;
  }
  // Gone faster than it can be played: not a line falling behind but the
  // player letting go of what it held and fetching afresh (a seek mpv made on
  // its own, a track change). Watched afresh from here; a real shortage goes
  // on to stall, which has its own rule.
  const last = trail[trail.length - 1];
  if (last && last.runway - runway > ((t - last.at) / 1000) * VANISH_RATE + VANISH_SLACK) {
    drainSince = 0;
    lowSince = 0;
    trail = [];
    longTrail = [];
  }
  trail.push({ at: t, runway });
  longTrail.push({ at: t, runway });
  longTrail = longTrail.filter((p) => t - p.at <= LONG_TRAIL_SPAN);
  trail = trail.filter((p) => t - p.at <= TRAIL_SPAN);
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
  // How fast it is falling now, over the last few seconds rather than since
  // it was last higher: a read-ahead that hovered for a minute before the
  // line went would otherwise have its fall spread over the minute and read
  // as gentle. And over the newest half of those seconds, the steeper of the
  // two: the first of them are often from before the line went.
  let falling: number | null = null;
  const first = trail[0];
  if (first && t - first.at >= DRAIN_SETTLE) {
    falling = (first.runway - runway) / ((t - first.at) / 1000);
    const mid = trail.find((p) => t - p.at <= TRAIL_SPAN / 2);
    if (mid && t - mid.at >= TRAIL_SPAN / 3) {
      falling = Math.max(falling, (mid.runway - runway) / ((t - mid.at) / 1000));
    }
  }
  if (elapsed < DRAIN_SETTLE / 1000 || fell < DRAIN_BY) return;
  // Only where there is nothing else to go by: with readings, a hole of a few
  // seconds in a good line falls just as steeply, and the readings are what
  // tell the two apart.
  const rate = blind ? Math.max(falling ?? 0, fell / elapsed) : fell / elapsed;
  // A steady fall says what the line is carrying whether or not mpv does:
  // kept a while, for sizing a step a stall then asks for.
  if (blind) fallShowed = { at: t, bps: needed * Math.max(1 - rate, 0.05) };
  if (settling()) return;
  if (!blind && speed != null && speed < needed * DRAIN_DEFICIT) {
    // The line's own readings say it is short. Fresh ones: a reading kept
    // from before says nothing of now.
  } else if (blind) {
    // No reading to go by: taken only when the fall is steep, already under
    // the floor, and a fair share of where the read-ahead stood. mpv easing
    // off a full cache on a good line lets it fall too, but not to there.
    if (rate < BLIND_FALL || runway >= BLIND_FLOOR || fell < drainFrom * BLIND_SHARE) return;
  } else {
    return;
  }
  let emptyRate = rate;
  const far = longTrail[0];
  if (far && t - far.at >= LONG_TRAIL_SETTLE) {
    emptyRate = Math.max(rate, (far.runway - runway) / ((t - far.at) / 1000));
  }
  const emptyIn = runway / emptyRate;
  if (emptyIn >= HAND_OVER_RUNWAY && runway >= LOW_RUNWAY) return;
  drainSince = 0;
  stallTimes = [];
  // The fall is itself a reading of the line: a read-ahead losing `fell`
  // seconds in `elapsed` is being filled at that much less than the stream
  // takes.
  drainShowed = needed * Math.max(1 - rate, 0.05);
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
    judgesOpening = false;
    openedJudged = false;
    steppedDownTo = false;
    lastDecisionWasDrop = false;
    lastCheck = null;
    troubledAt = 0;
    fallShowed = null;
    throughput.reset();
    return;
  }
  const idx = currentRung();
  if (idx === null) return;
  const t = now();
  fetching = !!st.fetching;
  pausedNow = !!st.paused;
  if (typeof st.link_bps === "number") throughput.add(st.link_bps);

  // Seeks: both the frontend's and mpv's, spotted the same way. Forward, the
  // picture outruns the clock; backward, it goes somewhere no amount of waiting
  // takes it. Everything in between — paused, stalled, playing — is not a seek.
  const pos = st.position ?? 0;
  const elapsed = lastStatusAt ? (t - lastStatusAt) / 1000 : 0;
  const moved = pos - lastPosition;
  if (lastStatusAt && (moved - elapsed > SEEK_JUMP || moved < -1)) {
    lastSeekAt = t;
    openedJudged = false;
  }
  lastPosition = pos;
  lastStatusAt = t;

  // A stream this policy stepped down to that shows no picture is itself too
  // big for the line, and so is an opening of its own choosing. Once per
  // stream, without waiting out the cooldown. The judged opening is looked
  // at sooner too: what mpv reads arriving, against what the stream takes.
  if (openPosition === null) openPosition = pos;
  if (awaitingPicture) {
    if (pos > (openPosition ?? pos) + 0.5) {
      // The picture is here: the opening is over. Its first seconds of
      // picture are still judged (`openedJudged`).
      openedJudged = judgesOpening;
      openingReadings = [];
      awaitingPicture = judgesOpening = false;
    } else if (
      judgesOpening &&
      !st.paused &&
      judgeOpening(typeof st.link_bps === "number" ? st.link_bps : null, t - streamStartedAt, idx)
    ) {
      awaitingPicture = false;
      log(`opening judged too big: ${Math.round((openingShowed ?? 0) / 1e5) / 10} Mbps arriving`);
      urgentDown = true;
      queueDown("stall");
      void act();
      return;
    } else if (!st.paused && !slowOpeningNoted && t - streamStartedAt >= SLOW_OPENING) {
      slowOpeningNoted = true;
      awaitingPicture = judgesOpening = false;
      urgentDown = true;
      queueDown("stall");
      void act();
      return;
    }
  }

  // A single stall that never ends counts on its own — waiting for a second
  // one means waiting for this one to finish, and it may not. A seek's refill
  // is given longer. In the first seconds of picture of a judged opening the
  // start-up grace does not hold it off, and what is arriving may say sooner
  // that the stream was opened too big (`openedJudged`).
  if (st.buffering && !st.paused) {
    if (!stallSince) {
      stallSince = t;
      if (!isSeekRefill(stallStartedAt || t)) troubledAt = t;
    } else {
      const start = stallStartedAt || stallSince;
      const limit = isSeekRefill(start) ? SEEK_REFILL_LIMIT : LONG_STALL;
      const early = isEarlyStall(start);
      const reading = typeof st.link_bps === "number" ? st.link_bps : null;
      if (early && readsTooSmall(reading, t - start >= EARLY_STALL_JUDGED_AFTER, idx)) {
        log(`picture stopped just after an opening Auto chose: ${Math.round((openingShowed ?? 0) / 1e5) / 10} Mbps arriving`);
        openedJudged = false;
        stallSince = 0;
        stallTimes = [];
        urgentDown = true;
        queueDown("stall");
      } else if (t - start >= limit && (early || !settling(true))) {
        // Let past the grace, the step is not then held to it.
        if (early) {
          openedJudged = false;
          urgentDown = true;
        }
        stallSince = 0;
        stallTimes = [];
        queueDown("stall", true);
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
  noteRunway(runway, t, !!st.paused, !!st.buffering, idx);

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
  else if (st.paused) maybeCheckPaused(idx, !!st.buffering);
  else maybeCheckSpeed(idx);
}

function onStarted(ev: Event): void {
  const detail = (ev as CustomEvent).detail ?? {};
  const inherited = !!detail.inherited;
  // The rung is one Auto chose for itself as the title opened (`playItem`):
  // nobody picked it.
  const ownOpening = !inherited && !!detail.auto && isAdaptiveEnabled();
  // An inherited start that is another title under Auto: the next episode,
  // an episode from the list, the queue.
  const newTitle = inherited && !!detail.newTitle && isAdaptiveEnabled();
  const q = getQualityState();
  const idx = q ? rungIndex(q.current) : 0;
  generation++;
  resetStream();
  untouched = untouchedRung(q?.source);
  top = isAdaptiveEnabled() ? rungIndex(autoTopBitrate(q?.source)) : 0;
  topNeed = isAdaptiveEnabled() ? autoTopNeed(q?.source) : null;
  checks = speedCheckEnabled();
  streamStartedAt = now();
  // A rung somebody chose starts the checks over; our own switches keep what
  // earlier checks found.
  if (!inherited) {
    resetChecks();
    lastSwitchWasClimb = false;
  }
  steppedDownTo = inherited && lastDecisionWasDrop;
  lastDecisionWasDrop = false;
  // The opening probe measured the line this stream opened on.
  const fitted = !!openingMeasure && now() - openingMeasure.at < OPENING_FIT_FRESH;
  // Auto's own choice of rung for a title, on what it remembered or on
  // nothing at all, is judged as it opens. Not a rung a check has just fitted
  // to the line, a pick, our own switch, a download or a channel.
  judgesOpening = (ownOpening || newTitle) && !fitted && !steppedDownTo && !!q && !q.isLocal && !q.live;
  // Swapped to behind the picture, there is no opening to wait out.
  awaitingPicture = !detail.handedOver && (steppedDownTo || judgesOpening);
  startupGrace = detail.handedOver ? SWAPPED_GRACE : STARTUP_GRACE;
  // Only our own switches earn the cooldown; a user who just picked a quality
  // shouldn't have to wait 45 seconds for the policy to start watching it.
  lastSwitchAt = inherited ? streamStartedAt : 0;
  // A rung picked by hand in the player is given long enough to prove itself.
  // One Auto opened at is watched from the off.
  manualUntil = !inherited && !ownOpening && detail.continuation ? streamStartedAt + MANUAL_GRACE : 0;
  // Picking a quality by hand is the user redrawing the line the policy climbs
  // back to. A rung Auto opened at on its own (what the speed check measured)
  // is no such line: it may climb to the title's top, or one slow reading as
  // the title opened held it there for good. Anything inherited keeps the line
  // where it was, but can't leave it below what's actually playing; another
  // title has a top of its own, and the line is drawn there, or a 4K film
  // after a 1080p one could never reach 4K.
  if (!inherited) ceiling = ownOpening ? top : idx;
  else if (newTitle) ceiling = top;
  else ceiling = Math.min(ceiling, idx);
  if (fitted && openingMeasure) {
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
  fallShowed = null;
  noteLine(null);
  troubledAt = t;
  if (currentRung() === null || !lastStatusAt) return;
  resetChecks();
  healthySince = 0;
  drainSince = 0;
  lowSince = 0;
  trail = [];
  longTrail = [];
  log("network changed mid-stream");
  if (checks && !checkRunning && lastRunway >= 8) void runSpeedCheck(true);
}

/** A step asked for from outside, for the end-to-end run (`test_auto_move`,
 *  lib.rs): one rung either way, by the road every move of Auto's takes, with
 *  none of the waiting that would hold it off. */
function onTestMove(up: boolean): void {
  const idx = currentRung();
  if (idx === null || switching) return;
  if (up) {
    climbTarget = effectiveIndex(idx) - 1;
    queueUp();
  } else {
    urgentDown = true;
    queueDown("drain");
  }
  void act();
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
  await listen("test-auto-move", (ev) => onTestMove(!!(ev.payload as any)?.up));
}

/** The policy's figures, in seconds where they are times and Mbps where they
 *  are bitrates, for tests/unit/auto-shared-numbers.test.ts: the same table is
 *  pinned in the Apple app (`AutoSharedNumbersTests`), so neither side is
 *  retuned alone. */
export const POLICY_NUMBERS: Record<string, number[]> = {
  ladderMbps: QUALITY_CHOICES.slice(1).map((q) => (q.maxBitrate ?? 0) / 1e6),
  ladderWidths: QUALITY_CHOICES.slice(1).map((q) => q.maxWidth ?? 0),
  ladderHeights: QUALITY_CHOICES.slice(1).map((q) => q.maxHeight ?? 0),
  copyMarginMbps: [COPY_MARGIN / 1e6],
  copyCeilingLimitMbps: [COPY_LIMIT / 1e6],
  headroom: [HEADROOM],
  climbShare: [CLIMB_SHARE],
  stallWindow: [STALL_WINDOW / 1000],
  stallsToDrop: [STALLS_TO_DROP],
  sameStall: [SAME_STALL / 1000],
  longStall: [LONG_STALL / 1000],
  startupGrace: [STARTUP_GRACE / 1000],
  switchCooldown: [SWITCH_COOLDOWN / 1000],
  manualGrace: [MANUAL_GRACE / 1000],
  seekGrace: [SEEK_GRACE / 1000],
  seekRefillLimit: [SEEK_REFILL_LIMIT / 1000],
  seekJump: [SEEK_JUMP],
  dropWindow: [DROP_WINDOW / 1000],
  dropsToDrop: [DROPS_TO_DROP],
  healthyRunway: [HEALTHY_RUNWAY],
  upshiftAfter: [UPSHIFT_AFTER / 1000],
  blindRetry: [BLIND_RETRY / 1000],
  vetoReadingFresh: [VETO_READING_FRESH / 1000],
  upshiftProbation: [UPSHIFT_PROBATION / 1000],
  holdTimes: HOLD_TIMES.map((ms) => ms / 1000),
  lowRunway: [LOW_RUNWAY],
  drainBy: [DRAIN_BY],
  drainSettle: [DRAIN_SETTLE / 1000],
  handOverRunwayMPV: [HAND_OVER_RUNWAY],
  drainDeficit: [DRAIN_DEFICIT],
  blindFall: [BLIND_FALL],
  blindFloor: [BLIND_FLOOR],
  blindShare: [BLIND_SHARE],
  trailSpan: [TRAIL_SPAN / 1000],
  longTrailSpan: [LONG_TRAIL_SPAN / 1000],
  longTrailSettle: [LONG_TRAIL_SETTLE / 1000],
  fallShowedFor: [FALL_SHOWED_FOR / 1000],
  lowStuck: [LOW_STUCK / 1000],
  vanishRate: [VANISH_RATE],
  vanishSlack: [VANISH_SLACK],
  refillMargin: [REFILL_MARGIN],
  checkAfter: [CHECK_AFTER / 1000],
  checkBackoff: CHECK_BACKOFF.map((ms) => ms / 1000),
  freeReadingFresh: [FREE_READING_FRESH / 1000],
  checkQuietWait: [CHECK_QUIET_WAIT / 1000],
  stepMemory: [STEP_MEMORY / 1000],
  lineMemory: [LINE_MEMORY / 1000],
  slowOpening: [SLOW_OPENING / 1000],
  openingJudgedAfter: [OPENING_JUDGED_AFTER / 1000],
  earlyStallJudgedAfter: [EARLY_STALL_JUDGED_AFTER / 1000],
  speedCheckMB: [CHECK_BYTES / 1e6],
  speedCheckShortRead: [api.PROBE_SHORT_READ],
  speedCheckLongerMB: [api.PROBE_LONGER_BYTES / 1e6],
};
