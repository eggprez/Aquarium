//  The server dashboard's users (phase 3): list, add, rename, policy,
//  password, delete.
//
//  Every call goes through `adminRequest`, apart from the policy save's
//  refusal (below). The guards in `AdminUserGuard` are checked here as well
//  as on the pages, so no screen can send what they refuse. Endpoints, verbs
//  and bodies were checked against Jellyfin 12.2.0 on 2026-12-05; what they
//  answer is noted in `AdminUserModels.swift`.
//
//  Passwords go in a request body and nowhere else: never a log line, a
//  toast, the diagnostic log or anything kept.

import Foundation

extension JellyfinClient {
    /// The signed-in account's user id.
    var ownUserId: String? { session?.userId }

    /// Every user on the server, administrators first.
    func adminUsers() async throws -> [AdminUser] {
        AdminUser.ordered(try await adminGet([AdminUser].self, "/Users"))
    }

    func adminUser(_ id: String) async throws -> AdminUser {
        try await adminGet(AdminUser.self, "/Users/\(Self.pathId(id))")
    }

    /// The libraries a user can be given, by name.
    func adminLibraries() async throws -> [AdminLibrary] {
        let page = try await adminGet(AdminLibraryPage.self, "/Library/MediaFolders?isHidden=false")
        return (page.Items ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The server's channels; empty on most servers.
    func adminChannels() async throws -> [AdminChannel] {
        let page = try await adminGet(AdminChannelPage.self, "/Channels")
        return page.Items ?? []
    }

    func adminParentalRatings() async throws -> [AdminParentalRating] {
        try await adminGet([AdminParentalRating].self, "/Localization/ParentalRatings")
    }

    /// Add a user, then, when `libraries` is given, keep them to those.
    /// Answers the new user as the server has it.
    @discardableResult
    func adminCreateUser(name: String, password: String, libraries: [String]?) async throws -> AdminUser {
        let body = AdminNewUser(name: name, password: password)
        if let refusal = AdminUserGuard.nameRefusal(body.Name, in: []) { throw refusal }
        let data = try await adminRequest("/Users/New", method: "POST", body: body)
        var user = try await Self.decode(AdminUser.self, from: data)
        if let libraries {
            var policy = user.policy
            policy.enableAllFolders = false
            policy.enabledFolders = libraries
            try await adminSendPolicy(policy, for: user.Id)
            user.policy = policy
        }
        return user
    }

    /// Rename a user: sent back whole, as the server wants (see the notes).
    func adminRename(_ user: AdminUser, to name: String, among users: [AdminUser]) async throws {
        if let refusal = AdminUserGuard.nameRefusal(name, in: users, except: user.Id) { throw refusal }
        try await adminRequest("/Users?\(Self.query(["userId": user.Id]))", method: "POST", body: user.renamed(name))
        NotificationCenter.default.post(name: .adminUsersChanged, object: nil)
        if user.Id == ownUserId, var own = prefs.session, own.userId == user.Id {
            own.userName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            prefs.session = own
        }
    }

    /// Save a user's policy: `policy` is what the server sent with the
    /// page's changes made, so fields this app doesn't model go back as they
    /// were. `users` is the server's list, for the last-administrator guard.
    func adminSavePolicy(_ policy: AdminUserPolicy, for user: AdminUser, among users: [AdminUser]) async throws {
        if let refusal = AdminUserGuard.policyRefusal(from: user.policy, to: policy, user: user,
                                                      in: users, selfId: ownUserId) {
            throw refusal
        }
        try await adminSendPolicy(policy, for: user.Id)
        // The signed-in account's own policy is where the app reads whether
        // it is an administrator; read it again.
        if user.Id == ownUserId { await refreshAdministrator() }
    }

    /// `POST /Users/{id}/Policy`. The server answers 403 both to someone who
    /// isn't an administrator and to a save it won't take (disabling an
    /// administrator), so it says the save was refused when `/Users/Me` still
    /// answers administrator.
    func adminSendPolicy(_ policy: AdminUserPolicy, for userId: String) async throws {
        let key = session?.accountKey
        do {
            try await request("/Users/\(Self.pathId(userId))/Policy", method: "POST", body: policy, countsForOffline: false)
        } catch APIError.server(let status, let path) where status == 401 || status == 403 {
            throw await adminRefusal(status: status, path: path, key: key, stillAdministrator: AdminCopy.policyRefused)
        }
    }

    /// Set a user's password. Never without a user id: the server would
    /// change the caller's own.
    func adminSetPassword(_ password: String, for userId: String) async throws {
        try await adminPassword(.set(password), for: userId)
    }

    /// Take a user's password away: they sign in with none.
    func adminResetPassword(for userId: String) async throws {
        try await adminPassword(.reset, for: userId)
    }

    private func adminPassword(_ change: AdminPasswordChange, for userId: String) async throws {
        guard !userId.trimmingCharacters(in: .whitespaces).isEmpty else { throw AdminUserRefusal.noUser }
        try await adminRequest("/Users/Password?\(Self.query(["userId": userId]))", method: "POST", body: change)
    }

    /// Delete a user, unless it's this account or the last administrator.
    func adminDeleteUser(_ user: AdminUser, among users: [AdminUser]) async throws {
        if let refusal = AdminUserGuard.deleteRefusal(user, in: users, selfId: ownUserId) { throw refusal }
        try await adminRequest("/Users/\(Self.pathId(user.Id))", method: "DELETE")
        NotificationCenter.default.post(name: .adminUsersChanged, object: nil)
    }

    /// A user's picture, or nil when they have none.
    func adminUserImageURL(_ user: AdminUser, width: Int = 120) -> URL? {
        guard let server = session?.server, let tag = user.PrimaryImageTag, !tag.isEmpty else { return nil }
        return URL(string: "\(server)/UserImage?\(Self.query(["userId": user.Id, "tag": tag, "maxWidth": String(width), "quality": "90"]))")
    }
}

extension Notification.Name {
    /// A user deleted or renamed: the Users list reloads. Coming back to it
    /// isn't enough on a Mac, where the page doesn't appear again when the
    /// user's page above it closes (the deleted row stayed, 2026-12-17).
    static let adminUsersChanged = Notification.Name("AquariumAdminUsersChanged")
}
