//  "Transcode Not Available" on an Apple TV: Settings' streaming quality,
//  its list of choices, and the player's Quality tab, greyed out while the
//  server won't convert for the account and back, on the screen that is
//  open, once it will. `TranscodeSwitch` (Shared) takes transcoding away and
//  gives it back.

#if os(tvOS)
import XCTest

final class TVTranscodeUnavailableTests: TVSettingsPagesCase {
    private var film: String { (try? Fixtures.require().item("film.long_direct").id) ?? "" }

    private func assertSaid(_ id: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.element(id)
        XCTAssertTrue(element.waitForExistence(timeout: 20), "\(what): no “\(TranscodeSwitch.words)”", file: file, line: line)
        XCTAssertEqual(element.label, TranscodeSwitch.words, what, file: file, line: line)
    }

    func testStreamingQualityAndItsListAreGreyedOutAndComeBack() {
        launchHome(arguments: TranscodeSwitch.off)
        enterSettings()
        openPage("video")
        assertSaid(TestID.Transcode.settingsStreaming, "under Streaming quality")
        let row = app.element(TestID.Settings.videoQuality)
        XCTAssertTrue(row.label.contains("Direct Play"), "the row says what plays: \(row.label)")
        TranscodeSwitch.keep("tv-settings-video-unavailable")

        choose(TestID.Settings.videoQuality)
        app.element(TestID.TVSettings.choiceList).waitToExist(10)
        assertSaid(TestID.Transcode.tvChoiceList, "in the list of qualities")
        let auto = app.element(TestID.TVSettings.choiceOption("auto"))
        let rung = app.element(TestID.TVSettings.choiceOption("stream(Optional(5000000))"))
        XCTAssertTrue(auto.exists, "Auto is still listed")
        XCTAssertFalse(auto.isEnabled, "Auto can't be picked")
        XCTAssertTrue(rung.exists, "the rungs are still listed")
        XCTAssertFalse(rung.isEnabled, "a rung can't be picked")
        XCTAssertTrue(app.element(TestID.TVSettings.choiceOption("stream(nil)")).isEnabled, "the original can")
        assertFocusPresent("the list of qualities")
        TranscodeSwitch.keep("tv-settings-quality-list-unavailable")

        // Transcoding arrives with the list open.
        TranscodeSwitch.arrive()
        waitUntil("the list to stop saying \(TranscodeSwitch.words)", timeout: 30) { [weak self] in
            !(self?.app.element(TestID.Transcode.tvChoiceList).exists ?? true)
        }
        waitUntil("Auto and the rungs to be offered", timeout: 10) { auto.isEnabled && rung.isEnabled }
        TranscodeSwitch.keep("tv-settings-quality-list-available")
        back(to: TestID.Settings.pageRoot("video"))
        waitUntil("the row to read Auto again", timeout: 10) { row.label.contains("Auto") }
        XCTAssertFalse(app.element(TestID.Transcode.settingsStreaming).exists)
        TranscodeSwitch.keep("tv-settings-video-available")
    }

    func testThePlayersQualityTabIsGreyedOutAndComesBackWhileOpen() throws {
        try Fixtures.require()
        launchPlaying(film, arguments: TranscodeSwitch.off)
        openPanel("quality")
        assertSaid(TestID.Transcode.playerQuality, "on the Quality tab")
        let auto = app.element(TestID.Player.qualityAuto)
        let rung = app.element(TestID.Player.qualityOption("5000000"))
        XCTAssertTrue(auto.exists)
        XCTAssertFalse(auto.isEnabled, "Auto can't be picked")
        XCTAssertFalse(rung.isEnabled, "a rung can't be picked")
        TranscodeSwitch.keep("tv-player-quality-unavailable")

        TranscodeSwitch.arrive()
        waitUntil("the tab to stop saying \(TranscodeSwitch.words)", timeout: 30) { [weak self] in
            !(self?.app.element(TestID.Transcode.playerQuality).exists ?? true)
        }
        waitUntil("Auto and the rungs to be offered", timeout: 10) { auto.isEnabled && rung.isEnabled }
        TranscodeSwitch.keep("tv-player-quality-available")
        closePlayer()
    }
}
#endif
