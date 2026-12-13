//  The server dashboard's phase 5 pages on the phone, as suite-admin against
//  the QA server. The server's transcoding, network, general and Live TV
//  settings are only ever read (`AdminTestConfig.Guard` puts any change back
//  and fails the test):
//  - General, Playback, Networking, Branding and Live TV each open with the
//    server's own values.
//  - Networking refuses a port past 65535 (Save off, the problem shown), and
//    a valid new port asks first, warning that it would cut Aquarium off:
//    the test cancels there, and the server still has its port.
//  - Branding's sign-in message is changed, read back from the server and on
//    the reopened page, and put back the same way (and in tearDown).

#if os(iOS)
import XCTest

final class PhoneAdminConfigTests: PhoneSettingsDriverCase {
    private var adminAPI: JellyfinAPI!
    private var guardian: AdminTestConfig.Guard?
    private var branding: [String: Any]?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try standardOnly()
        guard let admin = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        adminAPI = try JellyfinAPI.signIn(admin)
        guardian = AdminTestConfig.Guard([nil, "encoding", "network", "livetv"], adminAPI)
    }

    override func tearDownWithError() throws {
        if let adminAPI, let branding { AdminTestConfig.restoreBranding(branding, adminAPI) }
        guardian?.restore()
        try super.tearDownWithError()
    }

    private func openAccount() {
        launchHome(account: QA.account(named: "suite-admin"))
        openSettings(page: "advanced")
    }

    private func openPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = any(TestID.Admin.pageLink(page))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(link).exists }, "no \(page) row", file: file, line: line)
        link.tapNow(20, file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func field(_ id: String) -> XCUIElement { app.textFields[TestID.Admin.configField(id)] }

    /// The field shows `expected` once the page has loaded.
    private func expectField(_ id: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = field(id)
        XCTAssertTrue(eventually(timeout: 30) { self.bring(element).exists }, "no \(id) field", file: file, line: line)
        XCTAssertTrue(eventually(timeout: 10) { (element.value as? String ?? "") == expected },
                      "\(id) shows \(element.value ?? "nothing"), the server has \(expected)", file: file, line: line)
    }

    func testEachPageLoadsWithTheServersValues() throws {
        openAccount()

        openPage("general")
        expectField("LibraryMonitorDelay", AdminTestConfig.shown(nil, "LibraryMonitorDelay", adminAPI))
        attachScreenshot("general")
        back()

        openPage("playback")
        expectField("H264Crf", AdminTestConfig.shown("encoding", "H264Crf", adminAPI))
        attachScreenshot("playback")
        back()

        openPage("networking")
        expectField("InternalHttpPort", AdminTestConfig.shown("network", "InternalHttpPort", adminAPI))
        attachScreenshot("networking")
        back()

        openPage("branding")
        let splash = app.switches[TestID.Admin.configField("SplashscreenEnabled")]
        XCTAssertTrue(eventually(timeout: 30) { self.bring(splash).exists }, "no splash screen switch")
        let on = AdminTestConfig.object("branding", adminAPI)["SplashscreenEnabled"] as? Bool ?? false
        XCTAssertEqual(splash.value as? String, on ? "1" : "0")
        back()

        openPage("liveTV")
        let tuners = AdminTestConfig.object("livetv", adminAPI)["TunerHosts"] as? [[String: Any]] ?? []
        if let id = tuners.first?["Id"] as? String {
            XCTAssertTrue(eventually(timeout: 30) { self.bring(self.any(TestID.Admin.tuner(id))).exists }, "the QA tuner isn't listed")
        }
        attachScreenshot("live tv")
        let padding = (AdminTestConfig.object("livetv", adminAPI)["PrePaddingSeconds"] as? Int ?? 0) / 60
        expectField("PrePaddingSeconds", String(padding))
    }

    func testNetworkingRefusesABadPortAndWarnsBeforeCuttingAquariumOff() throws {
        openAccount()
        openPage("networking")
        let current = AdminTestConfig.shown("network", "InternalHttpPort", adminAPI)
        expectField("InternalHttpPort", current)
        let port = bring(field("InternalHttpPort"))
        let save = app.buttons[TestID.Admin.configSave]

        AdminTestItems.replaceText(in: port, with: "70000", app)
        let problem = any(TestID.Admin.configProblem("InternalHttpPort"))
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "70000 wasn't refused")
        XCTAssertTrue(said(problem).contains("65535"), said(problem))
        XCTAssertFalse(save.isEnabled, "Save is on with a port past 65535")
        attachScreenshot("bad port")

        let other = current == "8197" ? "8198" : "8197"
        AdminTestItems.replaceText(in: port, with: other, app)
        XCTAssertTrue(eventually(timeout: 10) { !problem.exists }, "the problem stayed")
        XCTAssertTrue(eventually(timeout: 10) { save.isEnabled }, "Save stays off for a good port")
        save.tap()

        app.element(TestID.Admin.configConfirm).waitToExist(15)
        let warning = any(TestID.Admin.configWarning)
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "no warning before a port change")
        if URL(string: QA.server)?.port.map(String.init) == current {
            XCTAssertTrue(said(warning).contains(current), "the warning doesn't name Aquarium's port: \(said(warning))")
        }
        attachScreenshot("warning")
        app.buttons[TestID.Admin.configConfirmCancel].tap()
        XCTAssertTrue(eventually(timeout: 10) { !self.app.element(TestID.Admin.configConfirm).exists }, "Cancel left the question up")
        XCTAssertEqual(AdminTestConfig.shown("network", "InternalHttpPort", adminAPI), current, "the port was sent")
    }

    func testBrandingSignInMessageChangesReadsBackAndIsRestored() throws {
        branding = AdminTestConfig.object("branding", adminAPI)
        let before = AdminTestConfig.signInMessage(adminAPI) ?? ""
        let message = AdminTestConfig.freshMessage()
        openAccount()
        openPage("branding")

        let field = any(TestID.Admin.configField("LoginDisclaimer"))
        XCTAssertTrue(eventually(timeout: 30) { self.bring(field).exists }, "no sign-in message field")
        AdminTestItems.replaceText(in: field, with: message, app)
        XCTAssertTrue(eventually(timeout: 10) { self.any(TestID.Admin.configChange("LoginDisclaimer")).exists }, "the change isn't listed")
        let save = app.buttons[TestID.Admin.configSave]
        XCTAssertTrue(eventually(timeout: 10) { save.isEnabled }, "Save stays off")
        save.tap()
        XCTAssertTrue(eventually(timeout: 20) { AdminTestConfig.signInMessage(self.adminAPI) == message }, "the server never got the message")
        XCTAssertTrue(eventually(timeout: 10) { (save.value as? String) == "Saved" }, "Save never said Saved")

        // Read back on the page, opened again.
        back()
        openPage("branding")
        let reopened = any(TestID.Admin.configField("LoginDisclaimer"))
        XCTAssertTrue(eventually(timeout: 30) { (self.bring(reopened).value as? String) == message }, "the page doesn't show the saved message")
        attachScreenshot("saved message")

        // Put it back through the app.
        AdminTestItems.replaceText(in: reopened, with: before, app)
        XCTAssertTrue(eventually(timeout: 10) { save.isEnabled }, "Save stays off")
        save.tap()
        XCTAssertTrue(eventually(timeout: 20) { (AdminTestConfig.signInMessage(self.adminAPI) ?? "") == before }, "the message wasn't put back")
    }
}
#endif
