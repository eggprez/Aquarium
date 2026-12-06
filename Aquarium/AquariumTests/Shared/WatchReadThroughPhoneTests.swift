//  The phone reading the server for a watch whose own requests are failing
//  (`WatchLink.relay`, Core/WatchLink.swift), owned by the Watch suite: only
//  a library path, only for the account the phone is signed in to, and a
//  long answer handed over in pieces. iPhone only.
//
//  The watch's half — when it asks, and what it does with the answer — is
//  WatchTests/WatchServerReachTests.swift.

#if os(iOS)
import XCTest
@testable import Aquarium

@MainActor
final class WatchReadThroughPhoneTests: XCTestCase {
    private var link: WatchLink { .shared }

    override func setUp() async throws {
        try XCTSkipUnless(TestRuntime.isUITest, "run with TestPlans/Unit.xctestplan (the host must be in test mode)")
        ClientStub.install()
    }

    override func tearDown() async throws {
        guard TestRuntime.isUITest else { return }
        ClientStub.remove()
    }

    /// How often the stub was asked exactly this — path and query. The host
    /// app, signed in to the stub, asks things of its own, `/Items` among
    /// them (with a query) and at times that shift whenever launch does more
    /// (the administrator check moved them into these tests), so a count by
    /// path alone failed whichever test they landed in.
    private func asked(_ path: String) -> Int {
        let wanted = URLComponents(string: path)
        return StubURLProtocol.requests.filter {
            guard let url = $0.url, let got = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
            return got.path == wanted?.path && (got.query ?? "") == (wanted?.query ?? "")
        }.count
    }

    private func ask(_ path: String, server: String = ClientStub.server, userId: String = ClientStub.userId,
                     id: String = UUID().uuidString, piece: Int = 0) async -> WatchReply {
        await link.relay(path: path, server: server, userId: userId, id: id, piece: piece)
    }

    func testAListIsReadAndHandedBackPacked() async throws {
        let json = #"{"Items":[{"Id":"a","Name":"A","Type":"Audio"}],"TotalRecordCount":1}"#
        StubURLProtocol.stub("/Items", json: json)
        let reply = await ask("/Items?userId=\(ClientStub.userId)&IncludeItemTypes=Audio")
        XCTAssertTrue(reply.ok)
        XCTAssertEqual(reply.pieces, 1)
        let body = try XCTUnwrap(reply.body.flatMap(WatchRelay.unpack))
        XCTAssertEqual(String(data: body, encoding: .utf8), json)
        XCTAssertEqual(StubURLProtocol.requests.last { $0.url?.path == "/Items" }?.httpMethod, "GET")
    }

    func testAnotherAccountIsRefusedWithoutAsking() async {
        StubURLProtocol.stub("/Items", json: "{}")
        let otherUser = await ask("/Items", userId: "someone-else")
        XCTAssertFalse(otherUser.ok)
        let otherServer = await ask("/Items", server: "http://elsewhere.invalid")
        XCTAssertFalse(otherServer.ok)
        XCTAssertNil(otherServer.body)
        XCTAssertEqual(asked("/Items"), 0, "nothing went to the server")
    }

    func testOnlyLibraryPathsAreRead() async {
        let refused = ["/Items/a/Download", "/Audio/a/stream.mp3", "/Users/\(ClientStub.userId)/Views", "/System/Logs", "/Items/../System/Info"]
        for path in refused {
            let reply = await ask(path)
            XCTAssertFalse(reply.ok, path)
            XCTAssertEqual(reply.note, "not a path the phone reads for a watch", path)
        }
        XCTAssertEqual(asked("/Items/a/Download") + asked("/Audio/a/stream.mp3") + asked("/System/Logs"), 0, "nothing went to the server")
    }

    func testAFailureIsSaidNotInvented() async {
        StubURLProtocol.stub("/Items", StubURLProtocol.Response(error: .timedOut))
        let reply = await ask("/Items")
        XCTAssertFalse(reply.ok)
        XCTAssertNil(reply.body)
    }

    func testALongAnswerGoesInPieces() async throws {
        // Hard to pack: about 120 KB of it survives packing.
        var noise = Data(count: 90_000)
        noise.withUnsafeMutableBytes { for i in 0..<$0.count { $0[i] = UInt8(truncatingIfNeeded: i &* 131 &+ (i >> 8) &* 17 &+ (i * i) >> 5) } }
        let json = #"{"Items":[{"Id":"a","Type":"Audio","Overview":"\#(noise.base64EncodedString())"}]}"#
        StubURLProtocol.stub("/Items", json: json)
        let id = "long-\(UUID().uuidString)"
        let first = await ask("/Items", id: id)
        let count = try XCTUnwrap(first.pieces)
        XCTAssertGreaterThan(count, 1, "the fixture must need several pieces")
        var packed = try XCTUnwrap(first.body)
        XCTAssertLessThanOrEqual(packed.count, WatchRelay.pieceBytes)
        for piece in 1..<count {
            let next = await ask("/Items", id: id, piece: piece)
            XCTAssertTrue(next.ok)
            packed.append(try XCTUnwrap(next.body))
        }
        XCTAssertEqual(WatchRelay.unpack(packed), Data(json.utf8))
        XCTAssertEqual(asked("/Items"), 1, "the server was asked once, not once a piece")
        // Handed over, it is let go.
        let again = await ask("/Items", id: id, piece: 1)
        XCTAssertFalse(again.ok)
    }

    func testAPieceOfNothingIsRefused() async {
        let reply = await ask("/Items", id: "never-asked", piece: 3)
        XCTAssertFalse(reply.ok)
    }
}
#endif
