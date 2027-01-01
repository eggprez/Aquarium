# Aquarium

Linux Jellyfin client, in the `Linux/` folder of the Aquarium repo (the Apple app is in `../Aquarium/`). All paths below are relative to `Linux/`. Tauri 2 (GTK3 + WebKitGTK 4.1) with a TypeScript/Vite frontend in `src/` and Rust in `src-tauri/src/`. Video is libmpv rendered in-process. On Wayland it draws from the `aquarium-video` thread into a `wl_subsurface` (`video_thread.rs`, `surface.rs` `Backend::Wl`). On X11, when there's no wp_viewporter, or with `AQUARIUM_VIDEO_BACKEND=gl`, it uses the GtkGLArea path (`Backend::Gl`), which draws on the GTK thread. Both can hold a second mpv core's render context for a hand-over (`slots.rs`). The project was called FellyJin until 2026-09-23. The local folder still has that name, and so do older notes.

## Build, install, test

- `npm run build` type-checks and builds the frontend. `cargo test` in `src-tauri/` runs the Rust unit tests.
- `npm test` runs the Vitest suites (unit, DOM, and QA-server integration that skips when the server is down). `TESTING.md` has the layers, the known-bug expected failures, the function inventory and the manual desktop checklist.
- `./build-deb.sh` produces the release binary (`src-tauri/target/release/aquarium`) and `aquarium.deb`. Use it (or `npx tauri build`) before any run that shows the UI. A plain `cargo build` has no `custom-protocol` feature, so the webview shows "Could not connect to localhost".
- Run `./bump-version.sh` before a build meant for installing. apt skips a package at the version that's already installed.
- Installing needs interactive sudo (`./reinstall.sh --no-build`). Build the .deb and hand that step to the user.
- Run binaries by absolute path, because the Bash cwd resets between calls.

## Test hooks (env vars, read in `lib.rs`/`main.rs`)

- `AQUARIUM_TEST_PLAY=<file|url>` autoplays. It bypasses `resolve_stream`, so to test Live TV, click a channel via TEST_EVAL instead.
- `AQUARIUM_TEST_SEQUENCE="7:fs,11:bar,15:nobar,18:nofs,22:pip,29:nopip"` drives the player. The steps are `fs nofs bar nobar pip nopip stop play handover`; `handover` swaps to a second player on the same `AQUARIUM_TEST_PLAY` file 8 s further on (debug.log: "hand-over: changed … ms apart").
- `AQUARIUM_TEST_EVAL=<js>` runs JS in the main webview 4 s after start. The app restores its last route, so the script should set `location.hash` itself. It can call `window.__TAURI_INTERNALS__.invoke("jf_request", {path, method, body})` with the real keyring token. To report results, use `new Image().src="http://127.0.0.1:8765/?m=…"` to reach a small Python receiver (CSP allows http images).
- `AQUARIUM_TEST_EVAL_BROWSE=<js>` does the same in each "Open in New Window" window (label `browse-N`, `src/windows.ts`) 4 s after it opens.
- `AQUARIUM_TEST_POINTER=1` enables the `test_pointer_click {x, y}` command: a real GTK press and release on the page at CSS px, which a script-dispatched click can't stand in for on a range input. `tests/e2e/playback.py` uses it.
- `AQUARIUM_TEST_RESIZE=1` enables `test_resize_window {width, height}` (CSS px), which `tests/e2e/server.py` uses for its tiled-window checks and `playback.py` for a full-width bar.
- `AQUARIUM_TEST_AUTO=1` enables `test_auto_move {up}`: Auto takes one step down or up now, by the road its own moves take (a second player lined up and swapped to). `tests/e2e/server.py --only handover` uses it and copies debug.log's `hand-over:` lines into its report. It needs a title of 720p or more; Big Buck Bunny on the QA server is 360p and has no rung to go down to.
- `AQUARIUM_TEST_INPUT=1` sends a synthetic click and touch, `AQUARIUM_TEST_REPLAY` restarts playback mid-stream, and `AQUARIUM_SURFACE_TEST=1` logs geometry, frame gaps and swap times.
- `AQUARIUM_MPV_CONFIG=<dir>`: point it at a copy of `src-tauri/mpv-config` with `mute=yes` as the first line of its `mpv.conf` so test runs stay silent (at the end it falls inside a profile and does nothing).
- `AQUARIUM_MPV_LOG=1` writes mpv's own log to `~/.local/share/aquarium/mpv-logs/`. It's off otherwise, and logs are deleted at launch without it and at sign-out, because they contain the access token. Don't share one without revoking that session.
- `aquarium --action=<continue|shuffle-music|resume-book|open:<itemId>|search:<term>>` is what the launcher's actions and the search provider run; `aquarium --search-provider` serves GNOME Shell's search headless (`desktop.rs`). A test instance (any `AQUARIUM_TEST_*` set) doesn't take the `dev.aquarium.app` bus name, so actions keep going to the user's own copy.
- The debug log is `~/.local/share/aquarium/debug.log`. Test instances share the user's config and log. `tests/e2e/server.py` is the exception: it runs the app in a throwaway HOME/XDG and its own `dbus-run-session`, signed in to the QA server, so copy that setup for any run that signs in.

Working without hands on this machine:
- End test instances with `kill <pid>` and confirm with `kill -0`. MPRIS Quit would close the user's own instance.
- Start a background receiver with `>/dev/null 2>&1`, or the Bash call never returns. Don't `pkill -f receiver.py` (it matches the calling shell); use `pgrep -f "^python3 receiver.py"`.
- Screenshots: `org.gnome.Shell.Screenshot` and the portal are denied. Mutter ScreenCast plus `gst-launch-1.0 pipewiresrc` works; the recipe is in `wayland-spike/README.md`. Frames lag about 3 s.
- `date` here is uutils and mangles `%3N`; use `$EPOCHREALTIME`. perf, strace and gdb need sudo (`perf_event_paranoid=4`), so profile by sampling `/proc/<pid>/task/*/stat`.

## Invariants (each one cost a real investigation)

- Any new video geometry path goes through `surface.rs` `intended_alloc()`, which derives size from the overlay. A hidden widget keeps a stale allocation, and an opaque subsurface covering the toplevel stops Mutter's frame callbacks, which freezes GTK's frame clock.
- Nothing in the page can draw over the video: the video surface sits above the webview. The player bar is 72 px (`BAR_HEIGHT_CSS`), and what floats above it (a card opened from a pill, the scrub image, the Up Next offer) shows through a hole of its own shape that the backend leaves in the video (`player_set_card_hole`, CSS px, `hole.rs`; drawn by the video thread on Wayland and in the GLArea's render on X11). The video's EGL surface has an alpha channel only while a card is open, so zero-copy scanout is kept the rest of the time. There is one hole, so one float shows at a time: an open card, else the scrub image, else the offer (`floating()` in `main.ts`), and `#player-cards` stays over the toasts, which would show through it. Nothing pops up inside the bar itself. Anything new that must appear above the bar goes through `syncCardHole`; a popup anywhere else is hidden behind the picture, and so is a shadow around a card.
- The player bar's pills don't shrink, so every width and state (film, episode, Skip button, Up Next offered) has to fit by hiding some. The breakpoints are in `src/styles.css`; the "tiled:" checks in `tests/e2e/server.py` measure them in the real engine.
- A choice that needs the server to transcode is marked `converts` and goes through `qualityButton`, `qualityOption` or `convertingRow`, which blur it for an account that may not (`api.canTranscode()`). The saved choice is never rewritten: only what it comes to changes, so it is back when the server allows it.
- SVG filters are rasterised at 1x by WebKitGTK and stretched on a 2x screen, so `public/aquarium-logo.svg` has none (`make-icons.sh` strips it from `Aquarium.svg`).
- An Auto quality move runs two mpv cores for a few seconds (`player/handover.rs`), on either video backend. On the GLArea their render contexts are made, warmed and freed on the GTK thread (`Video` in `surface.rs`), so nothing that waits on `Surface` may run there, and `mpv_render_context_report_swap` is never called there: once it has been, mpv expects it for every frame. The page can't know whether the swap was made until `player_hand_over` answers. Until then don't stop the readied stream's encode or load it (`endReadying`, `lineUp` in `playback.ts`): it may be the one playing. A swap announces itself as `aquarium-player-started` with `handedOver: true`, and nothing listening may treat that as a stream opening. `"auto_two_players": false` in config.json falls back to one player reloaded, `"auto_hand_over": false` to a cut.
- mpv's HLS reader opens at the keyframe after the place it is sent to. A stream made ready from here is sent back up to a segment to make up for it (`reachBack` in `handover.ts`), never to before its encode's start, which has Jellyfin start the encode over.
- The loop in `player.rs` that reads mpv's events must not wait for the network: the position the page sees stands still for as long, then leaps, and is taken for a jump. Reports to the server go through `report_after`.
- Pointer-driven UI over the video must ignore out-of-window or repeated `mousemove`s (`fsPointerMoved` in `main.ts`). WebKitGTK turns enter/leave crossings into mousemoves, which caused a reveal/hide loop.
- Avoid infinite CSS animations on screens that stay visible (pulsing dots, skeleton sweeps, spinners). With `WEBKIT_DMABUF_RENDERER_FORCE_SHM`, one 8 px pulsing dot costs about 60% of the main thread and 1.8 W, because each frame repaints the whole 2880×1920 view.
- The WebKit env defaults in `main.rs` (FORCE_SHM, THROTTLE_FPS=60, FORCE_VBLANK_TIMER) were measured; the reasoning is in the comments there. Re-measure before changing them.
- Keep the GtkOverlay as the window's direct child (Window > Overlay > WebView). With the old layout, wry's touch handler panicked on the first touchscreen tap.
- libmpv's property setter is `mpv_set_property`. `Session::command` maps the IPC name `set_property` to it; keep that mapping.
- Don't remove the legacy `fellyjin` migration code without asking: `config::migrate_legacy_dirs`, `secret::LEGACY_SERVICE`/`adopt_legacy` and the localStorage carry-over in `public/theme-boot.js`. It keeps existing installs logged in.
- A finished download is never written over. A second copy arrives in `<id>.new` and takes the folder's place once whole (`promote`; `<id>.old` exists only during the swap, and `sweep` finishes or undoes it at launch). `download_discard` throws away an unfinished one and keeps a finished copy; `download_delete` takes everything.
- `meta.json` is written only through `write_meta`/`edit_meta` (temp file, then rename), and a download folder whose record can't be read is listed, not deleted.
- The frontend queue (`playback.ts`) is what resumes downloads, at launch too; the backend starts nothing by itself. An entry belongs to the account that asked (`owner`) and waits for it.
- Frontend views that fetch server data go through `getCached`/`setCached` (`src/cache.ts`, backed by IndexedDB) with a signature compare, so screens paint instantly and repaint only on change.
- Jellyfin API calls use the `userId=` query routes (`/UserViews`, `/UserItems/Resume`, `/Items?userId=`). Don't send `X-Emby-Token`, because Jellyfin 12 ignores legacy auth by default. The supported range is 10.9–12.x.

## Docs

`WAYLAND-MIGRATION.md`, `WAYLAND-SUBSURFACE-PLAN.md` and `AUTO-HANDOVER-PLAN.md` record completed work: every phase has shipped. Read them for the reasoning, not as a to-do list.

## Environment

Framework laptop with Intel Panther Lake (xe driver), 2880×1920 at scale 2 and 120 Hz, GNOME 50 on Wayland, Mesa 26, libmpv 0.41, GTK 3.24, WebKitGTK 2.52. The ~100 ms stutter every 10 s during playback comes from a gnome-shell main-loop stall, not from the app. While the Claude desktop app is running, gnome-shell CPU numbers are inflated by its repaints.
