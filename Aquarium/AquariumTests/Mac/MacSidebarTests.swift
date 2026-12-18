//  The Mac sidebar: its groups and their order (which ⌘1…⌘9 follow), the
//  row menus, the re-click rule, the Downloads badge, and the sections and
//  symbols a Mac shows.

#if os(macOS)
import XCTest
@testable import Aquarium

@MainActor
final class MacSidebarTests: MacUnitTestCase {
    private let films = MacFixture.library("f", name: "Films", type: "movies")
    private let shows = MacFixture.library("s", name: "Shows", type: "tvshows")
    private let home = MacFixture.library("h", name: "Home Videos", type: "homevideos")

    // MARK: Groups

    func testGroupsAreTopLibrariesLiveYou() {
        let groups = MacSidebarGroup.grouped([.home, films, .favorites, .liveTV, shows, .downloads, .collections])
        XCTAssertEqual(groups.map(\.title), [nil, "Libraries", "Live", "You"])
        XCTAssertEqual(groups[0].sections, [.home])
        XCTAssertEqual(groups[1].sections, [films, shows, .collections])
        XCTAssertEqual(groups[2].sections, [.liveTV])
        XCTAssertEqual(groups[3].sections, [.favorites, .downloads])
    }

    func testRequestsSitsWithWhatIsYours() {
        let groups = MacSidebarGroup.grouped([.home, films, .favorites, .requests, .downloads])
        XCTAssertEqual(groups.last?.sections, [.favorites, .requests, .downloads])
        XCTAssertNil(MacSidebarRows.windowRoute(for: .requests))
    }

    func testEmptyGroupsAreDropped() {
        let groups = MacSidebarGroup.grouped([.home, films])
        XCTAssertEqual(groups.map(\.title), [nil, "Libraries"])
    }

    func testSettingsAndMoreNeverGetARow() {
        let groups = MacSidebarGroup.grouped([.home, .settings, .more, films])
        XCTAssertFalse(groups.flatMap(\.sections).contains(.settings))
        XCTAssertFalse(groups.flatMap(\.sections).contains(.more))
    }

    func testGroupIdsAreStableAndUnique() {
        let ids = MacSidebarGroup.grouped([.home, films, .liveTV, .downloads]).map(\.id)
        XCTAssertEqual(ids, ["top", "Libraries", "Live", "You"])
    }

    /// Regression: CmdNumberOutOfSidebarOrder. ⌘1…⌘9 followed
    /// `app.sections`, which an iPhone's synced tab order can shuffle: with
    /// Live TV first there, ⌘2 opened Live TV while the sidebar's second row
    /// was a library. Source: commit 9c6fb8c; Views/MacCommands.swift:112-116.
    func testBugCmdNumberOutOfSidebarOrder() {
        let shuffled: [AppSection] = [.home, .liveTV, .downloads, films, .favorites, shows]
        let order = MacCommands.sidebarOrder(shuffled)
        XCTAssertEqual(order, [.home, films, shows, .liveTV, .downloads, .favorites],
                       "grouped under their headings; within a group, the sections' own order")
        XCTAssertEqual(order[1], films, "⌘2 is the second row the sidebar draws")
    }

    func testSidebarOrderLeavesSearchOut() {
        XCTAssertFalse(MacCommands.sidebarOrder([.home, .search, films]).contains(.search),
                       "Search is the field above the rows, never a numbered row")
    }

    // MARK: Row menus

    func testOpenInNewWindowOnlyForLibrariesFavoritesCollections() {
        XCTAssertEqual(MacSidebarRows.windowRoute(for: films), .library(id: "f", name: "Films", collectionType: "movies"))
        XCTAssertEqual(MacSidebarRows.windowRoute(for: .favorites), .section(.favorites))
        XCTAssertEqual(MacSidebarRows.windowRoute(for: .libraries), .section(.libraries))
        XCTAssertEqual(MacSidebarRows.windowRoute(for: .collections), .section(.collections))
        for none: AppSection in [.home, .liveTV, .downloads, .search] {
            XCTAssertNil(MacSidebarRows.windowRoute(for: none), "\(none.id) has no window of its own")
        }
    }

    // MARK: Re-click

    func testClickThatMovedTheSelectionIsNotAReclick() {
        var rule = SidebarClickRule()
        let now = Date()
        rule.selectionMoved(to: "lib-f", at: now)
        XCTAssertFalse(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(0.1)))
    }

    /// Regression: SidebarSlowClickResetsSection. A click held longer than
    /// 0.4 s on a row it was selecting counted as a re-click and threw away
    /// the pages it had come back for. Source: commit 6704c21 (first 9c6fb8c);
    /// Views/MacSidebar.swift.
    func testBugSidebarSlowClickResetsSection() {
        var rule = SidebarClickRule()
        let now = Date()
        rule.selectionMoved(to: "lib-f", at: now)
        XCTAssertFalse(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(1.5)),
                       "an unhurried 1.5 s press still ends the click that selected the row")
    }

    /// Regression: SidebarReclickOrderDependent. The rule assumed the list's
    /// selection always arrives before the row's tap. When the tap came
    /// first, the selection change after it was left waiting for a tap, and
    /// swallowed the real re-click that followed. Source: Views/MacSidebar.swift
    /// (`SidebarClickRule`).
    func testBugTapBeforeSelectionStillPairs() {
        var rule = SidebarClickRule()
        let now = Date()
        XCTAssertFalse(rule.tapped("lib-f", isShown: false, at: now), "the selecting click's tap")
        rule.selectionMoved(to: "lib-f", at: now.addingTimeInterval(0.05))
        XCTAssertTrue(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(1)),
                      "the next click on the selected row is a re-click")
    }

    func testTapLongAfterAnArrowKeyMoveIsAReclick() {
        var rule = SidebarClickRule()
        let now = Date()
        rule.selectionMoved(to: "lib-f", at: now.addingTimeInterval(-30))
        XCTAssertTrue(rule.tapped("lib-f", isShown: true, at: now))
    }

    func testSecondTapOnSelectedRowIsAReclick() {
        var rule = SidebarClickRule()
        let now = Date()
        rule.selectionMoved(to: "lib-f", at: now)
        XCTAssertFalse(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(0.1)))
        XCTAssertTrue(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(1)))
        XCTAssertTrue(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(2)))
    }

    func testSelectionMovedElsewhereDoesNotSwallowAReclick() {
        var rule = SidebarClickRule()
        let now = Date()
        rule.selectionMoved(to: "favorites", at: now)
        XCTAssertTrue(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(0.1)))
    }

    func testStaleTapDoesNotPairWithALaterArrowKeyMove() {
        var rule = SidebarClickRule()
        let now = Date()
        _ = rule.tapped("lib-f", isShown: false, at: now.addingTimeInterval(-60))
        rule.selectionMoved(to: "lib-f", at: now)
        XCTAssertFalse(rule.tapped("lib-f", isShown: true, at: now.addingTimeInterval(0.1)),
                       "the selection waits for its own click's tap")
    }

    // MARK: Badge

    func testDownloadsBadgeIsTheTransferCount() {
        XCTAssertEqual(MacSidebarRows.badge(for: .downloads, transfersToFinish: 3), 3)
        XCTAssertEqual(MacSidebarRows.badge(for: .downloads, transfersToFinish: 0), 0)
        XCTAssertEqual(MacSidebarRows.badge(for: .home, transfersToFinish: 3), 0)
        XCTAssertEqual(MacSidebarRows.badge(for: films, transfersToFinish: 3), 0)
    }

    // MARK: Section symbols on the Mac

    func testMacSymbols() {
        XCTAssertEqual(AppSection.books.symbol, "headphones")
        XCTAssertEqual(AppSection.libraries.symbol, "rectangle.stack")
        XCTAssertEqual(AppSection.liveTV.symbol, "play.tv")
        XCTAssertEqual(home.symbol, "video")
        XCTAssertEqual(MacFixture.library("m", name: "MV", type: "musicvideos").symbol, "music.note.tv")
        XCTAssertEqual(films.symbol, "film")
        XCTAssertEqual(shows.symbol, "tv")
        XCTAssertEqual(MacFixture.library("x", name: "X", type: nil).symbol, "folder")
    }

    func testSectionIdsMatchTheTestIDCatalogue() {
        XCTAssertEqual(TestID.Sidebar.row(films.id), "sidebar.row.lib-f")
        XCTAssertEqual(TestID.MacMenu.section(AppSection.liveTV.id), "macMenu.view.section.livetv")
    }

    // MARK: Sections

    func testMacSidebarHasNoSettingsOrSearchRow() {
        let sections = AppModel.shared.sections
        XCTAssertFalse(sections.contains(.settings), "a Mac keeps Settings in its own window")
        XCTAssertFalse(sections.contains(.search), "a Mac's search is the sidebar field")
        XCTAssertFalse(sections.contains(.more))
    }

    /// Music and Audiobooks are sections on the Mac since 2026-12-17, in
    /// the Libraries group as on the iPad — not with Home, Live or You.
    func testMusicAndAudiobooksGroupWithTheLibraries() {
        let groups = MacSidebarGroup.grouped([.home, .music, .books, films, .liveTV, .favorites, .downloads])
        let libraries = groups.first { $0.title == "Libraries" }
        XCTAssertEqual(libraries?.sections, [.music, .books, films])
        for group in groups where group.title != "Libraries" {
            XCTAssertFalse(group.sections.contains(.music), "Music in \(group.title ?? "top")")
            XCTAssertFalse(group.sections.contains(.books), "Audiobooks in \(group.title ?? "top")")
        }
    }
}
#endif
