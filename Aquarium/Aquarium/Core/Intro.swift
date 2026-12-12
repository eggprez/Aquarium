//  The first-run intro: what it asks, in what order, and when it is shown.
//
//  After sign-in, once per device, a person picks basic or advanced and is
//  walked through the few things worth setting at the start. The two paths
//  are the 2026-12-12 design:
//
//    advanced  mode → streaming quality → downloads → languages → appearance
//              → Live TV → Seerr → Apple TV audio sync
//    basic     mode → streaming quality (explained, the default shown)
//              → one language → Seerr → downloads explained
//              → Apple TV audio sync
//
//  An Apple TV has no downloads, so it has neither download step, and a Mac
//  leaves out the Apple TV's audio sync. Someone
//  who already had the app sees the same intro once after updating, with
//  what they have set filled in; for them skipping changes nothing. A new
//  person who skips before choosing starts in basic. The mode is this
//  device's own, so each device asks once. Settings can open it again.
//
//  This file is the plan and the bookkeeping; `IntroView` draws it.

import Foundation

enum IntroStep: String, CaseIterable, Identifiable, Sendable {
    case mode, quality, downloads, languages, appearance, liveTV, seerr, audioSync

    var id: String { rawValue }
}

enum Intro {
    /// Set once the intro has been finished or skipped on this device.
    static let doneKey = "intro_done"
    /// Whether the person was new to the app when this build first ran:
    /// decided once, at the first launch that knows about the intro.
    static let newcomerKey = "intro_newcomer"

    /// Whether this platform downloads at all.
    static var offersDownloads: Bool {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }

    /// Whether the Apple TV's audio sync is explained here. Not on a Mac
    /// (2026-12-12).
    static var offersAudioSync: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// The screens, in order, for a mode.
    static func steps(advanced: Bool, downloads: Bool = offersDownloads, audioSync: Bool = offersAudioSync) -> [IntroStep] {
        let all: [IntroStep] = advanced
            ? [.mode, .quality, .downloads, .languages, .appearance, .liveTV, .seerr, .audioSync]
            : [.mode, .quality, .languages, .seerr, .downloads, .audioSync]
        return all.filter { (downloads || $0 != .downloads) && (audioSync || $0 != .audioSync) }
    }

    /// Called at launch, before anything can sign in: someone with an
    /// account already on the device has had the app before, and anyone
    /// else is new. Kept, so a later sign-out doesn't change the answer.
    static func noteLaunch(hasAccount: Bool, defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: newcomerKey) == nil else { return }
        defaults.set(!hasAccount, forKey: newcomerKey)
    }

    static func isNewcomer(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: newcomerKey) == nil ? true : defaults.bool(forKey: newcomerKey)
    }

    /// Whether the intro still has to be shown on this device.
    static func isDue(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: doneKey)
    }

    static func markDone(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: doneKey)
    }

    /// Whether to put the intro up now, signed in. A UI test launch never
    /// gets it unless it asks (`TestLaunch.intro`), so every other test
    /// still opens on Home.
    static var shouldOffer: Bool {
        #if DEBUG
        if TestRuntime.isUITest { return TestLaunch.bool(TestLaunch.intro) == true && isDue() }
        #endif
        return isDue()
    }

    /// `isNewcomer`, or what a UI test said to pretend (`TestLaunch.introReturning`).
    static var isNewcomerNow: Bool {
        #if DEBUG
        if TestRuntime.isUITest, TestLaunch.bool(TestLaunch.introReturning) == true { return false }
        #endif
        return isNewcomer()
    }

    /// The mode the first screen starts on: basic for a new person, and
    /// whatever they are in for someone who had the app already.
    static func startsAdvanced(newcomer: Bool, current: Bool) -> Bool {
        newcomer ? false : current
    }

    /// What skipping does to the mode. Before a choice was made a new person
    /// lands in basic; after one, or for someone updating, nothing changes.
    static func modeAfterSkip(newcomer: Bool, chose: Bool, current: Bool) -> Bool {
        newcomer && !chose ? false : current
    }

    /// A language choice in a word or two, for the intro's narrow menus.
    /// Settings has the room to spell the first few out.
    static func shortName(_ choice: (code: String, name: String)) -> String {
        switch choice.code {
        case "": "File default"
        case "off": "Off"
        case TrackPreference.forcedOnly: "Forced only"
        default: choice.name
        }
    }

    // MARK: - The one language of the basic path

    /// The subtitle setting that goes with one chosen language: subtitles in
    /// it only where they are needed (signs and foreign lines) when the sound
    /// is already in it, and in full when it is not. A Mac and an Apple TV
    /// get that from the language plus "forced only", which basic mode holds
    /// on; an iPhone and an iPad have no such switch, so they use the
    /// forced-only choice itself.
    static func subtitleLanguage(forOneLanguage code: String) -> String {
        guard !code.isEmpty else { return "" }
        #if os(iOS)
        return TrackPreference.forcedOnly
        #else
        return code
        #endif
    }

    /// The one language the basic path shows as chosen: the audio language.
    @MainActor
    static func oneLanguage(_ prefs: Preferences) -> String { prefs.audioLanguage }

    /// Set the sound, the subtitles and the sound of downloads from one
    /// language. "" is the file's own choice for all three.
    @MainActor
    static func setOneLanguage(_ code: String, prefs: Preferences) {
        prefs.audioLanguage = code
        prefs.subtitleLanguage = subtitleLanguage(forOneLanguage: code)
        // Downloads follow playback: basic mode holds that already.
    }

    // MARK: - What the server won't convert

    /// Bring the settings in line with what the server lets the account
    /// convert: no Auto and no smaller stream when it won't convert video,
    /// and downloads at their original quality. In basic mode streaming
    /// quality is held at Auto and left there (the server just plays the
    /// original); the screen says so.
    @MainActor
    static func apply(_ rights: TranscodeRights, prefs: Preferences) {
        if !rights.convertedDownloads, prefs.downloadQuality != DownloadQualities.all[0].label {
            prefs.downloadQuality = DownloadQualities.all[0].label
        }
        #if !os(macOS)
        if !rights.streamingQualityChoices, prefs.advancedMode, prefs.adaptiveQuality {
            prefs.adaptiveQuality = false
            prefs.defaultBitrate = nil
        }
        #endif
    }
}
