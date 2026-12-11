//  A climb to a rung no smaller than the file goes to the file (2026-12-11).

import XCTest
@testable import Aquarium

final class ClimbTargetTests: XCTestCase {
    func testARungAtOrAboveTheFileIsTheOriginal() {
        XCTAssertNil(PlayerModel.climbTarget(5_000_000, sourceBitrate: 4_405_000))
        XCTAssertNil(PlayerModel.climbTarget(5_000_000, sourceBitrate: 5_000_000))
    }

    func testARungUnderTheFileIsKept() {
        XCTAssertEqual(PlayerModel.climbTarget(5_000_000, sourceBitrate: 15_600_000), 5_000_000)
    }

    func testWithNoSizeForTheFileTheRungIsKept() {
        XCTAssertEqual(PlayerModel.climbTarget(5_000_000, sourceBitrate: nil), 5_000_000)
        XCTAssertEqual(PlayerModel.climbTarget(5_000_000, sourceBitrate: 0), 5_000_000)
        XCTAssertNil(PlayerModel.climbTarget(nil, sourceBitrate: 4_405_000))
    }
}
