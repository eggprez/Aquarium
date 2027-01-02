//  How Auto opens a title (2026-12-23): a title that came from a list
//  without its media sources learns them before the first stream is asked
//  for, and an opening of Auto's own choosing that the line can't carry is
//  reopened while it is still opening. The policy's side of the second is in
//  `AdaptiveQualityTests`, the simulated lines in `AutoQualityScenarioTests`.

import XCTest
@testable import Aquarium

@MainActor
final class AutoOpeningTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private var prefs: Preferences { .shared }
    private var saved: (adaptive: Bool, bitrate: Int?, speedCheck: Bool)!

    override func setUp() async throws {
        ClientStub.install()
        saved = (prefs.adaptiveQuality, prefs.defaultBitrate, prefs.speedCheck)
        prefs.adaptiveQuality = true
        prefs.defaultBitrate = nil
        prefs.speedCheck = false
        player.qualityPinned = false
        player.speedMemory = nil
        player.errorMessage = nil
        player.isActive = false
        player.item = nil
        player.isLocal = false
        PlayerModel.learntSources = nil
    }

    override func tearDown() async throws {
        // A reopen Auto asked for is let finish: left queued, it asked for
        // its stream in the middle of the next test.
        await player.changeChain?.value
        await player.stop(reason: "test").value
        player.isActive = false
        player.item = nil
        player.currentBitrate = nil
        player.isOpening = false
        player.qualityPinned = false
        player.speedMemory = nil
        player.adaptive.reset()
        PlayerModel.learntSources = nil
        prefs.adaptiveQuality = saved.adaptive
        prefs.defaultBitrate = saved.bitrate
        prefs.speedCheck = saved.speedCheck
        ClientStub.remove()
    }

    // MARK: A title with no media sources

    /// A film as a grid lists it: no media sources.
    private func card(_ id: String) -> BaseItem {
        var item = BaseItem()
        item.Id = id
        item.type = "Movie"
        return item
    }

    /// The server's own answer for `id`: a 1080p file of 40 Mbps.
    private func stubItem(_ id: String) {
        StubURLProtocol.stub("/Items/\(id)", json: """
        {"Id":"\(id)","Name":"Grid Film","Type":"Movie","MediaSources":[{"Id":"\(id)","Container":"mkv",
        "Bitrate":40000000,"MediaStreams":[{"Index":0,"Type":"Video","Codec":"h264","Width":1920,"Height":1080}]}]}
        """)
    }

    /// The stream is never answered: what was asked of the server is the test.
    private func refuseStream(_ id: String) {
        StubURLProtocol.stub("/Items/\(id)/PlaybackInfo", .init(error: .notConnectedToInternet))
    }

    private func itemAsks(_ id: String) -> Int {
        StubURLProtocol.requests.filter { $0.url?.path == "/Items/\(id)" }.count
    }

    /// The most the server was last told it may send `id` at.
    private func askedCeiling(for id: String) -> Int? {
        StubURLProtocol.requests.last { $0.url?.path.hasSuffix("/Items/\(id)/PlaybackInfo") == true }
            .flatMap(StubURLProtocol.jsonBody(of:))?["MaxStreamingBitrate"] as? Int
    }

    /// Played from a card's menu, a 1080p file was taken for a 4K one of
    /// unknown weight: Auto's top 36 Mbps · 4K, and nothing heavier copied.
    func testATitleFromAGridLearnsItsSourcesBeforeTheStreamIsAsked() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        stubItem("grid-film")
        refuseStream("grid-film")
        await player.play(item: card("grid-film"))
        XCTAssertEqual(itemAsks("grid-film"), 1)
        // Auto's top is the 1080p rung, which is what the pill reads...
        XCTAssertEqual(player.currentBitrate, 16_000_000)
        XCTAssertEqual(player.options.maxBitrate, 16_000_000)
        // ...and the file's own picture may be copied under it: 40 Mbps and
        // room for the sound.
        XCTAssertEqual(askedCeiling(for: "grid-film"), 41_500_000)
        XCTAssertEqual(player.item?.MediaSources?.first?.Bitrate, 40_000_000, "kept for the reopens that follow")
    }

    func testAServerThatDoesNotSayOpensTheTitleAsItAlwaysDid() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        StubURLProtocol.stub("/Items/grid-film", status: 500)
        refuseStream("grid-film")
        await player.play(item: card("grid-film"))
        XCTAssertEqual(itemAsks("grid-film"), 1)
        XCTAssertEqual(player.currentBitrate, 36_000_000)
        XCTAssertEqual(askedCeiling(for: "grid-film"), 36_000_000)
    }

    func testATitleThatHasItsSourcesIsNotAskedAbout() async throws {
        var film = card("listed-film")
        var source = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: "h264")])
        source.Bitrate = 6_000_000
        source.MediaStreams?[0].Width = 1920
        source.MediaStreams?[0].Height = 1080
        film.MediaSources = [source]
        refuseStream("listed-film")
        await player.play(item: film)
        XCTAssertEqual(itemAsks("listed-film"), 0)
        XCTAssertNotNil(askedCeiling(for: "listed-film"), "the stream was asked for")
    }

    func testWithAutoOffNothingIsAsked() async {
        prefs.adaptiveQuality = false
        stubItem("grid-film")
        refuseStream("grid-film")
        await player.play(item: card("grid-film"))
        XCTAssertEqual(itemAsks("grid-film"), 0)
        XCTAssertNil(player.currentBitrate, "the original, as held")
    }

    func testARungPickedByHandAsksNothing() async {
        stubItem("grid-film")
        refuseStream("grid-film")
        await player.play(item: card("grid-film"), options: StreamOptions(maxBitrate: 5_000_000, bitrateIsChosen: true))
        XCTAssertEqual(itemAsks("grid-film"), 0)
        XCTAssertEqual(askedCeiling(for: "grid-film"), 5_000_000)
    }

    func testAChannelAsksNothing() async {
        stubItem("grid-channel")
        refuseStream("grid-channel")
        var options = StreamOptions()
        options.live = true
        await player.play(item: card("grid-channel"), options: options)
        XCTAssertEqual(itemAsks("grid-channel"), 0)
    }

    /// The title playing, reopened for a quality or a recovery, is not kept
    /// waiting on a question that went unanswered when it opened.
    func testTheTitlePlayingIsNotAskedAboutAgain() async {
        let film = card("grid-film")
        player.item = film
        player.isActive = true
        refuseStream("grid-film")
        await player.play(item: film, meta: StartMeta(inherited: true, quiet: true))
        XCTAssertEqual(itemAsks("grid-film"), 0)
    }

    /// The stream fetched ahead for the next title and the start that
    /// follows ask once between them, and for the same stream.
    func testTheNextTitleIsAskedAboutOnceForThePrefetchAndTheStart() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        var first = card("queue-first")
        var source = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: "h264")])
        source.Bitrate = 6_000_000
        source.MediaStreams?[0].Width = 1920
        source.MediaStreams?[0].Height = 1080
        first.MediaSources = [source]
        player.item = first
        player.isActive = true
        player.options = StreamOptions(maxBitrate: 16_000_000, bitrateIsChosen: true)
        player.currentBitrate = 16_000_000
        stubItem("grid-film")
        refuseStream("grid-film")
        await player.prefetchNext(card("grid-film"))
        XCTAssertEqual(itemAsks("grid-film"), 1)
        XCTAssertEqual(askedCeiling(for: "grid-film"), 41_500_000, "its own top, and its own picture under it")
        var opts = player.options
        opts.startSeconds = nil
        await player.play(item: card("grid-film"), options: opts, meta: StartMeta(inherited: true, quiet: true))
        XCTAssertEqual(itemAsks("grid-film"), 1, "asked a second time")
        XCTAssertEqual(askedCeiling(for: "grid-film"), 41_500_000)
        XCTAssertEqual(player.currentBitrate, 16_000_000)
    }

    // MARK: The first opening, judged

    /// Auto's top being opened for a 1080p film, no picture yet.
    private func opening(judged: Bool) -> BaseItem {
        let film = card("opening-film")
        player.item = film
        player.isActive = true
        player.isOpening = true
        player.isPaused = false
        player.options = StreamOptions(maxBitrate: 16_000_000)
        // Resumed twenty minutes in; the clock has not heard of it yet.
        player.options.startSeconds = 1_200
        player.position = 0
        player.currentBitrate = 16_000_000
        player.adaptive.begin(inherited: false, ceiling: 16_000_000, powerCap: nil, top: 16_000_000,
                              chosen: false, judged: judged)
        refuseStream("opening-film")
        return film
    }

    private func streamAsks(_ id: String) -> Int {
        StubURLProtocol.requests.filter { $0.url?.path.hasSuffix("/Items/\(id)/PlaybackInfo") == true }.count
    }

    /// Eight seconds in with 3 Mbps arriving, the 16 Mbps stream is given
    /// up for the one 3 Mbps carries, and the figure is remembered.
    func testAnOpeningTheLineCannotCarryIsReopenedAtWhatItCarries() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        let film = opening(judged: true)
        XCTAssertEqual(player.openingNeed, 16_000_000)
        XCTAssertFalse(player.judgeOpening(after: 6, arriving: 3_000_000))
        XCTAssertEqual(streamAsks(film.Id), 0)
        XCTAssertTrue(player.judgeOpening(after: 8, arriving: 3_100_000))
        let deadline = Date().addingTimeInterval(5)
        while streamAsks(film.Id) == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(askedCeiling(for: film.Id), 2_500_000)
        XCTAssertEqual(player.options.startSeconds, 1_200, "reopened where the title was opened")
        XCTAssertEqual(player.speedMemory?.itemId, film.Id)
        XCTAssertEqual(player.speedMemory?.bitsPerSecond ?? 0, 3_100_000, accuracy: 1)
        // Once: the looks that follow ask for nothing more.
        XCTAssertFalse(player.judgeOpening(after: 10, arriving: 3_000_000))
        XCTAssertFalse(player.adaptive.judgesOpening)
    }

    /// 20 Mbps arriving for a 16 Mbps stream: nearly ready, so nothing is
    /// asked of the server until a new stream would have been quicker.
    func testAnOpeningNearlyReadyIsReopenedOnlyOnceItsWaitIsOver() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        let film = opening(judged: true)
        for seconds in stride(from: 6.0, through: 12, by: 2) {
            XCTAssertFalse(player.judgeOpening(after: seconds, arriving: 20_000_000))
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(streamAsks(film.Id), 0)
        XCTAssertTrue(player.judgeOpening(after: 14, arriving: 20_000_000))
        let deadline = Date().addingTimeInterval(5)
        while streamAsks(film.Id) == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(askedCeiling(for: film.Id), 10_000_000)
    }

    func testAnOpeningThatIsNotAutosOwnIsLeftToOpen() async throws {
        let film = opening(judged: false)
        XCTAssertFalse(player.judgeOpening(after: 8, arriving: 3_000_000))
        XCTAssertFalse(player.judgeOpening(after: 10, arriving: 3_000_000))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(streamAsks(film.Id), 0)
    }

    func testNothingArrivingReopensNothing() async throws {
        let film = opening(judged: true)
        for seconds in stride(from: 2.0, through: 24, by: 2) {
            XCTAssertFalse(player.judgeOpening(after: seconds, arriving: nil))
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(streamAsks(film.Id), 0)
    }

    /// What the stream being opened takes: no more than the file's own rate
    /// and room for the sound, where the file is lighter than its rung.
    func testWhatAnOpeningTakesIsNoMoreThanTheFile() {
        _ = opening(judged: true)
        var source = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: "h264")])
        source.Bitrate = 4_000_000
        player.source = PlaybackSource(
            url: URL(string: "\(ClientStub.server)/videos/opening-film/main.m3u8")!, isTranscode: true,
            mediaSourceId: "opening-film", playSessionId: "opening", live: false, mediaSource: source)
        defer { player.source = nil }
        XCTAssertEqual(player.openingNeed, 5_500_000)
    }

    // MARK: What AVPlayer says is arriving

    func testBytesOverTheClockAreTheReading() {
        XCTAssertEqual(AVEngine.arrivalRate(bytes: 750_000, over: 2) ?? 0, 3_000_000, accuracy: 1)
    }

    func testNothingOrNextToNothingArrivingIsNoReading() {
        XCTAssertNil(AVEngine.arrivalRate(bytes: 0, over: 2))
        XCTAssertNil(AVEngine.arrivalRate(bytes: 1_355, over: 2), "a playlist and a header")
        XCTAssertNil(AVEngine.arrivalRate(bytes: 750_000, over: 0.2), "too short a look")
    }

    // MARK: The line's reading across a slow server start

    /// The access log's totals a second apart, as `takeLinkReading` sees
    /// them: (byte count, `transferDuration`) at each look.
    private func readings(_ looks: [(Int64, Double)], every interval: TimeInterval = 1) -> [Double?] {
        var meter = AVEngine.TransferMeter()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        return looks.enumerated().map { index, look in
            meter.reading(bytes: look.0, transferSeconds: look.1, at: start.addingTimeInterval(Double(index) * interval))
        }
    }

    /// As AVPlayer's log read on a line shaped to 50 Mbps, with the
    /// server ten seconds starting its encoder: the playlist and header,
    /// nothing for ten seconds, the first segment in four, and then a
    /// transfer time with the wait in it. Bytes over that time were 9 Mbps.
    func testAStreamsFirstReadingLeavesOutTheServersWait() {
        let waiting = Array(repeating: (Int64(1_355), 0.0), count: 10)
        let arriving: [(Int64, Double)] = [(3_671_371, 0), (7_603_531, 0), (11_273_547, 0), (15_176_215, 13.10)]
        let after: [(Int64, Double)] = [(19_370_519, 13.10), (23_522_824, 15.53)]
        let got = readings(waiting + arriving + after)
        XCTAssertTrue(got.prefix(13).allSatisfy { $0 == nil }, "nothing counted, nothing read")
        // 15.2 MB in the four seconds since the last look that found
        // nothing new: 30 Mbps, where the log's own time said 9.3.
        XCTAssertEqual(got[13] ?? 0, Double(15_176_215 - 1_355) * 8 / 4, accuracy: 1)
        XCTAssertGreaterThan(got[13] ?? 0, 30_000_000)
        // From there on, bytes over the log's transfer time as ever.
        XCTAssertNil(got[14])
        XCTAssertEqual(got[15] ?? 0, Double(23_522_824 - 15_176_215) * 8 / (15.53 - 13.10), accuracy: 1)
    }

    func testOnASlowLineWithNoWaitTheFirstReadingIsTheLine() {
        // 3 Mbps: 375 kB a second for 32 seconds, and the log's time agrees.
        var looks: [(Int64, Double)] = [(1_355, 0)]
        for second in 1...32 { looks.append((1_355 + Int64(second) * 375_000, second == 32 ? 32 : 0)) }
        let got = readings(looks)
        XCTAssertTrue(got.dropLast().allSatisfy { $0 == nil })
        XCTAssertEqual(got.last.flatMap { $0 } ?? 0, 3_000_000, accuracy: 1)
    }

    /// Looked at only before and after, there is no saying how long the
    /// first segment took to come: no reading, where there was a low one.
    func testAFirstTransferNobodyWatchedArriveGivesNoReading() {
        let got = readings([(1_355, 0), (23_522_824, 15.53), (36_454_712, 17.87)], every: 8)
        XCTAssertNil(got[0])
        XCTAssertNil(got[1])
        XCTAssertEqual(got[2] ?? 0, Double(36_454_712 - 23_522_824) * 8 / (17.87 - 15.53), accuracy: 1)
        // Nor with one look that caught it part way: a whole segment since
        // the look before is still not timed.
        XCTAssertNil(readings([(1_355, 0), (1_355, 0), (15_176_215, 13.10)])[2])
    }

    func testAnArrivalThatStopsIsTimedFromWhereItPickedUp() {
        // 2 MB, nothing for three looks, then 9 MB over three seconds.
        let got = readings([(0, 0), (1_000_000, 0), (2_000_000, 0), (2_000_000, 0), (2_000_000, 0), (2_000_000, 0),
                            (5_000_000, 0), (8_000_000, 0), (11_000_000, 14)])
        XCTAssertEqual(got.last.flatMap { $0 } ?? 0, 9_000_000 * 8 / 3, accuracy: 1)
    }

    func testAStreamFirstLookedAtOnceItPlaysReadsAsItAlwaysDid() {
        // The first look comes with a transfer already counted: bytes over
        // the log's own time from there, small amounts left to add up.
        let got = readings([(20_000_000, 15), (20_100_000, 15.1), (24_000_000, 15.1), (28_000_000, 17.5)])
        XCTAssertNil(got[0])
        XCTAssertNil(got[1], "too little")
        XCTAssertNil(got[2], "no time counted for it yet")
        XCTAssertEqual(got[3] ?? 0, 8_000_000 * 8 / 2.5, accuracy: 1)
    }

    func testTotalsThatStartOverAreAFirstLookAgain() {
        var meter = AVEngine.TransferMeter()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertNil(meter.reading(bytes: 20_000_000, transferSeconds: 15, at: start))
        XCTAssertNotNil(meter.reading(bytes: 28_000_000, transferSeconds: 17, at: start + 1))
        // A new log event: nothing counted yet, and a wait before its first bytes.
        XCTAssertNil(meter.reading(bytes: 0, transferSeconds: 0, at: start + 2))
        XCTAssertNil(meter.reading(bytes: 0, transferSeconds: 0, at: start + 7))
        XCTAssertNil(meter.reading(bytes: 4_000_000, transferSeconds: 0, at: start + 8))
        XCTAssertEqual(meter.reading(bytes: 8_000_000, transferSeconds: 7, at: start + 9) ?? 0, 32_000_000, accuracy: 1)
        meter.reset()
        XCTAssertNil(meter.reading(bytes: 9_000_000, transferSeconds: 8, at: start + 10))
    }
}
