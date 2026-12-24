//  One resolution, held, while what is playing is shared (2026-12-24): Auto
//  is greyed out with why, the pill says the resolution, and Auto is back
//  when the sharing ends. The sharing is staged (`SharingSwitch`); a real
//  SyncPlay group is on the iPad (PadSharingQualityTests), and real
//  SharePlay and AirPlay are in MANUAL.md.

#if os(iOS)
import XCTest

final class PhoneSharingQualityTests: PhonePlayerTestCase {
    func testAutoIsGreyedOutWhileSharedAndBackAfterwards() throws {
        try standardOnly()
        launchHome(arguments: SharingSwitch.on(.sharePlay))
        _ = try openFixture("film.long_direct")
        playFromDetail()
        waitUntilPlaying()
        let pill = app.button(TestID.Player.pill("quality"))
        XCTAssertTrue(eventually(timeout: 20) { pill.exists && pill.label.contains("Mbps") && !pill.label.contains("Auto") },
                      "the pill should say the resolution: \(pill.exists ? pill.label : "none")")
        openPill("quality")
        let auto = app.button(TestID.Player.qualityAuto)
        XCTAssertTrue(auto.exists)
        XCTAssertFalse(auto.isEnabled, "Auto can't be picked")
        XCTAssertTrue(app.staticTexts[SharingSwitch.Kind.sharePlay.reason].exists || auto.label.contains(SharingSwitch.Kind.sharePlay.reason),
                      "no reason: \(auto.label)")
        let ticked = app.elements(prefix: "player.quality.option.").allElementsBoundByIndex.filter(\.isSelected)
        XCTAssertEqual(ticked.count, 1, "one rung is ticked")
        XCTAssertNotEqual(ticked.first?.identifier, TestID.Player.qualityAuto)
        attachScreenshot("held for SharePlay")

        SharingSwitch.begin(.airPlay)
        XCTAssertTrue(eventually(timeout: 10) {
            self.app.staticTexts[SharingSwitch.Kind.airPlay.reason].exists || auto.label.contains(SharingSwitch.Kind.airPlay.reason)
        }, "AirPlay isn't named: \(auto.label)")

        SharingSwitch.end()
        XCTAssertTrue(eventually(timeout: 20) { auto.isEnabled && auto.isSelected }, "Auto isn't back: \(auto.label)")
        attachScreenshot("Auto again")
    }
}
#endif
