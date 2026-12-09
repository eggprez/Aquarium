# Auto quality, phases 1–4: live simulator pass, fixes and re-check

2026-11-01, branch `claude/auto-quality-phase-1-7f0242`. This folder is untracked and isn't part of any commit.

- **Part 1** is the pass on the phase 1–4 code (head 6e6b955).
- **Part 2** is what was fixed afterwards, and the live re-check of those fixes.

## Setup

- **Server.** A new local Jellyfin 12.2 on 127.0.0.1:8196. Everything is in `~/Library/Application Support/AquariumQA/`, and the README there has the account. The old QA server (/tmp, port 8096) had lost its media and config to /tmp cleanup; it was left untouched.
- **Link.** Every device was signed in through `rproxy.py` on 127.0.0.1:8098.
  - One shared server→client cap, set in bits/s.
  - A 50 ms burst allowance.
  - A switch that refuses `/Playback/BitrateTest`.
- **Builds.** This branch, Debug, ad-hoc signed.
  - On the Mac: unsandboxed (`ENABLE_APP_SANDBOX=NO`, no entitlements). This build reads `~/Library/Preferences/scottai.FellyJin.plist` (the demo account), not the sandboxed container (media.bindel.glass).
- **Titles.** QA Show S01, made with ffmpeg: test pattern plus noise, H.264 in MKV, AAC stereo.

| Ep | Picture | Bitrate | Length | Used for |
|---|---|---|---|---|
| E01 | 1080p24 | 5.8 Mbps | 6 min | early iPhone A/B |
| E03 | 4K24 | 22.6 Mbps | 4 min | transcoded opening, fallback |
| E04 | 1080p24 | 15.6 Mbps | 10 min | D (drop and recovery), TV/Mac A–D, pause tests |
| E05 | 1080p24 | 7.54 Mbps | 6 min | the plan's reference title (iPad A/B) |
| E06 | 1080p60 | 12.8 Mbps | 4 min | E (slow encoder) |

- **Evidence.**
  - `logs/` has the player log for every run, with a `T0` line for the moment the title was started.
  - Time to first frame = `first frame` − `opening`.
  - The fixed builds also log one `adapt:` line per decision, a `stall at` line per stall and `climb probe:` lines, each with both averages and the buffer.

## Part 1: the phase 1–4 pass

### iPhone 17 (AVPlayer)

| Case | Result | Evidence |
|---|---|---|
| A unlimited | **Pass** | The probe ran on loopback (no home skip): `11825061 kbps` → Original, 0.6 s |
| A 25 Mbps | **Pass** | E01 `28874 kbps` → Original, 4.3 s. E03 `25715 kbps` → 1080p·16, 2.2 s |
| A 8 Mbps | **Pass** | `8000 kbps` → 720p, 2.5 s |
| A 3 Mbps | **Pass** | `3056 kbps` → 480p, 8.0 s |
| B memory | **Works, value wrong** | No probe. But `3770 kbps remembered` on an 8 Mbps link → 480p (bug 1) |
| C fallback | **Pass** | E03 → 1080p·10, 2.2 s. E01 → Original, by design (it fits 1080p·10 untouched) |
| D drop | **Partial** | 1080p·10, then 3 Mbps → stall after 78 s → straight to 480p. No early drop (bug 3) |
| D recovery | **Partial** | First climb after 66 s, but only to 720p. Original 3 min 9 s later |
| E slow server | **Partial** | E06 at 47–48 fps against 60: the verdict was `server` on the second check, with no step-down. No stall ever counted, so no fix was tried |
| G Settings | **Pass** | Default quality = Auto, no Speed check row (`iphone-settings-video.png`) |

### iPad Pro 11" (AVPlayer)

| Case | Result | Evidence |
|---|---|---|
| A ×4 | **Pass** | Unlimited and 25 → Original (0.5 s, 2.1 s), 8 → 720p (2.5 s), 3 → 480p (2.7 s) |
| B memory | **Works, value wrong** | `1563 kbps remembered` after the 3 Mbps run → 480p on 8 Mbps |
| C fallback | **Pass** | 1080p·10, 2.3 s |
| D | **Partial** | A stall → 480p after 76 s. First climb only to 720p, then Original 4 min 43 s later. The TV runs disturbed the proxy from 18:51:57 (my error) |
| E | **Partial** | `47 fps against 60` → `server` on the next check, no bitrate change |
| G Settings | **Pass** | `ipad-settings-video.png` |

### Apple TV 4K (mpv)

| Case | Result | Evidence |
|---|---|---|
| A ×4 | **Pass** | Unlimited and 25 → Original (0.5 s, 1.0 s), 8 → 720p (6.3 s), 3 → 480p (8.8 s) |
| B | **Pass** | No probe; `3010 kbps remembered` (= the last probe) |
| C | **Pass** | 1080p·10, 3.9 s |
| D | **Fail (climb)** | 99 s at 3 Mbps caused no switch (mpv had about 2 min cached). Then **no climb at all** in 3 min on a free link (bug 4) |
| F Settings | **Pass** | Auto listed first and ticked (`tv-settings-default-quality.png`) |
| F player tab | **Pass** | Auto, Original and the six rungs: 8 cards, all fit (`tv-player-quality-tab.png`) |
| F migration | **Pass** | A TV with a saved 10 Mbps rung kept it, with Auto off. A TV with none came up on Auto |

### Mac (mpv; `player_engine` = mpv)

| Case | Result | Evidence |
|---|---|---|
| A ×4 | **Pass** | Unlimited → Original, 0.35 s. 25 → `24980 kbps` → Original, 1.7 s. 8 → 720p, 9.0 s. 3 → 480p, 10.8 s |
| B | **Pass** | No probe; `3008 kbps remembered` |
| C | **Pass** | 1080p·10, 6.3 s |
| D | **Fail (climb)** | 3 Mbps → stall → 480p after 62 s. **No climb** in 3 min at 20 Mbps (bug 4) |
| E | Not run | The slow-server code is shared; checked on iPhone and iPad |
| G | **Pass** | Settings › Video › Quality has only "Ease off…"; the Speed check is gone. Auto is in the player's Quality menu (`mac-settings-video.jpg`) |

### Watch

Builds. There's no Auto on the Watch.

## Part 2: fixes, and the live re-check

All of these are in both apps, except where marked.

1. **The end-of-stream estimate no longer lowers the memory** (`SpeedMemory.raise`; Linux `rememberNetworkSpeed`).
   - On AVPlayer, the running estimate reads about half the link on a low rung.
   - The likeliest reason: bytes ÷ `transferDuration` over small segments includes each request's round trip.
   - Only a stall's sized step-down, or a probe, may lower the memory now.
2. **Climb probe.**
   - When a climb is due, the app first measures the link with the opening's test download, if a probe is allowed. It then sizes the climb by the higher of the probe and the estimate.
   - If the estimate shows no room above, the probe still runs, to look for room.
   - Probes are at least 3 minutes apart, doubling after each one that finds no room, up to 30 minutes.
   - A probe's answer is saved as the network's memory.
3. **mpv's estimate is fed whenever its cache is reading** (Apple TV and Mac).
   - It used to be fed only below the 20 s read-ahead, which a full 150 MiB cache almost never is.
   - Linux already fed it on `!idle`.
4. **The early drop can fire before the stall.**
   - The 20 s now count from the estimate falling below the rung, not from the buffer going under 10 s. A link at a third of the rung drains the last 10 s in 14 s.
   - Then: the buffer is under 10 s and falling.
5. **Original can be offered to a slow server for MKV/AAC titles.** A transcode whose only reasons are the container or the audio now counts as cheap (`AudioCodecNotSupported` and similar). Apple only.
6. **Every decision and stall is logged** with both averages, the buffer and the encoder verdict.
7. **No encoder check during the opening hold.**
8. **A step-down held for the server's verdict is dropped** once the buffer is healthy again. In the re-check, one went through with 108 s buffered and showed a "still struggling" notice.
9. **TV.**
   - Default quality's two notes no longer both open with "What a stream opens at".
   - The Auto card names the rung it's playing.
10. **Coming back from a pause.**
    - **What was wrong.** Progress reports rode on playback ticks, so a paused stream sent none. Jellyfin stops an encode about a minute after its last report, and deletes its segments.
    - **What the baseline showed** (TV, old build, 4 min paused). The kill came at 19:45:00 and mpv hit `End of file` errors on resume. It came back only because mpv retried and Jellyfin started a fresh encode.
    - **Paused reports.** While paused, a server stream now reports every 20 s on Apple. The Linux backend already reports every 10 s while awake.
    - **Play reopens at the paused position when:**
      - the device slept during the pause, for any server stream. Apple compares the wall clock with the system uptime (30 s threshold). Linux uses a heartbeat gap of over 45 s;
      - a transcode's reports went unanswered for 45 s;
      - the stream failed while paused. The failure is now held until play, instead of being "recovered" into a network that isn't there;
      - or the pause lasted 10 minutes or more.
    - **Early end.** A server stream that reports its end more than 30 s short of its length is reopened at the playhead instead of finishing, within the recovery budget. Apple only.

### Re-check (fixed builds)

| What | Device | Result |
|---|---|---|
| Unit tests | iPhone sim | **121/121**, including 59 adaptive-quality tests. New: climb probe and backoff, early drop on a severe drop, raise-only memory, cheap reasons, held step-down dropped, pause/sleep rules |
| Builds | — | iOS, iPadOS, macOS, tvOS and watchOS all build. Linux not built: no Node or Rust on this Mac |
| Paused 3 min, transcode, slow encoder | iPhone | **Pass.** No kill in the server log (it had been killed before the fix); play resumed in place |
| Paused, app in background 2.5 min | iPhone | **Pass.** Resumed in place. The app kept reporting from the background, so no reopen was needed |
| Paused, network down 75 s | iPhone | **Pass.** `stream failed while paused at 8.8; reopening on play`, then on play `reopening at 8.8`, first frame 1.0 s later, and the position kept advancing. Before the fix: `start failed … Can't reach`, and play couldn't resume |
| Paused through sleep | iPhone | **Pass**, via the debug "pretend it slept" hook: `resume after 21 s paused (asleep 119 s…): reopening at 11.4`, first frame 0.34 s. Control (the same pause without sleep): resumed in place |
| D: drop | iPhone | **Pass (early drop).** `Connection slowing → 480p` 57 s after the drop, with 10 s buffered. A stall still followed while the switch rebuffered at 3 Mbps |
| D: recovery | iPhone | **Pass.** A climb probe ran (15 Mbps at 1080p·10 → correctly no climb). Climbs: 720p 63 s after recovery, Original 3 min later. Run made before the "probe before every climb" refinement |
| mpv climb | Apple TV | **Pass (was a fail).** 3 → 20 Mbps: 480p → 720p, then 1080p·10 exactly 3 min later |

## Bugs and notes, by severity (after the fixes)

1. **Still open: the AVPlayer estimate reads low.** For example `fast 187 slow 294 kbps` on a 3 Mbps link while draining. Its effects are now contained:
   - it no longer lowers the memory;
   - climbs are sized by a probe;
   - drops just go to 480p.

   A better reading would come from AVPlayer's per-segment numbers, or our own resource loader. Not attempted.
2. **The Mac's demo sign-in isn't usable by the ad-hoc Debug builds.**
   - After the test I restored `~/Library/Preferences/scottai.FellyJin.plist` with `defaults import`, and the demo session entry is back.
   - But the main checkout's Debug build (and mine) open signed out and clear it, because the login keychain has no demo token they can read.
   - **The demo server is not active on the Mac.** It needs a fresh sign-in. I put the preferences back once more and didn't sign in to demo.
   - The sandboxed container (media.bindel.glass, `claude`) is unchanged.
3. **A Mac app crash under accessibility queries.**
   - A SwiftUI accessibility stack overflow (`AccessibilityNode.accessibilityLabel` recursing), set off by computer use reading the window during the sign-in transition.
   - Report `Aquarium-2026-11-01-191237.ips`.
   - This is SwiftUI's code, not the app's, but it's a real crash for VoiceOver users if it reproduces.
4. **`aquarium://` links on the Mac open whichever registered build LaunchServices picks**, here an October 25 `zealous-hopper` worktree build. Dev-only.
5. **On the Mac, Resume used a stale cached position** from the home screen's saved copy (`1m left`) after the server position had been reset. Minor; not investigated.

## Not tested, and why

- **Burned-in subtitle swap (E a).** There's no picture-subtitle title: ffmpeg can't encode text into bitmap subtitles. With the engine on Automatic, picture subtitles go to mpv anyway.
- **E remedies (b) and (c) live.** The 0.8x encoder never caused a stall Auto counted within the watch windows. Unit tests cover them.
- **Real sleep.** The simulator can't sleep, and I didn't put your Mac to sleep. The sleep check used a debug hook that adds pretend sleep, through the same code path. On a real device, the uptime clock stops during sleep on macOS, iOS and tvOS.
- **Linux.** Not compiled or run: no Node or Rust here.
- **Real devices.** None.

## What was changed, and restored

| Thing | State now |
|---|---|
| Old QA server (8096) and 8097 proxy | Untouched |
| New QA server (8196) | Running; data in `~/Library/Application Support/AquariumQA`. The launch agent plist is there but **not installed** (installing it was blocked; the README has the commands) |
| 8098 proxy | Still running from this session's scratchpad (sims are signed in through it). A copy is in the QA folder; rate = unlimited |
| Server encoder | Restored (auto threads, auto preset) |
| iPhone 17 sim | Branch build; `autoqa` via 8098 is the active account (`qa` via 8097 still listed) |
| iPad Pro 11" sim | Branch build; signed in as `autoqa`. FlightCheck's location prompt answered "Don't Allow" |
| Apple TV 4K sim | Branch build; signed in as `autoqa` via Quick Connect. **Its demo sign-in is lost** (the ad-hoc build can't read the old token). Shut down, as it was |
| Apple TV 1080p sim | Branch build; original preferences restored from backup; shut down, as it was |
| Mac | Preferences restored (see bug 2). A QA test token from my build is in the login keychain (`FellyJin`, `http://127.0.0.1:8098|…`) |
| Probe test runs | Stopped |
