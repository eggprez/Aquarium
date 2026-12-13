//  The Theme, changed where a person changes it, turns the app light or
//  dark at once (2026-12-13): from Settings › General and from the intro's
//  Theme menu. Read off the screen, not the row: the strip down the left
//  edge, outside the rows, is the page colour.

#if os(iOS)
import XCTest

final class PhoneThemeTests: PhoneSettingsDriverCase {
    private func pageBrightness() -> Double {
        app.screenshot().brightness(in: CGRect(x: 0.005, y: 0.35, width: 0.02, height: 0.3))
    }

    private func waitForPage(light: Bool, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        var last = -1.0
        let ok = eventually(timeout: 8) { [self] in
            last = pageBrightness()
            return light ? last > 200 : last < 60
        }
        XCTAssertTrue(ok, "\(context): the page reads \(Int(last)), not \(light ? "light" : "dark")", file: file, line: line)
    }

    private func choose(_ value: String, label: String, file: StaticString = #filePath, line: UInt = #line) {
        any(TestID.Settings.theme).tapNow(10, file: file, line: line)
        let option = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", TestID.Settings.option(TestID.Settings.theme, value), label)).firstMatch
        option.tapNow(10, file: file, line: line)
    }

    func testSettingsThemeTurnsTheAppLightAndDarkAtOnce() {
        launch(arguments: ["-theme", "light"])
        openSettings(page: "appearance")
        waitForPage(light: true, "Settings › General in Light")
        choose("dark", label: "Dark")
        waitForPage(light: false, "Settings › General after Dark")
        attachScreenshot("phone settings dark")
        choose("light", label: "Light")
        waitForPage(light: true, "Settings › General after Light")
    }

    func testTheIntrosThemeMenuTurnsItAtOnce() {
        launch(arguments: ["-\(TestLaunch.intro)", "YES", "-theme", "light"])
        app.element(TestID.Intro.root).waitToExist(90)
        // The appearance screen is on the advanced path.
        app.button(TestID.Intro.advanced).tapNow(15)
        for _ in 0..<8 where !app.element(TestID.Intro.step("appearance")).exists {
            app.button(TestID.Intro.next).tapNow(15)
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        }
        app.element(TestID.Intro.step("appearance")).waitToExist(10)
        waitForPage(light: true, "the intro in Light")
        any(TestID.Settings.theme).tapNow(10)
        app.buttons["Dark"].firstMatch.tapNow(10)
        waitForPage(light: false, "the intro after Dark")
        attachScreenshot("phone intro dark")
    }
}
#endif
