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

    /// Every control on every screen can be reached by the remote
    /// (2026-12-13): the selector only went between Skip Setup and
    /// Continue, and the menus, Connect to Seerr and the rest sat out of
    /// reach to the right of the screen.
    private func reach(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Remote.focus(on: app.element(id), in: app, maxPresses: 12),
                      "the remote couldn't reach \(id)", file: file, line: line)
    }

    func testEveryControlIsReachableByRemote() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        click(TestID.Intro.advanced)
        reach(TestID.Intro.basic)
        click(TestID.Intro.advanced)
        click(TestID.Intro.next)

        onStep("quality", art: "qualityHandOver")
        reach(TestID.Settings.videoQuality)
        attachScreenshot("tv intro quality, control focused")
        click(TestID.Intro.next)

        onStep("languages", art: "languages")
        reach(TestID.Settings.audioLanguage)
        reach(TestID.Settings.subtitlesLanguage)
        attachScreenshot("tv intro languages, control focused")
        click(TestID.Intro.next)

        onStep("appearance", art: "appearance")
        reach(TestID.Settings.theme)
        click(TestID.Intro.next)

        onStep("liveTV", art: "channelSurfing")
        reach(TestID.Settings.liveTVSource)
        click(TestID.Intro.next)

        onStep("seerr", art: "seerrRequest")
        if app.element(TestID.Intro.seerrConnect).exists { reach(TestID.Intro.seerrConnect) }
        attachScreenshot("tv intro seerr, control focused")
        // And back to the bars from the controls.
        reach(TestID.Intro.next)
        reach(TestID.Intro.skip)
    }

    /// The basic path's one language menu, reached from Continue.
    func testTheBasicLanguageIsReachableByRemote() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        click(TestID.Intro.next)
        onStep("quality", art: "qualityBuffering")
        click(TestID.Intro.next)
        onStep("languages", art: "languages")
        reach(TestID.Intro.language)
        Remote.select()
        attachScreenshot("tv intro basic language menu open")
    }
}
#endif
