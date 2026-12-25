# Auto quality without a stop: handing over between two mpv cores

Rewritten 2026-12-24 against `main` at `a5c3c82` (Linux 1.5.3), after the
Phase 0 spike. Paths are relative to `Linux/` unless they start with
`../Aquarium/`. Read `CLAUDE.md` (invariants) and `TESTING.md` ("A move is
readied behind the picture, then reloaded") first.

## What shipped (2026-12-25, Linux 1.5.4)

All five phases, phase 4 (GtkGLArea and X11) included. **This file is a
record**: from section 1 on it is the plan as written before the work. How
the app behaves now is in `TESTING.md` and the headers of `src/handover.ts`
and `src-tauri/src/player/handover.rs`.

**What differs from the plan**

- The GLArea backend has its own standby, so X11 swaps too; only picture in
  picture falls back to the reload.
- mpv opens a Jellyfin stream at the keyframe *after* the place it is sent
  to. The reload skipped up to 7.2 s of the film that way. A readied stream
  is now read back one segment and decoded up to the place (`reachBack`), and
  asked for no sooner than the second segment of its encode (`primePlan`'s
  `opens`). Six reloads afterwards: within 0.6 s of the picture, stopped
  0.45–0.6 s.
- Progress reports left the loop that reads mpv's events (`report_after`): on
  a full line one took 5 s, the position stood and then leapt, and the move was
  dropped as a jump.

**Measured** on the QA server (localhost, muted, laptop on battery in
power-saver, vaapi, Wayland subsurface), with "FX Long Remux" and "FX Long
Direct" (720p H.264) and, for six steps down, "FX Versions" (1080p H.264).
Median, then worst:

| | steps down | climbs | GLArea, 6 + 6 |
|---|---|---|---|
| made | 32 of 34 | 25 of 26 | 12 of 12 |
| the two cores apart, ms | 20, 21 | 21, 42 | 21, 42 |
| readied on the server, s | 1.8, 1.9 | 0.8, 0.9 | 1.4, 1.9 |
| lined up in, ms | 505, 560 | 564, 635 | 553, 628 |
| swapped after it was asked for, s | 4.6, 9.5 | 3.5, 4.6 | 3.9, 7.5 |
| longest frame gap while lining up, ms | 49, 94 | 48, 114 | 58, 71 |
| in the second before, ms | 43, 77 | 43, 110 | 43, 44 |
| across the swap, ms | 11, 52 | 8, 57 | 11, 44 |
| in the second after, ms | 78, 118 | 56, 84 | 51, 81 |

A frame of these films is 42 ms. Every gap over 85 ms before or after a swap
fell within a second of one of GNOME's own stalls. The position never went back.
Not made: two steps down that Auto asked for by itself as the test jumped
ahead (dropped, rightly), and one climb that opened 68 s too far on (below).

- **A slow line** (through `qa-switch-proxy.py`). 4 Mbps: Auto stepped down by
  itself, missed the place, caught up and swapped 12 and 15 s after asking,
  nothing to be seen. 4 Mbps falling to 1.5 as it lined up: the old stream ran
  out, the picture stood 1 s, then swapped. 0.7 Mbps: stood 3.5 s, then
  swapped. 60 kbps: stood for the 8 s limit, `failed (dry)`, then the reload,
  which had to wait for the line (7 to 19 s more).
- **The old encode is stopped** 10–20 ms after the swap (18 of the 18 climbs
  looked at whose old encode was still running, in Jellyfin's log).
- **CPU**, of one core, streaming from the server with the test's own polling:
  12.6–13.2 % alone, 12.4–13.2 % after a swap, 20–48 % for the 4–7 s with a
  second player starting up and lining up. After 18 swaps in one run: 56
  threads and 112 file descriptors, as before the first.

**Not verified**

- **The sound at the swap**, by ear. Every run was muted. If it clicks, ramp
  both volumes over 60 ms.
- A real X11 session, a card open during a swap, plain ALSA with an exclusive
  device, and a 4K or HEVC film: the QA server has none.
- A server that is not on this machine.

**Known, and left alone**

- Every other opening of a transcode (a rung picked by hand, a resume, a jump
  past the cache) still opens at the keyframe after the place and skips to it.
- Where the server copies the picture and does not know its keyframes (an MP4
  with keyframes further apart than its six-second segments), Jellyfin's
  playlist gives the wrong times for an encode that ran from the top, which is
  what it serves for places in about the first 2.5 minutes. Seen once: a climb at 108 s
  opened at 177 s. The swap waited, the climb was given up after 30 s, and
  the old stream played on.
- A long jump can make Auto see a drained read-ahead and ask for a step down,
  which the jump then drops.

## 1. Where things stand

**The policy is the Apple app's**, and has been audited
(`../AUTO-QUALITY-AUDIT.md`). `src/adaptive.ts` decides when to move. This
plan does not touch when; the audit's findings are separate work.

**Half of the hand-over already exists.** Since `407d73d`, Auto's moves go
through `moveQuality` (`src/playback.ts`), with the rules in
`src/handover.ts`:

1. The new stream is asked of the server at a place a little ahead of the
   picture (`handOverLead`, 4–12 s), while the old stream plays on.
2. Its encode is started from this side and waited for (`primeEncode`: the
   playlist's first two segments, then the one before the place; `from` is
   where the encode then runs from).
3. At each status tick `readyingVerdict` decides: wait, load, cut (a step
   down out of read-ahead), give up (a climb out of time or line), or drop
   (the viewer paused, jumped or stopped).
4. **"Load" is still a reload.** `loadReadied` calls `playItem` →
   `player_play`, and `Player::play` (`src-tauri/src/player.rs`) quits the
   mpv core, waits for it, makes a new core and render context, and loads
   the readied stream where the picture is. The encoder's start has been
   taken out of the stop; mpv's teardown, start-up, playlist and first
   segments have not. `handover.ts` says so: "There is one mpv here and no
   second player … so the swap is still a reload."

**What this plan adds is the second player.** Step 4 becomes: a second mpv
core (the "standby") opens the readied stream paused at a point ahead of the
picture, behind it; when the picture reaches that point the two are swapped
on the frame, and the old core goes. The picture never stops. Everything in
steps 1–3 stays, and the reload stays as the fallback.

The model is the Apple TV's, which is also libmpv:
`../Aquarium/Aquarium/Player/Engine/MPVStandby.swift` and
`MPVEngine.handOver` / `change` / `adopt` in
`../Aquarium/Aquarium/Player/Engine/MPVEngine.swift`. Read them before
Phase 2; its loop is a port of theirs.

**Where Linux differs from the Apple TV, by design:**

- *No sound gap.* Both cores hold an audio output at once (checked under
  PipeWire in Phase 0); the standby's is muted until the swap, which is a
  mute flip.
- *One GL context.* The standby's render context lives on the video thread
  beside the playing one. The swap is "draw the other one from the next
  frame": no second surface, zero-copy scanout untouched.
- *A pause or a jump drops the move* (already the rule in
  `readyingVerdict`; the Apple app keeps a paused hand-over waiting).
  Jellyfin stops an encode nobody reads. So the backend never has to hand
  over a paused picture.
- *A rung picked by hand is still a cut* (`switchQuality`): the person
  asked, and a spinner at once says so. Only Auto's moves hand over.

## 2. Rules for whoever implements this

- Start from `main` at `a5c3c82` or later. One agent per phase, in order:
  each depends on the one before. Phase 4 (X11) is optional and may run
  beside Phase 5.
- Every phase carries its tests (root `CLAUDE.md`, "Tests change with the
  app"), updates `TESTING.md` (the function inventory rows and the manual
  list), and ends with the suites it touched run and named: `npm run build`,
  `npm test`, `cd src-tauri && cargo test`.
- Honour the invariants in `CLAUDE.md`, above all: geometry through
  `intended_alloc()`, nothing drawn over the video except through a hole,
  no infinite CSS animations, the `set_property` mapping kept.
- A run that shows the UI needs `./build-deb.sh` first. Sign-in runs copy
  the throwaway-HOME setup in `tests/e2e/server.py`. Use
  `AQUARIUM_MPV_CONFIG` with `mute=yes`. End test instances by pid.
- Backend log lines go through `crate::debug_log_line` with the prefix
  `hand-over:` (the frontend's `handOverLog` already uses it through
  `ui_log`). The end-to-end checks read these lines.
- `"auto_hand_over": false` in `config.json` must keep turning all of it
  off (every move a cut). A second key, `"auto_two_players": false`, turns
  off only the second player (moves are readied and reloaded, as today).
- If a phase's "stop and report" condition is met, stop and report. Do not
  improvise a different design.

## 3. Phase 0 result (done 2026-12-24): the design holds, with three changes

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
context (10–16 ms, off the critical moment); then `quit`. Phases 1 and 2
below are written this way.

**Change 2: let B go one frame late, not early.** A paused core shows its
next frame about 1–2 ms after `pause=no`, not a frame interval later. With
B let go as A reached the target (lead +0.01 s), B was one frame ahead at
the swap (apart −42 ms, both runs). Let go 0.03 s *after* A's clock passed
the target, the two were on the same frame in all five runs (apart 0 ms).
Phase 2's `start_lead` starts at −0.03, not the Apple app's +0.01.

**Change 3: readying costs the playing picture one late frame.** The
warm-up render takes 61–73 ms on the video thread and the context creation
26–55 ms, so one of A's frames is shown about 30 ms late (longest gap
70–76 ms against 42 ms), around ten seconds before the swap. It is under
the 100 ms stop line and a single frame, but it is not nothing. A shader
cache (`gpu-shader-cache-dir`) did not shorten it. Phase 1 tries the
warm-up render straight after one of A's swaps and logs the longest gap
while a standby is made ready, so Phase 5 can judge it on real streams.

**Also found**

- The spike's webview can crash at startup inside the accessibility bridge
  (`spi_register_object_to_path`, WebKitGTK). `NO_AT_BRIDGE=1` avoids it.
  Nothing to do with the two cores; the app was not seen to do it.
- `mpv_render_context_render` waits for the frame's target time, so a
  "render took 41 ms" figure is the wait, not GPU work.

**Still unverified:** an audible click at the mute flip; HLS streams from a
server (opening time, seekable cache for catch-up); both cores decoding for
longer than three frames; 4K or HEVC sources; a release build.

The spike's code: `wayland-spike/` (not in git) with `--twocore`; the three
files it changed are kept in `spikes/auto-handover-phase0/`.

## 4. Phase 1: the video thread holds a standby (`Backend::Wl`)

Files: `src-tauri/src/video_thread.rs`, `src-tauri/src/surface.rs`,
`src-tauri/src/render.rs` and `src-tauri/src/gl.rs` only if a helper is
missing (an offscreen FBO for the video thread; `surface.rs` has one for the
GLArea path: share it, don't write a second). The spike's
`spikes/auto-handover-phase0/video_thread.rs` shows every piece working;
port the idea, not the file (the app's thread has holes, frame callbacks and
`render_skip` logic the spike lacks).

1. **Identify render contexts.** `Msg::Update` becomes `Msg::Update(u64)`.
   `State` gets `next_ctx_id: u64` and three slots: the playing one (today's
   `ctx`), `standby: Option<Slot>` and `retiring: Option<Slot>`, where
   `struct Slot { id: u64, ctx: RenderCtx, dirty: Arc<AtomicBool>, warmed: bool }`.
   Each slot has its own `dirty` flag (today's single `Handle::dirty` moves
   into the slot); the update callback captures the slot's id and flag.
2. **New commands.**
   - `Cmd::Standby { mpv: Arc<Mpv>, reply: AttachReply }`: build a second
     `RenderCtx` exactly as `try_attach` does and store it in `standby`.
     Reply `Err` if there is no EGL window, no playing context, or a standby
     already. Never touches the playing context.
   - `Cmd::Promote { reply: mpsc::Sender<bool> }`: if there is a standby:
     context current; the playing slot moves to `retiring` (dropping any
     earlier `retiring` first), the standby becomes the playing slot; draw at
     once through the normal `draw()` (holes, crop and alpha as they are);
     reply `true`. Otherwise `false`. **Do not free the old context here**
     (Phase 0, change 1).
   - `Cmd::Retire`: free `retiring` with the context current. Log how long
     it took.
   - `Cmd::DropStandby`: free `standby` with the context current.
   - `Cmd::Detach` and `hide()` free `standby` and `retiring` as well.
3. **Updates.** On `Msg::Update(id)`:
   - the playing slot's: as today.
   - `standby`'s: clear its flag, `update()`; on `UPDATE_FRAME`, the first
     frame is rendered for real into an offscreen FBO at `buffer_dims()`
     (`warmed = true`; do it straight after one of the playing slot's swaps
     if that is simple, so the playing picture loses as little as possible),
     every later one is `render_skip()`; then `report_swap()`.
   - `retiring`'s: clear its flag, `update()` (this is what lets the old
     core's video wind down); on `UPDATE_FRAME`, `render_skip()` and
     `report_swap()`.
   - an id that matches none: ignored (a callback from a context already
     freed).
4. **Under `AQUARIUM_SURFACE_TEST`**, log the longest gap between swaps
   while a standby exists, and the gaps in the second either side of a
   promote (the spike's "swap gaps" line), prefixed `hand-over:`.
5. **`Surface` API** (`surface.rs`, next to `attach`/`detach`):
   - `attach_standby(&self, mpv: Arc<Mpv>) -> Result<(), String>`: on
     `Backend::Wl`, send `Cmd::Standby` and wait up to 2 s (never on the GTK
     thread, like `attach`). On `Backend::Gl`:
     `Err("hand-over needs the subsurface backend")`.
   - `promote_standby(&self, mpv: Arc<Mpv>) -> bool`: send `Cmd::Promote`,
     wait up to 500 ms; on `true`, `with_ui` sets
     `ui.video.borrow_mut().mpv = Some(mpv)` so keyboard and pointer input
     go to the new core.
   - `retire_old(&self)`, `drop_standby(&self)`.
   - `adopt_session(&self) -> u64`: bump `next_session` and return it,
     nothing else. (`show()` resets the bar geometry, which would break a
     revealed fullscreen bar.) The old supervisor's `hide_if(old id)` then
     does nothing.
6. Picture-in-picture (`Cmd::Surface`), holes and resizes need no change:
   every slot survives an EGL window rebuild because the EGL context does.
   Say so in a comment and check it by hand once (resize the window while a
   standby is waiting).

Tests (in-module, as `clipped`/`earliest` are tested today): the slot
bookkeeping pulled out as pure functions: an update id routes to the right
slot, a stale id is ignored, promote with no standby is `false`, promote
moves the old slot to retiring, detach and hide clear all three.
`surface.rs`: `attach_standby` on the GL backend is an error.

**Stop and report if** a promote in the real app shows a frame gap over
100 ms with the old context kept as `retiring`.

## 5. Phase 2: the player hands over

Files: `src-tauri/src/player.rs`, `src-tauri/src/mpv.rs`,
`src-tauri/src/lib.rs`.

### 5.1 Refactor first, behaviour unchanged

`Player::play` is one 400-line function. Split out, all existing tests
passing, committed on its own:

- `fn observe_all(session: &mpv::Session)`: the `observe_property` table.
- `fn spawn_supervisor(&self, app, parts: SupervisorParts)`: the
  `tokio::spawn` block. `SupervisorParts` carries `session`, `rx`, `ctx`,
  `my_epoch`, `surface_session`, `lock_duration`, `local_subs`, the exit
  handles, and a new `backlog: Vec<Value>` of events to apply before
  reading `rx`.
- Add `handed_over: Arc<AtomicBool>` to `SessionHandle` and the supervisor.
  When set, the supervisor's exit path does only `exited_flag`,
  `exited.notify_one()` and the log line: no `hide_if`, no
  `active = false`, no ended `player-status`, no `report_stopped`.

### 5.2 `mpv::Options`

Add `paused: bool`, `muted: bool`. With `paused`, write `start` with three
decimals (the standby must land on the frame; today's format is `+{:.1}`).
Extend `every_option_reaches_the_core`.

### 5.3 `Player::hand_over`

```rust
#[derive(Deserialize)]
pub struct HandOverRequest {
    pub play: PlayRequest, // as player_play takes it: url, ctx, subtitles,
                           // title, known_duration, user_agent
    pub target: f64,       // seconds: where the standby is opened
    pub floor: f64,        // the encode runs from here (primeEncode's `from`):
                           // the standby is never sent to before it
    pub eager: bool,       // true for a step down, false for a climb
}
// Serialised as { outcome: "made" | "failed" | "unavailable", at?, lined_up_ms?, why? }
pub async fn hand_over(&self, app: AppHandle, req: HandOverRequest) -> HandOver
pub fn cancel_hand_over(&self)
```

`unavailable` (nothing was changed) when: nothing is playing; the backend
is not `Backend::Wl`; the playing session is live TV or a local file; the
window is in picture-in-picture (left for later); `auto_two_players` is
`false`; a hand-over is already running.

**Locking and cancelling.** `hand_over` holds `transition` for its whole
run. Add `handover_cancel: StdMutex<Option<Arc<AtomicBool>>>` to `Player`.
`play()`, `stop()` and `cancel_hand_over()` set the flag *before* anything
waits on `transition`, so a Stop or a new title is never queued behind a
line-up. The loop checks the flag every pass and returns `failed`
(`why: "cancelled"`) after cleaning up.

**Steps** (names follow `MPVEngine.handOver`):

1. `mpv::Session::start` a standby as `play()` does (same prefs, auth
   header rule, `user_agent` from the request: the frontend passes
   `PRIMER_USER_AGENT`, and it must reach mpv or the server starts a second
   encode) plus `paused: true`, `muted: true`,
   `start: Some(max(target, floor))`, and the old core's `volume`. Apply
   the battery profile if it is on.
2. Copy from the old core by property: `speed`, `audio-delay`, `sub-delay`,
   `sub-visibility`, `sub-scale`, `sub-pos`, `panscan`, `video-zoom`,
   `video-aspect-override`, `brightness`, `contrast`, `saturation`, `gamma`
   (the Apple list `carriedOver`, less what `prefs` already sets).
3. `surface.attach_standby(handle)` on a blocking task. Failure: quit the
   standby, return `unavailable`.
4. `observe_all`, then `loadfile`.
5. **Standby watcher.** Until the swap a small task reads the standby's
   `rx`: on `file-loaded` it adds the request's subtitle files (the same
   `sub_add_commands` call the supervisor makes) and then selects tracks;
   it counts `playback-restart` events (`restarts`); it records an
   `end-file` as `failed`; every other event goes to `backlog`.
   *Tracks:* a transcode holds one audio track, so only subtitles need
   matching: read the old core's selected subtitle from its `track-list`;
   on the standby pick the subtitle whose `external-filename` matches,
   else whose `lang` and `title` match, else leave mpv's choice; `sid=no`
   if the old core had none.
6. **Eager only:** set the old core's `demuxer-max-bytes` to `64KiB` so it
   stops fetching and the line belongs to the new stream (it keeps what it
   holds). Restore `150MiB` on any exit that is not `made`.
7. **The loop**, every 50 ms (finer near the swap):
   - `failed` if: cancelled; the old session is gone; the standby reported
     `end-file`; the viewer paused the old core or its `time-pos` jumped
     (more than 5 s ahead of the clock, or back by more than 1 s:
     `why: "paused"` / `"jumped"`); or 45 s have passed (a backstop: the
     frontend's own limits, 30 s for a climb and 40 s for a step down from
     when the move was asked for, cancel sooner).
   - `now` = old `time-pos`.
   - *Held dry* (eager only): if the old core reports `paused-for-cache`
     or `demuxer-cache-duration < 0.4`, pause the old core and set `held`.
     A `held_dry` flag the supervisor checks keeps this pause **out of
     `Status`** and out of every emit (no "paused" bar, no idle-inhibitor
     release, and the frontend's `readyingVerdict` must not see a pause it
     would drop the move for). Held for more than 8 s without the standby
     holding: `failed` (`why: "dry"`). On any exit that is not `made`,
     unpause.
   - `settled = restarts >= settled_after`;
     `reaches` = standby `demuxer-cache-time`;
     `all` = standby `demuxer-cache-idle`;
     `margin` = 8.0 for a climb, 3.0 eager, 1.5 eager once missed or held;
     `seek_end` = end of the `seekable-ranges` entry of the standby's
     `demuxer-cache-state` that contains its `time-pos` (port
     `MPVCache.seekableEnd`), else `parked_at`.
   - `holds(place)` = settled, and (`reaches >= place + margin`, or `all`
     and `reaches > place + 0.5`), and (`|place - parked_at| < 0.25` or
     `place <= seek_end`), and `place >= floor`.
   - `place` = `max(now, floor)` if held; `now + catch_up` if
     `now > parked_at + 0.25`; else `parked_at`. `catch_up` starts at 1.0.
   - Not `holds(place)`: sleep, continue.
   - First time it holds: log the line-up time; emit `player-handover`
     `{ phase: "lined-up", at }`.
   - `place` differs from `parked_at` (by more than 0.001, or 0.25 when
     held): unless held, set `missed` and
     `catch_up = min(catch_up * 1.5, 4)`; `parked_at = place`;
     `settled_after = restarts + 1`; standby `seek place absolute+exact`;
     continue.
   - Held: `change(standing)`; return `made`.
   - `left = (parked_at - now) / speed`. If `left <= start_lead`: `change`;
     return `made`. Otherwise sleep 50 ms while `left - start_lead > 0.3`,
     else `clamp((left - start_lead) * 600 ms, 1 ms, 20 ms)`.
8. **`change`** (port of `MPVEngine.change` + `adopt`, with Phase 0's
   order):
   1. Unpause the standby; poll its `time-pos` every 1 ms (up to 600 ms)
      until it has moved.
   2. Read both clocks; `apart = old - new`. Unless standing, learn:
      `start_lead = clamp(start_lead + apart * 0.7, -0.15, 0.5)`, a
      `static` starting at **−0.03** (Phase 0, change 2). Log "hand-over:
      changed with the old stream at … and the new at … (N ms apart)".
   3. With nothing awaited between them: `surface.promote_standby(new)`;
      old core `mute=yes`; new core `mute` = the viewer's mute from
      `Status`. If promote returns `false`: pause and quit the standby,
      undo, return `failed`.
   4. Bump `epoch`; mark the old `SessionHandle` `handed_over`; store the
      new `SessionHandle`; `surface.adopt_session()`; reset the per-stream
      fields of `Status` (`buffered`, `chapters`, `buffering`, `drops_*`,
      `hwdec`, `link_bps`, `fetching`, `vo_configured`), keep `active`,
      `paused`, `volume`, `mute`, `speed`, `title`, `item_id`, and set
      `position` to the new clock.
   5. `report_stopped` for the old `ctx` at the swap position (this frees
      the old encode on the server), **then** `spawn_supervisor` for the
      new session with `backlog`, which sends `report_start`. Keep that
      order: a late "stopped" would clear the server's now-playing.
   6. Off the hot path: old core `stop`; wait for `idle-active` (cap 1 s);
      `surface.retire_old()`; old core `quit`; wait for its supervisor's
      `exited`.
   7. `sync_battery_profile`, `mpris::notify()`, emit `player-handover`
      `{ phase: "made", at }` and an immediate `emit_status`.
9. Every exit that is not `made`: `surface.drop_standby()`, quit the
   standby core, restore the old core (fetching, held pause), clear
   `handover_cancel`. The encode is the frontend's to stop or reuse.

### 5.4 Commands and test hook

`lib.rs`: `player_hand_over(app, player, req)` (running
`check_play_target(&req.play.url)` first) and `player_hand_over_cancel`.
Add an `AQUARIUM_TEST_SEQUENCE` step `handover`: hand over to the
`AQUARIUM_TEST_PLAY` address itself, 8 s ahead, `floor` 0, so the swap can
be exercised with a local file and no server (the step bypasses the
"local file" refusal; say so in the code).

### 5.5 Tests

- Pure functions pulled out of the loop, unit-tested with the Swift tests
  as the source of cases
  (`../Aquarium/AquariumTests/TV/TVQualityEngineTests.swift`): `margin`,
  `holds`, `place` (never before `floor`), `next_catch_up`, `nap`,
  `learn_start_lead`, `seekable_end(cache_state_json, pos)`, subtitle
  matching, the jump test.
- `player.rs` mock-runtime tests: `hand_over` with nothing playing is
  `unavailable`; `stop()` and `cancel_hand_over()` during a line-up end it;
  a `handed_over` supervisor emits no ended status and sends no stopped
  report (FakeServer); the stopped report for the old session precedes the
  start report for the new; a held-dry pause never reaches `Status`.
- `tests/e2e/playback.py`: a run using the `handover` step. Passes when
  `debug.log` has "hand-over: changed … ms apart" with `|apart| < 120`,
  `AQUARIUM_SURFACE_TEST` logs no frame gap over 100 ms within 2 s of the
  change, and the bar's position kept advancing.

**Stop and report if** the e2e run can't get `|apart|` under 120 ms or the
frame gap under 100 ms after the start lead has had three swaps to learn.

## 6. Phase 3: `moveQuality` swaps instead of reloading

Files: `src/handover.ts`, `src/playback.ts`, `src/adaptive.ts` (one line,
if any), `tests/unit/handover.test.ts`,
`tests/unit/playback-handover.test.ts`, `TESTING.md`.

Today a readying has two states: asked for, and `ready`. It gains a third:
*lining up*, while the backend holds a standby on the readied stream.

1. **`handover.ts`**
   - `ReadyingLook` gains `standby: "none" | "liningUp" | "failed"`.
     `Verdict` gains `"lineUp"`.
   - `readyingVerdict`, in order:
     - drop rules as today (stopped, paused, jumped);
     - `late` as today (30 s climb, 40 s step down, from when the move was
       asked for) → `giveUp` / `cut`;
     - `buffering` or `runway < RUN_DRY`: a climb gives up, as today. A
       step down cuts, as today, **unless `standby === "liningUp"`**: then
       `wait`. The backend has the old stream held on its last frame and
       swaps the moment the standby holds; it answers `failed` itself
       within 8 s if it can't.
     - `ready` and `standby === "none"` → `lineUp`;
     - `ready` and `standby === "failed"` and the picture has reached
       `from` → `load` (today's reload);
     - otherwise `wait`.
   - `standbyTarget(position, from, lastStandbyLineUp)`: where the standby
     is opened: `max(from + 0.5, position + lead)`, `lead` =
     `clamp(lastStandbyLineUp + 2, 3, 10)`, 5 before any has been timed.
     Constants exported and pinned by tests, like the others.
   - Fix the header: there are now two players; the reload is the fallback.
2. **`playback.ts`**
   - `Readying` gains `standby` and `handingOver: boolean`.
     `lastStandbyLineUp` beside `lastLineUp`, set from `lined_up_ms`.
   - `handOverEnabled()` stays; add `twoPlayersEnabled()`
     (`auto_two_players !== false`). Off, `standby` starts as `"failed"`,
     which is today's behaviour exactly.
   - On `lineUp`: set `standby = "liningUp"` and call
     `invoke("player_hand_over", { req: { play: {…exactly the object
     playItem builds for player_play, with user_agent: PRIMER_USER_AGENT…},
     target: standbyTarget(…), floor: r.from, eager: !r.climb } })`.
     Factor the building of that `req` out of `playItem` into one function
     both use, so the two can't drift.
   - `made`: if the readying is over or `nowPlaying !== r.np` (overtaken
     while the swap was in flight: the new stream is playing, and whatever
     overtook it is about to replace it), only mark `r.loaded` so its
     encode isn't stopped under it. Otherwise: `r.over = true`,
     `r.loaded = true`, `readying = null`; set `np.opts.maxBitrate`,
     `np.opts.audio`, `np.source = r.src`; `tracksApplied = true` (the
     backend carried the subtitle choice; the next track list is only
     recorded); dispatch `aquarium-player-started` with
     `{ inherited: true, continuation: true, handedOver: true }`;
     `r.settle("made")`.
   - `failed` with `why` `"paused"` or `"jumped"`:
     `endReadying(r, "dropped")`. `"cancelled"`: nothing (whoever cancelled
     has ended it). Anything else, and `unavailable`: `standby = "failed"`,
     and look again at once: the next verdict is `load`, `cut` or
     `giveUp` by the rules above, with the encode still warm.
   - `endReadying` and `overtakeReadying`: when `standby === "liningUp"`,
     `invoke("player_hand_over_cancel")` first. `player_play` and
     `player_stop` cancel in the backend too (Phase 2), so a missed call
     here costs nothing.
   - `loadReadied` and `cutInstead` are unchanged.
3. **`adaptive.ts`**: `noteOutcome` needs no change (`made` is `made`).
   `onStarted` with `handedOver`: the picture is already moving, so
   `awaitingPicture = false` and no start-up grace for stalls beyond 5 s.
   Check that the old core's `buffering` during a held-dry swap is not
   counted as a stall against the new rung (`switching` is true until
   `moveQuality` settles; add a test).
4. **The bar note** stays as it is: it goes up when the move is decided
   and is held until `aquarium-player-started` (`barNote.holdForMove`).
   Fix `barNote.ts`'s header where it says Linux cuts over.
5. **Tests** (`tests/unit/playback-handover.test.ts` has the harness):
   every new verdict; `standbyTarget`; `lineUp` calls `player_hand_over`
   with the same `req` `player_play` would get, the primer's User-Agent,
   `floor = from`, and no second PlaybackInfo; `made` updates the playing
   stream and stops no encode; each `failed` reason; `unavailable` falls
   back to the reload at `from`; a step down that runs dry while lining up
   waits, and cuts when the backend then fails; pause, jump, Stop, another
   title, a hand pick and Auto turned off during a line-up each cancel it;
   `auto_two_players: false` never calls `player_hand_over`.

**As built (2026-12-24).** Where it differs from the above:

- `made` is acted on at the `player-handover` event, not at the command's
  answer, which comes after the old core has gone. Until then the page would
  count the new stream's empty read-ahead against a climb and give it up.
- A readying that ends while lining up is settled, and its encode stopped,
  only when the backend answers (`Readying.ending`): the swap may already have
  been made, and then it stands (`made`, and the page follows the new stream).
  Something started in its place is told `overtaken` at once, as before.
- A step down out of its 40 s cancels and loads after the answer.
- `gone`, `nothing-playing`, `another-title`, and a `cancelled` nobody here
  asked for, drop the move: a reload would start a stopped title again.
- The bar's Pause does not send the cancel: the backend sees the pause, and a
  cancel racing it could let a held picture go on playing.
- A second move waits for the first one's core to go rather than be told
  `busy`.
- Backend fix found on the first real streams: mpv opens Jellyfin's HLS at the
  keyframe after the place, 2–7 s on, and the swap skipped that much of the
  film. The swap now waits for where the stream really is (`landed_past`).

## 7. Phase 4 (optional): X11 and no-viewporter machines (`Backend::Gl`)

The same on the GtkGLArea path: `Video` in `surface.rs` gains a standby
and a retiring `(Arc<Mpv>, RenderCtx)`; the standby's update callback
renders its first frame to the offscreen buffer and skips the rest; promote
swaps inside the `render` signal with the area's context current; the old
one is retired as in Phase 1. Until this ships `hand_over` answers
`unavailable` there and the move is readied and reloaded, as today.

**As built (2026-12-25).** The bookkeeping (`Slots`, `Gaps`, freeing a core
elsewhere) moved to `src-tauri/src/slots.rs`, used by both backends. Where it
differs from the above:

- Promote swaps the slots on the GTK thread and queues a draw, not inside the
  `render` signal, which doesn't come while the window is out of sight.
- Making the standby's context (40–75 ms), the warm-up (65–80 ms for a stream
  of another size) and freeing the old context (10–30 ms) each wait for a
  frame to have just been drawn (`Jobs`). They hold up the page too.
- Promote also takes the old core's last frame. One left waiting for a
  `render` that now draws the other core kept the old one from stopping for
  0.2 s.
- Frames nobody sees are taken without waiting for their time, and without
  `report_swap`, which this path never calls.
- The warm-up is needed, as on Wayland: 1080p to 720p, the gap across the swap
  was 14–19 ms with it and 84–91 ms without (three runs each, laptop on
  battery in power-saver, mpv's full scaler chain). A clip handed over to
  itself shows no difference: the shaders are there already.
- Five swaps of a 30 fps clip onto itself: 0 ms apart, 8–29 ms across the
  swap (59 ms once, the first of a run), at most 72 ms in the second after.
- Moving to picture in picture destroys the GL context, so doing it during a
  line-up ends the hand-over (`failed`, `swap`).

## 8. Phase 5: prove it, write it down

1. **End to end against the QA server** (`tests/e2e/server.py`, new
   "handover:" checks; the recipe is in the memory note "Local QA server"):
   play a film on Auto and ask for a step down and then a climb through
   `AQUARIUM_TEST_EVAL` (call `moveQuality` through whatever test handle
   the existing hand-over checks use; add one if there is none). For each,
   from `debug.log` and the status stream: "hand-over: changed" logged;
   position never stood still for more than 0.5 s; no `player-status` with
   `ended`; exactly one new encode on the server (the server's log, as
   TESTING.md's manual step 5 describes); the old play session gone from
   `GET /Sessions` within 10 s; a subtitle chosen before the move still
   selected after it.
2. **On a slow line**: repeat with the server behind a throttling proxy
   run from the test (4 Mbps; `tc` needs sudo). Expect the held-dry or the
   catch-up path in the log, and no cut.
3. **Measure**: 20 hand-overs each way. Report the spread of "ms apart",
   the standby's line-up time, the frame gap at the swap, and the longest
   gap while a standby was made ready (Phase 0, change 3). With the sound
   on, listen for a click at the swap: nobody has yet. If there is one,
   ramp both volumes over 60 ms across the swap instead of flipping mute.
4. **Power**: two cores decode only for the line-up seconds. Confirm with
   the method in the memory note "Power & CPU numbers" that playback power
   is unchanged once the old core has quit, and note the cost while both
   run.
5. **Docs**: `TESTING.md` (the "readied, then reloaded" section becomes
   "readied, then swapped"; manual list: a hand-over in fullscreen with the
   bar revealed, with a Quality card open, Stop during a line-up, next
   episode during a line-up, PiP and X11 fall back to the reload);
   `CLAUDE.md` (one invariant: "an Auto move runs two mpv cores for a few
   seconds; anything that assumes one core per `Player` goes through
   `SessionHandle`", and the `handover` sequence step); the headers of
   `handover.ts` and `barNote.ts`; a "what shipped" note at the top of this
   file.
6. `./bump-version.sh`, `./build-deb.sh`; hand the install to the user.

## 9. Known unknowns

- **Streams from a server.** Phase 0 used local files. How long a standby
  takes to open a primed HLS stream, and whether its seekable cache is
  enough for the catch-up, is first seen in Phase 2's e2e run only with a
  local file, and for real in Phase 5.
- **Two encodes at once.** While the standby lines up, the server runs the
  old encode and the new one (it does today too, during the readying). The
  old one ends with the stopped report at the swap.
- **Plain ALSA with an exclusive device**: the standby's audio output
  can't open. Detect `current-ao` empty on the standby after `file-loaded`
  and answer `unavailable`, so those machines keep the reload.
- **4K and HEVC sources, a release build, both cores decoding for more
  than a few frames**: not measured in Phase 0.
