//  The full diagnostic log: one text file that says what this device is,
//  how the app is set, what it has downloaded, and everything it logged
//  since launch — saved from Settings → About and sent with the share sheet.
//
//  It used to be a button on the Apple Watch's Diagnostics page that saved
//  the phone's side of a watch transfer. But the log it saved was already
//  the whole app's, and a problem with a download or the player had no
//  business being reported from the watch's page.

#if !os(tvOS)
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

    /// The log's text, from its parts. Pure, so it can be tested.
    static func compose(
        date: Date, facts: [(String, String)], settings: [(String, String)],
        downloads: [Download], entries: [String], watchLog: (name: String, text: String)? = nil
    ) -> String {
        var out = ["Aquarium diagnostic log, saved \(date.ISO8601Format())", ""]
        func table(_ title: String, _ rows: [(String, String)]) {
            out.append("== \(title) ==")
            out += rows.map { "\($0.0): \($0.1)" }
            out.append("")
        }
        table("Device", facts)
        table("Settings", settings)
        out.append("== Downloads (\(downloads.count)) ==")
        for d in downloads {
            var line = "\(d.status) · \(d.title) · \(d.quality.isEmpty ? "no quality" : d.quality) · \(d.transport)"
            if let track = d.audioTrack { line += " · audio track \(track)" }
            line += " · \(d.bytes) bytes"
            if let error = d.error, !error.isEmpty { line += " · error: \(error)" }
            out.append(line)
        }
        out.append("")
        out.append("== Log since launch (\(entries.count) lines) ==")
        out += entries
        if let watchLog {
            out += ["", "== Latest Apple Watch log (\(watchLog.name)) ==", watchLog.text]
        }
        return out.joined(separator: "\n") + "\n"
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

    /// Write the log and say where. Nil if the file couldn't be written.
    @MainActor
    static func save() async -> URL? {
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
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage {
            facts.append(("Free space", "\(free) bytes"))
        }
        let settings: [(String, String)] = [
            ("Download quality", prefs.downloadQuality),
            ("Download audio language", prefs.downloadAudioLanguage.isEmpty ? "file's choice" : prefs.downloadAudioLanguage),
            ("Parallel downloads", String(prefs.downloadConcurrency)),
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
        let now = Date()
        let text = compose(date: now, facts: facts, settings: settings, downloads: downloads, entries: lines, watchLog: watchLog)
        // One at a time: a log is saved to be sent, and the last one is stale.
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: old)
        }
        let url = folder.appendingPathComponent(fileName(at: now))
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return url
    }

    private static var platform: String {
        #if os(macOS)
        "macOS"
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
#endif
