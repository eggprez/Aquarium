//  The server dashboard's phase 4 pages on the iPad, as suite-admin against
//  the QA server, on throwaway things of the test's own (`AdminTestItems`:
//  `aqtest-ui-ipad-…`), never the server's own libraries, plugins or keys:
//  each page opens; a library is created on an empty QA folder chosen in the
//  server's own folder browser, given a second folder, renamed and removed
//  once its name is typed; an API key is created, masked and revoked. Every
//  step is read back from the server.

#if os(iOS)
import XCTest

final class PadAdminServerTests: PadUITestCase {
    private var adminAPI: JellyfinAPI!
    private var libraries: [String] = []
    private var keyApp: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard let admin = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        adminAPI = try JellyfinAPI.signIn(admin)
        AdminTestItems.sweep(adminAPI)
    }

    override func tearDownWithError() throws {
        if let adminAPI {
            AdminTestItems.removeLibraries(startingWith: libraries, adminAPI)
            if let keyApp { AdminTestItems.revokeKeys(app: keyApp, adminAPI) }
        }
        try super.tearDownWithError()
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + (e.value as? String ?? "")
    }

    /// Scrolls the page `root` until `element` is on screen: down, then
    /// back up. Rows below the fold don't exist for the test until scrolled
    /// to, and a list row on the iPad can be on screen yet not "hittable".
    @discardableResult
    private func reach(_ element: XCUIElement, in root: String) -> XCUIElement {
        func onScreen() -> Bool {
            guard element.exists else { return false }
            // Above the keyboard, which covers what's under it.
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

    private func type(_ id: String, _ text: String, in root: String) {
        let field = app.textFields[id]
        reach(field, in: root).padTap()
        field.typeText(text)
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
        // A Form's rows below the fold don't exist until scrolled to.
        app.element(account).waitToExist(15, file: file, line: line)
        XCTAssertTrue(reach(link, in: account).exists, "can't reach the \(page) row", file: file, line: line)
        link.padTap(file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func chooseFolder(_ path: String, file: StaticString = #filePath, line: UInt = #line) {
        let picker = TestID.Admin.folderPicker
        app.element(picker).waitToExist(15, file: file, line: line)
        type(TestID.Admin.folderPickerPath, path, in: picker)
        app.buttons[TestID.Admin.folderPickerGo].padTap(file: file, line: line)
        let current = any(TestID.Admin.folderPickerCurrent)
        XCTAssertTrue(eventually(20) { self.said(current).contains((path as NSString).lastPathComponent) },
                      "the browser never went to \(path): \(said(current))", file: file, line: line)
        let choose = app.buttons[TestID.Admin.folderPickerChoose]
        XCTAssertTrue(eventually(10) { choose.isEnabled }, "Choose stays off", file: file, line: line)
        choose.padTap(file: file, line: line)
    }

    func testEachPageLoads() throws {
        openAccount()
        openPage("libraries")
        XCTAssertTrue(eventually(30) { self.reach(self.any(TestID.Admin.library("Books")), in: TestID.Admin.pageRoot("libraries")).exists }, "Books isn't listed")
        attachScreenshot("libraries")
        back()

        openPage("plugins")
        let plugins = TestID.Admin.pageRoot("plugins")
        XCTAssertTrue(eventually(30) { self.reach(self.any(TestID.Admin.plugin("b8715ed16c4745289ad3f72deb539cd4")), in: plugins).exists },
                      "TMDb isn't listed")
        attachScreenshot("plugins")
        reach(any(TestID.Admin.pluginsRepositories), in: plugins).padTap()
        app.element(TestID.Admin.repositoriesRoot).waitToExist(20)
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.repositoryAdd).exists }, "the repositories never loaded")
        back()
        reach(any(TestID.Admin.pluginsCatalog), in: plugins).padTap()
        app.element(TestID.Admin.catalogRoot).waitToExist(30)
        attachScreenshot("catalog")
        back()
        back()

        openPage("apiKeys")
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.apiKeyAdd).exists }, "API Keys never loaded")
        back()
        openPage("backups")
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.backupCreate).exists }, "Backups never loaded")
        attachScreenshot("backups")
    }

    func testCreateAddAFolderRenameAndRemoveALibrary() throws {
        guard let folders = AdminTestItems.folders(adminAPI) else { throw XCTSkip("can't find the QA folder") }
        let name = AdminTestItems.freshName("lib")
        let renamed = name.replacingOccurrences(of: "-lib-", with: "-librn-")
        libraries = [name, renamed]
        openAccount()
        openPage("libraries")

        any(TestID.Admin.libraryAdd).padTap()
        let sheet = TestID.Admin.newLibrarySheet
        app.element(sheet).waitToExist(10)
        type(TestID.Admin.newLibraryName, name, in: sheet)
        reach(any(TestID.Admin.newLibraryAddFolder), in: sheet).padTap()
        chooseFolder(folders.one)
        XCTAssertTrue(any(TestID.Admin.newLibraryFolder(folders.one)).waitForExistence(timeout: 10), "the folder wasn't added")
        attachScreenshot("new library")
        app.buttons[TestID.Admin.newLibraryCreate].padTap()
        XCTAssertTrue(eventually(60) { AdminTestItems.library(named: name, self.adminAPI) != nil }, "the library was never made")
        XCTAssertEqual(AdminTestItems.locations(of: name, adminAPI), [folders.one])

        let list = TestID.Admin.pageRoot("libraries")
        let row = any(TestID.Admin.library(name))
        XCTAssertTrue(eventually(30) { self.reach(row, in: list).exists }, "the new library isn't listed")
        row.padTap()
        let page = TestID.Admin.libraryRoot
        app.element(page).waitToExist(20)
        reach(any(TestID.Admin.libraryAddFolder), in: page).padTap()
        chooseFolder(folders.two)
        XCTAssertTrue(eventually(60) { AdminTestItems.locations(of: name, self.adminAPI).count == 2 },
                      "the second folder never reached the server")
        attachScreenshot("two folders")

        let field = app.textFields[TestID.Admin.libraryName]
        reach(field, in: page)
        AdminTestItems.replaceText(in: field, with: renamed, app)
        reach(app.buttons[TestID.Admin.libraryRename], in: page).padTap()
        XCTAssertTrue(eventually(60) { AdminTestItems.library(named: renamed, self.adminAPI) != nil }, "never renamed")
        XCTAssertNil(AdminTestItems.library(named: name, adminAPI), "the old name is still there")
        XCTAssertEqual(AdminTestItems.locations(of: renamed, adminAPI).count, 2, "the rename lost a folder")

        reach(app.buttons[TestID.Admin.libraryDelete], in: page).padTap()
        let delete = TestID.Admin.libraryDeleteSheet
        app.element(delete).waitToExist(10)
        let confirm = app.buttons[TestID.Admin.libraryDeleteConfirm]
        XCTAssertFalse(confirm.isEnabled, "Remove is on before the name is typed")
        type(TestID.Admin.libraryDeleteField, "wrong", in: delete)
        XCTAssertFalse(confirm.isEnabled, "Remove is on for the wrong name")
        app.textFields[TestID.Admin.libraryDeleteField].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + renamed)
        XCTAssertTrue(eventually(5) { confirm.isEnabled }, "Remove stays off for the right name")
        attachScreenshot("remove")
        confirm.padTap()
        XCTAssertTrue(eventually(60) { AdminTestItems.library(named: renamed, self.adminAPI) == nil }, "the library is still there")
        XCTAssertTrue(app.element(list).waitForExistence(timeout: 20), "didn't go back to Libraries")
        XCTAssertNotNil(AdminTestItems.library(named: "Movies", adminAPI), "the server's own library went")
        libraries = []
    }

    func testCreateAndRevokeAnAPIKey() throws {
        let appName = AdminTestItems.freshName("key")
        keyApp = appName
        openAccount()
        openPage("apiKeys")

        any(TestID.Admin.apiKeyAdd).padTap()
        let sheet = TestID.Admin.apiKeySheet
        app.element(sheet).waitToExist(10)
        type(TestID.Admin.apiKeyAppName, appName, in: sheet)
        app.buttons[TestID.Admin.apiKeyCreate].padTap()
        XCTAssertTrue(eventually(20) { AdminTestItems.key(app: appName, self.adminAPI) != nil }, "the key was never made")
        let token = try XCTUnwrap(AdminTestItems.key(app: appName, adminAPI)?["AccessToken"] as? String)

        let root = TestID.Admin.pageRoot("apiKeys")
        let value = any(TestID.Admin.apiKeyValue(appName))
        // The newest key is at the top; its text never reads as hittable.
        XCTAssertTrue(value.waitForExistence(timeout: 20), "the new key isn't listed")
        XCTAssertTrue(said(value).contains(token), "a new key is shown in full: \(said(value))")
        reach(app.buttons[TestID.Admin.apiKeyReveal(appName)], in: root).padTap()
        XCTAssertTrue(eventually(5) { !self.said(value).contains(token) }, "Hide left the key showing")
        XCTAssertTrue(said(value).contains(String(token.suffix(4))), "the masked key doesn't say how it ends: \(said(value))")
        attachScreenshot("key")

        reach(app.buttons[TestID.Admin.apiKeyRevoke(appName)], in: root).padTap()
        let sure = app.buttons.matching(identifier: TestID.Admin.apiKeyRevokeConfirm).firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 10), "Revoke didn't ask first")
        sure.padTap()
        XCTAssertTrue(eventually(20) { AdminTestItems.key(app: appName, self.adminAPI) == nil }, "the key is still there")
        XCTAssertNotNil(AdminTestItems.key(app: "qa-livetv", adminAPI), "another key went")
        keyApp = nil
    }
}
#endif
