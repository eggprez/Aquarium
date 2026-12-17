//  The server dashboard's phase 5 pages on the Mac, as suite-admin against
//  the QA server, each in its own window. The server's transcoding, network,
//  general and Live TV settings are only ever read (`AdminTestConfig.Guard`
//  puts any change back and fails the test): each page opens with the
//  server's own values; Networking refuses a port past 65535 and asks first,
//  with a warning, before a port change (cancelled; the server keeps its
//  port); Branding's sign-in message is changed, read back from the server
//  and in a new window, and put back.

#if os(macOS)
import XCTest

final class MacAdminConfigTests: MacUITestCase {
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

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Label and value: a combined row keeps its text in the value on a Mac.
    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + "\(e.value ?? "")"
    }

    private func windowWith(_ id: String) -> XCUIElement {
        app.windows.containing(.any, identifier: id).firstMatch
    }

    /// The Account tab of Settings, scrolled to `page`'s row, which opens
    /// the page in a window of its own.
    private func openPage(_ page: String, launching: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        if launching {
            launch(account: QA.account(named: "suite-admin"))
            app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        }
        if !app.element(TestID.Settings.window).exists {
            app.typeKey(",", modifierFlags: .command)
            app.element(TestID.Settings.window).waitToExist(20, file: file, line: line)
            let account = any(TestID.Settings.pageLink("account"))
            if account.waitForExistence(timeout: 5) { account.click() } else { app.toolbars.buttons["Account"].firstMatch.click() }
        }
        raiseSettings(file: file, line: line)       // over any page window left open
        let link = any(TestID.Admin.pageLink(page))
        link.waitToExist(20, file: file, line: line)
        // The Account pane scrolls inside a fixed height; phase 5 is the last group.
        let window = settingsWindow
        var n = 0
        while !link.isHittable, n < 24 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).scroll(byDeltaX: 0, deltaY: -300)
            n += 1
        }
        XCTAssertTrue(link.isHittable, "the \(page) row can't be reached", file: file, line: line)
        link.click()
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func closeWindow(_ root: String) {
        let window = windowWith(root)
        if window.exists { window.buttons[XCUIIdentifierCloseWindow].firstMatch.click() }
    }

    private func field(_ id: String) -> XCUIElement { any(TestID.Admin.configField(id)) }

    private func reach(_ element: XCUIElement, in root: String) -> XCUIElement {
        if element.waitForExistence(timeout: 20) { scrollIntoView(element, window: windowWith(root)) }
        return element
    }

    /// Replace what a field holds: select all, then type (or delete).
    private func replace(_ element: XCUIElement, with text: String) {
        element.click()
        element.typeKey("a", modifierFlags: .command)
        element.typeText(text.isEmpty ? XCUIKeyboardKey.delete.rawValue : text)
    }

    private func expectField(_ id: String, _ expected: String, on page: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = reach(field(id), in: TestID.Admin.pageRoot(page))
        XCTAssertTrue(element.exists, "no \(id) field", file: file, line: line)
        XCTAssertTrue(eventually(10) { "\(element.value ?? "")" == expected },
                      "\(id) shows \(element.value ?? "nothing"), the server has \(expected)", file: file, line: line)
    }

    func testEachPageLoadsWithTheServersValues() throws {
        openPage("general")
        expectField("LibraryMonitorDelay", AdminTestConfig.shown(nil, "LibraryMonitorDelay", adminAPI), on: "general")
        attachScreenshot("general")
        closeWindow(TestID.Admin.pageRoot("general"))

        openPage("playback", launching: false)
        expectField("H264Crf", AdminTestConfig.shown("encoding", "H264Crf", adminAPI), on: "playback")
        attachScreenshot("playback")
        closeWindow(TestID.Admin.pageRoot("playback"))

        openPage("networking", launching: false)
        expectField("InternalHttpPort", AdminTestConfig.shown("network", "InternalHttpPort", adminAPI), on: "networking")
        attachScreenshot("networking")
        closeWindow(TestID.Admin.pageRoot("networking"))

        openPage("branding", launching: false)
        let splash = reach(field("SplashscreenEnabled"), in: TestID.Admin.pageRoot("branding"))
        XCTAssertTrue(splash.exists, "no splash screen switch")
        let on = AdminTestConfig.object("branding", adminAPI)["SplashscreenEnabled"] as? Bool ?? false
        XCTAssertEqual("\(splash.value ?? "")", on ? "1" : "0")
        closeWindow(TestID.Admin.pageRoot("branding"))

        openPage("liveTV", launching: false)
        let livetv = AdminTestConfig.object("livetv", adminAPI)
        if let id = (livetv["TunerHosts"] as? [[String: Any]])?.first?["Id"] as? String {
            XCTAssertTrue(eventually(30) { self.any(TestID.Admin.tuner(id)).exists }, "the QA tuner isn't listed")
        }
        attachScreenshot("live tv")
        expectField("PrePaddingSeconds", String((livetv["PrePaddingSeconds"] as? Int ?? 0) / 60), on: "liveTV")
    }

    func testNetworkingRefusesABadPortAndWarnsBeforeCuttingAquariumOff() throws {
        openPage("networking")
        let current = AdminTestConfig.shown("network", "InternalHttpPort", adminAPI)
        expectField("InternalHttpPort", current, on: "networking")
        let port = field("InternalHttpPort")
        let save = any(TestID.Admin.configSave)

        replace(port, with: "70000")
        let problem = any(TestID.Admin.configProblem("InternalHttpPort"))
        XCTAssertTrue(problem.waitForExistence(timeout: 10), "70000 wasn't refused")
        XCTAssertTrue(said(problem).contains("65535"), said(problem))
        XCTAssertFalse(save.isEnabled, "Save is on with a port past 65535")
        attachScreenshot("bad port")

        let other = current == "8197" ? "8198" : "8197"
        replace(port, with: other)
        XCTAssertTrue(eventually(10) { !problem.exists }, "the problem stayed")
        XCTAssertTrue(eventually(10) { save.isEnabled }, "Save stays off for a good port")
        save.click()

        app.element(TestID.Admin.configConfirm).waitToExist(15)
        let warning = any(TestID.Admin.configWarning)
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "no warning before a port change")
        if URL(string: QA.server)?.port.map(String.init) == current {
            XCTAssertTrue(said(warning).contains(current), "the warning doesn't name Aquarium's port: \(said(warning))")
        }
        attachScreenshot("warning")
        any(TestID.Admin.configConfirmCancel).click()
        XCTAssertTrue(eventually(10) { !self.app.element(TestID.Admin.configConfirm).exists }, "Cancel left the question up")
        XCTAssertEqual(AdminTestConfig.shown("network", "InternalHttpPort", adminAPI), current, "the port was sent")
    }

    func testBrandingSignInMessageChangesReadsBackAndIsRestored() throws {
        branding = AdminTestConfig.object("branding", adminAPI)
        let before = AdminTestConfig.signInMessage(adminAPI) ?? ""
        let message = AdminTestConfig.freshMessage()
        let root = TestID.Admin.pageRoot("branding")
        openPage("branding")

        let messageField = reach(field("LoginDisclaimer"), in: root)
        XCTAssertTrue(messageField.exists, "no sign-in message field")
        replace(messageField, with: message)
        let save = any(TestID.Admin.configSave)
        XCTAssertTrue(eventually(10) { save.isEnabled }, "Save stays off")
        save.click()
        XCTAssertTrue(eventually(20) { AdminTestConfig.signInMessage(self.adminAPI) == message }, "the server never got the message")

        // Read back in a new window.
        closeWindow(root)
        openPage("branding", launching: false)
        let reopened = reach(field("LoginDisclaimer"), in: root)
        XCTAssertTrue(eventually(30) { "\(reopened.value ?? "")" == message }, "the page doesn't show the saved message")
        attachScreenshot("saved message")

        replace(reopened, with: before)
        XCTAssertTrue(eventually(10) { save.isEnabled }, "Save stays off")
        save.click()
        XCTAssertTrue(eventually(20) { (AdminTestConfig.signInMessage(self.adminAPI) ?? "") == before }, "the message wasn't put back")
    }
}
#endif
