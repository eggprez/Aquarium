//  The server's encode started where a stream will be played from, before
//  the player has the stream (2026-12-11). Left to the player, Jellyfin
//  started one at the top of the film for the initialisation file and then
//  another at the place.

import XCTest
@testable import Aquarium

final class EncodePrimerTests: XCTestCase {
    private let master = URL(string: "http://stub.invalid/videos/a/master.m3u8?key=1")!
    private var session: URLSession!

    override func setUp() {
        StubURLProtocol.reset()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: cfg)
    }

    override func tearDown() { StubURLProtocol.reset() }

    private func playlist(segments: Int, length: Double = 3) -> String {
        (["#EXTM3U", "#EXT-X-MAP:URI=\"hls1/main/-1.mp4?k=1\""]
            + (0..<segments).flatMap { ["#EXTINF:\(length), nodesc", "hls1/main/\($0).mp4?k=1"] }
            + ["#EXT-X-ENDLIST"]).joined(separator: "\n")
    }

    private func found(at seconds: Double, in text: String) -> String? {
        var reader = EncodePrimer.PlaylistReader(seconds: seconds)
        text.split(separator: "\n").forEach { reader.read(String($0)) }
        return reader.segment
    }

    func testTheSegmentAskedForIsTwoBeforeThePlace() {
        let text = playlist(segments: 200)
        XCTAssertEqual(found(at: 301, in: text), "hls1/main/98.mp4?k=1", "5:01 is in segment 100")
        XCTAssertEqual(found(at: 300, in: text), "hls1/main/98.mp4?k=1")
        XCTAssertEqual(found(at: 4, in: text), "hls1/main/0.mp4?k=1", "never before the first")
        XCTAssertEqual(found(at: 5000, in: text), "hls1/main/197.mp4?k=1", "past the end, the last there are")
        XCTAssertNil(found(at: 10, in: "#EXTM3U"))
    }

    func testOnlyThatSegmentIsAskedForUnderThePlayersOwnName() async {
        StubURLProtocol.stub("/videos/a/master.m3u8", json: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?k=1\n")
        StubURLProtocol.stub("/videos/a/main.m3u8", json: playlist(segments: 200))
        StubURLProtocol.stub("/videos/a/hls1/main/98.mp4", status: 206, json: "x")
        let primed = await EncodePrimer.prime(master, headers: ["X-Token": "t"], at: 301, session: session)
        XCTAssertTrue(primed)
        let asked = StubURLProtocol.requests
        XCTAssertEqual(asked.map { $0.url?.path }, ["/videos/a/master.m3u8", "/videos/a/main.m3u8", "/videos/a/hls1/main/98.mp4"],
                       "and never the initialisation file")
        XCTAssertEqual(asked.last?.value(forHTTPHeaderField: "Range"), "bytes=0-0")
        for request in asked {
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), EncodePrimer.userAgent)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Token"), "t")
        }
    }

    func testAChoiceOfVariantsIsLeftToThePlayer() async {
        StubURLProtocol.stub("/videos/a/master.m3u8",
                             json: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2\na.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=1\nb.m3u8\n")
        let primed = await EncodePrimer.prime(master, headers: [:], at: 301, session: session)
        XCTAssertFalse(primed)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
    }

    func testAServerThatRefusesIsNotAnError() async {
        let primed = await EncodePrimer.prime(master, headers: [:], at: 301, session: session)
        XCTAssertFalse(primed)
    }
}
