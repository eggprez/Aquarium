#if os(iOS)
import XCTest

/// "Transcode Not Available": every choice that is the server converting is
/// still there, greyed out and unable to be picked, while the server won't
/// convert for the account, and comes back by itself, on the screen that is
/// open, once it will. See `TranscodeSwitch` for how a test takes
/// transcoding away and gives it back.
final class PhoneTranscodeUnavailableTests: PhoneSettingsDriverCase {
    private func words(_ id: String) -> XCUIElement { any(id) }

    private func assertSaid(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = words(id)
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(what): no “\(TranscodeSwitch.words)”", file: file, line: line)
        XCTAssertEqual(element.label, TranscodeSwitch.words, what, file: file, line: line)
    }

    private func assertGone(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(eventually(timeout: 30) { !self.words(id).exists },
                      "\(what): still says “\(TranscodeSwitch.words)” after transcoding arrived", file: file, line: line)
    }

    private func dismissMenu() {
        // A menu inside a menu (Quality under More) takes a tap for each.
        for _ in 0..<2 {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            if !app.buttons["Direct Play (original)"].exists, !any(TestID.Detail.quality).exists { break }
        }
    }

    // MARK: Settings

    /// Streaming quality shows what plays, the original, with Auto and the
    /// rungs greyed out; then, with the page still open, Auto again.
    func testStreamingQualityIsGreyedOutAndComesBackOnTheOpenPage() throws {
        try standardOnly()
        launchHome(arguments: TranscodeSwitch.off)
        openSettings(page: "video")
        assertSaid(TestID.Transcode.settingsStreaming, "under Streaming quality")
        assertRow(TestID.Settings.videoQuality, reads: "Direct Play (original)", "while the server won't transcode")
        XCTAssertFalse(app.switches[TestID.Settings.videoSpeedCheck].firstMatch.isEnabled, "the speed test is Auto's")
        TranscodeSwitch.keep("iphone-settings-video-unavailable")

        // The list: the original can be picked, nothing else can.
        any(TestID.Settings.videoQuality).tapNow(10)
        let auto = app.buttons[TestID.Settings.option(TestID.Settings.videoQuality, "auto")].firstMatch
        let rung = app.buttons[TestID.Settings.option(TestID.Settings.videoQuality, "5000000")].firstMatch
        let original = app.buttons[TestID.Settings.option(TestID.Settings.videoQuality, "0")].firstMatch
        XCTAssertTrue(auto.waitForExistence(timeout: 10), "Auto is still listed")
        XCTAssertFalse(auto.isEnabled, "Auto can't be picked")
        XCTAssertTrue(rung.exists, "the rungs are still listed")
        XCTAssertFalse(rung.isEnabled, "a rung can't be picked")
        XCTAssertTrue(original.isEnabled, "the original can")
        TranscodeSwitch.keep("iphone-settings-video-menu-unavailable")
        dismissMenu()

        // Transcoding arrives. Nothing is tapped: the page changes itself.
        TranscodeSwitch.arrive()
        assertGone(TestID.Transcode.settingsStreaming, "Streaming quality")
        assertRow(TestID.Settings.videoQuality, reads: "Auto", "the setting was kept, and is back")
        XCTAssertTrue(app.switches[TestID.Settings.videoSpeedCheck].firstMatch.isEnabled)
        any(TestID.Settings.videoQuality).tapNow(10)
        XCTAssertTrue(rung.waitForExistence(timeout: 10))
        XCTAssertTrue(rung.isEnabled, "a rung can be picked again")
        TranscodeSwitch.keep("iphone-settings-video-menu-available")
        dismissMenu()
        TranscodeSwitch.keep("iphone-settings-video-available")

        // And goes again.
        TranscodeSwitch.leave()
        assertSaid(TestID.Transcode.settingsStreaming, "taken away again")
    }

    func testDownloadQualityIsGreyedOutAndComesBackOnTheOpenPage() throws {
        try standardOnly()
        launchHome(arguments: TranscodeSwitch.off)
        openSettings(page: "downloads")
        assertSaid(TestID.Transcode.settingsDownloads, "under Download quality")
        assertRow(TestID.Settings.downloadsQuality, reads: "Original quality")
        bring(any(TestID.Transcode.settingsTranscodesAtOnce))
        assertSaid(TestID.Transcode.settingsTranscodesAtOnce, "under Transcoded downloads at a time")
        TranscodeSwitch.keep("iphone-settings-downloads-unavailable")

        bring(any(TestID.Settings.downloadsQuality))
        any(TestID.Settings.downloadsQuality).tapNow(10)
        let small = app.buttons[TestID.Settings.option(TestID.Settings.downloadsQuality, TestID.key("480p · 2 Mbps (transcoded)"))].firstMatch
        let original = app.buttons[TestID.Settings.option(TestID.Settings.downloadsQuality, TestID.key("Original quality"))].firstMatch
        XCTAssertTrue(small.waitForExistence(timeout: 10), "480p is still listed")
        XCTAssertFalse(small.isEnabled, "480p can't be picked")
        XCTAssertTrue(original.isEnabled)
        dismissMenu()

        TranscodeSwitch.arrive()
        assertGone(TestID.Transcode.settingsDownloads, "Download quality")
        assertGone(TestID.Transcode.settingsTranscodesAtOnce, "Transcoded downloads at a time")
        any(TestID.Settings.downloadsQuality).tapNow(10)
        XCTAssertTrue(small.waitForExistence(timeout: 10))
        XCTAssertTrue(small.isEnabled, "480p can be picked again")
        dismissMenu()
        TranscodeSwitch.keep("iphone-settings-downloads-available")
    }

    // MARK: A title's page

    func testATitlesDownloadAndQualityMenusAreGreyedOutAndComeBack() throws {
        try standardOnly()
        launchHome(arguments: TranscodeSwitch.off)
        _ = try openFixture("film.long_direct")

        // Download: Original, then the words, then the rest greyed out.
        app.button(TestID.Detail.download).tapNow(20)
        assertSaid(TestID.Transcode.detailDownload, "in the Download menu")
        XCTAssertFalse(words(TestID.Transcode.detailDownload).isEnabled, "the words are greyed out too")
        let original = any(TestID.Detail.downloadQuality("Original quality"))
        let small = any(TestID.Detail.downloadQuality("480p · 2 Mbps (transcoded)"))
        XCTAssertTrue(original.isEnabled, "Original can be picked")
        XCTAssertTrue(small.exists, "480p is still listed")
        XCTAssertFalse(small.isEnabled, "480p can't be picked")
        TranscodeSwitch.keep("iphone-title-download-unavailable")
        dismissMenu()

        // Play at a set quality: under More on a phone.
        app.button(TestID.Detail.more).tapNow(10)
        any(TestID.Detail.quality).tapNow(10)
        // A menu inside a menu gives its rows no identifiers: by their words.
        let said = menuItem(TestID.Transcode.detailPlay, label: TranscodeSwitch.words)
        XCTAssertTrue(said.waitForExistence(timeout: 10), "in the quality menu: no “\(TranscodeSwitch.words)”")
        XCTAssertFalse(said.isEnabled, "the words are greyed out")
        let rung = menuItem(TestID.Detail.qualityOption(2_500_000), label: "2.5 Mbps · 480p")
        XCTAssertTrue(rung.exists)
        XCTAssertFalse(rung.isEnabled, "a rung can't be picked")
        XCTAssertTrue(menuItem(TestID.Detail.qualityOption(nil), label: "Direct Play (original)").isEnabled, "the original can")
        TranscodeSwitch.keep("iphone-title-quality-unavailable")
        dismissMenu()

        // Transcoding arrives while the page is open; the page asks every
        // two seconds here (a minute in the app), so give it a few.
        TranscodeSwitch.arrive()
        XCTAssertTrue(eventually(timeout: 30) {
            self.app.button(TestID.Detail.download).tapNow(10)
            let back = !self.words(TestID.Transcode.detailDownload).exists && small.exists && small.isEnabled
            if !back { self.dismissMenu() }
            return back
        }, "the Download menu never offered 480p again")
        TranscodeSwitch.keep("iphone-title-download-available")
        dismissMenu()
        app.button(TestID.Detail.more).tapNow(10)
        any(TestID.Detail.quality).tapNow(10)
        let back = menuItem(TestID.Detail.qualityOption(2_500_000), label: "2.5 Mbps · 480p")
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        XCTAssertTrue(back.isEnabled, "a rung can be picked again")
        XCTAssertFalse(app.buttons[TranscodeSwitch.words].exists)
        TranscodeSwitch.keep("iphone-title-quality-available")
        dismissMenu()
    }

    // MARK: The player

    /// The pill says Direct, not Auto; the card greys out Auto and the
    /// rungs under the words; and the open card changes when transcoding
    /// arrives.
    func testThePlayersQualityCardIsGreyedOutAndComesBackWhileOpen() throws {
        try standardOnly()
        launchHome(arguments: TranscodeSwitch.off)
        _ = try openFixture("film.long_direct")
        playFromDetail()
        showControls()
        let pill = app.button(TestID.Player.pill("quality"))
        XCTAssertTrue(eventually(timeout: 20) { pill.exists && pill.label.contains("Direct") },
                      "the pill should say what plays, not Auto: \(pill.exists ? pill.label : "none")")
        openPill("quality")
        assertSaid(TestID.Transcode.playerQuality, "on the Quality card")
        let auto = app.button(TestID.Player.qualityAuto)
        let rung = app.button(TestID.Player.qualityOption(TestID.Player.qualityKey(2_500_000)))
        let original = app.button(TestID.Player.qualityOption(TestID.Player.qualityKey(nil)))
        XCTAssertTrue(auto.exists)
        XCTAssertFalse(auto.isEnabled, "Auto can't be picked")
        XCTAssertTrue(rung.exists)
        XCTAssertFalse(rung.isEnabled, "a rung can't be picked")
        XCTAssertTrue(original.isEnabled, "the original can")
        TranscodeSwitch.keep("iphone-player-quality-unavailable")

        TranscodeSwitch.arrive()
        assertGone(TestID.Transcode.playerQuality, "the Quality card")
        XCTAssertTrue(eventually(timeout: 10) { auto.isEnabled && rung.isEnabled }, "Auto and the rungs can be picked again")
        TranscodeSwitch.keep("iphone-player-quality-available")
    }

    // MARK: The real thing

    /// No stand-in: the QA server's own account whose three playback
    /// switches are off, read through `/Users/Me`.
    func testTheServersOwnAccountWithoutTranscodingIsGreyedOut() throws {
        try standardOnly()
        guard let account = QA.account(named: "fx-notranscode") else { throw XCTSkip("no fx-notranscode account") }
        launchHome(account: account)
        openSettings(page: "downloads")
        assertSaid(TestID.Transcode.settingsDownloads, "under Download quality, on the real account")
        assertRow(TestID.Settings.downloadsQuality, reads: "Original quality")
        backToSettingsList()
        openSettingsPage("video")
        assertSaid(TestID.Transcode.settingsStreaming, "under Streaming quality, on the real account")
        assertRow(TestID.Settings.videoQuality, reads: "Direct Play (original)")
        // All three switches are off for this account: sound conversion too.
        backToSettingsList()
        openSettingsPage("music")
        bring(any(TestID.Transcode.settingsLossless))
        assertSaid(TestID.Transcode.settingsLossless, "under Stream lossless on cellular")
    }

    /// An account that may transcode sees none of it.
    func testAnAccountThatMayTranscodeSeesNothingGreyedOut() throws {
        try standardOnly()
        launchHome(arguments: TranscodeSwitch.on)
        openSettings(page: "video")
        assertRow(TestID.Settings.videoQuality, reads: "Auto")
        XCTAssertFalse(words(TestID.Transcode.settingsStreaming).exists)
        backToSettingsList()
        openSettingsPage("downloads")
        XCTAssertFalse(words(TestID.Transcode.settingsDownloads).exists)
    }
}
#endif
