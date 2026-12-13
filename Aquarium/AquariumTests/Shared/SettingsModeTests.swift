//  Basic and advanced mode (`SettingsMode`, `Preferences.advancedMode`):
//  which settings are advanced, what basic mode holds them at, and that a
//  person's own choices come back when advanced mode goes on again.

import XCTest
@testable import Aquarium

@MainActor
final class SettingsModeTests: XCTestCase {
    private let prefs = Preferences.shared
    private var before: [String: Any] = [:]
    private var wasAdvanced = true

    override func setUp() async throws {
        try await super.setUp()
        wasAdvanced = prefs.advancedMode
        prefs.advancedMode = true
        for setting in SettingsMode.advanced { before[setting.key] = setting.read(prefs) }
    }

    override func tearDown() async throws {
        prefs.advancedMode = true
        for setting in SettingsMode.advanced {
            if let value = before[setting.key] { setting.apply(prefs, value) }
        }
        prefs.advancedMode = wasAdvanced
        try await super.tearDown()
    }

    private func setting(_ key: String) -> AdvancedSetting? {
        SettingsMode.advanced.first { $0.key == key }
    }

    /// A page in advanced mode has every row and no menu; in basic mode it
    /// has its basic rows and the menu has the advanced ones.
    func testAPagesAdvancedRowsAreOnItOrInItsMenu() {
        prefs.advancedMode = true
        XCTAssertTrue(SettingsPart.page.showsBasic)
        XCTAssertTrue(SettingsPart.page.showsAdvanced(prefs))
        XCTAssertFalse(SettingsPart.page.linksToMenu(prefs))

        prefs.advancedMode = false
        XCTAssertTrue(SettingsPart.page.showsBasic)
        XCTAssertFalse(SettingsPart.page.showsAdvanced(prefs))
        XCTAssertTrue(SettingsPart.page.linksToMenu(prefs))
        XCTAssertFalse(SettingsPart.menu.showsBasic)
        XCTAssertTrue(SettingsPart.menu.showsAdvanced(prefs))
        XCTAssertFalse(SettingsPart.menu.linksToMenu(prefs))
    }

    /// The mode is this device's own, and the kept choices with it.
    func testTheModeStaysOnTheDevice() {
        XCTAssertFalse(CloudSync.syncedKeys.contains(SettingsMode.modeKey))
        XCTAssertFalse(CloudSync.syncedKeys.contains(SettingsMode.ownKey))
    }

    /// The settings marked basic on 2026-12-12 are never held.
    func testBasicSettingsAreNotOnTheAdvancedList() {
        for key in ["theme", "app_icon", "tab_bar_order", "cloud_sync", "home_hide_continue_movies",
                    "home_hide_continue_shows", "next_up_days", "next_up_in_progress", "next_up_rewatching",
                    "fill_screen", "player_skip_interval", "resume_playback", "autoplay_next", "audio_lang",
                    "sub_lang", "music_autoplay", "music_lossless_cellular", "music_mix_points",
                    "download_quality", "download_concurrency", "downloads_wifi_only", "downloads_keep_awake"] {
            XCTAssertFalse(SettingsMode.advancedKeys.contains(key), "\(key) is basic")
        }
    }

    /// What every platform holds, and at what.
    func testLiveTVAndTheLibraryCopyAreAdvancedEverywhere() {
        XCTAssertEqual(setting("livetv_source")?.basic as? String, "jellyfin")
        XCTAssertEqual(setting("iptv_playlist_url")?.basic as? String, "")
        XCTAssertEqual(setting("iptv_guide_url")?.basic as? String, "")
        XCTAssertEqual(setting("iptv_user_agent")?.basic as? String, "")
        XCTAssertEqual(setting("iptv_refresh_minutes")?.basic as? Int, 180)
        XCTAssertEqual(setting("library_copy")?.basic as? Bool, true)
    }

    /// Only settings with a row on this platform are held; the rest are
    /// already kept at their defaults.
    func testThePlatformHoldsOnlyWhatItHasARowFor() {
        let keys = SettingsMode.advancedKeys
        #if os(iOS)
        for key in ["adaptive", "speed_check", "music_normalize", "music_mix_source", "music_romanize",
                    "download_audio_lang", "downloads_transcodes"] {
            XCTAssertTrue(keys.contains(key), key)
        }
        XCTAssertTrue(keys.isDisjoint(with: Preferences.keysNotOfferedHere), "held and pinned at once")
        #elseif os(tvOS)
        for key in ["adaptive", "home_clear_abandoned", "stereo_downmix", "subs_forced_only", "sub_font_size", "sub_bg"] {
            XCTAssertTrue(keys.contains(key), key)
        }
        for key in ["speed_check", "music_normalize", "downloads_transcodes", "player_engine"] {
            XCTAssertFalse(keys.contains(key), key)
        }
        #elseif os(macOS)
        for key in ["speed_check", "power_aware_quality", "player_engine", "player_battery_saver", "player_hide_after",
                    "player_show_remaining", "stereo_downmix", "audio_delay", "subs_forced_only", "sub_font_size",
                    "sub_bg", "music_normalize", "music_mix_source", "music_romanize", "home_clear_abandoned",
                    "download_audio_lang", "downloads_transcodes"] {
            XCTAssertTrue(keys.contains(key), key)
        }
        XCTAssertFalse(keys.contains("adaptive"), "the Mac sets quality in the player")
        #endif
    }

    func testTheChosenBasicValues() {
        #if !os(tvOS)
        XCTAssertEqual(setting("speed_check")?.basic as? Bool, true)
        XCTAssertEqual(setting("music_normalize")?.basic as? Bool, false)
        XCTAssertEqual(setting("music_mix_source")?.basic as? String, MixSource.jellyfin.rawValue)
        XCTAssertEqual(setting("music_romanize")?.basic as? Bool, true)
        XCTAssertEqual(setting("download_audio_lang")?.basic as? String, Languages.sameAsPlayback)
        XCTAssertEqual(setting("downloads_transcodes")?.basic as? Int, 1)
        #endif
        #if !os(iOS)
        XCTAssertEqual(setting("home_clear_abandoned")?.basic as? Bool, false)
        XCTAssertEqual(setting("stereo_downmix")?.basic as? Bool, false)
        XCTAssertEqual(setting("subs_forced_only")?.basic as? Bool, true)
        XCTAssertEqual(setting("sub_font_size")?.basic as? Double, 100)
        XCTAssertEqual(setting("sub_bg")?.basic as? String, SubtitleBackground.outline.rawValue)
        #endif
        #if !os(macOS)
        XCTAssertEqual(setting("adaptive")?.basic as? Bool, true)
        #endif
    }

    /// Basic mode puts every advanced setting at its value; advanced mode
    /// brings back what was there.
    func testBasicHoldsEveryAdvancedSettingAndAdvancedBringsThemBack() {
        prefs.liveTVSource = .custom
        prefs.iptvPlaylistURL = "https://example.com/list.m3u"
        prefs.iptvRefreshMinutes = 60
        prefs.keepsLibraryCopy = false

        prefs.advancedMode = false
        for setting in SettingsMode.advanced {
            XCTAssertTrue(SettingsMode.same(setting.read(prefs), setting.basic),
                          "\(setting.key) reads \(setting.read(prefs)) in basic mode")
        }
        XCTAssertEqual(prefs.liveTVSource, .jellyfin)
        XCTAssertEqual(prefs.iptvPlaylistURL, "")
        XCTAssertTrue(prefs.keepsLibraryCopy)
        XCTAssertEqual(prefs.ownAdvanced["iptv_playlist_url"] as? String, "https://example.com/list.m3u")
        XCTAssertEqual(UserDefaults.standard.bool(forKey: SettingsMode.modeKey), false)

        prefs.advancedMode = true
        XCTAssertEqual(prefs.liveTVSource, .custom)
        XCTAssertEqual(prefs.iptvPlaylistURL, "https://example.com/list.m3u")
        XCTAssertEqual(prefs.iptvRefreshMinutes, 60)
        XCTAssertFalse(prefs.keepsLibraryCopy)
        XCTAssertTrue(prefs.ownAdvanced.isEmpty, "nothing is kept aside in advanced mode")
    }

    /// Going to basic and straight back changes nothing a person set.
    func testARoundTripLeavesEverySettingAsItWas() {
        let start = SettingsMode.advanced.map { ($0.key, $0.read(prefs)) }
        prefs.advancedMode = false
        prefs.advancedMode = true
        for (key, value) in start {
            guard let now = setting(key)?.read(prefs) else { return XCTFail(key) }
            XCTAssertTrue(SettingsMode.same(now, value), "\(key) was \(value), is \(now)")
        }
    }

    /// A basic setting is the person's in either mode.
    func testBasicSettingsAreLeftAloneByTheSwitch() {
        let resume = prefs.resumePlayback, autoplay = prefs.autoplayNext, language = prefs.audioLanguage
        defer { prefs.resumePlayback = resume; prefs.autoplayNext = autoplay; prefs.audioLanguage = language }
        prefs.resumePlayback = false
        prefs.autoplayNext = false
        prefs.audioLanguage = "fra"
        prefs.advancedMode = false
        XCTAssertFalse(prefs.resumePlayback)
        XCTAssertFalse(prefs.autoplayNext)
        XCTAssertEqual(prefs.audioLanguage, "fra")
        prefs.advancedMode = true
        XCTAssertEqual(prefs.audioLanguage, "fra")
    }

    func testSameComparesStoredValuesByKind() {
        XCTAssertTrue(SettingsMode.same(true, true))
        XCTAssertFalse(SettingsMode.same(true, false))
        XCTAssertTrue(SettingsMode.same(100.0, 100))
        XCTAssertFalse(SettingsMode.same(100.0, 105.0))
        XCTAssertTrue(SettingsMode.same("same", "same"))
        XCTAssertFalse(SettingsMode.same("same", true))
    }
}
