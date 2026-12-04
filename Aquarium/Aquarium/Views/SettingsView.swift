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
    @Environment(Preferences.self) private var prefs
    @Environment(PlayerModel.self) private var player

    @State private var isSigningOut = false
    @State private var confirmSignOut = false
    @State private var confirmDeleteCopy = false

    private typealias Copy = SettingsCopy

    var body: some View {
        Form {
            if shows(.general) {
                appearanceSection
                homeSection
                nextUpSection
                cloudSection
                DiagnosticLogSection()
            }

            if shows(.account) {
                serverSection
                if client.session != nil {
                    AccountsSection()
                    SeerrSettingsSection()
                    QuickConnectApproveSection()
                }
            }

            if shows(.video) {
                qualitySection
                pictureSection
                playerSection
                playingSection
                audioLanguageSection
            }

            if shows(.audio) {
                audioOutputSection
            }

            if shows(.subtitles) {
                subtitleLanguageSection
                subtitleAppearanceSection
            }

            if shows(.music), app.hasAudio {
                musicSection
                stationsSection
                StationMixSection()
            }

            if shows(.liveTV) {
                liveTVSections
            }

            if shows(.storage) {
                downloadsSection
                libraryCopySection
            }
        }
        .formStyle(.grouped)
        // As a tab, exactly as tall as its rows, so the window can fit the
        // pane; as the whole page, free to scroll.
        .fixedSize(horizontal: false, vertical: pane != nil)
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
        } header: {
            Text("Appearance")
        } footer: {
            MacSettingFooter(Copy.theme)
        }
    }

    private var homeSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: $prefs.hidesContinueWatching) { MacSettingLabel(Copy.hideContinueWatching) }
                .accessibilityIdentifier(TestID.Settings.hideContinueWatching)
                .note(Copy.hideContinueWatching)
            Toggle(isOn: $prefs.clearsAbandonedEpisodes) { MacSettingLabel(Copy.clearAbandoned) }
                .accessibilityIdentifier(TestID.Settings.clearAbandoned)
                .note(Copy.clearAbandoned)
        } header: {
            Text("Home")
        } footer: {
            MacSettingFooter(Copy.hideContinueWatching, Copy.clearAbandoned)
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
        return Section {
            Toggle(isOn: $prefs.powerAwareQuality) { MacSettingLabel(Copy.powerAwareQuality) }
                .accessibilityIdentifier(TestID.Settings.videoPowerAwareQuality)
                .disabled(!prefs.adaptiveQuality)
                .note(Copy.powerAwareQuality)
            Toggle(isOn: $prefs.speedCheck) { MacSettingLabel(Copy.speedCheck) }
                .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
                .disabled(!prefs.adaptiveQuality)
                .note(Copy.speedCheck)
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
            .onChange(of: prefs.fillScreen) { _, _ in player.applyFraming(switchingIfNeeded: true) }

            PictureAdjustRows()
                .note(Copy.pictureControls)

            // No Night mode: neither AVPlayer nor MPVKit's FFmpeg (no
            // dynaudnorm, acompressor, compand or loudnorm) can compress the
            // sound, so the setting was removed.
        } header: {
            Text("Picture")
        } footer: {
            MacSettingFooter(Copy.framing, Copy.pictureControls, Copy.pictureZoom, Copy.aspectOverride)
        }
    }

    /// The controls drawn over the picture, and the engine underneath it.
    private var playerSection: some View {
        @Bindable var prefs = prefs
        return Section {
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

            Picker(selection: $prefs.skipInterval) {
                ForEach(Preferences.skipIntervals, id: \.self) { Text("\($0) seconds").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoSkipInterval, "\($0)")).tag($0) }
            } label: {
                MacSettingLabel(Copy.skipInterval)
            }
            .accessibilityIdentifier(TestID.Settings.videoSkipInterval)
            .note(Copy.skipInterval)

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
        } header: {
            Text("Player")
        } footer: {
            MacSettingFooter(Copy.playbackEngineChoice, Copy.batterySaver,
                             Copy.skipInterval, Copy.hideControlsAfter, Copy.showsRemainingTime)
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

    /// On the Video tab with the rest of what a video opens with; the Audio
    /// tab is the delay and the downmix.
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
            Text("Language")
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
            Text("Output")
        } footer: {
            MacSettingFooter(Copy.downmix, Copy.audioDelay)
        }
    }

    // MARK: - Subtitles

    private var subtitleLanguageSection: some View {
        @Bindable var prefs = prefs
        return Section {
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

            Toggle(isOn: $prefs.forcedSubtitlesOnly) { MacSettingLabel(Copy.forcedOnly, Copy.trackMemory) }
                .accessibilityIdentifier(TestID.Settings.subtitlesForcedOnly)
                .note(Copy.forcedOnly, Copy.trackMemory)
        } header: {
            Text("Language")
        } footer: {
            MacSettingFooter(Copy.subtitleLanguage, Copy.forcedOnly, Copy.trackMemory)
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
            Text("Appearance")
        } footer: {
            MacSettingFooter(Copy.subtitleSize, Copy.subtitleBackground)
        }
    }

    // MARK: - Music

    /// The phone's music settings less the one about cellular data, which a
    /// Mac has no say in.
    private var musicSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: $prefs.musicAutoplay) { MacSettingLabel(Copy.musicAutoplay) }
                .accessibilityIdentifier(TestID.Settings.musicAutoplay)
                .note(Copy.musicAutoplay)
            Toggle(isOn: $prefs.normalizeVolume) { MacSettingLabel(Copy.normalizeVolume) }
                .accessibilityIdentifier(TestID.Settings.musicNormalizeVolume)
                .note(Copy.normalizeVolume)
        } header: {
            Text("Playing")
        } footer: {
            MacSettingFooter(Copy.musicAutoplay, Copy.normalizeVolume)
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
    private var liveTVSections: some View {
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
            Text("Source")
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

    private var downloadsSection: some View {
        @Bindable var prefs = prefs
        return Section {
            Picker("Default Quality", selection: $prefs.downloadQuality) {
                ForEach(DownloadQualities.all) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsQuality, TestID.key($0.label))).tag($0.label) }
            }
            .accessibilityIdentifier(TestID.Settings.downloadsQuality)
            Picker(selection: $prefs.downloadAudioLanguage) {
                ForEach(Languages.downloadAudioChoices, id: \.code) {
                    Text($0.name).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsAudioLanguage, $0.code)).tag($0.code)
                }
            } label: {
                MacSettingLabel(Copy.downloadAudioLanguage)
            }
            .accessibilityIdentifier(TestID.Settings.downloadsAudioLanguage)
            .note(Copy.downloadAudioLanguage)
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
        } header: {
            Text("Downloads")
        } footer: {
            MacSettingFooter(Copy.downloadAudioLanguage, Copy.concurrency, Copy.wifiOnly)
        }
    }

    private var libraryCopySection: some View {
        @Bindable var prefs = prefs
        return Section {
            Toggle(isOn: $prefs.keepsLibraryCopy) { MacSettingLabel(Copy.libraryCopy) }
                .accessibilityIdentifier(TestID.Settings.libraryCopyKeep)
                .onChange(of: prefs.keepsLibraryCopy) { _, on in LibraryIndex.shared.setEnabled(on) }
                .note(Copy.libraryCopy)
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
/// footer, which is how the system's own Settings reads. The one exception
/// is iCloud sync, a switch, because a switch is the clearest way to show it.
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
                            .font(.title2.weight(.semibold))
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
        Section {
            row(.account) { SettingsAccountCard() }
        }

        Section {
            row(.appearance, value: prefs.theme.label)
        }

        Section("Playing") {
            row(.video, value: SettingsSummary.video(prefs))
            row(.audio, value: SettingsSummary.audio(prefs))
            row(.subtitles, value: SettingsSummary.subtitles(prefs))
            if app.hasAudio {
                row(.music)
            }
            row(.liveTV, value: SettingsSummary.liveTV(prefs))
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

        Section("Storage") {
            row(.downloads, value: SettingsSummary.downloads(prefs))
            row(.libraryCopy, value: SettingsSummary.libraryCopy(prefs))
            if UIDevice.current.userInterfaceIdiom == .phone {
                row(.watch, value: Self.watchSummary)
            }
        }

        Section {
            Toggle(isOn: SettingsView.cloudSyncBinding) {
                HStack(spacing: 12) {
                    SettingsTile(page: .about, symbol: "icloud.fill", tint: Color(hex: 0x0EA5E9))
                    Text("Sync settings with iCloud")
                        .foregroundStyle(Theme.text)
                }
            }
            .accessibilityIdentifier(TestID.Settings.cloudSync)
            .disabled(!prefs.cloudIsAvailable)
            row(.about, value: Bundle.appVersion)
        } header: {
            Text("General")
        } footer: {
            Text(prefs.cloudIsAvailable ? Copy.cloudSync.summary : Copy.cloudUnavailable.text)
        }
    }

    /// A page's row: a link to it, or a selectable row standing for it.
    @ViewBuilder
    private func row(_ page: SettingsPage, value: String? = nil) -> some View {
        row(page) { SettingsRow(page: page, value: value) }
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

    private static var watchSummary: String {
        let link = WatchLink.shared
        guard link.isPaired else { return "Not paired" }
        guard link.isWatchAppInstalled else { return "Not installed" }
        guard let inventory = link.inventory else { return "Installed" }
        return inventory.itemCount == 0 ? "Nothing on it" : "\(inventory.itemCount) item\(inventory.itemCount == 1 ? "" : "s") · \(Format.bytes(inventory.totalBytes))"
    }
}

/// The page a first-page row opens.
struct SettingsPageView: View {
    let page: SettingsPage

    var body: some View {
        switch page {
        case .account: AccountSettingsPage()
        case .appearance: AppearanceSettingsPage()
        case .video: VideoSettingsPage()
        case .audio: AudioSettingsPage()
        case .subtitles: SubtitlesSettingsPage()
        case .music: MusicSettingsPage()
        case .liveTV: LiveTVSettingsPage()
        case .downloads: DownloadsSettingsPage()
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
        case .page(let page): SettingsPageView(page: page).settingsPushed(page)
        case .appIcon: AppIconSettingsView()
        case .tabBar: TabBarSettingsView()
        case .syncMeasure: SyncMeasureView()
        case .stationMix: StationMixSettingsPage()
        case .customPlaylist: CustomPlaylistSettingsPage()
        }
    }
}

extension View {
    /// What a settings page wears when it is pushed onto the stack rather than
    /// shown beside the list: its title in the bar, the bar in the app's
    /// colour, and room at the foot for the mini player.
    func settingsPushed(_ page: SettingsPage) -> some View {
        self
            .screenTitle(page.title)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notes) { note in
                Text(note.text)
            }
        }
    }
}

// MARK: - The pages

private struct AccountSettingsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    @State private var isSigningOut = false
    @State private var confirmSignOut = false

    var body: some View {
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
                    LabeledContent("Access token") {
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
                     ? "The order of the sections in the sidebar."
                     : "Which sections have a place in the tab bar, and in what order. The rest are listed under More.")
            }

            Section {
                Toggle(Copy.hideContinueWatching.name ?? "", isOn: $prefs.hidesContinueWatching)
                    .accessibilityIdentifier(TestID.Settings.hideContinueWatching)
            } header: {
                Text("Home")
            } footer: {
                SettingsFooter(Copy.hideContinueWatching)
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
        }
        .formStyle(.grouped)
        .onAppear { iconTitle = AppIconChoice.current.title }
        .testAnchor(TestID.Settings.pageRoot("appearance"))
    }
}

private struct VideoSettingsPage: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            // The same choice as the player's Quality card, and the same
            // place it is kept: Auto, or one rung held for every stream.
            Section {
                Picker(Copy.defaultQuality.name ?? "", selection: Self.qualityBinding) {
                    Text("Auto").accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoQuality, "auto")).tag(PlayerModel.QualitySelection.auto)
                    ForEach(Quality.choices, id: \.label) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoQuality, "\($0.maxBitrate ?? 0)")).tag(PlayerModel.QualitySelection.stream($0.maxBitrate)) }
                }
                .accessibilityIdentifier(TestID.Settings.videoQuality)
                Toggle(Copy.speedCheck.name ?? "", isOn: $prefs.speedCheck)
                    .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
                    .disabled(!prefs.adaptiveQuality)
            } header: {
                Text("Quality")
            } footer: {
                SettingsFooter(Copy.defaultQualityAuto, Copy.speedCheck)
            }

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
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("video"))
    }

    /// Auto, or the rung kept in `defaultBitrate`.
    private static var qualityBinding: Binding<PlayerModel.QualitySelection> {
        Binding(
            get: {
                let prefs = Preferences.shared
                return prefs.adaptiveQuality ? .auto : .stream(prefs.defaultBitrate)
            },
            set: { selection in
                let prefs = Preferences.shared
                switch selection {
                case .stream(let bitrate):
                    prefs.adaptiveQuality = false
                    prefs.defaultBitrate = bitrate
                default:
                    prefs.adaptiveQuality = true
                    prefs.defaultBitrate = nil
                }
            }
        )
    }
}

private struct AudioSettingsPage: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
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
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("audio"))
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
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Toggle(Copy.musicAutoplay.name ?? "", isOn: $prefs.musicAutoplay)
                    .accessibilityIdentifier(TestID.Settings.musicAutoplay)
                Toggle(Copy.normalizeVolume.name ?? "", isOn: $prefs.normalizeVolume)
                    .accessibilityIdentifier(TestID.Settings.musicNormalizeVolume)
            } header: {
                Text("Playing")
            } footer: {
                SettingsFooter(Copy.musicAutoplay, Copy.normalizeVolume)
            }

            Section {
                Toggle(Copy.losslessOnCellular.name ?? "", isOn: $prefs.losslessOnCellular)
                    .accessibilityIdentifier(TestID.Settings.musicLosslessOnCellular)
            } header: {
                Text("Streaming")
            } footer: {
                SettingsFooter(Copy.losslessOnCellular)
            }

            Section {
                Picker(Copy.mixSource.name ?? "", selection: $prefs.mixSource) {
                    ForEach(MixSource.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.musicMixSource, $0.rawValue)).tag($0) }
                }
                .accessibilityIdentifier(TestID.Settings.musicMixSource)
            } header: {
                Text("Mixes")
            } footer: {
                SettingsFooter(Copy.mixSource)
            }

            Section {
                Toggle(Copy.musicRomanize.name ?? "", isOn: $prefs.musicRomanizeNames)
                    .accessibilityIdentifier(TestID.Settings.musicRomanize)
                NavigationLink(value: Route.settings(.stationMix)) {
                    LabeledContent(Copy.stationMix.name ?? "", value: prefs.mixPoints.presetName)
                }
                .accessibilityIdentifier(TestID.Settings.musicStationMix)
            } header: {
                Text("Stations")
            } footer: {
                SettingsFooter(Copy.musicRomanize, Copy.stationMix)
            }
        }
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("music"))
    }
}

private struct LiveTVSettingsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Picker(Copy.liveTVSource.name ?? "", selection: $prefs.liveTVSource) {
                    ForEach(LiveTVSource.allCases, id: \.self) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.liveTVSource, $0.rawValue)).tag($0) }
                }
                .accessibilityIdentifier(TestID.Settings.liveTVSource)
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
                        Text("The playlist and guide addresses, how often they are re-read, and a check on the channel artwork.")
                    }
                }
            }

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
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("liveTV"))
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
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Picker("Default quality", selection: $prefs.downloadQuality) {
                    ForEach(DownloadQualities.all) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsQuality, TestID.key($0.label))).tag($0.label) }
                }
                .accessibilityIdentifier(TestID.Settings.downloadsQuality)
            } header: {
                Text("Quality")
            } footer: {
                Text("What a download is asked for. Original keeps the file as it is on the server; the rest are transcoded to fit.")
            }

            Section {
                Picker(Copy.downloadAudioLanguage.name ?? "", selection: $prefs.downloadAudioLanguage) {
                    ForEach(Languages.downloadAudioChoices, id: \.code) {
                        Text($0.code.isEmpty ? "File's choice" : $0.name)
                            .accessibilityIdentifier(TestID.Settings.option(TestID.Settings.downloadsAudioLanguage, $0.code)).tag($0.code)
                    }
                }
                .accessibilityIdentifier(TestID.Settings.downloadsAudioLanguage)
            } header: {
                Text("Language")
            } footer: {
                SettingsFooter(Copy.downloadAudioLanguage)
            }

            Section {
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
                Toggle(Copy.wifiOnly.name ?? "", isOn: $prefs.downloadsWiFiOnly)
                    .accessibilityIdentifier(TestID.Settings.downloadsWifiOnly)
            } header: {
                Text("Transfers")
            } footer: {
                SettingsFooter(Copy.concurrency, Copy.wifiOnly)
            }
        }
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("downloads"))
    }
}

private struct LibraryCopySettingsPage: View {
    @Environment(Preferences.self) private var prefs
    @State private var confirmDelete = false

    var body: some View {
        @Bindable var prefs = prefs
        let index = LibraryIndex.shared
        Form {
            Section {
                Toggle(Copy.libraryCopy.name ?? "", isOn: $prefs.keepsLibraryCopy)
                    .accessibilityIdentifier(TestID.Settings.libraryCopyKeep)
                    .onChange(of: prefs.keepsLibraryCopy) { _, on in LibraryIndex.shared.setEnabled(on) }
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
                } footer: {
                    SettingsFooter(Copy.syncNow, Copy.deleteCopy)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete the saved copy of your library?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { LibraryIndex.shared.wipe() }
                .accessibilityIdentifier(TestID.Settings.libraryCopyDeleteConfirm)
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier(TestID.Settings.libraryCopyDeleteCancel)
        } message: {
            Text(Copy.deleteCopy.text)
        }
        .testAnchor(TestID.Settings.pageRoot("libraryCopy"))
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

private struct AboutSettingsPage: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        Form {
            Section {
                LabeledContent("Aquarium", value: "\(Bundle.appVersion) (\(Bundle.appBuild))")
                    .accessibilityIdentifier(TestID.Settings.aboutVersion)
                LabeledContent("Playback engine", value: player.engineDescription)
                    .accessibilityIdentifier(TestID.Settings.aboutEngine)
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
        .formStyle(.grouped)
        .testAnchor(TestID.Settings.pageRoot("about"))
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
                .help("Sign Out of This Mac — forgets the selected account here, without touching the one in use.")
                .accessibilityLabel("Remove Account")
                .accessibilityIdentifier(TestID.Settings.removeSelectedAccount)
                Spacer()
                Button("Switch") {
                    if let account = selectedAccount { switchTo(account) }
                }
                .disabled(selectedAccount == nil || selectedAccount.map(isCurrent) == true || app.switchingTo != nil)
                .help("Sign in as the selected account. Switching is instant and needs no password.")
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
                Text("The account's token is removed from this Mac's keychain. Signing in again asks for the password.")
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

/// Brightness, contrast, saturation and gamma, the zoom and the aspect
/// override, with a Reset: the mpv engine's picture, as rows of the Video
/// page on an iPhone and the Video tab on a Mac. Applied to the live picture
/// where one is playing, and a title on Apple's engine is handed to mpv when
/// any of them leaves neutral.
struct PictureAdjustRows: View {
    @Environment(Preferences.self) private var prefs
    @Environment(PlayerModel.self) private var player

    var body: some View {
        @Bindable var prefs = prefs
        Group {
            slider("Brightness", value: $prefs.pictureBrightness, id: TestID.Settings.videoBrightness)
            slider("Contrast", value: $prefs.pictureContrast, id: TestID.Settings.videoContrast)
            slider("Saturation", value: $prefs.pictureSaturation, id: TestID.Settings.videoSaturation)
            slider("Gamma", value: $prefs.pictureGamma, id: TestID.Settings.videoGamma)
            HStack {
                Text("Zoom")
                Spacer(minLength: 16)
                Text("\(prefs.pictureZoom.formatted(.number.precision(.fractionLength(2))))×")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.videoZoom))
                Slider(value: $prefs.pictureZoom, in: 1...2, step: 0.05)
                    .frame(maxWidth: 220)
                    .accessibilityLabel("Zoom")
                    .accessibilityIdentifier(TestID.Settings.videoZoom)
            }
            .onChange(of: prefs.pictureZoom) { _, _ in player.applyFraming(switchingIfNeeded: true) }
            Picker("Aspect ratio", selection: $prefs.aspectOverride) {
                ForEach(Preferences.aspectChoices, id: \.ratio) { Text($0.label).accessibilityIdentifier(TestID.Settings.option(TestID.Settings.videoAspect, "\($0.ratio)")).tag($0.ratio) }
            }
            .accessibilityIdentifier(TestID.Settings.videoAspect)
            .onChange(of: prefs.aspectOverride) { _, _ in player.applyFraming(switchingIfNeeded: true) }
            Button("Reset Picture") {
                prefs.resetPicture()
                player.applyPicture()
                player.applyFraming()
            }
            .accessibilityIdentifier(TestID.Settings.videoResetPicture)
            .disabled(!prefs.pictureIsAdjusted)
        }
    }

    private func slider(_ name: String, value: Binding<Double>, id: String) -> some View {
        HStack {
            Text(name)
            Spacer(minLength: 16)
            Text("\(Int(value.wrappedValue))")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityIdentifier(TestID.Settings.value(id))
            Slider(value: value, in: -100...100, step: 1)
                .frame(maxWidth: 220)
                .accessibilityLabel(name)
                .accessibilityIdentifier(id)
        }
        .onChange(of: value.wrappedValue) { _, _ in player.applyPicture(switchingIfNeeded: true) }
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
    static var qualityBinding: Binding<PlayerModel.QualitySelection> {
        Binding(
            get: {
                let prefs = Preferences.shared
                return prefs.adaptiveQuality ? .auto : .stream(prefs.defaultBitrate)
            },
            set: { selection in
                let prefs = Preferences.shared
                if case .stream(let bitrate) = selection {
                    prefs.adaptiveQuality = false
                    prefs.defaultBitrate = bitrate
                } else {
                    prefs.adaptiveQuality = true
                    prefs.defaultBitrate = nil
                }
            }
        )
    }

    static func playlistSummary(_ summary: LiveTVStore.Summary) -> String {
        var lines = ["\(summary.channels) channel\(summary.channels == 1 ? "" : "s")"]
        if summary.withLogos == 0 {
            lines.append("no channel artwork — the playlist carries no tvg-logo and the guide no <icon>, so the column shows each channel's lettering instead")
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

/// Every sentence on the page, in one place, because both versions of the page
/// read them.
enum SettingsCopy {
    static func connection(secure: Bool) -> SettingNote {
        SettingNote(name: "Connection", text: secure
            ? "Encrypted. Your password and access token are never sent in the clear."
            : "Unencrypted. Anything on the network path can read your access token and what you watch. Put Jellyfin behind HTTPS if it's reachable from outside your home network.")
    }
    static func identity(pinned: Bool) -> SettingNote {
        SettingNote(name: "Server identity", text: pinned
            ? "Pinned. If this address ever answers as a different Jellyfin server, Aquarium stops instead of signing in to it."
            : "Not pinned yet — it will be recorded the next time this server answers.")
    }
    static let losslessOnCellular = SettingNote(
        name: "Lossless on cellular",
        text: "Off, a lossless file (FLAC, ALAC) is sent as 256 kbps AAC when you're on cellular data. Wi-Fi always gets the original."
    )
    static let musicAutoplay = SettingNote(
        name: "Keep playing at the end",
        text: "When the queue runs out, carry on with a mix of the last song, from the source chosen under Mixes."
    )
    static let mixSource = SettingNote(
        name: "Mixes",
        text: "Whose mix Instant Mix in the player, Start Station and Keep playing at the end use. Aquarium builds its own from what the server finds similar and re-deals it as you skip; Jellyfin Instant Mix plays the server's mix as it is — on a server with the AudioMuse-AI plugin, that's AudioMuse's. Without a connection to the server it's always Aquarium's, from your downloads."
    )
    static let musicRomanize = SettingNote(
        name: "Romanize artist names",
        text: "Name stations after an artist in Latin letters when the server has a romanized name or the script has a reliable transliteration. Japanese names written in kanji are left as they are."
    )
    static let stationMix = SettingNote(
        name: "Station mix",
        text: "\(MixPoints.budget) points to spend on what stations favour. Every station uses them, autoplay and downloads included, and they follow your iCloud account. Rediscover and Deep Cuts have nothing to be like, so the first three do nothing there."
    )
    static let mixPreset = SettingNote(
        name: "Preset",
        text: "Balanced is how stations have always chosen. Familiar leans on what you star and play most. Discovery leans on what you have never played."
    )
    static func mixDial(_ dial: MixPoints.Dial) -> SettingNote {
        switch dial {
        case .artist: SettingNote(name: "Same artist", text: "More songs by the artist the station started from. A genre station has no artist to keep to.")
        case .genre: SettingNote(name: "Genre", text: "Keeps closer to the genre the station started from.")
        case .era: SettingNote(name: "Era", text: "Keeps closer to the years the station started from. Artist and genre stations have no era to keep to.")
        case .favorites: SettingNote(name: "Favourites", text: "Songs you have starred come up more.")
        case .mostPlayed: SettingNote(name: "Most played", text: "Songs you play a lot come up more.")
        case .discovery: SettingNote(name: "Discovery", text: "Songs you have never played come up more. Deep Cuts plays nothing else, so these points do nothing there.")
        case .surprise: SettingNote(name: "Surprise", text: "A less predictable order.")
        }
    }
    static func mixPointsLeft(_ points: MixPoints) -> String {
        "\(points.remaining) of \(MixPoints.budget) points left to spend."
    }
    static let normalizeVolume = SettingNote(
        name: "Sound check",
        text: "Level tracks against each other using the loudness the server measured, so a quiet album isn't followed by a loud one."
    )
    static let accessToken = SettingNote(
        name: "Access token",
        text: "Stored in the system keychain. Never written to a settings file, and never sent in a URL."
    )
    static let signedInAs = SettingNote(
        name: "Signed in as",
        text: "The Jellyfin account this device is using. What you watch, resume and favourite here is recorded against it."
    )
    static let server = SettingNote(
        name: "Server",
        text: "The address Aquarium talks to."
    )
    static let status = SettingNote(
        name: "Status",
        text: "Whether the server answered the last time Aquarium asked. Offline means the address didn't reply — the server is down, or this device can't reach it from where it is."
    )
    static let accounts = SettingNote(
        name: "Accounts",
        text: "Everyone signed in on this device. Switching is instant and needs no password: each account keeps its own token in the keychain, and what you watch is recorded against whichever one is in use. Downloads stay on the device and are shared between them."
    )
    static let addAccount = SettingNote(
        name: "Add account",
        text: "Sign in to another user on this server, or to a different server, without signing this one out."
    )
    static let signOut = SettingNote(
        name: "Sign out",
        text: "Forgets this account on this device. If your settings are shared through iCloud, it signs you out on your other devices too."
    )
    static let theme = SettingNote(
        name: "Theme",
        text: "Match system follows the device's light/dark setting. The player is always dark, wherever this is set."
    )
    static let powerAwareQuality = SettingNote(
        name: "Ease off when the device is struggling",
        text: "Holds the stream to 1080p at 10 Mbps while the device is running hot or in Low Power Mode, and to 720p when it is at its thermal limit — before the picture starts to stutter rather than after. It climbs back the usual way once things settle. Only while the player's Quality is Auto; picking a quality there is choosing it yourself."
    )
    static let speedCheck = SettingNote(
        name: "Check the connection first",
        text: "Away from home, times a short download from the server before a stream opens and starts at the quality the connection carries, rather than at the original and stepping down from there. A stream that stalls later steps straight to what fits. After stepping down, a quick check once playback is steady decides how far it can climb back, instead of waiting five minutes and trying one step; a change of network is checked at once. The next episode reuses what the last one learnt. Only while the player's Quality is Auto."
    )
    static let defaultQualityAuto = SettingNote(
        text: "What a stream opens at. Auto starts at the best the connection allows and steps down by itself when it keeps stalling; a rung holds every stream there until you pick another, here or in the player's Quality card."
    )
    static let defaultQuality = SettingNote(
        name: "Default quality",
        text: "What a stream opens at before you change it. Direct Play sends the original file when this device can open it, and asks the server to remux or transcode when it can't."
    )
    static let resume = SettingNote(
        name: "Resume where I left off",
        text: "Opens something you have already started at the point you stopped, instead of from the beginning."
    )
    static let hideContinueWatching = SettingNote(
        name: "Hide Continue Watching",
        text: "Leaves the row of part-watched episodes and films off Home, keeping Next Up, which lists the next episode of each show you're following. Nothing is forgotten: a title you stopped partway through still resumes from where you left it, and still shows in Jellyfin's other apps."
    )
    static let clearAbandoned = SettingNote(
        name: "Clear abandoned episodes",
        text: "Each time Home loads, an episode you left partway through that Next Up has since moved well past — more than one episode behind, and untouched for a month — has its saved position cleared on the server, so it leaves Continue Watching here and in every other Jellyfin app. The episode stays unwatched; nothing is marked played and Next Up does not move."
    )
    static let nextUpDays = SettingNote(
        name: "Keep shows on Next Up",
        text: "How long a show stays on Next Up after you last watched anything in it. Past that, the app takes it off Next Up on the server as well, so Jellyfin's other apps stop showing it too; nothing is marked watched. A show you're up to date on comes back when a new episode arrives, but only if you watched it within this limit. Playing an episode or adding the show to Next Up brings any show back, and adding counts as watching it today. Forever keeps a show for as long as it has an episode left and never takes one off. Like the two settings below, this follows you to every Apple device signed in to this account."
    )
    static let nextUpInProgress = SettingNote(
        name: "Include episodes in progress",
        text: "Lets Next Up offer an episode you're partway through, as Continue Watching does. Off, a show whose next episode you've started is left to Continue Watching until you finish it."
    )
    static let nextUpRewatching = SettingNote(
        name: "Include shows you're rewatching",
        text: "Keeps a show you're watching again on Next Up: after an episode you've already seen, it offers the one after it, watched or not."
    )
    static let autoplayNext = SettingNote(
        name: "Play the next episode automatically",
        text: "The Up Next card appears over the closing stretch of an episode either way — turning this off just means it won't start on its own."
    )
    static let downmix = SettingNote(
        name: "Downmix surround to stereo",
        text: "Folds 5.1 and 7.1 down to two channels, whether the file plays as it is or the server converts it. Worth turning on for headphones, AirPods, a laptop or a television's own stereo speakers if dialogue in surround material sounds too quiet — the centre channel it lives on gets mixed in properly rather than dropped. Takes effect from the next title you open."
    )
    static let audioDelay = SettingNote(
        name: "Audio delay",
        text: "How far the sound is moved against the picture — the lag a television or soundbar adds, which is the same for everything watched through it. Whatever is settled on is saved here and applied to everything you play. The sound can be moved earlier on any stream; moving it later needs a file the server can send untouched."
    )
    static let measureSync = SettingNote(
        name: "Measure Apple TV sync",
        text: "Times the Apple TV's sync clip with this device's camera and microphone and says what to set its Sync tab to. On the Apple TV, open Settings → Audio and press a frame rate; point this camera at the television with the sound up and the whole screen in the picture, and twenty seconds later the number is here. The rate and the delay already in force are read off the code in the corner of the clip, so nothing is typed in and the two devices never need to find each other."
    )
    #if os(tvOS)
    /// The row for one of the preset rates, each with a sync clip of its own.
    static func audioDelay(_ rate: PlayerModel.DelayRate) -> SettingNote {
        let what: String = switch rate.fps {
        case 24: "films, and most shows made for streaming, at 23.976 or 24 fps"
        case 25: "British and European television at 25 fps"
        case 30: "American television and video at 29.97 or 30 fps"
        case 50: "European sport and Live TV at 50 fps"
        default: "sport, Live TV and games at 59.94 or 60 fps, the mode the Home screen runs in — also what a video whose rate isn't known gets"
        }
        let clip = rate.fps == 24 ? "23.976" : rate.fps == 30 ? "29.97" : "\(rate.fps)"
        return SettingNote(
            name: "\(rate.name) delay",
            text: "The offset for \(what). A television does different work at each frame rate, and with Match Frame Rate on in the Apple TV's own Settings it switches modes for one, so each is measured on its own. Press to play a looping \(clip) fps clip: a line sweeps a ruler and a beep plays as it crosses 0. Swipe down for the Sync tab — if the beep comes before the flash, press −; after it, press +. What is settled on is saved here, and the player uses it whenever the video playing is this rate. The Sync tab over a video at any other rate saves a delay for that rate. Or let an iPhone do the judging: Settings → Audio → Measure Apple TV sync in the iPhone app times the beep against the flash through its camera and says what to set here."
        )
    }
    #endif
    static let audioLanguage = SettingNote(
        name: "Audio language",
        text: "Preferred spoken language. When a file has more than one soundtrack, every video opens with the first track in this language — asked of the server before the stream starts, so it holds on a transcode as well as a file played untouched."
    )
    static let subtitleLanguage = SettingNote(
        name: "Subtitles",
        text: "Which subtitles a video opens with, when the file has them in this language. “Forced only” shows just the track that translates signs and the odd line of foreign dialogue, in the language you're listening in, and nothing when a file has no such track. “Never” is the setting to pick if you don't use subtitles: it stops them being switched on by a file that ships with them enabled, which no other option here can do."
    )
    static let forcedOnly = SettingNote(
        name: "Forced subtitles only",
        text: "When the audio is already in your preferred language, show only the forced track — the one that translates signs and the occasional line of foreign dialogue — instead of subtitling the whole thing."
    )
    static let trackMemory = SettingNote(
        text: "Changing a track during an episode is remembered for that series on its own, and the next episode opens the same way."
    )
    static let subtitleSize = SettingNote(
        name: "Size",
        text: "How large subtitles are drawn, against the size the track asks for."
    )
    static let subtitleBackground = SettingNote(
        name: "Background",
        text: "An outline disappears into a bright scene now and then. A solid strip behind the text always stays readable, at the cost of covering a band of the picture. Applies to the subtitle tracks the server sends with a stream; anything burnt into the picture is fixed."
    )
    static let liveTVSource = SettingNote(
        name: "Source",
        text: "Jellyfin is what the tuner and guide data configured on the server provide. Custom playlist bypasses Jellyfin's own Live TV entirely — channels come from an M3U playlist below and tune by playing their stream URL directly, whether or not this server has Live TV set up at all."
    )
    static let iptvPlaylist = SettingNote(
        name: "M3U playlist URL",
        text: "Standard extended M3U — tvg-id, tvg-name, tvg-logo and tvg-chno on each #EXTINF line, if the playlist has them, decide the channel's number and logo."
    )
    static let iptvGuide = SettingNote(
        name: "XMLTV guide URL",
        text: "The schedule for the playlist above, matched to each channel by tvg-id. A channel plays fine without one — the guide just shows no programme information for it."
    )
    static let iptvUserAgent = SettingNote(
        name: "User agent",
        text: "The client string sent when fetching a channel from the playlist. Some stream servers serve different content depending on it. Left empty, a widely supported default is sent. Change it only if the playlist's documentation asks for a specific value."
    )
    static let iptvRefresh = SettingNote(
        name: "Guide refresh",
        text: "How often the playlist and guide are re-downloaded while Live TV is open, for an XMLTV feed that regenerates on its own schedule upstream. Doesn't apply to the Jellyfin source, which always asks the server fresh."
    )
    static let artworkProbe = SettingNote(
        name: "Check channel artwork",
        text: "Fetches a few channel logos and reports what came back — for when the channel column shows lettering or empty tiles instead of logos, and it isn't clear whether the playlist never named any or they wouldn't load."
    )
    static let refreshNow = SettingNote(
        name: "Refresh channel list & guide now",
        text: "Downloads the channels and the guide again straight away, instead of waiting for the next scheduled refresh."
    )
    #if os(tvOS)
    // The Apple TV plays through mpv alone, so every picture control is
    // live there; the engine row and Battery saver (it is on mains) are not
    // offered.
    static let framing = SettingNote(
        name: "Framing",
        text: "Fill is how you put a 2.35:1 film on a 16:9 screen without watching it between black bars. It does cut the edges of the frame off."
    )
    static let pictureControls = SettingNote(
        name: "Picture",
        text: "Brightness, contrast, saturation and gamma, each from −100 to 100 with 0 as the file's own, applied by the player as it draws. The television's own picture settings still apply over them to everything on screen. They apply to what is playing as soon as they change, and to everything you watch after."
    )
    #else
    static let framing = SettingNote(
        name: "Framing",
        text: "Fill is how you put a 2.35:1 film on a 16:9 screen without watching it between black bars. It does cut the edges of the frame off. Also reachable from the player itself, so it can be judged against what's on screen."
    )
    static let pictureControls = SettingNote(
        name: "Picture",
        text: "Brightness, contrast, saturation and gamma, each from −100 to 100 with 0 as the file's own. They are the mpv engine's: setting any of them switches a title playing on Apple's engine over to mpv. They apply to everything you watch."
    )
    #endif
    static let pictureBrightness = SettingNote(name: "Brightness", text: pictureControls.text)
    static let pictureContrast = SettingNote(name: "Contrast", text: pictureControls.text)
    static let pictureSaturation = SettingNote(name: "Saturation", text: pictureControls.text)
    static let pictureGamma = SettingNote(name: "Gamma", text: pictureControls.text)
    static let resetPicture = SettingNote(
        name: "Reset picture",
        text: "Puts the file's own picture back: no adjustment, no zoom, its own shape."
    )
    static let pictureZoom = SettingNote(
        name: "Zoom",
        text: "Enlarges the picture about its centre, up to 2×, cropping what spills over the edges. The mpv engine's, like the sliders above."
    )
    static let aspectOverride = SettingNote(
        name: "Aspect ratio",
        text: "Stretches or crops the picture to a shape other than the file's own, for a film letterboxed inside its own frame. The mpv engine's too."
    )
    #if !os(tvOS)
    static let playbackEngineChoice = SettingNote(
        name: "Playback engine",
        text: "Automatic plays through Apple's engine and switches a title to mpv only when it needs something Apple's cannot do — picture subtitles, DTS or TrueHD, the picture controls, an audio delay on a transcode, a Matroska download. Apple: hardware decode straight to the screen, Picture in Picture, AirPlay and Watch Together, and the least battery; Matroska and DTS go to the server to convert, and picture subtitles are burned in there. mpv: opens the original file whatever it is and has every control, at a shader pass per frame that costs more battery; Picture in Picture, AirPlay and Watch Together hand the title back to Apple's engine while they run."
    )
    static let batterySaver = SettingNote(
        name: "Battery saver",
        text: "How the mpv engine draws. Always: the cheapest chain that still looks right — bilinear scaling, no dithering or debanding, 8-bit intermediates. Never: mpv's full-quality chain. Automatic: the cheap chain on an iPhone or iPad, on a Mac running on its battery or in Low Power Mode, and on any device running hot, which overrides the other two."
    )
    #endif
    static let skipInterval = SettingNote(
        name: "Skip by",
        text: "How far the two skip buttons jump, and a double-tap on the left or right of the picture. Taps in a row add up, and the total is shown as they do."
    )
    static let hideControlsAfter = SettingNote(
        name: "Hide controls after",
        text: "How long the controls stay up after the last touch while something plays. They never hide while paused, while a panel is open, or while VoiceOver is on."
    )
    static let showsRemainingTime = SettingNote(
        name: "Show time remaining",
        text: "Whether the time at the right of the timeline counts down to the end or shows the whole length. Tapping it in the player flips this too."
    )
    static let downloadAudioLanguage = SettingNote(
        name: "Audio language",
        text: "The soundtrack a download is made with, when a file has more than one. A transcoded download carries a single soundtrack and can't be switched afterwards, so it is chosen here: Same as playback follows the Audio language the player uses. Files label their languages every which way — eng, en, en-US, English, or nothing but a track called “English 5.1” — and all of them are read; a commentary is passed over for the film's own sound. A show whose language you changed in the player keeps that choice. Original keeps every soundtrack the file has."
    )
    static let concurrency = SettingNote(
        name: "Parallel downloads",
        text: "How many transfers run at once. One at a time is kindest to a server that has to transcode each of them."
    )
    static let wifiOnly = SettingNote(
        name: "Only download on Wi-Fi",
        text: "Takes effect for transfers started after it changes."
    )
    static let cloudSync = SettingNote(
        name: "Share settings across my devices",
        text: "Your server, your sign-in and most of these settings follow you to your other Apple TVs, iPhones, iPads and Macs through iCloud. Signing out anywhere signs out everywhere. What describes this device rather than the account stays here: the volume, the audio delay, the default and Auto quality, how many downloads run at once, whether the library is saved, and this device's identity to the server."
    )
    static let libraryCopy: SettingNote = {
        #if os(iOS)
        let covers = " Album and audiobook covers are saved too."
        #else
        let covers = ""
        #endif
        var text = "Saves the details of every film, show, season and episode on this device, with their posters, logos, episode stills and the backdrops the banner at the top of Home shows.\(covers) After the first sync, opening the app only fetches what changed: library pages open straight away, and can still be browsed — banner included — when the server can't be reached. Turning this off deletes the copy."
        #if os(tvOS)
        text += " Apple TV may clear the copy when it runs short of storage; it is rebuilt at the next sync."
        #endif
        return SettingNote(name: "Keep a copy of my library", text: text)
    }()
    static let libraryCopyStatus = SettingNote(
        name: "Status",
        text: "What the copy is doing. The first sync reads the whole library and then saves its artwork, which can take a while on a large one; after that a sync only reads what changed."
    )
    static let libraryCopyContents = SettingNote(
        name: "Saved",
        text: "How many films, shows, seasons and episodes the copy holds, and the space its artwork — album and audiobook covers included — takes on this device."
    )
    static let syncNow = SettingNote(
        name: "Sync now",
        text: "Asks the server what has changed since the last sync. This also happens by itself when the app opens, when it comes back to the front, and after you finish watching something."
    )
    static let deleteCopy = SettingNote(
        name: "Delete the copy",
        text: "Removes the saved details and artwork from this device. With the setting still on, the next sync downloads everything again."
    )
    static let cloudUnavailable = SettingNote(
        text: "Not signed in to iCloud on this device, or this build isn't set up for it."
    )
    #if !os(tvOS)
    static let diagnosticLog = SettingNote(
        name: "Save Full Diagnostic Log",
        text: "Everything the app has logged since it was opened — sign-in, streams, downloads, the player — with this device, its settings and the state of each download at the top\(diagnosticLogWatch). Save it straight after something goes wrong, before closing the app, then share it. It names what you downloaded and may name your server; nothing is sent anywhere until you share it."
    )
    private static var diagnosticLogWatch: String {
        #if os(iOS)
        ", and the latest log fetched from an Apple Watch at the end"
        #else
        ""
        #endif
    }
    #endif
    static let about = SettingNote(
        text: "Built with AI: this app was written with AI assistance (Anthropic's Claude), directed and tested by one developer, and is shared as-is. A lightweight Jellyfin client — the Apple build of the same app that ships for Linux; the two share their behaviour but not their code."
    )
    #if os(tvOS)
    static let playbackEngine = SettingNote(
        name: "Playback engine",
        text: "mpv, which opens the original file whatever it is — Matroska, DTS and TrueHD included — so the server is rarely asked to convert one, mostly when a lower quality is chosen. The picture is decoded by Apple TV's hardware wherever it takes the codec."
    )
    #else
    static let playbackEngine = SettingNote(
        name: "Playback engine",
        text: "Which engine is playing right now, or which Settings → Video → Playback engine will pick. Apple's AVFoundation is the same media framework the system's own players are built on; mpv is the library the Apple TV and the Linux app play through, and it opens the original file whatever it is."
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
/// A phone and an iPad list them as rows that open pages; a Mac makes tabs of
/// them (with Appearance and iCloud folded into General, and Downloads and
/// Library copy sharing Storage); an Apple TV lists them as rows with the
/// panel describing each. The tile colour and symbol travel with the page.
enum SettingsPage: String, CaseIterable, Identifiable, Sendable, Codable {
    case account, appearance, video, audio, subtitles, music, liveTV, downloads, libraryCopy, watch, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: "Account"
        case .appearance: "Appearance"
        case .video: "Video"
        case .audio: "Audio"
        case .subtitles: "Subtitles"
        case .music: "Music"
        case .liveTV: "Live TV"
        case .downloads: "Downloads"
        case .libraryCopy: "Library copy"
        case .watch: "Apple Watch"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle"
        case .appearance: "circle.lefthalf.filled"
        case .video: "play.rectangle.fill"
        case .audio: "speaker.wave.2.fill"
        case .subtitles: "captions.bubble.fill"
        case .music: "music.note"
        case .liveTV: "antenna.radiowaves.left.and.right"
        case .downloads: "arrow.down.circle.fill"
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
        case .account: "Who is signed in and where, how the connection is secured, the other accounts on this device, and signing out."
        case .appearance: "Light or dark, the icon on the Home Screen, and the order of the tabs."
        #if os(tvOS)
        case .video: "The quality a stream opens at, how a wide picture is framed, what happens at the end of an episode, and the spoken language a video opens with."
        #elseif os(iOS)
        case .video: "The quality a stream opens at, and what happens at the end of an episode."
        #else
        case .video: "Easing the stream off when the device is struggling, how a wide picture is framed, what happens at the end of an episode, and the spoken language a video opens with."
        #endif
        #if os(iOS)
        case .audio: "The spoken language a video opens with, and measuring the Apple TV's delay."
        case .subtitles: "Which subtitles a video opens with: a language, the forced track only, or none."
        #else
        case .audio: "The delay that keeps sound and picture together, and downmixing surround for a stereo setup."
        case .subtitles: "Which subtitles a video opens with, whether only the forced track shows, and how large they are drawn and on what."
        #endif
        case .music: "Keeping the music going, levelling quiet albums against loud ones, lossless over cellular, and how stations choose."
        case .liveTV: "Where channels and the guide come from — Jellyfin's own Live TV, or an M3U playlist and XMLTV guide of your own."
        case .downloads: "The quality a download is asked for, how many run at once, and whether they wait for Wi‑Fi."
        case .libraryCopy: "Keep the whole library, with its posters, on this device, so it opens straight away and only syncs what changed."
        case .watch: "Audiobooks and music on the watch, what is on its way there, and what it reports back."
        case .about: "The version of Aquarium on this device, and how it was made."
        }
    }
}

/// The grey value on a first-page row: the one or two things most worth
/// knowing about the page without opening it. A page left at its defaults says
/// as little as it can.
@MainActor
enum SettingsSummary {
    static func account(_ client: JellyfinClient) -> String {
        guard let session = client.session else { return "Not connected" }
        return "\(session.userName) · \(client.isOffline ? "Offline" : "Connected")"
    }

    static func video(_ prefs: Preferences) -> String {
        #if os(tvOS)
        var parts = [prefs.adaptiveQuality ? "Auto" : Quality.shortLabel(for: prefs.defaultBitrate)]
        #else
        var parts = [prefs.adaptiveQuality ? "Auto" : prefs.defaultBitrate == nil ? "Direct" : Quality.shortLabel(for: prefs.defaultBitrate)]
        #endif
        if prefs.fillScreen { parts.append("Fill") }
        return parts.joined(separator: " · ")
    }

    static func audio(_ prefs: Preferences) -> String {
        #if os(iOS)
        // The language is all an iPhone or an iPad sets here.
        return language(prefs.audioLanguage, none: "File's choice")
        #else
        var parts = [prefs.audioDelay == 0 ? "In step" : PlayerModel.audioDelayShortName(Int((prefs.audioDelay * 1000).rounded()))]
        if prefs.stereoDownmix { parts.append("Stereo") }
        return parts.joined(separator: " · ")
        #endif
    }

    static func subtitles(_ prefs: Preferences) -> String {
        let first: String = switch prefs.subtitleLanguage {
        case "off": "Never"
        case TrackPreference.forcedOnly: "Forced only"
        default: language(prefs.subtitleLanguage, none: "File's choice")
        }
        var parts = [first]
        // The switch below the picker is about a language's own forced track;
        // with forced only picked above, it would only say the same twice.
        if prefs.forcedSubtitlesOnly, prefs.subtitleLanguage != TrackPreference.forcedOnly { parts.append("Forced only") }
        return parts.joined(separator: " · ")
    }

    static func liveTV(_ prefs: Preferences) -> String {
        prefs.liveTVSource == .custom ? "Custom playlist" : "Jellyfin"
    }

    static func downloads(_ prefs: Preferences) -> String {
        var parts = [DownloadQualities.named(prefs.downloadQuality).menuLabel]
        if prefs.downloadAudioLanguage != Languages.sameAsPlayback, !prefs.downloadAudioLanguage.isEmpty {
            parts.append(Languages.name(for: prefs.downloadAudioLanguage.split(separator: ",").first.map(String.init) ?? ""))
        }
        if prefs.downloadsWiFiOnly { parts.append("Wi‑Fi only") }
        return parts.joined(separator: " · ")
    }

    static func libraryCopy(_ prefs: Preferences) -> String {
        guard prefs.keepsLibraryCopy else { return "Off" }
        let count = LibraryIndex.shared.itemCount
        return count > 0 ? "On · \(count.formatted()) items" : "On"
    }

    /// A language preference's name, or what an empty one means here.
    static func language(_ code: String, none: String) -> String {
        guard !code.isEmpty else { return none }
        return Languages.all.first { $0.code == code }?.name ?? Languages.name(for: code)
    }
}

