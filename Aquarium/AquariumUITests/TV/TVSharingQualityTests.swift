//  One resolution, held, while what is playing is shared (2026-12-24), on
//  an Apple TV: the Quality tab greys out Auto with why, ticks the rung, and
//  gives Auto back. SharePlay is staged (`SharingSwitch`), and really done in
//  MANUAL.md; the SyncPlay group is real.

#if os(tvOS)
import XCTest

final class TVSharingQualityTests: TVPlayerTestCase {
    private var film: String { (try? Fixtures.require().item("film.long_direct").id) ?? "" }
    private var auto: XCUIElement { app.element(TestID.Player.qualityAuto) }

    private func assertHeld(_ kind: SharingSwitch.Kind, file: StaticString = #filePath, line: UInt = #line) {
        openPanel("quality", file: file, line: line)
        waitUntil("Auto to be greyed out", timeout: 15, file: file, line: line) { [weak self] in self?.auto.isEnabled == false }
        XCTAssertTrue(auto.label.contains(kind.reason) || app.staticTexts[kind.reason].exists,
                      "no reason: \(auto.label)", file: file, line: line)
        let ticked = app.elements(prefix: "player.quality.option.").allElementsBoundByIndex.filter(\.isSelected)
        XCTAssertFalse(ticked.contains { $0.identifier == TestID.Player.qualityAuto }, "Auto is ticked", file: file, line: line)
        XCTAssertFalse(ticked.isEmpty, "no rung is ticked", file: file, line: line)
        attachScreenshot("held: \(kind.rawValue)")
    }

    func testAutoIsGreyedOutDuringSharePlayAndBackAfterwards() throws {
        try Fixtures.require()
        launchPlaying(film, arguments: SharingSwitch.on(.sharePlay))
        waitForServerPlayback(of: film)
        assertHeld(.sharePlay)
        SharingSwitch.end()
        waitUntil("Auto to be back", timeout: 20) { [weak self] in self?.auto.isEnabled == true }
        XCTAssertTrue(auto.isSelected)
        closePlayer()
    }

    func testAutoIsGreyedOutInARealSyncPlayGroupAndBackOnLeaving() throws {
        let bot = SyncPlayBot(try api())
        defer { bot.leave() }
        try play(film, from: 60)
        openPanel("together")
        pick(TestID.Player.syncPlayStart)
        let new = app.buttons[TestID.Player.syncPlayNew].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 30), "SyncPlay never asked which group")
        XCTAssertNil(bot.group(), "a group left over from another run")
        Remote.select()
        waitUntil("the group to be playing", timeout: 60) { bot.group()?.state == "Playing" }
        assertHeld(.syncPlay)
        openPanel("together")
        pick(TestID.Player.syncPlayLeave)
        waitUntil("this Apple TV to have left", timeout: 30) { (bot.group()?.people ?? 0) == 0 }
        openPanel("quality")
        waitUntil("Auto to be back", timeout: 20) { [weak self] in self?.auto.isEnabled == true }
        closePlayer()
    }
}
#endif
