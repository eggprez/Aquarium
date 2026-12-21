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
        XCTAssertEqual(grant.shown.last?.title, "Getting the next one ready")
        XCTAssertEqual(grant.shown.last?.done, 500)
        XCTAssertEqual(grant.shown.last?.total, 2000)
        continuation.update(["b": 0.25], streaming: true)
        XCTAssertEqual(grant.shown.last?.subtitle, "1 to go")
        XCTAssertEqual(grant.shown.last?.done, 1250)
        XCTAssertEqual(grant.ended, [])
        continuation.update([:], streaming: false)
        XCTAssertEqual(grant.ended, [true])
    }

    func testASilenceLongerThanUpdatesAreApartIsTheAppSuspended() {
        let start = Date()
        XCTAssertNil(DownloadContinuation.gap(from: nil, to: start))
        XCTAssertNil(DownloadContinuation.gap(from: start, to: start.addingTimeInterval(6)))
        XCTAssertEqual(DownloadContinuation.gap(from: start, to: start.addingTimeInterval(280)), 280)
    }

    func testWithNoStreamUnderWayItIsGivenBackBeforeTheSystemCallsItStuck() {
        let grant = Grant(), start = Date()
        continuation.appIsLeaving(["a": 0.9, "b": 0], streaming: true)
        answers[0](grant)
        continuation.update(["a": 0.95, "b": 0], streaming: true, begun: true, at: start)
        continuation.update(["b": 0], streaming: true, begun: false, at: start)
        continuation.update(["b": 0], streaming: true, begun: false, at: start.addingTimeInterval(12))
        XCTAssertEqual(grant.ended, [], "the next may be just beginning")
        continuation.update(["b": 0.01], streaming: true, begun: true, at: start.addingTimeInterval(14))
        continuation.update(["b": 0], streaming: true, begun: false, at: start.addingTimeInterval(16))
        XCTAssertEqual(grant.ended, [], "it did begin: counted afresh")
        continuation.update(["b": 0], streaming: true, begun: false, at: start.addingTimeInterval(32))
        XCTAssertEqual(grant.ended, [true])
        continuation.appIsLeaving(["b": 0], streaming: true)
        XCTAssertEqual(answers.count, 2, "and asked for again next time")
    }

    func testTheFirstStreamHasLongerToBegin() {
        let grant = Grant(), start = Date()
        continuation.appIsLeaving(["a": 0], streaming: true)
        answers[0](grant)
        continuation.update(["a": 0], streaming: true, begun: false, at: start)
        continuation.update(["a": 0], streaming: true, begun: false, at: start.addingTimeInterval(20))
        XCTAssertEqual(grant.ended, [], "a slow line")
        continuation.update(["a": 0], streaming: true, begun: false, at: start.addingTimeInterval(26))
        XCTAssertEqual(grant.ended, [true])
    }

    func testTheCardNamesWhatIsArrivingAndLeavesTheTotalsToTheSystems() {
        typealias Status = DownloadContinuationStatus
        func episode(_ n: Int, of show: String = "Abbott Elementary") -> Status.Arriving {
            .init(name: "Part \(n)", series: show, episode: n)
        }
        func words(_ s: Status) -> [String] { [s.title, s.subtitle] }
        XCTAssertEqual(words(Status(fractions: [0.5, 0.2, 0.1, 0, 0], finished: 1, now: [episode(8), episode(7), episode(9)])),
                       ["Abbott Elementary", "Episodes 7, 8 and 9 · 2 more next"])
        XCTAssertEqual(words(Status(fractions: [0.5], finished: 3, now: [episode(10)])),
                       ["Abbott Elementary", "Episode 10 · Last of the batch"])
        XCTAssertEqual(words(Status(fractions: [0.5, 0.1, 0], finished: 0, now: [episode(1), episode(1, of: "Severance")])),
                       ["Part 1 and 1 more", "1 more next"], "two shows")
        XCTAssertEqual(words(Status(fractions: [0.5, 0], finished: 0, now: [.init(name: "Dune", series: nil, episode: nil)])),
                       ["Dune", "1 more next"])
        XCTAssertEqual(words(Status(fractions: [0.5], finished: 0, now: [episode(7)])),
                       ["Getting it ready to watch", "Carries on while you’re away"], "the system's card has the title")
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
        XCTAssertEqual(grant.ended, [true], "the downloads carry on, so the card doesn't say failed")
        continuation.appIsLeaving(["a": 0.2], streaming: true)
        XCTAssertEqual(answers.count, 1)
        continuation.update([:], streaming: false)
        XCTAssertEqual(grant.ended, [true], "ended once only: a second time is a crash")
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
