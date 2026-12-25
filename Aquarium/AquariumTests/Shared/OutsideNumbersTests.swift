//  Numbers that come from outside the app (a server, a file, someone else's
//  device) written out without stopping it: `Format.clock` and
//  `Format.whole` (Core/Formatting.swift, which the watch app compiles too).
//  Swift's `Int(_:)` stops the program on a number that is not one, or that
//  is too large to hold, and until 2026-12-23 `clock` only turned away the
//  first kind.

import XCTest
@testable import Aquarium

final class OutsideNumbersTests: XCTestCase {
    func testAnOrdinaryTimeReadsAsItDid() {
        XCTAssertEqual(Format.clock(0), "0:00")
        XCTAssertEqual(Format.clock(252), "4:12")
        XCTAssertEqual(Format.clock(3852.9), "1:04:12")
        XCTAssertEqual(Format.clock(130 * 3600 + 5), "130:00:05", "a very long audiobook")
    }

    /// 1e30 is finite: it passed the check there was and stopped the app at
    /// the conversion after it. A SharePlay message could carry one.
    func testATimeNoTitleHasReadsAsTheLongestThereIs() {
        let longest = Format.clock(Format.clockLimit)
        XCTAssertEqual(longest, "277777:46:40")
        XCTAssertEqual(Format.clock(1e30), longest)
        XCTAssertEqual(Format.clock(.greatestFiniteMagnitude), longest)
        XCTAssertEqual(Format.clock(Double(Int.max)), longest)
        XCTAssertEqual(Format.clock(.infinity), "0:00")
        XCTAssertEqual(Format.clock(-.infinity), "0:00")
        XCTAssertEqual(Format.clock(.nan), "0:00")
        XCTAssertEqual(Format.clock(-5), "0:00")
    }

    func testAWholeNumberFromAnyNumber() {
        XCTAssertEqual(Format.whole(12.9), 12)
        XCTAssertEqual(Format.whole(-12.9), -12, "cut short towards zero, as Int does")
        XCTAssertEqual(Format.whole(0), 0)
        XCTAssertEqual(Format.whole(.nan), 0)
        XCTAssertEqual(Format.whole(.infinity), 0)
        XCTAssertEqual(Format.whole(-.infinity), 0)
        XCTAssertEqual(Format.whole(1e30), Int(Format.wholeLimit))
        XCTAssertEqual(Format.whole(-1e30), -Int(Format.wholeLimit))
        XCTAssertEqual(Format.whole(Double(Int.max)), Int(Format.wholeLimit), "exactly the number Int cannot take")
    }
}
