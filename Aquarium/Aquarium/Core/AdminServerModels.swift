//  The server dashboard's phase 4: libraries, plugins, API keys and backups.
//
//  Checked against Jellyfin 12.2.0 (the QA server's /api-docs/openapi.json
//  and live calls on a throwaway `aqtest-probe` library, key and repository
//  entry) on 2026-12-05. Worth knowing:
//
//  Libraries
//  - `GET /Library/VirtualFolders` lists every library with `Name`,
//    `CollectionType` (absent for "mixed"), `Locations`, `ItemId` and the
//    whole `LibraryOptions`. Libraries are named, not numbered: every call
//    that changes one takes its name. `ItemId` follows the folder on disk, so
//    it is **missing after a rename** until the server's next scan.
//  - `POST /Library/VirtualFolders?name=&collectionType=&paths=&refreshLibrary=`
//    with `{"LibraryOptions": {...}}` creates one (204). A name already taken
//    (any case) is **not refused**: the server quietly makes "Name2", so the
//    app refuses it first. A folder that doesn't exist: 400. No collection
//    type: a mixed library. Options left out of the body are not the web's
//    defaults but off (no internet metadata, no fetchers), so the app sends a
//    whole options object built from `/Libraries/AvailableOptions`.
//  - `POST /Library/VirtualFolders/LibraryOptions {Id, LibraryOptions}`, Id
//    being `ItemId`: every field left out goes back to its default (a partial
//    save lost the metadata language and emptied `PathInfos`). So the app
//    sends back the whole object as it came with only the changed fields
//    altered (`AdminLibraryOptions`). An unknown Id: 400.
//  - `POST /Library/VirtualFolders/Name?name=&newName=`: 204; a name another
//    library has: 409; changing only the case is allowed; unknown: 404.
//  - `POST /Library/VirtualFolders/Paths {Name, Path}` adds a folder (204).
//    The **same folder can be added again** (and again); the app refuses it.
//    A folder that doesn't exist or an unknown library: 404.
//    `DELETE /Library/VirtualFolders/Paths?name=&path=` takes one copy away;
//    an unknown path is a 204 that does nothing.
//  - `DELETE /Library/VirtualFolders?name=` removes the library (its files
//    stay on disk); with no name: 400.
//  - `POST /Items/{ItemId}/Refresh?metadataRefreshMode=&imageRefreshMode=`
//    scans one library (204). The `refreshLibrary` query on the calls above
//    starts a scan of every library, as the web dashboard does.
//  - Item counts: `/Items?ParentId={ItemId}&Recursive=true&IncludeItemTypes=&Limit=0`.
//  - The directory browser: `/Environment/Drives` (on a Mac, "/" and every
//    mounted volume), `/Environment/DirectoryContents?path=&includeDirectories=true`
//    (404 for a missing folder), `/Environment/ParentPath?path=` (a JSON
//    string; `null` at the top), `POST /Environment/ValidatePath {Path}`
//    (204, or 404 when it isn't there).
//  - `/Libraries/AvailableOptions?libraryContentType=&isNewLibrary=` lists the
//    fetchers per item type with `DefaultEnabled`; `/Localization/Cultures`
//    and `/Countries` the languages and countries.
//
//  Plugins
//  - `GET /Plugins`: Name, Version, Id (no dashes), CanUninstall, HasImage,
//    Status (Active, Restart, Deleted, Superseded, Malfunctioned,
//    NotSupported, Disabled). `POST /Plugins/{id}/{version}/Enable|Disable`,
//    `DELETE /Plugins/{id}/{version}`: 404 for an unknown plugin.
//  - `GET /Packages` is the catalog from every enabled repository: name,
//    guid, owner, category, versions (newest first) each with its
//    `repositoryName`/`repositoryUrl`. `POST /Packages/Installed/{name}?
//    assemblyGuid=&version=&repositoryUrl=` installs; unknown name: 404.
//    Nothing here was installed or uninstalled on the shared QA server.
//  - `GET /Repositories`; `POST /Repositories` **replaces the whole list**
//    and takes anything, a "URL" of "not a url" included; the app checks.
//  - A plugin's own settings page lives in the web client:
//    `/web/ConfigurationPages` names it, `{server}/web/#/configurationpage?name=`.
//
//  API keys
//  - `GET /Auth/Keys` → `{Items: [AuthenticationInfo]}`; `Id` is always 0,
//    so a key is known by its `AccessToken`. `POST /Auth/Keys?app=` → 204
//    with **no body**, so the new key is found by listing again; duplicate
//    app names are allowed; no `app`: 400. `DELETE /Auth/Keys/{key}` → 204,
//    even for a key that doesn't exist. A key is a password for the whole
//    server: it is never logged (`JellyfinClient.loggablePath`).
//
//  Backups
//  - `GET /Backup` → manifests (DateCreated, Path, ServerVersion, Options).
//    `POST /Backup/Create {Metadata, Trickplay, Subtitles, Database}` → the
//    new manifest (200; a database-only backup of the QA server is 2 MB and
//    took 0.6 s). There is no delete. Restore exists
//    (`POST /Backup/Restore`) and is deliberately not offered.

import Foundation

// MARK: - Libraries

/// A library's kind, as the server names it; `mixed` is sent as none at all.
enum AdminLibraryType: String, CaseIterable, Identifiable, Hashable, Sendable {
    case movies, tvshows, music, musicvideos, homevideos, books, mixed, boxsets

    var id: String { rawValue }

    init(server value: String?) {
        self = value.flatMap(AdminLibraryType.init(rawValue:)) ?? .mixed
    }

    /// What `collectionType` is sent as; nil for a mixed library.
    var serverValue: String? { self == .mixed ? nil : rawValue }

    var title: String {
        switch self {
        case .movies: "Movies"
        case .tvshows: "Shows"
        case .music: "Music"
        case .musicvideos: "Music Videos"
        case .homevideos: "Home Videos and Photos"
        case .books: "Books"
        case .mixed: "Mixed Movies and Shows"
        case .boxsets: "Collections"
        }
    }

    var symbol: String {
        switch self {
        case .movies: "film"
        case .tvshows: "tv"
        case .music: "music.note"
        case .musicvideos: "music.note.tv"
        case .homevideos: "photo.on.rectangle"
        case .books: "book"
        case .mixed: "square.stack"
        case .boxsets: "rectangle.stack"
        }
    }

    /// The kinds a new library can be (the web dashboard's list; collections
    /// are the server's own).
    static let creatable: [AdminLibraryType] = [.movies, .tvshows, .music, .musicvideos, .homevideos, .books, .mixed]

    /// What is counted for the list, as (item type, singular, plural).
    var counted: [(type: String, one: String, many: String)] {
        switch self {
        case .movies: [("Movie", "film", "films")]
        case .tvshows: [("Series", "show", "shows"), ("Episode", "episode", "episodes")]
        case .music: [("MusicAlbum", "album", "albums"), ("Audio", "song", "songs")]
        case .musicvideos: [("MusicVideo", "music video", "music videos")]
        case .homevideos: [("Video", "video", "videos"), ("Photo", "photo", "photos")]
        case .books: [("Book", "book", "books"), ("AudioBook", "audiobook", "audiobooks")]
        case .mixed: [("Movie", "film", "films"), ("Series", "show", "shows")]
        case .boxsets: [("BoxSet", "collection", "collections")]
        }
    }

    /// The `libraryContentType` asked of `/Libraries/AvailableOptions`.
    var optionsQuery: String? { self == .mixed ? nil : rawValue }
}

/// A library as `/Library/VirtualFolders` lists it.
struct AdminVirtualFolder: Decodable, Sendable, Identifiable, Hashable {
    var Name: String
    var CollectionType: String?
    var Locations: [String]
    var ItemId: String?
    var RefreshStatus: String?
    var RefreshProgress: Double?
    var options: AdminLibraryOptions

    var id: String { Name }
    var type: AdminLibraryType { AdminLibraryType(server: CollectionType) }
    var isScanning: Bool { (RefreshStatus ?? "Idle") != "Idle" }

    enum CodingKeys: String, CodingKey {
        case Name, CollectionType, Locations, ItemId, RefreshStatus, RefreshProgress, LibraryOptions
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        Name = try c.decode(String.self, forKey: .Name)
        CollectionType = try c.decodeIfPresent(String.self, forKey: .CollectionType)
        Locations = try c.decodeIfPresent([String].self, forKey: .Locations) ?? []
        ItemId = (try c.decodeIfPresent(String.self, forKey: .ItemId)).flatMap { $0.isEmpty ? nil : $0 }
        RefreshStatus = try c.decodeIfPresent(String.self, forKey: .RefreshStatus)
        RefreshProgress = try c.decodeIfPresent(Double.self, forKey: .RefreshProgress)
        options = try c.decodeIfPresent(AdminLibraryOptions.self, forKey: .LibraryOptions) ?? AdminLibraryOptions(raw: [:])
    }

    init(name: String, type: String?, locations: [String], itemId: String?, options: AdminLibraryOptions) {
        self.Name = name
        self.CollectionType = type
        self.Locations = locations
        self.ItemId = itemId
        self.options = options
    }

    nonisolated static func ordered(_ list: [AdminVirtualFolder]) -> [AdminVirtualFolder] {
        list.sorted { $0.Name.localizedStandardCompare($1.Name) == .orderedAscending }
    }
}

/// A library's options as the server sent them, every field kept, with
/// typed access to what the pages edit. Encodes back to the same JSON with
/// only the changed fields altered.
struct AdminLibraryOptions: Codable, Sendable, Hashable {
    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(from decoder: any Decoder) throws { raw = try [String: JSONValue](from: decoder) }
    func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    func flag(_ key: String, default value: Bool = false) -> Bool { raw[key]?.bool ?? value }
    mutating func setFlag(_ key: String, _ value: Bool) { raw[key] = .bool(value) }

    var isEnabled: Bool {
        get { flag("Enabled", default: true) }
        set { setFlag("Enabled", newValue) }
    }
    var realtimeMonitor: Bool {
        get { flag("EnableRealtimeMonitor") }
        set { setFlag("EnableRealtimeMonitor", newValue) }
    }
    var chapterImages: Bool {
        get { flag("EnableChapterImageExtraction") }
        set { setFlag("EnableChapterImageExtraction", newValue) }
    }
    var chapterImagesDuringScan: Bool {
        get { flag("ExtractChapterImagesDuringLibraryScan") }
        set { setFlag("ExtractChapterImagesDuringLibraryScan", newValue) }
    }
    var trickplay: Bool {
        get { flag("EnableTrickplayImageExtraction") }
        set { setFlag("EnableTrickplayImageExtraction", newValue) }
    }
    var trickplayDuringScan: Bool {
        get { flag("ExtractTrickplayImagesDuringLibraryScan") }
        set { setFlag("ExtractTrickplayImagesDuringLibraryScan", newValue) }
    }
    var internetMetadata: Bool {
        get { flag("EnableInternetProviders") }
        set { setFlag("EnableInternetProviders", newValue) }
    }
    /// Two letters ("en"); "" is the server's own default.
    var metadataLanguage: String {
        get { raw["PreferredMetadataLanguage"]?.string ?? "" }
        set { setText("PreferredMetadataLanguage", newValue) }
    }
    /// Two letters ("US"); "" is the server's own default.
    var metadataCountry: String {
        get { raw["MetadataCountryCode"]?.string ?? "" }
        set { setText("MetadataCountryCode", newValue) }
    }
    /// Days between automatic metadata refreshes; 0 is never.
    var refreshIntervalDays: Int {
        get { raw["AutomaticRefreshIntervalDays"]?.number.map { Int($0) } ?? 0 }
        set { raw["AutomaticRefreshIntervalDays"] = .number(Double(max(0, newValue))) }
    }
    /// Three-letter codes ("eng"); absent on the server when empty.
    var subtitleLanguages: [String] {
        get { raw["SubtitleDownloadLanguages"]?.strings ?? [] }
        set {
            if newValue.isEmpty, raw["SubtitleDownloadLanguages"] == nil { return }
            raw["SubtitleDownloadLanguages"] = .array(newValue.map { .string($0) })
        }
    }

    /// A text field; clearing one that wasn't there isn't a change.
    private mutating func setText(_ key: String, _ value: String) {
        if value.isEmpty, raw[key] == nil || raw[key] == .null { return }
        raw[key] = .string(value)
    }

    /// The options for one kind of item ("Movie", "Series"…), if the library
    /// has its own; the server's defaults apply when it hasn't.
    func typeOptions(_ type: String) -> [String: JSONValue]? {
        (raw["TypeOptions"]?.array ?? []).compactMap(\.object).first { $0["Type"]?.string == type }
    }

    /// The fetchers in use for one kind of item, in order, from what the
    /// server offers (`available`) and what the library says.
    func fetchers(_ kind: AdminFetcherKind, for type: String, available: [AdminOptionInfo]) -> [AdminFetcher] {
        AdminFetcher.list(available: available, own: typeOptions(type), kind: kind)
    }

    /// Set the fetchers for one kind of item: their order and which are on.
    /// The rest of that type's options (image limits…) stay as they were;
    /// a type without options of its own gets the server's defaults with it.
    mutating func setFetchers(_ list: [AdminFetcher], kind: AdminFetcherKind, for type: String,
                              defaultImageOptions: [JSONValue]) {
        var all = raw["TypeOptions"]?.array ?? []
        let index = all.firstIndex { $0.object?["Type"]?.string == type }
        var entry = index.flatMap { all[$0].object } ?? [
            "Type": .string(type),
            "MetadataFetchers": .array([]), "MetadataFetcherOrder": .array([]),
            "ImageFetchers": .array([]), "ImageFetcherOrder": .array([]),
            "ImageOptions": .array(defaultImageOptions),
            "SimilarItemProviders": .array([]), "SimilarItemProviderOrder": .array([]),
        ]
        entry[kind.enabledKey] = .array(list.filter(\.isOn).map { .string($0.name) })
        entry[kind.orderKey] = .array(list.map { .string($0.name) })
        if let index { all[index] = .object(entry) } else { all.append(.object(entry)) }
        raw["TypeOptions"] = .array(all)
    }

    /// The whole options object a new library is created with: the server's
    /// defaults for its kind, as the web dashboard builds them, plus the
    /// folders and the choices made on the sheet.
    static func newLibrary(available: AdminAvailableOptions, folders: [String], language: String,
                           country: String, realtime: Bool, chapterImages: Bool, trickplay: Bool) -> AdminLibraryOptions {
        func names(_ list: [AdminOptionInfo]) -> JSONValue { .array(list.map { .string($0.Name) }) }
        func off(_ list: [AdminOptionInfo]) -> JSONValue { .array(list.filter { !$0.isDefault }.map { .string($0.Name) }) }
        func on(_ list: [AdminOptionInfo]) -> JSONValue { .array(list.filter(\.isDefault).map { .string($0.Name) }) }
        var raw: [String: JSONValue] = [
            "Enabled": .bool(true),
            "EnablePhotos": .bool(true),
            "EnableRealtimeMonitor": .bool(realtime),
            "EnableLUFSScan": .bool(true),
            "EnableChapterImageExtraction": .bool(chapterImages),
            "ExtractChapterImagesDuringLibraryScan": .bool(chapterImages),
            "EnableTrickplayImageExtraction": .bool(trickplay),
            "ExtractTrickplayImagesDuringLibraryScan": .bool(trickplay),
            "SaveTrickplayWithMedia": .bool(false),
            "PathInfos": .array(folders.map { .object(["Path": .string($0)]) }),
            "SaveLocalMetadata": .bool(false),
            "EnableInternetProviders": .bool(true),
            "EnableAutomaticSeriesGrouping": .bool(true),
            "EnableEmbeddedTitles": .bool(false),
            "EnableEmbeddedExtrasTitles": .bool(false),
            "EnableEmbeddedEpisodeInfos": .bool(false),
            "AutomaticRefreshIntervalDays": .number(0),
            "SeasonZeroDisplayName": .string("Specials"),
            "MetadataSavers": on(available.MetadataSavers ?? []),
            "DisabledLocalMetadataReaders": off(available.MetadataReaders ?? []),
            "LocalMetadataReaderOrder": names(available.MetadataReaders ?? []),
            "DisabledSubtitleFetchers": off(available.SubtitleFetchers ?? []),
            "SubtitleFetcherOrder": names(available.SubtitleFetchers ?? []),
            "DisabledMediaSegmentProviders": off(available.MediaSegmentProviders ?? []),
            "MediaSegmentProviderOrder": names(available.MediaSegmentProviders ?? []),
            "DisabledLyricFetchers": off(available.LyricFetchers ?? []),
            "LyricFetcherOrder": names(available.LyricFetchers ?? []),
            "SkipSubtitlesIfEmbeddedSubtitlesPresent": .bool(false),
            "SkipSubtitlesIfAudioTrackMatches": .bool(true),
            "RequirePerfectSubtitleMatch": .bool(true),
            "SaveSubtitlesWithMedia": .bool(true),
            "SaveLyricsWithMedia": .bool(false),
            "AutomaticallyAddToCollection": .bool(false),
            "AllowEmbeddedSubtitles": .string("AllowAll"),
        ]
        if !language.isEmpty { raw["PreferredMetadataLanguage"] = .string(language) }
        if !country.isEmpty { raw["MetadataCountryCode"] = .string(country) }
        raw["TypeOptions"] = .array((available.TypeOptions ?? []).map { type in
            .object([
                "Type": .string(type.Type),
                "MetadataFetchers": on(type.MetadataFetchers ?? []),
                "MetadataFetcherOrder": names(type.MetadataFetchers ?? []),
                "ImageFetchers": on(type.ImageFetchers ?? []),
                "ImageFetcherOrder": names(type.ImageFetchers ?? []),
                "ImageOptions": .array(type.DefaultImageOptions ?? []),
            ])
        })
        return AdminLibraryOptions(raw: raw)
    }
}

/// Metadata or image fetchers: the two lists a type's options keep.
enum AdminFetcherKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case metadata, images
    var id: String { rawValue }
    var title: String { self == .metadata ? "Metadata" : "Images" }
    var enabledKey: String { self == .metadata ? "MetadataFetchers" : "ImageFetchers" }
    var orderKey: String { self == .metadata ? "MetadataFetcherOrder" : "ImageFetcherOrder" }
}

/// One fetcher, on or off, in its place.
struct AdminFetcher: Hashable, Sendable, Identifiable {
    var name: String
    var isOn: Bool
    var id: String { name }

    /// The server's fetchers for a type, in the library's order (any it
    /// doesn't list after, in the server's), on as the library says, or as
    /// the server's defaults say when the library has nothing of its own.
    static func list(available: [AdminOptionInfo], own: [String: JSONValue]?, kind: AdminFetcherKind) -> [AdminFetcher] {
        let order = own?[kind.orderKey]?.strings ?? []
        let enabled = own.map { Set($0[kind.enabledKey]?.strings ?? []) }
        let offered = available.map(\.Name)
        let sorted = order.filter(offered.contains) + offered.filter { !order.contains($0) }
        return sorted.map { name in
            let isOn = enabled.map { $0.contains(name) } ?? (available.first { $0.Name == name }?.isDefault ?? false)
            return AdminFetcher(name: name, isOn: isOn)
        }
    }
}

/// `/Libraries/AvailableOptions`.
struct AdminAvailableOptions: Decodable, Sendable, Hashable {
    var MetadataSavers: [AdminOptionInfo]?
    var MetadataReaders: [AdminOptionInfo]?
    var SubtitleFetchers: [AdminOptionInfo]?
    var LyricFetchers: [AdminOptionInfo]?
    var MediaSegmentProviders: [AdminOptionInfo]?
    var TypeOptions: [AdminTypeAvailable]?
}

struct AdminOptionInfo: Decodable, Sendable, Hashable {
    var Name: String
    var DefaultEnabled: Bool?
    var isDefault: Bool { DefaultEnabled == true }
}

struct AdminTypeAvailable: Decodable, Sendable, Hashable, Identifiable {
    var `Type`: String
    var MetadataFetchers: [AdminOptionInfo]?
    var ImageFetchers: [AdminOptionInfo]?
    var DefaultImageOptions: [JSONValue]?
    var id: String { self.Type }

    func offered(_ kind: AdminFetcherKind) -> [AdminOptionInfo] {
        (kind == .metadata ? MetadataFetchers : ImageFetchers) ?? []
    }
}

/// `/Localization/Cultures`.
struct AdminCulture: Decodable, Sendable, Hashable, Identifiable {
    var Name: String?
    var DisplayName: String?
    var TwoLetterISOLanguageName: String?
    var ThreeLetterISOLanguageName: String?
    var id: String { ThreeLetterISOLanguageName ?? Name ?? "" }
    var name: String { DisplayName ?? Name ?? id }
}

/// `/Localization/Countries`.
struct AdminCountry: Decodable, Sendable, Hashable, Identifiable {
    var Name: String?
    var DisplayName: String?
    var TwoLetterISORegionName: String?
    var id: String { TwoLetterISORegionName ?? Name ?? "" }
    var name: String { DisplayName ?? Name ?? id }
}

/// A folder in the server's directory browser.
struct AdminFileEntry: Decodable, Sendable, Hashable, Identifiable {
    var Name: String
    var Path: String
    var `Type`: String?
    var id: String { Path }
}

/// `/Items?Limit=0`: only the count.
struct AdminItemCount: Decodable, Sendable {
    var TotalRecordCount: Int?
}

/// `POST /Library/VirtualFolders`'s body.
struct AdminNewLibraryBody: Encodable, Sendable {
    var LibraryOptions: AdminLibraryOptions
}

/// `POST /Library/VirtualFolders/LibraryOptions`'s body.
struct AdminLibraryOptionsBody: Encodable, Sendable {
    var Id: String
    var LibraryOptions: AdminLibraryOptions
}

/// `POST /Library/VirtualFolders/Paths`'s body.
struct AdminLibraryPathBody: Encodable, Sendable, Equatable {
    var Name: String
    var Path: String
}

/// `POST /Environment/ValidatePath`'s body.
struct AdminValidatePathBody: Encodable, Sendable {
    var Path: String
    var ValidateWritable = false
    var IsFile = false
}

// MARK: - Plugins

struct AdminPlugin: Decodable, Sendable, Hashable, Identifiable {
    var Name: String
    var Version: String
    var Id: String
    var Description: String?
    var CanUninstall: Bool?
    var HasImage: Bool?
    var Status: String?

    var id: String { Id }
    var status: AdminPluginStatus { AdminPluginStatus(server: Status) }
    var canUninstall: Bool { CanUninstall == true }
    /// A plugin the server ships with: never uninstalled, and not worth
    /// disabling from a phone either.
    var isBundled: Bool { !canUninstall }

    nonisolated static func ordered(_ list: [AdminPlugin]) -> [AdminPlugin] {
        list.sorted { $0.Name.localizedStandardCompare($1.Name) == .orderedAscending }
    }
}

enum AdminPluginStatus: String, Sendable, Hashable {
    case active, restart, deleted, superseded, malfunctioned, notSupported, disabled, unknown

    init(server value: String?) {
        switch value {
        case "Active": self = .active
        case "Restart": self = .restart
        case "Deleted": self = .deleted
        case "Superseded", "Superceded": self = .superseded
        case "Malfunctioned": self = .malfunctioned
        case "NotSupported": self = .notSupported
        case "Disabled": self = .disabled
        default: self = .unknown
        }
    }

    var title: String {
        switch self {
        case .active: "Active"
        case .restart: "Restart needed"
        case .deleted: "Removed after a restart"
        case .superseded: "Replaced by a newer version"
        case .malfunctioned: "Not working"
        case .notSupported: "Not supported by this server"
        case .disabled: "Disabled"
        case .unknown: "Unknown"
        }
    }

    var needsRestart: Bool { self == .restart || self == .deleted }
    var isProblem: Bool { self == .malfunctioned || self == .notSupported }
}

/// A plugin in the catalog (`/Packages`).
struct AdminPackage: Decodable, Sendable, Hashable, Identifiable {
    var name: String
    var guid: String
    var description: String?
    var overview: String?
    var owner: String?
    var category: String?
    var versions: [AdminPackageVersion]?

    var id: String { guid }
    /// The newest version first.
    var latest: AdminPackageVersion? {
        (versions ?? []).max { AdminVersion($0.version) < AdminVersion($1.version) }
    }
    var summary: String {
        [overview, description].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return [name, summary, category ?? "", owner ?? ""].contains { $0.localizedCaseInsensitiveContains(q) }
    }
}

struct AdminPackageVersion: Decodable, Sendable, Hashable {
    var version: String
    var changelog: String?
    var targetAbi: String?
    var timestamp: String?
    var repositoryName: String?
    var repositoryUrl: String?
}

/// A dotted version, compared number by number ("5.0.0.0" < "10.0.0.0").
struct AdminVersion: Comparable, Hashable, Sendable {
    var parts: [Int]

    init(_ text: String) {
        parts = text.split(separator: ".").map { Int($0) ?? 0 }
        while parts.last == 0 { parts.removeLast() }
    }

    static func < (a: AdminVersion, b: AdminVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}

/// An installed plugin with a newer version in the catalog.
struct AdminPluginUpdate: Hashable, Sendable, Identifiable {
    var plugin: AdminPlugin
    var package: AdminPackage
    var version: AdminPackageVersion
    var id: String { plugin.Id }

    /// Updates for `plugins` from `catalog`, matched by id (the catalog's
    /// guid). A plugin with a newer version already waiting for a restart
    /// isn't listed again.
    static func find(_ plugins: [AdminPlugin], in catalog: [AdminPackage]) -> [AdminPluginUpdate] {
        let byGuid = Dictionary(catalog.map { (AdminPluginIds.normal($0.guid), $0) }, uniquingKeysWith: { a, _ in a })
        let installed = Dictionary(grouping: plugins, by: { AdminPluginIds.normal($0.Id) })
        return installed.compactMap { id, copies -> AdminPluginUpdate? in
            guard let package = byGuid[id], let latest = package.latest else { return nil }
            let newest = copies.max { AdminVersion($0.Version) < AdminVersion($1.Version) }!
            guard AdminVersion(newest.Version) < AdminVersion(latest.version), newest.status != .deleted else { return nil }
            return AdminPluginUpdate(plugin: newest, package: package, version: latest)
        }
        .sorted { $0.plugin.Name.localizedStandardCompare($1.plugin.Name) == .orderedAscending }
    }
}

enum AdminPluginIds {
    /// An id without dashes, lowercased: the catalog writes guids both ways.
    static func normal(_ id: String) -> String { id.replacingOccurrences(of: "-", with: "").lowercased() }
}

/// `/web/ConfigurationPages`: a plugin's settings page in the web client.
struct AdminConfigurationPage: Decodable, Sendable, Hashable {
    var Name: String
    var PluginId: String?
    var DisplayName: String?
}

/// A repository the catalog is read from.
struct AdminRepository: Codable, Sendable, Hashable, Identifiable {
    var Name: String
    var Url: String
    var Enabled: Bool?
    var id: String { Url }
}

// MARK: - API keys

struct AdminApiKeyPage: Decodable, Sendable {
    var Items: [AdminApiKey]?
}

/// An API key. The key itself is a password for the whole server: shown
/// masked until revealed, never logged, never kept by the app.
struct AdminApiKey: Decodable, Sendable, Hashable, Identifiable {
    var AccessToken: String
    var AppName: String?
    var DateCreated: String?
    var DateLastActivity: String?

    var id: String { AccessToken }
    var appName: String { (AppName?.isEmpty == false ? AppName : nil) ?? "Unnamed" }
    var created: Date? { Format.parseDate(DateCreated) }
    /// Nil for the server's "never" (year 1).
    var lastUsed: Date? {
        guard let date = Format.parseDate(DateLastActivity), date > Date(timeIntervalSince1970: 0) else { return nil }
        return date
    }
    var masked: String { Self.mask(AccessToken) }

    /// The last four characters, the rest dots.
    static func mask(_ key: String) -> String {
        guard key.count > 4 else { return String(repeating: "•", count: max(key.count, 4)) }
        return String(repeating: "•", count: 8) + key.suffix(4)
    }

    /// Newest first.
    nonisolated static func ordered(_ list: [AdminApiKey]) -> [AdminApiKey] {
        list.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }
}

// MARK: - Backups

/// What a backup holds beyond the database, which it always holds.
struct AdminBackupOptions: Codable, Sendable, Hashable {
    var Metadata = false
    var Trickplay = false
    var Subtitles = false
    var Database = true

    /// What it holds, in words.
    var contents: String {
        var parts = ["Database"]
        if Metadata { parts.append("Metadata") }
        if Subtitles { parts.append("Subtitles") }
        if Trickplay { parts.append("Trickplay") }
        return parts.formatted(.list(type: .and))
    }
}

/// `GET /Backup`: one backup.
struct AdminBackup: Decodable, Sendable, Hashable, Identifiable {
    var ServerVersion: String?
    var DateCreated: String?
    var Path: String
    var Options: AdminBackupOptions?

    var id: String { Path }
    var created: Date? { Format.parseDate(DateCreated) }
    var fileName: String { (Path as NSString).lastPathComponent }

    nonisolated static func ordered(_ list: [AdminBackup]) -> [AdminBackup] {
        list.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }
}

// MARK: - Guards

/// What the app won't send for phase 4, and why.
enum AdminServerRefusal: LocalizedError, Equatable, Sendable {
    case badName(String)
    case noLibrary
    case noFolder
    case folderAlreadyThere
    case lastFolder
    case noKey
    case noAppName
    case badRepository(String)
    case noPlugin

    var errorDescription: String? {
        switch self {
        case .badName(let why): why
        case .noLibrary: "No library was chosen."
        case .noFolder: "Choose a folder first."
        case .folderAlreadyThere: "That folder is already in this library."
        case .lastFolder: "A library needs at least one folder. Add another before removing this one."
        case .noKey: "No key was chosen."
        case .noAppName: "Give the key an app name, so you know later what it's for."
        case .badRepository(let why): why
        case .noPlugin: "No plugin was chosen."
        }
    }
}

enum AdminServerGuard {
    /// Why `name` can't be a library's name among `libraries`, or nil.
    /// `except` is the library being renamed, which may change its case.
    static func libraryNameRefusal(_ name: String, in libraries: [AdminVirtualFolder], except: String? = nil) -> AdminServerRefusal? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .badName("Give the library a name.") }
        if trimmed.contains(where: { "/\\:*?\"<>|".contains($0) }) {
            return .badName("A library's name can't have / \\ : * ? \" < > or | in it.")
        }
        let taken = libraries.contains {
            $0.Name.caseInsensitiveCompare(trimmed) == .orderedSame
                && $0.Name.caseInsensitiveCompare(except ?? "") != .orderedSame
        }
        if taken { return .badName("There's already a library called \(trimmed).") }
        return nil
    }

    /// Why `path` can't be added to `library`, or nil.
    static func addFolderRefusal(_ path: String, to library: AdminVirtualFolder) -> AdminServerRefusal? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .noFolder }
        if library.Locations.contains(where: { normal($0) == normal(trimmed) }) { return .folderAlreadyThere }
        return nil
    }

    /// A folder path compared without a trailing slash.
    static func normal(_ path: String) -> String {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while p.count > 1, p.hasSuffix("/") || p.hasSuffix("\\") { p.removeLast() }
        return p
    }

    /// Whether what was typed is the library's name, exactly.
    static func deleteConfirmed(_ typed: String, library: AdminVirtualFolder) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines) == library.Name
    }

    /// Why a repository can't be added, or nil.
    static func repositoryRefusal(name: String, url: String, in list: [AdminRepository]) -> AdminServerRefusal? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return .badRepository("Give the repository a name.") }
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        guard let parsed = URL(string: trimmed), let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http", parsed.host?.isEmpty == false else {
            return .badRepository("The address must start with https:// and point to the repository's manifest.json.")
        }
        if list.contains(where: { $0.Url.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return .badRepository("That repository is already listed.")
        }
        return nil
    }

    static func isBlank(_ text: String?) -> Bool {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
