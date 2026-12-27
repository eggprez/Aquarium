//  Settings.
//
//  Every setting is a name, a control, and a sentence saying what the setting
//  actually does — the sentence being the part that stops a settings page from
//  being a list of words you have to guess at. Carried over from the Linux
//  build, minus the options that only meant something to an mpv process.
//
//  This file is the Settings window on a Mac — a tab per group, each row a
//  control with its sentence as the second line of its label and the rest of
//  the paragraph as a tooltip — and the page on a phone and an iPad, which is
//  shaped like the television's instead: short, with the sentences behind an
//  (i) and the rarely-touched groups on pages of their own. A television draws
//  the same settings and the same sentences differently — see
//  `TVSettingsView.swift`. What all of them share is at the bottom of this file.

import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A setting's name and the sentence that explains it, written once and read by
/// both versions of the page.
struct SettingNote: Identifiable {
    /// The control this is about. Nil for a remark that belongs to the section
    /// rather than to any one row.
    var name: String?
    let text: String

    var id: String { text }

    /// The first sentence: what the Mac shows under a control, with the rest
    /// of `text` on hover.
    var summary: String {
        var first = text
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sub, _, _, stop in
            if let sub { first = sub.trimmingCharacters(in: .whitespaces) }
            stop = true
        }
        return first
    }
}

/// Which of a page's rows are being drawn.
///
/// Every page is written once and drawn two ways. As the page itself it has
/// its basic rows and, in advanced mode, its advanced ones among them, where
/// they have always been. In basic mode the advanced ones are behind a row
/// at the foot of the page, Advanced, which draws the same page as its menu:
/// those rows alone, greyed, showing what Aquarium has set. See
/// `SettingsMode`.
enum SettingsPart: Hashable, Sendable {
    case page, menu

    var showsBasic: Bool { self == .page }
    func showsAdvanced(_ prefs: Preferences) -> Bool { self == .menu || prefs.advancedMode }
    /// Whether the page ends in the row that opens its menu.
    func linksToMenu(_ prefs: Preferences) -> Bool { self == .page && !prefs.advancedMode }
}

#if os(macOS)
/// The tabs of the Settings window, in the order they appear: the shared map
/// (`SettingsPage`), with Appearance and iCloud folded into General, and
/// Downloads and Library copy sharing Storage — which is what the two are both
/// about: what this Mac keeps on disk.
enum MacSettingsPane: String, CaseIterable, Identifiable {
    case general, account, video, audio, subtitles, music, liveTV, storage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .account: SettingsPage.account.title
        case .video: SettingsPage.video.title
        case .audio: SettingsPage.audio.title
        case .subtitles: SettingsPage.subtitles.title
        case .music: SettingsPage.music.title
        case .liveTV: SettingsPage.liveTV.title
        case .storage: "Storage"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .account: SettingsPage.account.symbol
        case .video: SettingsPage.video.symbol
        case .audio: SettingsPage.audio.symbol
        case .subtitles: SettingsPage.subtitles.symbol
        case .music: SettingsPage.music.symbol
        case .liveTV: SettingsPage.liveTV.symbol
        case .storage: "internaldrive"
        }
    }
}

/// The Settings window (⌘,): one tab per group, the way Mac apps lay out their
/// preferences, rather than one long page in the sidebar.
struct MacSettingsWindow: View {
    @AppStorage("settingsPane") private var pane: MacSettingsPane = .general
    @Environment(AppModel.self) private var app

    /// Music only where the server has any: a tab of settings for a library
    /// that isn't there would be a puzzle.
    private var panes: [MacSettingsPane] {
        MacSettingsPane.allCases.filter { $0 != .music || app.hasAudio }
    }

    var body: some View {
        TabView(selection: $pane) {
            ForEach(panes) { pane in
                SettingsView(pane: pane)
                    .tabItem { Label(pane.title, systemImage: pane.symbol) }
                    .tag(pane)
            }
        }
        // The width is fixed; each pane takes the height its rows need, and
        // the window follows the tab — General is a handful of rows, Account
        // a table and a form, and neither should be sized for the other.
        .frame(width: 620)
        .onAppear { if !panes.contains(pane) { pane = .general } }
        .testAnchor(TestID.Settings.window)
    }
}

/// A control's label: its name, on one line. The sentence about the control
/// is the footer of the section it sits in (`MacSettingFooter`) and the row's
/// tooltip (`note`), so a row is a row and not a paragraph.
struct MacSettingLabel: View {
    var title: String

    init(_ note: SettingNote, _ more: SettingNote..., title: String? = nil) {
        self.title = title ?? note.name ?? ""
    }

    init(title: String, summary: String = "") {
        self.title = title
    }

    var body: some View {
        Text(title)
    }
}

/// Under a section: the first sentence about each control in it, as one
/// short paragraph. The whole of each note is on hover over its row.
struct MacSettingFooter: View {
    let notes: [SettingNote]

    init(_ notes: SettingNote...) { self.notes = notes }
    init(notes: [SettingNote]) { self.notes = notes }

    var body: some View {
        Text(notes.map(\.summary).joined(separator: " "))
    }
}
#endif

#if os(macOS)
struct SettingsView: View {
    /// Which tab of the Settings window this is; nil draws every group, for
    /// anywhere the whole page is still wanted.
    var pane: MacSettingsPane? = nil

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    /// A Mac tab too tall to fit a small screen gets a fixed height and
    /// scrolls inside it rather than growing the window past the screen.
    /// These are, with their advanced rows among the others or open at the
    /// foot: Account only with an administrator's dashboard rows, Live TV
    /// only with a playlist of the person's own.
    private var scrollsInPane: Bool {
        guard prefs.advancedMode || showsMenu else { return false }
        return switch pane {
        case .general, .video, .storage: true
        case .account: client.isAdministrator
        case .liveTV: prefs.liveTVSource == .custom
        default: false
        }
    }

    /// Whether the pane's Advanced row is open, in basic mode: a window has
    /// no page to push, so the rows open under it.
    @State private var showsMenu = false
    @Environment(Preferences.self) private var prefs
    @Environment(PlayerModel.self) private var player

    @State private var isSigningOut = false
    /// Settings ▸ General ▸ Dock Icon: the shelves in a sheet, since a
    /// Settings window has no page to push.
    @State private var choosesDockIcon = false
    @State private var dockIconTitle = AppIconChoice.current.title
    @State private var confirmSignOut = false
    @State private var confirmDeleteCopy = false

    private typealias Copy = SettingsCopy

    var body: some View {
        Form {
            if shows(.general) {
                appearanceSection
                homeSection(.page)
                nextUpSection
                cloudSection
                DiagnosticLogSection()
                menu { homeSection(.menu) }
            }

            if shows(.account) {
                serverSection
                if client.session != nil {
                    AccountsSection()
                    SeerrSettingsSection()
                    QuickConnectApproveSection()
                    // The server dashboard, for an administrator; nothing
                    // for anyone else. Never held: its pages are the
                    // server's settings, not this app's.
                    if prefs.advancedMode {
                        AdminMacSection()
                    } else if client.isAdministrator {
                        menuRow(AdminCopy.sectionFooter)
                        if showsMenu { AdminMacSection() }
                    }
                }
            }

            if shows(.video) {
                if prefs.advancedMode { qualitySection }
                pictureSection
                playerSection(.page)
                playingSection
                menu {
                    qualitySection
                    playerSection(.menu)
                }
            }

            if shows(.audio) {
                audioLanguageSection
                if prefs.advancedMode {
                    MacEqualizerSection()
                    audioOutputSection
                }
                menu {
                    MacEqualizerSection()
                    audioOutputSection
                }
            }

            if shows(.subtitles) {
                subtitleLanguageSection(.page)
                if prefs.advancedMode { subtitleAppearanceSection }
                menu {
                    subtitleLanguageSection(.menu)
                    subtitleAppearanceSection
                }
            }

            if shows(.music), app.hasAudio {
                musicSection(.page)
                if prefs.advancedMode { stationsSection }
                StationMixSection()
                menu {
                    musicSection(.menu)
                    stationsSection
                }
            }

            if shows(.liveTV) {
                if prefs.advancedMode { liveTVSourceSections }
                liveTVRefreshSection
                menu { liveTVSourceSections }
            }

            if shows(.storage) {
                downloadsSection(.page)
                if prefs.advancedMode { libraryCopySection }
                menu { downloadsSection(.menu) }
                // Its switch is held in basic mode; Sync Now and Delete are
                // not.
                if !prefs.advancedMode, showsMenu { libraryCopySection }
            }

            if shows(.general) { advancedModeSection }
        }
        .formStyle(.grouped)
        // As a tab, exactly as tall as its rows, so the window can fit the
        // pane; as the whole page, free to scroll. Video, with the picture
        // and the player on it, is taller than a small Mac's
        // screen, so it gets a height and scrolls inside it; so does Account
        // for an administrator, whose Server Dashboard rows (two groups since
        // phase 2) would otherwise put the window's foot below the screen.
        .fixedSize(horizontal: false, vertical: pane != nil && !scrollsInPane)
        .frame(height: scrollsInPane ? 640 : nil)
        .watchesTranscodeRights()
        .screenTitle(pane?.title ?? "Settings")
        .paletteBar()
        .confirmationDialog(client.session?.signOutQuestion ?? "Sign out?",
                            isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) {
                Task {
                    isSigningOut = true
                    await app.signOut()
                    isSigningOut = false
                }
            }
            .accessibilityIdentifier(TestID.Settings.signOutConfirm)
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier(TestID.Settings.signOutCancel)
        } message: {
            Text(Copy.signOut.text)
        }
        .confirmationDialog("Delete the saved copy of your library?",
                            isPresented: $confirmDeleteCopy, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { LibraryIndex.shared.wipe() }
                .accessibilityIdentifier(TestID.Settings.libraryCopyDeleteConfirm)
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier(TestID.Settings.libraryCopyDeleteCancel)
        } message: {
            Text(Copy.deleteCopy.text)
        }
        .testAnchor(pane.map { TestID.Settings.pageRoot($0.rawValue) } ?? TestID.Settings.root)
    }

    private func shows(_ group: MacSettingsPane) -> Bool {
        pane == nil || pane == group
    }

    /// In basic mode, a pane's Advanced row and, once it is open, the pane's
    /// advanced rows under it, held. Nothing in advanced mode, where they
    /// are among the others.
    @ViewBuilder
    private func menu<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        if !prefs.advancedMode {
            menuRow(Copy.advancedMenu.text)
            if showsMenu { rows().disabled(true) }
        }
    }

    private func menuRow(_ footer: String) -> some View {
        Section {
            Button { showsMenu.toggle() } label: {
                HStack {
                    Text(Copy.advancedMenu.name ?? "")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showsMenu ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsMenu ? "Expanded" : "Collapsed")
            .accessibilityIdentifier(TestID.Settings.advancedMenu((pane ?? .general).rawValue))
        } footer: {
            if showsMenu { Text(footer) }
        }
    }

    /// The last thing on General: the switch between the two modes.
    private var advancedModeSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: $prefs.advancedMode) { MacSettingLabel(Copy.advancedMode) }
                .accessibilityIdentifier(TestID.Settings.advancedMode)
                .note(Copy.advancedMode)
            // The first-run intro again, in the main window.
            Button(Copy.runSetupAgain.name ?? "") { app.showsIntro = true }
                .accessibilityIdentifier(TestID.Intro.runAgain)
                .note(Copy.runSetupAgain)
        } footer: {
            Text(Copy.advancedMode.text)
        }
    }

    // MARK: - General

    private var appearanceSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Picker(selection: $prefs.theme) {
                Text("System").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.theme, ThemePref.auto.rawValue)).tag(ThemePref.auto)
                Text("Light").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.theme, ThemePref.light.rawValue)).tag(ThemePref.light)
                Text("Dark").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.theme, ThemePref.dark.rawValue)).tag(ThemePref.dark)
            } label: {
                MacSettingLabel(Copy.theme)
            }
            .accessibilityIdentifier(TestID.Settings.theme)
            .pickerStyle(.segmented)
            .note(Copy.theme)

            LabeledContent {
                Button("Choose…") { choosesDockIcon = true }
                    .accessibilityIdentifier(TestID.Settings.appIcon)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dock Icon")
                    Text(dockIconTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(TestID.Settings.appIconValue)
                }
            }
            .sheet(isPresented: $choosesDockIcon, onDismiss: { dockIconTitle = AppIconChoice.current.title }) {
                MacDockIconSheet()
            }
        } header: {
            Text("Appearance")
        } footer: {
            MacSettingFooter(Copy.theme)
        }
    }

    private func homeSection(_ part: SettingsPart) -> some View {
        @Bindable var prefs = prefs
        return Section {
            if part.showsBasic {
                Toggle(isOn: $prefs.hidesContinueWatchingMovies) { MacSettingLabel(Copy.hideContinueMovies) }
                    .accessibilityIdentifier(TestID.Settings.hideContinueMovies)
                    .note(Copy.hideContinueMovies)
                Toggle(isOn: $prefs.hidesContinueWatchingShows) { MacSettingLabel(Copy.hideContinueShows) }
                    .accessibilityIdentifier(TestID.Settings.hideContinueShows)
                    .note(Copy.hideContinueShows)
            }
            if part.showsAdvanced(prefs) {
                Toggle(isOn: $prefs.clearsAbandonedEpisodes) { MacSettingLabel(Copy.clearAbandoned) }
                    .accessibilityIdentifier(TestID.Settings.clearAbandoned)
                    .note(Copy.clearAbandoned)
            }
        } header: {
            Text("Home")
        } footer: {
            MacSettingFooter(notes: (part.showsBasic ? [Copy.hideContinueMovies, Copy.hideContinueShows] : [])
                             + (part.showsAdvanced(prefs) ? [Copy.clearAbandoned] : []))
        }
    }

    private var nextUpSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Picker(selection: $prefs.nextUpDays) {
                ForEach(Preferences.nextUpDayChoices, id: \.self) { Text(Preferences.nextUpDaysLabel($0)).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.nextUpDays, "\($0)")).tag($0) }
            } label: {
                MacSettingLabel(Copy.nextUpDays)
            }
            .accessibilityIdentifier(TestID.Settings.nextUpDays)
            .note(Copy.nextUpDays)
            Toggle(isOn: $prefs.nextUpIncludesInProgress) { MacSettingLabel(Copy.nextUpInProgress) }
                .accessibilityIdentifier(TestID.Settings.nextUpInProgress)
                .note(Copy.nextUpInProgress)
            Toggle(isOn: $prefs.nextUpRewatching) { MacSettingLabel(Copy.nextUpRewatching) }
                .accessibilityIdentifier(TestID.Settings.nextUpRewatching)
                .note(Copy.nextUpRewatching)
        } header: {
            Text("Next Up")
        } footer: {
            MacSettingFooter(Copy.nextUpDays, Copy.nextUpInProgress, Copy.nextUpRewatching)
        }
    }

    private var cloudSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: Self.cloudSyncBinding) { MacSettingLabel(Copy.cloudSync) }
                .accessibilityIdentifier(TestID.Settings.cloudSync)
                .disabled(!prefs.cloudIsAvailable)
                .note(Copy.cloudSync)
        } header: {
            Text("iCloud")
        } footer: {
            if prefs.cloudIsAvailable {
                MacSettingFooter(Copy.cloudSync)
            } else {
                Text(Copy.cloudUnavailable.text)
                    .accessibilityIdentifier(TestID.Settings.cloudUnavailable)
            }
        }
    }

    // MARK: - Account

    @ViewBuilder
    private var serverSection: some View {
        Section("Server") {
            if let session = client.session {
                LabeledContent {
                    Text(session.userName)
                        .accessibilityIdentifier(TestID.Settings.accountSignedInAs)
                } label: {
                    MacSettingLabel(Copy.signedInAs)
                }
                .note(Copy.signedInAs)
                LabeledContent("Server") {
                    Text(session.server)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier(TestID.Settings.accountServer)
                }
                LabeledContent {
                    Label(session.secure ? "Encrypted" : "Unencrypted",
                          systemImage: session.secure ? "lock.fill" : "lock.open")
                        .foregroundStyle(session.secure ? Color.green : Color.orange)
                        .accessibilityIdentifier(TestID.Settings.accountConnection)
                } label: {
                    MacSettingLabel(Copy.connection(secure: session.secure))
                }
                .note(Copy.connection(secure: session.secure))

                LabeledContent {
                    Label(session.serverId != nil ? "Pinned" : "Not Pinned",
                          systemImage: session.serverId != nil ? "checkmark.seal.fill" : "seal")
                        .foregroundStyle(session.serverId != nil ? Color.green : Color.orange)
                        .accessibilityIdentifier(TestID.Settings.accountIdentity)
                } label: {
                    MacSettingLabel(Copy.identity(pinned: session.serverId != nil))
                }
                .note(Copy.identity(pinned: session.serverId != nil))

                LabeledContent {
                    Label("Keychain", systemImage: "key.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(TestID.Settings.accountAccessToken)
                } label: {
                    MacSettingLabel(Copy.accessToken)
                }
                .note(Copy.accessToken)

                LabeledContent {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(client.isOffline ? Color.orange : Color.green)
                            .frame(width: 8, height: 8)
                        Text(client.isOffline ? "Offline" : "Connected")
                            .accessibilityIdentifier(TestID.Settings.accountStatus)
                    }
                } label: {
                    MacSettingLabel(Copy.status)
                }
                .note(Copy.status)

                LabeledContent {
                    HStack(spacing: 8) {
                        if isSigningOut { ProgressView().controlSize(.small).accessibilityIdentifier(TestID.Settings.signOutBusy) }
                        Button("Sign Out…") { confirmSignOut = true }
                            .disabled(isSigningOut)
                            .accessibilityIdentifier(TestID.Settings.signOut)
                    }
                } label: {
                    MacSettingLabel(Copy.signOut, title: "Sign Out")
                }
                .note(Copy.signOut)
            } else {
                Text("Not connected").foregroundStyle(.secondary).accessibilityIdentifier(TestID.Settings.accountNotConnected)
            }
        }
    }

    // MARK: - Video

    private var qualitySection: some View {
        @Bindable var prefs = prefs
        // The quality itself — Auto or a rung held — is picked in the
        // player, and only there.
        // Both are Auto's, and Auto is the server converting video: greyed
        // out, under the words, while it won't for this account.
        let access = TranscodeAccess.shared.rights
        let auto = access.adaptiveQuality(wanted: prefs.adaptiveQuality)
        return Section {
            Toggle(isOn: $prefs.powerAwareQuality) { MacSettingLabel(Copy.powerAwareQuality) }
                .accessibilityIdentifier(TestID.Settings.videoPowerAwareQuality)
                .disabled(!auto)
                .note(Copy.powerAwareQuality)
            Toggle(isOn: $prefs.speedCheck) { MacSettingLabel(Copy.speedCheck) }
                .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
                .disabled(!auto)
                .note(Copy.speedCheck)
            if !access.streamingQualityChoices {
                TranscodeUnavailableCaption(id: TestID.Transcode.settingsAuto)
            }
        } header: {
            Text("Quality")
        } footer: {
            MacSettingFooter(Copy.powerAwareQuality, Copy.speedCheck)
        }
    }

    private var pictureSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Picker(selection: $prefs.fillScreen) {
                Text("Fit — show the whole frame").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoFraming, "fit")).tag(false)
                Text("Fill — crop to the screen").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoFraming, "fill")).tag(true)
            } label: {
                MacSettingLabel(Copy.framing)
            }
            .accessibilityIdentifier(TestID.Settings.videoFraming)
            .pickerStyle(.radioGroup)
            .note(Copy.framing)
            .onChange(of: prefs.fillScreen) { _, _ in player.applyFraming() }

            // No Night mode: neither AVPlayer nor MPVKit's FFmpeg (no
            // dynaudnorm, acompressor, compand or loudnorm) can compress the
            // sound, so the setting was removed.
        } header: {
            Text("Picture")
        } footer: {
            MacSettingFooter(Copy.framing)
        }
    }

    /// The controls drawn over the picture, and the engine underneath it.
    private func playerSection(_ part: SettingsPart) -> some View {
        @Bindable var prefs = prefs
        return Section {
            if part.showsAdvanced(prefs) {
                Picker(selection: $prefs.playbackEngine) {
                    ForEach(EnginePolicy.Preference.allCases, id: \.self) { Text($0.title).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoEngine, $0.rawValue)).tag($0) }
                } label: {
                    MacSettingLabel(Copy.playbackEngineChoice)
                }
                .accessibilityIdentifier(TestID.Settings.videoEngine)
                .note(Copy.playbackEngineChoice)

                Picker(selection: $prefs.batterySaver) {
                    ForEach(EnginePolicy.BatterySaver.allCases, id: \.self) { Text($0.title).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoBatterySaver, $0.rawValue)).tag($0) }
                } label: {
                    MacSettingLabel(Copy.batterySaver)
                }
                .accessibilityIdentifier(TestID.Settings.videoBatterySaver)
                .note(Copy.batterySaver)
                .onChange(of: prefs.batterySaver) { _, _ in player.refreshPowerProfile() }
            }

            if part.showsBasic {
                Picker(selection: $prefs.skipInterval) {
                    ForEach(Preferences.skipIntervals, id: \.self) { Text("\($0) seconds").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoSkipInterval, "\($0)")).tag($0) }
                } label: {
                    MacSettingLabel(Copy.skipInterval)
                }
                .accessibilityIdentifier(TestID.Settings.videoSkipInterval)
                .note(Copy.skipInterval)
            }

            if part.showsAdvanced(prefs) {
                Picker(selection: $prefs.hideControlsAfter) {
                    ForEach(Preferences.hideControlsChoices, id: \.self) { Text("\(Int($0)) seconds").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoHideControlsAfter, "\(Int($0))")).tag($0) }
                } label: {
                    MacSettingLabel(Copy.hideControlsAfter)
                }
                .accessibilityIdentifier(TestID.Settings.videoHideControlsAfter)
                .note(Copy.hideControlsAfter)

                Toggle(isOn: $prefs.showsRemainingTime) { MacSettingLabel(Copy.showsRemainingTime) }
                    .accessibilityIdentifier(TestID.Settings.videoShowsRemainingTime)
                    .note(Copy.showsRemainingTime)
            }
        } header: {
            Text("Player")
        } footer: {
            let advanced = part.showsAdvanced(prefs)
            MacSettingFooter(notes: (advanced ? [Copy.playbackEngineChoice, Copy.batterySaver] : [])
                             + (part.showsBasic ? [Copy.skipInterval] : [])
                             + (advanced ? [Copy.hideControlsAfter, Copy.showsRemainingTime] : []))
        }
    }

    private var playingSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: $prefs.resumePlayback) { MacSettingLabel(Copy.resume) }
                .accessibilityIdentifier(TestID.Settings.videoResume)
                .note(Copy.resume)

            Toggle(isOn: $prefs.autoplayNext) { MacSettingLabel(Copy.autoplayNext) }
                .accessibilityIdentifier(TestID.Settings.videoAutoplayNext)
                .note(Copy.autoplayNext)
        } header: {
            Text("Playing")
        } footer: {
            MacSettingFooter(Copy.resume, Copy.autoplayNext)
        }
    }

    /// The Audio tab's language; the delay and the downmix are advanced.
    private var audioLanguageSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Picker(selection: $prefs.audioLanguage) {
                Text("Whatever the file lists first").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.audioLanguage, "")).tag("")
                ForEach(Languages.all, id: \.code) { Text($0.name).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.audioLanguage, $0.code)).tag($0.code) }
            } label: {
                MacSettingLabel(Copy.audioLanguage)
            }
            .accessibilityIdentifier(TestID.Settings.audioLanguage)
            .note(Copy.audioLanguage)
        } header: {
            Text("Audio")
        } footer: {
            MacSettingFooter(Copy.audioLanguage)
        }
    }

    // MARK: - Audio

    private var audioOutputSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: $prefs.stereoDownmix) { MacSettingLabel(Copy.downmix) }
                .accessibilityIdentifier(TestID.Settings.audioDownmix)
                .note(Copy.downmix)

            Picker(selection: Self.audioDelayBinding) {
                ForEach(Self.audioDelayChoices, id: \.self) { milliseconds in
                    Text(PlayerModel.audioDelayName(milliseconds)).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.audioDelay, "\(milliseconds)")).tag(milliseconds)
                }
            } label: {
                MacSettingLabel(Copy.audioDelay)
            }
            .accessibilityIdentifier(TestID.Settings.audioDelay)
            .note(Copy.audioDelay)
        } header: {
            Text("Audio Output")
        } footer: {
            MacSettingFooter(Copy.downmix, Copy.audioDelay)
        }
    }

    // MARK: - Subtitles

    private func subtitleLanguageSection(_ part: SettingsPart) -> some View {
        @Bindable var prefs = prefs
        return Section {
            if part.showsBasic {
                Picker(selection: $prefs.subtitleLanguage) {
                    Text("Only when the file turns them on").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, "")).tag("")
                    Text("Never — no subtitles").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, "off")).tag("off")
                    Text("Forced only — signs and foreign lines").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, TrackPreference.forcedOnly)).tag(TrackPreference.forcedOnly)
                    ForEach(Languages.all, id: \.code) { Text($0.name).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, $0.code)).tag($0.code) }
                } label: {
                    MacSettingLabel(Copy.subtitleLanguage, title: "Language")
                }
                .accessibilityIdentifier(TestID.Settings.subtitlesLanguage)
                .note(Copy.subtitleLanguage)
            }
            if part.showsAdvanced(prefs) {
                Toggle(isOn: $prefs.forcedSubtitlesOnly) { MacSettingLabel(Copy.forcedOnly, Copy.trackMemory) }
                    .accessibilityIdentifier(TestID.Settings.subtitlesForcedOnly)
                    .note(Copy.forcedOnly, Copy.trackMemory)
            }
        } header: {
            Text("Language")
        } footer: {
            MacSettingFooter(notes: (part.showsBasic ? [Copy.subtitleLanguage] : [])
                             + (part.showsAdvanced(prefs) ? [Copy.forcedOnly] : [])
                             + (part.showsBasic ? [Copy.trackMemory] : []))
        }
    }

    private var subtitleAppearanceSection: some View {
        @Bindable var prefs = prefs
        return Section {
            LabeledContent {
                HStack(spacing: 10) {
                    Slider(value: $prefs.subtitleSize, in: 60...180, step: 5) {
                        Text("Size")
                    } minimumValueLabel: {
                        Text("A").font(.caption2)
                    } maximumValueLabel: {
                        Text("A").font(.title3)
                    }
                    .labelsHidden()
                    .frame(width: 200)
                    .accessibilityIdentifier(TestID.Settings.subtitlesSize)
                    Text("\(Int(prefs.subtitleSize))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                        .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.subtitlesSize))
                }
            } label: {
                MacSettingLabel(Copy.subtitleSize)
            }
            .onChange(of: prefs.subtitleSize) { _, _ in player.refreshSubtitleStyling() }
            .note(Copy.subtitleSize)

            Picker(selection: $prefs.subtitleBackground) {
                ForEach(SubtitleBackground.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesBackground, $0.rawValue)).tag($0) }
            } label: {
                MacSettingLabel(Copy.subtitleBackground)
            }
            .accessibilityIdentifier(TestID.Settings.subtitlesBackground)
            .onChange(of: prefs.subtitleBackground) { _, _ in player.refreshSubtitleStyling() }
            .note(Copy.subtitleBackground)
        } header: {
            Text("Subtitle Appearance")
        } footer: {
            MacSettingFooter(Copy.subtitleSize, Copy.subtitleBackground)
        }
    }

    // MARK: - Music

    /// The phone's music settings less the one about cellular data, which a
    /// Mac has no say in.
    private func musicSection(_ part: SettingsPart) -> some View {
        @Bindable var prefs = prefs
        return Section {
            if part.showsBasic {
                Toggle(isOn: $prefs.musicAutoplay) { MacSettingLabel(Copy.musicAutoplay) }
                    .accessibilityIdentifier(TestID.Settings.musicAutoplay)
                    .note(Copy.musicAutoplay)
            }
            if part.showsAdvanced(prefs) {
                Toggle(isOn: $prefs.normalizeVolume) { MacSettingLabel(Copy.normalizeVolume) }
                    .accessibilityIdentifier(TestID.Settings.musicNormalizeVolume)
                    .note(Copy.normalizeVolume)
            }
        } header: {
            Text("Playing")
        } footer: {
            MacSettingFooter(notes: (part.showsBasic ? [Copy.musicAutoplay] : [])
                             + (part.showsAdvanced(prefs) ? [Copy.normalizeVolume] : []))
        }
    }

    /// Whose mix the player's Instant Mix plays, and how stations name
    /// artists. Stations learn only while they play, so there is nothing
    /// kept here to count or forget.
    private var stationsSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Picker(selection: $prefs.mixSource) {
                ForEach(MixSource.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.musicMixSource, $0.rawValue)).tag($0) }
            } label: {
                MacSettingLabel(Copy.mixSource)
            }
            .accessibilityIdentifier(TestID.Settings.musicMixSource)
            .note(Copy.mixSource)
            Toggle(isOn: $prefs.musicRomanizeNames) { MacSettingLabel(Copy.musicRomanize) }
                .accessibilityIdentifier(TestID.Settings.musicRomanize)
                .note(Copy.musicRomanize)
        } header: {
            Text("Stations")
        } footer: {
            MacSettingFooter(Copy.mixSource, Copy.musicRomanize)
        }
    }

    // MARK: - Live TV

    @ViewBuilder
    private var liveTVSourceSections: some View {
        @Bindable var prefs = prefs
        Section {
            Picker(selection: $prefs.liveTVSource) {
                ForEach(LiveTVSource.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.liveTVSource, $0.rawValue)).tag($0) }
            } label: {
                MacSettingLabel(Copy.liveTVSource)
            }
            .accessibilityIdentifier(TestID.Settings.liveTVSource)
            .note(Copy.liveTVSource)
        } header: {
            Text("Live TV Source")
        } footer: {
            MacSettingFooter(Copy.liveTVSource)
        }

        if prefs.liveTVSource == .custom {
            Section {
                LabeledContent {
                    TextField("M3U playlist URL", text: $prefs.iptvPlaylistURL, prompt: Text("https://example.com/playlist.m3u"))
                        .accessibilityIdentifier(TestID.Settings.liveTVPlaylistURL)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(minWidth: 240)
                } label: {
                    MacSettingLabel(Copy.iptvPlaylist, title: "Playlist")
                }
                .note(Copy.iptvPlaylist)
                LabeledContent {
                    TextField("XMLTV guide URL", text: $prefs.iptvGuideURL, prompt: Text("Optional"))
                        .accessibilityIdentifier(TestID.Settings.liveTVGuideURL)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(minWidth: 240)
                } label: {
                    MacSettingLabel(Copy.iptvGuide, title: "Guide")
                }
                .note(Copy.iptvGuide)
                LabeledContent {
                    TextField("User agent", text: $prefs.iptvUserAgent, prompt: Text(Preferences.defaultIPTVUserAgent))
                        .accessibilityIdentifier(TestID.Settings.liveTVUserAgent)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(minWidth: 240)
                } label: {
                    MacSettingLabel(Copy.iptvUserAgent)
                }
                .note(Copy.iptvUserAgent)

                Picker(selection: $prefs.iptvRefreshMinutes) {
                    ForEach(Self.iptvRefreshChoices, id: \.minutes) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.liveTVRefreshInterval, "\($0.minutes)")).tag($0.minutes) }
                } label: {
                    MacSettingLabel(Copy.iptvRefresh)
                }
                .accessibilityIdentifier(TestID.Settings.liveTVRefreshInterval)
                .note(Copy.iptvRefresh)

                ArtworkProbeRow()
            } header: {
                Text("Playlist")
            } footer: {
                // What the playlist and guide actually produced, last time
                // they were read. A channel column full of empty tiles has
                // two very different causes — the artwork wouldn't load, or
                // the playlist never named any — and they are not tellable
                // apart by looking at the guide. This tells them apart.
                if let summary = LiveTVStore.shared.summary {
                    Text("Last read: " + Self.playlistSummary(summary))
                        .accessibilityIdentifier(TestID.Settings.liveTVPlaylistSummary)
                } else {
                    MacSettingFooter(Copy.iptvPlaylist, Copy.iptvGuide)
                }
            }
        }
    }

    private var liveTVRefreshSection: some View {
        Section {
            LabeledContent {
                Button("Refresh Now") {
                    prefs.liveTVRefreshToken += 1
                    app.toast("Refreshing Live TV…", tone: .info)
                }
                .accessibilityIdentifier(TestID.Settings.liveTVRefreshNow)
            } label: {
                MacSettingLabel(Copy.refreshNow, title: "Channel List & Guide")
            }
            .note(Copy.refreshNow)
        } footer: {
            MacSettingFooter(Copy.refreshNow)
        }
    }

    // MARK: - Storage

    private func downloadsSection(_ part: SettingsPart) -> some View {
        @Bindable var prefs = prefs
        return Section {
            if part.showsBasic {
                Picker("Download Quality", selection: TranscodeChoice.downloadQuality) {
                    ForEach(DownloadQualities.all) {
                        Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsQuality, TestID.key($0.label))).tag($0.label)
                            .transcodeGated(!$0.original && !TranscodeAccess.shared.rights.video)
                    }
                }
                .accessibilityIdentifier(TestID.Settings.downloadsQuality)
                if !TranscodeAccess.shared.rights.downloads {
                    DownloadUnavailableCaption()
                } else if !TranscodeAccess.shared.rights.video {
                    TranscodeUnavailableCaption(id: TestID.Transcode.settingsDownloads)
                }
            }
            if part.showsAdvanced(prefs) {
                Picker(selection: $prefs.downloadAudioLanguage) {
                    ForEach(Languages.downloadAudioChoices, id: \.code) {
                        Text($0.name).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsAudioLanguage, $0.code)).tag($0.code)
                    }
                } label: {
                    MacSettingLabel(Copy.downloadAudioLanguage)
                }
                .accessibilityIdentifier(TestID.Settings.downloadsAudioLanguage)
                .note(Copy.downloadAudioLanguage)
            }
            if part.showsBasic {
                LabeledContent {
                    Stepper(value: $prefs.downloadConcurrency, in: 1...Preferences.maxDownloadConcurrency) {
                        Text("\(prefs.downloadConcurrency)")
                            .monospacedDigit()
                            .frame(minWidth: 16, alignment: .trailing)
                            .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.downloadsConcurrency))
                    }
                    .accessibilityIdentifier(TestID.Settings.downloadsConcurrency)
                } label: {
                    MacSettingLabel(Copy.concurrency)
                }
                .note(Copy.concurrency)
            }
            if part.showsAdvanced(prefs) {
                LabeledContent {
                    Stepper(value: $prefs.transcodesAtOnce, in: 1...max(1, prefs.downloadConcurrency)) {
                        Text("\(prefs.transcodesAtOnce)")
                            .monospacedDigit()
                            .frame(minWidth: 16, alignment: .trailing)
                            .accessibilityIdentifier(TestID.Settings.value(TestID.Downloads.transcodesAtOnce))
                    }
                    .accessibilityIdentifier(TestID.Downloads.transcodesAtOnce)
                    .disabled(!TranscodeAccess.shared.rights.video)
                } label: {
                    MacSettingLabel(Copy.transcodesAtOnce)
                }
                .note(Copy.transcodesAtOnce)
                if !TranscodeAccess.shared.rights.video, !part.showsBasic {
                    // The basic part has said so already, under the quality.
                    TranscodeUnavailableCaption(id: TestID.Transcode.settingsTranscodesAtOnce)
                }
            }
            if part.showsBasic {
                Toggle(isOn: $prefs.downloadsWiFiOnly) { MacSettingLabel(Copy.wifiOnly) }
                    .accessibilityIdentifier(TestID.Settings.downloadsWifiOnly)
                    .note(Copy.wifiOnly)
                LabeledContent {
                    Button("Show in Finder") { DownloadManager.revealInFinder() }
                        .help(DownloadManager.root.path)
                        .accessibilityIdentifier(TestID.Settings.downloadsShowInFinder)
                } label: {
                    Text("Kept In")
                }
            }
        } header: {
            Text("Downloads")
        } footer: {
            let advanced = part.showsAdvanced(prefs)
            MacSettingFooter(notes: (advanced ? [Copy.downloadAudioLanguage] : [])
                             + (part.showsBasic ? [Copy.concurrency] : [])
                             + (advanced ? [Copy.transcodesAtOnce] : [])
                             + (part.showsBasic ? [Copy.wifiOnly] : []))
        }
    }

    private var libraryCopySection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: $prefs.keepsLibraryCopy) { MacSettingLabel(Copy.libraryCopy) }
                .accessibilityIdentifier(TestID.Settings.libraryCopyKeep)
                .onChange(of: prefs.keepsLibraryCopy) { _, on in LibraryIndex.shared.setEnabled(on) }
                .note(Copy.libraryCopy)
                .disabled(!prefs.advancedMode)
            if prefs.keepsLibraryCopy {
                let index = LibraryIndex.shared
                LabeledContent {
                    Text(LibraryCopyText.status(index))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier(TestID.Settings.libraryCopyStatus)
                } label: {
                    MacSettingLabel(Copy.libraryCopyStatus)
                }
                .note(Copy.libraryCopyStatus)
                LabeledContent {
                    Text(LibraryCopyText.contents(index))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(TestID.Settings.libraryCopyContents)
                } label: {
                    MacSettingLabel(Copy.libraryCopyContents)
                }
                .note(Copy.libraryCopyContents)
                LabeledContent {
                    HStack(spacing: 8) {
                        if index.isSyncing { ProgressView().controlSize(.small).accessibilityIdentifier(TestID.Settings.libraryCopySyncBusy) }
                        Button("Sync Now") {
                            Task { await LibraryIndex.shared.sync(force: true) }
                        }
                        .disabled(index.isSyncing)
                        .accessibilityIdentifier(TestID.Settings.libraryCopySyncNow)
                    }
                } label: {
                    MacSettingLabel(Copy.syncNow, title: "Sync")
                }
                .note(Copy.syncNow)
                LabeledContent {
                    Button("Delete the Copy…") { confirmDeleteCopy = true }
                        .accessibilityIdentifier(TestID.Settings.libraryCopyDelete)
                } label: {
                    MacSettingLabel(Copy.deleteCopy, title: "Saved Copy")
                }
                .note(Copy.deleteCopy)
            }
        } header: {
            Text("Library Copy")
        } footer: {
            MacSettingFooter(Copy.libraryCopy)
        }
    }
}

#endif

#if os(iOS)
private typealias Copy = SettingsCopy

/// The page on a phone and an iPad: a table of contents.
///
/// Every row on the first page is a page — an icon, a name, and where the
/// page stands in grey — and nothing on it is a control, so nothing on it
/// needs a sentence. The controls are one level down, four to eight to a
/// page, grouped in short sections with the sentence about each group as its
/// footer, which is how the system's own Settings reads.
///
/// The pages are the Linux app's panes, under the same names and in the same
/// order — General, Account (the card at the top), Video, Audio, Subtitles,
/// Music, Live TV, Storage — with the Apple Watch as the one extra. General
/// is `SettingsPage.appearance` with iCloud and About on it, and Storage is
/// `SettingsPage.downloads` with the library copy on it; both keep their
/// case names, which the Apple TV's own list still uses as they are.
///
/// On an iPad with the room, the list is the left column and the chosen page
/// the right (`SettingsSplitPage`), the way iPadOS Settings works; narrower,
/// it is the phone's page.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The width the page has been given, beside the sidebar. Zero until the
    /// first layout pass.
    @State private var width: CGFloat = 0

    /// The narrowest page that is worth two columns: the list, and a page
    /// beside it with room for a row's label and its control. An 11-inch
    /// iPad held upright, with the sidebar out, has about 620 points here,
    /// which split three ways left the page a strip too thin to use; it gets
    /// the phone's list instead, each row opening its page full width.
    static let splitMinimumWidth: CGFloat = SettingsSplitPage.narrowList + 440

    private var splits: Bool {
        guard app.usesSidebar, sizeClass == .regular else { return false }
        return width == 0 || width >= Self.splitMinimumWidth
    }

    var body: some View {
        Group {
            if splits {
                SettingsSplitPage(listWidth: width >= SettingsSplitPage.wideList + 560 || width == 0
                                  ? SettingsSplitPage.wideList : SettingsSplitPage.narrowList)
            } else {
                SettingsListPage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .testAnchor(TestID.Settings.root)
    }
}

/// The first page as one list, every row opening its page.
private struct SettingsListPage: View {
    var body: some View {
        Form {
            SettingsMapRows()
        }
        .formStyle(.grouped)
        .screenTitle("Settings")
        .paletteBar()
        .palettePage()
    }
}

/// The first page beside the page it opens, for an iPad in a regular width.
///
/// Not a `NavigationSplitView`: this already sits in the detail column of the
/// app's own, and one inside another is not a thing SwiftUI does. A list with
/// a selection and the page beside it is the same shape without the
/// machinery. Pages a page opens — Station mix, the app icon, the sidebar's
/// order — push onto the stack this view is in, as they would on a phone.
private struct SettingsSplitPage: View {
    /// The list's column: the system's 320 where the page beside it still
    /// has room, and 280 where it would not — an iPad held upright, beside
    /// the sidebar — at the cost of the grey value at the end of a row.
    static let wideList: CGFloat = 320
    static let narrowList: CGFloat = 280

    var listWidth: CGFloat = Self.wideList

    @State private var page: SettingsPage = .video

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { Optional(page) }, set: { if let new = $0 { page = new } })) {
                SettingsMapRows(selectable: true)
            }
            .listStyle(.insetGrouped)
            .frame(width: listWidth)
            .testAnchor(TestID.Settings.splitList)

            Divider()

            // The page's heading pinned over its form rather than stacked
            // above it, on the page colour: stacked, the form's sections
            // scrolled up into the heading's last line and were cut through
            // under it.
            SettingsPageView(page: page)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(page.title)
                            .font(.titleHeading)
                            .foregroundStyle(Theme.text)
                            .accessibilityIdentifier(TestID.Settings.splitPageTitle)
                        Text(page.note)
                            .font(.subheadline)
                            .foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 36)
                    .padding(.top, 24)
                    .padding(.bottom, 4)
                    .background(Theme.background)
                }
                .frame(maxWidth: .infinity)
                .id(page)
        }
        // Both columns, the list and the page beside it.
        .palettePage()
        .screenTitle("Settings")
        .paletteBar()
    }
}

/// The rows of the first page, in their groups. `selectable` makes each a
/// tagged row for a list with a selection; otherwise each is a link.
private struct SettingsMapRows: View {
    var selectable = false

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Section {
            row(.account) { SettingsAccountCard() }
        }

        Section {
            row(.appearance)
        }

        Section("Playing") {
            row(.video)
            row(.audio)
            row(.subtitles)
            if app.hasAudio {
                row(.music)
            }
            row(.liveTV)
        }

        Section {
            Button {
                Task { await SyncPlayCoordinator.shared.choose() }
            } label: {
                HStack(spacing: 12) {
                    SettingsTile(page: .about, symbol: "person.2.fill", tint: Color(hex: 0x7C3AED))
                    Text("SyncPlay")
                        .foregroundStyle(Theme.text)
                    Spacer(minLength: 12)
                    Text(SyncPlayCopy.status)
                        .foregroundStyle(Theme.textDim)
                        .lineLimit(1)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier(TestID.Settings.syncPlay)
        } header: {
            Text("Watch Together")
        } footer: {
            Text(SyncPlayCopy.about)
        }

        // Storage is Downloads and the library copy on one page, and the
        // watch is the one row with no counterpart in the Linux app's list.
        Section {
            row(.downloads)
            if UIDevice.current.userInterfaceIdiom == .phone {
                row(.watch)
            }
        }

        // Last: the switch between the two modes, and the first-run setup
        // again.
        Section {
            Toggle(Copy.advancedMode.name ?? "", isOn: $prefs.advancedMode)
                .accessibilityIdentifier(TestID.Settings.advancedMode)
            Button(Copy.runSetupAgain.name ?? "") { app.showsIntro = true }
                .accessibilityIdentifier(TestID.Intro.runAgain)
        } footer: {
            SettingsFooter(Copy.advancedMode, Copy.runSetupAgain)
        }
    }

    /// A page's row: a link to it, or a selectable row standing for it. A
    /// row is the page's tile and name and nothing else: each page holds too
    /// much now for a word or two beside its name to stand for it.
    @ViewBuilder
    private func row(_ page: SettingsPage) -> some View {
        row(page) { SettingsRow(page: page) }
    }

    @ViewBuilder
    private func row<Label: View>(_ page: SettingsPage, @ViewBuilder label: () -> Label) -> some View {
        if selectable {
            label().accessibilityIdentifier(TestID.Settings.pageLink(page.rawValue)).tag(page)
        } else {
            // By value, as the pages these open push theirs — see
            // `SettingsRoute.page`.
            NavigationLink(value: Route.settings(.page(page))) {
                label()
            }
            .accessibilityIdentifier(TestID.Settings.pageLink(page.rawValue))
        }
    }
}

/// The page a first-page row opens.
struct SettingsPageView: View {
    let page: SettingsPage
    /// `menu` for what the page's Advanced row opens. Only the pages that
    /// have an advanced row on a phone have one: Account (the dashboard),
    /// Video, Audio (the equalizer), Music, Live TV and Storage.
    var part: SettingsPart = .page

    var body: some View {
        switch page {
        case .account: AccountSettingsPage(part: part)
        case .appearance: AppearanceSettingsPage()
        case .video: VideoSettingsPage(part: part)
        case .audio: AudioSettingsPage(part: part)
        case .subtitles: SubtitlesSettingsPage()
        case .music: MusicSettingsPage(part: part)
        case .liveTV: LiveTVSettingsPage(part: part)
        case .downloads: DownloadsSettingsPage(part: part)
        case .libraryCopy: LibraryCopySettingsPage()
        case .watch: WatchSettingsView()
        case .about: AboutSettingsPage()
        }
    }
}

/// The page a `Route.settings` opens — see `SettingsRoute`.
struct SettingsRouteView: View {
    let route: SettingsRoute

    var body: some View {
        switch route {
        case .page(let page): SettingsPageView(page: page).settingsPushed(page.title)
        case .advancedMenu(let page):
            SettingsPageView(page: page, part: .menu).settingsPushed(Copy.advancedMenu.name ?? "")
        case .appIcon: AppIconSettingsView()
        case .tabBar: TabBarSettingsView()
        case .syncMeasure: SyncMeasureEntry()
        case .equalizer: EqualizerSettingsPage().settingsPushed(Copy.equalizer.name ?? "")
        case .stationMix: StationMixSettingsPage()
        case .customPlaylist: CustomPlaylistSettingsPage()
        case .admin, .adminLog, .adminTask, .adminUser, .adminUserPart,
             .adminLibrary, .adminLibraryOptions, .adminPlugin, .adminCatalog, .adminPackage, .adminRepositories:
            AdminRouteView(route: route)
        }
    }
}

extension View {
    /// What a settings page wears when it is pushed onto the stack rather than
    /// shown beside the list: its title in the bar, the bar in the app's
    /// colour, and room at the foot for the mini player.
    func settingsPushed(_ title: String) -> some View {
        self
            .screenTitle(title)
            .paletteBar()
            .palettePage()
            .clearsBottomChrome()
    }
}

/// A first-page row: the page's tile, its name, and where it stands.
///
/// The name has the room and the value gives way: a long value is cut short
/// rather than pushing the name into the tile or wrapping it under the value.
struct SettingsRow: View {
    let page: SettingsPage
    var value: String?

    var body: some View {
        HStack(spacing: 12) {
            SettingsTile(page: page)
            Text(page.title)
                .foregroundStyle(Theme.text)
                .layoutPriority(1)
            Spacer(minLength: 12)
            if let value, !value.isEmpty {
                Text(value)
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A page's symbol on a rounded square of its colour, the way the system's
/// Settings marks its rows.
struct SettingsTile: View {
    let page: SettingsPage
    var symbol: String?
    var tint: Color?
    var size: CGFloat = 29

    var body: some View {
        Image(systemName: symbol ?? page.symbol)
            .font(.system(size: size * 0.52, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint ?? page.tint, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The first row: who is signed in, where, and whether the server answered.
struct SettingsAccountCard: View {
    @Environment(JellyfinClient.self) private var client

    var body: some View {
        HStack(spacing: 14) {
            if let session = client.session {
                AccountAvatar(account: session, size: 48)
                // The state beside the name rather than beside both lines, so
                // the server's address has the card's whole width under them.
                // In the iPad's 320-point list column, or at the larger text
                // sizes on a phone, the pill took that width from the address
                // and cut it to "medi…glass".
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(session.userName.isEmpty ? "Unnamed user" : session.userName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        StatusPill(text: client.isOffline ? "Offline" : "Connected", tone: client.isOffline ? .warn : .ok)
                    }
                    Text(session.serverLabel)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                SettingsTile(page: .account, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not connected")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text("No Jellyfin server is signed in.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                }
                Spacer(minLength: 8)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Under a section: the sentences about the controls in it, a paragraph each.
private struct SettingsFooter: View {
    let notes: [SettingNote]

    init(_ notes: SettingNote...) { self.notes = notes }
    init(notes: [SettingNote]) { self.notes = notes }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notes) { note in
                Text(note.text)
            }
        }
    }
}

/// The foot of a page: in basic mode, the row that opens the page's advanced
/// settings; on the menu it opens, why they can't be changed there. Nothing
/// in advanced mode, where they are on the page itself.
private struct AdvancedMenuSection: View {
    let page: SettingsPage
    let part: SettingsPart
    @Environment(Preferences.self) private var prefs

    var body: some View {
        if part.linksToMenu(prefs) {
            Section {
                NavigationLink(value: Route.settings(.advancedMenu(page))) {
                    Text(Copy.advancedMenu.name ?? "")
                }
                .accessibilityIdentifier(TestID.Settings.advancedMenu(page.rawValue))
            }
        } else if part == .menu, !prefs.advancedMode {
            Section {} footer: {
                SettingsFooter(Copy.advancedMenu)
                    .accessibilityIdentifier(TestID.Settings.advancedMenuNote)
            }
        }
    }
}

extension View {
    /// A page's anchor: its own, or its advanced menu's.
    fileprivate func settingsAnchor(_ page: SettingsPage, _ part: SettingsPart) -> some View {
        testAnchor(part == .menu ? TestID.Settings.advancedMenuRoot(page.rawValue) : TestID.Settings.pageRoot(page.rawValue))
    }
}

// MARK: - The pages

private struct AccountSettingsPage: View {
    var part: SettingsPart = .page
    @Environment(Preferences.self) private var prefs
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    @State private var isSigningOut = false
    @State private var confirmSignOut = false

    var body: some View {
        // The server dashboard, for an administrator; nothing for anyone
        // else. Never held: its pages are the server's settings, not this
        // app's.
        if part == .menu {
            Form { AdminSection() }
                .formStyle(.grouped)
                .settingsAnchor(.account, part)
        } else {
            page
        }
    }

    private var page: some View {
        Form {
            // First, above the facts about the connection: who is signed in
            // is what this page is opened to change.
            if client.session != nil { AccountsSection() }
            Section {
                if let session = client.session {
                    LabeledContent("Signed in as", value: session.userName)
                        .accessibilityIdentifier(TestID.Settings.accountSignedInAs)
                        .note(Copy.signedInAs)
                    LabeledContent("Server") {
                        Text(session.server)
                            .foregroundStyle(Theme.textDim)
                            .textSelection(.enabled)
                            .accessibilityIdentifier(TestID.Settings.accountServer)
                    }
                    LabeledContent("Connection") {
                        StatusPill(text: session.secure ? "HTTPS" : "HTTP", tone: session.secure ? .ok : .warn)
                            .accessibilityIdentifier(TestID.Settings.accountConnection)
                    }
                    .note(Copy.connection(secure: session.secure))
                    LabeledContent("Server identity") {
                        StatusPill(
                            text: session.serverId != nil ? "Pinned" : "Unpinned",
                            tone: session.serverId != nil ? .ok : .warn
                        )
                        .accessibilityIdentifier(TestID.Settings.accountIdentity)
                    }
                    .note(Copy.identity(pinned: session.serverId != nil))
                    LabeledContent(Copy.accessToken.name ?? "") {
                        StatusPill(text: "Keychain", tone: .ok)
                            .accessibilityIdentifier(TestID.Settings.accountAccessToken)
                    }
                    .note(Copy.accessToken)
                    LabeledContent("Status") {
                        StatusPill(
                            text: client.isOffline ? "Offline" : "Connected",
                            tone: client.isOffline ? .warn : .ok
                        )
                        .accessibilityIdentifier(TestID.Settings.accountStatus)
                    }
                    .note(Copy.status)
                } else {
                    Text("Not connected").foregroundStyle(Theme.textDim).accessibilityIdentifier(TestID.Settings.accountNotConnected)
                }
            } header: {
                Text("Server")
            }

            if client.session != nil {
                SeerrSettingsSection()
                QuickConnectApproveSection()
                if prefs.advancedMode {
                    AdminSection()
                } else if client.isAdministrator {
                    AdvancedMenuSection(page: .account, part: part)
                }
                Section {
                    Button(role: .destructive) {
                        confirmSignOut = true
                    } label: {
                        if isSigningOut {
                            HStack { ProgressView().controlSize(.small); Text("Signing out…") }
                        } else {
                            Text("Sign out")
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.signOut)
                    .disabled(isSigningOut)
                    // On the button, so that where the system draws it as a
                    // popover it points at what was pressed, not the page's top.
                    .confirmationDialog(client.session?.signOutQuestion ?? "Sign out?",
                                        isPresented: $confirmSignOut, titleVisibility: .visible) {
                        Button("Sign out", role: .destructive) {
                            Task {
                                isSigningOut = true
                                await app.signOut()
                                isSigningOut = false
                            }
                        }
                        .accessibilityIdentifier(TestID.Settings.signOutConfirm)
                        Button("Cancel", role: .cancel) {}
                            .accessibilityIdentifier(TestID.Settings.signOutCancel)
                    }
                } footer: {
                    SettingsFooter(Copy.signOut)
                }
            }
        }
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("account"))
    }
}

private struct AppearanceSettingsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Preferences.self) private var prefs
    /// Read again on the way back from the picker; nothing announces a change.
    @State private var iconTitle = AppIconChoice.current.title

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Picker(Copy.theme.name ?? "", selection: $prefs.theme) {
                    ForEach(ThemePref.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.theme, $0.rawValue)).tag($0) }
                }
                .accessibilityIdentifier(TestID.Settings.theme)
            } footer: {
                SettingsFooter(Copy.theme)
            }

            Section {
                if UIApplication.shared.supportsAlternateIcons {
                    NavigationLink(value: Route.settings(.appIcon)) {
                        LabeledContent("App Icon", value: iconTitle)
                    }
                    .accessibilityIdentifier(TestID.Settings.appIcon)
                }
                NavigationLink(value: Route.settings(.tabBar)) {
                    LabeledContent(app.usesSidebar ? "Sidebar" : "Tab Bar",
                                   value: prefs.tabBarOrder.isEmpty ? "Default" : "Custom")
                }
                .accessibilityIdentifier(TestID.Settings.tabBar)
            } footer: {
                Text(app.usesSidebar
                     ? "The order of the sidebar."
                     : "Which tabs show, and in what order. The rest are under More.")
            }

            Section {
                Toggle(Copy.hideContinueMovies.name ?? "", isOn: $prefs.hidesContinueWatchingMovies)
                    .accessibilityIdentifier(TestID.Settings.hideContinueMovies)
                Toggle(Copy.hideContinueShows.name ?? "", isOn: $prefs.hidesContinueWatchingShows)
                    .accessibilityIdentifier(TestID.Settings.hideContinueShows)
            } header: {
                Text("Home")
            } footer: {
                SettingsFooter(Copy.hideContinueMovies, Copy.hideContinueShows)
            }

            Section {
                Picker(Copy.nextUpDays.name ?? "", selection: $prefs.nextUpDays) {
                    ForEach(Preferences.nextUpDayChoices, id: \.self) { Text(Preferences.nextUpDaysLabel($0)).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.nextUpDays, "\($0)")).tag($0) }
                }
                .accessibilityIdentifier(TestID.Settings.nextUpDays)
                Toggle(Copy.nextUpInProgress.name ?? "", isOn: $prefs.nextUpIncludesInProgress)
                    .accessibilityIdentifier(TestID.Settings.nextUpInProgress)
                Toggle(Copy.nextUpRewatching.name ?? "", isOn: $prefs.nextUpRewatching)
                    .accessibilityIdentifier(TestID.Settings.nextUpRewatching)
            } header: {
                Text("Next Up")
            } footer: {
                SettingsFooter(Copy.nextUpDays, Copy.nextUpInProgress, Copy.nextUpRewatching)
            }

            Section {
                Toggle("Sync settings with iCloud", isOn: SettingsView.cloudSyncBinding)
                    .accessibilityIdentifier(TestID.Settings.cloudSync)
                    .disabled(!prefs.cloudIsAvailable)
            } header: {
                Text("iCloud")
            } footer: {
                Text(prefs.cloudIsAvailable ? Copy.cloudSync.summary : Copy.cloudUnavailable.text)
            }

            AboutSections(titled: true)
        }
        .formStyle(.grouped)
        .onAppear { iconTitle = AppIconChoice.current.title }
        .testAnchor(TestID.Settings.pageRoot("appearance"))
    }
}

private struct VideoSettingsPage: View {
    var part: SettingsPart = .page
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            if part.showsAdvanced(prefs) {
                // The same choice as the player's Quality card, and the same
                // place it is kept: Auto, or one rung held for every stream.
                // Auto and every rung below the original are the server
                // converting video: greyed out, under the words, while it
                // won't for this account, and the row shows what plays.
                let access = TranscodeAccess.shared.rights
                Section {
                    Picker(Copy.defaultQuality.name ?? "", selection: TranscodeChoice.streamingQuality) {
                        Text("Auto").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoQuality, "auto")).tag(PlayerModel.QualitySelection.auto)
                            .transcodeGated(!access.streamingQualityChoices)
                        ForEach(Quality.choices, id: \.label) {
                            Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoQuality, "\($0.maxBitrate ?? 0)")).tag(PlayerModel.QualitySelection.stream($0.maxBitrate))
                                .transcodeGated($0.maxBitrate != nil && !access.streamingQualityChoices)
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.videoQuality)
                    if !access.streamingQualityChoices {
                        TranscodeUnavailableCaption(id: TestID.Transcode.settingsStreaming)
                    }
                    Toggle(Copy.speedCheck.name ?? "", isOn: $prefs.speedCheck)
                        .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
                        .disabled(!access.adaptiveQuality(wanted: prefs.adaptiveQuality))
                } header: {
                    Text("Quality")
                } footer: {
                    SettingsFooter(Copy.defaultQualityAuto, Copy.speedCheck)
                }
                .disabled(!prefs.advancedMode)
            }

            if part.showsBasic {
                Section {
                    Toggle(Copy.resume.name ?? "", isOn: $prefs.resumePlayback)
                        .accessibilityIdentifier(TestID.Settings.videoResume)
                    Toggle(Copy.autoplayNext.name ?? "", isOn: $prefs.autoplayNext)
                        .accessibilityIdentifier(TestID.Settings.videoAutoplayNext)
                } header: {
                    Text("Playing")
                } footer: {
                    SettingsFooter(Copy.resume, Copy.autoplayNext)
                }
            }

            AdvancedMenuSection(page: .video, part: part)
        }
        .formStyle(.grouped)
        .watchesTranscodeRights()
        .settingsAnchor(.video, part)
    }
}

private struct AudioSettingsPage: View {
    var part: SettingsPart = .page
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            if part.showsBasic {
                languageSection
            }
            // The equalizer is advanced: on the page in advanced mode, held
            // off and greyed in the page's Advanced menu in basic mode.
            if part.showsAdvanced(prefs) {
                Section {
                    NavigationLink(value: Route.settings(.equalizer)) {
                        LabeledContent(Copy.equalizer.name ?? "", value: Equalizer.shared.rowValue)
                    }
                    .accessibilityIdentifier(TestID.Settings.equalizer)
                } header: {
                    Text("Sound")
                } footer: {
                    SettingsFooter(Copy.equalizer)
                }
                .disabled(!prefs.advancedMode)
            }
            if part.showsBasic {
                syncSection
            }
            AdvancedMenuSection(page: .audio, part: part)
        }
        .formStyle(.grouped)
        .settingsAnchor(.audio, part)
    }

    @ViewBuilder
    private var languageSection: some View {
        @Bindable var prefs = prefs
            Section {
                Picker(Copy.audioLanguage.name ?? "", selection: $prefs.audioLanguage) {
                    Text("File's choice").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.audioLanguage, "")).tag("")
                    ForEach(Languages.all, id: \.code) { Text($0.name).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.audioLanguage, $0.code)).tag($0.code) }
                }
                .accessibilityIdentifier(TestID.Settings.audioLanguage)
            } header: {
                Text("Language")
            } footer: {
                SettingsFooter(Copy.audioLanguage)
            }
    }

    @ViewBuilder
    private var syncSection: some View {
            // No audio delay here: a phone has nothing between it and its
            // own speaker to lag. The Apple TV is where the delay is
            // measured and set; the row below is how.
            #if os(iOS)
            Section {
                NavigationLink(value: Route.settings(.syncMeasure)) {
                    Text(Copy.measureSync.name ?? "")
                }
                .accessibilityIdentifier(TestID.Settings.audioMeasureSync)
            } header: {
                Text("Apple TV")
            } footer: {
                SettingsFooter(Copy.measureSync)
            }
            #endif
    }
}

private struct SubtitlesSettingsPage: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Picker("Language", selection: $prefs.subtitleLanguage) {
                    Text("File's choice").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, "")).tag("")
                    Text("Never").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, "off")).tag("off")
                    Text("Forced only").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, TrackPreference.forcedOnly)).tag(TrackPreference.forcedOnly)
                    ForEach(Languages.all, id: \.code) { Text($0.name).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.subtitlesLanguage, $0.code)).tag($0.code) }
                }
                .accessibilityIdentifier(TestID.Settings.subtitlesLanguage)
            } header: {
                Text("Language")
            } footer: {
                SettingsFooter(Copy.subtitleLanguage, Copy.trackMemory)
            }
        }
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("subtitles"))
    }
}

private struct MusicSettingsPage: View {
    var part: SettingsPart = .page
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        let basic = part.showsBasic, advanced = part.showsAdvanced(prefs)
        Form {
            Section {
                if basic {
                    Toggle(Copy.musicAutoplay.name ?? "", isOn: $prefs.musicAutoplay)
                        .accessibilityIdentifier(TestID.Settings.musicAutoplay)
                }
                if advanced {
                    Toggle(Copy.normalizeVolume.name ?? "", isOn: $prefs.normalizeVolume)
                        .accessibilityIdentifier(TestID.Settings.musicNormalizeVolume)
                        .disabled(!prefs.advancedMode)
                }
            } header: {
                Text("Playing")
            } footer: {
                SettingsFooter(notes: (basic ? [Copy.musicAutoplay] : []) + (advanced ? [Copy.normalizeVolume] : []))
            }

            if basic {
                // Off is the server converting sound. While it won't for
                // this account every song comes as its file, so the switch
                // reads on, greyed out, under the words.
                let converts = TranscodeAccess.shared.rights.audio
                Section {
                    Toggle(Copy.losslessOnCellular.name ?? "", isOn: converts ? $prefs.losslessOnCellular : .constant(true))
                        .accessibilityIdentifier(TestID.Settings.musicLosslessOnCellular)
                        .disabled(!converts)
                    if !converts {
                        TranscodeUnavailableCaption(id: TestID.Transcode.settingsLossless)
                    }
                } header: {
                    Text("Streaming")
                } footer: {
                    SettingsFooter(Copy.losslessOnCellular)
                }
            }

            if advanced {
                Section {
                    Picker(Copy.mixSource.name ?? "", selection: $prefs.mixSource) {
                        ForEach(MixSource.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.musicMixSource, $0.rawValue)).tag($0) }
                    }
                    .accessibilityIdentifier(TestID.Settings.musicMixSource)
                    .disabled(!prefs.advancedMode)
                } header: {
                    Text("Mixes")
                } footer: {
                    SettingsFooter(Copy.mixSource)
                }
            }

            Section {
                if advanced {
                    Toggle(Copy.musicRomanize.name ?? "", isOn: $prefs.musicRomanizeNames)
                        .accessibilityIdentifier(TestID.Settings.musicRomanize)
                        .disabled(!prefs.advancedMode)
                }
                if basic {
                    NavigationLink(value: Route.settings(.stationMix)) {
                        LabeledContent(Copy.stationMix.name ?? "", value: prefs.mixPoints.presetName)
                    }
                    .accessibilityIdentifier(TestID.Settings.musicStationMix)
                }
            } header: {
                Text("Stations")
            } footer: {
                SettingsFooter(notes: (advanced ? [Copy.musicRomanize] : []) + (basic ? [Copy.stationMix] : []))
            }

            AdvancedMenuSection(page: .music, part: part)
        }
        .formStyle(.grouped)
        .watchesTranscodeRights()
        .settingsAnchor(.music, part)
    }
}

private struct LiveTVSettingsPage: View {
    var part: SettingsPart = .page
    @Environment(AppModel.self) private var app
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            if part.showsAdvanced(prefs) {
                Section {
                    Picker(Copy.liveTVSource.name ?? "", selection: $prefs.liveTVSource) {
                        ForEach(LiveTVSource.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.liveTVSource, $0.rawValue)).tag($0) }
                    }
                    .accessibilityIdentifier(TestID.Settings.liveTVSource)
                    .disabled(!prefs.advancedMode)
                } header: {
                    Text("Source")
                } footer: {
                    SettingsFooter(Copy.liveTVSource)
                }

                if prefs.liveTVSource == .custom {
                    Section {
                        NavigationLink(value: Route.settings(.customPlaylist)) {
                            LabeledContent("Custom playlist", value: Self.host(of: prefs.iptvPlaylistURL) ?? "Not set")
                        }
                        .accessibilityIdentifier(TestID.Settings.liveTVCustomPlaylist)
                    } footer: {
                        // What the playlist and guide actually produced, last time
                        // they were read — see the Mac's page for why.
                        if let summary = LiveTVStore.shared.summary {
                            Text("Last read: " + SettingsView.playlistSummary(summary) + ".")
                                .accessibilityIdentifier(TestID.Settings.liveTVPlaylistSummary)
                        } else {
                            Text("The playlist and guide addresses, and how often they refresh.")
                        }
                    }
                }
            }

            if part.showsBasic {
                Section {
                    Button(Copy.refreshNow.name ?? "") {
                        prefs.liveTVRefreshToken += 1
                        app.toast("Refreshing Live TV…", tone: .info)
                    }
                    .accessibilityIdentifier(TestID.Settings.liveTVRefreshNow)
                } footer: {
                    SettingsFooter(Copy.refreshNow)
                }
            }

            AdvancedMenuSection(page: .liveTV, part: part)
        }
        .formStyle(.grouped)
        .settingsAnchor(.liveTV, part)
    }

    /// The server a URL names, for a row with no room for the whole address.
    private static func host(of url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed)?.host ?? trimmed
    }
}

private struct CustomPlaylistSettingsPage: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                TextField("https://example.com/playlist.m3u", text: $prefs.iptvPlaylistURL)
                    .accessibilityIdentifier(TestID.Settings.liveTVPlaylistURL)
                    .textFieldStyle(.plain)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text(Copy.iptvPlaylist.name ?? "")
            } footer: {
                SettingsFooter(Copy.iptvPlaylist)
            }

            Section {
                TextField("Optional", text: $prefs.iptvGuideURL)
                    .accessibilityIdentifier(TestID.Settings.liveTVGuideURL)
                    .textFieldStyle(.plain)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text(Copy.iptvGuide.name ?? "")
            } footer: {
                SettingsFooter(Copy.iptvGuide)
            }

            Section {
                TextField(Preferences.defaultIPTVUserAgent, text: $prefs.iptvUserAgent)
                    .accessibilityIdentifier(TestID.Settings.liveTVUserAgent)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker(Copy.iptvRefresh.name ?? "", selection: $prefs.iptvRefreshMinutes) {
                    ForEach(SettingsView.iptvRefreshChoices, id: \.minutes) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.liveTVRefreshInterval, "\($0.minutes)")).tag($0.minutes) }
                }
                .accessibilityIdentifier(TestID.Settings.liveTVRefreshInterval)
            } header: {
                Text("Fetching")
            } footer: {
                SettingsFooter(Copy.iptvUserAgent, Copy.iptvRefresh)
            }

            Section {
                ArtworkProbeRow()
            } header: {
                Text("Channel artwork")
            } footer: {
                SettingsFooter(Copy.artworkProbe)
            }
        }
        .formStyle(.grouped)
        .screenTitle("Custom playlist")
        .paletteBar()
        .palettePage()
        .testAnchor(TestID.Settings.pageRoot("customPlaylist"))
    }
}

private struct DownloadsSettingsPage: View {
    var part: SettingsPart = .page
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        let basic = part.showsBasic, advanced = part.showsAdvanced(prefs)
        Form {
            if basic {
                Section {
                    // Everything but Original is the server converting video.
                    Picker("Download quality", selection: TranscodeChoice.downloadQuality) {
                        ForEach(DownloadQualities.all) {
                            Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsQuality, TestID.key($0.label))).tag($0.label)
                                .transcodeGated(!$0.original && !TranscodeAccess.shared.rights.video)
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.downloadsQuality)
                    if !TranscodeAccess.shared.rights.downloads {
                        DownloadUnavailableCaption()
                    } else if !TranscodeAccess.shared.rights.video {
                        TranscodeUnavailableCaption(id: TestID.Transcode.settingsDownloads)
                    }
                } header: {
                    Text("Quality")
                } footer: {
                    Text("Original keeps the server's file. The rest are converted to fit.")
                }
            }

            if advanced {
                Section {
                    Picker(Copy.downloadAudioLanguage.name ?? "", selection: $prefs.downloadAudioLanguage) {
                        ForEach(Languages.downloadAudioChoices, id: \.code) {
                            Text($0.code.isEmpty ? "File's choice" : $0.name)
                                .accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsAudioLanguage, $0.code)).tag($0.code)
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.downloadsAudioLanguage)
                    .disabled(!prefs.advancedMode)
                } header: {
                    Text("Language")
                } footer: {
                    SettingsFooter(Copy.downloadAudioLanguage)
                }
            }

            Section {
                if basic {
                    Stepper(value: $prefs.downloadConcurrency, in: 1...Preferences.maxDownloadConcurrency) {
                        HStack {
                            Text(Copy.concurrency.name ?? "")
                            Spacer()
                            Text("\(prefs.downloadConcurrency)")
                                .foregroundStyle(Theme.textDim)
                                .monospacedDigit()
                                .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.downloadsConcurrency))
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.downloadsConcurrency)
                }
                if advanced {
                    Stepper(value: $prefs.transcodesAtOnce, in: 1...max(1, prefs.downloadConcurrency)) {
                        HStack {
                            Text(Copy.transcodesAtOnce.name ?? "")
                            Spacer()
                            Text("\(prefs.transcodesAtOnce)")
                                .foregroundStyle(Theme.textDim)
                                .monospacedDigit()
                                .accessibilityIdentifier(TestID.Settings.value(TestID.Downloads.transcodesAtOnce))
                        }
                    }
                    .accessibilityIdentifier(TestID.Downloads.transcodesAtOnce)
                    .disabled(!prefs.advancedMode || !TranscodeAccess.shared.rights.video)
                    if !TranscodeAccess.shared.rights.video {
                        TranscodeUnavailableCaption(id: TestID.Transcode.settingsTranscodesAtOnce)
                    }
                }
                if basic {
                    Toggle(Copy.wifiOnly.name ?? "", isOn: $prefs.downloadsWiFiOnly)
                        .accessibilityIdentifier(TestID.Settings.downloadsWifiOnly)
                }
            } header: {
                Text("Transfers")
            } footer: {
                SettingsFooter(notes: (basic ? [Copy.concurrency] : []) + (advanced ? [Copy.transcodesAtOnce] : [])
                               + (basic ? [Copy.wifiOnly] : []))
            }

            // Its switch is held in basic mode; Sync now and Delete are not.
            if advanced { LibraryCopySections(titled: true) }

            AdvancedMenuSection(page: .downloads, part: part)
        }
        .formStyle(.grouped)
        .watchesTranscodeRights()
        .settingsAnchor(.downloads, part)
    }
}

/// The library copy on a page of its own, for anywhere that still links to it.
private struct LibraryCopySettingsPage: View {
    var body: some View {
        Form {
            LibraryCopySections()
        }
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("libraryCopy"))
    }
}

/// The library copy's sections: the switch, and while it is on, what the copy
/// is doing and the two things that can be done to it. `titled` gives the
/// first a heading, for the Storage page, where it follows Downloads.
private struct LibraryCopySections: View {
    @Environment(Preferences.self) private var prefs
    @State private var confirmDelete = false

    var titled = false

    var body: some View {
        @Bindable var prefs = prefs
        let index = LibraryIndex.shared
        Section {
            Toggle(Copy.libraryCopy.name ?? "", isOn: $prefs.keepsLibraryCopy)
                .accessibilityIdentifier(TestID.Settings.libraryCopyKeep)
                .onChange(of: prefs.keepsLibraryCopy) { _, on in LibraryIndex.shared.setEnabled(on) }
                .disabled(!prefs.advancedMode)
        } header: {
            if titled { Text("Library copy") }
        } footer: {
            SettingsFooter(Copy.libraryCopy)
        }
        if prefs.keepsLibraryCopy {
            Section {
                LabeledContent("Status") {
                    Text(LibraryCopyText.status(index))
                        .foregroundStyle(Theme.textDim)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier(TestID.Settings.libraryCopyStatus)
                }
                LabeledContent("Saved") {
                    Text(LibraryCopyText.contents(index))
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Settings.libraryCopyContents)
                }
            } footer: {
                SettingsFooter(Copy.libraryCopyStatus)
            }
            Section {
                Button(Copy.syncNow.name ?? "") {
                    Task { await LibraryIndex.shared.sync(force: true) }
                }
                .accessibilityIdentifier(TestID.Settings.libraryCopySyncNow)
                .disabled(index.isSyncing)
                Button(Copy.deleteCopy.name ?? "", role: .destructive) {
                    confirmDelete = true
                }
                .accessibilityIdentifier(TestID.Settings.libraryCopyDelete)
                // On the button, as Sign out's is, so that it belongs to
                // these sections whichever page they are on.
                .confirmationDialog("Delete the saved copy of your library?",
                                    isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { LibraryIndex.shared.wipe() }
                        .accessibilityIdentifier(TestID.Settings.libraryCopyDeleteConfirm)
                    Button("Cancel", role: .cancel) {}
                        .accessibilityIdentifier(TestID.Settings.libraryCopyDeleteCancel)
                } message: {
                    Text(Copy.deleteCopy.text)
                }
            } footer: {
                SettingsFooter(Copy.syncNow, Copy.deleteCopy)
            }
        }
    }
}

private struct StationMixSettingsPage: View {
    var body: some View {
        Form {
            StationMixSection()
        }
        .formStyle(.grouped)
        .screenTitle(Copy.stationMix.name ?? "")
        .paletteBar()
        .palettePage()
        .testAnchor(TestID.Settings.pageRoot("stationMix"))
    }
}

/// About on a page of its own, for anywhere that still links to it.
private struct AboutSettingsPage: View {
    var body: some View {
        Form {
            AboutSections()
        }
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("about"))
    }
}

/// About's sections: the version and the engine, and how the app was made.
/// `titled` gives the first a heading, for the General page, where it is last.
private struct AboutSections: View {
    @Environment(PlayerModel.self) private var player

    var titled = false

    var body: some View {
        Section {
            LabeledContent("Aquarium", value: "\(Bundle.appVersion) (\(Bundle.appBuild))")
                .accessibilityIdentifier(TestID.Settings.aboutVersion)
            LabeledContent("Playback engine", value: player.engineDescription)
                .accessibilityIdentifier(TestID.Settings.aboutEngine)
        } header: {
            if titled { Text("About") }
        } footer: {
            SettingsFooter(Copy.playbackEngine)
        }
        DiagnosticLogSection()
        Section {
            Text(Copy.about.text)
                .font(.caption)
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(TestID.Settings.aboutText)
        }
    }
}
#endif

#if !os(tvOS)
/// Everyone signed in on this device: tap to become them, swipe (or press
/// and hold, or right-click) to sign one out of it.
///
/// On a Mac, the Users & Groups pattern instead: a table with + and − under
/// it, a Switch button for the selected row, and a double-click that does the
/// same.
struct AccountsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    #if os(macOS)
    @State private var selected: String?
    @State private var removing: SavedSession?

    private var selectedAccount: SavedSession? {
        client.accounts.first { $0.accountKey == selected }
    }

    private func isCurrent(_ account: SavedSession) -> Bool {
        account.accountKey == client.session?.accountKey
    }

    private func switchTo(_ account: SavedSession) {
        guard !isCurrent(account) else { return }
        Task { await app.switchAccount(to: account) }
    }

    var body: some View {
        Section {
            List(client.accounts, id: \.accountKey, selection: $selected) { account in
                HStack(spacing: 10) {
                    AccountAvatar(account: account, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.userName.isEmpty ? "Unnamed user" : account.userName)
                            .accessibilityIdentifier(TestID.Settings.account(account.accountKey))
                        Text(account.serverLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if isCurrent(account) {
                        Text("Signed In")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier(TestID.Settings.accountSignedInMark(account.accountKey))
                    } else if app.switchingTo?.accountKey == account.accountKey {
                        ProgressView().controlSize(.small).accessibilityIdentifier(TestID.Settings.accountSwitching(account.accountKey))
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.bordered)
            .frame(height: CGFloat(min(max(client.accounts.count, 1), 5)) * 40 + 2)
            .contextMenu(forSelectionType: String.self) { keys in
                if let account = client.accounts.first(where: { keys.contains($0.accountKey) }) {
                    Button("Switch to \(account.userName)") { switchTo(account) }
                        .accessibilityIdentifier(TestID.Settings.accountSwitch(account.accountKey))
                        .disabled(isCurrent(account) || app.switchingTo != nil)
                    Button("Sign Out of This Mac…", role: .destructive) { removing = account }
                        .accessibilityIdentifier(TestID.Settings.accountRemove(account.accountKey))
                        .disabled(isCurrent(account))
                }
            } primaryAction: { keys in
                if let account = client.accounts.first(where: { keys.contains($0.accountKey) }) { switchTo(account) }
            }
            .testAnchor(TestID.Settings.accountsList)
            HStack(spacing: 0) {
                Button {
                    // The sign-in sheet is the main window's (see
                    // `RootView`), so that window comes forward to show it —
                    // opened again if it was closed. Left where it was, the
                    // sheet opened behind Settings, or not at all until the
                    // main window next appeared.
                    MacMainWindow.show()
                    app.isAddingAccount = true
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 14, height: 14)
                }
                .help("Add Account… — " + SettingsCopy.addAccount.text)
                .accessibilityLabel("Add Account")
                .accessibilityIdentifier(TestID.Settings.addAccount)
                Button {
                    if let account = selectedAccount { removing = account }
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 14, height: 14)
                }
                .disabled(selectedAccount == nil || selectedAccount.map(isCurrent) == true)
                .help("Sign the selected account out of this Mac.")
                .accessibilityLabel("Remove Account")
                .accessibilityIdentifier(TestID.Settings.removeSelectedAccount)
                Spacer()
                Button("Switch") {
                    if let account = selectedAccount { switchTo(account) }
                }
                .disabled(selectedAccount == nil || selectedAccount.map(isCurrent) == true || app.switchingTo != nil)
                .help("Switch to the selected account. No password needed.")
                .accessibilityIdentifier(TestID.Settings.switchSelectedAccount)
            }
            .controlSize(.small)
            .confirmationDialog("Sign \(removing?.userName ?? "this account") out of this Mac?",
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { account in
                Button("Sign Out", role: .destructive) { Task { await app.remove(account) } }
                    .accessibilityIdentifier(TestID.Settings.removeAccountConfirm)
                Button("Cancel", role: .cancel) {}
                    .accessibilityIdentifier(TestID.Settings.removeAccountCancel)
            } message: { _ in
                Text("Signing in again will ask for the password.")
            }
        } header: {
            Text("Accounts")
        } footer: {
            Text(client.accounts.count > 1
                 ? "Select an account and click Switch, or double-click it. " + SettingsCopy.accounts.summary
                 : SettingsCopy.accounts.summary)
        }
    }
    #else
    var body: some View {
        Section {
            ForEach(client.accounts, id: \.accountKey) { account in
                let isCurrent = account.accountKey == client.session?.accountKey
                Button {
                    Task { await app.switchAccount(to: account) }
                } label: {
                    AccountRow(account: account, isCurrent: isCurrent)
                }
                .buttonStyle(.plain)
                .disabled(app.switchingTo != nil)
                .accessibilityIdentifier(TestID.Settings.account(account.accountKey))
                .contextMenu {
                    if !isCurrent {
                        Button("Sign Out of This Device", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            Task { await app.remove(account) }
                        }
                        .accessibilityIdentifier(TestID.Settings.accountRemove(account.accountKey))
                    }
                }
                #if os(iOS)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !isCurrent {
                        Button("Sign Out", role: .destructive) {
                            Task { await app.remove(account) }
                        }
                        .accessibilityIdentifier(TestID.Settings.accountRemove(account.accountKey))
                    }
                }
                #endif
            }
            Button {
                app.isAddingAccount = true
            } label: {
                Label("Add Account…", systemImage: "person.badge.plus")
            }
            .accessibilityIdentifier(TestID.Settings.addAccount)
            .note(SettingsCopy.addAccount)
        } header: {
            Text("Accounts")
        } footer: {
            if client.accounts.count > 1 {
                Text("Tap an account to switch to it.")
            }
        }
    }
    #endif
}

/// The points stations are weighed by: a preset, then a stepper a dial. A
/// dial can only go as high as the budget has points left, so spending on one
/// is taking from another.
struct StationMixSection: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        let points = prefs.mixPoints
        let coverage = TagCoverage.recent
        Section {
            Picker(selection: preset) {
                ForEach(MixPoints.presets, id: \.name) { Text($0.name).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.stationMixPreset, TestID.key($0.name))).tag($0.name) }
                if points.presetName == MixPoints.customName {
                    Text(MixPoints.customName).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.stationMixPreset, TestID.key(MixPoints.customName))).tag(MixPoints.customName)
                }
            } label: {
                #if os(macOS)
                MacSettingLabel(SettingsCopy.mixPreset)
                #else
                Text(SettingsCopy.mixPreset.name ?? "")
                #endif
            }
            .accessibilityIdentifier(TestID.Settings.stationMixPreset)
            .note(SettingsCopy.mixPreset)

            ForEach(MixPoints.Dial.allCases) { dial in
                let note = SettingsCopy.mixDial(dial)
                VStack(alignment: .leading, spacing: 6) {
                    #if os(macOS)
                    LabeledContent {
                        Stepper(value: binding(dial), in: 0...(points[dial] + points.remaining)) {
                            Text("\(points[dial])")
                                .monospacedDigit()
                                .frame(minWidth: 16, alignment: .trailing)
                                .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.stationMixDial(dial.rawValue)))
                        }
                        .accessibilityIdentifier(TestID.Settings.stationMixDial(dial.rawValue))
                    } label: {
                        MacSettingLabel(note)
                    }
                    #else
                    Stepper(value: binding(dial), in: 0...(points[dial] + points.remaining)) {
                        HStack {
                            Text(note.name ?? "")
                            Spacer()
                            Text("\(points[dial])")
                                .foregroundStyle(Theme.textDim)
                                .monospacedDigit()
                                .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.stationMixDial(dial.rawValue)))
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.stationMixDial(dial.rawValue))
                    #endif
                    if let warning = coverage.note(for: dial) {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(TestID.Settings.stationMixDialWarning(dial.rawValue))
                    }
                }
                .note(note)
            }
        } header: {
            Text(SettingsCopy.stationMix.name ?? "")
        } footer: {
            Text("\(SettingsCopy.mixPointsLeft(points)) \(SettingsCopy.stationMix.text)")
                .accessibilityIdentifier(TestID.Settings.stationMixPointsLeft)
        }
    }

    private var preset: Binding<String> {
        Binding(
            get: { prefs.mixPoints.presetName },
            set: { name in
                if let preset = MixPoints.presets.first(where: { $0.name == name }) { prefs.mixPoints = preset.points }
            }
        )
    }

    private func binding(_ dial: MixPoints.Dial) -> Binding<Int> {
        Binding(get: { prefs.mixPoints[dial] }, set: { prefs.mixPoints[dial] = $0 })
    }
}

private extension View {
    /// Attaches the sentences that say what this setting does, as rows of their
    /// own directly under it.
    func note(_ notes: SettingNote...) -> some View {
        Group {
            #if os(macOS)
            // The first sentence is the second line of the control's own
            // label (`MacSettingLabel`); the whole paragraph is here, on
            // hover. Sentences in rows of their own read as settings of
            // their own, and the full paragraphs under every row made the
            // window a wall of grey text.
            self.help(notes.map(\.text).joined(separator: "\n\n"))
            #else
            // In the cell with the control it describes, not a row of its
            // own. As separate rows, a control and its sentence sat either
            // side of a divider with a full row's padding between them, and
            // read as two unrelated settings rather than one and its
            // explanation.
            VStack(alignment: .leading, spacing: 6) {
                self
                ForEach(notes) { note in
                    Text(note.text)
                        .font(.caption)
                        .foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            #endif
        }
    }
}

/// "Why is the channel column empty?", answered on the device that is asking.
///
/// The causes are not distinguishable from the guide — a playlist that names no
/// artwork, a host that refuses this device, an address that resolves nowhere
/// and a picture in a format nothing here decodes all look like the same grey
/// tile. This fetches a handful of them and prints what actually came back, so
/// the next step is a fact rather than a guess.
private struct ArtworkProbeRow: View {
    @State private var results: [ArtworkProbe.Result] = []
    @State private var isRunning = false
    @State private var hasRun = false

    var body: some View {
        #if os(macOS)
        LabeledContent {
            HStack(spacing: 8) {
                if isRunning { ProgressView().controlSize(.small).accessibilityIdentifier(TestID.Settings.liveTVArtworkBusy) }
                Button(hasRun ? "Check Again" : "Check Now") {
                    Task { await run() }
                }
                .accessibilityIdentifier(TestID.Settings.liveTVArtworkCheck)
                .disabled(isRunning)
            }
        } label: {
            MacSettingLabel(SettingsCopy.artworkProbe, title: "Channel Artwork")
        }
        .note(SettingsCopy.artworkProbe)

        if hasRun, results.isEmpty {
            Text(SettingsView.noChannelsYet)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(TestID.Settings.liveTVArtworkEmpty)
        }

        ForEach(results) { ArtworkProbeResultView(result: $0) }
        #else
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await run() }
            } label: {
                HStack(spacing: 8) {
                    Text(hasRun ? "Check channel artwork again" : "Check channel artwork")
                    if isRunning { ProgressView().controlSize(.small).accessibilityIdentifier(TestID.Settings.liveTVArtworkBusy) }
                }
            }
            .accessibilityIdentifier(TestID.Settings.liveTVArtworkCheck)
            .disabled(isRunning)

            if hasRun, results.isEmpty {
                Text(SettingsView.noChannelsYet)
                    .font(.caption)
                    .foregroundStyle(Theme.textDim)
                    .accessibilityIdentifier(TestID.Settings.liveTVArtworkEmpty)
            }

            ForEach(results) { ArtworkProbeResultView(result: $0) }
        }
        #endif
    }

    private func run() async {
        isRunning = true
        defer {
            isRunning = false
            hasRun = true
        }
        results = await ArtworkProbe.run(channels: ArtworkProbe.playlistChannels(LiveTVStore.shared.channels))
    }
}
#endif

// MARK: - Shared by both pages

/// One channel's line in the artwork check's report.
struct ArtworkProbeResultView: View {
    let result: ArtworkProbe.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(result.ok ? Theme.ok : Theme.warn)
                Text(result.channel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.text)
            }
            if let address = result.address {
                Text(address)
                    .font(.caption2.monospaced())
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Text(result.outcome)
                .font(.caption2)
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .testAnchor(TestID.Settings.liveTVArtworkResult(TestID.key(result.channel)))
    }
}

extension SettingsView {
    /// The delay in the menu's units. Stored in seconds like the player reads
    /// it; chosen in milliseconds like the player names it.
    static var audioDelayBinding: Binding<Int> {
        Binding(
            get: { Int((Preferences.shared.audioDelay * 1000).rounded()) },
            set: { Preferences.shared.audioDelay = Double($0) / 1000 }
        )
    }

    /// The presets, plus whatever is set if it isn't one of them — the value
    /// was nudged ten milliseconds at a time from inside the player, and a
    /// picker showing none of its rows ticked reads as a setting that broke.
    static var audioDelayChoices: [Int] {
        var values = PlayerModel.audioDelays
        let current = audioDelayBinding.wrappedValue
        if !values.contains(current) { values.append(current); values.sort() }
        return values
    }

    /// Auto, or the rung kept in `defaultBitrate`: the Apple TV's Quality
    /// row.
    static var qualityBinding: Binding<PlayerModel.QualitySelection> { TranscodeChoice.streamingQuality }

    static func playlistSummary(_ summary: LiveTVStore.Summary) -> String {
        var lines = ["\(summary.channels) channel\(summary.channels == 1 ? "" : "s")"]
        if summary.withLogos == 0 {
            lines.append("no channel artwork (the playlist has no tvg-logo and the guide no <icon>)")
        } else if summary.withLogos < summary.channels {
            lines.append("\(summary.withLogos) with artwork")
        } else {
            lines.append("all with artwork")
        }
        lines.append("\(summary.programmes) programme\(summary.programmes == 1 ? "" : "s") in the guide")
        return lines.joined(separator: " · ")
    }

    static let noChannelsYet = "No channels loaded yet — open Live TV first, or use Refresh above."

    static let iptvRefreshChoices: [(minutes: Int, label: String)] = [
        (0, "Off"),
        (15, "15 minutes"),
        (30, "30 minutes"),
        (60, "1 hour"),
        (180, "3 hours"),
        (360, "6 hours"),
        (720, "12 hours"),
        (1440, "24 hours"),
    ]
}

/// What the library copy is doing and holding, in the words both Settings
/// pages show.
@MainActor
enum LibraryCopyText {
    static func status(_ index: LibraryIndex) -> String {
        if let p = index.syncProgress {
            return p.total > 0
                ? "Reading \(p.library): \(p.done.formatted()) of \(p.total.formatted())"
                : "Reading \(p.library)…"
        }
        if let a = index.artworkProgress {
            return "Saving artwork: \(a.done.formatted()) of \(a.total.formatted())"
        }
        if let error = index.lastError { return "Last sync failed: \(error)" }
        if let synced = index.lastSynced {
            return "Synced " + relative.localizedString(for: synced, relativeTo: Date())
        }
        return "Not synced yet"
    }

    /// Built once; the line above is redrawn on every step of a sync.
    private static let relative = RelativeDateTimeFormatter()

    static func contents(_ index: LibraryIndex) -> String {
        let size = ByteCountFormatter.string(fromByteCount: index.artworkBytes, countStyle: .file)
        return "\(index.itemCount.formatted()) items · \(size) of artwork"
    }
}

extension Bundle {
    static var appVersion: String {
        main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
    static var appBuild: String {
        main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
}

/// Every setting's name and its line of explanation, in one place, because
/// every version of the page reads them. A name says what the setting does;
/// the line under it adds only what the name can't.
enum SettingsCopy {
    static func connection(secure: Bool) -> SettingNote {
        SettingNote(name: "Connection", text: secure
            ? "Encrypted with HTTPS."
            : "Not encrypted. Anyone on the network can see your sign-in and what you watch.")
    }
    static func identity(pinned: Bool) -> SettingNote {
        SettingNote(name: "Server identity", text: pinned
            ? "Aquarium won't sign in if a different server answers at this address."
            : "Recorded the next time this server answers.")
    }
    static let losslessOnCellular = SettingNote(
        name: "Stream lossless on cellular",
        text: "Off, lossless files are sent as 256 kbps AAC on cellular."
    )
    static let musicAutoplay = SettingNote(
        name: "Keep playing when the queue ends",
        text: "Carries on with a mix based on the last song."
    )
    static let mixSource = SettingNote(
        name: "Mixes made by",
        text: "Aquarium builds its own mix and adapts as you skip. Jellyfin Instant Mix plays the server's as it is. Offline, it's always Aquarium's."
    )
    static let musicRomanize = SettingNote(
        name: "Station names in Latin letters",
        text: "Names a station after its artist in Latin letters where a reliable spelling exists."
    )
    static let stationMix = SettingNote(
        name: "Station mix",
        text: "Share the points between what stations favour."
    )
    static let mixPreset = SettingNote(
        name: "Preset",
        text: "Familiar leans on favourites and most played. Discovery leans on songs you've never played."
    )
    static func mixDial(_ dial: MixPoints.Dial) -> SettingNote {
        switch dial {
        case .artist: SettingNote(name: "Same artist", text: "More by the artist the station started from.")
        case .genre: SettingNote(name: "Same genre", text: "Stays closer to the genre the station started from.")
        case .era: SettingNote(name: "Same era", text: "Stays closer to the years the station started from.")
        case .favorites: SettingNote(name: "Favourites", text: "Starred songs come up more.")
        case .mostPlayed: SettingNote(name: "Most played", text: "Songs you play often come up more.")
        case .discovery: SettingNote(name: "Never played", text: "Songs you've never played come up more.")
        case .surprise: SettingNote(name: "Surprise", text: "A less predictable order.")
        }
    }
    static func mixPointsLeft(_ points: MixPoints) -> String {
        "\(points.remaining) of \(MixPoints.budget) points left."
    }
    static let normalizeVolume = SettingNote(
        name: "Sound check",
        text: "Plays quiet and loud tracks at a similar level."
    )
    static let accessToken = SettingNote(
        name: "Sign-in saved in",
        text: "Your sign-in is kept in the system keychain."
    )
    static let signedInAs = SettingNote(
        name: "Signed in as",
        text: "Watch history and favourites are saved to this account."
    )
    static let server = SettingNote(
        name: "Server",
        text: "Your Jellyfin server's address."
    )
    static let status = SettingNote(
        name: "Status",
        text: "Offline means the server didn't answer the last time Aquarium asked."
    )
    static let accounts = SettingNote(
        name: "Accounts",
        text: "Switching needs no password. Downloads are shared between accounts; one still on its way waits for the account that asked for it."
    )
    static let addAccount = SettingNote(
        name: "Add account",
        text: "Sign in to another user or server without signing this one out."
    )
    static let signOut = SettingNote(
        name: "Sign out",
        text: "Removes this account from this device. With iCloud sync on, it signs you out on your other devices too."
    )
    static let theme = SettingNote(
        name: "Theme",
        text: "The player is always dark."
    )
    static let powerAwareQuality = SettingNote(
        name: "Lower quality when hot or in Low Power Mode",
        text: "Caps streams at 1080p, or 720p when the device is at its thermal limit. Auto quality only."
    )
    static let speedCheck = SettingNote(
        name: "Test connection speed before playing",
        text: "Away from home, starts at the quality your connection can carry instead of stepping down to it. Auto quality only."
    )
    static let defaultQualityAuto = SettingNote(
        text: "Auto plays the best quality your connection allows and adjusts as it goes. Any other choice holds every stream there."
    )
    static let defaultQuality = SettingNote(
        name: "Streaming quality",
        text: "The quality a stream opens at. You can change it in the player."
    )
    static let resume = SettingNote(
        name: "Resume where I left off",
        text: "Off, everything starts from the beginning."
    )
    static let hideContinueMovies = SettingNote(
        name: "Hide movies in Continue Watching",
        text: "Leaves movies off the row. They still resume where you stopped."
    )
    static let hideContinueShows = SettingNote(
        name: "Hide TV shows in Continue Watching",
        text: "Leaves episodes off the row. Next Up still has your shows."
    )
    static let clearAbandoned = SettingNote(
        name: "Clear old unfinished episodes",
        text: "Forgets where you stopped in an episode once you're more than one episode past it and haven't touched it for a month. It stays unwatched."
    )
    static let nextUpDays = SettingNote(
        name: "Keep shows on Next Up for",
        text: "Counted from when you last watched the show. Applies in other Jellyfin apps too."
    )
    static let nextUpInProgress = SettingNote(
        name: "Show part-watched episodes",
        text: "Off, an episode you've started appears only in Continue Watching."
    )
    static let nextUpRewatching = SettingNote(
        name: "Show rewatches",
        text: "Offers the next episode of a show you're watching again, even if you've seen it."
    )
    static let autoplayNext = SettingNote(
        name: "Autoplay next episode",
        text: "Off, the Up Next card still appears but waits for you."
    )
    static let downmix = SettingNote(
        name: "Convert surround to stereo",
        text: "Helps when dialogue is too quiet on headphones or stereo speakers. Applies from the next title."
    )
    static let equalizer = SettingNote(
        name: "Equalizer",
        text: "Shapes the sound with bands you set yourself, presets, or a headphone correction. Songs the server converts for a slow connection play without it."
    )
    static let equalizerMusicOnly = SettingNote(
        name: "Music only",
        text: "Off, videos are equalized too, on the mpv player, which uses more battery. Picture in Picture and AirPlay play without it."
    )
    static let equalizerProfiles = SettingNote(
        name: "Profile",
        text: "Keep a profile for each pair of headphones or speakers. A headphone correction comes in as a text file of filters, or as its text, pasted."
    )
    static let equalizerBands = SettingNote(
        name: "Bands",
        text: "Drag a band's knob up or down, bass on the left and treble on the right. Double-tap a knob to set it back to zero."
    )
    static let equalizerAutoLevel = SettingNote(
        name: "Prevent distortion",
        text: "Lowers the level just enough to make room for what you boost. Off, you set the preamp yourself."
    )
    static let equalizerPreamp = SettingNote(
        name: "Preamp",
        text: "Lowers the level to make room for the boosts, so loud passages don't distort."
    )
    static let audioDelay = SettingNote(
        name: "Audio delay",
        text: "Corrects the lip-sync lag a television or soundbar adds. Applies to everything you play."
    )
    static let measureSync = SettingNote(
        name: "Measure Apple TV sync",
        text: "Times the Apple TV's sync clips with this device's camera and microphone. On the Apple TV, open Settings → Audio sync and press a frame rate's row."
    )
    /// On the Apple TV's Audio sync page and the iPhone's Measure page: a
    /// delay is only right for the mode the television was in when it was
    /// measured.
    static let beforeMeasuring = SettingNote(
        name: "Before you measure",
        text: "For a correct delay at each frame rate, turn on Match Frame Rate on the Apple TV, and keep it on while you watch. Turn off motion clarity or smoothing on the television."
    )
    #if os(tvOS)
    /// The Apple TV's first-page row for its audio sync page.
    static let audioSync = SettingNote(
        name: "Audio sync",
        text: "Sound late behind the picture? Your iPhone measures how late from where you sit, and each frame rate keeps a delay of its own."
    )
    static let syncOnPhone = SettingNote(
        name: "Start on your iPhone",
        text: "The test is run from Aquarium on your iPhone: Settings, then Audio, then Measure Apple TV sync. It walks you through it, then says what to set on each rate's row here."
    )
    /// The row for one of the preset rates, each with a sync clip of its own.
    static func audioDelay(_ rate: PlayerModel.DelayRate) -> SettingNote {
        SettingNote(
            name: "\(rate.name) delay",
            text: "Press to play this rate's test clip and swipe down for the Sync tab: beep before the flash, press −; after, press +. Or use Measure Apple TV sync in the iPhone app."
        )
    }
    #endif
    static let audioLanguage = SettingNote(
        name: "Audio language",
        text: "Used when a video has more than one soundtrack."
    )
    static let subtitleLanguage = SettingNote(
        name: "Subtitles",
        text: "Forced only shows just signs and foreign dialogue. Never keeps subtitles off even when a file turns them on."
    )
    static let forcedOnly = SettingNote(
        name: "Forced subtitles only",
        text: "When the audio is already in your language, shows only signs and foreign dialogue."
    )
    static let trackMemory = SettingNote(
        text: "A track you change during an episode is remembered for that series."
    )
    static let subtitleSize = SettingNote(
        name: "Text size",
        text: "100% is the size the subtitles ask for."
    )
    static let subtitleBackground = SettingNote(
        name: "Background",
        text: "A solid strip stays readable over bright scenes. Burnt-in subtitles don't change."
    )
    static let liveTVSource = SettingNote(
        name: "Source",
        text: "Jellyfin uses the server's own Live TV. A custom playlist plays its streams directly, without the server."
    )
    static let iptvPlaylist = SettingNote(
        name: "M3U playlist URL",
        text: "The channel list. Its tvg tags set each channel's number and logo."
    )
    static let iptvGuide = SettingNote(
        name: "XMLTV guide URL",
        text: "Optional. The schedule, matched to channels by tvg-id."
    )
    static let iptvUserAgent = SettingNote(
        name: "User agent",
        text: "Leave empty unless your provider asks for a specific one."
    )
    static let iptvRefresh = SettingNote(
        name: "Auto-refresh",
        text: "How often the playlist and guide are downloaded again while Live TV is open."
    )
    static let artworkProbe = SettingNote(
        name: "Check channel artwork",
        text: "Fetches a few channel logos and shows what came back, for when logos are missing."
    )
    static let refreshNow = SettingNote(
        name: "Refresh channels and guide now",
        text: "Downloads both again straight away."
    )
    static let framing = SettingNote(
        name: "Framing",
        text: "Fill removes black bars by cropping the edges of the picture."
    )
    #if !os(tvOS)
    static let playbackEngineChoice = SettingNote(
        name: "Playback engine",
        text: "Automatic uses Apple's player and switches to mpv only when a title needs it. Apple uses the least battery; mpv plays any file without converting it."
    )
    static let batterySaver = SettingNote(
        name: "mpv battery saver",
        text: "Simpler picture processing in the mpv engine. Automatic uses it on iPhone and iPad, and on a Mac on battery, in Low Power Mode or running hot."
    )
    #endif
    static let skipInterval = SettingNote(
        name: "Skip by",
        text: "For the skip buttons and a double-tap on either side of the picture."
    )
    static let hideControlsAfter = SettingNote(
        name: "Hide player controls after",
        text: "They stay up while paused."
    )
    static let showsRemainingTime = SettingNote(
        name: "Show time remaining",
        text: "Instead of the total length. Tapping the time in the player switches it too."
    )
    static let downloadAudioLanguage = SettingNote(
        name: "Audio language",
        text: "A converted download keeps one soundtrack, chosen here. Original keeps them all."
    )
    static let concurrency = SettingNote(
        name: "Downloads at once",
        text: "One at a time is easiest on a server that has to convert each."
    )
    static let wifiOnly = SettingNote(
        name: "Only download on Wi-Fi",
        text: "Applies to downloads started from now on."
    )
    static let cloudSync = SettingNote(
        name: "Sync settings with iCloud",
        text: "Your server, sign-in and most settings follow you to your other Apple devices. Signing out on one signs out on all."
    )
    static let libraryCopy: SettingNote = {
        var text = "Pages open straight away and can be browsed offline. Turning this off deletes the copy."
        #if os(tvOS)
        text += " Apple TV may clear it when storage runs low; the next sync rebuilds it."
        #endif
        return SettingNote(name: "Save library on this device", text: text)
    }()
    static let libraryCopyStatus = SettingNote(
        name: "Status",
        text: "The first sync reads the whole library and can take a while."
    )
    static let libraryCopyContents = SettingNote(
        name: "Saved",
        text: "What the copy holds, and the space its artwork takes."
    )
    static let syncNow = SettingNote(
        name: "Sync now",
        text: "Also happens whenever the app opens."
    )
    static let deleteCopy = SettingNote(
        name: "Delete saved library",
        text: "Removes the saved details and artwork from this device. While the setting is on, the next sync downloads them again."
    )
    static let advancedMode = SettingNote(
        name: "Advanced mode",
        text: "Off, each page shows the basics, and its other settings are under Advanced at the foot of the page, set for you. Your own choices are kept and come back when you turn this on."
    )
    /// The row at the foot of a page in basic mode, and what its menu says.
    static let advancedMenu = SettingNote(
        name: "Advanced",
        text: "Aquarium sets these for you in basic mode. To change them, turn on Advanced mode at the bottom of \(modeHome)."
    )
    /// Where the mode's switch is: the first page, or a Mac's General tab.
    #if os(macOS)
    static let modeHome = "Settings › General"
    #else
    static let modeHome = "Settings"
    #endif
    static let runSetupAgain = SettingNote(
        name: "Run Setup Again",
        text: "Opens the short setup you saw when you first signed in, with what you have set now filled in."
    )
    static let transcodesAtOnce = SettingNote(
        name: "Transcoded downloads at a time",
        text: "Transcoding more than one at a time may greatly slow your downloads. Never more than Downloads at once. When you leave Aquarium, more may run together, so the rest don’t wait for you to come back."
    )
    static let cloudUnavailable = SettingNote(
        text: "iCloud isn't available on this device."
    )
    #if !os(tvOS)
    static let diagnosticLog = SettingNote(
        name: "Save diagnostic log",
        text: "Everything the app has logged since it opened. Save it right after a problem, before closing the app. It names your downloads and may name your server; nothing is sent until you share it."
    )
    #endif
    static let about = SettingNote(
        text: "A Jellyfin client written with AI assistance (Anthropic's Claude), directed and tested by one developer, and shared as-is."
    )
    #if os(tvOS)
    static let playbackEngine = SettingNote(
        name: "Playback engine",
        text: "mpv plays the original file whatever its format, so the server rarely has to convert one."
    )
    #else
    static let playbackEngine = SettingNote(
        name: "Playback engine",
        text: "The engine playing now, or the one Settings → Video → Playback engine will pick."
    )
    #endif
}

extension SettingsView {
    /// Off whenever iCloud can't be used, whatever was chosen before. A
    /// disabled switch still drawn *on* read as a feature that was working.
    static var cloudSyncBinding: Binding<Bool> {
        Binding(
            get: { Preferences.shared.syncsAcrossDevices && Preferences.shared.cloudIsAvailable },
            set: { Preferences.shared.syncsAcrossDevices = $0 }
        )
    }
}

// MARK: - The map

/// The pages of Settings: the same ones, in the same order, on every platform,
/// so a setting is on the same page wherever it is looked for and a sentence
/// written about it once is true everywhere.
///
/// A phone and an iPad list them as rows that open pages, and a Mac makes tabs
/// of them — both with Appearance, iCloud and About as General, and Downloads
/// and Library copy sharing Storage, the groups the Linux app has too (on a
/// phone and an iPad `appearance` and `downloads` are those two pages, and
/// are titled so); an Apple TV lists them as rows with the
/// panel describing each. The tile colour and symbol travel with the page.
enum SettingsPage: String, CaseIterable, Identifiable, Sendable, Codable {
    case account, appearance, video, audio, subtitles, music, liveTV, downloads, libraryCopy, watch, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: "Account"
        #if os(iOS)
        case .appearance: "General"
        #else
        case .appearance: "Appearance"
        #endif
        case .video: "Video"
        case .audio: "Audio"
        case .subtitles: "Subtitles"
        case .music: "Music"
        case .liveTV: "Live TV"
        #if os(iOS)
        case .downloads: "Storage"
        #else
        case .downloads: "Downloads"
        #endif
        case .libraryCopy: "Library copy"
        case .watch: "Apple Watch"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle"
        #if os(iOS)
        case .appearance: "gearshape.fill"
        #else
        case .appearance: "circle.lefthalf.filled"
        #endif
        case .video: "play.rectangle.fill"
        case .audio: "speaker.wave.2.fill"
        case .subtitles: "captions.bubble.fill"
        case .music: "music.note"
        case .liveTV: "antenna.radiowaves.left.and.right"
        #if os(iOS)
        case .downloads: "internaldrive.fill"
        #else
        case .downloads: "arrow.down.circle.fill"
        #endif
        case .libraryCopy: "externaldrive.fill"
        case .watch: "applewatch"
        case .about: "info.circle.fill"
        }
    }

    /// The colour behind the symbol: one per page, kept apart from each other
    /// and from the app's accent, so a glance down the list finds the row.
    var tint: Color {
        switch self {
        case .account: Color(hex: 0x3478F6)
        case .appearance: Color(hex: 0xA550A7)
        case .video: Color(hex: 0xE5484D)
        case .audio: Color(hex: 0xF0742A)
        case .subtitles: Color(hex: 0x2A9D8F)
        case .music: Color(hex: 0xEC4899)
        case .liveTV: Color(hex: 0x34A853)
        case .downloads: Color(hex: 0x5B5BD6)
        case .libraryCopy: Color(hex: 0x8E8E93)
        case .watch: Color(hex: 0x3A3A3C)
        case .about: Color(hex: 0x8E8E93)
        }
    }

    /// What the page is about, in a line: the Apple TV's panel while the
    /// selector rests on the row, and the heading beside an iPad's list.
    var note: String {
        switch self {
        case .account: "Who is signed in, the other accounts on this device, and signing out."
        #if os(iOS)
        case .appearance: "Theme, app icon, tab order, what Home and Next Up show, iCloud, and the version."
        #else
        case .appearance: "Theme, app icon, and tab order."
        #endif
        #if os(tvOS)
        case .video: "Streaming quality, framing, autoplay, and the audio language."
        #elseif os(iOS)
        case .video: "Streaming quality, resuming, and autoplay."
        #else
        case .video: "Streaming quality, framing, the player, and the audio language."
        #endif
        #if os(iOS)
        case .audio: "The audio language, and measuring an Apple TV's audio delay."
        case .subtitles: "Subtitle language, or the forced track only."
        #else
        case .audio: "Converting surround to stereo."
        case .subtitles: "Subtitle language, forced subtitles, and how they're drawn."
        #endif
        case .music: "Autoplay, volume, lossless on cellular, and stations."
        case .liveTV: "Channels and guide from Jellyfin, or from your own M3U playlist."
        #if os(iOS)
        case .downloads: "Download quality, audio language, Wi‑Fi, and the library copy."
        #else
        case .downloads: "Download quality, audio language, and Wi‑Fi."
        #endif
        case .libraryCopy: "Save the library on this device so it opens straight away and can be browsed offline."
        case .watch: "Audiobooks and music on your Apple Watch."
        case .about: "The version of Aquarium and its playback engine."
        }
    }
}

#if os(tvOS)
/// The grey value on the Apple TV's Account row, which has no card to say who
/// is signed in. No other first-page row has one: each page holds too much
/// for a word or two beside its name to stand for it.
@MainActor
enum SettingsSummary {
    static func account(_ client: JellyfinClient) -> String {
        guard let session = client.session else { return "Not connected" }
        return "\(session.userName) · \(client.isOffline ? "Offline" : "Connected")"
    }
}
#endif
