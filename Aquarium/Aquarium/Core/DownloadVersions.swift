//  Which version of a title to download, when the server has several.
//
//  A version is a media source of the item ("2160p HEVC", "1080p H264"), and
//  each is a file of its own: its own size, tracks, length and markers. The
//  person is asked every time; nothing remembers what was chosen last.
//
//  The choice travels as the item itself with that source moved to the front
//  (`BaseItem.withVersion`): everything about a download (its address, size,
//  tracks, whether it can come down as it is) is worked out from the first
//  source, and so from the chosen one. The queue entry and the record keep its
//  id and name (`mediaSourceId`, `version`) so an item asked for again, after
//  a relaunch or for a retry, is put in the same order before it is used.

import SwiftUI

extension MediaSource {
    /// The server's name for a version ("2160p HEVC"), else its container.
    var versionLabel: String {
        if let name = Name, !name.isEmpty { return name }
        return Container?.uppercased() ?? "Version"
    }
}

extension BaseItem {
    /// The title's versions that can be asked for by id.
    var versions: [MediaSource] {
        (MediaSources ?? []).filter { !($0.Id ?? "").isEmpty }
    }

    /// The versions there is a choice between: none for one file, and none
    /// for music and audiobooks, which the server gives one file each.
    var downloadVersions: [MediaSource] {
        guard !isAudio, versions.count > 1 else { return [] }
        return versions
    }

    /// This item with that version first, and its length. Nil when the title
    /// has no such version.
    func withVersion(_ id: String) -> BaseItem? {
        guard var sources = MediaSources, let at = sources.firstIndex(where: { $0.Id == id }) else { return nil }
        let chosen = sources.remove(at: at)
        var out = self
        out.MediaSources = [chosen] + sources
        if let ticks = chosen.RunTimeTicks, ticks > 0 { out.RunTimeTicks = ticks }
        return out
    }

    /// The same for what a queue entry or a record noted: by id, else by
    /// name, since a file scanned again has a new id. With no name noted the
    /// title had one version, and the first stands. Nil when the version
    /// noted is not on the server any more.
    func withVersion(id: String?, name: String?) -> BaseItem? {
        if let id, let found = withVersion(id) { return found }
        guard let name else { return self }
        guard let same = versions.first(where: { $0.versionLabel == name }), let id = same.Id else { return nil }
        return withVersion(id)
    }
}

#if !os(tvOS)
extension DownloadRecord {
    /// `item` as this download has it: its version first.
    func inItsVersion(_ item: BaseItem) -> BaseItem {
        item.withVersion(id: mediaSourceId, name: version) ?? item
    }

    /// The id the server keeps this file's intro and credits markers under:
    /// each version has its own.
    var markersId: String { version == nil ? itemId : mediaSourceId ?? itemId }

    /// What the Downloads page says it is.
    var qualityText: String { DownloadVersions.rowText(version: version, quality: quality) }
}

extension QueuedDownload {
    var qualityText: String { DownloadVersions.rowText(version: version, quality: quality) }
}

/// One answer to "which version?", for a title or for a whole batch.
struct DownloadVersionChoice: Hashable, Identifiable, Sendable {
    enum Match: Hashable, Sendable {
        /// This file of this title.
        case source(String)
        /// Every episode's version of this name.
        case name(String)
        /// Every episode's version with a picture of this size: names that
        /// differ from one episode to the next say nothing about a season.
        case picture(String)
    }

    var label: String
    var match: Match
    var id: String {
        switch match {
        case .source(let id): id
        case .name(let name), .picture(let name): name
        }
    }

    /// Whether this settles which version of `items` is meant. A file's id
    /// does for the one title that has it; a name chosen for a season does
    /// for any of its episodes, and those without it take their first.
    func answers(_ items: [BaseItem]) -> Bool {
        guard case .source = match else { return true }
        return items.count == 1 && find(in: items[0]) != nil
    }

    /// `item` with this version first, or nil when it hasn't got it.
    func find(in item: BaseItem) -> BaseItem? {
        guard !item.downloadVersions.isEmpty else { return nil }
        switch match {
        case .source(let id):
            return item.withVersion(id)
        case .name(let name):
            return item.versions.first { $0.versionLabel == name }?.Id.flatMap(item.withVersion)
        case .picture(let size):
            return item.versions.first { DownloadVersions.picture(of: $0) == size }?.Id.flatMap(item.withVersion)
        }
    }

    /// The same, keeping the first version of an item without this one: what
    /// a batch does with an episode that has not got the version chosen.
    func apply(to item: BaseItem) -> BaseItem { find(in: item) ?? item }
}

/// "Which version?", asked after a quality was chosen where the menu could
/// not offer the versions itself: a card or a list whose item came without
/// its files. Shown by whichever window is in front.
struct DownloadVersionQuestion: Identifiable {
    let id = UUID()
    var title: String
    var choices: [DownloadVersionChoice]
    var act: @MainActor (DownloadVersionChoice) -> Void
}

enum DownloadVersions {
    /// What to ask before downloading these, or nothing when no item has
    /// more than one version.
    ///
    /// One title: its versions. Several (a season, a series): asked once for
    /// all of them. The names found, each once, in the order found, when at
    /// least two episodes share one; when no two do (names made of file
    /// names), the picture sizes; and the names after all where the sizes
    /// say nothing either.
    static func choices(for items: [BaseItem]) -> [DownloadVersionChoice] {
        let several = items.map(\.downloadVersions).filter { !$0.isEmpty }
        guard let first = several.first else { return [] }
        if items.count == 1 {
            return first.map { .init(label: $0.versionLabel, match: .source($0.Id ?? "")) }
        }
        let names = several.map { unique($0.map(\.versionLabel)) }
        let all = unique(names.flatMap { $0 })
        let shared = several.count == 1 || all.contains { name in names.filter { $0.contains(name) }.count > 1 }
        if !shared {
            let sizes = unique(several.flatMap { $0.compactMap(picture) })
            if sizes.count > 1 { return sizes.map { .init(label: $0, match: .picture($0)) } }
        }
        return all.map { .init(label: $0, match: .name($0)) }
    }

    /// The same for a menu to list: nothing for an account that may not
    /// download, converted copies included.
    @MainActor
    static func offered(for items: [BaseItem]) -> [DownloadVersionChoice] {
        TranscodeAccess.shared.rights.downloads ? choices(for: items) : []
    }

    /// "4K", "1080p".
    static func picture(of source: MediaSource) -> String? {
        Format.resolutionLabel(source.streams.first { $0.type == "Video" })
    }

    /// What a queue entry and a record keep about `item`, whose first source
    /// is the one being downloaded: its id, and its name when there was a
    /// choice.
    static func noted(_ item: BaseItem) -> (id: String?, name: String?) {
        guard !item.isAudio else { return (nil, nil) }
        return (item.MediaSources?.first?.Id, item.downloadVersions.first?.versionLabel)
    }

    /// What a row says of a download: its version, when the title had
    /// several, and its quality.
    static func rowText(version: String?, quality: String) -> String {
        guard let version, !version.isEmpty else { return quality }
        return quality.isEmpty ? version : "\(version) · \(quality)"
    }

    static func gone(_ name: String) -> String { "The \(name) version is no longer on the server" }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}

/// The versions of what a Download menu is for, each a submenu of its own
/// qualities. With one version, or for an account that may not download, the
/// qualities alone. `rows` is given the items with the version first.
struct DownloadVersionMenus<Rows: View>: View {
    let items: [BaseItem]
    let id: (DownloadVersionChoice) -> String
    @ViewBuilder let rows: ([BaseItem], DownloadVersionChoice?) -> Rows

    var body: some View {
        let choices = DownloadVersions.offered(for: items)
        if choices.isEmpty {
            rows(items, nil)
        } else {
            ForEach(choices) { choice in
                Menu {
                    rows(items.map(choice.apply), choice)
                } label: {
                    Text(choice.label)
                }
                .accessibilityIdentifier(id(choice))
            }
        }
    }
}

private struct DownloadVersionDialog: ViewModifier {
    var isMine: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.confirmationDialog(
            app.choosingDownloadVersion?.title ?? "",
            isPresented: Binding(
                get: { app.choosingDownloadVersion != nil && isMine },
                set: { if !$0 { app.choosingDownloadVersion = nil } }
            ),
            titleVisibility: .visible,
            presenting: app.choosingDownloadVersion
        ) { question in
            ForEach(question.choices) { choice in
                Button(choice.label) {
                    app.choosingDownloadVersion = nil
                    question.act(choice)
                }
                .accessibilityIdentifier(TestID.Shell.downloadVersion(choice.id))
            }
            Button("Cancel", role: .cancel) { app.choosingDownloadVersion = nil }
                .accessibilityIdentifier(TestID.Shell.downloadVersionCancel)
        }
    }
}
#endif

extension View {
    /// "Which version?" (`AppModel.choosingDownloadVersion`), where this
    /// window is the one in front.
    @ViewBuilder
    func downloadVersionDialog(isMine: Bool) -> some View {
        #if os(tvOS)
        self
        #else
        modifier(DownloadVersionDialog(isMine: isMine))
        #endif
    }
}
