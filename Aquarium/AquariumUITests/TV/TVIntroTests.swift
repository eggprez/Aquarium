//  The first-run intro on the Apple TV (Views/IntroView.swift), driven by
//  the remote: the basic path to its end (no download screen on a
//  television), the advanced path's first control, and skipping.

#if os(tvOS)
import XCTest

final class TVIntroTests: TVTestCase {
    private func launchIntro() {
        launch(arguments: ["-\(TestLaunch.intro)", "YES"])
        app.element(TestID.Intro.root).waitToExist(90)
    }

    private func onStep(_ step: String, art: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15),
                      "the intro isn't on its \(step) screen", file: file, line: line)
        XCTAssertEqual(app.element(TestID.Intro.art(step)).value as? String, "\(art) still",
                       "the wrong animation on \(step)", file: file, line: line)
        attachScreenshot("tv intro art \(art)")
    }

    private func click(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Remote.focus(on: app.element(id), in: app), "the remote couldn't reach \(id)", file: file, line: line)
        Remote.select()
    }

    func testTheBasicPathByRemote() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        XCTAssertNotNil(Remote.focused(in: app), "nothing has focus on the first screen")
        XCTAssertEqual(app.element(TestID.Intro.basic).value as? String, "selected")
        attachScreenshot("tv intro mode")
        click(TestID.Intro.next)

        onStep("quality", art: "qualityBuffering")
        XCTAssertTrue(app.element(TestID.Intro.qualityValue).exists)
        click(TestID.Intro.next)

        onStep("languages", art: "languages")
        XCTAssertTrue(app.element(TestID.Intro.language).exists)
        attachScreenshot("tv intro language")
        click(TestID.Intro.next)

        onStep("seerr", art: "seerrRequest")
        XCTAssertTrue(app.element(TestID.Intro.seerrAskOwner).exists)
        click(TestID.Intro.next)

        // No downloads on a television: straight to the last screen.
        onStep("audioSync", art: "audioSync")
        attachScreenshot("tv intro audio sync")
        click(TestID.Intro.next)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20), "Done didn't close the intro")
    }

    func testAdvancedIsChosenByRemoteAndShowsItsControls() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        click(TestID.Intro.advanced)
        let chosen = NSPredicate(format: "value == 'selected'")
        wait(for: [expectation(for: chosen, evaluatedWith: app.element(TestID.Intro.advanced))], timeout: 8)
        click(TestID.Intro.next)
        onStep("quality", art: "qualityHandOver")
        XCTAssertTrue(app.element(TestID.Settings.videoQuality).exists)
        attachScreenshot("tv intro advanced quality")
        click(TestID.Intro.next)
        onStep("languages", art: "languages")
        XCTAssertTrue(app.element(TestID.Settings.audioLanguage).exists)
        click(TestID.Intro.skip)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(20))
    }
}
#endif
