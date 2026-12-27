//  Settings › Audio › Equalizer on the phone: a profile pasted in the format
//  squig.link exports is read, drawn and kept across a relaunch with the
//  switch; a profile made by hand can be given filters, warns when it boosts
//  and offers the preamp that fits, and can be deleted.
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

    func testAProfileMadeByHandWarnsWhenItBoostsAndCanBeDeleted() throws {
        try standardOnly()
        launchHome()
        openSettings(page: "audio")
        openEqualizer()
        tapRow(Settings.equalizerNew)
        let first = any(Settings.equalizerFilter(0))
        bring(first)
        first.waitToExist(10)
        XCTAssertTrue(said(first).contains("Peak · 1 kHz · 0.0 dB · Q 1.00"), said(first))
        XCTAssertFalse(any(Settings.equalizerClipWarning).exists, "flat: nothing to warn about")

        // The new filter is open: turn its gain all the way up.
        let gain = app.sliders[Settings.equalizerFilterGain(0)]
        bring(gain)
        gain.waitToExist(10)
        gain.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(eventually(timeout: 8) { self.said(self.any(Settings.equalizerFilter(0))).contains("+") },
                      "the row shows the boost: \(said(any(Settings.equalizerFilter(0))))")
        let warning = any(Settings.equalizerClipWarning)
        app.reveal(warning)
        warning.waitToExist(8)
        attachScreenshot("equalizer, boost warning")
        tapRow(Settings.equalizerFitPreamp)
        XCTAssertTrue(eventually(timeout: 8) { !self.any(Settings.equalizerClipWarning).exists },
                      "with the preamp it offered there is no boost left")

        tapRow(Settings.equalizerAddFilter)
        XCTAssertTrue(bring(any(Settings.equalizerFilter(1))).waitForExistence(timeout: 8), "a second filter")
        tapRow(Settings.equalizerFilterRemove(1))
        XCTAssertTrue(eventually(timeout: 8) { !self.any(Settings.equalizerFilter(1)).exists }, "and it is gone again")

        tapRow(Settings.equalizerDelete)
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Delete Profile")).allElementsBoundByIndex.last
        let sheetButton = app.sheets.buttons["Delete Profile"].firstMatch
        let popoverButton = app.popovers.buttons["Delete Profile"].firstMatch
        if sheetButton.waitForExistence(timeout: 3) { sheetButton.tap() }
        else if popoverButton.waitForExistence(timeout: 3) { popoverButton.tap() }
        else { confirm?.tap() }
        XCTAssertTrue(any(Settings.equalizerEmpty).waitForExistence(timeout: 8), "no profiles left")
    }
}
#endif
