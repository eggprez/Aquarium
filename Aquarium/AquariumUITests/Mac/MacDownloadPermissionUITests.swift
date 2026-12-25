//  Downloads on the Mac: Download All Music in the Manage menu (it was on
//  iPhone and iPad only), and "Download Not Available" for an account the
//  server won't let download (`TestLaunch.noDownloads`; no QA account is
//  touched). No screenshots: a Mac's are the whole desktop.

#if os(macOS)
import XCTest

final class MacDownloadPermissionUITests: MacUITestCase {
    private static let refused = ["-\(TestLaunch.noDownloads)", "YES"]

    private func allMusic() -> XCUIElement {
        // A menu's rows can lose their identifiers on the Mac: by id, then by words.
        let byId = app.element(TestID.Downloads.manageDownloadAllMusic)
        if byId.waitForExistence(timeout: 3) { return byId }
        return app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Download All Music'")).firstMatch
    }

    func testManageOffersDownloadAllMusic() {
        launchToHome()
        openSection("downloads")
        let manage = app.element(TestID.Downloads.manageMenu)
        XCTAssertTrue(manage.waitForExistence(timeout: 10), "Manage is in the toolbar with nothing downloaded too")
        manage.click()
        let row = allMusic()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Download All Music is not in the Mac's Manage menu")
        XCTAssertTrue(row.isEnabled)
        dismissMenus()
    }

    func testDownloadAllMusicIsGreyedOutForAnAccountThatMayNotDownload() {
        launchToHome(arguments: Self.refused)
        openSection("downloads")
        let manage = app.element(TestID.Downloads.manageMenu)
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        manage.click()
        let row = allMusic()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.isEnabled, "offered to an account the server won't let download")
        XCTAssertTrue((row.title + row.label).contains("Download Not Available"), "and it doesn't say why")
        dismissMenus()
    }

    func testStorageSettingsSayDownloadsAreNotAvailable() {
        launchToHome(arguments: Self.refused)
        raiseSettings()
        settingsWindow.toolbars.buttons["Storage"].tapWhenReady()
        let said = app.element(TestID.Transcode.settingsDownloadRefused)
        XCTAssertTrue(said.waitForExistence(timeout: 20), "nothing under Download quality")
        let words = said.label.isEmpty ? (said.value as? String ?? "") : said.label
        XCTAssertTrue(words.hasPrefix("Download Not Available"), words)
    }
}
#endif
