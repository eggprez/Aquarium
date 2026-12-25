//  Auto while watching together (2026-12-24): each device picks and moves its
//  own quality, in a group as out of one. For a day a group held one
//  resolution with Auto greyed out; that was taken back, and this is here so
//  it stays that way. Also when a device tells its group it is "ready".

import XCTest
@testable import Aquarium

@MainActor
final class GroupAutoQualityTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private var prefs: Preferences { .shared }
    private var saved: (adaptive: Bool, bitrate: Int?, speedCheck: Bool, power: Bool)!
    private let group = QuietGroup()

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
        if let group = player.group { player.leaveGroup(group) }
        player.endStall()
        player.adaptive.clock = { Date() }
        player.adaptive.reset()
        player.throughput.reset()
        player.qualityPinned = false
        player.speedMemory = nil
        player.errorMessage = nil
        player.isActive = false
        player.isOpening = false
        player.isBuffering = false
        player.isPaused = false
        player.isLocal = false
        player.awaitingLoad = false
        player.isCheckingSpeed = false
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

    /// A 16 Mbps film playing under Auto, somebody else's group round it.
    private func playingInAGroup(_ id: String) {
        var item = BaseItem()
        item.Id = id
        item.type = "Movie"
        var source = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: "h264")])
        source.Id = id
        source.Bitrate = 40_000_000
        source.MediaStreams?[0].Width = 1920
        source.MediaStreams?[0].Height = 1080
        item.MediaSources = [source]
        StubURLProtocol.stub("/Items/\(id)/PlaybackInfo", .init(error: .notConnectedToInternet))
        player.item = item
        player.options = StreamOptions(maxBitrate: 16_000_000)
        player.currentBitrate = 16_000_000
        player.isActive = true
        player.joinGroup(group)
    }

    private func asked(_ id: String) -> [Int] {
        StubURLProtocol.requests.filter { $0.url?.path.hasSuffix("/Items/\(id)/PlaybackInfo") == true }
            .compactMap { StubURLProtocol.jsonBody(of: $0)?["MaxStreamingBitrate"] as? Int }
    }

    /// Joining and leaving change nothing: Auto is ticked and steers, and no
    /// stream is asked for.
    func testAGroupLeavesAutoAsItIs() async {
        playingInAGroup("group-film")
        XCTAssertTrue(player.isInGroup)
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertEqual(player.qualitySelection, .auto)
        XCTAssertNil(player.stallNotCountedReason)
        XCTAssertTrue(player.autoStateForLog.hasPrefix("auto: on, at"), player.autoStateForLog)
        try? await Task.sleep(for: .seconds(4))
        player.leaveGroup(group)
        await player.changeChain?.value
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertEqual(player.qualitySelection, .auto)
        XCTAssertEqual(asked("group-film"), [])
    }

    /// The whole way through the player: the picture runs dry in the group,
    /// and a smaller stream is asked of the server.
    func testAutoStillStepsDownInAGroup() async {
        playingInAGroup("group-slow-film")
        for _ in 0..<5 { player.throughput.add(4_000_000) }
        player.adaptive.begin(inherited: false, ceiling: 16_000_000, powerCap: nil, top: 16_000_000, chosen: false)
        player.adaptive.clock = { Date().addingTimeInterval(60) }
        player.noteBuffering(true)
        XCTAssertTrue(player.stallCounted)
        let deadline = Date().addingTimeInterval(45)
        while asked("group-slow-film").isEmpty, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(player.isInGroup)
        XCTAssertEqual(asked("group-slow-film").first, 2_500_000)
    }

    // MARK: "Ready"

    /// What a group is told "ready" by: not while the stream is being chosen.
    func testAStreamBeingChosenIsNotReadyForAGroup() {
        playingInAGroup("ready-film")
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

    /// Looks a tenth of a second apart: 150 for a jump to land, 600 at the
    /// most for a stream still being opened, and none after it has.
    func testReadyWaitsLongerForAStreamStillOpening() async {
        func looks(_ finds: (Int) -> SyncPlayCoordinator.ReadyLook) async -> Int {
            var count = 0
            await SyncPlayCoordinator.waitToBeReady(tick: .microseconds(1)) {
                count += 1
                return finds(count)
            }
            return count
        }
        let jump = await looks { _ in .waiting }
        XCTAssertEqual(jump, 150, "a jump that never lands")
        let slow = await looks { $0 < 400 ? .opening : .over }
        XCTAssertEqual(slow, 400, "40 s to the first frame, and not given up at 15")
        let never = await looks { _ in .opening }
        XCTAssertEqual(never, 600, "a minute, then the group goes on")
        let after = await looks { $0 <= 300 ? .opening : .waiting }
        XCTAssertEqual(after, 450, "fifteen seconds from when it stopped opening")
    }
}

/// A group that asks for nothing.
@MainActor
private final class QuietGroup: GroupTransport {
    var holdsNewStreams: Bool { false }
    func viewerPaused() {}
    func viewerResumed() {}
    func viewerSeeked(to seconds: Double) {}
    func streamSettled() {}
    func streamStalled(_ stalled: Bool) {}
}
