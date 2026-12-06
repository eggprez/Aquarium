//  The server dashboard's phase 2: what the scheduled tasks, devices and
//  session controls send and read.
//
//  Checked against Jellyfin 12.2.0 (the QA server's /api-docs/openapi.json
//  and live calls) on 2026-12-05. Worth knowing:
//  - `/ScheduledTasks` lists 20 tasks, 19 with `isHidden=false`. A task's
//    `State` is Idle, Running or Cancelling; `CurrentProgressPercentage` is
//    only there while it runs. `LastExecutionResult` is absent for a task
//    that has never run.
//  - `POST /ScheduledTasks/{id}/Triggers` replaces the whole list with the
//    array sent (`[]` clears it). Fields are only those the type uses:
//    Daily: TimeOfDayTicks; Weekly: + DayOfWeek; Interval: IntervalTicks;
//    Startup: none. Any of them may carry MaxRuntimeTicks (the time limit).
//  - A Stop (`DELETE /ScheduledTasks/Running/{id}`) on an idle task answers
//    500. The library scan doesn't honour a stop: it sits in Cancelling and
//    finishes as Completed.
//  - `/Devices` has no paging. The QA server's 11,097 devices are 4 MB and
//    ten seconds; the list is sorted and cut here, not by the server.
//  - `POST /Devices/Options?id=` with `{"CustomName": null}` takes a custom
//    name away; `""` leaves an empty one, which reads as no name. An unknown
//    id is accepted (and remembered). `DELETE /Devices?id=` revokes the
//    device's tokens (it is signed out) and answers 400 for an unknown id.
//  - A session takes Pause, Unpause, Stop and a message only when it has a
//    live connection to the server: `SupportsRemoteControl` is false for a
//    session that reported capabilities but holds no websocket, and the
//    server answers 204 to commands for it all the same, delivering nothing.

import Foundation
import SwiftUI

// MARK: - Sessions: what can be sent

/// A command for a session's player.
enum AdminPlayCommand: String, Sendable, CaseIterable {
    case pause = "Pause"
    case unpause = "Unpause"
    case stop = "Stop"

    var path: String { rawValue }
}

/// The body of `POST /Sessions/{id}/Message`.
struct AdminMessage: Codable, Sendable, Equatable {
    var Header: String
    var Text: String
    var TimeoutMs: Int?

    /// How long a message stays up on the other screen, unless told.
    static let defaultTimeout = 10_000
}

extension AdminSession {
    /// Whether the session can be sent anything: it has a live connection to
    /// the server. The server says 204 to a command for a session without
    /// one and the command goes nowhere, so the buttons aren't offered.
    var isControllable: Bool { SupportsRemoteControl == true }

    /// Whether Pause and Stop make sense: controllable, and playing.
    var canControlPlayback: Bool { isControllable && isPlaying }

    /// Whether a message can go to it: the client says it shows them.
    var canMessage: Bool {
        isControllable && (SupportedCommands ?? []).contains("DisplayMessage")
    }

    /// The command the play/pause button sends now.
    var pauseCommand: AdminPlayCommand { PlayState?.IsPaused == true ? .unpause : .pause }
}

// MARK: - Scheduled tasks

struct AdminTask: Decodable, Sendable, Identifiable, Hashable {
    var Id: String
    var Name: String?
    var State: String?
    var CurrentProgressPercentage: Double?
    var LastExecutionResult: AdminTaskResult?
    var Triggers: [AdminTaskTrigger]?
    var Description: String?
    var Category: String?
    var IsHidden: Bool?
    var Key: String?

    var id: String { Id }
    var state: AdminTaskState { AdminTaskState(raw: State) }

    /// How far through a running task is, 0...1, or nil when it isn't
    /// running or the server hasn't said yet.
    var progress: Double? {
        guard state != .idle, let p = CurrentProgressPercentage else { return nil }
        return min(1, max(0, p / 100))
    }

    var name: String { Name ?? Key ?? "Task" }

    /// "Running · 42%", "Stopping…", or what happened last time.
    var statusLine: String {
        switch state {
        case .running:
            if let p = progress { return "Running · \(Int((p * 100).rounded()))%" }
            return "Running"
        case .cancelling:
            return "Stopping…"
        case .idle:
            guard let last = LastExecutionResult else { return "Never run" }
            return last.summary
        }
    }

    /// The schedule in words, or "Run by hand only".
    var scheduleLine: String {
        let triggers = (Triggers ?? []).map(AdminTriggerDraft.init(trigger:))
        guard !triggers.isEmpty else { return "Run by hand only" }
        return triggers.map(\.summary).joined(separator: "; ")
    }

    /// The task that a library scan runs as, by its key.
    static let libraryScanKey = "RefreshLibrary"

    /// Tasks grouped by category, the groups and the tasks in each by name,
    /// as the web dashboard lists them.
    nonisolated static func grouped(_ tasks: [AdminTask]) -> [(category: String, tasks: [AdminTask])] {
        let groups = Dictionary(grouping: tasks) { ($0.Category?.isEmpty == false ? $0.Category : nil) ?? "Other" }
        return groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { key in
            (key, groups[key, default: []].sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }
}

enum AdminTaskState: String, Sendable {
    case idle, running, cancelling

    init(raw: String?) {
        self = AdminTaskState(rawValue: (raw ?? "").lowercased()) ?? .idle
    }
}

struct AdminTaskResult: Decodable, Sendable, Hashable {
    var StartTimeUtc: String?
    var EndTimeUtc: String?
    var Status: String?
    var Name: String?
    var Key: String?
    var Id: String?
    var ErrorMessage: String?
    var LongErrorMessage: String?

    var status: AdminTaskOutcome { AdminTaskOutcome(raw: Status) }
    var ended: Date? { Format.parseDate(EndTimeUtc) }
    var started: Date? { Format.parseDate(StartTimeUtc) }

    /// How long it ran, or nil without both times.
    var duration: TimeInterval? {
        guard let s = started, let e = ended, e >= s else { return nil }
        return e.timeIntervalSince(s)
    }

    /// "Completed 2 hours ago", "Failed yesterday".
    var summary: String {
        let when = ended.map { Self.relative($0) } ?? ""
        return [status.title, when].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func relative(_ date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 45 { return "just now" }
        return date.formatted(.relative(presentation: .named))
    }
}

enum AdminTaskOutcome: String, Sendable {
    case completed, failed, cancelled, aborted, unknown

    init(raw: String?) {
        self = AdminTaskOutcome(rawValue: (raw ?? "").lowercased()) ?? .unknown
    }

    var title: String {
        switch self {
        case .completed: "Completed"
        case .failed: "Failed"
        case .cancelled: "Stopped"
        case .aborted: "Aborted"
        case .unknown: "Finished"
        }
    }

    var tone: StatusPill.Tone {
        switch self {
        case .completed: .ok
        case .failed, .aborted: .bad
        case .cancelled, .unknown: .neutral
        }
    }
}

/// One trigger as the server sends and takes it. Optional fields are left
/// out of the JSON when nil: the server keeps only what a type uses.
struct AdminTaskTrigger: Codable, Sendable, Hashable {
    var `Type`: String
    var TimeOfDayTicks: Int64?
    var IntervalTicks: Int64?
    var DayOfWeek: String?
    var MaxRuntimeTicks: Int64?
}

/// One trigger as the editor holds it: what kind, and the one or two values
/// that kind takes, with the time limit beside it.
struct AdminTriggerDraft: Hashable, Sendable, Identifiable {
    enum Kind: String, CaseIterable, Sendable, Identifiable {
        case daily = "DailyTrigger"
        case weekly = "WeeklyTrigger"
        case interval = "IntervalTrigger"
        case startup = "StartupTrigger"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .daily: "Daily"
            case .weekly: "Weekly"
            case .interval: "On an interval"
            case .startup: "When the server starts"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    /// Minutes after midnight, for daily and weekly.
    var minuteOfDay: Int = 3 * 60
    /// Sunday is 1, as `Calendar` counts, for weekly.
    var weekday: Int = 1
    /// Minutes between runs, for an interval.
    var intervalMinutes: Int = 24 * 60
    /// Hours a run may take before the server stops it; nil is no limit.
    var limitHours: Double?

    static let ticksPerMinute: Int64 = 600_000_000
    static let ticksPerHour: Int64 = 36_000_000_000

    /// The days as the server names them, Sunday first (`DayOfWeek`).
    static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The intervals offered, in minutes: the web dashboard's list.
    static let intervalChoices = [15, 30, 45, 60, 120, 180, 240, 360, 480, 720, 1440]
    /// The time limits offered, in hours; nil first for none.
    static let limitChoices: [Double?] = [nil, 0.5, 1, 2, 3, 4, 6, 8, 12, 24]
    /// The times of day offered, every half hour.
    static let timeChoices = Array(stride(from: 0, to: 24 * 60, by: 30))

    init(kind: Kind) {
        self.kind = kind
    }

    init(trigger: AdminTaskTrigger) {
        kind = Kind(rawValue: trigger.Type) ?? .startup
        if let t = trigger.TimeOfDayTicks { minuteOfDay = Int(t / Self.ticksPerMinute) }
        if let i = trigger.IntervalTicks, i > 0 { intervalMinutes = Int(i / Self.ticksPerMinute) }
        if let day = trigger.DayOfWeek, let index = Self.dayNames.firstIndex(of: day) { weekday = index + 1 }
        if let m = trigger.MaxRuntimeTicks, m > 0 { limitHours = Double(m) / Double(Self.ticksPerHour) }
    }

    /// What goes to the server: only the fields this kind uses.
    var trigger: AdminTaskTrigger {
        var out = AdminTaskTrigger(Type: kind.rawValue)
        switch kind {
        case .daily:
            out.TimeOfDayTicks = Int64(minuteOfDay) * Self.ticksPerMinute
        case .weekly:
            out.TimeOfDayTicks = Int64(minuteOfDay) * Self.ticksPerMinute
            out.DayOfWeek = Self.dayNames[max(0, min(6, weekday - 1))]
        case .interval:
            out.IntervalTicks = Int64(max(1, intervalMinutes)) * Self.ticksPerMinute
        case .startup:
            break
        }
        if let limitHours, limitHours > 0 {
            out.MaxRuntimeTicks = Int64((limitHours * Double(Self.ticksPerHour)).rounded())
        }
        return out
    }

    /// "Every day at 3:00 AM · up to 4 hours".
    var summary: String {
        var text: String
        switch kind {
        case .daily: text = "Every day at \(Self.timeText(minuteOfDay))"
        case .weekly: text = "Every \(Self.dayNames[max(0, min(6, weekday - 1))]) at \(Self.timeText(minuteOfDay))"
        case .interval: text = "Every \(Self.intervalText(intervalMinutes))"
        case .startup: text = "When the server starts"
        }
        if let limitHours, limitHours > 0 { text += " · up to \(Self.hoursText(limitHours))" }
        return text
    }

    /// A time of day in the reader's own clock style.
    static func timeText(_ minuteOfDay: Int) -> String {
        var parts = DateComponents()
        parts.hour = minuteOfDay / 60
        parts.minute = minuteOfDay % 60
        let calendar = Calendar(identifier: .gregorian)
        let date = calendar.date(from: parts) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// "15 minutes", "1 hour", "24 hours".
    static func intervalText(_ minutes: Int) -> String {
        if minutes % 60 == 0 {
            let h = minutes / 60
            return h == 1 ? "hour" : "\(h) hours"
        }
        return "\(minutes) minutes"
    }

    static func hoursText(_ hours: Double) -> String {
        if hours < 1 { return "\(Int((hours * 60).rounded())) minutes" }
        let whole = hours.rounded() == hours
        let number = whole ? String(Int(hours)) : String(format: "%.1f", hours)
        return hours == 1 ? "1 hour" : "\(number) hours"
    }
}

// MARK: - Devices

/// `/Devices`: `{ Items, TotalRecordCount, StartIndex }`.
struct AdminDevicePage: Decodable, Sendable {
    var Items: [AdminDevice]?
    var TotalRecordCount: Int?
}

struct AdminDevice: Decodable, Sendable, Identifiable, Hashable {
    var Id: String
    var Name: String?
    var CustomName: String?
    var LastUserName: String?
    var LastUserId: String?
    var AppName: String?
    var AppVersion: String?
    var DateLastActivity: String?

    var id: String { Id }

    /// The name shown: the administrator's own for it, else the device's.
    var displayName: String {
        if let custom = CustomName, !custom.trimmingCharacters(in: .whitespaces).isEmpty { return custom }
        return Name ?? Id
    }

    var hasCustomName: Bool { !(CustomName ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    var lastSeen: Date? { Format.parseDate(DateLastActivity) }

    /// "Aquarium 1.7".
    var clientLine: String {
        [AppName, AppVersion].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Newest first, then by name.
    nonisolated static func ordered(_ devices: [AdminDevice]) -> [AdminDevice] {
        devices.sorted { a, b in
            let da = Format.parseDate(a.DateLastActivity) ?? .distantPast
            let db = Format.parseDate(b.DateLastActivity) ?? .distantPast
            if da != db { return da > db }
            return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
        }
    }

    /// The devices whose name, user or client contain `query`; all of them
    /// when it's empty.
    nonisolated static func matching(_ devices: [AdminDevice], _ query: String) -> [AdminDevice] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return devices }
        return devices.filter { d in
            [d.displayName, d.Name, d.LastUserName, d.AppName].compactMap { $0 }
                .contains { $0.range(of: q, options: .caseInsensitive) != nil }
        }
    }
}

/// The body of `POST /Devices/Options?id=`: nil takes the custom name away.
struct AdminDeviceOptions: Encodable, Sendable, Equatable {
    var CustomName: String?

    /// Always written, null included: leaving the key out would not clear it.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(CustomName, forKey: .CustomName)
    }

    private enum CodingKeys: String, CodingKey { case CustomName }

    /// A typed name, trimmed; blank means "go back to the device's own".
    init(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        CustomName = trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Restart and shut down

/// What this app has asked of the server's power, and where that stands.
/// Held by `JellyfinClient.serverPower` so the whole app can read it: a
/// restart is waited out instead of reading as the server being lost, and a
/// shut-down server is said to be off rather than unreachable.
enum ServerPower: Equatable, Sendable {
    /// Restart sent; waiting for the server to go away and come back.
    case restarting(server: String, name: String, since: Date)
    /// The server came back after a restart.
    case restarted(server: String, name: String)
    /// The server didn't come back in time; the app's ordinary offline rules
    /// apply again.
    case restartTimedOut(server: String, name: String)
    /// Shut down from here.
    case shutDown(server: String, name: String, since: Date)

    var server: String {
        switch self {
        case .restarting(let s, _, _), .restarted(let s, _), .restartTimedOut(let s, _), .shutDown(let s, _, _): s
        }
    }

    var name: String {
        switch self {
        case .restarting(_, let n, _), .restarted(_, let n), .restartTimedOut(_, let n), .shutDown(_, let n, _): n
        }
    }

    var isRestarting: Bool {
        if case .restarting = self { return true }
        return false
    }

    var isShutDown: Bool {
        if case .shutDown = self { return true }
        return false
    }

    /// What the app says about it, in a sentence.
    var sentence: String {
        switch self {
        case .restarting: "\(name) is restarting. Aquarium is waiting for it to come back."
        case .restarted: "\(name) has restarted and is back."
        case .restartTimedOut: "\(name) hasn't come back after restarting. Check the computer it runs on."
        case .shutDown: "You shut down \(name) from the Server Dashboard. It's off until it is started again on the computer it runs on."
        }
    }
}
