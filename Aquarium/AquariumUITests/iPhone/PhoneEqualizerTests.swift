//  Settings › Audio › Equalizer on the phone: switching it on gives ten bands
//  to drag, with presets, a way back to flat and a level that fits itself; a
//  correction pasted as text is read, drawn and kept across a relaunch with
//  the switch; with the level in the person's hands a boost warns and offers
//  the preamp that fits; a profile can be deleted.
//
//  What the equalizer does to the sound is the unit tests' (EqualizerTests):
//  a UI test cannot hear.

#if os(iOS)
import XCTest

final class PhoneEqualizerTests: PhoneSettingsDriverCase {
    private typealias Settings = TestID.Settings

    private let exported = """
    Preamp: -6.2 dB
    Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
    Filter 2: ON PK Fc 210 Hz Gain -2.4 dB Q 0.55
    Filter 3: ON PK Fc 3200 Hz Gain 4.0 dB Q 2.10
    Filter 4: OFF PK Fc 6000 Hz Gain -3.0 dB Q 4.00
    Filter 5: ON HSC Fc 10000 Hz Gain -1.5 dB Q 0.70
    """

    private func openEqualizer(file: StaticString = #filePath, line: UInt = #line) {
        let row = any(Settings.equalizer)
        bring(row)
        row.tapNow(15, file: file, line: line)
        app.element(Settings.pageRoot("equalizer")).waitToExist(15, file: file, line: line)
    }

    private func tapRow(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = any(id)
        bring(row)
        settle(row)
        row.tapNow(10, file: file, line: line)
    }

    /// iOS asks before an app reads what another put on the pasteboard.
    private func allowPaste() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
    }

    func testAPastedProfileIsReadDrawnAndKept() throws {
        try standardOnly()
        launchHome()
        openSettings(page: "audio")
        XCTAssertTrue(said(bring(any(Settings.equalizer))).contains("Off"), "the row says the equalizer is off: \(said(any(Settings.equalizer)))")
        openEqualizer()
        assertSwitch(Settings.equalizerOn, false, "off until asked for")
        assertSwitch(Settings.equalizerMusicOnly, true, "music only until asked otherwise")
        XCTAssertTrue(any(Settings.equalizerEmpty).exists)
        XCTAssertFalse(any(Settings.equalizerCurve).exists, "nothing to draw with no profile")

        UIPasteboard.general.string = exported
        tapRow(Settings.equalizerPaste)
        allowPaste()
        let curve = any(Settings.equalizerCurve)
        curve.waitToExist(10)
        attachScreenshot("equalizer, curve")
        XCTAssertTrue(said(curve).contains("4 filters"), "the one switched off in the file is not counted: \(said(curve))")
        XCTAssertTrue(said(curve).contains("−6.2 dB"), said(curve))
        XCTAssertFalse(any(Settings.equalizerEmpty).exists)
        XCTAssertFalse(any(Settings.equalizerClipWarning).exists, "the file's preamp covers its boosts")
        let first = bring(any(Settings.equalizerFilter(0)))
        XCTAssertTrue(said(first).contains("Low shelf · 105 Hz · +5.5 dB · Q 0.70"), said(first))
        XCTAssertTrue(bring(any(Settings.equalizerFilter(4))).exists, "all five filters are listed")
        attachScreenshot("equalizer, pasted profile")

        setSwitch(Settings.equalizerOn, true)
        relaunchKeepingState()
        openSettings(page: "audio")
        XCTAssertTrue(eventually(timeout: 10) { self.said(self.any(Settings.equalizer)).contains("Pasted Profile") },
                      "the Audio page names the profile in use: \(said(any(Settings.equalizer)))")
        openEqualizer()
        assertSwitch(Settings.equalizerOn, true, "kept across a relaunch")
        XCTAssertTrue(said(any(Settings.equalizerCurve)).contains("4 filters"))
    }

    func testWhatIsNotAProfileIsRefused() throws {
        try standardOnly()
        launchHome()
        openSettings(page: "audio")
        openEqualizer()
        UIPasteboard.general.string = "GraphicEQ: 20 -1.2; 21 -1.3; 22 -1.3"
        tapRow(Settings.equalizerPaste)
        allowPaste()
        let alert = app.alerts.firstMatch
        alert.waitToExist(8)
        XCTAssertTrue(alert.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("graphic equalizer") },
                      "says why: \(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        alert.buttons["OK"].tap()
        XCTAssertTrue(any(Settings.equalizerEmpty).waitForExistence(timeout: 5), "nothing was added")
    }

    /// A band's knob, at rest in the middle, dragged towards the top or bottom.
    private func drag(_ id: String, up: Bool) {
        let band = any(id)
        bring(band)
        settle(band)
        band.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: band.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.2 : 0.8)))
    }

    func testSwitchingOnGivesBandsToDragWithPresetsAndALevelThatFits() throws {
        try standardOnly()
        launchHome()
        openSettings(page: "audio")
        openEqualizer()
        XCTAssertFalse(any(Settings.equalizerBand(0)).exists, "nothing to move while it is off and empty")
        XCTAssertFalse(app.links.firstMatch.exists, "the page links to no website")

        setSwitch(Settings.equalizerOn, true)
        let curve = any(Settings.equalizerCurve)
        curve.waitToExist(10)
        XCTAssertTrue(said(curve).contains("10 filters"), said(curve))
        XCTAssertTrue(any(Settings.equalizerBand(0)).exists, "the first band")
        XCTAssertTrue(any(Settings.equalizerBand(9)).exists, "and the tenth")
        XCTAssertFalse(any(Settings.equalizerEmpty).exists)
        XCTAssertTrue(said(any(Settings.equalizerBand(5))).contains("0.0 dB"), said(any(Settings.equalizerBand(5))))
        attachScreenshot("equalizer, just switched on")

        // Dragging a band moves it, and the level makes room by itself.
        drag(Settings.equalizerBand(5), up: true)
        XCTAssertTrue(eventually(timeout: 8) { self.said(self.any(Settings.equalizerBand(5))).contains("+") },
                      "the band went up: \(said(any(Settings.equalizerBand(5))))")
        XCTAssertTrue(said(curve).contains("preamp −"), "the level made room: \(said(curve))")
        XCTAssertFalse(any(Settings.equalizerClipWarning).exists, "nothing to warn about while the level fits itself")
        drag(Settings.equalizerBand(2), up: false)
        XCTAssertTrue(eventually(timeout: 8) { self.said(self.any(Settings.equalizerBand(2))).contains("−") },
                      "and another went down: \(said(any(Settings.equalizerBand(2))))")
        attachScreenshot("equalizer, bands moved")

        // A swipe that starts on a band away from its knob scrolls the page and moves nothing.
        let untouched = any(Settings.equalizerBand(8))
        bring(untouched)
        untouched.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
            .press(forDuration: 0.05, thenDragTo: untouched.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
        XCTAssertTrue(said(bring(any(Settings.equalizerBand(8)))).contains("0.0 dB"),
                      "scrolling over a band moved it: \(said(any(Settings.equalizerBand(8))))")

        // A preset lays itself over the bands; Reset flattens them.
        tapRow(Settings.equalizerPresets)
        let preset = app.buttons["More Bass"].firstMatch
        preset.waitToExist(8)
        preset.tap()
        XCTAssertTrue(eventually(timeout: 8) { self.said(self.any(Settings.equalizerBand(0))).contains("+6.0 dB") },
                      "More Bass lifts the lowest band: \(said(any(Settings.equalizerBand(0))))")
        XCTAssertTrue(said(any(Settings.equalizerBand(9))).contains("0.0 dB"), "and leaves the treble")
        attachScreenshot("equalizer, More Bass")
        tapRow(Settings.equalizerReset)
        XCTAssertTrue(eventually(timeout: 8) { self.said(self.any(Settings.equalizerBand(0))).contains("0.0 dB") }, "flat again")

        // With the level in the person's hands, a boost warns and offers the preamp that fits.
        setSwitch(Settings.equalizerAutoLevel, false)
        drag(Settings.equalizerBand(4), up: true)
        let warning = any(Settings.equalizerClipWarning)
        app.reveal(warning)
        warning.waitToExist(8)
        tapRow(Settings.equalizerFitPreamp)
        XCTAssertTrue(eventually(timeout: 8) { !self.any(Settings.equalizerClipWarning).exists },
                      "with the preamp it offered there is no boost left")

        // Every band is a filter that can be opened; one can be added and removed.
        XCTAssertTrue(bring(any(Settings.equalizerFilter(9))).exists, "ten filters listed")
        tapRow(Settings.equalizerAddFilter)
        XCTAssertTrue(bring(any(Settings.equalizerFilter(10))).waitForExistence(timeout: 8), "an eleventh filter")
        XCTAssertTrue(bring(any(Settings.equalizerBand(10))).waitForExistence(timeout: 8), "with a slider of its own")
        tapRow(Settings.equalizerFilterRemove(10))
        XCTAssertTrue(eventually(timeout: 8) { !self.any(Settings.equalizerFilter(10)).exists }, "and it is gone again")

        // Deleted while on, fresh flat bands take its place.
        tapRow(Settings.equalizerDelete)
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Delete Profile")).allElementsBoundByIndex.last
        let sheetButton = app.sheets.buttons["Delete Profile"].firstMatch
        let popoverButton = app.popovers.buttons["Delete Profile"].firstMatch
        if sheetButton.waitForExistence(timeout: 3) { sheetButton.tap() }
        else if popoverButton.waitForExistence(timeout: 3) { popoverButton.tap() }
        else { confirm?.tap() }
        // Read from the filter rows, which are in view here: scrolling back up to the bands could catch a knob.
        XCTAssertTrue(eventually(timeout: 8) { self.said(self.any(Settings.equalizerFilter(4))).contains("500 Hz · 0.0 dB") },
                      "fresh bands, flat: \(said(any(Settings.equalizerFilter(4))))")
        XCTAssertTrue(any(Settings.equalizerFilter(9)).exists || bring(any(Settings.equalizerFilter(9))).exists, "all ten")
        XCTAssertFalse(any(Settings.equalizerEmpty).exists)
    }
}
#endif
