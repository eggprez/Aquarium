//  The server dashboard's Users page on the iPad (phase 3), as suite-admin
//  against the QA server, on a throwaway user of the test's own
//  (`AdminTestUser`: `aqtest-ui-ipad-<time>`), never an existing account:
//  add it with a password and one library; Profile's Download off and
//  Access's second library on, each saved and read back from the server
//  (with the other change still there: the whole policy goes back); a new
//  password that signs in where the old one no longer does; and Delete,
//  which needs the name typed. This account's own page offers no Delete.

#if os(iOS)
import XCTest

final class PadAdminUsersTests: PadUITestCase {
    private var adminAPI: JellyfinAPI!
    private var created: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard let admin = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        adminAPI = try JellyfinAPI.signIn(admin)
        AdminTestUser.sweep(adminAPI)
    }

    override func tearDownWithError() throws {
        if let created, let adminAPI { AdminTestUser.delete(named: created, adminAPI) }
        try super.tearDownWithError()
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + (e.value as? String ?? "")
    }

    /// Scrolls the page `root`, down then back up, until `element` is on
    /// screen (`isOnScreen`, not `isHittable`: see PadAdminActionsTests). Rows below the
    /// fold don't exist for the test until scrolled to.
    @discardableResult
    private func reach(_ element: XCUIElement, in root: String) -> XCUIElement {
        var n = 0
        while !isOnScreen(element) && n < 24 {
            if n < 12 { app.element(root).swipeUp() } else { app.element(root).swipeDown() }
            n += 1
        }
        return element
    }

    /// A Users row: down, then back up, since the list may have been
    /// scrolled past it while it loaded.
    @discardableResult
    private func reachRow(_ element: XCUIElement) -> XCUIElement {
        let root = TestID.Admin.pageRoot("users")
        var n = 0
        while !isOnScreen(element) && n < 16 {
            if n < 8 { app.element(root).swipeUp() } else { app.element(root).swipeDown() }
            n += 1
        }
        return element
    }

    /// The Users list, once it has rows.
    private func waitForUserRows(file: StaticString = #filePath, line: UInt = #line) {
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'admin.users.user.'"))
        XCTAssertTrue(eventually(30) { rows.count > 0 }, "the Users list never loaded", file: file, line: line)
    }

    private func isOn(_ toggle: XCUIElement) -> Bool { (toggle.value as? String) == "1" }

    private func setSwitch(_ id: String, _ on: Bool, in root: String, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches[id]
        reach(toggle, in: root)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no \(id)", file: file, line: line)
        if isOn(toggle) != on {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        XCTAssertTrue(eventually(5) { self.isOn(toggle) == on }, "\(id) did not turn \(on ? "on" : "off")", file: file, line: line)
    }

    private func type(_ id: String, secure: Bool = false, _ text: String, in root: String) {
        let field = secure ? app.secureTextFields[id] : app.textFields[id]
        reach(field, in: root).padTap()
        field.typeText(text)
    }

    private func openUsers(file: StaticString = #filePath, line: UInt = #line) {
        launch(account: QA.account(named: "suite-admin"))
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        revealSidebar()
        app.button(TestID.Sidebar.settings).padTap(file: file, line: line)
        app.element(TestID.Settings.root).waitToExist(20, file: file, line: line)
        app.element(TestID.Settings.pageLink("account")).padTap(file: file, line: line)
        let account = TestID.Settings.pageRoot("account")
        app.element(account).waitToExist(15, file: file, line: line)
        let link = any(TestID.Admin.pageLink("users"))
        XCTAssertTrue(reached(20) { self.reach(link, in: account) }, "no Users row", file: file, line: line)
        link.padTap(file: file, line: line)
        app.element(TestID.Admin.pageRoot("users")).waitToExist(30, file: file, line: line)
    }

    private func openPart(_ part: String) {
        reach(any(TestID.Admin.userPart(part)), in: TestID.Admin.userRoot).padTap()
        app.element(TestID.Admin.userPartRoot(part)).waitToExist(30)
    }

    private func save(file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[TestID.Admin.userSave]
        XCTAssertTrue(eventually(10) { button.exists && button.isEnabled }, "Save isn't on", file: file, line: line)
        button.padTap()
        // The Saved row may be scrolled away; the button's value says it too.
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.userSaved).exists || (button.value as? String) == "Saved" },
                      "never said Saved", file: file, line: line)
    }

    private func back() { app.navigationBars.buttons.element(boundBy: 0).padTap() }

    func testCreateEditSetPasswordAndDeleteAUser() throws {
        guard let movies = AdminTestUser.libraryId(named: "Movies", adminAPI),
              let shows = AdminTestUser.libraryId(named: "TV Shows", adminAPI) else {
            throw XCTSkip("the QA server has no Movies / TV Shows libraries")
        }
        let name = AdminTestUser.freshName()
        created = name
        let first = "first-\(Int.random(in: 1000...9999))"
        let second = "second-\(Int.random(in: 1000...9999))"
        openUsers()

        any(TestID.Admin.userAdd).padTap()
        let sheet = TestID.Admin.newUserSheet
        app.element(sheet).waitToExist(10)
        type(TestID.Admin.newUserName, name, in: sheet)
        type(TestID.Admin.newUserPassword, secure: true, first, in: sheet)
        setSwitch(TestID.Admin.newUserAllLibraries, false, in: sheet)
        setSwitch(TestID.Admin.newUserLibrary(movies), true, in: sheet)
        attachScreenshot("new user")
        app.buttons[TestID.Admin.newUserCreate].padTap()
        XCTAssertTrue(eventually(20) { AdminTestUser.user(named: name, self.adminAPI) != nil }, "the user was never made")
        // The libraries go in a second call after the user is made: wait for it.
        XCTAssertTrue(eventually(20) { AdminTestUser.policy(named: name, self.adminAPI)?["EnableAllFolders"] as? Bool == false },
                      "the library choice never reached the server")
        let policy = try XCTUnwrap(AdminTestUser.policy(named: name, adminAPI))
        XCTAssertEqual(policy["EnableAllFolders"] as? Bool, false)
        XCTAssertEqual(policy["EnabledFolders"] as? [String], [movies])
        XCTAssertTrue(AdminTestUser.canSignIn(name, password: first), "the password given at creation doesn't sign in")
        let id = try XCTUnwrap(AdminTestUser.user(named: name, adminAPI)?["Id"] as? String)

        let users = TestID.Admin.pageRoot("users")
        let row = any(TestID.Admin.user(id))
        waitForUserRows()
        XCTAssertTrue(reached(60) { self.reachRow(row) }, "the new user isn't listed")
        row.padTap()
        app.element(TestID.Admin.userRoot).waitToExist(20)
        attachScreenshot("user page")

        openPart("profile")
        let profile = TestID.Admin.userPartRoot("profile")
        setSwitch(TestID.Admin.userFlag("EnableContentDownloading"), false, in: profile)
        save()
        XCTAssertTrue(eventually(10) {
            AdminTestUser.policy(named: name, self.adminAPI)?["EnableContentDownloading"] as? Bool == false
        }, "the server never took Download off")
        XCTAssertEqual(AdminTestUser.policy(named: name, adminAPI)?["EnabledFolders"] as? [String], [movies],
                       "saving the profile lost the library choice")
        // Read back on a fresh page (it opens at the top and loads from the server).
        back()
        openPart("profile")
        let download = app.switches[TestID.Admin.userFlag("EnableContentDownloading")]
        reach(download, in: profile)
        XCTAssertFalse(isOn(download), "Download doesn't read back off")
        back()

        openPart("access")
        let access = TestID.Admin.userPartRoot("access")
        setSwitch(TestID.Admin.userLibrary(shows), true, in: access)
        save()
        XCTAssertTrue(eventually(10) {
            Set(AdminTestUser.policy(named: name, self.adminAPI)?["EnabledFolders"] as? [String] ?? []) == [movies, shows]
        }, "the server never took the second library")
        XCTAssertEqual(AdminTestUser.policy(named: name, adminAPI)?["EnableContentDownloading"] as? Bool, false,
                       "saving access lost the Download change")
        back()
        openPart("access")
        XCTAssertTrue(isOn(reach(app.switches[TestID.Admin.userLibrary(shows)], in: access)), "TV Shows doesn't read back on")
        attachScreenshot("access")
        back()

        openPart("password")
        let password = TestID.Admin.userPartRoot("password")
        type(TestID.Admin.passwordNew, secure: true, second, in: password)
        type(TestID.Admin.passwordAgain, secure: true, second, in: password)
        any(TestID.Admin.passwordSet).padTap()
        XCTAssertTrue(any(TestID.Admin.userSaved).waitForExistence(timeout: 20), "never said the password was set")
        XCTAssertTrue(AdminTestUser.canSignIn(name, password: second), "the new password doesn't sign in")
        XCTAssertFalse(AdminTestUser.canSignIn(name, password: first), "the old password still signs in")
        back()

        reach(any(TestID.Admin.userDelete), in: TestID.Admin.userRoot).padTap()
        app.element(TestID.Admin.userDeleteSheet).waitToExist(10)
        let confirm = app.buttons[TestID.Admin.userDeleteConfirm]
        XCTAssertFalse(confirm.isEnabled, "Delete is on before the name is typed")
        type(TestID.Admin.userDeleteField, "wrong", in: TestID.Admin.userDeleteSheet)
        XCTAssertFalse(confirm.isEnabled, "Delete is on for the wrong name")
        app.textFields[TestID.Admin.userDeleteField].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + name)
        XCTAssertTrue(eventually(5) { confirm.isEnabled }, "Delete stays off for the right name")
        attachScreenshot("delete")
        confirm.padTap()
        XCTAssertTrue(eventually(20) { AdminTestUser.user(named: name, self.adminAPI) == nil }, "the user is still there")
        XCTAssertTrue(app.element(users).waitForExistence(timeout: 20), "didn't go back to Users")
        XCTAssertTrue(eventually(20) { !self.any(TestID.Admin.user(id)).exists }, "the row stayed")
        created = nil
    }

    func testOwnAccountCantBeDeleted() throws {
        let me = try XCTUnwrap(AdminTestUser.user(named: "suite-admin", adminAPI)?["Id"] as? String)
        openUsers()
        let row = any(TestID.Admin.user(me))
        waitForUserRows()
        XCTAssertTrue(reached(60) { self.reachRow(row) }, "suite-admin isn't listed")
        XCTAssertTrue(said(row).contains("You"), "this account isn't marked")
        row.padTap()
        app.element(TestID.Admin.userRoot).waitToExist(20)
        let delete = reach(app.buttons[TestID.Admin.userDelete], in: TestID.Admin.userRoot)
        XCTAssertFalse(delete.isEnabled, "Delete is offered for this account")
        XCTAssertTrue(any(TestID.Admin.userGuardNote).exists, "no reason given")
        attachScreenshot("own account")
    }
}
#endif
