//  One resolution, held, while what is playing is shared (2026-12-24), on
//  the Mac: Playback ▸ Quality greys out Auto and says why, and gives it
//  back. The sharing is staged (`SharingSwitch`); real SharePlay and AirPlay
//  are in MANUAL.md. No screenshots: a Mac's are the whole desktop.

#if os(macOS)
import XCTest

final class MacSharingQualityUITests: MacUITestCase {
    func testAutoIsGreyedOutInTheQualityMenuWhileShared() throws {
        let film = try Fixtures.require().item("film.long_direct")
        let api = try JellyfinAPI.signIn()
        launchToHome(arguments: SharingSwitch.on(.sharePlay))
        play(film)
        _ = try api.macWaitForPlayback(of: film.id)
        focusPlayerWindow()

        // The menu is opened afresh for each look: an open one isn't redrawn.
        func look(_ check: (_ auto: XCUIElement, _ said: XCUIElement) -> Bool) -> Bool {
            let quality = menuItem("Playback", id: TestID.Player.menuQuality, title: "Quality")
            quality.hover()
            let auto = quality.menuItems["Auto"].firstMatch
            _ = auto.waitForExistence(timeout: 5)
            let said = quality.menuItems["Auto: \(SharingSwitch.Kind.sharePlay.reason)"].firstMatch
            defer { dismissMenus() }
            return check(auto, said)
        }
        XCTAssertTrue(eventually(20, poll: 2) { look { $0.exists && !$0.isEnabled && $1.exists } },
                      "Auto isn't greyed out with why")
        SharingSwitch.end()
        XCTAssertTrue(eventually(20, poll: 2) { look { $0.exists && $0.isEnabled && !$1.exists } }, "Auto isn't back")
    }
}
#endif
