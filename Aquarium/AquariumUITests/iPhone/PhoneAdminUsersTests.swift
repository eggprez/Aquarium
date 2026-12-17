//  The server dashboard's Users page on the phone (phase 3), as suite-admin
//  against the QA server, on a throwaway user of the test's own
//  (`AdminTestUser`: `aqtest-ui-iphone-<time>`), never an existing account:
//  - Add it with a password and one library; the server has both.
//  - Profile: Download off, saved; the server has it, and the library
//    choice survived the save (the whole policy goes back).
//  - Access: a second library on, saved; both read back, and Download is
//    still off.
//  - Password: a new one set; it signs in with that and not the old one.
//  - Delete asks for the name typed: a wrong name leaves it greyed out, the
//    right one deletes the user.
//  - This account's own page offers no Delete and says why.

#if os(iOS)
import XCTest

final class PhoneAdminUsersTests: PhoneSettingsDriverCase {
    private var adminAPI: JellyfinAPI!
    private var created: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try standardOnly()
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

    private func openUsers(file: StaticString = #filePath, line: UInt = #line) {
        launchHome(account: QA.account(named: "suite-admin"))
        openSettings(page: "account")
        let link = any(TestID.Admin.pageLink("users"))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(link).exists }, "no Users row", file: file, line: line)
        link.tapNow(20, file: file, line: line)
        app.element(TestID.Admin.pageRoot("users")).waitToExist(30, file: file, line: line)
    }

    private func openPart(_ part: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = any(TestID.Admin.userPart(part))
        bring(link).tapNow(20, file: file, line: line)
        app.element(TestID.Admin.userPartRoot(part)).waitToExist(30, file: file, line: line)
    }

    private func save(file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[TestID.Admin.userSave]
        XCTAssertTrue(eventually(timeout: 10) { button.exists && button.isEnabled }, "Save isn't on", file: file, line: line)
        button.tap()
        // The Saved row may be scrolled away; the button's value says it too.
        XCTAssertTrue(eventually(timeout: 20) { self.any(TestID.Admin.userSaved).exists || (button.value as? String) == "Saved" },
                      "never said Saved", file: file, line: line)
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func type(_ id: String, secure: Bool = false, _ text: String) {
        let field = secure ? app.secureTextFields[id] : app.textFields[id]
        bring(field).tap()
        field.typeText(text)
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

        // Add: a password and Movies only.
        bring(any(TestID.Admin.userAdd)).tapNow(20)
        app.element(TestID.Admin.newUserSheet).waitToExist(10)
        type(TestID.Admin.newUserName, name)
        type(TestID.Admin.newUserPassword, secure: true, first)
        setSwitch(TestID.Admin.newUserAllLibraries, false)
        setSwitch(TestID.Admin.newUserLibrary(movies), true)
        attachScreenshot("new user")
        app.buttons[TestID.Admin.newUserCreate].tap()
        XCTAssertTrue(eventually(timeout: 20) { AdminTestUser.user(named: name, self.adminAPI) != nil }, "the user was never made")
        // The libraries go in a second call after the user is made: wait for it.
        XCTAssertTrue(eventually(timeout: 20) { AdminTestUser.policy(named: name, self.adminAPI)?["EnableAllFolders"] as? Bool == false },
                      "the library choice never reached the server")
        let policy = try XCTUnwrap(AdminTestUser.policy(named: name, adminAPI))
        XCTAssertEqual(policy["EnableAllFolders"] as? Bool, false)
        XCTAssertEqual(policy["EnabledFolders"] as? [String], [movies])
        XCTAssertTrue(AdminTestUser.canSignIn(name, password: first), "the password given at creation doesn't sign in")
        let id = try XCTUnwrap(AdminTestUser.user(named: name, adminAPI)?["Id"] as? String)

        // The row, then the user's page.
        let row = any(TestID.Admin.user(id))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(row).exists }, "the new user isn't listed")
        row.tapNow(10)
        app.element(TestID.Admin.userRoot).waitToExist(20)
        attachScreenshot("user page")

        // Profile: Download off.
        openPart("profile")
        setSwitch(TestID.Admin.userFlag("EnableContentDownloading"), false)
        save()
        XCTAssertTrue(eventually(timeout: 10) {
            AdminTestUser.policy(named: name, self.adminAPI)?["EnableContentDownloading"] as? Bool == false
        }, "the server never took Download off")
        XCTAssertEqual(AdminTestUser.policy(named: name, adminAPI)?["EnabledFolders"] as? [String], [movies],
                       "saving the profile lost the library choice")
        assertSwitch(TestID.Admin.userFlag("EnableContentDownloading"), false, "reads back off")
        back()

        // Access: TV Shows as well.
        openPart("access")
        assertSwitch(TestID.Admin.userAllLibraries, false, "Movies only, as made")
        assertSwitch(TestID.Admin.userLibrary(movies), true)
        setSwitch(TestID.Admin.userLibrary(shows), true)
        save()
        XCTAssertTrue(eventually(timeout: 10) {
            Set(AdminTestUser.policy(named: name, self.adminAPI)?["EnabledFolders"] as? [String] ?? []) == [movies, shows]
        }, "the server never took the second library")
        XCTAssertEqual(AdminTestUser.policy(named: name, adminAPI)?["EnableContentDownloading"] as? Bool, false,
                       "saving access lost the Download change")
        assertSwitch(TestID.Admin.userLibrary(shows), true, "reads back on")
        attachScreenshot("access")
        back()

        // Password: a new one.
        openPart("password")
        type(TestID.Admin.passwordNew, secure: true, second)
        type(TestID.Admin.passwordAgain, secure: true, second)
        bring(any(TestID.Admin.passwordSet)).tapNow(10)
        XCTAssertTrue(any(TestID.Admin.userSaved).waitForExistence(timeout: 20), "never said the password was set")
        XCTAssertTrue(AdminTestUser.canSignIn(name, password: second), "the new password doesn't sign in")
        XCTAssertFalse(AdminTestUser.canSignIn(name, password: first), "the old password still signs in")
        back()

        // Delete: the name has to be typed.
        bring(any(TestID.Admin.userDelete)).tapNow(10)
        app.element(TestID.Admin.userDeleteSheet).waitToExist(10)
        let confirm = app.buttons[TestID.Admin.userDeleteConfirm]
        XCTAssertFalse(confirm.isEnabled, "Delete is on before the name is typed")
        type(TestID.Admin.userDeleteField, "wrong")
        XCTAssertFalse(confirm.isEnabled, "Delete is on for the wrong name")
        app.textFields[TestID.Admin.userDeleteField].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + name)
        XCTAssertTrue(eventually(timeout: 5) { confirm.isEnabled }, "Delete stays off for the right name")
        attachScreenshot("delete")
        confirm.tap()
        XCTAssertTrue(eventually(timeout: 20) { AdminTestUser.user(named: name, self.adminAPI) == nil }, "the user is still there")
        XCTAssertTrue(app.element(TestID.Admin.pageRoot("users")).waitForExistence(timeout: 20), "didn't go back to Users")
        XCTAssertTrue(eventually(timeout: 20) { !self.any(TestID.Admin.user(id)).exists }, "the row stayed")
        created = nil
    }

    func testOwnAccountCantBeDeleted() throws {
        let me = try XCTUnwrap(AdminTestUser.user(named: "suite-admin", adminAPI)?["Id"] as? String)
        openUsers()
        let row = any(TestID.Admin.user(me))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(row).exists }, "suite-admin isn't listed")
        XCTAssertTrue(said(row).contains("You"), "this account isn't marked")
        row.tapNow(10)
        app.element(TestID.Admin.userRoot).waitToExist(20)
        let delete = bring(app.buttons[TestID.Admin.userDelete])
        XCTAssertFalse(delete.isEnabled, "Delete is offered for this account")
        XCTAssertTrue(any(TestID.Admin.userGuardNote).exists, "no reason given")
        // Profile: Administrator and Disabled can't be switched for yourself.
        openPart("profile")
        let admin = settingSwitch(TestID.Admin.userFlag("IsAdministrator"))
        XCTAssertTrue(isOn(admin))
        XCTAssertFalse(admin.isEnabled, "Administrator can be taken away from this account")
        XCTAssertFalse(settingSwitch(TestID.Admin.userFlag("IsDisabled")).isEnabled, "this account can be disabled")
        attachScreenshot("own profile")
        XCTAssertFalse(app.buttons[TestID.Admin.userSave].isEnabled, "something changed without a touch")
    }
}
#endif
