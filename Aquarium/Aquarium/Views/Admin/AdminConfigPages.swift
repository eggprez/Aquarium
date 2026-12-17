//  The server dashboard's phase 5 pages: General, Playback, Networking,
//  Branding and Live TV, on an iPhone, an iPad and a Mac.
//
//  Each is the same editor (`AdminConfigEditor`) over a list of fields
//  (`AdminConfigFields`): it loads the server's objects, shows what the
//  person changed, refuses a value the server shouldn't get, and saves each
//  changed object whole with only the changed fields altered. Networking
//  shows every change and what it would do to this app's own connection
//  before anything is sent. Live TV adds its tuners and guide data, which
//  are saved one at a time by the server's own calls, above the fields.

#if !os(tvOS)
import SwiftUI

struct AdminGeneralConfigPage: View {
    var body: some View { AdminConfigEditor(page: .general, groups: AdminConfigFields.general) }
}

struct AdminPlaybackConfigPage: View {
    var body: some View { AdminConfigEditor(page: .playback, groups: AdminConfigFields.playback) }
}

struct AdminNetworkConfigPage: View {
    var body: some View { AdminConfigEditor(page: .networking, groups: AdminConfigFields.network, confirmsSave: true) }
}

struct AdminBrandingConfigPage: View {
    var body: some View { AdminConfigEditor(page: .branding, groups: AdminConfigFields.branding) }
}

struct AdminLiveTVConfigPage: View {
    var body: some View {
        AdminConfigEditor(page: .liveTV, groups: AdminConfigFields.liveTV) { AdminLiveTVSetupSections() }
    }
}

// MARK: - The editor

/// What a configuration page loaded: the objects as the server sent them,
/// and the lists its pickers need.
struct AdminConfigContext {
    var original: AdminConfigSet
    var cultures: [AdminCulture] = []
    var countries: [AdminCountry] = []
    var uiCultures: [AdminLocalizationOption] = []
}

struct AdminConfigEditor<Extra: View>: View {
    let page: AdminPage
    let groups: [AdminConfigGroup]
    var confirmsSave = false
    @ViewBuilder var extra: () -> Extra

    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<AdminConfigContext> = .loading
    @State private var attempt = 0
    @State private var draft: AdminConfigSet?
    /// Bumped when the values change under the fields (loaded, undone,
    /// saved), so a field being typed in starts again from them.
    @State private var revision = 0
    @State private var working = false
    @State private var error: String?
    @State private var saved = false
    @State private var restartNeeded = false
    @State private var showAdvanced = false
    @State private var confirming = false
    @State private var choosingFolder: AdminConfigField?

    private var fields: [AdminConfigField] { groups.flatMap(\.fields) }

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { context in
            Form {
                #if !os(macOS)
                status       // on a Mac, inside the changes row (see there)
                #endif
                if let draft {
                    changesSection(context.original, draft)
                    AdminRestartNeededSection(needed: restartNeeded, message: AdminCopy.configRestartNeeded)
                    extra()
                    ForEach(groups.filter { !$0.advanced }) { group in
                        section(group, context, draft)
                    }
                    if groups.contains(where: \.advanced) {
                        Section {
                            Toggle(isOn: $showAdvanced) { AdminToggleLabel("Show Advanced", AdminCopy.configAdvancedNote) }
                                .accessibilityIdentifier(TestID.Admin.configAdvanced)
                        }
                        if showAdvanced {
                            ForEach(groups.filter(\.advanced)) { group in
                                section(group, context, draft)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .sheet(item: $choosingFolder) { field in
                AdminFolderPicker { path in
                    draft?.setText(field, path)
                    revision += 1
                }
            }
            .sheet(isPresented: $confirming) { confirmSheet(context) }
        }
        .adminPage(page.title, root: TestID.Admin.pageRoot(page.rawValue))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: trySave)
                    .disabled(working || !hasChanges || !problems.isEmpty)
                    .accessibilityValue(saved ? AdminCopy.configSaved : (problems.isEmpty ? "" : "Invalid"))
                    .accessibilityIdentifier(TestID.Admin.configSave)
            }
        }
        .task(id: attempt) { await load() }
        .onChange(of: draft) { _, _ in if hasChanges { saved = false } }
    }

    // MARK: Pieces

    @ViewBuilder
    private var status: some View {
        if let error {
            Section {
                Text(error).foregroundStyle(Theme.danger)
                    .accessibilityIdentifier(TestID.Admin.configError)
            }
        } else if saved {
            Section {
                Label(AdminCopy.saved, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.ok)
            }
        }
    }

    @ViewBuilder
    private func changesSection(_ original: AdminConfigSet, _ draft: AdminConfigSet) -> some View {
        let changes = AdminConfigDiff.changes(fields, from: original, to: draft)
        #if os(macOS)
        // On a Mac the form is a table: a section put in above the field
        // being typed in took the typing away after the first character
        // ("70000" went in as "7", 2026-12-17). So the section stays, one
        // row whose contents change, and the fields below never move.
        Section {
            VStack(alignment: .leading, spacing: 8) {
                if let error {
                    Text(error).foregroundStyle(Theme.danger)
                        .accessibilityIdentifier(TestID.Admin.configError)
                }
                if changes.isEmpty {
                    if saved {
                        Label(AdminCopy.saved, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.ok)
                    } else {
                        Text(AdminCopy.configNoChanges)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(changes) { change in
                        Label(change.sentence, systemImage: change.restart ? "arrow.counterclockwise.circle" : "pencil.circle")
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier(TestID.Admin.configChange(change.id))
                    }
                    Button("Undo Changes", role: .destructive) {
                        self.draft = original
                        revision += 1
                    }
                    .accessibilityIdentifier(TestID.Admin.configUndo)
                }
            }
        } header: {
            Text("Changes").accessibilityIdentifier(TestID.Admin.configChanges)
        } footer: {
            Text(AdminCopy.configChangesFooter)
        }
        #else
        if !changes.isEmpty {
            Section {
                ForEach(changes) { change in
                    Label(change.sentence, systemImage: change.restart ? "arrow.counterclockwise.circle" : "pencil.circle")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(TestID.Admin.configChange(change.id))
                }
                Button("Undo Changes", role: .destructive) {
                    self.draft = original
                    revision += 1
                }
                .accessibilityIdentifier(TestID.Admin.configUndo)
            } header: {
                Text("Changes").accessibilityIdentifier(TestID.Admin.configChanges)
            } footer: {
                Text(AdminCopy.configChangesFooter)
            }
        }
        #endif
    }

    @ViewBuilder
    private func section(_ group: AdminConfigGroup, _ context: AdminConfigContext, _ draft: AdminConfigSet) -> some View {
        let shown = group.fields.filter { $0.isShown(in: draft) }
        if !shown.isEmpty {
            Section {
                ForEach(shown) { field in
                    AdminConfigRow(field: field, set: binding, context: context, problem: problems[field.id]) {
                        choosingFolder = field
                    }
                    .id("\(field.id)#\(revision)")
                }
            } header: {
                Text(group.title)
            } footer: {
                if let footer = group.footer { Text(footer) }
            }
        }
    }

    private var binding: Binding<AdminConfigSet> {
        Binding(get: { draft ?? AdminConfigSet() }, set: { draft = $0 })
    }

    private var hasChanges: Bool {
        guard let original = state.value?.original, let draft else { return false }
        return !AdminConfigDiff.changes(fields, from: original, to: draft).isEmpty
    }

    private var problems: [String: String] {
        guard let original = state.value?.original, let draft else { return [:] }
        return Dictionary(AdminConfigValidation.problems(fields, from: original, to: draft).map { ($0.fieldId, $0.message) },
                          uniquingKeysWith: { a, _ in a })
    }

    // MARK: Networking's check

    private func confirmSheet(_ context: AdminConfigContext) -> some View {
        let draft = self.draft ?? context.original
        let changes = AdminConfigDiff.changes(fields, from: context.original, to: draft)
        let warnings = AdminNetworkImpact.warnings(original: context.original[.network], draft: draft[.network],
                                                   server: client.session?.server ?? "")
        return NavigationStack {
            Form {
                Section {
                    Text(AdminCopy.networkConfirmNote)
                }
                if warnings.isEmpty {
                    Section {
                        Label(AdminCopy.networkNoWarning, systemImage: "checkmark.shield")
                    }
                } else {
                    Section {
                        ForEach(warnings, id: \.self) { warning in
                            Label {
                                Text(warning.text).fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: warning.certain ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(warning.certain ? Theme.danger : Theme.warn)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier(TestID.Admin.configWarning)
                        }
                    } header: {
                        Text(warnings.contains(where: \.certain) ? AdminCopy.networkCutOff : AdminCopy.networkMayCutOff)
                    }
                }
                Section {
                    ForEach(changes) { change in
                        Text(change.sentence)
                    }
                } header: {
                    Text("Changes")
                } footer: {
                    if AdminConfigDiff.needsRestart(changes) { Text(AdminCopy.configRestartNeeded) }
                }
                Section {
                    Button("Save Changes", role: .destructive) {
                        confirming = false
                        save(context.original, draft)
                    }
                    .accessibilityIdentifier(TestID.Admin.configConfirmSave)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(AdminCopy.networkConfirmTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { confirming = false }
                        .accessibilityIdentifier(TestID.Admin.configConfirmCancel)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 460)
        #endif
        .testAnchor(TestID.Admin.configConfirm)
    }

    // MARK: Loading and saving

    private func load() async {
        let kinds = AdminConfigFields.kinds(groups)
        let kindsOfField = Set(fields.map(\.kind))
        let wantsLanguages = kindsOfField.contains(.metadataLanguage) || kindsOfField.contains(.metadataCountry)
        let wantsUI = kindsOfField.contains(.uiCulture)
        let next = await AdminState.load {
            var context = AdminConfigContext(original: try await client.adminConfigs(kinds))
            if wantsLanguages {
                context.cultures = (try? await client.adminCultures()) ?? []
                context.countries = (try? await client.adminCountries()) ?? []
            }
            if wantsUI { context.uiCultures = (try? await client.adminLocalizationOptions()) ?? [] }
            return context
        }
        guard let next else { return }
        state = next
        draft = next.value?.original
        revision += 1
    }

    private func trySave() {
        guard let original = state.value?.original, let draft, problems.isEmpty else { return }
        error = nil
        if confirmsSave {
            confirming = true
        } else {
            save(original, draft)
        }
    }

    private func save(_ original: AdminConfigSet, _ draft: AdminConfigSet) {
        working = true
        error = nil
        let fields = fields
        let changes = AdminConfigDiff.changes(fields, from: original, to: draft)
        Task {
            defer { working = false }
            do {
                try await client.adminCheckFolders(fields, from: original, to: draft)
                let fresh = try await client.adminSaveConfig(fields, from: original, to: draft)
                if case .loaded(var context) = state {
                    context.original = fresh
                    state = .loaded(context)
                }
                self.draft = fresh
                revision += 1
                saved = true
                if AdminConfigDiff.needsRestart(changes) { restartNeeded = true }
            } catch AdminError.notAdministrator {
                state = .notAllowed
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

extension AdminConfigEditor where Extra == EmptyView {
    init(page: AdminPage, groups: [AdminConfigGroup], confirmsSave: Bool = false) {
        self.init(page: page, groups: groups, confirmsSave: confirmsSave) { EmptyView() }
    }
}

// MARK: - A field

struct AdminConfigRow: View {
    let field: AdminConfigField
    @Binding var set: AdminConfigSet
    let context: AdminConfigContext
    let problem: String?
    var choose: () -> Void

    private var id: String { TestID.Admin.configField(field.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            control
            if let problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .accessibilityIdentifier(TestID.Admin.configProblem(field.id))
            }
        }
    }

    @ViewBuilder
    private var label: some View {
        if let note = field.note {
            AdminToggleLabel(field.title, note)
        } else {
            Text(field.title)
        }
    }

    private var text: Binding<String> {
        Binding(get: { set.text(field) }, set: { set.setText(field, $0) })
    }

    @ViewBuilder
    private var control: some View {
        switch field.kind {
        case .flag:
            Toggle(isOn: Binding(get: { set.flag(field) }, set: { set.setFlag(field, $0) })) { label }
                .accessibilityIdentifier(id)
        case .member:
            Toggle(isOn: Binding(get: { set.isMember(field) }, set: { set.setMember(field, $0) })) { label }
                .accessibilityIdentifier(id)
        case .whole, .decimal:
            LabeledContent {
                HStack(spacing: 6) {
                    AdminBufferedField(initial: set.numberText(field), prompt: field.empty, id: id, numeric: true) {
                        set.setNumberText(field, $0)
                    }
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 140)
                    if let unit = field.unit { Text(unit).foregroundStyle(Theme.textDim) }
                }
            } label: { label }
        case .text:
            LabeledContent {
                TextField("", text: text, prompt: Text(field.empty))
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier(id)
                    .plainEntry()
            } label: { label }
        case .secret:
            LabeledContent {
                SecureField("", text: text, prompt: Text("None"))
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier(id)
            } label: { label }
        case .message:
            VStack(alignment: .leading, spacing: 6) {
                label
                TextField("", text: text, prompt: Text(field.empty), axis: .vertical)
                    .lineLimit(2...8)
                    .accessibilityIdentifier(id)
            }
        case .code:
            VStack(alignment: .leading, spacing: 6) {
                label
                TextEditor(text: text)
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 180)
                    .scrollContentBackground(.hidden)
                    .background(Theme.text.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier(id)
                    .plainEntry()
            }
        case .path(let file):
            VStack(alignment: .leading, spacing: 6) {
                label
                HStack {
                    TextField("", text: text, prompt: Text(field.empty))
                        .accessibilityIdentifier(id)
                        .plainEntry()
                    if !file {
                        Button("Choose…", action: choose)
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier(TestID.Admin.configChoose(field.id))
                    }
                }
            }
        case .list:
            VStack(alignment: .leading, spacing: 6) {
                label
                AdminBufferedField(initial: set.list(field).joined(separator: ", "), prompt: "None", id: id, multiline: true) {
                    set.setListText(field, $0)
                }
            }
        case .choice(let options):
            Picker(selection: Binding(get: { set.choice(field) }, set: { set.setChoice(field, $0) })) {
                let current = set.choice(field)
                if !options.contains(where: { $0.value == current }) {
                    Text(current.isEmpty ? field.empty : current).tag(current)
                }
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            } label: { label }
            .accessibilityIdentifier(id)
        case .uiCulture:
            Picker(selection: text) {
                let current = set.text(field)
                if !context.uiCultures.contains(where: { $0.Value == current }) {
                    Text(current.isEmpty ? "Server Default" : current).tag(current)
                }
                ForEach(context.uiCultures) { option in
                    Text(option.Name ?? option.id).tag(option.Value ?? "")
                }
            } label: { label }
            .accessibilityIdentifier(id)
        case .metadataLanguage:
            AdminLanguagePicker(cultures: context.cultures, selection: text)
        case .metadataCountry:
            AdminCountryPicker(countries: context.countries, selection: text)
        }
    }
}

/// A text field that keeps what's typed while it isn't a value yet ("1."
/// on the way to "1.5"), handing every keystroke on. Started again from
/// the value when the row is (`AdminConfigEditor.revision`).
struct AdminBufferedField: View {
    let initial: String
    let prompt: String
    let id: String
    var numeric = false
    var multiline = false
    var commit: (String) -> Void

    @State private var typed: String?

    var body: some View {
        TextField("", text: Binding(get: { typed ?? initial }, set: { typed = $0; commit($0) }),
                  prompt: Text(prompt), axis: multiline ? .vertical : .horizontal)
            .accessibilityIdentifier(id)
            .plainEntry()
            #if os(iOS)
            .keyboardType(numeric ? .numbersAndPunctuation : .default)
            #endif
    }
}

private extension View {
    /// What's typed is an address, a path or code: no corrections.
    func plainEntry() -> some View {
        self
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
    }
}

// MARK: - Live TV: tuners and guide data

struct AdminLiveTVSetupSections: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var config: AdminConfig?
    @State private var loadError: String?
    @State private var attempt = 0
    @State private var addingTuner = false
    @State private var addingProvider = false
    @State private var removingTuner: AdminTunerHost?
    @State private var removingProvider: AdminListingProvider?
    @State private var working = false

    var body: some View {
        Group {
            Section {
                if let config {
                    if config.tuners.isEmpty {
                        Text(AdminCopy.tunersEmpty).foregroundStyle(Theme.textDim)
                    }
                    ForEach(config.tuners) { tuner in
                        row(title: tuner.title, detail: "\(AdminTunerHost.typeName(tuner.type)) · \(tuner.url)",
                            id: TestID.Admin.tuner(tuner.id), removeId: TestID.Admin.tunerRemove(tuner.id)) {
                            removingTuner = tuner
                        }
                    }
                } else if let loadError {
                    Text(loadError).foregroundStyle(Theme.danger)
                } else {
                    ProgressView()
                }
                Button {
                    addingTuner = true
                } label: {
                    Label("Add Tuner", systemImage: "plus")
                }
                .accessibilityIdentifier(TestID.Admin.tunerAdd)
            } header: {
                Text("Tuners")
            } footer: {
                Text(AdminCopy.liveTVTunersFooter)
            }

            Section {
                if let config {
                    if config.listingProviders.isEmpty {
                        Text(AdminCopy.providersEmpty).foregroundStyle(Theme.textDim)
                    }
                    ForEach(config.listingProviders) { provider in
                        row(title: provider.title, detail: provider.detail,
                            id: TestID.Admin.provider(provider.id), removeId: TestID.Admin.providerRemove(provider.id)) {
                            removingProvider = provider
                        }
                    }
                }
                Button {
                    addingProvider = true
                } label: {
                    Label("Add XMLTV Guide", systemImage: "plus")
                }
                .accessibilityIdentifier(TestID.Admin.providerAdd)
                Button(action: refreshGuide) {
                    Label("Refresh Guide Data", systemImage: "arrow.clockwise")
                }
                .disabled(working)
                .accessibilityIdentifier(TestID.Admin.refreshGuide)
            } header: {
                Text("Guide Data")
            } footer: {
                Text(AdminCopy.liveTVProvidersFooter)
            }

            Section {
                Button {
                    if let url = client.adminWebDashboardURL("livetv") { openURL(url) }
                } label: {
                    Label("Open in Web Dashboard", systemImage: "safari")
                }
                .accessibilityIdentifier(TestID.Admin.liveTVWeb)
            } footer: {
                Text(AdminCopy.liveTVWebNote)
            }
        }
        .task(id: attempt) { await load() }
        .sheet(isPresented: $addingTuner) {
            AdminTunerSheet { attempt += 1 }
        }
        .sheet(isPresented: $addingProvider) {
            AdminProviderSheet { attempt += 1 }
        }
        .confirmationDialog(AdminCopy.removeTunerQuestion(removingTuner?.title ?? ""),
                            isPresented: Binding(get: { removingTuner != nil }, set: { if !$0 { removingTuner = nil } }),
                            titleVisibility: .visible, presenting: removingTuner) { tuner in
            Button("Remove \(tuner.title)", role: .destructive) { remove(tuner: tuner) }
                .accessibilityIdentifier(TestID.Admin.tunerRemoveConfirm)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(AdminCopy.removeTunerNote)
        }
        .confirmationDialog(AdminCopy.removeProviderQuestion(removingProvider?.title ?? ""),
                            isPresented: Binding(get: { removingProvider != nil }, set: { if !$0 { removingProvider = nil } }),
                            titleVisibility: .visible, presenting: removingProvider) { provider in
            Button("Remove \(provider.title)", role: .destructive) { remove(provider: provider) }
                .accessibilityIdentifier(TestID.Admin.providerRemoveConfirm)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(AdminCopy.removeProviderNote)
        }
    }

    private func row(title: String, detail: String, id: String, removeId: String, remove: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(Theme.textDim).lineLimit(2).truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(id)
            Spacer()
            Button(role: .destructive, action: remove) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(working)
            .accessibilityLabel("Remove \(title)")
            .accessibilityIdentifier(removeId)
        }
    }

    private func load() async {
        do {
            config = try await client.adminConfig(.livetv)
            loadError = nil
        } catch is CancellationError {
        } catch {
            loadError = AdminCopy.failure(error)
        }
    }

    private func remove(tuner: AdminTunerHost) {
        working = true
        Task {
            defer { working = false }
            do {
                try await client.adminRemoveTuner(tuner)
                attempt += 1
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    private func remove(provider: AdminListingProvider) {
        working = true
        Task {
            defer { working = false }
            do {
                try await client.adminRemoveListingProvider(provider)
                attempt += 1
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }

    private func refreshGuide() {
        working = true
        Task {
            defer { working = false }
            do {
                try await client.adminRefreshGuide()
                app.toast(AdminCopy.guideRefreshStarted)
            } catch {
                app.toast(AdminCopy.failure(error), tone: .error)
            }
        }
    }
}

private struct AdminTunerSheet: View {
    var added: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var draft = AdminTunerDraft()
    @State private var types: [AdminTunerType] = []
    @State private var found: [AdminTunerHost]?
    @State private var discovering = false
    @State private var working = false
    @State private var error: String?
    @State private var countText = "0"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $draft.type) {
                        if !types.contains(where: { $0.Id == draft.type }) {
                            Text(AdminTunerHost.typeName(draft.type)).tag(draft.type)
                        }
                        ForEach(types) { type in
                            Text(AdminTunerHost.typeName(type.Id)).tag(type.Id)
                        }
                    }
                    .accessibilityIdentifier(TestID.Admin.tunerType)
                    TextField("", text: $draft.url, prompt: Text(draft.type == "m3u" ? "File or URL of the playlist" : "Tuner address"))
                        .accessibilityIdentifier(TestID.Admin.tunerAddress)
                        .plainEntry()
                    TextField("", text: $draft.name, prompt: Text("Name (optional)"))
                        .accessibilityIdentifier(TestID.Admin.tunerName)
                    LabeledContent("Streams at Once") {
                        TextField("", text: $countText, prompt: Text("0"))
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 80)
                            .accessibilityIdentifier(TestID.Admin.tunerCount)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }
                } footer: {
                    Text(AdminCopy.tunerSheetFooter)
                }
                Section {
                    Toggle("Favourite Channels Only", isOn: $draft.favoritesOnly)
                    Toggle("Hardware Transcoding", isOn: $draft.hardwareTranscoding)
                    Toggle("Share Streams", isOn: $draft.streamSharing)
                }
                Section {
                    Button {
                        discover()
                    } label: {
                        HStack {
                            Label("Find Tuners", systemImage: "dot.radiowaves.left.and.right")
                            if discovering { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(discovering)
                    .accessibilityIdentifier(TestID.Admin.tunerDiscover)
                    if let found {
                        if found.isEmpty {
                            Text(AdminCopy.discoverNone).foregroundStyle(Theme.textDim)
                        }
                        ForEach(found, id: \.url) { tuner in
                            Button {
                                draft = AdminTunerDraft(found: tuner)
                                countText = String(draft.tunerCount)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(tuner.title)
                                    Text(tuner.url).font(.caption).foregroundStyle(Theme.textDim)
                                }
                            }
                            .accessibilityIdentifier(TestID.Admin.tunerFound(tuner.url))
                        }
                    }
                } footer: {
                    Text(AdminCopy.discoverNote)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.tunerError)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Tuner")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(working || draft.url.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier(TestID.Admin.tunerCreate)
                }
            }
            .task { types = (try? await client.adminTunerTypes()) ?? [] }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 480)
        #endif
        .testAnchor(TestID.Admin.tunerSheet)
    }

    private func discover() {
        discovering = true
        Task {
            defer { discovering = false }
            do {
                found = try await client.adminDiscoverTuners()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }

    private func add() {
        var draft = draft
        guard let count = Int(countText.trimmingCharacters(in: .whitespaces)) else {
            error = AdminConfigRefusal.badTunerCount.errorDescription
            return
        }
        draft.tunerCount = count
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await client.adminAddTuner(draft)
                added()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

private struct AdminProviderSheet: View {
    var added: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("", text: $path, prompt: Text("/path/to/guide.xml or https://…"), axis: .vertical)
                        .accessibilityIdentifier(TestID.Admin.providerPath)
                        .plainEntry()
                } footer: {
                    Text(AdminCopy.providerSheetFooter)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.providerError)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add XMLTV Guide")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(working || path.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier(TestID.Admin.providerCreate)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 240)
        #endif
        .testAnchor(TestID.Admin.providerSheet)
    }

    private func add() {
        working = true
        error = nil
        let path = path
        Task {
            defer { working = false }
            do {
                try await client.adminAddXmltv(path)
                added()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}
#endif
