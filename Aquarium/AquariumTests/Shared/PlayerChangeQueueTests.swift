//  Subtitle, sound track and quality changes run one at a time
//  (`PlayerModel+ChangeQueue`, 2026-11-29). Started side by side, each could
//  land on a stream the one before was still replacing.

import XCTest
@testable import Aquarium

@MainActor
final class PlayerChangeQueueTests: XCTestCase {
    private var player: PlayerModel { .shared }

    override func setUp() async throws {
        // Not marked active: on the iPhone that puts the player screen up in
        // the host app, which closes again and stops the player mid-test,
        // and the queue needs no open title to keep its order.
        player.isActive = false
        player.isOpening = false
        player.errorMessage = nil
        player.awaitingLoad = false
        player.resolvingGeneration = nil
        player.pendingTrackChoice = nil
        player.tracksApplied = true
        player.changeChain = nil
    }

    override func tearDown() async throws {
        player.isActive = false
        player.isOpening = false
        player.changeChain = nil
    }

    /// Changes asked for together run in the order asked, never overlapping.
    func testChangesAskedTogetherRunOneAfterAnother() async {
        var log: [String] = []
        player.queueChange("a") { _ in
            log.append("a start"); try? await Task.sleep(for: .milliseconds(150)); log.append("a end")
        }
        player.queueChange("b") { _ in
            log.append("b start"); try? await Task.sleep(for: .milliseconds(50)); log.append("b end")
        }
        let last = player.enqueueChange("c") { _ in log.append("c start"); log.append("c end") }
        await last.value
        XCTAssertEqual(log, ["a start", "a end", "b start", "b end", "c start", "c end"])
        XCTAssertFalse(player.streamIsChanging, "settled? opening \(player.isOpening) loading \(player.awaitingLoad) "
            + "resolving \(player.resolvingGeneration as Any) pending \(player.pendingTrackChoice != nil) "
            + "engine \(player.engine != nil) tracks \(player.tracksApplied)")
    }

    /// A change waits for a stream that is still opening.
    func testAChangeWaitsForTheStreamBeingOpened() async {
        player.isOpening = true
        var ran = false
        let change = Task { await player.runChange("subtitle") { _ in ran = true } }
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(ran, "ran on a stream still opening")
        player.isOpening = false
        await change.value
        XCTAssertTrue(ran)
    }

    /// The menu ticks a pick waiting its turn at once — a tap on Off that
    /// left English ticked for the length of two reopens invited a second
    /// tap — and hands the tick back to what plays once the change has run.
    func testTheMenuTicksAPickWhileItWaits() async {
        player.isOpening = true
        let english = TrackOption(serverIndex: 3, avIndex: nil, label: "English", language: "eng", isForced: false)
        player.selectSubtitles(english)
        XCTAssertEqual(player.shownSubtitleOption, english.id)
        player.selectSubtitles(nil)
        XCTAssertNil(player.shownSubtitleOption, "Off, the latest pick, is ticked")
        player.isOpening = false
        await player.changeChain?.value
        XCTAssertNil(player.queuedSubtitle, "the tick is handed back once the picks have run")
    }

    /// A stream that has failed holds nothing up: the way out of a failure
    /// is a change ("Try a smaller stream").
    func testAFailedStreamDoesNotHoldChangesBack() async {
        player.isOpening = true
        player.errorMessage = "failed"
        let started = Date()
        await player.runChange("smaller stream") { _ in }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}
