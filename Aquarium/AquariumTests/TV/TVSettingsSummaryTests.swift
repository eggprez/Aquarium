//  What the Apple TV's Settings rows read: the per-rate delay rows' wording,
//  which Settings → Audio shows one rate at a time, and the Next Up window's
//  choices. The first page's rows carry no summary of their page any more
//  (only Account says who is signed in), so there is none to test here.

#if os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class TVSettingsSummaryTests: TVUnitTestCase {
    private var prefs: Preferences { Preferences.shared }
    private var saved: (adaptive: Bool, bitrate: Int?, fill: Bool, delay: Double, byRate: [String: Double],
                        downmix: Bool, subs: String, forced: Bool, source: LiveTVSource)!

    override func setUp() async throws {
        saved = (prefs.adaptiveQuality, prefs.defaultBitrate, prefs.fillScreen, prefs.audioDelay, prefs.audioDelaysByRate,
                 prefs.stereoDownmix, prefs.subtitleLanguage, prefs.forcedSubtitlesOnly, prefs.liveTVSource)
        // A kept rung unless a test says Auto.
        prefs.adaptiveQuality = false
    }

    override func tearDown() async throws {
        prefs.adaptiveQuality = saved.adaptive
        prefs.defaultBitrate = saved.bitrate
        prefs.fillScreen = saved.fill
        prefs.audioDelay = saved.delay
        prefs.audioDelaysByRate = saved.byRate
        prefs.stereoDownmix = saved.downmix
        prefs.subtitleLanguage = saved.subs
        prefs.forcedSubtitlesOnly = saved.forced
        prefs.liveTVSource = saved.source
    }

    // MARK: Audio

    func testEachRatesDelayHasItsOwnRow() {
        // Each rate is a row on the Audio page, worded as
        // `PlayerModel.audioDelayName`; one rate's delay is not another's.
        prefs.audioDelay = 0
        prefs.audioDelaysByRate = [:]
        prefs.setAudioDelay(0.08, forRate: 24)
        XCTAssertEqual(prefs.audioDelay, 0, "the 24 fps delay moved the 60 fps one")
        XCTAssertEqual(PlayerModel.audioDelayName(Int((prefs.audioDelay(forRate: 24) * 1000).rounded())), "Sound 80 ms later")
        XCTAssertEqual(PlayerModel.audioDelayName(Int((prefs.audioDelay(forRate: 25) * 1000).rounded())), "In step")
        prefs.setAudioDelay(0, forRate: 24)
        XCTAssertNil(prefs.audioDelaysByRate["24"], "a rate set back in step is forgotten, not kept as zero")
    }

    // MARK: The Next Up window's choices

    func testTheNextUpWindowReadsInWords() {
        XCTAssertEqual(Preferences.nextUpDayChoices, [0, 7, 14, 30, 90, 180, 365])
        XCTAssertEqual(Preferences.nextUpDayChoices.map(Preferences.nextUpDaysLabel),
                       ["Forever", "1 week", "2 weeks", "1 month", "3 months", "6 months", "1 year"])
    }
}
#endif
