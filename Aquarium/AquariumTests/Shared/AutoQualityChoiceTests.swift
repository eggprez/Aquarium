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
