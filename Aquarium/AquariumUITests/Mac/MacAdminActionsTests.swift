//  The server dashboard's everyday actions on the Mac (phase 2), as
//  suite-admin against the QA server, each page in its own window: a session
//  (the test's own stand-in, `AdminTarget`) is messaged and paused; the
//  Scheduled Tasks window lists tasks and Keyframe Extractor runs, and the
//  library scan is stopped; the stand-in's device is renamed and named back;
//  Restart and Shut Down ask first, naming the server, and are cancelled
//  (never confirmed against the shared QA server: see AdminActionsTests and
//  MANUAL.md).

#if os(macOS)
import XCTest

final class MacAdminActionsTests: MacUITestCase {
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

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + (e.value as? String ?? "")
    }

    private func task(_ key: String) throws -> [String: Any] {
        let list = try adminAPI.json("/ScheduledTasks?isHidden=false") as? [[String: Any]] ?? []
        guard let task = list.first(where: { $0["Key"] as? String == key }) else { throw XCTSkip("no \(key) task") }
        return task
    }

    private func openDashboard(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        launch(account: QA.account(named: "suite-admin"))
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        app.typeKey(",", modifierFlags: .command)
        app.element(TestID.Settings.window).waitToExist(20, file: file, line: line)
        let account = any(TestID.Settings.pageLink("advanced"))
        if account.waitForExistence(timeout: 5) { account.click() } else { app.toolbars.buttons["Advanced"].firstMatch.click() }
        let link = any(TestID.Admin.pageLink(page))
        link.waitToExist(20, file: file, line: line)
        // The Advanced pane is taller than the screen: the second group of
        // dashboard rows sits below its bottom edge until the pane scrolls.
        let window = settingsWindow
        var n = 0
        while !link.isHittable, n < 15 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).scroll(byDeltaX: 0, deltaY: -300)
            n += 1
        }
        XCTAssertTrue(link.isHittable, "the \(page) row can't be reached: the Advanced pane runs past the screen", file: file, line: line)
        link.click()
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    /// The text field of the alert or sheet on show.
    private func alertField() -> XCUIElement {
        let byId = any(TestID.Admin.messageField)
        if byId.waitForExistence(timeout: 5) { return byId }
        return app.sheets.textFields.firstMatch.exists ? app.sheets.textFields.firstMatch : app.dialogs.textFields.firstMatch
    }

    func testMessageAndPauseASession() throws {
        let target = try AdminTarget.start(playing: true)
        self.target = target
        openDashboard("sessions")
        let message = any(TestID.Admin.sessionMessage(target.sessionId))
        XCTAssertTrue(message.waitForExistence(timeout: 20), "no Message for a session that takes them")
        scrollIntoView(message)
        message.click()
        let field = alertField()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no message box")
        field.click()
        let text = "Hello from the Mac dashboard \(Int(Date().timeIntervalSince1970))"
        field.typeText(text)
        attachScreenshot("message")
        any(TestID.Admin.messageSend).exists ? any(TestID.Admin.messageSend).click() : app.buttons["Send"].firstMatch.click()
        XCTAssertTrue(target.waitFor(message: text), "the session never got the message: \(target.messages)")

        let pause = any(TestID.Admin.sessionPause(target.sessionId))
        scrollIntoView(pause)
        pause.click()
        XCTAssertTrue(target.waitFor(command: "Pause"), "no Pause: \(target.playCommands)")
        XCTAssertTrue(eventually(20) { self.said(pause).contains("Resume") }, "the row never said Resume")
        attachScreenshot("paused")
        // The row is rebuilt as the list refreshes; a click that lands
        // mid-rebuild is lost, so try again a couple of times.
        var resumed = false
        for _ in 0..<3 where !resumed {
            scrollIntoView(pause)
            pause.click()
            resumed = target.waitFor(command: "Unpause", timeout: 6)
        }
        XCTAssertTrue(resumed, "no Unpause: \(target.playCommands)")
    }

    func testTasksRunAndStop() throws {
        openDashboard("tasks")
        let keyframes = any(TestID.Admin.task("KeyframeExtraction"))
        XCTAssertTrue(keyframes.waitForExistence(timeout: 20), "no Keyframe Extractor row")
        attachScreenshot("tasks")
        let before = (try task("KeyframeExtraction")["LastExecutionResult"] as? [String: Any])?["EndTimeUtc"] as? String ?? ""
        scrollIntoView(keyframes)
        keyframes.click()
        app.element(TestID.Admin.taskRoot).waitToExist(20)
        any(TestID.Admin.taskRun).click()
        XCTAssertTrue(eventually(60) {
            let last = (try? self.task("KeyframeExtraction"))?["LastExecutionResult"] as? [String: Any]
            return (last?["EndTimeUtc"] as? String ?? "") > before
        }, "Keyframe Extractor never ran")
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.taskRun).exists }, "Run didn't come back")
        attachScreenshot("keyframes ran")
        // Back to the list with the task window's own Back button.
        app.windows.containing(.any, identifier: TestID.Admin.taskRoot).buttons["Back"].firstMatch.click()

        let scan = any(TestID.Admin.task("RefreshLibrary"))
        XCTAssertTrue(scan.waitForExistence(timeout: 20), "back on the list")
        scrollIntoView(scan)
        scan.click()
        app.element(TestID.Admin.taskRoot).waitToExist(20)
        XCTAssertTrue(eventually(60) { self.any(TestID.Admin.taskRun).exists }, "the scan was already running")
        any(TestID.Admin.taskRun).click()
        let stop = any(TestID.Admin.taskStop)
        guard stop.waitForExistence(timeout: 10) else { return XCTFail("no Stop while the scan runs") }
        stop.click()
        XCTAssertTrue(eventually(30) { (try? self.task("RefreshLibrary")["State"] as? String) != "Running" },
                      "the server never stopped (or finished) the scan")
    }

    func testRenameADeviceAndBack() throws {
        let target = try AdminTarget.start()
        self.target = target
        target.clearCustomName()
        openDashboard("devices")
        // On the Mac the row's button takes the marker into its label (the
        // marker's own identifier goes with it).
        let thisMac = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                       "admin.devices.device.", "This device")).firstMatch
        XCTAssertTrue(thisMac.waitForExistence(timeout: 90) || any(TestID.Admin.deviceThis).exists, "this Mac isn't marked")
        let row = any(TestID.Admin.device(target.deviceId))
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the stand-in's device isn't listed")
        scrollIntoView(row)
        attachScreenshot("devices")
        row.click()
        app.element(TestID.Admin.deviceSheet).waitToExist(10)
        let name = "Renamed by Mac \(Int(Date().timeIntervalSince1970) % 100_000)"
        let field = any(TestID.Admin.deviceName)
        field.click()
        field.typeText(name)
        any(TestID.Admin.deviceSave).click()
        XCTAssertTrue(eventually(20) { (try? target.customName()) == name }, "the server never took the name")
        XCTAssertTrue(eventually(30) { self.said(row).contains(name) }, "the row doesn't show the new name")
        attachScreenshot("renamed")

        scrollIntoView(row)
        row.click()
        app.element(TestID.Admin.deviceSheet).waitToExist(10)
        let again = any(TestID.Admin.deviceName)
        again.click()
        again.typeKey("a", modifierFlags: .command)
        again.typeKey(.delete, modifierFlags: [])
        any(TestID.Admin.deviceSave).click()
        XCTAssertTrue(eventually(20) { (try? target.customName()) == nil }, "the custom name is still there")
    }

    func testPowerActionsAskFirst() throws {
        let serverName = (try adminAPI.json("/System/Info") as? [String: Any])?["ServerName"] as? String ?? ""
        openDashboard("overview")
        any(TestID.Admin.overviewServerName).waitToExist(20)
        for (button, confirm) in [(TestID.Admin.overviewRestart, TestID.Admin.restartConfirm),
                                  (TestID.Admin.overviewShutdown, TestID.Admin.shutdownConfirm)] {
            let control = any(button)
            scrollIntoView(control)
            control.click()
            let yes = any(confirm)
            XCTAssertTrue(yes.waitForExistence(timeout: 10), "\(button) didn't ask first")
            XCTAssertTrue(said(yes).contains(serverName) || app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", serverName)).count > 0,
                          "the question doesn't name \(serverName)")
            attachScreenshot(button)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(yes.waitToVanish(10), "the question stayed")
        }
        XCTAssertFalse(any(TestID.Admin.powerBanner).exists, "something was sent")
    }
}
#endif
