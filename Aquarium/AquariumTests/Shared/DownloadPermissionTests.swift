//  What the menus and pages ask of the downloads before they offer one:
//
//  - whether the account may download at all (the server's "allow media
//    downloads" switch), and that nothing is asked of the server when it
//    may not;
//  - whether a title is already here under the id it had when it was
//    downloaded;
//  - where a downloaded copy resumes when the page shows a later place;
//  - what a Whole Series is made of when one season won't list, and what a
//    series' count is made of once a new episode has arrived;
//  - what deleting the copy that is playing does to the player and to the
//    server's record of where it was left.
//
//  Signed in to the stub server. See Support/DownloadHarness.swift.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadPermissionTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private let minute: Int64 = 600_000_000

    override func setUp() async throws {
        try await super.setUp()
        StubURLProtocol.stub("/Items", json: #"{"Items":[]}"#)
        for path in ["/Sessions/Playing", "/Sessions/Playing/Progress", "/Sessions/Playing/Stopped"] {
            StubURLProtocol.stub(path, method: "POST", status: 204)
        }
        manager.setPaused(true)
    }

    override func tearDown() async throws {
        if TestRuntime.isUITest {
            TranscodeTestHook.staged = nil
            TranscodeAccess.shared.forgetForTests()
            DownloadSizes.shared.forget()
            let player = PlayerModel.shared
            if player.isActive { await player.stop(reason: "test over", tellServer: false).value }
        }
        try await super.tearDown()
    }

    /// The server says this account may not download.
    private func refuseDownloads() async {
        TranscodeTestHook.staged = TranscodeTestHook.withoutDownloads
        await TranscodeAccess.shared.refresh(force: true)
        XCTAssertFalse(manager.mayDownload)
    }

    private func asked(_ path: String) -> Bool {
        StubURLProtocol.requests.contains { $0.url?.path == path }
    }

    private var stops: [(id: String, ticks: Int64)] {
        StubURLProtocol.requests.compactMap { request in
            guard request.httpMethod == "POST", request.url?.path == "/Sessions/Playing/Stopped",
                  let body = StubURLProtocol.jsonBody(of: request), let id = body["ItemId"] as? String
            else { return nil }
            return (id, (body["PositionTicks"] as? NSNumber)?.int64Value ?? 0)
        }
    }

    // MARK: The account's right to download

    func testWhichRightEachKindOfDownloadNeeds() {
        var rights = TranscodeRights.all
        XCTAssertNil(rights.downloadRefusal(original: true))
        XCTAssertNil(rights.downloadRefusal(original: false))

        // Video conversion refused: the file as it is still comes down.
        rights.video = false
        XCTAssertNil(rights.downloadRefusal(original: true))
        XCTAssertEqual(rights.downloadRefusal(original: false), TranscodeRights.unavailable)

        // Downloading refused: neither does, whatever else is allowed, and
        // it is said as that and not as a conversion the server won't make.
        rights = .all
        rights.downloads = false
        XCTAssertEqual(rights.downloadRefusal(original: true), TranscodeRights.downloadUnavailable)
        XCTAssertEqual(rights.downloadRefusal(original: false), TranscodeRights.downloadUnavailable)
        XCTAssertFalse(rights.originalDownloads)
        XCTAssertFalse(rights.convertedDownloads)
    }

    func testAnAccountThatMayNotDownloadQueuesNothingAndAsksTheServerNothing() async {
        await refuseDownloads()
        manager.setPaused(false)
        let one = film(newId()), two = film(newId())

        XCTAssertFalse(manager.enqueue(item: one, quality: original))
        XCTAssertFalse(manager.enqueue(item: one, quality: p720))
        let batch = manager.enqueue(items: [one, two], quality: original)
        XCTAssertEqual(batch.queued, 0)
        XCTAssertEqual(batch.skipped, 0, "refused, not already here")
        await letCallbacksLand()

        XCTAssertTrue(queued.isEmpty)
        XCTAssertNil(manager.record(for: one.Id))
        for id in [one.Id, two.Id] {
            XCTAssertFalse(asked("/Items/\(id)"), "the server was asked about a download that was refused")
            XCTAssertFalse(asked("/Items/\(id)/Download"))
            XCTAssertFalse(asked("/Items/\(id)/PlaybackInfo"))
        }
    }

    func testAnAccountThatMayNotDownloadCannotStartOneAgainAtAnotherQuality() async {
        let one = film(newId())
        XCTAssertTrue(manager.enqueue(item: one, quality: original))
        await refuseDownloads()
        XCTAssertFalse(manager.restart(item: one, quality: p720))
        XCTAssertEqual(manager.restart(items: [one], quality: p720).restarted, 0)
        XCTAssertEqual(queued, [one.Id], "what was asked for while it was allowed is left as it was")
    }

    func testTheRightComesBackWithTheServersAnswer() async {
        await refuseDownloads()
        TranscodeTestHook.staged = .all
        await TranscodeAccess.shared.refresh(force: true)
        XCTAssertTrue(manager.mayDownload)
        XCTAssertTrue(manager.enqueue(item: film(newId()), quality: original))
    }

    func testDownloadAllMusicIsRefusedBeforeTheLibraryIsRead() async {
        await refuseDownloads()
        let before = StubURLProtocol.requests.count
        guard case .say(let text, let tone) = await AllMusicPlan.make(onProgress: { _, _ in }) else {
            return XCTFail("offered a plan to an account that may not download")
        }
        XCTAssertEqual(text, DownloadManager.refusedNote)
        XCTAssertEqual(tone, .error)
        XCTAssertEqual(StubURLProtocol.requests.count, before, "the music library was read for nothing")
    }

    func testTheShortcutSaysHowADownloadItQueuedStands() {
        typealias Intent = DownloadIntent
        XCTAssertEqual(Intent.standing(handedOver: true, paused: false, waitingForWiFi: false, inFront: true), .running)
        XCTAssertEqual(Intent.standing(handedOver: true, paused: false, waitingForWiFi: false, inFront: false), .startedBehind)
        XCTAssertEqual(Intent.standing(handedOver: false, paused: false, waitingForWiFi: false, inFront: false), .waitsForTheApp)
        XCTAssertEqual(Intent.standing(handedOver: false, paused: true, waitingForWiFi: true, inFront: true), .paused)
        XCTAssertEqual(Intent.standing(handedOver: false, paused: false, waitingForWiFi: true, inFront: true), .waitingForWiFi)

        let q = original
        XCTAssertEqual(Intent.queuedDialog("Film", asked: q, used: q, standing: .running), "Queued Film.")
        XCTAssertTrue(Intent.queuedDialog("Film", asked: q, used: q, standing: .waitsForTheApp)
            .hasSuffix("It starts when Aquarium is next opened."))
        XCTAssertTrue(Intent.queuedDialog("Film", asked: q, used: q, standing: .startedBehind)
            .contains("iOS may hold it until Aquarium is next opened"))
        XCTAssertTrue(Intent.queuedDialog("Film", asked: q, used: q, standing: .paused).contains("paused"))
        XCTAssertTrue(Intent.queuedDialog("Film", asked: q, used: q, standing: .waitingForWiFi).contains("Wi-Fi"))
        // Both things at once: the quality that was not to be had, and the wait.
        let both = Intent.queuedDialog("Film", asked: p720, used: q, standing: .waitsForTheApp)
        XCTAssertTrue(both.contains(TranscodeRights.unavailable))
        XCTAssertTrue(both.hasSuffix("It starts when Aquarium is next opened."))
    }

    func testAShortcutsWaitEndsWhenATransferIsInTheSystemsHandsOrCannotBe() async {
        // Paused: nothing will be handed over, and it says so at once.
        let waiting = film(newId())
        XCTAssertTrue(manager.enqueue(item: waiting, quality: original))
        let began = Date()
        let handed = await manager.waitUntilHandedOver([waiting.Id], atMost: 5)
        XCTAssertFalse(handed)
        XCTAssertLessThan(Date().timeIntervalSince(began), 2, "waited out the clock on a paused queue")

        // Already here counts as done.
        let here = newId()
        seed(here, .complete)
        let done = await manager.waitUntilHandedOver([here], atMost: 5)
        XCTAssertTrue(done)
    }

    // MARK: Already here under an older id

    func testAnEpisodeTheServerGaveANewIdIsStillSeenAsDownloaded() {
        let old = newId()
        seedEpisode(old, seriesId: "show1", season: 2, number: 4) { $0.ownerUserId = ClientStub.userId }
        let renamed = episodeItem(newId(), seriesId: "show1", season: 2, number: 4)

        XCTAssertNil(manager.status(of: renamed.Id), "by id it is unknown, which is what the menus used to ask")
        XCTAssertEqual(manager.status(matching: renamed), .complete)
        XCTAssertEqual(manager.downloadedId(matching: renamed), old, "and Delete Download deletes the copy that is here")

        // Not a neighbour, and not another show's S2E4.
        XCTAssertNil(manager.status(matching: episodeItem(newId(), seriesId: "show1", season: 2, number: 5)))
        XCTAssertNil(manager.status(matching: episodeItem(newId(), seriesId: "show2", season: 2, number: 4)))
    }

    func testAFilmTheServerGaveANewIdIsMatchedByNameAndLength() {
        let old = newId()
        seed(old, .complete, name: "Heat") {
            $0.ownerUserId = ClientStub.userId
            $0.runTimeTicks = 100 * self.minute
        }
        XCTAssertEqual(manager.status(matching: film(newId(), name: "Heat", minutes: 100)), .complete)
        XCTAssertNil(manager.status(matching: film(newId(), name: "Heat", minutes: 131)), "a remake is another film")
        XCTAssertNil(manager.status(matching: film(newId(), name: "Other", minutes: 100)))
    }

    func testTheMatchFollowsTheDownloadsAsTheyComeAndGo() {
        let renamed = episodeItem(newId(), seriesId: "show1", season: 1, number: 1)
        XCTAssertNil(manager.status(matching: renamed))
        let old = newId()
        seedEpisode(old, seriesId: "show1", season: 1, number: 1) { $0.ownerUserId = ClientStub.userId }
        XCTAssertEqual(manager.status(matching: renamed), .complete)
        manager.delete(old)
        XCTAssertNil(manager.status(matching: renamed))
        XCTAssertNil(manager.downloadedId(matching: renamed))
    }

    func testAnItemsOwnStateComesBeforeAnyMatch() {
        let old = newId(), renamed = episodeItem(newId(), seriesId: "show1", season: 1, number: 1)
        seedEpisode(old, seriesId: "show1", season: 1, number: 1) { $0.ownerUserId = ClientStub.userId }
        seedEpisode(renamed.Id, .downloading, seriesId: "show1", season: 1, number: 1)
        XCTAssertEqual(manager.status(matching: renamed), .downloading)
        XCTAssertNil(manager.downloadedId(matching: renamed), "its own download has not finished")
    }

    // MARK: Where a downloaded copy resumes

    private func shown(_ id: String, at ticks: Int64, played date: Date?) -> BaseItem {
        let stamp = date.map { #","LastPlayedDate":"\#(ISO8601DateFormatter().string(from: $0))""# } ?? ""
        return item("""
        {"Id":"\(id)","Name":"Film","Type":"Movie","RunTimeTicks":\(100 * minute),
         "UserData":{"PlaybackPositionTicks":\(ticks),"Played":false\(stamp)}}
        """)
    }

    private func here(_ id: String, at ticks: Int64, changed: Date?, synced: Bool = true) -> DownloadRecord {
        seed(id, .complete) {
            $0.ownerUserId = ClientStub.userId
            $0.runTimeTicks = 100 * self.minute
            $0.positionTicks = ticks
            $0.progressChangedAt = changed
            $0.progressSynced = synced
        }
    }

    func testAPlaceTheServerHasFromLaterThanTheRecordsIsWhereItResumes() throws {
        let id = newId()
        let record = here(id, at: 10 * minute, changed: Date().addingTimeInterval(-3600))
        let page = shown(id, at: 40 * minute, played: Date().addingTimeInterval(-60))
        XCTAssertEqual(manager.resumeSeconds(of: record, asShownBy: page), 40 * 60, accuracy: 1)
        let kept = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(kept.positionTicks, 40 * minute, "and the record is brought up to date with it")
        XCTAssertTrue(kept.progressSynced, "it is the server's own word: nothing to send back")
    }

    func testAPlaceLeftHereSinceIsNotOverwrittenByAnOlderOneOnThePage() {
        let id = newId()
        // Watched here a minute ago, not yet sent; the page's item is from an hour back.
        let record = here(id, at: 50 * minute, changed: Date().addingTimeInterval(-60), synced: false)
        let page = shown(id, at: 5 * minute, played: Date().addingTimeInterval(-3600))
        XCTAssertEqual(manager.resumeSeconds(of: record, asShownBy: page), 50 * 60, accuracy: 1)
        XCTAssertEqual(manager.record(for: id)?.progressSynced, false, "still owed to the server")
    }

    func testAPageThatSaysNothingOfWhenItWasPlayedChangesNothing() {
        let id = newId()
        let record = here(id, at: 10 * minute, changed: nil)
        XCTAssertEqual(manager.resumeSeconds(of: record, asShownBy: shown(id, at: 40 * minute, played: nil)), 10 * 60, accuracy: 1)
    }

    func testWhatTheServerSaidLastIsNotUndoneByAnOlderPage() async {
        let id = newId()
        let record = here(id, at: 10 * minute, changed: nil)
        // The refresh brought the record to 30 minutes, played a minute ago.
        manager.applyServerState(itemId: id, positionTicks: 30 * minute, played: false, playedAt: Date().addingTimeInterval(-60))
        // A page drawn from the library copy, from before that.
        let stale = shown(id, at: 20 * minute, played: Date().addingTimeInterval(-7200))
        XCTAssertEqual(manager.resumeSeconds(of: record, asShownBy: stale), 30 * 60, accuracy: 1)
    }

    // MARK: Whole Series

    private func season(_ n: Int) -> BaseItem {
        item(#"{"Id":"season\#(n)","Name":"Season \#(n)","Type":"Season","IndexNumber":\#(n)}"#)
    }

    func testASeasonThatWillNotListIsNamedAndTheRestIsGathered() async {
        let seasons = [season(1), season(2), season(3)]
        let gathered = await DownloadBatch.gather(seasons) { season in
            season.Id == "season2" ? nil : [self.episodeItem(self.newId(), season: season.IndexNumber ?? 0, number: 1)]
        }
        XCTAssertEqual(gathered.episodes.count, 2)
        XCTAssertEqual(gathered.missed, ["Season 2"])
        XCTAssertEqual(gathered.missedNote, "Season 2 couldn't be loaded and was not added. Try again in a moment.")
    }

    func testASeasonWithNothingInItIsNotAFailure() async {
        let gathered = await DownloadBatch.gather([season(1), season(2)]) { season in
            season.Id == "season2" ? [] : [self.episodeItem(self.newId(), number: 1)]
        }
        XCTAssertEqual(gathered.episodes.count, 1)
        XCTAssertTrue(gathered.missed.isEmpty)
        XCTAssertNil(gathered.missedNote)
    }

    func testHowTheSeasonsLeftOutAreNamed() {
        XCTAssertNil(DownloadBatch.missedNote([]))
        XCTAssertEqual(DownloadBatch.missedNote(["Season 1", "Specials"]),
                       "Season 1 and Specials couldn't be loaded and were not added. Try again in a moment.")
        XCTAssertEqual(DownloadBatch.missedNote(["A", "B", "C"]),
                       "A, B and C couldn't be loaded and were not added. Try again in a moment.")
        XCTAssertEqual(DownloadBatch.missedNote(["A", "B", "C", "D", "E"]),
                       "A, B and 3 more seasons couldn't be loaded and were not added. Try again in a moment.")
    }

    func testASeasonsEpisodesAreAskedOfTheServerNotReadFromTheDevicesCopy() async throws {
        let fresh = episodeItem(newId(), seriesId: "show9", season: 1, number: 9)
        let body = String(data: try JSONEncoder().encode(fresh), encoding: .utf8) ?? "{}"
        StubURLProtocol.stub("/Shows/show9/Episodes", json: #"{"Items":[\#(body)]}"#)
        let found = await DownloadBatch.episodes(seriesId: "show9", seasonId: "season1")
        XCTAssertEqual(found?.map(\.Id), [fresh.Id])
        XCTAssertTrue(asked("/Shows/show9/Episodes"))
    }

    func testASeasonNeitherTheServerNorTheDeviceCanListIsSaidToHaveFailed() async {
        StubURLProtocol.stub("/Shows/show8/Episodes", status: 500)
        let found = await DownloadBatch.episodes(seriesId: "show8", seasonId: "season1")
        XCTAssertNil(found, "an empty list here would have read as a season with nothing in it")
    }

    // MARK: A series' count

    func testASeriesCountTakesInAnEpisodeThatArrivedSinceItWasLastCounted() async {
        let sizes = DownloadSizes.shared
        let first = (1...8).map { episodeItem(newId(), number: $0) }
        let ninth = episodeItem(newId(), number: 9)
        await sizes.warm("series-x") { first }
        XCTAssertEqual(sizes.items(of: "series-x")?.count, 8)

        // As it was: asked again, it kept what it had, so the menu went on
        // saying all eight were downloaded.
        await sizes.warm("series-x") { first + [ninth] }
        XCTAssertEqual(sizes.items(of: "series-x")?.count, 8, "an unasked refetch is still skipped")

        // The page loaded its members anew.
        await sizes.warm("series-x", again: true) { first + [ninth] }
        XCTAssertEqual(sizes.items(of: "series-x")?.map(\.Id), (first + [ninth]).map(\.Id))
    }

    func testARefetchThatFailsLeavesTheCountAsItWas() async {
        let sizes = DownloadSizes.shared
        let first = (1...3).map { episodeItem(newId(), number: $0) }
        await sizes.warm("series-y") { first }
        await sizes.warm("series-y", again: true) { [] }
        XCTAssertEqual(sizes.items(of: "series-y")?.count, 3)
    }

    func testTheCountsAreForgottenWhenTheAccountChanges() async {
        let sizes = DownloadSizes.shared
        await sizes.warm("series-z") { [self.episodeItem(self.newId(), number: 1)] }
        XCTAssertNotNil(sizes.items(of: "series-z"))

        var other = try? XCTUnwrap(prefs.session)
        other?.userId = "fedcba9876543210fedcba9876543210"
        prefs.session = other
        await waitUntil("the counts of the account that left are dropped") { sizes.items(of: "series-z") == nil }
    }

    func testAnAnswerForAnAccountThatHasGoneIsNotKept() async {
        let sizes = DownloadSizes.shared
        let prefs = self.prefs
        let one = episodeItem(newId(), number: 1)
        await sizes.warm("series-w", again: true) {
            var other = prefs.session
            other?.userId = "fedcba9876543210fedcba9876543210"
            prefs.session = other
            // Long enough for the change to have been seen.
            for _ in 0..<10 { try? await Task.sleep(for: .milliseconds(20)) }
            return [one]
        }
        XCTAssertNil(sizes.items(of: "series-w"))
    }

    // MARK: Deleting the copy that is playing

    /// The player as it stands part-way through a downloaded film.
    private func playing(_ id: String, at seconds: Double, heardByServer: Bool) async -> OfflineProgress.Session {
        let session = OfflineProgress.Session(itemId: id)
        if heardByServer {
            manager.noteProgress(itemId: id, positionSeconds: 60)
            await OfflineProgress.push(session, paused: false)
            XCTAssertTrue(session.started)
        }
        let player = PlayerModel.shared
        player.isActive = true
        player.isLocal = true
        player.localRecordId = id
        player.localSession = session
        player.position = seconds
        return session
    }

    func testDeletingTheFilmThatIsPlayingClosesThePlayerAndTellsTheServerWhereItWasLeft() async {
        let id = newId()
        seed(id, .complete) {
            $0.ownerUserId = ClientStub.userId
            $0.runTimeTicks = 100 * self.minute
        }
        _ = await playing(id, at: 25 * 60, heardByServer: true)

        manager.delete(id)

        XCTAssertNil(manager.record(for: id))
        await waitUntil("the player closed") { !PlayerModel.shared.isActive }
        await waitUntil("the server was told where it stopped") { self.stops.contains { $0.id == id } }
        await letCallbacksLand()
        XCTAssertEqual(stops.filter { $0.id == id }.map(\.ticks), [25 * minute], "told once, with where it had got to")
        XCTAssertFalse(manager.owedProgress.contains { $0.itemId == id }, "nothing left owing once the server has it")
        XCTAssertNil(PlayerModel.shared.localRecordId)
    }

    func testAPlaceTheServerNeverHeardOfIsStillOwedWhenThePlayingCopyIsDeleted() async {
        // Started with no server in reach: no start report ever went.
        let id = newId()
        seed(id, .complete) {
            $0.ownerUserId = ClientStub.userId
            $0.runTimeTicks = 100 * self.minute
        }
        _ = await playing(id, at: 12 * 60, heardByServer: false)

        manager.delete(id)

        await waitUntil("the player closed") { !PlayerModel.shared.isActive }
        // Owed from the moment of the delete, and sent by the sync that follows.
        await waitUntil("the place was sent or is owed") {
            self.manager.owedProgress.contains { $0.itemId == id && $0.positionTicks == 12 * self.minute }
                || self.stops.contains { $0.id == id && $0.ticks == 12 * self.minute }
        }
    }

    func testDeletingADownloadThatIsNotThePlayingOneLeavesThePlayerAlone() async {
        let playingId = newId(), other = newId()
        seed(playingId, .complete) { $0.ownerUserId = ClientStub.userId }
        seed(other, .complete) { $0.ownerUserId = ClientStub.userId }
        _ = await playing(playingId, at: 60, heardByServer: false)
        manager.delete(other)
        await letCallbacksLand()
        XCTAssertTrue(PlayerModel.shared.isActive)
        XCTAssertEqual(PlayerModel.shared.localRecordId, playingId)
    }

    // MARK: A transfer that has fetched nothing yet

    func testATransferRowSaysWhyAStreamAtNothingIsNotStuck() {
        var stream = record(newId(), .downloading) { $0.transport = .hls }
        XCTAssertEqual(TransferWaitNote.text(for: stream, waitingItsTurn: false), TransferWaitNote.encoding)
        XCTAssertEqual(TransferWaitNote.text(for: stream, waitingItsTurn: true), TransferWaitNote.itsTurn)

        // Under way: no note. By bytes too, since after a relaunch the share
        // loaded reads nothing while the package is nearly whole.
        stream.receivedBytes = 40 << 20
        XCTAssertNil(TransferWaitNote.text(for: stream, waitingItsTurn: true))
        stream.receivedBytes = 0
        stream.loadedFraction = 0.2
        XCTAssertNil(TransferWaitNote.text(for: stream, waitingItsTurn: false))

        // A plain file is never waiting on an encode.
        let file = record(newId(), .downloading) { $0.transport = .file }
        XCTAssertNil(TransferWaitNote.text(for: file, waitingItsTurn: true))
    }

    #if os(macOS)
    // MARK: Show in Finder

    func testShowInFinderMakesNoFolderForWhatIsNotOnDisk() {
        let gone = newId()
        XCTAssertFalse(folderExists(gone))
        XCTAssertTrue(manager.revealTargets(itemIds: [gone]).isEmpty)
        XCTAssertFalse(folderExists(gone), "asking where it is made an empty folder, read as a download at the next launch")
    }

    func testShowInFinderPointsAtTheFolderOfADownloadWithNoFileYet() {
        let id = newId()
        seed(id, .downloading)
        XCTAssertEqual(manager.revealTargets(itemIds: [id]).map(\.lastPathComponent), [DownloadManager.folderPath(for: id).lastPathComponent])
    }
    #endif
}
#endif
