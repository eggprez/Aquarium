//  Music and Audiobooks while they load, on every phone: the page and its
//  search field are as wide as the screen from the first frame. The blank
//  covers were wider than a phone and took the page with them, so it was
//  drawn too wide and snapped back when the shelves came (2026-12-24).
//
//  The answers are held back by the switch proxy (Shared/SwitchProxy.swift),
//  which `Tools/run-tests.sh iphone` starts; without it these skip.

#if os(iOS)
import XCTest

final class PhoneLoadingWidthTests: PhoneMusicTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try requireSwitchProxy()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        SwitchProxy.reset()
        try super.tearDownWithError()
    }

    private func assertFitsWhileLoading(_ name: String, loading: String, field: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        launch(environment: [TestLaunch.serverEnv: SwitchProxy.server])
        app.element(TestID.Home.root).waitToExist(90, file: file, line: line)
        SwitchProxy.holdAnswers()
        tab(name, file: file, line: line)
        let blank = app.element(loading)
        blank.waitToExist(10, file: file, line: line)
        assertOnScreen(app.textFields[field], "\(name)'s search field while it loads", file: file, line: line)
        attachScreenshot("\(name) loading (\(device.rawValue))")
        XCTAssertTrue(blank.exists, "the page had loaded before it was looked at", file: file, line: line)
    }

    func testMusicFitsTheScreenWhileItLoads() {
        assertFitsWhileLoading("Music", loading: TestID.Music.loading, field: TestID.Music.searchField)
    }

    func testAudiobooksFitTheScreenWhileTheyLoad() {
        assertFitsWhileLoading("Audiobooks", loading: TestID.Books.loading, field: TestID.Books.searchField)
    }
}
#endif
