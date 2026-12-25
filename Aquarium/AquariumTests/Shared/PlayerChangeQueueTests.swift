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

    /// Auto giving up on a stream that won't open does not wait for it to
    /// open: its step down came 20 seconds after it was decided (2026-12-23).
    func testAStepDownFromAStreamStillOpeningDoesNotWaitForIt() async {
        player.isOpening = true
        let started = Date()
        var ran: TimeInterval?
        let turn = player.enqueueChange("smaller stream", givesUpOpening: true) { player in
            ran = Date().timeIntervalSince(started)
            player.isOpening = false
        }
        await turn.value
        XCTAssertLessThan(ran ?? .infinity, 1)
    }

    /// Anything else still waits for the stream being opened.
    func testAnyOtherChangeStillWaitsForTheStreamBeingOpened() async throws {
        player.isOpening = true
        var ran = false
        let turn = player.enqueueChange("subtitle") { _ in ran = true }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(ran)
        player.isOpening = false
        await turn.value
        XCTAssertTrue(ran)
    }

    // MARK: A move of Auto's that is dropped (2026-12-23)

    /// By its turn an Auto move can find the player already on the rung it
    /// asked for, and is dropped. The policy counted it as made when it
    /// decided it, and kept a 45-second cooldown for a stream nothing had
    /// happened to; now it is told.
    func testAnAutoMoveDroppedAsNoMoveLeavesThePolicyNoCooldown() async {
        let policy = player.adaptive
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        let before = (item: player.item, bitrate: player.currentBitrate, options: player.options, local: player.isLocal)
        defer {
            policy.clock = { Date() }
            policy.reset()
            player.item = before.item
            player.currentBitrate = before.bitrate
            player.options = before.options
            player.isLocal = before.local
        }
        policy.begin(inherited: false, ceiling: nil, powerCap: nil)
        now += 120
        func stallTwice() { policy.noteStall(); now += 6; policy.noteStall() }
        stallTwice()
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.bitrate, 5_000_000)
        now += 6
        stallTwice()
        XCTAssertNil(policy.decide(currentBitrate: 5_000_000), "cooling down, as after any move")

        var item = BaseItem()
        item.Id = "change-queue-no-move"
        player.item = item
        player.isLocal = false
        player.options = StreamOptions()
        player.currentBitrate = 5_000_000
        let generation = player.generation
        let notice = PlayerModel.BitrateNotice(isUp: false, headline: "720p", detail: "Buffering")
        await player.switchQuality(to: 5_000_000, meta: StartMeta(inherited: true, quiet: true, notice: notice))
        XCTAssertEqual(player.generation, generation, "nothing was reopened")

        now += 6
        stallTwice()
        XCTAssertNotNil(policy.decide(currentBitrate: 5_000_000), "no cooldown from a move that was not made")
    }

    /// `play` takes the next generation as it sets out: any other number
    /// after it and the move was overtaken.
    func testAPlayThatLeftAnotherGenerationBehindWasOvertaken() {
        XCTAssertFalse(PlayerModel.wasOvertaken(from: 7, to: 8))
        XCTAssertTrue(PlayerModel.wasOvertaken(from: 7, to: 7), "it never set out")
        XCTAssertTrue(PlayerModel.wasOvertaken(from: 7, to: 9), "something asked later took its place")
        XCTAssertFalse(PlayerModel.wasOvertaken(from: .max, to: .min), "the count wraps")
    }
}
