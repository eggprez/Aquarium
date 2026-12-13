//  The server dashboard on the iPad (phase 1): Settings → Advanced shows the
//  Server Dashboard rows to an administrator (suite-admin) and not to an
//  ordinary account (this suite's own), and each read-only page opens and
//  shows what the QA server answers: Overview, Active Sessions, Activity,
//  Logs and one log file.
//
//  Nothing is changed on the server.

#if os(iOS)
import XCTest

final class PadAdminDashboardTests: PadUITestCase {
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

    private func openAccountPage(file: StaticString = #filePath, line: UInt = #line) {
        let page = app.element(TestID.Settings.pageRoot("advanced"))
        if !page.exists {
            let link = app.button(TestID.Settings.pageLink("advanced"))
            if !link.exists {
                let gear = app.button(TestID.Sidebar.settings)
                if !gear.exists || !gear.isHittable { revealSidebar() }
                gear.padTap(file: file, line: line)
                app.element(TestID.Settings.root).waitToExist(20, file: file, line: line)
            }
            app.element(TestID.Settings.pageLink("advanced")).padTap(file: file, line: line)
        }
        page.waitToExist(15, file: file, line: line)
    }

    /// Back from a dashboard page to the Account page, by the bar's back
    /// button as a person would.
    private func backToAccount(file: StaticString = #filePath, line: UInt = #line) {
        let page = app.element(TestID.Settings.pageRoot("advanced"))
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists { back.padTap(file: file, line: line) }
        if !page.waitForExistence(timeout: 5) { openAccountPage(file: file, line: line) }
    }

    private func row(_ page: String) -> XCUIElement {
        app.descendants(matching: .any)[TestID.Admin.pageLink(page)]
    }

    private func bring(_ element: XCUIElement) {
        var n = 0
        while !isOnScreen(element) && n < 16 {
            let page = app.element(TestID.Settings.pageRoot("advanced"))
            if n < 8 { page.swipeUp() } else { page.swipeDown() }
            n += 1
        }
    }

    private func openDashboardPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = row(page)
        bring(link)
        link.padTap(file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(20, file: file, line: line)
    }

    func testDashboardIsAbsentForAnOrdinaryAccount() {
        launchHome()
        openAccountPage()
        // The flag is asked for with the connection check; give it the time
        // an administrator's rows take to appear, then look.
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
        revealSidebar()
        openAccountPage()
        // The rows are at the foot of Advanced: scroll for them.
        XCTAssertTrue(eventually(20) { self.bring(self.row("overview")); return self.row("overview").exists },
                      "no Server Dashboard rows for an administrator")
        // The list is lazy: rows below the fold join the tree once scrolled to.
        for page in Self.pages {
            bring(row(page))
            XCTAssertTrue(row(page).exists, "no \(page) row")
        }
        attachScreenshot("account, administrator")

        openDashboardPage("overview")
        XCTAssertTrue(app.element(TestID.Admin.overviewServerName).waitForExistence(timeout: 20), "overview never loaded")
        XCTAssertTrue(text(app.element(TestID.Admin.overviewVersion)).contains("."), "no version")
        attachScreenshot("overview")
        backToAccount()

        openDashboardPage("sessions")
        let sessions = prefixed("admin.sessions.session.")
        XCTAssertTrue(eventually(20) { sessions.count > 0 }, "no sessions listed")
        XCTAssertTrue(sessions.matching(NSPredicate(format: "label CONTAINS %@", admin.name)).firstMatch.waitForExistence(timeout: 10),
                      "this iPad's own session isn't listed")
        attachScreenshot("sessions")
        backToAccount()

        openDashboardPage("activity")
        let entries = prefixed("admin.activity.entry.")
        XCTAssertTrue(eventually(20) { entries.count > 0 }, "no activity listed")
        attachScreenshot("activity")
        backToAccount()

        openDashboardPage("logs")
        let files = prefixed("admin.logs.file.")
        XCTAssertTrue(eventually(20) { files.count > 0 }, "no log files listed")
        files.firstMatch.padTap()
        app.element(TestID.Admin.logReader).waitToExist(30)
        let lines = prefixed("admin.log.line.")
        XCTAssertTrue(eventually(30) { lines.count > 0 }, "the log file shows no lines")
        XCTAssertTrue(app.descendants(matching: .any)[TestID.Admin.logShare].exists, "no Share for the log")
        attachScreenshot("log file")
    }
}
#endif
