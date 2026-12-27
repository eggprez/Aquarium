//  The equalizer on the Mac: Settings ▸ Audio has its switch, Music only and
//  a Profiles… button; the button opens the profiles sheet, where a profile
//  made by hand gets its curve and a filter, and Done puts the sheet away
//  with the Audio tab naming the profile. The sound is EqualizerTests'.

#if os(macOS)
import XCTest

final class MacEqualizerUITests: MacUITestCase {
    private typealias Settings = TestID.Settings

    func testTheAudioTabOpensTheProfilesSheet() {
        launchToHome()
        app.typeKey(",", modifierFlags: .command)
        settingsWindow.waitToExist(20)
        settingsWindow.toolbars.buttons["Audio"].tapWhenReady()
        XCTAssertTrue(app.element(Settings.pageRoot("audio")).waitForExistence(timeout: 10))
        XCTAssertTrue(app.element(Settings.equalizerOn).waitForExistence(timeout: 10), "the switch")
        XCTAssertTrue(app.element(Settings.equalizerMusicOnly).exists, "Music only")

        app.element(Settings.equalizer).tapWhenReady()
        XCTAssertTrue(app.element(Settings.pageRoot("equalizer")).waitForExistence(timeout: 10), "the sheet")
        XCTAssertTrue(app.element(Settings.equalizerEmpty).exists, "no profiles to begin with")
        XCTAssertTrue(app.element(Settings.equalizerImport).exists)
        XCTAssertTrue(app.element(Settings.equalizerPaste).exists)

        app.element(Settings.equalizerNew).tapWhenReady()
        XCTAssertTrue(app.element(Settings.equalizerCurve).waitForExistence(timeout: 10), "the new profile's curve")
        XCTAssertTrue(app.element(Settings.equalizerFilter(0)).waitForExistence(timeout: 10), "and its first filter")
        attachScreenshot("equalizer sheet")

        app.element(Settings.equalizerDone).tapWhenReady()
        XCTAssertTrue(app.element(Settings.equalizerOn).waitForExistence(timeout: 10), "back on the Audio tab")
        XCTAssertTrue(settingsWindow.staticTexts["New Profile"].waitForExistence(timeout: 10), "which names the profile")
    }
}
#endif
