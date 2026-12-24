//  The shell. Sign-in when there's no session, otherwise the sections — laid
//  out as a tab bar, a sidebar or tvOS's top strip depending on where it's
//  running.

import SwiftUI
#if os(iOS)
import UIKit
#endif

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(PlayerModel.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    /// The sidebar field's recent terms on the Mac; the theme each cover
    /// carries everywhere.
    @Environment(Preferences.self) private var prefs

    /// Shared by every poster tile and every title page, so a page can zoom
    /// out of the tile that opened it — see `ZoomedDestination`.
    @Namespace private var posterZoom

    /// iPad/Mac sidebar visibility, held explicitly rather than left to
    /// `NavigationSplitView`'s own state: the system's sidebar toggle lives in
    /// the navigation bar, and the pages that hide that bar — Home, a title,
    /// Live TV — hide the toggle with it, stranding the sidebar with no way
    /// back. Driving visibility ourselves lets those pages draw a toggle of
    /// their own — see `SidebarToggle`.
    ///
    /// An iPad starts with it put away, the page across the whole screen and
    /// the page's own toggle to bring it out (asked for 2026-11-29); a Mac
    /// window starts with it showing, as Mac apps do.
    #if os(iOS)
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .detailOnly
    /// The sidebar as the person last left it, for a split view that is
    /// rebuilt after a phone-width window — see `adaptiveShell`.
    @State private var sidebarWanted = false
    #else
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .all
    #endif
    #if os(iOS)
    /// The trailing safe-area inset of the tab shell: a foldable's status
    /// column when there is one, else nothing to speak of. See `tabShell`.
    @State private var trailingColumn: CGFloat = 0
    #endif
    /// Whether the sidebar is off screen, kept apart from `sidebarVisibility`.
    /// The split view writes its own value back into the binding once it
    /// has collapsed the column — `.automatic` on an iPad held upright — so
    /// "is it `.detailOnly`" was false the moment after it had been made so,
    /// and nothing that depends on the column being gone (the toggle a page
    /// draws, the music bar coming back across the page) ever knew. See
    /// `onChange` in `sidebarShell`.
    #if os(iOS)
    @State private var sidebarHidden = true
    #else
    @State private var sidebarHidden = false
    #endif
    #if os(iOS)
    /// What the pages without a navigation bar read to draw a toggle of
    /// their own — see `SidebarToggle`.
    @State private var sidebarToggle = SidebarToggle()
    #endif

    var body: some View {
        Group {
            if client.isSignedIn {
                if app.launchSettled {
                    // A new shell for each account. Switching emptied the
                    // model (see `AppModel.clearSessionState`), but the pages
                    // hold what they loaded in their own state: Home kept the
                    // last account's hero and Next Up, scrolled where they had
                    // left it, until something happened to reload it.
                    shell
                        .id(client.session?.accountKey)
                        .testAnchor(TestID.Shell.root)
                } else {
                    // The saved Home and library list being read off disk —
                    // see `AppModel.launchSettled`. A few milliseconds, so
                    // nothing is drawn over the background: a spinner would
                    // only flash.
                    Color.clear
                        .testAnchor(TestID.Shell.launching)
                }
            } else {
                #if DEBUG
                // `-AquariumShowSettings YES`: Settings with no server signed
                // in, for looking at it on a simulator. Debug builds only.
                if UserDefaults.standard.bool(forKey: "AquariumShowSettings") {
                    NavigationStack {
                        SettingsView()
                            .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
                    }
                } else {
                    LoginView()
                        .testAnchor(TestID.Shell.signedOut)
                }
                #else
                LoginView()
                    .testAnchor(TestID.Shell.signedOut)
                #endif
            }
        }
        #if !os(tvOS)
        .environment(\.posterZoomNamespace, posterZoom)
        #endif
        // Not on a Mac: painted over the whole window it covered the sidebar's
        // material and the toolbar's, and the window has a background of its
        // own that follows the appearance.
        #if !os(macOS)
        .background(Theme.background)
        #endif
        // Keyed on the session, so a sign-in — typed here, or adopted from
        // iCloud after launch (see `Preferences.adoptCloudSession`) — gets the
        // same setup as a launch that found one already saved. Without it an
        // adopted session opened onto a shell with no libraries and no copy.
        // The first frame is up — what was waiting for it can run. See `Launch`.
        .onAppear { Launch.firstFrameDrawn() }
        .task(id: client.session) {
            // Live TV first, and without waiting for it. A custom playlist is
            // two downloads and an XML file that can run to tens of megabytes,
            // and doing that when the tab is tapped is what made tapping the
            // tab feel like nothing had happened. Started here it is usually
            // already in memory by the time anyone asks. It needs no session,
            // so it goes ahead of the guard.
            LiveTVStore.shared.warm()
            guard client.isSignedIn else { return }
            // The shell first, from what was saved last time: the tab bar and
            // Home's rows. Nothing below is waited for before it is drawn.
            await app.restoreLaunchState()
            Launch.mark("shell from saved state")
            // Then the server, behind the drawn shell: is it there, what are
            // its libraries now, and progress both ways.
            await app.refreshConnectivity()
            Launch.mark("server probed: \(client.isOffline ? "offline" : "online")")
            await app.loadLibraries()
            Launch.mark("libraries loaded")
            #if !os(tvOS)
            if !client.isOffline {
                await OfflineProgress.sync()
                await OfflineProgress.refreshFromServer()
            }
            #endif
            app.launchCatchUpFinished()
            Launch.mark("launch caught up")
            // The library copy last, and a moment later. Decoding and
            // re-syncing a whole library is the heaviest thing the launch
            // does, and the first seconds are when someone is scrolling the
            // page it would be competing with.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await LibraryIndex.shared.prepare()
            if !client.isOffline { await LibraryIndex.shared.sync(force: true) }
            Launch.mark("library copy synced")
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back from the background is the moment to find out whether
            // the network changed under us.
            if phase == .active {
                // Both of these run here, synchronously, rather than inside the
                // task below. A `Task` does not start before this handler
                // returns, and SwiftUI is free to draw a frame in between — so
                // an offline flag applied on the way back in gets a frame of
                // the offline screen to itself before anything asynchronous can
                // hold the shell steady. That frame is the flash.
                client.enterForeground()
                client.beginRecheck()
                #if !os(tvOS)
                // Transfers kept going while the app was away; count what
                // they wrote — see `DownloadManager.appBecameActive`.
                DownloadManager.shared.appBecameActive()
                #endif
                // A launch arrives here too, and its own catch-up (the
                // shell's `task` above) is already doing all of this.
                if app.launchCaughtUp { Task {
                    await app.refreshConnectivity()
                    #if !os(tvOS)
                    // Both ways, each time the app is come back to: what was
                    // watched here goes up, and what was watched elsewhere
                    // comes down onto the downloads while there is still a
                    // server to ask — the next thing may be a flight.
                    if !client.isOffline {
                        await OfflineProgress.sync()
                        await OfflineProgress.refreshFromServer()
                    }
                    #endif
                    await LibraryIndex.shared.sync()
                } }
            } else {
                client.enterBackground()
            }
        }
        // What the server will transcode for this account, kept fresh for
        // the Download menu every card carries: slowly here, and faster on
        // the pages that offer more (see `TranscodeAccess`).
        .watchesTranscodeRights(slowly: true)
        // The first-run intro, once the shell is up for someone signed in.
        .onChange(of: client.isSignedIn && app.launchSettled, initial: true) { _, ready in
            if ready { app.offerIntroIfDue() }
        }
        #if os(macOS)
        .sheet(isPresented: introBinding) { IntroView { app.showsIntro = false } }
        #else
        // Each cover carries the theme too: a cover that comes up at launch
        // can take the screen before the shell's own probe reaches the
        // window, and then the theme was never set (the TV intro's Theme
        // menu changed nothing, 2026-12-13).
        .fullScreenCover(isPresented: introBinding) {
            IntroView { app.showsIntro = false }.themed(prefs.theme)
        }
        #endif
        // Adding an account beside the one in use: the sign-in screen, over
        // the shell rather than instead of it.
        #if os(macOS)
        .sheet(isPresented: addingAccountBinding) {
            // The Mac login content sizes itself (see `LoginView`); a fixed
            // minimum here would only pad the sheet out to iPad proportions.
            LoginView(addingAccount: true)
        }
        #else
        .fullScreenCover(isPresented: addingAccountBinding) {
            LoginView(addingAccount: true)
                .overlay(alignment: .bottom) { ToastOverlay() }
                .themed(prefs.theme)
        }
        #endif
        .overlay {
            if let next = app.switchingTo {
                ZStack {
                    Theme.background.ignoresSafeArea()
                    VStack(spacing: 14) {
                        AccountAvatar(account: next, size: 84)
                        Text("Switching to \(next.userName)…")
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                            .accessibilityIdentifier(TestID.Shell.switchingAccountText)
                    }
                }
                .testAnchor(TestID.Shell.switchingAccount)
                .transition(.opacity)
            }
        }
        // The shell has just swapped between the whole app and the offline one
        // (see `AppModel.isOfflineShell`); the selection follows it.
        .onChange(of: client.showsOffline) { app.reconcileSelection() }
        // However the server was found to be gone — a probe, or a page whose
        // request failed — the app starts asking again on its own.
        .onChange(of: client.isOffline) { _, offline in
            if offline { app.serverWentOffline() }
        }
        .onChange(of: client.authExpired) { _, expired in
            if expired {
                // The client has dropped the token; the rest of a sign-out's
                // teardown is the app's to do.
                app.sessionExpired()
                app.toast("Your session expired — please sign in again", tone: .error)
                client.clearAuthExpired()
            }
        }
        .onChange(of: client.identityProblem) { _, problem in
            guard let problem else { return }
            app.blockingMessage = problem
        }
        .alert(
            "This isn't the server you signed in to",
            isPresented: Binding(
                get: { app.blockingMessage != nil },
                set: { if !$0 { app.blockingMessage = nil } }
            )
        ) {
            Button("Sign Out", role: .destructive) {
                Task {
                    await app.signOut()
                    client.clearIdentityProblem()
                    app.blockingMessage = nil
                }
            }
        } message: {
            Text(app.blockingMessage ?? "")
        }
        // SyncPlay's "which group?", asked from Settings with nothing
        // playing; the player asks its own — see Player/Chrome/WatchTogether.swift.
        .modifier(SyncPlayPrompt(whilePlaying: false))
        // What an error toast becomes on a Mac — see `AppModel.toast` and
        // `presentAlert`. On the main window, whichever page is in front —
        // unless a title window is the one being worked in, which shows its
        // own (see `takesAlerts`).
        .alert(
            app.pendingAlert?.title ?? "",
            isPresented: Binding(
                get: { app.pendingAlert != nil && takesAlerts },
                set: { if !$0 { app.pendingAlert = nil } }
            ),
            presenting: app.pendingAlert
        ) { _ in
            Button("OK") {}
        } message: { alert in
            Text(alert.message)
        }
        // On a television a title's own screen covers this one and asks there.
        #if os(tvOS)
        .nextUpChoiceDialog(isMine: takesAlerts && app.detailRoot == nil)
        .serverDeleteDialog(isMine: takesAlerts && app.detailRoot == nil)
        #else
        .nextUpChoiceDialog(isMine: takesAlerts)
        .serverDeleteDialog(isMine: takesAlerts)
        .downloadVersionDialog(isMine: takesAlerts)
        #endif
        // A title opens as its own screen on a television rather than as a page
        // pushed under the tab strip — see `AppModel.detailRoot`.
        #if os(tvOS)
        .fullScreenCover(isPresented: detailBinding) {
            if let root = app.detailRoot { detailScreen(root).themed(prefs.theme) }
        }
        #endif
        // On iOS and tvOS the player is a full-screen cover, which is also
        // what enables the system's own gesture handling and Picture in Picture
        // hand-off. On a Mac it is a window of its own, opened here when
        // something starts and closing itself when it stops — see
        // `PlayerWindow`.
        #if os(macOS)
        .onChange(of: player.isActive, initial: true) { _, active in
            if active { openWindow(id: PlayerWindow.id) }
        }
        #elseif os(iOS)
        .fullScreenCover(isPresented: playerBinding) {
            if player.isActive {
                // The cover is above the app's own toasts, so what the player
                // had to say — "Start a FaceTime call first", "Asking the
                // server to re-encode" — was said underneath it. Lifted clear
                // of the row of pills.
                PlayerScreen()
                    .overlay(alignment: .bottom) { ToastOverlay().padding(.bottom, 96) }
            } else {
                // The player asks the cover for dark, and the presentation
                // keeps that answer after the player has gone: the tent came
                // back dark in a light app. Told the app's own appearance,
                // read outside the cover, it comes back as it went.
                TentIdleView()
                    .preferredColorScheme(colorScheme)
            }
        }
        // Browse lasts for the pose it was pressed in.
        .onChange(of: pose) { _, now in
            if now != .tent { app.tentBrowsing = false }
        }
        #else
        .fullScreenCover(isPresented: playerBinding) { PlayerScreen() }
        #endif
    }

    #if os(tvOS)
    private var detailBinding: Binding<Bool> {
        Binding(
            get: { app.detailRoot != nil },
            // Also covers the system dismissing it — the Menu button on the
            // page's first level — which has to leave the stack behind it empty
            // rather than waiting to be reopened onto whatever was there.
            set: { if !$0 { app.closeDetail() } }
        )
    }

    /// The title screen and everything reached from it.
    ///
    /// It carries its own toasts and its own player, because a screen presented
    /// over the shell is not inside the shell any more: the overlay hung off a
    /// tab is behind this, and a view can only present one thing at a time, so
    /// the shell's player cover cannot open from up here. `playerBinding` below
    /// stands down while this is showing and this one takes over.
    private func detailScreen(_ root: Route) -> some View {
        @Bindable var app = app
        return NavigationStack(path: $app.detailPath) {
            destination(root)
                .navigationDestination(for: Route.self) { destination($0) }
        }
        .background(Theme.background)
        .overlay(alignment: .bottom) { ToastOverlay() }
        .nextUpChoiceDialog(isMine: true)
        .serverDeleteDialog(isMine: true)
        .fullScreenCover(
            isPresented: Binding(
                get: { player.isActive },
                set: { if !$0 { player.stop(reason: "title screen's player cover dismissed") } }
            )
        ) { PlayerScreen() }
    }
    #endif

    /// A sidebar's selection is optional on iOS and not on macOS; keeping the
    /// model's non-optional and adapting here suits both.
    private var sidebarSelection: Binding<AppSection?> {
        Binding(
            get: { app.shownSelection },
            set: { new in
                guard let new else { return }
                #if os(macOS)
                if new != app.shownSelection { MacSidebarRows.selectionMoved(to: new) }
                #endif
                app.selection = new
            }
        )
    }

    /// A section's stack, which only that section, while it is showing, can
    /// write to. A stack being taken down as another section takes its place
    /// sets its path to empty on the way out, and that write landed on the
    /// section being left: a title opened from Home was gone after a look at
    /// Movies — the place `AppModel.paths` exists to keep. Go ▸ Home and the
    /// like reset a path through the model, not through here.
    private func stackPath(for section: AppSection) -> Binding<NavigationPath> {
        let path = app.path(for: section)
        return Binding(
            get: { path.wrappedValue },
            set: { new in
                guard app.shownSelection == section else { return }
                path.wrappedValue = new
            }
        )
    }

    /// Whether `pendingAlert` is this window's to show. On a Mac, only while
    /// no title or library window is the one being worked in — that window
    /// shows it instead; see `RouteWindow` and `AppModel.isWorkingWindow`.
    private var takesAlerts: Bool {
        #if os(macOS)
        app.isWorkingWindow(nil)
        #else
        true
        #endif
    }

    private var introBinding: Binding<Bool> {
        Binding(get: { app.showsIntro }, set: { app.showsIntro = $0 })
    }

    private var addingAccountBinding: Binding<Bool> {
        Binding(get: { app.isAddingAccount }, set: { app.isAddingAccount = $0 })
    }

    private var playerBinding: Binding<Bool> {
        Binding(
            get: {
                #if os(tvOS)
                // The title screen presents its own — see `detailScreen`.
                player.isActive && app.detailRoot == nil
                #elseif os(iOS)
                // The tent's idle screen shares this cover — see `tentShowing`.
                player.isActive || tentShowing
                #else
                player.isActive
                #endif
            },
            set: {
                guard !$0 else { return }
                if player.isActive {
                    player.stop(reason: "player cover dismissed")
                    return
                }
                #if os(iOS)
                if tentShowing { app.tentBrowsing = true }
                #endif
            }
        )
    }

    #if os(iOS)
    /// A foldable stood up like a tent, with nobody having asked to browse:
    /// the cover shows `TentIdleView` until something plays, and the player
    /// after. One cover for both, swapping what is in it, rather than one
    /// presented over the other: a view presents one thing at a time, and a
    /// player cover inside a tent cover would be torn down with it when the
    /// phone is picked up, taking the stream with it.
    private var tentShowing: Bool {
        pose == .tent && !app.tentBrowsing && client.isSignedIn
    }
    #endif

    // MARK: - Platform shells

    @ViewBuilder
    private var shell: some View {
        #if os(tvOS)
        tvShell
        #elseif os(macOS)
        sidebarShell
        #else
        adaptiveShell
        #endif
    }

    /// Toasts belong to the whole app but have to be *placed* by whatever owns
    /// the bottom of the screen.
    ///
    /// Hung off the shell as a whole they were laid out against the window, and
    /// on a phone that put them squarely on top of the tab bar — a fixed inset
    /// can't know how tall that is, and on this OS it isn't even a bar any more
    /// but a floating capsule. Inside a tab, the safe area already accounts for
    /// it, so the same 28 points of padding measures from above the tab bar on a
    /// phone, from the window edge on a Mac, and from the overscan inset on a
    /// television. It goes on the navigation stack rather than on the screen
    /// inside it so a pushed page doesn't cover it.
    private func withToasts<Content: View>(_ content: Content) -> some View {
        content.overlay(alignment: .bottom) { ToastOverlay() }
    }

    #if !os(tvOS)
    /// The offline strip, on every page of every tab and everything pushed
    /// from them, rather than on the few front pages that remembered to draw
    /// one — see `OfflineStrip`. Inside the mini player, so it sits just above
    /// it; the toasts, laid out in what is left, sit above both.
    private func withOfflineStrip<Content: View>(_ content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if client.showsOffline { OfflineStrip() }
        }
    }
    #endif

    #if os(tvOS)
    /// The tab strip and the page under it, tied together for the focus engine.
    ///
    /// `focusRegion` on each tab's content is what makes the two ends of that
    /// journey work. tvOS moves focus by looking for something in the
    /// direction of the swipe, and a page whose first focusable control is a
    /// row of buttons half a screen down, inside a scroll view, inside a
    /// navigation stack, is nothing the strip can see: pressing down off the
    /// tab bar did nothing at all, which is how a series page could be opened
    /// and then not touched — and, because the Menu button quits the app when
    /// focus is on the tab bar rather than popping the stack you are actually
    /// looking at, how pressing Back on a season page closed Aquarium. Marked
    /// as a region, the page as a whole is the target on the way in, and on the
    /// way out a swipe up from its top row leaves the region and lands back on
    /// the strip instead of being eaten by the scroll view.
    private var tvShell: some View {
        @Bindable var app = app
        return TabView(selection: $app.selection) {
            ForEach(app.sections) { section in
                withToasts(
                    NavigationStack(path: app.path(for: section)) {
                        SectionView(section: section)
                            .navigationDestination(for: Route.self) { destination($0) }
                    }
                )
                .focusRegion()
                .tabItem {
                    Label(section.title, systemImage: section.symbol)
                        .accessibilityIdentifier(TestID.Tab.item(section.id))
                }
                .tag(section)
            }
        }
    }
    #endif

    #if os(macOS) || os(iOS)
    private var sidebarShell: some View {
        @Bindable var app = app
        return NavigationSplitView(columnVisibility: $sidebarVisibility) {
            #if os(macOS)
            List(selection: sidebarSelection) {
                MacSidebarRows()
            }
            .navigationTitle("Aquarium")
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 280)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
            .testAnchor(TestID.Sidebar.root)
            #else
            // The app's own column — see `PadSidebar`. Its header stands in
            // for the navigation bar, toggle included. Left to itself an
            // iPad's sidebar is 320 points, which held upright is two fifths
            // of the screen spent on ten short words. It takes what its
            // longest row needs and no more; the page beside it is the point.
            PadSidebar { sidebarVisibility = .detailOnly }
                .toolbar(.hidden, for: .navigationBar)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
            #endif
        } detail: {
            detailChrome(
                withOfflineStrip(
                    NavigationStack(path: stackPath(for: app.shownSelection)) {
                        SectionView(section: app.shownSelection)
                            .clearsBottomChrome()
                            .navigationDestination(for: Route.self) { route in
                                destination(route)
                                    .clearsBottomChrome()
                                    .macPageMiniPlayer()
                                    #if os(iOS)
                                    // Handed to each pushed page itself: the
                                    // value set on the column below never
                                    // reached a page the stack pushed, so a
                                    // title page drew no toggle.
                                    .environment(\.sidebarToggle, sidebarToggle)
                                    #endif
                            }
                            // After the destinations, not between them and
                            // the page — see `macPageMiniPlayer`.
                            .macPageMiniPlayer()
                    }
                    // A stack per section, not one stack handed each
                    // section's path in turn — see `stackPath`.
                    .id(app.shownSelection)
                    #if os(iOS)
                    .environment(\.popPage) { [section = app.shownSelection] in app.pop(section) }
                    #endif
                    .measuresBottomChrome()
                )
                .withShellMusic(sidebarShowing: !sidebarHidden)
            )
            #if os(iOS)
            // The way back to a collapsed sidebar, for the pages without a
            // navigation bar to hold the system's: each of them draws it at
            // the leading end of its own bar (see `AppTopBar`). Every other
            // page has the system's toggle in its bar, so this is handed down
            // rather than floated over the column, which drew a second toggle
            // under the system's on all of those.
            .environment(\.sidebarToggle, sidebarToggle)
            #endif
        }
        // An explicit value is the column going or coming; `.automatic` is
        // the split view settling after either, and says nothing new.
        .onChange(of: sidebarVisibility) { _, now in
            switch now {
            case .detailOnly: sidebarHidden = true
            case .all, .doubleColumn: sidebarHidden = false
            default: break
            }
            #if os(iOS)
            if now != .automatic { sidebarWanted = !sidebarHidden }
            #endif
        }
        #if os(iOS)
        .onChange(of: sidebarHidden, initial: true) { _, _ in sidebarToggle.show = showSidebarAction }
        #endif
        #if os(macOS)
        // Search is the field at the top of the sidebar, as in Music, rather
        // than a row in it. Typing there and pressing Return shows the Search
        // section with the term; the field's text is the app's, so the page
        // and the field agree whichever section was showing when it was
        // typed. Recent terms drop down from the field — the Mac's place for
        // them, in front of the page rather than on it.
        // Ahead of `.searchable`, on the view it wraps: placed after it, the
        // handler never heard the field's Return, and the Search page never
        // came up (checked 2026-11-13, macOS 27).
        .onSubmit(of: .search) {
            let term = app.sidebarSearchTerm.trimmingCharacters(in: .whitespaces)
            guard !term.isEmpty else { return }
            prefs.rememberSearch(term)
            app.showSearch(term)
        }
        .searchable(text: $app.sidebarSearchTerm, placement: .sidebar, prompt: "Search")
        .searchSuggestions {
            if app.sidebarSearchTerm.isEmpty {
                ForEach(prefs.recentSearches, id: \.self) { recent in
                    Label(recent, systemImage: "clock.arrow.circlepath")
                        .accessibilityIdentifier(TestID.Sidebar.searchSuggestion(TestID.key(recent)))
                        .searchCompletion(recent)
                }
            }
        }
        .modifier(FocusSearchOnRequest())
        #endif
        #if os(iOS)
        // On the split view, not on the page column inside it: hung on the
        // column's stack, an iPad drew no toast at all and never raised the
        // New Playlist prompt.
        .withMusicHosts()
        // Over the page, not the window: clear of the sidebar while it is up.
        .overlay(alignment: .bottom) { ToastOverlay().padding(.leading, sidebarHidden ? 0 : 210) }
        #endif
        .nowPlayingSheet()
    }

    /// The toasts over the page column — on a Mac. An iPad's are on the
    /// split view as a whole (see above).
    private func detailChrome<Content: View>(_ content: Content) -> some View {
        #if os(iOS)
        content
        #else
        withToasts(content)
        #endif
    }
    #endif

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.devicePose) private var pose
    /// The app's appearance, for the tent cover — see `playerBinding`'s cover.
    @Environment(\.colorScheme) private var colorScheme

    /// Brings the sidebar back, while it is collapsed — see `SidebarToggle`.
    private var showSidebarAction: (() -> Void)? {
        guard sidebarHidden else { return nil }
        return { sidebarVisibility = .all }
    }

    /// iPad gets the sidebar, iPhone the tab bar. Same sections either way.
    ///
    /// The idiom is asked for as well as the size class, and it is not
    /// redundant: a Plus or Pro Max phone is *regular* width in landscape, so
    /// on the size class alone turning one sideways swapped the entire shell
    /// from a tab bar to a split view. That is wrong on its own terms — no
    /// iPhone shows a sidebar — but the damage was worse than cosmetic. The
    /// swap threw away and rebuilt the whole view tree mid-rotation, which
    /// took the TV guide down with it, and the guide is the thing holding the
    /// phone's permission to be in landscape at all: it let go halfway through
    /// the turn, the phone was told to go back to portrait, and the rotation
    /// ended up stuck between the two. See `OrientationLock`.
    ///
    /// A foldable's inside screen is the exception to "no iPhone shows a
    /// sidebar": it is the phone idiom at an iPad's size, regular both ways,
    /// which no phone on its side ever is. So the pose, not the idiom, is
    /// what lets it through — see `DevicePose`. The model is told which it
    /// got, because that decides where `show` sends a section — see
    /// `AppModel.usesSidebar`.
    @ViewBuilder
    private var adaptiveShell: some View {
        // A foldable's inside screen is regular both ways and could take
        // the sidebar; it keeps the phone's shell on purpose. The app a
        // person opened the phone from is the app they get, bigger: the
        // same tab bar, the same pages, with more across each row — see
        // `Metrics.wideScreen` for what the width is spent on.
        let sidebar = sizeClass == .regular && UIDevice.current.userInterfaceIdiom != .phone
        Group {
            if sidebar {
                sidebarShell
            } else {
                tabShell
            }
        }
        .onChange(of: sidebar, initial: true) { _, now in
            app.shellChanged(toSidebar: now)
            // A split view rebuilt after a phone-width window takes its column
            // as it left it, collapsed, with the page's toggle not told. A
            // shell that comes back comes back with the sidebar as the person
            // last left it — put away, the first time (see `sidebarVisibility`).
            if now {
                sidebarVisibility = sidebarWanted ? .all : .detailOnly
                sidebarHidden = !sidebarWanted
            }
        }
    }

    /// Two tabs or fewer — Downloads and More, offline — on a system whose
    /// bar would shrink to fit them: the app draws the bar instead. See
    /// `WideTabBar`.
    private var drawsOwnTabBar: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return app.tabSections.count <= 2
    }

    /// One tab's page: its stack, inside the offline strip, the mini player
    /// and the toasts.
    private func tabPage(_ section: AppSection) -> some View {
        withToasts(
            withOfflineStrip(
                NavigationStack(path: app.path(for: section)) {
                    SectionView(section: section)
                        .clearsBottomChrome()
                        .navigationDestination(for: Route.self) { destination($0).clearsBottomChrome() }
                }
                // The way back for the pages with a bar of their own — see
                // `BarBackButton`.
                .environment(\.popPage) { app.pop(section) }
                .measuresBottomChrome()
            )
            .withMiniPlayer()
        )
    }

    private var tabShell: some View {
        Group {
            if drawsOwnTabBar, #available(iOS 26.0, *) {
                // No TabView at all. Its bar hidden, the system's still took
                // the taps where it would have been, so the middle of the
                // bar drawn here did nothing. The pages are kept, one shown.
                // A foldable keeps its status column down the trailing edge
                // (84 points, in the safe area), and the system's tab bar
                // stands in that column rather than along the bottom. The
                // bar drawn here does the same wherever the column is: the
                // pages keep their full height and the bar is a sibling
                // reaching into the column, as the system's does. Elsewhere
                // it is the band along the bottom the system's would be.
                let column = trailingColumn >= WideTabBar.columnMinimum
                ZStack(alignment: .bottomTrailing) {
                    ForEach(app.tabSections) { section in
                        let shown = section == app.shownSelection
                        tabPage(section)
                            // Outermost, so the offline strip and the mini
                            // player stack above it.
                            .safeAreaInset(edge: .bottom, spacing: 0) {
                                if !column { WideTabBar(sections: app.tabSections) }
                            }
                            .opacity(shown ? 1 : 0)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                    if column {
                        WideTabBar(sections: app.tabSections, inColumn: true)
                            .ignoresSafeArea(.container, edges: .trailing)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingColumn = $0 }
            } else {
                TabView(selection: app.shownSelectionBinding) {
                    ForEach(app.tabSections) { section in
                        tabPage(section)
                            .tabItem {
                                Label(section.title, systemImage: section.symbol)
                                    .accessibilityIdentifier(TestID.Tab.item(section.id))
                            }
                            .tag(section)
                    }
                }
            }
        }
        // A new tab bar whenever the set of tabs changes, not the old one
        // edited. UIKit's tab bar controller keeps its tabs by position, and
        // SwiftUI moving a tab to a different position hands it a slot that
        // still holds the old occupant: going offline put Downloads first and
        // Home's slot kept Downloads' icon when the server came back, and
        // every page that had changed places — Downloads, Live TV — came up
        // blank and stayed blank. The stacks' paths live in `AppModel`, so
        // rebuilding loses nothing but scroll positions, and only when the
        // bar itself visibly changes.
        .id(app.tabSections.map(\.id).joined(separator: "|"))
        .nowPlayingSheet()
    }
    #endif

    private func destination(_ route: Route) -> some View {
        RouteDestination(route: route)
            // A pushed page on the app's own colour, as the section it was
            // pushed from is (see `SectionView`). Left to itself a page was
            // the system's black or white — a person's page, a library opened
            // from Home, a title's body under its own bar — a shade off the
            // page it had come from, and off its own bar.
            #if os(iOS)
            .background(Theme.background)
            #endif
    }
}

/// The page a route opens. Shared by every navigation stack there is — each
/// tab's, the television's title screen, and on a Mac each title window's (see
/// `ItemWindow`).
struct RouteDestination: View {
    let route: Route
    @Environment(AppModel.self) private var app

    var body: some View {
        page
            #if os(macOS)
            // Every pushed page, not only a title's: a person's, a library's
            // and Search's results carry horizontal shelves too, and any of
            // them would size the window the way a title page did — see
            // `macWindowSizedPage`.
            .macWindowSizedPage()
            #endif
    }

    @ViewBuilder
    private var page: some View {
        switch route {
        case .item(let id):
            ZoomedDestination(itemId: id, source: app.pendingZoomSource) {
                ItemDetailView(itemId: id)
            }
        case .library(let id, let name, let type):
            LibraryView(parentId: id, title: name, collectionType: type)
        case .search(let term):
            SearchView(initialTerm: term)
        case .downloadedSeries(let key):
            #if os(tvOS)
            EmptyView()
            #else
            DownloadedSeriesView(seriesKey: key)
            #endif
        case .person(let id, let name):
            PersonView(personId: id, name: name)
        case .section(let section):
            SectionView(section: section)
        case .music(let route):
            #if os(iOS) || os(macOS)
            MusicDestination(route: route)
            #else
            EmptyView()
            #endif
        case .settings(let route):
            #if os(iOS)
            SettingsRouteView(route: route)
            #elseif os(tvOS)
            // Only Account, a page's Advanced menu and the server dashboard
            // are pushed by value on a TV — see `TVSettingsView` and `AdminTVPages`.
            switch route {
            case .page(.account): ServerSettingsPage()
            case .advancedMenu(let page): AdvancedMenuPage(page: page)
            default: AdminTVRouteView(route: route)
            }
            #else
            // The server dashboard's pages, in a window of their own; no
            // other settings page is a route on a Mac.
            if route.isAdmin { AdminRouteView(route: route) } else { EmptyView() }
            #endif
        case .request(let kind, let tmdbId):
            RequestTitleView(kind: kind, tmdbId: tmdbId)
        }
    }
}

/// Dispatches a section to the screen that draws it, and puts the offline
/// screen in front of everything that can't render without a server.
struct SectionView: View {
    let section: AppSection
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    /// Live TV only needs the server when its channels come from Jellyfin's own
    /// tuner — a custom M3U/XMLTV source bypasses it entirely (see
    /// `IPTVSource`), so gating the tab behind server reachability would block
    /// exactly the case that source exists for: a server that's unreachable, or
    /// was never going to have Live TV configured at all.
    private var needsServer: Bool {
        switch section {
        case .downloads, .settings, .more: false
        // Music draws its own offline page, with what is downloaded on it.
        case .music, .books: false
        case .liveTV: Preferences.shared.liveTVSource != .custom
        // Home, the libraries and Favorites included, saved library copy or
        // not. They were once drawn from the copy with the server gone, and
        // an app full of posters that won't play reads as an app that is
        // online — see `AppModel.isOfflineShell`. Off tvOS the shell doesn't
        // list these offline at all; this is what a route that still reaches
        // one gets, and what every tab of a television shows.
        default: true
        }
    }

    var body: some View {
        Group {
            if client.showsOffline, needsServer {
                // There is no Downloads section on tvOS, so there is nothing to
                // offer going to — the button has to be absent, not inert.
                #if os(tvOS)
                OfflineState(onRetry: { await app.retryNow() })
                #else
                OfflineState(
                    onRetry: { await app.retryNow() },
                    onDownloads: { app.show(.downloads) }
                )
                #endif
            } else {
                content
            }
        }
        // The window's own background on a Mac — see `RootView.body`.
        #if !os(macOS)
        .background(Theme.background)
        #endif
        .testAnchor(TestID.Shell.section(section.id))
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .home:
            HomeView()
        case .music:
            #if os(iOS) || os(macOS)
            MusicTabView()
            #else
            EmptyView()
            #endif
        case .books:
            #if os(iOS) || os(macOS)
            BooksTabView()
            #else
            EmptyView()
            #endif
        case .libraries:
            LibrariesView()
        case .library(let id, let name, let type):
            LibraryView(parentId: id, title: name, collectionType: type)
        case .favorites:
            FavoritesView()
        case .collections:
            if let id = app.collectionsViewId {
                LibraryView(parentId: id, title: "Collections", collectionType: "boxsets")
            } else {
                EmptyState(
                    symbol: "square.stack",
                    title: "No collections",
                    message: "Collections made in Jellyfin show up here."
                )
            }
        case .requests:
            RequestsView()
        case .liveTV:
            LiveTVView()
        case .search:
            SearchView(initialTerm: "")
        case .downloads:
            #if os(tvOS)
            EmptyView()
            #else
            DownloadsView()
            #endif
        case .settings:
            SettingsView()
        case .more:
            #if os(tvOS)
            EmptyView()
            #else
            MoreView()
            #endif
        }
    }
}

#if !os(tvOS)
/// The phone's overflow list. See `AppModel.tabSections` for why this is the
/// app's own screen rather than the one `TabView` would have made.
struct MoreView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            ForEach(app.overflowSections) { section in
                // Through `push`, not a bare `NavigationLink`: the app's list
                // of what is open (`routeStacks`) then knows Downloads, say,
                // is open in More — so a server gone a moment, or an iPad
                // turning to its sidebar, leaves them on it rather than at
                // More's list.
                Button { app.push(.section(section)) } label: {
                    HStack {
                        Label(section.title, systemImage: section.symbol)
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier(TestID.Shell.moreRow(section.id))
                .listRowBackground(Theme.raised)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("More")
        .testAnchor(TestID.Shell.more)
    }
}
#endif

/// A title page that zooms out of the poster that opened it.
///
/// The tile names itself in `AppModel.zoomSource` as it pushes, `push` files
/// that under `pendingZoomSource`, and this reads it once as the page is
/// built — kept in state so a later push, which files a different source,
/// cannot change where this page thinks it came from. A source naming some
/// other item (a tile whose press never reached `push`) is ignored and the
/// page slides in. Only where the system offers the transition: iOS 18;
/// never the Mac or tvOS.
struct ZoomedDestination<Content: View>: View {
    @Environment(\.posterZoomNamespace) private var namespace
    @State private var source: String?
    private let content: Content

    init(itemId: String, source: String?, @ViewBuilder content: () -> Content) {
        _source = State(initialValue: source.flatMap { $0.hasSuffix("/\(itemId)") ? $0 : nil })
        self.content = content()
    }

    var body: some View {
        #if os(iOS)
        if #available(iOS 18.0, *), let source, let namespace {
            content.navigationTransition(.zoom(sourceID: source, in: namespace))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// The status line under the sidebar: whether anything is outstanding with
/// the server.
///
/// A view of its own so that it is the only thing observing the downloads: as
/// a pair of properties on `RootView` it made the whole shell — the split
/// view, its stacks, the toasts — a reader of the download list, redrawn
/// whenever a download changed state.
struct SidebarFooter: View {
    @Environment(JellyfinClient.self) private var client
    #if os(iOS)
    @Environment(AppModel.self) private var app
    #endif

    var body: some View {
        #if os(macOS)
        MacSidebarFooter(status: status)
        #else
        status
        #endif
    }

    #if os(iOS)
    /// Settings is the gear beside the status, not a row in the list: a
    /// sidebar of places to browse ends with the one place that isn't.
    private var settingsButton: some View {
        let selected = app.shownSelection == .settings
        return Button {
            if selected {
                app.path(for: .settings).wrappedValue = NavigationPath()
            } else {
                app.selection = .settings
            }
        } label: {
            Image(systemName: "gearshape")
                .font(.body.weight(.medium))
                .foregroundStyle(selected ? Theme.accent : Theme.textDim)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(TestID.Sidebar.settings)
    }
    #endif

    @ViewBuilder
    private var status: some View {
        #if !os(tvOS)
        let running = DownloadManager.shared.records.lazy.filter { $0.status == .downloading }.count
        let pending = DownloadManager.shared.pendingSyncCount
        #else
        let running = 0
        let pending = 0
        #endif
        let line = HStack(spacing: 6) {
            Circle()
                .fill(tone(running: running, pending: pending))
                .frame(width: 7, height: 7)
            Text(text(running: running, pending: pending))
                .font(.caption)
                .foregroundStyle(Theme.textDim)
                .accessibilityIdentifier(TestID.Sidebar.status)
        }
        #if os(macOS)
        // Under the account's name in `MacSidebarFooter`, which draws the rule.
        line
        #elseif os(iOS)
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack(spacing: 8) {
                line
                Spacer(minLength: 8)
                settingsButton
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .padding(.bottom, 8)
        }
        #else
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            line
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        #endif
    }

    private func tone(running: Int, pending: Int) -> Color {
        if client.isOffline { return Theme.warn }
        if running > 0 || pending > 0 { return Theme.accent }
        return Theme.ok
    }

    private func text(running: Int, pending: Int) -> String {
        if client.isOffline { return pending > 0 ? "Offline · \(pending) to sync" : "Offline" }
        if running > 0 { return "\(running) download\(running == 1 ? "" : "s") running" }
        if pending > 0 { return "Syncing \(pending) item\(pending == 1 ? "" : "s")" }
        return "Synced"
    }
}
