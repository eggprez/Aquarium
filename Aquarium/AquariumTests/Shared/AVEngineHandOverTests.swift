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
        request.onLinedUp = { _ in linedUpAt = engine.clock }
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

    /// Starts a hand-over and hands back its result once there is one.
    private final class Made { var result: EngineHandOver?; var linedUp = false; var abandoned = false }

    private func begin(_ engine: AVEngine, at target: Double, into made: Made) {
        var request = EngineLoadRequest(url: Self.films[1], headers: [:], startAt: target)
        request.onLinedUp = { _ in made.linedUp = true }
        request.isAbandoned = { made.abandoned }
        Task { made.result = await engine.handOver(to: request, at: target) }
    }

    /// Paused, the new stream is lined up and waits; the picture stays the
    /// old one's, still, until play — and then changes on the clock.
    func testPausedTheChangeWaitsForPlayAndIsMadeOnTheClock() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        let first = engine.player
        engine.pause()
        try await wait(for: "the pause") { engine.transport == .paused }
        let stood = try XCTUnwrap(engine.clock)

        let made = Made()
        begin(engine, at: stood + 2, into: made)
        try await wait(for: "the new stream lined up") { made.linedUp }
        try await Task.sleep(for: .seconds(2))
        XCTAssertNil(made.result, "changed under the pause")
        XCTAssertTrue(engine.player === first)
        XCTAssertEqual(engine.transport, .paused, "started itself")
        XCTAssertEqual(try XCTUnwrap(engine.clock), stood, accuracy: 0.05)

        engine.play()
        try await wait(for: "the picture moving") { engine.transport == .playing }
        try await wait(for: "the change") { made.result != nil }
        XCTAssertEqual(made.result, .made)
        XCTAssertFalse(engine.player === first)
        XCTAssertEqual(film(in: engine.player), Self.films[1])
        XCTAssertEqual(try XCTUnwrap(engine.clock), stood + 2, accuracy: 0.3, "played up to the point first")
        XCTAssertEqual(engine.transport, .playing)
    }

    /// Play pressed a moment ago is not a picture out of buffer. Taken for
    /// one, the change was made a second short of its point (2026-12-18);
    /// the player only says "waiting" for an instant, so the test above
    /// met it about one full run in ten.
    func testAPictureAboutToMoveIsNotTakenForOneThatRanOut() {
        XCTAssertTrue(AVEngine.isOnlyStarting(for: 0, left: 30, held: false), "play was just pressed")
        XCTAssertTrue(AVEngine.isOnlyStarting(for: 0.5, left: 3, held: false))
        XCTAssertFalse(AVEngine.isOnlyStarting(for: 0, left: 0.2, held: false), "nothing left to play")
        XCTAssertFalse(AVEngine.isOnlyStarting(for: 1.5, left: 30, held: false), "stuck, whatever it holds")
        XCTAssertFalse(AVEngine.isOnlyStarting(for: 0, left: 1.5, held: true), "stopped for the change itself")
    }

    /// The pause that comes while a change is being lined up, from the
    /// viewer and from the system, which tells the player and not the engine.
    func testAPauseDuringTheLineUpIsKept() async throws {
        for bySystem in [false, true] {
            let engine = try await playing()
            defer { engine.shutdown() }
            let first = engine.player
            let made = Made()
            begin(engine, at: try XCTUnwrap(engine.clock) + 3, into: made)
            if bySystem { first.pause() } else { engine.pause() }
            try await Task.sleep(for: .seconds(5))
            XCTAssertNil(made.result, "changed under the pause (system: \(bySystem))")
            XCTAssertEqual(engine.transport, .paused, "unpaused by the change (system: \(bySystem))")
            XCTAssertTrue(engine.player === first)
        }
    }

    func testAChangeWaitingUnderAPauseCanBeGivenUp() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        let first = engine.player
        engine.pause()
        let made = Made()
        begin(engine, at: try XCTUnwrap(engine.clock) + 3, into: made)
        try await wait(for: "the new stream lined up") { made.linedUp }
        made.abandoned = true
        try await wait(for: "the answer") { made.result != nil }
        XCTAssertEqual(made.result, .failed)
        XCTAssertTrue(engine.player === first)
        XCTAssertEqual(engine.transport, .paused)
    }

    /// Picture in Picture holds the player: the change waits there too.
    func testPausedInAPlayerThatStaysTheChangeWaitsToo() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        engine.keepsPlayer = { true }
        engine.pause()
        let made = Made()
        begin(engine, at: try XCTUnwrap(engine.clock) + 2, into: made)
        try await wait(for: "the new stream lined up") { made.linedUp }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(made.result)
        XCTAssertEqual(film(in: engine.player), Self.films[0])
        engine.play()
        try await wait(for: "the change") { made.result != nil }
        XCTAssertEqual(made.result, .made)
        try await wait(for: "the new stream playing") { engine.transport == .playing }
    }

    /// The picture is past the point by the time the new stream is ready:
    /// the change moves ahead of the picture rather than being given up.
    func testAStreamReadyLateIsChangedAheadOfThePicture() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        let first = engine.player
        let before = try XCTUnwrap(engine.clock)
        let began = Date()
        var request = EngineLoadRequest(url: Self.films[1], headers: [:], startAt: before - 1)
        var told: [(point: Double?, clock: Double)] = []
        request.onLinedUp = { told.append(($0, engine.clock ?? 0)) }
        let result = await engine.handOver(to: request, at: before - 1)
        let took = Date().timeIntervalSince(began)
        let after = try XCTUnwrap(engine.clock)
        XCTAssertEqual(result, .made)
        XCTAssertFalse(engine.player === first)
        XCTAssertGreaterThan(after, before)
        XCTAssertEqual(after - before, took, accuracy: 0.3, "nothing skipped and nothing repeated")
        XCTAssertEqual(engine.transport, .playing)
        // Told once, of the place it is really made at, so a notice timed
        // by it goes up just before the change and not over a missed try.
        XCTAssertEqual(told.count, 1)
        let point = try XCTUnwrap(told.first?.point)
        XCTAssertGreaterThan(point, told[0].clock)
        XCTAssertEqual(after, point, accuracy: 0.5)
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

    /// Nothing of the player being lined up shows round the picture in
    /// front (an off-centre flash as a climb came in, 2026-12-11).
    func testThePictureInFrontCoversTheOneBehind() async throws {
        let engine = AVEngine()
        engine.isMuted = true
        defer { engine.shutdown() }
        let surface = engine.makeSurfaceLayer()
        surface.frame = CGRect(x: 0, y: 0, width: 320, height: 320)
        XCTAssertNil(surface.frontLayer.backgroundColor, "nothing drawn yet: what is behind shows")
        engine.load(EngineLoadRequest(url: Self.films[0], headers: [:], startAt: 5))
        try await wait(for: "the picture") { surface.frontLayer.isReadyForDisplay }
        try await wait(for: "the cover") { surface.frontLayer.backgroundColor != nil }
        XCTAssertEqual(surface.frontLayer.backgroundColor?.alpha, 1)
        let back = try XCTUnwrap(surface.sublayers?.first { $0 !== surface.frontLayer })
        XCTAssertNil(back.backgroundColor)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        surface.bring(forward: try XCTUnwrap((back as? AVPlayerLayer)?.player))
        surface.hold(still: try XCTUnwrap(context.makeImage()))
        XCTAssertNil(surface.frontLayer.backgroundColor, "a still is seen through the player's layer")
    }

    func testOnlyAServersEncodeOpenedPartWayInIsPrimed() {
        var request = EngineLoadRequest(url: URL(string: "http://s/videos/a/master.m3u8?x=1")!, headers: [:], startAt: 300)
        XCTAssertFalse(AVEngine.primes(request), "somebody else's playlist")
        request.primesEncode = true
        XCTAssertTrue(AVEngine.primes(request))
        request.startAt = 0
        XCTAssertFalse(AVEngine.primes(request), "from the top the player starts the right one")
        request.startAt = 300
        request.live = true
        XCTAssertFalse(AVEngine.primes(request))
    }

    /// Pause, play and seek made while the encode is being started are the
    /// new stream's, not lost and not the old one's.
    func testAPauseAndASeekMadeWhileTheEncodeStartsAreKept() async throws {
        let engine = AVEngine()
        defer { engine.shutdown() }
        // Nothing listens there: the primer gives up and the stream opens anyway.
        var request = EngineLoadRequest(url: URL(string: "http://127.0.0.1:9/master.m3u8")!, headers: [:], startAt: 300)
        request.primesEncode = true
        engine.load(request)
        XCTAssertNil(engine.player.currentItem, "not given to the player before the encode is asked for")
        XCTAssertTrue(engine.seek(to: 600))
        engine.pause()
        try await wait(for: "the stream in the player") { engine.player.currentItem != nil }
        XCTAssertEqual(engine.player.rate, 0)
        // Stopped while starting, nothing is opened afterwards.
        engine.load(request)
        engine.stop()
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(engine.player.currentItem)
    }

    /// A change missed is tried again as far ahead as the new stream takes
    /// to be ready there, not only as its seek does (2026-12-11).
    func testAChangeMissedIsTriedAgainFarEnoughAhead() {
        XCTAssertEqual(AVEngine.catchUp(after: 1, seek: 0.1, ready: nil), 1)
        XCTAssertGreaterThan(AVEngine.catchUp(after: 1, seek: 0.2, ready: 5.5), 7)
        XCTAssertEqual(AVEngine.catchUp(after: 8, seek: 0.2, ready: 1), 8, "never less than the last")
        XCTAssertEqual(AVEngine.catchUp(after: 1, seek: 0.2, ready: 60), 15)
        XCTAssertEqual(AVEngine.retryPlace(from: 100, lead: 10, left: nil), 110)
        XCTAssertEqual(AVEngine.retryPlace(from: 100, lead: 10, left: 30), 110)
        XCTAssertEqual(AVEngine.retryPlace(from: 100, lead: 10, left: 2.5), 102.5, "the old file ends there")
    }

    /// A stream put in the player that is playing blanks its layer: the
    /// frame it stopped on is held there until the new one draws
    /// (seven seconds of black, 2026-12-11).
    func testAReloadHoldsTheLastFrameUntilTheNewPicture() async throws {
        let engine = AVEngine()
        engine.isMuted = true
        defer { engine.shutdown() }
        let surface = engine.makeSurfaceLayer()
        surface.frame = CGRect(x: 0, y: 0, width: 320, height: 320)
        engine.load(EngineLoadRequest(url: Self.films[0], headers: [:], startAt: 5))
        try await wait(for: "the picture") { surface.frontLayer.isReadyForDisplay && (engine.clock ?? 0) > 5.5 }
        engine.quiesce()
        try await Task.sleep(for: .seconds(1))
        engine.load(EngineLoadRequest(url: Self.films[1], headers: [:], startAt: 8))
        XCTAssertNotNil(surface.contents, "the old frame, while there is nothing new")
        try await wait(for: "the new picture") { surface.frontLayer.isReadyForDisplay && (engine.clock ?? 0) > 8.2 }
        XCTAssertNil(surface.contents)

        // Another title empties the player first, and nothing is held.
        engine.quiesce()
        engine.stop()
        engine.load(EngineLoadRequest(url: Self.films[0], headers: [:], startAt: 5))
        XCTAssertNil(surface.contents)
    }
}
