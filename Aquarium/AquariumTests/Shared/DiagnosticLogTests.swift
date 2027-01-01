//  The full diagnostic log: saved from Settings → About and shared on an
//  iPhone, iPad or Mac, sent to the Jellyfin server on an Apple TV (which has
//  nowhere to share a file to). The text, the key scrub and the cut to the
//  server's size run on every platform; saving is not on Apple TV.
//
//  What the server takes and answers was tried on the QA server (Jellyfin
//  12.2.0) on 2027-01-01: 999,000 bytes of text filed and named in the
//  answer, 1,050,000 refused with 413.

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

    #if !os(tvOS)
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
    #endif

    // MARK: - What goes in it

    /// An Apple TV downloads nothing, and its log has no list of nothing.
    func testWithNoDownloadsToListThereIsNoDownloadsSection() {
        let text = DiagnosticLog.compose(date: Date(), facts: [("Model", "AppleTV14,1")], settings: [("Quality", "Auto")],
                                         downloads: nil, entries: ["a line"])
        XCTAssertFalse(text.contains("Downloads"))
        XCTAssertTrue(text.contains("Quality: Auto\n\n== Log since launch (1 lines) ==\na line\n"), text)
    }

    /// mpv names the address of a stream that won't open, and a converted
    /// stream's address carries the account's key.
    func testSignInKeysAreBlankedWhereverTheyAppear() {
        let lines = [
            "[ffmpeg] https: HTTP error 500 https://tv.example.test/videos/1/main.m3u8?DeviceId=abc&ApiKey=0123456789abcdef0123456789abcdef&VideoCodec=hevc",
            "asked /Items?api_key=0123456789abcdef&Limit=2",
            #"MediaBrowser Client="Aquarium", Version="1.7.1", Token="0123456789abcdef""#,
            #"{"AccessToken":"0123456789abcdef","ServerId":"58502ec8"}"#,
            "next=https%3A%2F%2Ftv.example.test%2Fx%3FApiKey%3D0123456789abcdef%26y",
        ]
        let text = DiagnosticLog.compose(date: Date(), facts: [], settings: [], downloads: nil, entries: lines)
        XCTAssertFalse(text.contains("0123456789abcdef"), text)
        // And only the keys: the rest of each line is what the log is for.
        XCTAssertTrue(text.contains("HTTP error 500 https://tv.example.test/videos/1/main.m3u8?DeviceId=abc&ApiKey=<removed>&VideoCodec=hevc"), text)
        XCTAssertTrue(text.contains("api_key=<removed>&Limit=2"), text)
        XCTAssertTrue(text.contains(#"Version="1.7.1", Token="<removed>""#), text)
        XCTAssertTrue(text.contains(#""ServerId":"58502ec8""#), text)
        XCTAssertTrue(text.contains("ApiKey%3D<removed>%26y"), text)
    }

    func testALineWithNoKeyInItIsLeftAsItIs() {
        let line = "2027-01-01T01:04:21.000Z N [scottai.FellyJin:player] auto move: down to 20 Mbps · 1440p from 36 Mbps · 4K, sized by 53479 kbps"
        XCTAssertEqual(DiagnosticLog.scrubbed(line), line)
    }

    // MARK: - Cut to what the server takes

    func testALogTheServerTakesWholeIsSentWhole() {
        let text = DiagnosticLog.compose(date: Date(), facts: [("Model", "AppleTV14,1")], settings: [], downloads: nil,
                                         entries: (1...50).map { "line \($0)" })
        XCTAssertEqual(DiagnosticLog.fitted(text), text)
    }

    /// The server refuses a log of a million bytes whole. What is sent keeps
    /// what the device is and the newest lines, and says what it left out.
    func testALogOverTheServersLimitKeepsItsHeadAndItsNewestLines() {
        let entries = (1...20_000).map { "line \($0) " + String(repeating: "x", count: 90) }
        let text = DiagnosticLog.compose(date: Date(), facts: [("Model", "AppleTV14,1")], settings: [("Quality", "Auto")],
                                         downloads: nil, entries: entries)
        XCTAssertGreaterThan(text.utf8.count, 1_000_000)
        let cut = DiagnosticLog.fitted(text)
        XCTAssertLessThanOrEqual(cut.utf8.count, DiagnosticLog.sendLimit)
        XCTAssertGreaterThan(cut.utf8.count, DiagnosticLog.sendLimit - 200, "no more left out than has to be")
        let lines = cut.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains("Model: AppleTV14,1"))
        XCTAssertTrue(lines.contains("Quality: Auto"))
        XCTAssertTrue(lines.contains("== Log since launch (20000 lines) =="))
        XCTAssertTrue(lines.contains { $0.hasPrefix("line 20000 ") }, "the newest line is the one the log is sent for")
        XCTAssertFalse(lines.contains { $0.hasPrefix("line 1 ") })
        // Nothing missing from the middle: the first line kept follows the note.
        let note = try? XCTUnwrap(lines.firstIndex { $0.hasPrefix("(the oldest ") })
        if let note, let dropped = Int(lines[note].split(separator: " ")[2]) {
            XCTAssertTrue(lines[note + 1].hasPrefix("line \(dropped + 1) "), lines[note + 1])
            XCTAssertEqual(lines.count - note - 2, 20_000 - dropped, "every line after the cut is there")
        } else {
            XCTFail("the cut isn't said")
        }
    }

    /// A character of more than one byte counts as its bytes: the server's
    /// limit is on those.
    func testTheCutCountsBytesAndNotCharacters() {
        let entries = (1...400).map { "\($0) " + String(repeating: "é", count: 50) }
        let text = DiagnosticLog.compose(date: Date(), facts: [], settings: [], downloads: nil, entries: entries)
        let cut = DiagnosticLog.fitted(text, to: 5_000)
        XCTAssertLessThanOrEqual(cut.utf8.count, 5_000)
        XCTAssertTrue(cut.contains("\n400 "))
    }

    // MARK: - Sent to the server

    @MainActor
    func testTheTextSaysWhatTheDeviceIsAndHowItIsSet() async {
        let text = await DiagnosticLog.text(at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(text.hasPrefix("Aquarium diagnostic log, saved 1970-01-01T00:00:00Z\n"))
        XCTAssertTrue(text.contains("== Device =="))
        XCTAssertTrue(text.contains("Playback engine: "))
        XCTAssertTrue(text.contains("== Settings =="))
        XCTAssertTrue(text.contains("== Log since launch ("))
        #if os(tvOS)
        XCTAssertTrue(text.contains("System: tvOS "))
        XCTAssertTrue(text.contains("Player: nothing playing"))
        XCTAssertTrue(text.contains("Quality: "))
        XCTAssertFalse(text.contains("== Downloads"))
        #else
        XCTAssertTrue(text.contains("== Downloads ("))
        #endif
    }

    @MainActor
    func testSendingPostsTheLogAsPlainTextAndSaysWhatTheServerFiledItAs() async throws {
        ClientStub.install()
        defer { ClientStub.remove() }
        StubURLProtocol.stub("/ClientLog/Document", method: "POST",
                             json: #"{"FileName":"upload_Aquarium_1.7.1_20270101170146_057dd2ac.log"}"#)
        let outcome = await DiagnosticLog.send()
        guard case .sent(let name, let bytes, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(name, "upload_Aquarium_1.7.1_20270101170146_057dd2ac.log")
        let request = try XCTUnwrap(StubURLProtocol.requests.last { $0.url?.path == "/ClientLog/Document" })
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/plain")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.contains("Token=") == true,
                      "the server takes a log only from a signed-in app")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.hasPrefix("Aquarium diagnostic log, saved "))
        XCTAssertEqual(body.utf8.count, bytes)
        XCTAssertLessThanOrEqual(bytes, DiagnosticLog.sendLimit)
        XCTAssertFalse(body.contains(ClientStub.token), "the key the log was sent with is not in it")
    }

    /// "Apps May Upload Logs" off answers 403. Said as that, and nobody is
    /// signed out or taken offline over a log.
    @MainActor
    func testAServerThatTakesNoLogsSaysSoAndNothingElseChanges() async {
        ClientStub.install()
        defer { ClientStub.remove() }
        let client = JellyfinClient.shared
        StubURLProtocol.stub("/ClientLog/Document", method: "POST", status: 403)
        let refused = await DiagnosticLog.send()
        XCTAssertEqual(refused, .failed("Log uploads are turned off on the server"))
        StubURLProtocol.stub("/ClientLog/Document", method: "POST", status: 401)
        let unauthorised = await DiagnosticLog.send()
        XCTAssertEqual(unauthorised, .failed("The server didn't accept this sign-in"))
        XCTAssertNotNil(client.session, "a log the server won't take signs nobody out")
        StubURLProtocol.stub("/ClientLog/Document", method: "POST", .init(error: .cannotConnectToHost))
        let unreachable = await DiagnosticLog.send()
        XCTAssertEqual(unreachable, .failed("The server couldn't be reached"))
        XCTAssertFalse(client.isOffline, "and the app is not taken offline over it")
    }

    func testEveryFailureHasAFewWordsForTheRow() {
        XCTAssertEqual(DiagnosticLog.whyNotSent(APIError.server(status: 413, path: "/ClientLog/Document")), "The log was too big for the server")
        XCTAssertEqual(DiagnosticLog.whyNotSent(APIError.server(status: 500, path: "/ClientLog/Document")), "The server answered with an error (500)")
        XCTAssertEqual(DiagnosticLog.whyNotSent(APIError.notConfigured), "Not signed in")
        XCTAssertEqual(DiagnosticLog.whyNotSent(URLError(.badURL)), "The log couldn't be sent")
        for words in [APIError.server(status: 403, path: ""), .offline(""), .notConfigured].map(DiagnosticLog.whyNotSent) {
            XCTAssertLessThanOrEqual(words.count, 44, "won't fit a row: \(words)")
        }
    }
}
