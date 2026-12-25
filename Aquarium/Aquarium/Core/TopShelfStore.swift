//  Keeping the Apple TV home screen's shelf in step with Next Up.
//
//  tvOS only: nothing else has a top shelf. See `TopShelfSnapshot` for why the
//  extension is handed files rather than a server address and a token.

#if os(tvOS)

import Foundation
import OSLog
import TVServices

enum TopShelf {
    /// How many posters to publish. The shelf scrolls, but nobody scrolls it
    /// far, and every entry is a JPEG the app has to fetch and keep.
    private static let limit = 10

    /// Replace the shelf with these items, newest state wins.
    ///
    /// Called from Home each time Next Up comes back, and through `refresh`
    /// when playback ends. Cheap on the common path:
    /// a poster already on disk is not fetched again, and the system is only
    /// told the shelf changed once everything is written.
    static func publish(_ items: [BaseItem]) async {
        let items = Array(items.prefix(limit))
        // The session lives on the main actor, and Home calls this from a
        // detached task: the addresses are worked out there, and the writer is
        // handed them rather than reading the preferences from its own actor.
        let sources = await MainActor.run { () -> [URL?]? in
            guard let server = Preferences.shared.session?.server else { return nil }
            return items.map { Writer.posterURL(for: $0, server: server) }
        }
        // Signed out between Home asking and now: nothing to show.
        guard let sources else { return }
        await Writer.shared.publish(Array(zip(items, sources)))
    }

    /// Home's Next Up, once its load is over: `nil` when that load failed.
    /// A failed load publishes nothing, so the shelf keeps what it last had
    /// rather than being emptied by a request that didn't come back — on a
    /// launch with no saved Home, the list on hand then is an empty one.
    static func publishHomeNextUp(_ items: [BaseItem]?) async {
        guard let items else { return }
        await publish(items)
    }

    /// Ask the server for Next Up and publish it, for when Home isn't there
    /// to: after playback ends. A title opened from the shelf itself or a deep
    /// link can be watched without Home ever being on screen, and the shelf
    /// would go on offering the episode just finished.
    @MainActor
    static func refresh() async {
        guard let items = try? await JellyfinClient.shared.nextUp() else { return }
        // The same list Home publishes: less the shows taken off Next Up by
        // hand — see `HomeRows.visible`.
        let shown = HomeRows.visible(items, nextUp: items) { Preferences.shared.nextUpHiddenEpisode(seriesId: $0) }
        await publish(shown)
    }

    /// Signing out takes the shelf with it — the posters are the user's library,
    /// and a signed-out television should not still be showing it.
    static func clear() {
        Task { await Writer.shared.clear() }
    }
}

// MARK: -

private actor Writer {
    static let shared = Writer()

    /// Writes into the group container used to fail without a word on
    /// hardware (see `TopShelfPaths.directory`); they are logged now.
    static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "topshelf")

    private let fm = FileManager.default

    /// Bumped by `clear()`. A publish waits on poster downloads, and a
    /// sign-out that clears the shelf in one of those waits must not have the
    /// old account's shelf written back over it when the publish resumes.
    private var generation = 0

    func publish(_ items: [(BaseItem, URL?)]) async {
        let started = generation
        guard let dir = TopShelfPaths.directory,
              let imagesDir = TopShelfPaths.images,
              let manifest = TopShelfPaths.manifest
        else { return }

        sweepLegacy()
        do {
            try fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        } catch {
            Self.log.error("can't make the shelf's folder: \(error.localizedDescription, privacy: .public)")
            return
        }

        var entries: [TopShelfSnapshot.Entry] = []
        for (item, source) in items {
            guard let source else { continue }
            let name = Self.fileName(for: item, url: source)
            let file = imagesDir.appendingPathComponent(name)
            // The name carries the image tag, so a file that is already here is
            // already the right picture — a changed poster arrives under a
            // different name and the old one is swept up below.
            if !fm.fileExists(atPath: file.path) {
                guard let data = await Self.fetch(source) else { continue }
                guard generation == started else { return }
                guard (try? data.write(to: file, options: .atomic)) != nil else { continue }
            }
            entries.append(.init(
                id: item.Id,
                title: item.SeriesName ?? item.title,
                image: name,
                progress: item.progressFraction ?? 0
            ))
        }

        guard generation == started else { return }
        let snapshot = TopShelfSnapshot(entries: entries, generated: Date())
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try data.write(to: manifest, options: .atomic)
        } catch {
            Self.log.error("can't write the shelf: \(error.localizedDescription, privacy: .public)")
            return
        }
        Self.log.info("shelf written: \(entries.count, privacy: .public) of \(items.count, privacy: .public) posters")

        prune(keeping: Set(entries.map(\.image)), in: imagesDir)
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    func clear() {
        generation += 1
        guard let dir = TopShelfPaths.directory else { return }
        try? fm.removeItem(at: dir)
        sweepLegacy()
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// The folder older builds wrote to. Only the simulator ever let them.
    private func sweepLegacy() {
        guard let old = TopShelfPaths.legacyDirectory, fm.fileExists(atPath: old.path) else { return }
        try? fm.removeItem(at: old)
    }

    /// Posters the shelf no longer names. Left alone, a season of nightly
    /// viewing turns the group container into a folder of dead artwork.
    private func prune(keeping wanted: Set<String>, in dir: URL) {
        let found = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in found where !wanted.contains(name) {
            try? fm.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    // MARK: - Artwork

    /// The picture for a 2:3 cell.
    ///
    /// Deliberately not `Artwork.url`, which resolves Primary to the episode's
    /// own image and only falls back to the series when the episode has none.
    /// That is right everywhere the app draws a Next Up card — a still from the
    /// episode is more use than the show's poster — and wrong here, because the
    /// episode still is 16:9 and the cell is a poster. So the series is asked
    /// for first, and the episode is what's left if a show somehow has no
    /// poster of its own.
    ///
    /// Called on the main actor — see `TopShelf.publish` — since both this and
    /// `Artwork.url` read the session.
    static func posterURL(for item: BaseItem, server: String) -> URL? {
        let width = posterWidth
        if let seriesId = item.SeriesId, let tag = item.SeriesPrimaryImageTag {
            let q = [
                URLQueryItem(name: "maxWidth", value: String(width)),
                URLQueryItem(name: "tag", value: tag),
                URLQueryItem(name: "quality", value: "90"),
            ]
            return URL(string: "\(server)/Items/\(JellyfinClient.pathId(seriesId))/Images/Primary?\(JellyfinClient.encode(q))")
        }
        return Artwork.url(item, type: "Primary", width: width)
    }

    /// What the shelf actually draws a poster at, doubled for a 2x screen. Asked
    /// of TVServices rather than written down, because a cell that is 404 points
    /// wide today has not always been.
    private static var posterWidth: Int {
        let size = TVTopShelfSectionedContent.imageSize(for: .poster)
        return max(400, Int(size.width * 2))
    }

    /// `<item>-<tag>.jpg`, so the file name changes when the artwork does.
    private static func fileName(for item: BaseItem, url: URL) -> String {
        let tag = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "tag" }?.value
        let id = item.SeriesId ?? item.Id
        // Both come from the server, and both end up in a path: escaped, so
        // that neither can carry a "/" or a ".." out of the images directory.
        return "\(JellyfinClient.pathId(id))-\(JellyfinClient.pathId(tag ?? "notag")).jpg"
    }

    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let (data, response) = try? await NetworkPrivacy.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              !data.isEmpty
        else { return nil }
        return data
    }
}

#endif
