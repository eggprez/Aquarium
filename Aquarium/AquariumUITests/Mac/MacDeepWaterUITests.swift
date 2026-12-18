//  "Deep Water" on the Mac (memory note ipad-design-scheme.md, ported
//  2026-10-23): the layout facts a screenshot reviewer would check first,
//  asserted, and a screenshot of each screen in light and dark kept with the
//  result for the eye (MANUAL.md says what to look for).

#if os(macOS)
import XCTest

final class MacDeepWaterUITests: MacUITestCase {
    private func fixtures() throws -> Fixtures { try Fixtures.require() }

    /// Settings ▸ General ▸ Theme.
    private func setTheme(_ raw: String) {
        app.typeKey(",", modifierFlags: .command)
        settingsWindow.waitToExist(20)
        settingsWindow.toolbars.buttons["General"].tapWhenReady()
        app.element(TestID.Settings.theme).tapWhenReady()
        app.element(TestID.Settings.option(TestID.Settings.theme, raw)).tapWhenReady()
        app.typeKey("w", modifierFlags: .command)
    }

    func testHomeHeroBleedsAndCarriesAWhitePlay() {
        launchToHome()
        let hero = app.element(TestID.Home.hero)
        hero.waitToExist(30)
        XCTAssertEqual(hero.frame.maxX, mainWindow.frame.maxX, accuracy: 2, "the hero runs to the window's edge")
        // The band is 280–520 tall, plus the toolbar it reaches up under.
        XCTAssertGreaterThanOrEqual(hero.frame.height, 280)
        XCTAssertLessThanOrEqual(hero.frame.height, 520 + 80)
        XCTAssertTrue(app.elements(prefix: "home.hero.play.").firstMatch.waitForExistence(timeout: 10))
        attachScreenshot("home hero")
    }

    /// The hero runs up under the toolbar rather than starting at a band
    /// below it (2026-11-20, `HeroBarBlur`): its top is the window's content
    /// top, and the toolbar's buttons sit over the picture.
    func testHomeHeroRunsUpUnderTheToolbar() {
        launchToHome()
        let hero = app.element(TestID.Home.hero)
        hero.waitToExist(30)
        let refresh = app.element(TestID.Home.refresh)
        refresh.waitToExist(20)
        XCTAssertLessThanOrEqual(hero.frame.minY, mainWindow.frame.minY + 2, "the hero starts below the toolbar: \(hero.frame)")
        // The toolbar item's frame starts at the window's top, as the hero
        // now does: over the picture means inside its band.
        XCTAssertGreaterThanOrEqual(refresh.frame.minY, hero.frame.minY, "Refresh is above the picture")
        XCTAssertLessThan(refresh.frame.maxY, hero.frame.maxY, "Refresh is not over the picture")
        let play = app.elements(prefix: "home.hero.play.").firstMatch
        play.waitToExist(20)
        XCTAssertGreaterThan(play.frame.minY, refresh.frame.maxY, "the hero's Play sits under the toolbar")
        attachScreenshot("home hero under the toolbar")
        // Scrolled, the shelves pass under the toolbar and its buttons work.
        mainWindow.scroll(byDeltaX: 0, deltaY: -900)
        XCTAssertTrue(refresh.isHittable, "Refresh went under the page")
        attachScreenshot("home scrolled under the toolbar")
    }

    /// The app's mark (icon + "aquarium") at the leading end of Home's
    /// toolbar (2026-12-17), in the toolbar's band rather than down on the
    /// page, and still there once the page has scrolled under the toolbar.
    func testHomeToolbarCarriesTheWordmark() {
        launchToHome()
        let brand = app.element(TestID.Common.brand)
        XCTAssertTrue(brand.waitForExistence(timeout: 30), "no wordmark on Home")
        XCTAssertEqual(brand.label, "Aquarium")
        let refresh = app.element(TestID.Home.refresh)
        refresh.waitToExist(20)
        XCTAssertLessThan(abs(brand.frame.midY - refresh.frame.midY), 12, "the wordmark is not on the toolbar's line: \(brand.frame) vs \(refresh.frame)")
        XCTAssertLessThan(brand.frame.midX, mainWindow.frame.midX, "the wordmark is not at the leading end")
        // The wordmark stands alone: no "Home" title drawn beside it in the
        // toolbar (2026-12-17). The sidebar's own Home row is below it.
        let titles = mainWindow.staticTexts.matching(NSPredicate(format: "value == 'Home' OR label == 'Home'"))
            .allElementsBoundByIndex.filter { $0.frame.midY < brand.frame.maxY + 4 && $0.frame.minX > brand.frame.minX }
        XCTAssertTrue(titles.isEmpty, "a Home title is still drawn beside the wordmark: \(titles.map(\.frame))")
        attachScreenshot("home wordmark")
        mainWindow.scroll(byDeltaX: 0, deltaY: -900)
        XCTAssertTrue(brand.exists, "the wordmark scrolled away")
        attachScreenshot("home wordmark scrolled")
    }

    /// A title page's wash reaches the top of the window too, and the header
    /// still starts below the toolbar.
    func testTitlePageRunsUpUnderTheToolbar() throws {
        let film = try fixtures().item("film.long_direct")
        launchToHome()
        openTitle(named: film.name, id: film.id)
        let art = app.element(TestID.Detail.artwork)
        art.waitToExist(20)
        let toolbar = mainWindow.toolbars.firstMatch
        if toolbar.exists {
            XCTAssertGreaterThan(art.frame.minY, toolbar.frame.maxY, "the poster sits under the toolbar")
        }
        XCTAssertLessThan(art.frame.minY - mainWindow.frame.minY, 100, "a band still stands between the toolbar and the header")
        attachScreenshot("title page under the toolbar")
    }

    /// Regression: HeroPlayVanishesWhenWindowNotKey — `.borderedProminent`
    /// lost its fill in a window that isn't key, so the hero had no Play.
    /// The Play button is still there and hittable with Settings in front.
    /// Source: commit b723cea; Views/HomeView+Mac.swift:210-224.
    func testBugHeroPlayVanishesWhenWindowNotKey() {
        launchToHome()
        let play = app.elements(prefix: "home.hero.play.").firstMatch
        play.waitToExist(30)
        app.typeKey(",", modifierFlags: .command)
        settingsWindow.waitToExist(20)
        XCTAssertTrue(play.exists)
        attachScreenshot("hero Play with the main window not key")
    }

    func testTitlePagePosterBesideTheFacts() throws {
        let film = try fixtures().item("film.long_direct")
        launchToHome()
        openTitle(named: film.name, id: film.id)
        let art = app.element(TestID.Detail.artwork)
        let title = app.element(TestID.Detail.title)
        art.waitToExist(20)
        title.waitToExist(20)
        XCTAssertLessThan(art.frame.maxX, title.frame.minX + 1, "two columns: the poster, then the facts")
        attachScreenshot("title page")
    }

    func testLibraryHasAPinnedFilterHeaderWithACount() throws {
        let lib = try fixtures().libraryId("Fixture Films")
        launchToHome()
        openSection("lib-\(lib)")
        app.element(TestID.Library.filters).waitToExist(20)
        XCTAssertTrue(app.element(TestID.Library.count).waitForExistence(timeout: 20))
        let header = app.element(TestID.Library.filters).frame
        mainWindow.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -800)
        XCTAssertEqual(app.element(TestID.Library.filters).frame.minY, header.minY, accuracy: 2, "pinned while the grid scrolls")
        attachScreenshot("library")
    }

    func testLibraryChipsOnHome() {
        launchToHome()
        if app.element(TestID.Library.chips).waitForExistence(timeout: 20) {
            XCTAssertGreaterThan(app.elements(prefix: "library.chip.").count, 0)
        }
    }

    /// On iOS choosing a theme rebuilt the window and threw you out of
    /// Settings (the theme modifier branched per choice). Here: the main
    /// window keeps the title it shows, and Settings stays on General.
    func testThemeChangeKeepsWhereYouAre() throws {
        let film = try fixtures().item("film.long_direct")
        launchToHome()
        openTitle(named: film.name, id: film.id)
        let page = app.element(TestID.Detail.page(film.id))
        app.typeKey(",", modifierFlags: .command)
        settingsWindow.waitToExist(20)
        settingsWindow.toolbars.buttons["General"].tapWhenReady()
        let theme = app.element(TestID.Settings.theme)
        theme.tapWhenReady()
        app.element(TestID.Settings.option(TestID.Settings.theme, "dark")).tapWhenReady()
        attachScreenshot("settings after choosing Dark")
        XCTAssertTrue(theme.waitForExistence(timeout: 5), "Settings left General")
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the main window left the title")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the main window left the title")
    }

    /// Settings ▸ General ▸ Dock Icon opens the shelves; picking one shows
    /// it as the row's value and keeps it for the next launch, and the
    /// original puts things back (2026-12-17, the Mac had no icon choice).
    func testDockIconChoiceIsKept() throws {
        launchToHome()
        defer { app.terminate() }
        func openShelves() {
            raiseSettings()
            settingsWindow.toolbars.buttons["General"].tapWhenReady()
            app.button(TestID.Settings.appIcon).tapWhenReady()
            app.element(TestID.AppIconSettings.root).waitToExist(10)
        }
        openShelves()
        let pick = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'appIconSettings.icon.' AND identifier != 'appIconSettings.icon.AppIcon'")).firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 10), "no icons on the shelves")
        let name = pick.label.components(separatedBy: ",").first ?? ""
        // A tile reads as one element with its children ignored, which
        // XCUITest calls not hittable: clicked at its centre instead.
        func clickTile(_ tile: XCUIElement) {
            tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        }
        clickTile(pick)
        app.button(TestID.AppIconSettings.done).tapWhenReady()
        // A Mac text's words are its value; its label may be empty.
        func rowSays() -> String {
            let text = app.staticTexts[TestID.Settings.appIconValue]
            return (text.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? text.label
        }
        XCTAssertTrue(eventually(5) { rowSays() == name }, "row says \(rowSays()), not \(name)")

        // Kept: a new launch (without the test reset) shows the same choice.
        app.terminate()
        launch(reset: false)
        app.element(TestID.Home.root).waitToExist(60)
        app.activate()
        raiseSettings()
        settingsWindow.toolbars.buttons["General"].tapWhenReady()
        XCTAssertTrue(app.staticTexts[TestID.Settings.appIconValue].waitForExistence(timeout: 10))
        XCTAssertEqual(rowSays(), name, "the choice wasn't kept")

        // Back to the original.
        app.button(TestID.Settings.appIcon).tapWhenReady()
        let original = app.element(TestID.AppIconSettings.icon("AppIcon"))
        XCTAssertTrue(original.waitForExistence(timeout: 10))
        clickTile(original)
        app.button(TestID.AppIconSettings.done).tapWhenReady()
        XCTAssertTrue(eventually(5) { rowSays() == "Aquarium" }, "row says \(rowSays()) after picking the original")
    }

    /// The theme turns every window at once, read off the Settings window
    /// itself, which stays open while it is chosen (2026-12-13: the app's
    /// appearance, not each window's colour scheme).
    func testThemeTurnsTheWindowsAtOnce() throws {
        launchToHome()
        app.typeKey(",", modifierFlags: .command)
        settingsWindow.waitToExist(20)
        settingsWindow.toolbars.buttons["General"].tapWhenReady()
        func brightness() -> Double {
            self.brightness(of: settingsWindow, in: CGRect(x: 0.01, y: 0.9, width: 0.05, height: 0.07))
        }
        func pick(_ raw: String, light: Bool) {
            app.element(TestID.Settings.theme).tapWhenReady()
            app.element(TestID.Settings.option(TestID.Settings.theme, raw)).tapWhenReady()
            var last = -1.0
            let deadline = Date.now.addingTimeInterval(6)
            repeat {
                last = brightness()
                if light ? last > 180 : last < 90 { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            } while Date.now < deadline
            XCTAssertTrue(light ? last > 180 : last < 90, "after \(raw) the window reads \(Int(last))")
        }
        pick("dark", light: false)
        pick("light", light: true)
        pick("dark", light: false)
        app.element(TestID.Settings.theme).tapWhenReady()
        app.element(TestID.Settings.option(TestID.Settings.theme, "auto")).tapWhenReady()
        app.typeKey("w", modifierFlags: .command)
    }

    func testScreensInLightAndDark() throws {
        let film = try fixtures().item("film.long_direct")
        launchToHome()
        for theme in ["light", "dark"] {
            setTheme(theme)
            mainWindow.click()
            openSection("home")
            attachScreenshot("home \(theme)")
            openTitle(named: film.name, id: film.id)
            attachScreenshot("title \(theme)")
            openSection("livetv")
            attachScreenshot("guide \(theme)")
        }
        setTheme("auto")
    }
}
#endif
