//  The Theme on the Apple TV (2026-12-13): it was dark only, and the intro's
//  Theme menu did nothing. Light, Dark and Match system now work there as on
//  the other devices, from Settings → General → Theme and from the intro,
//  and the whole app changes the moment the choice does. Read off the
//  screen: the page behind the rows is near-white in light and near-black
//  in dark.
//
//  `testLightModeTour` is a look round in light for a person to check (its
//  screenshots), not a check of its own beyond each page opening.

#if os(tvOS)
import XCTest

final class TVThemeTests: TVSettingsPagesCase {
    /// How bright the page is, 0–255: a patch at the left edge, below
    /// Home's hero and clear of rows and art.
    private func pageBrightness() -> Double {
        app.screenshot().brightness(in: CGRect(x: 0.002, y: 0.70, width: 0.012, height: 0.07))
    }

    private func waitForPage(light: Bool, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        var last = -1.0
        let ok = eventually(timeout: 8) { [self] in
            last = pageBrightness()
            return light ? last > 200 : last < 60
        }
        XCTAssertTrue(ok, "\(context): the page reads \(Int(last)), not \(light ? "light" : "dark")", file: file, line: line)
    }

    private func eventually(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        } while Date.now < deadline
        return false
    }

    func testTheThemeRowChangesTheWholeAppAtOnce() {
        openSettings()
        let row = app.element(TestID.Settings.theme)
        XCTAssertTrue(row.exists, "no Theme row in Settings")
        pick(TestID.Settings.theme, option: "light", backOn: TestID.Settings.root)
        waitForPage(light: true, "Settings after Light")
        XCTAssertTrue(row.label.contains("Light"), row.label)
        attachScreenshot("tv settings light")
        // Another screen, without a relaunch: light there too. (Home is
        // checked after the relaunch below: walking the tab strip left from
        // Settings passes Live TV, whose guide can take the selector.)
        openPage("video")
        waitForPage(light: true, "Settings → Video after Light")
        back(to: TestID.Settings.root)
        pick(TestID.Settings.theme, option: "dark", backOn: TestID.Settings.root)
        waitForPage(light: false, "Settings after Dark")
        pick(TestID.Settings.theme, option: "auto", backOn: TestID.Settings.root)
        XCTAssertTrue(row.label.contains("Match system"), row.label)
        // Kept over a relaunch.
        pick(TestID.Settings.theme, option: "light", backOn: TestID.Settings.root)
        launch(reset: false)
        app.element(TestID.Home.root).waitToExist(60)
        waitForPage(light: true, "Home after a relaunch")
    }

    func testTheIntrosThemeMenuChangesItThere() {
        launch(arguments: ["-\(TestLaunch.intro)", "YES", "-theme", "dark"])
        app.element(TestID.Intro.root).waitToExist(90)
        // The appearance screen is on the advanced path.
        XCTAssertTrue(Remote.focus(on: app.element(TestID.Intro.advanced), in: app), "can't reach Advanced")
        Remote.select()
        // On to the appearance screen.
        for _ in 0..<8 where !app.element(TestID.Intro.step("appearance")).exists {
            XCTAssertTrue(Remote.focus(on: app.element(TestID.Intro.next), in: app))
            Remote.select()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        }
        app.element(TestID.Intro.step("appearance")).waitToExist(10)
        waitForPage(light: false, "the intro in dark")
        XCTAssertTrue(Remote.focus(on: app.element(TestID.Settings.theme), in: app), "the Theme menu can't be reached")
        Remote.select()
        let light = app.otherElements["Light"]
        XCTAssertTrue(light.waitForExistence(timeout: 10), "no Light in the Theme menu")
        // A tvOS menu's choices never report focus, so go by position:
        // Up pins the selector on the first (Match system), and Light is
        // the one below it.
        Remote.press(.up, times: 3)
        Remote.press(.down)
        Remote.select()
        waitForPage(light: true, "the intro after choosing Light")
        attachScreenshot("tv intro light")
    }

    /// A look round in light, for the screenshots.
    func testLightModeTour() throws {
        launchHome(arguments: ["-theme", "light"])
        attachScreenshot("tour home")
        for (section, title, anchor) in [("libraries", "Library", TestID.Library.listRoot),
                                         ("search", "Search", TestID.Search.root),
                                         ("livetv", "Live TV", TestID.LiveTV.root),
                                         ("settings", "Settings", TestID.Settings.root)] {
            openTab(section, title: title, anchor: anchor)
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            attachScreenshot("tour \(section)")
        }
        Remote.press(.down)
        openPage("video")
        attachScreenshot("tour settings video")
        let film = try Fixtures.require().item("film.long_direct").id
        _ = launchWithLink("item", film, arguments: ["-theme", "light"])
        app.element(TestID.Detail.page(film)).waitToExist(60)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        attachScreenshot("tour detail")
    }
}
#endif
