//  Download faults on the watch that were found by reading the code
//  (Watch/WatchDownloads.swift, Watch/WatchLink.swift, Watch/WatchPlayer.swift)
//  and are pinned here: a book taken off stays off; a failure that can pass
//  is tried again, so many times; a whole file left unfiled by a run that
//  ended is taken up or swept at the next launch; nothing is queued or asked
//  before launch has read the folders; one account's listening and asks are
//  not another's; a download that won't play is fetched again; a task that
//  ends late doesn't unmap the one that replaced it; every background wake
//  is answered; a failed write is not "the network"; a piece parked for
//  room is joined without another arriving; and a file the server's runtime
//  is wrong about can still be downloaded.
//
//  Nothing here goes through WatchConnectivity or a URLSession: the DEBUG
//  seams stand in (`testRelaunch`, `testMapTask`, `WatchLink.receive`).
//  What only a real pair can show is in WatchUITests/MANUAL.md.

import XCTest
@testable import AquariumWatch

final class WatchDownloadRepairsTests: WatchUnitTestCase {
    private func pass(force: Bool = false) async {
        downloads.mirror(force: force)
        await downloads.mirrorSettled(within: .seconds(5))
    }

    private func planBooks(_ ids: [String]) async {
        downloads.receivedFromPhone(books: WatchBooksContents(books: ids.map { WX.book($0) }))
        downloads.apply(plan: WatchMirrorPlan(bookIds: ids))
        await downloads.mirrorSettled(within: .seconds(5))
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: 1. A book taken off stays off

    func testABookRemovedHereIsNotPutBackByTheNextMirror() async {
        await planBooks(["b"])
        XCTAssertNotNil(downloads.record(for: "b"))
        downloads.deleteBook("b")
        XCTAssertNil(downloads.record(for: "b"))
        XCTAssertEqual(downloads.testRemovedBooks, ["b"])
        // The phone still names it: it is still part-heard.
        downloads.apply(plan: WatchMirrorPlan(bookIds: ["b"]))
        await pass(force: true)
        XCTAssertNil(downloads.record(for: "b"), "the mirror put back a book the person removed")
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "watch_removed_books"), ["b"], "kept for the next launch")
    }

    func testABookRemovedComesBackWhenAskedForOnTheWatch() async {
        await planBooks(["b"])
        downloads.delete("b")
        downloads.enqueue([WX.book("b")], reason: "book")
        XCTAssertEqual(status("b"), .queued)
        XCTAssertEqual(downloads.testRemovedBooks, [])
        // And the mirror keeps it from now on.
        downloads.cancel("b", byHand: false)
        await pass(force: true)
        XCTAssertNotNil(downloads.record(for: "b"), "asked for again, it is the mirror's to keep again")
    }

    func testABookRemovedComesBackWhenSentFromThePhone() async {
        await planBooks(["b"])
        downloads.deleteBook("b")
        downloads.keep(WatchDownloadRequest(kind: .book, id: "b", title: "Book b"), items: [WX.book("b")])
        XCTAssertEqual(status("b"), .queued)
        XCTAssertEqual(downloads.testRemovedBooks, [])
    }

    func testABookCancelledOnItsWayStaysOffToo() async {
        await planBooks(["b"])
        downloads.cancel("b")
        await pass(force: true)
        XCTAssertNil(downloads.record(for: "b"))
    }

    /// The plan dropping a book is not the person removing it: it comes
    /// back when the plan names it again.
    func testABookThePlanDroppedIsNotRememberedAsRemoved() async {
        await planBooks(["b"])
        downloads.apply(plan: WatchMirrorPlan(bookIds: []))
        XCTAssertNil(downloads.record(for: "b"))
        XCTAssertEqual(downloads.testRemovedBooks, [])
        await planBooks(["b"])
        XCTAssertNotNil(downloads.record(for: "b"))
    }

    func testRemoveEverythingKeepsThePlansBooksOff() async {
        await planBooks(["b", "c"])
        downloads.deleteEverything()
        XCTAssertTrue(downloads.records.isEmpty)
        downloads.receivedFromPhone(books: WatchBooksContents(books: [WX.book("b"), WX.book("c"), WX.book("d")]))
        downloads.apply(plan: WatchMirrorPlan(bookIds: ["b", "c", "d"]))
        await pass(force: true)
        XCTAssertNil(downloads.record(for: "b"))
        XCTAssertNil(downloads.record(for: "c"))
        XCTAssertNotNil(downloads.record(for: "d"), "a book begun since is still mirrored")
    }

    // MARK: 2. A failure that can pass is tried again

    /// A want whose contents never came is in the plan and nowhere else.
    func testRemoveEverythingLetsGoOfAWantNotLookedUpYet() async {
        downloads.apply(plan: WatchMirrorPlan(wants: [WatchDownloadRequest(kind: .album, id: "al", title: "Al")]))
        await downloads.mirrorSettled(within: .seconds(5))
        link.testOutbox = []
        downloads.deleteEverything()
        XCTAssertTrue((link.testOutbox ?? []).contains { if case .wantRemoved("album:al") = $0 { true } else { false } },
                      "the phone goes on naming it, and it comes back")
    }

    /// Failed under a build that didn't write down when.
    func testAFailureWithNoTimeOnItIsTriedAgain() async {
        await planBooks(["b"])
        link.testSetPhone(reachable: true, companion: true)
        downloads.testUpdate("b") { $0.status = .error; $0.errorMessage = "x"; $0.relayAskedAt = nil; $0.failedAt = nil }
        downloads.pump()
        XCTAssertEqual(status("b"), .downloading)
        XCTAssertEqual(downloads.record(for: "b")?.autoRetries, 1)
    }

    /// The phone refuses it because the account may not download: the
    /// watch must not fetch it itself, as it does when the phone gives up.
    func testARefusedAccountsDownloadIsNotFetchedByTheWatchInstead() {
        link.testSetPhone(reachable: true, companion: true)
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a"), WX.song("b")], reason: "song")
        downloads.phoneFailed(itemId: "a", reason: WatchFileTransfer.mayNotDownload)
        XCTAssertEqual(status("a"), .error, "queued for the watch to fetch round the server's switch")
        XCTAssertEqual(downloads.record(for: "a")?.errorMessage, WatchFileTransfer.mayNotDownload)
        downloads.phoneFailed(itemId: "b", reason: "x")
        XCTAssertNotEqual(status("b"), .error, "any other reason: the watch tries itself")
    }

    /// A want is checked on every pass; what failed for good isn't fetched
    /// again by it.
    func testAWantDoesNotFetchAgainWhatFailedForGood() async {
        link.testSetPhone(reachable: true, companion: true)
        let request = WatchDownloadRequest(kind: .album, id: "al", title: "Al")
        downloads.keep(request, items: [WX.song("a")])
        downloads.testUpdate("a") { $0.status = .error; $0.finalFailure = true; $0.relayAskedAt = nil }
        link.testOutbox = []
        downloads.apply(plan: WatchMirrorPlan(wants: [request]))
        await downloads.mirrorSettled(within: .seconds(5))
        XCTAssertEqual(status("a"), .error)
        XCTAssertEqual(askedOfPhone, [])
    }

    func testTheWaitBeforeEachTryDoublesToFourHours() {
        XCTAssertEqual(WatchDownloads.autoRetryWait(0), 600)
        XCTAssertEqual(WatchDownloads.autoRetryWait(1), 1200)
        XCTAssertEqual(WatchDownloads.autoRetryWait(3), 4800)
        XCTAssertEqual(WatchDownloads.autoRetryWait(9), 4 * 60 * 60)
    }

    func testAPlanBookThatFailedIsQueuedAgainAfterItsWait() async {
        await planBooks(["b"])
        link.testSetPhone(reachable: true, companion: true)
        downloads.pump()
        downloads.phoneFailed(itemId: "b", reason: "The server stopped sending it")
        XCTAssertEqual(status("b"), .error)
        XCTAssertNotNil(downloads.record(for: "b")?.failedAt)
        link.testOutbox = []

        downloads.pump()
        XCTAssertEqual(status("b"), .error, "tried again before its wait was up")
        XCTAssertEqual(askedOfPhone, [])

        downloads.testUpdate("b") { $0.failedAt = Date().addingTimeInterval(-601) }
        downloads.pump()
        XCTAssertEqual(status("b"), .downloading, "ten minutes on, it is asked for again")
        XCTAssertEqual(askedOfPhone, ["b"])
        XCTAssertEqual(downloads.record(for: "b")?.autoRetries, 1)
        XCTAssertNil(downloads.record(for: "b")?.errorMessage)
    }

    func testItIsGivenUpAtTheLimit() async {
        await planBooks(["b"])
        link.testSetPhone(reachable: true, companion: true)
        downloads.pump()
        for n in 1...WatchDownloads.autoRetryLimit {
            downloads.phoneFailed(itemId: "b", reason: "x")
            XCTAssertEqual(status("b"), .error)
            // Long enough ago for any of the waits.
            downloads.testUpdate("b") { $0.failedAt = Date().addingTimeInterval(-5 * 60 * 60) }
            downloads.pump()
            XCTAssertEqual(status("b"), .downloading, "try \(n)")
            XCTAssertEqual(downloads.record(for: "b")?.autoRetries, n)
        }
        downloads.phoneFailed(itemId: "b", reason: "x")
        downloads.testUpdate("b") { $0.failedAt = Date().addingTimeInterval(-5 * 60 * 60) }
        link.testOutbox = []
        downloads.pump()
        XCTAssertEqual(status("b"), .error, "tried a sixth time by itself")
        XCTAssertEqual(askedOfPhone, [])
        // Retry by hand still works, and starts the count over.
        downloads.retry("b")
        XCTAssertEqual(downloads.record(for: "b")?.autoRetries, 0)
        XCTAssertEqual(status("b"), .downloading)
    }

    func testWhatTheServerSaysIsGoneIsNotTriedAgain() {
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.failed(itemId: "a", message: "It is no longer on the server", kind: .permanent)
        XCTAssertEqual(downloads.record(for: "a")?.finalFailure, true)
        downloads.testUpdate("a") { $0.failedAt = Date().addingTimeInterval(-5 * 60 * 60) }
        downloads.pump()
        XCTAssertEqual(status("a"), .error)
    }

    func testLandingClearsTheCountOfTries() async throws {
        downloads.enqueue([WX.song("a", seconds: 2)], reason: "song")
        downloads.testUpdate("a") { $0.autoRetries = 3; $0.failedAt = Date() }
        let url = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "audio.wav")
        await downloads.landed(itemId: "a", at: url, bytes: 1)
        XCTAssertEqual(status("a"), .complete)
        XCTAssertEqual(downloads.record(for: "a")?.autoRetries, 0)
        XCTAssertNil(downloads.record(for: "a")?.failedAt)
    }

    func testSyncNowTriesFailuresAgainAtOnce() {
        link.testSetPhone(reachable: true, companion: true)
        downloads.enqueue([WX.song("a"), WX.song("gone")], reason: "song")
        downloads.phoneFailed(itemId: "a", reason: "x")
        downloads.testUpdate("gone") { $0.status = .error; $0.finalFailure = true; $0.relayAskedAt = nil }
        XCTAssertEqual(status("a"), .error)
        link.testOutbox = []
        downloads.syncNow()
        XCTAssertEqual(status("a"), .downloading)
        XCTAssertEqual(status("gone"), .error, "asking again would get the same answer")
    }

    // MARK: 3. A whole file left unfiled

    func testAFileLeftUnfiledIsTakenUpAtLaunch() async throws {
        link.testSetPhone(reachable: true, companion: true)
        downloads.enqueue([WX.song("a", seconds: 2)], reason: "song")
        XCTAssertEqual(status("a"), .downloading)
        // The link kept the file; the app ended before the store took it.
        let left = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-\(UUID().uuidString).wav")
        link.testOutbox = []
        await downloads.testRelaunch(indexedAt: Date())
        let done = await eventually { self.status("a") == .complete }
        XCTAssertTrue(done, "the file was never taken up")
        XCTAssertFalse(exists(left), "still under its waiting name")
        XCTAssertNotNil(downloads.mediaURL(for: try XCTUnwrap(downloads.record(for: "a"))))
        XCTAssertTrue(sent.contains("landed:a"), "the phone is told, so it lets its copy go")
    }

    func testAFileLeftUnfiledForSomethingAlreadyHereIsSwept() async throws {
        downloads.enqueue([WX.song("a", seconds: 2)], reason: "song")
        let url = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "audio.wav")
        await downloads.landed(itemId: "a", at: url, bytes: 7)
        let left = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-old.wav")
        await downloads.testRelaunch(indexedAt: Date())
        let swept = await eventually { !self.exists(left) }
        XCTAssertTrue(swept, "a second copy was left on the watch")
        XCTAssertEqual(status("a"), .complete)
        XCTAssertTrue(exists(url), "the file in place is untouched")
    }

    func testAFileLeftUnfiledForNothingKnownIsSwept() async throws {
        let left = try WX.audioFile(seconds: 1, in: WatchDownloads.folder("ghost"), name: "received-ghost.wav")
        await downloads.testRelaunch(indexedAt: Date())
        let swept = await eventually { !self.exists(left) }
        XCTAssertTrue(swept)
    }

    /// The sweep must not take a file the link set down a moment ago and is
    /// about to hand to the store.
    func testAFileSetDownInThisRunIsLeftForTheLink() throws {
        downloads.enqueue([WX.song("x", seconds: 2)], reason: "song")
        let folder = WatchDownloads.folder("x")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let incoming = FileManager.default.temporaryDirectory.appendingPathComponent("in-\(UUID().uuidString)")
        try Data("small".utf8).write(to: incoming)
        let arrival = WatchLink.receive(incoming, metadata: [WatchFileTransfer.itemKey: "x", WatchFileTransfer.extensionKey: "m4a"],
                                        itemId: "x", folder: folder)
        guard case .whole(let url, _) = arrival else { return XCTFail("not whole: \(arrival)") }
        XCTAssertTrue(WatchLink.receivedThisRun(url))
        let check = WatchDownloads.checkFolders(against: downloads.records, indexedAt: Date())
        XCTAssertEqual(check.received.map(\.url.lastPathComponent), [url.lastPathComponent], "the check sees it")
        downloads.apply(check)
        XCTAssertTrue(exists(url), "swept from under the link")
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: 4. Nothing before launch has read the folders

    func testAnIndexBehindTheFoldersDoesNotFetchWhatHasLanded() async throws {
        link.testSetPhone(reachable: true, companion: true)
        downloads.enqueue([WX.song("a", seconds: 2)], reason: "song")
        let url = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "audio.wav")
        await downloads.landed(itemId: "a", at: url, bytes: 9)
        XCTAssertEqual(status("a"), .complete)
        // The app ended before the index was written: at the next launch
        // memory holds the index's older word, the folder the newer.
        downloads.testUpdate("a") { $0.status = .queued; $0.bytes = 0 }
        downloads.testUnsettleLaunch()
        link.testOutbox = []

        // What used to run in that moment: the pump, on the index's word.
        downloads.pump()
        downloads.enqueue([WX.song("n")], reason: "song")
        XCTAssertEqual(sent, [], "asked of the phone before the folders were read")
        XCTAssertNil(downloads.record(for: "n"), "queued before the folders were read")

        await downloads.testRelaunch(indexedAt: Date().addingTimeInterval(-3600))
        XCTAssertEqual(status("a"), .complete, "the finished record was written over")
        XCTAssertEqual(downloads.record(for: "a")?.bytes, 9)
        XCTAssertTrue(exists(url))
        XCTAssertEqual(askedOfPhone, ["n"], "only what is really missing is asked for, once launch has settled")
    }

    /// A file is often what starts the app. Its record can be in the folder
    /// and not yet in the index.
    func testAFileArrivingBeforeLaunchHasSettledIsKept() async throws {
        link.testSetPhone(reachable: true, companion: true)
        downloads.enqueue([WX.song("a", seconds: 2)], reason: "song")
        let written = await eventually { self.exists(WatchDownloads.folder("a").appendingPathComponent("meta.json")) }
        XCTAssertTrue(written)
        let file = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "arrived.wav")
        downloads.testLoseRecord("a", keepingFolder: true)
        downloads.testUnsettleLaunch()
        let store = downloads
        let taking = Task { await store.receivedFromPhone(itemId: "a", at: file, bytes: 5) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(exists(file), "thrown away on the index's word")
        await downloads.testRelaunch(indexedAt: Date().addingTimeInterval(-3600))
        await taking.value
        let done = await eventually { self.status("a") == .complete }
        XCTAssertTrue(done)
    }

    func testTheMirrorWaitsForLaunchToo() async {
        downloads.receivedFromPhone(books: WatchBooksContents(books: [WX.book("b")]))
        downloads.testUnsettleLaunch()
        downloads.apply(plan: WatchMirrorPlan(bookIds: ["b"]))
        await downloads.mirrorSettled(within: .seconds(1))
        XCTAssertNil(downloads.record(for: "b"))
        await downloads.testRelaunch(indexedAt: nil)
        await downloads.mirrorSettled(within: .seconds(5))
        XCTAssertNotNil(downloads.record(for: "b"), "the mirror runs once launch has settled")
    }

    /// A download the session is still running is rejoined with its task;
    /// one it has lost goes back in the queue.
    func testLaunchPlacesTheSessionsTasks() async {
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a"), WX.song("b")], reason: "song")
        downloads.testUpdate("a") { $0.status = .downloading }
        downloads.testUpdate("b") { $0.status = .downloading }
        downloads.testMapTask(7, to: "a")
        downloads.testMapTask(8, to: "b")
        // The records' files are written off the main thread; a launch
        // finds them written.
        let written = await eventually {
            ["a", "b"].allSatisfy { self.exists(WatchDownloads.folder($0).appendingPathComponent("meta.json")) }
        }
        XCTAssertTrue(written)
        await downloads.testRelaunch(indexedAt: nil, running: ["a": 7])
        XCTAssertEqual(downloads.testActive.itemId, "a")
        XCTAssertEqual(downloads.testActive.task, 7)
        XCTAssertEqual(status("b"), .queued)
        XCTAssertEqual(downloads.testTasks, [7: "a"])
    }

    /// A file that arrived as the app was started is still being measured
    /// when the session's tasks are placed: not a download that was lost.
    func testAFileBeingMeasuredAtLaunchIsNotFetchedAgain() async {
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.testUpdate("a") { $0.status = .downloading }
        downloads.testMapTask(7, to: "a")
        downloads.testSetLanding("a")
        let written = await eventually { self.exists(WatchDownloads.folder("a").appendingPathComponent("meta.json")) }
        XCTAssertTrue(written)
        await downloads.testRelaunch(indexedAt: nil)
        XCTAssertEqual(status("a"), .downloading, "queued again beside the file being measured")
        XCTAssertEqual(downloads.testTasks, [7: "a"])
    }

    // MARK: 5. Whose it is

    private var other: WatchCredentials {
        WatchCredentials(server: WX.server, userId: "ffffffffffffffffffffffffffffffff", userName: "other", serverId: "stub-server", token: "other-token")
    }
    private var otherKey: String { "\(WX.server)|ffffffffffffffffffffffffffffffff" }
    private func signIn(_ credentials: WatchCredentials) {
        link.apply(PhoneContext(revision: 1, credentials: credentials, mirror: WatchMirrorPlan(), sentAt: link.testLaterThanAnyContext()))
    }

    private func bookOnWatch(_ id: String, at seconds: Double, synced: Bool) {
        downloads.enqueue([WX.book(id, seconds: 3600)], reason: "book")
        downloads.testUpdate(id) { r in
            r.status = .complete
            r.positionTicks = WX.ticks(seconds)
            r.progressSynced = synced
            r.localChangedAt = Date().addingTimeInterval(-60)
            r.lastPlayedAt = Date().addingTimeInterval(-60)
        }
    }

    func testAnotherAccountDoesNotInheritWhereABookWasLeft() {
        downloads.accountChanged()
        XCTAssertEqual(downloads.listeningAccount, WX.accountKey)
        bookOnWatch("b", at: 1200, synced: true)

        signIn(other)
        XCTAssertEqual(downloads.listeningAccount, otherKey)
        let theirs = downloads.record(for: "b")
        XCTAssertEqual(theirs?.status, .complete, "the file is anybody's")
        XCTAssertEqual(theirs?.positionTicks, 0, "the book opened at somebody else's place")
        XCTAssertNil(theirs?.lastPlayedAt)

        // They listen a while; then the first account is back.
        downloads.noteProgress(itemId: "b", positionSeconds: 300)
        signIn(WX.credentials)
        XCTAssertEqual(downloads.record(for: "b")?.positionTicks, WX.ticks(1200), "their own place was lost")
        signIn(other)
        XCTAssertEqual(downloads.record(for: "b")?.positionTicks, WX.ticks(300))
    }

    /// What was playing when the sign-in changed is the last account's
    /// listening, and is noted as theirs.
    func testWhatIsPlayingStopsAndIsNotedAsTheLastAccounts() {
        downloads.accountChanged()
        bookOnWatch("b", at: 0, synced: true)
        let player = WatchPlayer.shared
        player.testLoad([WX.book("b", seconds: 3600)], position: 900, duration: 3600)
        XCTAssertTrue(player.isActive)

        signIn(other)
        XCTAssertFalse(player.isActive, "it plays on under the new sign-in")
        let events = WatchSyncQueue.shared.pending.filter { $0.itemId == "b" }
        XCTAssertFalse(events.isEmpty, "where it was left is lost")
        XCTAssertTrue(events.allSatisfy { $0.accountKey == WX.accountKey }, "noted as the new account's")
        XCTAssertEqual(downloads.record(for: "b")?.positionTicks, 0)
    }

    /// Books the phone sent for the last account carry their places.
    func testABookSentForTheLastAccountDoesNotCarryItsPlace() async {
        downloads.accountChanged()
        var book = WX.book("b")
        book.UserData = UserData(PlaybackPositionTicks: WX.ticks(900))
        downloads.receivedFromPhone(books: WatchBooksContents(books: [book]))
        signIn(other)
        downloads.apply(plan: WatchMirrorPlan(bookIds: ["b"]))
        await downloads.mirrorSettled(within: .seconds(5))
        XCTAssertNotNil(downloads.record(for: "b"))
        XCTAssertEqual(downloads.record(for: "b")?.positionTicks, 0)
    }

    func testListeningTheServerHasntHeardStaysWithWhoHeardIt() async {
        downloads.accountChanged()
        bookOnWatch("b", at: 1200, synced: false)
        signIn(other)

        XCTAssertEqual(sync.pending.map(\.itemId), ["b"], "queued before the records changed hands")
        XCTAssertEqual(sync.pending.first?.accountKey, WX.accountKey, "it would go to the server under the wrong name")
        XCTAssertEqual(sync.pending.first?.positionTicks, WX.ticks(1200))
        XCTAssertEqual(downloads.unsentBookEvents(except: []).count, 0, "nothing of theirs is left on the record to be sent as the new account's")
        XCTAssertFalse(sync.hasPending(for: "b"), "another account's waiting event says nothing of this one's place")

        // Straight to the server under the new sign-in: it stays behind.
        downloads.testSetNetwork(up: true, wifi: true)
        WatchStub.on("/System/Info/Public", json: "{}")
        await sync.flush()
        await settle(0.3)
        XCTAssertEqual(sync.pending.count, 1)
        XCTAssertTrue(WatchStub.requests("POST", path: "/Sessions/Playing/Stopped").isEmpty)
        XCTAssertTrue(WatchStub.requests("POST", path: "/UserPlayedItems/b").isEmpty)
    }

    func testWhatAnotherAccountAskedForWaitsForThem() {
        downloads.accountChanged()
        downloads.enqueue([WX.song("a")], reason: "song")
        XCTAssertEqual(downloads.record(for: "a")?.account, WX.accountKey)
        signIn(other)
        link.testSetPhone(reachable: true, companion: true)
        link.testOutbox = []
        downloads.pump()
        XCTAssertEqual(askedOfPhone, [], "fetched under an account that never asked for it")
        XCTAssertEqual(status("a"), .queued)

        // Their own ask is theirs.
        downloads.enqueue([WX.song("mine")], reason: "song")
        XCTAssertEqual(askedOfPhone, ["mine"])
        // And asking for the held one makes it theirs too.
        downloads.enqueue([WX.song("a")], reason: "song")
        XCTAssertEqual(downloads.record(for: "a")?.account, otherKey)
        XCTAssertTrue(askedOfPhone.contains("a"))
    }

    func testTheFirstAccountBackFindsItsQueueMoving() {
        downloads.accountChanged()
        downloads.enqueue([WX.song("a")], reason: "song")
        signIn(other)
        link.testSetPhone(reachable: true, companion: true)
        link.testOutbox = []
        signIn(WX.credentials)
        XCTAssertEqual(askedOfPhone, ["a"])
    }

    func testARecordFromBeforeAccountsBelongsToWhoeverIsHere() throws {
        let old = #"{"itemId":"a","name":"A","runTimeTicks":0,"isAudiobook":false,"fileName":"audio.m4a","status":"queued","bytes":0,"reasons":["song"]}"#
        let r = try JSONDecoder().decode(WatchRecord.self, from: Data(old.utf8))
        XCTAssertNil(r.account)
        XCTAssertFalse(downloads.isHeld(r))
        XCTAssertEqual(r.autoRetries, 0)
        XCTAssertFalse(r.finalFailure)
    }

    // MARK: 6. A download that won't play

    private func landed(_ id: String, book: Bool = false) async throws -> URL {
        downloads.enqueue([book ? WX.book(id, seconds: 2) : WX.song(id, seconds: 2)], reason: book ? "book" : "song")
        let url = try WX.audioFile(seconds: 2, in: WatchDownloads.folder(id), name: "audio.wav")
        await downloads.landed(itemId: id, at: url, bytes: 5)
        return url
    }

    func testAFileThatWontPlayIsRemovedAndFetchedAgain() async throws {
        let url = try await landed("a")
        link.testSetPhone(reachable: true, companion: true)
        link.testOutbox = []
        XCTAssertTrue(downloads.wontPlay("a", why: "Cannot Open"))
        XCTAssertFalse(exists(url), "the file that won't play is still taking room")
        XCTAssertEqual(status("a"), .downloading)
        XCTAssertEqual(askedOfPhone, ["a"])
        XCTAssertEqual(downloads.record(for: "a")?.playFailures, 1)
    }

    func testAFileThatKeepsNotPlayingIsGivenUpOn() async throws {
        _ = try await landed("a")
        XCTAssertTrue(downloads.wontPlay("a", why: "x"))
        for n in 2...3 {
            let url = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "audio.wav")
            await downloads.landed(itemId: "a", at: url, bytes: 5)
            XCTAssertEqual(downloads.wontPlay("a", why: "x"), n < 3, "time \(n)")
        }
        let r = try XCTUnwrap(downloads.record(for: "a"))
        XCTAssertEqual(r.status, .error)
        XCTAssertEqual(r.errorMessage, "This won't play on the watch")
        XCTAssertTrue(r.finalFailure, "it would be fetched a fourth time")
        // By hand it can still be asked for.
        downloads.retry("a")
        XCTAssertEqual(status("a"), .queued)
        XCTAssertEqual(downloads.record(for: "a")?.playFailures, 0)
    }

    func testWontPlayIsOnlyForWhatIsHere() {
        downloads.enqueue([WX.song("a")], reason: "song")
        XCTAssertFalse(downloads.wontPlay("a", why: "x"))
        XCTAssertFalse(downloads.wontPlay("nothing", why: "x"))
        XCTAssertEqual(status("a"), .queued)
    }

    func testThePlayerSaysWhatHappenedWhenTheFileWontOpen() async throws {
        let url = try await landed("b", book: true)
        // Paused, so nothing is opened from the server in its place.
        player.testLoad([downloads.record(for: "b")!.asItem], position: 1, playing: false)
        player.testFailLocalFile()
        XCTAssertFalse(exists(url))
        XCTAssertEqual(status("b"), .queued)
        XCTAssertEqual(player.errorMessage, WatchPlayer.wontPlayMessage(fetchingAgain: true))
        XCTAssertFalse(player.isPlaying)
    }

    // MARK: 8. Tasks and wakes

    /// A cancelled task's end can arrive after the item has been queued and
    /// started again. It used to unmap every task of the item, the new one
    /// with it, whose file was then thrown away.
    func testALateEndOfAnOldTaskLeavesTheNewOneAlone() {
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.testUpdate("a") { $0.status = .downloading }
        downloads.testMapTask(1, to: "a")
        downloads.testMapTask(2, to: "a", active: true)
        downloads.failed(itemId: "a", message: "cancelled late", kind: .server, task: 1)
        XCTAssertEqual(downloads.testTasks, [2: "a"], "the running task was unmapped")
        XCTAssertEqual(downloads.testActive.itemId, "a")
        XCTAssertEqual(downloads.testActive.task, 2)
        XCTAssertEqual(downloads.record(for: "a")?.attempts, 0, "not this try's failure")
        XCTAssertEqual(status("a"), .downloading)
    }

    func testTheEndOfTheRunningTaskFreesTheSlot() {
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.testUpdate("a") { $0.status = .downloading }
        downloads.testMapTask(2, to: "a", active: true)
        downloads.failed(itemId: "a", message: "Server error 500", kind: .server, task: 2)
        XCTAssertEqual(downloads.testTasks, [:])
        XCTAssertNil(downloads.testActive.itemId)
        XCTAssertEqual(downloads.record(for: "a")?.attempts, 1)
    }

    func testEveryBackgroundWakeIsAnswered() async {
        var answered = 0
        downloads.handleBackgroundEvents { answered += 1 }
        downloads.handleBackgroundEvents { answered += 1 }
        XCTAssertEqual(downloads.testWakesHeld, 2)
        downloads.testFinishEvents()
        let both = await eventually(15) { answered == 2 }
        XCTAssertTrue(both, "answered \(answered) of 2: a wake was dropped")
        XCTAssertEqual(downloads.testWakesHeld, 0)
    }

    // MARK: 10. Room

    func testAFailedWriteIsNotTheNetwork() {
        XCTAssertEqual(WatchDownloads.ownFailure(for: URLError(.cannotWriteToFile)), .storage)
        XCTAssertEqual(WatchDownloads.ownFailure(for: URLError(.cannotCreateFile)), .storage)
        XCTAssertEqual(WatchDownloads.ownFailure(for: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), .storage)
        XCTAssertEqual(WatchDownloads.ownFailure(for: CocoaError(.fileWriteOutOfSpace)), .storage)
        let wrapped = NSError(domain: NSURLErrorDomain, code: NSURLErrorUnknown,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
        XCTAssertEqual(WatchDownloads.ownFailure(for: wrapped), .storage)
        XCTAssertEqual(WatchDownloads.ownFailure(for: URLError(.timedOut)), .network)
        XCTAssertEqual(WatchDownloads.ownFailure(for: URLError(.networkConnectionLost)), .network)
        XCTAssertEqual(WatchDownloads.ownFailure(for: URLError(.badServerResponse)), .server)
        XCTAssertEqual(WatchDownloads.ownFailure(for: NSError(domain: "x", code: 1)), .server)
    }

    func testAFileTheWatchCouldntKeepWaitsForRoomAndSaysSo() {
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.testMapTask(4, to: "a", active: true)
        downloads.failed(itemId: "a", message: "No space left on device", kind: .storage, task: 4)
        // By the pump's sums there is room, so it is waiting again — but
        // not started again this minute.
        XCTAssertEqual(status("a"), .queued)
        XCTAssertNil(downloads.testActive.itemId, "started again at once, to fail the same way")
        XCTAssertEqual(downloads.record(for: "a")?.attempts, 1)
        // A disk that keeps refusing ends as a failure that says why.
        for _ in 1..<WatchDownloads.ownAttempts {
            downloads.failed(itemId: "a", message: "No space left on device", kind: .storage)
        }
        let r = downloads.record(for: "a")
        XCTAssertEqual(r?.status, .error, "tried for ever without a word")
        XCTAssertEqual(r?.errorMessage, WatchDownloads.couldntKeep)
        XCTAssertNotNil(r?.failedAt, "and is tried again later, like any failure that can pass")
    }

    func testWithNoRoomByThePumpsSumsItWaitsForRoom() {
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        WatchDownloads.testFreeBytes = 0
        downloads.failed(itemId: "a", message: "No space left on device", kind: .storage)
        XCTAssertEqual(status("a"), .error)
        XCTAssertEqual(downloads.record(for: "a")?.lackedSpace, true, "the pump queues it again when there is room")
    }

    /// A WAV in two pieces, the second parked as it would be had the disk
    /// been full when its turn came.
    private func parkLastPiece(of id: String) throws -> URL {
        let folder = WatchDownloads.folder(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let whole = try WX.audioFile(seconds: 2, in: FileManager.default.temporaryDirectory.appendingPathComponent("park-\(UUID().uuidString)"))
        let data = try Data(contentsOf: whole)
        let half = data.count / 2
        let first = FileManager.default.temporaryDirectory.appendingPathComponent("p0-\(UUID().uuidString)")
        try data.prefix(half).write(to: first)
        let m: [String: Any] = [
            WatchFileTransfer.itemKey: id, WatchFileTransfer.bytesKey: NSNumber(value: data.count), WatchFileTransfer.extensionKey: "wav",
            WatchFileTransfer.sendKey: "7-1", WatchFileTransfer.pieceKey: 0, WatchFileTransfer.piecesKey: 2,
            WatchFileTransfer.pieceBytesKey: NSNumber(value: half),
        ]
        XCTAssertEqual(WatchLink.receive(first, metadata: m, itemId: id, folder: folder),
                       .waiting(WatchPartial(itemId: id, send: "7-1", inPlace: 1)))
        let incoming = folder.appendingPathComponent("incoming-7-1")
        try data.suffix(from: half).write(to: incoming.appendingPathComponent("1.part"))
        return incoming
    }

    func testAPieceParkedForRoomIsJoinedWithoutAnotherArriving() throws {
        let folder = WatchDownloads.folder("x")
        _ = try parkLastPiece(of: "x")
        XCTAssertEqual(WatchLink.heldSend(in: folder, itemId: "x"), WatchPartial(itemId: "x", send: "7-1", inPlace: 1, parked: [1]))
        guard case .whole(let url, let bytes)? = WatchLink.joinParked(itemId: "x", folder: folder) else { return XCTFail("not joined") }
        XCTAssertEqual(url.pathExtension, "wav", "the send's own type, kept with its shape")
        XCTAssertTrue(url.lastPathComponent.hasPrefix(WatchLink.receivedPrefix))
        XCTAssertGreaterThan(bytes, 0)
        XCTAssertTrue(WatchLink.receivedThisRun(url))
        XCTAssertNil(WatchLink.heldSend(in: folder, itemId: "x"), "the send's folder is gone")
        XCTAssertNil(WatchLink.joinParked(itemId: "x", folder: folder), "nothing left to join")
    }

    func testAPieceStillMissingIsStillWaitedFor() throws {
        let folder = WatchDownloads.folder("x")
        let incoming = try parkLastPiece(of: "x")
        try FileManager.default.removeItem(at: incoming.appendingPathComponent("1.part"))
        XCTAssertEqual(WatchLink.joinParked(itemId: "x", folder: folder), .waiting(WatchPartial(itemId: "x", send: "7-1", inPlace: 1)))
    }

    func testThePumpJoinsWhatWasParkedAndTheFileLands() async throws {
        link.testSetPhone(reachable: true, companion: true)
        downloads.enqueue([WX.song("x", seconds: 2)], reason: "song")
        XCTAssertEqual(status("x"), .downloading)
        _ = try parkLastPiece(of: "x")
        downloads.phoneStillAtIt("x", partial: WatchPartial(itemId: "x", send: "7-1", inPlace: 1, parked: [1]))
        link.testOutbox = []
        downloads.testAllowParkedJoin()
        downloads.pump()
        let done = await eventually { self.status("x") == .complete }
        XCTAssertTrue(done, "the parked piece was never joined")
        XCTAssertTrue(sent.contains("landed:x"))
    }

    // MARK: 11. A runtime the server has wrong

    /// Thirty seconds by the server, twenty in the file: every arrival was
    /// thrown away, three times, and the item failed for good.
    func testTheSameShortLengthTwiceIsTheFilesLength() async throws {
        downloads.enqueue([WX.song("a", seconds: 30)], reason: "song")
        var url = try WX.audioFile(seconds: 20, in: WatchDownloads.folder("a"), name: "audio.wav")
        await downloads.landed(itemId: "a", at: url, bytes: 1)
        XCTAssertEqual(status("a"), .queued, "the first short arrival is still doubted")
        XCTAssertEqual(downloads.record(for: "a")?.shortSeconds ?? 0, 20, accuracy: 0.1)
        url = try WX.audioFile(seconds: 20, in: WatchDownloads.folder("a"), name: "audio.wav")
        await downloads.landed(itemId: "a", at: url, bytes: 1)
        let r = try XCTUnwrap(downloads.record(for: "a"))
        XCTAssertEqual(r.status, .complete, "the same length twice running is the file")
        XCTAssertEqual(Double(r.runTimeTicks) / 10_000_000, 20, accuracy: 0.1, "the record takes the file's length")
        XCTAssertNil(r.shortSeconds)
        XCTAssertTrue(exists(url))
    }

    func testSameLengthIsToTheSecondOrHalfAPercent() {
        XCTAssertTrue(WatchDownloads.sameLength(20, 20.8))
        XCTAssertFalse(WatchDownloads.sameLength(20, 21.5))
        XCTAssertTrue(WatchDownloads.sameLength(36000, 36150))
        XCTAssertFalse(WatchDownloads.sameLength(36000, 36400))
        XCTAssertFalse(WatchDownloads.sameLength(20, nil))
        XCTAssertFalse(WatchDownloads.sameLength(20, 0))
    }

    // MARK: 12. An account that may not download

    private func signIn(_ credentials: WatchCredentials = WX.credentials, mayDownload: Bool?) {
        link.apply(PhoneContext(
            revision: 1, credentials: credentials, mirror: WatchMirrorPlan(),
            sentAt: link.testLaterThanAnyContext(), mayDownload: mayDownload
        ))
    }

    /// Asked of the phone, which has then been away past its patience, on a
    /// watch with a network of its own.
    private func phoneGoneQuiet(on id: String) {
        link.testSetPhone(reachable: false, companion: true)
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song(id)], reason: "song")
        XCTAssertEqual(status(id), .downloading, "asked of the phone")
        downloads.testUpdate(id) { $0.relayAskedAt = Date().addingTimeInterval(-25 * 60) }
        link.testOutbox = []
        downloads.pump()
    }

    func testARefusedAccountsItemsStayWithAPhoneThatIsAway() {
        signIn(mayDownload: false)
        XCTAssertFalse(downloads.mayFetchItself)
        phoneGoneQuiet(on: "a")
        XCTAssertEqual(status("a"), .downloading)
        XCTAssertNotNil(downloads.record(for: "a")?.relayAskedAt, "taken back to fetch here, round the server's switch")
        XCTAssertFalse(sent.contains("cancelFetch:a"))
    }

    func testAPhoneThatDoesNotSayMeansAllowed() {
        signIn(mayDownload: false)
        signIn(mayDownload: nil)
        XCTAssertTrue(downloads.mayFetchItself)
        phoneGoneQuiet(on: "a")
        XCTAssertNil(downloads.record(for: "a")?.relayAskedAt)
        XCTAssertTrue(sent.contains("cancelFetch:a"), "fetched here, as before")
    }

    func testTheRefusalIsKeptForTheNextLaunchAndIsOneAccountsOwn() {
        signIn(mayDownload: false)
        downloads.testReloadRefusedAccounts()
        XCTAssertFalse(downloads.mayFetchItself, "forgotten by a launch, with the phone away to say it again")
        signIn(other, mayDownload: true)
        XCTAssertTrue(downloads.mayFetchItself, "one account's refusal was held against another")
        signIn(mayDownload: false)
        XCTAssertFalse(downloads.mayFetchItself)
    }

    /// No phone app to ask, and not allowed to fetch: said, not left waiting.
    func testARefusedAccountWithNoPhoneToAskIsTold() {
        signIn(mayDownload: false)
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        XCTAssertEqual(status("a"), .error)
        XCTAssertEqual(downloads.record(for: "a")?.errorMessage, WatchFileTransfer.mayNotDownload)
    }

    func testAPhoneGivingUpIsNotAReasonForARefusedAccountToFetchHere() {
        signIn(mayDownload: false)
        link.testSetPhone(reachable: true, companion: true)
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.phoneFailed(itemId: "a", reason: "x")
        XCTAssertEqual(status("a"), .error)
    }

    func testTheOneBeingFetchedHereStopsWhenTheAccountIsRefused() {
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.testUpdate("a") { $0.status = .downloading }
        downloads.testMapTask(7, to: "a", active: true)
        signIn(mayDownload: false)
        XCTAssertNil(downloads.testActive.itemId)
        XCTAssertEqual(status("a"), .error)
        XCTAssertEqual(downloads.record(for: "a")?.errorMessage, WatchFileTransfer.mayNotDownload)
    }

    func testWhatWasRefusedGoesOnceTheAccountMayDownload() {
        signIn(mayDownload: false)
        downloads.testSetNetwork(up: true, wifi: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        XCTAssertEqual(status("a"), .error)
        link.testSetPhone(reachable: true, companion: true)
        signIn(mayDownload: true)
        XCTAssertEqual(status("a"), .downloading)
        XCTAssertEqual(askedOfPhone, ["a"])
    }
}
