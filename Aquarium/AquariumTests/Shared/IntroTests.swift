//  The first-run intro's plan: which screens, when it is due, what skipping
//  does, the one language of the basic path, and what the server's limits
//  change. The screens themselves are the platforms' UI tests.

import XCTest
@testable import Aquarium

@MainActor
final class IntroTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "IntroTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: - The two paths

    func testTheAdvancedPathIsTheAgreedOrder() {
        XCTAssertEqual(Intro.steps(advanced: true, downloads: true, audioSync: true),
                       [.mode, .quality, .downloads, .languages, .appearance, .liveTV, .seerr, .audioSync])
    }

    func testTheBasicPathIsTheAgreedOrder() {
        XCTAssertEqual(Intro.steps(advanced: false, downloads: true, audioSync: true),
                       [.mode, .quality, .languages, .seerr, .downloads, .audioSync])
    }

    func testADeviceWithoutDownloadsHasNoDownloadScreen() {
        XCTAssertFalse(Intro.steps(advanced: true, downloads: false).contains(.downloads))
        XCTAssertFalse(Intro.steps(advanced: false, downloads: false).contains(.downloads))
        XCTAssertEqual(Intro.steps(advanced: false, downloads: false, audioSync: true), [.mode, .quality, .languages, .seerr, .audioSync])
    }

    /// The Apple TV's audio sync is explained everywhere but on a Mac.
    func testAMacLeavesOutAudioSync() {
        XCTAssertEqual(Intro.steps(advanced: true, downloads: true, audioSync: false).last, .seerr)
        XCTAssertEqual(Intro.steps(advanced: false, downloads: true, audioSync: false).last, .downloads)
        #if os(macOS)
        XCTAssertFalse(Intro.offersAudioSync)
        #else
        XCTAssertTrue(Intro.offersAudioSync)
        #endif
    }

    func testBothPathsStartWithTheModeAndShowNoScreenTwice() {
        for advanced in [true, false] {
            let steps = Intro.steps(advanced: advanced)
            XCTAssertEqual(steps.first, .mode)
            XCTAssertEqual(Set(steps).count, steps.count, "no screen twice")
        }
    }

    // MARK: - When it is due

    func testItIsDueUntilDoneAndThenNot() {
        XCTAssertTrue(Intro.isDue(defaults))
        Intro.markDone(defaults)
        XCTAssertFalse(Intro.isDue(defaults))
    }

    func testSomeoneWithNoAccountAtFirstLaunchIsNew() {
        Intro.noteLaunch(hasAccount: false, defaults: defaults)
        XCTAssertTrue(Intro.isNewcomer(defaults))
    }

    func testSomeoneAlreadySignedInHadTheAppBefore() {
        Intro.noteLaunch(hasAccount: true, defaults: defaults)
        XCTAssertFalse(Intro.isNewcomer(defaults))
    }

    func testTheAnswerIsDecidedOnceAndKept() {
        Intro.noteLaunch(hasAccount: false, defaults: defaults)
        // Signed in by the next launch: still the new person they were.
        Intro.noteLaunch(hasAccount: true, defaults: defaults)
        XCTAssertTrue(Intro.isNewcomer(defaults))
    }

    func testSomeoneUpdatingStillGetsTheIntroOnce() {
        Intro.noteLaunch(hasAccount: true, defaults: defaults)
        XCTAssertTrue(Intro.isDue(defaults), "shown once after updating, with their settings filled in")
    }

    // MARK: - The mode

    func testANewPersonStartsOnBasicAndSomeoneUpdatingOnWhatTheyHave() {
        XCTAssertFalse(Intro.startsAdvanced(newcomer: true, current: true))
        XCTAssertTrue(Intro.startsAdvanced(newcomer: false, current: true))
        XCTAssertFalse(Intro.startsAdvanced(newcomer: false, current: false))
    }

    func testSkippingBeforeChoosingPutsANewPersonInBasic() {
        XCTAssertFalse(Intro.modeAfterSkip(newcomer: true, chose: false, current: true))
    }

    func testSkippingAfterChoosingKeepsTheChoice() {
        XCTAssertTrue(Intro.modeAfterSkip(newcomer: true, chose: true, current: true))
        XCTAssertFalse(Intro.modeAfterSkip(newcomer: true, chose: true, current: false))
    }

    func testSkippingChangesNothingForSomeoneUpdating() {
        XCTAssertTrue(Intro.modeAfterSkip(newcomer: false, chose: false, current: true))
        XCTAssertFalse(Intro.modeAfterSkip(newcomer: false, chose: false, current: false))
    }

    // MARK: - One language

    /// The menus sit beside their names on an iPhone: a long choice broke
    /// over three lines there.
    func testEveryLanguageChoiceIsShort() {
        for choice in Languages.audioChoices + Languages.subtitleChoices {
            XCTAssertLessThanOrEqual(Intro.shortName(choice).count, 14, Intro.shortName(choice))
        }
        XCTAssertEqual(Intro.shortName(("", "x")), "File default")
        XCTAssertEqual(Intro.shortName(("off", "x")), "Off")
        XCTAssertEqual(Intro.shortName(("spa", "Spanish")), "Spanish")
    }

    func testOneLanguageSetsSoundAndSubtitles() {
        let prefs = Preferences.shared
        let before = (prefs.audioLanguage, prefs.subtitleLanguage)
        defer { prefs.audioLanguage = before.0; prefs.subtitleLanguage = before.1 }

        Intro.setOneLanguage("spa", prefs: prefs)
        XCTAssertEqual(prefs.audioLanguage, "spa")
        XCTAssertEqual(Intro.oneLanguage(prefs), "spa")
        #if os(iOS)
        // No "forced only" switch on an iPhone: the forced-only choice itself.
        XCTAssertEqual(prefs.subtitleLanguage, TrackPreference.forcedOnly)
        #else
        XCTAssertEqual(prefs.subtitleLanguage, "spa")
        #endif
    }

    func testTheFilmsOwnChoiceClearsBoth() {
        let prefs = Preferences.shared
        let before = (prefs.audioLanguage, prefs.subtitleLanguage)
        defer { prefs.audioLanguage = before.0; prefs.subtitleLanguage = before.1 }

        Intro.setOneLanguage("spa", prefs: prefs)
        Intro.setOneLanguage("", prefs: prefs)
        XCTAssertEqual(prefs.audioLanguage, "")
        XCTAssertEqual(prefs.subtitleLanguage, "")
    }

    // MARK: - What the server won't convert

    func testNoConvertedDownloadsMeansOriginalDownloadQuality() {
        let prefs = Preferences.shared
        let before = prefs.downloadQuality
        defer { prefs.downloadQuality = before }

        prefs.downloadQuality = DownloadQualities.all[3].label
        var rights = TranscodeRights.all
        rights.video = false
        Intro.apply(rights, prefs: prefs)
        XCTAssertEqual(prefs.downloadQuality, DownloadQualities.all[0].label)
    }

    func testAnAbleServerChangesNothing() {
        let prefs = Preferences.shared
        let before = (prefs.downloadQuality, prefs.adaptiveQuality)
        defer { prefs.downloadQuality = before.0; prefs.adaptiveQuality = before.1 }

        prefs.downloadQuality = DownloadQualities.all[3].label
        Intro.apply(.all, prefs: prefs)
        XCTAssertEqual(prefs.downloadQuality, DownloadQualities.all[3].label)
        XCTAssertEqual(prefs.adaptiveQuality, before.1)
    }

    #if !os(macOS)
    func testNoVideoConversionTurnsAutoOffInAdvancedMode() {
        let prefs = Preferences.shared
        let before = (prefs.advancedMode, prefs.adaptiveQuality, prefs.defaultBitrate, prefs.downloadQuality)
        defer {
            prefs.advancedMode = before.0
            prefs.adaptiveQuality = before.1
            prefs.defaultBitrate = before.2
            prefs.downloadQuality = before.3
        }

        prefs.advancedMode = true
        prefs.adaptiveQuality = true
        var rights = TranscodeRights.all
        rights.video = false
        Intro.apply(rights, prefs: prefs)
        XCTAssertFalse(prefs.adaptiveQuality)
        XCTAssertNil(prefs.defaultBitrate, "Original")
    }
    #endif
}
