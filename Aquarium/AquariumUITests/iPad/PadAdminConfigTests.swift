//  The server dashboard's phase 5 pages on the iPad, as suite-admin against
//  the QA server. The server's transcoding, network, general and Live TV
//  settings are only ever read (`AdminTestConfig.Guard` puts any change back
//  and fails the test): each page opens with the server's own values;
//  Networking refuses a port past 65535 and asks first, with a warning,
//  before a port change (cancelled; the server keeps its port); Branding's
//  sign-in message is changed, read back from the server and on the
//  reopened page, and put back.

#if os(iOS)
import XCTest

final class PadAdminConfigTests: PadUITestCase {
    private var adminAPI: JellyfinAPI!
    private var guardian: AdminTestConfig.Guard?
    private var branding: [String: Any]?

    override func setUpWithError() throws {
        try super.setUpWithError()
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

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + (e.value as? String ?? "")
    }

    /// Scrolls the page `root` until `element` is on screen (above the
    /// keyboard): down, then back up.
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

    private func openAccount(file: StaticString = #filePath, line: UInt = #line) {
        launch(account: QA.account(named: "suite-admin"))
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        revealSidebar()
        app.button(TestID.Sidebar.settings).padTap(file: file, line: line)
        app.element(TestID.Settings.root).waitToExist(20, file: file, line: line)
        app.element(TestID.Settings.pageLink("account")).padTap(file: file, line: line)
        app.element(TestID.Settings.pageRoot("account")).waitToExist(15, file: file, line: line)
    }

    private func openPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let account = TestID.Settings.pageRoot("account")
        let link = any(TestID.Admin.pageLink(page))
        app.element(account).waitToExist(15, file: file, line: line)
        XCTAssertTrue(reach(link, in: account).exists, "can't reach the \(page) row", file: file, line: line)
        link.padTap(file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func field(_ id: String) -> XCUIElement { any(TestID.Admin.configField(id)) }

    private func expectField(_ id: String, _ expected: String, on page: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = field(id)
        XCTAssertTrue(eventually(30) { self.reach(element, in: TestID.Admin.pageRoot(page)).exists }, "no \(id) field", file: file, line: line)
        XCTAssertTrue(eventually(10) { (element.value as? String ?? "") == expected },
                      "\(id) shows \(element.value ?? "nothing"), the server has \(expected)", file: file, line: line)
    }

    func testEachPageLoadsWithTheServersValues() throws {
        openAccount()

        openPage("general")
        expectField("LibraryMonitorDelay", AdminTestConfig.shown(nil, "LibraryMonitorDelay", adminAPI), on: "general")
        attachScreenshot("general")
        back()

        openPage("playback")
        expectField("H264Crf", AdminTestConfig.shown("encoding", "H264Crf", adminAPI), on: "playback")
        attachScreenshot("playback")
        back()

        openPage("networking")
        expectField("InternalHttpPort", AdminTestConfig.shown("network", "InternalHttpPort", adminAPI), on: "networking")
        attachScreenshot("networking")
        back()

        openPage("branding")
        let splash = app.switches[TestID.Admin.configField("SplashscreenEnabled")]
        XCTAssertTrue(eventually(30) { self.reach(splash, in: TestID.Admin.pageRoot("branding")).exists }, "no splash screen switch")
        let on = AdminTestConfig.object("branding", adminAPI)["SplashscreenEnabled"] as? Bool ?? false
        XCTAssertEqual(splash.value as? String, on ? "1" : "0")
        back()

        openPage("liveTV")
        let livetv = AdminTestConfig.object("livetv", adminAPI)
        if let id = (livetv["TunerHosts"] as? [[String: Any]])?.first?["Id"] as? String {
            XCTAssertTrue(eventually(30) { self.reach(self.any(TestID.Admin.tuner(id)), in: TestID.Admin.pageRoot("liveTV")).exists },
                          "the QA tuner isn't listed")
        }
        attachScreenshot("live tv")
        expectField("PrePaddingSeconds", String((livetv["PrePaddingSeconds"] as? Int ?? 0) / 60), on: "liveTV")
    }

    func testNetworkingRefusesABadPortAndWarnsBeforeCuttingAquariumOff() throws {
        openAccount()
        openPage("networking")
        let root = TestID.Admin.pageRoot("networking")
        let current = AdminTestConfig.shown("network", "InternalHttpPort", adminAPI)
        expectField("InternalHttpPort", current, on: "networking")
        let port = reach(field("InternalHttpPort"), in: root)
        let save = app.buttons[TestID.Admin.configSave]

        AdminTestItems.replaceText(in: port, with: "70000", app)
        let problem = any(TestID.Admin.configProblem("InternalHttpPort"))
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "70000 wasn't refused")
        XCTAssertTrue(said(problem).contains("65535"), said(problem))
        XCTAssertFalse(save.isEnabled, "Save is on with a port past 65535")
        attachScreenshot("bad port")

        let other = current == "8197" ? "8198" : "8197"
        AdminTestItems.replaceText(in: port, with: other, app)
        XCTAssertTrue(eventually(10) { !problem.exists }, "the problem stayed")
        XCTAssertTrue(eventually(10) { save.isEnabled }, "Save stays off for a good port")
        save.padTap()

        app.element(TestID.Admin.configConfirm).waitToExist(15)
        let warning = any(TestID.Admin.configWarning)
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "no warning before a port change")
        if URL(string: QA.server)?.port.map(String.init) == current {
            XCTAssertTrue(said(warning).contains(current), "the warning doesn't name Aquarium's port: \(said(warning))")
        }
        attachScreenshot("warning")
        app.buttons[TestID.Admin.configConfirmCancel].padTap()
        XCTAssertTrue(eventually(10) { !self.app.element(TestID.Admin.configConfirm).exists }, "Cancel left the question up")
        XCTAssertEqual(AdminTestConfig.shown("network", "InternalHttpPort", adminAPI), current, "the port was sent")
    }

    func testBrandingSignInMessageChangesReadsBackAndIsRestored() throws {
        branding = AdminTestConfig.object("branding", adminAPI)
        let before = AdminTestConfig.signInMessage(adminAPI) ?? ""
        let message = AdminTestConfig.freshMessage()
        let root = TestID.Admin.pageRoot("branding")
        openAccount()
        openPage("branding")

        let field = reach(field("LoginDisclaimer"), in: root)
        XCTAssertTrue(field.waitForExistence(timeout: 30), "no sign-in message field")
        AdminTestItems.replaceText(in: field, with: message, app)
        let save = app.buttons[TestID.Admin.configSave]
        XCTAssertTrue(eventually(10) { save.isEnabled }, "Save stays off")
        save.padTap()
        XCTAssertTrue(eventually(20) { AdminTestConfig.signInMessage(self.adminAPI) == message }, "the server never got the message")
        XCTAssertTrue(eventually(10) { (save.value as? String) == "Saved" }, "Save never said Saved")

        // Read back on the page, opened again.
        back()
        openPage("branding")
        let reopened = reach(self.field("LoginDisclaimer"), in: root)
        XCTAssertTrue(eventually(30) { (reopened.value as? String) == message }, "the page doesn't show the saved message")
        attachScreenshot("saved message")

        AdminTestItems.replaceText(in: reopened, with: before, app)
        XCTAssertTrue(eventually(10) { save.isEnabled }, "Save stays off")
        save.padTap()
        XCTAssertTrue(eventually(20) { (AdminTestConfig.signInMessage(self.adminAPI) ?? "") == before }, "the message wasn't put back")
    }
}
#endif
