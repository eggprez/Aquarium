//  The server dashboard's libraries (phase 4) on an iPhone, an iPad and a Mac.
//
//  Libraries lists them with their kind, folders and counts, and Add Library.
//  A library's page renames it, adds and removes folders (chosen from the
//  server's own drives with `AdminFolderPicker`, never this device's files),
//  scans it or fetches its metadata again, links to its options and removes
//  it once its name has been typed. The options page sends the whole options
//  object back with only the changes made (`AdminLibraryOptions`).
//
//  An Apple TV has none of this (see `AdminPage.groups`).

#if !os(tvOS)
import SwiftUI

// MARK: - The list

struct AdminLibrariesPage: View {
    @Environment(JellyfinClient.self) private var client
    @State private var state: AdminState<[AdminVirtualFolder]> = .loading
    @State private var attempt = 0
    @State private var adding = false
    @State private var appeared = false

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { libraries in
            List {
                Section {
                    Button {
                        adding = true
                    } label: {
                        Label("Add Library", systemImage: "plus.rectangle.on.folder")
                    }
                    .accessibilityIdentifier(TestID.Admin.libraryAdd)
                }
                Section {
                    if libraries.isEmpty {
                        Text(AdminCopy.librariesEmpty).foregroundStyle(Theme.textDim)
                    }
                    ForEach(libraries) { library in
                        NavigationLink(value: Route.settings(.adminLibrary(library.Name))) {
                            AdminLibraryRow(library: library)
                        }
                        .accessibilityIdentifier(TestID.Admin.library(library.Name))
                    }
                } footer: {
                    Text(AdminCopy.libraryListFooter)
                }
            }
            .refreshable { await load() }
        }
        .adminPage(AdminPage.libraries.title, root: TestID.Admin.pageRoot(AdminPage.libraries.rawValue))
        .task(id: attempt) { await load() }
        .onAppear {
            if appeared { Task { await load() } }
            appeared = true
        }
        .sheet(isPresented: $adding) {
            AdminNewLibrarySheet(libraries: state.value ?? []) {
                Task { await load() }
            }
        }
    }

    private func load() async {
        if let next = await AdminState.load(keeping: state, { try await client.adminVirtualFolders() }) { state = next }
    }
}

/// A library's kind, name, folders and what it holds.
private struct AdminLibraryRow: View {
    let library: AdminVirtualFolder
    @Environment(JellyfinClient.self) private var client
    @State private var counts: [String]?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: library.type.symbol)
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(library.Name).foregroundStyle(library.options.isEnabled ? Theme.text : Theme.textDim)
                    if !library.options.isEnabled { StatusPill(text: "Off", tone: .neutral) }
                }
                Text(subtitle).font(.caption).foregroundStyle(Theme.textDim)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .task(id: library) { counts = await client.adminLibraryCounts(library) }
    }

    private var subtitle: String {
        var parts = [library.type.title]
        let n = library.Locations.count
        parts.append("\(n) \(n == 1 ? "folder" : "folders")")
        parts += counts ?? []
        return parts.joined(separator: " · ")
    }
}

// MARK: - Adding a library

struct AdminNewLibrarySheet: View {
    let libraries: [AdminVirtualFolder]
    var created: () -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var type: AdminLibraryType = .movies
    @State private var name = ""
    @State private var folders: [String] = []
    @State private var picking = false
    @State private var realtime = true
    @State private var chapterImages = false
    @State private var trickplay = false
    @State private var language = ""
    @State private var country = ""
    @State private var cultures: [AdminCulture] = []
    @State private var countries: [AdminCountry] = []
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $type) {
                        ForEach(AdminLibraryType.creatable) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .accessibilityIdentifier(TestID.Admin.newLibraryType)
                    TextField("Name", text: $name)
                        .accessibilityIdentifier(TestID.Admin.newLibraryName)
                        .autocorrectionDisabled()
                }
                Section {
                    ForEach(folders, id: \.self) { folder in
                        HStack {
                            Text(folder).font(.callout).lineLimit(2).truncationMode(.middle)
                            Spacer()
                            Button {
                                folders.removeAll { $0 == folder }
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(folder)")
                        }
                        .accessibilityIdentifier(TestID.Admin.newLibraryFolder(folder))
                    }
                    Button {
                        picking = true
                    } label: {
                        Label("Add Folder…", systemImage: "folder.badge.plus")
                    }
                    .accessibilityIdentifier(TestID.Admin.newLibraryAddFolder)
                } header: {
                    Text("Folders")
                } footer: {
                    Text(AdminCopy.newLibraryFoldersFooter)
                }
                Section {
                    AdminLanguagePicker(cultures: cultures, selection: $language)
                    AdminCountryPicker(countries: countries, selection: $country)
                    Toggle(isOn: $realtime) { AdminToggleLabel("Real-Time Monitoring", AdminCopy.realtimeNote) }
                        .accessibilityIdentifier(TestID.Admin.newLibraryOption("EnableRealtimeMonitor"))
                    Toggle(isOn: $chapterImages) { AdminToggleLabel("Chapter Images", AdminCopy.chapterImagesNote) }
                        .accessibilityIdentifier(TestID.Admin.newLibraryOption("EnableChapterImageExtraction"))
                    Toggle(isOn: $trickplay) { AdminToggleLabel("Trickplay Images", AdminCopy.trickplayNote) }
                        .accessibilityIdentifier(TestID.Admin.newLibraryOption("EnableTrickplayImageExtraction"))
                } header: {
                    Text("Options")
                } footer: {
                    Text(AdminCopy.newLibraryOptionsFooter)
                }
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.newLibraryError)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Library")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier(TestID.Admin.newLibraryCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Create", action: create)
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || folders.isEmpty)
                            .accessibilityIdentifier(TestID.Admin.newLibraryCreate)
                    }
                }
            }
            .sheet(isPresented: $picking) {
                AdminFolderPicker { path in
                    if !folders.contains(where: { AdminServerGuard.normal($0) == AdminServerGuard.normal(path) }) {
                        folders.append(path)
                    }
                }
            }
            .task {
                cultures = (try? await client.adminCultures()) ?? []
                countries = (try? await client.adminCountries()) ?? []
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
        .testAnchor(TestID.Admin.newLibrarySheet)
    }

    private func create() {
        if let refusal = AdminServerGuard.libraryNameRefusal(name, in: libraries) {
            error = refusal.errorDescription
            return
        }
        working = true
        error = nil
        let (name, type, folders) = (name, type, folders)
        let (language, country, realtime, chapterImages, trickplay) = (language, country, realtime, chapterImages, trickplay)
        Task {
            defer { working = false }
            do {
                let available = try await client.adminAvailableOptions(for: type, isNew: true)
                let options = AdminLibraryOptions.newLibrary(
                    available: available, folders: folders, language: language, country: country,
                    realtime: realtime, chapterImages: chapterImages, trickplay: trickplay)
                try await client.adminCreateLibrary(name: name, type: type, folders: folders, options: options, among: libraries)
                created()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

/// The preferred metadata language: two-letter codes, or the server's own.
struct AdminLanguagePicker: View {
    let cultures: [AdminCulture]
    @Binding var selection: String

    var body: some View {
        Picker("Metadata Language", selection: $selection) {
            Text("Server Default").tag("")
            ForEach(options, id: \.code) { option in
                Text(option.name).tag(option.code)
            }
        }
        .accessibilityIdentifier(TestID.Admin.libraryLanguage)
    }

    private var options: [(code: String, name: String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        for culture in cultures {
            guard let code = culture.TwoLetterISOLanguageName, !code.isEmpty, seen.insert(code).inserted else { continue }
            out.append((code, culture.name))
        }
        // What the library has, even when the server no longer lists it.
        if !selection.isEmpty, !seen.contains(selection) { out.insert((selection, selection), at: 0) }
        return out
    }
}

struct AdminCountryPicker: View {
    let countries: [AdminCountry]
    @Binding var selection: String

    var body: some View {
        Picker("Country", selection: $selection) {
            Text("Server Default").tag("")
            if !selection.isEmpty, !countries.contains(where: { $0.TwoLetterISORegionName == selection }) {
                Text(selection).tag(selection)
            }
            ForEach(countries.filter { $0.TwoLetterISORegionName?.isEmpty == false }) { country in
                Text(country.name).tag(country.TwoLetterISORegionName ?? "")
            }
        }
        .accessibilityIdentifier(TestID.Admin.libraryCountry)
    }
}

// MARK: - The server's folders

/// Choose a folder on the server: its drives, then into folders, or a path
/// typed and checked with the server. Never this device's own files.
struct AdminFolderPicker: View {
    var chosen: (String) -> Void

    @Environment(JellyfinClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    /// "" is the list of drives.
    @State private var path = ""
    @State private var typed = ""
    @State private var state: AdminState<[AdminFileEntry]> = .loading
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Path on the server", text: $typed)
                            .accessibilityIdentifier(TestID.Admin.folderPickerPath)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                            .onSubmit(go)
                        Button("Go", action: go)
                            .buttonStyle(.borderless)
                            .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier(TestID.Admin.folderPickerGo)
                    }
                    if let error {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.folderPickerError)
                    }
                } footer: {
                    Text(AdminCopy.folderPickerFooter)
                }
                Section {
                    if !path.isEmpty {
                        Button {
                            up()
                        } label: {
                            Label("Up a Folder", systemImage: "arrow.turn.left.up")
                        }
                        .accessibilityIdentifier(TestID.Admin.folderPickerUp)
                    }
                    switch state {
                    case .loading:
                        ProgressView()
                    case .failed(let message):
                        Text(message).foregroundStyle(Theme.danger)
                    case .notAllowed:
                        Text(AdminCopy.notAllowed).foregroundStyle(Theme.danger)
                    case .loaded(let entries):
                        if entries.isEmpty {
                            Text("No folders in here.").foregroundStyle(Theme.textDim)
                        }
                        ForEach(entries) { entry in
                            Button {
                                open(entry.Path)
                            } label: {
                                HStack {
                                    Label(entry.Name, systemImage: path.isEmpty ? "internaldrive" : "folder")
                                        .foregroundStyle(Theme.text)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(TestID.Admin.folderPickerEntry(entry.Name))
                        }
                    }
                } header: {
                    Text(path.isEmpty ? "Drives" : path)
                        .textCase(nil)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityIdentifier(TestID.Admin.folderPickerCurrent)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Choose a Folder")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier(TestID.Admin.folderPickerCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Choose") {
                        chosen(path)
                        dismiss()
                    }
                    .disabled(path.isEmpty)
                    .accessibilityIdentifier(TestID.Admin.folderPickerChoose)
                }
            }
            .task(id: path) { await load() }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
        .testAnchor(TestID.Admin.folderPicker)
    }

    private func load() async {
        let path = path
        state = .loading
        if let next = await AdminState.load({ try await client.adminFolders(in: path) }) { state = next }
    }

    private func open(_ next: String) {
        error = nil
        typed = next
        path = next
    }

    private func up() {
        let current = path
        Task {
            let parent = try? await client.adminParentFolder(of: current)
            error = nil
            path = parent ?? ""
            typed = path
        }
    }

    private func go() {
        let wanted = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return }
        Task {
            if (try? await client.adminFolderExists(wanted)) == true {
                error = nil
                path = wanted
            } else {
                error = "The server can't find a folder at \(wanted)."
            }
        }
    }
}

// MARK: - A library

struct AdminLibraryDetailPage: View {
    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The library's name now: a rename changes it.
    @State private var name: String
    @State private var state: AdminState<(AdminVirtualFolder, [AdminVirtualFolder])> = .loading
    @State private var attempt = 0
    @State private var appeared = false
    @State private var counts: [String] = []
    @State private var newName = ""
    @State private var picking = false
    @State private var removingFolder: String?
    @State private var confirmingRefresh = false
    @State private var deleting = false
    @State private var deleted = false
    @State private var working = false
    @State private var error: String?
    @State private var renamed = false

    init(name: String) {
        _name = State(initialValue: name)
    }

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { loaded in
            let (library, all) = loaded
            Form {
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.libraryError)
                    }
                }
                Section {
                    LabeledContent("Kind", value: library.type.title)
                    if !counts.isEmpty {
                        LabeledContent("Holds", value: counts.joined(separator: ", "))
                    }
                    if library.isScanning {
                        LabeledContent("Scan", value: library.RefreshProgress.map { "\(Int($0))%" } ?? "Running")
                    }
                    if renamed && library.ItemId == nil {
                        Text(AdminCopy.libraryRenamedNote).font(.callout).foregroundStyle(Theme.textDim)
                    }
                }
                Section {
                    TextField("Name", text: $newName)
                        .accessibilityIdentifier(TestID.Admin.libraryName)
                        .autocorrectionDisabled()
                    Button("Rename") { rename(library, all) }
                        .disabled(working || newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || newName.trimmingCharacters(in: .whitespacesAndNewlines) == library.Name)
                        .accessibilityIdentifier(TestID.Admin.libraryRename)
                } header: {
                    Text("Name")
                }
                Section {
                    ForEach(library.Locations, id: \.self) { folder in
                        HStack {
                            Text(folder).font(.callout).lineLimit(3).truncationMode(.middle)
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                removingFolder = folder
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger)
                            }
                            .buttonStyle(.borderless)
                            .disabled(working || library.Locations.count <= 1)
                            .accessibilityLabel("Remove \(folder)")
                            .accessibilityIdentifier(TestID.Admin.libraryFolderRemove(folder))
                        }
                        .accessibilityIdentifier(TestID.Admin.libraryFolder(folder))
                    }
                    Button {
                        picking = true
                    } label: {
                        Label("Add Folder…", systemImage: "folder.badge.plus")
                    }
                    .disabled(working)
                    .accessibilityIdentifier(TestID.Admin.libraryAddFolder)
                } header: {
                    Text("Folders")
                } footer: {
                    Text(AdminCopy.foldersFooter)
                }
                Section {
                    Button {
                        scan(library, replace: false)
                    } label: {
                        Label("Scan Library", systemImage: "arrow.clockwise")
                    }
                    .disabled(working || library.ItemId == nil)
                    .accessibilityIdentifier(TestID.Admin.libraryScan)
                    Button {
                        confirmingRefresh = true
                    } label: {
                        Label("Refresh All Metadata…", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(working || library.ItemId == nil)
                    .accessibilityIdentifier(TestID.Admin.libraryRefreshMetadata)
                    NavigationLink(value: Route.settings(.adminLibraryOptions(library.Name))) {
                        Label("Options", systemImage: "slider.horizontal.3")
                    }
                    .disabled(library.ItemId == nil)
                    .accessibilityIdentifier(TestID.Admin.libraryOptions)
                }
                Section {
                    Button("Remove Library…", role: .destructive) { deleting = true }
                        .disabled(working)
                        .accessibilityIdentifier(TestID.Admin.libraryDelete)
                }
            }
            .formStyle(.grouped)
            .refreshable { await load() }
            .sheet(isPresented: $picking) {
                AdminFolderPicker { path in addFolder(path, to: library) }
            }
            .sheet(isPresented: $deleting, onDismiss: { if deleted { dismiss() } }) {
                AdminDeleteLibrarySheet(library: library) { deleted = true }
            }
            .confirmationDialog(AdminCopy.removeFolderQuestion(removingFolder ?? ""),
                                isPresented: Binding(get: { removingFolder != nil }, set: { if !$0 { removingFolder = nil } }),
                                titleVisibility: .visible) {
                Button("Remove Folder", role: .destructive) {
                    if let folder = removingFolder { removeFolder(folder, from: library) }
                }
                .accessibilityIdentifier(TestID.Admin.libraryFolderRemoveConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.removeFolderNote)
            }
            .confirmationDialog(AdminCopy.refreshMetadataQuestion, isPresented: $confirmingRefresh, titleVisibility: .visible) {
                Button("Refresh Metadata", role: .destructive) { scan(library, replace: true) }
                    .accessibilityIdentifier(TestID.Admin.libraryRefreshMetadataConfirm)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AdminCopy.refreshMetadataNote)
            }
        }
        .adminPage(name, root: TestID.Admin.libraryRoot)
        .task(id: attempt) { await load(resetName: true) }
        .onAppear {
            if appeared { Task { await load() } }
            appeared = true
        }
    }

    private func load(resetName: Bool = false) async {
        let name = name
        guard let next = await AdminState.load(keeping: state, { try await client.adminVirtualFolder(named: name) }) else { return }
        state = next
        if case let (library, _)? = next.value {
            if resetName { newName = library.Name }
            counts = await client.adminLibraryCounts(library)
        }
    }

    /// Run `work`, then read the library again; a failure is said on the page.
    private func act(_ work: @escaping () async throws -> Void, done: String? = nil) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await work()
                if let done { app.toast(done, tone: .ok) }
            } catch {
                self.error = AdminCopy.failure(error)
                if error as? AdminError == .notAdministrator { state = .notAllowed; return }
            }
            await load()
        }
    }

    private func rename(_ library: AdminVirtualFolder, _ all: [AdminVirtualFolder]) {
        let wanted = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        act {
            try await client.adminRenameLibrary(library, to: wanted, among: all)
            name = wanted
            newName = wanted
            renamed = true
        }
    }

    private func addFolder(_ path: String, to library: AdminVirtualFolder) {
        act { try await client.adminAddFolder(path, to: library) }
    }

    private func removeFolder(_ path: String, from library: AdminVirtualFolder) {
        removingFolder = nil
        act { try await client.adminRemoveFolder(path, from: library) }
    }

    private func scan(_ library: AdminVirtualFolder, replace: Bool) {
        act({ try await client.adminScanLibrary(library, replaceMetadata: replace) }, done: AdminCopy.scanStarted)
    }
}

/// Remove, once the library's name has been typed.
struct AdminDeleteLibrarySheet: View {
    let library: AdminVirtualFolder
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
                    Text(AdminCopy.deleteLibraryNote(library.Name))
                    TextField(library.Name, text: $typed)
                        .accessibilityIdentifier(TestID.Admin.libraryDeleteField)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger) }
                }
                Section {
                    Button("Remove \(library.Name)", role: .destructive, action: delete)
                        .disabled(working || !AdminServerGuard.deleteConfirmed(typed, library: library))
                        .accessibilityIdentifier(TestID.Admin.libraryDeleteConfirm)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(AdminCopy.deleteLibraryQuestion(library.Name))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier(TestID.Admin.libraryDeleteCancel)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
        .testAnchor(TestID.Admin.libraryDeleteSheet)
    }

    private func delete() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await client.adminRemoveLibrary(library)
                deleted()
                dismiss()
            } catch {
                self.error = AdminCopy.failure(error)
            }
        }
    }
}

// MARK: - A library's options

/// What the options page works from.
struct AdminLibraryOptionsContext {
    var library: AdminVirtualFolder
    var available: AdminAvailableOptions
    var cultures: [AdminCulture]
    var countries: [AdminCountry]
}

/// A type's fetchers being edited, in a sheet.
private struct AdminFetcherEdit: Identifiable {
    var type: AdminTypeAvailable
    var kind: AdminFetcherKind
    var list: [AdminFetcher]
    var id: String { "\(type.Type).\(kind.rawValue)" }
}

struct AdminLibraryOptionsPage: View {
    let name: String

    @Environment(JellyfinClient.self) private var client
    @Environment(AppModel.self) private var app
    @State private var state: AdminState<AdminLibraryOptionsContext> = .loading
    @State private var attempt = 0
    @State private var draft: AdminLibraryOptions?
    @State private var working = false
    @State private var error: String?
    @State private var saved = false
    @State private var editing: AdminFetcherEdit?
    @State private var choosingSubtitles = false

    /// The refresh intervals offered, in days; 0 is never.
    private static let intervals = [0, 30, 60, 90, 180, 365]

    var body: some View {
        AdminStateView(state: state, retry: { state = .loading; attempt += 1 }) { context in
            Form {
                if let error {
                    Section {
                        Text(error).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier(TestID.Admin.libraryOptionsError)
                    }
                } else if saved {
                    Section {
                        Label(AdminCopy.saved, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.ok)
                    }
                }
                if draft != nil { sections(context) }
            }
            .formStyle(.grouped)
            .sheet(item: $editing) { edit in
                AdminFetcherEditor(title: "\(edit.type.Type): \(edit.kind.title)", list: edit.list) { list in
                    draft?.setFetchers(list, kind: edit.kind, for: edit.type.Type,
                                       defaultImageOptions: edit.type.DefaultImageOptions ?? [])
                }
            }
            .sheet(isPresented: $choosingSubtitles) {
                AdminSubtitleLanguagesSheet(cultures: context.cultures,
                                            chosen: draft?.subtitleLanguages ?? []) { draft?.subtitleLanguages = $0 }
            }
        }
        .adminPage("\(name): Options", root: TestID.Admin.libraryOptionsRoot)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(working || !hasChanges)
                    .accessibilityValue(saved ? AdminCopy.saved : "")
                    .accessibilityIdentifier(TestID.Admin.libraryOptionsSave)
            }
        }
        .task(id: attempt) { await load(reset: true) }
        .onChange(of: draft) { _, _ in if hasChanges { saved = false } }
    }

    private var hasChanges: Bool {
        guard let original = state.value?.library.options, let draft else { return false }
        return draft != original
    }

    @ViewBuilder
    private func sections(_ context: AdminLibraryOptionsContext) -> some View {
        Section {
            Toggle(isOn: bind(\.isEnabled, true)) { AdminToggleLabel("Enabled", AdminCopy.enabledNote) }
                .accessibilityIdentifier(TestID.Admin.libraryOption("Enabled"))
            Toggle(isOn: bind(\.realtimeMonitor, false)) { AdminToggleLabel("Real-Time Monitoring", AdminCopy.realtimeNote) }
                .accessibilityIdentifier(TestID.Admin.libraryOption("EnableRealtimeMonitor"))
        } footer: {
            Text(AdminCopy.optionsFooter)
        }
        Section("Metadata") {
            AdminLanguagePicker(cultures: context.cultures, selection: bind(\.metadataLanguage, ""))
            AdminCountryPicker(countries: context.countries, selection: bind(\.metadataCountry, ""))
            Picker("Refresh Automatically", selection: bind(\.refreshIntervalDays, 0)) {
                ForEach(intervals, id: \.self) { days in
                    Text(days == 0 ? "Never" : "Every \(days) days").tag(days)
                }
            }
            .accessibilityIdentifier(TestID.Admin.libraryRefreshInterval)
        }
        Section("Images") {
            Toggle(isOn: bind(\.chapterImages, false)) { AdminToggleLabel("Chapter Images", AdminCopy.chapterImagesNote) }
                .accessibilityIdentifier(TestID.Admin.libraryOption("EnableChapterImageExtraction"))
            if draft?.chapterImages == true {
                Toggle(isOn: bind(\.chapterImagesDuringScan, false)) { AdminToggleLabel("During Library Scans", AdminCopy.duringScanNote) }
                    .accessibilityIdentifier(TestID.Admin.libraryOption("ExtractChapterImagesDuringLibraryScan"))
            }
            Toggle(isOn: bind(\.trickplay, false)) { AdminToggleLabel("Trickplay Images", AdminCopy.trickplayNote) }
                .accessibilityIdentifier(TestID.Admin.libraryOption("EnableTrickplayImageExtraction"))
            if draft?.trickplay == true {
                Toggle(isOn: bind(\.trickplayDuringScan, false)) { AdminToggleLabel("During Library Scans", AdminCopy.duringScanNote) }
                    .accessibilityIdentifier(TestID.Admin.libraryOption("ExtractTrickplayImagesDuringLibraryScan"))
            }
        }
        Section {
            Button {
                choosingSubtitles = true
            } label: {
                LabeledContent("Download Languages") {
                    Text(subtitleSummary(context)).foregroundStyle(Theme.textDim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(TestID.Admin.librarySubtitleLanguages)
        } header: {
            Text("Subtitles")
        } footer: {
            Text(AdminCopy.subtitleLanguagesFooter)
        }
        let types = context.available.TypeOptions ?? []
        if !types.isEmpty {
            Section {
                Toggle(isOn: bind(\.internetMetadata, false)) { Text("Fetch from the Internet") }
                    .accessibilityIdentifier(TestID.Admin.libraryOption("EnableInternetProviders"))
                ForEach(types) { type in
                    ForEach(AdminFetcherKind.allCases) { kind in
                        let offered = type.offered(kind)
                        if !offered.isEmpty {
                            let list = draft?.fetchers(kind, for: type.Type, available: offered) ?? []
                            Button {
                                editing = AdminFetcherEdit(type: type, kind: kind, list: list)
                            } label: {
                                LabeledContent("\(type.Type) \(kind.title.lowercased())") {
                                    Text(summary(list)).foregroundStyle(Theme.textDim).lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(TestID.Admin.libraryFetchers(type.Type, kind.rawValue))
                        }
                    }
                }
            } header: {
                Text("Fetchers")
            } footer: {
                Text(AdminCopy.fetchersFooter)
            }
        }
    }

    private func summary(_ list: [AdminFetcher]) -> String {
        let on = list.filter(\.isOn).map(\.name)
        return on.isEmpty ? "None" : on.joined(separator: ", ")
    }

    private func subtitleSummary(_ context: AdminLibraryOptionsContext) -> String {
        let codes = draft?.subtitleLanguages ?? []
        if codes.isEmpty { return "None" }
        let names = codes.map { code in context.cultures.first { $0.ThreeLetterISOLanguageName == code }?.name ?? code }
        return names.joined(separator: ", ")
    }

    private func bind<T>(_ path: WritableKeyPath<AdminLibraryOptions, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { draft?[keyPath: path] ?? fallback }, set: { draft?[keyPath: path] = $0 })
    }

    private var intervals: [Int] {
        let current = draft?.refreshIntervalDays ?? 0
        return Self.intervals.contains(current) ? Self.intervals : (Self.intervals + [current]).sorted()
    }

    private func load(reset: Bool) async {
        let name = name
        let next = await AdminState.load(keeping: state) {
            let (library, _) = try await client.adminVirtualFolder(named: name)
            async let available = client.adminAvailableOptions(for: library.type, isNew: false)
            async let cultures = client.adminCultures()
            async let countries = client.adminCountries()
            return AdminLibraryOptionsContext(library: library, available: try await available,
                                              cultures: (try? await cultures) ?? [], countries: (try? await countries) ?? [])
        }
        guard let next else { return }
        state = next
        if reset, let context = next.value { draft = context.library.options }
    }

    private func save() {
        guard let context = state.value, let draft else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await client.adminSaveLibraryOptions(draft, for: context.library)
                await load(reset: true)
                saved = true
                app.toast(AdminCopy.saved, tone: .ok)
            } catch {
                self.error = AdminCopy.failure(error)
                if error as? AdminError == .notAdministrator { state = .notAllowed }
            }
        }
    }
}

/// Fetchers for one kind of item: on or off, and their order.
private struct AdminFetcherEditor: View {
    let title: String
    @State var list: [AdminFetcher]
    var done: ([AdminFetcher]) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($list) { $fetcher in
                        HStack {
                            Toggle(fetcher.name, isOn: $fetcher.isOn)
                                .accessibilityIdentifier(TestID.Admin.libraryFetcher(fetcher.name))
                            #if os(macOS)
                            moveButtons(fetcher.name)
                            #endif
                        }
                    }
                    .onMove { list.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text(AdminCopy.fetchersFooter)
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        done(list)
                        dismiss()
                    }
                    .accessibilityIdentifier(TestID.Admin.libraryFetchersDone)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    #if os(macOS)
    @ViewBuilder
    private func moveButtons(_ name: String) -> some View {
        let index = list.firstIndex { $0.name == name } ?? 0
        Button { list.swapAt(index, index - 1) } label: { Image(systemName: "chevron.up") }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .accessibilityLabel("Move \(name) up")
        Button { list.swapAt(index, index + 1) } label: { Image(systemName: "chevron.down") }
            .buttonStyle(.borderless)
            .disabled(index >= list.count - 1)
            .accessibilityLabel("Move \(name) down")
    }
    #endif
}

/// Subtitle download languages, by three-letter code.
private struct AdminSubtitleLanguagesSheet: View {
    let cultures: [AdminCulture]
    @State var chosen: [String]
    var done: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(shown) { culture in
                    let code = culture.ThreeLetterISOLanguageName ?? ""
                    Toggle(culture.name, isOn: Binding(
                        get: { chosen.contains(code) },
                        set: { on in
                            chosen.removeAll { $0 == code }
                            if on { chosen.append(code) }
                        }))
                    .accessibilityIdentifier(TestID.Admin.librarySubtitleLanguage(code))
                }
            }
            .searchable(text: $query)
            .navigationTitle("Subtitle Languages")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        done(chosen)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 480)
        #endif
    }

    /// Chosen first, then the rest, as searched.
    private var shown: [AdminCulture] {
        let valid = cultures.filter { $0.ThreeLetterISOLanguageName?.isEmpty == false }
        let matching = query.isEmpty ? valid : valid.filter { $0.name.localizedCaseInsensitiveContains(query) }
        return matching.filter { chosen.contains($0.ThreeLetterISOLanguageName ?? "") }
            + matching.filter { !chosen.contains($0.ThreeLetterISOLanguageName ?? "") }
    }
}
#endif
