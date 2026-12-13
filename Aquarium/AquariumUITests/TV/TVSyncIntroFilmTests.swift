//  Not a check: a walk through the Apple TV's audio sync walkthrough with
//  its animations running, a little over one loop on each card, so a screen
//  recording of the simulator shows them. Prints "FILM sync <card> <time>"
//  as each card comes up, to cut the recording by. Skipped unless asked for
//  with `TEST_RUNNER_AQUARIUM_FILM_INTRO=1`:
//
//    xcrun simctl io <device> recordVideo sync-intro.mov &
//    TEST_RUNNER_AQUARIUM_FILM_INTRO=1 Tools/run-tests.sh tv \
//        --only AquariumUITests/TVSyncIntroFilmTests

#if os(tvOS)
import XCTest

final class TVSyncIntroFilmTests: TVSettingsPagesCase {
    func testFilmTheSyncWalkthrough() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AQUARIUM_FILM_INTRO"] == "1",
                          "only when filming the walkthrough's animations")
        launchHome(arguments: ["-\(TestLaunch.syncIntro)", "YES", "-\(TestLaunch.introArt)", "run"])
        enterSettings()
        choose(TestID.Settings.pageLink("audioSync"))
        let cards = ["why", "setUp", "run", "result", "warning"]
        for (i, card) in cards.enumerated() {
            if i > 0 { Remote.select() }
            // A running animation never lets the app go idle, so look for
            // the card without waiting on idleness.
            XCTAssertTrue(app.element(TestID.SyncIntro.card(card)).waitForExistence(timeout: 20), "not on \(card)")
            print("FILM sync \(card) \(Date().timeIntervalSince1970)")
            Thread.sleep(forTimeInterval: 12.5)
        }
    }
}
#endif
