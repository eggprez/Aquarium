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
    /// What the server lets the account transcode, from the one place that
    /// knows (`TranscodeAccess`), so these screens change if the answer does
    /// while they are up.
    private var rights: TranscodeRights { TranscodeAccess.shared.rights }
    /// The server has said what the account may transcode. Until then, and
    /// when it can't be asked, the screens don't claim that it can.
    private var knowsRights: Bool { TranscodeAccess.shared.isKnown }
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
                // A section of its own across the screen, like the bars: the
                // menus sit at the right of their rows, off the line "up"
                // takes from Continue, and the selector went straight past
                // them to Skip Setup (2026-12-13).
                .introFocusSection()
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
        // What the server lets this account convert, asked as the intro
        // opens and while it is up. Until it answers (or if it can't be
        // asked) everything is offered. Nothing the person has set is
        // changed by the answer: see `Intro`'s note on it.
        .watchesTranscodeRights()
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
            ? "A few quick choices and you're in. First, how much do you want to set yourself? You can change this any time at the bottom of \(SettingsCopy.modeHome)."
            : "Aquarium now has a basic and an advanced mode. Everything you had set is still here and is shown as you go. You can change the mode any time at the bottom of \(SettingsCopy.modeHome).")
        modeCard(advanced: false, name: "Basic",
                 text: "Aquarium makes the technical choices for you. Best for most people.",
                 id: TestID.Intro.basic)
        modeCard(advanced: true, name: "Advanced",
                 text: "For someone who understands Jellyfin and how it works, or who runs the server. Every setting is yours to change.",
                 id: TestID.Intro.advanced)
    }

    private func modeCard(advanced: Bool, name: String, text: String, id: String) -> some View {
        let on = advancedSelected == advanced
        // On a television the checkmark alone says which is chosen: the
        // selector has its own look there, and an outline for each made two.
        #if os(tvOS)
        let outlined = false
        #else
        let outlined = on
        #endif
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
            #if !os(tvOS)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            #endif
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(outlined ? Theme.accent : Theme.border, lineWidth: outlined ? 2 : 0.5)
            )
        }
        #if os(tvOS)
        .buttonStyle(IntroCardStyle())
        #else
        .rowButtonStyle()
        #endif
        .accessibilityIdentifier(id)
        .accessibilityValue(on ? "selected" : "")
    }

    // MARK: Quality

    @ViewBuilder
    private var qualityScreen: some View {
        @Bindable var prefs = prefs
        if prefs.advancedMode {
            say(rights.streamingQualityChoices
                ? "Your server can shrink a movie as it plays so it fits your connection. That is called transcoding. Auto picks the best quality the connection allows and adjusts as it goes; any other choice holds every stream there."
                : Self.noTranscoding)
            streamingRights
            #if !os(macOS)
            panel {
                row("Streaming quality") {
                    // Every choice stays listed; all but the original are
                    // greyed out while the server won't convert video.
                    Picker("Streaming quality", selection: TranscodeChoice.streamingQuality) {
                        Text("Auto").tag(PlayerModel.QualitySelection.auto)
                            .transcodeGated(!rights.streamingQualityChoices)
                        ForEach(Quality.choices, id: \.label) {
                            Text($0.label).tag(PlayerModel.QualitySelection.stream($0.maxBitrate))
                                .transcodeGated($0.maxBitrate != nil && !rights.streamingQualityChoices)
                        }
                    }
                    .introMenu()
                    .accessibilityIdentifier(TestID.Settings.videoQuality)
                }
                if !rights.streamingQualityChoices {
                    TranscodeUnavailableCaption(id: TestID.Transcode.introStreaming)
                }
                #if !os(tvOS)
                Toggle("Test connection speed before playing", isOn: $prefs.speedCheck)
                    .disabled(!rights.adaptiveQuality(wanted: prefs.adaptiveQuality))
                    .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
                speedCheckNote
                #endif
            }
            #else
            say("On a Mac the quality is picked in the player, and Auto is where it starts.")
            panel {
                Toggle("Test connection speed before playing", isOn: $prefs.speedCheck)
                    .accessibilityIdentifier(TestID.Settings.videoSpeedCheck)
                speedCheckNote
            }
            #endif
        } else {
            say(rights.streamingQualityChoices
                ? "Your server can shrink a movie as it plays so it fits your connection. That is called transcoding. Aquarium picks the best quality your connection allows and adjusts as it goes, so there is nothing to set."
                : Self.noTranscoding)
            streamingRights
            if knowsRights, rights.streamingQualityChoices {
                note("Your account can use transcoding on this server.", symbol: "checkmark.circle.fill", colour: Theme.ok,
                     font: .subheadline, id: TestID.Intro.transcodingWorks)
            }
            panel {
                row("Streaming quality") {
                    Text(rights.streamingQualityChoices ? "Auto" : "Original")
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Intro.qualityValue)
                }
                if !rights.streamingQualityChoices {
                    TranscodeUnavailableCaption(id: TestID.Transcode.introStreaming)
                }
            }
        }
    }

    @ViewBuilder
    private var streamingRights: some View {
        if let note = rights.streamingNote {
            warn(note, id: TestID.Intro.streamingNote)
            transcodeHelp
        }
    }

    /// What transcoding is, for an account that hasn't got it.
    private static let noTranscoding = "A server can shrink a movie as it plays so it fits your connection. That is called transcoding. Without it, a movie may stop to load when the connection is slow."

    private var speedCheckNote: some View {
        caution("The speed test may use more data.", id: TestID.Intro.speedCheckNote)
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
            say("Movies, episodes and music can be kept on this device to play with no connection. Original keeps the server's file as it is; the other qualities are transcoded by the server to take less room.")
            panel {
                row("Download quality") {
                    Picker("Download quality", selection: TranscodeChoice.downloadQuality) {
                        ForEach(DownloadQualities.all) {
                            Text($0.label).tag($0.label)
                                .transcodeGated(!$0.original && !rights.convertedDownloads)
                        }
                    }
                    .introMenu()
                    .accessibilityIdentifier(TestID.Settings.downloadsQuality)
                }
                if !rights.video {
                    TranscodeUnavailableCaption(id: TestID.Transcode.introDownloads)
                }
                Stepper("Downloads at once: \(prefs.downloadConcurrency)", value: $prefs.downloadConcurrency,
                        in: 1...Preferences.maxDownloadConcurrency)
                Stepper("Transcoded downloads at a time: \(prefs.transcodesAtOnce)", value: $prefs.transcodesAtOnce,
                        in: 1...max(1, prefs.downloadConcurrency))
                    .disabled(!rights.convertedDownloads)
                    .accessibilityIdentifier(TestID.Downloads.transcodesAtOnce)
                caution("Transcoding more than one at a time may greatly slow your downloads.", id: TestID.Intro.transcodesNote)
                Toggle("Only on Wi-Fi", isOn: $prefs.downloadsWiFiOnly)
            }
        } else {
            say("Movies, episodes and music can be kept on this device to play with no connection: on a plane, on the road, or when the server is off. Look for the download button on any title. What you download is in the Downloads section.")
            if rights.convertedDownloads {
                say("When you download a movie or an episode, you choose its quality, and each choice shows how much storage it takes.")
            }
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
            say("Which sound and which subtitles a movie opens with, when it has a choice. The player remembers what you pick for each show after that.")
            panel {
                row("Audio") {
                    Picker("Audio", selection: $prefs.audioLanguage) {
                        ForEach(Languages.audioChoices, id: \.code) { Text(Intro.shortName($0)).tag($0.code) }
                    }
                    .introMenu()
                    .accessibilityIdentifier(TestID.Settings.audioLanguage)
                }
                Divider()
                row("Subtitles") {
                    Picker("Subtitles", selection: $prefs.subtitleLanguage) {
                        ForEach(Languages.subtitleChoices, id: \.code) { Text(Intro.shortName($0)).tag($0.code) }
                    }
                    .introMenu()
                    .accessibilityIdentifier(TestID.Settings.subtitlesLanguage)
                }
                #if !os(tvOS)
                Divider()
                row("Download audio") {
                    Picker("Download audio", selection: $prefs.downloadAudioLanguage) {
                        Text("Same as audio").tag(Languages.sameAsPlayback)
                        ForEach(Languages.audioChoices, id: \.code) { Text(Intro.shortName($0)).tag($0.code) }
                    }
                    .introMenu()
                }
                #endif
            }
            Text("File default plays the sound the file lists first, and shows subtitles only when the file turns them on. Forced only shows just signs and foreign lines.")
                .font(.footnote)
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            say("Pick the language you watch in. Movies open with sound in it when they have it, and with subtitles in it when the sound is in another language. Downloads follow the same choice.")
            panel {
                row("Language") {
                    Picker("Language", selection: Binding(
                        get: { Intro.oneLanguage(prefs) },
                        set: { Intro.setOneLanguage($0, prefs: prefs) }
                    )) {
                        Text("No preference").tag("")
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
        say("Seerr is a separate server some Jellyfin owners run. With it connected you can ask for movies and shows the library doesn't have yet, right from Search.")
        if !prefs.advancedMode {
            Text("If you don't know what this is, that's fine. Ask whoever runs your server whether they have Seerr, and skip this for now.")
                .font(.subheadline)
                .foregroundStyle(Theme.textBody)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(TestID.Intro.seerrAskOwner)
        }
        if let connection = SeerrClient.shared.connection {
            panel {
                row("Connected to") {
                    Text(connection.host)
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Intro.seerrConnected)
                }
            }
        } else {
            let connect = Button("Connect to Seerr…") { connectingSeerr = true }
                .accessibilityIdentifier(TestID.Intro.seerrConnect)
            #if os(tvOS)
            // A button is a box already; a panel round it made two.
            connect.appButtonStyle()
            #else
            panel { connect }
            #endif
        }
        if prefs.advancedMode {
            say("You can sign in with your Jellyfin account or with a Seerr account of its own. It can be connected later in Settings, under Account.")
        }
    }

    // MARK: Audio sync

    @ViewBuilder
    private var audioSyncScreen: some View {
        say("A television or a soundbar often plays sound a moment after the picture. Aquarium on Apple TV can correct that, with a correction of its own for each frame rate, since each can lag by a different amount.")
        #if os(tvOS)
        say("When lips and voices don't line up, open Settings, then Audio sync. Your iPhone can measure the delay for you from where you sit.")
        #else
        say("If you use Aquarium on an Apple TV and lips and voices don't line up, open Settings there, then Audio sync. This device can measure it: Settings, then Audio, then Measure Apple TV sync.")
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
        note(text, symbol: "exclamationmark.triangle.fill", colour: Theme.warn, font: .subheadline, id: id)
    }

    /// The colour is on the symbol only: yellow or green words on a light
    /// page are hard to read.
    private func note(_ text: String, symbol: String, colour: Color, font: Font, id: String) -> some View {
        Label {
            Text(text).foregroundStyle(Theme.textBody)
        } icon: {
            Image(systemName: symbol).foregroundStyle(colour)
        }
        .font(font)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    /// A small warning under the control it is about.
    private func caution(_ text: String, id: String) -> some View {
        note(text, symbol: "exclamationmark.triangle.fill", colour: Theme.warn, font: .footnote, id: id)
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5))
    }

    private func row<Control: View>(_ name: String, @ViewBuilder control: () -> Control) -> some View {
        // The control on one line beside its name, or under it when the two
        // don't fit (large text): squeezed, a menu broke its choice over
        // three lines and drew past the panel.
        //
        // On a television each row is a focus section across the panel: the
        // menu sits far to the right, and with a footnote between the panel
        // and Continue, "up" from Continue went past every row to Skip Setup
        // (2026-12-13). A row the whole width is always straight above.
        let label = Text(name).foregroundStyle(Theme.text)
        return ViewThatFits(in: .horizontal) {
            HStack {
                label.fixedSize()
                Spacer(minLength: 12)
                control().fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                control()
            }
        }
        .introFocusSection()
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
    /// On a television the buttons sit in the corners and the menus at the
    /// right of their rows, off to the side of each other: a focus section
    /// each, the bars and the screen's choices, lets "down" and "up" find
    /// the next from anywhere across the screen.
    @ViewBuilder
    func introFocusSection() -> some View {
        #if os(tvOS)
        frame(maxWidth: .infinity).focusSection()
        #else
        self
        #endif
    }

    /// A choice as a menu: no pushed list, so the intro needs no navigation.
    ///
    /// On a television in the app's own pill (`TVButtonStyle`), like Back and
    /// Skip Setup beside it. The system's menu button took the app's purple
    /// tint for both its fill and its words, so the choice was purple on
    /// purple, focused or not, in light and in dark (2026-12-13).
    @ViewBuilder
    func introMenu() -> some View {
        #if os(tvOS)
        pickerStyle(.menu).labelsHidden().buttonStyle(TVButtonStyle())
        #else
        pickerStyle(.menu).labelsHidden()
        #endif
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

#if os(tvOS)
/// One of the two choices on the first screen, on a television: the selector
/// lightens the card and lifts it. No ring: the checkmark is the only other
/// mark, for the one chosen.
private struct IntroCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusReader { isFocused in
            configuration.label
                .background(isFocused ? Theme.hover : Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .scaleEffect(isFocused ? 1.02 : 1)
                .opacity(configuration.isPressed ? 0.85 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}
#endif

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

    var body: some View {
        IntroArtSlot(animation: IntroAnimation.animation(for: step, advanced: advanced),
                     anchor: TestID.Intro.art(step.rawValue), height: height)
    }

    private var height: CGFloat {
        #if os(tvOS)
        // Shorter on the first screen, so both choices are in view.
        step == .mode ? 200 : 260
        #else
        170
        #endif
    }
}

/// The slot itself, for any of the animations: the first-run intro's
/// screens and the Apple TV's audio sync cards (Views/AudioSyncIntroView.swift).
/// Its test anchor's value is "<animation> <running|still>".
struct IntroArtSlot: View {
    let animation: IntroAnimation
    let anchor: String
    var height: CGFloat = 170
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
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
            .frame(height: height)
            .accessibilityHidden(true)
            .introArtAnchor(anchor, value: "\(animation.rawValue) \(playback.label)")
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
