//  The catch-up of what goes beside a finished download (`DownloadSidecars`):
//  its subtitles, soundtrack list, skip markers and description, for one
//  that finished with the server out of reach — the usual end of a season
//  left downloading in the background. Only the server's own word ends the
//  job. Signed in to the stub server; every answer is `StubURLProtocol`'s.
//  See Support/DownloadHarness.swift.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadSidecarCatchUpTests: DownloadTestCase {
    override var signedIn: Bool { true }

    override func setUp() async throws {
        try await super.setUp()
        DownloadSidecars.resetForTests()
    }

    override func tearDown() async throws {
        await untilNoPassIsRunning()
        DownloadSidecars.resetForTests()
        try await super.tearDown()
    }

    // MARK: The server's side

    private nonisolated static let streams = """
    {"Index":0,"Type":"Video","Codec":"h264"},
    {"Index":1,"Type":"Audio","Codec":"aac","Language":"eng","DisplayTitle":"English AAC"},
    {"Index":2,"Type":"Subtitle","Codec":"subrip","Language":"eng","DisplayTitle":"English","IsDefault":true},
    {"Index":3,"Type":"Subtitle","Codec":"subrip","Language":"fra","DisplayTitle":"Français"}
    """

    private func itemJSON(_ id: String, streams: String = DownloadSidecarCatchUpTests.streams) -> String {
        """
        {"Id":"\(id)","Name":"Episode","Type":"Episode","Overview":"What happens.",
         "MediaSources":[{"Id":"src","Container":"mkv","DefaultSubtitleStreamIndex":2,"MediaStreams":[\(streams)]}]}
        """
    }

    private func subtitle(_ index: Int, of id: String) -> String {
        "/Videos/\(id)/src/Subtitles/\(index)/0/Stream.srt"
    }

    private static let markers = #"{"Items":[{"Type":"Intro","StartTicks":100000000,"EndTicks":400000000}]}"#

    /// The server as it is when all is well: the item, both subtitles, an intro.
    private func serverAnswers(for id: String, markers: String = DownloadSidecarCatchUpTests.markers) {
        StubURLProtocol.stub("/Items/\(id)", json: itemJSON(id))
        for index in [2, 3] {
            StubURLProtocol.stub(subtitle(index, of: id), .init(body: Data("subtitle \(index)".utf8)))
        }
        StubURLProtocol.stub("/MediaSegments/\(id)", json: markers)
    }

    /// The line down: no answer to anything about `id`.
    private func serverOutOfReach(for id: String, _ code: URLError.Code = .notConnectedToInternet) {
        for path in ["/Items/\(id)", subtitle(2, of: id), subtitle(3, of: id), "/MediaSegments/\(id)"] {
            StubURLProtocol.stub(path, .init(error: code))
        }
    }

    private func requests(to path: String) -> Int {
        StubURLProtocol.requests.filter { $0.url?.path == path }.count
    }

    private func requests(about id: String) -> Int {
        StubURLProtocol.requests.filter { $0.url?.path.contains(id) == true }.count
    }

    // MARK: The device's side

    /// A finished episode's folder, downloaded by the account signed in.
    @discardableResult
    private func finished(_ id: String, _ configure: (inout DownloadRecord) -> Void = { _ in }) -> URL {
        seed(id, .complete, type: "Episode") {
            $0.ownerUserId = ClientStub.userId
            configure(&$0)
        }
        return DownloadManager.folder(for: id)
    }

    private func isWhole(_ folder: URL) -> Bool { !DownloadSidecars.wants(in: folder).any }

    /// The app's own sweeps (coming forward, the server answering) run in
    /// the host beside the test; a pass of the test's own waits its turn.
    private func untilNoPassIsRunning() async {
        let deadline = Date().addingTimeInterval(5)
        while DownloadSidecars.isSweepingForTests, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @discardableResult
    private func catchUp() async -> Int {
        await untilNoPassIsRunning()
        return await DownloadSidecars.catchUp()
    }

    /// Time passes: past any wait the catch-up or a download is sitting out.
    private func later(_ seconds: TimeInterval) {
        let moved = DownloadSidecars.now().addingTimeInterval(seconds)
        DownloadSidecars.now = { moved }
    }

    // MARK: Finished out of reach, caught up later

    func testADownloadThatFinishedOutOfReachGetsItsFilesAtTheNextCatchUp() async throws {
        let id = newId()
        let folder = finished(id)
        serverOutOfReach(for: id)

        // The finish itself, with no server to ask.
        await DownloadSidecars.fetchAfterFinish(id)
        XCTAssertNil(DownloadSubtitles.index(in: folder), "nothing learned, nothing written")
        XCTAssertTrue(DownloadSegments.local(in: folder).isEmpty)
        XCTAssertNil(DownloadItemInfo.local(in: folder))
        XCTAssertFalse(DownloadAudioList.exists(in: folder))
        XCTAssertEqual(DownloadSidecars.wants(in: folder),
                       .init(subtitles: true, audioList: true, segments: true, info: true))

        // The server back, as the app hears of it.
        serverAnswers(for: id)
        manager.connectivityChanged(online: true)
        await waitUntil("the catch-up has made \(id) whole") { self.isWhole(folder) }

        let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertTrue(index.complete)
        XCTAssertEqual(DownloadSubtitles.local(in: folder).map(\.fileName), ["subtitle-2.eng.srt", "subtitle-3.fra.srt"])
        XCTAssertEqual(DownloadSegments.local(in: folder).map(\.type), ["Intro"])
        XCTAssertEqual(DownloadItemInfo.local(in: folder)?.Overview, "What happens.")
        XCTAssertTrue(DownloadAudioList.exists(in: folder))
    }

    func testComingForwardCatchesUpToo() async throws {
        let id = newId()
        let folder = finished(id)
        serverAnswers(for: id)
        manager.appBecameActive()
        await waitUntil("coming forward has made \(id) whole") { self.isWhole(folder) }
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1, "one look-up serves the subtitles, the soundtracks and the description")
    }

    func testAFinishedTransferFetchesItsFilesBeforeItIsLetGo() async throws {
        // A whole film AVFoundation won't open is kept for mpv: the one way a
        // video's finish can be driven here without a real film to hand.
        try XCTSkipUnless(PlayerModel.mpvAvailable, "needs mpv to keep a file AVFoundation refuses")
        let id = newId()
        let junk = Data(repeating: 0x5A, count: 4_096)
        seed(id, .downloading, type: "Movie", name: "Film") {
            $0.fileName = "Film.mp4"
            $0.estimatedBytes = Int64(junk.count)
            $0.ownerUserId = ClientStub.userId
        }
        serverAnswers(for: id)
        StubURLProtocol.stub("/files/\(id)", .init(headers: ["Content-Type": "application/octet-stream"], body: junk))
        run(for: id, path: "/files/\(id)")
        let folder = DownloadManager.folderPath(for: id)
        await waitUntil("the finished film has what goes beside it") {
            self.manager.record(for: id)?.status == .complete && self.isWhole(folder)
        }
        XCTAssertEqual(DownloadSubtitles.local(in: folder).count, 2)
        XCTAssertEqual(DownloadSegments.local(in: folder).count, 1)
        XCTAssertNotNil(DownloadItemInfo.local(in: folder))
    }

    // MARK: Only an answer counts

    func testThreeFailuresOfTheLineMarkNothingDoneAndALaterAnswerDoes() async throws {
        let id = newId()
        let folder = finished(id)
        // The item is described, then the line gives out under the subtitles.
        serverAnswers(for: id)
        for index in [2, 3] { StubURLProtocol.stub(subtitle(index, of: id), .init(error: .timedOut)) }
        StubURLProtocol.stub("/MediaSegments/\(id)", .init(error: .timedOut))

        for go in 1...3 {
            later(2 * 3600)
            let asked = await catchUp()
            XCTAssertEqual(asked, 1, "go \(go)")
            let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
            XCTAssertFalse(index.complete, "go \(go): a time-out is not the server's answer")
            XCTAssertEqual(index.attempts, 0, "go \(go): and does not count towards giving up")
            XCTAssertTrue(index.entries.isEmpty)
            XCTAssertTrue(DownloadSidecars.wants(in: folder).segments)
            XCTAssertNil(DownloadSidecars.note(in: folder)?.retryAfter, "the line's fault is not held against the download")
        }
        XCTAssertEqual(requests(to: subtitle(2, of: id)), 3)
        XCTAssertEqual(requests(to: subtitle(3, of: id)), 0, "the rest wait rather than each time out in turn")

        // The same with the item itself out of reach.
        serverOutOfReach(for: id)
        for _ in 1...3 {
            later(2 * 3600)
            await catchUp()
        }
        XCTAssertFalse(try XCTUnwrap(DownloadSubtitles.index(in: folder)).complete)
        XCTAssertNotEqual(DownloadSidecars.note(in: folder)?.gone, true)

        serverAnswers(for: id)
        later(2 * 3600)
        await catchUp()
        XCTAssertTrue(isWhole(folder))
        XCTAssertEqual(DownloadSubtitles.local(in: folder).count, 2)
        XCTAssertEqual(DownloadSegments.local(in: folder).count, 1)
    }

    func testAPassStopsAtTheFirstDownloadTheServerDoesNotAnswerForAndWaits() async {
        let first = newId(), second = newId()
        finished(first) { $0.createdAt = Date(timeIntervalSince1970: 1_000) }
        let other = finished(second) { $0.createdAt = Date(timeIntervalSince1970: 2_000) }
        serverOutOfReach(for: first)
        serverAnswers(for: second)

        let asked = await catchUp()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(requests(about: second), 0, "a server that is away is not asked about each download in turn")
        XCTAssertTrue(DownloadSidecars.isWaitingOutTheServerForTests)

        // Coming forward a moment later asks nothing.
        let again = await catchUp()
        XCTAssertEqual(again, 0)
        manager.appBecameActive()
        await letCallbacksLand()
        XCTAssertEqual(requests(to: "/Items/\(first)"), 1)

        // The server answering the app again ends the wait.
        serverAnswers(for: first)
        manager.connectivityChanged(online: true)
        await waitUntil("both are whole") { self.isWhole(other) && self.isWhole(DownloadManager.folderPath(for: first)) }
    }

    func testAServerInTroubleIsAskedAgainFurtherApartAndNeverCountedAsAnAnswer() async throws {
        let id = newId()
        let folder = finished(id)
        StubURLProtocol.stub("/Items/\(id)", status: 503)

        await catchUp()
        var note = try XCTUnwrap(DownloadSidecars.note(in: folder))
        XCTAssertEqual(note.failures, 1)
        XCTAssertFalse(note.gone)
        let firstWait = try XCTUnwrap(note.retryAfter).timeIntervalSince(DownloadSidecars.now())
        XCTAssertEqual(firstWait, 900, accuracy: 1)

        // The pass's own wait over, the download's is not: it is passed by.
        later(600)
        let passedBy = await catchUp()
        XCTAssertEqual(passedBy, 0)
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)
        // Nor does the server answering the app again clear it.
        manager.connectivityChanged(online: true)
        await letCallbacksLand()
        await untilNoPassIsRunning()
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)

        later(600)
        await catchUp()
        XCTAssertEqual(requests(to: "/Items/\(id)"), 2)
        note = try XCTUnwrap(DownloadSidecars.note(in: folder))
        XCTAssertEqual(note.failures, 2)
        XCTAssertEqual(try XCTUnwrap(note.retryAfter).timeIntervalSince(DownloadSidecars.now()), 1_800, accuracy: 1)
        XCTAssertEqual(DownloadSidecars.delay(afterFailures: 40), 24 * 3600, "a day at most")

        serverAnswers(for: id)
        later(24 * 3600)
        await catchUp()
        XCTAssertTrue(isWhole(folder))
        XCTAssertEqual(DownloadSidecars.note(in: folder)?.failures, 0)
        XCTAssertNil(DownloadSidecars.note(in: folder)?.retryAfter)
    }

    func testASubtitleTheServerIsInTroubleOverIsNeverGivenUpOnButWaits() async throws {
        let id = newId()
        let folder = finished(id)
        serverAnswers(for: id)
        StubURLProtocol.stub(subtitle(3, of: id), status: 500)

        for go in 1...4 {
            await catchUp()
            let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
            XCTAssertFalse(index.complete, "go \(go)")
            XCTAssertEqual(index.attempts, 0)
            XCTAssertEqual(index.faults, go)
            XCTAssertEqual(index.entries.map(\.index), [2], "the rest are still worth having")
            // Within its wait neither the catch-up nor a play asks again.
            let before = requests(about: id)
            await catchUp()
            await DownloadSubtitles.fetch(itemId: id, into: folder)
            XCTAssertEqual(requests(about: id), before, "go \(go)")
            later(25 * 3600)
        }
        StubURLProtocol.stub(subtitle(3, of: id), .init(body: Data("trois".utf8)))
        await catchUp()
        XCTAssertTrue(try XCTUnwrap(DownloadSubtitles.index(in: folder)).complete)
        XCTAssertTrue(isWhole(folder))
    }

    // MARK: The server's own "none"

    func testTheServersNoneEndsItAndItIsNotAskedAgain() async throws {
        let id = newId()
        let folder = finished(id)
        let pictureOnly = #"{"Index":0,"Type":"Video","Codec":"h264"},{"Index":4,"Type":"Subtitle","Codec":"pgssub"}"#
        StubURLProtocol.stub("/Items/\(id)", json: itemJSON(id, streams: pictureOnly))
        StubURLProtocol.stub("/MediaSegments/\(id)", json: #"{"Items":[]}"#)

        let asked = await catchUp()
        XCTAssertEqual(asked, 1)
        let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertTrue(index.complete)
        XCTAssertTrue(index.entries.isEmpty)
        XCTAssertTrue(DownloadSegments.local(in: folder).isEmpty)
        XCTAssertEqual(DownloadSidecars.note(in: folder)?.segmentsAsked, true, "no markers leaves no file to say they were asked for")
        XCTAssertTrue(isWhole(folder))

        let before = requests(about: id)
        let again = await catchUp()
        XCTAssertEqual(again, 0)
        // And at the next launch, with nothing remembered but the disk.
        DownloadSidecars.resetForTests()
        let afterRelaunch = await catchUp()
        XCTAssertEqual(afterRelaunch, 0)
        XCTAssertEqual(requests(about: id), before)
    }

    func testAnItemDescribedWithNoFileBehindItHasNothingToFetch() async {
        let id = newId()
        let folder = finished(id)
        StubURLProtocol.stub("/Items/\(id)", json: #"{"Id":"\#(id)","Name":"Episode","Type":"Episode"}"#)
        StubURLProtocol.stub("/MediaSegments/\(id)", json: #"{"Items":[]}"#)
        await catchUp()
        XCTAssertEqual(DownloadSidecars.note(in: folder)?.noStreams, true)
        XCTAssertNotNil(DownloadItemInfo.local(in: folder))
        XCTAssertTrue(isWhole(folder), "its answer, with nothing in it to fetch")
        DownloadSidecars.resetForTests()
        let again = await catchUp()
        XCTAssertEqual(again, 0)
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)
    }

    func testAServerWithNoMarkersToGiveIsAnAnswer() async {
        // Older than 10.10, or no plugin: "not found" for an item that is there.
        let id = newId()
        let folder = finished(id)
        serverAnswers(for: id)
        StubURLProtocol.stub("/MediaSegments/\(id)", status: 404)
        await catchUp()
        XCTAssertTrue(isWhole(folder))
        XCTAssertEqual(DownloadSidecars.note(in: folder)?.segmentsAsked, true)
    }

    func testAnItemTheServerNoLongerHasEndsItForTheAccountThatDownloadedIt() async throws {
        let id = newId()
        let folder = finished(id)
        // Nothing stubbed: the server answers 404 for the item.
        await catchUp()
        XCTAssertEqual(DownloadSidecars.note(in: folder)?.gone, true)
        XCTAssertTrue(isWhole(folder), "nothing more to ask")
        XCTAssertNil(DownloadSubtitles.index(in: folder))
        XCTAssertEqual(manager.record(for: id)?.status, .complete, "still here and still playable")

        DownloadSidecars.resetForTests()
        let again = await catchUp()
        XCTAssertEqual(again, 0)
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)
        XCTAssertEqual(requests(to: "/MediaSegments/\(id)"), 0)
    }

    // MARK: Whose it is, and where it came from

    func testAnItemHiddenFromAnotherAccountIsLeftForTheOneThatDownloadedIt() async throws {
        let id = newId()
        let folder = finished(id) { $0.ownerUserId = "someone-else" }
        // 404 for the account signed in: a library it is not let into.
        await catchUp()
        let note = try XCTUnwrap(DownloadSidecars.note(in: folder))
        XCTAssertFalse(note.gone, "not this account's to call finished")
        XCTAssertEqual(note.hiddenFrom, [ClientStub.userId])
        XCTAssertTrue(DownloadSidecars.wants(in: folder).any, "still wanted, by its owner")

        // Not asked again as this account.
        DownloadSidecars.resetForTests()
        await catchUp()
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)

        // The owner signed in again (the same stub account, made the owner).
        var owned = try XCTUnwrap(manager.record(for: id))
        owned.ownerUserId = ClientStub.userId
        manager.seedForTests(owned)
        serverAnswers(for: id)
        await catchUp()
        XCTAssertTrue(isWhole(folder))
        XCTAssertEqual(DownloadSubtitles.local(in: folder).count, 2)
    }

    func testAnotherAccountOnTheSameServerMayFetchWhatItCanSee() async {
        let id = newId()
        let folder = finished(id) { $0.ownerUserId = "someone-else" }
        serverAnswers(for: id)
        await catchUp()
        XCTAssertTrue(isWhole(folder), "the files are the device's; any account the server shows the item to may fetch them")
    }

    func testOnlyTheServerADownloadCameFromIsAskedAboutIt() async throws {
        let here = try XCTUnwrap(prefs.session)
        var away = here
        away.server = "http://elsewhere.invalid"
        away.userId = "away-user"
        away.serverId = "another-server"
        var housemate = here
        housemate.userId = "housemate"

        let mine = record(newId()) { $0.ownerUserId = here.userId }
        let theirs = record(newId()) { $0.ownerUserId = away.userId }
        let housemates = record(newId()) { $0.ownerUserId = housemate.userId }
        let accounts = [here, away, housemate]
        XCTAssertTrue(DownloadSidecars.isFromThisServer(mine, session: here, accounts: accounts))
        XCTAssertFalse(DownloadSidecars.isFromThisServer(theirs, session: here, accounts: accounts))
        XCTAssertTrue(DownloadSidecars.isFromThisServer(housemates, session: here, accounts: accounts))

        // From before owners were kept, or its owner no longer on the device:
        // the address it was fetched from says.
        let old = record(newId()) { $0.sourceURL = "\(Self.host)/Items/x/Download" }
        let oldAway = record(newId()) { $0.sourceURL = "http://elsewhere.invalid/Items/x/Download" }
        let orphan = record(newId()) {
            $0.ownerUserId = "forgotten"
            $0.sourceURL = "http://elsewhere.invalid/Videos/x/master.m3u8"
        }
        XCTAssertTrue(DownloadSidecars.isFromThisServer(old, session: here, accounts: accounts))
        XCTAssertFalse(DownloadSidecars.isFromThisServer(oldAway, session: here, accounts: accounts))
        XCTAssertFalse(DownloadSidecars.isFromThisServer(orphan, session: here, accounts: accounts))
        // One server on the device: nothing to tell apart, whatever address
        // it was reached by then.
        XCTAssertTrue(DownloadSidecars.isFromThisServer(oldAway, session: here, accounts: [here, housemate]))
    }

    func testSignedOutNothingIsAsked() async {
        let id = newId()
        let folder = finished(id)
        ClientStub.remove()
        let asked = await catchUp()
        XCTAssertEqual(asked, 0)
        await DownloadSidecars.fetchAfterFinish(id)
        let alone = await DownloadSidecars.fetch(id)
        XCTAssertEqual(alone, .skipped)
        XCTAssertEqual(requests(about: id), 0)
        XCTAssertNil(DownloadSidecars.note(in: folder))
    }

    // MARK: Cheap, and one at a time

    func testTheCatchUpPassesOverWhatIsCompleteAndWhatIsNotAVideo() async {
        let whole = newId(), wanting = newId(), songId = newId(), arriving = newId()
        let wholeFolder = finished(whole)
        serverAnswers(for: whole)
        await catchUp()
        XCTAssertTrue(isWhole(wholeFolder))
        let wholeRequests = requests(about: whole)

        let wantingFolder = finished(wanting)
        serverAnswers(for: wanting)
        seed(songId, .complete, type: "Audio") { $0.ownerUserId = ClientStub.userId }
        seed(arriving, .error, type: "Episode") { $0.ownerUserId = ClientStub.userId }

        // Nothing remembered: read off the disk, as at a launch.
        DownloadSidecars.resetForTests()
        let asked = await catchUp()
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(isWhole(wantingFolder))
        XCTAssertEqual(requests(about: whole), wholeRequests, "complete: not asked about again")
        XCTAssertEqual(requests(about: songId), 0, "a song has none of these")
        XCTAssertEqual(requests(about: arriving), 0, "not finished")

        let again = await catchUp()
        XCTAssertEqual(again, 0)
    }

    func testTwoPassesAtOnceAskOnce() async {
        let id = newId()
        let folder = finished(id)
        serverAnswers(for: id)
        await untilNoPassIsRunning()

        async let first = DownloadSidecars.catchUp()
        async let second = DownloadSidecars.catchUp()
        async let alone = DownloadSidecars.fetch(id)
        _ = await (first, second, alone)
        XCTAssertTrue(isWhole(folder))
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)
        XCTAssertEqual(requests(to: subtitle(2, of: id)), 1)
        XCTAssertEqual(requests(to: "/MediaSegments/\(id)"), 1)
    }

    func testADownloadDeletedAndMadeAgainIsLookedAtAfresh() async {
        let id = newId()
        let folder = finished(id)
        serverAnswers(for: id)
        await catchUp()
        XCTAssertTrue(isWhole(folder))

        manager.delete(id)
        finished(id)
        XCTAssertTrue(DownloadSidecars.wants(in: folder).any)
        let asked = await catchUp()
        XCTAssertEqual(asked, 1, "remembered as whole, the new copy would never have been asked about")
        XCTAssertTrue(isWhole(folder))
    }

    func testAFinishThatRunsOutOfTimeHoldsNothingAgainstTheServer() async {
        let id = newId()
        let folder = finished(id)
        DownloadSidecars.finishAllowance = .zero
        serverAnswers(for: id)
        await DownloadSidecars.fetchAfterFinish(id)
        XCTAssertNil(DownloadSidecars.note(in: folder)?.retryAfter)
        XCTAssertFalse(DownloadSidecars.isWaitingOutTheServerForTests)
        // Whatever it had time for, the catch-up finishes.
        await catchUp()
        XCTAssertTrue(isWhole(folder))
    }

    // MARK: What a failure says

    func testOnlyAStatusTheServerChoseIsItsAnswer() {
        XCTAssertEqual(DownloadSidecars.failure(APIError.server(status: 404, path: "/Items/x")), .refused)
        XCTAssertEqual(DownloadSidecars.failure(APIError.server(status: 403, path: "/Items/x")), .refused)
        XCTAssertEqual(DownloadSidecars.failure(APIError.server(status: 400, path: "/Items/x")), .refused)
        for status in [500, 502, 503, 504, 408, 429] {
            XCTAssertEqual(DownloadSidecars.failure(APIError.server(status: status, path: "/Items/x")), .fault, "\(status)")
        }
        XCTAssertEqual(DownloadSidecars.failure(APIError.message("unreadable")), .fault)
        XCTAssertEqual(DownloadSidecars.failure(APIError.server(status: 401, path: "/Items/x")), .unreached)
        XCTAssertEqual(DownloadSidecars.failure(APIError.offline("Can't reach")), .unreached)
        XCTAssertEqual(DownloadSidecars.failure(APIError.notConfigured), .unreached)
        XCTAssertEqual(DownloadSidecars.failure(CancellationError()), .unreached)
        XCTAssertEqual(DownloadSidecars.failure(URLError(.timedOut)), .unreached)
    }
}
#endif
