#if os(iOS)
import XCTest

/// "Download Not Available": an account the server won't let download (the
/// user's "allow media downloads" switch, off) still sees Download where it
/// was, with every choice greyed out under those words, and nothing is
/// queued. The app is launched reading its server as one that refuses
/// downloads (`TestLaunch.noDownloads`); no account on the QA server is
/// touched.
final class PhoneDownloadPermissionTests: PhoneSettingsDriverCase {
    private static let refused = ["-\(TestLaunch.noDownloads)", "YES"]
    private static let words = "Download Not Available"

    private func dismissMenu() {
        for _ in 0..<2 {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            if !any(TestID.Transcode.detailDownloadRefused).exists { break }
        }
    }

    /// A film's page: the menu opens, says why, and no quality can be picked.
    func testATitlesDownloadMenuIsGreyedOutAndQueuesNothing() throws {
        try standardOnly()
        launchHome(arguments: Self.refused)
        let film = try openFixture("film.long_direct")
        app.button(TestID.Detail.download).tapNow(20)
        let said = any(TestID.Transcode.detailDownloadRefused)
        XCTAssertTrue(said.waitForExistence(timeout: 20), "the Download menu doesn't say “\(Self.words)”")
        XCTAssertEqual(said.label, Self.words)
        XCTAssertFalse(said.isEnabled, "the words are greyed out")
        let original = any(TestID.Detail.downloadQuality("Original quality"))
        let small = any(TestID.Detail.downloadQuality("480p · 2 Mbps (transcoded)"))
        XCTAssertTrue(original.exists, "Original is still listed")
        XCTAssertFalse(original.isEnabled, "Original can't be picked: the file itself is what is refused")
        XCTAssertTrue(small.exists, "480p is still listed")
        XCTAssertFalse(small.isEnabled, "480p can't be picked")
        XCTAssertFalse(any(TestID.Transcode.detailDownload).exists, "said as a conversion the server won't make, which it isn't")
        attachScreenshot("download not available (\(device.rawValue))")
        // Tapped all the same: a greyed-out row takes nothing.
        original.tap()
        dismissMenu()

        // Nothing was asked for: the Downloads page has neither a transfer
        // nor anything waiting.
        tab("More")
        if !app.element(TestID.Downloads.root).waitForExistence(timeout: 3) {
            if !app.element(TestID.Shell.more).exists { goBack() }
            moreSection("downloads")
        }
        app.element(TestID.Downloads.root).waitToExist(20)
        XCTAssertFalse(any(TestID.Downloads.transfer(film.id)).waitForExistence(timeout: 4), "a refused download is arriving")
        XCTAssertFalse(any(TestID.Downloads.queued(film.id)).exists, "a refused download is waiting")
    }

    /// A show's page: Whole Series and each season are refused the same way.
    func testAShowsDownloadMenuIsGreyedOut() throws {
        try standardOnly()
        launchHome(arguments: Self.refused)
        _ = try openFixture("show.long")
        app.button(TestID.Detail.download).tapNow(20)
        // Whole Series is a menu inside the menu; its rows are found by
        // their words, since rows that deep lose their identifiers.
        let series = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Whole Series'")).firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 20), "no Whole Series")
        series.tap()
        let said = app.buttons.matching(NSPredicate(format: "label == %@", Self.words)).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 10), "Whole Series doesn't say “\(Self.words)”")
        XCTAssertFalse(said.isEnabled)
        let original = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Original'")).firstMatch
        XCTAssertTrue(original.exists, "Original is still listed")
        XCTAssertFalse(original.isEnabled, "Original can't be picked")
        attachScreenshot("whole series not available (\(device.rawValue))")
    }

    /// Settings says it under Download quality, and whose switch it is.
    func testSettingsSaysDownloadsAreNotAvailable() throws {
        try standardOnly()
        launchHome(arguments: Self.refused)
        openSettings(page: "downloads")
        let said = any(TestID.Transcode.settingsDownloadRefused)
        XCTAssertTrue(said.waitForExistence(timeout: 20), "nothing under Download quality")
        XCTAssertTrue(said.label.hasPrefix(Self.words), said.label)
        XCTAssertTrue(said.label.contains("Whoever runs the server"), said.label)
    }

    /// An account that may download sees none of it.
    func testAnAccountThatMayDownloadSeesNothingGreyedOut() throws {
        try standardOnly()
        launchHome()
        _ = try openFixture("film.long_direct")
        app.button(TestID.Detail.download).tapNow(20)
        let original = any(TestID.Detail.downloadQuality("Original quality"))
        XCTAssertTrue(original.waitForExistence(timeout: 20))
        XCTAssertTrue(original.isEnabled)
        XCTAssertFalse(any(TestID.Transcode.detailDownloadRefused).exists)
        dismissMenu()
    }
}
#endif
