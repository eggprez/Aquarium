//  What the server lets the account convert, read from its `/Users/Me`. The
//  store that keeps it, and what is used in its light, is TranscodeAccessTests.

import XCTest
@testable import Aquarium

final class TranscodeRightsTests: XCTestCase {
    private func rights(_ json: String) throws -> TranscodeRights {
        let me = try JSONDecoder().decode(TranscodeRights.Me.self, from: Data(json.utf8))
        return TranscodeRights(policy: me.Policy)
    }

    func testAnOrdinaryAccountMayDoEverything() throws {
        let r = try rights(#"{"Policy":{"EnableVideoPlaybackTranscoding":true,"EnableAudioPlaybackTranscoding":true,"EnablePlaybackRemuxing":true,"EnableContentDownloading":true}}"#)
        XCTAssertEqual(r, .all)
        XCTAssertTrue(r.streamingQualityChoices)
        XCTAssertTrue(r.convertedDownloads)
        XCTAssertNil(r.streamingNote)
        XCTAssertNil(r.downloadNote)
    }

    func testWhatTheServerLeavesOutIsAllowed() throws {
        XCTAssertEqual(try rights(#"{"Policy":{}}"#), .all)
        XCTAssertEqual(try rights(#"{}"#), .all)
    }

    func testNoVideoConversionMeansOriginalEverywhere() throws {
        let r = try rights(#"{"Policy":{"EnableVideoPlaybackTranscoding":false,"EnableContentDownloading":true}}"#)
        XCTAssertFalse(r.streamingQualityChoices)
        XCTAssertFalse(r.convertedDownloads)
        XCTAssertFalse(r.adaptiveQuality(wanted: true), "Auto is the server converting video")
        XCTAssertEqual(r.downloadQuality(wanted: DownloadQualities.all[3].label), DownloadQualities.all[0].label)
        XCTAssertEqual(r.streamingNote?.contains("can't use transcoding"), true)
        XCTAssertEqual(r.downloadNote?.contains("original quality"), true)
    }

    func testAudioOnlyLimitsLeaveQualityChoicesAlone() throws {
        let r = try rights(#"{"Policy":{"EnableAudioPlaybackTranscoding":false,"EnablePlaybackRemuxing":false}}"#)
        XCTAssertFalse(r.audio)
        XCTAssertFalse(r.remux)
        XCTAssertTrue(r.streamingQualityChoices)
        XCTAssertTrue(r.adaptiveQuality(wanted: true))
        XCTAssertFalse(r.adaptiveQuality(wanted: false), "a person's own Off is kept")
        XCTAssertEqual(r.downloadQuality(wanted: DownloadQualities.all[3].label), DownloadQualities.all[3].label)
    }

    func testAnAccountThatMayNotDownloadIsToldSo() throws {
        let r = try rights(#"{"Policy":{"EnableContentDownloading":false}}"#)
        XCTAssertFalse(r.convertedDownloads)
        XCTAssertTrue(r.streamingQualityChoices)
        XCTAssertEqual(r.downloadNote?.contains("doesn't let your account download"), true)
    }

    func testTheHelpLinkIsJellyfinsTranscodingPage() {
        XCTAssertEqual(TranscodeRights.help.host, "jellyfin.org")
        XCTAssertTrue(TranscodeRights.help.path.contains("transcoding"))
    }
}
