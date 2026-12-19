//  The time asked for behind while a stream is arriving: when it is asked
//  for, what the card is told, and what a refusal or its loss leads to. The
//  system's half can't be run in a test; `MANUAL.md` has it.

#if os(iOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadContinuationTests: DownloadTestCase {
    private final class Grant: DownloadContinuationGrant {
        var shown: [DownloadContinuationStatus] = []
        var ended: [Bool] = []
        func show(_ status: DownloadContinuationStatus) { shown.append(status) }
        func end(success: Bool) { ended.append(success) }
    }

    private var answers: [@MainActor (DownloadContinuationGrant?) -> Void] = []
    private var takeAway: (@MainActor () -> Void)?
    private lazy var continuation = DownloadContinuation(ask: { [unowned self] _, answer, takenAway in
        answers.append(answer)
        takeAway = takenAway
    })

    func testNothingIsAskedForWithoutAStream() {
        continuation.appIsLeaving([:], streaming: false)
        continuation.appIsLeaving(["song": 0.5], streaming: false)
        XCTAssertTrue(answers.isEmpty, "the system carries a file by itself")
    }

    func testTheCardFollowsTheDownloadsAndGoesWhenTheyAreDone() {
        let grant = Grant()
        continuation.appIsLeaving(["a": 0.5, "b": 0], streaming: true)
        answers[0](grant)
        XCTAssertEqual(grant.shown.last?.title, "Downloading 2 items")
        XCTAssertEqual(grant.shown.last?.done, 500)
        XCTAssertEqual(grant.shown.last?.total, 2000)
        continuation.update(["b": 0.25], streaming: true)
        XCTAssertEqual(grant.shown.last?.subtitle, "1 of 2 done")
        XCTAssertEqual(grant.shown.last?.done, 1250)
        XCTAssertEqual(grant.ended, [])
        continuation.update([:], streaming: false)
        XCTAssertEqual(grant.ended, [true])
    }

    func testLeavingAgainWhileItRunsAsksForNothingMore() {
        let grant = Grant()
        continuation.appIsLeaving(["a": 0], streaming: true)
        continuation.appIsLeaving(["a": 0], streaming: true)
        answers[0](grant)
        continuation.appIsLeaving(["a": 0.1], streaming: true)
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(grant.ended, [])
    }

    func testTakenAwayItIsNotAskedForAgainUntilTheseAreDone() {
        let grant = Grant()
        continuation.appIsLeaving(["a": 0], streaming: true)
        answers[0](grant)
        takeAway?()
        XCTAssertEqual(grant.ended, [false])
        continuation.appIsLeaving(["a": 0.2], streaming: true)
        XCTAssertEqual(answers.count, 1)
        continuation.update([:], streaming: false)
        XCTAssertEqual(grant.ended, [false], "ended once only: a second time is a crash")
        continuation.appIsLeaving(["b": 0], streaming: true)
        XCTAssertEqual(answers.count, 2)
    }

    func testRefusedItIsAskedForTheNextTime() {
        continuation.appIsLeaving(["a": 0], streaming: true)
        answers[0](nil)
        continuation.update(["a": 0.1], streaming: true)
        continuation.appIsLeaving(["a": 0.2], streaming: true)
        XCTAssertEqual(answers.count, 2)
    }

    func testGrantedAfterEverythingLandedItIsGivenStraightBack() {
        let grant = Grant()
        continuation.appIsLeaving(["a": 0.9], streaming: true)
        continuation.update([:], streaming: false)
        answers[0](grant)
        XCTAssertEqual(grant.ended, [true])
    }

    func testTheManagerAsksForAStreamAndNotForAFile() async {
        let film = newId(), stream = newId()
        seed(film, .downloading)
        await adopt(film)
        manager.stayAwakeForStreams(continuation)
        XCTAssertTrue(answers.isEmpty)
        seed(stream, .downloading) { $0.transport = .hls }
        await adopt(stream)
        manager.stayAwakeForStreams(continuation)
        XCTAssertEqual(answers.count, 1)
    }

    func testTheIdentifierIsPermitted() {
        // Not in the Info.plist, the time is never granted and nothing says so.
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        XCTAssertEqual(permitted?.contains(DownloadContinuation.identifierPrefix + ".*"), true)
    }
}
#endif
