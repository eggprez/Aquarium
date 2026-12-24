#if os(iOS)
import XCTest

/// Download to Apple Watch in a song's menu. The simulator has no watch, so
/// one is stood in for (`TestLaunch.watchPaired`): the choice is drawn as it
/// is on a phone with a watch that has the app, and nothing is sent. An
/// account the server won't let download (`TestLaunch.noDownloads`) sees it
/// where it was, greyed out under "Download Not Available", like Download.
final class PhoneWatchMenuTests: PhoneMusicTestCase {
    private static let paired = ["-\(TestLaunch.watchPaired)", "YES"]
    private static let refused = ["-\(TestLaunch.noDownloads)", "YES"]
    private static let words = "Download Not Available"

    private func dismissMenu() {
        for _ in 0..<2 {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            if !any(TestID.Music.menuDownloadToWatch).exists, !any(TestID.Transcode.musicMenuWatchRefused).exists { break }
        }
    }

    private func openASongsMenu() throws {
        let album = try openAlbum("FX Long Tracks")
        let song = try XCTUnwrap(tracks(album).first)
        any(TestID.Music.songMore(song)).tapNow(10)
    }

    func testDownloadToAppleWatchIsGreyedOutForAnAccountThatMayNotDownload() throws {
        try standardOnly()
        launchHome(arguments: Self.refused + Self.paired)
        try openASongsMenu()
        let said = any(TestID.Transcode.musicMenuWatchRefused)
        XCTAssertTrue(said.waitForExistence(timeout: 10), "no greyed-out Download to Apple Watch")
        XCTAssertTrue(said.label.contains("Download to Apple Watch"), said.label)
        XCTAssertTrue(said.label.contains(Self.words), said.label)
        XCTAssertFalse(said.isEnabled, "it can be picked")
        XCTAssertFalse(any(TestID.Music.menuDownloadToWatch).exists, "the working choice is offered beside it")
        XCTAssertTrue(any(TestID.Transcode.musicMenuDownloadRefused).exists, "Download itself isn't refused")
        attachScreenshot("download to watch not available")
        dismissMenu()
    }

    func testDownloadToAppleWatchIsOfferedToAnAccountThatMayDownload() throws {
        try standardOnly()
        launchHome(arguments: Self.paired)
        try openASongsMenu()
        let offered = any(TestID.Music.menuDownloadToWatch)
        XCTAssertTrue(offered.waitForExistence(timeout: 10), "no Download to Apple Watch")
        XCTAssertTrue(offered.isEnabled)
        XCTAssertFalse(any(TestID.Transcode.musicMenuWatchRefused).exists)
        dismissMenu()
    }

    /// With no watch (the simulator as it is), neither is drawn.
    func testWithNoWatchTheChoiceIsNotThere() throws {
        try standardOnly()
        launchHome()
        try openASongsMenu()
        XCTAssertTrue(any(TestID.Music.menuDownload).waitForExistence(timeout: 10))
        XCTAssertFalse(any(TestID.Music.menuDownloadToWatch).exists)
        XCTAssertFalse(any(TestID.Transcode.musicMenuWatchRefused).exists)
        dismissMenu()
    }
}

/// Settings › Apple Watch › Kept on the watch, for the same two accounts:
/// what is kept there is downloaded, so it can't be switched on by one that
/// may not download.
final class PhoneWatchKeptTests: PhoneSettingsDriverCase {
    private func openKept(_ arguments: [String]) {
        launchHome(arguments: arguments + ["-\(TestLaunch.watchPaired)", "YES"])
        openSettings(page: "watch")
        let kept = any(TestID.WatchSettings.kept)
        bring(kept)
        kept.tapNow(10)
        XCTAssertTrue(app.element(TestID.WatchSettings.keepsBooks).waitForExistence(timeout: 10), "Kept on the Watch did not open")
    }

    func testNothingCanBeSwitchedOnForAnAccountThatMayNotDownload() throws {
        try standardOnly()
        openKept(["-\(TestLaunch.noDownloads)", "YES"])
        let said = any(TestID.WatchSettings.keptRefused)
        XCTAssertTrue(said.waitForExistence(timeout: 10), "nothing says why")
        XCTAssertTrue(said.label.contains("Download Not Available"), said.label)
        XCTAssertFalse(app.switches[TestID.WatchSettings.keepsBooks].firstMatch.isEnabled, "books can be switched on")
        attachScreenshot("kept on the watch, download not available")
    }

    func testBooksCanBeSwitchedOnOtherwise() throws {
        try standardOnly()
        openKept([])
        XCTAssertTrue(app.switches[TestID.WatchSettings.keepsBooks].firstMatch.isEnabled)
        XCTAssertFalse(any(TestID.WatchSettings.keptRefused).exists)
    }
}
#endif
