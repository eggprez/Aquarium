//  The episode numbers a feed writes, in the shapes they come in — see
//  `XMLTVParser.parseEpisodeNumber` and `BaseItem.programmeEpisodeLine`.

import XCTest
@testable import Aquarium

final class XMLTVEpisodeNumberTests: XCTestCase {
    private func parse(_ text: String, _ system: String?) -> (Int?, Int)? {
        XMLTVParser.parseEpisodeNumber(text, system: system).map { ($0.season, $0.episode) }
    }

    func testXMLTVNSIsZeroBasedAndMayBePartial() {
        XCTAssertTrue(parse("4.11.", "xmltv_ns")! == (5, 12))
        XCTAssertTrue(parse(" . 3 . ", "xmltv_ns")! == (nil, 4))
        XCTAssertTrue(parse("0.0.0/2", "xmltv_ns")! == (1, 1))
        XCTAssertNil(parse("4..", "xmltv_ns"))
    }

    func testOnscreenShapes() {
        XCTAssertTrue(parse("S05E12", "onscreen")! == (5, 12))
        XCTAssertTrue(parse("S5 E12", "onscreen")! == (5, 12))
        XCTAssertTrue(parse("5x12", "onscreen")! == (5, 12))
        XCTAssertTrue(parse("Ep. 7", "onscreen")! == (nil, 7))
        XCTAssertNil(parse("EP24A1234", "dd_progid"))
    }

    /// A guide is a file from anywhere, read at every launch. The largest
    /// integer there is, plus the one `xmltv_ns` adds, stopped the app each
    /// time it opened (found 2026-12-23).
    func testNumbersNoEpisodeHasAreNotRead() {
        XCTAssertNil(parse("0.\(Int.max).", "xmltv_ns"), "this one stopped the app")
        XCTAssertNil(parse("0.100001.", "xmltv_ns"))
        XCTAssertNil(parse("0.-3.", "xmltv_ns"))
        XCTAssertTrue(parse("\(Int.max).4.", "xmltv_ns")! == (nil, 5), "a season like that is no season; the episode stands")
        XCTAssertTrue(parse("-1.4.", "xmltv_ns")! == (nil, 5))
        XCTAssertTrue(parse("99999.100000.", "xmltv_ns")! == (100_000, 100_001), "the largest believed")
        XCTAssertNil(parse("S1E99999999999", "onscreen"))
        XCTAssertNil(parse("5x100001", "onscreen"))
        XCTAssertNil(parse("Ep. 9223372036854775807", "onscreen"))
        XCTAssertNil(parse("S1E99999999999999999999999999", "onscreen"), "too long to be a number at all")
    }

    func testLineUnderTheTitle() {
        var item = BaseItem()
        XCTAssertNil(item.programmeEpisodeLine)
        item.IndexNumber = 12
        XCTAssertEqual(item.programmeEpisodeLine, "Episode 12")
        item.ParentIndexNumber = 5
        XCTAssertEqual(item.programmeEpisodeLine, "S5 E12")
        XCTAssertNil(item.programmeEpisodeName)
        item.EpisodeTitle = "Reunion"
        XCTAssertEqual(item.programmeEpisodeLine, "Reunion")
        // The Up Next tab shows both: which episode, and what it is called.
        XCTAssertEqual(item.programmeEpisodeNumber, "S5 E12")
        XCTAssertEqual(item.programmeEpisodeName, "Reunion")
        item.EpisodeTitle = " "
        XCTAssertEqual(item.programmeEpisodeLine, "S5 E12")
    }
}
