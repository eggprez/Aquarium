//  The first-run intro on the iPhone (Views/IntroView.swift): the basic and
//  the advanced path walked to the end, skipping, someone who had the app
//  already, and opening it again from Settings. A test launch only gets the
//  intro when it asks (`TestLaunch.intro`). Each screen's animation slot says
//  which animation it holds; they are held still unless the test asks.

#if os(iOS)
import XCTest

final class PhoneIntroTests: PhoneSettingsDriverCase {
    private static let intro = ["-\(TestLaunch.intro)", "YES"]

    private func launchIntro(returning: Bool = false) {
        launch(arguments: Self.intro + (returning ? ["-\(TestLaunch.introReturning)", "YES"] : []))
        app.element(TestID.Intro.root).waitToExist(90)
    }

    /// On this screen, with this animation in its slot, held still (a UI
    /// test never lets them run unless it asks).
    private func onStep(_ step: String, art: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15),
                      "the intro isn't on its \(step) screen", file: file, line: line)
        let slot = app.element(TestID.Intro.art(step))
        XCTAssertTrue(slot.exists, "no animation slot on \(step)", file: file, line: line)
        XCTAssertEqual(slot.value as? String, "\(art) still", "the wrong animation on \(step)", file: file, line: line)
        attachScreenshot("intro art \(art)")
    }

    private func next() { app.button(TestID.Intro.next).tapNow(15) }

    private func selected(_ id: String) -> Bool { (app.button(id).value as? String) == "selected" }

    /// Whether the switch at the foot of Settings has advanced mode on.
    private func advancedModeIsOn() -> Bool {
        openSettings()
        let mode = app.switches[TestID.Settings.advancedMode].firstMatch
        bring(mode)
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
        onStep("mode", art: "fishWelcome")
        XCTAssertEqual(app.staticTexts[TestID.Intro.title].firstMatch.label, "Welcome to Aquarium")
        XCTAssertTrue(selected(TestID.Intro.basic), "a new person starts on basic")
        attachScreenshot("intro mode")
        next()

        onStep("quality", art: "qualityBuffering")
        XCTAssertEqual(app.staticTexts[TestID.Intro.qualityValue].firstMatch.label, "Auto")
        XCTAssertFalse(app.element(TestID.Settings.videoQuality).exists, "nothing to set in basic")
        XCTAssertTrue(app.element(TestID.Intro.transcodingWorks).waitForExistence(timeout: 15), "it doesn't say transcoding works")
        XCTAssertFalse(app.element(TestID.Intro.transcodeHelp).exists)
        attachScreenshot("intro basic quality")
        next()

        onStep("languages", art: "languages")
        let language = app.element(TestID.Intro.language)
        language.tapNow(15)
        app.buttons["Spanish"].firstMatch.tapNow(15)
        XCTAssertTrue(eventually(timeout: 10) { language.label.contains("Spanish") || (language.value as? String)?.contains("Spanish") == true },
                      "the one language wasn't taken")
        attachScreenshot("intro basic language")
        next()

        onStep("seerr", art: "seerrRequest")
        XCTAssertTrue(app.element(TestID.Intro.seerrAskOwner).exists, "the ask-the-owner line")
        XCTAssertTrue(app.button(TestID.Intro.seerrConnect).exists)
        next()

        onStep("downloads", art: "downloadOffline")
        XCTAssertFalse(app.element(TestID.Settings.downloadsQuality).exists, "an explanation only in basic")
        next()

        onStep("audioSync", art: "audioSync")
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
        onStep("mode", art: "fishWelcome")
        app.button(TestID.Intro.advanced).tapNow(15)
        XCTAssertTrue(eventually(timeout: 5) { self.selected(TestID.Intro.advanced) })
        next()

        onStep("quality", art: "qualityHandOver")
        XCTAssertTrue(app.element(TestID.Settings.videoQuality).exists)
        XCTAssertTrue(app.switches[TestID.Settings.videoSpeedCheck].firstMatch.exists)
        XCTAssertTrue(app.element(TestID.Intro.speedCheckNote).exists, "no warning about data")
        attachScreenshot("intro advanced quality")
        next()

        onStep("downloads", art: "downloadConverted")
        XCTAssertTrue(app.element(TestID.Settings.downloadsQuality).exists)
        XCTAssertTrue(app.element(TestID.Downloads.transcodesAtOnce).exists)
        XCTAssertTrue(app.element(TestID.Intro.transcodesNote).exists, "no warning about several transcodes")
        attachScreenshot("intro advanced downloads")
        next()

        onStep("languages", art: "languages")
        XCTAssertTrue(app.element(TestID.Settings.audioLanguage).exists)
        XCTAssertTrue(app.element(TestID.Settings.subtitlesLanguage).exists)
        XCTAssertFalse(app.element(TestID.Intro.language).exists, "the one-language menu is basic's")
        next()

        onStep("appearance", art: "appearance")
        XCTAssertTrue(app.element(TestID.Settings.theme).exists)
        XCTAssertTrue(app.button(TestID.Intro.appIcon).exists)
        next()

        onStep("liveTV", art: "channelSurfing")
        XCTAssertTrue(app.element(TestID.Settings.liveTVSource).exists)
        next()

        onStep("seerr", art: "seerrRequest")
        XCTAssertFalse(app.element(TestID.Intro.seerrAskOwner).exists)
        // Back goes one screen back and Continue returns.
        app.button(TestID.Intro.back).tapNow(15)
        onStep("liveTV", art: "channelSurfing")
        next()
        onStep("seerr", art: "seerrRequest")
        next()

        onStep("audioSync", art: "audioSync")
        next()
        app.element(TestID.Home.root).waitToExist(30)
        XCTAssertTrue(advancedModeIsOn(), "the intro's advanced choice is the mode")
    }

    /// An account the server won't transcode for is told so, with Jellyfin's
    /// page on it, and isn't told that Aquarium will adjust the quality.
    func testAnAccountThatCannotTranscodeIsToldAndSentToJellyfinsPage() {
        launch(arguments: Self.intro + ["-\(TestLaunch.noTranscoding)", "YES"])
        app.element(TestID.Intro.root).waitToExist(90)
        next()
        onStep("quality", art: "qualityBuffering")
        XCTAssertTrue(app.element(TestID.Intro.streamingNote).waitForExistence(timeout: 15), "not told")
        XCTAssertTrue(app.element(TestID.Intro.transcodeHelp).exists, "no link to Jellyfin's page")
        XCTAssertFalse(app.element(TestID.Intro.transcodingWorks).exists)
        XCTAssertEqual(app.staticTexts[TestID.Intro.qualityValue].firstMatch.label, "Original")
        attachScreenshot("intro no transcoding")
    }

    /// The debug argument that pins every animation at a moment, for
    /// capturing a frame, and the one that lets them run.
    func testTheAnimationsCanBePinnedAtAMoment() {
        launch(arguments: Self.intro + ["-\(TestLaunch.introArt)", "8"])
        app.element(TestID.Intro.root).waitToExist(90)
        XCTAssertEqual(app.element(TestID.Intro.art("mode")).value as? String, "fishWelcome still 8.0")
        attachScreenshot("intro art fishWelcome at 8")
        next()
        XCTAssertTrue(app.element(TestID.Intro.step("quality")).waitForExistence(timeout: 15))
        XCTAssertEqual(app.element(TestID.Intro.art("quality")).value as? String, "qualityBuffering still 8.0")
        attachScreenshot("intro art qualityBuffering at 8")
    }

    func testTheAnimationsRunWhenAskedAndTheScreenStillAnswers() {
        launch(arguments: Self.intro + ["-\(TestLaunch.introArt)", "run"])
        app.element(TestID.Intro.root).waitToExist(90)
        XCTAssertEqual(app.element(TestID.Intro.art("mode")).value as? String, "fishWelcome running")
        app.button(TestID.Intro.advanced).tapNow(15)
        XCTAssertTrue(eventually(timeout: 5) { self.selected(TestID.Intro.advanced) })
        next()
        XCTAssertTrue(app.element(TestID.Intro.step("quality")).waitForExistence(timeout: 15))
        XCTAssertEqual(app.element(TestID.Intro.art("quality")).value as? String, "qualityHandOver running")
        attachScreenshot("intro art qualityHandOver running")
        app.button(TestID.Intro.skip).tapNow(15)
        app.element(TestID.Home.root).waitToExist(30)
    }

    func testANewPersonWhoSkipsStartsInBasic() {
        launchIntro()
        onStep("mode", art: "fishWelcome")
        app.button(TestID.Intro.skip).tapNow(15)
        app.element(TestID.Home.root).waitToExist(30)
        XCTAssertFalse(advancedModeIsOn())
    }

    func testSomeoneWhoHadTheAppKeepsAdvancedWhenTheySkip() {
        launchIntro(returning: true)
        onStep("mode", art: "fishWelcome")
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
        openSettings()
        let again = app.button(TestID.Intro.runAgain)
        bring(again)
        settle(again)
        again.tapNow(20)
        app.element(TestID.Intro.root).waitToExist(20)
        onStep("mode", art: "fishWelcome")
        app.button(TestID.Intro.skip).tapNow(15)
        XCTAssertTrue(app.element(TestID.Intro.root).waitToVanish(15))
        XCTAssertTrue(app.switches[TestID.Settings.advancedMode].firstMatch.waitForExistence(timeout: 15), "back on Settings")
    }
}
#endif
