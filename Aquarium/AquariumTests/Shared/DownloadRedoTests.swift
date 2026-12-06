//  Downloading again. The Download menu of an item already waiting or
//  arriving offers the qualities again, under a warning, and a red Stop
//  Downloading: choosing a quality stops what was on its way and starts it
//  over at that rung (`DownloadManager.restart`).
//
//  Nobody is signed in, so the pump starts nothing and the queue stands where
//  it is put. See Support/DownloadHarness.swift.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadRedoTests: DownloadTestCase {
    func testAWaitingItemIsQueuedAgainAtTheNewQuality() throws {
        let a = newId(), b = newId()
        manager.enqueue(item: film(a, name: "A"), quality: original)
        manager.enqueue(item: film(b, name: "B"), quality: original)

        XCTAssertTrue(manager.restart(item: film(a, name: "A"), quality: p720))

        XCTAssertEqual(queued, [b, a], "one entry, behind what was waiting already")
        XCTAssertEqual(try XCTUnwrap(entry(a)).quality, p720.label)
        XCTAssertFalse(try XCTUnwrap(entry(a)).isRetry, "a fresh start, not a resume of the old rung")
    }

    func testARunningTransferIsStoppedAndItsPartGoes() async throws {
        let id = newId()
        seed(id, .downloading)
        let task = await adopt(id, received: 4_000, expected: 10_000)

        XCTAssertTrue(manager.restart(item: film(id), quality: p720))

        XCTAssertNil(manager.record(for: id), "what had come down at the old rung goes")
        assertFolderGone(id)
        XCTAssertEqual(queued, [id])
        XCTAssertEqual(entry(id)?.quality, p720.label)
        XCTAssertEqual(manager.transferState(of: id), .queued)
        XCTAssertNil(manager.liveProgress[id])

        // The old task's last word arrives afterwards. It is not an
        // interruption to pick back up: that would bring the old rung back.
        finish(task, with: cancelled)
        await letCallbacksLand()
        XCTAssertEqual(queued, [id], "still the one entry")
        XCTAssertEqual(entry(id)?.quality, p720.label)
        XCTAssertFalse(entry(id)?.isRetry ?? true)
    }

    func testAnEntryPutBackAfterAPauseStartsOverToo() throws {
        // Put back by a pause or a stall it has a record and part of a file.
        let id = newId()
        seed(id, .queued) { $0.receivedBytes = 2_000 }
        manager.retry(id)
        XCTAssertTrue(try XCTUnwrap(entry(id)).isRetry)

        XCTAssertTrue(manager.restart(item: film(id), quality: p720))

        XCTAssertNil(manager.record(for: id))
        XCTAssertEqual(queued, [id])
        XCTAssertEqual(entry(id)?.quality, p720.label)
        XCTAssertFalse(entry(id)?.isRetry ?? true)
    }

    func testNothingOnItsWayIsNotStarted() {
        let id = newId()
        XCTAssertFalse(manager.restart(item: film(id), quality: p720))
        XCTAssertTrue(queued.isEmpty, "the caller queues it the ordinary way")
    }

    func testAFinishedDownloadIsLeftAlone() {
        let id = newId()
        seed(id, .complete)
        XCTAssertFalse(manager.restart(item: film(id), quality: p720))
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        XCTAssertTrue(queued.isEmpty)
    }

    func testStopDownloadingTakesItAway() async {
        // The red Stop Downloading beside the qualities.
        let waiting = newId(), running = newId()
        manager.enqueue(item: film(waiting), quality: original)
        seed(running, .downloading)
        await adopt(running)

        manager.cancel(waiting)
        manager.cancel(running)

        XCTAssertFalse(manager.isQueuedOrRunning(waiting))
        XCTAssertFalse(manager.isQueuedOrRunning(running))
        XCTAssertNil(manager.record(for: running))
        assertFolderGone(running)
    }

    func testTheWarningSaysItStartsOver() {
        XCTAssertTrue(DownloadRedo.warning.contains("stops the current download"))
        XCTAssertTrue(DownloadRedo.warning.contains("again"))
        XCTAssertEqual(DownloadRedo.warning(episodes: 1),
                       "Choosing a quality stops the episode downloading now and downloads it again")
        XCTAssertEqual(DownloadRedo.warning(episodes: 3),
                       "Choosing a quality stops the 3 episodes downloading now and downloads them again")
    }

    // MARK: A season or a series

    /// Five episodes: 1 downloaded, 2 arriving, 3 and 4 waiting, 5 not asked for.
    private func aSeasonPartlyOnItsWay() async -> (ids: [String], items: [BaseItem], task: URLSessionDownloadTask) {
        let ids = (0..<5).map { _ in newId() }
        let items = ids.enumerated().map { episodeItem($0.element, number: $0.offset + 1) }
        seedEpisode(ids[0], .complete, number: 1)
        seedEpisode(ids[1], .downloading, number: 2)
        let task = await adopt(ids[1])
        manager.enqueue(items: [items[2], items[3]], quality: original)
        return (ids, items, task)
    }

    func testASeasonStartsOverAtTheNewQuality() async throws {
        let (ids, items, task) = await aSeasonPartlyOnItsWay()

        let result = manager.restart(items: items, quality: p720)

        XCTAssertEqual(result.restarted, 3, "the one arriving and the two waiting")
        XCTAssertEqual(result.queued, 1, "and the one not asked for yet")
        XCTAssertEqual(queued, Array(ids[1...]), "in episode order, the downloaded one left out")
        for id in ids[1...] {
            XCTAssertEqual(entry(id)?.quality, p720.label, id)
            XCTAssertFalse(entry(id)?.isRetry ?? true, id)
        }
        XCTAssertEqual(manager.record(for: ids[0])?.status, .complete, "the downloaded episode is left alone")
        XCTAssertNil(manager.record(for: ids[1]), "what had come down at the old rung goes")
        assertFolderGone(ids[1])

        finish(task, with: cancelled)
        await letCallbacksLand()
        XCTAssertEqual(queued, Array(ids[1...]), "the old transfer's cancel brings nothing back")
        XCTAssertEqual(entry(ids[1])?.quality, p720.label)
    }

    func testStopDownloadingASeasonStopsOnlyWhatIsOnItsWay() async throws {
        let (ids, items, _) = await aSeasonPartlyOnItsWay()
        let other = newId()
        manager.enqueue(item: film(other), quality: original)

        XCTAssertEqual(manager.stop(items: items), 3)

        XCTAssertEqual(queued, [other], "another title's download is not touched")
        XCTAssertEqual(manager.record(for: ids[0])?.status, .complete, "the downloaded episode stays")
        for id in ids[1...] { XCTAssertFalse(manager.isQueuedOrRunning(id), id) }
        XCTAssertNil(manager.record(for: ids[1]))
        XCTAssertEqual(manager.stop(items: items), 0, "nothing left to stop")
    }
}
#endif
