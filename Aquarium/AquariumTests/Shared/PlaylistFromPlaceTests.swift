//  A transcode opened part-way in on mpv is given a playlist that begins at
//  its place (2026-12-25). Given the whole playlist, mpv read the first
//  segment listed before going to the place, and Jellyfin started its encode
//  twice: sixteen to nineteen seconds of black on a real iPhone after a
//  change of quality on a 4K film.
//
//  The same day's other find is here too: what the stream before had read
//  ahead was left standing through a change of stream, and the opening
//  watchdog took it for data in hand.

import XCTest
@testable import Aquarium

final class PlaylistFromPlaceTests: XCTestCase {
    private let base = URL(string: "http://stub.invalid/videos/a/main.m3u8?key=1")!
    private let master = URL(string: "http://stub.invalid/videos/a/master.m3u8?key=1")!
    private var session: URLSession!

    override func setUp() {
        StubURLProtocol.reset()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: cfg)
    }

    override func tearDown() {
        StubURLProtocol.reset()
        PlaylistFromPlace.removeAll()
    }

    private func playlist(segments: Int, length: Double = 3, extra: [String] = [], ended: Bool = true) -> String {
        (["#EXTM3U", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:3",
          "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-MAP:URI=\"hls1/main/-1.mp4?k=1\""] + extra
            + (0..<segments).flatMap { ["#EXTINF:\(length), nodesc", "hls1/main/\($0).mp4?k=1"] }
            + (ended ? ["#EXT-X-ENDLIST"] : [])).joined(separator: "\n")
    }

    // MARK: - The cut

    func testThePlaylistBeginsOneSegmentBeforeTheOneHoldingThePlace() throws {
        let cut = try XCTUnwrap(PlaylistFromPlace.trim(playlist(segments: 400), base: base, at: 1003.0))
        XCTAssertEqual(cut.dropped, 333, "16:43 is in segment 334, and the picture before it is kept to start from")
        XCTAssertEqual(cut.begins, 999, accuracy: 0.001)
        let lines = cut.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "#EXTM3U")
        XCTAssertTrue(lines.contains("#EXT-X-MEDIA-SEQUENCE:333"))
        XCTAssertFalse(lines.contains("#EXT-X-MEDIA-SEQUENCE:0"))
        XCTAssertEqual(lines.last, "#EXT-X-ENDLIST")
        let addresses = lines.filter { !$0.hasPrefix("#") }
        XCTAssertEqual(addresses.first, "http://stub.invalid/videos/a/hls1/main/333.mp4?k=1",
                       "the first segment mpv reads is beside the one wanted, by its whole address")
    }

    func testEverySegmentFromThePlaceOnIsKeptWithItsLength() throws {
        let cut = try XCTUnwrap(PlaylistFromPlace.trim(playlist(segments: 200), base: base, at: 301))
        let lines = cut.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(cut.dropped, 99)
        XCTAssertEqual(lines.filter { !$0.hasPrefix("#") }.count, 101)
        XCTAssertEqual(lines.filter { $0.hasPrefix("#EXTINF:") }.count, 101)
        XCTAssertEqual(lines.filter { !$0.hasPrefix("#") }.last, "http://stub.invalid/videos/a/hls1/main/199.mp4?k=1")
    }

    func testTheInitialisationFileKeepsItsPlaceWithItsWholeAddress() throws {
        let cut = try XCTUnwrap(PlaylistFromPlace.trim(playlist(segments: 200), base: base, at: 301))
        let lines = cut.text.split(separator: "\n").map(String.init)
        let map = try XCTUnwrap(lines.firstIndex(of: "#EXT-X-MAP:URI=\"http://stub.invalid/videos/a/hls1/main/-1.mp4?k=1\""))
        let first = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("#EXTINF:") })
        XCTAssertLessThan(map, first)
    }

    func testSegmentsOfUnevenLengthAreCountedAsTheyAre() throws {
        let text = ["#EXTM3U", "#EXTINF:2.5,", "a.mp4", "#EXTINF:4,", "b.mp4", "#EXTINF:3,", "c.mp4", "#EXT-X-ENDLIST"]
            .joined(separator: "\n")
        let cut = try XCTUnwrap(PlaylistFromPlace.trim(text, base: base, at: 6.6))
        XCTAssertEqual(cut.dropped, 1)
        XCTAssertEqual(cut.begins, 2.5, accuracy: 0.001)
        // The second segment has only the first before it, which stays off.
        let second = try XCTUnwrap(PlaylistFromPlace.trim(text, base: base, at: 3))
        XCTAssertEqual(second.dropped, 1)
    }

    func testAPlaceInTheFirstSegmentOrPastTheEndIsLeftWhole() {
        XCTAssertNil(PlaylistFromPlace.trim(playlist(segments: 200), base: base, at: 2), "nothing to leave off")
        XCTAssertNil(PlaylistFromPlace.trim(playlist(segments: 200), base: base, at: 5000), "past the end")
    }

    func testAPlaylistThisCannotCutIsLeftWhole() {
        XCTAssertNil(PlaylistFromPlace.trim(playlist(segments: 200, ended: false), base: base, at: 301), "still being written")
        XCTAssertNil(PlaylistFromPlace.trim(playlist(segments: 200, extra: ["#EXT-X-KEY:METHOD=AES-128,URI=\"k\""]), base: base, at: 301))
        XCTAssertNil(PlaylistFromPlace.trim("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8\n", base: base, at: 301), "a master")
        XCTAssertNil(PlaylistFromPlace.trim("not a playlist", base: base, at: 301))
    }

    // MARK: - Which streams

    func testOnlyAStreamTheServerMakesOpenedPartWayInIsCut() {
        var request = EngineLoadRequest(url: master, headers: [:], startAt: 600, paused: false, live: false)
        XCTAssertFalse(PlaylistFromPlace.applies(request), "a file read as it is")
        request.primesEncode = true
        XCTAssertTrue(PlaylistFromPlace.applies(request))
        request.startAt = 0
        XCTAssertFalse(PlaylistFromPlace.applies(request), "from the top there is nothing to leave off")
        var live = EngineLoadRequest(url: master, headers: [:], startAt: 600, paused: false, live: true)
        live.primesEncode = true
        XCTAssertFalse(PlaylistFromPlace.applies(live))
        var file = EngineLoadRequest(url: URL(string: "http://stub.invalid/videos/a/stream.mkv")!, headers: [:],
                                     startAt: 600, paused: false, live: false)
        file.primesEncode = true
        XCTAssertFalse(PlaylistFromPlace.applies(file))
    }

    func testAMasterWithAChoiceOrItsOwnSoundIsNotFollowed() {
        XCTAssertEqual(PlaylistFromPlace.variant(of: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?k=1\n"), "main.m3u8?k=1")
        XCTAssertNil(PlaylistFromPlace.variant(of: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\na.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2\nb.m3u8\n"))
        XCTAssertNil(PlaylistFromPlace.variant(
            of: "#EXTM3U\n#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"s\",URI=\"s.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8\n"))
        XCTAssertNil(PlaylistFromPlace.variant(of: playlist(segments: 3)), "already the segments")
    }

    /// What a Jellyfin server lists for a copy of a 4K HDR film: the copy,
    /// then the same size and rate as SDR encodes for players that need them.
    private let hdrCopyMaster = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=79756076,AVERAGE-BANDWIDTH=79756076,VIDEO-RANGE=PQ,CODECS="hvc1.2.4.L183.B0,mp4a.40.2",RESOLUTION=3840x2160,FRAME-RATE=23.976
        main.m3u8?VideoCodec=hevc,h264&VideoBitrate=79372076
        #EXT-X-STREAM-INF:BANDWIDTH=79756076,AVERAGE-BANDWIDTH=79756076,VIDEO-RANGE=SDR,CODECS="hvc1.1.4.L120.B0,mp4a.40.2",RESOLUTION=3840x2160,FRAME-RATE=23.976
        main.m3u8?VideoCodec=hevc&VideoBitrate=79372076&AllowVideoStreamCopy=false
        #EXT-X-STREAM-INF:BANDWIDTH=79756076,AVERAGE-BANDWIDTH=79756076,VIDEO-RANGE=SDR,CODECS="avc1.424029,mp4a.40.2",RESOLUTION=3840x2160,FRAME-RATE=23.976
        main.m3u8?VideoCodec=h264&VideoBitrate=79372076&AllowVideoStreamCopy=false

        """

    func testTheSameStreamOfferedAgainIsFollowedToTheFirst() {
        // With three listed no playlist was cut, and the 4K copy was started
        // twice by the server every time it was opened (2026-12-31).
        XCTAssertEqual(PlaylistFromPlace.variant(of: hdrCopyMaster), "main.m3u8?VideoCodec=hevc,h264&VideoBitrate=79372076")
    }

    func testStreamsOfDifferentSizeOrRateAreAChoice() {
        let smaller = hdrCopyMaster.replacingOccurrences(
            of: "VIDEO-RANGE=SDR,CODECS=\"avc1.424029,mp4a.40.2\",RESOLUTION=3840x2160",
            with: "VIDEO-RANGE=SDR,CODECS=\"avc1.424029,mp4a.40.2\",RESOLUTION=1920x1080")
        XCTAssertNil(PlaylistFromPlace.variant(of: smaller))
        XCTAssertNil(PlaylistFromPlace.variant(
            of: "#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1x1\na.m3u8\n#EXT-X-STREAM-INF:RESOLUTION=1x1\nb.m3u8\n"), "no rate given: not known to be the same")
    }

    func testAnAttributeIsReadPastTheCommasInAQuotedOne() {
        let attributes = "BANDWIDTH=79756076,CODECS=\"hvc1.2.4.L183.B0,mp4a.40.2\",RESOLUTION=3840x2160,FRAME-RATE=23.976"
        XCTAssertEqual(PlaylistFromPlace.attribute("BANDWIDTH", of: attributes), "79756076")
        XCTAssertEqual(PlaylistFromPlace.attribute("RESOLUTION", of: attributes), "3840x2160")
        XCTAssertNil(PlaylistFromPlace.attribute("VIDEO-RANGE", of: attributes))
        // AVERAGE-BANDWIDTH is not BANDWIDTH.
        XCTAssertNil(PlaylistFromPlace.attribute("BANDWIDTH", of: "AVERAGE-BANDWIDTH=5,RESOLUTION=1x1"))
    }

    // MARK: - Fetched and written

    func testTheCutIsWrittenWhereThePlayerCanReadItAndTheEncodeIsStartedAtItsPlace() async throws {
        StubURLProtocol.stub("/videos/a/hls1/main/99.mp4", json: "x")
        StubURLProtocol.stub("/videos/a/master.m3u8", json: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?k=1\n")
        StubURLProtocol.stub("/videos/a/main.m3u8", json: playlist(segments: 200))
        let made = await PlaylistFromPlace.make(master, headers: ["X-Token": "t"], at: 301, session: session)
        let cut = try XCTUnwrap(made)
        XCTAssertEqual(cut.begins, 297, accuracy: 0.001)
        XCTAssertEqual(cut.file.pathExtension, "m3u8", "ffmpeg takes nothing else for a playlist")
        let text = try String(contentsOf: cut.file, encoding: .utf8)
        XCTAssertTrue(text.contains("\nhttp://stub.invalid/videos/a/hls1/main/99.mp4?k=1\n"))
        XCTAssertFalse(text.contains("/98.mp4"))
        let asked = StubURLProtocol.requests
        // The player asks for the initialisation file first, and with no
        // encode running the server starts one at the top to make it
        // (seen 2026-12-25, 0.6 s of it): the cut's first segment is asked
        // for here, and nothing before it.
        XCTAssertEqual(asked.compactMap(\.url?.path),
                       ["/videos/a/master.m3u8", "/videos/a/main.m3u8", "/videos/a/hls1/main/99.mp4"])
        XCTAssertTrue(asked.allSatisfy { $0.value(forHTTPHeaderField: "X-Token") == "t" })
        let segment = try XCTUnwrap(asked.last)
        XCTAssertEqual(segment.value(forHTTPHeaderField: "Range"), "bytes=0-0", "one byte: the player fetches the rest")
        XCTAssertEqual(segment.value(forHTTPHeaderField: "User-Agent"), EncodePrimer.userAgent,
                       "the server files an encode under the name that asked")
        cut.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cut.file.path))
    }

    func testAPlaylistThatCannotBeHadLeavesTheStreamToOpenWhole() async {
        StubURLProtocol.stub("/videos/a/master.m3u8", status: 500)
        let made = await PlaylistFromPlace.make(master, headers: [:], at: 301, session: session)
        XCTAssertNil(made)
    }

    func testOldPlaylistsAreClearedAwayButNotTheOneInUse() async throws {
        StubURLProtocol.stub("/videos/a/main.m3u8", json: playlist(segments: 200))
        let first = await PlaylistFromPlace.make(base, headers: [:], at: 301, session: session)
        let second = await PlaylistFromPlace.make(base, headers: [:], at: 400, session: session)
        let old = try XCTUnwrap(first), kept = try XCTUnwrap(second)
        PlaylistFromPlace.removeAll(except: kept.file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.file.path))
    }
}

/// What the stream before had read ahead is not carried into the next.
@MainActor
final class StaleReadAheadTests: XCTestCase {
    private var player: PlayerModel { .shared }

    override func setUp() async throws {
        ClientStub.install()
        player.isActive = false
    }

    override func tearDown() async throws {
        await player.stop(reason: "test").value
        player.isActive = false
        player.isOpening = false
        ClientStub.remove()
    }

    func testAChangeOfStreamStartsWithNothingReadAhead() {
        let engine = RecordingEngine()
        player.engine = engine
        // A download read to its end, left for a stream at 10:47.
        player.position = 647
        player.buffered = 5730
        player.engineLoad(url: URL(string: "http://stub.invalid/videos/a/master.m3u8")!, startAt: 647,
                          headers: [:], encoded: true)
        XCTAssertEqual(engine.loaded.count, 1)
        XCTAssertEqual(engine.loaded.first?.startAt, 647)
        XCTAssertEqual(engine.loaded.first?.primesEncode, true)
        XCTAssertEqual(player.buffered, 0,
                       "5,083 seconds 'in hand' had the opening watchdog restart the sound on every slow change")
        XCTAssertTrue(player.isOpening)
    }

    /// The stream before is read until the new one's playlist is in. Its
    /// encode stopped before that is started again by the next segment asked
    /// for, and runs on beside the new one (real server, 2027-01-01).
    func testTheEncodeBeforeIsStoppedOnlyOnceThePlayerHasLetGoOfIt() async {
        func stops() -> Int {
            StubURLProtocol.requests.filter { $0.httpMethod == "DELETE" && $0.url?.path == "/Videos/ActiveEncodings" }.count
        }
        StubURLProtocol.stub("/Videos/ActiveEncodings", status: 204)
        let engine = RecordingEngine()
        engine.isHoldingOn = true
        let stopping = player.stopTranscode("before", onceLetGoBy: engine)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(stops(), 0, "stopped while it was still being read")
        engine.isHoldingOn = false
        await stopping.value
        XCTAssertEqual(stops(), 1)
    }
}

@MainActor
private final class RecordingEngine: PlaybackEngine {
    private(set) var loaded: [EngineLoadRequest] = []
    func load(_ request: EngineLoadRequest) { loaded.append(request) }
    var isHoldingOn = false
    func outgoingLetGo() async {
        while isHoldingOn { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func takeLinkReading() -> Double? { nil }
    func takeOpeningReading() -> Double? { nil }
    var isFetching: Bool { false }
    let linkReadingLags = false
    let kind: PlaybackEngineKind = .apple
    let capabilities: EngineCapabilities = []
    let directContainers: Set<String> = []
    let events = AsyncStream<EngineEvent> { $0.finish() }
    func stop() {}
    func quiesce() {}
    func handOver(to request: EngineLoadRequest, at target: Double) async -> EngineHandOver { .failed }
    func prepare(url: URL, headers: [String: String]) -> (any PreparedStream)? { nil }
    func play() {}
    func pause() {}
    func seek(to seconds: Double) -> Bool { false }
    func seek(by seconds: Double) -> Bool { false }
    var rate = 1.0
    var volume = 1.0
    var isMuted = false
    let transport: EngineTransport = .waiting
    let clock: Double? = nil
    func jumpToLiveEdge(margin: Double) -> Bool { false }
    func rebuildAudio() async {}
    let tracks: [EngineTrack] = []
    func selectAudio(trackID: Int?) {}
    func selectSubtitle(trackID: Int?) {}
    func addExternalSubtitle(url: URL, language: String?, title: String?) {}
    var audioDelay = 0.0
    var subtitleStyle = SubtitleStyle()
    var framing = Framing.fit
    var powerProfile = PowerProfile.quality
    var pictureDecode = true
    func setDisplayRefreshRate(_ hertz: Double?) {}
    let streamFacts = EngineStreamFacts()
    func shutdown() {}
}
