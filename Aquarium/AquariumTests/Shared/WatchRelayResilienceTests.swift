//  What keeps a file on its way to the watch when something goes wrong
//  (Core/WatchLink.swift), owned by the Watch suite: the phone keeps its
//  copy until the watch confirms it, a piece that fails goes again alone,
//  a send that stops moving is started again, a fetch that fails is tried
//  again before the watch is told, and nothing is sent to a watch that has
//  said it is out of room. iPhone only.
//
//  WatchConnectivity is not driven — `transferFile` never reaches a watch
//  app in the simulator. The link's DEBUG seams stand in for it:
//  `testTransfers` collects what would have been handed over, `testFinish`
//  ends one the way the session's delegate would (with an error or
//  without), and `testHear` is a message from the watch. The same on a real
//  pair is in WatchUITests/MANUAL.md.

#if os(iOS)
import WatchConnectivity
import XCTest
@testable import Aquarium

@MainActor
final class WatchRelayResilienceTests: XCTestCase {
    private var link: WatchLink { .shared }
    private let mb = 1024 * 1024

    override func setUp() async throws {
        try XCTSkipUnless(TestRuntime.isUITest, "run with TestPlans/Unit.xctestplan (the host must be in test mode)")
        link.testResetRelay()
    }

    override func tearDown() async throws {
        guard TestRuntime.isUITest else { return }
        link.testEndRelay()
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

    private var transfers: [(file: URL, metadata: [String: Any])] { link.testTransfers ?? [] }
    private func row(_ id: String) -> RelayItem? { link.relayItems.first { $0.id == id } }
    private func pieces(_ id: String) -> [Int] {
        transfers.filter { $0.metadata[WatchFileTransfer.itemKey] as? String == id }
            .compactMap { $0.metadata[WatchFileTransfer.pieceKey] as? Int }.sorted()
    }
    private func index(ofPiece piece: Int) -> Int? {
        transfers.firstIndex { $0.metadata[WatchFileTransfer.pieceKey] as? Int == piece }
    }
    private var toldTheWatchItFailed: Bool {
        (link.testOutbox ?? []).contains { if case .fetchFailed = $0 { true } else { false } }
    }

    /// Nine megabytes, each piece different from the others: three pieces.
    private func long() -> Data {
        var data = Data(count: 9 * mb)
        for i in 0..<9 { data[i * mb] = UInt8(i + 1) }
        return data
    }

    /// A long file handed over and its three pieces queued.
    private func stageLong(_ id: String = "big") async -> String {
        link.testStage(id, data: long())
        await eventually { self.pieces(id).count == 3 }
        return transfers.first?.metadata[WatchFileTransfer.sendKey] as? String ?? ""
    }

    private func awaiting(_ ids: [String], free: Int64? = nil, partials: [WatchPartial]? = nil) -> [String: Any] {
        WatchSync.pack(WatchContext(revision: 1, inventory: WatchInventory(freeBytes: free), awaitingPhone: ids,
                                    playlistIds: [], wants: nil, partials: partials, signedIn: true))
    }

    // MARK: Where a fetched file waits

    func testFetchedFilesWaitOutsideTheTemporaryFolder() {
        let path = WatchLink.relayFolder.path
        XCTAssertFalse(path.hasPrefix(FileManager.default.temporaryDirectory.path), "tmp is the system's to clear")
        XCTAssertTrue(path.contains("Application Support"))
        // A new URL: one that has been asked before remembers its answer.
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        XCTAssertEqual((try? folder.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup, true)
    }

    // MARK: Delivered means the watch says so

    func testASmallFileGoesWholeWithItsChecksum() async throws {
        let data = Data("a small song".utf8)
        let file = link.testStage("s", data: data)
        await eventually { self.transfers.count == 1 }
        let m = try XCTUnwrap(transfers.first?.metadata)
        XCTAssertEqual(m[WatchFileTransfer.shaKey] as? String, WatchFileTransfer.sha256(of: file))
        XCTAssertNil(m[WatchFileTransfer.sendKey], "one transfer, no pieces")
        XCTAssertEqual(m[WatchFileTransfer.bytesKey] as? Int64, Int64(data.count))
        XCTAssertEqual(row("s")?.stage, .sending)
    }

    /// It used to be called delivered, and the phone's copy deleted, the
    /// moment WatchConnectivity reported no error.
    func testThePhoneKeepsItsCopyUntilTheWatchSaysItLanded() async {
        link.testStage("s", data: Data("a small song".utf8))
        await eventually { self.transfers.count == 1 }
        link.testFinish(0)
        XCTAssertEqual(row("s")?.stage, .confirming)
        XCTAssertNotNil(link.testStagedFile("s"), "kept: a file lost on the watch is sent again, not fetched again")
        XCTAssertFalse(RelayItem.Stage.confirming.isFinished)
        link.testHear(.landed(itemId: "s"))
        XCTAssertNil(row("s"))
        XCTAssertNil(link.testStagedFile("s"))
    }

    /// A watch too old to say `landed`, or whose word went astray, still
    /// stops listing the item as awaited.
    func testAWatchThatNoLongerAwaitsItHasIt() async {
        link.testStage("s", data: Data("a small song".utf8))
        await eventually { self.transfers.count == 1 }
        link.testFinish(0)
        link.apply(awaiting([]))
        XCTAssertNil(row("s"))
        XCTAssertNil(link.testStagedFile("s"))
    }

    func testAskedAgainAfterItCrossedTheFileGoesAgainFromHere() async {
        link.testStage("s", data: Data("a small song".utf8))
        await eventually { self.transfers.count == 1 }
        link.testFinish(0)
        link.testHear(.fetch(itemId: "s"))
        await eventually { self.transfers.count == 1 }
        XCTAssertEqual(transfers.count, 1, "sent again from the copy kept here")
        XCTAssertEqual(row("s")?.stage, .sending)
        XCTAssertEqual(row("s")?.sendTries, 1)
        XCTAssertTrue(link.fetchQueue.isEmpty, "not fetched from the server again")
    }

    func testARowNeverConfirmedIsLetGoAfterTwoDays() async {
        link.testStage("s", data: Data("a small song".utf8))
        await eventually { self.transfers.count == 1 }
        link.testFinish(0)
        link.tidyRelay(now: Date().addingTimeInterval(47 * 3600))
        XCTAssertNotNil(row("s"))
        link.tidyRelay(now: Date().addingTimeInterval(49 * 3600))
        XCTAssertNil(row("s"))
    }

    // MARK: Pieces

    func testALongFileGoesInPiecesEachWithItsChecksum() async throws {
        let send = await stageLong()
        XCTAssertEqual(pieces("big"), [0, 1, 2])
        XCTAssertFalse(send.isEmpty)
        for t in transfers {
            XCTAssertEqual(t.metadata[WatchFileTransfer.sendKey] as? String, send, "one send")
            XCTAssertEqual(t.metadata[WatchFileTransfer.piecesKey] as? Int, 3)
            XCTAssertEqual(t.metadata[WatchFileTransfer.shaKey] as? String, WatchFileTransfer.sha256(of: t.file))
            XCTAssertEqual(t.metadata[WatchFileTransfer.pieceBytesKey] as? Int64, WatchFileTransfer.pieceBytes)
        }
        let sizes = try transfers.map { try FileManager.default.attributesOfItem(atPath: $0.file.path)[.size] as? Int }
        XCTAssertEqual(sizes, [4 * mb, 4 * mb, mb])
    }

    func testTheSameFileIsTheSameSendEveryTime() async throws {
        let file = link.testStage("s", data: long())
        let bytes = Int64(9 * mb)
        let first = WatchLink.sendId(file, bytes: bytes)
        XCTAssertEqual(WatchLink.sendId(file, bytes: bytes), first)
        // Fetched again, the file is written anew: a new send.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(120)], ofItemAtPath: file.path)
        XCTAssertNotEqual(WatchLink.sendId(file, bytes: bytes), first)
    }

    /// One piece failing used to end the whole send, delete the fetched
    /// file and tell the watch the phone had failed.
    func testAPieceThatFailsGoesAgainByItself() async throws {
        await stageLong()
        link.testFinish(try XCTUnwrap(index(ofPiece: 1)), error: URLError(.timedOut))
        await eventually { self.pieces("big") == [0, 1, 2] }
        XCTAssertEqual(pieces("big"), [0, 1, 2], "piece 2 again, the others untouched")
        XCTAssertEqual(row("big")?.stage, .sending)
        XCTAssertNotNil(link.testStagedFile("big"))
        XCTAssertFalse(toldTheWatchItFailed)
    }

    func testAPieceWhoseFileHasGoneIsCutAgain() async throws {
        await stageLong()
        let at = try XCTUnwrap(index(ofPiece: 2))
        let lost = transfers[at]
        try FileManager.default.removeItem(at: lost.file)
        link.testFinish(at, error: URLError(.timedOut))
        await eventually { self.pieces("big") == [0, 1, 2] }
        let again = try XCTUnwrap(transfers.first { $0.metadata[WatchFileTransfer.pieceKey] as? Int == 2 })
        XCTAssertEqual(WatchFileTransfer.sha256(of: again.file), lost.metadata[WatchFileTransfer.shaKey] as? String)
    }

    func testAPieceThatKeepsFailingPutsTheSendDownForLater() async throws {
        await stageLong()
        for _ in 0..<3 {
            link.testFinish(try XCTUnwrap(index(ofPiece: 1)), error: URLError(.timedOut))
            await eventually { self.pieces("big") == [0, 1, 2] }
        }
        link.testFinish(try XCTUnwrap(index(ofPiece: 1)), error: URLError(.timedOut))
        XCTAssertTrue(pieces("big").isEmpty, "what was in flight is cancelled")
        let r = try XCTUnwrap(row("big"))
        XCTAssertEqual(r.stage, .sending, "put down, not failed")
        XCTAssertEqual(r.sendTries, 1)
        XCTAssertNotNil(r.retryAt)
        XCTAssertNotNil(link.testStagedFile("big"), "the fetched file stays for the next try")
        XCTAssertFalse(toldTheWatchItFailed)
        // The wait over, it goes again.
        link.resumeIdleSends(force: true)
        await eventually { self.pieces("big").count == 3 }
        XCTAssertEqual(pieces("big"), [0, 1, 2])
    }

    func testAllPiecesAcrossIsNotYetDelivered() async throws {
        await stageLong()
        link.testFinish(0)
        XCTAssertEqual(row("big")?.stage, .sending)
        link.testFinish(0)
        link.testFinish(0)
        XCTAssertEqual(row("big")?.stage, .confirming)
        XCTAssertNotNil(link.testStagedFile("big"))
    }

    // MARK: What the watch says back

    func testAPieceTheWatchRefusedIsSentAgainAlone() async throws {
        let send = await stageLong()
        link.testFinish(try XCTUnwrap(index(ofPiece: 1)))
        XCTAssertEqual(pieces("big"), [0, 2])
        link.testHear(.arrivedBad(itemId: "big", send: send, piece: 1, reason: "It arrived changed"))
        await eventually { self.pieces("big") == [0, 1, 2] }
        XCTAssertEqual(pieces("big"), [0, 1, 2])
        XCTAssertTrue(link.fetchQueue.isEmpty)
    }

    func testARefusalForAnEarlierSendIsIgnored() async {
        await stageLong()
        link.testHear(.arrivedBad(itemId: "big", send: "1-1", piece: 1, reason: "It arrived changed"))
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(pieces("big"), [0, 1, 2])
    }

    /// Every piece passed its checksum and the file still measured short
    /// on the watch: the phone's copy was short, so it is fetched again.
    func testAFileThatMeasuredShortOnTheWatchIsFetchedAgain() async throws {
        await stageLong()
        for _ in 0..<3 { link.testFinish(0) }
        link.testHear(.arrivedBad(itemId: "big", send: nil, piece: nil, reason: "It measured 2s of 30s on the watch"))
        XCTAssertNil(link.testStagedFile("big"), "the short copy is thrown away")
        let r = try XCTUnwrap(row("big"))
        XCTAssertEqual(r.stage, .waiting)
        XCTAssertNotNil(r.retryAt)
        XCTAssertTrue(link.fetchQueue.contains("big"))
        XCTAssertFalse(toldTheWatchItFailed)
    }

    /// Started again, a send leaves out the pieces the watch says it holds.
    func testOnlyWhatTheWatchLacksIsSentWhenASendStartsAgain() async throws {
        let send = await stageLong()
        link.apply(awaiting(["big"], partials: [WatchPartial(itemId: "big", send: send, inPlace: 2)]))
        link.testUpdateRelay("big") { $0.movedAt = Date().addingTimeInterval(-11 * 60) }
        link.testHear(.cancelFetch(itemId: "nothing"))
        link.checkStuckSends()
        await eventually { self.pieces("big") == [2] }
        XCTAssertEqual(pieces("big"), [2])
    }

    func testAPartialOfAnotherSendIsNoReasonToLeaveAnythingOut() async throws {
        await stageLong()
        link.apply(awaiting(["big"], partials: [WatchPartial(itemId: "big", send: "1-1", inPlace: 2)]))
        link.testUpdateRelay("big") { $0.movedAt = Date().addingTimeInterval(-11 * 60) }
        link.testHear(.cancelFetch(itemId: "nothing"))
        let before = transfers.first?.metadata["attempt"] as? String
        link.checkStuckSends()
        await eventually { self.pieces("big").count == 3 && self.transfers.first?.metadata["attempt"] as? String != before }
        XCTAssertEqual(pieces("big"), [0, 1, 2])
    }

    // MARK: A send that stops moving

    /// It was only ever labelled. Now it is started again — once the watch
    /// has been heard from since it last moved, which rules out a watch
    /// that is merely out of reach.
    func testASendThatHasStoppedIsStartedAgainOnceTheWatchIsAwake() async throws {
        await stageLong()
        let first = transfers.first?.metadata["attempt"] as? String
        link.testUpdateRelay("big") { $0.movedAt = Date().addingTimeInterval(-11 * 60) }
        link.checkStuckSends()
        XCTAssertEqual(transfers.first?.metadata["attempt"] as? String, first, "a watch not heard from may be out of reach: left alone")
        XCTAssertNil(row("big")?.sendTries)

        link.testHear(.cancelFetch(itemId: "nothing"))
        link.checkStuckSends()
        await eventually { self.pieces("big").count == 3 && self.transfers.first?.metadata["attempt"] as? String != first }
        XCTAssertNotEqual(transfers.first?.metadata["attempt"] as? String, first, "handed over afresh")
        XCTAssertEqual(row("big")?.sendTries, 1)
        XCTAssertNotNil(row("big")?.note)
        XCTAssertFalse(toldTheWatchItFailed)
    }

    func testEachRestartDoublesTheWaitBeforeTheNext() async throws {
        await stageLong()
        link.testHear(.cancelFetch(itemId: "nothing"))
        link.testUpdateRelay("big") { $0.sendTries = 1; $0.movedAt = Date().addingTimeInterval(-11 * 60) }
        let first = transfers.first?.metadata["attempt"] as? String
        link.checkStuckSends(now: Date().addingTimeInterval(120))
        XCTAssertEqual(transfers.first?.metadata["attempt"] as? String, first, "thirteen minutes is not yet twenty")
        XCTAssertEqual(row("big")?.sendTries, 1)
    }

    func testASendQuietForHalfADayIsStartedAgainWhatever() async throws {
        await stageLong()
        link.testUpdateRelay("big") { $0.movedAt = Date().addingTimeInterval(-13 * 3600) }
        link.checkStuckSends()
        XCTAssertEqual(row("big")?.sendTries, 1)
    }

    // MARK: Room on the watch

    func testNothingIsSentToAWatchThatSaysItIsOutOfRoom() async throws {
        link.apply(awaiting(["big"], free: 20 * 1024 * 1024))
        link.testStage("big", data: long())
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(transfers.isEmpty)
        let held = try XCTUnwrap(row("big"))
        XCTAssertEqual(held.stage, .sending)
        XCTAssertTrue(held.note?.hasPrefix("The watch is out of room") == true, held.note ?? "no note")
        XCTAssertNotNil(link.testStagedFile("big"))
        // The watch says it has room again: the send goes by itself.
        link.apply(awaiting(["big"], free: 4 * 1024 * 1024 * 1024))
        await eventually { self.pieces("big").count == 3 }
        XCTAssertEqual(pieces("big"), [0, 1, 2])
        XCTAssertNil(row("big")?.note)
    }

    func testOutOfRoomOnTheWayHoldsTheSendRatherThanFailingIt() async throws {
        await stageLong()
        let full = NSError(domain: WCErrorDomain, code: WCError.Code.insufficientSpace.rawValue)
        link.testFinish(0, error: full)
        let r = try XCTUnwrap(row("big"))
        XCTAssertEqual(r.stage, .sending)
        XCTAssertEqual(r.note, "The watch is out of room")
        XCTAssertTrue((r.retryAt ?? .distantPast) > Date().addingTimeInterval(20 * 60))
        XCTAssertTrue(pieces("big").isEmpty)
        XCTAssertNotNil(link.testStagedFile("big"))
        XCTAssertFalse(toldTheWatchItFailed)
    }

    // MARK: A fetch that fails

    func testTheWaitBetweenTriesDoublesUpToAnHour() {
        XCTAssertEqual(WatchLink.backoff(1), 60)
        XCTAssertEqual(WatchLink.backoff(2), 120)
        XCTAssertEqual(WatchLink.backoff(4), 480)
        XCTAssertEqual(WatchLink.backoff(20), 3600)
    }

    /// The watch used to be told at the first failure; a real watch, which
    /// can seldom fetch for itself, showed an error and waited an hour.
    func testAFetchThatFailsIsTriedAgainBeforeTheWatchIsTold() throws {
        link.testFailFetch("f", reason: "The server stopped sending it")
        var r = try XCTUnwrap(row("f"))
        XCTAssertEqual(r.stage, .waiting)
        XCTAssertEqual(r.tries, 1)
        XCTAssertEqual(r.failure, "The server stopped sending it")
        XCTAssertTrue((r.retryAt ?? .distantPast) > Date().addingTimeInterval(30))
        XCTAssertTrue(link.fetchQueue.contains("f"), "back in the queue")
        XCTAssertFalse(toldTheWatchItFailed)

        for _ in 0..<5 { link.testFailFetch("f", reason: "x") }
        XCTAssertEqual(row("f")?.tries, 6)
        XCTAssertFalse(toldTheWatchItFailed, "six tries, still the phone's")
        link.testFailFetch("f", reason: "x")
        r = try XCTUnwrap(row("f"))
        XCTAssertEqual(r.stage, .failed)
        XCTAssertNil(r.retryAt)
        XCTAssertTrue(toldTheWatchItFailed)
    }

    func testAFailureThatWontPassIsToldAtOnce() {
        link.testFailFetch("f", reason: "The server refused the sign-in", permanent: true)
        XCTAssertEqual(row("f")?.stage, .failed)
        XCTAssertTrue(toldTheWatchItFailed)
    }

    func testTheWatchAskingAgainEndsTheWaitUnlessItOnlyJustFailed() {
        link.testFailFetch("f", reason: "x")
        link.testHear(.fetch(itemId: "f"))
        XCTAssertNotNil(row("f")?.retryAt, "it failed a moment ago")
    }

    // MARK: The row

    func testARowFromBeforeTheseFieldsStillReads() throws {
        let old = Data(#"[{"id":"x","stage":"sending","updatedAt":784000000,"transferFraction":0.5}]"#.utf8)
        let rows = try JSONDecoder().decode([RelayItem].self, from: old)
        XCTAssertEqual(rows.first?.stage, .sending)
        XCTAssertNil(rows.first?.sendTries)
        XCTAssertNil(rows.first?.retryAt)
    }

    func testSomethingOwedToTheWatchIsWorkForTheBackground() async {
        XCTAssertFalse(link.relayItems.contains { !$0.stage.isFinished })
        link.testStage("s", data: Data("a small song".utf8))
        XCTAssertTrue(link.hasRelayWork)
    }
}
#endif
