//  Faults in the phone's half of the watch's downloads (Core/WatchLink.swift),
//  owned by the Watch suite, found by reading the code and pinned here: one
//  account's wants and fetches are not another's; a sign-in that can't be
//  read is not "signed out"; nothing is started before the relay session's
//  own tasks are known; every background wake is answered; a file the
//  server's runtime is wrong about can still be fetched; and an account
//  that may not download is not fetched for. iPhone only.
//
//  The watch's half is WatchTests/WatchDownloadRepairsTests.swift. As in
//  WatchRelayResilienceTests, WatchConnectivity is stood in for by the
//  link's DEBUG seams.

#if os(iOS)
import XCTest
@testable import Aquarium

@MainActor
final class WatchRelayRepairsTests: XCTestCase {
    private var link: WatchLink { .shared }
    private var savedWants: Data?
    private var savedStates: Data?
    private var stubbed = false

    override func setUp() async throws {
        try XCTSkipUnless(TestRuntime.isUITest, "run with TestPlans/Unit.xctestplan (the host must be in test mode)")
        savedWants = UserDefaults.standard.data(forKey: "watch_wants")
        savedStates = UserDefaults.standard.data(forKey: "watch_want_states")
        link.testResetRelay()
        link.testSetWants([])
    }

    override func tearDown() async throws {
        guard TestRuntime.isUITest else { return }
        link.testEndRelay()
        link.testSetWants(savedWants.flatMap { try? JSONDecoder().decode([WatchWant].self, from: $0) } ?? [])
        UserDefaults.standard.set(savedWants, forKey: "watch_wants")
        UserDefaults.standard.set(savedStates, forKey: "watch_want_states")
        if stubbed {
            if let key = JellyfinClient.shared.session?.accountKey { TranscodeAccess.shared.record(.all, for: key) }
            ClientStub.remove()
        }
    }

    private func signInToStub() {
        ClientStub.install()
        stubbed = true
    }

    @discardableResult
    private func eventually(_ timeout: Double = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return true
    }

    private func row(_ id: String) -> RelayItem? { link.relayItems.first { $0.id == id } }
    private func want(_ id: String, account: String?) -> WatchWant {
        WatchWant(request: WatchDownloadRequest(kind: .album, id: id, title: "Album \(id)"), account: account)
    }
    private var toldTheWatchItFailed: Bool {
        (link.testOutbox ?? []).contains { if case .fetchFailed = $0 { true } else { false } }
    }

    // MARK: Whose it is

    func testThePlanNamesOnlyTheSignedInAccountsWants() async throws {
        link.testSetWants([want("mine", account: "A"), want("theirs", account: "B")])
        link.testAccountKey = "A"
        XCTAssertEqual(link.currentWants.map(\.request.id), ["mine"])
        var plan = try await link.testPlan()
        XCTAssertEqual(try XCTUnwrap(plan).wants.map(\.id), ["mine"], "another account's want went to the watch")
        link.testAccountKey = "B"
        plan = try await link.testPlan()
        XCTAssertEqual(try XCTUnwrap(plan).wants.map(\.id), ["theirs"])
        XCTAssertEqual(link.wants.count, 2, "neither is forgotten: each waits for its account")
    }

    func testAWantFromBeforeAccountsGoesToWhoeverIsSignedIn() async throws {
        link.testSetWants([want("old", account: nil)])
        link.testAccountKey = "A"
        let plan = try await link.testPlan()
        XCTAssertEqual(try XCTUnwrap(plan).wants.map(\.id), ["old"])
        XCTAssertEqual(link.wants.first?.account, "A", "named once, so the next account doesn't inherit it")
        link.testAccountKey = "B"
        XCTAssertEqual(link.currentWants.count, 0)
    }

    func testAWantFromBeforeTheFieldStillReads() throws {
        let old = Data(#"[{"request":{"kind":"album","id":"al","title":"A"},"addedAt":784000000}]"#.utf8)
        let wants = try JSONDecoder().decode([WatchWant].self, from: old)
        XCTAssertEqual(wants.first?.id, "album:al")
        XCTAssertNil(wants.first?.account)
    }

    func testAFetchAskedUnderAnotherAccountWaitsForIt() {
        link.testAccountKey = "A"
        link.testHear(.fetch(itemId: "x"))
        XCTAssertEqual(row("x")?.account, "A")
        XCTAssertEqual(link.fetchable(), ["x"])

        link.testAccountKey = "B"
        XCTAssertEqual(link.fetchable(), [], "it would be asked of the server under B's sign-in")
        XCTAssertTrue(link.fetchQueue.contains("x"), "kept for A")

        link.testAccountKey = "A"
        XCTAssertEqual(link.fetchable(), ["x"])
    }

    /// The watch asks only for what the account signed in on it wants, so
    /// an ask under the new account makes the row that account's.
    func testAskedAgainUnderTheNewAccountItIsThatAccounts() {
        link.testAccountKey = "A"
        link.testHear(.fetch(itemId: "x"))
        link.testAccountKey = "B"
        link.testHear(.fetch(itemId: "x"))
        XCTAssertEqual(row("x")?.account, "B")
        XCTAssertEqual(link.fetchable(), ["x"])
        XCTAssertEqual(link.fetchQueue.filter { $0 == "x" }.count, 1, "queued twice")
    }

    func testARowFromBeforeAccountsIsAnybodys() throws {
        let old = Data(#"[{"id":"x","stage":"waiting","updatedAt":784000000}]"#.utf8)
        let rows = try JSONDecoder().decode([RelayItem].self, from: old)
        XCTAssertNil(rows.first?.account)
        XCTAssertNil(rows.first?.shortSeconds)
    }

    // MARK: A sign-in that can't be read

    func testATokenThatCantBeReadIsNotSignedOut() {
        let session = SavedSession(server: "http://s", userId: "u", userName: "n", deviceId: "d", serverId: "id")
        XCTAssertEqual(WatchLink.signIn(session: nil, token: nil), .signedOut)
        XCTAssertEqual(WatchLink.signIn(session: session, token: nil), .unreadable,
                       "the keychain not answering was sent to the watch as a sign-out")
        XCTAssertEqual(WatchLink.signIn(session: session, token: ""), .unreadable)
        guard case .signedIn(let c) = WatchLink.signIn(session: session, token: "t") else { return XCTFail("not signed in") }
        XCTAssertEqual(c.token, "t")
        XCTAssertEqual(c.userId, "u")
        XCTAssertEqual(c.serverId, "id")
    }

    // MARK: Launch

    /// The watch asks for what it awaits whenever the phone comes into
    /// reach, which is often the moment the phone app is woken. Before the
    /// relay session had said what it was still running, that started a
    /// second download of the same item.
    func testNothingIsStartedBeforeTheSessionsTasksAreKnown() {
        signInToStub()
        link.testAwaitRejoin()
        link.testHear(.fetch(itemId: "x"))
        XCTAssertEqual(link.fetching, [], "a second fetch was started beside the one still running")
        XCTAssertEqual(link.fetchQueue, ["x"])

        link.testRejoin(running: ["x"])
        XCTAssertEqual(link.fetching, ["x"], "the running task is the fetch")
        XCTAssertFalse(link.fetchQueue.contains("x"))
        XCTAssertEqual(row("x")?.stage, .downloading)
    }

    /// A fetch that finished while the app was away is being measured when
    /// the session's tasks are placed: no task, and not in the queue.
    func testAFileBeingMeasuredIsNotFetchedAgainAtLaunch() {
        signInToStub()
        link.testHear(.fetch(itemId: "x"))
        link.testAwaitRejoin()
        link.testForgetFetching("x")
        link.testSetLanding("x")
        link.testHear(.fetch(itemId: "x"))
        link.testRejoin(running: [])
        XCTAssertEqual(link.fetching, [], "fetched again beside the file being measured")
        XCTAssertFalse(link.fetchQueue.contains("x"))
    }

    func testWhatWasAskedMeanwhileStartsOnceTheyAre() async {
        signInToStub()
        link.testAwaitRejoin()
        link.testHear(.fetch(itemId: "y"))
        XCTAssertEqual(link.fetching, [])
        link.testRejoin(running: [])
        XCTAssertEqual(link.fetching, ["y"], "held for good")
    }

    func testEveryBackgroundWakeIsAnswered() async {
        var answered = 0
        link.handleFetchEvents { answered += 1 }
        link.handleFetchEvents { answered += 1 }
        XCTAssertEqual(link.testWakesHeld, 2)
        link.testFinishEvents()
        let both = await eventually(25) { answered == 2 }
        XCTAssertTrue(both, "answered \(answered) of 2: a wake was dropped")
        XCTAssertEqual(link.testWakesHeld, 0)
    }

    // MARK: A runtime the server has wrong

    func testAFileIsWholeAtItsRuntimeOrTheSameLengthTwice() {
        XCTAssertTrue(WatchLink.isWhole(seconds: 30, expected: 30, lastShort: nil))
        XCTAssertTrue(WatchLink.isWhole(seconds: 29.2, expected: 30, lastShort: nil), "within three percent")
        XCTAssertTrue(WatchLink.isWhole(seconds: 12, expected: nil, lastShort: nil), "no runtime to hold it to")
        XCTAssertFalse(WatchLink.isWhole(seconds: 20, expected: 30, lastShort: nil), "short, the first time")
        XCTAssertTrue(WatchLink.isWhole(seconds: 20, expected: 30, lastShort: 20.4),
                      "the same length twice is the file: it could never be fetched otherwise")
        XCTAssertFalse(WatchLink.isWhole(seconds: 20, expected: 30, lastShort: 14), "cut off somewhere else: still short")
        XCTAssertFalse(WatchLink.isWhole(seconds: 0, expected: 30, lastShort: 0))
        XCTAssertFalse(WatchLink.isWhole(seconds: .nan, expected: nil, lastShort: nil))
    }

    // MARK: An account that may not download

    func testAnAccountThatMayNotDownloadIsNotFetchedFor() throws {
        signInToStub()
        let key = try XCTUnwrap(JellyfinClient.shared.session?.accountKey)
        TranscodeAccess.shared.record(TranscodeTestHook.withoutDownloads, for: key)
        XCTAssertFalse(TranscodeAccess.shared.rights.downloads)

        link.testHear(.fetch(itemId: "x"))
        XCTAssertEqual(row("x")?.stage, .failed)
        XCTAssertEqual(row("x")?.failure, TranscodeRights.downloadRefusedNote)
        XCTAssertEqual(link.fetching, [])
        XCTAssertFalse(link.fetchQueue.contains("x"))
        XCTAssertTrue(toldTheWatchItFailed, "the watch is left waiting")
    }

    /// The plan names no books either: each would be asked for, refused,
    /// and shown on the watch as a failed download. The words are the ones
    /// the watch knows a refusal by.
    func testThePlanNamesNoBooksForSuchAnAccount() throws {
        signInToStub()
        let kept = Preferences.shared.watchKeepsBooks
        defer { Preferences.shared.watchKeepsBooks = kept }
        Preferences.shared.watchKeepsBooks = true
        XCTAssertTrue(link.sendsBooks)
        let key = try XCTUnwrap(JellyfinClient.shared.session?.accountKey)
        TranscodeAccess.shared.record(TranscodeTestHook.withoutDownloads, for: key)
        XCTAssertFalse(link.sendsBooks)
        XCTAssertEqual(TranscodeRights.downloadRefusedNote, WatchFileTransfer.mayNotDownload)
    }

    /// The watch is told, for when the phone is away and it would fetch for
    /// itself; and it is told nothing until the server has answered.
    func testTheWatchIsToldWhetherTheAccountMayDownload() async throws {
        signInToStub()
        let session = try XCTUnwrap(JellyfinClient.shared.session)
        _ = Keychain.store(token: ClientStub.token, server: session.server, userId: session.userId)
        TranscodeAccess.shared.forgetForTests()
        var sent = await link.testContext()
        XCTAssertNotNil(sent?.credentials)
        XCTAssertNil(sent?.mayDownload, "said before the server had answered")
        TranscodeAccess.shared.record(TranscodeTestHook.withoutDownloads, for: session.accountKey)
        sent = await link.testContext()
        XCTAssertEqual(sent?.mayDownload, false)
        TranscodeAccess.shared.record(.all, for: session.accountKey)
        sent = await link.testContext()
        XCTAssertEqual(sent?.mayDownload, true)
    }

    func testDownloadToAppleWatchDoesNothingForSuchAnAccount() throws {
        signInToStub()
        let key = try XCTUnwrap(JellyfinClient.shared.session?.accountKey)
        TranscodeAccess.shared.record(TranscodeTestHook.withoutDownloads, for: key)
        var album = BaseItem()
        album.Id = "al"
        album.Name = "Album"
        album.type = "MusicAlbum"
        link.download(album)
        XCTAssertEqual(link.wants.count, 0, "a want was kept for an account that may not download")
        XCTAssertFalse((link.testOutbox ?? []).contains { if case .download = $0 { true } else { false } })
    }
}
#endif
