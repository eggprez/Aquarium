//  Not a check: a walk through the intro with its animations running, slow
//  enough for each loop to come round, so a screen recording of the
//  simulator shows them. Skipped unless asked for with
//  `TEST_RUNNER_AQUARIUM_FILM_INTRO=1`:
//
//    xcrun simctl io <device> recordVideo intro.mov &
//    TEST_RUNNER_AQUARIUM_FILM_INTRO=1 Tools/run-tests.sh iphone --device standard \
//        --only AquariumUITests/PhoneIntroFilmTests

#if os(iOS)
import XCTest

final class PhoneIntroFilmTests: PhoneSettingsDriverCase {
    private func walk(advanced: Bool, steps: [String]) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AQUARIUM_FILM_INTRO"] == "1",
                          "only when filming the intro's animations")
        launch(arguments: ["-\(TestLaunch.intro)", "YES", "-\(TestLaunch.introArt)", "run"])
        app.element(TestID.Intro.root).waitToExist(90)
        if advanced { app.button(TestID.Intro.advanced).tapNow(15) }
        Thread.sleep(forTimeInterval: 10)
        for step in steps {
            app.button(TestID.Intro.next).tapNow(15)
            XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15))
            print("FILM \(advanced ? "advanced" : "basic") \(step) \(Date().timeIntervalSince1970)")
            Thread.sleep(forTimeInterval: 12.5)
        }
    }

    func testFilmTheAdvancedPath() throws {
        try walk(advanced: true, steps: ["quality", "downloads", "languages", "appearance", "liveTV", "seerr", "audioSync"])
    }

    func testFilmTheBasicPath() throws {
        try walk(advanced: false, steps: ["quality", "languages", "seerr", "downloads"])
    }
}
#endif
