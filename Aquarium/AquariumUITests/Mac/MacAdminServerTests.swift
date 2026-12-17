//  The server dashboard's phase 4 pages on the Mac, as suite-admin against
//  the QA server, each in its own window, on throwaway things of the test's
//  own (`AdminTestItems`: `aqtest-ui-mac-…`), never the server's own
//  libraries, plugins or keys: each page opens; a library is created on an
//  empty QA folder chosen in the server's own folder browser, given a second
//  folder, renamed and removed once its name is typed; an API key is
//  created, masked and revoked. Every step is read back from the server.

#if os(macOS)
import XCTest

final class MacAdminServerTests: MacUITestCase {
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

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Label and value: a combined row keeps its text in the value on a Mac.
    private func said(_ e: XCUIElement) -> String {
        guard e.exists else { return "" }
        return e.label + " " + "\(e.value ?? "")"
    }

    private func windowWith(_ id: String) -> XCUIElement {
        app.windows.containing(.any, identifier: id).firstMatch
    }

    private func type(_ id: String, _ text: String) {
        let field = app.textFields[id].firstMatch
        let target = field.exists ? field : any(id)
        target.click()
        target.typeText(text)
    }

    private func click(_ id: String, in root: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = any(id)
        element.waitToExist(20, file: file, line: line)
        scrollIntoView(element, window: windowWith(root))
        element.click()
    }

    /// The Account tab of Settings, scrolled to `page`'s row, which opens
    /// the page in a window of its own.
    private func openPage(_ page: String, launching: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        if launching {
            launch(account: QA.account(named: "suite-admin"))
            app.element(TestID.Home.root).waitToExist(60, file: file, line: line)
        }
        if !app.element(TestID.Settings.window).exists {
            app.typeKey(",", modifierFlags: .command)
            app.element(TestID.Settings.window).waitToExist(20, file: file, line: line)
            let account = any(TestID.Settings.pageLink("account"))
            if account.waitForExistence(timeout: 5) { account.click() } else { app.toolbars.buttons["Account"].firstMatch.click() }
        }
        raiseSettings(file: file, line: line)       // over any page window left open
        let link = any(TestID.Admin.pageLink(page))
        link.waitToExist(20, file: file, line: line)
        // The Account pane scrolls inside a fixed height; phase 4 is the last group.
        let window = settingsWindow
        var n = 0
        while !link.isHittable, n < 20 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).scroll(byDeltaX: 0, deltaY: -300)
            n += 1
        }
        XCTAssertTrue(link.isHittable, "the \(page) row can't be reached", file: file, line: line)
        link.click()
        app.element(TestID.Admin.pageRoot(page)).waitToExist(30, file: file, line: line)
    }

    private func back(from root: String) {
        windowWith(root).buttons["Back"].firstMatch.click()
    }

    private func chooseFolder(_ path: String, file: StaticString = #filePath, line: UInt = #line) {
        app.element(TestID.Admin.folderPicker).waitToExist(15, file: file, line: line)
        type(TestID.Admin.folderPickerPath, path)
        any(TestID.Admin.folderPickerGo).click()
        let current = any(TestID.Admin.folderPickerCurrent)
        XCTAssertTrue(eventually(20) { self.said(current).contains((path as NSString).lastPathComponent) },
                      "the browser never went to \(path): \(said(current))", file: file, line: line)
        let choose = any(TestID.Admin.folderPickerChoose)
        XCTAssertTrue(eventually(10) { choose.isEnabled }, "Choose stays off", file: file, line: line)
        choose.click()
    }

    func testEachPageLoads() throws {
        openPage("libraries")
        XCTAssertTrue(eventually(30) { self.any(TestID.Admin.library("Books")).exists }, "Books isn't listed")
        attachScreenshot("libraries")

        openPage("plugins", launching: false)
        XCTAssertTrue(eventually(30) { self.any(TestID.Admin.plugin("b8715ed16c4745289ad3f72deb539cd4")).exists }, "TMDb isn't listed")
        attachScreenshot("plugins")
        let plugins = TestID.Admin.pageRoot("plugins")
        click(TestID.Admin.pluginsRepositories, in: plugins)
        app.element(TestID.Admin.repositoriesRoot).waitToExist(20)
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.repositoryAdd).exists }, "the repositories never loaded")
        back(from: TestID.Admin.repositoriesRoot)
        click(TestID.Admin.pluginsCatalog, in: plugins)
        app.element(TestID.Admin.catalogRoot).waitToExist(30)
        attachScreenshot("catalog")

        openPage("apiKeys", launching: false)
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.apiKeyAdd).exists }, "API Keys never loaded")
        openPage("backups", launching: false)
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.backupCreate).exists }, "Backups never loaded")
        attachScreenshot("backups")
    }

    func testCreateAddAFolderRenameAndRemoveALibrary() throws {
        guard let folders = AdminTestItems.folders(adminAPI) else { throw XCTSkip("can't find the QA folder") }
        let name = AdminTestItems.freshName("lib")
        let renamed = name.replacingOccurrences(of: "-lib-", with: "-librn-")
        libraries = [name, renamed]
        openPage("libraries")
        let list = TestID.Admin.pageRoot("libraries")

        click(TestID.Admin.libraryAdd, in: list)
        app.element(TestID.Admin.newLibrarySheet).waitToExist(10)
        type(TestID.Admin.newLibraryName, name)
        click(TestID.Admin.newLibraryAddFolder, in: list)
        chooseFolder(folders.one)
        XCTAssertTrue(any(TestID.Admin.newLibraryFolder(folders.one)).waitForExistence(timeout: 10), "the folder wasn't added")
        attachScreenshot("new library")
        any(TestID.Admin.newLibraryCreate).click()
        XCTAssertTrue(eventually(60) { AdminTestItems.library(named: name, self.adminAPI) != nil }, "the library was never made")
        XCTAssertEqual(AdminTestItems.locations(of: name, adminAPI), [folders.one])

        let row = any(TestID.Admin.library(name))
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the new library isn't listed")
        scrollIntoView(row, window: windowWith(list))
        row.click()
        let page = TestID.Admin.libraryRoot
        app.element(page).waitToExist(20)
        click(TestID.Admin.libraryAddFolder, in: page)
        chooseFolder(folders.two)
        XCTAssertTrue(eventually(60) { AdminTestItems.locations(of: name, self.adminAPI).count == 2 },
                      "the second folder never reached the server")
        XCTAssertTrue(eventually(20) { self.any(TestID.Admin.libraryFolder(folders.two)).exists }, "the second folder isn't shown")
        attachScreenshot("two folders")

        let field = any(TestID.Admin.libraryName)
        scrollIntoView(field, window: windowWith(page))
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(renamed)
        click(TestID.Admin.libraryRename, in: page)
        XCTAssertTrue(eventually(60) { AdminTestItems.library(named: renamed, self.adminAPI) != nil }, "never renamed")
        XCTAssertNil(AdminTestItems.library(named: name, adminAPI), "the old name is still there")
        XCTAssertEqual(AdminTestItems.locations(of: renamed, adminAPI).count, 2, "the rename lost a folder")

        click(TestID.Admin.libraryDelete, in: page)
        app.element(TestID.Admin.libraryDeleteSheet).waitToExist(10)
        let confirm = any(TestID.Admin.libraryDeleteConfirm)
        XCTAssertFalse(confirm.isEnabled, "Remove is on before the name is typed")
        type(TestID.Admin.libraryDeleteField, "wrong")
        XCTAssertFalse(confirm.isEnabled, "Remove is on for the wrong name")
        let typed = any(TestID.Admin.libraryDeleteField)
        typed.typeKey("a", modifierFlags: .command)
        typed.typeText(renamed)
        XCTAssertTrue(eventually(5) { confirm.isEnabled }, "Remove stays off for the right name")
        attachScreenshot("remove")
        confirm.click()
        XCTAssertTrue(eventually(60) { AdminTestItems.library(named: renamed, self.adminAPI) == nil }, "the library is still there")
        XCTAssertTrue(app.element(list).waitForExistence(timeout: 20), "didn't go back to Libraries")
        XCTAssertNotNil(AdminTestItems.library(named: "Movies", adminAPI), "the server's own library went")
        libraries = []
    }

    func testCreateAndRevokeAnAPIKey() throws {
        let appName = AdminTestItems.freshName("key")
        keyApp = appName
        openPage("apiKeys")
        let root = TestID.Admin.pageRoot("apiKeys")

        click(TestID.Admin.apiKeyAdd, in: root)
        app.element(TestID.Admin.apiKeySheet).waitToExist(10)
        type(TestID.Admin.apiKeyAppName, appName)
        any(TestID.Admin.apiKeyCreate).click()
        XCTAssertTrue(eventually(20) { AdminTestItems.key(app: appName, self.adminAPI) != nil }, "the key was never made")
        let token = try XCTUnwrap(AdminTestItems.key(app: appName, adminAPI)?["AccessToken"] as? String)

        let value = any(TestID.Admin.apiKeyValue(appName))
        XCTAssertTrue(value.waitForExistence(timeout: 20), "the new key isn't listed")
        XCTAssertTrue(said(value).contains(token), "a new key is shown in full: \(said(value))")
        click(TestID.Admin.apiKeyReveal(appName), in: root)
        XCTAssertTrue(eventually(5) { !self.said(value).contains(token) }, "Hide left the key showing")
        XCTAssertTrue(said(value).contains(String(token.suffix(4))), "the masked key doesn't say how it ends: \(said(value))")
        attachScreenshot("key")

        click(TestID.Admin.apiKeyRevoke(appName), in: root)
        let sure = any(TestID.Admin.apiKeyRevokeConfirm)
        XCTAssertTrue(sure.waitForExistence(timeout: 10), "Revoke didn't ask first")
        sure.click()
        XCTAssertTrue(eventually(20) { AdminTestItems.key(app: appName, self.adminAPI) == nil }, "the key is still there")
        XCTAssertNotNil(AdminTestItems.key(app: "qa-livetv", adminAPI), "another key went")
        keyApp = nil
    }
}
#endif
