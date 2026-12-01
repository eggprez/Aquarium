//  How the picture is touched. The only file of the chrome that is about
//  fingers:
//
//  - a tap toggles the controls;
//  - a double-tap on the left or right skips, with a ripple and a running
//    total (the Apple TV's `skipTotal`, now shared);
//  - a pinch out fills the screen and a pinch in fits it;
//  - a long press holds 2× and lets go to the speed before it.
//
//  The drag along the timeline is the timeline's own — see `PlayerTimeline`.
//  Everything here is a SwiftUI gesture, so the same layer serves a pointer
//  on a Mac, where a double-click on the picture is full screen (QuickTime
//  Player's) rather than a skip; only that is platform-split. The scroll wheel is `PlayerPointer`'s.

#if !os(tvOS)

import OSLog
import SwiftUI

struct PlayerGestureLayer: View {
    @Environment(PlayerModel.self) private var player
    @Environment(Preferences.self) private var prefs
    @Environment(\.devicePose) private var pose
    @Environment(\.scenePhase) private var scenePhase

    let chrome: PlayerChromeState
    let compact: Bool
    let onTap: () -> Void
    /// A double-tap: forward on the right half, back on the left.
    let onSkip: (_ forward: Bool) -> Void

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                // The double-tap first: declared before the single, SwiftUI
                // holds the single back until a second tap has had its chance.
                .onTapGesture(count: 2, coordinateSpace: .local) { location in
                    #if os(macOS)
                    _ = location
                    PlayerMacState.shared.toggleFullScreen()
                    #else
                    guard !player.isLive else { return }
                    // Where the controls live, a second quick tap is someone
                    // reaching for one that isn't up yet, not a seek.
                    let band: CGFloat = compact ? 80 : 110
                    guard location.y > band, location.y < geo.size.height - band else {
                        onTap()
                        return
                    }
                    onSkip(location.x > geo.size.width / 2)
                    #endif
                }
                .onTapGesture { onTap() }
                .simultaneousGesture(hold, including: holdAllowed ? .all : .subviews)
                .simultaneousGesture(pinch)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        // A hold ends when the finger lifts — or when the touch is taken away
        // before it can: the phone folding under the finger, the app leaving
        // the front, this layer going. SwiftUI says nothing when a touch is
        // cancelled, so 2× and its badge used to outlast all of those until
        // the next hold.
        .onChange(of: pose) { _, _ in endHold("pose changed") }
        .onChange(of: scenePhase) { _, phase in if phase != .active { endHold("scene inactive") } }
        .onChange(of: holdAllowed) { _, allowed in if !allowed { endHold("hold not allowed") } }
        .onDisappear { endHold("layer gone") }
        // A speed set from the More card under a stuck hold: the hold is
        // over, and the badge goes with it rather than waiting for the next.
        .onChange(of: player.speed) { _, speed in
            if chrome.holdingDoubleSpeed, speed != 2 { chrome.holdingDoubleSpeed = false }
        }
    }

    // MARK: Hold for 2×

    private var holdAllowed: Bool { !player.isLive && player.isActive }

    /// The press, then a drag of no distance that lasts until the finger
    /// lifts: the lift is the end of the sequence.
    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.45, maximumDistance: 24)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                if case .second(true, _) = value, !chrome.holdingDoubleSpeed {
                    chrome.speedBeforeHold = player.speed
                    chrome.holdingDoubleSpeed = true
                    player.speed = 2
                    if player.isPaused { player.resume() }
                    PlayerModel.log.debug("hold 2× begins at \(player.position, format: .fixed(precision: 1))")
                }
            }
            .onEnded { _ in endHold("lifted") }
    }

    /// `why` is for the log: the lift, or what took the touch away.
    private func endHold(_ why: String) {
        guard chrome.holdingDoubleSpeed else { return }
        chrome.holdingDoubleSpeed = false
        player.speed = chrome.speedBeforeHold
        PlayerModel.log.debug("hold 2× ends (\(why, privacy: .public)) at \(player.position, format: .fixed(precision: 1))")
    }

    // MARK: Pinch

    private var pinch: some Gesture {
        MagnifyGesture().onEnded { value in
            let fill: Bool
            if value.magnification > 1.15 { fill = true } else if value.magnification < 0.87 { fill = false } else { return }
            guard fill != prefs.fillScreen else { return }
            prefs.fillScreen = fill
            player.applyFraming()
        }
    }
}

#endif
