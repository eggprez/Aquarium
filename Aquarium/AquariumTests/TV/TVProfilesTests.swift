//  Whose account is whose on an Apple TV with several users
//  (Core/TVProfiles.swift): what a launch keeps, when it asks, and that one
//  user leaving an account two of them use leaves the other signed in.

#if os(tvOS)
import XCTest
@testable import Aquarium

final class TVProfilesRulesTests: TVUnitTestCase {
    private func verdict(_ profile: String?, _ claims: [String: Set<String>], stored: Set<String>, several: Bool = true) -> TVProfiles.Verdict {
        TVProfiles.verdict(profile: profile, ledger: .init(claims: claims), stored: stored, severalUsers: { several })
    }

    func testAUsersOwnAccountsAreKept() {
        XCTAssertEqual(verdict("A", ["A": ["s|a", "t|a"], "B": ["s|b"]], stored: ["s|a", "t|a"]), .keep(["s|a", "t|a"]))
    }

    func testAnotherUsersAccountIsLeftOff() {
        XCTAssertEqual(verdict("B", ["A": ["s|a"], "B": ["s|b"]], stored: ["s|a", "s|b"]), .keep(["s|b"]))
        XCTAssertEqual(verdict("B", ["A": ["s|a"], "B": []], stored: ["s|a"]), .keep([]), "B gets the sign-in screen")
    }

    func testTwoUsersCanHaveTheSameAccount() {
        let claims: [String: Set<String>] = ["A": ["s|a"], "B": ["s|a"]]
        XCTAssertEqual(verdict("A", claims, stored: ["s|a"]), .keep(["s|a"]))
        XCTAssertEqual(verdict("B", claims, stored: ["s|a"]), .keep(["s|a"]))
    }

    func testTheSameUserIdOnTwoServersIsTwoAccounts() {
        XCTAssertEqual(verdict("B", ["A": ["s|1"], "B": ["t|1"]], stored: ["s|1", "t|1"]), .keep(["t|1"]))
    }

    func testAfterTheUpdateOneUserIsNotAsked() {
        XCTAssertEqual(verdict(nil, [:], stored: ["s|a"], several: false), .keep(["s|a"]))
    }

    func testAfterTheUpdateEachOfSeveralUsersIsAsked() {
        XCTAssertEqual(verdict(nil, [:], stored: ["s|a"]), .ask)
        // The first has answered; the second still is asked.
        XCTAssertEqual(verdict(nil, ["A": ["s|a"]], stored: ["s|a"]), .ask)
    }

    func testAUserAddedLaterWithCopiedStorageIsAsked() {
        XCTAssertEqual(verdict(nil, ["A": ["s|a"]], stored: ["s|a"], several: false), .ask)
    }

    func testAUserWithNothingStoredIsNotAsked() {
        XCTAssertEqual(verdict(nil, ["A": ["s|a"]], stored: []), .keep([]))
    }

    func testAnIdWithNoEntryInTheLedgerIsNotTrusted() {
        XCTAssertEqual(verdict("B", ["A": ["s|a"]], stored: ["s|a"]), .ask)
    }

    func testOthersHaveDoesNotCountOneself() {
        let ledger = TVProfiles.Ledger(claims: ["A": ["s|a"], "B": ["s|b"]])
        XCTAssertFalse(ledger.othersHave("s|a", besides: "A"))
        XCTAssertTrue(ledger.othersHave("s|a", besides: "B"))
    }
}

/// The client's side, with a second Apple TV user written into the ledger.
@MainActor
final class TVProfilesClientTests: XCTestCase {
    private var client: JellyfinClient { .shared }
    private let ledgerAccount = "household-profiles"
    private var key: String { "\(ClientStub.server)|\(ClientStub.userId)" }

    override func setUp() async throws {
        Keychain.Household.delete(ledgerAccount)
        await ClientStub.install()
    }

    override func tearDown() async throws {
        await ClientStub.remove()
        Keychain.Household.delete(ledgerAccount)
        Keychain.Household.accounts = []
    }

    private func ledger() throws -> TVProfiles.Ledger {
        try JSONDecoder().decode(TVProfiles.Ledger.self, from: XCTUnwrap(Keychain.Household.read(ledgerAccount)))
    }

    private func signInTheOtherUser() throws {
        var ledger = try ledger()
        ledger.claims["other"] = [key]
        Keychain.Household.store(try JSONEncoder().encode(ledger), ledgerAccount)
    }

    private var loggedOut: Bool { StubURLProtocol.requests.contains { $0.url?.path == "/Sessions/Logout" } }

    func testAUserWithNoIdYetIsAskedNotTakenForAMissingKeychain() throws {
        // `try?` on the id made "none yet" look like "can't be read", and the
        // first launch after the update kept whatever was stored.
        let id = UserDefaults.standard.string(forKey: "uitest_tv_profile_id")
        defer { UserDefaults.standard.set(id, forKey: "uitest_tv_profile_id") }
        try signInTheOtherUser()
        UserDefaults.standard.removeObject(forKey: "uitest_tv_profile_id")
        XCTAssertEqual(TVProfiles.settle(stored: [key]), .ask)
        XCTAssertTrue(TVProfiles.othersHave(key))
    }

    func testSigningInClaimsTheAccount() throws {
        XCTAssertEqual(try ledger().claims.values.filter { $0.contains(key) }.count, 1)
        XCTAssertFalse(TVProfiles.othersHave(key))
    }

    func testSigningOutOfASharedAccountLeavesTheOtherUserSignedIn() async throws {
        try signInTheOtherUser()
        StubURLProtocol.stub("/Sessions/Logout", method: "POST", status: 204)
        let ok = await client.logout()
        XCTAssertTrue(ok)
        XCTAssertNil(client.session)
        XCTAssertFalse(loggedOut, "the other user's sign-in was ended on the server")
        XCTAssertEqual(Keychain.householdToken(server: ClientStub.server, userId: ClientStub.userId), ClientStub.token)
        XCTAssertEqual(client.householdAccounts.map(\.accountKey), [key], "no longer offered")
        XCTAssertEqual(try ledger().claims["other"], [key])
        XCTAssertEqual(try ledger().claims.values.filter { $0.contains(key) }.count, 1, "this user still claims it")
    }

    func testSigningOutOfAnAccountOfOnesOwnEndsIt() async throws {
        StubURLProtocol.stub("/Sessions/Logout", method: "POST", status: 204)
        await client.logout()
        XCTAssertTrue(loggedOut)
        XCTAssertNil(Keychain.householdToken(server: ClientStub.server, userId: ClientStub.userId))
        XCTAssertTrue(client.householdAccounts.isEmpty)
    }

    func testARefusedTokenGivesWayToTheOtherUsersNewerSignIn() async throws {
        // The other user signed in to the same account: Jellyfin ends the
        // box's earlier sign-in, and the shared copy is the new one.
        Keychain.Household.store(Data("newer".utf8), key)
        StubURLProtocol.stub("/Users/Me", status: 401)
        _ = try? await client.askForLibraries()
        let tokens = StubURLProtocol.requests.compactMap { $0.value(forHTTPHeaderField: "Authorization") }
        XCTAssertTrue(tokens.last?.contains("newer") == true, "never tried the newer sign-in: \(tokens.count) requests")
    }

    func testATokenRefusedForEveryoneEndsTheSession() async throws {
        StubURLProtocol.stub("/Users/Me", status: 401)
        _ = try? await client.askForLibraries()
        XCTAssertNil(client.session)
        XCTAssertNil(Keychain.householdToken(server: ClientStub.server, userId: ClientStub.userId))
    }
}

private extension JellyfinClient {
    /// Any signed-in request; the server answers it 401 too.
    func askForLibraries() async throws {
        StubURLProtocol.stub("/UserViews", status: 401)
        _ = try await views()
    }
}
#endif
