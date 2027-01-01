//  Settings on the Apple TV (Views/TVSettingsView.swift): every page opens
//  and gives focus back, the choice lists, the rows a TV must not offer,
//  and settings whose effect can be seen elsewhere in the app.

#if os(tvOS)
import XCTest

final class TVSettingsTests: TVTestCase {
    private func openSettings(file: StaticString = #filePath, line: UInt = #line) {
        launchHome(file: file, line: line)
        openTab("settings", title: "Settings", anchor: TestID.Settings.root, file: file, line: line)
        Remote.press(.down)
        assertFocusPresent("Settings", file: file, line: line)
    }

    /// Moves the selector onto `id` and clicks it.
    private func choose(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = app.element(id)
        XCTAssertTrue(focusInColumn(target) || Remote.focus(on: target, in: app), "couldn't move focus onto \(id) (on \(focused?.summary ?? "nothing"))",
                      file: file, line: line)
        Remote.select()
    }

    private func openPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        choose(TestID.Settings.pageLink(page), file: file, line: line)
        app.element(TestID.Settings.pageRoot(page)).waitToExist(15, file: file, line: line)
        assertFocusPresent("Settings → \(page)", file: file, line: line)
    }

    private func back(to anchor: String, file: StaticString = #filePath, line: UInt = #line) {
        Remote.menu()
        app.element(anchor).waitToExist(10, file: file, line: line)
        assertFocusPresent("back on \(anchor)", file: file, line: line)
    }

    // MARK: Pages

    func testEveryPageOpensAndMenuComesBack() {
        openSettings()
        for page in ["account", "video", "audio", "audioSync", "subtitles", "liveTV", "libraryCopy", "about"] {
            openPage(page)
            attachScreenshot("settings \(page)")
            back(to: TestID.Settings.root)
            XCTAssertTrue(focusedID.hasPrefix("settings."), "focus after leaving \(page) went to \(focused?.summary ?? "nothing")")
        }
        XCTAssertTrue(focusTabStrip(max: 20), "Up from the first page never reached the tab strip")
    }

    func testThePanelDescribesTheFocusedRow() {
        openSettings()
        let title = app.element(TestID.TVSettings.panelTitle)
        title.waitToExist(10)
        XCTAssertTrue(Remote.focus(on: app.element(TestID.Settings.pageLink("video")), in: app))
        waitUntil("the panel to say Video", timeout: 5) { title.label == "Video" }
        XCTAssertTrue(Remote.focus(on: app.element(TestID.Settings.pageLink("about")), in: app))
        waitUntil("the panel to say About", timeout: 5) { title.label == "About" }
    }

    // MARK: Video

    func testDefaultQualityListsEveryRungAndKeepsTheChoice() {
        openSettings()
        openPage("video")
        choose(TestID.Settings.videoQuality)
        app.element(TestID.TVSettings.choiceList).waitToExist(10)
        // Auto first, then every rung; a new Apple TV starts on Auto.
        for value in ["auto", "stream(nil)", "stream(Optional(36000000))", "stream(Optional(20000000))",
                      "stream(Optional(16000000))", "stream(Optional(10000000))", "stream(Optional(5000000))",
                      "stream(Optional(2500000))"] {
            XCTAssertTrue(app.element(TestID.TVSettings.choiceOption(value)).exists, "no \(value) in the quality list")
        }
        let auto = app.element(TestID.TVSettings.choiceOption("auto"))
        let original = app.element(TestID.TVSettings.choiceOption("stream(nil)"))
        XCTAssertLessThan(auto.frame.minY, original.frame.minY, "Auto is not at the top of the list")
        choose(TestID.TVSettings.choiceOption("stream(Optional(5000000))"))
        app.element(TestID.Settings.pageRoot("video")).waitToExist(10)
        let row = app.element(TestID.Settings.videoQuality)
        waitUntil("the row to read 5 Mbps", timeout: 5) { row.label.contains("5 Mbps") }
        // Back to Auto, which is where the suite starts.
        choose(TestID.Settings.videoQuality)
        choose(TestID.TVSettings.choiceOption("auto"))
        app.element(TestID.Settings.pageRoot("video")).waitToExist(10)
        waitUntil("the row to read Auto", timeout: 5) { row.label.contains("Auto") }
    }

    func testNoEngineBatteryOrAdaptiveRows() {
        // The TV plays through mpv alone, on mains; Auto is a choice in the
        // quality list, not a switch of its own (c964e31).
        openSettings()
        openPage("video")
        for id in [TestID.Settings.videoEngine, TestID.Settings.videoBatterySaver, TestID.Settings.videoPowerAwareQuality,
                   TestID.Settings.videoSpeedCheck] {
            XCTAssertFalse(app.element(id).exists, "\(id) is offered on the TV")
        }
        for id in [TestID.Settings.videoQuality, TestID.Settings.videoFraming, TestID.Settings.videoResume,
                   TestID.Settings.videoAutoplayNext, TestID.Settings.audioLanguage] {
            XCTAssertTrue(app.element(id).exists, "\(id) missing from Video")
        }
    }

    func testNightModeIsNotOfferedWhereItCannotWork() {
        // Source: master-fix-list.md round 2, "[TV] Night mode offered as 'On'
        // in Settings but the mpv build can't do it"; fix-status.md: "TV Video
        // settings: row gone" — on claude/qa-fix-list-cb0b58, not merged here.
        // MPVKit's LGPL FFmpeg has no audio compressor (PLAYER-OVERHAUL-PLAN
        // phase 6), so the setting itself was removed on 2026-12-01.
        openSettings()
        openPage("video")
        XCTAssertFalse(app.element(TestID.Settings.videoNightMode).exists, "Night mode row offered")
    }

    func testPictureControlsAreNotOffered() {
        // Brightness, contrast, saturation, gamma, zoom and the aspect ratio
        // were removed from every app on 2026-12-12. Framing stays.
        openSettings()
        openPage("video")
        XCTAssertTrue(app.element(TestID.Settings.videoFraming).exists, "Framing missing from Video")
        for id in [TestID.Settings.videoBrightness, TestID.Settings.videoContrast, TestID.Settings.videoSaturation,
                   TestID.Settings.videoGamma, TestID.Settings.videoZoom, TestID.Settings.videoAspect,
                   TestID.Settings.videoResetPicture] {
            XCTAssertFalse(app.element(id).exists, "\(id) is still offered")
        }
    }

    // MARK: Audio

    func testAudioSyncHasADelayRowPerClipRate() {
        openSettings()
        openPage("audioSync")
        // Measure every rate was taken out (2026-12-13): the phone points
        // the way, then one row a rate, named by its rate and nothing more.
        XCTAssertTrue(app.element(TestID.SyncIntro.onPhone).exists, "no Start on your iPhone")
        let before = app.element(TestID.TVSettings.syncBefore)
        XCTAssertTrue(before.exists, "nothing about the settings a measurement needs")
        XCTAssertTrue(before.label.contains("Match Frame Rate"), before.label)
        XCTAssertTrue(before.label.contains("motion clarity"), before.label)
        for fps in [24, 25, 30, 50, 60] {
            let row = app.element(TestID.TVSettings.audioDelay(fps))
            XCTAssertTrue(row.exists, "no \(fps) fps row")
            for word in ["film", "European", "British", "American", "sport"] {
                XCTAssertFalse(row.label.localizedCaseInsensitiveContains(word), "\(fps) fps row still says \(word): \(row.label)")
            }
        }
        back(to: TestID.Settings.root)
        openPage("audio")
        XCTAssertTrue(app.element(TestID.Settings.audioDownmix).exists)
    }

    func testTheSyncClipWarnsBeforeFlashing() {
        // Regression (17206fe): "A 'Flashing images' alert before the audio
        // sync clip, every time."
        openSettings()
        openPage("audioSync")
        choose(TestID.TVSettings.audioDelay(24))
        app.element(TestID.TVSettings.syncTestCancel).waitToExist(10)
        XCTAssertTrue(app.element(TestID.TVSettings.syncTestPlay).exists)
        Remote.menu()
        XCTAssertTrue(app.element(TestID.TVSettings.syncTestPlay).waitToVanish(10))
        XCTAssertFalse(app.element(TestID.Player.root).exists, "cancelled, nothing plays")
        assertFocusPresent("Audio sync after cancelling the warning")
        choose(TestID.TVSettings.audioDelay(24))
        app.element(TestID.TVSettings.syncTestCancel).waitToExist(10)
    }

    // MARK: Subtitles, Live TV, Library copy, Account, About

    func testSubtitlePageRows() {
        openSettings()
        openPage("subtitles")
        for id in [TestID.Settings.subtitlesLanguage, TestID.Settings.subtitlesForcedOnly, TestID.Settings.subtitlesSize, TestID.Settings.subtitlesBackground] {
            XCTAssertTrue(app.element(id).exists, "\(id) missing")
        }
        choose(TestID.Settings.subtitlesLanguage)
        app.element(TestID.TVSettings.choiceList).waitToExist(10)
        assertFocusPresent("the subtitle language list")
        Remote.menu()
        app.element(TestID.Settings.pageRoot("subtitles")).waitToExist(10)
    }

    func testLiveTVSourceChoices() {
        openSettings()
        openPage("liveTV")
        choose(TestID.Settings.liveTVSource)
        app.element(TestID.TVSettings.choiceList).waitToExist(10)
        XCTAssertTrue(app.element(TestID.TVSettings.choiceOption("jellyfin")).exists)
        XCTAssertTrue(app.element(TestID.TVSettings.choiceOption("custom")).exists)
        Remote.menu()
        app.element(TestID.Settings.pageRoot("liveTV")).waitToExist(10)
    }

    func testAccountPageSaysWhoAndWhere() {
        openSettings()
        openPage("account")
        let signedIn = app.element(TestID.Settings.accountSignedInAs)
        signedIn.waitToExist(10)
        XCTAssertTrue(signedIn.label.contains(QA.account()?.name ?? "suite-tv"), signedIn.label)
        XCTAssertTrue(app.element(TestID.Settings.accountServer).label.contains("127.0.0.1"), app.element(TestID.Settings.accountServer).label)
        XCTAssertTrue(app.element(TestID.Settings.signOut).exists)
    }

    func testSignOutDialogNamesTheAccount() {
        // Source: master-fix-list.md round 2, "[TV] Sign-out dialog names the
        // server, not the account".
        openSettings()
        openPage("account")
        choose(TestID.Settings.signOut)
        let cancel = app.element(TestID.Settings.signOutCancel)
        cancel.waitToExist(10)
        let name = QA.account()?.name ?? "suite-tv"
        // Only the dialog's own words: the page behind it says "Signed in as".
        let sheet = app.sheets.firstMatch
        let question = sheet.exists ? sheet.label + " " + sheet.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ") : ""
        attachScreenshot("sign-out dialog")
        XCTAssertTrue(question.contains(name), "the sign-out question doesn't name \(name): \(question)")
        Remote.menu()
        XCTAssertTrue(cancel.waitToVanish(10))
        XCTAssertTrue(app.element(TestID.Settings.pageRoot("account")).exists, "still signed in")
    }

    func testSignOutReturnsToTheSignInScreen() {
        openSettings()
        openPage("account")
        choose(TestID.Settings.signOut)
        app.element(TestID.Settings.signOutConfirm).waitToExist(10)
        // The dialog's focused button carries no identifier to XCUITest (the
        // system draws it); the focus engine starts on "Sign out".
        // The dialog opens on Cancel, with Sign out beside it.
        waitUntil("the dialog focused", timeout: 10) { [weak self] in !(self?.focusedLabel ?? "").isEmpty }
        if focusedLabel.localizedCaseInsensitiveContains("cancel") { Remote.press(.right) }
        waitUntil("Sign out focused in the dialog", timeout: 10) { [weak self] in
            (self?.focusedLabel ?? "").localizedCaseInsensitiveContains("sign out")
        }
        Remote.select()
        app.element(TestID.Shell.signedOut).waitToExist(20)
        assertFocusPresent("the sign-in screen after signing out")
    }

    func testAboutSaysMPV() {
        // c964e31: "About's playback engine … say mpv on tvOS".
        openSettings()
        openPage("about")
        let engine = app.element(TestID.Settings.aboutEngine)
        engine.waitToExist(10)
        XCTAssertTrue(engine.label.localizedCaseInsensitiveContains("mpv"), engine.label)
        XCTAssertFalse(app.element(TestID.Settings.aboutVersion).label.contains("1.0.0"), "the version read is the bundle's")
    }

    /// An Apple TV has nowhere to share a file to, so its diagnostic log
    /// goes to the Jellyfin server, which files it with its own logs. The
    /// row says it went and what the server called it, and the server has
    /// it: the log of this Apple TV, with no sign-in key in it.
    func testAboutSendsTheLogToTheServer() throws {
        openSettings()
        openPage("about")
        let send = app.element(TestID.Settings.aboutSendLog)
        send.waitToExist(10)
        XCTAssertTrue(send.label.contains("Send Log to Server"), send.label)
        XCTAssertFalse(app.element(TestID.Settings.aboutSentLog).exists, "nothing is sent until it is asked for")

        choose(TestID.Settings.aboutSendLog)
        let sent = app.element(TestID.Settings.aboutSentLog)
        sent.waitToExist(30)
        waitUntil("the row to say it was sent", timeout: 10) { send.label.contains("Sent ") }
        XCTAssertFalse(app.element(TestID.Settings.aboutLogNotSent).exists)
        assertFocusPresent("About, after sending the log")
        let label = sent.label
        let named = try XCTUnwrap(label.range(of: #"upload_Aquarium_[A-Za-z0-9._-]+\.log"#, options: .regularExpression),
                                  "the row doesn't name the server's file: \(label)")
        let name = String(label[named])

        // The row under the button can be selected, and the panel then says
        // what the file is.
        Remote.press(.down)
        let title = app.element(TestID.TVSettings.panelTitle)
        waitUntil("the panel to describe the sent log", timeout: 5) { title.label == "Saved on the server as" }

        // What the server filed. Its log folder is the QA folder's; a server
        // kept somewhere else is not looked into.
        let logs = QA.folder.appendingPathComponent("jf/log", isDirectory: true)
        guard FileManager.default.fileExists(atPath: logs.path) else { return }
        let file = logs.appendingPathComponent(name)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("Aquarium diagnostic log, saved "), String(text.prefix(80)))
        XCTAssertTrue(text.contains("System: tvOS "))
        XCTAssertTrue(text.contains("Signed in: yes"))
        XCTAssertTrue(text.contains("== Log since launch ("))
        XCTAssertFalse(text.contains("== Downloads"), "an Apple TV has no downloads to list")
        XCTAssertNil(text.range(of: #"(?i)(api_?key|token)"?\s*(=|%3D|:)\s*"?[0-9a-f]{16}"#, options: .regularExpression),
                     "a sign-in key is in the log")
    }

    /// Hide TV shows takes the baseline episode out of Continue Watching
    /// and leaves the film; Hide movies as well takes the row off Home.
    func testHideContinueWatchingSplitsMoviesFromShows() throws {
        let fx = try Fixtures.require()
        let film = try fx.item("film.long_direct").id
        let episode = try fx.episode("show.long", season: 1, episode: 2)
        // Launched once: a relaunch would start the test settings afresh.
        var launched = false
        func turnOn(_ id: String) {
            if launched {
                XCTAssertTrue(focusTabStrip(max: 25))
                openTab("settings", title: "Settings", anchor: TestID.Settings.root)
                Remote.press(.down)
            } else {
                openSettings()
                launched = true
            }
            let toggle = app.element(id)
            XCTAssertTrue(toggle.label.hasSuffix("Off"), toggle.label)
            choose(id)
            waitUntil("\(id) to read On", timeout: 5) { toggle.label.hasSuffix("On") }
            XCTAssertTrue(focusTabStrip(max: 25))
            openTab("home", title: "Home", anchor: TestID.Home.root)
        }
        var row: XCUIElement { app.element(TestID.Home.shelf(TestID.Home.rowResume)) }
        func inRow(_ id: String) -> Bool {
            let row = row
            guard row.exists else { return false }
            return app.elements(prefix: "item.card.").matching(identifier: TestID.Item.card(id))
                .allElementsBoundByIndex.contains { row.frame.intersects($0.frame) }
        }

        turnOn(TestID.Settings.hideContinueShows)
        row.waitToExist(30)
        waitUntil("the film to stay and the episode to go", timeout: 15) { inRow(film) && !inRow(episode) }

        turnOn(TestID.Settings.hideContinueMovies)
        XCTAssertTrue(row.waitToVanish(15), "Continue Watching is still on Home")
    }

    func testNoMusicPageOnTheTV() {
        // FEATURE-LIST.md: "Mac and Apple TV have no music … at all".
        openSettings()
        XCTAssertFalse(app.element(TestID.Settings.pageLink("music")).exists)
        XCTAssertFalse(app.element(TestID.Settings.pageLink("downloads")).exists, "nothing downloads to a TV")
        XCTAssertFalse(app.element(TestID.Settings.pageLink("watch")).exists)
    }
}
#endif
