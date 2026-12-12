//  The first-run intro on the iPhone (Views/IntroView.swift): the basic and
//  the advanced path walked to the end, skipping, someone who had the app
//  already, and opening it again from Settings. A test launch only gets the
//  intro when it asks (`TestLaunch.intro`).

#if os(iOS)
import XCTest

final class PhoneIntroTests: PhoneSettingsDriverCase {
    private static let intro = ["-\(TestLaunch.intro)", "YES"]

    private func launchIntro(returning: Bool = false) {
        launch(arguments: Self.intro + (returning ? ["-\(TestLaunch.introReturning)", "YES"] : []))
        app.element(TestID.Intro.root).waitToExist(90)
    }

    private func onStep(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15),
                      "the intro isn't on its \(step) screen", file: file, line: line)
        XCTAssertTrue(app.element(TestID.Intro.art(step)).exists, "no video slot on \(step)", file: file, line: line)
    }

    private func next() { app.button(TestID.Intro.next).tapNow(15) }

    private func selected(_ id: String) -> Bool { (app.button(id).value as? String) == "selected" }

    /// Whether Settings › Advanced has advanced mode on.
    private func advancedModeIsOn() -> Bool {
        openSettings(page: "advanced")
        let mode = app.switches[TestID.Settings.advancedMode].firstMatch
        mode.waitToExist(20)
        return (mode.value as? String) == "1"
    }

    func testNoIntroUnlessAsked() {
        launch()
        app.element(TestID.Home.root).waitToExist(90)
        XCTAssertFalse(app.element(TestID.Intro.root).exists)
    }

    func testANewPersonWalksTheBasicPath() {
        launchIntro()
        onStep("mode")
        XCTAssertEqual(app.staticTexts[TestID.Intro.title].firstMatch.label, "Welcome to Aquarium")
        XCTAssertTrue(selected(TestID.Intro.basic), "a new person starts on basic")
        attachScreenshot("intro mode")
        next()

        onStep("quality")
        XCTAssertEqual(app.staticTexts[TestID.Intro.qualityValue].firstMatch.label, "Auto")
        XCTAssertFalse(app.element(TestID.Settings.videoQuality).exists, "nothing to set in basic")
        attachScreenshot("intro basic quality")
        next()

        onStep("languages")
        let language = app.element(TestID.Intro.language)
        language.tapNow(15)
        app.buttons["Spanish"].firstMatch.tapNow(15)
        XCTAssertTrue(eventually(timeout: 10) { language.label.contains("Spanish") || (language.value as? String)?.contains("Spanish") == true },
                      "the one language wasn't taken")
        attachScreenshot("intro basic language")
        next()

        onStep("seerr")
        XCTAssertTrue(app.element(TestID.Intro.seerrAskOwner).exists, "the ask-the-owner line")
        XCTAssertTrue(app.button(TestID.Intro.seerrConnect).exists)
        next()

        onStep("downloads")
        XCTAssertFalse(app.element(TestID.Settings.downloadsQuality).exists, "an explanation only in basic")
        next()

        onStep("audioSync")
        attachScreenshot("intro audio sync")
        XCTAssertEqual(app.button(TestID.Intro.next).label, "Done")
        next()

        app.element(TestID.Home.root).waitToExist(30)
        XCTAssertFalse(app.element(TestID.Intro.root).exists)
        XCTAssertFalse(advancedModeIsOn(), "the intro's basic choice is the mode")

        // Once per device: the next launch opens on Home.
        launch(reset: false, arguments: Self.intro)
        app.element(TestID.Home.root).waitToExist(90)
        XCTAssertFalse(app.element(TestID.Intro.root).exists, "the intro came back")
    }

    func testTheAdvancedPathHasEveryScreenAndItsControls() {
        launchIntro()
        onStep("mode")
        app.button(TestID.Intro.advanced).tapNow(15)
        XCTAssertTrue(eventually(timeout: 5) { self.selected(TestID.Intro.advanced) })
        next()

        onStep("quality")
        XCTAssertTrue(app.element(TestID.Settings.videoQuality).exists)
        XCTAssertTrue(app.switches[TestID.Settings.videoSpeedCheck].firstMatch.exists)
        attachScreenshot("intro advanced quality")
        next()

        onStep("downloads")
        XCTAssertTrue(app.element(TestID.Settings.downloadsQuality).exists)
        attachScreenshot("intro advanced downloads")
        next()

        onStep("languages")
        XCTAssertTrue(app.element(TestID.Settings.audioLanguage).exists)
        XCTAssertTrue(app.element(TestID.Settings.subtitlesLanguage).exists)
        XCTAssertFalse(app.element(TestID.Intro.language).exists, "the one-language menu is basic's")
        next()

        onStep("appearance")
        XCTAssertTrue(app.element(TestID.Settings.theme).exists)
        XCTAssertTrue(app.button(TestID.Intro.appIcon).exists)
        next()

        onStep("liveTV")
        XCTAssertTrue(app.element(TestID.Settings.liveTVSource).exists)
        next()

        onStep("seerr")
        XCTAssertFalse(app.element(TestID.Intro.seerrAskOwner).exists)
        // Back goes one screen back and Continue returns.
        app.button(TestID.Intro.back).tapNow(15)
        onStep("liveTV")
        next()
        onStep("seerr")
        next()

        onStep("audioSync")
        next()
        app.element(TestID.Home.root).waitToExist(30)
        XCTAssertTrue(advancedModeIsOn(), "the intro's advanced choice is the mode")
    }

    func testANewPersonWhoSkipsStartsInBasic() {
        launchIntro()
        onStep("mode")
        app.button(TestID.Intro.skip).tapNow(15)
        app.element(TestID.Home.root).waitToExist(30)
        XCTAssertFalse(advancedModeIsOn())
    }

    func testSomeoneWhoHadTheAppKeepsAdvancedWhenTheySkip() {
        launchIntro(returning: true)
        onStep("mode")
        XCTAssertEqual(app.staticTexts[TestID.Intro.title].firstMatch.label, "Set up Aquarium your way")
        XCTAssertTrue(selected(TestID.Intro.advanced), "it starts on the mode they are in")
        attachScreenshot("intro after updating")
        app.button(TestID.Intro.skip).tapNow(15)
        app.element(TestID.Home.root).waitToExist(30)
        XCTAssertTrue(advancedModeIsOn(), "skipping changed the mode of someone who had the app")
    }

    func testRunSetupAgainFromSettings() {
        launch()
        app.element(TestID.Home.root).waitToExist(90)
        openSettings(page: "advanced")
        let again = app.button(TestID.Intro.runAgain)
        again.tapNow(20)
        app.element(TestID.Intro.root).waitToExist(20)
        onStep("mode")
        app.button(TestID.Intro.skip).tapNow(15)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(15))
        XCTAssertTrue(app.switches[TestID.Settings.advancedMode].firstMatch.waitForExistence(timeout: 15), "back on Settings › Advanced")
    }
}
#endif
