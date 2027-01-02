# Apple TV: the manual checklist

What only a real Apple TV, a real Siri Remote and a real television show.
The automated suite (`COVERAGE.md`) runs on the "Aquarium Test Apple TV"
simulator, which has no touch surface, no HDMI, no display modes and no
home-screen shelf worth trusting. Run this list on hardware before a tvOS
release, signed in to the QA server (`suite-tv`, or a spare account) unless a
line says otherwise. Write the date, the Apple TV model, tvOS version, TV and
soundbar/receiver model next to each pass.

Fixtures are the keys in `~/Library/Application Support/AquariumQA/fixtures.json`.

## 1. The Siri Remote's touch surface

The simulator only gets swipes from the debug hook (`aquarium.remote.swipe*`),
which sends ten even steps. A thumb doesn't.

- [ ] Paused, a slow swipe right scrubs: knob ringed, time pill and trickplay
      thumbnail above it (FX Long Direct Play has 320 px trickplay).
- [ ] A full-width swipe moves about an eighth of the title (2:30 on the
      20-minute FX Long Direct Play), never less than a minute on short ones.
- [ ] Playing, a swipe moves nothing. Resting a thumb on the pad moves nothing.
- [ ] After a scrub, a click jumps; the bar says "Menu to go back to …"; Menu
      returns there.
- [ ] Clicking the left/right *edges* of the clickpad skips 10 s (or the
      Settings interval) and shows the running "+30 s" total; clicking the
      centre pauses. Try on both the 2nd-gen (clickpad ring) and 1st-gen
      (glass touch) remotes.
- [ ] Skip Intro sits just above the scrubber, at the same height with the
      bar up or down, a long title stopping short of it, and the
      quality signal meter (top left, 2026-12-16) is clear of overscan and
      readable from the couch.
- [ ] Swipe down opens the panel on Info; a swipe up from the tabs puts it
      away; a swipe up from the cards moves focus to the tabs instead.
- [ ] The 1st-gen remote's touch click and the 2nd-gen's ring "jog" (circular
      scrub) feel right; the jog is not handled by the app — note what it does.
- [ ] Play/Pause on the remote works while the panel is open.
- [ ] Holding Select on a Home card opens its menu; the haptic-less remote
      gives no false double action.
- [ ] Menu from the player's top level returns to the page it was opened
      from, and never quits the app (the full-screen cover's own Menu route,
      see the memory note on tvOS simulator testing, 2026-10-11).

## 2. Picture: HDR, Dolby Vision, range and frame-rate matching

Turn on Settings → Video and Audio → Match Content → Match Dynamic Range and
Match Frame Rate on the Apple TV first, then off, and run both ways.

- [ ] FX HDR10 MP4: the TV switches to HDR10; the Info tab's stream line names
      the range (fix-status.md "Info doesn't mention HDR — fixed, unverified").
- [ ] FX HLG MKV: the TV switches to HLG (or HDR with HLG tone mapping).
- [ ] FX HEVC 10bit EAC3 MP4 (SDR 10-bit): stays SDR, no washed-out picture.
- [ ] Dolby Vision: the QA server has no DV file (FIXTURES.md, "Not testable").
      Use a real DV profile 5 and profile 8.1 file from a personal library;
      note whether mpv shows DV, HDR10 fallback, or purple/green.
- [ ] Match Frame Rate: FX Long Remux Multitrack (23.976) switches the TV to
      24p; Clip 2 30 fps and Clip 1 60 fps switch accordingly; the switch
      happens before the first frame (`DisplayMatch`, never seen on the
      simulator, PLAYER-OVERHAUL-PLAN phase 5).
- [ ] Interlaced: FX Interlaced 1080i TS shows no combing.
- [ ] AV1 (FX AV1 MP4): plays on a 4K (3rd gen) box. On the simulator it
      crashes inside the simulator's Metal driver (master-fix-list.md, "try
      once on a real Apple TV").
- [ ] A long film keeps the screensaver off throughout and lets it come back
      when paused for the screensaver's time (bffc9e7).
- [ ] Settings → Video → Picture → Framing: Fill crops on a 4:3 source and
      on a 2.39:1 film; Fit shows the whole frame.
- [ ] Auto quality on a slow line: Settings → Video → Streaming quality → Auto,
      then play FX Long Direct Play through the 8098 throttle proxy at about
      4 Mbps. It opens at Original, stalls, and steps down by itself with a
      "Network slowed" notice; the Quality tab's Auto card stays ticked and
      the rung playing wears the "Auto" badge. Lift the throttle and it climbs back after about a
      minute and a half of clean play (a speed check: the log says "speed
      check mid-stream"), as far as the line carries in one go. Then pick
      720p in the Quality tab and throttle again: it stalls but never moves.
- [ ] Early step down (1.7): with Auto, play FX Long at Original through the
      8098 proxy unthrottled, then drop it to about 4 Mbps (never under 2.6).
      Within about 20 seconds, and before any spinner, the notice reads
      "Connection slowed" and the picture carries on through the switch.
- [ ] The change between two players (2026-12-11; simulator only so far, so
      all of this is unproven on a real Apple TV; in the simulator the step
      down, the climb, a pause, a skip and a run-out during the wait have
      all been run). With Auto, play a 1080p or
      4K original through the throttle proxy unthrottled for two minutes,
      drop it to about 4 Mbps, and watch the step down: the picture should
      carry straight on into the lower quality with no stop, spinner or
      black frame, and the notice reads "Connection slowed". Listen at the
      change: a gap in the sound of a fraction of a second is expected (only
      one player can hold the audio output); a longer silence, a pop, sound
      that does not come back, or sound out of step with the picture
      afterwards is a fault. Repeat on a 4K HDR / Dolby Vision title (two
      decoders run for a few seconds: watch for a dropped picture or the
      app closing) and with surround sound to a receiver. If the line is so
      slow the old stream runs out first, the picture holds its last frame
      and the new one starts from that frame. Pause during the wait and the
      change is made paused. Scrub during the wait and it becomes an
      ordinary reload. Bring the line back and leave it: the climb to the
      original should come ten to twelve minutes later, again with no stop.
      Watch the colours at each change: in the simulator they shift, which
      there follows the decoder; on a real Apple TV they should not.
- [ ] An Apple TV updated from a build without Auto: Streaming quality still
      reads the rung it had (Original if none was picked), not Auto, and a
      phone on the same iCloud account switching Auto on or off changes
      nothing on the TV.

## 3. Sound: HDMI formats and sync

- [ ] FX Long Remux Multitrack, each audio track in turn: AAC stereo, AC-3
      5.1 (receiver shows Dolby Digital), E-AC-3 5.1 (Dolby Digital Plus),
      DTS 5.1 (decoded by mpv: receiver shows multichannel PCM), FLAC, mono
      commentary.
- [ ] FX TrueHD MKV: multichannel PCM on the receiver, no dropouts.
- [ ] FX AAC 7.1 MP4: 7.1 PCM reaches a 7.1 receiver (the profile asks for 8
      channels).
- [ ] FX PCM MOV: plays, correct channel count.
- [ ] Settings → Audio → Stereo downmix on: everything above arrives as
      2-channel.
- [ ] Atmos (E-AC-3 JOC / TrueHD Atmos): no QA fixture; use a personal file
      and note what the receiver shows.
- [ ] Audio sync: Settings → Audio sync → each frame rate's row → the flashing
      warning → the clip. On a soundbar with lag, the iPhone's "Measure Apple
      TV sync" reads the QR code, the flash and the beep; the measured delay
      set in the Sync tab puts the beep on the flash. Check the code is read
      from the sofa at 2–3 m. Match Frame Rate on, motion smoothing off, as
      the page says; a second measurement should agree within 5 ms.
- [ ] The clips' beep is in the centre channel of 5.1 (2026-12-16): on a 5.1
      soundbar or receiver it comes from the centre speaker and the display
      shows multichannel PCM; on the TV's own speakers and on AirPods it is
      still heard, about as loud as before. Film dialogue looks in step after
      setting the measured 24 fps delay.
- [ ] "Start on your iPhone" (2026-12-13; the five-card walkthrough is the
      iPhone's now), on a TV that has never opened Audio sync: Settings →
      Audio sync shows one card sending you to the iPhone, its animation
      moving smoothly (no stutter at 1080p or 4K), Continue focused. Menu
      leaves without marking it seen; Continue opens the page, and the next
      open goes straight there. "Start on your iPhone", the page's first row,
      shows the card again.
- [ ] After setting a 24 fps delay, a 23.976 film uses it and a 60 fps clip
      doesn't (per-rate delays).
- [ ] Convert surround to stereo on, a 5.1 or 7.1 film played as it is
      (not transcoded): the receiver or soundbar shows 2.0 PCM, and the
      dialogue is there. Off again: it shows 5.1/7.1 from the next title.

## 4. The Top Shelf on a real home screen

The unit tests cover what the app writes (`TVTopShelfTests`); only a home
screen shows what the extension draws.

- [ ] On hardware the shelf lives in `<group>/Library/Caches/TopShelf` (writes
      elsewhere in the group container fail on a real Apple TV; the
      simulator allows them). After Home loads, check it is there:
      `xcrun devicectl device info files --device <udid> --domain-type
      appGroupDataContainer --domain-identifier group.scottai.FellyJin`
      lists `Library/Caches/TopShelf/nextup.json` and `images/`.
- [ ] Put Aquarium in the top row. After Home loads once, focusing the icon
      shows "Next Up" with series posters, one per show, with progress bars
      on started episodes.
- [ ] Clicking a poster opens that episode's title page; Play/Pause on the
      remote with a poster focused starts it playing.
- [ ] Watch an episode to the end without visiting Home (open it from the
      shelf): after playback the shelf moves on to the next episode
      (`TopShelf.refresh`, f6b43c9).
- [ ] Sign out: the shelf goes back to the static Top Shelf image, which
      shows the icon and the one-word "aquarium" wordmark with the purple
      bubble over the i (regenerated by `Tools/IconGenerator`, 2026-11-20).
- [ ] Reboot the Apple TV without opening the app: the shelf still shows the
      last posters (it reads files, no network).
- [ ] A second Apple TV user (Control Center → switch user) sees their own
      shelf, or the static image if not signed in.

## 5. Other hardware-only paths

- [ ] Second Apple TV user: "Who's watching?" offers the accounts signed in
      under the first user (`Keychain.Household`, user-independent keychain).
      Test mode keeps this in the test defaults, so the suite never sees it.
- [ ] Wi-Fi drop mid-episode: the player says the server can't be reached and
      does not jump to the next episode (master-fix-list "Top priority …
      dropout of about 12 s is treated as end of episode"; verified only
      with the proxy killed).
- [ ] A throttled line (QA proxy 8098 at 3 Mbps): a starved direct play shows
      a notice with a way out rather than a bare spinner.
- [ ] Siri: "Play FX Long Show in Aquarium" and "Continue watching in
      Aquarium" (`PlayerIntents`), if the Apple TV has Siri.
- [ ] YouTube trailer (FX Extras and Trailers has a remote trailer): with the
      YouTube app installed, Trailer opens it; without it, no Trailer button
      for a YouTube-only trailer (the suite records the missing check as a bug).
- [ ] The guide on a 55"+ TV from the sofa: channel names, programme titles
      and times readable, the now-line not crossing text, focus visible.
- [ ] Overscan: with the TV's overscan on, nothing important is cut (60 pt
      margins on Home, the panel, Settings).

## 6. Long waits and failures the suite doesn't force

The automated suite sets and cancels these, but doesn't wait them out or
break the server for them (COVERAGE.md "untested" rows).

- [ ] Guide unavailable: with the guide open, stop the QA server's Live TV
      guide (or the network) and wait for a refresh. The strip over the grid
      says the guide is unavailable, Retry can be reached with the remote,
      and after the server is back Retry fills the grid again.
- [ ] Card menu → Remove from Next Up on a show, and Add to Next Up (both
      answers) on another: Home's Next Up row changes to match, and the
      server's Next Up agrees. Run on a spare account: it changes the
      suite's baseline.

## Requests against a real Seerr server

Every automated Requests test talks to a stand-in built from Seerr 3.5.0's
source (`Tools/seerr-mock.py`). These need a real Seerr (3.4 or later, set up
for the same Jellyfin server), which the test Mac cannot run.

1. Settings → Account → Connect to Seerr…, type the address. Expect: connected
   with no password asked, and the Seerr rows showing the server and HTTPS.
   In Seerr's Users page this Jellyfin user exists and shows a recent sign-in.
2. Search for a film the library lacks: it is offered with its real poster.
   Seerr serves posters only with its "Cache Images" setting on (its
   `/imageproxy` answers 404 otherwise, and the app never asks TMDB). With it
   off, expect the "No posters from Seerr" notice on Requests and Posters: Off
   in Settings; turned on, every poster fills in on the next visit to
   Requests, your requests' included.
   On a film's, a show's, a season's and an episode's page, under More Like
   This: "Like This, Not in Your Library", from Seerr's recommendations for
   the title (for a season or an episode, its show's); titles already here
   are left out.
3. Request it. Expect "Waiting for approval" (or "On its way" for an
   auto-approved account), and the request in Seerr's own Requests page.
4. With Seerr's "CSRF protection" turned on, repeat step 3: it must still work.
5. With Jellyfin's Quick Connect turned off, connect again: the Jellyfin user
   name and password form appears instead, and signing in with it works.
6. Type the address of a Seerr behind a certificate the device doesn't trust:
   expect the "certificate couldn't be verified" refusal, not a quiet http try.
7. In Seerr, delete this user's session (or wait 30 days), then open Requests:
   it loads without asking anything.
8. Apple TV: Settings → Account → Connect to Seerr… opens a full-screen form;
   the address is typed with the on-screen keyboard or dictated, and Menu
   leaves it without connecting.

## Watch Together (SharePlay and SyncPlay)

SharePlay on the Apple TV was built on 2026-11-18 and has never run in a real
session: no simulator has FaceTime. Its orders reach mpv through the same
seam SyncPlay's do, which `TVSyncPlayTests` drives; the session itself needs
these.

1. SharePlay, started here. With a FaceTime call on the Apple TV (or one moved
   to it from an iPhone: Control Centre on the Apple TV), play a film, swipe
   down → Watch Together → Watch Together with SharePlay. Expect: the other
   person's Aquarium opens the film and both start together; the remote's
   play/pause and edge clicks move both; their pause shows "<name> paused"
   here. With no call: a message saying to start one first.
2. SharePlay, joined here. The other person (iPhone or Mac) starts it. Expect:
   the film opens on the Apple TV at their spot, held until it has a picture,
   then in step. Scrub on the Apple TV (pause, swipe, click): both jump.
3. On the starter's device, "Start from whose progress?" lists the Apple
   TV's account; picking it moves both.
4. Menu out of the player on the Apple TV: it has left SharePlay, the other
   device plays on.
5. A slow Apple TV (throttle its network): when it runs dry the others carry
   on or wait as FaceTime decides, and it rejoins where they are.
6. SyncPlay with a second device on the same server: swipe down → Watch
   Together → Watch Together with SyncPlay → Start a New Group; join from the
   other device. Same expectations as 1 and 2, with no call. Also the other
   way round: Settings → Account → SyncPlay… → Join, with nothing playing;
   the group's title opens at its spot.
7. While in a SyncPlay group the panel has no Speed tab choices to drift on
   (speed is normal), and Watch Together shows Leave SyncPlay with the
   group's name.

## Delete from Server (added 2026-11-26)

The test accounts may not delete, and no test Seerr has a Radarr or Sonarr, so
the automated checks stop at "not offered". These need an account that may
delete on Jellyfin, a real Seerr with Radarr and Sonarr, and titles you are
willing to lose.

- [ ] Hold select on a film Radarr looks after → Delete from Server… is last in the
      menu, in red. The question names the film and offers "Delete from
      Jellyfin", "Delete from Seerr" and "Delete from Both". Cancel changes nothing.
- [ ] "Delete from Seerr": the film leaves Radarr with its file,
      its request is gone from Seerr, and the film can be requested again.
- [ ] "Delete from Jellyfin" on another film: the file is gone from the
      server's disk and the film leaves the grid at once.
- [ ] "Delete from Both" on a third film: it leaves the grid at once, Radarr
      and Seerr\'s requests no longer have it, and it is not fetched again.
- [ ] A show offers Sonarr; a season and an episode offer Jellyfin only.
- [ ] The title's own page has Delete from Server… too (the "…" menu on a phone,
      a button in the action row elsewhere), and it asks the same question.
- [ ] A film added to Radarr by hand, which Seerr only knows from the Jellyfin
      library, still offers Seerr and Both.
- [ ] With Seerr disconnected, or on an account without Manage Requests, or
      for a title Seerr never sent to Radarr/Sonarr, only Jellyfin is offered.
- [ ] On an account that may not delete on Jellyfin and has no Seerr rights,
      the menu has no Delete from Server at all.
- [ ] A copy downloaded to the device still plays after either way.

## Coming back from a long pause (2026-11-28)

Simulators share the Mac's clocks and can't sleep on their own; the rule is
`PauseRulesTests`, and `notifyutil -p aquarium.debug.slept` (iPhone/iPad
debug builds) pretends a two-minute sleep. On hardware:

- [ ] Pause a transcoded film (a fixed rung below Original) for three
      minutes with the screen on: play carries on at once, without a
      reopen. The server's dashboard keeps the encode the whole time.
- [ ] Pause it, lock the device for two minutes, unlock and play: it
      reopens at the paused position within a few seconds (no error card,
      no jump to the start, no next episode).
- [ ] Pause, turn Wi-Fi off for a minute, turn it back on, play: the
      paused picture stays (no "Can't reach"), and play reopens there.
- [ ] A pause of over ten minutes on a direct-play film reopens on play.

## QA fixes ported 2026-11-28

From the 2026-11-03 seven-device pass; the logic is in `QAPortFixesTests`.

- [ ] A stream the line can't carry (8098 throttle, a fixed high rung): after
      one wait of 8 s, or three in a minute, a notice says the connection
      can't carry it and how to pick a smaller stream; it goes about 20 s
      after playback runs clean.
- [ ] Try again on the error card plays, it doesn't come back paused.
- [ ] mpv (Apple TV): drop the server mid-film until the buffer runs out;
      the film reopens at the same place or shows the error card, and is not
      marked watched or followed by the next episode.
- [ ] A failed open of the next episode shows no length from the last one,
      and Try again starts it at its own resume point.

## Player and sign-in fixes ported 2026-11-28

From the 2026-11-03 seven-device pass; the logic is in `PlayerSignInPortTests`.

- [ ] A streamed film with chapters shows ticks on the bar and a Chapters
      list in the More card; picking one goes there.
- [ ] Subtitle rows read "English · Hearing Impaired", with no codec or
      "External", and "reopens the stream" appears once under the rows, only
      when a pick really needs a new stream. A download shows no such note.
- [ ] The quality card and Info agree on how the stream arrives (Direct,
      "Original, rewrapped", "Original, transcoding", "720p, transcoding").
- [ ] A 720p episode's quality card and Download menu offer no 1080p, 1440p
      or 4K row.
- [ ] Sign-in: the focused mode-switch button doesn't grow over the help text.
- [ ] Revoke the session on the server: the app comes back to that account's
      sign-in form saying the sign-in has ended.

## Subtitles drawn by the app (2026-11-29)

Shared with the iPhone and iPad (`PlayerModel+DrawnSubtitles`); not driven here.

- [ ] A title playing on Apple's player (Info names the engine) with a text
      subtitle: lines come up as they are spoken, and changing the quality
      or the sound track leaves them right.

## Server dashboard, phase 1 (2026-12-05)

The rows appearing for an administrator and not for an ordinary account,
and each page opening with what the QA server answers, are tested
(`*AdminDashboardTests`); the decoding and the admin flag have unit tests
(`AquariumTests/Shared/AdminDashboardTests.swift`). Not tested automatically:

- [ ] Signed in as an administrator on a real Apple TV: Settings › Account
      has the Server Dashboard group; each page opens with focus on its
      content and Menu goes back to Account, never out of the app.
- [ ] Active Sessions while another device transcodes: the reasons read
      under the row's details.
- [ ] Logs › a large log: opens at its newest lines with focus on them;
      scrolling up a block at a time with the remote is smooth to the top of
      the 50,000 lines kept.
- [ ] Demoted mid-session: the page says so and the group leaves Account.

## Server dashboard, phase 2 (2026-12-05)

Session controls, scheduled tasks, the library scan, devices and the
confirmations are tested against the QA server on the test's own stand-in
session and device (`*AdminActionsTests`, `AdminTarget`); requests, bodies,
the trigger model and restart / shut down have unit tests
(`AquariumTests/Shared/AdminActionsTests.swift`, restart and shut down only
against a stub transport). Restart and Shut Down are **never confirmed
against the shared QA server**. Not tested automatically:

- [ ] **Restart, on a server of your own** (not the QA server while other
      suites run): Overview › Restart Server… names the server; Restart.
      The Overview says it is restarting; the tabs do not say the server is
      offline while it is away; within a minute or so
      a "<name> is back" note shows and the Overview reloads. Stop the
      server for good during a restart instead: after three minutes the
      Overview says it hasn't come back and the app goes offline as usual.
- [ ] **Shut Down, on a server of your own:** Shut Down Server… names the
      server; Shut Down. The app's offline screen reads "Server shut down"
      and says you shut it down from the dashboard; start the server again
      and the app comes back on its own.
- [ ] Message a real Jellyfin client (the web client in a browser, or
      another app that takes remote control): the message shows on its
      screen for about ten seconds. Pause, Resume and Stop act on what it is
      playing; Stop asks first. A client that doesn't take remote control
      (Aquarium itself) has no buttons.
- [ ] Scheduled Tasks while a long task runs (Generate Trickplay Images on
      a real library): the bar moves every second; Stop ends it and the
      last result says Stopped. A failed task shows its error.
- [ ] Scheduled Tasks with the remote: a press on an idle task runs it, a
      press while it runs stops it; the side panel describes the task and
      its schedule. (Triggers are edited on iPhone, iPad or Mac.)
- [ ] Devices: the 200 most recent, read-only, this Apple TV marked.
- [ ] A session's menu (Send a Message…, Pause/Resume, Stop Playback…) with
      the remote; typing a message with the on-screen keyboard; Menu backs
      out of each without sending.

## Server dashboard, phase 3: Users (2026-12-05)

Users are managed on an iPhone, an iPad or a Mac only. Check that the Apple
TV's Account page still shows only the phase 1 and 2 dashboard rows (no
Users) for an administrator.

## Server dashboard, phase 4: libraries, plugins, API keys, backups (2026-12-05)

These are managed on an iPhone, an iPad or a Mac only. Check that the Apple
TV's Account page still shows only the phase 1 and 2 dashboard rows (no
Libraries, Plugins, API Keys or Backups) for an administrator.

## Server dashboard, phase 5: server configuration (2026-12-05)

The server's configuration is changed on an iPhone, an iPad or a Mac only.
Check that the Apple TV's Account page shows no General, Playback,
Networking, Branding or Live TV setup rows for an administrator.

## Launch splash (added 2026-12-08)

**2026-12-09:** the icon and name come up first, on their own, and the fish
and bubbles join a moment later (once frames are steady, at most 0.9 s
after the icon). Check on a real device that the icon is never alone for
long, the fish fade in rather than pop, and neither step stutters.

`Views/LaunchSplash.swift`. The UI tests see that it comes and goes; only an
eye can judge how it moves.

1. Quit the app (double-press TV, swipe it up) and open it from the Home Screen.
   The launch screen is the app's background colour (near-black in dark
   mode, near-white in light), with no white or black flash before the icon.
2. The icon rises gently in the middle, small bubbles drift up past it,
   five fish glide slowly round it both ways (two behind it) each on one
   smooth curve with no turning back, tails sweeping, "aquarium" comes in under it, and after about two
   seconds the icon swells softly and fades into the app. Calm: nothing
   darts or snaps. No stutter, and Home is already there under it.
3. Send the app to the background and bring it back: no splash.
4. Settings › Accessibility › Motion › Reduce Motion on: the icon and name
   only fade in and out; no fish or bubbles.
5. On a real device, it is smooth from start to finish (2026-12-08/09: it
   stuttered, first as the icon rose, then at random throughout). It is moved
   by Core Animation now, so a busy launch shouldn't touch it: any stutter
   left is a bug in the splash itself. The launch log
   (`log show --last 5m --predicate 'subsystem == "scottai.FellyJin" AND category == "launch"'`)
   says "splash frames steady after N ms" (under 900) and "main thread
   during splash: … dropped, longest gap …", which is how busy the launch
   kept the main thread meanwhile, not how the splash looked.

## Basic and advanced mode (added 2026-12-12)

The **Advanced mode** switch is at the bottom of Settings. On, every setting is
on its own page. The app starts in advanced mode until the first-run intro
asks. What a test cannot see:

1. Turn Advanced mode off. The advanced rows leave the pages. Each page has an
   Advanced menu at its foot that holds them, each showing the value basic mode uses,
   dimmed; the selector can rest on one, and pressing it does nothing. A page with nothing
   advanced has no Advanced row.
2. In basic mode the library copy turns on and its first sync runs (Status
   counts up). Sync now and Delete still work while the switch itself is held.
3. Turn Advanced mode on again: every row reads what it did before step 1. If
   the library copy was off before, the saved copy is deleted.
4. Two devices on one iCloud account, one basic and one advanced: change an
   advanced setting on the advanced one. The basic device's row does not move;
   turn its Advanced mode on and the row reads the new value. Nothing the basic
   device holds reaches the advanced one.
5. Play something in basic mode with a custom Live TV playlist set beforehand:
   Live TV shows the server's channels, and the playlist comes back with
   advanced mode.
6. Signed in as an administrator: the Server Dashboard rows are on Account in
   advanced mode and in Account's Advanced menu in basic mode, and open from
   both. An ordinary account sees neither the rows nor the menu.

## First-run intro (added 2026-12-12)

The automated tests walk both paths, skipping, "had the app before", and
Run Setup Again. These need a person or a real server:

1. Fresh install, sign in. Expect: the intro after sign-in, starting on Basic,
   titled "Welcome to Aquarium". After the launch splash, not over it.
2. Install over a build from before the intro, already signed in. Expect: the
   intro once, titled "Set up Aquarium your way", starting on Advanced, with
   your own language, theme and download quality shown. Skip changes nothing.
3. With an account the server admin has stopped converting video for
   (Dashboard, Users, the user, "Allow video playback that requires
   transcoding" off): the Streaming quality screen says the account
   can't use transcoding and links to Jellyfin's transcoding page; in advanced the
   quality menu shows Auto and every rung greyed out under "Transcode Not
   Available"; the Downloads screen says downloads are saved at original
   quality, its other qualities greyed out the same way. Nothing chosen before
   is lost: have the administrator turn the switch back on with the screen
   open, and within a minute the choices can be picked again and read as they
   were set. With downloading switched off for the
   account, the Downloads screen says so.
4. Each screen has a small looping animation at its top, drawn by the app
   (automated tests hold them still, so their motion is checked here). Walk
   both paths and watch each come round once: the fish swim in and settle
   round your app icon (mode); a stream stalls with a spinner, steps down to
   480p and plays (quality, basic); the connection slows, nothing stalls and
   a 720p clip slides in behind and takes over (quality, advanced); "Hello World" in
   English, Mandarin, Hindi, Spanish, French, Arabic and Bengali on the
   screen with the speech bubble changing in step, Arabic reading right to
   left (languages); a small Home turns dark from its theme button outwards, then light again, with no app
   icon beside it (appearance); a small
   television changes channel over a sliding guide (Live TV); a film is
   searched for, requested, waits, is on its way and drops into the library
   (Seerr); a flash and a beep out of step are nudged until they line up
   (audio sync). Expect: smooth, no stutter while moving the focus, each
   loop ends where it began, and they read in light and in dark. With Reduce
   Motion on each is one still picture, not blank. They stop while the app
   is in the background.
5. Connect to Seerr from the intro's Seerr screen: the row then reads
   "Connected to" with the server.
6. On a second device signed in to the same iCloud account: the intro runs
   there too, and the language and theme from the first device are shown.
7. By remote only: every screen's Continue is reached with Down from the
   choices, Skip Setup with Up, and the menus open and close with Select and
   Menu. There is no Downloads screen.

## Theme on the Apple TV (2026-12-13)

- [ ] Settings → General → Theme → Light on a real TV: every tab, a title
      page, the guide and Settings readable, focus easy to see from the
      sofa. Then Match system with the Apple TV's own Settings → General →
      Appearance on Automatic: the app follows it at sunset without a
      relaunch. The player stays dark.

## Device id and playback reports (2026-12-13)

The id is now kept in the keychain every Apple TV user shares
(`Core/DeviceIdentity.swift`). Updating takes one fresh id, once. On the real
box: open the app under two Apple TV users and check Dashboard › Devices
shows one id for both; install an update and check it stays. Then play a
title, seek, pause, change tracks and quality, press Menu out: one "is
playing" and one "has finished playing" in Dashboard › Activity. See the
iPhone MANUAL's section of the same date for the rest.

## Profiles, Skip Intro's place, AirPlay speakers (2026-12-16)

Scott, on his Apple TV: switching profile left Aquarium on the same Jellyfin
user; Skip Intro jumped when the bar came up; to a HomePod the picture started
a couple of seconds before the sound, and the sound ran on after a pause.

- Profiles: replaced by "Apple TV users" (2026-12-27) below.
- [ ] Skip Intro / Skip Credits stay in one place with the bar up and down
      (also `TVPlayerTests.testSkipIntroStaysPutWhenTheBarComesUpAndGoes`).
- [ ] HomePod (or a pair) as the Apple TV's audio output: picture starts a
      couple of seconds before the sound, and the sound runs on after a
      pause. Known, not fixed. Moving mpv to its `avfoundation` output for
      AirPlay routes (1bf71cc) broke all playback on Scott's Apple TV (the
      player sat stalled with the slow-connection notice) and was reverted
      the same night.

### Transcode Not Available (2026-12-21)

With an account the administrator has stopped converting video for, on a real
server:

- [ ] Settings › Video › Streaming quality reads "Direct Play (original)" with
      "Transcode Not Available" under it; its list shows the original, then the
      words, then Auto and the rungs greyed out, and the selector never lands
      on them.
- [ ] A title's Quality button: the dialog's rungs are greyed out under the
      words (a system dialog: not checked automatically).
- [ ] The player's Quality, Audio and Subtitles tabs grey out what the server
      would have to convert; "Re-encode for sync" says the words.
- [ ] The administrator allows it again with a list open: within a minute it
      can all be chosen.

## Network cache (2026-12-23)

The system's network cache held the sign-in password and the token in plain
text (`Library/Caches/<bundle id>/Cache.db`). The app now keeps nothing there
and deletes the file at launch (`Core/NetworkPrivacy.swift`); pictures have a
cache of their own in `Library/Caches/PictureCache`. The simulator run of
2026-12-23 showed no file after signing in. On real hardware, updating over a
build from before the change:

- [ ] Open the app: posters and backdrops are fetched again once (a moment of
      placeholders on Home), then appear at once on the next launch.
- [ ] Sign out and in again, browse, play something. Then in Xcode, Devices
      and Simulators, download the app's container: there is no
      `Library/Caches/<bundle id>/Cache.db`, and
      `Library/Caches/PictureCache/Cache.db` is there.

## Auto quality audit fixes (2026-12-23)

The fixes from `AUTO-QUALITY-AUDIT.md` (repo root) are unit-tested and were
run in the simulator model only (`AutoQualityScenarioTests` on the mpv
engine); none has been watched on a real Apple TV. Use the QA server through
the 8098 throttle proxy, never under 2.6 Mbps.

- [ ] Back at the top after a dip. Auto, a 1080p title at its top, throttle
      to 4 Mbps for a minute so Auto steps down, then lift the throttle: the
      top is back within about 5 minutes (before: 10 to 11), after two speed
      checks that agree. One fast check alone does not climb.
- [ ] A swinging line. With the proxy scripted between 5 and 40 Mbps every
      minute or two, count climbs that are followed by a step down within
      two minutes: the model says about a third of climbs, a little more
      than before. More than half means the two-checks rule is too eager on
      this box.
- [ ] A first opening on a slow line (speed check is always on here, so use
      a server address the app treats as home, where the check is skipped):
      proxy at 3 Mbps, play a 1080p title. mpv gives no reading while it is
      still opening the playlist, so expect either a reopen at 480p after
      about 8 seconds or one rung down at 25 seconds; note which, and
      whether mpv showed a frame early and then stalled (that case is not
      covered).
- [ ] A 4K film queued after a 1080p episode reaches 4K; a freeze just after
      a step down is acted on within about 20 seconds.
- [ ] An early frame, then a stall. The slow first opening above, when mpv
      does show a frame early: about 4 seconds into the freeze the log says
      "picture stopped … just after an opening Auto chose" and the stream
      reopens at a rung the line carries (480p at 3 Mbps); if mpv gives no
      reading, one rung down 8 seconds into the freeze. Before, it waited
      out the 15 second grace and two stalls. A seek in those seconds, a
      hand pick and an opening the speed check fitted keep their grace.
- [ ] The swinging line again after the crest rule (two agreeing checks are
      not believed when the checks before them swing): climbs that are
      taken back within two minutes should be about a quarter of all
      climbs, and the dip above is still back at the top within 5 minutes.

## A converted stream opened part-way in (2026-12-25)

Every stream on the Apple TV is mpv's, so every converted title resumed
part-way through had the server start its encode twice (found on an iPhone,
see the iPhone list). The player is now given a playlist that begins at the
place. Not yet watched on a real box.

- [ ] Resume a title at a converted quality from the middle: the picture
      comes in about the time it takes from the top, the time shown is the
      film's and the bar's length is the whole film's.
- [ ] Skip back past the place it was resumed at, and forward to near the
      end: both play.
- [ ] A change of quality under Auto (the hand-over): since 2027-01-01 its
      new stream is opened from a cut playlist too (see "A heavy 4K film
      under Auto" below).

## A heavy 4K film under Auto (2027-01-01)

From a real evening (2026-12-31): an 87 Mbps 4K HDR remux, Auto. Its top is
the server's copy of the film's own picture, 87 Mbps whatever the "36 Mbps ·
4K" label says. Auto climbed to it three times on a speed check that read
the line for a second and a half, the picture froze within about twenty
seconds each time, and each step down went further than the last (1440p,
720p, 480p). Why the copy stopped arriving on that Apple TV is not known:
the server's own log shows it sending at ten times real time throughout,
and the box kept no log. The rules below are unit-tested
(`AutoHeavyTopTests`, `AutoKeepsSDRTests`, `AutoLumpyArrivalTests`) and were
run in the simulator against QA Show S01E22; none has been watched on a real
Apple TV. Use a 4K HDR remux of 60 Mbps or
more on the real server.

- [ ] Auto, open the film. If the top plays cleanly for three minutes, note
      it and go on. If it freezes: the step down is to 1440p (one move, not
      two), and 4K is not tried again for the rest of the film, however long
      it is left. Stop and start the film again: 4K may be tried once more.
- [ ] Pick 720p by hand, then Auto. Within about three minutes it climbs;
      note each step and the time. A climb to 4K should come only after a
      pause of about eight seconds more than a climb to another step takes
      (the longer speed test; the TV's log says "held over the longer
      test"). If that climb then freezes, it goes back to the step it came
      from, not lower, and 4K is closed for the film.
- [ ] The colour (changed 2027-01-01, asked for after that evening). The
      film opens at 4K as the server's copy of its HDR picture, which the TV
      app turns to SDR itself. The first time Auto steps down, the picture
      becomes the server's SDR version, and from then on every step is the
      server's, 4K included: the colour changes once in the film and not
      again. Watch a step down and the climb back, and note whether the
      colour at 1440p and at the returned 4K match. The TV's log says
      "kept to SDR for the rest of it" at the step down.
- [ ] After that step down, the climb back to 4K: the server's dashboard
      shows the video transcoding at about 36 Mbps, not direct-streamed at
      87, and the climb comes after an ordinary speed check (no
      eight-second pause). Note whether the real server keeps up with a 4K
      conversion (its transcode speed stays above 1×, no buffering): the
      QA server converts with VideoToolbox, the real one with CUDA, and
      only the first has been run.
- [ ] Stop that film and start it again, and separately pick Original or
      "36 Mbps · 4K" by hand and then Auto: each begins with the HDR copy
      once more. Another episode also begins with its own copy.
- [ ] How far a step down goes on a line that is only a little short. With
      the 4K copy playing, hold the line to about two thirds of the film's
      bitrate (55 Mbps for an 87 Mbps film is close enough): the step is to
      1440p, not to 720p or 480p. The log's "auto move: down" line names
      what sized it ("between lumps"). On the evening of 2026-12-31 the
      steps went to 720p and 480p; whether this was the cause there is not
      known.
- [ ] Original picked by hand, then Auto, on a line that cannot carry the
      file: the step down is to 1440p or lower, never to "4K" (the same
      weight again).
- [ ] Any change of quality under Auto, part-way into a film: the new picture
      takes over as before with no stop. Afterwards the time and the bar's
      length are the film's, a skip back 30 minutes plays (one reload), and
      a skip forward plays.
- [ ] Resume the 4K film from the middle at Auto's top: the picture should
      come in a few seconds (one server start; it was two).

- [ ] Memory. The app now keeps up to 400 MiB of a heavy film read ahead
      (it was 150). Play the 4K film at Auto's top for twenty minutes, skip
      about, open the Quality tab and the Up Next card: the app must not be
      closed by the system. On the oldest box to hand as well, if there is
      one (an Apple TV HD or a first 4K has less memory).
- [ ] The last minute of the 4K film at Auto's top: no step down and no
      "Connection slowed" as it ends.
- [ ] The 4K film at Auto's top through a busy stretch (fast cuts, grain):
      it should no longer step down to 1440p a couple of minutes in on a
      wired or good network, which is what the night of 2026-12-31 began
      with.

Not covered by anything automatic: the longer speed test against a real
server and line (its arithmetic is unit-tested, the download is not), the
hand-over from a cut playlist (two live players and a server), and the
cache growing in mpv itself (its sizes are unit-tested; seen once in the
simulator).

## Send Log to Server (2027-01-01)

Settings › About › Send Log to Server hands the app's log since it opened to
the Jellyfin server (`POST /ClientLog/Document`), which files it in its own
log folder as `upload_Aquarium_<version>_<time>_<id>.log`. Built so that the
next freeze on a real Apple TV leaves something to read: the box has no
share sheet and kept nothing on 2026-12-31. The text, the key scrub, the
size cut and the wording of each failure are unit-tested
(`DiagnosticLogTests`), and the row is pressed against the QA server by
`TVSettingsTests.testAboutSendsTheLogToTheServer`. None of it has run on a
real Apple TV or against the real server.

- [ ] On the real Apple TV, signed in to the real server: press the row. It
      says "Sent", the time and a size, and a row under it names the file.
      In the server's Dashboard › Logs the file is there and opens: it
      begins "Aquarium diagnostic log", says `System: tvOS` and the box's
      model (`AppleTV…`, not `arm64`), and has the app's lines under "Log
      since launch".
- [ ] Play a film under Auto for a few minutes, step the quality by hand
      once, go back to Settings with the film stopped and send. The log has
      the player's lines: "auto: on, at …", "auto move: …", and for a
      freeze "stall at …" followed every two seconds by "stalled N s at …:
      … kbps arriving, … kbps needed, … s read ahead". Those last lines are
      the ones wanted for the 2026-12-31 freeze.
- [ ] Whether the lines survive. The log is what this launch of the app has
      logged and the system still holds. Leave the Apple TV asleep
      overnight after a film and send in the morning: note whether last
      night's player lines are still in it. If they are not, the advice is
      "send before the TV sleeps", and a log kept by the app itself is the
      next thing to build.
- [ ] Search the sent file for `ApiKey=` and `Token=`: every value reads
      `<removed>`.
- [ ] Turn "Apps May Upload Logs" off (the app's Server Dashboard on a
      phone, or Jellyfin's own Dashboard) and press the row: "Not sent",
      and under it "Log uploads are turned off on the server". Nobody is
      signed out. Turn it back on.
- [ ] With the server stopped: "Not sent", "The server couldn't be
      reached", and the app does not drop to its offline screen because of
      the press.
- [ ] The server deletes the file with its own old logs (three days on the
      real server as set on 2027-01-01): a log wanted for longer has to be
      copied off the server.

## Apple TV users (2026-12-27)

The simulator has one Apple TV user and no shared keychain, so the suite only
stands in for this. Needs a box with two users, A and B, each opened once on
the build before this one. The `profiles` log category says what each launch
decided.

- [ ] After the update, A opens on "Who's watching?" with the line about each
      user keeping their own account, and the account last used first. Choose
      it: Home, and never asked again (force quit, open).
- [ ] Switch to B in Control Centre: the app relaunches and B is asked too, even
      if B showed A's account before. Sign in to B's own account. Switch A, B, A:
      each opens on their own, with their own Continue Watching and Top Shelf.
- [ ] B on a different server from A: same.
- [ ] B on the same account as A, chosen from the list: both work. Sign out on
      B: B gets the sign-in screen, A still plays.
- [ ] B on the same account as A, signed in with the password instead: the
      server ends A's earlier sign-in, and A must still open without being
      asked (it takes up B's).
- [ ] Add a third Apple TV user who has never opened Aquarium: the sign-in
      screen, not somebody's Home.
- [ ] Two Apple TV users sharing one iCloud account: still told apart.
- [ ] A box with one user: the update asks nothing.

## The slow-connection badge (2026-12-31)

Shown over an original file picked by hand (Auto off). The suites slow the
line with the switch proxy; a real one is for a person.

- [ ] A big original over a real connection too slow for it: the orange
      signal meter with a "!" comes up at the top left, no words, and goes
      after about four seconds. The quality stays as it was.
- [ ] However long the picture keeps stopping, the card "The connection can't
      keep up with this quality" never joins it. Over a smaller quality
      picked by hand, that card still comes up.
- [ ] It doesn't come back while the line stays bad; after a good minute and
      another bad spell, it does.
- [ ] A big original on a good connection, a whole film: never shown.
- [ ] The badge reads from the sofa, on a bright picture and a dark one.

## Closing the player and coming back (2027-01-01)

Scott, on his Apple TV: a second of the old picture as the next title opened.

- [ ] Play a 4K title, press Menu to close it, open a different one at once:
      black and the loading card until the new picture, never the old one.
- [ ] The same, reopening the title just closed: no frame from before it.
- [ ] Pause an episode for over ten minutes and resume, twice. In the
      server's log no encode starts again after it was stopped.
- [ ] The same with a 4K HDR episode on the usual connection: it comes back
      in 4K and in the same colours, in well under the 26 seconds it took on
      2027-01-01. A log sent after it may say "nearly ready, waiting a little
      longer"; "reopening at what that carries" straight after that means the
      wait was not enough.
- [ ] Skip Credits on a streamed episode whose credits run a few minutes to
      the very end: the next episode at the first press, at full quality.
