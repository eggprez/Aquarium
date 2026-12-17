//  The server dashboard on the Mac as an administrator who isn't given every
//  library and may not control other people's sessions
//  (`AdminRestrictedAdmin`): every page (each in its own window), a scan of
//  a library it isn't given and a message it may not send each leave the
//  dashboard's rows in Settings › Account, and the last two say why. Nothing
//  runs on the server: it refuses both. The account is deleted in tearDown.

#if os(macOS)
import XCTest

final class MacAdminRestrictedTests: MacUITestCase {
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

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + "\(e.value ?? "")"
    }

    private func windowWith(_ id: String) -> XCUIElement {
        app.windows.containing(.any, identifier: id).firstMatch
    }

    private func launchAndOpenAccount(file: StaticString = #filePath, line: UInt = #line) {
        launch(account: account)
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        app.typeKey(",", modifierFlags: .command)
        app.element(TestID.Settings.window).waitToExist(20, file: file, line: line)
        let link = any(TestID.Settings.pageLink("account"))
        if link.waitForExistence(timeout: 5) { link.click() } else { app.toolbars.buttons["Account"].firstMatch.click() }
    }

    /// Scrolls the Account pane to `page`'s row, up first then down, and
    /// answers whether it can be clicked.
    @discardableResult
    private func reachRow(_ page: String) -> XCUIElement {
        raiseSettings()                             // over any page window left open
        let link = any(TestID.Admin.pageLink(page))
        _ = link.waitForExistence(timeout: 20)
        let pane = settingsWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        for n in 0..<30 where !link.isHittable {
            pane.scroll(byDeltaX: 0, deltaY: n < 10 ? 300 : -300)
        }
        return link
    }

    private func openPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = reachRow(page)
        XCTAssertTrue(link.isHittable, "the \(page) row can't be reached", file: file, line: line)
        link.click()
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    /// No "not an administrator" in the page's window; that window closed;
    /// the dashboard's rows still in Settings › Account.
    private func assertDashboardStays(after what: String, page: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(any(TestID.Admin.notAllowed).exists, "\(what): the page says not an administrator", file: file, line: line)
        let window = windowWith(TestID.Admin.pageRoot(page))
        if window.exists {
            window.click()
            app.typeKey("w", modifierFlags: .command)
        }
        XCTAssertTrue(eventually(10) { self.any(TestID.Admin.pageLink("overview")).exists },
                      "\(what): the dashboard's rows left the Account pane", file: file, line: line)
    }

    func testEveryPageKeepsTheDashboardForARestrictedAdministrator() throws {
        let account = try XCTUnwrap(account)
        launchAndOpenAccount()
        for page in AdminRestrictedAdmin.pages {
            openPage(page)
            sleep(page == "libraries" ? 8 : 3)
            if page == "libraries" { attachScreenshot("libraries, restricted administrator") }
            assertDashboardStays(after: page, page: page)
        }
        XCTAssertTrue(AdminRestrictedAdmin.isAdministrator(account, adminAPI), "the account itself was changed")
    }

    func testRefusedScanAndMessageSayWhyAndKeepTheDashboard() throws {
        let target = try AdminTarget.start(playing: true)
        self.target = target
        launchAndOpenAccount()

        openPage("libraries")
        let books = any(TestID.Admin.library("Books"))
        XCTAssertTrue(books.waitForExistence(timeout: 30), "Books isn't listed")
        scrollIntoView(books, window: windowWith(TestID.Admin.pageRoot("libraries")))
        books.click()
        app.element(TestID.Admin.libraryRoot).waitToExist(30)
        let scan = any(TestID.Admin.libraryScan)
        scrollIntoView(scan, window: windowWith(TestID.Admin.libraryRoot))
        scan.click()
        let reason = "can't see this library"
        let toast = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", reason, reason)).firstMatch
        XCTAssertTrue(eventually(15) { toast.exists || self.said(self.any(TestID.Admin.libraryError)).contains(reason) },
                      "no reason given for the refused scan")
        attachScreenshot("scan refused")
        assertDashboardStays(after: "a refused scan", page: "libraries")

        openPage("sessions")
        let message = any(TestID.Admin.sessionMessage(target.sessionId))
        XCTAssertTrue(message.waitForExistence(timeout: 20), "no Message for the stand-in session")
        scrollIntoView(message)
        message.click()
        let byId = any(TestID.Admin.messageField)
        let field = byId.waitForExistence(timeout: 5) ? byId
            : (app.sheets.textFields.firstMatch.exists ? app.sheets.textFields.firstMatch : app.dialogs.textFields.firstMatch)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no message box")
        field.click()
        field.typeText("aqtest restricted")
        any(TestID.Admin.messageSend).exists ? any(TestID.Admin.messageSend).click() : app.buttons["Send"].firstMatch.click()
        let refused = "control other people"
        let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", refused, refused)).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 15), "no reason given for the refused message")
        XCTAssertTrue(target.messages.isEmpty, "the server delivered it after all: \(target.messages)")
        attachScreenshot("message refused")
        assertDashboardStays(after: "a refused message", page: "sessions")
    }
}
#endif
