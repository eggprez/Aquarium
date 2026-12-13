//  The Apple TV's audio sync walkthrough: which cards, in what order, and
//  when it is shown.
//
//  Audio sync is its own row in the Apple TV's Settings (2026-12-13). The
//  first time someone opens it on a device, five cards explain the test
//  before the sync page: why sound drifts and why the iPhone measures it,
//  where to hold the phone, what the run through every rate looks like,
//  what to do with the numbers, and last, always, that the test is loud and
//  flashes. Each card has its own animation (`IntroAnimation`, drawn in
//  Views/IntroAnimations.swift). "How it works" on the sync page shows the
//  cards again.
//
//  Seen is kept per device in the standard defaults, like the first-run
//  intro's `intro_done`: it isn't one of the synced settings, so each Apple
//  TV shows it once.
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
