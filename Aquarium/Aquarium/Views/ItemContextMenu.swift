//  Press and hold: what a card, a row or a poster can do without being opened
//  first.
//
//  Every screen in this app is made of the same few containers — `MediaShelf`,
//  `MediaGrid`, `EpisodeRow`, the guide's channel column — so the menu is
//  written once here and those containers carry it. That is the whole reason it
//  is a modifier rather than a block of buttons copied into five files: "mark
//  watched" should be in the same place with the same wording whether you found
//  the episode on Home, in a library, in search or in the season it belongs to.
//
//  The gesture is the platform's own. A finger holds a tile down; the Siri
//  Remote holds the select button on whatever the selector is on. Neither needs
//  anything drawn for it, which is why these actions are additive: nothing here
//  is the only way to reach anything.

import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - Change notice

/// Something about an item on the server has changed — watched, favourite, a
/// download queued — so the screens showing it can ask again.
///
/// The menu can be opened from anywhere, and what it changes is almost never
/// held by the view it was opened from: marking an episode watched from Home
/// changes Continue Watching, Next Up, the library grid behind it and the
/// season page two taps away. None of those own the item, and none of them can
/// be handed a corrected copy. So the fact of the change is broadcast and each
/// screen decides for itself whether it is worth a reload — the same shape as
/// `reloadWhenPlaybackEnds`, and for the same reason.
@MainActor
@Observable
final class ItemMutations {
    static let shared = ItemMutations()

    /// Bumped on every change. Nothing reads what changed: a screen that cares
    /// reloads whole, because the alternative is every screen keeping a map of
    /// which of its rows came from which request.
    private(set) var revision = 0

    func changed() { revision &+= 1 }

    private init() {}
}

/// "Add to Next Up", wherever it is offered — the press-and-hold menu and a
/// show's own page — so the two say the same thing when it works and when
/// it doesn't, and "Remove from Next Up" beside it. See
/// `JellyfinClient.addToNextUp` and `removeFromNextUp`.
@MainActor
enum NextUpAdding {
    /// On the server; on one too old to write the dates, the app's own list
    /// instead (`Preferences.nextUpHidden`), which only this account's Apple
    /// devices read.
    static func remove(_ item: BaseItem, seriesId: String, client: JellyfinClient, app: AppModel, prefs: Preferences) async {
        let name = item.SeriesName ?? item.title
        do {
            try await client.removeFromNextUp(seriesId: seriesId)
            app.toast("Removed \(name) from Next Up", tone: .ok)
            ItemMutations.shared.changed()
        } catch APIError.server(let status, _) where status == 404 {
            prefs.hideFromNextUp(seriesId: seriesId, episodeId: item.Id)
            app.toast("Removed \(name) from Next Up here", tone: .ok)
        } catch {
            app.toast("Couldn't remove \(name) from Next Up", tone: .error)
        }
    }

    /// The show an item stands for: itself, or the one a season or an
    /// episode is part of. Nil for anything that isn't television.
    static func seriesId(of item: BaseItem) -> String? {
        if item.isSeries { return item.Id }
        guard item.isSeason || item.isEpisode else { return nil }
        let id = item.SeriesId ?? (item.isSeason ? item.ParentId : nil)
        return id?.isEmpty == false ? id : nil
    }

    /// The show's name, from whichever of its items was held.
    static func showName(of item: BaseItem) -> String {
        item.isSeries ? item.title : (item.SeriesName ?? item.title)
    }

    /// Every way in asks first: from the last watched episode, or from the
    /// first with the show marked unwatched. See `NextUpChoiceDialog`.
    static func ask(_ item: BaseItem, app: AppModel) {
        guard seriesId(of: item) != nil else { return }
        app.addingToNextUp = item
    }

    static func add(_ item: BaseItem, from start: JellyfinClient.NextUpStart, client: JellyfinClient, app: AppModel) async {
        guard let seriesId = seriesId(of: item) else { return }
        let name = showName(of: item)
        do {
            if let episode = try await client.addToNextUp(seriesId: seriesId, from: start) {
                let at = episode.episodeLabel.map { " at \($0)" } ?? ""
                // Started already, it's Continue Watching's to show unless
                // Next Up is set to include episodes in progress.
                if episode.userData.positionTicks > 0, !Preferences.shared.nextUpIncludesInProgress {
                    app.toast("\(name) is partway through\(at), so it's in Continue Watching", tone: .ok)
                } else {
                    app.toast("Added \(name) to Next Up\(at)", tone: .ok)
                }
                ItemMutations.shared.changed()
            } else if start == .lastWatched {
                app.toast("Every episode of \(name) has been watched — add it from the first episode instead", tone: .error)
            } else {
                app.toast("\(name) has no episodes to add", tone: .error)
            }
        } catch APIError.server(let status, _) where status == 404 {
            app.toast("This server is too old to add shows to Next Up", tone: .error)
        } catch {
            app.toast("Couldn't add \(name) to Next Up", tone: .error)
        }
    }
}

/// The question every "Add to Next Up" asks: where to pick the show up.
/// Starting over is the destructive choice — it wipes what has been watched
/// on the server — so it is the red one. Shown by whichever window or screen
/// is in front (`isMine`), as `AppModel.pendingAlert` is.
struct NextUpChoiceDialog: ViewModifier {
    var isMine: Bool

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    func body(content: Content) -> some View {
        content.confirmationDialog(
            app.addingToNextUp.map { "Add \(NextUpAdding.showName(of: $0)) to Next Up" } ?? "",
            isPresented: Binding(
                get: { app.addingToNextUp != nil && isMine },
                set: { if !$0 { app.addingToNextUp = nil } }
            ),
            titleVisibility: .visible,
            presenting: app.addingToNextUp
        ) { item in
            Button("Add from Last Watched Episode") {
                app.addingToNextUp = nil
                Task { await NextUpAdding.add(item, from: .lastWatched, client: client, app: app) }
            }
            .accessibilityIdentifier(TestID.Shell.nextUpFromLastWatched)
            Button("Add from First Episode", role: .destructive) {
                app.addingToNextUp = nil
                Task { await NextUpAdding.add(item, from: .firstEpisode, client: client, app: app) }
            }
            .accessibilityIdentifier(TestID.Shell.nextUpFromFirstEpisode)
            Button("Cancel", role: .cancel) { app.addingToNextUp = nil }
                .accessibilityIdentifier(TestID.Shell.nextUpCancel)
        } message: { _ in
            Text("From the first episode marks every episode unwatched on the server, and clears play counts and saved positions.")
        }
    }
}

extension View {
    func nextUpChoiceDialog(isMine: Bool) -> some View {
        modifier(NextUpChoiceDialog(isMine: isMine))
    }
}

/// Reloads a page when something changes — at once if the page is on
/// screen, otherwise the next time it is.
///
/// A navigation stack keeps every page under the top one alive, and a tab
/// keeps its pages when another tab is showing. So one "mark watched" used to
/// reload the episode, the season under it, the series under that, the
/// library grid and Home all at once: a dozen requests for pages nobody could
/// see, each of which reloads again when it is next shown anyway. Now a page
/// that is out of sight notes the change and reloads once, when it comes back.
private struct ReloadWhenItemsChange: ViewModifier {
    let reload: () async -> Void

    @State private var isVisible = false
    @State private var changedWhileHidden = false

    func body(content: Content) -> some View {
        content
            .onChange(of: ItemMutations.shared.revision) { _, _ in
                if isVisible {
                    Task { await reload() }
                } else {
                    changedWhileHidden = true
                }
            }
            .onAppear {
                isVisible = true
                guard changedWhileHidden else { return }
                changedWhileHidden = false
                Task { await reload() }
            }
            .onDisappear { isVisible = false }
    }
}

#if os(iOS)
/// How far the press-and-hold preview reaches past the view it lifts — see
/// `itemContextMenu`.
private let contextMenuPreviewMargin: CGFloat = 8
#endif

extension View {
    /// Ask the server again once a press-and-hold menu changes something.
    func reloadWhenItemsChange(_ reload: @escaping () async -> Void) -> some View {
        modifier(ReloadWhenItemsChange(reload: reload))
    }

    /// The press-and-hold menu for one item from the server.
    ///
    /// `allowsOpen` is off where the thing being held *is* the page's own way
    /// in — a poster whose tap already opens the title page doesn't need a
    /// menu entry saying so. `removesFromNextUp` is on for the rows that are
    /// Next Up: the entry only means something where the show is being shown
    /// *because* it is next up.
    func itemContextMenu(_ item: BaseItem, allowsOpen: Bool = false, removesFromNextUp: Bool = false) -> some View {
        #if os(iOS)
        // The lifted preview is cut to a rounded rectangle the size of the
        // view, and a card's last line of text runs to its bottom edge: the
        // corners took the ends off the line of facts under a poster. So the
        // preview is drawn with a margin round it, which the negative padding
        // after takes back out of the layout. Nothing about where the press
        // lands changes — the margin is empty, and an empty view isn't hit.
        padding(contextMenuPreviewMargin)
            .contentShape(
                .contextMenuPreview,
                RoundedRectangle(cornerRadius: Theme.cornerRadius + contextMenuPreviewMargin, style: .continuous)
            )
            .contextMenu { ItemMenu(item: item, allowsOpen: allowsOpen, removesFromNextUp: removesFromNextUp) }
            .padding(-contextMenuPreviewMargin)
        #else
        contextMenu { ItemMenu(item: item, allowsOpen: allowsOpen, removesFromNextUp: removesFromNextUp) }
        #endif
    }
}

// MARK: - The menu

/// The actions themselves. Ordered as they are read rather than as they were
/// written: start it, find it, change what the server thinks of it, put it on
/// the device. Anything an item can't do simply isn't there — an entry that is
/// present and does nothing is worse than one that is missing.
struct ItemMenu: View {
    let item: BaseItem
    var allowsOpen: Bool = false
    var removesFromNextUp: Bool = false

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(PlayerModel.self) private var player
    @Environment(Preferences.self) private var prefs
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    /// A channel is a stream and nothing else: no progress, no watched state,
    /// nothing to download. It gets the one action that means anything.
    private var isChannel: Bool { item.kind == "TvChannel" }

    /// Whether this item is media rather than a shelf of it.
    private var isPlayableItself: Bool { !item.isFolderLike && !isChannel }

    var body: some View {
        if isChannel {
            channelActions
        } else {
            playActions
            placeActions
            stateActions
            #if !os(tvOS)
            downloadActions
            #endif
            serverDeleteAction
        }
    }

    // MARK: Off the server

    /// Last and red. Shown from what is already known (the server's own
    /// word on the item, the Seerr account's rights); which ways are really
    /// open is found when it is pressed, and asked about then.
    @ViewBuilder
    private var serverDeleteAction: some View {
        if ServerDeleting.mightDelete(item, seerr: SeerrClient.shared) {
            Divider()
            Button(role: .destructive) {
                Task { await ServerDeleting.ask(item, client: client, seerr: SeerrClient.shared, app: app) }
            } label: {
                Label("Delete from Server…", systemImage: "trash")
            }
            .accessibilityIdentifier(TestID.Item.menuDeleteFromServer)
        }
    }

    @ViewBuilder
    private var channelActions: some View {
        Button { playChannel() } label: {
            Label("Watch", systemImage: "play.fill")
        }
        .accessibilityIdentifier(TestID.Item.menuWatchChannel)
        // A playlist channel has no item on the server behind it, so there is
        // nothing to star. See `IPTVSource`.
        if item.ExternalStreamURL == nil { favoriteButton }
    }

    // MARK: Playing

    @ViewBuilder
    private var playActions: some View {
        if isPlayableItself {
            Button {
                Task { await player.play(item: item) }
            } label: {
                Label(item.progressFraction != nil ? "Resume" : "Play", systemImage: "play.fill")
            }
            .macShortcut(.return, modifiers: .command)
            .accessibilityIdentifier(TestID.Item.menuPlay)
            // Only where there is something to go back past. On anything not
            // started this is the button above it under a second name.
            if item.progressFraction != nil {
                Button {
                    Task { await player.play(item: item, options: StreamOptions(resume: false)) }
                } label: {
                    Label("Play from Beginning", systemImage: "gobackward")
                }
                .accessibilityIdentifier(TestID.Item.menuPlayFromBeginning)
            }
            #if !os(tvOS)
            // The queue — see `PlayerModel.queueNext`. Not a channel: live
            // has no end for the next thing to follow.
            if !isChannel, !item.isAudio {
                queueActions([item])
            }
            #endif
        } else if item.isSeries || item.isSeason {
            // A show has no media of its own; what it means by "play" is the
            // episode you are up to, which only the server can name. Resolved
            // when the button is pressed rather than when the menu is built —
            // a menu that costs a request per card to *open* is not worth
            // having.
            Button {
                Task { await playNext() }
            } label: {
                Label("Play Next Episode", systemImage: "play.fill")
            }
            .macShortcut(.return, modifiers: .command)
            .accessibilityIdentifier(TestID.Item.menuPlayNextEpisode)
            #if !os(tvOS)
            // A season's episodes, in order, as one entry each — resolved
            // when the button is pressed, like Play Next Episode above.
            if item.isSeason {
                Button {
                    Task { await queueSeason(next: true) }
                } label: {
                    Label("Play Season Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .accessibilityIdentifier(TestID.Item.menuPlaySeasonNext)
                Button {
                    Task { await queueSeason(next: false) }
                } label: {
                    Label("Play Season Later", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
                .accessibilityIdentifier(TestID.Item.menuPlaySeasonLater)
            }
            #endif
        }
    }

    #if !os(tvOS)
    @ViewBuilder
    private func queueActions(_ items: [BaseItem]) -> some View {
        Button {
            player.queueNext(items)
            app.toast("Playing next", tone: .ok)
        } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        .accessibilityIdentifier(TestID.Item.menuPlayNext)
        Button {
            player.queueLater(items)
            app.toast("Added to Up Next", tone: .ok)
        } label: {
            Label("Play Later", systemImage: "text.line.last.and.arrowtriangle.forward")
        }
        .accessibilityIdentifier(TestID.Item.menuPlayLater)
    }

    private func queueSeason(next: Bool) async {
        guard let seriesId = item.SeriesId ?? item.ParentId else { return }
        let episodes = (try? await client.episodes(seriesId: seriesId, seasonId: item.Id)) ?? []
        guard !episodes.isEmpty else {
            app.toast("Nothing to queue here yet", tone: .error)
            return
        }
        if next { player.queueNext(episodes) } else { player.queueLater(episodes) }
        app.toast(next ? "Playing the season next" : "Added the season to Up Next", tone: .ok)
    }
    #endif

    /// Where the next episode comes from, in the order the answer gets less
    /// specific: what the server has queued for the show, else the first
    /// episode nobody has watched, else the opener.
    private func playNext() async {
        let seriesId = item.isSeries ? item.Id : (item.SeriesId ?? item.ParentId)
        guard let seriesId else { return }
        if item.isSeries, let next = try? await client.seriesNextUp(seriesId: seriesId) {
            await player.play(item: next)
            return
        }
        let seasonId = item.isSeason ? item.Id : nil
        let episodes = (try? await client.episodes(seriesId: seriesId, seasonId: seasonId)) ?? []
        guard let target = episodes.first(where: { !$0.userData.played }) ?? episodes.first else {
            app.toast("Nothing to play here yet", tone: .error)
            return
        }
        await player.play(item: target)
    }

    private func playChannel() {
        if let raw = item.ExternalStreamURL, let url = URL(string: raw) {
            player.playExternal(
                title: item.title,
                subtitle: item.CurrentProgram?.Name ?? "",
                artworkURL: Artwork.channelLogo(item, width: 600),
                streamURL: url,
                channel: item
            )
        } else {
            Task { await player.play(item: item, options: StreamOptions(resume: false, live: true)) }
        }
    }

    // MARK: Getting there

    /// The levels around this one. An episode found on Home is an episode with
    /// no context at all — which show, which season, what came before it — and
    /// these are the two questions a card like that provokes.
    @ViewBuilder
    private var placeActions: some View {
        if allowsOpen {
            Button {
                app.push(.item(item.Id))
            } label: {
                Label(detailsLabel, systemImage: "info.circle")
            }
            .accessibilityIdentifier(TestID.Item.menuDetails)
        }
        #if os(macOS)
        // Its own window, with its own Back — see `ItemWindow`.
        Button {
            openWindow(id: ItemWindow.id, value: item.Id)
        } label: {
            Label("Open in New Window", systemImage: "macwindow.badge.plus")
        }
        .keyboardShortcut("o", modifiers: [.command, .option])
        .accessibilityIdentifier(TestID.Item.menuOpenInNewWindow)
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.title, forType: .string)
        } label: {
            Label("Copy Title", systemImage: "doc.on.doc")
        }
        .accessibilityIdentifier(TestID.Item.menuCopyTitle)
        #endif
        if item.isEpisode {
            if let seriesId = item.SeriesId, !seriesId.isEmpty {
                Button {
                    app.navigate(to: .item(seriesId))
                } label: {
                    #if os(macOS)
                    // A Mac menu has no subtitle line; the show's name is what
                    // the title bar of the page it opens will say.
                    Label("Go to Show", systemImage: "tv")
                    #else
                    // The name goes underneath as the menu's subtitle, which
                    // truncates; in the title it wrapped, and "Go to Abbott
                    // Elementary" on two lines made one row twice the height of
                    // its neighbours.
                    Text("Go to Show")
                    if let name = item.SeriesName, !name.isEmpty { Text(name) }
                    Image(systemName: "tv")
                    #endif
                }
                .accessibilityIdentifier(TestID.Item.menuGoToShow)
            }
            if let seasonId = item.SeasonId, !seasonId.isEmpty {
                Button {
                    app.navigate(to: .item(seasonId))
                } label: {
                    Label(seasonLabel, systemImage: "rectangle.stack")
                }
                .accessibilityIdentifier(TestID.Item.menuGoToSeason)
            }
        }
    }

    /// "Get Info" is what a Mac calls the page about a thing; a phone calls
    /// it the details.
    private var detailsLabel: String {
        #if os(macOS)
        "Get Info"
        #else
        item.isEpisode ? "Episode Details" : "Details"
        #endif
    }

    /// Season zero is where Jellyfin files specials, which is never what
    /// "Season 0" means to anyone reading it.
    private var seasonLabel: String {
        if let name = item.SeasonName, !name.isEmpty { return "Go to \(name)" }
        guard let number = item.ParentIndexNumber else { return "Go to Season" }
        return number == 0 ? "Go to Specials" : "Go to Season \(number)"
    }

    // MARK: What the server thinks

    @ViewBuilder
    private var stateActions: some View {
        favoriteButton

        Button {
            Task { await toggleWatched() }
        } label: {
            Label(watchedLabel, systemImage: item.userData.played ? "arrow.uturn.backward.circle" : "checkmark.circle")
        }
        .macShortcut("u", modifiers: [.command, .shift])
        .accessibilityIdentifier(TestID.Item.menuWatched)

        // Taking a show off Next Up, on the server, without marking anything
        // watched — see `JellyfinClient.removeFromNextUp`.
        if removesFromNextUp, item.isEpisode, let seriesId = item.SeriesId, !seriesId.isEmpty {
            Button {
                Task { await NextUpAdding.remove(item, seriesId: seriesId, client: client, app: app, prefs: prefs) }
            } label: {
                Label("Remove from Next Up", systemImage: "eye.slash")
            }
            .accessibilityIdentifier(TestID.Item.menuRemoveFromNextUp)
        }

        // The other way: a show onto Next Up, on the server — see
        // `JellyfinClient.addToNextUp`. Not on the Next Up row itself, where
        // the show already is.
        if !removesFromNextUp, NextUpAdding.seriesId(of: item) != nil {
            Button {
                NextUpAdding.ask(item, app: app)
            } label: {
                Label(item.isSeries ? "Add to Next Up" : "Add Show to Next Up", systemImage: "text.badge.plus")
            }
            .accessibilityIdentifier(TestID.Item.menuAddToNextUp)
        }
    }

    /// A show or a season is marked whole, and saying so is the difference
    /// between a useful shortcut and an alarming one.
    private var watchedLabel: String {
        if item.userData.played { return item.isFolderLike ? "Mark All as Unwatched" : "Mark as Unwatched" }
        return item.isFolderLike ? "Mark All as Watched" : "Mark as Watched"
    }

    private var favoriteButton: some View {
        Button {
            Task { await toggleFavorite() }
        } label: {
            Label(
                item.userData.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                systemImage: item.userData.isFavorite ? "star.slash" : "star"
            )
        }
        .macShortcut("d", modifiers: .command)
        .accessibilityIdentifier(TestID.Item.menuFavorite)
    }

    private func toggleFavorite() async {
        let next = !item.userData.isFavorite
        do {
            try await client.setFavorite(item.Id, favorite: next)
            ItemMutations.shared.changed()
        } catch {
            app.toast("Couldn't update favorites", tone: .error)
        }
    }

    private func toggleWatched() async {
        let next = !item.userData.played
        do {
            try await client.markPlayed(item.Id, played: next)
            ItemMutations.shared.changed()
        } catch {
            app.toast("Couldn't update watched state", tone: .error)
        }
    }

    // MARK: Onto the device

    #if !os(tvOS)
    /// Downloads, for the one item being held — a whole series or a whole
    /// season is a decision with a size attached, and that belongs on the page
    /// where the size can be shown. See `ItemDetailView.downloadMenu`.
    @ViewBuilder
    private var downloadActions: some View {
        if isPlayableItself {
            // By what it is, not by id alone: one the server has given a new
            // id is still on the device under its old one.
            if DownloadManager.shared.status(matching: item) == .complete {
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
                .accessibilityIdentifier(TestID.Item.menuShowInFinder)
                #endif
                Button(role: .destructive) {
                    DownloadManager.shared.delete(DownloadManager.shared.downloadedId(matching: item) ?? item.Id)
                    app.toast("Download deleted", tone: .ok)
                } label: {
                    Label("Delete Download", systemImage: "trash")
                }
                .accessibilityIdentifier(TestID.Item.menuDeleteDownload)
            } else if DownloadManager.shared.transferState(of: item.Id) != nil {
                Button {
                    app.show(.downloads)
                } label: {
                    Label("Show Download Progress", systemImage: "arrow.down.circle.dotted")
                }
                .accessibilityIdentifier(TestID.Item.menuShowDownloadProgress)
                // Download again: forgotten it was on its way, or wanted at
                // another rung. A way to stop, first so a long list of rungs
                // never pushes it out of sight, then the rungs under a warning
                // that choosing one starts over.
                Menu {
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
                        .accessibilityIdentifier(TestID.Item.menuStopDownload)
                    }
                    Section {
                        downloadVersions { item, version in
                            TranscodeGatedChoices(choices: DownloadQualities.choices(for: item.MediaSources?.first),
                                                  converts: { !$0.original },
                                                  lineId: TestID.Transcode.itemMenuDownload,
                                                  downloads: true,
                                                  downloadLineId: TestID.Transcode.itemMenuDownloadRefused) { quality in
                                Button { MenuChoice.act { download(quality, version, replacing: true) } } label: {
                                    #if os(macOS)
                                    DownloadChoiceLabel(quality.label, size: sizeText(item, quality, startingOver: true))
                                    #else
                                    DownloadChoiceLabel(quality.menuLabel, size: sizeText(item, quality, startingOver: true))
                                    #endif
                                }
                                .accessibilityIdentifier(TestID.Item.menuDownloadQuality(TestID.key(quality.label)))
                            }
                        }
                    } header: {
                        Text(DownloadRedo.warning)
                    }
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .accessibilityIdentifier(TestID.Item.menuDownload)
            } else {
                Menu {
                    downloadVersions { item, version in
                        #if os(macOS)
                        // A Mac menu is as wide as its widest row, so the full
                        // labels fit. A picker rather than buttons: the rungs are
                        // one choice among alternatives, which is what a picker
                        // says, and inline it draws as plain rows. Nothing is
                        // ticked because nothing is chosen yet.
                        Picker("Download", selection: Binding<DownloadQuality?>(
                            get: { nil },
                            set: { if let quality = $0 { download(quality, version) } }
                        )) {
                            ForEach(DownloadQualities.choices(for: item.MediaSources?.first)) { quality in
                                DownloadChoiceLabel(quality.label, size: sizeText(item, quality))
                                    .accessibilityIdentifier(TestID.Item.menuDownloadQuality(TestID.key(quality.label)))
                                    .tag(Optional(quality))
                                    // Everything but Original is the server
                                    // converting video.
                                    .transcodeGated(TranscodeAccess.shared.rights.downloadRefusal(original: quality.original) != nil)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        if !TranscodeAccess.shared.rights.downloads {
                            DownloadUnavailableMenuLine(id: TestID.Transcode.itemMenuDownloadRefused)
                        } else if !TranscodeAccess.shared.rights.video {
                            TranscodeUnavailableMenuLine(id: TestID.Transcode.itemMenuDownload)
                        }
                        #else
                        // The short labels: a press-and-hold menu is a fixed,
                        // narrow width, and "1080p · 9 Mbps (transcoded)" wrapped
                        // every row onto two lines — six rows became twelve, taller
                        // than a small phone has room for under the row being held.
                        TranscodeGatedChoices(choices: DownloadQualities.choices(for: item.MediaSources?.first),
                                              converts: { !$0.original },
                                              lineId: TestID.Transcode.itemMenuDownload,
                                              downloads: true,
                                              downloadLineId: TestID.Transcode.itemMenuDownloadRefused) { quality in
                            Button { MenuChoice.act { download(quality, version) } } label: {
                                DownloadChoiceLabel(quality.menuLabel, size: sizeText(item, quality))
                            }
                            .accessibilityIdentifier(TestID.Item.menuDownloadQuality(TestID.key(quality.label)))
                        }
                        #endif
                    }
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .accessibilityIdentifier(TestID.Item.menuDownload)
            }
        }
    }

    /// The versions first, where the title is known to have several, each
    /// with its own qualities. A grid's item has no files; the library copy
    /// or a page that has shown the title may, and where nothing does the
    /// question is put once a quality is chosen (`queueDownload`).
    private func downloadVersions<Rows: View>(
        @ViewBuilder rows: @escaping (BaseItem, DownloadVersionChoice?) -> Rows
    ) -> some View {
        DownloadVersionMenus(items: [DownloadSizes.shared.best(item)],
                             id: { TestID.Item.menuDownloadVersion($0.id) }) { items, version in
            rows(items.first ?? item, version)
        }
    }

    /// About what this would add at `quality`, from the item as the grid has
    /// it, the library copy, or a page that has shown it. A grid's item has
    /// no file, so without either of those an encode's size is all there is.
    private func sizeText(_ item: BaseItem, _ quality: DownloadQuality, startingOver: Bool = false) -> String? {
        DownloadSizes.text(DownloadSizes.shared.bytes([item], quality: quality, startingOver: startingOver))
    }

    /// The same disk-space gate the detail page applies, reporting rather than
    /// asking: a context menu is dismissed by the press that chose the item, so
    /// there is nothing left on screen to put a dialog on top of. What it can
    /// do is refuse for a stated reason and name a rung that would fit.
    ///
    /// `replacing`: a rung chosen for an item already on its way, which is
    /// stopped and started over after the same space check.
    private func download(_ quality: DownloadQuality, _ version: DownloadVersionChoice?, replacing: Bool = false) {
        Task { await queueDownload(quality, version, replacing: replacing) }
    }

    private func queueDownload(_ quality: DownloadQuality, _ version: DownloadVersionChoice?,
                               replacing: Bool = false) async {
        guard DownloadManager.shared.mayDownload else {
            return app.toast(DownloadManager.refusedNote, tone: .error)
        }
        // Grids and shelves leave the media sources out of what they ask for
        // (see `JellyfinClient.listFields`), and a download needs them: which
        // file the server holds decides whether it can come down as it is, and
        // what it weighs. Without them a request for the original would be
        // quietly turned into a transcode. So the item is asked for whole first.
        var item = self.item
        if !item.isAudio, item.MediaSources?.isEmpty != false {
            guard let full = try? await client.item(item.Id) else {
                app.toast("Couldn't reach the server to start that download", tone: .error)
                return
            }
            item = full
        }
        let versions = DownloadVersions.choices(for: [item])
        if !versions.isEmpty {
            guard let version, let chosen = version.find(in: item) else {
                app.choosingDownloadVersion = DownloadVersionQuestion(
                    title: "Which version do you want to download?", choices: versions
                ) { download(quality, $0, replacing: replacing) }
                return
            }
            item = chosen
        }
        if let verdict = DownloadManager.checkSpace(for: [item], quality: quality), !verdict.fits {
            // Not a rung the server won't make for this account.
            let offered = verdict.alternatives.first { $0.original || TranscodeAccess.shared.rights.video }
            let alternative = offered.map { " Try \($0.label)." } ?? ""
            let message = "Needs about \(Format.bytes(verdict.needed)) and there is \(Format.bytes(verdict.free)) free."
                + alternative
            #if os(macOS)
            app.presentAlert(title: "Not Enough Disk Space", message: message)
            #else
            app.toast(message, tone: .error)
            #endif
            return
        }
        if replacing, DownloadManager.shared.restart(item: item, quality: quality) {
            let queued = JellyfinClient.effectiveQuality(item: item, quality: quality)
            app.toast("Downloading again · \(queued.label)" + DownloadManager.shared.pausedNote, tone: .ok)
            return
        }
        guard DownloadManager.shared.enqueue(item: item, quality: quality) else {
            if DownloadManager.shared.mayDownload {
                app.toast("Already downloaded or on its way", tone: .ok)
            } else {
                app.toast(DownloadManager.refusedNote, tone: .error)
            }
            return
        }
        // The rung the download will actually use, which is the original file
        // when the encode would have been the larger of the two. Saying "1080p ·
        // 9 Mbps" here and then showing "Original quality" on the Downloads
        // screen a second later reads as a bug.
        let queued = JellyfinClient.effectiveQuality(item: item, quality: quality)
        app.toast("Queued \(item.title) · \(queued.label)" + DownloadManager.shared.pausedNote, tone: .ok)
    }
    #endif
}

// MARK: - Key equivalents

extension View {
    /// The shortcut the Item menu gives this action, so the context menu shows
    /// the same key beside the same words. Mac only: a phone's menu has no
    /// column for it, and the shortcut would be live on an iPad keyboard
    /// while the menu was open, which is not what the Item menu promises.
    @ViewBuilder
    func macShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        #if os(macOS)
        keyboardShortcut(key, modifiers: modifiers)
        #else
        self
        #endif
    }
}
