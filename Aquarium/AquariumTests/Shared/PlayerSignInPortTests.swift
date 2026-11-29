//  Player and sign-in fixes from the 2026-11-03 seven-device QA pass that
//  reached main late (ported 2026-11-28): chapters from the server, shorter
//  subtitle rows with one "reopens" note, one set of words for how a stream
//  arrives, quality ladders without upscales, and an ended sign-in that says
//  whose it was.

import XCTest
@testable import Aquarium

final class PlayerSignInPortTests: XCTestCase {
    private func source(width: Int?, height: Int?) -> MediaSource {
        var video = MediaStream(Index: 0, type: "Video", Codec: "h264")
        video.Width = width
        video.Height = height
        return MediaSource(Container: "mkv", MediaStreams: [video, MediaStream(Index: 1, type: "Audio", Codec: "aac")],
                           DefaultAudioStreamIndex: 1)
    }

    // MARK: Chapters

    func testServerChaptersBecomeThePlayersWithNames() throws {
        let listed = [ChapterInfo(Name: "Opening", StartPositionTicks: 0),
                      ChapterInfo(Name: " ", StartPositionTicks: 600_000_000),
                      ChapterInfo(Name: nil, StartPositionTicks: 1_200_000_000)]
        let chapters = try XCTUnwrap(PlayerModel.chapters(fromServer: listed))
        XCTAssertEqual(chapters.map(\.title), ["Opening", "Chapter 2", "Chapter 3"])
        XCTAssertEqual(chapters.map(\.start), [0, 60, 120])
        XCTAssertEqual(chapters.map(\.id), [0, 1, 2])
    }

    func testOneChapterOrNoneIsNoList() {
        XCTAssertNil(PlayerModel.chapters(fromServer: nil))
        XCTAssertNil(PlayerModel.chapters(fromServer: []))
        XCTAssertNil(PlayerModel.chapters(fromServer: [ChapterInfo(Name: "Whole film", StartPositionTicks: 0)]))
    }

    // MARK: Subtitle rows

    func testSubtitleNamesLoseCodecAndExternal() {
        XCTAssertEqual(MediaStream.subtitleName("English - Hearing Impaired - SUBRIP - External"), "English · Hearing Impaired")
        XCTAssertEqual(MediaStream.subtitleName("Français - PGSSUB"), "Français")
        XCTAssertEqual(MediaStream.subtitleName("English · Forced"), "English · Forced")
        // Nothing left would be no name at all.
        XCTAssertEqual(MediaStream.subtitleName("SRT - External"), "SRT - External")
    }

    func testAFileTheEngineAddsReopensNothing() {
        let inStream = TrackOption(serverIndex: 3, avIndex: 1, label: "English", language: "eng", isForced: false)
        let burned = TrackOption(serverIndex: 4, avIndex: nil, label: "Deutsch", language: "ger", isForced: false)
        let sidecar = TrackOption(serverIndex: 5, avIndex: nil, label: "Español", language: "spa", isForced: false,
                                  addedAsFile: true)
        XCTAssertFalse(inStream.reopensStream)
        XCTAssertTrue(burned.reopensStream)
        XCTAssertFalse(sidecar.reopensStream)
        XCTAssertTrue(sidecar.needsNewStream, "still not in the stream; only the cost differs")
    }

    func testReopenNoteIsSaidOnceAndOnlyWhenTrue() {
        let inStream = TrackOption(serverIndex: 3, avIndex: 1, label: "English", language: "eng", isForced: false)
        let burned = TrackOption(serverIndex: 4, avIndex: nil, label: "Deutsch", language: "ger", isForced: false)
        XCTAssertNil(PlayerModel.subtitleReopenNote([inStream], isLocal: false))
        XCTAssertNotNil(PlayerModel.subtitleReopenNote([inStream, burned], isLocal: false))
        // A download asks before it streams.
        XCTAssertNil(PlayerModel.subtitleReopenNote([inStream, burned], isLocal: true))
    }

    // MARK: How the stream arrives

    func testDeliveryWords() {
        XCTAssertEqual(PlayerModel.deliveryWords(transcoding: false, bitrate: nil, rewrapping: false), "Direct")
        XCTAssertEqual(PlayerModel.deliveryWords(transcoding: true, bitrate: nil, rewrapping: true), "Original, rewrapped")
        XCTAssertEqual(PlayerModel.deliveryWords(transcoding: true, bitrate: nil, rewrapping: false), "Original, transcoding")
        XCTAssertEqual(PlayerModel.deliveryWords(transcoding: true, bitrate: 5_000_000, rewrapping: false), "720p, transcoding")
    }

    func testRewrappingIsReadFromTheTranscodeReasons() {
        let wrapper = URL(string: "https://s/videos/1/master.m3u8?TranscodeReasons=ContainerNotSupported,AudioCodecNotSupported")
        let encode = URL(string: "https://s/videos/1/master.m3u8?TranscodeReasons=VideoCodecNotSupported")
        XCTAssertTrue(PlayerModel.isRewrapping(transcoding: true, bitrate: nil, forceFullEncode: false, streamURL: wrapper))
        XCTAssertFalse(PlayerModel.isRewrapping(transcoding: true, bitrate: nil, forceFullEncode: false, streamURL: encode))
        // A rung, a forced encode or no reasons at all is an encode.
        XCTAssertFalse(PlayerModel.isRewrapping(transcoding: true, bitrate: 5_000_000, forceFullEncode: false, streamURL: wrapper))
        XCTAssertFalse(PlayerModel.isRewrapping(transcoding: true, bitrate: nil, forceFullEncode: true, streamURL: wrapper))
        XCTAssertFalse(PlayerModel.isRewrapping(transcoding: true, bitrate: nil, forceFullEncode: false,
                                                streamURL: URL(string: "https://s/videos/1/master.m3u8")))
    }

    // MARK: No upscales

    func testPlayerLadderStopsAtTheFilesSize() {
        let rungs = Quality.choices(for: source(width: 1280, height: 720)).map(\.short)
        XCTAssertEqual(rungs, ["Original", "720p", "480p"])
    }

    func testWideFilmKeepsItsOwnWidthsRungs() {
        // 1920×800 is a 1080p film, though shorter than 1080.
        let rungs = Quality.choices(for: source(width: 1920, height: 800)).map(\.short)
        XCTAssertEqual(rungs, ["Original", "1080p·16", "1080p·10", "720p", "480p"])
    }

    func testTinyFileKeepsTheSmallestRung() {
        XCTAssertEqual(Quality.choices(for: source(width: 480, height: 360)).map(\.short), ["Original", "480p"])
        XCTAssertEqual(DownloadQualities.choices(for: source(width: 480, height: 360)).count, 2)
    }

    func testUnknownSizeOffersEveryRung() {
        XCTAssertEqual(Quality.choices(for: source(width: nil, height: nil)), Quality.choices)
        XCTAssertEqual(Quality.choices(for: nil), Quality.choices)
        XCTAssertEqual(DownloadQualities.choices(for: nil), DownloadQualities.all)
    }

    func testDownloadLadderStopsAtTheFilesSize() {
        let rungs = DownloadQualities.choices(for: source(width: 1280, height: 720))
        XCTAssertTrue(rungs.first?.original == true)
        XCTAssertFalse(rungs.contains { ($0.maxHeight ?? 0) > 720 })
        XCTAssertTrue(rungs.contains { $0.maxHeight == 720 })
    }

    // MARK: Sign-in

    func testEndedSignInSaysWhoseAndWhere() {
        let named = SavedSession(server: "https://media.example.com", userId: "u1", userName: "Sam", deviceId: "d")
        XCTAssertEqual(LoginView.endedSignInMessage(named),
                       "Sam's sign-in at media.example.com has ended. Sign in again to carry on.")
        let nameless = SavedSession(server: "http://10.0.0.2:8096", userId: "u1", userName: "", deviceId: "d")
        XCTAssertEqual(LoginView.endedSignInMessage(nameless),
                       "Your sign-in at 10.0.0.2:8096 has ended. Sign in again to carry on.")
    }
}
