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

    /// Measure every rate: one row a rate, in the run's order, each with
    /// the number its Sync tab should read.
    func testEveryRateGetsItsOwnNumber() throws {
        openMeasure(script: "run")
        XCTAssertFalse(any("player.syncMeasure.distance").exists, "no distance to set: the phone is held where you sit")
        measure()
        let expected = [60: "+40 ms", 24: "+85 ms", 50: "+40 ms", 25: "+80 ms", 30: "+45 ms"]
        // The list sits under the camera's picture, so on a small phone its
        // lower rows are off the screen until scrolled to.
        XCTAssertTrue(any(TestID.Player.syncMeasureRunValue(60)).waitForExistence(timeout: 30), "the first rate's row")
        for fps in [60, 24, 50, 25, 30] {
            let element = any(TestID.Player.syncMeasureRunValue(fps))
            let deadline = Date.now.addingTimeInterval(30)
            while !element.exists, Date.now < deadline { bring(element) }
            XCTAssertEqual(element.label, expected[fps], "\(fps) fps")
        }
        let rows = [60, 24, 50, 25, 30].map { any(TestID.Player.syncMeasureRunRow($0)) }
        bring(rows[0])
        XCTAssertLessThan(rows[0].frame.minY, rows[1].frame.minY, "60 fps first, as the TV plays them")
        XCTAssertFalse(any(TestID.Player.syncMeasureResultWarning).exists, "every rate timed: no warning")
    }

    /// One rate's clip: the single big number, as before.
    func testOneRateGetsTheNumberToSet() throws {
        openMeasure(script: "single")
        measure()
        let value = any(TestID.Player.syncMeasureResultValue)
        XCTAssertTrue(value.waitForExistence(timeout: 20))
        XCTAssertEqual(value.label, "+65 ms")
        XCTAssertEqual(any(TestID.Player.syncMeasureResultRate).label, "Set 24 fps to")
        XCTAssertFalse(any(TestID.Player.syncMeasureRunRow(24)).exists, "no run list for one clip")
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
    }
}
#endif
