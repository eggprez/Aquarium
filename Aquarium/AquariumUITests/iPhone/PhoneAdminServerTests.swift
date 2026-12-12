//  The server dashboard's phase 4 pages on the phone, as suite-admin against
//  the QA server, on throwaway things of the test's own (`AdminTestItems`:
//  `aqtest-ui-iphone-…`), never the server's own libraries, plugins or keys:
//  - Libraries, Plugins (with Catalog and Repositories), API Keys and
//    Backups each open, and list what the server has.
//  - A library is created on an empty QA folder chosen in the server's own
//    folder browser (a path typed and gone to), given a second folder,
//    renamed, and removed once its name is typed; the server has each step.
//  - An API key is created (shown in full once), hidden to its masked form,
//    and revoked after the question; the server has each step.

#if os(iOS)
import XCTest

final class PhoneAdminServerTests: PhoneSettingsDriverCase {
    private var adminAPI: JellyfinAPI!
    private var libraries: [String] = []
    private var keyApp: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        try standardOnly()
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

    private func openPage(_ page: String, file: StaticString = #filePath, line: UInt = #line) {
        let link = any(TestID.Admin.pageLink(page))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(link).exists }, "no \(page) row", file: file, line: line)
        link.tapNow(20, file: file, line: line)
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func openAccount() {
        launchHome(account: QA.account(named: "suite-admin"))
        openSettings(page: "advanced")
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func type(_ id: String, _ text: String) {
        let field = app.textFields[id]
        bring(field).tap()
        field.typeText(text)
    }

    /// Choose `path` in the server's folder browser: typed, gone to, chosen.
    private func chooseFolder(_ path: String, file: StaticString = #filePath, line: UInt = #line) {
        app.element(TestID.Admin.folderPicker).waitToExist(15, file: file, line: line)
        let field = app.textFields[TestID.Admin.folderPickerPath]
        field.waitToExist(10, file: file, line: line)
        field.tap()
        field.typeText(path)
        app.buttons[TestID.Admin.folderPickerGo].tap()
        let current = any(TestID.Admin.folderPickerCurrent)
        XCTAssertTrue(eventually(timeout: 20) { self.said(current).contains((path as NSString).lastPathComponent) },
                      "the browser never went to \(path): \(said(current))", file: file, line: line)
        let choose = app.buttons[TestID.Admin.folderPickerChoose]
        XCTAssertTrue(eventually(timeout: 10) { choose.isEnabled }, "Choose stays off", file: file, line: line)
        choose.tap()
    }

    func testEachPageLoads() throws {
        openAccount()
        openPage("libraries")
        XCTAssertTrue(eventually(timeout: 30) { self.bring(self.any(TestID.Admin.library("Books"))).exists }, "Books isn't listed")
        attachScreenshot("libraries")
        back()

        openPage("plugins")
        let tmdb = any(TestID.Admin.plugin("b8715ed16c4745289ad3f72deb539cd4"))
        XCTAssertTrue(eventually(timeout: 30) { self.bring(tmdb).exists }, "TMDb isn't listed")
        attachScreenshot("plugins")
        bring(any(TestID.Admin.pluginsRepositories)).tapNow(20)
        app.element(TestID.Admin.repositoriesRoot).waitToExist(20)
        XCTAssertTrue(eventually(timeout: 20) { self.any(TestID.Admin.repositoryAdd).exists }, "the repositories never loaded")
        back()
        bring(any(TestID.Admin.pluginsCatalog)).tapNow(20)
        app.element(TestID.Admin.catalogRoot).waitToExist(30)
        attachScreenshot("catalog")
        back()
        back()

        openPage("apiKeys")
        XCTAssertTrue(eventually(timeout: 20) { self.any(TestID.Admin.apiKeyAdd).exists }, "API Keys never loaded")
        back()

        openPage("backups")
        XCTAssertTrue(eventually(timeout: 20) { self.any(TestID.Admin.backupCreate).exists }, "Backups never loaded")
        attachScreenshot("backups")
    }

    func testCreateAddAFolderRenameAndRemoveALibrary() throws {
        guard let folders = AdminTestItems.folders(adminAPI) else { throw XCTSkip("can't find the QA folder") }
        let name = AdminTestItems.freshName("lib")
        let renamed = name.replacingOccurrences(of: "-lib-", with: "-librn-")
        libraries = [name, renamed]
        openAccount()
        openPage("libraries")

        // Create: a kind, a name and one folder from the server's browser.
        bring(any(TestID.Admin.libraryAdd)).tapNow(20)
        app.element(TestID.Admin.newLibrarySheet).waitToExist(10)
        type(TestID.Admin.newLibraryName, name)
        bring(any(TestID.Admin.newLibraryAddFolder)).tapNow(10)
        chooseFolder(folders.one)
        XCTAssertTrue(any(TestID.Admin.newLibraryFolder(folders.one)).waitForExistence(timeout: 10), "the folder wasn't added")
        attachScreenshot("new library")
        app.buttons[TestID.Admin.newLibraryCreate].tap()
        XCTAssertTrue(eventually(timeout: 60) { AdminTestItems.library(named: name, self.adminAPI) != nil }, "the library was never made")
        XCTAssertEqual(AdminTestItems.locations(of: name, adminAPI), [folders.one])
        let options = AdminTestItems.library(named: name, adminAPI)?["LibraryOptions"] as? [String: Any]
        XCTAssertEqual(options?["EnableInternetProviders"] as? Bool, true, "made without the whole options object")

        // Its page: a second folder.
        let row = any(TestID.Admin.library(name))
        XCTAssertTrue(eventually(timeout: 30) { self.bring(row).exists }, "the new library isn't listed")
        row.tapNow(10)
        app.element(TestID.Admin.libraryRoot).waitToExist(20)
        bring(any(TestID.Admin.libraryAddFolder)).tapNow(20)
        chooseFolder(folders.two)
        XCTAssertTrue(eventually(timeout: 60) { AdminTestItems.locations(of: name, self.adminAPI).count == 2 },
                      "the second folder never reached the server")
        XCTAssertTrue(eventually(timeout: 20) { self.any(TestID.Admin.libraryFolder(folders.two)).exists }, "the second folder isn't shown")
        attachScreenshot("two folders")

        // Rename.
        let field = app.textFields[TestID.Admin.libraryName]
        _ = bring(field)
        AdminTestItems.replaceText(in: field, with: renamed, app)
        bring(app.buttons[TestID.Admin.libraryRename]).tapNow(10)
        XCTAssertTrue(eventually(timeout: 60) { AdminTestItems.library(named: renamed, self.adminAPI) != nil }, "never renamed")
        XCTAssertNil(AdminTestItems.library(named: name, adminAPI), "the old name is still there")
        XCTAssertEqual(AdminTestItems.locations(of: renamed, adminAPI).count, 2, "the rename lost a folder")

        // Remove: the name has to be typed.
        bring(app.buttons[TestID.Admin.libraryDelete]).tapNow(20)
        app.element(TestID.Admin.libraryDeleteSheet).waitToExist(10)
        let confirm = app.buttons[TestID.Admin.libraryDeleteConfirm]
        XCTAssertFalse(confirm.isEnabled, "Remove is on before the name is typed")
        type(TestID.Admin.libraryDeleteField, "wrong")
        XCTAssertFalse(confirm.isEnabled, "Remove is on for the wrong name")
        app.textFields[TestID.Admin.libraryDeleteField].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + renamed)
        XCTAssertTrue(eventually(timeout: 5) { confirm.isEnabled }, "Remove stays off for the right name")
        attachScreenshot("remove")
        confirm.tap()
        XCTAssertTrue(eventually(timeout: 60) { AdminTestItems.library(named: renamed, self.adminAPI) == nil }, "the library is still there")
        XCTAssertTrue(app.element(TestID.Admin.pageRoot("libraries")).waitForExistence(timeout: 20), "didn't go back to Libraries")
        XCTAssertTrue(eventually(timeout: 20) { !self.any(TestID.Admin.library(renamed)).exists }, "the row stayed")
        XCTAssertTrue(AdminTestItems.library(named: "Movies", adminAPI) != nil, "the server's own library went")
        libraries = []
    }

    func testCreateAndRevokeAnAPIKey() throws {
        let appName = AdminTestItems.freshName("key")
        keyApp = appName
        openAccount()
        openPage("apiKeys")

        bring(any(TestID.Admin.apiKeyAdd)).tapNow(20)
        app.element(TestID.Admin.apiKeySheet).waitToExist(10)
        type(TestID.Admin.apiKeyAppName, appName)
        app.buttons[TestID.Admin.apiKeyCreate].tap()
        XCTAssertTrue(eventually(timeout: 20) { AdminTestItems.key(app: appName, self.adminAPI) != nil }, "the key was never made")
        let token = try XCTUnwrap(AdminTestItems.key(app: appName, adminAPI)?["AccessToken"] as? String)

        // Shown in full once made; masked after Hide.
        let value = any(TestID.Admin.apiKeyValue(appName))
        XCTAssertTrue(eventually(timeout: 20) { self.bring(value).exists }, "the new key isn't listed")
        XCTAssertTrue(said(value).contains(token), "a new key is shown in full: \(said(value))")
        bring(app.buttons[TestID.Admin.apiKeyReveal(appName)]).tapNow(10)
        XCTAssertTrue(eventually(timeout: 5) { !self.said(value).contains(token) }, "Hide left the key showing")
        XCTAssertTrue(said(value).contains(String(token.suffix(4))), "the masked key doesn't say how it ends: \(said(value))")
        attachScreenshot("key")

        // Revoke, after the question.
        bring(app.buttons[TestID.Admin.apiKeyRevoke(appName)]).tapNow(10)
        let sure = app.buttons.matching(identifier: TestID.Admin.apiKeyRevokeConfirm).firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 10), "Revoke didn't ask first")
        sure.tap()
        XCTAssertTrue(eventually(timeout: 20) { AdminTestItems.key(app: appName, self.adminAPI) == nil }, "the key is still there")
        XCTAssertTrue(eventually(timeout: 20) { !self.any(TestID.Admin.apiKey(appName)).exists }, "the row stayed")
        XCTAssertNotNil(AdminTestItems.key(app: "qa-livetv", adminAPI), "another key went")
        keyApp = nil
    }
}
#endif
