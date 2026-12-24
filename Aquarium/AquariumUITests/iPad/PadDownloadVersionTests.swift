//  Downloading a title that has several versions on the server, on an iPad:
//  the versions come first in the Download menu, on the title's page and in a
//  card's menu, each with its own qualities. FX Versions has three files.

#if os(iOS)
import XCTest

final class PadDownloadVersionTests: PadUITestCase {
    private static let versions = ["2160p HEVC", "1080p H264", "480p MPEG2"]

    private func row(_ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", words, words + ",")).firstMatch
    }
    /// A submenu's rows lose their identifiers: found by their words then.
    private var original: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Original'")).firstMatch
    }
    private func dismissMenu() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.04)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
    }

    func testTheVersionPickedIsTheOneDownloaded() throws {
        let film = try fx.item("film.versions")
        launchHome()
        openItem(film.id)
        let download = app.element(TestID.Detail.download)
        XCTAssertTrue(reveal(download))
        download.padTap()
        for name in Self.versions { XCTAssertTrue(row(name).waitForExistence(timeout: 10), "\(name) is not offered") }
        XCTAssertFalse(original.exists, "a quality before the version is known")
        attachScreenshot("ipad which version")
        row(Self.versions[1]).padTap()
        original.padTap()
        showSection("downloads")
        let card = app.element(TestID.Downloads.filmCard(film.id))
        XCTAssertTrue(card.waitForExistence(timeout: 120), "the film among the downloaded films")
        let says = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '1080p H264 · Original quality'")).firstMatch
        XCTAssertTrue(says.waitForExistence(timeout: 10), "the card doesn't say which version it is")
        contextMenu(on: card, waitingFor: TestID.Downloads.filmCardDelete(film.id))
        app.button(TestID.Downloads.filmCardDelete(film.id)).padTap()
        let confirm = app.button(TestID.Downloads.deletionConfirm)
        if confirm.waitForExistence(timeout: 3) { confirm.padTap() }
        XCTAssertTrue(card.waitToVanish(20))
    }

    /// A card in Search, whose item comes without its files: the versions are
    /// in its menu, or are asked for once a quality is picked.
    func testACardsMenuAsksToo() throws {
        let film = try fx.item("film.versions")
        launchHome()
        app.button(TestID.Sidebar.searchRow).padTap()
        app.element(TestID.Search.root).waitToExist(20)
        let field = app.textFields[TestID.Search.field].exists
            ? app.textFields[TestID.Search.field] : app.searchFields[TestID.Search.field]
        field.waitToExist(10)
        field.padTap()
        field.typeText(film.name + "\n")
        let target = cardButton(film.id)
        XCTAssertTrue(target.waitForExistence(timeout: 30))
        contextMenu(on: target, waitingFor: TestID.Item.menuDownload)
        app.button(TestID.Item.menuDownload).padTap()
        if row(Self.versions[1]).waitForExistence(timeout: 5) {
            row(Self.versions[1]).padTap()
            XCTAssertTrue(original.waitForExistence(timeout: 10), "no qualities for the version")
        } else {
            original.padTap()
            XCTAssertTrue(app.buttons[Self.versions[1]].firstMatch.waitForExistence(timeout: 20), "the version was not asked for")
        }
        attachScreenshot("ipad card version")
        dismissMenu()
    }

    func testAnAccountThatMayNotDownloadIsNotAsked() throws {
        let film = try fx.item("film.versions")
        launchHome(arguments: ["-\(TestLaunch.noDownloads)", "YES"])
        openItem(film.id)
        let download = app.element(TestID.Detail.download)
        XCTAssertTrue(reveal(download))
        download.padTap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: TestID.Transcode.detailDownloadRefused)
            .firstMatch.waitForExistence(timeout: 20))
        for name in Self.versions { XCTAssertFalse(row(name).exists, "\(name) is offered") }
        dismissMenu()
    }
}
#endif
