//  Settings › Audio › Measure Apple TV sync, driven without a camera: the
//  debug launch argument `-AquariumSyncMeasureScript` (TestLaunch) plays
//  made-up timings through the screen's own tally, as the camera would find
//  them. What the camera and a television do is MANUAL.md's; the sums are
//  `PlaySyncMeasureTests`'.

#if os(iOS)
import XCTest

final class PhoneSyncMeasureTests: PhoneSettingsDriverCase {
    private func openMeasure(script: String, file: StaticString = #filePath, line: UInt = #line) {
        launch(arguments: ["-\(TestLaunch.syncMeasureScript)", script])
        openSettings(page: "audio", file: file, line: line)
        let link = any(TestID.Settings.audioMeasureSync)
        bring(link)
        link.tapNow(15, file: file, line: line)
        app.element(TestID.Player.syncMeasure).waitToExist(15, file: file, line: line)
    }

    private func measure(file: StaticString = #filePath, line: UInt = #line) {
        let start = any(TestID.Player.syncMeasureStart)
        bring(start)
        start.tapNow(10, file: file, line: line)
    }

    /// What to set first is on the page before anything is measured.
    func testThePageSaysWhatToSetBeforeMeasuring() throws {
        openMeasure(script: "single")
        let before = any(TestID.Player.syncMeasureBefore)
        bring(before)
        XCTAssertTrue(before.waitForExistence(timeout: 10))
        XCTAssertTrue(before.label.contains("Match Frame Rate"), before.label)
        XCTAssertTrue(before.label.contains("motion clarity"), before.label)
        measure()
        XCTAssertTrue(any(TestID.Player.syncMeasureResultValue).waitForExistence(timeout: 20))
        XCTAssertFalse(before.exists, "out of the way of the result")
    }

    /// One rate's clip: the single big number, as before.
    func testOneRateGetsTheNumberToSet() throws {
        openMeasure(script: "single")
        measure()
        let value = any(TestID.Player.syncMeasureResultValue)
        XCTAssertTrue(value.waitForExistence(timeout: 20))
        XCTAssertEqual(value.label, "+65 ms")
        XCTAssertEqual(any(TestID.Player.syncMeasureResultRate).label, "Set 24 fps to")
        XCTAssertFalse(any("player.syncMeasure.run.24").exists, "no list of rates: Measure every rate is gone")
        XCTAssertFalse(any("player.syncMeasure.distance").exists, "no distance to set: the phone is held where you sit")
    }

    /// Beats timed but no code read: the rate and the Sync tab's reading
    /// typed in give the answer.
    func testACodeTypedInFinishesATimingWithoutOne() throws {
        openMeasure(script: "nocode")
        measure()
        XCTAssertTrue(any(TestID.Player.syncMeasureNoCode).waitForExistence(timeout: 20))
        let use = any(TestID.Player.syncMeasureManualUse)
        bring(use)
        use.tapNow(10)
        let value = any(TestID.Player.syncMeasureResultValue)
        XCTAssertTrue(value.waitForExistence(timeout: 10))
        XCTAssertEqual(value.label, "+65 ms", "24 fps and in step, the fields' defaults")
        XCTAssertTrue(value.isOnScreen(in: app.windows.firstMatch.frame), "the page goes to the answer")
    }
}
#endif
