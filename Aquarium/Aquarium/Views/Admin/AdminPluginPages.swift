//  The server dashboard's plugins, API keys and backups (phase 4) on an
//  iPhone, an iPad and a Mac.
//
//  Plugins: what's installed with its version and state, updates from the
//  catalog, the catalog itself (searched, with each package's repository and
//  a warning that plugins run on the server with full access), and the
//  repositories it is read from. A plugin's own settings are a page of the
//  web dashboard written for a browser, so they open there.
//  When a change waits for a restart, the pages say so and offer phase 2's.
//
//  API keys: masked until revealed, copied only on request, never logged.
//  Backups: listed and made; restoring is left to the web dashboard.
//
//  An Apple TV has none of this (see `AdminPage.groups`).

#if !os(tvOS)
import SwiftUI
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#else
import AppKit
#endif

// MARK: - Restart needed

/// "The server needs a restart", with Restart behind a confirmation that
/// names the server. Nothing when no restart is waiting.
struct AdminRestartNeededSection: View {
    let needed: Bool
    var message: String = AdminCopy.restartNeeded

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var serverName = "the server"
    @State private var confirming = false
    @State private var working = false

    var body: some View {
        if needed || client.isWaitingOutRestart {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "arrow.counterclockwise.circle.fill").foregroundStyle(Theme.warn)
                    Text(client.isWaitingOutRestart ? "Restarting…" : message)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(TestID.Admin.restartNeeded)
                Button("Restart Server…") { confirming = true }
                    .disabled(working || client.isWaitingOutRestart)
                    .accessibilityIdentifier(TestID.Admin.restartNeededButton)
            }
            .task {
                if let info = try? await client.adminSystemInfo(), let name = info.ServerName, !name.isEmpty {
                    serverName = name
                }
            }
            .confirmationDialog(AdminCopy.restartQuestion(serverName), isPresented: $confirming, titleVisibility: .visible) {
                Button("Restart \(serverName)", role: .destructive, action: restart)
                    .accessibilityIdentifier(TestID.Admin.restartConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.restartNote)
            }
        }
    }

    private func restart() {
        working = true
        Task {
            defer { working = false }
            do {
                try await client.adminRestart(name: serverName)
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }
}

// MARK: - Plugins

/// What the plugins page shows: installed plugins, and updates once the
/// catalog has answered (it can be slow, so it doesn't hold the page up).
struct AdminPluginsContext {
    var plugins: [AdminPlugin]
    var pendingRestart: Bool
}

struct AdminPluginsPage: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<AdminPluginsContext> = .loading
    @State private var updates: [AdminPluginUpdate] = []
    @State private var attempt = 0
    @State private var appeared = false
    @State private var working: String?

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { context in
            List {
                AdminRestartNeededSection(needed: context.pendingRestart || context.plugins.contains { $0.status.needsRestart })
                if !updates.isEmpty {
                    Section("Updates") {
                        ForEach(updates) { update in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(update.plugin.Name)
                                    Text("\(update.plugin.Version) → \(update.version.version)")
                                        .font(.caption).foregroundStyle(Theme.textDim)
                                }
                                Spacer()
                                if working == update.id {
                                    ProgressView()
                                } else {
                                    Button("Update") { install(update) }
                                        .buttonStyle(.borderless)
                                        .disabled(working != nil)
                                        .accessibilityIdentifier(TestID.Admin.pluginUpdate(update.plugin.Id))
                                }
                            }
                        }
                    }
                }
                Section {
                    if context.plugins.isEmpty {
                        Text(AdminCopy.pluginsEmpty).foregroundStyle(Theme.textDim)
                    }
                    ForEach(context.plugins) { plugin in
                        NavigationLink(value: Route.settings(.adminPlugin(plugin.Id))) {
                            AdminPluginRow(plugin: plugin)
                        }
                        .accessibilityIdentifier(TestID.Admin.plugin(plugin.Id))
                    }
                } header: {
                    Text("Installed")
                } footer: {
                    Text(AdminCopy.pluginsFooter)
                }
                Section {
                    NavigationLink(value: Route.settings(.adminCatalog)) {
                        Label("Catalog", systemImage: "square.grid.2x2")
                    }
                    .accessibilityIdentifier(TestID.Admin.pluginsCatalog)
                    NavigationLink(value: Route.settings(.adminRepositories)) {
                        Label("Repositories", systemImage: "shippingbox")
                    }
                    .accessibilityIdentifier(TestID.Admin.pluginsRepositories)
                }
            }
            .refreshable { await load() }
        }
        .adminPage(AdminPage.plugins.title, root: TestID.Admin.pageRoot(AdminPage.plugins.rawValue))
        .task(id: attempt) { await load() }
        .onAppear {
            if appeared { Task { await load() } }
            appeared = true
        }
    }

    private func load() async {
        let next = await AdminState.load(keeping: state) {
            async let plugins = client.adminPlugins()
            async let info = try? client.adminSystemInfo()
            return AdminPluginsContext(plugins: try await plugins, pendingRestart: await info?.HasPendingRestart == true)
        }
        guard let next else { return }
        state = next
        if let plugins = next.value?.plugins, let catalog = try? await client.adminCatalog() {
            updates = AdminPluginUpdate.find(plugins, in: catalog)
        }
    }

    private func install(_ update: AdminPluginUpdate) {
        working = update.id
        Task {
            defer { working = nil }
            do {
                try await client.adminInstall(update.package, version: update.version)
                app.toast("\(update.plugin.Name) \(update.version.version) installs at the next restart", tone: .ok)
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
            await load()
        }
    }
}

private struct AdminPluginRow: View {
    let plugin: AdminPlugin

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension")
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(plugin.Name).foregroundStyle(plugin.status == .disabled ? Theme.textDim : Theme.text)
                Text(plugin.Version).font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 8)
            AdminPluginStatusPill(status: plugin.status)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct AdminPluginStatusPill: View {
    let status: AdminPluginStatus

    var body: some View {
        switch status {
        case .active: StatusPill(text: status.title, tone: .ok)
        case .restart, .deleted: StatusPill(text: status.title, tone: .warn)
        case .malfunctioned, .notSupported: StatusPill(text: status.title, tone: .bad)
        default: StatusPill(text: status.title, tone: .neutral)
        }
    }
}

/// What a plugin's page works from.
struct AdminPluginContext {
    var plugin: AdminPlugin
    var settings: URL?
}

struct AdminPluginPage: View {
    let pluginId: String

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var state: AdminState<AdminPluginContext> = .loading
    @State private var attempt = 0
    @State private var confirmingUninstall = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { context in
            let plugin = context.plugin
            Form {
                AdminRestartNeededSection(needed: plugin.status.needsRestart)
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
                Section {
                    LabeledContent("Version", value: plugin.Version)
                    LabeledContent("Status") {
                        AdminPluginStatusPill(status: plugin.status)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier(TestID.Admin.pluginStatus)
                    }
                    if let text = plugin.Description, !text.isEmpty {
                        Text(text).font(.callout).foregroundStyle(Theme.textDim)
                    }
                }
                if let url = context.settings {
                    Section {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Open in Web Dashboard", systemImage: "safari")
                        }
                        .accessibilityIdentifier(TestID.Admin.pluginSettings)
                    } footer: {
                        Text(AdminCopy.pluginSettingsNote)
                    }
                }
                Section {
                    if plugin.status == .disabled {
                        Button("Enable") { setEnabled(plugin, true) }
                            .disabled(working)
                            .accessibilityIdentifier(TestID.Admin.pluginToggle)
                    } else if plugin.status == .active || plugin.status.isProblem {
                        Button("Disable") { setEnabled(plugin, false) }
                            .disabled(working)
                            .accessibilityIdentifier(TestID.Admin.pluginToggle)
                    }
                    if plugin.canUninstall, plugin.status != .deleted {
                        Button("Uninstall…", role: .destructive) { confirmingUninstall = true }
                            .disabled(working)
                            .accessibilityIdentifier(TestID.Admin.pluginUninstall)
                    }
                } footer: {
                    if plugin.isBundled { Text(AdminCopy.pluginBundledNote) }
                }
            }
            .formStyle(.grouped)
            .refreshable { await load() }
            .confirmationDialog(AdminCopy.uninstallQuestion(plugin.Name), isPresented: $confirmingUninstall, titleVisibility: .visible) {
                Button("Uninstall", role: .destructive) { uninstall(plugin) }
                    .accessibilityIdentifier(TestID.Admin.pluginUninstallConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.uninstallNote)
            }
        }
        .adminPage(state.value?.plugin.Name ?? AdminPage.plugins.title, root: TestID.Admin.pluginRoot)
        .task(id: attempt) { await load() }
    }

    private func load() async {
        let id = pluginId
        let next = await AdminState.load(keeping: state) {
            let all = try await client.adminPlugins()
            // Several versions can be listed (an update waiting for a
            // restart): the newest is the one acted on.
            guard let plugin = all.filter({ $0.Id == id }).max(by: { AdminVersion($0.Version) < AdminVersion($1.Version) }) else {
                throw APIError.message("This plugin is no longer on the server.")
            }
            let pages = (try? await client.adminConfigurationPages()) ?? []
            return AdminPluginContext(plugin: plugin, settings: client.adminPluginSettingsURL(plugin, pages: pages))
        }
        if let next { state = next }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await work()
            } catch {
                self.error = AdminCopy.failure(error)
            }
            await load()
        }
    }

    private func setEnabled(_ plugin: AdminPlugin, _ on: Bool) {
        act { try await client.adminSetPlugin(plugin, enabled: on) }
    }

    private func uninstall(_ plugin: AdminPlugin) {
        act { try await client.adminUninstallPlugin(plugin) }
    }
}

// MARK: - The catalog

struct AdminCatalogPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<([AdminPackage], [AdminPlugin])> = .loading
    @State private var attempt = 0
    @State private var query = ""

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { loaded in
            let (catalog, installed) = loaded
            let shown = catalog.filter { $0.matches(query) }
            let groups = Dictionary(grouping: shown) { $0.category?.isEmpty == false ? $0.category! : "Other" }
            List {
                Section {
                    Label(AdminCopy.catalogWarning, systemImage: "exclamationmark.shield")
                        .font(.callout)
                        .foregroundStyle(Theme.textDim)
                }
                if catalog.isEmpty {
                    Text(AdminCopy.catalogEmpty).foregroundStyle(Theme.textDim)
                }
                ForEach(groups.keys.sorted(), id: \.self) { category in
                    Section(Self.categoryName(category)) {
                        ForEach(groups[category] ?? []) { package in
                            NavigationLink(value: Route.settings(.adminPackage(package.guid))) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(package.name)
                                        if installed.contains(where: { AdminPluginIds.normal($0.Id) == AdminPluginIds.normal(package.guid) }) {
                                            StatusPill(text: "Installed", tone: .ok)
                                        }
                                    }
                                    if !package.summary.isEmpty {
                                        Text(package.summary).font(.caption).foregroundStyle(Theme.textDim).lineLimit(2)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                            .accessibilityIdentifier(TestID.Admin.package(package.guid))
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search the catalog")
            .refreshable { await load() }
        }
        .adminPage("Catalog", root: TestID.Admin.catalogRoot)
        .task(id: attempt) { await load() }
    }

    /// The catalog's categories, in words.
    static func categoryName(_ category: String) -> String {
        switch category {
        case "MoviesAndShows": "Movies and Shows"
        case "LiveTV": "Live TV"
        default: category
        }
    }

    private func load() async {
        let next = await AdminState.load(keeping: state) {
            async let catalog = client.adminCatalog()
            async let installed = client.adminPlugins()
            return (try await catalog, try await installed)
        }
        if let next { state = next }
    }
}

struct AdminPackagePage: View {
    let guid: String

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<(AdminPackage, [AdminPlugin])> = .loading
    @State private var attempt = 0
    @State private var installing: AdminPackageVersion?
    @State private var working = false
    @State private var error: String?
    @State private var installed = false

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { loaded in
            let (package, plugins) = loaded
            let current = plugins.first { AdminPluginIds.normal($0.Id) == AdminPluginIds.normal(package.guid) }
            Form {
                AdminRestartNeededSection(needed: installed || plugins.contains { $0.status.needsRestart })
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
                Section {
                    if !package.summary.isEmpty { Text(package.summary) }
                    if let owner = package.owner, !owner.isEmpty { LabeledContent("Made by", value: owner) }
                    if let current { LabeledContent("Installed", value: current.Version) }
                    if let latest = package.latest {
                        LabeledContent("Repository") {
                            Text(latest.repositoryName ?? latest.repositoryUrl ?? "Unknown")
                                .foregroundStyle(Theme.textDim)
                                .accessibilityIdentifier(TestID.Admin.packageRepository)
                        }
                        if let url = latest.repositoryUrl {
                            Text(url).font(.caption).foregroundStyle(Theme.textDim).textSelection(.enabled)
                        }
                    }
                }
                Section {
                    if let latest = package.latest {
                        Button {
                            installing = latest
                        } label: {
                            Label(current == nil ? "Install \(latest.version)…" : "Install \(latest.version) over \(current!.Version)…",
                                  systemImage: "arrow.down.circle")
                        }
                        .disabled(working || installed || current.map { AdminVersion($0.Version) >= AdminVersion(latest.version) } == true)
                        .accessibilityIdentifier(TestID.Admin.packageInstall)
                    }
                } footer: {
                    Text(AdminCopy.catalogWarning)
                }
                if let changes = package.latest?.changelog?.trimmingCharacters(in: .whitespacesAndNewlines), !changes.isEmpty {
                    Section("What's New in \(package.latest?.version ?? "")") {
                        Text(changes).font(.callout).foregroundStyle(Theme.textDim)
                    }
                }
            }
            .formStyle(.grouped)
            .confirmationDialog(AdminCopy.installQuestion(package.name, installing?.version ?? ""),
                                isPresented: Binding(get: { installing != nil }, set: { if !$0 { installing = nil } }),
                                titleVisibility: .visible) {
                Button("Install") { if let version = installing { install(package, version) } }
                    .accessibilityIdentifier(TestID.Admin.packageInstallConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.installNote(installing?.repositoryName ?? installing?.repositoryUrl ?? "an unknown repository"))
            }
        }
        .adminPage(state.value?.0.name ?? "Plugin", root: TestID.Admin.packageRoot)
        .task(id: attempt) { await load() }
    }

    private func load() async {
        let guid = guid
        let next = await AdminState.load(keeping: state) {
            async let catalog = client.adminCatalog()
            async let plugins = client.adminPlugins()
            guard let package = try await catalog.first(where: { $0.guid == guid }) else {
                throw APIError.message("This plugin is no longer in the catalog.")
            }
            return (package, try await plugins)
        }
        if let next { state = next }
    }

    private func install(_ package: AdminPackage, _ version: AdminPackageVersion) {
        installing = nil
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await client.adminInstall(package, version: version)
                installed = true
                app.toast("\(package.name) installs at the next restart", tone: .ok)
            } catch {
                self.error = AdminCopy.failure(error)
            }
            await load()
        }
    }
}

// MARK: - Repositories

struct AdminRepositoriesPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminRepository]> = .loading
    @State private var attempt = 0
    @State private var adding = false
    @State private var removing: AdminRepository?
    @State private var error: String?

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { list in
            List {
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
                Section {
                    ForEach(list) { repository in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(repository.Name)
                                Text(repository.Url).font(.caption).foregroundStyle(Theme.textDim)
                                    .lineLimit(2).truncationMode(.middle)
                            }
                            .accessibilityElement(children: .combine)
                            Spacer()
                            Button {
                                removing = repository
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(repository.Name)")
                            .accessibilityIdentifier(TestID.Admin.repositoryRemove(repository.Url))
                        }
                        .accessibilityIdentifier(TestID.Admin.repository(repository.Url))
                    }
                    Button {
                        adding = true
                    } label: {
                        Label("Add Repository", systemImage: "plus")
                    }
                    .accessibilityIdentifier(TestID.Admin.repositoryAdd)
                } footer: {
                    Text(AdminCopy.repositoriesFooter)
                }
            }
            .refreshable { await load() }
            .sheet(isPresented: $adding) {
                AdminAddRepositorySheet(list: list) { Task { await load() } }
            }
            .confirmationDialog(AdminCopy.removeRepositoryQuestion(removing?.Name ?? ""),
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button("Remove", role: .destructive) { if let repository = removing { remove(repository, from: list) } }
                    .accessibilityIdentifier(TestID.Admin.repositoryRemoveConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.removeRepositoryNote)
            }
        }
        .adminPage("Repositories", root: TestID.Admin.repositoriesRoot)
        .task(id: attempt) { await load() }
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminRepositories() }) { state = next }
    }

    private func remove(_ repository: AdminRepository, from list: [AdminRepository]) {
        removing = nil
        error = nil
        Task {
            do {
                // Read the list again first: someone may have changed it, and
                // the server takes back whatever list it is sent.
                let fresh = (try? await client.adminRepositories()) ?? list
                try await client.adminRemoveRepository(repository, from: fresh)
            } catch {
                self.error = AdminCopy.failure(error)
            }
            await load()
        }
    }
}

private struct AdminAddRepositorySheet: View {
    let list: [AdminRepository]
    var added: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier(TestID.Admin.repositoryName)
                        .autocorrectionDisabled()
                    TextField("https://…/manifest.json", text: $url)
                        .accessibilityIdentifier(TestID.Admin.repositoryUrl)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                } footer: {
                    Text(AdminCopy.catalogWarning)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.repositoryError)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Repository")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(working)
                        .accessibilityIdentifier(TestID.Admin.repositorySave)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 280)
        #endif
        .testAnchor(TestID.Admin.repositorySheet)
    }

    private func add() {
        if let refusal = AdminServerGuard.repositoryRefusal(name: name, url: url, in: list) {
            error = refusal.errorDescription
            return
        }
        working = true
        error = nil
        let (name, url) = (name, url)
        Task {
            defer { working = false }
            do {
                let fresh = (try? await client.adminRepositories()) ?? list
                try await client.adminAddRepository(name: name, url: url, to: fresh)
                added()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

// MARK: - API keys

struct AdminApiKeysPage: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<[AdminApiKey]> = .loading
    @State private var attempt = 0
    @State private var adding = false
    /// Keys shown in full, by key; forgotten when the page goes.
    @State private var revealed: Set<String> = []
    @State private var revoking: AdminApiKey?
    @State private var error: String?

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { keys in
            List {
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
                Section {
                    Button {
                        adding = true
                    } label: {
                        Label("New Key", systemImage: "key.badge.plus" )
                    }
                    .accessibilityIdentifier(TestID.Admin.apiKeyAdd)
                }
                Section {
                    if keys.isEmpty {
                        Text(AdminCopy.apiKeysEmpty).foregroundStyle(Theme.textDim)
                    }
                    ForEach(keys) { key in row(key) }
                } footer: {
                    Text(AdminCopy.apiKeysFooter)
                }
            }
            .refreshable { await load() }
            .confirmationDialog(AdminCopy.revokeQuestion(revoking?.appName ?? ""),
                                isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                                titleVisibility: .visible) {
                Button("Revoke", role: .destructive) { if let key = revoking { revoke(key) } }
                    .accessibilityIdentifier(TestID.Admin.apiKeyRevokeConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.revokeNote)
            }
        }
        .adminPage(AdminPage.apiKeys.title, root: TestID.Admin.pageRoot(AdminPage.apiKeys.rawValue))
        .task(id: attempt) { await load() }
        .sheet(isPresented: $adding) {
            AdminNewApiKeySheet { key in
                if let key { revealed.insert(key.AccessToken) }
                Task { await load() }
            }
        }
    }

    private func row(_ key: AdminApiKey) -> some View {
        let shown = revealed.contains(key.AccessToken)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(key.appName).font(.body.weight(.medium))
                Spacer()
                if let created = key.created {
                    Text(created.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption).foregroundStyle(Theme.textDim)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(TestID.Admin.apiKey(key.appName))
            Text(shown ? key.AccessToken : key.masked)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(Theme.textDim)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .textSelection(.enabled)
                // A masked key reads as "hidden", not a row of dots.
                .accessibilityLabel(shown ? key.AccessToken : "Hidden key ending \(key.AccessToken.suffix(4))")
                .accessibilityIdentifier(TestID.Admin.apiKeyValue(key.appName))
            HStack(spacing: 18) {
                Button(shown ? "Hide" : "Reveal") {
                    if shown { revealed.remove(key.AccessToken) } else { revealed.insert(key.AccessToken) }
                }
                .accessibilityIdentifier(TestID.Admin.apiKeyReveal(key.appName))
                Button("Copy") { copy(key) }
                    .accessibilityIdentifier(TestID.Admin.apiKeyCopy(key.appName))
                Spacer()
                Button("Revoke…", role: .destructive) { revoking = key }
                    .accessibilityIdentifier(TestID.Admin.apiKeyRevoke(key.appName))
            }
            .buttonStyle(.borderless)
            .font(.callout)
            if let used = key.lastUsed {
                Text("Last used \(AdminDates.relative(used))").font(.caption).foregroundStyle(Theme.textDim)
            }
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminApiKeys() }) { state = next }
    }

    /// On the clipboard for this device only, and only for a few minutes.
    private func copy(_ key: AdminApiKey) {
        #if os(iOS)
        UIPasteboard.general.setItems([[UTType.plainText.identifier: key.AccessToken]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key.AccessToken, forType: .string)
        #endif
        app.toast(AdminCopy.keyCopied, tone: .ok)
    }

    private func revoke(_ key: AdminApiKey) {
        revoking = nil
        error = nil
        Task {
            do {
                try await client.adminRevokeApiKey(key)
                revealed.remove(key.AccessToken)
            } catch {
                self.error = AdminCopy.failure(error)
            }
            await load()
        }
    }
}

private struct AdminNewApiKeySheet: View {
    var created: (AdminApiKey?) -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var app = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("App name", text: $app)
                        .accessibilityIdentifier(TestID.Admin.apiKeyAppName)
                        .autocorrectionDisabled()
                } footer: {
                    Text(AdminCopy.newKeyFooter)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.apiKeyError)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New API Key")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .disabled(working || app.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier(TestID.Admin.apiKeyCreate)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 220)
        #endif
        .testAnchor(TestID.Admin.apiKeySheet)
    }

    private func create() {
        working = true
        error = nil
        let name = app
        Task {
            defer { working = false }
            do {
                let key = try await client.adminCreateApiKey(app: name)
                created(key)
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

// MARK: - Backups

struct AdminBackupsPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminBackup]> = .loading
    @State private var attempt = 0
    @State private var creating = false

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { backups in
            List {
                Section {
                    Button {
                        creating = true
                    } label: {
                        Label("Create Backup…", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier(TestID.Admin.backupCreate)
                }
                Section {
                    if backups.isEmpty {
                        Text(AdminCopy.backupsEmpty).foregroundStyle(Theme.textDim)
                    }
                    ForEach(backups) { backup in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(backup.created.map { AdminDates.full($0) } ?? backup.fileName)
                            Text((backup.Options ?? AdminBackupOptions()).contents)
                                .font(.caption).foregroundStyle(Theme.textDim)
                            if let version = backup.ServerVersion {
                                Text("Server \(version) · \(backup.fileName)")
                                    .font(.caption2).foregroundStyle(Theme.textDim)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(TestID.Admin.backup(backup.fileName))
                    }
                } footer: {
                    Text(AdminCopy.backupsFooter)
                }
            }
            .refreshable { await load() }
        }
        .adminPage(AdminPage.backups.title, root: TestID.Admin.pageRoot(AdminPage.backups.rawValue))
        .task(id: attempt) { await load() }
        .sheet(isPresented: $creating) {
            AdminNewBackupSheet { Task { await load() } }
        }
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminBackups() }) { state = next }
    }
}

private struct AdminNewBackupSheet: View {
    var created: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var options = AdminBackupOptions()
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Database and settings", value: "Always")
                    Toggle("Metadata", isOn: $options.Metadata)
                        .accessibilityIdentifier(TestID.Admin.backupOption("Metadata"))
                    Toggle("Subtitles", isOn: $options.Subtitles)
                        .accessibilityIdentifier(TestID.Admin.backupOption("Subtitles"))
                    Toggle("Trickplay Images", isOn: $options.Trickplay)
                        .accessibilityIdentifier(TestID.Admin.backupOption("Trickplay"))
                } footer: {
                    Text(AdminCopy.backupOptionsFooter)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.backupError)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Backup")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Create", action: create)
                            .accessibilityIdentifier(TestID.Admin.backupCreateConfirm)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
        .interactiveDismissDisabled(working)
        .testAnchor(TestID.Admin.backupSheet)
    }

    private func create() {
        working = true
        error = nil
        let options = options
        Task {
            defer { working = false }
            do {
                try await client.adminCreateBackup(options)
                app.toast(AdminCopy.backupCreated, tone: .ok)
                created()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}
#endif
