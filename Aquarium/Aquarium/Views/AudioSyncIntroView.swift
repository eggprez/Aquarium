//  The Apple TV's audio sync walkthrough, drawn. The plan (which cards, in
//  what order, when it is shown) is `AudioSyncIntro` in
//  Core/AudioSyncIntro.swift; the animations are `IntroAnimation`'s sync
//  cases, drawn in Views/IntroAnimations.swift.
//
//  Laid out like the first-run intro's screens on a television: the
//  animation across the top, a title, a few plain sentences, and the buttons
//  under them where "down" on the remote leads. Continue holds the focus on
//  every card. Menu goes back a card, and off the first one leaves Audio
//  sync altogether. Skip goes to the last card, the warning, never past it.

#if os(tvOS)
import SwiftUI

struct AudioSyncIntroView: View {
    /// The last card's button: the caller marks it seen and shows the page.
    var onDone: () -> Void

    @State private var card: AudioSyncCard = AudioSyncIntro.cards[0]
    @FocusState private var focus: Control?
    private enum Control: Hashable { case next, back, skip }

    private var index: Int { AudioSyncIntro.cards.firstIndex(of: card) ?? 0 }
    private var isLast: Bool { AudioSyncIntro.next(after: card) == nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(index + 1) of \(AudioSyncIntro.cards.count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.textDim)
                Spacer()
                if AudioSyncIntro.offersSkip(on: card) {
                    Button("Skip") { go(to: AudioSyncIntro.skipsTo) }
                        .appButtonStyle()
                        .focused($focus, equals: .skip)
                        .accessibilityIdentifier(TestID.SyncIntro.skip)
                }
            }
            .frame(height: 70)
            .frame(maxWidth: .infinity)
            .focusSection()

            VStack(alignment: .leading, spacing: 26) {
                IntroArtSlot(animation: IntroAnimation.animation(for: card),
                             anchor: TestID.SyncIntro.art(card.rawValue), height: 280)
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(TestID.SyncIntro.title)
                content
            }
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
            .testAnchor(TestID.SyncIntro.card(card.rawValue))

            Spacer(minLength: 20)

            HStack(spacing: 24) {
                if let previous = AudioSyncIntro.previous(before: card) {
                    Button("Back") { go(to: previous) }
                        .appButtonStyle()
                        .focused($focus, equals: .back)
                        .accessibilityIdentifier(TestID.SyncIntro.back)
                }
                // One button whose words change on the last card, not two:
                // swapping one for another as the card changed left the
                // remote with nothing focused.
                Button(isLast ? "Continue to Audio sync" : "Continue") {
                    if let next = AudioSyncIntro.next(after: card) { go(to: next) } else { onDone() }
                }
                .appButtonStyle(prominent: true)
                .focused($focus, equals: .next)
                .accessibilityIdentifier(isLast ? TestID.SyncIntro.start : TestID.SyncIntro.next)
            }
            .frame(maxWidth: .infinity)
            .focusSection()
        }
        .padding(.horizontal, 80)
        .padding(.bottom, 30)
        .background(Theme.background.ignoresSafeArea())
        .defaultFocus($focus, .next)
        .onAppear { focus = .next }
        // Back a card; off the first, nothing is handled here and the page
        // is popped, out of Audio sync.
        .onExitCommand(perform: AudioSyncIntro.previous(before: card).map { previous in { go(to: previous) } })
        .testAnchor(TestID.SyncIntro.root)
    }

    private func go(to next: AudioSyncCard) {
        card = next
        focus = .next
        // Again once the card is drawn: the button that had focus (Skip,
        // Back) may have just gone.
        DispatchQueue.main.async { focus = .next }
    }

    // MARK: - The cards

    private var title: String {
        switch card {
        case .why: "Picture and sound, in step"
        case .setUp: "Your iPhone, where you sit"
        case .run: "Every frame rate in turn"
        case .result: "Type in the phone's numbers"
        case .warning: "It's loud, and it flashes"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch card {
        case .why:
            say("A soundbar, a receiver or the television itself can play the sound a moment after the picture, so voices land after lips move. Each frame rate can lag by a different amount.")
            say("The Apple TV can't hear its own speakers, so your iPhone does the measuring: it watches for the flash on the screen and listens for the beep that goes with it.")
        case .setUp:
            say("On your iPhone, open Aquarium, then Settings, then Audio, then Measure Apple TV sync.")
            say("Sit where you usually watch and hold the phone there, with the whole TV in the camera's view. The code in the top corner of the screen tells the phone which frame rate is playing, so keep the Sync tab closed while it measures.")
        case .run:
            say("Press Measure every rate. The TV plays its test clip at 60, 24, 50, 25 and 30 frames a second, about ten seconds each, then closes it.")
            say("The screen may go dark for a moment each time the TV changes rate. Keep the phone still: it ticks off five beats for each rate.")
        case .result:
            say("When the run ends, the phone lists a number for each rate. Back here, press that rate's row, swipe down for the Sync tab, and set it to the phone's number.")
            say("Each rate keeps its own delay, and the player uses the one that matches what you're watching. Measure again if you change your TV or sound system.")
        case .warning:
            Label {
                Text("The test beeps once a second, and the whole screen flashes white with each beep.")
                    .foregroundStyle(Theme.textBody)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
            }
            .font(.body.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(TestID.SyncIntro.warning)
            say("Have the sound loud enough for your iPhone to hear from your seat, but not uncomfortable. Don't run the test if anyone watching is sensitive to flashing light.")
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
