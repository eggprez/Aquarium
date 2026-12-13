//  The server dashboard on an Apple TV.
//
//  Drawn the way the rest of the television's Settings is (`TVSettingsView`):
//  the rows on the right, and on the left a panel describing whichever one
//  the selector rests on. That suits the dashboard well: a session's or an
//  activity entry's details are the panel, one at a time, with the list
//  itself kept to a line per row.
//
//  An Apple TV gets the read-only pages and phase 2's everyday actions, not
//  users, libraries, plugins or configuration (`AdminPage`).

#if os(tvOS)
import SwiftUI

/// The dashboard's rows on Settings › Account (in basic mode, in its Advanced menu); nothing for anyone else.
struct AdminTVSection: View {
    @Environment(JellyfinClient.self) private var client

    var body: some View {
        if client.isAdministrator {
            ForEach(Array(AdminPage.groups.enumerated()), id: \.offset) { index, pages in
                SettingGroup(index == 0 ? AdminCopy.sectionTitle : "", symbol: "server.rack") {
                    ForEach(pages) { page in
                        SettingLink(SettingNote(name: page.title, text: "\(page.note) \(AdminCopy.sectionFooter)"),
                                    route: .settings(.admin(page))) { EmptyView() }
                            .accessibilityIdentifier(TestID.Admin.pageLink(page.rawValue))
                    }
                }
            }
        }
    }
}

/// The page a dashboard route opens; only for an administrator (see
/// `AdminRouteView` for why).
struct AdminTVRouteView: View {
    let route: SettingsRoute
    @Environment(JellyfinClient.self) private var client

    var body: some View {
        if !client.isAdministrator {
            AdminTVPage(title: AdminCopy.sectionTitle, symbol: "lock.fill", note: AdminCopy.notAllowed,
                        root: TestID.Admin.notAllowed, state: AdminState<Void>.notAllowed) { _ in EmptyView() }
        } else {
            switch route {
            case .admin(.overview): AdminTVOverview()
            case .admin(.sessions): AdminTVSessions()
            case .admin(.activity): AdminTVActivity()
            case .admin(.logs): AdminTVLogs()
            case .adminLog(let name): AdminTVLogReader(name: name)
            case .admin(.tasks): AdminTVTasks()
            case .admin(.devices): AdminTVDevices()
            default: EmptyView()
            }
        }
    }
}

// MARK: - The frame

/// A dashboard page: the settings columns, with loading, failure and refusal
/// drawn as rows so there is always something the selector can rest on.
struct AdminTVPage<Value, Rows: View>: View {
    let title: String
    let symbol: String
    let note: String
    let root: String
    let state: AdminState<Value>
    var retry: (() -> Void)?
    @ViewBuilder let rows: (Value) -> Rows

    var body: some View {
        SettingsColumns(title: title, intro: SettingDescription(title: title, symbol: symbol,
                                                                 notes: [SettingNote(text: note)])) {
            switch state {
            case .loading:
                SettingGroup(nil, symbol: symbol) {
                    SettingInfo("Loading…", value: "", notes: [SettingNote(text: note)], isFirst: true)
                }
            case .loaded(let value):
                rows(value)
            case .failed(let message):
                SettingGroup(nil, symbol: "exclamationmark.triangle") {
                    SettingInfo("Couldn't load", value: "", notes: [SettingNote(text: message)], isFirst: true)
                        .testAnchor(TestID.Admin.failed)
                    if let retry {
                        SettingButton("Try Again", notes: [SettingNote(text: message)], action: retry)
                            .accessibilityIdentifier(TestID.Admin.retry)
                    }
                }
            case .notAllowed:
                SettingGroup(nil, symbol: "lock.fill") {
                    SettingInfo(AdminCopy.notAllowedTitle, value: "", notes: [SettingNote(text: AdminCopy.notAllowed)], isFirst: true)
                        .accessibilityIdentifier(TestID.Admin.notAllowed)
                }
            }
        }
        .testAnchor(root)
    }
}

extension AdminPage {
    var root: String { TestID.Admin.pageRoot(rawValue) }
}

// MARK: - Overview

private struct AdminTVOverview: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<(AdminSystemInfo, AdminStorage?)> = .loading
    @State private var attempt = 0

    var body: some View {
        let page = AdminPage.overview
        AdminTVPage(title: page.title, symbol: page.symbol, note: page.note, root: page.root, state: state,
                    retry: { state = .loading; attempt += 1 }) { loaded in
            let (info, storage) = loaded
            if let power = client.currentServerPower {
                SettingGroup(nil, symbol: "power") {
                    SettingButton(power.isRestarting ? "Restarting…" : "Server", value: power.isRestarting ? "" : "OK",
                                  notes: [SettingNote(text: power.sentence)], isFirst: true) { client.clearServerPower() }
                        .accessibilityIdentifier(TestID.Admin.powerBanner)
                }
            }
            SettingGroup(nil, symbol: page.symbol) {
                SettingInfo("Name", value: info.ServerName ?? "", notes: [SettingNote(text: "The server's name, as its dashboard sets it.")], isFirst: true)
                    .accessibilityIdentifier(TestID.Admin.overviewServerName)
                SettingInfo("Version", value: info.Version ?? "", notes: [SettingNote(text: info.ProductName ?? "Jellyfin Server")])
                    .accessibilityIdentifier(TestID.Admin.overviewVersion)
                SettingInfo("Operating system", value: info.operatingSystem ?? "Not reported",
                            notes: [SettingNote(text: [info.operatingSystem, info.SystemArchitecture].compactMap { $0 }.joined(separator: ", "))])
                    .accessibilityIdentifier(TestID.Admin.overviewOS)
                let attention = info.attention
                SettingInfo("Status", value: attention.isEmpty ? "Up to date" : attention.joined(separator: " · "),
                            tone: attention.isEmpty ? Theme.ok : Theme.warn,
                            notes: [SettingNote(text: attention.isEmpty
                                                ? "No restart is waiting and no update is available."
                                                : "The server needs attention: \(attention.joined(separator: ", ").lowercased()).")])
                    .accessibilityIdentifier(TestID.Admin.overviewStatus)
            }
            if let storage {
                SettingGroup("Storage", symbol: "internaldrive") {
                    ForEach(Array(storage.disks.enumerated()), id: \.offset) { _, disk in
                        SettingInfo(disk.names.joined(separator: ", "),
                                    value: disk.storage.FreeSpace.map { "\(Format.bytes($0)) free" } ?? "",
                                    tone: (disk.storage.fractionUsed ?? 0) > 0.9 ? Theme.danger : nil,
                                    notes: [SettingNote(text: Self.diskNote(disk.storage))])
                    }
                }
                .testAnchor(TestID.Admin.overviewStorage)
            }
            AdminTVServerActions(info: info)
            SettingGroup("Folders", symbol: "folder") {
                ForEach(info.paths, id: \.name) { entry in
                    SettingInfo(entry.name, value: entry.path, notes: [SettingNote(text: entry.path)])
                        .accessibilityIdentifier(TestID.Admin.overviewPath(TestID.key(entry.name)))
                }
            }
        }
        .onChange(of: client.currentServerPower) { _, power in
            if case .restarted = power { state = .loading; attempt += 1 }
        }
        .task(id: attempt) {
            let next = await AdminState.load(keeping: state) {
                let info = try await client.adminSystemInfo()
                let storage: AdminStorage?
                do {
                    storage = try await client.adminStorage()
                } catch AdminError.notAdministrator {
                    throw AdminError.notAdministrator
                } catch {
                    storage = nil
                }
                return (info, storage)
            }
            if let next { state = next }
        }
    }

    static func diskNote(_ disk: AdminFolderStorage) -> String {
        var parts: [String] = []
        if let used = disk.UsedSpace, let free = disk.FreeSpace {
            parts.append("\(Format.bytes(used)) used, \(Format.bytes(free)) free.")
        }
        if let path = disk.Path { parts.append(path) }
        return parts.joined(separator: " ")
    }
}

// MARK: - Active sessions

private struct AdminTVSessions: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminSession]> = .loading
    @State private var attempt = 0

    var body: some View {
        let page = AdminPage.sessions
        AdminTVPage(title: page.title, symbol: page.symbol, note: "\(page.note) \(AdminCopy.sessionsFooter)",
                    root: page.root, state: state, retry: { state = .loading; attempt += 1 }) { sessions in
            SettingGroup(nil, symbol: page.symbol) {
                if sessions.isEmpty {
                    SettingInfo("Nobody", value: "", notes: [SettingNote(text: AdminCopy.sessionsEmpty)], isFirst: true)
                        .accessibilityIdentifier(TestID.Admin.sessionsEmpty)
                }
                ForEach(Array(sessions.enumerated()), id: \.element.Id) { index, session in
                    if session.canMessage || session.canControlPlayback {
                        // One that takes commands: pressed, it offers them.
                        SettingButton(session.who, value: Self.value(session),
                                      notes: Self.notes(session) + [SettingNote(text: AdminCopy.tvSessionPress)],
                                      isFirst: index == 0) { acting = session }
                            .accessibilityIdentifier(TestID.Admin.session(session.Id))
                    } else {
                        SettingInfo(session.who, value: Self.value(session),
                                    tone: session.method.map { $0 == .transcode ? Theme.warn : Theme.ok },
                                    notes: Self.notes(session), isFirst: index == 0)
                            .accessibilityIdentifier(TestID.Admin.session(session.Id))
                    }
                }
            }
        }
        .task(id: attempt) {
            while !Task.isCancelled {
                if let next = await AdminState.load(keeping: state, { try await client.adminSessions() }) { state = next }
                if state.isNotAllowed { return }
                try? await Task.sleep(for: AdminTVRefresh.every)
            }
        }
        .confirmationDialog(acting?.who ?? "", isPresented: Binding(get: { acting != nil }, set: { if !$0 { acting = nil } }),
                            titleVisibility: .visible, presenting: acting) { session in
            if session.canMessage {
                Button("Send a Message…") { message = ""; composing = session }
                    .accessibilityIdentifier(TestID.Admin.sessionMessage(session.Id))
            }
            if session.canControlPlayback {
                let command = session.pauseCommand
                Button(command == .pause ? "Pause" : "Resume") { send(command, to: session) }
                    .accessibilityIdentifier(TestID.Admin.sessionPause(session.Id))
                Button("Stop Playback…", role: .destructive) { stopping = session }
                    .accessibilityIdentifier(TestID.Admin.sessionStop(session.Id))
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(composing.map { "Message \($0.who)" } ?? "", isPresented: Binding(get: { composing != nil }, set: { if !$0 { composing = nil } }),
               presenting: composing) { session in
            TextField("Message", text: $message)
                .accessibilityIdentifier(TestID.Admin.messageField)
            Button("Send") { sendMessage(to: session) }
                .accessibilityIdentifier(TestID.Admin.messageSend)
            Button("Cancel", role: .cancel) {}
        }
        .alert(stopping.map(AdminCopy.stopQuestion) ?? "", isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
               presenting: stopping) { session in
            Button("Stop Playback", role: .destructive) { send(.stop, to: session) }
                .accessibilityIdentifier(TestID.Admin.sessionStopConfirm)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(AdminCopy.stopNote)
        }
    }

    @State private var acting: AdminSession?
    @State private var composing: AdminSession?
    @State private var stopping: AdminSession?
    @State private var message = ""
    @Environment(AppModel.self) private var app

    private func send(_ command: AdminPlayCommand, to session: AdminSession) {
        Task {
            do {
                try await client.adminPlayback(command, session: session.Id)
                if let next = await AdminState.load(keeping: state, { try await client.adminSessions() }) { state = next }
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    private func sendMessage(to session: AdminSession) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            do {
                try await client.adminSendMessage(to: session.Id, header: AdminCopy.messageHeader(client), text: text)
                app.toast("Message sent to \(session.who)", tone: .ok)
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    static func value(_ session: AdminSession) -> String {
        if let playing = session.NowPlayingItem?.Name { return playing }
        return "Idle"
    }

    /// Everything about one session, for the panel.
    static func notes(_ session: AdminSession) -> [SettingNote] {
        var lines: [String] = [session.deviceLine]
        if let playing = session.nowPlayingLine {
            lines.append((session.PlayState?.IsPaused == true ? "Paused: " : "Playing: ") + playing)
        }
        if let position = session.positionLine { lines.append(position) }
        if let method = session.method {
            var line = method.title
            if let t = session.TranscodingInfo, method != .directPlay, !t.summary.isEmpty { line += ": \(t.summary)" }
            lines.append(line)
            if let reasons = session.TranscodingInfo?.reasons, !reasons.isEmpty {
                lines.append("Why: " + reasons.joined(separator: "; "))
            }
        } else if let seen = Format.parseDate(session.LastActivityDate) {
            lines.append("Last seen \(seen.formatted(.relative(presentation: .named))).")
        }
        return lines.filter { !$0.isEmpty }.map { SettingNote(text: $0) }
    }
}

private enum AdminTVRefresh {
    static let every: Duration = .seconds(5)
}

// MARK: - Activity

private struct AdminTVActivity: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminActivityEntry]> = .loading
    @State private var total = 0
    @State private var loadingMore = false
    @State private var attempt = 0

    var body: some View {
        let page = AdminPage.activity
        AdminTVPage(title: page.title, symbol: page.symbol, note: page.note, root: page.root, state: state,
                    retry: { state = .loading; attempt += 1 }) { entries in
            SettingGroup(nil, symbol: page.symbol) {
                if entries.isEmpty {
                    SettingInfo("Nothing yet", value: "", notes: [SettingNote(text: AdminCopy.activityEmpty)], isFirst: true)
                        .accessibilityIdentifier(TestID.Admin.activityEmpty)
                }
                ForEach(Array(entries.enumerated()), id: \.element.Id) { index, entry in
                    let severity = entry.severity
                    SettingInfo(entry.Name ?? "", value: entry.date?.formatted(date: .abbreviated, time: .shortened) ?? "",
                                tone: severity.tone == .bad ? Theme.danger : severity.tone == .warn ? Theme.warn : nil,
                                notes: Self.notes(entry), isFirst: index == 0)
                        .accessibilityIdentifier(TestID.Admin.activityEntry(entry.Id))
                }
                if entries.count < total {
                    SettingButton(loadingMore ? "Loading…" : "Load More", value: "\(entries.count) of \(total.formatted())",
                                  notes: [SettingNote(text: "Older entries, \(AdminTVActivity.pageSize) at a time.")]) {
                        Task { await loadMore() }
                    }
                    .disabled(loadingMore)
                    .accessibilityIdentifier(TestID.Admin.activityMore)
                }
            }
        }
        .task(id: attempt) {
            var count = total
            let next = await AdminState.load(keeping: state) {
                let page = try await client.adminActivity(start: 0, limit: Self.pageSize)
                count = page.TotalRecordCount ?? 0
                return page.Items ?? []
            }
            if let next { total = count; state = next }
        }
    }

    static let pageSize = 50

    static func notes(_ entry: AdminActivityEntry) -> [SettingNote] {
        var out: [SettingNote] = []
        if let overview = entry.Overview ?? entry.ShortOverview, !overview.isEmpty { out.append(SettingNote(text: overview)) }
        out.append(SettingNote(text: "\(entry.severity.title) · \(entry.date?.formatted(date: .abbreviated, time: .standard) ?? "")"))
        return out
    }

    private func loadMore() async {
        guard !loadingMore, let current = state.value, current.count < total else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await client.adminActivity(start: current.count, limit: Self.pageSize)
            let known = Set(current.map(\.Id))
            state = .loaded(current + (page.Items ?? []).filter { !known.contains($0.Id) })
            total = page.TotalRecordCount ?? total
        } catch AdminError.notAdministrator {
            state = .notAllowed
        } catch {}
    }
}

// MARK: - Logs

private struct AdminTVLogs: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminLogFile]> = .loading
    @State private var attempt = 0

    var body: some View {
        let page = AdminPage.logs
        AdminTVPage(title: page.title, symbol: page.symbol, note: page.note, root: page.root, state: state,
                    retry: { state = .loading; attempt += 1 }) { files in
            SettingGroup(nil, symbol: page.symbol) {
                if files.isEmpty {
                    SettingInfo("No files", value: "", notes: [SettingNote(text: AdminCopy.logsEmpty)], isFirst: true)
                        .accessibilityIdentifier(TestID.Admin.logsEmpty)
                }
                ForEach(Array(files.enumerated()), id: \.element.Name) { index, file in
                    SettingLink(SettingNote(name: file.Name, text: [file.sizeText, file.modified?.formatted(date: .abbreviated, time: .standard)]
                                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")),
                                value: file.sizeText, isFirst: index == 0,
                                route: .settings(.adminLog(file.Name))) { EmptyView() }
                        .accessibilityIdentifier(TestID.Admin.logFile(file.Name))
                }
            }
        }
        .task(id: attempt) {
            if let next = await AdminState.load(keeping: state, { try await client.adminLogFiles() }) { state = next }
        }
    }
}

/// One log file on a television: the lines in focusable blocks, so a swipe
/// moves through the file a screenful at a time, laid out lazily.
private struct AdminTVLogReader: View {
    let name: String
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<AdminLogText> = .loading
    @State private var attempt = 0
    /// The block the selector is on. Set to the last one when the file
    /// arrives: the "Loading…" row it was on goes, and focus left to itself
    /// fell back to the tab strip, where Menu leaves the app.
    @FocusState private var focusedBlock: Int?

    /// Lines per focusable block.
    static let block = 18

    var body: some View {
        Group {
            if let text = state.value {
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        Text(name)
                            .font(.sectionHeading)
                            .foregroundStyle(Theme.text)
                            .padding(.bottom, 12)
                        if text.isTruncated {
                            Text(AdminCopy.logTruncated(text.lines.count))
                                .font(.caption).foregroundStyle(Theme.warn)
                                .testAnchor(TestID.Admin.logTruncated)
                        }
                        ForEach(Array(stride(from: 0, to: text.lines.count, by: Self.block)), id: \.self) { start in
                            Button {} label: {
                                Text(text.lines[start..<min(start + Self.block, text.lines.count)].joined(separator: "\n"))
                                    .font(.system(size: 20, design: .monospaced))
                                    .foregroundStyle(Theme.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(16)
                            }
                            .buttonStyle(AdminTVBlockStyle())
                            .focused($focusedBlock, equals: start)
                            .id(start)
                            .accessibilityIdentifier(TestID.Admin.logLine(start))
                        }
                    }
                    .padding(.horizontal, 60)
                    .padding(.vertical, 40)
                }
                .defaultScrollAnchor(.bottom)
                .testAnchor(TestID.Admin.logReader)
                .task {
                    // The newest lines, with the selector on them. Asked a
                    // few times: the lazy rows aren't there for the first ask,
                    // and a focus request for a row that isn't is dropped.
                    let last = Self.lastBlock(of: text)
                    for _ in 0..<10 where focusedBlock != last {
                        proxy.scrollTo(last, anchor: .bottom)
                        try? await Task.sleep(for: .milliseconds(150))
                        focusedBlock = last
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                }
                }
            } else {
                AdminTVPage(title: name, symbol: "doc.text", note: AdminPage.logs.note, root: TestID.Admin.logReader,
                            state: state, retry: { state = .loading; attempt += 1 }) { _ in EmptyView() }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .task(id: attempt) {
            let fileName = name
            let next = await AdminState<AdminLogText>.load {
                let data = try await client.adminLog(named: fileName)
                return await Task.detached(priority: .userInitiated) { AdminLogText(data: data) }.value
            }
            if let next { state = next }
        }
    }
}

extension AdminTVLogReader {
    /// Where the last block of `text` starts.
    static func lastBlock(of text: AdminLogText) -> Int {
        max(0, (text.lines.count - 1) / block * block)
    }
}

/// A block of log lines: a faint panel that lightens when the selector is on
/// it, so it's clear where in the file you are.
private struct AdminTVBlockStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusReader { isFocused in
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(isFocused ? 0.14 : 0.03))
                )
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}
// MARK: - Overview actions

/// Scan, restart and shut down, as a group of the Overview.
private struct AdminTVServerActions: View {
    let info: AdminSystemInfo
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var scan: AdminTask?
    @State private var scanAsked = false
    @State private var confirming: Power?

    enum Power: Identifiable { case restart, shutdown; var id: Self { self } }

    private var name: String { info.ServerName?.isEmpty == false ? info.ServerName! : "the server" }
    private var scanRunning: Bool { scan.map { $0.state != .idle } ?? false }

    var body: some View {
        SettingGroup("Actions", symbol: "bolt") {
            SettingButton(scanRunning ? "Scanning Libraries…" : "Scan All Libraries", value: scan?.statusLine,
                          notes: [SettingNote(text: AdminCopy.actionsFooter)]) {
                guard !scanRunning else { return }
                Task {
                    do {
                        try await client.adminScanLibraries()
                        scanAsked = true
                        if let task = try? await client.adminLibraryScanTask() { scan = task }
                    } catch {
                        app.toast(AdminCopy.failure(error), tone: .error)
                    }
                }
            }
            .accessibilityIdentifier(TestID.Admin.overviewScan)
            SettingButton("Restart Server…", notes: [SettingNote(text: AdminCopy.restartNote)]) {
                if !client.isWaitingOutRestart { confirming = .restart }
            }
            .accessibilityIdentifier(TestID.Admin.overviewRestart)
            SettingButton("Shut Down Server…", role: .destructive, notes: [SettingNote(text: AdminCopy.shutdownNote)]) {
                if !client.isWaitingOutRestart { confirming = .shutdown }
            }
            .accessibilityIdentifier(TestID.Admin.overviewShutdown)
        }
        .alert(confirming == .shutdown ? AdminCopy.shutdownQuestion(name) : AdminCopy.restartQuestion(name),
               isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
               presenting: confirming) { power in
            switch power {
            case .restart:
                Button("Restart \(name)", role: .destructive) { act(restart: true) }
                    .accessibilityIdentifier(TestID.Admin.restartConfirm)
            case .shutdown:
                Button("Shut Down \(name)", role: .destructive) { act(restart: false) }
                    .accessibilityIdentifier(TestID.Admin.shutdownConfirm)
            }
            Button("Cancel", role: .cancel) {}
        } message: { power in
            Text(power == .restart ? AdminCopy.restartNote : AdminCopy.shutdownNote)
        }
        .task {
            while !Task.isCancelled {
                if let task = try? await client.adminLibraryScanTask() { scan = task }
                try? await Task.sleep(for: scanRunning || scanAsked ? .seconds(1) : .seconds(10))
                if scan?.state == .idle { scanAsked = false }
            }
        }
    }

    private func act(restart: Bool) {
        Task {
            do {
                if restart { try await client.adminRestart(name: name) } else { try await client.adminShutdown(name: name) }
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }
}

// MARK: - Scheduled tasks

/// The tasks by category; pressing one runs it, or stops it while it runs.
/// Triggers are edited on an iPhone, an iPad or a Mac.
private struct AdminTVTasks: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<[AdminTask]> = .loading
    @State private var attempt = 0

    var body: some View {
        let page = AdminPage.tasks
        AdminTVPage(title: page.title, symbol: page.symbol, note: "\(page.note) \(AdminCopy.tvTasksNote)", root: page.root,
                    state: state, retry: { state = .loading; attempt += 1 }) { tasks in
            if tasks.isEmpty {
                SettingGroup(nil, symbol: page.symbol) {
                    SettingInfo("No tasks", value: "", notes: [SettingNote(text: AdminCopy.tasksEmpty)], isFirst: true)
                        .accessibilityIdentifier(TestID.Admin.tasksEmpty)
                }
            }
            ForEach(Array(AdminTask.grouped(tasks).enumerated()), id: \.element.category) { groupIndex, group in
                SettingGroup(group.category, symbol: page.symbol) {
                    ForEach(Array(group.tasks.enumerated()), id: \.element.Id) { index, task in
                        SettingButton(task.name, value: task.statusLine, notes: Self.notes(task),
                                      isFirst: groupIndex == 0 && index == 0) { toggle(task) }
                            .accessibilityIdentifier(TestID.Admin.task(task.Key ?? task.Id))
                    }
                }
            }
        }
        .task(id: attempt) {
            while !Task.isCancelled {
                await load()
                if state.isNotAllowed { return }
                let running = state.value?.contains { $0.state != .idle } ?? false
                try? await Task.sleep(for: running ? .seconds(1) : .seconds(5))
            }
        }
    }

    static func notes(_ task: AdminTask) -> [SettingNote] {
        var out: [SettingNote] = []
        if let about = task.Description, !about.isEmpty { out.append(SettingNote(text: about)) }
        out.append(SettingNote(text: "Schedule: \(task.scheduleLine)."))
        if let error = task.LastExecutionResult?.ErrorMessage, !error.isEmpty { out.append(SettingNote(text: error)) }
        out.append(SettingNote(text: task.state == .idle ? "Press to run it now." : "Press to stop it."))
        return out
    }

    private func toggle(_ task: AdminTask) {
        Task {
            do {
                if task.state == .idle { try await client.adminRunTask(task.Id) } else { try await client.adminStopTask(task.Id) }
                await load()
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminTasks() }) { state = next }
    }
}

// MARK: - Devices

/// The most recently seen devices, to read; renaming and deleting are on an
/// iPhone, an iPad or a Mac.
private struct AdminTVDevices: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminDevice]> = .loading
    @State private var attempt = 0

    /// Rows on a television, where every one is a press to get past.
    static let limit = 200

    var body: some View {
        let page = AdminPage.devices
        AdminTVPage(title: page.title, symbol: page.symbol, note: page.note, root: page.root, state: state,
                    retry: { state = .loading; attempt += 1 }) { devices in
            SettingGroup(devices.count > Self.limit ? "The \(Self.limit) most recent of \(devices.count.formatted())" : nil,
                         symbol: page.symbol) {
                if devices.isEmpty {
                    SettingInfo("None", value: "", notes: [SettingNote(text: AdminCopy.devicesEmpty)], isFirst: true)
                        .accessibilityIdentifier(TestID.Admin.devicesEmpty)
                }
                ForEach(Array(devices.prefix(Self.limit).enumerated()), id: \.element.Id) { index, device in
                    SettingInfo(device.displayName, value: device.lastSeen?.formatted(.relative(presentation: .named)) ?? "",
                                tone: device.Id == client.ownDeviceId ? Theme.ok : nil,
                                notes: Self.notes(device, isThis: device.Id == client.ownDeviceId), isFirst: index == 0)
                        .accessibilityIdentifier(TestID.Admin.device(device.Id))
                }
            }
        }
        .task(id: attempt) {
            if let next = await AdminState.load(keeping: state, { try await client.adminDevices() }) { state = next }
        }
    }

    static func notes(_ device: AdminDevice, isThis: Bool) -> [SettingNote] {
        var lines: [String] = []
        if isThis { lines.append("This Apple TV.") }
        if device.hasCustomName, let name = device.Name { lines.append("Reports itself as \(name).") }
        if let user = device.LastUserName { lines.append("Last used by \(user).") }
        if !device.clientLine.isEmpty { lines.append(device.clientLine) }
        if let seen = device.lastSeen { lines.append("Last seen \(seen.formatted(date: .abbreviated, time: .shortened)).") }
        lines.append(AdminCopy.tvDevicesNote)
        return lines.map { SettingNote(text: $0) }
    }
}
#endif
