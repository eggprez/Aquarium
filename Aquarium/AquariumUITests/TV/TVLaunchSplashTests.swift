//  The launch splash (Views/LaunchSplash.swift) on the Apple TV: the icon
//  over the first screen, gone on its own, and not
//  there at all in a launch that didn't ask for it.

#if os(tvOS)
import XCTest

final class TVLaunchSplashTests: TVTestCase {
    func testSplashPlaysThenRevealsTheApp() {
        launch(signIn: false, arguments: ["-\(TestLaunch.splash)", "YES", "-\(TestLaunch.splashHold)", "8"])
        let splash = app.element(TestID.Shell.splash)
        splash.waitToExist(5)
        attachScreenshot("splash")
        XCTAssertTrue(splash.waitToVanish(15), "the splash outstayed its welcome")
        app.element(TestID.Login.root).waitToExist(30)
    }

    func testNoSplashUnlessAsked() {
        launch(signIn: false)
        app.element(TestID.Login.root).waitToExist(30)
        XCTAssertFalse(app.element(TestID.Shell.splash).exists)
    }
}
#endif
