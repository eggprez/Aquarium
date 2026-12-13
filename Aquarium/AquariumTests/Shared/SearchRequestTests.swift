//  What a search costs the server. Every term once drew five music requests
//  at once, and a server answered each with "Search provider Database
//  failed" (2026-12-13). Now: nothing for one letter, and the music half of
//  a search is one `/Items` request for every kind, then `/Artists`.

import XCTest
@testable import Aquarium

@MainActor
final class SearchRequestTests: XCTestCase {
    override func setUp() async throws { ClientStub.install() }
    override func tearDown() async throws { ClientStub.remove() }

    func testOneLetterIsNotASearch() {
        XCTAssertFalse(JellyfinClient.isSearchable(""))
        XCTAssertFalse(JellyfinClient.isSearchable("H"))
        XCTAssertFalse(JellyfinClient.isSearchable(" H "))
        XCTAssertTrue(JellyfinClient.isSearchable("Ha"))
        XCTAssertTrue(JellyfinClient.isSearchable("American dad"))
    }

    func testMusicSearchIsTwoRequestsNotFive() async throws {
        StubURLProtocol.stub("/Items", json: """
        {"Items":[
          {"Id":"al","Name":"Abbey Road","Type":"MusicAlbum"},
          {"Id":"s2","Name":"Something","Type":"Audio"},
          {"Id":"s1","Name":"Come Together","Type":"Audio"},
          {"Id":"b","Name":"A Book","Type":"AudioBook"},
          {"Id":"p","Name":"Mix","Type":"Playlist","MediaType":"Audio"},
          {"Id":"v","Name":"Clips","Type":"Playlist","MediaType":"Video"}
        ],"TotalRecordCount":6}
        """)
        StubURLProtocol.stub("/Artists", json: #"{"Items":[{"Id":"ar","Name":"The Beatles","Type":"MusicArtist"}],"TotalRecordCount":1}"#)

        let found = try await JellyfinClient.shared.searchMusic("be", limit: 12)

        // The host app makes requests of its own (Home's rows); only the
        // ones carrying this search's term are this search's.
        func term(_ url: URL) -> String? {
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "searchTerm" || $0.name == "SearchTerm" }?.value
        }
        let asked = StubURLProtocol.requests.compactMap(\.url).filter { term($0) == "be" }
        let items = asked.filter { $0.path == "/Items" }
        XCTAssertEqual(items.count, 1, "one /Items request for every kind")
        XCTAssertEqual(asked.filter { $0.path == "/Artists" }.count, 1)
        let types = items.first.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?
            .first { $0.name == "IncludeItemTypes" }?.value
        XCTAssertEqual(types, JellyfinClient.musicSearchTypes)

        XCTAssertEqual(found.artists.map(\.Id), ["ar"])
        XCTAssertEqual(found.albums.map(\.Id), ["al"])
        XCTAssertEqual(found.songs.map(\.Id), ["s1", "s2"], "songs read by title")
        XCTAssertEqual(found.audiobooks.map(\.Id), ["b"])
        XCTAssertEqual(found.playlists.map(\.Id), ["p"], "a video playlist is not music")
    }

    func testEachKindIsCappedAtTheLimit() {
        var items: [BaseItem] = []
        for i in 0..<10 {
            var song = BaseItem()
            song.Id = "s\(i)"
            song.Name = "Song \(i)"
            song.type = "Audio"
            items.append(song)
        }
        let found = JellyfinClient.musicSearchResults(items, artists: [], limit: 3)
        XCTAssertEqual(found.songs.count, 3)
        XCTAssertTrue(found.albums.isEmpty)
    }
}
