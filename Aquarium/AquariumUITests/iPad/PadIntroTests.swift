//  The first-run intro on the iPad (Views/IntroView.swift): the basic path
//  walked to the end, and someone who had the app before skipping.

#if os(iOS)
import XCTest

final class PadIntroTests: PadUITestCase {
    private func launchIntro(returning: Bool = false) {
        launch(arguments: ["-\(TestLaunch.intro)", "YES"] + (returning ? ["-\(TestLaunch.introReturning)", "YES"] : []))
        app.element(TestID.Intro.root).waitToExist(90)
    }

    private func onStep(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15),
                      "the intro isn't on its \(step) screen", file: file, line: line)
        XCTAssertTrue(app.element(TestID.Intro.art(step)).exists, "no video slot on \(step)", file: file, line: line)
    }

    func testTheBasicPathToTheEnd() {
        launchIntro()
        onStep("mode")
        XCTAssertEqual(app.button(TestID.Intro.basic).value as? String, "selected")
        attachScreenshot("ipad intro mode")
        XCTAssertEqual(app.element(TestID.Intro.art("mode")).value as? String, "fishWelcome still")
        let art = ["quality": "qualityBuffering", "languages": "languages", "seerr": "seerrRequest",
                   "downloads": "downloadOffline", "audioSync": "audioSync"]
        for step in ["quality", "languages", "seerr", "downloads", "audioSync"] {
            app.button(TestID.Intro.next).tapNow(15)
            onStep(step)
            XCTAssertEqual(app.element(TestID.Intro.art(step)).value as? String, "\(art[step]!) still")
            attachScreenshot("ipad intro art \(art[step]!)")
        }
        attachScreenshot("ipad intro audio sync")
        app.button(TestID.Intro.next).tapNow(15)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20))
    }

    func testSomeoneWhoHadTheAppStartsOnAdvancedAndCanSkip() {
        launchIntro(returning: true)
        onStep("mode")
        XCTAssertEqual(app.button(TestID.Intro.advanced).value as? String, "selected")
        app.button(TestID.Intro.skip).tapNow(15)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20))
    }
}
#endif
