//  The audio sync walkthrough, drawn. The plan (which cards, in what order,
//  when it is shown) is `AudioSyncIntro` in Core/AudioSyncIntro.swift; the
//  animations are `IntroAnimation`'s sync cases, drawn in
//  Views/IntroAnimations.swift.
//
//  Since 2026-12-13 the five cards are the iPhone's (and iPad's): they come
//  before Settings → Audio → Measure Apple TV sync the first time it opens,
//  since the phone is what the person holds through the test. The Apple TV
//  shows one card instead, `AudioSyncPhoneCard`, that sends them to the
//  phone.

import SwiftUI

#if os(iOS)
import UIKit

/// Settings → Audio → Measure Apple TV sync: the walkthrough the first time
/// it opens on this device, then the measuring page.
struct SyncMeasureEntry: View {
    @State private var showsIntro = AudioSyncIntro.shouldOffer

    var body: some View {
        if showsIntro {
            AudioSyncIntroView {
                AudioSyncIntro.markSeen()
                showsIntro = false
            }
        } else {
            SyncMeasureView(howItWorks: { showsIntro = true })
        }
    }
}

struct AudioSyncIntroView: View {
    /// The last card's button: the caller marks it seen and shows the page.
    var onDone: () -> Void

    @State private var card: AudioSyncCard = AudioSyncIntro.cards[0]

    private var index: Int { AudioSyncIntro.cards.firstIndex(of: card) ?? 0 }
    private var isLast: Bool { AudioSyncIntro.next(after: card) == nil }

    /// What to call the device in hand.
    private var device: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("\(index + 1) of \(AudioSyncIntro.cards.count)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Theme.textDim)
                        Spacer()
                        if AudioSyncIntro.offersSkip(on: card) {
                            Button("Skip") { card = AudioSyncIntro.skipsTo }
                                .appButtonStyle()
                                .accessibilityIdentifier(TestID.SyncIntro.skip)
                        }
                    }
                    .frame(minHeight: 36)
                    IntroArtSlot(animation: IntroAnimation.animation(for: card),
                                 anchor: TestID.SyncIntro.art(card.rawValue), height: 210)
                    Text(title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(TestID.SyncIntro.title)
                    content
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .testAnchor(TestID.SyncIntro.card(card.rawValue))
            }
            HStack(spacing: 12) {
                if let previous = AudioSyncIntro.previous(before: card) {
                    Button("Back") { card = previous }
                        .appButtonStyle()
                        .accessibilityIdentifier(TestID.SyncIntro.back)
                }
                Spacer()
                Button(isLast ? "Continue to Measure" : "Continue") {
                    if let next = AudioSyncIntro.next(after: card) { card = next } else { onDone() }
                }
                .appButtonStyle(prominent: true)
                .accessibilityIdentifier(isLast ? TestID.SyncIntro.start : TestID.SyncIntro.next)
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Measure Apple TV sync")
        .navigationBarTitleDisplayMode(.inline)
        .testAnchor(TestID.SyncIntro.root)
    }

    // MARK: - The cards

    private var title: String {
        switch card {
        case .why: "Picture and sound, in step"
        case .setUp: "Your \(device), where you sit"
        case .run: "One frame rate at a time"
        case .result: "Set the number on the TV"
        case .warning: "It's loud, and it flashes"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch card {
        case .why:
            say("A soundbar, a receiver or the television itself can play the sound a moment after the picture, so voices land after lips move. Each frame rate can lag by a different amount.")
            say("The Apple TV can't hear its own speakers, so this \(device) does the measuring: it watches for the flash on the screen and listens for the beep that goes with it.")
        case .setUp:
            say("On the Apple TV, open Aquarium, then Settings, then Audio sync.")
            say("Sit where you usually watch and hold this \(device) there, with the whole TV in the camera's view. The code in the top corner of the TV tells the \(device) which frame rate is playing, so keep the Sync tab closed while it measures.")
        case .run:
            say("On the Apple TV, press a frame rate's row in Audio sync and play its test clip. Then press Measure here.")
            say("Keep the \(device) still for about eight seconds while it counts five beats. The TV's screen may go dark for a moment as it switches to the clip's rate.")
        case .result:
            say("This \(device) shows one number. On the Apple TV, swipe down over the clip for the Sync tab and press + or − until it reads that number. Then press Menu and do the next rate the same way.")
            say("Each rate keeps its own delay, and the player uses the one that matches what you're watching. Measure again if you change your TV or sound system.")
        case .warning:
            Label {
                Text("The test beeps once a second, and the whole TV screen flashes white with each beep.")
                    .foregroundStyle(Theme.textBody)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
            }
            .font(.body.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(TestID.SyncIntro.warning)
            say("Have the sound loud enough for this \(device) to hear from your seat, but not uncomfortable. Don't run the test if anyone watching is sensitive to flashing light.")
        }
    }

    private func say(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Theme.textBody)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif

#if os(tvOS)
/// The Apple TV's one card before Audio sync, the first time it opens on
/// this device: the test is run from the iPhone, which has the walkthrough.
/// "Start on your iPhone" on the page shows it again. Continue holds the
/// focus; Menu leaves Audio sync without counting it as seen.
struct AudioSyncPhoneCard: View {
    var onDone: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            VStack(alignment: .leading, spacing: 26) {
                IntroArtSlot(animation: .syncSetUp, anchor: TestID.SyncIntro.phoneArt, height: 320)
                Text("Start on your iPhone")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(TestID.SyncIntro.title)
                say("Your iPhone measures how late the sound is, from where you sit, and walks you through the test. In Aquarium on your iPhone, open Settings, then Audio, then Measure Apple TV sync.")
                say("It tells you which rate's row to press here, and what to set on that clip's Sync tab.")
            }
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
            Spacer(minLength: 20)
            Button("Continue to Audio sync") { onDone() }
                .appButtonStyle(prominent: true)
                .focused($focused)
                .accessibilityIdentifier(TestID.SyncIntro.start)
                .frame(maxWidth: .infinity)
                .focusSection()
        }
        .padding(.horizontal, 80)
        .padding(.bottom, 40)
        .background(Theme.background.ignoresSafeArea())
        .defaultFocus($focused, true)
        .onAppear { focused = true }
        .testAnchor(TestID.SyncIntro.phoneCard)
    }

    private func say(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Theme.textBody)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
