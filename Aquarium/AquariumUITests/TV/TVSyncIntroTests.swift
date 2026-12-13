//  Settings → Audio sync on the Apple TV and its walkthrough
//  (Views/AudioSyncIntroView.swift, plan in Core/AudioSyncIntro.swift),
//  driven by the remote: the five cards the first time, each with its own
//  animation, the warning last, then the sync page; not again on the second
//  open or after a relaunch; Menu back a card and off the first; Skip to the
//  warning; and How it works bringing the cards back.
//
//  Test mode only shows the walkthrough when asked (`TestLaunch.syncIntro`),
//  so every other Settings test goes straight to the page.

#if os(tvOS)
import XCTest

final class TVSyncIntroTests: TVSettingsPagesCase {
    private let page = "audioSync"
    private let cards: [(card: String, art: String)] = [
        ("why", "syncWhy"), ("setUp", "syncSetUp"), ("run", "syncRun"), ("result", "syncResult"), ("warning", "syncWarning"),
    ]

    private func openSettingsAsked() {
        launchHome(arguments: ["-\(TestLaunch.syncIntro)", "YES"])
        enterSettings()
    }

    private func onCard(_ card: String, art: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.SyncIntro.card(card)).waitForExistence(timeout: 15),
                      "the walkthrough isn't on its \(card) card", file: file, line: line)
        XCTAssertEqual(app.element(TestID.SyncIntro.art(card)).value as? String, "\(art) still",
                       "the wrong animation on \(card)", file: file, line: line)
        XCTAssertTrue(app.element(TestID.SyncIntro.title).exists, "no title on \(card)", file: file, line: line)
        assertFocusPresent("the \(card) card", file: file, line: line)
    }

    private func click(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Remote.focus(on: app.element(id), in: app), "the remote couldn't reach \(id)", file: file, line: line)
        Remote.select()
    }

    // MARK: -

    func testTheFirstOpenWalksTheCardsThenTheSyncPageAndNeverAgain() {
        openSettingsAsked()
        // Its own row on the first page, beside Audio.
        XCTAssertTrue(app.element(TestID.Settings.pageLink(page)).exists, "no Audio sync row in Settings")
        choose(TestID.Settings.pageLink(page))
        app.element(TestID.SyncIntro.root).waitToExist(15)
        XCTAssertFalse(app.element(TestID.Settings.pageRoot(page)).exists, "the page is up under the walkthrough")
        for (i, step) in cards.enumerated() {
            onCard(step.card, art: step.art)
            attachScreenshot("tv sync intro \(i + 1) \(step.card)")
            // Continue holds the focus on every card, so a press goes on.
            XCTAssertTrue(app.element(i == cards.count - 1 ? TestID.SyncIntro.start : TestID.SyncIntro.next).hasFocus,
                          "Continue isn't focused on \(step.card) (on \(focused?.summary ?? "nothing"))")
            if i < cards.count - 1 { Remote.select() }
        }
        // The last card: the warning, and no way round it.
        let warning = app.element(TestID.SyncIntro.warning)
        XCTAssertTrue(warning.exists, "no warning on the last card")
        XCTAssertTrue(warning.label.localizedCaseInsensitiveContains("beep"), warning.label)
        XCTAssertTrue(warning.label.localizedCaseInsensitiveContains("flash"), warning.label)
        XCTAssertFalse(app.element(TestID.SyncIntro.skip).exists, "Skip on the warning card")
        Remote.select()

        app.element(TestID.Settings.pageRoot(page)).waitToExist(15)
        XCTAssertTrue(app.element(TestID.SyncIntro.root).waitToVanish(10))
        for id in [TestID.TVSettings.syncRun, TestID.TVSettings.audioDelay(24), TestID.SyncIntro.howItWorks] {
            XCTAssertTrue(app.element(id).exists, "\(id) missing from the sync page")
        }
        assertFocusPresent("the sync page after the walkthrough")
        attachScreenshot("tv sync page")

        // The second time: straight to the page.
        back(to: TestID.Settings.root)
        openPage(page)
        XCTAssertFalse(app.element(TestID.SyncIntro.root).exists, "the walkthrough came back on the second open")

        // Kept over a relaunch on this device.
        launch(reset: false, arguments: ["-\(TestLaunch.syncIntro)", "YES"])
        app.element(TestID.Home.root).waitToExist(60)
        enterSettings()
        openPage(page)
        XCTAssertFalse(app.element(TestID.SyncIntro.root).exists, "the walkthrough came back after a relaunch")
    }

    func testMenuGoesBackACardAndOffTheFirstLeavesUnseen() {
        openSettingsAsked()
        choose(TestID.Settings.pageLink(page))
        onCard("why", art: "syncWhy")
        Remote.select()
        onCard("setUp", art: "syncSetUp")
        Remote.menu()
        onCard("why", art: "syncWhy")
        Remote.menu()
        app.element(TestID.Settings.root).waitToExist(10)
        assertFocusPresent("Settings after leaving the walkthrough")
        // Left before the end: it is still due.
        choose(TestID.Settings.pageLink(page))
        onCard("why", art: "syncWhy")
    }

    func testSkipGoesToTheWarningNotPastIt() {
        openSettingsAsked()
        choose(TestID.Settings.pageLink(page))
        onCard("why", art: "syncWhy")
        click(TestID.SyncIntro.skip)
        onCard("warning", art: "syncWarning")
        XCTAssertTrue(app.element(TestID.SyncIntro.warning).exists)
        XCTAssertFalse(app.element(TestID.Settings.pageRoot(page)).exists, "Skip went past the warning")
        // Back from the warning is the card before it.
        click(TestID.SyncIntro.back)
        onCard("result", art: "syncResult")
    }

    func testHowItWorksShowsTheCardsAgain() {
        // Not asked for: the page opens straight away, as in every other test.
        openSettings()
        openPage(page)
        XCTAssertFalse(app.element(TestID.SyncIntro.root).exists)
        choose(TestID.SyncIntro.howItWorks)
        onCard("why", art: "syncWhy")
        click(TestID.SyncIntro.skip)
        onCard("warning", art: "syncWarning")
        Remote.select()
        app.element(TestID.Settings.pageRoot(page)).waitToExist(15)
        assertFocusPresent("the sync page after How it works")
    }

    func testAudioKeepsOnlyItsOutputRows() {
        // The delays moved to Audio sync (2026-12-13).
        openSettings()
        openPage("audio")
        XCTAssertFalse(app.element(TestID.TVSettings.syncRun).exists, "Measure every rate is still on Audio")
        XCTAssertFalse(app.element(TestID.TVSettings.audioDelay(24)).exists, "a delay row is still on Audio")
    }
}
#endif
