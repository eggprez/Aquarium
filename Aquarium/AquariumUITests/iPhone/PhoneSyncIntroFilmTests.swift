//  Not a check: a walk through the iPhone's audio sync walkthrough with its
//  animations running, a little over one loop on each card, so a screen
//  recording of the simulator shows them. Prints "FILM sync <card> <time>"
//  as each card comes up, to cut the recording by. Skipped unless asked for
//  with `TEST_RUNNER_AQUARIUM_FILM_INTRO=1`:
//
//    xcrun simctl io <device> recordVideo sync-intro.mov &
//    TEST_RUNNER_AQUARIUM_FILM_INTRO=1 Tools/run-tests.sh iphone --device standard \
//        --only AquariumUITests/PhoneSyncIntroFilmTests

#if os(iOS)
import XCTest

final class PhoneSyncIntroFilmTests: PhoneSettingsDriverCase {
    func testFilmTheSyncWalkthrough() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AQUARIUM_FILM_INTRO"] == "1",
                          "only when filming the walkthrough's animations")
        launch(arguments: ["-\(TestLaunch.syncIntro)", "YES", "-\(TestLaunch.introArt)", "run"])
        openSettings(page: "audio")
        let link = any(TestID.Settings.audioMeasureSync)
        bring(link)
        settle(link)
        link.tapNow(15)
        let cards = ["why", "setUp", "run", "result", "warning"]
        for (i, card) in cards.enumerated() {
            // A running animation never lets the app go idle: tap by
            // coordinate and look for the card without waiting on idleness.
            if i > 0 { any(TestID.SyncIntro.next).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            XCTAssertTrue(any(TestID.SyncIntro.card(card)).waitForExistence(timeout: 20), "not on \(card)")
            print("FILM sync \(card) \(Date().timeIntervalSince1970)")
            Thread.sleep(forTimeInterval: 12.5)
        }
    }
}
#endif
