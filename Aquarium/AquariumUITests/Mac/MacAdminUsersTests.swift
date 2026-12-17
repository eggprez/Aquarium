//  The server dashboard's Users page on the Mac (phase 3), as suite-admin
//  against the QA server, in its own window, on a throwaway user of the
//  test's own (`AdminTestUser`: `aqtest-ui-mac-<time>`), never an existing
//  account: add it with a password and one library; Profile's Download off
//  and Access's second library on, each saved and read back from the server
//  (with the other change still there: the whole policy goes back); a new
//  password that signs in where the old one no longer does; and Delete,
//  which needs the name typed. This account's own page offers no Delete.

#if os(macOS)
import XCTest

final class MacAdminUsersTests: MacUITestCase {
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

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + "\(e.value ?? "")"
    }

    private func isOn(_ e: XCUIElement) -> Bool {
        if let n = e.value as? NSNumber { return n.boolValue }
        return (e.value as? String) == "1"
    }

    /// The window the Users page (and what it pushes) is in.
    private var usersWindow: XCUIElement {
        app.windows.containing(.any, identifier: TestID.Admin.pageRoot("users")).firstMatch.exists
            ? app.windows.containing(.any, identifier: TestID.Admin.pageRoot("users")).firstMatch
            : app.windows.firstMatch
    }

    private func windowWith(_ id: String) -> XCUIElement {
        app.windows.containing(.any, identifier: id).firstMatch
    }

    private func setSwitch(_ id: String, _ on: Bool, in window: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = any(id)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no \(id)", file: file, line: line)
        scrollIntoView(toggle, window: window)
        if isOn(toggle) != on { toggle.click() }
        XCTAssertTrue(eventually(5) { self.isOn(toggle) == on }, "\(id) did not turn \(on ? "on" : "off")", file: file, line: line)
    }

    private func type(_ id: String, secure: Bool = false, _ text: String) {
        let field = secure ? app.secureTextFields[id].firstMatch : app.textFields[id].firstMatch
        let target = field.exists ? field : any(id)
        target.click()
        target.typeText(text)
    }

    private func openUsers(file: StaticString = #filePath, line: UInt = #line) {
        launch(account: QA.account(named: "suite-admin"))
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        app.typeKey(",", modifierFlags: .command)
        app.element(TestID.Settings.window).waitToExist(20, file: file, line: line)
        let account = any(TestID.Settings.pageLink("account"))
        if account.waitForExistence(timeout: 5) { account.click() } else { app.toolbars.buttons["Account"].firstMatch.click() }
        let link = any(TestID.Admin.pageLink("users"))
        link.waitToExist(20, file: file, line: line)
        // The Account pane scrolls inside a fixed height; Users is the last group.
        let window = settingsWindow
        var n = 0
        while !link.isHittable, n < 20 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).scroll(byDeltaX: 0, deltaY: -300)
            n += 1
        }
        XCTAssertTrue(link.isHittable, "the Users row can't be reached", file: file, line: line)
        link.click()
        app.element(TestID.Admin.pageRoot("users")).waitToExist(30, file: file, line: line)
    }

    private func openPart(_ part: String) {
        let link = any(TestID.Admin.userPart(part))
        link.waitToExist(20)
        scrollIntoView(link, window: windowWith(TestID.Admin.userRoot))
        link.click()
        app.element(TestID.Admin.userPartRoot(part)).waitToExist(30)
    }

    private func save(file: StaticString = #filePath, line: UInt = #line) {
        let button = any(TestID.Admin.userSave)
        XCTAssertTrue(eventually(10) { button.exists && button.isEnabled }, "Save isn't on", file: file, line: line)
        button.click()
        // The Saved row may be scrolled away; the button's value says it too.
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.userSaved).exists || (button.value as? String) == "Saved" },
                      "never said Saved", file: file, line: line)
    }

    /// Back, with the window's own Back button.
    private func back(from root: String) {
        windowWith(root).buttons["Back"].firstMatch.click()
    }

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
        let window = usersWindow

        any(TestID.Admin.userAdd).click()
        app.element(TestID.Admin.newUserSheet).waitToExist(10)
        type(TestID.Admin.newUserName, name)
        type(TestID.Admin.newUserPassword, secure: true, first)
        setSwitch(TestID.Admin.newUserAllLibraries, false, in: window)
        setSwitch(TestID.Admin.newUserLibrary(movies), true, in: window)
        attachScreenshot("new user")
        any(TestID.Admin.newUserCreate).click()
        XCTAssertTrue(eventually(20) { AdminTestUser.user(named: name, self.adminAPI) != nil }, "the user was never made")
        // The libraries go in a second call after the user is made: wait for it.
        XCTAssertTrue(eventually(20) { AdminTestUser.policy(named: name, self.adminAPI)?["EnableAllFolders"] as? Bool == false },
                      "the library choice never reached the server")
        let policy = try XCTUnwrap(AdminTestUser.policy(named: name, adminAPI))
        XCTAssertEqual(policy["EnableAllFolders"] as? Bool, false)
        XCTAssertEqual(policy["EnabledFolders"] as? [String], [movies])
        XCTAssertTrue(AdminTestUser.canSignIn(name, password: first), "the password given at creation doesn't sign in")
        let id = try XCTUnwrap(AdminTestUser.user(named: name, adminAPI)?["Id"] as? String)

        let row = any(TestID.Admin.user(id))
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the new user isn't listed")
        scrollIntoView(row, window: window)
        row.click()
        app.element(TestID.Admin.userRoot).waitToExist(20)
        attachScreenshot("user page")

        openPart("profile")
        let profile = windowWith(TestID.Admin.userPartRoot("profile"))
        setSwitch(TestID.Admin.userFlag("EnableContentDownloading"), false, in: profile)
        save()
        XCTAssertTrue(eventually(10) {
            AdminTestUser.policy(named: name, self.adminAPI)?["EnableContentDownloading"] as? Bool == false
        }, "the server never took Download off")
        XCTAssertEqual(AdminTestUser.policy(named: name, adminAPI)?["EnabledFolders"] as? [String], [movies],
                       "saving the profile lost the library choice")
        XCTAssertFalse(isOn(any(TestID.Admin.userFlag("EnableContentDownloading"))), "Download doesn't read back off")
        back(from: TestID.Admin.userPartRoot("profile"))

        openPart("access")
        let access = windowWith(TestID.Admin.userPartRoot("access"))
        setSwitch(TestID.Admin.userLibrary(shows), true, in: access)
        save()
        XCTAssertTrue(eventually(10) {
            Set(AdminTestUser.policy(named: name, self.adminAPI)?["EnabledFolders"] as? [String] ?? []) == [movies, shows]
        }, "the server never took the second library")
        XCTAssertEqual(AdminTestUser.policy(named: name, adminAPI)?["EnableContentDownloading"] as? Bool, false,
                       "saving access lost the Download change")
        XCTAssertTrue(isOn(any(TestID.Admin.userLibrary(shows))), "TV Shows doesn't read back on")
        attachScreenshot("access")
        back(from: TestID.Admin.userPartRoot("access"))

        openPart("password")
        type(TestID.Admin.passwordNew, secure: true, second)
        type(TestID.Admin.passwordAgain, secure: true, second)
        any(TestID.Admin.passwordSet).click()
        XCTAssertTrue(any(TestID.Admin.userSaved).waitForExistence(timeout: 20), "never said the password was set")
        XCTAssertTrue(AdminTestUser.canSignIn(name, password: second), "the new password doesn't sign in")
        XCTAssertFalse(AdminTestUser.canSignIn(name, password: first), "the old password still signs in")
        back(from: TestID.Admin.userPartRoot("password"))

        let delete = any(TestID.Admin.userDelete)
        delete.waitToExist(20)
        scrollIntoView(delete, window: windowWith(TestID.Admin.userRoot))
        delete.click()
        app.element(TestID.Admin.userDeleteSheet).waitToExist(10)
        let confirm = any(TestID.Admin.userDeleteConfirm)
        XCTAssertFalse(confirm.isEnabled, "Delete is on before the name is typed")
        type(TestID.Admin.userDeleteField, "wrong")
        XCTAssertFalse(confirm.isEnabled, "Delete is on for the wrong name")
        let field = any(TestID.Admin.userDeleteField)
        field.typeKey("a", modifierFlags: .command)
        field.typeText(name)
        XCTAssertTrue(eventually(5) { confirm.isEnabled }, "Delete stays off for the right name")
        attachScreenshot("delete")
        confirm.click()
        XCTAssertTrue(eventually(20) { AdminTestUser.user(named: name, self.adminAPI) == nil }, "the user is still there")
        XCTAssertTrue(app.element(TestID.Admin.pageRoot("users")).waitForExistence(timeout: 20), "didn't go back to Users")
        XCTAssertTrue(eventually(20) { !self.any(TestID.Admin.user(id)).exists }, "the row stayed")
        created = nil
    }

    func testOwnAccountCantBeDeleted() throws {
        let me = try XCTUnwrap(AdminTestUser.user(named: "suite-admin", adminAPI)?["Id"] as? String)
        openUsers()
        let row = any(TestID.Admin.user(me))
        XCTAssertTrue(row.waitForExistence(timeout: 20), "suite-admin isn't listed")
        XCTAssertTrue(said(row).contains("You"), "this account isn't marked: \(said(row))")
        scrollIntoView(row, window: usersWindow)
        row.click()
        app.element(TestID.Admin.userRoot).waitToExist(20)
        let delete = any(TestID.Admin.userDelete)
        delete.waitToExist(20)
        XCTAssertFalse(delete.isEnabled, "Delete is offered for this account")
        XCTAssertTrue(any(TestID.Admin.userGuardNote).exists, "no reason given")
        attachScreenshot("own account")
    }
}
#endif
