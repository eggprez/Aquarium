# iPad: what only hardware (or a person) can show

The automated iPad suite (`Tools/run-tests.sh ipad`, the `Pad*` classes in this
folder and in `AquariumTests/iPad/`) runs on the "Aquarium Test iPad Air 11"
simulator. Everything below is out of its reach: either the simulator cannot
do it, XCUITest cannot drive it, or the result is a look or a feel rather than
a state a test can read. Each item says what to do and what should happen.
Where it guards a past bug, the source is named.

Run these on a real iPad (ideally an 11-inch and a 13-inch, one with a Magic
Keyboard or trackpad, one with an Apple Pencil), signed in to the QA server or
a real server, in both orientations and both themes.

## Stage Manager, windows and Split View

The test simulator shows the app full screen (its multitasking mode does not
put apps in windows), so `PadWindowSizeTests` skips, and Split View beside
another app cannot be set up from XCUITest at all.

| Check | What should happen | Source |
|---|---|---|
| Narrow a Stage Manager window (or a Split View third) to phone width, then widen it again | Below compact width the tab bar replaces the sidebar and the page you were on stays; widened, the sidebar comes back with its row lit. **Known open bug on main:** the sidebar does not come back, and Settings, Music, Live TV and Downloads become unreachable until relaunch | ipad-qa-findings.md bug 4; fix 3e83bd4 is only on `claude/qa-fix-list-cb0b58` |
| Narrow straight to a medium width (about 700 pt) | Sidebar stays | ipad-qa-findings.md |
| In a window smaller than the screen, look at the top-leading corner on Home, a title page, Settings and the player | The window's close / minimise / full-screen buttons never sit on Back, the sidebar toggle or the account avatar; a tap just right of them goes Back | master-fix-list "Window controls sit on the back button"; player fixed a6fcf5c (QA W1, 52 pt inset); bars fixed 4775e86 (not on main) |
| Resize a window while a video plays, down to about 375 × 500 | Playback continues, pills drop to glyphs, Quality / More / Up Next cards and Info fit | qa-2026-11-11-player REPORT, "Resized iPad window" |
| Two Aquarium windows side by side (Stage Manager, or drag a title to the edge) | Each window keeps its own section and stack; playing in one does not break the other | not designed for; record what happens |
| Settings in a window between 610 and 720 pt wide | One column (the phone's list); at 720 pt and more, the list and the page side by side | 6344432 |
| Rotate during each of the above | No black band over the lower page after the first rotation | ipad-qa-findings.md bug 12 (not reproduced since) |

## External display

| Check | What should happen |
|---|---|
| Connect a display (USB-C or AirPlay mirroring) and play a film | The video goes full screen on the display; the iPad shows the controls or mirrors, without the picture stretched |
| Stage Manager on an external display: an Aquarium window there | Sidebar, hero and grids lay out for that window's size (hero 2.4:1, capped at 560 pt tall) |
| Disconnect mid-play | Playback continues on the iPad |

## Keyboard (Magic Keyboard, Smart Keyboard)

The app defines no iPad keyboard shortcuts of its own (its shortcuts are
macOS-only); `PadKeyboardTests` covers Return, Tab and Escape.

| Check | What should happen |
|---|---|
| Hold ⌘ on Home, a title page and in the player | The system's shortcut overlay lists only system commands; nothing the app promises is missing |
| Space, arrows in the player | Not implemented on iOS (no shortcut). Record whether anything happens |
| Tab / arrow-key focus through the sidebar rows (Full Keyboard Access on) | Every row, the Search row and the gear can be reached and opened |

## Trackpad and mouse (pointer)

XCUITest cannot hover on iOS, so none of this is automated.

| Check | What should happen |
|---|---|
| Hover over sidebar rows, poster cards, the hero's thumbnails and the player's pills | The pointer takes each control's shape and a highlight; nothing is unreachable by pointer |
| Secondary click (two-finger click) on a card, a season chip, a song | The same press-and-hold menu as a long press (`PadContextMenuTests` covers the long press) |
| Press and hold a card in a library grid (Fixture Films), upright and on its side | The card lifts and its menu opens (Play, Play Next, Favorite, Download…); the title does not open. XCUITest's press opens the title instead, so `testLibraryGridCardHasTheMenuToo` is an expected failure; a real touch gave the menu on the simulator, 2026-11-13 |
| Move the pointer over the playing picture | The controls come up; they hide again after 4 s still (the Mac's pointer clock is macOS-only, so check the iPad's behaviour is sensible) |
| Two-finger scroll on Home's shelves and the hero | Shelves scroll sideways; the hero pages |
| Drag the timeline with the pointer | Scrubs with the trickplay thumbnail and the chapter name above the thumb |

## Apple Pencil

| Check | What should happen |
|---|---|
| Tap sidebar rows, cards, pills, the timeline with the Pencil | Same as a finger |
| Hover with an M2-or-later iPad and Pencil 2 / Pro | Same highlights as the pointer |
| Scribble into Search, the library's name filter, the sign-in fields | Handwriting becomes text; Search runs on Return |

## The mpv engine

mpv cannot be chosen on an iPad: `Preferences.pinSettingsNotOfferedHere` sets
the engine back to Automatic at every launch, so a simulator run is always
AVFoundation (`PadPlayerInfoTests.testMpvPreferenceIsPinnedToTheAppleEngineOnIPad`
checks that pin). On a real iPad, mpv is reached only through the engine
policy, by a file AVPlayer cannot play.

| Check | What should happen | Source |
|---|---|---|
| Play `film.dts_mkv` and `film.truehd_mkv` (QA server) | Info's Engine row reads "mpv · hardware decoding (videotoolbox)"; sound plays | ipad-qa-driving.md |
| An ASS subtitle (`film.long_multitrack`, French ASS) on a server transcode | Shows on first pick, at the foot of the picture | QA 2026-11-11 N3 |
| Spring at 5 Mbps after English was picked on it before (server remembers it), started fresh: the server burns English in | Menu ticks English; Off reopens the stream and the line is gone at the next cue | 2026-11-29, iPad Pro 13 sim, AVFoundation |
| Picture in Picture on mpv with Fill on | A 16:9 window with the subtitle in it; Fill comes back when PiP closes | QA 2026-11-11 N2 |
| Connection drop on mpv (turn Wi-Fi off past the buffer) | "Can't reach" card over the right episode; Try again resumes where it stopped; the episode is not marked watched | master-fix-list "Dropout as end of episode" (TV); iPad not run |

## Picture in Picture, deeper

`PadPictureInPictureTests` starts and stops PiP from the button and checks
playback continues in the background. By hand:

| Check | What should happen | Source |
|---|---|---|
| PiP window position | Start PiP from the player's button, then drag the window to each corner and back. Where it first lands is iPadOS's choice (the corner it was last left in; top trailing on a fresh device), and no API sets it: if it lands on the AirPlay / PiP / "…" buttons, record it, and check that "Leave Picture in Picture" can still be reached by moving the window. `PadPictureInPictureTests.testPictureInPictureStartsAndStops` keeps this as an expected failure | QA 2026-11-11 smaller issues; iPad suite 2026-11-13 |
| Return to the app while PiP is up | The video comes back into the player (today it stays in PiP until "Leave Picture in Picture"; recorded as a design choice) | QA 2026-11-11 |
| Close PiP with its own close button | Returns to the player paused, position saved | ipad-qa-findings.md |

## Timing-dependent player checks

| Check | How | Source |
|---|---|---|
| A tap on a pill or "…" just as the controls fade still works | Tap the picture, wait about 4.45 s, tap a pill: the card opens rather than the controls coming back | player-fade-dead-buttons.md, 58f77cf |
| Sleep timer firing while the Up Next card is up | 15-minute timer on an episode near its end: the player closes without a crash | ipad-qa-findings.md bug 1 (route not run since the fix) |
| Hold for 2× | Long-press the picture: 2× badge; release returns to the speed set | |
| Pinch to fill | Pinch the picture: Fill toggles both ways | QA 2026-11-11 (scripted pinch did not register) |

## Look and feel (visual checks)

| Check | Source |
|---|---|
| Hero backdrop cropped from near the top, faces not cut at the brow | c643527 (hero-crop-focus) |
| Hero art present offline (library copy saved the backdrop at the hero's width) | 6344432 |
| Light theme: the "FEATURED" eyebrow reads over bright artwork | master-fix-list iPad |
| Largest Dynamic Type: sidebar rows, hero search/refresh, title actions do not overlap or truncate to "Fa…" | master-fix-list iPad (fix 4775e86 not on main) |
| No empty poster tiles for items with no art; cast without a photo gets a figure | master-fix-list iPad |
| Ambient colour wash under a title page's header; glass bars over content; no card hairline | ipad-design-scheme.md |
| Info popover readable over a bright picture | QA 2026-11-11 |
| Settings' two columns: the page heading pinned, rows never slide under a see-through bar | 6344432, 30cbbc2 |
| Portrait episodes on a 13-inch: one across or two (design record says two) | master-fix-list "user's call" |

## Playlists, smart playlists and Settings (added 2026-11-14)

What `PadPlaylistTests`, `PadSmartPlaylistTests`, `PadSettingsAccountsTests` and
`PadSettingsMoreTests` could not reach.

| Check | What should happen | Why not automated |
|---|---|---|
| Playlists with no playlist at all | "No playlists yet" with the hint about the + | Every account on the QA server sees its public playlists, so the list is never empty |
| Playlists while loading, and with the server refusing | A skeleton of six rows; then an error with Retry | The skeleton is up for a fraction of a second on a local server; the error needs the server to fail one request |
| A playlist row's and a playlist song's press-and-hold menu | Rename and Delete Playlist on the row; Remove from Playlist on the song (fixed 2026-11-15; seen by hand on the simulator) | PadPlaylistTests; on a real iPad, once |
| A song's "…" → Add to Playlist → New Playlist… | An alert asks for the name (the album's, to start with); Create makes the playlist with the song (fixed 2026-11-15) | PadPlaylistTests; on a real iPad, once |
| Any toast on an iPad with the sidebar up ("Created …", "Added … to …", "Deleted …", "Refreshing Live TV…", "Signed … out of this device") | The card slides up from the foot of the page, clear of the sidebar, for three seconds (fixed 2026-11-15) | The tests see it; look once in both orientations and with the sidebar collapsed |
| A pushed Settings page held upright (Account, Live TV, Custom playlist) | Its large title is readable above the first section. On 2026-11-14 the simulator's screenshots show an empty band there while accessibility reports the title | A colour, not a state: needs eyes, both themes |
| Smart playlist offline | "Offline — answered from your downloads", songs from the downloads, Save as Playlist on Server off; the shelf of smart playlists on the offline Discover page | Needs downloaded music and the server out of reach |
| Smart playlist: a rule by plays ("Played at least N times", Most played / Recently played order) | Songs with that many plays, most played first | Play counts on the suite account are not part of the baseline; the control and its sentence are tested, the answer is not |
| A custom-playlist channel plays, with the user agent set in Settings | The stream opens; the server's log shows the user agent | The test's own HTTP server serves a playlist, a guide and a logo, not a stream |
| A person with a biography | Born / died line, the biography cut to a few lines, Read More / Show Less | The fixture people have no biography (metadata from .nfo only) |
| Sign-in of a second account by Quick Connect in the Add Account sheet | The code, approved elsewhere, adds the account | The password path is tested; this is the same sheet's other mode |

## Hardware-only services

AirPlay (no route picker in the simulator), SharePlay in a FaceTime call (including "Start from whose progress?", as in the iPhone MANUAL),
Handoff to and from a Mac or iPhone, Siri and Shortcuts, Control Centre and the
lock screen's Now Playing (skip and scrub), haptics, and real network loss
(Wi-Fi off rather than a killed proxy).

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

## The floating bar's blur (added 2026-11-20)

`padBarSurface` is now the phone's untinted blur (`HeroBarBlur`) instead of a
tinted band with a hairline. Only an eye can judge it.

1. Home over a bright hero, not scrolled: the clock reads, the strip behind
   it takes the poster's colours, and nothing below the status bar is blurred.
2. Drag Home up slowly (changed 2026-11-21): the blur grows down under the
   finger and reaches past the bar within about 96 points, and shrinks the
   same way on the way back — one blur growing, no flash and no crossfade,
   and no line across the artwork where it stops. On a flick it takes about
   half a second rather than snapping (2026-11-22). With Settings ›
   Appearance › Liquid Glass at Tinted the bar's blur carries the system's
   tint, as the phone's does (iPhone MANUAL, same section, step 3).
   Further on, when shelves pass under the bar, there is no grey band or
   hairline, and no line of text shows through behind the wordmark or the
   discs.
3. A title page long enough to scroll: the same, with the title beside Back.
4. Repeat in light mode.

## Added 2026-11-22 (iPad audit)

What the 2026-11-22 pass over the iPad source found that no automated test
can reach. The automated side of the same pass is in COVERAGE.md ("new, not
yet run").

| Check | What should happen | Why not automated |
|---|---|---|
| Open a second Aquarium window (drag a card to the screen's edge, or the app's "+" in Stage Manager) | The new window closes at once and the first keeps its section and stack: the app runs one window (`SceneDelegate.scene(_:willConnectTo:)` destroys a second window scene). Record if a blank window flashes | The test simulator shows apps full screen and cannot make a second scene |
| Settings › General › Sidebar on an iPad | Look at the small words at each row's trailing end: they read "Tab bar" / "More", the iPhone's placements, though the footer says the order is the sidebar's. Record whether that reads wrongly (TabBarSettingsView draws them on every device) | Wording to judge, not a state; `PadSidebarOrderTests` covers the order itself |
| Now Playing: Instant Mix, a station's "What's leading" sheet, the volume slider | A mix replaces Up Next ("From …" changes); the sheet lists artists and genres by points; the slider moves the system volume | What a mix or station holds depends on the server's library and the station engine (tested in AquariumTests/Shared); the slider is the system's |
| Downloads with the network cut part-way (Wi-Fi off mid-transfer), and the offline shell | Failed section with Retry / Retry All / Delete; Paused section; offline, the sidebar is Downloads alone and the Music and Audiobooks doors open what is on the iPad | A cut and a slow line are covered by `PadDownloadLineTests` through the switch proxy; real Wi-Fi going, the Failed section and the offline shell are not |

## Delete from Server (added 2026-11-26)

The test accounts may not delete, and no test Seerr has a Radarr or Sonarr, so
the automated checks stop at "not offered". These need an account that may
delete on Jellyfin, a real Seerr with Radarr and Sonarr, and titles you are
willing to lose.

- [ ] Press and hold (or secondary click) a film Radarr looks after → Delete from Server… is last in the
      menu, in red. The question names the film and offers "Delete File from
      Jellyfin" and "Remove from Radarr with Seerr". Cancel changes nothing.
- [ ] "Remove from Radarr with Seerr": the film leaves Radarr with its file,
      its request is gone from Seerr, and the film can be requested again.
- [ ] "Delete File from Jellyfin" on another film: the file is gone from the
      server's disk and the film leaves the grid at once.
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
- [ ] iPad: narrow the window to phone width and widen it again; the
      sidebar comes back.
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

## Downloading again (added 2026-12-05)
Driven on the iPhone through the slowed proxy (PhoneDownloadQueueTests); the
iPad's suite has the same proxy since 2026-12-23, but no test of these menus.

- [ ] A film still downloading: its Download button's menu has a red Stop
      Downloading first, then "Choosing a quality stops the current download
      and downloads it again" over the qualities, each with a size. A quality
      starts it over (one transfer in Downloads, at the new rung); Stop
      removes it.
- [ ] The same from the poster's press-and-hold / right-click menu (Download
      submenu beside Show Download Progress).
- [ ] A show with a season downloading: the season's submenu and Whole Series
      have Stop first, the warning counting the episodes on their way, the
      qualities; a quality restarts those and queues the rest, Stop takes them
      away and leaves other titles' downloads.
- [ ] A song or album with songs on their way: Stop Downloading in its menu.

## Server dashboard, phase 1 (2026-12-05)

The rows appearing for an administrator and not for an ordinary account,
and each page opening with what the QA server answers, are tested
(`*AdminDashboardTests`); the decoding and the admin flag have unit tests
(`AquariumTests/Shared/AdminDashboardTests.swift`). Not tested automatically:

- [ ] Signed in as an administrator: Settings › Account ends with Server
      Dashboard; each page opens in the Settings detail column, in landscape
      and portrait, and Back returns to Account.
- [ ] Active Sessions while another device transcodes: Transcoding, its
      reason, codecs and hardware encoder.
- [ ] A large log: opens at its newest line, filter works, Share and Save
      hand over the whole file (Save to Files, then open it there).
- [ ] Demoted mid-session in the web dashboard: the page says so, the rows
      go, no retry loop.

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
      delete it; the web dashboard shows the same. The editor is a sheet
      that fits in both orientations and in a narrow window.
- [ ] Devices on a busy server: loads, search, Show More, rename and delete
      as on the iPhone; this iPad's own row can't be deleted.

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

### Transcode Not Available (2026-12-21)

As the iPhone's list (iPhone/MANUAL.md, "Transcode Not Available"), on an
iPad against a real server: the words and the greyed-out choices in Settings,
a title's Download and Quality menus and the player's Quality card, and their
return within a minute of the administrator allowing transcoding again.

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
server, and a season queued at a converted quality on an iPad:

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
spoken for by hand. Only a real iPad with a cellular line on a real cellular line shows the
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
(`DownloadSidecarCatchUpTests`) cover the logic; only a real iPad shows
whether the system gives a finish in the background the time. With a season
that has text subtitles and intro markers on the server:

- [ ] Queue the season, lock the iPad, and leave it until the server's dashboard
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
packages and a named free space; these need a real iPad, a real server and
real files.

- [ ] A season finished behind, then opened offline: queue a converted
      season, lock the iPad and leave it until the server's dashboard shows the last episode done,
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


## Download menus, the right to download, and deleting what plays (2026-12-23)

As on the iPhone (its MANUAL, same heading), on a real iPad with a real
restricted account:

- [ ] With "Allow media downloads" off for the account: a title's Download
      menu, Whole Series, a card's context menu, music menus, Download All
      Music and Settings › Storage say "Download Not Available", greyed out.
- [ ] With Downloads open beside a playing downloaded film (the player's
      window and the page), delete the film: the player closes and the
      server has where it was left.
- [ ] A show's Download menu after a new episode arrives on the server,
      without relaunching: it offers the new episode.

## Auto quality on the iPad (2026-12-23)

The iPad has no Auto code of its own: every rule is the iPhone's. These are
what a simulator could not show, on a real iPad with Quality on Auto and a
long 1080p title:

- [ ] On a line that falls while it plays (walk away from the router, or
      shape the line to about 4 Mbps): the quality steps down by itself,
      the picture stops for no more than a few seconds, and it does not
      stop again at the smaller quality.
- [ ] A second fall just after the first step down (to about 2 Mbps): the
      picture stops, and Auto steps down again within about ten seconds.
      Before this date the stall after a step down was never counted.
- [ ] The title opened on the slow line with Speed check off, and again at
      home on weak Wi-Fi (where the speed check is skipped): a picture
      inside about fifteen seconds, at a quality the line carries.
- [ ] The same fall with the player in Split View, in Slide Over, in a
      Stage Manager window being resized, and on an external display.
      (Simulator, 2026-12-24, 40 to 4 Mbps: half-screen, Slide Over and a
      resized window all step down to 480p, but the picture stopped for
      about 11 s in more than half the runs, full screen included. Mended
      the same day: then no stop in fourteen runs, full screen, half
      screen, Slide Over and a small window. Two
      apps tiled side by side crash the simulator's own `backboardd`, and
      its second screen stayed black, so those two still need an iPad.)
- [ ] The same fall with the picture in Picture in Picture, and over
      AirPlay: the step down is made (in place there, so with a short
      pause), and the pill reads the new quality on return.
      (Simulator, 2026-12-24: the picture stood still for 95 s in Picture
      in Picture, twice out of twice. Mended the same day: 17 and 16 s, see
      "Tried on the iPad simulator" in AUTO-QUALITY-AUDIT.md. A later run
      took 33 s on a busy Mac; after a mend, 16 s four times and 29 s
      once; mended again, then 16 to 17 s in all twelve. Look for a picture that
      starts and then stands again, and try it a few times; the log says
      "sought under the hold" and why if it happens. AirPlay not tried.)
- [ ] Wi-Fi turned off for 20 seconds and on again, twice in two minutes:
      the title comes back each time, the second time a quality lower.
- [ ] After any of these that went wrong: Settings › About › Save Full
      Diagnostic Log. Its `player` lines now say `auto: on, at …` for each
      stream, `stall at …` with the grace that held it off, `stall not
      counted: …`, and `auto move: down to … sized by …`.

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

## One resolution while sharing (2026-12-24)

While a SharePlay session or a SyncPlay group is on, or the picture is on an AirPlay television, Auto picks one
resolution and holds it. The rules are unit-tested (`SharingQualityTests`)
and a real SyncPlay group has been run in a simulator; SharePlay and AirPlay were only
staged there, and never really on. The `player` log says `auto: held at …`,
`sharing: …` and `sharing over; auto carries on from …`.

- [ ] SharePlay on a FaceTime call, quality on Auto: the Quality card says
      "Not during SharePlay" under a greyed-out Auto, and a rung is ticked, and the pill reads it ("1080p·16").
      Slow this device's line to about 3 Mbps for some minutes: the picture
      may wait, but the quality doesn't change. Leave: within a few seconds
      Auto is ticked again with no break in the picture, and on the slow
      line it then steps down.
- [ ] SharePlay started in the middle of a title on a line slower than what
      is playing: at most one change of quality, a few seconds in ("Kept for
      SharePlay"), and none after it. The other device stays in step.
- [ ] Pick another quality by hand during SharePlay: it is taken, once, and
      kept for the next episode too. End SharePlay: Auto is back, and
      Settings still says Auto.
- [ ] AirPlay a film to a television, quality on Auto: once the picture is
      on the television, Auto is greyed out with "Not during AirPlay" and
      the resolution stays put for the whole film, on a slow line too. Back
      on this device, Auto carries on.
- [ ] The same film with only its sound on a HomePod: Auto is not held.
- [ ] A downloaded film over AirPlay plays on from the download.
- [ ] SyncPlay with two devices, one of them on a slow line: when it runs dry
      the other waits, as before, and neither changes quality by itself.
      Then the slow one leaves: Auto steps it down.
- [ ] Join a SyncPlay group from Settings with nothing playing and Speed
      check on: the title opens at what the check chose, and the others
      start only when its first picture is up here.
- [ ] In a SyncPlay group, start SharePlay for the same title: Auto stays
      greyed out throughout (the reason changes) and the quality doesn't move.
