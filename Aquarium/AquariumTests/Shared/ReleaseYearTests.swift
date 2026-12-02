//  The year an item came out (`BaseItem.releaseYear`), and that it reaches
//  the item page's line of facts and the player's Info card for every kind of
//  item — an episode, a season, a song too, which often carry a premiere date
//  but no production year. The Info card used to leave an episode's year off.

import XCTest
@testable import Aquarium

@MainActor
final class ReleaseYearTests: XCTestCase {
    private func item(_ json: String) -> BaseItem {
        try! JSONDecoder().decode(BaseItem.self, from: Data(json.utf8))
    }

    func testProductionYearComesFirst() {
        let film = item(#"{"Id":"f","Type":"Movie","ProductionYear":1999,"PremiereDate":"2001-05-04T00:00:00.0000000Z"}"#)
        XCTAssertEqual(film.releaseYear, 1999)
    }

    func testPremiereDateStandsInForEveryKindOfItem() {
        for type in ["Episode", "Season", "Series", "Audio", "MusicAlbum", "AudioBook", "MusicVideo", "Movie", "BoxSet"] {
            let it = item(#"{"Id":"x","Type":"\#(type)","PremiereDate":"2008-01-20T00:00:00.0000000Z"}"#)
            XCTAssertEqual(it.releaseYear, 2008, type)
        }
    }

    /// Midnight UTC on New Year's Day is still that year, wherever the
    /// device is: the year is read off the text, not through a calendar.
    func testNewYearsDayPremiereKeepsItsYear() {
        let it = item(#"{"Id":"x","Type":"Episode","PremiereDate":"2010-01-01T00:00:00.0000000Z"}"#)
        XCTAssertEqual(it.releaseYear, 2010)
    }

    func testNoYearWithoutEither() {
        XCTAssertNil(item(#"{"Id":"x","Type":"Episode"}"#).releaseYear)
        XCTAssertNil(item(#"{"Id":"x","Type":"Episode","PremiereDate":""}"#).releaseYear)
        XCTAssertNil(item(#"{"Id":"x","Type":"Episode","ProductionYear":0}"#).releaseYear)
    }

    /// The line under a card and the item page's facts carry an episode's year.
    func testCardLineCarriesAnEpisodesYear() {
        let episode = item(#"{"Id":"e","Type":"Episode","IndexNumber":3,"ParentIndexNumber":2,"PremiereDate":"2012-09-30T00:00:00.0000000Z","RunTimeTicks":26400000000}"#)
        XCTAssertEqual(Format.itemSubtitle(episode), "2012 · 44m")
    }

    /// The player's Info card: an episode with its season and number used to
    /// show no year at all.
    func testInfoCardCarriesAnEpisodesYear() {
        let episode = item(#"{"Id":"e","Type":"Episode","SeriesName":"Show","IndexNumber":3,"ParentIndexNumber":2,"ProductionYear":2012,"RunTimeTicks":26400000000}"#)
        XCTAssertEqual(InfoTab.facts(episode), "2012  ·  44m")
        let song = item(#"{"Id":"s","Type":"Audio","PremiereDate":"1977-06-01T00:00:00.0000000Z"}"#)
        XCTAssertEqual(InfoTab.facts(song), "1977")
    }

    #if os(iOS)
    /// The album page is iPhone and iPad only.
    func testAlbumPageCarriesTheYearFromAPremiereDate() {
        let album = item(#"{"Id":"a","Type":"MusicAlbum","Genres":["Rock"],"PremiereDate":"1973-03-01T00:00:00.0000000Z"}"#)
        XCTAssertEqual(AlbumDetailView.facts(album), ["Rock", "1973"])
    }
    #endif
}
