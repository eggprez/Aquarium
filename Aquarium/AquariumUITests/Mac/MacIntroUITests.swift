//  The first-run intro on the Mac (Views/IntroView.swift), a sheet over the
//  main window: the advanced path walked to the end.

#if os(macOS)
import XCTest

final class MacIntroUITests: MacUITestCase {
    private func click(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.button(id)
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(id) isn't there", file: file, line: line)
        button.click()
    }

    private func onStep(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15),
                      "the intro isn't on its \(step) screen", file: file, line: line)
    }

    func testTheAdvancedPathToTheEnd() {
        launch(arguments: ["-\(TestLaunch.intro)", "YES"])
        app.element(TestID.Intro.root).waitToExist(90)
        onStep("mode")
        click(TestID.Intro.advanced)
        attachScreenshot("mac intro mode")
        XCTAssertEqual(app.element(TestID.Intro.art("mode")).label, "fishWelcome still")
        let art = ["quality": "qualityHandOver", "downloads": "downloadConverted", "languages": "languages",
                   "appearance": "appearance", "liveTV": "channelSurfing", "seerr": "seerrRequest", "audioSync": "audioSync"]
        for step in ["quality", "downloads", "languages", "appearance", "liveTV", "seerr", "audioSync"] {
            click(TestID.Intro.next)
            onStep(step)
            XCTAssertEqual(app.element(TestID.Intro.art(step)).label, "\(art[step]!) still")
            attachScreenshot("mac intro art \(art[step]!)")
        }
        attachScreenshot("mac intro audio sync")
        click(TestID.Intro.next)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20))
    }

    func testSkippingClosesIt() {
        launch(arguments: ["-\(TestLaunch.intro)", "YES"])
        app.element(TestID.Intro.root).waitToExist(90)
        click(TestID.Intro.skip)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20))
    }
}
#endif
