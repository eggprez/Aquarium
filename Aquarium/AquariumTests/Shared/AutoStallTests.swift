//  What the player does with a stall under Auto (2026-12-23): a stall whose
//  stream is replaced under it is over, a step down decided while another
//  move is being lined up overtakes it, and a stream that fails twice is
//  asked for a rung down. The policy's side is in `AdaptiveQualityTests`.
//
//  Found on an iPad whose Auto did not step down on a bad line: after the
//  first step down made for a stall, the next stall was never counted.

import XCTest
@testable import Aquarium

@MainActor
final class AutoStallTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private var prefs: Preferences { .shared }
    private var saved: (adaptive: Bool, bitrate: Int?, speedCheck: Bool)!

    override func setUp() async throws {
        ClientStub.install()
        await lastPlayerScreenGone()
        saved = (prefs.adaptiveQuality, prefs.defaultBitrate, prefs.speedCheck)
        prefs.adaptiveQuality = true
        prefs.defaultBitrate = nil
        prefs.speedCheck = false
        await player.changeChain?.value
        player.changeChain = nil
        player.qualityPinned = false
        player.speedMemory = nil
        player.errorMessage = nil
        player.isActive = false
        player.isOpening = false
        player.isPaused = false
        player.isLocal = false
        player.awaitingLoad = false
        player.resolvingGeneration = nil
        player.pendingTrackChoice = nil
        player.tracksApplied = true
        player.item = nil
        player.adaptive.reset()
        player.endStall()
        PlayerModel.learntSources = nil
    }

    override func tearDown() async throws {
        await player.changeChain?.value
        await player.stop(reason: "test").value
        player.endStall()
        player.isActive = false
        player.isOpening = false
        player.item = nil
        player.currentBitrate = nil
        player.qualityPinned = false
        player.speedMemory = nil
        player.adaptive.reset()
        PlayerModel.learntSources = nil
        prefs.adaptiveQuality = saved.adaptive
        prefs.defaultBitrate = saved.bitrate
        prefs.speedCheck = saved.speedCheck
        ClientStub.remove()
    }

    /// The app these tests run in shows its player whenever the model says a
    /// title is open, as these do. The one shown for the test before closes
    /// with an animation, and closing it ends whatever is open by then: this
    /// test's title, part of the way through (seen 2026-12-23).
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

    private func film(_ id: String) -> BaseItem {
        var item = BaseItem()
        item.Id = id
        item.type = "Movie"
        var source = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: "h264")])
        source.Bitrate = 40_000_000
        source.MediaStreams?[0].Width = 1920
        source.MediaStreams?[0].Height = 1080
        item.MediaSources = [source]
        return item
    }

    /// A title playing under Auto, as far as the stall rules look.
    private func playing() {
        player.item = film("stall-film")
        player.currentBitrate = 16_000_000
        player.isActive = true
    }

    // MARK: A stall whose stream is replaced

    /// The engine reports the end of a wait only on the stream it began on.
    /// A stall counted, then the stream swapped under it: the next wait is
    /// a new stall, counted and timed.
    func testAStallOnAStreamSinceReplacedDoesNotHideTheNext() {
        playing()
        player.noteBuffering(true)
        XCTAssertTrue(player.stallCounted)
        let first = player.stallWatch
        XCTAssertNotNil(first)
        // The stream is replaced with no word from the engine about the wait.
        player.stallLeftBehind()
        XCTAssertFalse(player.stallCounted)
        XCTAssertNil(player.stallWatch)
        XCTAssertTrue(first?.isCancelled == true, "the old stall's clock is stopped")
        XCTAssertNil(player.stallNotCountedReason)
        // The new stream waits: seen.
        player.noteBuffering(true)
        XCTAssertTrue(player.stallCounted)
        XCTAssertNotNil(player.stallWatch, "and timed, for the long-stall rule")
    }

    /// What it was like before: the second wait found one "already counted".
    func testAStallStillCountedIsSaidInTheLog() {
        playing()
        player.noteBuffering(true)
        XCTAssertEqual(player.stallNotCountedReason, "one is already being timed")
    }

    func testAWaitAutoDoesNotCountSaysWhy() {
        playing()
        player.isPaused = true
        XCTAssertEqual(player.stallNotCountedReason, "paused")
        player.isPaused = false
        player.qualityPinned = true
        XCTAssertTrue(player.stallNotCountedReason?.contains("picked by hand") == true)
        XCTAssertTrue(player.autoStateForLog.contains("picked by hand"))
        player.qualityPinned = false
        prefs.adaptiveQuality = false
        XCTAssertEqual(player.stallNotCountedReason, "Auto is off")
        XCTAssertTrue(player.autoStateForLog.contains("off in Settings"))
        prefs.adaptiveQuality = true
        XCTAssertNil(player.stallNotCountedReason)
        XCTAssertTrue(player.autoStateForLog.hasPrefix("auto: on, at"))
        player.isOpening = true
        XCTAssertNil(player.stallNotCountedReason, "an opening is nobody's stall and is not logged as one")
    }

    // MARK: What is arriving while the picture stands (2026-12-24)

    /// The whole way through the player: the line read at 40 Mbps, then a
    /// stall with 4 Mbps arriving and no segment whole yet. The step it
    /// makes is asked of the server, and it is 480p and not 1080p·10.
    func testAStallAsksTheServerForWhatIsArrivingAndNotTheLineBefore() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        StubURLProtocol.stub("/Items/stall-film/PlaybackInfo", .init(error: .notConnectedToInternet))
        let before = player.engine
        player.engine = WaitingEngine(arriving: 4_000_000)
        defer { player.engine = before }
        playing()
        player.throughput.reset()
        for _ in 0..<5 { player.throughput.add(40_000_000) }
        player.adaptive.begin(inherited: false, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, chosen: false)
        player.adaptive.clock = { Date().addingTimeInterval(60) }
        defer { player.adaptive.clock = { Date() }; player.throughput.reset() }
        player.noteBuffering(true)
        await waitForAsks(1, for: "stall-film")
        XCTAssertEqual(ceilingsAsked(for: "stall-film").first, 2_500_000)
        XCTAssertEqual(player.speedMemory?.bitsPerSecond, 4_000_000)
    }

    /// The looks, one at a time: three 4 Mbps ones, then a long stall.
    private func rungAfterLooks(_ engine: WaitingEngine, _ between: (Int) -> Void = { _ in }) -> Int? {
        let before = player.engine
        player.engine = engine
        defer { player.engine = before; player.adaptive.clock = { Date() }; player.lastWaitLookAt = nil }
        playing()
        player.adaptive.begin(inherited: false, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, chosen: false)
        player.adaptive.clock = { Date().addingTimeInterval(60) }
        player.adaptive.noteStall()
        player.markWait()
        for look in 0..<3 {
            between(look)
            player.lookAtWait(needed: 16_000_000)
        }
        XCTAssertTrue(player.adaptive.noteStillStalled(for: 8))
        return player.adaptive.decide(currentBitrate: 16_000_000, measured: 40_000_000)?.bitrate
    }

    func testLooksThatAreNotOfTheLineAreLeftOut() {
        XCTAssertEqual(rungAfterLooks(WaitingEngine(arriving: 4_000_000)), 2_500_000)
        // Paused, or the app suspended, before the last look: its bytes are
        // spread over all that time.
        XCTAssertEqual(rungAfterLooks(WaitingEngine(arriving: 4_000_000)) { if $0 == 2 { self.player.lastWaitLookAt = nil } },
                       10_000_000)
        XCTAssertEqual(rungAfterLooks(WaitingEngine(arriving: 4_000_000)) {
            if $0 == 2 { self.player.lastWaitLookAt = Date().addingTimeInterval(-60) }
        }, 10_000_000)
        // Another stream being lined up has the rest of the line.
        player.handingOverFrom = PlayerModel.HandingOver(bitrate: 16_000_000)
        XCTAssertEqual(rungAfterLooks(WaitingEngine(arriving: 4_000_000)), 10_000_000)
        player.handingOverFrom = nil
        // An engine whose own reading keeps up has said it already.
        XCTAssertEqual(rungAfterLooks(WaitingEngine(arriving: 4_000_000, lags: false)), 10_000_000)
    }

    // MARK: A picture held for a hand-over

    /// The stream being left ran dry before the one stepped down to was
    /// ready: after a few seconds of that the hand-over is given up, and
    /// `play` reopens at the smaller rung where the picture stands.
    func testAPictureHeldForAHandOverGivesItUpAfterAFewSeconds() async {
        playing()
        player.handOverGivenUp = false
        player.handingOverFrom = PlayerModel.HandingOver(bitrate: 16_000_000)
        defer { player.handingOverFrom = nil; player.handOverGivenUp = false }
        player.noteBuffering(true)
        XCTAssertFalse(player.handOverGivenUp, "not at once: the hand-over may be a moment short")
        let deadline = Date().addingTimeInterval(PlayerModel.heldHandOverPatience + 30)
        while !player.handOverGivenUp, Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(player.handOverGivenUp)
    }

    /// A stall with nothing being lined up gives nothing up.
    func testAStallWithNoHandOverGivesNothingUp() async {
        playing()
        player.handOverGivenUp = false
        player.noteBuffering(true)
        try? await Task.sleep(for: .seconds(PlayerModel.heldHandOverPatience + 1.5))
        XCTAssertFalse(player.handOverGivenUp)
    }

    // MARK: A step down overtakes a move being lined up

    func testAStepDownWaitingMakesAMoveBeingLinedUpGiveWay() async {
        var release: CheckedContinuation<Void, Never>?
        player.enqueueChange("a move being lined up") { _ in
            await withCheckedContinuation { release = $0 }
        }
        while release == nil { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(player.autoMoveShouldYield)
        let subtitle = player.enqueueChange("subtitle") { _ in }
        XCTAssertFalse(player.autoMoveShouldYield, "only a step down of Auto's")
        let drop = player.enqueueChange("quality 2500000", givesWay: true) { _ in }
        XCTAssertTrue(player.autoMoveShouldYield)
        XCTAssertFalse(player.handOverShouldYield, "not the pause's rule")
        release?.resume()
        await subtitle.value
        await drop.value
        XCTAssertFalse(player.autoMoveShouldYield, "its turn has come")
    }

    /// The move ahead cut over to a stream that won't open: the step down
    /// behind it is not kept waiting for that stream, by either wait.
    func testAStepDownIsNotKeptBehindAnOpeningStream() async {
        let began = Date()
        player.enqueueChange("a move that cut over") { player in player.isOpening = true }
        var ran = false
        let drop = player.enqueueChange("quality 2500000", givesWay: true) { player in
            ran = true
            player.isOpening = false
        }
        await drop.value
        XCTAssertTrue(ran)
        XCTAssertLessThan(Date().timeIntervalSince(began), 5, "waited out the 20 s settle limit")
    }

    // MARK: A stream that fails instead of stalling

    func testARecoveryIsJudgedUnderAutoAndNotOtherwise() {
        func judged(auto: Bool, recovering: Bool, justChecked: Bool = false, live: Bool = false) -> Bool {
            PlayerModel.opensJudged(auto: auto, live: live, justChecked: justChecked, ownChoice: false,
                                    followsAnother: false, recovering: recovering)
        }
        XCTAssertTrue(judged(auto: true, recovering: true))
        XCTAssertFalse(judged(auto: false, recovering: true))
        XCTAssertFalse(judged(auto: true, recovering: false), "a quality change of the viewer's is not")
        XCTAssertFalse(judged(auto: true, recovering: true, live: true))
    }

    /// Try again on the error card reopens on the line that just failed.
    func testTryAgainIsJudgedLikeARecovery() {
        XCTAssertTrue(PlayerModel.tryAgainMeta.inherited, "the quality it had, not a fresh start")
        XCTAssertTrue(PlayerModel.tryAgainMeta.followsFailure)
        XCTAssertTrue(StartMeta(recovering: true).followsFailure)
        XCTAssertFalse(StartMeta(inherited: true).followsFailure)
    }

    private func ceilingsAsked(for id: String) -> [Int] {
        StubURLProtocol.requests.filter { $0.url?.path.hasSuffix("/Items/\(id)/PlaybackInfo") == true }
            .compactMap { StubURLProtocol.jsonBody(of: $0)?["MaxStreamingBitrate"] as? Int }
    }

    /// Long, for a machine busy with other builds: 8 seconds were too few
    /// under a load of a hundred (2026-12-23). Over as soon as it is asked.
    private func waitForAsks(_ count: Int, for id: String) async {
        let deadline = Date().addingTimeInterval(45)
        while ceilingsAsked(for: id).count < count, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Failed, asked for again, failed again: the third ask is a rung down.
    /// It used to be the same rung until the budget was spent.
    func testAStreamThatFailsAgainUnderAutoIsAskedForARungDown() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        StubURLProtocol.stub("/Items/fail-film/PlaybackInfo", .init(error: .notConnectedToInternet))
        await player.play(item: film("fail-film"), options: StreamOptions(maxBitrate: 10_000_000))
        XCTAssertEqual(ceilingsAsked(for: "fail-film"), [10_000_000])
        XCTAssertFalse(player.qualityPinned)

        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        await waitForAsks(2, for: "fail-film")
        XCTAssertEqual(ceilingsAsked(for: "fail-film"), [10_000_000, 10_000_000], "once more at the same rung")

        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        await waitForAsks(3, for: "fail-film")
        XCTAssertEqual(ceilingsAsked(for: "fail-film").last, 5_000_000)
        XCTAssertEqual(player.currentBitrate, 5_000_000)
    }

    func testAStreamThatFailsAgainAtAQualityPickedByHandStaysThere() async throws {
        StubURLProtocol.stub("/Items/held-film/PlaybackInfo", .init(error: .notConnectedToInternet))
        await player.play(item: film("held-film"), options: StreamOptions(maxBitrate: 10_000_000, bitrateIsChosen: true))
        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        await waitForAsks(2, for: "held-film")
        player.errorMessage = nil
        XCTAssertTrue(player.recoverFromStreamFailure())
        await waitForAsks(3, for: "held-film")
        XCTAssertEqual(ceilingsAsked(for: "held-film"), [10_000_000, 10_000_000, 10_000_000])
    }
}

/// An engine whose picture has stopped with `arriving` bits a second coming
/// in and no segment whole: nothing else about it matters here.
@MainActor
private final class WaitingEngine: PlaybackEngine {
    let arriving: Double?
    let linkReadingLags: Bool
    init(arriving: Double?, lags: Bool = true) {
        self.arriving = arriving
        linkReadingLags = lags
    }
    func takeLinkReading() -> Double? { nil }
    func takeOpeningReading() -> Double? { arriving }
    var isFetching: Bool { true }

    let kind: PlaybackEngineKind = .apple
    let capabilities: EngineCapabilities = []
    let directContainers: Set<String> = []
    let events = AsyncStream<EngineEvent> { $0.finish() }
    func load(_ request: EngineLoadRequest) {}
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
