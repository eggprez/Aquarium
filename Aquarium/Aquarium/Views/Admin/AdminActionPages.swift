//  The server dashboard's everyday actions (phase 2) on an iPhone, an iPad
//  and a Mac: session controls, Scheduled Tasks and a task's triggers, a
//  library scan, restart and shut down on the Overview, and Devices.
//
//  Anything that can't be taken back asks first: stopping someone's
//  playback, restarting or shutting down the server (naming it), deleting a
//  device. The device this app is using can't be deleted.

#if !os(tvOS)
import SwiftUI

// MARK: - Session controls

/// Message, pause or resume, and stop, for a session that takes commands.
struct AdminSessionControls: View {
    let session: AdminSession
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var composing = false
    @State private var message = ""
    @State private var confirmingStop = false
    @State private var sending = false
    /// Asked for once a command has gone, so the row catches up at once.
    var changed: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            if session.canMessage {
                Button {
                    message = ""
                    composing = true
                } label: {
                    Label("Message", systemImage: "text.bubble")
                }
                .accessibilityIdentifier(TestID.Admin.sessionMessage(session.Id))
            }
            if session.canControlPlayback {
                let command = session.pauseCommand
                Button {
                    send(command)
                } label: {
                    Label(command == .pause ? "Pause" : "Resume", systemImage: command == .pause ? "pause.fill" : "play.fill")
                }
                .accessibilityIdentifier(TestID.Admin.sessionPause(session.Id))
                Button(role: .destructive) {
                    confirmingStop = true
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .accessibilityIdentifier(TestID.Admin.sessionStop(session.Id))
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(sending)
        .alert("Message \(session.who)", isPresented: $composing) {
            TextField("Message", text: $message)
                .accessibilityIdentifier(TestID.Admin.messageField)
            Button("Send") { sendMessage() }
                .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier(TestID.Admin.messageSend)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Shown on \(session.DeviceName ?? "their screen") for ten seconds.")
        }
        .confirmationDialog(AdminCopy.stopQuestion(session), isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("Stop Playback", role: .destructive) { send(.stop) }
                .accessibilityIdentifier(TestID.Admin.sessionStopConfirm)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AdminCopy.stopNote)
        }
    }

    private func send(_ command: AdminPlayCommand) {
        sending = true
        Task {
            defer { sending = false }
            do {
                try await client.adminPlayback(command, session: session.Id)
                changed()
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    private func sendMessage() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await client.adminSendMessage(to: session.Id, header: AdminCopy.messageHeader(client), text: text)
                app.toast("Message sent to \(session.who)", tone: .ok)
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }
}

// MARK: - Overview actions

/// Scan, restart and shut down, as a section of the Overview.
struct AdminServerActions: View {
    let info: AdminSystemInfo
    /// The Overview reloads after a restart.
    var reload: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var scan: AdminTask?
    @State private var scanAsked = false
    @State private var confirmingRestart = false
    @State private var confirmingShutdown = false
    @State private var working = false

    private var name: String { info.ServerName?.isEmpty == false ? info.ServerName! : "the server" }

    var body: some View {
        Section {
            Button {
                startScan()
            } label: {
                HStack {
                    Label(scanRunning ? "Scanning Libraries…" : "Scan All Libraries", systemImage: "arrow.clockwise")
                    Spacer()
                    if let scan, scan.state != .idle {
                        Text(scan.statusLine).foregroundStyle(Theme.textDim)
                    }
                }
            }
            .disabled(scanRunning || working)
            .accessibilityIdentifier(TestID.Admin.overviewScan)
            if let scan {
                if let progress = scan.progress {
                    ProgressView(value: progress)
                        .accessibilityIdentifier(TestID.Admin.overviewScanProgress)
                }
                LabeledContent("Last scan") {
                    Text(scan.statusLine)
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Admin.overviewScanStatus)
                }
            }
            Button {
                confirmingRestart = true
            } label: {
                Label("Restart Server…", systemImage: "arrow.counterclockwise.circle")
            }
            .disabled(working || client.isWaitingOutRestart)
            .accessibilityIdentifier(TestID.Admin.overviewRestart)
            Button(role: .destructive) {
                confirmingShutdown = true
            } label: {
                Label("Shut Down Server…", systemImage: "power")
                    .foregroundStyle(Theme.danger)
            }
            .disabled(working || client.isWaitingOutRestart)
            .accessibilityIdentifier(TestID.Admin.overviewShutdown)
        } header: {
            Text("Actions")
        } footer: {
            Text(AdminCopy.actionsFooter)
        }
        .confirmationDialog(AdminCopy.restartQuestion(name), isPresented: $confirmingRestart, titleVisibility: .visible) {
            Button("Restart \(name)", role: .destructive) { power(restart: true) }
                .accessibilityIdentifier(TestID.Admin.restartConfirm)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AdminCopy.restartNote)
        }
        .confirmationDialog(AdminCopy.shutdownQuestion(name), isPresented: $confirmingShutdown, titleVisibility: .visible) {
            Button("Shut Down \(name)", role: .destructive) { power(restart: false) }
                .accessibilityIdentifier(TestID.Admin.shutdownConfirm)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AdminCopy.shutdownNote)
        }
        // The scan task's state: every second while it runs, every ten
        // otherwise (someone else may start one).
        .task {
            while !Task.isCancelled {
                if let task = try? await client.adminLibraryScanTask() { scan = task }
                try? await Task.sleep(for: scanRunning || scanAsked ? .seconds(1) : .seconds(10))
                if scan?.state == .idle { scanAsked = false }
            }
        }
    }

    private var scanRunning: Bool { scan.map { $0.state != .idle } ?? false }

    private func startScan() {
        working = true
        Task {
            defer { working = false }
            do {
                try await client.adminScanLibraries()
                scanAsked = true
                if let task = try? await client.adminLibraryScanTask() { scan = task }
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    private func power(restart: Bool) {
        working = true
        Task {
            defer { working = false }
            do {
                if restart {
                    try await client.adminRestart(name: name)
                } else {
                    try await client.adminShutdown(name: name)
                }
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }
}

/// What the app has done to this server's power, above the Overview's facts.
struct AdminPowerBanner: View {
    let power: ServerPower
    var dismiss: () -> Void

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                switch power {
                case .restarting:
                    ProgressView()
                case .restarted:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                case .restartTimedOut:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
                case .shutDown:
                    Image(systemName: "power").foregroundStyle(Theme.danger)
                }
                Text(power.sentence)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !power.isRestarting {
                    Button("OK", action: dismiss)
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier(TestID.Admin.powerDismiss)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(TestID.Admin.powerBanner)
        }
    }
}

// MARK: - Scheduled tasks

struct AdminTasksPage: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<[AdminTask]> = .loading
    @State private var attempt = 0
    @State private var busy: Set<String> = []

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { tasks in
            List {
                if tasks.isEmpty {
                    Text(AdminCopy.tasksEmpty).foregroundStyle(Theme.textDim)
                        .testAnchor(TestID.Admin.tasksEmpty)
                }
                ForEach(AdminTask.grouped(tasks), id: \.category) { group in
                    Section(group.category) {
                        ForEach(group.tasks) { task in
                            NavigationLink(value: Route.settings(.adminTask(task.Id))) {
                                AdminTaskRow(task: task)
                            }
                            .accessibilityIdentifier(TestID.Admin.task(task.Key ?? task.Id))
                            .swipeActions(edge: .trailing) { runStop(task) }
                            .contextMenu { runStop(task) }
                        }
                    }
                }
            }
            .refreshable { await load() }
        }
        .adminPage(AdminPage.tasks.title, root: TestID.Admin.pageRoot(AdminPage.tasks.rawValue))
        .task(id: attempt) {
            // Every second while a task runs, so its bar moves; every five
            // otherwise.
            while !Task.isCancelled {
                await load()
                if state.isNotAllowed { return }
                let running = state.value?.contains { $0.state != .idle } ?? false
                try? await Task.sleep(for: running ? .seconds(1) : .seconds(5))
            }
        }
    }

    @ViewBuilder
    private func runStop(_ task: AdminTask) -> some View {
        if task.state == .idle {
            Button {
                act(task) { try await client.adminRunTask(task.Id) }
            } label: { Label("Run", systemImage: "play.fill") }
            .tint(Theme.ok)
        } else {
            Button {
                act(task) { try await client.adminStopTask(task.Id) }
            } label: { Label("Stop", systemImage: "stop.fill") }
            .tint(Theme.danger)
        }
    }

    private func act(_ task: AdminTask, _ work: @escaping () async throws -> Void) {
        busy.insert(task.Id)
        Task {
            defer { busy.remove(task.Id) }
            do {
                try await work()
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

private struct AdminTaskRow: View {
    let task: AdminTask

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.name)
            HStack(spacing: 6) {
                if task.state == .idle, let last = task.LastExecutionResult {
                    Circle().fill(Self.colour(last.status.tone)).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
                Text(task.statusLine)
                    .font(.caption)
                    .foregroundStyle(task.state == .idle ? Theme.textDim : Theme.accent)
            }
            if let progress = task.progress {
                ProgressView(value: progress)
            } else if task.state != .idle {
                ProgressView(value: 0)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    static func colour(_ tone: StatusPill.Tone) -> Color {
        switch tone {
        case .ok: Theme.ok
        case .warn: Theme.warn
        case .bad: Theme.danger
        case .neutral: Theme.textDim
        }
    }
}

/// One task: what it does, where it stands, run and stop, and its triggers.
struct AdminTaskPage: View {
    let taskId: String

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<AdminTask> = .loading
    @State private var attempt = 0
    @State private var working = false
    @State private var editing: AdminTriggerDraft?
    @State private var editingIndex: Int?

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { task in
            Form {
                if let about = task.Description, !about.isEmpty {
                    Section { Text(about).foregroundStyle(Theme.textDim) }
                }
                Section("Status") {
                    LabeledContent("State") {
                        Text(task.statusLine)
                            .foregroundStyle(task.state == .idle ? Theme.textDim : Theme.accent)
                            .accessibilityIdentifier(TestID.Admin.taskStatus)
                    }
                    if task.state != .idle {
                        ProgressView(value: task.progress ?? 0)
                            .accessibilityIdentifier(TestID.Admin.taskProgress)
                    }
                    if let last = task.LastExecutionResult {
                        LabeledContent("Last run", value: AdminDates.full(last.ended))
                        if let duration = last.duration {
                            LabeledContent("Took", value: Self.durationText(duration))
                        }
                        if let error = last.ErrorMessage, !error.isEmpty {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(Theme.danger)
                                .textSelection(.enabled)
                        }
                    }
                    if task.state == .idle {
                        Button {
                            act { try await client.adminRunTask(task.Id) }
                        } label: {
                            Label("Run Now", systemImage: "play.fill")
                        }
                        .disabled(working)
                        .accessibilityIdentifier(TestID.Admin.taskRun)
                    } else {
                        Button(role: .destructive) {
                            act { try await client.adminStopTask(task.Id) }
                        } label: {
                            Label(task.state == .cancelling ? "Stopping…" : "Stop", systemImage: "stop.fill")
                        }
                        .disabled(working || task.state == .cancelling)
                        .accessibilityIdentifier(TestID.Admin.taskStop)
                    }
                }
                Section {
                    let triggers = task.Triggers ?? []
                    if triggers.isEmpty {
                        Text("No triggers: this task only runs when started by hand.")
                            .foregroundStyle(Theme.textDim)
                            .accessibilityIdentifier(TestID.Admin.taskNoTriggers)
                    }
                    ForEach(Array(triggers.enumerated()), id: \.offset) { index, trigger in
                        let draft = AdminTriggerDraft(trigger: trigger)
                        Button {
                            editingIndex = index
                            editing = draft
                        } label: {
                            HStack {
                                Text(draft.summary).foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.textDim)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(TestID.Admin.taskTrigger(index))
                        .swipeActions {
                            Button(role: .destructive) { remove(at: index, from: task) } label: { Label("Delete", systemImage: "trash") }
                        }
                        .contextMenu {
                            Button(role: .destructive) { remove(at: index, from: task) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                    Button {
                        editingIndex = nil
                        editing = AdminTriggerDraft(kind: .daily)
                    } label: {
                        Label("Add Trigger", systemImage: "plus")
                    }
                    .disabled(working)
                    .accessibilityIdentifier(TestID.Admin.taskAddTrigger)
                } header: {
                    Text("Triggers")
                } footer: {
                    Text(AdminCopy.triggersFooter)
                }
            }
            .formStyle(.grouped)
            .refreshable { await load() }
            .sheet(item: $editing) { draft in
                AdminTriggerEditor(draft: draft, isNew: editingIndex == nil,
                                   onSave: { saved in save(saved, at: editingIndex, in: task) },
                                   onDelete: editingIndex.map { index in { remove(at: index, from: task) } })
            }
        }
        .adminPage(state.value?.name ?? AdminPage.tasks.title, root: TestID.Admin.taskRoot)
        .task(id: attempt) {
            while !Task.isCancelled {
                await load()
                if state.isNotAllowed { return }
                try? await Task.sleep(for: state.value?.state == .idle ? .seconds(5) : .seconds(1))
            }
        }
    }

    private func load() async {
        let id = taskId
        if let next = await AdminState.load(keeping: state, { try await client.adminTask(id) }) { state = next }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        working = true
        Task {
            defer { working = false }
            do {
                try await work()
                await load()
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    private func save(_ draft: AdminTriggerDraft, at index: Int?, in task: AdminTask) {
        var triggers = task.Triggers ?? []
        if let index, triggers.indices.contains(index) {
            triggers[index] = draft.trigger
        } else {
            triggers.append(draft.trigger)
        }
        let list = triggers
        act { try await client.adminSetTriggers(list, task: task.Id) }
    }

    private func remove(at index: Int, from task: AdminTask) {
        var triggers = task.Triggers ?? []
        guard triggers.indices.contains(index) else { return }
        triggers.remove(at: index)
        let list = triggers
        act { try await client.adminSetTriggers(list, task: task.Id) }
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return "Under a second" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
    }
}

/// One trigger, new or changed: its kind and the values that kind takes.
struct AdminTriggerEditor: View {
    @State var draft: AdminTriggerDraft
    let isNew: Bool
    let onSave: (AdminTriggerDraft) -> Void
    let onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Runs", selection: $draft.kind) {
                        ForEach(AdminTriggerDraft.Kind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .accessibilityIdentifier(TestID.Admin.triggerKind)
                    if draft.kind == .weekly {
                        Picker("Day", selection: $draft.weekday) {
                            ForEach(1...7, id: \.self) { day in
                                Text(AdminTriggerDraft.dayNames[day - 1]).tag(day)
                            }
                        }
                        .accessibilityIdentifier(TestID.Admin.triggerDay)
                    }
                    if draft.kind == .daily || draft.kind == .weekly {
                        Picker("Time", selection: $draft.minuteOfDay) {
                            ForEach(Self.times(including: draft.minuteOfDay), id: \.self) { minute in
                                Text(AdminTriggerDraft.timeText(minute)).tag(minute)
                            }
                        }
                        .accessibilityIdentifier(TestID.Admin.triggerTime)
                    }
                    if draft.kind == .interval {
                        Picker("Every", selection: $draft.intervalMinutes) {
                            ForEach(Self.intervals(including: draft.intervalMinutes), id: \.self) { minutes in
                                Text(AdminTriggerDraft.intervalText(minutes).capitalizedFirst).tag(minutes)
                            }
                        }
                        .accessibilityIdentifier(TestID.Admin.triggerInterval)
                    }
                    Picker("Time limit", selection: $draft.limitHours) {
                        ForEach(Self.limits(including: draft.limitHours), id: \.self) { hours in
                            Text(hours.map { AdminTriggerDraft.hoursText($0) } ?? "None").tag(hours)
                        }
                    }
                    .accessibilityIdentifier(TestID.Admin.triggerLimit)
                } footer: {
                    Text(draft.summary)
                        .accessibilityIdentifier(TestID.Admin.triggerSummary)
                }
                if let onDelete, !isNew {
                    Section {
                        Button("Delete Trigger", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                        .accessibilityIdentifier(TestID.Admin.triggerDelete)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New Trigger" : "Trigger")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save") {
                        onSave(draft)
                        dismiss()
                    }
                    .accessibilityIdentifier(TestID.Admin.triggerSave)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
        .testAnchor(TestID.Admin.triggerEditor)
    }

    /// The offered values, plus the one the server holds if it isn't one of
    /// them, so an odd value set elsewhere is shown rather than lost.
    static func times(including value: Int) -> [Int] {
        AdminTriggerDraft.timeChoices.contains(value) ? AdminTriggerDraft.timeChoices : (AdminTriggerDraft.timeChoices + [value]).sorted()
    }

    static func intervals(including value: Int) -> [Int] {
        AdminTriggerDraft.intervalChoices.contains(value) ? AdminTriggerDraft.intervalChoices : (AdminTriggerDraft.intervalChoices + [value]).sorted()
    }

    static func limits(including value: Double?) -> [Double?] {
        AdminTriggerDraft.limitChoices.contains(value) ? AdminTriggerDraft.limitChoices : AdminTriggerDraft.limitChoices + [value]
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Devices

struct AdminDevicesPage: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<[AdminDevice]> = .loading
    @State private var attempt = 0
    @State private var query = ""
    @State private var shown = Self.pageSize
    @State private var selected: AdminDevice?

    /// Rows drawn at a time: a busy server knows thousands of devices.
    static let pageSize = 100

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { devices in
            let matching = AdminDevice.matching(devices, query)
            List {
                Section {
                    if matching.isEmpty {
                        Text(query.isEmpty ? AdminCopy.devicesEmpty : "No devices match.")
                            .foregroundStyle(Theme.textDim)
                            .testAnchor(TestID.Admin.devicesEmpty)
                    }
                    ForEach(matching.prefix(shown)) { device in
                        Button {
                            selected = device
                        } label: {
                            AdminDeviceRow(device: device, isThisDevice: device.Id == client.ownDeviceId)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(TestID.Admin.device(device.Id))
                    }
                    if matching.count > shown {
                        Button {
                            shown += Self.pageSize
                        } label: {
                            HStack {
                                Text("Show More")
                                Spacer()
                                Text("\(min(shown, matching.count).formatted()) of \(matching.count.formatted())")
                                    .foregroundStyle(Theme.textDim)
                            }
                        }
                        .accessibilityIdentifier(TestID.Admin.devicesMore)
                    }
                } footer: {
                    Text(AdminCopy.devicesFooter(devices.count))
                }
            }
            .refreshable { await load() }
        }
        .searchable(text: $query, prompt: "Name, user or app")
        .onChange(of: query) { shown = Self.pageSize }
        .adminPage(AdminPage.devices.title, root: TestID.Admin.pageRoot(AdminPage.devices.rawValue))
        .task(id: attempt) { await load() }
        .sheet(item: $selected) { device in
            AdminDeviceSheet(device: device, isThisDevice: device.Id == client.ownDeviceId) {
                Task { await load() }
            }
        }
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminDevices() }) { state = next }
    }
}

private struct AdminDeviceRow: View {
    let device: AdminDevice
    let isThisDevice: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(device.displayName).foregroundStyle(Theme.text)
                    if isThisDevice {
                        StatusPill(text: "This device", tone: .ok)
                            .accessibilityIdentifier(TestID.Admin.deviceThis)
                    }
                }
                if device.hasCustomName, let original = device.Name {
                    Text(original).font(.caption).foregroundStyle(Theme.textDim)
                }
                Text([device.LastUserName, device.clientLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 8)
            Text(AdminDates.relative(device.lastSeen))
                .font(.caption).foregroundStyle(Theme.textDim)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A device: its facts, a name of the administrator's own, and Delete.
struct AdminDeviceSheet: View {
    let device: AdminDevice
    let isThisDevice: Bool
    var changed: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var working = false
    @State private var error: String?
    @State private var confirmingDelete = false

    init(device: AdminDevice, isThisDevice: Bool, changed: @escaping () -> Void) {
        self.device = device
        self.isThisDevice = isThisDevice
        self.changed = changed
        _name = State(initialValue: device.CustomName ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(device.Name ?? "Name", text: $name)
                        .accessibilityIdentifier(TestID.Admin.deviceName)
                        #if os(iOS)
                        .textInputAutocapitalization(.words)
                        #endif
                        .onSubmit(save)
                } header: {
                    Text("Name")
                } footer: {
                    Text("Shown here and in Active Sessions. Leave it empty for the device's own name, \(device.Name ?? "as it reports it").")
                }
                Section {
                    if let user = device.LastUserName { LabeledContent("Last user", value: user) }
                    if !device.clientLine.isEmpty { LabeledContent("App", value: device.clientLine) }
                    LabeledContent("Last seen", value: AdminDates.full(device.lastSeen))
                    LabeledContent("ID") {
                        Text(device.Id).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
                Section {
                    Button("Delete Device…", role: .destructive) { confirmingDelete = true }
                        .disabled(isThisDevice || working)
                        .accessibilityIdentifier(TestID.Admin.deviceDelete)
                } footer: {
                    Text(isThisDevice ? AdminActionError.ownDevice.errorDescription ?? "" : AdminCopy.deleteDeviceNote)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(device.displayName)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier(TestID.Admin.deviceCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(working || name == (device.CustomName ?? ""))
                        .accessibilityIdentifier(TestID.Admin.deviceSave)
                }
            }
            .confirmationDialog(AdminCopy.deleteDeviceQuestion(device.displayName), isPresented: $confirmingDelete,
                                titleVisibility: .visible) {
                Button("Delete \(device.displayName)", role: .destructive, action: delete)
                    .accessibilityIdentifier(TestID.Admin.deviceDeleteConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.deleteDeviceNote)
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
        .testAnchor(TestID.Admin.deviceSheet)
    }

    private func save() {
        run { try await client.adminRenameDevice(device.Id, to: name) }
    }

    private func delete() {
        run { try await client.adminDeleteDevice(device.Id) }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await work()
                changed()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}
#endif
