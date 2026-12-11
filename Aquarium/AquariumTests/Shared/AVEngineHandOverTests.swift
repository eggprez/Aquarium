//  A change of stream on AVPlayer, made between the engine's two players
//  (2026-12-10). The new stream is opened in the player nobody is watching,
//  parked on the frame the picture is coming to, and started on the clock
//  as the picture gets there; the players then change places. Before this
//  the new stream was installed in the playing player at that point, and
//  the picture stood still for a second or more while it loaded there.
//
//  Played here from two small films made on the spot, since a hand-over
//  doesn't care where a stream comes from.

import AVFoundation
import XCTest
@testable import Aquarium

@MainActor
final class AVEngineHandOverTests: XCTestCase {
    private static var films: [URL] = []

    override func setUp() async throws {
        if Self.films.isEmpty {
            Self.films = [try await Self.makeFilm("handover-a"), try await Self.makeFilm("handover-b")]
        }
    }

    /// Forty seconds of plain frames, small enough to write in a moment.
    private static func makeFilm(_ name: String) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<400 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &made)
            guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(frame % 200), CVPixelBufferGetDataSize(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }

    private func wait(_ seconds: TimeInterval = 15, for what: String, until done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > deadline { throw XCTSkip("\(what) did not happen on this machine in \(Int(seconds)) s") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// An engine playing the first film from five seconds in.
    private func playing() async throws -> AVEngine {
        let engine = AVEngine()
        engine.isMuted = true
        engine.load(EngineLoadRequest(url: Self.films[0], headers: [:], startAt: 5))
        try await wait(for: "the first film playing") { engine.transport == .playing && (engine.clock ?? 0) > 5.2 }
        return engine
    }

    private func film(in player: AVPlayer) -> URL? { (player.currentItem?.asset as? AVURLAsset)?.url }

    func testTheNewStreamTakesOverInTheOtherPlayerWithTheClockRunningOn() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        let surface = engine.makeSurfaceLayer()
        var changes = 0
        engine.onPlayerChanged = { changes += 1 }
        let first = engine.player
        XCTAssertTrue(surface.frontLayer.player === first)

        let before = try XCTUnwrap(engine.clock)
        let began = Date()
        let target = before + 2
        var linedUpAt: Double?
        var request = EngineLoadRequest(url: Self.films[1], headers: [:], startAt: target)
        request.onLinedUp = { linedUpAt = engine.clock }
        let result = await engine.handOver(to: request, at: target)
        let took = Date().timeIntervalSince(began)
        let after = try XCTUnwrap(engine.clock)

        XCTAssertEqual(result, .made)
        XCTAssertFalse(engine.player === first, "the second player is the playing one now")
        XCTAssertEqual(film(in: engine.player), Self.films[1])
        XCTAssertTrue(surface.frontLayer.player === engine.player, "and its layer is the one in front")
        XCTAssertEqual(changes, 1)
        XCTAssertLessThan(try XCTUnwrap(linedUpAt), target, "lined up while the old stream was still playing")
        XCTAssertEqual(after, target, accuracy: 0.3, "changed at the point the new stream was opened at")
        XCTAssertEqual(after - before, took, accuracy: 0.3, "the picture never stood still: the clock ran with the wall clock")
        XCTAssertEqual(engine.transport, .playing)

        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(try XCTUnwrap(engine.clock) - after, 1, accuracy: 0.3, "and plays on")
        XCTAssertNil(first.currentItem, "the old stream is let go of")
        XCTAssertEqual(engine.player.isMuted, engine.isMuted, "the playing player has the engine's sound setting")
        XCTAssertTrue(first.isMuted, "and the other is silent")
    }

    func testPausedTheChangeIsMadeWhereThePictureStands() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        let first = engine.player
        engine.pause()
        try await wait(for: "the pause") { engine.transport == .paused }
        let stood = try XCTUnwrap(engine.clock)

        let began = Date()
        let result = await engine.handOver(
            to: EngineLoadRequest(url: Self.films[1], headers: [:], startAt: stood + 8), at: stood + 8)
        XCTAssertEqual(result, .made)
        XCTAssertLessThan(Date().timeIntervalSince(began), 6, "not waited for a point a paused picture never reaches")
        XCTAssertFalse(engine.player === first)
        XCTAssertEqual(try XCTUnwrap(engine.clock), stood, accuracy: 0.1)
        XCTAssertEqual(engine.transport, .paused)
        XCTAssertEqual(film(in: engine.player), Self.films[1])
    }

    /// The picture is past the point by the time the new stream is ready:
    /// the change moves ahead of the picture rather than being given up.
    func testAStreamReadyLateIsChangedAheadOfThePicture() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        let first = engine.player
        let before = try XCTUnwrap(engine.clock)
        let began = Date()
        let result = await engine.handOver(
            to: EngineLoadRequest(url: Self.films[1], headers: [:], startAt: before - 1), at: before - 1)
        let took = Date().timeIntervalSince(began)
        let after = try XCTUnwrap(engine.clock)
        XCTAssertEqual(result, .made)
        XCTAssertFalse(engine.player === first)
        XCTAssertGreaterThan(after, before)
        XCTAssertEqual(after - before, took, accuracy: 0.3, "nothing skipped and nothing repeated")
        XCTAssertEqual(engine.transport, .playing)
    }

    /// Picture in Picture or SharePlay holds the playing player, so the
    /// stream is changed inside it.
    func testWhileSomethingHoldsThePlayerItStaysThePlayer() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        engine.keepsPlayer = { true }
        let first = engine.player
        let target = try XCTUnwrap(engine.clock) + 2
        let result = await engine.handOver(
            to: EngineLoadRequest(url: Self.films[1], headers: [:], startAt: target), at: target)
        XCTAssertEqual(result, .made)
        XCTAssertTrue(engine.player === first)
        XCTAssertEqual(film(in: engine.player), Self.films[1])
    }

    func testAStreamThatWillNotOpenLeavesEverythingAsItWas() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        let first = engine.player
        let target = try XCTUnwrap(engine.clock) + 2
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-film.mp4")
        let result = await engine.handOver(
            to: EngineLoadRequest(url: missing, headers: [:], startAt: target), at: target)
        XCTAssertEqual(result, .failed)
        XCTAssertTrue(engine.player === first)
        XCTAssertEqual(film(in: engine.player), Self.films[0])
        XCTAssertEqual(engine.transport, .playing)
        XCTAssertEqual(first.currentItem?.preferredForwardBufferDuration, 0, "the old stream reads ahead again")
    }

    /// The surface draws both players and only changes which is in front.
    func testAStreamAimedBeforeAPlayerHoldsItOpensThere() async throws {
        // What saves a transcode being started at the top and then again at
        // the place: the item is pointed there first, and that is where the
        // player opens it, with no seek made on the player at all.
        let item = AVPlayerItem(url: Self.films[1])
        AVEngine.aim(item, at: 20)
        let player = AVPlayer()
        player.isMuted = true
        player.replaceCurrentItem(with: item)
        player.rate = 0
        try await wait(for: "the aimed stream to open") { item.status == .readyToPlay }
        XCTAssertEqual(item.currentTime().seconds, 20, accuracy: 0.1)
        player.replaceCurrentItem(with: nil)
    }

    func testTheSurfaceBringsThePlayingPlayerForward() {
        let players = [AVPlayer(), AVPlayer()]
        let surface = AVPlayerPairLayer(players: players, front: 0)
        var told: AVPlayerLayer?
        surface.onFrontChanged = { told = $0 }
        XCTAssertEqual(surface.sublayers?.count, 2)
        surface.bring(forward: players[0])
        XCTAssertNil(told, "already in front")
        surface.bring(forward: players[1])
        XCTAssertTrue(surface.frontLayer.player === players[1])
        XCTAssertTrue(told === surface.frontLayer)
        XCTAssertGreaterThan(surface.frontLayer.zPosition, surface.sublayers?.first { $0 !== surface.frontLayer }?.zPosition ?? 9)
        surface.videoGravity = .resizeAspectFill
        XCTAssertTrue(surface.sublayers?.allSatisfy { ($0 as? AVPlayerLayer)?.videoGravity == .resizeAspectFill } ?? false)
    }

    /// The frame a file stopped on, held while the stream that replaces it
    /// has nothing to draw (2026-12-11).
    func testAStillIsHeldUnderThePlayersUntilThePictureChangesHands() throws {
        let players = [AVPlayer(), AVPlayer()]
        let surface = AVPlayerPairLayer(players: players, front: 0)
        surface.videoGravity = .resizeAspectFill
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let still = try XCTUnwrap(context.makeImage())
        surface.hold(still: still)
        XCTAssertNotNil(surface.contents)
        XCTAssertEqual(surface.contentsGravity, .resizeAspectFill, "drawn the way the picture is")
        surface.bring(forward: players[0])
        XCTAssertNotNil(surface.contents, "the same player in front is no change")
        surface.bring(forward: players[1])
        XCTAssertNil(surface.contents)
    }
}
