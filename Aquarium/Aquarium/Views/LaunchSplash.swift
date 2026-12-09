//  The animated splash: the couple of seconds after the system's launch
//  screen, when the icon the person picked rises gently into the middle of
//  the screen, bubbles drift up past it, a few fish glide round it, each
//  along one smooth curve, the wordmark settles in under it, and the icon swells
//  softly and fades through into the app. Meant to be calming, not showy:
//  nothing darts.
//
//  The system's own launch screen can't move (iOS draws a still picture of
//  it before any of the app's code runs), so the splash is a view laid over
//  the first window, on the app's background colour, which the launch screen
//  is painted in too (`LaunchBackground` in the asset catalog, the same two
//  colours as `Theme.background`, named by `UILaunchScreen` in Info.plist),
//  so the hand-over can't be seen. The app loads under it
//  the whole time: nothing waits on the splash, and a tap ends it at once.
//
//  iPhone, iPad and Apple TV, once per process: not on a Mac, where apps
//  open straight to their window; not on a second iPad window; not when the
//  app comes back from the background. Reduce Motion gets a plain fade.
//  UI tests launch without it unless they ask, with `-AquariumTestSplash YES`.
//
//  Smoothness. The splash goes up at the busiest moment of the launch: the
//  first frame of the app is being laid out under it, and the work every
//  part of the app queued for "after the first frame" (`Launch`) runs a
//  tenth of a second later, all on the main thread. Started straight away,
//  the icon's rise was drawn in a handful of late frames. So it waits, on
//  the plain background the launch screen already showed, until frames come
//  steadily (`FrameSteadiness`, at most `Timing.steadyWaitMax`), it holds the
//  queued work back until it has finished (`Launch.holdDeferredWork`), and
//  the fish, each a canvas with a shadow, are flattened into one layer. How
//  many frames it dropped goes to the `launch` log at the end.

import SwiftUI
#if !os(macOS)
import QuartzCore
#endif

enum LaunchSplash {
    /// How long each part takes, in seconds from the splash appearing.
    enum Timing {
        /// The icon rising into place from a little small.
        static let iconIn: Double = 0.7
        /// When the wordmark starts to come in.
        static let wordmarkAt: Double = 0.45
        /// The bubbles' rise, each one; they start staggered over `iconIn`.
        static let bubbleRise: Double = 1.8
        /// How long the fish take to fade in as they start swimming.
        static let fishFadeIn: Double = 0.5
        /// When the icon starts swelling through into the app.
        static let exitAt: Double = 2.05
        /// The swell and fade.
        static let exit: Double = 0.45
        /// Reduce Motion: the whole thing is a hold and a fade.
        static let reducedHold: Double = 0.5
        static let reducedFade: Double = 0.25
        /// The longest it waits, on a still background, for the launch's
        /// first burst of work to pass before it starts moving.
        static let steadyWaitMax: Double = 0.6

        static var total: Double { exitAt + exit }
    }

    /// Extra seconds before the exit, asked for by a UI test; 0 otherwise.
    static var testHold: Double {
        #if DEBUG
        if TestRuntime.isUITest, let raw = TestLaunch.argument(TestLaunch.splashHold) {
            return Double(raw) ?? 0
        }
        #endif
        return 0
    }

    /// Whether this window should play it.
    ///
    /// - Parameters:
    ///   - isMac: a Mac window never does.
    ///   - isUITest: a UI test launch skips it…
    ///   - forced: …unless it asked for it.
    ///   - alreadyPlayed: once per process, so a second window or a return
    ///     from the background doesn't get it again.
    static func shouldPlay(isMac: Bool, isUITest: Bool, forced: Bool, alreadyPlayed: Bool) -> Bool {
        if isMac || alreadyPlayed { return false }
        if isUITest { return forced }
        return true
    }

    /// Set once the first window has claimed the splash.
    @MainActor private static var played = false

    /// Asked once by each window as it appears; true for the first only.
    @MainActor static func claim() -> Bool {
        #if os(macOS)
        let isMac = true
        #else
        let isMac = false
        #endif
        let play = shouldPlay(
            isMac: isMac,
            isUITest: TestRuntime.isUITest,
            forced: TestLaunch.bool(TestLaunch.splash) == true,
            alreadyPlayed: played
        )
        played = true
        return play
    }

    /// The asset-catalog picture of the icon on the Home Screen now. An app
    /// icon can't be loaded by name, so these are the Settings → App Icon
    /// previews; see `AppIconChoice`.
    @MainActor static var iconImageName: String {
        #if os(iOS)
        AppIconChoice.current.preview
        #else
        "IconPreview"
        #endif
    }
}

/// Lays the splash over a window's content on the first launch.
struct LaunchSplashModifier: ViewModifier {
    @State private var showing: Bool? = nil

    func body(content: Content) -> some View {
        content
            .overlay {
                if showing == true {
                    LaunchSplashView { showing = false }
                        .transition(.identity)
                }
            }
            .onAppear {
                if showing == nil {
                    showing = LaunchSplash.claim()
                    if showing == true {
                        Launch.mark("splash")
                        // Its whole length, the wait for steady frames, a
                        // test's hold, and a margin; released sooner when it
                        // ends.
                        let limit = LaunchSplash.Timing.total + LaunchSplash.Timing.steadyWaitMax + LaunchSplash.testHold + 1
                        Launch.holdDeferredWork(upTo: .seconds(limit))
                    }
                }
            }
    }
}

extension View {
    /// The animated splash, once, over the first window. See `LaunchSplash`.
    func launchSplash() -> some View { modifier(LaunchSplashModifier()) }
}

struct LaunchSplashView: View {
    /// Called when it has finished, or been tapped away.
    var finished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var iconIn = false
    @State private var wordmarkIn = false
    @State private var bubblesUp = false
    /// When the fish started swimming; nil until then.
    @State private var fishStart: Date?
    @State private var exiting = false
    @State private var done = false

    /// Read once, so the icon doesn't change under the animation.
    @State private var iconName = LaunchSplash.iconImageName

    #if os(tvOS)
    private let iconSize: CGFloat = 260
    private let wordmarkFont: Font = .system(size: 64)
    #else
    private let iconSize: CGFloat = 120
    private let wordmarkFont: Font = .largeTitle
    #endif

    var body: some View {
        ZStack {
            Theme.background
                .ignoresSafeArea()
                .opacity(exiting ? 0 : 1)

            if !reduceMotion {
                SplashSchool(layer: .behind, start: fishStart, iconSize: iconSize)
                    .opacity(exiting ? 0 : 1)
            }

            VStack(spacing: iconSize * 0.22) {
                icon
                Wordmark(font: wordmarkFont, color: Theme.text)
                    .opacity(wordmarkIn && !exiting ? 1 : 0)
                    .offset(y: wordmarkIn ? 0 : 12)
            }

            if !reduceMotion {
                SplashSchool(layer: .front, start: fishStart, iconSize: iconSize)
                    .opacity(exiting ? 0 : 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .allowsHitTesting(!exiting)
        .accessibilityHidden(true)
        .testAnchor(TestID.Shell.splash)
        .task { await play() }
    }

    private var icon: some View {
        ZStack {
            if !reduceMotion {
                RisingBubbles(rising: bubblesUp, size: iconSize)
                    .opacity(exiting ? 0 : 1)
            }
            Image(iconName)
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .shadow(color: .black.opacity(0.25), radius: iconSize * 0.08, y: iconSize * 0.04)
                .scaleEffect(iconScale)
                .opacity(iconIn && !exiting ? 1 : 0)
        }
        .frame(width: iconSize, height: iconSize)
    }

    private var iconScale: CGFloat {
        if reduceMotion { return 1 }
        if exiting { return 1.35 }
        return iconIn ? 1 : 0.8
    }

    private func play() async {
        typealias T = LaunchSplash.Timing
        #if !os(macOS)
        let clock = SplashFrameClock()
        clock.start()
        defer { clock.finish() }
        await clock.steady(within: T.steadyWaitMax)
        guard !done else { return }
        clock.startCounting()
        #endif
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) { iconIn = true; wordmarkIn = true }
            try? await Task.sleep(for: .seconds(T.reducedHold))
            guard !done else { return }
            withAnimation(.easeIn(duration: T.reducedFade)) { exiting = true }
            try? await Task.sleep(for: .seconds(T.reducedFade))
            finish()
            return
        }
        fishStart = .now
        withAnimation(.spring(response: T.iconIn, dampingFraction: 0.9)) { iconIn = true }
        withAnimation(.easeOut(duration: T.bubbleRise)) { bubblesUp = true }
        try? await Task.sleep(for: .seconds(T.wordmarkAt))
        withAnimation(.easeOut(duration: 0.6)) { wordmarkIn = true }
        try? await Task.sleep(for: .seconds(T.exitAt - T.wordmarkAt + LaunchSplash.testHold))
        guard !done else { return }
        withAnimation(.easeInOut(duration: T.exit)) { exiting = true }
        try? await Task.sleep(for: .seconds(T.exit))
        finish()
    }

    private func finish() {
        guard !done else { return }
        done = true
        Launch.mark("splash done")
        Launch.releaseDeferredWork()
        finished()
    }
}

/// The bubbles from the icon, rising past it and fading as they go.
private struct RisingBubbles: View {
    var rising: Bool
    var size: CGFloat

    /// Across, as a fraction of the icon's width from its centre; how big,
    /// as a fraction of the icon; how far up it goes; and how late it sets
    /// off, as a fraction of the rise.
    private static let bubbles: [(x: CGFloat, d: CGFloat, rise: CGFloat, delay: Double)] = [
        (-0.42, 0.10, 1.05, 0.00),
        ( 0.38, 0.07, 1.20, 0.08),
        (-0.20, 0.05, 1.35, 0.16),
        ( 0.48, 0.12, 0.95, 0.22),
        ( 0.12, 0.06, 1.25, 0.30),
        (-0.50, 0.06, 1.15, 0.36),
    ]

    var body: some View {
        ZStack {
            ForEach(Self.bubbles.indices, id: \.self) { i in
                let b = Self.bubbles[i]
                Circle()
                    .strokeBorder(Wordmark.bubbleColor.opacity(0.9), lineWidth: max(1.5, size * b.d * 0.14))
                    .background(Circle().fill(Wordmark.bubbleColor.opacity(0.18)))
                    .frame(width: size * b.d, height: size * b.d)
                    .offset(x: size * b.x, y: rising ? -size * b.rise : size * 0.35)
                    .opacity(rising ? 0 : 1)
                    .animation(
                        .easeOut(duration: LaunchSplash.Timing.bubbleRise)
                            .delay(LaunchSplash.Timing.iconIn * b.delay),
                        value: rising
                    )
            }
        }
    }
}

// MARK: - The fish

/// One fish: where it starts round the icon, which way and how slowly it
/// swims, the one gentle curve it follows, how big it is, and whether it
/// passes in front of the icon or behind.
struct SplashFish: Identifiable {
    enum Layer { case behind, front }
    /// Three kinds, so the school reads as a reef rather than copies.
    enum Kind { case tetra, clown, angel }

    let id: Int
    /// Where it starts, in icon widths from the icon's centre.
    let x0: CGFloat
    let y0: CGFloat
    /// Icon widths a second; negative swims left.
    let speed: CGFloat
    /// Icon widths a second it climbs (negative) or sinks (positive) as it goes.
    let drift: CGFloat
    /// How far its path bows off a straight line over the whole splash, in
    /// icon widths. Kept small enough that the fish never turns back up or
    /// down: one unbroken curve, no waves.
    let bow: CGFloat
    /// Its length, in icon widths.
    let length: CGFloat
    let layer: Layer
    let kind: Kind

    /// Five fish of three kinds, two of them behind the icon for depth,
    /// gliding both ways round it at a slow walk.
    static let school: [SplashFish] = [
        SplashFish(id: 0, x0: -1.25, y0: -0.72, speed: 0.30, drift: 0.035, bow: -0.025, length: 0.50, layer: .front, kind: .angel),
        SplashFish(id: 1, x0: 1.00, y0: -0.12, speed: -0.26, drift: -0.030, bow: 0.020, length: 0.36, layer: .behind, kind: .tetra),
        SplashFish(id: 2, x0: 0.85, y0: -0.98, speed: -0.24, drift: 0.030, bow: -0.020, length: 0.42, layer: .front, kind: .clown),
        SplashFish(id: 3, x0: -0.45, y0: -1.22, speed: 0.20, drift: -0.025, bow: 0.015, length: 0.28, layer: .behind, kind: .tetra),
        SplashFish(id: 4, x0: -1.30, y0: 0.28, speed: 0.28, drift: -0.035, bow: 0.025, length: 0.34, layer: .front, kind: .clown),
    ]

    /// Where it is `t` seconds into its swim, in icon widths from the icon's
    /// centre, and how far its nose is tipped up or down (radians, positive
    /// nose-down the way it faces), following its path.
    func pose(at t: Double) -> (x: CGFloat, y: CGFloat, tilt: Double) {
        let span = LaunchSplash.Timing.total
        let x = x0 + speed * CGFloat(t)
        let y = y0 + drift * CGFloat(t) + bow * CGFloat(sin(Double.pi * t / span))
        let dy = Double(drift) + Double(bow) * Double.pi / span * cos(Double.pi * t / span)
        let tilt = atan2(dy, Double(abs(speed)))
        return (x, y, speed < 0 ? -tilt : tilt)
    }

    /// True for a fish swimming left: it is drawn facing right and mirrored.
    var facesLeft: Bool { speed < 0 }
}

/// The school's fish in one layer, behind the icon or in front of it, moved
/// each frame along their curves.
private struct SplashSchool: View {
    var layer: SplashFish.Layer
    var start: Date?
    var iconSize: CGFloat

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(paused: start == nil)) { context in
                let t = start.map { max(0, context.date.timeIntervalSince($0)) } ?? 0
                // The icon sits above the middle of the screen, the wordmark
                // under it; the fish swim round the icon.
                let lift = iconSize * 0.45
                ZStack {
                    ForEach(SplashFish.school.filter { $0.layer == layer }) { fish in
                        let pose = fish.pose(at: t)
                        let length = iconSize * fish.length
                        FishBody(kind: fish.kind, time: t + Double(fish.id) * 0.37)
                            .frame(width: length, height: length * fish.kind.aspect)
                            .scaleEffect(x: fish.facesLeft ? -1 : 1, y: 1)
                            .rotationEffect(.radians(pose.tilt))
                            .offset(x: pose.x * iconSize, y: pose.y * iconSize - lift)
                    }
                }
                // The whole screen, so nothing is cut off when it is
                // flattened: one layer drawn once a frame, rather than a
                // canvas and a separate shadow pass for every fish.
                .frame(width: g.size.width, height: g.size.height)
                .drawingGroup()
                .opacity(start == nil ? 0 : min(1, t / LaunchSplash.Timing.fishFadeIn))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// A fish facing right, drawn in a canvas each frame: a shaded body with
/// a lighter belly, scales or bands, a shine along the back, a gill line, an
/// eye with a glint, fins with rays, a side fin that paddles and a forked
/// tail that sweeps.
private struct FishBody: View {
    var kind: SplashFish.Kind
    /// Seconds into its swim, offset per fish so a school doesn't beat in step.
    var time: Double

    var body: some View {
        // A lazy sweep of the tail, about two beats a second, and a slower
        // paddle of the side fin.
        Canvas { gc, size in
            FishDrawing(look: kind.look, wag: sin(time * 8) * 0.18, paddle: sin(time * 5 + 1)).draw(in: &gc, size: size)
        }
        .shadow(color: kind.look.top.opacity(0.35), radius: 4, y: 2)
    }
}

extension SplashFish.Kind {
    /// The colours and build of each kind.
    var look: FishLook {
        switch self {
        case .tetra:
            FishLook(top: Color(red: 0.49, green: 0.30, blue: 0.95), belly: Color(red: 0.47, green: 0.75, blue: 1.0),
                     fin: Color(red: 0.70, green: 0.55, blue: 1.0), depth: 0.62, finReach: 0.45, bands: false, scales: true)
        case .clown:
            FishLook(top: Color(red: 0.98, green: 0.45, blue: 0.13), belly: Color(red: 1.0, green: 0.74, blue: 0.45),
                     fin: Color(red: 1.0, green: 0.55, blue: 0.25), depth: 0.66, finReach: 0.35, bands: true, scales: false)
        case .angel:
            FishLook(top: Color(red: 0.10, green: 0.72, blue: 0.75), belly: Color(red: 0.25, green: 0.50, blue: 0.96),
                     fin: Color(red: 0.35, green: 0.85, blue: 0.90), depth: 0.46, finReach: 1.0, bands: false, scales: true)
        }
    }

    /// Height over length of the box the fish is drawn in: an angelfish's
    /// long fins need a taller one.
    var aspect: CGFloat { self == .angel ? 1.05 : 0.72 }
}

struct FishLook {
    var top: Color
    var belly: Color
    var fin: Color
    /// The body's height, as a fraction of the box's height.
    var depth: CGFloat
    /// How far the back and belly fins reach, 0 to 1.
    var finReach: CGFloat
    var bands: Bool
    var scales: Bool
}

/// The drawing itself, in the box's own coordinates, facing right.
private struct FishDrawing {
    var look: FishLook
    /// The tail's swing, in radians.
    var wag: Double
    /// The side fin's paddle, -1 to 1.
    var paddle: Double

    func draw(in gc: inout GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height, mid = h / 2
        // The body's half-height, and the room left above and below it for
        // the fins, which must stay inside the box: a canvas cuts off
        // whatever it draws past its edge.
        let half = mid * look.depth
        let k = half * 1.33                    // cubic control reach
        let root = CGPoint(x: w * 0.30, y: mid)
        let finColor = look.fin.opacity(0.75)

        // Tail, swung about its root.
        var tail = Path()
        tail.move(to: CGPoint(x: w * 0.36, y: mid))
        tail.addQuadCurve(to: CGPoint(x: w * 0.02, y: mid - h * 0.36), control: CGPoint(x: w * 0.16, y: mid - h * 0.10))
        tail.addQuadCurve(to: CGPoint(x: w * 0.13, y: mid), control: CGPoint(x: w * 0.05, y: mid - h * 0.12))
        tail.addQuadCurve(to: CGPoint(x: w * 0.02, y: mid + h * 0.36), control: CGPoint(x: w * 0.05, y: mid + h * 0.12))
        tail.addQuadCurve(to: CGPoint(x: w * 0.36, y: mid), control: CGPoint(x: w * 0.16, y: mid + h * 0.10))
        let swing = CGAffineTransform(translationX: root.x, y: root.y).rotated(by: wag).translatedBy(x: -root.x, y: -root.y)
        let swungTail = tail.applying(swing)
        gc.fill(swungTail, with: .linearGradient(Gradient(colors: [look.top, finColor]),
                                                 startPoint: root, endPoint: CGPoint(x: 0, y: mid)))
        rays(in: &gc, from: root, to: [CGPoint(x: w * 0.05, y: mid - h * 0.28), CGPoint(x: w * 0.10, y: mid - h * 0.12),
                                       CGPoint(x: w * 0.10, y: mid + h * 0.12), CGPoint(x: w * 0.05, y: mid + h * 0.28)],
             transform: swing)

        // Back and belly fins, swept back; long on an angelfish.
        let reach = (mid - half) * (0.45 + 0.5 * look.finReach)
        var dorsal = Path()
        dorsal.move(to: CGPoint(x: w * 0.70, y: mid - half * 0.85))
        dorsal.addQuadCurve(to: CGPoint(x: w * (0.40 - 0.12 * look.finReach), y: mid - half - reach),
                            control: CGPoint(x: w * 0.55, y: mid - half - reach * 0.6))
        dorsal.addQuadCurve(to: CGPoint(x: w * 0.38, y: mid - half * 0.55), control: CGPoint(x: w * 0.40, y: mid - half))
        dorsal.closeSubpath()
        gc.fill(dorsal, with: .color(finColor))
        var anal = Path()
        anal.move(to: CGPoint(x: w * 0.58, y: mid + half * 0.8))
        anal.addQuadCurve(to: CGPoint(x: w * (0.40 - 0.10 * look.finReach), y: mid + half + reach * 0.8),
                          control: CGPoint(x: w * 0.50, y: mid + half + reach * 0.5))
        anal.addQuadCurve(to: CGPoint(x: w * 0.38, y: mid + half * 0.5), control: CGPoint(x: w * 0.40, y: mid + half))
        anal.closeSubpath()
        gc.fill(anal, with: .color(finColor))
        rays(in: &gc, from: CGPoint(x: w * 0.56, y: mid - half * 0.7),
             to: [CGPoint(x: w * (0.44 - 0.10 * look.finReach), y: mid - half - reach * 0.8),
                  CGPoint(x: w * (0.50 - 0.06 * look.finReach), y: mid - half - reach * 0.6)])

        // Body: a sharp nose, full shoulders, tapering to the tail.
        var body = Path()
        let nose = CGPoint(x: w * 0.99, y: mid + h * 0.02)
        body.move(to: nose)
        body.addCurve(to: root, control1: CGPoint(x: w * 0.88, y: mid - k), control2: CGPoint(x: w * 0.48, y: mid - k * 0.8))
        body.addCurve(to: nose, control1: CGPoint(x: w * 0.48, y: mid + k * 0.75), control2: CGPoint(x: w * 0.86, y: mid + k * 0.95))
        body.closeSubpath()
        gc.fill(body, with: .linearGradient(Gradient(colors: [look.top, look.belly]),
                                            startPoint: CGPoint(x: w * 0.6, y: mid - half), endPoint: CGPoint(x: w * 0.6, y: mid + half)))

        // What's painted on the body, clipped to it.
        gc.drawLayer { inner in
            inner.clip(to: body)
            if look.bands {
                for x in [0.50, 0.74] {
                    let band = CGRect(x: w * x, y: 0, width: w * 0.08, height: h)
                    var p = Path(roundedRect: band, cornerRadius: w * 0.04)
                    p = p.applying(CGAffineTransform(translationX: 0, y: 0))
                    inner.fill(p, with: .color(.white))
                    inner.stroke(p, with: .color(.black.opacity(0.55)), lineWidth: max(0.6, w * 0.012))
                }
            }
            if look.scales {
                let r = w * 0.035
                var row = 0
                for y in stride(from: mid - half, through: mid + half, by: r * 1.3) {
                    for x in stride(from: w * 0.36 + (row.isMultiple(of: 2) ? 0 : r), through: w * 0.76, by: r * 2) {
                        var arc = Path()
                        arc.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: .degrees(-70), endAngle: .degrees(70), clockwise: false)
                        inner.stroke(arc, with: .color(.white.opacity(0.22)), lineWidth: max(0.5, w * 0.008))
                    }
                    row += 1
                }
            }
            // The shine along the back.
            let shine = Path(ellipseIn: CGRect(x: w * 0.42, y: mid - half * 0.85, width: w * 0.42, height: half * 0.45))
            inner.fill(shine, with: .linearGradient(Gradient(colors: [.white.opacity(0.55), .white.opacity(0)]),
                                                    startPoint: CGPoint(x: w * 0.8, y: mid - half), endPoint: CGPoint(x: w * 0.45, y: mid - half * 0.4)))
            // The gill line.
            var gill = Path()
            gill.move(to: CGPoint(x: w * 0.79, y: mid - half * 0.55))
            gill.addQuadCurve(to: CGPoint(x: w * 0.80, y: mid + half * 0.55), control: CGPoint(x: w * 0.72, y: mid))
            inner.stroke(gill, with: .color(.black.opacity(0.25)), lineWidth: max(0.7, w * 0.012))
        }
        gc.stroke(body, with: .color(look.top.opacity(0.9)), lineWidth: max(0.6, w * 0.01))

        // The side fin, paddling.
        let base = CGPoint(x: w * 0.70, y: mid + half * 0.25)
        var pect = Path()
        pect.move(to: base)
        pect.addQuadCurve(to: CGPoint(x: base.x - w * 0.16, y: base.y + h * 0.10), control: CGPoint(x: base.x - w * 0.05, y: base.y - h * 0.06))
        pect.addQuadCurve(to: base, control: CGPoint(x: base.x - w * 0.08, y: base.y + h * 0.16))
        let flap = CGAffineTransform(translationX: base.x, y: base.y).rotated(by: paddle * 0.45).translatedBy(x: -base.x, y: -base.y)
        gc.fill(pect.applying(flap), with: .color(.white.opacity(0.55)))
        gc.stroke(pect.applying(flap), with: .color(look.top.opacity(0.6)), lineWidth: max(0.5, w * 0.008))

        // The eye: white, a dark pupil looking ahead, a glint.
        let eye = CGPoint(x: w * 0.87, y: mid - half * 0.22)
        let er = max(1.5, w * 0.055)
        gc.fill(Path(ellipseIn: CGRect(x: eye.x - er, y: eye.y - er, width: er * 2, height: er * 2)), with: .color(.white))
        let pr = er * 0.62
        let pupil = CGPoint(x: eye.x + er * 0.2, y: eye.y)
        gc.fill(Path(ellipseIn: CGRect(x: pupil.x - pr, y: pupil.y - pr, width: pr * 2, height: pr * 2)), with: .color(Color(white: 0.08)))
        let gr = pr * 0.38
        gc.fill(Path(ellipseIn: CGRect(x: pupil.x + pr * 0.15, y: pupil.y - pr * 0.55, width: gr * 2, height: gr * 2)), with: .color(.white))
    }

    /// Fine lines fanning from a point, for the rays of a fin.
    private func rays(in gc: inout GraphicsContext, from: CGPoint, to ends: [CGPoint], transform: CGAffineTransform = .identity) {
        var p = Path()
        for end in ends {
            p.move(to: from)
            p.addLine(to: end)
        }
        gc.stroke(p.applying(transform), with: .color(.white.opacity(0.35)), lineWidth: 0.6)
    }
}

// MARK: - Frames

/// Whether frames have started coming on time: the splash waits for this
/// before it moves, so its opening isn't drawn in the launch's late frames.
struct FrameSteadiness {
    /// How many frames in a row must be on time.
    var needed = 3
    /// How late a frame may be and still count as on time, as a multiple of
    /// the frame interval.
    var slack = 1.5
    private(set) var onTime = 0

    /// One more frame, `gap` seconds after the last, when `interval` was due.
    /// True once enough have come on time in a row.
    mutating func frame(gap: Double, interval: Double) -> Bool {
        onTime = gap <= interval * slack ? onTime + 1 : 0
        return onTime >= needed
    }
}

/// How the frames went while the splash moved: how many there were, how
/// many were missed, and the longest wait between two.
struct FrameTally: Equatable {
    private(set) var frames = 0
    private(set) var dropped = 0
    private(set) var worstGap = 0.0

    mutating func frame(gap: Double, interval: Double) {
        frames += 1
        worstGap = max(worstGap, gap)
        guard interval > 0 else { return }
        dropped += max(0, Int((gap / interval).rounded()) - 1)
    }

    var summary: String {
        "\(frames) frames, \(dropped) dropped, longest gap \(Int((worstGap * 1000).rounded())) ms"
    }
}

#if !os(macOS)
/// A display link for the splash: says when frames have become steady, then
/// counts them for the log.
@MainActor
private final class SplashFrameClock: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var steadiness = FrameSteadiness()
    private var tally = FrameTally()
    private var counting = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var waitStarted = Date()

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Returns once frames come steadily, or after `limit` seconds anyway.
    func steady(within limit: Double) async {
        waitStarted = Date()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiter = c
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(limit))
                self?.resumeWaiter(steady: false)
            }
        }
    }

    func startCounting() { counting = true }

    func finish() {
        link?.invalidate()
        link = nil
        resumeWaiter(steady: false)
        if counting { Launch.mark("splash frames: \(tally.summary)") }
        counting = false
    }

    private func resumeWaiter(steady: Bool) {
        guard let waiter else { return }
        self.waiter = nil
        let ms = Int(Date().timeIntervalSince(waitStarted) * 1000)
        Launch.mark(steady ? "splash frames steady after \(ms) ms" : "splash started unsteady after \(ms) ms")
        waiter.resume()
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        guard let last else { return }
        let gap = link.timestamp - last
        let interval = link.targetTimestamp - link.timestamp
        if counting { tally.frame(gap: gap, interval: interval) }
        if waiter != nil, steadiness.frame(gap: gap, interval: interval) {
            resumeWaiter(steady: true)
        }
    }
}
#endif
