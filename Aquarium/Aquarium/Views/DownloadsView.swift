//  Downloads: what's on this device, what's transferring, what's waiting, and
//  what failed. Everything here works with no server at all.
//
//  What is already downloaded is presented the way the rest of the app presents
//  a library — a grid of posters, one per show and one per film — rather than as
//  a list of every episode title. A show opens into its own page, which is where
//  its seasons, its episodes and the delete controls for both live.

import SwiftUI

#if !os(tvOS)

struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(PlayerModel.self) private var player
    @Environment(Preferences.self) private var prefs

    @State private var downloads = DownloadManager.shared
    @State private var isSyncing = false
    /// Whether this page is the one on screen — see `holdScreen`.
    @State private var isShowing = false
    @State private var pendingDeletion: DownloadDeletion?
    /// The show whose poster is asking before it deletes. Kept apart from
    /// `pendingDeletion` so the confirmation hangs off that poster: on an
    /// iPhone it's a popover now, and one attached to the page pointed at
    /// the middle of the screen whichever show it was about.
    @State private var deletingShow: DownloadSeries.ID?
    /// How wide a poster tile came out in the grid. A tile that fills its
    /// column has no width of its own, and the long-press preview is laid
    /// out alone, with no column to fill: given nothing it fell back to the
    /// artwork's ideal size, which is next to none, and the poster lifted as
    /// a sliver. Every tile in the grid is the same width, so one will do.
    @State private var tileWidth: CGFloat?

    #if os(iOS)
    /// Download All Music, in its two steps: the library being read, and then
    /// what was found, waiting on a yes.
    @State private var musicSweep: (found: Int, total: Int)?
    @State private var allMusicPlan: AllMusicPlan?

    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isCompact: Bool { sizeClass == .compact }
    #else
    private var isCompact: Bool { false }
    #endif

    /// How many rows of a list that can run to thousands are drawn.
    private static let listPreview = 25

    // All from one pass over the records, kept until they change — see
    // `DownloadManager.tally`.
    private var running: [DownloadRecord] { downloads.tally.running }
    private var failed: [DownloadRecord] { downloads.tally.failed }
    /// Finished, and being checked or fixed — or waiting to be made again.
    private var finishing: [DownloadRecord] { downloads.finishingRecords }
    private var completeCount: Int { downloads.tally.completeCount }

    private var series: [DownloadSeries] { DownloadGroups.current().series }
    private var films: [DownloadRecord] { DownloadGroups.current().films }

    /// The volume's free space, asked of the file system when the page opens
    /// and when a download finishes or goes — not on every redraw, which is
    /// what reading it in `body` did.
    @State private var freeSpace: Int64?

    var body: some View {
        #if os(macOS)
        // A list, a grid and a toolbar — see `DownloadsView+Mac.swift`. The
        // records, the grouping, the tiles and the confirmation below are
        // shared with it.
        MacDownloadsView()
        #else
        phoneBody
        #endif
    }

    /// What the Sync button's toast says. Items the server no longer has are
    /// named as such: "couldn't reach the server" was the only other thing
    /// it knew how to say, and was said of a download whose film had been
    /// replaced on the server, sync after sync.
    static func syncMessage(_ result: OfflineProgress.Result) -> String {
        func items(_ n: Int) -> String { "\(n) item\(n == 1 ? "" : "s")" }
        var parts: [String] = []
        if result.synced > 0 { parts.append("Synced \(items(result.synced)) to Jellyfin") }
        if result.gone > 0 {
            parts.append(
                result.gone == 1
                    ? "1 item is no longer on the server; its watch state stays on this device"
                    : "\(result.gone) items are no longer on the server; their watch state stays on this device"
            )
        }
        if parts.isEmpty { return "Couldn't reach the server to sync" }
        if result.failed > 0 { parts.append("\(items(result.failed)) couldn't be sent") }
        return parts.joined(separator: " · ")
    }

    #if !os(macOS)
    private var phoneBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                summary
                    .testAnchor(TestID.Downloads.summary)
                #if DEBUG
                if TestRuntime.isUITest {
                    Text(downloads.verdictsForTests.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "; ") + ".")
                        .font(.system(size: 4)).lineLimit(1)
                        .accessibilityIdentifier(TestID.Downloads.verdicts)
                }
                #endif

                // Paused with nothing waiting — the system's own stop button
                // does this. Resume is in the card above; this says why
                // anything queued later will sit.
                if downloads.isPaused && downloads.queue.isEmpty {
                    section("Paused") {
                        Text("Downloads are paused. Nothing new starts until they're resumed.")
                            .font(.caption)
                            .foregroundStyle(Theme.textDim)
                    }
                    .testAnchor(TestID.Downloads.pausedSection)
                }

                if !running.isEmpty || !finishing.isEmpty {
                    section("Downloading") {
                        ForEach(running) { record in
                            TransferRow(record: record) {
                                downloads.cancel(record.itemId)
                            }
                        }
                        // The last step of a download, after its bytes: no
                        // button, nothing to decide. See `FinishingRow`.
                        ForEach(finishing) { record in
                            FinishingRow(record: record, phase: downloads.finishingSteps[record.itemId])
                        }
                    }
                    .testAnchor(TestID.Downloads.downloadingSection)
                }

                if !downloads.queue.isEmpty {
                    section("Up next · \(downloads.queue.count.formatted())") {
                        // The head of the queue, not the queue. A music
                        // library is thousands of entries, this stack is not a
                        // lazy one, and every song that finished rebuilt a row
                        // for each of them — the whole app ran at the speed
                        // of that.
                        ForEach(downloads.queue.prefix(Self.listPreview)) { entry in
                            HStack {
                                Image(systemName: entry.isRetry ? "arrow.clockwise" : "clock")
                                    .foregroundStyle(Theme.textDim)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title).lineLimit(1).foregroundStyle(Theme.text)
                                    Text(entry.qualityText).font(.caption).foregroundStyle(Theme.textDim)
                                    // Why the app put it back here itself — a
                                    // dropped connection, a stall — and how long
                                    // it is waiting before asking again.
                                    // Another account's: it waits for that
                                    // account, and says so, unless this one
                                    // starts it for itself.
                                    let held = downloads.heldNote(for: entry)
                                    if let held {
                                        Text(held).font(.caption).foregroundStyle(Theme.warn)
                                            .accessibilityIdentifier(TestID.Downloads.queuedHeldNote(entry.itemId))
                                    } else if let reason = entry.reason {
                                        Text(reason).font(.caption).foregroundStyle(Theme.warn)
                                    }
                                }
                                Spacer()
                                if downloads.isHeld(entry) {
                                    Button("Start") { downloads.startHeld(entry.itemId) }
                                        .buttonStyle(.plain)
                                        .font(.caption)
                                        .foregroundStyle(Theme.accent)
                                        .accessibilityLabel("Start \(entry.title) now")
                                        .accessibilityIdentifier(TestID.Downloads.queuedStart(entry.itemId))
                                }
                                Button("Remove") { downloads.cancelQueued(entry.itemId) }
                                    .buttonStyle(.plain)
                                    .font(.caption)
                                    .foregroundStyle(Theme.danger)
                                    .accessibilityIdentifier(TestID.Downloads.queuedRemove(entry.itemId))
                            }
                            .testAnchor(TestID.Downloads.queued(entry.itemId))
                        }
                        if downloads.queue.count > Self.listPreview {
                            Text("and \((downloads.queue.count - Self.listPreview).formatted()) more waiting")
                                .font(.caption)
                                .foregroundStyle(Theme.textDim)
                                .accessibilityIdentifier(TestID.Downloads.queueMore)
                        }
                        // Pause and Resume are in the card at the top, where
                        // they stay put: under this list they moved every time
                        // a song finished, and a tap meant for Pause landed on
                        // whatever had just slid under it.
                        Button("Clear the queue") {
                            let n = downloads.clearQueue()
                            app.toast("Removed \(n) item\(n == 1 ? "" : "s") from the queue", tone: .ok)
                        }
                        .foregroundStyle(Theme.danger)
                        .font(.caption)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(TestID.Downloads.queueClear)
                    }
                    .testAnchor(TestID.Downloads.queueSection)
                }

                if !failed.isEmpty {
                    section("Failed · \(failed.count.formatted())") {
                        ForEach(failed.prefix(Self.listPreview)) { record in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.title).lineLimit(1).foregroundStyle(Theme.text)
                                    Text(record.errorMessage ?? "Transfer stopped")
                                        .font(.caption)
                                        .foregroundStyle(Theme.danger)
                                        .accessibilityIdentifier(TestID.Downloads.failedMessage(record.itemId))
                                }
                                Spacer()
                                Button("Retry") { downloads.retry(record.itemId) }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier(TestID.Downloads.failedRetry(record.itemId))
                                Button {
                                    downloads.delete(record.itemId)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.danger)
                                .accessibilityIdentifier(TestID.Downloads.failedDelete(record.itemId))
                            }
                            .testAnchor(TestID.Downloads.failed(record.itemId))
                        }
                        if failed.count > Self.listPreview {
                            Text("and \((failed.count - Self.listPreview).formatted()) more")
                                .font(.caption)
                                .foregroundStyle(Theme.textDim)
                                .accessibilityIdentifier(TestID.Downloads.failedMore)
                        }
                        if failed.count > 1 {
                            HStack(spacing: 10) {
                                Button("Retry all \(failed.count)") {
                                    let n = downloads.retryAllFailed()
                                    app.toast("Queued \(n) retr\(n == 1 ? "y" : "ies")", tone: .ok)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier(TestID.Downloads.failedRetryAll)
                                Button("Clear failed", role: .destructive) {
                                    let ids = failed.map(\.itemId)
                                    let n = downloads.delete(ids)
                                    app.toast("Removed \(n) failed download\(n == 1 ? "" : "s")", tone: .ok)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier(TestID.Downloads.failedClear)
                            }
                        }
                    }
                    .testAnchor(TestID.Downloads.failedSection)
                }

                if completeCount == 0, running.isEmpty, downloads.queue.isEmpty, failed.isEmpty {
                    EmptyState(
                        symbol: "arrow.down.circle",
                        title: "Nothing downloaded",
                        message: "Anything you download from a detail page is kept on this device and plays without a server — including when you're offline."
                    )
                    .testAnchor(TestID.Downloads.empty)
                }

                #if os(iOS)
                audioDoors
                watchDoor
                #endif

                // Grouped once rather than once per reference: every read walks
                // and sorts the whole record set.
                let shows = series
                let movies = films

                if !shows.isEmpty {
                    grid(movies.isEmpty ? "On this device" : DownloadGroups.showsHeading) {
                        ForEach(shows) { show in
                            seriesCard(show)
                        }
                    }
                    .testAnchor(TestID.Downloads.showsSection)
                }

                if !movies.isEmpty {
                    grid(shows.isEmpty ? "On this device" : DownloadGroups.moviesHeading) {
                        ForEach(movies) { film in
                            filmCard(film)
                        }
                    }
                    .testAnchor(TestID.Downloads.filmsSection)
                }
            }
            .padding(.vertical, 16)
        }
        .navigationTitle("Downloads")
        .paletteBar()
        .testAnchor(TestID.Downloads.root)
        #if os(iOS)
        .alert(
            allMusicPlan?.title ?? "",
            isPresented: Binding(get: { allMusicPlan != nil }, set: { if !$0 { allMusicPlan = nil } }),
            presenting: allMusicPlan
        ) { plan in
            if plan.fits {
                Button("Download \(plan.fresh.count.formatted()) song\(plan.fresh.count == 1 ? "" : "s")") {
                    Task { await MusicDownloads.download(plan.fresh) }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { plan in
            Text(plan.message)
        }
        #endif
        .task {
            await OfflineProgress.refreshFromServer()
        }
        .task(id: completeCount) {
            freeSpace = await Task.detached(priority: .utility) { DownloadManager.freeSpace() }.value
        }
        #if os(iOS)
        .onAppear {
            isShowing = true
            holdScreen(showing: true)
        }
        .onDisappear {
            isShowing = false
            holdScreen(showing: false)
        }
        .onChange(of: transferring) { _, _ in holdScreen(showing: isShowing) }
        .onChange(of: prefs.downloadsKeepAwake) { _, _ in holdScreen(showing: isShowing) }
        #endif
    }

    // MARK: - Tiles

    private func seriesCard(_ show: DownloadSeries) -> some View {
        let card = DownloadPosterCard(
            title: show.title,
            subtitle: show.subtitle,
            posterURL: show.posterURL,
            width: PosterGrid.cardWidth(wide: false, compact: isCompact),
            unwatched: show.unwatched
        )
        return Button {
            app.push(.downloadedSeries(show.id))
        } label: {
            card
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tileWidth = $0 }
        }
        .buttonStyle(PosterButtonStyle())
        .accessibilityIdentifier(TestID.Downloads.showCard(show.id))
        .contextMenu {
            Button { app.push(.downloadedSeries(show.id)) } label: {
                Label("Open", systemImage: "chevron.right")
            }
            .accessibilityIdentifier(TestID.Downloads.showCardOpen(show.id))
            if let start = show.resumePoint {
                Button { player.playLocal(start) } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .accessibilityIdentifier(TestID.Downloads.showCardPlay(show.id))
            }
            if show.records.count > 1 {
                Button { player.startShuffle(show.records) } label: {
                    Label("Shuffle", systemImage: "shuffle")
                }
                .accessibilityIdentifier(TestID.Downloads.showCardShuffle(show.id))
            }
            Button(role: .destructive) { deletingShow = show.id } label: {
                Label("Delete this show", systemImage: "trash")
            }
            .accessibilityIdentifier(TestID.Downloads.showCardDelete(show.id))
        } preview: {
            card.lifted(width: tileWidth).poster
        }
        .downloadDeletionDialog(Binding(
            get: { deletingShow == show.id ? .series(show) : nil },
            set: { if $0 == nil { deletingShow = nil } }
        )) { ids in
            let n = downloads.delete(ids)
            app.toast("Deleted \(n) download\(n == 1 ? "" : "s")", tone: .ok)
        }
    }

    private func filmCard(_ film: DownloadRecord) -> some View {
        let card = DownloadPosterCard(
            title: film.title,
            subtitle: film.qualityText,
            posterURL: film.artURL ?? film.seriesArtURL,
            width: PosterGrid.cardWidth(wide: false, compact: isCompact),
            progress: film.watchedFraction,
            watched: film.played
        )
        return Button {
            player.playLocal(film)
        } label: {
            card
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tileWidth = $0 }
        }
        .buttonStyle(PosterButtonStyle())
        .accessibilityIdentifier(TestID.Downloads.filmCard(film.itemId))
        .contextMenu {
            Button { player.playLocal(film) } label: {
                Label("Play", systemImage: "play.fill")
            }
            .accessibilityIdentifier(TestID.Downloads.filmCardPlay(film.itemId))
            Button {
                downloads.setPlayed(film.itemId, played: !film.played)
            } label: {
                Label(
                    film.played ? "Mark unwatched" : "Mark watched",
                    systemImage: film.played ? "arrow.uturn.backward.circle" : "checkmark.circle"
                )
            }
            .accessibilityIdentifier(TestID.Downloads.filmCardToggleWatched(film.itemId))
            Button(role: .destructive) { downloads.delete(film.itemId) } label: {
                Label("Delete download", systemImage: "trash")
            }
            .accessibilityIdentifier(TestID.Downloads.filmCardDelete(film.itemId))
        } preview: {
            card.lifted(width: tileWidth).poster
        }
    }

    // MARK: - Music and audiobooks

    #if os(iOS)
    /// The way into the downloaded songs and audiobooks.
    ///
    /// They are counted in "items on this device" above and drawn nowhere
    /// below — the grids are shows and films — so a phone with nothing but
    /// music on it opened this page to a total and an empty screen. A door
    /// each rather than a tile per record: a music library is thousands of
    /// them, and the pages behind these already sort it into artists, albums
    /// and playlists.
    @ViewBuilder
    private var audioDoors: some View {
        let songs = downloads.tally.songs
        let books = downloads.tally.books
        if songs > 0 || books > 0 {
            VStack(spacing: 10) {
                if songs > 0 {
                    audioDoor(
                        "Music", symbol: "music.note",
                        detail: "\(songs.formatted()) song\(songs == 1 ? "" : "s")",
                        route: .downloaded
                    )
                    .accessibilityIdentifier(TestID.Downloads.musicDoor)
                }
                if books > 0 {
                    audioDoor(
                        "Audiobooks", symbol: "book",
                        detail: "\(books.formatted()) audiobook\(books == 1 ? "" : "s")",
                        route: .downloadedBooks
                    )
                    .accessibilityIdentifier(TestID.Downloads.audiobooksDoor)
                }
            }
            .padding(.horizontal, Metrics.gutter)
        }
    }

    /// What is on the Apple Watch, the page that manages it, and a Sync
    /// button that checks the watch against everything it should have.
    @ViewBuilder
    private var watchDoor: some View {
        let link = WatchLink.shared
        if link.isAvailable {
            HStack(spacing: 12) {
                NavigationLink {
                    WatchSettingsView()
                        .clearsBottomChrome()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "applewatch")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                            .frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apple Watch").font(.body.weight(.medium)).foregroundStyle(Theme.text)
                            Text(watchDetail(link))
                                .font(.caption).foregroundStyle(Theme.textDim)
                                .accessibilityIdentifier(TestID.Downloads.watchDetail)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.textDim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(TestID.Downloads.watchDoor)
                Button {
                    link.syncNow()
                    app.toast("Checking the watch against what it should have", tone: .ok)
                } label: {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Sync the watch now")
                .accessibilityIdentifier(TestID.Downloads.watchSync)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, Metrics.gutter)
        }
    }

    /// What is on the watch, and what is still on its way there, both in
    /// files: "12 items · 340 MB · 4 on the way". The second number is the
    /// Transfers page's row count. It used to be "3 of 5 sent are on the
    /// watch", which counted albums and playlists, and no page lists those
    /// beside the files they come to, so it never matched anything.
    private func watchDetail(_ link: WatchLink) -> String {
        var parts: [String] = []
        if let inventory = link.inventory {
            parts.append(inventory.itemCount == 0 ? "Nothing on the watch yet" : "\(inventory.itemCount.formatted()) item\(inventory.itemCount == 1 ? "" : "s") · \(Format.bytes(inventory.totalBytes))")
        } else {
            parts.append("Waiting for the watch")
        }
        if let transfers = link.transfersSummary { parts.append(transfers) }
        return parts.joined(separator: " · ")
    }

    private func audioDoor(_ title: String, symbol: String, detail: String, route: MusicRoute) -> some View {
        Button {
            app.push(.music(route))
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                    Text(detail).font(.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textDim)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    #endif

    // MARK: - Chrome

    @ViewBuilder
    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                // One row where it all fits; on a narrow screen with both
                // buttons up, the buttons go under the text. The menu stays
                // outside, so a change of layout never closes it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        storageText
                        Spacer(minLength: 0)
                        syncButton
                        pauseButton
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        storageText
                        if showsSync || showsPause {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) {
                                    syncButton
                                    pauseButton
                                }
                                VStack(alignment: .leading, spacing: 10) {
                                    syncButton
                                    pauseButton
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                manageMenu
                    .padding(.top, 4)
            }

            #if os(iOS)
            if let sweep = musicSweep {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(sweep.total > 0
                        ? "Reading your music library… \(sweep.found.formatted()) of \(sweep.total.formatted())"
                        : "Reading your music library…")
                        .font(.caption)
                        .foregroundStyle(Theme.textDim)
                }
                .testAnchor(TestID.Downloads.musicSweep)
            }
            #endif

            @Bindable var prefs = prefs
            HStack {
                Text(SettingsCopy.concurrency.name ?? "")
                    .font(.caption)
                    .foregroundStyle(Theme.textDim)
                Picker("", selection: $prefs.downloadConcurrency) {
                    ForEach(1...Preferences.maxDownloadConcurrency, id: \.self) { Text("\($0)").accessibilityIdentifier(TestID.Downloads.concurrency($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)
                .accessibilityIdentifier(TestID.Downloads.concurrencyPicker)
            }

            // "Transcode one at a time" is an advanced setting: Settings →
            // Storage.
            #if os(iOS)
            Toggle(isOn: $prefs.downloadsKeepAwake) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "sun.max.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep screen awake")
                            .font(.subheadline)
                            .foregroundStyle(Theme.text)
                        Text("While this page is open and something is downloading or on its way to the watch, the screen stays on.")
                            .font(.caption)
                            .foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .tint(Theme.accent)
            .accessibilityIdentifier(TestID.Downloads.keepAwake)
            #endif
        }
        .padding(Metrics.gutter)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, Metrics.gutter)
    }

    /// What is on the device and the room left.
    private var storageText: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(completeCount.formatted()) item\(completeCount == 1 ? "" : "s") on this device")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.text)
                .accessibilityIdentifier(TestID.Downloads.itemCount)
            Text(Format.bytes(downloads.totalBytesOnDisk)
                + (freeSpace.map { " · \(Format.bytes($0)) free" } ?? ""))
                .font(.caption)
                .foregroundStyle(Theme.textDim)
                .accessibilityIdentifier(TestID.Downloads.storage)
        }
    }

    private var showsSync: Bool { downloads.pendingSyncCount > 0 }

    /// Sends watched progress kept while offline to the server.
    @ViewBuilder
    private var syncButton: some View {
        if showsSync {
            Button {
                Task {
                    isSyncing = true
                    let result = await OfflineProgress.sync()
                    isSyncing = false
                    app.toast(Self.syncMessage(result), tone: result.failed > 0 ? .error : .ok)
                }
            } label: {
                if isSyncing {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Sync \(downloads.pendingSyncCount)", systemImage: "arrow.triangle.2.circlepath")
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .buttonStyle(.bordered)
            .disabled(isSyncing || client.isOffline)
            .accessibilityIdentifier(TestID.Downloads.sync)
        }
    }

    #if os(iOS)
    /// Whether the switch above has anything to hold the screen on for:
    /// a download running here, or a file on its way to the watch.
    private var transferring: Bool {
        !running.isEmpty || WatchLink.shared.relayItems.contains { $0.stage == .downloading || $0.stage == .sending }
    }

    /// Held while the page is showing, the switch is on and something is
    /// moving; let go the moment any of the three stops. `isShowing` is
    /// the page's own appearance, not the app's: pushed under a show's
    /// page it isn't watching anything.
    private func holdScreen(showing: Bool) {
        ScreenAwake.hold("downloads", showing && prefs.downloadsKeepAwake && transferring)
    }
    #endif

    private var showsPause: Bool { downloads.isPaused || !downloads.queue.isEmpty || !running.isEmpty }

    /// Pause or resume the queue, from the card at the top of the page. It
    /// is shown whenever there is something for it to act on — a transfer
    /// running, entries waiting, or a pause in force — and nowhere else, so
    /// it is always in the same place.
    @ViewBuilder
    private var pauseButton: some View {
        if showsPause {
            Button {
                downloads.setPaused(!downloads.isPaused)
            } label: {
                Label(downloads.isPaused ? "Resume" : "Pause",
                      systemImage: downloads.isPaused ? "play.fill" : "pause.fill")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .tint(downloads.isPaused ? Theme.accent : nil)
            .accessibilityIdentifier(TestID.Downloads.pause)
        }
    }

    /// Clearing space is the one thing this screen exists for that had nowhere
    /// to be done from: everything used to be one row and one trash can at a
    /// time.
    @ViewBuilder
    private var manageMenu: some View {
        // Films and episodes only — see `DownloadManager.Tally.watched`.
        let watched = downloads.tally.watched
        Menu {
            #if os(iOS)
            if offersAllMusic {
                Button {
                    Task { await planAllMusic() }
                } label: {
                    Label("Download All Music", systemImage: "music.note.list")
                    // An account the server won't let download: where it
                    // would be, greyed out, saying so.
                    if !downloads.mayDownload { Text(TranscodeRights.downloadUnavailable) }
                }
                .disabled(musicSweep != nil || !downloads.mayDownload)
                .accessibilityIdentifier(TestID.Downloads.manageDownloadAllMusic)
                Divider()
            }
            #endif
            if !watched.isEmpty {
                Button {
                    pendingDeletion = DownloadDeletion(
                        title: "Delete everything you've watched?",
                        message: "\(watched.count) item\(watched.count == 1 ? "" : "s") · \(Format.bytes(bytes(of: watched)))",
                        confirmLabel: "Delete \(watched.count) download\(watched.count == 1 ? "" : "s")",
                        ids: watched.map(\.itemId)
                    )
                } label: {
                    Label("Delete watched · \(watched.count)", systemImage: "checkmark.circle")
                }
                .accessibilityIdentifier(TestID.Downloads.manageDeleteWatched)
            }
            if !downloads.records.isEmpty {
                Button(role: .destructive) {
                    let all = downloads.records
                    pendingDeletion = DownloadDeletion(
                        title: "Delete every download?",
                        message: "\(all.count) item\(all.count == 1 ? "" : "s") · \(Format.bytes(downloads.totalBytesOnDisk)) will be removed from this device, and anything still queued is cancelled.",
                        confirmLabel: "Delete everything",
                        ids: all.map(\.itemId),
                        clearsQueue: true
                    )
                } label: {
                    Label("Delete all downloads", systemImage: "trash")
                }
                .accessibilityIdentifier(TestID.Downloads.manageDeleteAll)
            }
        } label: {
            Label("Manage downloads", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .font(.title3)
        }
        .disabled(downloads.records.isEmpty && !offersAllMusic)
        .accessibilityIdentifier(TestID.Downloads.manageMenu)
        // On the menu rather than the page, so the popover points at the
        // button that asked for it.
        .downloadDeletionDialog($pendingDeletion) { ids in
            let n = downloads.delete(ids)
            app.toast("Deleted \(n) download\(n == 1 ? "" : "s")", tone: .ok)
        }
    }

    /// Whether there is a music library to download, and a server to download
    /// it from.
    private var offersAllMusic: Bool {
        #if os(iOS)
        app.hasMusic && !client.showsOffline
        #else
        false
        #endif
    }

    #if os(iOS)
    /// Read the whole music library, take out what is already here or on its
    /// way, and put the rest — counted and weighed — in front of the person
    /// before anything is queued. A music library can be bigger than a phone.
    private func planAllMusic() async {
        musicSweep = (0, 0)
        defer { musicSweep = nil }
        switch await AllMusicPlan.make(onProgress: { musicSweep = ($0, $1) }) {
        case .plan(let plan): allMusicPlan = plan
        case .say(let text, let tone): app.toast(text, tone: tone)
        case .nothing: break
        }
    }
    #endif

    private func bytes(of records: [DownloadRecord]) -> Int64 {
        records.reduce(0) { $0 + max($1.receivedBytes, $1.totalBytes) }
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.sectionHeading)
                .foregroundStyle(Theme.text)
            content()
        }
        .padding(.horizontal, Metrics.gutter)
    }

    @ViewBuilder
    private func grid(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Metrics.shelfTitleSpacing) {
            Text(title)
                .font(.sectionHeading)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, Metrics.gutter)
            LazyVGrid(
                columns: PosterGrid.columns(wide: false, compact: isCompact),
                spacing: Metrics.gridRowSpacing
            ) {
                content()
            }
            .padding(.horizontal, Metrics.gutter)
        }
    }
    #endif
}

// MARK: - Download All Music

extension AllMusicPlan {
    enum Outcome {
        case plan(AllMusicPlan)
        /// Nothing to confirm: this is what to say instead.
        case say(String, Toast.Tone)
        case nothing
    }

    /// Read the whole music library, take out what is already here or on its
    /// way, and put the rest — counted and weighed — in front of the person
    /// before anything is queued. A music library can be bigger than a
    /// phone. For the iPhone's and iPad's Downloads page and the Mac's.
    @MainActor
    static func make(onProgress: (_ found: Int, _ total: Int) -> Void) async -> Outcome {
        let downloads = DownloadManager.shared
        guard downloads.mayDownload else { return .say(DownloadManager.refusedNote, .error) }
        let songs: [BaseItem]
        do {
            songs = try await MusicDownloads.everySong(onProgress: onProgress)
        } catch is CancellationError {
            return .nothing
        } catch {
            return .say("Couldn't read the music library: \(error.localizedDescription)", .error)
        }
        guard !songs.isEmpty else { return .say("There's no music on this server", .info) }
        let fresh = songs.filter {
            downloads.record(for: $0.Id)?.status != .complete && !downloads.isQueuedOrRunning($0.Id)
        }
        guard !fresh.isEmpty else {
            return .say("All \(songs.count.formatted()) songs are already on this device or on their way", .ok)
        }
        let original = DownloadQualities.all.first { $0.original } ?? DownloadQualities.all[0]
        return .plan(AllMusicPlan(
            fresh: fresh,
            alreadyHere: songs.count - fresh.count,
            verdict: DownloadManager.checkSpace(for: fresh, quality: original)
        ))
    }
}

/// What a sweep of the music library found, as the confirmation words it.
struct AllMusicPlan {
    /// The songs not on this device and not already queued.
    var fresh: [BaseItem]
    var alreadyHere: Int
    var verdict: DownloadManager.SpaceVerdict?

    var fits: Bool { verdict?.fits ?? true }

    var title: String { fits ? "Download all music?" : "Not enough space" }

    var message: String {
        let count = "\(fresh.count.formatted()) song\(fresh.count == 1 ? "" : "s")"
        let skipped = alreadyHere > 0 ? " \(alreadyHere.formatted()) more are already here or queued." : ""
        guard let verdict else {
            return "\(count) will be queued.\(skipped) Songs added to the server later aren't included — run this again to pick them up."
        }
        if verdict.fits {
            return "\(count), about \(Format.bytes(verdict.needed)). There is \(Format.bytes(verdict.free)) free on this device.\(skipped) Songs added to the server later aren't included — run this again to pick them up."
        }
        return "\(count) would need about \(Format.bytes(verdict.needed)), and there is \(Format.bytes(verdict.free)) free on this device. Albums and playlists can be downloaded one at a time from their menus."
    }
}

// MARK: - Deleting more than one thing at a time

/// A delete that takes more than one file with it, held until it's confirmed.
struct DownloadDeletion: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirmLabel: String
    var ids: [String]
    /// "Delete all" also drops what hasn't started yet.
    var clearsQueue: Bool = false

    static func series(_ show: DownloadSeries) -> DownloadDeletion {
        DownloadDeletion(
            title: "Delete \(show.title)?",
            message: "\(show.subtitle) · \(Format.bytes(show.bytes))",
            confirmLabel: "Delete \(show.records.count) episode\(show.records.count == 1 ? "" : "s")",
            ids: show.records.map(\.itemId)
        )
    }

    static func season(_ season: DownloadSeason, show: String) -> DownloadDeletion {
        let n = season.records.count
        return DownloadDeletion(
            title: "Delete \(season.title) of \(show)?",
            message: "\(n) episode\(n == 1 ? "" : "s") · \(Format.bytes(season.bytes))",
            confirmLabel: "Delete \(n) episode\(n == 1 ? "" : "s")",
            ids: season.records.map(\.itemId)
        )
    }
}

extension View {
    /// The one confirmation both Downloads screens put in front of a bulk
    /// delete. Deleting a season is not undoable and not cheap to redo.
    func downloadDeletionDialog(
        _ pending: Binding<DownloadDeletion?>,
        onConfirm: @escaping ([String]) -> Void
    ) -> some View {
        #if os(macOS)
        // An alert, the way Finder asks before emptying the Trash: the
        // deletion is the default button, Cancel beside it.
        alert(
            pending.wrappedValue?.title ?? "",
            isPresented: Binding(
                get: { pending.wrappedValue != nil },
                set: { if !$0 { pending.wrappedValue = nil } }
            ),
            presenting: pending.wrappedValue
        ) { deletion in
            Button(deletion.confirmLabel.capitalized, role: .destructive) {
                if deletion.clearsQueue { DownloadManager.shared.clearQueue() }
                onConfirm(deletion.ids)
                pending.wrappedValue = nil
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { pending.wrappedValue = nil }
        } message: { deletion in
            Text(deletion.message)
        }
        #else
        confirmationDialog(
            pending.wrappedValue?.title ?? "",
            isPresented: Binding(
                get: { pending.wrappedValue != nil },
                set: { if !$0 { pending.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            presenting: pending.wrappedValue
        ) { deletion in
            Button(deletion.confirmLabel, role: .destructive) {
                if deletion.clearsQueue { DownloadManager.shared.clearQueue() }
                onConfirm(deletion.ids)
                pending.wrappedValue = nil
            }
            .accessibilityIdentifier(TestID.Downloads.deletionConfirm)
            Button("Cancel", role: .cancel) { pending.wrappedValue = nil }
                .accessibilityIdentifier(TestID.Downloads.deletionCancel)
        } message: { deletion in
            Text(deletion.message)
        }
        #endif
    }
}

// MARK: - Tiles

/// A downloaded show or film as a tile — the same shape, size and chrome as the
/// poster cards on Home and in the libraries, built from a record rather than
/// from an item so it draws with no server.
struct DownloadPosterCard: View {
    var title: String
    var subtitle: String
    var posterURL: String?
    var width: CGFloat?
    /// How far into a film you are. Shows carry a count instead.
    var progress: Double?
    var unwatched: Int?
    var watched: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            poster

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(Theme.textDim)
            }
            .frame(maxWidth: width ?? .infinity, alignment: .leading)
        }
    }

    /// The same card at the width it has in the grid, for the long-press
    /// preview: a card that fills its column has no width to lift with —
    /// see `DownloadsView.tileWidth`.
    func lifted(width measured: CGFloat?) -> DownloadPosterCard {
        var card = self
        card.width = card.width ?? measured ?? Metrics.posterWidth
        return card
    }

    /// The artwork alone, badge and all: what a long press lifts. Lifting the
    /// whole card brought the title and subtitle up with it, unbacked and
    /// scaled, over the tiles on either side.
    var poster: some View {
        artwork
            .cardChrome()
            .overlay(alignment: .topTrailing) { badge }
    }

    @ViewBuilder
    private var artwork: some View {
        let picture = ZStack(alignment: .bottom) {
            RemoteImage(url: posterURL.flatMap(URL.init(string:)))

            if let progress, progress > 0.01 {
                ZStack(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.45))
                    Rectangle().fill(Theme.accent)
                        .scaleEffect(x: min(1, max(0, progress)), y: 1, anchor: .leading)
                }
                .frame(height: 3)
            }
        }

        if let width {
            picture.frame(width: width, height: width * 1.5)
        } else {
            picture
                .frame(maxWidth: .infinity)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
        }
    }

    @ViewBuilder
    private var badge: some View {
        Group {
            if let unwatched, unwatched > 0 {
                Text("\(unwatched)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Theme.accentStrong, in: Capsule())
                    .foregroundStyle(.white)
            } else if watched || unwatched == 0 {
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
                    .padding(5)
                    .background(Theme.accentStrong, in: Circle())
                    .foregroundStyle(.white)
            }
        }
        .padding(6)
    }
}

// MARK: - Rows

/// The bar for a transfer whose length nobody knows — which is every transcode,
/// since the server can't say how big a file is until it has finished making it.
///
/// Not `ProgressView()` under a linear style: with no value to draw it renders
/// an empty track, and an empty track on this background is a black rectangle
/// sitting there looking like a transfer stuck at nothing. This says the one
/// true thing instead — something is happening, and how far along is not known.
struct IndeterminateBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var travelling = false

    private static let height: CGFloat = 4
    private static let segment: CGFloat = 0.32

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let run = width * Self.segment
            Capsule()
                .fill(Theme.accent.opacity(0.18))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: run)
                        // Reduced motion gets a still bar rather than a still
                        // *empty* bar: the point is that work is in progress,
                        // and that has to survive the animation being off.
                        .offset(x: reduceMotion ? (width - run) / 2 : (travelling ? width : -run))
                }
                .clipShape(Capsule())
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                        travelling = true
                    }
                }
        }
        .frame(height: Self.height)
        .accessibilityLabel("Downloading")
    }
}

/// The bar for the steps that put a download right: checking it once it is
/// in, fetching again what is missing, downloading it again. Stripes that
/// travel, like the bar a Mac drew for work under way — set apart from the
/// plain bar of a download, so a second pass reads as the app at work on the
/// copy rather than as the download starting over. With `fraction`, the
/// stripes fill that much of the track; without, all of it.
struct CandyCaneBar: View {
    var fraction: Double?
    var label: String = "Fixing"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    static let height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let share = fraction.map { min(1, max(0, $0)) } ?? 1
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.accent.opacity(0.18))
                ZStack {
                    Theme.accent
                    Stripes(phase: phase).fill(.white.opacity(0.38))
                }
                .frame(width: geo.size.width * share)
                .clipShape(Capsule())
                .animation(.easeOut(duration: 0.3), value: share)
            }
        }
        .frame(height: Self.height)
        .onAppear {
            // Still stripes with motion turned off: the colour and the words
            // beside it still say what is going on.
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.7).repeatForever(autoreverses: false)) { phase = 1 }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(fraction.map { "\(Int(($0 * 100).rounded())) percent" } ?? "")
    }

    /// Slanted bands, a band and a gap to each period, slid along by
    /// `phase` of a period so the pattern crawls without a jump.
    struct Stripes: Shape {
        var phase: CGFloat
        var animatableData: CGFloat {
            get { phase }
            set { phase = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let band: CGFloat = 6, period = band * 2, slant = rect.height
            var path = Path()
            var x = -slant - period + phase * period
            while x < rect.maxX + slant {
                path.move(to: CGPoint(x: x, y: rect.maxY))
                path.addLine(to: CGPoint(x: x + band, y: rect.maxY))
                path.addLine(to: CGPoint(x: x + band + slant, y: rect.minY))
                path.addLine(to: CGPoint(x: x + slant, y: rect.minY))
                path.closeSubpath()
                x += period
            }
            return path
        }
    }
}

/// A download whose bytes are all in, on its last step: being read through,
/// having what was missing fetched again, or waiting to be downloaded again
/// once that can be done. Nothing to press — it sees to itself.
struct FinishingRow: View {
    let record: DownloadRecord
    let phase: DownloadManager.Finishing?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.title).lineLimit(1).foregroundStyle(Theme.text)
            CandyCaneBar(label: status)
            HStack {
                Text(record.qualityText).font(.caption).foregroundStyle(Theme.textDim)
                Spacer()
                Text(status)
                    .font(.caption)
                    .foregroundStyle(phase == nil ? Theme.warn : Theme.textDim)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier(TestID.Downloads.finishingStatus(record.itemId))
            }
        }
        .testAnchor(TestID.Downloads.finishing(record.itemId))
    }

    private var status: String { Self.status(phase, fault: record.fault) }

    private static var waitingFor: String {
        let manager = DownloadManager.shared
        return manager.isPaused ? "paused" : manager.heldForWiFi ? "waiting for Wi-Fi" : "waiting for the server"
    }

    static func status(_ phase: DownloadManager.Finishing?, fault: String?) -> String {
        switch phase {
        case .checking: "Checking the download"
        case .fixing(let parts): "Fixing \(parts) part\(parts == 1 ? "" : "s")"
        case .waiting(let parts): "Fixing \(parts) part\(parts == 1 ? "" : "s") — \(waitingFor)"
        case nil: "\(fault ?? "Part of it missing") — it will download again as soon as it can"
        }
    }
}

struct TransferRow: View {
    /// As the list has it. What is drawn is `live`: the byte counts change
    /// twice a second and only this row reads them, so only this row redraws
    /// for them — see `DownloadManager.liveProgress`.
    let listed: DownloadRecord
    var onCancel: () -> Void

    init(record: DownloadRecord, onCancel: @escaping () -> Void) {
        listed = record
        self.onCancel = onCancel
    }

    private var record: DownloadRecord { DownloadManager.shared.live(listed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(record.title).lineLimit(1).foregroundStyle(Theme.text)
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .accessibilityIdentifier(TestID.Downloads.transferCancel(record.itemId))
            }
            if record.isFixing {
                // Fetched again to put the first copy right: part of the
                // fixing, so the fixing's bar.
                CandyCaneBar(fraction: record.fraction)
                    .accessibilityIdentifier(TestID.Downloads.transferProgress(record.itemId))
            } else if let fraction = record.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(Theme.accent)
                    .accessibilityIdentifier(TestID.Downloads.transferProgress(record.itemId))
            } else {
                IndeterminateBar()
                    .accessibilityIdentifier(TestID.Downloads.transferProgress(record.itemId))
            }
            HStack {
                Text(record.qualityText).font(.caption).foregroundStyle(Theme.textDim)
                Spacer()
                Text(record.progressText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textDim)
                    // Digits roll rather than snap as the bytes climb.
                    .contentTransition(.numericText())
                    .animation(.default, value: record.progressText)
                    .accessibilityIdentifier(TestID.Downloads.transferStatus(record.itemId))
            }
            // Why the same episode is downloading a second time. Without this
            // the transfer restarts from nothing for no stated reason, which
            // reads as a fault in the app rather than as the app working
            // around one in what it was sent.
            if let note = record.fixingNote {
                Label(note, systemImage: "arrow.clockwise")
                .font(.caption)
                .foregroundStyle(Theme.warn)
                .accessibilityIdentifier(TestID.Downloads.transferNote(record.itemId))
            } else if let waiting = TransferWaitNote.text(
                for: record, waitingItsTurn: DownloadManager.shared.isWaitingItsTurn(record.itemId)) {
                Label(waiting, systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(Theme.textDim)
                    .accessibilityIdentifier(TestID.Downloads.transferNote(record.itemId))
            }
        }
        .testAnchor(TestID.Downloads.transfer(record.itemId))
    }
}

/// Why a transfer that has fetched nothing yet is not stuck, for its row on
/// either Downloads page. The Mac's row had no such line: a transcode sat
/// at nothing there with no word of why.
enum TransferWaitNote {
    /// Handed to the system with the rest of its batch, which runs a few at
    /// a time. The server hasn't been asked for it.
    static let itsTurn = "Waiting its turn"
    /// A transcode at 0% is the server encoding, not the app stuck: Jellyfin
    /// starts ffmpeg on the first request and the first segment of a 1080p
    /// encode can be a minute coming — longer after a force quit, which
    /// throws the encode away and starts it again. Unexplained, that minute
    /// is exactly when people force-quit the app, which starts it over.
    static let encoding = "Waiting for the server to encode the start — this can take a minute"

    /// A stream with no segment yet: the only bytes are its playlists. By
    /// bytes as well as by the loaded share, because the share is what the
    /// task has reported, and after a relaunch or a trip to the background
    /// it has reported nothing while the package on disk is nearly whole —
    /// the row read 96% over "waiting for the server to encode the start".
    static func awaitingEncode(_ record: DownloadRecord) -> Bool {
        record.transport == .hls && (record.loadedFraction ?? 0) == 0 && record.receivedBytes < 512 << 10
    }

    static func text(for record: DownloadRecord, waitingItsTurn: @autoclosure () -> Bool) -> String? {
        guard awaitingEncode(record) else { return nil }
        return waitingItsTurn() ? itsTurn : encoding
    }
}

struct DownloadedRow: View {
    let record: DownloadRecord
    /// False under a series-and-season heading, which has already said which
    /// show and which season this is.
    var showsContext: Bool = true
    /// The show's poster, for an episode whose own thumbnail the server never
    /// had — better than an empty rectangle, and only ever a last resort.
    var fallbackPosterURL: String?
    var onPlay: () -> Void
    var onDelete: () -> Void
    var onToggleWatched: () -> Void

    /// "The Bear S01E03 · System" everywhere the row stands alone; "3. System"
    /// under a heading that already carries the rest.
    private var displayTitle: String {
        guard !showsContext, record.isEpisode else { return record.title }
        let number = record.episode.map { "\($0). " } ?? ""
        return number + record.name
    }

    /// The same title for the eye: a row standing alone names an episode's
    /// show, which one it is and what it is called, each set as it is on a
    /// card — see `TitleRole`.
    private var styledTitle: Text {
        guard showsContext, record.isEpisode, let series = record.series, !series.isEmpty else {
            return Text(displayTitle).foregroundStyle(Theme.text)
        }
        return EpisodeLine.text(
            show: series,
            label: BaseItem.episodeLabel(season: record.season, episode: record.episode),
            episode: record.name,
            font: .body
        )
    }

    /// An episode is a 16:9 still of that episode; a film is its portrait
    /// poster. Drawing an episode as a poster meant borrowing the show's, and
    /// then every row of a season was the same picture.
    @ViewBuilder
    private var thumbnail: some View {
        let fallback = (record.seasonArtURL ?? fallbackPosterURL ?? record.seriesArtURL)
            .flatMap(URL.init(string:))
        let picture = RemoteImage(
            url: record.artURL.flatMap(URL.init(string:)),
            fallbackURL: fallback
        )
        #if os(macOS)
        // A list row's height, not a cell's: the row is one line of title and
        // one of detail.
        if record.isEpisode {
            picture.frame(width: 80, height: 45).cardChrome(radius: 4)
        } else {
            picture.frame(width: 34, height: 51).cardChrome(radius: 4)
        }
        #else
        if record.isEpisode {
            picture.frame(width: 104, height: 59).cardChrome(radius: 6)
        } else {
            picture.frame(width: 52, height: 78).cardChrome(radius: 6)
        }
        #endif
    }

    #if os(macOS)
    @State private var isHovering = false

    /// A row in a list that selects and double-clicks: no button of its own,
    /// no menu of its own — the list supplies both, on the selection — and a
    /// play button that appears under the pointer, the way Music's does.
    var body: some View {
        HStack(spacing: 10) {
            thumbnail

            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(record.qualityText)
                    if record.played {
                        Label("Watched", systemImage: "checkmark.circle.fill")
                    } else if record.positionTicks > 0, record.runTimeTicks > 0 {
                        Text("\(Format.clock(Double(record.positionTicks) / 10_000_000)) in")
                    }
                    if !record.progressSynced {
                        StatusPill(text: "To Sync", tone: .warn)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
            Button(action: onPlay) {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .help("Play")
            .accessibilityLabel("Play \(displayTitle)")
            .accessibilityIdentifier(TestID.Downloads.rowPlay(record.itemId))
            .opacity(isHovering ? 1 : 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .macHover(cornerRadius: 6, inset: 4)
        .testAnchor(TestID.Downloads.row(record.itemId))
    }
    #else
    var body: some View {
        // The row proper and its menu are siblings rather than one inside the
        // other: a Menu nested in a Button's label never gets the tap, which is
        // why these actions had only ever been reachable by holding the row
        // down. The play button keeps all the flexible width, so the menu sits
        // hard against the trailing edge either way.
        HStack(spacing: 4) {
            playButton
            Menu {
                rowActions
            } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Options for \(displayTitle)")
            .accessibilityIdentifier(TestID.Downloads.rowMenu(record.itemId))
        }
    }

    private var playButton: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                thumbnail

                VStack(alignment: .leading, spacing: 3) {
                    styledTitle
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Text(record.qualityText).font(.caption).foregroundStyle(Theme.textDim)
                        if record.played {
                            Label("Watched", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.accent)
                        } else if record.positionTicks > 0, record.runTimeTicks > 0 {
                            Text("\(Format.clock(Double(record.positionTicks) / 10_000_000)) in")
                                .font(.caption)
                                .foregroundStyle(Theme.textDim)
                        }
                        if !record.progressSynced {
                            StatusPill(text: "To sync", tone: .warn)
                        }
                    }
                }

                Spacer(minLength: 8)
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(TestID.Downloads.row(record.itemId))
        .contextMenu { rowActions }
    }

    @ViewBuilder
    private var rowActions: some View {
        Button { onPlay() } label: { Label("Play", systemImage: "play.fill") }
            .accessibilityIdentifier(TestID.Downloads.rowPlay(record.itemId))
        Button {
            onToggleWatched()
        } label: {
            Label(
                record.played ? "Mark unwatched" : "Mark watched",
                systemImage: record.played ? "arrow.uturn.backward.circle" : "checkmark.circle"
            )
        }
        .accessibilityIdentifier(TestID.Downloads.rowToggleWatched(record.itemId))
        Button(role: .destructive, action: onDelete) {
            Label("Delete this episode", systemImage: "trash")
        }
        .accessibilityIdentifier(TestID.Downloads.rowDelete(record.itemId))
    }
    #endif
}

#endif
