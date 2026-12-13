//  The server dashboard's everyday actions on the Apple TV (phase 2;
//  Views/Admin/AdminTVPages.swift), as suite-admin against the QA server:
//  - Scheduled Tasks lists tasks with the selector in them; pressing
//    Keyframe Extractor runs it, and pressing the library scan twice starts
//    and stops it.
//  - Devices lists devices (read-only on a TV) with this Apple TV marked.
//  - Active Sessions: the test's own stand-in (`AdminTarget`) is messaged
//    and paused from the menu its row opens.
//  - Overview: Restart and Shut Down ask first, naming the server, and Menu
//    says no (never confirmed against the shared QA server: see
//    AdminActionsTests and MANUAL.md).

#if os(tvOS)
import XCTest

final class TVAdminActionsTests: TVSettingsPagesCase {
    private var adminAPI: JellyfinAPI!
    private var target: AdminTarget?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard let admin = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        adminAPI = try JellyfinAPI.signIn(admin)
    }

    override func tearDownWithError() throws {
        target?.stop()
        try super.tearDownWithError()
    }

    private func task(_ key: String) throws -> [String: Any] {
        let list = try adminAPI.json("/ScheduledTasks?isHidden=false") as? [[String: Any]] ?? []
        guard let task = list.first(where: { $0["Key"] as? String == key }) else { throw XCTSkip("no \(key) task") }
        return task
    }

    private func openDashboard(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        launch(account: QA.account(named: "suite-admin"))
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        enterSettings(file: file, line: line)
        openPage("advanced", file: file, line: line)
        waitUntil("Server Dashboard rows", timeout: 20) { [weak self] in
            self?.app.element(TestID.Admin.pageLink(page)).exists == true
        }
        choose(TestID.Admin.pageLink(page), file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    func testTasksRunAndStop() throws {
        openDashboard("tasks")
        let keyframes = TestID.Admin.task("KeyframeExtraction")
        app.element(keyframes).waitToExist(20)
        assertFocusPresent("Scheduled Tasks")
        attachScreenshot("tasks")

        let before = (try task("KeyframeExtraction")["LastExecutionResult"] as? [String: Any])?["EndTimeUtc"] as? String ?? ""
        choose(keyframes)
        waitUntil("Keyframe Extractor ran", timeout: 60) {
            let last = (try? self.task("KeyframeExtraction"))?["LastExecutionResult"] as? [String: Any]
            return (last?["EndTimeUtc"] as? String ?? "") > before
        }

        // The library scan: a press runs it, a second press (while the row
        // says Running) stops it.
        let scan = TestID.Admin.task("RefreshLibrary")
        waitUntil("the scan is idle", timeout: 60) { (try? self.task("RefreshLibrary")["State"] as? String) == "Idle" }
        choose(scan)
        waitUntil("the row says the scan runs", timeout: 10, fail: false) { self.app.element(scan).label.contains("Running") }
        attachScreenshot("scan running")
        if app.element(scan).label.contains("Running") {
            Remote.select()
            waitUntil("the server stopped (or finished) the scan", timeout: 30) {
                (try? self.task("RefreshLibrary")["State"] as? String) != "Running"
            }
        }
        assertFocusPresent("after the scan")
    }

    func testDevicesList() throws {
        openDashboard("devices")
        waitUntil("devices listed", timeout: 90) { self.app.elements(prefix: "admin.devices.device.").count > 0 }
        assertFocusPresent("Devices")
        attachScreenshot("devices")
        XCTAssertFalse(app.element(TestID.Admin.deviceDelete).exists, "a TV only lists devices")
    }

    func testMessageAndPauseASession() throws {
        let target = try AdminTarget.start(playing: true)
        self.target = target
        openDashboard("sessions")
        let row = TestID.Admin.session(target.sessionId)
        app.element(row).waitToExist(20)

        // Pause, from the row's menu.
        choose(row)
        chooseMenuEntry(TestID.Admin.sessionPause(target.sessionId))
        XCTAssertTrue(target.waitFor(command: "Pause"), "no Pause: \(target.playCommands)")
        attachScreenshot("paused")

        // A message: the row's menu, then the box, typed into.
        choose(row)
        chooseMenuEntry(TestID.Admin.sessionMessage(target.sessionId))
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no message box")
        let text = "Hello from the Apple TV \(Int(Date().timeIntervalSince1970) % 100_000)"
        XCTAssertTrue(Remote.focus(on: field, in: app), "couldn't reach the message box")
        Remote.select()
        app.typeText(text)
        attachScreenshot("typed")
        // Out of the keyboard (Menu puts it away and keeps the text; Send is
        // there behind it all along, so its existence says nothing), then Send.
        if app.keyboards.count > 0 || app.buttons["done"].exists {
            Remote.menu()
            waitUntil("the keyboard to go", timeout: 10) { [weak self] in
                (self?.app.keyboards.count ?? 0) == 0 && self?.app.buttons["done"].exists != true
            }
        }
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5), "Menu on the keyboard closed the message box")
        XCTAssertTrue(Remote.focus(on: send, in: app), "couldn't reach Send")
        Remote.select()
        XCTAssertTrue(target.waitFor(message: text), "the session never got the message: \(target.messages)")
    }

    func testPowerActionsAskFirst() throws {
        let serverName = (try adminAPI.json("/System/Info") as? [String: Any])?["ServerName"] as? String ?? ""
        openDashboard("overview")
        app.element(TestID.Admin.overviewServerName).waitToExist(20)
        for (button, confirm) in [(TestID.Admin.overviewRestart, TestID.Admin.restartConfirm),
                                  (TestID.Admin.overviewShutdown, TestID.Admin.shutdownConfirm)] {
            choose(button)
            let yes = app.element(confirm)
            XCTAssertTrue(yes.waitForExistence(timeout: 10), "\(button) didn't ask first")
            XCTAssertTrue(yes.label.contains(serverName), "the question doesn't name \(serverName): \(yes.label)")
            attachScreenshot(button)
            Remote.menu()
            XCTAssertTrue(yes.waitToVanish(10), "the question stayed")
            assertFocusPresent("after saying no")
        }
        XCTAssertFalse(app.element(TestID.Admin.powerBanner).exists, "something was sent")
    }
}
#endif
