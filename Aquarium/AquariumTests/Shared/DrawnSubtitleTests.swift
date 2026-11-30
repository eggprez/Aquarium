//  Text subtitles on Apple's player are drawn by the app
//  (`PlayerModel+DrawnSubtitles`, 2026-11-29).
//
//  As tracks of the server's HLS stream they came up ten seconds late on
//  every fMP4 stream — Jellyfin maps its WebVTT ten seconds on while those
//  segments start at zero — and every pick was a new stream, which a quality
//  or sound change made at the same moment could trip over. Drawn from the
//  subtitle's own file off the player's clock, neither can happen: these
//  check which subtitles are drawn, that the stream is asked for without
//  them, and that such a pick is not counted as reopening anything.

import XCTest
@testable import Aquarium

final class DrawnSubtitleTests: XCTestCase {
    private func subtitle(_ index: Int, _ codec: String, external: Bool = false) -> MediaStream {
        MediaStream(Index: index, type: "Subtitle", Codec: codec, IsExternal: external)
    }

    private var source: MediaSource {
        MediaSource(Container: "mkv", MediaStreams: [
            MediaStream(Index: 0, type: "Video", Codec: "hevc"),
            MediaStream(Index: 1, type: "Audio", Codec: "eac3"),
            subtitle(2, "subrip"), subtitle(3, "ass"), subtitle(4, "PGSSUB"),
            subtitle(5, "webvtt", external: true), subtitle(6, "mov_text"),
        ], DefaultAudioStreamIndex: 1)
    }

    func testTextSubtitlesAreDrawnOnApplesPlayer() {
        for codec in ["subrip", "srt", "webvtt", "mov_text", "SUBRIP"] {
            XCTAssertTrue(PlayerModel.appDraws(subtitle(2, codec), engine: .apple, live: false, onAirPlay: false), codec)
        }
    }

    /// Picture subtitles have no words to draw, and ASS keeps its styling by
    /// going to mpv or being painted in.
    func testPictureAndStyledSubtitlesAreNotDrawn() {
        for codec in ["pgssub", "PGSSUB", "dvdsub", "dvbsub", "vobsub", "ass", "ssa"] {
            XCTAssertFalse(PlayerModel.appDraws(subtitle(2, codec), engine: .apple, live: false, onAirPlay: false), codec)
        }
    }

    /// mpv draws its own; a channel has no file to fetch; and nothing the
    /// app draws reaches an AirPlay screen.
    func testNotDrawnOnMPVLiveOrAirPlay() {
        let text = subtitle(2, "subrip")
        XCTAssertFalse(PlayerModel.appDraws(text, engine: .mpv, live: false, onAirPlay: false))
        XCTAssertFalse(PlayerModel.appDraws(text, engine: .apple, live: true, onAirPlay: false))
        XCTAssertFalse(PlayerModel.appDraws(text, engine: .apple, live: false, onAirPlay: true))
        XCTAssertFalse(PlayerModel.appDraws(MediaStream(type: "Subtitle", Codec: "subrip"), engine: .apple, live: false, onAirPlay: false),
                       "no index, no file to ask for")
    }

    /// The stream is asked for with no subtitle (-1, so the server doesn't
    /// pick one of its own either) when the app draws the one chosen: this
    /// is what keeps the ten-second-late manifest track out of it.
    func testTheStreamIsAskedForWithoutADrawnSubtitle() {
        func asked(_ index: Int?, engine: PlaybackEngineKind = .apple, live: Bool = false, airPlay: Bool = false,
                   refused: Set<Int> = []) -> Int? {
            PlayerModel.subtitleForStream(index, in: source, engine: engine, live: live, onAirPlay: airPlay, refused: refused)
        }
        XCTAssertEqual(asked(2), -1)
        XCTAssertEqual(asked(5), -1, "a sidecar file too")
        XCTAssertEqual(asked(6), -1)
        XCTAssertEqual(asked(3), 3, "ASS stays the server's or mpv's")
        XCTAssertEqual(asked(4), 4, "a picture subtitle is painted in")
        XCTAssertEqual(asked(-1), -1)
        XCTAssertNil(asked(nil))
        XCTAssertEqual(asked(2, engine: .mpv), 2)
        XCTAssertEqual(asked(2, airPlay: true), 2, "on AirPlay it rides in the stream")
        XCTAssertEqual(asked(2, refused: [2]), 2, "the server gave no file for it")
        XCTAssertEqual(asked(9), 9, "not in the list: left as asked")
        XCTAssertEqual(PlayerModel.subtitleForStream(2, in: nil, engine: .apple, live: false, onAirPlay: false), 2)
    }

    func testADrawnSubtitleReopensNothing() {
        let drawn = TrackOption(serverIndex: 2, avIndex: nil, label: "English", language: "eng", isForced: false,
                                drawnByApp: true)
        let painted = TrackOption(serverIndex: 4, avIndex: nil, label: "Deutsch", language: "ger", isForced: false)
        XCTAssertFalse(drawn.reopensStream)
        XCTAssertTrue(painted.reopensStream)
        XCTAssertNil(PlayerModel.subtitleReopenNote([drawn], isLocal: false))
        XCTAssertNotNil(PlayerModel.subtitleReopenNote([drawn, painted], isLocal: false))
    }

    /// The file as the server hands it over, bytes and all: a byte-order
    /// mark, Windows line ends.
    func testTheServersFileIsReadFromItsBytes() {
        let file = "\u{FEFF}1\r\n00:00:05,000 --> 00:00:08,000\r\nEnglish 00:00:05\r\n\r\n2\r\n00:00:10,000 --> 00:00:13,000\r\n<i>English</i> 00:00:10\r\n"
        let cues = SubtitleCues.read(Data(file.utf8), isASS: false)
        XCTAssertEqual(cues.count, 2)
        XCTAssertNil(SubtitleCues.text(in: cues, at: 4.9))
        XCTAssertEqual(SubtitleCues.text(in: cues, at: 5.0), "English 00:00:05")
        XCTAssertEqual(SubtitleCues.text(in: cues, at: 7.9), "English 00:00:05")
        XCTAssertNil(SubtitleCues.text(in: cues, at: 8.5))
        XCTAssertEqual(SubtitleCues.text(in: cues, at: 10.2), "English 00:00:10")
        XCTAssertTrue(SubtitleCues.read(Data("<html>500</html>".utf8), isASS: false).isEmpty, "an error page is no subtitle")
    }
}

/// The model's side: what is on, what the menu ticks, and that a new title
/// starts without the last one's lines.
@MainActor
final class DrawnSubtitleModelTests: XCTestCase {
    private var player: PlayerModel { .shared }

    override func tearDown() async throws {
        player.endDrawnSubtitle()
        player.pictureIsOnAirPlay = false
    }

    func testLinesArePickedForTheTitleTheyBelongTo() {
        player.drawnSubtitle = DrawnSubtitle(itemId: "another title", index: 2, cues: [SubtitleCue(start: 0, end: 9_999, text: "stale")])
        XCTAssertNil(player.currentDrawnSubtitle, "another title's subtitle is not this one's")
        XCTAssertNil(player.appDrawnSubtitleText())
        player.endDrawnSubtitle()
        XCTAssertNil(player.drawnSubtitle)
    }
}
