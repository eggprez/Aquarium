//  When the slow-connection badge goes up over an original picked by hand
//  (2026-12-31): Auto's own signs of a line too slow, said once, and again
//  only after the line has recovered. See `ConnectionWatch`.

import XCTest
@testable import Aquarium

@MainActor
final class ConnectionWatchTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_000_000)
    private let file: Double = 15_000_000

    private func watching(opening: Bool = false) -> ConnectionWatch {
        let watch = ConnectionWatch()
        watch.clock = { [unowned self] in now }
        watch.begin(opening: opening)
        return watch
    }

    /// Plays on for `seconds`, a tick a second. The ticks that warned.
    private func play(_ watch: ConnectionWatch, from start: Double, for seconds: Int, runway: (Int) -> Double,
                      reading: Double? = nil, paused: Bool = false) -> [Int] {
        (1...seconds).filter { tick in
            now += 1
            if let reading { watch.addReading(reading, over: 1) }
            let position = paused ? start : start + Double(tick)
            return watch.sample(position: position, buffered: position + runway(tick), paused: paused,
                                buffering: false, needed: file)
        }
    }

    // MARK: The speed check

    func testAMeasuredLineNeedsAutosHeadroom() {
        // 15 Mbps in 70 % of the line: 21.4 Mbps.
        XCTAssertTrue(watching().noteMeasured(21_000_000, needed: file))
        XCTAssertFalse(watching().noteMeasured(22_000_000, needed: file))
        XCTAssertFalse(watching().noteMeasured(1_000_000, needed: nil), "nothing known of the file")
    }

    func testItIsSaidOnce() {
        let watch = watching()
        XCTAssertTrue(watch.noteMeasured(5_000_000, needed: file))
        XCTAssertFalse(watch.noteMeasured(5_000_000, needed: file))
    }

    // MARK: The stream itself

    func testAGoodLineIsNeverWarnedOf() {
        XCTAssertEqual(play(watching(), from: 0, for: 600, runway: { _ in 30 }, reading: 60_000_000), [])
    }

    func testReadingsThatStayShortWarn() {
        let warned = play(watching(), from: 0, for: 60, runway: { _ in 30 }, reading: 18_000_000)
        XCTAssertEqual(warned.count, 1)
        XCTAssertGreaterThanOrEqual(warned.first ?? 0, Int(ConnectionWatch.shortFor))
    }

    func testAShortBurstOfLowReadingsDoesNot() {
        let watch = watching()
        XCTAssertEqual(play(watch, from: 0, for: 5, runway: { _ in 30 }, reading: 8_000_000), [])
        XCTAssertEqual(play(watch, from: 5, for: 50, runway: { _ in 30 }), [])
    }

    /// A plain file gives no readings: the read-ahead running dry says it.
    func testAReadAheadRunningDryWarnsBeforeThePictureStops() {
        let watch = watching()
        XCTAssertEqual(play(watch, from: 0, for: 20, runway: { _ in 30 }), [])
        let warned = play(watch, from: 20, for: 55, runway: { 30 - Double($0) * 0.5 })
        XCTAssertEqual(warned.count, 1)
    }

    func testTwoStallsCloseTogetherWarn() {
        let watch = watching()
        _ = play(watch, from: 0, for: 20, runway: { _ in 30 })
        XCTAssertFalse(watch.noteStall(), "one blip is not the line")
        watch.noteStallEnded()
        now += 10
        XCTAssertTrue(watch.noteStall())
    }

    func testOneLongStallWarns() {
        let watch = watching()
        _ = play(watch, from: 0, for: 20, runway: { _ in 30 })
        XCTAssertFalse(watch.noteStall())
        now += 4
        XCTAssertFalse(watch.noteStillStalled(for: 4, arriving: nil, needed: file))
        now += 4
        XCTAssertTrue(watch.noteStillStalled(for: 8, arriving: nil, needed: file))
    }

    func testAStallAfterASeekDoesNot() {
        let watch = watching()
        _ = play(watch, from: 0, for: 20, runway: { _ in 30 })
        watch.noteSeek()
        XCTAssertFalse(watch.noteStall())
        now += 9
        XCTAssertFalse(watch.noteStillStalled(for: 9, arriving: nil, needed: file))
    }

    // MARK: The opening

    func testAnOpeningWithTooLittleArrivingWarns() {
        let watch = watching(opening: true)
        XCTAssertFalse(watch.noteStillOpening(for: 6, arriving: 4_000_000, needed: file))
        XCTAssertTrue(watch.noteStillOpening(for: 8, arriving: 4_000_000, needed: file))
        // A line just over the film's own rate is warned of as soon: no
        // stream is reopened here, so there is nothing to wait for.
        let near = watching(opening: true)
        XCTAssertFalse(near.noteStillOpening(for: 6, arriving: file * 1.1, needed: file))
        XCTAssertTrue(near.noteStillOpening(for: 8, arriving: file * 1.1, needed: file))
    }

    func testAServerSlowToStartDoesNot() {
        let watch = watching(opening: true)
        for seconds in stride(from: 2.0, through: 16, by: 2) {
            XCTAssertFalse(watch.noteStillOpening(for: seconds, arriving: nil, needed: file))
        }
    }

    // MARK: Again

    func testItIsSaidAgainOnlyOnceTheLineHasRecovered() {
        let watch = watching()
        XCTAssertTrue(watch.noteMeasured(5_000_000, needed: file))
        XCTAssertEqual(play(watch, from: 0, for: 40, runway: { _ in 30 }, reading: 60_000_000), [])
        XCTAssertFalse(watch.noteMeasured(5_000_000, needed: file), "forty good seconds are not a recovery")
        XCTAssertEqual(play(watch, from: 40, for: 65, runway: { _ in 30 }, reading: 60_000_000), [])
        XCTAssertFalse(watch.warned)
        XCTAssertTrue(watch.noteMeasured(5_000_000, needed: file))
    }

    func testAPauseIsNotARecovery() {
        let watch = watching()
        XCTAssertTrue(watch.noteMeasured(5_000_000, needed: file))
        XCTAssertEqual(play(watch, from: 0, for: 300, runway: { _ in 30 }, paused: true), [])
        XCTAssertTrue(watch.warned)
    }

    func testAnotherNetworkIsJudgedAfresh() {
        let watch = watching()
        XCTAssertTrue(watch.noteMeasured(5_000_000, needed: file))
        watch.noteNetworkChanged()
        XCTAssertTrue(watch.noteMeasured(5_000_000, needed: file))
    }

    func testNothingIsSaidOnceItHasEnded() {
        let watch = watching()
        watch.end()
        XCTAssertFalse(watch.noteMeasured(1_000_000, needed: file))
        XCTAssertFalse(watch.noteStillOpening(for: 60, arriving: 1_000_000, needed: file))
        XCTAssertFalse(watch.noteStillStalled(for: 60, arriving: nil, needed: file))
    }
}

/// Which streams the warning is for, and the badge's own coming and going.
@MainActor
final class SlowLineWarningTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private var auto = true

    override func setUp() async throws {
        auto = player.prefs.adaptiveQuality
        player.prefs.adaptiveQuality = false
        player.isActive = true
        player.isOpening = false
        player.isLive = false
        player.isLocal = false
        player.isExternal = false
        player.currentBitrate = nil
    }

    override func tearDown() async throws {
        player.endLineWatch()
        player.isActive = false
        player.isLocal = false
        player.isLive = false
        player.currentBitrate = nil
        player.prefs.adaptiveQuality = auto
    }

    func testOnlyTheOriginalWithAutoOffIsWatched() {
        XCTAssertTrue(player.playsOriginalByChoice)
        player.currentBitrate = 10_000_000
        XCTAssertFalse(player.playsOriginalByChoice, "a smaller quality")
        player.currentBitrate = nil
        player.isLocal = true
        XCTAssertFalse(player.playsOriginalByChoice, "a download")
        player.isLocal = false
        player.isLive = true
        XCTAssertFalse(player.playsOriginalByChoice, "live TV")
    }

    /// Only the icon speaks over the original; a smaller quality picked by
    /// hand has no badge, so it keeps the worded card.
    func testTheWordedCardStaysAwayFromTheOriginal() {
        player.errorMessage = nil
        player.streamIsStarved = true
        defer { player.streamIsStarved = false }
        XCTAssertFalse(player.offersSmallerStream, "words beside the badge")
        player.currentBitrate = 10_000_000
        XCTAssertTrue(player.offersSmallerStream, "a smaller quality lost its card")
    }

    func testTheBadgeGoesByItself() async {
        player.showSlowLineWarning()
        XCTAssertTrue(player.slowLineWarning)
        try? await Task.sleep(for: .seconds(PlayerModel.slowLineShownFor + 1))
        XCTAssertFalse(player.slowLineWarning)
    }

    func testItGoesWithTheStreamItWasAbout() {
        player.showSlowLineWarning()
        player.endLineWatch()
        XCTAssertFalse(player.slowLineWarning)
    }
}
