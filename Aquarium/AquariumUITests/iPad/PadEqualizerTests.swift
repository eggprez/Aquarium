//  Settings › Audio › Equalizer on an iPad: the row on the Audio page opens
//  the page, a correction pasted as text becomes the profile in use with its
//  curve and a slider for each filter, and the switch turns on. The phone's tests
//  (PhoneEqualizerTests) cover editing; the sound is EqualizerTests'.

#if os(iOS)
import XCTest

final class PadEqualizerTests: PadUITestCase {
    private typealias Settings = TestID.Settings

    private let exported = """
    Preamp: -4.0 dB
    Filter 1: ON LSC Fc 105 Hz Gain 4.0 dB Q 0.70
    Filter 2: ON PK Fc 2500 Hz Gain -3.0 dB Q 1.50
    """

    func testAPastedProfileBecomesTheOneInUse() throws {
        launchHome()
        let gear = app.button(TestID.Sidebar.settings)
        if !gear.exists || !gear.isHittable { revealSidebar() }
        gear.padTap()
        let link = app.element(Settings.pageLink("audio"))
        for _ in 0..<4 where !link.waitForExistence(timeout: 3) { goBack() }
        link.padTap()
        app.element(Settings.pageRoot("audio")).waitToExist(15)

        let row = app.element(Settings.equalizer)
        XCTAssertTrue(reveal(row), "the Equalizer row is on the Audio page")
        XCTAssertTrue(text(row).contains("Off"), text(row))
        row.padTap()
        app.element(Settings.pageRoot("equalizer")).waitToExist(15)
        XCTAssertTrue(app.element(Settings.equalizerEmpty).exists)

        UIPasteboard.general.string = exported
        let paste = app.element(Settings.equalizerPaste)
        XCTAssertTrue(reveal(paste))
        paste.padTap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }

        let curve = app.element(Settings.equalizerCurve)
        curve.waitToExist(10)
        let spoken = curve.label + " " + (curve.value as? String ?? "")
        XCTAssertTrue(spoken.contains("2 filters"), spoken)
        XCTAssertTrue(spoken.contains("−4.0 dB"), spoken)
        XCTAssertTrue(app.element(Settings.equalizerBand(0)).exists, "a slider for the first filter")
        XCTAssertTrue(app.element(Settings.equalizerBand(1)).exists, "and the second")
        let first = app.element(Settings.equalizerFilter(0))
        XCTAssertTrue(reveal(first))
        XCTAssertTrue(text(first).contains("Low shelf · 105 Hz · +4.0 dB"), text(first))

        // Scrolling the page over the sliders moves none of them.
        XCTAssertTrue(reveal(app.element(Settings.equalizerBand(0))))
        XCTAssertTrue(text(app.element(Settings.equalizerBand(0))).contains("+4.0 dB"), text(app.element(Settings.equalizerBand(0))))

        let toggle = app.switches[Settings.equalizerOn]
        XCTAssertTrue(reveal(toggle))
        if (toggle.value as? String) != "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        XCTAssertTrue(waitUntil(5, "the equalizer on") { (toggle.value as? String) == "1" })
        XCTAssertTrue(reveal(app.element(Settings.equalizerBand(0))))
        XCTAssertTrue(text(app.element(Settings.equalizerBand(0))).contains("+4.0 dB"),
                      "scrolling over the bands moved one: \(text(app.element(Settings.equalizerBand(0))))")
        attachScreenshot("equalizer on an iPad")
    }
}
#endif
