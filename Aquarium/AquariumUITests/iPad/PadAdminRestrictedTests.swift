//  The server dashboard on the iPad as an administrator who isn't given
//  every library and may not control other people's sessions
//  (`AdminRestrictedAdmin`): every page, a scan of a library it isn't given
//  and a message it may not send each leave the dashboard in place, and the
//  last two say why. Nothing runs on the server: it refuses both. The
//  account is deleted in tearDown.

#if os(iOS)
import XCTest

final class PadAdminRestrictedTests: PadUITestCase {
    private var adminAPI: JellyfinAPI!
    private var account: QA.Account?
    private var target: AdminTarget?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard let admin = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        adminAPI = try JellyfinAPI.signIn(admin)
        account = try AdminRestrictedAdmin.make(adminAPI)
    }

    override func tearDownWithError() throws {
        target?.stop()
        AdminRestrictedAdmin.delete(account, adminAPI)
        try super.tearDownWithError()
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + (e.value as? String ?? "")
    }

    @discardableResult
    private func reach(_ element: XCUIElement, in root: String) -> XCUIElement {
        func onScreen() -> Bool {
            guard element.exists else { return false }
            var screen = app.windows.firstMatch.frame
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists { screen.size.height = min(screen.height, keyboard.frame.minY - screen.minY) }
            return screen.contains(CGPoint(x: element.frame.midX, y: element.frame.midY))
        }
        var n = 0
        while !onScreen() && n < 24 {
            if n < 12 { app.element(root).swipeUp() } else { app.element(root).swipeDown() }
            n += 1
        }
        return element
    }

    private func back() { app.navigationBars.buttons.element(boundBy: 0).padTap() }

    private func openAccount(launching: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        if launching {
            launch(account: account)
            app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
            revealSidebar()
            app.button(TestID.Sidebar.settings).padTap(file: file, line: line)
            app.element(TestID.Settings.root).waitToExist(20, file: file, line: line)
        }
        let accountRoot = TestID.Settings.pageRoot("account")
        if !app.element(accountRoot).exists {
            app.element(TestID.Settings.pageLink("account")).padTap(file: file, line: line)
        }
        app.element(accountRoot).waitToExist(15, file: file, line: line)
    }

    private func openPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let accountRoot = TestID.Settings.pageRoot("account")
        let link = any(TestID.Admin.pageLink(page))
        XCTAssertTrue(reached(20) { self.reach(link, in: accountRoot) }, "can't reach the \(page) row", file: file, line: line)
        link.padTap(file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    /// No "not an administrator" on the page, then back `levels` screens to
    /// Account (a dashboard page is one, a library's page two), where the
    /// dashboard's rows must still be.
    private func assertDashboardStays(after what: String, levels: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(any(TestID.Admin.notAllowed).exists, "\(what): the page says not an administrator", file: file, line: line)
        for _ in 0..<levels {
            back()
            sleep(1)
        }
        openAccount(launching: false, file: file, line: line)
        let overview = any(TestID.Admin.pageLink("overview"))
        XCTAssertTrue(reached(10) { self.reach(overview, in: TestID.Settings.pageRoot("account")) },
                      "\(what): the dashboard's rows left the Account page", file: file, line: line)
    }

    func testEveryPageKeepsTheDashboardForARestrictedAdministrator() throws {
        // Sixteen pages, each opened from Settings and back: about 40 s a
        // page, past the plan's 10-minute allowance (2026-12-16).
        executionTimeAllowance = 25 * 60
        let account = try XCTUnwrap(account)
        openAccount()
        for page in AdminRestrictedAdmin.pages {
            openPage(page)
            sleep(page == "libraries" ? 8 : 3)
            if page == "libraries" { attachScreenshot("libraries, restricted administrator") }
            assertDashboardStays(after: page)
        }
        XCTAssertTrue(AdminRestrictedAdmin.isAdministrator(account, adminAPI), "the account itself was changed")
    }

    func testRefusedScanAndMessageSayWhyAndKeepTheDashboard() throws {
        let target = try AdminTarget.start(playing: true)
        self.target = target
        openAccount()

        openPage("libraries")
        let books = any(TestID.Admin.library("Books"))
        XCTAssertTrue(reached(30) { self.reach(books, in: TestID.Admin.pageRoot("libraries")) }, "Books isn't listed")
        books.padTap()
        app.element(TestID.Admin.libraryRoot).waitToExist(30)
        let scan = any(TestID.Admin.libraryScan)
        reach(scan, in: TestID.Admin.libraryRoot).padTap()
        if !any(TestID.Admin.libraryError).waitForExistence(timeout: 3) {
            waitForToast(containing: "can't see this library")
        } else {
            XCTAssertTrue(said(any(TestID.Admin.libraryError)).contains("can't see this library"))
        }
        attachScreenshot("scan refused")
        assertDashboardStays(after: "a refused scan", levels: 2)

        openPage("sessions")
        let root = TestID.Admin.pageRoot("sessions")
        let message = any(TestID.Admin.sessionMessage(target.sessionId))
        XCTAssertTrue(reached(20) { self.reach(message, in: root) }, "no Message for the stand-in session")
        message.padTap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no message box")
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText("aqtest restricted")
        alert.buttons.matching(identifier: TestID.Admin.messageSend).firstMatch.tap()
        waitForToast(containing: "control other people")
        XCTAssertTrue(target.messages.isEmpty, "the server delivered it after all: \(target.messages)")
        attachScreenshot("message refused")
        assertDashboardStays(after: "a refused message")
    }
}
#endif
