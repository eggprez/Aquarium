# Auto quality audit — 2026-12-23

A read-and-measure review of Auto quality in every app: iPhone, iPad, Mac and
Apple TV (`Aquarium/`), and Linux (`Linux/`). The Watch has no Auto code.
Nothing in either app was changed. This is a list of what to improve, ranked.

Each finding is marked **measured** (a run produced the numbers) or **read**
(found in the code, not run).

## How it was checked

- Read in full: the Apple policy, line estimator, speed check, the player's
  Auto paths and both hand-over engines; the Linux policy, estimator, playback
  and the Rust player's stall and line readings.
- **Linux, ran:** the existing Auto unit tests (`adaptive`, `throughput`,
  `playback-prefs`): 126 passed, 0 failed. Then throwaway probes on the real
  Linux policy through the same test harness (deleted afterwards).
- **Apple, ran:** throwaway probes on unmodified copies of
  `AdaptiveQuality.swift`, `ThroughputEstimator.swift` and the project's own
  simulator (`AutoQualitySimulation.swift`), compiled on their own outside the
  project. One change to the simulator copy: the opening is marked as Auto's
  own (`chosen: false`), as the player marks it.
- **Not run:** the Apple unit and UI suites (another session was running tests
  in this checkout, and two builds would have collided), any simulator or real
  device, any real server. Nothing here was seen on a screen.

The simulator is a model: one 1080p file of 15.6 Mbps, a line set per second,
6-second segments, a 3-second encoder start. Its times are good for comparing
cases, not as promises about a real server.

## The short list

| # | What | Where | Kind | Size |
|---|------|-------|------|------|
| 1 | Auto never climbs above the rung its opening speed check picked | Linux | measured | high |
| 2 | After any dip, the mpv player sits at the low rung about 10 minutes while speed checks say the line is fine | Apple TV, mpv on other Apple devices | measured (simulator) | high |
| 3 | A title that follows a smaller one (4K after 1080p) can never reach its own top | Apple, Linux | measured (policy), read (player) | high |
| 4 | Auto's first opening is never judged: on a slow line with no speed check it shows almost no picture for up to a minute | Apple, Linux | measured (simulator), read | high |
| 5 | A slow figure remembered from earlier sizes step-downs for the rest of the title | Apple, Linux | measured | medium |
| 6 | A freeze just after a step down is not acted on for up to 45 seconds | Apple, Linux | measured (policy) | medium |
| 7 | Every Auto move on Linux is a cut, never a hand-over | Linux | read | medium |
| 8 | Play from a grid card treats every file as 4K | Apple | read | medium |
| 9 | With the speed check off, a climb is made blind even when a fresh reading says it will not fit | Apple, Linux | measured (simulator) | low–medium |
| 10 | The two apps have drifted apart (ladder, hold times, defaults) | both | read | medium, consistency |
| 11 | Line readings on mpv and Linux follow the server's encoder, not the line | Apple mpv, Linux | read (known) | low–medium |
| 12 | Smaller items | both | read | low |

## Findings

### 1. Linux: Auto never climbs above the rung its opening check picked

**Measured.** Speed check on (the Linux default), opening check reads 3 Mbps,
Auto opens at 480p. The line is then 60 Mbps for 30 minutes: no climb and no
mid-stream check asked. With the speed check off: also no climb in 30 clean
minutes. Control, where Auto itself stepped down to the same rung: it climbs
back to the top.

**Why.** `Linux/src/adaptive.ts:801` sets `ceiling = idx` on every start that
is not inherited, and nothing may climb past the ceiling. A rung the opening
check chose is treated the same as a rung picked by hand. The Apple app passes
the title's top as the ceiling here, with a comment saying Auto may still climb
past what it picked.

**Made worse by** next episodes inheriting the ceiling (finding 3): one slow
reading at the start of a binge caps every episode after it.

**Change.** Under Auto, the ceiling is the title's top unless the rung was
picked by hand. **Tests:** a unit test for a check-chosen opening that climbs
once the line allows (the existing "never climbs above the rung the user
picked" test stays, for a hand pick).

### 2. Apple mpv: about 10 minutes at the low rung after any dip

**Measured in the simulator**, speed check on.

| Case | AVPlayer back at top | mpv back at top |
|------|----------------------|-----------------|
| 3 Mbps for 3 min, then 50 Mbps | 106 s after the line recovers | 554 s (4 checks read 45–51 Mbps and were ignored) |
| 50 Mbps with one 50-second dip to 1 Mbps | 75 s after the dip | 665 s, about 11 min (4 checks read 47–51 Mbps and were ignored) |

**Why.** A check's answer is cut down to the low end of recent readings
(`ThroughputEstimator.climbable`, `ThroughputEstimator.swift:81`). On AVPlayer
fresh readings arrive with every segment and push the slow ones out in 90
seconds. The mpv engine only reads the line while its cache is under three
quarters full; at 480p on a fast line the cache is always full, so no new
readings arrive and the slow ones from the dip count for the whole
`sparseSpan` (600 s). This is what the Apple TV always uses. The 2026-12-11
tuning took it from 15 minutes to 10; it is still the largest smoothness cost
found.

**Change.** Let two speed checks in a row that agree outvote older stream
readings when nothing has stalled or drained since. On these runs that puts
the climb at about 4 minutes instead of 10–11, and keeps one fast check from
being believed alone. **Tests:** simulator scenarios "dip then recover" and
"slow spell then recover" on the mpv engine, asserting time back at the top.

### 3. A title that follows a smaller one can never reach its own top

**Measured at the policy, read in the player.** A 1080p title, then a 4K one
by auto-advance: after 15 clean minutes on an 80 Mbps line the policy wants no
speed check, and a 200 Mbps check moves nothing. Control (the 4K title opened
on its own, then stepped to the same rung): the check climbs to 4K.

**Why.** Next episode, Play Next and the queue all start the next title as
inherited with the previous title's rung (`PlayerModel+Extras.swift:128`,
`:153`, `:211`), and the policy keeps `ceiling = min(ceiling, index)`
(`AdaptiveQuality.swift:313`). The ceiling is the smaller title's top, and the
new title's larger top cannot lift it. Linux does the same
(`Linux/src/playback.ts:1247`, `adaptive.ts:801`). It reaches mixed seasons
and a queue of films of different sizes.

The other way round (1080p after 4K) the next title is asked at the 4K rung,
which is harmless for most files, but a 1080p file heavier than 36 Mbps is
re-encoded instead of copied, because the copy ceiling is only raised when the
rung equals the title's own top (`PlayerModel+Playback.swift:1110`).

**Change.** When the title changes: if the last one was at its own top, open
the next at its own top; otherwise carry the rung, no higher than the new top.
Either way the ceiling becomes the new title's top. **Tests:** policy unit
tests both ways; a player test that a next episode of another size asks for
the right rung and copy ceiling.

### 4. Auto's first opening is never judged

**Measured in the simulator, read in the player.** Auto opening at its top
with no speed check used, on a steady line:

| Line | Seconds with no picture in the first minute | Then |
|------|---------------------------------------------|------|
| 3 Mbps | 50 (first picture at about 35 s, stall at 41 s, step down at 49 s) | 480p |
| 6 Mbps | 28 | 480p |
| 10 Mbps | 15 | 720p |
| 14 Mbps | 9 | 720p |

**Why.** The slow-opening rule and the frozen-picture rule run only after one
of Auto's own step-downs (`PlayerModel+Events.swift:149`,
`guard afterAutoDrop`). A first opening waits for its first segment however
long that takes, then needs a stall after the 15-second start-up grace before
anything moves. On Linux the opening also has no stall signal until playback
has begun.

**When it applies.** Speed check off (the advanced-mode default on iPhone,
iPad and Mac); the check skipped because the server looks like the home
network (a VPN to a private address, or slow Wi-Fi at home); the check not
answered.

**Change.** Judge the first opening too: use the rate the opening itself is
arriving at, and if after about 8 seconds it cannot carry the stream, reopen
once at the rung that fits. **Tests:** simulator scenario "opens at top on a
slow line", asserting stalled seconds; a player test for the reopen.

### 5. A remembered slow figure sizes step-downs for the rest of the title

**Measured.** Apple policy, an hour into a title on a 40 Mbps line, two short
stalls: with no remembered figure the step is 1080p·16 → 1080p·10; with 3 Mbps
remembered from earlier it is → 480p; with 9 Mbps → 720p. Linux: an opening
check of 9 Mbps sized a stall an hour later as 35 Mbps → 5 Mbps, skipping two
rungs.

**Why.** Apple: `knownThroughput` takes the smaller of the remembered figure
and today's reading, with no age limit (`PlayerModel+Session.swift:442`), and a
climb made on a free reading does not refresh the memory. A hand-started next
episode also opens from it. Linux: the last check is believed for 4 hours
(`adaptive.ts:117`).

**Change.** Refresh the memory whenever a climb succeeds, and stop using it to
size a step once it is older than about 10 minutes or a newer reading is at
hand. **Tests:** policy tests for both.

### 6. A freeze just after a step down waits up to 45 seconds

**Measured at the policy.** A freeze starting 3, 10 or 20 seconds after Auto's
own step down is acted on 45 seconds after the step (42, 35 and 25 seconds
frozen). On a settled stream the same freeze is acted on after 8 seconds.

**Why.** The long-stall rule is held off by the 45-second cooldown after a
step down (`AdaptiveQuality.swift:433`, `:477`). Climbs already have an
exception; step-downs do not. Linux has the same rule (`adaptive.ts:332`).
Worst case the waits stack: 30 s for a hand-over that fails, a reload, 25 s
for a slow opening, then the next rung.

**Change.** After a step down, let a long stall count once the 15-second
start-up grace is over; keep the cooldown for the two-short-stalls rule.
**Tests:** policy unit test in both apps.

### 7. Linux: every Auto move is a cut

**Read.** `switchQuality` stops the stream and starts the new one
(`Linux/src/playback.ts`). The picture stops for the encoder's start plus a
first segment on every move, up or down. An early step-down, made because the
read-ahead was running low, throws away the read-ahead it was trying to
protect.

**Change, in two sizes.** Small: ask for the new stream and its first segment
from Rust while the old one keeps playing from its cache, then load it. Large:
a second libmpv handle, as the Apple TV has (`MPVStandby`). **Tests:** unit
test for the ordering; a hook-driven check that position keeps advancing
during a move.

### 8. Apple: Play from a grid card treats every file as 4K

**Read.** Items in grids, search and Similar come without their media sources
(`JellyfinClient.swift:1280`). Played from the context menu, Auto's top is
worked out from nothing: 36 Mbps · 4K, with a 36 Mbps copy ceiling. A file
heavier than 36 Mbps is re-encoded instead of copied, the pill can read "4K"
for a 1080p title, and the climb rules use the wrong top. Opened from the
title page the same file behaves correctly.

**Change.** Under Auto, when the item has no source, fetch it before the first
ask (one small request). **Tests:** player unit test with a source-less item.

### 9. A blind climb ignores a reading that says it will not fit

**Measured in the simulator.** Speed check off, steady 3 Mbps line: after five
clean minutes at 480p Auto climbs to 720p although AVPlayer's fresh reading is
2–3 Mbps; it stalls and is back at 480p in 25 seconds. The same repeats after
each hold (10, 20, 40 minutes).

**Why.** A blind climb only consults a reading at the top rung
(`AdaptiveQuality.swift`, the `wantUp` branch of `decide`). Linux is the same.

**Change.** A fresh reading may veto a blind climb, never cause one.
**Tests:** simulator "steady slow line, checks off" asserting no flaps.

### 10. The two apps have drifted apart

**Read.** The Linux policy's header says it matches Apple "thresholds
included"; it no longer does.

| | Apple | Linux |
|---|---|---|
| Ladder | 36 · 20 · 16 · 10 · 5 · 2.5 Mbps | 35 · 18 · 10 · 5 · 2.5 Mbps |
| Auto's top | the rung of the file's picture size | the smallest rung over the file's bitrate + 1.5 Mbps |
| Hold after a failed climb | 10, 20, 40 min | 5, 10, 20 min |
| Share of a reading a climb may use | 0.75 | all of it |
| Old sparse readings kept | 600 s (checks 900 s) | 900 s |
| A check held down by old readings | asked again after 2 min | waits the full back-off |
| One hiccup reported twice | counted once | counted twice |
| Check while paused | yes | no |
| Speed check default | off in advanced, on in basic, always on Apple TV | on |
| Skip the check on the home network | yes | no |
| Opening check with no file bitrate known | fits the rung to the reading | ignores a slow reading and opens at the top |
| Picking a rung while Auto is on | turns Auto off | Quality card turns Auto off; the uosc menu keeps Auto on, capped |

Stale comments: `AdaptiveQuality.swift:18` ("five minutes, then ten, then
twenty"), and the `adaptive.ts` header.

**Change.** Decide one set of numbers and one meaning for each row, then bring
Linux to it. A shared table of constants checked by a test in each app would
keep them together.

### 11. Readings that follow the encoder, not the line

**Read; seen before on the demo server and left alone on purpose.** Once mpv
has caught up with the server's encoder, bytes arrive at the encoder's pace.
Linux reads the line whenever the cache is under 75% of 150 MiB, which on a
small transcode is nearly always, so a slow encoder looks like a slow line and
vetoes climbs. Apple's mpv gate is in seconds and closes sooner.

**Change.** On Linux, gate readings by seconds of read-ahead as Apple does,
and do not let a reading taken at the encoder's pace lower the figure.

### 12. Smaller items

- The speed check reads at most 8 MB, which caps what a fast line can show; a
  heavy top needs a reading near twice its rate. Jellyfin allows up to 100 MB;
  a longer read only when the first shows a very fast line would do.
- With checks off, recovery from 480p to a 1080p top takes about 14 minutes
  (measured: one rung per five clean minutes). By design; worth stating in the
  setting's footnote.
- `adaptive.begin` runs after two awaits (`loadExtras`,
  `reportStreamOpened`), so the policy's clock for the new stream starts late.
- A decision whose queued change is dropped still starts the cooldown.

## Tests missing today

None of these has a test in either app: a check-chosen opening that later
climbs; a next title of a different size; an old remembered figure; a first
opening on a slow line; a long stall inside the cooldown; time back at the top
after a dip. The simulator can carry most of them as new scenarios.

## Suggested order

1, 3 and 6 are small, contained changes to the policy with clear tests. 2 and
5 are estimator changes that want the simulator scenarios written first. 4 and
8 touch the player's opening path. 7 is the largest piece of work. 10 needs a
decision on each row before any code.

## What was fixed (2026-12-23, same day)

All twelve findings were worked through, in five steps. Nothing is committed.
The text above is the audit as written before the fixes.

| # | Status | Notes |
|---|--------|-------|
| 1 | fixed (Linux) | An opening Auto chose is no longer a ceiling; hand picks still are. |
| 2 | fixed (both) | Two speed checks in a row that agree outvote older readings. Simulator, mpv: back at the top 239–270 s after a dip (was 554–665 s). Cost: on swinging lines mpv climbs more often, and climbs it could not hold went from 27% to 32% over a wide set of simulated lines. |
| 3 | fixed (both) | A next title takes its own top as its ceiling. A bigger title opens at the best rung the known line figure carries, or at the rung that was playing when no figure is known. |
| 4 | fixed (both) | A first opening is judged from 8 s on what is arriving, and by the 25 s rule otherwise. Simulator: 3 Mbps line, 13 s without picture in the first minute (was 47). Not covered: mpv showing a frame early and then stalling. |
| 5 | fixed (both) | A remembered figure sizes a step for 10 minutes only, and a climb refreshes it. |
| 6 | fixed (both) | A long stall after a step down counts once the 15 s start-up grace is over. |
| 7 | fixed (Linux), unproven | Auto's moves ready the new stream while the old one plays, then load it. Still one mpv, so the swap is a short reload, not seamless. `"auto_hand_over": false` in config.json brings the cuts back. Hand picks still cut. |
| 8 | fixed (Apple) | The item's sources are fetched before the first ask when a card has none. Linux never had the gap. |
| 9 | fixed (both) | A fresh reading can veto a blind climb. |
| 10 | fixed, with differences left | Linux has Apple's ladder, top, hold times, shares, spans and drain rules, and skips the opening check at home. A test in each app pins the shared numbers (`AutoSharedNumbersTests`, `auto-shared-numbers.test.ts`). Left alone: the speed-check default in each app; mpv's Quality menu on Linux keeping Auto on (recorded as deliberate on 2026-12-06); no check while paused on Linux. The full list is in `Linux/TESTING.md`. |
| 11 | fixed (Linux), uncompiled | Line readings are taken only while under 30 s of read-ahead. |
| 12 | fixed | A longer 50 MB read when the first 8 MB shows a line at its cap (both); dropped and overtaken moves no longer start a cooldown (Apple); the policy starts its clock before the hand-over's last two waits (Apple). The settings footnote was not added. |

**Tests run after the last step.** Linux: whole unit suite, 2937 passed, 4
skipped, 0 failed; type check clean; web build succeeded. Apple: the thirteen
Auto unit-test classes, 255 on the test iPhone (0 failed, 1 skipped by
design) and 280 on the test Apple TV (0 failed).

**Not run.** The Mac unit run (Aquarium was open on the Mac), the watch, every
UI suite, and anything on a real device, a real mpv or a shaped line. No Rust
toolchain is on this Mac, so the Linux backend changes (`player.rs`,
`server.rs`, `lib.rs`: the reading gate, the home-address lookup, the
`jf_stream_get` command the hand-over primes with) have never been compiled.
If `jf_stream_get` is missing or fails, Auto's moves fall back to cuts.

**Still owed.** `cargo test` on a Linux machine before any Linux release; the
manual checks added to `Linux/TESTING.md`, `Aquarium/AquariumUITests/iPhone/MANUAL.md`
and `Aquarium/AquariumUITests/TV/MANUAL.md` ("Auto quality audit fixes
(2026-12-23)"); `PlayerModel.swift:770` still writes the hand-over runway as
literals rather than the named constant.

**Gaps closed (2026-12-23, later the same day).** Five things the fixes above
left open. (1) mpv showing a frame early and then stalling, both apps: on a
judged opening only, a stall inside the 15 s grace is judged on what is
arriving once the picture has been frozen 4 s (`earlyStallJudgedAfter`, in the
shared table), and counts as a long stall at 8 s; simulator, 3 Mbps line, the
second picture at 11 s where it was 23 s. (2) AVPlayer's first line reading
no longer counts the server's start (`AVEngine.TransferMeter`): 50 Mbps line,
10 s start, 30 Mbps read where it was 9. mpv's reading (`cache-speed`), on
Apple and Linux, never had the fault. (3) Two agreeing checks are not believed
when the checks before them swing among themselves: on mpv, climbs not held
are 28% (25 of 90) where the pair rule had made them 32% (34 of 105) and they
were 27% (14 of 51) before it; back at the top after a dip in 239–270 s as
before. AVPlayer unchanged (27%, 94 of 338). (4) Linux times the line while
paused and makes the climb 3 s after Play as a hand-over; nothing is loaded
under the pause (that would need Rust). (5) `PlayerModel.configure` reads the
hand-over runways from `AdaptiveQuality`. Tests: Linux 2961 passed, 4 skipped,
type check clean; Apple, the thirteen classes, 277 on the test iPhone and 302
on the test Apple TV, 0 failed. Remains: everything under "Not run" and
"Still owed" above except the literal; the new manual checks in the same
three files; `COVERAGE.md` rows for these (another session had those files
open).

## The iPad that did not step down (2026-12-23, later the same day)

A report from a real iPad on build 1.7: Auto on, a bad line, no step down.
The iPad has no Auto code of its own (the only iPad branches in the app are
layout), so these are faults on every AVPlayer device. Run on an iPad Air
simulator through a private proxy, QA Show S01E04:

- Build 1.7, opened on a 3.5 Mbps line with Speed check off (as it is by
  default in advanced mode, and as it is skipped on a home address): no
  picture and no step down in 160 seconds, the pill reading Auto. This is
  finding 4 above, fixed in the working tree (the same run: picture at
  480p in under 20 s).
- Build 1.7, line dropped from 40 to 4 Mbps at the top rung: first move
  after 49 s, picture stopped 71 s, at 480p 2 min 12 s after the drop.

Found and fixed here, none of them in the list above: (1) a stall counted
on a stream that is then replaced was never ended, so the next stall, the
one that says a step down was too small, was not counted or timed at all
(`PlayerModel.stallLeftBehind`); (2) a step down decided while an earlier
one was still being lined up waited behind it, its cut-over and two 20 s
settle waits (`autoMoveShouldYield`, `dropsWaiting`); (3) the cooldown held
off a long stall while the stream of a step down was still being brought in
(`AdaptiveQuality.graceInForce`); (4) AVPlayer's reading of a slow line
comes once per segment and was weighted as five seconds whatever it took,
so the first step was sized at twice the line
(`ThroughputEstimator.add(_:over:)`, `linkReadingSpan`); (5) a stream that
fails instead of stalling was reopened at the same rung until the error
card: the reopen is now judged as an opening, and a second failure asks a
rung down (`stepDownAfterFailure`; by unit test only, the simulator's
AVPlayer rode out a line cut for 25 s without failing); (6) a step down's
hand-over that has run the old stream dry is slow to end, the old stream
still fetching over the line the new one needs: the picture stood 18 to 34
s for it where a plain reopen showed one in 7, so a picture held 4 s for a
hand-over now reopens instead (`heldHandOverPatience`). The log now says, at notice level,
whether Auto was on for each stream, each stall and the grace holding it
off, each wait not counted and why, and what sized each move. Tests:
`AutoStallTests` (new), and additions to `AdaptiveQualityTests` and
`ThroughputEstimatorTests`. No number shared with Linux changed. Try
again on the error card, which reopened at the same rung unwatched, is judged
like any other opening after a failure (`PlayerModel.tryAgainMeta`). Linux:
its stall is read from mpv on every sample, so (1) is not there; a newer move
replaces one being readied, so neither is (2); and a step down cuts over as
soon as the old stream runs dry, so neither is (3) (all three by reading).
(5) was not looked at in its port. Not shown in a simulator: Split
View, Slide Over, Stage Manager, an external display, AirPlay, heat and
battery; they are in the iPad's MANUAL.

The same iPad simulator on the final player code, against build 1.7:

| Line | Build 1.7 | Now |
|---|---|---|
| Falls from 40 to 4 Mbps | picture stopped 71 s; 480p 132 s after the drop | stopped 2.5 s; 480p 64 s after the drop, most of that played from what was already read ahead |
| Falls from 40 to 3 Mbps | not run | stopped 11 s; 480p 65 s after the drop |
| Opened at 3.5 Mbps, Speed check off | no picture in 160 s, no step down | picture at 480p in 15 s |
| Opened at 3.5 Mbps, Speed check on | opens at 480p, picture in 6 s | the same (run two builds earlier) |

These are single runs. Which of the two faults the real iPad met is not known.

Tests on the final code, the fourteen Auto classes: iPhone simulator 299 (1
skipped), iPad simulator 299, Apple TV simulator 324, 0 failed. Linux 2961
passed, 4 skipped in the last clean run; no Linux code changed after it. Not
run: the Mac's unit tests (Aquarium was open), UI suites for this change, any
real device, and Linux's Rust, which has still never been compiled.
