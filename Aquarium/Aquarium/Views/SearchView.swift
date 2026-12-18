//  Search, with the recent terms panel the Linux build kept under its search
//  box. Typing is debounced rather than firing a request per keystroke.

import SwiftUI

struct SearchView: View {
    var initialTerm: String = ""

    @Environment(AppModel.self) private var app
    @Environment(JellyfinClient.self) private var client
    @Environment(Preferences.self) private var prefs

    @State private var term = ""
    @State private var results: [BaseItem] = []
    @State private var total = 0
    /// What the music libraries had to say about the same term. Drawn above
    /// the video grid; empty on a server with no music.
    @State private var music = JellyfinClient.MusicSearchResults()
    #if os(iOS) || os(macOS)
    /// The music came from the downloads — the server was out of reach, or
    /// went while the search was out — so it opens the on-device pages.
    @State private var musicFromDevice = false
    #endif
    @State private var isSearching = false
    /// Seerr has the term and hasn't answered (`SeerrSearchSection`).
    @State private var seerrWaiting = false
    @State private var error: String?
    @State private var searchTask: Task<Void, Never>?
    /// The term the results on screen answer. Until a typed term has been
    /// searched for — the debounce is still running — it counts as searching,
    /// not as having found nothing.
    @State private var searchedTerm: String?
    /// A further page is on its way; the end of the grid can ask more than once.
    @State private var isLoadingPage = false
    #if os(macOS)
    /// Return was pressed in the sidebar's field: once the results for that
    /// term land, a title that matches it exactly is opened — the Mac's
    /// "Return opens the top hit", without opening a guess.
    @State private var openExactMatchWhenReady = false
    #endif

    private static let debounce = Duration.milliseconds(320)

    /// What kind of thing to look for — the Mac's scope bar under the field.
    /// Everywhere else it stays on `.all`.
    enum Scope: String, CaseIterable, Identifiable {
        case all, films, shows, episodes
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .films: "Films"
            case .shows: "Shows"
            case .episodes: "Episodes"
            }
        }
        var types: String {
            switch self {
            case .all: JellyfinClient.searchTypes
            case .films: "Movie"
            case .shows: "Series"
            case .episodes: "Episode"
            }
        }
    }
    @State private var scope: Scope = .all
    #if os(iOS)
    /// Whether the field in the bar has the keyboard. Search is opened from
    /// Home's search button, so it comes up ready to type into.
    @FocusState private var isFieldFocused: Bool
    /// The field takes the keyboard on the way in, once: coming back to
    /// the page (from a result, or after a fold rebuilt it) is not asking
    /// to type.
    @State private var hasFocusedOnce = false
    @Environment(\.dismiss) private var dismiss
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                #if os(tvOS)
                // tvOS has no searchable modifier worth using inside a tab, so
                // the field is part of the page — and now that Search has a
                // place of its own in the tab strip, this is the first thing
                // the selector meets coming down off it, which is what makes
                // the whole tab one press from anywhere.
                //
                // The results underneath are live: `onChange(of: term)` fires
                // on every character the on-screen keyboard commits, debounced
                // by `schedule()`, so the grid fills in as the word is spelled
                // out rather than waiting for the keyboard to be dismissed.
                // Submitting only adds the term to the recents list and skips
                // the debounce.
                HStack(spacing: 14) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.textDim)
                    TextField("Search films, shows and episodes", text: $term)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            prefs.rememberSearch(term)
                            schedule(immediate: true)
                        }
                        .accessibilityIdentifier(TestID.Search.field)
                    if isSearching {
                        ProgressView()
                            .accessibilityIdentifier(TestID.Search.searching)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 8)
                .focusSection()
                #endif

                // Recents stay up until there is a term worth sending: one
                // letter is not a search.
                if !JellyfinClient.isSearchable(term) {
                    recents
                } else {
                    libraryResults
                    // Not here, but it may be somewhere it can be asked for.
                    // One view under every state of the library's own
                    // results, so a term isn't sent to Seerr again each
                    // time those change; while it is out, blank cards.
                    SeerrSearchSection(term: term, waiting: $seerrWaiting)
                    // Under Seerr's row, not over it: the empty state is
                    // tall, and under it the row sat behind a phone's
                    // keyboard. Held back while Seerr is out, so the page
                    // doesn't say "No matches" over cards still loading.
                    if libraryFoundNothing, !seerrWaiting {
                        EmptyState(
                            symbol: "magnifyingglass",
                            title: "No matches",
                            message: noMatchesMessage
                        )
                        .testAnchor(TestID.Search.empty)
                    }
                }
            }
            .padding(.top, 8)
        }
        .screenTitle("Search")
        .paletteBar()
        #if os(iOS)
        // The page draws its own bar, as Home does, rather than taking the
        // system's with a search field in its drawer. Pushed from Home — whose
        // system bar is hidden — that bar sometimes stayed behind on the way
        // back as an empty band above Home's own.
        .toolbar(.hidden, for: .navigationBar)
        .background { BackSwipe().frame(width: 0, height: 0) }
        // Back and the field in glass, with the page fading out under them
        // and no blur — see `GlassSearchField`.
        .glassSearchBar { searchBar }
        .scrollDismissesKeyboard(.immediately)
        #elseif os(macOS)
        // The field is the sidebar's — see `RootView` — and this page mirrors
        // its text. Typing there, whatever section was showing, lands here
        // once Return is pressed; the scopes are a toolbar picker, where a
        // Mac window keeps its filters.
        .onChange(of: app.sidebarSearchTerm, initial: true) { _, new in
            if term != new { term = new }
        }
        // `initial` because the page is usually built *by* the submit — the
        // section wasn't showing until Return brought it up — and a counter
        // bumped before the page existed is one it would never see change.
        // A page reappearing later (⌘3 back to Search) sees a stale stamp
        // and does nothing.
        .onChange(of: app.sidebarSearchSubmitted, initial: true) { _, _ in
            guard let at = app.sidebarSearchSubmittedAt, Date().timeIntervalSince(at) < 1 else { return }
            submittedFromSidebar()
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $scope) {
                    ForEach(Scope.allCases) { Text($0.title).accessibilityIdentifier(TestID.Search.scope($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Which kind of title to search for")
                .accessibilityIdentifier(TestID.Search.scopePicker)
            }
            ToolbarItem(placement: .primaryAction) {
                if isSearching {
                    ProgressView().controlSize(.small)
                        .accessibilityIdentifier(TestID.Search.searching)
                }
            }
        }
        .navigationSubtitle(subtitle)
        .onChange(of: scope) { _, _ in
            // The old scope's results stay up until the new ones land.
            schedule(immediate: true)
        }
        #endif
        .onChange(of: term) { _, _ in schedule() }
        .testAnchor(TestID.Search.root)
        // A watched tick or a star set from a result's own press-and-hold menu
        // is drawn on the card it was set from, and the card is a copy of what
        // the server said a moment ago.
        .reloadWhenItemsChange { schedule(immediate: true) }
        #if os(tvOS)
        // Leaving the tab empties the field.
        //
        // A television's tabs are all alive at once — the strip is a `TabView`
        // and nothing is torn down when you move along it — so a search left
        // half-typed was still sitting there, results and all, whenever you
        // came back, however long later. Worse, it is the first thing the
        // selector meets coming down off the strip, so the way back into Search
        // ran straight through somebody else's half-finished word. A phone's
        // field is in the navigation bar and dismisses itself; this is the same
        // ending, said explicitly.
        //
        // On the way out rather than on the way in, so the tab is already empty
        // the moment it is opened rather than clearing itself in front of you.
        // Opening a result doesn't count: a title on this platform is presented
        // over the shell (see `AppModel.detailRoot`) and the selection stays on
        // Search the whole time, which is exactly right — going back from a
        // film you searched for should land on the search that found it.
        .onChange(of: app.selection) { previous, _ in
            guard previous == .search else { return }
            reset()
        }
        #endif
        #if os(iOS)
        .task {
            // Once, on the way in: the field can't take focus until the push
            // has put the page on screen.
            guard term.isEmpty, initialTerm.isEmpty, !hasFocusedOnce else { return }
            hasFocusedOnce = true
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            isFieldFocused = true
        }
        // A result opened leaves the field without the keyboard. Kept, the
        // focus came back with the window when a foldable was opened or
        // closed on the title page, and the keyboard rose over it.
        .onDisappear { isFieldFocused = false }
        #endif
        .onAppear {
            if term.isEmpty, !initialTerm.isEmpty {
                term = initialTerm
                #if os(macOS)
                // The sidebar's field shows what this page is searching for.
                app.sidebarSearchTerm = initialTerm
                #endif
                schedule(immediate: true)
            }
        }
    }

    /// The library's own answer to the term: blank cards while it is out,
    /// the error, or what it found. Seerr's row is drawn under it by `body`.
    @ViewBuilder
    private var libraryResults: some View {
        if isSearching || isPending, results.isEmpty {
            #if os(macOS)
            // The toolbar's spinner says a search is running; the page
            // itself stays empty rather than flashing nine grey
            // posters per keystroke. Results already on screen are
            // kept until the new ones land — see `run`.
            Color.clear.frame(height: 1)
            #else
            SkeletonGrid(count: 9)
                .testAnchor(TestID.Search.loading)
            #endif
        } else if let error, !isPending {
            ErrorState(error: error) { schedule(immediate: true) }
                .testAnchor(TestID.Search.error)
        } else if results.isEmpty, music.isEmpty {
            // Nothing of the library's own; Seerr's row and "No
            // matches" come under this chain (see `body`).
            EmptyView()
        } else {
            #if os(iOS) || os(macOS)
            musicResults
            #endif
            // On a Mac the count is the window's subtitle, not a line
            // on the page.
            #if os(iOS)
            // Under the artists, albums and books, the films and shows
            // are one more kind of result and get a heading like the
            // others: a bare "8 results" under "Audiobooks" read as
            // the count of the audiobooks.
            if !results.isEmpty, !music.isEmpty {
                ShelfHeading(title: "Films & TV", subtitle: "\(total) result\(total == 1 ? "" : "s")")
                    .testAnchor(TestID.Search.videoHeading)
            } else if !results.isEmpty {
                resultCount
            }
            #elseif !os(macOS)
            if !results.isEmpty {
                resultCount
            }
            #endif
            #if os(macOS)
            if !results.isEmpty, scope == .all {
                groupedResults
            } else if !results.isEmpty {
                resultGrid(results, pages: true)
                    .testAnchor(TestID.Search.results)
            }
            #else
            if !results.isEmpty {
            MediaGrid(items: results) { item in
                // Opening a result is the one unambiguous sign that a
                // term was worth keeping — a debounced search fires on
                // every prefix typed, and "b", "br", "bre" are not
                // searches anyone wants offered back to them.
                prefs.rememberSearch(term)
                app.push(Self.route(for: item))
            } onReachEnd: {
                Task { await loadMore() }
            }
            .padding(.bottom, 24)
            .testAnchor(TestID.Search.results)
            }
            #endif
        }
    }

    /// The library has answered the term, and with nothing.
    private var libraryFoundNothing: Bool {
        guard !(isSearching || isPending), error == nil else { return false }
        return results.isEmpty && music.isEmpty
    }

    #if os(iOS)
    /// What the field offers to find. With the server gone only the
    /// downloaded music can answer, and the field says so.
    private var fieldPrompt: String {
        if client.showsOffline { return "Downloaded music" }
        return app.hasAudio ? "Movies, shows, music, books" : "Movies, shows, episodes"
    }
    #endif

    /// Nothing found, said for where the search looked.
    private var noMatchesMessage: String {
        #if os(iOS) || os(macOS)
        if musicFromDevice || client.showsOffline {
            return MusicSearch.noMatchesMessage(for: term, fromDevice: true, scope: .library)
        }
        #endif
        return "Nothing in your libraries matches “\(term)”."
    }

    #if os(iOS)
    /// Back, and the field. Back with or without a term is the way out;
    /// the field's own clear button empties it.
    private var searchBar: some View {
        AppTopBar(blur: false) {
            HStack(spacing: 10) {
                BarBackButton()
                    .accessibilityIdentifier(TestID.Search.back)
                GlassSearchField(
                    term: $term, prompt: fieldPrompt, isFocused: $isFieldFocused,
                    fieldID: TestID.Search.field, clearID: TestID.Search.clear
                ) {
                    prefs.rememberSearch(term)
                    schedule(immediate: true)
                }
            }
        }
    }
    #endif

    #if os(macOS)
    /// The window's subtitle: how many the term found, while it has found any.
    private var subtitle: String {
        guard !results.isEmpty, searchedTerm != nil else { return "" }
        return "\(total.formatted()) result\(total == 1 ? "" : "s")"
    }

    /// Return in the sidebar's field. The term is searched for at once, and
    /// a title that matches it exactly is opened — now, if the results on
    /// screen already answer this term, or once they land.
    private func submittedFromSidebar() {
        // The field's text, not this page's copy of it: the copy follows a
        // step behind, and a submit that arrives with the page's first draw
        // finds it still empty.
        let query = app.sidebarSearchTerm.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        if term != app.sidebarSearchTerm { term = app.sidebarSearchTerm }
        if searchedTerm == query, !isPending {
            openExactMatchWhenReady = false
            openExactMatch(for: query)
            return
        }
        openExactMatchWhenReady = true
        schedule(immediate: true)
    }

    /// One result whose title is the term itself, and no other: two titles
    /// called the same thing — a film and its remake — are a choice to make,
    /// not one to have made.
    private func openExactMatch(for query: String) {
        let hits = results.filter { $0.title.caseInsensitiveCompare(query) == .orderedSame }
        guard hits.count == 1, let hit = hits.first else { return }
        prefs.rememberSearch(query)
        app.push(.item(hit.Id))
    }
    #endif

    #if os(macOS)
    /// Films, then shows, episodes, collections and people, each under its own heading, so a
    /// search reads the way the TV app's does rather than as one grid of
    /// everything the term touched. Paging carries on off the end of the last
    /// group.
    @ViewBuilder
    private var groupedResults: some View {
        let groups: [(String, [BaseItem])] = [
            ("Films", results.filter { $0.kind == "Movie" }),
            ("Shows", results.filter { $0.kind == "Series" }),
            ("Episodes", results.filter { $0.isEpisode }),
            ("Collections", results.filter { $0.kind == "BoxSet" }),
            ("People", results.filter { $0.kind == "Person" }),
        ].filter { !$0.1.isEmpty }
        ForEach(Array(groups.enumerated()), id: \.element.0) { index, group in
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(group.0)
                        .font(.sectionHeading)
                        .foregroundStyle(Theme.text)
                    Text("\(group.1.count)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                    Spacer()
                    if group.1.count > 6, let scope = Scope.allCases.first(where: { $0.title == group.0 }) {
                        Button("Show Only \(group.0)") { self.scope = scope }
                            .buttonStyle(.link)
                            .font(.subheadline)
                            .accessibilityIdentifier(TestID.Search.sectionShowOnly(TestID.key(group.0)))
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                resultGrid(group.1, pages: index == groups.count - 1)
            }
            .testAnchor(TestID.Search.section(TestID.key(group.0)))
        }
    }

    private func resultGrid(_ items: [BaseItem], pages: Bool) -> some View {
        MediaGrid(items: items) { item in
            prefs.rememberSearch(term)
            app.push(Self.route(for: item))
        } onReachEnd: {
            if pages { Task { await loadMore() } }
        }
        .padding(.bottom, 24)
    }
    #endif

    @ViewBuilder
    private var recents: some View {
        #if os(macOS)
        // The recent terms drop down from the sidebar's field (see
        // `RootView`); the page under an empty field just says what it is for.
        EmptyState(
            symbol: "magnifyingglass",
            title: "Search Your Libraries",
            message: "Type a film, show or episode name in the sidebar's search field and press Return."
        )
        .testAnchor(TestID.Search.prompt)
        #else
        if prefs.recentSearches.isEmpty {
            EmptyState(
                symbol: "magnifyingglass",
                title: "Search your libraries",
                message: app.hasAudio
                    ? "Find a film, a show, an episode, an artist, an album, a song or an audiobook by name."
                    : "Find a film, a show or a single episode by name."
            )
            .testAnchor(TestID.Search.prompt)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent searches")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textDim)
                    Spacer()
                    #if !os(tvOS)
                    Button("Clear") { prefs.clearRecentSearches() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier(TestID.Search.recentsClear)
                    #endif
                }
                ForEach(prefs.recentSearches, id: \.self) { recent in
                    Button {
                        term = recent
                        schedule(immediate: true)
                    } label: {
                        HStack {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(Theme.textDim)
                            Text(recent).foregroundStyle(Theme.text)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .rowButtonStyle()
                    .accessibilityIdentifier(TestID.Search.recent(recent))
                }
                #if os(tvOS)
                // Under the list rather than beside its heading. Up there it
                // was the nearest thing below the search field, so the first
                // press down landed on it, and down and a click wiped the
                // history.
                Button("Clear") { prefs.clearRecentSearches() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier(TestID.Search.recentsClear)
                    .padding(.top, 10)
                #endif
            }
            .padding(.horizontal, Metrics.gutter)
            .testAnchor(TestID.Search.recents)
        }
        #endif
    }

    #if !os(macOS)
    private var resultCount: some View {
        Text("\(total) result\(total == 1 ? "" : "s")")
            .font(.caption)
            .foregroundStyle(Theme.textDim)
            .padding(.horizontal, Metrics.gutter)
            .accessibilityIdentifier(TestID.Search.resultCount)
    }
    #endif

    #if os(iOS) || os(macOS)
    /// Artists, albums and a few songs, ahead of the films and shows. Each
    /// opens into the Music tab, which is where the rest of it lives. The
    /// same view the Music tab's own search draws — see `MusicSearch`.
    @ViewBuilder
    private var musicResults: some View {
        if !music.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.shelfSpacing) {
                MusicSearchResultsView(
                    results: music,
                    fromDevice: musicFromDevice,
                    abridged: true,
                    footnote: musicFromDevice
                        ? (client.showsOffline
                            ? "Downloaded music only: the server is out of reach."
                            : "From this device: the server stopped answering.")
                        : nil
                ) {
                    prefs.rememberSearch(term)
                }
                AlbumShelf(title: "Audiobooks", items: Array(music.audiobooks.prefix(12)), subtitleFor: { $0.AlbumArtist }) { book in
                    prefs.rememberSearch(term)
                    app.show(.books)
                    app.push(.music(.audiobook(book.Id)))
                }
                .testAnchor(TestID.Search.audiobooks)
            }
            .padding(.bottom, 8)
            .testAnchor(TestID.Search.musicResults)
        }
    }
    #endif

    #if os(tvOS)
    /// Back to an empty field and the recents list under it.
    private func reset() {
        searchTask?.cancel()
        searchTask = nil
        term = ""
        results = []
        total = 0
        error = nil
        isSearching = false
        searchedTerm = nil
    }
    #endif

    /// A term has been typed that hasn't been searched for yet.
    private var isPending: Bool {
        term.trimmingCharacters(in: .whitespaces) != searchedTerm
    }

    /// A query typed a letter at a time costs one search, not eleven: each
    /// keystroke restarts the pause before sending. A search already sent is
    /// not cancelled; its answer is dropped if the term has moved on.
    private func schedule(immediate: Bool = false) {
        searchTask?.cancel()
        let query = term.trimmingCharacters(in: .whitespaces)
        // One character is not yet a search: nothing is sent for it.
        guard JellyfinClient.isSearchable(query) else {
            results = []
            total = 0
            music = .init()
            #if os(iOS) || os(macOS)
            musicFromDevice = false
            #endif
            error = nil
            isSearching = false
            searchedTerm = nil
            return
        }
        searchTask = Task {
            if !immediate {
                try? await Task.sleep(for: Self.debounce)
                guard !Task.isCancelled else { return }
            }
            await run(query)
        }
    }

    /// Where a result leads: a collection opens as the grid of what is in
    /// it, as it does from a library, and a person as their own page.
    private static func route(for item: BaseItem) -> Route {
        switch item.kind {
        case "BoxSet": .library(id: item.Id, name: item.title, collectionType: LibraryView.boxSetType)
        case "Person": .person(id: item.Id, name: item.title)
        default: .item(item.Id)
        }
    }

    private func run(_ query: String) async {
        isSearching = true
        error = nil
        // A search overtaken by the next one leaves the flag to that one.
        defer { if !Task.isCancelled { isSearching = false } }
        #if os(iOS) || os(macOS)
        // No server to ask: the downloaded music answers, and nothing else
        // can. The same answer the Music tab's search gives offline.
        if client.showsOffline {
            answerFromDevice(query)
            return
        }
        #endif
        do {
            // Music is asked for only where there is somewhere to show it —
            // the phone's Music tab. Asked for elsewhere it came back and was
            // counted as a match, and a term that matched nothing but an
            // album drew a page with nothing on it.
            #if os(iOS) || os(macOS)
            let wantsMusic = app.hasAudio
            #else
            let wantsMusic = false
            #endif
            let client = client
            let types = scope.types
            // Sent, it is let finish even when the next term overtakes it,
            // and its answer dropped: the server logs every search cancelled
            // under it as "Search provider Database failed" (2026-12-13).
            // Only the pause before sending is cut short by a keystroke. An
            // unstructured task is what keeps this one's cancellation off it.
            let fetch = Task {
                async let musicTask: JellyfinClient.MusicSearchResults? = wantsMusic
                    ? client.searchMusic(query, limit: 12) : nil
                let response = try await client.search(query, types: types)
                let found = (try? await musicTask) ?? nil
                return (response, found)
            }
            let (response, found) = try await fetch.value
            guard !Task.isCancelled else { return }
            results = Self.ranked(response.items, for: query)
            total = response.total
            music = found ?? .init()
            #if os(iOS) || os(macOS)
            musicFromDevice = false
            #endif
            searchedTerm = query
            #if os(macOS)
            if openExactMatchWhenReady {
                openExactMatchWhenReady = false
                openExactMatch(for: query)
            }
            #endif
        } catch is CancellationError {
            // Overtaken by the next keystroke; that search will answer.
        } catch {
            guard !Task.isCancelled else { return }
            #if os(iOS) || os(macOS)
            // The server went away mid-search: what is downloaded still
            // counts, and beats an error page when it has anything to say.
            if !MusicSearch.onDevice(query, limit: 12).results.isEmpty {
                answerFromDevice(query)
                return
            }
            #endif
            self.error = error.localizedDescription
            results = []
            searchedTerm = query
        }
    }

    #if os(iOS) || os(macOS)
    /// The downloads' answer, in place of the server's: music only, since
    /// nothing else is searchable without a server.
    private func answerFromDevice(_ query: String) {
        music = MusicSearch.onDevice(query, limit: 12).results
        musicFromDevice = true
        results = []
        total = 0
        error = nil
        searchedTerm = query
    }
    #endif

    private func loadMore() async {
        let query = term.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, query == searchedTerm, results.count < total,
              !isSearching, !isLoadingPage else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        guard let response = try? await client.search(query, startIndex: results.count, types: scope.types) else { return }
        // The term may have changed while this page was on its way, and these
        // would be the old term's results.
        guard term.trimmingCharacters(in: .whitespaces) == query, searchedTerm == query else { return }
        let known = Set(results.map(\.Id))
        // Ranked within the page only: re-sorting everything would move the
        // cards already on screen out from under the pointer.
        results += Self.ranked(response.items.filter { !known.contains($0.Id) }, for: query)
    }

    /// The server's order, made to read like a search. Jellyfin answers
    /// `searchTerm` in no order worth keeping — "star" put South Park's
    /// "Starvin' Marvin" ahead of Star Wars — so: the title itself, then titles
    /// that start with the term as a word, then a word inside the title, then
    /// the term inside a word, then anything the server matched some other way
    /// (a show's name on one of its episodes). Films and shows go ahead of
    /// episodes within each tier, and the server's order breaks the ties.
    static func ranked(_ items: [BaseItem], for query: String) -> [BaseItem] {
        let term = query.lowercased()
        func isWordStart(_ name: String, at range: Range<String.Index>) -> Bool {
            range.lowerBound == name.startIndex
                || !name[name.index(before: range.lowerBound)].isLetter
        }
        func isWordEnd(_ name: String, at range: Range<String.Index>) -> Bool {
            range.upperBound == name.endIndex || !name[range.upperBound].isLetter
        }
        func tier(_ item: BaseItem) -> Int {
            let name = item.title.lowercased()
            if name == term { return 0 }
            var best = 5
            var from = name.startIndex
            while let r = name.range(of: term, range: from..<name.endIndex) {
                let start = isWordStart(name, at: r), end = isWordEnd(name, at: r)
                let rank = switch (r.lowerBound == name.startIndex, start && end, start) {
                case (true, true, _): 1
                case (_, true, _): 2
                case (_, _, true): 3
                default: 4
                }
                best = min(best, rank)
                from = name.index(after: r.lowerBound)
            }
            return best
        }
        return items.enumerated()
            .map { (offset: $0.offset, item: $0.element, key: (tier($0.element), $0.element.isEpisode ? 1 : 0)) }
            .sorted { a, b in
                if a.key.0 != b.key.0 { return a.key.0 < b.key.0 }
                if a.key.1 != b.key.1 { return a.key.1 < b.key.1 }
                return a.offset < b.offset
            }
            .map(\.item)
    }
}
