//  Continue Watching's two Settings switches: movies and TV shows hidden
//  apart (`HomeRows.continueWatching`), and the old single switch carried
//  over to both (`Preferences.hidesContinueKind`).

import XCTest
@testable import Aquarium

final class ContinueWatchingSplitTests: XCTestCase {
    private func item(_ id: String, _ type: String) -> BaseItem {
        try! JSONDecoder().decode(BaseItem.self, from: Data("{\"Id\": \"\(id)\", \"Type\": \"\(type)\"}".utf8))
    }

    private var row: [BaseItem] {
        [item("film", "Movie"), item("ep", "Episode"), item("clip", "Video"), item("ep2", "Episode")]
    }

    private func ids(_ items: [BaseItem]) -> [String] { items.map(\.Id) }

    func testNothingHiddenKeepsTheRowAsItCame() {
        XCTAssertEqual(ids(HomeRows.continueWatching(row, hidingMovies: false, hidingShows: false)),
                       ["film", "ep", "clip", "ep2"])
    }

    func testHidingShowsLeavesEverythingButEpisodes() {
        XCTAssertEqual(ids(HomeRows.continueWatching(row, hidingMovies: false, hidingShows: true)), ["film", "clip"])
    }

    func testHidingMoviesLeavesOnlyEpisodesInOrder() {
        XCTAssertEqual(ids(HomeRows.continueWatching(row, hidingMovies: true, hidingShows: false)), ["ep", "ep2"])
    }

    func testHidingBothEmptiesTheRow() {
        XCTAssertTrue(HomeRows.continueWatching(row, hidingMovies: true, hidingShows: true).isEmpty)
    }

    // MARK: The upgrade from one switch

    private var defaults: UserDefaults!
    private let suite = "ContinueWatchingSplitTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testAFreshInstallHidesNeither() {
        XCTAssertFalse(Preferences.hidesContinueKind("home_hide_continue_movies", in: defaults))
        XCTAssertFalse(Preferences.hidesContinueKind("home_hide_continue_shows", in: defaults))
    }

    func testTheOldSwitchOnHidesBoth() {
        defaults.set(true, forKey: Preferences.legacyHideContinueWatchingKey)
        XCTAssertTrue(Preferences.hidesContinueKind("home_hide_continue_movies", in: defaults))
        XCTAssertTrue(Preferences.hidesContinueKind("home_hide_continue_shows", in: defaults))
    }

    func testANewSwitchSetOverridesTheOldOne() {
        defaults.set(true, forKey: Preferences.legacyHideContinueWatchingKey)
        defaults.set(false, forKey: "home_hide_continue_movies")
        XCTAssertFalse(Preferences.hidesContinueKind("home_hide_continue_movies", in: defaults))
        XCTAssertTrue(Preferences.hidesContinueKind("home_hide_continue_shows", in: defaults), "the other keeps the old answer")
    }
}
