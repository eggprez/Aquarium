//  The quality-change indicator is a small signal meter (2026-12-16): a step
//  up arrives with two of four bars lit and lights the other two one by one;
//  a step down arrives with four and puts two out. It names the rung by its
//  short label, the one the Quality pill uses.

import XCTest
@testable import Aquarium

@MainActor
final class QualityMeterTests: XCTestCase {
    func testAStepUpLightsTheBarsOneByOne() {
        XCTAssertEqual((0...2).map { BitrateBadge.lit(at: $0, up: true) }, [2, 3, 4])
    }

    func testAStepDownPutsThemOutOneByOne() {
        XCTAssertEqual((0...2).map { BitrateBadge.lit(at: $0, up: false) }, [4, 3, 2])
    }

    func testTheMeterNamesTheRungAsThePillDoes() {
        XCTAssertEqual(Quality.shortLabel(for: 16_000_000), "1080p·16")
        XCTAssertEqual(Quality.shortLabel(for: 2_500_000), "480p")
    }
}

/// Auto transcodes a video-only file, and AVPlayer then lists one unnamed
/// sound track. The server's record says there is none, and the Audio card
/// says so (2026-12-16).
@MainActor
final class SilentFileTests: XCTestCase {
    private func source(_ types: [String]?) -> MediaSource {
        MediaSource(Container: "mp4", MediaStreams: types?.enumerated().map {
            MediaStream(Index: $0.offset, type: $0.element)
        })
    }

    func testAFileWithNoSoundStreamIsSilent() {
        XCTAssertTrue(PlayerModel.silentFile(source(["Video"])))
    }

    func testAFileWithSoundIsNot() {
        XCTAssertFalse(PlayerModel.silentFile(source(["Video", "Audio"])))
    }

    func testNothingKnownIsNotSilence() {
        XCTAssertFalse(PlayerModel.silentFile(source(nil)))
        XCTAssertFalse(PlayerModel.silentFile(source([])))
        XCTAssertFalse(PlayerModel.silentFile(nil))
    }
}
