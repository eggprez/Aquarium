//  Two Apple TV users (Core/TVProfiles.swift). A simulator has one, and tvOS
//  relaunches the app when the user changes, so each switch here is a relaunch
//  with `TestLaunch.tvProfile`: preferences and tokens of that user's own, the
//  household's in common.

#if os(tvOS)
import XCTest

final class TVProfilesTests: TVSettingsPagesCase {
    private var me: String { QA.account()?.name ?? "suite-tv" }

    private func spare() throws -> QA.Account {
        guard let account = QA.account(named: "suite-spare1") else { throw XCTSkip("no suite-spare1 in suite-accounts.txt") }
        return account
    }

    /// The app as Apple TV user B, or the first one, with what they left.
    private func switchUser(toB: Bool, signIn account: QA.Account? = nil, oldBuild: Bool = false) {
        var arguments = toB ? ["-\(TestLaunch.tvProfile)", "B"] : []
        if oldBuild { arguments += ["-\(TestLaunch.tvProfileOldBuild)", "YES"] }
        launch(reset: false, signIn: account != nil, account: account ?? QA.account(), arguments: arguments)
    }

    private func offered(_ name: String) -> XCUIElement {
        app.elements(prefix: "login.accounts.account.").matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    private func assertSignInScreen(_ why: String, file: StaticString = #filePath, line: UInt = #line) {
        app.element(TestID.Shell.signedOut).waitToExist(30, file: file, line: line)
        XCTAssertFalse(app.element(TestID.Home.root).exists, why, file: file, line: line)
        assertFocusPresent("the sign-in screen", file: file, line: line)
    }

    private func choosePerson(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = offered(name)
        XCTAssertTrue(row.waitForExistence(timeout: 20), "\(name) isn't offered", file: file, line: line)
        XCTAssertTrue(focusInColumn(row) || Remote.focus(on: row, in: app), "can't reach \(name)", file: file, line: line)
        Remote.select()
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
    }

    private func assertSignedIn(as name: String, file: StaticString = #filePath, line: UInt = #line) {
        app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        enterSettings(file: file, line: line)
        openPage("account", file: file, line: line)
        let signedIn = app.element(TestID.Settings.accountSignedInAs)
        waitUntil("signed in as \(name)", timeout: 20, file: file, line: line) { signedIn.label.contains(name) }
    }

    func testANewUserGetsTheSignInScreenAndEachKeepsTheirOwnAccount() throws {
        let spare = try spare()
        launchHome()
        switchUser(toB: true)
        assertSignInScreen("a new Apple TV user opened as somebody else")
        XCTAssertFalse(app.element(TestID.Login.whoIsThis).exists, "a new user has nothing to be asked about")
        attachScreenshot("new user")
        switchUser(toB: true, signIn: spare)
        assertSignedIn(as: spare.name)
        switchUser(toB: false)
        assertSignedIn(as: me)
        switchUser(toB: true)
        assertSignedIn(as: spare.name)
    }

    func testAfterTheUpdateASharedAccountIsAskedAboutOnce() throws {
        launchHome()
        // B's storage is the first user's, as the older build left it.
        switchUser(toB: true, oldBuild: true)
        assertSignInScreen("still signed in as the first user")
        XCTAssertTrue(app.element(TestID.Login.whoIsThis).waitForExistence(timeout: 10), "doesn't say why it asks")
        XCTAssertTrue(offered(me).waitForExistence(timeout: 10), "the account isn't offered")
        attachScreenshot("who is this")
        // Quit without an answer: still asked.
        switchUser(toB: true)
        assertSignInScreen("signed in without an answer")
        choosePerson(me)
        switchUser(toB: true)
        assertSignedIn(as: me)
        // The first user is asked too, and once.
        switchUser(toB: false)
        assertSignInScreen("the first user was not asked")
        choosePerson(me)
        switchUser(toB: false)
        assertSignedIn(as: me)
    }

    func testOneUserSigningOutOfASharedAccountLeavesTheOtherSignedIn() throws {
        launchHome()
        switchUser(toB: true)
        assertSignInScreen("a new Apple TV user opened as somebody else")
        choosePerson(me)
        enterSettings()
        openPage("account")
        choose(TestID.Settings.signOut)
        app.element(TestID.Settings.signOutConfirm).waitToExist(10)
        XCTAssertTrue(focusDialogButton("Sign out"), "can't reach Sign out in the dialog (on \(focusedLabel))")
        Remote.select()
        app.element(TestID.Shell.signedOut).waitToExist(30)
        switchUser(toB: true)
        assertSignInScreen("signed back in by itself")
        switchUser(toB: false)
        assertSignedIn(as: me)
    }
}
#endif
