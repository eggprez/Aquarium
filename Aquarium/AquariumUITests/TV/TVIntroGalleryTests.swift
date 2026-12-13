//  Pictures of every advanced screen of the first-run intro on the Apple TV
//  (`TVIntroTests` already pictures the basic ones). Capture only, so
//  skipped unless asked for: `TEST_RUNNER_AQUARIUM_INTRO_GALLERY=1
//  Tools/run-tests.sh tv --only AquariumUITests/TVIntroGalleryTests`.

#if os(tvOS)
import XCTest

final class TVIntroGalleryTests: TVTestCase {
    func testPictureEveryAdvancedScreen() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AQUARIUM_INTRO_GALLERY"] == "1",
                          "only when taking pictures of the intro")
        launch(arguments: ["-\(TestLaunch.intro)", "YES"])
        app.element(TestID.Intro.root).waitToExist(90)
        XCTAssertTrue(Remote.focus(on: app.element(TestID.Intro.advanced), in: app))
        Remote.select()
        for (i, step) in ["mode", "quality", "languages", "appearance", "liveTV", "seerr", "audioSync"].enumerated() {
            if i > 0 {
                XCTAssertTrue(Remote.focus(on: app.element(TestID.Intro.next), in: app), "no way to Continue before \(step)")
                Remote.select()
            }
            XCTAssertTrue(app.element(TestID.Intro.step(step)).waitForExistence(timeout: 15), "not on \(step)")
            attachScreenshot("tv gallery advanced \(i + 1) \(step)")
        }
    }
}
#endif
