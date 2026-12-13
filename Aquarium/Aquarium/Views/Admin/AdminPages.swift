//  The server dashboard on an iPhone, an iPad and a Mac.
//
//  Its rows sit on Settings → Account (`AdminSection`), for an administrator
//  only. Each page is pushed by value (`SettingsRoute.admin`): onto the
//  Settings stack on a phone and an iPad, and into a window of its own on a
//  Mac, whose Settings window has no stack (`AdminMacSection`).
//
//  Phase 1 is read-only: Overview, Active Sessions, Activity, Logs. Later
//  phases add a case to `AdminPage` and a page here.

#if !os(tvOS)
import SwiftUI
import UniformTypeIdentifiers

/// The page a dashboard route opens.
///
/// Only for an administrator, whatever the route says: `/System/Info` and
/// `/Sessions` answer anyone (the second with their own sessions alone), so
/// a page restored into a Mac window, or still on the stack when the flag
/// dropped, must not go on asking as if it were the dashboard.
struct AdminRouteView: View {
    let route: SettingsRoute
    @Environment(JellyfinClient.self) private var client

    var body: some View {
        if client.isAdministrator {
            page
        } else {
            EmptyState(symbol: "lock.fill", title: AdminCopy.notAllowedTitle, message: AdminCopy.notAllowed)
                .testAnchor(TestID.Admin.notAllowed)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .screenTitle(AdminCopy.sectionTitle)
        }
    }

    @ViewBuilder
    private var page: some View {
        switch route {
        case .admin(.overview): AdminOverviewPage()
        case .admin(.sessions): AdminSessionsPage()
        case .admin(.activity): AdminActivityLogPage()
        case .admin(.logs): AdminLogsPage()
        case .adminLog(let name): AdminLogReader(name: name)
        case .admin(.tasks): AdminTasksPage()
        case .adminTask(let id): AdminTaskPage(taskId: id)
        case .admin(.devices): AdminDevicesPage()
        case .admin(.users): AdminUsersPage()
        case .adminUser(let id): AdminUserPage(userId: id)
        case .adminUserPart(let id, let part): AdminUserPartPage(userId: id, part: part)
        case .admin(.libraries): AdminLibrariesPage()
        case .adminLibrary(let name): AdminLibraryDetailPage(name: name)
        case .adminLibraryOptions(let name): AdminLibraryOptionsPage(name: name)
        case .admin(.plugins): AdminPluginsPage()
        case .adminPlugin(let id): AdminPluginPage(pluginId: id)
        case .adminCatalog: AdminCatalogPage()
        case .adminPackage(let guid): AdminPackagePage(guid: guid)
        case .adminRepositories: AdminRepositoriesPage()
        case .admin(.apiKeys): AdminApiKeysPage()
        case .admin(.backups): AdminBackupsPage()
        case .admin(.general): AdminGeneralConfigPage()
        case .admin(.playback): AdminPlaybackConfigPage()
        case .admin(.networking): AdminNetworkConfigPage()
        case .admin(.branding): AdminBrandingConfigPage()
        case .admin(.liveTV): AdminLiveTVConfigPage()
        default: EmptyView()
        }
    }
}

extension SettingsRoute {
    /// Whether this route is a dashboard page.
    var isAdmin: Bool {
        switch self {
        case .admin, .adminLog, .adminTask, .adminUser, .adminUserPart,
             .adminLibrary, .adminLibraryOptions, .adminPlugin, .adminCatalog, .adminPackage, .adminRepositories: true
        default: false
        }
    }
}

// MARK: - The rows on the Account page

#if os(iOS)
/// The dashboard's rows on Settings › Account (in basic mode, in Account's
/// Advanced menu); nothing for anyone else.
struct AdminSection: View {
    @Environment(JellyfinClient.self) private var client

    var body: some View {
        if client.isAdministrator {
            ForEach(Array(AdminPage.groups.enumerated()), id: \.offset) { index, pages in
                Section {
                    ForEach(pages) { page in
                        NavigationLink(value: Route.settings(.admin(page))) {
                            AdminRowLabel(page: page)
                        }
                        .accessibilityIdentifier(TestID.Admin.pageLink(page.rawValue))
                    }
                } header: {
                    if index == 0 { Text(AdminCopy.sectionTitle) }
                } footer: {
                    if index == AdminPage.groups.count - 1 { Text(AdminCopy.sectionFooter) }
                }
            }
        }
    }
}
#endif

#if os(macOS)
/// The Mac's Account tab: the same rows, each opening its page in a window.
struct AdminMacSection: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if client.isAdministrator {
            ForEach(Array(AdminPage.groups.enumerated()), id: \.offset) { index, pages in
                Section {
                    ForEach(pages) { page in
                        Button {
                            openWindow(id: RouteWindow.id, value: Route.settings(.admin(page)))
                        } label: {
                            HStack {
                                AdminRowLabel(page: page)
                                Spacer()
                                Image(systemName: "macwindow").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(TestID.Admin.pageLink(page.rawValue))
                        .help(page.note)
                    }
                } header: {
                    if index == 0 { Text(AdminCopy.sectionTitle) }
                } footer: {
                    if index == AdminPage.groups.count - 1 { Text(AdminCopy.sectionFooter) }
                }
            }
        }
    }
}
#endif

/// A dashboard row: the page's tile and its name.
struct AdminRowLabel: View {
    let page: AdminPage

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: page.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(page.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            Text(page.title)
                .foregroundStyle(Theme.text)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shared pieces

extension View {
    /// What a dashboard page wears: its title, and the settings pages' colours.
    func adminPage(_ title: String, root: String) -> some View {
        self
            .screenTitle(title)
            .paletteBar()
            .palettePage()
            #if os(iOS)
            .clearsBottomChrome()
            #else
            .frame(minWidth: 560, minHeight: 420)
            #endif
            .testAnchor(root)
    }
}

/// A page's content once loaded, or what stands in for it.
struct AdminStateView<Value, Content: View>: View {
    let state: AdminState<Value>
    var retry: (() -> Void)?
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let value):
            content(value)
        case .failed(let message):
            VStack(spacing: 14) {
                EmptyState(symbol: "exclamationmark.triangle", title: "Couldn't Load", message: message)
                    .testAnchor(TestID.Admin.failed)
                if let retry {
                    Button("Try Again", action: retry)
                        .accessibilityIdentifier(TestID.Admin.retry)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notAllowed:
            EmptyState(symbol: "lock.fill", title: AdminCopy.notAllowedTitle, message: AdminCopy.notAllowed)
                .testAnchor(TestID.Admin.notAllowed)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A fact whose value can be selected and copied.
struct AdminFact: View {
    let title: String
    let value: String
    var id: String?

    var body: some View {
        LabeledContent(title) {
            Text(value)
                .foregroundStyle(Theme.textDim)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .accessibilityIdentifier(id ?? "")
        }
    }
}

enum AdminDates {
    static func relative(_ date: Date?) -> String {
        guard let date else { return "" }
        if abs(date.timeIntervalSinceNow) < 45 { return "Just now" }
        return date.formatted(.relative(presentation: .named))
    }

    static func full(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .standard) ?? ""
    }
}

// MARK: - Overview

struct AdminOverviewPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<(AdminSystemInfo, AdminStorage?)> = .loading
    @State private var attempt = 0

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { loaded in
            Form {
                let (info, storage) = loaded
                if let power = client.currentServerPower {
                    AdminPowerBanner(power: power) { client.clearServerPower() }
                }
                Section("Server") {
                    AdminFact(title: "Name", value: info.ServerName ?? "", id: TestID.Admin.overviewServerName)
                    AdminFact(title: "Version", value: [info.ProductName, info.Version].compactMap { $0 }.joined(separator: " "),
                              id: TestID.Admin.overviewVersion)
                    AdminFact(title: "Operating system", value: info.operatingSystem ?? "Not reported", id: TestID.Admin.overviewOS)
                    if let arch = info.SystemArchitecture, !arch.isEmpty {
                        AdminFact(title: "Architecture", value: arch)
                    }
                    if let address = info.LocalAddress, !address.isEmpty {
                        AdminFact(title: "Local address", value: address)
                    }
                }
                Section {
                    LabeledContent("Status") {
                        let attention = info.attention
                        StatusPill(text: attention.isEmpty ? "Up to date" : attention.joined(separator: " · "),
                                   tone: attention.isEmpty ? .ok : .warn)
                            .accessibilityIdentifier(TestID.Admin.overviewStatus)
                    }
                    LabeledContent("Restart needed", value: info.HasPendingRestart == true ? "Yes" : "No")
                    LabeledContent("Update available", value: info.HasUpdateAvailable == true ? "Yes" : "No")
                } header: {
                    Text("Status")
                }
                AdminServerActions(info: info) { attempt += 1 }
                if let storage {
                    Section {
                        ForEach(Array(storage.disks.enumerated()), id: \.offset) { _, disk in
                            AdminDiskRow(names: disk.names, storage: disk.storage)
                        }
                    } header: {
                        Text("Storage")
                    }
                    .testAnchor(TestID.Admin.overviewStorage)
                }
                Section {
                    ForEach(info.paths, id: \.name) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.name)
                            Text(entry.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(Theme.textDim)
                                .textSelection(.enabled)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(TestID.Admin.overviewPath(TestID.key(entry.name)))
                    }
                } header: {
                    Text("Folders")
                } footer: {
                    if storage == nil { Text(AdminCopy.storageMissing) }
                }
            }
            .formStyle(.grouped)
            .refreshable { await load() }
        }
        .adminPage(AdminPage.overview.title, root: TestID.Admin.pageRoot(AdminPage.overview.rawValue))
        .task(id: attempt) { await load() }
        // Back from a restart: the facts again (the version may be new).
        .onChange(of: client.currentServerPower) { _, power in
            if case .restarted = power { state = .loading; attempt += 1 }
        }
    }

    private func load() async {
        let next = await AdminState.load(keeping: state) {
            let info = try await client.adminSystemInfo()
            // Storage is a bonus: a server error there leaves the page with
            // everything else. Only a refusal ends the page.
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

private struct AdminDiskRow: View {
    let names: [String]
    let storage: AdminFolderStorage

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(names.joined(separator: ", "))
                    .lineLimit(2)
                Spacer(minLength: 12)
                if let free = storage.FreeSpace {
                    Text("\(Format.bytes(free)) free")
                        .foregroundStyle(Theme.textDim)
                }
            }
            if let fraction = storage.fractionUsed {
                ProgressView(value: fraction)
                    .tint(fraction > 0.9 ? Theme.danger : Theme.accent)
            }
            if let path = storage.Path {
                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Active sessions

struct AdminSessionsPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminSession]> = .loading
    @State private var attempt = 0

    /// How often the list is asked for again while the page is open.
    static let refreshEvery: Duration = .seconds(5)

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { sessions in
            List {
                Section {
                    if sessions.isEmpty {
                        Text(AdminCopy.sessionsEmpty)
                            .foregroundStyle(Theme.textDim)
                            .testAnchor(TestID.Admin.sessionsEmpty)
                    }
                    ForEach(sessions) { session in
                        VStack(alignment: .leading, spacing: 8) {
                            AdminSessionRow(session: session)
                                .accessibilityIdentifier(TestID.Admin.session(session.Id))
                            // Apart from the row's combined label, so each
                            // button is its own control.
                            if session.canMessage || session.canControlPlayback {
                                AdminSessionControls(session: session) { Task { await loadOnce() } }
                            }
                        }
                    }
                } footer: {
                    Text(AdminCopy.sessionsFooter)
                }
            }
            .refreshable { await loadOnce() }
        }
        .adminPage(AdminPage.sessions.title, root: TestID.Admin.pageRoot(AdminPage.sessions.rawValue))
        .task(id: attempt) {
            // Until the page goes, or the server refuses: then it stops.
            while !Task.isCancelled {
                await loadOnce()
                if state.isNotAllowed { return }
                try? await Task.sleep(for: Self.refreshEvery)
            }
        }
    }

    private func loadOnce() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminSessions() }) {
            state = next
        }
    }
}

private struct AdminSessionRow: View {
    let session: AdminSession

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.who).font(.headline)
                Spacer(minLength: 8)
                if let method = session.method {
                    StatusPill(text: method.title, tone: method == .transcode ? .warn : .ok)
                } else {
                    Text(AdminDates.relative(Format.parseDate(session.LastActivityDate)))
                        .font(.caption).foregroundStyle(Theme.textDim)
                }
            }
            Text(session.deviceLine)
                .font(.subheadline).foregroundStyle(Theme.textDim)
            if let playing = session.nowPlayingLine {
                Label(playing, systemImage: session.PlayState?.IsPaused == true ? "pause.fill" : "play.fill")
                    .font(.subheadline)
                    .lineLimit(2)
                if let progress = session.progress {
                    ProgressView(value: progress)
                }
                if let position = session.positionLine {
                    Text(position).font(.caption.monospacedDigit()).foregroundStyle(Theme.textDim)
                }
                if let transcoding = session.TranscodingInfo, session.method != .directPlay {
                    let summary = transcoding.summary
                    if !summary.isEmpty {
                        Text(summary).font(.caption).foregroundStyle(Theme.textDim)
                    }
                    ForEach(transcoding.reasons, id: \.self) { reason in
                        Label(reason, systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .foregroundStyle(Theme.warn)
                    }
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Activity

struct AdminActivityLogPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminActivityEntry]> = .loading
    @State private var total = 0
    @State private var loadingMore = false
    @State private var attempt = 0

    static let pageSize = 50

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { entries in
            List {
                if entries.isEmpty {
                    Text(AdminCopy.activityEmpty)
                        .foregroundStyle(Theme.textDim)
                        .testAnchor(TestID.Admin.activityEmpty)
                }
                ForEach(entries) { entry in
                    AdminActivityRow(entry: entry)
                        .accessibilityIdentifier(TestID.Admin.activityEntry(entry.Id))
                }
                if entries.count < total {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack {
                            Text(loadingMore ? "Loading…" : "Load More")
                            Spacer()
                            Text("\(entries.count) of \(total.formatted())").foregroundStyle(Theme.textDim)
                        }
                    }
                    .disabled(loadingMore)
                    .accessibilityIdentifier(TestID.Admin.activityMore)
                    .onAppear { Task { await loadMore() } }
                }
            }
            .refreshable { await loadFirst() }
        }
        .adminPage(AdminPage.activity.title, root: TestID.Admin.pageRoot(AdminPage.activity.rawValue))
        .task(id: attempt) { await loadFirst() }
    }

    private func loadFirst() async {
        var count = total
        let next = await AdminState.load(keeping: state) {
            let page = try await client.adminActivity(start: 0, limit: Self.pageSize)
            count = page.TotalRecordCount ?? 0
            return page.Items ?? []
        }
        if let next {
            total = count
            state = next
        }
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
        } catch {
            // The rows already shown stay; the button is there to try again.
        }
    }
}

private struct AdminActivityRow: View {
    let entry: AdminActivityEntry

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            let severity = entry.severity
            Image(systemName: severity.symbol)
                .foregroundStyle(Self.colour(severity))
                .frame(width: 22)
                .accessibilityLabel(severity.title)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.Name ?? "")
                    .lineLimit(3)
                if let overview = entry.ShortOverview ?? entry.Overview, !overview.isEmpty {
                    Text(overview)
                        .font(.caption).foregroundStyle(Theme.textDim)
                        .lineLimit(3)
                }
                Text(AdminDates.full(entry.date))
                    .font(.caption2).foregroundStyle(Theme.textDim)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    static func colour(_ severity: AdminSeverity) -> Color {
        switch severity.tone {
        case .warn: Theme.warn
        case .bad: Theme.danger
        default: Theme.textDim
        }
    }
}

// MARK: - Logs

struct AdminLogsPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminLogFile]> = .loading
    @State private var attempt = 0

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { files in
            List {
                if files.isEmpty {
                    Text(AdminCopy.logsEmpty)
                        .foregroundStyle(Theme.textDim)
                        .testAnchor(TestID.Admin.logsEmpty)
                }
                ForEach(files) { file in
                    NavigationLink(value: Route.settings(.adminLog(file.Name))) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(file.Name)
                                .font(.subheadline.monospaced())
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Text([file.sizeText, AdminDates.full(file.modified)].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Theme.textDim)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .accessibilityIdentifier(TestID.Admin.logFile(file.Name))
                }
            }
            .refreshable { await load() }
        }
        .adminPage(AdminPage.logs.title, root: TestID.Admin.pageRoot(AdminPage.logs.rawValue))
        .task(id: attempt) { await load() }
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminLogFiles() }) {
            state = next
        }
    }
}

/// One log file: its lines in a lazy list, a filter, and the whole file to
/// share or save.
struct AdminLogReader: View {
    let name: String

    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<LoadedLog> = .loading
    @State private var query = ""
    @State private var attempt = 0
    @State private var exporting = false

    struct LoadedLog: Sendable {
        let text: AdminLogText
        /// The whole file on disk, for the share sheet and Save.
        let file: URL?
        let data: Data
    }

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { log in
            ScrollViewReader { proxy in
                ScrollView([.vertical]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if log.text.isTruncated {
                            Text(AdminCopy.logTruncated(log.text.lines.count))
                                .font(.caption)
                                .foregroundStyle(Theme.warn)
                                .padding(.bottom, 8)
                                .testAnchor(TestID.Admin.logTruncated)
                        }
                        ForEach(log.text.matching(query), id: \.index) { entry in
                            Text(entry.line.isEmpty ? " " : entry.line)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Self.colour(AdminLogText.severity(of: entry.line)))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.index)
                                .accessibilityIdentifier(TestID.Admin.logLine(entry.index))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                // Opens at the end: the newest lines are the ones read.
                .defaultScrollAnchor(.bottom)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            if let last = log.text.matching(query).last?.index {
                                withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                            }
                        } label: {
                            Label("Newest", systemImage: "text.line.last.and.arrowtriangle.forward")
                        }
                        .accessibilityIdentifier(TestID.Admin.logToEnd)
                        if let file = log.file {
                            ShareLink(item: file) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .accessibilityIdentifier(TestID.Admin.logShare)
                        }
                        Button {
                            exporting = true
                        } label: {
                            Label("Save…", systemImage: "square.and.arrow.down")
                        }
                        .accessibilityIdentifier(TestID.Admin.logSave)
                    }
                }
                .fileExporter(isPresented: $exporting, document: AdminLogDocument(data: log.data),
                              contentType: .plainText, defaultFilename: name) { _ in }
            }
        }
        .searchable(text: $query, prompt: "Filter lines")
        .adminPage(name, root: TestID.Admin.logReader)
        .task(id: attempt) { await load() }
    }

    private func load() async {
        let fileName = name
        let next = await AdminState<LoadedLog>.load {
            let data = try await client.adminLog(named: fileName)
            // Split and written off the main thread: a log can run to megabytes.
            return await Task.detached(priority: .userInitiated) {
                LoadedLog(text: AdminLogText(data: data), file: Self.write(data, named: fileName), data: data)
            }.value
        }
        if let next { state = next }
    }

    /// The file in this app's temporary folder, named as the server names it,
    /// so the share sheet offers it as itself.
    nonisolated static func write(_ data: Data, named name: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ServerLogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "_")
        let url = folder.appendingPathComponent(safe.hasSuffix(".log") || safe.hasSuffix(".txt") ? safe : safe + ".log")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func colour(_ severity: AdminSeverity) -> Color {
        switch severity {
        case .warning: Theme.warn
        case .error, .critical: Theme.danger
        default: Theme.text
        }
    }
}

/// A log file for Save.
struct AdminLogDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif
