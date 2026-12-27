//  The equalizer on the Mac: Settings ▸ Audio has its switch, Music only and
//  an Adjust… button. Switching it on brings up the equalizer itself, ten
//  bands to drag; Done puts the sheet away with the Audio tab naming the
//  profile, and Adjust… brings it back. The sound is EqualizerTests'.

#if os(macOS)
import XCTest

final class MacEqualizerUITests: MacUITestCase {
    private typealias Settings = TestID.Settings

    func testSwitchingOnBringsUpTheEqualizerSheet() {
        launchToHome()
        app.typeKey(",", modifierFlags: .command)
        settingsWindow.waitToExist(20)
        settingsWindow.toolbars.buttons["Audio"].tapWhenReady()
        XCTAssertTrue(app.element(Settings.pageRoot("audio")).waitForExistence(timeout: 10))
        XCTAssertTrue(app.element(Settings.equalizerOn).waitForExistence(timeout: 10), "the switch")
        XCTAssertTrue(app.element(Settings.equalizerMusicOnly).exists, "Music only")

        // Switched on, the equalizer comes up with bands to move.
        app.element(Settings.equalizerOn).tapWhenReady()
        XCTAssertTrue(app.element(Settings.pageRoot("equalizer")).waitForExistence(timeout: 10), "the sheet")
        XCTAssertTrue(app.element(Settings.equalizerCurve).waitForExistence(timeout: 10), "the curve")
        XCTAssertTrue(app.element(Settings.equalizerBand(0)).waitForExistence(timeout: 10), "the first band")
        XCTAssertTrue(app.element(Settings.equalizerBand(9)).exists, "and the tenth")
        XCTAssertTrue(app.element(Settings.equalizerPresets).exists, "presets")
        XCTAssertFalse(app.element(Settings.equalizerEmpty).exists)
        attachScreenshot("equalizer sheet")

        app.element(Settings.equalizerDone).tapWhenReady()
        XCTAssertTrue(settingsWindow.staticTexts["My Equalizer"].waitForExistence(timeout: 10), "the Audio tab names the profile")

        app.element(Settings.equalizer).tapWhenReady()
        XCTAssertTrue(app.element(Settings.equalizerBand(0)).waitForExistence(timeout: 10), "Adjust… brings it back")
        app.element(Settings.equalizerDone).tapWhenReady()
    }
}
#endif
