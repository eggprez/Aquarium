# Apple TV: what is tested, and how

Every Apple TV screen, control and tvOS-only code path, with the test that
covers it. Kinds: **unit** (`AquariumTests/TV/`, run by `TestPlans/Unit`),
**UI** (`AquariumUITests/TV/`, `Tools/run-tests.sh tv`, against the QA server
as `suite-tv`), **manual** (`MANUAL.md`, hardware only).

Status: **pass**, **xfail** (kept with `XCTExpectFailure("bug: …")`, a real
bug), **fail** (fails, not yet understood), **manual**, **untested** (with why).
Status is from the run of 2026-11-13 (see the end of this file), except rows
marked 2026-11-22, which are from that day's run: 153 UI tests, 149 pass, 4 fail (three real Seerr bugs, fixed the same day; then 152 of 153, the one failure an mpv crash in the simulator's Metal driver while playing, which passed on two reruns); 555 unit tests on the Apple TV simulator, all pass.

Regression tests are named after their bug and cite the source in a comment.

## Shell and focus

| Function | Test | Kind | Status |
|---|---|---|---|
| Launch splash plays over the first window, then goes on its own to the app | TVLaunchSplashTests.testSplashPlaysThenRevealsTheApp | UI | pass |
| No splash in a launch that didn't ask (test mode) | TVLaunchSplashTests.testNoSplashUnlessAsked | UI | pass |
| How the splash moves, and whether its start is smooth on a real device; Reduce Motion | — | manual | MANUAL.md (Launch splash) |
| Tab strip: Home, Library, Search, Live TV, Settings, in order; no Music, Books, Downloads, More | `TVShellFocusTests.testTheStripHasFiveTabsInOrder`, `TVShellTests.testStripIsHomeLibrariesSearchLiveTVSettings` | UI, unit | pass |
| Every tab can be entered from the strip and left back to it (focus never lost or trapped) | `TVShellFocusTests.testEveryTabCanBeEnteredAndLeft` | UI | pass |
| Home: Down from the strip reaches the media bar's Play (f3ea7ed; master-fix-list "Down … lands on Refresh") | `TVShellFocusTests.testDownFromTheStripOnHomeReachesThePlayButton` | UI | pass |
| Library opens as its own screen; Menu goes back, not out (AppModel.push) | `TVShellFocusTests.testOpeningALibraryKeepsFocusAndMenuGoesBackNotOut`, `TVShellTests.testALibraryOpensTheSameWay_regressionBackQuitTheApp` | UI, unit | pass |
| Title screen over everything (`detailRoot`), its own stack, Menu pops it | `TVShellTests.testATitleOpensAsItsOwnScreenNotUnderTheStrip`, `testMenuPoppingThePathTrimsTheRoutes`, `testCloseDetailEmptiesEverything`; `TVShellFocusTests.testMenuFromATitlePageReturnsToWhereItCameFrom` | unit, UI | pass |
| Never an offline shell on a TV | `TVShellTests.testNeverAnOfflineShell` | unit | pass |
| A library screen opens with something focused (seen opening with nothing focused) | `TVBrowseTests.testALibraryScreenOpensWithFocus` | UI | see the run |
| Deep links `aquarium://item|play/<id>` (the Top Shelf's way in) | every `launchDetail` / `launchPlaying` test (through `AppModel.handle`) | UI | pass (exercised by 40+ UI tests) |

## Sign-in

| Function | Test | Kind | Status |
|---|---|---|---|
| Server address, connect, password sign-in | `TVSignInTests.testPasswordSignInLandsOnHome` | UI | pass |
| Sign-in shows the one-word wordmark, read as "Aquarium" | `TVSignInTests.testSignInShowsTheWordmark` | UI | pass 2026-11-22 |
| Wrong password message, stays on screen | `TVSignInTests.testAWrongPasswordSaysSoAndStaysPut` | UI | xfail |
| Disabled account refused in plain words | `TVSignInTests.testADisabledAccountIsRefusedInPlainWords` | UI | xfail |
| Public users offered; passwordless user signs straight in, sees only its library, no Live TV | `TVSignInTests.testTheServersPublicUsersAreOffered`, `testAPasswordlessUserSignsStraightInAndSeesOnlyTheirLibrary` | UI | pass |
| Quick Connect: code shown, approved from another device, signs in | `TVSignInTests.testQuickConnectSignsInOnceApprovedElsewhere` | UI | pass |
| "Who's watching?" household of the Apple TV's users (`Keychain.Household`) | `TVDeviceTests.testTheHouseholdOffersOnlyOtherUsersAccounts`, `testTestModeKeepsTheHouseholdOutOfTheSharedKeychain`; second tvOS user in `MANUAL.md` §5 | unit, manual | pass |
| Device name sent to the server | `TVDeviceTests.testTheServerSeesAnAppleTV` | unit | pass |
| A plain-http server is marked HTTP, with the warning and the server's version | `TVSignInServerTests.testAPlainHTTPServerIsMarkedAndWarnedAbout` | UI | pass 2026-11-22 |
| "Use a different server" goes back to the address | `TVSignInServerTests.testUseADifferentServerGoesBackToTheAddress` | UI | pass 2026-11-22 |
| Sign out (dialog, back to sign-in) | `TVSettingsTests.testSignOutReturnsToTheSignInScreen`, `testSignOutDialogNamesTheAccount` | UI | xfail (1), pass (1) |

## Home

| Function | Test | Kind | Status |
|---|---|---|---|
| Rows: Continue Watching, Next Up, My Media, Latest per library, no music rows | `TVHomeTests.testRowsMatchTheBaseline` | UI | pass |
| Logo and wordmark in the top left corner, on the tab strip's line beside it (2026-12-16) | `TVHomeTests.testLogoAndWordmarkSitTopLeftOnTheTabStripsLine`; `TVTitleSafeTests.testTheTopRowSitsInsideTheStripsBand` | UI, unit | pass 2026-12-16 |
| Media bar: Play and Details on every page | `TVHomeTests.testTheMediaBarHasPlayAndDetailsForTheTitleShown` | UI | pass |
| Media bar Details opens the title; Play plays | `TVHomeTests.testDetailsOpensTheTitleOnTheBar`, `testPlayOnTheBarPlaysThatTitle` | UI | pass |
| Continue Watching resumes at the server's position | `TVHomeTests.testContinueWatchingResumesWhereItStopped` | UI | pass |
| Card press-and-hold menu; Mark Watched reaches the server | `TVHomeTests.testHoldingACardOpensItsMenu`, `testMarkWatchedFromTheCardMenuReachesTheServer` | UI | pass |
| Next Up card opens the season on its episode | `TVHomeTests.testNextUpCardOpensTheSeasonOnItsEpisode`, `TVShellTests.testNextUpOpensTheShowWithTheSeasonOnTopAndTheEpisodePicked` | UI, unit | pass |
| Refresh: a spinner in the top right while Home reloads, gone once it lands; no Refresh button, Down from the strip goes to Play (2026-12-16) | `TVHomeTests.testRefreshIsASpinnerNotAButton` | UI | pass 2026-12-16 |
| Title page: picture edge to edge and up to the top, title and controls inside the title-safe area (2026-12-16) | `TVDetailMoreTests.testTheTitlesPictureRunsEdgeToEdgeAndItsTextStaysTitleSafe`; `TVTitleSafeTests` | UI, unit | pass 2026-12-16 |
| Setting names and descriptions stay short: every description two short sentences at most, every name fits a row, one name for iCloud sync | SettingsCopyTests | unit | pass 2026-12-04 |
| Hide movies / TV shows in Continue Watching | `TVSettingsTests.testHideContinueWatchingSplitsMoviesFromShows` | UI | pass 2026-12-06 |
| Card menu: Add to Favorites reaches the server | `TVCardMenuTests.testAddToFavoritesFromTheCardMenuReachesTheServer` | UI | pass 2026-11-22 |
| Card menu: Play from Beginning ignores the resume point (offered only when started) | `TVCardMenuTests.testPlayFromBeginningIgnoresTheResumePoint` | UI | pass 2026-11-22 |
| Card menu: Go to Show, Go to Season, Episode Details on a Next Up card | `TVCardMenuTests.testGoToShowFromAnEpisodeCardOpensTheShow`, `testGoToSeasonFromAnEpisodeCardOpensTheSeason`, `testANextUpCardOffersTheEpisodesOwnPage` | UI | pass 2026-11-22 |
| Card menu: Add Show to Next Up asks first (Menu leaves the server alone); the Next Up row offers Remove, not Add | `TVCardMenuTests.testAddShowToNextUpAsksAndMenuLeavesItAlone`, `testTheNextUpRowsMenuOffersRemovalAndNotAdding` | UI | pass 2026-11-22 |
| Card menu: Remove from Next Up and the two Add answers carried out | not automated: each changes the suite's Next Up baseline that `TVHomeTests` reads; the shared logic is in `NextUpRemovalTests`/`NextUpTargetTests` (unit); `MANUAL.md` §6 | manual |

## Libraries, collections, search

| Function | Test | Kind | Status |
|---|---|---|---|
| Library tab lists the video libraries, no Music or Books | `TVBrowseTests.testLibraryTabListsTheVideoLibrariesOnly` | UI | pass |
| A library's grid opens a title; Menu returns focus to the card | `TVBrowseTests.testAFilmLibraryGridOpensATitle` | UI | pass |
| The grid loads every page (17206fe, stalled at 60) | `TVBrowseTests.testTheGridKeepsPagingPastTheFirstPage` | UI | pass |
| Collections | `TVBrowseTests.testCollectionsOpenAndListTheirTitles` | UI | xfail |
| Photo folders (master-fix-list "Folder tiles open an empty page") | `TVBrowseTests.testFolderOfPhotosOpensItsContents` | UI | xfail |
| Search: field, keyboard, results, Unicode, nothing found | `TVBrowseTests.testSearchFindsTheLongFixtures`, `testSearchFindsAUnicodeTitle`, `testSearchWithNoMatchSaysSo` | UI | pass |
| Search offers no music on a TV | `TVBrowseTests.testSearchOffersNoMusicOnTheTV` | UI | pass |
| Search for a person, by name | not written: no person fixture that Search is known to return on the TV (the cast path is `testCastLeadsToAPersonPage`, xfail) | untested |

## Requests through Seerr (TVRequestsTests)

Against the stand-in Seerr server (TESTING.md). Run 2026-11-16: 4 pass.

| Function | Test | Kind | Status |
|---|---|---|---|
| Search with Seerr slower than the library: blank cards hold Seerr's row, "No matches" waits for it (shared `SeerrSearchSection`) | — (PhoneRequestsTests.testSeerrsRowHoldsBlankCardsUntilItAnswers on iPhone) | not run here | new 2026-12-12, built not tested on this platform |
| No Requests tab without Seerr | TVRequestsTests.testNoRequestsTabWithoutSeerr | UI | pass |
| Requests tab: a request's row reachable with the remote, opens its page with focus | TVRequestsTests.testTheRequestsTabListsRequestsAndThingsToAskFor | UI | pass |
| A film asked for with the remote from a browse row | TVRequestsTests.testAFilmIsAskedForWithTheRemote | UI | pass |
| Search offers what the library lacks, reachable with the remote | TVRequestsTests.testSearchOffersWhatTheLibraryLacks | UI | pass |
| The Seerr tab: each browse row a placeholder until it lands, the foot credits Seerr and TMDB, focus kept | TVRequestsTests.testRowsShowTheyAreLoadingAndThePageCreditsSeerrAndTMDB | UI | pass 2026-11-19 |
| Where each request stands on its row (Waiting for approval, On its way) | `TVRequestsMoreTests.testEachRequestsRowSaysWhereItStands` | UI | pass 2026-11-22 |
| A pending request taken back with the remote, through "Cancel this request?" | `TVRequestsMoreTests.testARequestIsTakenBackWithTheRemote` | UI | pass 2026-11-22 |
| A show's missing seasons offered on its page; the request page ticks them and asks for 3 and 4 | `TVRequestsMoreTests.testAShowsMissingSeasonsAreOfferedOnItsPageAndAskedFor` | UI | pass 2026-11-22, after the fix: the banner is a focus region, so Down from the seasons reaches Request… |
| "Like This, Not in Your Library" under a film, reachable, opens a request page | `TVRequestsMoreTests.testAFilmsPageOffersLikeThisFromSeerr` | UI | pass 2026-11-22, after the fix: the request page's first button takes focus when it arrives |
| Settings → Account: the Seerr rows while connected, Disconnect takes the tab away | `TVRequestsSettingsTests.testAConnectedSeerrShowsItsRowsAndDisconnectTakesTheTabAway` | UI | pass 2026-11-22, after the fix: Account is pushed by value and its Seerr row takes focus back after the strip rebuilds |
| The Connect form opens; Menu leaves it unconnected | `TVRequestsSettingsTests.testTheConnectFormOpensAndMenuLeavesItUnconnected` | UI | pass 2026-11-22 |
| Connecting in Settings with the on-screen keyboard, the plain-http warning, the tab appears | `TVRequestsSettingsTests.testConnectingFromSettingsWithTheKeyboardAddsTheSeerrTab` (stand-in server); a real Seerr in `MANUAL.md` | UI, manual | pass 2026-11-22, after the same fix |
| Posters off notice, an expired session renewed, Reconnect | not written for the TV (covered on the iPhone: `PhoneRequestsTests`; same `SeerrClient`) | untested here |

Seen, not fixed: after Request is pressed the button goes and focus moves up to
the tab strip rather than to Cancel Request.

## Title pages

| Function | Test | Kind | Status |
|---|---|---|---|
| Film page: title, overview, facts, Play first, cast reachable and back up (faa8a89) | `TVBrowseTests.testAFilmPageHasEverythingAndFocusStartsOnPlay` | UI | pass |
| Quality dialog: rungs, Cancel, plays at the rung | `TVBrowseTests.testQualityDialogListsTheRungsAndCancels`, `testQualityDialogPlaysAtTheChosenRung` | UI | pass |
| Quality and Favorite are symbols alone on a title page, still named for VoiceOver (2026-12-12) | `TVBrowseTests.testAFilmPageHasEverythingAndFocusStartsOnPlay` | UI | pass 2026-12-12 |
| Favourite and Watched reach the server | `TVBrowseTests.testFavoriteAndWatchedReachTheServer` | UI | pass |
| Versions (master-fix-list "Multiple versions not selectable") | `TVBrowseTests.testVersionsCanBeChosen` | UI | xfail |
| Local trailer plays | `TVBrowseTests.testTrailerButtonOnAFilmWithLocalTrailersPlaysOne` | UI | pass |
| YouTube scheme declared; YouTube-only trailer hidden without the app (master-fix-list "Trailer button … tvOS cannot open") | `TVShellTests.testTheYouTubeSchemeIsDeclared`, `testAYouTubeOnlyTrailerIsHiddenWithoutTheYouTubeApp`, `testYouTubeIdsAreReadFromEveryShape`, `testOnlyWebAddressesCountAsRemoteTrailers`, `testALocalTrailerAlwaysShowsTheButton` | unit | xfail (2), pass (3) |
| Show page opens on Play; Down starts the seasons at the first (e565adf, a2aa13b); season page; back | `TVBrowseTests.testAShowOpensOnPlayAndDownStartsTheSeasonsAtTheFirst` | UI | pass |
| Play on a show plays its next episode | `TVBrowseTests.testPlayOnAShowStartsItsNextEpisode` | UI | pass |
| Episode page and breadcrumbs; double episode | `TVBrowseTests.testAnEpisodePage`, `testDoubleEpisodeAndAMissingNumberAreShownAsTheyAre` | UI | pass |
| Person page from the cast | `TVBrowseTests.testCastLeadsToAPersonPage` | UI | xfail |
| A show's Add to Next Up asks first; no Mark watched on a show | `TVDetailMoreTests.testAShowsAddToNextUpAsksAndMenuLeavesItAlone` | UI | pass 2026-11-22 |
| More Like This reached with the remote, opens a title, Menu comes back | `TVDetailMoreTests.testMoreLikeThisIsReachedWithTheRemoteAndOpensATitle` | UI | pass 2026-11-22 |
| Blocked title in plain words (fix-status "Blocked title raw error") | `TVBrowseTests.testABlockedTitleSaysSoInPlainWords` | UI | xfail |

## The player (mpv)

| Function | Test | Kind | Status |
|---|---|---|---|
| Remote press → event mapping (`RemoteInputView`); Menu passed up | `TVRemoteInputTests` (22 tests) | unit | pass |
| Driver decisions: Menu's steps, centre click, Down, swipes, scrub rate and clamp, return point, Sync tab over the clip (`RemoteRules`) | `TVRemoteInputTests` | unit | pass |
| Engine is mpv whatever is asked; Auto transcodes, Original direct plays an MP4 (2026-12-16) | `TVPlayerTests.testTheTVPlaysThroughMPVEvenWhenAppleIsAsked`, `TVQualityEngineTests.testEverythingIsMPVWhateverIsAsked`, `testTheModelChoosesMPVForAFilmEvenWithTheAppleSetting`, `testThisBuildIsTheAppleTVAndHasMPV`, `testFullQualityRenderingOnMains` | UI, unit | pass |
| mpv device profile (direct play everything, rung caps, surround, keyframe segments) | `TVQualityEngineTests.testMPVProfile*` | unit | pass |
| Play/pause button and centre click | `TVPlayerTests.testPlayPauseButtonAndCentreClick` | UI | pass |
| Edge clicks skip, running total | `TVPlayerTests.testEdgeClicksSkipAndCountUp` | UI | pass |
| Paused swipe scrub, click jumps, Menu returns | `TVPlayerTests.testPausedSwipeScrubsAndMenuGoesBackToTheReturnPoint` | UI | pass |
| A swipe while playing moves nothing (17206fe) | `TVPlayerTests.testASwipeWhilePlayingMovesNothing` | UI | pass |
| Down over a waiting scrub doesn't open the panel (f6b43c9) | `TVPlayerTests.testDownWhileScrubbingDoesNotOpenThePanel` | UI | pass |
| Menu: panel, then bar, then out | `TVPlayerTests.testMenuStepsBackPanelThenBarThenOut` | UI | pass |
| Swipe-down panel: tabs for a film, focus along tabs and into cards, Menu from card to tab | `TVPlayerTests.testSwipeDownOpensInfoWithAFilmsTabs` | UI | pass |
| Swipe up from the tabs closes the panel | `TVPlayerTests.testSwipeUpFromTheTabsPutsThePanelAway` | UI | pass |
| Info tab: title, stream line (engine), chapter | `TVPlayerTests.testInfoNamesTheFileTheChapterAndHDRRange` | UI | pass |
| Info tab: runtime line of facts | `TVPanelFactsTests` (2) | unit | see the run |
| Info tab: no sleep timer (removed 2026-11-26) | `TVPlayerInfoTabTests.testInfoHasNoSleepTimer` | UI | pass 2026-11-26 |
| Info tab: Autoplay switch only on an episode with a next one; Off stops the next starting | `TVPlayerInfoTabTests.testAFilmHasNoAutoplaySwitch`, `testAutoplayOffInInfoStopsTheNextEpisodeStarting` | UI | pass 2026-11-22 |
| Audio tracks: every one listed, choosing one reaches the server (jellyfin-track-index-needs-source-id.md) | `TVPlayerTests.testEveryAudioTrackIsListedAndOneCanBeChosen` | UI | pass |
| Every subtitle kind listed; no row claims a server burn-in or a reopen, the reopen note at most once (master-fix-list; fixed 2026-11-28) | `TVPlayerTests.testEverySubtitleKindIsListedAndNoneClaimsTheServerDrawsIt` | UI | pass 2026-11-28 |
| PGS stays DirectPlay on mpv once Original is picked; ASS, WebVTT, VobSub each shown | `TVPlayerTests.testAPictureSubtitleStaysDirectPlayOnMPV`, `testAnASSAndAWebVTTAndAVobSubTrackCanEachBeShown` | UI | pass |
| Sidecar subtitles | `TVPlayerTests.testSidecarSubtitlesAreListed` | UI | pass |
| Forced subtitles on by themselves for foreign audio (hls-subtitle-timing.md) | `TVPlayerTests.testForcedSubtitlesComeOnByThemselvesForForeignAudio` | UI | pass |
| Quality tab: Auto first and ticked, the quality playing badged "Auto" and never Original (2026-12-16), a rung transcodes and is kept, same place kept (f6b43c9) | `TVPlayerTests.testQualityTabOpensOnAutoAndPickingARungTranscodesAndKeepsIt` | UI | pass 2026-11-26 |
| Quality change while paused stays paused (qa-2026-11-11 B2) | `TVPlayerTests.testAQualityChangeWhilePausedStaysPaused` | UI | pass |
| Reopens don't add plays (master-fix-list "Every stream reopen adds to PlayCount") | `TVPlayerTests.testAReopenDoesNotAddToThePlayCount` | UI | xfail |
| Speed tab | `TVPlayerTests.testSpeedTabChangesTheRate` | UI | pass |
| No Picture tab (removed 2026-11-26; the picture rows are in Settings) | `TVPlayerTests.testSwipeDownOpensInfoWithAFilmsTabs` | UI | pass 2026-11-26 |
| Skip Intro | `TVPlayerTests.testSkipIntroAppearsAndSkipsTheIntro` | UI | pass |
| Skip button stays at the controls-up height; quality signal meter at the top left (2026-12-16) | QualityMeterTests (shared) | unit | unit pass; look not checked on a TV (MANUAL) |
| Skip Credits leaves the title at the first press, however long the credits (2027-01-01) | `PauseRulesTests` (shared), `TVPlayerTests.testSkipCreditsGoesToTheNextEpisodeAtOnePress` | unit, UI | pass 2027-01-01 (simulator) |
| A player closed and opened again never shows the last picture (2027-01-01) | `PauseRulesTests.testAClosedPlayerLeavesNoLayerWithItsPictureOn` (shared); the look: `MANUAL.md` | unit, manual | pass 2027-01-01 (simulator) |
| A stream's encode is stopped only once the player has let go of it (2027-01-01) | `StaleReadAheadTests.testTheEncodeBeforeIsStoppedOnlyOnceThePlayerHasLetGoOfIt` (shared) | unit | pass 2027-01-01 (simulator) |
| Skip Credits (qa-2026-11-11 B3) | `TVPlayerTests.testSkipCreditsAppearsAtTheOutro` | UI | pass |
| Skip Intro and Skip Credits sit just above the scrubber, at its right-hand end (2026-12-31) | `SkipLiftTests` (shared), `TVPlayerTests.testSkipIntroStaysPutWhenTheBarComesUpAndGoes`, `testSkipCreditsAppearsAtTheOutro` | unit, UI | pass 2026-12-31 |
| Up Next card plays the next episode, with no remote hint on it; Menu stops autoplay | `TVPlayerTests.testUpNextCardPlaysTheNextEpisode`, `testMenuOnTheUpNextCardStopsAutoplay` | UI | changed 2026-12-05 |
| Resume position reported to the server (qa-server-short-title-resume.md) | `TVPlayerTests.testResumeIsReportedToTheServer` | UI | pass |
| Match Frame Rate asks nothing when off | `TVDeviceTests.testFrameRateMatchingAsksNothingWhereTheSettingIsOff`; real switching `MANUAL.md` §2 | unit, manual | pass |
| Screensaver held off while playing (bffc9e7) | `MANUAL.md` §2 | manual | manual |
| Siri Remote touch surface feel, edge vs swipe, 1st/2nd-gen remotes | `MANUAL.md` §1 | manual | manual |
| HDR10, HLG, Dolby Vision, AV1 on hardware | `MANUAL.md` §2 | manual | manual |
| HDMI audio formats, downmix | `MANUAL.md` §3 | manual | manual |

## Auto quality on the TV

| Function | Test | Kind | Status |
|---|---|---|---|
| Auto steers the TV when it is the TV's choice, and a kept rung is never stepped | `TVQualityEngineTests.testAutoSteersTheTVsStreamsWhenItIsTheTVsChoice` | unit | pass 2026-11-26 |
| Auto is this device's, never synced (5095d5e) | `TVQualityEngineTests.testAutoIsThisDevicesAndNeverSynced_regression5095d5e`, `PhoneSettingsRulesTests.testDeviceSettingsStayOnTheDevice` | unit | pass 2026-11-26 |
| Opening quality: Original under Auto, the rung otherwise | `TVQualityEngineTests.testOpeningQualityIsOriginalUnderAutoAndTheRungOtherwise` | unit | pass 2026-11-26 |
| The quality is this device's, not synced | `TVQualityEngineTests.testTheQualityIsThisDevicesNotSynced` | unit | pass |
| Speed check always on under Auto, never for a kept rung; never on battery | `TVQualityEngineTests.testTheSpeedCheckIsAlwaysOnUnderAutoWithNoRowForIt`, `testTheTVIsNeverOnABattery` | unit | pass 2026-11-26 |
| Choosing in the player is kept and decides who steers | `TVQualityEngineTests.testChoosingInThePlayerIsKeptAndDecidesWhoSteers` | unit | pass 2026-11-26 |
| The Settings row is Auto or the kept rung | `TVQualityEngineTests.testTheSettingsRowIsAutoOrTheKeptRung` | unit | pass 2026-11-26 |
| A new Apple TV starts on Auto; one already set up keeps its rung; settled once | `TVQualityEngineTests.testANewAppleTVStartsOnAuto`, `testAnAppleTVAlreadySetUpKeepsItsRung`, `testTheChoiceIsSettledOnceAndAutoPickedLaterSticks` | unit | pass 2026-11-26 |
| Auto at the top of Settings' list and first in the panel, ticked on a new TV | `TVSettingsTests.testDefaultQualityListsEveryRungAndKeepsTheChoice`, `TVPlayerTests.testQualityTabOpensOnAutoAndPickingARungTranscodesAndKeepsIt` | UI | pass 2026-11-26 |
| Paused, Auto's change waits for play and is made on the clock after it (2026-12-11) | scripted run: 40 → 4 Mbps, paused as the change began, held 60 s, changed 10 s after play; no automatic test of the mpv side | scripted | pass 2026-12-11 (sim) |
| Auto picked in the panel over a kept rung is ticked and keeps the stream playing; it climbs in its own time (2026-12-11; it went straight to the original) | `TVPlayerTests.testChoosingAutoInThePlayerKeepsTheStreamPlaying`, `AutoQualityChoiceTests` (shared) | UI, unit | pass 2026-12-11 |
| The climb's checks are on under Auto with no row; an idle mpv reads no line and isn't fetching (1.7) | `TVQualityEngineTests.testTheClimbsChecksAreOnWithNoRowForThemEither`, `testAnIdleMPVReadsNoLineAndIsNotFetching` | unit | pass 2026-12-01 |
| Under Auto no second check is asked for while a climb is being made (48 repeats in one change on the TV sim, 2026-12-10) | `AdaptiveQualityTests.testWhileAClimbIsBeingMadeNoOtherCheckIsWanted` | unit | pass 2026-12-10 |
| A quality change under Auto is made between two mpv players: the new stream opens on a second handle behind the picture, is started as the picture reaches it, and takes over with no stop; the sound has a short gap (one audio output at a time) | `TVQualityEngineTests.testAQualityChangeIsMadeBetweenTwoPlayersOnTheAppleTV`, `testWithNothingPlayingAHandOverAsksForAnOrdinaryLoad`, `testTheSecondPlayerDrawsIntoAClearLayerOfItsOwnAndHoldsNoAudioOutput`, `testTheNewStreamIsOnlyMovedWithinWhatItCanReachWithoutAFetch`, `testTheCachesSizeIsReadFromTheTuning`; the change itself scripted 2026-12-11 on the Apple TV sim, 40 → 4 Mbps, QA Show S01E04: asked with 31 s in hand, no stall, the two streams 62 ms apart at the change, frames checked one by one. Scripted again 2026-12-11 evening on the 25 min S01E21: the climb back to the original changed with the streams 1 ms apart and no stall; paused during the wait, the change is made paused and play resumes on the new stream; a skip during the wait gives it up for an ordinary reload; with the line cut to 2.8 Mbps the old stream ran out, stood 6 s on its last frame and the new one started there; at 1.5 Mbps (under the rung asked for) the wait gave up after 45 s and reloaded. The colour change at the swap in the sim follows the decoder (the sim refuses VideoToolbox for the 1080p original and decodes it in software), not the swap. `MANUAL.md` §2 for a real Apple TV (sound, 4K/HDR, two decoders) | unit, scripted, manual | unit pass 2026-12-11 (Apple TV sim); scripted pass 2026-12-11 (Apple TV sim); real hardware not run |
| An engine slow to line up is told sooner (`AdaptiveQuality.handOverRunway`, 40 s for mpv); mpv reads the line while a file's cache is well short of full, not only under 15 s | `AdaptiveQualityTests.testAnEngineSlowToLineUpIsGivenMoreOfTheReadAheadToDoItIn` (shared) | unit | pass 2026-12-11 (Mac, Apple TV sim) |
| A step down's notice goes by where the change is really made, not over missed tries (33 s, 2026-12-12); a change made at once is announced at once | `BitrateNoticeTimingTests.testAChangePutOffIsAnnouncedBeforeWhereItIsMade`, `testAChangeMadeAtOnceIsAnnouncedAtOnce` (shared) | unit | pass 2026-12-12 (Apple TV sim) |
| The original file picked by hand on a line too slow for it: a small orange signal meter with a "!" at the top left, no words, gone by itself; none on a fast line, on Auto, a download or live TV; the quality is never changed, and the worded "can't keep up" card stays away (2027-01-01) | TVSlowConnectionTests (switch proxy), ConnectionWatchTests, SlowLineWarningTests | UI, unit | pass 2027-01-01 (Apple TV sim) |
| Auto is transcode-only (2026-12-15): its best is the transcode at the file's own size; it never opens at or climbs to the original | `AutoTranscodeOnlyTests` (shared) | unit | see latest report |
| A climb that fails goes back to the rung it left, not the rung between, and the climb is held under the rung that failed, not at the rung gone back to (2026-12-31; a real Apple TV went 1440p → 4K → 720p → 4K → 480p). Any other rung is still sized by the line's reading where that is lower | `AutoHeavyTopTests` (shared): `testAClimbThatStallsGoesBackToTheRungItLeftAndNotTheRungBetween`, `testAnOrdinaryRungThatFailsIsStillSizedByALineThatFellFurther`, `testTheClimbIsHeldUnderTheRungThatFailedAndNotAtTheRungGoneBackTo`, `testAfterTheHoldTheRungThatFailedMayBeTriedAgain`, `testAClimbThatCouldNotBeLinedUpIsHeldUnderTheRungTried`, `testAStreamThatFailedJustAfterAClimbGoesBackToo`; `AdaptiveQualityTests` (three changed to match) | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| A top that takes more than its rung (the copy of a heavy file's picture, `Quality.autoTopNeed`): climbed to only on the longer speed test (eight seconds, the slowest of its downloads, `SpeedCheck.sustainedRead`), a short check goes as far as the rung under it; failing, it goes back to the rung it left whatever trickled in, and is given up for the rest of the film (also when it gives ground within three minutes of opening, or could not be lined up); the file itself stalling under Auto does not step down to a copy of the same weight; a longer test that falls short holds the top off ten minutes so it is not timed again every two | `AutoHeavyTopTests` (shared), `AutoTranscodeOnlyTests.testAClimbToAHeavyTopWaitsForALineThatCarriesIt` | unit; scripted 2027-01-01 on the Apple TV sim, QA Show S01E22 (79 Mbps 4K HDR) through a private proxy that sends 80 MB at full speed and then 60 Mbps: the short check read 21 Gbps, the longer one 60.7 Mbps, and Auto climbed 720p → 1440p and not to the 4K copy | unit pass 2027-01-01 (iPhone and Apple TV sims); real Apple TV not run (`TV/MANUAL.md`, "A heavy 4K film under Auto") |
| An HDR title that Auto has shown as the server's SDR conversion is kept to SDR for the rest of it (2027-01-01; asked for after a real Apple TV changed colour at each move across its top). Every stream Auto asks for afterwards carries the SDR-only condition (`DeviceProfile.sdrOnlyCondition`, `PlayerModel.keepsSDR`), so its top is the server's conversion at the rung's own bitrate and not the copy of the file's picture, and is an ordinary rung to the policy (`AdaptiveQuality.topTakesItsRung`: a short check climbs to it, a failed climb is held and not given up for the title). Unchanged: an HDR title that stays at its top, an SDR title, a quality picked by hand, Live TV, Auto off. Another title, a fresh start and a hand pick clear it | `AutoKeepsSDRTests` (shared), 34 tests: what counts as HDR (`Quality.isHDR`) and as a conversion (`Quality.autoConverts`), when the condition is asked for, the PlaybackInfo bodies (88.8 Mbps and no condition at an HDR top; 20 Mbps with it on a step down; 36 Mbps with it once kept), both device profiles, the resets, and the policy's treatment of the top | unit; scripted | unit pass 2027-01-01 (iPhone and Apple TV sims); scripted pass 2027-01-01 on the Apple TV sim against the QA server (S01E22, HDR10, 79 Mbps, through a proxy held to 55 Mbps and then opened): opened as the copy (`FFmpeg.DirectStream`, video copied), Auto stepped down to 1440p (`FFmpeg.Transcode`, bt709), the log said "kept to SDR for the rest of it", and seven minutes later Auto climbed to 4K as a conversion (`FFmpeg.Transcode`, `-b:v 35360000`, bt709), one server start. The QA server converts with VideoToolbox; the real server (CUDA) and a real Apple TV not run (`TV/MANUAL.md`, "A heavy 4K film under Auto") |
| A step down that the read-ahead's fall asks for is sized by the fall from one lump to the next where the stream arrives a segment at a time (`AdaptiveQuality.fallBetweenLumps`), and the engine's own reading is left out of that sum; a lump that is overdue is a line that has changed, and the fall is read as it stands. (2027-01-01: a 76 Mbps stream on a steady 55 Mbps line went 4K → 480p, sized by a twentieth of the stream, because between two whole segments the read-ahead falls a second a second.) The "auto move: down" log line says which figure sized the step (`Decision.sizing`) | `AutoLumpyArrivalTests` (shared): `testASteadyLineTwoThirdsOfAHeavyFilmStepsDownOneRungAndNotFive`, `testAReadingOfOneSegmentDoesNotSizeAStepTheLumpsHaveMeasured`, `testTheSameFilmOnALineThatAllButDiesStillGoesAllTheWayDown`, `testWithNoReadingALineCarryingHalfIsSizedAtHalfAndNotATwentieth`, `testWithNoReadingALineThatDiesIsStillSizedByTheFallItself`, `testAReadAheadThatFallsSmoothlyIsReadAsItAlwaysWas` | unit; scripted | unit pass 2027-01-01 (iPhone and Apple TV sims) (three of the six fail with the rule switched off); scripted pass 2027-01-01 on the Apple TV sim, three runs at a steady 55 Mbps: 4K → 1440p sized by 53 to 54 Mbps (before: 4K → 480p sized by 3.8 Mbps). Real Apple TV not run (`TV/MANUAL.md`) |
| The read-ahead rules by what the stream weighs (2027-01-01): where mpv's cache is a size in bytes that holds only a few seconds of a heavy film, "low" and "healthy" are shares of what it can hold (`PlaybackEngine.runwayCap`), so a full small cache is neither stuck low nor short of playing cleanly, while the same seconds in a cache with room still are; the end of the film in hand is not a read-ahead running down | `AutoReadAheadByWeightTests` (shared): `testAFullSmallCacheIsNotAReadAheadStuckLow`, `testTheSameSecondsWithRoomForMoreAreStuckLow`, `testASmallCacheNearlyEmptyIsStillLow`, `testAFullSmallCacheCountsAsPlayingCleanly`, `testTheEndOfTheFilmInHandIsNotAReadAheadRunningDown`, `testTheSameReadAheadMidFilmStillStepsDown` | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| mpv's cache grows to hold thirty seconds of the stream playing, to 400 MiB at most (`MPVEngine.Tuning.grown`; 150 MiB is fourteen seconds of an 87 Mbps film), is the tuning's again with every stream opened, and a cache full by its bytes gives no reading of the line | `AutoReadAheadByWeightTests` (shared): `testACacheThatHoldsTwelveSecondsGrowsToHoldThirty`, `testItGrowsNoFurtherThanTheMost`, `testACacheWithSecondsEnoughIsLeftAlone`, `testALineStillFillingItSaysNothingOfItsSize`, `testItDoesNotGrowByASliver`, `testAPhonesCacheStaysAsItIs`, `testHowMuchOfAStreamACacheHolds`; the engine side (setting mpv's option, the reading) has no automatic test | unit; scripted | unit pass 2027-01-01; scripted pass 2027-01-01 on the Apple TV sim: S01E22 (79 Mbps) grew 150 → 308 → 352 MiB, and its last 80 s played to the end with no step down (the same stretch stepped down "Connection slowed" before). Memory on a real Apple TV: `TV/MANUAL.md` |
| A master playlist that lists the same stream again (Jellyfin after a copy of an HDR picture: the copy, then SDR encodes at the same size and rate) is followed to the first, so the copy is opened from a playlist cut to its place: one server start, not two | `PlaylistFromPlaceTests.testTheSameStreamOfferedAgainIsFollowedToTheFirst`, `testStreamsOfDifferentSizeOrRateAreAChoice`, `testAnAttributeIsReadPastTheCommasInAQuotedOne` (shared) | unit; scripted 2027-01-01 on the Apple TV sim: S01E22's 4K copy opened at 30 s from a playlist beginning at 18 s, first frame 2 s after the open | pass 2027-01-01 (iPhone and Apple TV sims) |
| The hand-over's new stream is opened from a playlist cut to its place too (2027-01-01; it was opened whole, two server starts, six of the ten seconds a climb to the 4K copy took to line up on a real Apple TV); the engine keeps the cut's start after the change, so the length shown is the film's and a skip back past it reopens the new stream, not the old | no automatic test of the mpv side (two live handles and a server); the cut itself is `PlaylistFromPlaceTests`; scripted on the Apple TV sim, see the status column | scripted, manual | scripted pass 2027-01-01 on the Apple TV sim (S01E22, 720p → 1440p lined up in 3.4 s and 1440p → the 4K copy in 1.3 s, each from a cut playlist, pictures 42 ms apart at the change; it was 6–7.5 s opened whole); a skip back past the cut not run; a real Apple TV: `TV/MANUAL.md`, "A heavy 4K film under Auto" |
| A read-ahead the player threw away, and one wait reported twice, don't give the original up (demo server, 2026-12-11) | `AdaptiveQualityTests.testAReadAheadThrownAwayIsNotASlowLine`, `testAStallReportedTwiceIsOneStall` (shared) | unit | pass 2026-12-12 (Apple TV sim) |
| A title Auto opened is not given the 90 s a picked quality is before it may step down (2026-12-11) | `AdaptiveQualityTests.testAStreamAutoPickedIsNotGivenTheTimeAPickIs` (shared) | unit | pass 2026-12-12 (Apple TV sim) |
| After a slow spell a climb waits ten minutes, not fifteen (`ThroughputEstimator.sparseSpan`); speed checks' own answers are still kept fifteen, which is what stops a swinging line flapping; a check that found room but was held back by the spell asks again every two minutes, so the climb comes as the spell is forgotten | `ThroughputEstimatorTests.testWithFewReadingsLatelyItLooksBackFurther`, `testWhatSpeedChecksFoundIsRememberedLongerThanASlowSpell`, `AdaptiveQualityTests.testACheckHeldBackOnlyByAnEarlierSlowSpellAsksAgainSoon`, `AutoQualityScenarioTests` (all shared); scripted 2026-12-11 on the Apple TV sim, 40 → 4 → 40 Mbps: climbed 11 min 27 s after the line came back (before the two-minute re-check the next check was due at 15 min) | unit, scripted | pass 2026-12-11 (Mac, iPhone sim, Apple TV sim) |
| Auto stepping down on a slow line (and early, 1.7) and climbing back | not automated: needs a throttle proxy; the policy is `AdaptiveQualityTests` and `AutoQualityScenarioTests` (unit, shared, mpv's 20 s read-ahead simulated); `MANUAL.md` §2 | manual; scripted run 2026-12-01 on the Apple TV 4K sim through a private proxy, 10 min each at 10 ±25%, 14 ±25% and 3–40 Mbps lurches: opened at 720p from an accurate check, no switches, no mid-play stalls |
| Pause rules: reopen after a sleep, a 10-minute pause or an unanswered transcode; keep-alive inside Jellyfin's minute; early end vs missing tail | PauseRulesTests (shared) | unit | pass 2026-11-28 |
| Original download of a source that must be encoded keeps its size (`DownloadQualities.encodeOfOriginal`) | QAPortFixesTests (shared) | unit | pass 2026-11-28 |
| mpv end of file short of the length is a lost connection (`StreamEnd.stoppedShort`) | QAPortFixesTests (shared) | unit | pass 2026-11-28 |
| Server chapters become the player's list when streaming; one chapter is none (`PlayerModel.chapters(fromServer:)`) | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Text subtitles on Apple's player are drawn by the app: which are drawn (not picture, ASS, mpv, live, AirPlay), the stream asked for without them, no reopen, the server's file read from bytes | DrawnSubtitleTests (shared) | unit | pass 2026-11-29 |
| Subtitle names lose codec and "External"; a file mpv adds reopens nothing; "reopens the stream" said once, not on a download | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Quality card and Info share one set of words; a new wrapper with nothing re-encoded is "Original, rewrapped" | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Quality and download ladders offer nothing bigger than the file (a wide film keeps its width's rungs; the smallest always stays) | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| A sign-in the server ended says whose and where | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |

## Sync code and audio delay

| Function | Test | Kind | Status |
|---|---|---|---|
| `SyncCode` payload, round trip, rejects junk; QR drawn as the overlay draws it reads back | `TVSyncCodeTests` | unit | pass |
| Delay rates, NTSC rounding, clips ship in the bundle, per-rate delays kept locally | `TVSyncCodeTests` | unit | pass |
| Flashing-images warning before the clip (17206fe) | `TVSettingsTests.testTheSyncClipWarnsBeforeFlashing` | UI | pass |
| Audio sync is its own Settings row; Audio keeps only its output rows (2026-12-13); its rate rows are named by rate alone, no "films" or "European sport" | `TVSyncIntroTests.testAudioKeepsOnlyItsOutputRows`, `TVSettingsTests.testAudioSyncHasADelayRowPerClipRate`, `testEveryPageOpensAndMenuComesBack` | UI | pass (2026-12-13) |
| "Start on your iPhone" card on the first open (the five-card walkthrough moved to the iPhone, 2026-12-13): the phone animation, Continue focused, then the sync page; not on the second open or after a relaunch | `TVSyncIntroTests.testTheFirstOpenSendsYouToTheIPhoneThenThePageAndNeverAgain` | UI | pass (2026-12-13) |
| The card: Menu leaves it unseen; "Start on your iPhone" on the page shows it again | `TVSyncIntroTests.testMenuLeavesTheCardUnseen`, `testStartOnYourIPhoneShowsTheCardAgain` | UI | pass (2026-12-13) |
| Walkthrough plan: cards and order, warning last, Skip target, seen once per device and never synced | `AudioSyncIntroTests` (shared) | unit | pass 2026-12-13 |
| Walkthrough animations: one rate's five beats counted, the Sync tab pressed up to the phone's number | `IntroAnimationTests` (shared) | unit | pass (2026-12-13) |
| The card's animation in motion on a real TV | MANUAL (Start on your iPhone) | manual | not checked on an Apple TV |
| Clip shows a readable code for its rate (24, 60) | `TVSyncCodeUITests.testTheClipCarriesAReadableCodeForItsRate`, `testEachPresetRateHasItsOwnClip` | UI | pass |
| Swipe down opens Sync; a step redraws the code (bffc9e7) | `TVSyncCodeUITests.testSwipeDownOpensSyncAndAStepRedrawsTheCode` | UI | pass |
| Menu leaves the clip back to Settings | `TVSyncCodeUITests.testMenuLeavesTheClipBackToSettings` | UI | pass |
| Only a single clip's version 1 code is read (Measure every rate taken out 2026-12-13); every clip beats once a second | `TVSyncCodeTests.testOnlyASingleClipsCodeIsRead`, `testEveryClipBeatsOnceASecond` | unit | pass (2026-12-13) |
| Every clip is 5.1 with the beep in the centre channel alone (2026-12-16) | `TVSyncCodeTests.testEveryClipBeepsInTheCentreOfFivePointOne` | unit | pass (2026-12-16); which speaker it comes from is manual |
| "Before you measure" on the Audio sync page: Match Frame Rate on, motion clarity off (2026-12-16) | `TVSettingsTests.testAudioSyncHasADelayRowPerClipRate` | UI | pass (2026-12-16) |
| Read by an iPhone across a room | `MANUAL.md` §3 | manual | manual |

## Live TV and the guide

| Function | Test | Kind | Status |
|---|---|---|---|
| XMLTV parse: names, icons, every zone shape, open-ended, broken entries, no external entities | `TVGuideTests` | unit | pass |
| M3U playlist | `TVGuideTests.testPlaylistEntries` | unit | pass |
| Overlaps resolved into one line (`GuideSchedule`) | `TVGuideTests.testAFeedsOverlapsComeOutAsOneLineOfProgrammes` | unit | pass |
| Guide lists channels, programmes, ruler | `TVLiveTVTests.testTheGuideListsEveryChannelWithProgrammes` | UI | pass |
| Guide moves later and back, Up reaches the strip | `TVLiveTVTests.testTheGuideScrollsLaterAndComesBack`, `testUpFromTheGuideReachesTheStrip` | UI | pass |
| Tune a channel; top edge changes channel; live timeline, no scrubber | `TVLiveTVTests.testTuningAChannelAndChangingItWithTheEdges` | UI | pass |
| Channels tab; no Quality on a channel | `TVLiveTVTests.testTheChannelsTabListsTheLineUp` | UI | pass |
| Menu back to the guide | `TVLiveTVTests.testMenuLeavesAChannelBackToTheGuide` | UI | pass |
| Info over a channel: the programme, an Up Next tab beside it, nothing coming up on Info itself, no Autoplay | `TVLiveTVMoreTests.testInfoOverAChannelNamesTheProgrammeAndLeavesWhatComesNextToUpNext` | UI | changed 2026-12-05 |
| Up Next over a channel: its row of the guide from now on, "On now" first with its times, the selector moves along it | `TVLiveTVMoreTests.testUpNextOverAChannelIsItsRowOfTheGuide` | UI | new 2026-12-05 |
| A custom playlist source with no playlist: "No channels" in place of a guide, focus not trapped | `TVLiveTVMoreTests.testACustomSourceWithNoPlaylistSaysThereAreNoChannels` | UI | pass 2026-11-22 |
| Guide error banner and Retry | not automated: needs the guide request to fail while the channel list loads; no hook for it; `MANUAL.md` §6 | manual |
| Live TV source choice in Settings | `TVSettingsTests.testLiveTVSourceChoices` | UI | pass |
| Playlist channels named once: the guide's names read past the channel number (Tunarr) | IPTVChannelNameTests (shared) | unit | pass 2026-11-28 |

## Settings

| Function | Test | Kind | Status |
|---|---|---|---|
| Theme on the Apple TV (2026-12-13; it was dark only): Settings → General → Theme, Light/Dark/Match system, the whole app changes at once, kept over a relaunch; the intro's Theme menu changes it on the spot; light-mode screenshots of every tab and a title page | `TVThemeTests` | UI | pass (2026-12-13) |
| Every page opens and Menu comes back; Up reaches the strip | `TVSettingsTests.testEveryPageOpensAndMenuComesBack` | UI | pass |
| Side panel describes the focused row | `TVSettingsTests.testThePanelDescribesTheFocusedRow` | UI | pass |
| Default quality list: Auto, then every rung | `TVSettingsTests.testDefaultQualityListsEveryRungAndKeepsTheChoice` | UI | pass 2026-11-26 |
| No engine, battery, adaptive or speed-check rows; framing, resume, autoplay and audio language present (c964e31) | `TVSettingsTests.testNoEngineBatteryOrAdaptiveRows` | UI | pass 2026-12-12 |
| No Night mode row (the setting was removed 2026-12-01: no compressor in either engine) | `TVSettingsTests.testNightModeIsNotOfferedWhereItCannotWork` | UI | new, not yet run |
| Picture controls removed (2026-12-12): no brightness, contrast, saturation, gamma, zoom, aspect or Reset rows; Framing stays | `TVSettingsTests.testPictureControlsAreNotOffered` | UI | pass 2026-12-12 |
| Basic and advanced mode: which settings are advanced on this platform and what basic holds them at; basic holds every one and advanced brings back what was set; basic settings untouched; the mode stays on the device | SettingsModeTests (shared) | unit | pass 2026-12-12 |
| Advanced mode (the starting mode): every setting is on its own page, no page has an Advanced row; the mode's switch is at the foot of the first page | `TVSettingsRowsTests.testTheModeIsTheFootOfTheFirstPageAndAdvancedHasNoMenus`, `TVSettingsTests.testSubtitlePageRows`, `testAudioHasADelayRowPerClipRate`, `testEveryPageOpensAndMenuComesBack` | UI | pass 2026-12-12 |
| Basic mode: each page has its advanced rows in an Advanced menu, reading the held values; a held row takes the selector and a press does nothing; the library copy's page still opens; kept over a relaunch; advanced mode brings back what was set | `TVSettingsRowsTests.testBasicModePutsAdvancedRowsInEachPagesMenuAndAdvancedBringsThemBack` | UI | pass 2026-12-12 (after the fix for the menu on pushed pages) |
| Server Dashboard rows are on Account and open their pages from it | `TVAdminDashboardTests`, `TVAdminActionsTests` | UI | pass 2026-12-12 |
| Audio: a delay row per clip rate, downmix | `TVSettingsTests.testAudioHasADelayRowPerClipRate` | UI | pass |
| Subtitles rows and language list | `TVSettingsTests.testSubtitlePageRows` | UI | pass |
| Account page | `TVSettingsTests.testAccountPageSaysWhoAndWhere` | UI | pass |
| About says mpv | `TVSettingsTests.testAboutSaysMPV` | UI | pass |
| About › Send Log to Server: the diagnostic log goes to the Jellyfin server (an Apple TV has nowhere to share a file to); the row says it went and what the server filed it as, and the QA server has the file, with no sign-in key in it | `TVSettingsTests.testAboutSendsTheLogToTheServer` | UI | pass 2027-01-01 |
| The log's text on an Apple TV (device, player, settings, no downloads section), sign-in keys blanked, cut to the newest lines under the server's million bytes, what is sent and how each failure is worded (uploads off, sign-in refused, unreachable), nobody signed out or taken offline over it | `DiagnosticLogTests` (shared) | unit | pass 2027-01-01 |
| No Music, Downloads or Watch pages (the TV Music and Station mix pages were deleted 2026-12-01) | `TVSettingsTests.testNoMusicPageOnTheTV` | UI | pass |
| Downmix to stereo folds channels in mpv too, not only in a server transcode | `TVQualityEngineTests.testDownmixFoldsChannelsInTheEngineToo` | unit | new, not yet run |
| First page: General switches flip and are kept over a relaunch; Next Up window list; iCloud row a switch or Unavailable; Account says who is signed in and no other row carries a summary | `TVSettingsRowsTests.testGeneralSwitchesFlipAndAreKeptOverARelaunch`, `testNextUpWindowListsItsChoicesAndKeepsOne`, `testTheICloudRowIsASwitchOrSaysUnavailable`, `testTheFirstPageSaysWhereEachPageStands` | UI | pass 2026-11-22 |
| The summaries as the tvOS build words them (Auto or the rung; the 60 fps delay and Stereo; Never; Custom playlist; the Next Up window in words) | `TVSettingsSummaryTests` (8) | unit | pass 2026-11-22 |
| Account: connection facts; this account listed and clicking it asks nothing; Add Account opens sign-in and Cancel comes back; SyncPlay… asks which group, Menu leaves it Off | `TVSettingsRowsTests.testAccountPageGivesTheConnectionFacts`, `testTheAccountsListHasThisAccountAndClickingItAsksNothing`, `testAddAccountOpensSignInAndCancelComesBack`, `testSyncPlayInSettingsAsksWhichGroupAndMenuLeavesItOff` | UI | pass 2026-11-22 |
| Two accounts: the other's row asks Switch / Sign Out of This Apple TV; Switch signs it in; Sign Out takes it off the list; signing out leaves it on "Who's watching?", a press signs it in | `TVSettingsAccountsTests` (4) | UI | pass 2026-11-22 |
| Video: framing on its row (not the first page); Resume and Autoplay switches; audio language list | `TVSettingsRowsTests.testFramingChoiceShowsOnItsRowAndOnTheFirstPage`, `testResumeAndAutoplaySwitchesFlip`, `testAudioLanguageListStartsWithTheFilesOwnAndKeepsAChoice` | UI | pass 2026-11-22 |
| Video's effect: the Settings quality is what a title opens at; Resume off starts from the top | `TVSettingsEffectTests.testTheQualityChosenInSettingsIsWhatATitleOpensAt`, `testWithResumeOffATitleStartsFromTheTop` | UI | pass 2026-11-22 |
| Audio: downmix kept, and not on the first page; every delay row In step on a clean launch; a delay set over the 24 fps clip shows on its row and no other | `TVSettingsRowsTests.testStereoDownmixShowsOnTheFirstPage`, `testEveryDelayRowReadsInStepOnACleanLaunch`; `TVSettingsEffectTests.testADelaySetOverTheClipIsShownOnItsRowAndNoOther` | UI | pass 2026-11-22 |
| Subtitles: size, background, language and forced only; a choice list opens on the current choice | `TVSettingsRowsTests.testSubtitleSizeBackgroundLanguageAndForcedOnly`, `testAChoiceListOpensOnTheCurrentChoice` | UI | pass 2026-11-22 |
| Live TV: a custom source brings the playlist rows and Jellyfin takes them away; a text row's alert, Menu saves nothing; artwork check with no playlist; Refresh now | `TVSettingsRowsTests.testACustomSourceBringsThePlaylistRowsAndTheServerTakesThemAway`, `testCheckingArtworkWithNoPlaylistSaysThereAreNoChannels`, `testRefreshNowSaysItIsRefreshing` | UI | pass 2026-11-22 |
| Library copy: kept, synced, deleted, switched off | `TVSettingsRowsTests.testKeepingALibraryCopySyncsItAndDeleteEmptiesIt` | UI | pass 2026-11-22 |
| A playlist address typed and saved; the guide from a real M3U/XMLTV playlist | not automated: the QA folder serves no playlist over http for the app to read; parsing is `TVGuideTests` (unit) | untested |

## Music, downloads

The Apple TV has no music UI and keeps no downloads (FEATURE-LIST.md;
`AppModel.sections`; `TestID+Music.swift`). Tested as absences: no tab
(`TVShellTests`, `TVShellFocusTests`), no music libraries
(`TVBrowseTests.testLibraryTabListsTheVideoLibrariesOnly`), no music in Search
(`testSearchOffersNoMusicOnTheTV`), no music rows on Home
(`TVHomeTests.testRowsMatchTheBaseline`), no Music/Downloads pages in Settings
(`TVSettingsTests.testNoMusicPageOnTheTV`).

## Top Shelf

| Function | Test | Kind | Status |
|---|---|---|---|
| Publish: series posters, manifest, progress, ten at most, failures left out, no re-fetch, prune, ids can't escape the folder, nothing signed out, clear, refresh from Next Up | `TVTopShelfTests` | unit | pass (15) |
| Snapshot keys the extension decodes; links; URL scheme declared; extension embedded with the right extension point | `TVTopShelfTests` | unit | pass |
| The shelf is written under the group container's Library/Caches (the only place a real Apple TV allows writes; the root worked only in the simulator, so hardware showed the static image), and the old folder is swept | `TVTopShelfTests.testTheShelfLivesUnderLibraryCachesWhereTVOSAllowsWrites`, `testAPublishSweepsTheOldFolder` | unit | new 2026-11-18 |
| The extension drawing the shelf on a home screen; Play from a cell | `MANUAL.md` §4 | manual | manual |

## tvOS-only branches elsewhere, and why some are not tested here

| Code path | Covered by | Status |
|---|---|---|
| `PlayerModel.adaptsQuality` / `Preferences.openingBitrate` tvOS branches | `TVQualityEngineTests` | covered |
| `PowerSource.onBattery` tvOS branch | `TVQualityEngineTests.testTheTVIsNeverOnABattery` | covered |
| `PlaybackEngineKind.platformDefault`, `EnginePolicy.Platform.current` | `TVQualityEngineTests` | covered |
| `engineLoad` → `setDisplayRefreshRate(DisplayMatch.matchedRate)` | `TVDeviceTests` (nil on the simulator), MANUAL §2 | partial: only hardware switches modes |
| `MPVEngine` tvOS audio session; TLS roots (mpv-tls-verification.md) | every UI player test plays on mpv over http; HTTPS through mpv untested (the QA server is plain http) | untested: no HTTPS QA server |
| `RemoteDebugHook` (DEBUG) | used by the UI tests to swipe; not itself under test | n/a |
| `AppIntents`/`PlayerIntents` tvOS branches (Siri) | MANUAL §5 | manual: Siri can't be driven in the simulator |
| Downloads, OfflineProgress, Watch link (`#if !os(tvOS)`) | absent on tvOS by compilation | n/a |
| Watch Together tab in the panel, with SharePlay and SyncPlay | TVSyncPlayTests.testThePanelHasAWatchTogetherTabWithSharePlayAndSyncPlay | new 2026-11-18 |
| SyncPlay against the QA server: a group from the panel, the remote's play/pause is the group's, someone else's jump and play move mpv, leave | TVSyncPlayTests.testSyncPlayStartsAGroupAndFollowsIt | new 2026-11-18 |
| What mpv does with a group's order; SyncPlay's wire and clock | GroupOrderTests, SyncPlayWireTests, SyncPlayClockTests (unit) | new 2026-11-18 |
| SharePlay session on the Apple TV (`AVDelegatingPlaybackCoordinator`) | MANUAL: needs a FaceTime call; never run | manual, untested |
| Settings › Account › SyncPlay (join with nothing playing) | the question and Menu: `TVSettingsRowsTests.testSyncPlayInSettingsAsksWhichGroupAndMenuLeavesItOff`; joining a group with nothing playing: MANUAL | UI, manual |
| Focus styles and sizes in `Components.swift`, `HomeView`, `ItemDetailView` (layout) | screenshots attached by the UI tests; MANUAL §5 for the sofa | visual only |
| Dropout taken as end of episode (master-fix-list "Top priority") | not automated: needs the QA proxy killed mid-stream; MANUAL §5 | untested |
| Starved direct play notice | not automated: needs the 8098 throttle, which can hang below 2.6 Mbps (qa-rproxy-low-rate-hang.md) | untested |

## The run behind the statuses (2026-11-13)

- Unit: `AquariumTests` TV classes on "Aquarium Test Apple TV" (tvOS 27.0):
  83 tests, 81 pass, 2 expected failures, 0 unexpected
  (`TestResults/unit-tv-102433.xcresult`).
- UI: `Tools/run-tests.sh tv -- -collect-test-diagnostics never`: 95 tests,
  84 pass, 11 expected failures, 0 unexpected, 0 skipped, 28.8 min
  (`TestResults/20261113-102531-tv/`).

Every expected failure is a bug seen on this branch; its `XCTExpectFailure`
says what and where. Several are conditional (they only expect a failure
when the bug shows), so a fix turns them into plain passes.

## Delete from Server (added 2026-11-26) — `Views/ServerDelete.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| When Seerr's way is offered (rights, Radarr/Sonarr set up, title on one, 4K), what removing asks of Seerr, Jellyfin's delete call, the menu entry's rule, the dialog's choices and wording | `ServerDeleteTests` (AquariumTests/Shared) | unit | pass 2026-11-26 (iPhone, Apple TV, Mac) |
| Not offered in a card's menu to an account that may not delete | `TVHomeTests.testHoldingACardOpensItsMenu` | UI | pass 2026-11-26 |
| Against a real Seerr, Radarr and Sonarr (`AquariumQA/arr`): the title page's button and a card's menu both offer Delete from Server, the question has Jellyfin, Seerr and Both, leaving it deletes nothing; Both takes a film off Radarr and out of Jellyfin | `TVServerDeleteLiveTests` (3 tests; skip when the stack is down) | UI, live | pass 2026-11-26 |

## Server dashboard, phase 1 (added 2026-12-05)

Settings › Account's Server Dashboard rows (administrators only) and the
read-only pages: Overview, Active Sessions, Activity, Logs and a log file.
UI tests sign in as `suite-admin`, the QA server's one administrator.

| Function | Test | Kind | Status |
|---|---|---|---|
| Admin flag from `/Users/Me` policy (admin, ordinary, missing policy, no answer keeps it, per account); a 401/403 drops it (keeping the session) only when `/Users/Me` then says not an administrator: still one, or no answer, keeps the dashboard, quiet calls included; a 500 keeps it | `AdminDashboardTests.testAdministratorFromPolicy`, `testOrdinaryAccountIsNotAdministrator`, `testMissingPolicyIsNotAdministrator`, `testNoAnswerKeepsTheFlag`, `testFlagIsPerAccount`, `testForbiddenDropsTheFlag`, `testUnauthorizedWithLiveTokenDropsTheFlag`, `testRefusalWhileStillAnAdministratorKeepsTheDashboard`, `testRefusalWithNoAnswerFromMeKeepsTheDashboard`, `testAQuietCallsRefusalKeepsTheDashboard`, `testServerErrorKeepsTheFlag` | unit | pass |
| Page states: loading → loaded / failed / not allowed; a failed refresh keeps what is shown | `AdminDashboardTests.testRefusalBecomesNotAllowedState` | unit | pass |
| Decoding: system info, storage (disks grouped, 404 = none), sessions (window 960, playing first, lines, transcode summary and reasons, play methods incl. remux = Direct Stream), activity paging and severity, log files newest first, log name encoded, log text split/kept to the last 50,000 lines, filter, severity | `AdminDashboardTests` | unit | pass |
| The rows are absent for an ordinary account | `TVAdminDashboardTests.testDashboardIsAbsentForAnOrdinaryAccount` | UI | pass |
| The rows are there for an administrator; Overview, Active Sessions (with this device's own session), Activity, Logs and the newest log file each open and show what the server answers | `TVAdminDashboardTests.testDashboardPagesLoadForAnAdministrator` | UI | pass |
| Transcoding reasons from a real transcode, large logs, Share/Save sheets, demotion mid-session | — | manual | MANUAL.md (Server dashboard) |

## Server dashboard, phase 2 (added 2026-12-05)

Session controls, Scheduled Tasks, Scan All Libraries, Restart and Shut Down, and Devices (list only).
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
| Scheduled Tasks lists tasks; a press runs Keyframe Extractor; a press on the running library scan stops it | `TVAdminActionsTests.testTasksRunAndStop` | UI | pass |
| Devices lists devices, read-only | `TVAdminActionsTests.testDevicesList` | UI | pass |
| A stand-in session is paused and messaged from its row's menu | `TVAdminActionsTests.testMessageAndPauseASession` | UI | pass |
| Restart and Shut Down ask first, naming the server; Menu says no and nothing is sent | `TVAdminActionsTests.testPowerActionsAskFirst` | UI | pass |
| Restart and shut down on a real server; scan progress on a large library; trigger editing is not on the TV | — | manual | MANUAL.md (Server dashboard, phase 2) |

## Server dashboard, phase 3: Users (added 2026-12-05)

Users are not on the Apple TV (iPhone, iPad and Mac only); the shared model
and its guards are unit-tested here too. UI tests act only on a throwaway user they create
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
| No Users row on the TV | `AdminUsersTests.testUsersPageIsNotOnAppleTV` | unit | pass |

## Server dashboard, phase 4: libraries, plugins, API keys, backups (added 2026-12-05)

Not on the Apple TV (iPhone, iPad and Mac only); the shared models and their
guards are unit-tested here too. tvOS still builds with them.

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
| No Libraries, Plugins, API Keys or Backups rows on the TV | `AdminServerTests.testPhaseFourPagesAreNotOnAppleTV` | unit | pass |

## Server dashboard, phase 5: server configuration (added 2026-12-05)

Not on the Apple TV (iPhone, iPad and Mac only); the shared models,
validation and warnings are unit-tested here too. tvOS still builds with them.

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
| No General, Playback, Networking, Branding or Live TV rows on the TV | `AdminConfigTests.testPhaseFivePagesAreNotOnAppleTV` | unit | pass |
| First-run intro by remote: basic path to the end (no download screen), advanced chosen and its controls, skip; each slot holds its animation (held still) | TVIntroTests | UI | pass 2026-12-12 |
| Every intro control reachable by remote (mode cards, quality, both language menus, theme, Live TV source, Connect to Seerr, back to the bars); the screen's choices are a focus section of their own (was: only Skip Setup and Continue) | TVIntroTests.testEveryControlIsReachableByRemote, testTheBasicLanguageIsReachableByRemote | UI | failed before the fix, pass 2026-12-13 |
| Up from Continue lands on the screen's choices, not Skip Setup, on the basic and advanced paths (advanced languages went past both menus to Skip Setup: each row is now a focus section across the panel) | TVIntroTests.testUpFromContinueLandsOnTheChoices, testUpFromContinueLandsOnTheChoicesWhenAdvanced | UI | failed before the fix, pass 2026-12-13 |
| Intro menus are the app's pill (TVButtonStyle), readable focused and not, in dark and light (were the system menu button: purple words on purple) | TVIntroTests.testTheMenusReadInLightAndDark (screenshots for a person) | UI | pass 2026-12-13 |
| Intro animations: logic and drawing at every beat (appearance has no icon reel on Apple TV) | IntroAnimationTests (shared) | unit | pass 2026-12-12 |
| Intro animations in motion | MANUAL (First-run intro, step 4) | manual | not checked on an Apple TV |

## Profiles, Skip Intro's place, AirPlay speakers (2026-12-16)

The AirPlay speaker change (mpv `ao=avfoundation`) was reverted: it broke playback on a real Apple TV. HomePod sync stays a known problem (MANUAL).

| Function | Test | Kind | Status |
|---|---|---|---|
| A new profile is not signed in from a shared iCloud as another profile's account (shows "Who's watching?"); a new box, or the person's own account, still is | `TVProfileAndAirPlayTests.testANewProfileIsNotSignedInAsAnotherProfilesAccount`, `testANewAppleTVTakesUpTheAccountFromICloud`, `testAnAccountOfThisPersonsOwnIsTakenUp` | unit | see the run |
| Whose stored accounts are whose (`TVProfiles`): own kept, another user's left off, two users on one account, two servers, one user not asked after the update and several asked once, a later user with copied storage asked | `TVProfilesRulesTests` | unit | pass 2026-12-27 |
| Signing out of an account another Apple TV user also uses doesn't end it on the server or take it from them; a refused token gives way to the other user's newer sign-in | `TVProfilesClientTests` | unit | pass 2026-12-27 |
| Changing user (a relaunch with that user's own storage): new user gets the sign-in screen, each comes back to their own account; after the update asked once, also after quitting unanswered; one signing out leaves the other signed in | `TVProfilesTests` | UI | pass 2026-12-27 |
| Profile switching on real hardware | MANUAL (Apple TV users, 2026-12-27) | manual | not checked |
| Skip Intro keeps its place when the bar comes up | `TVPlayerTests.testSkipIntroStaysPutWhenTheBarComesUpAndGoes` | UI | see the run |
| "Transcode Not Available": Settings › Video's Streaming quality row and its list, and the player's Quality tab, grey out what the server won't convert and change back while open when transcoding arrives | `TVTranscodeUnavailableTests` | UI | pass 2026-12-21 |
| Transcode Not Available: the title page's Quality dialog, Audio/Subtitles tabs, a real server | MANUAL (Transcode Not Available) | manual | not checked |

## Network cache and numbers from outside (2026-12-23)

| Function | Test | Kind | Status |
|---|---|---|---|
| Nothing asked of the server is kept by the system's network cache (2026-12-23; it held the sign-in password and tokens): the client's sessions and the one for single requests have no cache, the shared cache has no room, the file older versions wrote is deleted at launch and nothing else in its folder, the pictures' cache has a folder of its own | NetworkPrivacyTests (shared) | unit | pass 2026-12-23 |
| Numbers from outside never stop the app (2026-12-23): a guide's episode numbers past 100,000 or below 0 are not read; a SharePlay spot that is not a number, negative or past 30 days is dropped; `Format.clock` and `Format.whole` on 1e30, infinity and not-a-number; a trickplay sheet 0, negative or over 100 tiles a side, or a thumbnail over 8,192 pixels, is no thumbnail and no sheet is asked for; a box longer than any file ends the reading; a fragment at the end of time and a fault of any length can be read and described (the SharePlay part is not compiled for Apple TV) | OutsideNumbersTests, XMLTVEpisodeNumberTests, PlayTrickplayStoreTests, StreamSeamsTests (shared) | unit | pass 2026-12-23 |
| On real hardware: no cache file after updating and signing in, pictures fetched again once | MANUAL (Network cache, 2026-12-23) | manual | not checked |
| Auto under a bad line (2026-12-23): an opening too big for the line is stepped down from while it opens; a freeze after a step down is counted, and the next step overtakes the one being lined up; a stream that fails twice is asked a rung down, and Try again is watched like it; two checks that agree bring the quality back up; a next title of a bigger size reaches its own top; a card with no media sources learns them first | AdaptiveQualityTests, AutoQualityScenarioTests, AutoOpeningTests, AutoStallTests, AutoQualityChoiceTests, ThroughputEstimatorTests, PlayerChangeQueueTests (shared) | unit | pass 2026-12-23 |
| An opening under Auto that is nearly ready (2027-01-02): with the line bringing it in at the film's own rate, short of the usual headroom, it is given the 6 s a new conversion would take before it is given up, and its first short stall is not taken for a line too slow; a line under the film's rate is stepped down from at 8 s as before | `AdaptiveQualityTests` ("An opening that is nearly ready"), `AutoQualityScenarioTests.testAnOpeningNearlyReadyIsNotReopened`, `AutoOpeningTests.testAnOpeningNearlyReadyIsReopenedOnlyOnceItsWaitIsOver`, `ConnectionWatchTests` (shared) | unit | pass 2027-01-02 |
| The numbers Auto shares with the Linux app | AutoSharedNumbersTests (shared; twin of `Linux/tests/unit/auto-shared-numbers.test.ts`) | unit | pass 2026-12-23 |
| Auto on a real device and a real falling line | MANUAL (Auto quality audit fixes) | manual | not checked |
| Auto in a group (SyncPlay, SharePlay) is Auto: ticked, not held, and a stall there is still answered with a step down; "ready" waits for a stream still being opened, up to a minute, and 15 s otherwise | GroupAutoQualityTests (shared) | unit | pass 2026-12-24 (Apple TV simulator, 4 tests) |
