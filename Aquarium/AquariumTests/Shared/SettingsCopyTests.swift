//  The words on the Settings pages (`SettingsCopy`, `SettingsPage.note`):
//  a setting's name does the explaining and the line under it stays a line.
//  These hold the descriptions short, so a paragraph can't creep back in
//  under a row, and keep the names two settings share from drifting apart.

import XCTest
@testable import Aquarium

@MainActor
final class SettingsCopyTests: XCTestCase {
    /// Every note every platform shows, by what it is called in `SettingsCopy`.
    private var notes: [(String, SettingNote)] {
        typealias C = SettingsCopy
        var all: [(String, SettingNote)] = [
            ("connection secure", C.connection(secure: true)), ("connection plain", C.connection(secure: false)),
            ("identity pinned", C.identity(pinned: true)), ("identity unpinned", C.identity(pinned: false)),
            ("losslessOnCellular", C.losslessOnCellular), ("musicAutoplay", C.musicAutoplay),
            ("mixSource", C.mixSource), ("advancedMode", C.advancedMode), ("advancedMenu", C.advancedMenu), ("transcodesAtOnce", C.transcodesAtOnce), ("musicRomanize", C.musicRomanize), ("stationMix", C.stationMix),
            ("mixPreset", C.mixPreset), ("normalizeVolume", C.normalizeVolume), ("accessToken", C.accessToken),
            ("signedInAs", C.signedInAs), ("server", C.server), ("status", C.status), ("accounts", C.accounts),
            ("addAccount", C.addAccount), ("signOut", C.signOut), ("theme", C.theme),
            ("powerAwareQuality", C.powerAwareQuality), ("speedCheck", C.speedCheck),
            ("defaultQualityAuto", C.defaultQualityAuto), ("defaultQuality", C.defaultQuality), ("resume", C.resume),
            ("hideContinueMovies", C.hideContinueMovies), ("hideContinueShows", C.hideContinueShows), ("clearAbandoned", C.clearAbandoned),
            ("nextUpDays", C.nextUpDays), ("nextUpInProgress", C.nextUpInProgress),
            ("nextUpRewatching", C.nextUpRewatching), ("autoplayNext", C.autoplayNext), ("downmix", C.downmix),
            ("audioDelay", C.audioDelay), ("measureSync", C.measureSync), ("beforeMeasuring", C.beforeMeasuring), ("audioLanguage", C.audioLanguage),
            ("subtitleLanguage", C.subtitleLanguage), ("forcedOnly", C.forcedOnly), ("trackMemory", C.trackMemory),
            ("subtitleSize", C.subtitleSize), ("subtitleBackground", C.subtitleBackground),
            ("liveTVSource", C.liveTVSource), ("iptvPlaylist", C.iptvPlaylist), ("iptvGuide", C.iptvGuide),
            ("iptvUserAgent", C.iptvUserAgent), ("iptvRefresh", C.iptvRefresh), ("artworkProbe", C.artworkProbe),
            ("refreshNow", C.refreshNow), ("framing", C.framing),
            ("skipInterval", C.skipInterval), ("hideControlsAfter", C.hideControlsAfter),
            ("showsRemainingTime", C.showsRemainingTime), ("downloadAudioLanguage", C.downloadAudioLanguage),
            ("concurrency", C.concurrency), ("wifiOnly", C.wifiOnly), ("cloudSync", C.cloudSync),
            ("libraryCopy", C.libraryCopy), ("libraryCopyStatus", C.libraryCopyStatus),
            ("libraryCopyContents", C.libraryCopyContents), ("syncNow", C.syncNow), ("deleteCopy", C.deleteCopy),
            ("cloudUnavailable", C.cloudUnavailable), ("about", C.about), ("playbackEngine", C.playbackEngine),
            ("equalizer", C.equalizer), ("equalizerMusicOnly", C.equalizerMusicOnly),
            ("equalizerProfiles", C.equalizerProfiles), ("equalizerPreamp", C.equalizerPreamp),
            ("equalizerBands", C.equalizerBands), ("equalizerAutoLevel", C.equalizerAutoLevel),
        ]
        all += MixPoints.Dial.allCases.map { ("mixDial \($0.rawValue)", C.mixDial($0)) }
        #if os(tvOS)
        all += PlayerModel.DelayRate.presets.map { ("audioDelay \($0.fps)", C.audioDelay($0)) }
        #else
        all += [("playbackEngineChoice", C.playbackEngineChoice), ("batterySaver", C.batterySaver),
                ("diagnosticLog", C.diagnosticLog)]
        #endif
        return all
    }

    func testEveryDescriptionIsAShortLineOrTwo() {
        for (key, note) in notes {
            XCTAssertFalse(note.text.isEmpty, "\(key) says nothing")
            XCTAssertLessThanOrEqual(note.text.count, 240, "\(key) has grown back into a paragraph: \(note.text)")
            XCTAssertTrue(note.text.hasSuffix("."), "\(key) doesn't end as a sentence: \(note.text)")
        }
    }

    func testNamesFitARow() {
        for (key, note) in notes {
            guard let name = note.name else { continue }
            XCTAssertFalse(name.isEmpty, key)
            XCTAssertLessThanOrEqual(name.count, 44, "\(key)'s name won't fit a phone's row: \(name)")
        }
    }

    func testPageSummariesAreOneLine() {
        for page in SettingsPage.allCases {
            XCTAssertLessThanOrEqual(page.note.count, 100, "\(page.rawValue): \(page.note)")
        }
    }

    /// The Mac's footer shows a note's first sentence, so that sentence has
    /// to stand on its own.
    func testTheFirstSentenceIsTheSummary() {
        let note = SettingNote(name: "A", text: "First thing. Second thing.")
        XCTAssertEqual(note.summary, "First thing.")
        XCTAssertEqual(SettingsCopy.theme.summary, SettingsCopy.theme.text)
    }

    /// Subtitles have a page of their own on every platform, as the Linux
    /// app has a pane: Video's line doesn't claim them.
    func testSubtitlesHaveAPageOfTheirOwn() {
        XCTAssertEqual(SettingsPage(rawValue: "subtitles"), .subtitles)
        XCTAssertEqual(SettingsPage.subtitles.title, "Subtitles")
        XCTAssertFalse(SettingsPage.video.note.localizedCaseInsensitiveContains("subtitle"))
    }

    /// One switch, one name: the phone's first page and the Apple TV's row
    /// used to call iCloud sync two different things.
    func testICloudSyncHasOneName() {
        XCTAssertEqual(SettingsCopy.cloudSync.name, "Sync settings with iCloud")
    }

    /// The Downloads page's own limit picker reads the setting's name.
    func testTheDownloadLimitIsNamedForWhatItCounts() {
        XCTAssertEqual(SettingsCopy.concurrency.name, "Downloads at once")
    }
}
