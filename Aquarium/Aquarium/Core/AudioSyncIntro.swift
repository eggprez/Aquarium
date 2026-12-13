//  The audio sync walkthrough: which cards, in what order, and when it is
//  shown.
//
//  The five cards are the iPhone's and iPad's (2026-12-13): the first time
//  someone opens Settings → Audio → Measure Apple TV sync on a device, they
//  explain the test before the measuring page: why sound drifts and why the
//  phone measures it, where to hold it, measuring one rate at a time, what
//  to do with the number, and last, always, that the test is loud
//  and flashes. Each card has its own animation (`IntroAnimation`, drawn in
//  Views/IntroAnimations.swift). "How it works" on that page shows them again.
//
//  The Apple TV's own Audio sync page shows one card the first time instead,
//  sending the person to their iPhone; "Start on your iPhone" there shows it
//  again. Both use the same key on their own device.
//
//  Seen is kept per device in the standard defaults, like the first-run
//  intro's `intro_done`: it isn't one of the synced settings, so each device
//  shows it once.
//
//  This file is the plan and the bookkeeping; Views/AudioSyncIntroView.swift
//  draws it.

import Foundation

enum AudioSyncCard: String, CaseIterable, Identifiable, Sendable {
    case why, setUp, run, result, warning

    var id: String { rawValue }
}

enum AudioSyncIntro {
    /// Set once the walkthrough has been finished on this device.
    static let seenKey = "audio_sync_intro_seen"

    /// The cards, in order. The warning is always last, so nobody reaches
    /// the test from the walkthrough without reading it.
    static let cards: [AudioSyncCard] = [.why, .setUp, .run, .result, .warning]

    /// Whether the walkthrough still has to be shown on this device.
    static func isDue(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: seenKey)
    }

    static func markSeen(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seenKey)
    }

    /// Whether to show the walkthrough on opening Audio sync now. A UI test
    /// launch never gets it unless it asks (`TestLaunch.syncIntro`), so
    /// every other test goes straight to the sync page.
    static var shouldOffer: Bool {
        #if DEBUG
        if TestRuntime.isUITest { return TestLaunch.bool(TestLaunch.syncIntro) == true && isDue() }
        #endif
        return isDue()
    }

    static func next(after card: AudioSyncCard) -> AudioSyncCard? {
        guard let i = cards.firstIndex(of: card), i + 1 < cards.count else { return nil }
        return cards[i + 1]
    }

    static func previous(before card: AudioSyncCard) -> AudioSyncCard? {
        guard let i = cards.firstIndex(of: card), i > 0 else { return nil }
        return cards[i - 1]
    }

    /// Where Skip goes: to the warning, never past it.
    static let skipsTo: AudioSyncCard = .warning

    /// Whether a card offers Skip: every one but the warning itself.
    static func offersSkip(on card: AudioSyncCard) -> Bool { card != .warning }
}
