//  The server dashboard on the Apple TV (phase 1; Views/Admin/AdminTVPages.swift):
//  Settings → Advanced lists the Server Dashboard rows for an administrator
//  (suite-admin) and not for an ordinary account (suite-tv), and each
//  read-only page opens with the selector in it and shows what the QA server
//  answers: Overview, Active Sessions, Activity, Logs and one log file.
//
//  Nothing is changed on the server.

#if os(tvOS)
import XCTest

final class TVAdminDashboardTests: TVSettingsPagesCase {
    static let pages = ["overview", "sessions", "activity", "logs"]

    private func admin() throws -> QA.Account {
        guard let account = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        return account
    }

    private func prefixed(_ prefix: String) -> XCUIElementQuery { app.elements(prefix: prefix) }

    func testDashboardIsAbsentForAnOrdinaryAccount() {
        openSettings()
        openPage("advanced")
        // The flag comes with the connection check, which has had its time
        // by the page's opening; a beat more before looking.
        sleep(4)
        for page in Self.pages {
            XCTAssertFalse(app.element(TestID.Admin.pageLink(page)).exists, "\(page) row shown to an ordinary account")
        }
        attachScreenshot("account, ordinary account")
    }

    func testDashboardPagesLoadForAnAdministrator() throws {
        let admin = try admin()
        launch(account: admin)
        app.element(TestID.Home.root).waitToExist(60)
        assertFocusPresent("Home after launch")
        enterSettings()
        openPage("advanced")
        let accountRoot = TestID.Settings.pageRoot("advanced")
        waitUntil("Server Dashboard rows for an administrator", timeout: 20) { [weak self] in
            self?.app.element(TestID.Admin.pageLink("overview")).exists == true
        }
        for page in Self.pages {
            XCTAssertTrue(app.element(TestID.Admin.pageLink(page)).exists, "no \(page) row")
        }

        // Overview.
        choose(TestID.Admin.pageLink("overview"))
        app.element(TestID.Admin.pageRoot("overview")).waitToExist(20)
        XCTAssertTrue(app.element(TestID.Admin.overviewServerName).waitForExistence(timeout: 20), "overview never loaded")
        XCTAssertTrue(app.element(TestID.Admin.overviewVersion).label.contains("."), app.element(TestID.Admin.overviewVersion).label)
        assertFocusPresent("Overview")
        attachScreenshot("overview")
        back(to: accountRoot)

        // Sessions: this Apple TV, signed in as suite-admin, is one of them.
        choose(TestID.Admin.pageLink("sessions"))
        app.element(TestID.Admin.pageRoot("sessions")).waitToExist(20)
        let sessions = prefixed("admin.sessions.session.")
        waitUntil("sessions listed", timeout: 20) { sessions.count > 0 }
        XCTAssertTrue(sessions.matching(NSPredicate(format: "label CONTAINS %@", admin.name)).firstMatch.exists,
                      "this Apple TV's own session isn't listed")
        assertFocusPresent("Sessions")
        attachScreenshot("sessions")
        back(to: accountRoot)

        // Activity.
        choose(TestID.Admin.pageLink("activity"))
        app.element(TestID.Admin.pageRoot("activity")).waitToExist(20)
        let entries = prefixed("admin.activity.entry.")
        waitUntil("activity listed", timeout: 20) { entries.count > 0 }
        assertFocusPresent("Activity")
        attachScreenshot("activity")
        back(to: accountRoot)

        // Logs, then the newest file.
        choose(TestID.Admin.pageLink("logs"))
        let logsRoot = TestID.Admin.pageRoot("logs")
        app.element(logsRoot).waitToExist(20)
        let files = prefixed("admin.logs.file.")
        waitUntil("log files listed", timeout: 20) { files.count > 0 }
        choose(files.firstMatch.identifier)
        app.element(TestID.Admin.logReader).waitToExist(30)
        let blocks = prefixed("admin.log.line.")
        waitUntil("the log's lines", timeout: 30) { blocks.count > 0 }
        assertFocusPresent("the log file")
        attachScreenshot("log file")
        back(to: logsRoot)
    }
}
#endif
