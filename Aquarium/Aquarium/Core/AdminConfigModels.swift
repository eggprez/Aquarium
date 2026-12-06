//  The server dashboard's phase 5: the server's configuration.
//
//  Checked against Jellyfin 12.2.0 (the QA server's /api-docs/openapi.json,
//  the web dashboard it ships, and reads of every object) on 2026-12-05.
//  Worth knowing:
//
//  - Five objects: `GET/POST /System/Configuration` (general: name, languages,
//    paths, resume, streaming limit, trickplay, and `PluginRepositories`, the
//    plugin catalog's list) and `GET/POST /System/Configuration/{key}` for
//    `encoding`, `network`, `branding` and `livetv`. POST is for
//    administrators; GET answers **any** signed-in user, `network` included
//    (with `CertificatePassword` in it), so a 200 proves nothing.
//  - A POST replaces the whole object: anything left out goes back to its
//    default. And the server **leaves out nulls** when it sends one (an unset
//    `CachePath` simply isn't there). So the app never builds an object: it
//    takes the server's own, changes only the fields the person changed, and
//    sends all of it back, fields it doesn't know included (`AdminConfig`).
//    It takes that object fresh just before saving (`merged`), so a page left
//    open doesn't put back what another page or person changed meanwhile.
//    A whole save of the general object with one value changed came back
//    identical apart from that value (live, then put back).
//  - `POST /System/Configuration/branding` with `{LoginDisclaimer, CustomCss,
//    SplashscreenEnabled}` → 204; `/Branding/Configuration` (no sign-in) reads
//    it back. An empty `LoginDisclaimer` simply isn't sent back.
//  - Live TV: tuners are `POST /LiveTv/TunerHosts` (the whole `TunerHostInfo`;
//    an M3U's `Url` is a file path or URL, an HDHomeRun's its address) and
//    `DELETE /LiveTv/TunerHosts?id=`; `GET /LiveTv/TunerHosts/Types` lists the
//    kinds (`hdhomerun`, `m3u`); `GET /LiveTv/Tuners/Discover?newDevicesOnly=`
//    looks for HDHomeRuns on the server's network (`[]` on the QA server).
//    Guide providers are `POST /LiveTv/ListingProviders?validateListings=true`
//    (the web's XMLTV form sends the default provider object with `Type`
//    "xmltv" and `Path`) and `DELETE /LiveTv/ListingProviders?id=`. The guide
//    is refreshed by the "RefreshGuide" scheduled task.
//  - Nothing here says a restart is needed: `HasPendingRestart` stays false
//    after a configuration save. The web dashboard says it in field help
//    (bind address, known proxies); ports, HTTPS and the base URL are bound
//    when the server starts. So the app decides (`AdminConfigField.restart`).
//
//  None of the transcoding, network, general or Live TV objects on the QA
//  server was changed to check this: their saves are checked against a stub
//  (AdminConfigTests) and in MANUAL.md.

import Foundation

// MARK: - The objects

/// One of the server's configuration objects.
enum AdminConfigKind: String, CaseIterable, Sendable, Hashable {
    case general, encoding, network, branding, livetv

    /// Where it is read and saved.
    var path: String {
        self == .general ? "/System/Configuration" : "/System/Configuration/\(rawValue)"
    }
}

/// A configuration object exactly as the server sent it. Every field the app
/// doesn't edit goes back untouched.
struct AdminConfig: Codable, Sendable, Hashable {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue] = [:]) { self.raw = raw }
    init(from decoder: any Decoder) throws { raw = try [String: JSONValue](from: decoder) }
    func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    /// The value at a path ("TrickplayOptions", "Interval"); nil when absent.
    subscript(path: [String]) -> JSONValue? {
        get {
            guard let first = path.first else { return nil }
            var value = raw[first]
            for key in path.dropFirst() { value = value?.object?[key] }
            return value
        }
        set {
            guard let first = path.first else { return }
            raw[first] = Self.set(raw[first], Array(path.dropFirst()), newValue)
        }
    }

    private static func set(_ current: JSONValue?, _ rest: [String], _ value: JSONValue?) -> JSONValue? {
        guard let key = rest.first else { return value }
        var object = current?.object ?? [:]
        object[key] = set(object[key], Array(rest.dropFirst()), value)
        return .object(object)
    }
}

/// The objects one page edits, by kind.
struct AdminConfigSet: Sendable, Hashable {
    var objects: [AdminConfigKind: AdminConfig] = [:]

    subscript(kind: AdminConfigKind) -> AdminConfig {
        get { objects[kind] ?? AdminConfig() }
        set { objects[kind] = newValue }
    }

    func value(_ field: AdminConfigField) -> JSONValue? { self[field.object][field.path] }

    mutating func setValue(_ field: AdminConfigField, _ value: JSONValue?) {
        self[field.object][field.path] = value
    }

    // Reading a field.

    func flag(_ field: AdminConfigField) -> Bool { value(field)?.bool ?? false }

    func text(_ field: AdminConfigField) -> String { value(field)?.string ?? "" }

    func choice(_ field: AdminConfigField) -> String {
        switch value(field) {
        case .string(let s): s
        case .number(let n): AdminConfigFormat.number(n)
        case .bool(let b): b ? "true" : "false"
        default: ""
        }
    }

    /// A number as the page shows it (minutes for seconds, Mbps for bits),
    /// or what was typed when it isn't a number.
    func numberText(_ field: AdminConfigField) -> String {
        switch value(field) {
        case .number(let n): AdminConfigFormat.number(n / field.scale)
        case .string(let s): s
        default: ""
        }
    }

    func list(_ field: AdminConfigField) -> [String] {
        (value(field)?.array ?? []).map { item in
            switch item {
            case .number(let n): AdminConfigFormat.number(n)
            case .string(let s): s
            default: ""
            }
        }
    }

    func isMember(_ field: AdminConfigField) -> Bool {
        guard case .member(let member) = field.kind else { return false }
        return (value(field)?.strings ?? []).contains(member)
    }

    // Changing a field.

    mutating func setFlag(_ field: AdminConfigField, _ on: Bool) { setValue(field, .bool(on)) }

    /// Text; clearing a field the server never had isn't a change.
    mutating func setText(_ field: AdminConfigField, _ text: String) {
        if text.isEmpty, value(field) == nil || value(field) == .null { return }
        setValue(field, .string(text))
    }

    mutating func setChoice(_ field: AdminConfigField, _ choice: String) {
        guard case .choice(let options) = field.kind else { return setValue(field, .string(choice)) }
        if options.allSatisfy({ $0.value == "true" || $0.value == "false" }) {
            setValue(field, .bool(choice == "true"))
        } else if options.allSatisfy({ Double($0.value) != nil }), let n = Double(choice) {
            setValue(field, .number(n))
        } else {
            setValue(field, .string(choice))
        }
    }

    /// What was typed into a number field: kept as a number in the server's
    /// units when it is one, or as the text itself, which validation refuses.
    mutating func setNumberText(_ field: AdminConfigField, _ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let n = Double(trimmed.replacingOccurrences(of: ",", with: ".")), n.isFinite {
            var stored = n * field.scale
            if field.isWhole { stored = stored.rounded() }
            // An unchanged number stays as it was (60 typed back is still 60).
            if case .number(let old) = value(field), old == stored { return }
            setValue(field, .number(stored))
        } else {
            setValue(field, .string(trimmed))
        }
    }

    /// A list typed as text: one entry per line or comma.
    mutating func setListText(_ field: AdminConfigField, _ text: String) {
        let items = AdminConfigFormat.items(text)
        if items == list(field) { return }
        let wholeNumbers: Bool = if case .list(.whole) = field.kind { true } else { false }
        setValue(field, .array(items.map { item in
            if wholeNumbers, let n = Int(item) { return .number(Double(n)) }
            return .string(item)
        }))
    }

    mutating func setMember(_ field: AdminConfigField, _ on: Bool) {
        guard case .member(let member) = field.kind else { return }
        var list = value(field)?.array ?? []
        let has = list.contains(.string(member))
        if on, !has { list.append(.string(member)) }
        if !on, has { list.removeAll { $0 == .string(member) } }
        if on != has { setValue(field, .array(list)) }
    }
}

// MARK: - Fields

/// A choice in a picker: what the server stores, and what a person reads.
struct AdminChoice: Sendable, Hashable {
    let value: String
    let label: String
    init(_ value: String, _ label: String) {
        self.value = value
        self.label = label
    }
}

/// What a list's entries must be.
enum AdminListRule: Sendable, Hashable {
    /// An IP address.
    case address
    /// An IP address or a network in CIDR form (192.168.1.0/24).
    case network
    /// An IP address or a host name.
    case host
    /// An IP address or a network interface's name (en0).
    case bind
    /// Whole numbers in a range.
    case whole(min: Int, max: Int)
}

/// What a line of text must be.
enum AdminTextRule: Sendable, Hashable {
    case any
    /// A path that starts the server's address ("/jellyfin"), or nothing.
    case baseURL
}

/// One editable value of a configuration object: where it is, what it's
/// called, what it may be, and whether the server must restart to use it.
struct AdminConfigField: Identifiable, Sendable {
    enum Kind: Sendable, Hashable {
        case flag
        case whole(min: Int, max: Int)
        case decimal(min: Double, max: Double)
        case text(AdminTextRule)
        /// Several lines of text.
        case message
        /// A plain monospaced editor (custom CSS).
        case code
        /// A path on the server: a folder, or a file.
        case path(file: Bool)
        case secret
        case list(AdminListRule)
        case choice([AdminChoice])
        /// Whether `value` is in the array at the field's path.
        case member(String)
        /// Lists the page loads from the server.
        case uiCulture, metadataLanguage, metadataCountry
    }

    let object: AdminConfigKind
    let path: [String]
    let title: String
    let kind: Kind
    var note: String?
    /// After the number: "seconds", "%"…
    var unit: String?
    /// Server units per unit shown: 60 for minutes kept as seconds.
    var scale: Double = 1
    /// How an empty value reads ("Server default").
    var empty: String = "Not set"
    /// The server only uses a new value after a restart.
    var restart = false
    /// When the field is shown, from the values on the page.
    var shown: (@Sendable (AdminConfigSet) -> Bool)?

    var id: String {
        if case .member(let member) = kind { return (path + [member]).joined(separator: ".") }
        return path.joined(separator: ".")
    }

    var isWhole: Bool {
        if case .whole = kind { return true }
        return false
    }

    var isNumber: Bool {
        switch kind {
        case .whole, .decimal: true
        default: false
        }
    }

    func isShown(in set: AdminConfigSet) -> Bool { shown?(set) ?? true }
}

// MARK: - Changes

/// A field the person changed, in words.
struct AdminConfigChange: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let before: String
    let after: String
    let restart: Bool

    var sentence: String {
        before.isEmpty && after.isEmpty ? title : "\(title): \(before) → \(after)"
    }
}

enum AdminConfigDiff {
    /// Whether the person changed `field`.
    static func isChanged(_ field: AdminConfigField, from original: AdminConfigSet, to draft: AdminConfigSet) -> Bool {
        switch field.kind {
        case .member: return original.isMember(field) != draft.isMember(field)
        case .flag: return original.flag(field) != draft.flag(field)
        case .text, .message, .code, .path, .secret, .uiCulture, .metadataLanguage, .metadataCountry:
            return original.text(field) != draft.text(field)
        case .list: return original.list(field) != draft.list(field)
        case .choice: return original.choice(field) != draft.choice(field)
        case .whole, .decimal: return original.value(field) != draft.value(field)
        }
    }

    /// Every changed field, in the page's order, said plainly.
    static func changes(_ fields: [AdminConfigField], from original: AdminConfigSet,
                        to draft: AdminConfigSet) -> [AdminConfigChange] {
        var seen = Set<String>()
        return fields.compactMap { field in
            guard seen.insert(field.id).inserted, isChanged(field, from: original, to: draft) else { return nil }
            return AdminConfigChange(id: field.id, title: field.title,
                                     before: describe(field, in: original),
                                     after: describe(field, in: draft),
                                     restart: field.restart)
        }
    }

    /// A field's value in words. A password never shows: only that it
    /// changed. A list shows what was added or taken away.
    static func describe(_ field: AdminConfigField, in set: AdminConfigSet) -> String {
        switch field.kind {
        case .flag: return set.flag(field) ? "On" : "Off"
        case .member: return set.isMember(field) ? "On" : "Off"
        case .secret: return set.text(field).isEmpty ? "None" : "Set"
        case .code: return set.text(field).isEmpty ? "None" : "\(set.text(field).split(separator: "\n", omittingEmptySubsequences: false).count) lines"
        case .message:
            let text = set.text(field)
            let short = text.count > 40 ? String(text.prefix(40)) + "…" : text
            return text.isEmpty ? field.empty : "“\(short)”"
        case .text, .path, .uiCulture, .metadataLanguage, .metadataCountry:
            let text = set.text(field)
            return text.isEmpty ? field.empty : text
        case .list:
            let items = set.list(field)
            return items.isEmpty ? "None" : items.joined(separator: ", ")
        case .choice(let options):
            let value = set.choice(field)
            return options.first { $0.value == value }?.label ?? (value.isEmpty ? field.empty : value)
        case .whole, .decimal:
            let text = set.numberText(field)
            guard !text.isEmpty else { return field.empty }
            return field.unit.map { "\(text) \($0)" } ?? text
        }
    }

    /// `fresh` (the server's object as it is now) with the person's changes,
    /// and only those, put on it. A list membership changes just that entry.
    static func merged(_ fields: [AdminConfigField], from original: AdminConfigSet, to draft: AdminConfigSet,
                       onto fresh: AdminConfigSet) -> AdminConfigSet {
        var out = fresh
        for field in fields where isChanged(field, from: original, to: draft) {
            if case .member = field.kind {
                out.setMember(field, draft.isMember(field))
            } else {
                out.setValue(field, draft.value(field))
            }
        }
        return out
    }

    /// The kinds of object with a change on them.
    static func changedKinds(_ fields: [AdminConfigField], from original: AdminConfigSet,
                             to draft: AdminConfigSet) -> [AdminConfigKind] {
        AdminConfigKind.allCases.filter { kind in
            fields.contains { $0.object == kind && isChanged($0, from: original, to: draft) }
        }
    }

    /// Whether any change waits for a restart.
    static func needsRestart(_ changes: [AdminConfigChange]) -> Bool { changes.contains(where: \.restart) }
}

enum AdminConfigFormat {
    /// 5 for 5.0; 1.5; never "1.5000001".
    static func number(_ n: Double) -> String {
        if n.rounded() == n, abs(n) < 1e15 { return String(Int64(n)) }
        return String(format: "%.3f", n).replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }

    /// The entries of a list typed as text, one per line or comma.
    static func items(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - Validation

/// Why a value can't be sent.
struct AdminConfigProblem: Hashable, Sendable {
    let fieldId: String
    let message: String
}

enum AdminConfigValidation {
    /// What is wrong with what the person changed. Values they didn't touch
    /// are the server's business, so an odd one already there never blocks
    /// another change.
    static func problems(_ fields: [AdminConfigField], from original: AdminConfigSet,
                         to draft: AdminConfigSet) -> [AdminConfigProblem] {
        var out: [AdminConfigProblem] = []
        var changed = Set<String>()
        for field in fields where AdminConfigDiff.isChanged(field, from: original, to: draft) {
            changed.insert(field.id)
            if let message = problem(field, in: draft) { out.append(AdminConfigProblem(fieldId: field.id, message: message)) }
        }
        out += crossProblems(fields, changed: changed, in: draft)
        var seen = Set<String>()
        return out.filter { seen.insert($0.fieldId).inserted }
    }

    static func problem(_ field: AdminConfigField, in set: AdminConfigSet) -> String? {
        switch field.kind {
        case .whole(let min, let max):
            guard case .number(let n)? = set.value(field) else {
                return set.numberText(field).isEmpty ? "Enter a number." : "Enter a whole number."
            }
            let shown = n / field.scale
            guard shown.rounded() == shown else { return "Enter a whole number." }
            if Int(shown) < min || Int(shown) > max { return "Enter a number from \(min) to \(max)." }
            return nil
        case .decimal(let min, let max):
            guard case .number(let n)? = set.value(field) else { return "Enter a number." }
            let shown = n / field.scale
            if shown < min || shown > max {
                return "Enter a number from \(AdminConfigFormat.number(min)) to \(AdminConfigFormat.number(max))."
            }
            return nil
        case .list(let rule):
            for item in set.list(field) {
                if let message = listProblem(item, rule) { return message }
            }
            return nil
        case .text(.baseURL):
            return AdminAddress.baseURLProblem(set.text(field))
        case .path:
            let path = set.text(field)
            if path.isEmpty { return nil }
            if path.hasPrefix("/") || path.range(of: #"^[A-Za-z]:\\"#, options: .regularExpression) != nil || path.hasPrefix(#"\\"#) {
                return nil
            }
            return "Enter a full path on the server, such as /srv/jellyfin."
        default:
            return nil
        }
    }

    static func listProblem(_ item: String, _ rule: AdminListRule) -> String? {
        switch rule {
        case .address:
            return AdminAddress.ip(item) == nil ? "“\(item)” isn't an IP address." : nil
        case .network:
            return AdminAddress.ip(item) == nil && AdminAddress.cidr(item) == nil
                ? "“\(item)” isn't an IP address or a network such as 192.168.1.0/24." : nil
        case .host:
            return AdminAddress.ip(item) == nil && !AdminAddress.isHostName(item)
                ? "“\(item)” isn't an IP address or a host name." : nil
        case .bind:
            return AdminAddress.ip(item) == nil && !AdminAddress.isInterfaceName(item)
                ? "“\(item)” isn't an IP address or a network interface." : nil
        case .whole(let min, let max):
            guard let n = Int(item), n >= min, n <= max else { return "“\(item)” isn't a number from \(min) to \(max)." }
            return nil
        }
    }

    /// Rules across fields, checked when either side changed.
    private static func crossProblems(_ fields: [AdminConfigField], changed: Set<String>,
                                      in set: AdminConfigSet) -> [AdminConfigProblem] {
        func field(_ id: String) -> AdminConfigField? { fields.first { $0.id == id } }
        func number(_ id: String) -> Double? { field(id).flatMap { set.value($0)?.number } }
        var out: [AdminConfigProblem] = []
        if changed.contains("MinResumePct") || changed.contains("MaxResumePct"),
           let low = number("MinResumePct"), let high = number("MaxResumePct"), low >= high {
            out.append(AdminConfigProblem(fieldId: changed.contains("MinResumePct") ? "MinResumePct" : "MaxResumePct",
                                          message: "The minimum has to be below the maximum."))
        }
        if changed.contains("InternalHttpPort") || changed.contains("InternalHttpsPort"),
           let a = number("InternalHttpPort"), let b = number("InternalHttpsPort"), a == b {
            out.append(AdminConfigProblem(fieldId: changed.contains("InternalHttpPort") ? "InternalHttpPort" : "InternalHttpsPort",
                                          message: "HTTP and HTTPS need different ports."))
        }
        if changed.contains("EnableHttps"), let https = field("EnableHttps"), set.flag(https),
           let path = field("CertificatePath"), set.text(path).isEmpty {
            out.append(AdminConfigProblem(fieldId: "EnableHttps", message: "HTTPS needs a certificate: choose its file first."))
        }
        return out
    }
}

// MARK: - Addresses

enum AdminAddress {
    /// The address's bytes (4 or 16), or nil when it isn't an IP address.
    static func ip(_ text: String) -> [UInt8]? {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("["), t.hasSuffix("]") { t = String(t.dropFirst().dropLast()) }
        var v4 = in_addr()
        if inet_pton(AF_INET, t, &v4) == 1 {
            return withUnsafeBytes(of: &v4) { Array($0) }
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, t, &v6) == 1 {
            return withUnsafeBytes(of: &v6) { Array($0) }
        }
        return nil
    }

    /// A network in CIDR form: its address and prefix length.
    static func cidr(_ text: String) -> (bytes: [UInt8], prefix: Int)? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let bytes = ip(String(parts[0])), let prefix = Int(parts[1]),
              prefix >= 0, prefix <= bytes.count * 8 else { return nil }
        return (bytes, prefix)
    }

    /// Whether `address` lies in `network` (CIDR, or one address).
    static func contains(_ network: String, _ address: [UInt8]) -> Bool {
        if let one = ip(network) { return one == address }
        guard let (bytes, prefix) = cidr(network), bytes.count == address.count else { return false }
        var left = prefix
        for i in 0..<bytes.count where left > 0 {
            let bits = min(8, left)
            let mask = UInt8(truncatingIfNeeded: 0xFF << (8 - bits))
            if bytes[i] & mask != address[i] & mask { return false }
            left -= bits
        }
        return true
    }

    static func isHostName(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 253 else { return false }
        return text.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            label.count >= 1 && label.count <= 63
                && label.range(of: #"^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$"#, options: .regularExpression) != nil
        }
    }

    static func isInterfaceName(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z][A-Za-z0-9._-]{0,31}$"#, options: .regularExpression) != nil
    }

    static func baseURLProblem(_ text: String) -> String? {
        if text.isEmpty { return nil }
        if text.contains("://") || text.contains("?") || text.contains("#") || text.contains(" ") {
            return "Enter just a path, such as /jellyfin."
        }
        return nil
    }

    /// "/jellyfin" for "jellyfin/", "" for "/" — how the server reads it.
    static func normalBase(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return trimmed.isEmpty ? "" : "/" + trimmed
    }

    static func isLoopback(_ bytes: [UInt8]) -> Bool {
        contains("127.0.0.0/8", bytes) || contains("::1/128", bytes)
    }

    /// Whether the server would count `bytes` as on its own network when it
    /// has no LAN list of its own: private, loopback and link-local ranges.
    static func isPrivate(_ bytes: [UInt8]) -> Bool {
        let ranges = bytes.count == 4
            ? ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16"]
            : ["::1/128", "fc00::/7", "fe80::/10"]
        return ranges.contains { contains($0, bytes) }
    }
}

// MARK: - Whether a networking change cuts this app off

/// Something a networking save may do to this app's own connection.
struct AdminNetworkWarning: Hashable, Sendable {
    let text: String
    /// Sure, rather than possible.
    let certain: Bool
}

enum AdminNetworkImpact {
    /// What a networking save would do to the address this app uses
    /// (`server`, like "http://192.168.1.5:8096/jellyfin"). Certain when the
    /// address is the server's own port and path; possible when the app may
    /// be going through a router or proxy it can't see.
    static func warnings(original: AdminConfig, draft: AdminConfig, server: String) -> [AdminNetworkWarning] {
        guard let url = URL(string: server), let scheme = url.scheme?.lowercased(), let host = url.host else { return [] }
        let https = scheme == "https"
        let port = url.port ?? (https ? 443 : 80)
        let address = AdminAddress.ip(host)
        let label = "\(host):\(port)"
        func int(_ c: AdminConfig, _ key: String) -> Int? { c.raw[key]?.number.map { Int($0) } }
        func flag(_ c: AdminConfig, _ key: String) -> Bool { c.raw[key]?.bool ?? false }
        func list(_ c: AdminConfig, _ key: String) -> [String] { c.raw[key]?.strings ?? [] }
        var out: [AdminNetworkWarning] = []

        // Ports.
        let internalKey = https ? "InternalHttpsPort" : "InternalHttpPort"
        let publicKey = https ? "PublicHttpsPort" : "PublicHttpPort"
        let scheme1 = https ? "HTTPS" : "HTTP"
        if let old = int(original, internalKey), let new = int(draft, internalKey), old != new, old == port {
            out.append(.init(text: "Aquarium reaches the server on port \(port). Moving the \(scheme1) port to \(new) cuts it off: you'd have to sign in again with the new address.", certain: true))
        } else if let old = int(original, publicKey), let new = int(draft, publicKey), old != new, old == port {
            out.append(.init(text: "Aquarium reaches the server on port \(port), its public \(scheme1) port. Changing it to \(new) may cut it off if a router forwards that port.", certain: false))
        }

        // Base URL.
        let oldBase = AdminAddress.normalBase(original.raw["BaseUrl"]?.string ?? "")
        let newBase = AdminAddress.normalBase(draft.raw["BaseUrl"]?.string ?? "")
        let appPath = AdminAddress.normalBase(url.path)
        if oldBase.lowercased() != newBase.lowercased() {
            if appPath.lowercased() == oldBase.lowercased() || (!oldBase.isEmpty && appPath.lowercased().hasPrefix(oldBase.lowercased() + "/")) {
                let now = newBase.isEmpty ? "no base URL" : newBase
                out.append(.init(text: "Aquarium uses the address \(server). With \(now), that address stops working until you sign in again with the new one.", certain: true))
            } else {
                out.append(.init(text: "Changing the base URL changes the server's address for every app. Aquarium's own address (\(server)) may go through a proxy, so check it still works.", certain: false))
            }
        }

        // HTTPS.
        let wasRequired = flag(original, "EnableHttps") && flag(original, "RequireHttps")
        let isRequired = flag(draft, "EnableHttps") && flag(draft, "RequireHttps")
        if !https, isRequired, !wasRequired {
            out.append(.init(text: "Aquarium connects without HTTPS (\(label)). Requiring HTTPS turns those connections away, so Aquarium may lose the server until you sign in again over HTTPS.", certain: false))
        }
        if https, port == int(original, "InternalHttpsPort") {
            if flag(original, "EnableHttps"), !flag(draft, "EnableHttps") {
                out.append(.init(text: "Aquarium connects over HTTPS straight to the server (\(label)). Turning HTTPS off cuts it off.", certain: true))
            } else if (original.raw["CertificatePath"]?.string ?? "") != (draft.raw["CertificatePath"]?.string ?? "") {
                out.append(.init(text: "Aquarium connects over HTTPS straight to the server. If the new certificate isn't valid for \(host), Aquarium can't connect.", certain: false))
            }
        }

        // Where it is: on the server's network, or outside it.
        let lan = list(draft, "LocalNetworkSubnets")
        let local: Bool? = {
            if let address {
                if AdminAddress.isLoopback(address) { return true }
                if !lan.isEmpty { return lan.contains { AdminAddress.contains($0, address) } }
                return AdminAddress.isPrivate(address)
            }
            let h = host.lowercased()
            if h == "localhost" || h.hasSuffix(".local") || !h.contains(".") { return true }
            return nil
        }()
        if flag(original, "EnableRemoteAccess"), !flag(draft, "EnableRemoteAccess"), local != true {
            out.append(local == false
                ? .init(text: "Aquarium is connected from outside the server's network (\(host)). Turning remote access off cuts it off.", certain: true)
                : .init(text: "Aquarium reaches the server at \(host), which may be outside its network. Turning remote access off would then cut it off.", certain: false))
        } else if !flag(draft, "EnableRemoteAccess"), list(original, "LocalNetworkSubnets") != lan, local == false {
            out.append(.init(text: "With remote access off, only the LAN networks can connect, and \(host) isn't in them.", certain: true))
        }
        let filterChanged = list(original, "RemoteIPFilter") != list(draft, "RemoteIPFilter")
            || flag(original, "IsRemoteIPFilterBlacklist") != flag(draft, "IsRemoteIPFilterBlacklist")
        if filterChanged, local != true, flag(draft, "EnableRemoteAccess"), !list(draft, "RemoteIPFilter").isEmpty {
            out.append(.init(text: "Aquarium may be connecting from outside the server's network. Check the address filter still lets this device in.", certain: false))
        }

        // What the server listens on.
        let binds = list(draft, "LocalNetworkAddresses")
        if binds != list(original, "LocalNetworkAddresses"), !binds.isEmpty {
            if let address {
                if !binds.contains(where: { AdminAddress.ip($0) == address }) {
                    // Interfaces may hold the address; loopback may be kept.
                    let sure = !AdminAddress.isLoopback(address) && binds.allSatisfy { AdminAddress.ip($0) != nil }
                    out.append(.init(text: "Aquarium reaches the server at \(host), which isn't one of the addresses it would listen on. It would be cut off after the restart.", certain: sure))
                }
            } else {
                out.append(.init(text: "The server would only listen on \(binds.joined(separator: ", ")). Check \(host) is one of them, or Aquarium loses the server after the restart.", certain: false))
            }
        }
        if let address {
            if address.count == 4, flag(original, "EnableIPv4"), !flag(draft, "EnableIPv4") {
                out.append(.init(text: "Aquarium uses an IPv4 address (\(host)). Turning IPv4 off cuts it off.", certain: true))
            }
            if address.count == 16, flag(original, "EnableIPv6"), !flag(draft, "EnableIPv6") {
                out.append(.init(text: "Aquarium uses an IPv6 address (\(host)). Turning IPv6 off cuts it off.", certain: true))
            }
        }
        return out
    }
}

// MARK: - The pages' fields

/// Every field of every configuration page, in the order shown, grouped.
struct AdminConfigGroup: Identifiable, Sendable {
    let title: String
    var footer: String?
    var advanced = false
    let fields: [AdminConfigField]
    var id: String { title }
}

enum AdminConfigFields {
    nonisolated private static func onEncoding(_ when: @escaping @Sendable (AdminConfig) -> Bool) -> @Sendable (AdminConfigSet) -> Bool {
        { set in when(set[.encoding]) }
    }

    nonisolated private static func accel(_ c: AdminConfig) -> String { c.raw["HardwareAccelerationType"]?.string ?? "none" }

    static let transcodePath = AdminConfigField(object: .encoding, path: ["TranscodingTempPath"], title: "Transcodes",
                                                kind: .path(file: false), note: "Where files being converted for playback are written.",
                                                empty: "Server default")

    // General.
    static let general: [AdminConfigGroup] = [
        AdminConfigGroup(title: "Server", footer: "The name every app shows for this server, and the language of its own pages and messages.", fields: [
            AdminConfigField(object: .general, path: ["ServerName"], title: "Server Name", kind: .text(.any), empty: "The computer's name"),
            AdminConfigField(object: .general, path: ["UICulture"], title: "Display Language", kind: .uiCulture),
        ]),
        AdminConfigGroup(title: "Metadata", footer: "Used by libraries that don't choose their own.", fields: [
            AdminConfigField(object: .general, path: ["PreferredMetadataLanguage"], title: "Metadata Language", kind: .metadataLanguage),
            AdminConfigField(object: .general, path: ["MetadataCountryCode"], title: "Country", kind: .metadataCountry),
        ]),
        AdminConfigGroup(title: "Folders", footer: "Folders on the server. Empty uses the server's own data folder.", fields: [
            AdminConfigField(object: .general, path: ["CachePath"], title: "Cache", kind: .path(file: false),
                             note: "Pictures and other files the server can make again.", empty: "Server default"),
            AdminConfigField(object: .general, path: ["MetadataPath"], title: "Metadata", kind: .path(file: false),
                             note: "Downloaded artwork and details.", empty: "Server default"),
            transcodePath,
        ]),
        AdminConfigGroup(title: "Quick Connect", footer: "Sign in on a new device with a code approved from one already signed in.", fields: [
            AdminConfigField(object: .general, path: ["QuickConnectAvailable"], title: "Quick Connect", kind: .flag),
        ]),
        AdminConfigGroup(title: "Display", footer: "How libraries are shown in every app.", fields: [
            AdminConfigField(object: .general, path: ["EnableFolderView"], title: "Folder View", kind: .flag,
                             note: "Show plain folders beside the libraries."),
            AdminConfigField(object: .general, path: ["DisplaySpecialsWithinSeasons"], title: "Specials Within Seasons", kind: .flag,
                             note: "Show specials in the season they aired in."),
            AdminConfigField(object: .general, path: ["EnableGroupingMoviesIntoCollections"], title: "Group Films into Collections", kind: .flag),
            AdminConfigField(object: .general, path: ["EnableGroupingShowsIntoCollections"], title: "Group Shows into Collections", kind: .flag),
            AdminConfigField(object: .general, path: ["EnableExternalContentInSuggestions"], title: "External Content in Suggestions", kind: .flag,
                             note: "Suggest internet trailers and Live TV programmes too."),
        ]),
        AdminConfigGroup(title: "Performance", footer: "0 lets the server decide from how many cores it has.", fields: [
            AdminConfigField(object: .general, path: ["LibraryScanFanoutConcurrency"], title: "Parallel Scan Tasks", kind: .whole(min: 0, max: 64)),
            AdminConfigField(object: .general, path: ["ParallelImageEncodingLimit"], title: "Parallel Image Encodes", kind: .whole(min: 0, max: 64)),
            AdminConfigField(object: .general, path: ["LibraryMonitorDelay"], title: "Wait After a File Changes", kind: .whole(min: 0, max: 3600),
                             unit: "seconds"),
        ]),
        AdminConfigGroup(title: "Advanced", advanced: true, fields: [
            AdminConfigField(object: .general, path: ["ActivityLogRetentionDays"], title: "Keep Activity For", kind: .whole(min: 0, max: 3650), unit: "days"),
            AdminConfigField(object: .general, path: ["LogFileRetentionDays"], title: "Keep Log Files For", kind: .whole(min: 1, max: 3650), unit: "days"),
            AdminConfigField(object: .general, path: ["EnableSlowResponseWarning"], title: "Log Slow Responses", kind: .flag),
            AdminConfigField(object: .general, path: ["SlowResponseThresholdMs"], title: "Slow After", kind: .whole(min: 1, max: 600_000), unit: "ms"),
            AdminConfigField(object: .general, path: ["AllowClientLogUpload"], title: "Apps May Upload Logs", kind: .flag),
        ]),
    ]

    // Playback.
    static let accelerations: [AdminChoice] = [
        .init("none", "None"), .init("videotoolbox", "Apple VideoToolbox"), .init("qsv", "Intel Quick Sync"),
        .init("nvenc", "NVIDIA NVENC"), .init("amf", "AMD AMF"), .init("vaapi", "Video Acceleration API (VA-API)"),
        .init("v4l2m2m", "Video4Linux2 (V4L2)"), .init("rkmpp", "Rockchip MPP"),
    ]
    static let codecs: [(String, String)] = [
        ("h264", "H.264"), ("hevc", "HEVC"), ("mpeg2video", "MPEG-2"), ("mpeg4", "MPEG-4"),
        ("vc1", "VC-1"), ("vp8", "VP8"), ("vp9", "VP9"), ("av1", "AV1"),
    ]

    static let playback: [AdminConfigGroup] = {
        let hardware = AdminConfigFields.onEncoding { AdminConfigFields.accel($0) != "none" }
        let tone = AdminConfigFields.onEncoding { $0.raw["EnableTonemapping"]?.bool == true }
        var decoding: [AdminConfigField] = codecs.map { code, name in
            AdminConfigField(object: .encoding, path: ["HardwareDecodingCodecs"], title: "Decode \(name)", kind: .member(code), shown: hardware)
        }
        decoding += [
            AdminConfigField(object: .encoding, path: ["EnableDecodingColorDepth10Hevc"], title: "10-bit HEVC", kind: .flag, shown: hardware),
            AdminConfigField(object: .encoding, path: ["EnableDecodingColorDepth10Vp9"], title: "10-bit VP9", kind: .flag, shown: hardware),
        ]
        return [
            AdminConfigGroup(title: "Hardware Acceleration", footer: "Uses the server's graphics hardware to convert video. It must be set up on the server first.", fields: [
                AdminConfigField(object: .encoding, path: ["HardwareAccelerationType"], title: "Acceleration", kind: .choice(accelerations)),
                AdminConfigField(object: .encoding, path: ["VaapiDevice"], title: "VA-API Device", kind: .text(.any),
                                 shown: AdminConfigFields.onEncoding { AdminConfigFields.accel($0) == "vaapi" }),
                AdminConfigField(object: .encoding, path: ["QsvDevice"], title: "Quick Sync Device", kind: .text(.any),
                                 empty: "Automatic", shown: AdminConfigFields.onEncoding { AdminConfigFields.accel($0) == "qsv" }),
                AdminConfigField(object: .encoding, path: ["EnableHardwareEncoding"], title: "Hardware Encoding", kind: .flag, shown: hardware),
                AdminConfigField(object: .encoding, path: ["AllowHevcEncoding"], title: "Encode HEVC", kind: .flag,
                                 note: "Send HEVC to apps that ask for it.", shown: hardware),
                AdminConfigField(object: .encoding, path: ["AllowAv1Encoding"], title: "Encode AV1", kind: .flag, shown: hardware),
            ]),
            AdminConfigGroup(title: "Hardware Decoding", footer: "Formats the hardware can decode. Leave off any it can't.", fields: decoding),
            AdminConfigGroup(title: "Tone Mapping", footer: "Turns HDR video into SDR for screens that can't show HDR.", fields: [
                AdminConfigField(object: .encoding, path: ["EnableTonemapping"], title: "Tone Mapping", kind: .flag),
                AdminConfigField(object: .encoding, path: ["EnableVideoToolboxTonemapping"], title: "With VideoToolbox", kind: .flag,
                                 shown: AdminConfigFields.onEncoding { AdminConfigFields.accel($0) == "videotoolbox" }),
                AdminConfigField(object: .encoding, path: ["EnableVppTonemapping"], title: "With VPP", kind: .flag,
                                 shown: AdminConfigFields.onEncoding { ["qsv", "vaapi"].contains(AdminConfigFields.accel($0)) }),
                AdminConfigField(object: .encoding, path: ["TonemappingAlgorithm"], title: "Algorithm", kind: .choice([
                    .init("none", "None"), .init("clip", "Clip"), .init("linear", "Linear"), .init("gamma", "Gamma"),
                    .init("reinhard", "Reinhard"), .init("hable", "Hable"), .init("mobius", "Möbius"), .init("bt2390", "BT.2390"),
                ]), shown: tone),
                AdminConfigField(object: .encoding, path: ["TonemappingMode"], title: "Mode", kind: .choice([
                    .init("auto", "Automatic"), .init("max", "Max"), .init("rgb", "RGB"), .init("lum", "Luminance"), .init("itp", "ITP"),
                ]), shown: tone),
                AdminConfigField(object: .encoding, path: ["TonemappingRange"], title: "Range", kind: .choice([
                    .init("auto", "Automatic"), .init("tv", "TV"), .init("pc", "PC"),
                ]), shown: tone),
                AdminConfigField(object: .encoding, path: ["TonemappingDesat"], title: "Desaturation", kind: .decimal(min: 0, max: 100), shown: tone),
                AdminConfigField(object: .encoding, path: ["TonemappingPeak"], title: "Peak", kind: .decimal(min: 0, max: 10_000), unit: "nits", shown: tone),
                AdminConfigField(object: .encoding, path: ["TonemappingParam"], title: "Parameter", kind: .decimal(min: -1000, max: 1000), shown: tone),
            ]),
            AdminConfigGroup(title: "Encoding", footer: "Lower CRF is better picture and bigger files. A faster preset uses less of the server.", fields: [
                AdminConfigField(object: .encoding, path: ["EncoderPreset"], title: "Preset", kind: .choice([
                    .init("auto", "Automatic"), .init("veryslow", "Very Slow"), .init("slower", "Slower"), .init("slow", "Slow"),
                    .init("medium", "Medium"), .init("fast", "Fast"), .init("faster", "Faster"), .init("veryfast", "Very Fast"),
                    .init("superfast", "Super Fast"), .init("ultrafast", "Ultra Fast"),
                ])),
                AdminConfigField(object: .encoding, path: ["H264Crf"], title: "H.264 CRF", kind: .whole(min: 0, max: 51)),
                AdminConfigField(object: .encoding, path: ["H265Crf"], title: "HEVC CRF", kind: .whole(min: 0, max: 51)),
                AdminConfigField(object: .encoding, path: ["EncodingThreadCount"], title: "Threads", kind: .whole(min: -1, max: 256),
                                 note: "−1 lets the server decide; 0 uses every core."),
                AdminConfigField(object: .encoding, path: ["DownMixAudioBoost"], title: "Downmix Audio Boost", kind: .decimal(min: 0.5, max: 20),
                                 note: "Louder stereo when surround sound is mixed down. 1 keeps the volume."),
                transcodePath,
            ]),
            AdminConfigGroup(title: "Server Load", footer: "Throttling pauses a conversion once it's far enough ahead of the viewer. Deleting segments frees disk space as they're watched.", fields: [
                AdminConfigField(object: .encoding, path: ["EnableThrottling"], title: "Throttle Transcodes", kind: .flag),
                AdminConfigField(object: .encoding, path: ["ThrottleDelaySeconds"], title: "Throttle After", kind: .whole(min: 10, max: 86_400), unit: "seconds",
                                 shown: AdminConfigFields.onEncoding { $0.raw["EnableThrottling"]?.bool == true }),
                AdminConfigField(object: .encoding, path: ["EnableSegmentDeletion"], title: "Delete Watched Segments", kind: .flag),
                AdminConfigField(object: .encoding, path: ["SegmentKeepSeconds"], title: "Keep Segments For", kind: .whole(min: 10, max: 86_400), unit: "seconds",
                                 shown: AdminConfigFields.onEncoding { $0.raw["EnableSegmentDeletion"]?.bool == true }),
                AdminConfigField(object: .encoding, path: ["EnableSubtitleExtraction"], title: "Extract Subtitles on the Fly", kind: .flag,
                                 note: "Lets apps show embedded subtitles without converting the video."),
            ]),
            AdminConfigGroup(title: "Resume", footer: "Stopped before the minimum, a title counts as not started; after the maximum, as watched.", fields: [
                AdminConfigField(object: .general, path: ["MinResumePct"], title: "Minimum", kind: .whole(min: 0, max: 100), unit: "%"),
                AdminConfigField(object: .general, path: ["MaxResumePct"], title: "Maximum", kind: .whole(min: 1, max: 100), unit: "%"),
                AdminConfigField(object: .general, path: ["MinResumeDurationSeconds"], title: "Shortest Resumable", kind: .whole(min: 0, max: 86_400), note: "Shorter videos always start from the beginning.",
                                 unit: "seconds"),
                AdminConfigField(object: .general, path: ["MinAudiobookResume"], title: "Audiobook Minimum", kind: .whole(min: 0, max: 600), unit: "minutes"),
                AdminConfigField(object: .general, path: ["MaxAudiobookResume"], title: "Audiobook Left at End", kind: .whole(min: 0, max: 600), unit: "minutes"),
            ]),
            AdminConfigGroup(title: "Streaming", footer: "A limit for each stream to a device outside the server's network. 0 is no limit.", fields: [
                AdminConfigField(object: .general, path: ["RemoteClientBitrateLimit"], title: "Internet Limit", kind: .decimal(min: 0, max: 1000),
                                 unit: "Mbps", scale: 1_000_000),
            ]),
            AdminConfigGroup(title: "Trickplay", footer: "The small pictures shown while scrubbing. Libraries choose whether to make them.", fields: [
                AdminConfigField(object: .general, path: ["TrickplayOptions", "EnableHwAcceleration"], title: "Hardware Decoding", kind: .flag),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "EnableHwEncoding"], title: "Hardware Encoding", kind: .flag),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "EnableKeyFrameOnlyExtraction"], title: "Key Frames Only", kind: .flag,
                                 note: "Much faster, less exact."),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "ScanBehavior"], title: "During Scans", kind: .choice([
                    .init("NonBlocking", "Don't hold up the scan"), .init("Blocking", "Wait for the pictures"),
                ])),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "Interval"], title: "Every", kind: .whole(min: 1, max: 3600),
                                 unit: "seconds", scale: 1000),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "WidthResolutions"], title: "Widths", kind: .list(.whole(min: 16, max: 3840)),
                                 note: "Picture widths in pixels, separated by commas."),
            ]),
            AdminConfigGroup(title: "Advanced", advanced: true, fields: [
                AdminConfigField(object: .encoding, path: ["MaxMuxingQueueSize"], title: "Max Muxing Queue", kind: .whole(min: 128, max: 65_536), unit: "packets"),
                AdminConfigField(object: .encoding, path: ["DeinterlaceMethod"], title: "Deinterlacing", kind: .choice([
                    .init("yadif", "YADIF"), .init("bwdif", "BWDIF"),
                ])),
                AdminConfigField(object: .encoding, path: ["DeinterlaceDoubleRate"], title: "Double the Frame Rate", kind: .flag),
                AdminConfigField(object: .encoding, path: ["DownMixStereoAlgorithm"], title: "Stereo Downmix", kind: .choice([
                    .init("None", "None"), .init("Dave750", "Dave750"), .init("NightmodeDialogue", "Night Mode Dialogue"),
                    .init("Rfc7845", "RFC 7845"), .init("Ac4", "AC-4"),
                ])),
                AdminConfigField(object: .encoding, path: ["EnableAudioVbr"], title: "Variable Bitrate Audio", kind: .flag),
                AdminConfigField(object: .encoding, path: ["SubtitleExtractionTimeoutMinutes"], title: "Subtitle Extraction Limit", kind: .whole(min: 1, max: 600), unit: "minutes"),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "TileWidth"], title: "Trickplay Tile Width", kind: .whole(min: 1, max: 100)),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "TileHeight"], title: "Trickplay Tile Height", kind: .whole(min: 1, max: 100)),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "Qscale"], title: "Trickplay Quality Scale", kind: .whole(min: 2, max: 31),
                                 note: "Lower is better quality."),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "JpegQuality"], title: "Trickplay JPEG Quality", kind: .whole(min: 1, max: 100)),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "ProcessThreads"], title: "Trickplay Threads", kind: .whole(min: 0, max: 256)),
                AdminConfigField(object: .general, path: ["TrickplayOptions", "ProcessPriority"], title: "Trickplay Priority", kind: .choice([
                    .init("Idle", "Idle"), .init("BelowNormal", "Below Normal"), .init("Normal", "Normal"),
                    .init("AboveNormal", "Above Normal"), .init("High", "High"),
                ])),
            ]),
        ]
    }()

    // Networking.
    static let network: [AdminConfigGroup] = [
        AdminConfigGroup(title: "Ports", footer: "The ports the server listens on, and the ones a router sends to them from the internet. A change needs a restart.", fields: [
            AdminConfigField(object: .network, path: ["InternalHttpPort"], title: "HTTP Port", kind: .whole(min: 1, max: 65_535), restart: true),
            AdminConfigField(object: .network, path: ["InternalHttpsPort"], title: "HTTPS Port", kind: .whole(min: 1, max: 65_535), restart: true),
            AdminConfigField(object: .network, path: ["PublicHttpPort"], title: "Public HTTP Port", kind: .whole(min: 1, max: 65_535), restart: true),
            AdminConfigField(object: .network, path: ["PublicHttpsPort"], title: "Public HTTPS Port", kind: .whole(min: 1, max: 65_535), restart: true),
        ]),
        AdminConfigGroup(title: "HTTPS", footer: "The certificate is a PKCS #12 file on the server. Requiring HTTPS redirects plain HTTP to it.", fields: [
            AdminConfigField(object: .network, path: ["EnableHttps"], title: "HTTPS", kind: .flag, restart: true),
            AdminConfigField(object: .network, path: ["RequireHttps"], title: "Require HTTPS", kind: .flag, restart: true),
            AdminConfigField(object: .network, path: ["CertificatePath"], title: "Certificate", kind: .path(file: true), restart: true),
            AdminConfigField(object: .network, path: ["CertificatePassword"], title: "Certificate Password", kind: .secret, restart: true),
        ]),
        AdminConfigGroup(title: "Address", footer: "A base URL puts the server under a path, such as /jellyfin. Every app's address changes with it.", fields: [
            AdminConfigField(object: .network, path: ["BaseUrl"], title: "Base URL", kind: .text(.baseURL), empty: "None", restart: true),
            AdminConfigField(object: .network, path: ["LocalNetworkAddresses"], title: "Listen On", kind: .list(.bind),
                             note: "Addresses or interfaces, separated by commas. Empty listens on all of them.", restart: true),
            AdminConfigField(object: .network, path: ["EnableIPv4"], title: "IPv4", kind: .flag, restart: true),
            AdminConfigField(object: .network, path: ["EnableIPv6"], title: "IPv6", kind: .flag, restart: true),
            AdminConfigField(object: .network, path: ["AutoDiscovery"], title: "Let Apps Find the Server", kind: .flag,
                             note: "Answer apps looking for servers on the local network.", restart: true),
        ]),
        AdminConfigGroup(title: "Local Network", footer: "Networks counted as local, for remote access and bitrate limits. Empty counts the usual private ranges. Known proxies are trusted to say who's really connecting; changing them needs a restart.", fields: [
            AdminConfigField(object: .network, path: ["LocalNetworkSubnets"], title: "LAN Networks", kind: .list(.network),
                             note: "Such as 192.168.1.0/24, separated by commas."),
            AdminConfigField(object: .network, path: ["KnownProxies"], title: "Known Proxies", kind: .list(.host),
                             note: "Addresses or host names, separated by commas.", restart: true),
        ]),
        AdminConfigGroup(title: "Remote Access", footer: "Turned off, only the local network can connect. The filter allows, or blocks, only the addresses listed; empty lets everyone through.", fields: [
            AdminConfigField(object: .network, path: ["EnableRemoteAccess"], title: "Remote Access", kind: .flag),
            AdminConfigField(object: .network, path: ["RemoteIPFilter"], title: "Address Filter", kind: .list(.network),
                             note: "Addresses or networks, separated by commas.",
                             shown: { $0[.network].raw["EnableRemoteAccess"]?.bool == true }),
            AdminConfigField(object: .network, path: ["IsRemoteIPFilterBlacklist"], title: "Filter Mode", kind: .choice([
                .init("false", "Allow only these"), .init("true", "Block these"),
            ]), shown: { $0[.network].raw["EnableRemoteAccess"]?.bool == true }),
        ]),
    ]

    // Branding.
    static let loginDisclaimer = AdminConfigField(object: .branding, path: ["LoginDisclaimer"], title: "Sign-In Message", kind: .message,
                                                  note: "Shown under the sign-in form.", empty: "None")
    static let customCss = AdminConfigField(object: .branding, path: ["CustomCss"], title: "Custom CSS", kind: .code)
    static let branding: [AdminConfigGroup] = [
        AdminConfigGroup(title: "Sign-In", footer: "Shown at the bottom of the web client's sign-in page.", fields: [loginDisclaimer]),
        AdminConfigGroup(title: "Custom CSS", footer: "Styles for the web client only. Aquarium and other apps ignore them.", fields: [customCss]),
        AdminConfigGroup(title: "Splash Screen", footer: "The picture the web client shows while it starts. Change the picture in the web dashboard.", fields: [
            AdminConfigField(object: .branding, path: ["SplashscreenEnabled"], title: "Splash Screen", kind: .flag),
        ]),
    ]

    // Live TV recordings.
    static let liveTV: [AdminConfigGroup] = [
        AdminConfigGroup(title: "Recordings", footer: "Folders on the server. Empty uses the server's data folder.", fields: [
            AdminConfigField(object: .livetv, path: ["RecordingPath"], title: "Recordings", kind: .path(file: false), empty: "Server default"),
            AdminConfigField(object: .livetv, path: ["MovieRecordingPath"], title: "Film Recordings", kind: .path(file: false), empty: "With the rest"),
            AdminConfigField(object: .livetv, path: ["SeriesRecordingPath"], title: "Series Recordings", kind: .path(file: false), empty: "With the rest"),
            AdminConfigField(object: .livetv, path: ["EnableRecordingSubfolders"], title: "Subfolders", kind: .flag,
                             note: "A folder for each kind: films, sport, news, kids…"),
        ]),
        AdminConfigGroup(title: "Padding", footer: "Start early and finish late, for programmes that don't keep time.", fields: [
            AdminConfigField(object: .livetv, path: ["PrePaddingSeconds"], title: "Start Early", kind: .whole(min: 0, max: 120), unit: "minutes", scale: 60),
            AdminConfigField(object: .livetv, path: ["PostPaddingSeconds"], title: "Finish Late", kind: .whole(min: 0, max: 240), unit: "minutes", scale: 60),
        ]),
        AdminConfigGroup(title: "Advanced", advanced: true, fields: [
            AdminConfigField(object: .livetv, path: ["SaveRecordingNFO"], title: "Save Details Beside Recordings", kind: .flag),
            AdminConfigField(object: .livetv, path: ["SaveRecordingImages"], title: "Save Pictures Beside Recordings", kind: .flag),
            AdminConfigField(object: .livetv, path: ["EnableOriginalAudioWithEncodedRecordings"], title: "Keep Original Audio", kind: .flag),
            AdminConfigField(object: .livetv, path: ["RecordingPostProcessor"], title: "Post-Processor", kind: .path(file: true), empty: "None"),
            AdminConfigField(object: .livetv, path: ["RecordingPostProcessorArguments"], title: "Post-Processor Arguments", kind: .text(.any)),
        ]),
    ]

    /// The kinds of object a page edits.
    static func kinds(_ groups: [AdminConfigGroup]) -> [AdminConfigKind] {
        let used = Set(groups.flatMap(\.fields).map(\.object))
        return AdminConfigKind.allCases.filter(used.contains)
    }
}

// MARK: - Live TV

/// A tuner as the server keeps it (`TunerHostInfo`), whole.
struct AdminTunerHost: Codable, Sendable, Hashable, Identifiable {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(from decoder: any Decoder) throws { raw = try [String: JSONValue](from: decoder) }
    func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    var id: String { raw["Id"]?.string ?? "" }
    var type: String { raw["Type"]?.string ?? "" }
    var url: String { raw["Url"]?.string ?? "" }
    var friendlyName: String { raw["FriendlyName"]?.string ?? "" }
    var deviceId: String { raw["DeviceId"]?.string ?? "" }

    var title: String {
        if !friendlyName.isEmpty { return friendlyName }
        return AdminTunerHost.typeName(type)
    }

    static func typeName(_ type: String) -> String {
        switch type.lowercased() {
        case "m3u": "M3U Playlist"
        case "hdhomerun": "HDHomeRun"
        case "satip": "SAT>IP"
        default: type.isEmpty ? "Tuner" : type
        }
    }
}

/// `/LiveTv/TunerHosts/Types`.
struct AdminTunerType: Decodable, Sendable, Hashable, Identifiable {
    var Name: String
    var Id: String
    var id: String { Id }
}

/// A new tuner, as the add form has it.
struct AdminTunerDraft: Sendable, Hashable {
    var type = "m3u"
    var url = ""
    var name = ""
    var deviceId = ""
    /// Streams at once; 0 is no limit.
    var tunerCount = 0
    var favoritesOnly = false
    var hardwareTranscoding = true
    var streamSharing = true

    init() {}

    /// A tuner the server found on its network.
    init(found: AdminTunerHost) {
        type = found.type.isEmpty ? "hdhomerun" : found.type
        url = found.url
        name = found.friendlyName
        deviceId = found.deviceId
        if let n = found.raw["TunerCount"]?.number { tunerCount = Int(n) }
    }

    var refusal: AdminConfigRefusal? {
        let address = url.trimmingCharacters(in: .whitespaces)
        if type.trimmingCharacters(in: .whitespaces).isEmpty { return .noTunerType }
        if address.isEmpty { return .noTunerAddress }
        if type == "hdhomerun", URL(string: address)?.scheme == nil, AdminAddress.ip(address) == nil, !AdminAddress.isHostName(address) {
            return .badTunerAddress
        }
        if tunerCount < 0 || tunerCount > 64 { return .badTunerCount }
        return nil
    }

    /// The whole `TunerHostInfo` the web dashboard sends for a new tuner.
    var body: [String: JSONValue] {
        func text(_ s: String) -> JSONValue {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? .null : .string(t)
        }
        return [
            "Type": .string(type),
            "Url": text(url),
            "FriendlyName": text(name),
            "DeviceId": text(deviceId),
            "UserAgent": .null,
            "TunerCount": .number(Double(tunerCount)),
            "FallbackMaxStreamingBitrate": .number(30_000_000),
            "ImportFavoritesOnly": .bool(favoritesOnly),
            "AllowHWTranscoding": .bool(hardwareTranscoding),
            "AllowFmp4TranscodingContainer": .bool(false),
            "AllowStreamSharing": .bool(streamSharing),
            "EnableStreamLooping": .bool(false),
            "IgnoreDts": .bool(true),
            "ReadAtNativeFramerate": .bool(false),
        ]
    }
}

/// A guide provider as the server keeps it (`ListingsProviderInfo`), whole.
struct AdminListingProvider: Codable, Sendable, Hashable, Identifiable {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(from decoder: any Decoder) throws { raw = try [String: JSONValue](from: decoder) }
    func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    var id: String { raw["Id"]?.string ?? "" }
    var type: String { raw["Type"]?.string ?? "" }
    var path: String { raw["Path"]?.string ?? "" }
    var title: String {
        switch type.lowercased() {
        case "xmltv": "XMLTV"
        case "schedulesdirect": "Schedules Direct"
        default: type
        }
    }
    var detail: String {
        if !path.isEmpty { return path }
        return [raw["ListingsId"]?.string, raw["ZipCode"]?.string].compactMap { $0 }.joined(separator: " · ")
    }

    /// A new XMLTV provider: the server's default provider object (its
    /// categories) with the file or address of the guide.
    static func xmltv(_ path: String, defaults: AdminListingProvider) -> AdminListingProvider {
        var raw = defaults.raw
        raw["Type"] = .string("xmltv")
        raw["Path"] = .string(path.trimmingCharacters(in: .whitespaces))
        raw.removeValue(forKey: "Id")
        if raw["EnableAllTuners"] == nil { raw["EnableAllTuners"] = .bool(true) }
        return AdminListingProvider(raw: raw)
    }
}

/// What the Live TV page lists, from the `livetv` object.
extension AdminConfig {
    var tuners: [AdminTunerHost] {
        (raw["TunerHosts"]?.array ?? []).compactMap(\.object).map(AdminTunerHost.init(raw:))
    }
    var listingProviders: [AdminListingProvider] {
        (raw["ListingProviders"]?.array ?? []).compactMap(\.object).map(AdminListingProvider.init(raw:))
    }
}

/// `/ScheduledTasks`, for finding one by its key.
struct AdminTaskKey: Decodable, Sendable {
    var Id: String
    var Key: String?
}

// MARK: - Refusals

enum AdminConfigRefusal: LocalizedError, Equatable, Sendable {
    case invalid(String)
    case noId
    case noTunerType
    case noTunerAddress
    case badTunerAddress
    case badTunerCount
    case noGuidePath
    case noGuideTask
    case folderMissing(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        case .noId: "The server didn't say which one that is."
        case .noTunerType: "Choose the kind of tuner."
        case .noTunerAddress: "Enter the tuner's address, or the playlist's file or URL."
        case .badTunerAddress: "That isn't an address the tuner can have."
        case .badTunerCount: "Enter how many streams it can send at once: 0 for no limit, up to 64."
        case .noGuidePath: "Enter the guide's file on the server, or its URL."
        case .noGuideTask: "The server has no Refresh Guide task."
        case .folderMissing(let path): "The server can't find \(path)."
        }
    }
}

/// `/Localization/Options`: the languages the server's own pages come in.
struct AdminLocalizationOption: Decodable, Sendable, Hashable, Identifiable {
    var Name: String?
    var Value: String?
    var id: String { Value ?? Name ?? "" }
}
