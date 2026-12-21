//  What the server's admin endpoints answer, as this app reads them.
//
//  Checked field by field against Jellyfin 12.2.0 (the QA server, its
//  /api-docs/openapi.json and live answers) on 2026-12-05. Every field is
//  optional: an older server leaves some out, and a missing fact is a blank
//  row, never a page that fails to decode.
//
//  Calls are in `JellyfinClient+Admin.swift`; the pages are in
//  `Views/Admin/`.

import Foundation
import SwiftUI

// MARK: - The pages

/// A page of the server dashboard, inside Settings → Account.
///
/// Every page is pushed by value (`SettingsRoute.admin`), so later pages are
/// a case here and a row in `groups`, with nothing else to restructure.
enum AdminPage: String, CaseIterable, Identifiable, Hashable, Sendable, Codable {
    case overview, sessions, activity, logs
    // Phase 2.
    case tasks, devices
    // Phase 3 (not on Apple TV).
    case users
    // Phase 4 (not on Apple TV).
    case libraries, plugins, apiKeys, backups
    // Phase 5 (not on Apple TV).
    case general, playback, networking, branding, liveTV

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .sessions: "Active Sessions"
        case .activity: "Activity"
        case .logs: "Logs"
        case .tasks: "Scheduled Tasks"
        case .devices: "Devices"
        case .users: "Users"
        case .libraries: "Libraries"
        case .plugins: "Plugins"
        case .apiKeys: "API Keys"
        case .backups: "Backups"
        case .general: "General"
        case .playback: "Playback"
        case .networking: "Networking"
        case .branding: "Branding"
        case .liveTV: "Live TV"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "server.rack"
        case .sessions: "play.tv.fill"
        case .activity: "list.bullet.rectangle.fill"
        case .logs: "doc.text.fill"
        case .tasks: "clock.arrow.2.circlepath"
        case .devices: "ipad.and.iphone"
        case .users: "person.2.fill"
        case .libraries: "books.vertical.fill"
        case .plugins: "puzzlepiece.extension.fill"
        case .apiKeys: "key.fill"
        case .backups: "externaldrive.fill.badge.timemachine"
        case .general: "gearshape.fill"
        case .playback: "play.rectangle.fill"
        case .networking: "network"
        case .branding: "paintbrush.fill"
        case .liveTV: "antenna.radiowaves.left.and.right"
        }
    }

    var tint: Color {
        switch self {
        case .overview: Color(hex: 0x0EA5E9)
        case .sessions: Color(hex: 0x34A853)
        case .activity: Color(hex: 0xF0742A)
        case .logs: Color(hex: 0x8E8E93)
        case .tasks: Color(hex: 0x5856D6)
        case .devices: Color(hex: 0x0A84FF)
        case .users: Color(hex: 0xAF52DE)
        case .libraries: Color(hex: 0xFF9500)
        case .plugins: Color(hex: 0x30B0C7)
        case .apiKeys: Color(hex: 0xFFCC00)
        case .backups: Color(hex: 0x636366)
        case .general: Color(hex: 0x8E8E93)
        case .playback: Color(hex: 0xFF3B30)
        case .networking: Color(hex: 0x007AFF)
        case .branding: Color(hex: 0xFF2D55)
        case .liveTV: Color(hex: 0x34C759)
        }
    }

    /// What the page is for, in a line.
    var note: String {
        switch self {
        case .overview: "Version, status, folders and free space."
        case .sessions: "Who is watching what, and how it's being sent."
        case .activity: "Sign-ins, playback and changes on the server."
        case .logs: "The server's log files."
        case .tasks: "Library scans and upkeep: when they run, and running them now."
        case .devices: "Every device that has signed in, and who used it last."
        case .users: "Who can sign in, what they may do and see, and their passwords."
        case .libraries: "Folders, scans and how each library fetches its details."
        case .plugins: "What's installed, updates, and the catalog."
        case .apiKeys: "Keys that let other apps use the server."
        case .backups: "Copies of the server's database and settings."
        case .general: "The server's name, languages, folders and Quick Connect."
        case .playback: "Transcoding, hardware acceleration, resume and trickplay."
        case .networking: "Ports, HTTPS, addresses and remote access."
        case .branding: "The web client's sign-in message and look."
        case .liveTV: "Tuners, guide data and recordings."
        }
    }

    /// The groups of rows on the Account page, in order. Later phases add
    /// a group (Users; Libraries and Plugins; Configuration) or a page to one.
    ///
    /// An Apple TV gets phases 1 and 2 only.
    static let groups: [[AdminPage]] = {
        var groups: [[AdminPage]] = [
            [.overview, .sessions, .activity, .logs],
            [.tasks, .devices],
        ]
        #if !os(tvOS)
        groups.append([.users])
        groups.append([.libraries, .plugins, .apiKeys, .backups])
        groups.append([.general, .playback, .networking, .branding, .liveTV])
        #endif
        return groups
    }()
}

// MARK: - /Users/Me

/// Just the part of the signed-in user this app reads for the dashboard.
struct AdminMe: Decodable, Sendable {
    var Id: String?
    var Policy: PolicyPart?

    struct PolicyPart: Decodable, Sendable {
        var IsAdministrator: Bool?
        // What the account may convert, read from the same answer — see
        // `TranscodeAccess`.
        var EnableVideoPlaybackTranscoding: Bool?
        var EnableAudioPlaybackTranscoding: Bool?
        var EnablePlaybackRemuxing: Bool?
        var EnableContentDownloading: Bool?
    }

    /// The conversion switches, as `TranscodeRights` reads them.
    var transcodePolicy: TranscodeRights.Policy? {
        Policy.map {
            TranscodeRights.Policy(
                EnableVideoPlaybackTranscoding: $0.EnableVideoPlaybackTranscoding,
                EnableAudioPlaybackTranscoding: $0.EnableAudioPlaybackTranscoding,
                EnablePlaybackRemuxing: $0.EnablePlaybackRemuxing,
                EnableContentDownloading: $0.EnableContentDownloading)
        }
    }

    var isAdministrator: Bool { Policy?.IsAdministrator == true }
}

// MARK: - /System/Info

struct AdminSystemInfo: Decodable, Sendable {
    var Id: String?
    var ServerName: String?
    var Version: String?
    var ProductName: String?
    /// Empty on 12.x (Jellyfin stopped filling it in); older servers say
    /// "Linux", "Windows", "Darwin".
    var OperatingSystem: String?
    var OperatingSystemDisplayName: String?
    var SystemArchitecture: String?
    var LocalAddress: String?
    var HasPendingRestart: Bool?
    var IsShuttingDown: Bool?
    var HasUpdateAvailable: Bool?
    var CanSelfRestart: Bool?
    var ProgramDataPath: String?
    var WebPath: String?
    var ItemsByNamePath: String?
    var CachePath: String?
    var LogPath: String?
    var InternalMetadataPath: String?
    var TranscodingTempPath: String?

    /// The operating system as the server names it, or nil when it doesn't.
    var operatingSystem: String? {
        [OperatingSystemDisplayName, OperatingSystem].compactMap { $0 }.first { !$0.isEmpty }
    }

    /// The server's folders, in the order the web dashboard lists them;
    /// unreported ones left out.
    var paths: [(name: String, path: String)] {
        let all: [(String, String?)] = [
            ("Data", ProgramDataPath),
            ("Cache", CachePath),
            ("Logs", LogPath),
            ("Metadata", InternalMetadataPath),
            ("People and genres", ItemsByNamePath),
            ("Transcodes", TranscodingTempPath),
            ("Web client", WebPath),
        ]
        return all.compactMap { name, path in
            guard let path, !path.isEmpty else { return nil }
            return (name, path)
        }
    }

    /// What needs the administrator's attention, in words; empty when
    /// nothing does.
    var attention: [String] {
        var out: [String] = []
        if IsShuttingDown == true { out.append("Shutting down") }
        if HasPendingRestart == true { out.append("Restart needed") }
        if HasUpdateAvailable == true { out.append("Update available") }
        return out
    }
}

// MARK: - /System/Info/Storage (10.11 and later)

struct AdminStorage: Decodable, Sendable {
    var ProgramDataFolder: AdminFolderStorage?
    var WebFolder: AdminFolderStorage?
    var ImageCacheFolder: AdminFolderStorage?
    var CacheFolder: AdminFolderStorage?
    var LogFolder: AdminFolderStorage?
    var InternalMetadataFolder: AdminFolderStorage?
    var TranscodingTempFolder: AdminFolderStorage?
    var Libraries: [AdminLibraryStorage]?

    /// The server's own folders, named, in the order they are worth reading.
    var folders: [(name: String, storage: AdminFolderStorage)] {
        let all: [(String, AdminFolderStorage?)] = [
            ("Data", ProgramDataFolder),
            ("Cache", CacheFolder),
            ("Images", ImageCacheFolder),
            ("Metadata", InternalMetadataFolder),
            ("Transcodes", TranscodingTempFolder),
            ("Logs", LogFolder),
            ("Web client", WebFolder),
        ]
        return all.compactMap { name, storage in storage.map { (name, $0) } }
    }

    /// One row per disk rather than per folder: on most servers every folder
    /// is on the same disk, and seven identical bars say nothing. The
    /// first-named folder on each disk stands for it.
    var disks: [(names: [String], storage: AdminFolderStorage)] {
        var order: [String] = []
        var byDisk: [String: (names: [String], storage: AdminFolderStorage)] = [:]
        let everything = folders + (Libraries ?? []).flatMap { lib in
            (lib.Folders ?? []).map { (lib.Name ?? "Library", $0) }
        }
        for (name, storage) in everything {
            let key = storage.DeviceId ?? storage.Path ?? name
            if var entry = byDisk[key] {
                if !entry.names.contains(name) { entry.names.append(name) }
                byDisk[key] = entry
            } else {
                order.append(key)
                byDisk[key] = ([name], storage)
            }
        }
        return order.compactMap { byDisk[$0] }
    }
}

struct AdminFolderStorage: Decodable, Sendable {
    var Path: String?
    var FreeSpace: Int64?
    var UsedSpace: Int64?
    var StorageType: String?
    var DeviceId: String?

    /// How full the disk is, 0...1, or nil when the server didn't say.
    var fractionUsed: Double? {
        guard let used = UsedSpace, let free = FreeSpace, used >= 0, free >= 0, used + free > 0 else { return nil }
        return Double(used) / Double(used + free)
    }
}

struct AdminLibraryStorage: Decodable, Sendable {
    var Id: String?
    var Name: String?
    var Folders: [AdminFolderStorage]?
}

// MARK: - /Sessions

struct AdminSession: Decodable, Sendable, Identifiable {
    var Id: String
    var UserId: String?
    var UserName: String?
    var Client: String?
    var ApplicationVersion: String?
    var DeviceName: String?
    var DeviceId: String?
    var RemoteEndPoint: String?
    var LastActivityDate: String?
    var IsActive: Bool?
    /// True only while the client holds a live connection that commands
    /// can reach (see `AdminActionModels`).
    var SupportsRemoteControl: Bool?
    var SupportsMediaControl: Bool?
    /// The `GeneralCommandType`s the client takes: "DisplayMessage" for one
    /// that shows a message.
    var SupportedCommands: [String]?
    var NowPlayingItem: NowPlaying?
    var PlayState: PlayStatePart?
    var TranscodingInfo: AdminTranscodingInfo?

    var id: String { Id }

    struct NowPlaying: Decodable, Sendable {
        var Id: String?
        var Name: String?
        var `Type`: String?
        var SeriesName: String?
        var ParentIndexNumber: Int?
        var IndexNumber: Int?
        var RunTimeTicks: Int64?
        var ProductionYear: Int?
        var AlbumArtist: String?
        var Album: String?
    }

    struct PlayStatePart: Decodable, Sendable {
        var PositionTicks: Int64?
        var IsPaused: Bool?
        /// DirectPlay, DirectStream or Transcode.
        var PlayMethod: String?
    }

    var isPlaying: Bool { NowPlayingItem != nil }

    /// Who, in a word: the user, or the device when nobody is signed in.
    var who: String {
        if let name = UserName, !name.isEmpty { return name }
        return DeviceName ?? "Unknown"
    }

    /// "Living Room · Aquarium 1.7".
    var deviceLine: String {
        let client = [Client, ApplicationVersion].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return [DeviceName, client].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// What is playing, in one line: "Firefly · S1E3 · Our Mrs. Reynolds".
    var nowPlayingLine: String? {
        guard let item = NowPlayingItem else { return nil }
        var parts: [String] = []
        if let series = item.SeriesName, !series.isEmpty { parts.append(series) }
        if let season = item.ParentIndexNumber, let episode = item.IndexNumber {
            parts.append("S\(season)E\(episode)")
        }
        if let artist = item.AlbumArtist, !artist.isEmpty, item.SeriesName == nil { parts.append(artist) }
        parts.append(item.Name ?? "Untitled")
        return parts.joined(separator: " · ")
    }

    /// "12:04 of 1:42:10", or "12:04" with no running time.
    var positionLine: String? {
        guard isPlaying, let ticks = PlayState?.PositionTicks else { return nil }
        let here = Format.clock(Double(ticks) / 10_000_000)
        guard let total = NowPlayingItem?.RunTimeTicks, total > 0 else { return here }
        return "\(here) of \(Format.clock(Double(total) / 10_000_000))"
    }

    /// How far through, 0...1, for a bar.
    var progress: Double? {
        guard let ticks = PlayState?.PositionTicks, let total = NowPlayingItem?.RunTimeTicks, total > 0 else { return nil }
        return min(1, max(0, Double(ticks) / Double(total)))
    }

    /// Direct play, direct stream (remuxed), or transcode.
    var method: AdminPlayMethod? {
        guard isPlaying else { return nil }
        return AdminPlayMethod(playMethod: PlayState?.PlayMethod, transcoding: TranscodingInfo)
    }
}

struct AdminTranscodingInfo: Decodable, Sendable {
    var AudioCodec: String?
    var VideoCodec: String?
    var Container: String?
    var IsVideoDirect: Bool?
    var IsAudioDirect: Bool?
    var Bitrate: Int?
    var Framerate: Double?
    var CompletionPercentage: Double?
    var Width: Int?
    var Height: Int?
    var AudioChannels: Int?
    var HardwareAccelerationType: String?
    var TranscodeReasons: [String]?

    /// "H264 1920×1080 · AAC 2ch · 8.2 Mbps · VideoToolbox".
    var summary: String {
        var parts: [String] = []
        let video = [IsVideoDirect == true ? "Video copied" : VideoCodec?.uppercased(),
                     Width.flatMap { w in Height.map { "\(w)×\($0)" } }].compactMap { $0 }.joined(separator: " ")
        if !video.isEmpty { parts.append(video) }
        let audio = [IsAudioDirect == true ? "Audio copied" : AudioCodec?.uppercased(),
                     AudioChannels.map { "\($0)ch" }].compactMap { $0 }.joined(separator: " ")
        if !audio.isEmpty { parts.append(audio) }
        if let bitrate = Bitrate, bitrate > 0 {
            parts.append(String(format: "%.1f Mbps", Double(bitrate) / 1_000_000))
        }
        if let hw = HardwareAccelerationType, !hw.isEmpty, hw != "none" { parts.append(Self.hardwareName(hw)) }
        return parts.joined(separator: " · ")
    }

    static func hardwareName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "videotoolbox": "VideoToolbox"
        case "qsv": "Intel Quick Sync"
        case "nvenc": "NVIDIA NVENC"
        case "vaapi": "VA-API"
        case "amf": "AMD AMF"
        case "rkmpp": "Rockchip MPP"
        case "v4l2m2m": "V4L2"
        default: raw
        }
    }

    /// The server's reasons, in words, in the order it gave them.
    var reasons: [String] { (TranscodeReasons ?? []).map(AdminPlayMethod.reasonWords) }
}

/// How a session's stream is being sent.
enum AdminPlayMethod: Equatable, Sendable {
    case directPlay
    case directStream
    case transcode

    init(playMethod: String?, transcoding: AdminTranscodingInfo?) {
        switch playMethod?.lowercased() {
        case "directplay": self = .directPlay
        case "directstream": self = .directStream
        case "transcode":
            // Jellyfin reports a remux (both streams copied into a new
            // container) as a transcode; it is a direct stream.
            if let t = transcoding, t.IsVideoDirect == true, t.IsAudioDirect == true {
                self = .directStream
            } else {
                self = .transcode
            }
        default:
            self = transcoding == nil ? .directPlay : .transcode
        }
    }

    var title: String {
        switch self {
        case .directPlay: "Direct play"
        case .directStream: "Direct stream"
        case .transcode: "Transcoding"
        }
    }

    /// One of Jellyfin's `TranscodeReason` names, as a sentence fragment.
    static func reasonWords(_ raw: String) -> String {
        switch raw {
        case "ContainerNotSupported": "Container not supported"
        case "VideoCodecNotSupported": "Video codec not supported"
        case "AudioCodecNotSupported": "Audio codec not supported"
        case "SubtitleCodecNotSupported": "Subtitles need burning in"
        case "AudioIsExternal": "Audio is a separate file"
        case "SecondaryAudioNotSupported": "Second audio track not supported"
        case "VideoProfileNotSupported": "Video profile not supported"
        case "VideoLevelNotSupported": "Video level not supported"
        case "VideoResolutionNotSupported": "Resolution too high"
        case "VideoBitDepthNotSupported": "Video bit depth not supported"
        case "VideoFramerateNotSupported": "Frame rate not supported"
        case "RefFramesNotSupported": "Reference frames not supported"
        case "AnamorphicVideoNotSupported": "Anamorphic video not supported"
        case "InterlacedVideoNotSupported": "Interlaced video not supported"
        case "AudioChannelsNotSupported": "Too many audio channels"
        case "AudioProfileNotSupported": "Audio profile not supported"
        case "AudioSampleRateNotSupported": "Audio sample rate not supported"
        case "AudioBitDepthNotSupported": "Audio bit depth not supported"
        case "ContainerBitrateExceedsLimit": "Bitrate over the limit"
        case "VideoBitrateNotSupported": "Video bitrate over the limit"
        case "AudioBitrateNotSupported": "Audio bitrate over the limit"
        case "UnknownVideoStreamInfo": "Video stream unknown"
        case "UnknownAudioStreamInfo": "Audio stream unknown"
        case "DirectPlayError": "Direct play failed"
        case "VideoRangeTypeNotSupported": "HDR type not supported"
        case "VideoCodecTagNotSupported": "Video codec tag not supported"
        case "StreamCountExceedsLimit": "Too many streams"
        case "VideoRotationNotSupported": "Rotated video not supported"
        default: Self.spaced(raw)
        }
    }

    /// "SomeNewReason" → "Some new reason", for a name this list predates.
    static func spaced(_ raw: String) -> String {
        var out = ""
        for (i, ch) in raw.enumerated() {
            if ch.isUppercase, i > 0 { out.append(" ") ; out.append(Character(ch.lowercased())) } else { out.append(ch) }
        }
        return out
    }
}

// MARK: - /System/ActivityLog/Entries

struct AdminActivityPage: Decodable, Sendable {
    var Items: [AdminActivityEntry]?
    var TotalRecordCount: Int?
    var StartIndex: Int?
}

struct AdminActivityEntry: Decodable, Sendable, Identifiable {
    var Id: Int64
    var Name: String?
    var Overview: String?
    var ShortOverview: String?
    var `Type`: String?
    var ItemId: String?
    var Date: String?
    var UserId: String?
    var Severity: String?

    var id: Int64 { Id }
    var date: Foundation.Date? { Format.parseDate(Date) }
    var severity: AdminSeverity { AdminSeverity(raw: Severity) }
}

/// A log level, as the activity log and its colours read it.
enum AdminSeverity: String, Sendable {
    case trace, debug, information, warning, error, critical, none

    init(raw: String?) {
        self = AdminSeverity(rawValue: (raw ?? "").lowercased()) ?? .information
    }

    var title: String {
        switch self {
        case .trace: "Trace"
        case .debug: "Debug"
        case .information: "Info"
        case .warning: "Warning"
        case .error: "Error"
        case .critical: "Critical"
        case .none: "None"
        }
    }

    var symbol: String {
        switch self {
        case .warning: "exclamationmark.triangle.fill"
        case .error, .critical: "xmark.octagon.fill"
        default: "info.circle.fill"
        }
    }

    var tone: StatusPill.Tone {
        switch self {
        case .warning: .warn
        case .error, .critical: .bad
        default: .neutral
        }
    }
}

// MARK: - /System/Logs

struct AdminLogFile: Decodable, Sendable, Identifiable, Hashable {
    var Name: String
    var Size: Int64?
    var DateCreated: String?
    var DateModified: String?

    var id: String { Name }
    var modified: Date? { Format.parseDate(DateModified) }
    var sizeText: String { Size.map(Format.bytes) ?? "" }
}

/// A log file's text as lines, for a reader that draws one line at a time.
///
/// A log runs to megabytes; one `Text` holding all of it lays the whole lot
/// out at once and stalls. Split here, the reader is a lazy list of lines.
struct AdminLogText: Sendable {
    let lines: [String]
    /// True when the file was longer than `limit` and only its end is kept.
    let isTruncated: Bool

    /// The most lines kept: the end of the file, which is the part read.
    static let limit = 50_000

    init(data: Data, limit: Int = AdminLogText.limit) {
        let text = String(decoding: data, as: UTF8.self)
        var all = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if all.last?.isEmpty == true { all.removeLast() }
        if all.count > limit {
            lines = Array(all.suffix(limit))
            isTruncated = true
        } else {
            lines = all
            isTruncated = false
        }
    }

    /// The lines containing `query`, case ignored; all of them when it's empty.
    func matching(_ query: String) -> [(index: Int, line: String)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let indexed = lines.enumerated().map { (index: $0.offset, line: $0.element) }
        guard !q.isEmpty else { return indexed }
        return indexed.filter { $0.line.range(of: q, options: .caseInsensitive) != nil }
    }

    /// How bad a line is, from the level Jellyfin writes in brackets:
    /// `[12:00:01] [WRN] [12] ...`.
    static func severity(of line: String) -> AdminSeverity {
        let head = line.prefix(40)
        if head.contains("[ERR]") || head.contains("[FTL]") { return .error }
        if head.contains("[WRN]") { return .warning }
        return .information
    }
}
