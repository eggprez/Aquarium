//  Downloads put through everything that can go wrong with one: the server
//  going away and coming back, refusing pieces, a slow line, the app killed
//  or sent away, Pause and Resume hammered, a delete or a play in the middle
//  of the fixing, several at once, and copies broken the moment they land
//  (`TestLaunch.downloadDamage`). Every test ends with the title on the device
//  and nothing failed, waiting or being fixed.
//
//  Whole means whole: `settles` has the app read the finished package afresh
//  and asks for its verdict, and after a run every package the simulator
//  holds is read through on the Mac as well (MANUAL.md, "Stress run").
//
//  All through the switch proxy (PhoneProxySupport.swift), slowed to 3 Mbps
//  for the media so a transfer — and the fixing after it — lasts long enough
//  to be interfered with.

#if os(iOS)
import XCTest

final class PhoneDownloadStressTests: PhoneProxyTestCase {
    private static let film = "film.h264_hi10_mkv"
    private static let converted = "480p · 2 Mbps (transcoded)"
    /// What the media requests' first lines carry: the stream's segments and
    /// a plain file's transfer.
    private static let media = "hls1"

    private var arguments: [String] = []
    private var proxied: [String: String] { [TestLaunch.serverEnv: PhoneProxy.server] }

    // MARK: Helpers

    private func start(damage: String? = nil, slow: Bool = true, matching: String = PhoneDownloadStressTests.media) {
        arguments = damage.map { ["-" + TestLaunch.downloadDamage, $0] } ?? []
        if slow { PhoneProxy.slow(3_000_000, matching: matching) }
        launch(arguments: arguments, environment: proxied)
        app.element(TestID.Home.root).waitToExist(90)
    }

    /// Killed, as iOS kills an app, and opened again with what it had.
    private func killAndReopen() {
        app.terminate()
        sleep(2)
        launch(reset: false, arguments: arguments, environment: proxied)
        app.element(TestID.Home.root).waitToExist(90)
        openDownloads()
    }

    private func film(_ quality: String = PhoneDownloadStressTests.converted) throws -> Fixtures.Item {
        let item = try queueFilm(Self.film, quality: quality)
        openDownloads()
        return item
    }

    /// Under way: the bar has moved off nothing.
    private func underWay(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let status = any(TestID.Downloads.transferStatus(id))
        status.waitToExist(120, file: file, line: line)
        XCTAssertTrue(eventually(timeout: 120) {
            let text = status.exists ? status.label : ""
            return text.contains("%") && !text.hasPrefix("0%")
        }, "never got going: \(status.exists ? status.label : "gone")", file: file, line: line)
    }

    /// The step its row is on, once it says so.
    @discardableResult
    private func fixing(_ id: String, timeout: TimeInterval = 240, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let status = any(TestID.Downloads.finishingStatus(id))
        let seen = eventually(timeout: timeout) { status.exists && status.label.hasPrefix("Fixing") }
        XCTAssertTrue(seen, "never seen fixing", file: file, line: line)
        return seen
    }

    private func gone(_ id: String) -> Bool {
        !app.element(TestID.Downloads.transfer(id)).exists && !app.element(TestID.Downloads.queued(id)).exists
            && !app.element(TestID.Downloads.finishing(id)).exists
    }

    /// On the device, and nothing about it failed, waiting or being fixed.
    private func settles(_ id: String, card: String? = nil, within timeout: TimeInterval = 420, inPieces: Bool = true,
                         file: StaticString = #filePath, line: UInt = #line) {
        let tile = any(card ?? TestID.Downloads.filmCard(id))
        let done = eventually(timeout: timeout) {
            XCTAssertFalse(self.app.element(TestID.Downloads.failed(id)).exists,
                           "failed: \(self.any(TestID.Downloads.failedMessage(id)).label)", file: file, line: line)
            return tile.exists && self.gone(id)
        }
        XCTAssertTrue(done, "not settled on the device", file: file, line: line)
        // And it stays so: nothing comes back for another go.
        XCTAssertFalse(eventually(timeout: 8) { !self.gone(id) }, "came back after settling", file: file, line: line)
        XCTAssertFalse(app.element(TestID.Downloads.failed(id)).exists, file: file, line: line)
        // A row gone is not a file put right: the app reads it afresh. A
        // plain file has no pieces to read.
        guard inPieces else { return }
        let verdicts = any(TestID.Downloads.verdicts)
        XCTAssertTrue(eventually(timeout: 60) { verdicts.exists && verdicts.label.contains("\(id)=whole") },
                      "not whole: \(verdicts.exists ? verdicts.label : "nothing said")", file: file, line: line)
    }

    /// Whether it was downloaded again from the start at any point.
    private func watchForRemake(_ id: String) -> () -> Bool {
        // Asked in one question: a note read after it was found can be gone.
        let note = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label BEGINSWITH %@", TestID.Downloads.transferNote(id), "Part of the first copy"
        )).firstMatch
        var seen = false
        return {
            if note.exists { seen = true }
            return seen
        }
    }

    // MARK: The network and the server

    /// 1. The server goes away part-way and comes back.
    func testServerGoneMidDownloadThenBack() throws {
        start()
        let item = try film()
        underWay(item.id)
        PhoneProxy.cut()
        sleep(10)
        PhoneProxy.restore()
        settles(item.id)
    }

    /// 2. Away and back every few seconds, five times over.
    func testServerFlappingMidDownload() throws {
        start()
        let item = try film()
        underWay(item.id)
        for _ in 0..<5 {
            PhoneProxy.cut()
            sleep(3)
            PhoneProxy.restore()
            sleep(4)
        }
        settles(item.id)
    }

    /// 3. The server refuses pieces for a while, then sends them again.
    func testPiecesRefusedForAWhile() throws {
        start()
        let item = try film()
        underWay(item.id)
        PhoneProxy.fail(Self.media, status: 503)
        sleep(12)
        PhoneProxy.stopFailing()
        settles(item.id)
    }

    /// 5. The server's encode dies part-way, more than once: the QA
    /// server's ten-minute 1080p episode (no fixture converts for long: a
    /// rung above its source is the original file), its ffmpeg killed on the
    /// Mac three times while the test waits (MANUAL.md, "Stress run"). What
    /// each death leaves short is mended a piece at a time.
    func testEncodeKilledOnTheServer() throws {
        let episode = (id: "723e262c08c0209dc7fff61b2ac2972d", name: "QA Show - S01E04", series: "9435988df328cd5661ac09f1b90304b5")
        start(slow: false)
        openTitle(episode.id, searching: episode.name)
        app.button(TestID.Detail.download).tapNow(20)
        any(TestID.Detail.downloadQuality(Self.converted)).tapNow(10)
        acceptSpacePrompt()
        openDownloads()
        underWay(episode.id)
        settles(episode.id, card: TestID.Downloads.showCard(episode.series), within: 900)
    }

    /// 6. The server goes away in the middle of the fixing and comes back:
    /// shown waiting all the while, asked for again by itself, and the page
    /// they were on is where they still are.
    func testServerGoneWhileFixing() throws {
        start(damage: "drop:3,drop:6")
        let item = try film()
        guard fixing(item.id) else { return }
        PhoneProxy.cut()
        // Not gone, as though done: waiting, until it is whole.
        let status = any(TestID.Downloads.finishingStatus(item.id))
        XCTAssertTrue(eventually(timeout: 30) { status.exists && status.label.hasSuffix("waiting for the server") },
                      "not shown waiting: \(status.exists ? status.label : "gone")")
        attachScreenshot("waiting for the server")
        sleep(8)
        XCTAssertTrue(status.exists, "the row went while parts were still missing")
        PhoneProxy.restore()
        // The fixing found the server gone, so the app went offline, which
        // shows Downloads anyway; back online they are left where they were.
        XCTAssertTrue(eventually(timeout: 90) { self.app.tabBars.buttons["Home"].exists }, "never back online")
        XCTAssertTrue(app.element(TestID.Downloads.root).waitForExistence(timeout: 10),
                      "back online, no longer on Downloads")
        settles(item.id)
    }

    // MARK: The app

    /// 7. Killed part-way and opened again.
    func testKilledMidDownload() throws {
        start()
        let item = try film()
        underWay(item.id)
        killAndReopen()
        settles(item.id)
    }

    /// 8. Sent away part-way and brought back. (This simulator is paired
    /// with a watch, which has iOS kill a suspended app: a hard version.)
    func testSentAwayMidDownload() throws {
        start()
        let item = try film()
        underWay(item.id)
        XCUIDevice.shared.press(.home)
        sleep(15)
        app.activate()
        openDownloads()
        settles(item.id)
    }

    /// 9. Killed in the middle of the fixing, and opened again: the fixing
    /// is picked up and finished.
    func testKilledWhileFixing() throws {
        start(damage: "drop:3,cut:6")
        let item = try film()
        guard fixing(item.id) else { return }
        killAndReopen()
        settles(item.id)
    }

    /// 10. Pause and Resume, ten times in a row.
    func testPauseAndResumeHammered() throws {
        start()
        let item = try film()
        underWay(item.id)
        let pause = any(TestID.Downloads.pause)
        for _ in 0..<10 {
            pause.tapNow(10)
            usleep(400_000)
        }
        // An even number: running again. Made sure of.
        if eventually(timeout: 3, { pause.label.contains("Resume") }) { pause.tapNow(5) }
        settles(item.id)
    }

    /// 11. Cancelled part-way, then asked for again.
    func testCancelledThenDownloadedAgain() throws {
        start()
        var item = try film()
        underWay(item.id)
        any(TestID.Downloads.transferCancel(item.id)).tapNow(10)
        XCTAssertTrue(eventually(timeout: 20) { self.gone(item.id) })
        item = try film()
        settles(item.id)
    }

    /// 12. Deleted in the middle of the fixing: gone, and stays gone.
    func testDeletedWhileFixing() throws {
        start(damage: "drop:3,drop:6")
        let item = try film()
        guard fixing(item.id) else { return }
        let card = any(TestID.Downloads.filmCard(item.id))
        card.press(forDuration: 1.2)
        any(TestID.Downloads.filmCardDelete(item.id)).tapNow(10)
        let confirm = any(TestID.Downloads.deletionConfirm)
        if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        XCTAssertTrue(card.waitToVanish(20))
        XCTAssertTrue(eventually(timeout: 20) { self.gone(item.id) }, "still listed after delete")
        XCTAssertFalse(eventually(timeout: 20) { card.exists || !self.gone(item.id) }, "came back after delete")
    }

    /// 13. Played in the middle of the fixing. The fixing stands aside for
    /// the player and is finished once it closes.
    func testPlayedWhileFixing() throws {
        start(damage: "drop:3,drop:6,drop:8")
        let item = try film()
        guard fixing(item.id) else { return }
        let card = any(TestID.Downloads.filmCard(item.id))
        card.press(forDuration: 1.2)
        any(TestID.Downloads.filmCardPlay(item.id)).tapNow(10)
        app.element(TestID.Player.root).waitToExist(30)
        sleep(6)
        closePlayer()
        openDownloads()
        settles(item.id)
    }

    /// 14. A season, three at a time, with the server going away twice.
    func testSeasonThreeAtOnceWithTheServerGoing() throws {
        start()
        openDownloads()
        any(TestID.Downloads.concurrency(3)).tapNow(10)
        let show = try Fixtures.require().item("show.short")
        let season = try XCTUnwrap(PhoneFixtures.season("show.short", 1))
        let episodes = (1...4).compactMap { PhoneFixtures.episode("show.short", season: 1, number: $0) }
        XCTAssertEqual(episodes.count, 4)
        queueSeasons(of: show, seasonIds: [season], quality: Self.converted)
        openDownloads()
        underWay(episodes[0])
        for _ in 0..<2 {
            PhoneProxy.cut()
            sleep(6)
            PhoneProxy.restore()
            sleep(10)
        }
        for id in episodes { settles(id, card: TestID.Downloads.showCard(show.id)) }
    }

    /// 15. A plain file, cut off and the app killed part-way: the twenty-
    /// minute MP4, which iOS can keep as it is (148 MB, at 8 Mbps). The Hi10
    /// film's original comes as a rewrapped stream, not a file.
    func testPlainFileKilledAndDisconnected() throws {
        arguments = []
        PhoneProxy.slow(8_000_000, matching: "/Download")
        launch(arguments: arguments, environment: proxied)
        app.element(TestID.Home.root).waitToExist(90)
        let item = try queueFilm("film.long_direct", quality: "Original quality")
        openDownloads()
        underWay(item.id)
        PhoneProxy.cut()
        sleep(5)
        PhoneProxy.restore()
        killAndReopen()
        settles(item.id, within: 600, inPieces: false)
    }

    // MARK: Damaged arrivals

    /// 16. Cut off, never saved and out of place, all in one: fixed a piece
    /// at a time, and never downloaded again from the start.
    func testDamagedArrivalIsFixedPieceByPiece() throws {
        start(damage: "cut:2,drop:4,move:8")
        let item = try film()
        let remade = watchForRemake(item.id)
        guard fixing(item.id) else { return }
        settles(item.id)
        XCTAssertFalse(remade(), "downloaded again from the start")
    }

    /// 17. A stretch no piece is named for: downloaded again, once.
    func testAStretchNothingIsNamedForIsDownloadedAgainOnce() throws {
        start(damage: "unlist:5")
        let item = try film()
        let remade = watchForRemake(item.id)
        XCTAssertTrue(eventually(timeout: 300) { remade() }, "not downloaded again")
        settles(item.id)
    }

    /// 18. Damaged, then the server goes away and the app is killed in the
    /// middle of the fixing.
    func testDamagedThenCutAndKilledWhileFixing() throws {
        start(damage: "cut:2,drop:4,move:8")
        let item = try film()
        let remade = watchForRemake(item.id)
        guard fixing(item.id) else { return }
        PhoneProxy.cut()
        sleep(4)
        app.terminate()
        PhoneProxy.restore()
        sleep(2)
        launch(reset: false, arguments: arguments, environment: proxied)
        app.element(TestID.Home.root).waitToExist(90)
        openDownloads()
        settles(item.id)
        XCTAssertFalse(remade(), "downloaded again from the start")
    }

    /// 19. The server goes while a title is being downloaded again. The copy
    /// it was to replace is back at once, to watch meanwhile; with the server
    /// back it is made again and comes out whole.
    func testServerGoneWhileDownloadedAgainLeavesTheFirstCopy() throws {
        start(damage: "unlist:5")
        let item = try film()
        let remade = watchForRemake(item.id)
        XCTAssertTrue(eventually(timeout: 300) { remade() }, "not downloaded again")
        PhoneProxy.cut()
        let card = any(TestID.Downloads.filmCard(item.id))
        XCTAssertTrue(eventually(timeout: 90) { card.exists }, "the first copy never came back")
        XCTAssertFalse(app.element(TestID.Downloads.failed(item.id)).exists)
        attachScreenshot("the first copy back while the server is away")
        PhoneProxy.restore()
        XCTAssertTrue(eventually(timeout: 90) { self.app.tabBars.buttons["Home"].exists }, "never back online")
        XCTAssertTrue(eventually(timeout: 120) { !card.exists }, "not downloaded again once it could be")
        settles(item.id)
    }

    /// 20. A copy the player can't open at all: played from the server
    /// instead of an error, then downloaded again by itself, once the player
    /// is closed, and that copy opens with no server to help it.
    func testACopyThatWontOpenIsStreamedThenDownloadedAgain() throws {
        start(damage: "header", slow: false)
        let item = try film()
        let card = any(TestID.Downloads.filmCard(item.id))
        XCTAssertTrue(eventually(timeout: 300) { card.exists && self.gone(item.id) }, "never on the device")
        playFromCard(item.id)
        XCTAssertTrue(eventually(timeout: 30) {
            self.app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "playing from the server")).firstMatch.exists
        }, "not said that it plays from the server")
        attachScreenshot("streaming a download that won't open")
        XCTAssertFalse(app.element(TestID.Player.errorCard).exists)
        PhoneProxy.slow(3_000_000, matching: Self.media)
        closePlayer()
        openDownloads()
        XCTAssertTrue(eventually(timeout: 60) { self.saysItWouldntOpen(item.id) }, "not downloaded again")
        settles(item.id)
        PhoneProxy.cut()
        playFromCard(item.id)
        sleep(5)
        XCTAssertFalse(app.element(TestID.Player.errorCard).exists, "the second copy won't open either")
        attachScreenshot("the second copy, no server")
        closePlayer()
    }

    /// 21. The same with no server in reach: said plainly, and made again
    /// when it is back.
    func testACopyThatWontOpenWithNoServerSaysSoAndIsMadeAgainLater() throws {
        start(damage: "header", slow: false)
        let item = try film()
        let card = any(TestID.Downloads.filmCard(item.id))
        XCTAssertTrue(eventually(timeout: 300) { card.exists && self.gone(item.id) }, "never on the device")
        PhoneProxy.cut()
        playFromCard(item.id)
        let message = any(TestID.Player.errorMessage)
        XCTAssertTrue(message.waitForExistence(timeout: 60), "no error shown")
        XCTAssertTrue(message.label.contains("downloaded again when the server"), message.label)
        attachScreenshot("won't open, no server")
        any(TestID.Player.errorClose).tapNow(10)
        PhoneProxy.slow(3_000_000, matching: Self.media)
        PhoneProxy.restore()
        openDownloads()
        XCTAssertTrue(eventually(timeout: 90) { self.saysItWouldntOpen(item.id) }, "not downloaded again")
        settles(item.id)
    }

    /// Coming down again, and why.
    private func saysItWouldntOpen(_ id: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label BEGINSWITH %@", TestID.Downloads.transferNote(id), "The first copy wouldn"
        )).firstMatch.exists
    }

    private func playFromCard(_ id: String) {
        any(TestID.Downloads.filmCard(id)).press(forDuration: 1.2)
        any(TestID.Downloads.filmCardPlay(id)).tapNow(10)
        app.element(TestID.Player.root).waitToExist(30)
    }
}
#endif
