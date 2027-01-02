# Mac coverage inventory

Function → test → kind → status. Unit tests are in `AquariumTests/Mac/`, UI tests in
`AquariumUITests/Mac/`, manual checks in `MANUAL.md` here. Shared logic also has the
`AquariumTests/Shared/` tests (engine policy, stream plan, seams, track preference,
guide schedule, Next Up…), which run on the Mac as part of the Unit plan.

Status key: **built** = compiles for the Mac plan, not run yet (see "Run state" at the
end); **pass** / **fail** / **xfail** (kept with `XCTExpectFailure("bug: …")`) once run;
**manual** = MANUAL.md.

Test names in `Class.test…` form; `Bug…` names are regressions, each citing its source
in a comment.

## Home and title pages under the toolbar (added 2026-11-20)

| Function | Test | Kind | Status |
|---|---|---|---|
| Variable blur finds the backdrop once AppKit has built it; mask runs opaque to clear | `MacHeroBarBlurTests.testVariableBlurFindsTheBackdropOnceAppKitHasBuiltIt`, `testMaskIsOpaqueAtTheTopAndClearAtTheBottom` | unit | built (not run: Aquarium was open on this Mac) |
| Blur is the toolbar's strip at the top of the page and grows past its foot as the page moves | `MacHeroBarBlurTests.testBlurGrowsFromTheToolbarStripAsThePageMoves` | unit | built (not run: Aquarium was open on this Mac) |
| Home's hero runs up under the toolbar; Play below the toolbar; Refresh still answers when scrolled | `MacDeepWaterUITests.testHomeHeroRunsUpUnderTheToolbar`, `testHomeHeroBleedsAndCarriesAWhitePlay` | UI | pass 2026-12-17 |
| Home's toolbar carries the wordmark (icon + "aquarium") at its leading end, on the toolbar's line, with no "Home" title beside it, still there scrolled | `MacDeepWaterUITests.testHomeToolbarCarriesTheWordmark`; MANUAL D11 | UI, manual | pass 2026-12-17 |
| A title page's wash reaches the top; the poster starts under the toolbar | `MacDeepWaterUITests.testTitlePageRunsUpUnderTheToolbar` | UI | pass 2026-12-17 |
| What the blur looks like (thin at the top of the page, growing as it moves, deeper over the page) | MANUAL T1 | manual | manual |

## App and Dock — `MacAppDelegate.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| Return-to-app refresh, once per 5 min, signed in only | `MacAppShellTests.testBecomingActiveSoonAfterLaunchDoesNotRefresh`, `testReturnAfterFiveMinutesRefreshesOnceWhenSignedIn`, `testReturnUnderFiveMinutesDoesNothing`; MANUAL S5 | unit, manual | built (not run: Aquarium was open on this Mac) |
| Dock menu: Continue Watching + Search | `MacAppShellTests.testDockMenuWithNothingToContinueIsJustSearch`, `testDockMenuListsContinueWatchingThenSearch`; MANUAL K1 | unit, manual | built (not run: Aquarium was open on this Mac) |
| Dock menu play / search actions | MANUAL K1 (the menu items' @objc targets need a Dock click) | manual | manual |
| Dock reopen brings the main window back | `MacAppShellTests.testBugDockClickIgnoredWithOtherWindowsOpen`; MANUAL K2 | unit, manual | built (not run: Aquarium was open on this Mac) |
| Player window opened when playback starts anywhere | `MacPlayerUITests.testBugPlayerWasTinySheet`, `MacMenuCommandUITests.testCommandReturnPlays` | UI | pass 2026-12-17 |
| NSAlert when no window can show an alert | MANUAL K5 | manual | manual |
| Dock badge = transfers to finish | `MacAppShellTests.testBugDockBadgeMatchesTransfersToFinish`; MANUAL K3 | unit, manual | built (not run: Aquarium was open on this Mac) |

## Menu bar — `MacCommands.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| Window ▸ Aquarium (⌥⌘1) | `MacMenuCommandUITests.testBugMainWindowUnreachableOnceClosed` | UI | pass 2026-12-17 |
| Settings ▸ Storage ▸ Audio language (downloads) and Settings ▸ General ▸ Save Full Diagnostic Log | `MacSectionsUITests.testStorageHasTheDownloadLanguageAndGeneralTheDiagnosticLog` (matching and the log's text: shared unit tests) | UI, unit | pass 2026-12-17 |
| Aquarium ▸ About (version, build, engine) | `MacMenuCommandUITests.testAboutPanelShowsVersionAndEngine`, `MacAppShellTests.testAboutPanelHasAVersionAndAnEngine` | UI, unit | pass 2026-12-17 |
| No File ▸ New Window | `MacMenuCommandUITests.testNoNewWindowCommand` | UI | pass 2026-12-17 |
| View ▸ Bigger / Smaller / Actual Size (⌘= ⌘- ⌘0), enable states | `MacViewOptionsTests.*` (10), `MacMenuCommandUITests.testBugCommandEqualsZoomedNothing`, `testActualSizeIsDisabledAtActualSize` | unit, UI | pass 2026-12-17 |
| View ▸ sections on ⌘1…⌘9 in sidebar order | `MacSidebarTests.testBugCmdNumberOutOfSidebarOrder`, `testSidebarOrderLeavesSearchOut`, `MacMenuCommandUITests.testCommandNumbersFollowTheSidebar`, `testViewMenuListsTheSections` | unit, UI | pass 2026-12-17 |
| View ▸ Refresh (⌘R), only the page in front | `MacNavigationTests.testCommandRequestsAreCounters`, `MacMenuCommandUITests.testRefreshKeepsThePage`, `MacNavigationTests.testBugAlertsToastsRefreshHitEveryWindow` | unit, UI | pass 2026-12-17 |
| Go ▸ Back (⌘[), enable state, title windows | `MacNavigationTests.testBackIsDisabledAtTheTopOfASection`, `testBackPopsOnePageOfTheShownSection`, `testBackInATitleWindowGoesBackThroughItsOwnPages`, `MacMenuCommandUITests.testGoBackAndHome`, `testBackIsDisabledAtTheTop`, `MacWindowsUITests.testTitleWindowHasItsOwnPages` | unit, UI | pass 2026-12-17 |
| Go ▸ Home (⇧⌘H) / show at top | `MacNavigationTests.testBugGoHomeDoesNothingFromPushedPage`, `testShowAtTopKeepsOtherSectionsPages`, `MacMenuCommandUITests.testGoBackAndHome` | unit, UI | pass 2026-12-17 |
| Go ▸ Search (⌘F) | `MacMenuCommandUITests.testCommandFPutsTheCursorInSearch` | UI | pass 2026-12-17 |
| Go ▸ Live TV (⇧⌘L), Downloads (⌥⌘J) | `MacMenuCommandUITests.testGoDownloadsAndLiveTV` | UI | pass 2026-12-17 |
| Go ▸ Show Downloads in Finder (⌥⌘R) | `MacMenuCommandUITests.testShowDownloadsInFinderIsThere` (enabled only); MANUAL K4 | UI, manual | pass 2026-12-17 |
| Go ▸ Earlier / Later / Now gate | `MacNavigationTests.testGuideCommandsOnlyWhileTheGuideIsInFront`, `testBugGuideKeysYieldToThePlayerWindow`, `testGuideCommandsOffWithAPageOverTheGuide`, `testGuideCommandsOffWithATitleWindowInFront`, `testGuideCommandsOffElsewhere`, `MacMenuCommandUITests.testGuideCommandsOnlyLiveOnTheGuide` | unit, UI | pass 2026-12-17 |
| Go ▸ Earlier / Later / Now actions (⌘← ⌘→ ⌘T) | `MacSectionsUITests.testGuideEarlierLaterNow` | UI | pass 2026-12-17 |
| Guide toolbar: ‹ Now › only, no date-and-time picker (removed 2026-12-17) | `MacSectionsUITests.testGuideToolbarHasNoDateAndTime` | UI | pass 2026-12-17 |
| Item ▸ Play (⌘↩) | `MacMenuCommandUITests.testCommandReturnPlays`, `testBugItemMenuGreyedForGridSelection` | UI | pass 2026-12-17 |
| Item ▸ Favorites (⌘D), Watched (⇧⌘U), titles | `MacMenuCommandUITests.testItemMenuOnATitlePage`, `testItemMenuDisabledWithNoTitleInFront`, `testBugItemMenuActsOnCoveredLibrarySelection`; `MacNavigationTests.testItemMenuActionsCallThrough` | UI, unit | pass 2026-12-17 |
| Item ▸ Open in New Window (⌥⌘O) | `MacMenuCommandUITests.testOptionCommandOOpensTheTitleInANewWindow`, `MacWindowsUITests.testSameTitleTwiceIsOneWindow` | UI | pass 2026-12-17 |
| `FocusSearchOnRequest`, `onMacRefresh` | through the ⌘F and ⌘R UI tests above | UI | built (not run: Aquarium was open on this Mac) |
| `MacMainWindow` (find, show, open) | `MacNavigationTests.testMainWindowIsFoundByItsSceneId`, ⌥⌘1 UI test | unit, UI | built (not run: Aquarium was open on this Mac) |

## Player — `PlayerWindow.swift`, `PlayerMacMenus.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| Player window: own window, ≥ 480×270, titled | `MacPlayerUITests.testBugPlayerWasTinySheet` | UI | pass 2026-12-17 |
| Window takes the picture's shape | `MacPlayerTests.testWindowTakesThePicturesShapeKeepingWidthAndTop`, `testWindowShrinksBothWaysRatherThanRunOffTheScreen`, `testWindowAlreadyTheRightShapeIsLeftAlone`, `testNoPictureSizeNoChange` | unit | built (not run: Aquarium was open on this Mac) |
| Closing the window stops; Escape stops / leaves full screen | `MacPlayerUITests.testClosingThePlayerWindowStopsPlayback`, `testEscapeStopsWhenNotFullScreen`, `testBugFullScreenIsThePlayersAndEscapeLeavesIt`; MANUAL A4 | UI, manual | pass 2026-12-17 |
| Restored window with nothing to play dismisses itself | `MacWindowsUITests.testBugRestoredPlayerWindowBlack` | UI | pass 2026-12-17 |
| No Window ▸ Player | `MacPlayerUITests.testBugWindowMenuPlayerOpensBlackWindow` | UI | pass 2026-12-17 |
| Stream Info inspector (⌘I) | `MacPlayerUITests.testSpeedFromTheMenuAndBrackets`, `MacPlayerTests.testStreamInfoAndPanelRequests` | UI, unit | pass 2026-12-17 |
| Playback menu items exist / disabled when idle | `MacPlayerUITests.testPlaybackMenuHasEverything`, `testPlaybackMenuIsDisabledWithNothingPlaying` | UI | pass 2026-12-17 |
| Key gating (bare keys only in the player window, yielded to inspector/error card) | `MacPlayerTests.testKeysAreBoundWhileThePlayerWindowIsInFront`, `testBugSpaceBarPausesWhileTypingSearch`, `testBugCmdArrowSkipsInTextFieldsAndGuide`, `testBugBareKeysStealInspectorAndErrorCard`; `MacPlayerUITests.testBugTypingASpaceInSearchDoesNotPause` | unit, UI | pass 2026-12-17 |
| Space, ⌘← ⌘→ (Go ▸ Earlier / Later give the keys up away from the guide) | `MacPlayerUITests.testSpaceAndArrowKeysWhileThePlayerIsInFront`, `MacSectionsUITests.testGuideEarlierLaterNow` | UI | pass 2026-12-17 |
| [ / ] speed, Speed menu | `MacPlayerTests.testSpeedSteps`, `testSpeedNames`, `MacPlayerUITests.testSpeedFromTheMenuAndBrackets` | unit, UI | pass 2026-12-17 |
| ↑ / ↓ volume, M mute | `MacPlayerTests.testVolumeStepsFivePercentAndClamps`, `testVolumeUpUnmutesButDownDoesNot`, `testVolumeIsRemembered`, `MacPlayerUITests.testMuteAndVolumeKeys` | unit, UI | pass 2026-12-17 |
| C toggle subtitles | `MacPlayerTests.testCTurnsOnTheTrackThatWasOnLast` … `testCKeyTogglesOffAndBackToTheSameTrack` (6), `MacPlayerUITests.testCTogglesSubtitles` | unit, UI | pass 2026-12-17 |
| Audio / Subtitles rows ("(Forced)", "(reopens the stream)") | `MacPlayerTests.testForcedTrackSaysSo`, `testTrackNeedingANewStreamSaysSoWhenStreaming`, `testPlainTrack`, `testTrackIdentifiersUseTheServerIndex` | unit | built (not run: Aquarium was open on this Mac) |
| Audio track choice reaches the server | `MacPlayerUITests.testBugAudioTrackChoiceReachesTheServer`, `MacClientTests.testBugTrackChoiceIgnoredWithoutMediaSourceId`, `testEmptyMediaSourceIdIsNotSent` | UI, unit | pass 2026-12-17 |
| Forced subtitles | `MacPlayerUITests.testForcedSubtitlesAreMarkedAndShown`, `MacPlaybackCoreTests.testBugHLSSubtitlesTenSecondsLate`, `testHEVCOrNoSubtitlesKeepFMP4` | UI, unit | pass 2026-12-17 |
| Quality menu, change while paused | `MacPlayerUITests.testQualityMenuListsAutoAndTheRungs`, `testBugQualityChangeWhilePausedStaysPaused` | UI | pass 2026-12-17 |
| Chapters (timeline ticks, scrub preview name) | `MacPlayerTests.testChapterNameAtATime` | unit | built (not run: Aquarium was open on this Mac) |
| Skip Credits leaves the title at the first press; a closed player keeps no old picture; an encode is stopped only once the player has let go of it (2027-01-01) | PauseRulesTests, StaleReadAheadTests (shared) | unit | not run on this device 2027-01-01; passes on iPhone and Apple TV |
| Skip Intro / Credits (S), segments query | `MacPlayerUITests.testSkipIntroWithS`, `testBugSkipCreditsShows`, `MacClientTests.testBugSkipCreditsNeverShows`, `testSegmentsNotAvailableIsNoSegments` | UI, unit | pass 2026-12-17 |
| Skip Intro and Skip Credits sit just above the scrubber, at its right-hand end (2026-12-31) | `SkipLiftTests` (shared), `MacPlayerUITests.testSkipIntroWithS` | unit, UI | UI pass 2026-12-31; unit not run on the Mac |
| Skip button stays put as the controls hide; quality signal meter at the top left (2026-12-16) | QualityMeterTests (shared) | unit | unit pass; no Mac UI test |
| Up Next card and menu, Stop after this (in Up Next since 2026-12-12) | `MacPlayerUITests.testUpNextCardPlaysTheNextEpisode`, `testUpNextMenuListsTheNextEpisodes`, `testBugStopAfterNotOfferedOnAFilm`, `MacPlayerTests.testBugStopAfterOfferedOnFilm`, `testStopAfterWordingFollowsTheItem`, `testDisplayTitleForAnEpisodeNamesTheShow` | UI, unit | pass 2026-12-17 |
| Sleep timer | `MacPlayerUITests.testSleepTimerSetAndCancel` | UI | pass 2026-12-17 |
| Fill Screen toggle | `MacPlaybackCoreTests.testFillScreenPreferenceRoundTrips`; menu item in `testPlaybackMenuHasEverything` | unit, UI | pass 2026-12-17 |
| Full screen (F) on the player window only; not while PiP has it | `MacPlayerTests.testBugFullScreenMenuFullScreensMainWindow`, `testBugHiddenForPictureInPictureIsDetected`, `testNoWindowIsNotHiddenForPictureInPicture`, `MacPlayerUITests.testBugFullScreenIsThePlayersAndEscapeLeavesIt` (now checks the window really grows: it passed with no full screen before); MANUAL D6 | unit, UI, manual | pass 2026-12-17 |
| Picture in Picture (P), mpv hand-over | `MacPlayerTests.testPictureInPictureMenuIsOffWithNoController`; MANUAL N3 | unit, manual | built (not run: Aquarium was open on this Mac) |
| SharePlay start / leave | MANUAL N5 | manual | manual |
| SharePlay "Start from whose progress?" in the player window, as a sheet (a Mac alert shows three buttons and dropped Keep Watching Here, found 2026-11-19); the pick moves playback (made-up friends via AQUARIUM_TEST_SHAREPLAY_PROGRESS) | MacSharePlayUITests.testWhoseProgressIsAskedAndThePickIsWherePlayGoes | UI | pass 2026-12-17 |
| SyncPlay from the "…" card | MANUAL N5c; logic in SyncPlayWireTests, GroupOrderTests | unit, manual | manual |
| SyncPlay in the Playback menu: Watch Together with SyncPlay… asks which group; in a group, Leave SyncPlay (2026-12-17) | MacPlayerUITests.testSyncPlayFromThePlaybackMenu | UI | pass 2026-12-17 |
| SharePlay with no call opens the share picker (2026-12-17) | MANUAL N5b2 | manual | manual |
| Dock icon: Settings ▸ General ▸ Dock Icon shelves in a sheet, kept and put back at launch, drawn with a Mac icon's margin (2026-12-17) | MacDockIconTests (4), MacDeepWaterUITests.testDockIconChoiceIsKept; MANUAL D1–D4 | unit, UI, manual | pass 2026-12-17 |
| Show Panel (⌘K) | `MacPlayerUITests.testShowPanelOpensInfo` | UI | pass 2026-12-17 |
| Stop (⌘.) from any window | `MacPlayerUITests.testStopFromAnyWindow` | UI | pass 2026-12-17 |
| Picture's right-click menu | `MacPlayerUITests.testRightClickOnThePicture` | UI | pass 2026-12-17 |
| Controls follow the pointer, hide after the setting | `MacPlayerTests.testPointerLeavingHidesTheControls`, `testControlsHideAfterTheSettingsInterval`, `testMacHidesControlsSoonerThanATouchScreen`, `MacPlayerUITests.testControlsAppearUnderThePointerAndHideAfterwards`, `testBugControlsTakeAClickAsTheyAppear` | unit, UI | pass 2026-12-17 |
| Transport buttons reach the server | `MacPlayerUITests.testPlayPauseButtonReachesTheServer`, `testSkipButtonsMoveTenSeconds` | UI | pass 2026-12-17 |
| Resume reported / honoured | `MacPlayerUITests.testResumePositionReportedOnStop`, `testResumeStartsWhereTheServerSays` | UI | pass 2026-12-17 |
| Engine on the Mac (policy, mpv when asked, DTS → mpv) | `MacPlaybackCoreTests` (8 engine tests), `MacPlayerUITests.testPlaybackRunsOnMPVWhenAsked`, `testDTSFilmPlaysThroughMPVAutomatically` | unit, UI | pass 2026-12-17 |
| mpv TLS (tls-verify, bundled roots) | `MacPlaybackCoreTests.testBugMpvAcceptsAnyCertificate`, `testTLSRootsShipInTheMacApp`, `testMPVOptionsTheMacKeepsShared`; MANUAL T1–T2 | unit, manual | built (not run: Aquarium was open on this Mac) |
| Sidebar Now Playing strip | `MacPlayerUITests.testMainWindowStaysUsableWhilePlaying`, `testSidebarNowPlayingPauses` | UI | pass 2026-12-17 |
| HDR, display moves, hwdec, power profile | MANUAL D1–D7, S3 | manual | manual |
| Media keys, Now Playing | MANUAL N1–N2 | manual | manual |

## Windows — `ItemWindow.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| `ItemWindowNavigator` push / back / navigate / binding | `MacNavigationTests.testNavigator…` (5) | unit | built (not run: Aquarium was open on this Mac) |
| `isWorkingWindow`, `keyNavigator` routing of push / navigate | `MacNavigationTests.testBugAlertsToastsRefreshHitEveryWindow`, `testPushWithATitleWindowInFrontOpensInThatWindow`, `testNavigateWithATitleWindowInFrontUsesThatWindow` | unit | built (not run: Aquarium was open on this Mac) |
| `Route` coding for window restoration | `MacNavigationTests.testRoutesSurviveEncodingForWindowRestoration` | unit | built (not run: Aquarium was open on this Mac) |
| Title window, library window, one per title | `MacWindowsUITests.testTitleWindowHasItsOwnPages`, `testSameTitleTwiceIsOneWindow`, `testLibraryWindowFromTheSidebar` | UI | pass 2026-12-17 |
| Window closes when the account changes | `MacWindowsUITests.testTitleWindowClosesOnSignOut` | UI | pass 2026-12-17 |
| Alerts on the window being worked in | `MacWindowsUITests.testBugAlertShowsOnTheWindowBeingWorkedIn` | UI | pass 2026-12-17 |
| Main window minimum size; pages don't grow it | `MacWindowsUITests.testBugMainWindowNoMinimumSize`, `testBugPushedPageGrowsMainWindow` | UI | pass 2026-12-17 |

## Sidebar — `MacSidebar.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| Groups (top / Libraries / Live / You) | `MacSidebarTests.testGroups…` (4), `MacDeepWaterTests.testSidebarGroupHeadingsAreDeepWaters`, `MacBrowseUITests.testSidebarHasHomeLibrariesLiveTVFavoritesDownloads` | unit, UI | pass 2026-12-17 |
| Re-click goes to the top; the selecting click doesn't | `MacSidebarTests.testClickThatMovedTheSelectionIsNotAReclick`, `testBugSidebarSlowClickResetsSection`, `testTapLongAfterAnArrowKeyMoveIsAReclick`, `testSecondTapOnSelectedRowIsAReclick`, `testBugTapBeforeSelectionStillPairs`, `testSelectionMovedElsewhereDoesNotSwallowAReclick`, `testStaleTapDoesNotPairWithALaterArrowKeyMove` (`SidebarClickRule`), `MacBrowseUITests.testReclickingTheSelectedRowGoesToTheTop` (strict); MANUAL A3 | unit, UI, manual | pass 2026-12-17 |
| Row menu: Open in New Window, Refresh | `MacSidebarTests.testOpenInNewWindowOnlyForLibrariesFavoritesCollections`, `MacBrowseUITests.testSidebarRowMenuRefreshAndOpenInNewWindow` | unit, UI | pass 2026-12-17 |
| Downloads badge | `MacSidebarTests.testDownloadsBadgeIsTheTransferCount` | unit | built (not run: Aquarium was open on this Mac) |
| Footer account menu: add, settings, sign out (confirm / cancel) | `MacSignInUITests.testAccountMenuOffersAddSettingsAndSignOut` (chooses by type-select: the items aren't in XCUITest's tree), `testSignOutAsksFirstAndCancelKeepsYouIn`, `testSignOutReturnsToSignIn`, `testAddAccountOpensTheSignInSheet`; MANUAL A1 | UI, manual | pass 2026-12-17 |
| Switch account | not automated: the suite has one Mac account signed in; needs a second saved account (`suite-spare1`) — see "No automated test" | — | — |
| Mac section symbols, no Settings / Search rows; Music and Audiobooks in the Libraries group | `MacSidebarTests.testMacSymbols`, `testMacSidebarHasNoSettingsOrSearchRow`, `testMusicAndAudiobooksGroupWithTheLibraries`, `MacSectionsUITests.testMusicSectionOnTheMac` | unit, UI | pass 2026-12-17 |

## Mac views — `*+Mac.swift`, `MacStyles.swift`, `MacViewOptions.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| `HeroCarousel` height, turning, chevrons, dots, arrows | `MacViewLogicTests.testHeroIsA2point4To1BandHeldBetween280And520`, `testHeroTurnsWrapAtBothEnds`, `MacBrowseUITests.testMediaBarPagesWithChevronsAndArrowKeys`, `testMediaBarDotsJumpToAPage` | unit, UI | pass 2026-12-17 |
| `MacHeroButtonStyle` (white Play, glass Details) | `MacDeepWaterUITests.testBugHeroPlayVanishesWhenWindowNotKey`; MANUAL D9–D10 | UI, manual | pass 2026-12-17 |
| `ShelfLayout.fit`, shelf paging | `MacViewLogicTests.testShelf…` (3) | unit | built (not run: Aquarium was open on this Mac) |
| `MacHoverFill`, `PosterHover`, `macMenuAsLabel`, `macSelectable` | MANUAL D8 (hover is visual only) | manual | manual |
| `macOpensOnReturn` | `MacBrowseUITests.testBugReturnOnEpisodesPlaysTheEarliest` (Return on rows) | UI | pass 2026-12-17 |
| `macWindowSizedPage` | `MacWindowsUITests.testBugPushedPageGrowsMainWindow` | UI | pass 2026-12-17 |
| `spaceAlert` (not enough disk) | MANUAL "Things the UI runner can't do" | manual | manual |
| `MacEpisodeList` play choice, height, anchors, selection menu | `MacViewLogicTests.testBugReturnOnEpisodesPlaysRandomOne`, `testBugEpisodeListClipsLastRow`, `testEpisodeRowAnchors`, `MacBrowseUITests.testBugEpisodeListShowsTheLastEpisode`, `testBugReturnOnEpisodesPlaysTheEarliest` | unit, UI | pass 2026-12-17 |
| `LibraryFilters` per library | `MacViewLogicTests.testBugLibraryFiltersForgottenBetweenLibraries`, `testDefaultFiltersLeaveNothingBehind`, `testCorruptFiltersLoadAsDefaults`, `MacBrowseUITests.testBugFiltersRememberedPerLibrary` | unit, UI | pass 2026-12-17 |
| `LibrarySelectionMenu` offers and actions | `MacViewLogicTests.testSelectionMenuOffersOnlyWhatChangesSomething`, `MacBrowseUITests.testLibrarySelectionMenuMarksWatched` | unit, UI | pass 2026-12-17 |
| `LibraryNoResults` | `MacViewLogicTests.testBugEmptyLibraryBlamesFilters`, `testNoResultsWording`, `MacBrowseUITests.testLibrarySearchFieldNarrowsAndNoResultsClears` | unit, UI | pass 2026-12-17 |
| Library search request (`/Items?userId=`) | `MacClientTests.testBugMacLibrarySearchOnOldUsersRoute` | unit | built (not run: Aquarium was open on this Mac) |
| Library table layout, sort, filters, paging tiebreak | `MacBrowseUITests.testLibraryTableLayout`, `testLibraryGridSortAndFilters`, `MacViewLogicTests.testBugLibraryPagingStopsShort` | UI, unit | pass 2026-12-17 |
| `MacViewOptions` | `MacViewOptionsTests.*` | unit | built (not run: Aquarium was open on this Mac) |
| Guide: type-select, day label, selection, double-click interval, ruler keys | `MacViewLogicTests.testTypeSelect…` (3), `testGuideDayLabel`, `testGuideSelectionIsAValue`, `testDoubleClickIntervalIsTheSystems`, `testGuidePreferenceKeysTakeTheLatest` | unit | built (not run: Aquarium was open on this Mac) |
| Guide: ruler position, popover, context menu, play a channel | `MacSectionsUITests.testGuideShowsTheQAChannels`, `testBugGuideRulerRuns90MinAhead`, `testProgrammePopoverAndContextMenu`, `testPlayAChannel`, `testTypeToSelectAChannel` | UI | pass 2026-12-17 |
| Guide ▸ Copy Title (`GuidePasteboard`) | MANUAL (clipboard is shared with the person at the Mac) | manual | manual |
| Downloads page (`MacDownloadsView`, rows, tiles, menus, delete confirm) | `MacSectionsUITests.testDownloadsPageWhenEmpty`, `testDownloadPlayAndDelete`, `testDownloadsManageMenu` | UI | pass 2026-12-18 (`testDownloadPlayAndDelete` failed on 2026-12-17 while the test build shared the installed copy's app id; it has its own now) |
| The Downloading row for a download whose fixing the server's absence stopped: "Fixing N parts — waiting for the server" (same wording code as the iPhone's row) | DownloadRepairServerTests (shared); not driven on the Mac's screen | unit | shared tests pass 2026-12-20 on iOS; Mac screen not run |
| A finished stream found with a fault downloads again by itself (once), with the striped bar and why; the second copy is checked under Downloading | `MacSectionsUITests.testADownloadWithPartsMissingIsDownloadedAgainByItself` | UI | not run since the change; fail 2026-12-20 before it: the converted download itself fails on the Mac before it is checked ("The download finis…" on the Failed list; both packages AVFoundation wrote are whole) |
| Downloads: Show in Finder (`DownloadManager.reveal`, `revealInFinder`) | MANUAL K4 | manual | manual |
| Download folders on the Mac, test-mode isolation | `MacPlaybackCoreTests.testDownloadsLiveInTestModesOwnFolder`, `testDownloadFolderPerItemIsDirectlyUnderTheRoot`, `testRootIsMadeWhenAskedFor` | unit | built (not run: Aquarium was open on this Mac) |

## Shell, Home, browsing (shared views as the Mac draws them)

| Function | Test | Kind | Status |
|---|---|---|---|
| Sign-in (password, wrong password, disabled account), Quick Connect, relaunch | `MacSignInUITests.*`; MANUAL A5 (VoiceOver on the Quick Connect code) | UI, manual | pass (Quick Connect crash fixed cb59aa6) |
| Sign-in shows the one-word wordmark (bubble for the dot on the i), read as "Aquarium" | `MacSignInUITests.testSignInShowsTheWordmark` | UI | pass 2026-12-17 |
| Authorization header ASCII on a Mac | `MacClientTests.testAuthorizationHeaderIsASCIIOnAMac` | unit | built (not run: Aquarium was open on this Mac) |
| Avatar URL (`/UserImage`) | `MacClientTests.testBugAvatarOnOldUsersRoute` | unit | built (not run: Aquarium was open on this Mac) |
| Home: Continue Watching, Next Up, toolbar, See all | `MacBrowseUITests.testHomeShowsContinueWatchingAndNextUp`, `testToolbarSearchRefreshAndPlayFeatured`, `testShelfHeadingOpensSeeAll` | UI | skipped 2026-12-17 (testShelfHeadingOpensSeeAll) |
| Dock menu items from Home's rows | `MacAppShellTests.testDockMenuItemsDedupeAndStopAtFive`, `testDockMenuEpisodeTitleIsTheShowAndSubtitleTheEpisode`, `testClearDockMenu` | unit | built (not run: Aquarium was open on this Mac) |
| Search (sidebar field, results, recents, Unicode) | `MacBrowseUITests.testSidebarSearchFindsTheFXLongTitles`, `testSearchRemembersRecentTerms`, `testUnicodeTitleOpens`, `MacNavigationTests.testSidebarFieldReturnShowsSearch`, `testSearchStaysTheSelectionOnAMac`; MANUAL A2 | UI, unit, manual | pass 2026-12-17 |
| Favorites | `MacBrowseUITests.testFavoritesListsTheBaselineFavourites` | UI | pass 2026-12-17 |
| Title page (actions, favourite, watched), series, person | `MacBrowseUITests.testFilmPageHasPlayFavoriteWatchedDownload`, `testFavoriteButtonReachesTheServer`, `testBugFavoriteThenWatchedLosesOne`, `testSeriesPageListsSeasonsAndEpisodes`, `testPersonPageFromCast`, `MacClientTests.testFavoriteAndWatchedRequests` | UI, unit | pass 2026-12-17 |
| Show's Play picks the episode in progress | `MacClientTests.testBugShowPlayOffersS1E1`, `testShowWithNothingInProgressFallsBackToNextUp` | unit | built (not run: Aquarium was open on this Mac) |
| Context menus on posters | `MacBrowseUITests.testPosterContextMenuMarksWatchedAndFavorite` | UI | pass 2026-12-17 |
| Toasts → alerts / silence on a Mac | `MacAppShellTests.testErrorToastBecomesAnAlert`, `testAlertTitles`, `testFooterMessagesAreNotSaid`, `testSignOutFailureIsStillSaid`, `testInfoToastStaysAToast`, `testPresentAlertOnAMacIsAnAlert`, `testASecondAlertReplacesTheFirst` | unit | built (not run: Aquarium was open on this Mac) |
| Direct play / Dolby Vision on the Mac | `MacPlaybackCoreTests.testMP4PlaysAsAFileAndMKVDoesNot`, `testBugDolbyVisionGreenPurple` | unit | built (not run: Aquarium was open on this Mac) |
| Music (since 2026-12-17): sidebar row, Discover and Library pages, an album, the mini player at the foot of each page (Next moves on), Now Playing sheet with the Mac's volume slider, Audiobooks section | `MacSectionsUITests.testMusicSectionOnTheMac`, `MacMusicUITests.*` (5) | UI | pass 2026-12-17 |
| Now Playing's "…" menu: Go to Artist and Go to Album put the player away and show the page | `MacMusicUITests.testNowPlayingMenuPagesPutThePlayerAway` | UI | written 2026-12-27, not run |
| Music menu (⌥⌘P play/pause, ⌥⌘→ ⌥⌘← next/previous, shuffle, repeat, ⌥⌘N Now Playing, Stop) | `MacMusicUITests.testMusicMenu` | UI | pass 2026-12-17 |
| Blank shelves, lists, grids and the hero are no wider than the page while it loads | `SkeletonWidthTests` (shared) | unit | new 2026-12-24, not yet run on the Mac |
| Music on Home (Recently Played, New Music), in Search, and Music & Audiobooks rows on Downloads | MANUAL M3–M4 | manual | manual |
| Live TV row / guide | see Guide above | UI | built (not run: Aquarium was open on this Mac) |

## Settings — `MacSettingsWindow`

| Function | Test | Kind | Status |
|---|---|---|---|
| Basic and advanced mode: which settings are advanced on this platform and what basic holds them at; basic holds every one and advanced brings back what was set; basic settings untouched; the mode stays on the device | SettingsModeTests (shared) | unit | pass 2026-12-12 (Mac unit run) |
| Basic mode: a tab's advanced rows are behind an Advanced row at its foot, greyed; advanced mode, the switch at the foot of General, puts them back among the others | `MacSectionsUITests.testBasicModePutsAdvancedRowsInEachTabsMenuAndAdvancedBringsThemBack`, `testEverySettingsPaneOpens`, `testVideoSettingsChangeTheEngine`, `testStorageHasTheDownloadLanguageAndGeneralTheDiagnosticLog` | UI | pass 2026-12-17 |
| Server Dashboard rows are on Account | `MacAdmin*Tests` | UI | changed back to Account 2026-12-12, not run |
| ⌘, opens; every pane | `MacSectionsUITests.testSettingsWindowOpensWithCommandComma`, `testEverySettingsPaneOpens` | UI | pass 2026-12-17 |
| Video ▸ engine → About shows it | `MacSectionsUITests.testVideoSettingsChangeTheEngine`, `MacPlaybackCoreTests.testEngineDescriptionFollowsTheSetting` | UI, unit | pass 2026-12-17 |
| Account ▸ Sign Out asks; ▸ + opens the sheet in front | `MacSectionsUITests.testSettingsSignOutAsks`, `testBugAddAccountSheetOpensBehindSettings` | UI | pass 2026-12-17 |
| Video ▸ no Night mode row (neither engine on a Mac can compress the sound) | `MacSectionsUITests.testBugNightModeToggleDoesNothing` | UI | pass 2026-12-17 |
| Theme | `MacDeepWaterUITests.testScreensInLightAndDark` | UI | pass 2026-12-17 |
| Theme turns every window at once, Dark back to Match system included (2026-12-13: the app's appearance, not each window's colour scheme) | `MacDeepWaterUITests.testThemeTurnsTheWindowsAtOnce` | UI | pass 2026-12-17 |
| Preferences kept apart in test mode | `MacViewOptionsTests.testWritesGoToTheTestSuiteNotTheRealDefaults`, `MacPlaybackCoreTests.testTestModeIsOnAndStateIsApart` | unit | built (not run: Aquarium was open on this Mac) |

## Requests through Seerr — `Views/Seerr/`

Against the stand-in Seerr server (TESTING.md). Run 2026-11-16 (the class alone; the Mac screen suite as a whole is still switched off): 3 pass.

| Function | Test | Kind | Status |
|---|---|---|---|
| Search with Seerr slower than the library: blank cards hold Seerr's row, "No matches" waits for it (shared `SeerrSearchSection`) | — (PhoneRequestsTests.testSeerrsRowHoldsBlankCardsUntilItAnswers on iPhone) | not run here | new 2026-12-12, built not tested on this platform |
| Sidebar gains Requests (under You); no window of its own | MacRequestsUITests.testTheSidebarGainsRequests, MacSidebarTests.testRequestsSitsWithWhatIsYours | UI, unit | pass 2026-12-17 |
| Sidebar search offers a title, its page requests it | MacRequestsUITests.testSearchOffersARequestAndThePageMakesIt | UI | pass 2026-12-17 |
| Settings → Account: connect by address (http warning, no password typed) | MacRequestsUITests.testConnectingInSettings | UI | pass 2026-12-17 |
| The Seerr page: each browse row a placeholder until it lands, the foot credits Seerr and TMDB | MacRequestsUITests.testRowsShowTheyAreLoadingAndThePageCreditsSeerrAndTMDB | UI | pass 2026-12-17 |

## Deep Water

| Function | Test | Kind | Status |
|---|---|---|---|
| Tokens (radius 14, Mac metrics, accent/link) | `MacDeepWaterTests.*` (5) | unit | built (not run: Aquarium was open on this Mac) |
| Hero bleed, white Play, title page two columns, pinned library header, chips | `MacDeepWaterUITests.*` (6) | UI | built (not run: Aquarium was open on this Mac) |
| How it looks, light and dark | screenshots from `MacDeepWaterUITests.testScreensInLightAndDark`; MANUAL D8 | UI, manual | pass 2026-12-17 |

## No automated test, and why

- **Switch account** from the sidebar menu: needs two accounts saved in the test session; the launcher signs in one. Could be added with a second `launch(reset:false)` signing in `suite-spare1` — left out because the spare accounts are shared with the iPhone and iPad agents.
- **Dock click / Dock menu actions, Finder reveal, clipboard, NSAlert fallback**: outside the app window XCUITest drives, or touch state shared with the person at the Mac. MANUAL K1–K5.
- **PiP, AirPlay, SharePlay, Handoff, Spotlight, media keys, HDR, sleep/wake, power source**: system UI or hardware. MANUAL.
- **Hover fills, the selection ring**: visual only. MANUAL D8.
- **Not enough disk space alert**: needs a nearly full volume. MANUAL.
- **Offline shell on the Mac (`[.downloads]` only)**: needs the server unreachable mid-run; the Mac suite shares the QA server with the other agents, and stopping it is not allowed. The suite has the switch proxy since 2026-12-23 (`MacDownloadLineUITests`), so a test for this can now be written.
- **mpv dropout counted as the end of the title** (open bug, MANUAL T4): needs a network cut during playback.

## Run state (2026-11-13, `claude/fix-mac`)

- **Unit** (`TestPlans/Unit`, Mac): 285 tests, all pass (166 Mac, 3 of them new for
  `SidebarClickRule`; the rest shared).
- **UI** (`TestPlans/Mac`, `-collect-test-diagnostics never`, `TEST_RUNNER_AQUARIUM_QA_DIR`
  set), 122 tests, `suite-reset.py suite-mac` before each run:
  - first run after the fixes: 118 pass, 1 skip, 3 failures (Add Account under AutoFill; close-window
    stop and quality-while-paused watching a session an earlier test left), fixed in fa17510,
    af73c54 and c97090a;
  - run 2 (automation mode without authentication): 120 pass, 1 skip, 1 failure — the downloaded
    film's tile "not hittable" to a right-click, fixed in 815fe75;
  - run 3: **121 pass, 0 failures, 1 skip**.
  The skip is `MacBrowseUITests.testShelfHeadingOpensSeeAll`: the shelf it looks at has no See all
  with the baseline fixtures.
- No expected failures left: the four bugs (restored black player window, Escape, sidebar
  re-click, Night mode row) are fixed and their tests strict.

### What XCUITest can't do on this Mac (found 2026-11-13)

- `press(forDuration:)` reaches nothing in the app: tests click with
  `click(forDuration:thenDragTo:)` or `click()`.
- Menus popped up from a SwiftUI `Menu` in a window (Download, Quality on a title page, the
  account row) are not in the element tree; context menus and the menu bar are.
  `chooseInOpenMenu` picks from them by type-select; MANUAL lists looking at them.
- The sidebar search field's recent-terms list is a pop-up outside the tree (↓ Return picks
  from it).
- Mac episode rows are never "hittable" and their own `click()` tries to scroll the list
  rather than the page: `scrollIntoView` + `clickCentre`.
- Alert buttons lose their SwiftUI identifiers ("action-button-1"): by title.
- `app.screenshot()` fails with the window on a second display; the base class attaches every
  display's screenshot on a Mac.
- The QA server keeps sessions earlier tests left "playing", with their position and activity
  moving on: `macSessions` leaves out the sessions there before the launch.
- Menu-bar items and pop-up/context menu items do **not** carry their `TestID` identifiers on a Mac
  (they read `menuAction:`); tests fall back to titles.
- The UI runner is sandboxed: `QA.folder` resolves inside its container unless
  `AQUARIUM_QA_DIR` is passed (`TEST_RUNNER_AQUARIUM_QA_DIR=…`).
- Shared `JellyfinAPI.sessions()` sees nothing (`ControllableByUserId`); the Mac tests use
  `macSessions()` in `MacUISupport.swift`.

## Delete from Server (added 2026-11-26) — `Views/ServerDelete.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| When Seerr's way is offered (rights, Radarr/Sonarr set up, title on one, 4K), what removing asks of Seerr, Jellyfin's delete call, the menu entry's rule, the dialog's choices and wording | `ServerDeleteTests` (AquariumTests/Shared) | unit | pass 2026-11-26 (iPhone, Apple TV, Mac) |
| Not offered in a card's menu to an account that may not delete | `MacBrowseUITests.testPosterContextMenuMarksWatchedAndFavorite` | UI | pass 2026-12-17 |
| Against a real Seerr, Radarr and Sonarr (`AquariumQA/arr`): the title page's button and a card's menu both offer Delete from Server, the question has Jellyfin, Seerr and Both, leaving it deletes nothing; Both takes a show off Sonarr and out of Jellyfin | `MacServerDeleteLiveTests` (3 tests; skip when the stack is down) | UI, live | pass 2026-11-26 |
| Server chapters become the player's list when streaming; one chapter is none (`PlayerModel.chapters(fromServer:)`) | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| A quality change under Auto is made between two players on the clock (2026-12-10): opened behind the picture, swapped as it arrives, a few seconds after play when paused (2026-12-11), in the one player for SharePlay/AirPlay/PiP; how far ahead it opens; a draining read-ahead sizes its own step | AVEngineHandOverTests, HandoverLeadTests, AdaptiveQualityTests (shared) | unit | pass 2026-12-10 (Mac); on a real slow line only on the iPhone simulator |
| A step down's notice goes by where the change is really made, not over missed tries (33 s, 2026-12-12); a change made at once is announced at once | `BitrateNoticeTimingTests.testAChangePutOffIsAnnouncedBeforeWhereItIsMade`, `testAChangeMadeAtOnceIsAnnouncedAtOnce` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the Mac |
| The original file picked by hand on a line too slow for it: a small orange signal meter with a "!" at the top left, no words, gone by itself; none on a fast line, on Auto, a download or live TV; the quality is never changed, and the worded "can't keep up" card stays away (2027-01-01) | MacSlowConnectionUITests (switch proxy), ConnectionWatchTests, SlowLineWarningTests | UI, unit | pass 2027-01-01 |
| Auto is transcode-only (2026-12-15): its best is the transcode at the file's own size; it never opens at or climbs to the original | `AutoTranscodeOnlyTests` (shared) | unit | see latest report |
| A climb that fails goes back to the rung it left, not the rung between, and the climb is held under the rung that failed, not at the rung gone back to (2026-12-31; a real Apple TV went 1440p → 4K → 720p → 4K → 480p). Any other rung is still sized by the line's reading where that is lower | `AutoHeavyTopTests` (shared): `testAClimbThatStallsGoesBackToTheRungItLeftAndNotTheRungBetween`, `testAnOrdinaryRungThatFailsIsStillSizedByALineThatFellFurther`, `testTheClimbIsHeldUnderTheRungThatFailedAndNotAtTheRungGoneBackTo`, `testAfterTheHoldTheRungThatFailedMayBeTriedAgain`, `testAClimbThatCouldNotBeLinedUpIsHeldUnderTheRungTried`, `testAStreamThatFailedJustAfterAClimbGoesBackToo`; `AdaptiveQualityTests` (three changed to match) | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| A top that takes more than its rung (the copy of a heavy file's picture, `Quality.autoTopNeed`): climbed to only on the longer speed test (eight seconds, the slowest of its downloads, `SpeedCheck.sustainedRead`), a short check goes as far as the rung under it; failing, it goes back to the rung it left whatever trickled in, and is given up for the rest of the film (also when it gives ground within three minutes of opening, or could not be lined up); the file itself stalling under Auto does not step down to a copy of the same weight; a longer test that falls short holds the top off ten minutes so it is not timed again every two | `AutoHeavyTopTests` (shared), `AutoTranscodeOnlyTests.testAClimbToAHeavyTopWaitsForALineThatCarriesIt` | unit; scripted 2027-01-01 on the Apple TV sim, QA Show S01E22 (79 Mbps 4K HDR) through a private proxy that sends 80 MB at full speed and then 60 Mbps: the short check read 21 Gbps, the longer one 60.7 Mbps, and Auto climbed 720p → 1440p and not to the 4K copy | unit pass 2027-01-01 (iPhone and Apple TV sims); real Apple TV not run (`TV/MANUAL.md`, "A heavy 4K film under Auto") |
| An HDR title that Auto has shown as the server's SDR conversion is kept to SDR for the rest of it (2027-01-01; asked for after a real Apple TV changed colour at each move across its top). Every stream Auto asks for afterwards carries the SDR-only condition (`DeviceProfile.sdrOnlyCondition`, `PlayerModel.keepsSDR`), so its top is the server's conversion at the rung's own bitrate and not the copy of the file's picture, and is an ordinary rung to the policy (`AdaptiveQuality.topTakesItsRung`: a short check climbs to it, a failed climb is held and not given up for the title). Unchanged: an HDR title that stays at its top, an SDR title, a quality picked by hand, Live TV, Auto off. Another title, a fresh start and a hand pick clear it | `AutoKeepsSDRTests` (shared), 34 tests: what counts as HDR (`Quality.isHDR`) and as a conversion (`Quality.autoConverts`), when the condition is asked for, the PlaybackInfo bodies (88.8 Mbps and no condition at an HDR top; 20 Mbps with it on a step down; 36 Mbps with it once kept), both device profiles, the resets, and the policy's treatment of the top | unit | unit pass 2027-01-01 (iPhone and Apple TV sims); on this platform nothing was played: `MANUAL.md`, "An HDR film under Auto keeps one colour". Scripted run on the Apple TV sim only (`TV/COVERAGE.md`) |
| A step down that the read-ahead's fall asks for is sized by the fall from one lump to the next where the stream arrives a segment at a time (`AdaptiveQuality.fallBetweenLumps`), and the engine's own reading is left out of that sum; a lump that is overdue is a line that has changed, and the fall is read as it stands. (2027-01-01: a 76 Mbps stream on a steady 55 Mbps line went 4K → 480p, sized by a twentieth of the stream, because between two whole segments the read-ahead falls a second a second.) The "auto move: down" log line says which figure sized the step (`Decision.sizing`) | `AutoLumpyArrivalTests` (shared): `testASteadyLineTwoThirdsOfAHeavyFilmStepsDownOneRungAndNotFive`, `testAReadingOfOneSegmentDoesNotSizeAStepTheLumpsHaveMeasured`, `testTheSameFilmOnALineThatAllButDiesStillGoesAllTheWayDown`, `testWithNoReadingALineCarryingHalfIsSizedAtHalfAndNotATwentieth`, `testWithNoReadingALineThatDiesIsStillSizedByTheFallItself`, `testAReadAheadThatFallsSmoothlyIsReadAsItAlwaysWas` | unit | unit pass 2027-01-01 (iPhone and Apple TV sims); scripted run on the Apple TV sim only (`TV/COVERAGE.md`) |
| The read-ahead rules by what the stream weighs (2027-01-01): where mpv's cache is a size in bytes that holds only a few seconds of a heavy film, "low" and "healthy" are shares of what it can hold (`PlaybackEngine.runwayCap`), so a full small cache is neither stuck low nor short of playing cleanly, while the same seconds in a cache with room still are; the end of the film in hand is not a read-ahead running down | `AutoReadAheadByWeightTests` (shared): `testAFullSmallCacheIsNotAReadAheadStuckLow`, `testTheSameSecondsWithRoomForMoreAreStuckLow`, `testASmallCacheNearlyEmptyIsStillLow`, `testAFullSmallCacheCountsAsPlayingCleanly`, `testTheEndOfTheFilmInHandIsNotAReadAheadRunningDown`, `testTheSameReadAheadMidFilmStillStepsDown` | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| An opening under Auto that is nearly ready (2027-01-02): with the line bringing it in at the film's own rate, short of the usual headroom, it is given the 6 s a new conversion would take before it is given up, and its first short stall is not taken for a line too slow; a line under the film's rate is stepped down from at 8 s as before | `AdaptiveQualityTests` ("An opening that is nearly ready"), `AutoQualityScenarioTests.testAnOpeningNearlyReadyIsNotReopened`, `AutoOpeningTests.testAnOpeningNearlyReadyIsReopenedOnlyOnceItsWaitIsOver`, `ConnectionWatchTests` (shared) | unit | the same code; not run on a Mac |
| mpv's cache grows to hold thirty seconds of the stream playing, to 400 MiB at most (`MPVEngine.Tuning.grown`; 150 MiB is fourteen seconds of an 87 Mbps film), is the tuning's again with every stream opened, and a cache full by its bytes gives no reading of the line | `AutoReadAheadByWeightTests` (shared): `testACacheThatHoldsTwelveSecondsGrowsToHoldThirty`, `testItGrowsNoFurtherThanTheMost`, `testACacheWithSecondsEnoughIsLeftAlone`, `testALineStillFillingItSaysNothingOfItsSize`, `testItDoesNotGrowByASliver`, `testAPhonesCacheStaysAsItIs`, `testHowMuchOfAStreamACacheHolds`; the engine side (setting mpv's option, the reading) has no automatic test | unit; scripted | unit pass 2027-01-01; not run on the Mac (the Mac app compiles with it; the Apple TV sim run is the only one) |
| A master playlist that lists the same stream again (Jellyfin after a copy of an HDR picture: the copy, then SDR encodes at the same size and rate) is followed to the first, so the copy is opened from a playlist cut to its place: one server start, not two | `PlaylistFromPlaceTests.testTheSameStreamOfferedAgainIsFollowedToTheFirst`, `testStreamsOfDifferentSizeOrRateAreAChoice`, `testAnAttributeIsReadPastTheCommasInAQuotedOne` (shared) | unit; scripted 2027-01-01 on the Apple TV sim: S01E22's 4K copy opened at 30 s from a playlist beginning at 18 s, first frame 2 s after the open | pass 2027-01-01 (iPhone and Apple TV sims) |
| A read-ahead the player threw away, and one wait reported twice, don't give the original up (demo server, 2026-12-11) | `AdaptiveQualityTests.testAReadAheadThrownAwayIsNotASlowLine`, `testAStallReportedTwiceIsOneStall` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the Mac |
| A title Auto opened is not given the 90 s a picked quality is before it may step down (2026-12-11) | `AdaptiveQualityTests.testAStreamAutoPickedIsNotGivenTheTimeAPickIs` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the Mac |
| An Auto move the server doesn't answer is asked for once more, then left: the picture plays on (was "This didn't play", 2026-12-12) | `AutoQualityChoiceTests.testAnAutoMoveTheServerDoesNotAnswerLeavesThePicturePlaying` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the Mac |
| A reload keeps the last frame until the new picture (7 s of black, 2026-12-11); a change missed is tried again where it can be met | `AVEngineHandOverTests.testAReloadHoldsTheLastFrameUntilTheNewPicture`, `testAChangeMissedIsTriedAgainFarEnoughAhead`, `testAStreamReadyLateIsChangedAheadOfThePicture` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the Mac |
| Text subtitles on Apple's player are drawn by the app: which are drawn (not picture, ASS, mpv, live, AirPlay), the stream asked for without them, no reopen, the server's file read from bytes | DrawnSubtitleTests (shared) | unit | pass 2026-11-29 |
| Subtitle names lose codec and "External"; a file mpv adds reopens nothing; "reopens the stream" said once, not on a download | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Quality card and Info share one set of words; a new wrapper with nothing re-encoded is "Original, rewrapped" | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Quality and download ladders offer nothing bigger than the file (a wide film keeps its width's rungs; the smallest always stays) | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| A sign-in the server ended says whose and where | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| Downloading again: an item, season or series on its way starts over at the rung chosen; Stop Downloading takes it away; the warning and menu sizes | DownloadRedoTests, DownloadSizeTests (shared) | unit | pass 2026-12-05 |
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
| With a real server: the encode stopping on cancel/pause/delete; a lookup across a server restart; Retry after a changed source | MANUAL (Transfers, 2026-12-23) | manual | not run |
| Another account's downloads in Up Next: the note in orange, a Start button and Remove on the row | MANUAL.md "Downloads and a change of account" | manual | not run |
| Download menus while downloading (film, poster menu, season, series, music) | MANUAL.md "Downloading again" | manual | not run |

## Server dashboard, phase 1 (added 2026-12-05)

Settings › Account's Server Dashboard rows (administrators only) and the
read-only pages: Overview, Active Sessions, Activity, Logs and a log file.
UI tests sign in as `suite-admin`, the QA server's one administrator.

| Function | Test | Kind | Status |
|---|---|---|---|
| Admin flag from `/Users/Me` policy (admin, ordinary, missing policy, no answer keeps it, per account); a 401/403 drops it (keeping the session) only when `/Users/Me` then says not an administrator: still one, or no answer, keeps the dashboard, quiet calls included; a 500 keeps it | `AdminDashboardTests.testAdministratorFromPolicy`, `testOrdinaryAccountIsNotAdministrator`, `testMissingPolicyIsNotAdministrator`, `testNoAnswerKeepsTheFlag`, `testFlagIsPerAccount`, `testForbiddenDropsTheFlag`, `testUnauthorizedWithLiveTokenDropsTheFlag`, `testRefusalWhileStillAnAdministratorKeepsTheDashboard`, `testRefusalWithNoAnswerFromMeKeepsTheDashboard`, `testAQuietCallsRefusalKeepsTheDashboard`, `testServerErrorKeepsTheFlag` | unit | pass |
| Page states: loading → loaded / failed / not allowed; a failed refresh keeps what is shown | `AdminDashboardTests.testRefusalBecomesNotAllowedState` | unit | pass |
| Decoding: system info, storage (disks grouped, 404 = none), sessions (window 960, playing first, lines, transcode summary and reasons, play methods incl. remux = Direct Stream), activity paging and severity, log files newest first, log name encoded, log text split/kept to the last 50,000 lines, filter, severity | `AdminDashboardTests` | unit | pass |
| The rows are absent for an ordinary account | `MacAdminDashboardTests.testDashboardIsAbsentForAnOrdinaryAccount` | UI | pass 2026-12-17 |
| The rows are there for an administrator; Overview, Active Sessions (with this device's own session), Activity, Logs and the newest log file each open and show what the server answers | `MacAdminDashboardTests.testDashboardPagesLoadForAnAdministrator` | UI | pass 2026-12-17 |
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
| A stand-in session is messaged, paused, resumed | `MacAdminActionsTests.testMessageAndPauseASession` | UI | pass 2026-12-17 |
| Scheduled Tasks lists tasks; Keyframe Extractor runs; the library scan is started and stopped | `MacAdminActionsTests.testTasksRunAndStop` | UI | pass 2026-12-17 |
| The stand-in's device is renamed and named back | `MacAdminActionsTests.testRenameADeviceAndBack` | UI | pass 2026-12-17 |
| Restart and Shut Down ask first, naming the server; saying no sends nothing | `MacAdminActionsTests.testPowerActionsAskFirst` | UI | pass 2026-12-17 |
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
| A throwaway user is added with a password and one library; Profile's Download off and Access's second library on are saved and read back from the server, each keeping the other; a new password signs in and the old one doesn't; Delete stays off until the exact name is typed, then deletes | `MacAdminUsersTests.testCreateEditSetPasswordAndDeleteAUser` | UI | pass 2026-12-17 |
| A deleted or renamed user leaves the Users list at once: the list reloads on the change itself, as returning to it doesn't reload it on a Mac (the deleted row stayed, fixed 2026-12-17) | `MacAdminUsersTests.testCreateEditSetPasswordAndDeleteAUser`, `AdminUsersTests.testDeleteUserTellsTheUsersList`, `testRefusedDeleteTellsNoOne` | UI, unit | pass 2026-12-17 |
| This account is marked You; its page offers no Delete and says why | `MacAdminUsersTests.testOwnAccountCantBeDeleted` | UI | pass 2026-12-17 |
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
| Libraries, Plugins (with Repositories and Catalog), API Keys and Backups each open and list what the server has | `MacAdminServerTests.testEachPageLoads` | UI | pass 2026-12-17 |
| A throwaway library is made on a folder chosen in the server's folder browser (path typed, gone to, chosen), with the whole options object; given a second folder; renamed (folders kept); Remove stays off until the exact name is typed, then removes it; the server's own libraries untouched | `MacAdminServerTests.testCreateAddAFolderRenameAndRemoveALibrary` | UI | pass 2026-12-17 |
| A throwaway API key is made and shown in full once; Hide masks it to its last four; Revoke asks first, then revokes it; other keys untouched | `MacAdminServerTests.testCreateAndRevokeAnAPIKey` | UI | pass 2026-12-17 |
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
| General, Playback, Networking, Branding and Live TV each open with the server's own values (library monitor delay, H.264 CRF, HTTP port, splash switch, the QA tuner listed, pre-padding in minutes) | `MacAdminConfigTests.testEachPageLoadsWithTheServersValues` | UI | pass 2026-12-17 |
| Networking refuses a port past 65535 (problem shown, Save off); a good port turns Save on and asks first, warning that the app's port changes; Cancel sends nothing (the server keeps its port) | `MacAdminConfigTests.testNetworkingRefusesABadPortAndWarnsBeforeCuttingAquariumOff` | UI | pass 2026-12-17 |
| Typing in a dashboard settings field keeps every character: the Changes section stays in place ("No changes yet." until there are some), so the field doesn't lose its typing when the first change appears ("70000" went in as "7", fixed 2026-12-17) | `MacAdminConfigTests.testNetworkingRefusesABadPortAndWarnsBeforeCuttingAquariumOff`, `testBrandingSignInMessageChangesReadsBackAndIsRestored` | UI | pass 2026-12-17 |
| As an administrator not given every library (Books, Music) and without control of other people's sessions: every dashboard page opens, and after each the page doesn't say not an administrator and the rows stay on Account (the 2026-12-05 Libraries bug) | `MacAdminRestrictedTests.testEveryPageKeepsTheDashboardForARestrictedAdministrator` | UI | pass 2026-12-17 |
| Same account: Scan on a library it isn't given and a message to a session each say why they're refused, nothing is delivered, and the dashboard stays | `MacAdminRestrictedTests.testRefusedScanAndMessageSayWhyAndKeepTheDashboard` | UI | pass 2026-12-17 |
| Branding's sign-in message is changed, read back from the server and on the reopened page, and put back | `MacAdminConfigTests.testBrandingSignInMessageChangesReadsBackAndIsRestored` | UI | pass 2026-12-17 |
| Saving General/Playback/Networking/Live TV on a real server, the restart that follows, a real cut-off, adding and removing tuners and XMLTV guides, discovery, Refresh Guide Data, the folder browser for paths | — | manual | MANUAL.md (Server dashboard, phase 5) |
| First-run intro: advanced path to the end as a sheet (no audio sync on a Mac), each slot holding its animation (held still), skip | MacIntroUITests | UI | pass 2026-12-12 |
| Intro animations: logic and drawing at every beat (appearance has no icon reel on a Mac; the fish gather round the application icon) | IntroAnimationTests (shared) | unit | pass 2026-12-12 |
| Intro animations in motion | MANUAL (First-run intro, step 4) | manual | not checked by eye on the Mac |
| "Transcode Not Available": Settings › Storage and Video say it, and stop saying it in the open window when transcoding arrives | MacTranscodeUnavailableUITests | UI | see the run 2026-12-21 |
| Transcode Not Available in the title, card and menu-bar menus; a real server | MANUAL (Transcode Not Available) | manual | not checked |

## Network cache and numbers from outside (2026-12-23)

| Function | Test | Kind | Status |
|---|---|---|---|
| Nothing asked of the server is kept by the system's network cache (2026-12-23; it held the sign-in password and tokens): the client's sessions and the one for single requests have no cache, the shared cache has no room, the file older versions wrote is deleted at launch and nothing else in its folder, the pictures' cache has a folder of its own | NetworkPrivacyTests (shared) | unit | compiled 2026-12-23; not run (Aquarium was open on the Mac, and the test build would quit it) |
| Numbers from outside never stop the app (2026-12-23): a guide's episode numbers past 100,000 or below 0 are not read; a SharePlay spot that is not a number, negative or past 30 days is dropped; `Format.clock` and `Format.whole` on 1e30, infinity and not-a-number; a trickplay sheet 0, negative or over 100 tiles a side, or a thumbnail over 8,192 pixels, is no thumbnail and no sheet is asked for; a box longer than any file ends the reading; a fragment at the end of time and a fault of any length can be read and described | OutsideNumbersTests, XMLTVEpisodeNumberTests, SharePlayProgressTests, PlayTrickplayStoreTests, StreamSeamsTests (shared) | unit | compiled 2026-12-23; not run (Aquarium was open on the Mac, and the test build would quit it) |
| On real hardware: no cache file after updating and signing in, pictures fetched again once | MANUAL (Network cache, 2026-12-23) | manual | not checked |
| The right to download (2026-12-23; the server's "Allow media downloads" switch was never read): which right each kind of download needs (the file as it is: downloads; a converted one: downloads and video conversion); an account without it queues nothing, restarts nothing and asks the server nothing; Download All Music is refused before the library is read; the right comes back with the server's answer (`TranscodeRights.downloadRefusal`, `DownloadManager.mayDownload`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| A title the server gave a new id is still seen as downloaded by the menus, and Delete Download deletes the copy that is here; a film by name and length, an episode by series, season and number; its own state first (`DownloadManager.status(matching:)`, `downloadedId(matching:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| A downloaded copy started from a page resumes where the page's item shows it was left when that is newer than anything the record knows, and not when the place here is newer or the page is older than the server's last word (`DownloadManager.resumeSeconds(of:asShownBy:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| Whole Series and season downloads are listed by the server at the moment of asking, a season that won't list is named in what the person is told and the rest is queued, and an empty season is not a failure (`DownloadBatch`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| A series' or season's count takes in an episode that arrived since it was last counted, keeps what it had when the refetch fails, and is forgotten when the account changes (`DownloadSizes.warm(again:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| Deleting the downloaded film that is playing closes the player and tells the server once where it was left; with no start heard by the server the place is owed and sent with the next sync; another download's delete leaves the player alone (`DownloadManager.delete`, `OfflineProgress.end(_:deleted:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| Deleting the song that is playing: with no server the next one plays or the player stops cleanly, with a server the same song is asked of the server; the song made ready to follow is let go without disturbing the one playing (`MusicPlayer.downloadWillBeDeleted`) | MusicAccountAndDeleteTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| Deleting the downloaded film that is playing in its own window: the player closes, the film goes, no error is left | MacDownloadLineUITests.testDeletingTheFilmThatIsPlayingClosesThePlayer | UI | built for the Mac 2026-12-23, not run (Aquarium was open) |
| A converted download on a slow line says what it waits for, then how far it has got; with the server gone it is kept, not failed; with it back it goes on by itself and finishes | MacDownloadLineUITests.testADownloadSaysHowItIsGoingAndGoesOnAfterTheLineIsCut | UI | built for the Mac 2026-12-23, not run (Aquarium was open) |
| A downloaded film played from its page plays the copy on the device, a file or a stream package, and asks the server for no stream; a quality or a version asked for by name, a failed copy, and one whose file has gone are streamed; a package that won't open is played from the server from the same place and marked to be made again, or, with no server, says so; it starts at the noted place, the top (asked to, resuming off, or watched to the end) or where it was told | DownloadPlaybackTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| A server's answer that comes after a sign-out or a change of account does not sign the old account back in (`JellyfinClient.checkOnline`) | ClientStubTests.testAProbeAnsweredAfterASignOutDoesNotSignBackIn (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| A transfer carried on under a sign-in replaced since (the account signed in again) is turned away with a 401 and starts over at once, in its own place, with no try used up; turned away under the present sign-in it is a try, and waits | DownloadPumpTests.testATransferAskedForUnderAReplacedSignInStartsOverAtOnceInItsPlace, testATransferTurnedAwayUnderThePresentSignInIsATry (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| The offline music index is each account's own (2026-12-23; it was one for the device): its own file, one account's stars and counts not shown to the next and back when it returns, a star given offline never sent under another account's name, pages told when it changes hands; the words when a followed playlist's new songs don't fit (`OfflineMusicIndex`) | MusicAccountAndDeleteTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| The Shortcuts download says how what it queued stands (running, paused, waiting for Wi-Fi, started behind, waits for the app) and waits a few seconds for a transfer to be handed to the system (`DownloadIntent.standing`, `queuedDialog`, `DownloadManager.waitUntilHandedOver`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| A transfer row says why a stream at nothing is not stuck, on iPhone, iPad and now the Mac (`TransferWaitNote`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 on iPhone; built for the Mac, not run (Aquarium was open) |
| Show in Finder makes no folder for what is not on disk (`DownloadManager.revealTargets`) | DownloadPermissionTests (shared, Mac only) | unit | built for testing 2026-12-23, not run (Aquarium was open) |
| Manage › Download All Music on the Mac, greyed out and saying why for an account that may not download; Settings › Storage says downloads are not available | MacDownloadPermissionUITests | UI | built for testing 2026-12-23, not run (Aquarium was open) |
| Download All Music's sweep and alert, the waiting notes on a real transcode, Show in Finder, a really restricted account | MANUAL (Downloads on the Mac: All Music, waiting notes, Show in Finder) | manual | not checked |
| Which version to download: what there is to ask (one title, a batch), sizes, qualities and addresses of the version chosen, the choice kept in the queue across a relaunch, on the record, through Retry and starting over, a version gone from the server, no question for one version, music or an account that may not download, a shortcut that names it (`DownloadVersions`) | DownloadVersionTests (shared) | unit | compiled 2026-12-24, not run on the Mac |
| The Download menu on the Mac offers the versions first; none to an account that may not download | MacDownloadVersionUITests | UI | compiled 2026-12-24, not run |
| A real library, a show with several versions, a title in its own window | MANUAL (Which version to download) | manual | not checked |
| Auto in a group (SyncPlay, SharePlay) is Auto: ticked, not held, and a stall there is still answered with a step down; "ready" waits for a stream still being opened, up to a minute, and 15 s otherwise | GroupAutoQualityTests (shared) | unit | compiled for the Mac 2026-12-24, not run there; pass on the iPhone, iPad and Apple TV simulators |
