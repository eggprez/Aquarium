//  The audio sync clip and its code (Player/TV/SyncCodeOverlay.swift), driven
//  the way a viewer reaches it: Settings → Audio sync → a frame rate's row → the
//  flashing-images warning → Play. The QR code in the corner is read back
//  off a screenshot, the way the iPhone's Measure screen reads it off the TV.

#if os(tvOS)
import XCTest
import CoreImage
import UIKit

final class TVSyncCodeUITests: TVPlayerTestCase {
    /// The text in the QR code on screen, if one can be read.
    private func readCode() -> String? {
        guard let cg = app.screenshot().image.cgImage else { return nil }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return detector?.features(in: CIImage(cgImage: cg)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }

    private func startClip(fps: Int, file: StaticString = #filePath, line: UInt = #line) {
        start(row: TestID.TVSettings.audioDelay(fps), file: file, line: line)
    }

    /// Settings → Audio sync → `row` → the flashing-images warning → Play.
    private func start(row: String, arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        launchHome(arguments: arguments, file: file, line: line)
        openTab("settings", title: "Settings", anchor: TestID.Settings.root, file: file, line: line)
        Remote.press(.down)
        XCTAssertTrue(focusInColumn(app.element(TestID.Settings.pageLink("audioSync"))), file: file, line: line)
        Remote.select()
        app.element(TestID.Settings.pageRoot("audioSync")).waitToExist(15, file: file, line: line)
        XCTAssertTrue(focusInColumn(app.element(row)), file: file, line: line)
        Remote.select()
        let play = app.element(TestID.TVSettings.syncTestPlay)
        play.waitToExist(10, file: file, line: line)
        // The warning is a system alert: its buttons don't report focus by
        // identifier, only by label.
        for move in [nil, XCUIRemote.Button.up, .down, .down] {
            if let move { Remote.press(move) }
            if focusedLabel.localizedCaseInsensitiveContains("play") || play.hasFocus { break }
        }
        XCTAssertTrue(focusedLabel.localizedCaseInsensitiveContains("play") || play.hasFocus,
                      "Play not focused in the warning (on \(focused?.summary ?? "nothing"))", file: file, line: line)
        Remote.select()
        app.element(TestID.Player.root).waitToExist(30, file: file, line: line)
        app.element(TestID.Player.syncCodeImage).waitToExist(30, file: file, line: line)
    }

    func testTheClipCarriesAReadableCodeForItsRate() {
        startClip(fps: 24)
        var code: String?
        waitUntil("a readable code", timeout: 20) { [weak self] in
            code = self?.readCode()
            return code != nil
        }
        attachScreenshot("24 fps clip")
        XCTAssertNotNil(code)
        XCTAssertTrue(code?.hasPrefix("AQSYNC:1:24:") == true, "code reads \(code ?? "nothing")")
    }

    func testEachPresetRateHasItsOwnClip() {
        startClip(fps: 60)
        var code: String?
        waitUntil("a readable code", timeout: 20) { [weak self] in
            code = self?.readCode()
            return code != nil
        }
        XCTAssertTrue(code?.hasPrefix("AQSYNC:1:60:") == true, "code reads \(code ?? "nothing")")
    }

    func testSwipeDownOpensSyncAndAStepRedrawsTheCode() {
        // bffc9e7: the panel opens straight on Sync over the clip. The code is
        // redrawn as the delay moves, so the phone reads what is in force.
        startClip(fps: 24)
        var before: String?
        waitUntil("a readable code", timeout: 20) { [weak self] in
            before = self?.readCode()
            return before != nil
        }
        TVHook.remote("swipeDown")
        app.element(TestID.Player.panel).waitToExist(10)
        let syncTab = app.element(TestID.Player.panelTab("sync"))
        syncTab.waitToExist(10)
        waitUntil("the Sync tab focused", timeout: 10) { syncTab.hasFocusInside }
        let value = app.element(TestID.Player.syncValue)
        value.waitToExist(10)
        pick(TestID.Player.syncStep(50))
        waitUntil("the reading to move", timeout: 10) { value.label != "In step" && !value.label.isEmpty }
        // Away with the panel so the corner is clear, then read again.
        Remote.menu()
        Remote.menu()
        var after: String?
        waitUntil("the code to change", timeout: 20) { [weak self] in
            after = self?.readCode()
            return after != nil && after != before
        }
        XCTAssertNotEqual(after, before)
        let delay = after.flatMap { Int($0.split(separator: ":").last ?? "") }
        XCTAssertNotNil(delay)
        XCTAssertEqual(abs(delay ?? 0), 50, "one +50 step from in step, in the stored sign: \(after ?? "")")
        // In step again for the next run.
        TVHook.remote("swipeDown")
        if app.element(TestID.Player.panel).waitForExistence(timeout: 10) { pick(TestID.Player.syncReset) }
    }

    /// Measure every rate: each rate's clip in turn, its code saying which
    /// step of the run it is, then back to Settings. Eight seconds a rate
    /// here (ten in use) through the debug segment argument: long enough to
    /// read the code and the label under it within one rate.
    func testMeasureEveryRatePlaysEachRateInTurnThenCloses() {
        start(row: TestID.TVSettings.syncRun, arguments: ["-\(TestLaunch.syncRunSegment)", "8"])
        var code: String?
        waitUntil("the first rate's code", timeout: 20) { [weak self] in
            code = self?.readCode()
            return code?.hasPrefix("AQSYNC:2:60:") == true
        }
        XCTAssertTrue(code?.hasSuffix(":1:5") == true, "step 1 of 5: \(code ?? "nothing")")
        let step = app.element(TestID.Player.syncCodeStep)
        step.waitToExist(10)
        XCTAssertEqual(step.label, "Rate 1 of 5")
        waitUntil("the second rate's code", timeout: 30) { [weak self] in
            code = self?.readCode()
            return code?.hasPrefix("AQSYNC:2:24:") == true
        }
        XCTAssertTrue(code?.hasSuffix(":2:5") == true, "step 2 of 5: \(code ?? "nothing")")
        // Three rates to go, about eight seconds each, then the player closes.
        XCTAssertTrue(app.element(TestID.Player.root).waitToVanish(90), "the player closed after the last rate")
        app.element(TestID.Settings.pageRoot("audioSync")).waitToExist(10)
    }

    func testMenuEndsAMeasureEveryRateRun() {
        start(row: TestID.TVSettings.syncRun, arguments: ["-\(TestLaunch.syncRunSegment)", "4"])
        waitUntil("the first rate's code", timeout: 20) { [weak self] in
            self?.readCode()?.hasPrefix("AQSYNC:2:60:") == true
        }
        Remote.menu()
        if app.element(TestID.Player.root).exists { Remote.menu() }
        XCTAssertTrue(app.element(TestID.Player.root).waitToVanish(15), "the clip didn't close")
        // Past when the next rate would have started: it doesn't.
        let gone = expectation(for: NSPredicate(format: "exists == true"), evaluatedWith: app.element(TestID.Player.root))
        gone.isInverted = true
        wait(for: [gone], timeout: 8)
    }

    func testMenuLeavesTheClipBackToSettings() {
        startClip(fps: 25)
        Remote.menu()
        if app.element(TestID.Player.root).exists { Remote.menu() }
        XCTAssertTrue(app.element(TestID.Player.root).waitToVanish(15), "the clip didn't close")
        app.element(TestID.Settings.pageRoot("audioSync")).waitToExist(10)
        assertFocusPresent("Settings → Audio sync after the clip")
    }
}
#endif
