//  Shell state: which section is showing, what's on the navigation stack, the
//  libraries in the sidebar, and the transient messages the Linux build showed
//  as toasts.

import Foundation
#if os(iOS) || os(macOS)
import CoreSpotlight
#endif
import Observation
import SwiftUI

/// A destination that can be pushed onto a navigation stack.
///
/// `Codable` so a route can key a window on a Mac — "Open in New Window" on a
/// sidebar row opens the route in a window of its own, and the system
/// restores such windows at launch from what was encoded. See `RouteWindow`.
enum Route: Hashable, Sendable, Codable {
    case item(String)
    /// `collectionType` decides what a library lists — a television library
    /// shows series, not the seasons and episodes underneath them — so it
    /// travels with the route rather than being rediscovered at the far end.
    case library(id: String, name: String, collectionType: String?)
    case search(String)
    /// A downloaded show, by the key `DownloadGroups` gives it. Reachable only
    /// from Downloads, which tvOS doesn't have.
    case downloadedSeries(String)
    /// Someone from a cast list: who they are and what of theirs is in the
    /// library. The name travels with the id so the page has a title before
    /// the server has answered.
    case person(id: String, name: String)
    /// A whole section, opened from the phone's More list. See `AppSection.more`.
    case section(AppSection)
    /// A page inside the Music tab — an artist, an album, a genre, one of the
    /// library's lists. See `MusicRoute`.
    case music(MusicRoute)
    /// A page a Settings page opens — the app icon, the sidebar's order.
    /// See `SettingsRoute`.
    case settings(SettingsRoute)
    /// A film or a show that isn't in the library, by its TMDB id: the page
    /// that asks Seerr for it. See `RequestTitleView`.
    case request(kind: SeerrMediaKind, tmdbId: Int)
}

/// The pages Settings pushes on a phone or an iPad.
///
/// Routes on the section's path rather than `NavigationLink`s with a view
/// inside, because a view-pushed page is not on the path and the model can't
/// clear it. On an iPad the split view's detail column kept such a page when
/// the sidebar went to Home: Home's row lit and the App Icon page stayed on
/// screen. Pages pushed by value are the section's own and leave with it.
///
/// The first page's rows are values too (`page`), wherever the list is one
/// column. A value link pressed on a page that was pushed by a view-
/// destination link goes nowhere — the path gains the value and the page on
/// top is not the path's — so with the rows as view links, the Sidebar and
/// App Icon rows on Appearance lit and opened nothing.
enum SettingsRoute: Hashable, Sendable, Codable {
    case page(SettingsPage)
    /// What a page's Advanced row opens in basic mode — see `SettingsPart`.
    case advancedMenu(SettingsPage)
    case appIcon, tabBar, syncMeasure, stationMix, customPlaylist
    /// The equalizer and its profiles, from the Audio page.
    case equalizer
    /// A page of the server dashboard, for an administrator: see
    /// `AdminPage`, and `Views/Admin/`. On a Mac these open in a window of
    /// their own (`RouteWindow`), since the Settings window has no stack.
    case admin(AdminPage)
    /// One of the server's log files, by name, opened from the Logs page.
    case adminLog(String)
    /// One scheduled task, by id: its state, run and stop, and its
    /// triggers (iPhone, iPad, Mac; a TV runs and stops from the list).
    case adminTask(String)
    /// One user, by id (iPhone, iPad, Mac), and one part of their settings.
    case adminUser(String)
    case adminUserPart(String, AdminUserPart)
    /// One library, by name (libraries are named, not numbered: its id
    /// changes with a rename), and its options page.
    case adminLibrary(String)
    case adminLibraryOptions(String)
    /// One installed plugin, by id; the plugin catalog, a package in it by
    /// guid; and the catalog's repositories.
    case adminPlugin(String)
    case adminCatalog
    case adminPackage(String)
    case adminRepositories
}

/// Where the Music tab can go. Its own enum rather than more cases on
/// `Route`, because there are a dozen of them and none of them means anything
/// to the video side of the app.
enum MusicRoute: Hashable, Sendable, Codable {
    case artist(String)
    case album(String)
    case genre(id: String, name: String)
    case playlist(String)
    /// A rule-based playlist kept on this device — see `SmartPlaylist`.
    case smartPlaylist(UUID)
    case audiobook(String)
    /// An author's books, from the Audiobooks tab. An author is a
    /// `MusicArtist` on the server, but their page is not the artist page:
    /// that one lists albums, and an author has none.
    case author(id: String, name: String)
    case artists
    case albums
    case songs
    case genres
    case playlists
    case audiobooks
    case downloaded
    case downloadedBooks
    /// A route answered from what is on this device, whatever the connection:
    /// the pages behind Library → Downloaded. Without it an artist opened
    /// from the downloaded list was the server's artist, with every album
    /// they ever made, the moment there was a server to ask.
    indirect case onDevice(MusicRoute)
    case recentlyAdded
    case favorites
    /// The songs behind one Discover shelf, as a full page.
    case songList(title: String, kind: SongListKind)
    case search

    /// Which songs a `songList` page shows.
    enum SongListKind: Hashable, Sendable, Codable {
        case recentlyPlayed, mostPlayed, favorites
    }
}

/// The top-level sections. Which of them exist depends on the platform and on
/// what the server actually has — a Live TV entry on a server with no tuner can
/// never say anything but "no channels".
enum AppSection: Hashable, Identifiable, Sendable, Codable {
    case home
    /// Music: Discover, the library, search. Only where the server has a
    /// music or audiobook library, and only on iPhone and iPad for now.
    case music
    /// Audiobooks: their own tab, deliberately apart from music — a book is
    /// not a song that happens to be long. Same player underneath.
    case books
    /// Every library on the server, in one place — the phone's third tab, so
    /// browsing doesn't start with a trip through More.
    case libraries
    case library(id: String, name: String, collectionType: String?)
    case favorites
    /// The server's Collections view: Jellyfin's box sets, each a grid of the
    /// films and shows put in it. Only where the server has the view, which
    /// it makes once anything has been put in a collection.
    case collections
    /// What has been asked of Seerr, and things worth asking for. Only while
    /// a Seerr server is connected (`SeerrClient`).
    case requests
    case liveTV
    case downloads
    case search
    case settings
    /// The phone's overflow tab. Not a screen of its own on any other platform
    /// — a sidebar lists everything at once and a television's strip is not
    /// width-limited — so nothing but the phone's tab bar ever produces it.
    case more

    var id: String {
        switch self {
        case .home: "home"
        case .music: "music"
        case .books: "books"
        case .libraries: "libraries"
        case .library(let id, _, _): "lib-\(id)"
        case .favorites: "favorites"
        case .collections: "collections"
        case .requests: "requests"
        case .liveTV: "livetv"
        case .downloads: "downloads"
        case .search: "search"
        case .settings: "settings"
        case .more: "more"
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .music: "Music"
        case .books: "Audiobooks"
        case .libraries: "Library"
        case .library(_, let name, _): name
        case .favorites: "Favorites"
        case .collections: "Collections"
        case .requests: RequestsView.title
        case .liveTV: "Live TV"
        case .downloads: "Downloads"
        case .search: "Search"
        case .settings: "Settings"
        case .more: "More"
        }
    }

    /// The Mac's differ where the phone's read wrong at sidebar size: a book
    /// for Audiobooks says "books", the antenna is wide and busy beside
    /// eleven-point text, a stack of books for Libraries is a library of
    /// books, and a folder says nothing about what a home-video or music-video
    /// library holds.
    var symbol: String {
        switch self {
        case .home: "house"
        case .music: "music.note"
        case .books:
            #if os(macOS)
            "headphones"
            #else
            "book"
            #endif
        case .libraries:
            #if os(macOS)
            "rectangle.stack"
            #else
            "books.vertical"
            #endif
        case .library(_, _, let type):
            switch type {
            case "movies": "film"
            case "tvshows": "tv"
            #if os(macOS)
            case "homevideos": "video"
            case "musicvideos": "music.note.tv"
            #endif
            default: "folder"
            }
        case .favorites: "star"
        case .collections: "square.stack"
        case .requests: "plus.rectangle.on.rectangle"
        case .liveTV:
            #if os(macOS)
            "play.tv"
            #else
            "antenna.radiowaves.left.and.right"
            #endif
        case .downloads: "arrow.down.circle"
        case .search: "magnifyingglass"
        case .settings: "gearshape"
        case .more: "ellipsis"
        }
    }
}

struct Toast: Identifiable, Equatable, Sendable {
    enum Tone: Sendable { case info, ok, error }
    let id = UUID()
    var text: String
    var tone: Tone = .info
}

/// Something that has to be answered before going on — on a Mac, what an
/// error toast becomes. Presented by `RootView` as an alert on the main window.
struct AppAlert: Identifiable, Equatable, Sendable {
    let id = UUID()
    var title: String
    var message: String
}

#if os(macOS)
/// One entry of the Dock icon's menu: a title Continue Watching would lead
/// with. Home fills the list as it loads its rows — see `AppModel.updateDockMenu`
/// — and `MacAppDelegate.applicationDockMenu` reads it when the icon is held.
struct DockMenuItem: Identifiable, Equatable, Sendable {
    /// The Jellyfin id the entry plays.
    let id: String
    var title: String
    /// The episode under a show's name; nil for a film.
    var subtitle: String?
}
#endif

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var libraries: [BaseItem] = []
    private(set) var serverHasLiveTV = false
    private(set) var isLoadingLibraries = false
    /// The music libraries and the audiobook libraries, kept apart from the
    /// video ones: they are browsed by the Music tab, not by Library.
    private(set) var musicLibraries: [BaseItem] = []
    private(set) var audiobookLibraries: [BaseItem] = []
    /// The server's Collections view (`boxsets`), if it has one. Kept apart
    /// from `libraries`: it is not a library of titles but a list of lists,
    /// and has a section of its own — see `AppSection.collections`.
    private(set) var collectionsView: BaseItem?

    /// Whether there is a Collections section. Until the server has been
    /// asked, what it said last time, so the section doesn't come and go
    /// with every launch.
    var hasCollections: Bool {
        collectionsView != nil || (librariesUnknown && UserDefaults.standard.string(forKey: Self.collectionsViewKey) != nil)
    }

    /// The id of the Collections view the server last had.
    private static let collectionsViewKey = "collections_view_id"

    /// The Collections view's id: the one the server gave, or the one it gave
    /// last time while it hasn't been asked yet.
    var collectionsViewId: String? {
        collectionsView?.Id ?? UserDefaults.standard.string(forKey: Self.collectionsViewKey)
    }

    /// Whether there is anything for a Music tab to show. iPhone, iPad and
    /// the Mac (since 2026-12-17) — the television gets its own in a later
    /// pass.
    var hasMusic: Bool {
        #if os(iOS) || os(macOS)
        return !musicLibraries.isEmpty || (librariesUnknown && remembered("had_music_library", downloaded: "Audio"))
        #else
        return false
        #endif
    }

    var hasBooks: Bool {
        #if os(iOS) || os(macOS)
        return !audiobookLibraries.isEmpty || (librariesUnknown && remembered("had_books_library", downloaded: "AudioBook"))
        #else
        return false
        #endif
    }

    /// The server couldn't be asked what libraries there are — a launch with
    /// no network, the case offline music exists for. The Music and
    /// Audiobooks tabs are then shown on the strength of what was there last
    /// time, or of there being something downloaded to play in them; without
    /// this the tab itself was missing exactly when its offline mode was
    /// wanted.
    ///
    /// True from the start, too: a launch hasn't asked yet, and that is the
    /// same not-knowing. Left false until the answer came, the first second
    /// of every launch drew a tab bar with no Music, Audiobooks or Live TV in
    /// it — and someone who had put those first in their own order (Settings
    /// → Tab Bar) watched a different bar flash up and then rearrange itself.
    private var librariesUnknown = true

    /// Whether the server had Live TV the last time it was asked; what the
    /// tab bar goes on until it has been asked again.
    private var rememberedLiveTV = UserDefaults.standard.bool(forKey: "had_server_live_tv")

    #if os(iOS) || os(macOS)
    /// Worked out once per change to the downloads. The tab bar asks this
    /// through several derived lists on every redraw of the shell, and each
    /// time it was a defaults read and a pass over every download. The
    /// records are still read, so the bar still hears about a change.
    private func remembered(_ key: String, downloaded type: String) -> Bool {
        let downloads = DownloadManager.shared
        let records = downloads.records
        if let kept = rememberedAnswers[key], kept.revision == downloads.recordsRevision { return kept.value }
        let value = UserDefaults.standard.bool(forKey: key)
            || records.contains { $0.type == type && $0.status == .complete }
        rememberedAnswers[key] = (downloads.recordsRevision, value)
        return value
    }

    @ObservationIgnored private var rememberedAnswers: [String: (revision: Int, value: Bool)] = [:]
    #endif

    /// Either of the two audio tabs: what decides whether the music player's
    /// settings, the mini player and the audio search are wanted at all.
    var hasAudio: Bool { hasMusic || hasBooks }

    /// A tuner on the server is one way in; a custom M3U/XMLTV source
    /// configured in Settings is the other, and it works "whether or not this
    /// server has Live TV set up at all" — see the Settings copy — so it has
    /// to open the tab on its own rather than waiting on `serverHasLiveTV`.
    var hasLiveTV: Bool {
        serverHasLiveTV || (librariesUnknown && rememberedLiveTV) || Preferences.shared.liveTVSource == .custom
    }

    /// Which section the shell is showing. Always Home at launch.
    ///
    /// It used to be restored from the saved last route once the libraries came back,
    /// so opening the app dropped you wherever you happened to have closed it
    /// — including straight into a tab you were only passing through. Launching
    /// is its own moment and Home is what it should show; getting anywhere else
    /// is one tap.
    var selection: AppSection = .home

    // MARK: - Where a page zooms out of

    /// Set by a poster tile just before it pushes, moved by `push` to
    /// `pendingZoomSource`, and read by the page as it is built — see
    /// `ZoomedDestination` in RootView. Anything else that pushes leaves it
    /// nil, and that page slides in the ordinary way.
    @ObservationIgnored var zoomSource: String?
    @ObservationIgnored private(set) var pendingZoomSource: String?
    @ObservationIgnored private var lastActivity: (id: ObjectIdentifier, at: Date)?
    @ObservationIgnored private var lastLink: (url: URL, at: Date)?

    /// One stack per section, so switching away and back keeps your place —
    /// going back to a library you were forty rows deep in and landing at the
    /// top of it is the single most annoying thing a media browser can do.
    var paths: [String: NavigationPath] = [:] {
        didSet {
            let depth = paths[AppSection.home.id]?.count ?? 0
            if depth != homeDepth { homeDepth = depth }
        }
    }

    /// How many pages are pushed on Home's stack, kept apart from `paths` for
    /// the one screen that asks. Home reads it to know whether it is in front;
    /// reading `paths` itself made Home a reader of every tab's stack, redrawn
    /// on every push and pop anywhere in the app.
    private(set) var homeDepth = 0

    /// What is on each stack, in order.
    ///
    /// `NavigationPath` will say how many pages it is holding and nothing about
    /// what they are, and the one question a breadcrumb has to ask is exactly
    /// that: is the page I point at already behind me? So the routes are kept
    /// alongside the path, pushed and popped with it. See `navigate(to:)`.
    private var routeStacks: [String: [Route]] = [:]

    #if os(macOS)
    /// The title window in front, when one is. Everything that opens a page
    /// goes through `push` and `navigate(to:)`, and a click lands in the window
    /// you are working in — so while a title window is the main window, what
    /// it opens opens in it rather than in the app's window behind. See
    /// `ItemWindow`.
    @ObservationIgnored weak var keyNavigator: ItemWindowNavigator?
    #endif

    #if os(tvOS)
    /// The title page a television opens over everything else, and the stack of
    /// pages reached from it.
    ///
    /// On a phone a detail page is pushed into the tab it was opened from, and
    /// the tab bar stays where it is because that is what a phone's tab bar
    /// does. A television's is a strip of words across the top of the screen,
    /// and a page pushed underneath it is a page with something else's
    /// navigation over it — which is both how it looked ("an overlay of the home
    /// page") and, worse, where the selector kept going: up out of the page and
    /// onto the strip, from where the Menu button quits the application rather
    /// than going back a level.
    ///
    /// So a title opens as its own screen instead. No strip, no tab underneath,
    /// and the focus engine has nothing to reach but the page — which is the
    /// whole point.
    var detailRoot: Route?

    /// `routeStacks` for the television's own stack, kept the same way and for
    /// the same reason. The root is `detailRoot` and is not in here.
    private(set) var detailRoutes: [Route] = []

    private var detailPathStorage = NavigationPath()
    var detailPath: NavigationPath {
        get { detailPathStorage }
        set {
            detailPathStorage = newValue
            // The Menu button pops without going through `push`, so the list
            // follows the path's length rather than trying to watch for it.
            if newValue.count < detailRoutes.count {
                detailRoutes.removeLast(detailRoutes.count - newValue.count)
            }
        }
    }

    func closeDetail() {
        detailPath = NavigationPath()
        detailRoutes = []
        detailRoot = nil
        pendingEpisodeHighlight = nil
    }
    #endif

    /// One episode on one season's page, for the page to land on when it opens
    /// — the selector on a television, the scroll position and a moment's
    /// emphasis everywhere else. Read once, by the page it names.
    struct EpisodeHighlight: Hashable, Sendable {
        var seasonId: String
        var episodeId: String
    }

    /// Set by whatever opened a season page out of order — Next Up, which knows
    /// the episode but sends you to the list it lives in.
    ///
    /// Deliberately not part of the `Route`. A route is an identity: the season
    /// page reached from Next Up and the same page reached from a breadcrumb are
    /// the same page, and `navigate(to:)` decides whether to pop or push by
    /// comparing routes. Folding an arrival detail into that would make one page
    /// look like two.
    var pendingEpisodeHighlight: EpisodeHighlight?

    /// Where Next Up leads: the show, with the season on top of it and the
    /// episode already picked out.
    ///
    /// The same journey on every platform, built two different ways because the
    /// two shells keep their pages in different places — a television's title
    /// screen has a stack of its own (see `detailRoot`), a phone pushes into the
    /// tab it was opened from. Either way the stack is built whole rather than
    /// pushed a page at a time: two pushes would present the show and then slide
    /// the season over it, and the show is scenery here, not somewhere you were.
    func openNextUp(seriesId: String, seasonId: String, episodeId: String) {
        pendingEpisodeHighlight = EpisodeHighlight(seasonId: seasonId, episodeId: episodeId)
        #if os(tvOS)
        let season = Route.item(seasonId)
        var path = NavigationPath()
        path.append(season)
        detailRoot = .item(seriesId)
        detailRoutes = [season]
        detailPath = path
        #else
        let key = selection.id
        let added: [Route] = [.item(seriesId), .item(seasonId)]
        var path = paths[key] ?? NavigationPath()
        for route in added { path.append(route) }
        paths[key] = path
        routeStacks[key, default: []].append(contentsOf: added)
        #endif
    }

    var toasts: [Toast] = []

    /// An alert waiting for the main window — see `toast` and `presentAlert`.
    /// One at a time: a second raised while the first is up replaces it, which
    /// is what an alert queue on a Mac amounts to in practice.
    var pendingAlert: AppAlert?

    #if os(macOS)
    /// What the sidebar's search field holds. The field belongs to the shell
    /// rather than to the Search page — it is there whichever section is
    /// showing, as in Music — so its text lives here, where both can reach it.
    var sidebarSearchTerm = ""

    /// Bumped when the sidebar field is submitted, so the Search page can tell
    /// Return apart from a keystroke: a submitted term whose results hold an
    /// exact title match opens that title.
    private(set) var sidebarSearchSubmitted = 0
    /// When, so a Search page built by that very submit — the section wasn't
    /// showing until Return brought it up — can tell it from an old one.
    @ObservationIgnored private(set) var sidebarSearchSubmittedAt: Date?

    /// The Dock menu's Continue Watching entries — see `DockMenuItem`.
    private(set) var dockMenuItems: [DockMenuItem] = []

    /// Show Search with a term — the sidebar field's Return.
    func showSearch(_ term: String) {
        sidebarSearchTerm = term
        selection = .search
        sidebarSearchSubmittedAt = Date()
        sidebarSearchSubmitted += 1
    }

    /// The Dock menu's entries, from what Home would put first: what was left
    /// part-watched, then what is next up. The same list, in the same order,
    /// as the iPhone's home screen quick actions.
    func updateDockMenu(resume: [BaseItem], nextUp: [BaseItem]) {
        var seen: Set<String> = []
        var out: [DockMenuItem] = []
        for item in resume + nextUp where seen.insert(item.Id).inserted {
            let title = item.isEpisode ? (item.SeriesName ?? item.Name ?? "Continue Watching") : (item.Name ?? "Continue Watching")
            let subtitle = item.isEpisode
                ? [item.episodeLabel, item.Name].compactMap { $0 }.joined(separator: " · ")
                : nil
            out.append(DockMenuItem(id: item.Id, title: title, subtitle: subtitle.flatMap { $0.isEmpty ? nil : $0 }))
            if out.count == 5 { break }
        }
        if out != dockMenuItems { dockMenuItems = out }
    }

    func clearDockMenu() {
        if !dockMenuItems.isEmpty { dockMenuItems = [] }
    }
    #endif

    /// The show "Add to Next Up" was chosen for, while the app asks where to
    /// pick it up — see `NextUpAdding`. Held here rather than by the menu,
    /// which is gone by the time the question is asked.
    var addingToNextUp: BaseItem?

    #if !os(tvOS)
    /// "Which version?", for a download chosen where the menu could not ask
    /// it: see `DownloadVersionQuestion`. Held here for the same reason.
    var choosingDownloadVersion: DownloadVersionQuestion?
    #endif

    /// The title "Delete from Server" was chosen for, with the ways it can
    /// go, while the app asks which — see `ServerDeleting`. Held here for the
    /// reason `addingToNextUp` is.
    var deletingFromServer: ServerDeleteChoice?
    /// The ids deleted from the server this session, so a page still showing
    /// one of them closes itself.
    private(set) var deletedFromServer: Set<String> = []
    func noteDeletedFromServer(_ id: String) { deletedFromServer.insert(id) }

    /// Raised when something needs the whole screen to explain itself — a
    /// server identity change, an expired session.
    var blockingMessage: String?

    private let client = JellyfinClient.shared
    private var retryTask: Task<Void, Never>?
    /// Which loop `retryTask` holds, so one that ends clears only its own.
    private var retryGeneration: UUID?
    /// The connectivity probe currently in flight, so two callers asking at
    /// once share one answer rather than racing — see `refreshConnectivity`.
    private var connectivityTask: Task<Void, Never>?
    /// Whether the server has been probed at least once this launch — see
    /// `performConnectivityRefresh`.
    private var hasProbedOnce = false

    /// False until the launch has what it opens on — the saved Home and
    /// library list, read off disk in a moment (see `restoreLaunchState`). The
    /// shell is drawn as soon as they are, and the server is asked behind it.
    ///
    /// It used to wait for the server: an app opened offline went straight to
    /// the offline tabs rather than drawing the online ones first. But the wait
    /// was a bare spinner for as long as the probe took — its whole timeout
    /// against a server that never replies — and every launch paid it unless
    /// the optional library copy happened to be on. Opened with the server
    /// truly gone, the online tabs now show the saved Home until the probe
    /// says so, and then give way to the offline ones.
    private(set) var launchSettled = false

    /// Whether the launch's own catch-up with the server — the probe, the
    /// libraries, progress both ways, the library copy — has run. Until then
    /// coming to the foreground (which a launch also is) leaves it alone
    /// rather than starting a second round of the same requests beside it.
    private(set) var launchCaughtUp = false

    /// Whether the libraries on show came from the saved list rather than the
    /// server — see `loadLibraries`.
    @ObservationIgnored private var librariesFromSave = false

    /// Read what the launch opens on and build the shell from it: the tab bar
    /// as it was last time, and Home's rows (which Home reads for itself). A
    /// small file or two, read off the main thread; then the shell is up.
    func restoreLaunchState() async {
        await LibraryIndex.shared.prepareHome()
        if libraries.isEmpty, librariesUnknown, let saved = LibraryIndex.shared.savedLibraries {
            libraries = saved.video
            musicLibraries = saved.music
            audiobookLibraries = saved.books
            serverHasLiveTV = saved.liveTV
            librariesUnknown = false
            librariesFromSave = true
        }
        launchSettled = true
    }

    func launchCatchUpFinished() {
        launchCaughtUp = true
    }

    private init() {
        Launch.mark("app model init")
        // The network changing under the app, or a page's request finding
        // nothing there, is asked about at once, by the same probe a launch
        // uses — so "offline" means one thing however it came about.
        client.onNetworkChanged = { [weak self] in
            guard let self else { return }
            Task {
                if self.client.isOffline { await self.retryNow() } else { await self.refreshConnectivity() }
            }
        }
        client.onRequestUnreachable = { [weak self] in
            guard let self, !self.client.isOffline else { return }
            // No connection reset: that would cancel every other page's
            // requests still in flight on a guess.
            Task { await self.refreshConnectivity(resettingConnections: false) }
        }
        // A restart from the server dashboard: the server is back, so say so
        // and check the connection as after any return.
        client.onServerRestarted = { [weak self] in
            guard let self else { return }
            if let name = self.client.currentServerPower?.name { self.toast("\(name) is back", tone: .ok) }
            Task { await self.refreshConnectivity() }
        }
    }

    // MARK: - Sections

    /// The sidebar's list: every library spelled out, since there is room for
    /// them.
    ///
    /// A television's is five entries and no more. tvOS draws its sections as a
    /// row of words across the top of the screen, and every one of them costs a
    /// press to get past — a server with five libraries put nine things up
    /// there, most of which were the same screen with a different filter on it.
    /// Home, the libraries behind one entry, Search, Live TV where the server
    /// has a tuner, and Settings. Favorites stays out: it is a filter the
    /// library screen already carries.
    ///
    /// Search earns its permanent place where the others don't. On a phone it
    /// is a field in the navigation bar of whatever page you are on; a
    /// television has no navigation bar and no keyboard, so a search that isn't
    /// in the strip is a search reached by going somewhere else first — and
    /// naming a title is the fastest way through a library of thousands when
    /// the alternative is a grid and a directional pad.
    var sections: [AppSection] {
        #if os(tvOS)
        var out: [AppSection] = [.home, .libraries, .search]
        // A sixth entry, and only for a household that set Seerr up: asking
        // for something is a destination on a television, where Search is
        // the only other way to it.
        if SeerrClient.shared.isConnected { out.append(.requests) }
        if hasLiveTV { out.append(.liveTV) }
        out.append(.settings)
        return out
        #else
        if isOfflineShell { return offlineSections }
        var out: [AppSection] = [.home]
        for kind in customOrder ?? customizableSections {
            switch kind {
            case .search:
                // Never reached on iOS, where Search is a button on Home rather
                // than a section (see `customizableSections`), nor listed on a
                // Mac, whose sidebar has the field itself at its top, the way
                // Music's does — see `sidebarSearchTerm`.
                break
            case .libraries:
                for library in libraries {
                    out.append(.library(id: library.Id, name: library.title, collectionType: library.CollectionType))
                }
            default:
                out.append(kind)
            }
        }
        // A Mac keeps its settings in the Settings window (⌘, and the app
        // menu), not as a page in the sidebar.
        #if !os(macOS)
        out.append(.settings)
        #endif
        return out
        #endif
    }

    // MARK: - Offline

    /// With the server out of reach the app is what is on this device and
    /// nothing else.
    ///
    /// It used to be more than that: Home, the libraries and Favorites were
    /// drawn from the saved library copy, artwork came out of the image cache,
    /// and the result looked exactly like an app with a server behind it —
    /// until something was pressed and nothing played. So the copy is for
    /// bridging a load, not for standing in for the server. Offline the shell
    /// is Downloads and More (with Settings in it) — see `offlineSections`.
    ///
    /// `showsOffline` rather than `isOffline`, so the shell changes when the
    /// offline screen would have — not during a foreground recheck.
    var isOfflineShell: Bool {
        #if os(tvOS)
        // Nothing can be downloaded to a television, so there is no smaller
        // app to fall back to; its tabs stay and say the server is offline.
        false
        #else
        client.showsOffline
        #endif
    }

    #if !os(tvOS)
    /// Downloads, and More with Settings in it. That's all: the user's call,
    /// after the offline tabs came and went with what happened to be
    /// downloaded (an Audiobooks tab for one book). Downloaded music and
    /// audiobooks are rows on the Downloads page. The same list whether the
    /// app was opened offline or lost the server while open.
    private var offlineSections: [AppSection] {
        #if os(macOS)
        [.downloads]
        #else
        [.downloads, .settings]
        #endif
    }
    #endif

    /// The section the shell is actually showing: `selection`, unless that
    /// names somewhere the shell hasn't got just now — Home with the server
    /// gone, say. The shells bind to this rather than to `selection`, because
    /// a tab bar told to select a tab it doesn't have shows nothing at all,
    /// and the frame in which the sections change is drawn before anything
    /// has had a chance to move the selection. See `reconcileSelection`.
    var shownSelection: AppSection {
        #if os(tvOS)
        return selection
        #else
        guard isOfflineShell else { return selection }
        let shown = usesSidebar ? sections : tabSections
        return shown.contains(selection) ? selection : .downloads
        #endif
    }

    /// Going offline or coming back: put the selection somewhere that exists.
    /// Offline that is Downloads. Back online it is where they were before the
    /// server went, if Downloads is still where it left them; otherwise
    /// wherever they already are if the full shell still has that as a tab,
    /// and Home if it doesn't.
    func reconcileSelection() {
        #if !os(tvOS)
        if isOfflineShell {
            // Always Downloads, wherever they were — the same place an app
            // opened offline starts. More starts at its list, since whatever
            // was pushed in it came from the server.
            // Downloads open in More counts as Downloads: a server gone for
            // a moment didn't move them, and coming back mustn't either.
            if selectionBeforeOffline == nil {
                let onDownloads = selection == .more && routeStacks[AppSection.more.id]?.first == .section(.downloads)
                selectionBeforeOffline = onDownloads ? .downloads : selection
            }
            selection = .downloads
            paths[AppSection.more.id] = nil
            routeStacks[AppSection.more.id] = nil
            return
        }
        // A server that was gone for a few seconds moved them to Downloads
        // and, coming back, left them there: a timeout on Live TV ended on a
        // page of downloads nobody asked for. If Downloads is still where it
        // put them, they go back to where they were — whose stack, apart from
        // More's, is still as they left it.
        if let before = selectionBeforeOffline {
            selectionBeforeOffline = nil
            if selection == .downloads { selection = before }
        }
        #if os(iOS)
        // The tab bar, wherever it is showing: a phone, an iPad in Slide Over,
        // a foldable closed. The idiom was asked before, and an iPad in a
        // narrow split was reconciled as if it had a sidebar.
        if !sidebarShown {
            // Downloads is a tab of its own offline and, on most setups, a
            // row in More online. Someone on it when the server comes back
            // stays on it — `show` reopens it where it now lives.
            if tabSections.contains(selection) { return }
            if overflowSections.contains(selection) { show(selection) } else { selection = .home }
            return
        }
        #endif
        #if os(macOS)
        // Search has no row on a Mac but is a section all the same.
        if selection == .search { return }
        #endif
        if !sections.contains(selection), selection != .more { selection = .home }
        #endif
    }

    /// Where the shell was when it last went offline, for `reconcileSelection`
    /// to go back to. Nil while online.
    @ObservationIgnored private var selectionBeforeOffline: AppSection?

    /// What the tab bar and the sidebar bind their selection to.
    var shownSelectionBinding: Binding<AppSection> {
        Binding(get: { self.shownSelection }, set: { self.selection = $0 })
    }

    /// The sections a person can put in order themselves, in the order they
    /// come in until someone does, and only the ones this setup actually has.
    ///
    /// Home isn't here: it always leads. Neither are the individual libraries
    /// — `.libraries` stands for the lot of them, kept together as a block
    /// rather than scattered through whatever a person picks apart.
    var customizableSections: [AppSection] {
        var out: [AppSection] = []
        if hasMusic { out.append(.music) }
        if hasBooks { out.append(.books) }
        // On iOS Search is a button on Home, not a section — see `show`.
        #if !os(iOS)
        out.append(.search)
        #endif
        out.append(.libraries)
        out.append(.favorites)
        // After Favorites and never in the default bar: on a phone it starts
        // in More, and anyone who wants it in the bar can move it there in
        // Settings → Tab Bar.
        if hasCollections { out.append(.collections) }
        // Like Collections, never in the default bar: on a phone it starts
        // in More.
        if SeerrClient.shared.isConnected { out.append(.requests) }
        if hasLiveTV { out.append(.liveTV) }
        out.append(.downloads)
        return out
    }

    /// `Preferences.tabBarOrder` made real against what exists right now:
    /// anything saved that has since gone (a library removed, Live TV turned
    /// off) drops out, and anything newly available goes on the end rather
    /// than being silently left out. Nil until somebody has customized
    /// anything, so every reader falls back to the computed order.
    private var customOrder: [AppSection]? {
        resolvedOrder(heldTabOrder ?? Preferences.shared.tabBarOrder)
    }

    /// The order the bar had when Settings → Tab Bar was opened on a phone,
    /// kept until that page is left. A change to the set of tabs rebuilds the
    /// whole bar (see `RootView.tabShell`), and the Tab Bar page isn't on any
    /// stack's path, so each drag that moved something into or out of the bar
    /// threw the person out of the page they were dragging in.
    private var heldTabOrder: [String]?

    func holdTabBar() { heldTabOrder = Preferences.shared.tabBarOrder }
    func releaseTabBar() { heldTabOrder = nil }

    private func resolvedOrder(_ saved: [String]) -> [AppSection]? {
        guard !saved.isEmpty else { return nil }
        var remaining = customizableSections
        var out: [AppSection] = []
        for id in saved {
            if let index = remaining.firstIndex(where: { $0.id == id }) {
                out.append(remaining.remove(at: index))
            }
        }
        out.append(contentsOf: remaining)
        return out
    }

    /// The four sections that keep a permanent place in the phone's tab bar:
    /// Home, the libraries, then Live TV where this setup has a guide, then
    /// Downloads. Search is not one of them: it is a button on Home. Favorites is a filter you reach for
    /// occasionally rather than a place you live, so it goes into More along
    /// with the individual libraries.
    ///
    /// Live TV goes ahead of Downloads wherever there is a guide to show —
    /// from the server's own tuner or from a custom playlist, `hasLiveTV`
    /// doesn't care which. A guide is somewhere you go on purpose and go back
    /// to.
    ///
    /// Music, where the server has any, takes the slot after Home: it is a
    /// whole second application living in this one, and a tab bar has five
    /// places. That costs Live TV and Downloads their permanent place on such
    /// a server — both are still one tap into More.
    ///
    /// Audiobooks take a slot of their own too, when there are any. With both,
    /// the bar is Home, Music, Audiobooks, Library, More, and Live TV and
    /// Downloads are in More.
    ///
    /// All of that is what happens until someone puts the bar in an order of
    /// their own (Settings → Tab Bar). Then the first three of their order
    /// take the slots after Home, whatever they are, and the rest go to More.
    var primaryTabs: [AppSection] {
        #if !os(tvOS)
        // Downloads alone; Settings goes in More (see `overflowSections`).
        if isOfflineShell { return [.downloads] }
        #endif
        return [.home] + barAfterHome
    }

    /// The online bar's places after Home, whether or not the shell is
    /// offline just now — what the offline shell takes its tabs from.
    private var barAfterHome: [AppSection] {
        Array((customOrder ?? defaultPrimaryOrder).prefix(Self.slotsAfterHome))
    }

    /// How many sections fit after Home before the fifth place goes to More.
    static let slotsAfterHome = 3

    /// The customizable sections in the order the bar and More are using —
    /// what Settings → Tab Bar shows, and what it writes back reordered.
    ///
    /// Always the order as saved, never the held one: the page shows what
    /// it's being dragged into while the bar waits.
    var tabOrder: [AppSection] {
        if let saved = resolvedOrder(Preferences.shared.tabBarOrder) { return saved }
        let primary = defaultPrimaryOrder
        return primary + customizableSections.filter { !primary.contains($0) }
    }

    /// The order above, before anyone changed it. The conditions never let
    /// this run past three, which is what keeps the bar to five places.
    private var defaultPrimaryOrder: [AppSection] {
        var out: [AppSection] = []
        #if os(iOS)
        // No Search tab: it is a button on Home. Its place goes to whatever
        // comes next — the libraries, then Live TV or Downloads.
        if hasMusic { out.append(.music) }
        if hasBooks { out.append(.books) }
        out.append(.libraries)
        if hasLiveTV { out.append(.liveTV) }
        out.append(.downloads)
        return Array(out.prefix(Self.slotsAfterHome))
        #else
        if hasMusic { out.append(.music) }
        if hasBooks { out.append(.books) }
        out.append(.search)
        if !(hasMusic && hasBooks) { out.append(.libraries) }
        #if !os(tvOS)
        if !hasAudio { out.append(hasLiveTV ? .liveTV : .downloads) }
        #endif
        return out
        #endif
    }

    /// What More lists: everything the tab bar has no room for, Settings last.
    ///
    /// Off iOS, Search is added by hand when the bar hasn't got it, because
    /// `sections` never lists it. On iOS it is Home's search button.
    var overflowSections: [AppSection] {
        #if !os(tvOS)
        if isOfflineShell { return [.settings] }
        #endif
        let shown = Set(primaryTabs.map(\.id))
        var out = sections.filter { !shown.contains($0.id) && $0 != .settings }
        #if !os(iOS)
        if !shown.contains(AppSection.search.id), !out.contains(.search) { out.append(.search) }
        #endif
        out.append(.settings)
        return out
    }

    /// Whether the shell on screen is the sidebar rather than the tab bar.
    ///
    /// On iOS that is `RootView.adaptiveShell`'s decision, from the idiom *and*
    /// the size class, and the shell reports it here — see `shellChanged`. It
    /// used to be the idiom alone, which an iPad in Slide Over or a narrow
    /// third of Split View contradicts: the shell there is the tab bar, and
    /// `show` went on selecting sections the bar hasn't got — "Go to
    /// Downloads", "Show Download Progress", a music shelf's See All — which
    /// shows nothing at all.
    var usesSidebar: Bool {
        #if os(iOS)
        sidebarShown
        #elseif os(macOS)
        true
        #else
        false
        #endif
    }

    #if os(iOS)
    /// Someone in the tent pose pressed Browse: the ordinary shell instead of
    /// the lean-back screen, until the pose changes — see `TentIdleView` and
    /// `RootView`.
    var tentBrowsing = false

    /// What `RootView.adaptiveShell` last laid out. The idiom until it says
    /// otherwise, which is what an iPad at full width gets anyway.
    private var sidebarShown = UIDevice.current.userInterfaceIdiom != .phone

    /// The shell has swapped between the sidebar and the tab bar — an iPad
    /// going into or out of Slide Over or a narrow split, a foldable opened
    /// or closed. The selection goes where the new shell has it, the way
    /// `reconcileSelection` does for the offline shell: a section the bar has
    /// no tab for opens inside More, and More, which a sidebar has no row
    /// for, becomes whatever it had open.
    func shellChanged(toSidebar sidebar: Bool) {
        guard sidebar != sidebarShown else { return }
        sidebarShown = sidebar
        if sidebar {
            guard selection == .more else { return }
            if case .section(let section)? = routeStacks[AppSection.more.id]?.first, sections.contains(section) {
                selection = section
            } else {
                selection = .home
            }
            paths[AppSection.more.id] = nil
            routeStacks[AppSection.more.id] = nil
        } else if !tabSections.contains(selection) {
            show(selection)
        }
    }
    #endif

    /// A phone's tab bar, in order.
    ///
    /// The fifth entry is *this app's* More rather than the one `TabView` builds
    /// for itself, and that is not a cosmetic choice. UIKit implements the
    /// automatic More tab as a navigation controller of its own and puts the
    /// overflow tabs inside it — so a `NavigationStack` in one of those tabs is
    /// a second navigation controller nested in the first, and pushing onto it
    /// does nothing at all. Every poster in Downloads, every title in Favorites
    /// and every row of a library that had been pushed into More was a dead tap:
    /// the button lit up, the route went onto the path, and no page ever
    /// appeared. Owning the tab means there is one stack, and pushes land in it.
    var tabSections: [AppSection] {
        var out = primaryTabs
        if !overflowSections.isEmpty { out.append(.more) }
        return out
    }

    #if os(macOS)
    /// A section with nothing opened over it: the menu bar's Go and View
    /// commands, and a click on the sidebar row already selected — Music's and
    /// Finder's way back to the top of where you are.
    func showAtTop(_ section: AppSection) {
        selection = section
        let path = self.path(for: section)
        if !path.wrappedValue.isEmpty { path.wrappedValue = NavigationPath() }
    }
    #endif

    /// Go to a section, from anywhere, whether or not it has a tab of its own.
    /// One that lives in More is opened *inside* More, because that is the only
    /// place it exists — selecting it directly would leave the tab bar pointing
    /// at a tab that isn't there, and show nothing.
    func show(_ section: AppSection) {
        #if os(tvOS)
        selection = section
        #else
        if primaryTabs.contains(section) || (usesSidebar && sections.contains(section)) {
            selection = section
            return
        }
        #if os(macOS)
        // No row, but a section of its own: the sidebar field's results.
        if section == .search {
            selection = .search
            return
        }
        #elseif os(iOS)
        // No tab and no row: Search opens over Home, as its button does.
        if section == .search {
            selection = .home
            var path = NavigationPath()
            path.append(Route.search(""))
            paths[AppSection.home.id] = path
            routeStacks[AppSection.home.id] = [.search("")]
            return
        }
        #endif
        var path = NavigationPath()
        path.append(Route.section(section))
        paths[AppSection.more.id] = path
        routeStacks[AppSection.more.id] = [.section(section)]
        selection = .more
        #endif
    }

    /// Everything the shell can land on, whether or not this platform's chrome
    /// lists it.
    ///
    /// On tvOS that is exactly the four sections above and nothing else: the
    /// selection is a `TabView`'s tag there, and restoring one the tab strip no
    /// longer has leaves the shell pointing at a tab that doesn't exist.
    var allSections: [AppSection] {
        #if os(tvOS)
        return sections
        #else
        var out = sections
        for extra in [AppSection.libraries, .search] where !out.contains(extra) {
            out.append(extra)
        }
        return out
        #endif
    }

    func path(for section: AppSection) -> Binding<NavigationPath> {
        Binding(
            get: { self.paths[section.id] ?? NavigationPath() },
            set: { new in
                self.paths[section.id] = new
                // A back swipe or a Back button shortens the stack without
                // going through `push`, so the parallel list follows the path's
                // length rather than trying to observe the pop itself.
                let routes = self.routeStacks[section.id] ?? []
                if new.count < routes.count {
                    self.routeStacks[section.id] = Array(routes.prefix(new.count))
                }
            }
        )
    }

    func push(_ route: Route) {
        pendingZoomSource = zoomSource
        zoomSource = nil
        #if os(macOS)
        if let window = keyNavigator {
            window.push(route)
            return
        }
        #endif
        #if os(tvOS)
        // Once the title screen is up it owns everything opened from it — the
        // seasons, the episodes, an actor's name searched for from the cast
        // list. Only the first title goes through the screen's own front door.
        if detailRoot != nil {
            detailPath.append(route)
            detailRoutes.append(route)
            return
        }
        // A library page opens the same way, and for the same reason the
        // comment on `detailRoot` gives. Pushed into the tab's own stack it
        // sat underneath the strip, and the focus engine kept walking up out
        // of the grid and onto the strip — from where Menu quits the
        // application instead of popping the page. So opening Films or TV
        // Shows from the Library tab and pressing Back closed Aquarium rather
        // than going back to the list of libraries.
        switch route {
        case .item, .library:
            detailPath = NavigationPath()
            detailRoutes = []
            detailRoot = route
            return
        default:
            break
        }
        #endif
        // The page already on top: a second tap on a poster while the
        // first was still zooming in pushed the page twice, and Back from
        // it then "did nothing" — it went to the copy underneath.
        if routeStacks[selection.id]?.last == route { return }
        var path = paths[selection.id] ?? NavigationPath()
        path.append(route)
        paths[selection.id] = path
        routeStacks[selection.id, default: []].append(route)
    }

    /// One page back on a section's stack, through the path itself.
    ///
    /// What the pages that draw their own bar do for Back (`BarBackButton`)
    /// instead of `dismiss`. The path is the stack's truth and a shorter
    /// path is a pop that SwiftUI owes, whatever UIKit is in the middle of;
    /// `dismiss` was a request UIKit could drop — and did, on a foldable's
    /// inside screen, where a palm on the left edge of the big screen had
    /// quietly begun the back-swipe (`BackSwipe`), so the button's press
    /// landed during an interactive pop that then cancelled. The button
    /// lit, and the page stayed.
    func pop(_ section: AppSection) {
        let key = section.id
        guard var path = paths[key], !path.isEmpty else { return }
        path.removeLast()
        paths[key] = path
        if var routes = routeStacks[key], !routes.isEmpty {
            routes.removeLast()
            routeStacks[key] = routes
        }
    }

    /// Open a page, or go back to it where it is already behind you.
    ///
    /// What the links up from a title page need. They point at the level above
    /// — an episode's season, a season's show — and whether that page is on the
    /// stack depends entirely on how this one was reached. Coming down through
    /// the show it is, and pushing a second copy would leave Back walking the
    /// same three pages twice over; arriving from Home, or from a search, it is
    /// not there at all and the only way to it is forwards. So: pop where we
    /// can, push where we can't, and either way you end up on the page.
    func navigate(to route: Route) {
        #if os(macOS)
        if let window = keyNavigator {
            window.navigate(to: route)
            return
        }
        #endif
        #if os(tvOS)
        if let root = detailRoot {
            if route == root {
                if !detailRoutes.isEmpty { detailPath = NavigationPath() }
                return
            }
            if let index = detailRoutes.lastIndex(of: route) {
                let drop = detailRoutes.count - index - 1
                if drop > 0 { detailPath.removeLast(drop) }
                return
            }
        }
        #endif
        let key = selection.id
        let routes = routeStacks[key] ?? []
        if let index = routes.lastIndex(of: route) {
            let drop = routes.count - index - 1
            if drop > 0, var path = paths[key], path.count >= drop {
                path.removeLast(drop)
                paths[key] = path
                routeStacks[key] = Array(routes.prefix(index + 1))
            }
            return
        }
        push(route)
    }

    // MARK: - Links from outside

    /// Open a `aquarium://` link.
    ///
    /// The only source of them today is the Apple TV home screen: selecting a
    /// poster on the top shelf sends `item/<id>`, and pressing Play while one is
    /// focused sends `play/<id>`. The shelf is written from a snapshot that can
    /// be days old, so the id is treated as a claim rather than a fact — an
    /// episode that has since been watched, or a server that no longer has it,
    /// lands on the title page's own error rather than on nothing happening.
    ///
    /// `fromApp` is for a link the app wrote itself — a Home Screen quick
    /// action. Any other app can open a `aquarium://` URL without asking, so
    /// off the Apple TV (where nothing but the top shelf can) a `play` link
    /// from outside shows the title page and leaves pressing Play to the
    /// person: starting it would stop what is playing and move the resume
    /// point on the server, on the say-so of whoever sent the link.
    /// `fellyjin` is the scheme from before the Aquarium rename; links saved
    /// then (a top shelf snapshot, a Shortcut) still carry it.
    static let linkSchemes: Set<String> = ["aquarium", "fellyjin"]

    func handle(_ url: URL, fromApp: Bool = false) {
        guard let scheme = url.scheme, Self.linkSchemes.contains(scheme), client.isSignedIn else { return }
        // On an iPhone the same link can arrive twice — once through the
        // scene delegate and once through SwiftUI's `onOpenURL` — and a
        // Play link acted on twice opens the stream twice.
        if let last = lastLink, last.url == url, Date().timeIntervalSince(last.at) < 2 { return }
        lastLink = (url, Date())

        if url.host == "search" {
            show(.search)
            return
        }
        #if os(iOS)
        // Where a tap on the Now Playing card or the listening Live Activity
        // lands: Downloads for a film with no server item behind it, Now
        // Playing for music.
        if url.host == "downloads" {
            show(.downloads)
            return
        }
        if url.host == "nowplaying" {
            NowPlayingPresentation.shared.isPresented = true
            return
        }
        #endif
        let id = url.pathComponents.first { $0 != "/" } ?? ""
        // `pathComponents` is percent-decoded, so an id is used only if it
        // is already a single clean segment; anything else is not an item.
        guard !id.isEmpty, JellyfinClient.pathId(id) == id else { return }

        switch url.host {
        case "item":
            open(itemId: id)
        case "play":
            #if os(tvOS)
            Task { await play(itemId: id) }
            #else
            if fromApp {
                Task { await play(itemId: id) }
            } else {
                open(itemId: id)
            }
            #endif
        default:
            break
        }
    }

    /// Start something by id — from a link, a Siri request, a Handoff. A
    /// show plays its first unwatched episode, the way Home's hero does; an
    /// id the server no longer has lands on the title page's own error.
    func play(itemId id: String, at seconds: Double? = nil, resume: Bool = true) async {
        guard client.isSignedIn else { return }
        // These arrive as the app comes to the front, and coming to the front
        // is what resets the URL session — a request in flight at that moment
        // is cancelled, which read here as "the server has no such item".
        // Waiting on the refresh (or joining the one already running) puts
        // the request after the reset instead of under it.
        await refreshConnectivity()
        guard var item = try? await client.item(id) else { return open(itemId: id) }
        if item.isSeries {
            let episodes = (try? await client.episodes(seriesId: item.Id, seasonId: nil)) ?? []
            guard let first = episodes.first(where: { !$0.userData.played }) ?? episodes.first else {
                return open(itemId: id)
            }
            item = first
        }
        var options = StreamOptions()
        options.resume = resume
        if let seconds, seconds > 1 { options.startSeconds = seconds }
        await PlayerModel.shared.play(item: item, options: options)
    }

    /// "Continue watching": the first title Home's Continue Watching row
    /// would show, else the first Next Up episode, else Home itself.
    func continueWatching() async {
        guard client.isSignedIn else { return }
        await refreshConnectivity()  // see play(itemId:)
        if let first = (try? await client.resume())?.first {
            await PlayerModel.shared.play(item: first)
        } else if let first = (try? await client.nextUp())?.first {
            await PlayerModel.shared.play(item: first)
        } else {
            show(.home)
        }
    }

    /// A Spotlight result, or a Handoff from another device. True when it
    /// was something this app knows how to continue.
    @discardableResult
    func continueActivity(_ activity: NSUserActivity) -> Bool {
        // The scene delegate and SwiftUI's own modifier can both be handed
        // the same activity; the second arrival is dropped.
        let stamp = ObjectIdentifier(activity)
        if let last = lastActivity, last.id == stamp, Date().timeIntervalSince(last.at) < 3 { return true }
        lastActivity = (stamp, Date())
        #if os(iOS) || os(macOS)
        if activity.activityType == CSSearchableItemActionType {
            guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return false }
            open(itemId: id)
            return true
        }
        #endif
        #if !os(tvOS)
        if activity.activityType == PlaybackHandoff.activityType {
            guard let id = activity.userInfo?[PlaybackHandoff.itemKey] as? String else { return false }
            // From another device, so not taken on trust: a position that is
            // not a number, or is further in than anything runs, is no
            // position — and would trap on its way to becoming ticks.
            let position = (activity.userInfo?[PlaybackHandoff.positionKey] as? Double)
                .flatMap { $0.isFinite && $0 >= 0 && $0 < 30 * 86_400 ? $0 : nil }
            Task { await play(itemId: id, at: position) }
            return true
        }
        #endif
        return false
    }

    /// The title page for an id, from outside the app.
    func open(itemId id: String) {
        guard client.isSignedIn else { return }
        // Offline there is no Home to put it on and no server to fill it in
        // from — see `isOfflineShell`. Said, rather than pushed somewhere
        // out of sight to turn up when the server does.
        if isOfflineShell {
            toast("The server can't be reached — only downloads are available", tone: .error)
            return
        }
        selection = .home
        #if os(tvOS)
        // A cold launch has nothing open, but the home screen can also be
        // reached with the app still resident and a title already up — and
        // pushing onto that one would bury the thing the user just chose
        // underneath something they left half an hour ago.
        closeDetail()
        #endif
        push(.item(id))
    }

    // MARK: - Loading

    func loadLibraries() async {
        guard client.isSignedIn else { return }
        isLoadingLibraries = true
        defer { isLoadingLibraries = false }
        // With the server out of reach, the library copy still knows what the
        // libraries were — which is how the shell knows what it goes back to
        // once the server answers. (It is no longer browsed offline: see
        // `isOfflineShell`.)
        guard let views = (try? await client.views()) ?? LibraryIndex.shared.savedViews else {
            // The saved list stays up rather than the bar falling back to
            // guesses; it is what the server said last time.
            if !librariesFromSave { librariesUnknown = true }
            return
        }
        // Music-type libraries are out of scope for this client, as on Linux.
        // `books` is what Jellyfin calls an audiobook library; the Music tab
        // shows those, and a video grid of m4b files is no use to anyone.
        let excluded = ["boxsets", "playlists", "music", "audiobooks", "books", "podcasts"]
        var video = views.filter {
            guard let type = $0.CollectionType else { return true }
            return type != "livetv" && !excluded.contains(type)
        }
        // An untyped ("mixed content") library can be an audiobook folder
        // in all but name; those are asked about, and left out if so.
        let untyped = video.filter { $0.CollectionType == nil }.map(\.Id)
        if !untyped.isEmpty {
            var audioOnly: Set<String> = []
            await withTaskGroup(of: (String, Bool).self) { group in
                for id in untyped { group.addTask { (id, await self.client.isAudioOnlyLibrary(id)) } }
                for await (id, isAudio) in group where isAudio { audioOnly.insert(id) }
            }
            video.removeAll { audioOnly.contains($0.Id) }
        }
        // Everything the tab bar is made from changes here, together, with
        // nothing awaited in between. `librariesUnknown` used to be cleared
        // above the untyped-library check — and for as long as that took, the
        // libraries were "known" and there were none: the bar was rebuilt with
        // no Music, Audiobooks or Live TV in it, Downloads slid into Music's
        // place, and then it was all put back. On a server with a mixed
        // library that was every launch, and the bar UIKit was left holding
        // showed Downloads' icon over Music's name from the next tap on.
        librariesUnknown = false
        librariesFromSave = false
        // Assigned only where they differ: the bar is usually rebuilt from the
        // saved list already, and an equal value assigned is still a change to
        // everything that reads it.
        let liveTV = views.contains { $0.CollectionType == "livetv" }
        if serverHasLiveTV != liveTV { serverHasLiveTV = liveTV }
        if libraries != video { libraries = video }
        // Music-type libraries are the Music tab's, not Library's. Jellyfin
        // files audiobooks under the `books` library type.
        let music = views.filter { $0.CollectionType == "music" }
        let books = views.filter { $0.CollectionType == "books" || $0.CollectionType == "audiobooks" }
        if musicLibraries != music { musicLibraries = music }
        if audiobookLibraries != books { audiobookLibraries = books }
        let collections = views.first { $0.CollectionType == "boxsets" }
        if collectionsView != collections { collectionsView = collections }
        UserDefaults.standard.set(collections?.Id, forKey: Self.collectionsViewKey)
        LibraryIndex.shared.keepLibraries(video: video, music: music, books: books, liveTV: liveTV)
        UserDefaults.standard.set(!musicLibraries.isEmpty, forKey: "had_music_library")
        UserDefaults.standard.set(!audiobookLibraries.isEmpty, forKey: "had_books_library")
        rememberedLiveTV = serverHasLiveTV
        UserDefaults.standard.set(serverHasLiveTV, forKey: "had_server_live_tv")
        #if os(iOS)
        rememberedAnswers = [:]
        #endif
        // The tab bar may have just gained or lost a Music tab; a selection
        // pointing at a tab that has moved into More shows nothing.
        #if os(iOS)
        if isOfflineShell {
            reconcileSelection()
        } else if !(usesSidebar ? allSections : primaryTabs).contains(selection), selection != .more {
            // A sidebar lists every section, so only one that has gone — a
            // library removed — sends it Home. On the bar it was any section
            // without a tab, which on an iPad was most of the sidebar: the
            // server coming back after a blip took Live TV away to Home.
            selection = .home
        }
        #endif
    }

    /// Called at launch and whenever the app comes back to the foreground.
    ///
    /// Coalesced, because at launch it is called twice: once by the shell's
    /// own `task`, and once by the scene phase arriving at `.active`. Run
    /// twice over, the second call's `resetConnections()` tore down the
    /// URLSession the first call's probe — and the library fetch behind it —
    /// were still using. Those requests came back as cancellations, which the
    /// client read as "the server is unreachable", and seven seconds after
    /// launching onto a perfectly good network the whole shell dropped into
    /// the offline screen. Tapping Try again then "worked" instantly, because
    /// nothing had ever been wrong. One probe at a time; a second caller waits
    /// on the first one's answer instead of starting a rival.
    func refreshConnectivity(resettingConnections: Bool = true) async {
        if let running = connectivityTask {
            await running.value
            return
        }
        let task = Task { await self.performConnectivityRefresh(resettingConnections: resettingConnections) }
        connectivityTask = task
        await task.value
        connectivityTask = nil
    }

    private func performConnectivityRefresh(resettingConnections: Bool = true) async {
        guard client.isSignedIn else { return }
        // Coming back from the background is exactly when a pooled connection
        // from before the app was suspended is most likely to be dead on the
        // other end — see the comment on `resetConnections()`. Clearing it
        // before the probe below means the probe (and the stream someone is
        // about to start) gets a fresh connection rather than rediscovering the
        // staleness the hard way.
        //
        // Not on the first pass, though: the session made moments ago at launch
        // has no stale connections to clear, and nothing to gain from being
        // replaced while the first page of the app is still loading through it.
        let isLaunchProbe = !hasProbedOnce
        if hasProbedOnce, resettingConnections { client.resetConnections() }
        hasProbedOnce = true
        let wasOffline = client.isOffline
        // Coming back to a session that was already offline, the shell would
        // otherwise draw the offline screen in the first frame — before this
        // probe has had a chance to say otherwise. See `beginRecheck`.
        client.beginRecheck()
        var online = await client.checkOnline()
        // Then the verdict straight away rather than after the grace — see
        // `confirmOffline`. Every probe, not only the launch's: an app opened
        // offline and one that lost the server while open used to reach the
        // offline shell by different rules and at very different speeds (3 s
        // against 27). Mid-session it takes a second opinion two seconds on,
        // for a radio waking up. At launch it doesn't: the saved Home is on
        // screen looking like a working app until this answers, and a wrong
        // one costs a single retry — the loop asks again after 5 s.
        if !online, !wasOffline, client.identityProblem == nil {
            if !isLaunchProbe {
                try? await Task.sleep(for: .seconds(2))
                online = await client.checkOnline()
            }
            if !online { client.confirmOffline() }
        }
        client.endRecheck()
        #if !os(tvOS)
        DownloadManager.shared.connectivityChanged(online: online)
        #endif
        if online {
            stopRetrying()
            // Whether this account may open the server dashboard: asked on
            // every check, which is launch, sign-in, a switch of account and
            // coming back to the foreground. Not waited for.
            Task { await client.refreshAdministrator() }
            if wasOffline { await cameBackOnline() }
        } else {
            // No toast: the offline strip on every page says it, and a toast
            // over the strip hid the countdown it was saying it with.
            startRetrying()
        }
    }

    /// What a server coming back is followed by — whichever probe found it,
    /// this one or the retry loop's.
    private func cameBackOnline() async {
        toast("Back online", tone: .ok)
        await loadLibraries()
        #if !os(tvOS)
        await OfflineProgress.sync()
        await OfflineProgress.refreshFromServer()
        #if os(iOS)
        // The watch's listening, held while the server was away.
        WatchLink.shared.forward()
        #endif
        // Stars given offline go back, and the offline pages' facts
        // are brought up to date, before the next time they're needed.
        await OfflineMusicIndex.shared.refresh()
        #endif
    }

    // MARK: - Offline retry
    //
    // Offline, the app keeps asking on its own: soon at first, because most
    // outages are a server restarting or a phone between networks, then
    // backing off to once a minute so an evening away from home isn't spent
    // waking the radio every few seconds to hear the same answer. The network
    // coming back (`JellyfinClient.onNetworkReturned`) and the app coming to
    // the foreground both ask straight away, whatever the schedule says.

    /// When the retry loop will next ask the server, for the offline strip's
    /// countdown. Nil when it isn't waiting.
    private(set) var nextRetryAt: Date?

    /// True while a probe from the retry loop or the strip's button is out.
    private(set) var isCheckingConnection = false

    /// The server has just been found unreachable, by whatever request found
    /// it — a probe, or an ordinary page load whose failure served out the
    /// grace (see `JellyfinClient.setOffline`). Only the first ever started
    /// the loop, so an outage noticed by a page load was never retried at all.
    func serverWentOffline() {
        guard client.isSignedIn, client.isOffline else { return }
        startRetrying()
    }

    /// Ask now rather than when the schedule says — the Retry button, the
    /// network coming back.
    func retryNow() async {
        guard client.isSignedIn else { return }
        stopRetrying()
        isCheckingConnection = true
        await refreshConnectivity()
        isCheckingConnection = false
        // A probe that failed without landing the verdict yet (the grace is
        // still running) leaves nothing retrying; `serverWentOffline` picks
        // it up when the verdict lands.
        if client.isOffline { startRetrying() }
    }

    private func startRetrying() {
        guard retryTask == nil else { return }
        let generation = UUID()
        retryGeneration = generation
        retryTask = Task { [weak self] in
            // However the loop ends, it gives up the slot — a loop that
            // returned but still sat in `retryTask` made every later
            // `startRetrying()` a no-op. Only its own slot, though: a stopped
            // loop waking up late must not clear the one that replaced it.
            defer {
                if let self, self.retryGeneration == generation {
                    self.retryTask = nil
                    self.retryGeneration = nil
                    self.nextRetryAt = nil
                }
            }
            var delay: Duration = .seconds(5)
            while !Task.isCancelled {
                self?.nextRetryAt = Date().addingTimeInterval(Double(delay.components.seconds))
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled else { return }
                self.nextRetryAt = nil
                guard self.client.isSignedIn, self.client.isOffline else { return }
                // `checkOnline()` clears the offline flag on success, so going
                // through `refreshConnectivity()` after it would find nothing
                // to recover from and skip the back-online work. Do that work
                // here instead.
                self.isCheckingConnection = true
                let online = await self.client.checkOnline()
                self.isCheckingConnection = false
                if online {
                    guard !Task.isCancelled else { return }
                    #if !os(tvOS)
                    DownloadManager.shared.connectivityChanged(online: true)
                    #endif
                    // Asked on every other way back too — see
                    // `performConnectivityRefresh`.
                    Task { await self.client.refreshAdministrator() }
                    await self.cameBackOnline()
                    return
                }
                delay = min(delay * 2, .seconds(60))
            }
        }
    }

    private func stopRetrying() {
        retryTask?.cancel()
        retryTask = nil
        retryGeneration = nil
        nextRetryAt = nil
    }

    // MARK: - Toasts

    /// Say something in passing. Everything the app reports in words comes
    /// through here, and on a Mac a good deal of it is not said at all: a
    /// toast is a phone's idiom, and the Mac has an alert for what must be
    /// answered, a footer for what is ongoing, and the list itself for what
    /// just changed.
    ///
    /// On a Mac an `.error` becomes an alert on the main window; "can't be
    /// reached" and "back online" are dropped because the sidebar footer
    /// already shows the connection; and switching or signing out an account
    /// is its own evidence — the sidebar's account row changes. What is left
    /// (queued downloads, a deleted file) stays a toast, with the Mac's own
    /// manners applied in `ToastOverlay`.
    func toast(_ text: String, tone: Toast.Tone = .info) {
        #if os(macOS)
        if Self.isSilentOnMac(text) { return }
        if tone == .error {
            presentAlert(title: Self.alertTitle(for: text), message: text)
            return
        }
        #endif
        let toast = Toast(text: text, tone: tone)
        toasts.append(toast)
        Task {
            try? await Task.sleep(for: .seconds(tone == .error ? 5 : 3))
            toasts.removeAll { $0.id == toast.id }
        }
    }

    /// An alert, from anywhere, without going through `toast`'s sorting. On
    /// iOS and tvOS it is shown as an error toast, which is what those shells
    /// have for it.
    func presentAlert(title: String, message: String) {
        #if os(macOS)
        pendingAlert = AppAlert(title: title, message: message)
        #else
        toast(message, tone: .error)
        #endif
    }

    #if os(macOS)
    /// The messages the sidebar footer already carries, or that the sidebar's
    /// account row makes visible on its own.
    private static func isSilentOnMac(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.contains("can't be reached") || lowered.contains("can’t be reached") { return true }
        if lowered.hasPrefix("back online") { return true }
        if lowered.hasPrefix("switched to ") { return true }
        if lowered.hasPrefix("signed ") && lowered.contains(" out") && !lowered.contains("could not") { return true }
        return false
    }

    /// A short title over the message an error toast carried, so the alert
    /// reads as an alert rather than as a sentence with a title missing.
    private static func alertTitle(for text: String) -> String {
        let lowered = text.lowercased()
        if lowered.contains("session expired") { return "Session Expired" }
        if lowered.contains("download") { return "Download Problem" }
        if lowered.contains("signed out") { return "Account Signed Out" }
        if lowered.contains("favorite") || lowered.contains("watched") { return "Couldn’t Update" }
        if lowered.contains("nothing to play") { return "Nothing to Play" }
        return "Something Went Wrong"
    }
    #endif

    func dismiss(_ toast: Toast) {
        toasts.removeAll { $0.id == toast.id }
    }

    // MARK: - Accounts

    /// The sign-in screen, up over the shell, to add an account beside the
    /// one in use. See `LoginView.addingAccount`.
    var isAddingAccount = false

    /// The first-run intro, up over the shell. See `Intro` and `IntroView`.
    var showsIntro = false

    /// Signed in and the shell is drawn: put the intro up if this device
    /// hasn't had it. After the launch splash, which holds queued work.
    func offerIntroIfDue() {
        guard Intro.shouldOffer, !showsIntro else { return }
        Launch.afterFirstFrame { [weak self] in
            guard let self, Intro.shouldOffer, JellyfinClient.shared.isSignedIn else { return }
            self.showsIntro = true
        }
    }

    /// Set while one account is being swapped for another, so the shell can
    /// say so instead of showing the last account's Home for a beat.
    private(set) var switchingTo: SavedSession?

    /// Hand the app to another of this device's accounts.
    ///
    /// A sign-out and a sign-in with the two network calls taken out: the
    /// account being left stays signed in, and the one being entered already
    /// is. Everything else is the same teardown, for the same reason — the
    /// next person doesn't get this one's pages or channels. What this one
    /// had downloading waits for it, on the Downloads page, until it is
    /// switched back to.
    func switchAccount(to account: SavedSession) async {
        guard account.accountKey != client.session?.accountKey, switchingTo == nil else { return }
        // Found out first, before anything is stopped for a switch that
        // can't happen: a token signed out from another device sharing this
        // iCloud Keychain leaves a name on the list with nothing behind it.
        guard client.switchAccount(to: account, dryRun: true) else {
            toast("\(account.userName) has been signed out — sign in again to add them back", tone: .error)
            return
        }
        switchingTo = account
        defer { switchingTo = nil }
        #if !os(tvOS)
        // Downloads belong to the device, not to an account, and so does the
        // progress made watching them offline. What this account watched goes
        // back under its own name now, while it still has one here; left for
        // the usual sync it would be filed under the next person's.
        if !client.isOffline, OfflineProgress.pendingCount > 0 { await OfflineProgress.sync() }
        #endif
        let closing = [PlayerModel.shared.stop(reason: "switching account"), MusicPlayer.shared.stop()]
        // Both accounts stay signed in, so what this one's downloads had
        // fetched is kept to carry on from when it is switched back to.
        stopSessionActivity(tokenEnds: false)
        // Each stop only starts a task, and a request reads the session when it
        // runs: not waiting sent this account's closing reports under the next
        // one. A server that has gone away mustn't hold up the switch, and what
        // has been sent by then already carries this account's token.
        await waitFor(closing.compactMap { $0 }, atMost: .seconds(4))
        guard client.switchAccount(to: account) else {
            // The token went in the moment since it was checked. The account
            // in use is untouched; its libraries are asked for again, since
            // the teardown above forgot them.
            toast("\(account.userName) has been signed out — sign in again to add them back", tone: .error)
            await loadLibraries()
            return
        }
        clearSessionState()
        #if !os(tvOS)
        // Before anything is drawn for the new account: the downloads show
        // where *it* left them, and what it had waiting carries on.
        DownloadManager.shared.sessionChanged()
        #endif
        // The rest — connectivity, libraries, the copy — is RootView's task,
        // which is keyed on the session and has just been given a new one.
        toast("Switched to \(account.userName)", tone: .ok)
    }

    /// A sign-in that replaced an account rather than starting from nothing:
    /// the add-account sheet. The client has the new session by now; this is
    /// the teardown of what the old one left in the app.
    func accountChanged() {
        // The old account's token has already been replaced, so nothing here
        // can tell its server. A stream it leaves running times out over there.
        PlayerModel.shared.stop(reason: "signed in to another account", tellServer: false)
        MusicPlayer.shared.stop(tellServer: false, accountGone: true)
        // The account replaced is still signed in on this device.
        stopSessionActivity(tokenEnds: false)
        clearSessionState()
        #if !os(tvOS)
        DownloadManager.shared.sessionChanged()
        #endif
        LibraryIndex.shared.wipe()
        #if os(tvOS)
        TopShelf.clear()
        #endif
        #if os(iOS)
        QuickActions.clear()
        #endif
        isAddingAccount = false
    }

    /// Sign one of the other accounts out of this device.
    func remove(_ account: SavedSession) async {
        await client.forget(account)
        toast("Signed \(account.userName) out of this device")
    }

    // MARK: - Sign out

    func signOut() async {
        stopSessionActivity()
        // While the Jellyfin session still exists: Seerr is told its own
        // session is over, rather than only forgetting it here.
        await SeerrClient.shared.disconnect()
        let revoked = await client.logout()
        clearSessionState()
        if !revoked {
            toast(
                "Signed out here, but the session could not be ended on the server. Revoke this device in Jellyfin → Dashboard → Devices.",
                tone: .error
            )
        }
    }

    /// The server stopped honouring the token. The client has already dropped
    /// the session (see `JellyfinClient.expireSession`); this is the rest of a
    /// sign-out, so the next account doesn't inherit this one's pages and
    /// channels. Its downloads queue waits for it to sign in again.
    func sessionExpired() {
        stopSessionActivity()
        clearSessionState()
        #if os(iOS)
        QuickActions.clear()
        #endif
    }

    /// Until every task has finished or `limit` has passed, whichever is first.
    private func waitFor(_ tasks: [Task<Void, Never>], atMost limit: Duration) async {
        let (signal, finish) = AsyncStream<Void>.makeStream()
        Task {
            for task in tasks { await task.value }
            finish.finish()
        }
        Task {
            try? await Task.sleep(for: limit)
            finish.finish()
        }
        for await _ in signal {}
    }

    /// The half of a sign-out that has to happen while the session is still
    /// there: whatever is talking to the server on its behalf stops first.
    ///
    /// `tokenEnds` is whether the account's sign-in is over with it — a
    /// sign-out, an expiry — rather than set aside for another account's.
    /// Either way the downloads it had waiting are kept for it; see
    /// `DownloadManager.endSession`.
    private func stopSessionActivity(tokenEnds: Bool = true) {
        stopRetrying()
        #if !os(tvOS)
        DownloadManager.shared.endSession(tokenEnds: tokenEnds)
        #endif
        MusicPlayer.shared.stop()
        musicLibraries = []
        audiobookLibraries = []
        librariesUnknown = true
        librariesFromSave = false
        serverHasLiveTV = false
        rememberedLiveTV = false
        UserDefaults.standard.removeObject(forKey: "had_music_library")
        UserDefaults.standard.removeObject(forKey: "had_books_library")
        UserDefaults.standard.removeObject(forKey: "had_server_live_tv")
        #if os(iOS)
        rememberedAnswers = [:]
        #endif
    }

    /// The other half, once the session is gone: nothing of this account is
    /// left on screen or in memory for the next one to find.
    private func clearSessionState() {
        libraries = []
        serverHasLiveTV = false
        paths.removeAll()
        routeStacks.removeAll()
        #if os(tvOS)
        closeDetail()
        #endif
        selection = .home
        LiveTVStore.shared.reset()
        Preferences.shared.clearRecentSearches()
        #if os(iOS)
        MusicFavoriteMarks.shared.reset()
        // The Follow tile's choices go with the account.
        FollowFeed.shared.wipe()
        #endif
        #if os(macOS)
        sidebarSearchTerm = ""
        clearDockMenu()
        #endif
    }
}
