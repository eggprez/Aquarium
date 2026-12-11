//  How far ahead of the picture a change of quality opens its new stream
//  (2026-12-10). It was a fixed twelve seconds: a new stream ready in four
//  was waited for another eight, and a step down made with six seconds of
//  read-ahead left had the old stream fetching six more over the very line
//  that had just slowed. It is now what the last one took to line up, kept
//  inside what the stream playing already holds.

import XCTest
@testable import Aquarium

@MainActor
final class HandoverLeadTests: XCTestCase {
    func testBeforeAnyHasBeenTimedItIsTenSeconds() {
        XCTAssertEqual(PlayerModel.handoverLead(runway: 40, lastLineUp: nil), 10)
    }

    func testItFollowsWhatTheLastOneTook() {
        XCTAssertEqual(PlayerModel.handoverLead(runway: 40, lastLineUp: 4.5), 6.5, accuracy: 0.001)
        XCTAssertEqual(PlayerModel.handoverLead(runway: 40, lastLineUp: 7), 9, accuracy: 0.001)
    }

    func testItIsNeverNearerThanFiveNorFurtherThanTwelveOnAFullBuffer() {
        XCTAssertEqual(PlayerModel.handoverLead(runway: 40, lastLineUp: 0.5), 5)
        XCTAssertEqual(PlayerModel.handoverLead(runway: 40, lastLineUp: 25), 12)
    }

    /// The old stream must reach the point on what it already holds.
    func testItStaysInsideTheReadAhead() {
        XCTAssertEqual(PlayerModel.handoverLead(runway: 9, lastLineUp: 10), 7)
        XCTAssertEqual(PlayerModel.handoverLead(runway: 7.5, lastLineUp: nil), 5.5)
    }

    /// A buffer all but gone still gives the server four seconds to start.
    func testAnEmptyingBufferStillAllowsFourSeconds() {
        XCTAssertEqual(PlayerModel.handoverLead(runway: 3, lastLineUp: nil), 4)
        XCTAssertEqual(PlayerModel.handoverLead(runway: 0.5, lastLineUp: 9), 4)
    }

    /// No read-ahead figure at all (an engine that reports none) is not an
    /// empty buffer.
    func testAnUnknownReadAheadIsNotAnEmptyOne() {
        XCTAssertEqual(PlayerModel.handoverLead(runway: 0, lastLineUp: nil), 10)
        XCTAssertEqual(PlayerModel.handoverLead(runway: -3, lastLineUp: 6), 8)
    }
}
