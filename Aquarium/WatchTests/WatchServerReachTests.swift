//  The watch's own way to the server, and what holds it up when that way
//  fails (Watch/WatchClient.swift, WatchLink.swift, WatchDownloads.swift,
//  WatchPlayer.swift, WatchImages.swift):
//
//  - a request that fails in a passing way is tried again on new
//    connections before the server is called out of reach;
//  - a list that still can't be read is read through the phone when the
//    phone is in reach, and the watch's own route is looked at again later;
//  - a download of the watch's own waits out a lost network and is never
//    counted out for it, and carries on from where it was cut off;
//  - the path monitor's "no network" is checked against the server's word;
//  - a stream that fails or stalls is opened again where it stood.
//
//  No network: the client answers through `testTransport`, and the phone is
//  `link.testRelay`. The same on a real watch is in WatchUITests/MANUAL.md.

import Foundation
import XCTest
@testable import AquariumWatch

@MainActor
final class WatchServerReachTests: WatchUnitTestCase {
    /// How many requests the watch made by itself.
    private var direct = 0
    /// How many times the phone was asked to read.
    private var relayed: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        direct = 0
        relayed = []
    }

    private func answer(_ request: URLRequest, _ status: Int = 200, _ body: Data = Data()) -> (Data, URLResponse) {
        (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    /// The watch's own route fails every time with `code`.
    private func failDirect(_ code: URLError.Code = .networkConnectionLost) {
        client.testTransport = { [weak self] _ in
            self?.direct += 1
            throw URLError(code)
        }
    }

    /// The phone answers every read with `body`, cut into pieces the way
    /// the phone cuts them.
    private func phoneAnswers(_ body: Data, pieceBytes: Int = WatchRelay.pieceBytes) {
        let packed = WatchRelay.pack(body)!
        let count = max(1, (packed.count + pieceBytes - 1) / pieceBytes)
        link.testRelay = { [weak self] message in
            guard case .relayGet(let path, let server, let userId, _, let piece) = message else { return nil }
            if piece == 0 { self?.relayed.append(path.components(separatedBy: "?")[0]) }
            guard server == WX.server, userId == WX.userId, piece < count else { return WatchReply(ok: false) }
            return WatchReply(ok: true, body: packed.subdata(in: piece * pieceBytes ..< min((piece + 1) * pieceBytes, packed.count)), pieces: count)
        }
    }

    // MARK: Trying again

    func testWhenAnotherTryIsWorthIt() {
        XCTAssertEqual(JellyfinClient.retryDelay(tries: 1, allowed: 2, code: .networkConnectionLost, elapsed: 0), 0.4)
        XCTAssertEqual(JellyfinClient.retryDelay(tries: 2, allowed: 2, code: .secureConnectionFailed, elapsed: 1), 0.8)
        XCTAssertNil(JellyfinClient.retryDelay(tries: 3, allowed: 2, code: .networkConnectionLost, elapsed: 1), "tried enough")
        XCTAssertNil(JellyfinClient.retryDelay(tries: 1, allowed: 0, code: .networkConnectionLost, elapsed: 0), "none allowed")
        XCTAssertNotNil(JellyfinClient.retryDelay(tries: 1, allowed: 2, code: .timedOut, elapsed: 20))
        XCTAssertNil(JellyfinClient.retryDelay(tries: 2, allowed: 2, code: .timedOut, elapsed: 20), "a second timeout is taken at its word")
        XCTAssertNil(JellyfinClient.retryDelay(tries: 1, allowed: 2, code: .networkConnectionLost, elapsed: 26), "somebody has waited long enough")
        XCTAssertNil(JellyfinClient.retryDelay(tries: 1, allowed: 2, code: .badURL, elapsed: 0), "not the passing kind")
        XCTAssertNil(JellyfinClient.retryDelay(tries: 1, allowed: 2, code: nil, elapsed: 0))
        XCTAssertTrue(JellyfinClient.wantsNewConnections(.secureConnectionFailed))
        XCTAssertFalse(JellyfinClient.wantsNewConnections(.notConnectedToInternet))
    }

    func testAPassingFailureIsTriedAgainOnNewConnections() async throws {
        client.testTransport = { [weak self] request in
            guard let self else { throw URLError(.unknown) }
            self.direct += 1
            if self.direct == 1 { throw URLError(.secureConnectionFailed) }
            return self.answer(request, 200, WX.itemsJSON([WX.song("a")]))
        }
        let page = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertEqual(page.items.map(\.Id), ["a"])
        XCTAssertEqual(direct, 2)
        XCTAssertEqual(client.connectionResets, 1, "the connections that failed were thrown away")
        XCTAssertFalse(client.isOffline, "one bad moment is not the server out of reach")
        XCTAssertTrue(client.answeredDirectly(within: 5))
    }

    func testOutOfReachOnlyAfterEveryTry() async {
        failDirect(.networkConnectionLost)
        do { _ = try await client.items(JellyfinClient.Query(types: "Audio")); XCTFail("expected a failure") } catch {}
        XCTAssertEqual(direct, 3, "three tries of a list")
        XCTAssertTrue(client.isOffline)
        XCTAssertFalse(client.answeredDirectly(within: 600))
    }

    func testATimeoutIsTriedOnceMore() async {
        failDirect(.timedOut)
        do { _ = try await client.items(JellyfinClient.Query(types: "Audio")); XCTFail("expected a failure") } catch {}
        XCTAssertEqual(direct, 2)
    }

    func testAPlayIsNotSentTwice() async {
        failDirect(.networkConnectionLost)
        do { try await client.markPlayed(itemId: "a", at: Date()); XCTFail("expected a failure") } catch {}
        XCTAssertEqual(direct, 1, "a POST that landed and lost its answer would count the play twice")
    }

    func testARefusedSignInAsksThePhoneOnce() async {
        var asked = 0
        client.onSignInRefused = { asked += 1 }
        client.testTransport = { [weak self] request in self!.answer(request, 401) }
        for _ in 0..<2 {
            do { _ = try await client.items(JellyfinClient.Query(types: "Audio")); XCTFail("expected a refusal") } catch {}
        }
        XCTAssertTrue(client.signInRefused)
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(client.isOffline, "a server that refuses is a server in reach")
    }

    // MARK: Through the phone

    func testAListTheWatchCantReadIsReadThroughThePhone() async throws {
        failDirect()
        phoneAnswers(WX.itemsJSON([WX.song("a"), WX.song("b")]))
        let page = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertEqual(page.items.map(\.Id), ["a", "b"])
        XCTAssertEqual(relayed, ["/Items"])
        XCTAssertTrue(client.viaPhone)
        XCTAssertFalse(client.isOffline)

        // For the next minute the phone is asked first: nobody waits for
        // the watch's own route to fail again.
        let before = direct
        _ = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertEqual(direct, before)
        XCTAssertEqual(relayed.count, 2)
    }

    func testAnAnswerInPiecesIsPutTogether() async throws {
        // Hard to pack, so it takes several pieces.
        var noise = Data(count: 30_000)
        noise.withUnsafeMutableBytes { for i in 0..<$0.count { $0[i] = UInt8(truncatingIfNeeded: i &* 131 &+ (i >> 8) &* 17 &+ (i * i) >> 5) } }
        var song = WX.song("big")
        song.Overview = noise.base64EncodedString()
        let body = WX.itemsJSON([song])
        failDirect()
        phoneAnswers(body, pieceBytes: 4096)
        XCTAssertGreaterThan(WatchRelay.pack(body)!.count, 4096 * 2, "the fixture must need several pieces")
        let page = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertEqual(page.items.first?.Overview, song.Overview)
    }

    func testTheWatchsOwnRouteIsLookedAtAgain() async throws {
        failDirect()
        phoneAnswers(WX.itemsJSON([WX.song("a")]))
        _ = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertTrue(client.viaPhone)

        client.testExpireDirectDown()
        client.testTransport = { [weak self] request in
            self!.direct += 1
            return self!.answer(request, 200, WX.itemsJSON([WX.song("mine")]))
        }
        let page = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertEqual(page.items.map(\.Id), ["mine"])
        XCTAssertFalse(client.viaPhone, "the watch reads for itself again")
    }

    func testLookingAgainIsOneShortTry() async throws {
        failDirect()
        phoneAnswers(WX.itemsJSON([WX.song("a")]))
        _ = try await client.items(JellyfinClient.Query(types: "Audio"))
        client.testExpireDirectDown()
        let before = direct
        _ = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertEqual(direct, before + 1, "one try, not three, with the phone there to ask")
        XCTAssertTrue(client.viaPhone)
    }

    func testNothingButAListGoesThroughThePhone() async {
        failDirect()
        phoneAnswers(Data("{}".utf8))
        // The probe of the watch's own route is about that route alone.
        let own = await client.checkDirect()
        XCTAssertFalse(own)
        XCTAssertTrue(relayed.isEmpty)
        XCTAssertFalse(client.isOffline, "a probe of one route says nothing to the screens")
        // A report changes something: the watch's own route or nothing.
        do { try await client.reportStopped(itemId: "a", positionTicks: 1); XCTFail("expected a failure") } catch {}
        XCTAssertTrue(relayed.isEmpty)
    }

    func testTheServerIsThereWhenOnlyThePhoneCanReachIt() async {
        failDirect()
        phoneAnswers(Data("{}".utf8))
        let online = await client.checkOnline()
        XCTAssertTrue(online)
        XCTAssertTrue(client.viaPhone)
        XCTAssertEqual(relayed, ["/System/Info/Public"])
    }

    func testWithThePhoneAwayItIsOutOfReach() async {
        failDirect()
        let online = await client.checkOnline()
        XCTAssertFalse(online)
        XCTAssertTrue(client.isOffline)
        XCTAssertFalse(client.viaPhone)
    }

    func testAPhoneThatKeepsFailingIsLeftAlone() async {
        failDirect()
        var asks = 0
        link.testRelay = { _ in asks += 1; return WatchReply(ok: false, note: "unreadable") }
        for _ in 0..<5 {
            do { _ = try await client.items(JellyfinClient.Query(types: "Audio")); XCTFail("expected a failure") } catch {}
        }
        XCTAssertEqual(asks, 3, "three refusals, then two minutes of not asking")
        XCTAssertTrue(client.isOffline)
    }

    func testWhatThePhoneWillReadForAWatch() {
        for path in ["/Items?userId=u", "/Items/abc?userId=u", "/Artists/AlbumArtists?x=1", "/MusicGenres", "/Playlists/p/Items", "/UserItems/Resume", "/System/Info/Public"] {
            XCTAssertTrue(WatchRelay.allows(path), path)
        }
        for path in ["/Items/abc/Download", "/Items/abc/Images/Primary", "/Audio/abc/stream.mp3", "/Users/u", "/System/Info", "//evil.example/Items", "/Items/../System/Logs", "Items", "/Sessions/Playing"] {
            XCTAssertFalse(WatchRelay.allows(path), path)
        }
    }

    func testTheNewWordsCrossTheWire() {
        let message = WatchMessage.relayGet(path: "/Items?a=1", server: WX.server, userId: WX.userId, id: "r1", piece: 2)
        guard case .relayGet(let path, _, _, let id, let piece)? = WatchSync.unpack(WatchMessage.self, from: WatchSync.pack(message)) else {
            return XCTFail("relayGet didn't survive the trip")
        }
        XCTAssertEqual([path, id, String(piece)], ["/Items?a=1", "r1", "2"])
        let reply = WatchSync.unpack(WatchReply.self, from: WatchSync.pack(WatchReply(ok: true, body: Data([1, 2, 3]), pieces: 4)))
        XCTAssertEqual(reply?.body, Data([1, 2, 3]))
        XCTAssertEqual(reply?.pieces, 4)
        // An older phone's reply has neither.
        let old = try? JSONDecoder().decode(WatchReply.self, from: Data(#"{"ok":true}"#.utf8))
        XCTAssertNil(old?.body)
    }

    // MARK: The watch's own downloads

    func testTheWaitBetweenTriesGrows() {
        XCTAssertEqual(WatchDownloads.ownBackoff(failures: 1), 30)
        XCTAssertEqual(WatchDownloads.ownBackoff(failures: 2), 60)
        XCTAssertEqual(WatchDownloads.ownBackoff(failures: 4), 240)
        XCTAssertEqual(WatchDownloads.ownBackoff(failures: 20), 30 * 60)
    }

    func testALostNetworkIsWaitedOutAndNeverCountedOut() {
        downloads.enqueue([WX.song("a")], reason: "song")
        for _ in 0..<12 { downloads.failed(itemId: "a", message: "The network connection was lost.", kind: .network) }
        let record = downloads.record(for: "a")
        XCTAssertEqual(record?.status, .queued, "a watch out of range is a queue waiting")
        XCTAssertEqual(record?.attempts, 0)
        XCTAssertNil(record?.errorMessage)
    }

    func testAServerThatKeepsRefusingIsTheEndOfIt() {
        downloads.enqueue([WX.song("a")], reason: "song")
        for n in 1...WatchDownloads.ownAttempts {
            XCTAssertEqual(downloads.record(for: "a")?.status, .queued, "still trying before failure \(n)")
            downloads.failed(itemId: "a", message: "Server error 500", kind: .server)
        }
        XCTAssertEqual(downloads.record(for: "a")?.status, .error)
        XCTAssertEqual(downloads.record(for: "a")?.errorMessage, "Server error 500")
    }

    func testGoneFromTheServerFailsAtOnce() {
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.failed(itemId: "a", message: "It is no longer on the server", kind: .permanent)
        XCTAssertEqual(downloads.record(for: "a")?.status, .error)
    }

    func testWithAPhoneTheNextTryIsThePhones() async {
        link.testSetPhone(reachable: false, companion: true)
        downloads.enqueue([WX.song("a")], reason: "song")
        await settle()
        downloads.failed(itemId: "a", message: "The network connection was lost.", kind: .network)
        downloads.pump()
        XCTAssertNotNil(downloads.record(for: "a")?.relayAskedAt, "asked of the phone, not waited out here")
    }

    func testWhatACutOffDownloadLeftIsKeptOnce() throws {
        downloads.enqueue([WX.song("a")], reason: "song")
        XCTAssertNil(WatchDownloads.resumeDataFile("a"))
        WatchDownloads.keepResumeData(Data([1, 2, 3]), itemId: "a", fileExtension: "mp3")
        let kept = try XCTUnwrap(WatchDownloads.resumeDataFile("a"))
        XCTAssertEqual(kept.pathExtension, "mp3", "the file's extension travels with it")
        XCTAssertEqual(try Data(contentsOf: kept), Data([1, 2, 3]))
        // A later cut-off replaces it.
        WatchDownloads.keepResumeData(Data([9]), itemId: "a", fileExtension: "m4a")
        XCTAssertEqual(WatchDownloads.resumeDataFile("a")?.pathExtension, "m4a")
        // Given up on, it goes.
        downloads.failed(itemId: "a", message: "gone", kind: .permanent)
        XCTAssertNil(WatchDownloads.resumeDataFile("a"))
    }

    func testTheServersWordBeatsTheMonitors() async throws {
        // The monitor says no network — as it does all day on a real watch.
        downloads.testSetNetwork(up: false, wifi: false)
        downloads.testProbesOwnRoute = true
        XCTAssertFalse(downloads.ownRouteOpen)
        WatchStub.on("/Items", items: [WX.song("a")])
        _ = try await client.items(JellyfinClient.Query(types: "Audio"))
        XCTAssertTrue(downloads.ownRouteOpen, "the server just answered this watch")
    }

    func testAMonitorThatSaysNoIsCheckedAgainstTheServer() async {
        downloads.testSetNetwork(up: false, wifi: false)
        downloads.testProbesOwnRoute = true
        WatchStub.on("/System/Info/Public", json: "{}")
        downloads.enqueue([WX.song("a")], reason: "song")
        downloads.pump()
        let probed = await eventually { WatchStub.paths.contains("/System/Info/Public") }
        XCTAssertTrue(probed, "work only this watch can do, and a monitor that says no: the server is asked")
        let open = await eventually { self.downloads.ownRouteOpen }
        XCTAssertTrue(open)
    }

    func testListeningIsReportedWhateverTheMonitorSays() async {
        downloads.testSetNetwork(up: false, wifi: false)
        WatchStub.on("/System/Info/Public", json: "{}")
        WatchStub.on("/UserPlayedItems/a", method: "POST", json: "{}")
        sync.add(WatchProgressEvent(itemId: "a", positionTicks: WX.ticks(30), played: true, isAudiobook: false))
        await sync.flush()
        XCTAssertTrue(WatchStub.paths.contains("/UserPlayedItems/a"), "the report went by the watch's own route")
        XCTAssertFalse(sync.hasPending(for: "a"))
    }

    // MARK: Streams

    func testAStreamIsOpenedAgainAFewTimes() {
        XCTAssertEqual(WatchPlayer.recoveryDelay(1), 1)
        XCTAssertEqual(WatchPlayer.recoveryDelay(2), 3)
        XCTAssertEqual(WatchPlayer.recoveryDelay(3), 8)
        XCTAssertNil(WatchPlayer.recoveryDelay(4))
    }

    func testOpeningAgainIsOnlyForWhatCouldPass() {
        XCTAssertTrue(WatchPlayer.canRecover(from: nil), "a stall")
        XCTAssertTrue(WatchPlayer.canRecover(from: APIError.offline("x")))
        XCTAssertTrue(WatchPlayer.canRecover(from: APIError.server(status: 503, path: "/p")))
        XCTAssertTrue(WatchPlayer.canRecover(from: URLError(.networkConnectionLost)))
        XCTAssertFalse(WatchPlayer.canRecover(from: APIError.server(status: 404, path: "/p")))
        XCTAssertFalse(WatchPlayer.canRecover(from: APIError.auth("x")))
        XCTAssertFalse(WatchPlayer.canRecover(from: APIError.notConfigured))
    }

    func testAStreamThatWontOpenIsTriedAgainBeforeItFails() async {
        // The server never gives a stream address.
        WatchStub.fail("/Items/s/PlaybackInfo", method: "POST", .networkConnectionLost)
        player.play([WX.song("s")])
        let trying = await eventually { self.player.streamRecoveries >= 1 }
        XCTAssertTrue(trying)
        XCTAssertNil(player.errorMessage, "no error while another try is on its way")
        XCTAssertTrue(player.isBuffering)
        player.stop()
        XCTAssertEqual(player.streamRecoveries, 0)
    }

    // MARK: Covers

    func testACoverIsFetchedAgainAfterOneBadMoment() async {
        client.testTransport = { [weak self] request in
            guard let self else { throw URLError(.unknown) }
            self.direct += 1
            if self.direct == 1 { throw URLError(.networkConnectionLost) }
            XCTAssertNotNil(request.value(forHTTPHeaderField: "Authorization"), "a picture is let in by the header")
            return self.answer(request, 200, Data([7, 7, 7]))
        }
        let data = await client.fetchData(URL(string: "\(WX.server)/Items/a/Images/Primary?tag=t")!, accept: "image/*")
        XCTAssertEqual(data, Data([7, 7, 7]))
        XCTAssertEqual(direct, 2)
        XCTAssertFalse(client.isOffline, "a picture says nothing about the server to the screens")

        failDirect()
        let none = await client.fetchData(URL(string: "\(WX.server)/Items/b/Images/Primary?tag=t")!, accept: "image/*")
        XCTAssertNil(none)
        XCTAssertFalse(client.isOffline)
    }

    func testTheClientIsWiredToThePhone() async {
        client.phoneRelay = nil
        client.onSignInRefused = nil
        link.wireClient()
        XCTAssertNotNil(client.phoneRelay)
        XCTAssertNotNil(client.onSignInRefused)
    }

    func testACoverIsKeptUnderItsAddress() {
        let a = WatchImages.keptFile(for: URL(string: "http://stub.invalid/Items/a/Images/Primary?maxWidth=160&tag=t1")!)
        let again = WatchImages.keptFile(for: URL(string: "http://stub.invalid/Items/a/Images/Primary?maxWidth=160&tag=t1")!)
        let changed = WatchImages.keptFile(for: URL(string: "http://stub.invalid/Items/a/Images/Primary?maxWidth=160&tag=t2")!)
        XCTAssertEqual(a, again)
        XCTAssertNotEqual(a, changed, "a new cover has a new tag, and so a new file")
    }

    func testTheOldestCoversGoFirst() throws {
        let folder = WatchImages.keptFolder
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (n, age) in [("old", 300.0), ("mid", 200.0), ("new", 100.0)] {
            let file = folder.appendingPathComponent(n)
            try Data(count: 1000).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        WatchImages.trimKept(limit: 2500)
        let left = Set((try FileManager.default.contentsOfDirectory(atPath: folder.path)))
        XCTAssertEqual(left, ["new", "mid"])
    }
}
