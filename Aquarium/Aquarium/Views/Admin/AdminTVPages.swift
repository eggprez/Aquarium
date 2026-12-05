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

/// The dashboard's rows on the Account page; nothing for anyone else.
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
            default: EmptyView()
            }
        }
    }
}

// MARK: - The frame

/// A dashboard page: the settings columns, with loading, failure and refusal
/// drawn as rows so there is always something the selector can rest on.
private struct AdminTVPage<Value, Rows: View>: View {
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

private extension AdminPage {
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
            SettingGroup("Folders", symbol: "folder") {
                ForEach(info.paths, id: \.name) { entry in
                    SettingInfo(entry.name, value: entry.path, notes: [SettingNote(text: entry.path)])
                        .accessibilityIdentifier(TestID.Admin.overviewPath(TestID.key(entry.name)))
                }
            }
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
                    SettingInfo(session.who, value: Self.value(session),
                                tone: session.method.map { $0 == .transcode ? Theme.warn : Theme.ok },
                                notes: Self.notes(session), isFirst: index == 0)
                        .accessibilityIdentifier(TestID.Admin.session(session.Id))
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
                            .font(.title3.weight(.semibold))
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
#endif
