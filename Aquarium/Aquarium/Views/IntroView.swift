//  The first-run intro, drawn. The plan (which screens, when it is due, what
//  skipping does) is `Intro` in Core/Intro.swift.
//
//  One screen at a time: a slot for a video or animation at the top
//  (`IntroArt`: a small looping animation of what the screen is about), a title, a few
//  plain sentences, and at most a handful of controls. Skip is on every
//  screen. The controls write straight to `Preferences`, so what someone
//  already had set is what they see, and leaving half-way keeps what was
//  done so far.
//
//  The same view on an iPhone, an iPad, a Mac and an Apple TV: over the
//  whole screen everywhere but a Mac, where it is a sheet. Menus rather than
//  pushed lists for the choices, so it needs no navigation of its own and a
//  remote can drive it.

import SwiftUI

struct IntroView: View {
    @Environment(Preferences.self) private var prefs
    @Environment(JellyfinClient.self) private var client

    /// Finished or skipped: the caller takes the screen down.
    var onDone: () -> Void

    /// New to the app, or had it before this build: see `Intro.noteLaunch`.
    private let newcomer = Intro.isNewcomerNow

    @State private var step: IntroStep = .mode
    /// Which mode the first screen has selected.
    @State private var wantsAdvanced: Bool?
    /// Continue was pressed on the first screen, so the mode is the person's.
    @State private var chose = false
    @State private var rights = TranscodeRights.all
    @State private var connectingSeerr = false
    #if os(iOS)
    @State private var choosingIcon = false
    #endif

    private var advancedSelected: Bool {
        wantsAdvanced ?? Intro.startsAdvanced(newcomer: newcomer, current: prefs.advancedMode)
    }

    /// The path being walked: the mode chosen, once it has been.
    private var steps: [IntroStep] { Intro.steps(advanced: chose ? prefs.advancedMode : advancedSelected) }

    private var index: Int { steps.firstIndex(of: step) ?? 0 }
    private var isLast: Bool { index == steps.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.gap) {
                    IntroArt(step: step, advanced: chose ? prefs.advancedMode : advancedSelected)
                    Text(title)
                        .font(Layout.titleFont)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(TestID.Intro.title)
                    content
                }
                .frame(maxWidth: Layout.width, alignment: .leading)
                .padding(.horizontal, Layout.side)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
                .testAnchor(TestID.Intro.step(step.rawValue))
            }
            bottomBar
        }
        #if os(macOS)
        .frame(width: 560, height: 640)
        #else
        .background(Theme.background.ignoresSafeArea())
        #endif
        .interactiveDismissDisabled()
        .task {
            // What the server lets this account convert, read once. Until it
            // answers (or if it can't be asked) everything is offered.
            if let read = await TranscodeRights.read(from: client) {
                rights = read
                Intro.apply(read, prefs: prefs)
            }
        }
        #if os(macOS)
        .sheet(isPresented: $connectingSeerr) { SeerrConnectView() }
        #else
        .fullScreenCover(isPresented: $connectingSeerr) { SeerrConnectView() }
        #endif
        .testAnchor(TestID.Intro.root)
    }

    // MARK: - Bars

    private var topBar: some View {
        HStack {
            Text("\(index + 1) of \(steps.count)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.textDim)
            Spacer()
            Button("Skip Setup") { skip() }
                .appButtonStyle()
                .accessibilityIdentifier(TestID.Intro.skip)
        }
        .padding(.horizontal, Layout.side)
        .padding(.vertical, 12)
        .introFocusSection()
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if index > 0 {
                Button("Back") { step = steps[index - 1] }
                    .appButtonStyle()
                    .accessibilityIdentifier(TestID.Intro.back)
            }
            // In the corner where a hand finds it; on a television under the
            // choices, where "down" on the remote leads.
            #if !os(tvOS)
            Spacer()
            #endif
            Button(isLast ? "Done" : "Continue") { advance() }
                .appButtonStyle(prominent: true)
                .accessibilityIdentifier(TestID.Intro.next)
        }
        .padding(.horizontal, Layout.side)
        .padding(.vertical, 14)
        .introFocusSection()
    }

    private func advance() {
        if step == .mode {
            let advanced = advancedSelected
            chose = true
            if prefs.advancedMode != advanced { prefs.advancedMode = advanced }
            // The mode decides what the server's limits change.
            Intro.apply(rights, prefs: prefs)
        }
        guard !isLast else { return finish() }
        step = steps[index + 1]
    }

    private func skip() {
        let mode = Intro.modeAfterSkip(newcomer: newcomer, chose: chose, current: prefs.advancedMode)
        if prefs.advancedMode != mode { prefs.advancedMode = mode }
        finish()
    }

    private func finish() {
        Intro.markDone()
        onDone()
    }

    // MARK: - Screens

    private var title: String {
        switch step {
        case .mode: newcomer ? "Welcome to Aquarium" : "Set up Aquarium your way"
        case .quality: "Streaming quality"
        case .downloads: "Downloads"
        case .languages: prefs.advancedMode ? "Languages" : "Your language"
        case .appearance: "Appearance"
        case .liveTV: "Live TV"
        case .seerr: "Requests with Seerr"
        case .audioSync: "Sound in step on Apple TV"
        }
    }

    @ViewBuilder
    private var content: some View {
        @Bindable var prefs = prefs
        switch step {
        case .mode: modeScreen
        case .quality: qualityScreen
        case .downloads: downloadsScreen
        case .languages: languagesScreen
        case .appearance: appearanceScreen
        case .liveTV: liveTVScreen
        case .seerr: seerrScreen
        case .audioSync: audioSyncScreen
        }
    }

    // MARK: Mode

    @ViewBuilder
    private var modeScreen: some View {
        say(newcomer
            ? "A few quick choices and you're in. First, how much do you want to set yourself? You can change this any time in Settings, under Advanced."
            : "Aquarium now has a basic and an advanced mode. Everything you had set is still here and is shown as you go. You can change the mode any time in Settings, under Advanced.")
        modeCard(advanced: false, name: "Basic",
                 text: "Aquarium makes the technical choices for you. Best for most people.",
                 id: TestID.Intro.basic)
        modeCard(advanced: true, name: "Advanced",
                 text: "For someone who understands Jellyfin and how it works, or who runs the server. Every setting is yours to change.",
                 id: TestID.Intro.advanced)
    }

    private func modeCard(advanced: Bool, name: String, text: String, id: String) -> some View {
        let on = advancedSelected == advanced
        return Button {
            wantsAdvanced = advanced
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(on ? Theme.accent : Theme.textDim)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.headline).foregroundStyle(Theme.text)
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textBody)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(on ? Theme.accent : Theme.border, lineWidth: on ? 2 : 0.5)
            )
        }
        .rowButtonStyle()
        .accessibilityIdentifier(id)
        .accessibilityValue(on ? "selected" : "")
    }

    // MARK: Quality

    @ViewBuilder
    private var qualityScreen: some View {
        @Bindable var prefs = prefs
        if prefs.advancedMode {
            say("Your server can shrink a film as it plays so it fits your connection. That is called transcoding. Auto picks the best quality the connection allows and adjusts as it goes; any other choice holds every stream there.")
            #if !os(macOS)
            panel {
                row("Streaming quality") {
                    Picker("Streaming quality", selection: SettingsView.qualityBinding) {
                        if rights.streamingQualityChoices {
                            Text("Auto").tag(PlayerModel.QualitySelection.auto)
                            ForEach(Quality.choices, id: \.label) {
                                Text($0.label).tag(PlayerModel.QualitySelection.stream($0.maxBitrate))
                            }
                        } else {
                            Text(Quality.choices[0].label).tag(PlayerModel.QualitySelection.stream(nil))
                        }
                    }
                    .introMenu()
                    .disabled(!rights.streamingQualityChoices)
                    .accessibilityIdentifier(TestID.Settings.videoQuality)
                }
                #if !os(tvOS)
                Toggle("Test connection speed before playing", isOn: $prefs.speedCheck)
                    .disabled(!prefs.adaptiveQuality)
                    .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
                #endif
            }
            #else
            say("On a Mac the quality is picked in the player, and Auto is where it starts.")
            panel {
                Toggle("Test connection speed before playing", isOn: $prefs.speedCheck)
                    .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
            }
            #endif
        } else {
            say("Your server can shrink a film as it plays so it fits your connection. That is called transcoding. Aquarium picks the best quality your connection allows and adjusts as it goes, so there is nothing to set.")
            panel {
                row("Streaming quality") {
                    Text(rights.streamingQualityChoices ? "Auto" : "Original")
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Intro.qualityValue)
                }
            }
        }
        if let note = rights.streamingNote {
            warn(note, id: TestID.Intro.streamingNote)
            transcodeHelp
        }
    }

    /// Jellyfin's own page on transcoding. A television has no browser, so
    /// it shows the address to open elsewhere.
    @ViewBuilder
    private var transcodeHelp: some View {
        #if os(tvOS)
        Text("More about this: jellyfin.org/docs, under Transcoding.")
            .font(.footnote)
            .foregroundStyle(Theme.textDim)
            .accessibilityIdentifier(TestID.Intro.transcodeHelp)
        #else
        Link("How transcoding works, on Jellyfin's site", destination: TranscodeRights.help)
            .font(.subheadline)
            .accessibilityIdentifier(TestID.Intro.transcodeHelp)
        #endif
    }

    // MARK: Downloads

    @ViewBuilder
    private var downloadsScreen: some View {
        #if !os(tvOS)
        @Bindable var prefs = prefs
        if prefs.advancedMode {
            say("Films, episodes and music can be kept on this device to play with no connection. Original keeps the server's file as it is; the other qualities are converted by the server to take less room.")
            panel {
                row("Download quality") {
                    Picker("Download quality", selection: $prefs.downloadQuality) {
                        ForEach(rights.convertedDownloads ? DownloadQualities.all : [DownloadQualities.all[0]]) {
                            Text($0.label).tag($0.label)
                        }
                    }
                    .introMenu()
                    .disabled(!rights.convertedDownloads)
                    .accessibilityIdentifier(TestID.Settings.downloadsQuality)
                }
                Stepper("Downloads at once: \(prefs.downloadConcurrency)", value: $prefs.downloadConcurrency,
                        in: 1...Preferences.maxDownloadConcurrency)
                Toggle("Convert one at a time", isOn: $prefs.transcodesOneAtATime)
                    .disabled(!rights.convertedDownloads)
                Toggle("Only on Wi-Fi", isOn: $prefs.downloadsWiFiOnly)
            }
        } else {
            say("Films, episodes and music can be kept on this device to play with no connection: on a plane, on the road, or when the server is off. Look for the download button on any title. What you download is in the Downloads section, and you can pick how much room it takes in Settings, under Storage.")
        }
        if let note = rights.downloadNote {
            warn(note, id: TestID.Intro.downloadNote)
            transcodeHelp
        }
        #endif
    }

    // MARK: Languages

    @ViewBuilder
    private var languagesScreen: some View {
        @Bindable var prefs = prefs
        if prefs.advancedMode {
            say("Which sound and which subtitles a film opens with, when it has a choice. The player remembers what you pick for each show after that.")
            panel {
                row("Audio") {
                    Picker("Audio", selection: $prefs.audioLanguage) {
                        ForEach(Languages.audioChoices, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .introMenu()
                    .accessibilityIdentifier(TestID.Settings.audioLanguage)
                }
                row("Subtitles") {
                    Picker("Subtitles", selection: $prefs.subtitleLanguage) {
                        ForEach(Languages.subtitleChoices, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .introMenu()
                    .accessibilityIdentifier(TestID.Settings.subtitlesLanguage)
                }
                #if !os(tvOS)
                row("Download audio") {
                    Picker("Download audio", selection: $prefs.downloadAudioLanguage) {
                        Text("Same as playback").tag(Languages.sameAsPlayback)
                        ForEach(Languages.audioChoices, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .introMenu()
                }
                #endif
            }
        } else {
            say("Pick the language you watch in. Films open with sound in it when they have it, and with subtitles in it when the sound is in another language. Downloads follow the same choice.")
            panel {
                row("Language") {
                    Picker("Language", selection: Binding(
                        get: { Intro.oneLanguage(prefs) },
                        set: { Intro.setOneLanguage($0, prefs: prefs) }
                    )) {
                        Text("Whatever the film comes with").tag("")
                        ForEach(Languages.all, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .introMenu()
                    .accessibilityIdentifier(TestID.Intro.language)
                }
            }
        }
    }

    // MARK: Appearance

    @ViewBuilder
    private var appearanceScreen: some View {
        @Bindable var prefs = prefs
        say("Light, dark, or whatever the device is set to.")
        panel {
            row("Theme") {
                Picker("Theme", selection: $prefs.theme) {
                    ForEach(ThemePref.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .introMenu()
                .accessibilityIdentifier(TestID.Settings.theme)
            }
            #if os(iOS)
            Button("Choose an App Icon…") { choosingIcon = true }
                .accessibilityIdentifier(TestID.Intro.appIcon)
                .sheet(isPresented: $choosingIcon) {
                    NavigationStack {
                        AppIconSettingsView()
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) { Button("Done") { choosingIcon = false } }
                            }
                    }
                }
            #endif
        }
    }

    // MARK: Live TV

    @ViewBuilder
    private var liveTVScreen: some View {
        @Bindable var prefs = prefs
        say("Live TV comes from your Jellyfin server when it has a tuner set up. If you have a channel list of your own (an M3U playlist), Aquarium can play that directly instead.")
        panel {
            row("Source") {
                Picker("Source", selection: $prefs.liveTVSource) {
                    ForEach(LiveTVSource.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .introMenu()
                .accessibilityIdentifier(TestID.Settings.liveTVSource)
            }
            if prefs.liveTVSource == .custom {
                TextField("Playlist address (M3U)", text: $prefs.iptvPlaylistURL)
                    .introURLField()
                TextField("Guide address (XMLTV, optional)", text: $prefs.iptvGuideURL)
                    .introURLField()
            }
        }
    }

    // MARK: Seerr

    @ViewBuilder
    private var seerrScreen: some View {
        say("Seerr is a separate server some Jellyfin owners run. With it connected you can ask for films and shows the library doesn't have yet, right from Search.")
        if !prefs.advancedMode {
            Text("If you don't know what this is, that's fine. Ask whoever runs your server whether they have Seerr, and skip this for now.")
                .font(.subheadline)
                .foregroundStyle(Theme.textBody)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(TestID.Intro.seerrAskOwner)
        }
        panel {
            if let connection = SeerrClient.shared.connection {
                row("Connected to") {
                    Text(connection.host)
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Intro.seerrConnected)
                }
            } else {
                Button("Connect to Seerr…") { connectingSeerr = true }
                    .accessibilityIdentifier(TestID.Intro.seerrConnect)
            }
        }
        if prefs.advancedMode {
            say("You can sign in with your Jellyfin account or with a Seerr account of its own. It can be connected later in Settings, under Account.")
        }
    }

    // MARK: Audio sync

    @ViewBuilder
    private var audioSyncScreen: some View {
        say("A television or a soundbar often plays sound a moment after the picture. Aquarium on Apple TV can correct that, with a correction of its own for films and for each kind of television, since each can lag by a different amount.")
        #if os(tvOS)
        say("When lips and voices don't line up, open Settings, then Audio, then Audio delay. There is a test clip there that helps you set it by eye and ear.")
        #else
        say("If you use Aquarium on an Apple TV and lips and voices don't line up, open Settings there, then Audio, then Audio delay. Nothing needs setting on this device.")
        #endif
    }

    // MARK: - Pieces

    private func say(_ text: String) -> some View {
        Text(text)
            .font(Layout.bodyFont)
            .foregroundStyle(Theme.textBody)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warn(_ text: String, id: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.subheadline)
            .foregroundStyle(Theme.warn)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5))
    }

    private func row<Control: View>(_ name: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(name).foregroundStyle(Theme.text)
            Spacer(minLength: 12)
            control()
        }
    }

    private enum Layout {
        #if os(tvOS)
        static let width: CGFloat = 1100
        static let side: CGFloat = 80
        static let gap: CGFloat = 28
        static let titleFont = Font.title2.weight(.bold)
        static let bodyFont = Font.body
        #else
        static let width: CGFloat = 560
        static let side: CGFloat = 24
        static let gap: CGFloat = 18
        static let titleFont = Font.title.weight(.bold)
        static let bodyFont = Font.body
        #endif
    }
}

private extension View {
    /// On a television the buttons sit in the corners, off to the side of
    /// the choices: a focus section lets "down" and "up" find them from
    /// anywhere across the screen.
    @ViewBuilder
    func introFocusSection() -> some View {
        #if os(tvOS)
        frame(maxWidth: .infinity).focusSection()
        #else
        self
        #endif
    }

    /// A choice as a menu: no pushed list, so the intro needs no navigation.
    func introMenu() -> some View {
        pickerStyle(.menu).labelsHidden()
    }

    @ViewBuilder
    func introURLField() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled().textFieldStyle(.roundedBorder)
        #elseif os(macOS)
        autocorrectionDisabled().textFieldStyle(.roundedBorder)
        #else
        autocorrectionDisabled()
        #endif
    }
}

// MARK: - The video slot

/// The slot at the top of each screen: a small looping animation of what the
/// screen is about, drawn in code (Views/IntroAnimations.swift). Which one,
/// and whether it runs or holds still, is Core/IntroAnimation.swift: still
/// under Reduce Motion, and in a UI test, where a view that never rests is
/// never idle.
struct IntroArt: View {
    let step: IntroStep
    /// The path being walked: streaming quality and downloads tell a
    /// different story on each.
    var advanced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animation = IntroAnimation.animation(for: step, advanced: advanced)
        let playback = IntroArtPlayback.now(reduceMotion: reduceMotion)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        shape
            .fill(Theme.accent.opacity(0.14))
            .overlay {
                IntroAnimationView(animation: animation, playback: playback, iconName: LaunchSplash.iconImageName)
                    .id(animation)
            }
            .clipShape(shape)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .accessibilityHidden(true)
            .introArtAnchor(TestID.Intro.art(step.rawValue), value: "\(animation.rawValue) \(playback.label)")
    }

    private static var height: CGFloat {
        #if os(tvOS)
        260
        #else
        170
        #endif
    }
}

private extension View {
    /// `testAnchor`, with a value a UI test can read: which animation the
    /// slot holds and whether it is running.
    @ViewBuilder
    func introArtAnchor(_ id: String, value: String) -> some View {
        #if DEBUG
        if TestRuntime.isUITest {
            background {
                Color.clear
                    .accessibilityElement()
                    .accessibilityIdentifier(id)
                    // Both: a Mac hands a test the label of a plain element
                    // but not its value.
                    .accessibilityLabel(value)
                    .accessibilityValue(value)
                    .allowsHitTesting(false)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}
