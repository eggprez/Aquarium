# Auto quality without a stop: handing over between two mpv cores

Written 2026-12-24 as a plan. Paths are relative to `Linux/` unless they start
with `../Aquarium/`. Read `CLAUDE.md` (invariants) and `TESTING.md` first.

## 1. Where things stand

**The policy is already the Apple app's.** `src/adaptive.ts` is a port of
`../Aquarium/Aquarium/Player/AdaptiveQuality.swift` as of Apple 1.7 (when to
step down, when to climb, speed checks, holds). It is not the problem.

**The mechanism is not.** When Auto moves, `adaptive.ts` calls
`switchQuality` (`src/playback.ts:2315`), which calls `playItem`, which calls
`player_play`. `Player::play` (`src-tauri/src/player.rs:419`) quits the running
mpv core, waits for it to shut down, creates a new core, builds a new render
context and loads the new stream at the old position. The picture stands
still, then buffers, for as long as the new transcode takes to start: several
seconds on a good line, 15 s or more on the slow line that caused the move.
`src/barNote.ts` says so in its header: "Linux cuts over rather than handing
over".

**What the Apple app does** (commits `0c615f5`, `be770c5`, `817ea55`):

1. The new stream is opened in a second player *behind the picture*, paused,
   aimed at a point a few seconds ahead of the playhead (the "target").
   The old stream keeps playing from what it has already read.
2. For a step down, the old stream is told to stop fetching, so the line
   belongs to the new one.
3. Once the second player holds a frame at the target and some seconds past
   it, it is started just as the picture reaches the target, and the two are
   swapped. The picture never stops.
4. If the target is missed, the second player is moved to a little ahead of
   the picture (only inside what it has cached) and the swap is made there. If
   the old stream runs dry first, it is held on its last frame and the swap is
   made where it stands.
5. A climb that can't be lined up in time is abandoned and the stream playing
   stays. A step down that can't be lined up falls back to the old cut.

The model for Linux is the Apple TV's version, because it is also libmpv:
`../Aquarium/Aquarium/Player/Engine/MPVStandby.swift` and
`MPVEngine.handOver` / `change` / `adopt`
(`../Aquarium/Aquarium/Player/Engine/MPVEngine.swift:745-1043`), driven from
`../Aquarium/Aquarium/Player/PlayerModel+Playback.swift:17-41` and `:254-489`.
Read those before writing any code; this plan copies their constants.

**Two things Linux can do better than the Apple TV.**

- *No sound gap.* On tvOS only one mpv may hold the audio output, so the sound
  drops out at the swap. PipeWire and PulseAudio let two outputs be open at
  once, so the standby opens its real output muted, and the swap is a mute
  flip on both cores in the same instant.
- *One GL context.* The video thread already owns the EGL context and the
  render context. A second render context for the standby lives beside it, and
  the swap is "draw the other one from the next frame". No second surface, no
  layer juggling, zero-copy scanout untouched.

## 2. Rules for whoever implements this

- The working tree has uncommitted changes (`hole.rs` and friends). Start from
  a commit that includes them; do not revert or rewrite them.
- Phases run in order: each depends on the one before. One agent per phase.
  Phase 5 may run beside phase 4 (different files).
- Every phase carries its tests (root `CLAUDE.md`, "Tests change with the
  app"), updates `TESTING.md`, and ends with the suites it touched run and
  named: `npm run build`, `npm test`, `cd src-tauri && cargo test`.
- Honour the invariants in `CLAUDE.md`, above all: geometry through
  `intended_alloc()`, nothing drawn over the video, no infinite CSS
  animations, `set_property` mapping kept.
- A run that shows the UI needs `./build-deb.sh` first. Sign-in runs copy the
  throwaway-HOME setup in `tests/e2e/server.py`. Use `AQUARIUM_MPV_CONFIG`
  with `mute=yes`. End test instances by pid.
- Log every hand-over step through `crate::debug_log_line` with the prefix
  `hand-over:` in the Apple app's wording (see the `Self.log` lines in
  `MPVEngine.handOver`). The end-to-end test reads these lines.
- If a phase's "stop and report" condition is met, stop and report. Do not
  improvise a different design.

## 3. Phase 0: spike, two cores on one GL context

**Question to settle before anything is built:** can two libmpv cores, each
with `vo=libmpv` and its own `mpv_render_context`, share the video thread's
one EGL context, with VA-API hardware decoding on both?

Work in `wayland-spike/` (throwaway code, not shipped). Extend the existing
spike or write a small Rust binary that:

1. Creates the EGL context and a `wl_egl_window` as `video_thread.rs` does.
2. Starts core A, builds its render context (`render.rs` `RenderCtx::new`,
   `advanced = true`, `NativeDisplay::Wayland`), plays a local H.264 file.
3. After 10 s starts core B the same way on the same thread and context,
   paused at `start=20`, `mute=yes`. For B's update callbacks: call
   `update()`, render its first frame for real into an offscreen FBO of the
   window's size, then `render_skip()` + `report_swap()` for every later one.
4. When A reaches 20 s: unpause B, wait until B's `time-pos` moves, then draw
   B to the window and stop drawing A, mute A, unmute B, drop A's render
   context (context current), `quit` A.

**Record** (in a short "Phase 0 result" section appended to this file):
`hwdec-current` on both cores; the longest gap between swapped frames across
the change (target: under 50 ms at 24 fps, i.e. no missed frame); whether
B's first real frame to the window is late (shader compile); whether both
audio outputs open under PipeWire without an error or an audible click;
CPU while both run.

**If B's first on-screen frame is late** even after the offscreen warm-up,
try warming at the exact buffer size and with the same hole/alpha state.

**Stop and report if** the second render context fails to create, hwdec
falls to `no` on either core, or the frame gap can't be got under 100 ms.
The fallback design is then a second `wl_subsurface` stacked above the
first with its own EGL window (the Apple TV's layer-over-layer shape), and
that needs a new plan.

## 4. Phase 1: the video thread holds a standby (`Backend::Wl`)

Files: `src-tauri/src/video_thread.rs`, `src-tauri/src/surface.rs`,
`src-tauri/src/render.rs` (only if a helper is needed), `src-tauri/src/gl.rs`
(offscreen FBO: move `Offscreen` out of `surface.rs` into `gl.rs` so both
backends use it, or duplicate nothing).

1. **Identify render contexts.** `Msg::Update` becomes `Msg::Update(u64)`.
   `State` gets `next_ctx_id: u64`, `ctx: Option<Slot>`,
   `standby: Option<Slot>` where
   `struct Slot { id: u64, ctx: RenderCtx, dirty: Arc<AtomicBool>, warmed: bool }`.
   Each slot has its own `dirty` flag (today's single `Handle::dirty` goes
   into the slot); the update callback captures the slot's id and flag.
2. **New commands.**
   - `Cmd::Standby { mpv: Arc<Mpv>, reply: AttachReply }`: build a second
     `RenderCtx` exactly as `try_attach` does and store it in `standby`.
     Reply `Err` if there is no `win`, if `ctx` is `None`, or if a standby
     already exists. Never touches `ctx`.
   - `Cmd::Promote { reply: mpsc::Sender<bool> }`: if `standby` is some:
     make the context current, `let old = ctx.replace(standby.take())`, drop
     `old` (context current, as `detach` does), call `schedule_redraw(ZERO)`
     and draw at once, reply `true`. Otherwise reply `false`.
   - `Cmd::DropStandby`: drop `standby` with the context current.
   - `Cmd::Detach` and `hide()` also drop `standby`.
3. **Updates.** On `Msg::Update(id)`: if `id` is `ctx`'s, behave as today. If
   it is `standby`'s: clear its dirty flag, call `update()`; when
   `UPDATE_FRAME` is set, render the first frame for real into the offscreen
   FBO at `buffer_dims()` (`warmed = true`), every later one with
   `render_skip()`; then `report_swap()`. An id that matches neither is
   ignored (a callback from a context already dropped).
4. **`Surface` API** (`surface.rs`, next to `attach`/`detach`):
   - `attach_standby(&self, mpv: Arc<Mpv>) -> Result<(), String>`: on
     `Backend::Wl`, send `Cmd::Standby` and wait up to 2 s for the reply (not
     on the GTK thread, like `attach`). On `Backend::Gl` return
     `Err("hand-over needs the subsurface backend")`.
   - `promote_standby(&self, mpv: Arc<Mpv>) -> bool`: send `Cmd::Promote`,
     wait up to 500 ms; on `true`, `with_ui` sets
     `ui.video.borrow_mut().mpv = Some(mpv)` so keyboard and pointer input
     (`send_input`) go to the new core.
   - `drop_standby(&self)`.
   - `adopt_session(&self) -> u64`: bump `next_session` and store it in
     `session`, nothing else. (`show()` would reset `geom.bar` and re-push
     geometry, which breaks a revealed fullscreen bar.)
5. Picture-in-picture (`Cmd::Surface`) and holes need no change: both slots
   survive an EGL window rebuild because the EGL context does.

Tests (in-module, `video_thread.rs`): the slot bookkeeping as pure functions,
as `clipped`/`earliest` are tested today: an update id routes to the right
slot, a stale id is ignored, promote with no standby is `false`, detach and
hide clear the standby. `surface.rs`: `attach_standby` on the GL backend is an
error.

## 5. Phase 2: the player hands over

Files: `src-tauri/src/player.rs`, `src-tauri/src/mpv.rs`,
`src-tauri/src/lib.rs`.

### 5.1 Refactor first, behaviour unchanged

`Player::play` is one 400-line function. Split out, with no change in
behaviour and all existing tests passing:

- `fn observe_all(session: &mpv::Session)`: the `observe_property` table.
- `fn spawn_supervisor(&self, app, parts: SupervisorParts)`: the
  `tokio::spawn` block. `SupervisorParts` carries `session`, `rx`, `ctx`,
  `my_epoch`, `surface_session`, `lock_duration`, `local_subs`, the exit
  handles, and a new `backlog: Vec<Value>` of events to apply before reading
  `rx`.
- Add `handed_over: Arc<AtomicBool>` to `SessionHandle` and to the
  supervisor. When set, the supervisor's exit path does only
  `exited_flag`/`exited.notify_one()` and the log line: no `hide_if`, no
  `active = false`, no `player-status` ended emit, no `report_stopped`.

Commit this on its own.

### 5.2 `mpv::Options`

Add `paused: bool`, `muted: bool` and `extra: Vec<(String, String)>` (set
last in the initializer). Write `start` with three decimals when `paused` is
set (the standby must land on the exact frame). Extend
`every_option_reaches_the_core`.

### 5.3 `Player::hand_over`

```rust
#[derive(Deserialize)]
pub struct HandOverRequest {
    pub play: PlayRequest,   // url, ctx, subtitles, title, known_duration
    pub target: f64,         // seconds: where the new stream is opened
    pub eager: bool,         // true for a step down, false for a climb
}
#[derive(Serialize)] #[serde(rename_all = "lowercase")]
pub enum HandOver { Made, Failed, Unavailable }
// Made carries what the frontend needs: { at: f64, lined_up_ms: u64 }
pub async fn hand_over(&self, app: AppHandle, req: HandOverRequest) -> HandOver
```

`Unavailable` (nothing was changed; the caller cuts over the old way) when:
no session is playing, the backend is not `Backend::Wl`, the old core is
live TV or a local file, the surface is in picture-in-picture (leave PiP for a
later pass), or a hand-over is already running.

**Locking and cancelling.** `hand_over` holds `transition` for its whole run.
Add `handover_cancel: StdMutex<Option<Arc<AtomicBool>>>` to `Player`.
`play()` and `stop()` set the flag (if any) *before* awaiting `transition`, so
a Stop or a new title is never queued behind a 45 s line-up. The loop checks
the flag every pass and returns `Failed` after cleaning up.

**Steps**, mirroring `MPVEngine.handOver`:

1. `mpv::Session::start` a standby with the same prefs as `play()` plus
   `paused: true`, `muted: true`, `start: Some(target)`, the old core's
   `volume`, and the same auth header and user agent rules
   (`http_auth_header`). Apply the battery profile if it is on.
2. Copy from the old core, by `get_string`/`set`: `speed`, `audio-delay`,
   `sub-delay`, `sub-visibility`, `sub-scale`, `sub-pos`, `panscan`,
   `video-zoom`, `video-aspect-override`, `brightness`, `contrast`,
   `saturation`, `gamma` (the Apple list `carriedOver`, less what `prefs`
   already sets).
3. `surface.attach_standby(handle)` on a blocking task. Failure:
   quit the standby, return `Unavailable`.
4. `observe_all`, then `loadfile`.
5. **Standby watcher.** Until promotion, a small task reads the standby's
   `rx`: on `file-loaded` it runs `add_subtitles` (same call as the
   supervisor) and then selects tracks (below); it counts `playback-restart`
   events (`restarts`); it records an `end-file` (error or not) as `failed`;
   every other event is pushed to `backlog`.
   *Tracks:* read the old core's selected audio and subtitle from its
   `track-list`. On the standby pick the track of the same type whose
   `external-filename` matches, else whose `lang` and `title` match, else
   leave mpv's choice; `sid=no` if the old core had none.
6. **Eager only:** set the old core's `demuxer-max-bytes` to `64KiB` so it
   stops fetching (it keeps what it holds). Restore `150MiB` on any exit that
   is not `Made`.
7. **The loop**, every 50 ms (finer near the swap, see below). Names follow
   the Swift code:
   - Fail if cancelled, if the old core's session is gone, if `failed`, or
     past the deadline: 30 s for a climb, 45 s eager; while the viewer has
     paused, the deadline is pushed to at least 30 s from now.
   - `now` = old `time-pos`.
   - *Held dry* (eager only, viewer not paused): if the old core reports
     `paused-for-cache` or `demuxer-cache-duration < 0.4`, pause the old core
     and set `held`. Set a `held_dry` flag the supervisor checks so this
     pause is **not** applied to `Status` or emitted (no "paused" bar, no
     idle-inhibitor release). On any non-`Made` exit, unpause if the viewer
     had not paused.
   - `settled = restarts >= settled_after`;
     `reaches` = standby `demuxer-cache-time`;
     `all` = standby `demuxer-cache-idle == yes`;
     `margin` = 8.0 for a climb, 3.0 eager, 1.5 eager once missed or held;
     `seek_end` = end of the `seekable-ranges` entry of
     `demuxer-cache-state` that contains the standby's `time-pos` (port
     `MPVCache.seekableEnd`), else `parked_at`.
   - `holds(place)` = settled, and (`reaches >= place + margin` or `all` and
     `reaches > place + 0.5`), and (`|place - parked_at| < 0.25` or
     `place <= seek_end`).
   - `place` = `now` if held; `now + catch_up` if `now > parked_at + 0.25`;
     else `parked_at`. `catch_up` starts at 1.0.
   - Not `holds(place)`: sleep, continue.
   - First time it holds: emit `player-handover` `{ phase: "lined-up",
     at: place or null when held }` and log the line-up time.
   - Viewer paused and `place == parked_at`: wait (100 ms), continue. The
     swap is made after play resumes. A hand-over never unpauses.
   - `place` differs from `parked_at` (by more than 0.001, or 0.25 when
     held): unless held, set `missed` and `catch_up = min(catch_up * 1.5, 4)`;
     `parked_at = place`; `settled_after = restarts + 1`; standby
     `seek place absolute+exact`; continue.
   - Held: `change(standing)`; return `Made`.
   - `left = (parked_at - now) / speed`. If `left <= start_lead`: `change`;
     return `Made`. Otherwise sleep 50 ms while `left - start_lead > 0.3`,
     else `clamp((left - start_lead) * 600 ms, 2 ms, 20 ms)`.
8. **`change`** (port of `MPVEngine.change` + `adopt`):
   1. Unless the viewer is paused: unpause the standby and poll its
      `time-pos` every 3 ms (up to 600 ms) until it has moved.
   2. If the viewer paused in that moment, pause the standby again.
   3. Read both clocks; `apart = old - new`. Unless standing, learn:
      `start_lead = clamp(start_lead + apart * 0.7, -0.15, 0.5)`. It is a
      `static` (`AtomicI64` of microseconds), starting at 0.01. Log
      "hand-over: changed with the old stream at … and the new at … (N ms
      apart)".
   4. In this order, with nothing awaited between the first three:
      `surface.promote_standby(new_handle)`; old core `mute=yes`; new core
      `mute` = the viewer's mute state from `Status`. If promote returns
      `false`: pause and quit the standby, undo, return `Failed`.
   5. Bump `epoch`; mark the old `SessionHandle` `handed_over`; store the new
      `SessionHandle`; `surface.adopt_session()`; reset the per-stream fields
      of `Status` (`buffered`, `chapters`, `buffering`, `drops_*`, `hwdec`,
      `link_bps`, `fetching`, `vo_configured`) but keep `active`, `paused`,
      `volume`, `mute`, `speed`, `title`, `item_id`, and set `position` to the
      new clock.
   6. `report_stopped` for the old `ctx` at the swap position (this is what
      frees the old encode on the server), **then** `spawn_supervisor` for
      the new session with `backlog`, which sends `report_start`. Keep that
      order: a late "stopped" would clear the server's now-playing.
   7. Off the hot path: old core `quit`; wait for its supervisor's `exited`.
   8. `sync_battery_profile`, `mpris::notify()`, emit `player-handover`
      `{ phase: "made", at }` and an immediate `emit_status`.
9. Every exit that is not `Made`: `surface.drop_standby()`, quit the standby
   core, restore the old core as described, clear `handover_cancel`.

### 5.4 Command and test hook

`lib.rs`: `#[tauri::command] async fn player_hand_over(app, player, req)`
running `check_play_target(&req.play.url)` first; register it. Add an
`AQUARIUM_TEST_SEQUENCE` step `handover` that hands over to the same
`AQUARIUM_TEST_PLAY` address 8 s ahead, so the swap can be exercised with a
local file and no server.

### 5.5 Tests

- Pure functions pulled out of the loop and unit-tested with the Swift tests
  as the source of cases
  (`../Aquarium/AquariumTests/TV/TVQualityEngineTests.swift`,
  `../Aquarium/AquariumTests/Shared/HandoverLeadTests.swift`): `margin(eager,
  missed, held)`, `holds(...)`, `place(...)`, `next_catch_up`, `nap(left,
  lead)`, `learn_start_lead`, `seekable_end(cache_state_json, pos)`, track
  matching.
- `player.rs` mock-runtime tests: `hand_over` with nothing playing is
  `Unavailable`; `stop()` during a line-up cancels it; a `handed_over`
  supervisor emits no ended status and sends no stopped report (FakeServer);
  the stopped report for the old session precedes the start report for the
  new; a held-dry pause never reaches `Status`.
- `tests/e2e/playback.py`: a `handover` run using the new sequence step.
  Passes when `debug.log` has "hand-over: changed … ms apart" with
  `|apart| < 120`, `AQUARIUM_SURFACE_TEST` logs no frame gap over 100 ms
  within 2 s of the change, and the bar's position kept advancing.

## 6. Phase 3: the frontend asks for a hand-over

Files: `src/playback.ts`, `src/adaptive.ts`, `src/barNote.ts`, `src/api.ts`,
`src/main.ts` (bar note wiring only), tests in `tests/unit/` and `tests/dom/`.

1. **`api.stopTranscode(playSessionId)`**: `DELETE
   /Videos/ActiveEncodings?deviceId=…&playSessionId=…` through `jf_request`
   (the Apple app's `JellyfinClient.stopTranscode`). Errors are swallowed.
2. **`handoverLead(runway, lastLineUp)`** in `playback.ts`, a direct port of
   `PlayerModel.handoverLead` with the same constants (max 12, floor 4,
   untimed 10) and its unit tests (`HandoverLeadTests.swift`). Keep
   `lastHandoverLineUp` in module state, set from `lined_up_ms`.
3. **`switchQuality`**: before the existing `playItem` call, try
   `handOverTo(np, maxBitrate, meta)` when all hold: streaming (not local,
   not live), the last status was active and not buffering, `pos > 1`,
   `duration > 0`, `pos + 12 < duration - 30`, and `meta.atOnce` is not set
   (add `atOnce?: boolean` to `StartMeta` for callers that must cut:
   `onNoPicture`, the pause-reopen at `playback.ts:2657`). This covers Auto's
   moves and a rung picked by hand in the Quality card alike.
4. **`handOverTo`**:
   - `target = pos + handoverLead(buffered - pos, lastHandoverLineUp)`.
   - `resolvePlayback` with `startTicks` at `target`, the same `audio`,
     `copiesUpTo` and force rules `playItem` uses. One retry after 500 ms on a
     network error. If it still fails and the move is Auto's own
     (`meta.inherited`): leave the stream playing, tell `adaptive`
     (`noteMoveNotMade`), return "stayed". Otherwise fall through to the cut.
   - Do **not** touch `nowPlaying.opts`/`source` yet. The pill and Quality
     card stay on what is playing.
   - `invoke("player_hand_over", { req: { play: {…same shape as player_play…},
     target, eager: !meta.up } })`. Pass `up` in `StartMeta` from
     `adaptive.stepUp`; a hand pick is eager.
   - `made`: if `nowPlaying !== np` (overtaken), `stopTranscode` the new
     session and return. Else set `np.opts.maxBitrate`, `np.source`, set
     `tracksApplied = true` (the backend carried the tracks; the next track
     list is only recorded), and dispatch `aquarium-player-started` with
     `{ inherited, continuation: true, handedOver: true }`.
   - `failed`: `stopTranscode` the new session. A climb of Auto's stays where
     it is (`adaptive.noteClimbFailed`); anything else falls through to the
     existing cut **at the position now**, not the one captured earlier.
   - `unavailable`: `stopTranscode` the new session, fall through to the cut.
5. **`adaptive.ts`**:
   - `HAND_OVER_RUNWAY` 20 → 40 (the Apple app's figure for mpv: its HLS
     reader takes longer to line up, so the step down is asked for sooner).
   - `noteClimbFailed()`: `holdClimb(current index)`, clear `lastUpshiftAt`
     and `lastSwitchWasClimb`. `noteClimbAbandoned()` (cancelled by the
     viewer): no hold. `noteMoveNotMade(wasDown)`: re-arm so the move is
     asked for again on the next evidence. Port the three from
     `AdaptiveQuality.swift:778-800` with their tests.
   - `switching` stays true for the whole hand-over, so no second move starts.
   - `onStarted` with `handedOver`: `awaitingPicture = false` (the picture is
     already moving), and `streamStartedAt` gets no `STARTUP_GRACE` stall
     amnesty beyond 5 s.
6. **The bar note** (`barNote.ts`, `main.ts:2781-2794`): with a hand-over the
   notice goes up **3 s before the swap**, not when the move is decided (the
   Apple app's `bitrateNoticeLead`). Add `holdForHandOver(text, showAtPosition)`:
   hidden until a status tick's position reaches `showAtPosition`; moved when
   `player-handover` `lined-up` reports a different `at`; released 3 s after
   `player-handover` `made`; cleared on `failed`. The cut path keeps
   `holdForMove`. Fix the header comment. No animation that runs forever.
7. Tests: unit tests for `handoverLead`, the `canHandOver` conditions, each
   `handOverTo` outcome with the bridge mocked (`tests/helpers/tauri.ts`),
   the three new adaptive notes, and `BarNote`'s new hold. A DOM test that the
   Quality pill keeps the old rung until `made`.

## 7. Phase 4: bring the policy up to the Apple app's

`adaptive.ts` matches Apple 1.7. These later Apple commits changed
`AdaptiveQuality.swift` and have not been ported. For each, read
`git show <hash> -- Aquarium/Aquarium/Player/AdaptiveQuality.swift
Aquarium/AquariumTests/Shared/AdaptiveQualityTests.swift` and port the policy
change and its tests into `src/adaptive.ts` and `tests/unit/`:

| Commit | What changed |
|---|---|
| `be770c5` | How soon a read-ahead empties goes by its last 20 s (`longTrail`). |
| `817ea55` | Climbs more conservative; a check while paused, the climb lined up after play; Auto's own opening gets no manual grace. |
| `7706866` | A slow spell holds a climb back ten minutes, not longer. |
| `349a32d` | A check short of a climb's share is "no room" and waits longer. |

Skip anything that only concerns AVPlayer or the "plain file" case (`e55a994`):
Auto on Linux is transcode-only. List what was skipped and why in the commit
message.

## 8. Phase 5: X11 and no-viewporter machines (`Backend::Gl`), optional

Same idea on the GtkGLArea path: `Video` (`surface.rs:207`) gains
`standby: Option<(Arc<Mpv>, RenderCtx)>`; the standby's update callback
renders its first frame to `Offscreen` and skips the rest; promote swaps
`mpv`/`render` inside the `render` signal with the area's context current.
Until this ships, `hand_over` returns `Unavailable` there and the app cuts
over as it does today, which is the Apple app's own staging (tvOS first).

## 9. Phase 6: prove it, write it down

1. **End to end against the QA server** (`tests/e2e/server.py`, new
   "handover:" checks; QA server recipe in the memory note "Local QA
   server"): play a film on Auto, call `switchQuality` down and then up
   through `AQUARIUM_TEST_EVAL`, and for each assert from `debug.log` and the
   status stream: "hand-over: changed" logged; position never stood still for
   more than 1.5 s; no `player-status` with `ended`; the old `PlaySessionId`
   is no longer in `GET /Sessions`' transcodes within 10 s; subtitles chosen
   before the move are still selected after it.
2. **On a slow line**: repeat with the server throttled to 4 Mbps (`tc` needs
   sudo, so hand the user the command, or use a throttling proxy in front of
   the QA server run from the test). Expect the held-dry path or the catch-up
   path in the log, and no cut.
3. **Measure**: 20 hand-overs each way; report the spread of "ms apart",
   line-up time, and frame gap at the swap. Power: two cores for the line-up
   seconds only; confirm with the method in the memory note "Power & CPU
   numbers" that idle playback power is unchanged after the old core quits.
4. **Docs**: `TESTING.md` (new checks, the manual list: hand-over in
   fullscreen with the bar revealed, with a Quality card open, while paused,
   Stop during a line-up, next episode during a line-up, PiP falls back to
   the cut), `CLAUDE.md` (one invariant: "a quality change hands over between
   two cores; anything that assumes one mpv core per `Player` must go through
   `SessionHandle`"), the header of `barNote.ts`, and a "what shipped" note at
   the top of this file.
5. `./bump-version.sh`, `./build-deb.sh`; hand the install to the user.

## 10. Known unknowns

- **Opening cost.** ffmpeg's HLS reader fetches a playlist's first two
  segments whatever the start (measured on the Apple TV, 3 s on a good line),
  which makes Jellyfin start an encode at the top and restart it at the
  target. The hand-over hides that cost behind the picture; it does not remove
  it. If line-ups measured in phase 6 are over ~8 s on a good line, look at
  priming the encode at the target segment first (the idea of
  `../Aquarium/Aquarium/Player/Engine/EncodePrimer.swift`, same User-Agent as
  mpv) as a follow-up.
- **`DELETE /Videos/ActiveEncodings` on Jellyfin 12** has not been checked
  against a 12.x server. The stopped report already frees the old encode; this
  call only matters for a standby that was never played.
- **Two audio outputs** are assumed fine on PipeWire and PulseAudio. If phase
  0 hears a click at the swap, ramp both volumes over 60 ms across it instead
  of flipping mute. On plain ALSA with an exclusive device the second output
  can't open: detect `current-ao` empty on the standby after `file-loaded`
  and fall back to the Apple TV's order (old core quits, then `ao-reload` on
  the new), accepting the gap there.

## Phase 0 result (2026-12-24): the design holds, with three changes

Run in `wayland-spike/` (`--subsurface --twocore`, see its README), debug
build, this laptop (Panther Lake, xe, Mesa 26, libmpv 0.41, GNOME 50), window
buffer 2560×1440, both cores muted. Seven runs: Sintel onto itself, and the
QA fixture "FX Versions" 1080p onto its 720p file (H.264, 24 fps), which
stands in for a step down. Local files only: no HLS, no server.

**It works.** Two cores, each with `vo=libmpv` and its own advanced-control
render context, share the video thread's one EGL context.

| Question | Result |
|---|---|
| Second render context creates | Yes, every run. 26–55 ms on the video thread. |
| `hwdec-current` | `vaapi` on both cores in every run, before and after the swap. |
| Frame gap across the swap | 9–13 ms (five runs). Normal frame interval is 42 ms, so no frame is missed. No VO or decoder drops on B afterwards. |
| B's first on-screen frame | On time after the offscreen warm-up (8–10 ms draw). Without the warm-up: 77 ms draw, 83 ms gap. The warm-up is needed. |
| Two audio outputs | Both open under PipeWire with no error. `pw-dump` shows B's stream `suspended` while B is paused and `running` after the swap; A's goes when A quits. **Not checked by ear** (runs were muted). |
| CPU | Whole process 8.5–9.6 % of a core with A alone, 11.3–13.2 % from B's start to the swap. B is paused for nearly all of that, so "both decoding" was only measured for three frames. |
| Time for B to line up | 190–320 ms from creating the core to paused at the target (local file). |

**Change 1: the old render context must not be freed at the swap.**
`mpv_render_context_free` on a core that is still playing blocked the video
thread for 241 ms (263 ms frame gap, 5 dropped frames). What works: at the
promote, set the old context aside as `retiring` and keep answering its
update callbacks (`update()`, and `render_skip()` + `report_swap()` on a
frame); send the old core `stop`; when it reports `idle-active`, free the
context (10–16 ms, off the critical moment); then `quit`. So:

- Phase 1 item 2: `Cmd::Promote` moves the old slot into a third slot,
  `retiring: Option<Slot>`, instead of dropping it. Add `Cmd::Retire` (free
  `retiring` with the context current) and serve `Msg::Update(id)` for it.
  `Cmd::Detach`, `hide()` and a second promote drop `retiring` too.
  `Surface` gets `retire_old()`.
- Phase 2 order at the swap: promote → old mute, new unmute → old core
  `stop` → wait for `idle-active` (cap 1 s) → `retire_old()` → old `quit`.

**Change 2: let B go one frame late, not early.** A paused core shows its
next frame about 1–2 ms after `pause=no`, not a frame interval later. With
B let go as A reached the target (lead +0.01 s), B was one frame ahead at
the swap (apart −42 ms, both runs). Let go 0.03 s *after* A's clock passed
the target, the two were on the same frame in all five runs (apart 0 ms).
Phase 2's `startLead` should start at −0.03, not +0.01, and its learning
rule keeps it there. The Apple figure does not carry over.

**Change 3: readying costs the playing picture one late frame.** The
warm-up render takes 61–73 ms on the video thread and the context creation
26–55 ms, so one of A's frames is shown about 30 ms late (longest gap
70–76 ms against 42 ms), around ten seconds before the swap. It is under
the 100 ms stop line and a single frame, but it is not nothing. A shader
cache (`gpu-shader-cache-dir`) did not shorten it. Phase 1 should try the
warm-up render straight after one of A's swaps, and log the longest gap
while a standby is made ready so Phase 6 can judge it on real streams.

**Also found**

- The spike's webview can crash at startup inside the accessibility bridge
  (`spi_register_object_to_path`, WebKitGTK). `NO_AT_BRIDGE=1` avoids it.
  Nothing to do with the two cores; the app was not seen to do it.
- `mpv_render_context_render` waits for the frame's target time, so a
  "render took 41 ms" figure is the wait, not GPU work.

**Still unverified:** an audible click at the mute flip; HLS streams from a
server (opening time, seekable cache for catch-up); both cores decoding for
longer than three frames; 4K or HEVC sources; a release build.

### Before Phase 1: this plan is behind `main`

The plan was written against `linux-menu-card-only` at `372db66`. `main`
has since gained a different hand-over for Linux (commit `407d73d`,
`src/handover.ts`, `moveQuality` in `playback.ts`): one mpv, the new
stream's encode primed on the server ahead of the picture, then a reload.
It already has `handOverLead`, `canHandOver`, the 40 s runway and the
User-Agent rule. Sections 1, 5 and 6 here do not know about it. Phases 2–4
need rewriting on top of it before any agent starts: the two-core swap
should replace the reload at the end of `moveQuality`, and keep the
priming.
