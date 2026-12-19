//  Which way round the phone is allowed to be.
//
//  Every screen in this app is a column you scroll down — a grid of posters, a
//  list of episodes, a page of settings — and a phone held sideways shows less
//  of all of them, with the tab bar eating what is left. So the shell is
//  portrait and stays portrait.
//
//  Two things are genuinely wider than they are tall and ask for the turn: the
//  TV guide, which is hours across as well as channels down, and the player,
//  which is what a phone gets turned sideways *for*. Each says so for itself
//  with `allowsLandscape()`, and the lock goes back on when it leaves.
//
//  iPad and Mac are untouched: a window that is already landscape has nothing
//  to be locked out of.

import SwiftUI

#if os(iOS)
import os
import UIKit

@MainActor
final class OrientationLock {
    static let shared = OrientationLock()

    /// How many screens on show right now want the turn. A count rather than a
    /// flag because they nest: opening a channel from the guide puts the
    /// player on top of it, and the player closing must not take the guide's
    /// permission away with it.
    private var wanting = 0

    /// The mask UIKit was last actually asked for, and whether a request is
    /// already queued. Both exist for the same reason — see `scheduleApply`.
    private var lastRequested: UIInterfaceOrientationMask?
    private var pendingApply: Task<Void, Never>?
    /// Whether the queued request came from a screen asking for the turn
    /// (or giving it back) rather than from the hinge — see `apply`.
    private var pendingTurn = false
    /// Waiting for a scene to become active — see `apply`.
    private var activationObserver: NSObjectProtocol?

    private init() {}

    /// What UIKit is told when it asks the delegate. A phone is portrait unless
    /// something on screen has asked otherwise; anything larger was never
    /// locked.
    ///
    /// A foldable is asked about its hinge rather than its pose, and the
    /// difference matters: the tent — part-open, stood on its edges — is
    /// recognised by the front screen being landscape, and the front screen
    /// can only be landscape if landscape was allowed first. So any part-open
    /// hinge frees the phone to turn, and the pose follows the turn.
    ///
    /// What this mask is to each of a foldable's screens is Apple's rule, not
    /// this app's ("Prepare your app for iPhone Duo"): the outer display
    /// "behaves like any other iPhone" and honours it; the inner display
    /// "doesn't honor your supported interface orientations" and turns as
    /// the system pleases. So fully open the answer is a formality, and the
    /// app must not try to steer the inner display by other means either —
    /// see `apply`.
    var mask: UIInterfaceOrientationMask {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return .all }
        // Upright as well as sideways, even for a wide film: the player used
        // to hold a wide picture to landscape, and a phone in bed or on a
        // stand wants it upright between the bars, with the controls against
        // the picture (`PlayerChrome.letterbox`).
        //
        // The inner screen turns every way, upside down included, as an iPad
        // does; the front screen never upside down, as no phone does. Told by
        // the screen rather than the hinge, which has not spoken yet when the
        // app is launched open: it reports only once the root view is up, and
        // UIKit asks this while it is still making the window. "Portrait"
        // then put a portrait window on an inner screen held sideways —
        // black, or stuck upright until the app was left and come back to.
        if Self.innerDisplayIsOn { return .all }
        switch FoldState.shared.effectiveHinge {
        case .fullyOpen, .partiallyOpen:
            return .allButUpsideDown
        case .closed, nil:
            guard wanting > 0 else { return .portrait }
            return .allButUpsideDown
        }
    }

    /// Whether the app's screen is a foldable's inner one, told by its size
    /// alone: no phone screen held upright is anywhere near 600 points across
    /// (the largest is about 440), and the inner screen is 669. See `mask`.
    private static var innerDisplayIsOn: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let screen = (OneWindow.shared.scene ?? scenes.first)?.screen else { return false }
        return min(screen.bounds.width, screen.bounds.height) >= 600
    }

    /// The hinge has moved between closed, part-open and open — or Settings ›
    /// Layout has said it did (`DevicePoseProvider`). The last answer may now
    /// be stale — a change of display is a change of what the mask means —
    /// so it is forgotten and UIKit is asked again, deferred like every other
    /// request here: a fold is a burst of hinge and trait changes and one
    /// update at the end of it is what is wanted.
    ///
    /// Asked again, not turned: the display that is on decides which way the
    /// app faces as the phone opens, and the orientation it carries across
    /// the fold is the one the person was already holding. The app used to
    /// request a geometry update on every hinge change, and for a while the
    /// orientation the device sensor reported — which on a foldable is
    /// relative to the body, not the screen, and is on Apple's list of
    /// things not to read. Opened, the inner display came up turned the
    /// wrong way and then could not be turned back. Later it requested only
    /// portrait, only on closing, and that was enough to do the same thing
    /// the next time the phone opened. See `apply`.
    func hingeChanged() {
        lastRequested = nil
        scheduleApply(turn: false)
    }

    /// The window has been laid out again — perhaps on the other display.
    ///
    /// The hinge speaks before the window moves: closing, it says "closed"
    /// while the app is still on the inner screen, and how long the move
    /// then takes is anybody's guess. When the answer to the hinge went out
    /// first it was worked out for the inner screen — every orientation —
    /// and nothing asked again once the front screen was on: a phone closed
    /// while held sideways kept a sideways front screen under a portrait
    /// lock. So whenever the layout settles the mask is compared with the
    /// one last told, and told again if the display under it has changed.
    func screenResolved() {
        guard lastRequested != nil, pendingApply == nil, mask != lastRequested else { return }
        scheduleApply(turn: false)
    }

    func allowLandscape() {
        wanting += 1
        scheduleApply(turn: true)
    }

    func releaseLandscape() {
        wanting = max(0, wanting - 1)
        scheduleApply(turn: true)
    }

    /// Tell UIKit what the count now means — but not this instant.
    ///
    /// A view holding the permission can be torn down and rebuilt *by the
    /// rotation itself*: the layout changes, SwiftUI rebuilds that part of the
    /// tree, and the guide's `onDisappear` and `onAppear` arrive one after the
    /// other in the middle of the turn. Applied immediately, the disappear half
    /// asked UIKit for portrait while the phone was halfway into landscape —
    /// which is the rotation that starts, snaps back, and leaves the screen
    /// stuck showing a layout for an orientation it is no longer in. Deferred,
    /// the pair cancels out and UIKit is never told anything happened.
    ///
    /// The delay is also why `lastRequested` is worth keeping: with the count
    /// settling back to where it started there is nothing to ask for, and a
    /// redundant `requestGeometryUpdate` mid-rotation is exactly the disruption
    /// this is avoiding.
    private func scheduleApply(turn: Bool) {
        pendingApply?.cancel()
        pendingTurn = pendingTurn || turn
        pendingApply = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            self.pendingApply = nil
            let turn = self.pendingTurn
            self.pendingTurn = false
            self.apply(turn: turn)
        }
    }

    /// Two things happen here, and on a foldable only the first is the hinge's.
    ///
    /// The first is telling UIKit to ask the delegate again, which is what
    /// puts a narrower mask into effect: a front screen that is sideways when
    /// the answer becomes "portrait" turns upright on that call alone.
    ///
    /// The second is a geometry request, made only when something on screen
    /// asked for the turn or gave it back (`turn`). On an ordinary phone it
    /// is what brings the player's landscape back upright when the player
    /// closes. A hinge change never makes one, opening or closing: the outer
    /// display honours the mask and turns itself, and the inner display
    /// honours neither the mask nor a request ("The current windowing mode
    /// does not allow for programmatic changes to interface orientation").
    ///
    /// That refusal is why a request must never name portrait on a
    /// foldable. A geometry request is a preference the scene *keeps*, and
    /// it goes with the window to the inner display — where it is obeyed
    /// though no new one will be heard. Closing the phone used to request
    /// portrait as the lock went back on; opened again, the inner screen
    /// came up upright and stayed there however the phone was turned, with
    /// nothing the app could do about it until it was launched afresh.
    /// (Whether that request went out was a race with the window's move to
    /// the front screen — see `screenResolved` — which is why it came and
    /// went.) So on a foldable the request is for every orientation: the
    /// mask does the narrowing on the front screen, and what the scene is
    /// left remembering is "any", which is also what replaces a narrower
    /// preference left by anything else.
    private func apply(turn: Bool) {
        let wanted = mask
        guard wanted != lastRequested else { return }
        // Active first; an inactive one (a notification pulled down, the
        // app switcher half-open) will do. With neither — the request came
        // while the app was in the background — it waits for a scene to come
        // back rather than being dropped, which left the phone in whatever
        // orientation it had until something else asked.
        // The app's own window alone: with a second one open the request
        // went to whichever came first.
        let scenes = OneWindow.shared.scene.map { [$0] }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
        else {
            applyWhenActive(turn: turn)
            return
        }
        lastRequested = wanted
        let asked: UIInterfaceOrientationMask = FoldState.shared.isFoldable ? .all : wanted
        FoldState.log.notice("orientation mask=\(wanted.rawValue) request=\(turn ? Int(asked.rawValue) : 0) turn=\(turn) now=\(scene.effectiveGeometry.interfaceOrientation.rawValue) bounds=\(scene.coordinateSpace.bounds.width, format: .fixed(precision: 0))×\(scene.coordinateSpace.bounds.height, format: .fixed(precision: 0)) hinge=\(String(describing: FoldState.shared.effectiveHinge), privacy: .public)")
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        guard turn else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: asked)) { error in
            FoldState.log.notice("orientation request refused: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Try again the next time a scene is activated. Once: the observer goes
    /// as soon as it fires.
    private func applyWhenActive(turn: Bool) {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: UIScene.didActivateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                let lock = OrientationLock.shared
                if let observer = lock.activationObserver {
                    NotificationCenter.default.removeObserver(observer)
                    lock.activationObserver = nil
                }
                lock.apply(turn: turn)
            }
        }
    }
}

/// Holds the phone's permission to turn sideways for as long as the view it is
/// attached to is on screen.
///
/// The flag is not belt and braces: a tab bar sends `onAppear` again when you
/// come back to a tab it never told to disappear, and a permission taken twice
/// and given back once is a phone that stays free to rotate for the rest of the
/// session. One view, one hold.
private struct AllowsLandscape: ViewModifier {
    @State private var holding = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !holding else { return }
                holding = true
                OrientationLock.shared.allowLandscape()
            }
            .onDisappear {
                guard holding else { return }
                holding = false
                OrientationLock.shared.releaseLandscape()
            }
    }
}
#endif

extension View {
    /// Marks a screen that is worth turning the phone for. Nothing anywhere
    /// else — see `OrientationLock`.
    @ViewBuilder
    func allowsLandscape() -> some View {
        #if os(iOS)
        modifier(AllowsLandscape())
        #else
        self
        #endif
    }
}
