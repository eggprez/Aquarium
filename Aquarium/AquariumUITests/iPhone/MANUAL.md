# iPhone: what only hardware (or a person) can check

The automated iPhone suite (this folder and `AquariumTests/iPhone/`) runs on
the four test simulators. What follows cannot be driven from XCUITest on a
simulator, or cannot be judged there. Each entry says what to do and what to
expect. Sources are in brackets.

## CarPlay

The CarPlay scene (`Music/CarPlayScene.swift`) is CPTemplates, which carry no
accessibility identifiers and have no simulator driver in XCUITest.

1. Connect to a CarPlay head unit (or Xcode's CarPlay Simulator window).
2. Open Aquarium: the Music and Audiobooks tabs appear, and CarPlay is not
   blank. The build holds the `carplay-audio` entitlement only — Apple's
   guide forbids combining it with `carplay-video`, and a build signed with
   both (1.6 build 6) did not appear on HomeView.
   The tabs are on screen at once, with no spinner first: the root template
   is set inside the connect call (`CarPlaySceneDelegate`, 2026-11-20).
   - No Video tab anywhere — not in a car that shows video when parked,
     and not on Apple HomeView (taken out 2026-11-30).
3. Play an album, a station and an audiobook; Now Playing shows the title,
   art and a running clock; the clock stops while buffering
   [R-f72bd13c: `nowPlayingRate` 0 while buffering].
4. Next on the last song of an album stops or moves to the mix, never
   repeats the last song [R-f72bd13a].
5. On Now Playing for a song, press Instant Mix (the wand): when the mix is
   ready its queue opens by itself, titled for the mix, with the songs to
   come; picking one plays it and returns to Now Playing. Offline, the
   queue opens with the "Offline" alert over it. A song with no mix gets
   the "Couldn't build a mix" alert and no list (2026-11-30).
6. Leave Up Next open (after Instant Mix or Shuffle All) while two or three
   songs play: the list redraws as each one starts, its top row is always
   the song that plays next, and songs that have played leave it. Tapping a
   row, even one from a list opened several songs ago, plays that song
   (2026-12-02).

## The real iPhone Duo

Simulator coverage is in `DuoPoseTests` (front screen; tent and laptop held by
`-layout_override`). The hinge itself is moved only in Device Hub or by hand.

- **Fold and unfold mid-use.** Open, scroll Home's hero, close, reopen:
  the inner screen must rotate freely and not stay portrait
  [memory `duo-orientation-rules`, PR 34, a8604d2].
- **Fresh launch closed, then open**: the inner screen comes up in the
  orientation it is held and rotates [ffa3cce].
- **Front camera clearance**: on the front screen in landscape, "…",
  Picture in Picture and AirPlay sit just clear of the lens, not shoved left
  by the 84 pt column [memory `duo-front-camera-clearance`; 89c1c6c].
- **Book pose** (part open, upright): title page and player are not split
  [db310b3].
- **Laptop pose** on the inner screen: player above, fold panel below,
  chapter pills work [memory `duo-simulator-poses`].
- **Tent**: the idle cover is landscape, keeps the app's appearance after a
  video [db310b3], and Browse leaves it.
- **Hold-for-2× through a fold**: hold the picture, fold; playback returns to
  normal speed [6c8b98f].
- **Keyboard on fold**: search, fold; the keyboard does not rise on the
  other screen [811adab].
- **Dead touch strip**: on the front screen, a tap 14–22 pt from the top
  does nothing; every bar's buttons sit below 24 pt [memory
  `duo-inner-status-strip`].
- **Fading controls**: tap "…" or AirPlay just as the controls fade (4 s after
  the last touch) on the front screen in landscape; the card opens
  [memory `player-fade-dead-buttons`, 58f77cf: confirmed on the simulator
  only].
- **Controls fading in**: on the inner screen held sideways, let the controls
  hide, then tap the picture. AirPlay, Picture in Picture and "…" fade in
  where they stay; they do not start further right and jump left as the
  clock column comes back. Try the front screen in landscape and the inner
  screen upright too (not measured there). The rule is unit-tested
  (`PhonePlayerHeldFrameTests`); the hinge cannot be opened by a UI test.
- **Status bar fades with the controls**: on either screen, any way up, let
  the controls hide and tap the picture, then tap again. The clock and the
  ring fade in and out with the controls, over the same quarter second;
  they do not snap on ahead of them or cut off as the fade starts
  [2026-12-09: measured frame by frame on the simulator's front screen;
  the inner screen and the device by eye only]. No UI test can see a fade.
- **One window** (2026-12-19): with a film playing, open a second Aquarium
  window. It says "Aquarium Is Already Open" and never shows the app; the film
  plays on in the first. "Show Aquarium" brings the first forward. Close the
  second: the film still plays. A window left open comes back in the switcher
  until it is swiped away; the app can't close it on a Duo. (The unit test
  for this runs on an iPad only, since it would leave a window on a Duo.)
- **Turning as a film opens** (2026-12-19): open, held sideways, play a
  download straight after launching. The player turns with no pause. If it
  sticks, save a diagnostic log: `window`, `orientation`, `opening` and
  `first frame` lines now say when each happened.
- **Screen stays bright** (2026-12-19): Auto-Lock at 30 seconds, play a
  download for five minutes untouched. It doesn't dim. Paused, it does;
  with the picture on a television over AirPlay, it may.
- **A stutter is in the log** (2026-12-19): after a fade that caught, save a
  diagnostic log. A `[…:fade]` line gives how long the main thread was late;
  no line means the delay was in drawing.
- **Sound stays with the picture on a download** (2026-12-19): watch a
  transcoded download for half an hour, pausing and leaving the app now and
  then. Should the sound come away, note the time, close the player and save a
  diagnostic log without quitting the app: "download opened with N joins" and any "re-anchoring" or "hole"
  lines say whether a join did it.
- **A finished download is checked and mended** (2026-12-19): with nothing
  playing and the server in reach, finish a converted download. The log says
  "checked N of N segments" with where the sound, the picture, the server's
  list and the title each end; then how many holes and damaged segments it
  found and mended, if any. "could not be checked" means it read nothing, and
  is a fault to report (2026-12-20). Opened, the same download logs how many
  joins it has and how many segments were read.
- **Downloaded again by itself** (2026-12-20): a finished download is checked
  under Downloading with the striped bar ("Checking the download", then
  "Fixing N parts" if pieces are fetched again — pieces never saved, cut
  off, or out of their place are all fetched a piece at a time, with the
  download still playable). Should one ever download again from the start
  (only when its list of parts names nothing for a stretch, or can't be
  read) ("Part of the first copy was missing — downloading it
  again"), note the time the log's "downloading it again —" line names and
  play the new copy there. Nobody has yet seen one on a real server; 76
  simulator downloads gave none. Watch that the striped bar crawls smoothly
  on the Duo, and stands still with Reduce Motion on.
- **Stress run** (2026-12-20): `PhoneDownloadStressTests` breaks downloads
  through the switch proxy (server gone, flapping, refusing; app killed, sent
  away, paused and resumed ten times, cancelled, deleted and played while
  fixing; a season three at once; copies damaged as they land with
  `-AquariumTestDownloadDamage`). Two parts need a hand on the Mac:
  `testEncodeKilledOnTheServer` wants the server's ffmpeg for "QA Show -
  S01E04" killed two or three times while it runs (kill the `ffmpeg` process
  whose arguments name that file, 2 s into each new encode: it is done in
  about 20 s, and the arguments hold the file's name, not its id. Check that
  something was killed; the test passes just as well when nothing was), and
  "whole" is proved by reading every package the simulators hold — copy them
  out as they land (the app is reset between tests) and run the check rig
  over them; every one must show 0 damaged, astray, absent and holes. On a
  real phone, the same by hand: Airplane Mode for ten seconds during a
  download and during "Fixing N parts" (the row must say "waiting for the
  server" and stay until the download is whole), swipe the app away during
  each, and check the log's "mended N of N" lines.
- **Sound stays with the picture past a repeat** (real Duo, 2026-12-21): two
  downloads that slipped held a second of the episode twice, where the
  server's conversion had started again; it is cut out when the downloads
  are looked over. On the phone: open the app, wait for the striped bar on
  Downloads to go, then play one across the place it used to slip. The sound
  stays with the picture and nothing is heard or seen at the join. If it
  still slips: skip back 30 s and see whether it goes again at the same
  second, take the AirPods out, then save the diagnostic log (`sound:`,
  `playhead ahead of/behind the clock`, `stretches there twice, cut out`).
- **A film with reordered frames plays cleanly across a cut repeat** (not
  yet run on a phone, 2026-12-21): the cut is proved with ffmpeg's decoders and
  in Apple's player on the Mac (H.264 and HEVC, converted and sent on as
  they are: no frame decoded wrongly, none out of order, no stall), not yet
  on a phone with a film of its own. There, take an
  "Original quality" download the log says had `stretches there twice, cut
  out`, and play across that second: no green or smeared frames, no freeze
  longer than a blink (a conversion can lose up to three frames there), the
  sound with the picture after it.
- **A download made again survives the server going** (not yet run on a
  phone, 2026-12-21): with a title showing "Part of the first copy was
  missing — downloading it again", turn Wi-Fi off for a minute. The title
  plays from Downloads meanwhile; with Wi-Fi back and the app in front it
  carries on from where it was within a minute or so, not from nothing. The
  same with Pause on the Downloads page. The simulator tests stand in a
  folder for what the system had fetched, so that AVFoundation really takes
  a half-made package up again after the old copy was put back is only seen
  here.
- **No stutter as the controls fade in**: on the front screen, during a
  playing title, let the controls hide and tap the picture twenty times,
  waiting at least a second each time. Every fade in is even, none catches
  on its first frames. Since 2026-12-13 the controls stay mounted while
  hidden and only fade, rather than being rebuilt on each show (the
  sometimes-stutter reported on the Duo). Real hardware only: the
  simulator never dropped the frame.

## AirPlay

The route picker is system UI with no identifiers (TESTING.md known gaps).

1. Play a film, tap AirPlay, choose an Apple TV: the picture moves, the
   phone shows the AirPlay placeholder, pause and seek work from the phone.
2. Same for a song from Now Playing.
3. Picture in Picture and SharePlay both need AVFoundation: an mpv title
   switches engine first (`EnginePolicyTests.testPictureInPictureAirPlayAndSharePlayNeedApple`).
4. Picture, not sound alone, with an audio offset saved (added 2026-11-27,
   not yet tried on a television): set "…" › Sync to 150 ms on a film that
   plays directly, tap AirPlay, choose an Apple TV: the picture goes to the
   television. Stop AirPlay: the film carries on on the phone with the
   offset back (Info shows it). The same with AirPlay chosen from Control
   Center, and with a film started while AirPlay is already on
   (`PhonePlayerAirPlayTests`).
5. Picture after music: play a song, stop it, play a film, AirPlay to an
   Apple TV: the picture goes, not the sound alone.
6. A speaker (HomePod) chosen from the player's AirPlay button plays the
   film's sound while the picture stays on the phone.

## Picture in Picture

The iPhone simulator reports PiP unsupported (memory
`pip-simulator-testing`); `PhonePlayerTests.testPictureInPictureButtonFollowsSupport`
skips there. On a phone: play, swipe home, the PiP window plays on; return,
the player is back where it was.

## Real network loss

`PhoneOfflineTests` and `PhoneDownloadQueueTests` take the server away, slow
it and make it refuse downloads through `Tools/qa-switch-proxy.py`; a real
drop behaves differently (timeouts, half-finished segments), and these still
want a person:

- Wi-Fi off mid-film (direct play and transcode): the stream stalls, the
  error card offers Try again and Try a smaller stream; Try again after the
  network returns plays [R-tryAgain: open on main, `PlayerModel.retry`
  leaves a paused player paused].
- Server unplugged while browsing: the strip appears only once a request
  fails (the tests press Home's reload to make one); check how long an idle
  page takes to notice, and that the strip's own Retry recovers (the strip is
  one combined element to XCUITest, so its button cannot be pressed alone).
- A download cut mid-transfer by the network (not refused): it goes back to
  the queue with "trying again" and its wait, five times at 5 s to 5 min,
  before it is listed as failed. Too slow for the suite; the failed rows are
  tested with a refusal (410) instead.
- A transfer's "The first copy arrived incomplete" and "Waiting for the
  server to encode the start" notes.
- The "Delete …?" question on a phone is a popover with one button and no
  Cancel; check that tapping outside it is an obvious enough way to say no.
- The Downloads page's Apple Watch door and its Sync (needs a paired watch).
- Slow link through the throttle proxy (8098 at ~2 Mbps; it hangs below
  ~2.6 Mbps, memory `qa-rproxy-low-rate-hang`): Auto steps down and the
  bitrate badge shows [5095d5e]; a direct-play file that cannot keep up says
  so [aa2c9b3: open on main]. Since 2026-12-16 the badge is a small signal
  meter at the top left: check its bars go out one by one on a step down,
  light one by one on a step up, and that it reads at arm's length.

## Background downloads after swipe-away

iOS cancels every background download when the app is swiped away; a
`simctl terminate` does not (memory `swipe-away-cancels-downloads`).

1. Queue a season (transcoded) and six songs.
2. Swipe the app away from the app switcher mid-transfer; reopen.
3. Every row says "Interrupted — picking it back up" and resumes; nothing
   vanishes, nothing stays frozen; with Downloads at once = 1 the queue
   still moves [ea2920f, `reapGhosts`, `requeueLostRecords`].
4. Lock the phone unplugged while a stream download runs: it keeps fetching
   segments (not only the playlist) [6f48d40: never discretionary]; an
   episode started from the background resumes 4 s after the app comes
   forward [df8f40a, `restartDemotedTransfers`].
5. Stop the system download Live Activity: the queue pauses, it is not
   cancelled [0c55b9a].
6. Low Power Mode on, a transcoded film well under way (a few hundred MB):
   choose another quality from its Download menu, go home at once, wait a
   minute, come back by tapping the download Live Activity. The page answers
   straight away and the row is the new quality, starting from nothing
   rather than from the old quality's package. It froze before 2026-12-06:
   the old package was deleted on the main thread as the app came back
   (`DownloadManager.discard`, `abandonedTasks`). The simulator can't show
   it: its disk deletes a 3,000-segment package in a fraction of a second.
7. A stream iOS keeps cancelling with nothing arriving in between waits 2,
   10, 30, then 60 s between goes ("Up next" shows the wait), and is never
   marked failed for it (`interruptionDelay`).

### Time behind for stream downloads (`DownloadContinuation`, 2026-12-18)

Only a real iPhone or iPad on iOS 26 or later shows whether the system grants
it. First granted on the iPhone Duo on 2026-12-20 (iOS 27.3), and not
taken away, though that log could not show whether the app ran; steps 2 to 5 are still to be run to the end. Use
MKV episodes at Original quality.

1. Queue six, lock the phone for five minutes. A card naming
   the show, the episodes arriving and how many come next sits beside iOS's
   own download card (iOS 27 on), which has the totals; look at the two
   together: nothing said twice, nothing cut off. The server's log has no "kill
   timer stopped" line for them, and the diagnostic log has "time behind
   granted for downloads", then "time behind: awake" once a minute and no
   "nothing ran for" line. If iOS asks whether to continue, note when.
2. Every episode arrives without opening the app, the last ones included;
   the card goes when the last has landed.
3. With it running, pull down Control Centre and open and leave the app a few
   times: still one card.
4. Stop the card: the downloads carry on, and leaving the app again puts up
   no new one until they are done.
5. Queue six *transcoded* episodes with one transcode at a time and lock.
   The later ones start as the first land, without the app (on 2026-12-20,
   build 26, the second sat at 0% until it was opened and the card said the
   task had failed). Come back with some not begun: after a few seconds they
   are under "Up next", those under way finish, and then it is one at a time.
   Then with several queued, pull Control Centre down and straight back up:
   the server's log shows at most a couple of extra encodes, and the rest are
   back under "Up next".
6. Queue eight at Original quality and lock for fifteen minutes. The ones
   the system hasn't begun say "Waiting its turn", not "Waiting for the
   server to encode the start", are still there under Downloading when the
   app is opened, and start as the ones ahead land. The server's log shows
   one encode for each.

## Thermal behaviour

- Play a 4K HEVC title for 20 minutes on a warm phone: when the thermal
  state reaches Serious, Auto quality steps down and the engine draws more
  cheaply (`EnginePolicyTests.testThermalPressureWinsOverEverything` covers
  the rule; the trigger is hardware only).
- Low Power Mode on: an original over the cap is stepped to it
  (`AdaptiveQualityTests.testLowPowerStepsAnOriginalOverTheCapStraightToIt`).

## Auto quality on a changing line (1.7)

The policy is unit-tested (`AdaptiveQualityTests`, `ThroughputEstimatorTests`,
`SpeedCheckTests`); what the engines actually report, and the switch itself,
need a real stream. Use an iPad simulator or a Duo (watch-paired iPhone
simulators kill the app when it is suspended), the QA server through the 8098
throttle proxy, never under 2.6 Mbps.

1. Early step down: Auto, an original 1080p title unthrottled, then throttle
   to about 4 Mbps. Within about 20 seconds, before any spinner, the notice
   reads "Connection slowed" and the picture carries on through the switch.
   The notice's timing (2026-12-09): nothing shows while the new stream is
   lined up; it goes up about three seconds before the picture changes and
   stays until the new stream is on screen, then goes. It is not up for four
   seconds and gone ten seconds before anything changes, as it used to be.
   Paused during the wait, nothing changes until a few seconds after play.
   A climb is the other way round (2026-12-11): nothing is said until the
   better picture is on screen, and then the notice shows for four seconds.
   On a real iPhone, watch the whole screen, black bars included, through
   several climbs between sizes (720p to 1080p, 1080p to 1440p): no frame of
   the new stream shows before the change, off-centre or otherwise. One was
   seen on 2026-12-11 and never reproduced in a simulator; the picture in
   front now covers the one behind.
   Pause for a minute as well, below the original on a good line: the picture
   stays paused and unchanged, and the better one comes in some seconds after
   play, with no stop. The same with headphones pulled out to pause it.
   While the new stream is lined up the quality pill and the Quality card's
   "Auto" badge stay on the quality on screen, and move with the picture.
   On a line that falls as a climb begins (lift the throttle, then drop it
   again within ten seconds of the log's climb), nothing is announced and
   the pill never names the higher quality; the log says "climb not lined up
   in time".
2. Checked climb, setting on (Settings → Video → Check the connection
   first): lift the throttle after the step down. About a minute and a half
   later the stream climbs, several rungs at once if the line allows; the
   log (`player` category) says "speed check mid-stream".
   A server whose encoder is slow can hold the climb back far longer: Auto
   also goes by how fast the stream itself arrived. On the demo server it
   took 12 minutes once and did not come in 16 another time, every check
   reading 30 Mbps (2026-12-11 and 12).
   Dips and swings on the original (demo server's Dracula, 2026-12-12): 6 s
   and 15 s at 1 Mbps, or 24 speeds from 0.7 to 60 Mbps eight seconds apart,
   change nothing; ten dips to 1.5 Mbps of six seconds each cost at most one
   step down, and only after the picture has stopped.
3. Setting off: the same climb waits about five minutes and goes one rung.
4. A real device on Wi-Fi with a stream at 1080p: turn Wi-Fi off so it moves
   to mobile data. With the setting on, a line that can't carry the stream
   steps down at once with "Network changed".
   The change itself (2026-12-10): the new stream is opened in a second
   player behind the picture, aimed at a point a few seconds ahead that is
   set by how much the old stream has read ahead (4–12 s), and the two are
   swapped on the clock as the picture reaches it. There is no spinner, no
   frozen frame and no jump in the sound; the `avengine` log says "hand-over:
   lined up at …" then "changed at …, on the clock". If the new stream is
   ready after the picture has passed the point, the log says "moving the
   change to …" and it still changes on the clock. Only when the old stream
   runs out first does the picture hold ("holding the picture"), and then
   the change is made where it stands.
   Scripted 2026-12-10 (iPhone 18 Pro Max simulator, private proxy, QA Show
   S01E04 at 15.6 Mbps, 40 → 4 → 40 → 5 Mbps): the step down went to
   2.5 Mbps · 480p, lined up in 10.4 s and changed on the clock with no
   stall; the climb back lined up in 5.6 s and changed on the clock.
   Not handed over between players, by design, and still to check by hand:
   with Picture in Picture floating, while AirPlaying, and in a SharePlay
   session the change is made inside the one player (a short pause, as
   before).
   An original that plays as a plain file (mp4 or mov, not remuxed), from
   2026-12-11: the engine has no reading of the line for one, so the step
   down goes by the read-ahead alone — falling, under eight seconds, and
   down by a third of where it stood — and is sized by how fast it fell.
   Such a file reads flat out once it is short and can't be told to stop,
   so the new stream lines up behind it on a share of the line; if the file
   runs out first the new stream is put in front at once to finish opening
   with the line to itself (the log says "the old file is out at … ; the
   new stream takes the line"). The frame the picture stopped on stays on
   screen for that wait — look for it: a black screen there is a failure.
   Not in the first 90 seconds of a title: a stream just opened is left to
   settle, as before. A climb from there whose next rung is no smaller than
   the file goes to the original, not to a transcode bigger than the file.
   Scripted 2026-12-11 (iPhone 18 Pro Max simulator, private proxy, QA Show
   S01E20 — E04's picture in an mp4, 15.6 Mbps — 40 → 4 Mbps at 100 s): the
   step down was asked for 6 s after the line fell, with 8 s in hand, went
   straight to 2.5 Mbps · 480p, and the new picture was up 2.8 s after the
   old one stopped, the last frame held meanwhile. Before the change the
   same run stalled after 15 s, stepped down 33 s later, and took two steps
   to get to 480p. Against demo.jellyfin.org ("Dracula", 4.4 Mbps mp4) the
   app does the same, but that server takes 30–45 s to start a 480p encode,
   and the held frame is up for all of it.
5. Unsteady lines, scripted (done on simulators 2026-12-01; repeat on
   hardware when the policy changes): a private copy of `rproxy.py` on its
   own port (with its token bucket floored at 32 KB, so it can't hang at low
   rates), the app launched in test mode signed in through it
   (`AQUARIUM_TEST_SERVER`/`_USER`/`_PASSWORD`, plus `-speed_check YES
   -AquariumSpeedCheckAway YES -debug_url aquarium://play/<id>` and
   `notifyutil -p aquarium.debug.openurl`), and the proxy's `rate.txt`
   stepped every 15–60 s. Wobbling 10 ±25% and 14 ±25%: Auto stays at 720p
   with no switches. Lurching 3–40 Mbps: no mid-play stall; a climb that
   lands as the line falls logs "climb not lined up in time" and stays put.
   The player logs "stall at"/"stall over" for counting stalls.

## Lock screen, Live Activities, widgets

The suite unit-tests the snapshot and state the extensions read
(`PhoneWidgetTests`). On a phone:

- Lock while a song plays: the lock-screen card shows title and art; play,
  pause, skip work; the clock does not run while buffering.
- An audiobook with a sleep timer: the Live Activity shows the timer and its
  +15 / cancel buttons work.
- A film with an intro: the activity offers "Skip intro".
- Force-quit while playing: on relaunch the Now Playing widget reads paused
  [f72bd13, `settleStaleNowPlaying`].

## Other hardware-only items

- The player closing at 4:26 on South Park S29E03 (iPhone only, not
  reproduced on any simulator; memory `player-closes-at-426`): play past
  4:26 with `log stream` on and read the `finish:` reason.
- A whole-file download AVFoundation refuses on the phone (10-bit H.264)
  plays on mpv [8f01dba]; the simulator decodes those in software.
- Downloads separated by account [R-18P10, low confidence].
- mpv on a private-CA HTTPS server fails (by design, memory
  `mpv-tls-verification`); on a public certificate it plays.
- Watch Together on a downloaded episode: play an episode that is in
  Downloads, "…" → Watch Together with SharePlay (or SyncPlay). Expect the
  player to reopen from the server at the same moment and carry on into
  the session; with the server unreachable, a message and the download
  plays on. (Reported 2026-11-18 as "TV shows don't have SharePlay".)
- SyncPlay with two devices on the same server (two accounts): on one, play
  a film, "…" → Watch Together with SyncPlay → Start a New Group. On the
  other, Settings → SyncPlay → Join. Expect the film to open there at the
  first one's spot and both to start together; pause, play and a jump on
  either move both; "<name> joined SyncPlay" on the first. Put the second
  on a slow network: when it runs dry the first waits, then both go on.
  Background the app for a minute and return: still in the group. Let an
  episode run out: the next one opens on both. Close the player on one: it
  has left, the other plays on. Also with Jellyfin's web page as the second
  person. An account without SyncPlay access (Dashboard → Users) is told so.
- SharePlay "Watch Together" with a FaceTime call (two Apple IDs, two
  devices; two accounts on the same Jellyfin server is the common case).
  Both of you start the same film on your own and stop part-way at
  different spots. Then: you start it, "…" → Watch Together; the other
  joins. Expect them to open at the start and land where you are (not at
  their own spot, and you are not pulled to theirs); a moment later you
  are asked "Start from whose progress?" with you, them and From the
  Beginning; picking theirs moves both phones there. "…" → Start From
  Someone's Progress… asks again. The joiner is never asked.
  Also on that call: their pause shows "<name> paused" on yours, a seek
  "<name> jumped to 12:34"; "…" → End SharePlay for Everyone ends it on both;
  closing the player leaves SharePlay. "Start Only for Me" plays on with no
  error. With no call on, Watch Together opens the system SharePlay sheet
  (pick a contact; FaceTime starts with the title offered; the invitation
  shows the poster). A friend on another server, or whose account can't see
  the title, is told so and leaves. Someone without Aquarium is offered it
  in the App Store.

## What the 2026-11-14 logic tests could not reach

- Music: an interruption (a call) and unplugging headphones; the lock-screen
  and CarPlay card and its artwork; ReplayGain levelling; gapless joins on
  streamed tracks; the lossless-on-cellular cap; a followed playlist
  downloading its new song; a real sleep timer running out.
- Downloads on a real phone: Wi-Fi only on actual cellular; a relaunch while
  transfers finish in the background; a stalled transfer (three minutes of
  silence) being restarted.
- The library copy: Home and Search still filled after a relaunch and on an
  offline launch.
- Lock-screen, Control Centre, headphone and media-key commands for video.
- Siri and Shortcuts end to end: the spoken reply and the "carry on or start
  over" question.
- The Follow and Now Playing widgets as drawn, and the widget's Edit picker.
- The seasonal icon offered in Settings on a date inside its window.

## Typing a password on the sign-in form

On the iOS 27.0 simulator XCUITest cannot type into the password field
(neither a tap on it nor the form's own move to it from Sign In gives it the
keyboard), so `PhoneSignInTests` skips the password, wrong-password,
disabled-account and add-account cases there; the app's own sign-in path is
exercised by every test's launch, and the requests by
`PhoneSignInClientTests`. By hand: type a name and password and Sign in
(Home appears); a wrong password and `fx-disabled` show an error and stay;
Settings › Account › Add Account adds `suite-spare1` and the accounts list
switches back. Check also that tapping the password field gives it the
keyboard (if it does not on hardware either, that is a bug).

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
   in Settings. Turn it on, then pull to refresh Requests or run a new
   search: every poster fills in, your requests' and the search row's (seen 2026-11-16 on a real server: the ones
   already seen stayed blank until this was fixed).
   Open the Seerr page (Requests until 2026-11-16) on a slow connection:
   your requests come first and every row below them shows grey
   placeholders until its posters arrive; the foot credits Seerr and TMDB.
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
8. A collection whose Jellyfin entry has a TMDB id (the QA library has none):
   its page lists "Missing From This Collection" with the films not yet here.
9. (added 2026-12-12) With a local user made in Seerr's Users page (email and
   password, not imported from Jellyfin): Connect to Seerr…, pick "Seerr
   account", type them. Expect: connected, "Signed in as" showing that user,
   and requests made as that user in Seerr. A wrong password says "That email
   or password isn't right." With Seerr's local sign-in turned off in its
   settings, expect a plain refusal, not a crash.
10. As that Seerr account, delete its session in Seerr, then open Requests:
    expect "Reconnect to Seerr"; Reconnect in Settings opens the sign-in sheet
    with the address filled in and asks for the password again (it is never
    kept, and the Jellyfin account must not be signed in instead).

## The wordmark (added 2026-11-20)

The UI tests check the sign-in wordmark exists and reads "Aquarium"; only an
eye can say the bubble sits right.

1. Home's top bar, the sign-in screen, Settings → Add an Account, and the
   Duo's tent idle screen: "aquarium" in rounded heavy lowercase, with a
   purple bubble where the i's dot would be, clear of the stem and of the
   letters beside it.
2. The same at the largest accessibility text size: the bubble grows with
   the word and stays over the i.
3. VoiceOver reads "Aquarium" once, not "aquar", "dotless i", "um".

## The floating top bar (added 2026-11-20)

`PhoneHeroBar` on Home and title pages (changed 2026-11-22: bare at the top
of the page, glass discs once it moves, no blur). The UI tests check where
the bar and the artwork sit and that it stays put and answers; a unit test
checks when the wordmark fades and the discs arrive. Only an eye can judge
how it looks.

1. Home with a bright hero (a yellow or white poster), not scrolled: the
   picture is sharp to the top of the screen, with no blurred strip and no
   band. The logo, wordmark, Search and Refresh are white with a soft shadow
   and read on the poster; so do the clock and battery.
2. Drag Home up slowly: the wordmark fades out under the finger and is gone
   within about 96 points; early in that, Search and Refresh fade onto discs
   of glass like the tab bar's. Drag back to the top: the discs go and the
   wordmark returns. No blur comes in at any point, and rows pass under the
   discs sharp. The clock sits on whatever is under it: judge whether that
   is acceptable over posters.
3. A title page: bare Back over the artwork; scrolled, Back is on a glass
   disc and no title comes into the bar.
4. Both again in dark mode, and on a real iPhone. In Settings › Appearance ›
   Liquid Glass, Clear and Tinted: the discs follow the setting.
5. The iPhone Duo (added 2026-11-21): the same bar floats on both screens.
   Closed, the wordmark and buttons sit below the 24-point dead strip with
   the hero behind them; open, they clear the status pill's column; open and
   held upright, they sit on the status strip's line beside the pill. The
   discs arrive on scroll in every pose.
6. Search and Live TV (2026-11-21; unchanged on 2026-11-22, these two still
   have it): the bar is the blur, not a band. On
   Search, results scrolled under the bar show through it smeared, with no
   hairline; on Live TV the header has only the page under it.

## Shell items with no automated driver (added 2026-11-22)

The logic under each is unit-tested (`PhoneQuickActionsTests`,
`PhoneAppIconChoiceTests`); the system's half is not reachable from XCUITest.

1. Home Screen quick actions: with something part-way, press and hold the
   app's icon. Expect the first entry to name it (an episode by its show,
   with "Season 2: Episode 3 · Title" under it; a film by its title with
   "Continue watching"), then Search. Choose the first: its title page opens
   (not the player). Choose Search: Search opens. Signed out, the menu is
   empty.
2. Settings › General › App Icon: pick another icon. iOS shows its own
   "You have changed the icon" alert and the Home Screen icon changes; the
   tile gets the tick and the App Icon row names it. Pick Aquarium again.
3. Handoff: play a film on the phone, then on an iPad or Mac signed in to
   the same iCloud account pick Aquarium from the dock or app switcher. The
   same film opens there at about the same point.
4. Spotlight: search the Home Screen for a film in the library and tap the
   Aquarium result: its title page opens.

## Delete from Server (added 2026-11-26)

The test accounts may not delete, and no test Seerr has a Radarr or Sonarr, so
the automated checks stop at "not offered". These need an account that may
delete on Jellyfin, a real Seerr with Radarr and Sonarr, and titles you are
willing to lose.

- [ ] Press and hold a film Radarr looks after → Delete from Server… is last in the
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
- [ ] Phone/iPad: tap the picture to bring the controls up, then at once tap
      where a control is: the control acts, the picture doesn't skip.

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
- [ ] Small phone (SE): the field the server's answer focuses scrolls clear
      of the keyboard, and scrolled, the page doesn't run behind the clock.
- [ ] "Use a different server" forgets the name picked on the last one; an
      answer to an address since edited doesn't move focus mid-word.
- [ ] Revoke the session on the server: the app comes back to that account's
      sign-in form with "…'s sign-in at … has ended", the keyboard not up.
- [ ] Settings → Account → Sign out: on iPad the question points at the button.

## Subtitles drawn by the app (2026-11-29)

Text subtitles over Apple's player are the app's own drawing now
(`PlayerModel+DrawnSubtitles`); the simulator tests cover timing and changes
made together. Not automatable:

- [ ] On a real device, an HEVC title with an embedded text subtitle: lines
      come up as they are spoken (they were 10 s late), and picking another
      language changes them at once with no reload of the picture.
- [ ] AirPlay to a television with a subtitle on: the picture reloads once
      and the subtitle is on the television.
- [ ] Picture in Picture with a subtitle on: the small window has no
      subtitle (known gap); it is back when the window closes.
- [ ] A title whose only subtitle is ASS or a picture subtitle (PGS) still
      shows it as before.

## Home's hero after switching away (2026-11-30)

Going to the background lays the app out on its side for the app switcher,
and a hero asked for its backdrop wider and dropped the one on screen: the
app came back to blurs. `ImageLoaderTests` covers the rule
(`RemoteImage.step`); the trip itself is not automatable, because a phone
simulator paired with a watch kills the app the moment it is suspended
(WatchConnectivity and the simulator's file coordination), so it comes back
as a new launch.

- [ ] On a real iPhone, Home open on a hero with a picture: go to another
      app for a few seconds and come back, several times, by the home
      gesture and by the app switcher. The hero is sharp the instant the app
      is back, never a blur resolving. The app's card in the switcher is
      sharp too.
- [ ] The same on an iPad and on a Duo in each pose.
- [ ] Turn the phone on its side on Home: the picture stays while a sharper
      one arrives, with no blur in between.

## Download language and the diagnostic log (2026-12-03)

The picker, the matching and the log's text are tested; what a real file
sounds like and what the share sheet does with the log are not.

- [ ] Settings › Downloads › Audio language set to a language the file's
      default soundtrack is not in (a film whose first track is Japanese,
      with English second): download it at a transcoded quality and play it
      offline. It is in the chosen language, and the player's Audio menu
      names that track as the one in the download.
- [ ] The same film with the setting on Same as playback and Settings ›
      Audio › Audio language set: the download follows the player's language.
- [ ] A file whose soundtracks have no language tag, only names ("English
      5.1"): the download still comes in the chosen language.
- [ ] Settings › About › Save Full Diagnostic Log on a real iPhone after a
      download: Share Log appears, the share sheet opens with a `.log` file,
      and the file sent (AirDrop or Mail) lists the device, the settings and
      the download, then the log. With a watch log fetched earlier, it ends
      with that log.
- [ ] Settings › Apple Watch › Diagnostics has Fetch Log from Watch and the
      list of logs, and no button for the iPhone's own log.

## Server dashboard, phase 1 (2026-12-05)

The rows appearing for an administrator and not for an ordinary account,
and each page opening with what the QA server answers, are tested
(`*AdminDashboardTests`); the decoding and the admin flag have unit tests
(`AquariumTests/Shared/AdminDashboardTests.swift`). Not tested automatically:

- [ ] Signed in as an administrator on a real server: Settings › Account
      ends with Server Dashboard (Overview, Active Sessions, Activity, Logs).
      Signed in as an ordinary user it isn't there.
- [ ] Active Sessions while another device transcodes (force a low quality
      there): its row says Transcoding with the reason (for example "the
      bitrate is over the limit") and the codecs and hardware encoder. A
      remux reads Direct Stream, a direct play Direct Play.
- [ ] Logs › a large log (tens of MB, a busy server): it opens without
      freezing, says only its last 50,000 lines are shown, starts at the
      newest line, and the filter finds a word. Share opens the share sheet
      with the whole `.log`; Save puts the whole file in Files.
- [ ] Demote the account to an ordinary user in the web dashboard while a
      dashboard page is open: the next refresh says the account isn't an
      administrator any more, the rows leave the Account page, and nothing
      keeps retrying.
- [ ] Switch accounts between an administrator and an ordinary user: the
      rows follow the account in use.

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
      The Overview says it is restarting; Home and the other tabs do not
      turn into the offline screen while it is away; within a minute or so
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
- [ ] A task's triggers: add a weekly trigger with a time limit, change it,
      delete it; the web dashboard shows the same.
- [ ] Devices on a busy server (thousands): the page loads (it may take
      ten seconds), searching narrows it, Show More adds 100 at a time.
      Rename a device, then see the name in the web dashboard and in Active
      Sessions. Delete a device you can sign in again on: it is signed out.
      This phone's own row is marked and its Delete is off.

## Server dashboard, phase 3: Users (2026-12-05)

Adding a user, one permission, library access, a password and Delete (with
the name typed) are tested against the QA server on a throwaway user the test
makes itself (`*AdminUsersTests`); the policy round trip, request bodies and
every guard have unit tests (`AquariumTests/Shared/AdminUsersTests.swift`).
Use throwaway users for all of these too, never a QA suite or device account.
Not tested automatically:

- [ ] **Parental control against a real client:** give a throwaway user a
      highest rating of PG, block unrated Films, and a blocked tag. Sign in as
      them (the web client or a second device): R-rated and unrated films are
      gone, as is anything with the tag. Add an allowed tag: they see only
      tagged items.
- [ ] **Access schedule:** add a time that excludes now; signing in as the
      user is refused. Change it to include now; they can sign in. Edit and
      delete a time (tap it, or swipe it away).
- [ ] **Last administrator:** on a server of your own with one other
      administrator who is the only enabled one besides you, sign in as an
      ordinary admin and open the other: Delete is still offered (you're
      there too). On a server where you are the only administrator: your own
      page says why Delete, Administrator and Disabled are off.
- [ ] **A disabled administrator:** on a throwaway administrator, Disabled is
      greyed out with a note to turn off Administrator first; turn
      Administrator off, Save, then Disabled is offered.
- [ ] **Rename** a throwaway user: the list and the web dashboard show the new
      name; their own settings (e.g. Hide Played in Latest) are unchanged in
      the web dashboard. Rename to a name already taken: refused in a
      sentence, nothing sent.
- [ ] **Your own account's policy:** turn off something harmless on your own
      Profile (Share publicly), Save: the dashboard stays. Ask another
      administrator to take Administrator away from you while the dashboard is
      open: the next save or reload closes it with a plain message.
- [ ] **Devices on a busy server:** Access › All devices off lists the
      devices the user used last; Show Every Device lists and searches the
      rest (thousands may take ten seconds).
- [ ] **Channels:** on a server with plugin channels, Access shows a Channels
      group; on one without (the QA server), it isn't there.
- [ ] **Take Password Away:** asks first; afterwards the user signs in with
      their name alone.
- [ ] Passwords never appear in the diagnostic log (Save Diagnostic
      Log) or in the console after setting one.

## Server dashboard, phase 4: libraries, plugins, API keys, backups (2026-12-05)

Making a library on a folder from the server's browser, adding a second
folder, renaming and removing it (with the name typed), and making and
revoking an API key are tested against the QA server on throwaway things the
test makes itself (`*AdminServerTests`); the options round trip, request
bodies, key masking and every guard have unit tests
(`AquariumTests/Shared/AdminServerTests.swift`). Use a throwaway library
(`aqtest-…`, on an empty folder) for all of these too: never change the QA
server's own libraries, plugins or keys. Not tested automatically:

- [ ] **Library options:** on a throwaway library, turn Real-Time Monitoring
      off, choose French and Canada, Every 30 days, Chapter Images on, two
      subtitle languages; Save says Saved. The web dashboard shows each, and
      everything not touched (e.g. "Save artwork into media folders") is as it
      was. Reopen the page: it reads back.
- [ ] **Fetchers:** on the throwaway library, open Movie metadata, turn The
      Open Movie Database on and drag it (iPhone/iPad) or move it up (Mac) to
      the top; Done, Save. The web dashboard shows it first and on.
- [ ] **Browsing the server's folders by tapping:** Add Folder… lists the
      server's drives; go into folders, Up a Folder, and choose one. A typed
      path that isn't there says so and doesn't move. Nothing on this device
      is offered.
- [ ] **Scan Library** on a real library with new files: they appear. **Refresh
      All Metadata…** asks first; afterwards edited metadata is replaced
      (images kept).
- [ ] **Remove a folder** from a throwaway library with two: asks first; the
      last folder can't be removed.
- [ ] **Plugins, on a server of your own (never the QA server):** install a
      small plugin from the Catalog (its repository is named, and the warning
      that plugins run with full access is shown); the page says a restart is
      needed and Restart Server… restarts it (phase 2's wait and reconnect);
      afterwards it is Active. Disable it, restart: Disabled. Enable, restart.
      Uninstall… asks first; after a restart it is gone. An update offered on
      Plugins installs the newer version.
- [ ] **Open in Web Dashboard** on a plugin with settings (e.g. TMDb) opens the
      plugin's page in the browser; a bundled plugin offers no Uninstall.
- [ ] **Repositories:** add `aqtest` with an https address, see it listed and
      the catalog still load; remove it (asks first). A bad address is refused
      in a sentence and nothing is sent.
- [ ] **API keys:** Copy puts the key on the clipboard (on iPhone and iPad for
      this device only, and gone after two minutes); paste it somewhere
      harmless and check it. The key never appears in the diagnostic log or the
      console after creating, copying or revoking one.
- [ ] **Backups:** Create Backup… with only the database: a new backup is
      listed with its date and "Database". The footer says restoring is done in
      the web dashboard, and no Restore is offered anywhere.
- [ ] A non-administrator never sees the rows; an administrator demoted while
      a phase 4 page is open is told so on the next action.

## Server dashboard, phase 5: server configuration (2026-12-05)

Each page loading with the server's values, a bad port being refused, the
networking warning (cancelled) and the branding sign-in message (changed,
read back, put back) are tested against the QA server (`*AdminConfigTests`);
the whole-object round trip of every configuration object, the merge onto a
fresh copy, every validation rule, the cut-off warnings, restart detection and
the tuner and guide request bodies have unit tests against a stub transport
(`AquariumTests/Shared/AdminConfigTests.swift`). **Do every check below on a
Jellyfin server of your own, never the shared QA server**: every other suite
depends on its general, transcoding, network and Live TV configuration. Note
each value before changing it and put it back afterwards. Not tested
automatically:

- [ ] **General:** change the server name, display language, metadata
      language and country, Library Scan Fan-out and Quick Connect; the
      Changes section lists each in a sentence; Save says Saved. The web
      dashboard's General page shows each, and the plugin catalog
      (Dashboard › Plugins › Repositories) is still there. Undo Changes before
      saving puts every field back.
- [ ] **Paths:** Choose… for the cache path opens the server's folder browser;
      a folder that isn't on the server is refused in a sentence before
      anything is sent.
- [ ] **Playback:** choose a hardware acceleration the server has (e.g.
      VideoToolbox on a Mac server), turn a decoding codec on, change the
      encoder preset and H.264 CRF, Throttle Transcodes and the resume
      percentages; Save. The web dashboard's Playback pages show each and
      nothing else moved. A transcode afterwards uses the new settings (its
      session in Active Sessions says so). Minimum resume above the maximum
      is refused. Show Advanced reveals the rarely touched values.
- [ ] **Networking, harmless:** add a LAN network (e.g. `10.99.0.0/16`) and
      Save: the question lists the change and says Aquarium's connection
      doesn't depend on it; Save Changes sends it; the web dashboard shows it.
      Put it back. A bad CIDR (`10.0.0.0/40`) is refused.
- [ ] **Networking, restart:** change the public HTTPS port (or another field
      bound at start-up) and Save: afterwards the page says the server needs
      a restart and offers Restart Server…, which restarts it (phase 2's wait
      and reconnect). Put it back the same way.
- [ ] **Networking, cut-off:** on a server you can reach on its own computer,
      change the HTTP port to one Aquarium doesn't use: the question warns
      "Aquarium will lose the server" naming the port. Save Changes, restart:
      Aquarium can't reach the server (the usual offline screen). Put the
      port back in the web dashboard or the server's network.xml on that
      computer, restart, and Aquarium reconnects. Also try Require HTTPS
      while connected over http (warned).
- [ ] **Branding:** turn the splash screen on and type some custom CSS (the
      monospaced editor; the note says only the web client uses it); Save.
      The web client's sign-in page shows the splash and the CSS takes effect
      there. Put both back.
- [ ] **Live TV tuners:** Add Tuner… with M3U and a playlist URL: the tuner is
      listed and its channels appear in Live TV after a guide refresh. With an
      HDHomeRun on the network, Find Tuners fills the form from what it finds.
      Remove… asks first and the channels go.
- [ ] **Guide data:** Add XMLTV Guide… with a file path on the server or a URL;
      the server reads it before adding (a bad path is refused with the
      server's reason). Refresh Guide Data starts the RefreshGuide task (see
      Scheduled Tasks); programmes appear. Remove… asks first.
- [ ] **Recording settings:** change pre-padding to 2 minutes and a recording
      path; the web dashboard shows 2 minutes (120 seconds stored) and the
      tuners and guides are unchanged.
- [ ] **Open in Web Dashboard** on Live TV opens the web dashboard's Live TV
      page in the browser; the footer says why Schedules Direct and channel
      mapping are there.
- [ ] A non-administrator never sees the rows; an administrator demoted while
      a phase 5 page is open is told so on Save.

## Server dashboard as a restricted administrator (2026-12-05)

The QA server is 12.2.0, and the UI tests (`*AdminRestrictedTests`) walk the dashboard there as an
administrator who isn't given every library. Check once on a real server of your own (12.4.0 was where
the bug showed) with an administrator account that isn't given every library:

1. Settings › Account › Libraries: wait for every library's counts. The dashboard stays, and a library
   the account can't see shows no count.
2. Open that library › Scan Library: it says the account can't see the library. Scan All Libraries
   (Overview) still scans it.
3. Every other dashboard page: none says "Not an Administrator", and the rows stay on Account.
4. With "Control other people's sessions" off for the account: Active Sessions › Message on another
   device says the account may not control other people's sessions; the dashboard stays.

## Launch splash (added 2026-12-08)

**2026-12-09:** the icon and name come up first, on their own, and the fish
and bubbles join a moment later (once frames are steady, at most 0.9 s
after the icon). Check on a real device that the icon is never alone for
long, the fish fade in rather than pop, and neither step stutters.

`Views/LaunchSplash.swift`. The UI tests see that it comes and goes; only an
eye can judge how it moves.

1. Quit the app from the app switcher and open it from the Home Screen.
   The launch screen is the app's background colour (near-black in dark
   mode, near-white in light), with no white or black flash before the icon.
2. The icon rises gently in the middle, small bubbles drift up past it,
   five fish glide slowly round it both ways (two behind it) each on one
   smooth curve with no turning back, tails sweeping, "aquarium" comes in under it, and after about two
   seconds the icon swells softly and fades into the app. Calm: nothing
   darts or snaps. No stutter, and Home is already there under it.
3. Change the icon in Settings → App Icon, quit, reopen: the splash shows the
   new icon.
4. Open again and tap during the splash: it goes at once.
5. Send the app to the background and bring it back: no splash.
   Once iOS has closed it (or it was swiped away), opening it plays the
   splash again, every time, also when a background download finishing
   had already restarted it unseen.
6. Settings › Accessibility › Motion › Reduce Motion on: the icon and name
   only fade in and out; no fish or bubbles.
7. On a real device, it is smooth from start to finish (2026-12-08/09: it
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
   grey; none can be changed. A page with nothing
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
   a 720p clip slides in behind and takes over (quality, advanced); Download
   is tapped, the ring fills, airplane mode comes on and the film plays
   (downloads, basic); the original arrives big and the transcoded one is
   squeezed at the server first (downloads, advanced); "Hello World" in
   English, Mandarin, Hindi, Spanish, French, Arabic and Bengali on the
   screen with the speech bubble changing in step, Arabic reading right to
   left (languages); a small Home turns dark from its theme button outwards, then light again and the app
   icon turns through four others and back to yours (appearance); a small
   television changes channel over a sliding guide (Live TV); a film is
   searched for, requested, waits, is on its way and drops into the library
   (Seerr); a flash and a beep out of step are nudged until they line up
   (audio sync). Expect: smooth, no stutter while scrolling or tapping, each
   loop ends where it began, and they read in light and in dark. With Reduce
   Motion on each is one still picture, not blank. They stop while the app
   is in the background.
5. Connect to Seerr from the intro's Seerr screen: the row then reads
   "Connected to" with the server.
6. On a second device signed in to the same iCloud account: the intro runs
   there too, and the language and theme from the first device are shown.

## Leaving a download for a stream (2026-12-12)

Reported on a real iPhone, with an original-quality download: from Auto
(Downloaded) to another quality, the sound played on under a still picture
until playback was paused and started again. No simulator run has shown it.

1. Download a film at original quality, HEVC or HDR if there is one, and play
   it from Downloads for half a minute.
2. Quality › a smaller quality › stream. The picture must move as soon as the
   sound is heard. Repeat with Original, and from the middle of the film.
3. If it stands still: leave it ten seconds, pause and play, then Settings ›
   About › Save Diagnostic Log without quitting the app.

## HDR downloads and screen recording (2026-12-21)

Needs a real iPhone with an HDR screen: iOS refuses HDR while the screen is
recorded, and no simulator does. An XCUITest run that films the screen (the
default) counts as a recording too, and makes every HDR download look broken.

1. Download an HDR film at original quality and play it: it opens.
2. Start a screen recording from Control Center and play it again: it plays
   from the server, and a message says why. It is not downloaded again.
3. The same with no server in reach: the error card says to stop recording.
4. Stop recording and play it: the download opens as before.
5. Start a recording while the download plays, and note what happens.

## Measure Apple TV sync, one rate at a time (2026-12-13)

Needs a real iPhone (camera and microphone) and an Apple TV in a room. The
page's sums are tested on made-up timings; only the camera, the microphone
and a real television are left. (Measure every rate, the TV's run through all
five rates, was taken out on 2026-12-13.)

1. The first time, Settings › Audio › Measure Apple TV sync shows five cards
   before the page: check the animations move smoothly, Back and Skip, and
   that the last card warns about the beeps and flashes. How it works at the
   foot of the page shows them again.
2. On the Apple TV: Settings › Audio sync › 24 fps delay › Play the test. On
   the iPhone: Measure, held at the seat with the whole television in the
   picture. The status reads "24 fps · n of 5 beats"; in about eight seconds
   the page gives one large number. Setting the clip's Sync tab to it puts
   the beep on the flash.
3. Menu out, another rate's row, Measure again: its own number.
4. The exposure check (fixed 2026-12-16; it could never see a clipped picture):
   with a bright television in a dark room, "Setting the exposure…" may take up
   to about a second longer, the picture isn't washed out once it is measuring,
   and Spread stays under 5 ms.
5. Calibrating an iPhone model with a light and a buzzer: `Tools/SyncRig/README.md`.
   Not done for any model yet; Readings › This iPhone says "not calibrated".

## One glass search field (2026-12-13)

Search, Music, Downloaded music, Audiobooks and a film or TV library now share
one glass search field (`Views/GlassSearchField.swift`), pinned with no band or
blur: the page fades out under it. The UI tests check it is there, works and is
the same size everywhere; they don't judge the look. By eye:

1. Light and dark mode, and Settings › Appearance › Liquid Glass at Clear and
   Tinted: the field and Search's back button read as one set of glass, like
   the tab bar.
2. Scroll a long list under each field: the page fades into its own colour
   under it, with no blur, no hard line and no text showing beside or
   through the field (iOS's own soft edge blurred, so it is turned off; the
   Search test checks for show-through on the standard iPhone only).
3. Before iOS 26 (an iOS 17 or 18 device or simulator): the same fade, with
   the field in material instead of glass; nothing in the suite runs there.
4. Audiobooks and a film or TV library now have an inline title (as Music
   always had): check that nobody misses the large title.
5. The real iPhone Duo, inner screen in each pose: the field clears the status
   strip and the pill.

## Device id, playback reports and search (2026-12-13)

The device id moved from the defaults into a this-device-only keychain item
(`Core/DeviceIdentity.swift`), shared by every user of an Apple TV. Each
device takes a fresh id once on updating to this build: one new entry in
Dashboard › Devices, then never another. Unit tests cover the rules; these
need hardware and the real server.

1. **Updates and reinstalls.** Note the id in Dashboard › Devices, install
   an update over the app, then delete and reinstall it: the id is the same
   each time (a reinstall keeps it on iOS and tvOS as they behave today).
2. **Backups.** Restore a phone from an encrypted backup of another: the
   restored phone gets an id of its own.
3. **Apple TV users.** Switch between two Apple TV users and open the app
   under each: one id for the box.
4. **One start, one stop.** Play a film, seek, pause, change audio and
   subtitle tracks, change quality, send it to AirPlay and back, background
   the app, then close the player: Dashboard › Activity shows one "is
   playing" and one "has finished playing". Repeat on a weak line where a
   reopen fails and is tried again: still one of each.
5. **Search.** Type a term a letter at a time with the server's log open:
   nothing for the first letter, then one search per pause in typing, and no
   "Search provider … failed" warnings.

Not done in this change: devices that took up a sign-in from iCloud
Keychain still share that token, and Jellyfin lists a device per token, so
the device list only settles once each device signs in on its own.


## TLS drops on a poor line (2026-12-13)

On a poor Wi-Fi line (or a phone hotspot at the edge of its range) a secure
handshake is cut off half way and reads as a TLS error. Both players now take
it as a lost connection: they wait a second, reopen at the playhead, wait
three seconds before a second try, and get their two tries back after two
minutes of playing. The unit tests cover the rules (`PlayEngineValuesTests`);
on a real phone, on a line that drops now and then, play a film for an hour
in Automatic and with mpv forced: it rides out each drop with a spinner and
never shows "A TLS error caused the secure connection to fail" while the line
comes back within a few seconds. Server › Activity still shows one start and
one stop.

### Transcode Not Available (2026-12-21)

With an account the administrator has stopped converting video for, on a real
server (the tests use a stand-in answer, and `fx-notranscode` for the read):

- [ ] Settings › Video and Storage, a title's Download and More › Play at a
      set quality menus, a card's long-press Download menu, and the player's
      Quality card all show "Transcode Not Available", greyed out, with the
      converting choices greyed out under it. VoiceOver reads the words and
      calls the choices dimmed.
- [ ] Turn the switch back on in the dashboard with one of those open: within
      a minute it offers everything again, without leaving the screen. Coming
      back to the app from the Home Screen does it at once.
- [ ] Turn only "Allow audio playback that requires transcoding" off: Settings ›
      Music › Stream lossless on cellular is greyed out and on; video choices
      are not greyed out.
- [ ] Turn all three playback switches off and play a film with two sound
      tracks: the other track is greyed out in the Audio card. (Which switch
      stops which stream was reasoned from Jellyfin's behaviour and checked
      only with all three off.)
- [ ] "Hey Siri, download <film> in Aquarium" with a converted default: it
      says the film was queued at original quality and why.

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
- [ ] Offline (Airplane Mode), posters already seen still draw.

## Downloads and a change of account (2026-12-23)

Switching account, signing out, or a sign-in the server stopped honouring
used to throw away the queue and every unfinished download, and a title being
downloaded again lost the copy that played. They are kept now, as the leaving
account's, and each account's place in a shared download is its own. The
simulator and the unit tests cover the logic; what they cannot show is the
system carrying real transfers across the change. With two accounts on one
server, and a season queued at a converted quality on a real iPhone:

- [ ] Switch to the other account (Settings › Accounts) while an episode is
      arriving: Downloads lists every episode under Up next, each saying
      "Waiting for <the first account>, who asked for it", and nothing is
      downloading. The server's dashboard shows the first account's encode
      stopping within a minute.
- [ ] Switch back: the episode that was arriving carries on from where it had
      got to (its bar does not start from nothing), and the rest follow.
- [ ] Under the other account, tap Start on one: it downloads from the
      beginning as that account. Remove takes one away.
- [ ] Sign out with episodes waiting, sign in again as the same account: they
      are still listed and start again by themselves (from the beginning;
      what was fetched with the old sign-in can't be carried on).
- [ ] With a finished download that says it is being downloaded again, switch
      account in the middle: the title still plays for both accounts.
- [ ] Watch ten minutes of a download as one account with the server out of
      reach, switch, and open the same download as the other: it starts from
      the beginning, not ten minutes in. Back on the server, each account's
      Continue Watching shows only its own place.

## Transfers: Wi-Fi only, stopping conversions, lookups and Retry (2026-12-23)

Six things about a transfer changed together: Wi-Fi only turned on now stops
what is already running and starts it again under the rule; a conversion that
is cancelled, paused or deleted tells the server to stop converting; a lookup
the server couldn't answer is asked again by itself; Retry asks the server
afresh instead of replaying a refused address; a file is judged whole by the
size the server stated; and an add is written at once. The unit tests
(`DownloadWiFiOnlyTests`, `DownloadStopEncodeTests`, `DownloadLookupTests`,
`DownloadFailureTests`, `DownloadQueueTests`) cover the logic with transfers
spoken for by hand. Only a real iPhone on a real cellular line shows the
system obeying it. Resume data rewritten to keep off cellular was carried on
from against Jellyfin on a Mac only; the first step below is its test on iOS.

- [ ] Wi-Fi off, Wi-Fi only off, on cellular: start a large film at Original
      quality and let it reach a few percent. Turn on Settings › Downloads ›
      Wi-Fi only. Within a few seconds the row stops moving and says "Waiting
      for Wi-Fi"; the cellular data counter for Aquarium (Settings › Mobile
      Service) stops rising. Turn Wi-Fi on: it carries on from the percentage
      it had, not from nothing.
- [ ] The same with a film at a converted quality: it waits, and on Wi-Fi
      carries on from where it was. While it waits the server's dashboard
      shows its encode stopped.
- [ ] On Wi-Fi with Wi-Fi only off, start a large Original-quality film; turn
      Wi-Fi only on (the row pauses for a moment and carries on with its
      percentage kept), then turn Wi-Fi off: the download stops and waits
      rather than moving to cellular. Wi-Fi back on: it carries on.
- [ ] Queue a season, lock the phone so the system holds the batch, and from
      another device turn Wi-Fi only on (it syncs through iCloud). Leave
      Wi-Fi. Open the app a minute later: nothing has advanced over cellular,
      and the episodes say they are waiting for Wi-Fi.
- [ ] Start a film at a converted quality, and a minute in cancel it (and,
      separately, pause it; delete it). The server's dashboard (Active
      Devices, or its log's FFmpeg lines) shows that download's encode stop
      within a few seconds, not after the minute or more its own time-out
      takes. With a film playing on the same device at the same time, the
      film goes on playing.
- [ ] Queue a season at a converted quality and stop Jellyfin for twenty
      seconds as one episode finishes and the next is about to start. No
      episode ends under Failed: the one being looked up says "Couldn't reach
      the server" or "waiting for a connection" and starts by itself once the
      server is back.
- [ ] With a failed download on the page (stop the server long enough for
      five goes, or delete and re-add the title's file on the server so its
      source changes), bring the server back and tap Retry: it downloads,
      where before it failed the same way at every tap.

## Subtitles and skip markers for a download that finished behind (2026-12-23)

A download's subtitles, skip markers and Info page are fetched when it
finishes, and that used to be in a task the app did not wait for: a season
that finished with the app in the background mostly never got them, three
goes on a bad line marked the subtitles done for ever, and nothing tried
again until the download was played with the server in reach. They are now
fetched inside the background time the finish holds, and caught up whenever
the app comes forward or the server answers again. The unit tests
(`DownloadSidecarCatchUpTests`) cover the logic; only a real iPhone shows
whether the system gives a finish in the background the time. With a season
that has text subtitles and intro markers on the server:

- [ ] Queue the season, lock the phone, and leave it until the server's dashboard
      shows the last episode done. Turn on Airplane Mode *before* opening the app, then
      open it and play a late episode from Downloads: the Subtitles card
      lists the text subtitles, Skip Intro appears, and the Info page has the
      overview. (Any episode without them finished too late for its
      background time; the next step is what puts it right.)
- [ ] With the server back in reach, bring the app forward and wait a minute
      without playing anything. Take the server away again: every episode of
      the season now has its subtitles and Skip Intro offline.
- [ ] Start a season downloading and take the server away as an episode
      finishes (stop Jellyfin, or leave the Wi-Fi it is on). Bring the server
      back ten minutes later with the app in front, wait a minute, go
      offline: that episode has its subtitles and markers too.

## Mending downloads with no server, no room, or music playing (2026-12-23)

The mending of a finished stream download now does what needs no server
whenever the files can be read, keeps the fault of a download whose second
copy never landed, and keeps off a download the music player has loaded.
The unit tests (`DownloadRepairResilienceTests`) cover the logic with made
packages and a named free space; these need a real iPhone, a real server and
real files.

- [ ] A season finished behind, then opened offline: queue a converted
      season, lock the phone and leave it until the server's dashboard shows the last episode done,
      take the network away *before* opening the app, open it and wait a
      minute on Downloads. Save the diagnostic log (Settings > About): each
      episode has a "checked N of N segments" line, written offline, and any
      "stretches there twice, cut out" line is from this launch. An episode
      that needs parts from the server shows "waiting for the server" and is
      fixed within a minute of the network coming back.
- [ ] A second copy with no room for it: with a download the log says is
      "to be downloaded again", fill the device until less than the
      download's size is free. The log says "not made again yet — no room on
      the device for a second copy", the download still plays, and its row
      stays under Downloading as waiting. Free the space and bring the app
      forward: the new copy begins by itself.
- [ ] A disk that fills part-way: as above, but fill the device while the
      new copy is coming down. The first copy is back and plays, the log
      says "the new copy didn't come (go 1 of 3); to be begun again", and
      with room made it is begun again. (Before, it was put down as done
      and never made again.)
- [ ] A song packaged as a stream, playing: download an album at a
      converted quality, start it playing from Downloads straight after it
      finishes, and leave it playing through the next song. The log has no
      "cut out" or "mended" line for a song while it is the one playing or
      the next up, and playback never stops or skips; the lines come once
      the queue has moved past it or the player is closed.
- [ ] The server at a new address: with a converted download made at home
      over the house address, sign in to the same server by its outside
      address (same account). A download with parts still to fetch is mended;
      the log says "its parts were fetched from another address of this
      server; asked for at the one it has now".

## Auto quality audit fixes (2026-12-23)

The fixes from `AUTO-QUALITY-AUDIT.md` (repo root) are unit-tested
(`AdaptiveQualityTests`, `AutoQualityScenarioTests`, `AutoOpeningTests`,
`AutoQualityChoiceTests`, `ThroughputEstimatorTests`, `SpeedCheckTests`,
`PlayerChangeQueueTests`, `AutoSharedNumbersTests`). None of them has been
watched on a real stream. Same set-up as "Auto quality on a changing line":
an iPad simulator or a Duo, the QA server through the 8098 throttle proxy,
never under 2.6 Mbps. They apply to iPhone, iPad and Mac alike.

- [ ] A first opening on a slow line. Advanced mode, Speed check off, Auto
      on, the proxy at 3 Mbps, play a 1080p title from the start: a picture
      within about 15 seconds, at 480p, and no stall after it. (Before: the
      first picture at about 35 seconds, then stalls until a step down.)
      Then resume a half-watched title the same way: it opens at the resume
      point, not at the beginning.
- [ ] The same on a fast line with a slow server (a 4K title that makes the
      QA server's encoder take several seconds to start): the opening is
      not reopened lower.
- [ ] A freeze after a step down. Proxy at 40 Mbps, then 4 Mbps until Auto
      steps down, then 2.6 Mbps as soon as the new stream shows: the next
      step down comes within about 20 seconds of the picture freezing, not
      45.
- [ ] A bigger title after a smaller one. Queue a 4K film after a 1080p
      episode on an unthrottled line, with Auto: the film reaches 4K (it
      opens there when the line is known to carry it, otherwise it climbs
      after a speed check). The other way round, the 1080p title's pill
      reads 1080p.
- [ ] Play from a grid card. Long-press a 1080p film in a library grid and
      choose Play, without opening its page: the pill reads 1080p, not 4K,
      and a file heavier than 36 Mbps is copied, not re-encoded (the
      server's dashboard says the video is direct-streamed).
- [ ] An old slow figure. Open a title through the proxy at 4 Mbps with
      Speed check on, lift the throttle, let Auto climb, and twenty minutes
      later make two short stalls (drop to 2.6 Mbps for a few seconds,
      twice): the step down is one rung or two, not straight to 480p.
- [ ] Speed check off, steady 3 Mbps: Auto stays at 480p and does not climb
      into a stall every few minutes.
- [ ] The longer speed check. On a line faster than about 45 Mbps with
      Speed check on, a heavy 4K title opens at its top; the `player` log
      shows a figure above 43 Mbps, which one 8 MB read could not show.
- [ ] A slow server start (AVPlayer). On an unthrottled line, play a 4K title
      whose encode takes the QA server several seconds to start (or put
      the proxy's start delay in front of it), with the `player` log open:
      the first line reading after the first picture is near the line's
      speed, not a fifth of it. (Before: 50 Mbps with a 10 s start read
      about 9 Mbps, because AVPlayer counts the server's wait in the first
      segment's transfer time.) `AutoOpeningTests` covers the arithmetic on
      a recorded access log; that the log behaves the same on a real phone
      is what this checks.
- [ ] An early frame, then a stall (mpv engine: an MKV the phone can't play
      natively, Speed check off, proxy at 3 to 6 Mbps, Auto's own opening).
      If the first picture shows within a few seconds and then freezes, the
      log says "picture stopped … just after an opening Auto chose" about
      4 seconds into the freeze and the stream reopens at a rung the line
      carries; with no reading, one rung down 8 seconds in. A seek in those
      seconds, a hand pick or a speed-check opening keep the 15 s grace.
- [ ] A swinging line on the mpv engine (proxy scripted between 5 and 40
      Mbps every minute or two): climbs followed by a step down within two
      minutes should be about a quarter of all climbs; a line that comes
      good and stays good is still back at the top within about 5 minutes.

## Download menus, the right to download, and deleting what plays (2026-12-23)

The tests stand in for the server's answer (`-AquariumTestNoDownloads YES`)
and for the player; these need a real server, a real account and real
hardware.

- [ ] In the Jellyfin dashboard, turn "Allow media downloads" off for an
      account and sign in as it. A film's Download menu, a show's Whole
      Series and season menus, a card's long-press Download, a song's and an
      album's menus, Downloads › Manage › Download All Music and Settings ›
      Storage all say "Download Not Available", greyed out; nothing can be
      queued. VoiceOver reads the words and calls the choices dimmed.
- [ ] Turn it back on with a title's page open: within a minute Download
      offers everything again.
- [ ] "Hey Siri, download <film> in Aquarium" as that account: it says the
      server doesn't let the account download, and nothing is queued.
- [ ] Shortcuts with the app closed or behind: run "Download <film>". The
      answer says it starts when Aquarium is next opened, or that it has
      started and iOS may hold it; open the app and it is arriving. With the
      app in front the answer is just "Queued <film>." (What iOS does with a
      transfer begun behind was reasoned from the 2026-10-23 findings and
      is not measured for a shortcut.)
- [ ] Open a show's page with every episode downloaded, add an episode to
      the server, pull to refresh (or leave and come back to the page): the
      Download menu's Whole Series stops saying all are downloaded and offers
      the new one, without relaunching.
- [ ] Play a downloaded film and, on another device's dashboard or from
      Downloads in a second window (iPad), delete it while it plays: the
      player closes, and the server's Continue Watching has it where it was
      left. Offline, the same; the place goes up when the server is back.
- [ ] Play a downloaded album and delete the song that is playing from its
      menu: online, the song carries on from the server at the same place
      (a short gap); in Airplane Mode the next song starts, or the player
      stops if it was the only one.
- [ ] Whole Series on a show while the server is restarting or one season
      is unreadable: the toast names the season left out and the rest queue.
- [ ] Watch a downloaded episode to ten minutes here, then to forty on a
      television, and start it from its page here without leaving the app:
      it opens at forty.
- [ ] Two accounts on one phone, both with downloaded music: each sees its
      own stars, play counts and playlists in Music with no server; a star
      given offline by one is not on the other's account afterwards.
- [ ] A playlist kept on the device with the phone nearly full: add songs to
      it on the server; the app says the new songs weren't downloaded and
      how much room they need.

## Which version to download (2026-12-24)

FX Versions (three files) is a film and under a minute long; the QA server
has no show whose episodes have several versions. These need a real library.

- [ ] A film with a 4K HDR and a 1080p file: Download lists both by the names
      Play Version uses, and each opens its own qualities with its own sizes.
      Pick the second, original quality: what plays offline is that file (its
      picture size in the player's details), with its own subtitles and
      soundtracks, and Downloads says "1080p · Original quality".
- [ ] The same version converted (720p): the picture and the sound are that
      version's.
- [ ] A show some of whose episodes have two versions: Whole Series and the
      season's menu list the version names once. After choosing one, the
      episodes that have it come down in it and the others in their first.
- [ ] Remove the chosen version's file from the server while its download
      waits, then let it start: "The … version is no longer on the server",
      and no other version comes down.
- [ ] Shortcuts: "Download <film>" with Version empty asks which one; with
      Version filled in it does not ask. From an automation with the phone
      locked and Version empty, nothing is queued.

## A converted stream opened part-way in on mpv (2026-12-25)

Found on the real Duo: a film mpv plays (a 4K HDR remux in MKV), changed to a
converted quality part-way through, showed black for 16 to 19 seconds. The
server had started converting at the top of the film and then again at the
place. The simulator tests prove the top is no longer asked for; only a real
phone and a real server show what the wait has come down to.

- [ ] Play such a film from its download or at Original, ten minutes in, then
      Quality › 5 Mbps. The picture should come in about the time the same
      quality takes to open from the top of the film (7 to 9 seconds on the
      server it was found on), not twice that.
- [ ] The server's log for that minute has one "ffmpeg" line for the film,
      with `-ss` at the place. Before, there were two, the first with no
      `-ss` and `-start_number 0`.
- [ ] The time shown is the film's, and the scrubber's length is the whole
      film's.
- [ ] Skip back 30 seconds straight after the change: it plays from there,
      after a wait like the first.
- [ ] With Auto on, a climb or a step down on the same film: no line
      "stalled with … buffered; restarting audio output" in the diagnostic
      log unless the stream really took more than 15 seconds.
- [ ] Listen through the change: sound and picture start together.
- [ ] The picture comes back at the place it left, within a second: not a
      few seconds on or back (in the simulator it was within 0.1 s).
- [ ] The same on a server reached over https. The simulator's server is
      plain http; the player has to be let fetch https segments named by a
      playlist that is a file on the phone, and only a real server shows it
      is. If the cut will not open, the log says "a stream cut to … would
      not open … opening it whole" and the film still plays, at the old
      wait.
- [ ] The server's log has no short encode at the top either (one that
      starts with `-start_number 0` and stops within a second). The app
      asks for one byte of the first segment before the player opens, under
      the same User-Agent, so the stream's header file is not what starts
      the encode.

## Equalizer (added 2026-12-27)

The simulator tests prove the numbers: a file read through the same audio
tap the music player uses comes out changed by what the profile says. They
cannot hear, and they play nothing through the music player or mpv with the
equalizer on. On a real phone, with headphones:

- [ ] Switch the equalizer on with a song playing: ten bands appear, and
      dragging one changes the sound as the finger moves, with no clicks.
      The page does not scroll while a band is being dragged, and still
      scrolls from anywhere else. Double-tap sets a band back to zero.
- [ ] Each preset sounds like its name; with Prevent distortion on, the
      loudest boost (More Bass on a loud track) does not distort, and the
      overall level drops by about what the page shows as the preamp.
- [ ] Save a headphone correction (a parametric EQ text file) to Files; in
      Settings › Audio › Equalizer, Import from File finds it and the
      profile appears named for it, with a slider for each of its filters.
- [ ] Equalizer on, a downloaded song and a streamed one: the sound changes
      at once when the switch is flipped mid-song, and again as a filter's
      gain is dragged. No clicks, no drop-outs, nothing on the lock screen
      changes.
- [ ] A gapless album (a live record) still has no gap between tracks with
      the equalizer on.
- [ ] A song the server converts (Stream lossless on cellular off, on
      cellular, a FLAC album): plays, without the equalizer. The page's note
      says so; nothing else should be different.
- [ ] Bluetooth headphones and wired ones: equalized. AirPlay to a speaker:
      note whether it is (not known; the tap may not run for AirPlay).
- [ ] Music only off, then a film: the player's info panel says mpv, the
      sound is equalized, and dragging a filter in Settings (iPad, beside
      the player) changes it within a second. Picture in Picture and AirPlay
      hand the film to AVPlayer and it plays without the equalizer.
- [ ] Battery over a two-hour film with Music only off against one with it
      on (mpv against AVPlayer): the note on the page promises "more
      battery", not how much.
- [ ] With the equalizer on and a song playing, switch Settings to basic
      mode: the sound goes back to plain at once; advanced mode brings the
      equalizer back as it was.
- [ ] An audiobook plays through the equalizer too (it is the music player).
- [ ] CarPlay and the watch: the watch app has no equalizer; CarPlay plays
      through the phone's, so it is equalized. Check that is wanted.
