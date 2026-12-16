# Apple TV audio sync: a study

December 2026. Branch `claude/tv-sync-study-f746b0`. This is a study only: nothing
in the app has changed. The one prototype is a throwaway copy of
`Tools/SyncMeasure/main.swift` with a modelled television added (strobing
backlight, slow LCD rise). It lives in the session scratchpad and is described in
§6 so it can be rebuilt.

It is meant to feed the "Apple TV audio sync as its own setting, with an animated
walkthrough" work on `apple-tv-audio-sync-demo`.

---

## 1. How a measurement works today, step by step

What the person does is in **bold**; what the code does is under it.

**On the Apple TV**

1. **Settings → Audio → Audio delay → press a frame-rate row** (24, 25, 30, 50, 60 fps).
   Each row shows the delay stored for that rate (`TVSettingsView.AudioSettingsPage`).
2. **The "Flashing images" alert → Play the test.**
   `PlayerModel.playSyncTest(_:)` opens the bundled `SyncTest-<fps>.mov` in mpv (the
   Apple TV always uses mpv; see `EnginePolicy.choose`). It asks the display for
   that frame rate (`DisplayMatch.request`, SDR, 1080p H.264) and waits up to 6 s
   for the HDMI switch, then loops the clip. Audio is stereo PCM decoded from ALAC
   (no AAC priming error). mpv applies `audio-delay` from
   `Preferences.audioDelay(forRate:)`.
3. The clip: a ruler from −300 to +300 ms with a line that sweeps through 0 on the
   beat frame, four dots that count in, and on the beat frame **the whole picture
   inverts for exactly one TV frame** while a 1 kHz, 42 ms beep starts on that
   frame's first sample (2 ms ramps). One beat every ~2 s
   (`Tools/SyncTestClip/make-sync-test.swift`).
4. `SyncCodeOverlay` draws a QR code (300 pt plus a 14 pt white margin, top-right,
   60 pt in from the top and right edges). It reads `AQSYNC:1:<fps>:<delay ms>` in
   the stored sign and is redrawn whenever the delay changes.
5. The clip tells the person to "Swipe down to adjust audio sync". A swipe down
   opens the player panel straight on the **Sync** tab (`RemoteRules.openingTab`):
   −50, −5, value, +5, +50, Reset. The value is shown negated ("+" brings the
   sound forward, like a receiver's lip-sync control).

**On the iPhone**

6. **Settings → Audio → Apple TV → Measure Apple TV sync** (`SyncMeasureView`).
7. **Optionally set "Distance to the speaker"** (stepper, 0–15 m, default 2.5 m).
8. **Tap Measure.** Camera and microphone permission are asked the first time.
   `SyncCapture.perform()`:
   - One `AVCaptureSession` carries the back wide camera and the microphone, so
     every frame and audio buffer is stamped on the session's clock.
   - It picks the fastest format at or under 1080p (240 fps on recent iPhones), turns
     stabilisation off, and sets exposure bias to −1 EV.
   - **Settling, about 1–2 s:** 1 s of auto exposure, then the shutter is locked open
     for the whole frame (1/240 s) at the matching ISO. Up to three 0.35 s passes
     then move the ISO until the brightest 0.1 % of the picture is under 248 and
     over 140. Focus and white balance are locked.
   - **Measuring:** every frame's luma goes to `SyncFlashDetector`: an 8-band,
     linear-light energy over a slow baseline. A flash is a run of bright frames
     under 0.2 s long. Its onset comes from how much of the first lit frame's
     exposure it covered, band by band. A rolling-shutter slope is fitted across
     flashes (`SyncMeasurement.readoutPerBand`). Audio goes to `SyncBeepDetector`:
     a Goertzel filter at 1 kHz every 1 ms over a 2 ms window, with the onset at the
     half-height crossing less half the ramp. Every 0.4 s, until it is found, a frame
     goes to Vision for the QR code.
   - It stops at **8 flash–beep pairs plus the code**, or after **45 s**. Eight beats
     at 2 s means about 16 s of measuring after 1–2 s of settling: **about 18–20 s**
     in all, as the footer says.
   - If no code was read after 8 s, a "Can't read the code?" section appears, asking
     for the rate and what the Sync tab reads now.
9. **The result:** "Set 24 fps to +85 ms", with "The Sync tab reads −20 ms now.
   Swipe down on the clip and press + until it reads this." The arithmetic
   (`SyncAdvice`): late = median(beep − flash) − distance/343 − `inputLatency`;
   stored = delay in force − late; the tab shows −stored rounded to 5 ms. If the
   spread is over 5 ms there is a warning. The Readings section lists flashes, beeps,
   camera, microphone lag, sound travel, median, spread, sensor readout and every
   beat.

**Back on the Apple TV**

10. **Pick up the remote, swipe down, and press −50/−5/+5/+50 until the tab reads
    the number.** +85 from −20 is a 105 ms move: about five presses.
11. **Optionally measure again** to confirm it now reads "In step". The panel has
    to be closed first, because it covers the QR code (see W8).
12. **Repeat 1–11 for every rate the person cares about.** Most people need at least
    60 and 24; Europe adds 25 and 50.

**Count for one rate:** about 4 remote presses to start the clip, 3 phone taps,
about 20 s holding the phone still, then a walk back to the remote for about 6
presses. Two devices and two hand-offs. For five rates it is five times that, with
a display mode switch each time.

---

## 2. What the simulator says about accuracy

The repo already has a Mac harness: `Tools/SyncMeasure/main.swift --simulate`
builds a rolling-shutter camera filming a perfect television and runs the app's
own detector on it. Results (offset 37 ms, 10 beats, readout 0.8 of a frame):

| Camera | TV clip | Condition | Error | Spread |
|---|---|---|---|---|
| 240 fps | 60 | clean | +0.05 ms | ±0.02 ms |
| 240 fps | 24 | clean | +0.05 ms | ±0.02 ms |
| 120 fps | 60 | clean | −0.03 ms | ±0.03 ms |
| 60 fps | 60 | clean | +0.05 ms | ±0.09 ms |
| 240 fps | 60 | code unread (no flash length) | +0.05 ms | ±0.01 ms |
| 240 fps | 60 | heavy sensor noise (12 codes) | +0.23 ms | ±0.01 ms |
| 240 fps | 60 | *modelled TV:* LCD rise τ = 5 ms | −2.07 ms | ±0.61 ms |
| 240 fps | 24 | *modelled TV:* LCD rise τ = 5 ms | −2.10 ms | ±0.66 ms |
| 240 fps | 60 | *modelled TV:* backlight strobe 120 Hz, 50 % duty | −0.25 ms | ±0.95 ms |
| 240 fps | 24 | *modelled TV:* backlight strobe 120 Hz, 50 % duty | −0.24 ms | ±0.94 ms |
| 240 fps | 60 | *modelled TV:* strobe 240 Hz, 30 % duty (BFI-like) | +1.65 ms | ±1.71 ms |
| 240 fps | 60 | *modelled TV:* PWM 960 Hz, 50 % duty | +0.01 ms | ±0.38 ms |


**What this means:** on paper the detector is about **100× more precise than
anyone needs**. The tab steps in 5 ms. ITU-R BT.1359 puts the detectability
threshold at about 45 ms with the sound early and 125 ms with the sound late. ATSC
IS-191 asks broadcasters for +15/−45 ms. What decides whether the answer is right
is not partial-frame reading. It is the **systematic** terms around it (W1–W5)
and the **plumbing** (W6–W9), which the simulator does not model.

---

## 3. Weaknesses

### Accuracy (systematic errors, each a constant offset on every result)

**W1. What instant a video frame's timestamp marks is assumed, not known.**
`SyncFlashDetector.onsetOf` treats a frame's presentation time as the moment row 0
*starts* exposing. Apple documents that all capture outputs share the
synchronisation clock (`AVCaptureSession.synchronizationClock`: "All capture output
sample buffer timestamps are on the synchronization clock's timebase"). It does not
document which instant of the exposure or readout the video timestamp marks. If it
is mid-exposure or end of readout, every result is off by up to exposure + readout
≈ 4.2 + 3.3 ≈ **7 ms** at 240 fps, and more at lower rates. The sign and size are
per sensor, so they may differ between iPhone models.

**W2. The microphone lag may be taken off twice.** `late` subtracts
`AVAudioSession.inputLatency`. Apple documents only "The latency for audio input,
in seconds". It does not say whether `AVCaptureAudioDataOutput` timestamps already
allow for it. Core Audio input timestamps are generally the time the samples were
taken, which would make this a double count. It is small on the built-in mic (a
millisecond or two), but it is the same kind of unknown as W1, and both are
settled the same way (idea A6).

**W3. The distance correction is a design choice that has not been made
explicit.** Taking the acoustic path off (2.9 ms a metre) gives sync *at the
speaker*. A person on the sofa hears the sound that much later anyway; that is
physics, not the TV. Measured from the seat with the correction at 0, the result
gives sync *at the ear*, which is what they asked for. Either is defensible: at the
default 2.5 m the difference is 7 ms, about one tab step. The stepper is the one
concept the screen asks people to understand that does not change the answer much.
**Decided (Scott, 13 Dec 2026): measure at the seat, with no distance correction.**
See A9.

**W4. A real television is not a square flash.** The onset reading assumes the
light steps up and stays flat for one TV frame. Real panels add: LCD pixel rise
(2–10 ms); backlight PWM or black-frame insertion (strobing at 120–960 Hz, often
switched on by "motion clarity" picture modes); OLED sample-and-hold with or without
BFI; and motion interpolation, which might blend a half-bright frame in front of the
flash. Interpolation is likely suppressed here, because a whole-screen inversion
looks like a scene cut, but that is unverified. The prototype in §6 shows the first two
cost at most about 2 ms, which is under a step. Interpolation could move the onset up to half a source
frame early: **21 ms at 24 fps**. Only real hardware can say.

**W5. The clip's audio is stereo; films are 5.1.** mpv decodes everything to PCM
(`audio-channels auto`), so there is no bitstream-decode delay to worry about. That
is good, and better than most players. But many soundbars and AV receivers route
2.0 and 5.1 PCM through different processing (stereo upmix or "surround" virtualiser
against discrete channels), and those paths can differ by 10–30 ms. Film dialogue
comes from the **centre** channel, which the stereo clip never uses. HDR is not an
issue: the clip and the films both reach the TV in the same mode, because mpv sends
SDR (`DisplayMatch`).

### Reliability (the answer is wrong, or there is no answer)

**W6. Delays are kept per frame rate, not per audio output.** On tvOS
`refreshAirPlayHold` is iOS-only (`#if os(iOS)`). A delay measured on an eARC
soundbar is therefore also applied when the Apple TV's audio goes to a HomePod pair,
AirPods (Bluetooth) or the TV's own speakers. tvOS already allows for the latency it
knows about on those routes (`outputLatency`; Apple notes AirPlay can be 2 s).
mpv's audiounit output reads that latency. That is from memory of the mpv source and
should be checked against the vendored build. So the soundbar's extra lag lands on
top of a route that never had it. This is the most likely cause of "it was right
yesterday".

**W7. The QR code is small for its job.** The payload `AQSYNC:1:24:-120` (16
bytes) at error correction level M needs a version-2 code: 25 modules plus quiet
zone. On a 55″ TV the code is about 19 cm across. At 2.5 m the iPhone's wide camera,
in a 240 fps format, sees about 3.5 m of wall over its frame width. That gives
roughly **4 pixels a module**, which is at the edge of what Vision reads reliably
with a locked short shutter, an ISO turned down for the TV's white, and a hand-held
phone. It is scanned every 0.4 s on the whole frame. This is why
"Can't read the code?" exists. The manual check ("read from the sofa at 2–3 m") is
the only test of it.

**W8. The Sync tab covers the code.** The clip invites a swipe down, and the panel
comes down over the top-right corner, where the code is. The UI test says so ("Away
with the panel so the corner is clear"). If the person adjusts while the phone is
measuring, the phone loses the code and much of the top of the flash. If they adjust
and then measure to check, they have to remember to close the panel.

**W9. The phone has to be held still for about 20 s.** Movement throws a "scene
changed" (the 0.2 s rule) and drops a beat. With 8 pairs at one per 2 s, a few
wobbles add up to the 45 s limit and the "only N beats lined up" failure.

### Experience

**W10. Too many hand-offs.** TV, then phone, then TV again, five times. The phone
gives a number that the person then *types in by pressing a remote*. This is the
step most likely to go wrong: wrong direction, wrong rate's clip still open, or
giving up.

**W11. Rates are an expert concept.** "24 fps delay · this clip is 23.976 fps" and
five rows are right for the engine and wrong as a first question. Most people want
"my films" and "everything else".

**W12. The flashing-images warning is required every time, and its copy is
wrong.** It says "about once a second"; the clip flashes once every two seconds. The
flash fills the whole screen with white on blue. WCAG's general flash limit (3 a
second) is respected, but a full-field flash is the most aggressive kind.

**W13. Little feedback while measuring.** A capsule says "24 fps · 3 of 8 beats".
Nothing says the TV is framed correctly, that the beep is loud enough, or which part
is failing until the end.

---

## 4. Ideas: works better

Ranked by value for effort. Size: S ≤ 1 day, M 2–4 days, L a week or more.

### A1. Per-output delays on the Apple TV — **M, top priority**
*What:* key the stored delay by **audio route × rate**. The route is the
`AVAudioSession.currentRoute.outputs` port type plus UID: HDMI (named by the
EDID/port name where tvOS gives one, e.g. "Sonos Arc"), AirPlay, Bluetooth. Keep the
current per-rate table as the HDMI route's, so nothing already set is lost. On a
route with no measured value, fall back to 0 rather than the HDMI value. The Sync
tab's scope line already says which delay it moves; add the route: "24 fps delay ·
Sonos Arc". Watch `AVAudioSession.routeChangeNotification` on tvOS too.
*Why:* removes the biggest correctness hole (W6), which no amount of detector
precision fixes.
*Risk:* low to medium. Route names on tvOS may be generic ("HDMI"); key by UID and
show a friendly name. Migration needs a test.
*Tests:* unit tests for keying, migration and fallback (simulator). The simulator
has one route, so the UI test is a debug hook that fakes a route change. Real
hardware: soundbar against AirPods against TV speakers, in `TV/MANUAL.md`.

### A2. "Apply to Apple TV" from the phone, through the Jellyfin server — **M/L, biggest UX win**
*What:* add the TV's Jellyfin `DeviceId` to the code (`AQSYNC:2:<fps>:<delay>:<device>`).
While a sync clip plays, the TV keeps a session websocket open (`SyncPlay.swift`
already has the socket and message parsing) and posts its capabilities with
`SupportedCommands: ["SendString"]` or a custom command. When the phone has a
result it shows **Apply**: `POST /Sessions/{id}/Command` addressed to the session
with that DeviceId, carrying `AQSYNC-SET:<fps>:<stored ms>`. The TV sets it, the code
redraws, and the phone's camera *sees* the new delay in the next code. That is a
closed loop: the phone can measure once more and show "In step ✓". Keep the remote
presses as the fallback: different server, a user who can't control the TV's session,
or offline.
*Why:* removes the error-prone step (W10) and makes a confirm pass free. The design
rule that "the two apps never need to find each other on the network" still holds:
they don't discover each other, the code says exactly who to talk to, and the server
they both already use carries it.
*Risk:* medium. Jellyfin only lets a user control sessions it owns (or an admin
any). The phone and TV may be signed in as different users: detect this and fall
back. The socket must be torn down when the clip ends.
*Tests:* unit tests for payload v2 and command parsing. A simulator integration test
against the QA server, where the TV simulator plays a clip and a test posts the
command, using `SyncPlayBot`'s pattern for one-simulator testing. Real hardware for
the whole loop.

### A3. Measure every rate in one go — **M** (best after A2)
**Taken out (13 Dec 2026, Scott's call):** one rate at a time only; the TV's run, its version 2 codes and the phone's list of rates are gone. The rest of this section is the history.

**Built (13 Dec 2026, this branch, without A2):** Settings → Audio → *Measure every
rate* plays 60, 24, 50, 25, 30 for 10 s each and closes. The code is version 2
(`AQSYNC:2:fps:delay:step:steps`) with "Rate n of 5" under it. The phone reads the
code throughout, files beats under the code on screen (`SyncTally`, cutting at the
old code's last sighting), and lists every rate's tab number for typing in on the TV.
Not yet run on a real TV: the display switch's blanking eats into each 10 s.

*What:* a "Measure all" clip run on the TV: 60 → 24 → 50 → 25 → 30 (only the rates
the TV accepts; skip the rest if Match Frame Rate is off). Each segment is about 8 s
with a "next: 24 fps" card while the display switches. The phone keeps its camera
running across the switches, reads each segment's code, and groups pairs by the rate
in the code. With A2 it applies all of them. Without A2 it shows a list.
*Why:* five rounds become one, about 1½ minutes hands-off (W10, W11).
*Risk:* medium. HDMI renegotiation blanks the screen for 1–3 s and can confuse the
exposure baseline. The flash detector's "scene changed" reset already copes;
re-settle exposure when the code's rate changes.
*Tests:* unit tests for grouping pairs by code. A TV UI test that the sequence plays
and the code changes rate. Real hardware for the switches.

### A4. Faster run: shorter beat interval, fewer pairs, earlier stop — **S**
**Built (13 Dec 2026, this branch):** 1 s beats in all five clips (15 s loops, about
2.4 MB each), stop at 5 pairs, reach 0.45 s. The ±2 ms agreement test was left out:
five pairs and the existing spread warning are enough.

*What:* stop as soon as **5** pairs agree within ±2 ms (it is 8 now), and make the
beat interval 1 s instead of 2 s (still well under 3 flashes a second). Pairing reach
falls from 0.9 s to 0.45 s, which is still fine for any real offset under ±400 ms.
*Why:* about 18–20 s becomes about **7–8 s**. That halves the time the phone must be
held still (W9) and makes A3 practical. Precision is far beyond need (§2), so fewer
pairs cost nothing that matters.
*Risk:* low. Re-render the clips. The copy in the warning becomes true ("about once a
second", W12).
*Tests:* `PlaySyncMeasureTests` for the stop rule and reach. Run the simulator
harness with 1 s beats. A clip-generator check already verifies every beep's sample.

### A5. A sturdier code — **S**
*What:* (a) a shorter payload. `AQS2:24:-120` still fits version 1 (21 modules)
at level L, or at M with digits only. Fewer modules at the same size means
**bigger modules**, about 5–6 px instead of 4. (b) Make the code bigger: 300 →
about 420 pt. The clip's top-right corner has room. (c) Move it bottom-right, where
the panel never covers it (W8). (d) Scan every frame's `regionOfInterest` once the
code has been seen once, and scan a cropped, upright quarter-frame rather than the
whole 1080p buffer. (e) Keep scanning after the first read, so a delay changed during
measurement is noticed. Today the first code is kept forever.
*Why:* W7 and W8. (e) also fixes a quiet bug: change the delay mid-run and the
advice is computed against the stale value.
*Risk:* low. With A2 the payload grows (DeviceId); use a short hash and keep it
compact. Measure the read distance on real TVs.
*Tests:* `TVSyncCodeTests.testDrawnCodeReadsBack` at the new size and at a quarter
scale. A new unit test that a changed code mid-run updates the advice. Real
hardware: the read distance on a 43″ and a 65″.

### A6. Calibrate the phone once, per model — **M (developer-side)**
**Ready, not measured (16 Dec 2026):** `SyncCalibration` holds one correction per
iPhone model and takes the place of the reported microphone lag for a model that
has one; `Tools/SyncRig` is the light and buzzer, with the steps. The table is
empty until someone runs the rig, so results are unchanged by it so far. The iOS 27
headers still don't say what instant a frame's time marks.

*What:* settle W1 and W2 with a known-zero rig instead of assumptions. An LED driven
from the same audio interface as a speaker, or simpler: the Mac playing a sync clip
to an external display and speaker whose lags are measured once with a photodiode and
the same audio interface. Film it with each iPhone family and store a per-model
constant (`SyncCapture.cameraOffset`), defaulting to 0. Alternatively, prove the
convention with a phone-only check: film the iPhone's own torch, toggled at a known
host time, with a second phone. That needs two phones.
*Why:* turns the two biggest unknowns into numbers. It may show they are already
small.
*Risk:* low code risk; it is lab time.
*Tests:* real hardware only. Record the rig and numbers in `MANUAL.md`.

### A7. Read the flash by its centre, not its first edge — **S, needs hardware first**
*What:* compute the onset two ways: the current first-edge reading, and the light
pulse's centroid minus half the known flash length. Use the centroid when the two
disagree by more than a few ms, which is the sign of a strobing or smeared panel.
*Why:* a centroid is unmoved by symmetric smearing and averages out a strobing
backlight (W4). But the prototype shows the first-edge reading moves only ≤2 ms on
those panels, so this only earns its place if real TVs with motion interpolation turn
out to blend a frame before the flash.
*Risk:* LCD rise is *not* symmetric (slow rise, slow fall), so the centroid is late
by about one time constant. Decide only after A6's rig has seen a few real panels.
*Tests:* add the television models from §6 to `Tools/SyncMeasure --simulate`
permanently, then hardware.

### A8. A 5.1 clip with the beep in the centre channel — **S/M**
**Built (16 Dec 2026):** all five clips are 5.1 with the beep in the centre alone, at
0.7 of full scale so a stereo fold-down is as loud as before. Not yet compared with
the stereo clips on a soundbar.

*What:* render the clips (or one extra per rate) as 5.1 PCM/ALAC with the beep in C
(and L/R quieter), so the soundbar takes the same path film dialogue does (W5).
*Why:* measures the path that matters for lip sync in films.
*Risk:* low. On a stereo route mpv downmixes 5.1 to 2.0 itself, which is fine.
*Tests:* the clip generator's own read-back check. Hardware with a 5.1 soundbar,
comparing the 2.0 and 5.1 clips.

### A9. Measure at the seat; the distance stepper goes — **S, decided**
**Built (13 Dec 2026, this branch):** the stepper and the "Sound travel" reading
are gone; the page says to hold the iPhone where you sit. No Details distance field
was added.

**Decision (Scott, 13 Dec 2026):** the phone is held where the person sits, and
nothing is subtracted for the sound's trip across the room. The result is sync *at
the ear*, which is what people want. Sound takes about 0.9 ms a foot, so across the
3–15 ft people actually sit, the trip is 3–13 ms. That is at most about two tab
steps, and the ear is used to it: people only notice sound arriving early from
about 45 ms and late from about 125 ms. Leaving a forgotten 8 ft default in place
would have been off by −5 to +6 ms over that range anyway.
*What:* take the "Distance to the speaker" stepper off the main screen and set the
correction to 0. The instruction becomes "Hold your iPhone where you sit". Keep a
distance field only under Details, for someone measuring while standing at the TV
(where it would be about 0 anyway). Record the choice in the `SyncAdvice` comment.
The walkthrough and the measure clip say "where you sit" too.
*Why:* one less concept and control, for an answer that changes by less than a
step.
*Risk:* results move by about 7 ms (the old 2.5 m default) for anyone who measured
before. That is within about one step; a release note covers it. Stored delays are
not migrated.
*Tests:* update `SyncAdvice` tests and the UI test that reads the distance stepper.

### A11. The exposure check never saw a clipped picture — **S**
**Fixed (16 Dec 2026):** the check waited for a luma code of 248, and the camera is
asked for video-range luma, whose white is 235. A clipped flash reads early, by up
to a camera frame (4 ms at 240 fps). `SyncExposure` now judges the code by its range,
in up to five passes rather than three.

### A10. Small reliability fixes — **S each**
- Ask the person to rest the phone on something. A Steady/Shaky indicator from Core
  Motion during measuring, with no haptics while capturing (they shake the camera).
- Don't stop on "8 pairs" if the spread is over 5 ms: keep going to 12, then stop
  and warn.
- Log `AVAudioSession.outputLatency` and the route on the TV whenever a sync clip
  starts, so a user's report says what tvOS thought the latency was.
- The "no flash seen" message could say which of the two is missing: the TV not in
  frame (code also unread) or the TV in frame but no flash (code read). The phone
  knows.

---

## 5. Ideas: looks better

### B1. A clean "measure" picture on the clip — **M**
Today one clip serves two jobs: by eye and ear (ruler, sweeping line, count-in dots,
bar, disc, two lines of instructions) and by camera (the inverting flash, the code).
Split them:
- **Measure mode** (opened from the walkthrough or from the phone): a calm
  full-screen field in the app's Deep Water colours, a large soft **pulse ring** that
  contracts to the beat (so people can see it is waiting for the phone), and the
  code in a rounded white card labelled "Point your iPhone here", with the current
  value under it in large type. The flash stays whole-screen and one frame long (the
  detector needs it), but the field can go deep blue to white rather than the
  current mid-blue.
- **Manual mode** keeps the ruler, simplified: the ruler, the line and one beat
  marker. Drop the dots, bar and disc, which repeat each other.
- Both drawn in the generator, so the beep stays sample-locked. The clips must stay
  video files played through mpv, because that pipeline is what is measured, so the
  "intro animations drawn in code" approach doesn't apply to the clip itself. It does
  apply to everything around it (B4).

### B2. The phone's measuring screen as a camera page, not a Form — **M**
- Full-bleed camera with a **TV-shaped frame guide**. It turns green when the code
  has been read: the code's bounding box from Vision tells us where the TV is, so we
  can say "closer" if the code is under ~150 px.
- A row of **beat dots** that fill as each pair lands, with a small flash and tick
  per pair: progress you can feel without reading. Three state chips along the top:
  Code ✓ · Flash ✓ · Beep ✓. Each lights the first time it is seen, so a failing part
  is obvious at once (W13).
- A **result card** that slides up: big "+85 ms" with a before→after dial (−20 →
  +85), the rate, and **Apply to Apple TV** (A2) or "Press + on the remote until it
  reads +85" with a small animated remote. Then "Measure again to check".
- Readings and per-beat numbers go behind a "Details" disclosure. They are good for
  us and noise for everyone else.
- Landscape support: people hold the phone sideways to frame a TV. The preview
  already rotates.

### B3. The Sync tab — **S**
- A **scale** under the number (−300…+300 with the current value as a marker), the
  same scale the manual clip draws, so the two read as one thing.
- "Measured with iPhone · 12 Dec" under the value when it came from a measurement
  (store the source and date with the delay). If the value was changed by hand later,
  show "Adjusted by hand".
- Over a sync clip, a hint line: "Or measure it with the Aquarium app on your iPhone".

### B4. The walkthrough and Settings rows (for the parent session's work) — **S/M**
- In the walkthrough, an animation drawn in code (`IntroAnimations.swift`): a TV, a
  phone held up to it, the flash and a sound wave leaving the speaker at slightly
  different times, closing to "in step". Three beats: *the TV shows a flash and
  plays a beep* → *your iPhone times the gap* → *Aquarium sets the delay*.
- On the TV's Settings → Audio sync page, a **QR code that opens the phone app's
  Measure screen** (`aquarium://settings/sync-measure`; the app already registers
  the `aquarium` scheme). The person doesn't have to find the screen on the phone.
  Pointing the system camera at it is the same gesture as the measurement.
- Rows say "Not measured" rather than "In step" when nothing has ever been set. "In
  step" implies a measurement.
- Group the rows as **Films (24 fps)** and **TV and sport (60 fps)** first, with 25,
  30 and 50 under "More rates" (W11). Offer "Use the 60 fps value for 50" and "Use the
  24 fps value for 25/30" as one-tap copies, since many TVs treat them alike.

---

## 6. The prototype: a television that isn't perfect

A copy of the simulator with three options added:

- `--rise-ms τ`: exponential LCD rise and fall.
- `--pwm-hz f --duty d`: the backlight is on for `d` of every 1/f s, brighter by 1/d
  so the average is unchanged.
- `--mic-lag-ms`: an unmodelled audio delay.

Each row's exposure is integrated numerically (200 steps). A copy is kept outside the repo in the shared side-session notes folder as
`sync-sim-with-modelled-tv.swift`. Build it as `main.swift` together with
`Aquarium/Player/SyncMeasure/SyncDetector.swift`, the same way as `Tools/SyncMeasure`.
Results are in the table in §2 (rows marked "modelled TV").

**What it showed:**

- A slow panel makes the flash read **about 2 ms late** (τ = 5 ms). That is
  systematic, the same every beat, and less than half a tab step.
- A strobing backlight mostly shows up as **spread**: ±1–1.7 ms between beats, with
  the median within 1.7 ms. The 240 Hz / 30 % case (black-frame-insertion-like) is
  the worst, at +1.65 ms. Fast PWM (960 Hz) does nothing.
- The 24 and 60 fps clips behave the same: the onset comes from the leading edge, and
  the flash length only matters when no frame saw the whole flash.
- None of these comes near the 5 ms step. So **W4 matters only for motion
  interpolation**, which this model doesn't include and which needs a real TV. That
  is why A7 (centroid onset) is ranked low: the prototype says the current reading
  is good enough on smeared and strobing panels.

Bug found in passing: the simulator's options must reach it as separate words. In
zsh `./measure-sync --simulate $args` passes the whole string as one argument, and
every option is silently ignored (the run uses the defaults). Worth an "unknown
argument" error in `Tools/SyncMeasure/main.swift`.

---

## 7. Ranked summary

| # | Idea | Kind | Size | Risk | Where it is proven |
|---|---|---|---|---|---|
| 1 | A1 Per-output delays on the TV | works | M | low–med | unit + hardware |
| 2 | A2 Apply to Apple TV via the Jellyfin session (closed loop) | works + UX | M/L | med | sim integration + hardware |
| 3 | A4 1 s beats, stop at 5 agreeing pairs (~8 s) | works | S | low | unit + harness |
| 4 | A5 Sturdier code: shorter payload, bigger, bottom-right, rescan | works | S | low | unit + hardware |
| 5 | B2 Camera-first measuring screen with live chips and result card | looks | M | low | UI tests (sim, mock capture) |
| 6 | A3 Measure every rate in one run | works + UX | M | med | UI + hardware |
| 7 | B1 Calm "measure" clip, simpler manual clip | looks | M | low | generator check + hardware |
| 8 | A6 Per-model phone calibration rig | works | M | low | hardware only |
| 9 | A8 5.1 clip, beep in centre | works | S/M | low | hardware |
| 10 | A9 Measure at the seat, drop the stepper (**decided**) | UX | S | low | unit/UI |
| 11 | B3/B4 Sync tab scale, "measured" provenance, TV QR to open the phone screen | looks | S | low | UI tests |
| 12 | A7 Centroid onset | works | S | needs data | harness → hardware |
| 13 | A10 Small fixes (steadiness, spread-driven stop, TV logging) | works | S | low | unit |

**Test notes for whoever builds these.** The detector is pure Swift and already
runs on the Mac (`Tools/SyncMeasure`). The cheapest strong test for anything in A4,
A5(e) and A7 is a harness case. A UI test of the measuring screen in the simulator
needs a fake `SyncCapture`: the simulator has no camera. Add a test-mode capture that
replays a recorded CSV of flashes, beeps and codes, so B2's states and the result
card can be driven headlessly. Everything about real televisions, routes and code
read distance goes in `TV/MANUAL.md` and the iPhone `MANUAL.md`, per `CLAUDE.md`.
