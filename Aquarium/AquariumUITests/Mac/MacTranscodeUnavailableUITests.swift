//  "Transcode Not Available" on the Mac: Settings' download quality and the
//  Auto switches, greyed out while the server won't convert for the account
//  and back, in the open window, once it will. `TranscodeSwitch` (Shared)
//  takes transcoding away and gives it back. No screenshots: a Mac's are the
//  whole desktop.

#if os(macOS)
import XCTest

final class MacTranscodeUnavailableUITests: MacUITestCase {
    private func assertSaid(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.element(id)
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(what): no “\(TranscodeSwitch.words)”", file: file, line: line)
        let said = element.label.isEmpty ? (element.value as? String ?? "") : element.label
        XCTAssertEqual(said, TranscodeSwitch.words, what, file: file, line: line)
    }

    func testSettingsAreGreyedOutAndComeBackInTheOpenWindow() {
        launchToHome(arguments: TranscodeSwitch.off)
        raiseSettings()
        settingsWindow.toolbars.buttons["Storage"].tapWhenReady()
        assertSaid(TestID.Transcode.settingsDownloads, "under Download quality")
        let quality = app.element(TestID.Settings.downloadsQuality)
        XCTAssertTrue(quality.waitForExistence(timeout: 10))
        XCTAssertTrue(((quality.value as? String) ?? quality.label).contains("Original"),
                      "Download quality says what is used: \(quality.value ?? "")")

        // Transcoding arrives with the pane open.
        TranscodeSwitch.arrive()
        XCTAssertTrue(eventually(30) { !self.app.element(TestID.Transcode.settingsDownloads).exists },
                      "Storage still says \(TranscodeSwitch.words) after transcoding arrived")

        TranscodeSwitch.leave()
        assertSaid(TestID.Transcode.settingsDownloads, "taken away again")
        settingsWindow.toolbars.buttons["Video"].tapWhenReady()
        assertSaid(TestID.Transcode.settingsAuto, "under Auto quality")
        TranscodeSwitch.arrive()
        XCTAssertTrue(eventually(30) { !self.app.element(TestID.Transcode.settingsAuto).exists },
                      "Video still says \(TranscodeSwitch.words) after transcoding arrived")
    }
}
#endif
