//  What a transfer is told while it runs and when it stops (2026-12-23):
//
//  - Wi-Fi only turned on with transfers running: each one that may use
//    cellular is stopped, keeping what it fetched, and put back to start
//    under the rule (`DownloadWiFiOnlyTests`).
//  - A conversion stopped here (cancel, pause, delete, the account leaving)
//    tells the server to stop converting, for its own play session only; one
//    the app is about to carry on with does not (`DownloadStopEncodeTests`).
//  - A lookup the server couldn't answer is asked again by itself; only its
//    "no" is a failure. A person's Retry of a refused address asks the
//    server afresh (`DownloadLookupTests`).
//
//  See Support/DownloadHarness.swift for how transfers are spoken for.

#if !os(tvOS)
import AVFoundation
import XCTest
@testable import Aquarium

/// Stream tasks of the tests' own, made and never started, in a session
/// that is not the manager's Wi-Fi-only one: to the manager, streams that
/// may use cellular.
@MainActor
private enum TestStreams {
    static let session = AVAssetDownloadURLSession(
        configuration: .background(withIdentifier: "\(DownloadManager.sessionPrefix).tests.transfer.streams"),
        assetDownloadDelegate: nil, delegateQueue: .main
    )

    static func task(for id: String) -> AVAssetDownloadTask {
        let asset = AVURLAsset(url: URL(string: "\(DownloadTestCase.host)/Videos/\(id)/master.m3u8")!)
        let task = session.makeAssetDownloadTask(downloadConfiguration: AVAssetDownloadConfiguration(asset: asset, title: "Test"))
        task.taskDescription = id
        return task
    }

    static func time(_ seconds: Double) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
    }
}

@MainActor
class DownloadTransferTestCase: DownloadTestCase {
    private var made: [URLSessionTask] = []

    override func setUp() async throws {
        try await super.setUp()
        try await stopMeasuring()
    }

    override func tearDown() async throws {
        for task in made { task.cancel() }
        made = []
        try await super.tearDown()
    }

    func seedStream(_ id: String, session: String? = "first", _ configure: (inout DownloadRecord) -> Void = { _ in }) {
        seed(id, .downloading, type: "Episode") {
            $0.transport = .hls
            $0.quality = "720p · 4.5 Mbps (transcoded)"
            $0.runTimeTicks = 1_000 * 10_000_000
            $0.sourceURL = "\(Self.host)/Videos/\(id)/master.m3u8" + (session.map { "?PlaySessionId=\($0)" } ?? "")
            $0.ownerUserId = self.signedIn ? ClientStub.userId : nil
            configure(&$0)
        }
    }

    /// A stream for `id` the manager counts as running, 300 of 1,000
    /// seconds in.
    func runningStream(_ id: String, session: String? = "first") async -> AVAssetDownloadTask {
        seedStream(id, session: session)
        let task = TestStreams.task(for: id)
        made.append(task)
        manager.urlSession(
            TestStreams.session, assetDownloadTask: task, didLoad: TestStreams.time(300),
            totalTimeRangesLoaded: [NSValue(timeRange: TestStreams.time(300))], timeRangeExpectedToLoad: TestStreams.time(1_000)
        )
        await waitUntil("the stream of \(id) is taken up") { self.manager.transferState(of: id) == .downloading }
        return task
    }

    func end(_ task: AVAssetDownloadTask, with error: any Error) {
        manager.urlSession(TestStreams.session, task: task, didCompleteWithError: error)
    }
}

// MARK: - Wi-Fi only, turned on with transfers running

/// Nobody is signed in, so what is put back in the queue stays there to be
/// looked at. The tests' tasks are not in the manager's sessions, so its
/// cancel never reaches them: each test delivers the cancel by hand, and how
/// it is read says whether the manager had stopped the transfer itself.
@MainActor
final class DownloadWiFiOnlyTests: DownloadTransferTestCase {
    private static let swipedAway = "Interrupted — picking it back up"

    private func runningFile(_ id: String) async -> URLSessionDownloadTask {
        seed(id, .downloading) { $0.sourceURL = "\(Self.host)/Items/\(id)/Download" }
        return await adopt(id)
    }

    func testWiFiOnlyComingOnStopsAFileAndAStreamAndStartsThemAgainAtOnce() async throws {
        let file = newId(), stream = newId()
        let fileTask = await runningFile(file)
        let streamTask = await runningStream(stream)

        prefs.downloadsWiFiOnly = true
        // The manager follows the setting a turn of the main actor later.
        await letCallbacksLand()
        finish(fileTask, with: cancelled)
        end(streamTask, with: cancelled)
        await waitUntil("both are back in the queue") { Set(self.queued) == [file, stream] }

        for id in [file, stream] {
            let entry = try XCTUnwrap(entry(id))
            XCTAssertTrue(entry.isRetry, "carried on from what it had")
            XCTAssertNil(entry.reason, "on Wi-Fi there is nothing to wait for, and nothing to say")
            XCTAssertNotEqual(entry.reason, Self.swipedAway)
            XCTAssertTrue(entry.isDue(at: Date().addingTimeInterval(0.5)), "at once")
            let rec = try XCTUnwrap(manager.record(for: id))
            XCTAssertEqual(rec.status, .queued)
            XCTAssertNil(rec.errorMessage)
            XCTAssertEqual(rec.autoRetries, 0, "not a failure, and not counted as a go")
        }
        XCTAssertEqual(try XCTUnwrap(manager.record(for: stream)?.loadedFraction), 0.3, accuracy: 0.0001, "what was fetched is kept")
    }

    func testOffWiFiTheyWaitForItAndSaySo() async throws {
        manager.setRouteForTests(satisfied: true, cellularOnly: true)
        let file = newId(), stream = newId()
        let fileTask = await runningFile(file)
        let streamTask = await runningStream(stream)

        prefs.downloadsWiFiOnly = true
        await letCallbacksLand()
        XCTAssertTrue(manager.heldForWiFi)
        finish(fileTask, with: cancelled)
        end(streamTask, with: cancelled)
        await waitUntil("both are back in the queue") { Set(self.queued) == [file, stream] }
        for id in [file, stream] {
            XCTAssertEqual(entry(id)?.reason, "Waiting for Wi-Fi")
            XCTAssertEqual(manager.record(for: id)?.errorMessage, "Waiting for Wi-Fi")
            XCTAssertEqual(manager.record(for: id)?.autoRetries, 0)
            XCTAssertEqual(manager.transferState(of: id), .queued)
        }

        // Wi-Fi back: nothing is left saying it waits for it.
        manager.setRouteForTests(satisfied: true, cellularOnly: false)
        for id in [file, stream] { XCTAssertNil(entry(id)?.reason) }
    }

    func testAFileAlreadyKeptOffCellularIsLeftRunning() async throws {
        // Started under Wi-Fi only, the setting turned off and on again: its
        // request still forbids cellular, and stopping it would be for nothing.
        let id = newId()
        seed(id, .downloading)
        var request = URLRequest(url: URL(string: "\(Self.host)/Items/\(id)/Download")!)
        request.allowsCellularAccess = false
        let task = Self.session.downloadTask(with: request)
        task.taskDescription = id
        addTeardownBlock { task.cancel() }
        manager.urlSession(Self.session, downloadTask: task, didWriteData: 1_000, totalBytesWritten: 1_000, totalBytesExpectedToWrite: 10_000)
        await waitUntil("it is taken up") { self.manager.transferState(of: id) == .downloading }

        prefs.downloadsWiFiOnly = true
        await letCallbacksLand()
        // Had the manager stopped it, this cancel would be its own and read
        // as the Wi-Fi stop. It is read as one from outside.
        finish(task, with: cancelled)
        await waitUntil("it is back in the queue") { self.queued == [id] }
        XCTAssertEqual(entry(id)?.reason, Self.swipedAway)
    }

    func testTheSettingAlreadyOnStopsNothing() async throws {
        prefs.downloadsWiFiOnly = true
        await letCallbacksLand()
        let id = newId()
        let task = await runningFile(id)
        prefs.downloadConcurrency = 2   // any other setting changing
        await letCallbacksLand()
        finish(task, with: cancelled)
        await waitUntil("it is back in the queue") { self.queued == [id] }
        XCTAssertEqual(entry(id)?.reason, Self.swipedAway, "only the setting coming on stops what runs")
    }

    // MARK: Resume data carries the request it was made with

    /// Resume data as the system writes it: a keyed archive of a dictionary
    /// holding each request as a keyed archive of its own.
    private func resumeData(allowingCellular: Bool, keys: [String] = ["NSURLSessionResumeCurrentRequest", "NSURLSessionResumeOriginalRequest"]) -> Data {
        let request = NSMutableURLRequest(url: URL(string: "\(Self.host)/Items/a/Download")!)
        request.allowsCellularAccess = allowingCellular
        request.setValue("MediaBrowser Token=\"t\"", forHTTPHeaderField: "Authorization")
        let inner = NSKeyedArchiver(requiringSecureCoding: true)
        inner.encode(request, forKey: "NSKeyedArchiveRootObjectKey")
        inner.finishEncoding()
        let dict = NSMutableDictionary()
        for key in keys { dict[key] = inner.encodedData }
        dict["NSURLSessionResumeBytesReceived"] = 2_000_000
        dict["NSURLSessionDownloadURL"] = "\(Self.host)/Items/a/Download"
        let outer = NSKeyedArchiver(requiringSecureCoding: false)
        outer.encode(dict, forKey: "NSKeyedArchiveRootObjectKey")
        outer.finishEncoding()
        return outer.encodedData
    }

    private func requests(in data: Data) throws -> (dict: NSDictionary, requests: [NSURLRequest]) {
        let outer = try NSKeyedUnarchiver(forReadingFrom: data)
        outer.requiresSecureCoding = false
        let dict = try XCTUnwrap(outer.decodeObject(forKey: "NSKeyedArchiveRootObjectKey") as? NSDictionary)
        var found: [NSURLRequest] = []
        for key in ["NSURLSessionResumeCurrentRequest", "NSURLSessionResumeOriginalRequest"] {
            guard let blob = dict[key] as? Data else { continue }
            let inner = try NSKeyedUnarchiver(forReadingFrom: blob)
            found.append(try XCTUnwrap(
                inner.decodeObject(of: [NSURLRequest.self, NSMutableURLRequest.self], forKey: "NSKeyedArchiveRootObjectKey") as? NSURLRequest
            ))
        }
        return (dict, found)
    }

    func testResumeDataIsMadeToKeepOffCellularAndLosesNothingElse() throws {
        let open = resumeData(allowingCellular: true)
        guard case .changed(let fitted) = DownloadManager.resumeData(open, allowingCellular: false) else {
            return XCTFail("resume data that allows cellular was not changed")
        }
        let after = try requests(in: fitted)
        XCTAssertEqual(after.requests.count, 2, "the request as made and as it stood")
        for request in after.requests {
            XCTAssertFalse(request.allowsCellularAccess)
            XCTAssertEqual(request.url?.path, "/Items/a/Download")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "MediaBrowser Token=\"t\"")
        }
        XCTAssertEqual(after.dict["NSURLSessionResumeBytesReceived"] as? Int, 2_000_000, "where to carry on from")
        XCTAssertEqual(after.dict["NSURLSessionDownloadURL"] as? String, "\(Self.host)/Items/a/Download")

        // And back, for Wi-Fi only turned off again.
        guard case .changed(let reopened) = DownloadManager.resumeData(fitted, allowingCellular: true) else {
            return XCTFail("resume data kept off cellular was not opened to it again")
        }
        XCTAssertEqual(try requests(in: reopened).requests.map(\.allowsCellularAccess), [true, true])
    }

    func testResumeDataThatAlreadySaysSoIsLeftAsItIs() {
        XCTAssertEqual(DownloadManager.resumeData(resumeData(allowingCellular: false), allowingCellular: false), .asIs)
        XCTAssertEqual(DownloadManager.resumeData(resumeData(allowingCellular: true), allowingCellular: true), .asIs)
    }

    func testResumeDataThatCantBeReadIsSaidToBe() {
        XCTAssertEqual(DownloadManager.resumeData(Data("the old request".utf8), allowingCellular: false), .unreadable)
        XCTAssertEqual(DownloadManager.resumeData(Data(), allowingCellular: false), .unreadable)
        XCTAssertEqual(DownloadManager.resumeData(resumeData(allowingCellular: true, keys: []), allowingCellular: false), .unreadable,
                       "no request in it to go by: not taken for one that is kept off cellular")
        let other = try? NSKeyedArchiver.archivedData(withRootObject: ["a": "b"] as NSDictionary, requiringSecureCoding: false)
        XCTAssertEqual(other.map { DownloadManager.resumeData($0, allowingCellular: false) }, .unreadable)
    }
}

// MARK: - Telling the server to stop converting

@MainActor
final class DownloadStopEncodeTests: DownloadTransferTestCase {
    override var signedIn: Bool { true }

    /// The play sessions the server was told to stop converting for.
    private var stops: [String?] {
        StubURLProtocol.requests.compactMap { request in
            guard request.httpMethod == "DELETE", let url = request.url, url.path == "/Videos/ActiveEncodings" else { return nil }
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "playSessionId" }?.value
        }
    }

    private func stopRequest() -> URLRequest? {
        StubURLProtocol.requests.first { $0.httpMethod == "DELETE" && $0.url?.path == "/Videos/ActiveEncodings" }
    }

    private func noStop(_ why: String, file: StaticString = #filePath, line: UInt = #line) async {
        await letCallbacksLand()
        await letCallbacksLand()
        XCTAssertEqual(stops, [], why, file: file, line: line)
    }

    func testCancellingAConversionTellsTheServerToStopItsOwnSession() async throws {
        let id = newId()
        _ = await runningStream(id)
        manager.cancel(id)
        await waitUntil("the server is told") { self.stops.count == 1 }
        XCTAssertEqual(stops, ["first"], "this download's session, and no other")
        let sent = try XCTUnwrap(stopRequest())
        let query = URLComponents(url: try XCTUnwrap(sent.url), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first { $0.name == "deviceId" }?.value, prefs.deviceId)
        XCTAssertTrue(sent.value(forHTTPHeaderField: "Authorization")?.contains("Token=\"\(ClientStub.token)\"") == true)
        XCTAssertNil(manager.record(for: id), "and the cancel waited for nothing")
    }

    func testPausingTellsTheServerToStop() async throws {
        let id = newId()
        let task = await runningStream(id)
        manager.setPaused(true)
        end(task, with: cancelled)
        await waitUntil("the server is told") { self.stops.count == 1 }
        XCTAssertEqual(stops, ["first"])
        XCTAssertEqual(queued, [id])
        XCTAssertEqual(manager.record(for: id)?.errorMessage, "Paused")
        // Paused again with nothing running: nothing more to stop.
        manager.setPaused(true)
        await letCallbacksLand()
        XCTAssertEqual(stops.count, 1)
    }

    func testDeletingTellsTheServerToStop() async throws {
        let one = newId(), two = newId()
        _ = await runningStream(one, session: "one")
        _ = await runningStream(two, session: "two")
        XCTAssertEqual(manager.delete([one, two]), 2)
        await waitUntil("the server is told of both") { self.stops.count == 2 }
        XCTAssertEqual(Set(stops), ["one", "two"])
    }

    func testTheAccountLeavingTellsTheServerUnderItsOwnSignIn() async throws {
        let id = newId()
        _ = await runningStream(id)
        manager.endSession()
        JellyfinClient.shared.prefs.session = nil
        await waitUntil("the server is told") { self.stops.count == 1 }
        XCTAssertEqual(stops, ["first"])
        XCTAssertTrue(try XCTUnwrap(stopRequest()).value(forHTTPHeaderField: "Authorization")?.contains("Token=\"\(ClientStub.token)\"") == true,
                      "sent as the account that was converting, though it has gone by the time it leaves")
    }

    func testAFailureTheAppWillRetryDoesNotStopTheConversion() async throws {
        // The same session carries on in five seconds: a stop sent now could
        // land after the new request and take the encode with it.
        let id = newId()
        let task = await runningStream(id)
        end(task, with: URLError(.networkConnectionLost))
        await waitUntil("it is put back") { self.queued == [id] }
        XCTAssertEqual(manager.record(for: id)?.errorMessage, "The connection was lost — trying again")
        await noStop("an automatic retry carries on from the conversion there is")
    }

    func testACancelFromOutsideDoesNotStopTheConversion() async throws {
        // Swiped away, or the system's own doing: picked back up at once.
        let id = newId()
        let task = await runningStream(id)
        end(task, with: cancelled)
        await waitUntil("it is put back") { self.manager.record(for: id)?.status == .queued }
        await noStop("picked back up on the same session")
    }

    func testNothingIsSentForAFileOrASessionlessStream() async throws {
        // No play session on the address: the server reads that as every
        // encode this device has, the player's among them.
        let file = newId(), old = newId()
        seed(file, .downloading) { $0.sourceURL = "\(Self.host)/Items/\(file)/Download"; $0.ownerUserId = ClientStub.userId }
        await adopt(file)
        _ = await runningStream(old, session: nil)
        manager.cancel(file)
        manager.cancel(old)
        await noStop("a plain file has no conversion, and a stream with no session can't name its own")
    }

    func testAnotherServersDownloadIsNotThisServersToStop() async throws {
        let id = newId()
        seedStream(id) { $0.sourceURL = "http://elsewhere.invalid/Videos/\(id)/master.m3u8?PlaySessionId=first" }
        manager.cancel(id)
        await noStop("the token is not sent to an address that isn't the session's")
    }

    func testTheClientRefusesAnEmptySession() {
        XCTAssertNil(JellyfinClient.shared.stopDownloadTranscode(playSessionId: ""))
    }
}

// MARK: - Lookups, and a person's Retry

@MainActor
final class DownloadLookupTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private var lookups: [String] {
        StubURLProtocol.requests.compactMap { request in
            guard request.httpMethod == "GET", let path = request.url?.path, path.hasPrefix("/Items/") else { return nil }
            return String(path.dropFirst("/Items/".count))
        }
    }

    func testAServerThatIsUnwellIsAskedAgainByItselfThenTheDownloadStarts() async throws {
        let id = newId()
        StubURLProtocol.stub("/Items/\(id)", status: 503, json: "")
        // A retry with no address of its own: the pump's first step is to
        // ask the server about the item.
        seed(id, .error) { $0.quality = "720p · 4.5 Mbps (transcoded)"; $0.ownerUserId = ClientStub.userId }
        manager.retry(id)

        await waitUntil("the first failure is put back") { self.entry(id)?.retryAt != nil }
        var rec = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(rec.status, .queued, "not a failure with a Retry on it")
        XCTAssertEqual(rec.errorMessage, "Server answered 503 — trying again")
        XCTAssertEqual(rec.autoRetries, 1)
        XCTAssertEqual(try XCTUnwrap(entry(id)?.retryAt).timeIntervalSinceNow, 5, accuracy: 3)
        XCTAssertTrue(manager.tally.failed.isEmpty)
        XCTAssertEqual(lookups, [id])

        // The wait run out, as the server answering anything else ends it.
        manager.connectivityChanged(online: true)
        await waitUntil("the second failure is put back") { self.manager.record(for: id)?.autoRetries == 2 && self.entry(id)?.retryAt != nil }
        rec = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(rec.status, .queued)
        XCTAssertEqual(try XCTUnwrap(entry(id)?.retryAt).timeIntervalSinceNow, 15, accuracy: 3, "longer each time, as a transfer's are")

        // Third time it answers. Held as it does, so that what is seen is
        // the lookup's answer and not a transfer to a host that isn't there.
        StubURLProtocol.stub("/Items/\(id)", json: #"{"Id":"\#(id)","Name":"Film","Type":"Movie"}"#)
        manager.connectivityChanged(online: true)
        XCTAssertEqual(manager.transferState(of: id), .downloading, "asked again with nobody pressing anything")
        manager.setPaused(true)
        await waitUntil("the answer comes back to a paused queue") { self.queued == [id] && self.entry(id)?.retryAt == nil }
        XCTAssertEqual(lookups.filter { $0 == id }.count, 3)
        XCTAssertEqual(manager.record(for: id)?.status, .queued, "answered: ready to start")
    }

    func testTheServersNoIsAFailureAtOnce() async throws {
        for status in [404, 403, 400] {
            let id = newId()
            StubURLProtocol.stub("/Items/\(id)", status: status, json: "")
            seed(id, .error) { $0.ownerUserId = ClientStub.userId }
            manager.retry(id)
            await waitUntil("\(status) is answered") { self.manager.record(for: id)?.status == .error }
            let rec = try XCTUnwrap(manager.record(for: id))
            XCTAssertEqual(rec.errorMessage, "Couldn't ask the server about this item", "\(status)")
            XCTAssertEqual(rec.autoRetries, 0)
            XCTAssertFalse(queued.contains(id))
            XCTAssertEqual(lookups.filter { $0 == id }.count, 1, "asked once")
        }
    }

    func testAnUnwellServerEndsAsAFailureOnceTheGoesAreUsed() async throws {
        let id = newId()
        StubURLProtocol.stub("/Items/\(id)", status: 500, json: "")
        manager.setPaused(true)
        seed(id, .error) { $0.ownerUserId = ClientStub.userId }
        manager.retry(id)
        // The count a tap clears, put back as five failed goes behind it.
        var rec = try XCTUnwrap(manager.record(for: id))
        rec.autoRetries = 5
        manager.seedForTests(rec)
        manager.setPaused(false)
        await waitUntil("it is given up") { self.manager.record(for: id)?.status == .error }
        XCTAssertEqual(manager.record(for: id)?.errorMessage, "Server answered 500 — stopped after 5 attempts")
        XCTAssertTrue(queued.isEmpty)
    }

    func testWhichLookupFailuresAreAskedAgain() {
        func again(_ error: any Error) -> (reason: String, counts: Bool)? { DownloadManager.lookupRetry(after: error) }
        // The server not reached.
        XCTAssertEqual(again(APIError.offline("Can't reach it"))?.reason, "Couldn’t reach the server")
        XCTAssertEqual(again(APIError.offline("Can't reach it"))?.counts, true)
        XCTAssertEqual(again(URLError(.timedOut))?.reason, "Couldn’t reach the server")
        // Up and unwell, or asked too much.
        for status in [500, 502, 503, 504, 408, 429] {
            XCTAssertEqual(again(APIError.server(status: status, path: "/Items/x"))?.reason, "Server answered \(status)")
        }
        // Reset under it, or signed out under it: nothing about the server,
        // and not a go.
        XCTAssertEqual(again(CancellationError())?.counts, false)
        XCTAssertEqual(again(APIError.notConfigured)?.counts, false)
        // Its answer.
        for status in [400, 401, 403, 404, 410] {
            XCTAssertNil(again(APIError.server(status: status, path: "/Items/x")), "\(status)")
        }
        XCTAssertNil(again(APIError.message("Malformed response")))
        XCTAssertNil(again(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "junk"))),
                     "an answer that can't be read is the same answer next time")
        XCTAssertNil(DownloadManager.lookupRetry(after: nil))
    }

    // MARK: Retry asks afresh

    func testRetryOfARefusedAddressAsksTheServerAfresh() async throws {
        // The address was replayed at every press: an item the server had
        // since given a new source, or a session it had forgotten, failed
        // the same way each time.
        let id = newId()
        seed(id, .error) {
            $0.sourceURL = "\(Self.host)/Items/\(id)/Download?mediaSourceId=gone"
            $0.errorMessage = "Server answered 404"
            $0.askAfresh = true
            $0.ownerUserId = ClientStub.userId
        }
        manager.retry(id)
        await waitUntil("the server is asked about the item") { self.lookups == [id] }
        await waitUntil("and its answer taken") { self.manager.record(for: id)?.status == .error }
        XCTAssertEqual(manager.record(for: id)?.errorMessage, "Couldn't ask the server about this item")
    }

    func testRetryWithNothingFetchedAsksAfreshAndWithAPartKeepsItsAddress() throws {
        manager.setPaused(true)
        let bare = newId(), part = newId(), refused = newId()
        for id in [bare, part, refused] {
            seed(id, .error) {
                $0.sourceURL = "\(Self.host)/Items/\(id)/Download"
                $0.ownerUserId = ClientStub.userId
            }
        }
        for id in [part, refused] {
            try Data("part of the file".utf8).write(to: DownloadManager.folder(for: id).appendingPathComponent("resume.data"))
        }
        var rec = try XCTUnwrap(manager.record(for: refused))
        rec.askAfresh = true
        manager.seedForTests(rec)

        for id in [bare, part, refused] { manager.retry(id) }
        XCTAssertEqual(manager.record(for: bare)?.askAfresh, true, "nothing to lose by asking")
        XCTAssertNil(manager.record(for: part)?.askAfresh, "what was fetched belongs to the address it came from")
        XCTAssertEqual(manager.record(for: refused)?.askAfresh, true, "a refusal is asked about again whatever was fetched")
        XCTAssertTrue(lookups.isEmpty, "held")
    }
}
#endif
