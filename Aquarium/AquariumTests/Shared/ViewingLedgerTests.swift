//  One start and one stop a viewing (Player/ViewingLedger.swift). The
//  player sends a start, progress or stopped report only as the ledger says;
//  these are the rules it says them by.

import XCTest
@testable import Aquarium

final class ViewingLedgerTests: XCTestCase {
    func testFirstStreamStartsTheViewing() {
        var ledger = ViewingLedger()
        XCTAssertEqual(ledger.streamOpened(itemId: "film", continuesViewing: false), .start)
        XCTAssertTrue(ledger.continues("film"))
        XCTAssertFalse(ledger.continues("other"))
    }

    /// Quality, track, recovery, an Auto move: progress, never another start.
    func testReopenOfTheSameTitleIsProgress() {
        var ledger = ViewingLedger()
        _ = ledger.streamOpened(itemId: "film", continuesViewing: false)
        for _ in 0..<4 {
            XCTAssertEqual(ledger.streamOpened(itemId: "film", continuesViewing: ledger.continues("film")), .progress)
        }
    }

    /// The bug: the player closing, the screen going, the next episode and a
    /// failed open could each send their own stopped report.
    func testCloseSaysYesOnce() {
        var ledger = ViewingLedger()
        _ = ledger.streamOpened(itemId: "film", continuesViewing: false)
        XCTAssertTrue(ledger.close())
        XCTAssertFalse(ledger.close())
        XCTAssertFalse(ledger.close())
        XCTAssertFalse(ledger.isOpen)
    }

    /// Nothing started, nothing to stop: a player closed while its first
    /// stream was still opening.
    func testNothingToCloseBeforeAStart() {
        var ledger = ViewingLedger()
        XCTAssertFalse(ledger.close())
    }

    /// Tangled, 2026-12-11: a reopen that failed sent a stopped report, the
    /// next reopen reported progress, and the film ended with one start and
    /// three stops. The failed reopen leaves the viewing open; the one stop
    /// comes when the player closes.
    func testAFailedReopenLeavesTheViewingOpen() {
        var ledger = ViewingLedger()
        _ = ledger.streamOpened(itemId: "film", continuesViewing: false)
        // The failure path closes only when the open was not continuing
        // this viewing — here it was, so it doesn't call `close`.
        XCTAssertTrue(ledger.continues("film"))
        XCTAssertEqual(ledger.streamOpened(itemId: "film", continuesViewing: true), .progress)
        XCTAssertTrue(ledger.close())
        XCTAssertFalse(ledger.close())
    }

    /// A stop sent, then the same title played again: a new viewing, so a
    /// start, not progress.
    func testAfterAStopTheSameTitleStartsAgain() {
        var ledger = ViewingLedger()
        _ = ledger.streamOpened(itemId: "film", continuesViewing: false)
        XCTAssertTrue(ledger.close())
        XCTAssertEqual(ledger.streamOpened(itemId: "film", continuesViewing: true), .start)
    }

    /// The next episode: the one finished is closed (one stop), the next is
    /// a start of its own.
    func testNextTitleIsItsOwnViewing() {
        var ledger = ViewingLedger()
        _ = ledger.streamOpened(itemId: "e1", continuesViewing: false)
        XCTAssertTrue(ledger.close())
        XCTAssertEqual(ledger.streamOpened(itemId: "e2", continuesViewing: false), .start)
        XCTAssertFalse(ledger.continues("e1"))
    }
}
