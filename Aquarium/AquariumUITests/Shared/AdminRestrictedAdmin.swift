//  A throwaway administrator who, like many real ones, isn't given every
//  library and may not control other people's sessions.
//
//  On 2026-12-05 such an administrator (a real 12.4.0 server, not given the
//  Recordings library) was turned out of the whole dashboard by opening
//  Libraries: the count of a library it isn't given answers 401, and the app
//  took that for "not an administrator". The dashboard tests ran as
//  suite-admin, who is given everything, so nothing caught it. These tests
//  walk the dashboard as this account instead.
//
//  The account is an `AdminTestUser` (`aqtest-ui-<suite>-<epoch>`), made and
//  deleted through suite-admin's API; `AdminTestUser.sweep` clears one a
//  crashed run left. Its password is made here and never logged.

import Foundation
import XCTest

enum AdminRestrictedAdmin {
    /// Libraries this administrator isn't given: both exist on the QA server.
    static let notGiven = ["Books", "Music"]

    /// Every dashboard page on iPhone, iPad and Mac, by its row's name.
    static let pages = ["overview", "sessions", "activity", "logs", "tasks", "devices", "users",
                        "libraries", "plugins", "apiKeys", "backups",
                        "general", "playback", "networking", "branding", "liveTV"]

    /// Makes the account: an administrator, given every library but
    /// `notGiven`, with no control of other people's sessions and no
    /// channels. Answers it for `launch(account:)`.
    static func make(_ adminAPI: JellyfinAPI) throws -> QA.Account {
        AdminTestUser.sweep(adminAPI)
        let name = AdminTestUser.freshName()
        let password = UUID().uuidString
        let data = try adminAPI.request("POST", "/Users/New", body: ["Name": name, "Password": password])
        guard let user = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = user["Id"] as? String,
              var policy = user["Policy"] as? [String: Any]
        else { throw JellyfinAPI.Failure.noAnswer("/Users/New") }

        let folders = (try adminAPI.json("/Library/MediaFolders?isHidden=false") as? [String: Any])?["Items"] as? [[String: Any]] ?? []
        let given = folders.filter { !notGiven.contains($0["Name"] as? String ?? "") }.compactMap { $0["Id"] as? String }
        XCTAssertEqual(folders.count - given.count, notGiven.count, "the QA server should have \(notGiven)")
        policy["IsAdministrator"] = true
        policy["EnableAllFolders"] = false
        policy["EnabledFolders"] = given
        policy["EnableAllChannels"] = false
        policy["EnabledChannels"] = [String]()
        policy["EnableRemoteControlOfOtherUsers"] = false
        _ = try adminAPI.request("POST", "/Users/\(id)/Policy", body: policy)
        return QA.Account(name: name, password: password)
    }

    static func delete(_ account: QA.Account?, _ adminAPI: JellyfinAPI?) {
        guard let account, let adminAPI else { return }
        AdminTestUser.delete(named: account.name, adminAPI)
    }

    /// Whether the server still has the account as an administrator: a
    /// dashboard that closed while this is true closed by mistake.
    static func isAdministrator(_ account: QA.Account, _ adminAPI: JellyfinAPI) -> Bool {
        AdminTestUser.policy(named: account.name, adminAPI)?["IsAdministrator"] as? Bool == true
    }
}
