//  The half of a half-folded player that is not the picture.
//
//  A foldable part-open on a table is a laptop: the picture stands up on the
//  top half and the bottom half is flat, under the hands. The chrome's half
//  over the picture keeps the scrims, the title row and the centre cluster
//  (`PlayerTransport.Part.aboveFold`), and this is what the flat half holds:
//  on the left the Up Next card when it is due, what is
//  playing, what is queued, the chapters and the rest of the season,
//  scrolling — or, on a channel, the TV guide; on the right play/pause and
//  the skips (`PlayerTransport.Part.foldControls`); and along the foot, where
//  the hands are, Skip intro just above the transport's bottom band — the timeline, the times and
//  the pills (`PlayerTransport.Part.belowFold`). It keeps the chrome's
//  clock: the whole of it fades with the controls over the picture and a
//  touch anywhere on the flat half brings both back, so a film plays on
//  two dark screens rather than one. The black stays; only what is drawn
//  on it goes.
//
//  The pills are the same pills, dropping the same cards (`PlayerMenus`),
//  placed here so they can rise over the panel rather than off the foot of
//  the screen. See `PlayerScreen.framed` for how the two halves are laid
//  out around the fold (`FoldSplit`).

#if os(iOS)
import SwiftUI

struct PlayerFoldPanel: View {
    @Environment(PlayerModel.self) private var player
    @Environment(JellyfinClient.self) private var client
    @Environment(Preferences.self) private var prefs
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let chrome: PlayerChromeState
    let trickplay: TrickplayStore
    let schedule: ChannelSchedule
    let artwork: InfoArtwork

    @State private var episodes: [BaseItem] = []
    /// Bumped by Skip intro / Skip credits, for the haptic.
    @State private var skips = 0
    @State private var width: CGFloat = 0
    /// The panel stays touchable a moment after it starts to fade, as the
    /// transport does (`PlayerChrome.transportLive`).
    @State private var lingers = true

    /// The phone's glyphs and insets unless the display is wide: the inside
    /// screen is, and a developer holding the pose on a plain phone isn't.
    private var compact: Bool { sizeClass == .compact }
    private var usesSheet: Bool { sizeClass == .compact }
    private var panelWidth: CGFloat {
        guard width > 0 else { return 640 }
        return min(max(width * 0.74, 560), 900)
    }

    private var hideContext: PlayerChromeState.HideContext {
        .init(isPaused: player.isPaused, voiceOver: voiceOver,
              hideAfter: prefs.hideControlsAfter, hasError: player.errorMessage != nil)
    }

    /// The same answer as the chrome's over the picture: up while the clock
    /// says so, or while anything that needs them is — a pause, a scrub,
    /// the panel, a card off one of these pills, an error.
    private var showsControls: Bool {
        chrome.controlsVisible || player.isPaused || chrome.scrub != nil || chrome.panelOpen || chrome.menuOpen
            || player.errorMessage != nil || voiceOver
    }

    /// A touch on anything here: the controls stay up a while longer, on
    /// both halves.
    private func interact() {
        chrome.show(hideContext)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                Group {
                    if player.isLive {
                        guide
                    } else {
                        list
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                PlayerTransport(chrome: chrome, trickplay: trickplay, schedule: schedule, artwork: artwork,
                                compact: compact, usesSheet: usesSheet, panelWidth: panelWidth, part: .foldControls,
                                onInteract: interact, onDismiss: {})
                    .frame(width: Self.controlsWidth)
                    .frame(maxHeight: .infinity)
            }
            // The list meets the transport band in a fade rather than a cut:
            // at rest a heading used to sit sliced in half on the line.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 28)
                }
            }

            // Just above the scrubber at its trailing end, as over the picture.
            if skipShowing {
                PlayerSkipSegmentButton(isOutro: player.activeSegment?.isOutro == true) {
                    skips += 1
                    player.skipSegment()
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, PlayerMetrics.edge(compact: compact))
                // The timeline's band reaches above its bar.
                .padding(.bottom, PlayerMetrics.skipGap - PlayerMetrics.timelineBand / 2)
                .zIndex(1)
            }

            PlayerTransport(chrome: chrome, trickplay: trickplay, schedule: schedule, artwork: artwork,
                            compact: compact, usesSheet: usesSheet, panelWidth: panelWidth, part: .belowFold,
                            onInteract: interact, onDismiss: {})
                .padding(.bottom, 8)
        }
        .chromeFade(shown: showsControls)
        .allowsHitTesting(showsControls || lingers)
        .animation(.easeOut(duration: PlayerMetrics.chromeFade(reduceMotion: reduceMotion)), value: showsControls)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        // A tap on the flat half brings the controls back — or, while they
        // are up, keeps them. The pills and rows take their own taps first.
        .contentShape(Rectangle())
        .onTapGesture { interact() }
        .background(GeometryReader { geo in
            Color.clear.onChange(of: geo.size.width, initial: true) { _, now in width = now }
        })
        // The open card, above the pill that dropped it — placed over the
        // whole half, so it has the panel's height to rise into.
        .overlayPreferenceValue(ChromeMenuAnchors.self) { anchors in
            ChromeMenuLayer(chrome: chrome, anchors: anchors, compact: compact, onInteract: interact,
                            openPanel: { tab in
                                chrome.panelAnchor = .more
                                chrome.panel = tab
                            })
        }
        // The fade is a quarter second; a little longer covers a press that
        // began just before it and lifts just after.
        .task(id: showsControls) {
            if showsControls {
                lingers = true
            } else {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { lingers = false }
            }
        }
        .playerChromeScheme()
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .medium), trigger: skips)
        .task(id: seasonKey) { await loadSeason() }
        .testAnchor(TestID.Player.foldPanel)
    }

    /// The trailing column the cluster stands in: room for play/pause
    /// over the two skips, and no more, so the list keeps the width.
    private static let controlsWidth: CGFloat = 190

    /// What is playing, then what comes after it.
    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                prompts
                header
                if player.upNextCount > 0 {
                    upNext
                        .testAnchor(TestID.Player.foldUpNext)
                }
                if !player.chapters.isEmpty {
                    chapters
                }
                if !episodes.isEmpty {
                    season
                        .testAnchor(TestID.Player.foldSeason)
                }
            }
            .padding(.leading, Metrics.gutter)
            .padding(.trailing, 4)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - The guide

    /// A channel: what is on, then the guide, so the next channel is a tap
    /// away while this one plays above the fold. The guide's own taps tune.
    private var guide: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .padding(.leading, Metrics.gutter)
                .padding(.top, 14)
            let store = LiveTVStore.shared
            if store.channels.isEmpty {
                Spacer(minLength: 0)
                if store.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                        .accessibilityIdentifier(TestID.Player.foldGuideLoading)
                }
                Spacer(minLength: 0)
            } else {
                TVGuideView(channels: store.channels, programsProvider: store.programsProvider)
                    .environment(\.colorScheme, .dark)
            }
        }
        .task { await LiveTVStore.shared.ensureLoaded() }
        .testAnchor(TestID.Player.foldGuide)
    }

    // MARK: - Prompts

    /// Skip Intro or Skip Credits is up, above the scrubber.
    private var skipShowing: Bool {
        player.activeSegment != nil && !player.shouldShowUpNext && player.errorMessage == nil
            && !chrome.menuOpen && chrome.scrub == nil
    }

    /// Up Next, moved down here from over the picture.
    @ViewBuilder
    private var prompts: some View {
        if player.shouldShowUpNext, let next = player.upNextTitle, player.errorMessage == nil {
            PlayerUpNextCard(title: next, next: player.upNextItem, compact: compact)
        }
    }

    // MARK: - What is playing

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            if let url = InfoArtwork.url(for: player) {
                poster(url)
                    .frame(width: player.isLive ? 84 : 52, height: player.isLive ? 54 : 78)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(mainTitle)
                    .font(player.playingEpisode != nil ? Font.title3.titleRole(.episode) : .title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let episode = player.playingEpisode {
                    EpisodeLine.text(for: episode, episode: false, font: .subheadline, tone: .picture)
                        .lineLimit(1)
                } else if let kicker, !kicker.isEmpty {
                    Text(kicker)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                        .lineLimit(1)
                }
                if let chapter = player.chapterName(at: player.position) {
                    Text(chapter)
                        .font(.caption)
                        .foregroundStyle(Theme.link)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(TestID.Player.foldTitle)
    }

    @ViewBuilder
    private func poster(_ url: URL) -> some View {
        if artwork.url == url, let image = artwork.image {
            Color.clear.overlay {
                Image(uiImage: image).resizable().aspectRatio(contentMode: player.isLive ? .fit : .fill)
            }
            .clipped()
        } else {
            RemoteImage(url: url)
        }
    }

    private var mainTitle: String {
        if player.isLive { return schedule.now?.title ?? player.title }
        return player.item?.title ?? player.title
    }

    /// The line under the title: the channel, or a film's year. An episode's
    /// is `EpisodeLine`'s — see `header`.
    private var kicker: String? {
        if player.isLive {
            if let channel = player.currentChannel {
                return [channel.ChannelNumber, channel.title].compactMap { $0 }.joined(separator: " · ")
            }
            return player.subtitle
        }
        return player.item?.releaseYear.map(String.init)
    }

    // MARK: - Chapters

    /// A row of pills, the one playing lit; a tap jumps to it.
    private var chapters: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeading(text: "Chapters")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(player.chapters) { chapter in
                        let current = chapter.id == currentChapter?.id
                        Button {
                            player.seek(to: chapter.start)
                        } label: {
                            PlayerPill(isOn: current) {
                                Text(chapter.title)
                                Text(PlayerTime.format(chapter.start))
                                    .font(.caption.monospacedDigit())
                                    .opacity(0.7)
                            }
                        }
                        .buttonStyle(PlayerPillStyle())
                        .accessibilityLabel("\(chapter.title), \(PlayerTime.spoken(chapter.start))")
                        .accessibilityAddTraits(current ? [.isSelected] : [])
                        .accessibilityIdentifier(TestID.Player.foldChapter(chapter.id))
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
        }
    }

    /// The last chapter that has started.
    private var currentChapter: Chapter? {
        player.chapters.last { $0.start <= player.position }
    }

    // MARK: - Up Next

    /// What is queued by hand, else the next few episodes the series has
    /// left, as the Up Next card lists them. A row plays its title now.
    private var upNext: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeading(text: "Up Next")
            if !player.queue.isEmpty {
                ForEach(player.queue, id: \.Id) { entry in
                    PanelRow(title: PlayerModel.displayTitle(entry), styledTitle: EpisodeLine.row(entry)) {
                        Task { await player.playQueued(entry.Id) }
                    } leading: {
                        still(entry)
                    }
                    .accessibilityIdentifier(TestID.Player.upNextItem(entry.Id))
                }
            } else {
                ForEach(player.upNextList, id: \.Id) { entry in
                    PanelRow(title: PlayerModel.upNextRowTitle(entry),
                             detail: entry.title == PlayerModel.upNextRowTitle(entry) ? nil : entry.SeriesName,
                             styledTitle: EpisodeLine.row(entry, show: false)) {
                        Task { await player.playUpcoming(entry) }
                    } leading: {
                        still(entry)
                    }
                    .accessibilityIdentifier(TestID.Player.upNextItem(entry.Id))
                }
                ForEach(player.upNextLocal, id: \.itemId) { record in
                    PanelRow(title: record.title, detail: "On this device") {
                        player.playLocal(record, keepShuffle: true)
                    }
                    .accessibilityIdentifier(TestID.Player.upNextItem(record.itemId))
                }
            }
        }
    }

    /// The episode's still, where the server has one.
    @ViewBuilder
    private func still(_ item: BaseItem) -> some View {
        if let url = Artwork.still(for: item, width: 240) {
            RemoteImage(url: url)
                .frame(width: 72, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    // MARK: - The season

    /// The season the episode belongs to, or nothing: a film has no list.
    private var seasonKey: String? {
        guard let item = player.infoItem, item.isEpisode, let series = item.SeriesId else { return nil }
        return series + "/" + (item.SeasonId ?? "")
    }

    private func loadSeason() async {
        guard let item = player.infoItem, item.isEpisode, let series = item.SeriesId else {
            episodes = []
            return
        }
        let list = (try? await client.episodes(seriesId: series, seasonId: item.SeasonId)) ?? []
        guard !Task.isCancelled else { return }
        episodes = list
    }

    private var season: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelHeading(text: player.infoItem?.SeasonName ?? "Episodes")
            ForEach(episodes) { episode in
                // Both actions play: there is no page to open from inside the
                // player, and the row is the way to the next episode.
                EpisodeRow(episode: episode, isHighlighted: episode.Id == player.infoItem?.Id) {
                    Task { await player.play(item: episode) }
                } onOpen: {
                    Task { await player.play(item: episode) }
                }
            }
        }
    }
}
#endif
