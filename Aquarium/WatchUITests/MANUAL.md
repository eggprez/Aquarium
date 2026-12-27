# Apple Watch: what only real hardware shows

The automated suite (`WatchTests/`, `WatchUITests/`, `AquariumTests/Shared/WatchPhoneLinkTests.swift`)
runs on simulators. These checks need a real iPhone and Apple Watch, because the
simulator either cannot do them or does them differently from a wrist. Each says
why, what to do, and what passing looks like. Write the date, build and result
beside the check when you run it.

Before starting: install the same build on the iPhone and the watch (from Xcode,
or TestFlight), sign the iPhone in to the QA server as `suite-watch`
(`~/Library/Application Support/AquariumQA/suite-accounts.txt`), and run
`python3 -I suite-reset.py suite-watch` in the QA folder. Logs: on the iPhone,
Settings › Apple Watch › Diagnostics › Fetch Log from Watch (the iPhone's own
log is Settings › About › Save Full Diagnostic Log, which carries the latest
watch log at its end); pull them with
`xcrun devicectl device copy from … --domain-identifier scottai.FellyJin --source Documents/WatchLogs/<file>`
(see the memory note `watch-network-reality.md`).

## 1. Phone-to-watch file transfer (the main Download to Watch route)

**Why not automated:** in the paired simulator `WCSession.transferFile` never
reaches the watch app: the phone logs the file delivered, `wcd` on the watch logs
the bytes, and `session(_:didReceive:)` never fires (0 of 33 in the 2026-11-02
pass). Messages, application context and replies do work in the simulator, and
the unit tests cover what the watch does with a file once it has one
(`WatchDownloadsTests.testAFileFromThePhoneTakesTheAudioFilesPlace`,
`WatchLinkTests.testPiecesJoinInOrderWhicheverOrderTheyArrive`).

1. On the iPhone, open FX Compilation and choose Download to Apple Watch.
   Expect: Settings › Apple Watch › Kept on the Watch lists it as "Waiting for the
   watch", then "0 of 4 on the watch", then "On the watch".
2. Watch: On Watch shows FX Compilation, 4 songs; each song's corner shows the
   green tick. Play one with the phone in another room: it plays from the watch.
3. A book over 4 MB (the QA book is 5.6 MB and goes in two pieces; a real
   audiobook goes in hundreds): Download to Apple Watch on the iPhone. Expect the transfer
   in pieces (the phone's Transfers page shows the send moving), the book on the
   watch afterwards, and its length right (the watch measures it on arrival).
4. Cancel a transfer by hand on the phone's Transfers page. Expect it gone from
   the watch's queue too, and not asked for again on the next pass.
5. Kill both apps mid-transfer (swipe away), reopen both. Expect the transfer to
   pick up (the wants list and the relay's resume), not start over or vanish.

### 1a. Transfers that go wrong (added 2026-12-04)

What each side does is unit-tested with the session stood in for
(`WatchRelayResilienceTests` on the phone, `WatchTransferResilienceTests` on the
watch). What needs a real pair is WatchConnectivity itself failing, and the
system waking the apps. The phone's log category is `watch`, the watch's `link`
and `downloads`.

1. **Confirmed before it leaves the list.** Send a song. On the phone's Transfers
   page the row reads "Sent. Waiting for the watch to confirm it." for a moment,
   then goes. Phone log: "is across; kept here until the watch says it landed",
   then "delivered to the watch: the watch says it landed".
2. **A send interrupted part-way carries on.** Start a long book, and once the
   bar has moved put the watch in Airplane Mode for fifteen minutes, then take
   it out and open the watch app. Expect the phone log to say "send of … started
   again" and the next hand-over to be "in N of M pieces" with N below M (only
   what the watch lacked), and the watch log "piece … arrived, K in place" to
   carry on from where it was rather than from 1.
3. **A stuck send restarts by itself.** With a send that has not moved for ten
   minutes and the watch awake beside the phone, expect the row's note to change
   to "Nothing reached the watch for N min; sent again" with no tap on Sync.
   With the watch out of reach it is left alone, and the row keeps its "may be
   out of reach" warning.
4. **Out of room.** Fill the watch until Storage shows under 100 MB free, then
   send an album. Expect the rows to read "The watch is out of room: … free" and
   nothing to be handed over; delete something on the watch and expect them to
   go by themselves once the watch has reported its storage again.
5. **A server that fails for a while.** Stop the server mid-fetch for five
   minutes. Expect the row to read "… Trying again in N min" and the watch to
   show the item still arriving, not failed; start the server and expect it to
   finish with no tap.
6. **Overnight.** Queue a playlist's worth with the watch off the wrist, put the
   phone away and leave both on their chargers overnight. In the morning the
   phone log should show "background catch-up: N rows" at least once, and the
   list on the watch should be complete or further along than when it was left.
   (`e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"scottai.FellyJin.watchrelay.catchup"]`
   in lldb runs the catch-up at once on a device build.)
7. **A watch with a large library launches.** With 1,000 or more songs on the
   watch, open the watch app cold several times. The watch log should no longer
   say "the previous run did not go to the background before it ended" on each
   launch, and "the folders differed from the index" should appear only after a
   launch that followed a kill.
8. **Upgrading mid-transfer.** Install this build over one with transfers in
   flight. Files fetched by the old build (under tmp) should move to the new
   staging folder and still go across; a row left sending is handed over again
   ten seconds after launch.
6. A kept playlist short on the watch (iPhone Settings › Apple Watch › Storage
   on the watch says "N of M songs" with N below M and nothing moving): tap
   Sync the Watch Now on the iPhone. Expect the watch log to say "playlist …:
   K songs of the list had no record here; queued (sync now)" and the count to
   climb. The watch's side is unit-tested
   (`WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain`,
   `testASongOfAListCancelledByHandStaysOffUntilSyncNow`); the phone marking
   the list for Sync Now and the file reaching the watch need a real pair.

## 2. The real watch's network

**Why not automated:** on a watch `NWPathMonitor` reports "down" all day even
with Wi-Fi listed, and the path through the phone reports itself as Wi-Fi; the
watch's own requests to the server work for a while, then time out or fail TLS
for hours (memory `watch-network-reality.md`). The simulator's network is always
up through the Mac. The unit tests pin the path monitor's word
(`testWithThePathMonitorDownTheWatchNeverTakesItBack`,
`testThePathMonitorsWordAloneNeverTakesBackFromThePhone`).

1. With the phone app installed, queue 20 songs from the watch's own album page.
   Leave the watch on the wrist for an hour, raising it now and then. Expect
   every song to arrive through the phone; the phone's log has no burst of
   `cancelFetch` (the 1,418-cancel bug, commit 05ce303).
2. Fetch the watch log afterwards. Expect "network: down" lines and no "fetching
   it here" lines while the phone was in reach.
3. Put the phone in another room (out of Bluetooth range) with Wi-Fi on the
   watch. After 20 minutes, expect the watch to take items back and fetch them
   itself ("the phone has been away N min; fetching it here").
4. Settings › Server on the watch: note what it says while the watch's own
   requests are failing. It should say "Out of reach" when they time out or fail
   TLS, "Sign-in expired" when the server answers 401, never "Connected"
   (`WatchClientTests.testSettingsDoesNotSayConnectedWhileTheSignInIsRefused`).
5. Server recovery: with the watch app open on "Server out of reach", bring the
   server back. The home page asks again after 5 s, then 10, 20 and every 30
   while on screen; note how long it takes, and that queued downloads and
   listening reports go as soon as it is back.

### 2a. The watch's own route to the server (added 2026-12-04)

What the watch does when its own requests fail is unit-tested with the network
and the phone stood in for (`WatchServerReachTests` on the watch,
`WatchReadThroughPhoneTests` on the phone). What needs a real watch is the real
failures: connections that go dead when the watch moves between its own Wi-Fi,
the phone's Bluetooth and cellular, and WatchConnectivity carrying an answer
back. The watch's log categories are `client`, `player`, `downloads` and `link`;
the phone's is `watch`.

With the phone in reach:

1. Trying again. A day of normal use, then fetch the watch log. Expect lines
   "answered on try 2" (or 3) where there used to be "now offline", and the home
   page not flipping to "Server out of reach" for a single bad request.
2. Reading through the phone. Make the watch's own route fail while the phone's
   works: Wi-Fi off on the watch with the server reachable only on the LAN, or a
   server address the watch can't resolve but the phone can. Open Music › Albums
   on the watch. Expect the list to load, the home page to say "Browsing through
   your iPhone. Only what's on the watch may play.", the watch log "reading
   through the iPhone", and the phone log "read for the watch: /Items". Note
   how long the first list takes: it waits for the watch's own tries first.
3. A long list through the phone. Songs (a hundred at a time) or an artist with
   many albums: expect it to load. A refusal shows in the watch log as "the
   phone didn't answer a read"; note the size if it does (the answer goes in
   40 KB pieces, sixteen at most).
4. Back to its own route. Undo step 2 and keep browsing. Within about a minute
   expect "the watch's own route answers again" and the note on the home page
   gone.
5. A stream while browsing through the phone. In the state of step 2, tap a
   song that is not on the watch. Expect three tries (the log's "stream
   trouble … opening again"), then "The watch can't reach the server by itself
   right now. Download this to play it here." Tap one that is on the watch:
   it plays.
6. Sign-in refused. Revoke the watch's device in the server's dashboard
   (Devices), then open a list on the watch. Expect "sign-in refused: asking the
   phone for it again" in the log and the list working on the next try, with
   nothing typed.

With the phone out of reach (another room, or switched off; watch on Wi-Fi or
cellular):

7. Browsing and streaming work as before, from the server directly. Walk out of
   Wi-Fi range mid-song and back within half a minute: expect the song to carry
   on from where it was (at most three "opening again" lines), not an error.
8. A long stall. Throttle or pause the server's network for 40 s mid-stream
   (the QA proxy on 8098 does this). Expect "stream trouble (stalled)" after 30 s
   and the stream opened again at the same place.
9. Pause for a long time. Pause a stream, wait fifteen minutes, press play.
   Expect it to play from where it was paused. It used to do nothing, or fail.
10. The watch's own download, cut off. With no phone app in reach for 20 minutes
    (so the watch fetches for itself), start a book download and walk out of
    range half-way, then back. Expect "trying again in 30s", then "carrying on
    from where it was cut off" when the server's file is sent as it is (an
    mp3/m4a original), or a fresh start for a converted one. The download must
    never end as "failed" for a lost network, however many times.
11. The monitor says no, the server says yes. Same state as step 10 with the
    path monitor printing "network: down": expect "the monitor says no network,
    but the server answers: fetching here" within five minutes, and the queue
    moving. Before this the queue sat until the phone came back.
12. Listening reported without the phone. Play a downloaded book for ten
    minutes with the phone off, stop, and check the book's position on the
    server within a few minutes of the watch app next being on screen. It used
    to wait for the phone whenever the monitor said "down".
13. Covers offline. Browse Albums once with the server in reach, then put the
    watch in Airplane Mode and relaunch the app. Covers seen before show for
    downloaded albums' rows and anywhere else the list is shown.

## 3. The path monitor always reporting down

1. Watch log, any day of normal use: expect "network: down via …" on almost
   every launch. Kept playlists (switched on in iPhone Settings › Apple Watch)
   must still arrive: the mirror does not wait on the path monitor (commit
   c08deb9). Switch one on and wait; expect its songs queued on the watch within
   a minute of the watch app next opening.

## 4. Background audio and Bluetooth headphones

**Why not automated:** watchOS long-form audio asks for a Bluetooth route on a
real watch (the route picker); the simulator plays through the Mac.

1. With no headphones paired, press Play on a book. Expect the route picker; if
   dismissed, the player shows "Choose where to play, then try again".
2. With AirPods: play a book, lower the wrist for 10 minutes. Expect it to keep
   playing, and the Now Playing app/complication to show it.
3. Take the AirPods out. Expect a pause (system pause, not counted as a user
   pause). Put them back and press play; it resumes from the same place.
4. A phone call or Siri during playback: expect a pause and a resume after
   (`.shouldResume`).
5. The Digital Crown on Now Playing sets the watch's volume; the level bar shows
   beside the crown only while it moves. On the iPhone remote page the crown
   sets the phone's volume.
6. One downloaded song into the next, wrist down: iPhone off or in another
   room, shuffle a downloaded playlist on headphones, lower the wrist and leave
   it for three songs. Expect each to start by itself, and the watch log to say
   "straight into …" for each. Until 2026-12-27 the next song sat silent until
   Play was pressed: the watch suspended the app in the gap between songs.
7. Book place across a lowered wrist: play to 1:27 (inside the first five
   minutes), lower the wrist, wait a minute, open the book again. Expect 1:27
   (the server stores 0 this early). On this branch the server's 0 can win:
   `WatchBookPlaceTests.testABooksEarlyPlaceSurvivesTheServersZero` (expected
   failure, fixed on `claude/qa-fix-list-cb0b58`).

## 5. Complications and the Smart Stack on a real face

**Why not automated:** the widget extension is drawn by the system on a watch
face; XCUITest cannot reach a face, and the simulator's face editor is unreliable.
The unit tests cover what the app writes for the widget
(`WatchWidgetSnapshotTests`) and what its taps open (`WatchActionsTests`).

1. Add "Aquarium" to a face in each family: rectangular (Smart Stack / Modular),
   circular, corner, inline.
2. Nothing played yet: rectangular shows "Aquarium / Nothing playing"; circular a
   waveform; inline "Aquarium".
3. Play a book, pause it at about a third. Expect: rectangular shows the title,
   the chapter, and a bar about a third along; circular a gauge about a third
   full with a book glyph; corner the gauge with the title; inline the title.
4. Tap each: the app opens and plays that book (`aquarium://play/<id>`); with
   nothing in the snapshot, Resume (`aquarium://resume`).
5. Let a book play for 10 minutes: the card's bar moves in steps (it redraws at
   most once a minute or a hundredth of the book, `worthRedrawing`), not every
   five seconds.

## 6. Battery

1. Charge to 100%. Play a 2-hour downloaded book over AirPods with the wrist down.
   Note the battery afterwards (and the watch log's memory lines).
2. Leave 200 songs queued with the phone in reach overnight. Note the battery in
   the morning; the background refresh is every 30 minutes with work queued,
   2 hours otherwise (`WatchDelegate.scheduleRefresh`).

## 7. Other real-device-only checks

- **Siri and Shortcuts:** "Resume my audiobook in Aquarium", "Play FX Chaptered
  Audiobook in Aquarium", "Play FX Compilation in Aquarium", "Shuffle my music in
  Aquarium". Expect each to open the app and play. With no book in progress,
  "Resume" says "There's no audiobook to resume." The intents' code is unit-tested
  (`WatchIntentsTests`); the phrases need Siri.
- **Background refresh and background URLSession wakes** (`WatchDelegate.handle`):
  queue a download, lower the wrist, wait. Expect the file to arrive without
  raising the wrist, and the log's "background wake let go" lines.
- **Sign-in hand-off:** sign the iPhone out and in again as another account. Expect
  the watch to follow within a minute of opening it (application context), and
  queued listening from the first account not to go under the second.
- **Idle player's Resume Audiobook with no book in progress:** on this branch it
  does nothing and says nothing (master fix list; `WatchActionsTests.testResumeWithNoBookSaysThereIsNone`
  checks the action returns false). The fix branch shows "No audiobook in progress".
- **40 mm layout:** the smallest watch's book player and word breaks (master fix
  list "Layout, 40 mm"). Run the UI suite on a 40 mm simulator for a first look:
  `AQUARIUM_TEST_WATCH="Aquarium Test Watch 40mm"` with a 40 mm device made by hand.
- **Widget wordmark (2026-11-20):** with nothing playing, the rectangular
  complication shows the "aquarium" wordmark with a purple bubble for the i's
  dot. A widget is not reachable from XCUITest; check on the watch face.

## QA fixes ported 2026-11-28

- [ ] Stream an audiobook on the watch for three minutes: the server's
      activity shows one playing session, not a stop each minute.
- [ ] Open the app with the phone beside it and downloads waiting on it:
      nothing is taken back from the phone in the first minute.
- [ ] With the phone asleep and out of answers, Check Again stops spinning
      after 15 s and says the iPhone didn't answer.
- [ ] Take the server away, open the library, bring it back: within about
      30 s the library is online again without leaving the screen.

## Device id (2026-12-13)

The watch's id moved from its defaults to a this-device-only keychain item
(`DeviceIdentity`, compiled into the watch app); updating takes one fresh id,
once. On a real watch: note the Apple Watch entry in Dashboard › Devices,
install an update, and check no further entry appears.

## Network cache (2026-12-23)

The watch's client wrote every request, token header included, to the
system's network cache (`Library/Caches/<bundle id>/Cache.db`). Its sessions
now have no cache and the file is deleted at launch (`Core/NetworkPrivacy.swift`,
compiled into the watch app; `WatchClientTests`). On a real watch after
updating: the library, covers and a download all still load over the watch's
own connection, and covers already kept (`WatchArt`) still draw offline.

A download that arrives with a length the system cannot measure no longer
stops the app as it writes the "arrived short" message (`Format.whole`). Not
reproducible on demand: no file is known that measures as not-a-number.

## Download repairs (2026-12-23)

Faults found by reading the code and fixed with unit tests
(`WatchTests/WatchDownloadRepairsTests.swift`,
`AquariumTests/Shared/WatchRelayRepairsTests.swift`). None has been seen
working on a real pair yet; these are the checks only one can make.

1. **A book taken off stays off.** With a book in progress on the phone and
   Books kept on the watch, remove the book on the watch (swipe, or Remove
   Everything). Tap Sync Now, and leave the pair a day: it must not come
   back. Then tap its Download on the watch, or Download to Apple Watch on
   the phone: it comes back and stays.
2. **A failure is tried again.** Start a book's download with the server
   switched off so that it fails ("The server stopped sending it" or the
   like), switch the server on and leave the pair alone. Within about ten
   minutes of the watch app next running it is asked for again without
   Retry being tapped; the log says `queued again, try 1 of 5`. (The waits
   are 10, 20, 40, 80 and 160 minutes, counted when the app runs — the
   watch does not wake itself for them.)
3. **A file left unfiled.** Hard to stage: the watch app has to be ended
   between the file arriving and being measured. After any long batch, the
   log at the next launch should show either nothing or `was left unfiled:
   taking it up now` / `isn't wanted: removed`; Settings › Storage on the
   watch should not show more used than the downloads add up to.
4. **Launch.** With fifty or more songs downloaded, force-quit the watch app
   mid-batch and open it again: nothing already on the watch is asked of the
   phone again (the phone's Watch page shows no row for a song that was
   already there), and the count on the watch does not drop.
5. **Two accounts.** Sign the phone in as A, download a book to the watch,
   listen to minute 20 with the phone out of reach, then switch the phone to
   account B (same server). On the watch the book opens at the start for B;
   B's Continue Listening on the server is not moved to minute 20; A's is,
   once A's listening has been forwarded (it goes through the phone, which
   holds it for A). Switch back to A: the book is at minute 20 again.
   A download asked for under A and not yet arrived waits while B is signed
   in, on both sides (the phone's Watch page shows it waiting), and moves
   again under A. A book playing on the watch as the account changes stops,
   and its place is A's. Kept playlists are not per account: they are one
   list for the device, as before.
6. **A download that won't play.** Not stageable without damaging a file on
   the watch. If it happens: the item plays from the server when the watch
   can reach it, otherwise the player says "This download wouldn't play. It
   has been removed and is being downloaded again.", and the item is back in
   the queue. Three times running it becomes a failure, "This won't play on
   the watch", with Retry.
7. **The phone woken while fetching.** Start a long book to the watch, swipe
   the phone app away while the phone is still fetching it, and bring the
   watch into reach so that it wakes the phone app. The server's dashboard
   must show one download of the book, not two.
8. **Background wakes.** No direct check. A wake left unanswered shows as the
   system ending the app in the background; `log collect` after a long
   overnight sync should show none for the watch app or the phone's relay
   session.
9. **Restart the phone and leave it locked.** With the watch signed in,
   restart the iPhone and do not unlock it. Open the watch app: it must stay
   signed in (it used to be signed out, and its downloads stopped, until the
   phone was unlocked). The phone's log says `context not sent: the sign-in
   can't be read just now`.
10. **A full watch.** Fill the watch until a long book's last piece cannot be
    joined (the log says `couldn't add piece`), free some room, and open the
    app: within a minute the log says `the pieces parked for room are joined`
    and the book lands without the phone sending anything again. A download
    of the watch's own that fails for room says "The watch couldn't keep it:
    not enough space" rather than waiting on "the network".
11. **A runtime the server has wrong.** Needs a file whose real length is
    more than 3% under what the server says (a book whose runtime came from
    metadata). It used to fail three times and stop; now the second fetch
    that measures the same is kept, and the record takes the file's length.
12. **Download Not Available.** On a real pair, with the account's "allow
    media downloads" switched off on the server: Download to Apple Watch in
    a song's, album's, playlist's or book's menu is greyed out under
    "Download Not Available", and nothing the watch asks for is fetched by
    the phone (the watch's row fails with the server's reason, and the watch
    does not fetch it itself). In Settings › Apple Watch › Kept on the watch
    nothing more can be switched on. The menu and that page are covered on
    the simulator by `PhoneWatchMenuTests` and `PhoneWatchKeptTests`, with
    the watch stood in for (`-AquariumTestWatchPaired YES`). Then, with
    something asked for on the watch, turn the phone off for more than
    twenty minutes: the watch, which was told by the phone, still does not
    fetch for itself. Switch downloads back on and open the app on the
    phone: what was refused is tried again. (The rule is covered by
    `WatchDownloadRepairsTests`, section 12.)
