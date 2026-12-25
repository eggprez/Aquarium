//  Downloading a title that has several versions on the server, on the Mac:
//  the versions come first in the Download menu, each with its own
//  qualities. Nothing is downloaded. No screenshots: a Mac's are the whole
//  desktop.

#if os(macOS)
import XCTest

final class MacDownloadVersionUITests: MacUITestCase {
    private static let versions = ["2160p HEVC", "1080p H264", "480p MPEG2"]

    func testTheDownloadMenuOffersTheVersionsFirst() throws {
        let film = try Fixtures.require().item("film.versions")
        launchToHome()
        openTitle(named: film.name, id: film.id)
        app.element(TestID.Detail.download).waitToExist(20)
        clickCentre(app.element(TestID.Detail.download))
        for name in Self.versions {
            XCTAssertTrue(menuChoice(startingWith: name).exists, "\(name) is not offered")
        }
        menuChoice(startingWith: Self.versions[1]).hover()
        XCTAssertTrue(menuChoice(startingWith: "Original").exists, "no qualities for the version")
        dismissMenus()
        dismissMenus()
    }

    func testAnAccountThatMayNotDownloadIsNotAsked() throws {
        let film = try Fixtures.require().item("film.versions")
        launchToHome(arguments: ["-\(TestLaunch.noDownloads)", "YES"])
        openTitle(named: film.name, id: film.id)
        app.element(TestID.Detail.download).waitToExist(20)
        clickCentre(app.element(TestID.Detail.download))
        XCTAssertTrue(menuChoice(startingWith: "Download Not Available").exists)
        XCTAssertFalse(menuChoice(startingWith: Self.versions[1], timeout: 1).exists)
        dismissMenus()
    }
}
#endif
