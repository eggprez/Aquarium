//  The server dashboard's users (phase 3) on an iPhone, an iPad and a Mac.
//
//  Users lists everyone with Add; a user's page has their marks, a link to
//  each part of their settings (grouped as the web dashboard groups them:
//  Profile, Access, Parental Control, Password) and Delete, which asks for
//  their name to be typed. Each part is a page of its own with a Save that
//  sends only that part's changes, on top of everything else as the server
//  sent it (`AdminUserPolicy`).
//
//  An Apple TV has none of this (see `AdminPage.groups`).

#if !os(tvOS)
import SwiftUI

// MARK: - The list

struct AdminUsersPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminUser]> = .loading
    @State private var attempt = 0
    @State private var adding = false
    @State private var appeared = false

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { users in
            List {
                Section {
                    Button {
                        adding = true
                    } label: {
                        Label("Add User", systemImage: "person.badge.plus")
                    }
                    .accessibilityIdentifier(TestID.Admin.userAdd)
                }
                Section {
                    if users.isEmpty {
                        Text(AdminCopy.usersEmpty).foregroundStyle(Theme.textDim)
                    }
                    ForEach(users) { user in
                        NavigationLink(value: Route.settings(.adminUser(user.Id))) {
                            AdminUserRow(user: user, isYou: user.Id == client.ownUserId)
                        }
                        .accessibilityIdentifier(TestID.Admin.user(user.Id))
                    }
                } footer: {
                    Text(AdminCopy.usersFooter)
                }
            }
            .refreshable { await load() }
        }
        .adminPage(AdminPage.users.title, root: TestID.Admin.pageRoot(AdminPage.users.rawValue))
        .task(id: attempt) { await load() }
        // Back from a user's page: a rename, a mark or a delete shows.
        .onAppear {
            if appeared { Task { await load() } }
            appeared = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .adminUsersChanged)) { _ in
            Task { await load() }
        }
        .sheet(isPresented: $adding) {
            AdminNewUserSheet(users: state.value ?? []) {
                Task { await load() }
            }
        }
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminUsers() }) { state = next }
    }
}

/// A user's picture over their initial.
struct AdminUserAvatar: View {
    let user: AdminUser
    var size: CGFloat = 36
    @Environment(JellyfinClient.self) private var client

    var body: some View {
        ZStack {
            Circle().fill(Theme.accentSoft)
            Text(String(user.Name.prefix(1)).uppercased())
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(Theme.accent)
            if let url = client.adminUserImageURL(user, width: Int(size * 3)) {
                RemoteImage(url: url, placeholderFill: Self.clear)
                    .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let clear = LinearGradient(colors: [.clear], startPoint: .top, endPoint: .bottom)
}

/// Administrator, Disabled and Hidden, as small pills.
struct AdminUserMarks: View {
    let user: AdminUser
    var isYou = false
    var ids = false

    var body: some View {
        HStack(spacing: 6) {
            if isYou { StatusPill(text: "You", tone: .ok) }
            if user.isAdministrator {
                StatusPill(text: "Administrator", tone: .neutral)
                    .accessibilityIdentifier(ids ? TestID.Admin.userAdminMark : "")
            }
            if user.isDisabled {
                StatusPill(text: "Disabled", tone: .bad)
                    .accessibilityIdentifier(ids ? TestID.Admin.userDisabledMark : "")
            }
            if user.isHidden { StatusPill(text: "Hidden", tone: .neutral) }
        }
    }
}

private struct AdminUserRow: View {
    let user: AdminUser
    let isYou: Bool

    var body: some View {
        HStack(spacing: 12) {
            AdminUserAvatar(user: user)
            VStack(alignment: .leading, spacing: 4) {
                Text(user.Name).foregroundStyle(user.isDisabled ? Theme.textDim : Theme.text)
                if isYou || user.isAdministrator || user.isDisabled || user.isHidden {
                    AdminUserMarks(user: user, isYou: isYou)
                }
            }
            Spacer(minLength: 8)
            Text(user.lastActive.map { AdminDates.relative($0) } ?? "Never")
                .font(.caption).foregroundStyle(Theme.textDim)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A switch's name with a line under it, as the app's settings write them.
struct AdminToggleLabel: View {
    let title: String
    let note: String

    init(_ title: String, _ note: String) {
        self.title = title
        self.note = note
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(note).font(.caption).foregroundStyle(Theme.textDim)
        }
    }
}

// MARK: - Adding a user

struct AdminNewUserSheet: View {
    let users: [AdminUser]
    var created: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var password = ""
    @State private var allLibraries = true
    @State private var chosen: Set<String> = []
    @State private var libraries: AdminState<[AdminLibrary]> = .loading
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier(TestID.Admin.newUserName)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Password (optional)", text: $password)
                        .accessibilityIdentifier(TestID.Admin.newUserPassword)
                } footer: {
                    Text(AdminCopy.newUserFooter)
                }
                Section {
                    Toggle("All libraries", isOn: $allLibraries)
                        .accessibilityIdentifier(TestID.Admin.newUserAllLibraries)
                    if !allLibraries {
                        switch libraries {
                        case .loaded(let list):
                            ForEach(list) { library in
                                Toggle(library.name, isOn: Binding(
                                    get: { chosen.contains(library.Id) },
                                    set: { on in if on { chosen.insert(library.Id) } else { chosen.remove(library.Id) } }))
                                .accessibilityIdentifier(TestID.Admin.newUserLibrary(library.Id))
                            }
                        case .failed(let message):
                            Text(message).foregroundStyle(Theme.danger)
                        default:
                            ProgressView()
                        }
                    }
                } header: {
                    Text("Libraries")
                } footer: {
                    if !allLibraries { Text(AdminCopy.newUserLibrariesFooter) }
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.newUserError)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New User")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier(TestID.Admin.newUserCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier(TestID.Admin.newUserCreate)
                }
            }
            .task {
                if let next = await AdminState.load({ try await client.adminLibraries() }) { libraries = next }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 480)
        #endif
        .testAnchor(TestID.Admin.newUserSheet)
    }

    private func create() {
        if let refusal = AdminUserGuard.nameRefusal(name, in: users) {
            error = refusal.errorDescription
            return
        }
        working = true
        error = nil
        let (name, password, libraries) = (name, password, allLibraries ? nil : Array(chosen).sorted())
        Task {
            defer { working = false }
            do {
                try await client.adminCreateUser(name: name, password: password, libraries: libraries)
                self.password = ""
                created()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

// MARK: - A user

/// The user and everyone else (for the guards).
struct AdminUserContext {
    var user: AdminUser
    var users: [AdminUser]
}

extension JellyfinClient {
    /// A user with the list the guards need; a plain error when they've gone.
    func adminUserContext(_ id: String) async throws -> AdminUserContext {
        let users = try await adminUsers()
        guard let user = users.first(where: { $0.Id == id }) else {
            throw APIError.message("This user is no longer on the server.")
        }
        return AdminUserContext(user: user, users: users)
    }
}

struct AdminUserPage: View {
    let userId: String

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var state: AdminState<AdminUserContext> = .loading
    @State private var attempt = 0
    @State private var appeared = false
    @State private var deleting = false
    @State private var deleted = false

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { context in
            let user = context.user
            let isYou = user.Id == client.ownUserId
            let refusal = AdminUserGuard.deleteRefusal(user, in: context.users, selfId: client.ownUserId)
            Form {
                Section {
                    HStack(spacing: 14) {
                        AdminUserAvatar(user: user, size: 56)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(user.Name).font(.title3.weight(.semibold))
                            AdminUserMarks(user: user, isYou: isYou, ids: true)
                        }
                    }
                    .padding(.vertical, 4)
                    LabeledContent("Last active", value: user.lastActive.map { AdminDates.full($0) } ?? "Never")
                    if let signIn = Format.parseDate(user.LastLoginDate) {
                        LabeledContent("Last signed in", value: AdminDates.full(signIn))
                    }
                }
                Section {
                    ForEach(AdminUserPart.allCases) { part in
                        NavigationLink(value: Route.settings(.adminUserPart(user.Id, part))) {
                            HStack(spacing: 12) {
                                Image(systemName: part.symbol)
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 26)
                                    .accessibilityHidden(true)
                                AdminToggleLabel(part.title, part.note)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        .accessibilityIdentifier(TestID.Admin.userPart(part.rawValue))
                    }
                }
                Section {
                    Button("Delete User…", role: .destructive) { deleting = true }
                        .disabled(refusal != nil)
                        .accessibilityIdentifier(TestID.Admin.userDelete)
                } footer: {
                    if let refusal {
                        Text(refusal.errorDescription ?? "")
                            .accessibilityIdentifier(TestID.Admin.userGuardNote)
                    }
                }
            }
            .formStyle(.grouped)
            .refreshable { await load() }
            .sheet(isPresented: $deleting, onDismiss: { if deleted { dismiss() } }) {
                AdminDeleteUserSheet(user: user, users: context.users) { deleted = true }
            }
        }
        .adminPage(state.value?.user.Name ?? AdminPage.users.title, root: TestID.Admin.userRoot)
        .task(id: attempt) { await load() }
        .onAppear {
            if appeared { Task { await load() } }
            appeared = true
        }
    }

    private func load() async {
        let id = userId
        if let next = await AdminState.load(keeping: state, { try await client.adminUserContext(id) }) { state = next }
    }
}

/// Delete, once the user's name has been typed.
struct AdminDeleteUserSheet: View {
    let user: AdminUser
    let users: [AdminUser]
    var deleted: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(AdminCopy.deleteUserNote(user.Name))
                    TextField(user.Name, text: $typed)
                        .accessibilityIdentifier(TestID.Admin.userDeleteField)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
                Section {
                    Button("Delete \(user.Name)", role: .destructive, action: delete)
                        .disabled(working || !AdminUserGuard.deleteConfirmed(typed, user: user))
                        .accessibilityIdentifier(TestID.Admin.userDeleteConfirm)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(AdminCopy.deleteUserQuestion(user.Name))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier(TestID.Admin.userDeleteCancel)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
        .testAnchor(TestID.Admin.userDeleteSheet)
    }

    private func delete() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await client.adminDeleteUser(user, among: users)
                deleted()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

// MARK: - A part of a user's settings

/// What a part's page works from: the user, everyone (for the guards), and
/// what the part offers to choose from.
struct AdminUserEditContext {
    var user: AdminUser
    var users: [AdminUser]
    var libraries: [AdminLibrary] = []
    var channels: [AdminChannel] = []
    var ratings: [AdminParentalRating] = []
}

struct AdminUserPartPage: View {
    let userId: String
    let part: AdminUserPart

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<AdminUserEditContext> = .loading
    @State private var attempt = 0
    @State private var draft: AdminUserPolicy?
    @State private var name = ""
    @State private var working = false
    @State private var error: String?
    @State private var saved = false
    // Access.
    @State private var devices: AdminState<[AdminDevice]>?
    @State private var everyDevice = false
    @State private var deviceQuery = ""
    // Parental control.
    @State private var newTag: [String: String] = [:]
    @State private var schedule: AdminAccessSchedule?
    @State private var scheduleIndex: Int?
    // Password: held only while typed, never kept or logged.
    @State private var password = ""
    @State private var passwordAgain = ""
    @State private var confirmingReset = false

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { context in
            Form {
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.userError)
                    }
                } else if saved {
                    Section {
                        Label(AdminCopy.saved, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.ok)
                            .accessibilityIdentifier(TestID.Admin.userSaved)
                    }
                }
                if draft != nil {
                    switch part {
                    case .profile: profile(context)
                    case .access: access(context)
                    case .parental: parental(context)
                    case .password: passwordPart(context)
                    }
                }
            }
            .formStyle(.grouped)
            .sheet(item: $schedule) { item in
                AdminScheduleEditor(schedule: item, isNew: scheduleIndex == nil,
                                    onSave: { saveSchedule($0) },
                                    onDelete: scheduleIndex.map { index in { removeSchedule(at: index) } })
            }
        }
        .adminPage(state.value.map { "\($0.user.Name): \(part.title)" } ?? part.title,
                   root: TestID.Admin.userPartRoot(part.rawValue))
        .toolbar {
            if part != .password {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(working || !hasChanges)
                        // The Saved row is at the top of the form and may be
                        // scrolled away; the button says it too.
                        .accessibilityValue(saved ? AdminCopy.saved : "")
                        .accessibilityIdentifier(TestID.Admin.userSave)
                }
            }
        }
        .task(id: attempt) { await load(reset: true) }
        .onChange(of: draft) { _, _ in if hasChanges { saved = false } }
        .onChange(of: name) { _, _ in if hasChanges { saved = false } }
    }

    private var hasChanges: Bool {
        guard let context = state.value, let draft else { return false }
        if draft != context.user.policy { return true }
        return part == .profile && name.trimmingCharacters(in: .whitespacesAndNewlines) != context.user.Name
    }

    private func load(reset: Bool) async {
        let id = userId
        let part = part
        let next = await AdminState.load(keeping: state) {
            let found = try await client.adminUserContext(id)
            var context = AdminUserEditContext(user: found.user, users: found.users)
            switch part {
            case .access:
                context.libraries = try await client.adminLibraries()
                context.channels = (try? await client.adminChannels()) ?? []
            case .parental:
                context.ratings = (try? await client.adminParentalRatings()) ?? []
            default:
                break
            }
            return context
        }
        guard let next else { return }
        state = next
        if reset, let context = next.value {
            draft = context.user.policy
            name = context.user.Name
        }
    }

    private func save() {
        guard let context = state.value, let policy = draft else { return }
        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                if part == .profile, newName != context.user.Name {
                    try await client.adminRename(context.user, to: newName, among: context.users)
                }
                if policy != context.user.policy {
                    try await client.adminSavePolicy(policy, for: context.user, among: context.users)
                }
                await load(reset: true)
                saved = true
                app.toast(AdminCopy.saved, tone: .ok)
            } catch {
                self.error = AdminCopy.failure(error)
                if error as? AdminError == .notAdministrator { state = .notAllowed }
            }
        }
    }

    // MARK: Bindings into the draft

    private func flag(_ key: String, default value: Bool) -> Binding<Bool> {
        Binding(get: { draft?.flag(key, default: value) ?? value },
                set: { draft?.setFlag(key, $0) })
    }

    private func member(_ path: WritableKeyPath<AdminUserPolicy, [String]>, _ id: String) -> Binding<Bool> {
        Binding(get: { draft?[keyPath: path].contains(id) ?? false },
                set: { on in
                    guard var list = draft?[keyPath: path] else { return }
                    list.removeAll { $0 == id }
                    if on { list.append(id) }
                    draft?[keyPath: path] = list
                })
    }

    private func value<T>(_ path: WritableKeyPath<AdminUserPolicy, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { draft?[keyPath: path] ?? fallback },
                set: { draft?[keyPath: path] = $0 })
    }

    // MARK: Profile

    @ViewBuilder
    private func profile(_ context: AdminUserEditContext) -> some View {
        let user = context.user
        let selfId = client.ownUserId
        let saved = user.policy
        let current = draft ?? saved
        let canDemote = AdminUserGuard.canDemote(user, in: context.users, selfId: selfId)
        let adminLocked = saved.isAdministrator && !canDemote
        let adminBlockedByDisabled = current.isDisabled && !current.isAdministrator
        let disableRefusal: AdminUserRefusal? = {
            if user.Id == selfId { return .ownAccount("disable") }
            if AdminUserGuard.isLastAdministrator(user, in: context.users) { return .lastAdministrator("disable") }
            if saved.isAdministrator || current.isAdministrator { return .administratorDisabled }
            return nil
        }()
        let notes = [
            adminLocked ? (user.Id == selfId ? AdminUserRefusal.ownAccount("take administrator away from")
                                             : .lastAdministrator("take administrator away from")).errorDescription : nil,
            !current.isDisabled ? disableRefusal?.errorDescription : nil,
            adminBlockedByDisabled ? "A disabled account can't be an administrator. Turn off Disabled and save first." : nil,
        ].compactMap { $0 }

        Section {
            TextField("Name", text: $name)
                .accessibilityIdentifier(TestID.Admin.userName)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        } header: {
            Text("Name")
        } footer: {
            Text("The name they sign in with.")
        }
        Section {
            Toggle(isOn: value(\.isAdministrator, false)) { AdminToggleLabel("Administrator", AdminCopy.administratorNote) }
                .disabled(adminLocked || (adminBlockedByDisabled && !saved.isAdministrator))
                .accessibilityIdentifier(TestID.Admin.userFlag("IsAdministrator"))
            Toggle(isOn: value(\.isDisabled, false)) { AdminToggleLabel("Disabled", AdminCopy.disabledNote) }
                .disabled(disableRefusal != nil && !current.isDisabled)
                .accessibilityIdentifier(TestID.Admin.userFlag("IsDisabled"))
            Toggle(isOn: value(\.isHidden, false)) { AdminToggleLabel("Hidden from the sign-in screen", AdminCopy.hiddenNote) }
                .accessibilityIdentifier(TestID.Admin.userFlag("IsHidden"))
        } header: {
            Text("Account")
        } footer: {
            if !notes.isEmpty {
                Text(notes.joined(separator: " "))
                    .accessibilityIdentifier(TestID.Admin.userGuardNote)
            }
        }
        ForEach(AdminPermission.groups, id: \.title) { group in
            Section(group.title) {
                ForEach(group.permissions) { permission in
                    Toggle(isOn: flag(permission.key, default: permission.defaultValue)) {
                        AdminToggleLabel(permission.title, permission.note)
                    }
                    .accessibilityIdentifier(TestID.Admin.userFlag(permission.key))
                }
            }
        }
        Section {
            Picker("SyncPlay", selection: value(\.syncPlayAccess, .createAndJoin)) {
                ForEach(AdminSyncPlayAccess.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier(TestID.Admin.userSyncPlay)
        } header: {
            Text("SyncPlay")
        } footer: {
            Text(AdminCopy.syncPlayNote)
        }
        Section {
            Toggle(isOn: flag("EnableRemoteAccess", default: true)) {
                AdminToggleLabel("Remote access", AdminCopy.remoteAccessNote)
            }
            .accessibilityIdentifier(TestID.Admin.userFlag("EnableRemoteAccess"))
            Picker(selection: value(\.remoteBitrateLimit, 0)) {
                ForEach(AdminBitrate.options(including: current.remoteBitrateLimit), id: \.self) { Text(AdminBitrate.title($0)).tag($0) }
            } label: {
                AdminToggleLabel("Remote bitrate limit", AdminCopy.bitrateNote)
            }
            .accessibilityIdentifier(TestID.Admin.userBitrate)
            Picker(selection: value(\.loginAttemptsBeforeLockout, 0)) {
                ForEach(AdminLimits.options(AdminLimits.attempts, including: current.loginAttemptsBeforeLockout), id: \.self) {
                    Text(AdminLimits.attemptsTitle($0)).tag($0)
                }
            } label: {
                AdminToggleLabel("Sign-in attempts", AdminCopy.attemptsNote)
            }
            .accessibilityIdentifier(TestID.Admin.userLoginAttempts)
            Picker(selection: value(\.maxActiveSessions, 0)) {
                ForEach(AdminLimits.options(AdminLimits.sessions, including: current.maxActiveSessions), id: \.self) {
                    Text(AdminLimits.sessionsTitle($0)).tag($0)
                }
            } label: {
                AdminToggleLabel("Sessions at once", AdminCopy.sessionsNote)
            }
            .accessibilityIdentifier(TestID.Admin.userSessions)
        } header: {
            Text("Limits")
        }
    }

    // MARK: Access

    @ViewBuilder
    private func access(_ context: AdminUserEditContext) -> some View {
        let current = draft ?? context.user.policy
        Section {
            Toggle("All libraries", isOn: value(\.enableAllFolders, true))
                .accessibilityIdentifier(TestID.Admin.userAllLibraries)
            if !current.enableAllFolders {
                ForEach(context.libraries) { library in
                    Toggle(library.name, isOn: member(\.enabledFolders, library.Id))
                        .accessibilityIdentifier(TestID.Admin.userLibrary(library.Id))
                }
            }
        } header: {
            Text("Libraries")
        } footer: {
            Text(AdminCopy.librariesFooter)
        }
        Section {
            Toggle("All devices", isOn: value(\.enableAllDevices, true))
                .accessibilityIdentifier(TestID.Admin.userAllDevices)
            if !current.enableAllDevices {
                deviceRows(context.user, enabled: current.enabledDevices)
            }
        } header: {
            Text("Devices")
        } footer: {
            Text(AdminCopy.devicesFooter)
        }
        .task(id: current.enableAllDevices) {
            guard !current.enableAllDevices, devices == nil else { return }
            devices = .loading
            devices = await AdminState.load { try await client.adminDevices() } ?? nil
        }
        if !context.channels.isEmpty {
            Section {
                Toggle("All channels", isOn: value(\.enableAllChannels, true))
                    .accessibilityIdentifier(TestID.Admin.userAllChannels)
                if !current.enableAllChannels {
                    ForEach(context.channels) { channel in
                        Toggle(channel.name, isOn: member(\.enabledChannels, channel.Id))
                            .accessibilityIdentifier(TestID.Admin.userChannel(channel.Id))
                    }
                }
            } header: {
                Text("Channels")
            } footer: {
                Text(AdminCopy.channelsFooter)
            }
        }
    }

    @ViewBuilder
    private func deviceRows(_ user: AdminUser, enabled: [String]) -> some View {
        switch devices {
        case .loaded(let all)?:
            let theirs = all.filter { $0.LastUserId == user.Id || enabled.contains($0.Id) }
            let known = Set(all.map(\.Id))
            let shown = everyDevice ? Array(AdminDevice.matching(all, deviceQuery).prefix(100)) : theirs
            if everyDevice {
                TextField("Search devices", text: $deviceQuery)
                    .autocorrectionDisabled()
            }
            ForEach(shown) { device in
                Toggle(isOn: member(\.enabledDevices, device.Id)) {
                    AdminToggleLabel(device.displayName,
                                     [device.LastUserName, device.clientLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                }
                .accessibilityIdentifier(TestID.Admin.userDevice(device.Id))
            }
            // Allowed devices the server no longer lists, so they can be taken off.
            ForEach(enabled.filter { !known.contains($0) }, id: \.self) { id in
                Toggle(id, isOn: member(\.enabledDevices, id))
                    .accessibilityIdentifier(TestID.Admin.userDevice(id))
            }
            if !everyDevice {
                Button("Show Every Device") { everyDevice = true }
            }
        case .failed(let message)?:
            Text(message).foregroundStyle(Theme.danger)
        default:
            ProgressView()
        }
    }

    // MARK: Parental control

    @ViewBuilder
    private func parental(_ context: AdminUserEditContext) -> some View {
        let current = draft ?? context.user.policy
        let choices = AdminRatingChoice.choices(context.ratings, current: current.maxRating)
        Section {
            Picker("Highest rating", selection: value(\.maxRating, nil)) {
                Text("No limit").tag(AdminRatingLimit?.none)
                ForEach(choices) { Text($0.title).tag(Optional($0.limit)) }
            }
            .accessibilityIdentifier(TestID.Admin.userRating)
        } header: {
            Text("Rating")
        } footer: {
            Text(AdminCopy.ratingFooter)
        }
        Section {
            ForEach(AdminUnratedKind.allCases) { kind in
                Toggle(kind.title, isOn: member(\.blockUnratedItems, kind.rawValue))
                    .accessibilityIdentifier(TestID.Admin.userUnrated(kind.rawValue))
            }
        } header: {
            Text("Block Unrated Items")
        } footer: {
            Text(AdminCopy.unratedFooter)
        }
        tags("allowed", title: "Allowed Tags", path: \.allowedTags, footer: AdminCopy.allowedTagsFooter)
        tags("blocked", title: "Blocked Tags", path: \.blockedTags, footer: AdminCopy.blockedTagsFooter)
        Section {
            ForEach(Array(current.accessSchedules.enumerated()), id: \.offset) { index, item in
                Button {
                    scheduleIndex = index
                    schedule = item
                } label: {
                    HStack {
                        Text(item.summary).foregroundStyle(Theme.text)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.textDim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(TestID.Admin.userSchedule(index))
                .swipeActions {
                    Button(role: .destructive) { removeSchedule(at: index) } label: { Label("Delete", systemImage: "trash") }
                }
                .contextMenu {
                    Button(role: .destructive) { removeSchedule(at: index) } label: { Label("Delete", systemImage: "trash") }
                }
            }
            Button {
                scheduleIndex = nil
                schedule = AdminAccessSchedule()
            } label: {
                Label("Add Time", systemImage: "plus")
            }
            .accessibilityIdentifier(TestID.Admin.userScheduleAdd)
        } header: {
            Text("When They Can Watch")
        } footer: {
            Text(AdminCopy.schedulesFooter)
        }
    }

    @ViewBuilder
    private func tags(_ list: String, title: String, path: WritableKeyPath<AdminUserPolicy, [String]>, footer: String) -> some View {
        let tags = draft?[keyPath: path] ?? []
        let typed = Binding(get: { newTag[list] ?? "" }, set: { newTag[list] = $0 })
        Section {
            ForEach(tags, id: \.self) { tag in
                HStack {
                    Text(tag)
                    Spacer()
                    Button {
                        draft?[keyPath: path].removeAll { $0 == tag }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(tag)")
                }
                .accessibilityIdentifier(TestID.Admin.userTag(list, tag))
            }
            HStack {
                TextField("Add a tag", text: typed)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { addTag(list, path: path) }
                    .accessibilityIdentifier(TestID.Admin.userTagField(list))
                Button("Add") { addTag(list, path: path) }
                    .buttonStyle(.borderless)
                    .disabled((newTag[list] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier(TestID.Admin.userTagAdd(list))
            }
        } header: {
            Text(title)
        } footer: {
            Text(footer)
        }
    }

    private func addTag(_ list: String, path: WritableKeyPath<AdminUserPolicy, [String]>) {
        let tag = (newTag[list] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return }
        if !(draft?[keyPath: path].contains(tag) ?? true) { draft?[keyPath: path].append(tag) }
        newTag[list] = ""
    }

    private func saveSchedule(_ item: AdminAccessSchedule) {
        guard var list = draft?.accessSchedules else { return }
        if let index = scheduleIndex, list.indices.contains(index) {
            list[index] = item
        } else {
            list.append(item)
        }
        draft?.accessSchedules = list
    }

    private func removeSchedule(at index: Int) {
        guard var list = draft?.accessSchedules, list.indices.contains(index) else { return }
        list.remove(at: index)
        draft?.accessSchedules = list
    }

    // MARK: Password

    @ViewBuilder
    private func passwordPart(_ context: AdminUserEditContext) -> some View {
        let isYou = context.user.Id == client.ownUserId
        let mismatch = !password.isEmpty && !passwordAgain.isEmpty && password != passwordAgain
        Section {
            SecureField("New password", text: $password)
                .accessibilityIdentifier(TestID.Admin.passwordNew)
            SecureField("New password again", text: $passwordAgain)
                .accessibilityIdentifier(TestID.Admin.passwordAgain)
            Button("Set Password") { setPassword(context.user) }
                .disabled(working || password.isEmpty || password != passwordAgain)
                .accessibilityIdentifier(TestID.Admin.passwordSet)
        } header: {
            Text("New Password")
        } footer: {
            Text(mismatch ? "The two passwords aren't the same." : (isYou ? AdminCopy.ownPasswordFooter : AdminCopy.passwordFooter))
        }
        Section {
            Button("Take Password Away…", role: .destructive) { confirmingReset = true }
                .disabled(working)
                .accessibilityIdentifier(TestID.Admin.passwordReset)
                .confirmationDialog(AdminCopy.resetPasswordQuestion, isPresented: $confirmingReset, titleVisibility: .visible) {
                    Button("Take Password Away", role: .destructive) { resetPassword(context.user) }
                        .accessibilityIdentifier(TestID.Admin.passwordResetConfirm)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(AdminCopy.resetPasswordNote)
                }
        } footer: {
            Text(AdminCopy.resetPasswordNote)
        }
    }

    private func setPassword(_ user: AdminUser) {
        let typed = password
        runPassword("Password set") { try await client.adminSetPassword(typed, for: user.Id) }
    }

    private func resetPassword(_ user: AdminUser) {
        runPassword("Password taken away") { try await client.adminResetPassword(for: user.Id) }
    }

    private func runPassword(_ done: String, _ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        saved = false
        Task {
            defer { working = false }
            do {
                try await work()
                password = ""
                passwordAgain = ""
                saved = true
                app.toast(done, tone: .ok)
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

// MARK: - A time of the access schedule

struct AdminScheduleEditor: View {
    @State var schedule: AdminAccessSchedule
    let isNew: Bool
    var onSave: (AdminAccessSchedule) -> Void
    var onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Days", selection: $schedule.day) {
                        ForEach(AdminAccessSchedule.Day.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier(TestID.Admin.scheduleDay)
                    Picker("From", selection: $schedule.startHour) {
                        ForEach(AdminAccessSchedule.hourChoices.dropLast(), id: \.self) { Text(AdminAccessSchedule.hourText($0)).tag($0) }
                    }
                    .accessibilityIdentifier(TestID.Admin.scheduleStart)
                    Picker("Until", selection: $schedule.endHour) {
                        ForEach(AdminAccessSchedule.hourChoices.dropFirst(), id: \.self) { Text(AdminAccessSchedule.hourText($0)).tag($0) }
                    }
                    .accessibilityIdentifier(TestID.Admin.scheduleEnd)
                } footer: {
                    Text(schedule.isValid ? schedule.summary : "The end has to be after the start.")
                }
                if let onDelete {
                    Section {
                        Button("Delete Time", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                        .accessibilityIdentifier(TestID.Admin.scheduleDelete)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New Time" : "Time")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(schedule)
                        dismiss()
                    }
                    .disabled(!schedule.isValid)
                    .accessibilityIdentifier(TestID.Admin.scheduleSave)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 300)
        #endif
        .testAnchor(TestID.Admin.scheduleEditor)
    }
}
#endif
