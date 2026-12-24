//  The panel. On the Apple TV: a row of tabs, and under it the choices for
//  the tab that is open — Info · Channels · Up Next · Audio · Subtitles ·
//  Quality · Speed · Sync — as the card that comes down from the top of the
//  picture on a swipe down: wide and shallow, its tabs focusable, its rows
//  cards in a row that scrolls sideways, so as much of the picture as
//  possible stays in view — most of all on Sync, where the picture is
//  what's being judged.
//
//  On an iPhone, an iPad or a Mac there is no row of tabs: the panel is one
//  page, opened by the button that owns it — Info, Channels and a channel's
//  Up Next each from their pill — as a sheet with medium and large detents on a phone
//  and a popover off that button on an iPad or a Mac. Info carries the
//  episode and every fact about the file and the stream. The tracks, speed
//  and quality are cards there (`PlayerMenus`), and the sync page is the
//  television's alone.
//
//  A row the engine cannot honour says why rather than vanishing: the quality
//  rungs under a download, and the audio offset on a transcode — the last
//  with a button that hands the title to the mpv engine at the same position. The one thing a stream has nothing
//  of (a film has no channels) is left out of the tabs.
//
//  Focus, on a television: focusing a tab opens it, the way the system's own
//  tab bars work; moving down reaches its choices. Up, a swipe up or Menu
//  from a choice goes back to the tab it belongs to — never to whichever tab
//  happens to be above it — and from the tabs, Menu or a swipe up puts the
//  panel away (see `PlayerRemoteDriver` for the swipe). Every card is lifted
//  and painted from the app's palette (`PlayerFocusStyle`).

import SwiftUI

struct PlayerPanel: View {
    @Environment(PlayerModel.self) private var player
    @Binding var tab: PlayerTab
    let schedule: ChannelSchedule
    let artwork: InfoArtwork
    /// Puts the panel away, where the panel is the thing that decides: Menu
    /// from the row of tabs on a television.
    var close: (() -> Void)? = nil
    /// Told whether focus is on the row of tabs, for the swipe up that
    /// closes the panel from there on a television.
    var tabsFocused: ((Bool) -> Void)? = nil
    #if os(iOS)
    /// Compact on a phone held sideways, where the sheet is the full height
    /// of the screen and the system draws no grabber.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dismiss) private var dismiss
    #endif

    var body: some View {
        Group {
            #if os(tvOS)
            television
            #else
            stacked
            #endif
        }
        .foregroundStyle(Theme.text)
        // A tab the stream has nothing to show in — Channels after a channel
        // became a film — falls back to Info.
        .onChange(of: player.panelTabs, initial: true) { _, tabs in
            if !tabs.contains(tab) { tab = .info }
        }
        .testAnchor(TestID.Player.panel)
    }

    // MARK: - A phone, an iPad, a Mac

    /// One page, no tabs. The page says what it is at the top, except Info,
    /// whose first line is the title itself.
    private var stacked: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if tab != .info {
                        Text(tab.title)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier(TestID.Player.panelTitle)
                    }
                    content
                }
                .padding(.horizontal, 16)
                // Under the close button, which sits over the page's
                // top-trailing corner — above the page rather than beside
                // it, so the page keeps the width its two columns need.
                .padding(.top, sheetFillsScreen ? 56 : 14)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            #if os(iOS)
            // Sideways the sheet fills the screen with no grabber, so the
            // only way out was a swipe nobody could see to try.
            .overlay(alignment: .topTrailing) {
                if sheetFillsScreen {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 16)
                    .padding(.trailing, 16)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier(TestID.Player.panelClose)
                }
            }
            #endif
            // The line-up opens on the channel being watched, as the
            // television's opens with the selector on it: the channels either
            // side are the ones wanted, and in a playlist of a few hundred
            // the top of the list is nowhere near them.
            .onAppear {
                guard tab == .channels, let current = player.currentChannel?.Id else { return }
                proxy.scrollTo(current, anchor: .center)
            }
        }
    }

    /// The phone's sheet, sideways: the whole height of the screen.
    private var sheetFillsScreen: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    // MARK: - A television

    #if os(tvOS)
    private var television: some View {
        TelevisionPanelBody(tab: $tab, close: close, tabsFocused: tabsFocused) {
            content
        }
        .padding(.horizontal, 28)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .playerGlass(cornerRadius: PlayerMetrics.panelCorner)
        // A row longer than the panel scrolls inside it rather than running
        // off its edge.
        .clipShape(RoundedRectangle(cornerRadius: PlayerMetrics.panelCorner, style: .continuous))
        .padding(.horizontal, PlayerMetrics.panelGutter)
        .padding(.top, PlayerMetrics.panelTop)
    }
    #endif

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .info: InfoTab(schedule: schedule, artwork: artwork)
        case .channels: ChannelsTab()
        case .upNext: UpNextTab(schedule: schedule)
        #if os(tvOS)
        case .audio: AudioTab()
        case .subtitles: SubtitlesTab()
        case .quality: QualityTab()
        case .speed: SpeedTab()
        case .sync: SyncTab()
        case .together: PanelRows { WatchTogetherRows(onInteract: {}, close: { close?() }) }
        #else
        // Cards off the pills and the "…" button, or not offered: never a
        // page here. `panelTabs` doesn't list them.
        case .audio, .subtitles, .quality, .speed, .sync, .together: EmptyView()
        #endif
        }
    }
}

#if os(tvOS)
/// A tab along the top of the television's panel: text, with the accent
/// capsule behind the focused one and an accent underline under the open one.
private struct PanelTabLabel: View {
    @Environment(\.isFocused) private var isFocused
    let title: String
    let isCurrent: Bool

    var body: some View {
        let tv = PlayerMetrics.television
        let lit = tv ? isFocused : isCurrent
        Text(title)
            .font(tv ? .headline : .subheadline.weight(.semibold))
            .foregroundStyle(lit ? .white : isCurrent ? Theme.text : Theme.textDim)
            .padding(.horizontal, tv ? 22 : 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(lit ? Theme.accent : .clear))
            .overlay(alignment: .bottom) {
                if tv, isCurrent, !isFocused {
                    Capsule().fill(Theme.accent).frame(height: 4).padding(.horizontal, 22).offset(y: 4)
                }
            }
            .contentShape(Capsule())
    }
}

/// The television's panel: its row of tabs, driven by the focus engine, and
/// under it the open tab's cards. Menu from a card goes back up to its tab,
/// and from the tabs puts the panel away.
private struct TelevisionPanelBody<Content: View>: View {
    @Environment(PlayerModel.self) private var player
    @Binding var tab: PlayerTab
    let close: (() -> Void)?
    let tabsFocused: ((Bool) -> Void)?
    @ViewBuilder let content: () -> Content

    @FocusState private var focusedTab: PlayerTab?
    /// Whether focus has reached the row of tabs since the panel opened —
    /// see the retry in `body`.
    @State private var tabWasFocused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            tabs
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                // While focus is on the row of tabs, a tab's choices can say
                // which of them Down should land on — see `panelEntryOnly`.
                .environment(\.panelTabsHaveFocus, focusedTab != nil)
        }
        .onChange(of: focusedTab) { was, focused in
            // Belt to the braces in `tabs`: should focus reach another tab
            // from a choice anyway, back to the one it belongs to.
            if was == nil, let focused, focused != tab {
                focusedTab = tab
                return
            }
            if let focused {
                tab = focused
                tabWasFocused = true
            }
            tabsFocused?(focused != nil)
        }
        // The tab opened from outside the row — a stream that lost its
        // Channels, the debug hook — while focus is on another tab: focus
        // follows, so the lit tab and the open one are the same thing.
        .onChange(of: tab) { _, now in
            if let focused = focusedTab, focused != now { focusedTab = now }
        }
        .defaultFocus($focusedTab, tab)
        // Claimed on appearing, and again a moment later if nothing has it:
        // the first claim can land while `RemoteInput` still holds focus and
        // be refused, which leaves focus nowhere — and Menu, with nothing
        // focused to take it, closing the player instead of the panel. Only
        // until a tab has had it once: after that, nothing focused on the
        // row means a press down into the choices, which a retry would undo.
        .onAppear { focusedTab = tab }
        .task {
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(100))
                if focusedTab != nil || tabWasFocused { return }
                focusedTab = tab
            }
        }
        .onDisappear { tabsFocused?(false) }
        // Menu: from a choice, back up to its tab; from the tabs, away.
        .onExitCommand {
            if focusedTab == nil {
                focusedTab = tab
            } else {
                close?()
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 8) {
            ForEach(player.panelTabs) { item in
                Button { tab = item } label: {
                    PanelTabLabel(title: item.title, isCurrent: item == tab)
                }
                .buttonStyle(PlayerFocusStyle())
                .focused($focusedTab, equals: item)
                // From the choices, Up can only reach the open tab: the
                // others can't take focus until it is on the row. Left to
                // the focus engine, Up takes the nearest tab above, which
                // lights up for a moment even when put right.
                .disabled(focusedTab == nil && item != tab)
                .accessibilityAddTraits(item == tab ? [.isSelected] : [])
                .accessibilityIdentifier(TestID.Player.panelTab(item.rawValue))
            }
        }
        // The full width of the panel, so that Up finds the tabs from a
        // choice at the far right too, where no tab is directly above.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }
}
#endif

// MARK: - Rows

/// Whether focus is on the television panel's row of tabs. Read by a tab
/// whose choices are laid out in columns, where the focus engine would take
/// Down to whichever control is nearest the tab rather than the first: while
/// this is true every control but the first is kept from taking focus, so
/// Down can only land there. Off a television it is never true.
private extension EnvironmentValues {
    @Entry var panelTabsHaveFocus: Bool = false
}

private extension View {
    /// Kept from taking focus while the tabs have it, unless this is the
    /// control Down should land on.
    func panelEntryOnly(_ isEntry: Bool) -> some View {
        modifier(PanelEntryOnly(isEntry: isEntry))
    }
}

private struct PanelEntryOnly: ViewModifier {
    @Environment(\.panelTabsHaveFocus) private var tabsHaveFocus
    let isEntry: Bool

    func body(content: Content) -> some View {
        content.disabled(tabsHaveFocus && !isEntry)
    }
}

/// The width a card in a row takes on a television; nil shares the row with
/// the other cards in it.
private extension EnvironmentValues {
    @Entry var panelCardWidth: CGFloat? = 460
}

/// The rows of a tab: a column on a phone, an iPad or a Mac; on a television
/// a row of cards that scrolls sideways, or (`fills`) one that shares the
/// panel's width between them — every quality rung at once, every speed.
struct PanelRows<Content: View>: View {
    var fills = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        if PlayerMetrics.television {
            if fills {
                HStack(spacing: 20) { content() }
                    .padding(.vertical, 10)
                    .environment(\.panelCardWidth, nil)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 22) { content() }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 6)
                }
                .scrollClipDisabled()
                // As tall as its cards: a sideways scroll view otherwise
                // takes all the height it is offered, and the panel with it.
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) { content() }
        }
    }
}

/// What a row's badge says.
enum PanelRowBadge {
    /// Not chosen, but what Auto is playing.
    static let auto = "Auto"
}

/// One choice in a tab: a title, an optional line under it, a tick when it is
/// the current one. A row that cannot be chosen keeps its place and says why.
/// On a television it is a card: the accent behind it while it has focus, a
/// tick in the accent when it is the current choice, lifted by
/// `PlayerFocusStyle`.
struct PanelRow<Leading: View>: View {
    let title: String
    var detail: String? = nil
    var isSelected = false
    /// A word in a small capsule where the tick would be — see `PanelRowBadge`.
    var badge: String? = nil
    /// Not a choice but a setting, on or off: a switch where the tick would
    /// be, and the whole row turns it. Not on a television.
    var isOn: Bool? = nil
    var disabledReason: String? = nil
    /// Greyed out and unable to be picked, with nothing written on the row:
    /// one of several the server won't convert for this account, under a
    /// "Transcode Not Available" said once. VoiceOver hears it on each.
    var unavailable = false
    /// A television card's width; nil shares the row. Ignored elsewhere.
    var width: CGFloat? = nil
    /// A television card's height; nil is as tall as the text needs.
    var height: CGFloat? = nil
    /// The title in the middle of the card, for short labels — `+5`,
    /// `Reset`, `1.5×` — that look adrift at its leading edge.
    var centered = false
    /// The title set in more than one style — an episode's show, label and
    /// name, from `EpisodeLine.row` — given the font the row draws titles in
    /// and whether it has the focus. `title` is still what the row is called.
    var styledTitle: ((Font, TitleTone) -> Text)? = nil
    let action: () -> Void
    /// A channel's logo: above the title on a television, beside it
    /// elsewhere.
    @ViewBuilder var leading: () -> Leading

    @Environment(\.panelCardWidth) private var rowWidth

    var body: some View {
        Button(action: action) {
            if PlayerMetrics.television {
                PanelCardLabel(title: title, detail: detail, isSelected: isSelected, badge: badge, disabledReason: disabledReason,
                               width: width ?? rowWidth, height: height, centered: centered,
                               styledTitle: styledTitle, leading: leading)
            } else {
                PanelRowLabel(title: title, detail: detail, isSelected: isSelected, badge: badge, isOn: isOn, disabledReason: disabledReason,
                              styledTitle: styledTitle, leading: leading)
            }
        }
        .buttonStyle(PlayerFocusStyle())
        .disabled(disabledReason != nil || unavailable)
        .opacity(unavailable ? 0.45 : disabledReason != nil ? 0.75 : 1)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityAddTraits(isOn != nil ? [.isToggle] : [])
        .accessibilityValue(isOn.map { $0 ? "On" : "Off" } ?? badge ?? "")
        .accessibilityHint(disabledReason ?? (unavailable ? TranscodeRights.unavailable : ""))
    }
}

extension PanelRow where Leading == EmptyView {
    init(title: String, detail: String? = nil, isSelected: Bool = false, badge: String? = nil, isOn: Bool? = nil,
         disabledReason: String? = nil, unavailable: Bool = false, width: CGFloat? = nil, height: CGFloat? = nil, centered: Bool = false, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, isSelected: isSelected, badge: badge, isOn: isOn, disabledReason: disabledReason,
                  unavailable: unavailable, width: width, height: height, centered: centered, action: action) { EmptyView() }
    }
}

private struct PanelRowLabel<Leading: View>: View {
    @Environment(\.isFocused) private var isFocused
    let title: String
    let detail: String?
    let isSelected: Bool
    let badge: String?
    let isOn: Bool?
    let disabledReason: String?
    var styledTitle: ((Font, TitleTone) -> Text)? = nil
    @ViewBuilder var leading: () -> Leading

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading()
            VStack(alignment: .leading, spacing: 3) {
                (styledTitle?(.body, isFocused ? .focused : .page)
                    ?? Text(title).font(.body).foregroundStyle(isFocused ? .white : Theme.text))
                    .multilineTextAlignment(.leading)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(isFocused ? .white.opacity(0.85) : Theme.textDim)
                        .multilineTextAlignment(.leading)
                }
                if let disabledReason {
                    Text(disabledReason)
                        .font(.caption)
                        .foregroundStyle(Theme.warn)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            if let badge { PanelBadge(text: badge, isFocused: isFocused) }
            #if !os(tvOS)
            if let isOn {
                // Drawn, not pressed: the row around it is the button.
                Toggle("", isOn: .constant(isOn))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    // No taller than the words beside it, and one gap from
                    // them, not the spacer's two: "Stop after this episode"
                    // fits a phone's card on one line by four points.
                    .padding(.vertical, -5)
                    .padding(.leading, -12)
                    .animation(.snappy, value: isOn)
            }
            #endif
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isFocused ? .white : Theme.link)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.playerFill(focused: isFocused, rest: isSelected ? Theme.accentSoft : Color.white.opacity(0.06)))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The capsule a row wears for `PanelRow.badge`. Spoken as the row's value.
private struct PanelBadge: View {
    let text: String
    let isFocused: Bool

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, PlayerMetrics.television ? 10 : 7)
            .padding(.vertical, PlayerMetrics.television ? 4 : 3)
            // Solid: over the glass, with a bright picture behind, the soft
            // accent was all but invisible.
            .background(Capsule().fill(isFocused ? Color.white.opacity(0.22) : Theme.accent))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The television's card. Lifted from the Apple TV player's `ChoiceCard`.
private struct PanelCardLabel<Leading: View>: View {
    @Environment(\.isFocused) private var isFocused
    let title: String
    let detail: String?
    let isSelected: Bool
    let badge: String?
    let disabledReason: String?
    let width: CGFloat?
    let height: CGFloat?
    let centered: Bool
    var styledTitle: ((Font, TitleTone) -> Text)? = nil
    @ViewBuilder var leading: () -> Leading

    /// Where the tick goes: in the corner when the card is too narrow to
    /// spare the title the room, or when the title is centred and a tick
    /// beside it would push it off the middle.
    private var tickInCorner: Bool { width == nil || centered }

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 10) {
            leading()
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if centered { Spacer(minLength: 0) }
                // Only a card sharing its row's width shrinks its title to
                // fit. One of its own width — a long track name, with the
                // tick beside it — takes a third line instead: shrunk, the
                // chosen track read smaller than the ones beside it and was
                // cut off all the same.
                (styledTitle?(.headline, isFocused ? .focused : .page) ?? Text(title).font(.headline))
                    .lineLimit(width == nil ? 2 : 3)
                    .minimumScaleFactor(width == nil ? 0.75 : 1)
                    .multilineTextAlignment(centered ? .center : .leading)
                Spacer(minLength: 0)
                if isSelected, !tickInCorner { checkmark }
            }
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(isFocused ? .white.opacity(0.85) : Theme.textDim)
                    .lineLimit(2)
            }
            if let disabledReason, !disabledReason.isEmpty {
                Text(disabledReason)
                    .font(.caption)
                    .foregroundStyle(Theme.warn)
                    .lineLimit(2)
            }
        }
        .foregroundStyle(isFocused ? .white : Theme.text)
        .padding(.horizontal, centered ? 12 : 24)
        .padding(.vertical, 10)
        .frame(width: width, alignment: centered ? .center : .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: centered ? .center : .leading)
        .frame(minHeight: height ?? 72)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.playerFill(focused: isFocused, rest: Color.white.opacity(0.08)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(isSelected && !isFocused ? Theme.accent.opacity(0.7) : .clear, lineWidth: 2)
        )
        // A card sharing a row is too narrow to give the title's width to
        // the tick, so there it sits in the corner instead.
        .overlay(alignment: .topTrailing) {
            if isSelected, tickInCorner { checkmark.padding(12) }
            if let badge { PanelBadge(text: badge, isFocused: isFocused).padding(10) }
        }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.headline.weight(.bold))
            .foregroundStyle(isFocused ? .white : Theme.link)
    }
}

/// A short button in a row of them: a sync step. A small card on a
/// television, a square elsewhere.
struct PanelStepButton: View {
    let title: String
    var width: CGFloat? = nil
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        if PlayerMetrics.television {
            PanelRow(title: title, width: width ?? 130, height: 64, centered: true, action: action)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.4 : 1)
        } else {
            Button(action: action) {
                PanelStepLabel(title: title)
            }
            .buttonStyle(PlayerFocusStyle())
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.4 : 1)
        }
    }
}

private struct PanelStepLabel: View {
    @Environment(\.isFocused) private var isFocused
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(isFocused ? .white : Theme.text)
            .frame(minWidth: 44)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.playerFill(focused: isFocused, rest: Color.white.opacity(0.06))))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A heading between groups of rows; the menu cards use it too.
struct PanelHeading: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.bold))
            .foregroundStyle(Theme.link)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A sentence that stands in for rows the stream has none of, or explains
/// why a whole tab is quiet; the menu cards use it too.
/// "Transcode Not Available", once, beside the rows it greys out.
struct TranscodeUnavailableNote: View {
    let id: String

    var body: some View {
        PanelNote(text: TranscodeRights.unavailable)
            .accessibilityIdentifier(id)
    }
}

struct PanelNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(Theme.textDim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
    }
}

// MARK: - Info

struct InfoTab: View {
    @Environment(PlayerModel.self) private var player
    let schedule: ChannelSchedule
    let artwork: InfoArtwork

    var body: some View {
        if PlayerMetrics.television { wide } else { tall }
    }

    /// The words under the title, and the quieter ones beside them: the
    /// stream's line, a fact's label. White, barely stepped. The panel is
    /// dark glass over a moving picture on every platform, and the theme's
    /// body and dim greys, made for a flat page, read as grey smudges on it.
    private static let ink = Color.white.opacity(0.96)
    private static let quiet = Color.white.opacity(0.82)

    /// Across the top of the picture: the poster, the words, what can be
    /// changed, and the stream in a line.
    private var wide: some View {
        let rows = PlayerStreamRows(player: player)
        let _ = player.position
        return HStack(alignment: .center, spacing: 32) {
            if let url = InfoArtwork.url(for: player) {
                poster(url)
                    .frame(width: player.isLive ? 150 : 104, height: player.isLive ? 96 : 156)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .testAnchor(TestID.Player.infoPoster)
            }
            VStack(alignment: .leading, spacing: 4) {
                if player.isLive { live } else { onDemand }
                Text(Self.summary(rows))
                    .font(.caption)
                    .foregroundStyle(Self.quiet)
                    .lineLimit(2)
                    .accessibilityIdentifier(TestID.Player.infoSummary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(.vertical, 4)
    }

    /// What the stream is, in a line: delivery, size, rate, engine, display.
    private static func summary(_ rows: PlayerStreamRows) -> String {
        var parts: [String] = []
        for row in rows.stream where ["Delivery", "Arriving at", "Variant"].contains(row.label) {
            parts.append(row.value)
        }
        for row in rows.now where ["Engine", "Display"].contains(row.label) {
            parts.append(row.label == "Display" ? "Display \(row.value)" : row.value)
        }
        return parts.joined(separator: " · ")
    }

    /// What the Info tab can change, on a television: whether the next
    /// episode starts by itself. No sleep timer there: the television's own
    /// does that.
    @ViewBuilder
    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !player.isLive, player.item?.isEpisode == true, player.hasUpNext {
                let on = !player.autoplayCancelled
                PanelRow(title: on ? "Autoplay: On" : "Autoplay: Off", isSelected: on, width: 340) {
                    on ? player.cancelAutoplay() : player.resumeAutoplay()
                }
                .accessibilityIdentifier(TestID.Player.stopAfterThis)
            }
        }
    }

    /// The episode (or the programme) with its poster, and everything about
    /// the file and the stream: what is coming down, what the server holds,
    /// where playback is. Two columns where the page is wide enough — the
    /// words on the left, the facts on the right — one where it isn't. The
    /// sleep timer and what happens after this episode are in the "…" card.
    private var tall: some View {
        // Read here so the stream figures, which nothing writes, redraw on the
        // player's clock.
        let _ = player.position
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                header
                    .frame(maxWidth: .infinity, alignment: .leading)
                factsColumn
                    .frame(width: 320)
            }
            .frame(minWidth: 560)
            VStack(alignment: .leading, spacing: 10) {
                header
                factsColumn
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            if let url = InfoArtwork.url(for: player) {
                poster(url)
                    .frame(width: player.isLive ? 110 : 84, height: player.isLive ? 70 : 126)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .testAnchor(TestID.Player.infoPoster)
            }
            VStack(alignment: .leading, spacing: 4) {
                if player.isLive { live } else { onDemand }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var factsColumn: some View {
        let rows = PlayerStreamRows(player: player)
        return VStack(alignment: .leading, spacing: 10) {
            let stream = rows.stream
            if !stream.isEmpty {
                PanelHeading(text: "Coming down")
                facts(stream)
            }
            let file = rows.file
            if !file.isEmpty {
                PanelHeading(text: "On the server")
                facts(file)
            }
            let now = rows.now
            if !now.isEmpty {
                PanelHeading(text: "Playing")
                facts(now)
            }
        }
    }

    private func facts(_ rows: [PlayerStreamRows.Row]) -> some View {
        VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.label)
                        .foregroundStyle(Self.quiet)
                    Spacer(minLength: 12)
                    Text(row.value)
                        .foregroundStyle(Self.ink)
                        .multilineTextAlignment(.trailing)
                }
                .font(.footnote)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(TestID.Player.infoFact(TestID.key(row.label)))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    /// The one fetched beforehand when there is one — see `InfoArtwork` — and
    /// fetched now only if the panel beat it.
    @ViewBuilder
    private func poster(_ url: URL) -> some View {
        let mode: ContentMode = player.isLive ? .fit : .fill
        if artwork.url == url, let image = artwork.image {
            Color.clear.overlay {
                #if canImport(UIKit)
                Image(uiImage: image).resizable().aspectRatio(contentMode: mode)
                #else
                Image(nsImage: image).resizable().aspectRatio(contentMode: mode)
                #endif
            }
            .clipped()
        } else {
            RemoteImage(url: url, contentMode: mode)
        }
    }

    @ViewBuilder
    private var onDemand: some View {
        let item = player.infoItem
        let tv = PlayerMetrics.television
        let heading: Font = tv ? .title3 : .headline
        let line: Font = tv ? .callout : .subheadline
        // An episode: its name regular, then its show and which one it is,
        // each set as it is on a card, ahead of the facts.
        Text(item?.title ?? player.title)
            .font(item?.isEpisode == true ? heading.titleRole(.episode) : tv ? heading.weight(.bold) : heading)
            .accessibilityIdentifier(TestID.Player.infoTitle)
        if let facts = Self.facts(item), !facts.isEmpty {
            let rest = Text(facts).font(line).foregroundStyle(Self.ink)
            Group {
                if let item, item.isEpisode, item.episodeLabel != nil {
                    let names = EpisodeLine.text(for: item, episode: false, font: line, tone: .focused)
                    let gap = Text("  ·  ").font(line).foregroundStyle(Self.quiet)
                    Text("\(names)\(gap)\(rest)")
                        .accessibilityIdentifier(TestID.Player.infoDetails)
                } else {
                    rest
                        .accessibilityIdentifier(TestID.Player.infoDetails)
                }
            }
            .lineLimit(tv ? 1 : nil)
        }
        if let overview = item?.Overview, !overview.isEmpty {
            // Whole, where the page scrolls.
            Text(overview)
                .font(tv ? .callout : .subheadline)
                .foregroundStyle(Self.ink)
                .lineLimit(tv ? 2 : nil)
                .accessibilityIdentifier(TestID.Player.infoOverview)
        }
    }

    @ViewBuilder
    private var live: some View {
        let tv = PlayerMetrics.television
        if let now = schedule.now {
            Text(now.title)
                .font(tv ? .title3.weight(.bold) : .headline)
                .accessibilityIdentifier(TestID.Player.infoTitle)
            // The episode under the show, for a programme that is one of a
            // series: "Night Dispatch" alone says which show, not which night.
            // Set as an episode's name is anywhere else, or as a label
            // where the listing has only its number.
            if let episode = now.programmeEpisodeLine {
                Text(episode)
                    .titleRole(now.programmeEpisodeRole, font: tv ? .callout : .subheadline, tone: .focused)
                    .lineLimit(tv ? 1 : 2)
            }
            if let start = now.programStart, let end = now.programEnd {
                Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                    .font(tv ? .callout : .subheadline)
                    .foregroundStyle(Self.ink)
                    .accessibilityIdentifier(TestID.Player.infoDetails)
            }
            if let overview = now.Overview, !overview.isEmpty {
                Text(overview)
                    .font(tv ? .callout : .subheadline)
                    .foregroundStyle(Self.ink)
                    .lineLimit(tv ? 2 : 3)
                    .accessibilityIdentifier(TestID.Player.infoOverview)
            }
        } else {
            Text(player.title)
                .font(tv ? .title3.weight(.bold) : .headline)
                .accessibilityIdentifier(TestID.Player.infoTitle)
        }
        // What comes after is the Up Next tab's.
    }

    /// The year, the length, the rating, the score, the genres. Not an
    /// episode's show or which one it is: those go in front, set by
    /// `EpisodeLine` — see `onDemand`. The year is here for every kind of
    /// item, an episode's included: when it first aired.
    static func facts(_ item: BaseItem?) -> String? {
        guard let item else { return nil }
        var parts: [String] = []
        if let year = item.releaseYear {
            parts.append(String(year))
        }
        if let ticks = item.RunTimeTicks, ticks > 0 {
            // The app's one rule: a 20 s clip is "20s", not "0m".
            parts.append(Format.ticks(ticks))
        }
        if let rating = item.OfficialRating { parts.append(rating) }
        if let score = item.CommunityRating { parts.append("★ " + score.formatted(.number.precision(.fractionLength(1)))) }
        if let genres = item.Genres, !genres.isEmpty { parts.append(genres.prefix(3).joined(separator: ", ")) }
        return parts.joined(separator: "  ·  ")
    }
}

// MARK: - Up Next

/// A channel's row of the guide: what is on, then what follows, each with
/// its times, its show, which episode it is and what that episode is called.
/// A row of cards that scrolls sideways on a television, a list elsewhere.
private struct UpNextTab: View {
    let schedule: ChannelSchedule

    var body: some View {
        // The clock moves what is "on now" along; nothing else would redraw.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let programmes = schedule.lineup
            let now = schedule.now?.Id
            if programmes.isEmpty {
                PanelNote(text: "No programme information for this channel.")
                    .accessibilityIdentifier(TestID.Player.programmesEmpty)
            } else {
                PanelRows {
                    ForEach(programmes, id: \.Id) { programme in
                        ProgrammeRow(programme: programme, isNow: programme.Id == now)
                    }
                }
            }
        }
    }
}

/// One programme. Focusable on a television, so the row scrolls under the
/// selector as the guide's does; choosing one does nothing, the channel
/// being on already.
private struct ProgrammeRow: View {
    let programme: BaseItem
    let isNow: Bool

    var body: some View {
        Group {
            #if os(tvOS)
            Button {} label: { ProgrammeLabel(programme: programme, isNow: isNow) }
                .buttonStyle(PlayerFocusStyle())
            #else
            ProgrammeLabel(programme: programme, isNow: isNow)
                .accessibilityElement(children: .combine)
            #endif
        }
        .accessibilityAddTraits(isNow ? [.isSelected] : [])
        .accessibilityIdentifier(TestID.Player.programme(programme.Id))
    }
}

private struct ProgrammeLabel: View {
    @Environment(\.isFocused) private var isFocused
    let programme: BaseItem
    let isNow: Bool

    var body: some View {
        let tv = PlayerMetrics.television
        let corner: CGFloat = tv ? 22 : 12
        let window = Format.programWindow(start: programme.programStart, end: programme.programEnd)
        let episode = programme.programmeEpisodeNumber != nil || programme.programmeEpisodeName != nil
        VStack(alignment: .leading, spacing: tv ? 6 : 3) {
            Text([isNow ? "On now" : nil, window].compactMap { $0 }.joined(separator: " · "))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(isFocused ? .white : isNow ? Theme.link : .white.opacity(0.82))
                .lineLimit(1)
            Text(programme.title)
                .font((tv ? Font.headline : .body).titleRole(.show))
                .foregroundStyle(.white)
                // Two lines for a film or a one-off, which has only its own
                // name to show — as in the guide.
                .lineLimit(episode ? 1 : 2)
            if episode {
                EpisodeLine.text(label: programme.programmeEpisodeNumber, episode: programme.programmeEpisodeName,
                                 font: tv ? .callout : .subheadline, tone: .focused)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, tv ? 24 : 14)
        .padding(.vertical, tv ? 14 : 11)
        .frame(width: tv ? 420 : nil, alignment: .leading)
        .frame(maxWidth: tv ? nil : .infinity, alignment: .leading)
        // One height on a television, episode line or none, so the row is
        // level like the guide's.
        .frame(height: tv ? 140 : nil)
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(.playerFill(focused: isFocused, rest: isNow ? Theme.accentSoft : Color.white.opacity(tv ? 0.08 : 0.06)))
        )
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

// MARK: - Channels


private struct ChannelsTab: View {
    @Environment(PlayerModel.self) private var player
    @FocusState private var focused: String?

    var body: some View {
        let current = player.currentChannel?.Id
        let tv = PlayerMetrics.television
        PanelRows {
            ForEach(player.channelLineup, id: \.Id) { channel in
                PanelRow(
                    title: channel.title,
                    detail: channel.ChannelNumber.map { "Channel \($0)" },
                    isSelected: channel.Id == current,
                    width: 300
                ) {
                    player.playChannel(channel)
                } leading: {
                    RemoteImage(url: Artwork.channelLogo(channel, width: tv ? 240 : 160), contentMode: .fit)
                        .frame(width: tv ? 252 : 56, height: tv ? 90 : 32)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .focused($focused, equals: channel.Id)
                .accessibilityIdentifier(TestID.Player.channelRow(channel.Id))
                #if !os(tvOS)
                // What `PlayerPanel.stacked` scrolls to as the page opens.
                .id(channel.Id)
                #endif
            }
        }
        .defaultFocus($focused, current)
    }
}

// MARK: - Audio and subtitles

private struct AudioTab: View {
    @Environment(PlayerModel.self) private var player
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        let options = player.audioOptions
        let selected = player.shownAudioOption
        VStack(alignment: .leading, spacing: 6) {
            if options.isEmpty {
                PanelNote(text: player.isOpening ? "The stream is still opening." : "This stream lists no audio tracks.")
                    .accessibilityIdentifier(TestID.Player.audioEmpty)
            } else {
                PanelRows {
                    ForEach(options) { option in
                        PanelRow(title: option.label,
                                 detail: player.audioDetail(for: option),
                                 isSelected: option.id == selected,
                                 unavailable: player.transcodeBlocks(audio: option)) {
                            player.selectAudio(option)
                        }
                        .accessibilityIdentifier(TestID.Player.audioOption(TestID.Player.trackKey(option.id)))
                    }
                }
                if options.contains(where: player.transcodeBlocks(audio:)) {
                    TranscodeUnavailableNote(id: TestID.Transcode.playerAudio)
                }
            }

            #if !os(tvOS)
            // A menu picker, which a television has no control for; its
            // language rows are in Settings.
            PanelHeading(text: "Preferred language")
            Picker(selection: $prefs.audioLanguage) {
                ForEach(Languages.audioChoices, id: \.code) { Text($0.name).tag($0.code) }
            } label: {
                Text("Preferred audio language")
            }
            .pickerStyle(.menu)
            .tint(Theme.link)
            .accessibilityIdentifier(TestID.Player.audioLanguagePicker)
            // A language chosen here is kept for everything played after, and
            // this title switches to it now when it has such a track.
            .onChange(of: prefs.audioLanguage) { _, code in
                guard let option = player.audioOptions.first(where: { Languages.matches(preference: code, tag: $0.language) }),
                      option.id != player.selectedAudioOption,
                      // Not out of a download and onto the network for a
                      // setting changed in passing.
                      !(player.isLocal && option.needsNewStream) else { return }
                player.selectAudio(option)
            }
            #endif
        }
    }
}

private struct SubtitlesTab: View {
    @Environment(PlayerModel.self) private var player
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        let options = player.subtitleOptions
        let selected = player.shownSubtitleOption
        VStack(alignment: .leading, spacing: 6) {
            PanelRows {
                PanelRow(title: "Off", isSelected: selected == nil, width: 200) {
                    player.selectSubtitles(nil)
                }
                .accessibilityIdentifier(TestID.Player.subtitlesOff)
                ForEach(options) { option in
                    PanelRow(title: option.label,
                             detail: option.isForced && !option.label.localizedCaseInsensitiveContains("forced") ? "Forced" : "",
                             isSelected: option.id == selected,
                             unavailable: player.transcodeBlocks(subtitle: option)) {
                        player.selectSubtitles(option)
                    }
                    .accessibilityIdentifier(TestID.Player.subtitleOption(TestID.Player.trackKey(option.id)))
                }
            }
            if options.contains(where: player.transcodeBlocks(subtitle:)) {
                TranscodeUnavailableNote(id: TestID.Transcode.playerSubtitles)
            }
            if options.isEmpty {
                PanelNote(text: "This stream has no subtitle tracks.")
                    .accessibilityIdentifier(TestID.Player.subtitlesEmpty)
            } else if let note = PlayerModel.subtitleReopenNote(options, isLocal: player.isLocal) {
                PanelNote(text: note)
                    .accessibilityIdentifier(TestID.Player.subtitlesReopenNote)
            }

            #if !os(tvOS)
            PanelHeading(text: "Preferred language")
            Picker(selection: $prefs.subtitleLanguage) {
                ForEach(Languages.subtitleChoices, id: \.code) { Text($0.name).tag($0.code) }
            } label: {
                Text("Preferred subtitle language")
            }
            .pickerStyle(.menu)
            .tint(Theme.link)
            .accessibilityIdentifier(TestID.Player.subtitleLanguagePicker)
            .onChange(of: prefs.subtitleLanguage) { _, code in
                if code == "off" {
                    if player.selectedSubtitleOption != nil { player.selectSubtitles(nil) }
                    return
                }
                if code == TrackPreference.forcedOnly {
                    let pick = player.forcedOnlySubtitle
                    if pick?.id != player.selectedSubtitleOption { player.selectSubtitles(pick) }
                    return
                }
                let matching = player.subtitleOptions.filter { Languages.matches(preference: code, tag: $0.language) }
                guard let option = matching.first(where: { !$0.isForced }) ?? matching.first,
                      option.id != player.selectedSubtitleOption else { return }
                player.selectSubtitles(option)
            }
            #endif
        }
    }
}

// MARK: - Quality

/// Auto, then every rung, as one row of cards the same size: the tab is the
/// television's alone (`PlayerModel.panelTabs`), and everything else has the
/// Quality card. The choice is ticked; on Auto what it has landed on wears an
/// "Auto" badge, as on that card. Either is the choice from now on, as in
/// Settings — see `PlayerModel.chooseQuality`.
private struct QualityTab: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let reason = player.qualityUnavailableReason {
                PanelNote(text: reason)
                    .accessibilityIdentifier(TestID.Player.qualityUnavailable)
            }
            let auto = player.qualitySelection == .auto
            let disabledReason = player.qualityUnavailableReason == nil ? nil : "Not for this stream"
            // Auto and every rung below the original are the server
            // converting video: greyed out, under the words, while it won't.
            let converts = player.canConvertVideo
            if !converts {
                TranscodeUnavailableNote(id: TestID.Transcode.playerQuality)
            }
            PanelRows(fills: true) {
                PanelRow(title: "Auto", isSelected: auto, disabledReason: disabledReason ?? (converts ? player.autoHeldReason : nil),
                         unavailable: !converts, height: 96) {
                    guard !auto else { return }
                    Task { await player.chooseQuality(.auto) }
                }
                .accessibilityIdentifier(TestID.Player.qualityAuto)
                ForEach(Quality.choices(for: player.source?.mediaSource)) { choice in
                    let current = player.playingBitrate == choice.maxBitrate
                    PanelRow(title: Self.title(choice),
                             isSelected: current && !auto,
                             badge: current && auto ? PanelRowBadge.auto : nil,
                             disabledReason: disabledReason,
                             unavailable: !converts && choice.maxBitrate != nil,
                             height: 96) {
                        guard auto || !current else { return }
                        Task { await player.chooseQuality(.stream(choice.maxBitrate)) }
                    }
                    .accessibilityIdentifier(TestID.Player.qualityOption(TestID.Player.qualityKey(choice.maxBitrate)))
                }
            }
        }
    }

    /// "4K" over "36 Mbps" on a television: seven cards to a row leaves no
    /// room for the two side by side.
    private static func title(_ choice: QualityChoice) -> String {
        guard choice.maxBitrate != nil else { return "Original" }
        return choice.label.components(separatedBy: " · ").reversed().joined(separator: "\n")
    }
}

// MARK: - Speed

private struct SpeedTab: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if player.isLive {
                PanelNote(text: "A live channel plays at its own pace.")
                    .accessibilityIdentifier(TestID.Player.speedUnavailable)
            }
            PanelRows(fills: true) {
                ForEach(PlayerModel.speeds, id: \.self) { rate in
                    PanelRow(title: PlayerModel.speedName(rate),
                             isSelected: abs(player.speed - rate) < 0.001,
                             disabledReason: player.isLive ? "Not on a live channel" : nil,
                             height: PlayerMetrics.television ? 64 : nil,
                             centered: PlayerMetrics.television) {
                        player.speed = rate
                    }
                    .accessibilityIdentifier(TestID.Player.speedOption(TestID.Player.speedKey(rate)))
                }
            }
        }
    }
}

// MARK: - Sync

/// The sound against the picture, moved while the picture plays behind:
/// five milliseconds a step, fifty for a room that is a long way out. Signed
/// the way a receiver's lip-sync control is — minus holds the sound back,
/// plus brings it forward — which is the opposite of the stored value
/// (`Preferences.audioDelay`, positive for later), so the tab shows and steps
/// its negation. Lifted from the Apple TV's tab; on AVPlayer a change rebuilds
/// the stream, so a run of taps is settled first and applied once. On the
/// Apple TV the offset moved is the one for the frame rate of what is
/// playing — `PlayerModel.audioDelayScope` says which.
private struct SyncTab: View {
    @Environment(PlayerModel.self) private var player

    /// The number on screen, ahead of the model while taps settle.
    @State private var pending: Int?
    @State private var commit: Task<Void, Never>?

    private static let settle: Duration = .milliseconds(350)

    private var reach: Int { player.audioDelayReach }

    var body: some View {
        let current = pending ?? player.audioDelayMilliseconds
        let shown = -current
        let reason = player.audioDelayUnavailableReason
        let tv = PlayerMetrics.television
        VStack(alignment: .leading, spacing: 10) {
            if let reason {
                PanelNote(text: reason)
                    .accessibilityIdentifier(TestID.Player.syncUnavailable)
            }
            HStack(spacing: tv ? 20 : 8) {
                step(-50, current: current, reason: reason)
                step(-5, current: current, reason: reason)
                VStack(spacing: 2) {
                    Text(shown == 0 ? "In step" : "\(shown > 0 ? "+" : "−")\(abs(shown)) ms")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .contentTransition(.numericText(value: Double(shown)))
                    Text(caption(current))
                        .font(.caption)
                        .foregroundStyle(Theme.textDim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: tv ? 380 : .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(TestID.Player.syncValue)
                step(5, current: current, reason: reason)
                step(50, current: current, reason: reason)
                if tv {
                    Spacer(minLength: 0)
                    reset(current: current, reason: reason)
                }
            }
            .animation(.easeOut(duration: 0.15), value: shown)

            if !tv { reset(current: current, reason: reason) }

            if reason != nil, player.canDelayAudioBySwitching {
                EngineSwitchRow(reason: "audio delay")
            }

            if player.canResync || player.canReencodeForSync {
                if !tv { PanelHeading(text: "Repairs") }
                PanelRows {
                    if player.canResync {
                        PanelRow(title: "Resync audio",
                                 detail: "Flushes picture and sound and starts them together again. A visible hiccup, so it is never done unasked.") {
                            player.resyncAudio()
                        }
                        .accessibilityIdentifier(TestID.Player.syncResync)
                    }
                    if player.canReencodeForSync {
                        // A full encode is the server converting video.
                        PanelRow(title: "Re-encode for sync",
                                 detail: "Asks the server to encode picture and sound together rather than copying either through — for a transcode that drifts.",
                                 disabledReason: player.isLive || player.canConvertVideo ? nil : TranscodeRights.unavailable) {
                            Task { await player.reencodeForSync() }
                        }
                        .accessibilityIdentifier(TestID.Player.syncReencode)
                    }
                }
            }
            if !player.isLive, !tv {
                PanelNote(text: "Saved for everything you play on this device.")
            }
        }
        .onChange(of: player.audioDelayMilliseconds) { _, _ in
            // The model caught up, or something else moved it: the number on
            // screen follows, and a tap still settling is dropped.
            commit?.cancel()
            commit = nil
            pending = nil
        }
        .onDisappear { flush() }
    }

    /// Which way the sound is moved and, where there is one offset per frame
    /// rate, which one this is.
    private func caption(_ current: Int) -> String {
        let direction = current == 0 ? "Picture and sound together" : current < 0 ? "Sound earlier" : "Sound later"
        guard let scope = player.audioDelayScope else { return direction }
        return [current == 0 ? "Together" : direction, scope].joined(separator: " · ")
    }

    /// `delta` as the tab signs it: negative holds the sound back.
    private func step(_ delta: Int, current: Int, reason: String?) -> some View {
        let target = current - delta
        return PanelStepButton(title: delta > 0 ? "+\(delta)" : "−\(-delta)",
                               isDisabled: reason != nil || abs(target) > reach) {
            set(target)
        }
        .accessibilityLabel(delta > 0 ? "Sound \(delta) milliseconds earlier" : "Sound \(-delta) milliseconds later")
        .accessibilityIdentifier(TestID.Player.syncStep(delta))
    }

    private func reset(current: Int, reason: String?) -> some View {
        PanelRow(title: "Reset",
                 detail: PlayerMetrics.television ? nil : "Put the sound back in step with the picture",
                 disabledReason: reason == nil || current == 0 ? nil : "Not on this stream",
                 width: 180, height: PlayerMetrics.television ? 64 : nil, centered: PlayerMetrics.television) {
            set(0)
        }
        .accessibilityIdentifier(TestID.Player.syncReset)
    }

    private func set(_ value: Int) {
        let clamped = min(max(value, -reach), reach)
        pending = clamped
        commit?.cancel()
        commit = Task {
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled else { return }
            player.setAudioDelay(milliseconds: clamped)
            pending = nil
        }
    }

    private func flush() {
        commit?.cancel()
        commit = nil
        guard let pending, pending != player.audioDelayMilliseconds else { return }
        player.setAudioDelay(milliseconds: pending)
        self.pending = nil
    }
}

/// The row that hands the title to the mpv engine at the same position, for
/// a tab whose controls are mpv's.
private struct EngineSwitchRow: View {
    @Environment(PlayerModel.self) private var player
    let reason: String

    var body: some View {
        PanelRow(title: "Switch to the mpv engine for this title",
                 detail: "Reopens where it is now. Apple's engine comes back for the next title, or for Picture in Picture and AirPlay.") {
            Task { await player.switchEngine(to: .mpv, reason: reason) }
        }
        .accessibilityIdentifier(TestID.Player.switchToMpv)
    }
}
