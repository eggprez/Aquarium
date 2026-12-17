//  The server dashboard (phase 3): users. Decoding, the policy round trip
//  (fields this app doesn't model go back untouched), what each call sends,
//  and every guard: never this account, never the last enabled
//  administrator, never a disabled administrator (the server's 403 for that
//  would otherwise read as "not an administrator").
//
//  Requests are checked against what the QA server (Jellyfin 12.2.0) took on
//  2026-12-05. Runs on iPhone, iPad, Mac and Apple TV (the models are shared;
//  only the pages are iPhone, iPad and Mac).

import XCTest
@testable import Aquarium

@MainActor
final class AdminUsersTests: XCTestCase {
    override func setUp() async throws {
        ClientStub.install()
    }

    override func tearDown() async throws {
        for key in client.administratorAccounts { client.setAdministrator(false, for: key) }
        ClientStub.remove()
    }

    private var client: JellyfinClient { JellyfinClient.shared }
    private var me: String { ClientStub.userId }

    private func last(_ method: String, _ path: String) -> URLRequest? {
        StubURLProtocol.requests.last { $0.httpMethod == method && $0.url?.path == path }
    }

    private func query(_ request: URLRequest?, _ name: String) -> String? {
        guard let url = request?.url else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    // MARK: - Fixtures

    /// A policy as 12.2.0 sends it, plus a field no version of this app
    /// knows (`FutureField`) and a parental rating.
    static func policyJSON(admin: Bool = false, disabled: Bool = false) -> String {
        """
        {"IsAdministrator":\(admin),"IsHidden":true,"EnableCollectionManagement":false,"IsDisabled":\(disabled),
         "MaxParentalRating":10,"BlockedTags":["gore"],"AllowedTags":[],"EnableUserPreferenceAccess":true,
         "AccessSchedules":[{"Id":1,"UserId":"u2","DayOfWeek":"Weekday","StartHour":7,"EndHour":20.5}],
         "BlockUnratedItems":["Movie"],"EnableRemoteControlOfOtherUsers":false,"EnableSharedDeviceControl":true,
         "EnableRemoteAccess":true,"EnableLiveTvManagement":false,"EnableLiveTvAccess":true,"EnableMediaPlayback":true,
         "EnableContentDownloading":true,"EnableContentDeletionFromFolders":[],"EnabledDevices":[],"EnableAllDevices":true,
         "EnabledChannels":[],"EnableAllChannels":true,"EnabledFolders":[],"EnableAllFolders":true,
         "InvalidLoginAttemptCount":0,"LoginAttemptsBeforeLockout":-1,"MaxActiveSessions":0,"RemoteClientBitrateLimit":0,
         "AuthenticationProviderId":"Jellyfin.Server.Implementations.Users.DefaultAuthenticationProvider",
         "PasswordResetProviderId":"Jellyfin.Server.Implementations.Users.DefaultPasswordResetProvider",
         "SyncPlayAccess":"CreateAndJoinGroups","FutureField":{"Nested":[1,2.5,"x",null,true]}}
        """
    }

    static func userJSON(id: String, name: String, admin: Bool = false, disabled: Bool = false, tag: String? = nil) -> String {
        """
        {"Name":"\(name)","ServerId":"58502ec8","Id":"\(id)","HasPassword":true,"HasConfiguredPassword":true,
         \(tag.map { "\"PrimaryImageTag\":\"\($0)\"," } ?? "")"LastActivityDate":"2026-12-05T19:08:23.040089Z",
         "Configuration":{"PlayDefaultAudioTrack":true,"HidePlayedInLatest":false,"OrderedViews":["a","b"]},
         "Policy":\(policyJSON(admin: admin, disabled: disabled))}
        """
    }

    private func users(_ list: [(String, String, Bool, Bool)]) throws -> [AdminUser] {
        let json = "[" + list.map { Self.userJSON(id: $0.0, name: $0.1, admin: $0.2, disabled: $0.3) }.joined(separator: ",") + "]"
        return try JSONDecoder().decode([AdminUser].self, from: Data(json.utf8))
    }

    /// This account (an administrator), one more administrator, one ordinary
    /// account and a disabled one.
    private func server() throws -> [AdminUser] {
        try users([(me, "stub", true, false), ("a2", "other-admin", true, false),
                   ("u2", "kid", false, false), ("u3", "gone", false, true)])
    }

    // MARK: - Decoding

    func testUsersDecodeAndOrder() async throws {
        StubURLProtocol.stub("/Users", json: "[" + [
            Self.userJSON(id: "u3", name: "zed", disabled: true),
            Self.userJSON(id: "u2", name: "bea"),
            Self.userJSON(id: "a1", name: "yan", admin: true, tag: "abc"),
        ].joined(separator: ",") + "]")
        let list = try await client.adminUsers()
        XCTAssertEqual(list.map(\.Name), ["yan", "bea", "zed"], "administrators first, disabled last")
        XCTAssertTrue(list[0].isAdministrator)
        XCTAssertTrue(list[2].isDisabled)
        XCTAssertTrue(list[1].isHidden)
        XCTAssertNotNil(list[1].lastActive)
        XCTAssertEqual(list[1].policy.maxRating, AdminRatingLimit(score: 10, subScore: nil))
        XCTAssertEqual(list[1].policy.blockedTags, ["gore"])
        XCTAssertEqual(list[1].policy.loginAttemptsBeforeLockout, -1)
        XCTAssertEqual(list[1].policy.syncPlayAccess, .createAndJoin)
        let url = try XCTUnwrap(client.adminUserImageURL(list[0]))
        XCTAssertTrue(url.absoluteString.contains("/UserImage?"), url.absoluteString)
        XCTAssertTrue(url.absoluteString.contains("tag=abc"))
        XCTAssertNil(client.adminUserImageURL(list[1]), "no picture, no request")
    }

    func testAUserWithoutAnIdFailsToDecode() {
        XCTAssertThrowsError(try JSONDecoder().decode(AdminUser.self, from: Data(#"{"Name":"x"}"#.utf8)))
    }

    // MARK: - The policy round trip

    func testPolicyRoundTripKeepsEverythingNotChanged() throws {
        let original = try JSONDecoder().decode(AdminUserPolicy.self, from: Data(Self.policyJSON().utf8))
        var edited = original
        edited.setFlag("EnableContentDownloading", false)
        edited.enableAllFolders = false
        edited.enabledFolders = ["lib1"]

        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any])
        let came = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.policyJSON().utf8)) as? [String: Any])
        XCTAssertEqual(Set(sent.keys), Set(came.keys), "no field added or lost")
        XCTAssertEqual(sent["EnableContentDownloading"] as? Bool, false)
        XCTAssertEqual(sent["EnableAllFolders"] as? Bool, false)
        XCTAssertEqual(sent["EnabledFolders"] as? [String], ["lib1"])
        for key in came.keys where !["EnableContentDownloading", "EnableAllFolders", "EnabledFolders"].contains(key) {
            XCTAssertEqual(sent[key] as? NSObject, came[key] as? NSObject, "\(key) changed on the way back")
        }
        // A field this app has never heard of, nested, goes back as it came.
        let future = try XCTUnwrap(sent["FutureField"] as? [String: Any])
        XCTAssertEqual((future["Nested"] as? [Any])?.count, 5)
        // Whole numbers go back as integers (the server's ints refuse 7.0),
        // halves as they are.
        let schedule = try XCTUnwrap((sent["AccessSchedules"] as? [[String: Any]])?.first)
        XCTAssertEqual(schedule["StartHour"] as? Int, 7)
        XCTAssertEqual(schedule["EndHour"] as? Double, 20.5)
        let text = String(decoding: try JSONEncoder().encode(edited), as: UTF8.self)
        XCTAssertTrue(text.contains(#""MaxParentalRating":10"#), text)
        XCTAssertFalse(text.contains("10.0"), text)

        XCTAssertEqual(edited.changedKeys(from: original), ["EnableAllFolders", "EnableContentDownloading", "EnabledFolders"])
    }

    func testRatingAndSchedulesEdit() throws {
        var policy = try JSONDecoder().decode(AdminUserPolicy.self, from: Data(Self.policyJSON().utf8))
        // Clearing the rating sends null, which the server takes as none.
        policy.maxRating = nil
        XCTAssertEqual(policy.raw["MaxParentalRating"], .null)
        XCTAssertNil(policy.raw["MaxParentalSubRating"], "a key that wasn't there stays out")
        XCTAssertNil(policy.maxRating)
        policy.maxRating = AdminRatingLimit(score: 13, subScore: 1)
        XCTAssertEqual(policy.int("MaxParentalRating"), 13)
        XCTAssertEqual(policy.int("MaxParentalSubRating"), 1)

        // A schedule keeps what the server gave it (Id, UserId).
        var schedules = policy.accessSchedules
        XCTAssertEqual(schedules.count, 1)
        XCTAssertEqual(schedules[0].day, .weekday)
        XCTAssertEqual(schedules[0].endHour, 20.5)
        schedules[0].endHour = 21
        schedules.append(AdminAccessSchedule(day: .saturday, startHour: 9, endHour: 12))
        policy.accessSchedules = schedules
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as? [String: Any])
        let out = try XCTUnwrap(sent["AccessSchedules"] as? [[String: Any]])
        XCTAssertEqual(out[0]["Id"] as? Int, 1)
        XCTAssertEqual(out[0]["UserId"] as? String, "u2")
        XCTAssertEqual(out[0]["EndHour"] as? Int, 21)
        XCTAssertEqual(out[1]["DayOfWeek"] as? String, "Saturday")
        XCTAssertNil(out[1]["Id"], "a new one gets its id from the server")
        XCTAssertFalse(AdminAccessSchedule(day: .everyday, startHour: 10, endHour: 9).isValid)
        XCTAssertEqual(AdminAccessSchedule(day: .weekend, startHour: 8, endHour: 24).summary.hasSuffix("to midnight"), true)
    }

    func testClearingWhatWasNeverSetIsNoChange() throws {
        var policy = try JSONDecoder().decode(AdminUserPolicy.self, from: Data(#"{"IsAdministrator":false}"#.utf8))
        let before = policy
        policy.maxRating = nil
        XCTAssertEqual(policy, before)
    }

    func testRatingChoices() throws {
        let json = """
        [{"Name":"Unrated"},{"Name":"G","Value":0,"RatingScore":{"score":0,"subScore":0}},
         {"Name":"TV-G","Value":0,"RatingScore":{"score":0,"subScore":0}},
         {"Name":"PG","Value":10,"RatingScore":{"score":10,"subScore":0}},
         {"Name":"TV-PG-D","Value":10,"RatingScore":{"score":10,"subScore":1}},
         {"Name":"TV-PG","Value":10,"RatingScore":{"score":10,"subScore":0}},
         {"Name":"R","Value":17}]
        """
        let ratings = try JSONDecoder().decode([AdminParentalRating].self, from: Data(json.utf8))
        let choices = AdminRatingChoice.choices(ratings, current: AdminRatingLimit(score: 15, subScore: nil))
        XCTAssertEqual(choices.map(\.title), ["G, TV-G", "PG, TV-PG", "TV-PG-D", "Rated 15", "R"])
        XCTAssertEqual(choices[1].limit, AdminRatingLimit(score: 10, subScore: 0))
        XCTAssertNil(choices[1].limit.subScore, "a sub-score of 0 is none")
        XCTAssertEqual(choices[2].limit.subScore, 1)
    }

    func testLimitsAndBitrate() {
        XCTAssertEqual(AdminBitrate.title(0), "No limit")
        XCTAssertEqual(AdminBitrate.title(8_000_000), "8 Mbps")
        XCTAssertEqual(AdminBitrate.title(1_500_000), "1.5 Mbps")
        XCTAssertTrue(AdminBitrate.options(including: 3_000_000).contains(3_000_000))
        XCTAssertEqual(AdminLimits.attemptsTitle(0), "Server default")
        XCTAssertEqual(AdminLimits.attemptsTitle(-1), "Never lock")
        XCTAssertEqual(AdminLimits.attemptsTitle(1), "1 try")
        XCTAssertEqual(AdminLimits.options(AdminLimits.sessions, including: 7).last, 7)
    }

    // MARK: - Guards

    func testDeleteGuards() throws {
        let all = try server()
        let mine = all[0], otherAdmin = all[1], kid = all[2]
        XCTAssertEqual(AdminUserGuard.deleteRefusal(mine, in: all, selfId: me), .ownAccount("delete"))
        XCTAssertNil(AdminUserGuard.deleteRefusal(otherAdmin, in: all, selfId: me))
        XCTAssertNil(AdminUserGuard.deleteRefusal(kid, in: all, selfId: me))

        // The only enabled administrator, seen by someone else (another
        // administrator, now disabled, can't count).
        let alone = try users([("a1", "only", true, false), ("a2", "off", true, true), ("u2", "kid", false, false)])
        XCTAssertTrue(AdminUserGuard.isLastAdministrator(alone[0], in: alone))
        XCTAssertFalse(AdminUserGuard.isLastAdministrator(alone[1], in: alone), "a disabled one isn't enabled")
        XCTAssertEqual(AdminUserGuard.deleteRefusal(alone[0], in: alone, selfId: "someone"), .lastAdministrator("delete"))
        XCTAssertNil(AdminUserGuard.deleteRefusal(alone[2], in: alone, selfId: "someone"))
    }

    func testPolicyGuards() throws {
        let all = try server()
        let mine = all[0], otherAdmin = all[1], kid = all[2], gone = all[3]

        var demoted = mine.policy; demoted.isAdministrator = false
        XCTAssertEqual(AdminUserGuard.policyRefusal(from: mine.policy, to: demoted, user: mine, in: all, selfId: me),
                       .ownAccount("take administrator away from"))
        var hidden = mine.policy; hidden.isHidden = false
        XCTAssertNil(AdminUserGuard.policyRefusal(from: mine.policy, to: hidden, user: mine, in: all, selfId: me),
                     "other changes to your own account are fine")
        XCTAssertFalse(AdminUserGuard.canDemote(mine, in: all, selfId: me))
        XCTAssertTrue(AdminUserGuard.canDemote(otherAdmin, in: all, selfId: me))

        var otherDemoted = otherAdmin.policy; otherDemoted.isAdministrator = false
        XCTAssertNil(AdminUserGuard.policyRefusal(from: otherAdmin.policy, to: otherDemoted, user: otherAdmin, in: all, selfId: me))

        // Disabling an administrator: refused (the server answers 403), even
        // with the flag taken away in the same save.
        var both = otherAdmin.policy; both.isAdministrator = false; both.isDisabled = true
        XCTAssertEqual(AdminUserGuard.policyRefusal(from: otherAdmin.policy, to: both, user: otherAdmin, in: all, selfId: me),
                       .administratorDisabled)
        var promotedAndOff = kid.policy; promotedAndOff.isAdministrator = true; promotedAndOff.isDisabled = true
        XCTAssertEqual(AdminUserGuard.policyRefusal(from: kid.policy, to: promotedAndOff, user: kid, in: all, selfId: me),
                       .administratorDisabled)
        var kidOff = kid.policy; kidOff.isDisabled = true
        XCTAssertNil(AdminUserGuard.policyRefusal(from: kid.policy, to: kidOff, user: kid, in: all, selfId: me))
        var back = gone.policy; back.isDisabled = false
        XCTAssertNil(AdminUserGuard.policyRefusal(from: gone.policy, to: back, user: gone, in: all, selfId: me))

        // Yourself disabled: refused before anything else.
        var meOff = mine.policy; meOff.isDisabled = true
        XCTAssertEqual(AdminUserGuard.policyRefusal(from: mine.policy, to: meOff, user: mine, in: all, selfId: me),
                       .ownAccount("disable"))

        // The last enabled administrator, by someone else.
        let alone = try users([("a1", "only", true, false), ("u2", "kid", false, false)])
        var lastDemoted = alone[0].policy; lastDemoted.isAdministrator = false
        XCTAssertEqual(AdminUserGuard.policyRefusal(from: alone[0].policy, to: lastDemoted, user: alone[0], in: alone, selfId: "u2"),
                       .lastAdministrator("take administrator away from"))
        XCTAssertFalse(AdminUserGuard.canDemote(alone[0], in: alone, selfId: "u2"))
    }

    func testNameGuards() throws {
        let all = try server()
        XCTAssertEqual(AdminUserGuard.nameRefusal("  ", in: all), .badName("A name is needed."))
        XCTAssertNotNil(AdminUserGuard.nameRefusal("KID", in: all), "names are compared ignoring case, as the server does")
        XCTAssertNil(AdminUserGuard.nameRefusal("kid", in: all, except: "u2"), "keeping your own name is fine")
        XCTAssertNil(AdminUserGuard.nameRefusal("newcomer", in: all))
    }

    func testDeleteNeedsTheNameTyped() throws {
        let kid = try server()[2]
        XCTAssertFalse(AdminUserGuard.deleteConfirmed("", user: kid))
        XCTAssertFalse(AdminUserGuard.deleteConfirmed("ki", user: kid))
        XCTAssertFalse(AdminUserGuard.deleteConfirmed("KID", user: kid), "exactly the name")
        XCTAssertTrue(AdminUserGuard.deleteConfirmed(" kid ", user: kid))
    }

    func testGuardsHoldAtTheClientToo() async throws {
        let all = try server()
        StubURLProtocol.stub("/Users/\(me)", method: "DELETE", status: 204)
        StubURLProtocol.stub("/Users/\(me)/Policy", method: "POST", status: 204)
        do {
            try await client.adminDeleteUser(all[0], among: all)
            XCTFail("deleted this account")
        } catch {
            XCTAssertEqual(error as? AdminUserRefusal, .ownAccount("delete"))
        }
        var demoted = all[0].policy; demoted.isAdministrator = false
        do {
            try await client.adminSavePolicy(demoted, for: all[0], among: all)
            XCTFail("demoted this account")
        } catch {
            XCTAssertEqual(error as? AdminUserRefusal, .ownAccount("take administrator away from"))
        }
        var disabledAdmin = all[1].policy; disabledAdmin.isDisabled = true
        do {
            try await client.adminSavePolicy(disabledAdmin, for: all[1], among: all)
            XCTFail("disabled an administrator")
        } catch {
            XCTAssertEqual(error as? AdminUserRefusal, .administratorDisabled)
        }
        let sent = StubURLProtocol.requests.filter { $0.httpMethod != "GET" }
        XCTAssertTrue(sent.isEmpty, "nothing was sent: \(sent.map { $0.url?.path ?? "" })")
    }

    // MARK: - Requests

    func testSavePolicySendsTheWholePolicy() async throws {
        let all = try server()
        let kid = all[2]
        StubURLProtocol.stub("/Users/u2/Policy", method: "POST", status: 204)
        var policy = kid.policy
        policy.setFlag("EnableContentDownloading", false)
        try await client.adminSavePolicy(policy, for: kid, among: all)
        let sent = try XCTUnwrap(last("POST", "/Users/u2/Policy"))
        let body = try XCTUnwrap(StubURLProtocol.jsonBody(of: sent))
        XCTAssertEqual(body["EnableContentDownloading"] as? Bool, false)
        XCTAssertEqual(body["MaxParentalRating"] as? Int, 10, "an unchanged field went too")
        XCTAssertNotNil(body["FutureField"])
        XCTAssertNotNil(body["AuthenticationProviderId"], "the server refuses a policy without it")
        XCTAssertNotNil(body["PasswordResetProviderId"])
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.url?.path == "/Users/Me" },
                       "someone else's policy doesn't need this account checked")
    }

    func testSavingOwnPolicyRefreshesTheAdministratorFlag() async throws {
        let all = try server()
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users/\(me)/Policy", method: "POST", status: 204)
        // The server now says otherwise (another administrator changed it
        // meanwhile): the app follows the server.
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#)
        var policy = all[0].policy
        policy.isHidden = false
        try await client.adminSavePolicy(policy, for: all[0], among: all)
        XCTAssertNotNil(last("GET", "/Users/Me"), "own policy saved: read it again")
        XCTAssertFalse(client.isAdministrator)
    }

    func testAPolicyRefusalWhileStillAnAdministratorKeepsTheDashboard() async throws {
        let all = try server()
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users/u2/Policy", method: "POST", status: 403)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":true}}"#)
        var policy = all[2].policy
        policy.isHidden = false
        do {
            try await client.adminSavePolicy(policy, for: all[2], among: all)
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertNotEqual(error as? AdminError, .notAdministrator)
            XCTAssertEqual(error.localizedDescription, AdminCopy.policyRefused)
        }
        XCTAssertTrue(client.isAdministrator, "still an administrator: the flag stays")

        // Refused because the account really isn't one any more.
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#)
        do {
            try await client.adminSavePolicy(policy, for: all[2], among: all)
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertFalse(client.isAdministrator)
    }

    func testCreateUser() async throws {
        StubURLProtocol.stub("/Users/New", method: "POST", json: Self.userJSON(id: "n1", name: "aqtest-new"))
        StubURLProtocol.stub("/Users/n1/Policy", method: "POST", status: 204)

        // No password, every library: one request, no Password key at all.
        try await client.adminCreateUser(name: "  aqtest-new ", password: "", libraries: nil)
        let first = try XCTUnwrap(StubURLProtocol.jsonBody(of: XCTUnwrap(last("POST", "/Users/New"))))
        XCTAssertEqual(first["Name"] as? String, "aqtest-new")
        XCTAssertNil(first["Password"])
        XCTAssertNil(last("POST", "/Users/n1/Policy"))

        // A password and chosen libraries: then the policy, whole.
        let user = try await client.adminCreateUser(name: "aqtest-new", password: "s3cret", libraries: ["lib1", "lib2"])
        let second = try XCTUnwrap(StubURLProtocol.jsonBody(of: XCTUnwrap(last("POST", "/Users/New"))))
        XCTAssertEqual(second["Password"] as? String, "s3cret")
        let policy = try XCTUnwrap(StubURLProtocol.jsonBody(of: XCTUnwrap(last("POST", "/Users/n1/Policy"))))
        XCTAssertEqual(policy["EnableAllFolders"] as? Bool, false)
        XCTAssertEqual(policy["EnabledFolders"] as? [String], ["lib1", "lib2"])
        XCTAssertEqual(policy["MaxParentalRating"] as? Int, 10, "the rest of the new user's policy went back as it came")
        XCTAssertEqual(user.policy.enabledFolders, ["lib1", "lib2"])

        XCTAssertFalse(AdminNewUser(name: "a", password: "s3cret").logDescription.contains("s3cret"))
    }

    func testRenameSendsTheUserBackWhole() async throws {
        let all = try server()
        StubURLProtocol.stub("/Users", method: "POST", status: 204)
        try await client.adminRename(all[2], to: " bea ", among: all)
        let sent = try XCTUnwrap(last("POST", "/Users"))
        XCTAssertEqual(query(sent, "userId"), "u2")
        let body = try XCTUnwrap(StubURLProtocol.jsonBody(of: sent))
        XCTAssertEqual(body["Name"] as? String, "bea")
        // The server saves Configuration from this call: it must go back as it was.
        let configuration = try XCTUnwrap(body["Configuration"] as? [String: Any])
        XCTAssertEqual(configuration["HidePlayedInLatest"] as? Bool, false)
        XCTAssertEqual(configuration["OrderedViews"] as? [String], ["a", "b"])
        XCTAssertNotNil((body["Policy"] as? [String: Any])?["AuthenticationProviderId"])
        XCTAssertEqual(client.session?.userName, "stub", "someone else's name: this account unchanged")

        // A name already taken is refused here, before the server's 400.
        do {
            try await client.adminRename(all[2], to: "GONE", among: all)
            XCTFail("renamed onto a taken name")
        } catch {
            XCTAssertNotNil(error as? AdminUserRefusal)
        }

        // Renaming this account renames the saved session too.
        try await client.adminRename(all[0], to: "stub-renamed", among: all)
        XCTAssertEqual(client.session?.userName, "stub-renamed")
    }

    func testPasswordRequests() async throws {
        StubURLProtocol.stub("/Users/Password", method: "POST", status: 204)
        try await client.adminSetPassword("n3w-pass", for: "u2")
        let set = try XCTUnwrap(last("POST", "/Users/Password"))
        XCTAssertEqual(query(set, "userId"), "u2", "never without a user: the server would change this account's")
        let body = try XCTUnwrap(StubURLProtocol.jsonBody(of: set))
        XCTAssertEqual(body["NewPw"] as? String, "n3w-pass")
        XCTAssertNil(body["ResetPassword"])
        XCTAssertNil(body["CurrentPw"], "an administrator needs no current password")
        XCTAssertFalse(set.url?.absoluteString.contains("n3w-pass") ?? true, "the password stays out of the address")

        try await client.adminResetPassword(for: "u2")
        let reset = try XCTUnwrap(StubURLProtocol.jsonBody(of: XCTUnwrap(last("POST", "/Users/Password"))))
        XCTAssertEqual(reset["ResetPassword"] as? Bool, true)
        XCTAssertNil(reset["NewPw"])

        let count = StubURLProtocol.requests.filter { $0.url?.path == "/Users/Password" }.count
        do {
            try await client.adminSetPassword("x", for: " ")
            XCTFail("sent a password with no user")
        } catch {
            XCTAssertEqual(error as? AdminUserRefusal, .noUser)
        }
        XCTAssertEqual(StubURLProtocol.requests.filter { $0.url?.path == "/Users/Password" }.count, count, "nothing was sent")
    }

    func testDeleteUser() async throws {
        let all = try server()
        StubURLProtocol.stub("/Users/u2", method: "DELETE", status: 204)
        try await client.adminDeleteUser(all[2], among: all)
        XCTAssertNotNil(last("DELETE", "/Users/u2"))
    }

    /// The Users list hears of a delete: on a Mac it doesn't appear again
    /// when the user's page closes, and kept the deleted row (2026-12-17).
    func testDeleteUserTellsTheUsersList() async throws {
        let all = try server()
        StubURLProtocol.stub("/Users/u2", method: "DELETE", status: 204)
        let heard = expectation(forNotification: .adminUsersChanged, object: nil)
        try await client.adminDeleteUser(all[2], among: all)
        await fulfillment(of: [heard], timeout: 2)
    }

    func testRefusedDeleteTellsNoOne() async throws {
        let all = try server()
        StubURLProtocol.stub("/Users/u2", method: "DELETE", status: 500)
        let heard = expectation(forNotification: .adminUsersChanged, object: nil)
        heard.isInverted = true
        _ = try? await client.adminDeleteUser(all[2], among: all)
        await fulfillment(of: [heard], timeout: 0.5)
    }

    func testRefusedUsersListDropsTheFlag() async throws {
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Library/MediaFolders", status: 403)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#) // the server says so
        do {
            _ = try await client.adminLibraries()
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertFalse(client.isAdministrator)
    }

    func testLibrariesAndChannels() async throws {
        StubURLProtocol.stub("/Library/MediaFolders", json: """
        {"Items":[{"Name":"TV Shows","Id":"t","CollectionType":"tvshows"},{"Name":"Movies","Id":"m","CollectionType":"movies"}],"TotalRecordCount":2}
        """)
        StubURLProtocol.stub("/Channels", json: #"{"Items":[],"TotalRecordCount":0,"StartIndex":0}"#)
        let libraries = try await client.adminLibraries()
        XCTAssertEqual(libraries.map(\.name), ["Movies", "TV Shows"])
        XCTAssertEqual(query(last("GET", "/Library/MediaFolders"), "isHidden"), "false")
        let channels = try await client.adminChannels()
        XCTAssertTrue(channels.isEmpty)
    }

    func testUsersPageIsNotOnAppleTV() {
        #if os(tvOS)
        XCTAssertFalse(AdminPage.groups.flatMap { $0 }.contains(.users))
        #else
        XCTAssertTrue(AdminPage.groups.contains([.users]))
        #endif
    }
}
