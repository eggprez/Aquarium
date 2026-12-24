//  Auto picked in the player, and the "can't keep up" notice, found by
//  watching a film on a line that came and went (2026-12-11).

import AVFoundation
import XCTest
@testable import Aquarium

@MainActor
final class AutoQualityChoiceTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private var prefs: Preferences { .shared }
    private var saved: (adaptive: Bool, bitrate: Int?)!

    override func setUp() async throws {
        ClientStub.install()
        saved = (prefs.adaptiveQuality, prefs.defaultBitrate)
        player.qualityPinned = false
        player.speedMemory = nil
        player.clearBitrateNotice()
        player.clearStarvation()
        player.errorMessage = nil
        var film = BaseItem()
        film.Id = "auto-choice-film"
        film.type = "Movie"
        player.item = film
        player.isLocal = false
        player.currentBitrate = 5_000_000
        player.isPaused = false
        player.outgoingQuiesced = false
        player.reopensPaused = false
        player.isActive = true
    }

    override func tearDown() async throws {
        // Waited for: left running, it cleared the next test's film.
        await player.stop(reason: "test").value
        player.isActive = false
        player.item = nil
        player.currentBitrate = nil
        player.clearBitrateNotice()
        player.clearStarvation()
        player.qualityPinned = false
        player.speedMemory = nil
        prefs.adaptiveQuality = saved.adaptive
        prefs.defaultBitrate = saved.bitrate
        ClientStub.remove()
    }

    /// Any reopen asks the server for the stream.
    private var reopened: Bool {
        StubURLProtocol.requests.contains { $0.url?.path.hasSuffix("/PlaybackInfo") == true }
    }

    func testAutoPickedWhileItIsOnChangesNothing() async {
        prefs.adaptiveQuality = true
        await player.applyQualityChoice(.auto)
        XCTAssertEqual(player.currentBitrate, 5_000_000, "jumped to the original")
        XCTAssertFalse(reopened)
        XCTAssertEqual(player.qualitySelection, .auto)
    }

    func testAutoPickedOverAFixedQualityKeepsTheStream() async {
        prefs.adaptiveQuality = false
        prefs.defaultBitrate = 5_000_000
        await player.applyQualityChoice(.auto)
        XCTAssertEqual(player.currentBitrate, 5_000_000, "jumped to the original")
        XCTAssertFalse(reopened)
        XCTAssertEqual(player.qualitySelection, .auto)
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertNil(prefs.defaultBitrate)
    }

    func testTheOfferOfLessWaitsWhileAutoIsAlreadyBringingItIn() {
        player.streamIsStarved = true
        XCTAssertTrue(player.offersSmallerStream)
        player.handingOverFrom = .init(bitrate: nil)
        XCTAssertFalse(player.offersSmallerStream, "offered what is already on its way")
        player.handingOverFrom = nil
        player.currentBitrate = Quality.choices.last?.maxBitrate
        XCTAssertFalse(player.offersSmallerStream, "there is nothing smaller")
    }

    func testANewStreamStartsWithNothingHeldAgainstIt() {
        player.streamIsStarved = true
        player.recentWaits = [Date(), Date()]
        player.clearStarvation()
        XCTAssertFalse(player.streamIsStarved)
        XCTAssertTrue(player.recentWaits.isEmpty)
    }

    /// The stream failed as a step down was being made, and was reopened at
    /// the new quality with nothing said.
    func testARecoveryStillSaysTheMoveItInterrupted() async throws {
        let notice = PlayerModel.BitrateNotice(isUp: false, headline: "16 Mbps", detail: "Network slowed")
        player.announceMove(notice, handOverAt: 112)
        let film = try XCTUnwrap(player.item)
        StubURLProtocol.stub("/Items/auto-choice-film/PlaybackInfo", .init(error: .notConnectedToInternet))
        let opening = Task { await player.play(item: film, meta: StartMeta(inherited: true, quiet: true, recovering: true)) }
        var said = false
        for _ in 0..<200 where !said {
            await Task.yield()
            said = player.bitrateNotice?.id == notice.id
            if !said { try? await Task.sleep(for: .milliseconds(1)) }
        }
        await opening.value
        XCTAssertTrue(said)
    }

    // MARK: The next title (2026-12-23)

    private func episode(_ id: String, bitrate: Int, width: Int, height: Int) -> BaseItem {
        var source = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: "h264")])
        source.Id = id
        source.Bitrate = bitrate
        source.MediaStreams?[0].Width = width
        source.MediaStreams?[0].Height = height
        var item = BaseItem()
        item.Id = id
        item.type = "Episode"
        item.MediaSources = [source]
        return item
    }

    /// What the server was last asked to send `id` at.
    private func askedBitrate(for id: String) -> Int? {
        StubURLProtocol.requests.last { $0.url?.path.hasSuffix("/Items/\(id)/PlaybackInfo") == true }
            .flatMap(StubURLProtocol.jsonBody(of:))?["MaxStreamingBitrate"] as? Int
    }

    /// Plays `first` at `bitrate` under Auto, then starts `next` as the
    /// next episode is started. The server doesn't answer: what was asked
    /// of it is the test.
    private func follow(_ first: BaseItem, at bitrate: Int, with next: BaseItem, line: Double? = nil) async throws {
        prefs.adaptiveQuality = true
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        player.item = first
        player.options = StreamOptions(maxBitrate: bitrate, bitrateIsChosen: true)
        player.currentBitrate = bitrate
        remember(line, of: first)
        StubURLProtocol.stub("/Items/\(next.Id)/PlaybackInfo", .init(error: .notConnectedToInternet))
        var opts = player.options
        opts.startSeconds = nil
        await player.play(item: next, options: opts, meta: StartMeta(inherited: true, quiet: true))
    }

    /// What the title playing has learnt of the line, as a check or a
    /// climb leaves it.
    private func remember(_ line: Double?, of item: BaseItem) {
        player.speedMemory = line.map {
            SpeedMemory(item: item, bitsPerSecond: $0, interface: player.client.lastInterface)
        }
    }

    /// A 4K episode after a 1080p one at its top was asked for at the 1080p
    /// rung, and could never climb to 4K; then at 4K whatever the line.
    /// With a line known to carry it, it is asked for at its own top.
    func testABiggerNextTitleIsAskedForAtItsOwnTopOnALineKnownToCarryIt() async throws {
        let hd = episode("auto-next-hd", bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = episode("auto-next-uhd", bitrate: 20_000_000, width: 3840, height: 2160)
        try await follow(hd, at: 16_000_000, with: uhd, line: 60_000_000)
        XCTAssertEqual(askedBitrate(for: uhd.Id), 36_000_000)
        XCTAssertEqual(player.currentBitrate, 36_000_000)
    }

    /// With nothing known of the line it opens where the last one played,
    /// and the checks climb from there.
    func testABiggerNextTitleWithNoLineKnownIsAskedForAtTheRungThatWasPlaying() async throws {
        let hd = episode("auto-next-hd", bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = episode("auto-next-uhd", bitrate: 20_000_000, width: 3840, height: 2160)
        try await follow(hd, at: 16_000_000, with: uhd)
        XCTAssertEqual(askedBitrate(for: uhd.Id), 16_000_000)
    }

    /// On a line known to carry something in between, that.
    func testABiggerNextTitleIsAskedForAtTheBestRungTheKnownLineCarries() async throws {
        let hd = episode("auto-next-hd", bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = episode("auto-next-uhd", bitrate: 60_000_000, width: 3840, height: 2160)
        try await follow(hd, at: 16_000_000, with: uhd, line: 40_000_000)
        XCTAssertEqual(askedBitrate(for: uhd.Id), 20_000_000)
    }

    /// What another title, or another network, learnt is not about this line.
    func testALineRememberedOfAnotherTitleIsNotUsed() async throws {
        let hd = episode("auto-next-hd", bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = episode("auto-next-uhd", bitrate: 20_000_000, width: 3840, height: 2160)
        prefs.adaptiveQuality = true
        player.item = hd
        player.options = StreamOptions(maxBitrate: 16_000_000, bitrateIsChosen: true)
        player.currentBitrate = 16_000_000
        remember(60_000_000, of: episode("auto-next-other", bitrate: 6_000_000, width: 1920, height: 1080))
        XCTAssertEqual(player.carriedBitrate(to: uhd, options: player.options), 16_000_000)
    }

    /// A heavy 1080p file after a 4K one at its top was asked for at the 4K
    /// rung, which is not its top, so its picture was re-encoded.
    func testASmallerNextTitleIsAskedForAtItsOwnTopWithItsCopyCeiling() async throws {
        let uhd = episode("auto-next-uhd", bitrate: 20_000_000, width: 3840, height: 2160)
        let remux = episode("auto-next-remux", bitrate: 40_000_000, width: 1920, height: 1080)
        try await follow(uhd, at: 36_000_000, with: remux)
        XCTAssertEqual(player.currentBitrate, 16_000_000)
        XCTAssertEqual(askedBitrate(for: remux.Id), 41_500_000, "the file's own picture, copied")
    }

    /// Held under its top by the line, the rung comes along.
    func testARungBelowTheTopIsCarriedToTheNextTitle() async throws {
        let hd = episode("auto-next-hd", bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = episode("auto-next-uhd", bitrate: 20_000_000, width: 3840, height: 2160)
        try await follow(hd, at: 5_000_000, with: uhd)
        XCTAssertEqual(askedBitrate(for: uhd.Id), 5_000_000)
    }

    /// The stream fetched ahead of time is the one `play` then asks for.
    func testTheStreamFetchedAheadIsAskedForAtTheSameRung() async throws {
        prefs.adaptiveQuality = true
        let hd = episode("auto-next-hd", bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = episode("auto-next-uhd", bitrate: 20_000_000, width: 3840, height: 2160)
        player.item = hd
        player.options = StreamOptions(maxBitrate: 16_000_000, bitrateIsChosen: true)
        player.currentBitrate = 16_000_000
        XCTAssertEqual(player.carriedBitrate(to: uhd, options: player.options), 16_000_000, "no line known")
        remember(60_000_000, of: hd)
        XCTAssertEqual(player.carriedBitrate(to: uhd, options: player.options), 36_000_000)
        StubURLProtocol.stub("/Items/\(uhd.Id)/PlaybackInfo", .init(error: .notConnectedToInternet))
        await player.prefetchNext(uhd)
        XCTAssertEqual(askedBitrate(for: uhd.Id), 36_000_000)
    }

    /// With a quality held by hand nothing is redrawn: it is the rung asked for.
    func testAHeldQualityIsCarriedAsItIs() async throws {
        prefs.adaptiveQuality = false
        let hd = episode("auto-next-hd", bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = episode("auto-next-uhd", bitrate: 20_000_000, width: 3840, height: 2160)
        player.item = hd
        player.options = StreamOptions(maxBitrate: 16_000_000, bitrateIsChosen: true)
        XCTAssertEqual(player.carriedBitrate(to: uhd, options: player.options), 16_000_000)
    }

    // MARK: Paused

    /// A stream lined up under a pause waits for play; a subtitle picked
    /// meanwhile must not wait with it.
    func testALinedUpStreamMakesWayForTheViewersChangeOnlyWhilePaused() async {
        player.tracksApplied = true
        player.isPaused = true
        XCTAssertFalse(player.handOverShouldYield)
        let turn = player.enqueueChange("test") { _ in }
        XCTAssertTrue(player.handOverShouldYield)
        player.isPaused = false
        XCTAssertFalse(player.handOverShouldYield)
        await turn.value
        player.isPaused = true
        XCTAssertFalse(player.handOverShouldYield, "its turn has come")
    }

    /// Play after a long pause reopens the stream, and it has to play.
    func testPlayAfterALongPauseReopensPlaying() async throws {
        StubURLProtocol.stub("/Items/auto-choice-film/PlaybackInfo", .init(error: .notConnectedToInternet))
        player.isPaused = true
        player.pausedAt = Date().addingTimeInterval(-PlayerModel.longestPlainResume - 1)
        XCTAssertTrue(player.reopenAfterLongPause())
        let deadline = Date().addingTimeInterval(5)
        while !reopened, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(reopened)
        XCTAssertFalse(player.reopensPaused, "play was pressed, and it came back paused")
    }

    // MARK: The server doesn't answer

    #if !os(tvOS)
    /// Auto's own move could not be asked for, and the film it was playing
    /// was stopped for "This didn't play" (2026-12-11).
    func testAnAutoMoveTheServerDoesNotAnswerLeavesThePicturePlaying() async throws {
        let url = try await Self.makeFilm()
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = try XCTUnwrap(player.makeEngine(.apple))
        engine.isMuted = true
        defer { engine.isMuted = false }
        engine.load(EngineLoadRequest(url: url, headers: [:], startAt: 5))
        let deadline = Date().addingTimeInterval(15)
        while engine.transport != .playing || (engine.clock ?? 0) < 5.5 || player.duration < 100 || player.isBuffering {
            if Date() > deadline { throw XCTSkip("the film did not play on this machine") }
            try await Task.sleep(for: .milliseconds(20))
        }
        player.isOpening = false
        player.currentBitrate = nil
        player.options = StreamOptions()
        StubURLProtocol.stub("/Items/auto-choice-film/PlaybackInfo", .init(error: .networkConnectionLost))
        let film = try XCTUnwrap(player.item)
        let notice = PlayerModel.BitrateNotice(isUp: false, headline: "2.5 Mbps", detail: "Connection slowed")
        await player.play(item: film, options: StreamOptions(maxBitrate: 2_500_000, startSeconds: engine.clock),
                          meta: StartMeta(inherited: true, quiet: true, notice: notice))
        XCTAssertEqual(StubURLProtocol.requests.filter { $0.url?.path.hasSuffix("/PlaybackInfo") == true }.count, 2, "asked again once")
        XCTAssertNil(player.errorMessage)
        XCTAssertNil(player.currentBitrate, "still the original")
        XCTAssertNil(player.options.maxBitrate)
        XCTAssertNil(player.bitrateNotice)
        XCTAssertNil(player.handingOverFrom)
        XCTAssertFalse(player.isPaused)
        XCTAssertFalse(player.outgoingQuiesced)
        let at = try XCTUnwrap(engine.clock)
        try await Task.sleep(for: .seconds(1))
        XCTAssertGreaterThan(engine.clock ?? 0, at + 0.5, "the picture plays on")
    }

    /// Two minutes of plain frames.
    private static func makeFilm() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("auto-choice-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try XCTUnwrap(made)
        for frame in 0..<480 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 4))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }
    #endif
}
