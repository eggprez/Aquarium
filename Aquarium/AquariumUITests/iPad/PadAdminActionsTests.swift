//  The server dashboard's everyday actions on the iPad (phase 2), as
//  suite-admin against the QA server: the Scheduled Tasks and Devices pages
//  load; a session (the test's own stand-in, `AdminTarget`) is messaged and
//  paused; Keyframe Extractor runs and the library scan is stopped; the
//  stand-in's device is renamed and named back; Restart and Shut Down ask
//  first, naming the server, and are answered No (never confirmed against
//  the shared QA server: see AdminActionsTests and MANUAL.md).

#if os(iOS)
import XCTest

final class PadAdminActionsTests: PadUITestCase {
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
        target?.clearCustomName()
        target?.stop()
        try super.tearDownWithError()
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + (e.value as? String ?? "")
    }

    private func task(_ key: String) throws -> [String: Any] {
        let list = try adminAPI.json("/ScheduledTasks?isHidden=false") as? [[String: Any]] ?? []
        guard let task = list.first(where: { $0["Key"] as? String == key }) else { throw XCTSkip("no \(key) task") }
        return task
    }

    /// Scrolls whatever page is showing, down then back up, until `element`
    /// is on screen. Not `isHittable`: the toast layer's anchor lies over
    /// the middle of the page and makes rows there unhittable to XCUITest
    /// though a finger reaches them (2026-12-05).
    @discardableResult
    private func reach(_ element: XCUIElement, in root: String) -> XCUIElement {
        var n = 0
        while !isOnScreen(element) && n < 20 {
            if n < 10 { app.element(root).swipeUp() } else { app.element(root).swipeDown() }
            n += 1
        }
        return element
    }

    private func openDashboard(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        launch(account: QA.account(named: "suite-admin"))
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        revealSidebar()
        let gear = app.button(TestID.Sidebar.settings)
        gear.padTap(file: file, line: line)
        app.element(TestID.Settings.root).waitToExist(20, file: file, line: line)
        app.element(TestID.Settings.pageLink("advanced")).padTap(file: file, line: line)
        let account = TestID.Settings.pageRoot("advanced")
        app.element(account).waitToExist(15, file: file, line: line)
        let link = any(TestID.Admin.pageLink(page))
        XCTAssertTrue(reached(20) { self.reach(link, in: account) }, "no \(page) row", file: file, line: line)
        link.padTap(file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    func testMessageAndPauseASession() throws {
        let target = try AdminTarget.start(playing: true)
        self.target = target
        openDashboard("sessions")
        let root = TestID.Admin.pageRoot("sessions")
        let message = any(TestID.Admin.sessionMessage(target.sessionId))
        XCTAssertTrue(reached(20) { self.reach(message, in: root) }, "no Message for a session that takes them")
        message.padTap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no message box")
        alert.textFields.firstMatch.tap()
        let text = "Hello from the iPad dashboard \(Int(Date().timeIntervalSince1970))"
        alert.textFields.firstMatch.typeText(text)
        alert.buttons.matching(identifier: TestID.Admin.messageSend).firstMatch.tap()
        XCTAssertTrue(target.waitFor(message: text), "the session never got the message: \(target.messages)")

        let pause = any(TestID.Admin.sessionPause(target.sessionId))
        reach(pause, in: root).padTap()
        XCTAssertTrue(target.waitFor(command: "Pause"), "no Pause: \(target.playCommands)")
        XCTAssertTrue(eventually(20) { self.said(pause).contains("Resume") }, "the row never said Resume")
        attachScreenshot("paused")
        pause.padTap()
        XCTAssertTrue(target.waitFor(command: "Unpause"), "no Unpause: \(target.playCommands)")
    }

    func testTasksRunAndStop() throws {
        openDashboard("tasks")
        let root = TestID.Admin.pageRoot("tasks")
        let keyframes = any(TestID.Admin.task("KeyframeExtraction"))
        XCTAssertTrue(reached(20) { self.reach(keyframes, in: root) }, "no Keyframe Extractor row")
        attachScreenshot("tasks")
        let before = (try task("KeyframeExtraction")["LastExecutionResult"] as? [String: Any])?["EndTimeUtc"] as? String ?? ""
        keyframes.padTap()
        app.element(TestID.Admin.taskRoot).waitToExist(20)
        any(TestID.Admin.taskRun).padTap()
        XCTAssertTrue(eventually(60) {
            let last = (try? self.task("KeyframeExtraction"))?["LastExecutionResult"] as? [String: Any]
            return (last?["EndTimeUtc"] as? String ?? "") > before
        }, "Keyframe Extractor never ran")
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.taskRun).exists }, "Run didn't come back")
        app.navigationBars.buttons.element(boundBy: 0).padTap()

        let scan = any(TestID.Admin.task("RefreshLibrary"))
        reach(scan, in: root).padTap()
        app.element(TestID.Admin.taskRoot).waitToExist(20)
        XCTAssertTrue(eventually(60) { self.any(TestID.Admin.taskRun).exists }, "the scan was already running")
        any(TestID.Admin.taskRun).padTap()
        let stop = any(TestID.Admin.taskStop)
        guard stop.waitForExistence(timeout: 10) else { return XCTFail("no Stop while the scan runs") }
        attachScreenshot("scan running")
        stop.tap()
        XCTAssertTrue(eventually(30) { (try? self.task("RefreshLibrary")["State"] as? String) != "Running" },
                      "the server never stopped (or finished) the scan")
    }

    func testRenameADeviceAndBack() throws {
        let target = try AdminTarget.start()
        self.target = target
        target.clearCustomName()
        openDashboard("devices")
        XCTAssertTrue(any(TestID.Admin.deviceThis).waitForExistence(timeout: 90), "this iPad isn't marked")
        // Found by the page's search, as on a server with thousands.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "no search field")
        search.tap()
        search.typeText(target.deviceName)
        let row = any(TestID.Admin.device(target.deviceId))
        XCTAssertTrue(eventually(30) { row.exists }, "the stand-in's device isn't listed")
        attachScreenshot("devices")

        row.padTap()
        app.element(TestID.Admin.deviceSheet).waitToExist(10)
        let name = "Renamed by iPad \(Int(Date().timeIntervalSince1970) % 100_000)"
        any(TestID.Admin.deviceName).padTap()
        any(TestID.Admin.deviceName).typeText(name)
        any(TestID.Admin.deviceSave).padTap()
        XCTAssertTrue(eventually(20) { (try? target.customName()) == name }, "the server never took the name")
        XCTAssertTrue(eventually(30) { self.said(row).contains(name) }, "the row doesn't show the new name")
        attachScreenshot("renamed")

        row.padTap()
        app.element(TestID.Admin.deviceSheet).waitToExist(10)
        let field = any(TestID.Admin.deviceName)
        field.padTap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: name.count + 2))
        any(TestID.Admin.deviceSave).padTap()
        XCTAssertTrue(eventually(20) { (try? target.customName()) == nil }, "the custom name is still there")
    }

    func testPowerActionsAskFirst() throws {
        let serverName = (try adminAPI.json("/System/Info") as? [String: Any])?["ServerName"] as? String ?? ""
        openDashboard("overview")
        let root = TestID.Admin.pageRoot("overview")
        any(TestID.Admin.overviewServerName).waitToExist(20)
        for (button, confirm) in [(TestID.Admin.overviewRestart, TestID.Admin.restartConfirm),
                                  (TestID.Admin.overviewShutdown, TestID.Admin.shutdownConfirm)] {
            reach(any(button), in: root).padTap()
            let yes = any(confirm)
            XCTAssertTrue(yes.waitForExistence(timeout: 10), "\(button) didn't ask first")
            XCTAssertTrue(yes.label.contains(serverName), "the question doesn't name \(serverName): \(yes.label)")
            attachScreenshot(button)
            // A popover on an iPad: no Cancel; a tap elsewhere says no.
            if app.buttons["Cancel"].exists {
                app.buttons["Cancel"].tap()
            } else {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
            }
            XCTAssertTrue(yes.waitToVanish(10), "the question stayed")
        }
        XCTAssertFalse(any(TestID.Admin.powerBanner).exists, "something was sent")
    }
}
#endif
