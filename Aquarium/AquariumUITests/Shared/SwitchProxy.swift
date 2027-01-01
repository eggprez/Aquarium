//  A server a test can slow down, make refuse, or take away.
//
//  The app is signed in through `Tools/qa-switch-proxy.py` (127.0.0.1:8177
//  in front of the QA server, switched by GETs on 8178), which
//  `Tools/run-tests.sh` starts and stops for the iphone, ipad, mac
//  and tv suites. The test's own REST calls still go straight to the QA server.
//  One proxy serves the Mac, so suites that use it must not run at once.
//
//  And the one download every platform puts through it, page to page:
//  `slowThenCutDownload`. A platform's own test gets to the Downloads page
//  with the film asked for; what the page has to say is checked here.

#if !os(watchOS)
import XCTest

enum SwitchProxy {
    static var port: Int { Int(QA.env["AQUARIUM_PHONE_PROXY_PORT"] ?? "") ?? 8177 }
    static var controlPort: Int { Int(QA.env["AQUARIUM_PHONE_PROXY_CONTROL"] ?? "") ?? port + 1 }
    /// What the app signs in to.
    static var server: String { "http://127.0.0.1:\(port)" }

    /// One GET on the control port; the proxy's state as it answers.
    @discardableResult
    static func control(_ path: String) -> [String: Any]? {
        guard let url = URL(string: "http://127.0.0.1:\(controlPort)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        let done = DispatchSemaphore(value: 0)
        var state: [String: Any]?
        URLSession(configuration: .ephemeral).dataTask(with: request) { data, _, _ in
            if let data { state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 5)
        return state
    }

    static var isRunning: Bool { control("/state")?["up"] != nil }
    /// Up, no cap, nothing refused.
    static func reset() { control("/reset") }
    /// The server goes away: nothing listens, open connections drop.
    static func cut() { control("/set?up=0") }
    static func restore() { control("/set?up=1") }
    /// Caps what the server sends for requests whose first line contains
    /// `matching` (stay above ~3 Mbps: a transfer still has to move).
    static func slow(_ bitsPerSecond: Int, matching: String) {
        control("/set?rate=\(bitsPerSecond)&throttle=\(matching)")
    }
    /// Every answer kept waiting, so a page stays in its loading state long
    /// enough to look at. The proxy lets the first answer through and makes
    /// the rest queue behind it, so the first is one asked for here. Look
    /// within a few seconds: the app gives up on a server in the end.
    static func holdAnswers() {
        slow(400, matching: "")
        guard let url = URL(string: "\(server)/System/Info/Public") else { return }
        let done = DispatchSemaphore(value: 0)
        URLSession(configuration: .ephemeral).dataTask(with: url) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 5)
    }
    static func unslow() { control("/set?rate=0&throttle=") }
    /// Requests whose first line contains `matching` are answered `status`.
    /// 410 is one the app does not ask again for: the download fails at once.
    static func fail(_ matching: String, status: Int = 410) { control("/set?fail=\(matching)&status=\(status)") }
    static func stopFailing() { control("/set?fail=") }
    /// How many requests have been refused since the last reset.
    static var hits: Int { control("/state")?["hits"] as? Int ?? 0 }
}

extension XCTestCase {
    /// Skips the test when no proxy answers; else puts it back to normal.
    func requireSwitchProxy() throws {
        try XCTSkipUnless(SwitchProxy.isRunning,
                          "the switch proxy is not answering on \(SwitchProxy.controlPort): Tools/run-tests.sh starts it (Tools/qa-switch-proxy.py)")
        SwitchProxy.reset()
    }
}

#if os(iOS) || os(macOS)
extension AquariumUITestCase {
    /// What the converted film is asked for as, and what its pieces' request
    /// lines carry.
    static var convertedQuality: String { "480p · 2 Mbps (transcoded)" }
    static var streamPieces: String { "hls1" }

    /// Slow enough that the first piece is most of a minute coming.
    func holdUpTheStart() { SwitchProxy.slow(200_000, matching: Self.streamPieces) }

    /// A converted film asked for with the start held up, and the Downloads
    /// page showing. The row says what it is waiting for; then, on a slow
    /// line, how far it has got, and that moves. The server goes away: the
    /// download is kept, not failed. It comes back, and the download goes on
    /// by itself to the end. `showDownloads` brings the page back if coming
    /// back online left it.
    func slowThenCutDownload(_ id: String, showDownloads: () -> Void,
                             file: StaticString = #filePath, line: UInt = #line) {
        func words(_ element: XCUIElement) -> String {
            guard element.exists else { return "" }
            return element.label.isEmpty ? (element.value as? String ?? "") : element.label
        }
        func soon(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(timeout)
            while Date() < end {
                if condition() { return true }
                Thread.sleep(forTimeInterval: 0.5)
            }
            return condition()
        }
        func share() -> Int? {
            let text = words(app.element(TestID.Downloads.transferStatus(id)))
            return text.range(of: #"^\d+%"#, options: .regularExpression).flatMap { Int(text[$0].dropLast()) }
        }
        let note = app.element(TestID.Downloads.transferNote(id))
        let failed = app.element(TestID.Downloads.failed(id))

        // Nothing here yet, and why.
        app.element(TestID.Downloads.transfer(id)).waitToExist(60, file: file, line: line)
        XCTAssertTrue(soon(30) { words(note).hasPrefix("Waiting for the server to encode the start") },
                      "the row doesn't say what it is waiting for: \(words(note))", file: file, line: line)
        attachScreenshot("waiting for the start")

        // Slow, and moving.
        SwitchProxy.slow(3_000_000, matching: Self.streamPieces)
        XCTAssertTrue(soon(120) { (share() ?? 0) > 0 }, "never got going", file: file, line: line)
        XCTAssertTrue(soon(10) { !note.exists }, "still said to be waiting for the start", file: file, line: line)
        let status = words(app.element(TestID.Downloads.transferStatus(id)))
        XCTAssertNotNil(status.range(of: #"^\d+% · .+ / .+"#, options: .regularExpression),
                        "no share and size: \(status)", file: file, line: line)
        let first = share() ?? 0
        XCTAssertTrue(soon(60) { (share() ?? 0) > first }, "the share never moved from \(first)%", file: file, line: line)
        attachScreenshot("downloading on a slow line")

        // Cut: neither here nor failed.
        SwitchProxy.cut()
        let end = Date().addingTimeInterval(15)
        while Date() < end {
            XCTAssertFalse(failed.exists, "failed because the line was cut", file: file, line: line)
            Thread.sleep(forTimeInterval: 1)
        }
        let card = app.element(TestID.Downloads.filmCard(id))
        XCTAssertFalse(card.exists, "down already: the line was cut too late to matter", file: file, line: line)
        attachScreenshot("the line cut")

        // Back: it goes on, with nothing pressed.
        SwitchProxy.restore()
        _ = soon(20) { !app.element(TestID.Downloads.root).exists }
        if !app.element(TestID.Downloads.root).exists { showDownloads() }
        XCTAssertTrue(soon(420) { card.exists && !app.element(TestID.Downloads.transfer(id)).exists },
                      "never finished once the line was back", file: file, line: line)
        XCTAssertFalse(failed.exists, file: file, line: line)
        attachScreenshot("finished after the cut")
    }
}
#endif
#endif
