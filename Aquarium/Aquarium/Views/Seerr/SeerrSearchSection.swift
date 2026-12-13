//  Search, carried on past the library: what Seerr knows by the same name
//  that isn't here yet.
//
//  Drawn under the library's own results, and above "No matches" when the
//  library has none, which is the case it exists for: a search that finds
//  nothing now ends in a title that can be asked for.
//
//  Seerr answers later than the library (it leaves the house, and waits out
//  a longer debounce), so while it is out the section holds a shelf of
//  blank cards, the way the library's grid does. Search keeps "No matches"
//  back until it has answered (`waiting`): said first, it read as the whole
//  answer, and the row that turned up under it a moment later as an
//  afterthought.

import SwiftUI

struct SeerrSearchSection: View {
    let term: String
    /// Set while Seerr has been asked and hasn't answered.
    var waiting: Binding<Bool>? = nil

    @State private var results: [SeerrResult] = []
    /// The term `results` answers.
    @State private var answered = ""

    private var seerr: SeerrClient { .shared }
    private var query: String { term.trimmingCharacters(in: .whitespaces) }

    /// Whether the term has gone to Seerr and the answer isn't back.
    var isWaiting: Bool {
        Self.isWaiting(connected: seerr.isConnected, query: query, answered: answered)
    }

    /// A term is sent once it has two letters; one too short is answered at
    /// once, with nothing.
    static func isWaiting(connected: Bool, query: String, answered: String) -> Bool {
        connected && query.count >= 2 && answered != query
    }

    var body: some View {
        // The clear layer is what the search hangs from: a view that draws
        // nothing is never mounted, and its task never runs (see `RemoteImage`).
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            if isWaiting {
                // Four fixed cards are wider than a phone: unframed, they
                // widened the whole page and pushed the bar's back button
                // off its left edge. Cut at the screen's edge instead, as a
                // real shelf runs off it.
                SkeletonShelf()
                    .padding(.vertical, Metrics.shelfCardPadding)
                    // `minWidth: 0` is what lets the frame be narrower than
                    // the cards; with only a maximum it grows to fit them.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .testAnchor(TestID.Search.seerrLoading)
            } else if seerr.isConnected, answered == query {
                RequestShelf(
                    title: "Not in Your Library",
                    subtitle: "Open one to request it.",
                    results: results,
                    key: "search"
                )
            }
        }
        .task(id: query + "|\(seerr.isConnected)|\(seerr.requestsChanged)") { await search() }
        .onChange(of: isWaiting, initial: true) { _, now in
            if waiting?.wrappedValue != now { waiting?.wrappedValue = now }
        }
    }

    private func search() async {
        let query = query
        guard seerr.isConnected, query.count >= 2 else {
            results = []
            answered = query
            return
        }
        // Longer than the library's own debounce: this one leaves the house.
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        // Each search reads Seerr's Cache Images again, beside the search
        // itself: turned on since, the posters it refused are asked for again
        // (`SeerrClient.refreshAccount`) instead of staying blank here.
        async let refreshed: Void = seerr.refreshAccount()
        let found = try? await seerr.search(query)
        await refreshed
        guard !Task.isCancelled else { return }
        // A search that failed is answered too, with nothing: left
        // unanswered, the blank cards stayed up for good and "No matches"
        // never came.
        results = (found?.results ?? []).filter(\.isRequestable)
        answered = query
    }
}
