//  The full diagnostic log: one text file that says what this device is,
//  how the app is set, what it has downloaded, and everything it logged
//  since launch — saved from Settings → About and sent with the share sheet.
//
//  It used to be a button on the Apple Watch's Diagnostics page that saved
//  the phone's side of a watch transfer. But the log it saved was already
//  the whole app's, and a problem with a download or the player had no
//  business being reported from the watch's page.
//
//  An Apple TV has no share sheet, no Files and no mail, so there the same
//  text goes to the Jellyfin server instead (`send`): the server keeps a log
//  an app hands it with its own (`POST /ClientLog/Document`), where whoever
//  runs the server can read it beside the server's account of the same
//  minute. Built for the evening of 2026-12-31, when a 4K film froze after
//  every climb on a real Apple TV and the box had kept nothing to say why.

import Foundation
import OSLog

enum DiagnosticLog {
    /// One download, as the log lists it.
    struct Download: Sendable, Hashable {
        var title: String
        var quality: String
        var transport: String
        var status: String
        /// The soundtrack a stream download was asked for, as the server
        /// numbers it; nil is the file's own default, or a file with them all.
        var audioTrack: Int?
        var bytes: Int64
        var error: String?
    }

    #if !os(tvOS)
    /// Where saved logs are kept until they are shared. Caches: a log is a
    /// thing to send, not to keep, and the system may clear it.
    static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func fileName(at date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return "Aquarium-Diagnostics-\(f.string(from: date)).log"
    }
    #endif

    /// The log's text, from its parts. Pure, so it can be tested. Nil for
    /// `downloads` leaves the section out: an Apple TV has none. Sign-in keys
    /// are blanked on the way out (`scrubbed`).
    static func compose(
        date: Date, facts: [(String, String)], settings: [(String, String)],
        downloads: [Download]?, entries: [String], watchLog: (name: String, text: String)? = nil
    ) -> String {
        var out = ["Aquarium diagnostic log, saved \(date.ISO8601Format())", ""]
        func table(_ title: String, _ rows: [(String, String)]) {
            out.append("== \(title) ==")
            out += rows.map { "\($0.0): \($0.1)" }
            out.append("")
        }
        table("Device", facts)
        table("Settings", settings)
        if let downloads { out.append("== Downloads (\(downloads.count)) ==") }
        for d in downloads ?? [] {
            var line = "\(d.status) · \(d.title) · \(d.quality.isEmpty ? "no quality" : d.quality) · \(d.transport)"
            if let track = d.audioTrack { line += " · audio track \(track)" }
            line += " · \(d.bytes) bytes"
            if let error = d.error, !error.isEmpty { line += " · error: \(error)" }
            out.append(line)
        }
        if downloads != nil { out.append("") }
        out.append("\(logHeading) (\(entries.count) lines) ==")
        out += entries
        if let watchLog {
            out += ["", "== Latest Apple Watch log (\(watchLog.name)) ==", watchLog.text]
        }
        return scrubbed(out.joined(separator: "\n") + "\n")
    }

    /// How the section of log lines begins; `fitted` keeps what is above it.
    static let logHeading = "== Log since launch"

    /// The same text with every sign-in key blanked. The app's own lines
    /// carry none, but mpv's do when a stream won't open: it names the
    /// address it failed on, and a converted stream's address ends in
    /// `ApiKey=`. A log is made to be handed to someone.
    static func scrubbed(_ text: String) -> String {
        secret.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                        withTemplate: "$1<removed>")
    }

    /// A key's name, whatever joins it to its value, and the value: in an
    /// address (`ApiKey=…`, `api_key%3D…`), in the sign-in header
    /// (`Token="…"`) and in JSON (`"AccessToken":"…"`).
    private static let secret = try! NSRegularExpression(
        pattern: #"((?:api_?key|access_?token|token)"?\s*(?:=|%3D|:)\s*"?)[A-Za-z0-9._~+/-]{6,}"#,
        options: [.caseInsensitive])

    /// The most a Jellyfin server takes as one log is a million bytes, and it
    /// refuses a larger one whole (tried on 12.2.0, 2027-01-01). Under that,
    /// with room to spare.
    static let sendLimit = 950_000

    /// The text cut to what the server takes: everything above the log lines,
    /// and as many of the newest lines as fit. The newest, because the log is
    /// sent after the thing it is wanted for, and an app left open for a week
    /// has a week of lines before it.
    static func fitted(_ text: String, to limit: Int = sendLimit) -> String {
        guard text.utf8.count > limit else { return text }
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let heading = lines.firstIndex { $0.hasPrefix(logHeading) }
        let head = heading.map { Array(lines[...$0]) } ?? []
        let body = heading.map { Array(lines[($0 + 1)...]) } ?? lines
        func note(_ dropped: Int) -> String { "(the oldest \(dropped) lines are left out: the server takes a log under a million bytes)" }
        var room = limit - head.reduce(0) { $0 + $1.utf8.count + 1 } - note(body.count).utf8.count - 1
        var kept = body.count
        while kept > 0, room >= body[kept - 1].utf8.count + 1 {
            kept -= 1
            room -= body[kept].utf8.count + 1
        }
        return (head + [note(kept)] + body[kept...]).joined(separator: "\n") + "\n"
    }

    /// The soundtrack a download's address asks for.
    static func audioTrack(inSourceURL url: String) -> Int? {
        URLComponents(string: url)?.queryItems?
            .first { $0.name.caseInsensitiveCompare("AudioStreamIndex") == .orderedSame }?.value.flatMap(Int.init)
    }

    /// Everything this process has logged since launch that is the app's
    /// own, plus any error or fault from the system's frameworks.
    static func entries() async -> [String] {
        let subsystem = Bundle.main.bundleIdentifier ?? "Aquarium"
        return await Task.detached(priority: .utility) {
            guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
                  let entries = try? store.getEntries(at: store.position(timeIntervalSinceLatestBoot: 0)) else { return [] }
            let stamp = ISO8601DateFormatter()
            stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var out: [String] = []
            for case let entry as OSLogEntryLog in entries {
                let ours = entry.subsystem == subsystem
                guard ours || entry.level.rawValue >= OSLogEntryLog.Level.error.rawValue else { continue }
                let level = entry.level == .fault ? "F" : (entry.level == .error ? "E" : "N")
                out.append("\(stamp.string(from: entry.date)) \(level) [\(entry.subsystem):\(entry.category)] \(entry.composedMessage)")
            }
            return out
        }.value
    }

    /// The whole log as it stands now.
    @MainActor
    static func text(at now: Date = Date()) async -> String {
        let prefs = Preferences.shared
        let client = JellyfinClient.shared
        let info = ProcessInfo.processInfo
        var facts: [(String, String)] = [
            ("Aquarium", "\(Bundle.appVersion) (\(Bundle.appBuild))"),
            ("System", "\(platform) \(info.operatingSystemVersionString)"),
            ("Model", model),
            ("Playback engine", PlayerModel.shared.engineDescription),
            ("Signed in", client.session == nil ? "no" : "yes"),
            ("Server reachable", client.isOffline ? "no" : "yes"),
            ("Low Power Mode", info.isLowPowerModeEnabled ? "on" : "off"),
        ]
        #if os(tvOS)
        // What the player is doing as the log is sent: the button is pressed
        // with the film that went wrong often still open behind Settings.
        facts.append(("Player", PlayerModel.shared.isActive ? PlayerModel.shared.autoStateForLog : "nothing playing"))
        let settings: [(String, String)] = [
            ("Quality", prefs.adaptiveQuality ? "Auto" : Quality.label(for: prefs.defaultBitrate)),
            ("Speed check", prefs.speedCheck ? "on" : "off"),
            ("Audio language", prefs.audioLanguage.isEmpty ? "file's choice" : prefs.audioLanguage),
            ("Subtitles", prefs.subtitleLanguage.isEmpty ? "file's choice" : prefs.subtitleLanguage),
        ]
        return compose(date: now, facts: facts, settings: settings, downloads: nil, entries: await entries())
        #else
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage {
            facts.append(("Free space", "\(free) bytes"))
        }
        let settings: [(String, String)] = [
            ("Download quality", prefs.downloadQuality),
            ("Download audio language", prefs.downloadAudioLanguage.isEmpty ? "file's choice" : prefs.downloadAudioLanguage),
            ("Downloads at once", String(prefs.downloadConcurrency)),
            ("Downloads on Wi-Fi only", prefs.downloadsWiFiOnly ? "on" : "off"),
            ("Audio language", prefs.audioLanguage.isEmpty ? "file's choice" : prefs.audioLanguage),
            ("Subtitles", prefs.subtitleLanguage.isEmpty ? "file's choice" : prefs.subtitleLanguage),
        ]
        let downloads = DownloadManager.shared.records.map {
            Download(
                title: $0.title, quality: $0.quality, transport: $0.transport.rawValue, status: $0.status.rawValue,
                audioTrack: audioTrack(inSourceURL: $0.sourceURL),
                bytes: max($0.receivedBytes, $0.totalBytes), error: $0.errorMessage)
        }
        let lines = await entries()
        var watchLog: (name: String, text: String)?
        #if os(iOS)
        WatchLink.shared.reloadWatchLogs()
        if let newest = WatchLink.shared.watchLogs.first(where: { !$0.lastPathComponent.hasPrefix("AquariumPhone") }),
           let text = try? String(contentsOf: newest, encoding: .utf8) {
            watchLog = (newest.lastPathComponent, text)
        }
        #endif
        return compose(date: now, facts: facts, settings: settings, downloads: downloads, entries: lines, watchLog: watchLog)
        #endif
    }

    #if !os(tvOS)
    /// Write the log and say where. Nil if the file couldn't be written.
    @MainActor
    static func save() async -> URL? {
        let now = Date()
        let text = await text(at: now)
        // One at a time: a log is saved to be sent, and the last one is stale.
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: old)
        }
        let url = folder.appendingPathComponent(fileName(at: now))
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return url
    }
    #endif

    // MARK: - To the server

    /// How a send went, for the row that asked for it.
    enum Sent: Equatable {
        /// `name` is the file in the server's log folder.
        case sent(name: String, bytes: Int, at: Date)
        case failed(String)
    }

    /// Hand the log to the Jellyfin server this device is signed in to, cut
    /// to what it takes. Nothing about a failure here is the app's to act on:
    /// it doesn't count towards offline and signs nobody out.
    @MainActor
    static func send() async -> Sent {
        let now = Date()
        let text = fitted(await text(at: now))
        do {
            let name = try await JellyfinClient.shared.uploadClientLog(text)
            log.notice("diagnostic log sent to the server as \(name, privacy: .public), \(text.utf8.count) bytes")
            return .sent(name: name, bytes: text.utf8.count, at: now)
        } catch {
            log.notice("diagnostic log not sent: \(String(describing: error), privacy: .public)")
            return .failed(whyNotSent(error))
        }
    }

    /// A failed send, in a few words: the row has one line to say it in.
    static func whyNotSent(_ error: any Error) -> String {
        switch error as? APIError {
        case .server(status: 403, _): "Log uploads are turned off on the server"
        case .server(status: 401, _): "The server didn't accept this sign-in"
        case .server(status: 413, _): "The log was too big for the server"
        case .server(let status, _): "The server answered with an error (\(status))"
        case .offline: "The server couldn't be reached"
        case .notConfigured: "Not signed in"
        default: "The log couldn't be sent"
        }
    }

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "diagnostics")

    private static var platform: String {
        #if os(macOS)
        "macOS"
        #elseif os(tvOS)
        "tvOS"
        #else
        "iOS"
        #endif
    }

    private static var model: String {
        var size = 0
        #if os(macOS)
        let name = "hw.model"
        #else
        let name = "hw.machine"
        #endif
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var value = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &value, &size, nil, 0)
        return String(cString: value)
    }
}
