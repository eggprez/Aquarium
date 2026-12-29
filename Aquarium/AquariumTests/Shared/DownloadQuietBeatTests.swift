//  The place a playing download saves every ten seconds, kept from the
//  screens. Each save was a new `records` for everything that reads the list
//  (the page under the player, the status line, the player's own controls),
//  all worked out again, and a fade of the controls that fell on the save
//  stuttered: on the iPhone Duo, on downloaded copies only, "sometimes"
//  (measured 2026-12-28: 43 ms without a frame in a fade, two or three late
//  frames at every save). The save still happens; what these hold is who is
//  told, and when.
//  See Support/DownloadHarness.swift.

#if !os(tvOS)
import Observation
import XCTest
@testable import Aquarium

@MainActor
final class DownloadQuietBeatTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private let minute: Int64 = 600_000_000

    override func setUp() async throws {
        try await super.setUp()
        for path in ["/Sessions/Playing", "/Sessions/Playing/Progress", "/Sessions/Playing/Stopped"] {
            StubURLProtocol.stub(path, method: "POST", status: 204)
        }
    }

    private func film() -> String {
        let id = newId()
        seed(id, .complete) {
            $0.runTimeTicks = 100 * self.minute
            $0.ownerUserId = ClientStub.userId
        }
        return id
    }

    /// Whether a screen that reads the list is told it changed while `work`
    /// runs: what a view's body is to SwiftUI.
    private func screensAreTold(during work: () async -> Void) async -> Bool {
        let told = Told()
        withObservationTracking {
            _ = manager.records
        } onChange: {
            told.yes = true
        }
        await work()
        return told.yes
    }

    private final class Told: @unchecked Sendable {
        var yes = false
    }

    func testAPlayingBeatSavesThePlaceWithoutTellingTheScreens() async {
        let id = film()
        let revision = manager.recordsRevision
        let told = await screensAreTold {
            manager.noteProgress(itemId: id, positionSeconds: 60, quietly: true)
        }
        XCTAssertFalse(told, "the list is not announced as changed")
        XCTAssertEqual(manager.record(for: id)?.positionTicks, minute, "and yet the place is there for whoever asks")
        XCTAssertEqual(manager.records.first { $0.itemId == id }?.positionTicks, minute)
        XCTAssertEqual(manager.record(for: id)?.progressSynced, false)
        XCTAssertNotEqual(manager.recordsRevision, revision, "what is built from the list is built again when next asked")
    }

    func testThePlaceIsOnDiskAfterAQuietBeat() async throws {
        let id = film()
        manager.noteProgress(itemId: id, positionSeconds: 120, quietly: true)
        manager.flushPersisted()
        let meta = DownloadManager.folder(for: id).appendingPathComponent("meta.json")
        let kept = try JSONDecoder().decode(DownloadRecord.self, from: Data(contentsOf: meta))
        XCTAssertEqual(kept.positionTicks, 2 * minute, "a relaunch resumes from the last beat")
    }

    func testAnOrdinarySaveStillTellsTheScreens() async {
        let id = film()
        let told = await screensAreTold {
            manager.noteProgress(itemId: id, positionSeconds: 60)
        }
        XCTAssertTrue(told, "a pause, the end, a book's place: as before")
    }

    func testTheBeatThatFinishesATitleTellsTheScreens() async {
        // The page under the player shows a watched mark: that one is news.
        let id = film()
        let told = await screensAreTold {
            manager.noteProgress(itemId: id, positionSeconds: 99.5 * 60, quietly: true)
        }
        XCTAssertEqual(manager.record(for: id)?.played, true)
        XCTAssertTrue(told)
    }

    func testTheServersAnswerToAPlayingBeatIsQuietToo() async {
        let id = film()
        let sitting = OfflineProgress.Session(itemId: id)
        let told = await screensAreTold {
            manager.noteProgress(itemId: id, positionSeconds: 60, quietly: true)
            await OfflineProgress.push(sitting, paused: false, quietly: true)
        }
        XCTAssertTrue(sitting.started)
        XCTAssertEqual(manager.record(for: id)?.progressSynced, true, "marked as sent")
        XCTAssertFalse(told, "without a second new list a moment after the first")
    }

    func testAPauseAfterQuietBeatsTellsTheScreensEverything() async {
        let id = film()
        manager.noteProgress(itemId: id, positionSeconds: 60, quietly: true)
        manager.noteProgress(itemId: id, positionSeconds: 70, quietly: true)
        let told = await screensAreTold {
            manager.noteProgress(itemId: id, positionSeconds: 80)
        }
        XCTAssertTrue(told)
        XCTAssertEqual(manager.record(for: id)?.positionTicks, 80 * 10_000_000)
        XCTAssertEqual(manager.record(for: id)?.progressRevision, 3, "every beat counted")
    }
}
#endif
