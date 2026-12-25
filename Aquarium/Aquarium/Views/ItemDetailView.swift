//  The detail page: what this is, what it's made of, and every way to start it.
//
//  Series pages carry their season picker and episode list; films carry the
//  quality and download menus directly. Cast names search for themselves, and
//  "More like this" is the server's own recommendation.

import SwiftUI
#if os(macOS)
import AppKit
#endif

#if os(iOS)
/// Whether the page has scrolled a bar's worth (80 pt) off its top, from the
/// scroll view's own geometry, the way the bar's blur reads it
/// (`BarScrollWatcher`). iOS 18 and later; iOS 17 uses `DetailScrollKey`.
struct PastHeroWatcher: ViewModifier {
    @Binding var isPast: Bool
    static let threshold: CGFloat = 80

    static func isPast(offset: CGFloat) -> Bool { offset > threshold }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                Self.isPast(offset: geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, past in
                isPast = past
            }
        } else {
            content
        }
    }
}

/// How far the detail page has been scrolled.
private struct DetailScrollKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
#endif

struct ItemDetailView: View {
    let itemId: String

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(PlayerModel.self) private var player
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.devicePose) private var pose
    #endif

    @State private var item: BaseItem?
    @State private var seasons: [BaseItem] = []
    @State private var episodes: [BaseItem] = []
    @State private var similar: [BaseItem] = []
    /// Which title `similar` was fetched for, so a reload of the same page
    /// doesn't ask again.
    @State private var similarLoadedFor: String?
    @State private var nextUp: BaseItem?
    @State private var isLoading = true
    @State private var error: String?
    /// The server said this title isn't there for this account (404): asking
    /// again can only get the same answer, so the error offers no Try again.
    @State private var errorIsFinal = false
    /// The item the state below belongs to — so a new id starts clean, while
    /// coming back to the same page keeps what it had.
    @State private var loadedId: String?
    /// Whether the backdrop has gone past the navigation bar, which is when the
    /// bar earns a background and a title.
    @State private var scrolledPastHero = false
    #if !os(tvOS)
    /// Bumped each time the page loads its seasons anew, so the Download
    /// menu's count of what a series is made of is taken again with it.
    @State private var membersLoaded = 0
    /// The seasons a Whole Series could not list, to go with whatever is
    /// said about the ones it could. See `say`.
    @State private var batchNote: String?
    @State private var spacePrompt: SpacePrompt?
    /// The row Next Up sent this page to, while it is still being pointed at.
    /// Separate from `app.pendingEpisodeHighlight`, which is a request and is
    /// spent the moment it is read; this is the state of the row afterwards.
    @State private var episodeHighlight: String?
    #else
    /// Which item the quality dialog is picking a stream for — the television's
    /// stand-in for the quality menu, for the reason given on the button.
    @State private var qualityChoice: BaseItem?
    /// Which item the version dialog is choosing among the files of.
    @State private var versionChoice: BaseItem?

    /// Where the selector goes once this page has something on it.
    ///
    /// A pushed page on tvOS arrives empty — the item is still being fetched —
    /// and an empty page has nothing for the focus engine to hold, so focus
    /// stays on the tab strip above. Nothing moves it down again when the page
    /// fills in a moment later: the engine places focus when a screen appears,
    /// not when it changes. That is the whole of "I opened a series and could
    /// only move around the menu bar", and it is also why Back closed the app
    /// rather than going up a level — the Menu button pops the navigation
    /// stack when focus is inside the page and leaves the app when it is on
    /// the strip. Putting focus on the page's first action as soon as there is
    /// one fixes both.
    private enum DetailFocus: Hashable {
        case play, quality, favorite, watched, trailer, episode(String), season(String), cast(String)

        /// One of the buttons under the artwork, rather than a row further down.
        var isAction: Bool {
            switch self {
            case .episode, .season, .cast: false
            default: true
            }
        }

        var isSeason: Bool {
            if case .season = self { true } else { false }
        }
    }
    @FocusState private var focus: DetailFocus?
    /// Once only — after that the selector is the viewer's to move.
    @State private var placedFocus = false
    #endif

    var body: some View {
        // A folder or an album opens as what it holds, a photo as the photo:
        // decided once the item is in, since the load is what says what it is.
        if let item, item.opensAsContainer {
            ContainerPage(item: item)
        } else if let item, item.kind == "Photo" {
            PhotoPage(item: item)
        } else {
            titlePage
        }
    }

    @ViewBuilder
    private var titlePage: some View {
        #if os(iOS)
        // The artwork starts below the bar rather than behind it, which is what
        // Home does too — and, like Home, the bar is this page's own rather
        // than the system's. See `AppTopBar` for why: a navigation bar pushed
        // on top of a large-titled screen opens at *that* screen's height and
        // only takes its own when something else makes the page redraw, which
        // on a page that loads in stages is the moment after it has finished.
        Group {
            if PhoneHeroBar.applies {
                // The artwork runs up to the top of the screen and the bar
                // floats over it — see `PhoneHeroBar`. On a foldable too,
                // in the frame its solid bar took (`TopBarFrame`).
                ZStack(alignment: .top) {
                    scroll()
                        .noTopEdgeBlur()
                        .ignoresSafeArea(.container, edges: .top)
                        .modifier(BarScrollWatcher(scroll: barScroll))
                    PhoneHeroBar(page: .detail(title: navigationTitle),
                                 scroll: barScroll)
                }
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { padTopInset = $0 }
            } else {
                // An iPad's bar floats over the page instead, and the page
                // reaches up under the clock — the same arrangement as Home.
                // See `padBar` and `padHeader`.
                ZStack(alignment: .top) {
                    scroll()
                        .ignoresSafeArea(.container, edges: .top)
                        .modifier(BarScrollWatcher(scroll: barScroll))
                        .modifier(PastHeroWatcher(isPast: $scrolledPastHero))
                    padBar
                }
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { padTopInset = $0 }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        // Hiding the bar takes the back-swipe with it unless it is asked
        // for again.
        .background { BackSwipe().frame(width: 0, height: 0) }
        .onPreferenceChange(DetailScrollKey.self) { offset in
            // A bar's worth of scrolling, not the height of the hero: an
            // episode page is short enough that its scroll stops before the
            // artwork has cleared the bar, and a threshold measured from the
            // hero's own height would leave that page permanently without
            // its title.
            // From iOS 18 the scroll view's own geometry says it
            // (`PastHeroWatcher`): this probe's preference stopped arriving
            // on the iPad, whose bar then never took the title (2026-11-26).
            if #unavailable(iOS 18.0) { scrolledPastHero = -offset > 80 }
        }
        .watchesTranscodeRights()
        .testAnchor(TestID.Detail.root)
        .testAnchor(TestID.Detail.page(itemId))
        #elseif os(tvOS)
        // The artwork runs to the edges of the screen and up to the top, the
        // way Home's media bar does. A scroll view that honours the window's
        // title-safe inset insets its content and clips anything reaching back
        // out, so the scroll view ignores it and everything that isn't the
        // artwork gets it put back by hand (`titleSafe`).
        GeometryReader { proxy in
            scroll()
                .onChange(of: proxy.safeAreaInsets, initial: true) { _, insets in
                    titleSafe = Metrics.titleSafe(insets)
                }
        }
        .ignoresSafeArea()
            .screenTitle(navigationTitle)
            .onChange(of: focusTarget) { _, target in
                guard let target, !placedFocus else { return }
                placedFocus = true
                focus = target
                // Spent — but only by the page it was meant for. The show
                // underneath this one is built too, and it settles its own
                // focus first: clearing on every page would throw the request
                // away before the season it names had loaded its episodes.
                if case .episode = target { app.pendingEpisodeHighlight = nil }
            }
            .watchesTranscodeRights()
            .testAnchor(TestID.Detail.root)
            .testAnchor(TestID.Detail.page(itemId))
        #else
        // The page reaches up under the toolbar, which has no surface of its
        // own, and the blur the phone and the iPad have sits pinned beneath
        // it (`HeroBarBlur`): the header's wash shows through, and as soon
        // as the page moves the blur deepens so the title never sits on a
        // line of text. `padContentInset` keeps the header clear of the
        // toolbar.
        ZStack(alignment: .top) {
            scroll()
                .ignoresSafeArea(.container, edges: .top)
                .modifier(BarScrollWatcher(scroll: barScroll))
            HeroBarBlur(scroll: barScroll, topInset: macTopInset)
                .ignoresSafeArea(.container, edges: .top)
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { macTopInset = $0 }
            .screenTitle(navigationTitle)
            // A season's own name goes in the subtitle, under the show's in
            // the title bar — the level and the level above it, the way a
            // document window names the file and the folder. The page itself
            // no longer repeats it; see `details`.
            .navigationSubtitle(navigationSubtitle)
            // The hero runs up under the title bar, the way the TV app's
            // does: the toolbar keeps its controls and loses its background,
            // and the artwork's own scrim keeps the title legible. Painting
            // the bar a colour instead put a hard edge across the top of
            // every photograph.
            .toolbarBackground(.hidden, for: .windowToolbar)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if let item { toolbarActions(item) }
                }
            }
            .focusedSceneValue(\.itemMenuActions, menuActions)
            .watchesTranscodeRights()
            .testAnchor(TestID.Detail.root)
            .testAnchor(TestID.Detail.page(itemId))
        #endif
    }

    #if os(macOS)
    /// The season on a season page; nothing anywhere else. The window title
    /// carries the show — see `navigationTitle`.
    private var navigationSubtitle: String {
        guard let item, item.isSeason, let series = item.SeriesName, !series.isEmpty else { return "" }
        return item.title
    }

    /// What the toolbar holds, once there is an item to hold it for: the
    /// window. Everything the page is for — Play, favourite, watched, the
    /// download, the trailer, the quality — is in the page itself, as the
    /// row of discs under the title the iPad draws (see `padActions`); the
    /// Item menu and its shortcuts reach the same actions.
    @ViewBuilder
    private func toolbarActions(_ item: BaseItem) -> some View {
        Button {
            openWindow(id: ItemWindow.id, value: item.Id)
        } label: {
            Label("Open in New Window", systemImage: "macwindow.badge.plus")
        }
        .help("Open in New Window (⌥⌘O)")
        .accessibilityIdentifier(TestID.Detail.openInNewWindow)
    }
    /// This page's actions, for the Item menu while it is in front.
    private var menuActions: ItemMenuActions? {
        guard let item else { return nil }
        let playable = playable(for: item)
        return ItemMenuActions(
            title: item.title,
            canPlay: playable != nil,
            playLabel: playable.map { playLabel($0) } ?? "Play",
            isFavorite: item.userData.isFavorite,
            isWatched: item.isSeries ? nil : item.userData.played,
            play: {
                guard let playable else { return }
                Task { await player.play(item: playable) }
            },
            toggleFavorite: { Task { await toggleFavourite(item) } },
            toggleWatched: { Task { await toggleWatched(item) } },
            openInNewWindow: { openWindow(id: ItemWindow.id, value: item.Id) }
        )
    }

    @Environment(\.openWindow) private var openWindow
    #endif

    #if os(tvOS)
    /// The title-safe area, put back by hand around everything but the
    /// artwork. See the tvOS `body`.
    @State private var titleSafe = Metrics.titleSafe(EdgeInsets())

    /// Which control is worth landing on, once the page knows enough to have
    /// one. Play where there is something to play — a series the server has
    /// no next episode for has nothing, and the favourite button is then the
    /// first thing in the row.
    ///
    /// A series or season waits for the answer before deciding: its Play has
    /// nothing behind it until the next episode or the season's list arrives,
    /// a request after the page itself. Deciding sooner landed on Favorite —
    /// once placed, focus is never moved again — next to Mark Watched, where
    /// one stray press changes what the server holds.
    ///
    /// An episode asked for by name outranks all of that: Next Up opens the
    /// season rather than the episode's own page, and the row it means is where
    /// the selector belongs. It waits for the list, because the focus engine
    /// can only be sent to a view that exists and the episodes arrive a request
    /// after the season does — and landing on the row scrolls it into view,
    /// which is the rest of what this is for.
    private var focusTarget: DetailFocus? {
        guard let item else { return nil }
        if let highlight = app.pendingEpisodeHighlight, highlight.seasonId == itemId {
            if episodes.contains(where: { $0.Id == highlight.episodeId }) {
                return .episode(highlight.episodeId)
            }
            // Still fetching the list, so hold: the row is the whole point.
            // But only until the answer is in — an episode that isn't in the
            // season the server put it in would otherwise leave the page with
            // nothing focused at all, and that is the state the Menu button
            // quits the application from rather than going back a level.
            if isLoading { return nil }
        }
        if playable(for: item) != nil { return .play }
        if isLoading, item.isSeries || item.isSeason { return nil }
        return .favorite
    }
    #endif

    #if os(iOS) || os(macOS)
    /// The season whose episodes an iPad's or a Mac's series page is showing
    /// — see `padEpisodeSection`.
    @State private var padSeasonId: String?
    /// Whether that season's list is on its way.
    @State private var padEpisodesLoading = false
    /// The overview, unfolded from its four lines by a tap.
    @State private var padOverviewExpanded = false
    /// How wide the header was laid out, which decides whether the facts
    /// fit beside the poster — see `padHeader`. Zero until the first pass.
    @State private var padHeaderWidth: CGFloat = 0

    /// How far down the content starts: on an iPad or a phone the clock and
    /// the floating bar (a foldable's bar takes a frame of its own — see
    /// `PhoneHeroBar.bleed`), on the Mac the window's toolbar, which has no
    /// surface over this page (see `body`) and which the header's wash runs
    /// up under.
    private var padContentInset: CGFloat {
        #if os(iOS)
        Metrics.phoneLayout ? PhoneHeroBar.bleed(topInset: padTopInset) : padTopInset + Metrics.topBar
        #else
        macTopInset > 0 ? macTopInset : 52
        #endif
    }
    #endif

    #if os(macOS)
    /// The window toolbar's height, read from outside the scroll view that
    /// ignores it.
    @State private var macTopInset: CGFloat = 0
    /// How far the page has moved off its top, for the toolbar's blur.
    @State private var barScroll = BarScroll()
    #endif

    #if os(iOS)
    @Environment(\.sidebarToggle) private var sidebarToggle
    /// The way back to a collapsed sidebar — see `SidebarToggle`.
    private var showSidebar: (() -> Void)? { sidebarToggle?.show }
    /// What the top of the screen keeps for the clock, read from outside the
    /// scroll view that ignores it — see `body`. iPad only.
    @State private var padTopInset: CGFloat = 0
    /// How far the page has moved off its top, for the bar's blur — the
    /// phone's and the iPad's.
    @State private var barScroll = BarScroll()

    /// An iPad's bar: the way back and, once the header has gone past, the
    /// title — floating over the header's wash, with a surface of its own
    /// as soon as the page moves. See `padBarSurface`.
    private var padBar: some View {
        HStack(spacing: 8) {
            if let showSidebar {
                Button(action: showSidebar) {
                    Image(systemName: "sidebar.leading")
                        .font(.body.weight(.semibold))
                        .barButtonDisc(size: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show sidebar")
                .accessibilityIdentifier(TestID.Detail.showSidebar)
            }
            BarBackButton()
                .accessibilityIdentifier(TestID.Detail.back)
            if scrolledPastHero {
                Text(navigationTitle)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .transition(.opacity)
                    .accessibilityIdentifier(TestID.Detail.barTitle)
            }
            Spacer(minLength: 12)
        }
        .padding(.horizontal, Metrics.gutter)
        .frame(height: Metrics.topBar)
        .padBarSurface(scroll: barScroll, topInset: padTopInset)
        .animation(.easeInOut(duration: 0.2), value: scrolledPastHero)
    }

    #endif

    /// The page, and — where there is one to place — the arrival that put it
    /// there.
    ///
    /// A television answers Next Up by moving the selector; nothing else has a
    /// selector, so here the page scrolls the row into the middle of itself and
    /// lights it for a few seconds. Both are the same promise the row on Home
    /// made: you asked for one episode and here is the list it lives in, with
    /// that episode pointed at.
    ///
    /// The `ScrollViewReader` has to be outside the scroll view it drives, so
    /// this wraps rather than being folded into `scrollCore` — and it is only
    /// built where there is something for it to do.
    @ViewBuilder
    private func scroll() -> some View {
        #if os(tvOS)
        ScrollViewReader { proxy in
            scrollCore()
                // Back to the top whenever the selector arrives on the buttons.
                //
                // The focus engine scrolls only as far as it takes to show what
                // it has just focused, and the buttons are the first thing on
                // the page it can focus — everything above them is artwork and
                // text. Coming back up from the seasons or the cast, the page
                // stopped with the buttons at its top edge and the hero, title
                // and all, still scrolled away, with nothing further up for a
                // press to reach. The buttons are the top of the page as far as
                // the selector goes, so they show it as it opened.
                .onChange(of: focus) { previous, now in
                    // Down onto the seasons or the cast starts the row at its
                    // first card. A directional move is settled by geometry
                    // alone, and the engine was landing on whichever card lay
                    // under the middle of the row above — the fifth or so
                    // headshot on a film, the last season on a show (with the
                    // cast below then entered at its far end too). Caught on
                    // arrival, the way the guide catches its own (see
                    // `TVGuideView`); within a row, focus is left alone.
                    if previous?.isAction == true, case .season(let id)? = now,
                       let first = seasons.first?.Id, id != first {
                        focus = .season(first)
                        return
                    }
                    if previous?.isAction == true || previous?.isSeason == true, case .cast(let id)? = now,
                       let first = item.flatMap({ mergedCast($0.People ?? []).first })?.id, id != first {
                        focus = .cast(first)
                        return
                    }
                    guard now?.isAction == true else { return }
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(Self.topAnchor, anchor: .top)
                    }
                }
        }
        #else
        ScrollViewReader { proxy in
            scrollCore()
                .onChange(of: highlightTarget, initial: true) { _, target in
                    guard let target else { return }
                    // Spent by the page it names, and only by that page: the
                    // show underneath this one is on the stack too and must not
                    // throw the request away before the season it points at has
                    // its episodes.
                    app.pendingEpisodeHighlight = nil
                    #if os(macOS)
                    // A Mac list has a selection, so the row is simply
                    // selected — and stays so, the way a file you were sent
                    // to in Finder stays selected. The list sits inside this
                    // page's scroll view (see `MacEpisodeList`), so the page
                    // brings the list's top into view and the selection does
                    // the pointing.
                    episodeSelection = [target]
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(Self.episodesAnchor, anchor: .top)
                    }
                    #else
                    withAnimation(.easeInOut(duration: 0.35)) {
                        episodeHighlight = target
                        proxy.scrollTo(target, anchor: .center)
                    }
                    // Long enough to be seen and short enough not to become a
                    // selection the list is stuck in. Nothing else clears it,
                    // because nothing else in this list has a state to return to.
                    Task {
                        try? await Task.sleep(for: .seconds(5))
                        withAnimation(.easeOut(duration: 0.6)) { episodeHighlight = nil }
                    }
                    #endif
                }
                #if os(macOS)
                // The page follows the selection as ↑ and ↓ move it. The list
                // doesn't scroll itself (see `MacEpisodeList`), so on its own
                // the selection walked off the bottom of the window. Only a
                // row added to a selection there already: a first click or an
                // arrival is a row already on screen, or one the arrival above
                // has placed.
                .onChange(of: episodeSelection) { old, new in
                    guard !old.isEmpty, let added = new.subtracting(old).first,
                          new.subtracting(old).count == 1 else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(MacEpisodeList.anchor(for: added))
                    }
                }
                #endif
        }
        #endif
    }

    #if os(macOS)
    /// The episode rows the pointer or the keyboard has picked out. Next Up
    /// arrives as one of these; the context menu acts on all of them.
    @State private var episodeSelection: Set<String> = []
    /// Where the page scrolls to for an arrival — the list's heading, which
    /// is in this scroll view; the rows are in the list's own.
    private static let episodesAnchor = "episodes"
    /// The trailer's address goes to whatever the system opens links with.
    @Environment(\.openURL) private var openURL
    #endif

    #if !os(tvOS)
    /// The episode this page was opened for, once the list it is in has
    /// arrived. Nil until then — and nil for the show underneath, whose own
    /// `itemId` is not the season the request names.
    private var highlightTarget: String? {
        guard let highlight = app.pendingEpisodeHighlight, highlight.seasonId == itemId,
              episodes.contains(where: { $0.Id == highlight.episodeId })
        else { return nil }
        return highlight.episodeId
    }
    #endif

    /// The page as one scroll, which is what it is everywhere but a foldable
    /// half-folded.
    private var plainScroll: some View {
        ScrollView {
            if isLoading, item == nil {
                // The page it is about to be, in the shape it will take.
                VStack(alignment: .leading, spacing: 26) {
                    SkeletonHero()
                    VStack(alignment: .leading, spacing: 12) {
                        SkeletonBar(height: 20, width: 220)
                        SkeletonBar(height: 11, width: 160)
                        SkeletonBar(height: 38, width: 260)
                        SkeletonBar(height: 10)
                        SkeletonBar(height: 10)
                        SkeletonBar(height: 10, width: 200)
                    }
                    .padding(.horizontal, Metrics.gutter)
                    SkeletonShelf()
                }
                .padding(.top, skeletonInset)
                .padding(.bottom, 40)
                #if os(tvOS)
                .padding(titleSafe)
                #endif
                .testAnchor(TestID.Detail.loading)
            } else if let error, item == nil {
                ErrorState(error: error, retry: errorIsFinal ? nil : { Task { await load() } })
                    .padding(.top, skeletonInset)
                    #if os(tvOS)
                    .padding(titleSafe)
                    #endif
                    .testAnchor(TestID.Detail.error)
            } else if let item {
                // Eager on a television, lazy everywhere else.
                //
                // The selector can only move to a view that exists, and a lazy
                // stack builds nothing it hasn't been scrolled to. The hero here
                // is 720 points of a 1080-point screen, so the first thing below
                // the fold is the row of buttons — and everything after it, the
                // seasons, the episodes, the cast, was unbuilt. Pressing down
                // off the buttons found nothing to move to, so nothing scrolled,
                // so nothing was ever built: the page you could open and then
                // only press Play, Quality or Favorite on. A detail page is a
                // bounded thing — one show's seasons, one season's episodes, two
                // dozen faces — so building all of it is a fair price for being
                // able to reach it.
                detailStack(item)
                    .padding(.bottom, 40)
            }
        }
    }

    #if os(iOS)
    /// Half-folded on a table: the artwork and the summary stand up on the
    /// top half, and the list — the seasons, the episodes, the cast — lies
    /// flat on the bottom, each scrolling on its own. See `DevicePose`.
    private func foldSplit(_ item: BaseItem) -> some View {
        FoldSplit(split: true, crease: Theme.background) {
            ScrollView {
                scrollProbe
                LazyVStack(alignment: .leading, spacing: 26) { headerSections(item) }
                    .padding(.bottom, 24)
            }
            .testAnchor(TestID.Detail.foldUpper)
        } lower: {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) { bodySections(item) }
                    .padding(.vertical, 24)
            }
            .testAnchor(TestID.Detail.foldLower)
        }
    }
    #endif

    @ViewBuilder
    private func scrollCore() -> some View {
        Group {
            #if os(iOS)
            if pose == .halfFolded, let item {
                foldSplit(item)
            } else {
                plainScroll
            }
            #else
            plainScroll
            #endif
        }
        .coordinateSpace(name: Self.scrollSpace)
        #if os(macOS)
        // Without this, opening a title grew the window — see the modifier.
        .macWindowSizedPage()
        #endif
        // Keyed on the item: on tvOS the detail root can go straight from one
        // item to another, and SwiftUI keeps this view rather than making a
        // new one, so an unkeyed task would leave the first item showing.
        .task(id: itemId) {
            if loadedId != itemId { resetForNewItem() }
            await load()
        }
        .reloadWhenPlaybackEnds { await load() }
        .reloadWhenItemsChange {
            // Deleted from the server: there is nothing left to show.
            if app.deletedFromServer.contains(itemId) { dismiss(); return }
            await load()
        }
        #if !os(macOS)
        // A tap that changed something gets a tick in the hand. A Mac has no
        // hand to tick; the toggle in the toolbar changes state and that is
        // the whole of the feedback.
        .sensoryFeedback(trigger: item?.userData.isFavorite) { was, now in
            guard let was, let now, was != now else { return nil }
            return now ? .success : .impact(weight: .light)
        }
        .sensoryFeedback(trigger: item?.userData.played) { was, now in
            guard let was, let now, was != now else { return nil }
            return .impact(weight: .light)
        }
        #endif
        #if os(macOS)
        // An alert, with the rungs that would fit as its buttons: the first
        // of them is the default, Escape cancels. See `SpaceAlert`.
        .spaceAlert($spacePrompt) { prompt, chosen in
            queue(prompt, quality: chosen)
        }
        #elseif !os(tvOS)
        .sheet(item: $spacePrompt) { prompt in
            SpacePromptView(prompt: prompt) { chosen in
                spacePrompt = nil
                guard let chosen else { return }
                queue(prompt, quality: chosen)
            }
            // Half a screen is what a paragraph and a few buttons need; a
            // full-height sheet left them floating in the middle of it.
            .presentationDetents([.medium, .large])
        }
        #else
        .confirmationDialog(
            "Play at",
            isPresented: Binding(
                get: { qualityChoice != nil },
                set: { if !$0 { qualityChoice = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = qualityChoice {
                qualityMenu(target)
            }
            Button("Cancel", role: .cancel) { qualityChoice = nil }
                .accessibilityIdentifier(TestID.Detail.qualityCancel)
        }
        .confirmationDialog(
            "Play version",
            isPresented: Binding(
                get: { versionChoice != nil },
                set: { if !$0 { versionChoice = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = versionChoice {
                versionMenu(target)
            }
            Button("Cancel", role: .cancel) { versionChoice = nil }
                .accessibilityIdentifier(TestID.Detail.versionCancel)
        }
        #endif
    }

    @ViewBuilder
    private func detailStack(_ item: BaseItem) -> some View {
        #if os(tvOS)
        // The artwork edge to edge and up to the top of the screen; its title
        // kept inside the title-safe area by `sideInsets`, and everything under
        // it inset by the same amount — where it sat when the whole page was.
        VStack(alignment: .leading, spacing: 26) {
            HeroHeader(item: item, style: .detail, topBleed: titleSafe.top,
                       sideInsets: EdgeInsets(top: 0, leading: titleSafe.leading,
                                              bottom: 0, trailing: titleSafe.trailing))
                .id(Self.topAnchor)
                .testAnchor(TestID.Detail.hero)
            VStack(alignment: .leading, spacing: 26) {
                details(item)
                bodySections(item)
            }
            .padding(.leading, titleSafe.leading)
            .padding(.trailing, titleSafe.trailing)
            .padding(.bottom, titleSafe.bottom)
        }
        #else
        LazyVStack(alignment: .leading, spacing: 26) { sections(item) }
            #if os(iOS)
            // Behind the stack rather than above it: as a sibling in the
            // scroll view the zero-height probe still took the scroll view's
            // default stack spacing under it, and that was a strip of bare
            // page between the bar and the artwork.
            .background(alignment: .top) { scrollProbe }
            #endif
        #endif
    }

    @ViewBuilder
    private func sections(_ item: BaseItem) -> some View {
        headerSections(item)
        bodySections(item)
    }

    /// Where a page that has nothing on it yet starts: below an iPad's
    /// floating bar, and at the top everywhere else.
    private var skeletonInset: CGFloat {
        #if os(iOS) || os(macOS)
        padContentInset
        #else
        0
        #endif
    }

    /// The artwork and what the title is: the top of the page, and the top
    /// half of a half-folded one.
    @ViewBuilder
    private func headerSections(_ item: BaseItem) -> some View {
        #if os(iOS)
        if Metrics.phoneLayout {
            HeroHeader(item: item, style: .detail,
                       topBleed: PhoneHeroBar.bleed(topInset: padTopInset))
                .id(Self.topAnchor)
                .testAnchor(TestID.Detail.hero)
            details(item)
        } else {
            padHeader(item)
                .id(Self.topAnchor)
                .testAnchor(TestID.Detail.hero)
        }
        #elseif os(macOS)
        // The iPad's header: the poster beside the facts on a wash of the
        // backdrop, under the toolbar.
        padHeader(item)
            .id(Self.topAnchor)
            .testAnchor(TestID.Detail.hero)
        #else
        HeroHeader(item: item, style: .detail)
            .id(Self.topAnchor)
            .testAnchor(TestID.Detail.hero)
        details(item)
        #endif
    }

    /// The lists under it.
    @ViewBuilder
    private func bodySections(_ item: BaseItem) -> some View {
        // A show is its seasons, and a season is its episodes. The two lists
        // never appear on the same page: mixing them is what made "which season
        // am I looking at" a question. An iPad has the room to answer it
        // instead — the seasons are a switch over the one list, and the
        // switch says which. See `padEpisodeSection`.
        #if os(iOS)
        if Metrics.phoneLayout {
            if item.isSeries { seasonsSection }
            if item.isSeason { episodesSection }
        } else if item.isSeries || item.isSeason {
            padEpisodeSection(item)
        }
        #elseif os(macOS)
        if item.isSeries || item.isSeason {
            padEpisodeSection(item)
        }
        #else
        if item.isSeries { seasonsSection }
        if item.isSeason { episodesSection }
        #endif
        // What Seerr adds, where one is connected: seasons or films this
        // title has that the library doesn't.
        SeerrItemHooks(item: item)
        castSection(item)
        MediaShelf(title: "More Like This", items: similar) { app.push(.item($0.Id)) }
            .testAnchor(TestID.Detail.moreLikeThis)
        // And from Seerr, what is like it but not here yet.
        SeerrLikeThisHook(item: item)
    }

    private static let scrollSpace = "itemDetailScroll"
    /// The hero, which is where the page starts.
    private static let topAnchor = "itemDetailTop"

    #if os(iOS)
    /// Reports how far the page has been scrolled, which is the only thing the
    /// navigation bar needs to know: whether the artwork is still behind it.
    private var scrollProbe: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: DetailScrollKey.self,
                value: geo.frame(in: .named(Self.scrollSpace)).minY
            )
        }
        .frame(height: 0)
    }
    #endif

    /// A season's own name is "Season 2", which says nothing in a navigation
    /// bar. The show goes there and the season stays as the page's heading, so
    /// the bar reads as the level above — which is what it is.
    private var navigationTitle: String {
        guard let item else { return "" }
        if item.isSeason, let series = item.SeriesName, !series.isEmpty { return series }
        return item.title
    }

    // MARK: - Details block

    @ViewBuilder
    private func details(_ item: BaseItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // The page's heading. An episode's own name, a season's number, and
            // — since the hero above may be showing nothing but a wordmark, or
            // a backdrop the studio never made one for — a show's name too. A
            // film is the one thing that doesn't get it: its hero is its title
            // and its poster, and there is no level below it to name.
            if showsHeading(item) {
                VStack(alignment: .leading, spacing: 4) {
                    // The way up, above the name of where you are — the levels
                    // read downwards, and this is the level above whatever the
                    // line under it says. Tight against the title rather than a
                    // stack step away, because the two are one heading.
                    #if !os(tvOS)
                    AncestorTrail(item: item)
                        .testAnchor(TestID.Detail.ancestors)
                    #endif
                    Text(item.title)
                        .font(.titleHeading)
                        .foregroundStyle(Theme.text)
                        .accessibilityIdentifier(TestID.Detail.title)
                }
            }
            if let tagline = item.Taglines?.first, !tagline.isEmpty {
                Text(tagline)
                    .font(.subheadline.italic())
                    .foregroundStyle(Theme.textDim)
                    .macSelectable()
                    .accessibilityIdentifier(TestID.Detail.tagline)
            }
            FactsLine(item: item)
                .macSelectable()
                .testAnchor(TestID.Detail.facts)

            // Which episode Play would start, where that isn't this page's own
            // item — a show plays whatever is next, a season the first thing in
            // it you haven't seen. Spelled out on a line of its own: the button
            // used to carry it as "Play S02E04", which is both a filename and
            // the longest label in the row.
            if let target = playable(for: item), target.Id != item.Id, target.isEpisode {
                upNextLine(target)
                    .lineLimit(2)
                    .accessibilityIdentifier(TestID.Detail.upNext)
            }

            // Where you got to — in whatever Play would actually start, which on
            // a show or a season is an episode rather than this page's own item.
            // This used to be drawn over the artwork, beside a second Resume
            // button and a "Details" button pointing at this very page; the
            // artwork is artwork now, and the one thing saying what pressing
            // Play will do sits where the Play button is.
            if let target = playable(for: item), let progress = target.progressFraction {
                resumeLine(progress, of: target)
                    .testAnchor(TestID.Detail.resumeProgress)
            }

            actionRow(item)
                .testAnchor(TestID.Detail.actions)

            MediaSummaryLine(item: item)
                .testAnchor(TestID.Detail.sourceInfo)

            if let overview = item.Overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .foregroundStyle(Theme.textBody)
                    .fixedSize(horizontal: false, vertical: true)
                    .macSelectable()
                    .accessibilityIdentifier(TestID.Detail.overview)
            }

            // Genres, the studios and the description of the file were three
            // caption lines in the same grey, one under the other, with nothing
            // saying which was which — "Action · Drama" and "Warner Bros." read
            // as the same kind of fact. Genres are chips because that is what
            // they are, and the studios get a word for themselves.
            if let genres = item.Genres, !genres.isEmpty {
                #if os(macOS)
                // One line of secondary text, the way the TV app lists them.
                // There is no library route that filters by genre, so they
                // are reading matter rather than links.
                Text(genres.prefix(6).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .macSelectable()
                    .accessibilityIdentifier(TestID.Detail.genres)
                #else
                WrappingRow(spacing: 8, rowSpacing: 8) {
                    ForEach(genres.prefix(6), id: \.self) { genre in
                        MetaChip(text: genre)
                    }
                }
                .testAnchor(TestID.Detail.genres)
                #endif
            }
            if let studios = item.Studios?.compactMap(\.Name).filter({ !$0.isEmpty }), !studios.isEmpty {
                Label(studios.joined(separator: " · "), systemImage: "building.2")
                    .font(.caption)
                    .foregroundStyle(Theme.textDim)
                    .macSelectable()
                    .accessibilityIdentifier(TestID.Detail.studios)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.gutter)
    }

    #if os(iOS) || os(macOS)
    // MARK: - iPad and Mac header

    /// An iPad's and a Mac's top of page: the poster beside the facts, on a
    /// wash of the backdrop's own colour, under the bar that floats over it
    /// — an iPad's own, the Mac's window toolbar. The phone's hero band and
    /// the block under it, folded into one.
    private func padHeader(_ item: BaseItem) -> some View {
        // Two columns want the room for both: an iPad mini held upright
        // beside the sidebar has about 480 points, and the facts column
        // was 160 of them. Narrower than this, the poster stands beside
        // the title and the facts only, and the rest runs under both.
        let wide = padHeaderWidth == 0 || padHeaderWidth >= 720
        return Group {
            if wide {
                HStack(alignment: .top, spacing: 32) {
                    padArtwork(item, compact: false)
                    VStack(alignment: .leading, spacing: 14) {
                        padTitleBlock(item, compact: false)
                        padFacts(item)
                        padBody(item)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 20) {
                        padArtwork(item, compact: true)
                        VStack(alignment: .leading, spacing: 10) {
                            padTitleBlock(item, compact: true)
                            padFacts(item)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    padBody(item)
                }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, padContentInset + 20)
        .padding(.bottom, 8)
        .background(alignment: .top) { padAmbient(item) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { padHeaderWidth = $0 }
    }

    @ViewBuilder
    private func padTitleBlock(_ item: BaseItem, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if item.isEpisode || item.isSeason {
                AncestorTrail(item: item)
                    .testAnchor(TestID.Detail.ancestors)
            }
            Text(item.title)
                .font(.system(size: compact ? 30 : 40, weight: .bold))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier(TestID.Detail.title)
        }
    }

    /// The short facts: the tagline, the year and runtime and rating, the
    /// genres.
    @ViewBuilder
    private func padFacts(_ item: BaseItem) -> some View {
        if let tagline = item.Taglines?.first, !tagline.isEmpty {
            Text(tagline)
                .font(.callout.italic())
                .foregroundStyle(Theme.textDim)
                .macSelectable()
                .accessibilityIdentifier(TestID.Detail.tagline)
        }
        FactsLine(item: item)
            .macSelectable()
            .testAnchor(TestID.Detail.facts)
        if let genres = item.Genres, !genres.isEmpty {
            #if os(macOS)
            // One line of secondary text, the way the TV app lists them:
            // on a Mac a row of capsules reads as web tags.
            Text(genres.prefix(6).joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .macSelectable()
                .accessibilityIdentifier(TestID.Detail.genres)
            #else
            WrappingRow(spacing: 8, rowSpacing: 8) {
                ForEach(genres.prefix(6), id: \.self) { genre in
                    MetaChip(text: genre)
                }
            }
            .testAnchor(TestID.Detail.genres)
            #endif
        }
    }

    /// The overview, what Play will start, the actions, and the file.
    @ViewBuilder
    private func padBody(_ item: BaseItem) -> some View {
        if let overview = item.Overview, !overview.isEmpty {
            #if os(macOS)
            // Whole, and the pointer can select it: a window scrolls, and
            // a tap that unfolds text would fight the selection.
            Text(overview)
                .font(.body)
                .foregroundStyle(Theme.textBody)
                .frame(maxWidth: 680, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .macSelectable()
                .accessibilityIdentifier(TestID.Detail.overview)
            #else
            // Four lines, and the rest on a tap: a page's worth of synopsis
            // above the episodes pushed them off the screen.
            Text(overview)
                .font(.body)
                .foregroundStyle(Theme.textBody)
                .lineLimit(padOverviewExpanded ? nil : 4)
                .frame(maxWidth: 680, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) { padOverviewExpanded.toggle() }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(padOverviewExpanded ? "Folds the overview" : "Unfolds the overview")
                .accessibilityIdentifier(TestID.Detail.overview)
            #endif
        }
        if let target = playable(for: item), target.Id != item.Id, target.isEpisode {
            upNextLine(target)
                .lineLimit(2)
                .accessibilityIdentifier(TestID.Detail.upNext)
        }

        padActions(item)
            .padding(.top, 4)
            .testAnchor(TestID.Detail.actions)

        MediaSummaryLine(item: item)
            .fixedSize(horizontal: false, vertical: true)
            .macSelectable()
            .testAnchor(TestID.Detail.sourceInfo)
        if let studios = item.Studios?.compactMap(\.Name).filter({ !$0.isEmpty }), !studios.isEmpty {
            Label(studios.joined(separator: " · "), systemImage: "building.2")
                .font(.caption)
                .foregroundStyle(Theme.textDim)
                .macSelectable()
                .accessibilityIdentifier(TestID.Detail.studios)
        }
    }

    /// The poster, or a still for an episode, standing a little off the page.
    @ViewBuilder
    private func padArtwork(_ item: BaseItem, compact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 12 : 16, style: .continuous)
        Group {
            if item.isEpisode {
                RemoteImage(url: Artwork.still(for: item, width: 800), blurHash: Artwork.hash(item))
                    .frame(width: compact ? 224 : 320, height: compact ? 126 : 180)
            } else {
                RemoteImage(url: Artwork.poster(for: item, width: 600), blurHash: Artwork.hash(item))
                    .frame(width: compact ? 150 : 232, height: compact ? 225 : 348)
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
        .testAnchor(TestID.Detail.artwork)
    }

    /// The backdrop as a wash under the header: blurred until it is colour
    /// rather than a picture, dimmed, and gone by the foot of the header.
    /// A small picture blurred wide costs little and looks the same.
    private func padAmbient(_ item: BaseItem) -> some View {
        RemoteImage(
            url: Artwork.url(item, type: "Backdrop", width: 400) ?? Artwork.url(item, type: "Primary", width: 400),
            blurHash: Artwork.hash(item, type: "Backdrop") ?? Artwork.hash(item)
        )
        .scaleEffect(1.3)
        .blur(radius: 60)
        .saturation(0.9)
        .opacity(0.45)
        .overlay(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: Theme.background.opacity(0.4), location: 0.55),
                    .init(color: Theme.background, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
        .clipped()
        .ignoresSafeArea(.container, edges: [.top, .horizontal])
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// One prominent button for the thing the page is for, and the rest as
    /// discs with their words beneath — see `IconDiscLabelStyle`.
    private func padActions(_ item: BaseItem) -> some View {
        let playable = playable(for: item)
        return WrappingRow(spacing: 18, rowSpacing: 12, levelTops: true) {
            if let playable {
                VStack(spacing: 6) {
                    Button {
                        Task { await player.play(item: playable) }
                    } label: {
                        Label(playLabel(playable), systemImage: "play.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .frame(height: 48)
                            .background(Theme.accentStrong, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("\(playLabel(playable)) (⌘↩)")
                    .accessibilityIdentifier(TestID.Detail.play)
                    if let progress = playable.progressFraction {
                        Text(remainingText(progress, of: playable))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.textDim)
                            .accessibilityIdentifier(TestID.Detail.remaining)
                    }
                }
            }

            Button {
                Task { await toggleFavourite(item) }
            } label: {
                Label(
                    item.userData.isFavorite ? "Favorited" : "Favorite",
                    systemImage: item.userData.isFavorite ? "star.fill" : "star"
                )
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: item.userData.isFavorite)
            }
            .labelStyle(IconDiscLabelStyle(tint: item.userData.isFavorite ? Theme.warn : nil, showsTitle: false))
            .buttonStyle(.plain)
            .help(item.userData.isFavorite ? "Remove from Favorites (⌘D)" : "Add to Favorites (⌘D)")
            .accessibilityIdentifier(TestID.Detail.favorite)

            // A show is marked a season at a time — see `ItemMenuActions.isWatched`.
            if !item.isSeries {
                Button {
                    Task { await toggleWatched(item) }
                } label: {
                    Label(
                        item.userData.played ? "Watched" : "Mark watched",
                        systemImage: item.userData.played ? "checkmark.circle.fill" : "checkmark.circle"
                    )
                    .contentTransition(.symbolEffect(.replace))
                }
                .labelStyle(IconDiscLabelStyle(tint: item.userData.played ? Theme.accent : nil))
                .buttonStyle(.plain)
                .help(item.userData.played ? "Mark as Unwatched (⇧⌘U)" : "Mark as Watched (⇧⌘U)")
                .accessibilityIdentifier(TestID.Detail.watched)
            } else {
                // A show is put on Next Up rather than marked watched — see
                // `JellyfinClient.addToNextUp`.
                Button {
                    NextUpAdding.ask(item, app: app)
                } label: {
                    Label("Add to Next Up", systemImage: "text.badge.plus")
                }
                .labelStyle(IconDiscLabelStyle(showsTitle: false))
                .buttonStyle(.plain)
                .help("Add to Next Up")
                .accessibilityIdentifier(TestID.Detail.addToNextUp)
            }

            downloadMenu(item)
                .labelStyle(IconDiscLabelStyle())
                .discMenuStyle()
                .help("Download")

            if Trailers.has(item) {
                Button {
                    Task { await playTrailer(item) }
                } label: {
                    Label("Trailer", systemImage: "film")
                }
                .labelStyle(IconDiscLabelStyle())
                .buttonStyle(.plain)
                .help("Play Trailer")
                .accessibilityIdentifier(TestID.Detail.trailer)
            }

            serverDeleteButton(item)
                .labelStyle(IconDiscLabelStyle(showsTitle: false))
                .buttonStyle(.plain)
                .help("Delete from Server…")

            if let playable {
                Menu {
                    qualityMenu(playable)
                } label: {
                    Label("Quality", systemImage: "slider.horizontal.3")
                }
                .labelStyle(IconDiscLabelStyle(showsTitle: false))
                .discMenuStyle()
                .help("Play at a set quality")
                .accessibilityIdentifier(TestID.Detail.quality)
            }
        }
    }

    // MARK: - iPad and Mac episodes

    /// The episodes, two across where the page is wide enough, under a
    /// switch between the seasons on a show's page. A season's own page
    /// has no switch: it is one season by definition. On the Mac the rows
    /// are the list a pointer wants — see `MacEpisodeList` — under the same
    /// switch.
    @ViewBuilder
    private func padEpisodeSection(_ item: BaseItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Text("Episodes")
                    .font(.sectionHeading)
                    .foregroundStyle(Theme.text)
                    #if os(macOS)
                    // Where the page scrolls to for an arrival — see `scroll`.
                    .id(Self.episodesAnchor)
                    #endif
                if item.isSeries, !seasons.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(seasons) { season in
                                padSeasonChip(season)
                            }
                        }
                    }
                    .testAnchor(TestID.Detail.seasonPicker)
                }
                Spacer(minLength: 8)
                if !episodes.isEmpty {
                    Text(padEpisodeSummary)
                        .font(.footnote)
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Detail.episodeSummary)
                }
            }
            if episodes.isEmpty {
                if padEpisodesLoading || isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .accessibilityIdentifier(TestID.Detail.episodesLoading)
                } else {
                    Text("Nothing in this season yet.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier(TestID.Detail.episodesEmpty)
                }
            } else {
                #if os(macOS)
                MacEpisodeList(episodes: episodes, selection: $episodeSelection) { episode in
                    Task { await player.play(item: episode) }
                } onOpen: { episode in
                    app.push(.item(episode.Id))
                } onMarkWatched: { ids, played in
                    Task { await markWatched(ids, played: played) }
                }
                #else
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 420), spacing: 32, alignment: .top)],
                    alignment: .leading,
                    spacing: 20
                ) {
                    ForEach(episodes) { episode in
                        EpisodeRow(episode: episode, isHighlighted: episodeHighlight == episode.Id) {
                            Task { await player.play(item: episode) }
                        } onOpen: {
                            app.push(.item(episode.Id))
                        }
                        // Named so the arrival can scroll to it — see `scroll`.
                        .id(episode.Id)
                    }
                }
                #endif
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .testAnchor(TestID.Detail.episodes)
    }

    /// One season on the switch. A press-and-hold has the season's own menu,
    /// its page included, since the poster that used to open it is gone.
    private func padSeasonChip(_ season: BaseItem) -> some View {
        let selected = season.Id == padSeasonId
        return Button {
            selectPadSeason(season.Id)
        } label: {
            Text(season.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Theme.text : Theme.textBody)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background {
                    if selected { Capsule().fill(Theme.text.opacity(0.1)) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(TestID.Detail.season(season.Id))
        .itemContextMenu(season, allowsOpen: true)
        .help(season.title)
    }

    private var padEpisodeSummary: String {
        let watched = episodes.filter(\.userData.played).count
        var text = "\(episodes.count) episode\(episodes.count == 1 ? "" : "s")"
        if watched > 0 { text += " · \(watched) watched" }
        return text
    }

    /// The season the switch opens on: the one already chosen if the show
    /// still has it, else the one Next Up is in, else the first.
    private func loadPadSeason(preferring seasonId: String?) async {
        let kept = padSeasonId.flatMap { id in seasons.contains { $0.Id == id } ? id : nil }
        guard let chosen = kept
            ?? seasons.first(where: { $0.Id == seasonId })?.Id
            ?? seasons.first?.Id
        else { return }
        padSeasonId = chosen
        padEpisodesLoading = true
        await loadEpisodes(seriesId: itemId, seasonId: chosen)
        padEpisodesLoading = false
    }

    private func selectPadSeason(_ id: String) {
        guard id != padSeasonId else { return }
        padSeasonId = id
        episodes = []
        #if os(macOS)
        episodeSelection = []
        #endif
        padEpisodesLoading = true
        Task {
            await loadEpisodes(seriesId: itemId, seasonId: id)
            padEpisodesLoading = false
        }
    }
    #endif

    /// Whether the page repeats its own name under the artwork. An episode's
    /// own name, a season's number, and — since the hero above may be showing
    /// nothing but a wordmark — a show's name too. A film doesn't: its hero is
    /// its title. On the Mac a season doesn't either, because the window's
    /// title and subtitle already say "The Bear — Season 2" and a third copy
    /// under the artwork is the duplicate the review objected to.
    private func showsHeading(_ item: BaseItem) -> Bool {
        #if os(macOS)
        if item.isSeason, let series = item.SeriesName, !series.isEmpty { return false }
        #endif
        return item.isEpisode || item.isSeason || item.isSeries
    }

    /// How far through this one is, in the page's own colours — the hero's bar
    /// was white-on-artwork and this one sits on the page.
    private func resumeLine(_ progress: Double, of item: BaseItem) -> some View {
        HStack(spacing: 10) {
            #if os(macOS)
            // The system's bar, at the system's height.
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .frame(width: 168)
            #else
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.border)
                GeometryReader { geo in
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: max(4, geo.size.width * progress))
                }
            }
            #if os(tvOS)
            // The size of Home's bar on the hero: a phone's 168 × 4 was a
            // hairline from across the room.
            .frame(width: 320, height: 8)
            #else
            .frame(width: 168, height: 4)
            #endif
            #endif

            Text(remainingText(progress, of: item))
                #if os(tvOS)
                .font(.callout.weight(.medium))
                #else
                .font(.caption.weight(.medium))
                #endif
                .foregroundStyle(Theme.textDim)
                .macSelectable()
                .accessibilityIdentifier(TestID.Detail.remaining)
        }
    }

    private func remainingText(_ progress: Double, of item: BaseItem) -> String {
        let total = item.runtimeSeconds
        guard total > 0 else { return "" }
        let left = total * (1 - progress)
        return "\(Format.ticks(Int64(left * 10_000_000))) left"
    }

    /// The actions, laid out so a label never has to shrink to fit.
    ///
    /// A phone cannot hold five spelled-out buttons on one line, and squeezing
    /// them is what turned "Mark watched" into two crushed lines. There, only
    /// the three that get pressed keep a place of their own and the rest move
    /// into an overflow menu; anywhere wider they all stay on show, wrapping
    /// onto a second line if the window is narrowed.
    @ViewBuilder
    private func actionRow(_ item: BaseItem) -> some View {
        #if os(macOS)
        // Two buttons at most, so nothing ever wraps: Play, as a split button
        // whose menu holds the quality rungs, and the trailer. Favorite,
        // Watched and Download live in the toolbar — see `toolbarActions`.
        HStack(spacing: 10) {
            if let playable = playable(for: item) {
                Menu {
                    Section("Play At") {
                        qualityMenu(playable)
                    }
                } label: {
                    Label(playLabel(playable), systemImage: "play.fill")
                } primaryAction: {
                    Task { await player.play(item: playable) }
                }
                .menuStyle(.button)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help("\(playLabel(playable)) (⌘↩)")
                .accessibilityIdentifier(TestID.Detail.play)
            }
            if Trailers.has(item) {
                Button {
                    Task { await playTrailer(item) }
                } label: {
                    Label("Play Trailer", systemImage: "film")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .help("Play Trailer")
                .accessibilityIdentifier(TestID.Detail.trailer)
            }
        }
        #else
        Group {
            if isCompact {
                // A plain row, not `WrappingRow`: the compact row never holds
                // more than four icon-sized buttons, which is never going to
                // wrap on any iPhone width. It matters here because it isn't
                // just tidiness — a `Menu` inside the custom `Layout` opened
                // its pull-down anchored to the row's first button rather
                // than the one actually pressed, so the "More" menu floated
                // up over the title no matter which item it belonged to. A
                // stock `HStack` doesn't confuse UIKit's popover geometry the
                // way the custom layout did.
                HStack(spacing: 10) {
                    compactActions(item, playable: playable(for: item))
                }
                // A line each, whatever the text size. Squeezed at the larger
                // sizes, a label broke inside a word — "Re-/sume", "Downl/oad"
                // — for want of a space to break at; shrinking it a little is
                // the lesser evil, and at the largest sizes the download
                // button gives up its word altogether (see `compactActions`).
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            } else {
                WrappingRow(spacing: 10, rowSpacing: 10) {
                    actionButtons(item, playable: playable(for: item))
                }
            }
        }
        // On a television this row is the first thing on the page the selector
        // can hold, and it sits well below the artwork above it — see
        // `focusRegion`. As wide as the page, not as its buttons: a region is
        // its frame, and a row four buttons long left everything to the right
        // of them — the later seasons, most of the cast — with nothing above
        // it to go up to.
        #if os(tvOS)
        .frame(maxWidth: .infinity, alignment: .leading)
        #endif
        .focusRegion()
        #endif
    }

    /// What Play starts. A series plays whatever the server says is next; a
    /// season plays the first episode of its own that hasn't been watched,
    /// since the season page is where you land when you have decided *which*
    /// season to carry on with; anything else plays itself.
    private func playable(for item: BaseItem) -> BaseItem? {
        if item.isSeries { return nextUp }
        if item.isSeason {
            return episodes.first { !$0.userData.played } ?? episodes.first
        }
        return item
    }

    /// "Delete from Server…" on the title's own page, as in its press-and-hold
    /// menu: there when the server or Seerr might allow it, and the question
    /// of which way is asked once it is pressed. See `ServerDeleting`.
    @ViewBuilder
    private func serverDeleteButton(_ item: BaseItem) -> some View {
        if ServerDeleting.mightDelete(item, seerr: SeerrClient.shared) {
            Button(role: .destructive) {
                Task { await ServerDeleting.ask(item, client: client, seerr: SeerrClient.shared, app: app) }
            } label: {
                Label("Delete from Server…", systemImage: "trash")
            }
            .accessibilityIdentifier(TestID.Detail.deleteFromServer)
        }
    }

    #if !os(macOS)
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var isCompact: Bool { sizeClass == .compact }
    #else
    private var isCompact: Bool { false }
    #endif

    @ViewBuilder
    private func playButton(_ playable: BaseItem) -> some View {
        Button {
            Task { await player.play(item: playable) }
        } label: {
            Label(playLabel(playable), systemImage: "play.fill")
        }
        .appButtonStyle(prominent: true)
        .accessibilityIdentifier(TestID.Detail.play)
        #if os(tvOS)
        .focused($focus, equals: .play)
        #endif
    }
    #endif

    @ViewBuilder
    private func qualityMenu(_ playable: BaseItem) -> some View {
        // The rungs below the original are the server converting video: greyed
        // out, under the words, while it won't for this account.
        TranscodeGatedChoices(choices: Quality.choices(for: playable.MediaSources?.first),
                              converts: { $0.maxBitrate != nil },
                              lineId: TestID.Transcode.detailPlay) { choice in
            Button(choice.label) {
                Task {
                    await player.play(
                        item: playable,
                        options: StreamOptions(maxBitrate: choice.maxBitrate, bitrateIsChosen: true)
                    )
                }
            }
            .accessibilityIdentifier(TestID.Detail.qualityOption(choice.maxBitrate))
        }
        #if !os(tvOS)
        // A title with several files offers each. The television has its
        // own button for this — see `actionButtons`.
        if playable.versions.count > 1 {
            Section("Version") {
                versionMenu(playable)
            }
        }
        #endif
    }

    /// One button per version of a title, each playing that one: the
    /// version is the media source asked for (`StreamOptions.mediaSourceId`).
    @ViewBuilder
    private func versionMenu(_ playable: BaseItem) -> some View {
        ForEach(playable.versions, id: \.Id) { version in
            Button(version.versionLabel) {
                Task {
                    await player.play(item: playable, options: StreamOptions(mediaSourceId: version.Id))
                }
            }
            .accessibilityIdentifier(TestID.Detail.versionOption(version.Id ?? ""))
        }
    }

    // The row of buttons the phone and the television draw. The Mac's
    // are in `actionRow` and `toolbarActions`.
    #if !os(macOS)
    @ViewBuilder
    private func actionButtons(_ item: BaseItem, playable: BaseItem?) -> some View {
        if let playable {
            playButton(playable)

            #if os(tvOS)
            // A `Menu` on a television is the system's own control, and it
            // brings the system's own colours with it — the same reason the
            // buttons around it are drawn by hand. A button that opens a dialog
            // is the same two presses and looks like the rest of the row.
            Button {
                qualityChoice = playable
            } label: {
                Label("Quality", systemImage: "slider.horizontal.3")
                    .labelStyle(SymbolOnlyLabelStyle())
            }
            .appButtonStyle()
            .focused($focus, equals: .quality)
            .accessibilityIdentifier(TestID.Detail.quality)

            // A title with several files: which one plays. Its own button,
            // as Quality is, since a dialog holding both would be a long one.
            if playable.versions.count > 1 {
                Button {
                    versionChoice = playable
                } label: {
                    Label("Version", systemImage: "square.stack")
                }
                .appButtonStyle()
                .accessibilityIdentifier(TestID.Detail.version)
            }
            #else
            Menu {
                qualityMenu(playable)
            } label: {
                Label("Quality", systemImage: "slider.horizontal.3")
                    .labelStyle(SymbolOnlyLabelStyle())
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier(TestID.Detail.quality)
            #endif
        }

        Button {
            Task { await toggleFavourite(item) }
        } label: {
            Label(
                item.userData.isFavorite ? "Favorited" : "Favorite",
                systemImage: item.userData.isFavorite ? "star.fill" : "star"
            )
            .labelStyle(SymbolOnlyLabelStyle())
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: item.userData.isFavorite)
        }
        .appButtonStyle(highlight: item.userData.isFavorite ? Theme.warn : nil)
        .accessibilityIdentifier(TestID.Detail.favorite)
        #if os(tvOS)
        .focused($focus, equals: .favorite)
        #endif

        if !item.isSeries {
            Button {
                Task { await toggleWatched(item) }
            } label: {
                Label(
                    item.userData.played ? "Watched" : "Mark watched",
                    systemImage: item.userData.played ? "checkmark.circle.fill" : "checkmark.circle"
                )
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: item.userData.played)
            }
            .appButtonStyle()
            .accessibilityIdentifier(TestID.Detail.watched)
            #if os(tvOS)
            .focused($focus, equals: .watched)
            #endif
        }

        // A show is put on Next Up rather than marked watched — see
        // `JellyfinClient.addToNextUp`.
        if item.isSeries {
            Button {
                NextUpAdding.ask(item, app: app)
            } label: {
                Label("Add to Next Up", systemImage: "text.badge.plus")
                    .labelStyle(SymbolOnlyLabelStyle())
            }
            .appButtonStyle()
            .accessibilityIdentifier(TestID.Detail.addToNextUp)
        }

        if Trailers.has(item) {
            Button {
                Task { await playTrailer(item) }
            } label: {
                Label("Trailer", systemImage: "film")
            }
            .appButtonStyle()
            .accessibilityIdentifier(TestID.Detail.trailer)
            #if os(tvOS)
            .focused($focus, equals: .trailer)
            #endif
        }

        #if !os(tvOS)
        downloadMenu(item)
            .buttonStyle(.bordered)
        #endif

        serverDeleteButton(item)
            .labelStyle(SymbolOnlyLabelStyle())
            .appButtonStyle()
    }

    /// Phone-width actions: play, favourite, download, and everything else
    /// behind one glyph.
    @ViewBuilder
    private func compactActions(_ item: BaseItem, playable: BaseItem?) -> some View {
        if let playable {
            playButton(playable)
        }

        Button {
            Task { await toggleFavourite(item) }
        } label: {
            Label(
                item.userData.isFavorite ? "Favorited" : "Favorite",
                systemImage: item.userData.isFavorite ? "star.fill" : "star"
            )
            .labelStyle(.iconOnly)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: item.userData.isFavorite)
        }
        .appButtonStyle(highlight: item.userData.isFavorite ? Theme.warn : nil)
        .accessibilityIdentifier(TestID.Detail.favorite)

        #if !os(tvOS)
        // Its word only while there is room for it. From the second size up
        // from the default, "Resume" and "Download" between them no longer fit
        // a phone's width beside two glyphs, and the glyph alone is the one
        // the system's own media apps use for this.
        if dynamicTypeSize >= .xxLarge {
            downloadMenu(item)
                .buttonStyle(.bordered)
                .labelStyle(.iconOnly)
        } else {
            downloadMenu(item)
                .buttonStyle(.bordered)
        }
        #endif

        // Never empty: a show always has Add to Next Up behind it, and
        // anything else can be marked watched.
        Menu {
            if Trailers.has(item) {
                Button {
                    Task { await playTrailer(item) }
                } label: {
                    Label("Watch trailer", systemImage: "film")
                }
                .accessibilityIdentifier(TestID.Detail.trailer)
            }
            if let playable {
                Menu {
                    qualityMenu(playable)
                } label: {
                    Label("Play at a set quality", systemImage: "slider.horizontal.3")
                }
                .accessibilityIdentifier(TestID.Detail.quality)
            }
            if !item.isSeries {
                Button {
                    Task { await toggleWatched(item) }
                } label: {
                    Label(
                        item.userData.played ? "Mark unwatched" : "Mark watched",
                        systemImage: item.userData.played ? "arrow.uturn.backward.circle" : "checkmark.circle"
                    )
                }
                .accessibilityIdentifier(TestID.Detail.watched)
            } else {
                Button {
                    NextUpAdding.ask(item, app: app)
                } label: {
                    Label("Add to Next Up", systemImage: "text.badge.plus")
                }
                .accessibilityIdentifier(TestID.Detail.addToNextUp)
            }
            if ServerDeleting.mightDelete(item, seerr: SeerrClient.shared) {
                Divider()
                serverDeleteButton(item)
            }
        } label: {
            // Sized by a star it doesn't show. A button is as tall as its
            // glyph, and an ellipsis is three dots on the baseline — a
            // third the height of the star and the arrow beside it — so
            // this was visibly the runt of the row.
            Label {
                Text("More")
            } icon: {
                Image(systemName: "star")
                    .hidden()
                    .overlay { Image(systemName: "ellipsis") }
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier(TestID.Detail.more)
    }
    #endif

    private func playLabel(_ item: BaseItem) -> String {
        item.progressFraction != nil ? "Resume" : "Play"
    }

    /// "Up next · Season 2: Episode 4 · Fishes", or "Carry on with" where it has
    /// already been started — the line under the facts that says which episode
    /// the Play button is pointing at. Which episode and what it is called are
    /// set apart, as they are on a card: see `TitleRole`.
    private func upNextLine(_ target: BaseItem) -> Text {
        EpisodeLine.text(
            for: target,
            lead: target.progressFraction != nil ? "Carry on with" : "Up next",
            show: false,
            font: .subheadline
        )
    }

    #if !os(tvOS)
    @ViewBuilder
    private func downloadMenu(_ item: BaseItem) -> some View {
        // Read inside `WithDownloadStatus`'s body, not this page's: read here,
        // every download that started or finished redrew the whole page,
        // hero, cast and episode list, to relabel one button. The status and
        // not the record, since this menu is open while downloads run: see
        // `DownloadManager.statuses`.
        WithDownloadStatus(item: item) { status in
            downloadMenu(item, status: status)
        }
    }

    private func downloadMenu(_ item: BaseItem, status: DownloadRecord.Status?) -> some View {
        Menu {
            if item.isSeries {
                let whole = seasons.flatMap { DownloadSizes.shared.items(of: $0.Id) ?? [] }
                let wholeState = EpisodesOnDevice(whole)
                Menu {
                    episodeChoices(
                        whole, wholeState,
                        id: { TestID.Detail.downloadSeriesQuality($0.label) },
                        stopId: TestID.Detail.downloadSeriesStop
                    ) { quality, version, replacing in
                        await requestSeriesDownload(item, quality: quality, version: version, replacing: replacing)
                    }
                } label: {
                    DownloadChoiceLabel("Whole Series", size: wholeState.summary, systemImage: "square.stack.3d.down.right")
                }
                .accessibilityIdentifier(TestID.Detail.downloadSeries)
                // A season at a time is what most people actually want, and
                // going one level down to the season page to get it is a
                // detour — every season this series has is offered here.
                ForEach(seasons) { season in
                    let episodes = DownloadSizes.shared.items(of: season.Id) ?? []
                    let state = EpisodesOnDevice(episodes)
                    Menu {
                        episodeChoices(
                            episodes, state,
                            id: { TestID.Detail.downloadSeasonQuality(season.Id, $0.label) },
                            stopId: TestID.Detail.downloadSeasonStop(season.Id)
                        ) { quality, version, replacing in
                            await requestSeasonDownload(series: item, season: season, quality: quality,
                                                        version: version, replacing: replacing)
                        }
                    } label: {
                        DownloadChoiceLabel(season.title, size: state.summary, systemImage: "rectangle.stack")
                    }
                    .accessibilityIdentifier(TestID.Detail.downloadSeason(season.Id))
                }
            } else if item.isSeason {
                episodeChoices(
                    episodes, EpisodesOnDevice(episodes),
                    title: { "This Season · \($0.label)" },
                    id: { TestID.Detail.downloadQuality($0.label) },
                    stopId: TestID.Detail.downloadStop
                ) { quality, version, replacing in
                    // The server's list as it is now, where it answers: the
                    // page's may be the device's copy, hours old.
                    var list = episodes
                    if let seriesId = item.SeriesId ?? item.ParentId,
                       let fresh = await DownloadBatch.episodes(seriesId: seriesId, seasonId: item.Id), !fresh.isEmpty {
                        list = fresh
                    }
                    if replacing {
                        await requestRedownload(list, quality: quality, version: version)
                    } else {
                        await requestDownload(list, quality: quality, version: version)
                    }
                }
            } else {
                if status == .complete {
                    #if os(macOS)
                    Button {
                        // Read as it is chosen, not while the menu is open.
                        if let id = DownloadManager.shared.downloadedId(matching: item),
                           let record = DownloadManager.shared.record(for: id),
                           let url = DownloadManager.shared.mediaURL(for: record) {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }
                    .accessibilityIdentifier(TestID.Detail.downloadShowInFinder)
                    #endif
                    Button("Delete Download", role: .destructive) {
                        MenuChoice.act {
                            // Under the id it was downloaded with, which
                            // the server may since have changed.
                            DownloadManager.shared.delete(DownloadManager.shared.downloadedId(matching: item) ?? item.Id)
                            app.toast("Download deleted", tone: .ok)
                        }
                    }
                    .accessibilityIdentifier(TestID.Detail.downloadDelete)
                } else if DownloadManager.shared.transferState(of: item.Id) != nil {
                    // Back at the menu while it is on its way: forgotten, or
                    // wanted at another rung. A way to stop, first so the rungs
                    // never push it out of sight, then the rungs again under a
                    // warning that choosing one starts over.
                    Section {
                        Button(role: .destructive) {
                            MenuChoice.act {
                                DownloadManager.shared.cancel(item.Id)
                                app.toast("Download stopped", tone: .ok)
                            }
                        } label: {
                            Label("Stop Downloading", systemImage: "stop.circle")
                        }
                        .tint(.red)
                        .accessibilityIdentifier(TestID.Detail.downloadStop)
                    }
                    Section {
                        downloadVersions([item]) { items, version in
                            downloadChoices(DownloadQualities.choices(for: items.first?.MediaSources?.first)) { quality in
                                Button {
                                    MenuChoice.act { await requestRedownload([item], quality: quality, version: version) }
                                } label: {
                                    DownloadChoiceLabel(quality.label, size: sizeText(items, quality, startingOver: true))
                                }
                                .accessibilityIdentifier(TestID.Detail.downloadQuality(quality.label))
                            }
                        }
                    } header: {
                        Text(DownloadRedo.warning)
                            .accessibilityIdentifier(TestID.Detail.downloadRedoWarning)
                    }
                } else {
                    downloadVersions([item]) { items, version in
                        downloadChoices(DownloadQualities.choices(for: items.first?.MediaSources?.first)) { quality in
                            Button {
                                MenuChoice.act { await requestDownload([item], quality: quality, version: version) }
                            } label: {
                                DownloadChoiceLabel(quality.label, size: sizeText(items, quality))
                            }
                            .accessibilityIdentifier(TestID.Detail.downloadQuality(quality.label))
                        }
                    }
                }
            }
        } label: {
            #if os(macOS)
            // While a transfer runs the button is its progress, the way
            // Safari's downloads button fills up: a determinate ring in place
            // of the glyph, and the words in the tooltip.
            if status == .downloading {
                Label {
                    Text("Downloading…")
                } icon: {
                    DownloadRing(itemId: item.Id)
                }
            } else {
                Label(downloadLabel(status), systemImage: downloadSymbol(status))
            }
            #else
            if seasonOrSeriesDone(item) {
                Label("Downloaded", systemImage: "checkmark.circle.fill")
            } else {
                Label(downloadLabel(status), systemImage: downloadSymbol(status))
            }
            #endif
        }
        .accessibilityIdentifier(TestID.Detail.download)
        // A whole series, or one of its seasons, is a size worth knowing
        // before choosing it: each season's episodes, from the library copy
        // where there is one, else the server, with their files.
        // Again each time the page loads its seasons (opened, come back to
        // after playing, changed from a menu), and from the server: kept from
        // the first look, or read from the device's copy, the menu went on
        // saying "All 8 episodes are downloaded" after a ninth had arrived.
        .task(id: item.isSeries ? seasons.map(\.Id) + ["\(membersLoaded)"] : []) {
            guard item.isSeries, !client.showsOffline else { return }
            // A whole season the device's copy has not heard of yet: the
            // page takes the server's list, and this starts over with it.
            if let fresh = try? await client.seasons(seriesId: item.Id, fromServer: true),
               !fresh.isEmpty, fresh.map(\.Id) != seasons.map(\.Id) {
                guard !Task.isCancelled else { return }
                seasons = fresh
                return
            }
            for season in seasons {
                await DownloadSizes.shared.warm(season.Id, again: true) {
                    await DownloadBatch.episodes(seriesId: item.Id, seasonId: season.Id) ?? []
                }
            }
        }
    }

    /// The versions first, where there are several: see `DownloadVersionMenus`.
    private func downloadVersions<Rows: View>(
        _ items: [BaseItem], @ViewBuilder rows: @escaping ([BaseItem], DownloadVersionChoice?) -> Rows
    ) -> some View {
        DownloadVersionMenus(items: items, id: { TestID.Detail.downloadVersion($0.id) }, rows: rows)
    }

    /// A Download menu's qualities. Everything but Original is the server
    /// converting video: greyed out, under the words, while it won't.
    private func downloadChoices<Row: View>(
        _ choices: [DownloadQuality], @ViewBuilder row: @escaping (DownloadQuality) -> Row
    ) -> some View {
        TranscodeGatedChoices(choices: choices, converts: { !$0.original },
                              lineId: TestID.Transcode.detailDownload,
                              downloads: true, downloadLineId: TestID.Transcode.detailDownloadRefused, row: row)
    }

    /// What a download menu says under a choice: about what it adds.
    private func sizeText(_ items: [BaseItem], _ quality: DownloadQuality, startingOver: Bool = false) -> String? {
        DownloadSizes.text(DownloadSizes.shared.bytes(items, quality: quality, startingOver: startingOver))
    }

    /// The same for a season or a series, saying how many episodes the
    /// figure is for when some are already here: it is only theirs.
    private func sizeText(_ items: [BaseItem], _ quality: DownloadQuality, _ state: EpisodesOnDevice) -> String? {
        guard let size = sizeText(items, quality) else { return nil }
        guard state.here > 0 else { return size }
        return "\(size) for the \(state.left) not downloaded"
    }

    /// The choices for a season or a whole series. Nothing on its way: the
    /// qualities, or where they are once all are downloaded. Some on their
    /// way: a red Stop Downloading for them, first, and the qualities under a
    /// warning that choosing one starts those over. `request` is told which.
    /// Where any episode has several versions, those come first, once for
    /// all of them, each with its own qualities and sizes.
    @ViewBuilder
    private func episodeChoices(
        _ episodes: [BaseItem],
        _ state: EpisodesOnDevice,
        title: @escaping (DownloadQuality) -> String = { $0.label },
        id: @escaping (DownloadQuality) -> String,
        stopId: String,
        request: @escaping (DownloadQuality, DownloadVersionChoice?, _ replacing: Bool) async -> Void
    ) -> some View {
        if state.arriving > 0 {
            Section {
                Button(role: .destructive) {
                    MenuChoice.act { stopDownloads(episodes) }
                } label: {
                    Label("Stop Downloading", systemImage: "stop.circle")
                }
                .tint(.red)
                .accessibilityIdentifier(stopId)
                if state.nothingLeft {
                    Button {
                        app.show(.downloads)
                    } label: {
                        Label("Show in Downloads", systemImage: "arrow.down.circle")
                    }
                    .accessibilityIdentifier(TestID.Detail.downloadShowInDownloads)
                }
            }
            Section {
                downloadVersions(episodes) { episodes, version in
                    downloadChoices(DownloadQualities.all) { quality in
                        Button {
                            MenuChoice.act { await request(quality, version, true) }
                        } label: {
                            DownloadChoiceLabel(title(quality), size: sizeText(episodes, quality, startingOver: true))
                        }
                        .accessibilityIdentifier(id(quality))
                    }
                }
            } header: {
                Text(DownloadRedo.warning(episodes: state.arriving))
                    .accessibilityIdentifier(TestID.Detail.downloadRedoWarning)
            }
        } else if state.nothingLeft {
            alreadyHere(state)
        } else {
            downloadVersions(episodes) { episodes, version in
                downloadChoices(DownloadQualities.all) { quality in
                    Button {
                        MenuChoice.act { await request(quality, version, false) }
                    } label: {
                        DownloadChoiceLabel(title(quality), size: sizeText(episodes, quality, state))
                    }
                    .accessibilityIdentifier(id(quality))
                }
            }
        }
    }

    /// What a season or series menu offers once every episode is downloaded
    /// or on its way: no qualities — choosing one did nothing but say so —
    /// and a way to where they are.
    @ViewBuilder
    private func alreadyHere(_ state: EpisodesOnDevice) -> some View {
        Text(state.arriving == 0
             ? "All \(state.total) episode\(state.total == 1 ? " is" : "s are") downloaded"
             : "Every episode is downloaded or on its way")
             .accessibilityIdentifier(TestID.Detail.downloadAllHere)
        Button {
            app.show(.downloads)
        } label: {
            Label("Show in Downloads", systemImage: "arrow.down.circle")
        }
        .accessibilityIdentifier(TestID.Detail.downloadShowInDownloads)
    }

    /// How much of a season or series is on the device, for its download
    /// menu. Empty until the episodes are known, which reads as nothing here.
    private struct EpisodesOnDevice {
        var total = 0
        var downloaded = 0
        var arriving = 0

        @MainActor
        init(_ episodes: [BaseItem]) {
            let manager = DownloadManager.shared
            total = episodes.count
            for episode in episodes {
                if manager.status(matching: episode) == .complete {
                    downloaded += 1
                } else if manager.transferState(of: episode.Id) != nil {
                    arriving += 1
                }
            }
        }

        var here: Int { downloaded + arriving }
        var left: Int { total - here }
        var nothingLeft: Bool { total > 0 && left == 0 }

        /// Under a season's or a series' name in the menu.
        var summary: String? {
            guard total > 0, here > 0 else { return nil }
            if downloaded == total { return "Downloaded" }
            if left == 0 { return "Downloading" }
            return "\(downloaded) of \(total) downloaded"
        }
    }

    /// The button itself, for a season or series every episode of which is
    /// here: it says so, as a film's does.
    private func seasonOrSeriesDone(_ item: BaseItem) -> Bool {
        if item.isSeason { return EpisodesOnDevice(episodes).downloaded == episodes.count && !episodes.isEmpty }
        if item.isSeries {
            let whole = seasons.flatMap { DownloadSizes.shared.items(of: $0.Id) ?? [] }
            return !whole.isEmpty && EpisodesOnDevice(whole).downloaded == whole.count
        }
        return false
    }

    private func downloadLabel(_ status: DownloadRecord.Status?) -> String {
        switch status {
        case .complete: "Downloaded"
        case .downloading: "Downloading…"
        case .error: "Download Failed"
        default: "Download"
        }
    }

    private func downloadSymbol(_ status: DownloadRecord.Status?) -> String {
        switch status {
        case .complete: "checkmark.circle.fill"
        case .downloading: "arrow.down.circle.dotted"
        case .error: "exclamationmark.circle"
        default: "arrow.down.circle"
        }
    }
    #endif

    // MARK: - Seasons and episodes

    /// A show's seasons, each as its own poster and each opening a page of its
    /// own. The chips-and-a-list arrangement this replaces put one season's
    /// episodes on the show's page and hid the rest behind a control that
    /// looked like a filter — with no season artwork anywhere.
    @ViewBuilder
    private var seasonsSection: some View {
        if !seasons.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.shelfTitleSpacing) {
                Text("Seasons")
                    .font(.sectionHeading)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, Metrics.gutter)

                ScrollView(.horizontal, showsIndicators: Self.showsShelfIndicators) {
                    LazyHStack(alignment: .top, spacing: Metrics.rowSpacing) {
                        ForEach(seasons) { season in
                            Button {
                                app.push(.item(season.Id))
                            } label: {
                                PosterCard(
                                    item: season,
                                    width: Metrics.posterWidth,
                                    subtitle: episodeCount(season)
                                )
                            }
                            .buttonStyle(PosterButtonStyle())
                            .accessibilityIdentifier(TestID.Detail.season(season.Id))
                            #if os(tvOS)
                            .focused($focus, equals: .season(season.Id))
                            #endif
                            .itemContextMenu(season)
                            .macOpensOnReturn { app.push(.item(season.Id)) }
                            .help(season.title)
                        }
                    }
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.vertical, Metrics.shelfCardPadding)
                }
                .focusRegion()
            }
            .testAnchor(TestID.Detail.seasons)
        }
    }

    @ViewBuilder
    private var episodesSection: some View {
        #if os(macOS)
        // A list, with everything a list has — see `MacEpisodeList`.
        if !episodes.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Episodes")
                    .font(.sectionHeading)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, Metrics.gutter)
                    .id(Self.episodesAnchor)
                MacEpisodeList(episodes: episodes, selection: $episodeSelection) { episode in
                    Task { await player.play(item: episode) }
                } onOpen: { episode in
                    app.push(.item(episode.Id))
                } onMarkWatched: { ids, played in
                    Task { await markWatched(ids, played: played) }
                }
            }
            .testAnchor(TestID.Detail.episodes)
            .focusRegion()
        }
        #else
        episodeStack {
            if !episodes.isEmpty {
                Text("Episodes")
                    .font(.sectionHeading)
                    .foregroundStyle(Theme.text)
            }
            ForEach(episodes) { episode in
                #if os(tvOS)
                EpisodeRow(episode: episode) {
                    Task { await player.play(item: episode) }
                } onOpen: {
                    app.push(.item(episode.Id))
                }
                .focused($focus, equals: .episode(episode.Id))
                #else
                EpisodeRow(episode: episode, isHighlighted: episodeHighlight == episode.Id) {
                    Task { await player.play(item: episode) }
                } onOpen: {
                    app.push(.item(episode.Id))
                }
                // Named so the arrival can scroll to it — see `scroll`.
                .id(episode.Id)
                #endif
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .testAnchor(TestID.Detail.episodes)
        .focusRegion()
        #endif
    }

    #if os(macOS)
    /// The list's context menu acting on a selection: every row it names,
    /// then one reload for the lot. `toggleWatched` is for the page's own
    /// item and rewrites its copy; the rows are the server's to correct.
    private func markWatched(_ ids: Set<String>, played: Bool) async {
        var failed = false
        for id in ids {
            do {
                try await client.markPlayed(id, played: played)
            } catch {
                failed = true
            }
        }
        if failed {
            app.presentAlert(
                title: "Couldn't Update Watched State",
                message: "The server didn't accept the change for every episode."
            )
        }
        ItemMutations.shared.changed()
    }
    #endif

    /// The Mac shows a shelf's scroller, because a pointer has nothing to
    /// drag with otherwise; a finger and a remote don't need one.
    private static var showsShelfIndicators: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Lazy off the television: a season can be twenty-odd rows, each with a
    /// still, and they were all built — and their pictures all asked for — as
    /// the page opened. A television keeps the eager stack, for the focus
    /// reasons this page's `scroll` gives.
    @ViewBuilder
    private func episodeStack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(tvOS)
        VStack(alignment: .leading, spacing: 14, content: content)
        #else
        LazyVStack(alignment: .leading, spacing: 14, content: content)
        #endif
    }

    private func episodeCount(_ season: BaseItem) -> String {
        let n = season.ChildCount ?? season.RecursiveItemCount ?? 0
        guard n > 0 else { return "" }
        return "\(n) episode\(n == 1 ? "" : "s")"
    }

    // MARK: - Cast

    @ViewBuilder
    private func castSection(_ item: BaseItem) -> some View {
        let cast = mergedCast(item.People ?? []).prefix(24)
        if !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                // The same heading as the seasons and episodes above it.
                Text("Cast & Crew")
                    .font(.sectionHeading)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, Metrics.gutter)
                ScrollView(.horizontal, showsIndicators: Self.showsShelfIndicators) {
                    // Lazy, like the season row above it: a film's cast is
                    // two dozen headshots, and only the first few are on
                    // screen until the row is scrolled.
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(cast)) { person in
                            Button {
                                openPerson(person)
                            } label: {
                                VStack(spacing: 6) {
                                    RemoteImage(url: Artwork.person(person, width: Self.castPhotoPixels))
                                        .frame(width: Self.castPhotoSize, height: Self.castPhotoSize)
                                        .clipShape(Circle())
                                    Text(person.Name ?? "")
                                        .font(Self.castNameFont)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .foregroundStyle(Theme.text)
                                    Text(person.Role ?? person.type ?? "")
                                        .font(Self.castRoleFont)
                                        .lineLimit(1)
                                        .foregroundStyle(Theme.textDim)
                                }
                                .frame(width: Self.castTileWidth)
                            }
                            .rowButtonStyle()
                            #if os(tvOS)
                            .focused($focus, equals: .cast(person.id))
                            #endif
                            .macOpensOnReturn { openPerson(person) }
                            .help(castHelp(person))
                            .accessibilityIdentifier(TestID.Detail.castPerson(person.id))
                        }
                    }
                    .padding(.horizontal, Metrics.gutter)
                    #if os(macOS)
                    // Room for the hover fill to sit outside the tile.
                    .padding(.vertical, Metrics.shelfCardPadding)
                    #endif
                }
                .focusRegion()
            }
            .testAnchor(TestID.Detail.cast)
        }
    }

    // A cast tile's sizes. A television's are read from across the room: the
    // phone's 78-point headshot and caption-sized names were specks there.
    #if os(tvOS)
    private static let castPhotoSize: CGFloat = 150
    private static let castPhotoPixels = 400
    private static let castTileWidth: CGFloat = 190
    private static let castNameFont: Font = .callout.weight(.medium)
    private static let castRoleFont: Font = .caption
    #elseif os(iOS)
    // An iPad's are a size up from the phone's: a 78-point headshot under a
    // 348-point poster read as a speck.
    private static var castPhotoSize: CGFloat { Metrics.phoneLayout ? 78 : 96 }
    private static var castPhotoPixels: Int { Metrics.phoneLayout ? 200 : 240 }
    private static var castTileWidth: CGFloat { Metrics.phoneLayout ? 108 : 128 }
    private static var castNameFont: Font { Metrics.phoneLayout ? .caption.weight(.medium) : .footnote.weight(.medium) }
    private static var castRoleFont: Font { Metrics.phoneLayout ? .caption2 : .caption }
    #elseif os(macOS)
    // The iPad's sizes: a 78-point headshot under a 348-point poster read
    // as a speck.
    private static let castPhotoSize: CGFloat = 96
    private static let castPhotoPixels = 240
    private static let castTileWidth: CGFloat = 128
    private static let castNameFont: Font = .footnote.weight(.medium)
    private static let castRoleFont: Font = .caption
    #else
    private static let castPhotoSize: CGFloat = 78
    private static let castPhotoPixels = 200
    private static let castTileWidth: CGFloat = 108
    private static let castNameFont: Font = .caption.weight(.medium)
    private static let castRoleFont: Font = .caption2
    #endif

    /// Their own page where the server knows who they are; a name with no id
    /// behind it can still search for itself, as on Linux.
    private func openPerson(_ person: Person) {
        if let id = person.Id, !id.isEmpty {
            app.push(.person(id: id, name: person.Name ?? ""))
        } else {
            app.push(.search(person.Name ?? ""))
        }
    }

    /// "Jeremy Allen White — Carmy", whole, for the tile that truncates both.
    private func castHelp(_ person: Person) -> String {
        let name = person.Name ?? ""
        guard let role = person.Role ?? person.type, !role.isEmpty else { return name }
        return "\(name) — \(role)"
    }

    /// One entry per person. The same person can be both director and actor,
    /// and two rows with one id break the ForEach, so their parts are joined.
    private func mergedCast(_ people: [Person]) -> [Person] {
        var merged: [Person] = []
        var index: [String: Int] = [:]
        for person in people where person.Name?.isEmpty == false {
            guard let i = index[person.id] else {
                index[person.id] = merged.count
                merged.append(person)
                continue
            }
            let parts = [merged[i].Role ?? merged[i].type, person.Role ?? person.type]
                .compactMap { $0 }.filter { !$0.isEmpty }
            var seen = Set<String>()
            merged[i].Role = parts.filter { seen.insert($0).inserted }.joined(separator: ", ")
        }
        return merged
    }

    // MARK: - Loading

    /// Everything that belonged to the previous item, dropped.
    private func resetForNewItem() {
        loadedId = itemId
        item = nil
        seasons = []
        episodes = []
        similar = []
        similarLoadedFor = nil
        nextUp = nil
        error = nil
        scrolledPastHero = false
        #if !os(tvOS)
        episodeHighlight = nil
        #endif
        #if os(iOS) || os(macOS)
        padSeasonId = nil
        padEpisodesLoading = false
        padOverviewExpanded = false
        #endif
        #if os(macOS)
        episodeSelection = []
        #endif
        #if os(tvOS)
        qualityChoice = nil
        versionChoice = nil
        placedFocus = false
        #endif
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        // Drawn from the library copy straight away where there is one; the
        // server's answer replaces it when it arrives.
        if item == nil, let local = LibraryIndex.shared.item(itemId) {
            item = local
            if local.isSeries {
                seasons = LibraryIndex.shared.seasons(seriesId: itemId) ?? []
            } else if local.isSeason, let seriesId = local.SeriesId ?? local.ParentId {
                episodes = LibraryIndex.shared.episodes(seriesId: seriesId, seasonId: itemId) ?? []
            }
        }
        do {
            let loaded = try await client.item(itemId)
            // A task superseded by another item's must not write over it.
            guard !Task.isCancelled else { return }
            item = loaded
            SeerrClient.shared.warm(for: loaded)
            // The rest side by side, not one after another: none of them
            // depends on another, and the page waited on their sum. More Like
            // This is left alone on a reload of the same title — after playback
            // or a change from a menu — since nothing about it depends on what
            // has been watched.
            async let similarItems = similarIfNeeded(for: itemId)
            if loaded.isSeries {
                async let seasonList = try? client.seasons(seriesId: itemId)
                async let next = try? client.seriesNextUp(seriesId: itemId)
                let (foundSeasons, foundNext) = await (seasonList, next)
                guard !Task.isCancelled else { return }
                seasons = foundSeasons ?? []
                nextUp = foundNext ?? nil
                #if !os(tvOS)
                membersLoaded += 1
                #endif
                #if os(iOS)
                // An iPad's show page lists one season's episodes under the
                // switch — see `padEpisodeSection`.
                if !Metrics.phoneLayout { await loadPadSeason(preferring: nextUp?.SeasonId) }
                #elseif os(macOS)
                await loadPadSeason(preferring: nextUp?.SeasonId)
                #endif
            } else if loaded.isSeason, let seriesId = loaded.SeriesId ?? loaded.ParentId {
                await loadEpisodes(seriesId: seriesId, seasonId: loaded.Id)
            }
            if let found = await similarItems {
                guard !Task.isCancelled else { return }
                similar = found
                similarLoadedFor = itemId
            }
        } catch is CancellationError {
            // Left for another item or page; nothing to report.
        } catch {
            guard !Task.isCancelled else { return }
            if case APIError.server(status: 404, path: _) = error { errorIsFinal = true } else { errorIsFinal = false }
            self.error = error.localizedDescription
        }
    }

    /// Nil when this title's list is already on the page.
    private func similarIfNeeded(for id: String) async -> [BaseItem]? {
        guard similarLoadedFor != id else { return nil }
        return (try? await client.similar(to: id)) ?? []
    }

    private func loadEpisodes(seriesId: String, seasonId: String?) async {
        episodes = (try? await client.episodes(seriesId: seriesId, seasonId: seasonId)) ?? []
    }

    // MARK: - Actions

    /// A trailer file on the server plays in the app's own player, like
    /// anything else. One that is only an address on the web is handed to
    /// whatever opens it — see `Trailers.open`.
    private func playTrailer(_ item: BaseItem) async {
        if (item.LocalTrailerCount ?? 0) > 0, let local = await client.localTrailers(for: item.Id).first {
            await player.play(item: local)
            return
        }
        guard let url = Trailers.remote(item) else {
            app.toast("That trailer couldn't be found", tone: .error)
            return
        }
        #if os(macOS)
        // The environment's opener rather than NSWorkspace directly: it is
        // what the rest of SwiftUI's links go through, and a window that
        // wants to intercept links can.
        openURL(url)
        #else
        if await !Trailers.open(url) {
            app.toast("This trailer is on YouTube, and there is nothing here to open it with", tone: .error)
        }
        #endif
    }

    /// The page's own copy is corrected straight away, and every other screen
    /// showing the item is told, the way the press-and-hold menu tells them —
    /// a favourite added here was missing from Favorites, and an episode
    /// marked watched still unticked on the season page, until something else
    /// happened to reload them. See `ItemMutations`.
    private func toggleFavourite(_ item: BaseItem) async {
        let next = !item.userData.isFavorite
        do {
            try await client.setFavorite(item.Id, favorite: next)
            updateUserData(of: item.Id) { $0.IsFavorite = next }
            ItemMutations.shared.changed()
        } catch {
            app.toast("Couldn't update favorites", tone: .error)
        }
    }

    private func toggleWatched(_ item: BaseItem) async {
        let next = !item.userData.played
        do {
            try await client.markPlayed(item.Id, played: next)
            updateUserData(of: item.Id) {
                $0.Played = next
                $0.PlaybackPositionTicks = 0
            }
            ItemMutations.shared.changed()
        } catch {
            app.toast("Couldn't update watched state", tone: .error)
        }
    }

    /// Applies a change to the page's item as it is *now*, not as it was when
    /// the button was pressed. Each toggle awaits the server; one that wrote
    /// back the copy it started with undid whatever the other had finished in
    /// the meantime — Favorite then Mark watched in quick succession left the
    /// page showing only one of them, although the server had both.
    private func updateUserData(of id: String, _ change: (inout UserData) -> Void) {
        guard var current = self.item, current.Id == id else { return }
        var data = current.userData
        change(&data)
        current.UserData = data
        self.item = current
    }

    // MARK: - Downloads

    #if !os(tvOS)
    /// Gate a download on the disk having room for it. Anything unknowable
    /// queues as before: this exists to catch the obvious failure, not to become
    /// a new way to fail.
    private func requestDownload(_ items: [BaseItem], quality: DownloadQuality,
                                 version: DownloadVersionChoice? = nil) async {
        let fresh = items.filter {
            DownloadManager.shared.record(for: $0.Id)?.status != .complete
                && !DownloadManager.shared.isQueuedOrRunning($0.Id)
        }
        guard !fresh.isEmpty else {
            say("Already downloaded")
            return
        }
        guard let fresh = inVersion(version, fresh, again: { await requestDownload(items, quality: quality, version: $0) })
        else { return }
        if let verdict = DownloadManager.checkSpace(for: fresh, quality: quality), !verdict.fits {
            spacePrompt = SpacePrompt(items: fresh, requested: quality, verdict: verdict)
            return
        }
        queue(fresh, quality: quality)
    }

    /// A quality chosen from a menu that has some of `items` on their way
    /// already: those start over at it, the ones not asked for yet are
    /// queued at it, downloaded ones are left. The space check as for a
    /// fresh download, on everything that will come down.
    private func requestRedownload(_ items: [BaseItem], quality: DownloadQuality,
                                   version: DownloadVersionChoice? = nil) async {
        let wanted = items.filter { DownloadManager.shared.record(for: $0.Id)?.status != .complete }
        guard !wanted.isEmpty else {
            say("Already downloaded")
            return
        }
        guard let wanted = inVersion(version, wanted, again: { await requestRedownload(items, quality: quality, version: $0) })
        else { return }
        if let verdict = DownloadManager.checkSpace(for: wanted, quality: quality), !verdict.fits {
            spacePrompt = SpacePrompt(items: wanted, requested: quality, verdict: verdict, replacing: true)
            return
        }
        redownload(wanted, quality: quality)
    }

    /// `items` in the version chosen in the menu. Nil when the question has
    /// to be put now, and `again` is what its answer does: the menu was drawn
    /// before the files were known, or what it knew has changed since.
    private func inVersion(_ version: DownloadVersionChoice?, _ items: [BaseItem],
                           again: @escaping (DownloadVersionChoice) async -> Void) -> [BaseItem]? {
        let choices = DownloadManager.shared.mayDownload ? DownloadVersions.choices(for: items) : []
        if choices.isEmpty { return items }
        if let version, version.answers(items) { return items.map(version.apply) }
        let note = batchNote
        batchNote = nil
        app.choosingDownloadVersion = DownloadVersionQuestion(
            title: "Which version do you want to download?", choices: choices
        ) { choice in
            batchNote = note
            Task { await again(choice) }
        }
        return nil
    }

    private func redownload(_ items: [BaseItem], quality: DownloadQuality) {
        if items.count == 1, let item = items.first {
            guard DownloadManager.shared.restart(item: item, quality: quality) else {
                // Finished or stopped while the menu was open: an ordinary one.
                queue([item], quality: quality)
                return
            }
            let queued = JellyfinClient.effectiveQuality(item: item, quality: quality)
            say("Downloading again · \(queued.label)" + DownloadManager.shared.pausedNote)
            return
        }
        let result = DownloadManager.shared.restart(items: items, quality: quality)
        let total = result.restarted + result.queued
        guard total > 0 else {
            say("Everything is already downloaded")
            return
        }
        say(
            "Downloading \(total) episode\(total == 1 ? "" : "s") again · \(quality.label)"
                + DownloadManager.shared.pausedNote
        )
    }

    /// Stop Downloading, for a season or a series.
    private func stopDownloads(_ items: [BaseItem]) {
        let stopped = DownloadManager.shared.stop(items: items)
        app.toast(stopped == 1 ? "Download stopped" : "Stopped \(stopped) downloads", tone: .ok)
    }

    /// One season of a series, from the show's own download menu — the season
    /// pages have their own, which spends nothing on a request because their
    /// episodes are already on screen.
    private func requestSeasonDownload(series: BaseItem, season: BaseItem, quality: DownloadQuality,
                                       version: DownloadVersionChoice?, replacing: Bool = false) async {
        // Not found is not the same as not answered: the second used to be
        // said as the first.
        guard let list = await DownloadBatch.episodes(seriesId: series.Id, seasonId: season.Id) else {
            app.toast("\(season.title) couldn't be loaded, so nothing was added. Try again in a moment.", tone: .error)
            return
        }
        guard !list.isEmpty else {
            app.toast("No episodes found for \(season.title)", tone: .error)
            return
        }
        if replacing {
            await requestRedownload(list, quality: quality, version: version)
        } else {
            await requestDownload(list, quality: quality, version: version)
        }
    }

    /// Whole Series: every season's episodes as the server lists them now.
    /// A season it would not list is named in what is said afterwards, with
    /// the rest queued; it used to be left out without a word.
    private func requestSeriesDownload(_ series: BaseItem, quality: DownloadQuality, version: DownloadVersionChoice?,
                                       replacing: Bool = false) async {
        guard let allSeasons = await DownloadBatch.seasons(seriesId: series.Id, known: seasons) else {
            app.toast("This series' seasons couldn't be loaded, so nothing was added. Try again in a moment.", tone: .error)
            return
        }
        let gathered = await DownloadBatch.series(seriesId: series.Id, seasons: allSeasons)
        guard !gathered.episodes.isEmpty else {
            app.toast(gathered.missedNote.map { "Nothing was added. \($0)" } ?? "No episodes found for this series",
                      tone: .error)
            return
        }
        batchNote = gathered.missedNote
        if replacing {
            await requestRedownload(gathered.episodes, quality: quality, version: version)
        } else {
            await requestDownload(gathered.episodes, quality: quality, version: version)
        }
        // Not said by any of the above (the not-enough-space prompt came up
        // instead): said now, on its own.
        if let left = batchNote {
            batchNote = nil
            app.toast(left, tone: .error)
        }
    }

    /// What a download says it did, with what it could not do after it:
    /// the seasons a Whole Series had to leave out (`batchNote`). Those turn
    /// a tick into a warning.
    private func say(_ text: String) {
        guard let note = batchNote else { return app.toast(text, tone: .ok) }
        batchNote = nil
        app.toast("\(text). \(note)", tone: .error)
    }

    /// A rung chosen from the not-enough-space prompt.
    private func queue(_ prompt: SpacePrompt, quality: DownloadQuality) {
        if prompt.replacing {
            redownload(prompt.items, quality: quality)
        } else {
            queue(prompt.items, quality: quality)
        }
    }

    private func queue(_ items: [BaseItem], quality: DownloadQuality) {
        let result = DownloadManager.shared.enqueue(items: items, quality: quality)
        if result.queued > 0 {
            say(
                "Queued \(result.queued) item\(result.queued == 1 ? "" : "s") · \(quality.label)"
                    + (result.skipped > 0 ? " (\(result.skipped) already there)" : "")
                    + DownloadManager.shared.pausedNote
            )
        } else if result.skipped > 0 {
            say("Everything is already downloaded or queued")
        } else if !DownloadManager.shared.mayDownload {
            // Asked for all the same (the menu greys it out): said, not dropped.
            batchNote = nil
            app.toast(DownloadManager.refusedNote, tone: .error)
        }
    }
    #endif
}

// MARK: - Episode row

struct EpisodeRow: View {
    let episode: BaseItem
    /// Marks the one row the page was opened *for* — what Next Up sends you to.
    /// A television places the selector on it instead; this is the same idea for
    /// a screen with no selector to place. See `ItemDetailView.episodeHighlight`.
    var isHighlighted: Bool = false
    var onPlay: () -> Void
    var onOpen: () -> Void

    // A row on tvOS is a single focus target: a button inside it can be drawn
    // but never reached, so the play button that works with a finger is dead
    // weight with a remote. Pressing the row plays the episode there — which is
    // what a play glyph on a television promises anyway — and the detail page
    // moves to the row's own menu.
    var body: some View {
        #if os(tvOS)
        Button(action: onPlay) { rowContent }
            .rowButtonStyle()
            .accessibilityIdentifier(TestID.Detail.episode(episode.Id))
            .itemContextMenu(episode, allowsOpen: true)
        #else
        Button(action: onOpen) { rowContent }
            .rowButtonStyle()
            .accessibilityIdentifier(TestID.Detail.episode(episode.Id))
            .background { marker }
            .itemContextMenu(episode)
        #endif
    }

    #if !os(tvOS)
    /// The wash behind a row that was pointed at. Drawn behind rather than
    /// around it, and bled out past the row's own bounds, so it reads as the
    /// row being lit rather than as a box that has appeared around it — the
    /// list has no other boxes in it.
    private var marker: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Theme.accentSoft)
            .padding(.horizontal, -10)
            .padding(.vertical, -8)
            .opacity(isHighlighted ? 1 : 0)
    }
    #endif

    // The row's sizes. A television's are read from across the room: the
    // phone's 148 × 83 still and caption-sized overview were too small to
    // make out there.
    #if os(tvOS)
    private static let still = CGSize(width: 320, height: 180)
    private static let progressHeight: CGFloat = 6
    private static let detailFont: Font = .callout
    #elseif os(iOS)
    /// A size up on an iPad, where two of these sit across the page.
    private static var still: CGSize {
        Metrics.phoneLayout ? CGSize(width: 148, height: 83) : CGSize(width: 176, height: 99)
    }
    private static let progressHeight: CGFloat = 3
    private static var detailFont: Font { Metrics.phoneLayout ? .caption : .footnote }
    #else
    private static let still = CGSize(width: 148, height: 83)
    private static let progressHeight: CGFloat = 3
    private static let detailFont: Font = .caption
    #endif

    /// Two lines on a phone: beside the still and the play button a narrow
    /// one (the Duo's front screen) had room for "Long Epi…" and no more.
    private static var titleLines: Int {
        #if os(iOS)
        Metrics.phoneLayout ? 2 : 1
        #else
        1
        #endif
    }

    private var rowContent: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack(alignment: .bottom) {
                RemoteImage(
                    url: Artwork.url(episode, type: "Primary", width: 400),
                    blurHash: Artwork.hash(episode)
                )
                .frame(width: Self.still.width, height: Self.still.height)
                if let progress = episode.progressFraction {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.black.opacity(0.45))
                        Rectangle().fill(Theme.accent)
                            .scaleEffect(x: min(1, max(0, progress)), y: 1, anchor: .leading)
                    }
                    .frame(height: Self.progressHeight)
                }
            }
            .frame(width: Self.still.width, height: Self.still.height)
            .cardChrome(radius: 8)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let number = episode.IndexNumber {
                        Text("\(number).")
                            .foregroundStyle(Theme.textDim)
                    }
                    Text(episode.title)
                        .fontWeight(.medium)
                        .foregroundStyle(Theme.text)
                    if episode.userData.played {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .lineLimit(Self.titleLines)

                Text(Format.ticks(episode.RunTimeTicks))
                    .font(Self.detailFont)
                    .foregroundStyle(Theme.textDim)

                if let overview = episode.Overview, !overview.isEmpty {
                    Text(overview)
                        .font(Self.detailFont)
                        .lineLimit(3)
                        .foregroundStyle(Theme.textBody)
                }
            }

            Spacer(minLength: 8)

            playGlyph
        }
        .contentShape(Rectangle())
    }

    /// A control where one can be pressed, and the same shape as a label where
    /// the row itself is the control.
    @ViewBuilder
    private var playGlyph: some View {
        #if os(tvOS)
        Image(systemName: "play.circle.fill")
            .font(.title2)
            .foregroundStyle(Theme.accent)
        #else
        Button(action: onPlay) {
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(TestID.Detail.episodePlay(episode.Id))
        #endif
    }
}

// MARK: - Disk space prompt

#if !os(tvOS)
struct SpacePrompt: Identifiable {
    let id = UUID()
    var items: [BaseItem]
    var requested: DownloadQuality
    var verdict: DownloadManager.SpaceVerdict
    /// The items are on their way already and are to be started over at the
    /// rung chosen, not added to the queue.
    var replacing = false
}

/// "That won't fit, and here is what would." The Linux build showed the same
/// numbers and the same rungs.
struct SpacePromptView: View {
    let prompt: SpacePrompt
    var onChoose: (DownloadQuality?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Not enough disk space")
                .font(.titleHeading)
            Text("\(prompt.items.count) item\(prompt.items.count == 1 ? "" : "s") at \(prompt.requested.label) needs about \(Format.bytes(prompt.verdict.needed)), and there is \(Format.bytes(prompt.verdict.free)) free where downloads are kept.")
                .font(.subheadline)
                .foregroundStyle(Theme.textBody)
                .fixedSize(horizontal: false, vertical: true)

            // The smaller rungs are the server converting video: still
            // listed, greyed out under the words, while it won't.
            let converts = TranscodeAccess.shared.rights.video
            if !converts, prompt.verdict.alternatives.contains(where: { !$0.original }) {
                TranscodeUnavailableCaption(id: TestID.Transcode.spacePrompt)
            }
            ForEach(prompt.verdict.alternatives) { alternative in
                Button {
                    onChoose(alternative)
                } label: {
                    let size = DownloadManager.estimateTotal(prompt.items, quality: alternative)
                    Text("Use \(alternative.label)" + (size.map { " (~\(Format.bytes($0)))" } ?? ""))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentStrong)
                .disabled(!converts && !alternative.original)
                .accessibilityIdentifier(TestID.Downloads.spacePromptUse(alternative.label))
            }

            Button("Download anyway", role: .destructive) { onChoose(prompt.requested) }
                .accessibilityIdentifier(TestID.Downloads.spacePromptAnyway)
            Button("Cancel", role: .cancel) { onChoose(nil) }
                .accessibilityIdentifier(TestID.Downloads.spacePromptCancel)
        }
        .padding(24)
        .frame(maxWidth: 480)
        .testAnchor(TestID.Downloads.spacePrompt)
    }
}
#endif

#if !os(tvOS)
/// Hands its content how one item's download stands, reading it in a body
/// of its own so that only this redraws when that changes.
private struct WithDownloadStatus<Content: View>: View {
    let item: BaseItem
    @ViewBuilder let content: (DownloadRecord.Status?) -> Content

    var body: some View {
        // By what it is, not by id alone: one the server has given a new id
        // is still on the device under its old one.
        content(DownloadManager.shared.status(matching: item))
    }
}

#if os(macOS)
/// How far a transfer has got, in place of the Download button's glyph. By
/// itself, so that its moving redraws it and not the menu it is on.
private struct DownloadRing: View {
    let itemId: String

    var body: some View {
        ProgressView(value: DownloadManager.shared.record(for: itemId)?.fraction ?? 0)
            .progressViewStyle(.circular)
            .controlSize(.small)
    }
}
#endif
#endif
