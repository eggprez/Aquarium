//  The server dashboard's everyday actions on the phone (phase 2), as
//  suite-admin against the QA server:
//  - Active Sessions: message, pause, resume and stop a session, which is
//    the test's own stand-in (`AdminTarget`), never another suite's app.
//  - Scheduled Tasks: the page lists tasks by category; Keyframe Extractor
//    runs; the library scan is started and stopped; a trigger is added to
//    Keyframe Extractor and deleted again.
//  - Devices: the stand-in's device is renamed and named back; the phone's
//    own device is marked and can't be deleted.
//  - Overview: Scan All Libraries runs; Restart and Shut Down each ask first,
//    naming the server, and are answered No. They are never confirmed here:
//    the QA server is shared (AdminActionsTests covers them against a stub,
//    MANUAL.md against a server of your own).

#if os(iOS)
import XCTest

final class PhoneAdminActionsTests: PhoneSettingsDriverCase {
    private var adminAPI: JellyfinAPI!
    private var target: AdminTarget?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try standardOnly()
        guard let admin = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        adminAPI = try JellyfinAPI.signIn(admin)
    }

    override func tearDownWithError() throws {
        target?.clearCustomName()
        target?.stop()
        // Keyframe Extractor runs by hand only on the QA server; put it back.
        _ = try? adminAPI?.request("POST", "/ScheduledTasks/\(Self.keyframeTaskId(adminAPI))/Triggers", body: [Any]())
        try super.tearDownWithError()
    }

    private func launchAsAdmin() throws {
        launchHome(account: QA.account(named: "suite-admin"))
        openSettings(page: "advanced")
    }

    private func open(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = any(TestID.Admin.pageLink(page))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(link).exists }, "no \(page) row", file: file, line: line)
        link.tapNow(20, file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func task(_ key: String) throws -> [String: Any] {
        let list = try adminAPI.json("/ScheduledTasks?isHidden=false") as? [[String: Any]] ?? []
        guard let task = list.first(where: { $0["Key"] as? String == key }) else { throw XCTSkip("no \(key) task") }
        return task
    }

    private static func keyframeTaskId(_ adminAPI: JellyfinAPI?) -> String {
        let list = (try? adminAPI?.json("/ScheduledTasks?isHidden=false")) as? [[String: Any]] ?? []
        return list.first { $0["Key"] as? String == "KeyframeExtraction" }?["Id"] as? String ?? "none"
    }

    /// Scrolls a row of a form into the middle of the screen: `bring`
    /// drags rows up clear of the tab bar, which on the Overview can leave
    /// them under the navigation bar.
    @discardableResult
    private func middle(_ element: XCUIElement) -> XCUIElement {
        bring(element)
        let window = app.windows.firstMatch
        for _ in 0..<4 where element.exists && element.frame.minY < window.frame.height * 0.2 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        return element
    }

    // MARK: - Sessions

    func testMessagePauseResumeAndStopASession() throws {
        let target = try AdminTarget.start(playing: true)
        self.target = target
        XCTAssertTrue(target.isControllable(), "the stand-in never took commands")
        try launchAsAdmin()
        open("sessions")

        // Message.
        let message = any(TestID.Admin.sessionMessage(target.sessionId))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(message).exists }, "no Message for a session that takes them")
        message.tapNow(10)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "no message box")
        let field = alert.textFields.firstMatch
        field.tap()
        let text = "Hello from the iPhone dashboard \(Int(Date().timeIntervalSince1970))"
        field.typeText(text)
        attachScreenshot("message")
        alert.buttons.matching(identifier: TestID.Admin.messageSend).firstMatch.tap()
        XCTAssertTrue(target.waitFor(message: text), "the session never got the message: \(target.messages)")

        // Pause, then (once the row says Resume) resume.
        let pause = any(TestID.Admin.sessionPause(target.sessionId))
        bring(pause).tapNow(10)
        XCTAssertTrue(target.waitFor(command: "Pause"), "no Pause: \(target.playCommands)")
        XCTAssertTrue(eventually(timeout: 20) { self.said(self.bring(pause)).contains("Resume") }, "the row never said Resume")
        attachScreenshot("paused")
        pause.tapNow(10)
        XCTAssertTrue(target.waitFor(command: "Unpause"), "no Unpause: \(target.playCommands)")

        // Stop asks first.
        let stop = any(TestID.Admin.sessionStop(target.sessionId))
        bring(stop).tapNow(10)
        let confirm = any(TestID.Admin.sessionStopConfirm)
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Stop didn't ask first")
        attachScreenshot("stop asks")
        XCTAssertFalse(target.playCommands.contains("Stop"), "stopped before the answer")
        confirm.tap()
        XCTAssertTrue(target.waitFor(command: "Stop"), "no Stop: \(target.playCommands)")
    }

    // MARK: - Scheduled tasks

    func testTasksRunAndStop() throws {
        try launchAsAdmin()
        open("tasks")
        // Grouped by category: the library's scan and the keyframe task.
        let keyframes = any(TestID.Admin.task("KeyframeExtraction"))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(keyframes).exists }, "no Keyframe Extractor row")
        XCTAssertTrue(eventually(timeout: 10) { self.bring(self.any(TestID.Admin.task("RefreshLibrary"))).exists }, "no library scan row")
        bring(keyframes)
        attachScreenshot("tasks")

        // Run a harmless task and see the server finish it.
        let before = (try task("KeyframeExtraction")["LastExecutionResult"] as? [String: Any])?["EndTimeUtc"] as? String ?? ""
        keyframes.tapNow(10)
        app.element(TestID.Admin.taskRoot).waitToExist(20)
        any(TestID.Admin.taskRun).tapNow(20)
        XCTAssertTrue(eventually(timeout: 60) {
            let last = (try? self.task("KeyframeExtraction")["LastExecutionResult"] as? [String: Any]) ?? nil
            return (last?["EndTimeUtc"] as? String ?? "") > before
        }, "Keyframe Extractor never ran")
        XCTAssertTrue(eventually(timeout: 20) { self.any(TestID.Admin.taskRun).exists }, "Run didn't come back after the run")
        XCTAssertTrue(said(any(TestID.Admin.taskStatus)).contains("Completed"), said(any(TestID.Admin.taskStatus)))
        attachScreenshot("keyframes ran")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // The library scan: run it, and stop it while it runs. Jellyfin's
        // scan doesn't always honour a stop (it can sit in Cancelling and
        // finish), so what is checked is that Stop is offered while it runs
        // and that the server is told.
        let scan = any(TestID.Admin.task("RefreshLibrary"))
        bring(scan).tapNow(20)
        app.element(TestID.Admin.taskRoot).waitToExist(20)
        XCTAssertTrue(eventually(timeout: 60) { self.any(TestID.Admin.taskRun).exists }, "the scan was already running")
        any(TestID.Admin.taskRun).tapNow(10)
        let stop = any(TestID.Admin.taskStop)
        guard stop.waitForExistence(timeout: 10) else {
            XCTFail("no Stop while the scan runs")
            return
        }
        attachScreenshot("scan running")
        stop.tap()
        XCTAssertTrue(eventually(timeout: 30) { (try? self.task("RefreshLibrary")["State"] as? String) != "Running" },
                      "the server never stopped (or finished) the scan")
        XCTAssertTrue(eventually(timeout: 60) { self.any(TestID.Admin.taskRun).exists }, "Run never came back")
    }

    func testAddAndDeleteATrigger() throws {
        let id = Self.keyframeTaskId(adminAPI)
        try adminAPI.request("POST", "/ScheduledTasks/\(id)/Triggers", body: [Any]())
        try launchAsAdmin()
        open("tasks")
        bring(any(TestID.Admin.task("KeyframeExtraction"))).tapNow(20)
        any(TestID.Admin.taskNoTriggers).waitToExist(20)

        // A new trigger: on an interval, every 12 hours.
        bring(any(TestID.Admin.taskAddTrigger)).tapNow(10)
        app.element(TestID.Admin.triggerEditor).waitToExist(10)
        let kind = any(TestID.Admin.triggerKind)
        kind.tapNow(10)
        app.buttons["On an interval"].firstMatch.tapNow(10)
        let every = any(TestID.Admin.triggerInterval)
        every.tapNow(10)
        app.buttons["12 hours"].firstMatch.tapNow(10)
        XCTAssertTrue(said(any(TestID.Admin.triggerSummary)).contains("Every 12 hours"), said(any(TestID.Admin.triggerSummary)))
        attachScreenshot("new trigger")
        any(TestID.Admin.triggerSave).tapNow(10)

        let row = any(TestID.Admin.taskTrigger(0))
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the trigger isn't listed")
        XCTAssertTrue(said(row).contains("Every 12 hours"), said(row))
        let triggers = { ((try? self.task("KeyframeExtraction")["Triggers"]) as? [[String: Any]]) ?? [] }
        XCTAssertTrue(eventually(timeout: 10) {
            triggers().first.map { $0["Type"] as? String == "IntervalTrigger" && ($0["IntervalTicks"] as? Int64 ?? Int64($0["IntervalTicks"] as? Int ?? 0)) == 432_000_000_000 } ?? false
        }, "the server holds \(triggers())")

        // And away again, from the editor.
        row.tapNow(10)
        any(TestID.Admin.triggerDelete).tapNow(10)
        XCTAssertTrue(any(TestID.Admin.taskNoTriggers).waitForExistence(timeout: 20), "the trigger is still listed")
        XCTAssertTrue(eventually(timeout: 10) { triggers().isEmpty }, "the server still holds \(triggers())")
    }

    // MARK: - Devices

    func testRenameADeviceAndBack() throws {
        let target = try AdminTarget.start()
        self.target = target
        target.clearCustomName()
        try launchAsAdmin()
        open("devices")

        // This phone, marked, can't be deleted.
        let mine = any(TestID.Admin.deviceThis)
        XCTAssertTrue(mine.waitForExistence(timeout: 90), "this phone isn't marked")

        let row = any(TestID.Admin.device(target.deviceId))
        XCTAssertTrue(eventually(timeout: 30) { self.bring(row).exists }, "the stand-in's device isn't listed")
        attachScreenshot("devices")
        row.tapNow(10)
        app.element(TestID.Admin.deviceSheet).waitToExist(10)
        let name = "Renamed by iPhone \(Int(Date().timeIntervalSince1970) % 100_000)"
        let field = any(TestID.Admin.deviceName)
        field.tapNow(10)
        field.typeText(name)
        any(TestID.Admin.deviceSave).tapNow(10)
        XCTAssertTrue(eventually(timeout: 20) { (try? target.customName()) == name }, "the server never took the name")
        XCTAssertTrue(eventually(timeout: 30) { self.said(self.bring(row)).contains(name) }, "the row doesn't show the new name")
        attachScreenshot("renamed")

        // Back to its own name: an empty field.
        row.tapNow(10)
        app.element(TestID.Admin.deviceSheet).waitToExist(10)
        let again = any(TestID.Admin.deviceName)
        again.tapNow(10)
        again.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 3) { app.menuItems["Select All"].tap() }
        again.typeText(XCUIKeyboardKey.delete.rawValue)
        any(TestID.Admin.deviceSave).tapNow(10)
        XCTAssertTrue(eventually(timeout: 20) { (try? target.customName()) == nil }, "the custom name is still there")
        XCTAssertTrue(eventually(timeout: 30) { self.said(self.bring(row)).contains(target.deviceName) }, "the row doesn't show the device's own name")

        // This phone's own device: Delete is there but off.
        bring(mine)
        let ownRow = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                                           "admin.devices.device.", "This device")).firstMatch
        bring(ownRow).tapNow(10)
        app.element(TestID.Admin.deviceSheet).waitToExist(10)
        let delete = any(TestID.Admin.deviceDelete)
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(delete.isEnabled, "this phone's own device could be deleted")
        attachScreenshot("own device")
        any(TestID.Admin.deviceCancel).tapNow(10)
    }

    // MARK: - Overview

    func testScanAndPowerActionsAskFirst() throws {
        let info = try adminAPI.json("/System/Info") as? [String: Any] ?? [:]
        let serverName = info["ServerName"] as? String ?? ""
        try launchAsAdmin()
        open("overview")
        any(TestID.Admin.overviewServerName).waitToExist(20)

        // Scan all libraries: the scan task runs (or has just finished).
        let before = (try task("RefreshLibrary")["LastExecutionResult"] as? [String: Any])?["StartTimeUtc"] as? String ?? ""
        let scan = any(TestID.Admin.overviewScan)
        middle(scan).tapNow(10)
        XCTAssertTrue(eventually(timeout: 60) {
            let t = try? self.task("RefreshLibrary")
            let started = ((t?["LastExecutionResult"] as? [String: Any])?["StartTimeUtc"] as? String) ?? ""
            return t?["State"] as? String != "Idle" || started > before
        }, "the scan never started")
        XCTAssertTrue(eventually(timeout: 60) { self.said(self.bring(self.any(TestID.Admin.overviewScanStatus))).contains("Completed") },
                      "the scan's status never said it finished: \(said(any(TestID.Admin.overviewScanStatus)))")
        attachScreenshot("scanned")

        // Restart and Shut Down ask first, naming the server; the answer is no.
        for (button, confirm) in [(TestID.Admin.overviewRestart, TestID.Admin.restartConfirm),
                                  (TestID.Admin.overviewShutdown, TestID.Admin.shutdownConfirm)] {
            middle(any(button)).tapNow(10)
            let yes = any(confirm)
            XCTAssertTrue(yes.waitForExistence(timeout: 10), "\(button) didn't ask first")
            XCTAssertTrue(yes.label.contains(serverName), "the question doesn't name \(serverName): \(yes.label)")
            attachScreenshot(button)
            // iOS 27's popover confirmation has no Cancel: a tap outside it
            // says no. Tried at a few spots, never on the destructive button.
            for spot in [CGVector(dx: 0.5, dy: 0.12), CGVector(dx: 0.08, dy: 0.5), CGVector(dx: 0.5, dy: 0.95)] where yes.exists {
                if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() } else {
                    app.windows.firstMatch.coordinate(withNormalizedOffset: spot).tap()
                }
                _ = yes.waitToVanish(3)
            }
            XCTAssertFalse(yes.exists, "the question stayed")
        }
        XCTAssertFalse(any(TestID.Admin.powerBanner).exists, "something was sent")
        let health = try? Data(contentsOf: URL(string: QA.server + "/health")!)
        XCTAssertEqual(health.map { String(decoding: $0, as: UTF8.self) }, "Healthy", "the QA server isn't up")
    }
}
#endif
