//  What a stream's address says about a subtitle the server paints into the
//  picture (`PlaybackSource.burnedInSubtitle`, 2026-11-29).
//
//  Asked for no subtitle, Jellyfin falls back on its own choice: the
//  account's subtitle mode, or the track it remembers was picked last time.
//  On a transcode an ASS track then arrives burnt in. The player read that
//  as Off, so the menu said Off over a subtitle that Off could not remove.
//  The player now takes the address's word for it.

import XCTest
@testable import Aquarium

final class PlaybackSourceSubtitleTests: XCTestCase {
    private func source(_ address: String) -> PlaybackSource {
        PlaybackSource(
            url: URL(string: address)!, isTranscode: true, mediaSourceId: "src", playSessionId: "p", live: false,
            mediaSource: MediaSource(Container: "mkv", MediaStreams: [
                MediaStream(Index: 0, type: "Video", Codec: "h264"),
                MediaStream(Index: 1, type: "Audio", Codec: "aac"),
                MediaStream(Index: 3, type: "Subtitle", Codec: "ass"),
            ], DefaultAudioStreamIndex: 1))
    }

    /// The address of the stream that burnt Spring's ASS track in, cut down.
    func testAnEncodedSubtitleIsReadOffTheAddress() {
        let burnt = source("http://h/videos/i/master.m3u8?MediaSourceId=src&SubtitleStreamIndex=3&SubtitleMethod=Encode&TranscodeReasons=ContainerBitrateExceedsLimit")
        XCTAssertEqual(burnt.burnedInSubtitle, 3)
        let anyCase = source("http://h/master.m3u8?subtitlestreamindex=3&subtitlemethod=encode")
        XCTAssertEqual(anyCase.burnedInSubtitle, 3)
    }

    /// A subtitle file picked on and off quickly could be added to mpv twice.
    /// The menu took the first copy as the track while mpv showed the
    /// second, and ticked nothing over a subtitle on the screen (stress run,
    /// 2026-11-29). The copy on screen is the track; failing that, the latest.
    func testTheSubtitleFileOnScreenIsTheTrackWhenItWentInTwice() {
        let url = "http://h/Videos/i/src/Subtitles/3/0/Stream.ass"
        func file(_ id: Int, selected: Bool) -> EngineTrack {
            EngineTrack(id: id, kind: .subtitle, isExternal: true, isSelected: selected, externalURL: url)
        }
        let inFile = EngineTrack(id: 1, kind: .subtitle, isSelected: false, fileIndex: 3)
        XCTAssertEqual(PlayerModel.addedSubtitle(in: [inFile, file(2, selected: false), file(3, selected: true)], url: url), 3)
        XCTAssertEqual(PlayerModel.addedSubtitle(in: [inFile, file(2, selected: true), file(3, selected: false)], url: url), 2)
        XCTAssertEqual(PlayerModel.addedSubtitle(in: [file(2, selected: false), file(3, selected: false)], url: url), 3,
                       "none showing: the latest")
        XCTAssertNil(PlayerModel.addedSubtitle(in: [inFile], url: url))
    }

    /// Only a subtitle in the picture counts: one in the manifest, one sent
    /// as a file, or none at all is the player's to switch.
    func testASubtitleThePlayerCanSwitchIsNotBurnt() {
        XCTAssertNil(source("http://h/master.m3u8?SubtitleStreamIndex=3&SubtitleMethod=Hls").burnedInSubtitle)
        XCTAssertNil(source("http://h/master.m3u8?SubtitleStreamIndex=3&SubtitleMethod=External").burnedInSubtitle)
        XCTAssertNil(source("http://h/master.m3u8?SubtitleStreamIndex=-1&SubtitleMethod=Encode").burnedInSubtitle)
        XCTAssertNil(source("http://h/master.m3u8?VideoCodec=h264").burnedInSubtitle)
        XCTAssertNil(source("http://h/videos/i/stream.mkv?Static=true").burnedInSubtitle)
    }
}
