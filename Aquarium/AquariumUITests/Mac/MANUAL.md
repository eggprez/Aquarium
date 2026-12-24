# Mac: what a person has to check

What the automated Mac suites (`AquariumTests/Mac`, `AquariumUITests/Mac`) cannot
reach. Each line says what to do and what should happen. Use the QA server
(`http://127.0.0.1:8196`, account `suite-mac`; fixtures in
`~/Library/Application Support/AquariumQA/FIXTURES.md`) and a Debug build launched
from Xcode, or the signed release build where a line says so.

Before starting: `python3 -I suite-reset.py suite-mac` in the QA folder.

## Display and picture

| # | Check | Expect |
|---|---|---|
| D1 | Play F:film.hdr10_mp4 on an HDR (XDR / HDR-capable external) display, AVFoundation engine. | Highlights brighter than the UI white; no washed-out grey. Stream Info (⌘I) says HDR10. |
| D2 | Same on mpv (`Settings ▸ Video ▸ Playback engine ▸ mpv`). | Picture tone-mapped or HDR, not green/purple, not washed out. |
| D3 | F:film.hlg_mkv on both engines. | Plays; colours natural. |
| D4 | Drag the player window between a Retina and a non-Retina display, and between an HDR and an SDR display, while playing. | No black frame that stays; the picture re-sizes to the new screen (the mpv 1×1-drawable bug, commit f420a3e). |
| D5 | Resize the player window quickly by its corner while an MKV plays on mpv. | The picture follows; it never goes black (commit f420a3e). |
| D6 | Full screen (F) on a second display, then Mission Control, then back. | The player stays full screen on that display; Escape leaves full screen, then a second Escape stops. |
| D7 | Unsigned/Debug build vs signed build: play F:film.hevc_mp4 on mpv, open Stream Info. | Signed build: hardware decoding (`hwdec-current` videotoolbox). Debug build reported `no` in 2026-10 (plan, phase 6). |
| D8 | "Deep Water": compare Home, a title page, a library and the guide against the design canvas (memory note ipad-design-scheme.md) in light and dark. | Radius 14 cards, no hairline, grouped sidebar (Libraries / Live / You), hero eyebrow + heavy title + white Play capsule, thumbnails at ≥ 900 pt window width, poster beside the facts, glass filter header with a count. The UI suite attaches these screenshots (`MacDeepWaterUITests.testScreensInLightAndDark`). |
| D9 | Hero Details button over a light backdrop in light mode. | White label on glass, readable (commit 9c6fb8c). |
| D10 | With Settings in front (main window not key), look at the hero. | Play is still a white capsule (commit b723cea). |
| D11 | Home, light and dark, on a bright and a dark backdrop; then scroll the page under the toolbar. | The icon and "aquarium" (purple bubble for the dot) sit at the leading end of the toolbar beside the sidebar button, no glass capsule behind them; white with a shadow over the artwork, the page's text colour once scrolled under the blur. |

## Sleep, wake, power

| # | Check | Expect |
|---|---|---|
| S1 | Play a long film (F:film.long_direct), close the lid / Apple menu ▸ Sleep, wake after 2 min. | Paused or resumed cleanly; position on the server (`/UserItems/{id}/UserData`) is where it stopped; no error card. |
| S2 | Sleep with a download running (F:film.versions, 2160p rung), wake. | The download continues or retries by itself; the Dock badge and the sidebar badge agree. |
| S3 | Pull the power on a MacBook while mpv plays; then Low Power Mode on. | The mpv profile moves to battery (cheaper scaling) within a few seconds; picture still fine. Plug back in: quality profile. (Compile-checked only so far: plan phase 6.) |
| S4 | While playing, leave the Mac idle past the display-sleep time. | The display does not sleep while playing; it does once paused. |
| S5 | Leave the app in the background for > 5 min, then click its Dock icon. | The page in front refreshes once (MacAppDelegate's return-to-app refresh). |

## Now Playing, media keys, system UI

| # | Check | Expect |
|---|---|---|
| N1 | Play a film; open Control Centre ▸ Now Playing. | Title, artwork, position; play/pause and ±skip work. |
| N2 | Keyboard media keys (F7/F8/F9) and AirPods/headphone controls. | Play/pause, skip. |
| N3 | Picture in Picture from the Playback menu (P) on AVFoundation, and on mpv (hand-over to AVPlayer). | A floating picture; the player window is put away, not black. Clicking the sidebar's Now Playing strip during PiP does nothing (commit 430f7d6); the PiP window's own button brings the player back. |
| N4 | AirPlay to an Apple TV from the player. | Picture moves; the Mac's window shows the AirPlay placeholder. |
| N5 | SharePlay: "Watch Together with SharePlay" in a FaceTime call. | The session starts; the other side follows play/pause. |
| N5b | SharePlay with the other person part-way through the same film on their own account. | They join at your spot; you are asked "Start from whose progress?"; Playback › Start From Someone's Progress… asks again. |
| N5b2 | SharePlay with no call (added 2026-12-17): Playback ▸ Watch Together with SharePlay with no FaceTime call on. | The share picker opens from the top of the player window with SharePlay in it; picking people starts a FaceTime call with the title offered, and the session starts when they join. Closing the picker without choosing says "SharePlay didn't start". |
| N5c | SyncPlay: "…" → Watch Together with SyncPlay → Start a New Group, with a second device joining from its Settings. | Both start together; pause, play and jumps on either move both; Leave SyncPlay leaves. |
| N6 | Handoff: start a film on the Mac, look at an iPhone's app switcher. | The Aquarium Handoff banner; opening it resumes at the Mac's position. |
| N7 | Spotlight: search for a title Home has shown. | It is listed; choosing it opens the title page. (Test mode does not write Spotlight, so only a normal launch shows this.) |

## Dock and Finder

| # | Check | Expect |
|---|---|---|
| K1 | Right-click the Dock icon after Home has loaded. | "Continue Watching" heading, up to five titles (episodes as "Show — S1E2 · Name"), then Search. Choosing a title plays it; Search focuses the sidebar's field. |
| K2 | Close the main window with a title window open; click the Dock icon. | The main window comes back (commit 9c6fb8c). XCUITest can't click the Dock. |
| K3 | Queue three downloads; watch the Dock icon; close the main window; sign out. | Badge counts transfers left; it stays right with the window closed and clears on sign-out (commit a016c37). |
| K4 | Go ▸ Show Downloads in Finder (⌥⌘R); a downloaded film's "Show in Finder"; a show's. | Finder opens the downloads folder / selects the file / the show's folder. Not automated: it drives Finder. |
| K5 | With the main window closed and only a title window open, cause an error (e.g. stop the QA server and press Favorite). | An NSAlert appears (MacAppDelegate.watchAlerts); OK dismisses it. |

## Network and security

| # | Check | Expect |
|---|---|---|
| T1 | Sign in to an HTTPS server with a valid public certificate; play an MKV on mpv. | Plays. |
| T2 | Same with a self-signed / private-CA certificate. | AVFoundation per the system trust; mpv refuses (tls-verify=yes, bundled roots) — known limitation (memory note mpv-tls-verification.md). |
| T3 | The QA throttle proxy (8098) at 3 Mbps: play F:film.long_multitrack. | Auto quality steps down; no hang (below ~2.6 Mbps the proxy itself can hang — not an app bug). |
| T4 | Kill the network mid-film on mpv (Wi-Fi off 30 s). | Open bug (master fix list, fix fe83c5b unmerged): mpv's EOF on a dropout may be treated as the end of the title — marked watched, next episode starts. Expected: a stall and a retry. |

## Account menu

| # | Check | Expect |
|---|---|---|
| A1 | Click the account row at the foot of the sidebar. | A menu: the saved accounts (with a second one added, "Switch Account"), Add Account…, Settings…, Sign Out…. Sign Out asks first; Cancel keeps you in. XCUITest opens it and chooses from it by typing (`MacSignInUITests.testAccountMenuOffersAddSettingsAndSignOut`) but can't see its items: look at the list itself. |
| A2 | Type a title into the sidebar's search field and press Return; clear the field and look at what drops down. | The Search page with results; the term is listed under the empty field. (Return did nothing until 2026-11-13, fixed on `claude/fix-mac`; the recents list is a pop-up XCUITest can't see.) |
| A3 | Coming from Favorites, click a library row where a title page was left open, then click that row again. | First click: the title page is still there. Second click: the library's top. Automated since 2026-11-13; worth a look with a trackpad's tap-to-click too. |
| A4 | Play a film, click in the player window, press Escape; play again, F, Escape, Escape. | Escape stops playback and the window closes; in full screen the first Escape leaves full screen, the second stops. Automated since 2026-11-13. |
| A5 | Turn VoiceOver on (⌘F5), open the sign-in sheet's Quick Connect, and move over the code. | VoiceOver reads "Quick Connect code" and the digits; the app doesn't crash (it crashed under XCUITest's accessibility queries until 2026-11-13, when the code was a selectable Text). |

## Things the UI runner can't do on a Mac

- Clipboard: guide ▸ Copy Title, item ▸ Copy Title. Paste into TextEdit: the title, nothing else.
- Context menus on the Dock, Finder, the PiP window.
- Window restoration across a real quit/relaunch with the system's "Close windows when quitting" setting off.
- Drag a library window to another Space; ⌘` between windows.
- Accessibility: VoiceOver through Home, a title page and the player; the thumbnail size buttons read "Smaller" and "Bigger" (commit 6704c21).
- See what pop-up menus from buttons in a window list (Download, the account row, Quality): XCUITest on macOS 27 doesn't have their items in its tree, so the tests choose from them by typing and check the result.
- The search field's recent terms: the drop-down list is a pop-up XCUITest can't see.
- Not enough disk space: fill a disk image to near full, set the downloads there, ask for a 2160p download — the alert lists the rungs that fit; Return takes the first.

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

## T1. Home and title pages under the toolbar (added 2026-11-20)

The hero and a title page's wash reach the top of the window; the toolbar has
no band of its own, only `HeroBarBlur` pinned beneath it.

1. Home over a bright hero (Big Buck Bunny's sky): the window title and the
   toolbar buttons read, and the picture is sharp below the toolbar.
2. Scroll Home slowly (changed 2026-11-21): the blur grows past the
   toolbar's foot within about 96 points of scrolling (half a second at the least on a fast scroll, 2026-11-22) and shrinks the same
   way back at the top — one blur growing, no flash and no crossfade, and
   no line across the hero where it stops (its foot fades out; not yet
   seen on a Mac, 2026-11-21). Once
   the hero has gone, the shelves blur out under the toolbar (no grey band)
   and the title never sits on a line of text.
3. A title page: no band between the toolbar and the header's wash; scrolled,
   the facts blur out under the toolbar.
4. Repeat in light appearance, and with the window not key.

## Delete from Server (added 2026-11-26)

The test accounts may not delete, and no test Seerr has a Radarr or Sonarr, so
the automated checks stop at "not offered". These need an account that may
delete on Jellyfin, a real Seerr with Radarr and Sonarr, and titles you are
willing to lose.

- [ ] Right-click a film Radarr looks after → Delete from Server… is last in the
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
- [ ] Revoke the session on the server: the app comes back to that account's
      sign-in form saying the sign-in has ended.

## Subtitles drawn by the app (2026-11-29)

Shared with the iPhone and iPad (`PlayerModel+DrawnSubtitles`); not driven here.

- [ ] A title playing on Apple's player (Info names the engine) with a text
      subtitle: lines come up as they are spoken, and changing the quality
      or the sound track leaves them right.

## Downloading again (added 2026-12-05)
Driven on the iPhone through the slowed proxy (PhoneDownloadQueueTests); the
Mac needs a download that stays in flight, which its suite has no slow line
for. XCUITest on macOS 27 cannot read a button's pop-up menu (see above), so this is by hand.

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
(`AquariumTests/Shared/AdminDashboardTests.swift`). Not tested automatically: (and the Mac UI tests are built but not run while Aquarium is open on this Mac)

- [ ] Signed in as an administrator: Settings ▸ Account has Server
      Dashboard; each row opens its page in a window of its own; opening a
      row again brings its window forward.
- [ ] A large log: opens at its newest line, ⌘F / the search field filters,
      Save writes the whole file where chosen, Share offers the file.
- [ ] Active Sessions while another device transcodes: Transcoding, reason,
      codecs, hardware encoder; the list refreshes every few seconds.
- [ ] Demoted mid-session: open dashboard windows say so and stop
      refreshing; the rows leave the Account pane.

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
- [ ] Each page (Scheduled Tasks, a task, Devices) in its own window; a
      task's trigger editor and a device's sheet open on that window.
- [ ] On a small screen (a 13" laptop), signed in as an administrator:
      Settings › Account fits on screen and scrolls inside the window down
      to the Scheduled Tasks and Devices rows (before, the window grew past
      the bottom of the screen); for an ordinary account it is still exactly
      as tall as its rows.
- [ ] A task's triggers: add a weekly trigger with a time limit, change it,
      delete it; the web dashboard shows the same.
- [ ] Devices on a busy server: loads, search, Show More, rename and delete;
      this Mac's own row can't be deleted.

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

## Basic and advanced mode (added 2026-12-12)

The **Advanced mode** switch is at the bottom of Settings › General. On, every setting is
on its own page. The app starts in advanced mode until the first-run intro
asks. What a test cannot see:

1. Turn Advanced mode off. The advanced rows leave the pages. Each tab has an
   Advanced row at its foot that opens them under it, each showing the value basic mode uses,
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
   left (languages); a small Home turns dark from its theme button outwards, then light again, with no app
   icon beside it (appearance); a small
   television changes channel over a sliding guide (Live TV); a film is
   searched for, requested, waits, is on its way and drops into the library
   (Seerr). There is no audio sync screen on a Mac. Expect: smooth, no stutter while scrolling or tapping, each
   loop ends where it began, and they read in light and in dark. With Reduce
   Motion on each is one still picture, not blank. They stop while the app
   is in the background.
5. Connect to Seerr from the intro's Seerr screen: the row then reads
   "Connected to" with the server.
6. On a second device signed in to the same iCloud account: the intro runs
   there too, and the language and theme from the first device are shown.
7. Check by eye that the intro is a sheet over the main window, and that Run
   Setup Again at the foot of Settings › General brings the main window's sheet up when
   the Settings window is in front.

## Device id and playback reports (2026-12-13)

The id is now kept in a this-device-only keychain item
(`Core/DeviceIdentity.swift`); updating takes one fresh id, once. Check
Dashboard › Devices after an update and after Migration Assistant to another
Mac (the new Mac gets its own id), and that one play with seeks, pauses and a
quality change logs one start and one stop. See the iPhone MANUAL's section
of the same date.

## Music and Audiobooks (2026-12-17)

| # | Do | Expect |
|---|---|---|
| M1 | Play an album, then switch output to AirPods and to a HomePod with the AirPlay button in Now Playing. | Sound moves with no gap longer than a second; the button shows the chosen speaker. |
| M2 | Play a song, put Aquarium in the background, and press the keyboard's play/pause, next and previous keys. | The music player answers; the menu bar's Now Playing shows the song and artwork. |
| M3 | Home on a server with music: Recently Played and New Music rows; click an album. | The rows are there under the video rows; the album opens in the Music section. |
| M4 | Download an album (song menu ▸ Download), open Downloads. | A "Music & Audiobooks" section with a Music row and a song count; it opens the downloaded music pages. Quit the server (or use the private-proxy recipe) and the album still plays. |
| M5 | Play an audiobook for a minute, quit Aquarium, open it again and play the book. | It resumes where it stopped, at the speed last chosen. |
| M6 | Volume slider in Now Playing. | Moves the music player's own volume, not the Mac's; the keyboard's volume keys still move the Mac's. |

## Dock icon (2026-12-17)

| # | Do | Expect |
|---|---|---|
| D1 | Settings ▸ General ▸ Dock Icon ▸ Choose…, pick an icon, Done. | The Dock icon changes at once, the size of its neighbours (not edge to edge); the row says the icon's name. |
| D2 | Quit Aquarium and open it again. | The Dock shows the original while it opens, then the picked icon once it has launched. Finder and Launchpad keep the original (a running app can't change its bundle's icon). |
| D3 | Switch the Mac between light and dark with a picked icon. | Note whether the Dock icon follows (it is drawn once at the pick and at launch; it may keep the look it had then). |
| D4 | Pick a holiday icon in season, then set the Mac's date past its window and relaunch. | The Dock goes back to the original and the row says Aquarium. |

### Transcode Not Available (2026-12-21)

With an account the administrator has stopped converting video for, on a real
server:

- [ ] Settings › Video: both Auto switches greyed out, off, with "Transcode Not
      Available" under them. Settings › Storage: Download quality reads
      Original quality, the others greyed out in its list.
- [ ] A title's Download and Quality menus, a card's right-click Download
      menu, and the player's Quality, Audio and Subtitles menus in the menu bar
      show the words as a greyed-out line with the converting choices greyed
      out. (Menu contents are not read by the UI tests.)
- [ ] The administrator allows it again with Settings open: within a minute it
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
- [ ] Sign out and in again, browse, play something. Then in Finder, open
      `~/Library/Containers/scottai.FellyJin/Data`: there is no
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
server, and a season queued at a converted quality on a Mac:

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
spoken for by hand. A Mac has no cellular line, so Wi-Fi only is the
iPhone's and iPad's to check; what is left here needs a real server.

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
(`DownloadSidecarCatchUpTests`) cover the logic; only a real Mac shows
whether the system gives a finish in the background the time. With a season
that has text subtitles and intro markers on the server:

- [ ] Queue the season, hide the app (⌘H) and leave the Mac awake, and leave it until the server's dashboard
      shows the last episode done. Turn Wi-Fi off *before* opening the app, then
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
packages and a named free space; these need a real Mac, a real server and
real files.

- [ ] A season finished behind, then opened offline: queue a converted
      season, hide the app (⌘H), leave the Mac awake, until the server's dashboard shows the last episode done,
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


## Downloads on the Mac: All Music, waiting notes, Show in Finder (2026-12-23)

The Mac UI tests for these were built but not run on 2026-12-23 (Aquarium
was open on the Mac; a run would have quit it).

- [ ] Downloads › Manage › Download All Music…: the toolbar's subtitle says
      the library is being read, then an alert counts and weighs the songs;
      Download queues them, Cancel queues nothing. With no room it says so
      and offers only OK.
- [ ] A converted download at 0%: its row says "Waiting for the server to
      encode the start", and with several queued and handed over, "Waiting
      its turn" on those behind.
- [ ] Show in Finder on a row whose file has gone (delete its folder by
      hand first): Finder opens the downloads folder, and no empty folder
      named for the item is made in it.
- [ ] With "Allow media downloads" off for the account: Download All Music
      is greyed out and says "Download Not Available", as do a title's
      Download menu, the context menu's Download and Settings › Storage.
- [ ] Delete the downloaded film that is playing (Downloads window beside
      the player): the player closes; the server has where it was left.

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
- [ ] Open the film in its own window and download from a card's menu there:
      when the question comes, it comes in that window.

## One resolution while sharing (2026-12-24)

While a SharePlay session or a SyncPlay group is on, or the picture is on an AirPlay television, Auto picks one
resolution and holds it. The rules are unit-tested (`SharingQualityTests`)
and a real SyncPlay group has been run in a simulator; SharePlay and AirPlay were only
staged there, and never really on. The `player` log says `auto: held at …`,
`sharing: …` and `sharing over; auto carries on from …`.

- [ ] SharePlay on a FaceTime call, quality on Auto: the Quality menu and card says
      "Not during SharePlay" under a greyed-out Auto, and a rung is ticked; the menu also has the line "Auto: Not during SharePlay".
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
