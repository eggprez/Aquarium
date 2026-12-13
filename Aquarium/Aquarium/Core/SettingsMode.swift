//  Basic and advanced.
//
//  Settings come in two levels. A basic setting is always the person's to
//  set, on its usual page. An advanced one is theirs in advanced mode, on the
//  same page among the others; in basic mode it is held at the value picked
//  for it here and shown greyed in the page's Advanced menu (`SettingsPart`). The split and the basic values are the ones chosen on
//  2026-12-12. `Preferences.advancedMode` is the switch; this is the list.

import Foundation

/// One advanced setting: where it is stored, what basic mode holds it at,
/// and how to read and set it as the plain value `UserDefaults` keeps.
struct AdvancedSetting {
    let key: String
    let basic: Any
    let read: (Preferences) -> Any
    let apply: (Preferences, Any) -> Void
}

enum SettingsMode {
    static let modeKey = "settings_advanced_mode"
    static let ownKey = "settings_own_advanced"

    /// Two stored values that are the same setting.
    static func same(_ a: Any, _ b: Any) -> Bool {
        switch (a, b) {
        case let (x as Bool, y as Bool): x == y
        case let (x as String, y as String): x == y
        case let (x as NSNumber, y as NSNumber): abs(x.doubleValue - y.doubleValue) < 0.0005
        default: false
        }
    }

    private static func bool(_ key: String, _ basic: Bool, _ path: ReferenceWritableKeyPath<Preferences, Bool>) -> AdvancedSetting {
        AdvancedSetting(key: key, basic: basic, read: { $0[keyPath: path] },
                        apply: { prefs, v in if let v = v as? Bool { prefs[keyPath: path] = v } })
    }

    private static func text(_ key: String, _ basic: String, _ path: ReferenceWritableKeyPath<Preferences, String>) -> AdvancedSetting {
        AdvancedSetting(key: key, basic: basic, read: { $0[keyPath: path] },
                        apply: { prefs, v in if let v = v as? String { prefs[keyPath: path] = v } })
    }

    private static func number(_ key: String, _ basic: Double, _ path: ReferenceWritableKeyPath<Preferences, Double>) -> AdvancedSetting {
        AdvancedSetting(key: key, basic: basic, read: { $0[keyPath: path] },
                        apply: { prefs, v in if let v = (v as? NSNumber)?.doubleValue { prefs[keyPath: path] = v } })
    }

    /// Every advanced setting this platform has a row for, with its
    /// basic-mode value. A setting with no row here is left alone: an iPhone
    /// already keeps those at their defaults (`keysNotOfferedHere`).
    static let advanced: [AdvancedSetting] = {
        var all: [AdvancedSetting] = []

        // Live TV comes from the server; a custom playlist is advanced.
        all.append(AdvancedSetting(
            key: "livetv_source", basic: LiveTVSource.jellyfin.rawValue,
            read: { $0.liveTVSource.rawValue },
            apply: { prefs, v in if let s = (v as? String).flatMap(LiveTVSource.init(rawValue:)) { prefs.liveTVSource = s } }))
        all.append(text("iptv_playlist_url", "", \.iptvPlaylistURL))
        all.append(text("iptv_guide_url", "", \.iptvGuideURL))
        all.append(text("iptv_user_agent", "", \.iptvUserAgent))
        all.append(AdvancedSetting(
            key: "iptv_refresh_minutes", basic: 180,
            read: { $0.iptvRefreshMinutes },
            apply: { prefs, v in if let n = (v as? NSNumber)?.intValue { prefs.iptvRefreshMinutes = n } }))

        // The library is kept on the device in basic mode.
        all.append(AdvancedSetting(
            key: "library_copy", basic: true,
            read: { $0.keepsLibraryCopy },
            apply: { prefs, v in
                guard let on = v as? Bool, on != prefs.keepsLibraryCopy else { return }
                prefs.keepsLibraryCopy = on
                Task { @MainActor in LibraryIndex.shared.setEnabled(on) }
            }))

        #if !os(macOS)
        // Streaming quality has a Settings row on an iPhone, an iPad and an
        // Apple TV; on a Mac it is only in the player, and stays there.
        all.append(bool("adaptive", true, \.adaptiveQuality))
        #endif

        #if !os(tvOS)
        all.append(bool("speed_check", true, \.speedCheck))
        all.append(bool("music_normalize", false, \.normalizeVolume))
        // Offline the mix is Aquarium's whatever this says.
        all.append(AdvancedSetting(
            key: "music_mix_source", basic: MixSource.jellyfin.rawValue,
            read: { $0.mixSource.rawValue },
            apply: { prefs, v in if let s = (v as? String).flatMap(MixSource.init(rawValue:)) { prefs.mixSource = s } }))
        all.append(bool("music_romanize", true, \.musicRomanizeNames))
        all.append(text("download_audio_lang", Languages.sameAsPlayback, \.downloadAudioLanguage))
        all.append(AdvancedSetting(
            key: Preferences.transcodeConcurrencyKey, basic: 1,
            read: { $0.transcodeConcurrency },
            apply: { prefs, v in if let n = (v as? NSNumber)?.intValue { prefs.transcodeConcurrency = n } }))
        #endif

        #if !os(iOS)
        all.append(bool("home_clear_abandoned", false, \.clearsAbandonedEpisodes))
        all.append(bool("stereo_downmix", false, \.stereoDownmix))
        all.append(bool("subs_forced_only", true, \.forcedSubtitlesOnly))
        all.append(number("sub_font_size", 100, \.subtitleSize))
        all.append(AdvancedSetting(
            key: "sub_bg", basic: SubtitleBackground.outline.rawValue,
            read: { $0.subtitleBackground.rawValue },
            apply: { prefs, v in if let b = (v as? String).flatMap(SubtitleBackground.init(rawValue:)) { prefs.subtitleBackground = b } }))
        #endif

        #if os(macOS)
        all.append(bool("power_aware_quality", true, \.powerAwareQuality))
        all.append(AdvancedSetting(
            key: "player_engine", basic: EnginePolicy.Preference.automatic.rawValue,
            read: { $0.playbackEngine.rawValue },
            apply: { prefs, v in if let e = (v as? String).flatMap(EnginePolicy.Preference.init(rawValue:)) { prefs.playbackEngine = e } }))
        all.append(AdvancedSetting(
            key: "player_battery_saver", basic: EnginePolicy.BatterySaver.automatic.rawValue,
            read: { $0.batterySaver.rawValue },
            apply: { prefs, v in if let b = (v as? String).flatMap(EnginePolicy.BatterySaver.init(rawValue:)) { prefs.batterySaver = b } }))
        all.append(number("player_hide_after", 2, \.hideControlsAfter))
        all.append(bool("player_show_remaining", true, \.showsRemainingTime))
        all.append(number("audio_delay", 0, \.audioDelay))
        #endif

        return all
    }()

    /// The stored keys of the advanced settings on this platform.
    static let advancedKeys = Set(advanced.map(\.key))
}
