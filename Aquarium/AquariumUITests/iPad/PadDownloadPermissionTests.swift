//  "Download Not Available" on an iPad: an account the server won't let
//  download still sees Download where it was, every choice greyed out under
//  those words. The app is launched reading its server as one that refuses
//  downloads (`TestLaunch.noDownloads`); no QA account is touched.

#if os(iOS)
import XCTest

final class PadDownloadPermissionTests: PadUITestCase {
    private static let refused = ["-\(TestLaunch.noDownloads)", "YES"]
    private static let words = "Download Not Available"

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func dismissMenu() {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.04)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
    }

    func testATitlesDownloadMenuIsGreyedOut() throws {
        let film = try fx.item("film.long_direct")
        launchHome(arguments: Self.refused)
        openItem(film.id)
        let download = app.element(TestID.Detail.download)
        XCTAssertTrue(reveal(download))
        download.padTap()
        let said = any(TestID.Transcode.detailDownloadRefused)
        XCTAssertTrue(said.waitForExistence(timeout: 20), "the Download menu doesn't say “\(Self.words)”")
        XCTAssertEqual(said.label, Self.words)
        XCTAssertFalse(said.isEnabled, "the words are greyed out")
        let original = any(TestID.Detail.downloadQuality("Original quality"))
        XCTAssertTrue(original.exists, "Original is still listed")
        XCTAssertFalse(original.isEnabled, "Original can't be picked")
        XCTAssertFalse(any(TestID.Detail.downloadQuality("480p · 2 Mbps (transcoded)")).isEnabled, "480p can't be picked")
        XCTAssertFalse(any(TestID.Transcode.detailDownload).exists, "said as a conversion the server won't make")
        attachScreenshot("ipad download not available")
        dismissMenu()
    }

    func testAShowsWholeSeriesIsGreyedOut() throws {
        let show = try fx.item("show.long")
        launchHome(arguments: Self.refused)
        openItem(show.id)
        let download = app.element(TestID.Detail.download)
        XCTAssertTrue(reveal(download), "Download on a show's page")
        download.padTap()
        let byId = app.buttons.matching(identifier: TestID.Detail.downloadSeries).firstMatch
        let series = byId.waitForExistence(timeout: 5) ? byId
            : app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Whole Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10), "Whole Series")
        series.padTap()
        let said = app.buttons.matching(NSPredicate(format: "label == %@", Self.words)).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 10), "Whole Series doesn't say “\(Self.words)”")
        XCTAssertFalse(said.isEnabled)
        let original = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Original'")).firstMatch
        XCTAssertTrue(original.exists, "Original is still listed")
        XCTAssertFalse(original.isEnabled, "Original can't be picked")
        dismissMenu()
    }

    func testAnAccountThatMayDownloadSeesNothingGreyedOut() throws {
        let film = try fx.item("film.long_direct")
        launchHome()
        openItem(film.id)
        let download = app.element(TestID.Detail.download)
        XCTAssertTrue(reveal(download))
        download.padTap()
        let original = any(TestID.Detail.downloadQuality("Original quality"))
        XCTAssertTrue(original.waitForExistence(timeout: 20))
        XCTAssertTrue(original.isEnabled)
        XCTAssertFalse(any(TestID.Transcode.detailDownloadRefused).exists)
        dismissMenu()
    }
}
#endif
