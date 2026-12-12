//  The server dashboard on the Mac (phase 1): Settings ▸ Advanced lists the
//  Server Dashboard rows for an administrator (suite-admin) and not for an
//  ordinary account (this suite's own). Each row opens its page in a window
//  of its own (the Settings window has no stack to push on), and each page
//  shows what the QA server answers: Overview, Active Sessions, Activity,
//  Logs and one log file.
//
//  Nothing is changed on the server.

#if os(macOS)
import XCTest

final class MacAdminDashboardTests: MacUITestCase {
    static let pages = ["overview", "sessions", "activity", "logs"]

    private func admin() throws -> QA.Account {
        guard let account = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        return account
    }

    private func prefixed(_ prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    private func row(_ page: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: TestID.Admin.pageLink(page)).firstMatch
    }

    private func openAccountPane() {
        app.typeKey(",", modifierFlags: .command)
        app.element(TestID.Settings.window).waitToExist(20)
        let account = app.descendants(matching: .any).matching(identifier: TestID.Settings.pageLink("advanced")).firstMatch
        if account.waitForExistence(timeout: 5) { account.click() } else { app.toolbars.buttons["Advanced"].firstMatch.click() }
        app.element(TestID.Settings.advancedMode).waitToExist(20)
    }

    private func openDashboardPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        openAccountPane()
        let link = row(page)
        link.waitToExist(20, file: file, line: line)
        scrollIntoView(link)
        link.click()
        app.element(TestID.Admin.pageRoot(page)).waitToExist(20, file: file, line: line)
    }

    func testDashboardIsAbsentForAnOrdinaryAccount() {
        launchToHome()
        openAccountPane()
        sleep(4)
        for page in Self.pages {
            XCTAssertFalse(row(page).exists, "\(page) row shown to an ordinary account")
        }
        attachScreenshot("account, ordinary account")
    }

    func testDashboardPagesLoadForAnAdministrator() throws {
        let admin = try admin()
        launch(account: admin)
        app.element(TestID.Home.root).waitToExist(60)
        openAccountPane()
        XCTAssertTrue(eventually(20) { self.row("overview").exists }, "no Server Dashboard rows for an administrator")
        for page in Self.pages {
            XCTAssertTrue(row(page).exists, "no \(page) row")
        }
        attachScreenshot("account, administrator")

        openDashboardPage("overview")
        XCTAssertTrue(app.element(TestID.Admin.overviewServerName).waitForExistence(timeout: 20), "overview never loaded")
        attachScreenshot("overview")

        openDashboardPage("sessions")
        let sessions = prefixed("admin.sessions.session.")
        XCTAssertTrue(eventually(20) { sessions.count > 0 }, "no sessions listed")
        XCTAssertTrue(sessions.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", admin.name, admin.name)).firstMatch.waitForExistence(timeout: 10),
                      "this Mac's own session isn't listed")
        attachScreenshot("sessions")

        openDashboardPage("activity")
        XCTAssertTrue(eventually(20) { self.prefixed("admin.activity.entry.").count > 0 }, "no activity listed")
        attachScreenshot("activity")

        openDashboardPage("logs")
        let files = prefixed("admin.logs.file.")
        XCTAssertTrue(eventually(20) { files.count > 0 }, "no log files listed")
        files.firstMatch.click()
        app.element(TestID.Admin.logReader).waitToExist(30)
        XCTAssertTrue(eventually(30) { self.prefixed("admin.log.line.").count > 0 }, "the log file shows no lines")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: TestID.Admin.logSave).firstMatch.exists, "no Save for the log")
        attachScreenshot("log file")
    }
}
#endif
