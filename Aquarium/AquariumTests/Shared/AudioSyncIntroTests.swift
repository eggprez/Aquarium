//  The audio sync walkthrough's plan (Core/AudioSyncIntro.swift):
//  the cards and their order, the warning always last, Skip never past it,
//  and the walkthrough due once per device until it has been finished. The
//  cards themselves are `PhoneSyncIntroTests` (iPhone UI tests); the Apple
//  TV's one card is `TVSyncIntroTests`.

import XCTest
@testable import Aquarium

final class AudioSyncIntroTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "AudioSyncIntroTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: - The cards

    func testFiveCardsInTheAgreedOrder() {
        XCTAssertEqual(AudioSyncIntro.cards, [.why, .setUp, .run, .result, .warning])
        XCTAssertEqual(Set(AudioSyncIntro.cards), Set(AudioSyncCard.allCases), "a card is left out")
    }

    func testTheWarningIsAlwaysLast() {
        XCTAssertEqual(AudioSyncIntro.cards.last, .warning)
        XCTAssertNil(AudioSyncIntro.next(after: .warning))
    }

    func testNextAndPreviousWalkTheCardsBothWays() {
        var walked: [AudioSyncCard] = [AudioSyncIntro.cards[0]]
        while let next = AudioSyncIntro.next(after: walked.last!) { walked.append(next) }
        XCTAssertEqual(walked, AudioSyncIntro.cards)
        var back: [AudioSyncCard] = [.warning]
        while let previous = AudioSyncIntro.previous(before: back.last!) { back.append(previous) }
        XCTAssertEqual(back, AudioSyncIntro.cards.reversed())
        XCTAssertNil(AudioSyncIntro.previous(before: .why), "Menu on the first card leaves, it doesn't go back")
    }

    func testSkipGoesToTheWarningNeverPastIt() {
        XCTAssertEqual(AudioSyncIntro.skipsTo, .warning)
        for card in AudioSyncIntro.cards {
            XCTAssertEqual(AudioSyncIntro.offersSkip(on: card), card != .warning, "\(card)")
        }
    }

    func testEveryCardHasAnAnimationOfItsOwn() {
        let animations = AudioSyncIntro.cards.map(IntroAnimation.animation(for:))
        XCTAssertEqual(animations, [.syncWhy, .syncSetUp, .syncRun, .syncResult, .syncWarning])
        XCTAssertEqual(Set(animations).count, animations.count)
    }

    // MARK: - Once per device

    func testItIsDueUntilSeenAndThenNot() {
        XCTAssertTrue(AudioSyncIntro.isDue(defaults), "due the first time")
        XCTAssertTrue(AudioSyncIntro.isDue(defaults), "opening it doesn't count as seeing it")
        AudioSyncIntro.markSeen(defaults)
        XCTAssertFalse(AudioSyncIntro.isDue(defaults))
        XCTAssertFalse(UserDefaults(suiteName: suite)!.object(forKey: AudioSyncIntro.seenKey) == nil, "kept")
    }

    func testItIsKeptApartFromTheFirstRunIntro() {
        Intro.markDone(defaults)
        XCTAssertTrue(AudioSyncIntro.isDue(defaults), "finishing setup doesn't count as the sync walkthrough")
        XCTAssertNotEqual(AudioSyncIntro.seenKey, Intro.doneKey)
    }

    func testItIsNotOneOfTheSyncedSettings() {
        // Kept per device: an iCloud-synced key would hide it on a second TV.
        XCTAssertFalse(CloudSync.syncedKeys.contains(AudioSyncIntro.seenKey))
    }
}
