//  One resolution, held, while SharePlay or SyncPlay is on or the picture is
//  on an AirPlay television (2026-12-24; `PlayerModel+Sharing`). Auto still
//  picks what a title opens at; from there nothing of Auto's moves it. The
//  sharing is staged (`SharingTestHook`): the real SharePlay and AirPlay are
//  in MANUAL.md, and a real SyncPlay group in the platforms' UI tests. No stream is ever answered here: what was
//  asked of the server is the test.

import AVFoundation
import XCTest
@testable import Aquarium

@MainActor
final class SharingQualityTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private var prefs: Preferences { .shared }
    private var saved: (adaptive: Bool, bitrate: Int?, speedCheck: Bool, power: Bool)!

    override func setUp() async throws {
        ClientStub.install()
        await lastPlayerScreenGone()
        saved = (prefs.adaptiveQuality, prefs.defaultBitrate, prefs.speedCheck, prefs.powerAwareQuality)
        prefs.adaptiveQuality = true
        prefs.defaultBitrate = nil
        prefs.speedCheck = false
        prefs.powerAwareQuality = true
        // Whatever this machine is running at, it is cool here.
        PowerDebugHook.thermal = .nominal
        PowerDebugHook.lowPower = false
        await player.changeChain?.value
        player.changeChain = nil
        reset()
    }

    override func tearDown() async throws {
        await player.changeChain?.value
        await player.stop(reason: "test").value
        reset()
        PowerDebugHook.thermal = nil
        PowerDebugHook.lowPower = nil
        prefs.adaptiveQuality = saved.adaptive
        prefs.defaultBitrate = saved.bitrate
        prefs.speedCheck = saved.speedCheck
        prefs.powerAwareQuality = saved.power
        ClientStub.remove()
    }

    private func reset() {
        SharingTestHook.staged = nil
        player.sharingEnd?.cancel()
        player.sharingEnd = nil
        player.sharedAs = nil
        if let group = player.group { player.leaveGroup(group) }
        player.sharingPickDue = false
        player.sharingPickMade = nil
        player.rungPickedWhileShared = false
        player.pictureIsExternal = false
        player.pictureIsOnAirPlay = false
        player.endStall()
        player.clearBitrateNotice()
        player.qualityPinned = false
        player.speedMemory = nil
        player.throughput.reset()
        player.adaptive.reset()
        player.errorMessage = nil
        player.isActive = false
        player.isOpening = false
        player.isBuffering = false
        player.isPaused = false
        player.isLocal = false
        player.isLive = false
        player.awaitingLoad = false
        player.resolvingGeneration = nil
        player.pendingTrackChoice = nil
        player.tracksApplied = true
        player.item = nil
        player.options = StreamOptions()
        player.currentBitrate = nil
        PlayerModel.learntSources = nil
    }

    /// See `AutoStallTests.lastPlayerScreenGone`.
    private func lastPlayerScreenGone() async {
        player.isActive = false
        #if canImport(UIKit)
        let deadline = Date().addingTimeInterval(4)
        var clear = 0
        while clear < 3, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            let shown = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).contains { $0.rootViewController?.presentedViewController != nil }
            clear = shown ? 0 : clear + 1
        }
        #endif
    }

    private func source(_ id: String, bitrate: Int = 40_000_000, width: Int = 1920, height: Int = 1080) -> MediaSource {
        var source = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: "h264")])
        source.Id = id
        source.Bitrate = bitrate
        source.MediaStreams?[0].Width = width
        source.MediaStreams?[0].Height = height
        return source
    }

    private func film(_ id: String, bitrate: Int = 40_000_000) -> BaseItem {
        var item = BaseItem()
        item.Id = id
        item.type = "Movie"
        item.MediaSources = [source(id, bitrate: bitrate)]
        StubURLProtocol.stub("/Items/\(id)/PlaybackInfo", .init(error: .notConnectedToInternet))
        return item
    }

    /// `id` playing at `bitrate`, which Auto settled on.
    private func playing(_ id: String, at bitrate: Int?) {
        player.item = film(id)
        player.options = StreamOptions(maxBitrate: bitrate, bitrateIsChosen: bitrate != nil)
        player.currentBitrate = bitrate
        player.isActive = true
    }

    private func lineIs(_ bitsPerSecond: Double) throws {
        player.speedMemory = SpeedMemory(item: try XCTUnwrap(player.item), bitsPerSecond: bitsPerSecond,
                                         interface: player.client.lastInterface)
    }

    private func asked(_ id: String) -> [Int] {
        StubURLProtocol.requests.filter { $0.url?.path.hasSuffix("/Items/\(id)/PlaybackInfo") == true }
            .compactMap { StubURLProtocol.jsonBody(of: $0)?["MaxStreamingBitrate"] as? Int }
    }

    private func waitForAsk(_ count: Int = 1, for id: String, within seconds: Double = 45) async {
        let deadline = Date().addingTimeInterval(seconds)
        while asked(id).count < count, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Long enough for the pick to have been made, or not.
    private func pickSettled() async {
        try? await Task.sleep(for: .seconds(PlayerModel.sharingPickDelay + 1))
        await player.changeChain?.value
    }

    private func sharingOver() async {
        let deadline = Date().addingTimeInterval(PlayerModel.sharingSettle + 30)
        while player.sharedAs != nil, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(player.sharedAs, "the sharing never ended")
    }

    // MARK: What holds

    func testSharePlaySyncPlayAndAirPlayHoldAutoAndSayWhy() {
        playing("hold-film", at: 10_000_000)
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertEqual(player.qualitySelection, .auto)
        XCTAssertNil(player.autoHeldReason)
        for (sharing, reason) in [(Sharing.sharePlay, "Not during SharePlay"), (.syncPlay, "Not during SyncPlay"),
                                  (.airPlay, "Not during AirPlay")] {
            SharingTestHook.stage(sharing)
            XCTAssertFalse(player.adaptsQuality)
            XCTAssertTrue(player.autoChoosesOpening, "Auto still picks what a title opens at")
            XCTAssertEqual(player.qualitySelection, .stream(10_000_000), "the rung is what is ticked")
            XCTAssertEqual(player.autoHeldReason, reason)
        }
    }

    /// AVPlayer says the picture is on the television; nothing is staged.
    func testThePictureGoingToATelevisionHoldsAuto() {
        playing("tv-film", at: 10_000_000)
        player.appleEngine.onExternalPlayback?(true)
        XCTAssertEqual(player.sharedAs, .airPlay)
        XCTAssertFalse(player.adaptsQuality)
    }

    /// A HomePod is an AirPlay route with the picture still on the device.
    func testAHomePodRouteDoesNotHoldAuto() {
        playing("homepod-film", at: 10_000_000)
        player.pictureIsOnAirPlay = true
        player.sharingChanged()
        XCTAssertNil(player.sharedAs)
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertEqual(player.qualitySelection, .auto)
    }

    func testAFixedQualityAPinADownloadAndLiveTVAreNotHeld() {
        playing("other-film", at: 10_000_000)
        SharingTestHook.stage(.airPlay)
        prefs.adaptiveQuality = false
        XCTAssertFalse(player.qualityIsHeld)
        XCTAssertNil(player.autoHeldReason)
        XCTAssertEqual(player.qualitySelection, .stream(10_000_000))
        prefs.adaptiveQuality = true
        player.qualityPinned = true
        XCTAssertFalse(player.qualityIsHeld)
        XCTAssertNil(player.autoHeldReason)
        player.qualityPinned = false
        player.isLive = true
        XCTAssertFalse(player.qualityIsHeld)
        player.isLive = false
        player.isLocal = true
        XCTAssertFalse(player.qualityIsHeld)
        XCTAssertEqual(player.qualitySelection, .auto, "a download plays on as Auto's choice")
        player.isLocal = false
        XCTAssertTrue(player.qualityIsHeld)
    }

    /// Somebody on a fixed rung sharing: a pick is still their setting.
    func testAFixedQualityPickedWhileSharingIsStillTheSetting() async {
        prefs.adaptiveQuality = false
        prefs.defaultBitrate = 10_000_000
        playing("fixed-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        await player.applyQualityChoice(.stream(5_000_000))
        XCTAssertEqual(prefs.defaultBitrate, 5_000_000)
        XCTAssertFalse(prefs.adaptiveQuality)
        XCTAssertEqual(asked("fixed-film"), [5_000_000])
    }

    // MARK: Nothing moves

    /// Every move Auto decides goes through here.
    func testAMoveAutoWantsIsNotMadeWhileHeldAndIsWithoutIt() async {
        playing("want-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        XCTAssertTrue(player.adaptive.notePower(thermal: .critical, lowPower: false, currentBitrate: 10_000_000))
        player.maybeAdapt()
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(player.changesWaiting, 0)
        XCTAssertEqual(asked("want-film"), [])
        // The same with nothing shared, so the above says something.
        player.sharedAs = nil
        player.maybeAdapt()
        await waitForAsk(for: "want-film")
        XCTAssertEqual(asked("want-film"), [5_000_000])
    }

    func testAStallIsNotCountedWhileHeld() {
        playing("stall-film", at: 10_000_000)
        SharingTestHook.stage(.airPlay)
        player.noteBuffering(true)
        XCTAssertFalse(player.stallCounted)
        XCTAssertEqual(player.stallNotCountedReason, "Auto is held: Not during AirPlay")
        player.noteBuffering(false)
        player.sharedAs = nil
        player.noteBuffering(true)
        XCTAssertTrue(player.stallCounted, "and is with nothing shared")
    }

    func testAHotDeviceMovesNothingWhileHeld() async {
        playing("hot-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        PowerDebugHook.thermal = .critical
        player.powerStateChanged()
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(asked("hot-film"), [])
        XCTAssertEqual(player.currentBitrate, 10_000_000)
    }

    func testNoSpeedCheckIsMadeForAMoveWhileHeld() {
        prefs.speedCheck = true
        playing("check-film", at: 5_000_000)
        SharingTestHook.stage(.sharePlay)
        player.maybeCheckSpeed()
        XCTAssertFalse(player.speedCheckRunning)
        player.isPaused = true
        XCTAssertFalse(player.canCheckWhilePaused)
        player.isPaused = false
        player.buffered = player.position + 60
        player.networkChanged()
        XCTAssertFalse(player.speedCheckRunning, "a new network is not timed for a step down")
        XCTAssertNil(player.speedMemory, "what the old one carried is still forgotten")
        player.buffered = 0
    }

    func testTheOpeningOfAHeldTitleIsNotWatchedForAStepDown() {
        playing("watch-film", at: 10_000_000)
        SharingTestHook.stage(.airPlay)
        player.watchProgress()
        XCTAssertNil(player.progressWatch)
        player.sharedAs = nil
        player.watchProgress()
        XCTAssertNotNil(player.progressWatch)
    }

    /// Asked for just before sharing began, its turn comes after.
    func testAMoveAlreadyInTheQueueIsDropped() async {
        playing("queue-film", at: 10_000_000)
        var release: CheckedContinuation<Void, Never>?
        player.enqueueChange("something before it") { _ in await withCheckedContinuation { release = $0 } }
        while release == nil { try? await Task.sleep(for: .milliseconds(20)) }
        let notice = PlayerModel.BitrateNotice(isUp: false, headline: "720p", detail: "Network slowed")
        let move = Task {
            await player.changeQuality(to: 5_000_000, meta: StartMeta(inherited: true, quiet: true, notice: notice),
                                       givesWay: true)
        }
        while player.changesWaiting == 0 { try? await Task.sleep(for: .milliseconds(20)) }
        SharingTestHook.stage(.sharePlay)
        release?.resume()
        await move.value
        XCTAssertEqual(asked("queue-film"), [])
        XCTAssertEqual(player.currentBitrate, 10_000_000)
        XCTAssertFalse(player.openingAfterAutoDrop)
    }

    #if !os(tvOS)
    /// The server has just answered for a move of Auto's as sharing begins:
    /// the stream is not taken, and the picture plays on.
    func testAMoveOnItsWayAsSharingBeginsLeavesThePicturePlaying() async throws {
        let url = try await Self.makeFilm()
        defer { try? FileManager.default.removeItem(at: url) }
        playing("onway-film", at: 10_000_000)
        StubURLProtocol.stub("/Items/onway-film/PlaybackInfo", json: """
        {"MediaSources":[{"Id":"onway-film","Container":"mkv","SupportsDirectPlay":false,"SupportsTranscoding":true,
        "TranscodingUrl":"/videos/onway/master.m3u8?MediaSourceId=onway-film",
        "MediaStreams":[{"Index":0,"Type":"Video","Codec":"h264"}]}],"PlaySessionId":"onway"}
        """)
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
        SharingTestHook.stage(.sharePlay)
        player.sharingPickDue = false
        let notice = PlayerModel.BitrateNotice(isUp: false, headline: "2.5 Mbps", detail: "Connection slowed")
        await player.play(item: try XCTUnwrap(player.item), options: StreamOptions(maxBitrate: 2_500_000, startSeconds: engine.clock),
                          meta: StartMeta(inherited: true, quiet: true, notice: notice))
        XCTAssertEqual(asked("onway-film"), [2_500_000], "it was asked for")
        XCTAssertEqual(player.currentBitrate, 10_000_000)
        XCTAssertEqual(player.options.maxBitrate, 10_000_000)
        XCTAssertEqual(player.qualitySelection, .stream(10_000_000))
        XCTAssertNil(player.bitrateNotice)
        XCTAssertNil(player.errorMessage)
        let at = try XCTUnwrap(engine.clock)
        try await Task.sleep(for: .seconds(1))
        XCTAssertGreaterThan(engine.clock ?? 0, at + 0.5, "the picture plays on")
    }

    /// An engine playing a film of its own, for the title said to be on.
    private func playForReal(_ url: URL) async throws -> any PlaybackEngine {
        let engine = try XCTUnwrap(player.makeEngine(.apple))
        engine.isMuted = true
        engine.load(EngineLoadRequest(url: url, headers: [:], startAt: 5))
        let deadline = Date().addingTimeInterval(15)
        while engine.transport != .playing || (engine.clock ?? 0) < 5.5 || player.duration < 100 || player.isBuffering {
            if Date() > deadline { throw XCTSkip("the film did not play on this machine") }
            try await Task.sleep(for: .milliseconds(20))
        }
        player.isOpening = false
        player.isPaused = false
        return engine
    }

    /// A SyncPlay group joined mid-title: the change waits for the group to
    /// be playing, and one that can't be lined up leaves the picture, the
    /// rung and the others alone.
    func testThePickInAGroupWaitsForItToPlayAndSendsItNothing() async throws {
        let url = try await Self.makeFilm()
        defer { try? FileManager.default.removeItem(at: url) }
        playing("group-film", at: 10_000_000)
        StubURLProtocol.stub("/Items/group-film/PlaybackInfo", json: """
        {"MediaSources":[{"Id":"group-film","Container":"mkv","SupportsDirectPlay":false,"SupportsTranscoding":true,
        "TranscodingUrl":"/videos/group/master.m3u8?MediaSourceId=group-film",
        "MediaStreams":[{"Index":0,"Type":"Video","Codec":"h264"}]}],"PlaySessionId":"group"}
        """)
        let engine = try await playForReal(url)
        defer { engine.isMuted = false }
        try lineIs(8_000_000)
        let group = QuietGroup()
        player.joinGroup(group)
        player.groupOrder = GroupOrder(position: 5, playing: false)
        SharingTestHook.stage(.syncPlay)
        try? await Task.sleep(for: .seconds(PlayerModel.sharingPickDelay + 1.5))
        XCTAssertEqual(asked("group-film"), [], "asked for before the group played")
        XCTAssertTrue(player.sharingPickDue)

        player.groupOrder = GroupOrder(position: nil, playing: true)
        await waitForAsk(for: "group-film", within: 15)
        XCTAssertEqual(asked("group-film"), [5_000_000])
        await player.changeChain?.value
        XCTAssertEqual(player.currentBitrate, 10_000_000, "it never lined up, so the rung is kept")
        XCTAssertNil(player.errorMessage)
        XCTAssertFalse(player.sharingPickDue)
        let at = try XCTUnwrap(engine.clock)
        try await Task.sleep(for: .seconds(1))
        XCTAssertGreaterThan(engine.clock ?? 0, at + 0.5, "the picture plays on")
        XCTAssertEqual(group.asked, [], "nothing the viewer didn't do is asked of the group")
    }

    /// Joined with the stream already out of data: nothing is playing here
    /// to change behind, so the smaller stream is opened at once. The group
    /// is asked for nothing. A bigger one is not opened that way.
    func testAStreamThatHasRunDryInAGroupIsChangedAtOnce() async throws {
        playing("dry-film", at: 10_000_000)
        try lineIs(4_000_000)
        let group = QuietGroup()
        player.joinGroup(group)
        player.groupOrder = GroupOrder(position: 5, playing: true)
        player.isBuffering = true
        SharingTestHook.stage(.syncPlay)
        XCTAssertFalse(player.canPickNow, "a moment's wait is not running dry")
        await waitForAsk(for: "dry-film", within: 12)
        XCTAssertEqual(asked("dry-film").count, 1)
        XCTAssertLessThan(try XCTUnwrap(asked("dry-film").first), 10_000_000)
        XCTAssertEqual(group.asked.filter { $0 != "stalled" }, [])
    }

    /// Two minutes of plain frames.
    private static func makeFilm() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sharing-\(UUID().uuidString).mp4")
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

    /// A stream that fails over and over is asked for at the rung it has.
    func testAStreamThatFailsAgainWhileHeldStaysAtItsRung() async {
        SharingTestHook.stage(.airPlay)
        await player.play(item: film("fail-shared"), options: StreamOptions(maxBitrate: 10_000_000))
        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        await waitForAsk(2, for: "fail-shared")
        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        await waitForAsk(3, for: "fail-shared")
        XCTAssertEqual(asked("fail-shared"), [10_000_000, 10_000_000, 10_000_000])
    }

    /// Sharing began in the seconds a recovery waits before asking again.
    func testARecoverySteppingDownAsSharingBeginsKeepsItsRung() async {
        await player.play(item: film("fail-late"), options: StreamOptions(maxBitrate: 10_000_000))
        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        await waitForAsk(2, for: "fail-late")
        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        SharingTestHook.stage(.sharePlay)
        await waitForAsk(3, for: "fail-late")
        XCTAssertEqual(asked("fail-late"), [10_000_000, 10_000_000, 10_000_000])
    }

    /// A reopen for something else (a track, a recovery) while the device is
    /// hot: the cap a title opens under is not a move.
    func testAReopenWhileHeldKeepsItsRungOnAHotDevice() async throws {
        playing("reopen-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        PowerDebugHook.thermal = .critical
        await player.play(item: try XCTUnwrap(player.item), options: player.options,
                          meta: StartMeta(inherited: true, quiet: true, forTracks: true))
        XCTAssertEqual(asked("reopen-film"), [10_000_000])
    }

    // MARK: What a title opens at

    /// Auto's own opening, and the file's own picture copied under it.
    func testATitleOpenedWhileSharingOpensAtAutosTopAndKeepsItsCopyCeiling() async throws {
        SharingTestHook.stage(.sharePlay)
        await player.play(item: film("open-film"))
        XCTAssertEqual(player.currentBitrate, 16_000_000)
        XCTAssertEqual(asked("open-film"), [41_500_000])
        XCTAssertEqual(player.qualitySelection, .stream(16_000_000))
        XCTAssertFalse(player.sharingPickDue)
        // Reopened, it is still copied and not quietly re-encoded.
        player.errorMessage = nil
        await player.play(item: try XCTUnwrap(player.item), options: player.options,
                          meta: StartMeta(inherited: true, quiet: true))
        XCTAssertEqual(asked("open-film"), [41_500_000, 41_500_000])
    }

    func testAHotDeviceStillOpensATitleUnderItsCap() async {
        SharingTestHook.stage(.airPlay)
        PowerDebugHook.thermal = .critical
        await player.play(item: film("warm-film"))
        XCTAssertEqual(asked("warm-film"), [5_000_000])
    }

    func testAnOpeningIsNotJudgedWhileHeld() {
        XCTAssertFalse(PlayerModel.opensJudged(auto: false, live: false, justChecked: false, ownChoice: true,
                                               followsAnother: false, recovering: false))
        playing("judge-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        XCTAssertFalse(player.adaptsQuality, "which is what `opensJudged` is asked with")
    }

    func testTheNextTitleCarriesTheRungAndIsHeld() async {
        playing("first-film", at: 5_000_000)
        SharingTestHook.stage(.airPlay)
        await player.play(item: film("next-film"), options: player.options, meta: StartMeta(inherited: true, quiet: true))
        XCTAssertEqual(asked("next-film"), [5_000_000])
        XCTAssertEqual(player.qualitySelection, .stream(5_000_000))
    }

    // MARK: The pick as sharing begins

    private func pick(_ playing: Int?, line: Double?, dependable: Double? = nil, cap: Int? = nil,
                      file: Int = 40_000_000) -> Int? {
        PlayerModel.rungToShare(playing: playing, line: line, dependable: dependable, powerCap: cap,
                                source: source("pick", bitrate: file))
    }

    func testTheRungToShare() {
        XCTAssertNil(pick(10_000_000, line: nil), "nothing known, nothing changed")
        XCTAssertNil(pick(10_000_000, line: 16_000_000, dependable: 16_000_000), "the rung playing")
        XCTAssertEqual(pick(10_000_000, line: 8_000_000), 5_000_000)
        XCTAssertEqual(pick(16_000_000, line: 2_000_000), 2_500_000)
        XCTAssertNil(pick(5_000_000, line: 30_000_000), "not up on a line in trouble")
        XCTAssertNil(pick(5_000_000, line: 30_000_000, dependable: 7_500_000), "nor on its best moment")
        XCTAssertEqual(pick(5_000_000, line: 30_000_000, dependable: 30_000_000), 10_000_000,
                       "the top copies 41 Mbps, which 30 can't carry")
        XCTAssertEqual(pick(5_000_000, line: 30_000_000, dependable: 30_000_000, file: 8_000_000), 16_000_000)
        XCTAssertNil(pick(5_000_000, line: 80_000_000, dependable: 80_000_000, cap: 5_000_000), "nor past a hot device")
    }

    /// Never to the original, and never needlessly away from it.
    func testTheOriginalIsNeverPickedToShare() {
        XCTAssertEqual(pick(5_000_000, line: 900_000_000, dependable: 900_000_000), 16_000_000)
        XCTAssertNil(pick(nil, line: 900_000_000, dependable: 900_000_000), "playing, and carried")
        XCTAssertEqual(pick(nil, line: 20_000_000), 10_000_000)
    }

    func testSharingBegunMidTitleMakesOneChangeWhereTheLineSaysSo() async throws {
        playing("mid-film", at: 10_000_000)
        try lineIs(8_000_000)
        SharingTestHook.stage(.sharePlay)
        await waitForAsk(for: "mid-film")
        await player.changeChain?.value
        XCTAssertEqual(asked("mid-film"), [5_000_000])
        XCTAssertFalse(player.rungPickedWhileShared, "nobody's pick by hand")
        XCTAssertTrue(prefs.adaptiveQuality)
    }

    func testSharingBegunMidTitleKeepsTheRungThatFitsOrWithNothingKnown() async throws {
        playing("keep-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        await pickSettled()
        XCTAssertEqual(asked("keep-film"), [])
        reset()
        playing("keep-film", at: 10_000_000)
        try lineIs(16_000_000)
        SharingTestHook.stage(.airPlay)
        await pickSettled()
        XCTAssertEqual(asked("keep-film"), [])
        XCTAssertEqual(player.currentBitrate, 10_000_000)
    }

    /// The television lets go and takes up again as a title changes.
    func testAFlapIsOneSharingAndOnePick() async throws {
        playing("flap-film", at: 10_000_000)
        SharingTestHook.stage(.airPlay)
        await pickSettled()
        // Known only now, so a second pick would show.
        try lineIs(4_000_000)
        SharingTestHook.stage(nil)
        XCTAssertFalse(player.adaptsQuality, "held through the gap")
        try? await Task.sleep(for: .milliseconds(300))
        SharingTestHook.stage(.airPlay)
        await pickSettled()
        try? await Task.sleep(for: .seconds(PlayerModel.sharingSettle))
        XCTAssertEqual(player.sharedAs, .airPlay)
        XCTAssertEqual(asked("flap-film"), [])
    }

    /// SharePlay taken up from a SyncPlay group: one sharing, one pick, and
    /// no moment between in which Auto may move.
    func testSyncPlayLeftForSharePlayIsOneHoldAndOnePick() async throws {
        playing("switch-film", at: 10_000_000)
        SharingTestHook.stage(.syncPlay)
        await pickSettled()
        XCTAssertFalse(player.sharingPickDue)
        // Known only now, so a second pick would show.
        try lineIs(4_000_000)
        SharingTestHook.stage(.sharePlay)
        XCTAssertEqual(player.autoHeldReason, "Not during SharePlay")
        XCTAssertFalse(player.adaptsQuality)
        XCTAssertNil(player.pickOnReopenToShare(), "nor on the reopen SharePlay asks for")
        await pickSettled()
        XCTAssertEqual(asked("switch-film"), [])
        XCTAssertEqual(player.currentBitrate, 10_000_000)
    }

    /// A group joined from Settings with nothing playing: the title it opens
    /// is Auto's to choose, once, on the line as it is timed.
    func testAGroupJoinedWithNothingPlayingOpensAtAutosChoiceAndHoldsIt() async {
        SharingTestHook.stage(.syncPlay)
        XCTAssertEqual(player.sharedAs, .syncPlay)
        XCTAssertFalse(player.sharingPickDue)
        await player.play(item: film("joined-film"))
        XCTAssertEqual(asked("joined-film"), [41_500_000])
        XCTAssertEqual(player.qualitySelection, .stream(16_000_000))
        XCTAssertEqual(player.autoHeldReason, "Not during SyncPlay")
        await pickSettled()
        XCTAssertEqual(asked("joined-film").count, 1)
    }

    /// What a group is told "ready" by: not while the stream is being chosen.
    func testAStreamBeingChosenIsNotReadyForAGroup() {
        playing("ready-film", at: 10_000_000)
        XCTAssertFalse(player.isGettingAStream)
        player.isCheckingSpeed = true
        XCTAssertTrue(player.isGettingAStream)
        player.isCheckingSpeed = false
        player.awaitingLoad = true
        XCTAssertTrue(player.isGettingAStream)
        XCTAssertFalse(player.isSettledForGroup)
        player.awaitingLoad = false
        player.isOpening = true
        XCTAssertTrue(player.isGettingAStream)
        player.errorMessage = "failed"
        XCTAssertFalse(player.isGettingAStream, "one that failed is not coming")
    }

    /// Leaving the group gives the quality back to Auto.
    func testLeavingAGroupGivesTheQualityBackToAuto() async {
        playing("leave-film", at: 10_000_000)
        SharingTestHook.stage(.syncPlay)
        await pickSettled()
        SharingTestHook.stage(nil)
        await sharingOver()
        XCTAssertEqual(player.qualitySelection, .auto)
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertEqual(asked("leave-film"), [])
    }

    /// The pick was made on the reopen that leaves mpv for SharePlay.
    func testAPickMadeOnTheWayInIsNotMadeAgain() async throws {
        playing("ride-film", at: 10_000_000)
        try lineIs(8_000_000)
        XCTAssertEqual(player.pickOnReopenToShare(), 5_000_000)
        SharingTestHook.stage(.sharePlay)
        XCTAssertFalse(player.sharingPickDue)
        await pickSettled()
        XCTAssertEqual(asked("ride-film"), [])
    }

    // MARK: Picked by hand

    func testARungPickedWhileSharingLeavesTheSettingOnAuto() async throws {
        playing("hand-film", at: 10_000_000)
        try lineIs(8_000_000)
        SharingTestHook.stage(.sharePlay)
        await player.chooseQuality(.stream(2_500_000))
        XCTAssertTrue(prefs.adaptiveQuality)
        XCTAssertNil(prefs.defaultBitrate)
        XCTAssertFalse(player.qualityPinned)
        XCTAssertEqual(player.qualitySelection, .stream(2_500_000))
        await pickSettled()
        XCTAssertEqual(asked("hand-film"), [2_500_000], "and sharing's own pick is not made over it")
    }

    /// The top rung picked by hand is a cap, as any rung picked is.
    func testTheTopPickedByHandIsTheCapItSays() async {
        playing("cap-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        await player.chooseQuality(.stream(16_000_000))
        XCTAssertEqual(asked("cap-film"), [16_000_000])
    }

    /// The Auto row is greyed out; the debug link comes this way too.
    func testAutoCannotBePickedWhileHeld() async {
        playing("auto-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        player.adaptive.noteStall()
        await player.chooseQuality(.auto)
        XCTAssertFalse(player.adaptsQuality)
        XCTAssertEqual(player.qualitySelection, .stream(10_000_000))
        XCTAssertEqual(asked("auto-film"), [])
    }

    // MARK: Over

    func testAutoCarriesOnFromTheRungPlayingWhenSharingEnds() async {
        playing("over-film", at: 10_000_000)
        SharingTestHook.stage(.sharePlay)
        await player.chooseQuality(.stream(5_000_000))
        // The stubbed server never answers: as if it had.
        player.errorMessage = nil
        player.isOpening = false
        let before = asked("over-film").count
        SharingTestHook.stage(nil)
        await sharingOver()
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertEqual(player.qualitySelection, .auto)
        XCTAssertEqual(player.currentBitrate, 5_000_000)
        XCTAssertFalse(player.rungPickedWhileShared)
        XCTAssertNotNil(player.progressWatch, "Auto is watching again")
        XCTAssertEqual(asked("over-film").count, before, "with nothing reopened")
    }

    func testAPinnedQualityIsStillPinnedAfterwards() async {
        playing("pin-film", at: 5_000_000)
        player.qualityPinned = true
        SharingTestHook.stage(.airPlay)
        await pickSettled()
        SharingTestHook.stage(nil)
        await sharingOver()
        XCTAssertEqual(player.qualitySelection, .stream(5_000_000))
        XCTAssertFalse(player.adaptsQuality)
        XCTAssertEqual(asked("pin-film"), [])
    }
}

/// A group that writes down what it is asked.
@MainActor
private final class QuietGroup: GroupTransport {
    var asked: [String] = []
    var holdsNewStreams: Bool { true }
    func viewerPaused() { asked.append("pause") }
    func viewerResumed() { asked.append("play") }
    func viewerSeeked(to seconds: Double) { asked.append("seek") }
    func streamSettled() {}
    func streamStalled(_ stalled: Bool) { if stalled { asked.append("stalled") } }
}
