//  "Transcode Not Available" on an iPad: the choices that are the server
//  converting stay listed, greyed out, while the server won't convert for
//  the account, and come back on the screen that is open once it will.
//  `TranscodeSwitch` (Shared) takes transcoding away and gives it back.

#if os(iOS)
import XCTest

final class PadTranscodeUnavailableTests: PadUITestCase {
    private func words(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func assertSaid(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = words(id)
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(what): no “\(TranscodeSwitch.words)”", file: file, line: line)
        XCTAssertEqual(element.label, TranscodeSwitch.words, what, file: file, line: line)
    }

    private func assertGone(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(eventually(30) { !self.words(id).exists },
                      "\(what): still says “\(TranscodeSwitch.words)” after transcoding arrived", file: file, line: line)
    }

    private func openSettingsPage(_ key: String, file: StaticString = #filePath, line: UInt = #line) {
        let gear = app.button(TestID.Sidebar.settings)
        if !gear.exists || !gear.isHittable { revealSidebar() }
        gear.padTap(file: file, line: line)
        let link = app.element(TestID.Settings.pageLink(key))
        for _ in 0..<4 where !link.waitForExistence(timeout: 3) { goBack() }
        if !isOnScreen(link) { reveal(link) }
        link.padTap(file: file, line: line)
        app.element(TestID.Settings.pageRoot(key)).waitToExist(15, file: file, line: line)
    }

    private func dismissMenu() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.04)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
    }

    func testSettingsAreGreyedOutAndComeBackOnTheOpenPage() throws {
        launchHome(arguments: TranscodeSwitch.off)
        openSettingsPage("video")
        assertSaid(TestID.Transcode.settingsStreaming, "under Streaming quality")
        XCTAssertTrue(text(app.element(TestID.Settings.videoQuality)).contains("Direct Play (original)"),
                      "the row says what plays: \(text(app.element(TestID.Settings.videoQuality)))")
        app.element(TestID.Settings.videoQuality).padTap()
        let rung = app.buttons[TestID.Settings.option(TestID.Settings.videoQuality, "5000000")].firstMatch
        XCTAssertTrue(rung.waitForExistence(timeout: 10), "the rungs are still listed")
        XCTAssertFalse(rung.isEnabled, "a rung can't be picked")
        TranscodeSwitch.keep("ipad-settings-video-unavailable")
        dismissMenu()

        TranscodeSwitch.arrive()
        assertGone(TestID.Transcode.settingsStreaming, "Streaming quality")
        XCTAssertTrue(eventually(10) { self.text(self.app.element(TestID.Settings.videoQuality)).contains("Auto") },
                      "the setting was kept, and is back")
        app.element(TestID.Settings.videoQuality).padTap()
        XCTAssertTrue(rung.waitForExistence(timeout: 10))
        XCTAssertTrue(rung.isEnabled, "a rung can be picked again")
        TranscodeSwitch.keep("ipad-settings-video-available")
        dismissMenu()

        TranscodeSwitch.leave()
        assertSaid(TestID.Transcode.settingsStreaming, "taken away again")
    }

    func testATitlesDownloadMenuIsGreyedOutAndComesBack() throws {
        let film = try fx.item("film.long_direct")
        launchHome(arguments: TranscodeSwitch.off)
        openItem(film.id)
        let download = app.element(TestID.Detail.download)
        XCTAssertTrue(reveal(download))
        download.padTap()
        assertSaid(TestID.Transcode.detailDownload, "in the Download menu")
        let small = words(TestID.Detail.downloadQuality("480p · 2 Mbps (transcoded)"))
        XCTAssertTrue(small.exists, "480p is still listed")
        XCTAssertFalse(small.isEnabled, "480p can't be picked")
        XCTAssertTrue(words(TestID.Detail.downloadQuality("Original quality")).isEnabled, "Original can")
        TranscodeSwitch.keep("ipad-title-download-unavailable")
        dismissMenu()

        TranscodeSwitch.arrive()
        XCTAssertTrue(eventually(30) {
            download.padTap()
            let back = !self.words(TestID.Transcode.detailDownload).exists && small.exists && small.isEnabled
            if !back { self.dismissMenu() }
            return back
        }, "the Download menu never offered 480p again")
        TranscodeSwitch.keep("ipad-title-download-available")
        dismissMenu()
    }

    func testThePlayersQualityCardIsGreyedOutAndComesBackWhileOpen() throws {
        let film = try fx.item("film.long_direct")
        launchHome(arguments: TranscodeSwitch.off)
        play(film.id)
        waitForPlaying()
        _ = openCard(pill: TestID.Player.pill("quality"), card: TestID.Player.card("quality"))
        assertSaid(TestID.Transcode.playerQuality, "on the Quality card")
        let auto = app.button(TestID.Player.qualityAuto)
        let rung = app.button(TestID.Player.qualityOption(TestID.Player.qualityKey(2_500_000)))
        XCTAssertFalse(auto.isEnabled, "Auto can't be picked")
        XCTAssertFalse(rung.isEnabled, "a rung can't be picked")
        XCTAssertTrue(app.button(TestID.Player.qualityOption(TestID.Player.qualityKey(nil))).isEnabled, "the original can")
        TranscodeSwitch.keep("ipad-player-quality-unavailable")

        TranscodeSwitch.arrive()
        assertGone(TestID.Transcode.playerQuality, "the Quality card")
        XCTAssertTrue(eventually(10) { auto.isEnabled && rung.isEnabled }, "Auto and the rungs can be picked again")
        TranscodeSwitch.keep("ipad-player-quality-available")
    }
}
#endif
