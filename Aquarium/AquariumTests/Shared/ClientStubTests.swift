//  The stub itself, and an example of testing the client with it.

import XCTest
@testable import Aquarium

@MainActor
final class ClientStubTests: XCTestCase {
    override func setUp() async throws { ClientStub.install() }
    override func tearDown() async throws { ClientStub.remove() }

    /// The first answer from a server writes its id into the sign-in. One
    /// that came after the person had signed out put the sign-in back.
    func testAProbeAnsweredAfterASignOutDoesNotSignBackIn() async {
        let client = JellyfinClient.shared
        client.prefs.session?.serverId = nil
        StubURLProtocol.stub("/System/Info/Public", json: #"{"Id":"stub-server","ServerName":"Stub","Version":"10.11.0"}"#)
        let probe = Task { await client.checkOnline() }
        await Task.yield()   // it asks, and waits for the answer
        client.prefs.session = nil
        let answered = await probe.value
        XCTAssertTrue(answered, "the probe was not under way: this proved nothing")
        XCTAssertNil(client.session, "signed back in by a late answer")
    }

    func testOnlineCheckReadsPublicInfo() async {
        StubURLProtocol.stub("/System/Info/Public", json: #"{"Id":"stub-server","ServerName":"Stub","Version":"10.11.0"}"#)
        let online = await JellyfinClient.shared.checkOnline()
        XCTAssertTrue(online)
        XCTAssertEqual(StubURLProtocol.requests.last?.url?.host, "stub.invalid")
        XCTAssertEqual(JellyfinClient.shared.session?.serverId, "stub-server", "first contact records the server's id")
    }

    func testUnreachableServerIsOffline() async {
        StubURLProtocol.stub("/System/Info/Public", StubURLProtocol.Response(error: .cannotConnectToHost))
        let online = await JellyfinClient.shared.checkOnline()
        XCTAssertFalse(online)
    }
}
