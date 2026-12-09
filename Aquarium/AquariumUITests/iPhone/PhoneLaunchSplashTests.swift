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
