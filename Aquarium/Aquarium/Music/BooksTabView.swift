//  Audiobooks: their own tab, kept apart from music on purpose.
//
//  A book is listened to once, over weeks, from where it was left — none of
//  which is true of a record — so the page leads with what is in progress,
//  then what is new, then everything, by title or by author. The player
//  underneath is the music player, which already knows a book from a song:
//  chapters, a resume point, a speed, and fifteen-and-thirty-second skips in
//  place of previous and next.

import SwiftUI

#if os(iOS)

struct BooksTabView: View {
    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(MusicPlayer.self) private var music

    @State private var inProgress: [BaseItem] = []
    @State private var recent: [BaseItem] = []
    @State private var authors: [BaseItem] = []
    @State private var paged: PagedItems?
    @State private var isLoading = true
    @State private var error: String?
    @State private var term = ""
    /// Whether the field has the keyboard: a search is up from the moment
    /// it is tapped, as on the Music tab.
    @FocusState private var isFieldFocused: Bool
    @State private var sort: MusicSort = .name

    private var isSearching: Bool { isFieldFocused || !term.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        // A ZStack, not a Group, as on the Music tab: a Group hands its
        // modifiers to each branch, so the field went with the branch the
        // tap swapped out, and its focus with it.
        ZStack {
            if client.showsOffline {
                OfflineBooksView(term: term)
            } else if isSearching {
                BookSearchView(term: term)
            } else {
                front
            }
        }
        .background(Theme.background)
        .navigationTitle("Audiobooks")
        // Inline, as on the Music tab: with the field fitted under the bar
        // a large title takes the bar for scrolled and folds itself away.
        .navigationBarTitleDisplayMode(.inline)
        .paletteBar()
        .toolbar {
            if !isSearching, !client.showsOffline {
                SortMenu(sort: $sort, choices: [.name, .artist, .recentlyAdded, .recentlyPlayed, .year])
            }
        }
        // The same field, in the same place, as the Music tab's — it was the
        // system's search drawer, folded away until the page was pulled down.
        .glassSearchBar {
            GlassSearchField(
                term: $term, prompt: client.showsOffline ? "Downloaded audiobooks" : "Titles and authors",
                isFocused: $isFieldFocused,
                fieldID: TestID.Books.searchField, clearID: TestID.Books.searchClear,
                cancelID: TestID.Books.searchCancel
            )
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: client.showsOffline) { await OfflineMusicIndex.shared.refresh() }
        .testAnchor(TestID.Books.root)
    }

    private var front: some View {
        ScrollView {
            if isLoading, paged == nil {
                VStack(alignment: .leading, spacing: Metrics.shelfSpacing) {
                    SkeletonShelf(squareWidth: MusicMetrics.tileWidth)
                    AlbumGrid(items: [], pendingCount: 6) { _ in }
                }
                .padding(.top, 12)
                .testAnchor(TestID.Books.loading)
            } else if let error, inProgress.isEmpty, recent.isEmpty, (paged?.items.isEmpty ?? true) {
                ErrorState(error: error) { Task { await load() } }
                    .testAnchor(TestID.Books.error)
            } else {
                LazyVStack(alignment: .leading, spacing: Metrics.shelfSpacing) {
                    // In the page rather than pinned over it: an inset at the
                    // top of this tab costs it its large title.
                    DownloadQueueBanner(books: true)
                    AlbumShelf(title: "Continue Listening", items: inProgress, subtitleFor: { Self.progressLine($0) }) {
                        open($0)
                    }
                    .testAnchor(TestID.Books.shelf("continueListening"))
                    AlbumShelf(title: "Recently Added", items: recent, subtitleFor: { $0.AlbumArtist ?? $0.artistLine }) {
                        open($0)
                    }
                    .testAnchor(TestID.Books.shelf("recentlyAdded"))
                    // Names, not pictures. An author is an artist entry on the
                    // server and the artwork it picks up comes from music
                    // metadata providers, which match a novelist's name to
                    // whichever band shares it.
                    if !authors.isEmpty {
                        VStack(alignment: .leading, spacing: Metrics.shelfTitleSpacing) {
                            ShelfHeading(title: "Authors")
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(authors) { author in
                                        Button {
                                            app.push(.music(.author(id: author.Id, name: author.title)))
                                        } label: {
                                            Text(author.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(Theme.text)
                                                .padding(.horizontal, 14)
                                                .padding(.vertical, 8)
                                                .background(Theme.raised, in: Capsule())
                                                .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.5))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier(TestID.Books.authorChip(author.Id))
                                    }
                                }
                                .padding(.horizontal, Metrics.gutter)
                            }
                        }
                        .testAnchor(TestID.Books.shelf("authors"))
                    }
                    if let paged {
                        VStack(alignment: .leading, spacing: Metrics.shelfTitleSpacing) {
                            ShelfHeading(title: "All Books", subtitle: "\(paged.total) title\(paged.total == 1 ? "" : "s")")
                            if paged.items.isEmpty, !paged.isLoading {
                                EmptyState(symbol: "book", title: "No audiobooks", message: "Nothing has been scanned into this library yet.")
                                    .testAnchor(TestID.Books.empty)
                            } else {
                                AlbumGrid(items: paged.items, pendingCount: paged.isLoading ? 2 : 0, subtitleFor: { $0.AlbumArtist ?? $0.artistLine }) {
                                    open($0)
                                } onReachEnd: {
                                    Task { await paged.loadMore() }
                                }
                            }
                        }
                        .testAnchor(TestID.Books.shelf("allBooks"))
                    }
                    if DownloadManager.shared.records.contains(where: { $0.type == "AudioBook" && $0.status == .complete }) {
                        Button {
                            app.push(.music(.downloadedBooks))
                        } label: {
                            Label("Downloaded audiobooks", systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .appButtonStyle()
                        .accessibilityIdentifier(TestID.Books.downloadedBooks)
                        .padding(.horizontal, Metrics.gutter)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        // Off the refresh's own task: SwiftUI cancels that one when the page
        // redraws mid-pull, which emptied the shelves and showed the
        // cancellation as an error (2026-12-16).
        .refreshable { await Task { await load() }.value }
        .task(id: sort.rawValue) { await load() }
        .reloadWhenItemsChange { await load() }
    }

    private func open(_ book: BaseItem) {
        app.push(.music(.audiobook(book.Id)))
    }

    /// Whether a failure is only a stopped request, not a real error.
    static func isCancellation(_ error: (any Error)?) -> Bool {
        guard let error else { return false }
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }

    /// "42% · 5h 12m left", for a book that has been started.
    static func progressLine(_ book: BaseItem) -> String? {
        guard let fraction = book.progressFraction, let total = book.RunTimeTicks else { return book.AlbumArtist }
        let left = Format.ticks(Int64(Double(total) * (1 - fraction)))
        return "\(Int(fraction * 100))% · \(left) left"
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        let libraries = app.audiobookLibraries.map(\.Id)
        // One library is the common case and gets the exact parent; several
        // are searched across the whole account, where only the type filter
        // separates them from music.
        let parent = libraries.count == 1 ? libraries.first : nil
        async let resumeTask = client.resumeAudio(limit: 20)
        async let recentTask = client.music({ var q = JellyfinClient.MusicQuery(types: "AudioBook", sort: .recentlyAdded, limit: 16); q.parentId = parent; return q }())
        async let authorsTask = client.albumArtists(parentId: parent, limit: 30, itemTypes: "AudioBook")
        let sort = sort
        let p = PagedItems(pageSize: 60) { start, limit in
            var q = JellyfinClient.MusicQuery(types: "AudioBook", sort: sort, startIndex: start, limit: limit)
            q.parentId = parent
            return try await client.music(q)
        }
        async let pageTask: Void = p.reload()
        var failure: (any Error)?
        var foundInProgress: [BaseItem] = []
        var foundRecent: [BaseItem] = []
        do { foundInProgress = try await resumeTask.filter(\.isAudiobook) } catch { failure = error }
        do { foundRecent = try await recentTask.items } catch { failure = failure ?? error }
        let foundAuthors = (try? await authorsTask.items) ?? []
        await pageTask
        // A load that was stopped (the tab left, the sort changed, a newer
        // load started) keeps what is on screen and says nothing.
        if Task.isCancelled || Self.isCancellation(failure) { return }
        // All of it at once. The grid went up the moment its first page
        // landed and the shelves above it arrived after, pushing All Books
        // down the screen under your thumb; until now the skeleton holds the
        // page, or on a refresh what was already there does.
        inProgress = foundInProgress
        recent = foundRecent
        authors = foundAuthors
        paged = p
        if let failure { error = failure.localizedDescription }
    }
}

/// Books by title or author, as typed.
struct BookSearchView: View {
    let term: String

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    @State private var books: [BaseItem] = []
    @State private var isSearching = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        ScrollView {
            let query = term.trimmingCharacters(in: .whitespaces)
            if query.isEmpty {
                EmptyState(symbol: "magnifyingglass", title: "Search your audiobooks", message: "By title or by author.")
                    .testAnchor(TestID.Books.searchPrompt)
            } else if isSearching, books.isEmpty {
                AlbumGrid(items: [], pendingCount: 4) { _ in }.padding(.top, 12)
                    .testAnchor(TestID.Books.loading)
            } else if books.isEmpty {
                EmptyState(symbol: "magnifyingglass", title: "No matches", message: "No audiobook matches “\(query)”.")
                    .testAnchor(TestID.Books.empty)
            } else {
                AlbumGrid(items: books, subtitleFor: { $0.AlbumArtist ?? $0.artistLine }) {
                    app.push(.music(.audiobook($0.Id)))
                }
                .padding(.vertical, 12)
            }
        }
        .onChange(of: term, initial: true) { _, new in schedule(new.trimmingCharacters(in: .whitespaces)) }
        .testAnchor(TestID.Books.searchRoot)
    }

    private func schedule(_ query: String) {
        task?.cancel()
        guard !query.isEmpty else {
            books = []
            return
        }
        task = Task {
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            isSearching = true
            defer { isSearching = false }
            let found = (try? await client.music(.init(types: "AudioBook", sort: .name, limit: 60, searchTerm: query)).items) ?? []
            guard !Task.isCancelled else { return }
            books = found
        }
    }
}

/// One author's books.
struct AuthorView: View {
    let authorId: String
    let name: String

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client

    @State private var books: [BaseItem] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            if isLoading, books.isEmpty {
                AlbumGrid(items: [], pendingCount: 4) { _ in }.padding(.top, 12)
                    .testAnchor(TestID.Books.loading)
            } else if let error, books.isEmpty {
                ErrorState(error: error) { Task { await load() } }
                    .testAnchor(TestID.Books.error)
            } else if books.isEmpty {
                EmptyState(
                    symbol: "book", title: "No audiobooks",
                    message: client.showsOffline ? "Nothing by \(name) is on this device." : "Nothing by \(name) has been scanned in."
                )
                .testAnchor(TestID.Books.empty)
            } else {
                AlbumGrid(items: books, subtitleFor: { BooksTabView.progressLine($0) ?? $0.ProductionYear.map(String.init) }) {
                    app.push(.music(.audiobook($0.Id)))
                }
                .padding(.vertical, 12)
            }
        }
        .navigationTitle(name)
        .paletteBar()
        .task(id: authorId) { await load() }
        .reloadWhenItemsChange { await load() }
        .testAnchor(TestID.Books.authorRoot)
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        if client.showsOffline {
            books = OfflineMusic.books(byAuthor: name)
            return
        }
        do {
            // Credited either way: as the album artist (the usual) or on the
            // track itself (a narrator-tagged file).
            let byAlbum: JellyfinClient.MusicQuery = {
                var q = JellyfinClient.MusicQuery(types: "AudioBook", sort: .year, limit: 200)
                q.albumArtistIds = [authorId]
                return q
            }()
            let byTrack: JellyfinClient.MusicQuery = {
                var q = JellyfinClient.MusicQuery(types: "AudioBook", sort: .year, limit: 200)
                q.artistIds = [authorId]
                return q
            }()
            async let a = client.music(byAlbum)
            async let t = client.music(byTrack)
            var seen = Set<String>()
            var out: [BaseItem] = []
            for book in (try await a.items) + ((try? await t.items) ?? []) where !seen.contains(book.Id) {
                seen.insert(book.Id)
                out.append(book)
            }
            books = out
        } catch {
            self.error = error.localizedDescription
        }
    }
}

#endif
