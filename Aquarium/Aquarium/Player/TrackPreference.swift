//  Which of a file's tracks to ask the server for, from the file's own list.
//
//  `PlayerModel` settles the tracks before it asks for a stream, so a transcode
//  — which carries exactly one audio track and only the subtitles asked for —
//  arrives carrying the right ones. Pure, so it can be tested: what was chosen
//  for this series last time wins over Settings, and Settings over the file's
//  own defaults.

import Foundation

enum TrackPreference {
    /// The language settings, read off `Preferences` by the caller.
    struct Settings: Sendable, Hashable {
        /// A language tag, or "" for the file's own choice.
        var audioLanguage = ""
        /// "" = only when the file turns them on, "off" = never, "forced" =
        /// forced only (see `forcedOnly`), else a tag.
        var subtitleLanguage = ""
        var forcedSubtitlesOnly = false
    }

    /// The tracks to ask for, as the server numbers them — what to request so
    /// the stream arrives carrying them.
    ///
    /// Only where it would make a difference. A track that is the file's own
    /// default is left unnamed: the server sends it anyway, the stream is the
    /// one it would have been, and a direct play stays a direct play. Naming a
    /// subtitle is what turns a direct play into a stream the server builds
    /// (see `DeviceProfile.requestedSubtitleProfiles`), which is the price of
    /// the words being there when the picture is.
    ///
    /// `nil` leaves a choice to the server; `-1` for the subtitle is Jellyfin's
    /// spelling of none.
    /// `Preferences.subtitleLanguage` for "forced subtitles only, whatever
    /// the language": the forced track of the language being listened to.
    static let forcedOnly = "forced"

    /// The track "forced only" means: the forced one in the language the
    /// sound is in — the signs and the odd foreign line, for someone already
    /// following the dialogue — or, where the file doesn't say what language
    /// its forced track is in, that one. Nil is no subtitles at all.
    static func forcedPick<T>(
        _ tracks: [T], audioLanguage: String?,
        language: (T) -> String?, isForced: (T) -> Bool
    ) -> T? {
        let forced = tracks.filter(isForced)
        if let audioLanguage, !audioLanguage.isEmpty,
           let match = forced.first(where: { Languages.matches(preference: audioLanguage, tag: language($0)) }) {
            return match
        }
        return forced.first { (language($0) ?? "").isEmpty || language($0) == "und" }
    }

    /// The soundtrack to play for a language, out of a file's own.
    ///
    /// Not simply the first one tagged with it. A file's tracks are named by
    /// whoever made it, so a track counts when its tag is any spelling of the
    /// language, or when it has no tag and its name says the language
    /// (`Languages.matches(preference:tag:title:)`). And of the tracks that
    /// count, a commentary or a described track is the last resort — a disc's
    /// director's commentary is tagged English too — with the file's own
    /// default winning where it is one of them.
    static func audioPick(_ streams: [MediaStream], language: String, fileDefault: MediaStream? = nil) -> MediaStream? {
        let candidates = streams.filter {
            Languages.matches(preference: language, tag: $0.Language, title: $0.Title)
                || Languages.matches(preference: language, tag: $0.Language, title: $0.DisplayTitle)
        }
        let main = candidates.filter { !isSideTrack($0) }
        let pool = main.isEmpty ? candidates : main
        return pool.first { $0.Index != nil && $0.Index == fileDefault?.Index } ?? pool.first
    }

    /// A soundtrack that is not the film's own sound: a commentary, or the
    /// narration for someone who can't see the picture.
    static func isSideTrack(_ stream: MediaStream) -> Bool {
        let name = [stream.Title, stream.DisplayTitle].compactMap { $0?.lowercased() }.joined(separator: " ")
        return ["commentary", "comentario", "commentaire", "kommentar", "descriptive", "description",
                "described", "visually impaired", "isolated score"].contains { name.contains($0) }
    }

    static func preferredStreams(
        in source: MediaSource, saved: Preferences.TrackChoice?, settings: Settings
    ) -> (audio: Int?, subtitle: Int?) {
        let audioStreams = source.audioStreams
        let subtitleStreams = source.subtitleStreams

        // The track the server sends when nothing is asked for.
        let defaultAudio = audioStreams.first { $0.Index == source.DefaultAudioStreamIndex }
            ?? audioStreams.first { $0.IsDefault ?? false }
            ?? audioStreams.first

        var audio: MediaStream?
        for want in [saved?.audio, settings.audioLanguage] {
            guard let want, !want.isEmpty else { continue }
            if let match = audioPick(audioStreams, language: want, fileDefault: defaultAudio) {
                audio = match
                break
            }
        }
        let audioIndex = audio?.Index == defaultAudio?.Index ? nil : audio?.Index

        // With the sound already in the preferred language, "forced only"
        // means the track that translates signs and the odd foreign line, or
        // nothing.
        let audioMatches = Languages.matches(
            preference: settings.audioLanguage, tag: (audio ?? defaultAudio)?.Language
        )
        var subtitle: Int?
        for (want, fromSettings) in [(saved?.sub, false), (settings.subtitleLanguage, true)] {
            guard let want, !want.isEmpty else { continue }
            if want == "off" {
                // Only worth saying when the file has something to turn on.
                subtitle = subtitleStreams.isEmpty ? nil : -1
                break
            }
            if want == forcedOnly {
                let pick = forcedPick(
                    subtitleStreams, audioLanguage: (audio ?? defaultAudio)?.Language,
                    language: \.Language, isForced: \.isForced
                )
                subtitle = pick?.Index ?? (subtitleStreams.isEmpty ? nil : -1)
                break
            }
            let candidates = subtitleStreams.filter { Languages.matches(preference: want, tag: $0.Language) }
            if fromSettings, settings.forcedSubtitlesOnly, audioMatches {
                subtitle = candidates.first(where: \.isForced)?.Index ?? (subtitleStreams.isEmpty ? nil : -1)
                break
            }
            if let pick = candidates.first(where: { !$0.isForced }) ?? candidates.first {
                subtitle = pick.Index
                break
            }
            // A saved language the file doesn't have falls through to
            // Settings, as it does once the stream is open.
        }
        if let subtitle, subtitle >= 0, subtitle == source.DefaultSubtitleStreamIndex,
           let stream = subtitleStreams.first(where: { $0.Index == subtitle }),
           !(stream.IsExternal ?? false), ["mov_text", "tx3g"].contains(stream.Codec?.lowercased() ?? "") {
            // Already in the file, where AVPlayer reads it for itself: named,
            // it would cost the direct play. Only that kind, though. The
            // server sends nothing it isn't asked for in a stream AVPlayer
            // plays, so a default SRT left unnamed never arrived, and a file
            // whose forced track was its default opened with no subtitles
            // under "Forced only".
            return (audioIndex, nil)
        }
        return (audioIndex, subtitle)
    }
}
