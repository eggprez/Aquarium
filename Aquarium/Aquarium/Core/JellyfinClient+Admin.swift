//  The server dashboard's calls, and whether the account may make them.
//
//  Whether the signed-in account is an administrator is the server's
//  `Policy.IsAdministrator` from `/Users/Me`, asked whenever the connection
//  is checked: at launch, after a sign-in or an account switch, and on coming
//  back to the foreground (`AppModel.performConnectivityRefresh`). It is kept
//  per account and on disk, so the Server Dashboard rows are there in the
//  first frame rather than appearing a beat later.
//
//  The server stays the authority, but a 401 or 403 on one admin call is not
//  its verdict: a reverse proxy, a plugin, a token being renewed or a save
//  the server won't take all answer the same. So a refusal asks `/Users/Me`
//  again, and only its answer that this account isn't an administrator
//  drops the flag: the rows leave the Account page and an open page says
//  so in a sentence. Until 2026-12-05 one refusal closed the dashboard, and
//  an administrator was turned out of Users on a real server (12.4.0).
//
//  Checked against Jellyfin 12.2.0 (2026-12-05). Worth knowing:
//  - `/System/Info` and `/Sessions` answer an ordinary account too (200):
//    the first with the same facts, the second with only that account's own
//    sessions. So neither tells an administrator from anyone else; the
//    dashboard is gated on the flag, and only `/System/Info/Storage`,
//    `/System/ActivityLog/Entries` and `/System/Logs[/Log]` answer 403.
//  - `/Sessions` with no `activeWithinSeconds` lists every device that ever
//    signed in (hundreds on a busy server); the web dashboard asks for 960.
//  - `/System/Logs/Log?name=` answers text/plain, 404 for an unknown name.

import Foundation

/// Where the administrator flags are kept between launches.
enum AdminFlags {
    static let key = "administratorAccounts"

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func save(_ accounts: Set<String>) {
        UserDefaults.standard.set(accounts.sorted(), forKey: key)
    }
}

/// An admin call the server turned down because this account isn't, or is
/// no longer, an administrator.
enum AdminError: LocalizedError, Equatable {
    case notAdministrator

    var errorDescription: String? {
        "This account isn't an administrator on this server any more, so the dashboard is closed."
    }
}

extension JellyfinClient {
    /// Whether the signed-in account is an administrator, as the server last
    /// said. Views gate the dashboard on this; the server still refuses.
    var isAdministrator: Bool {
        guard let key = session?.accountKey else { return false }
        return administratorAccounts.contains(key)
    }

    /// Ask the server whether this account is an administrator. An answer
    /// sets the flag either way; no answer (offline, a server error) leaves
    /// it as it was, since the last answer is still the best one there is.
    func refreshAdministrator() async {
        guard let key = session?.accountKey else { return }
        guard let me = try? await get(AdminMe.self, "/Users/Me", countsForOffline: false) else { return }
        // The account may have changed while the answer was on its way.
        guard session?.accountKey == key else { return }
        setAdministrator(me.isAdministrator, for: key)
        // The same answer says what the account may convert.
        if self === JellyfinClient.shared { TranscodeAccess.shared.record(policy: me.transcodePolicy, for: key) }
    }

    /// Record the server's answer for one account.
    func setAdministrator(_ isAdmin: Bool, for key: String) {
        var flags = administratorAccounts
        if isAdmin { flags.insert(key) } else { flags.remove(key) }
        guard flags != administratorAccounts else { return }
        administratorAccounts = flags
        AdminFlags.save(flags)
    }

    // MARK: - Calls

    /// `/System/Info`: name, version, status, paths.
    func adminSystemInfo() async throws -> AdminSystemInfo {
        try await adminGet(AdminSystemInfo.self, "/System/Info")
    }

    /// `/System/Info/Storage`, or nil on a server too old to have it (before
    /// 10.11), which answers 404.
    func adminStorage() async throws -> AdminStorage? {
        do {
            return try await adminGet(AdminStorage.self, "/System/Info/Storage")
        } catch APIError.server(let status, _) where status == 404 {
            return nil
        }
    }

    /// The seconds `adminSessions` looks back, as the web dashboard does.
    static let adminSessionWindow = 960

    /// Every session seen in the last 16 minutes, playing ones first, then
    /// the most recently active.
    func adminSessions() async throws -> [AdminSession] {
        let all = try await adminGet([AdminSession].self, "/Sessions?activeWithinSeconds=\(Self.adminSessionWindow)")
        return Self.ordered(all)
    }

    /// Playing first, then by last activity, newest first.
    nonisolated static func ordered(_ sessions: [AdminSession]) -> [AdminSession] {
        sessions.sorted { a, b in
            if a.isPlaying != b.isPlaying { return a.isPlaying }
            return (Format.parseDate(a.LastActivityDate) ?? .distantPast) > (Format.parseDate(b.LastActivityDate) ?? .distantPast)
        }
    }

    /// One page of the activity log, newest first.
    func adminActivity(start: Int, limit: Int = 50) async throws -> AdminActivityPage {
        try await adminGet(AdminActivityPage.self, "/System/ActivityLog/Entries?startIndex=\(start)&limit=\(limit)")
    }

    /// The server's log files, newest first.
    func adminLogFiles() async throws -> [AdminLogFile] {
        let files = try await adminGet([AdminLogFile].self, "/System/Logs")
        return files.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
    }

    /// One log file, whole.
    func adminLog(named name: String) async throws -> Data {
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "name", value: name)]
        return try await adminRequest("/System/Logs/Log?\(comps.percentEncodedQuery ?? "")", timeout: 60)
    }

    // MARK: - The one door

    func adminGet<T: Decodable & Sendable>(_ type: T.Type, _ path: String, timeout: TimeInterval? = nil) async throws -> T {
        let data = try await adminRequest(path, timeout: timeout)
        do {
            return try await Self.decode(T.self, from: data)
        } catch {
            throw APIError.message("The server sent something this app couldn't read")
        }
    }

    /// An admin request. A refusal drops the flag for the account that made
    /// it, and comes back as `AdminError.notAdministrator`. Admin calls never
    /// count towards going offline: a slow log download is not a dead server.
    @discardableResult
    func adminRequest(_ path: String, method: String = "GET", body: (any Encodable)? = nil,
                      timeout: TimeInterval? = nil,
                      stillAdministrator: String = AdminCopy.refusedAnyway) async throws -> Data {
        let key = session?.accountKey
        do {
            return try await request(path, method: method, body: body, countsForOffline: false, timeout: timeout)
        } catch APIError.server(let status, let refusedPath) where status == 401 || status == 403 {
            throw await adminRefusal(status: status, path: refusedPath, key: key, stillAdministrator: stillAdministrator)
        }
    }

    /// What a 401 or 403 on an admin call comes to, once `/Users/Me` has
    /// been asked. Not an administrator: the flag drops and the dashboard
    /// closes. Still one: the call alone failed, in `stillAdministrator`'s
    /// words. No answer: the refusal as it came, and the flag as it was.
    func adminRefusal(status: Int, path: String, key: String?,
                      stillAdministrator: String = AdminCopy.refusedAnyway) async -> Error {
        guard let me = try? await get(AdminMe.self, "/Users/Me", countsForOffline: false) else {
            return APIError.server(status: status, path: path)
        }
        if me.isAdministrator { return APIError.message(stillAdministrator) }
        if let key, session?.accountKey == key { setAdministrator(false, for: key) }
        return AdminError.notAdministrator
    }
}
