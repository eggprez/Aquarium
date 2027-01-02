# iPad coverage

Every function an iPad reaches, and every iPad-only logic path, with the test
that exercises it. Kinds: **unit** (`AquariumTests/iPad`, run with the Unit
plan on the iPad simulator), **UI** (`AquariumUITests/iPad`, the iPad plan,
against the QA server as `suite-ipad`), **manual** (`MANUAL.md`).
Flows the iPhone shares in logic (track preference rules, stream planning,
download queues, Next Up arithmetic) have their deep unit tests with the
iPhone and shared suites; here each such function is still *exercised* on the
iPad's layout by a UI test.

Status is from the run recorded at the bottom: **pass**, **xfail** (an open
bug, wrapped in `XCTExpectFailure("bug: …")`), **skip** (with the reason),
**manual**, **fail** (see the report).

How to run:

```
Tools/run-tests.sh ipad                                   # UI, iPad Air 11
xcodebuild test -scheme Aquarium -testPlan Unit -destination 'id=<iPad sim>' \
  -only-testing:AquariumTests/PadMetricsTests … CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
```

## The floating bar's blur (added 2026-11-20)

| Function | Test | Kind | Status |
|---|---|---|---|
| Untinted variable blur under the bar (filter found, no tint, no mask) | PadHeroBarBlurTests.testVariableBlurUsesTheUntintedFilter, …testMaskIsOpaqueAtTheTopAndClearAtTheBottom | unit | pass |
| Blur is the status strip at the top of the page and grows past the bar as the page moves | PadHeroBarBlurTests.testBlurGrowsFromTheStatusStripAsThePageMoves | unit | pass |
| Bar keeps its place and answers once the page scrolls under the blur | PadHomeTests.testBarStaysUsableOnceThePageScrollsUnderIt | UI | pass |
| What the blur looks like at the top of the page, while it grows, and over the page | MANUAL.md, "The floating bar's blur" | manual | manual |

## Shell and navigation

| Function | Test | Kind | Status |
|---|---|---|---|
| Launch splash plays over the first window, then goes on its own to the app | PadLaunchSplashTests.testSplashPlaysThenRevealsTheApp | UI | pass |
| A tap ends the splash early | PadLaunchSplashTests.testTapEndsTheSplashEarly | UI | pass |
| Opened signed in, the splash isn't cut short by Home coming up under it | PadLaunchSplashTests.testHomeComingUpUnderItDoesNotCutItShort | UI | pass |
| No splash in a launch that didn't ask (test mode) | PadLaunchSplashTests.testNoSplashUnlessAsked | UI | pass |
| How the splash moves, and whether its start is smooth on a real device; Reduce Motion | — | manual | MANUAL.md (Launch splash) |
| Sidebar shell at regular width (no tab bar) | PadSidebarTests.testSidebarIsTheShellNotATabBar | UI | pass |
| Header: account initial, name, server host | PadSidebarTests.testHeaderNamesTheAccountAndServer | UI | pass |
| Grouped rows: Browse / Libraries / Live / You, every library, no Settings or More rows | PadSidebarTests.testRowsAreGroupedHomeFirstAndEveryLibraryListed; PadSidebarGroupTests (8) | UI + unit | pass |
| Each section opens from its row, row lit | PadSidebarTests.testEverySectionOpensFromItsRow | UI | pass |
| Re-tapping the lit row pops to the section's top | PadSidebarTests.testSelectedRowGoesBackToTheTopOfItsSection | UI | pass |
| Search row pushes Search over Home | PadSidebarTests.testSearchRowPushesSearch; PadShellSelectionTests.testShowSearchOnAnIPadOpensItOverHome | UI + unit | pass |
| Settings gear in the footer | PadSidebarTests.testSettingsGearSelectsSettings | UI | pass |
| Footer status (Synced / downloads running / Offline) | PadSidebarTests.testFooterSaysSynced; PadDownloadsTests.testDownloadPlayAndDeleteAFilm | UI | pass |
| Downloads badge on the row | PadDownloadsTests.testDownloadPlayAndDeleteAFilm (transient) | UI | partial: the badge is up only while a transfer runs, too brief on the local server to assert |
| Collapse the sidebar; bring it back from Home's bar | PadSidebarTests.testCollapseAndBringBackTheSidebarInLandscape | UI | pass |
| Bring it back from a title page's bar | PadSidebarTests.testCollapsedSidebarComesBackFromATitlePage | UI | pass (fixed 2026-11-13) |
| Sidebar in portrait and landscape | PadSidebarTests.testSidebarInPortraitAndLandscape | UI | pass |
| Long library name not cut in the sidebar ("Home Videos & Phot…"): wraps to two lines | PadRegressionTests.testLongLibraryNameIsNotCutInTheSidebar | UI | pass (fixed 2026-11-13) |
| Sidebar width 190–280 (narrower sidebar, 6344432) | PadSidebarTests.testSidebarIsNarrow | UI | pass |
| Now Playing card at the foot of the sidebar | PadMusicTests.testPlayingASongPutsTheNowPlayingCardInTheSidebar, …SidebarCardPlayPauseAndOpensNowPlaying; PadBooksTests | UI | pass |
| No card when idle | PadSidebarTests.testDownloadsBadgeAndNowPlayingAbsentWhenIdle | UI | pass |
| Shell follows the size class: section with no tab goes into More, comes back on widening (a98b494) | PadShellSelectionTests (9) | unit | pass |
| Sidebar comes back after a phone-width window | PadWindowSizeTests.testSidebarComesBackAfterAPhoneWidthWindow | UI | skip (simulator shows apps full screen); open bug, MANUAL.md |
| Stage Manager / Split View / external display | — | manual | manual |
| Sidebar order: drag a row on Settings › General › Sidebar, the sidebar follows live within its group; Reset | PadSidebarOrderTests.testDraggingARowReordersTheSidebarAndResetPutsItBack | UI | pass 2026-11-26 |
| Sidebar order kept: the Sidebar row says Custom, same order after a relaunch | PadSidebarOrderTests.testAChangedOrderIsKept | UI | pass 2026-11-26 |
| iPad turns every way; a screen asking for landscape changes nothing | PadOrientationTests (2) | unit | new, not yet run |
| Grids: a range of column widths at regular width (156–234 posters), card fills its column; a compact window gets 3/2 fixed columns | PadGridTests (3) | unit | new, not yet run |
| The phone's floating bar is never an iPad's | PadBarTests.testThePhonesFloatingBarIsNotAnIPads | unit | new, not yet run |

## Home

| Function | Test | Kind | Status |
|---|---|---|---|
| Hero with Play and Details | PadHomeTests.testHeroShowsWithPlayAndDetails | UI | pass |
| Hero edge to edge, under the sidebar, 2.4:1 band | PadHomeTests.testHeroIsEdgeToEdgeAtTwoPointFourToOne; PadHeroGeometryTests (5) | UI + unit | pass |
| Thumbnails on its side (width ≥ 900), dots upright | PadHomeTests.testThumbnailsInLandscapeDotsInPortrait | UI | pass |
| A thumbnail turns the hero | PadHomeTests.testThumbnailTurnsTheHeroToItsPage | UI | pass |
| Swipe turns the hero | PadHomeTests.testSwipingTheHeroTurnsThePage | UI | pass |
| Hero Details / Play | PadHomeTests.testHeroDetailsOpensTheTitle, testHeroPlayStartsThePlayer | UI | pass |
| Hero first page aligned with the rest (6344432) | PadRegressionTests.testHeroFirstPageSitsWhereTheOthersDo | UI | pass |
| Hero pages take their real width (d5792c6) | PadRegressionTests.testHeroPagesTakeTheirRealWidth | UI | pass |
| Hero timer stops behind a pushed title (30cbbc2) | PadRegressionTests.testHeroDoesNotTurnBehindAPushedTitle | UI | skip (Home's hero leaves the tree under a pushed page, so it can't be read) |
| Saved hero backdrops for offline; crop focus near the top (c643527) | — | manual | manual (visual / offline) |
| Continue Watching, Next Up shelves (baseline) | PadHomeTests.testContinueWatchingAndNextUpShelves | UI | pass |
| Latest per library | PadHomeTests.testLatestShelfPerLibrary | UI | pass |
| On Now shelf | PadHomeTests.testOnNowShelfOnHome | UI | pass |
| Recently Played / New Music shelves | PadHomeTests.testMusicShelvesOnHome | UI | pass |
| Library chip strip (instead of My Media tiles) | PadHomeTests.testLibraryChipsOpenALibrary | UI | pass |
| See all | PadHomeTests.testShelfSeeAllOpensTheWholeRow | UI | pass |
| Floating bar: Refresh, Search | PadHomeTests.testRefreshAndSearchInTheFloatingBar; PadSearchTests.testHomeBarSearchOpensTheSameSearch | UI | pass |
| Card opens its title | PadHomeTests.testCardOpensItsTitle | UI | pass |
| Both orientations | PadHomeTests.testHomeInBothOrientations | UI | pass |
| Deep Water metrics (gutter 28, shelf 32, row 16, grid 14, radius 14, poster 156, still 300) | PadMetricsTests (6) | unit | pass |

## Libraries, collections, photos, favourites

| Function | Test | Kind | Status |
|---|---|---|---|
| The library header's name field is the shared glass field (`GlassSearchField`, 2026-12-13); still filters as before | existing PadLibraryTests (field and clear by id) | UI | restyled 2026-12-13, not re-run on iPad |
| Grid with the count in the pinned header | PadLibraryTests.testGridAndCountInTheHeader | UI | pass |
| More columns on its side | PadLibraryTests.testGridHasMoreColumnsInLandscape | UI | pass |
| iPad name search in the header, Clear | PadLibraryTests.testSearchFieldFiltersByName | UI | pass |
| Unwatched, Favourites, Genre filters | PadLibraryTests.testUnwatchedFilterHidesPlayedFilms, testFavoritesFilter, testGenreMenuFilters | UI | pass |
| Sort menu (Reverse Order is the Mac's alone) | PadLibraryTests.testSortMenu | UI | pass |
| Every filter chip reachable upright (the name field overlaps the strip) | PadLibraryTests.testEveryFilterChipCanBeReachedUpright | UI | pass |
| Card → title → Back to the grid | PadLibraryTests.testCardOpensTitleAndBackReturnsToTheGrid | UI | pass |
| Shows library → series | PadLibraryTests.testShowsLibraryOpensASeries | UI | pass |
| Collections section (56a1825) and a collection's titles | PadLibraryTests.testCollectionsSectionListsFXCollection | UI | pass |
| Photo album opens as a grid of photos | PadPhotosTests.testPhotoAlbumOpensAsAGridOfPhotos | UI | pass (claude/fix-tv) |
| Photo folder named properly, not by its folder on disk | PadPhotosTests.testPhotoFolderIsNotShownByItsRawFolderName | UI | pass (claude/fix-tv) |
| Favourites: baseline, kind chips | PadFavoritesTests.testFavoritesShowsTheBaselineAndFiltersByKind | UI | pass |
| Favourite added elsewhere appears (ItemMutations) | PadFavoritesTests.testFavoriteAddedOnATitleAppearsHere | UI | pass |

## Title pages

| Function | Test | Kind | Status |
|---|---|---|---|
| Two-column header (poster beside facts) on its side | PadDetailTests.testTwoColumnHeaderInLandscape | UI | pass |
| Header upright | PadDetailTests.testHeaderInPortrait | UI | pass |
| Facts, genres, overview tap-to-unfold | PadDetailTests.testFactsAndOverview | UI | pass |
| Resume label and time left | PadDetailTests.testResumeLabelAndRemainingOnAFilmInProgress | UI | pass |
| Favourite disc → server | PadDetailTests.testFavoriteDiscReachesTheServer | UI | pass |
| Watched disc → server | PadDetailTests.testWatchedDiscReachesTheServer | UI | pass |
| Quality menu (ladder) and play at a rung, held for the sitting | PadDetailTests.testQualityMenuListsTheLadder, testQualityMenuPlaysAtTheRungChosen; PadQualityPinTests (3) | UI + unit | pass (rung fixed 2026-11-13) |
| Quality and Favorite are symbols alone, still named for VoiceOver, with every disc of the row level (2026-12-12) | PadDetailTests.testSecondaryActionsAreSymbolsOnly | UI | pass 2026-12-12 |
| Download menu | PadDetailTests.testDownloadMenuOffersQualities | UI | pass |
| Versions (three media sources), in the quality menu's Version section | PadDetailTests.testVersionsAreOfferedOnATitleWithThreeFiles | UI | pass (claude/fix-tv) |
| Season switch, episodes two across, switching seasons | PadDetailTests.testSeriesPageHasSeasonSwitchAndEpisodesTwoAcrossInLandscape | UI | pass |
| Episode summary, play glyph | PadDetailTests.testEpisodeSummaryAndPlayGlyph | UI | pass |
| Episode page and its Show › Season trail | PadDetailTests.testEpisodeRowOpensTheEpisodesPageWithItsTrail | UI | pass |
| Add to Next Up asks (popover on iPad) | PadDetailTests.testAddToNextUpOnASeriesAsks | UI | pass |
| Cast → person page | PadDetailTests.testCastOpensAPersonsPage | UI | pass |
| More Like This | PadDetailTests.testMoreLikeThis | UI | pass |
| Back from the page's own bar | PadDetailTests.testBackReturnsToTheSectionsPage | UI | pass |
| Trailer disc (local trailers) | PadDetailTests.testTrailerOnATitleWithLocalTrailers | UI | pass |
| Quality not alone on its row upright | PadRegressionTests.testQualityDoesNotWrapAloneBesideThePosterInPortrait | UI | pass |
| Blocked title's error (fx-kid): plain words, no Try again | PadRegressionTests.testBlockedTitleSaysSoInPlainWords | UI | pass (words: claude/fix-tv; no Try again: 2026-11-13) |
| Header switches to the compact stack under 720 pt of column | — | manual | manual (needs a window narrower than the simulator allows) |
| A person's page from the cast: header, name in the bar, Films shelf, a film opens; no facts or biography where the server has none | PadPersonTests.testPersonPageShowsTheirFilmsAndOpensOne | UI | pass |
| Favorites: layout, sort and reverse pickers | — | — | the Mac's toolbar: an iPad has the kind chips only (PadFavoritesTests) |
| Tagline and studios from the server | PadDetailMoreTests.testTaglineAndStudiosComeFromTheServer | UI | pass 2026-11-26 |
| A show's "Carry on with" / "Up next" line names the episode Play points at; resume bar | PadDetailMoreTests.testAShowsPageSaysWhichEpisodePlayPointsAt | UI | pass 2026-11-26 |
| Resume bar only on a film in progress | PadDetailMoreTests.testTheResumeBarIsOnlyOnAFilmInProgress | UI | pass 2026-11-26 |
| Title joins the floating bar once the header scrolls away, leaves at the top | PadDetailMoreTests.testTheTitleJoinsTheBarOnceTheHeaderHasScrolledAway | UI | pass 2026-11-26 |
| When the bar takes the title: past 80 pt of scroll, from the scroll view's geometry (the probe's preference never arrived on iPad, so the title never came; fixed 2026-11-26) | PadBarTitleTests (2) | unit | pass 2026-11-26 |
| A show's Download menu: Whole Series, each season, a season's qualities | PadDetailMoreTests.testAShowsDownloadMenuOffersTheWholeSeriesAndEachSeason | UI | pass 2026-11-26 |

## Search and context menus

| Function | Test | Kind | Status |
|---|---|---|---|
| "FX Long" finds the four | PadSearchTests.testFindsTheFXLongTitles | UI | pass |
| Results beside the sidebar | PadSearchTests.testResultsSitInTheDetailColumnBesideTheSidebar | UI | pass |
| Unicode title | PadSearchTests.testUnicodeTitleIsFound | UI | pass |
| Music results above "Films & TV" | PadSearchTests.testMusicResultsAboveFilmsAndTV | UI | pass |
| No matches | PadSearchTests.testNoMatchesSaysSo | UI | pass |
| Result opens its title | PadSearchTests.testResultOpensItsTitle | UI | pass |
| Recent terms, Clear | PadSearchTests.testRecentTermsAreKeptAndCleared | UI | pass |
| Card menu: play, details, favourite, watched, from the beginning, download; no Mac-only items | PadContextMenuTests.testFilmMenuHasThePlayAndLibraryActions | UI | pass |
| Play / Favourite / Play from Beginning from the menu (cards have no Details: a tap opens them) | PadContextMenuTests.testPlayFromTheMenuStartsThePlayer, testFavoriteFromTheMenuReachesTheServer, testPlayFromBeginningStartsAtZero | UI | pass |
| Episode menu: Go to Show / Season, Next Up | PadContextMenuTests.testEpisodeMenuGoesToShowAndSeason | UI | pass |
| Season chip menu → season page | PadContextMenuTests.testSeasonChipMenuOpensTheSeasonsPage | UI | pass |
| Download submenu | PadContextMenuTests.testDownloadSubmenuListsQualities | UI | pass |
| Grid card menu | PadContextMenuTests.testLibraryGridCardHasTheMenuToo; MANUAL.md | UI + manual | xfail (XCUITest only: a real long press gives the menu) |
| Secondary click with a pointer | — | manual | manual |
| Play Later with nothing playing starts the film (toast, player, server) | PadContextMenuMoreTests.testPlayLaterWithNothingPlayingStartsTheFilm | UI | pass 2026-11-26 |
| Season chip: Play Next Episode plays the first unwatched (S01E02) | PadContextMenuMoreTests.testASeasonChipsPlayNextEpisodePlaysTheFirstUnwatched | UI | pass 2026-11-26 |
| Season chip: Play Season Later plays S02E01, S02E02 waits in Up Next | PadContextMenuMoreTests.testPlaySeasonLaterPlaysTheSeasonInOrder | UI | pass 2026-11-26 |
| Search: one match counted "1 result", no Films & TV heading without music | PadSearchMoreTests.testOneMatchIsCountedInTheSingular | UI | pass 2026-11-26 |
| Search: an audiobook result opens on Audiobooks, its sidebar row lit | PadSearchMoreTests.testAnAudiobookFoundBySearchOpensUnderAudiobooks | UI | pass 2026-11-26 |

## Requests through Seerr (PadRequestsTests)

Against the stand-in Seerr server (TESTING.md). The logic rows are in the
iPhone file (the same shared unit tests run here). Run 2026-11-16: 4 pass.

| Function | Test | Kind | Status |
|---|---|---|---|
| Search with Seerr slower than the library: blank cards hold Seerr's row, "No matches" waits for it (shared `SeerrSearchSection`) | — (PhoneRequestsTests.testSeerrsRowHoldsBlankCardsUntilItAnswers on iPhone) | not run here | new 2026-12-12, built not tested on this platform |
| Sidebar gains Requests (under You) only while connected; its page beside the sidebar | PadRequestsTests.testTheSidebarGainsRequestsOnlyWhenConnected, PadSidebarGroupTests.testRequestsSitsWithWhatIsYours | UI, unit | pass |
| Search offers a title, its page requests it, Requests lists it by name | PadRequestsTests.testSearchOffersARequestAndThePageMakesIt | UI | pass |
| A show partly in the library is not offered as missing | PadRequestsTests.testLibraryResultsStillLeadAndSeerrFollows | UI | pass |
| A show's missing-seasons banner; a person's "Not in Your Library" row | PadRequestsTests.testAPersonsPageShowsTheRestOfTheirWork | UI | pass |
| The Seerr page: each browse row a placeholder until it lands, the foot credits Seerr and TMDB | PadRequestsTests.testRowsShowTheyAreLoadingAndThePageCreditsSeerrAndTMDB | UI | pass 2026-11-19 |

## Player

| Function | Test | Kind | Status |
|---|---|---|---|
| iPad chrome: every control, worded pills, PiP button, both orientations | PadPlayerChromeTests.testIPadChromeHasEveryControl | UI | pass |
| Regular (non-compact) chrome metrics; window-controls inset | PadPlayerMetricsTests (4) | unit | pass |
| Resume where the server says | PadPlayerChromeTests.testResumesWhereTheServerSays | UI | pass |
| Pause / play; controls held while paused | PadPlayerChromeTests.testPauseAndPlay | UI | pass |
| Skip ±10 | PadPlayerChromeTests.testSkipForwardAndBack | UI | pass |
| Scrub | PadPlayerChromeTests.testScrubbingMovesThePosition | UI | pass |
| Remaining ↔ total | PadPlayerChromeTests.testRemainingTimeTogglesToTotal | UI | pass |
| Fill pill | PadPlayerChromeTests.testFillPillTurnsOnAndOff | UI | pass |
| Controls hide while playing, tap brings them back | PadPlayerChromeTests.testControlsHideWhilePlayingAndComeBackWithATap | UI | pass |
| Back closes to the title page | PadPlayerChromeTests.testBackClosesThePlayerToTheTitlePage | UI | pass |
| Info as a popover: engine, position, delivery (a transcode on Auto, 2026-12-16) | PadPlayerInfoTests.testInfoIsAPopoverWithEngineAndPosition | UI | pass |
| Engine pinned to AVFoundation on iPad | PadPlayerInfoTests.testMpvPreferenceIsPinnedToTheAppleEngineOnIPad | UI | pass |
| Chapters (Info's chapter row follows the position) | PadPlayerInfoTests.testChapterNameFollowsThePosition | UI | pass |
| Speed and sleep timer (More card) | PadPlayerInfoTests.testSpeedAndSleepFromTheMoreCardShowInInfo | UI | pass |
| "Normal" speed chip whole | PadPlayerInfoTests.testNormalSpeedChipIsWhole | UI | pass |
| Audio card, switch track (6 tracks) | PadPlayerTracksTests.testAudioCardListsEveryTrackAndSwitches | UI | skip (the QA server's encoder fails for this file; the player ends on its error card after three tries, about 1 min 45 s, checked by hand 2026-11-13) |
| Forced subtitles offered and chosen; Off | PadPlayerTracksTests.testForcedSubtitleTrackIsOfferedAndCanBeChosen | UI | pass |
| Sidecar subtitles listed / chosen | PadPlayerTracksTests.testSidecarSubtitleIsOffered; PadRegressionTests.testChosenSidecarSubtitleStaysChosen | UI | pass |
| Subtitle lines on screen in their own three seconds (were 10 s late), and still after a quality change | PadPlayerTracksTests.testSubtitleLinesComeUpOnTimeAndThroughAQualityChange | UI | pass 2026-11-29 |
| Quality card: rung chosen, transcoding | PadPlayerTracksTests.testQualityCardChoosesARung | UI | pass |
| Quality change while paused stays paused (B2) | PadPlayerTracksTests.testQualityChangeWhilePausedStaysPaused | UI | pass |
| Skip intro | PadPlayerMomentsTests.testSkipIntroAppearsInTheIntroAndSkipsIt | UI | pass |
| Skip button stays put as the controls hide; quality signal meter at the top left (2026-12-16) | QualityMeterTests (shared); the iPhone UI test covers the shared chrome | unit | unit pass; no iPad UI test |
| Skip Credits leaves the title at the first press; a closed player keeps no old picture; an encode is stopped only once the player has let go of it (2027-01-01) | PauseRulesTests, StaleReadAheadTests (shared) | unit | not run on this device 2027-01-01; passes on iPhone and Apple TV |
| Skip credits (B3) | PadPlayerMomentsTests.testSkipCreditsAppearsInTheOutro | UI | pass |
| Skip Intro and Skip Credits sit just above the scrubber, at its right-hand end (2026-12-31) | SkipLiftTests (shared), PadPlayerMomentsTests.testSkipIntroAppearsInTheIntroAndSkipsIt, testSkipCreditsAppearsInTheOutro | unit, UI | pass 2026-12-31 |
| Up Next pill and card, jump to an episode | PadPlayerMomentsTests.testUpNextPillAndCardOnAnEpisode | UI | pass |
| Up Next card at the end, Play now | PadPlayerMomentsTests.testUpNextCardAtTheEndPlaysTheNextEpisode | UI | pass |
| Close with the Up Next card up: no crash | PadPlayerMomentsTests.testClosingWithTheUpNextCardUpDoesNotCrash | UI | pass |
| Stop after this (episode only), a switch at the top of Up Next (2026-12-12) | PadPlayerMomentsTests.testStopAfterThisEpisodeIsOfferedOnAnEpisodeNotAFilm; PadRegressionTests.testStopAfterThisSurvivesAQualityChange | UI | pass |
| Picture in Picture from the button | PadPictureInPictureTests.testPictureInPictureStartsAndStops | UI | xfail (system: iPadOS places the PiP window over the player's Leave PiP button; MANUAL.md) |
| Background → PiP, playback continues, player kept | PadPictureInPictureTests.testBackgroundingStartsPictureInPictureAndPlaybackContinues | UI | pass |
| Resume point and pause reported to the server | PadPlaybackReportingTests (2) | UI | pass |
| Player messages (toasts) over the player (B4) | PadRegressionTests.testPlayerMessagesShowOverThePlayer | UI | pass |
| Pills take taps while up (fade fix 58f77cf) | PadRegressionTests.testPillTakesATapWhileTheControlsAreUp | UI | pass; the timed edge-of-fade tap is manual |
| mpv, AirPlay, SharePlay, pinch, hold 2×, PiP placement | — | manual | manual |
| SharePlay "Start from whose progress?" on the player: you, then others with a spot, then the beginning; the pick moves playback (made-up friends via AQUARIUM_TEST_SHAREPLAY_PROGRESS) | PadSharePlayTests.testWhoseProgressIsAskedAndThePickIsWherePlayGoes | UI | pass 2026-11-19 |
| "Keep Watching Here" leaves playback where it was | PadSharePlayTests.testKeepWatchingHereStaysPut | UI | pass 2026-11-19 |
| SyncPlay and SharePlay rows at the top of an episode's "…" card, tappable without scrolling | PadSyncPlayTests.testAnEpisodeOffersBothWaysToWatchTogetherInTheMoreCard | UI | pass 2026-11-26 |
| SyncPlay: start a group from the player, pause/play are the group's, follow someone's jump and play, Leave; no SharePlay or speed chips in a group | PadSyncPlayTests.testSyncPlayStartsAGroupAndFollowsIt | UI | pass 2026-11-26 |
| SyncPlay from Settings: row reads Off, joining a group opens its title at its spot | PadSyncPlayTests.testJoiningFromSettingsOpensWhatTheGroupIsWatching | UI | pass 2026-11-26 |
| SyncPlay question cancelled from Settings joins nothing | PadSyncPlayTests.testCancellingTheQuestionFromSettingsJoinsNothing | UI | pass 2026-11-26 |
| Timeline bar and thumb, scrub preview, moment overlay lift, skip badge inset (handheld values) | PadPlayerLogicMetricsTests (4) | unit | new, not yet run |
| Popover anchors: Info off Info, line-up off Channels, the rest off … | PadPlayerPopoverAnchorTests (2) | unit | new, not yet run |
| Engine on an iPad: platform is iPad, AVFoundation by default and for channels, PiP forces AVFoundation, mpv drawn cheaply unless Never, the keys with no row pinned and at their defaults | PadEngineTests (7) | unit | new, not yet run |

## Music, books

| Function | Test | Kind | Status |
|---|---|---|---|
| Audiobooks' search is Music's pinned glass field with Cancel, inline title (was the system drawer); Search's bar has no blur (2026-12-13) | — (PhoneAudiobookTests.testSearchFieldIsInViewAndActsLikeMusic on iPhone) | not run here | new 2026-12-13, built not tested on iPad |
| Music from the sidebar; Discover / Library; library doors | PadMusicTests.testMusicDiscoverAndLibraryPages | UI | pass |
| Album with two discs | PadMusicTests.testAlbumPageGroupsDiscs | UI | pass |
| Song plays → sidebar card; no phone mini player | PadMusicTests.testPlayingASongPutsTheNowPlayingCardInTheSidebar | UI | pass |
| Card play/pause; opens Now Playing in a centred column (1a32226) | PadMusicTests.testSidebarCardPlayPauseAndOpensNowPlaying | UI | pass |
| Queue and synced lyrics | PadMusicTests.testNowPlayingQueueAndLyrics | UI | pass |
| Songs A–Z by title (6344432) | PadMusicTests.testSongsAToZJumpsToTheLetter | UI | pass |
| Artist page | PadMusicTests.testArtistPageFromTheAlbum | UI | pass |
| Song menu, Song Info | PadMusicTests.testSongMenuOffersQueueActions | UI | pass |
| Playlists (own, public), smart playlists heading | PadMusicPagesTests.testPlaylistsListTheSuitesOwnAndThePublicOnes | UI | pass |
| Artists, Genres | PadMusicPagesTests.testArtistsAndGenresDoors | UI | pass |
| Music search field | PadMusicPagesTests.testMusicSearchFieldFindsAnAlbum | UI | pass |
| Discover: Shuffle all, stations | PadMusicPagesTests.testDiscoverHasStationsAndShuffle | UI | pass |
| Music and Audiobooks keep inside the window while they load; blank shelves fit narrow windows | PadLoadingWidthTests (switch proxy); SkeletonWidthTests (shared) | UI, unit | new 2026-12-24 |
| Audiobooks: Continue Listening | PadBooksTests.testAudiobooksSectionShowsContinueListening | UI | pass |
| Book page, chapters, play a chapter → sidebar card names it | PadBooksTests.testBookPageListsChaptersAndPlaysFromOne | UI | pass |
| Albums sort by Artist / Title; Recently Added has no sort | PadMusicMoreTests.testAlbumsSortByArtistMovesTheCompilationBehindFXBand, testRecentlyAddedHasNoSortMenu | UI | pass 2026-11-26 |
| A genre's page and its Play | PadMusicMoreTests.testGenrePageListsItsAlbumsAndPlaysTheGenre | UI | pass 2026-11-26 |
| Favorites door: the baseline's artist, album, song; Favorite Songs | PadMusicMoreTests.testFavoritesDoorShowsTheBaselinesArtistAlbumAndSong | UI | pass 2026-11-26 |
| Album card menu: Add/Remove Favorites (server, toast, Favorites page; the menu said Add again after starring until 2026-11-26, see MusicFavoriteMarksTests); Play, Play Next, Play Later in Up Next's order | PadMusicMoreTests.testFavouriteFromAnAlbumsMenuReachesTheServerAndTheFavoritesPage, testAlbumMenuPlaysThenQueuesNextAndLater | UI | pass 2026-11-26 |
| Artist page order (Top Songs, then every album) and Play; album header, footer "2 songs, 18 min", More by | PadMusicMoreTests.testArtistPageHasTopSongsThenEveryAlbumAndPlays, testAlbumPageHeaderFooterAndMoreByTheArtist | UI | pass 2026-11-26 |
| Discover greeting and the baseline's shelves, See all; Shuffle All; the Songs door's Play | PadMusicMoreTests.testDiscoverGreetsAndShelvesTheBaselinesFavourites, testShuffleAllPlaysFromTheWholeLibrary, testSongsDoorPlayBarPlaysTheList | UI | pass 2026-11-26 |
| Music search field: prompt, No matches, Clear, Cancel; a song found plays from "Search" | PadMusicMoreTests.testSearchPromptNoMatchesClearAndCancel, testASongFoundBySearchPlaysFromSearch | UI | pass 2026-11-26 |
| Now Playing: Next and Previous through an album, Next off on the last song | PadNowPlayingTests.testNextAndPreviousStepThroughTheAlbum | UI | pass 2026-11-26 |
| Now Playing's "…" menu: Go to Artist and Go to Album put the player away and show the page | PadNowPlayingTests.testMenuPagesPutThePlayerAway | UI | pass 2026-12-27 |
| Now Playing: Repeat all lets Next wrap, one and off don't | PadNowPlayingTests.testRepeatAllLetsNextWrapOnTheLastSong | UI | pass 2026-11-26 |
| Now Playing: Shuffle keeps the songs, off gives the album's order back | PadNowPlayingTests.testShuffleKeepsTheSongsAndOffGivesTheAlbumsOrderBack | UI | pass 2026-11-26 |
| Now Playing: the star reaches the server | PadNowPlayingTests.testTheStarReachesTheServer | UI | pass 2026-11-26 |
| Now Playing: sleep timer set and turned off | PadNowPlayingTests.testSleepTimerIsSetAndTurnedOff | UI | pass 2026-11-26 |
| Now Playing: Up Next's Clear | PadNowPlayingTests.testClearEmptiesUpNext | UI | pass 2026-11-26 |
| A book in Now Playing: chapter name, chapter buttons, no queue or shuffle | PadNowPlayingBookTests.testABooksFootStepsThroughChapters | UI | pass 2026-11-26 |
| A book: forward 30 s, back 15 s | PadNowPlayingBookTests.testABooksSkipsAreThirtyForwardAndFifteenBack | UI | pass 2026-11-26 |
| A book: speed 1.5× | PadNowPlayingBookTests.testABooksSpeedMenuSpeedsItUp | UI | pass 2026-11-26 |
| Instant Mix, station leanings, AirPlay and volume in Now Playing | — | — | not covered: what the mix or a station holds depends on the server and the station engine (logic in AquariumTests/Shared); AirPlay and the system volume are hardware (MANUAL.md) |

### Playlists (PadPlaylistTests, added 2026-11-14)

Each test makes its own playlists, named "suite-ipad …", and deletes them on the server afterwards. Verified 2026-11-14: each of the five new classes (Person, Playlists, Smart playlists, Settings accounts, Settings more) passed alone and again together (31 tests: 21 pass, 10 expected failures). The bugs behind those ten were fixed 2026-11-15 and the marks removed: 31 strict, 30 passed together and the Live TV settings test passed on its own rerun.

| Function | Test | Kind | Status |
|---|---|---|---|
| Playlists page: own and public playlists, song counts, the + | PadPlaylistTests.testPlaylistsPageListsTheAccountsAndThePublicOnes | UI | pass |
| + → New Playlist alert (Cancel makes nothing; Create), the new playlist's page, "Empty playlist", its row on the list | PadPlaylistTests.testCreatingWithThePlusOpensTheNewEmptyPlaylist | UI | pass |
| Rename from the row's menu (Cancel, Rename; server follows) | PadPlaylistTests.testRenameFromTheRowsMenu | UI | pass (fixed 2026-11-15) |
| Delete Playlist from the row's menu: the confirmation, Cancel keeps it, "Delete from the server" removes it | PadPlaylistTests.testDeleteAsksFirstAndCancelKeepsThePlaylist | UI | pass (fixed 2026-11-15) |
| Song "…" → Add to Playlist → New Playlist… (named for the album), the playlist made with the song | PadPlaylistTests.testASongsMenuMakesANewPlaylistWithTheSongInIt | UI | pass (fixed 2026-11-15) |
| Song "…" → Add to Playlist → an existing playlist; the list's count follows | PadPlaylistTests.testASongsMenuAddsToAnExistingPlaylist | UI | pass (fixed 2026-11-15) |
| A playlist's page: header, songs in the playlist's order, the "…" menu with Edit Songs | PadPlaylistTests.testPlaylistPageShowsItsSongsInTheirOrder | UI | pass |
| Remove from Playlist in a song's press-and-hold menu | PadPlaylistTests.testRemoveFromPlaylistInASongsMenu | UI | pass (fixed 2026-11-15) |
| Edit Songs: the editor, its status line, a row's red − and Delete, Done | PadPlaylistTests.testEditSongsRemovesASongAndDoneGoesBack | UI | pass |
| Edit Songs: drag a row by its handle; the server's order follows | PadPlaylistTests.testEditSongsReordersByDragging | UI | pass |
| Playlists' empty, loading and error states | — | — | not covered: every account sees the server's public playlists, so the list is never empty on the QA server; loading is a skeleton for a fraction of a second (MANUAL.md) |

### Smart playlists (PadSmartPlaylistTests, added 2026-11-14)

A smart playlist is kept in the app's settings, which every launch starts empty. The editor's tests make theirs through the editor; the tests of what a rule answers launch with the rule already saved (`-smart_playlists`). "Save as Playlist on Server" makes a real playlist, deleted afterwards, and a song made a favourite is put back.

| Function | Test | Kind | Status |
|---|---|---|---|
| "Smart Playlists" heading, "None yet", New; the editor's defaults; Save off without a name; Cancel makes nothing | PadSmartPlaylistTests.testListStartsEmptyAndCancelMakesNothing | UI | pass |
| Editor: the genre picker (filter, choose, take one back from Chosen), the Genres row and the sentence following | PadSmartPlaylistTests.testGenrePickerFiltersChoosesAndTakesBack | UI | pass |
| Editor: name, artist search / add / remove, year from / to, added within, played, minimum plays, favourites, sort, limit, each read back in the summary sentence; Save lists the rule with its sentence | PadSmartPlaylistTests.testEditorControlsWriteTheSummaryAndSaveListsTheRule | UI | pass |
| Genre + year rule answers with exactly the matching fixture songs, by title | PadSmartPlaylistTests.testGenreAndYearRulePicksExactlyTheMatchingSongs | UI | pass |
| Artist rule | PadSmartPlaylistTests.testArtistRulePicksThatArtistsSongs | UI | pass |
| Favourites-only rule | PadSmartPlaylistTests.testFavouritesOnlyRulePicksTheFavouriteSong | UI | pass |
| "Added in the last N days" (settled in the app against DateCreated) | PadSmartPlaylistTests.testAddedWithinRuleIsSettledAgainstTheDateAdded | UI | pass (fixed 2026-11-15) |
| A rule nothing matches: "Nothing matches", Play off, Save as Playlist on Server off | PadSmartPlaylistTests.testARuleNothingMatchesSaysSo | UI | pass |
| Row menu: Edit Rules (the editor opens on the rule, the row follows the edit), Delete | PadSmartPlaylistTests.testRowMenuEditsTheRuleAndDeletesIt | UI | pass |
| The rule's page menu: Edit Rules, Refresh, Save as Playlist on Server (a real playlist, opened), Delete → "Gone" | PadSmartPlaylistTests.testDetailMenuEditsRefreshesSavesToTheServerAndDeletes | UI | pass (fixed 2026-11-15) |
| Offline: answered from downloads, the shelf on the offline Discover page | — | — | not covered (needs downloaded music and the server out of reach) |

## Live TV

| Function | Test | Kind | Status |
|---|---|---|---|
| Guide: channels and programmes, both orientations | PadLiveTVTests.testGuideListsTheChannelsWithProgrammes | UI | pass |
| No back button at full width | PadLiveTVTests.testFullWidthLiveTVHasNoBackButton | UI | pass |
| Tune a channel: channel buttons, Channels pill, line-up popover, change channel | PadLiveTVTests.testTuningAChannelPlaysItWithChannelButtonsAndPill | UI | pass |
| Up Next pill on a channel: the channel's programmes, "On now" first | PadLiveTVTests.testUpNextPillListsTheChannelsProgrammes | UI | new 2026-12-05 |
| Next channel wraps | PadLiveTVTests.testNextChannelWraps | UI | pass |
| Programme cell tunes | PadLiveTVTests.testProgrammeCellTunesItsChannel | UI | pass |
| Guide density on iPad (5.5 pt/min, 172 pt column) | PadMetricsTests.testGuideKeepsTheIPadDensity | unit | pass |
| Custom playlist source (M3U + XMLTV from the test's own HTTP server): channels in the guide | PadSettingsMoreTests.testCustomPlaylistFieldsArtworkCheckAndLastRead | UI | pass |
| Guide date picker, Earlier / Now / Later, programme Info popover, cell menu | — | — | the Mac's toolbar and popover: not on an iPad |

## Downloads

| Function | Test | Kind | Status |
|---|---|---|---|
| Empty page | PadDownloadsTests.testEmptyDownloadsPage | UI | pass |
| Download from a title, appears, plays from the copy, delete with confirmation | PadDownloadsTests.testDownloadPlayAndDeleteAFilm | UI | pass |
| Manage menu | PadDownloadsTests.testDownloadSettingsOnThePage | UI | pass |
| A season downloaded from a show's menu arrives as one show, its page (title, "1 season · 6 episodes", Play), Delete the whole show (Cancel by tapping outside, then confirm) | PadDownloadsMoreTests.testASeasonDownloadsAsOneShowAndIsDeletedWhole | UI | pass 2026-11-26 |
| Music/audiobook doors on Downloads, offline shell, failed and paused transfers | — | — | not covered: needs downloaded music, an offline server or a transfer cut part-way (the iPhone's switch proxy, which `run-tests.sh ipad` does not start) |

## Settings

| Function | Test | Kind | Status |
|---|---|---|---|
| Two columns at ≥ 720 pt (landscape); the phone's list below (portrait) | PadSettingsTests.testTwoColumnsInLandscape, testOneColumnInPortrait; PadSettingsSplitTests | UI + unit | pass |
| Every page from the split list (General … Storage; no Library copy or About row) | PadSettingsTests.testEveryPageOpensFromTheSplitList | UI | pass 2026-12-12 |
| Basic and advanced mode: which settings are advanced on this platform and what basic holds them at; basic holds every one and advanced brings back what was set; basic settings untouched; the mode stays on the device | SettingsModeTests (shared) | unit | pass 2026-12-12 |
| Advanced mode (the starting mode): every setting is on its own page and kept across a relaunch; a quality rung turns the speed check off; custom playlist from Live TV, library copy on Storage | PadSettingsControlsTests.testSwitchesAndChoicesSurviveARelaunch, testAQualityRungTurnsTheSpeedCheckOffAndAutoBringsItBack, PadSettingsMoreTests.testCustomPlaylistFieldsArtworkCheckAndLastRead, testLibraryCopyStatusRowsSyncAndDelete | UI | pass 2026-12-12 (iPad Air 11) |
| Basic mode: each page has its advanced rows in an Advanced menu at its foot, greyed and unchangeable, reading the held values; kept across a relaunch; advanced mode brings back what was set | PadSettingsControlsTests.testBasicModePutsAdvancedRowsInEachPagesMenuAndAdvancedBringsThemBack | UI | pass 2026-12-12 (iPad Air 11) |
| Server Dashboard rows are on Account | PadAdmin*Tests | UI | PadAdminDashboardTests, PadAdminActionsTests pass 2026-12-12; Config/Server/Users/Restricted changed back to Account, not run |
| Rotation switches split ↔ list | PadSettingsTests.testRotatingSwitchesBetweenSplitAndList | UI | pass |
| "Sidebar" order page (not "Tab Bar") | PadSettingsTests.testAppearanceNamesTheSidebarNotTheTabBar | UI | pass |
| Theme | PadSettingsTests.testThemeChoice | UI | pass |
| Sub-page leaves with Settings (346bc31) | PadSettingsTests.testLeavingASettingsSubPageByTheSidebarLeavesIt | UI | pass |
| Sub-pages (Sidebar, App Icon, Station mix, …) open in the one-column layout | PadSettingsTests.testSubPagesOpenInTheOneColumnLayout | UI | pass (fixed 2026-11-13) |
| Account facts; Quick Connect approval field | PadSettingsTests.testAccountPageAndQuickConnectApproval | UI | pass |
| About, at the foot of General | PadSettingsTests.testAboutNamesTheVersionAndEngine | UI | changed 2026-12-06, not yet run |
| About › Save Full Diagnostic Log: saved, then offered to share | PadSettingsTests.testAboutSavesTheDiagnosticLog | UI | new 2026-12-03 |
| Downloads › Audio language: chosen and kept across a relaunch (matching and the log's text: shared unit tests, see the iPhone's list) | PadSettingsControlsTests.testSwitchesAndChoicesSurviveARelaunch | UI | new 2026-12-03 |
| No engine choice on iPad | PadSettingsTests.testVideoPageHasNoEngineChoiceOnIPad | UI | pass |
| Sign out | PadSettingsTests.testSignOutGoesToTheSignInScreen | UI | pass |
| Add Account… sheet starts on the server in use; Cancel | PadSettingsAccountsTests.testAddAccountSheetStartsOnThisServerAndCancels | UI | pass |
| Second account (suite-spare1) signed in; the tick on the one in use; tap to switch; swipe → Sign Out | PadSettingsAccountsTests.testSecondAccountSignsInSwitchesBackAndIsSwipedOut | UI | pass (fixed 2026-11-15) |
| Sign Out of This Device from an account's press-and-hold menu | PadSettingsAccountsTests.testAnAccountNotInUseIsSignedOutFromItsMenu | UI | pass (fixed 2026-11-15) |
| Removing an account asks first | — | — | the Mac's confirmation (`settings.accounts.removeConfirm`): an iPad signs the account out at once |
| Live TV: source switch, Custom playlist page (playlist, guide, user agent, refresh interval), artwork check (no channels yet; a line a channel), Refresh now, "Last read" line | PadSettingsMoreTests.testCustomPlaylistFieldsArtworkCheckAndLastRead | UI | pass (fixed 2026-11-15) |
| Subtitles: Forced only (a choice of the language row), kept across a relaunch | PadSettingsMoreTests.testSubtitlesForcedOnlyIsAChoiceOfTheLanguageRow | UI | pass |
| Audio: language; no audio delay or downmix on an iPad | PadSettingsMoreTests.testAudioPageHasALanguageAndNoDelayOnAnIPad | UI | pass |
| Station mix: preset, dials, the 20-point budget, Custom | PadSettingsMoreTests.testStationMixPresetAndDialsShareOneBudget | UI | pass |
| Station mix: the warning under a dial whose tag recent stations lacked | PadSettingsMoreTests.testStationMixDialWarnsWhenRecentStationsLackedItsTag | UI | pass (coverage handed in as a launch argument) |
| Library copy: the switch, Status and Saved rows, Sync now, Delete with its confirmation and Cancel | PadSettingsMoreTests.testLibraryCopyStatusRowsSyncAndDelete (on Storage) | UI | changed 2026-12-06, not yet run |
| About: the engine and the paragraph | PadSettingsMoreTests.testAboutSaysWhatTheAppIsAndItsEngine (on General) | UI | changed 2026-12-06, not yet run |
| Apple Watch page | — | — | not offered on an iPad (the row is the iPhone's: SettingsView.swift:1020) |
| Reordering the sidebar by drag | PadSidebarOrderTests (2) | UI | new, not yet run (the handle is found by its "Reorder" label inside the row's cell, as PadPlaylistTests does) |
| Switches and choices on General, Video, Audio, Subtitles, Music and Storage kept across a relaunch | PadSettingsControlsTests.testSwitchesAndChoicesSurviveARelaunch | UI | pass 2026-11-26 |
| Downloads at once: 1–6, − and + off at the ends, kept | PadSettingsControlsTests.testDownloadsAtOnceStaysInItsRangeAndIsKept | UI | pass 2026-11-26 |
| Video › Resume off starts from the beginning (player and server) | PadSettingsControlsTests.testResumeOffStartsFromTheBeginning | UI | pass 2026-11-26 |
| Video › a default quality rung turns the speed check off; Auto brings it back | PadSettingsControlsTests.testAQualityRungTurnsTheSpeedCheckOffAndAutoBringsItBack | UI | pass 2026-11-26 |
| General › Hide TV shows thins Continue Watching to the film; Hide movies as well takes the row off Home; both off gives it back | PadSettingsControlsTests.testHidingContinueWatchingTakesTheRowOffHome | UI | pass 2026-12-06 |
| The list's Watch Together row (SyncPlay: Off) and no Apple Watch or iCloud row; iCloud's switch on General (off and explained in test mode) | PadSettingsControlsTests.testWatchTogetherAndICloudRowsInTheList | UI | changed 2026-12-06, not yet run |

## Sign-in and keyboard

| Function | Test | Kind | Status |
|---|---|---|---|
| Sign-in card centred | PadSignInTests.testSignInCardIsCentredOnTheWideScreen | UI | pass |
| Sign-in shows the one-word wordmark, read as "Aquarium" | PadSignInTests.testSignInShowsTheWordmark | UI | pass 2026-11-26 |
| Return connects; server banner | PadSignInTests.testReturnInTheServerFieldConnects | UI | pass |
| Public users listed | PadSignInTests.testPublicUsersAreListed | UI | pass |
| Password sign-in by Return → sidebar shell | PadSignInTests.testPasswordSignInByKeyboardLandsOnTheSidebarShell | UI | pass |
| Wrong password | PadSignInTests.testWrongPasswordSaysSo | UI | pass |
| Quick Connect code approved by the server | PadSignInTests.testQuickConnectShowsACodeTheServerCanApprove | UI | pass |
| Return submits search; Return through the sign-in form | PadKeyboardTests.testReturnSubmitsSearch, testReturnConnectsAndMovesThroughTheSignInForm | UI | pass |
| Tab from username to password | PadKeyboardTests.testTabMovesFromUsernameToPassword | UI | skip (Tab not delivered as a key by the simulator's on-screen keyboard; MANUAL.md) |
| Escape closes the Info popover and a context menu (hardware key) | PadKeyboardTests.testEscapeDismissesTheInfoPopover, testEscapeDismissesAContextMenu | UI | skip (hardware key presses don't reach the app on this simulator; MANUAL.md) |
| Pointer hover, Pencil, ⌘ overlay | — | manual | manual |
| Plain-HTTP server marked HTTP with its warning | PadSignInMoreTests.testAPlainHTTPServerIsMarkedAndExplained | UI | pass 2026-11-26 |
| "Use a different server" goes back to the address, form gone | PadSignInMoreTests.testADifferentServerGoesBackToTheAddress | UI | pass 2026-11-26 |

## Results

Final state, 2026-11-13 (fix pass on `claude/fix-ipad`, with `claude/fix-tv`
merged), "Aquarium Test iPad Air 11" (iOS 27.0), QA server 8196, `suite-ipad`
reset before each run: the full iPad plan once, then the two failures rerun
alone. The unit plan ran on a private iPhone 17 Pro simulator (iOS 27.0),
where the iPad-only unit tests skip; their last iPad run is the 33 below.

| | Count |
|---|---|
| Unit tests (AquariumTests/iPad) | 36: the earlier 33 (iPad only, last run on the iPad, all pass) and PadQualityPinTests (3, pass on iOS) |
| Unit plan, whole (iPhone simulator) | 155: 122 pass, 33 skip (iPad and TV only), 0 fail |
| UI tests (AquariumUITests/iPad), full plan | 165: 154 pass, 2 expected failures, 7 skipped, 2 failed |

The two failures:

- `PadRegressionTests.testHeroFirstPageSitsWhereTheOthersDo`: failed once in
  the full plan (first hero page measured 182 pt off in landscape) and passed
  rerun alone.
- `PadPlayerChromeTests.testIPadChromeHasEveryControl`: the pill row was not
  found after turning to landscape (2 of 3 runs before these fixes failed
  too). The controls come up with the player and hide 4 s later, about when
  the turn ends: `showControls()` found them up, returned, and they faded.
  Fixed in the test (it brings the controls back whenever they are gone until
  the row is seen); 10 of 10 with `-test-iterations 10`.

The two expected failures are no longer app bugs: the PiP window's position
is iPadOS's (MANUAL.md), and the grid card's missing menu is XCUITest's (a
real long press gives it; MANUAL.md). Skips are the simulator's limits
(hardware keys, Tab, full-screen windows), the hero under a pushed page, the
smoke test of the iPhone's that the plan carries (it skips on an iPad), and the multitrack film
whose encode the QA server can't open.

## Added 2026-11-22 (not yet run)

The rows marked "new, not yet run" above were written on 2026-11-22 from the
source, compiled with `build-for-testing` (iPad and Unit plans) and not run.
`PadMusicMoreTests` was left by an earlier pass and kept after a review of
its identifiers, fixture names and the app's wording; `PadPlayerLogicTests`
was cut to what an iPad host answers differently (its chrome-state and
engine-rule duplicates of AquariumTests/Shared went).


## Delete from Server (added 2026-11-26) — `Views/ServerDelete.swift`

| Function | Test | Kind | Status |
|---|---|---|---|
| When Seerr's way is offered (rights, Radarr/Sonarr set up, title on one, 4K), what removing asks of Seerr, Jellyfin's delete call, the menu entry's rule, the dialog's choices and wording | `ServerDeleteTests` (AquariumTests/Shared) | unit | pass 2026-11-26 (iPhone, Apple TV, Mac) |
| Not offered in a card's menu to an account that may not delete | `PadContextMenuTests.testFilmMenuHasThePlayAndLibraryActions` | UI | pass 2026-11-26 |
| Against a real Seerr, Radarr and Sonarr (`AquariumQA/arr`): the title page's button and a card's menu both offer Delete from Server, the question has Jellyfin, Seerr and Both, leaving it deletes nothing; Both takes a film off Radarr and out of Jellyfin | `PadServerDeleteLiveTests` (3 tests; skip when the stack is down) | UI, live | pass 2026-11-26 |
| Server chapters become the player's list when streaming; one chapter is none (`PlayerModel.chapters(fromServer:)`) | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| A quality change under Auto is made between two players on the clock (2026-12-10): opened behind the picture, swapped as it arrives, a few seconds after play when paused (2026-12-11), in the one player for SharePlay/AirPlay/PiP; how far ahead it opens; a draining read-ahead sizes its own step | AVEngineHandOverTests, HandoverLeadTests, AdaptiveQualityTests (shared) | unit | pass 2026-12-10 (iPhone sim; no iPad run); on a real slow line only on the iPhone simulator |
| A step down's notice goes by where the change is really made, not over missed tries (33 s, 2026-12-12); a change made at once is announced at once | `BitrateNoticeTimingTests.testAChangePutOffIsAnnouncedBeforeWhereItIsMade`, `testAChangeMadeAtOnceIsAnnouncedAtOnce` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the iPad |
| The original file picked by hand on a line too slow for it: a small orange signal meter with a "!" at the top left, no words, gone by itself; none on a fast line, on Auto, a download or live TV; the quality is never changed, and the worded "can't keep up" card stays away (2027-01-01) | PadSlowConnectionTests (switch proxy), ConnectionWatchTests, SlowLineWarningTests | UI, unit | pass 2027-01-01 (iPad Air sim) |
| Auto is transcode-only (2026-12-15): its best is the transcode at the file's own size; it never opens at or climbs to the original | `AutoTranscodeOnlyTests` (shared) | unit | see latest report |
| A climb that fails goes back to the rung it left, not the rung between, and the climb is held under the rung that failed, not at the rung gone back to (2026-12-31; a real Apple TV went 1440p → 4K → 720p → 4K → 480p). Any other rung is still sized by the line's reading where that is lower | `AutoHeavyTopTests` (shared): `testAClimbThatStallsGoesBackToTheRungItLeftAndNotTheRungBetween`, `testAnOrdinaryRungThatFailsIsStillSizedByALineThatFellFurther`, `testTheClimbIsHeldUnderTheRungThatFailedAndNotAtTheRungGoneBackTo`, `testAfterTheHoldTheRungThatFailedMayBeTriedAgain`, `testAClimbThatCouldNotBeLinedUpIsHeldUnderTheRungTried`, `testAStreamThatFailedJustAfterAClimbGoesBackToo`; `AdaptiveQualityTests` (three changed to match) | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| A top that takes more than its rung (the copy of a heavy file's picture, `Quality.autoTopNeed`): climbed to only on the longer speed test (eight seconds, the slowest of its downloads, `SpeedCheck.sustainedRead`), a short check goes as far as the rung under it; failing, it goes back to the rung it left whatever trickled in, and is given up for the rest of the film (also when it gives ground within three minutes of opening, or could not be lined up); the file itself stalling under Auto does not step down to a copy of the same weight; a longer test that falls short holds the top off ten minutes so it is not timed again every two | `AutoHeavyTopTests` (shared), `AutoTranscodeOnlyTests.testAClimbToAHeavyTopWaitsForALineThatCarriesIt` | unit; scripted 2027-01-01 on the Apple TV sim, QA Show S01E22 (79 Mbps 4K HDR) through a private proxy that sends 80 MB at full speed and then 60 Mbps: the short check read 21 Gbps, the longer one 60.7 Mbps, and Auto climbed 720p → 1440p and not to the 4K copy | unit pass 2027-01-01 (iPhone and Apple TV sims); real Apple TV not run (`TV/MANUAL.md`, "A heavy 4K film under Auto") |
| An HDR title that Auto has shown as the server's SDR conversion is kept to SDR for the rest of it (2027-01-01; asked for after a real Apple TV changed colour at each move across its top). Every stream Auto asks for afterwards carries the SDR-only condition (`DeviceProfile.sdrOnlyCondition`, `PlayerModel.keepsSDR`), so its top is the server's conversion at the rung's own bitrate and not the copy of the file's picture, and is an ordinary rung to the policy (`AdaptiveQuality.topTakesItsRung`: a short check climbs to it, a failed climb is held and not given up for the title). Unchanged: an HDR title that stays at its top, an SDR title, a quality picked by hand, Live TV, Auto off. Another title, a fresh start and a hand pick clear it | `AutoKeepsSDRTests` (shared), 34 tests: what counts as HDR (`Quality.isHDR`) and as a conversion (`Quality.autoConverts`), when the condition is asked for, the PlaybackInfo bodies (88.8 Mbps and no condition at an HDR top; 20 Mbps with it on a step down; 36 Mbps with it once kept), both device profiles, the resets, and the policy's treatment of the top | unit | unit pass 2027-01-01 (iPhone and Apple TV sims); on this platform nothing was played: `MANUAL.md`, "An HDR film under Auto keeps one colour". Scripted run on the Apple TV sim only (`TV/COVERAGE.md`) |
| A step down that the read-ahead's fall asks for is sized by the fall from one lump to the next where the stream arrives a segment at a time (`AdaptiveQuality.fallBetweenLumps`), and the engine's own reading is left out of that sum; a lump that is overdue is a line that has changed, and the fall is read as it stands. (2027-01-01: a 76 Mbps stream on a steady 55 Mbps line went 4K → 480p, sized by a twentieth of the stream, because between two whole segments the read-ahead falls a second a second.) The "auto move: down" log line says which figure sized the step (`Decision.sizing`) | `AutoLumpyArrivalTests` (shared): `testASteadyLineTwoThirdsOfAHeavyFilmStepsDownOneRungAndNotFive`, `testAReadingOfOneSegmentDoesNotSizeAStepTheLumpsHaveMeasured`, `testTheSameFilmOnALineThatAllButDiesStillGoesAllTheWayDown`, `testWithNoReadingALineCarryingHalfIsSizedAtHalfAndNotATwentieth`, `testWithNoReadingALineThatDiesIsStillSizedByTheFallItself`, `testAReadAheadThatFallsSmoothlyIsReadAsItAlwaysWas` | unit | unit pass 2027-01-01 (iPhone and Apple TV sims); scripted run on the Apple TV sim only (`TV/COVERAGE.md`) |
| The read-ahead rules by what the stream weighs (2027-01-01): where mpv's cache is a size in bytes that holds only a few seconds of a heavy film, "low" and "healthy" are shares of what it can hold (`PlaybackEngine.runwayCap`), so a full small cache is neither stuck low nor short of playing cleanly, while the same seconds in a cache with room still are; the end of the film in hand is not a read-ahead running down | `AutoReadAheadByWeightTests` (shared): `testAFullSmallCacheIsNotAReadAheadStuckLow`, `testTheSameSecondsWithRoomForMoreAreStuckLow`, `testASmallCacheNearlyEmptyIsStillLow`, `testAFullSmallCacheCountsAsPlayingCleanly`, `testTheEndOfTheFilmInHandIsNotAReadAheadRunningDown`, `testTheSameReadAheadMidFilmStillStepsDown` | unit | pass 2027-01-01 (iPhone and Apple TV sims) |
| A master playlist that lists the same stream again (Jellyfin after a copy of an HDR picture: the copy, then SDR encodes at the same size and rate) is followed to the first, so the copy is opened from a playlist cut to its place: one server start, not two | `PlaylistFromPlaceTests.testTheSameStreamOfferedAgainIsFollowedToTheFirst`, `testStreamsOfDifferentSizeOrRateAreAChoice`, `testAnAttributeIsReadPastTheCommasInAQuotedOne` (shared) | unit; scripted 2027-01-01 on the Apple TV sim: S01E22's 4K copy opened at 30 s from a playlist beginning at 18 s, first frame 2 s after the open | pass 2027-01-01 (iPhone and Apple TV sims) |
| A read-ahead the player threw away, and one wait reported twice, don't give the original up (demo server, 2026-12-11) | `AdaptiveQualityTests.testAReadAheadThrownAwayIsNotASlowLine`, `testAStallReportedTwiceIsOneStall` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the iPad |
| A title Auto opened is not given the 90 s a picked quality is before it may step down (2026-12-11) | `AdaptiveQualityTests.testAStreamAutoPickedIsNotGivenTheTimeAPickIs` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the iPad |
| An Auto move the server doesn't answer is asked for once more, then left: the picture plays on (was "This didn't play", 2026-12-12) | `AutoQualityChoiceTests.testAnAutoMoveTheServerDoesNotAnswerLeavesThePicturePlaying` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the iPad |
| A reload keeps the last frame until the new picture (7 s of black, 2026-12-11); a change missed is tried again where it can be met | `AVEngineHandOverTests.testAReloadHoldsTheLastFrameUntilTheNewPicture`, `testAChangeMissedIsTriedAgainFarEnoughAhead`, `testAStreamReadyLateIsChangedAheadOfThePicture` (shared) | unit | pass 2026-12-12 on the iPhone sim; not run on the iPad |
| Subtitle names lose codec and "External"; a file mpv adds reopens nothing; "reopens the stream" said once, not on a download | PlayerSignInPortTests (shared) | unit | pass 2026-11-28 |
| A subtitle the server burnt in unasked (its default or remembered pick on a transcode) is ticked, and Off reopens without it | PlaybackSourceSubtitleTests (shared); manual MANUAL.md | unit | pass 2026-11-29 |
| Text subtitles on Apple's player are drawn by the app: which are drawn (not picture, ASS, mpv, live, AirPlay), the stream asked for without them, no reopen, the server's file read from bytes | DrawnSubtitleTests (shared) | unit | pass 2026-11-29 |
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
| On a real cellular line: Wi-Fi only stopping a running file and stream, the system's batch after a synced change, resume data kept off cellular on iOS; the server's encode stopping on cancel/pause/delete; a lookup across a server restart; Retry after a changed source | MANUAL (Transfers, 2026-12-23) | manual | not run on cellular; simulator told it was on cellular, 2026-12-24: a stream and a file both stop at once, wait for Wi-Fi and carry on where they were (the file from its byte, and whole at the end) |
| Another account's downloads waiting on Downloads (the note, Start, Remove): the iPhone's page, tested there | PhoneDownloadQueueTests.testAnotherAccountsDownloadsWaitWithANoteAndCarryOnWhenItIsBack; MANUAL.md "Downloads and a change of account" | manual | not run |
| Download menus while downloading (film, poster menu, season, series, music) | MANUAL.md "Downloading again" | manual | not run |

## Server dashboard, phase 1 (added 2026-12-05)

Settings › Account's Server Dashboard rows (administrators only) and the
read-only pages: Overview, Active Sessions, Activity, Logs and a log file.
UI tests sign in as `suite-admin`, the QA server's one administrator.

| Function | Test | Kind | Status |
|---|---|---|---|
| Admin flag from `/Users/Me` policy (admin, ordinary, missing policy, no answer keeps it, per account); a 401/403 drops it (keeping the session) only when `/Users/Me` then says not an administrator: still one, or no answer, keeps the dashboard, quiet calls included; a 500 keeps it | `AdminDashboardTests.testAdministratorFromPolicy`, `testOrdinaryAccountIsNotAdministrator`, `testMissingPolicyIsNotAdministrator`, `testNoAnswerKeepsTheFlag`, `testFlagIsPerAccount`, `testForbiddenDropsTheFlag`, `testUnauthorizedWithLiveTokenDropsTheFlag`, `testRefusalWhileStillAnAdministratorKeepsTheDashboard`, `testRefusalWithNoAnswerFromMeKeepsTheDashboard`, `testAQuietCallsRefusalKeepsTheDashboard`, `testServerErrorKeepsTheFlag` | unit | pass (shared; run on the iPhone sim) |
| Page states: loading → loaded / failed / not allowed; a failed refresh keeps what is shown | `AdminDashboardTests.testRefusalBecomesNotAllowedState` | unit | pass (shared; run on the iPhone sim) |
| Decoding: system info, storage (disks grouped, 404 = none), sessions (window 960, playing first, lines, transcode summary and reasons, play methods incl. remux = Direct Stream), activity paging and severity, log files newest first, log name encoded, log text split/kept to the last 50,000 lines, filter, severity | `AdminDashboardTests` | unit | pass (shared; run on the iPhone sim) |
| The rows are absent for an ordinary account | `PadAdminDashboardTests.testDashboardIsAbsentForAnOrdinaryAccount` | UI | pass |
| The rows are there for an administrator; Overview, Active Sessions (with this device's own session), Activity, Logs and the newest log file each open and show what the server answers | `PadAdminDashboardTests.testDashboardPagesLoadForAnAdministrator` | UI | pass |
| Transcoding reasons from a real transcode, large logs, Share/Save sheets, demotion mid-session | — | manual | MANUAL.md (Server dashboard) |

## Server dashboard, phase 2 (added 2026-12-05)

Session controls, Scheduled Tasks, Scan All Libraries, Restart and Shut Down, and Devices.
UI tests act only on their own stand-in session and device (`AdminTarget`), on
Keyframe Extractor and on the library scan. Restart and Shut Down are never
confirmed against the shared QA server: a stub server stands in.

| Function | Test | Kind | Status |
|---|---|---|---|
| Session controls only for sessions that take commands (websocket + DisplayMessage / something playing); Pause or Resume follows the play state | `AdminActionsTests.testOnlyAConnectedSessionTakesCommands`, `AdminActionsTests.testPauseOrResumeFollowsThePlayState` | unit | pass (shared; run on the iPhone sim) |
| Message, Pause/Unpause/Stop requests (path, verb, body); a refusal drops the administrator flag | `AdminActionsTests.testMessageRequest`, `AdminActionsTests.testPlaybackCommands`, `AdminActionsTests.testRefusedActionDropsTheFlag` | unit | pass (shared; run on the iPhone sim) |
| Scheduled tasks: decoding, grouping by category, outcomes (Cancelled reads Stopped); run and stop (a 500 on stopping an idle task is swallowed) | `AdminActionsTests.testTasksDecodeAndGroup`, `AdminActionsTests.testTaskOutcomes`, `AdminActionsTests.testRunAndStopTask` | unit | pass (shared; run on the iPhone sim) |
| Triggers: the whole list is sent; round trip from the server; each kind sends only its fields; summaries; an unknown type does not crash | `AdminActionsTests.testSetTriggersSendsTheWholeList`, `AdminActionsTests.testTriggersRoundTripFromTheServer`, `AdminActionsTests.testTriggerSendsOnlyWhatItsKindUses`, `AdminActionsTests.testTriggerSummaries`, `AdminActionsTests.testUnknownTriggerTypeReadsAsStartupWithoutCrashing` | unit | pass (shared; run on the iPhone sim) |
| Scan All Libraries request | `AdminActionsTests.testScanAllLibraries` | unit | pass (shared; run on the iPhone sim) |
| Devices: newest first; rename body (null clears); delete; this device is never deleted | `AdminActionsTests.testDevicesDecodeNewestFirst`, `AdminActionsTests.testRenameDevice`, `AdminActionsTests.testDeleteDevice`, `AdminActionsTests.testThisDeviceIsNeverDeleted` | unit | pass (shared; run on the iPhone sim) |
| Restart waited out without the offline screen (and the same failure without a restart does go offline); never back → ordinary rules; too quick to see; 503 is not back; a refused restart changes nothing | `AdminActionsTests.testRestartIsWaitedOutAndNotTakenForTheServerGone`, `AdminActionsTests.testWithoutARestartTheSameFailureGoesOffline`, `AdminActionsTests.testRestartThatNeverComesBackFallsBackToTheOrdinaryRules`, `AdminActionsTests.testRestartTooQuickToSeeSettles`, `AdminActionsTests.testStartingServerAnswering503IsNotBack`, `AdminActionsTests.testRefusedRestartChangesNothing` | unit (stub server) | pass (shared; run on the iPhone sim) |
| Shut down said plainly; another server's power state is not this one's | `AdminActionsTests.testShutDownIsSaidPlainly`, `AdminActionsTests.testAnotherServersPowerIsNotThisOnes` | unit (stub server) | pass (shared; run on the iPhone sim) |
| A stand-in session is messaged, paused, resumed | `PadAdminActionsTests.testMessageAndPauseASession` | UI | pass |
| Scheduled Tasks lists tasks; Keyframe Extractor runs; the library scan is started and stopped | `PadAdminActionsTests.testTasksRunAndStop` | UI | pass |
| The stand-in's device is renamed and named back | `PadAdminActionsTests.testRenameADeviceAndBack` | UI | pass |
| Restart and Shut Down ask first, naming the server; saying no sends nothing | `PadAdminActionsTests.testPowerActionsAskFirst` | UI | pass |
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
| A throwaway user is added with a password and one library; Profile's Download off and Access's second library on are saved and read back from the server, each keeping the other; a new password signs in and the old one doesn't; Delete stays off until the exact name is typed, then deletes | `PadAdminUsersTests.testCreateEditSetPasswordAndDeleteAUser` | UI | pass |
| This account is marked You; its page offers no Delete and says why | `PadAdminUsersTests.testOwnAccountCantBeDeleted` | UI | pass |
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
| Libraries, Plugins (with Repositories and Catalog), API Keys and Backups each open and list what the server has | `PadAdminServerTests.testEachPageLoads` | UI | pass |
| A throwaway library is made on a folder chosen in the server's folder browser (path typed, gone to, chosen), with the whole options object; given a second folder; renamed (folders kept); Remove stays off until the exact name is typed, then removes it; the server's own libraries untouched | `PadAdminServerTests.testCreateAddAFolderRenameAndRemoveALibrary` | UI | pass |
| A throwaway API key is made and shown in full once; Hide masks it to its last four; Revoke asks first, then revokes it; other keys untouched | `PadAdminServerTests.testCreateAndRevokeAnAPIKey` | UI | pass |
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
| Every configuration object (general, encoding, network, branding, livetv) goes back exactly as it came, unknown and nested fields included; paths; ids unique on each page | `AdminConfigTests.testEveryObjectGoesBackExactlyAsItCame`, `AdminConfigTests.testPathsAndNestedValues`, `AdminConfigTests.testEveryFieldIdIsUniqueOnItsPage` | unit | pass (shared; run on the iPhone sim) |
| A save sends the whole object with only the changed fields altered: General keeps PluginRepositories and unknown fields; it goes onto the object as the server has it now (changes made elsewhere meanwhile kept); Playback posts only the objects it changed; one codec toggled changes only that codec; Network keeps what the app doesn't show (published URIs); Branding; Live TV recording settings keep tuners and guides | `AdminConfigTests.testGeneralSaveSendsTheWholeObjectWithThePluginCatalog`, `AdminConfigTests.testASaveGoesOntoTheObjectAsItIsNow`, `AdminConfigTests.testPlaybackSavesOnlyTheObjectsItChanged`, `AdminConfigTests.testACodecToggleChangesOnlyThatCodec`, `AdminConfigTests.testNetworkSaveIsWholeAndKeepsWhatTheAppDoesntShow`, `AdminConfigTests.testBrandingSave`, `AdminConfigTests.testRecordingSettingsKeepTunersAndGuides` | unit | pass (shared; run on the iPhone sim) |
| Nothing is sent when a value is refused; a folder the server can't find is caught before saving; a 403 closes the dashboard | `AdminConfigTests.testNothingIsSentWhenAValueIsRefused`, `AdminConfigTests.testAMissingFolderIsCaughtBeforeSaving`, `AdminConfigTests.testARefusedSaveClosesTheDashboard` | unit | pass (shared; run on the iPhone sim) |
| Changes said plainly (a password shows only None/Set); units shown and kept in the server's own (seconds, bits); typing the same number back is no change; a true/false choice is sent as a bool | `AdminConfigTests.testChangesAreSaidPlainlyAndAPasswordNeverShows`, `AdminConfigTests.testUnitsAreShownAndKeptInTheServersOwn`, `AdminConfigTests.testTypingANumberBackIsNoChange`, `AdminConfigTests.testABoolChoiceIsSentAsABool` | unit | pass (shared; run on the iPhone sim) |
| Validation: ports 1–65535 and HTTP ≠ HTTPS; addresses, CIDR networks, hosts and interface names; base URL; HTTPS needs a certificate; paths; resume minimum below maximum; other number ranges; an odd value already on the server never blocks another change | `AdminConfigTests.testPortsMustBeInRangeAndDifferent`, `AdminConfigTests.testAddressesAndNetworksMustBeWellFormed`, `AdminConfigTests.testBaseURLHTTPSAndPaths`, `AdminConfigTests.testResumePercentagesInOrder`, `AdminConfigTests.testOtherNumbers`, `AdminConfigTests.testAnOddValueAlreadyThereNeverBlocksAnotherChange`, `AdminConfigTests.testAddresses` | unit | pass (shared; run on the iPhone sim) |
| Cut-off warnings: moving the app's port; base URL; Require HTTPS / HTTPS off / certificate; remote access off when the app isn't local; LAN list, IP filter, bind addresses, IPv4/IPv6; harmless changes warn of nothing | `AdminConfigTests.testMovingTheAppsPortCutsItOff`, `AdminConfigTests.testBaseURLHTTPSAndRemoteAccess`, `AdminConfigTests.testBindingAndIPVersions`, `AdminConfigTests.testHarmlessChangesWarnOfNothing` | unit | pass (shared; run on the iPhone sim) |
| Which changes need a restart (network fields bound at start-up; not LAN, remote access or the filter) | `AdminConfigTests.testWhichChangesNeedARestart` | unit | pass (shared; run on the iPhone sim) |
| Live TV: tuners and guides read from the object; adding a tuner sends the whole TunerHostInfo; refusals (type, address, count); remove by id; discovery fills the form; an XMLTV guide starts from the server's default; Refresh Guide runs the RefreshGuide task; the web dashboard link | `AdminConfigTests.testTunersAndGuidesFromTheObject`, `AdminConfigTests.testAddingATunerSendsTheWholeInfo`, `AdminConfigTests.testTunerRefusals`, `AdminConfigTests.testRemoveTunerAndGuideSendTheirIds`, `AdminConfigTests.testDiscoveryFillsTheForm`, `AdminConfigTests.testAddingAnXmltvGuideStartsFromTheServersDefault`, `AdminConfigTests.testRefreshGuideRunsTheTask`, `AdminConfigTests.testTheWebDashboardLink` | unit | pass (shared; run on the iPhone sim) |
| Phase 5 is on iPhone, iPad and Mac, not the Apple TV | `AdminConfigTests.testPhaseFivePagesAreNotOnAppleTV` | unit | pass (shared; run on the iPhone sim) |
| General, Playback, Networking, Branding and Live TV each open with the server's own values (library monitor delay, H.264 CRF, HTTP port, splash switch, the QA tuner listed, pre-padding in minutes) | `PadAdminConfigTests.testEachPageLoadsWithTheServersValues` | UI | pass |
| Networking refuses a port past 65535 (problem shown, Save off); a good port turns Save on and asks first, warning that the app's port changes; Cancel sends nothing (the server keeps its port) | `PadAdminConfigTests.testNetworkingRefusesABadPortAndWarnsBeforeCuttingAquariumOff` | UI | pass |
| As an administrator not given every library (Books, Music) and without control of other people's sessions: every dashboard page opens, and after each the page doesn't say not an administrator and the rows stay on Account (the 2026-12-05 Libraries bug) | `PadAdminRestrictedTests.testEveryPageKeepsTheDashboardForARestrictedAdministrator` | UI | pass |
| Same account: Scan on a library it isn't given and a message to a session each say why they're refused, nothing is delivered, and the dashboard stays | `PadAdminRestrictedTests.testRefusedScanAndMessageSayWhyAndKeepTheDashboard` | UI | pass |
| Branding's sign-in message is changed, read back from the server and on the reopened page, and put back | `PadAdminConfigTests.testBrandingSignInMessageChangesReadsBackAndIsRestored` | UI | pass |
| Saving General/Playback/Networking/Live TV on a real server, the restart that follows, a real cut-off, adding and removing tuners and XMLTV guides, discovery, Refresh Guide Data, the folder browser for paths | — | manual | MANUAL.md (Server dashboard, phase 5) |
| First-run intro: basic path to the end, each slot holding its animation (held still); someone who had the app starts on Advanced and can skip | PadIntroTests | UI | pass 2026-12-12 |
| Intro animations in motion | MANUAL (First-run intro, step 4) | manual | not checked on an iPad |
| "Transcode Not Available": Settings › Video, a title's Download menu and the player's Quality card grey out what the server won't convert and change back on the open screen when transcoding arrives | PadTranscodeUnavailableTests | UI | see the run 2026-12-21 |
| Transcode Not Available on a real server | MANUAL (Transcode Not Available) | manual | not checked |

## Network cache and numbers from outside (2026-12-23)

| Function | Test | Kind | Status |
|---|---|---|---|
| Nothing asked of the server is kept by the system's network cache (2026-12-23; it held the sign-in password and tokens): the client's sessions and the one for single requests have no cache, the shared cache has no room, the file older versions wrote is deleted at launch and nothing else in its folder, the pictures' cache has a folder of its own | NetworkPrivacyTests (shared) | unit | pass 2026-12-23 on the iPhone simulator (the unit plan has no iPad run) |
| Numbers from outside never stop the app (2026-12-23): a guide's episode numbers past 100,000 or below 0 are not read; a SharePlay spot that is not a number, negative or past 30 days is dropped; `Format.clock` and `Format.whole` on 1e30, infinity and not-a-number; a trickplay sheet 0, negative or over 100 tiles a side, or a thumbnail over 8,192 pixels, is no thumbnail and no sheet is asked for; a box longer than any file ends the reading; a fragment at the end of time and a fault of any length can be read and described | OutsideNumbersTests, XMLTVEpisodeNumberTests, SharePlayProgressTests, PlayTrickplayStoreTests, StreamSeamsTests (shared) | unit | pass 2026-12-23 on the iPhone simulator (the unit plan has no iPad run) |
| On real hardware: no cache file after updating and signing in, pictures fetched again once | MANUAL (Network cache, 2026-12-23) | manual | not checked |
| The right to download (2026-12-23; the server's "Allow media downloads" switch was never read): which right each kind of download needs (the file as it is: downloads; a converted one: downloads and video conversion); an account without it queues nothing, restarts nothing and asks the server nothing; Download All Music is refused before the library is read; the right comes back with the server's answer (`TranscodeRights.downloadRefusal`, `DownloadManager.mayDownload`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A title the server gave a new id is still seen as downloaded by the menus, and Delete Download deletes the copy that is here; a film by name and length, an episode by series, season and number; its own state first (`DownloadManager.status(matching:)`, `downloadedId(matching:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A downloaded copy started from a page resumes where the page's item shows it was left when that is newer than anything the record knows, and not when the place here is newer or the page is older than the server's last word (`DownloadManager.resumeSeconds(of:asShownBy:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Whole Series and season downloads are listed by the server at the moment of asking, a season that won't list is named in what the person is told and the rest is queued, and an empty season is not a failure (`DownloadBatch`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A series' or season's count takes in an episode that arrived since it was last counted, keeps what it had when the refetch fails, and is forgotten when the account changes (`DownloadSizes.warm(again:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Deleting the downloaded film that is playing closes the player and tells the server once where it was left; with no start heard by the server the place is owed and sent with the next sync; another download's delete leaves the player alone (`DownloadManager.delete`, `OfflineProgress.end(_:deleted:)`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Deleting the song that is playing: with no server the next one plays or the player stops cleanly, with a server the same song is asked of the server; the song made ready to follow is let go without disturbing the one playing (`MusicPlayer.downloadWillBeDeleted`) | MusicAccountAndDeleteTests (shared) | unit | pass 2026-12-23 (iPhone) |
| Remove Download on the song that is playing: the mark goes and the music carries on from where it was, from the server | PadDownloadLineTests.testRemovingTheSongThatIsPlayingCarriesOnFromTheServer | UI | pass 2026-12-23 (iPad Air 11) |
| A converted download on a slow line says what it waits for, then how far it has got; with the server gone it is kept, not failed; with it back it goes on by itself and finishes | PadDownloadLineTests.testADownloadSaysHowItIsGoingAndGoesOnAfterTheLineIsCut | UI | pass 2026-12-23 (iPad Air 11) |
| A downloaded film played from its page plays the copy on the device, a file or a stream package, and asks the server for no stream; a quality or a version asked for by name, a failed copy, and one whose file has gone are streamed; a package that won't open is played from the server from the same place and marked to be made again, or, with no server, says so; it starts at the noted place, the top (asked to, resuming off, or watched to the end) or where it was told | DownloadPlaybackTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A server's answer that comes after a sign-out or a change of account does not sign the old account back in (`JellyfinClient.checkOnline`) | ClientStubTests.testAProbeAnsweredAfterASignOutDoesNotSignBackIn (shared) | unit | pass 2026-12-23 (iPhone) |
| A transfer carried on under a sign-in replaced since (the account signed in again) is turned away with a 401 and starts over at once, in its own place, with no try used up; turned away under the present sign-in it is a try, and waits | DownloadPumpTests.testATransferAskedForUnderAReplacedSignInStartsOverAtOnceInItsPlace, testATransferTurnedAwayUnderThePresentSignInIsATry (shared) | unit | pass 2026-12-23 (iPhone) |
| The offline music index is each account's own (2026-12-23; it was one for the device): its own file, one account's stars and counts not shown to the next and back when it returns, a star given offline never sent under another account's name, pages told when it changes hands; the words when a followed playlist's new songs don't fit (`OfflineMusicIndex`) | MusicAccountAndDeleteTests (shared) | unit | pass 2026-12-23 (iPhone) |
| The Shortcuts download says how what it queued stands (running, paused, waiting for Wi-Fi, started behind, waits for the app) and waits a few seconds for a transfer to be handed to the system (`DownloadIntent.standing`, `queuedDialog`, `DownloadManager.waitUntilHandedOver`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| A transfer row says why a stream at nothing is not stuck, on iPhone, iPad and now the Mac (`TransferWaitNote`) | DownloadPermissionTests (shared) | unit | pass 2026-12-23 (iPhone) |
| "Download Not Available" on an iPad: a film's Download menu and a show's Whole Series greyed out under the words; an account that may download sees none of it | PadDownloadPermissionTests | UI | pass 2026-12-23 |
| A really restricted account, deleting what plays beside the player, a new episode arriving | MANUAL (Download menus, the right to download, and deleting what plays) | manual | not checked |
| Auto on a bad line (2026-12-23, the same code as the iPhone's): a stall whose stream is replaced is over, so the next is counted; a step down overtakes one still being lined up and is not kept behind its opening; a long stall while a step down is brought in is not held off by the cooldown; a slow line's readings count for the time they took; a stream that fails twice is asked a rung down; the log says why a stall moved nothing | AutoStallTests, AdaptiveQualityTests, ThroughputEstimatorTests (shared) | unit | pass 2026-12-23 (test iPhone and Apple TV; no iPad UI test, nothing seen or tapped changed) |
| An opening under Auto that is nearly ready (2027-01-02): with the line bringing it in at the film's own rate, short of the usual headroom, it is given the 6 s a new conversion would take before it is given up, and its first short stall is not taken for a line too slow; a line under the film's rate is stepped down from at 8 s as before | `AdaptiveQualityTests` ("An opening that is nearly ready"), `AutoQualityScenarioTests.testAnOpeningNearlyReadyIsNotReopened`, `AutoOpeningTests.testAnOpeningNearlyReadyIsReopenedOnlyOnceItsWaitIsOver`, `ConnectionWatchTests` (shared) | unit | the same code as the iPhone's; not run on an iPad |
| The same on a real iPad: a falling line, a second fall after a step down, Split View, Stage Manager, an external display, Picture in Picture, AirPlay, Wi-Fi off and on | MANUAL (Auto quality on the iPad) | manual | not checked on an iPad; simulator 2026-12-24: steps down in every window mode, with an 11 s stop in 6 runs of 10, and 95 s in Picture in Picture; after the fixes of the same day full screen 3.5 s and none, Picture in Picture 17 and 16 s; repeated that night, one run in eight stopped 2.9 s and one of two in Picture in Picture 33 s, both mended (`AVEngineHandOverTests`, shared); then fourteen ordinary runs with no stop, and Picture in Picture 16 s four times and 29 s once; mended again, then 16 to 17 s in all twelve |
| Which version to download: what there is to ask (one title, a batch), sizes, qualities and addresses of the version chosen, the choice kept in the queue across a relaunch, on the record, through Retry and starting over, a version gone from the server, no question for one version, music or an account that may not download, a shortcut that names it (`DownloadVersions`) | DownloadVersionTests (shared) | unit | pass 2026-12-24 (iPhone 17) |
| The same on the title's page and in a card's menu with FX Versions | PadDownloadVersionTests | UI | pass 2026-12-24 (iPad Air 11) |
| A real library, a show with several versions | MANUAL (Which version to download) | manual | not checked |
| Auto in a group (SyncPlay, SharePlay) is Auto: ticked, not held, and a stall there is still answered with a step down; "ready" waits for a stream still being opened, up to a minute, and 15 s otherwise | GroupAutoQualityTests (shared) | unit | pass 2026-12-24 (iPad simulator, 4 tests) |
