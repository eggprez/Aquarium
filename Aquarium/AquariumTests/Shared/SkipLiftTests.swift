//  Skip Intro and Skip Credits keep to the scrubber (2026-12-31): a fixed
//  distance above its bar wherever the bar is, not a fixed height.

import XCTest
@testable import Aquarium

@MainActor
final class SkipLiftTests: XCTestCase {
    func testFollowsTheScrubber() {
        let low = PlayerMetrics.skipLift(scrubberLift: 90), high = PlayerMetrics.skipLift(scrubberLift: 200)
        XCTAssertEqual(low, 90 + PlayerMetrics.skipGap)
        XCTAssertEqual(high - low, 110)
    }

    func testClearsTheBarAndItsThumb() {
        let thing = max(PlayerMetrics.barHeight(scrubbing: false), PlayerMetrics.thumbSize(scrubbing: false))
        XCTAssertGreaterThan(PlayerMetrics.skipGap, thing / 2)
    }

    func testBeforeTheScrubberIsLaidOutItClearsTheControls() {
        XCTAssertEqual(PlayerMetrics.skipLift(scrubberLift: nil),
                       PlayerMetrics.overlayLift(controlsUp: true, live: false))
    }
}
