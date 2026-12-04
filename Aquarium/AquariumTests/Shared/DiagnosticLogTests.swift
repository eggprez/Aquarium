//  The full diagnostic log saved from Settings → About.

#if !os(tvOS)
import XCTest
@testable import Aquarium

final class DiagnosticLogTests: XCTestCase {
    func testTheLogSaysWhatTheDeviceIsHowItIsSetAndWhatItDownloaded() {
        let text = DiagnosticLog.compose(
            date: Date(timeIntervalSince1970: 0),
            facts: [("Aquarium", "1.7 (120)"), ("Model", "iPhone18,1")],
            settings: [("Download audio language", "eng")],
            downloads: [
                .init(title: "The Film", quality: "720p", transport: "hls", status: "complete", audioTrack: 2, bytes: 1000, error: nil),
                .init(title: "The Other", quality: "", transport: "file", status: "error", audioTrack: nil, bytes: 0, error: "HTTP 500"),
            ],
            entries: ["2026-12-03T10:00:00.000Z N [app:downloads] started"],
            watchLog: ("AquariumWatch-1.log", "watch line"))
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "Aquarium diagnostic log, saved 1970-01-01T00:00:00Z")
        XCTAssertTrue(lines.contains("Aquarium: 1.7 (120)"))
        XCTAssertTrue(lines.contains("Download audio language: eng"))
        XCTAssertTrue(lines.contains("== Downloads (2) =="))
        XCTAssertTrue(lines.contains("complete · The Film · 720p · hls · audio track 2 · 1000 bytes"))
        XCTAssertTrue(lines.contains("error · The Other · no quality · file · 0 bytes · error: HTTP 500"))
        XCTAssertTrue(lines.contains("== Log since launch (1 lines) =="))
        XCTAssertTrue(lines.contains("== Latest Apple Watch log (AquariumWatch-1.log) =="))
        XCTAssertEqual(lines.suffix(2).first, "watch line")
    }

    func testWithNoWatchLogThereIsNoWatchSection() {
        let text = DiagnosticLog.compose(date: Date(), facts: [], settings: [], downloads: [], entries: [])
        XCTAssertFalse(text.contains("Apple Watch"))
        XCTAssertTrue(text.contains("== Downloads (0) =="))
    }

    /// The log names the soundtrack a download asked for and nothing else
    /// from its address, which carries the server and the device's id.
    func testTheSoundtrackIsReadOffADownloadsAddress() {
        XCTAssertEqual(DiagnosticLog.audioTrack(inSourceURL: "https://example.test/Videos/1/master.m3u8?deviceId=x&AudioStreamIndex=3"), 3)
        XCTAssertNil(DiagnosticLog.audioTrack(inSourceURL: "https://example.test/Items/1/Download"))
        XCTAssertNil(DiagnosticLog.audioTrack(inSourceURL: ""))
    }

    func testTheFileIsNamedForWhenItWasSaved() {
        let name = DiagnosticLog.fileName(at: Date())
        XCTAssertTrue(name.hasPrefix("Aquarium-Diagnostics-"))
        XCTAssertTrue(name.hasSuffix(".log"))
    }

    @MainActor
    func testSavingWritesOneLogAndReplacesTheLast() async throws {
        let saved = await DiagnosticLog.save()
        let first = try XCTUnwrap(saved)
        let text = try String(contentsOf: first, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("Aquarium diagnostic log, saved "))
        XCTAssertTrue(text.contains("== Settings =="))
        XCTAssertTrue(text.contains("Download audio language: "))
        let again = await DiagnosticLog.save()
        XCTAssertNotNil(again)
        let kept = try FileManager.default.contentsOfDirectory(atPath: DiagnosticLog.folder.path)
        XCTAssertEqual(kept.count, 1, "only the latest log is kept")
    }
}
#endif
