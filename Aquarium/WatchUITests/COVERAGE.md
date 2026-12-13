# Watch test coverage

Every function in the watch app (`Watch/*.swift`, `Watch/Views/`), its widget
extension (`WatchWidgets/`), the shared watch types (`Shared/WatchSyncTypes.swift`,
`Shared/WatchWidgetSnapshot.swift`) and the phone's side of the relay
(`Aquarium/Core/WatchLink.swift`, `WatchRemote.swift`), with the tests that reach it.

Generated from the sources and the last test results; a function counts as reached
when a test calls it by name (or a test's helper does). **Kind**: unit
(`WatchTests/`, `AquariumTests/Shared/Watch*`), UI (`WatchUITests/`), manual
(`WatchUITests/MANUAL.md`). **Status**: pass, expected failure (a known bug kept
with `XCTExpectFailure`), skip, not run, or manual. A View's private helpers are
reached through its screen; the view table lists the UI tests that open it.

Regenerate after a run:

```
xcrun xcresulttool get test-results tests --path <run>.xcresult > results.json
python3 -I Aquarium/WatchUITests/coverage.py Aquarium Aquarium/WatchUITests/COVERAGE.md results-unit.json results-ui.json results-phone.json
```

## Watch/WatchApp.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `AquariumWatchApp.init` | 30 | runs at every host launch (unit and UI) | unit | covered |
| `WatchDelegate.handle` | 79 | WKRefreshBackgroundTask can't be made in a test; MANUAL.md §7 (background wakes) | manual | manual |
| `WatchDelegate.scheduleRefresh` | 123 | WKApplication.scheduleBackgroundRefresh has no observable result in a test; MANUAL.md §6, §7 | manual | manual |
| `WatchActions.handle` | 139 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testOtherLinksAreIgnored`, `WatchLinkTests.testDeleteMessagesGoByGroup` (+6 more) | unit | pass |
| `WatchActions.resumeBook` | 156 | `WatchActionsTests.testResumeCarriesOnAPausedBook`, `WatchActionsTests.testResumeTakesTheServersBookInProgress`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testResumeWithNoBookSaysThereIsNone` | unit | pass |
| `WatchActions.play` | 176 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchActionsTests.testPlayingAnUnknownIdDoesNothing`, `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach` (+4 more) | unit | pass |
| `WatchActions.songs` | 195 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `WatchActions.refreshBookPositions` | 225 | `WatchBookPlaceTests.testRefreshAsksForTheBooksOnTheWatchAndAppliesThem`, `WatchBookPlaceTests.testRefreshAsksNothingOfflineSignedOutOrWithNoBooks`, `WatchBookPlaceTests.testRefreshWithATimeoutReturnsWhatCameInTime`, `WatchBookPlaceTests.testRefreshKeepsAnEarlyPlace` | unit | pass |

## Watch/WatchClient.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `JellyfinClient.makeSession` | 119 | through `JellyfinClient.useTestProtocols`, `JellyfinClient.resetConnections` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.useTestProtocols` | 135 | `WatchClientTests.testAPositionInTheLastFiveMinutesOfAFinishedBookLeavesItFinished` | unit | pass |
| `JellyfinClient.testResetReach` | 144 | not reached by any test | none | — |
| `JellyfinClient.testExpireDirectDown` | 155 | `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain`, `WatchServerReachTests.testLookingAgainIsOneShortTry` | unit | pass |
| `JellyfinClient.load` | 162 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `JellyfinClient.isTransient` | 172 | through `JellyfinClient.retryDelay` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.wantsNewConnections` | 189 | `WatchServerReachTests.testWhenAnotherTryIsWorthIt` | unit | pass |
| `JellyfinClient.retryDelay` | 201 | `WatchServerReachTests.testWhenAnotherTryIsWorthIt` | unit | pass |
| `JellyfinClient.resetConnections` | 210 | through `JellyfinClient.loadWithRetries` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.answeredDirectly` | 219 | `WatchServerReachTests.testAPassingFailureIsTriedAgainOnNewConnections`, `WatchServerReachTests.testOutOfReachOnlyAfterEveryTry` | unit | pass |
| `JellyfinClient.loadWithRetries` | 225 | through `JellyfinClient.request`, `JellyfinClient.fetchData` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.init` | 252 | the singleton, made at host launch; its device id, kept in the keychain since 2026-12-13 (`DeviceIdentity`, rules in DeviceIdentityTests on the phone): WatchClientTests.testTheWatchIsItsOwnDeviceToTheServer | unit | changed 2026-12-13 |
| `JellyfinClient.install` | 269 | `WatchClientTests.testTheSameAccountAgainOnlyRefreshesTheToken`, `WatchLinkTests.testDeleteMessagesGoByGroup`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord`, `WatchLinkTests.testACancelOnThePhoneIsACancelHere` | unit | pass |
| `JellyfinClient.signOut` | 287 | `WatchBookPlaceTests.testRefreshAsksNothingOfflineSignedOutOrWithNoBooks`, `WatchClientTests.testSignOutForgetsAccountAndToken`, `WatchClientTests.testNothingIsAskedSignedOut`, `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce` (+1 more) | unit | pass |
| `JellyfinClient.keychainAccount` | 295 | through `JellyfinClient.install`, `JellyfinClient.signOut` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.pathId` | 306 | `WatchClientTests.testPathIdsAreEscapedOnlyWhenTheyNeedIt` | unit | pass |
| `JellyfinClient.encode` | 312 | `WatchWidgetSnapshotTests.testTheSnapshotRoundTrips`, `WatchClientTests.testQueriesEscapeThePlusSign`, `WatchDownloadsTests.testTheInventoryIsCutToFitAMessage`, `WatchSyncTypesTests.testFileContentsRoundTrip` (+11 more) | unit | pass |
| `JellyfinClient.authorizationHeader` | 318 | through `JellyfinClient.authHeaders`, `JellyfinClient.request` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.authHeaders` | 330 | through `JellyfinClient.fetchData`, `JellyfinClient.stream`, `JellyfinClient.downloadRequest` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.authorized` | 347 | `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce` | unit | pass |
| `JellyfinClient.request` | 368 | `WatchClientTests.testNothingIsAskedSignedOut`, `WatchSyncTypesTests.testFileContentsRoundTrip` | unit | pass |
| `JellyfinClient.noteSignInRefused` | 445 | through `JellyfinClient.request` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.get` | 452 | through `JellyfinClient.items`, `JellyfinClient.item`, `JellyfinClient.resumeAudio` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.decode` | 463 | `WatchWidgetSnapshotTests.testTheSnapshotRoundTrips`, `WatchDownloadsTests.testTheRecordIsWrittenBesideItsFile`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads`, `WatchLinkTests.testTheContextCarriesThePlanToTheDownloads` (+12 more) | unit | pass |
| `JellyfinClient.checkOnline` | 470 | `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch` (+12 more) | unit | pass |
| `JellyfinClient.checkDirect` | 487 | `WatchServerReachTests.testNothingButAListGoesThroughThePhone` | unit | pass |
| `JellyfinClient.fetchData` | 499 | `WatchServerReachTests.testACoverIsFetchedAgainAfterOneBadMoment` | unit | pass |
| `JellyfinClient.items` | 527 | `WatchClientTests.testATransportFailureIsOfflineAndAnAnswerIsBackOnline`, `WatchClientTests.testA401IsAnExpiredSignInNotAnOutage`, `WatchClientTests.testSettingsDoesNotSayConnectedWhileTheSignInIsRefused`, `WatchClientTests.testOtherErrorsCarryTheirStatus` (+19 more) | unit | pass |
| `JellyfinClient.item` | 552 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchClientTests.testUnreadableAnswersSaySo`, `WatchClientTests.testOneItemWithEverythingAPageNeeds` (+2 more) | unit | pass |
| `JellyfinClient.items` | 558 | `WatchClientTests.testATransportFailureIsOfflineAndAnAnswerIsBackOnline`, `WatchClientTests.testA401IsAnExpiredSignInNotAnOutage`, `WatchClientTests.testSettingsDoesNotSayConnectedWhileTheSignInIsRefused`, `WatchClientTests.testOtherErrorsCarryTheirStatus` (+19 more) | unit | pass |
| `JellyfinClient.resumeAudio` | 570 | `WatchClientTests.testResumeAudioAsksForAudioInProgress` | unit | pass |
| `JellyfinClient.recentlyPlayedSongs` | 583 | `WatchClientTests.testRecentlyPlayedSongs` | unit | pass |
| `JellyfinClient.albums` | 589 | `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testListsThePagesRead`, `WatchNavigatorTests.testRoutesCompareByWhatTheyShow` | unit | pass |
| `JellyfinClient.albumTracks` | 593 | `WatchClientTests.testAlbumTracksComeInSleeveOrder`, `WatchDownloadsTests.testListsThePagesRead` | unit | pass |
| `JellyfinClient.albumArtists` | 601 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.albums` | 617 | `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testListsThePagesRead`, `WatchNavigatorTests.testRoutesCompareByWhatTheyShow` | unit | pass |
| `JellyfinClient.songs` | 623 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `JellyfinClient.genres` | 629 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.songs` | 642 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `JellyfinClient.songs` | 648 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `JellyfinClient.randomSongs` | 654 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.playlists` | 658 | `WatchClientTests.testPlaylistsLeaveOutOnlyWhatPlainlyIsntMusic`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testRemovingAPlaylistTellsThePhoneUnlessThePhoneAsked` (+9 more) | UI + unit | pass |
| `JellyfinClient.playlistItems` | 667 | `WatchClientTests.testPlaylistItemsInTheirOwnOrderWithTheWebFallback`, `WatchClientStubURLProtocolTests.testAPlaylistsSongsDecode` | unit | pass |
| `JellyfinClient.audiobooks` | 693 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.search` | 707 | `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered` | unit | pass |
| `JellyfinClient.query` | 708 | `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce`, `WatchClientTests.testItemsQueryCarriesEverythingAsked`, `WatchClientTests.testOneItemWithEverythingAPageNeeds`, `WatchClientTests.testItemsByIdGoFiftyAtATime` (+10 more) | unit | pass |
| `JellyfinClient.imageURL` | 729 | `WatchClientTests.testNothingIsAskedSignedOut`, `WatchClientTests.testImageAddressesFallBackFromItemToAlbum` | unit | pass |
| `JellyfinClient.ladder` | 744 | through `JellyfinClient.imageURL` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.stream` | 784 | `WatchClientTests.testADirectStreamIsLetInByItsHeader`, `WatchClientTests.testATranscodeCarriesTheTokenInItsAddress`, `WatchClientTests.testAStreamTheClientCantUseIsAnError` | unit | pass |
| `JellyfinClient.stopTranscode` | 827 | `WatchClientTests.testStoppingATranscodeNamesThisDeviceAndSession` | unit | pass |
| `JellyfinClient.downloadRequest` | 843 | `WatchClientTests.testNothingIsAskedSignedOut`, `WatchClientTests.testADownloadIsAnAACEncodeWithTheTokenInAHeader`, `WatchClientTests.testADownloadTheWatchCanPlayIsTheServersOwnFile` | unit | pass |
| `JellyfinClient.estimatedBytes` | 870 | `WatchClientTests.testTheSizeOfADownloadComesFromItsLength`, `WatchDownloadsTests.testPhoneProgressMovesTheBarAndStartsItsPatienceAgain`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord`, `WatchOnWatchGroupsTests.testTheQueueShowsWhatMovesThenWhatWaitsInTheOrderItWillStart` (+1 more) | unit | pass |
| `JellyfinClient.reportStopped` | 891 | `WatchClientTests.testAPositionIsAStoppedReport`, `WatchServerReachTests.testNothingButAListGoesThroughThePhone` | unit | pass |
| `JellyfinClient.reportPlaying` | 913 | `WatchClientTests.testBestEffortRequestsDontChangeTheState`, `WatchClientTests.testLiveReportsNameStartAndProgress` | unit | pass |
| `JellyfinClient.markPlayed` | 924 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchServerReachTests.testAPlayIsNotSentTwice` | unit | pass |
| `JellyfinClient.markUnplayed` | 930 | `WatchClientTests.testAPlayIsCountedWithItsDate` | unit | pass |
| `JellyfinClient.send` | 944 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchClientTests.testASongHeardOffTheWatchIsCountedAsAPlay`, `WatchClientTests.testAStreamedPlayIsAStoppedReportNotASecondPlay`, `WatchClientTests.testABookPositionOlderThanTheServersLastPlayIsDropped` (+3 more) | unit | pass |
| `AnyEncodable.init` | 972 | every POST body (WatchClientTests reports, PlaybackInfo) | unit | covered |
| `AnyEncodable.encode` | 973 | `WatchWidgetSnapshotTests.testTheSnapshotRoundTrips`, `WatchClientTests.testQueriesEscapeThePlusSign`, `WatchDownloadsTests.testTheInventoryIsCutToFitAMessage`, `WatchSyncTypesTests.testFileContentsRoundTrip` (+11 more) | unit | pass |
| `WatchKeychain.query` | 983 | `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce`, `WatchClientTests.testItemsQueryCarriesEverythingAsked`, `WatchClientTests.testOneItemWithEverythingAPageNeeds`, `WatchClientTests.testItemsByIdGoFiftyAtATime` (+10 more) | unit | pass |
| `WatchKeychain.store` | 991 | `WatchTestModeTests.testTokensStayOutOfTheKeychainInTestMode` | unit | pass |
| `WatchKeychain.token` | 1003 | `WatchClientTests.testInstallSignsInAndKeepsTheTokenOutOfTheAccount`, `WatchClientTests.testTheSameAccountAgainOnlyRefreshesTheToken`, `WatchClientTests.testSignOutForgetsAccountAndToken`, `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce` (+5 more) | unit | pass |
| `WatchKeychain.delete` | 1017 | `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testAPlaylistThePhoneSwitchedOffIsNotToldBack`, `WatchDownloadsTests.testADeleteFromThePhoneGoesByGroup`, `WatchTestModeTests.testTokensStayOutOfTheKeychainInTestMode` (+1 more) | unit | pass |

## Watch/WatchDownloads.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchRecord.init` | 86 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads` | unit | pass |
| `WatchRecord.init` | 111 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads` | unit | pass |
| `WatchDownloads.init` | 302 | the singleton, made at host launch (loads records, plan, wants) | unit | covered |
| `WatchDownloads.folder` | 374 | `WatchDownloadsTests.testTheRecordIsWrittenBesideItsFile`, `WatchDownloadsTests.testWhatIsAlreadyComingTakesItsRoomFirst`, `WatchDownloadsTests.testAWholeFileIsBelieved`, `WatchDownloadsTests.testAFileWithinThreePercentIsWhole` (+38 more) | unit | pass |
| `WatchDownloads.artFile` | 378 | `WatchImagesTests.testTheCoverBesideADownloadIsUsedFirst`, `WatchImagesTests.testAFileCoverLoadsAndIsCached`, `WatchImagesTests.testARecordWithACoverOnDiskSaysSo` | unit | pass |
| `WatchDownloads.loadRecords` | 382 | read once in init; a relaunch keeping state is WatchPlaybackTests.testPausingABookKeepsItsPlaceOnTheServer | manual | manual |
| `WatchDownloads.loadIndex` | 414 | `WatchTransferResilienceTests.testTheIndexIsWrittenAndReadBack` | unit | pass |
| `WatchDownloads.writeIndex` | 425 | through `WatchDownloads.changed`, `WatchDownloads.handOffToPhone` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.checkFolders` | 453 | `WatchTransferResilienceTests.testTheFoldersCorrectAnIndexThatIsBehind` | unit | pass |
| `WatchDownloads.checkAgainstFolders` | 490 | not reached by any test | none | — |
| `WatchDownloads.apply` | 498 | `WatchDownloadsTests.testAPlaylistTakenOffHereIsntPutBackByAnOldPlan`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed`, `WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+22 more) | unit | pass |
| `WatchDownloads.loadWants` | 538 | read once in init (wants.json is checked written: WatchWantsTests.testTheWantsListSurvivesOnDisk) | manual | manual |
| `WatchDownloads.saveWants` | 545 | through `WatchDownloads.dropWant`, `WatchDownloads.checkWants`, `WatchDownloads.keep` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.loadPlaylists` | 551 | read once in init | manual | manual |
| `WatchDownloads.reindex` | 556 | through `WatchDownloads.apply`, `WatchDownloads.save`, `WatchDownloads.enqueue` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.save` | 561 | through `WatchDownloads.apply`, `WatchDownloads.retry`, `WatchDownloads.withdraw` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.savePlaylists` | 579 | through `WatchDownloads.delete`, `WatchDownloads.deletePlaylist`, `WatchDownloads.deleteEverything` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.persistTasks` | 584 | through `WatchDownloads.deleteEverything`, `WatchDownloads.finishActive` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.changed` | 588 | through `WatchDownloads.apply`, `WatchDownloads.save`, `WatchDownloads.savePlaylists` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.record` | 608 | `WatchBookPlaceTests.testNotingAPlaceMarksItForTheServer`, `WatchBookPlaceTests.testUnderFiveMinutesLeftIsFinished`, `WatchBookPlaceTests.testStartingAFinishedBookAgainIsNotFinished`, `WatchBookPlaceTests.testASongPast98PercentIsHeard` (+75 more) | unit | pass |
| `WatchDownloads.isComplete` | 612 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason` | unit | pass |
| `WatchDownloads.isStarting` | 615 | through WatchDownloads.queue (WatchOnWatchGroupsTests) | unit | covered |
| `WatchDownloads.isQueuedOrRunning` | 617 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason` | unit | pass |
| `WatchDownloads.mediaURL` | 622 | `WatchDownloadsTests.testAWholeFileIsBelieved`, `WatchDownloadsTests.testAMissingFileIsNoMediaURL` | unit | pass |
| `WatchDownloads.fraction` | 629 | `WatchWidgetSnapshotTests.testHowFarIn`, `WatchDownloadsTests.testPhoneProgressMovesTheBarAndStartsItsPatienceAgain`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord` | unit | pass |
| `WatchDownloads.albumTracks` | 656 | `WatchClientTests.testAlbumTracksComeInSleeveOrder`, `WatchDownloadsTests.testListsThePagesRead` | unit | pass |
| `WatchDownloads.playlistSongs` | 660 | WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch | unit | covered |
| `WatchDownloads.freeBytes` | 664 | `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes` | unit | pass |
| `WatchDownloads.enqueue` | 677 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch` (+108 more) | unit | pass |
| `WatchDownloads.writeMeta` | 718 | through `WatchDownloads.enqueue` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.retry` | 738 | `WatchDownloadsTests.testRetryQueuesAFailureAgainFromNothing`, `WatchOnWatchGroupsTests.testRemoveCancelAndRetryByGroup` | unit | pass |
| `WatchDownloads.retryAllFailed` | 750 | `WatchDownloadsTests.testRetryQueuesAFailureAgainFromNothing` | unit | pass |
| `WatchDownloads.cancel` | 755 | `WatchDownloadsTests.testCancelForgetsAQueuedItem`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch`, `WatchDownloadsTests.testCancellingWhatThePhoneIsFetchingTellsThePhone`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+6 more) | unit | pass |
| `WatchDownloads.persistDeclined` | 772 | through `WatchDownloads.cancel`, `WatchDownloads.deletePlaylist`, `WatchDownloads.dropWant` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.delete` | 778 | `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testAPlaylistThePhoneSwitchedOffIsNotToldBack`, `WatchDownloadsTests.testADeleteFromThePhoneGoesByGroup`, `WatchTestModeTests.testTokensStayOutOfTheKeychainInTestMode` (+1 more) | unit | pass |
| `WatchDownloads.withdraw` | 790 | through `WatchDownloads.deletePlaylist`, `WatchDownloads.syncPlaylist` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.deleteBook` | 804 | through `WatchDownloads.delete` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.deleteAlbum` | 809 | `WatchDownloadsTests.testRemovingAnAlbumLeavesTheSongsAKeptPlaylistAlsoHolds`, `WatchWantsTests.testRemovingAnAlbumOfAnArtistLetsTheArtistWantGoButKeepsItsOtherAlbums`, `WatchWantsTests.testAWantTakenOffHereIsntPutBackByAPlanThatStillNamesIt`, `WatchWantsTests.testAPlanThatNoLongerNamesADroppedWantEndsTheGrace` | unit | pass |
| `WatchDownloads.deletePlaylist` | 835 | `WatchDownloadsTests.testRemovingAPlaylistTellsThePhoneUnlessThePhoneAsked`, `WatchDownloadsTests.testAPlaylistTakenOffHereIsntPutBackByAnOldPlan`, `WatchDownloadsTests.testRemovingAListForgetsItsCancelledSongs` | unit | pass |
| `WatchDownloads.dropped` | 853 | through `WatchDownloads.deletePlaylist`, `WatchDownloads.deleteEverything` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.persistDropped` | 863 | through `WatchDownloads.dropped`, `WatchDownloads.dropWant`, `WatchDownloads.deleteEverything` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.dropWant` | 877 | through `WatchDownloads.cancel`, `WatchDownloads.deleteBook`, `WatchDownloads.deleteAlbum` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.forgetWants` | 912 | `WatchWantsTests.testAGroupCancelledByHandForgetsItsWantButKeepsWhatArrived` | unit | pass |
| `WatchDownloads.forgetWants` | 924 | `WatchWantsTests.testAGroupCancelledByHandForgetsItsWantButKeepsWhatArrived` | unit | pass |
| `WatchDownloads.deleteWant` | 935 | `WatchSyncTypesTests.testEveryMessageRoundTrips`, `WatchWantsTests.testAWantTakenOffOnThePhoneLetsGoWithoutAWordBack`, `WatchWantsTests.testAWantsItemsKeptForSomethingElseStay` | unit | pass |
| `WatchDownloads.isDroppedWant` | 940 | through `WatchDownloads.checkWants` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.lookUp` | 945 | through `WatchDownloads.checkWants`, `WatchDownloads.download` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.checkWants` | 968 | through `WatchDownloads.mirror` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.wantStates` | 1006 | `WatchWantsTests.testAWantWithNoContentsIsLookedUpOnTheServer`, `WatchWantsTests.testAWantThatCantBeLookedUpAsksThePhoneToSendItAgain`, `WatchWantsTests.testOfflineTheServerIsNotAsked`, `WatchWantsTests.testWantStatesReportHowFarEachHasGot` | unit | pass |
| `WatchDownloads.deleteLooseSongs` | 1030 | `WatchDownloadsTests.testRemovingLooseSongsLeavesAlbums` | unit | pass |
| `WatchDownloads.deleteEverything` | 1039 | `WatchDownloadsTests.testRemovingEverythingLetsTheWantsAndPlaylistsGoOnBothSides` | unit | pass |
| `WatchDownloads.removeFolder` | 1061 | through `WatchDownloads.cancel`, `WatchDownloads.delete`, `WatchDownloads.withdraw` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.noteProgress` | 1084 | `WatchBookPlaceTests.testNotingAPlaceMarksItForTheServer`, `WatchBookPlaceTests.testUnderFiveMinutesLeftIsFinished`, `WatchBookPlaceTests.testStartingAFinishedBookAgainIsNotFinished`, `WatchBookPlaceTests.testASongPast98PercentIsHeard` (+15 more) | unit | pass |
| `WatchDownloads.markSynced` | 1106 | `WatchBookPlaceTests.testMarkSyncedOnlyCoversWhatTheServerHeard` | unit | pass |
| `WatchDownloads.unsentBookEvents` | 1116 | `WatchBookPlaceTests.testABookNotedButNeverQueuedGoesFromItsRecord`, `WatchBookPlaceTests.testTheBookPlayingNowIsLeftToThePlayer` | unit | pass |
| `WatchDownloads.applyServerState` | 1134 | `WatchBookPlaceTests.testASyncedBookTakesTheServersPlace`, `WatchBookPlaceTests.testListeningNotYetToldWinsOverAnOlderServer`, `WatchBookPlaceTests.testANewerPlayElsewhereWinsOverListeningNotYetTold`, `WatchBookPlaceTests.testAnEventStillQueuedKeepsTheWatchsPlace` (+5 more) | unit | pass |
| `WatchDownloads.probeOwnRoute` | 1206 | through `WatchDownloads.pump` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.ownBackoff` | 1232 | `WatchServerReachTests.testTheWaitBetweenTriesGrows` | unit | pass |
| `WatchDownloads.scheduleOwnRetryWake` | 1236 | through `WatchDownloads.failed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.pump` | 1262 | `WatchDownloadsTests.testAskedForThingsGoBeforeTheMirrors`, `WatchDownloadsTests.testAQuietPhoneInReachIsAskedAgainLessOftenEachTime`, `WatchDownloadsTests.testAPhoneAwayIsAskedAgainOnlyOnceItsPatienceRunsOut`, `WatchDownloadsTests.testWithThePathMonitorDownTheWatchNeverTakesItBack` (+6 more) | unit | pass |
| `WatchDownloads.phoneGaveUpOn` | 1310 | local to pump: testThePhoneGivingUpWithANetworkLetsTheWatchTry | unit | covered |
| `WatchDownloads.syncNow` | 1368 | `WatchDownloadsTests.testSyncNowAsksThePhoneAgainForEverythingAwaiting`, `WatchSyncTypesTests.testFileContentsRoundTrip` | unit | pass |
| `WatchDownloads.reaskPhone` | 1388 | `WatchDownloadsTests.testAPhoneAwayIsAskedAgainOnlyOnceItsPatienceRunsOut` | unit | pass |
| `WatchDownloads.handOffToPhone` | 1417 | `WatchTransferResilienceTests.testTheIndexIsWrittenAndReadBack` | unit | pass |
| `WatchDownloads.makeRoom` | 1432 | through `WatchDownloads.pump` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.notePhoneProgress` | 1467 | `WatchDownloadsTests.testPhoneProgressMovesTheBarAndStartsItsPatienceAgain`, `WatchOnWatchGroupsTests.testTheQueueShowsWhatMovesThenWhatWaitsInTheOrderItWillStart` | unit | pass |
| `WatchDownloads.phoneStillAtIt` | 1481 | `WatchTransferResilienceTests.testAPieceForSomethingAlreadyHereIsLetGo`, `WatchTransferResilienceTests.testWhatIsHeldOfASendIsToldWhileTheItemIsAwaited` | unit | pass |
| `WatchDownloads.phoneFailed` | 1510 | `WatchDownloadsTests.testThePhoneGivingUpWithNoNetworkSaysWhy`, `WatchDownloadsTests.testThePhoneGivingUpWithANetworkLetsTheWatchTry`, `WatchDownloadsTests.testAPhoneFailureForSomethingNotAskedIsIgnored` | unit | pass |
| `WatchDownloads.receivedFromPhone` | 1531 | `WatchDownloadsTests.testAFileFromThePhoneTakesTheAudioFilesPlace`, `WatchDownloadsTests.testASecondDeliveryLeavesTheFileThatIsThere`, `WatchDownloadsTests.testAFileFromThePhoneForNothingIsRemoved`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed` (+10 more) | unit | pass |
| `WatchDownloads.start` | 1565 | the watch's own transfer: WatchDownloadUITests (straight from the server) | UI | via screen |
| `WatchDownloads.cancelActiveTask` | 1615 | through `WatchDownloads.cancel`, `WatchDownloads.delete`, `WatchDownloads.withdraw` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.taskItem` | 1624 | through `WatchDownloads.cancelActiveTask` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.rejoin` | 1630 | runs once at launch against the background session; relaunch mid-download, MANUAL.md §1.5 | manual | manual |
| `WatchDownloads.handleBackgroundEvents` | 1656 | background session wake; MANUAL.md §7 | manual | manual |
| `WatchDownloads.releaseBackgroundWake` | 1661 | background session wake; MANUAL.md §7 | manual | manual |
| `WatchDownloads.landed` | 1683 | `WatchDownloadsTests.testWhatIsAlreadyComingTakesItsRoomFirst`, `WatchDownloadsTests.testAWholeFileIsBelieved`, `WatchDownloadsTests.testAFileWithinThreePercentIsWhole`, `WatchDownloadsTests.testAShortFileIsThrownAwayAndAskedForAgainThreeTimes` (+8 more) | unit | pass |
| `WatchDownloads.failed` | 1747 | `WatchDownloadsTests.testThePhoneGivingUpWithNoNetworkSaysWhy`, `WatchDownloadsTests.testAServerFailureIsTriedFiveTimes`, `WatchDownloadsTests.testAFailureWithNoNetworkInSightIsStillTriedAgain`, `WatchDownloadsTests.testAFailureHereGoesToThePhoneNext` (+6 more) | unit | pass |
| `WatchDownloads.resumeDataFile` | 1784 | `WatchServerReachTests.testWhatACutOffDownloadLeftIsKeptOnce` | unit | pass |
| `WatchDownloads.keepResumeData` | 1789 | `WatchServerReachTests.testWhatACutOffDownloadLeftIsKeptOnce` | unit | pass |
| `WatchDownloads.removeResumeData` | 1795 | through `WatchDownloads.landed`, `WatchDownloads.failed`, `WatchDownloads.keepResumeData` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.finishActive` | 1799 | through `WatchDownloads.landed`, `WatchDownloads.failed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.cacheArt` | 1809 | through `WatchDownloads.landed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.apply` | 1826 | `WatchDownloadsTests.testAPlaylistTakenOffHereIsntPutBackByAnOldPlan`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed`, `WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+22 more) | unit | pass |
| `WatchDownloads.mirror` | 1864 | `WatchSyncTypesTests.testRepliesRoundTrip`, `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchWantsTests.testAnItemHereForSomethingElseIsClaimedForTheWantToo`, `WatchWantsTests.testAFailedItemIsRetriedOnceAnHourNotOnEveryPass` (+3 more) | unit | pass |
| `WatchDownloads.mirrorSettled` | 1900 | `WatchDownloadsTests.testAPlaylistTakenOffHereIsntPutBackByAnOldPlan`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed`, `WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+16 more) | unit | pass |
| `WatchDownloads.syncPlaylist` | 1915 | through `WatchDownloads.mirror` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.receivedFromPhone` | 1973 | `WatchDownloadsTests.testAFileFromThePhoneTakesTheAudioFilesPlace`, `WatchDownloadsTests.testASecondDeliveryLeavesTheFileThatIsThere`, `WatchDownloadsTests.testAFileFromThePhoneForNothingIsRemoved`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed` (+10 more) | unit | pass |
| `WatchDownloads.receivedFromPhone` | 1986 | `WatchDownloadsTests.testAFileFromThePhoneTakesTheAudioFilesPlace`, `WatchDownloadsTests.testASecondDeliveryLeavesTheFileThatIsThere`, `WatchDownloadsTests.testAFileFromThePhoneForNothingIsRemoved`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed` (+10 more) | unit | pass |
| `WatchDownloads.keep` | 1995 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testRemovingAnAlbumLeavesTheSongsAKeptPlaylistAlsoHolds` (+26 more) | unit | pass |
| `WatchDownloads.inventory` | 2014 | `WatchDownloadsTests.testTheInventoryCountsEachByteOnce`, `WatchDownloadsTests.testTheInventoryIsCutToFitAMessage`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes` | unit | pass |
| `WatchDownloads.delete` | 2068 | `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testAPlaylistThePhoneSwitchedOffIsNotToldBack`, `WatchDownloadsTests.testADeleteFromThePhoneGoesByGroup`, `WatchTestModeTests.testTokensStayOutOfTheKeychainInTestMode` (+1 more) | unit | pass |
| `WatchDownloads.download` | 2078 | `WatchSyncTypesTests.testEveryMessageRoundTrips`, `WatchWantsTests.testADownloadMessageLooksItUpAndKeepsIt`, `WatchWantsTests.testADownloadThatCantBeLookedUpIsLeft` | unit | pass |
| `WatchDownloads.keep` | 2087 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testRemovingAnAlbumLeavesTheSongsAKeptPlaylistAlsoHolds` (+26 more) | unit | pass |
| `WatchDownloads.testSetJustLaunched` | 2121 | `WatchDownloadsTests.testTheLaunchMomentNeverTakesBackFromThePhone` | unit | pass |
| `WatchDownloads.testSetNetwork` | 2125 | `WatchDownloadsTests.testAPhoneAwayPastItsPatienceHandsTheItemToTheWatch`, `WatchDownloadsTests.testTheLaunchMomentNeverTakesBackFromThePhone`, `WatchDownloadsTests.testThePathMonitorsWordAloneNeverTakesBackFromThePhone`, `WatchDownloadsTests.testThePhoneGivingUpWithANetworkLetsTheWatchTry` (+11 more) | unit | pass |
| `WatchDownloads.testUpdate` | 2134 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch` (+56 more) | unit | pass |
| `WatchDownloads.testLoseRecord` | 2142 | `WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain` | unit | pass |
| `WatchDownloads.testSetWantRetried` | 2150 | `WatchWantsTests.testAFailedItemIsRetriedOnceAnHourNotOnEveryPass`, `WatchWantsTests.testAnItemTurnedAwayForRoomIsLeftToThePump` | unit | pass |
| `WatchDownloads.testSetDroppedWant` | 2153 | `WatchWantsTests.testAWantTakenOffHereIsntPutBackByAPlanThatStillNamesIt` | unit | pass |
| `WatchDownloads.testReset` | 2164 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchPlayerTests.testPlayLeavesOutWhatIsntAudioAndShuffleKeepsTheChosenFirst` (+1 more) | unit | pass |
| `WatchDownloads.urlSession` | 2217 | background URLSession delegate: the watch's own transfers, exercised by WatchDownloadUITests on the simulator; real wakes MANUAL.md §7 | manual | manual |
| `WatchDownloads.urlSession` | 2245 | background URLSession delegate: the watch's own transfers, exercised by WatchDownloadUITests on the simulator; real wakes MANUAL.md §7 | manual | manual |
| `WatchDownloads.urlSession` | 2277 | background URLSession delegate: the watch's own transfers, exercised by WatchDownloadUITests on the simulator; real wakes MANUAL.md §7 | manual | manual |
| `WatchDownloads.urlSessionDidFinishEvents` | 2292 | background session wake; MANUAL.md §7 | manual | manual |

## Watch/WatchLink.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchSyncQueue.init` | 32 | the singleton, made at host launch | unit | covered |
| `WatchSyncQueue.persist` | 39 | through `WatchSyncQueue.add`, `WatchSyncQueue.flush`, `WatchSyncQueue.testReset` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchSyncQueue.add` | 45 | `WatchBookPlaceTests.testAnEventStillQueuedKeepsTheWatchsPlace`, `WatchSyncQueueTests.testAPositionReplacesTheOneWaitingButAPlayIsKept`, `WatchSyncQueueTests.testEventsAreMarkedWithWhoHeardThem`, `WatchSyncQueueTests.testTheQueueSurvivesARelaunch` (+10 more) | unit | pass |
| `WatchSyncQueue.hasPending` | 55 | `WatchSyncQueueTests.testAPositionReplacesTheOneWaitingButAPlayIsKept`, `WatchServerReachTests.testListeningIsReportedWhateverTheMonitorSays` | unit | pass |
| `WatchSyncQueue.stamped` | 62 | through `WatchSyncQueue.add` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchSyncQueue.flush` | 69 | `WatchSyncQueueTests.testNothingGoesWithNoPhoneAndNoNetwork`, `WatchSyncQueueTests.testAnEventRefusedForTheSignInIsKept`, `WatchSyncQueueTests.testAServerHiccupStopsTheRestForNow`, `WatchSyncQueueTests.testAnotherAccountsEventWaits` (+2 more) | unit | pass |
| `WatchSyncQueue.flushOnce` | 90 | through `WatchSyncQueue.flush` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchSyncQueue.testReset` | 135 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchPlayerTests.testPlayLeavesOutWhatIsntAudioAndShuffleKeepsTheChosenFirst` (+1 more) | unit | pass |
| `WatchSyncQueue.settle` | 144 | `WatchActionsTests.testOtherLinksAreIgnored`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch`, `WatchSyncQueueTests.testAnEventRefusedForTheSignInIsKept`, `WatchSyncQueueTests.testAServerHiccupStopsTheRestForNow` (+3 more) | unit | pass |
| `WatchLink.init` | 208 | the singleton, made at host launch | unit | covered |
| `WatchLink.start` | 212 | every launch; WatchConnectivity activation needs a pair (MANUAL.md §1) | UI | via screen |
| `WatchLink.wireClient` | 224 | `WatchServerReachTests.testTheClientIsWiredToThePhone` | unit | pass |
| `WatchLink.testResetRelay` | 247 | not reached by any test | none | — |
| `WatchLink.relayGet` | 257 | `WatchServerReachTests.testAListTheWatchCantReadIsReadThroughThePhone`, `WatchServerReachTests.testAnAnswerInPiecesIsPutTogether`, `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain`, `WatchServerReachTests.testLookingAgainIsOneShortTry` (+3 more) | unit | pass |
| `WatchLink.ask` | 283 | through `WatchLink.relayGet` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.finish` | 290 | local to send(events:) and sendLogsInline: WatchConnectivity's reply or timeout (unit tests answer through testEventReply) | manual | manual |
| `WatchLink.apply` | 308 | `WatchDownloadsTests.testAPlaylistTakenOffHereIsntPutBackByAnOldPlan`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed`, `WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+22 more) | unit | pass |
| `WatchLink.requestContext` | 316 | `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchSyncTypesTests.testEveryMessageRoundTrips` | unit | pass |
| `WatchLink.apply` | 326 | `WatchDownloadsTests.testAPlaylistTakenOffHereIsntPutBackByAnOldPlan`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed`, `WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+22 more) | unit | pass |
| `WatchLink.handle` | 349 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testOtherLinksAreIgnored`, `WatchLinkTests.testDeleteMessagesGoByGroup` (+6 more) | unit | pass |
| `WatchLink.take` | 381 | `WatchLinkTests.testWhatThePhoneIsPlayingIsKeptWithoutItsCover`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach`, `WatchLinkTests.testChoosingTheiPhoneSourceAsksForItsPlayback`, `WatchLinkTests.testTheRemotesGuessCarriesTheClockForward` (+2 more) | unit | pass |
| `WatchLink.requestPlayback` | 402 | `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach`, `WatchSyncTypesTests.testEveryMessageRoundTrips` | unit | pass |
| `WatchLink.endRemoteBusyIfUnanswered` | 435 | through `WatchLink.requestPlayback` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.remote` | 448 | `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach`, `WatchLinkTests.testTheRemotesGuessCarriesTheClockForward`, `WatchLinkTests.testEachRemoteCommandIsDrawnAtOnce` (+1 more) | unit | pass |
| `WatchLink.sendLogs` | 507 | through `WatchLink.handle` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendLogsInline` | 524 | through `WatchLink.sendLogs` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.finish` | 535 | local to send(events:) and sendLogsInline: WatchConnectivity's reply or timeout (unit tests answer through testEventReply) | manual | manual |
| `WatchLink.send` | 558 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchClientTests.testASongHeardOffTheWatchIsCountedAsAPlay`, `WatchClientTests.testAStreamedPlayIsAStoppedReportNotASecondPlay`, `WatchClientTests.testABookPositionOlderThanTheServersLastPlayIsDropped` (+3 more) | unit | pass |
| `WatchLink.publishInventory` | 578 | through `WatchLink.apply`, `WatchLink.handle`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.send` | 605 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchClientTests.testASongHeardOffTheWatchIsCountedAsAPlay`, `WatchClientTests.testAStreamedPlayIsAStoppedReportNotASecondPlay`, `WatchClientTests.testABookPositionOlderThanTheServersLastPlayIsDropped` (+3 more) | unit | pass |
| `WatchLink.finish` | 613 | local to send(events:) and sendLogsInline: WatchConnectivity's reply or timeout (unit tests answer through testEventReply) | manual | manual |
| `WatchLink.testSetPhone` | 644 | `WatchDownloadsTests.testWithAPhoneAppEverythingIsAskedOfThePhone`, `WatchDownloadsTests.testALongListGoesInMessagesOfTwoHundred`, `WatchDownloadsTests.testAskedForThingsGoBeforeTheMirrors`, `WatchDownloadsTests.testSignedOutNothingMoves` (+31 more) | unit | pass |
| `WatchLink.session` | 652 | `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.sessionCompanionAppInstalledDidChange` | 668 | WatchConnectivity; MANUAL.md §1 | manual | manual |
| `WatchLink.session` | 679 | `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.receive` | 749 | `WatchTransferResilienceTests.testAWholeFileWithTheRightChecksumIsKept`, `WatchTransferResilienceTests.testAWholeFileThatChangedOnTheWayIsRefused`, `WatchTransferResilienceTests.testAFileFromAPhoneThatSendsNoChecksumIsStillTaken`, `WatchTransferResilienceTests.testASpoiledPieceIsRefusedAloneAndTheSendCarriesOn` (+5 more) | unit | pass |
| `WatchLink.takePiece` | 810 | `WatchLinkTests.testPiecesJoinInOrderWhicheverOrderTheyArrive`, `WatchLinkTests.testAHalfWrittenPieceIsTrimmedAndWrittenAgain`, `WatchLinkTests.testAPieceWithoutItsPlaceIsRefused`, `WatchLinkTests.testASendLeftBehindGoesAfterAnHour` | unit | pass |
| `WatchLink.held` | 891 | through `WatchLink.takePiece`, `WatchLink.heldSend` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.heldSend` | 909 | `WatchTransferResilienceTests.testWhatIsHeldIsReadFromTheFolderAlone` | unit | pass |
| `WatchLink.removeIncoming` | 921 | `WatchLinkTests.testPiecesJoinInOrderWhicheverOrderTheyArrive` | unit | pass |
| `WatchLink.sessionReachabilityDidChange` | 928 | WatchConnectivity; MANUAL.md §2 | manual | manual |
| `WatchLink.session` | 943 | `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.session` | 947 | `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.session` | 952 | `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.session` | 957 | `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |

## Watch/WatchPlayer.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `Entry.init` | 33 | the singleton and each queue entry: every WatchPlayerTests test | unit | covered |
| `Entry.hash` | 35 | queue entries: WatchPlayerTests | unit | covered |
| `WatchPlayer.init` | 121 | the singleton and each queue entry: every WatchPlayerTests test | unit | covered |
| `WatchPlayer.play` | 137 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchActionsTests.testPlayingAnUnknownIdDoesNothing`, `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach` (+4 more) | unit | pass |
| `WatchPlayer.playLater` | 158 | `WatchPlayerTests.testPlayLaterAddsToAQueueThatIsUp` | unit | pass |
| `WatchPlayer.skip` | 165 | no screen offers it (queue list not built on the watch); unused | UI | via screen |
| `WatchPlayer.togglePlayPause` | 174 | `WatchLinkTests.testEachRemoteCommandIsDrawnAtOnce`, `WatchSyncTypesTests.testEveryMessageRoundTrips` | unit | pass |
| `WatchPlayer.pause` | 178 | `WatchLinkTests.testTheRemotesGuessCarriesTheClockForward`, `WatchPlayerTests.testPausingABookNotesItsPlaceAndQueuesItForTheServer`, `WatchPlayerTests.testAPauseBeforeTheSeekLandsWritesNothing`, `WatchPlayerTests.testAStreamedBookSaysSo` (+4 more) | unit | pass |
| `WatchPlayer.resume` | 187 | through `WatchPlayer.togglePlayPause` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.seek` | 207 | `WatchPlayerTests.testSeekStaysInsideTheItem`, `WatchPlayerTests.testChapterSkipsAndTheCurrentChapter` | unit | pass |
| `WatchPlayer.seek` | 214 | `WatchPlayerTests.testSeekStaysInsideTheItem`, `WatchPlayerTests.testChapterSkipsAndTheCurrentChapter` | unit | pass |
| `WatchPlayer.skipNext` | 216 | `WatchPlayerTests.testNextOnTheLastSongStops` | unit | pass |
| `WatchPlayer.skipPrevious` | 228 | `WatchPlayerTests.testPreviousPartWayInGoesToTheTop` | unit | pass |
| `WatchPlayer.skipChapter` | 239 | `WatchPlayerTests.testChapterSkipsAndTheCurrentChapter`, `WatchPlayerTests.testWithNoChaptersTheSkipsAreThirtyAndFifteen` | unit | pass |
| `WatchPlayer.stepSpeed` | 257 | `WatchPlayerTests.testTheSpeedStepsUpAndDown`, `WatchPlayerTests.testTheSpeedGoesRoundFromTheTop` | unit | pass |
| `WatchPlayer.stop` | 264 | `WatchPlayerTests.testStopClearsEverything`, `WatchServerReachTests.testAStreamThatWontOpenIsTriedAgainBeforeItFails` | unit | pass |
| `WatchPlayer.startCurrent` | 289 | through `WatchPlayer.play`, `WatchPlayer.resume`, `WatchPlayer.skipNext` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.resumePoint` | 385 | `WatchPlayerTests.testWhereABookOpens` | unit | pass |
| `WatchPlayer.install` | 397 | `WatchClientTests.testTheSameAccountAgainOnlyRefreshesTheToken`, `WatchLinkTests.testDeleteMessagesGoByGroup`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord`, `WatchLinkTests.testACancelOnThePhoneIsACancelHere` | unit | pass |
| `WatchPlayer.begin` | 418 | through `WatchPlayer.install` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.failedToOpen` | 426 | through `WatchPlayer.startCurrent` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.recoveryDelay` | 452 | `WatchServerReachTests.testAStreamIsOpenedAgainAFewTimes` | unit | pass |
| `WatchPlayer.canRecover` | 462 | `WatchServerReachTests.testOpeningAgainIsOnlyForWhatCouldPass` | unit | pass |
| `WatchPlayer.recoverStream` | 476 | through `WatchPlayer.failedToOpen` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.watchStall` | 497 | not reached by any test | none | — |
| `WatchPlayer.installItemObservers` | 511 | through `WatchPlayer.install` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.teardownItemObservers` | 544 | through `WatchPlayer.stop`, `WatchPlayer.startCurrent` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.timeControlChanged` | 560 | WatchPlaybackTests (play/pause) | UI | via screen |
| `WatchPlayer.tick` | 583 | `WatchPlayerTests.testTheClockNotesABooksPlaceAsItPlays`, `WatchPlayerTests.testTheClockIgnoresTicksBeforeTheSeekLands` | unit | pass |
| `WatchPlayer.itemEnded` | 610 | not waited for (30 s songs); MANUAL.md | UI | via screen |
| `WatchPlayer.closeCurrent` | 625 | through `WatchPlayer.play`, `WatchPlayer.skipNext`, `WatchPlayer.skipPrevious` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.checkpoint` | 639 | `WatchPlayerTests.testCheckpointNotesAPlayingBookOnTheWayToTheBackground` | unit | pass |
| `WatchPlayer.note` | 655 | `WatchPlayerTests.testTheMinuteNoteNearTheEndIsOnlyAPosition`, `WatchPlayerTests.testABookPausedInItsLastMinutesThenFinishedCountsOnce`, `WatchPlayerTests.testASongIsHeardPastNinetyPercentAndCountedOnce`, `WatchLogTests.testNotesGoToTheFileAndTheExportCarriesThem` (+1 more) | unit | pass |
| `WatchPlayer.reportLive` | 687 | through `WatchPlayer.pause`, `WatchPlayer.begin`, `WatchPlayer.tick` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.activateSession` | 700 | through `WatchPlayer.resume`, `WatchPlayer.startCurrent` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.observeInterruptions` | 711 | calls and Siri: MANUAL.md §4 | manual | manual |
| `WatchPlayer.wireRemoteCommands` | 735 | lock-screen and crown transport: MANUAL.md §4 | manual | manual |
| `WatchPlayer.refreshCommands` | 762 | through `WatchPlayer.updateNowPlaying` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.updateNowPlaying` | 772 | through `WatchPlayer.pause`, `WatchPlayer.resume`, `WatchPlayer.seek` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.updateNowPlayingRate` | 808 | Now Playing card: MANUAL.md §4 | manual | manual |
| `WatchPlayer.loadArtwork` | 819 | through `WatchPlayer.updateNowPlaying` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.clearNowPlaying` | 831 | through `WatchPlayer.stop` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.writeSnapshot` | 842 | `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft` | unit | pass |
| `WatchPlayer.worthRedrawing` | 879 | `WatchPlayerTests.testTheCardRedrawsOnlyWhenItChanges` | unit | pass |
| `WatchPlayer.testLoad` | 898 | `WatchActionsTests.testResumeCarriesOnAPausedBook`, `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchBookPlaceTests.testTheBookPlayingNowIsLeftToThePlayer`, `WatchPlayerTests.testTheSpeedStepsUpAndDown` (+20 more) | unit | pass |
| `WatchPlayer.testReset` | 923 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchPlayerTests.testPlayLeavesOutWhatIsntAudioAndShuffleKeepsTheChosenFirst` (+1 more) | unit | pass |

## Watch/WatchIntents.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchBookEntity.init` | 21 | `WatchIntentsTests.testABookEntityNamesTheBookAndItsAuthor`, `WatchIntentsTests.testACollectionEntitySaysWhatItIs` | unit | pass |
| `WatchBookQuery.entities` | 30 | `WatchIntentsTests.testBooksAreFoundOnTheWatchThenTheServer`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer` | unit | pass |
| `WatchBookQuery.entities` | 43 | `WatchIntentsTests.testBooksAreFoundOnTheWatchThenTheServer`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer` | unit | pass |
| `WatchBookQuery.suggestedEntities` | 58 | `WatchIntentsTests.testSuggestedBooksAreTheOnesInProgress`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer` | unit | pass |
| `WatchCollectionEntity.init` | 75 | `WatchIntentsTests.testABookEntityNamesTheBookAndItsAuthor`, `WatchIntentsTests.testACollectionEntitySaysWhatItIs` | unit | pass |
| `WatchCollectionQuery.entities` | 84 | `WatchIntentsTests.testBooksAreFoundOnTheWatchThenTheServer`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer` | unit | pass |
| `WatchCollectionQuery.entities` | 105 | `WatchIntentsTests.testBooksAreFoundOnTheWatchThenTheServer`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer` | unit | pass |
| `WatchCollectionQuery.suggestedEntities` | 127 | `WatchIntentsTests.testSuggestedBooksAreTheOnesInProgress`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer` | unit | pass |
| `ResumeAudiobookIntent.perform` | 144 | `WatchIntentsTests.testResumeAudiobookIntentWithNothingToResume`, `WatchIntentsTests.testPlayAudiobookIntentPlaysTheBook`, `WatchIntentsTests.testPlayMusicIntentPlaysTheCollection`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch` (+1 more) | unit | pass |
| `PlayAudiobookIntent.perform` | 161 | `WatchIntentsTests.testResumeAudiobookIntentWithNothingToResume`, `WatchIntentsTests.testPlayAudiobookIntentPlaysTheBook`, `WatchIntentsTests.testPlayMusicIntentPlaysTheCollection`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch` (+1 more) | unit | pass |
| `PlayMusicIntent.perform` | 178 | `WatchIntentsTests.testResumeAudiobookIntentWithNothingToResume`, `WatchIntentsTests.testPlayAudiobookIntentPlaysTheBook`, `WatchIntentsTests.testPlayMusicIntentPlaysTheCollection`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch` (+1 more) | unit | pass |
| `ShuffleMusicIntent.perform` | 190 | `WatchIntentsTests.testResumeAudiobookIntentWithNothingToResume`, `WatchIntentsTests.testPlayAudiobookIntentPlaysTheBook`, `WatchIntentsTests.testPlayMusicIntentPlaysTheCollection`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch` (+1 more) | unit | pass |

## Watch/WatchImages.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchImages.init` | 17 | WatchImagesTests | unit | covered |
| `WatchImages.url` | 22 | `WatchClientTests.testADirectStreamIsLetInByItsHeader`, `WatchClientTests.testATranscodeCarriesTheTokenInItsAddress`, `WatchClientTests.testADownloadIsAnAACEncodeWithTheTokenInAHeader`, `WatchClientTests.testADownloadTheWatchCanPlayIsTheServersOwnFile` (+8 more) | unit | pass |
| `WatchImages.cached` | 33 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `WatchImages.load` | 35 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `WatchImages.keptFile` | 69 | `WatchServerReachTests.testACoverIsKeptUnderItsAddress` | unit | pass |
| `WatchImages.read` | 74 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft` | unit | pass |
| `WatchImages.keep` | 78 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testRemovingAnAlbumLeavesTheSongsAKeptPlaylistAlsoHolds` (+26 more) | unit | pass |
| `WatchImages.trimKept` | 86 | `WatchServerReachTests.testTheOldestCoversGoFirst` | unit | pass |
| `WatchImages.forget` | 102 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `Color.init` | 141 | WatchShimsTests.testTheThemeColours | unit | covered |

## Watch/WatchLog.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchLog.rotated` | 39 | through `WatchLog.rotate`, `WatchLog.writeExport` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.note` | 44 | `WatchPlayerTests.testTheMinuteNoteNearTheEndIsOnlyAPosition`, `WatchPlayerTests.testABookPausedInItsLastMinutesThenFinishedCountsOnce`, `WatchPlayerTests.testASongIsHeardPastNinetyPercentAndCountedOnce`, `WatchLogTests.testNotesGoToTheFileAndTheExportCarriesThem` (+1 more) | unit | pass |
| `WatchLog.error` | 49 | `WatchDownloadsTests.testEnqueueAgainAddsAReasonAndQueuesAFailureAgain`, `WatchDownloadsTests.testThePhoneGivingUpWithNoNetworkSaysWhy`, `WatchDownloadsTests.testAServerFailureIsTriedFiveTimes`, `WatchDownloadsTests.testAFailureWithNoNetworkInSightIsStillTriedAgain` (+13 more) | unit | pass |
| `WatchLog.logger` | 54 | through `WatchLog.note`, `WatchLog.error` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.write` | 62 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchDownloadsTests.testAFileFromThePhoneTakesTheAudioFilesPlace`, `WatchLinkTests.testTheRemotesSpeedGoesRound`, `WatchLinkTests.testPiecesJoinInOrderWhicheverOrderTheyArrive` (+19 more) | unit | pass |
| `WatchLog.append` | 69 | `WatchLinkTests.testTheRemotesSpeedGoesRound`, `WatchServerReachTests.testAListTheWatchCantReadIsReadThroughThePhone`, `WatchServerReachTests.testAnAnswerInPiecesIsPutTogether`, `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain` (+5 more) | unit | pass |
| `WatchLog.rotate` | 87 | through `WatchLog.append` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.snapshotSystemLog` | 117 | through `WatchLog.backgrounded`, `WatchLog.export` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.beginSnapshot` | 143 | through `WatchLog.snapshotSystemLog` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.appendSnapshot` | 151 | through `WatchLog.snapshotSystemLog` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.launched` | 162 | `WatchLogTests.testALaunchAfterNoGoodbyeIsNotedAsACrash` | unit | pass |
| `WatchLog.backgrounded` | 177 | `WatchLogTests.testALaunchAfterNoGoodbyeIsNotedAsACrash` | unit | pass |
| `WatchLog.foregrounded` | 183 | `WatchLogTests.testALaunchAfterNoGoodbyeIsNotedAsACrash` | unit | pass |
| `WatchLog.export` | 191 | `WatchLogTests.testNotesGoToTheFileAndTheExportCarriesThem` | unit | pass |
| `WatchLog.writeExport` | 197 | through `WatchLog.export` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.fileStamp` | 215 | WatchLogTests | unit | covered |

## Watch/WatchTestMode.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchTestMode.prepare` | 33 | `WatchTestModeTests.testTheUnitHostRunsInTestMode` | unit | pass |
| `WatchTestMode.signIn` | 59 | `WatchHomeTests.testTheBookInProgressIsOfferedToContinue`, `WatchLibraryTests.testAudiobooksAndABooksPage`, `WatchPlaybackTests.testASongPlaysAndTheServerSeesIt`, `WatchPlaybackTests.testPausingABookKeepsItsPlaceOnTheServer` | UI | pass |

## Watch/Shims.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `Languages.name` | 16 | `WatchDownloadsTests.testTheRecordIsWrittenBesideItsFile`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed`, `WatchDownloadsTests.testAPlaylistIsAskedOfTheServerWhenThePhoneSentNone` (+9 more) | UI + unit | pass |
| `Array.sortedByTrack` | 23 | `WatchShimsTests.testTracksInSleeveOrder` | unit | pass |
| `Array.albumsInOrder` | 34 | `WatchShimsTests.testAlbumsOfSongsOnceEachInOrder` | unit | pass |

## Watch/Views/RootView.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchNavigator.showPlayer` | 50 | `WatchNavigatorTests.testThePlayerIsPushedOnceAndForgottenOnlyWhenPopped` | unit | pass |
| `WatchNavigator.playerLeft` | 58 | `WatchNavigatorTests.testThePlayerIsPushedOnceAndForgottenOnlyWhenPopped` | unit | pass |
| `WatchNavigator.popToRoot` | 62 | `WatchNavigatorTests.testThePlayerIsPushedOnceAndForgottenOnlyWhenPopped` | unit | pass |
| `LibraryHome.load` | 257 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `Door.init` | 316 | drawn on its screen in the UI tests | UI | via screen |
| `WatchDownloads.progress` | 444 | `WatchDownloadsTests.testProgressOfASet`, `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchSyncTypesTests.testEveryMessageRoundTrips` | unit | pass |
| `DownloadButton.act` | 493 | drawn on its screen in the UI tests | UI | via screen |
| `DownloadControl.keep` | 679 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testRemovingAnAlbumLeavesTheSongsAKeptPlaylistAlsoHolds` (+26 more) | unit | pass |
| `DownloadControl.cancel` | 684 | `WatchDownloadsTests.testCancelForgetsAQueuedItem`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch`, `WatchDownloadsTests.testCancellingWhatThePhoneIsFetchingTellsThePhone`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+6 more) | unit | pass |
| `DownloadControl.remove` | 688 | `WatchOnWatchGroupsTests.testRemoveByGroup` | unit | pass |

## Watch/Views/LibraryViews.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `BooksView.load` | 66 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `AlbumsView.load` | 333 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `Array.localArtists` | 390 | `WatchShimsTests.testArtistsOfSongsOnceEach` | unit | pass |
| `ArtistDetail.play` | 451 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchActionsTests.testPlayingAnUnknownIdDoesNothing`, `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach` (+4 more) | unit | pass |
| `SongsView.load` | 505 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `SearchView.search` | 693 | `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered` | unit | pass |

## Watch/Views/NowPlayingScreen.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `NowPlayingScreen.claimCrown` | 45 | drawn on its screen in the UI tests | UI | via screen |
| `NowPlayingScreen.content` | 66 | drawn on its screen in the UI tests | UI | via screen |
| `NowPlayingScreen.playing` | 87 | drawn on its screen in the UI tests | UI | via screen |
| `NowPlayingScreen.speedLabel` | 204 | `WatchPlayerTests.testWholeSpeedsReadAsWholeNumbers`, `WatchPlayerTests.testOnePointTwoFiveAndOnePointSevenFiveReadRight` | unit | pass |
| `NowPlayingScreen.subtitle` | 208 | `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchPlayerTests.testTheCardRedrawsOnlyWhenItChanges`, `WatchOnWatchGroupsTests.testGroupsAreWhatWasAskedForEachSongOnce` | unit | pass |
| `VolumePopup.show` | 285 | through `NowPlayingScreen.subtitle` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `CrownVolume.makeWKInterfaceObject` | 303 | drawn on its screen in the UI tests | UI | via screen |
| `CrownVolume.updateWKInterfaceObject` | 309 | drawn on its screen in the UI tests | UI | via screen |
| `CrownVolume.makeCoordinator` | 316 | drawn on its screen in the UI tests | UI | via screen |

## Watch/Views/OnWatchViews.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchDownloads.groups` | 25 | `WatchDownloadsTests.testTheInventoryCountsEachByteOnce`, `WatchOnWatchGroupsTests.testGroupsAreWhatWasAskedForEachSongOnce`, `WatchOnWatchGroupsTests.testRemoveCancelAndRetryByGroup`, `WatchOnWatchGroupsTests.testCancellingAPlaylistAskedForByHandWithNothingHereTakesItAway` (+2 more) | unit | pass |
| `WatchDownloads.remove` | 65 | `WatchOnWatchGroupsTests.testRemoveByGroup` | unit | pass |
| `WatchDownloads.cancel` | 74 | `WatchDownloadsTests.testCancelForgetsAQueuedItem`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch`, `WatchDownloadsTests.testCancellingWhatThePhoneIsFetchingTellsThePhone`, `WatchDownloadsTests.testASongOfAListCancelledByHandStaysOffUntilSyncNow` (+6 more) | unit | pass |
| `WatchDownloads.retry` | 84 | `WatchDownloadsTests.testRetryQueuesAFailureAgainFromNothing`, `WatchOnWatchGroupsTests.testRemoveCancelAndRetryByGroup` | unit | pass |
| `WatchDownloads.cancelAll` | 91 | `WatchOnWatchGroupsTests.testCancelAllStopsEverythingArriving` | unit | pass |
| `WatchDownloads.queue` | 99 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchPlayerTests.testNextOnTheLastSongStops`, `WatchPlayerTests.testPlayLaterAddsToAQueueThatIsUp` (+2 more) | unit | pass |
| `WatchDownloads.playlistName` | 116 | `WatchOnWatchGroupsTests.testGroupsAreWhatWasAskedForEachSongOnce` | unit | pass |
| `Shelves.p` | 132 | drawn on its screen in the UI tests | UI | via screen |
| `OnWatchView.failedNote` | 225 | drawn on its screen in the UI tests | UI | via screen |
| `OnWatchView.hereNote` | 230 | drawn on its screen in the UI tests | UI | via screen |
| `DownloadQueueView.cancelButton` | 351 | drawn on its screen in the UI tests | UI | via screen |
| `DownloadQueueView.waitingNote` | 357 | drawn on its screen in the UI tests | UI | via screen |
| `WatchSettingsView.serverStatus` | 456 | `WatchClientTests.testSettingsDoesNotSayConnectedWhileTheSignInIsRefused`, `WatchClientTests.testSettingsServerLine` | unit | pass |

## Watch/Views/PhoneRemoteViews.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchMode.init` | 45 | drawn on its screen in the UI tests | UI | via screen |
| `PhonePlayerScreen.content` | 222 | drawn on its screen in the UI tests | UI | via screen |
| `PhonePlayerScreen.playing` | 241 | drawn on its screen in the UI tests | UI | via screen |
| `PhonePlayerScreen.nextSpeed` | 357 | `WatchLinkTests.testTheRemotesSpeedGoesRound` | unit | pass |
| `PhonePlayerScreen.speedLabel` | 363 | `WatchPlayerTests.testWholeSpeedsReadAsWholeNumbers`, `WatchPlayerTests.testOnePointTwoFiveAndOnePointSevenFiveReadRight` | unit | pass |
| `PhonePlayerScreen.subtitle` | 367 | `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchPlayerTests.testTheCardRedrawsOnlyWhenItChanges`, `WatchOnWatchGroupsTests.testGroupsAreWhatWasAskedForEachSongOnce` | unit | pass |
| `CompanionCrownVolume.makeWKInterfaceObject` | 423 | drawn on its screen in the UI tests | UI | via screen |
| `CompanionCrownVolume.updateWKInterfaceObject` | 429 | drawn on its screen in the UI tests | UI | via screen |
| `CompanionCrownVolume.makeCoordinator` | 435 | drawn on its screen in the UI tests | UI | via screen |

## WatchWidgets/WatchWidgets.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `ListeningProvider.placeholder` | 23 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual | manual |
| `ListeningProvider.getSnapshot` | 30 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual | manual |
| `ListeningProvider.getTimeline` | 34 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual | manual |

## Shared/WatchSyncTypes.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchSync.pack` | 31 | `WatchLinkTests.testAContextFromThePhoneAsADictionaryDecodes`, `WatchServerReachTests.testAListTheWatchCantReadIsReadThroughThePhone`, `WatchServerReachTests.testAnAnswerInPiecesIsPutTogether`, `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain` (+13 more) | unit | pass |
| `WatchSync.unpack` | 36 | `WatchLinkTests.testAContextFromThePhoneAsADictionaryDecodes`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK`, `WatchServerReachTests.testTheNewWordsCrossTheWire`, `WatchSyncTypesTests.testUnpackIgnoresAnythingElse` (+4 more) | unit | pass |
| `WatchMirrorPlan.init` | 73 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `PhoneContext.init` | 96 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `WatchInventory.init` | 158 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `WatchPartial.holds` | 202 | `WatchSyncTypesTests.testTheTransferWordsRoundTrip` | unit | pass |
| `WatchContext.init` | 225 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `WatchProgressEvent.belongs` | 313 | `WatchSyncTypesTests.testEventsGoOnlyUnderTheirOwnAccount` | unit | pass |
| `WatchRelay.pack` | 398 | `WatchLinkTests.testAContextFromThePhoneAsADictionaryDecodes`, `WatchServerReachTests.testAListTheWatchCantReadIsReadThroughThePhone`, `WatchServerReachTests.testAnAnswerInPiecesIsPutTogether`, `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain` (+13 more) | unit | pass |
| `WatchRelay.unpack` | 399 | `WatchLinkTests.testAContextFromThePhoneAsADictionaryDecodes`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK`, `WatchServerReachTests.testTheNewWordsCrossTheWire`, `WatchSyncTypesTests.testUnpackIgnoresAnythingElse` (+4 more) | unit | pass |
| `WatchRelay.allows` | 404 | `WatchServerReachTests.testWhatThePhoneWillReadForAWatch` | unit | pass |
| `PhonePlaybackState.init` | 455 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `PhonePlaybackState.position` | 477 | `WatchWidgetSnapshotTests.testHowFarIn`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchLinkTests.testTheRemotesGuessCarriesTheClockForward`, `WatchLinkTests.testEachRemoteCommandIsDrawnAtOnce` (+9 more) | unit | pass |
| `WatchDownloadSource.originalExtension` | 524 | `WatchSyncTypesTests.testTheServersOwnFileWhenTheWatchCanPlayIt`, `WatchSyncTypesTests.testAnEncodeWhenTheWatchCantPlayItOrItIsMuchBigger` | unit | pass |
| `WatchDownloadSource.originalQuery` | 534 | `WatchSyncTypesTests.testTheOriginalsQuery` | unit | pass |
| `WatchFileTransfer.sha256` | 585 | `WatchSyncTypesTests.testAChecksumIsTheFilesSHA256`, `WatchTransferResilienceTests.testAWholeFileWithTheRightChecksumIsKept`, `WatchTransferResilienceTests.testAWholeFileThatChangedOnTheWayIsRefused`, `WatchTransferResilienceTests.testAFileFromAPhoneThatSendsNoChecksumIsStillTaken` (+9 more) | unit | pass |
| `VideoProgress.isFinished` | 672 | `WatchBookPlaceTests.testFinishedMeansUnderFiveMinutesLeft`, `WatchBookPlaceTests.testVideoProgressFinishedPast90Percent`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded` (+1 more) | unit | pass |
| `BookProgress.isFinished` | 689 | `WatchBookPlaceTests.testFinishedMeansUnderFiveMinutesLeft`, `WatchBookPlaceTests.testVideoProgressFinishedPast90Percent`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded` (+1 more) | unit | pass |
| `BookProgress.isFinished` | 693 | `WatchBookPlaceTests.testFinishedMeansUnderFiveMinutesLeft`, `WatchBookPlaceTests.testVideoProgressFinishedPast90Percent`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded` (+1 more) | unit | pass |
| `BookProgress.isStale` | 699 | `WatchBookPlaceTests.testStaleMeansStartedElsewhereSince` | unit | pass |
| `BookProgress.takesServer` | 707 | `WatchBookPlaceTests.testTakesServer` | unit | pass |
| `BookProgress.date` | 717 | `WatchBookPlaceTests.testTheServersDatesRead` | unit | pass |

## Shared/WatchWidgetSnapshot.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `ListeningSnapshot.read` | 33 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft` | unit | pass |
| `ListeningSnapshot.write` | 38 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchDownloadsTests.testAFileFromThePhoneTakesTheAudioFilesPlace`, `WatchLinkTests.testTheRemotesSpeedGoesRound`, `WatchLinkTests.testPiecesJoinInOrderWhicheverOrderTheyArrive` (+19 more) | unit | pass |

## Aquarium/Core/WatchLink.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchLink.backoff` | 182 | `WatchRelayResilienceTests.testTheWaitBetweenTriesDoublesUpToAnHour` | unit | pass |
| `WatchLink.isLong` | 216 | through `WatchLink.pumpFetches` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.init` | 226 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.start` | 252 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.handleFetchEvents` | 273 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.releaseFetchWake` | 282 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.resumeFetches` | 295 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.checkWatch` | 304 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sendContext` | 323 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.pushContext` | 332 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sendPlaylists` | 357 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sendBooks` | 389 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.handOver` | 406 | through `WatchLink.sendDownload`, `WatchLink.enqueueFetch`, `WatchLink.testStage` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.syncNow` | 430 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.buildContext` | 464 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.send` | 505 | through `WatchLink.sendDownload`, `WatchLink.fetchFailed`, `WatchLink.sendFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendLive` | 523 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.deleteFromWatch` | 530 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.deleteEverythingOnWatch` | 548 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.download` | 572 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.removeWant` | 597 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.forgetWant` | 604 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.persistWants` | 613 | through `WatchLink.reconcileWants`, `WatchLink.apply` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.reconcileWants` | 627 | through `WatchLink.apply` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendDownload` | 649 | through `WatchLink.reconcileWants` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.requestInventory` | 674 | `WatchPhoneWireTests.testWhatThePhoneSendsTheWatchCanRead` | unit | pass |
| `WatchLink.requestWatchLogs` | 690 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.reloadWatchLogs` | 695 | through `WatchLink.deleteWatchLog`, `WatchLink.take` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.deleteWatchLog` | 706 | `WatchPhoneLinkTests.testTheWatchsLogArrivesInPiecesAndIsKept` | unit | pass |
| `WatchLink.apply` | 713 | `WatchPhoneLinkTests.testTheWatchsContextBecomesWhatSettingsShows`, `WatchPhoneLinkTests.testAnOlderWatchsPlaylistsAreReadFromItsInventory`, `WatchPhoneLinkTests.testSomethingElseInTheContextIsIgnored`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt` (+3 more) | unit | pass |
| `WatchLink.keepsOnWatch` | 743 | `WatchPhoneLinkTests.testTheWatchsContextBecomesWhatSettingsShows` | unit | pass |
| `WatchLink.setKeepsOnWatch` | 750 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.playlistRemovedOnWatch` | 767 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.keepOnly` | 781 | through `WatchLink.apply` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.relay` | 809 | `WatchReadThroughPhoneTests.testAListIsReadAndHandedBackPacked`, `WatchReadThroughPhoneTests.testAnotherAccountIsRefusedWithoutAsking`, `WatchReadThroughPhoneTests.testOnlyLibraryPathsAreRead`, `WatchReadThroughPhoneTests.testAFailureIsSaidNotInvented` (+2 more) | unit | pass |
| `WatchLink.handle` | 844 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.take` | 866 | `WatchPhoneLinkTests.testTheWatchsLogArrivesInPiecesAndIsKept`, `WatchPhoneLinkTests.testANewerPlaceReplacesAnOlderOneAndALateOldOneIsDropped`, `WatchPhoneLinkTests.testTheSameEventTwiceIsTakenOnce`, `WatchPhoneLinkTests.testPlacesForDifferentAccountsAreKeptApart` (+2 more) | unit | pass |
| `WatchLink.relayFile` | 913 | through `WatchLink.testStage` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.resumeFile` | 919 | through `WatchLink.saveResumeData`, `WatchLink.takeResumeData` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.saveResumeData` | 925 | through `WatchLink.stopFetching` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.takeResumeData` | 930 | through `WatchLink.cancelFetch`, `WatchLink.startFetch`, `WatchLink.fetchFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.taskInfo` | 938 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.existingRelayFile` | 944 | through `WatchLink.enqueueFetch`, `WatchLink.cancelFetch`, `WatchLink.handOver` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.persistFetches` | 950 | through `WatchLink.enqueueFetch`, `WatchLink.cancelFetch`, `WatchLink.restartFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.enqueueFetch` | 955 | through `WatchLink.resumeIdleSends`, `WatchLink.pieceFailed`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.cancelFetch` | 1011 | `WatchRelayResilienceTests.testOnlyWhatTheWatchLacksIsSentWhenASendStartsAgain`, `WatchRelayResilienceTests.testAPartialOfAnotherSendIsNoReasonToLeaveAnythingOut`, `WatchRelayResilienceTests.testASendThatHasStoppedIsStartedAgainOnceTheWatchIsAwake`, `WatchRelayResilienceTests.testEachRestartDoublesTheWaitBeforeTheNext` | unit | pass |
| `WatchLink.stopFetching` | 1040 | through `WatchLink.cancelFetch`, `WatchLink.restartFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.restartFetch` | 1067 | through `WatchLink.enqueueFetch`, `WatchLink.watchForStall` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.watchForStall` | 1091 | through `WatchLink.startFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.describe` | 1120 | through `WatchLink.watchForStall` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.rejoinFetches` | 1132 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.lookUpEstimate` | 1184 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.tidyRelay` | 1199 | `WatchRelayResilienceTests.testARowNeverConfirmedIsLetGoAfterTwoDays` | unit | pass |
| `WatchLink.registerCatchUp` | 1236 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.scheduleCatchUp` | 1249 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.runCatchUp` | 1262 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.catchUp` | 1286 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.testResetRelay` | 1302 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.testEndRelay` | 1332 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.testStage` | 1340 | `WatchRelayResilienceTests.testASmallFileGoesWholeWithItsChecksum`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt`, `WatchRelayResilienceTests.testAskedAgainAfterItCrossedTheFileGoesAgainFromHere` (+18 more) | unit | pass |
| `WatchLink.testFinish` | 1354 | `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt`, `WatchRelayResilienceTests.testAskedAgainAfterItCrossedTheFileGoesAgainFromHere`, `WatchRelayResilienceTests.testARowNeverConfirmedIsLetGoAfterTwoDays` (+7 more) | unit | pass |
| `WatchLink.testHear` | 1365 | `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded`, `WatchRelayResilienceTests.testAskedAgainAfterItCrossedTheFileGoesAgainFromHere`, `WatchRelayResilienceTests.testAPieceTheWatchRefusedIsSentAgainAlone`, `WatchRelayResilienceTests.testARefusalForAnEarlierSendIsIgnored` (+6 more) | unit | pass |
| `WatchLink.testFailFetch` | 1368 | `WatchRelayResilienceTests.testAFetchThatFailsIsTriedAgainBeforeTheWatchIsTold`, `WatchRelayResilienceTests.testAFailureThatWontPassIsToldAtOnce`, `WatchRelayResilienceTests.testTheWatchAskingAgainEndsTheWaitUnlessItOnlyJustFailed` | unit | pass |
| `WatchLink.testUpdateRelay` | 1374 | `WatchRelayResilienceTests.testOnlyWhatTheWatchLacksIsSentWhenASendStartsAgain`, `WatchRelayResilienceTests.testAPartialOfAnotherSendIsNoReasonToLeaveAnythingOut`, `WatchRelayResilienceTests.testASendThatHasStoppedIsStartedAgainOnceTheWatchIsAwake`, `WatchRelayResilienceTests.testEachRestartDoublesTheWaitBeforeTheNext` (+1 more) | unit | pass |
| `WatchLink.testStagedFile` | 1376 | `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt`, `WatchRelayResilienceTests.testAPieceThatFailsGoesAgainByItself`, `WatchRelayResilienceTests.testAPieceThatKeepsFailingPutsTheSendDownForLater` (+4 more) | unit | pass |
| `WatchLink.updateRelay` | 1381 | through `WatchLink.enqueueFetch`, `WatchLink.testStage`, `WatchLink.testFailFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.persistRelay` | 1392 | through `WatchLink.cancelFetch`, `WatchLink.updateRelay`, `WatchLink.fetchFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.nameRelayItem` | 1397 | through `WatchLink.enqueueFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.cancelRelay` | 1417 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.cancelAllRelays` | 1428 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.debugSeedRelayRows` | 1443 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.clearFinishedRelayItems` | 1468 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.pumpFetches` | 1477 | through `WatchLink.enqueueFetch`, `WatchLink.cancelFetch`, `WatchLink.restartFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.scheduleRetryWake` | 1509 | through `WatchLink.pumpFetches`, `WatchLink.fetchFailed`, `WatchLink.resumeIdleSends` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.startFetch` | 1526 | through `WatchLink.pumpFetches` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.fetchRequest` | 1585 | through `WatchLink.startFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.estimatedBytes` | 1613 | through `WatchLink.startFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.reportProgress` | 1620 | through `WatchLink.watchTransfers` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.watchTransfers` | 1628 | through `WatchLink.handOver`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.taskItem` | 1646 | through `WatchLink.watchForStall` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.fetchFailed` | 1658 | `WatchPhoneWireTests.testWhatThePhoneSendsTheWatchCanRead` | unit | pass |
| `WatchLink.fetched` | 1699 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.forget` | 1737 | through `WatchLink.fetchFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.handOver` | 1752 | through `WatchLink.sendDownload`, `WatchLink.enqueueFetch`, `WatchLink.testStage` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendId` | 1856 | `WatchRelayResilienceTests.testTheSameFileIsTheSameSendEveryTime` | unit | pass |
| `WatchLink.transferMetadata` | 1863 | through `WatchLink.handOver`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.transfer` | 1882 | through `WatchLink.handOver`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.cancelTransfers` | 1889 | through `WatchLink.cancelFetch`, `WatchLink.restartSend`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.forgetPieceTries` | 1903 | through `WatchLink.cancelFetch`, `WatchLink.restartSend`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.watchCantTake` | 1909 | through `WatchLink.handOver`, `WatchLink.checkStuckSends` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.resumeIdleSends` | 1923 | `WatchRelayResilienceTests.testAPieceThatKeepsFailingPutsTheSendDownForLater` | unit | pass |
| `WatchLink.checkStuckSends` | 1948 | `WatchRelayResilienceTests.testOnlyWhatTheWatchLacksIsSentWhenASendStartsAgain`, `WatchRelayResilienceTests.testAPartialOfAnotherSendIsNoReasonToLeaveAnythingOut`, `WatchRelayResilienceTests.testASendThatHasStoppedIsStartedAgainOnceTheWatchIsAwake`, `WatchRelayResilienceTests.testEachRestartDoublesTheWaitBeforeTheNext` (+1 more) | unit | pass |
| `WatchLink.restartSend` | 1967 | through `WatchLink.checkStuckSends`, `WatchLink.pieceFailed`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.finishedTransfer` | 1988 | through `WatchLink.testFinish` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.pieceFailed` | 2035 | through `WatchLink.finishedTransfer` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.delivered` | 2082 | `WatchPhoneWireTests.testTheWatchsPayloadsDecodeOnThePhone`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck` | unit | pass |
| `WatchLink.arrivedBad` | 2098 | `WatchRelayResilienceTests.testAPieceTheWatchRefusedIsSentAgainAlone`, `WatchRelayResilienceTests.testARefusalForAnEarlierSendIsIgnored`, `WatchRelayResilienceTests.testAFileThatMeasuredShortOnTheWatchIsFetchedAgain` | unit | pass |
| `WatchLink.piecesFolder` | 2155 | through `WatchLink.handOver`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.removePieces` | 2161 | through `WatchLink.cancelFetch`, `WatchLink.restartSend`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.prepare` | 2172 | through `WatchLink.handOver` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.writePiece` | 2188 | through `WatchLink.pieceFailed`, `WatchLink.arrivedBad`, `WatchLink.prepare` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sentFractions` | 2214 | through `WatchLink.watchTransfers` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendFailed` | 2237 | through `WatchLink.handOver` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.take` | 2253 | `WatchPhoneLinkTests.testTheWatchsLogArrivesInPiecesAndIsKept`, `WatchPhoneLinkTests.testANewerPlaceReplacesAnOlderOneAndALateOldOneIsDropped`, `WatchPhoneLinkTests.testTheSameEventTwiceIsTakenOnce`, `WatchPhoneLinkTests.testPlacesForDifferentAccountsAreKeptApart` (+2 more) | unit | pass |
| `WatchLink.takeAndAnswer` | 2275 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.persistPending` | 2286 | through `WatchLink.take`, `WatchLink.settle` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.settle` | 2290 | through `WatchLink.take`, `WatchLink.forward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.forward` | 2302 | through `WatchLink.take`, `WatchLink.retryForward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.retryForward` | 2342 | through `WatchLink.forward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.deliver` | 2363 | through `WatchLink.forward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.session` | 2412 | WCSessionDelegate on the phone: needs a paired watch (MANUAL.md §1) | manual | manual |
| `WatchLink.sessionDidBecomeInactive` | 2454 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sessionDidDeactivate` | 2456 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sessionWatchStateDidChange` | 2461 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sessionReachabilityDidChange` | 2471 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.session` | 2478 | WCSessionDelegate on the phone: needs a paired watch (MANUAL.md §1) | manual | manual |
| `WatchLink.session` | 2494 | WCSessionDelegate on the phone: needs a paired watch (MANUAL.md §1) | manual | manual |
| `WatchLink.session` | 2498 | WCSessionDelegate on the phone: needs a paired watch (MANUAL.md §1) | manual | manual |
| `WatchLink.session` | 2533 | WCSessionDelegate on the phone: needs a paired watch (MANUAL.md §1) | manual | manual |
| `WatchLink.session` | 2538 | WCSessionDelegate on the phone: needs a paired watch (MANUAL.md §1) | manual | manual |
| `WatchLink.session` | 2549 | WCSessionDelegate on the phone: needs a paired watch (MANUAL.md §1) | manual | manual |
| `WatchLink.urlSession` | 2570 | the relay's background URLSession: MANUAL.md §1 | manual | manual |
| `WatchLink.urlSession` | 2594 | the relay's background URLSession: MANUAL.md §1 | manual | manual |
| `WatchLink.urlSession` | 2622 | the relay's background URLSession: MANUAL.md §1 | manual | manual |
| `WatchLink.urlSessionDidFinishEvents` | 2672 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchWant.status` | 2689 | `WatchPhoneLinkTests.testAWantsStatusReadsFromTheWatchsReport` | unit | pass |
| `RelayItem.isStuck` | 2742 | `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck` | unit | pass |

## Aquarium/Core/WatchRemote.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchRemote.init` | 46 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.start` | 48 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.watch` | 73 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.observeState` | 87 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.watchClock` | 112 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.clockMoved` | 128 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.changed` | 148 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.snapshot` | 161 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.state` | 206 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.send` | 232 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.differs` | 256 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.fetchArtwork` | 274 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.loadArtwork` | 288 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.artworkURL` | 303 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |
| `WatchRemote.handle` | 313 | the phone's player as the watch's remote: needs a paired watch with the app (MANUAL.md §7); the watch's side is unit-tested (WatchLinkTests remote) | manual | manual |

## Screens and widget views

| View | File | UI tests that open it | Status |
|---|---|---|---|
| `AquariumWatchApp` | Watch/WatchApp.swift:14 | not reached by any test | via its parent screen |
| `Artwork` | Watch/WatchImages.swift:109 | not reached by any test | via its parent screen |
| `RootView` | Watch/Views/RootView.swift:69 | drawn on its screen in the UI tests | via its parent screen |
| `LibraryHome` | Watch/Views/RootView.swift:86 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+35 more) | pass / skip |
| `NowPlayingRow` | Watch/Views/RootView.swift:267 | `WatchPlaybackTests.testTheHomeRowLeadsBackToThePlayer` | pass |
| `DownloadingRow` | Watch/Views/RootView.swift:291 | drawn on its screen in the UI tests | via its parent screen |
| `Door` | Watch/Views/RootView.swift:310 | drawn on its screen in the UI tests | via its parent screen |
| `BookRow` | Watch/Views/RootView.swift:340 | drawn on its screen in the UI tests | via its parent screen |
| `SongRow` | Watch/Views/RootView.swift:362 | drawn on its screen in the UI tests | via its parent screen |
| `CollectionRow` | Watch/Views/RootView.swift:392 | drawn on its screen in the UI tests | via its parent screen |
| `ProgressBar` | Watch/Views/RootView.swift:411 | drawn on its screen in the UI tests | via its parent screen |
| `DownloadButton` | Watch/Views/RootView.swift:465 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` | pass |
| `DownloadMark` | Watch/Views/RootView.swift:504 | drawn on its screen in the UI tests | via its parent screen |
| `DownloadControl` | Watch/Views/RootView.swift:544 | `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch`, `WatchDownloadUITests.testTheQueueOrOnWatchShowsWhatIsArriving` (+2 more) | pass |
| `PlayShuffleBar` | Watch/Views/RootView.swift:700 | `WatchLibraryTests.testAnAlbumsPageListsItsSongsInOrder`, `WatchLibraryTests.testAnArtistsPageListsTheirAlbums`, `WatchPlaybackTests.testPlayPauseNextAndPrevious` | pass |
| `StatusRow` | Watch/Views/RootView.swift:721 | `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch`, `WatchLibraryTests.testAGenresPage` | pass |
| `BooksView` | Watch/Views/LibraryViews.swift:10 | `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch`, `WatchLibraryTests.testAudiobooksAndABooksPage`, `WatchLibraryTests.testTheAudiobooksSortStepsThroughItsOrders` (+8 more) | pass |
| `BookDetail` | Watch/Views/LibraryViews.swift:86 | `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch`, `WatchLibraryTests.testAudiobooksAndABooksPage`, `WatchPlaybackTests.testABookOpensWhereItWasLeftAndItsButtonsMoveIt` (+6 more) | pass |
| `MusicMenu` | Watch/Views/LibraryViews.swift:184 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+13 more) | pass |
| `PlaylistsView` | Watch/Views/LibraryViews.swift:223 | `WatchLibraryTests.testAPlaylistsPage` | pass |
| `AlbumsView` | Watch/Views/LibraryViews.swift:278 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+9 more) | pass / skip |
| `ArtistsView` | Watch/Views/LibraryViews.swift:350 | `WatchLibraryTests.testAnArtistsPageListsTheirAlbums`, `WatchLibraryTests.testArtistsAreTheMusicLibrarysNotTheAudiobooksAuthors` | pass |
| `ArtistDetail` | Watch/Views/LibraryViews.swift:406 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+8 more) | pass / skip |
| `SongsView` | Watch/Views/LibraryViews.swift:459 | `WatchLibraryTests.testAnAlbumsPageListsItsSongsInOrder`, `WatchLibraryTests.testSongsList`, `WatchLibraryTests.testAPlaylistsPage` (+2 more) | pass |
| `SongSwipe` | Watch/Views/LibraryViews.swift:520 | drawn on its screen in the UI tests | via its parent screen |
| `GenresView` | Watch/Views/LibraryViews.swift:539 | `WatchLibraryTests.testAGenresPage` | pass |
| `CollectionDetail` | Watch/Views/LibraryViews.swift:564 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+7 more) | pass |
| `SearchView` | Watch/Views/LibraryViews.swift:637 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+18 more) | pass / skip |
| `NowPlayingScreen` | Watch/Views/NowPlayingScreen.swift:15 | `WatchPlaybackTests.testASongPlaysAndTheServerSeesIt`, `WatchPlaybackTests.testPlayPauseNextAndPrevious`, `WatchPlaybackTests.testTheHomeRowLeadsBackToThePlayer` (+8 more) | pass |
| `VolumePopup` | Watch/Views/NowPlayingScreen.swift:243 | drawn on its screen in the UI tests | via its parent screen |
| `CrownVolume` | Watch/Views/NowPlayingScreen.swift:300 | drawn on its screen in the UI tests | via its parent screen |
| `OnWatchView` | Watch/Views/OnWatchViews.swift:121 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` | pass |
| `GroupLink` | Watch/Views/OnWatchViews.swift:248 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch`, `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch` | pass |
| `GroupRow` | Watch/Views/OnWatchViews.swift:264 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner` | pass |
| `DownloadQueueView` | Watch/Views/OnWatchViews.swift:298 | drawn on its screen in the UI tests | via its parent screen |
| `QueueRow` | Watch/Views/OnWatchViews.swift:369 | drawn on its screen in the UI tests | via its parent screen |
| `StorageLine` | Watch/Views/OnWatchViews.swift:405 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchHomeTests.testSettingsShowsTheAccountTheServerAndThePhone` | pass |
| `WatchSettingsView` | Watch/Views/OnWatchViews.swift:447 | `WatchHomeTests.testSettingsShowsTheAccountTheServerAndThePhone`, `WatchHomeTests.testSettingsSignedOut`, `WatchHomeTests.testSyncNowRunsWithNothingToSync` | pass |
| `SourceSwitch` | Watch/Views/PhoneRemoteViews.swift:53 | `WatchHomeTests.testTheSwitchShowsThePhonesSideAndBack`, `WatchHomeTests.testTheChoiceOfSideIsRemembered` | pass |
| `PhoneNowPlayingRow` | Watch/Views/PhoneRemoteViews.swift:88 | drawn on its screen in the UI tests | via its parent screen |
| `PhoneArtwork` | Watch/Views/PhoneRemoteViews.swift:112 | drawn on its screen in the UI tests | via its parent screen |
| `PhoneIdleRow` | Watch/Views/PhoneRemoteViews.swift:140 | `WatchHomeTests.testTheSwitchShowsThePhonesSideAndBack` | pass |
| `PhonePlayerScreen` | Watch/Views/PhoneRemoteViews.swift:181 | drawn on its screen in the UI tests | via its parent screen |
| `PhoneVolumePopup` | Watch/Views/PhoneRemoteViews.swift:375 | drawn on its screen in the UI tests | via its parent screen |
| `CompanionCrownVolume` | Watch/Views/PhoneRemoteViews.swift:420 | drawn on its screen in the UI tests | via its parent screen |
| `AquariumWatchWidgets` | WatchWidgets/WatchWidgets.swift:11 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |
| `ListeningProvider` | WatchWidgets/WatchWidgets.swift:22 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |
| `ListeningWidget` | WatchWidgets/WatchWidgets.swift:39 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |
| `ListeningWidgetView` | WatchWidgets/WatchWidgets.swift:51 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |

## Totals

Functions listed: 525. Reached by a unit test: 406; by UI tests only: 25;
manual (real hardware or the system's UI): 90; reached by nothing: 4.
