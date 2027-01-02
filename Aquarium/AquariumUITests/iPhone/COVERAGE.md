# iPhone coverage

Every iPhone-reachable function, the test that covers it, the kind of test
and its status on the last full run (see the foot of this file for the run
and how to repeat it).

Kinds: **unit** (`AquariumTests/iPhone`, or the shared unit tests in
`AquariumTests/Shared` that also run on the iPhone simulator), **UI**
(`AquariumUITests/iPhone`, against the QA server), **manual** (MANUAL.md).
Status: **pass**, **xfail** (an open app bug, wrapped in `XCTExpectFailure`
and listed in the report), **skip** (with the reason), **fail** (test still
wrong, see notes), **flaky**.

Devices: functional UI tests run on the standard phone only
(`standardOnly()`); layout tests run on all four (SE, 17, 18 Pro Max, Duo
front screen). `AQUARIUM_PHONE_ALL_DEVICES=1` runs everything everywhere.

## Logic (unit)

| Function | Test | Kind | Status |
|---|---|---|---|
| Launch splash: who gets it (not a Mac, once per process, UI tests only when asked; a window laid out in the background waits and keeps it for the opening), under 2.5 s, the launch colour and every icon's picture are in the catalog; the fish swim slowly, stay round the icon, swim both ways on both sides of it, never tip over, and the swimming splash lays out without a NaN crash; every piece is drawn once and moved by Core Animation (the icon and wordmark scheduled first and alone, the fish and bubbles once frames are steady and never with the icon, the exit waiting for the fish to have swum, exit after any test hold, each step scheduled once and in order, Reduce Motion only fades, the glide follows the curve); the fish wait for steady frames, logs how busy the main thread was, and holds the after-first-frame work until it ends (that work was the opening's stutter); Apple TV has its own full-size icon picture | LaunchSplashTests | unit | pass |
| `Format.ticks/clock/bytes/resolutionLabel/channelLabel/mediaSummary/itemSubtitle/parseDate/programWindow` | PhoneFormattingTests | unit | pass |
| `Format.ticks` under a minute | PhoneFormattingTests.testShortRuntimeReadsSeconds | unit | pass (R-TV-30s) |
| Artless audiobook placeholder is a book | PhoneFormattingTests.testArtlessAudiobookShowsABook | unit | pass |
| CarPlay: only the audio entitlement is held (never combined with video); no `FJCarPlayVideo` switch, so no Video tab; none on the Mac | PhoneCarPlayConfigTests | unit | pass |
| App Store export is signed by hand, with a named profile for the app, Live Activities, watch app and watch widgets | PhoneCarPlayConfigTests.testAppStoreExportNamesAProfileForEveryBundle | unit | pass |
| CarPlay Instant Mix: a mix that was made opens its queue (with the Offline alert over it when from downloads); a failed one alerts and opens nothing | PhoneCarPlayConfigTests | unit | pass |
| CarPlay Instant Mix: the queue really opens on the car's screen once the mix is ready | — | manual | MANUAL.md (CarPlay, step 5) |
| Up Next tapped from a list drawn before the queue moved (CarPlay, a re-dealt mix): the same song queued is jumped to; a song dealt away is played next | MusicPlayerQueueTests.testJumpingToAGone… / testJumpingToASongNoLongerQueuedPlaysItNext | unit | pass |
| CarPlay Up Next follows the queue while open: the top row is what plays next | — | manual | MANUAL.md (CarPlay, step 6) |
| CarPlay shows no Video tab on HomeView or a video car; the app appears on HomeView at all | — | manual | MANUAL.md (CarPlay, step 2) |
| The floating bar's wordmark fades and its buttons take glass discs as the page leaves its top (2026-11-22; no blur under it); the bar floats on every phone, foldable included; for the blur still under Search's and Live TV's bar: it uses the untinted variable-blur filter (not the fallback); the blur's mask leaves the bar's row clear over artwork; a blur with nothing above its clear part hides; the blur over artwork is never shorter than its least, so a foldable's front screen and an iPhone SE have one before the page scrolls; the blur is the thin one only at the top of the page and grows to the whole bar over the first 96 points of scrolling, eased, and never faster than half a second on a flick (one blur, its reach and strength blended); the system's glass lies over the blur and fades with it, so the bar follows the Liquid Glass setting (what it looks like at each setting: MANUAL); the bar's layout height follows the fold | PhoneHeroBarUnitTests | unit | pass |
| `PlayerTime.format/spoken` | PhoneFormattingTests.testPlayerTime | unit | pass |
| `Quality.choices/label/shortLabel/snapped/rungIndex/cap/smallerStream/untouchedRung` | PhoneFormattingTests (quality group) | unit | pass |
| `DownloadQualities.named/menuLabel`, catalogue keys | PhoneFormattingTests | unit | pass |
| `Languages.matches/name/audioChoices/subtitleChoices` | PhoneFormattingTests | unit | pass |
| `Artwork.ladder`, `URL.lenient` | PhoneFormattingTests | unit | pass |
| `DownloadGroups.seasonSortKey/seasonTitle` | PhoneFormattingTests | unit | pass |
| `JellyfinClient.sortBy`, `MusicSort` | PhoneFormattingTests | unit | pass |
| `LibraryView.SortOption.tiebroken/order` | PhoneFormattingTests | unit | pass |
| `BookProgress.isFinished/isStale/takesServer`, `VideoProgress.isFinished` | PhoneFormattingTests | unit | pass |
| `APIError` wording | PhoneFormattingTests.testServerErrorDoesNotShowThePath | unit | pass (R-TV-404) |
| `JellyfinClient.withPlaySession/withNewPlaySession/playSessionId` | PhoneClientURLTests | unit | pass |
| `JellyfinClient.subtitleTimedSegments` | PhoneClientURLTests | unit | pass |
| `JellyfinClient.encode/pathId/safeFileName/subtitlePath/claimsHDRItCannotCarry` | PhoneClientURLTests | unit | pass |
| `JellyfinClient.clientVersion` | PhoneClientURLTests.testClientVersionIsTheBundleVersion | unit | pass (R-80113a1) |
| `mediaSegments` (Intro and Outro asked apart) | PhoneClientStubTests | unit | pass |
| `resolvePlayback` body (MediaSourceId with track index) | PhoneClientStubTests | unit | pass |
| `nextUp` (cutoff, resumable, rewatching) | PhoneClientStubTests | unit | pass |
| `seriesNextUp` (in-progress episode wins) | PhoneClientStubTests | unit | pass |
| `removeFromNextUp`, `addToNextUp(.lastWatched)` | PhoneClientStubTests | unit | pass |
| `search` request | PhoneClientStubTests | unit | pass |
| `search` types (collections, people) | PhoneClientStubTests.testSearchIncludesCollectionsAndPeople | unit | pass (R-PM34) |
| Search sends nothing for one letter; music search is one `/Items` request for every kind, then `/Artists` (was five at once) | SearchRequestTests (shared) | unit | new 2026-12-13 |
| A search already sent is let finish and its answer dropped when the term moves on (a cancelled one is logged by the server as "Search provider failed"); only the pause before sending is cancelled | PhoneSearchTests still pass over it; the server log check is MANUAL "Device id, playback reports and search" step 5 | UI + manual | new 2026-12-13 |
| Device id: made once, kept in a this-device-only keychain item, never taken from the defaults or regenerated | DeviceIdentityTests (shared); surviving a reinstall and a backup restore is manual | unit + manual | new 2026-12-13 |
| Playback reports: one start and one stopped a viewing; a reopen (quality, track, recovery, a failed reopen) is progress; every way out closes once | ViewingLedgerTests (shared); against a real server, MANUAL "One start, one stop" | unit + manual | new 2026-12-13 |
| A TLS failure or lost network mid-stream is a lost connection, not a broken stream (both engines); recoveries wait 1 s then 3 s; the two-recovery budget comes back after 2 min of playing | PlayEngineValuesTests (shared); on a real poor line, MANUAL "TLS drops on a poor line" | unit + manual | new 2026-12-13 |
| Remux of a picture with no stated bitrate | PhoneClientURLTests.testRemuxOfVideoWithNoBitrateDropsTheVideoBitrate | unit | pass |
| `channels` paging | PhoneClientStubTests | unit | pass |
| `checkOnline` | ClientStubTests (shared) | unit | pass |
| `AppModel.push/pop`, `AppSection.id` | PhoneNavigationTests | unit | pass |
| `PlayerModel.secondsRemaining/upNextIsDue` | PhonePlayerArithmeticTests | unit | pass |
| `CloudSync.syncedKeys`, `Preferences.keysNotOfferedHere`, the removed picture keys stored and synced nowhere, `SavedSession` | PhoneSettingsRulesTests | unit | pass |
| Mix source and Romanize names travel through iCloud; power-aware quality stays on the device | PhoneSettingsRulesTests.testStationSettingsTravelThroughICloud, testDeviceSettingsStayOnTheDevice | unit | new, not yet run |
| `M3UParser.parse` | PhoneM3UTests | unit | pass |
| `IPTVModels.parseEpisodeNumber` | XMLTVEpisodeNumberTests (shared) | unit | pass |
| `GuideSchedule.resolved` | GuideScheduleTests (shared) | unit | pass |
| `DownloadAudioList`, `DownloadSegments`, `DownloadItemInfo`, `DownloadSubtitles.local`, `DownloadArtwork.key` | PhoneDownloadFilesTests, PhoneDownloadSegmentsTests | unit | pass |
| `NowPlayingSnapshot.position/fraction/link`, `ListeningActivityAttributes.ContentState` decoding | PhoneWidgetTests | unit | pass |
| `HomeRows.*` (next up target, last watched, first episode, new starts first, expired, played date) | NextUpTargetTests, NextUpRemovalTests (shared) | unit | pass |
| `DevicePose.resolve`, `usesFrontDisplay` | DevicePoseTests (shared) | unit | pass |
| `EnginePolicy.choose` | EnginePolicyTests (shared) | unit | pass |
| `AdaptiveQuality` (incl. a skip's refill not read as a slow line, 2026-11-30; early step down incl. a cliff and a read-ahead stuck low, checked climb and its waits, a failed climb held off for minutes not for good, network change, 1.7) | AdaptiveQualityTests (shared) | unit | pass 2026-12-01 |
| `SpeedCheck` (incl. the slice median of the test download, 1.7) | SpeedCheckTests (shared) | unit | pass 2026-12-01 |
| `ThroughputEstimator`; a network change forgets the old line; a climb goes by the low end of recent readings; a slow spell is held against a climb for ten minutes and speed checks' answers for fifteen; a check held back only by such a spell asks again in two minutes (2026-12-11) | ThroughputEstimatorTests, `AdaptiveQualityTests.testACheckHeldBackOnlyByAnEarlierSlowSpellAsksAgainSoon` (shared) | unit | pass 2026-12-11 |
| Auto on unsteady lines, simulated half an hour each on both engines' read-aheads: wobbling around 10 and 14 Mbps (no flapping), lurching 2–40 Mbps and drifting (no stalls), short holes ridden out, a 1080p·10 stream held or stepped down once | AutoQualityScenarioTests (shared, `AutoQualitySimulation`) | unit | pass 2026-12-01 |
| Mid-stream checks follow "Test connection speed before playing" | PhoneQualityCheckTests | unit | pass 2026-12-01 |
| A quality change is made between two players on the clock: the new stream opened behind the picture and aimed at the point before a player holds it, swapped as the picture arrives with the clock unbroken; paused, it waits and is made a few seconds after play (2026-12-11); moved ahead when ready late; made in the one player for SharePlay/AirPlay/PiP; an unopenable stream leaves everything as it was (2026-12-10) | `AVEngineHandOverTests` (shared; real AVPlayers on two made-up films) | unit | pass 2026-12-10 |
| How far ahead a hand-over opens: by the read-ahead in hand and how long the last one took, 4–12 s | `HandoverLeadTests` (shared) | unit | pass 2026-12-10 |
| A step down for a read-ahead running down is sized by how fast it fell, not by a reading from before the fall | `AdaptiveQualityTests.testAStepDownForARunningDownReadAheadIsSizedByHowFastItFell` | unit | pass 2026-12-10 |
| An original played as a plain file, which gives no reading of the line: stepped down by the read-ahead falling under eight seconds (steep or slow, after a minute of hovering, sized by the newest of the fall), left alone hovering, easing off a full read-ahead, or sawing low under a heavy file; a stall after a fall too quick to catch is sized by the fall | `AdaptiveQualityTests` (`testWithNoReadingOfTheLine…`, `testTheFallIsCaughtAfterAMinuteOfHovering`, `testAFallThatBeganInsideTheWindowIsNotReadAsGentler`, `testAStallAfterAFallWithNoReadingIsSizedByTheFall`) | unit | pass 2026-12-11 |
| A plain file that runs out before the new stream is ready hands it the line at once; a picture stopped within a second of the point is not re-aimed | scripted run, `MANUAL.md` "Auto quality on a changing line" (no unit test: it needs a file starved by a real line) | scripted | pass 2026-12-11 (iPhone 18 Pro Max sim, 40 → 4 Mbps: new picture 2.8 s after the old stopped, last frame held) |
| The frame a file stopped on is held under the players until the picture changes hands | `AVEngineHandOverTests.testAStillIsHeldUnderThePlayersUntilThePictureChangesHands`; on screen by scripted run | unit + scripted | pass 2026-12-11 |
| Auto is transcode-only (2026-12-15): its best is the transcode at the file's own size (`Quality.autoTop`); it never opens at or climbs to the original (that climb replaced the 2026-12-11 "climb to the file") | `AutoTranscodeOnlyTests` (shared), `PhonePlayerTests.testAutoOpensOnATranscodeNotTheOriginal` | unit, UI | see latest report |
| A climb that fails goes back to the rung it left, not the rung between, and the climb is held under the rung that failed, not at the rung gone back to (2026-12-31; a real Apple TV went 1440p → 4K → 720p → 4K → 480p). Any other rung is still sized by the line's reading where that is lower | `AutoHeavyTopTests` (shared): `testAClimbThatStallsGoesBackToTheRungItLeftAndNotTheRungBetween`, `testAnOrdinaryRungThatFailsIsStillSizedByALineThatFellFurther`, `testTheClimbIsHeldUnderTheRungThatFailedAndNotAtTheRungGoneBackTo`, `testAfterTheHoldTheRungThatFailedMayBeTriedAgain`, `testAClimbThatCouldNotBeLinedUpIsHeldUnderTheRungTried`, `testAStreamThatFailedJustAfterAClimbGoesBackToo`; `AdaptiveQualityTests` (three changed to match) | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| A top that takes more than its rung (the copy of a heavy file's picture, `Quality.autoTopNeed`): climbed to only on the longer speed test (eight seconds, the slowest of its downloads, `SpeedCheck.sustainedRead`), a short check goes as far as the rung under it; failing, it goes back to the rung it left whatever trickled in, and is given up for the rest of the film (also when it gives ground within three minutes of opening, or could not be lined up); the file itself stalling under Auto does not step down to a copy of the same weight; a longer test that falls short holds the top off ten minutes so it is not timed again every two | `AutoHeavyTopTests` (shared), `AutoTranscodeOnlyTests.testAClimbToAHeavyTopWaitsForALineThatCarriesIt` | unit; scripted 2027-01-01 on the Apple TV sim, QA Show S01E22 (79 Mbps 4K HDR) through a private proxy that sends 80 MB at full speed and then 60 Mbps: the short check read 21 Gbps, the longer one 60.7 Mbps, and Auto climbed 720p → 1440p and not to the 4K copy | unit pass 2027-01-01 (iPhone and Apple TV sims); real Apple TV not run (`TV/MANUAL.md`, "A heavy 4K film under Auto") |
| An HDR title that Auto has shown as the server's SDR conversion is kept to SDR for the rest of it (2027-01-01; asked for after a real Apple TV changed colour at each move across its top). Every stream Auto asks for afterwards carries the SDR-only condition (`DeviceProfile.sdrOnlyCondition`, `PlayerModel.keepsSDR`), so its top is the server's conversion at the rung's own bitrate and not the copy of the file's picture, and is an ordinary rung to the policy (`AdaptiveQuality.topTakesItsRung`: a short check climbs to it, a failed climb is held and not given up for the title). Unchanged: an HDR title that stays at its top, an SDR title, a quality picked by hand, Live TV, Auto off. Another title, a fresh start and a hand pick clear it | `AutoKeepsSDRTests` (shared), 34 tests: what counts as HDR (`Quality.isHDR`) and as a conversion (`Quality.autoConverts`), when the condition is asked for, the PlaybackInfo bodies (88.8 Mbps and no condition at an HDR top; 20 Mbps with it on a step down; 36 Mbps with it once kept), both device profiles, the resets, and the policy's treatment of the top | unit | unit pass 2027-01-01 (iPhone and Apple TV sims); on this platform nothing was played: `MANUAL.md`, "An HDR film under Auto keeps one colour". Scripted run on the Apple TV sim only (`TV/COVERAGE.md`) |
| A step down that the read-ahead's fall asks for is sized by the fall from one lump to the next where the stream arrives a segment at a time (`AdaptiveQuality.fallBetweenLumps`), and the engine's own reading is left out of that sum; a lump that is overdue is a line that has changed, and the fall is read as it stands. (2027-01-01: a 76 Mbps stream on a steady 55 Mbps line went 4K → 480p, sized by a twentieth of the stream, because between two whole segments the read-ahead falls a second a second.) The "auto move: down" log line says which figure sized the step (`Decision.sizing`) | `AutoLumpyArrivalTests` (shared): `testASteadyLineTwoThirdsOfAHeavyFilmStepsDownOneRungAndNotFive`, `testAReadingOfOneSegmentDoesNotSizeAStepTheLumpsHaveMeasured`, `testTheSameFilmOnALineThatAllButDiesStillGoesAllTheWayDown`, `testWithNoReadingALineCarryingHalfIsSizedAtHalfAndNotATwentieth`, `testWithNoReadingALineThatDiesIsStillSizedByTheFallItself`, `testAReadAheadThatFallsSmoothlyIsReadAsItAlwaysWas` | unit | unit pass 2027-01-01 (iPhone and Apple TV sims); scripted run on the Apple TV sim only (`TV/COVERAGE.md`) |
| The read-ahead rules by what the stream weighs (2027-01-01): where mpv's cache is a size in bytes that holds only a few seconds of a heavy film, "low" and "healthy" are shares of what it can hold (`PlaybackEngine.runwayCap`), so a full small cache is neither stuck low nor short of playing cleanly, while the same seconds in a cache with room still are; the end of the film in hand is not a read-ahead running down | `AutoReadAheadByWeightTests` (shared): `testAFullSmallCacheIsNotAReadAheadStuckLow`, `testTheSameSecondsWithRoomForMoreAreStuckLow`, `testASmallCacheNearlyEmptyIsStillLow`, `testAFullSmallCacheCountsAsPlayingCleanly`, `testTheEndOfTheFilmInHandIsNotAReadAheadRunningDown`, `testTheSameReadAheadMidFilmStillStepsDown` | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| A master playlist that lists the same stream again (Jellyfin after a copy of an HDR picture: the copy, then SDR encodes at the same size and rate) is followed to the first, so the copy is opened from a playlist cut to its place: one server start, not two | `PlaylistFromPlaceTests.testTheSameStreamOfferedAgainIsFollowedToTheFirst`, `testStreamsOfDifferentSizeOrRateAreAChoice`, `testAnAttributeIsReadPastTheCommasInAQuotedOne` (shared) | unit; scripted 2027-01-01 on the Apple TV sim: S01E22's 4K copy opened at 30 s from a playlist beginning at 18 s, first frame 2 s after the open | pass 2027-01-01 (iPhone and Apple TV sims) |
| The change on a real slow line: no stall stepping down, none climbing | scripted run, `MANUAL.md` "Auto quality on a changing line" | scripted | pass 2026-12-10 (iPhone 18 Pro Max sim, 40 → 4 → 40 Mbps: both changed "on the clock") |
| Engines' line readings, the hand-over on an early step down, Wi-Fi → mobile data | `MANUAL.md`, "Auto quality on a changing line" | manual | manual |
| A climb whose hand-over gives up stays on the stream playing and is held off | `AdaptiveQualityTests.testAClimbThatCouldNotBeLinedUpIsHeldOffToo` (policy); the player's back-out by scripted run | unit + scripted | pass 2026-12-01 (iPhone 18 Pro Max sim, 3–40 Mbps lurch: "climb not lined up in time; staying at 720p", no stall) |
| A server's encode is started once, two segments before where the stream opens, before the player has the stream, on an open, a resume and a hand-over; under the player's own User-Agent, or the server files it as another encode (2026-12-11) | `EncodePrimerTests`, `AVEngineHandOverTests.testOnlyAServersEncodeOpenedPartWayInIsPrimed`, `testAPauseAndASeekMadeWhileTheEncodeStartsAreKept` (shared); one encode per stream counted on the QA server by scripted run | unit + scripted | pass 2026-12-11 (iPhone 17 sim, 40 → 4 Mbps) |
| A converted stream opened part-way in on mpv is given a playlist that begins at its place, so neither the stream's first segment nor its header file is asked for first and the server starts one encode, not two (16–19 s of black on a real iPhone after a change of quality on a 4K film, 2026-12-25); the playhead is still a time in the film; a skip back past the place opens the stream again there; what the stream before had read ahead is cleared, so the opening watchdog no longer takes a slow change for a stalled audio output | `PlaylistFromPlaceTests` (11), `StaleReadAheadTests` (1); PhoneConvertedStreamPlaceTests (1, standard phone, switch proxy counting requests for segment 0) | unit, UI | 2026-12-25: unit 16/16 on iPhone, Apple TV and Mac; phone UI passes on mpv in the simulator (and fails with the cut switched off: segment 0 asked for once); QA server log shows one encoder start at the place. Not yet on a real phone or over https: MANUAL |
| Auto picked while it is on does nothing; picked over a fixed quality it keeps the stream and climbs from there (2026-12-11) | `AutoQualityChoiceTests`, `AdaptiveQualityTests.testTakingOverFromAFixedQualityMayClimbPastIt` (shared), `PhonePlayerTests.testPickingAutoKeepsTheStreamPlaying` | unit + UI | pass 2026-12-11 |
| A climb's notice goes up only with its picture; a recovery still says the move it interrupted (2026-12-11) | `BitrateNoticeTimingTests`, `AutoQualityChoiceTests.testARecoveryStillSaysTheMoveItInterrupted` (shared) | unit | pass 2026-12-11 |
| A climb is sized by three quarters of what an opening is, and one that fails is held off 10, 20, then 40 minutes (2026-12-11) | `AdaptiveQualityTests.testAClimbNeedsMoreRoomThanAnOpeningDoes`, `testAClimbThatFailsIsHeldOffForTenMinutesNotForGood`, `AutoQualityScenarioTests.testClimbsOnALineThatComesAndGoesMostlyHold` (shared) | unit | pass 2026-12-11 (climbs that didn't hold, forty simulated lines: 16 before, 6 after) |
| Paused, Auto's change waits behind the still and is made on the clock a few seconds after play; a pause from the viewer or the system is never undone by it, and another change asked for meanwhile takes its place (2026-12-11) | `AVEngineHandOverTests.testPausedTheChangeWaitsForPlayAndIsMadeOnTheClock`, `testAPictureAboutToMoveIsNotTakenForOneThatRanOut` (a second early just after play, 2026-12-18), `testAPauseDuringTheLineUpIsKept`, `testAChangeWaitingUnderAPauseCanBeGivenUp`, `testPausedInAPlayerThatStaysTheChangeWaitsToo`, `AdaptiveQualityTests.testPausedItLooksForRoomOnlyAfterACleanStretch`, `AutoQualityChoiceTests.testALinedUpStreamMakesWayForTheViewersChangeOnlyWhilePaused` (shared) | unit + scripted | pass 2026-12-11 (iPhone 17 and Apple TV sims) |
| Play after a pause of ten minutes or more reopens the stream playing (2026-12-11; it came back paused) | `AutoQualityChoiceTests.testPlayAfterALongPauseReopensPlaying` (shared) | unit | pass 2026-12-11 |
| "Can't keep up" waits while Auto is bringing a stream in, and is cleared by the new one (2026-12-11) | `AutoQualityChoiceTests` (shared) | unit | pass 2026-12-11 |
| The picture in front covers the player being lined up behind it (2026-12-11) | `AVEngineHandOverTests.testThePictureInFrontCoversTheOneBehind` (shared); the flash itself never reproduced in a simulator: `MANUAL.md`, "Auto quality on a changing line" step 1 | unit, manual | unit pass 2026-12-11; real iPhone not run |
| A step down's notice goes by where the change is really made, not over missed tries (33 s, 2026-12-12); a change made at once is announced at once | `BitrateNoticeTimingTests.testAChangePutOffIsAnnouncedBeforeWhereItIsMade`, `testAChangeMadeAtOnceIsAnnouncedAtOnce` (shared) | unit | pass 2026-12-12 (iPhone 17 sim) |
| A read-ahead the player threw away, and one wait reported twice, don't give the original up (demo server, 2026-12-11) | `AdaptiveQualityTests.testAReadAheadThrownAwayIsNotASlowLine`, `testAStallReportedTwiceIsOneStall` (shared) | unit | pass 2026-12-12 (iPhone 17 sim) |
| A title Auto opened is not given the 90 s a picked quality is before it may step down (2026-12-11) | `AdaptiveQualityTests.testAStreamAutoPickedIsNotGivenTheTimeAPickIs` (shared) | unit | pass 2026-12-12 (iPhone 17 sim) |
| An Auto move the server doesn't answer is asked for once more, then left: the picture plays on (was "This didn't play", 2026-12-12) | `AutoQualityChoiceTests.testAnAutoMoveTheServerDoesNotAnswerLeavesThePicturePlaying` (shared) | unit | pass 2026-12-12 (iPhone 17 sim) |
| A reload keeps the last frame until the new picture (7 s of black, 2026-12-11); a change missed is tried again where it can be met | `AVEngineHandOverTests.testAReloadHoldsTheLastFrameUntilTheNewPicture`, `testAChangeMissedIsTriedAgainFarEnoughAhead`, `testAStreamReadyLateIsChangedAheadOfThePicture` (shared) | unit | pass 2026-12-12 (iPhone 17 sim) |
| A step down that missed its place is left to fill rather than sent past the end of the old stream, and is changed inside what it has; climbs and plain files as before (11 s stop, 2026-12-24) | `AVEngineHandOverTests.testAStepDownIsNotSentPastTheEndOfTheOldStream`, `testAChangeIsMadeInsideWhatTheNewStreamHas`, `testAMissedClimbOrFileIsTriedAgainFurtherOnAsBefore`, `testAFetchIsWaitedForOnlyWhereItWillSoonBe`, `testTheMeasuredStepDownIsMadeWithNoLongStop` (shared) | unit | pass 2026-12-24 (iPhone 18 Pro sim) |
| In Picture in Picture a stream opened part-way in is told to play from the first (14 s more of a still picture, 2026-12-24) | `AVEngineHandOverTests.testInPictureInPictureAStreamHeldForItsPlaceIsToldToPlay` (shared) | unit | pass 2026-12-24 (iPhone 18 Pro sim) |
| In Picture in Picture a stream that opened at its place is not sought there again (17 s more of a still picture, one run in two, then one in five, 2026-12-24), whatever it says it has loaded; a seek or a pause made while it opens is kept, one that opened somewhere else is sought, and the first frame is said once | `AVEngineHandOverTests.testInPictureInPictureAStreamAtItsPlaceIsNotSoughtThereAgain`, `testInPictureInPictureASeekOrAPauseMadeWhileOpeningIsKept`, `testInPictureInPictureWhatIsSaidToBeLoadedBringsNoSeek`, `testInPictureInPictureAStreamThatOpensSomewhereElseIsSought`, `testAStreamIsSoughtToItsPlaceOnlyWhenItIsNotOpeningThere` (shared) | unit | pass 2026-12-24 (iPhone 17 and iPad Air sims) |
| A step down that missed its place is made with 1.25 s in hand, not left waiting for more while it has half the line (2.9 s stop, one run in eight, 2026-12-24) | `AVEngineHandOverTests.testAStepDownIsMadeWithWhatIsThereRatherThanWaitedFor` (shared) | unit | pass 2026-12-24 (iPhone 17 sim) |
| A step down's notice goes up three seconds before a hand-over's swap and stays until the new stream is on screen; cut over, up at once and held for the first frame; not announced until the new stream is lined up; the pill and Quality card stay on the quality playing until the swap; an Auto move to the rung already playing is dropped (2026-12-09) | `BitrateNoticeTimingTests` (the model's timing); on a real switch, `MANUAL.md`, "Auto quality on a changing line" step 1 | unit, manual | unit pass 2026-12-09 (iPhone 17 sim, Apple TV sim, Mac; full suite, no failures); a real throttled switch not run |
| Pause rules: reopen after a sleep, a 10-minute pause or an unanswered transcode; keep-alive inside Jellyfin's minute; early end vs missing tail | PauseRulesTests (shared) | unit | pass 2026-11-28 |
| Original download of a source that must be encoded keeps its size (`DownloadQualities.encodeOfOriginal`) | QAPortFixesTests (shared) | unit | pass 2026-11-28 |
| mpv end of file short of the length is a lost connection (`StreamEnd.stoppedShort`) | QAPortFixesTests (shared) | unit | pass 2026-11-28 |
| Server chapters become the player's list when streaming; one chapter is none (`PlayerModel.chapters(fromServer:)`) | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Subtitle names lose codec and "External"; a file mpv adds reopens nothing; "reopens the stream" said once, not on a download | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| A subtitle the server burnt in unasked (its default or remembered pick on a transcode) is ticked, and Off reopens without it | PlaybackSourceSubtitleTests (shared) | unit | pass 2026-11-29 |
| Text subtitles on Apple's player are drawn by the app: which are drawn (not picture, ASS, mpv, live, AirPlay), the stream asked for without them, no reopen, the server's file read from bytes | DrawnSubtitleTests (shared) | unit | pass 2026-11-29 |
| Quality card and Info share one set of words; a new wrapper with nothing re-encoded is "Original, rewrapped" | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Quality and download ladders offer nothing bigger than the file (a wide film keeps its width's rungs; the smallest always stays) | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| A sign-in the server ended says whose and where | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| `StreamPlan` / direct play decisions | StreamPlanTests (shared) | unit | pass |
| `StreamSeams`, `DownloadRepair` | StreamSeamsTests (shared) | unit | pass |
| A hole a server restart leaves in a download's sound is mended from either side, from one encode started a segment early; the finish and the sweep mend it once; one the older mending gave up on is looked at again | DownloadRepairServerTests, DownloadSidecarTests, StreamSeamsTests (shared) | unit | pass 2026-12-18 |
| A finished stream is read through: missing, repeated or cut-off stretches of picture, segments never saved, an end that stops short; one that can't be read is not called whole; what real encodes do at their joins and ends is not flagged | StreamSeamsTests, DownloadSidecarTests, DownloadRepairServerTests (shared) | unit | pass 2026-12-20 |
| A file shorter than the server said is fetched again though it opens, with the striped bar and why | DownloadFailureTests (shared) | unit | pass 2026-12-20 |
| A stretch there twice, where a drifting conversion was restarted, is cut out with no server, shorter or longer than a segment and over silence; the last sliver is left alone and flags nothing before it; the player re-anchors at one not cut yet; a fetched copy that would tear the picture from its neighbours is refused | StreamTrimTests (shared) | unit | pass |
| A stretch there twice in a film whose frames are stored in another order than they are shown (most films) is cut in the order they are decoded: nothing kept without what it is drawn from, every frame's time as it was, at most a few frames lost; a film sent on as it is is cut at its own key frame and is whole to the byte; a second telling that leans on the first, or a cut that would cost too many frames, is left byte for byte; a cut stopped part-way (written last file first) leaves a repeat the next look cuts, never a hole; nothing is written once the player has it; several repeats, short run times, sound alone and times that can't be are read | StreamTrimTests.testFramesStoredOutOfOrderAreCutInTheOrderTheyAreDecoded, testFramesStoredOutOfOrderAreSharedOutWhole, testAFilmSentOnAsItIsIsCutAtItsOwnKeyFrame, testASecondTellingThatLeansOnTheFirstIsLeftAlone, testACutThatWouldCostTooManyFramesIsNotMade, testACutStoppedPartWayLeavesNothingMissing, testNothingIsWrittenOnceThePlayerHasIt, testSeveralRepeatsAreEachCutOut, testShortRunTimesAreRead, testSoundAloneIsCutOut, testASegmentMadeHereKeepsEachFramesTime, testImpossibleTimesAreReadWithoutRunningOver (shared) | unit | pass 2026-12-21 |
| What build 28 cut wrongly (a frame taken from among those stored after it) is recognised and the title made again; its harmless cuts, the server's own files and this build's cuts are not | StreamTrimTests.testWhatBuild28CutWronglyIsFound, DownloadRepairServerTests.testADownloadBuild28CutWronglyIsMadeAgain (shared) | unit | pass 2026-12-21 |
| One break in a conversion that has drifted from its list does not have its good segments fetched one at a time (more than ten in a run are left alone); a stretch missing there has the title made again, once | DownloadRepairServerTests.testOneBreakInADriftedConversionHasItMadeAgainNotFetchedPieceByPiece, testOnlyAShortRunOutOfPlaceIsFetchedPieceByPiece (shared) | unit | pass 2026-12-21 |
| A download being made again gives way to the first copy whenever it can't run — server gone, paused, held for Wi-Fi, no room to start, app relaunched — and goes on afterwards from what it had fetched; put off five times with nothing more fetched that go is given up and its fault kept for another (see the 2026-12-23 row); Keep and Delete take what it had; a record built afresh still has the copy it replaces | DownloadRepairServerTests.testTheServerGoingTwiceCarriesOnFromWhatWasFetched, testANewCopyThatGetsNoFurtherIsGivenUp, testPausingBringsBackTheOldAndTheNewGoesOnAfter, testLosingWiFiBringsBackTheOldAndTheNewGoesOnAfter, testItIsNotMadeAgainWhileItWouldOnlyWaitItsTurn, testKeepingItAsItIsThrowsAwayTheNewCopyBegun, testDeletingTakesTheNewCopyBegun, testARecordBuiltAfreshStillHasTheCopyItReplaces (shared) | unit | pass 2026-12-21 |
| A film sent without re-encoding, cut at its own key frames where the server's list says otherwise, is not taken for damaged and no healthy part is replaced; a run of parts truly out of place is all put right | DownloadRepairServerTests.testACutMadeElsewhereWithNothingMissingIsLeftAlone, testARunOfSegmentsOutOfPlaceIsAllPutRight (shared) | unit | pass 2026-12-20 |
| After its bytes a download is checked and fixed under Downloading (striped bar, "Checking the download", "Fixing N parts", held 1.5 s to be seen); segments never saved are fetched from the index's addresses and ones out of their place (a stretch missing or twice over) fetched again and kept only where their name puts them; only a stretch no segment is named for, or damage in a package with no readable list of its parts, downloads it again by itself, once; a package that can't be read is kept; one that can't be acted on waits on the record for the sweep | DownloadRepairServerTests (shared) | unit | pass 2026-12-20 |
| Downloads under stress: server gone, flapping, refusing pieces, its encode killed; app killed, sent away, Pause/Resume ten times, cancelled; deleted, played, server gone and app killed while fixing; a season three at once with the server going; a plain file cut and killed; copies damaged as they land (cut, never saved, out of place) fixed piece by piece; a stretch named by nothing downloaded again once. Each ends on the device with nothing failed, waiting or being fixed, and the app reads the finished package afresh and calls it whole (`downloads.verdicts`) | PhoneDownloadStressTests (18 of 20) | UI | pass 2026-12-20 |
| Stopped short of fixing (server out of reach) a download shows "Fixing N parts — waiting for the server", is asked for again by itself, and its row goes only when it is whole; not reaching the server spends none of its tries | PhoneDownloadStressTests.testServerGoneWhileFixing, DownloadRepairServerTests.testAServerOutOfReachIsAskedAgainByItself, testAServerNotReachedIsNotATry, testAServerThatAnswersWithAnErrorHasItsTries | UI + unit | pass 2026-12-20 |
| A download made again keeps the first copy until the new one is in; stopped, failed or the server gone, the first copy is back and plays; deleting takes both | PhoneDownloadStressTests.testServerGoneWhileDownloadedAgainLeavesTheFirstCopy, DownloadRepairServerTests.testStoppingTheNewCopyBringsBackTheOld, testANewCopyThatFailsBringsBackTheOld, testTheServerGoingBringsBackTheOldAndItMayBeMadeAgain, testDeletingWhileItIsMadeAgainTakesBoth, DownloadStreamTests | UI + unit | pass 2026-12-20 |
| A converted download the player can't open at all plays from the server instead, says so, and is downloaded again by itself, once, when the player closes; with no server it says it will be; a second copy that won't open is not made a third time. The log has the error's codes | PhoneDownloadStressTests.testACopyThatWontOpenIsStreamedThenDownloadedAgain, testACopyThatWontOpenWithNoServerSaysSoAndIsMadeAgainLater, DownloadRepairServerTests.testADownloadThatWontOpenIsPutDownToBeMadeAgain, testASecondCopyThatWontOpenIsNotMadeAgain, testAPlainFileThatWontOpenIsLeftToItsOwnWay, testWhyItIsDownloadedAgainIsSaid, testAFailureIsLoggedWithTheCodesUnderIt | UI + unit | pass 2026-12-21 |
| An HDR download opened while the screen is recorded or mirrored is kept, not downloaded again; it plays from the server and says why, or with no server says to stop recording | DownloadRepairServerTests.testAnHDRDownloadTheScreenCantBeGivenIsKept, testARefusalForTheScreenIsToldFromABadCopy, testWhatIsSaidOfADownloadThatWontOpen; on a real phone, MANUAL "HDR downloads and screen recording" | unit + manual | unit pass 2026-12-21, manual not run |
| Nothing is fixed or made again while paused or on cellular with Wi-Fi only; parts from an encode made differently are turned down; killed mid-replacement the index is put right and a filled hole is no longer stepped over; another account's download doesn't stop the sweep | DownloadRepairServerTests (shared) | unit | pass 2026-12-20 |
| On Downloads (in More) when the server goes and comes back: still on Downloads, not More's list | PhoneDownloadStressTests.testServerGoneWhileFixing | UI | pass 2026-12-20 |
| A download that can't be fixed a part at a time (pretend fault) downloads again by itself and the second copy is checked in sight | PhoneDownloadQueueTests.testADownloadWithPartsMissingIsDownloadedAgainByItself | UI | pass 2026-12-20 |
| Streams handed over and not yet begun: not called stalled, not pinged; one that began and stopped still is | DownloadStreamTests (shared) | unit | pass 2026-12-20 |
| Transcodes past their limit go to the system on the way out, all but one made again for a fault; those with no segment yet, resumed ones and ones still being looked up included, go back to the queue on the way in | DownloadPumpTests, DownloadStreamTests (shared) | unit | pass 2026-12-20 |
| The background-time card goes when nothing is under way, and never says failed for the app's part; it names what is arriving and what comes next | DownloadContinuationTests (shared) | unit | pass 2026-12-20 |
| Their "Waiting its turn" note on the row | — | manual | MANUAL.md ("Time behind for stream downloads", step 6) |
| Time behind for stream downloads: asked for only with a stream arriving, one card, its count, refused, taken away, given back | DownloadContinuationTests (shared) | unit | pass 2026-12-18 (the system's half: MANUAL) |
| Original quality videos are all handed to the system on the way out | DownloadPumpTests.testHandOffHoldsBackNoOriginalQualityVideo (shared) | unit | pass 2026-12-18 |
| `SubtitleCues.parse/text` | SubtitleCuesTests (shared) | unit | pass |
| `TrackPreference` | TrackPreferenceTests (shared) | unit | pass |
| `ServerDiscovery.accepts` | ServerDiscoveryTests (shared) | unit | pass |
| `MusicPlayer`: queue, shuffle, repeat, Play Next/Later, end of queue, sleep timer, books (chapters, resume, speed), reports to the server | MusicPlayerQueueTests, MusicPlayerBookTests, MusicPlayerPlaybackTests (shared) | unit | pass (2026-11-14) |
| `StationEngine`, `Stations`: genre keys, mix points, ranker, deal, leanings, what the server is asked per seed, fallbacks | StationEngineTests, StationSessionTests, StationBuilderTests, MusicMixesTests (shared) | unit | pass |
| Stations: an album with no server mix is mixed from its first song; a station from downloads leaves out another account's songs | StationBuilderTests (shared) | unit | pass 2026-11-28 |
| Rediscover from downloads leaves out songs heard lately | MusicOfflineLibraryTests.testRediscoverHereIsStarredAndMostPlayedSongsNotHeardLately | unit | pass (fixed 2026-11-14: downloaded songs carry their last-played date) |
| `PlaylistStore`, smart playlist rules and store | PlaylistStoreTests, MusicSmartPlaylistTests (shared) | unit | pass |
| `OfflineMusic`, `OfflineMusicIndex` | MusicOfflineLibraryTests, MusicOfflineIndexTests (shared) | unit | pass |
| `DownloadManager`: queue and order, the pump, cancel vs swipe-away vs system stop, pause, retry waits and failures, stream packages, records on disk, delete, sizes and space | DownloadQueueTests, DownloadPumpTests, DownloadCancelTests, DownloadFailureTests, DownloadStreamTests, DownloadRecordTests, DownloadStoreTests, DownloadSizeTests (shared) | unit | pass |
| Downloading again: a quality chosen for an item waiting or arriving stops it and queues it once at the new rung (the old task's cancel doesn't bring it back); Stop Downloading takes it away | DownloadRedoTests (shared) | unit | pass 2026-12-05 |
| Downloading a season or series again: the episodes on their way start over at the rung, the rest are queued, downloaded ones stay; Stop stops only that set; the warning counts the episodes; menu sizes count what starts over | DownloadRedoTests, DownloadSizeTests (shared) | unit | pass 2026-12-05 |
| A switch of account, a sign-out or an expired sign-in keeps the queue, its order and every unfinished download as the leaving account's (a switch keeps what was fetched; a sign-out drops only the resume data and packages that ask with the old token); a copy being made again gives way to the one it replaces, which plays and is not called fetched again; a lookup answered after the account has gone starts nothing; the owner's downloads carry on by themselves when it is back; another account sees them waiting with why, starts one afresh under its own token (the stored address and resume data are not replayed, Retry included) or removes it | DownloadAccountChangeTests (shared) | unit | pass 2026-12-23 |
| One download, two accounts: each account's place in it is its own (`watchedBy`, the shelf), shown only to it, sent to the server only under its own token, kept when the other is signed in, owed under its own name when the download is deleted; the server's word is taken only for the account whose state the record holds | DownloadAccountChangeTests (shared) | unit | pass 2026-12-23 |
| What goes beside a finished download (subtitles, soundtrack list, skip markers, description) is fetched before the finish is let go, and caught up when the app comes forward or the server answers again: one that finished out of reach is made whole; a line that gives out or a 5xx counts for nothing however often (the pass stops and waits, a minute doubling to an hour; a download the server was in trouble over waits a quarter-hour doubling to a day); only the server's list, its "none" or "no such item" ends it, and is not asked again; a download whole already is passed over, two passes ask once; asked as the signed-in account, only of the server it came from, and an item hidden from another account is left for the one that downloaded it | DownloadSidecarCatchUpTests (shared) | unit | pass 2026-12-23 (iPhone simulator) |
| Wi-Fi only turned on with transfers running (in Settings or synced): a file and a stream that may use cellular are stopped keeping what they fetched and put back uncounted, at once on Wi-Fi, saying "Waiting for Wi-Fi" off it and losing the words when it is back; a file already kept off cellular is left running; the setting already on stops nothing; resume data is rewritten to keep off cellular (or to allow it again) with its address, sign-in and place kept, left alone when it already says so, and called unreadable when it can't be read | DownloadWiFiOnlyTests (shared) | unit | pass 2026-12-23 |
| A conversion cancelled, paused, deleted or stopped for its account leaving tells the server to stop converting, for its own play session and device, under the sign-in it was made with; a failure the app retries by itself and a cancel from outside do not; nor a plain file, a stream with no session of its own, or another server's download | DownloadStopEncodeTests (shared) | unit | pass 2026-12-23 |
| A new copy of a download that never landed is not put down as fetched: one that fails (the disk filled, the server put it off five times, what landed read through worse than the copy it was to replace) leaves the fault on the record and is begun again by a later sweep once there is room for both copies, three goes at most, then the copy there is is kept; one stopped by hand is kept at once; a new copy is taken only if it reads through no worse than the old | DownloadRepairResilienceTests.testANewCopyThatRunsOutOfRoomKeepsItsFaultAndIsBegunAgainWhenThereIsRoom, testAfterAFewGoesThatCameToNothingItIsKeptAsItIs, testARecordKeepsItsGoesAndThatItIsKeptAcrossALaunch, testANewCopyIsOnlyTakenIfItReadsThroughNoWorseThanTheOld, testAWorseNewCopyDoesNotTakeTheOldOnesPlace, testANewCopyNoWorseTakesTheOldOnesPlace; DownloadRepairServerTests.testStoppingTheNewCopyBringsBackTheOld, testANewCopyThatFailsBringsBackTheOld, testANewCopyThatGetsNoFurtherIsGivenUp (shared) | unit | pass 2026-12-23 |
| What a download's mending can do with no server is done offline, paused and held for Wi-Fi: a stretch there twice is cut out and an index left apart from its file by a look cut off is put right; parts only the server has wait for it without using a try or reading the package through again, and are fetched when it answers; nothing is asked with no room on the device (by the downloads' own measure of free space) | DownloadRepairResilienceTests.testAStretchThereTwiceIsCutOutOffline, testTheSweepCutsItOutOfflinePausedAndHeldForWiFi, testPartsOnlyTheServerHasWaitForItOfflineAndAreFetchedWhenItIsBack, testTheIndexIsPutRightOfflineAfterBeingKilledMidWay, testALookThatNeverEndedIsGoneBackToOffline, testNothingIsAskedForWithNoRoomToPutItAndItIsNotATry (shared) | unit | pass 2026-12-23 |
| A download loaded in the music player (playing, or made ready to play next) is not rewritten by the mending or swapped for a new copy until it is let go | DownloadRepairResilienceTests.testADownloadTheMusicPlayerHasLoadedIsNotRewrittenOrMadeAgain; MusicPlayerPlaybackTests.testTheDownloadedCopyLoadedIsSaidToBeOpenUntilItIsLetGo (shared) | unit | pass 2026-12-23 (the repair test names the song as loaded through a test seam; MANUAL for a real song) |
| A download waiting on the server has one asker however often it is looked at; a sweep does not cut its wait short; a look stops asking at the first part not reached, and a sweep at the first download, going back to the rest when the server answers; a sweep asked for while one runs is run after it | DownloadRepairResilienceTests.testOneAskerForADownloadHoweverOftenItIsLookedAt, testASweepLeavesADownloadToItsWait, testALookStopsAskingAtTheFirstPartNotReached, testASweepStopsAskingAtTheFirstDownloadNotReachedAndGoesOnWhenItIs, testASweepAskedForWhileOneIsRunningIsRunAfterIt (shared) | unit | pass 2026-12-23 |
| Parts fetched from the server's old address are asked for at its present one when the download is the signed-in account's; an address not known to be this server's is not asked, is logged, and uses up no tries | DownloadRepairResilienceTests.testAnAddressIsAskedForWhereTheServerIsNow, testPartsFetchedFromTheServersOldAddressAreAskedForAtItsNewOne, testAnAddressThatIsNotKnownToBeThisServersUsesUpNoTries (shared) | unit | pass 2026-12-23 |
| A package that has stopped two looks while being read is not read a third time; more than 60 parts wanting are not asked for one at a time (made again where it shows, kept where it is how the title is); a hole beside a segment put right is mended in the same look; deleting a download forgets what was read of its joins; joins at wild times are logged without stopping the app | DownloadRepairResilienceTests.testAPackageThatHasStoppedTwoLooksIsNotReadAThirdTime, testOneLookCutOffIsTriedAgainAndAnEndedLookLeavesNoMark, testTooManyPartsMissingHasItMadeAgainRatherThanAskedForOneByOne, testATitleWithNoSoundForMinutesIsKeptAndNothingAsked, testAHoleBesideASegmentPutRightIsMendedInTheSameLook, testDeletingADownloadForgetsWhatWasReadOfItsJoins, testJoinsAtWildTimesAreSaidWithoutStoppingTheApp (shared) | unit | pass 2026-12-23 |
| A lookup the server couldn't answer (unwell, timed out, not reached) is asked again by itself with a transfer's waits and its five goes, and starts when it answers; the server's no (400, 403, 404) is a failure at once | DownloadLookupTests (shared) | unit | pass 2026-12-23 |
| Retry asks the server afresh after a refusal, after the automatic goes are used up, and when nothing fetched would be lost; with part of a file kept and no refusal it carries on from its address; the mark is kept across launches | DownloadLookupTests, DownloadFailureTests.testARefusalOrGoesUsedUpMarksTheAddressToBeAskedAfresh (shared) | unit | pass 2026-12-23 |
| A file is whole by the size the server stated with it, not the estimate: whole and unopenable is the server's damaged file (or kept for mpv), and an estimate that happens to match a cut-off file does not pass it | DownloadFailureTests (shared) | unit | pass 2026-12-23 |
| An add (one title, or a season as one write) is on disk before it returns, queue and items both | DownloadQueueTests.testAnAddIsOnDiskBeforeItReturns (shared) | unit | pass 2026-12-23 |
| On a real cellular line: Wi-Fi only stopping a running file and stream, the system's batch after a synced change, resume data kept off cellular on iOS; the server's encode stopping on cancel/pause/delete; a lookup across a server restart; Retry after a changed source | MANUAL (Transfers, 2026-12-23) | manual | not run |
| A second account signed in in the first one's place finds the first's downloads waiting on Downloads, each saying whose it is, with Start and Remove; Remove takes one, Start fetches one for the second account, and the rest carry on by themselves when the first account is back | PhoneDownloadQueueTests.testAnotherAccountsDownloadsWaitWithANoteAndCarryOnWhenItIsBack | UI | pass 2026-12-23 (iPhone 17) |
| A season's submenu on the show page while it downloads: Stop Downloading first, the warning, the qualities; a quality starts the episodes over (toast), Stop takes all four away | PhoneDownloadQueueTests.testSeasonMenuWhileDownloadingOffersStopAndStartingOver | UI | pass 2026-12-05 |
| A song on its way: Stop Downloading in its menu takes it away and Download is offered again | PhoneOnDeviceMusicTests.testSongMenuStopsADownloadOnItsWay | UI | pass 2026-12-05 |
| Download menu of a film still downloading: warning over the qualities, red Stop Downloading; a quality starts it over (one transfer), Stop takes it away | PhoneDownloadQueueTests.testDownloadMenuWhileDownloadingOffersStopAndStartingOver | UI | pass 2026-12-05 |
| Download menu held open while the film comes down takes the first tap, and closes when a quality or Stop is chosen; the open menu is built again only when a download joins the queue, starts, stops or finishes, never for its progress | PhoneDownloadQueueTests.testDownloadMenuHeldOpenWhileDownloadingTakesTheFirstTap; DownloadSizeTests.testAnOpenMenuIsNotBuiltAgainAsProgressIsSaved, testAnOpenMenuIsNotBuiltAgainByATransfersReports, testAnOpenMenuIsBuiltAgainWhenTheDownloadStartsAndFinishes, testAnOpenMenuIsBuiltAgainWhenTheDownloadJoinsTheQueue (shared) | UI, unit | pass 2026-12-21 (six runs) |
| Thrown-away packages leave their address at once and are emptied off the main thread; a late "finished" from a stream started over at another quality is thrown away, not resumed from; iOS cancelling a stream that brings nothing waits 2/10/30/60 s, never counted | DownloadStreamTests (shared) | unit | pass 2026-12-06 |
| Stream downloads report on a serial queue of their own, not the main one; a finish and its completion delivered there still end complete, and progress from there reaches the row | DownloadStreamTests (shared) | unit | pass 2026-12-06 |
| A transcode started over at another quality, then home and back: Pause/Resume answer at once and the row is the new quality | PhoneDownloadQueueTests.testStreamStartedOverThenHomeAndBackStillAnswers | UI | pass 2026-12-06 (17) |
| The same in Low Power Mode, back through the download Live Activity, on a real phone | — | manual | MANUAL.md, background downloads 6–7 |
| `needsMPV` survives a relaunch | DownloadRecordTests.testNeedsMPVSurvivesARelaunch | unit | pass (fixed 2026-11-14) |
| `delete()` leaves no folder behind | six tests, by `assertFolderGone` | unit | pass (fixed 2026-11-14: the folder is removed on the meta.json queue) |
| `transfersToFinish` counts an item whose lookup is in flight, once, and not one called off meanwhile | DownloadPumpTests.testOneAtATimeInQueueOrder, testOneCalledOffWhileBeingLookedUpIsNotCounted, testOnePutBackByAChangeOfAccountWhileBeingLookedUpIsCountedOnce | unit | pass 2026-12-23 (iPhone) |
| Junk at a `.movpkg` address is not a download; a package gone at finish does not raise | DownloadStreamTests | unit | pass (fixed 2026-11-14: the package is looked at before AVFoundation is asked) |
| `OfflineProgress.sync`, `refreshFromServer`, a sitting | DownloadProgressSyncTests (shared) | unit | pass (two syncs at once fixed 2026-11-14: the second waits for the first) |
| `DownloadGroups`, `DownloadSubtitles`, `DownloadAudioList`, `DownloadSegments`, `DownloadItemInfo`, `DownloadSizes`, repair notes | DownloadGroupsTests, DownloadSidecarTests, DownloadSizeTests (shared) | unit | pass |
| Repair gives up on a segment the server sends back no better, and after 3 tries; notes from older builds count as used up (no encode per launch) | DownloadSidecarTests (shared) | unit | not run (added 2026-12-13) |
| `DownloadManager` on real background sessions (`start`, `reconcile`, stall verdict, `judgeIdle`, `restartDemotedTransfers`) | — | manual | needs real background sessions and the clock (MANUAL.md) |
| `OrientationLock` | — | manual | needs the hinge and real rotation (MANUAL.md) |
| `ImageLoader`: widths, outcomes, coalescing, memory (given back when the system runs short) and disk filing | ImageLoaderTests (shared) | unit | pass; the ten-minute 404 memory has no clock seam |
| `BlurHash.image` (flat colours exact, size, a full hash, malformed hashes), `Artwork.hash` filed under the same tag | CoreBlurHashTests (shared) | unit | new, not yet run |
| `LibraryIndex`: sync, paging, search ranking, grids, favourites, per-account, wipe | LibraryIndexMergeTests, LibraryIndexTests (shared) | unit | pass; reading back after a relaunch is manual |
| `StreamResolver`, `StreamDiagnosis` | StreamResolverTests, TransportStreamTests, StreamDiagnosisTests (shared) | unit | pass |
| `IPTVSource`, `LiveTVStore` | IPTVSourceTests, LiveTVStoreTests (shared) | unit | pass |
| `IPTVSource.channelName`: a guide's names read past the channel number (Tunarr's "1 Family Guy Channel") | IPTVChannelNameTests (shared) | unit | pass 2026-11-28 |
| `Holidays`, `ArtworkProbe`, `NowPlaying` card | HolidaysTests, ArtworkProbeTests, NowPlayingTests (shared) | unit | pass |
| `FollowFeed`, Follow and Now Playing widget data, widget buttons | FollowSnapshotTests, FollowFeedTests, NowPlayingSnapshotTests, WidgetButtonTests (shared, iOS) | unit | pass; the drawing is manual |
| App Intents: entities, queries, and every intent up to where a stream would start | MediaItemEntityTests, MediaItemQueryTests, LibraryIntentsTests, PlayerIntentsIdleTests, MusicIntentsTests (shared) | unit | pass |
| Siri phrases, spoken replies, intents that start playback, Spotlight | — | manual | no headless driver for Siri/Shortcuts on the simulator |
| Jellyfin models: permissive decoding, `ItemsResponse` totals, episode labels, a guide programme's episode line and airtime, progress fraction, kinds (audio, not-video, folder-like, opens as container), artist line, picture subtitles, a track's menu label, a source's tracks, chapters and segments, lyrics, people, a song's slot in a playlist, track order, albums from songs; `HomeSection` names, case and fallback | CoreModelsTests, CoreHomeSectionTests (shared) | unit | new, not yet run |
| `PlayerChromeState`: when the controls hide (paused, loading, VoiceOver, an error, a card, the panel, a scrub, hold, toggle), one card or the panel at a time, a new stream starts clean, a run of skips, the double-tap ripple; `PlayerTab` names and symbols | PlayChromeStateTests (shared) | unit | new, not yet run |
| A foldable's player chrome keeps the frame it had with the status bar up, while the bar is hidden and for half a second after it is asked back (`PlayerScreen.HeldFrame.insets`); dropped on a turn or another screen; the hold outlasts the controls' fade, which is also the status bar's (`PlayerMetrics.chromeFade`) | PhonePlayerHeldFrameTests | unit | pass (17, 2026-11-27); seen on the Duo's inner screen by hand: MANUAL, The real iPhone Duo |
| The status bar fades in and out with the player's controls instead of cutting (a Duo's clock column on either screen) | — | manual | MANUAL.md (The real iPhone Duo: Status bar fades with the controls) |
| Engine values and wording: `EngineTrack.label`, resolutions, `AVEngine.isRecoverableStreamFailure` (wrapped errors too), `EnginePolicy.videoDecodesInHardware/fileContainer`, `AdaptiveQuality.powerRung`, Mbps, frame-rate, speed and audio-offset names, the player's and Up Next's titles, "forced only" subtitles, SyncPlay id and ticks | PlayEngineValuesTests (shared) | unit | new, not yet run |
| Audio sync walkthrough on the first open of Measure Apple TV sync (moved from the Apple TV, 2026-12-13): five cards, each its own animation, warning last with no Skip, then the measuring page; not on the second open or after a relaunch | PhoneSyncIntroTests.testTheFirstOpenWalksTheCardsThenTheMeasurePageAndNeverAgain | UI | pass (2026-12-13) |
| Walkthrough: Back a card, none on the first; leaving early keeps it due; Skip to the warning, not past it; How it works on the measuring page shows it again | PhoneSyncIntroTests.testBackGoesACardAndLeavingEarlyKeepsItDue, testSkipGoesToTheWarningNotPastIt, testHowItWorksShowsTheCardsAgain | UI | pass (2026-12-13) |
| Walkthrough plan and animations: cards and order, warning last, Skip target, seen once per device and never synced; one rate's beats, the lag, the Sync tab value | AudioSyncIntroTests, IntroAnimationTests (shared) | unit | pass (2026-12-13) |
| Measure Apple TV sync, the sums: median and weighted median, pairing flashes with beeps (reach, nearest, once each), band averaging and the rolling-shutter slope, the advice and the Sync tab's number; `SyncBeepDetector` and `SyncFlashDetector` on made-up microphone and camera signals (onset, sample rates, two beats, silence, a click, warm-up, a partly-lit frame, a light left on, a faint flicker) | PlaySyncMeasurementTests, PlaySyncDetectorTests (shared) | unit | pass (2026-12-13); the camera page itself is manual |
| Measure Apple TV sync, the code in force (Measure every rate taken out 2026-12-13): beats filed under the code on screen when they happened, a new code cutting at the old one's last sighting, a moved delay timing the rate again, done at five beats of the clip playing now, three beats on stopping; the 450 ms pairing reach | PlaySyncTallyTests, PlaySyncMeasurementTests (shared) | unit | pass (2026-12-13) |
| The Measure page: one clip's single number (no list of rates: Measure every rate taken out 2026-12-13), a code typed in after beats with none; no distance to set (measured at the seat) | PhoneSyncMeasureTests (scripted timings via `-AquariumSyncMeasureScript`) | UI | pass (2026-12-13); the camera itself is manual |
| The Measure page says to turn Match Frame Rate on and motion clarity off before measuring, and drops it once there is a result; the page goes to the answer when it comes (2026-12-16) | PhoneSyncMeasureTests.testThePageSaysWhatToSetBeforeMeasuring, testACodeTypedInFinishesATimingWithoutOne | UI | pass (17, 2026-12-16) |
| The exposure check on video-range and full-range luma; a calibrated model's correction in place of the reported microphone lag; the calibration rig's buzzer read as together with its light (2026-12-16) | PlaySyncExposureTests, PlaySyncCalibrationTests, PlaySyncDetectorTests (shared) | unit | pass (2026-12-16); no iPhone calibrated yet, `Tools/SyncRig/README.md` |
| `TrickplayStore`: a thumbnail is its cell cut from its sheet, the next sheet asked for ahead, clamped to the last thumbnail, each sheet fetched once, no description or no spacing is no thumbnail, a new title forgets the old sheets | PlayTrickplayStoreTests (shared) | unit | new, not yet run |
| Nothing asked of the server is kept by the system's network cache (2026-12-23; it held the sign-in password and tokens): the client's sessions and the one for single requests have no cache, the shared cache has no room, the file older versions wrote is deleted at launch and nothing else in its folder, the pictures' cache has a folder of its own | NetworkPrivacyTests (shared) | unit | pass 2026-12-23 |
| Numbers from outside never stop the app (2026-12-23): a guide's episode numbers past 100,000 or below 0 are not read; a SharePlay spot that is not a number, negative or past 30 days is dropped; `Format.clock` and `Format.whole` on 1e30, infinity and not-a-number; a trickplay sheet 0, negative or over 100 tiles a side, or a thumbnail over 8,192 pixels, is no thumbnail and no sheet is asked for; a box longer than any file ends the reading; a fragment at the end of time and a fault of any length can be read and described | OutsideNumbersTests, XMLTVEpisodeNumberTests.testNumbersNoEpisodeHasAreNotRead, SharePlayProgressTests.testASpotThatIsNoSpotIsDropped, PlayTrickplayStoreTests (three), StreamSeamsTests (three; all shared) | unit | pass 2026-12-23 |
| After a signed-in run against the QA server (PhoneSmokeTests, PhoneHomeTests, 2026-12-23) the simulator's container has no system cache file, and the pictures' cache holds pictures only: no token, password or sign-in answer | checked by hand in the container, not a test | manual | pass 2026-12-23 (17) |
| On a real phone: no cache file after updating and signing in, pictures fetched again once | — | manual | MANUAL.md (Network cache, 2026-12-23) |
| `ChannelSchedule`: on now and what comes after, in airtime order, asked for this channel's window; no channel or a blank guide is nothing on | PlayChannelScheduleTests (shared) | unit | new, not yet run |
| `QuickActions`: the Home Screen menu leads with Continue Watching's first title (an episode by its show, a film by its title), else Next Up, then Search; only Search with nothing to carry on; each entry's `aquarium://` link, ids escaped | PhoneQuickActionsTests | unit | new, not yet run; the press itself is manual |
| `AppIconChoice`: ids unique, the original first, every alternate built into Info.plist, every tile's preview in the asset catalog, one icon per holiday, the In Season shelf first and only in season, soonest-ending first | PhoneAppIconChoiceTests | unit | new, not yet run |
| `LetterIndex`: the strip # to Z, the sort key (a song by its title), where a name falls against a letter (accents, digits), the first name at or after a letter | PhoneLetterIndexTests | unit | new, not yet run |

## Requests through Seerr (PhoneRequestsTests, SeerrClientTests, SeerrModelsTests)

Against the stand-in Seerr server (`Tools/seerr-mock.py`, see TESTING.md), not
a real one: MANUAL.md has the real-server check. Run 2026-11-16, branch
`claude/seerr-requests`: all four phones pass (the two layout tests everywhere,
the other four on the standard phone).

| Function | Test | Kind | Status |
|---|---|---|---|
| `SeerrClient` sign-in: Quick Connect with no password, the password fallback, another user's or another server's session refused | SeerrClientTests | unit | pass |
| `SeerrClient` address probe: https first, http flagged, never http after a bad certificate, not-Seerr and Plex refused | SeerrClientTests | unit | pass |
| Seerr session kept only in the keychain slot; cookie sent to Seerr only; pictures through Seerr; CSRF token echoed | SeerrClientTests | unit | pass |
| Seerr's own accounts: email and password sign-in, wrong password, never renewed through Jellyfin, password not kept | SeerrClientTests | unit | pass 2026-12-12 |
| Connecting with a Seerr account in Settings (wrong password, then right) | PhoneRequestsTests | UI | pass 2026-12-12 |
| What the server lets the account convert (`TranscodeRights`): Auto and converted downloads withheld, notes, help link | TranscodeRightsTests (shared) | unit | pass 2026-12-12 |
| Seerr session run out: one quiet renewal and a retry; a real refusal not mistaken for it; "reconnect" when renewal fails | SeerrClientTests | unit | pass |
| Request bodies, my requests, cancel, browse rows, disconnect, Jellyfin sign-out takes the Seerr session | SeerrClientTests | unit | pass |
| `SeerrStanding`, `requestableSeasons`, permissions, quota and refusal wording, `BaseItem.tmdbId` | SeerrModelsTests | unit | pass |
| A search with no matches offers the title, above the keyboard; its page requests it; each search reads Cache Images again | PhoneRequestsTests.testASearchWithNoMatchesEndsInARequest | UI, all phones | changed 2026-11-16 |
| Search with Seerr slower than the library: blank cards hold Seerr's row and "No matches" waits until it answers; a failed Seerr search ends the wait | PhoneRequestsTests.testSeerrsRowHoldsBlankCardsUntilItAnswers; SeerrModelsTests.testSearchWaitsOnSeerrOnlyForATermItSent | UI (standard phone) + unit | new 2026-12-12 |
| Requests in More: your requests as one carousel of named cards with their standing, Trending under it then the other rows, a card opens its page | PhoneRequestsTests.testRequestsSectionShowsWhatWasAskedAndThingsToAskFor | UI, all phones | changed 2026-11-16 |
| Seerr's Cache Images off: the Requests page and Settings say why there are no posters | PhoneRequestsTests.testPostersOffIsExplained | UI | new 2026-11-16 |
| Cache Images turned on: posters refused before are asked for again (not left blank for ten minutes) | SeerrClientTests.testPostersOffFollowsCacheImages | unit | new 2026-11-16 |
| The Seerr page (renamed from Requests): each browse row stands as a placeholder until it lands, asked for beside the requests; the foot credits Seerr and TMDB | PhoneRequestsTests.testRowsShowTheyAreLoadingAndThePageCreditsSeerrAndTMDB | UI | new 2026-11-16 |
| Cancel a pending request from its page | PhoneRequestsTests.testARequestCanBeCancelled | UI | pass |
| A film's, a show's and an episode's page end in "Like This, Not in Your Library" from Seerr (an episode asks about its show); a card opens its request page | PhoneRequestsTests.testTitlePagesOfferLikeThisFromSeerr | UI | new 2026-11-16 |
| Like This: Seerr's recommendations, else its similar titles; a season or an episode is asked about as its show | SeerrClientTests.testLikeThisIsRecommendationsElseSimilarWithKinds, testLikeThisSubjectIsTheShowForSeasonsAndEpisodes | unit | new 2026-11-16 |
| A show's page says seasons are missing; tick some, request them | PhoneRequestsTests.testAShowsMissingSeasonsCanBeAskedFor | UI | pass |
| A dead Seerr session is renewed without the user | PhoneRequestsTests.testAnExpiredSessionRenewsItselfQuietly | UI | pass |
| Settings: connect by address (http warning, no password typed), then disconnect | PhoneRequestsTests.testConnectingAndDisconnectingInSettings | UI | pass |
| Collection page's "Missing From This Collection" | — | manual | the QA library has no collection with a TMDB id |
| Password fallback form, 4K switch, quota line, declined and failed standings on screen | SeerrClientTests / SeerrModelsTests for the logic | unit only | pass |

## Sign-in and accounts (PhoneSignInTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Launch splash plays over the first window, then goes on its own to the app | PhoneLaunchSplashTests.testSplashPlaysThenRevealsTheApp | UI | pass |
| A tap ends the splash early | PhoneLaunchSplashTests.testTapEndsTheSplashEarly | UI | pass |
| Opened signed in, the splash isn't cut short by Home coming up under it | PhoneLaunchSplashTests.testHomeComingUpUnderItDoesNotCutItShort | UI | pass |
| No splash in a launch that didn't ask (test mode) | PhoneLaunchSplashTests.testNoSplashUnlessAsked | UI | pass |
| How the splash moves, and whether its start is smooth on a real device; the new icon after a change; Reduce Motion | — | manual | MANUAL.md (Launch splash) |
| Connect to a server, banner (name, security) | testPasswordSignInReachesHome | UI | skip |
| Password sign-in | testPasswordSignInReachesHome | UI | skip |
| Sign-in shows the one-word wordmark (bubble for the dot on the i), read as "Aquarium" | testSignInShowsTheWordmark | UI | pass 2026-11-26 |
| Wrong password | testWrongPasswordSaysSo | UI | skip |
| Disabled account (fx-disabled) | testDisabledAccountIsRefused | UI | skip |
| Public users, passwordless user (fx-guest, fx-public) | testPublicUsersAreListedAndAPasswordlessOneSignsIn | UI | pass (17) |
| Limited libraries (fx-limited) | testLimitedAccountSeesOnlyItsLibraries | UI | pass (17) |
| Parental rating (fx-kid) | testKidAccountHidesRatedTitles, PhoneDetailTests.testBlockedTitleForTheKidAccountShowsAnError | UI | pass (17) |
| Quick Connect sign-in | testQuickConnectSignsInOnceApproved | UI | pass (17) |
| Quick Connect ↔ password switch | testQuickConnectAndBackToPassword | UI | pass (17) |
| Unreachable server | testUnreachableServerSaysSo | UI | pass (17) |
| Use a different server | testDifferentServerGoesBackToTheAddress | UI | pass (17) |
| Name kept after a different server | testUsernameClearedAfterDifferentServer | UI | pass (17) (R-Duo-user) |
| Sign out | testSignOutReturnsToTheSignInScreen | UI | pass (17) |
| Sign-out question names the account | testSignOutQuestionNamesTheAccount | UI | skip (17): the popover's text was not in the accessibility tree on the last runs; the wording names the account in code (R-TV30) |
| Add account, switch account | testAddSecondAccountAndSwitchBack | UI | skip |
| Form clear of the keyboard (all sizes) | testSignInFieldsClearOfTheKeyboard | UI, layout | pass (17, SE, Pro Max, Duo) (R-SE-signin) |
| Form fits (all sizes) | testSignInScreenFitsTheScreen | UI, layout | pass (17, SE, Pro Max, Duo) |
| Server discovery on the LAN | — | manual | AutoDiscovery is off on the QA server (FIXTURES.md) |
| Revoked account row | — | none | needs a token revoked under a saved account; open on main (R-W-revoked) |

## Home (PhoneHomeTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Rows: My Media, Continue Watching, On Now, Next Up, Latest per library | testHomeShowsTheBaselineRows | UI, layout | pass (17, SE, Pro Max, Duo) |
| Bar (Search, Refresh) and hero fit | testHomeBarAndHeroFitTheScreen | UI, layout | pass (17, SE, Pro Max, Duo) |
| Floating bar: the hero runs up under it, the wordmark and buttons sit below the clock (the dead touch strip on the Duo) and above the hero's Play | PhoneHeroBarTests.testHomeHeroRunsUpUnderTheBar | UI, layout | pass (17, SE, Pro Max, Duo) |
| Floating bar stays put and tappable while Home scrolls | PhoneHeroBarTests.testHomeBarStaysWhileThePageScrolls | UI | pass (17) |
| How the floating bar looks: bare on the artwork, the wordmark's fade, the glass discs, the clock over the page; the blur under Search's and Live TV's bars | — | manual | MANUAL.md (The floating top bar) |
| Hero Details, hero paging | testHeroDetailsOpensTheTitle, testHeroSwipesToTheNextPage | UI | pass (17) |
| A picture on screen is kept when the same picture is asked for at another width, and nothing is dropped or fetched behind another app (the hero came back from the background as blurs, 2026-11-30); the trip itself: MANUAL | ImageLoaderTests (Shared) | unit | pass |
| Refresh | testRefreshKeepsHome | UI | pass (17) |
| Continue Watching card → title with progress | testContinueWatchingCardOpensTheTitle | UI | pass (17) |
| See all → library; library tile; On Now → Live TV | testSeeAllOpensTheLibrary, testLibraryTileOpensTheLibrary, testOnNowRowOpensLiveTV | UI | pass (17) |
| Episode card names the show once | testContinueWatchingEpisodeCardNamesTheShowOnce | UI | pass (17, SE, Pro Max, Duo) (R-PM29) |
| Search and back, no empty bar | testSearchFromHomeAndBackLeavesNoEmptyBar | UI | pass (17) (R-b7ce99a) |
| Hero Play | PhoneContextMenuTests / PhonePlayerTests (play paths) | UI | indirect |
| Saved Home drawn offline at launch | — | manual | needs the server cut mid-run (MANUAL.md) |

## Libraries, Favorites, Collections, Search, Photos (PhoneLibraryTests, PhoneFavoritesAndCollectionsTests, PhoneSearchTests; file PhoneBrowseTests.swift)

| Function | Test | Kind | Status |
|---|---|---|---|
| Search's bar: back button and field in glass, no blur, the page fading under it (option A, 2026-12-13); the first line stays sharp; scrolled results fade into the page colour with nothing showing through blurred (the system's soft edge blurred: the check failed on it) | testTheFirstLineUnderTheBarIsSharp, testEverySearchFieldIsTheSameField | UI | pass 2026-12-13 |
| A film library's search field on a phone (pinned, narrows by name, Cancel restores the grid) | testFilmsLibrarySearchNarrowsByName | UI | new 2026-12-13 |
| One search field everywhere: Search, Music, Audiobooks and a film library draw the same glass field, in view | testEverySearchFieldIsTheSameField | UI | new 2026-12-13 |
| Libraries list | testLibrariesListShowsEveryFixtureLibrary | UI, layout | pass (17, SE, Pro Max, Duo) |
| Library grid | testFilmsGridListsFixtures | UI, layout | pass (17, SE, Pro Max, Duo) |
| Sort (every option) | testEverySortOptionLoads, testSortByNameThenByDateAdded | UI | pass (17) |
| Unwatched and Favorites filters | testUnwatchedAndFavouritesFilters | UI | pass (17) |
| Genre filter | testGenreFilter | UI | pass (17) |
| Paging to the end | testGridPagesToTheEnd | UI | pass (17) (R-dbd3662a) |
| A–Z strip | testLetterIndexJumps | UI, layout | pass (17, SE, Pro Max, Duo) |
| Shows library lists series | testShowsLibraryListsSeriesNotEpisodes | UI | pass (17) |
| Photo album opens | testPhotoAlbumOpensItsContents | UI | pass (17) (R-PM4) |
| Home video in Photos plays | testHomeClipInPhotosLibraryPlays | UI | pass (17) |
| Favorites page and kinds | testFavoritesListsTheBaselineAndFiltersByKind | UI | pass (17) |
| Favourite from a title reaches Favorites | testFavouriteFromTitleAppearsInFavorites | UI | pass (17) (R-2c20fe6) |
| Collections | testCollectionsListAndOpen | UI | pass (17) (R-56a1825) |
| Search: films, shows, music, unicode, empty, recents, clear | PhoneSearchTests (testSearchFindsTheFXLongTitles on all four; the rest on 17) | UI, layout | pass |
| Search replaces the old term | testTypingAfterReturningReplacesTheOldTerm | UI | pass (17) (R-PM35) |
| Search finds collections | testSearchFindsTheCollection | UI | pass (17) (R-PM34) |
| Photo viewer (full-screen photo) | — | none | the app has no photo viewer on iPhone (nonVideoTypes are filtered) |

## Title pages, context menus, Next Up (PhoneDetailTests, PhoneContextMenuTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Floating bar: the artwork runs up under it, Back clears the clock, no title comes into the bar once scrolled, Back leaves | PhoneHeroBarTests.testTitleArtworkRunsUpUnderTheBarAndBackStaysOnScroll | UI, layout | pass (17, SE, Pro Max, Duo) |
| Film page facts and actions fit | testFilmPageShowsItsFacts | UI, layout | pass (17, SE, Pro Max, Duo) |
| Action row one line | testActionRowIsOneLine | UI, layout | pass (17, SE, Pro Max, Duo) (R-2c20fe6-row) |
| Favourite, Mark watched (server) | testFavouriteButtonReachesTheServer, testMarkWatchedFromTheMoreMenu | UI | pass (17) |
| More menu anchored to its button | testMoreMenuOpensBesideItsButton | UI, layout | pass (17, SE, Pro Max, Duo) (R-5c15003) |
| Play at a set quality | testPlayAtASetQualityMenu | UI | pass (17) |
| Trailer | testTrailerPlays | UI | pass (17) |
| Versions | testVersionsCanBeChosen | UI | pass (17) (R-PM6) |
| Cast → person page | testCastOpensThePersonPage | UI | pass (17) |
| More Like This | testMoreLikeThisShelf | UI | pass (17) |
| Show page: seasons, Up next line | testShowPageListsSeasonsAndEpisodes | UI, layout | pass (17, SE, Pro Max, Duo) |
| Show Play resumes the in-progress episode | testShowPlayResumesTheInProgressEpisode | UI | pass (17) (R-1ccddf1) |
| Season page, specials, double episode, episode play glyph | testSeasonPageListsItsEpisodes, testSpecialsSeasonOpens, testShortShowListsTheDoubleEpisodeOnce, testEpisodePlayGlyphPlaysThatEpisode | UI | pass (17) |
| Episode → show crumb | testEpisodePageShowsItsShowAndSeason | UI | pass (17) |
| Episode rows fit (small phone) | testEpisodeRowsShowTheirTitles | UI, layout | pass (17, SE, Pro Max, Duo) (R-SE-rows) |
| Episode titles drawn whole (Duo front: "Long Epi…") | testEpisodeTitlesAreNotCutShort | UI, layout | pass (17, SE, Pro Max, Duo) |
| Card menu: Play, from beginning, Details, Favourite, Watched, Download submenu, Go to show/season | PhoneContextMenuTests | UI, layout | pass (17, SE, Pro Max, Duo for the film menu) |
| Remove from Next Up | testRemoveFromNextUp | UI | pass (17) (R-a9528ef) |
| Add to Next Up (last watched, first episode, cancel) | testAddToNextUpFromLastWatched, testAddToNextUpFromTheFirstEpisode, testAddToNextUpCancel | UI | pass (17) (memory jellyfin-next-up-rules) |

## Player (PhonePlayerTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Play, server hears it, DirectPlay reported | testPlayOpensAndTheServerHearsIt | UI | pass (17, SE, Pro Max, Duo) |
| Resume and save the point | testResumeStartsAtTheSavedPointAndSavesTheNewOne | UI | pass (17) |
| Play from the beginning | testPlayFromBeginningIgnoresTheResumePoint | UI | pass (17) |
| Back closes | testBackClosesThePlayerToTheTitle | UI | pass (17) |
| Pause/play (server) | testPauseAndPlayReachTheServer | UI | pass (17) |
| Skip ±10, scrub, remaining/total, fill | testSkipForwardAndBack, testScrubMovesThePosition, testRemainingTimeFlipsToTotal, testFillPillToggles | UI | pass (17) |
| Controls hide and come back | testControlsHideByThemselvesAndComeBackOnATap | UI | pass (17) |
| Controls take touches while fading | testControlsTakeTouchesWhileFading | UI | skip (R-58f77cf) |
| Faded controls stay in the tree but take no touches (c529f19) | testFadedControlsTakeNoTouches | UI | new 2026-12-16 |
| Audio card, choice reaches the server | testAudioCardListsEveryTrack, testChosenAudioTrackReachesTheServer | UI, layout | pass (17) / pass (17, SE, Pro Max, Duo) (R-ca154f3) |
| Subtitles: every kind, choice reaches the server, Off | testSubtitlesCardListsEveryKind, testChosenSubtitleReachesTheServer | UI, layout | pass (17) / pass (17, SE, Pro Max, Duo) |
| Forced subtitles | testForcedSubtitleOnForeignAudio | UI | pass (17) |
| Subtitle lines on screen in their own three seconds (were 10 s late); a subtitle, a quality and another subtitle picked together all hold | testSubtitleLinesComeUpOnTime, testSubtitleAndQualityChangedTogetherBothHold | UI | pass 2026-11-29 (17) |
| Sidecar and image subtitles | testSidecarSubtitlesAreOffered, testImageSubtitlesAreOffered | UI | pass (17) |
| No phantom CC row | testNoPhantomCaptionRow | UI | pass (17) (R-5a0e2d7-cc) |
| Quality card, pick a rung, stays paused | testQualityCardOffersAutoOriginalAndEveryRungThatFits (720p film: Original, 720p, 480p; no row bigger than the file), testPickingARungTranscodesAndStaysPaused | UI, layout | pass (17) / pass (17, SE, Pro Max, Duo) (R-B2) |
| On Auto the Auto row is the one ticked, naming no quality, and the quality playing wears an "Auto" badge; no explainer text (2026-12-12) | testOnAutoTheRungPlayingWearsABadgeNotATick | UI | pass 2026-12-12 (17) |
| A reopen counts no play | testQualityChangeDoesNotCountAPlay | UI | pass (17) (R-013ead9) |
| Remux plays (FX Long Remux Multitrack on AVFoundation) | testMultitrackRemuxStartsPlaying | UI | pass (17) |
| Speed | testSpeedChoices | UI | pass (17) |
| Sleep timer; shown in the title row | testSleepTimerStartsAndCancels, testSleepTimerShownInTitleRow | UI | pass (17) (R-120c435) |
| Stop after this episode, a switch at the top of Up Next and no longer in "…" (2026-12-12) | testStopAfterThisNotOfferedOnAFilm, testStopAfterThisOfferedOnAnEpisode | UI | pass (17) (R-d5792c6) |
| Info panel | testInfoPanelDescribesTheStream, testInfoNamesTheAudioTrack | UI, layout | pass (17) / pass (17, SE, Pro Max, Duo) |
| AirPlay button | testAirPlayButtonIsThere | UI | pass (17); the route picker is manual |
| AirPlay sends the picture: a saved audio offset steps aside while the picker is open or the route is AirPlay and comes back after; the session music leaves is replaced before a video | PhonePlayerAirPlayTests | unit | new 2026-11-27; the route itself is manual (MANUAL, AirPlay 4–6), not yet tried on a television |
| Picture in Picture | testPictureInPictureButtonFollowsSupport | UI | skip on the iPhone simulator (PiP unsupported); manual |
| Skip Credits leaves the title at the first press; a closed player keeps no old picture; an encode is stopped only once the player has let go of it (2027-01-01) | PauseRulesTests, StaleReadAheadTests (shared) | unit | pass 2027-01-01 (simulator) |
| Skip Intro, Skip Credits | testSkipIntro, testSkipCreditsAppearsAtTheOutro | UI, layout | pass (17) / pass (17, SE, Pro Max, Duo) (R-B3) |
| Skip Intro and Skip Credits sit just above the scrubber, at its right-hand end (2026-12-31) | SkipLiftTests (shared), PhoneLayoutTests.testSkipIntroSitsJustAboveTheScrubber, testSkipCreditsAppearsAtTheOutro; half-folded: MANUAL | unit, UI, layout | pass 2026-12-31 (17, SE, Duo; half-folded by hand) |
| Skip Intro stays put as the controls hide; quality change is a signal meter at the top left (2026-12-16) | testSkipIntroStaysPutAsTheControlsHide, QualityMeterTests, SilentFileTests | UI, unit | pass (17); meter filmed on the SE sim |
| The original file picked by hand on a line too slow for it: a small orange signal meter with a "!" at the top left, no words, gone by itself; none on a fast line, on Auto, a download or live TV; the quality is never changed, and the worded "can't keep up" card stays away (2027-01-01) | PhoneSlowConnectionTests (switch proxy), ConnectionWatchTests, SlowLineWarningTests | UI, unit | pass 2027-01-01 (iPhone 17 sim) |
| Up Next pill, card, Play, Not now | testUpNextPillListsTheNextEpisode, testUpNextCardPlaysTheNextEpisode, testUpNextCancelKeepsTheEpisode | UI, layout | pass (17) / pass (17, SE, Pro Max, Duo) |
| Close over the Up Next card | testClosingWithTheUpNextCardUpDoesNotCrash | UI | pass (17, SE, Pro Max, Duo) (R-7132133) |
| Up Next with autoplay off | testUpNextCardWithAutoplayOff | UI | pass (17) (R-5a0e2d7-B5) |
| Double-tap skip; hold for 2× | testDoubleTapRightSkipsForward, testHoldPlaysAtDoubleSpeed | UI | pass (17) |
| Pinch to fill, edge brightness/volume swipes | — | manual | XCUITest's pinch does not reach the player (memory player-qa-probe-driver) |
| Error card (refused transcode) | testRefusedTranscodeShowsTheErrorCard | UI | pass (17) |
| Codec matrix; transcode-only fixtures; video-only | testCodecMatrixPlays, testTranscodedFixturesPlay, testVideoOnlyFileSaysThereIsNoSound | UI | pass (17) |
| mpv engine | testMPVEngineCanPlay | UI | pass (17) |
| Portrait controls fit; landscape cards | testPortraitControlsFitTheScreen, testLandscapeCardsSitBetweenTitleAndPills | UI, layout | pass (17, SE, Pro Max) / pass (17, SE, Pro Max, Duo) (R-74e72e9) |
| Chapters | — | none | no chapter list on the phone's More card; chapters show in the fold panel (Duo, manual) and Info |
| SharePlay | — | manual | needs a FaceTime call |
| SharePlay "Start from whose progress?": the rows (you first, then by name, each once, spots under 30 s left out, the beginning) and what each device sends | SharePlayProgressTests | unit | new 2026-11-18 |
| The question on the player, and the pick moves playback there (made-up friends via AQUARIUM_TEST_SHAREPLAY_PROGRESS) | PhoneSharePlayTests.testWhoseProgressIsAskedAndThePickIsWherePlayGoes | UI | new 2026-11-18 |
| Watch Together is first in the "…" card and both rows are on screen on an episode (reported 2026-11-18: "TV shows don't have SharePlay") | PhoneSyncPlayTests.testAnEpisodeOffersBothWaysToWatchTogetherWithoutScrolling | UI, layout | new 2026-11-18 |
| SyncPlay: what the server's socket says read into values, its timestamps, the server-clock sums, ids with and without dashes, the wording | SyncPlayWireTests, SyncPlayClockTests | unit | new 2026-11-18 |
| What the player does with a group's order (pause, play now, play at a moment; seek only when far) | GroupOrderTests | unit | new 2026-11-18 |
| SyncPlay against the QA server: a group from the player is watching what is on; pause and play here are the group's; someone else's jump and play move this player; leave | PhoneSyncPlayTests.testSyncPlayStartsAGroupAndFollowsIt | UI | new 2026-11-18 |
| Settings › SyncPlay joins a group and opens what it is watching at its spot | PhoneSyncPlayTests.testJoiningFromSettingsOpensWhatTheGroupIsWatching | UI | new 2026-11-18 |
| SyncPlay with two real devices, with the web client, a stall on one device holding the other, the socket surviving the background, a downloaded title left for the stream | — | manual | MANUAL |
| SharePlay fixes: streams matched by the item id in the address, the poster kept off the wire, no app-only fallback link, the invitation's picture, "X paused / jumped to" and the can't-open message | SharePlayProgressTests | unit | new 2026-11-18 |

## Music and audiobooks (PhoneMusicTests, PhoneAudiobookTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Music and Audiobooks are no wider than the screen while they load (the blank covers widened the page and its search field, which then snapped back); every blank shelf, list, grid, hero and album header fits pages from 320 points | PhoneLoadingWidthTests (all phones, answers held by the switch proxy); SkeletonWidthTests (shared) | UI, unit | new 2026-12-24 |
| Audiobooks' search is Music's field: in view, a search from the tap, Cancel leaves it (was the system drawer) | PhoneAudiobookTests.testSearchFieldIsInViewAndActsLikeMusic | UI | new 2026-12-13 |
| Pull to refresh on Audiobooks keeps the shelves, no error (stopped load is not a failure) | PhoneAudiobookTests.testPullToRefreshKeepsTheShelvesAndShowsNoError, PhoneFormattingTests.testAStoppedBooksLoadIsNotAnError | UI, unit | new 2026-12-16 |
| Discover shelves, stations shelf, search field visible | testDiscoverShowsTheShelves | UI, layout | pass (17, SE, Pro Max, Duo) (R-b4d8347) |
| Library doors (artists, albums, songs, genres, playlists, favorites) | testLibraryDoorsOpenEveryList | UI | pass (17) |
| Artists lists no audiobook authors | testArtistsListHasNoAudiobookAuthors | UI | pass (17) |
| Sort | testSongsSortMenu | UI | pass (17) |
| Album with two discs | testAlbumGroupsItsDiscs | UI, layout | pass (17, SE, Pro Max, Duo) |
| Play a song, mini player, server hears it, Next label | testPlayingASongShowsTheMiniPlayerAndReportsIt | UI, layout | pass (17, SE, Pro Max, Duo) (R-db310b3-a11y) |
| Mini player play/pause | testMiniPlayerPlayPause | UI | pass (17) |
| Now Playing controls, next, shuffle, repeat, close | testNowPlayingControls | UI, layout | pass (17, SE, Pro Max, Duo) |
| Now Playing's "…" menu: Go to Artist and Go to Album put the player away and show the page | testNowPlayingMenuPagesPutThePlayerAway | UI | pass 2026-12-27 (17) |
| Queue | testQueueListsWhatComesNext | UI | pass (17) |
| Next while paused | testNextWhilePausedStaysPaused; `MusicPlayerPlaybackTests` (next, twice, previous, Play while opening) | UI, unit | pass (17) |
| Next on the last song | testNextOnTheLastSongStops | UI | pass (17) (R-f72bd13a) |
| Lyrics (synced) | testSyncedLyrics | UI, layout | pass (17, SE, Pro Max, Duo) |
| Favourite from Now Playing | testFavouriteFromNowPlayingReachesTheServer | UI | pass (17) |
| Shuffle All keeps its size while the songs are fetched (the spinner sits over the label) | MusicMixesTests.testShuffleAllButtonKeepsItsSizeWhileMixing | unit | pass 2026-12-21 |
| Instant Mix, station, leanings, Shuffle All | testInstantMixFromNowPlaying, testStationFromDiscover, testShuffleAll | UI | pass (17) |
| Song menu, Song Info | testSongMenuOffersItsActions | UI | pass (17) |
| A music item's menu follows a favourite set from it or from Now Playing, though the page keeps the item as fetched; cleared on sign-out (found by the iPad suite, fixed 2026-11-26) | MusicFavoriteMarksTests (4) | unit | pass (17) |
| Artist page order | testArtistPageShowsTopSongsThenAlbums | UI | pass (17) |
| Playlists | testPlaylistsListTheAccountsOwn | UI | pass (17) |
| Smart playlist editor, save, delete | testSmartPlaylistEditorSavesAndDeletes | UI | pass (17) |
| A song's Add to Playlist reaches the server's playlist, its page lists it, Remove from Playlist takes it off (server and page) | PhoneMusicPlaylistTests.testASongIsAddedToAPlaylistAndRemovedFromIt | UI | pass 2026-11-26 |
| Music search | testMusicSearchFindsArtistsAlbumsSongs | UI, layout | pass (17, SE, Pro Max, Duo) |
| Mini player clear of the list's end | testMiniPlayerDoesNotCoverTheEndOfAList | UI, layout | pass (17, SE, Pro Max, Duo) (R-f41df90) |
| Audiobooks tab, Continue Listening | testAudiobooksTabShowsContinueListening | UI, layout | pass (17, SE, Pro Max, Duo) |
| Book page, chapters, resume, chapter row, speed | testBookPageListsChaptersAndResumes, testChapterRowPlaysFromThere, testAudiobookSpeedMenu | UI | pass (17) / pass (17, SE, Pro Max, Duo) |
| Multi-file book | testMultiFileBookPartsAreListed | UI | pass (17) |
| Offline music pages, offline mix | PhoneOnDeviceMusicTests, PhoneOfflineTests (below) | UI | the pages reachable on a phone; the offline Discover and Library tabs are not (MANUAL.md) |
| Volume slider, AirPlay from Now Playing | — | manual | system controls |

## Downloads (PhoneDownloadsTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Empty page | testEmptyDownloadsPage | UI, layout | pass (17, SE, Pro Max, Duo) |
| Download menu with sizes: Original and the rungs at or below the file (720p, 480p for the 720p fixture), no upscale rungs | testDownloadMenuOffersEveryQualityWithSizes | UI, layout | pass (17, SE, Pro Max, Duo) |
| File download, play it (Downloaded quality), delete | testFileDownloadPlaysAndIsRemoved | UI | pass (17) (R-89c1c6c) |
| Leaving a download for a stream: the picture moves with the sound (MP4, MKV, DTS, HDR10, HLG; a slow original; two films in one launch). The freeze reported 2026-12-12 was never reproduced, so these passed before the changes too | PhoneLeaveDownloadTests (7) | UI | pass 2026-12-12 (17); hardware: `MANUAL.md` "Leaving a download for a stream" |
| mpv's picture clock starts again with each file; AVPlayer is told the speed when it takes over from mpv | PhoneEngineChangeTests (2) | unit | pass 2026-12-12 (17) |
| Stream (transcoded) download | testStreamDownloadCompletes | UI | pass (17) |
| Queue (720p transcode), cancel, clear queue | testQueueAndCancel | UI | pass (17) |
| Pause/resume all | testPauseAndResumeAllDownloads | UI | skip |
| No-download account | testDownloadRefusedForAccountWithoutPermission | UI | pass (17) |
| Music door | testMusicAndAudiobookDoors | UI | skip |
| Offline playback with progress synced later | PhoneOfflineTests.testDownloadsAndMusicWithNoServer | UI | pass (17) |
| Sync and Pause/Resume up together in the summary card: labels on one line, clear of each other and the menu | PhoneOfflineTests.testSyncAndPauseTogetherKeepTheirLabelsOnOneLine | UI, layout | pass 2026-12-22 (SE, 17, Pro Max, Duo; all but 17 need AQUARIUM_PHONE_ALL_DEVICES=1) |
| Swipe-away, background, demotion | — | manual | MANUAL.md |

## Downloads under way, failed, and on the device (PhoneDownloadQueueTests)

Signed in through the switch proxy (`Tools/qa-switch-proxy.py`, started by
`Tools/run-tests.sh iphone`), which slows `/Download`, answers it 410, or
cuts the server; without it these three classes skip. Standard phone only.

| Function | Test | Kind | Status |
|---|---|---|---|
| A transfer's row (bar, "42% · a / b" moving, Cancel), the queue in order with Remove, Pause puts the running one back and Resume carries on, Cancel starts the next, Remove, Clear the queue, the Paused note with nothing waiting | testTransferQueuePauseCancelAndClear | UI | pass (17) |
| Download All Music (counted first), a queue longer than 25 ("and N more waiting", 25 rows), the Music tab's "Downloading N songs" strip opens Downloads, Delete all asked, refused, then confirmed | testLongQueueIsCountedNotListed | UI | pass (17) |
| Failed rows ("Server answered 410", Retry, bin), Retry all asks again, bin, Clear failed, no "all" buttons for one failure, Retry on a row once the server allows | testFailedDownloadsRetryDeleteAndClear | UI | pass (17) |
| Summary count and size, a film's menu (Play, Mark watched / unwatched, Delete), Delete watched only once something is watched, asked, refused, confirmed | testFilmMenuAndDeleteWatched | UI | pass (17) |
| A show's tile menu (Open, Play, Shuffle, Delete asked and refused) and its page: name, "2 seasons · 4 episodes", size, unwatched count, Play next, Shuffle, a season's menu, an episode's menu (watched, delete), Delete menu by season / watched / whole show, the page leaving with its last episode | testDownloadedShowPage | UI, layout | pass (17) |
| One episode: no Shuffle; deleted from its row the page says "Nothing left here" | testLastEpisodeDeletedLeavesAnEmptyShowPage | UI | pass (17) |
| Cancel in the "Delete …?" question | — | manual | on a phone it is a popover with no Cancel button; a tap outside is the no (tested as that) |
| Retry all failed / Clear queue in the page's "…" menu, Show in Finder, the selection menus | — | — | Mac only: the phone's menu has neither |
| "Fetching it again" and "Waiting for the server to encode" notes on a transfer | — | unit / manual | need a broken file or a slow encode (DownloadFailureTests; MANUAL.md) |
| Apple Watch door and its Sync | — | manual | needs a paired watch |

## Music and audiobooks on the device (PhoneOnDeviceMusicTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| A song's menu: Download, the row's mark while on its way, "Downloading…" opens Downloads, the Music door counts it, mark says Downloaded, Remove Download | testSongMenuDownloadsAndRemoves | UI | pass (17) |
| An album downloaded from its "…" menu; Library › Downloaded: Recently Downloaded, stations shelf and Shuffle All from downloads, the doors (songs, albums, artists, genres, favourites, playlists) onto the on-device lists, an album's and a genre's on-device page, a song playing; the Downloads page's Music door | testDownloadedLibraryAndItsPages | UI | pass (17) |
| A downloaded audiobook: "On this device" on its page, the badge on its cover, the Audiobooks door, Downloaded Audiobooks (play, Remove download) | testDownloadedAudiobookDoorPlayAndRemove | UI | pass (17) |
| The older Downloaded songs page (`music.downloadedSongs.root`) for music | — | — | not reachable: only its audiobook form is routed (`MusicTabView.swift:155`) |

## No server (PhoneOfflineTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Server lost while open: the "Offline — showing downloads" strip and its countdown, the shell shrinks to Downloads and More, Downloads says nothing is downloaded, its menu is off; server back: strip gone, Home and the tabs return | testServerLostThenBackWithNothingDownloaded | UI, layout | pass (17) |
| With a film and an album on the device: Downloads lists them, no Download All Music, the film plays, Mark watched waits (Sync shown, off) and reaches the server after; the Music door, downloaded songs listed and playing, a song's menu offers Remove and no Download | testDownloadsAndMusicWithNoServer | UI | pass (17) |
| Opened with no server: strip, Downloads, two tabs, Settings opens; server back | testOpenedWithNoServer | UI | pass (17) |
| The full-page "Server offline" state (`shell.offline.*`), the offline Discover / Library tabs (`music.onDevice.listenNow/library`), "No music / audiobooks on this device" | — | — | not reachable on a phone: the offline shell lists only Downloads and Settings (`AppModel.offlineSections`), and nothing listed there needs the server |

## Live TV (PhoneLiveTVTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Guide, channels, programmes | testGuideShowsBothChannelsAndProgrammes | UI, layout | pass (17, SE, Pro Max, Duo) |
| Tune a channel, live timeline, info | testTuningAChannelPlaysLive | UI, layout | pass (17, SE, Pro Max, Duo) |
| Channel up/down | testChannelUpAndDownInThePlayer | UI | pass (17) |
| No speed on live | testSpeedIsUnavailableOnLive | UI | pass (17) |
| Back from More; back clear of the heading | testLiveTVFromMoreHasBack | UI, layout | pass (17, SE, Pro Max, Duo) (R-2c20fe6-lt, R-PM15) |
| Custom M3U/XMLTV source | PhoneM3UTests (parser); testLiveTVSourceOffersCustomPlaylist | unit, UI | pass |

## Settings (PhoneSettingsTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Basic and advanced mode: which settings are advanced on this platform and what basic holds them at; basic holds every one and advanced brings back what was set; basic settings untouched; the mode stays on the device | SettingsModeTests (shared) | unit | pass 2026-12-12 |
| Advanced mode (the starting mode): every setting is on its own page, none has an Advanced menu; the switch and Run Setup Again are the foot of the list | testEveryPageOpensWithItsRows, testTheFirstPageListsTheSharedGroups, testDefaultQualityChoices, testLiveTVSourceOffersCustomPlaylist | UI | pass 2026-12-12 (iPhone 17) |
| Basic mode: each page keeps its basic rows and has its advanced ones in an Advanced menu, greyed and unchangeable, reading the held values; no menu where nothing is advanced; kept across a relaunch; advanced mode brings back what was set | PhoneSettingsControlsTests.testBasicModePutsAdvancedRowsInEachPagesMenuAndAdvancedBringsThemBack | UI | pass 2026-12-12 (iPhone 17) |
| Server Dashboard rows are on Account in advanced mode, in its Advanced menu in basic mode | PhoneAdminDashboardTests (both modes), PhoneAdminActions/Config/Server/Users/RestrictedTests | UI | PhoneAdminDashboardTests pass 2026-12-12 (both modes); the other admin classes changed back to Account, not run |
| Every page and its rows (General with iCloud and About, Storage with the library copy); pinned rows absent | testEveryPageOpensWithItsRows | UI, layout | changed 2026-12-06 (pages regrouped), not yet run; was pass (17, Pro Max, Duo); skipped on SE: flaky there |
| The first page lists the Linux app's groups (General … Storage); no Library copy, About or iCloud row of its own | testTheFirstPageListsTheSharedGroups | UI | new 2026-12-06, not yet run |
| Apple Watch page | testAppleWatchPageOpens | UI | pass (17) |
| Account facts | testAccountPageNamesTheAccountAndServer | UI | pass (17) |
| Approve Quick Connect | testApproveAQuickConnectCode | UI | pass (17) |
| Theme | testDarkThemeTurnsTheAppDark | UI | pass (17) |
| Theme read off the screen (2026-12-13): Settings › General turns the app dark and light at once; the intro's Theme menu turns it on the spot | PhoneThemeTests | UI | pass (2026-12-13) |
| Setting names and descriptions stay short: every description two short sentences at most, every name fits a row, one name for iCloud sync | SettingsCopyTests | unit | pass 2026-12-04 |
| Subtitles keep a page of their own (the Linux app's pane), and Video's line doesn't claim them | SettingsCopyTests.testSubtitlesHaveAPageOfTheirOwn | unit | changed 2026-12-06, not yet run |
| Hide movies / TV shows in Continue Watching | testHideContinueWatchingSplitsMoviesFromShows | UI | pass 2026-12-06 |
| Tab Bar page | testTabBarSettingsReorderAndReset | UI | pass (17) (R-0c2a8e9) |
| App Icon page | testAppIconPageListsIcons | UI | pass (17) |
| Default quality | testDefaultQualityChoices | UI | pass (17) |
| Autoplay next | PhonePlayerTests.testUpNextCardWithAutoplayOff | UI | pass (17) |
| About, at the foot of General | testAboutShowsTheVersion | UI | changed 2026-12-06, not yet run |
| Library copy delete asks (on Storage) | testLibraryCopyDeleteAsksFirst | UI | changed 2026-12-06, not yet run; was skip (R-074a461) |
| About › Save Full Diagnostic Log: saved, then offered to share (moved from Apple Watch › Diagnostics) | testAboutSavesTheDiagnosticLog | UI | new 2026-12-03 |
| The diagnostic log's text: device, settings, each download with its soundtrack, the log, the latest watch log; one file kept; sign-in keys blanked in it (2027-01-01) | DiagnosticLogTests (shared) | unit | new 2026-12-03 |
| Downloads › Audio language: shown, chosen, kept across a relaunch | testEveryPageShowsItsRows, PhoneSettingsControlsTests.testSwitchesAndChoicesSurviveARelaunch | UI | new 2026-12-03 |
| Download language follows playback until set; "File's choice" overrides the player's language | TrackPreferenceTests.testTheDownloadLanguageFollowsPlaybackUntilSet, testADownloadIsAskedForInItsLanguage | unit | new 2026-12-03 |
| A language is found however the file spells it (en, en-US, English, 日本語), by a track's name when it has no tag, and a commentary is passed over | PhoneFormattingTests.testEverySpellingOfALanguageIsThatLanguage, testAnUntaggedTrackIsKnownByItsName; TrackPreferenceTests (the "Which soundtrack a language means" tests) | unit | new 2026-12-03 |
| Live TV source | testLiveTVSourceOffersCustomPlaylist | UI | pass (17) |
| Station mix page | testMusicStationMixPage | UI | pass (17) |
| Pages fit | testSettingsPagesFitTheScreen | UI, layout | pass (17, SE, Pro Max, Duo) |
| Measure Apple TV sync (camera) | — | manual | needs a camera and an Apple TV |
| Tab bar drag to reorder | — | none | drag handles carry no identifiers (TESTING.md known gaps) |
| Switches and choices on General (Next Up rewatching, in progress, days), Video (Resume, Autoplay next), Audio (language), Subtitles (Never), Music (normalize, romanize, mix source) and Storage (Wi-Fi only) are kept across a relaunch | PhoneSettingsControlsTests.testSwitchesAndChoicesSurviveARelaunch | UI | pass 2026-12-10 (switches tapped only once settled above the tab bar) |
| Turning a Next Up switch on General leaves the page where it was (no scroll or rebuild while Home reloads behind it) | PhoneSettingsControlsTests.testFlippingANextUpSwitchKeepsThePageWhereItWas | UI | pass 2026-12-10 |
| Downloads at once: never below 1 or above 6, kept across a relaunch | PhoneSettingsControlsTests.testDownloadsAtOnceStaysInItsRangeAndIsKept | UI | pass 2026-11-26 |
| Video › Resume off: Play starts at the beginning despite a 5:00 resume point | PhoneSettingsControlsTests.testResumeOffStartsFromTheBeginning | UI | pass 2026-11-26 |
| Live TV › Custom playlist: an M3U served from this Mac fills the guide with its channels; Settings says "2 channels" and names the host | PhoneSettingsControlsTests.testACustomPlaylistFillsTheGuide | UI | pass 2026-11-26 |
| Next Up days / in progress / rewatching changing what Home's Next Up shows; Audio language and Subtitles Never changing what the player picks; Normalize volume and lossless on cellular changing what is heard | — | none | the rules are unit-tested (NextUpTargetTests, TrackPreferenceTests, MusicPlayerPlaybackTests); an end-to-end test needs server watch history set up per case, not written |
| Home Screen quick actions, App Icon actually changing, Handoff, Spotlight results | — | manual | MANUAL.md (Shell items with no automated driver) |

## iPhone Duo and layout (DuoPoseTests, PhoneLayoutTests)

| Function | Test | Kind | Status |
|---|---|---|---|
| Front screen: Home bar clear of the dead strip | DuoPoseTests.testFrontScreenHomeBarClearsTheStatusStrip | UI (Duo) | pass (Duo) |
| Front screen: back clear of the strip | testFrontScreenBackButtonClearsTheStrip | UI (Duo) | pass (Duo) |
| Front screen: player title row and card close clear | testFrontScreenPlayerTitleRowClearsTheStrip | UI (Duo) | pass (Duo) |
| Tent cover, tent player | testTentShowsTheIdleCover, testTentPlayerUsesTheFrontScreenLayout | UI (Duo, override) | pass (Duo) / skip |
| Half-folded player and title page | testHalfFoldedPlayerShowsTheFoldPanel, testHalfFoldedTitlePageSplits | UI (Duo, override) | skip without the inner screen |
| Music search drawn | testMusicSearchFieldIsDrawn | UI (Duo) | pass (Duo) |
| Up Next card clear of the transport | testFrontScreenUpNextCardClearsTheTransport | UI (Duo) | pass (Duo) (R-PM14) |
| Tab bar, More list, long title, landscape | PhoneLayoutTests | UI, layout (all) | pass (17, SE, Pro Max; Duo: tab pill pass, landscape skipped) |
| Skip Intro steps aside for cards | PhoneLayoutTests.testSkipIntroStepsAsideForCards | UI, layout | pass (17, SE, Pro Max, Duo): the prompts now step aside for an open card (R-SE-skip) |
| Inner screen, book pose, real fold, rotation on the inner screen, camera clearance | — | manual | MANUAL.md |

## Not automated, and why

See MANUAL.md for the steps. In short: CarPlay (no XCUITest driver for
CPTemplates), the Duo hinge and inner screen (Device Hub only), AirPlay
and the route picker (system UI), Picture in Picture (unsupported on the
iPhone simulator), real network loss (the switch proxy cuts and slows the
server for PhoneOfflineTests and PhoneDownloadQueueTests, but a radio going
away mid-stream is not that), background
downloads after swipe-away and demotion (the simulator never demotes),
thermal state, lock screen and Live Activity buttons, pinch and edge
gestures (XCUITest's pinch does not reach the player), SharePlay, Siri and
Shortcuts, the Measure Apple TV sync camera page.

## Flaky, and kept honest

- `PhonePlayerTests.testControlsTakeTouchesWhileFading` skips when the
  controls hide before a tap can be timed (XCUITest cannot hit the 350 ms
  window reliably); the fix is confirmed on the simulator by hand (memory
  player-fade-dead-buttons). Not flaky, but not proving much: see MANUAL.md.
- `PhoneSignInTests` password, wrong-password, disabled-account and
  add-account cases skip: XCUITest cannot type into the password
  SecureField on the iOS 27.0 simulator (a tap does not give it the
  keyboard, nor does the form's own focus move from Sign In). The requests
  are covered by `PhoneSignInClientTests`; the form by hand (MANUAL.md).
- `PhoneDownloadsTests.testPauseAndResumeAllDownloads` and
  `testMusicAndAudiobookDoors` skip when nothing is queued / no music is
  downloaded at that point of the run.
- `PhoneSettingsTests.testLibraryCopyDeleteAsksFirst` skips: the library
  copy has not been made on a fresh test-mode launch.
- `PhonePlayerTests.testChosenAudioTrackReachesTheServer` picks track 3
  when 2 is already playing: the server remembers the suite's last pick per
  title, and suite-reset.py does not clear it.
- `PhoneSettingsTests.testEveryPageOpensWithItsRows` is flaky on the SE (a
  different page fails to open each run: the tap meets the floating tab bar
  or the gap between rows) and skips there; it passes on the other three.
- No other test was seen to flip between runs once the support code settled
  (three standard runs, two SE/Duo runs, one Pro Max run). The early
  flakiness was all in the support code: SwiftUI elements report
  `hittable == false` (fixed with frame taps), the tab bar's own `tap()`
  lands one tab to the left (tapped by its frame), stale server sessions of
  earlier launches (the live one is picked by its last check-in).

## Seen, not yet fixed

Nothing open. Audiobooks › Authors listing music artists beside the book
authors (seen in the Duo screenshots of 2026-11-13) was fixed in 7c1f59c and
is held by `PhoneMusicTests.testAuthorsAreOnlyAuthors`.

## Last run

2026-11-13/14, branch `claude/fix-iphone` (every platform's fixes plus these
tests), QA server 12.2.0 at 8196, `Tools/run-tests.sh iphone`
(20261113-203436), then the two standard-phone failures fixed and rerun
(subtitle Off reported at once; context-menu card held by its frame). The
standard phone ran in full again after the last app change (20261114-005022:
172 pass, 2 fail); both failures were test-side (the audio pick repeating the
track the server remembered from an earlier run, a held card under Home's top
bar), fixed and each passed twice on rerun.

| Device | Run | Passed | Expected failure | Skipped | Failed |
|---|---|---|---|---|---|
| iPhone 17 (standard) | 20261114-005022 + reruns | 174 | 0 | 183 | 0 |
| iPhone SE (small) | 20261113-203436 | 49 | 0 | 308 | 0 |
| iPhone 18 Pro Max | 20261113-203436 | 50 | 0 | 307 | 0 |
| iPhone Duo (front screen) | 20261113-203436 | 54 | 0 | 303 | 0 |

The plan now runs 357 tests on each phone: the skipped count includes the
iPad, Mac and TV classes merged into the bundle, as well as `standardOnly()`
functional tests off the standard phone. Unit (iPhone 17, `-testPlan Unit`):
256 tests, 223 pass, 33 skip (other platforms), 0 expected failures; the 88
iPhone ones all pass.

Downloads: with a show and a film on the phone, the grids are headed "Shows" and "Movies" (PhoneDownloadQueueTests.testGridsAreHeadedShowsAndMovies, UI, new 2026-11-16; DownloadGroupsTests.testMoviesGridIsHeadedMovies, unit). It said "Films" before.

## Delete from Server (added 2026-11-26) — `Views/ServerDelete.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| When Seerr's way is offered (rights, Radarr/Sonarr set up, title on one, 4K), what removing asks of Seerr, Jellyfin's delete call, the menu entry's rule, the dialog's choices and wording | `ServerDeleteTests` (AquariumTests/Shared) | unit | pass 2026-11-26 (iPhone, Apple TV, Mac) |
| Not offered in a card's menu to an account that may not delete | `PhoneDetailTests.testFilmCardMenuOffersItsActions` | UI | assertion added 2026-11-26, not yet run (the test iPhone was busy with another run) |
| Against a real Seerr, Radarr and Sonarr (`AquariumQA/arr`): the title page's More menu has the entry; the dialog offers Jellyfin, Seerr and Both; Seerr alone takes a film off Radarr with its file; Both takes a film off Radarr and a show off Sonarr and out of Jellyfin; also with Seerr's record unlinked (`up.sh --unlinked`) | `PhoneServerDeleteLiveTests` (5 tests, the card menu included; skip when the stack is down) | UI, live | pass 2026-11-26 (standard iPhone) |
| The entry on the title page (More menu on a phone, the action row elsewhere) | `PhoneServerDeleteLiveTests`, `PadServerDeleteLiveTests`, `MacServerDeleteLiveTests`, `TVServerDeleteLiveTests` | UI, live | pass 2026-11-26 |

## Server dashboard, phase 1 (added 2026-12-05)

Settings › Account's Server Dashboard rows (administrators only) and the
read-only pages: Overview, Active Sessions, Activity, Logs and a log file.
UI tests sign in as `suite-admin`, the QA server's one administrator.

| Function | Test | Kind | Status |
|---|---|---|---|
| Admin flag from `/Users/Me` policy (admin, ordinary, missing policy, no answer keeps it, per account); a 401/403 drops it (keeping the session) only when `/Users/Me` then says not an administrator: still one, or no answer, keeps the dashboard, quiet calls included; a 500 keeps it | `AdminDashboardTests.testAdministratorFromPolicy`, `testOrdinaryAccountIsNotAdministrator`, `testMissingPolicyIsNotAdministrator`, `testNoAnswerKeepsTheFlag`, `testFlagIsPerAccount`, `testForbiddenDropsTheFlag`, `testUnauthorizedWithLiveTokenDropsTheFlag`, `testRefusalWhileStillAnAdministratorKeepsTheDashboard`, `testRefusalWithNoAnswerFromMeKeepsTheDashboard`, `testAQuietCallsRefusalKeepsTheDashboard`, `testServerErrorKeepsTheFlag` | unit | pass |
| Page states: loading → loaded / failed / not allowed; a failed refresh keeps what is shown | `AdminDashboardTests.testRefusalBecomesNotAllowedState` | unit | pass |
| Decoding: system info, storage (disks grouped, 404 = none), sessions (window 960, playing first, lines, transcode summary and reasons, play methods incl. remux = Direct Stream), activity paging and severity, log files newest first, log name encoded, log text split/kept to the last 50,000 lines, filter, severity | `AdminDashboardTests` | unit | pass |
| The rows are absent for an ordinary account | `PhoneAdminDashboardTests.testDashboardIsAbsentForAnOrdinaryAccount` | UI | pass |
| The rows are there for an administrator; Overview, Active Sessions (with this device's own session), Activity, Logs and the newest log file each open and show what the server answers | `PhoneAdminDashboardTests.testDashboardPagesLoadForAnAdministrator` | UI | pass |
| Transcoding reasons from a real transcode, large logs, Share/Save sheets, demotion mid-session | — | manual | MANUAL.md (Server dashboard) |

## Server dashboard, phase 2 (added 2026-12-05)

Session controls, Scheduled Tasks, Scan All Libraries, Restart and Shut Down, and Devices.
UI tests act only on their own stand-in session and device (`AdminTarget`), on
Keyframe Extractor and on the library scan. Restart and Shut Down are never
confirmed against the shared QA server: a stub server stands in.

| Function | Test | Kind | Status |
|---|---|---|---|
| Session controls only for sessions that take commands (websocket + DisplayMessage / something playing); Pause or Resume follows the play state | `AdminActionsTests.testOnlyAConnectedSessionTakesCommands`, `AdminActionsTests.testPauseOrResumeFollowsThePlayState` | unit | pass |
| Message, Pause/Unpause/Stop requests (path, verb, body); a refusal drops the administrator flag | `AdminActionsTests.testMessageRequest`, `AdminActionsTests.testPlaybackCommands`, `AdminActionsTests.testRefusedActionDropsTheFlag` | unit | pass |
| Scheduled tasks: decoding, grouping by category, outcomes (Cancelled reads Stopped); run and stop (a 500 on stopping an idle task is swallowed) | `AdminActionsTests.testTasksDecodeAndGroup`, `AdminActionsTests.testTaskOutcomes`, `AdminActionsTests.testRunAndStopTask` | unit | pass |
| Triggers: the whole list is sent; round trip from the server; each kind sends only its fields; summaries; an unknown type does not crash | `AdminActionsTests.testSetTriggersSendsTheWholeList`, `AdminActionsTests.testTriggersRoundTripFromTheServer`, `AdminActionsTests.testTriggerSendsOnlyWhatItsKindUses`, `AdminActionsTests.testTriggerSummaries`, `AdminActionsTests.testUnknownTriggerTypeReadsAsStartupWithoutCrashing` | unit | pass |
| Scan All Libraries request | `AdminActionsTests.testScanAllLibraries` | unit | pass |
| Devices: newest first; rename body (null clears); delete; this device is never deleted | `AdminActionsTests.testDevicesDecodeNewestFirst`, `AdminActionsTests.testRenameDevice`, `AdminActionsTests.testDeleteDevice`, `AdminActionsTests.testThisDeviceIsNeverDeleted` | unit | pass |
| Restart waited out without the offline screen (and the same failure without a restart does go offline); never back → ordinary rules; too quick to see; 503 is not back; a refused restart changes nothing | `AdminActionsTests.testRestartIsWaitedOutAndNotTakenForTheServerGone`, `AdminActionsTests.testWithoutARestartTheSameFailureGoesOffline`, `AdminActionsTests.testRestartThatNeverComesBackFallsBackToTheOrdinaryRules`, `AdminActionsTests.testRestartTooQuickToSeeSettles`, `AdminActionsTests.testStartingServerAnswering503IsNotBack`, `AdminActionsTests.testRefusedRestartChangesNothing` | unit (stub server) | pass |
| Shut down said plainly; another server's power state is not this one's | `AdminActionsTests.testShutDownIsSaidPlainly`, `AdminActionsTests.testAnotherServersPowerIsNotThisOnes` | unit (stub server) | pass |
| A stand-in session is messaged, paused, resumed and stopped (Stop asks first) | `PhoneAdminActionsTests.testMessagePauseResumeAndStopASession` | UI | pass |
| Scheduled Tasks lists tasks; Keyframe Extractor runs; the library scan is started and stopped | `PhoneAdminActionsTests.testTasksRunAndStop` | UI | pass |
| A trigger is added in the editor and deleted again | `PhoneAdminActionsTests.testAddAndDeleteATrigger` | UI | pass |
| The stand-in's device is renamed and named back | `PhoneAdminActionsTests.testRenameADeviceAndBack` | UI | pass |
| Scan All Libraries shows progress; Restart and Shut Down ask first, naming the server; saying no sends nothing | `PhoneAdminActionsTests.testScanAndPowerActionsAskFirst` | UI | pass |
| Restart and shut down on a real server (wait and reconnect; "server is off"); deleting a device; trigger kinds other than the one tested | — | manual | MANUAL.md (Server dashboard, phase 2) |

## Server dashboard, phase 3: Users (added 2026-12-05)

Users: list, add, a user's Profile / Access / Parental Control / Password, and
Delete with the name typed. UI tests act only on a throwaway user they create
through the app (`AdminTestUser`, `aqtest-ui-<suite>-<time>`), deleted in
tearDown even after a failure; they never change `suite-admin` or any other
QA account.

| Function | Test | Kind | Status |
|---|---|---|---|
| Users: decoding (administrators first, disabled last; marks; picture only with a tag); a user without an id fails | `AdminUsersTests.testUsersDecodeAndOrder`, `AdminUsersTests.testAUserWithoutAnIdFailsToDecode` | unit | pass |
| Policy round trip: every field the server sent goes back, unknown and nested ones included, with only the changed ones altered; whole numbers stay integers; clearing a rating sends null; schedules keep their server ids; clearing what was never set is no change | `AdminUsersTests.testPolicyRoundTripKeepsEverythingNotChanged`, `AdminUsersTests.testRatingAndSchedulesEdit`, `AdminUsersTests.testClearingWhatWasNeverSetIsNoChange` | unit | pass |
| Rating choices (grouped by score and sub-score, Unrated left out, the current one kept); bitrate, sign-in attempt and session choices | `AdminUsersTests.testRatingChoices`, `AdminUsersTests.testLimitsAndBitrate` | unit | pass |
| Guards: never delete, disable or demote this account or the last enabled administrator; never disable an administrator (the server's 403); names (blank, taken ignoring case); Delete needs the exact name typed; the client refuses before sending | `AdminUsersTests.testDeleteGuards`, `AdminUsersTests.testPolicyGuards`, `AdminUsersTests.testNameGuards`, `AdminUsersTests.testDeleteNeedsTheNameTyped`, `AdminUsersTests.testGuardsHoldAtTheClientToo` | unit | pass |
| Requests: policy sent whole; own policy re-reads the administrator flag; a 403 while still an administrator keeps the dashboard; create (no Password key when blank; chosen libraries as a policy save); rename sends the user back whole and renames this account's saved session; password set/reset always with userId, never in the address; delete; a refused list drops the flag; libraries and channels | `AdminUsersTests.testSavePolicySendsTheWholePolicy`, `AdminUsersTests.testSavingOwnPolicyRefreshesTheAdministratorFlag`, `AdminUsersTests.testAPolicyRefusalWhileStillAnAdministratorKeepsTheDashboard`, `AdminUsersTests.testCreateUser`, `AdminUsersTests.testRenameSendsTheUserBackWhole`, `AdminUsersTests.testPasswordRequests`, `AdminUsersTests.testDeleteUser`, `AdminUsersTests.testRefusedUsersListDropsTheFlag`, `AdminUsersTests.testLibrariesAndChannels` | unit | pass |
| The Users page is on iPhone, iPad and Mac, not the Apple TV | `AdminUsersTests.testUsersPageIsNotOnAppleTV` | unit | pass |
| A throwaway user is added with a password and one library; Profile's Download off and Access's second library on are saved and read back from the server, each keeping the other; a new password signs in and the old one doesn't; Delete stays off until the exact name is typed, then deletes | `PhoneAdminUsersTests.testCreateEditSetPasswordAndDeleteAUser` | UI | pass |
| This account is marked You; its page offers no Delete and says why; Administrator and Disabled can't be switched on its Profile | `PhoneAdminUsersTests.testOwnAccountCantBeDeleted` | UI | pass |
| Parental control and schedules against a real client, the last-administrator guard, a disabled administrator, renaming, Live TV channels, devices on a busy server | — | manual | MANUAL.md (Server dashboard, phase 3) |

## Server dashboard, phase 4: libraries, plugins, API keys, backups (added 2026-12-05)

Libraries (folders from the server's own browser, rename, scan, options,
add, remove with the name typed), Plugins (installed, updates, catalog,
repositories, settings in the web dashboard), API Keys and Backups. UI tests
act only on a throwaway library on the QA folder's empty `aqtest-folders`
and a throwaway key they make through the app (`AdminTestItems`,
`aqtest-ui-<suite>-lib|librn|key-<time>`), removed in tearDown even after a
failure; they never change the QA server's own libraries, plugins or keys,
never install or uninstall a plugin and never restore a backup.

| Function | Test | Kind | Status |
|---|---|---|---|
| Libraries: decoding (by name; mixed when no kind; no item id after a rename); kinds; counts per kind, none asked for a library without an item, and a count this account is refused (a library it isn't given) leaves the dashboard open | `AdminServerTests.testVirtualFoldersDecodeAndOrder`, `AdminServerTests.testLibraryTypes`, `AdminServerTests.testCountsAskPerKindAndSkipALibraryWithoutAnItem`, `AdminServerTests.testARefusedCountLeavesTheDashboardOpen` | unit | pass |
| Library options round trip: every field the server sent goes back, unknown and nested ones and the folders included, with only the changed ones altered; clearing what was never set is no change | `AdminServerTests.testOptionsRoundTripKeepsEverythingNotChanged`, `AdminServerTests.testClearingWhatWasNeverSetIsNoChange` | unit | pass |
| Fetchers: the library's order, the server's defaults for a type with nothing of its own; setting one list leaves the other and the image limits alone; a new library's whole options object from the server's defaults | `AdminServerTests.testFetchersKeepTheLibrarysOrderAndFallBackToDefaults`, `AdminServerTests.testSettingFetchersChangesOnlyThatList`, `AdminServerTests.testNewLibraryOptionsAreWhole` | unit | pass |
| Requests: create (name trimmed, kind, folders, whole options; mixed sends no kind); rename, remove, add/remove folder; options saved whole with the library's id; scan and full refresh; the server's folder browser (drives, folders only, parent, validate) | `AdminServerTests.testCreateLibrarySendsTheNameKindFoldersAndWholeOptions`, `AdminServerTests.testRenameRemoveAndFolders`, `AdminServerTests.testSaveOptionsSendsTheWholeObjectWithTheLibrarysId`, `AdminServerTests.testScanOneLibrary`, `AdminServerTests.testDirectoryBrowser` | unit | pass |
| Guards: a name taken in any case (the server would quietly add a 2), blank or with / \\ : *…; rename may change case; remove needs the exact name typed; a folder already in the library; the last folder; no call with a blank library | `AdminServerTests.testLibraryNameGuards`, `AdminServerTests.testDuplicateNameIsRefusedBeforeAnythingIsSent`, `AdminServerTests.testRenameRemoveAndFolders`, `AdminServerTests.testNoCallGoesOutWithoutALibrary` | unit | pass |
| Plugins: decoding and status (restart needed, problems, bundled); versions compared number by number; updates matched by guid (dashed or not), none for a plugin being removed; catalog search; enable/disable/uninstall/install paths and queries (stub only); no call with a blank plugin; settings link to the web dashboard's page named for the plugin | `AdminServerTests.testPluginsDecodeWithStatus`, `AdminServerTests.testVersionsCompareNumberByNumber`, `AdminServerTests.testUpdatesComeFromTheCatalogByGuid`, `AdminServerTests.testPluginActionsAndInstallGoToTheRightPlaces`, `AdminServerTests.testPluginSettingsOpenInTheWebDashboard` | unit | pass |
| Repositories: the whole list sent back with one added or taken away; addresses checked (the server takes anything) | `AdminServerTests.testRepositoriesAreSentBackWhole` | unit | pass |
| API keys: masked to the last four; never in the request log or an error; create finds the new key (the server answers nothing); revoke by key; no call without a key or an app name | `AdminServerTests.testKeysAreMasked`, `AdminServerTests.testKeysAreNeverLogged`, `AdminServerTests.testARefusedRevokeDoesNotCarryTheKey`, `AdminServerTests.testCreateFindsTheNewKeyAndRevokeSendsIt` | unit | pass |
| Backups: decoding, newest first, contents in words; create always holds the database; restore is never sent | `AdminServerTests.testBackupsDecodeAndCreateAlwaysHoldsTheDatabase` | unit | pass |
| A refusal closes the dashboard; phase 4 is on iPhone, iPad and Mac, not the Apple TV | `AdminServerTests.testARefusalClosesTheDashboard`, `AdminServerTests.testPhaseFourPagesAreNotOnAppleTV` | unit | pass |
| Libraries, Plugins (with Repositories and Catalog), API Keys and Backups each open and list what the server has | `PhoneAdminServerTests.testEachPageLoads` | UI | pass |
| A throwaway library is made on a folder chosen in the server's folder browser (path typed, gone to, chosen), with the whole options object; given a second folder; renamed (folders kept); Remove stays off until the exact name is typed, then removes it; the server's own libraries untouched | `PhoneAdminServerTests.testCreateAddAFolderRenameAndRemoveALibrary` | UI | pass |
| A throwaway API key is made and shown in full once; Hide masks it to its last four; Revoke asks first, then revokes it; other keys untouched | `PhoneAdminServerTests.testCreateAndRevokeAnAPIKey` | UI | pass |
| Library options saved against a real library, fetcher order, browsing a server's drives by tapping, scan and metadata refresh, plugin enable/disable/uninstall/install and updates, the restart that follows, repositories added and removed, Copy, creating a backup | — | manual | MANUAL.md (Server dashboard, phase 4) |

## Server dashboard, phase 5: server configuration (added 2026-12-05)

General, Playback, Networking, Branding and Live TV setup. The QA server is
shared and every suite depends on its configuration, so the UI tests only
read the general, transcoding, network and Live TV objects (`AdminTestConfig.Guard`
puts back any difference and fails the test), never add or remove a tuner
or guide, never confirm the networking save; the one real write is the
branding sign-in message, recorded first and put back in tearDown. Saves of
the other objects are checked against a stub transport (unit) and in
MANUAL.md.

| Function | Test | Kind | Status |
|---|---|---|---|
| Every configuration object (general, encoding, network, branding, livetv) goes back exactly as it came, unknown and nested fields included; paths; ids unique on each page | `AdminConfigTests.testEveryObjectGoesBackExactlyAsItCame`, `AdminConfigTests.testPathsAndNestedValues`, `AdminConfigTests.testEveryFieldIdIsUniqueOnItsPage` | unit | pass |
| A save sends the whole object with only the changed fields altered: General keeps PluginRepositories and unknown fields; it goes onto the object as the server has it now (changes made elsewhere meanwhile kept); Playback posts only the objects it changed; one codec toggled changes only that codec; Network keeps what the app doesn't show (published URIs); Branding; Live TV recording settings keep tuners and guides | `AdminConfigTests.testGeneralSaveSendsTheWholeObjectWithThePluginCatalog`, `AdminConfigTests.testASaveGoesOntoTheObjectAsItIsNow`, `AdminConfigTests.testPlaybackSavesOnlyTheObjectsItChanged`, `AdminConfigTests.testACodecToggleChangesOnlyThatCodec`, `AdminConfigTests.testNetworkSaveIsWholeAndKeepsWhatTheAppDoesntShow`, `AdminConfigTests.testBrandingSave`, `AdminConfigTests.testRecordingSettingsKeepTunersAndGuides` | unit | pass |
| Nothing is sent when a value is refused; a folder the server can't find is caught before saving; a 403 closes the dashboard | `AdminConfigTests.testNothingIsSentWhenAValueIsRefused`, `AdminConfigTests.testAMissingFolderIsCaughtBeforeSaving`, `AdminConfigTests.testARefusedSaveClosesTheDashboard` | unit | pass |
| Changes said plainly (a password shows only None/Set); units shown and kept in the server's own (seconds, bits); typing the same number back is no change; a true/false choice is sent as a bool | `AdminConfigTests.testChangesAreSaidPlainlyAndAPasswordNeverShows`, `AdminConfigTests.testUnitsAreShownAndKeptInTheServersOwn`, `AdminConfigTests.testTypingANumberBackIsNoChange`, `AdminConfigTests.testABoolChoiceIsSentAsABool` | unit | pass |
| Validation: ports 1–65535 and HTTP ≠ HTTPS; addresses, CIDR networks, hosts and interface names; base URL; HTTPS needs a certificate; paths; resume minimum below maximum; other number ranges; an odd value already on the server never blocks another change | `AdminConfigTests.testPortsMustBeInRangeAndDifferent`, `AdminConfigTests.testAddressesAndNetworksMustBeWellFormed`, `AdminConfigTests.testBaseURLHTTPSAndPaths`, `AdminConfigTests.testResumePercentagesInOrder`, `AdminConfigTests.testOtherNumbers`, `AdminConfigTests.testAnOddValueAlreadyThereNeverBlocksAnotherChange`, `AdminConfigTests.testAddresses` | unit | pass |
| Cut-off warnings: moving the app's port; base URL; Require HTTPS / HTTPS off / certificate; remote access off when the app isn't local; LAN list, IP filter, bind addresses, IPv4/IPv6; harmless changes warn of nothing | `AdminConfigTests.testMovingTheAppsPortCutsItOff`, `AdminConfigTests.testBaseURLHTTPSAndRemoteAccess`, `AdminConfigTests.testBindingAndIPVersions`, `AdminConfigTests.testHarmlessChangesWarnOfNothing` | unit | pass |
| Which changes need a restart (network fields bound at start-up; not LAN, remote access or the filter) | `AdminConfigTests.testWhichChangesNeedARestart` | unit | pass |
| Live TV: tuners and guides read from the object; adding a tuner sends the whole TunerHostInfo; refusals (type, address, count); remove by id; discovery fills the form; an XMLTV guide starts from the server's default; Refresh Guide runs the RefreshGuide task; the web dashboard link | `AdminConfigTests.testTunersAndGuidesFromTheObject`, `AdminConfigTests.testAddingATunerSendsTheWholeInfo`, `AdminConfigTests.testTunerRefusals`, `AdminConfigTests.testRemoveTunerAndGuideSendTheirIds`, `AdminConfigTests.testDiscoveryFillsTheForm`, `AdminConfigTests.testAddingAnXmltvGuideStartsFromTheServersDefault`, `AdminConfigTests.testRefreshGuideRunsTheTask`, `AdminConfigTests.testTheWebDashboardLink` | unit | pass |
| Phase 5 is on iPhone, iPad and Mac, not the Apple TV | `AdminConfigTests.testPhaseFivePagesAreNotOnAppleTV` | unit | pass |
| General, Playback, Networking, Branding and Live TV each open with the server's own values (library monitor delay, H.264 CRF, HTTP port, splash switch, the QA tuner listed, pre-padding in minutes) | `PhoneAdminConfigTests.testEachPageLoadsWithTheServersValues` | UI | pass |
| Networking refuses a port past 65535 (problem shown, Save off); a good port turns Save on and asks first, warning that the app's port changes; Cancel sends nothing (the server keeps its port) | `PhoneAdminConfigTests.testNetworkingRefusesABadPortAndWarnsBeforeCuttingAquariumOff` | UI | pass |
| Branding's sign-in message is changed, read back from the server and on the reopened page, and put back | `PhoneAdminConfigTests.testBrandingSignInMessageChangesReadsBackAndIsRestored` | UI | pass |
| As an administrator not given every library (Books, Music) and without control of other people's sessions: every dashboard page opens, and after each the page doesn't say not an administrator and the rows stay on Account (the 2026-12-05 Libraries bug; fails on the old code) | `PhoneAdminRestrictedTests.testEveryPageKeepsTheDashboardForARestrictedAdministrator` | UI | pass |
| Same account: Scan on a library it isn't given says it can't see the library, and the dashboard stays | `PhoneAdminRestrictedTests.testScanningALibraryNotGivenSaysWhyAndKeepsTheDashboard` | UI | pass |
| Same account: a message to a session says it may not control other people's sessions, nothing is delivered, and the dashboard stays | `PhoneAdminRestrictedTests.testAMessageWithoutRemoteControlSaysWhyAndKeepsTheDashboard` | UI | pass |
| Saving General/Playback/Networking/Live TV on a real server, the restart that follows, a real cut-off, adding and removing tuners and XMLTV guides, discovery, Refresh Guide Data, the folder browser for paths | — | manual | MANUAL.md (Server dashboard, phase 5) |
| First-run intro plan: both paths' order, no download screen without downloads, due once, new vs had-the-app, skip rules, one language, server limits (`Intro`) | IntroTests (shared) | unit | pass 2026-12-12 |
| First-run intro on screen: basic path to the end, advanced path with every control, skip (new and had-the-app), not shown twice, Run Setup Again; an account that cannot transcode is told and linked to Jellyfin's page; each screen's slot holds the animation for its screen and path, held still | PhoneIntroTests | UI | pass 2026-12-12 (standard iPhone) |
| "Transcode Not Available": Settings › Video and Storage, a title's Download and Play-at-a-set-quality menus and the player's Quality card grey out what the server won't convert, keep the original usable, and change back on the open screen when transcoding arrives (and away again); the server's own no-transcoding account reads the same | PhoneTranscodeUnavailableTests | UI | see the run 2026-12-21 |
| The rights store: per account, never carried to another, asked again past the gap, kept across launches, shared with the connection check's `/Users/Me`; effective streaming and download quality with the saved choice kept; which switch a track change needs; Siri's answer | TranscodeAccessTests, TranscodeRightsTests (shared) | unit | pass 2026-12-21 |
| Transcode Not Available on a real server, VoiceOver, audio-only and all-off accounts, Siri | MANUAL (Transcode Not Available) | manual | not checked |
| Intro animations: which screen and path gets which of the ten, the beats of each loop, the still moment, the Hello World languages (order, own script), channel and icon reels, the buffering / hand-over / audio-lag clocks, the debug argument (`-AquariumTestIntroArt run` or seconds), every animation draws at every beat in light and dark (`IntroAnimation`, `IntroAnimationFrame`) | IntroAnimationTests (shared) | unit | pass 2026-12-12 (iPhone, Apple TV, Mac) |
| Intro animations pinned at a moment, and running while the screen still answers taps | PhoneIntroTests.testTheAnimationsCanBePinnedAtAMoment, testTheAnimationsRunWhenAskedAndTheScreenStillAnswers | UI | pass 2026-12-12 (standard iPhone) |
| Intro animations in motion: smoothness, loops closing, Reduce Motion still frame | MANUAL (First-run intro, step 4); `PhoneIntroFilmTests` walks them running for a screen recording, skipped unless asked | manual | recorded in the simulator 2026-12-12; not checked on a device |
| One window: the first is kept, a second is closed (iPad) or shows a page saying where the app is (a Duo, which won't close it), and the app is never drawn in it (`OneWindow`) | PhoneOneWindowTests (the live one on an iPad only) | unit, manual on a Duo | pass 2026-12-19 |
| The page's look, its button, and a film playing on as the second window closes | — | manual | MANUAL.md (The real iPhone Duo: One window) |
| The screen is held on while a video plays on either engine; not paused, failed or on a television (`PlayerModel.keepsScreenOn`) | PhonePlayerAirPlayTests.testTheScreenIsHeldOnWhileAVideoPlays, testAVPlayerHoldsTheScreenOn | unit | pass 2026-12-19 |
| The audio session is activated off the main thread for AVPlayer, waited for on mpv | PhonePlayerAirPlayTests.testOnlyMPVWaitsForTheSession | unit | pass 2026-12-19 |
| Each way up keeps its own held frame; the worst gap in a fade, for the log (`FadeWatch`) | PhonePlayerHeldFrameTests.testEachWayUpKeepsItsOwnFrame, testTheWorstGapInAFade | unit | pass 2026-12-19 |
| A playing download's ten-second save of its place doesn't tell the screens the list changed, so nothing is redrawn under a fade of the controls; the place is still in the list and on disk; a pause, the end and the beat that makes a title watched still tell them (`DownloadManager.noteProgress(quietly:)`; measured on the simulator 2026-12-28: every save cost two or three frames, 43 ms inside a fade, none after) | DownloadQuietBeatTests (shared) | unit, manual on the Duo | pass 2026-12-28 |
| An unchanged playlist for the watch is the same bytes, so it isn't sent again (`WatchLink.comparable`) | WatchPhoneWireTests.testAnUnchangedListIsTheSameBytes | unit | pass 2026-12-19 |
| Sound carried off the picture by a join in a download is put right even when the app was held up as it passed, or was paused just after (`SeamSlip`) | StreamSeamsTests.testALateLookStillCountsTheSeamItPassed, testACorrectionThatCannotBeMadeYetIsStillDue | unit, manual for a long watch | new 2026-12-19 |
| The right to download (2026-12-23; the server's "Allow media downloads" switch was never read): which right each kind of download needs (the file as it is: downloads; a converted one: downloads and video conversion); an account without it queues nothing, restarts nothing and asks the server nothing; Download All Music is refused before the library is read; the right comes back with the server's answer (`TranscodeRights.downloadRefusal`, `DownloadManager.mayDownload`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A title the server gave a new id is still seen as downloaded by the menus, and Delete Download deletes the copy that is here; a film by name and length, an episode by series, season and number; its own state first (`DownloadManager.status(matching:)`, `downloadedId(matching:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A downloaded copy started from a page resumes where the page's item shows it was left when that is newer than anything the record knows, and not when the place here is newer or the page is older than the server's last word (`DownloadManager.resumeSeconds(of:asShownBy:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Whole Series and season downloads are listed by the server at the moment of asking, a season that won't list is named in what the person is told and the rest is queued, and an empty season is not a failure (`DownloadBatch`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A series' or season's count takes in an episode that arrived since it was last counted, keeps what it had when the refetch fails, and is forgotten when the account changes (`DownloadSizes.warm(again:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Deleting the downloaded film that is playing closes the player and tells the server once where it was left; with no start heard by the server the place is owed and sent with the next sync; another download's delete leaves the player alone (`DownloadManager.delete`, `OfflineProgress.end(_:deleted:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Deleting the song that is playing: with no server the next one plays or the player stops cleanly, with a server the same song is asked of the server; the song made ready to follow is let go without disturbing the one playing (`MusicPlayer.downloadWillBeDeleted`) | MusicAccountAndDeleteTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Remove Download on the song that is playing: the mark goes and the music carries on from where it was, from the server | PhoneOnDeviceMusicTests.testRemovingTheSongThatIsPlayingCarriesOnFromTheServer | UI | pass 2026-12-23 (standard iPhone) |
| A downloaded film played from its page plays the copy on the device, a file or a stream package, and asks the server for no stream; a quality or a version asked for by name, a failed copy, and one whose file has gone are streamed; a package that won't open is played from the server from the same place and marked to be made again, or, with no server, says so; it starts at the noted place, the top (asked to, resuming off, or watched to the end) or where it was told | DownloadPlaybackTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A server's answer that comes after a sign-out or a change of account does not sign the old account back in (`JellyfinClient.checkOnline`) | ClientStubTests.testAProbeAnsweredAfterASignOutDoesNotSignBackIn (shared) | unit | pass 2026-12-23 (iPhone) |
| A transfer carried on under a sign-in replaced since (the account signed in again) is turned away with a 401 and starts over at once, in its own place, with no try used up; turned away under the present sign-in it is a try, and waits | DownloadPumpTests.testATransferAskedForUnderAReplacedSignInStartsOverAtOnceInItsPlace, testATransferTurnedAwayUnderThePresentSignInIsATry (shared) | unit | pass 2026-12-23 (iPhone) |
| The watch is told whether the account may download (`PhoneContext.mayDownload`; nothing said until the server has answered) | WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload | unit | pass 2026-12-23 (iPhone) |
| The offline music index is each account's own (2026-12-23; it was one for the device): its own file, one account's stars and counts not shown to the next and back when it returns, a star given offline never sent under another account's name, pages told when it changes hands; the words when a followed playlist's new songs don't fit (`OfflineMusicIndex`) | MusicAccountAndDeleteTests (shared) | unit | pass 2026-12-23 (iPhone) |
| The Shortcuts download says how what it queued stands (running, paused, waiting for Wi-Fi, started behind, waits for the app) and waits a few seconds for a transfer to be handed to the system (`DownloadIntent.standing`, `queuedDialog`, `DownloadManager.waitUntilHandedOver`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A transfer row says why a stream at nothing is not stuck, on iPhone, iPad and now the Mac (`TransferWaitNote`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| "Download Not Available": a film's Download menu and a show's Whole Series list every quality greyed out under the words, tapping queues nothing (Downloads stays empty), Settings › Storage says so and whose switch it is; an account that may download sees none of it | PhoneDownloadPermissionTests | UI | pass 2026-12-23 (standard iPhone) |
| Download to Apple Watch (a watch stood in for, `-AquariumTestWatchPaired YES`): greyed out under "Download Not Available" for an account that may not download, offered to one that may, not drawn with no watch | PhoneWatchMenuTests | UI | pass 2026-12-23 (standard iPhone) |
| Settings › Apple Watch › Kept on the watch: says "Download Not Available" and nothing more can be switched on for an account that may not download; as before for one that may | PhoneWatchKeptTests | UI | pass 2026-12-23 (standard iPhone) |
| The phone's end of the watch's downloads: wants and fetches wait for the account that asked, an unreadable token is not "signed out", nothing starts before the relay session's tasks are known, every background wake is answered, the same short length twice is the file's, a refused account is not fetched for | WatchRelayRepairsTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A really restricted account, Shortcuts with the app behind, a new episode arriving, deleting what plays on hardware, two accounts' offline music, a playlist that doesn't fit | MANUAL (Download menus, the right to download, and deleting what plays) | manual | not checked |
| Auto under a bad line (2026-12-23): an opening too big for the line is stepped down from while it opens; a freeze after a step down is counted, and the next step overtakes the one being lined up; a stream that fails twice is asked a rung down, and Try again is watched like it; two checks that agree bring the quality back up; a next title of a bigger size reaches its own top; a card with no media sources learns them first | AdaptiveQualityTests, AutoQualityScenarioTests, AutoOpeningTests, AutoStallTests, AutoQualityChoiceTests, ThroughputEstimatorTests, PlayerChangeQueueTests (shared) | unit | pass 2026-12-23 (iPhone and iPad simulators) |
| An opening under Auto that is nearly ready (2027-01-02): with the line bringing it in at the film's own rate, short of the usual headroom, it is given the 6 s a new conversion would take before it is given up, and its first short stall is not taken for a line too slow; a line under the film's rate is stepped down from at 8 s as before | `AdaptiveQualityTests` ("An opening that is nearly ready"), `AutoQualityScenarioTests.testAnOpeningNearlyReadyIsNotReopened`, `AutoOpeningTests.testAnOpeningNearlyReadyIsReopenedOnlyOnceItsWaitIsOver`, `ConnectionWatchTests` (shared) | unit | pass 2027-01-02 |
| The numbers Auto shares with the Linux app | AutoSharedNumbersTests (shared; twin of `Linux/tests/unit/auto-shared-numbers.test.ts`) | unit | pass 2026-12-23 (iPhone and iPad simulators) |
| Auto on a real device and a real falling line | MANUAL (Auto quality audit fixes) | manual | not checked |
| Which version to download: what there is to ask (one title, a batch), sizes, qualities and addresses of the version chosen, the choice kept in the queue across a relaunch, on the record, through Retry and starting over, a version gone from the server, no question for one version, music or an account that may not download, a shortcut that names it (`DownloadVersions`) | DownloadVersionTests (shared) | unit | pass 2026-12-24 (iPhone 17) |
| The same on the title's page and in a card's menu with FX Versions: versions first, asked again the next time, the 1080p file comes down and its card says so; none offered to an account that may not download | PhoneDownloadVersionTests | UI | pass 2026-12-24 (iPhone 17) |
| A real library, a show with several versions, Shortcuts asking | MANUAL (Which version to download) | manual | not checked |
| Auto in a group (SyncPlay, SharePlay) is Auto: ticked, not held, and a stall there is still answered with a step down; "ready" waits for a stream still being opened, up to a minute, and 15 s otherwise | GroupAutoQualityTests (shared) | unit | pass 2026-12-24 (iPhone simulator, 4 tests; two fail with Auto held in a group) |
