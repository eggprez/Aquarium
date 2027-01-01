//  Everything Settings can change, and the saved session it hangs off.
//
//  The Linux build keeps this in ~/.config/fellyjin/config.json. Here it is
//  UserDefaults, with the same key names wherever the setting still means
//  something on Apple platforms — the ones that were about driving an mpv
//  process (binary path, hwdec, audio device names) have no counterpart and are
//  gone rather than left as dead controls.

import Foundation
import Observation

/// Which stream quality a session is pinned to. `nil` maxBitrate is direct play.
struct QualityChoice: Hashable, Sendable, Identifiable {
    var label: String
    /// The same rung in the handful of characters a button on top of the picture
    /// has room for.
    var short: String
    var maxBitrate: Int?
    /// The picture size this rung's bitrate is meant to carry.
    ///
    /// Not decoration, and not something the server works out for itself.
    /// `MaxStreamingBitrate` caps the bits and nothing else, so a rung that
    /// named a resolution without sending one was asking for the source at its
    /// full size and a fraction of its bitrate — 1080p at 1.5 Mbps, which looks
    /// far worse than the 480p the label promised. `DeviceProfile.build` turns
    /// these into the profile conditions that actually make the server scale.
    var maxWidth: Int?
    var maxHeight: Int?
    var id: String { label }
}

enum Quality {
    /// The rungs, highest first — the order adaptive quality steps through.
    ///
    /// The bitrate is the whole stream, audio included, because that is what
    /// `MaxStreamingBitrate` caps; the video target underneath each one is the
    /// ceiling less about 0.8 Mbps for surround. They are set for a medium-high
    /// H.264 encode of 24–30fps live action on server hardware (QSV/NVENC/
    /// VAAPI), which needs roughly a quarter more bits than x264 would for the
    /// same picture. Grain wants more than this and animation less; 50/60fps
    /// wants about 1.4×, which is what the second 1080p rung is there for.
    ///
    /// One ladder rather than two even though HEVC needs ~60% of these numbers:
    /// an HEVC source that stays HEVC through the transcode (see
    /// `DeviceProfile.remuxableVideo`) simply lands well under its ceiling, and
    /// a ceiling nobody reaches costs nothing.
    static let choices: [QualityChoice] = [
        .init(label: "Direct Play (original)", short: "Original", maxBitrate: nil),
        .init(label: "36 Mbps · 4K", short: "4K", maxBitrate: 36_000_000,
              maxWidth: 3840, maxHeight: 2160),
        .init(label: "20 Mbps · 1440p", short: "1440p", maxBitrate: 20_000_000,
              maxWidth: 2560, maxHeight: 1440),
        .init(label: "16 Mbps · 1080p", short: "1080p·16", maxBitrate: 16_000_000,
              maxWidth: 1920, maxHeight: 1080),
        .init(label: "10 Mbps · 1080p", short: "1080p·10", maxBitrate: 10_000_000,
              maxWidth: 1920, maxHeight: 1080),
        .init(label: "5 Mbps · 720p", short: "720p", maxBitrate: 5_000_000,
              maxWidth: 1280, maxHeight: 720),
        .init(label: "2.5 Mbps · 480p", short: "480p", maxBitrate: 2_500_000,
              maxWidth: 854, maxHeight: 480),
    ]

    static func label(for bitrate: Int?) -> String {
        choices.first { $0.maxBitrate == bitrate }?.label ?? "Custom"
    }

    /// The rungs worth offering for a file: Direct, and nothing bigger than
    /// the file is — a 4K row on a 720p episode only spends bandwidth. The
    /// smallest rung stays whatever the file, for a connection that can't
    /// carry even that. Every rung when the file's size isn't known.
    static func choices(for source: MediaSource?) -> [QualityChoice] {
        guard let size = Upscale.size(of: source) else { return choices }
        let smallest = choices.last
        return choices.filter {
            $0.maxBitrate == nil || $0 == smallest || Upscale.fits(width: $0.maxWidth, height: $0.maxHeight, in: size)
        }
    }

    /// Where Auto's ladder starts for a file: the best transcode at the
    /// file's own picture size — the top rung `choices(for:)` offers past
    /// Direct (the 4K rung when the size isn't known). Auto never plays the
    /// original itself: a climb from a transcode to the file swapped the
    /// whole delivery under the picture, and was the most jarring move it
    /// made (2026-12-15). Direct is still there to pick by hand.
    static func autoTop(for source: MediaSource?) -> Int {
        choices(for: source).lazy.compactMap(\.maxBitrate).first ?? choices[1].maxBitrate!
    }

    /// What Auto's top asks the server for: the rung, or the file's own
    /// bitrate and room for the sound where that is more. Under it the
    /// server copies an H.264 or HEVC picture into the stream untouched — the
    /// original bitrate and resolution, through the same HLS path as every
    /// other rung — where a 40 Mbps file under a 16 Mbps rung was re-encoded.
    /// Held under `copyCeilingLimit`, past which an encode (a codec that
    /// can't be copied) is refused by VideoToolbox.
    static func autoTopCeiling(for source: MediaSource?) -> Int {
        let top = autoTop(for: source)
        guard let bitrate = source?.Bitrate, bitrate > 0 else { return top }
        return max(top, min(bitrate + copyMargin, copyCeilingLimit))
    }

    /// The sound and the container on top of the file's stated bitrate, so
    /// the server's video budget (the ceiling less the audio) still covers
    /// the picture it is copying.
    static let copyMargin = 1_500_000
    static let copyCeilingLimit = 120_000_000

    /// What Auto's top takes off the line where that is more than its rung —
    /// a heavy file whose picture is copied — else nil.
    static func autoTopNeed(for source: MediaSource?) -> Int? {
        let ceiling = autoTopCeiling(for: source)
        return ceiling > autoTop(for: source) ? ceiling : nil
    }

    /// Whether a file's picture is HDR of any kind: HDR10, HLG, Dolby Vision.
    /// The finer reading where the server gives one, else its plain
    /// `SDR` / `HDR`. A file that says neither is taken for SDR.
    static func isHDR(_ source: MediaSource?) -> Bool {
        guard let video = source?.streams.first(where: { $0.type == "Video" }) else { return false }
        if let type = video.VideoRangeType?.uppercased(), !type.isEmpty, type != "UNKNOWN" { return type != "SDR" }
        return video.VideoRange?.uppercased() == "HDR"
    }

    /// Whether Auto asking for `bitrate` of this file is given a picture the
    /// server made, and not the file's own: a rung under Auto's top and
    /// under every rung that leaves the file as it is (`untouchedRung`).
    /// For an HDR file that picture is the server's SDR conversion, which is
    /// where `PlayerModel.keepsSDR` starts.
    static func autoConverts(_ bitrate: Int?, source: MediaSource?) -> Bool {
        guard let bitrate else { return false }
        return rungIndex(bitrate) > max(rungIndex(autoTop(for: source)), untouchedRung(for: source))
    }

    /// The rung Auto opens at on a line of `bitsPerSecond`: what `fitting`
    /// says, as Auto may have it, and the rung below the top where the top
    /// takes more than the line carries.
    static func autoFitting(_ bitsPerSecond: Double, source: MediaSource?) -> Int {
        let rung = autoRung(fitting(bitsPerSecond, source: source), source: source)
        guard rung == autoTop(for: source), let need = autoTopNeed(for: source),
              bitsPerSecond * SpeedCheck.headroom < Double(need) else { return rung }
        return choices[min(rungIndex(rung) + 1, choices.count - 1)].maxBitrate!
    }

    /// A rung Auto would open at or climb to, as Auto may have it: the
    /// original (nil) is the top transcode, and nothing goes past the top.
    static func autoRung(_ bitrate: Int?, source: MediaSource?) -> Int {
        let top = autoTop(for: source)
        guard let bitrate, rungIndex(bitrate) > rungIndex(top) else { return top }
        return bitrate
    }

    /// The rung the next title opens at when it follows another under Auto
    /// (the next episode, Play Next, the queue) and `rung` is what the one
    /// before was playing at. Below its own top, the line was what held it
    /// there, so the rung is carried, and never past the new top. At its
    /// own top, a next title whose top is the same or smaller opens at its
    /// own. One whose top is bigger (a 4K film after a 1080p one) has never
    /// been tried on this line: with `line` known, the connection's speed
    /// in bits per second, it opens at the best rung that carries
    /// (`autoFitting`), no lower than the rung that was playing; with none,
    /// at the rung that was playing, and the policy climbs from there to
    /// the new top (`AdaptiveQuality.begin(newTitle:)`). Opened at its top
    /// unasked, the 4K stream was one a 20 Mbps line could not carry.
    /// A title that doesn't say how big it is keeps the rung as it was.
    static func autoCarried(_ rung: Int?, from previous: MediaSource?, to next: MediaSource?,
                            line: Double? = nil) -> Int? {
        guard let rung, let next else { return rung }
        let top = autoTop(for: next)
        // Held under its top by the line: carried, and never past the new top.
        guard rungIndex(rung) <= rungIndex(autoTop(for: previous)) else {
            return rungIndex(rung) < rungIndex(top) ? top : rung
        }
        guard rungIndex(top) < rungIndex(rung) else { return top }
        guard let line, line > 0 else { return rung }
        let fit = autoFitting(line, source: next)
        return rungIndex(fit) > rungIndex(rung) ? rung : fit
    }

    static func shortLabel(for bitrate: Int?) -> String {
        choices.first { $0.maxBitrate == bitrate }?.short ?? "Custom"
    }

    /// Where a bitrate sits on the ladder: 0 is direct play, and a higher
    /// index is a smaller stream. A bitrate that isn't a rung is read as the
    /// rung `snapped` would make of it.
    static func rungIndex(_ bitrate: Int?) -> Int {
        let rung = snapped(bitrate)
        return choices.firstIndex { $0.maxBitrate == rung } ?? 0
    }

    /// The smallest rung that still leaves this file as it is: it and every
    /// rung above it allow the file's own bitrate and picture size, so the
    /// server sends the original whichever of them is asked for. Adaptive
    /// quality steps down from here rather than from direct play — a 6 Mbps
    /// 1080p file walked through 4K, 1440p and both 1080p rungs, reopening
    /// the same file each time, before 720p changed anything. 0 when the file
    /// says too little to tell.
    static func untouchedRung(for source: MediaSource?) -> Int {
        guard let source, let bitrate = source.Bitrate, bitrate > 0,
              let video = source.streams.first(where: { $0.type == "Video" }),
              let width = video.Width, let height = video.Height, width > 0, height > 0
        else { return 0 }
        var last = 0
        for (index, choice) in choices.enumerated().dropFirst() {
            guard let max = choice.maxBitrate, bitrate <= max,
                  let w = choice.maxWidth, let h = choice.maxHeight, width <= w, height <= h
            else { break }
            last = index
        }
        return last
    }

    /// What the error card's "Try a smaller stream" asks for: the 720p rung,
    /// or the rung below whatever was already playing at or under it. It
    /// used to ask for a flat 4 Mbps, which is no rung: the quality pill read
    /// "Custom" and the size cap resolved to 480p.
    static func smallerStream(than bitrate: Int?) -> Int? {
        let floor = choices.firstIndex { $0.maxBitrate == 5_000_000 } ?? choices.count - 1
        let index = max(floor, rungIndex(bitrate) + 1)
        return choices[min(index, choices.count - 1)].maxBitrate
    }

    /// A stored bitrate moved onto the current ladder.
    ///
    /// The rungs are not the ones earlier builds wrote, and a saved default of
    /// 4 Mbps — 720p on the old ladder — matches nothing here: the Settings
    /// picker draws a blank row for a tag that isn't in its list, and the
    /// bitrate quietly stops meaning a resolution. Snapping up to the smallest
    /// rung that contains it keeps the resolution the person chose (4 Mbps was
    /// 720p and becomes the 5 Mbps 720p rung) at the cost of a little more
    /// bandwidth, which is the trade this ladder was rebuilt to make anyway.
    /// Direct play stays direct play.
    static func snapped(_ bitrate: Int?) -> Int? {
        guard let bitrate else { return nil }
        if choices.contains(where: { $0.maxBitrate == bitrate }) { return bitrate }
        let rungs = choices.compactMap(\.maxBitrate)
        return rungs.filter { $0 >= bitrate }.min() ?? rungs.max()
    }

    /// The size cap that belongs with a bitrate ceiling.
    ///
    /// A bitrate that isn't one of ours — a rung from an older build still in
    /// UserDefaults, a value synced from a device on a different version — gets
    /// the cap of the largest rung that fits inside it rather than no cap at
    /// all. No cap at all is the fault this field exists to stop, so an
    /// unrecognised number must not be the one case that reintroduces it.
    static func cap(for bitrate: Int?) -> (width: Int, height: Int)? {
        guard let bitrate else { return nil }
        let sized = choices.filter { $0.maxWidth != nil && $0.maxHeight != nil }
        let match = sized.first { $0.maxBitrate == bitrate }
            ?? sized.filter { ($0.maxBitrate ?? .max) <= bitrate }.first
            ?? sized.last
        guard let match, let w = match.maxWidth, let h = match.maxHeight else { return nil }
        return (w, h)
    }
}

struct DownloadQuality: Hashable, Sendable, Identifiable {
    var label: String
    var original: Bool = false
    var videoBitrate: Int?
    var maxWidth: Int?
    /// Sent alongside the width. A width cap on its own does nothing to a
    /// portrait or anamorphic source, which then downloads at full size.
    var maxHeight: Int?
    var id: String { label }

    /// The label without its "(transcoded)", for a menu that has no width to
    /// spare. `label` itself can't lose it: it is what gets written into a
    /// download's meta.json — see `DownloadQualities.named`. In a list headed
    /// by "Original", every other rung being a transcode goes without saying.
    var menuLabel: String {
        original ? "Original" : label.replacingOccurrences(of: " (transcoded)", with: "")
    }
}

/// Whether a quality rung would make a file bigger than it is.
enum Upscale {
    /// The file's picture size, when the server knows it.
    static func size(of source: MediaSource?) -> (width: Int, height: Int)? {
        guard let video = source?.streams.first(where: { $0.type == "Video" }),
              let width = video.Width, let height = video.Height, width > 0, height > 0 else { return nil }
        return (width, height)
    }

    /// A rung fits when the file fills it either way: a 1920×800 film is a
    /// 1080p film, though shorter than 1080.
    static func fits(width: Int?, height: Int?, in size: (width: Int, height: Int)) -> Bool {
        (width ?? .max) <= size.width || (height ?? .max) <= size.height
    }
}

enum DownloadQualities {
    /// The same ladder as `Quality.choices`, less the audio: this bitrate is
    /// sent as `VideoBitrate` and the 192 kbps stereo AAC alongside it is
    /// separate. A download is always H.264 — see `JellyfinClient.downloadURL`
    /// — so unlike the streaming rungs there is no HEVC case to leave headroom
    /// for, and these are simply the video targets.
    static let all: [DownloadQuality] = [
        .init(label: "Original quality", original: true),
        .init(label: "4K · 34 Mbps (transcoded)", videoBitrate: 34_000_000, maxWidth: 3840, maxHeight: 2160),
        .init(label: "1440p · 18 Mbps (transcoded)", videoBitrate: 18_000_000, maxWidth: 2560, maxHeight: 1440),
        .init(label: "1080p · 9 Mbps (transcoded)", videoBitrate: 9_000_000, maxWidth: 1920, maxHeight: 1080),
        .init(label: "720p · 4.5 Mbps (transcoded)", videoBitrate: 4_500_000, maxWidth: 1280, maxHeight: 720),
        .init(label: "480p · 2 Mbps (transcoded)", videoBitrate: 2_000_000, maxWidth: 854, maxHeight: 480),
    ]

    /// The rungs worth offering for a file: Original, and nothing bigger than
    /// the file is, keeping the smallest for a phone short of space. Every
    /// rung when the file's size isn't known.
    static func choices(for source: MediaSource?) -> [DownloadQuality] {
        guard let size = Upscale.size(of: source) else { return all }
        let smallest = all.last
        return all.filter { $0.original || $0 == smallest || Upscale.fits(width: $0.maxWidth, height: $0.maxHeight, in: size) }
    }

    /// What an "original" of a source that can't be stream-copied is encoded
    /// to, or nil when it can be. The size is the source's own; the bitrate
    /// is the lowest rung that holds that size.
    static func encodeOfOriginal(source: MediaSource?) -> DownloadQuality? {
        guard let video = source?.streams.first(where: { $0.type == "Video" }),
              let codec = video.Codec?.lowercased(), !["h264", "hevc"].contains(codec),
              let width = video.Width, let height = video.Height, width > 0, height > 0 else { return nil }
        let rungs = all.filter { !$0.original }.sorted { ($0.maxHeight ?? 0) < ($1.maxHeight ?? 0) }
        let rung = rungs.first { ($0.maxHeight ?? 0) >= height && ($0.maxWidth ?? 0) >= width } ?? rungs.last
        return DownloadQuality(label: "Original quality", videoBitrate: rung?.videoBitrate, maxWidth: width, maxHeight: height)
    }

    /// The rung a stored label names.
    ///
    /// Three passes, and the order matters. An exact match first. Then the
    /// resolution the label leads with, which is what carries a queued or
    /// resumable download across a version where the bitrates moved — the
    /// labels are written into meta.json, and "1080p · 10 Mbps (transcoded)"
    /// from an older build has to keep meaning 1080p rather than becoming
    /// whatever the fallback is. Only then the smallest transcode, chosen over
    /// the first entry because the first entry is *Original quality*: a label
    /// nothing recognises used to turn a 480p request into a full-size download
    /// of the source file.
    static func named(_ label: String) -> DownloadQuality {
        if let exact = all.first(where: { $0.label == label }) { return exact }
        let leading = label.prefix { $0 != " " }.lowercased()
        if !leading.isEmpty,
           let byResolution = all.first(where: { $0.label.prefix { $0 != " " }.lowercased() == leading }) {
            return byResolution
        }
        return all[all.count - 1]
    }
}

/// Where the Live TV tab gets its channels — Jellyfin's own tuner, or a
/// custom M3U playlist and XMLTV guide that never touch the server at all.
/// See LiveTVView.
enum LiveTVSource: String, CaseIterable, Sendable {
    case jellyfin, custom

    var label: String {
        switch self {
        case .jellyfin: "Jellyfin"
        case .custom: "Custom playlist (M3U + XMLTV)"
        }
    }
}

/// Where a mix from one song, album or artist comes from: Instant Mix in the
/// player, Start Station, and autoplay at the end of a queue.
enum MixSource: String, CaseIterable, Sendable {
    /// Aquarium's own stations: a pool from several places, ranked here and
    /// re-dealt as songs are skipped (see `StationBuilder`).
    case aquarium
    /// The server's Instant Mix, played as the server ordered it. A server
    /// with the AudioMuse-AI plugin answers it with AudioMuse's similarity.
    case jellyfin

    var label: String {
        switch self {
        case .aquarium: "Aquarium"
        case .jellyfin: "Jellyfin Instant Mix"
        }
    }
}

enum ThemePref: String, CaseIterable, Sendable {
    case auto, light, dark

    var label: String {
        switch self {
        case .auto: "Match system"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// How subtitles are drawn over the picture. Mapped onto `AVTextStyleRule`s,
/// which is the one subtitle-styling hook AVPlayer actually honours (it applies
/// to the WebVTT tracks HLS carries — which is every transcoded stream).
enum SubtitleBackground: String, CaseIterable, Sendable {
    case outline, shadow, box

    var label: String {
        switch self {
        case .outline: "Outline"
        case .shadow: "Drop shadow"
        case .box: "Solid strip"
        }
    }
}

/// Languages offered for the audio and subtitle defaults. Several languages
/// have two ISO codes in circulation (French is both `fre` and `fra`) and files
/// in the wild use either, so both are listed and either matches.
enum Languages {
    static let all: [(code: String, name: String)] = [
        ("eng", "English"), ("spa", "Spanish"), ("fre,fra", "French"),
        ("ger,deu", "German"), ("ita", "Italian"), ("por", "Portuguese"),
        ("dut,nld", "Dutch"), ("swe", "Swedish"), ("nor", "Norwegian"),
        ("dan", "Danish"), ("fin", "Finnish"), ("pol", "Polish"),
        ("cze,ces", "Czech"), ("hun", "Hungarian"), ("gre,ell", "Greek"),
        ("rus", "Russian"), ("ukr", "Ukrainian"), ("tur", "Turkish"),
        ("ara", "Arabic"), ("heb", "Hebrew"), ("hin", "Hindi"),
        ("jpn", "Japanese"), ("kor", "Korean"), ("chi,zho", "Chinese"),
        ("tha", "Thai"), ("vie", "Vietnamese"),
    ]

    /// What `Preferences.audioLanguage` can be, each with its name: the
    /// file's own order first, then the languages.
    static let audioChoices: [(code: String, name: String)] =
        [("", "Whatever the file lists first")] + all
    /// What `Preferences.subtitleLanguage` can be: the file's own choice,
    /// never, forced only, then the languages.
    static let subtitleChoices: [(code: String, name: String)] =
        [("", "Only when the file turns them on"), ("off", "Never — no subtitles"),
         (TrackPreference.forcedOnly, "Forced only — signs and foreign lines")] + all

    /// A readable name for a track's language tag, for the times a file names
    /// its tracks by code and nothing else. Anything not on the list above
    /// keeps the code it came with — a wrong name is worse than a bare `nor`.
    static func name(for tag: String) -> String {
        let code = tag.lowercased()
        let match = all.first { entry in
            entry.code.split(separator: ",").contains { code == $0 || code.hasPrefix($0) }
        }
        return match?.name ?? tag.uppercased()
    }

    /// `Preferences.downloadAudioLanguage` for "whatever Audio language says":
    /// a download in the language things are played in.
    static let sameAsPlayback = "same"
    /// What `Preferences.downloadAudioLanguage` can be.
    static let downloadAudioChoices: [(code: String, name: String)] =
        [(sameAsPlayback, "Same as playback")] + audioChoices

    /// The other ways a file spells each language, keyed by the first code of
    /// its entry in `all`. Files are tagged by whoever made them: the
    /// two-letter code where the three-letter one is expected ("ja" has no
    /// letters in common with "jpn" past the first), the language's name in
    /// English, or its name in itself.
    private static let spellings: [String: [String]] = [
        "eng": ["en", "english"],
        "spa": ["es", "esp", "spanish", "español", "espanol", "castellano", "castilian", "latino"],
        "fre": ["fr", "french", "français", "francais"],
        "ger": ["de", "german", "deutsch"],
        "ita": ["it", "italian", "italiano"],
        "por": ["pt", "portuguese", "português", "portugues"],
        "dut": ["nl", "dutch", "nederlands", "flemish"],
        "swe": ["sv", "swedish", "svenska"],
        "nor": ["no", "nb", "nn", "nob", "nno", "norwegian", "norsk"],
        "dan": ["da", "danish", "dansk"],
        "fin": ["fi", "finnish", "suomi"],
        "pol": ["pl", "polish", "polski"],
        "cze": ["cs", "czech", "čeština", "cestina", "česky", "cesky"],
        "hun": ["hu", "hungarian", "magyar"],
        "gre": ["el", "greek", "ελληνικά"],
        "rus": ["ru", "russian", "русский"],
        "ukr": ["uk", "ukrainian", "українська"],
        "tur": ["tr", "turkish", "türkçe", "turkce"],
        "ara": ["ar", "arabic", "العربية"],
        "heb": ["he", "iw", "hebrew", "עברית"],
        "hin": ["hi", "hindi", "हिन्दी"],
        "jpn": ["ja", "jp", "japanese", "日本語"],
        "kor": ["ko", "korean", "한국어"],
        "chi": ["zh", "cmn", "yue", "chinese", "mandarin", "cantonese", "中文", "普通话", "國語", "国语", "粵語", "粤语"],
        "tha": ["th", "thai", "ไทย"],
        "vie": ["vi", "vietnamese", "tiếng việt"],
    ]

    /// Every spelling a preference like "fre,fra" answers to: its own codes
    /// and the ones in `spellings`.
    private static func spellings(of preference: String) -> Set<String> {
        let codes = preference.lowercased().split(separator: ",").map(String.init)
        var out = Set(codes)
        for code in codes {
            if let entry = all.first(where: { $0.code.split(separator: ",").contains(Substring(code)) }),
               let first = entry.code.split(separator: ",").first {
                out.formUnion(spellings[String(first)] ?? [])
            }
        }
        return out
    }

    /// Tags that say nothing: no tag, or one of the codes for "not known".
    static func isUnspecified(_ tag: String?) -> Bool {
        let tag = (tag ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return ["", "und", "unk", "mis", "mul", "zxx", "undefined", "unknown"].contains(tag)
    }

    /// Does a track's language tag satisfy a preference like "fre,fra"?
    ///
    /// The tag is read as files really write it: "fra", "fre", "fr", "fr-CA",
    /// "fr_FR", "French" and "Français" are all French.
    static func matches(preference: String, tag: String?) -> Bool {
        guard !preference.isEmpty, let tag = tag?.trimmingCharacters(in: .whitespaces).lowercased(), !tag.isEmpty
        else { return false }
        // "en-US", "pt_BR": the language is the part before the region.
        let primary = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? tag
        if spellings(of: preference).contains(where: { $0 == tag || $0 == primary }) { return true }
        return preference.lowercased()
            .split(separator: ",")
            // `primary.hasPrefix($0)` covers a preference code that is the tag
            // or a prefix of it; the last clause is only for a genuinely
            // two-letter ISO 639-1 tag ("en", "fr") against a three-letter
            // preference code. Matching on just the preference's own first
            // two letters, regardless of the tag's length, is what let "pol"
            // satisfy a "por" track — both start "po".
            .contains { primary.hasPrefix($0) || (primary.count <= 2 && $0.hasPrefix(primary)) }
    }

    /// Does a track satisfy a preference, going by its name where its tag
    /// says nothing? Plenty of files leave the language off a soundtrack and
    /// call it "English 5.1" or "Deutsch" instead.
    ///
    /// The name is only read for a track with no language of its own: one
    /// tagged Japanese and titled "English dub credits" is Japanese. And only
    /// whole words count, never the two-letter codes — "de", "it", "no" and
    /// "he" are words in too many titles.
    static func matches(preference: String, tag: String?, title: String?) -> Bool {
        if matches(preference: preference, tag: tag) { return true }
        guard !preference.isEmpty, isUnspecified(tag), let title = title?.lowercased(), !title.isEmpty else { return false }
        let words = Set(title.split(whereSeparator: { !$0.isLetter }).map(String.init))
        return spellings(of: preference).contains { spelling in
            guard spelling.count > 2 || !spelling.allSatisfy(\.isASCII) else { return false }
            // Chinese and Japanese put no spaces round a word.
            return spelling.allSatisfy(\.isASCII) ? words.contains(spelling) : title.contains(spelling)
        }
    }
}

// MARK: - Saved session

/// The signed-in server and user. Mirrors `Session` in api.ts; the token is not
/// part of it — that lives in the keychain and only `JellyfinClient` reads it.
struct SavedSession: Codable, Hashable, Sendable {
    var server: String
    var userId: String
    var userName: String
    var deviceId: String
    /// The server's own id, recorded at sign-in. Re-checked before the client
    /// authenticates, so a changed address can't quietly redirect the token.
    var serverId: String?

    var secure: Bool { server.hasPrefix("https://") }

    /// What makes two saved sessions the same account: the server and the
    /// user on it. The rest — a display name, the server's id — can change
    /// under an account without it becoming a different one.
    var accountKey: String { "\(server)|\(userId)" }

    /// The server's address without the scheme, for a line under a name.
    var serverLabel: String {
        server.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }

    /// The sign-out confirmation's question. It names the account: with
    /// several saved, the server's address alone doesn't say which goes.
    var signOutQuestion: String {
        userName.isEmpty ? "Sign out of \(serverLabel)?" : "Sign out \(userName) on \(serverLabel)?"
    }
}

// MARK: - Preferences

@Observable
final class Preferences {
    static let shared = Preferences()

    private let defaults = UserDefaults.standard

    // ---- Session ----

    var session: SavedSession? {
        didSet {
            if let session, let data = try? JSONEncoder().encode(session) {
                defaults.set(data, forKey: "session")
            } else if session == nil {
                defaults.removeObject(forKey: "session")
            }
            if let session { remember(session) }
            publishSessionToCloud()
            #if os(iOS)
            // The watch signs in with whatever this phone is signed in to.
            Task { @MainActor in WatchLink.shared.sendContext() }
            #endif
        }
    }

    /// Every account this device is signed in to: the one in `session`, and
    /// the others it can switch to without a password, because their tokens
    /// are still in the keychain (which has always kept one per server and
    /// user — see `Keychain`). Signing out of an account, or the server
    /// refusing its token, takes it off the list.
    ///
    /// Kept on this device and not sent to iCloud. What travels is the one
    /// account in use (`session.shared`), and a household's other boxes each
    /// decide for themselves who else is signed in on them.
    private(set) var accounts: [SavedSession] = []

    private func remember(_ account: SavedSession) {
        #if os(tvOS)
        // Signed in to or chosen by this Apple TV user: theirs from now on,
        // and the question, if it was being asked, is answered.
        TVProfiles.claim(account.accountKey)
        unclaimedAccounts = []
        #endif
        var list = accounts
        if let i = list.firstIndex(where: { $0.accountKey == account.accountKey }) {
            guard list[i] != account else { return }
            list[i] = account
        } else {
            list.append(account)
        }
        accounts = list
        persistAccounts()
    }

    /// Take an account off the list, and off the household's unless another of
    /// the Apple TV's users is signed in to it.
    ///
    /// `isDead`: the server refused its token. That is one token for the
    /// whole Apple TV, so it goes for its other users as well.
    func forgetAccount(_ account: SavedSession, isDead: Bool = false) {
        accounts.removeAll { $0.accountKey == account.accountKey }
        #if os(tvOS)
        unclaimedAccounts.removeAll { $0.accountKey == account.accountKey }
        let othersHaveIt = TVProfiles.othersHave(account.accountKey)
        TVProfiles.release(account.accountKey)
        if isDead || !othersHaveIt {
            Keychain.Household.accounts.removeAll { $0.accountKey == account.accountKey }
        }
        #endif
        persistAccounts()
    }

    private func persistAccounts() {
        if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: "accounts") }
        #if os(tvOS)
        shareWithHousehold()
        #endif
    }

    /// An older build's accounts are here, on an Apple TV with several users,
    /// and which of them is this one is still to be answered.
    var isAskingWhoThisIs: Bool {
        #if os(tvOS)
        !unclaimedAccounts.isEmpty
        #else
        false
        #endif
    }

    #if os(tvOS)
    /// Accounts signed in under this Apple TV's *other* users, which this one
    /// can take up without a password — see `Keychain.Household`. This list is
    /// one Apple TV user's; that one is the box's.
    /// While `unclaimedAccounts` is being asked about, those come first.
    var householdAccounts: [SavedSession] {
        let unclaimed = Set(unclaimedAccounts.map(\.accountKey))
        return unclaimedAccounts + Keychain.Household.accounts.filter { other in
            !unclaimed.contains(other.accountKey) && !accounts.contains { $0.accountKey == other.accountKey }
        }
    }

    /// Accounts an older build left in this Apple TV user's storage, on a box
    /// with several users, that may be another's: nobody is signed in until
    /// this user picks one or signs in. Left in the defaults meanwhile, so a
    /// launch that is quit without an answer asks again. See `TVProfiles`.
    private(set) var unclaimedAccounts: [SavedSession] = []

    /// Tell the rest of the household who is signed in here. Also run at
    /// launch, which is what carries over the accounts of a build from before
    /// the Apple TV's users were told apart: their tokens are in this user's
    /// keychain only until they are copied across.
    private func shareWithHousehold() {
        var shared = Keychain.Household.accounts
        var changed = false
        for account in accounts + unclaimedAccounts {
            if let i = shared.firstIndex(where: { $0.accountKey == account.accountKey }) {
                if shared[i] != account { shared[i] = account; changed = true }
            } else {
                shared.append(account)
                changed = true
            }
            Keychain.shareToken(server: account.server, userId: account.userId)
        }
        if changed { Keychain.Household.accounts = shared }
    }
    #endif

    /// The id Jellyfin recognises this device by. Made once and kept in this
    /// device's keychain — see `DeviceIdentity` — so it is never copied to
    /// other hardware and survives updates; a new one would fill the
    /// server's device list with ghosts.
    private(set) var deviceId: String

    // ---- Appearance ----

    var theme: ThemePref {
        didSet { write(theme.rawValue, forKey: "theme") }
    }

    // ---- Playback ----

    /// The player's quality is Auto: it may drop to a smaller stream by
    /// itself when one keeps stalling, and climb back. On unless a rung is
    /// picked in the player, as on Linux. See `PlayerModel.QualitySelection`.
    /// This device's own, not synced, like the rung beside it.
    var adaptiveQuality: Bool {
        didSet { defaults.set(adaptiveQuality, forKey: "adaptive") }
    }

    /// Ease the stream off when the device itself is the limit: a phone that
    /// has run hot, or one in Low Power Mode. See `AdaptiveQuality.notePower`.
    /// This device's own: how hot a device runs is not the household's.
    var powerAwareQuality: Bool {
        didSet { defaults.set(powerAwareQuality, forKey: "power_aware_quality") }
    }

    /// Time a short download from the server before a stream opens away
    /// from home, and open at the quality that fits. Off unless turned on,
    /// and kept to this device: a phone on cellular and a Mac on the home
    /// network want different answers. See `SpeedCheck`.
    var speedCheck: Bool {
        didSet { write(speedCheck, forKey: "speed_check") }
    }

    /// Start the next episode when one finishes.
    var autoplayNext: Bool {
        didSet { write(autoplayNext, forKey: "autoplay_next") }
    }

    /// Leave movies (and anything else that isn't an episode) out of Home's
    /// Continue Watching row. They still resume where you stopped.
    var hidesContinueWatchingMovies: Bool {
        didSet { write(hidesContinueWatchingMovies, forKey: "home_hide_continue_movies") }
    }

    /// Leave TV episodes out of Home's Continue Watching row, keeping Next
    /// Up: the next episode of each show, without a row of stills from the
    /// ones you are partway through.
    var hidesContinueWatchingShows: Bool {
        didSet { write(hidesContinueWatchingShows, forKey: "home_hide_continue_shows") }
    }

    /// Both kinds hidden: the row has nothing left to show and is left out.
    var hidesContinueWatching: Bool { hidesContinueWatchingMovies && hidesContinueWatchingShows }

    /// The one switch these two replaced (until 2026-12-06). Read only, so a
    /// row someone had turned off stays off for both kinds.
    static let legacyHideContinueWatchingKey = "home_hide_continue_watching"

    /// One of the two switches as saved, or — never set — what the old
    /// single switch said, so the upgrade keeps Home as it was.
    static func hidesContinueKind(_ key: String, in d: UserDefaults) -> Bool {
        d.object(forKey: key) == nil ? d.bool(forKey: legacyHideContinueWatchingKey) : d.bool(forKey: key)
    }

    /// Have the server forget the position of episodes left partway through
    /// that Next Up has since moved well past — see `HomeRows.abandoned` —
    /// each time Home loads. Off by default: it writes to the account's watch
    /// state, so it is asked for.
    var clearsAbandonedEpisodes: Bool {
        didSet { write(clearsAbandonedEpisodes, forKey: "home_clear_abandoned") }
    }

    /// Shows taken out of Next Up by hand on a server too old for "Remove
    /// from Next Up" to reach (before 10.9, which can't write a last-played
    /// date on its own — see `JellyfinClient.removeFromNextUp`). The list
    /// is this app's, and it travels with the account's other preferences.
    ///
    /// Keyed by account and series (see `nextUpHiddenKey`), the value being
    /// the episode the row was showing when the show was removed. A show
    /// stays hidden while that is still the episode Next Up has for it, and
    /// comes back by itself once something later has been watched — the
    /// same moment the row would have changed anyway. Nothing to forget, no
    /// list to manage.
    var nextUpHidden: [String: String] {
        didSet { write(nextUpHidden, forKey: "next_up_hidden") }
    }

    private func nextUpHiddenKey(seriesId: String) -> String? {
        guard let session else { return nil }
        return session.accountKey + "|" + seriesId
    }

    /// Hide a show from Next Up while `episodeId` is the episode its card
    /// stands for.
    func hideFromNextUp(seriesId: String, episodeId: String) {
        guard let key = nextUpHiddenKey(seriesId: seriesId) else { return }
        nextUpHidden[key] = episodeId
    }

    /// The episode this account removed the show at, if it ever did. The
    /// caller compares it with what the row would show now — see
    /// `HomeRows.visible`.
    func nextUpHiddenEpisode(seriesId: String) -> String? {
        guard let key = nextUpHiddenKey(seriesId: seriesId) else { return nil }
        return nextUpHidden[key]
    }

    /// Put a show taken off Next Up by hand back on it — what "Add to Next
    /// Up" does first, so a show removed here doesn't stay hidden from the
    /// row it was just added to.
    func unhideFromNextUp(seriesId: String) {
        guard let key = nextUpHiddenKey(seriesId: seriesId), nextUpHidden[key] != nil else { return }
        nextUpHidden[key] = nil
    }

    /// How many days a show stays on Next Up after anything in it was last
    /// played, or 0 for as long as it has an episode to offer. Enforced by
    /// the app, and a show past it taken off Next Up on the server — see
    /// `JellyfinClient.nextUp` — so every surface that asks (Home, the top
    /// shelf, CarPlay, Siri) and every other app on the account agree.
    var nextUpDays: Int {
        didSet { write(nextUpDays, forKey: "next_up_days") }
    }

    static let nextUpDayChoices = [0, 7, 14, 30, 90, 180, 365]

    static func nextUpDaysLabel(_ days: Int) -> String {
        switch days {
        case 0: "Forever"
        case 7: "1 week"
        case 14: "2 weeks"
        case 30: "1 month"
        case 365: "1 year"
        default: "\(days / 30) months"
        }
    }

    /// Whether Next Up offers the episode you are partway through, as well
    /// as Continue Watching does. On by default, which is what the server
    /// does when it isn't told.
    var nextUpIncludesInProgress: Bool {
        didSet { write(nextUpIncludesInProgress, forKey: "next_up_in_progress") }
    }

    /// Whether a show watched to the end comes back on Next Up at its first
    /// episode, for anyone working through it again. Off by default, as on
    /// the server.
    var nextUpRewatching: Bool {
        didSet { write(nextUpRewatching, forKey: "next_up_rewatching") }
    }

    /// The rung picked in the player, for the next stream to open at while
    /// the quality isn't Auto (`openingBitrate`). `nil` is direct play. This device's
    /// own, not synced: what a stream can carry depends on the network and
    /// the screen it is on, and an Apple TV on Ethernet and a phone on
    /// cellular want different answers.
    var defaultBitrate: Int? {
        didSet {
            if let defaultBitrate {
                defaults.set(defaultBitrate, forKey: "default_bitrate")
            } else {
                defaults.removeObject(forKey: "default_bitrate")
            }
        }
    }

    /// What a new stream opens at. Auto opens at the best there is and
    /// leaves the rest to `AdaptiveQuality`; a rung picked in the player,
    /// or in the Apple TV's Settings, opens there.
    var openingBitrate: Int? {
        adaptiveQuality ? nil : defaultBitrate
    }

    #if os(tvOS)
    /// Set once the Apple TV has settled whether it starts on Auto.
    static let tvAutoDecidedKey = "adaptive_tv_decided"

    /// The Apple TV had no Auto before this build, and whatever sat under
    /// `adaptive` there was the default or a phone's choice arriving through
    /// iCloud. Decided once, before the setting is first read: a box already
    /// set up keeps the rung it was playing at, a new one starts on Auto.
    static func settleTVAuto(in d: UserDefaults, signedIn: Bool) {
        guard !d.bool(forKey: tvAutoDecidedKey) else { return }
        let alreadySetUp = signedIn || d.object(forKey: "default_bitrate") != nil
        d.set(!alreadySetUp, forKey: "adaptive")
        d.set(true, forKey: tvAutoDecidedKey)
    }
    #endif

    /// Fold surround down to stereo. Unlike on Linux this is asked of the
    /// server (MaxAudioChannels in the device profile), because AVPlayer has no
    /// downmix of its own.
    var stereoDownmix: Bool {
        didSet { write(stereoDownmix, forKey: "stereo_downmix") }
    }

    /// Have this device decode the sound rather than pass a Dolby bitstream
    /// through to whatever is on the other end of the HDMI cable.
    ///
    /// Keep the whole library — its details, posters, logos and stills — on
    /// this device, and sync only what changed. A fact about this device's
    /// storage rather than about the account, so it does not travel. See
    /// `LibraryIndex`.
    var keepsLibraryCopy: Bool {
        didSet { defaults.set(keepsLibraryCopy, forKey: "library_copy") }
    }

    /// Resume where you left off instead of starting from the top.
    var resumePlayback: Bool {
        didSet { write(resumePlayback, forKey: "resume_playback") }
    }

    var volume: Double {
        didSet { defaults.set(volume, forKey: "volume") }
    }

    /// How far the sound is shifted against the picture, in seconds; positive
    /// means it plays later.
    ///
    /// Kept here rather than on the player because of what it usually is: the
    /// lag a soundbar or a receiver adds, which is a property of the room and
    /// the same for everything watched in it. A file that is simply muxed wrong
    /// wants the opposite — an offset that dies with the stream — but that is
    /// the rarer case, and the cost of getting it wrong is one menu entry
    /// rather than an offset silently reappearing next time. Only ever applied
    /// where it can be: see `PlayerModel.streamCarriesDelay`.
    ///
    /// On an Apple TV this is the 60 fps delay — shows, sport and Live TV —
    /// and the one for a video whose rate isn't known; every other rate has
    /// its own, in `audioDelaysByRate`.
    var audioDelay: Double {
        // Not shared between devices, for the reason above: it is the lag of
        // the room's own soundbar, and two Apple TVs are two rooms.
        didSet { defaults.set(audioDelay, forKey: "audio_delay") }
    }

    /// The Apple TV's offsets for every other frame rate, in seconds and
    /// positive for later, keyed by the rate rounded to a whole number:
    /// "24" for a 23.976 or 24 fps film, "30" for 29.97, "48", "120". Read
    /// and written through `audioDelay(forRate:)`, which folds the 60 fps
    /// one into `audioDelay`.
    ///
    /// A delay a rate because a television does different work on each:
    /// with Match Frame Rate on it switches modes for a film and runs a
    /// different motion mode there, and either way its frame-rate
    /// conversion is a different job at 24 than at 60. The picture comes
    /// out later by an amount that is nothing to do with the soundbar, so
    /// each is measured on its own — the preset rates over the sync clips
    /// in Settings → Audio, any other rate over a video at it, from the
    /// Sync tab — and kept. Not shared between devices: another room is
    /// another television.
    var audioDelaysByRate: [String: Double] {
        didSet { defaults.set(audioDelaysByRate, forKey: "audio_delays_by_rate") }
    }

    /// The offset for a video at `fps` frames a second, rounded. Nothing
    /// measured yet is in step.
    func audioDelay(forRate fps: Int) -> Double {
        fps == 60 ? audioDelay : audioDelaysByRate[String(fps)] ?? 0
    }

    /// Set the offset for a rate. In step is forgotten rather than kept as
    /// zero, so a rate only stays in the list while it has a delay.
    func setAudioDelay(_ seconds: Double, forRate fps: Int) {
        if fps == 60 {
            audioDelay = seconds
        } else if abs(seconds) < 0.0005 {
            audioDelaysByRate.removeValue(forKey: String(fps))
        } else {
            audioDelaysByRate[String(fps)] = seconds
        }
    }

    // ---- Languages ----

    var audioLanguage: String {
        didSet { write(audioLanguage, forKey: "audio_lang") }
    }
    /// The language a download's soundtrack is asked for in:
    /// `Languages.sameAsPlayback` to follow `audioLanguage`, "" for the
    /// file's own choice, else a language tag.
    var downloadAudioLanguage: String {
        didSet { write(downloadAudioLanguage, forKey: "download_audio_lang") }
    }
    /// `downloadAudioLanguage` with "same as playback" worked out.
    var resolvedDownloadAudioLanguage: String {
        downloadAudioLanguage == Languages.sameAsPlayback ? audioLanguage : downloadAudioLanguage
    }
    /// "" = only when the file turns them on, "off" = never, else a language tag.
    var subtitleLanguage: String {
        didSet { write(subtitleLanguage, forKey: "sub_lang") }
    }
    var forcedSubtitlesOnly: Bool {
        didSet { write(forcedSubtitlesOnly, forKey: "subs_forced_only") }
    }

    // ---- Subtitle appearance ----

    /// Relative to the default size, as a percentage (100 = as delivered).
    var subtitleSize: Double {
        didSet { write(subtitleSize, forKey: "sub_font_size") }
    }
    var subtitleBackground: SubtitleBackground {
        didSet { write(subtitleBackground.rawValue, forKey: "sub_bg") }
    }

    // ---- Picture ----

    /// Crop the picture to fill the screen instead of letterboxing it — the
    /// answer to a 2.35:1 film in a 16:9 frame.
    var fillScreen: Bool {
        didSet { write(fillScreen, forKey: "fill_screen") }
    }

    // ---- The engine ----

    /// Which engine plays video on an iPhone, iPad or Mac: Apple's, mpv, or
    /// whichever the file and the controls in use call for. The Apple TV
    /// always plays through mpv.
    var playbackEngine: EnginePolicy.Preference {
        didSet { write(playbackEngine.rawValue, forKey: "player_engine") }
    }

    /// Whether the mpv engine draws cheaply: always, never, or when the
    /// device is on a battery, in Low Power Mode or running hot.
    var batterySaver: EnginePolicy.BatterySaver {
        didSet { write(batterySaver.rawValue, forKey: "player_battery_saver") }
    }

    // ---- The player's controls ----

    /// How far the skip buttons and a double-tap on the picture jump, in
    /// seconds: 10, 15 or 30.
    var skipInterval: Int {
        didSet { write(skipInterval, forKey: "player_skip_interval") }
    }

    /// Seconds the controls stay up after the last touch while playing. They
    /// never hide while paused or with a panel open.
    var hideControlsAfter: Double {
        didSet { write(hideControlsAfter, forKey: "player_hide_after") }
    }

    /// What the right-hand time under the timeline shows: the time left, or
    /// the whole length. Tapping it in the player flips this.
    var showsRemainingTime: Bool {
        didSet { write(showsRemainingTime, forKey: "player_show_remaining") }
    }

    static let skipIntervals = [10, 15, 30]
    static let hideControlsChoices: [Double] = [2, 4, 6, 10]

    /// Until it is set: 2 s on a Mac, where a pointer brings the controls
    /// back with a nudge and QuickTime and the TV app hide theirs about as
    /// fast; 4 s where a finger or a remote has to find them again.
    static let defaultHideControlsAfter: Double = {
        #if os(macOS)
        2
        #else
        4
        #endif
    }()

    // ---- Live TV source ----

    var liveTVSource: LiveTVSource {
        didSet { write(liveTVSource.rawValue, forKey: "livetv_source") }
    }
    var iptvPlaylistURL: String {
        didSet { write(iptvPlaylistURL, forKey: "iptv_playlist_url") }
    }
    var iptvGuideURL: String {
        didSet { write(iptvGuideURL, forKey: "iptv_guide_url") }
    }
    /// The User-Agent sent when fetching a channel from a custom playlist.
    ///
    /// Some stream servers vary what they serve — bitrate, container, or a
    /// redirect target — by the client string they see, and AVFoundation's own
    /// `AppleCoreMedia/1.0.0…` is not always one they have a rule for. A
    /// stream that plays in one player and stalls in another, byte-identical
    /// either way, is usually this.
    ///
    /// Empty means the default below rather than no header at all: sending
    /// nothing is what leaves AVFoundation to send its own.
    var iptvUserAgent: String {
        didSet { write(iptvUserAgent, forKey: "iptv_user_agent") }
    }

    /// What an empty setting sends: the client string of a widely deployed
    /// open-source player, which most stream servers have a working rule for.
    static let defaultIPTVUserAgent = "VLC/3.0.20 LibVLC/3.0.20"

    /// The header that is actually sent — whatever is set, or the default.
    var iptvUserAgentHeader: String {
        let trimmed = iptvUserAgent.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? Self.defaultIPTVUserAgent : trimmed
    }
    /// How often the custom playlist and guide are re-downloaded while Live TV
    /// is open. 0 means never — only a manual refresh or a changed URL loads
    /// them again. Meaningless for the Jellyfin source, which always asks the
    /// server fresh.
    var iptvRefreshMinutes: Int {
        didSet { write(iptvRefreshMinutes, forKey: "iptv_refresh_minutes") }
    }
    /// Bumped by Settings' "Refresh now" to force the guide to reload without
    /// waiting on `iptvRefreshMinutes` — a signal for `LiveTVView` to catch,
    /// not a setting, so it isn't persisted to `UserDefaults` like the rest of
    /// this file.
    var liveTVRefreshToken = 0

    // ---- Downloads ----

    var downloadQuality: String {
        didSet { write(downloadQuality, forKey: "download_quality") }
    }
    var downloadConcurrency: Int {
        didSet { write(downloadConcurrency, forKey: "download_concurrency") }
    }
    /// The most transcoded downloads running at a time, as stored. A server
    /// encoding several at once shares its encoder between them, and each
    /// finishes later than it would have in turn. This device's, like the
    /// parallel count: not in `CloudSync`. `transcodesAtOnce` is what holds.
    var transcodeConcurrency: Int {
        didSet { write(transcodeConcurrency, forKey: Self.transcodeConcurrencyKey) }
    }
    static let transcodeConcurrencyKey = "downloads_transcodes"
    /// The same, never more than Downloads at once lets run.
    var transcodesAtOnce: Int {
        get { min(max(1, transcodeConcurrency), max(1, downloadConcurrency)) }
        set { transcodeConcurrency = newValue }
    }
    /// What is stored, or what the switch this replaced (2026-12-12, "one at
    /// a time") said: on was one, off was as many as Downloads at once.
    static func storedTranscodeConcurrency(_ d: UserDefaults) -> Int {
        let n = d.integer(forKey: transcodeConcurrencyKey)
        if (1...maxDownloadConcurrency).contains(n) { return n }
        return d.bool(forKey: "downloads_one_transcode") ? 1 : maxDownloadConcurrency
    }
    /// Only queue transfers while on Wi-Fi.
    var downloadsWiFiOnly: Bool {
        didSet { write(downloadsWiFiOnly, forKey: "downloads_wifi_only") }
    }
    /// Downloads › Keep screen awake: the screen stays on while the Downloads
    /// page is showing and something is transferring, so a long batch can be
    /// watched through. This device's: a Mac doesn't sleep its screen for this.
    var downloadsKeepAwake: Bool {
        didSet { defaults.set(downloadsKeepAwake, forKey: "downloads_keep_awake") }
    }

    static let maxDownloadConcurrency = 6

    // ---- Music ----

    /// Send lossless files as they are over cellular. Off, a FLAC over a
    /// phone plan is asked for as 256 kbps AAC instead.
    var losslessOnCellular: Bool {
        didSet { write(losslessOnCellular, forKey: "music_lossless_cellular") }
    }
    /// When the queue runs out, keep going with songs like the last one.
    var musicAutoplay: Bool {
        didSet { write(musicAutoplay, forKey: "music_autoplay") }
    }
    /// Whose mix Instant Mix, Start Station and autoplay play. Without a
    /// server it is always Aquarium's, from downloads.
    var mixSource: MixSource {
        didSet { write(mixSource.rawValue, forKey: "music_mix_source") }
    }
    /// Show artist names in Latin letters where a fair transliteration exists.
    var musicRomanizeNames: Bool {
        didSet { write(musicRomanizeNames, forKey: "music_romanize") }
    }
    /// What stations favour, as points spent across the dials of `MixPoints`.
    var mixPoints: MixPoints {
        didSet { write(mixPoints.stored, forKey: "music_mix_points") }
    }
    /// Level tracks against each other using the gain the server measured.
    var normalizeVolume: Bool {
        didSet { write(normalizeVolume, forKey: "music_normalize") }
    }
    /// The repeat mode the music player was last left in.
    var musicRepeat: String {
        didSet { defaults.set(musicRepeat, forKey: "music_repeat") }
    }
    /// The speed audiobooks open at.
    var audiobookSpeed: Double {
        // Unchanged is not written: this one travels, so each write is an
        // iCloud one too.
        didSet { if audiobookSpeed != oldValue { write(audiobookSpeed, forKey: "audiobook_speed") } }
    }
    /// The rule-based playlists, as one JSON document — see `SmartPlaylist`.
    /// Stored as data because the key-value store takes data and the rules
    /// are a nested structure.
    var smartPlaylists: [SmartPlaylist] {
        get { Self.decodeSmartPlaylists(defaults.data(forKey: "smart_playlists")) }
        set {
            let data = try? JSONEncoder().encode(newValue)
            write(data, forKey: "smart_playlists")
        }
    }

    private static func decodeSmartPlaylists(_ data: Data?) -> [SmartPlaylist] {
        guard let data else { return [] }
        if let all = try? JSONDecoder().decode([SmartPlaylist].self, from: data) { return all }
        // Rule by rule, so one a newer build wrote can't take the rest with it.
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        return array.compactMap { rule in
            guard let one = try? JSONSerialization.data(withJSONObject: rule) else { return nil }
            return try? JSONDecoder().decode(SmartPlaylist.self, from: one)
        }
    }

    // ---- Misc ----

    var recentSearches: [String] {
        didSet { defaults.set(recentSearches, forKey: "recent_searches") }
    }

    /// The order the user chose for the phone's tab bar (and the iPad's
    /// sidebar) — `AppSection.id` strings, `.home` omitted since it is always
    /// pinned first. Empty means nobody has customized it yet, and the shell
    /// keeps computing the order itself — see `AppModel.primaryTabs`.
    var tabBarOrder: [String] {
        didSet { write(tabBarOrder, forKey: "tab_bar_order") }
    }

    /// The playlists the Apple Watch keeps a copy of — see `WatchLink`. This
    /// phone's, not the account's: the watch is paired with one phone.
    var watchPlaylistIds: [String] {
        didSet { defaults.set(watchPlaylistIds, forKey: "watch_playlists") }
    }

    /// Send the audiobooks this account is part-way through to the watch
    /// without being asked. Off unless chosen: a download the wearer did not
    /// ask for is a mystery on a small screen.
    var watchKeepsBooks: Bool {
        didSet { defaults.set(watchKeepsBooks, forKey: "watch_keeps_books") }
    }

    /// A foldable held in one of its poses rather than following the hinge.
    /// Debug builds only, from a `-layout_override <pose>` launch argument:
    /// the one way to hold the laptop or tent layout on a simulator whose
    /// hinge nobody is moving. Its Settings row went in the 2026-10-25
    /// trim, so it is never stored and a release build always follows the
    /// hinge. See `DevicePose`.
    private(set) var layoutOverride: LayoutOverride = .automatic

    // ---- Basic and advanced ----

    /// Advanced mode: the advanced settings (`SettingsMode.advanced`) are the
    /// person's to set. Off is basic mode, where each is held at the value
    /// picked for it and its row, in its page's Advanced menu, shows that
    /// value, greyed. What the person had set is kept aside (`ownAdvanced`) and put
    /// back when the mode comes on again.
    ///
    /// On until the first-run intro asks; this device's own, since how much
    /// someone wants to tune is not the same on a phone and a living-room box.
    var advancedMode: Bool {
        didSet {
            defaults.set(advancedMode, forKey: SettingsMode.modeKey)
            guard advancedMode != oldValue else { return }
            if advancedMode { restoreOwnAdvanced() } else { holdBasic(keeping: true) }
        }
    }

    /// The person's own advanced settings while basic mode holds them at its
    /// values, by defaults key. Empty in advanced mode.
    private(set) var ownAdvanced: [String: Any] {
        get { defaults.dictionary(forKey: SettingsMode.ownKey) ?? [:] }
        set { defaults.set(newValue, forKey: SettingsMode.ownKey) }
    }

    /// Put every advanced setting at its basic-mode value. `keeping` first
    /// sets aside whatever differs, as the person's own: at the switch, and
    /// when another device's choice has just arrived through iCloud. Nothing
    /// here is sent to iCloud: the basic values are this device's mode, not a
    /// choice to hand to the others.
    private func holdBasic(keeping: Bool) {
        let wasAdopting = isAdoptingRemote
        isAdoptingRemote = true
        defer { isAdoptingRemote = wasAdopting }
        var own = ownAdvanced
        for setting in SettingsMode.advanced {
            let now = setting.read(self)
            guard !SettingsMode.same(now, setting.basic) else {
                if keeping, own[setting.key] == nil { own[setting.key] = now }
                continue
            }
            if keeping { own[setting.key] = now }
            setting.apply(self, setting.basic)
        }
        if keeping { ownAdvanced = own }
    }

    /// Advanced mode came on: every advanced setting goes back to what the
    /// person had, and whatever iCloud has that is newer is taken after.
    private func restoreOwnAdvanced() {
        let own = ownAdvanced
        let wasAdopting = isAdoptingRemote
        isAdoptingRemote = true
        for setting in SettingsMode.advanced {
            guard let value = own[setting.key], !SettingsMode.same(setting.read(self), value) else { continue }
            setting.apply(self, value)
        }
        isAdoptingRemote = wasAdopting
        ownAdvanced = [:]
        adoptCloudChanges()
    }

    /// What an advanced setting is for the person: the value kept aside in
    /// basic mode, else the one in force. For sending to iCloud.
    private func own(_ value: Any?, forKey key: String) -> Any? {
        advancedMode ? value : ownAdvanced[key] ?? value
    }

    // ---- iCloud ----

    /// Whether this device joins the shared settings.
    ///
    /// Deliberately *not* one of the shared settings itself: a switch that
    /// synced would be a switch one room could use to turn the feature off in
    /// every other room.
    var syncsAcrossDevices: Bool {
        didSet {
            defaults.set(syncsAcrossDevices, forKey: "cloud_sync")
            guard syncsAcrossDevices != oldValue else { return }
            // The token follows the switch — into iCloud Keychain, or into a
            // copy of this device's own — and is never dropped on the way.
            if let session { Keychain.relocate(server: session.server, userId: session.userId) }
            if syncsAcrossDevices {
                publishEverythingToCloud()
            }
        }
    }

    /// Whether iCloud is there to sync with at all — what Settings says when
    /// the switch would do nothing.
    var cloudIsAvailable: Bool { CloudSync.isAvailable }

    /// Set while a value that arrived from another device is being applied, so
    /// the `didSet` it triggers writes it to this device's defaults without
    /// sending it straight back where it came from.
    @ObservationIgnored
    private var isAdoptingRemote = false

    private init() {
        Launch.mark("preferences init")
        let d = UserDefaults.standard
        #if DEBUG
        let useKeychain = !TestRuntime.isUITest
        #else
        let useKeychain = true
        #endif
        let deviceId = DeviceIdentity.resolve(legacyKey: "device_id", defaults: d, useKeychain: useKeychain)
        self.deviceId = deviceId
        // The saved sessions carry a copy of the id; it is this device's,
        // whichever id they were saved with.
        var savedSession = d.data(forKey: "session").flatMap { try? JSONDecoder().decode(SavedSession.self, from: $0) }
        savedSession?.deviceId = deviceId
        var savedAccounts = (d.data(forKey: "accounts").flatMap { try? JSONDecoder().decode([SavedSession].self, from: $0) } ?? [])
            .map { var a = $0; a.deviceId = deviceId; return a }
        // A build from before there was a list: the one account is the list.
        if let savedSession, !savedAccounts.contains(where: { $0.accountKey == savedSession.accountKey }) {
            savedAccounts.append(savedSession)
            if let data = try? JSONEncoder().encode(savedAccounts) { d.set(data, forKey: "accounts") }
        }
        #if os(tvOS)
        // Whose are these? See `TVProfiles`. An account that isn't this Apple
        // TV user's is left off, not signed out, so its owner keeps it.
        var unclaimed: [SavedSession] = []
        switch TVProfiles.settle(stored: Set(savedAccounts.map(\.accountKey))) {
        case .keep(let own):
            if let s = savedSession, !own.contains(s.accountKey) {
                savedSession = nil
                d.removeObject(forKey: "session")
            }
            if savedAccounts.contains(where: { !own.contains($0.accountKey) }) {
                savedAccounts.removeAll { !own.contains($0.accountKey) }
                if let data = try? JSONEncoder().encode(savedAccounts) { d.set(data, forKey: "accounts") }
            }
        case .ask:
            // The one last in use first.
            let last = savedSession?.accountKey
            unclaimed = savedAccounts.filter { $0.accountKey == last } + savedAccounts.filter { $0.accountKey != last }
            savedSession = nil
            savedAccounts = []
        }
        unclaimedAccounts = unclaimed
        #endif
        session = savedSession
        accounts = savedAccounts
        theme = ThemePref(rawValue: d.string(forKey: "theme") ?? "") ?? .auto
        #if os(tvOS)
        Self.settleTVAuto(in: d, signedIn: savedSession != nil || !unclaimed.isEmpty)
        #endif
        adaptiveQuality = d.object(forKey: "adaptive") == nil ? true : d.bool(forKey: "adaptive")
        powerAwareQuality = d.object(forKey: "power_aware_quality") == nil ? true : d.bool(forKey: "power_aware_quality")
        speedCheck = d.bool(forKey: "speed_check")
        autoplayNext = d.object(forKey: "autoplay_next") == nil ? true : d.bool(forKey: "autoplay_next")
        hidesContinueWatchingMovies = Self.hidesContinueKind("home_hide_continue_movies", in: d)
        hidesContinueWatchingShows = Self.hidesContinueKind("home_hide_continue_shows", in: d)
        clearsAbandonedEpisodes = d.bool(forKey: "home_clear_abandoned")
        nextUpHidden = (d.dictionary(forKey: "next_up_hidden") as? [String: String]) ?? [:]
        nextUpDays = Self.nextUpDayChoices.contains(d.integer(forKey: "next_up_days")) ? d.integer(forKey: "next_up_days") : 0
        nextUpIncludesInProgress = d.object(forKey: "next_up_in_progress") == nil ? true : d.bool(forKey: "next_up_in_progress")
        nextUpRewatching = d.bool(forKey: "next_up_rewatching")
        defaultBitrate = Quality.snapped(d.object(forKey: "default_bitrate") as? Int)
        stereoDownmix = d.bool(forKey: "stereo_downmix")
        // Soundbar mode lost its switch when the Apple TV moved to mpv,
        // which decodes Dolby itself; nothing could turn it off again.
        d.removeObject(forKey: "decode_audio_locally")
        keepsLibraryCopy = d.bool(forKey: "library_copy")
        resumePlayback = d.object(forKey: "resume_playback") == nil ? true : d.bool(forKey: "resume_playback")
        volume = d.object(forKey: "volume") == nil ? 1.0 : d.double(forKey: "volume")
        audioDelay = d.double(forKey: "audio_delay")
        var byRate = (d.dictionary(forKey: "audio_delays_by_rate") as? [String: Double]) ?? [:]
        // The 24 fps delay was the "matched" delay before the player chose
        // by frame rate rather than by display mode: the same measurement,
        // so it carries over.
        if byRate["24"] == nil,
           let old = d.object(forKey: "audio_delay_24") as? Double ?? d.object(forKey: "matched_audio_delay") as? Double,
           old != 0 {
            byRate["24"] = old
        }
        audioDelaysByRate = byRate
        d.removeObject(forKey: "audio_delay_24")
        d.removeObject(forKey: "matched_audio_delay")
        // The offset this replaced was added to the other rather than used
        // instead of it, so it doesn't carry over.
        d.removeObject(forKey: "frame_rate_match_delay")
        audioLanguage = d.string(forKey: "audio_lang") ?? ""
        downloadAudioLanguage = d.string(forKey: "download_audio_lang") ?? Languages.sameAsPlayback
        subtitleLanguage = d.string(forKey: "sub_lang") ?? ""
        forcedSubtitlesOnly = d.bool(forKey: "subs_forced_only")
        subtitleSize = d.object(forKey: "sub_font_size") == nil ? 100 : d.double(forKey: "sub_font_size")
        subtitleBackground = SubtitleBackground(rawValue: d.string(forKey: "sub_bg") ?? "") ?? .outline
        fillScreen = d.bool(forKey: "fill_screen")
        // Brightness, contrast, saturation, gamma, zoom and the aspect
        // override were removed; what they were set to goes with them.
        for key in ["picture_brightness", "picture_contrast", "picture_saturation",
                    "picture_gamma", "picture_zoom", "picture_aspect"] {
            d.removeObject(forKey: key)
        }
        playbackEngine = EnginePolicy.Preference(rawValue: d.string(forKey: "player_engine") ?? "") ?? .automatic
        batterySaver = EnginePolicy.BatterySaver(rawValue: d.string(forKey: "player_battery_saver") ?? "") ?? .automatic
        skipInterval = Self.skipIntervals.contains(d.integer(forKey: "player_skip_interval")) ? d.integer(forKey: "player_skip_interval") : 10
        // Edge drags for brightness and volume, and the switch for hold-for-2×,
        // lost their rows; hold-for-2× is always on and edge drags are gone.
        d.removeObject(forKey: "player_edge_gestures")
        d.removeObject(forKey: "player_hold_2x")
        hideControlsAfter = Self.hideControlsChoices.contains(d.double(forKey: "player_hide_after")) ? d.double(forKey: "player_hide_after") : Self.defaultHideControlsAfter
        showsRemainingTime = d.object(forKey: "player_show_remaining") == nil ? true : d.bool(forKey: "player_show_remaining")
        liveTVSource = LiveTVSource(rawValue: d.string(forKey: "livetv_source") ?? "") ?? .jellyfin
        iptvPlaylistURL = d.string(forKey: "iptv_playlist_url") ?? ""
        iptvGuideURL = d.string(forKey: "iptv_guide_url") ?? ""
        iptvUserAgent = d.string(forKey: "iptv_user_agent") ?? ""
        iptvRefreshMinutes = d.object(forKey: "iptv_refresh_minutes") == nil ? 180 : d.integer(forKey: "iptv_refresh_minutes")
        downloadQuality = d.string(forKey: "download_quality") ?? DownloadQualities.all[0].label
        let c = d.integer(forKey: "download_concurrency")
        downloadConcurrency = (1...Preferences.maxDownloadConcurrency).contains(c) ? c : 1
        downloadsWiFiOnly = d.bool(forKey: "downloads_wifi_only")
        downloadsKeepAwake = d.bool(forKey: "downloads_keep_awake")
        transcodeConcurrency = Self.storedTranscodeConcurrency(d)
        // The last screen was once restored at launch; Home is shown instead.
        d.removeObject(forKey: "last_route")
        recentSearches = d.stringArray(forKey: "recent_searches") ?? []
        tabBarOrder = d.stringArray(forKey: "tab_bar_order") ?? []
        #if DEBUG
        layoutOverride = (UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["layout_override"] as? String)
            .flatMap(LayoutOverride.init(rawValue:)) ?? .automatic
        #endif
        // Stored by the Layout row before it was removed.
        d.removeObject(forKey: "layout_override")
        watchPlaylistIds = d.stringArray(forKey: "watch_playlists") ?? []
        watchKeepsBooks = d.bool(forKey: "watch_keeps_books")
        syncsAcrossDevices = d.object(forKey: "cloud_sync") == nil ? true : d.bool(forKey: "cloud_sync")
        losslessOnCellular = d.bool(forKey: "music_lossless_cellular")
        musicAutoplay = d.object(forKey: "music_autoplay") == nil ? true : d.bool(forKey: "music_autoplay")
        mixSource = MixSource(rawValue: d.string(forKey: "music_mix_source") ?? "") ?? .aquarium
        normalizeVolume = d.bool(forKey: "music_normalize")
        // Stations once had a switch for learning across weeks. They learn
        // only while they play now, and the switch went with that.
        d.removeObject(forKey: "music_learns")
        musicRomanizeNames = d.object(forKey: "music_romanize") == nil ? true : d.bool(forKey: "music_romanize")
        mixPoints = MixPoints(stored: d.dictionary(forKey: "music_mix_points")) ?? .balanced
        musicRepeat = d.string(forKey: "music_repeat") ?? "off"
        let bookSpeed = d.double(forKey: "audiobook_speed")
        audiobookSpeed = bookSpeed > 0 ? bookSpeed : 1
        advancedMode = d.object(forKey: SettingsMode.modeKey) == nil ? true : d.bool(forKey: SettingsMode.modeKey)

        observeCloud()
        // After the first frame, and off the main thread: `CloudSync.isAvailable`
        // is iCloud's first `synchronize()`, a round trip to the daemon that
        // used to sit inside this init — which runs inside the app's `init`.
        // Adopted on the main actor once it has answered, as every later
        // change is.
        Launch.afterFirstFrame {
            Task.detached(priority: .utility) {
                _ = CloudSync.isAvailable
                await MainActor.run { Preferences.shared.adoptCloudChanges() }
            }
        }
        Launch.mark("preferences loaded")
        #if os(iOS)
        pinSettingsNotOfferedHere()
        #endif
        if !advancedMode { holdBasic(keeping: false) }
        #if os(tvOS)
        shareWithHousehold()
        #endif
    }

    #if os(iOS)
    /// The settings an iPhone or an iPad has no row for, in the app's
    /// Settings or in the player, and so keeps at their defaults: the layout
    /// follows the hinge, the player's own behaviour is the default one, and
    /// subtitles are drawn the one way. Another device's choices for them
    /// arrive through iCloud and are set back here, locally only, so a Mac
    /// or an Apple TV keeps what it was set to — see `publishEverythingToCloud`.
    static let keysNotOfferedHere: Set<String> = [
        "home_clear_abandoned", "power_aware_quality", "stereo_downmix",
        "subs_forced_only", "sub_font_size", "sub_bg",
        "player_engine", "player_battery_saver", "player_skip_interval",
        "player_hide_after",
    ]

    private func pinSettingsNotOfferedHere() {
        let wasAdopting = isAdoptingRemote
        isAdoptingRemote = true
        defer { isAdoptingRemote = wasAdopting }
        if clearsAbandonedEpisodes { clearsAbandonedEpisodes = false }
        if !powerAwareQuality { powerAwareQuality = true }
        if stereoDownmix { stereoDownmix = false }
        if forcedSubtitlesOnly { forcedSubtitlesOnly = false }
        if subtitleSize != 100 { subtitleSize = 100 }
        if subtitleBackground != .outline { subtitleBackground = .outline }
        if playbackEngine != .automatic { playbackEngine = .automatic }
        if batterySaver != .automatic { batterySaver = .automatic }
        if skipInterval != 10 { skipInterval = 10 }
        if hideControlsAfter != Self.defaultHideControlsAfter { hideControlsAfter = Self.defaultHideControlsAfter }
    }
    #endif

    // MARK: - iCloud

    /// Write a setting to this device, and to the shared dictionary when it is
    /// one of the settings that travels. See `CloudSync.syncedKeys`.
    private func write(_ value: Any?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        guard syncsAcrossDevices, !isAdoptingRemote else { return }
        CloudSync.set(value, forKey: key)
    }

    private func observeCloud() {
        NotificationCenter.default.addObserver(
            forName: CloudSync.changed, object: nil, queue: .main
        ) { _ in
            // No capture: the singleton is reached by name, so this closure is
            // sendable and there is nothing here for a retain cycle to hold.
            Preferences.shared.adoptCloudChanges()
        }
    }

    /// What this device sends when it joins, or when the switch is turned back
    /// on: everything it currently has, so an Apple TV set up first is the one
    /// the second one copies rather than the other way round.
    private func publishEverythingToCloud() {
        guard CloudSync.isAvailable else { return }
        // What this device has no row for is only its default, not a choice
        // to hand to the others.
        func publish(_ value: Any?, forKey key: String) {
            #if os(iOS)
            guard !Self.keysNotOfferedHere.contains(key) else { return }
            #endif
            // In basic mode an advanced setting's own value is the one kept
            // aside, not the one held in its place.
            CloudSync.set(own(value, forKey: key), forKey: key)
        }
        publish(theme.rawValue, forKey: "theme")
        publish(autoplayNext, forKey: "autoplay_next")
        publish(hidesContinueWatchingMovies, forKey: "home_hide_continue_movies")
        publish(hidesContinueWatchingShows, forKey: "home_hide_continue_shows")
        publish(clearsAbandonedEpisodes, forKey: "home_clear_abandoned")
        publish(nextUpHidden, forKey: "next_up_hidden")
        publish(nextUpDays, forKey: "next_up_days")
        publish(nextUpIncludesInProgress, forKey: "next_up_in_progress")
        publish(nextUpRewatching, forKey: "next_up_rewatching")
        publish(stereoDownmix, forKey: "stereo_downmix")
        publish(resumePlayback, forKey: "resume_playback")
        publish(audioLanguage, forKey: "audio_lang")
        publish(downloadAudioLanguage, forKey: "download_audio_lang")
        publish(subtitleLanguage, forKey: "sub_lang")
        publish(forcedSubtitlesOnly, forKey: "subs_forced_only")
        publish(subtitleSize, forKey: "sub_font_size")
        publish(subtitleBackground.rawValue, forKey: "sub_bg")
        publish(losslessOnCellular, forKey: "music_lossless_cellular")
        publish(musicAutoplay, forKey: "music_autoplay")
        publish(mixSource.rawValue, forKey: "music_mix_source")
        publish(normalizeVolume, forKey: "music_normalize")
        publish(musicRomanizeNames, forKey: "music_romanize")
        publish(mixPoints.stored, forKey: "music_mix_points")
        publish(audiobookSpeed, forKey: "audiobook_speed")
        publish(defaults.data(forKey: "smart_playlists"), forKey: "smart_playlists")
        publish(fillScreen, forKey: "fill_screen")
        publish(playbackEngine.rawValue, forKey: "player_engine")
        publish(batterySaver.rawValue, forKey: "player_battery_saver")
        publish(skipInterval, forKey: "player_skip_interval")
        publish(hideControlsAfter, forKey: "player_hide_after")
        publish(showsRemainingTime, forKey: "player_show_remaining")
        publish(liveTVSource.rawValue, forKey: "livetv_source")
        publish(iptvPlaylistURL, forKey: "iptv_playlist_url")
        publish(iptvGuideURL, forKey: "iptv_guide_url")
        publish(iptvUserAgent, forKey: "iptv_user_agent")
        publish(iptvRefreshMinutes, forKey: "iptv_refresh_minutes")
        publish(downloadQuality, forKey: "download_quality")
        publish(downloadsWiFiOnly, forKey: "downloads_wifi_only")
        publish(tabBarOrder, forKey: "tab_bar_order")
        publishSessionToCloud()
        CloudSync.flush()
    }

    /// The signed-in server and user, minus this device's own id.
    ///
    /// The device id is what Jellyfin recognises a client by: shared between
    /// two Apple TVs they would be one session on the server's dashboard, and
    /// stopping playback on one would stop it on the other. Each box keeps its
    /// own and takes only the account.
    private func publishSessionToCloud() {
        guard syncsAcrossDevices, !isAdoptingRemote, CloudSync.isAvailable else { return }
        guard let session, let data = try? JSONEncoder().encode(SharedSession(session)) else {
            CloudSync.set(nil, forKey: CloudSync.sessionKey)
            return
        }
        CloudSync.set(data, forKey: CloudSync.sessionKey)
    }

    /// The account as it travels: no device id, and no token — the token goes
    /// through iCloud Keychain, which is built for it. See `Keychain`.
    private struct SharedSession: Codable {
        var server: String
        var userId: String
        var userName: String
        var serverId: String?

        init(_ s: SavedSession) {
            server = s.server
            userId = s.userId
            userName = s.userName
            serverId = s.serverId
        }
    }

    /// Take whatever the shared dictionary currently holds.
    ///
    /// Runs at launch and whenever another device writes. Every assignment goes
    /// through the ordinary property, so the value lands in this device's
    /// defaults too — `isAdoptingRemote` is only there to stop it bouncing
    /// straight back out.
    func adoptCloudChanges() {
        guard syncsAcrossDevices, CloudSync.isAvailable else { return }
        isAdoptingRemote = true
        defer { isAdoptingRemote = false }

        if let v = CloudSync.object(forKey: "theme") as? String,
           let t = ThemePref(rawValue: v), t != theme { theme = t }
        if let v = CloudSync.object(forKey: "autoplay_next") as? Bool, v != autoplayNext { autoplayNext = v }
        if let v = CloudSync.object(forKey: "home_hide_continue_movies") as? Bool, v != hidesContinueWatchingMovies { hidesContinueWatchingMovies = v }
        if let v = CloudSync.object(forKey: "home_hide_continue_shows") as? Bool, v != hidesContinueWatchingShows { hidesContinueWatchingShows = v }
        if let v = CloudSync.object(forKey: "home_clear_abandoned") as? Bool, v != clearsAbandonedEpisodes { clearsAbandonedEpisodes = v }
        if let v = CloudSync.object(forKey: "next_up_hidden") as? [String: String], v != nextUpHidden { nextUpHidden = v }
        if let v = (CloudSync.object(forKey: "next_up_days") as? NSNumber)?.intValue,
           Self.nextUpDayChoices.contains(v), v != nextUpDays { nextUpDays = v }
        if let v = CloudSync.object(forKey: "next_up_in_progress") as? Bool, v != nextUpIncludesInProgress { nextUpIncludesInProgress = v }
        if let v = CloudSync.object(forKey: "next_up_rewatching") as? Bool, v != nextUpRewatching { nextUpRewatching = v }
        if let v = CloudSync.object(forKey: "stereo_downmix") as? Bool, v != stereoDownmix { stereoDownmix = v }
        if let v = CloudSync.object(forKey: "resume_playback") as? Bool, v != resumePlayback { resumePlayback = v }
        if let v = CloudSync.object(forKey: "audio_lang") as? String, v != audioLanguage { audioLanguage = v }
        if let v = CloudSync.object(forKey: "download_audio_lang") as? String, v != downloadAudioLanguage { downloadAudioLanguage = v }
        if let v = CloudSync.object(forKey: "sub_lang") as? String, v != subtitleLanguage { subtitleLanguage = v }
        if let v = CloudSync.object(forKey: "subs_forced_only") as? Bool, v != forcedSubtitlesOnly {
            forcedSubtitlesOnly = v
        }
        if let v = (CloudSync.object(forKey: "sub_font_size") as? NSNumber)?.doubleValue,
           abs(v - subtitleSize) > 0.5 { subtitleSize = v }
        if let v = CloudSync.object(forKey: "sub_bg") as? String,
           let b = SubtitleBackground(rawValue: v), b != subtitleBackground { subtitleBackground = b }
        if let v = CloudSync.object(forKey: "fill_screen") as? Bool, v != fillScreen { fillScreen = v }
        if let v = CloudSync.object(forKey: "player_engine") as? String,
           let e = EnginePolicy.Preference(rawValue: v), e != playbackEngine { playbackEngine = e }
        if let v = CloudSync.object(forKey: "player_battery_saver") as? String,
           let b = EnginePolicy.BatterySaver(rawValue: v), b != batterySaver { batterySaver = b }
        if let v = (CloudSync.object(forKey: "player_skip_interval") as? NSNumber)?.intValue,
           Self.skipIntervals.contains(v), v != skipInterval { skipInterval = v }
        if let v = (CloudSync.object(forKey: "player_hide_after") as? NSNumber)?.doubleValue,
           Self.hideControlsChoices.contains(v), v != hideControlsAfter { hideControlsAfter = v }
        if let v = CloudSync.object(forKey: "player_show_remaining") as? Bool, v != showsRemainingTime { showsRemainingTime = v }
        if let v = CloudSync.object(forKey: "livetv_source") as? String,
           let s = LiveTVSource(rawValue: v), s != liveTVSource { liveTVSource = s }
        if let v = CloudSync.object(forKey: "iptv_playlist_url") as? String, v != iptvPlaylistURL {
            iptvPlaylistURL = v
        }
        if let v = CloudSync.object(forKey: "iptv_guide_url") as? String, v != iptvGuideURL { iptvGuideURL = v }
        if let v = CloudSync.object(forKey: "iptv_user_agent") as? String, v != iptvUserAgent {
            iptvUserAgent = v
        }
        if let v = (CloudSync.object(forKey: "iptv_refresh_minutes") as? NSNumber)?.intValue,
           v != iptvRefreshMinutes { iptvRefreshMinutes = v }
        if let v = CloudSync.object(forKey: "download_quality") as? String, v != downloadQuality {
            downloadQuality = v
        }
        if let v = CloudSync.object(forKey: "downloads_wifi_only") as? Bool, v != downloadsWiFiOnly {
            downloadsWiFiOnly = v
        }
        if let v = CloudSync.object(forKey: "music_lossless_cellular") as? Bool, v != losslessOnCellular {
            losslessOnCellular = v
        }
        if let v = CloudSync.object(forKey: "music_autoplay") as? Bool, v != musicAutoplay { musicAutoplay = v }
        if let v = CloudSync.object(forKey: "music_mix_source") as? String,
           let s = MixSource(rawValue: v), s != mixSource { mixSource = s }
        if let v = CloudSync.object(forKey: "music_normalize") as? Bool, v != normalizeVolume { normalizeVolume = v }
        if let v = CloudSync.object(forKey: "music_romanize") as? Bool, v != musicRomanizeNames { musicRomanizeNames = v }
        if let v = MixPoints(stored: CloudSync.object(forKey: "music_mix_points")), v != mixPoints { mixPoints = v }
        if let v = (CloudSync.object(forKey: "audiobook_speed") as? NSNumber)?.doubleValue, v > 0,
           abs(v - audiobookSpeed) > 0.01 { audiobookSpeed = v }
        if let data = CloudSync.data(forKey: "smart_playlists"), data != defaults.data(forKey: "smart_playlists") {
            defaults.set(data, forKey: "smart_playlists")
            Task { @MainActor in SmartPlaylistStore.shared.reload() }
        }
        if let v = CloudSync.object(forKey: "tab_bar_order") as? [String], v != tabBarOrder {
            tabBarOrder = v
        }
        #if os(iOS)
        pinSettingsNotOfferedHere()
        #endif
        // Basic mode: what just arrived is the person's own, kept aside.
        if !advancedMode { holdBasic(keeping: true) }
        adoptCloudSession()
    }

    /// Adopt an account signed in on another device — but only where there is
    /// nothing signed in here.
    ///
    /// A second Apple TV set up from scratch picks the server, the user and
    /// (through iCloud Keychain) the token, and never sees the sign-in screen.
    /// One already signed in is left exactly as it is: replacing a session
    /// somebody deliberately chose, because another box in the house was
    /// pointed somewhere else, is not synchronising, it is overruling.
    private func adoptCloudSession() {
        guard session == nil,
              let data = CloudSync.data(forKey: CloudSync.sessionKey),
              let shared = try? JSONDecoder().decode(SharedSession.self, from: data),
              !shared.server.isEmpty, !shared.userId.isEmpty
        else { return }
        #if os(tvOS)
        // Asked who they are: the answer is theirs to give.
        guard unclaimedAccounts.isEmpty else { return }
        let household = Keychain.Household.accounts.map(\.accountKey)
        #else
        let household: [String] = []
        #endif
        let key = SavedSession(server: shared.server, userId: shared.userId, userName: shared.userName,
                               deviceId: deviceId, serverId: shared.serverId).accountKey
        guard Self.adoptsCloudSession(account: key, ownAccounts: accounts.map(\.accountKey),
                                      householdAccounts: household) else { return }
        // Without the token there is nothing to sign in *with*, and a session
        // with no credential behind it is a shell that fails its first request
        // and drops you at the sign-in screen anyway. iCloud Keychain is
        // usually a little behind the key-value store, so this simply waits and
        // is asked again on the next change.
        guard Keychain.token(server: shared.server, userId: shared.userId) != nil else { return }
        session = SavedSession(
            server: shared.server,
            userId: shared.userId,
            userName: shared.userName,
            deviceId: deviceId,
            serverId: shared.serverId
        )
    }

    /// Whether the account another device signed in to (with nothing signed
    /// in here) is taken up.
    ///
    /// Not when it is an account another of this Apple TV's users is signed
    /// in to and this one never was: a shared iCloud would otherwise sign a
    /// new profile straight in as that person, the household keychain
    /// supplying the token. That profile gets "Who's watching?", which offers
    /// the account anyway. An account of this person's own (from their phone,
    /// or a new Apple TV) is taken up as before.
    nonisolated static func adoptsCloudSession(account: String, ownAccounts: [String], householdAccounts: [String]) -> Bool {
        ownAccounts.contains(account) || !householdAccounts.contains(account)
    }

    // ---- Per-series track memory ----
    //
    // The language settings above decide what a *new* show opens with. This is
    // the other half: when you override them for one series — the dub is bad,
    // this one needs subtitles — the next episode opens the same way.

    struct TrackChoice: Codable, Sendable {
        var audio: String?
        /// A language tag, or "off" for none.
        var sub: String?
    }

    func trackChoice(seriesId: String) -> TrackChoice? {
        guard let data = defaults.data(forKey: "tracks.\(seriesId)") else { return nil }
        return try? JSONDecoder().decode(TrackChoice.self, from: data)
    }

    func setTrackChoice(_ choice: TrackChoice, seriesId: String) {
        guard let data = try? JSONEncoder().encode(choice) else { return }
        defaults.set(data, forKey: "tracks.\(seriesId)")
    }

    // ---- Recent searches ----

    func rememberSearch(_ term: String) {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var list = recentSearches.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        list.insert(t, at: 0)
        recentSearches = Array(list.prefix(8))
    }

    func clearRecentSearches() { recentSearches = [] }
}
