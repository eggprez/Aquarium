//  The launch splash (Views/LaunchSplash.swift) on the iPhone: the icon over
//  the first window, gone on its own or at a tap, and
//  not there at all in a launch that didn't ask for it.

#if os(iOS)
import XCTest

final class PhoneLaunchSplashTests: PhoneUITestCase {
    /// Held long enough for the launch to return while it is still up.
    private func splashArgs(hold: Int) -> [String] {
        ["-\(TestLaunch.splash)", "YES", "-\(TestLaunch.splashHold)", "\(hold)"]
    }

    func testSplashPlaysThenRevealsTheApp() {
        launch(signIn: false, arguments: splashArgs(hold: 8))
        let splash = app.element(TestID.Shell.splash)
        splash.waitToExist(5)
        attachScreenshot("splash")
        XCTAssertTrue(splash.waitToVanish(15), "the splash outstayed its welcome")
        app.element(TestID.Shell.signedOut).waitToExist(30)
        attachScreenshot("after the splash")
    }

    /// Opened by someone already signed in, Home comes up under the splash.
    /// That mustn't cut it short: on a phone it was gone within 1.4 s
    /// (2026-12-21), most of it never seen.
    func testHomeComingUpUnderItDoesNotCutItShort() {
        launch()
        app.element(TestID.Shell.root).waitToExist(60)
        app.terminate()
        launch(reset: false, arguments: splashArgs(hold: 15))
        let splash = app.element(TestID.Shell.splash)
        splash.waitToExist(5)
        app.element(TestID.Shell.root).waitToExist(10)
        XCTAssertFalse(splash.waitToVanish(6), "the splash was cut short")
        XCTAssertTrue(splash.waitToVanish(20), "the splash outstayed its welcome")
    }

    func testTapEndsTheSplashEarly() {
        launch(signIn: false, arguments: splashArgs(hold: 60))
        let splash = app.element(TestID.Shell.splash)
        splash.waitToExist(5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(splash.waitToVanish(3), "still up after a tap")
    }

    func testNoSplashUnlessAsked() {
        launch(signIn: false)
        app.element(TestID.Shell.signedOut).waitToExist(30)
        XCTAssertFalse(app.element(TestID.Shell.splash).exists)
    }
}
#endif
