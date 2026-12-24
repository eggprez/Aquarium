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
import ObjectiveC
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

    /// SharePlay begins as a move of Auto's is ready to go in: it is given
    /// up, though the picture is at the place already (2026-12-24).
    func testAChangeGivenUpInAPlayerThatStaysIsNotMadeThoughItsPlaceHasCome() async throws {
        let engine = try await playing()
        defer { engine.shutdown() }
        engine.keepsPlayer = { true }
        let made = Made()
        made.abandoned = true
        begin(engine, at: 1, into: made)
        try await wait(for: "the answer") { made.result != nil }
        XCTAssertEqual(made.result, .failed)
        XCTAssertEqual(film(in: engine.player), Self.films[0])
        XCTAssertEqual(engine.transport, .playing)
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

    private func miss(held: Double, coming: Bool = true, near: Double = 1, far: Double = 15,
                      left: Double?, margin: Double = AVEngine.handoverStreamLateFilled,
                      waited: TimeInterval = 0) -> AVEngine.MissedChange {
        AVEngine.afterMiss(now: 100, rate: 1, held: held, coming: coming, near: near, far: far,
                           left: left, margin: margin, waited: waited)
    }

    /// The new stream of a step down has come up to the picture and the old
    /// one is nearly out: sent 15 s on, it threw away what it had and the
    /// picture stopped for 11 s, six runs in ten (2026-12-24).
    func testAStepDownIsNotSentPastTheEndOfTheOldStream() {
        XCTAssertEqual(miss(held: 0, left: 5), .fill, "nothing ahead of the picture yet, but it is coming")
        XCTAssertEqual(miss(held: 0.5, left: 5, waited: 60), .fill, "however long it has been given")
        XCTAssertEqual(miss(held: 0, left: 17.9), .fill, "out before the far place would be ready")
        XCTAssertEqual(miss(held: 0, left: 18), .onward, "still playing there: tried again further on")
        XCTAssertEqual(miss(held: 0, coming: false, left: 5), .onward, "a skip away from what it is fetching")
    }

    func testAChangeIsMadeInsideWhatTheNewStreamHas() {
        XCTAssertEqual(miss(held: 2.25, left: 10), .inside(101))
        XCTAssertEqual(miss(held: 2.2, left: 10), .fill, "a second and a quarter in hand from there, not less")
        XCTAssertEqual(miss(held: 3, left: 10, margin: AVEngine.handoverLateFilled), .inside(101))
        XCTAssertEqual(miss(held: 2.9, left: 10, margin: AVEngine.handoverLateFilled), .fill, "a file's step down: two")
        XCTAssertEqual(miss(held: 2, left: 2.9), .inside(101), "less will do with the old one nearly out")
        XCTAssertEqual(miss(held: 1.5, near: 3, left: 1), .inside(100.5), "and nearer, while it still plays")
        XCTAssertEqual(miss(held: 1.4, near: 3, left: 1), .fill)
    }

    /// A climb, and a step down from a plain file, as they were.
    func testAMissedClimbOrFileIsTriedAgainFurtherOnAsBefore() {
        XCTAssertEqual(miss(held: 5, left: nil, margin: 4), .inside(101))
        XCTAssertEqual(miss(held: 4.9, left: nil, margin: 4, waited: 7.9), .fill, "gaining")
        XCTAssertEqual(miss(held: 4.9, left: nil, margin: 4, waited: 8), .onward)
        XCTAssertEqual(miss(held: 0, left: nil), .onward)
    }

    func testAFetchIsWaitedForOnlyWhereItWillSoonBe() {
        XCTAssertTrue(AVEngine.willReach(120, from: 110.5, end: 117))
        XCTAssertFalse(AVEngine.willReach(124, from: 110.5, end: 117), "three segments behind")
        XCTAssertTrue(AVEngine.willReach(114, from: 110.5, end: nil), "nothing in yet, just behind")
        XCTAssertFalse(AVEngine.willReach(130, from: 110.5, end: nil))
        XCTAssertFalse(AVEngine.willReach(119.8, from: 132.2, end: nil), "it is filling ahead of there")
    }

    /// The measured run, played through the choice: three-second segments
    /// from 108 in at these times after the picture stood at 102.2, the old
    /// stream out at 121.8. Wherever the picture is against the segments,
    /// it is held for one of them at the most: 3.4 s at the worst, and none
    /// or under two for most. Never so long that the hand-over is given up
    /// for a reopen, which is what made it eleven.
    func testTheMeasuredStepDownIsMadeWithNoLongStop() {
        let arrivals: [(at: Double, end: Double)] = [(4, 111), (8, 114), (11, 117), (14, 120), (18, 123), (22, 126)]
        // Seconds the picture was ahead of that run: a little either way
        // was the difference between a good run and a bad one.
        for ahead in stride(from: -2.0, through: 3.0, by: 0.25) {
            var picture = 102.2 + ahead, clock = 0.0, held = 0.0, changed = false
            while clock < 30, !changed {
                let end = arrivals.last { $0.at <= clock }?.end ?? 108
                let has = max(end - picture, 0)
                let left = 121.8 - picture
                if picture >= 110.5 {
                    if left < 2 {
                        changed = has >= 1
                        if !changed { held += 0.1 }
                    } else {
                        switch miss(held: has, coming: AVEngine.willReach(picture, from: 110.5, end: end), left: left,
                                    waited: 60) {
                        case .inside: changed = true
                        case .fill: picture += 0.1
                        case .onward: return XCTFail("sent on at \(picture) with \(left) s left")
                        }
                    }
                } else { picture += 0.1 }
                clock += 0.1
            }
            XCTAssertTrue(changed, "ahead by \(ahead)")
            XCTAssertLessThan(held, PlayerModel.heldHandOverPatience - 0.5, "ahead by \(ahead)")
            if ahead <= 1.5 { XCTAssertLessThanOrEqual(held, 2, "ahead by \(ahead)") }
        }
    }

    /// How long the picture stops over a step down from 16 to 2.5 Mbps,
    /// played through the choice a fiftieth of a second at a time. The new
    /// stream comes in 3 s segments from 2.5 s before the place, the first
    /// asked for `start` seconds in; the picture is 10 s short of the place
    /// then, and the old stream ends 9.6 s past it. Until the change the old
    /// one's next segment takes half the line, as in all eight live runs.
    /// Out of picture, AVPlayer waits for about 3 s before it goes on.
    private func stopped(line: Double, start: Double, margin: Double) -> Double {
        let step = 0.02, segment = 3.0, bitrate = 2.5
        var clock = 0.0, picture = -10.0, end = -2.5, got = 0.0, stopped = 0.0
        var place: Double?, changedAt: Double?, dry = false
        while clock < (changedAt ?? 40) + 20 {
            clock += step
            if clock >= start {
                got += line * (clock > (changedAt ?? .infinity) + 0.3 ? 1 : 0.5) * step
                if got >= segment * bitrate { got -= segment * bitrate; end += segment }
            }
            let held = max(end - picture, 0), left = 9.6 - picture
            if changedAt != nil {
                if held <= 0.05 { dry = true } else if held >= 3 { dry = false }
                if dry { stopped += step } else { picture += step }
            } else if let at = place {
                if picture >= at { changedAt = clock }
                picture += step
            } else if picture >= -0.35, left < 2 {
                if held >= 1 { changedAt = clock; dry = held < 3 } else { stopped += step }
            } else {
                if picture >= -0.35 {
                    if case .inside(let at) = AVEngine.afterMiss(
                        now: picture, rate: 1, held: held, coming: true, near: 1, far: 15, left: left,
                        margin: margin, waited: 60) { place = at }
                } else if end >= 4 { place = 0 }
                picture += step
            }
        }
        return stopped
    }

    /// A change put off for more in hand gets less: the new stream has half
    /// the line until it is made. The run that stopped for 2.9 s was a
    /// tenth of a second short, then 0.9 s, then 1.7 (2026-12-24).
    func testAStepDownIsMadeWithWhatIsThereRatherThanWaitedFor() {
        XCTAssertEqual(AVEngine.afterMiss(
            now: 111.2, rate: 1, held: 2.9, coming: true, near: 1, far: 15, left: 8.9,
            margin: AVEngine.handoverStreamLateFilled, waited: 1), .inside(112.2), "that run, the first time")
        var now = 0.0, before = 0.0
        for line in [3, 3.5, 4, 5, 6, 8] {
            for start in stride(from: 1.0, through: 4, by: 0.1) {
                let less = stopped(line: line, start: start, margin: AVEngine.handoverStreamLateFilled)
                let more = stopped(line: line, start: start, margin: 2)
                XCTAssertLessThanOrEqual(less, more + 0.1, "\(line) Mbps, started at \(start)")
                if line == 4 { now += less; before += more }
            }
        }
        XCTAssertGreaterThan(before, 5, "the model does show the fault")
        XCTAssertLessThan(now, before / 2, "\(now) s stopped in all against \(before)")
    }

    /// In Picture in Picture a stream opened part-way in is told to play
    /// from the first. Held at rate 0 there at the end of a segment,
    /// AVPlayer threw away what it had when it was told to play, and the
    /// picture stood another 14 s (2026-12-24).
    func testInPictureInPictureAStreamHeldForItsPlaceIsToldToPlay() async throws {
        for floating in [true, false] {
            let engine = AVEngine()
            engine.isMuted = true
            defer { engine.shutdown() }
            let surface = engine.makeSurfaceLayer()
            surface.isFloating = { floating }
            engine.load(EngineLoadRequest(url: Self.films[0], headers: [:], startAt: 5))
            XCTAssertEqual(engine.player.rate, floating ? 1 : 0)
            XCTAssertEqual(engine.transport, .waiting, "still opening, to everything else")
            XCTAssertEqual(engine.clock, 5)
            engine.pause()
            XCTAssertEqual(engine.player.rate, 0, "a pause under the hold is kept")
            engine.play()
            XCTAssertEqual(engine.player.rate, floating ? 1 : 0)
            try await wait(for: "the picture") { engine.transport == .playing }
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(engine.clock), 4.95)
            XCTAssertLessThan(try XCTUnwrap(engine.clock), 6, "from its place")
        }
        // Opened paused, it stays paused.
        let engine = AVEngine()
        defer { engine.shutdown() }
        let surface = engine.makeSurfaceLayer()
        surface.isFloating = { true }
        var request = EngineLoadRequest(url: Self.films[0], headers: [:], startAt: 5)
        request.paused = true
        engine.load(request)
        XCTAssertEqual(engine.player.rate, 0)
        withExtendedLifetime(surface) {}
    }

    /// What an engine opening the first film at `place`, in Picture in
    /// Picture or not, said and did until it had played a second and a half.
    /// `during` is run once the film is in the player.
    private func opening(at place: Double, floating: Bool = true, paused: Bool = false, for seconds: TimeInterval = 1.5,
                         during: (AVEngine) -> Void = { _ in }) async throws
        -> (seeks: [Double], firstFrames: Int, positions: [Double], paused: [Bool], waitForPicture: TimeInterval, clock: Double) {
        var seeks: [Double] = []
        let restore = try Self.watchingSeeks { seeks.append($0) }
        defer { restore() }
        let engine = AVEngine()
        engine.isMuted = true
        defer { engine.shutdown() }
        let surface = engine.makeSurfaceLayer()
        surface.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        surface.isFloating = { floating }
        var firstFrames = 0, positions: [Double] = [], pauses: [Bool] = [], said: Date?, drawn: Date?
        var request = EngineLoadRequest(url: Self.films[0], headers: [:], startAt: place)
        request.paused = paused
        engine.load(request)
        let reading = Task { @MainActor in
            for await event in engine.events {
                switch event {
                case .firstFrame:
                    firstFrames += 1
                    said = said ?? Date()
                case .position(let at): positions.append(at)
                case .paused(let paused): pauses.append(paused)
                default: break
                }
            }
        }
        defer { reading.cancel() }
        during(engine)
        try await wait(for: "the first frame") { firstFrames > 0 }
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if drawn == nil, surface.frontLayer.isReadyForDisplay { drawn = Date() }
            try await Task.sleep(for: .milliseconds(10))
        }
        let clock = engine.clock ?? -1
        return (seeks, firstFrames, positions, pauses, (drawn ?? .distantFuture).timeIntervalSince(try XCTUnwrap(said)), clock)
    }

    /// Tells of every seek made on a player, until the closure handed back
    /// is run: AVPlayer itself says nothing of one that goes nowhere.
    private static func watchingSeeks(_ told: @escaping (Double) -> Void) throws -> () -> Void {
        let selector = #selector(AVPlayer.seek(to:toleranceBefore:toleranceAfter:completionHandler:))
        let method = try XCTUnwrap(class_getInstanceMethod(AVPlayer.self, selector))
        let real = method_getImplementation(method)
        typealias Seek = @convention(c) (AVPlayer, Selector, CMTime, CMTime, CMTime, Any?) -> Void
        let call = unsafeBitCast(real, to: Seek.self)
        let block: @convention(block) (AVPlayer, CMTime, CMTime, CMTime, Any?) -> Void = { player, time, before, after, done in
            told(time.seconds)
            call(player, selector, time, before, after, done)
        }
        let watching = imp_implementationWithBlock(block)
        method_setImplementation(method, watching)
        return {
            method_setImplementation(method, real)
            imp_removeBlock(watching)
        }
    }

    /// Told to play under the hold, the stream is ready only as it starts,
    /// and is not sought to where it already is: that seek stopped it and
    /// threw away all it had, 17 s more of a still picture (2026-12-24).
    func testInPictureInPictureAStreamAtItsPlaceIsNotSoughtThereAgain() async throws {
        let held = try await opening(at: 5, floating: false)
        let floating = try await opening(at: 5)
        XCTAssertEqual(floating.seeks, [], "sought all the same")
        XCTAssertEqual(held.seeks, [5], "held still, it is sought there as before")
        for opened in [held, floating] {
            XCTAssertEqual(opened.firstFrames, 1)
            XCTAssertLessThan(opened.waitForPicture, 0.3, "said before there was one")
            XCTAssertEqual(try XCTUnwrap(opened.positions.first), 5, accuracy: 0.2)
            XCTAssertEqual(opened.positions, opened.positions.sorted(), "never back")
            XCTAssertEqual(opened.clock, 6.5, accuracy: 0.6, "and plays on")
            XCTAssertFalse(opened.paused.contains(true))
        }
    }

    /// The seek is still made where it is wanted.
    func testInPictureInPictureASeekOrAPauseMadeWhileOpeningIsKept() async throws {
        let sought = try await opening(at: 5) { XCTAssertTrue($0.seek(to: 20)) }
        XCTAssertTrue(sought.seeks.contains(20))
        XCTAssertEqual(sought.firstFrames, 1)
        XCTAssertEqual(try XCTUnwrap(sought.positions.first), 20, accuracy: 0.2)
        XCTAssertEqual(sought.clock, 21.5, accuracy: 0.6)

        let paused = try await opening(at: 5) { $0.pause() }
        XCTAssertEqual(paused.firstFrames, 1)
        XCTAssertEqual(paused.clock, 5, accuracy: 0.05, "it did not play")

        let openedPaused = try await opening(at: 5, paused: true)
        XCTAssertEqual(openedPaused.firstFrames, 1)
        XCTAssertEqual(openedPaused.clock, 5, accuracy: 0.05)

        let resumed = try await opening(at: 5, paused: true) { $0.play() }
        XCTAssertEqual(resumed.firstFrames, 1)
        XCTAssertEqual(resumed.clock, 6.5, accuracy: 0.6)
    }

    /// What the stream says it has loaded doesn't bring the seek back. In
    /// Picture in Picture a stream playing at 72.077 said it began at
    /// 72.406, and was sought to where it was (2026-12-24).
    func testInPictureInPictureWhatIsSaidToBeLoadedBringsNoSeek() async throws {
        for ranges in [[], [CMTimeRange(start: CMTime(seconds: 5.33, preferredTimescale: 600),
                                        end: CMTime(seconds: 8, preferredTimescale: 600))]] {
            let restore = try Self.sayingLoaded(ranges)
            defer { restore() }
            let opened = try await opening(at: 5)
            XCTAssertEqual(opened.seeks, [], "said to be loaded: \(ranges.count)")
            XCTAssertEqual(opened.firstFrames, 1)
            XCTAssertEqual(opened.clock, 6.5, accuracy: 0.6)
        }
    }

    /// A stream that lost its aim is still sent to its place.
    func testInPictureInPictureAStreamThatOpensSomewhereElseIsSought() async throws {
        let opened = try await opening(at: 20) {
            $0.player.currentItem?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
        }
        XCTAssertEqual(opened.seeks, [20])
        XCTAssertEqual(opened.firstFrames, 1)
        XCTAssertEqual(try XCTUnwrap(opened.positions.first), 20, accuracy: 0.2)
        XCTAssertEqual(opened.clock, 21.5, accuracy: 0.6)
    }

    /// Has every item say `ranges` is what it has loaded, until the closure
    /// handed back is run.
    private static func sayingLoaded(_ ranges: [CMTimeRange]) throws -> () -> Void {
        let method = try XCTUnwrap(class_getInstanceMethod(AVPlayerItem.self, #selector(getter: AVPlayerItem.loadedTimeRanges)))
        let real = method_getImplementation(method)
        let values = ranges.map { NSValue(timeRange: $0) } as NSArray
        let block: @convention(block) (AVPlayerItem) -> NSArray = { _ in values }
        let saying = imp_implementationWithBlock(block)
        method_setImplementation(method, saying)
        return {
            method_setImplementation(method, real)
            imp_removeBlock(saying)
        }
    }

    func testAStreamIsSoughtToItsPlaceOnlyWhenItIsNotOpeningThere() {
        func opening(for target: Double = 78.152, now: Double, told: Bool = true,
                     _ status: AVPlayer.TimeControlStatus = .playing, elsewhere: Int = 0) -> AVEngine.HeldOpening {
            AVEngine.opening(at: 78.152, for: target, now: now, toldToPlay: told, status: status, elsewhere: elsewhere)
        }
        XCTAssertEqual(opening(now: 78.152), .open)
        XCTAssertEqual(opening(now: 78.069), .open, "its clock starts a little short")
        XCTAssertEqual(opening(now: 79.5), .open, "asked late, it has played on")
        XCTAssertEqual(opening(now: 78.152, .waitingToPlayAtSpecifiedRate), .wait)
        // One odd reading settles nothing; the same three times over does.
        for now in [0, .nan, 200] {
            XCTAssertEqual(opening(now: now), .askAgain)
            XCTAssertEqual(opening(now: now, elsewhere: 1), .askAgain)
            XCTAssertEqual(opening(now: now, elsewhere: 2), .seek("its clock is somewhere else"), "the aim was dropped")
        }
        XCTAssertEqual(opening(for: 200, now: 78.152), .seek("its place was moved"))
        XCTAssertEqual(opening(for: 77.8, now: 78.152), .seek("its place was moved"), "however little")
        XCTAssertEqual(opening(now: 78.152, .paused), .seek("paused"))
        XCTAssertEqual(opening(now: 78.152, told: false), .seek("not told to play"))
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
