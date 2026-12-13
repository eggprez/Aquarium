//  Settings → Audio sync on the Apple TV and its one card the first time
//  it opens (`AudioSyncPhoneCard` in Views/AudioSyncIntroView.swift), driven
//  by the remote: "Start on your iPhone", since the phone has the
//  walkthrough and runs the test; Continue to the page; not again on the
//  second open or after a relaunch; Menu leaving it unseen; and "Start on
//  your iPhone" on the page bringing it back.
//
//  Test mode only shows the card when asked (`TestLaunch.syncIntro`), so
//  every other Settings test goes straight to the page.

#if os(tvOS)
import XCTest

final class TVSyncIntroTests: TVSettingsPagesCase {
    private let page = "audioSync"

    private func openSettingsAsked() {
        launchHome(arguments: ["-\(TestLaunch.syncIntro)", "YES"])
        enterSettings()
    }

    private func onPhoneCard(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.SyncIntro.phoneCard).waitForExistence(timeout: 15),
                      "the Start on your iPhone card isn't up", file: file, line: line)
        XCTAssertEqual(app.element(TestID.SyncIntro.phoneArt).value as? String, "syncSetUp still",
                       "the wrong animation", file: file, line: line)
        let title = app.element(TestID.SyncIntro.title)
        XCTAssertTrue(title.label.localizedCaseInsensitiveContains("iPhone"), title.label, file: file, line: line)
        XCTAssertTrue(app.element(TestID.SyncIntro.start).hasFocus,
                      "Continue isn't focused (on \(focused?.summary ?? "nothing"))", file: file, line: line)
        // The five cards are the phone's now.
        XCTAssertFalse(app.element(TestID.SyncIntro.root).exists, "the phone's walkthrough on the TV", file: file, line: line)
    }

    // MARK: -

    func testTheFirstOpenSendsYouToTheIPhoneThenThePageAndNeverAgain() {
        openSettingsAsked()
        XCTAssertTrue(app.element(TestID.Settings.pageLink(page)).exists, "no Audio sync row in Settings")
        choose(TestID.Settings.pageLink(page))
        onPhoneCard()
        XCTAssertFalse(app.element(TestID.Settings.pageRoot(page)).exists, "the page is up under the card")
        attachScreenshot("tv sync start on your iPhone")
        Remote.select()

        app.element(TestID.Settings.pageRoot(page)).waitToExist(15)
        XCTAssertTrue(app.element(TestID.SyncIntro.phoneCard).waitToVanish(10))
        for id in [TestID.SyncIntro.onPhone, TestID.TVSettings.audioDelay(24)] {
            XCTAssertTrue(app.element(id).exists, "\(id) missing from the sync page")
        }
        XCTAssertFalse(app.element(TestID.SyncIntro.howItWorks).exists, "the walkthrough's row is the phone's")
        assertFocusPresent("the sync page after the card")
        attachScreenshot("tv sync page")

        // The second time: straight to the page.
        back(to: TestID.Settings.root)
        openPage(page)
        XCTAssertFalse(app.element(TestID.SyncIntro.phoneCard).exists, "the card came back on the second open")

        // Kept over a relaunch on this device.
        launch(reset: false, arguments: ["-\(TestLaunch.syncIntro)", "YES"])
        app.element(TestID.Home.root).waitToExist(60)
        enterSettings()
        openPage(page)
        XCTAssertFalse(app.element(TestID.SyncIntro.phoneCard).exists, "the card came back after a relaunch")
    }

    func testMenuLeavesTheCardUnseen() {
        openSettingsAsked()
        choose(TestID.Settings.pageLink(page))
        onPhoneCard()
        Remote.menu()
        app.element(TestID.Settings.root).waitToExist(10)
        assertFocusPresent("Settings after leaving the card")
        choose(TestID.Settings.pageLink(page))
        onPhoneCard()
    }

    func testStartOnYourIPhoneShowsTheCardAgain() {
        // Not asked for: the page opens straight away, as in every other test.
        openSettings()
        openPage(page)
        XCTAssertFalse(app.element(TestID.SyncIntro.phoneCard).exists)
        choose(TestID.SyncIntro.onPhone)
        onPhoneCard()
        Remote.select()
        app.element(TestID.Settings.pageRoot(page)).waitToExist(15)
        assertFocusPresent("the sync page after Start on your iPhone")
    }

    func testAudioKeepsOnlyItsOutputRows() {
        // The delays moved to Audio sync (2026-12-13).
        openSettings()
        openPage("audio")
        XCTAssertFalse(app.element(TestID.TVSettings.audioDelay(24)).exists, "a delay row is still on Audio")
    }
}
#endif
