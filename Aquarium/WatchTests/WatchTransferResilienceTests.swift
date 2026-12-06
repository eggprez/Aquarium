//  What keeps a file from the phone arriving whole (Watch/WatchLink.swift,
//  Watch/WatchDownloads.swift): each transfer's checksum, a send in pieces
//  that carries on from what is already held, the word sent back to the
//  phone when a file lands or doesn't survive, what the watch says it holds
//  of a send, and the one-file index the app launches from.
//
//  `transferFile` never reaches the app in the simulator, so nothing here
//  goes through WatchConnectivity: files are handed to `WatchLink.receive`
//  the way the session's delegate hands them, in any order, twice, or
//  spoiled. The same round trip on a real pair is in WatchUITests/MANUAL.md.

import XCTest
@testable import AquariumWatch

final class WatchTransferResilienceTests: WatchUnitTestCase {
    private let pieceBytes = 4

    private func scratch() throws -> URL {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("resilience-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    /// One transfer's file as the system would hand it over, and its metadata.
    private func transfer(_ text: String, piece: Int? = nil, of count: Int = 1, total: Int, send: String? = "9-1",
                          sha: String? = nil, spoiled: Bool = false) throws -> (URL, [String: Any]) {
        let url = try scratch().appendingPathComponent("transfer")
        try Data((spoiled ? String(text.reversed()) + "!" : text).utf8).write(to: url)
        let honest = try scratch().appendingPathComponent("honest")
        try Data(text.utf8).write(to: honest)
        var m: [String: Any] = [WatchFileTransfer.itemKey: "x", WatchFileTransfer.bytesKey: NSNumber(value: total),
                                WatchFileTransfer.extensionKey: "m4a",
                                WatchFileTransfer.shaKey: sha ?? WatchFileTransfer.sha256(of: honest) ?? ""]
        if let piece, let send {
            m[WatchFileTransfer.sendKey] = send
            m[WatchFileTransfer.pieceKey] = piece
            m[WatchFileTransfer.piecesKey] = count
            m[WatchFileTransfer.pieceBytesKey] = NSNumber(value: pieceBytes)
        }
        return (url, m)
    }

    private func receive(_ t: (URL, [String: Any]), into folder: URL) -> WatchLink.Arrival {
        WatchLink.receive(t.0, metadata: t.1, itemId: "x", folder: folder)
    }

    private func text(_ arrival: WatchLink.Arrival) throws -> String? {
        guard case .whole(let url, _) = arrival else { return nil }
        return String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    // MARK: Checksums

    func testAWholeFileWithTheRightChecksumIsKept() throws {
        let dir = try scratch()
        let arrival = receive(try transfer("small", total: 5, send: nil), into: dir)
        XCTAssertEqual(try text(arrival), "small")
        guard case .whole(let url, let bytes) = arrival else { return XCTFail("not whole") }
        XCTAssertEqual(bytes, 5)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("received-"))
        XCTAssertEqual(url.pathExtension, "m4a")
    }

    /// A small file that went whole is reported as piece 0 with no send:
    /// the phone sends it again rather than fetching it again.
    func testAWholeFileThatChangedOnTheWayIsRefused() throws {
        let dir = try scratch()
        let spoiled = try transfer("small", total: 5, send: nil, spoiled: true)
        XCTAssertEqual(receive(spoiled, into: dir), .bad(send: nil, piece: 0, reason: "It arrived changed"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: spoiled.0.path), "what arrived is thrown away")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    func testAFileFromAPhoneThatSendsNoChecksumIsStillTaken() throws {
        var t = try transfer("small", total: 5, send: nil)
        t.1[WatchFileTransfer.shaKey] = nil
        XCTAssertEqual(try text(receive(t, into: try scratch())), "small")
    }

    /// Only the spoiled piece is refused: the ones either side of it stay,
    /// and the file is whole once that one piece comes again.
    func testASpoiledPieceIsRefusedAloneAndTheSendCarriesOn() throws {
        let dir = try scratch()
        XCTAssertEqual(receive(try transfer("AAAA", piece: 0, of: 3, total: 10), into: dir),
                       .waiting(WatchPartial(itemId: "x", send: "9-1", inPlace: 1)))
        XCTAssertEqual(receive(try transfer("BBBB", piece: 1, of: 3, total: 10, spoiled: true), into: dir),
                       .bad(send: "9-1", piece: 1, reason: "It arrived changed"))
        XCTAssertEqual(receive(try transfer("CC", piece: 2, of: 3, total: 10), into: dir),
                       .waiting(WatchPartial(itemId: "x", send: "9-1", inPlace: 1, parked: [2])))
        XCTAssertEqual(try text(receive(try transfer("BBBB", piece: 1, of: 3, total: 10), into: dir)), "AAAABBBBCC")
    }

    // MARK: A send that carries on

    /// The phone gives a send the same name each time it sends the same
    /// file, so a send started again goes into the partial already here.
    func testASendStartedAgainCarriesOnFromWhatIsHeld() throws {
        let dir = try scratch()
        _ = receive(try transfer("AAAA", piece: 0, of: 3, total: 10), into: dir)
        _ = receive(try transfer("BBBB", piece: 1, of: 3, total: 10), into: dir)
        // Started again: the phone, told what is held, sends only the last.
        XCTAssertEqual(try text(receive(try transfer("CC", piece: 2, of: 3, total: 10), into: dir)), "AAAABBBBCC")
    }

    func testAPieceAlreadyInPlaceIsDropped() throws {
        let dir = try scratch()
        _ = receive(try transfer("AAAA", piece: 0, of: 3, total: 10), into: dir)
        let again = try transfer("AAAA", piece: 0, of: 3, total: 10)
        XCTAssertEqual(receive(again, into: dir), .waiting(WatchPartial(itemId: "x", send: "9-1", inPlace: 1)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.0.path))
        let incoming = dir.appendingPathComponent("incoming-9-1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: incoming.appendingPathComponent("0.part").path), "not parked a second time")
        _ = receive(try transfer("BBBB", piece: 1, of: 3, total: 10), into: dir)
        XCTAssertEqual(try text(receive(try transfer("CC", piece: 2, of: 3, total: 10), into: dir)), "AAAABBBBCC")
    }

    /// A file fetched again is a different send: its pieces don't join the
    /// old one's.
    func testAnotherSendOfTheSameItemStartsAfresh() throws {
        let dir = try scratch()
        _ = receive(try transfer("AAAA", piece: 0, of: 2, total: 8), into: dir)
        XCTAssertEqual(receive(try transfer("ZZZZ", piece: 1, of: 2, total: 8, send: "8-2"), into: dir),
                       .waiting(WatchPartial(itemId: "x", send: "8-2", inPlace: 0, parked: [1])))
        XCTAssertEqual(try text(receive(try transfer("YYYY", piece: 0, of: 2, total: 8, send: "8-2"), into: dir)), "YYYYZZZZ")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).allSatisfy { $0.hasPrefix("received-") },
                      "the finished file only: both sends' folders are gone")
    }

    func testWhatIsHeldIsReadFromTheFolderAlone() throws {
        let dir = try scratch()
        XCTAssertNil(WatchLink.heldSend(in: dir, itemId: "x"))
        _ = receive(try transfer("AAAA", piece: 0, of: 4, total: 14), into: dir)
        _ = receive(try transfer("DD", piece: 3, of: 4, total: 14), into: dir)
        XCTAssertEqual(WatchLink.heldSend(in: dir, itemId: "x"), WatchPartial(itemId: "x", send: "9-1", inPlace: 1, parked: [3]))
    }

    /// The transfers of one long file in every order, some twice, one
    /// spoiled the first time: whatever the order, the file comes out whole
    /// and exactly once.
    func testAnyOrderWithRepeatsAndASpoiledPieceStillMakesTheFile() throws {
        let pieces = ["AAAA", "BBBB", "CCCC", "DDDD", "EEEE", "FF"]
        let total = pieces.joined().count
        var generator = SystemRandomNumberGenerator()
        for round in 0..<12 {
            let dir = try scratch()
            var order = Array(pieces.indices) + [1, 4]
            order.shuffle(using: &generator)
            let spoiledOnce = round % pieces.count
            var spoiled = false
            var wholes: [String] = []
            var again: [Int] = []
            for index in order {
                let spoil = index == spoiledOnce && !spoiled
                if spoil { spoiled = true }
                let arrival = receive(try transfer(pieces[index], piece: index, of: pieces.count, total: total, spoiled: spoil), into: dir)
                if case .bad(_, let piece, _) = arrival { again.append(try XCTUnwrap(piece)) }
                if let whole = try text(arrival) { wholes.append(whole) }
            }
            // What the phone sends again on the watch's word.
            for index in again {
                if let whole = try text(receive(try transfer(pieces[index], piece: index, of: pieces.count, total: total), into: dir)) {
                    wholes.append(whole)
                }
            }
            XCTAssertEqual(wholes.first, pieces.joined(), "round \(round), order \(order)")
            XCTAssertEqual(again, [spoiledOnce], "only the spoiled piece is asked for again")
        }
    }

    // MARK: Telling the phone

    private func askPhone(_ id: String, seconds: Double = 2) {
        link.testSetPhone(reachable: true, companion: true)
        downloads.enqueue([WX.song(id, seconds: seconds)], reason: "song")
        link.testOutbox = []
    }

    func testAFileFromThePhoneThatLandsIsConfirmed() async throws {
        askPhone("a")
        let incoming = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-x.wav")
        await downloads.receivedFromPhone(itemId: "a", at: incoming, bytes: 99)
        XCTAssertEqual(status("a"), .complete)
        XCTAssertEqual(sent, ["landed:a"], "the phone may let go of its copy")
    }

    /// Every piece passed its checksum, so a file that measures short was
    /// short when the phone had it: the phone is told with no piece named,
    /// and fetches it again.
    func testAFileFromThePhoneThatMeasuresShortIsSaidSo() async throws {
        askPhone("a", seconds: 30)
        let incoming = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-x.wav")
        await downloads.receivedFromPhone(itemId: "a", at: incoming, bytes: 99)
        XCTAssertEqual(sent.first, "arrivedBad:a:-:-")
        XCTAssertFalse(sent.contains("landed:a"))
    }

    func testAFileTheWatchFetchedItselfSaysNothingToThePhone() async throws {
        downloads.enqueue([WX.song("a", seconds: 2)], reason: "song")
        link.testOutbox = []
        let url = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "audio.wav")
        await downloads.landed(itemId: "a", at: url, bytes: 1)
        XCTAssertFalse(sent.contains("landed:a"))
    }

    /// The first `landed` may be what never arrived: a second delivery of
    /// the same file is answered with it again.
    func testASecondDeliveryIsConfirmedAgain() async throws {
        askPhone("a")
        let first = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-x.wav")
        await downloads.receivedFromPhone(itemId: "a", at: first, bytes: 99)
        link.testOutbox = []
        let again = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-y.wav")
        await downloads.receivedFromPhone(itemId: "a", at: again, bytes: 99)
        XCTAssertEqual(sent, ["landed:a"])
    }

    /// The phone still sending pieces of something that has landed: what
    /// arrived goes, and it is told again that the item is done with.
    func testAPieceForSomethingAlreadyHereIsLetGo() async throws {
        askPhone("a")
        let first = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-x.wav")
        await downloads.receivedFromPhone(itemId: "a", at: first, bytes: 99)
        link.testOutbox = []
        let folder = WatchDownloads.folder("a")
        let stray = folder.appendingPathComponent("incoming-9-1", isDirectory: true)
        try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
        downloads.phoneStillAtIt("a", partial: WatchPartial(itemId: "a", send: "9-1", inPlace: 1))
        XCTAssertEqual(sent, ["landed:a"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: stray.path))
        XCTAssertTrue(downloads.partialsHeld.isEmpty)
    }

    func testWhatIsHeldOfASendIsToldWhileTheItemIsAwaited() async throws {
        askPhone("a")
        let partial = WatchPartial(itemId: "a", send: "9-1", inPlace: 2, parked: [5])
        downloads.phoneStillAtIt("a", partial: partial)
        XCTAssertEqual(downloads.partialsHeld, [partial])
        // Landed: nothing is held of it any more.
        let incoming = try WX.audioFile(seconds: 2, in: WatchDownloads.folder("a"), name: "received-x.wav")
        await downloads.receivedFromPhone(itemId: "a", at: incoming, bytes: 99)
        XCTAssertTrue(downloads.partialsHeld.isEmpty)
    }

    // MARK: The index the app launches from

    /// Launch reads one file. The folders stay the truth, and what they
    /// say that the index didn't is found off the main thread afterwards.
    func testTheFoldersCorrectAnIndexThatIsBehind() async throws {
        downloads.enqueue([WX.song("kept", seconds: 2), WX.song("gone", seconds: 2), WX.song("done", seconds: 2)], reason: "song")
        // Enqueue writes each record in the background; let those land
        // before the folders are arranged by hand.
        await settle(0.5)
        let kept = try XCTUnwrap(downloads.record(for: "kept"))
        var done = try XCTUnwrap(downloads.record(for: "done"))
        done.status = .complete
        done.fileName = "audio.m4a"
        let indexed = [kept, try XCTUnwrap(downloads.record(for: "gone")), done]
        let indexedAt = Date().addingTimeInterval(-60)
        // On disk since the index was written: "gone" was deleted, "late"
        // was queued, and "done" has lost its file.
        try? FileManager.default.removeItem(at: WatchDownloads.folder("gone"))
        for id in ["kept", "done"] { try write(indexed.first { $0.itemId == id }!, at: indexedAt.addingTimeInterval(-600)) }
        try write(WatchRecord(item: WX.song("late", seconds: 2), reasons: ["song"], automatic: false), at: Date())

        let check = WatchDownloads.checkFolders(against: indexed, indexedAt: indexedAt)
        XCTAssertEqual(check.gone, ["gone"])
        XCTAssertEqual(check.newer.map(\.itemId), ["late"])
        XCTAssertEqual(check.fileMissing, ["done"])
    }

    func testARecordTouchedSinceLaunchIsNotOverwrittenByTheCheck() {
        downloads.enqueue([WX.song("a", seconds: 2)], reason: "song")
        var stale = downloads.record(for: "a")!
        stale.name = "An older name"
        var check = WatchDownloads.FolderCheck()
        check.newer = [stale]
        check.gone = ["a"]
        downloads.apply(check)
        XCTAssertEqual(downloads.record(for: "a")?.name, "Song a", "this run's word is newer than the folders'")
    }

    func testTheCheckBringsInWhatTheIndexNeverHad() {
        var check = WatchDownloads.FolderCheck()
        check.newer = [WatchRecord(item: WX.song("late", seconds: 2), reasons: ["song"], automatic: false)]
        check.partials = [WatchPartial(itemId: "late", send: "9-1", inPlace: 3)]
        downloads.apply(check)
        XCTAssertEqual(status("late"), .queued)
    }

    func testTheIndexIsWrittenAndReadBack() async throws {
        downloads.enqueue([WX.song("a", seconds: 2), WX.book("b")], reason: "song")
        downloads.handOffToPhone()
        let found = await eventually { WatchDownloads.loadIndex()?.records.count == 2 }
        XCTAssertTrue(found, "put away, the index is written at once")
        XCTAssertEqual(Set(WatchDownloads.loadIndex()?.records.map(\.itemId) ?? []), ["a", "b"])
    }

    private func write(_ record: WatchRecord, at date: Date) throws {
        let folder = WatchDownloads.folder(record.itemId)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let meta = folder.appendingPathComponent("meta.json")
        try JSONEncoder().encode(record).write(to: meta)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: meta.path)
    }
}
