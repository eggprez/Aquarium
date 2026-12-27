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
| `AquariumWatchApp.init` | 34 | runs at every host launch (unit and UI) | unit | covered |
| `WatchDelegate.handle` | 83 | WKRefreshBackgroundTask can't be made in a test; MANUAL.md §7 (background wakes) | manual | manual |
| `WatchDelegate.scheduleRefresh` | 127 | WKApplication.scheduleBackgroundRefresh has no observable result in a test; MANUAL.md §6, §7 | manual | manual |
| `WatchActions.handle` | 143 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testOtherLinksAreIgnored`, `WatchLinkTests.testDeleteMessagesGoByGroup` (+6 more) | unit | pass |
| `WatchActions.resumeBook` | 160 | `WatchActionsTests.testResumeCarriesOnAPausedBook`, `WatchActionsTests.testResumeTakesTheServersBookInProgress`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testResumeWithNoBookSaysThereIsNone` | unit | pass |
| `WatchActions.play` | 180 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchActionsTests.testPlayingAnUnknownIdDoesNothing`, `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach` (+4 more) | unit | pass |
| `WatchActions.songs` | 199 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `WatchActions.refreshBookPositions` | 229 | `WatchBookPlaceTests.testRefreshAsksForTheBooksOnTheWatchAndAppliesThem`, `WatchBookPlaceTests.testRefreshAsksNothingOfflineSignedOutOrWithNoBooks`, `WatchBookPlaceTests.testRefreshWithATimeoutReturnsWhatCameInTime`, `WatchBookPlaceTests.testRefreshKeepsAnEarlyPlace` | unit | pass |

## Watch/WatchClient.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `JellyfinClient.makeSession` | 129 | `WatchClientTests.testTheSessionsHaveNoCache` | unit | pass |
| `JellyfinClient.useTestProtocols` | 154 | `WatchClientTests.testAPositionInTheLastFiveMinutesOfAFinishedBookLeavesItFinished` | unit | pass |
| `JellyfinClient.testResetReach` | 163 | not reached by any test | none | — |
| `JellyfinClient.testExpireDirectDown` | 174 | `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain`, `WatchServerReachTests.testLookingAgainIsOneShortTry` | unit | pass |
| `JellyfinClient.load` | 181 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `JellyfinClient.isTransient` | 191 | through `JellyfinClient.retryDelay` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.wantsNewConnections` | 208 | `WatchServerReachTests.testWhenAnotherTryIsWorthIt` | unit | pass |
| `JellyfinClient.retryDelay` | 220 | `WatchServerReachTests.testWhenAnotherTryIsWorthIt` | unit | pass |
| `JellyfinClient.resetConnections` | 229 | through `JellyfinClient.loadWithRetries` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.answeredDirectly` | 238 | `WatchServerReachTests.testAPassingFailureIsTriedAgainOnNewConnections`, `WatchServerReachTests.testOutOfReachOnlyAfterEveryTry` | unit | pass |
| `JellyfinClient.loadWithRetries` | 244 | through `JellyfinClient.request`, `JellyfinClient.fetchData` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.init` | 271 | the singleton, made at host launch; its device id: WatchClientTests.testTheWatchIsItsOwnDeviceToTheServer | unit | covered |
| `JellyfinClient.install` | 284 | `WatchClientTests.testTheSameAccountAgainOnlyRefreshesTheToken`, `WatchLinkTests.testDeleteMessagesGoByGroup`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord`, `WatchLinkTests.testACancelOnThePhoneIsACancelHere` | unit | pass |
| `JellyfinClient.signOut` | 302 | `WatchBookPlaceTests.testRefreshAsksNothingOfflineSignedOutOrWithNoBooks`, `WatchClientTests.testSignOutForgetsAccountAndToken`, `WatchClientTests.testNothingIsAskedSignedOut`, `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce` (+1 more) | unit | pass |
| `JellyfinClient.keychainAccount` | 310 | through `JellyfinClient.install`, `JellyfinClient.signOut` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.pathId` | 321 | `WatchClientTests.testPathIdsAreEscapedOnlyWhenTheyNeedIt` | unit | pass |
| `JellyfinClient.encode` | 327 | `WatchWidgetSnapshotTests.testTheSnapshotRoundTrips`, `WatchClientTests.testQueriesEscapeThePlusSign`, `WatchDownloadsTests.testTheInventoryIsCutToFitAMessage`, `WatchSyncTypesTests.testFileContentsRoundTrip` (+11 more) | unit | pass |
| `JellyfinClient.authorizationHeader` | 333 | through `JellyfinClient.authHeaders`, `JellyfinClient.request` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.authHeaders` | 345 | through `JellyfinClient.fetchData`, `JellyfinClient.stream`, `JellyfinClient.downloadRequest` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.authorized` | 362 | `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce` | unit | pass |
| `JellyfinClient.request` | 383 | `WatchClientTests.testNothingIsAskedSignedOut`, `WatchSyncTypesTests.testFileContentsRoundTrip` | unit | pass |
| `JellyfinClient.noteSignInRefused` | 460 | through `JellyfinClient.request` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.get` | 467 | through `JellyfinClient.items`, `JellyfinClient.item`, `JellyfinClient.resumeAudio` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.decode` | 478 | `WatchWidgetSnapshotTests.testTheSnapshotRoundTrips`, `WatchDownloadRepairsTests.testARecordFromBeforeAccountsBelongsToWhoeverIsHere`, `WatchDownloadsTests.testTheRecordIsWrittenBesideItsFile`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads` (+13 more) | unit | pass |
| `JellyfinClient.checkOnline` | 485 | `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch` (+12 more) | unit | pass |
| `JellyfinClient.checkDirect` | 502 | `WatchServerReachTests.testNothingButAListGoesThroughThePhone` | unit | pass |
| `JellyfinClient.fetchData` | 514 | `WatchServerReachTests.testACoverIsFetchedAgainAfterOneBadMoment` | unit | pass |
| `JellyfinClient.items` | 542 | `WatchClientTests.testATransportFailureIsOfflineAndAnAnswerIsBackOnline`, `WatchClientTests.testA401IsAnExpiredSignInNotAnOutage`, `WatchClientTests.testSettingsDoesNotSayConnectedWhileTheSignInIsRefused`, `WatchClientTests.testOtherErrorsCarryTheirStatus` (+19 more) | unit | pass |
| `JellyfinClient.item` | 567 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchClientTests.testUnreadableAnswersSaySo`, `WatchClientTests.testOneItemWithEverythingAPageNeeds` (+2 more) | unit | pass |
| `JellyfinClient.items` | 573 | `WatchClientTests.testATransportFailureIsOfflineAndAnAnswerIsBackOnline`, `WatchClientTests.testA401IsAnExpiredSignInNotAnOutage`, `WatchClientTests.testSettingsDoesNotSayConnectedWhileTheSignInIsRefused`, `WatchClientTests.testOtherErrorsCarryTheirStatus` (+19 more) | unit | pass |
| `JellyfinClient.resumeAudio` | 585 | `WatchClientTests.testResumeAudioAsksForAudioInProgress` | unit | pass |
| `JellyfinClient.recentlyPlayedSongs` | 598 | `WatchClientTests.testRecentlyPlayedSongs` | unit | pass |
| `JellyfinClient.albums` | 604 | `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testListsThePagesRead`, `WatchNavigatorTests.testRoutesCompareByWhatTheyShow` | unit | pass |
| `JellyfinClient.albumTracks` | 608 | `WatchClientTests.testAlbumTracksComeInSleeveOrder`, `WatchDownloadsTests.testListsThePagesRead` | unit | pass |
| `JellyfinClient.albumArtists` | 616 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.albums` | 632 | `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testListsThePagesRead`, `WatchNavigatorTests.testRoutesCompareByWhatTheyShow` | unit | pass |
| `JellyfinClient.songs` | 638 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `JellyfinClient.genres` | 644 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.songs` | 657 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `JellyfinClient.songs` | 663 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchClientTests.testAlbumsArtistsGenresAndSongs`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testAWholeFileIsBelieved` (+6 more) | unit | pass |
| `JellyfinClient.randomSongs` | 669 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.playlists` | 673 | `WatchClientTests.testPlaylistsLeaveOutOnlyWhatPlainlyIsntMusic`, `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testRemovingAPlaylistTellsThePhoneUnlessThePhoneAsked` (+9 more) | UI + unit | not run / pass |
| `JellyfinClient.playlistItems` | 682 | `WatchClientTests.testPlaylistItemsInTheirOwnOrderWithTheWebFallback`, `WatchClientStubURLProtocolTests.testAPlaylistsSongsDecode` | unit | pass |
| `JellyfinClient.audiobooks` | 708 | `WatchClientTests.testAlbumsArtistsGenresAndSongs` | unit | pass |
| `JellyfinClient.search` | 722 | `WatchClientTests.testSearchAsksFourWaysAndKeepsWhatAnswered` | unit | pass |
| `JellyfinClient.query` | 723 | `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce`, `WatchClientTests.testItemsQueryCarriesEverythingAsked`, `WatchClientTests.testOneItemWithEverythingAPageNeeds`, `WatchClientTests.testItemsByIdGoFiftyAtATime` (+10 more) | unit | pass |
| `JellyfinClient.imageURL` | 744 | `WatchClientTests.testNothingIsAskedSignedOut`, `WatchClientTests.testImageAddressesFallBackFromItemToAlbum` | unit | pass |
| `JellyfinClient.ladder` | 759 | through `JellyfinClient.imageURL` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `JellyfinClient.stream` | 799 | `WatchClientTests.testADirectStreamIsLetInByItsHeader`, `WatchClientTests.testATranscodeCarriesTheTokenInItsAddress`, `WatchClientTests.testAStreamTheClientCantUseIsAnError` | unit | pass |
| `JellyfinClient.stopTranscode` | 842 | `WatchClientTests.testStoppingATranscodeNamesThisDeviceAndSession` | unit | pass |
| `JellyfinClient.downloadRequest` | 858 | `WatchClientTests.testNothingIsAskedSignedOut`, `WatchClientTests.testADownloadIsAnAACEncodeWithTheTokenInAHeader`, `WatchClientTests.testADownloadTheWatchCanPlayIsTheServersOwnFile` | unit | pass |
| `JellyfinClient.estimatedBytes` | 885 | `WatchClientTests.testTheSizeOfADownloadComesFromItsLength`, `WatchDownloadsTests.testPhoneProgressMovesTheBarAndStartsItsPatienceAgain`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord`, `WatchOnWatchGroupsTests.testTheQueueShowsWhatMovesThenWhatWaitsInTheOrderItWillStart` (+1 more) | unit | pass |
| `JellyfinClient.reportStopped` | 906 | `WatchClientTests.testAPositionIsAStoppedReport`, `WatchServerReachTests.testNothingButAListGoesThroughThePhone` | unit | pass |
| `JellyfinClient.reportPlaying` | 928 | `WatchClientTests.testBestEffortRequestsDontChangeTheState`, `WatchClientTests.testLiveReportsNameStartAndProgress` | unit | pass |
| `JellyfinClient.markPlayed` | 939 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchServerReachTests.testAPlayIsNotSentTwice` | unit | pass |
| `JellyfinClient.markUnplayed` | 945 | `WatchClientTests.testAPlayIsCountedWithItsDate` | unit | pass |
| `JellyfinClient.send` | 959 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchClientTests.testASongHeardOffTheWatchIsCountedAsAPlay`, `WatchClientTests.testAStreamedPlayIsAStoppedReportNotASecondPlay`, `WatchClientTests.testABookPositionOlderThanTheServersLastPlayIsDropped` (+3 more) | unit | pass |
| `AnyEncodable.init` | 987 | every POST body (WatchClientTests reports, PlaybackInfo) | unit | covered |
| `AnyEncodable.encode` | 988 | `WatchWidgetSnapshotTests.testTheSnapshotRoundTrips`, `WatchClientTests.testQueriesEscapeThePlusSign`, `WatchDownloadsTests.testTheInventoryIsCutToFitAMessage`, `WatchSyncTypesTests.testFileContentsRoundTrip` (+11 more) | unit | pass |
| `WatchKeychain.query` | 998 | `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce`, `WatchClientTests.testItemsQueryCarriesEverythingAsked`, `WatchClientTests.testOneItemWithEverythingAPageNeeds`, `WatchClientTests.testItemsByIdGoFiftyAtATime` (+10 more) | unit | pass |
| `WatchKeychain.store` | 1006 | `WatchTestModeTests.testTokensStayOutOfTheKeychainInTestMode` | unit | pass |
| `WatchKeychain.token` | 1018 | `WatchClientTests.testInstallSignsInAndKeepsTheTokenOutOfTheAccount`, `WatchClientTests.testTheSameAccountAgainOnlyRefreshesTheToken`, `WatchClientTests.testSignOutForgetsAccountAndToken`, `WatchClientTests.testTheTokenRidesInATranscodeAddressOnce` (+5 more) | unit | pass |
| `WatchKeychain.delete` | 1032 | `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testAPlaylistThePhoneSwitchedOffIsNotToldBack`, `WatchDownloadsTests.testADeleteFromThePhoneGoesByGroup` (+2 more) | unit | pass |

## Watch/WatchDownloads.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchRecord.init` | 104 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads` | unit | pass |
| `WatchRecord.init` | 129 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads` | unit | pass |
| `WatchDownloads.init` | 355 | the singleton, made at host launch (loads records, plan, wants) | unit | covered |
| `WatchDownloads.folder` | 431 | `WatchDownloadRepairsTests.testLandingClearsTheCountOfTries`, `WatchDownloadRepairsTests.testAFileLeftUnfiledIsTakenUpAtLaunch`, `WatchDownloadRepairsTests.testAFileLeftUnfiledForSomethingAlreadyHereIsSwept`, `WatchDownloadRepairsTests.testAFileLeftUnfiledForNothingKnownIsSwept` (+56 more) | unit | pass |
| `WatchDownloads.artFile` | 435 | `WatchImagesTests.testTheCoverBesideADownloadIsUsedFirst`, `WatchImagesTests.testAFileCoverLoadsAndIsCached`, `WatchImagesTests.testARecordWithACoverOnDiskSaysSo` | unit | pass |
| `WatchDownloads.loadRecords` | 439 | read once in init; a relaunch keeping state is WatchPlaybackTests.testPausingABookKeepsItsPlaceOnTheServer | manual | manual |
| `WatchDownloads.loadIndex` | 472 | `WatchTransferResilienceTests.testTheIndexIsWrittenAndReadBack` | unit | pass |
| `WatchDownloads.writeIndex` | 483 | through `WatchDownloads.changed`, `WatchDownloads.handOffToPhone` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.receivedFiles` | 523 | through `WatchDownloads.checkFolders` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.checkFolders` | 530 | `WatchDownloadRepairsTests.testAFileSetDownInThisRunIsLeftForTheLink`, `WatchTransferResilienceTests.testTheFoldersCorrectAnIndexThatIsBehind` | unit | pass |
| `WatchDownloads.checkAgainstFolders` | 583 | not reached by any test | none | — |
| `WatchDownloads.apply` | 592 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+59 more) | unit | pass |
| `WatchDownloads.adopt` | 638 | through `WatchDownloads.apply` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.loadWants` | 659 | read once in init (wants.json is checked written: WatchWantsTests.testTheWantsListSurvivesOnDisk) | manual | manual |
| `WatchDownloads.saveWants` | 666 | through `WatchDownloads.dropWant`, `WatchDownloads.checkWants`, `WatchDownloads.keep` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.loadPlaylists` | 672 | read once in init | manual | manual |
| `WatchDownloads.reindex` | 677 | through `WatchDownloads.apply`, `WatchDownloads.save`, `WatchDownloads.enqueue` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.save` | 682 | through `WatchDownloads.apply`, `WatchDownloads.retry`, `WatchDownloads.withdraw` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.savePlaylists` | 700 | through `WatchDownloads.delete`, `WatchDownloads.deletePlaylist`, `WatchDownloads.deleteEverything` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.persistTasks` | 705 | through `WatchDownloads.deleteEverything`, `WatchDownloads.rejoined`, `WatchDownloads.finishActive` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.changed` | 709 | through `WatchDownloads.apply`, `WatchDownloads.save`, `WatchDownloads.savePlaylists` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.record` | 729 | `WatchBookPlaceTests.testNotingAPlaceMarksItForTheServer`, `WatchBookPlaceTests.testUnderFiveMinutesLeftIsFinished`, `WatchBookPlaceTests.testStartingAFinishedBookAgainIsNotFinished`, `WatchBookPlaceTests.testASongPast98PercentIsHeard` (+111 more) | unit | pass |
| `WatchDownloads.isComplete` | 733 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason` | unit | pass |
| `WatchDownloads.isStarting` | 736 | through WatchDownloads.queue (WatchOnWatchGroupsTests) | unit | covered |
| `WatchDownloads.isQueuedOrRunning` | 738 | `WatchDownloadsTests.testEnqueueKeepsAudioOnceWithItsReason` | unit | pass |
| `WatchDownloads.mediaURL` | 743 | `WatchDownloadRepairsTests.testAFileLeftUnfiledIsTakenUpAtLaunch`, `WatchDownloadsTests.testAWholeFileIsBelieved`, `WatchDownloadsTests.testAMissingFileIsNoMediaURL` | unit | pass |
| `WatchDownloads.fraction` | 750 | `WatchWidgetSnapshotTests.testHowFarIn`, `WatchDownloadsTests.testPhoneProgressMovesTheBarAndStartsItsPatienceAgain`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord` | unit | pass |
| `WatchDownloads.albumTracks` | 777 | `WatchClientTests.testAlbumTracksComeInSleeveOrder`, `WatchDownloadsTests.testListsThePagesRead` | unit | pass |
| `WatchDownloads.playlistSongs` | 781 | WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch | unit | covered |
| `WatchDownloads.freeBytes` | 785 | `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes` | unit | pass |
| `WatchDownloads.enqueue` | 798 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch` (+143 more) | unit | pass |
| `WatchDownloads.writeMeta` | 869 | through `WatchDownloads.enqueue` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.retry` | 889 | `WatchDownloadRepairsTests.testItIsGivenUpAtTheLimit`, `WatchDownloadRepairsTests.testAFileThatKeepsNotPlayingIsGivenUpOn`, `WatchDownloadsTests.testRetryQueuesAFailureAgainFromNothing`, `WatchOnWatchGroupsTests.testRemoveCancelAndRetryByGroup` | unit | pass |
| `WatchDownloads.retryAllFailed` | 908 | `WatchDownloadsTests.testRetryQueuesAFailureAgainFromNothing` | unit | pass |
| `WatchDownloads.cancel` | 915 | `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo`, `WatchDownloadsTests.testCancelForgetsAQueuedItem`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch` (+8 more) | unit | pass |
| `WatchDownloads.persistDeclined` | 933 | through `WatchDownloads.cancel`, `WatchDownloads.delete`, `WatchDownloads.deletePlaylist` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.noteRemoved` | 939 | through `WatchDownloads.cancel`, `WatchDownloads.delete`, `WatchDownloads.deleteBook` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.persistRemovedBooks` | 947 | through `WatchDownloads.enqueue`, `WatchDownloads.noteRemoved` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.delete` | 953 | `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testAPlaylistThePhoneSwitchedOffIsNotToldBack`, `WatchDownloadsTests.testADeleteFromThePhoneGoesByGroup` (+2 more) | unit | pass |
| `WatchDownloads.withdraw` | 979 | through `WatchDownloads.deletePlaylist`, `WatchDownloads.syncPlaylist` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.deleteBook` | 993 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testAFileLeftUnfiledIsTakenUpAtLaunch`, `WatchDownloadRepairsTests.testAFileLeftUnfiledForSomethingAlreadyHereIsSwept` (+9 more) | unit | pass |
| `WatchDownloads.deleteAlbum` | 1000 | `WatchDownloadsTests.testRemovingAnAlbumLeavesTheSongsAKeptPlaylistAlsoHolds`, `WatchWantsTests.testRemovingAnAlbumOfAnArtistLetsTheArtistWantGoButKeepsItsOtherAlbums`, `WatchWantsTests.testAWantTakenOffHereIsntPutBackByAPlanThatStillNamesIt`, `WatchWantsTests.testAPlanThatNoLongerNamesADroppedWantEndsTheGrace` | unit | pass |
| `WatchDownloads.deletePlaylist` | 1026 | `WatchDownloadsTests.testRemovingAPlaylistTellsThePhoneUnlessThePhoneAsked`, `WatchDownloadsTests.testAPlaylistTakenOffHereIsntPutBackByAnOldPlan`, `WatchDownloadsTests.testRemovingAListForgetsItsCancelledSongs` | unit | pass |
| `WatchDownloads.dropped` | 1044 | through `WatchDownloads.deletePlaylist`, `WatchDownloads.deleteEverything` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.persistDropped` | 1054 | through `WatchDownloads.dropped`, `WatchDownloads.dropWant`, `WatchDownloads.deleteEverything` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.dropWant` | 1068 | through `WatchDownloads.cancel`, `WatchDownloads.delete`, `WatchDownloads.deleteAlbum` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.forgetWants` | 1103 | `WatchWantsTests.testAGroupCancelledByHandForgetsItsWantButKeepsWhatArrived` | unit | pass |
| `WatchDownloads.forgetWants` | 1115 | `WatchWantsTests.testAGroupCancelledByHandForgetsItsWantButKeepsWhatArrived` | unit | pass |
| `WatchDownloads.deleteWant` | 1126 | `WatchSyncTypesTests.testEveryMessageRoundTrips`, `WatchWantsTests.testAWantTakenOffOnThePhoneLetsGoWithoutAWordBack`, `WatchWantsTests.testAWantsItemsKeptForSomethingElseStay` | unit | pass |
| `WatchDownloads.isDroppedWant` | 1131 | through `WatchDownloads.checkWants` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.lookUp` | 1136 | through `WatchDownloads.checkWants`, `WatchDownloads.download` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.checkWants` | 1159 | through `WatchDownloads.mirror` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.wantStates` | 1198 | `WatchWantsTests.testAWantWithNoContentsIsLookedUpOnTheServer`, `WatchWantsTests.testAWantThatCantBeLookedUpAsksThePhoneToSendItAgain`, `WatchWantsTests.testOfflineTheServerIsNotAsked`, `WatchWantsTests.testWantStatesReportHowFarEachHasGot` | unit | pass |
| `WatchDownloads.deleteLooseSongs` | 1222 | `WatchDownloadsTests.testRemovingLooseSongsLeavesAlbums` | unit | pass |
| `WatchDownloads.deleteEverything` | 1231 | `WatchDownloadRepairsTests.testRemoveEverythingKeepsThePlansBooksOff`, `WatchDownloadRepairsTests.testRemoveEverythingLetsGoOfAWantNotLookedUpYet`, `WatchDownloadsTests.testRemovingEverythingLetsTheWantsAndPlaylistsGoOnBothSides` | unit | pass |
| `WatchDownloads.removeFolder` | 1258 | through `WatchDownloads.cancel`, `WatchDownloads.delete`, `WatchDownloads.withdraw` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.noteProgress` | 1281 | `WatchBookPlaceTests.testNotingAPlaceMarksItForTheServer`, `WatchBookPlaceTests.testUnderFiveMinutesLeftIsFinished`, `WatchBookPlaceTests.testStartingAFinishedBookAgainIsNotFinished`, `WatchBookPlaceTests.testASongPast98PercentIsHeard` (+16 more) | unit | pass |
| `WatchDownloads.markSynced` | 1303 | `WatchBookPlaceTests.testMarkSyncedOnlyCoversWhatTheServerHeard` | unit | pass |
| `WatchDownloads.unsentBookEvents` | 1313 | `WatchBookPlaceTests.testABookNotedButNeverQueuedGoesFromItsRecord`, `WatchBookPlaceTests.testTheBookPlayingNowIsLeftToThePlayer`, `WatchDownloadRepairsTests.testListeningTheServerHasntHeardStaysWithWhoHeardIt` | unit | pass |
| `WatchDownloads.applyServerState` | 1331 | `WatchBookPlaceTests.testASyncedBookTakesTheServersPlace`, `WatchBookPlaceTests.testListeningNotYetToldWinsOverAnOlderServer`, `WatchBookPlaceTests.testANewerPlayElsewhereWinsOverListeningNotYetTold`, `WatchBookPlaceTests.testAnEventStillQueuedKeepsTheWatchsPlace` (+5 more) | unit | pass |
| `WatchDownloads.probeOwnRoute` | 1403 | through `WatchDownloads.pump` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.autoRetryWait` | 1423 | `WatchDownloadRepairsTests.testTheWaitBeforeEachTryDoublesToFourHours` | unit | pass |
| `WatchDownloads.fail` | 1431 | `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch` (+8 more) | unit | pass |
| `WatchDownloads.retryPassingFailures` | 1446 | through `WatchDownloads.pump` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.isHeld` | 1488 | `WatchDownloadRepairsTests.testARecordFromBeforeAccountsBelongsToWhoeverIsHere` | unit | pass |
| `WatchDownloads.loadRefusedAccounts` | 1501 | through testReloadRefusedAccounts (WatchDownloadRepairsTests, section 12) | unit | covered |
| `WatchDownloads.notePermission` | 1512 | through WatchLink.apply (WatchDownloadRepairsTests, section 12) | unit | covered |
| `Listening.init` | 1546 | the singleton, made at host launch (loads records, plan, wants) | unit | covered |
| `Listening.init` | 1548 | the singleton, made at host launch (loads records, plan, wants) | unit | covered |
| `Listening.apply` | 1557 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+59 more) | unit | pass |
| `WatchDownloads.loadShelf` | 1571 | not reached by any test | none | — |
| `WatchDownloads.accountChanged` | 1588 | `WatchDownloadRepairsTests.testAnotherAccountDoesNotInheritWhereABookWasLeft`, `WatchDownloadRepairsTests.testWhatIsPlayingStopsAndIsNotedAsTheLastAccounts`, `WatchDownloadRepairsTests.testABookSentForTheLastAccountDoesNotCarryItsPlace`, `WatchDownloadRepairsTests.testListeningTheServerHasntHeardStaysWithWhoHeardIt` (+2 more) | unit | pass |
| `WatchDownloads.unplaced` | 1605 | not reached by any test | none | — |
| `WatchDownloads.wontPlay` | 1653 | `WatchDownloadRepairsTests.testAFileThatWontPlayIsRemovedAndFetchedAgain`, `WatchDownloadRepairsTests.testAFileThatKeepsNotPlayingIsGivenUpOn`, `WatchDownloadRepairsTests.testWontPlayIsOnlyForWhatIsHere` | unit | pass |
| `WatchDownloads.retryParkedJoins` | 1687 | through `WatchDownloads.pump` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.ownBackoff` | 1731 | `WatchServerReachTests.testTheWaitBetweenTriesGrows` | unit | pass |
| `WatchDownloads.scheduleOwnRetryWake` | 1735 | through `WatchDownloads.failed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.pump` | 1761 | `WatchDownloadRepairsTests.testAFailureWithNoTimeOnItIsTriedAgain`, `WatchDownloadRepairsTests.testAPlanBookThatFailedIsQueuedAgainAfterItsWait`, `WatchDownloadRepairsTests.testItIsGivenUpAtTheLimit`, `WatchDownloadRepairsTests.testWhatTheServerSaysIsGoneIsNotTriedAgain` (+16 more) | unit | pass |
| `WatchDownloads.phoneGaveUpOn` | 1817 | local to pump: testThePhoneGivingUpWithANetworkLetsTheWatchTry | unit | covered |
| `WatchDownloads.syncNow` | 1883 | `WatchDownloadRepairsTests.testSyncNowTriesFailuresAgainAtOnce`, `WatchDownloadsTests.testSyncNowAsksThePhoneAgainForEverythingAwaiting`, `WatchSyncTypesTests.testFileContentsRoundTrip` | unit | pass |
| `WatchDownloads.reaskPhone` | 1907 | `WatchDownloadsTests.testAPhoneAwayIsAskedAgainOnlyOnceItsPatienceRunsOut` | unit | pass |
| `WatchDownloads.handOffToPhone` | 1936 | `WatchTransferResilienceTests.testTheIndexIsWrittenAndReadBack` | unit | pass |
| `WatchDownloads.makeRoom` | 1951 | through `WatchDownloads.pump` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.notePhoneProgress` | 1986 | `WatchDownloadsTests.testPhoneProgressMovesTheBarAndStartsItsPatienceAgain`, `WatchOnWatchGroupsTests.testTheQueueShowsWhatMovesThenWhatWaitsInTheOrderItWillStart` | unit | pass |
| `WatchDownloads.phoneStillAtIt` | 2000 | `WatchDownloadRepairsTests.testThePumpJoinsWhatWasParkedAndTheFileLands`, `WatchTransferResilienceTests.testAPieceForSomethingAlreadyHereIsLetGo`, `WatchTransferResilienceTests.testWhatIsHeldOfASendIsToldWhileTheItemIsAwaited` | unit | pass |
| `WatchDownloads.phoneFailed` | 2029 | `WatchDownloadRepairsTests.testARefusedAccountsDownloadIsNotFetchedByTheWatchInstead`, `WatchDownloadRepairsTests.testAPlanBookThatFailedIsQueuedAgainAfterItsWait`, `WatchDownloadRepairsTests.testItIsGivenUpAtTheLimit`, `WatchDownloadRepairsTests.testSyncNowTriesFailuresAgainAtOnce` (+4 more) | unit | pass |
| `WatchDownloads.receivedFromPhone` | 2061 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+22 more) | unit | pass |
| `WatchDownloads.start` | 2096 | the watch's own transfer: WatchDownloadUITests (straight from the server) | UI | via screen |
| `WatchDownloads.cancelActiveTask` | 2151 | through `WatchDownloads.cancel`, `WatchDownloads.delete`, `WatchDownloads.withdraw` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.cancelTasks` | 2162 | through `WatchDownloads.cancelActiveTask`, `WatchDownloads.finishActive` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.taskItem` | 2170 | WatchDownloadUITests | UI | via screen |
| `WatchDownloads.rejoin` | 2176 | runs once at launch against the background session; relaunch mid-download, MANUAL.md §1.5 | manual | manual |
| `WatchDownloads.launchToSettle` | 2192 | through `WatchDownloads.receivedFromPhone`, `WatchDownloads.landed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.rejoined` | 2198 | through `WatchDownloads.testRelaunch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.handleBackgroundEvents` | 2230 | `WatchDownloadRepairsTests.testEveryBackgroundWakeIsAnswered` | unit | pass |
| `WatchDownloads.releaseBackgroundWake` | 2235 | background session wake; MANUAL.md §7 | manual | manual |
| `WatchDownloads.landed` | 2262 | `WatchDownloadRepairsTests.testLandingClearsTheCountOfTries`, `WatchDownloadRepairsTests.testAFileLeftUnfiledForSomethingAlreadyHereIsSwept`, `WatchDownloadRepairsTests.testAnIndexBehindTheFoldersDoesNotFetchWhatHasLanded`, `WatchDownloadRepairsTests.testARecordFromBeforeAccountsBelongsToWhoeverIsHere` (+16 more) | unit | pass |
| `WatchDownloads.sameLength` | 2341 | `WatchDownloadRepairsTests.testSameLengthIsToTheSecondOrHalfAPercent` | unit | pass |
| `WatchDownloads.ownFailure` | 2364 | `WatchDownloadRepairsTests.testAFailedWriteIsNotTheNetwork` | unit | pass |
| `WatchDownloads.failed` | 2386 | `WatchDownloadRepairsTests.testWhatTheServerSaysIsGoneIsNotTriedAgain`, `WatchDownloadRepairsTests.testALateEndOfAnOldTaskLeavesTheNewOneAlone`, `WatchDownloadRepairsTests.testTheEndOfTheRunningTaskFreesTheSlot`, `WatchDownloadRepairsTests.testAFileTheWatchCouldntKeepWaitsForRoomAndSaysSo` (+11 more) | unit | pass |
| `WatchDownloads.resumeDataFile` | 2444 | `WatchServerReachTests.testWhatACutOffDownloadLeftIsKeptOnce` | unit | pass |
| `WatchDownloads.keepResumeData` | 2449 | `WatchServerReachTests.testWhatACutOffDownloadLeftIsKeptOnce` | unit | pass |
| `WatchDownloads.removeResumeData` | 2455 | through `WatchDownloads.landed`, `WatchDownloads.failed`, `WatchDownloads.keepResumeData` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.finishActive` | 2468 | through `WatchDownloads.landed`, `WatchDownloads.failed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.cacheArt` | 2488 | through `WatchDownloads.landed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.apply` | 2505 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+59 more) | unit | pass |
| `WatchDownloads.mirror` | 2543 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo`, `WatchDownloadRepairsTests.testRemoveEverythingKeepsThePlansBooksOff` (+7 more) | unit | pass |
| `WatchDownloads.mirrorSettled` | 2581 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+29 more) | unit | pass |
| `WatchDownloads.syncPlaylist` | 2596 | through `WatchDownloads.mirror` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchDownloads.receivedFromPhone` | 2659 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+22 more) | unit | pass |
| `WatchDownloads.receivedFromPhone` | 2672 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+22 more) | unit | pass |
| `WatchDownloads.keep` | 2681 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testAWantDoesNotFetchAgainWhatFailedForGood` (+28 more) | unit | pass |
| `WatchDownloads.inventory` | 2700 | `WatchDownloadsTests.testTheInventoryCountsEachByteOnce`, `WatchDownloadsTests.testTheInventoryIsCutToFitAMessage`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes` | unit | pass |
| `WatchDownloads.delete` | 2754 | `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadsTests.testDeleteRemovesTheFileAndItsPlaceInPlaylists`, `WatchDownloadsTests.testAPlaylistThePhoneSwitchedOffIsNotToldBack`, `WatchDownloadsTests.testADeleteFromThePhoneGoesByGroup` (+2 more) | unit | pass |
| `WatchDownloads.download` | 2764 | `WatchSyncTypesTests.testEveryMessageRoundTrips`, `WatchWantsTests.testADownloadMessageLooksItUpAndKeepsIt`, `WatchWantsTests.testADownloadThatCantBeLookedUpIsLeft` | unit | pass |
| `WatchDownloads.keep` | 2773 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testAWantDoesNotFetchAgainWhatFailedForGood` (+28 more) | unit | pass |
| `WatchDownloads.testSetJustLaunched` | 2807 | `WatchDownloadsTests.testTheLaunchMomentNeverTakesBackFromThePhone` | unit | pass |
| `WatchDownloads.testSetNetwork` | 2811 | `WatchDownloadRepairsTests.testARefusedAccountsDownloadIsNotFetchedByTheWatchInstead`, `WatchDownloadRepairsTests.testLaunchPlacesTheSessionsTasks`, `WatchDownloadRepairsTests.testAFileBeingMeasuredAtLaunchIsNotFetchedAgain`, `WatchDownloadRepairsTests.testListeningTheServerHasntHeardStaysWithWhoHeardIt` (+26 more) | unit | pass |
| `WatchDownloads.testUpdate` | 2820 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testResumeOfflineTakesTheWatchsBook`, `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch` (+75 more) | unit | pass |
| `WatchDownloads.testLoseRecord` | 2828 | `WatchDownloadRepairsTests.testAFileArrivingBeforeLaunchHasSettledIsKept`, `WatchDownloadsTests.testSongsOfAListWithNoRecordAreQueuedAgain` | unit | pass |
| `WatchDownloads.testSetWantRetried` | 2836 | `WatchWantsTests.testAFailedItemIsRetriedOnceAnHourNotOnEveryPass`, `WatchWantsTests.testAnItemTurnedAwayForRoomIsLeftToThePump` | unit | pass |
| `WatchDownloads.testSetDroppedWant` | 2839 | `WatchWantsTests.testAWantTakenOffHereIsntPutBackByAPlanThatStillNamesIt` | unit | pass |
| `WatchDownloads.testRelaunch` | 2851 | `WatchDownloadRepairsTests.testAFileLeftUnfiledIsTakenUpAtLaunch`, `WatchDownloadRepairsTests.testAFileLeftUnfiledForSomethingAlreadyHereIsSwept`, `WatchDownloadRepairsTests.testAFileLeftUnfiledForNothingKnownIsSwept`, `WatchDownloadRepairsTests.testAnIndexBehindTheFoldersDoesNotFetchWhatHasLanded` (+4 more) | unit | pass |
| `WatchDownloads.testUnsettleLaunch` | 2862 | `WatchDownloadRepairsTests.testAnIndexBehindTheFoldersDoesNotFetchWhatHasLanded`, `WatchDownloadRepairsTests.testAFileArrivingBeforeLaunchHasSettledIsKept`, `WatchDownloadRepairsTests.testTheMirrorWaitsForLaunchToo` | unit | pass |
| `WatchDownloads.testSetLanding` | 2865 | `WatchDownloadRepairsTests.testAFileBeingMeasuredAtLaunchIsNotFetchedAgain` | unit | pass |
| `WatchDownloads.testMapTask` | 2869 | `WatchDownloadRepairsTests.testLaunchPlacesTheSessionsTasks`, `WatchDownloadRepairsTests.testAFileBeingMeasuredAtLaunchIsNotFetchedAgain`, `WatchDownloadRepairsTests.testALateEndOfAnOldTaskLeavesTheNewOneAlone`, `WatchDownloadRepairsTests.testTheEndOfTheRunningTaskFreesTheSlot` (+2 more) | unit | pass |
| `WatchDownloads.testFinishEvents` | 2886 | `WatchDownloadRepairsTests.testEveryBackgroundWakeIsAnswered` | unit | pass |
| `WatchDownloads.testAllowParkedJoin` | 2889 | `WatchDownloadRepairsTests.testThePumpJoinsWhatWasParkedAndTheFileLands` | unit | pass |
| `WatchDownloads.testReloadRefusedAccounts` | 2896 | `WatchDownloadRepairsTests.testTheRefusalIsKeptForTheNextLaunchAndIsOneAccountsOwn` | unit | pass |
| `WatchDownloads.testReset` | 2901 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchPlayerTests.testPlayLeavesOutWhatIsntAudioAndShuffleKeepsTheChosenFirst` (+1 more) | unit | pass |
| `WatchDownloads.urlSession` | 2964 | background URLSession delegate: the watch's own transfers, exercised by WatchDownloadUITests on the simulator; real wakes MANUAL.md §7 | manual | manual |
| `WatchDownloads.urlSession` | 2992 | background URLSession delegate: the watch's own transfers, exercised by WatchDownloadUITests on the simulator; real wakes MANUAL.md §7 | manual | manual |
| `WatchDownloads.urlSession` | 3028 | background URLSession delegate: the watch's own transfers, exercised by WatchDownloadUITests on the simulator; real wakes MANUAL.md §7 | manual | manual |
| `WatchDownloads.urlSessionDidFinishEvents` | 3045 | background session wake; MANUAL.md §7 | manual | manual |

## Watch/WatchLink.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchSyncQueue.init` | 32 | the singleton, made at host launch | unit | covered |
| `WatchSyncQueue.persist` | 39 | through `WatchSyncQueue.add`, `WatchSyncQueue.flush`, `WatchSyncQueue.testReset` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchSyncQueue.add` | 45 | `WatchBookPlaceTests.testAnEventStillQueuedKeepsTheWatchsPlace`, `WatchSyncQueueTests.testAPositionReplacesTheOneWaitingButAPlayIsKept`, `WatchSyncQueueTests.testEventsAreMarkedWithWhoHeardThem`, `WatchSyncQueueTests.testTheQueueSurvivesARelaunch` (+10 more) | unit | pass |
| `WatchSyncQueue.hasPending` | 58 | `WatchDownloadRepairsTests.testListeningTheServerHasntHeardStaysWithWhoHeardIt`, `WatchSyncQueueTests.testAPositionReplacesTheOneWaitingButAPlayIsKept`, `WatchServerReachTests.testListeningIsReportedWhateverTheMonitorSays` | unit | pass |
| `WatchSyncQueue.stamped` | 70 | through `WatchSyncQueue.add` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchSyncQueue.flush` | 77 | `WatchDownloadRepairsTests.testListeningTheServerHasntHeardStaysWithWhoHeardIt`, `WatchSyncQueueTests.testNothingGoesWithNoPhoneAndNoNetwork`, `WatchSyncQueueTests.testAnEventRefusedForTheSignInIsKept`, `WatchSyncQueueTests.testAServerHiccupStopsTheRestForNow` (+3 more) | unit | pass |
| `WatchSyncQueue.flushOnce` | 99 | through `WatchSyncQueue.flush` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchSyncQueue.testReset` | 144 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchPlayerTests.testPlayLeavesOutWhatIsntAudioAndShuffleKeepsTheChosenFirst` (+1 more) | unit | pass |
| `WatchSyncQueue.settle` | 153 | `WatchActionsTests.testOtherLinksAreIgnored`, `WatchDownloadRepairsTests.testListeningTheServerHasntHeardStaysWithWhoHeardIt`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch`, `WatchSyncQueueTests.testAnEventRefusedForTheSignInIsKept` (+4 more) | unit | pass |
| `WatchLink.init` | 219 | the singleton, made at host launch | unit | covered |
| `WatchLink.start` | 223 | every launch; WatchConnectivity activation needs a pair (MANUAL.md §1) | UI | via screen |
| `WatchLink.wireClient` | 235 | `WatchServerReachTests.testTheClientIsWiredToThePhone` | unit | pass |
| `WatchLink.testLaterThanAnyContext` | 260 | `WatchDownloadRepairsTests.testAFileBeingMeasuredAtLaunchIsNotFetchedAgain`, `WatchDownloadRepairsTests.testAnotherAccountDoesNotInheritWhereABookWasLeft`, `WatchDownloadRepairsTests.testWhatIsPlayingStopsAndIsNotedAsTheLastAccounts`, `WatchDownloadRepairsTests.testABookSentForTheLastAccountDoesNotCarryItsPlace` (+11 more) | unit | pass |
| `WatchLink.testResetRelay` | 265 | not reached by any test | none | — |
| `WatchLink.relayGet` | 275 | `WatchServerReachTests.testAListTheWatchCantReadIsReadThroughThePhone`, `WatchServerReachTests.testAnAnswerInPiecesIsPutTogether`, `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain`, `WatchServerReachTests.testLookingAgainIsOneShortTry` (+3 more) | unit | pass |
| `WatchLink.ask` | 301 | through `WatchLink.relayGet` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.finish` | 308 | local to send(events:) and sendLogsInline: WatchConnectivity's reply or timeout (unit tests answer through testEventReply) | manual | manual |
| `WatchLink.apply` | 326 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+59 more) | unit | pass |
| `WatchLink.requestContext` | 334 | `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchSyncTypesTests.testEveryMessageRoundTrips` | unit | pass |
| `WatchLink.apply` | 344 | `WatchDownloadRepairsTests.testABookRemovedHereIsNotPutBackByTheNextMirror`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo` (+59 more) | unit | pass |
| `WatchLink.handle` | 381 | `WatchActionsTests.testTheWidgetsPlayLinkPlaysThatItem`, `WatchActionsTests.testTheWidgetsResumeLinkResumesTheBook`, `WatchActionsTests.testOtherLinksAreIgnored`, `WatchLinkTests.testDeleteMessagesGoByGroup` (+6 more) | unit | pass |
| `WatchLink.take` | 413 | `WatchLinkTests.testWhatThePhoneIsPlayingIsKeptWithoutItsCover`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach`, `WatchLinkTests.testChoosingTheiPhoneSourceAsksForItsPlayback`, `WatchLinkTests.testTheRemotesGuessCarriesTheClockForward` (+2 more) | unit | pass |
| `WatchLink.requestPlayback` | 434 | `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach`, `WatchSyncTypesTests.testEveryMessageRoundTrips` | unit | pass |
| `WatchLink.endRemoteBusyIfUnanswered` | 467 | through `WatchLink.requestPlayback` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.remote` | 480 | `WatchLinkTests.testWhatOnlyThePhoneHearsIsIgnoredHere`, `WatchLinkTests.testTheRemoteSaysWhenThePhoneIsOutOfReach`, `WatchLinkTests.testTheRemotesGuessCarriesTheClockForward`, `WatchLinkTests.testEachRemoteCommandIsDrawnAtOnce` (+1 more) | unit | pass |
| `WatchLink.sendLogs` | 539 | through `WatchLink.handle` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendLogsInline` | 556 | through `WatchLink.sendLogs` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.finish` | 567 | local to send(events:) and sendLogsInline: WatchConnectivity's reply or timeout (unit tests answer through testEventReply) | manual | manual |
| `WatchLink.send` | 590 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchClientTests.testASongHeardOffTheWatchIsCountedAsAPlay`, `WatchClientTests.testAStreamedPlayIsAStoppedReportNotASecondPlay`, `WatchClientTests.testABookPositionOlderThanTheServersLastPlayIsDropped` (+3 more) | unit | pass |
| `WatchLink.publishInventory` | 610 | through `WatchLink.apply`, `WatchLink.handle`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.send` | 637 | `WatchClientTests.testAPlayIsCountedWithItsDate`, `WatchClientTests.testASongHeardOffTheWatchIsCountedAsAPlay`, `WatchClientTests.testAStreamedPlayIsAStoppedReportNotASecondPlay`, `WatchClientTests.testABookPositionOlderThanTheServersLastPlayIsDropped` (+3 more) | unit | pass |
| `WatchLink.finish` | 645 | local to send(events:) and sendLogsInline: WatchConnectivity's reply or timeout (unit tests answer through testEventReply) | manual | manual |
| `WatchLink.testSetPhone` | 676 | `WatchDownloadRepairsTests.testAFailureWithNoTimeOnItIsTriedAgain`, `WatchDownloadRepairsTests.testARefusedAccountsDownloadIsNotFetchedByTheWatchInstead`, `WatchDownloadRepairsTests.testAWantDoesNotFetchAgainWhatFailedForGood`, `WatchDownloadRepairsTests.testAPlanBookThatFailedIsQueuedAgainAfterItsWait` (+49 more) | unit | pass |
| `WatchLink.session` | 684 | `WatchClientTests.testTheSessionsHaveNoCache`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.sessionCompanionAppInstalledDidChange` | 700 | WatchConnectivity; MANUAL.md §1 | manual | manual |
| `WatchLink.session` | 711 | `WatchClientTests.testTheSessionsHaveNoCache`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.receive` | 781 | `WatchDownloadRepairsTests.testAFileSetDownInThisRunIsLeftForTheLink`, `WatchDownloadRepairsTests.testWithNoRoomByThePumpsSumsItWaitsForRoom`, `WatchDownloadRepairsTests.testAPieceParkedForRoomIsJoinedWithoutAnotherArriving`, `WatchDownloadRepairsTests.testAPieceStillMissingIsStillWaitedFor` (+10 more) | unit | pass |
| `WatchLink.noteReceived` | 843 | through `WatchLink.receive`, `WatchLink.joinParked` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.receivedThisRun` | 849 | `WatchDownloadRepairsTests.testAFileSetDownInThisRunIsLeftForTheLink`, `WatchDownloadRepairsTests.testAPieceParkedForRoomIsJoinedWithoutAnotherArriving` | unit | pass |
| `WatchLink.testForgetReceived` | 855 | not reached by any test | none | — |
| `WatchLink.takePiece` | 873 | `WatchLinkTests.testPiecesJoinInOrderWhicheverOrderTheyArrive`, `WatchLinkTests.testAHalfWrittenPieceIsTrimmedAndWrittenAgain`, `WatchLinkTests.testAPieceWithoutItsPlaceIsRefused`, `WatchLinkTests.testASendLeftBehindGoesAfterAnHour` | unit | pass |
| `WatchLink.joinWaiting` | 947 | through `WatchLink.takePiece`, `WatchLink.joinParked` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.joinParked` | 977 | `WatchDownloadRepairsTests.testAPieceParkedForRoomIsJoinedWithoutAnotherArriving`, `WatchDownloadRepairsTests.testAPieceStillMissingIsStillWaitedFor` | unit | pass |
| `WatchLink.held` | 1028 | through `WatchLink.takePiece`, `WatchLink.joinParked`, `WatchLink.heldSend` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.heldSend` | 1046 | `WatchDownloadRepairsTests.testAPieceParkedForRoomIsJoinedWithoutAnotherArriving`, `WatchTransferResilienceTests.testWhatIsHeldIsReadFromTheFolderAlone` | unit | pass |
| `WatchLink.removeIncoming` | 1058 | `WatchLinkTests.testPiecesJoinInOrderWhicheverOrderTheyArrive` | unit | pass |
| `WatchLink.sessionReachabilityDidChange` | 1065 | WatchConnectivity; MANUAL.md §2 | manual | manual |
| `WatchLink.session` | 1080 | `WatchClientTests.testTheSessionsHaveNoCache`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.session` | 1084 | `WatchClientTests.testTheSessionsHaveNoCache`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.session` | 1089 | `WatchClientTests.testTheSessionsHaveNoCache`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |
| `WatchLink.session` | 1094 | `WatchClientTests.testTheSessionsHaveNoCache`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK` | unit | pass |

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
| `WatchPlayer.skipNext` | 216 | `WatchPlayerTests.testNextOnTheLastSongStops`, `testASkipWhilePausedStaysPausedUntilPlayIsPressed` | unit | pass |
| `WatchPlayer.skipPrevious` | 228 | `WatchPlayerTests.testPreviousPartWayInGoesToTheTop`, `testASkipWhilePausedStaysPausedUntilPlayIsPressed` | unit | pass |
| `WatchPlayer.skipChapter` | 239 | `WatchPlayerTests.testChapterSkipsAndTheCurrentChapter`, `WatchPlayerTests.testWithNoChaptersTheSkipsAreThirtyAndFifteen` | unit | pass |
| `WatchPlayer.stepSpeed` | 257 | `WatchPlayerTests.testTheSpeedStepsUpAndDown`, `WatchPlayerTests.testTheSpeedGoesRoundFromTheTop` | unit | pass |
| `WatchPlayer.stop` | 264 | `WatchPlayerTests.testStopClearsEverything`, `WatchServerReachTests.testAStreamThatWontOpenIsTriedAgainBeforeItFails` | unit | pass |
| `WatchPlayer.startCurrent` | 289 | through `WatchPlayer.play`, `WatchPlayer.resume`, `WatchPlayer.skipNext` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.resumePoint` | 385 | `WatchPlayerTests.testWhereABookOpens` | unit | pass |
| `WatchPlayer.install` | 397 | `WatchClientTests.testTheSameAccountAgainOnlyRefreshesTheToken`, `WatchLinkTests.testDeleteMessagesGoByGroup`, `WatchLinkTests.testPhoneProgressAndFailureReachTheRecord`, `WatchLinkTests.testACancelOnThePhoneIsACancelHere` | unit | pass |
| `WatchPlayer.begin` | 418 | through `WatchPlayer.install` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.failedToOpen` | 426 | through `WatchPlayer.startCurrent`, `WatchPlayer.testFailLocalFile` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.fileWontPlay` | 451 | through `WatchPlayer.failedToOpen` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.wontPlayMessage` | 471 | `WatchDownloadRepairsTests.testThePlayerSaysWhatHappenedWhenTheFileWontOpen` | unit | pass |
| `WatchPlayer.recoveryDelay` | 487 | `WatchServerReachTests.testAStreamIsOpenedAgainAFewTimes` | unit | pass |
| `WatchPlayer.canRecover` | 497 | `WatchServerReachTests.testOpeningAgainIsOnlyForWhatCouldPass` | unit | pass |
| `WatchPlayer.recoverStream` | 511 | through `WatchPlayer.failedToOpen` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.watchStall` | 532 | not reached by any test | none | — |
| `WatchPlayer.installItemObservers` | 546 | through `WatchPlayer.install` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.teardownItemObservers` | 579 | through `WatchPlayer.stop`, `WatchPlayer.startCurrent` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.timeControlChanged` | 595 | WatchPlaybackTests (play/pause) | UI | via screen |
| `WatchPlayer.tick` | 618 | `WatchPlayerTests.testTheClockNotesABooksPlaceAsItPlays`, `WatchPlayerTests.testTheClockIgnoresTicksBeforeTheSeekLands` | unit | pass |
| `WatchPlayer.lineUpNext` | 465 | `WatchPlayerTests.testADownloadedSongGoesStraightIntoTheNext`, `testASkipDropsTheSongLinedUp` | unit | pass |
| `WatchPlayer.goIntoLinedUp` | 480 | `WatchPlayerTests.testADownloadedSongGoesStraightIntoTheNext` | unit | pass |
| `CheckAgainLabel` | 174 | `WatchPlayerTests.testCheckAgainStaysOnOneLineWhileChecking` | unit | pass |
| `WatchPlayer.itemEnded` | 645 | `WatchPlayerTests.testADownloadedSongGoesStraightIntoTheNext`; wrist down: MANUAL.md §4 | unit | pass |
| `WatchPlayer.closeCurrent` | 660 | through `WatchPlayer.play`, `WatchPlayer.skipNext`, `WatchPlayer.skipPrevious` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.checkpoint` | 674 | `WatchPlayerTests.testCheckpointNotesAPlayingBookOnTheWayToTheBackground` | unit | pass |
| `WatchPlayer.note` | 690 | `WatchPlayerTests.testTheMinuteNoteNearTheEndIsOnlyAPosition`, `WatchPlayerTests.testABookPausedInItsLastMinutesThenFinishedCountsOnce`, `WatchPlayerTests.testASongIsHeardPastNinetyPercentAndCountedOnce`, `WatchLogTests.testNotesGoToTheFileAndTheExportCarriesThem` (+1 more) | unit | pass |
| `WatchPlayer.reportLive` | 722 | through `WatchPlayer.pause`, `WatchPlayer.begin`, `WatchPlayer.tick` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.activateSession` | 735 | through `WatchPlayer.resume`, `WatchPlayer.startCurrent` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.observeInterruptions` | 746 | calls and Siri: MANUAL.md §4 | manual | manual |
| `WatchPlayer.wireRemoteCommands` | 770 | lock-screen and crown transport: MANUAL.md §4 | manual | manual |
| `WatchPlayer.refreshCommands` | 797 | through `WatchPlayer.updateNowPlaying` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.updateNowPlaying` | 807 | through `WatchPlayer.pause`, `WatchPlayer.resume`, `WatchPlayer.seek` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.updateNowPlayingRate` | 843 | Now Playing card: MANUAL.md §4 | manual | manual |
| `WatchPlayer.loadArtwork` | 854 | through `WatchPlayer.updateNowPlaying` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.clearNowPlaying` | 866 | through `WatchPlayer.stop` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchPlayer.writeSnapshot` | 877 | `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft` | unit | pass |
| `WatchPlayer.worthRedrawing` | 914 | `WatchPlayerTests.testTheCardRedrawsOnlyWhenItChanges` | unit | pass |
| `WatchPlayer.testLoad` | 933 | `WatchActionsTests.testResumeCarriesOnAPausedBook`, `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchBookPlaceTests.testTheBookPlayingNowIsLeftToThePlayer`, `WatchDownloadRepairsTests.testWhatIsPlayingStopsAndIsNotedAsTheLastAccounts` (+22 more) | unit | pass |
| `WatchPlayer.testFailLocalFile` | 958 | `WatchDownloadRepairsTests.testThePlayerSaysWhatHappenedWhenTheFileWontOpen` | unit | pass |
| `WatchPlayer.testReset` | 965 | `WatchActionsTests.testPlayingAnAlbumOrPlaylistById`, `WatchIntentsTests.testShuffleMusicIntentUsesTheServerThenTheWatch`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchPlayerTests.testPlayLeavesOutWhatIsntAudioAndShuffleKeepsTheChosenFirst` (+1 more) | unit | pass |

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
| `WatchImages.url` | 22 | `WatchClientTests.testADirectStreamIsLetInByItsHeader`, `WatchClientTests.testATranscodeCarriesTheTokenInItsAddress`, `WatchClientTests.testADownloadIsAnAACEncodeWithTheTokenInAHeader`, `WatchClientTests.testADownloadTheWatchCanPlayIsTheServersOwnFile` (+9 more) | unit | pass |
| `WatchImages.cached` | 33 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `WatchImages.load` | 35 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `WatchImages.keptFile` | 69 | `WatchServerReachTests.testACoverIsKeptUnderItsAddress` | unit | pass |
| `WatchImages.read` | 74 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchClientTests.testTheWatchIsItsOwnDeviceToTheServer` | unit | pass |
| `WatchImages.keep` | 78 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testAWantDoesNotFetchAgainWhatFailedForGood` (+28 more) | unit | pass |
| `WatchImages.trimKept` | 86 | `WatchServerReachTests.testTheOldestCoversGoFirst` | unit | pass |
| `WatchImages.forget` | 102 | `WatchImagesTests.testAFileCoverLoadsAndIsCached` | unit | pass |
| `Color.init` | 141 | WatchShimsTests.testTheThemeColours | unit | covered |

## Watch/WatchLog.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchLog.rotated` | 39 | through `WatchLog.rotate`, `WatchLog.writeExport` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.note` | 44 | `WatchPlayerTests.testTheMinuteNoteNearTheEndIsOnlyAPosition`, `WatchPlayerTests.testABookPausedInItsLastMinutesThenFinishedCountsOnce`, `WatchPlayerTests.testASongIsHeardPastNinetyPercentAndCountedOnce`, `WatchLogTests.testNotesGoToTheFileAndTheExportCarriesThem` (+1 more) | unit | pass |
| `WatchLog.error` | 49 | `WatchDownloadRepairsTests.testAFailureWithNoTimeOnItIsTriedAgain`, `WatchDownloadRepairsTests.testARefusedAccountsDownloadIsNotFetchedByTheWatchInstead`, `WatchDownloadRepairsTests.testAWantDoesNotFetchAgainWhatFailedForGood`, `WatchDownloadRepairsTests.testAPlanBookThatFailedIsQueuedAgainAfterItsWait` (+27 more) | unit | pass |
| `WatchLog.logger` | 54 | through `WatchLog.note`, `WatchLog.error` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLog.write` | 62 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchDownloadRepairsTests.testAFileSetDownInThisRunIsLeftForTheLink`, `WatchDownloadRepairsTests.testWithNoRoomByThePumpsSumsItWaitsForRoom`, `WatchDownloadRepairsTests.testAPieceParkedForRoomIsJoinedWithoutAnotherArriving` (+24 more) | unit | pass |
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
| `WatchTestMode.signIn` | 59 | `WatchDownloadRepairsTests.testAFileBeingMeasuredAtLaunchIsNotFetchedAgain`, `WatchDownloadRepairsTests.testAnotherAccountDoesNotInheritWhereABookWasLeft`, `WatchDownloadRepairsTests.testWhatIsPlayingStopsAndIsNotedAsTheLastAccounts`, `WatchDownloadRepairsTests.testABookSentForTheLastAccountDoesNotCarryItsPlace` (+15 more) | UI + unit | not run / pass |

## Watch/Shims.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `Languages.name` | 16 | `WatchDownloadsTests.testTheRecordIsWrittenBesideItsFile`, `WatchDownloadsTests.testARecordFromAnOlderBuildStillReads`, `WatchDownloadsTests.testAPlaylistFromThePhoneIsKeptAndFollowed`, `WatchDownloadsTests.testAPlaylistIsAskedOfTheServerWhenThePhoneSentNone` (+9 more) | UI + unit | not run / pass |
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
| `DownloadControl.keep` | 679 | `WatchActionsTests.testSongsOfAThingFromTheServerOrTheWatch`, `WatchIntentsTests.testAlbumsAndPlaylistsAreFoundOnTheWatchThenTheServer`, `WatchDownloadRepairsTests.testABookRemovedComesBackWhenSentFromThePhone`, `WatchDownloadRepairsTests.testAWantDoesNotFetchAgainWhatFailedForGood` (+28 more) | unit | pass |
| `DownloadControl.cancel` | 684 | `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo`, `WatchDownloadsTests.testCancelForgetsAQueuedItem`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch` (+8 more) | unit | pass |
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
| `WatchDownloads.cancel` | 74 | `WatchDownloadRepairsTests.testABookRemovedComesBackWhenAskedForOnTheWatch`, `WatchDownloadRepairsTests.testABookCancelledOnItsWayStaysOffToo`, `WatchDownloadsTests.testCancelForgetsAQueuedItem`, `WatchDownloadsTests.testACancelRightAfterQueueingLeavesNothingForTheNextLaunch` (+8 more) | unit | pass |
| `WatchDownloads.retry` | 84 | `WatchDownloadRepairsTests.testItIsGivenUpAtTheLimit`, `WatchDownloadRepairsTests.testAFileThatKeepsNotPlayingIsGivenUpOn`, `WatchDownloadsTests.testRetryQueuesAFailureAgainFromNothing`, `WatchOnWatchGroupsTests.testRemoveCancelAndRetryByGroup` | unit | pass |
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
| `PhoneContext.init` | 101 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `WatchInventory.init` | 164 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `WatchPartial.holds` | 208 | `WatchSyncTypesTests.testTheTransferWordsRoundTrip` | unit | pass |
| `WatchContext.init` | 231 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `WatchProgressEvent.belongs` | 319 | `WatchSyncTypesTests.testEventsGoOnlyUnderTheirOwnAccount` | unit | pass |
| `WatchRelay.pack` | 404 | `WatchLinkTests.testAContextFromThePhoneAsADictionaryDecodes`, `WatchServerReachTests.testAListTheWatchCantReadIsReadThroughThePhone`, `WatchServerReachTests.testAnAnswerInPiecesIsPutTogether`, `WatchServerReachTests.testTheWatchsOwnRouteIsLookedAtAgain` (+13 more) | unit | pass |
| `WatchRelay.unpack` | 405 | `WatchLinkTests.testAContextFromThePhoneAsADictionaryDecodes`, `WatchLinkTests.testAnUnreadableMessageIsAnsweredNotOK`, `WatchServerReachTests.testTheNewWordsCrossTheWire`, `WatchSyncTypesTests.testUnpackIgnoresAnythingElse` (+4 more) | unit | pass |
| `WatchRelay.allows` | 410 | `WatchServerReachTests.testWhatThePhoneWillReadForAWatch` | unit | pass |
| `PhonePlaybackState.init` | 461 | `WatchSyncTypesTests.testPhoneContextFromAnOlderPhoneStillDecodes`, `WatchSyncTypesTests.testWatchContextFromAnOlderWatchDecodes`, `WatchSyncTypesTests.testPhonePlaybackStateFromAnOlderPhoneDecodes` | unit | pass |
| `PhonePlaybackState.position` | 483 | `WatchWidgetSnapshotTests.testHowFarIn`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchLinkTests.testTheRemotesGuessCarriesTheClockForward`, `WatchLinkTests.testEachRemoteCommandIsDrawnAtOnce` (+9 more) | unit | pass |
| `WatchDownloadSource.originalExtension` | 530 | `WatchSyncTypesTests.testTheServersOwnFileWhenTheWatchCanPlayIt`, `WatchSyncTypesTests.testAnEncodeWhenTheWatchCantPlayItOrItIsMuchBigger` | unit | pass |
| `WatchDownloadSource.originalQuery` | 540 | `WatchSyncTypesTests.testTheOriginalsQuery` | unit | pass |
| `WatchFileTransfer.sha256` | 596 | `WatchSyncTypesTests.testAChecksumIsTheFilesSHA256`, `WatchTransferResilienceTests.testAWholeFileWithTheRightChecksumIsKept`, `WatchTransferResilienceTests.testAWholeFileThatChangedOnTheWayIsRefused`, `WatchTransferResilienceTests.testAFileFromAPhoneThatSendsNoChecksumIsStillTaken` (+9 more) | unit | pass |
| `VideoProgress.isFinished` | 683 | `WatchBookPlaceTests.testFinishedMeansUnderFiveMinutesLeft`, `WatchBookPlaceTests.testVideoProgressFinishedPast90Percent`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded` (+1 more) | unit | pass |
| `BookProgress.isFinished` | 700 | `WatchBookPlaceTests.testFinishedMeansUnderFiveMinutesLeft`, `WatchBookPlaceTests.testVideoProgressFinishedPast90Percent`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded` (+1 more) | unit | pass |
| `BookProgress.isFinished` | 704 | `WatchBookPlaceTests.testFinishedMeansUnderFiveMinutesLeft`, `WatchBookPlaceTests.testVideoProgressFinishedPast90Percent`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded` (+1 more) | unit | pass |
| `BookProgress.isStale` | 710 | `WatchBookPlaceTests.testStaleMeansStartedElsewhereSince` | unit | pass |
| `BookProgress.takesServer` | 718 | `WatchBookPlaceTests.testTakesServer` | unit | pass |
| `BookProgress.date` | 728 | `WatchBookPlaceTests.testTheServersDatesRead` | unit | pass |

## Shared/WatchWidgetSnapshot.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `ListeningSnapshot.read` | 33 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchWidgetSnapshotTests.testThePlayerWritesWhatIsPlaying`, `WatchWidgetSnapshotTests.testIdleTheCardShowsTheBookMostRecentlyLeft`, `WatchClientTests.testTheWatchIsItsOwnDeviceToTheServer` | unit | pass |
| `ListeningSnapshot.write` | 38 | `WatchWidgetSnapshotTests.testWrittenAndReadThroughTheAppGroup`, `WatchDownloadRepairsTests.testAFileSetDownInThisRunIsLeftForTheLink`, `WatchDownloadRepairsTests.testWithNoRoomByThePumpsSumsItWaitsForRoom`, `WatchDownloadRepairsTests.testAPieceParkedForRoomIsJoinedWithoutAnotherArriving` (+24 more) | unit | pass |

## Aquarium/Core/WatchLink.swift

| Function | Line | Test(s) | Kind | Status |
|---|---|---|---|---|
| `WatchLink.backoff` | 193 | `WatchRelayResilienceTests.testTheWaitBetweenTriesDoublesUpToAnHour` | unit | pass |
| `WatchLink.isLong` | 227 | through `WatchLink.lookUpEstimate`, `WatchLink.pumpFetches` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.init` | 242 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.start` | 268 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.handleFetchEvents` | 290 | `WatchRelayRepairsTests.testEveryBackgroundWakeIsAnswered` | unit | pass |
| `WatchLink.releaseFetchWake` | 299 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.resumeFetches` | 314 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.checkWatch` | 323 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sendContext` | 342 | through `WatchLink.download`, `WatchLink.forgetWant`, `WatchLink.setKeepsOnWatch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.pushContext` | 351 | through `WatchLink.sendContext` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.comparable` | 378 | `WatchPhoneWireTests.testAnUnchangedListIsTheSameBytes` | unit | pass |
| `WatchLink.packed` | 388 | through `WatchLink.sendPlaylists` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendPlaylists` | 402 | through `WatchLink.pushContext` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendBooks` | 438 | through `WatchLink.pushContext` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.handOver` | 456 | through `WatchLink.sendPlaylists`, `WatchLink.sendDownload`, `WatchLink.enqueueFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.syncNow` | 480 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.signIn` | 529 | `WatchRelayRepairsTests.testATokenThatCantBeReadIsNotSignedOut` | unit | pass |
| `WatchLink.buildContext` | 541 | through `WatchLink.pushContext`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.send` | 594 | through `WatchLink.sendDownload`, `WatchLink.setKeepsOnWatch`, `WatchLink.fetchFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendLive` | 612 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.deleteFromWatch` | 619 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.deleteEverythingOnWatch` | 637 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.download` | 661 | `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.removeWant` | 692 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.forgetWant` | 699 | through `WatchLink.handle` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.isHeld` | 728 | through `WatchLink.fetchable`, `WatchLink.reconcileWants`, `WatchLink.enqueueFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.fetchable` | 739 | `WatchRelayRepairsTests.testAFetchAskedUnderAnotherAccountWaitsForIt`, `WatchRelayRepairsTests.testAskedAgainUnderTheNewAccountItIsThatAccounts` | unit | pass |
| `WatchLink.persistWants` | 747 | through `WatchLink.buildContext`, `WatchLink.download`, `WatchLink.reconcileWants` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.reconcileWants` | 761 | through `WatchLink.apply` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendDownload` | 783 | through `WatchLink.download`, `WatchLink.reconcileWants` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.requestInventory` | 808 | `WatchPhoneWireTests.testWhatThePhoneSendsTheWatchCanRead` | unit | pass |
| `WatchLink.requestWatchLogs` | 824 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.reloadWatchLogs` | 829 | through `WatchLink.deleteWatchLog`, `WatchLink.take`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.deleteWatchLog` | 840 | `WatchPhoneLinkTests.testTheWatchsLogArrivesInPiecesAndIsKept` | unit | pass |
| `WatchLink.apply` | 847 | `WatchPhoneLinkTests.testTheWatchsContextBecomesWhatSettingsShows`, `WatchPhoneLinkTests.testAnOlderWatchsPlaylistsAreReadFromItsInventory`, `WatchPhoneLinkTests.testSomethingElseInTheContextIsIgnored`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt` (+3 more) | unit | pass |
| `WatchLink.keepsOnWatch` | 877 | `WatchPhoneLinkTests.testTheWatchsContextBecomesWhatSettingsShows` | unit | pass |
| `WatchLink.setKeepsOnWatch` | 884 | through `WatchLink.download` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.playlistRemovedOnWatch` | 901 | through `WatchLink.handle` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.keepOnly` | 915 | through `WatchLink.apply` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.relay` | 943 | `WatchReadThroughPhoneTests.testAListIsReadAndHandedBackPacked`, `WatchReadThroughPhoneTests.testAnotherAccountIsRefusedWithoutAsking`, `WatchReadThroughPhoneTests.testOnlyLibraryPathsAreRead`, `WatchReadThroughPhoneTests.testAFailureIsSaidNotInvented` (+2 more) | unit | pass |
| `WatchLink.handle` | 978 | through `WatchLink.session`, `WatchLink.session`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.take` | 1000 | `WatchPhoneLinkTests.testTheWatchsLogArrivesInPiecesAndIsKept`, `WatchPhoneLinkTests.testANewerPlaceReplacesAnOlderOneAndALateOldOneIsDropped`, `WatchPhoneLinkTests.testTheSameEventTwiceIsTakenOnce`, `WatchPhoneLinkTests.testPlacesForDifferentAccountsAreKeptApart` (+2 more) | unit | pass |
| `WatchLink.relayFile` | 1047 | through `WatchLink.testStage` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.resumeFile` | 1053 | through `WatchLink.saveResumeData`, `WatchLink.takeResumeData` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.saveResumeData` | 1059 | through `WatchLink.stopFetching` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.takeResumeData` | 1064 | through `WatchLink.cancelFetch`, `WatchLink.startFetch`, `WatchLink.fetchFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.taskInfo` | 1072 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.existingRelayFile` | 1078 | through `WatchLink.enqueueFetch`, `WatchLink.cancelFetch`, `WatchLink.handOver` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.persistFetches` | 1084 | through `WatchLink.handle`, `WatchLink.enqueueFetch`, `WatchLink.cancelFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.enqueueFetch` | 1089 | through `WatchLink.handle`, `WatchLink.resumeIdleSends`, `WatchLink.pieceFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.cancelFetch` | 1162 | `WatchRelayResilienceTests.testOnlyWhatTheWatchLacksIsSentWhenASendStartsAgain`, `WatchRelayResilienceTests.testAPartialOfAnotherSendIsNoReasonToLeaveAnythingOut`, `WatchRelayResilienceTests.testASendThatHasStoppedIsStartedAgainOnceTheWatchIsAwake`, `WatchRelayResilienceTests.testEachRestartDoublesTheWaitBeforeTheNext` | unit | pass |
| `WatchLink.stopFetching` | 1191 | through `WatchLink.cancelFetch`, `WatchLink.restartFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.restartFetch` | 1218 | through `WatchLink.enqueueFetch`, `WatchLink.watchForStall` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.watchForStall` | 1242 | through `WatchLink.rejoined`, `WatchLink.startFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.describe` | 1271 | through `WatchLink.watchForStall` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.rejoinFetches` | 1283 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.rejoined` | 1307 | through `WatchLink.testRejoin` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.lookUpEstimate` | 1343 | through `WatchLink.rejoined` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.tidyRelay` | 1358 | `WatchRelayResilienceTests.testARowNeverConfirmedIsLetGoAfterTwoDays` | unit | pass |
| `WatchLink.registerCatchUp` | 1395 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.scheduleCatchUp` | 1408 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.runCatchUp` | 1421 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.catchUp` | 1445 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.testResetRelay` | 1461 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.testEndRelay` | 1494 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.testStage` | 1502 | `WatchRelayResilienceTests.testASmallFileGoesWholeWithItsChecksum`, `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt`, `WatchRelayResilienceTests.testAskedAgainAfterItCrossedTheFileGoesAgainFromHere` (+18 more) | unit | pass |
| `WatchLink.testFinish` | 1516 | `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt`, `WatchRelayResilienceTests.testAskedAgainAfterItCrossedTheFileGoesAgainFromHere`, `WatchRelayResilienceTests.testARowNeverConfirmedIsLetGoAfterTwoDays` (+7 more) | unit | pass |
| `WatchLink.testHear` | 1527 | `WatchRelayRepairsTests.testAFetchAskedUnderAnotherAccountWaitsForIt`, `WatchRelayRepairsTests.testAskedAgainUnderTheNewAccountItIsThatAccounts`, `WatchRelayRepairsTests.testNothingIsStartedBeforeTheSessionsTasksAreKnown`, `WatchRelayRepairsTests.testAFileBeingMeasuredIsNotFetchedAgainAtLaunch` (+12 more) | unit | pass |
| `WatchLink.testAwaitRejoin` | 1531 | `WatchRelayRepairsTests.testNothingIsStartedBeforeTheSessionsTasksAreKnown`, `WatchRelayRepairsTests.testAFileBeingMeasuredIsNotFetchedAgainAtLaunch`, `WatchRelayRepairsTests.testWhatWasAskedMeanwhileStartsOnceTheyAre` | unit | pass |
| `WatchLink.testRejoin` | 1534 | `WatchRelayRepairsTests.testNothingIsStartedBeforeTheSessionsTasksAreKnown`, `WatchRelayRepairsTests.testAFileBeingMeasuredIsNotFetchedAgainAtLaunch`, `WatchRelayRepairsTests.testWhatWasAskedMeanwhileStartsOnceTheyAre` | unit | pass |
| `WatchLink.testForgetFetching` | 1540 | `WatchRelayRepairsTests.testAFileBeingMeasuredIsNotFetchedAgainAtLaunch` | unit | pass |
| `WatchLink.testSetLanding` | 1546 | `WatchRelayRepairsTests.testAFileBeingMeasuredIsNotFetchedAgainAtLaunch` | unit | pass |
| `WatchLink.testSetWants` | 1549 | `WatchRelayRepairsTests.testThePlanNamesOnlyTheSignedInAccountsWants`, `WatchRelayRepairsTests.testAWantFromBeforeAccountsGoesToWhoeverIsSignedIn` | unit | pass |
| `WatchLink.testPlan` | 1555 | `WatchRelayRepairsTests.testThePlanNamesOnlyTheSignedInAccountsWants`, `WatchRelayRepairsTests.testAWantFromBeforeAccountsGoesToWhoeverIsSignedIn` | unit | pass |
| `WatchLink.testContext` | 1558 | `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload` | unit | pass |
| `WatchLink.testFinishEvents` | 1563 | `WatchRelayRepairsTests.testEveryBackgroundWakeIsAnswered` | unit | pass |
| `WatchLink.testFailFetch` | 1566 | `WatchRelayResilienceTests.testAFetchThatFailsIsTriedAgainBeforeTheWatchIsTold`, `WatchRelayResilienceTests.testAFailureThatWontPassIsToldAtOnce`, `WatchRelayResilienceTests.testTheWatchAskingAgainEndsTheWaitUnlessItOnlyJustFailed` | unit | pass |
| `WatchLink.testUpdateRelay` | 1572 | `WatchRelayResilienceTests.testOnlyWhatTheWatchLacksIsSentWhenASendStartsAgain`, `WatchRelayResilienceTests.testAPartialOfAnotherSendIsNoReasonToLeaveAnythingOut`, `WatchRelayResilienceTests.testASendThatHasStoppedIsStartedAgainOnceTheWatchIsAwake`, `WatchRelayResilienceTests.testEachRestartDoublesTheWaitBeforeTheNext` (+1 more) | unit | pass |
| `WatchLink.testStagedFile` | 1574 | `WatchRelayResilienceTests.testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded`, `WatchRelayResilienceTests.testAWatchThatNoLongerAwaitsItHasIt`, `WatchRelayResilienceTests.testAPieceThatFailsGoesAgainByItself`, `WatchRelayResilienceTests.testAPieceThatKeepsFailingPutsTheSendDownForLater` (+4 more) | unit | pass |
| `WatchLink.updateRelay` | 1579 | through `WatchLink.enqueueFetch`, `WatchLink.rejoined`, `WatchLink.testStage` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.persistRelay` | 1590 | through `WatchLink.enqueueFetch`, `WatchLink.cancelFetch`, `WatchLink.updateRelay` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.nameRelayItem` | 1595 | through `WatchLink.enqueueFetch`, `WatchLink.rejoined` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.cancelRelay` | 1615 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.cancelAllRelays` | 1626 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.debugSeedRelayRows` | 1641 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.clearFinishedRelayItems` | 1666 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.pumpFetches` | 1675 | through `WatchLink.pushContext`, `WatchLink.enqueueFetch`, `WatchLink.cancelFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.scheduleRetryWake` | 1712 | through `WatchLink.pumpFetches`, `WatchLink.fetchFailed`, `WatchLink.resumeIdleSends` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.startFetch` | 1729 | through `WatchLink.pumpFetches` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.fetchRequest` | 1788 | through `WatchLink.startFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.estimatedBytes` | 1816 | through `WatchLink.lookUpEstimate`, `WatchLink.startFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.reportProgress` | 1823 | through `WatchLink.watchTransfers` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.watchTransfers` | 1831 | through `WatchLink.handOver`, `WatchLink.arrivedBad`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.taskItem` | 1849 | through `WatchLink.watchForStall` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.fetchFailed` | 1861 | `WatchPhoneWireTests.testWhatThePhoneSendsTheWatchCanRead` | unit | pass |
| `WatchLink.fetched` | 1902 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.isWhole` | 1952 | `WatchRelayRepairsTests.testAFileIsWholeAtItsRuntimeOrTheSameLengthTwice` | unit | pass |
| `WatchLink.forget` | 1960 | through `WatchLink.testForgetFetching`, `WatchLink.fetchFailed` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.handOver` | 1975 | through `WatchLink.sendPlaylists`, `WatchLink.sendDownload`, `WatchLink.enqueueFetch` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendId` | 2079 | `WatchRelayResilienceTests.testTheSameFileIsTheSameSendEveryTime` | unit | pass |
| `WatchLink.transferMetadata` | 2086 | through `WatchLink.handOver`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.transfer` | 2105 | through `WatchLink.handOver`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.cancelTransfers` | 2112 | through `WatchLink.cancelFetch`, `WatchLink.restartSend`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.forgetPieceTries` | 2126 | through `WatchLink.cancelFetch`, `WatchLink.restartSend`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.watchCantTake` | 2132 | through `WatchLink.handOver`, `WatchLink.checkStuckSends` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.resumeIdleSends` | 2146 | `WatchRelayResilienceTests.testAPieceThatKeepsFailingPutsTheSendDownForLater` | unit | pass |
| `WatchLink.checkStuckSends` | 2171 | `WatchRelayResilienceTests.testOnlyWhatTheWatchLacksIsSentWhenASendStartsAgain`, `WatchRelayResilienceTests.testAPartialOfAnotherSendIsNoReasonToLeaveAnythingOut`, `WatchRelayResilienceTests.testASendThatHasStoppedIsStartedAgainOnceTheWatchIsAwake`, `WatchRelayResilienceTests.testEachRestartDoublesTheWaitBeforeTheNext` (+1 more) | unit | pass |
| `WatchLink.restartSend` | 2190 | through `WatchLink.checkStuckSends`, `WatchLink.pieceFailed`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.finishedTransfer` | 2211 | through `WatchLink.testFinish`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.pieceFailed` | 2258 | through `WatchLink.finishedTransfer` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.delivered` | 2305 | `WatchPhoneWireTests.testTheWatchsPayloadsDecodeOnThePhone`, `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck` | unit | pass |
| `WatchLink.arrivedBad` | 2321 | `WatchRelayResilienceTests.testAPieceTheWatchRefusedIsSentAgainAlone`, `WatchRelayResilienceTests.testARefusalForAnEarlierSendIsIgnored`, `WatchRelayResilienceTests.testAFileThatMeasuredShortOnTheWatchIsFetchedAgain` | unit | pass |
| `WatchLink.piecesFolder` | 2378 | through `WatchLink.handOver`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.removePieces` | 2384 | through `WatchLink.cancelFetch`, `WatchLink.restartSend`, `WatchLink.arrivedBad` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.prepare` | 2395 | through `WatchLink.handOver` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.writePiece` | 2411 | through `WatchLink.pieceFailed`, `WatchLink.arrivedBad`, `WatchLink.prepare` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sentFractions` | 2437 | through `WatchLink.watchTransfers`, `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.sendFailed` | 2460 | through `WatchLink.handOver` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.take` | 2476 | `WatchPhoneLinkTests.testTheWatchsLogArrivesInPiecesAndIsKept`, `WatchPhoneLinkTests.testANewerPlaceReplacesAnOlderOneAndALateOldOneIsDropped`, `WatchPhoneLinkTests.testTheSameEventTwiceIsTakenOnce`, `WatchPhoneLinkTests.testPlacesForDifferentAccountsAreKeptApart` (+2 more) | unit | pass |
| `WatchLink.takeAndAnswer` | 2498 | through `WatchLink.session` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.persistPending` | 2509 | through `WatchLink.take`, `WatchLink.settle` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.settle` | 2513 | through `WatchLink.take`, `WatchLink.forward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.forward` | 2525 | through `WatchLink.take`, `WatchLink.retryForward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.retryForward` | 2565 | through `WatchLink.forward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.deliver` | 2586 | through `WatchLink.forward` | unit (indirect) | caller tested (this line may sit behind a guard the test does not open) |
| `WatchLink.session` | 2635 | `WatchRelayRepairsTests.testAnAccountThatMayNotDownloadIsNotFetchedFor`, `WatchRelayRepairsTests.testThePlanNamesNoBooksForSuchAnAccount`, `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload`, `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.sessionDidBecomeInactive` | 2677 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sessionDidDeactivate` | 2679 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sessionWatchStateDidChange` | 2684 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.sessionReachabilityDidChange` | 2694 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchLink.session` | 2701 | `WatchRelayRepairsTests.testAnAccountThatMayNotDownloadIsNotFetchedFor`, `WatchRelayRepairsTests.testThePlanNamesNoBooksForSuchAnAccount`, `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload`, `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.session` | 2717 | `WatchRelayRepairsTests.testAnAccountThatMayNotDownloadIsNotFetchedFor`, `WatchRelayRepairsTests.testThePlanNamesNoBooksForSuchAnAccount`, `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload`, `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.session` | 2721 | `WatchRelayRepairsTests.testAnAccountThatMayNotDownloadIsNotFetchedFor`, `WatchRelayRepairsTests.testThePlanNamesNoBooksForSuchAnAccount`, `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload`, `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.session` | 2761 | `WatchRelayRepairsTests.testAnAccountThatMayNotDownloadIsNotFetchedFor`, `WatchRelayRepairsTests.testThePlanNamesNoBooksForSuchAnAccount`, `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload`, `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.session` | 2766 | `WatchRelayRepairsTests.testAnAccountThatMayNotDownloadIsNotFetchedFor`, `WatchRelayRepairsTests.testThePlanNamesNoBooksForSuchAnAccount`, `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload`, `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.session` | 2777 | `WatchRelayRepairsTests.testAnAccountThatMayNotDownloadIsNotFetchedFor`, `WatchRelayRepairsTests.testThePlanNamesNoBooksForSuchAnAccount`, `WatchRelayRepairsTests.testTheWatchIsToldWhetherTheAccountMayDownload`, `WatchRelayRepairsTests.testDownloadToAppleWatchDoesNothingForSuchAnAccount` | unit | pass |
| `WatchLink.urlSession` | 2798 | the relay's background URLSession: MANUAL.md §1 | manual | manual |
| `WatchLink.urlSession` | 2822 | the relay's background URLSession: MANUAL.md §1 | manual | manual |
| `WatchLink.urlSession` | 2850 | the relay's background URLSession: MANUAL.md §1 | manual | manual |
| `WatchLink.urlSessionDidFinishEvents` | 2900 | the phone's relay (fetch, hand over, send in pieces, Transfers): needs WatchConnectivity with a watch app installed and a background URLSession, MANUAL.md §1 | manual | manual |
| `WatchWant.status` | 2921 | `WatchPhoneLinkTests.testAWantsStatusReadsFromTheWatchsReport` | unit | pass |
| `RelayItem.isStuck` | 2980 | `WatchPhoneLinkTests.testASendThatStopsMovingIsCalledStuck` | unit | pass |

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
| `LibraryHome` | Watch/Views/RootView.swift:86 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+35 more) | not run / pass |
| `NowPlayingRow` | Watch/Views/RootView.swift:267 | `WatchPlaybackTests.testTheHomeRowLeadsBackToThePlayer` | pass |
| `DownloadingRow` | Watch/Views/RootView.swift:291 | drawn on its screen in the UI tests | via its parent screen |
| `Door` | Watch/Views/RootView.swift:310 | drawn on its screen in the UI tests | via its parent screen |
| `BookRow` | Watch/Views/RootView.swift:340 | drawn on its screen in the UI tests | via its parent screen |
| `SongRow` | Watch/Views/RootView.swift:362 | drawn on its screen in the UI tests | via its parent screen |
| `CollectionRow` | Watch/Views/RootView.swift:392 | drawn on its screen in the UI tests | via its parent screen |
| `ProgressBar` | Watch/Views/RootView.swift:411 | drawn on its screen in the UI tests | via its parent screen |
| `DownloadButton` | Watch/Views/RootView.swift:465 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` | pass |
| `DownloadMark` | Watch/Views/RootView.swift:504 | drawn on its screen in the UI tests | via its parent screen |
| `DownloadControl` | Watch/Views/RootView.swift:544 | `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch`, `WatchDownloadUITests.testTheQueueOrOnWatchShowsWhatIsArriving` (+2 more) | not run / pass |
| `PlayShuffleBar` | Watch/Views/RootView.swift:700 | `WatchLibraryTests.testAnAlbumsPageListsItsSongsInOrder`, `WatchLibraryTests.testAnArtistsPageListsTheirAlbums`, `WatchPlaybackTests.testPlayPauseNextAndPrevious` | not run / pass |
| `StatusRow` | Watch/Views/RootView.swift:721 | `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch`, `WatchLibraryTests.testAGenresPage` | not run / pass |
| `BooksView` | Watch/Views/LibraryViews.swift:10 | `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch`, `WatchLibraryTests.testAudiobooksAndABooksPage`, `WatchLibraryTests.testTheAudiobooksSortStepsThroughItsOrders` (+8 more) | not run / pass |
| `BookDetail` | Watch/Views/LibraryViews.swift:86 | `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch`, `WatchLibraryTests.testAudiobooksAndABooksPage`, `WatchPlaybackTests.testABookOpensWhereItWasLeftAndItsButtonsMoveIt` (+6 more) | not run / pass |
| `MusicMenu` | Watch/Views/LibraryViews.swift:184 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+13 more) | not run / pass |
| `PlaylistsView` | Watch/Views/LibraryViews.swift:223 | `WatchLibraryTests.testAPlaylistsPage` | not run |
| `AlbumsView` | Watch/Views/LibraryViews.swift:278 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+9 more) | not run / pass |
| `ArtistsView` | Watch/Views/LibraryViews.swift:350 | `WatchLibraryTests.testAnArtistsPageListsTheirAlbums`, `WatchLibraryTests.testArtistsAreTheMusicLibrarysNotTheAudiobooksAuthors` | not run |
| `ArtistDetail` | Watch/Views/LibraryViews.swift:406 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+8 more) | not run / pass |
| `SongsView` | Watch/Views/LibraryViews.swift:459 | `WatchLibraryTests.testAnAlbumsPageListsItsSongsInOrder`, `WatchLibraryTests.testSongsList`, `WatchLibraryTests.testAPlaylistsPage` (+2 more) | not run / pass |
| `SongSwipe` | Watch/Views/LibraryViews.swift:520 | drawn on its screen in the UI tests | via its parent screen |
| `GenresView` | Watch/Views/LibraryViews.swift:539 | `WatchLibraryTests.testAGenresPage` | not run |
| `CollectionDetail` | Watch/Views/LibraryViews.swift:564 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+7 more) | not run / pass |
| `SearchView` | Watch/Views/LibraryViews.swift:637 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testAnAlbumDownloadsWholeAndIsRemoved`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` (+18 more) | not run / pass |
| `NowPlayingScreen` | Watch/Views/NowPlayingScreen.swift:15 | `WatchPlaybackTests.testASongPlaysAndTheServerSeesIt`, `WatchPlaybackTests.testPlayPauseNextAndPrevious`, `WatchPlaybackTests.testTheHomeRowLeadsBackToThePlayer` (+8 more) | pass |
| `VolumePopup` | Watch/Views/NowPlayingScreen.swift:243 | drawn on its screen in the UI tests | via its parent screen |
| `CrownVolume` | Watch/Views/NowPlayingScreen.swift:300 | drawn on its screen in the UI tests | via its parent screen |
| `OnWatchView` | Watch/Views/OnWatchViews.swift:121 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch` | pass |
| `GroupLink` | Watch/Views/OnWatchViews.swift:248 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchDownloadUITests.testRemoveEverythingEmptiesTheWatch`, `WatchDownloadUITests.testABookDownloadsAndPlaysFromTheWatch` | pass |
| `GroupRow` | Watch/Views/OnWatchViews.swift:264 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner` | pass |
| `DownloadQueueView` | Watch/Views/OnWatchViews.swift:298 | drawn on its screen in the UI tests | via its parent screen |
| `QueueRow` | Watch/Views/OnWatchViews.swift:369 | drawn on its screen in the UI tests | via its parent screen |
| `StorageLine` | Watch/Views/OnWatchViews.swift:405 | `WatchDownloadUITests.testASongDownloadsFromItsRowCorner`, `WatchHomeTests.testSettingsShowsTheAccountTheServerAndThePhone` | not run / pass |
| `WatchSettingsView` | Watch/Views/OnWatchViews.swift:447 | `WatchHomeTests.testSettingsShowsTheAccountTheServerAndThePhone`, `WatchHomeTests.testSettingsSignedOut`, `WatchHomeTests.testSyncNowRunsWithNothingToSync` | not run |
| `SourceSwitch` | Watch/Views/PhoneRemoteViews.swift:53 | `WatchHomeTests.testTheSwitchShowsThePhonesSideAndBack`, `WatchHomeTests.testTheChoiceOfSideIsRemembered` | not run |
| `PhoneNowPlayingRow` | Watch/Views/PhoneRemoteViews.swift:88 | drawn on its screen in the UI tests | via its parent screen |
| `PhoneArtwork` | Watch/Views/PhoneRemoteViews.swift:112 | drawn on its screen in the UI tests | via its parent screen |
| `PhoneIdleRow` | Watch/Views/PhoneRemoteViews.swift:140 | `WatchHomeTests.testTheSwitchShowsThePhonesSideAndBack` | not run |
| `PhonePlayerScreen` | Watch/Views/PhoneRemoteViews.swift:181 | drawn on its screen in the UI tests | via its parent screen |
| `PhoneVolumePopup` | Watch/Views/PhoneRemoteViews.swift:375 | drawn on its screen in the UI tests | via its parent screen |
| `CompanionCrownVolume` | Watch/Views/PhoneRemoteViews.swift:420 | drawn on its screen in the UI tests | via its parent screen |
| `AquariumWatchWidgets` | WatchWidgets/WatchWidgets.swift:11 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |
| `ListeningProvider` | WatchWidgets/WatchWidgets.swift:22 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |
| `ListeningWidget` | WatchWidgets/WatchWidgets.swift:39 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |
| `ListeningWidgetView` | WatchWidgets/WatchWidgets.swift:51 | drawn by the system on a face: MANUAL.md §5; the snapshot it reads is unit-tested (WatchWidgetSnapshotTests) and its tap URLs (WatchActionsTests) | manual |

## Totals

Functions listed: 579. Reached by a unit test: 478; by UI tests only: 25;
manual (real hardware or the system's UI): 69; reached by nothing: 7.
