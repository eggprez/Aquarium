//  Auto stays on transcodes (2026-12-15). Its best is the transcode at the
//  file's own picture size; it never opens at, or climbs to, the original
//  file. A climb from a transcode to the file was the most jarring move it
//  made. Direct is still there to pick by hand.

import XCTest
@testable import Aquarium

@MainActor
final class AutoTranscodeOnlyTests: XCTestCase {
    private func source(bitrate: Int?, width: Int?, height: Int?) -> MediaSource {
        var s = MediaSource(Container: "mkv", MediaStreams: [
            MediaStream(Index: 0, type: "Video", Codec: "h264"),
        ])
        s.Bitrate = bitrate
        s.MediaStreams?[0].Width = width
        s.MediaStreams?[0].Height = height
        return s
    }

    // MARK: Quality.autoTop

    func testA1080pFileTopsOutAtTheBest1080pTranscode() {
        XCTAssertEqual(Quality.autoTop(for: source(bitrate: 6_000_000, width: 1920, height: 1080)), 16_000_000)
        // A heavy remux too: the picture size decides, not the file's rate.
        XCTAssertEqual(Quality.autoTop(for: source(bitrate: 40_000_000, width: 1920, height: 1080)), 16_000_000)
    }

    func testAWidescreenFilmShorterThan1080IsStillA1080pFile() {
        XCTAssertEqual(Quality.autoTop(for: source(bitrate: 8_000_000, width: 1920, height: 800)), 16_000_000)
    }

    func testA4KFileTopsOutAtThe4KTranscode() {
        XCTAssertEqual(Quality.autoTop(for: source(bitrate: 60_000_000, width: 3840, height: 2160)), 36_000_000)
    }

    func testA720pFileTopsOutAt720p() {
        XCTAssertEqual(Quality.autoTop(for: source(bitrate: 3_000_000, width: 1280, height: 720)), 5_000_000)
    }

    func testAFileWithNoSizeTopsOutAtThe4KTranscode() {
        XCTAssertEqual(Quality.autoTop(for: nil), 36_000_000)
        XCTAssertEqual(Quality.autoTop(for: source(bitrate: 6_000_000, width: nil, height: nil)), 36_000_000)
    }

    func testATinyFileStillGetsTheSmallestRung() {
        XCTAssertEqual(Quality.autoTop(for: source(bitrate: 800_000, width: 640, height: 360)), 2_500_000)
    }

    // MARK: Quality.autoRung

    func testTheOriginalIsReadAsTheTopTranscode() {
        let film = source(bitrate: 6_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.autoRung(nil, source: film), 16_000_000)
    }

    func testNothingPastTheTopIsAsked() {
        let film = source(bitrate: 6_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.autoRung(36_000_000, source: film), 16_000_000)
    }

    func testARungUnderTheTopIsKept() {
        let film = source(bitrate: 6_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.autoRung(5_000_000, source: film), 5_000_000)
        XCTAssertEqual(Quality.autoRung(16_000_000, source: film), 16_000_000)
    }

    // MARK: Quality.autoCarried — the next title (2026-12-23)

    func testAfterATitleAtItsTopASameSizedOrSmallerOneOpensAtItsOwn() {
        let hd = source(bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = source(bitrate: 60_000_000, width: 3840, height: 2160)
        XCTAssertEqual(Quality.autoCarried(36_000_000, from: uhd, to: hd), 16_000_000, "1080p after 4K")
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: hd), 16_000_000)
        // Whatever the line: its top is no more than was already playing.
        XCTAssertEqual(Quality.autoCarried(36_000_000, from: uhd, to: hd, line: 3_000_000), 16_000_000)
    }

    /// A 4K film after a 1080p one at its top: the 4K stream has never been
    /// tried on this line.
    func testABiggerTitleWithNoLineKnownOpensAtTheRungThatWasPlaying() {
        let hd = source(bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = source(bitrate: 60_000_000, width: 3840, height: 2160)
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: uhd), 16_000_000)
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: uhd, line: 0), 16_000_000)
    }

    func testABiggerTitleOpensAtTheBestRungTheKnownLineCarries() {
        let hd = source(bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = source(bitrate: 60_000_000, width: 3840, height: 2160)
        // 40 Mbps carries 28: the 1440p rung, between the two.
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: uhd, line: 40_000_000), 20_000_000)
        // 5 Mbps carries less than was playing: never lower than that.
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: uhd, line: 5_000_000), 16_000_000)
        // 60 Mbps carries the 4K rung, but not this file's own picture
        // copied under it (61.5 Mbps): the rung below the top.
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: uhd, line: 60_000_000), 20_000_000)
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: uhd, line: 100_000_000), 36_000_000)
        // A lighter 4K file's top is carried by less.
        let light = source(bitrate: 20_000_000, width: 3840, height: 2160)
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: light, line: 60_000_000), 36_000_000)
    }

    func testARungTheLineHeldTheLastTitleToIsCarried() {
        let hd = source(bitrate: 6_000_000, width: 1920, height: 1080)
        let uhd = source(bitrate: 60_000_000, width: 3840, height: 2160)
        XCTAssertEqual(Quality.autoCarried(5_000_000, from: hd, to: uhd), 5_000_000)
        XCTAssertEqual(Quality.autoCarried(5_000_000, from: uhd, to: hd), 5_000_000)
    }

    func testACarriedRungIsNeverPastTheNextTitlesTop() {
        let uhd = source(bitrate: 60_000_000, width: 3840, height: 2160)
        let sd = source(bitrate: 3_000_000, width: 1280, height: 720)
        // Stepped down to 1440p on the 4K film: the 720p one tops out at 720p.
        XCTAssertEqual(Quality.autoCarried(20_000_000, from: uhd, to: sd), 5_000_000)
    }

    func testANextTitleThatSaysNothingOfItselfKeepsTheRung() {
        let hd = source(bitrate: 6_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.autoCarried(16_000_000, from: hd, to: nil), 16_000_000)
        XCTAssertNil(Quality.autoCarried(nil, from: hd, to: hd), "the original stays the original")
    }

    // MARK: The policy

    private func runningPolicy(top: Int, untouched: Int = 0, ceiling: Int? = nil, checks: Bool = true)
        -> (AdaptiveQuality, (TimeInterval) -> Void, () -> Double) {
        let policy = AdaptiveQuality()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        policy.clock = { now }
        policy.begin(inherited: false, ceiling: ceiling, powerCap: nil, untouched: untouched,
                     top: top, checks: checks)
        now += 120
        var position = 1000.0
        return (policy, { now += $0; position += $0 }, { position })
    }

    private func playHealthy(_ policy: AdaptiveQuality, _ advance: (TimeInterval) -> Void,
                             _ position: () -> Double, for seconds: Int) {
        for _ in stride(from: 0, to: seconds, by: 10) {
            policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false,
                          droppedFrames: nil)
            advance(10)
        }
        policy.sample(position: position(), buffered: position() + 30, paused: false, buffering: false,
                      droppedFrames: nil)
    }

    /// A 6 Mbps 1080p film: every rung down to 10 Mbps sends the file
    /// untouched; that used to send the climb to the original.
    func testAClimbIntoTheUntouchedRungsGoesToTheTopTranscodeNotTheOriginal() {
        let untouched = Quality.rungIndex(10_000_000)
        let (policy, advance, position) = runningPolicy(top: 16_000_000, untouched: untouched, ceiling: 2_500_000)
        policy.takeOver()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(200_000_000, currentBitrate: 2_500_000))
        let decision = policy.decide(currentBitrate: 2_500_000)
        XCTAssertEqual(decision?.bitrate, 16_000_000)
        XCTAssertEqual(decision?.isDrop, false)
    }

    func testAFastLineNeverClimbsPastTheTop() {
        let (policy, advance, position) = runningPolicy(top: 16_000_000, ceiling: 5_000_000)
        policy.takeOver()
        playHealthy(policy, advance, position, for: 80)
        XCTAssertTrue(policy.noteCheck(500_000_000, currentBitrate: 5_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 5_000_000)?.bitrate, 16_000_000)
    }

    func testAtTheTopThereIsNothingToClimbTo() {
        let (policy, advance, position) = runningPolicy(top: 16_000_000)
        playHealthy(policy, advance, position, for: 400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 16_000_000))
        XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
    }

    func testABlindClimbStopsAtTheTop() {
        let (policy, advance, position) = runningPolicy(top: 16_000_000, ceiling: 10_000_000, checks: false)
        policy.takeOver()
        playHealthy(policy, advance, position, for: 320)
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.bitrate, 16_000_000)
        policy.begin(inherited: true, ceiling: 16_000_000, powerCap: nil, top: 16_000_000)
        policy.noteOpened()
        playHealthy(policy, advance, position, for: 640)
        XCTAssertNil(policy.decide(currentBitrate: 16_000_000))
    }

    // MARK: The file's own picture at the top (2026-12-16)

    func testAutosTopCarriesTheFileWhereItIsHeavierThanTheRung() {
        let remux = source(bitrate: 40_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.autoTopCeiling(for: remux), 41_500_000)
        XCTAssertEqual(Quality.autoTopNeed(for: remux), 41_500_000)
    }

    func testALightFileIsCarriedByTheRungAsItIs() {
        let film = source(bitrate: 6_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.autoTopCeiling(for: film), 16_000_000)
        XCTAssertNil(Quality.autoTopNeed(for: film))
        XCTAssertEqual(Quality.autoTopCeiling(for: nil), 36_000_000, "no bitrate: the rung")
    }

    func testTheCeilingIsHeldUnderWhatAnEncoderTakes() {
        XCTAssertEqual(Quality.autoTopCeiling(for: source(bitrate: 300_000_000, width: 3840, height: 2160)),
                       Quality.copyCeilingLimit)
    }

    func testAutoOpensAHeavyFileAtTheTopOnlyOnALineThatCarriesIt() {
        let remux = source(bitrate: 40_000_000, width: 1920, height: 1080)
        XCTAssertEqual(Quality.autoFitting(100_000_000, source: remux), 16_000_000)
        // 40 Mbps carries 28: the 1440p rung, held to the top, which takes 41.5.
        XCTAssertEqual(Quality.autoFitting(40_000_000, source: remux), 10_000_000)
        XCTAssertEqual(Quality.autoFitting(3_000_000, source: remux), 2_500_000)
    }

    func testAClimbToAHeavyTopWaitsForALineThatCarriesIt() {
        let (policy, advance, position) = runningPolicy(top: 16_000_000, ceiling: 16_000_000)
        policy.begin(inherited: true, ceiling: 10_000_000, powerCap: nil, top: 16_000_000,
                     topNeed: 41_500_000, checks: true)
        playHealthy(policy, advance, position, for: 80)
        XCTAssertFalse(policy.noteCheck(50_000_000, currentBitrate: 10_000_000), "50 Mbps doesn't carry 41.5 with room")
        playHealthy(policy, advance, position, for: 400)
        // And then only on the longer test (`AutoHeavyTopTests`).
        XCTAssertFalse(policy.noteCheck(100_000_000, currentBitrate: 10_000_000))
        XCTAssertTrue(policy.noteSustainedCheck(100_000_000, currentBitrate: 10_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 10_000_000)?.bitrate, 16_000_000)
    }
}
