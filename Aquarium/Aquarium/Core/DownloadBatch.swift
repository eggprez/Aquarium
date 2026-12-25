//  What a "Whole Series" or a season download is made of.
//
//  Asked of the server at the moment of the download, not read from the
//  device's copy of the library: the copy can be hours behind, a new episode
//  missing from it and an old one still under an id the server has dropped.
//  The copy is what the pages draw from, to be quick; a download is a list
//  of things to fetch, and the server is the one that has them.
//
//  And a season the server would not list is said, by name. It used to be
//  dropped without a word (a `try?`), so "Whole Series" could queue four
//  seasons of five and report the four as if they were the series.

#if !os(tvOS)
import Foundation

@MainActor
enum DownloadBatch {
    struct Gathered: Sendable {
        /// Every episode found, in season order.
        var episodes: [BaseItem] = []
        /// The seasons whose episodes could not be listed, by title.
        var missed: [String] = []

        /// What to tell the person about the seasons left out, or nil.
        var missedNote: String? { DownloadBatch.missedNote(missed) }
    }

    /// The seasons of a series as the server has them now; failing that,
    /// the ones the page already holds or the device's copy. Nil when there
    /// is nothing to go on.
    static func seasons(seriesId: String, known: [BaseItem], client: JellyfinClient = .shared) async -> [BaseItem]? {
        if let fresh = try? await client.seasons(seriesId: seriesId, fromServer: true) { return fresh }
        if !known.isEmpty { return known }
        return LibraryIndex.shared.seasons(seriesId: seriesId)
    }

    /// One season's episodes as the server has them now; failing that, the
    /// device's copy. Nil when neither could say: not the same as a season
    /// with nothing in it.
    static func episodes(seriesId: String, seasonId: String, client: JellyfinClient = .shared) async -> [BaseItem]? {
        if let fresh = try? await client.episodes(seriesId: seriesId, seasonId: seasonId, fromServer: true) {
            return fresh
        }
        return LibraryIndex.shared.episodes(seriesId: seriesId, seasonId: seasonId)
    }

    /// Every season's episodes, and which seasons could not be listed.
    static func series(seriesId: String, seasons: [BaseItem], client: JellyfinClient = .shared) async -> Gathered {
        await gather(seasons) { await episodes(seriesId: seriesId, seasonId: $0.Id, client: client) }
    }

    /// The gathering itself, over whatever lists a season (`nil`: it failed).
    static func gather(_ seasons: [BaseItem], episodes: (BaseItem) async -> [BaseItem]?) async -> Gathered {
        var out = Gathered()
        for season in seasons {
            if let found = await episodes(season) {
                out.episodes += found
            } else {
                out.missed.append(season.title)
            }
        }
        return out
    }

    /// "Season 2 couldn't be loaded and was not added. Try it again in a moment."
    nonisolated static func missedNote(_ missed: [String]) -> String? {
        guard !missed.isEmpty else { return nil }
        let names: String
        switch missed.count {
        case 1: names = missed[0]
        case 2: names = "\(missed[0]) and \(missed[1])"
        case 3: names = "\(missed[0]), \(missed[1]) and \(missed[2])"
        default: names = "\(missed[0]), \(missed[1]) and \(missed.count - 2) more seasons"
        }
        return "\(names) couldn't be loaded and \(missed.count == 1 ? "was" : "were") not added. Try again in a moment."
    }
}
#endif
