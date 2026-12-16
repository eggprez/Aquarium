//  The title-safe area a television page puts back by hand around everything
//  but its artwork (`Metrics.titleSafe`): Home's media bar and a title page's
//  picture run to the edges, the text and controls do not.

#if os(tvOS)
import XCTest
import SwiftUI
@testable import Aquarium

final class TVTitleSafeTests: TVUnitTestCase {
    func testZeroFromTheWindowStillKeepsTheTelevisionsMargins() {
        // The proxy inside an `ignoresSafeArea` reports zero as often as not.
        let safe = Metrics.titleSafe(EdgeInsets())
        XCTAssertEqual(safe.top, 60)
        XCTAssertEqual(safe.bottom, 60)
        XCTAssertEqual(safe.leading, 90)
        XCTAssertEqual(safe.trailing, 90)
    }

    func testALargerReportedInsetWins() {
        let safe = Metrics.titleSafe(EdgeInsets(top: 140, leading: 96, bottom: 20, trailing: 100))
        XCTAssertEqual(safe.top, 140)
        XCTAssertEqual(safe.leading, 96)
        XCTAssertEqual(safe.bottom, 60, "never under the overscan a TV may crop")
        XCTAssertEqual(safe.trailing, 100)
    }

    func testTheTopRowSitsInsideTheStripsBand() {
        // Home's mark and spinner are centred on the tab strip, which sits in
        // the top 160 points of a 1080-point screen.
        let middle = Metrics.tabStripRowTop + Metrics.tabStripRowHeight / 2
        XCTAssertGreaterThan(middle, 50)
        XCTAssertLessThan(middle, 120)
    }
}
#endif
