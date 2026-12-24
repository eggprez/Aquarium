//  What a change of account does to the downloads: a switch, a sign-out, a
//  sign-in the server stopped honouring.
//
//  Nothing asked for is lost by it. What was waiting or arriving stays in the
//  queue as the leaving account's, carries on when that account is back, and
//  under any other waits with a note, to be started afresh or removed. A copy
//  being made again gives way to the one it was to replace. And the files are
//  everyone's, but where each account left one is its own.
//
//  Signed in to the stub server, with a second account beside the stub's.
//  As in DownloadPumpTests, "started" is a question to the server about the
//  item (`resolveThenStart`), which also says under whose token it was asked.
//  See Support/DownloadHarness.swift.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadAccountChangeTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private static let otherUserId = "fedcba9876543210fedcba9876543210"
    private static let otherToken = "other-token"
    private let minute: Int64 = 600_000_000

    private var other: SavedSession {
        SavedSession(
            server: ClientStub.server, userId: Self.otherUserId, userName: "Sam",
            deviceId: prefs.deviceId, serverId: Self.serverId
        )
    }

    private var stub: SavedSession {
        SavedSession(
            server: ClientStub.server, userId: ClientStub.userId, userName: "stub",
            deviceId: prefs.deviceId, serverId: Self.serverId
        )
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = Keychain.store(token: Self.otherToken, server: ClientStub.server, userId: Self.otherUserId)
        StubURLProtocol.stub("/Items", json: #"{"Items":[]}"#)
        for path in ["/Sessions/Playing", "/Sessions/Playing/Progress", "/Sessions/Playing/Stopped"] {
            StubURLProtocol.stub(path, method: "POST", status: 204)
        }
    }

    override func tearDown() async throws {
        if TestRuntime.isUITest {
            Keychain.delete(server: ClientStub.server, userId: Self.otherUserId)
            prefs.forgetAccount(other)
        }
        try await super.tearDown()
    }

    // MARK: Changing account

    /// The Accounts list's switch, start to finish, and then the shell's
    /// catch-up for the new account left to finish.
    private func switchAccount(to account: SavedSession, file: StaticString = #filePath, line: UInt = #line) async {
        await AppModel.shared.switchAccount(to: account)
        XCTAssertEqual(JellyfinClient.shared.session?.userId, account.userId, file: file, line: line)
        await quiet()
    }

    /// A sign-out's two halves as far as the downloads go, then a sign-in
    /// as `account`.
    private func signOutThenIn(as account: SavedSession) async {
        manager.endSession()
        JellyfinClient.shared.prefs.session = nil
        XCTAssertTrue(JellyfinClient.shared.switchAccount(to: account))
        manager.sessionChanged()
        await quiet()
    }

    /// Until the server has been asked nothing new for a moment.
    private func quiet() async {
        var last = -1
        var still = 0
        let deadline = Date().addingTimeInterval(5)
        while still < 15, Date() < deadline {
            let now = StubURLProtocol.requests.count
            still = now == last ? still + 1 : 0
            last = now
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func token(of request: URLRequest) -> String? {
        guard let header = request.value(forHTTPHeaderField: "Authorization"),
              let from = header.range(of: "Token=\"") else { return nil }
        return header[from.upperBound...].split(separator: "\"").first.map(String.init)
    }

    /// The tokens the server was asked about each item under, in order, to
    /// start its download. A finished download is asked about too, for the
    /// subtitles and markers kept beside it (`DownloadSidecars`), by whoever
    /// is signed in and under their own token: not a download being started,
    /// and not counted here.
    private var lookups: [(id: String, token: String?)] {
        StubURLProtocol.requests.compactMap { request in
            guard let path = request.url?.path, path.hasPrefix("/Items/") else { return nil }
            let id = String(path.dropFirst("/Items/".count))
            guard manager.record(for: id)?.status != .complete else { return nil }
            return (id, token(of: request))
        }
    }

    /// Reports of where something was left, with the token they went under.
    private var stops: [(id: String, ticks: Int64, token: String?)] {
        StubURLProtocol.requests.compactMap { request in
            guard request.httpMethod == "POST", request.url?.path == "/Sessions/Playing/Stopped",
                  let body = StubURLProtocol.jsonBody(of: request), let id = body["ItemId"] as? String
            else { return nil }
            return (id, (body["PositionTicks"] as? NSNumber)?.int64Value ?? 0, token(of: request))
        }
    }

    // MARK: What is in the queue

    /// This account's downloads that failed and were asked for again, front
    /// to back in the order given, with the queue paused so none starts.
    private func queuePaused(_ ids: [String]) {
        manager.setPaused(true)
        for id in ids { seed(id, .error) { $0.ownerUserId = ClientStub.userId } }
        for id in ids.reversed() { manager.retry(id) }
    }

    /// A finished stream being made again, the copy it is to replace still
    /// on the device beside it.
    private func beingMadeAgain(_ id: String) throws -> URL {
        let kept = DownloadManager.folder(for: id).appendingPathComponent("kept.movpkg", isDirectory: true)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try Data("the copy that plays".utf8).write(to: kept.appendingPathComponent("data"))
        seed(id, .downloading) {
            $0.transport = .hls
            $0.ownerUserId = ClientStub.userId
            $0.quality = self.p720.label
            $0.sourceURL = "\(Self.host)/Videos/\(id)/master.m3u8?PlaySessionId=old"
            $0.keptPath = DownloadManager.homeRelativePath(kept)
            $0.keptBytes = 4_000
            $0.fetchedAgain = true
            $0.remadeFor = "Part of this download is missing"
        }
        return kept
    }

    private func resumeData(for id: String) throws -> URL {
        let file = DownloadManager.folder(for: id).appendingPathComponent("resume.data")
        try Data("the old request, the old token".utf8).write(to: file)
        return file
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: (a) Nothing is lost

    func testASwitchKeepsTheQueueWhatWasArrivingAndTheCopyBeingReplaced() async throws {
        let arriving = newId(), first = newId(), second = newId(), fresh = newId(), remake = newId(), finished = newId()
        seed(finished, .complete) { $0.ownerUserId = ClientStub.userId }
        manager.setPaused(true)
        seed(arriving, .downloading) {
            $0.ownerUserId = ClientStub.userId
            $0.sourceURL = "\(Self.host)/Items/\(arriving)/Download"
            $0.receivedBytes = 1_000
        }
        let fetched = try resumeData(for: arriving)
        await adopt(arriving)
        queuePaused([first, second])
        manager.enqueue(item: film(fresh), quality: original)
        let kept = try beingMadeAgain(remake)
        await adopt(remake)
        XCTAssertEqual(queued, [first, second, fresh])

        await switchAccount(to: other)

        XCTAssertEqual(queued, [arriving, first, second, fresh], "what was arriving waits again, ahead of what had not started")
        for id in [arriving, first, second] {
            XCTAssertEqual(manager.record(for: id)?.status, .queued, "kept, not deleted")
            XCTAssertEqual(manager.record(for: id)?.ownerUserId, ClientStub.userId)
        }
        XCTAssertTrue(manager.queue.allSatisfy { $0.ownerUserId == ClientStub.userId }, "and it is all still the first account's")
        XCTAssertTrue(exists(fetched), "both accounts are still signed in: what was fetched is kept to carry on from")
        // The stopped transfer's last word of progress, arriving late, does
        // not show it as arriving again.
        manager.noteTransferForTests(arriving, received: 2_000, expected: 10_000)
        XCTAssertEqual(manager.record(for: arriving)?.status, .queued)
        XCTAssertEqual(manager.record(for: finished)?.status, .complete)

        let back = try XCTUnwrap(manager.record(for: remake))
        XCTAssertEqual(back.status, .complete, "the copy there was is the download again")
        XCTAssertEqual(back.hlsPath, DownloadManager.homeRelativePath(kept))
        XCTAssertNil(back.keptPath)
        XCTAssertNotNil(manager.mediaURL(for: back), "and it plays")
        XCTAssertNotEqual(back.fetchedAgain, true, "not called fetched again: it wasn't")
        XCTAssertEqual(back.fault, "Part of this download is missing", "still to be made again, by the account it belongs to")
        XCTAssertFalse(manager.isQueuedOrRunning(remake))

        // The other account, with the queue running: none of it starts, and
        // nothing is asked of the server with the first account's token.
        let before = StubURLProtocol.requests.count
        manager.setPaused(false)
        await quiet()
        XCTAssertTrue(lookups.isEmpty, "another account's downloads are not started under this one")
        XCTAssertEqual(queued, [arriving, first, second, fresh])
        XCTAssertFalse(StubURLProtocol.requests.dropFirst(before).contains { token(of: $0) == ClientStub.token })
        XCTAssertEqual(manager.record(for: remake)?.status, .complete, "nor is the copy made again under this one")
    }

    func testASignOutKeepsTheQueueAndDropsOnlyWhatAskedWithTheOldToken() async throws {
        let arriving = newId(), first = newId(), fresh = newId(), remake = newId(), failed = newId()
        manager.setPaused(true)
        seed(failed, .error) { $0.ownerUserId = ClientStub.userId }
        let failedResume = try resumeData(for: failed)
        seed(arriving, .downloading) {
            $0.ownerUserId = ClientStub.userId
            $0.sourceURL = "\(Self.host)/Items/\(arriving)/Download"
        }
        let fetched = try resumeData(for: arriving)
        await adopt(arriving)
        queuePaused([first])
        manager.enqueue(item: film(fresh), quality: original)
        let kept = try beingMadeAgain(remake)

        manager.endSession()
        ClientStub.remove()

        XCTAssertEqual(queued, [arriving, first, fresh], "nothing asked for is lost to a sign-out")
        XCTAssertEqual(manager.record(for: arriving)?.status, .queued)
        XCTAssertEqual(manager.record(for: first)?.status, .queued)
        XCTAssertEqual(manager.record(for: failed)?.status, .error)
        XCTAssertFalse(exists(fetched), "resume data has the old request in it, token and all")
        XCTAssertFalse(exists(failedResume))
        XCTAssertNil(manager.transferState(of: remake))
        let back = try XCTUnwrap(manager.record(for: remake))
        XCTAssertEqual(back.status, .complete)
        XCTAssertEqual(back.hlsPath, DownloadManager.homeRelativePath(kept))
        XCTAssertNotNil(manager.mediaURL(for: back), "the title that played still plays")
        XCTAssertNotEqual(back.fetchedAgain, true)

        // Kept across a relaunch, owners and all.
        manager.flushPersisted()
        let saved = try XCTUnwrap(UserDefaults.standard.data(forKey: "download_queue")
            .flatMap { try? JSONDecoder().decode([QueuedDownload].self, from: $0) })
        XCTAssertEqual(saved.map(\.itemId), [arriving, first, fresh])
        XCTAssertTrue(saved.allSatisfy { $0.ownerUserId == ClientStub.userId })
    }

    func testALookupAnsweredAfterTheAccountHasGoneStartsNothingAndLosesNothing() async {
        let looking = newId()
        StubURLProtocol.stub("/Items/\(looking)", json: #"{"Id":"\#(looking)","Name":"Film","Type":"Movie"}"#)
        queuePaused([looking])
        manager.setPaused(false)
        XCTAssertEqual(manager.transferState(of: looking), .downloading, "being looked up")

        manager.endSession()
        JellyfinClient.shared.prefs.session = nil
        XCTAssertEqual(queued, [looking], "waiting again at once")
        // The lookup comes back, answered or given up: it starts nothing and
        // writes the download off for nothing.
        await letCallbacksLand()
        await letCallbacksLand()
        XCTAssertEqual(queued, [looking], "once")
        XCTAssertEqual(manager.record(for: looking)?.status, .queued, "neither started nor written off")
        XCTAssertEqual(entry(looking)?.ownerUserId, ClientStub.userId)
        XCTAssertEqual(manager.transferState(of: looking), .queued)
    }

    // MARK: (b) The owner comes back

    func testTheOwnersDownloadsCarryOnWhenItIsSwitchedBackTo() async throws {
        let first = newId(), second = newId()
        queuePaused([first, second])
        await switchAccount(to: other)
        manager.setPaused(false)
        await quiet()
        XCTAssertTrue(lookups.isEmpty)
        XCTAssertEqual(queued, [first, second])

        await switchAccount(to: stub)
        await waitUntil("both are started, in their order, with nobody asking") {
            self.lookups.map(\.id) == [first, second]
        }
        XCTAssertTrue(lookups.allSatisfy { $0.token == ClientStub.token }, "under their own account")
        XCTAssertTrue(queued.isEmpty)
    }

    func testTheOwnersDownloadsCarryOnAfterSigningOutAndInAgain() async throws {
        let first = newId()
        queuePaused([first])
        manager.setPaused(false)
        await waitUntil("looked up once and refused") { self.manager.record(for: first)?.status == .error }
        manager.setPaused(true)
        manager.retry(first)
        XCTAssertEqual(queued, [first])

        await signOutThenIn(as: other)
        manager.setPaused(false)
        await quiet()
        XCTAssertEqual(lookups.count, 1, "not started under the account that signed in instead")

        manager.endSession()
        JellyfinClient.shared.prefs.session = nil
        // Signing in again; the stub forgets what it was asked before.
        ClientStub.install()
        stubServerIdentity()
        await waitUntil("started again once its account is back") { self.lookups.map(\.id) == [first] }
        XCTAssertEqual(lookups.last?.token, ClientStub.token)
    }

    // MARK: (c) Another account

    func testAnotherAccountSeesThemWaitingAndCanStartOrRemoveThem() async throws {
        let mine = newId(), theirs = newId(), dropped = newId()
        seed(mine, .downloading) {
            $0.ownerUserId = ClientStub.userId
            $0.sourceURL = "\(Self.host)/Items/\(mine)/Download"
            $0.receivedBytes = 5_000
        }
        let fetched = try resumeData(for: mine)
        await adopt(mine)
        queuePaused([theirs, dropped])
        await switchAccount(to: other)
        manager.setPaused(false)
        await quiet()

        for id in [mine, theirs, dropped] {
            let waiting = try XCTUnwrap(entry(id))
            XCTAssertTrue(manager.isHeld(waiting))
            XCTAssertEqual(manager.heldNote(for: waiting), "Waiting for stub, who asked for it")
            XCTAssertEqual(manager.transferState(of: id), .queued, "shown as waiting, on the page and on the title")
        }
        XCTAssertTrue(lookups.isEmpty)

        // Started by this account: asked of the server afresh, as this
        // account, with nothing of the other's go carried into it.
        manager.startHeld(mine)
        await waitUntil("the server is asked about it") { self.lookups.map(\.id) == [mine] }
        XCTAssertEqual(lookups.first?.token, Self.otherToken, "as the account signed in now")
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.url?.path == "/Items/\(mine)/Download" }, "the stored address is not replayed")
        XCTAssertFalse(exists(fetched), "nor the first account's request, kept in the resume data")
        await waitUntil("refused, and left as this account's failure") { self.manager.record(for: mine)?.status == .error }
        XCTAssertEqual(manager.record(for: mine)?.ownerUserId, Self.otherUserId)
        XCTAssertEqual(manager.record(for: mine)?.sourceURL, "")
        XCTAssertEqual(queued, [theirs, dropped], "the rest still wait for their account")
        XCTAssertNil(manager.heldNote(for: QueuedDownload(itemId: mine, title: "", quality: "")))

        // Its Retry is this account's too.
        manager.retry(mine)
        await waitUntil("asked again") { self.lookups.map(\.id) == [mine, mine] }
        XCTAssertEqual(lookups.last?.token, Self.otherToken)

        // Or removed.
        manager.cancelQueued(dropped)
        XCTAssertNil(manager.record(for: dropped))
        XCTAssertEqual(queued, [theirs])
        assertFolderGone(dropped)
    }

    func testAnotherAccountsFailedDownloadIsNotReplayedFromItsStoredAddress() async throws {
        let id = newId()
        seed(id, .error) {
            $0.ownerUserId = ClientStub.userId
            $0.sourceURL = "\(Self.host)/Items/\(id)/Download"
        }
        let fetched = try resumeData(for: id)
        await switchAccount(to: other)
        XCTAssertTrue(exists(fetched), "a failure's resume data outlives a switch, for its own account")

        manager.retry(id)
        await waitUntil("the server is asked about the item, as this account") { self.lookups.map(\.id) == [id] }
        XCTAssertEqual(lookups.first?.token, Self.otherToken)
        XCTAssertFalse(exists(fetched))
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.url?.path == "/Items/\(id)/Download" })
        XCTAssertEqual(manager.record(for: id)?.ownerUserId, Self.otherUserId)
    }

    // MARK: (d) Whose progress

    private func downloaded(_ id: String, by owner: String?) {
        seed(id, .complete) {
            $0.ownerUserId = owner
            $0.runTimeTicks = 100 * self.minute
        }
    }

    /// The server has the item, and says nothing of where anyone left it.
    private func serverHas(_ id: String, position: Int64 = 0) {
        StubURLProtocol.stub("/Items", json: #"{"Items":[{"Id":"\#(id)","Name":"Film","Type":"Movie","UserData":{"Played":false,"PlaybackPositionTicks":\#(position)}}]}"#)
    }

    func testEachAccountsPlaceInOneDownloadIsItsOwnAndGoesUpUnderItsOwnName() async throws {
        let id = newId()
        downloaded(id, by: ClientStub.userId)
        serverHas(id)
        // The first account: ten minutes in, and the server won't take it.
        StubURLProtocol.stub("/Sessions/Playing/Stopped", method: "POST", status: 500)
        manager.noteProgress(itemId: id, positionSeconds: 600)
        await switchAccount(to: other)
        XCTAssertTrue(stops.allSatisfy { $0.token == ClientStub.token }, "tried under its own name on the way out, and refused")
        let refused = stops.count
        StubURLProtocol.stub("/Sessions/Playing/Stopped", method: "POST", status: 204)

        // The second account: the file is there, the first account's place is not.
        var record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.status, .complete, "the file is everyone's")
        XCTAssertEqual(record.positionTicks, 0, "one account's place is not shown as another's")
        XCTAssertEqual(record.resumeSeconds, 0)
        XCTAssertTrue(record.progressSynced)
        XCTAssertEqual(OfflineProgress.pendingCount, 0, "and what the first account owes is not this one's to send")
        var result = await OfflineProgress.sync()
        XCTAssertEqual(result.synced + result.failed, 0)
        XCTAssertEqual(stops.count, refused, "nothing of the first account's goes up under the second")

        // It watches thirty minutes of the same file.
        manager.noteProgress(itemId: id, positionSeconds: 1_800)
        XCTAssertEqual(manager.record(for: id)?.watchedBy, Self.otherUserId)
        result = await OfflineProgress.sync()
        XCTAssertEqual(result.synced, 1)
        XCTAssertEqual(stops.last?.ticks, 30 * minute)
        XCTAssertEqual(stops.last?.token, Self.otherToken, "under the account that watched it")
        XCTAssertEqual(manager.record(for: id)?.progressSynced, true)

        // Back to the first: its ten minutes, still to send, and sent as itself.
        // (The server then says ten minutes back to it, as a real one would.)
        serverHas(id, position: 10 * minute)
        await switchAccount(to: stub)
        record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.positionTicks, 10 * minute)
        XCTAssertNil(record.watchedBy)
        await waitUntil("its place goes up, by the shell's own sync or this one") {
            self.manager.record(for: id)?.progressSynced == true
        }
        let sent = try XCTUnwrap(stops.last)
        XCTAssertEqual(sent.ticks, 10 * minute)
        XCTAssertEqual(sent.token, ClientStub.token)
        XCTAssertFalse(stops.contains { $0.ticks == 30 * minute && $0.token == ClientStub.token })
        XCTAssertFalse(stops.contains { $0.ticks == 10 * minute && $0.token == Self.otherToken })

        // And the second account's thirty minutes are kept for it.
        XCTAssertEqual(manager.shelvedProgress[id]?[Self.otherUserId]?.positionTicks, 30 * minute)
    }

    func testProgressNotedOnAnotherAccountsRecordIsFiledUnderWhoeverIsWatching() async throws {
        // A record that still holds its owner's place when someone else
        // watches it: what is noted is the watcher's, and the owner's is kept.
        let id = newId()
        seed(id, .complete) {
            $0.ownerUserId = "someone-else"
            $0.runTimeTicks = 100 * self.minute
            $0.positionTicks = 5 * self.minute
            $0.progressSynced = false
        }
        XCTAssertEqual(OfflineProgress.pendingCount, 0)
        manager.noteProgress(itemId: id, positionSeconds: 60)
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.positionTicks, minute)
        XCTAssertEqual(record.watchedBy, ClientStub.userId)
        XCTAssertEqual(record.ownerUserId, "someone-else", "whose download it is has not changed")
        XCTAssertEqual(OfflineProgress.pendingCount, 1)
        let kept = try XCTUnwrap(manager.shelvedProgress[id]?["someone-else"])
        XCTAssertEqual(kept.positionTicks, 5 * minute)
        XCTAssertFalse(kept.progressSynced, "still owed to the server, under its own account")

        // Deleted before either was sent: both are owed, each to its own.
        manager.delete(id)
        let owed = Dictionary(uniqueKeysWithValues: manager.owedProgress.map { ($0.ownerUserId ?? "", $0.positionTicks) })
        XCTAssertEqual(owed, ["someone-else": 5 * minute, ClientStub.userId: minute])
        XCTAssertNil(manager.shelvedProgress[id])
        XCTAssertEqual(OfflineProgress.pendingCount, 1, "only this account's is this account's to send")
        let result = await OfflineProgress.sync()
        XCTAssertEqual(result.synced, 1)
        XCTAssertEqual(manager.owedProgress.map(\.ownerUserId), ["someone-else"], "the other's waits for its account")
        XCTAssertEqual(stops.map(\.ticks), [minute])
    }

    func testTheServersWordIsTakenOnlyForTheAccountWhoseStateTheRecordHolds() async throws {
        let id = newId()
        downloaded(id, by: ClientStub.userId)
        await switchAccount(to: other)
        serverHas(id, position: 7 * minute)
        await OfflineProgress.refreshFromServer()
        XCTAssertEqual(manager.record(for: id)?.positionTicks, 7 * minute, "the second account's place, from the server")
        StubURLProtocol.stub("/Items", json: #"{"Items":[]}"#)

        await switchAccount(to: stub)
        XCTAssertEqual(manager.record(for: id)?.positionTicks, 0, "and not the first's")
        XCTAssertNil(manager.record(for: id)?.watchedBy)

        await switchAccount(to: other)
        XCTAssertEqual(manager.record(for: id)?.positionTicks, 7 * minute, "there again when the second is back")
        XCTAssertEqual(manager.record(for: id)?.progressSynced, true)
    }
}
#endif
