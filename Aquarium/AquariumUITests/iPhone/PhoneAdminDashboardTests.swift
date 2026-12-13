//  The server dashboard on the phone (phase 1): Settings → Account shows the
//  Server Dashboard rows to an administrator (suite-admin) and not to an
//  ordinary account (this suite's own), and each read-only page opens and
//  shows what the QA server answers: Overview, Active Sessions (the app's
//  own session at least), Activity, Logs and one log file.
//
//  Nothing is changed on the server: phase 1 has no actions.

#if os(iOS)
import XCTest

final class PhoneAdminDashboardTests: PhoneSettingsDriverCase {
    static let pages = ["overview", "sessions", "activity", "logs"]

    private func admin() throws -> QA.Account {
        guard let account = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        return account
    }

    /// Opens a dashboard page from the Account page and waits for it.
    private func openDashboardPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = any(TestID.Admin.pageLink(page))
        bring(link)
        link.tapNow(20, file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(20, file: file, line: line)
    }

    private func backToAccount(file: StaticString = #filePath, line: UInt = #line) {
        backToSettingsList(file: file, line: line)
        openSettingsPage("account", file: file, line: line)
    }

    func testDashboardIsAbsentForAnOrdinaryAccount() throws {
        try standardOnly()
        launchHome()
        openSettings(page: "account")
        any(TestID.Settings.accountSignedInAs).waitToExist(10)
        // The flag is asked for with the connection check; give it the time
        // an administrator's rows take to appear, then look the page over.
        sleep(4)
        bring(any(TestID.Settings.signOut))
        for page in Self.pages {
            XCTAssertFalse(any(TestID.Admin.pageLink(page)).exists, "\(page) row shown to an ordinary account")
        }
        attachScreenshot("account, ordinary account")
    }

    /// In basic mode the dashboard is in Account's Advanced menu, and opens:
    /// its pages are the server's settings, which basic mode doesn't hold.
    /// An ordinary account has no such menu.
    func testInBasicModeTheDashboardIsInAccountsAdvancedMenu() throws {
        try standardOnly()
        launchHome(account: try admin())
        openSettings()
        setSwitch(TestID.Settings.advancedMode, false)
        openSettingsPage("account")
        let menu = any(TestID.Settings.advancedMenu("account"))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(menu).exists }, "no Advanced menu on Account for an administrator")
        for page in Self.pages { XCTAssertFalse(any(TestID.Admin.pageLink(page)).exists, "\(page) is on Account in basic mode") }
        openAdvancedMenu("account")
        openDashboardPage("overview")
        XCTAssertTrue(any(TestID.Admin.overviewServerName).waitForExistence(timeout: 20), "overview never loaded")

        launchHome()
        openSettings()
        setSwitch(TestID.Settings.advancedMode, false)
        openSettingsPage("account")
        any(TestID.Settings.accountSignedInAs).waitToExist(10)
        sleep(4)
        bring(any(TestID.Settings.signOut))
        XCTAssertFalse(menu.exists, "an ordinary account has an Advanced menu on Account")
    }

    func testDashboardPagesLoadForAnAdministrator() throws {
        try standardOnly()
        launchHome(account: try admin())
        openSettings(page: "account")
        let overviewRow = any(TestID.Admin.pageLink("overview"))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(overviewRow).exists }, "no Server Dashboard rows for an administrator")
        for page in Self.pages {
            XCTAssertTrue(any(TestID.Admin.pageLink(page)).exists, "no \(page) row")
        }
        attachScreenshot("account, administrator")

        // Overview: the server's name and version, and its folders.
        openDashboardPage("overview")
        XCTAssertTrue(any(TestID.Admin.overviewServerName).waitForExistence(timeout: 20), "overview never loaded")
        XCTAssertTrue(said(any(TestID.Admin.overviewVersion)).contains("."), "no version: \(said(any(TestID.Admin.overviewVersion)))")
        XCTAssertFalse(any(TestID.Admin.notAllowed).exists)
        attachScreenshot("overview")
        backToAccount()

        // Sessions: this app, signed in as suite-admin, is one of them.
        openDashboardPage("sessions")
        let sessions = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "admin.sessions.session."))
        XCTAssertTrue(eventually(timeout: 20) { sessions.count > 0 }, "no sessions listed")
        let mine = sessions.matching(NSPredicate(format: "label CONTAINS %@", "suite-admin")).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "this app's own session isn't listed")
        attachScreenshot("sessions")
        backToAccount()

        // Activity: the sign-in this test just made is in it.
        openDashboardPage("activity")
        let entries = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "admin.activity.entry."))
        XCTAssertTrue(eventually(timeout: 20) { entries.count > 0 }, "no activity listed")
        attachScreenshot("activity")
        backToAccount()

        // Logs, then the newest file.
        openDashboardPage("logs")
        let files = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "admin.logs.file."))
        XCTAssertTrue(eventually(timeout: 20) { files.count > 0 }, "no log files listed")
        files.firstMatch.tapNow(10)
        app.element(TestID.Admin.logReader).waitToExist(30)
        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "admin.log.line."))
        XCTAssertTrue(eventually(timeout: 30) { lines.count > 0 }, "the log file shows no lines")
        XCTAssertTrue(any(TestID.Admin.logShare).exists, "no Share for the log")
        attachScreenshot("log file")
    }
}
#endif
