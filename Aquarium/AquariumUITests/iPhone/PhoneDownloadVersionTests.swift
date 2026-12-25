//  Downloading a title that has several versions on the server: which one is
//  asked every time, on the title's page and in a card's menu, and what
//  comes down is the one picked. FX Versions has three files ("2160p HEVC",
//  "1080p H264", "480p MPEG2").

#if os(iOS)
import XCTest

final class PhoneDownloadVersionTests: PhoneUITestCase {
    private static let versions = ["2160p HEVC", "1080p H264", "480p MPEG2"]

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func row(_ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", words, words + ",")).firstMatch
    }
    /// A submenu's rows lose their identifiers: found by their words then.
    private var original: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Original'")).firstMatch
    }

    private func dismissMenu() {
        for _ in 0..<3 {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            if !row(Self.versions[1]).exists { break }
        }
    }

    private func openDownloadMenu(file: StaticString = #filePath, line: UInt = #line) {
        app.button(TestID.Detail.download).tapNow(20, file: file, line: line)
        for name in Self.versions {
            XCTAssertTrue(row(name).waitForExistence(timeout: 10), "\(name) is not offered", file: file, line: line)
        }
        XCTAssertFalse(original.exists, "a quality before the version is known", file: file, line: line)
    }

    /// The versions come first, each with its own sizes, and the second one
    /// comes down as itself: its name is on the card in Downloads.
    func testTheVersionPickedIsTheOneDownloaded() throws {
        try standardOnly()
        launchHome()
        let film = try openFixture("film.versions")
        openDownloadMenu()
        attachScreenshot("which version")
        row(Self.versions[1]).tap()
        XCTAssertTrue(original.waitForExistence(timeout: 10), "no qualities for the version")
        XCTAssertTrue(original.label.contains("19.8") || original.label.contains("20 MB") || original.label.contains("18.9"),
                      "not the 1080p file's size: \(original.label)")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '4K'")).firstMatch.exists,
                       "a 4K rung for a 1080p file")
        attachScreenshot("the qualities of 1080p H264")
        original.tap()
        let anyway = any(TestID.Downloads.spacePromptAnyway)
        if anyway.waitForExistence(timeout: 3) { anyway.tap() }
        goBack()
        moreSection("downloads")
        app.element(TestID.Downloads.root).waitToExist(20)
        let card = any(TestID.Downloads.filmCard(film.id))
        card.waitToExist(120)
        let says = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '1080p H264 · Original quality'")).firstMatch
        XCTAssertTrue(says.waitForExistence(timeout: 10), "the card doesn't say which version it is")
        attachScreenshot("the version downloaded")
        card.press(forDuration: 1.2)
        any(TestID.Downloads.filmCardDelete(film.id)).tapNow(10)
        let confirm = any(TestID.Downloads.deletionConfirm)
        if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        XCTAssertTrue(card.waitToVanish(20))
    }

    /// Asked every time: opened again, nothing has been chosen for them.
    func testItIsAskedAgainTheNextTime() throws {
        launchHome()
        _ = try openFixture("film.versions")
        openDownloadMenu()
        row(Self.versions[2]).tap()
        XCTAssertTrue(original.waitForExistence(timeout: 10))
        dismissMenu()
        openDownloadMenu()
        dismissMenu()
    }

    /// A card in a list, whose item may have come without its files: the
    /// versions are in its menu, or are asked for once a quality is picked.
    /// Backing out downloads nothing.
    func testACardsMenuAsksToo() throws {
        try standardOnly()
        launchHome()
        let film = try Fixtures.require().item("film.versions")
        search(film.name)
        let card = app.buttons.matching(identifier: TestID.Item.card(film.id)).firstMatch
        card.waitToExist(30)
        card.press(forDuration: 1.2)
        menuItem(TestID.Item.menuDownload, label: "Download").tapNow(10)
        if row(Self.versions[1]).waitForExistence(timeout: 5) {
            row(Self.versions[1]).tap()
            XCTAssertTrue(original.waitForExistence(timeout: 10), "no qualities for the version")
            attachScreenshot("a card's versions")
            dismissMenu()
        } else {
            original.tapNow(10)
            let choice = app.buttons[Self.versions[1]].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 20), "the version was not asked for")
            attachScreenshot("a card's question")
            let cancel = app.buttons["Cancel"].firstMatch
            if cancel.exists { cancel.tap() } else { dismissMenu() }
            XCTAssertTrue(choice.waitToVanish(10))
        }
    }

    /// One version: the qualities at once, as before.
    func testOneVersionIsNotAskedAbout() throws {
        launchHome()
        _ = try openFixture("film.long_direct")
        app.button(TestID.Detail.download).tapNow(20)
        XCTAssertTrue(any(TestID.Detail.downloadQuality("Original quality")).waitForExistence(timeout: 10))
        dismissMenu()
    }

    /// An account that may not download is offered no versions, only the
    /// greyed-out qualities.
    func testAnAccountThatMayNotDownloadIsNotAsked() throws {
        launchHome(arguments: ["-\(TestLaunch.noDownloads)", "YES"])
        _ = try openFixture("film.versions")
        app.button(TestID.Detail.download).tapNow(20)
        XCTAssertTrue(any(TestID.Transcode.detailDownloadRefused).waitForExistence(timeout: 20))
        for name in Self.versions { XCTAssertFalse(row(name).exists, "\(name) is offered") }
        dismissMenu()
    }
}
#endif
