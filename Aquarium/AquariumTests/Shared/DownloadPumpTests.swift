//  The pump: which waiting download is started next, how many at once, and
//  what holds it — a pause, Wi-Fi only, one transcode at a time — and the
//  hand-off of the batch on the way to the background.
//
//  Signed in to the stub server, so the pump runs. Every download here is a
//  retry of a record that has no address of its own and no item kept for it,
//  which makes the pump's first step a question to the server
//  (`resolveThenStart`) — answered by `StubURLProtocol`, 404 unless stubbed.
//  So "started" is seen two ways without a transfer ever being made: the item
//  reads as downloading the instant its slot is taken, and the order of the
//  questions is the order of the starts.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadPumpTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private static let unknown = "Couldn't ask the server about this item"

    /// The items the pump has asked the server about, in order.
    private var lookups: [String] {
        StubURLProtocol.requests.compactMap { request in
            guard let path = request.url?.path, path.hasPrefix("/Items/") else { return nil }
            return String(path.dropFirst("/Items/".count))
        }
    }

    private func isDownloading(_ id: String) -> Bool { manager.transferState(of: id) == .downloading }
    private func isWaiting(_ id: String) -> Bool { manager.transferState(of: id) == .queued }

    /// Failed downloads, queued again front to back in the order given, with
    /// the queue held so that none starts until the test lets it.
    private func queueHeld(_ ids: [String], type: String = "Movie", quality: String = "Original quality") {
        manager.setPaused(true)
        for id in ids { seed(id, .error, type: type) { $0.quality = quality } }
        for id in ids.reversed() { manager.retry(id) }
    }

    /// Every one of these looked up, refused, and left as a failure.
    private func allAnswered(_ ids: [String], file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil("the server has answered for every item", file: file, line: line) {
            ids.allSatisfy { self.manager.record(for: $0)?.status == .error && self.manager.transferState(of: $0) == nil }
        }
    }

    // MARK: Order and number

    func testOneAtATimeInQueueOrder() async {
        let a = newId(), b = newId(), c = newId()
        queueHeld([a, b, c])
        XCTAssertEqual(queued, [a, b, c])
        XCTAssertTrue(lookups.isEmpty, "held: nothing has started")

        manager.setPaused(false)
        XCTAssertTrue(isDownloading(a))
        XCTAssertTrue(isWaiting(b))
        XCTAssertTrue(isWaiting(c))
        XCTAssertEqual(queued, [b, c], "the one that started has left the queue")
        XCTAssertEqual(manager.transfersToFinish, 3, "the one being looked up is counted, and once")

        await allAnswered([a, b, c])
        XCTAssertEqual(manager.transfersToFinish, 0, "failed, so not to finish")
        XCTAssertEqual(lookups, [a, b, c], "each started as the one before it ended, in the order they waited")
        XCTAssertTrue(queued.isEmpty)
    }

    func testOneCalledOffWhileBeingLookedUpIsNotCounted() async {
        let a = newId(), b = newId()
        queueHeld([a, b])
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(a))
        XCTAssertEqual(manager.transfersToFinish, 2)
        manager.cancel(a)
        XCTAssertTrue(isDownloading(b), "its slot goes to the next")
        XCTAssertEqual(manager.transfersToFinish, 1, "the one called off is not still to finish")
        await allAnswered([b])
    }

    func testOnePutBackByAChangeOfAccountWhileBeingLookedUpIsCountedOnce() {
        let a = newId(), b = newId()
        queueHeld([a, b])
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(a))
        manager.endSession(tokenEnds: false)
        XCTAssertEqual(Set(queued), [a, b], "back in the queue, with its lookup not yet answered")
        XCTAssertEqual(manager.transfersToFinish, 2, "in the queue and being looked up: one download")
    }

    func testAsManyAtOnceAsParallelDownloadsAllows() async {
        prefs.downloadConcurrency = 2
        let a = newId(), b = newId(), c = newId()
        queueHeld([a, b, c])
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(a))
        XCTAssertTrue(isDownloading(b))
        XCTAssertTrue(isWaiting(c), "the third waits for a slot")
        await allAnswered([a, b, c])
    }

    func testAnItemTheServerCannotDescribeIsAFailureWithARetryNotGone() async throws {
        let id = newId()
        queueHeld([id])
        manager.setPaused(false)
        await allAnswered([id])
        let rec = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(rec.errorMessage, Self.unknown)
        XCTAssertEqual(manager.tally.failed.map(\.itemId), [id])
        XCTAssertFalse(manager.isQueuedOrRunning(id), "its slot is given back")
    }

    func testARetryWaitingOutItsDelayDoesNotHoldUpTheQueue() async throws {
        // At the front of the queue, not yet due: what is behind it starts,
        // and it is not started early.
        manager.setPaused(true)
        let waiting = newId(), behind = newId()
        seed(waiting, .downloading) { $0.createdAt = Date().addingTimeInterval(-60) }
        let task = await adopt(waiting)
        seed(behind, .error)
        manager.retry(behind)
        finish(task, with: URLError(.networkConnectionLost))
        await waitUntil("the dropped transfer is put back") { self.queued == [waiting, behind] }
        XCTAssertFalse(try XCTUnwrap(entry(waiting)).isDue(at: Date()))

        manager.setPaused(false)
        XCTAssertTrue(isDownloading(behind))
        XCTAssertTrue(isWaiting(waiting))
        await allAnswered([behind])
        XCTAssertEqual(lookups, [behind])
        XCTAssertEqual(queued, [waiting], "still waiting out its delay")
    }

    func testAStaleEntryForSomethingThatHasLandedIsDropped() async {
        let id = newId()
        queueHeld([id])
        // It landed meanwhile, by a transfer the saved queue never heard of.
        seed(id, .complete)
        manager.setPaused(false)
        XCTAssertFalse(isDownloading(id), "not fetched a second time")
        XCTAssertTrue(queued.isEmpty)
        await letCallbacksLand()
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        XCTAssertTrue(lookups.isEmpty)
    }

    // MARK: One transcode at a time

    func testOneTranscodeAtATimeLetsSongsPast() async {
        prefs.downloadConcurrency = 3
        prefs.transcodeConcurrency = 1
        let first = newId(), second = newId(), track = newId()
        manager.setPaused(true)
        seed(first, .error, type: "Movie") { $0.quality = self.p720.label }
        seed(second, .error, type: "Episode") { $0.quality = self.p720.label }
        seed(track, .error, type: "Audio") { $0.quality = self.p720.label }
        for id in [track, second, first] { manager.retry(id) }
        XCTAssertEqual(queued, [first, second, track])

        manager.setPaused(false)
        XCTAssertTrue(isDownloading(first))
        XCTAssertTrue(isWaiting(second), "a second encode waits for the first")
        XCTAssertTrue(isDownloading(track), "a song is no encode, whatever rung it was queued at")
        await allAnswered([first, second, track])
        XCTAssertEqual(lookups.last, second, "started once the first transcode was out of the way")
    }

    func testTranscodesRunSideBySideWithNoLimitOfTheirOwn() async {
        prefs.downloadConcurrency = 3
        prefs.transcodeConcurrency = Preferences.maxDownloadConcurrency
        let first = newId(), second = newId()
        queueHeld([first, second], quality: p720.label)
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(first))
        XCTAssertTrue(isDownloading(second))
        await allAnswered([first, second])
    }

    func testTwoTranscodesAtATimeHoldTheThird() async {
        prefs.downloadConcurrency = 3
        prefs.transcodeConcurrency = 2
        let ids = (0..<3).map { _ in newId() }
        queueHeld(ids, quality: p720.label)
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(ids[0]))
        XCTAssertTrue(isDownloading(ids[1]))
        XCTAssertTrue(isWaiting(ids[2]), "two encodes are the most asked for")
        await allAnswered(ids)
    }

    func testTranscodesAtOnceNeverPassDownloadsAtOnce() {
        prefs.downloadConcurrency = 2
        prefs.transcodeConcurrency = 5
        XCTAssertEqual(prefs.transcodesAtOnce, 2)
        prefs.downloadConcurrency = 6
        XCTAssertEqual(prefs.transcodesAtOnce, 5)
    }

    /// The number took the place of a switch, "one at a time", 2026-12-12.
    func testTheOldSwitchBecomesANumber() throws {
        let name = "TranscodeConcurrencyTests"
        UserDefaults().removePersistentDomain(forName: name)
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        XCTAssertEqual(Preferences.storedTranscodeConcurrency(d), Preferences.maxDownloadConcurrency, "never set: no limit of its own")
        d.set(true, forKey: "downloads_one_transcode")
        XCTAssertEqual(Preferences.storedTranscodeConcurrency(d), 1)
        d.set(3, forKey: Preferences.transcodeConcurrencyKey)
        XCTAssertEqual(Preferences.storedTranscodeConcurrency(d), 3)
    }

    func testOriginalsAreNotHeldByTheTranscodeRule() async {
        prefs.downloadConcurrency = 3
        prefs.transcodeConcurrency = 1
        let first = newId(), second = newId()
        queueHeld([first, second], quality: "Original quality")
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(first))
        XCTAssertTrue(isDownloading(second))
        await allAnswered([first, second])
    }

    // MARK: Pause

    func testNothingStartsWhilePaused() async {
        manager.setPaused(true)
        let fresh = newId(), failed = newId()
        // A fresh asking has everything it needs to start at once; only the
        // pause is holding it.
        XCTAssertTrue(manager.enqueue(item: film(fresh), quality: original))
        seed(failed, .error)
        manager.retry(failed)
        manager.handOffBeforeBackground()
        await letCallbacksLand()
        XCTAssertEqual(queued, [failed, fresh])
        XCTAssertTrue(isWaiting(fresh))
        XCTAssertTrue(isWaiting(failed))
        XCTAssertNil(manager.record(for: fresh), "never started, so never recorded")
        XCTAssertTrue(lookups.isEmpty)
        XCTAssertEqual(manager.pausedNote, " · downloads are paused")
    }

    func testAnItemPausedWhileItWasBeingLookedUpWaitsAtTheHead() async {
        // A pause stops what has a task, and this had none yet: it used to
        // start under a page that said "Paused".
        let id = newId(), behind = newId()
        StubURLProtocol.stub("/Items/\(id)", json: #"{"Id":"\#(id)","Name":"Film","Type":"Movie"}"#)
        queueHeld([behind])
        manager.setPaused(false)   // `behind` takes the slot and is asked about…
        await allAnswered([behind])
        seed(id, .error)
        manager.retry(id)
        XCTAssertTrue(isDownloading(id))

        manager.setPaused(true)
        await waitUntil("the lookup comes back to a paused queue") { self.queued == [id] }
        XCTAssertTrue(isWaiting(id))
        XCTAssertEqual(manager.record(for: id)?.status, .queued, "neither started nor written off")
        XCTAssertEqual(lookups, [behind, id])
    }

    // MARK: Called off mid-lookup

    func testACancelDuringTheLookupStartsNothing() async {
        let id = newId()
        StubURLProtocol.stub("/Items/\(id)", json: #"{"Id":"\#(id)","Name":"Film","Type":"Movie"}"#)
        queueHeld([id])
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(id))

        manager.cancel(id)
        XCTAssertNil(manager.transferState(of: id))
        await waitUntil("the lookup is answered") { self.lookups == [id] }
        await letCallbacksLand()
        XCTAssertNil(manager.record(for: id), "not started, and not written off as a failure either")
        XCTAssertNil(manager.transferState(of: id))
        XCTAssertTrue(queued.isEmpty)
    }

    // What a sign-out or a switch of account does to the queue and to what
    // is in flight: DownloadAccountChangeTests.

    // MARK: Wi-Fi only

    func testWiFiOnlyHoldsEverythingOnCellularUntilWiFiIsBack() async {
        prefs.downloadsWiFiOnly = true
        manager.setRouteForTests(satisfied: true, cellularOnly: true)
        let a = newId(), b = newId()
        for id in [a, b] { seed(id, .error) }
        manager.retry(b)
        manager.retry(a)
        XCTAssertTrue(isWaiting(a), "nothing starts on cellular")
        XCTAssertTrue(isWaiting(b))
        manager.handOffBeforeBackground()
        XCTAssertEqual(queued, [a, b], "nor is the batch handed to the system")
        XCTAssertTrue(lookups.isEmpty)

        manager.setRouteForTests(satisfied: true, cellularOnly: false)
        XCTAssertTrue(isDownloading(a), "Wi-Fi back: the queue goes")
        await allAnswered([a, b])
        XCTAssertEqual(lookups, [a, b])
    }

    func testCellularIsARouteWithWiFiOnlyOff() async {
        prefs.downloadsWiFiOnly = false
        manager.setRouteForTests(satisfied: true, cellularOnly: true)
        let id = newId()
        seed(id, .error)
        manager.retry(id)
        XCTAssertTrue(isDownloading(id))
        await allAnswered([id])
    }

    func testAPathWithNoInternetDoesNotHoldTheQueue() async {
        // A server on the local network, reached with no way out to the
        // internet, reads as "unsatisfied" — and downloads from it have
        // always worked. Only Wi-Fi-only-on-cellular holds the queue.
        manager.setRouteForTests(satisfied: false, cellularOnly: false)
        let id = newId()
        seed(id, .error)
        manager.retry(id)
        XCTAssertTrue(isDownloading(id))
        await allAnswered([id])
    }

    func testTurningWiFiOnlyOffOnCellularStartsTheQueue() async {
        prefs.downloadsWiFiOnly = true
        manager.setRouteForTests(satisfied: true, cellularOnly: true)
        // The manager follows the setting a turn of the main actor later.
        await letCallbacksLand()
        let id = newId()
        seed(id, .error)
        manager.retry(id)
        XCTAssertTrue(isWaiting(id))

        prefs.downloadsWiFiOnly = false
        await allAnswered([id])
        XCTAssertEqual(lookups, [id])
    }

    // MARK: Handing the batch to the system

    func testHandOffStartsTheWholeBatchPastTheParallelLimit() async {
        // A file task started from the background waits for the foreground,
        // so on the way out everything waiting is started at once.
        let songs = (0..<8).map { _ in newId() }
        queueHeld(songs, type: "Audio")
        manager.setPaused(false)
        XCTAssertEqual(songs.filter(isDownloading).count, 1, "in front: Parallel downloads is one")
        XCTAssertEqual(queued.count, 7)

        manager.handOffBeforeBackground()
        XCTAssertTrue(queued.isEmpty, "the whole batch is in the system's hands")
        XCTAssertEqual(songs.filter(isDownloading).count, 8)
        await allAnswered(songs)
        XCTAssertEqual(Set(lookups), Set(songs))
        XCTAssertEqual(lookups.count, 8, "each started once")
    }

    func testHandOffStopsAtSixteen() async {
        let songs = (0..<20).map { _ in newId() }
        queueHeld(songs, type: "Audio")
        manager.setPaused(false)
        manager.handOffBeforeBackground()
        XCTAssertEqual(songs.filter(isDownloading).count, 17, "the one running and sixteen handed over")
        XCTAssertEqual(queued, Array(songs.suffix(3)), "the rest wait, still in order")
        await allAnswered(songs)
        XCTAssertEqual(lookups.count, 20)
    }

    func testHandOffHandsOverTranscodesPastTheirLimit() async {
        // Held back, the second was started from behind when the first
        // landed, and sat at 0% until the app was opened.
        prefs.transcodeConcurrency = 1
        let films = (0..<4).map { _ in newId() }, songs = (0..<3).map { _ in newId() }
        manager.setPaused(true)
        for id in films { seed(id, .error, type: "Movie") { $0.quality = self.p720.label } }
        for id in songs { seed(id, .error, type: "Audio") }
        for id in (films + songs).reversed() { manager.retry(id) }
        manager.setPaused(false)
        XCTAssertEqual(films.filter(isDownloading), [films[0]])

        manager.handOffBeforeBackground()
        XCTAssertEqual(films.filter(isDownloading), films)
        XCTAssertEqual(songs.filter(isDownloading), songs, "files all go")
        XCTAssertTrue(queued.isEmpty)
        await allAnswered(films + songs)
    }

    func testHandOffHoldsBackNoOriginalQualityVideo() async {
        // One the server has to rewrap is a job there too, but held back it
        // would be started from behind, where a stream sits at nothing until
        // the app is opened.
        let episodes = (0..<5).map { _ in newId() }
        queueHeld(episodes, type: "Episode")
        manager.setPaused(false)
        manager.handOffBeforeBackground()
        XCTAssertEqual(episodes.filter(isDownloading), episodes)
        await allAnswered(episodes)
    }

    func testAQuickLookAwayPutsTranscodesStillBeingLookedUpBack() async {
        prefs.transcodeConcurrency = 1
        let films = (0..<3).map { _ in newId() }
        for id in films {
            StubURLProtocol.stub("/Items/\(id)", json: #"{"Id":"\#(id)","Name":"Film","Type":"Movie"}"#)
        }
        queueHeld(films, quality: p720.label)
        manager.setPaused(false)
        manager.handOffBeforeBackground()
        XCTAssertEqual(films.filter(isDownloading), films)
        manager.bringBackWaitingTranscodes()
        await waitUntil("all three are answered") { Set(self.lookups) == Set(films) }
        // The one let through has no server to fetch from, and on a busy Mac
        // has already failed and gone back to try again.
        await waitUntil("two are back in the queue") { self.queued.count >= 2 }
        XCTAssertLessThanOrEqual(films.filter(isDownloading).count, 1, "one at a time again")
        XCTAssertEqual(films.filter { isDownloading($0) || isWaiting($0) }.count, 3, "and none lost")
    }

    func testATranscodeMadeAgainForAFaultIsNotHandedOver() async {
        prefs.transcodeConcurrency = 1
        let films = (0..<3).map { _ in newId() }
        manager.setPaused(true)
        for id in films {
            seed(id, .error, type: "Movie") {
                $0.quality = self.p720.label
                if id == films[1] { $0.fetchedAgain = true }
            }
        }
        for id in films.reversed() { manager.retry(id) }
        manager.setPaused(false)
        manager.handOffBeforeBackground()
        XCTAssertEqual(films.filter(isDownloading), [films[0], films[2]])
        XCTAssertEqual(queued, [films[1]], "it runs in front, where its encode is looked after")
        await allAnswered(films)
    }

    func testHandOffTakesSongsAndTranscodesTogether() async {
        prefs.transcodeConcurrency = 1
        prefs.downloadConcurrency = 2
        let films = (0..<4).map { _ in newId() }, songs = (0..<3).map { _ in newId() }
        manager.setPaused(true)
        for id in films { seed(id, .error, type: "Movie") { $0.quality = self.p720.label } }
        for id in songs { seed(id, .error, type: "Audio") }
        for id in (songs + films).reversed() { manager.retry(id) }
        manager.setPaused(false)
        XCTAssertEqual(songs.filter(isDownloading).count, 2)

        manager.handOffBeforeBackground()
        XCTAssertEqual(films.filter(isDownloading).count, 4)
        XCTAssertEqual(songs.filter(isDownloading).count, 3)
        XCTAssertTrue(queued.isEmpty)
        await allAnswered(films + songs)
    }

    func testHandOffLeavesARetryToWaitOutItsDelay() async throws {
        let waiting = newId(), song = newId()
        manager.setPaused(true)
        seed(waiting, .downloading, type: "Audio")
        let task = await adopt(waiting)
        finish(task, with: URLError(.timedOut))
        await waitUntil("the timed-out transfer is put back") { self.queued == [waiting] }
        seed(song, .error, type: "Audio")
        manager.retry(song)
        manager.setPaused(false)
        XCTAssertTrue(isDownloading(song))

        manager.handOffBeforeBackground()
        XCTAssertEqual(queued, [waiting], "not due, so not started early")
        await allAnswered([song])
    }

    /// A transfer the server turns away with a 401, asked for under
    /// `authorization`, with resume data behind it and `next` waiting.
    private func turnAway(_ id: String, askedAs authorization: String, next: String) async throws -> URL {
        queueHeld([next])
        // Asked for before the one that waits, as one already running was.
        seed(id, .downloading) {
            $0.fileName = "Film.mp4"
            $0.createdAt = $0.createdAt.addingTimeInterval(-60)
        }
        let resume = DownloadManager.folder(for: id).appendingPathComponent("resume.data")
        try Data("old request".utf8).write(to: resume)
        StubURLProtocol.stub("/files/\(id)", status: 401, json: "{}")
        var request = URLRequest(url: URL(string: Self.host + "/files/\(id)")!)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let task = Self.session.downloadTask(with: request)
        task.taskDescription = id
        task.resume()
        await waitUntil("the 401 is dealt with") { self.queued.contains(id) }
        return resume
    }

    /// The account signed in again since the transfer began: its resume data
    /// asks under the sign-in that was replaced. Started over at once, ahead
    /// of what waits, and no try used up.
    func testATransferAskedForUnderAReplacedSignInStartsOverAtOnceInItsPlace() async throws {
        let id = newId(), next = newId()
        let resume = try await turnAway(id, askedAs: "MediaBrowser Token=\"replaced\"", next: next)
        XCTAssertEqual(queued, [id, next])
        XCTAssertEqual(manager.record(for: id)?.autoRetries, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: resume.path), "the old request would be made again")

        manager.setPaused(false)
        XCTAssertTrue(isDownloading(id), "it kept its place")
        XCTAssertTrue(isWaiting(next))
        await allAnswered([id, next])
    }

    func testATransferTurnedAwayUnderThePresentSignInIsATry() async throws {
        let id = newId(), next = newId()
        let present = try XCTUnwrap(JellyfinClient.shared.authHeaders()["Authorization"])
        _ = try await turnAway(id, askedAs: present, next: next)
        XCTAssertEqual(manager.record(for: id)?.autoRetries, 1)
        XCTAssertEqual(manager.record(for: id)?.errorMessage, "Server answered 401 — trying again")

        manager.setPaused(false)
        XCTAssertTrue(isDownloading(next), "the one turned away waits first")
        await allAnswered([next])
    }

    func testHandOffWithNothingWaitingDoesNothing() async {
        manager.handOffBeforeBackground()
        XCTAssertTrue(queued.isEmpty)
        XCTAssertTrue(lookups.isEmpty)
    }
}
#endif
