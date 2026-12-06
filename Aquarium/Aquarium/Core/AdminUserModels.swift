//  The server dashboard's phase 3: users, their policies and passwords.
//
//  Checked against Jellyfin 12.2.0 (the QA server's /api-docs/openapi.json
//  and live calls on throwaway users) on 2026-12-05. Worth knowing:
//  - `POST /Users/{id}/Policy` takes the whole `UserPolicy`. A field left out
//    goes back to the server's default (an unrated-items block, a parental
//    rating, chosen libraries: all lost), and the two provider ids are
//    required (400 without them). So a save here sends back every field the
//    server sent, with only the changed ones altered (`AdminUserPolicy`
//    keeps the JSON as it came). `null` removes `MaxParentalRating` and
//    `MaxParentalSubRating`.
//  - The server refuses to disable an administrator with a **403**
//    ("Administrators cannot be disabled."), judged on the account as it is
//    saved now: taking the flag away and disabling in one save is refused
//    too. A 403 otherwise means "not an administrator", so the app never
//    sends that save (`AdminUserGuard`).
//  - The server lets an administrator delete their own account, take away
//    their own administrator flag, and (when it isn't one yet) make an
//    account an administrator and disabled at once. The app's guards are
//    the only thing standing in the way of the first two.
//  - `POST /Users?userId=` renames, and also saves the `Configuration` it is
//    sent (the account's own playback settings), ignoring `Policy`; it still
//    validates `Policy`'s provider ids. So a rename sends the user back as it
//    came with only `Name` changed. A name already taken answers 400
//    ("Error processing request.").
//  - `POST /Users/New {Name, Password?}` answers the new user; 400 for a name
//    already taken. New users can see every library: the chosen ones are a
//    policy save after it.
//  - `POST /Users/Password?userId=` with `{NewPw}` sets a password (an
//    administrator needs no current one); `{ResetPassword: true}` clears it.
//    **Without `userId` it changes the caller's own password**, so the app
//    never sends it without one. Unknown id: 404.
//  - `HasPassword` and `HasConfiguredPassword` are true for every account on
//    12.x, with a password or without, so the app doesn't say which.
//  - `GET /Users` and `GET /Users/{id}` answer an ordinary account too (the
//    first with only itself), so they say nothing about being an
//    administrator; `/Library/MediaFolders` answers 403.
//  - `GET /Localization/ParentalRatings` lists ratings with a
//    `RatingScore {score, subScore}`; the policy keeps the score in
//    `MaxParentalRating` and the sub-score in `MaxParentalSubRating`.
//    "Unrated" has no score.
//  - `AccessSchedules` come back with an `Id` and `UserId` the server gives
//    them; `DayOfWeek` takes the weekdays, Everyday, Weekday and Weekend;
//    hours are decimals (20.5 is half past eight in the evening).
//  - `/Channels` lists the server's channels (plugin channels; empty on the
//    QA server); the policy's `EnabledChannels` holds their ids.

import Foundation

// MARK: - JSON as it came

/// Any JSON value, kept exactly so it can be sent back unchanged.
enum JSONValue: Codable, Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            // Whole numbers go back as integers: the server's ints refuse 5.0.
            if n.rounded() == n, abs(n) < 9.0e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var number: Double? { if case .number(let n) = self { return n }; return nil }
    var string: String? { if case .string(let s) = self { return s }; return nil }
    var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    var strings: [String] { (array ?? []).compactMap(\.string) }
}

// MARK: - A user

/// A user as `/Users` lists them. `raw` is the whole object as the server
/// sent it, which a rename sends back (see the notes above).
struct AdminUser: Decodable, Sendable, Identifiable, Hashable {
    var Id: String
    var Name: String
    var PrimaryImageTag: String?
    var LastLoginDate: String?
    var LastActivityDate: String?
    var policy: AdminUserPolicy
    var raw: [String: JSONValue]

    var id: String { Id }

    var isAdministrator: Bool { policy.isAdministrator }
    var isDisabled: Bool { policy.isDisabled }
    var isHidden: Bool { policy.isHidden }
    var lastActive: Date? { Format.parseDate(LastActivityDate) ?? Format.parseDate(LastLoginDate) }

    init(from decoder: any Decoder) throws {
        raw = try [String: JSONValue](from: decoder)
        guard let id = raw["Id"]?.string, !id.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "A user without an Id"))
        }
        Id = id
        Name = raw["Name"]?.string ?? ""
        PrimaryImageTag = raw["PrimaryImageTag"]?.string
        LastLoginDate = raw["LastLoginDate"]?.string
        LastActivityDate = raw["LastActivityDate"]?.string
        policy = AdminUserPolicy(raw: raw["Policy"]?.object ?? [:])
    }

    /// What `POST /Users?userId=` is sent to rename: the user as it came,
    /// its own settings untouched, with the new name.
    func renamed(_ name: String) -> [String: JSONValue] {
        var out = raw
        out["Name"] = .string(name.trimmingCharacters(in: .whitespacesAndNewlines))
        return out
    }

    /// Administrators first, then by name; disabled accounts last.
    nonisolated static func ordered(_ users: [AdminUser]) -> [AdminUser] {
        users.sorted { a, b in
            if a.isDisabled != b.isDisabled { return !a.isDisabled }
            if a.isAdministrator != b.isAdministrator { return a.isAdministrator }
            return a.Name.localizedStandardCompare(b.Name) == .orderedAscending
        }
    }
}

// MARK: - The policy

/// A user's policy as the server sent it, every field kept, with typed
/// access to the fields this app edits. Encodes back to the same JSON with
/// only what was changed altered.
struct AdminUserPolicy: Codable, Sendable, Hashable {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }

    init(from decoder: any Decoder) throws {
        raw = try [String: JSONValue](from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try raw.encode(to: encoder)
    }

    // Generic access. A missing flag reads as the server's own default.

    func flag(_ key: String, default value: Bool = false) -> Bool { raw[key]?.bool ?? value }
    mutating func setFlag(_ key: String, _ value: Bool) { raw[key] = .bool(value) }

    func int(_ key: String) -> Int? { raw[key]?.number.map { Int($0) } }
    /// nil sends `null`, which the server takes as "none"; a key that wasn't
    /// there stays out, so clearing what was never set isn't a change.
    mutating func setInt(_ key: String, _ value: Int?) {
        if let value { raw[key] = .number(Double(value)) } else if raw[key] != nil { raw[key] = .null }
    }

    func list(_ key: String) -> [String] { raw[key]?.strings ?? [] }
    mutating func setList(_ key: String, _ value: [String]) { raw[key] = .array(value.map { .string($0) }) }

    // The fields the pages edit.

    var isAdministrator: Bool {
        get { flag("IsAdministrator") }
        set { setFlag("IsAdministrator", newValue) }
    }
    var isDisabled: Bool {
        get { flag("IsDisabled") }
        set { setFlag("IsDisabled", newValue) }
    }
    var isHidden: Bool {
        get { flag("IsHidden") }
        set { setFlag("IsHidden", newValue) }
    }
    var enableAllFolders: Bool {
        get { flag("EnableAllFolders", default: true) }
        set { setFlag("EnableAllFolders", newValue) }
    }
    var enabledFolders: [String] {
        get { list("EnabledFolders") }
        set { setList("EnabledFolders", newValue) }
    }
    var enableAllDevices: Bool {
        get { flag("EnableAllDevices", default: true) }
        set { setFlag("EnableAllDevices", newValue) }
    }
    var enabledDevices: [String] {
        get { list("EnabledDevices") }
        set { setList("EnabledDevices", newValue) }
    }
    var enableAllChannels: Bool {
        get { flag("EnableAllChannels", default: true) }
        set { setFlag("EnableAllChannels", newValue) }
    }
    var enabledChannels: [String] {
        get { list("EnabledChannels") }
        set { setList("EnabledChannels", newValue) }
    }
    var blockedTags: [String] {
        get { list("BlockedTags") }
        set { setList("BlockedTags", newValue) }
    }
    var allowedTags: [String] {
        get { list("AllowedTags") }
        set { setList("AllowedTags", newValue) }
    }
    var blockUnratedItems: [String] {
        get { list("BlockUnratedItems") }
        set { setList("BlockUnratedItems", newValue) }
    }
    /// Sends bits per second; 0 is no limit.
    var remoteBitrateLimit: Int {
        get { int("RemoteClientBitrateLimit") ?? 0 }
        set { setInt("RemoteClientBitrateLimit", max(0, newValue)) }
    }
    /// 0 is the server's default (three tries for an ordinary account, five
    /// for an administrator); -1 never locks the account.
    var loginAttemptsBeforeLockout: Int {
        get { int("LoginAttemptsBeforeLockout") ?? 0 }
        set { setInt("LoginAttemptsBeforeLockout", newValue) }
    }
    /// 0 is no limit.
    var maxActiveSessions: Int {
        get { int("MaxActiveSessions") ?? 0 }
        set { setInt("MaxActiveSessions", max(0, newValue)) }
    }
    var syncPlayAccess: AdminSyncPlayAccess {
        get { AdminSyncPlayAccess(rawValue: raw["SyncPlayAccess"]?.string ?? "") ?? .createAndJoin }
        set { raw["SyncPlayAccess"] = .string(newValue.rawValue) }
    }
    /// The highest rating allowed, as score and sub-score; nil is no limit.
    var maxRating: AdminRatingLimit? {
        get {
            guard let score = int("MaxParentalRating") else { return nil }
            return AdminRatingLimit(score: score, subScore: int("MaxParentalSubRating"))
        }
        set {
            setInt("MaxParentalRating", newValue?.score)
            setInt("MaxParentalSubRating", newValue?.subScore)
        }
    }
    var accessSchedules: [AdminAccessSchedule] {
        get { (raw["AccessSchedules"]?.array ?? []).compactMap(AdminAccessSchedule.init(json:)) }
        set { raw["AccessSchedules"] = .array(newValue.map(\.json)) }
    }

    /// The fields that differ between two policies, by key, for a log line
    /// or a test: never values.
    func changedKeys(from other: AdminUserPolicy) -> [String] {
        Set(raw.keys).union(other.raw.keys).filter { raw[$0] != other.raw[$0] }.sorted()
    }
}

/// The on/off permissions on the Profile page, in the order shown, each with
/// a clear name and a line about it.
struct AdminPermission: Identifiable, Hashable, Sendable {
    let key: String
    let title: String
    let note: String
    let defaultValue: Bool
    var id: String { key }

    static let groups: [(title: String, permissions: [AdminPermission])] = [
        ("Playback", [
            .init(key: "EnableMediaPlayback", title: "Play media", note: "Watch and listen at all.", defaultValue: true),
            .init(key: "EnableAudioPlaybackTranscoding", title: "Convert audio while playing", note: "The server may convert audio a device can't play.", defaultValue: true),
            .init(key: "EnableVideoPlaybackTranscoding", title: "Convert video while playing", note: "The server may convert video a device can't play. It takes the most power.", defaultValue: true),
            .init(key: "EnablePlaybackRemuxing", title: "Repackage without converting", note: "Change the container only, which costs little.", defaultValue: true),
            .init(key: "ForceRemoteSourceTranscoding", title: "Always convert remote sources", note: "Convert streams from outside the server, such as Live TV.", defaultValue: false),
        ]),
        ("Remote control", [
            .init(key: "EnableRemoteControlOfOtherUsers", title: "Control other people's sessions", note: "Play, pause and send to anyone's devices.", defaultValue: false),
            .init(key: "EnableSharedDeviceControl", title: "Control shared devices", note: "Devices any account may use, such as a DLNA speaker.", defaultValue: true),
        ]),
        ("Downloads and deletion", [
            .init(key: "EnableContentDownloading", title: "Download", note: "Save films, episodes and music to a device.", defaultValue: true),
            .init(key: "EnableSyncTranscoding", title: "Convert downloads", note: "Download in a smaller or more compatible format.", defaultValue: true),
            .init(key: "EnableContentDeletion", title: "Delete media", note: "Remove files from the server's libraries.", defaultValue: false),
        ]),
        ("Live TV", [
            .init(key: "EnableLiveTvAccess", title: "Watch Live TV", note: "Channels, the guide and recordings.", defaultValue: true),
            .init(key: "EnableLiveTvManagement", title: "Manage recordings", note: "Schedule and delete recordings.", defaultValue: false),
        ]),
        ("Management", [
            .init(key: "EnableCollectionManagement", title: "Manage collections", note: "Make and change collections.", defaultValue: false),
            .init(key: "EnableSubtitleManagement", title: "Manage subtitles", note: "Search for, add and delete subtitles.", defaultValue: false),
            .init(key: "EnableLyricManagement", title: "Manage lyrics", note: "Search for, add and delete lyrics.", defaultValue: false),
            .init(key: "EnableUserPreferenceAccess", title: "Change own settings", note: "Their own display and playback settings.", defaultValue: true),
            .init(key: "EnablePublicSharing", title: "Share publicly", note: "Make links others can open without an account.", defaultValue: true),
        ]),
    ]
}

enum AdminSyncPlayAccess: String, CaseIterable, Identifiable, Sendable {
    case createAndJoin = "CreateAndJoinGroups"
    case join = "JoinGroups"
    case none = "None"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .createAndJoin: "Start and join groups"
        case .join: "Join groups only"
        case .none: "No SyncPlay"
        }
    }
}

/// The sign-in attempt and session-limit choices.
enum AdminLimits {
    static let attempts: [Int] = [0, -1, 1, 2, 3, 5, 10, 20]
    static let sessions: [Int] = [0, 1, 2, 3, 4, 5, 10]

    static func attemptsTitle(_ n: Int) -> String {
        switch n {
        case 0: "Server default"
        case ..<0: "Never lock"
        case 1: "1 try"
        default: "\(n) tries"
        }
    }

    static func sessionsTitle(_ n: Int) -> String {
        n <= 0 ? "No limit" : "\(n)"
    }

    /// A list with `current` among it, should the server hold another.
    static func options(_ list: [Int], including current: Int) -> [Int] {
        list.contains(current) ? list : list + [current]
    }
}

/// The remote-bitrate choices, in bits per second; 0 first for none.
enum AdminBitrate {
    static let choices: [Int] = [0, 1_000_000, 2_000_000, 4_000_000, 8_000_000, 12_000_000, 20_000_000, 40_000_000, 60_000_000, 120_000_000]

    static func title(_ bits: Int) -> String {
        guard bits > 0 else { return "No limit" }
        let mbps = Double(bits) / 1_000_000
        return mbps.rounded() == mbps ? "\(Int(mbps)) Mbps" : String(format: "%.1f Mbps", mbps)
    }

    /// The choices with `current` among them, should the server hold another.
    static func options(including current: Int) -> [Int] {
        choices.contains(current) ? choices : (choices + [current]).sorted()
    }
}

/// The kinds of unrated item a user can be kept from, as the server names
/// them (`UnratedItem`).
enum AdminUnratedKind: String, CaseIterable, Identifiable, Sendable {
    case movie = "Movie"
    case trailer = "Trailer"
    case series = "Series"
    case music = "Music"
    case book = "Book"
    case liveTvChannel = "LiveTvChannel"
    case liveTvProgram = "LiveTvProgram"
    case channelContent = "ChannelContent"
    case other = "Other"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .movie: "Films"
        case .trailer: "Trailers"
        case .series: "Shows"
        case .music: "Music"
        case .book: "Books"
        case .liveTvChannel: "Live TV channels"
        case .liveTvProgram: "Live TV programmes"
        case .channelContent: "Channel content"
        case .other: "Everything else"
        }
    }
}

// MARK: - Parental ratings

/// `/Localization/ParentalRatings`: one rating with its score, if any.
struct AdminParentalRating: Decodable, Sendable, Hashable {
    var Name: String?
    var Value: Int?
    var RatingScore: Score?

    struct Score: Decodable, Sendable, Hashable {
        var score: Int?
        var subScore: Int?
    }

    var limit: AdminRatingLimit? {
        if let s = RatingScore?.score { return AdminRatingLimit(score: s, subScore: RatingScore?.subScore) }
        return Value.map { AdminRatingLimit(score: $0, subScore: nil) }
    }
}

/// The most a user may see: a score and, under it, a sub-score. A sub-score
/// of 0 is the same as none.
struct AdminRatingLimit: Hashable, Sendable {
    var score: Int
    var subScore: Int?

    init(score: Int, subScore: Int?) {
        self.score = score
        self.subScore = (subScore ?? 0) == 0 ? nil : subScore
    }
}

/// One choice in the maximum-rating picker: every rating that shares a limit,
/// named together ("PG, TV-PG").
struct AdminRatingChoice: Identifiable, Hashable, Sendable {
    var limit: AdminRatingLimit
    var names: [String]
    var id: String { "\(limit.score).\(limit.subScore ?? 0)" }
    var title: String { names.prefix(4).joined(separator: ", ") + (names.count > 4 ? "…" : "") }

    /// The server's list as choices, lowest first; ratings without a score
    /// (Unrated) left out. `current` is kept among them should the server's
    /// list not have it.
    nonisolated static func choices(_ ratings: [AdminParentalRating], current: AdminRatingLimit? = nil) -> [AdminRatingChoice] {
        var out: [AdminRatingChoice] = []
        for rating in ratings {
            guard let limit = rating.limit, let name = rating.Name, !name.isEmpty else { continue }
            if let i = out.firstIndex(where: { $0.limit == limit }) {
                if !out[i].names.contains(name) { out[i].names.append(name) }
            } else {
                out.append(AdminRatingChoice(limit: limit, names: [name]))
            }
        }
        if let current, !out.contains(where: { $0.limit == current }) {
            out.append(AdminRatingChoice(limit: current, names: ["Rated \(current.score)"]))
        }
        return out.sorted { ($0.limit.score, $0.limit.subScore ?? 0) < ($1.limit.score, $1.limit.subScore ?? 0) }
    }
}

// MARK: - Access schedules

/// A time a user may use the server: a day (or days) and hours.
struct AdminAccessSchedule: Hashable, Sendable, Identifiable {
    enum Day: String, CaseIterable, Identifiable, Sendable {
        case everyday = "Everyday", weekday = "Weekday", weekend = "Weekend"
        case sunday = "Sunday", monday = "Monday", tuesday = "Tuesday", wednesday = "Wednesday"
        case thursday = "Thursday", friday = "Friday", saturday = "Saturday"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .everyday: "Every day"
            case .weekday: "Weekdays"
            case .weekend: "Weekends"
            default: rawValue
            }
        }
    }

    var id = UUID()
    /// What the server gave it (Id, UserId), kept for the round trip.
    var extra: [String: JSONValue] = [:]
    var day: Day = .everyday
    /// Hours from midnight, in half hours; end after start.
    var startHour: Double = 8
    var endHour: Double = 20

    init(day: Day = .everyday, startHour: Double = 8, endHour: Double = 20) {
        self.day = day
        self.startHour = startHour
        self.endHour = endHour
    }

    init?(json: JSONValue) {
        guard var object = json.object else { return nil }
        day = Day(rawValue: object["DayOfWeek"]?.string ?? "") ?? .everyday
        startHour = object["StartHour"]?.number ?? 0
        endHour = object["EndHour"]?.number ?? 24
        object.removeValue(forKey: "DayOfWeek")
        object.removeValue(forKey: "StartHour")
        object.removeValue(forKey: "EndHour")
        extra = object
    }

    var json: JSONValue {
        var object = extra
        object["DayOfWeek"] = .string(day.rawValue)
        object["StartHour"] = .number(startHour)
        object["EndHour"] = .number(endHour)
        return .object(object)
    }

    var isValid: Bool { startHour >= 0 && endHour <= 24 && endHour > startHour }

    /// "Weekdays, 8:00 AM to 8:30 PM".
    var summary: String { "\(day.title), \(Self.hourText(startHour)) to \(Self.hourText(endHour))" }

    /// The hours offered: every half hour, midnight to midnight.
    static let hourChoices: [Double] = stride(from: 0.0, through: 24.0, by: 0.5).map { $0 }

    static func hourText(_ hour: Double) -> String {
        if hour >= 24 { return "midnight" }
        return AdminTriggerDraft.timeText(Int((hour * 60).rounded()))
    }

    static func == (a: Self, b: Self) -> Bool {
        a.extra == b.extra && a.day == b.day && a.startHour == b.startHour && a.endHour == b.endHour
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(day); hasher.combine(startHour); hasher.combine(endHour)
    }
}

// MARK: - Libraries and channels

/// `/Library/MediaFolders`: a library a user can be given.
struct AdminLibraryPage: Decodable, Sendable {
    var Items: [AdminLibrary]?
}

struct AdminLibrary: Decodable, Sendable, Identifiable, Hashable {
    var Id: String
    var Name: String?
    var CollectionType: String?
    var id: String { Id }
    var name: String { Name ?? Id }
}

/// `/Channels`: a channel a user can be given.
struct AdminChannelPage: Decodable, Sendable {
    var Items: [AdminChannel]?
}

struct AdminChannel: Decodable, Sendable, Identifiable, Hashable {
    var Id: String
    var Name: String?
    var id: String { Id }
    var name: String { Name ?? Id }
}

// MARK: - What is sent

/// `POST /Users/New`.
struct AdminNewUser: Encodable, Sendable, Equatable {
    var Name: String
    var Password: String?

    /// The name trimmed; a blank password is none at all.
    init(name: String, password: String) {
        Name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Password = password.isEmpty ? nil : password
    }

    /// Not `CustomStringConvertible` with the password in it: never printed.
    var logDescription: String { "new user \(Name) (password \(Password == nil ? "none" : "set"))" }
}

/// `POST /Users/Password?userId=`: a new password, or a reset to none.
struct AdminPasswordChange: Encodable, Sendable, Equatable {
    var NewPw: String?
    var ResetPassword: Bool?

    static func set(_ password: String) -> AdminPasswordChange { AdminPasswordChange(NewPw: password, ResetPassword: nil) }
    static let reset = AdminPasswordChange(NewPw: nil, ResetPassword: true)
}

// MARK: - Guards

/// What the app won't do to an account, and why, in a sentence.
enum AdminUserRefusal: LocalizedError, Equatable, Sendable {
    /// Deleting, disabling or demoting the signed-in account.
    case ownAccount(String)
    /// Deleting, disabling or demoting the only enabled administrator.
    case lastAdministrator(String)
    /// Disabling an account that is (still, as saved) an administrator: the
    /// server refuses it with a 403.
    case administratorDisabled
    /// A name that is empty or already someone's.
    case badName(String)
    /// A password change without an account to change it on.
    case noUser

    var errorDescription: String? {
        switch self {
        case .ownAccount(let action): "You can't \(action) your own account here: you'd lose the dashboard."
        case .lastAdministrator(let action): "You can't \(action) the only enabled administrator: the server needs one."
        case .administratorDisabled: "Administrators can't be disabled. Turn off Administrator and save first."
        case .badName(let why): why
        case .noUser: "No account was chosen."
        }
    }
}

enum AdminUserGuard {
    /// Enabled administrators among `users`.
    static func enabledAdministrators(_ users: [AdminUser]) -> [AdminUser] {
        users.filter { $0.isAdministrator && !$0.isDisabled }
    }

    /// Whether `user` is the only enabled administrator.
    static func isLastAdministrator(_ user: AdminUser, in users: [AdminUser]) -> Bool {
        guard user.isAdministrator, !user.isDisabled else { return false }
        return enabledAdministrators(users).allSatisfy { $0.Id == user.Id }
    }

    /// Why `user` can't be deleted by `selfId`, or nil when it can.
    static func deleteRefusal(_ user: AdminUser, in users: [AdminUser], selfId: String?) -> AdminUserRefusal? {
        if user.Id == selfId { return .ownAccount("delete") }
        if isLastAdministrator(user, in: users) { return .lastAdministrator("delete") }
        return nil
    }

    /// Why a policy save from `old` to `new` for `user` can't go, or nil.
    static func policyRefusal(from old: AdminUserPolicy, to new: AdminUserPolicy, user: AdminUser,
                              in users: [AdminUser], selfId: String?) -> AdminUserRefusal? {
        let demotes = old.isAdministrator && !new.isAdministrator
        let disables = !old.isDisabled && new.isDisabled
        if user.Id == selfId {
            if demotes { return .ownAccount("take administrator away from") }
            if disables { return .ownAccount("disable") }
        }
        if isLastAdministrator(user, in: users) {
            if demotes { return .lastAdministrator("take administrator away from") }
            if disables { return .lastAdministrator("disable") }
        }
        // The server judges by the account as saved: any save that leaves an
        // administrator disabled is refused with a 403, which would read as
        // "not an administrator". A disabled administrator (the server lets
        // one be made in a single save) is enabled first.
        if new.isDisabled && (old.isAdministrator || new.isAdministrator) {
            return .administratorDisabled
        }
        return nil
    }

    /// Whether the Administrator switch may be turned off for `user`.
    static func canDemote(_ user: AdminUser, in users: [AdminUser], selfId: String?) -> Bool {
        user.Id != selfId && !isLastAdministrator(user, in: users)
    }

    /// Why a name can't be used, or nil. Names are compared ignoring case,
    /// as the server does; `except` is the account being renamed.
    static func nameRefusal(_ name: String, in users: [AdminUser], except: String? = nil) -> AdminUserRefusal? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .badName("A name is needed.") }
        if users.contains(where: { $0.Id != except && $0.Name.compare(trimmed, options: .caseInsensitive) == .orderedSame }) {
            return .badName("Someone on this server is already called \(trimmed).")
        }
        return nil
    }

    /// Whether the typed text confirms deleting `user`: the name exactly,
    /// apart from spaces at either end.
    static func deleteConfirmed(_ typed: String, user: AdminUser) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines) == user.Name
    }
}

// MARK: - The user page's parts

/// A part of a user's page, grouped as the web dashboard groups it.
enum AdminUserPart: String, CaseIterable, Identifiable, Hashable, Sendable, Codable {
    case profile, access, parental, password

    var id: String { rawValue }

    var title: String {
        switch self {
        case .profile: "Profile"
        case .access: "Access"
        case .parental: "Parental Control"
        case .password: "Password"
        }
    }

    var symbol: String {
        switch self {
        case .profile: "person.crop.circle"
        case .access: "rectangle.stack.person.crop"
        case .parental: "figure.and.child.holdinghands"
        case .password: "key.fill"
        }
    }

    var note: String {
        switch self {
        case .profile: "Name, administrator, and what they may do."
        case .access: "Which libraries, devices and channels."
        case .parental: "Ratings, tags and when they may watch."
        case .password: "Set a new one, or take it away."
        }
    }
}
