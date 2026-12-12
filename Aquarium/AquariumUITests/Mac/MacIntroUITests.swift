//  The first-run intro on the Mac (Views/IntroView.swift), a sheet over the
//  main window: the advanced path walked to the end.

#if os(macOS)
import XCTest

final class MacIntroUITests: MacUITestCase {
    private func onStep(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15),
                      "the intro isn't on its \(step) screen", file: file, line: line)
    }

    func testTheAdvancedPathToTheEnd() {
        launch(arguments: ["-\(TestLaunch.intro)", "YES"])
        app.element(TestID.Intro.root).waitToExist(90)
        onStep("mode")
        app.button(TestID.Intro.advanced).tapNow(15)
        attachScreenshot("mac intro mode")
        for step in ["quality", "downloads", "languages", "appearance", "liveTV", "seerr", "audioSync"] {
            app.button(TestID.Intro.next).tapNow(15)
            onStep(step)
        }
        attachScreenshot("mac intro audio sync")
        app.button(TestID.Intro.next).tapNow(15)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20))
    }

    func testSkippingClosesIt() {
        launch(arguments: ["-\(TestLaunch.intro)", "YES"])
        app.element(TestID.Intro.root).waitToExist(90)
        app.button(TestID.Intro.skip).tapNow(15)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20))
    }
}
#endif
