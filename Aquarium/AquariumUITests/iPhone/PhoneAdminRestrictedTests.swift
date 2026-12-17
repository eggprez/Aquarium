//  The server dashboard on the phone as an administrator who isn't given
//  every library and may not control other people's sessions
//  (`AdminRestrictedAdmin`). On 2026-12-05 such an administrator was turned
//  out of the dashboard by opening Libraries; this walks every page as one
//  and checks after each that the dashboard is still there.
//
//  On the server it only scans a library the account isn't given (which the
//  server refuses, so nothing runs) and messages the test's own stand-in
//  session (refused too). The account is deleted in tearDown.

#if os(iOS)
import XCTest

final class PhoneAdminRestrictedTests: PhoneSettingsDriverCase {
    private var adminAPI: JellyfinAPI!
    private var account: QA.Account?
    private var target: AdminTarget?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try standardOnly()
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

    private func open(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = any(TestID.Admin.pageLink(page))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(link).exists }, "no \(page) row", file: file, line: line)
        link.tapNow(20, file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func backToAccount(file: StaticString = #filePath, line: UInt = #line) {
        backToSettingsList(file: file, line: line)
        openSettingsPage("account", file: file, line: line)
    }

    /// The page shows no "not an administrator", and the Account page still
    /// has the dashboard's rows.
    private func assertDashboardStays(after what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(any(TestID.Admin.notAllowed).exists, "\(what): the page says not an administrator", file: file, line: line)
        backToAccount(file: file, line: line)
        let overview = any(TestID.Admin.pageLink("overview"))
        XCTAssertTrue(eventually(timeout: 10) { self.bring(overview).exists },
                      "\(what): the dashboard's rows left the Account page", file: file, line: line)
    }

    func testEveryPageKeepsTheDashboardForARestrictedAdministrator() throws {
        // Sixteen pages, each opened from Settings and back: about 40 s a
        // page, past the plan's 10-minute allowance (2026-12-16).
        executionTimeAllowance = 25 * 60
        let account = try XCTUnwrap(account)
        launchHome(account: account)
        openSettings(page: "account")
        XCTAssertTrue(eventually(timeout: 20) { self.bring(self.any(TestID.Admin.pageLink("overview"))).exists },
                      "no dashboard rows for an administrator not given every library")

        for page in AdminRestrictedAdmin.pages {
            open(page)
            // Long enough for every load on the page, the library counts included.
            sleep(page == "libraries" ? 8 : 3)
            if page == "libraries" { attachScreenshot("libraries, restricted administrator") }
            assertDashboardStays(after: page)
        }
        XCTAssertTrue(AdminRestrictedAdmin.isAdministrator(account, adminAPI), "the account itself was changed")
    }

    func testScanningALibraryNotGivenSaysWhyAndKeepsTheDashboard() throws {
        let account = try XCTUnwrap(account)
        launchHome(account: account)
        openSettings(page: "account")
        open("libraries")
        let books = any(TestID.Admin.library("Books"))
        XCTAssertTrue(eventually(timeout: 30) { self.bring(books).exists }, "Books isn't listed")
        books.tapNow(10)
        app.element(TestID.Admin.libraryRoot).waitToExist(30)
        let scan = any(TestID.Admin.libraryScan)
        bring(scan).tapNow(10)
        let words = toastText(timeout: 15) ?? said(any(TestID.Admin.libraryError))
        XCTAssertTrue(words.contains("can't see this library"), "no reason given: \(words)")
        attachScreenshot("scan refused")
        assertDashboardStays(after: "a refused scan")
    }

    func testAMessageWithoutRemoteControlSaysWhyAndKeepsTheDashboard() throws {
        let account = try XCTUnwrap(account)
        let target = try AdminTarget.start(playing: true)
        self.target = target
        launchHome(account: account)
        openSettings(page: "account")
        open("sessions")
        let message = any(TestID.Admin.sessionMessage(target.sessionId))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(message).exists }, "no Message for the stand-in session")
        message.tapNow(10)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no message box")
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText("aqtest restricted")
        alert.buttons.matching(identifier: TestID.Admin.messageSend).firstMatch.tap()
        let words = toastText(timeout: 15) ?? ""
        XCTAssertTrue(words.contains("control other people"), "no reason given: \(words)")
        XCTAssertTrue(target.messages.isEmpty, "the server delivered it after all: \(target.messages)")
        attachScreenshot("message refused")
        assertDashboardStays(after: "a refused message")
    }
}
#endif
