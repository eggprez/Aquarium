//  Music and Audiobooks while they load on an iPad: the search field stays
//  inside the window (see iPhone/PhoneLoadingWidthTests.swift). The narrow
//  windows are measured in SkeletonWidthTests.
//
//  Through the switch proxy, which `Tools/run-tests.sh ipad` starts.

#if os(iOS)
import XCTest

final class PadLoadingWidthTests: PadUITestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try requireSwitchProxy()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        SwitchProxy.reset()
        try super.tearDownWithError()
    }

    private func assertFitsWhileLoading(_ section: String, loading: String, field id: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        launch(environment: [TestLaunch.serverEnv: SwitchProxy.server])
        app.element(TestID.Home.root).waitToExist(90, file: file, line: line)
        revealSidebar()
        SwitchProxy.holdAnswers()
        showSection(section, file: file, line: line)
        let blank = app.element(loading)
        blank.waitToExist(10, file: file, line: line)
        let field = app.textFields[id]
        field.waitToExist(5, file: file, line: line)
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(field.frame.minX, window.minX, "\(field.frame) in \(window)", file: file, line: line)
        XCTAssertLessThanOrEqual(field.frame.maxX, window.maxX, "\(field.frame) in \(window)", file: file, line: line)
        attachScreenshot("\(section) loading")
        XCTAssertTrue(blank.exists, "the page had loaded before it was looked at", file: file, line: line)
    }

    func testMusicFitsTheWindowWhileItLoads() {
        assertFitsWhileLoading("music", loading: TestID.Music.loading, field: TestID.Music.searchField)
    }

    func testAudiobooksFitTheWindowWhileTheyLoad() {
        assertFitsWhileLoading("books", loading: TestID.Books.loading, field: TestID.Books.searchField)
    }
}
#endif
