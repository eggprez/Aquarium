//  Settings, on a television.
//
//  Laid out the way the Apple TV's own Settings app is: the settings in a
//  column on the right, and on the left a panel describing whichever one the
//  selector is on. The sentence explaining a setting is only worth reading
//  about the setting you are looking at, so that is the only one on screen.
//  The first page is a table of contents — a row per page of the shared map
//  (`SettingsPage`), with where the page stands in grey — so it fits on
//  screen; the controls are a press away, on pages of a handful of rows each.
//
//  This replaces a `Form`, and two things about a `Form` on this platform are
//  why. It draws every row as a slab of its own, which put twenty-odd panels
//  and blocks of grey prose on one page. And it only ever scrolls to bring a
//  focusable row into view — so the About section, which had nothing to press,
//  sat below the last toggle where the page would not go, and the Server
//  facts above Sign out, likewise unfocusable, kept the list from ever
//  scrolling back to its top, which is what lets a swipe up reach the tab
//  strip again. Here every row can be selected, facts included, and a page's
//  first row scrolls it right back to its top when it takes focus.

#if os(tvOS)
import SwiftUI

private typealias Copy = SettingsCopy

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        SettingsColumns(intro: SettingDescription(
            title: "Settings", symbol: "gearshape",
            notes: [SettingNote(text: "Select a setting to see what it does.")]
        )) {
            // Every row a page, so the whole page fits on screen: the
            // controls are one press away, described one at a time in the
            // panel, and the first page never scrolls under the tab strip.
            SettingGroup(nil, page: .account) {
                // Pushed by value, so the stack's path in `AppModel` holds it.
                // Connecting or disconnecting Seerr on this page adds or
                // removes the strip's Seerr tab, and the strip gives Settings
                // a fresh page when its tabs change: a page pushed by a
                // destination went with it, and you were thrown out of
                // Account to the top of Settings.
                SettingLink(Self.row(.account), value: SettingsSummary.account(client), page: .account, isFirst: true,
                            route: .settings(.page(.account))) {
                    ServerSettingsPage()
                }
                .accessibilityIdentifier(TestID.Settings.pageLink(SettingsPage.account.rawValue))
            }

            SettingGroup("Playing", symbol: "play.rectangle") {
                SettingLink(Self.row(.video), page: .video) {
                    VideoSettingsPage()
                }
                .accessibilityIdentifier(TestID.Settings.pageLink(SettingsPage.video.rawValue))
                SettingLink(Self.row(.audio), page: .audio) {
                    AudioSettingsPage()
                }
                .accessibilityIdentifier(TestID.Settings.pageLink(SettingsPage.audio.rawValue))
                // Its own row (2026-12-13): measuring and setting the delay
                // is a job of its own, with a walkthrough the first time.
                SettingLink(Copy.audioSync) {
                    AudioSyncSettingsPage()
                }
                .accessibilityIdentifier(TestID.Settings.pageLink(AudioSyncSettingsPage.pageName))
                SettingLink(Self.row(.subtitles), page: .subtitles) {
                    SubtitleSettingsPage()
                }
                .accessibilityIdentifier(TestID.Settings.pageLink(SettingsPage.subtitles.rawValue))
                SettingLink(Self.row(.liveTV), page: .liveTV) {
                    LiveTVSettingsPage()
                }
                .accessibilityIdentifier(TestID.Settings.pageLink(SettingsPage.liveTV.rawValue))
            }

            SettingGroup("General", symbol: "gearshape") {
                // Light, dark or the TV's own (Settings → General →
                // Appearance on the Apple TV), since 2026-12-13.
                SettingChoice(Copy.theme, selection: $prefs.theme,
                              options: ThemePref.allCases.map { ($0, $0.label) })
                .accessibilityIdentifier(TestID.Settings.theme)
                if prefs.advancedMode { LibraryCopyLink() }
                SettingToggle(Copy.hideContinueMovies, isOn: $prefs.hidesContinueWatchingMovies)
                    .accessibilityIdentifier(TestID.Settings.hideContinueMovies)
                SettingToggle(Copy.hideContinueShows, isOn: $prefs.hidesContinueWatchingShows)
                    .accessibilityIdentifier(TestID.Settings.hideContinueShows)
                if prefs.advancedMode { ClearAbandonedRow() }
                SettingChoice(Copy.nextUpDays, selection: $prefs.nextUpDays,
                              options: Preferences.nextUpDayChoices.map { ($0, Preferences.nextUpDaysLabel($0)) })
                .accessibilityIdentifier(TestID.Settings.nextUpDays)
                SettingToggle(Copy.nextUpInProgress, isOn: $prefs.nextUpIncludesInProgress)
                    .accessibilityIdentifier(TestID.Settings.nextUpInProgress)
                SettingToggle(Copy.nextUpRewatching, isOn: $prefs.nextUpRewatching)
                    .accessibilityIdentifier(TestID.Settings.nextUpRewatching)
                if prefs.cloudIsAvailable {
                    SettingToggle(Copy.cloudSync, isOn: $prefs.syncsAcrossDevices)
                        .accessibilityIdentifier(TestID.Settings.cloudSync)
                } else {
                    SettingInfo(Copy.cloudSync.name ?? "", value: "Unavailable", tone: Theme.warn,
                                notes: [Copy.cloudUnavailable, Copy.cloudSync])
                    .accessibilityIdentifier(TestID.Settings.cloudUnavailable)
                }
                SettingLink(Self.row(.about), page: .about) {
                    AboutSettingsPage()
                }
                .accessibilityIdentifier(TestID.Settings.pageLink(SettingsPage.about.rawValue))
                AdvancedMenuLink(page: .appearance)
            }

            // Last: the switch between the two modes, and the first-run
            // setup again.
            SettingGroup("", symbol: "slider.horizontal.3") {
                SettingToggle(Copy.advancedMode, isOn: $prefs.advancedMode)
                    .accessibilityIdentifier(TestID.Settings.advancedMode)
                SettingButton(Copy.runSetupAgain.name ?? "", notes: [Copy.runSetupAgain]) {
                    app.showsIntro = true
                }
                .accessibilityIdentifier(TestID.Intro.runAgain)
            }
        }
        .testAnchor(TestID.Settings.root)
    }

    static let audioLanguageOptions: [(String, String)] =
        [("", "Whatever the file lists first")] + Languages.all.map { ($0.code, $0.name) }
    static let subtitleLanguageOptions: [(String, String)] =
        [("", "Only when the file turns them on"), ("off", "Never — no subtitles"),
         (TrackPreference.forcedOnly, "Forced only — signs and foreign lines")]
            + Languages.all.map { ($0.code, $0.name) }

    /// A first-page row: the page's name, and what it is about for the panel.
    static func row(_ page: SettingsPage) -> SettingNote {
        SettingNote(name: page.title, text: page.note)
    }

    /// What a page's panel says before any row has focus.
    static func intro(_ page: SettingsPage) -> SettingDescription {
        SettingDescription(title: page.title, symbol: page.symbol, tint: page.tint, notes: [SettingNote(text: page.note)])
    }

    /// The language rows, named for the page they are on: the subtitle one
    /// is on Subtitles, the audio one on Video beside the rest of what a
    /// video opens with.
    static let audioLanguageRow = SettingNote(name: "Audio language", text: Copy.audioLanguage.text)
    static let subtitleLanguageRow = SettingNote(name: "Language", text: Copy.subtitleLanguage.text)
}

// MARK: - Basic and advanced

/// The last row of a page in basic mode: the page's advanced settings, as a
/// menu of their own (`AdvancedMenuPage`). Nothing in advanced mode, where
/// they are on the page itself — see `SettingsPart`.
private struct AdvancedMenuLink: View {
    let page: SettingsPage
    @Environment(Preferences.self) private var prefs

    var body: some View {
        if !prefs.advancedMode {
            // Pushed the way its page was. Account's page is on the path (its
            // dashboard pages are pushed by value onto it), so its menu goes
            // there too. The other pages are pushed by destination, and a
            // value pushed from one of those never arrives.
            Group {
                if page == .account {
                    SettingLink(Copy.advancedMenu, route: .settings(.advancedMenu(page))) { EmptyView() }
                } else {
                    SettingLink(Copy.advancedMenu) { AdvancedMenuPage(page: page) }
                }
            }
            .accessibilityIdentifier(TestID.Settings.advancedMenu(page.rawValue))
        }
    }
}

/// What a page's Advanced row opens: its advanced settings, showing what
/// Aquarium has set.
///
/// The rows are facts here rather than disabled controls (`settingIsHeld`):
/// a disabled row can't take the selector, and a page where nothing can
/// leaves the remote nowhere to be.
struct AdvancedMenuPage: View {
    let page: SettingsPage

    var body: some View {
        SettingsColumns(title: Copy.advancedMenu.name, intro: SettingDescription(
            title: "Advanced", symbol: page.symbol, tint: page.tint, notes: [Copy.advancedMenu]
        )) {
            Group {
                switch page {
                case .account: AdminTVSection()
                case .appearance:
                    SettingGroup(nil, page: page) {
                        ClearAbandonedRow()
                        LibraryCopyLink()
                    }
                case .video: SettingGroup(nil, page: page) { QualityRow() }
                case .audio: SettingGroup(nil, page: page) { DownmixRow() }
                case .subtitles:
                    SettingGroup(nil, page: page) {
                        ForcedOnlyRow()
                        SubtitleStyleRows()
                    }
                case .liveTV: SettingGroup(nil, page: page) { LiveTVSourceRow() }
                default: EmptyView()
                }
            }
            .environment(\.settingIsHeld, true)
        }
        .testAnchor(TestID.Settings.advancedMenuRoot(page.rawValue))
    }
}

// The advanced rows, each drawn on its page in advanced mode and on the
// page's menu in basic mode.

private struct ClearAbandonedRow: View {
    @Environment(Preferences.self) private var prefs
    var body: some View {
        @Bindable var prefs = prefs
        SettingToggle(Copy.clearAbandoned, isOn: $prefs.clearsAbandonedEpisodes)
            .accessibilityIdentifier(TestID.Settings.clearAbandoned)
    }
}

/// Opens in either mode: the page's switch is held in basic, and its Sync
/// now and Delete are not.
private struct LibraryCopyLink: View {
    var body: some View {
        SettingLink(SettingsView.row(.libraryCopy), page: .libraryCopy) { LibraryCopySettingsPage() }
            .accessibilityIdentifier(TestID.Settings.pageLink(SettingsPage.libraryCopy.rawValue))
    }
}

private struct QualityRow: View {
    var body: some View {
        // Auto first, then every rung: the same choice the player's
        // Quality tab makes, kept on this Apple TV alone.
        // While the server won't convert video for this account the row
        // shows what plays, the original, and says why nothing else can be
        // chosen; the page it opens lists the rest greyed out.
        let converts = TranscodeAccess.shared.rights.streamingQualityChoices
        VStack(alignment: .leading, spacing: 4) {
            SettingChoice(Copy.defaultQuality, selection: SettingsView.qualityBinding,
                          options: [(PlayerModel.QualitySelection.auto, "Auto")]
                            + Quality.choices.map { (.stream($0.maxBitrate), $0.label) },
                          also: [Copy.defaultQualityAuto], isFirst: true,
                          needsTranscoding: { $0 != .stream(nil) })
            .accessibilityIdentifier(TestID.Settings.videoQuality)
            if !converts {
                TranscodeUnavailableCaption(id: TestID.Transcode.settingsStreaming)
                    .padding(.horizontal, 28)
            }
        }
        .watchesTranscodeRights()
    }
}

private struct DownmixRow: View {
    @Environment(Preferences.self) private var prefs
    var body: some View {
        @Bindable var prefs = prefs
        SettingToggle(Copy.downmix, isOn: $prefs.stereoDownmix)
            .accessibilityIdentifier(TestID.Settings.audioDownmix)
    }
}

private struct ForcedOnlyRow: View {
    @Environment(Preferences.self) private var prefs
    var body: some View {
        @Bindable var prefs = prefs
        SettingToggle(Copy.forcedOnly, isOn: $prefs.forcedSubtitlesOnly, also: [Copy.trackMemory])
            .accessibilityIdentifier(TestID.Settings.subtitlesForcedOnly)
    }
}

private struct SubtitleStyleRows: View {
    @Environment(Preferences.self) private var prefs

    /// The steps, plus whatever size is set if it isn't one of them — a
    /// phone's slider moves in fives, and the value syncs over, so without it
    /// the row would read blank.
    private var sizes: [(Double, String)] {
        var values = [60.0, 80.0, 100.0, 120.0, 150.0, 180.0]
        let current = prefs.subtitleSize
        if !values.contains(current) { values.append(current); values.sort() }
        return values.map { ($0, "\(Int($0))%") }
    }

    var body: some View {
        @Bindable var prefs = prefs
        // tvOS has no slider a remote can drive; the same range as a set of
        // steps is what the platform actually offers.
        SettingChoice(Copy.subtitleSize, selection: $prefs.subtitleSize, options: sizes)
            .accessibilityIdentifier(TestID.Settings.subtitlesSize)
        SettingChoice(Copy.subtitleBackground, selection: $prefs.subtitleBackground,
                      options: SubtitleBackground.allCases.map { ($0, $0.label) })
        .accessibilityIdentifier(TestID.Settings.subtitlesBackground)
    }
}

private struct LiveTVSourceRow: View {
    @Environment(Preferences.self) private var prefs
    var body: some View {
        @Bindable var prefs = prefs
        SettingChoice(Copy.liveTVSource, selection: $prefs.liveTVSource,
                      options: LiveTVSource.allCases.map { ($0, $0.label) }, isFirst: true)
        .accessibilityIdentifier(TestID.Settings.liveTVSource)
    }
}

// MARK: - The pages

struct ServerSettingsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(Preferences.self) private var prefs

    @State private var isSigningOut = false
    @State private var confirmSignOut = false
    @State private var chosenAccount: SavedSession?
    @State private var isConnectingSeerr = false
    @FocusState private var seerrRowFocused: Bool

    /// Set when Connect or Disconnect is pressed. Either one adds or removes
    /// the strip's Seerr tab, the strip rebuilds Settings' page, and this
    /// page comes back new (its place kept by the stack's path) with nothing
    /// focused: Menu then left the app instead of going back. The new page
    /// spends this to put focus back on the Seerr row.
    @MainActor static var refocusSeerrRow = false

    var body: some View {
        SettingsColumns(title: "Account", intro: SettingsView.intro(.account)) {
            SettingGroup(nil, page: .account) {
                if let session = client.session {
                    SettingInfo("Signed in as", value: session.userName, notes: [Copy.signedInAs], isFirst: true)
                        .accessibilityIdentifier(TestID.Settings.accountSignedInAs)
                    SettingInfo("Server", value: session.server, notes: [Copy.server])
                        .accessibilityIdentifier(TestID.Settings.accountServer)
                    SettingInfo("Connection", value: session.secure ? "HTTPS" : "HTTP",
                                tone: session.secure ? Theme.ok : Theme.warn,
                                notes: [Copy.connection(secure: session.secure)])
                    .accessibilityIdentifier(TestID.Settings.accountConnection)
                    SettingInfo("Server identity", value: session.serverId != nil ? "Pinned" : "Unpinned",
                                tone: session.serverId != nil ? Theme.ok : Theme.warn,
                                notes: [Copy.identity(pinned: session.serverId != nil)])
                    .accessibilityIdentifier(TestID.Settings.accountIdentity)
                    SettingInfo(Copy.accessToken.name ?? "", value: "Keychain", tone: Theme.ok, notes: [Copy.accessToken])
                        .accessibilityIdentifier(TestID.Settings.accountAccessToken)
                    SettingInfo("Status", value: client.isOffline ? "Offline" : "Connected",
                                tone: client.isOffline ? Theme.warn : Theme.ok,
                                notes: [Copy.status])
                    .accessibilityIdentifier(TestID.Settings.accountStatus)
                } else {
                    SettingInfo("Server", value: "Not connected", notes: [Copy.server], isFirst: true)
                        .accessibilityIdentifier(TestID.Settings.accountNotConnected)
                }
            }
            if client.session != nil {
                SettingGroup("Accounts", symbol: "person.2") {
                    ForEach(client.accounts, id: \.accountKey) { account in
                        let isCurrent = account.accountKey == client.session?.accountKey
                        Button {
                            if isCurrent { return }
                            chosenAccount = account
                        } label: {
                            AccountRow(account: account, isCurrent: isCurrent, invertsWhenFocused: true)
                                .describes(account.userName, [Copy.accounts])
                        }
                        .buttonStyle(SettingRowStyle())
                        .disabled(app.switchingTo != nil)
                        .accessibilityIdentifier(TestID.Settings.account(account.accountKey))
                    }
                    SettingButton("Add Account…", notes: [Copy.addAccount]) {
                        app.isAddingAccount = true
                    }
                    .accessibilityIdentifier(TestID.Settings.addAccount)
                }
                SettingGroup("Requests", symbol: "plus.rectangle.on.rectangle") {
                    let seerr = SeerrClient.shared
                    if let connection = seerr.connection {
                        SettingInfo("Seerr server", value: connection.host, notes: [SettingNote(name: "Seerr server", text: SeerrCopy.kept(local: connection.isLocal))])
                            .accessibilityIdentifier(TestID.Requests.settingsServer)
                        SettingInfo("Connection", value: connection.secure ? "HTTPS" : "HTTP",
                                    tone: connection.secure ? Theme.ok : Theme.warn,
                                    notes: [SettingNote(name: "Connection", text: SeerrCopy.kept(local: connection.isLocal))])
                            .accessibilityIdentifier(TestID.Requests.settingsConnection)
                        SettingInfo("Posters", value: seerr.postersOff ? "Off" : "On",
                                    tone: seerr.postersOff ? Theme.warn : Theme.ok,
                                    notes: [SettingNote(name: "Posters", text: seerr.postersOff ? SeerrCopy.postersOff : "Posters come through the Seerr server.")])
                            .accessibilityIdentifier(TestID.Requests.settingsPosters)
                        if seerr.needsReconnect {
                            SettingButton("Reconnect", notes: [SettingNote(name: "Reconnect", text: connection.isLocal
                                ? "The Seerr sign-in expired. This asks for your Seerr email and password again."
                                : "The Seerr sign-in expired. This signs in again with your Jellyfin account.")]) {
                                // A Seerr account's password was never kept.
                                if connection.isLocal { isConnectingSeerr = true } else { Task { try? await seerr.reconnect() } }
                            }
                            .accessibilityIdentifier(TestID.Requests.settingsReconnect)
                        }
                        SettingButton("Disconnect from Seerr", role: .destructive,
                                      notes: [SettingNote(name: "Disconnect", text: "Your requests stay on the server. This Apple TV stops showing them.")]) {
                            Self.refocusSeerrRow = true
                            Task { await seerr.disconnect() }
                        }
                        .focused($seerrRowFocused)
                        .accessibilityIdentifier(TestID.Requests.settingsDisconnect)
                    } else {
                        SettingButton("Connect to Seerr…", notes: [SettingNote(name: "Connect to Seerr", text: SeerrCopy.offer)]) {
                            Self.refocusSeerrRow = true
                            isConnectingSeerr = true
                        }
                        .focused($seerrRowFocused)
                        .accessibilityIdentifier(TestID.Requests.settingsConnect)
                    }
                }
                SettingGroup("Watch Together", symbol: "person.2") {
                    SettingButton("SyncPlay…", value: SyncPlayCopy.status,
                                  notes: [SettingNote(name: "SyncPlay", text: SyncPlayCopy.about)]) {
                        Task { await SyncPlayCoordinator.shared.choose() }
                    }
                    .accessibilityIdentifier(TestID.Settings.syncPlay)
                }
                // The server dashboard, for an administrator; nothing for
                // anyone else. See `AdminTVPages`.
                if prefs.advancedMode {
                    AdminTVSection()
                } else if client.isAdministrator {
                    SettingGroup("", page: .account) { AdvancedMenuLink(page: .account) }
                }
                SettingGroup("", page: .account) {
                    SettingButton(isSigningOut ? "Signing out…" : "Sign out", role: .destructive,
                                  notes: [Copy.signOut]) {
                        confirmSignOut = true
                    }
                    .disabled(isSigningOut)
                    .accessibilityIdentifier(TestID.Settings.signOut)
                }
            }
        }
        .testAnchor(TestID.Settings.pageRoot(SettingsPage.account.rawValue))
        .fullScreenCover(isPresented: $isConnectingSeerr) {
            SeerrConnectView(reconnecting: SeerrClient.shared.needsReconnect ? SeerrClient.shared.connection : nil)
        }
        .onChange(of: isConnectingSeerr) { _, open in
            // Left without connecting: nothing changed, nothing to put back.
            if !open, !SeerrClient.shared.isConnected { Self.refocusSeerrRow = false }
        }
        .onAppear {
            guard Self.refocusSeerrRow else { return }
            Self.refocusSeerrRow = false
            // After this pass, once the row is in the hierarchy.
            Task { @MainActor in seerrRowFocused = true }
        }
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
        // One press offers both things a remote can't reach by swiping.
        .confirmationDialog(
            chosenAccount?.userName ?? "",
            isPresented: Binding(get: { chosenAccount != nil }, set: { if !$0 { chosenAccount = nil } }),
            titleVisibility: .visible
        ) {
            if let account = chosenAccount {
                Button("Switch to \(account.userName)") {
                    Task { await app.switchAccount(to: account) }
                }
                .accessibilityIdentifier(TestID.Settings.accountSwitch(account.accountKey))
                Button("Sign Out of This Apple TV", role: .destructive) {
                    Task { await app.remove(account) }
                }
                .accessibilityIdentifier(TestID.Settings.accountRemove(account.accountKey))
            }
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier(TestID.TVSettings.accountActionsCancel)
        }
    }
}

private struct VideoSettingsPage: View {
    @Environment(Preferences.self) private var prefs
    @Environment(PlayerModel.self) private var player

    var body: some View {
        @Bindable var prefs = prefs
        SettingsColumns(title: "Video", intro: SettingsView.intro(.video)) {
            if prefs.advancedMode { SettingGroup(nil, page: .video) { QualityRow() } }
            // No engine row and no Battery saver: the box plays through mpv
            // alone, on mains.
            SettingGroup("Picture", page: .video) {
                SettingChoice(Copy.framing, selection: $prefs.fillScreen,
                              options: [(false, "Fit — show the whole frame"), (true, "Fill — crop to the screen")],
                              isFirst: !prefs.advancedMode)
                .accessibilityIdentifier(TestID.Settings.videoFraming)
                // No Night mode: neither AVPlayer nor MPVKit's FFmpeg has
                // an audio compressor, so the setting was removed.
            }
            .onChange(of: prefs.fillScreen) { _, _ in player.applyFraming() }
            SettingGroup("Playing", page: .video) {
                SettingToggle(Copy.resume, isOn: $prefs.resumePlayback)
                    .accessibilityIdentifier(TestID.Settings.videoResume)
                SettingToggle(Copy.autoplayNext, isOn: $prefs.autoplayNext)
                    .accessibilityIdentifier(TestID.Settings.videoAutoplayNext)
            }
            SettingGroup("Language", page: .video) {
                SettingChoice(SettingsView.audioLanguageRow, selection: $prefs.audioLanguage,
                              options: SettingsView.audioLanguageOptions)
                .accessibilityIdentifier(TestID.Settings.audioLanguage)
            }
            SettingGroup("", page: .video) { AdvancedMenuLink(page: .video) }
        }
        .testAnchor(TestID.Settings.pageRoot(SettingsPage.video.rawValue))
    }
}

private struct AudioSettingsPage: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        SettingsColumns(title: "Audio", intro: SettingsView.intro(.audio)) {
            // The delays are on Audio sync, a row of their own.
            if prefs.advancedMode {
                SettingGroup("Output", page: .audio) { DownmixRow() }
            } else {
                SettingGroup("", page: .audio) { AdvancedMenuLink(page: .audio) }
            }
        }
        .testAnchor(TestID.Settings.pageRoot(SettingsPage.audio.rawValue))
    }
}

/// Settings → Audio sync: the first time it opens on this device, a card
/// sending the person to their iPhone, which has the walkthrough
/// (`AudioSyncIntro`); then the page itself.
private struct AudioSyncSettingsPage: View {
    /// Its name in test identifiers, beside the map's pages: it isn't one of
    /// them, since only an Apple TV has it.
    static let pageName = "audioSync"

    @State private var showsIntro = AudioSyncIntro.shouldOffer

    var body: some View {
        if showsIntro {
            AudioSyncPhoneCard {
                AudioSyncIntro.markSeen()
                showsIntro = false
            }
        } else {
            AudioSyncRows { showsIntro = true }
        }
    }
}

/// The sync page: a row a frame rate that shows its
/// delay and plays that rate's clip, and the card that points to the iPhone.
private struct AudioSyncRows: View {
    @Environment(Preferences.self) private var prefs
    @Environment(PlayerModel.self) private var player
    var howItWorks: () -> Void

    /// The test about to play, while the flashing-images warning is up over
    /// it: one rate's clip.
    @State private var pendingTest: PlayerModel.DelayRate?

    var body: some View {
        SettingsColumns(title: Copy.audioSync.name, intro: SettingDescription(
            title: Copy.audioSync.name ?? "", symbol: "waveform", tint: SettingsPage.audio.tint, notes: [Copy.audioSync]
        )) {
            SettingGroup("Measure", symbol: "iphone") {
                // First, since the test starts there: the card that sends
                // the person to their iPhone, again.
                SettingButton(Copy.syncOnPhone.name ?? "", notes: [Copy.syncOnPhone], isFirst: true) { howItWorks() }
                    .accessibilityIdentifier(TestID.SyncIntro.onPhone)
            }
            SettingGroup(Copy.beforeMeasuring.name, symbol: "exclamationmark.triangle") {
                // Always in sight, not in the panel, which only speaks for
                // the row in focus. Match Frame Rate is the system's setting:
                // an app can ask whether it is on, not turn it on.
                VStack(alignment: .leading, spacing: 10) {
                    Text(Copy.beforeMeasuring.text)
                        .accessibilityIdentifier(TestID.TVSettings.syncBefore)
                    Text("Apple TV Settings › Video and Audio › Match Content")
                        .foregroundStyle(Theme.textDim)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)
                .padding(.vertical, 8)
            }
            SettingGroup("Audio delay", symbol: "waveform") {
                // One row a frame rate: it shows what is set, and pressing
                // it opens the player on the looped test clip at that rate,
                // where the Sync tab sets this offset over it. The player
                // picks among them by the frame rate of whatever is playing.
                ForEach(PlayerModel.DelayRate.presets) { rate in
                    let note = Copy.audioDelay(rate)
                    SettingButton(note.name ?? "", value: delayName(prefs.audioDelay(forRate: rate.fps)),
                                  notes: [note]) {
                        pendingTest = rate
                    }
                    .accessibilityIdentifier(TestID.TVSettings.audioDelay(rate.fps))
                }
            }
            // A rate with no clip — 48, 120 — still gets a delay of its own
            // from the Sync tab over a video at it, and the player uses it;
            // it just isn't listed here.
        }
        .testAnchor(TestID.Settings.pageRoot(AudioSyncSettingsPage.pageName))
        // The clip flashes the whole screen once a second, which is the
        // kind of picture a photosensitive viewer needs to be told about
        // before it starts — every time, since whoever is holding the
        // remote may not be whoever read the iPhone's walkthrough.
        .alert("Flashing images", isPresented: Binding(
            get: { pendingTest != nil }, set: { if !$0 { pendingTest = nil } }
        ), presenting: pendingTest) { rate in
            Button("Play the test") { Task { await player.playSyncTest(rate) } }
                .accessibilityIdentifier(TestID.TVSettings.syncTestPlay)
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier(TestID.TVSettings.syncTestCancel)
        } message: { _ in
            Text("The sync test beeps and flashes the whole screen white once a second. Don't play it if anyone watching is sensitive to flashing light.")
        }
    }

    /// Stored in seconds like the player reads it; shown in milliseconds
    /// like the player names it.
    private func delayName(_ seconds: Double) -> String {
        PlayerModel.audioDelayName(Int((seconds * 1000).rounded()))
    }
}

private struct SubtitleSettingsPage: View {
    @Environment(Preferences.self) private var prefs
    @Environment(PlayerModel.self) private var player

    var body: some View {
        @Bindable var prefs = prefs
        SettingsColumns(title: "Subtitles", intro: SettingsView.intro(.subtitles)) {
            SettingGroup(nil, page: .subtitles) {
                SettingChoice(SettingsView.subtitleLanguageRow, selection: $prefs.subtitleLanguage,
                              options: SettingsView.subtitleLanguageOptions, isFirst: true)
                .accessibilityIdentifier(TestID.Settings.subtitlesLanguage)
                if prefs.advancedMode { ForcedOnlyRow() }
            }
            if prefs.advancedMode {
                SettingGroup("Appearance", page: .subtitles) { SubtitleStyleRows() }
            } else {
                SettingGroup("", page: .subtitles) { AdvancedMenuLink(page: .subtitles) }
            }
        }
        .testAnchor(TestID.Settings.pageRoot(SettingsPage.subtitles.rawValue))
        .onChange(of: prefs.subtitleSize) { _, _ in player.refreshSubtitleStyling() }
        .onChange(of: prefs.subtitleBackground) { _, _ in player.refreshSubtitleStyling() }
    }
}

private struct LiveTVSettingsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        SettingsColumns(title: "Live TV", intro: SettingsView.intro(.liveTV)) {
            if prefs.advancedMode {
                SettingGroup(nil, page: .liveTV) { LiveTVSourceRow() }
                if prefs.liveTVSource == .custom {
                    SettingGroup("Playlist", symbol: "list.bullet.rectangle") {
                        SettingTextEntry(Copy.iptvPlaylist, text: $prefs.iptvPlaylistURL)
                            .accessibilityIdentifier(TestID.Settings.liveTVPlaylistURL)
                        SettingTextEntry(Copy.iptvGuide, text: $prefs.iptvGuideURL)
                            .accessibilityIdentifier(TestID.Settings.liveTVGuideURL)
                        SettingTextEntry(Copy.iptvUserAgent, text: $prefs.iptvUserAgent, emptyValue: "Default")
                            .accessibilityIdentifier(TestID.Settings.liveTVUserAgent)
                        SettingChoice(Copy.iptvRefresh, selection: $prefs.iptvRefreshMinutes,
                                      options: SettingsView.iptvRefreshChoices.map { ($0.minutes, $0.label) })
                        .accessibilityIdentifier(TestID.Settings.liveTVRefreshInterval)
                    }
                }
            }
            SettingGroup(prefs.advancedMode ? "" : nil, page: .liveTV) {
                SettingButton(Copy.refreshNow.name ?? "", notes: [Copy.refreshNow], isFirst: !prefs.advancedMode) {
                    prefs.liveTVRefreshToken += 1
                    app.toast("Refreshing Live TV…", tone: .info)
                }
                .accessibilityIdentifier(TestID.Settings.liveTVRefreshNow)
                if prefs.advancedMode, prefs.liveTVSource == .custom { TVArtworkProbe() }
                AdvancedMenuLink(page: .liveTV)
            }
        }
        .testAnchor(TestID.Settings.pageRoot(SettingsPage.liveTV.rawValue))
    }
}

private struct LibraryCopySettingsPage: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        let index = LibraryIndex.shared
        SettingsColumns(title: "Library copy", intro: SettingDescription(
            title: "Library copy", symbol: SettingsPage.libraryCopy.symbol, tint: SettingsPage.libraryCopy.tint,
            notes: [Copy.libraryCopy]
        )) {
            SettingGroup(nil, page: .libraryCopy) {
                SettingToggle(Copy.libraryCopy, isOn: $prefs.keepsLibraryCopy, isFirst: true)
                    .accessibilityIdentifier(TestID.Settings.libraryCopyKeep)
                    .environment(\.settingIsHeld, !prefs.advancedMode)
            }
            if prefs.keepsLibraryCopy {
                SettingGroup("", page: .libraryCopy) {
                    SettingInfo("Status", value: LibraryCopyText.status(index), notes: [Copy.libraryCopyStatus])
                        .accessibilityIdentifier(TestID.Settings.libraryCopyStatus)
                    SettingInfo("Saved", value: LibraryCopyText.contents(index), notes: [Copy.libraryCopyContents])
                        .accessibilityIdentifier(TestID.Settings.libraryCopyContents)
                }
                SettingGroup("", page: .libraryCopy) {
                    SettingButton(Copy.syncNow.name ?? "", notes: [Copy.syncNow]) {
                        Task { await LibraryIndex.shared.sync(force: true) }
                    }
                    .disabled(index.isSyncing)
                    .accessibilityIdentifier(TestID.Settings.libraryCopySyncNow)
                    SettingButton(Copy.deleteCopy.name ?? "", role: .destructive, notes: [Copy.deleteCopy]) {
                        LibraryIndex.shared.wipe()
                    }
                    .accessibilityIdentifier(TestID.Settings.libraryCopyDelete)
                }
            }
        }
        .testAnchor(TestID.Settings.pageRoot(SettingsPage.libraryCopy.rawValue))
        .onChange(of: prefs.keepsLibraryCopy) { _, on in LibraryIndex.shared.setEnabled(on) }
    }
}

private struct AboutSettingsPage: View {
    var body: some View {
        SettingsColumns(title: "About", intro: SettingDescription(
            title: "About", symbol: SettingsPage.about.symbol, tint: SettingsPage.about.tint, notes: [Copy.about]
        )) {
            SettingGroup(nil, page: .about) {
                SettingInfo("Aquarium", value: "\(Bundle.appVersion) (\(Bundle.appBuild))",
                            notes: [Copy.about], isFirst: true)
                .accessibilityIdentifier(TestID.Settings.aboutVersion)
                SettingInfo("Playback engine", value: "mpv", notes: [Copy.playbackEngine])
                    .accessibilityIdentifier(TestID.Settings.aboutEngine)
            }
            SendLogRows()
        }
        .testAnchor(TestID.Settings.pageRoot(SettingsPage.about.rawValue))
    }
}

/// About → Diagnostics: the log, sent to the server (`DiagnosticLog.send`).
/// The row says how it went, and a row under it what the server filed it as
/// or why it didn't go: the panel on the left is only rewritten when the
/// selector moves, so what changes after a press has to be in the rows.
private struct SendLogRows: View {
    @State private var sending = false
    @State private var outcome: DiagnosticLog.Sent?

    var body: some View {
        SettingGroup("Diagnostics", page: .about) {
            SettingButton(Copy.sendLog.name ?? "", value: Self.status(sending: sending, outcome: outcome),
                          notes: [Copy.sendLog]) {
                guard !sending else { return }
                sending = true
                Task {
                    outcome = await DiagnosticLog.send()
                    sending = false
                }
            }
            .accessibilityIdentifier(TestID.Settings.aboutSendLog)
            switch outcome {
            case .sent(let name, _, _):
                SettingInfo(Copy.sentLog.name ?? "", value: name,
                            notes: [SettingNote(text: name), Copy.sentLog])
                    .accessibilityIdentifier(TestID.Settings.aboutSentLog)
            case .failed(let why):
                SettingInfo("Not sent", value: why, notes: [SettingNote(text: why + "."), Copy.sendLog])
                    .accessibilityIdentifier(TestID.Settings.aboutLogNotSent)
            case nil:
                EmptyView()
            }
        }
    }

    /// What the button's row says beside its name.
    static func status(sending: Bool, outcome: DiagnosticLog.Sent?) -> String? {
        if sending { return "Sending…" }
        switch outcome {
        case .sent(_, let bytes, let at):
            return "Sent \(at.formatted(date: .omitted, time: .shortened)) · \(Format.bytes(Int64(bytes)))"
        case .failed: return "Not sent"
        case nil: return nil
        }
    }
}

// MARK: - The two columns

/// What the left-hand panel says: the setting's name and the sentences about
/// it.
struct SettingDescription: Equatable {
    var title: String
    var symbol: String
    /// The colour of the symbol — the page's, where the row belongs to one.
    var tint: Color?
    var paragraphs: [String]
    /// Set on a page's first row, whose arrival has to scroll the page all the
    /// way up rather than just far enough to show the row.
    var isFirst = false

    init(title: String, symbol: String, tint: Color? = nil, notes: [SettingNote], isFirst: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.paragraphs = notes.map(\.text)
        self.isFirst = isFirst
    }
}

/// The page's handler, boxed. A closure in the environment is stored as it
/// is, and SwiftUI cannot compare one update's closure with the last, so an
/// `@Entry` holding one invalidates every reader on every update. A box with
/// no stored properties to compare keeps that quiet.
extension EnvironmentValues {
    /// Called by a row as it takes focus, and as it loses it. The page
    /// supplies it.
    @Entry var describeSetting: (SettingDescription, _ isFocused: Bool) -> Void = { _, _ in }
    /// The symbol of the group a row sits in, for the panel to draw.
    @Entry var settingSectionSymbol = "gearshape"
    /// The colour of that symbol: the group's page's, or the accent.
    @Entry var settingSectionTint: Color? = nil
    /// Basic mode has set these rows: each is a fact, dimmed, that says what
    /// it is set to and does nothing when pressed.
    @Entry var settingIsHeld = false
}

/// A settings page: the panel on the left, the rows on the right.
struct SettingsColumns<Rows: View>: View {
    /// Shown above the rows on a page opened from another; the first page has
    /// the tab strip to say where you are.
    var title: String?
    /// What the panel says before any row has focus.
    let intro: SettingDescription
    @ViewBuilder var rows: Rows

    @State private var described: SettingDescription?

    init(title: String? = nil, intro: SettingDescription, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.intro = intro
        self.rows = rows()
    }

    private static var topID: String { "settings-top" }

    /// Where the rows start, from the top of the screen: level with the panel.
    private static var listTop: CGFloat { 168 }

    /// The page's own background down to the bottom of the tab strip (about
    /// 113 points), then a short fade to nothing — laid over the rows rather
    /// than used to mask them.
    ///
    /// It was a mask, and masking a scroll view renders everything in it
    /// offscreen and composites it through the mask on every frame it moves.
    /// The background is one solid colour, so painting it over the top of the
    /// rows looks the same and costs a rectangle.
    private static var topCover: some View {
        VStack(spacing: 0) {
            Theme.background.frame(height: 120)
            LinearGradient(
                colors: [Theme.background, Theme.background.opacity(0)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 40)
            Spacer(minLength: 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 70) {
            SettingDetailPanel(description: described ?? intro)
                .frame(width: 560)
                .testAnchor(TestID.TVSettings.panel)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.topID)
                        if let title {
                            Text(title)
                                .font(.titleHeading)
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 28)
                                .padding(.top, 20)
                                .accessibilityIdentifier(TestID.TVSettings.pageTitle)
                        }
                        rows
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 60)
                }
                // The tab strip floats over the page rather than above it, and
                // a scroll view's frame runs up underneath it whatever it is
                // told, so rows scrolled past the top were read through the
                // strip. The frame is pinned to the top of the screen on
                // purpose, the rows start where the panel does, and anything
                // above that fades out short of the strip — measured, not read
                // from the safe area, which reports zero here as often as not.
                .contentMargins(.top, Self.listTop, for: .scrollContent)
                .ignoresSafeArea(edges: .top)
                .overlay(alignment: .top) { Self.topCover }
                // What the mask also did: nothing drawn past the list's own
                // edges. A clip rectangle, which needs no offscreen pass.
                .clipped()
                .onChange(of: described) { _, new in
                    guard new?.isFirst == true else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(Self.topID, anchor: .top)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background.ignoresSafeArea())
        .environment(\.describeSetting) { description, isFocused in
            if isFocused {
                described = description
            } else if described == description {
                // Focus has left the rows altogether — up to the tab strip, or
                // onto a page this one opened. Focus moving to the next row
                // replaces the description whichever order the two changes
                // arrive in, so this only sticks when nothing did.
                described = nil
            }
        }
    }
}

private struct SettingDetailPanel: View {
    let description: SettingDescription

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: description.symbol)
                .font(.system(size: 76, weight: .regular))
                .foregroundStyle(description.tint ?? Theme.accent)
                .frame(height: 96, alignment: .bottomLeading)

            Text(description.title)
                .font(.sectionHeading)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(TestID.TVSettings.panelTitle)

            ForEach(description.paragraphs, id: \.self) { paragraph in
                Text(paragraph)
                    .font(.callout)
                    .foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 40)
        .animation(.easeOut(duration: 0.15), value: description)
    }
}

// MARK: - Groups and rows

struct SettingGroup<Content: View>: View {
    /// Nil for no heading and no gap above — a page's first group; empty for
    /// the gap without a heading.
    let title: String?
    let symbol: String
    var tint: Color?
    @ViewBuilder var content: Content

    init(_ title: String?, symbol: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    /// A group of one page's rows: its symbol and colour in the panel.
    init(_ title: String?, page: SettingsPage, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = page.symbol
        self.tint = page.tint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textDim)
                    .padding(.horizontal, 28)
                    .padding(.top, title.isEmpty ? 24 : 40)
                    .padding(.bottom, title.isEmpty ? 0 : 10)
            } else {
                Spacer().frame(height: 24)
            }
            content
        }
        .environment(\.settingSectionSymbol, symbol)
        .environment(\.settingSectionTint, tint)
    }
}

/// What every row looks like: a name on the left, where it stands on the
/// right, and nothing behind it until the selector arrives — at which point it
/// turns white, the way a row does in the system's own Settings.
struct SettingRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusReader { isFocused in
            configuration.label
                .padding(.horizontal, 28)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .fill(isFocused ? Color.white : .clear)
                )
                .scaleEffect(isFocused ? 1.02 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: isFocused ? 12 : 0, y: isFocused ? 6 : 0)
                .opacity(configuration.isPressed ? 0.85 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

/// The inside of a row, coloured for whether it has focus.
struct SettingRowLabel: View {
    let title: String
    var value: String?
    var tone: Color?
    var titleColour: Color?
    var chevron = false
    var checked = false

    @Environment(\.isFocused) private var isFocused

    private static let focusedText = Color(hex: 0x16161F)
    private static let focusedDim = Color(hex: 0x55556A)

    var body: some View {
        HStack(spacing: 20) {
            Text(title)
                .foregroundStyle(isFocused ? Self.focusedText : (titleColour ?? Theme.text))
                .lineLimit(1)
            Spacer(minLength: 20)
            if let tone {
                Circle().fill(tone).frame(width: 12, height: 12)
            }
            if let value {
                Text(value)
                    .foregroundStyle(isFocused ? Self.focusedDim : Theme.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isFocused ? Self.focusedDim : Theme.textDim)
            }
            if checked {
                Image(systemName: "checkmark")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(isFocused ? Self.focusedText : Theme.accent)
            }
        }
    }
}

/// Tells the panel about a row when the row takes focus. Goes on a button's
/// label, which is where the button's focus can be read.
struct DescribesSetting: ViewModifier {
    let title: String
    let notes: [SettingNote]
    var isFirst = false
    /// The page this row opens, whose symbol and colour the panel shows
    /// instead of the group's.
    var page: SettingsPage?

    @Environment(\.describeSetting) private var describe
    @Environment(\.settingSectionSymbol) private var sectionSymbol
    @Environment(\.settingSectionTint) private var sectionTint
    /// The focus of the button this label is inside. Not a `@FocusState` on
    /// the button: that one is never told when focus leaves for the tab strip,
    /// which left the panel describing a row nobody was on.
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content
            .onChange(of: isFocused) { _, focused in
                describe(SettingDescription(title: title, symbol: page?.symbol ?? sectionSymbol,
                                            tint: page?.tint ?? sectionTint, notes: notes, isFirst: isFirst), focused)
            }
    }
}

extension View {
    func describes(_ title: String, _ notes: [SettingNote], isFirst: Bool = false, page: SettingsPage? = nil) -> some View {
        modifier(DescribesSetting(title: title, notes: notes, isFirst: isFirst, page: page))
    }
}

/// A fact: selectable so it can be read about and so the page scrolls to it,
/// and pressing it does nothing, as with the About rows in the system's own
/// Settings.
struct SettingInfo: View {
    let title: String
    let value: String
    var tone: Color?
    let notes: [SettingNote]
    var isFirst = false

    init(_ title: String, value: String, tone: Color? = nil, notes: [SettingNote], isFirst: Bool = false) {
        self.title = title
        self.value = value
        self.tone = tone
        self.notes = notes
        self.isFirst = isFirst
    }

    var body: some View {
        Button {} label: {
            SettingRowLabel(title: title, value: value, tone: tone)
                .describes(title, notes, isFirst: isFirst)
        }
        .buttonStyle(SettingRowStyle())
    }
}

/// A switch or a choice that basic mode holds: what it is set to, dimmed.
private struct HeldSetting: View {
    let note: SettingNote
    let value: String
    let also: [SettingNote]
    let isFirst: Bool

    var body: some View {
        SettingInfo(note.name ?? "", value: value, notes: [note] + also + [Copy.advancedMenu], isFirst: isFirst)
            .opacity(0.6)
    }
}

/// A row that does something when pressed. With a `value`, it is also a
/// fact — the audio delay rows show what is set and open the test that
/// sets it.
struct SettingButton: View {
    let title: String
    var value: String?
    var role: ButtonRole?
    let notes: [SettingNote]
    var isFirst = false
    let action: () -> Void

    init(_ title: String, value: String? = nil, role: ButtonRole? = nil, notes: [SettingNote],
         isFirst: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.value = value
        self.role = role
        self.notes = notes
        self.isFirst = isFirst
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            SettingRowLabel(title: title, value: value,
                            titleColour: role == .destructive ? Theme.danger : Theme.accent)
                .describes(title, notes, isFirst: isFirst)
        }
        .buttonStyle(SettingRowStyle())
    }
}

/// A switch, drawn as the system's Settings draws one: the row says On or Off,
/// and pressing it flips.
private struct SettingToggle: View {
    let note: SettingNote
    @Binding var isOn: Bool
    var also: [SettingNote]
    var isFirst: Bool

    init(_ note: SettingNote, isOn: Binding<Bool>, also: [SettingNote] = [], isFirst: Bool = false) {
        self.note = note
        self._isOn = isOn
        self.also = also
        self.isFirst = isFirst
    }

    @Environment(\.settingIsHeld) private var isHeld

    var body: some View {
        if isHeld {
            HeldSetting(note: note, value: isOn ? "On" : "Off", also: also, isFirst: isFirst)
        } else {
            Button { isOn.toggle() } label: {
                SettingRowLabel(title: note.name ?? "", value: isOn ? "On" : "Off")
                    .describes(note.name ?? "", [note] + also, isFirst: isFirst)
            }
            .buttonStyle(SettingRowStyle())
        }
    }
}

/// A row that opens a page of its own.
struct SettingLink<Destination: View>: View {
    let note: SettingNote
    var value: String?
    /// The page the row opens, when it is one of the map's: its tile in the
    /// panel while the selector rests here.
    var page: SettingsPage?
    var isFirst = false
    let destination: () -> Destination

    init(_ note: SettingNote, value: String? = nil, page: SettingsPage? = nil, isFirst: Bool = false,
         route: Route? = nil, @ViewBuilder destination: @escaping () -> Destination) {
        self.note = note
        self.value = value
        self.page = page
        self.isFirst = isFirst
        self.route = route
        self.destination = destination
    }

    /// Set for a page that must outlive its tab's page being rebuilt: the
    /// stack's path in `AppModel` holds it, not the link. See the Account row.
    var route: Route?

    var body: some View {
        Group {
            if let route {
                NavigationLink(value: route) { label }
            } else {
                NavigationLink(destination: destination) { label }
            }
        }
        .buttonStyle(SettingRowStyle())
    }

    private var label: some View {
        SettingRowLabel(title: note.name ?? "", value: value, chevron: true)
            .describes(note.name ?? "", [note], isFirst: isFirst, page: page)
    }
}

/// One of a list: the row shows the current choice, and opens the list.
private struct SettingChoice<Value: Hashable>: View {
    let note: SettingNote
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    var also: [SettingNote]
    var isFirst: Bool
    /// The options that are the server converting video: greyed out on the
    /// page, under "Transcode Not Available", while it won't.
    var needsTranscoding: ((Value) -> Bool)?

    init(_ note: SettingNote, selection: Binding<Value>, options: [(Value, String)],
         also: [SettingNote] = [], isFirst: Bool = false, needsTranscoding: ((Value) -> Bool)? = nil) {
        self.note = note
        self._selection = selection
        self.options = options.map { (value: $0.0, label: $0.1) }
        self.also = also
        self.isFirst = isFirst
        self.needsTranscoding = needsTranscoding
    }

    @Environment(\.settingSectionSymbol) private var symbol
    @Environment(\.settingIsHeld) private var isHeld

    var body: some View {
        if isHeld {
            HeldSetting(note: note, value: options.first { $0.value == selection }?.label ?? "", also: also, isFirst: isFirst)
        } else {
            link
        }
    }

    private var link: some View {
        NavigationLink {
            SettingChoiceList(
                description: SettingDescription(title: note.name ?? "", symbol: symbol, notes: [note] + also),
                selection: $selection,
                options: options,
                needsTranscoding: needsTranscoding
            )
        } label: {
            SettingRowLabel(
                title: note.name ?? "",
                value: options.first { $0.value == selection }?.label,
                chevron: true
            )
                .describes(note.name ?? "", [note] + also, isFirst: isFirst)
        }
        .buttonStyle(SettingRowStyle())
    }
}

/// The page a choice opens onto: the setting described on the left, and the
/// options with a tick against the current one. Picking one goes straight back.
private struct SettingChoiceList<Value: Hashable>: View {
    let description: SettingDescription
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    var needsTranscoding: ((Value) -> Bool)?

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Int?

    /// Whether an option is one the server won't make for this account
    /// just now. Read here, so an open page changes with the answer.
    private func isUnavailable(_ value: Value) -> Bool {
        guard let needsTranscoding, !TranscodeAccess.shared.rights.video else { return false }
        return needsTranscoding(value)
    }

    @ViewBuilder
    private func row(_ index: Int, _ option: (value: Value, label: String), unavailable: Bool) -> some View {
        Button {
            selection = option.value
            dismiss()
        } label: {
            SettingRowLabel(title: option.label, titleColour: unavailable ? Theme.textDim : nil,
                            checked: option.value == selection)
        }
        .buttonStyle(SettingRowStyle())
        .focused($focused, equals: index)
        .disabled(unavailable)
        .opacity(unavailable ? 0.5 : 1)
        .accessibilityIdentifier(TestID.TVSettings.choiceOption(String(describing: option.value)))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 70) {
            SettingDetailPanel(description: description)
                .frame(width: 560)
                .testAnchor(TestID.TVSettings.panel)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    // What can be chosen first; then, once, the words, and
                    // under them what can't.
                    let all = Array(options.enumerated())
                    ForEach(all.filter { !isUnavailable($0.element.value) }, id: \.offset) { index, option in
                        row(index, option, unavailable: false)
                    }
                    let greyed = all.filter { isUnavailable($0.element.value) }
                    if !greyed.isEmpty {
                        TranscodeUnavailableCaption(id: TestID.Transcode.tvChoiceList)
                            .padding(.horizontal, 28)
                            .padding(.top, 24)
                            .padding(.bottom, 6)
                        ForEach(greyed, id: \.offset) { index, option in
                            row(index, option, unavailable: true)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 40)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background.ignoresSafeArea())
        .defaultFocus($focused, options.firstIndex { $0.value == selection } ?? 0)
        .watchesTranscodeRights()
        .testAnchor(TestID.TVSettings.choiceList)
    }
}

/// A line of text — a URL, a user agent. The row shows what is set; pressing
/// it asks for a new one.
private struct SettingTextEntry: View {
    let note: SettingNote
    @Binding var text: String
    var emptyValue: String

    @State private var isEditing = false
    @State private var draft = ""

    init(_ note: SettingNote, text: Binding<String>, emptyValue: String = "Not set") {
        self.note = note
        self._text = text
        self.emptyValue = emptyValue
    }

    var body: some View {
        Button {
            draft = text
            isEditing = true
        } label: {
            SettingRowLabel(title: note.name ?? "", value: text.isEmpty ? emptyValue : text, chevron: true)
                .describes(note.name ?? "", [note])
        }
        .buttonStyle(SettingRowStyle())
        .alert(note.name ?? "", isPresented: $isEditing) {
            // The system keyboard is titled with this, so it names the setting.
            TextField(note.name ?? "", text: $draft)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier(TestID.TVSettings.textEntryField)
            Button("Save") { text = draft.trimmingCharacters(in: .whitespacesAndNewlines) }
                .accessibilityIdentifier(TestID.TVSettings.textEntrySave)
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier(TestID.TVSettings.textEntryCancel)
        }
    }
}

/// "Why is the channel column empty?", answered on the device that is asking —
/// see `ArtworkProbeRow` on the other platforms. The report is printed under
/// the row; what the playlist produced last time it was read is in the panel.
private struct TVArtworkProbe: View {
    @State private var results: [ArtworkProbe.Result] = []
    @State private var isRunning = false
    @State private var hasRun = false

    private var notes: [SettingNote] {
        var notes = [Copy.artworkProbe]
        if let summary = LiveTVStore.shared.summary {
            notes.append(SettingNote(text: "Last read: " + SettingsView.playlistSummary(summary) + "."))
        }
        return notes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                Task { await run() }
            } label: {
                SettingRowLabel(
                    title: hasRun ? "Check channel artwork again" : "Check channel artwork",
                    value: isRunning ? "Checking…" : nil,
                    titleColour: Theme.accent
                )
                    .describes(Copy.artworkProbe.name ?? "", notes)
            }
            .buttonStyle(SettingRowStyle())
            .disabled(isRunning)
            .accessibilityIdentifier(TestID.Settings.liveTVArtworkCheck)

            if hasRun, results.isEmpty {
                Text(SettingsView.noChannelsYet)
                    .font(.caption)
                    .foregroundStyle(Theme.textDim)
                    .padding(.horizontal, 28)
                    .accessibilityIdentifier(TestID.Settings.liveTVArtworkEmpty)
            }

            ForEach(results) { ArtworkProbeResultView(result: $0) }
                .padding(.horizontal, 28)
        }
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
