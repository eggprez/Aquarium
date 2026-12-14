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

    /// Up from Continue goes to the screen's choices, not past them to Skip
    /// Setup at the top (2026-12-13, seen on a real Apple TV), on both paths.
    private func hasFocus(_ id: String) -> Bool {
        let el = app.element(id)
        return el.hasFocus || el.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
    }

    private func upFromContinue(lands id: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        reach(TestID.Intro.next, file: file, line: line)
        attachScreenshot("tv intro \(name), Continue focused")
        Remote.press(.up)
        attachScreenshot("tv intro \(name), up from Continue")
        XCTAssertFalse(hasFocus(TestID.Intro.skip), "\(name): up from Continue skipped to Skip Setup", file: file, line: line)
        XCTAssertTrue(hasFocus(id), "\(name): up from Continue didn't land on \(id)", file: file, line: line)
    }

    func testUpFromContinueLandsOnTheChoices() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        click(TestID.Intro.next)
        onStep("quality", art: "qualityBuffering")
        click(TestID.Intro.next)
        onStep("languages", art: "languages")
        upFromContinue(lands: TestID.Intro.language, "basic languages")
    }

    func testUpFromContinueLandsOnTheChoicesWhenAdvanced() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        click(TestID.Intro.advanced)
        click(TestID.Intro.next)
        onStep("quality", art: "qualityHandOver")
        upFromContinue(lands: TestID.Settings.videoQuality, "advanced quality")
        click(TestID.Intro.next)
        onStep("languages", art: "languages")
        upFromContinue(lands: TestID.Settings.subtitlesLanguage, "advanced languages")
        click(TestID.Intro.next)
        onStep("appearance", art: "appearance")
        upFromContinue(lands: TestID.Settings.theme, "advanced appearance")
    }

    /// The menus are the app's pill, readable focused and not, in light and
    /// in dark (2026-12-13): the system's menu button was purple words on a
    /// purple fill. For a person to look at; checks only that Light took.
    func testTheMenusReadInLightAndDark() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        click(TestID.Intro.advanced)
        click(TestID.Intro.next)
        onStep("quality", art: "qualityHandOver")
        click(TestID.Intro.next)
        onStep("languages", art: "languages")
        reach(TestID.Settings.audioLanguage)
        attachScreenshot("tv intro menus dark, Audio focused")
        click(TestID.Intro.next)
        onStep("appearance", art: "appearance")
        click(TestID.Settings.theme)
        // The menu opens on the current choice, Match system; Light is next.
        XCTAssertTrue(app.descendants(matching: .any)["Light"].waitForExistence(timeout: 10), "no Light in the Theme menu")
        Remote.press(.down)
        Remote.select()
        let row = app.element(TestID.Settings.theme)
        let lit = NSPredicate(format: "label CONTAINS 'Light'")
        let took = row.label.contains("Light") || XCTWaiter.wait(for: [expectation(for: lit, evaluatedWith: row)], timeout: 5) == .completed
            || app.staticTexts["Light"].waitForExistence(timeout: 3)
        XCTAssertTrue(took, "the Theme menu doesn't read Light")
        attachScreenshot("tv intro menus light, appearance")
        click(TestID.Intro.back)
        onStep("languages", art: "languages")
        reach(TestID.Settings.audioLanguage)
        attachScreenshot("tv intro menus light, Audio focused")
        reach(TestID.Intro.next)
        attachScreenshot("tv intro menus light, Continue focused")
    }
}
#endif
