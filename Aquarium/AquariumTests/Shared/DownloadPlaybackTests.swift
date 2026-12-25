//  Playing a title there is a downloaded copy of:
//
//  - the copy on the device is played in preference to the server, and when
//    it is not (a quality or a version asked for by name, a copy still
//    coming down);
//  - the server plays it when the file has gone, or a stream package won't
//    open, from the place it was to start at;
//  - where the copy starts: the noted place, the top, or where it was told.
//
//  Signed in to the stub server. What was asked of the server is the test;
//  no stream is ever answered. See Support/DownloadHarness.swift.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadPlaybackTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private var player: PlayerModel { .shared }
    private let minute: Int64 = 600_000_000
    private var savedResume = true

    override func setUp() async throws {
        try await super.setUp()
        savedResume = prefs.resumePlayback
        prefs.resumePlayback = true
        manager.setPaused(true)
        for path in ["/Sessions/Playing", "/Sessions/Playing/Progress", "/Sessions/Playing/Stopped"] {
            StubURLProtocol.stub(path, method: "POST", status: 204)
        }
    }

    override func tearDown() async throws {
        if TestRuntime.isUITest {
            await player.changeChain?.value
            await player.stop(reason: "test over", tellServer: false).value
            prefs.resumePlayback = savedResume
        }
        try await super.tearDown()
    }

    // MARK: Fixtures

    /// A finished film of 100 minutes, left at `minutes`, with its file.
    private func downloaded(_ id: String, leftAt minutes: Int64 = 25, file: Bool = true) throws -> DownloadRecord {
        let record = seed(id, .complete) {
            $0.ownerUserId = ClientStub.userId
            $0.fileName = "Film.mp4"
            $0.runTimeTicks = 100 * self.minute
            $0.positionTicks = minutes * self.minute
        }
        if file {
            try Self.wav().write(to: DownloadManager.folder(for: id).appendingPathComponent("Film.mp4"))
        }
        return record
    }

    /// The same, saved as a stream package.
    private func downloadedStream(_ id: String, leftAt minutes: Int64 = 25) throws -> DownloadRecord {
        let package = AppDirectory.url(.cachesDirectory)
            .appendingPathComponent("DownloadPlaybackTests-\(UUID().uuidString).movpkg", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        return seed(id, .complete) {
            $0.ownerUserId = ClientStub.userId
            $0.transport = .hls
            $0.hlsPath = DownloadManager.homeRelativePath(package)
            $0.quality = self.p720.label
            $0.runTimeTicks = 100 * self.minute
            $0.positionTicks = minutes * self.minute
        }
    }

    private func streamAsks(_ id: String) -> [URLRequest] {
        StubURLProtocol.requests.filter { $0.url?.path == "/Items/\(id)/PlaybackInfo" }
    }

    /// Where the server was asked to start the stream, in seconds.
    private func askedStart(_ id: String) -> Double? {
        streamAsks(id).last.flatMap(StubURLProtocol.jsonBody(of:))
            .flatMap { $0["StartTimeTicks"] as? NSNumber }.map { $0.doubleValue / 10_000_000 }
    }

    private func assertPlaysTheCopy(_ id: String, from seconds: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(player.isLocal, "streamed, with a copy on the device", file: file, line: line)
        XCTAssertEqual(player.localRecordId, id, file: file, line: line)
        XCTAssertEqual(player.localStart, seconds, accuracy: 0.5, file: file, line: line)
        XCTAssertTrue(streamAsks(id).isEmpty, "the server was asked for a stream", file: file, line: line)
    }

    private func assertStreams(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(player.isLocal, file: file, line: line)
        XCTAssertNil(player.localRecordId, file: file, line: line)
        XCTAssertFalse(streamAsks(id).isEmpty, "the server was not asked for a stream", file: file, line: line)
    }

    // MARK: The copy or the server

    func testATitleWithACopyHerePlaysTheCopyFromWhereItWasLeft() async throws {
        let id = newId()
        _ = try downloaded(id)
        await player.play(item: film(id))
        assertPlaysTheCopy(id, from: 25 * 60)
    }

    func testAStreamPackageIsPlayedTheSameWay() async throws {
        let id = newId()
        _ = try downloadedStream(id)
        await player.play(item: film(id))
        assertPlaysTheCopy(id, from: 25 * 60)
    }

    func testAQualityOrAVersionAskedForByNameIsStreamed() async throws {
        let id = newId()
        _ = try downloaded(id)
        var options = StreamOptions()
        options.maxBitrate = 4_000_000
        options.bitrateIsChosen = true
        await player.play(item: film(id), options: options)
        assertStreams(id)
        await player.stop(reason: "test", tellServer: false).value

        StubURLProtocol.reset()
        stubServerIdentity()
        options = StreamOptions()
        options.mediaSourceId = "src"
        await player.play(item: film(id), options: options)
        assertStreams(id)
    }

    func testACopyStillComingDownIsNotPlayed() async throws {
        let id = newId()
        seed(id, .error) { $0.fileName = "Film.mp4" }
        try Self.wav().write(to: DownloadManager.folder(for: id).appendingPathComponent("Film.mp4"))
        await player.play(item: film(id))
        assertStreams(id)
    }

    // MARK: A copy that can't be played

    func testAFileThatHasGoneIsPlayedFromTheServer() async throws {
        let id = newId()
        _ = try downloaded(id, file: false)
        await player.play(item: film(id))
        assertStreams(id)
    }

    /// From the Downloads page there is only the record to play: it says so
    /// there, and offers the download again.
    func testPlayingARecordWhoseFileHasGoneMarksItFailedAndOpensNothing() throws {
        let id = newId()
        let record = try downloaded(id, file: false)
        player.playLocal(record)
        XCTAssertFalse(player.isActive)
        XCTAssertEqual(manager.record(for: id)?.status, .error)
        XCTAssertEqual(manager.record(for: id)?.errorMessage, "The file is no longer on this device")
        XCTAssertEqual(manager.tally.failed.map(\.itemId), [id])
    }

    func testAStreamPackageThatWontOpenIsPlayedFromTheServerFromTheSamePlace() async throws {
        let id = newId()
        _ = try downloadedStream(id)
        StubURLProtocol.stub("/Items/\(id)", json: """
        {"Id":"\(id)","Name":"Film","Type":"Movie","RunTimeTicks":\(100 * minute),
         "MediaSources":[\(Self.videoSource(size: 500_000_000, bitrate: 6_000_000))]}
        """)
        await player.play(item: film(id))
        assertPlaysTheCopy(id, from: 25 * 60)

        player.handleStreamFailure(EngineFailure(message: "Cannot Open", duringPlayback: false, isSessionLoss: false))
        await waitUntil("the server was asked for the stream") { !self.streamAsks(id).isEmpty }
        assertStreams(id)
        XCTAssertEqual(try XCTUnwrap(askedStart(id)), 25 * 60, accuracy: 0.5)
        XCTAssertEqual(manager.record(for: id)?.fault, DownloadRepair.wontOpen, "and it is made again later")
    }

    func testAStreamPackageThatWontOpenWithNoServerSaysSo() async throws {
        let id = newId()
        _ = try downloadedStream(id)
        StubURLProtocol.stub("/System/Info/Public", .init(error: .cannotConnectToHost))
        _ = await JellyfinClient.shared.checkOnline()
        JellyfinClient.shared.confirmOffline()
        try XCTSkipUnless(JellyfinClient.shared.isOffline, "the client would not go offline here")

        await player.play(item: film(id))
        XCTAssertTrue(player.isLocal, "a copy here plays with no server")
        player.handleStreamFailure(EngineFailure(message: "Cannot Open", duringPlayback: false, isSessionLoss: false))
        XCTAssertEqual(player.errorMessage, "This download won\u{2019}t open. It will be downloaded again when the server can be reached.")
        XCTAssertTrue(player.isLocal)
        XCTAssertTrue(streamAsks(id).isEmpty)

        stubServerIdentity()
        _ = await JellyfinClient.shared.checkOnline()
    }

    // MARK: Where it starts

    func testItStartsFromTheTopWhenAskedToOrWhenResumingIsOff() async throws {
        let id = newId()
        _ = try downloaded(id)
        var options = StreamOptions()
        options.resume = false
        await player.play(item: film(id), options: options)
        assertPlaysTheCopy(id, from: 0)
        await player.stop(reason: "test", tellServer: false).value

        prefs.resumePlayback = false
        await player.play(item: film(id))
        assertPlaysTheCopy(id, from: 0)
    }

    func testAPlaceGivenOnTheWayInWinsOverTheNotedOne() async throws {
        let id = newId()
        _ = try downloaded(id)
        var options = StreamOptions()
        options.startSeconds = 600
        await player.play(item: film(id), options: options)
        assertPlaysTheCopy(id, from: 600)
    }

    func testARecordPlayedFromTheDownloadsPageStartsWhereItWasLeft() throws {
        let id = newId()
        player.playLocal(try downloaded(id, leftAt: 40))
        assertPlaysTheCopy(id, from: 40 * 60)
    }

    func testOneWatchedToTheEndStartsFromTheTop() throws {
        let id = newId()
        player.playLocal(try downloaded(id, leftAt: 99))
        assertPlaysTheCopy(id, from: 0)
    }
}
#endif
