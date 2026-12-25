//  What a download will weigh, for the menus that offer one.
//
//  The estimate itself is `JellyfinClient.estimateDownloadSize`: the server's
//  file size for an original, bitrate × runtime for an encode. What it needs
//  is the item's media sources, and most lists leave those out to stay light.
//  So the pages that offer a download hand over what they have — a title
//  page's own item, a season's episodes, an album's tracks fetched with their
//  files — and the menus read from here. Where nothing has been handed over,
//  the library copy is asked, then the item as it is; a menu with no figure
//  to give simply gives none.

#if !os(tvOS)
import Foundation
import Observation

@MainActor
@Observable
final class DownloadSizes {
    static let shared = DownloadSizes()

    /// Items with their media sources, by id.
    @ObservationIgnored private var sized: [String: BaseItem] = [:]
    /// What a season, series, album or playlist is made of, by its id. The
    /// one thing here a menu waits on, so the one thing observed.
    private var members: [String: [String]] = [:]
    @ObservationIgnored private var warming: Set<String> = []

    /// The account everything here was handed over under.
    @ObservationIgnored private var account: String?

    private init() {
        account = Preferences.shared.session?.accountKey
        watchAccount()
    }

    /// What a series or a playlist is made of is one account's view of one
    /// server: forgotten when the account changes, so the next one's menus
    /// don't count the last one's episodes.
    private func watchAccount() {
        withObservationTracking {
            _ = Preferences.shared.session?.accountKey
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let now = Preferences.shared.session?.accountKey
                if now != self.account {
                    self.account = now
                    self.forget()
                }
                self.watchAccount()
            }
        }
    }

    /// Drop everything handed over.
    func forget() {
        sized = [:]
        warming = []
        if !members.isEmpty { members = [:] }
    }

    // MARK: Handing over

    /// Keep these, where they carry what an estimate needs.
    func note(_ items: [BaseItem]) {
        for item in items where item.MediaSources?.isEmpty == false {
            sized[item.Id] = item
        }
    }

    /// Keep what `id` is made of.
    func note(_ items: [BaseItem], as id: String) {
        note(items)
        members[id] = items.map(\.Id)
    }

    /// Fetch what `id` is made of, for a menu that will want it.
    ///
    /// Once, unless `again`: the page has loaded its members anew (it was
    /// opened, come back to, refreshed, or something on it changed), and
    /// what was kept may be short of an episode the server has since been
    /// given. Kept for good, a series' menu went on saying "All 8 episodes
    /// are downloaded" with a ninth on the server, until the app was next
    /// launched. An answer that came back empty changes nothing: a request
    /// that failed reads the same as a season with nothing in it.
    func warm(_ id: String, again: Bool = false, load: () async -> [BaseItem]) async {
        guard again || members[id] == nil, !warming.contains(id) else { return }
        warming.insert(id)
        defer { warming.remove(id) }
        let asked = account
        let items = await load()
        // Answered for the account that asked, and it has gone.
        guard !items.isEmpty, asked == account else { return }
        // Only when it is a different list: an open menu is rebuilt by this.
        if items.map(\.Id) == members[id] {
            note(items)
        } else {
            note(items, as: id)
        }
    }

    // MARK: Reading

    /// The best copy of `item` there is for an estimate.
    func best(_ item: BaseItem) -> BaseItem {
        if item.MediaSources?.isEmpty == false { return item }
        if let kept = sized[item.Id] { return kept }
        if let copy = LibraryIndex.shared.item(item.Id), copy.MediaSources?.isEmpty == false { return copy }
        return item
    }

    /// What `id` is made of, as far as it has been handed over.
    func items(of id: String) -> [BaseItem]? {
        guard let ids = members[id] else { return nil }
        return ids.compactMap { sized[$0] }
    }

    /// About what downloading these at `quality` would add to the device:
    /// what is already on it, or on its way, is left out. Nil when nothing
    /// can be said. `startingOver`: what is on its way is counted, for a menu
    /// whose choices start it again at the rung.
    func bytes(_ items: [BaseItem], quality: DownloadQuality, startingOver: Bool = false) -> Int64? {
        let manager = DownloadManager.shared
        // The status alone: a menu showing this is open while it is read.
        let fresh = items.filter {
            manager.status(of: $0.Id) != .complete
                && (startingOver || manager.transferState(of: $0.Id) == nil)
        }
        guard !fresh.isEmpty else { return nil }
        return DownloadManager.estimateTotal(fresh.map(best), quality: quality)
    }

    /// The words a menu puts under a choice.
    static func text(_ bytes: Int64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        return "About \(Format.bytes(bytes))"
    }
}
#endif

import SwiftUI

/// One download choice in a menu: what it is, and under it what it weighs.
/// On a Mac, whose menus draw one line a row, the two share it.
/// A menu takes its row's title and subtitle from the button's label as it
/// stands, so the size sits beside the title rather than inside a `Label`'s
/// title, where it would be run into one line.
struct DownloadChoiceLabel: View {
    let title: String
    let size: String?
    let systemImage: String?

    init(_ title: String, size: String?, systemImage: String? = nil) {
        self.title = title
        self.size = size
        self.systemImage = systemImage
    }

    var body: some View {
        #if os(macOS)
        let line = size.map { "\(title) — \($0)" } ?? title
        if let systemImage { Label(line, systemImage: systemImage) } else { Text(line) }
        #else
        if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
        if let size { Text(size) }
        #endif
    }
}

/// Does what was chosen in a menu that shows how a download stands, once the
/// menu has closed. Done at once, it changed the menu's own rows while the
/// menu was closing, and iOS then left it open with the new ones: the
/// download had started, but it looked as if the tap had done nothing, and a
/// second tap started it over.
@MainActor
enum MenuChoice {
    static func act(_ action: @escaping @MainActor () async -> Void) {
        Task { @MainActor in
            // A Mac's menu is gone before its choice is acted on.
            #if !os(macOS)
            try? await Task.sleep(for: closing)
            #endif
            await action()
        }
    }

    /// Longer than the menu takes to go; nothing says when it has.
    static let closing: Duration = .milliseconds(500)
}

/// Words for a Download menu opened again on an item already on its way.
enum DownloadRedo {
    /// Over the rungs: choosing one is not a second copy but a fresh start.
    static let warning = "Choosing a quality stops the current download and downloads it again"

    /// The same over a season's or a series' rungs, for the episodes of it
    /// on their way; the rest are simply queued at the rung chosen.
    static func warning(episodes: Int) -> String {
        episodes == 1
            ? "Choosing a quality stops the episode downloading now and downloads it again"
            : "Choosing a quality stops the \(episodes) episodes downloading now and downloads them again"
    }
}
