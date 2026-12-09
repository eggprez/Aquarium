//  The launch splash (Views/LaunchSplash.swift): who gets it, how long it
//  takes, and that the pictures and colour it draws are in the app.

import XCTest
import SwiftUI
@testable import Aquarium

@MainActor
final class LaunchSplashTests: XCTestCase {
    func testAnOrdinaryLaunchPlaysIt() {
        XCTAssertTrue(LaunchSplash.shouldPlay(isMac: false, isUITest: false, forced: false, alreadyPlayed: false))
    }

    func testOnlyOncePerProcess() {
        XCTAssertFalse(LaunchSplash.shouldPlay(isMac: false, isUITest: false, forced: false, alreadyPlayed: true))
        XCTAssertFalse(LaunchSplash.shouldPlay(isMac: false, isUITest: true, forced: true, alreadyPlayed: true))
    }

    func testNeverOnAMac() {
        XCTAssertFalse(LaunchSplash.shouldPlay(isMac: true, isUITest: false, forced: false, alreadyPlayed: false))
        XCTAssertFalse(LaunchSplash.shouldPlay(isMac: true, isUITest: true, forced: true, alreadyPlayed: false))
    }

    func testUITestsSkipItUnlessTheyAsk() {
        XCTAssertFalse(LaunchSplash.shouldPlay(isMac: false, isUITest: true, forced: false, alreadyPlayed: false))
        XCTAssertTrue(LaunchSplash.shouldPlay(isMac: false, isUITest: true, forced: true, alreadyPlayed: false))
    }

    /// Unhurried but still short: the app is loading underneath, and a tap
    /// ends it sooner.
    func testItIsShortAndInOrder() {
        typealias T = LaunchSplash.Timing
        XCTAssertLessThanOrEqual(T.total, 2.5)
        XCTAssertLessThan(T.wordmarkAt, T.exitAt)
        XCTAssertLessThan(T.iconIn, T.exitAt)
        XCTAssertLessThanOrEqual(T.reducedHold + T.reducedFade, T.total)
        // The still wait before it moves is short: it is the launch screen
        // held a moment longer, not a pause anyone should notice.
        XCTAssertLessThanOrEqual(T.steadyWaitMax, 0.6)
        XCTAssertLessThanOrEqual(T.total + T.steadyWaitMax, 3.1)
    }

    // MARK: Smoothness

    /// It starts moving only after a run of frames on time; a late frame
    /// starts the count again.
    func testItWaitsForSteadyFrames() {
        let interval = 1.0 / 60
        var s = FrameSteadiness()
        XCTAssertFalse(s.frame(gap: interval, interval: interval))
        XCTAssertFalse(s.frame(gap: interval, interval: interval))
        XCTAssertFalse(s.frame(gap: interval * 4, interval: interval), "a hitch resets the run")
        XCTAssertFalse(s.frame(gap: interval, interval: interval))
        XCTAssertFalse(s.frame(gap: interval * 1.2, interval: interval))
        XCTAssertTrue(s.frame(gap: interval, interval: interval))
    }

    /// The tally the launch log gets: missed frames counted from the gaps.
    func testTheFrameTallyCountsDroppedFrames() {
        let interval = 1.0 / 60
        var t = FrameTally()
        t.frame(gap: interval, interval: interval)
        t.frame(gap: interval * 3, interval: interval)   // two missed
        t.frame(gap: interval * 1.3, interval: interval) // late, none missed
        XCTAssertEqual(t.frames, 3)
        XCTAssertEqual(t.dropped, 2)
        XCTAssertEqual(t.worstGap, interval * 3, accuracy: 1e-9)
        XCTAssertEqual(t.summary, "3 frames, 2 dropped, longest gap 50 ms")
    }

    /// The work queued for after the first frame waits while the splash
    /// holds it, and runs once it lets go: that work running during the
    /// icon's rise is what made the opening stutter.
    func testDeferredWorkWaitsForTheSplash() async throws {
        // The test host's own launch may still be holding; let that pass.
        let deadline = Date().addingTimeInterval(8)
        while Launch.isHoldingDeferredWork, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(Launch.isHoldingDeferredWork)

        Launch.holdDeferredWork(upTo: .seconds(10))
        var ran = false
        Launch.afterFirstFrame { ran = true }
        // Long enough for the first-frame fallback and its 100 ms step.
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(ran, "ran while held")

        Launch.releaseDeferredWork()
        let after = Date().addingTimeInterval(3)
        while !ran, Date() < after { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(ran, "never ran once released")
    }

    /// Calm, not darting: every fish keeps to a slow walk the whole time,
    /// sideways and up and down.
    func testTheFishSwimSlowly() {
        for fish in SplashFish.school {
            var t = 0.0
            var last = fish.pose(at: 0)
            while t < LaunchSplash.Timing.total {
                t += 0.05
                let now = fish.pose(at: t)
                let speed = hypot(now.x - last.x, now.y - last.y) / 0.05
                XCTAssertLessThan(speed, 0.6, "fish \(fish.id) at \(t) s")
                last = now
            }
        }
    }

    /// Swimming round the icon, not across the screen and away: every fish
    /// is still near the icon when the splash ends.
    func testTheFishStayRoundTheIcon() {
        for fish in SplashFish.school {
            let end = fish.pose(at: LaunchSplash.Timing.total)
            XCTAssertLessThan(abs(end.x), 1.6, "fish \(fish.id) wandered off")
            XCTAssertLessThan(abs(end.y), 1.6, "fish \(fish.id) wandered off")
        }
    }

    /// Both ways round, and nose up or down only gently.
    func testTheSchoolSwimsBothWaysAndLevel() {
        XCTAssertTrue(SplashFish.school.contains { $0.facesLeft })
        XCTAssertTrue(SplashFish.school.contains { !$0.facesLeft })
        for fish in SplashFish.school {
            for t in stride(from: 0.0, through: LaunchSplash.Timing.total, by: 0.05) {
                XCTAssertLessThan(abs(fish.pose(at: t).tilt), .pi / 12, "fish \(fish.id) tipped over at \(t) s")
            }
        }
    }

    /// Each fish flows along one curve: it never turns back up or down and its
    /// nose never swings the other way, which read as a glitch when the fish
    /// rode waves (2026-12-08).
    func testTheFishFlowWithoutTurningBack() {
        for fish in SplashFish.school {
            var last = fish.pose(at: 0)
            var climbing: Bool?
            var tipSign = last.tilt.sign
            for t in stride(from: 0.02, through: LaunchSplash.Timing.total, by: 0.02) {
                let now = fish.pose(at: t)
                let dy = now.y - last.y
                if abs(dy) > 1e-6 {
                    if let c = climbing { XCTAssertEqual(c, dy < 0, "fish \(fish.id) turned back at \(t) s") }
                    climbing = dy < 0
                }
                XCTAssertEqual(now.tilt.sign, tipSign, "fish \(fish.id) swung its nose the other way at \(t) s")
                tipSign = now.tilt.sign
                XCTAssertLessThan(abs(now.tilt - last.tilt), 0.01, "fish \(fish.id) jerked at \(t) s")
                last = now
            }
        }
    }

    /// Some in front of the icon and some behind, or it reads as stickers.
    func testTheSchoolSwimsOnBothSidesOfTheIcon() {
        XCTAssertTrue(SplashFish.school.contains { $0.layer == .front })
        XCTAssertTrue(SplashFish.school.contains { $0.layer == .behind })
        XCTAssertEqual(Set(SplashFish.school.map(\.id)).count, SplashFish.school.count)
    }

    /// An earlier fish animation put a NaN position into layout and crashed
    /// the app on launch. Render the splash with its fish swimming and let it
    /// lay out a few frames; and no pose is ever NaN.
    func testTheSwimmingSplashLaysOutWithoutCrashing() throws {
        for fish in SplashFish.school {
            for t in [0.0, 0.001, 1.0, LaunchSplash.Timing.total] {
                let p = fish.pose(at: t)
                XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.tilt.isFinite, "fish \(fish.id) at \(t)")
            }
        }
        #if canImport(UIKit)
        let host = UIHostingController(rootView: LaunchSplashView(finished: {}))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.rootViewController = host
        window.makeKeyAndVisible()
        // Past the wait for steady frames, so the fish are swimming.
        RunLoop.main.run(until: Date().addingTimeInterval(LaunchSplash.Timing.steadyWaitMax + 0.6))
        host.view.layoutIfNeeded()
        window.isHidden = true
        #endif
    }

    func testTheLaunchScreenColourIsInTheCatalog() {
        #if canImport(UIKit)
        XCTAssertNotNil(UIColor(named: "LaunchBackground"))
        #endif
    }

    /// The icon on the Home Screen now has a picture to show.
    func testTheCurrentIconHasAPicture() {
        #if canImport(UIKit)
        XCTAssertNotNil(UIImage(named: LaunchSplash.iconImageName), LaunchSplash.iconImageName)
        #endif
    }

    #if os(iOS)
    /// Every icon that can be picked has a picture, so whichever one is on
    /// the Home Screen, the splash shows it.
    func testEveryPickableIconHasAPicture() {
        for icon in [AppIconChoice.classic] + AppIconChoice.all {
            XCTAssertNotNil(UIImage(named: icon.preview), "no \(icon.preview) for \(icon.title)")
        }
    }
    #endif

    // MARK: Moved by Core Animation

    #if canImport(UIKit)
    /// The splash stuttered at random on a phone: SwiftUI drew every frame on
    /// the main thread, which the launch kept busy. Now every piece is drawn
    /// once and Core Animation moves it.
    private func art(reduceMotion: Bool = false) -> SplashArt {
        SplashArt.make(iconName: LaunchSplash.iconImageName, iconSize: 120, wordmarkFont: .largeTitle,
                       scheme: .dark, scale: 2, reduceMotion: reduceMotion)
    }

    func testEveryPieceIsDrawnOnceBeforeItMoves() {
        let a = art()
        XCTAssertNotNil(a.icon, "the icon")
        XCTAssertNotNil(a.wordmark, "the wordmark")
        XCTAssertEqual(a.bubbles.count, SplashBubble.all.count)
        XCTAssertEqual(a.fish.count, SplashFish.school.count)
        for f in a.fish {
            let w = 120 * f.fish.length + SplashArt.fishPad * 2
            XCTAssertEqual(f.body.size.width, w, accuracy: 0.5, "fish \(f.fish.id)")
            XCTAssertEqual(f.tail.size, f.body.size, "fish \(f.fish.id): the parts line up")
            XCTAssertEqual(f.fin.size, f.body.size, "fish \(f.fish.id): the parts line up")
            for p in [f.tailPivot, f.finPivot] {
                XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y), "fish \(f.fish.id) pivot \(p)")
            }
        }
    }

    func testReduceMotionDrawsNoFishOrBubbles() {
        let a = art(reduceMotion: true)
        XCTAssertTrue(a.fish.isEmpty)
        XCTAssertTrue(a.bubbles.isEmpty)
        XCTAssertNotNil(a.icon)
    }

    /// Everything is handed over at the start, timed from it: nothing is
    /// left for the main thread to drive frame by frame.
    func testEveryMovementIsScheduledAtTheStart() throws {
        typealias T = LaunchSplash.Timing
        let view = SplashStageView(art: art())
        let start = CACurrentMediaTime() + 100
        view.play(at: start, reduceMotion: false, hold: 0)

        let rise = try XCTUnwrap(view.iconLayer.animation(forKey: "in transform.scale") as? CASpringAnimation)
        XCTAssertEqual(rise.beginTime, start, accuracy: 1e-6)
        XCTAssertLessThan(rise.settlingDuration, T.exitAt, "the icon settles before the exit")

        let swell = try XCTUnwrap(view.iconLayer.animation(forKey: "swell") as? CABasicAnimation)
        XCTAssertEqual(swell.beginTime, start + T.exitAt, accuracy: 1e-6)
        XCTAssertEqual(swell.duration, T.exit, accuracy: 1e-6)
        XCTAssertEqual(swell.fillMode, .forwards, "an exit mustn't cover the entrance before it begins")

        XCTAssertEqual(view.bubbleLayers.count, SplashBubble.all.count)
        for l in view.bubbleLayers { XCTAssertNotNil(l.animation(forKey: "rise")) }

        XCTAssertEqual(view.fishLayers.count, SplashFish.school.count)
        for f in view.fishLayers {
            let swim = try XCTUnwrap(f.swimmer.animation(forKey: "position") as? CAKeyframeAnimation)
            XCTAssertEqual(swim.beginTime, start, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(swim.duration, T.total)
            XCTAssertNotNil(f.swimmer.animation(forKey: "transform.rotation.z"), "it tilts along its curve")
            XCTAssertNotNil(f.tail.animation(forKey: "wag"))
            XCTAssertNotNil(f.fin.animation(forKey: "paddle"))
        }
        XCTAssertNotNil(view.wordmarkLayer.animation(forKey: "in"))
    }

    func testATestHoldPushesTheExitBackAndTheFishSwimOn() throws {
        let view = SplashStageView(art: art())
        view.play(at: 50, reduceMotion: false, hold: 4)
        let swell = try XCTUnwrap(view.iconLayer.animation(forKey: "swell"))
        XCTAssertEqual(swell.beginTime, 50 + LaunchSplash.Timing.exitAt + 4, accuracy: 1e-6)
        let swim = try XCTUnwrap(view.fishLayers.first?.swimmer.animation(forKey: "position"))
        XCTAssertGreaterThanOrEqual(swim.duration, LaunchSplash.Timing.total + 4)
    }

    func testItIsScheduledOnlyOnce() throws {
        let view = SplashStageView(art: art())
        view.play(at: 10, reduceMotion: false, hold: 0)
        view.play(at: 20, reduceMotion: false, hold: 0)
        let rise = try XCTUnwrap(view.iconLayer.animation(forKey: "in transform.scale"))
        XCTAssertEqual(rise.beginTime, 10, accuracy: 1e-6)
    }

    func testReduceMotionOnlyFades() throws {
        let view = SplashStageView(art: art(reduceMotion: true))
        view.play(at: 10, reduceMotion: true, hold: 0)
        XCTAssertNil(view.iconLayer.animation(forKey: "in transform.scale"), "no rise")
        XCTAssertNotNil(view.iconLayer.animation(forKey: "in"))
        let out = try XCTUnwrap(view.iconLayer.animation(forKey: "out"))
        XCTAssertEqual(out.beginTime, 10 + LaunchSplash.Timing.reducedHold, accuracy: 1e-6)
        XCTAssertTrue(view.fishLayers.isEmpty)
    }

    /// The fish's keyframes are its curve: they start and end where the
    /// curve does, and none is NaN.
    func testTheGlideFollowsTheCurve() throws {
        for fish in SplashFish.school {
            let span = LaunchSplash.Timing.total
            let anims = SplashStageView.swim(fish, iconSize: 100, over: span)
            let move = try XCTUnwrap(anims.first { $0.keyPath == "position" })
            let values = try XCTUnwrap(move.values as? [NSValue]).map(\.cgPointValue)
            XCTAssertEqual(values.count, move.keyTimes?.count)
            for p in values { XCTAssertTrue(p.x.isFinite && p.y.isFinite) }
            let first = fish.pose(at: 0), last = fish.pose(at: span)
            XCTAssertEqual(values.first!.x, first.x * 100, accuracy: 1e-6)
            XCTAssertEqual(values.last!.y, last.y * 100, accuracy: 1e-6)
        }
    }

    /// The icon and wordmark make one column in the middle, as before.
    func testTheIconSitsAboveTheMiddle() {
        let area = CGRect(x: 0, y: 50, width: 400, height: 700)
        let c = SplashStageView.iconCentre(in: area, iconSize: 120, wordmarkHeight: 40)
        XCTAssertEqual(c.x, 200)
        // Column 120 + 26.4 + 40 = 186.4 tall, centred on 400.
        XCTAssertEqual(c.y, 400 - 186.4 / 2 + 60, accuracy: 1e-6)
    }
    #endif
}
