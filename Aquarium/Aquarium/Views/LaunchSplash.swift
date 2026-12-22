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
//  iOS also starts the app where nobody sees it (a background download
//  finishing, the watch, CarPlay). Usually no window is laid out then and the
//  splash plays at the opening as ever (checked 2026-12-21); should one be,
//  the splash waits, under the launch colour, for the app to come on screen,
//  so it can't be used up unseen.
//  UI tests launch without it unless they ask, with `-AquariumTestSplash YES`.
//
//  Smoothness. The splash plays at the busiest moment of the launch: Home
//  being laid out under it, images decoding, the server being asked for
//  everything, and the work queued for "after the first frame" (`Launch`),
//  all on the main thread. Drawn by SwiftUI a frame at a time, the fish,
//  bubbles and icon stopped whenever that thread did, so it stuttered at
//  random. So SwiftUI only draws each piece once (`SplashArt`), and Core
//  Animation moves them (`SplashStageView`): it runs in the system's render
//  server, which keeps its pace whatever the app's main thread is doing.
//  It comes in two steps: the icon and wordmark rise at once, on their own
//  (a few large layers, which the first busy frames can carry), and the fish
//  and bubbles join only once frames come steadily (`FrameSteadiness`, at
//  most `Timing.steadyWaitMax` after the icon), so the many small moving
//  pieces don't open in the launch's late frames (2026-12-09: they still
//  stuttered when everything started together). The exit waits for the
//  fish to have swum a while (`exitTime`). The queued work is held back
//  until it ends (`Launch.holdDeferredWork`). How busy the main thread was
//  meanwhile goes to the `launch` log.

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
        /// The bubbles' rise, each one; they start with the fish, staggered
        /// over `iconIn`.
        static let bubbleRise: Double = 1.8
        /// How long the fish take to fade in as they start swimming.
        static let fishFadeIn: Double = 0.5
        /// The earliest the icon starts swelling through into the app,
        /// counted from the icon; later if the fish came late (`exitTime`).
        static let exitAt: Double = 2.05
        /// The soonest after the icon the fish come, however steady the
        /// frames already are: the icon is first on screen, then the fish.
        static let schoolEarliest: Double = 0.35
        /// How long the fish swim before the exit starts.
        static let fishSwim: Double = 1.6
        /// The swell and fade.
        static let exit: Double = 0.45
        /// Reduce Motion: the whole thing is a hold and a fade.
        static let reducedHold: Double = 0.5
        static let reducedFade: Double = 0.25
        /// The longest after the icon the fish wait for the launch's first
        /// burst of work to pass; they come then anyway.
        static let steadyWaitMax: Double = 0.9
        /// How far ahead of now it schedules its start, so a late commit of
        /// the layers doesn't land part way into the first animation.
        static let startLead: Double = 0.05

        /// The splash's length when the fish come as soon as they may.
        static var total: Double { exitAt + exit }
        /// Its length when the fish wait as long as they may.
        static var longest: Double {
            startLead + max(exitAt, steadyWaitMax + fishSwim) + exit
        }
    }

    /// When the exit starts (render-server time): no sooner than `exitAt`
    /// after the icon, and not until the fish have had `fishSwim` on screen;
    /// a test's hold on top.
    static func exitTime(logo: CFTimeInterval, school: CFTimeInterval, hold: Double) -> CFTimeInterval {
        max(logo + Timing.exitAt, school + Timing.fishSwim) + hold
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

    /// What a window does about the splash at a given moment.
    enum Turn: Equatable {
        /// Play it now.
        case play
        /// The app is in the background: ask again when it comes forward.
        case wait
        /// This window never gets it.
        case skip
    }

    static func turn(mayPlay: Bool, inBackground: Bool) -> Turn {
        guard mayPlay else { return .skip }
        return inBackground ? .wait : .play
    }

    /// Set once a window has claimed the splash.
    @MainActor private static var played = false

    /// Asked by each window as it appears, and again on coming forward while
    /// the answer is `wait`. `play` is given out once per process; waiting
    /// doesn't use it up.
    @MainActor static func claim(inBackground: Bool) -> Turn {
        #if os(macOS)
        let isMac = true
        #else
        let isMac = false
        #endif
        let mayPlay = shouldPlay(
            isMac: isMac,
            isUITest: TestRuntime.isUITest,
            forced: TestLaunch.bool(TestLaunch.splash) == true,
            alreadyPlayed: played
        )
        let turn = turn(mayPlay: mayPlay, inBackground: inBackground)
        if turn == .play { played = true }
        return turn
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

/// Lays the splash over a window's content the first time the app is on
/// screen.
struct LaunchSplashModifier: ViewModifier {
    /// Nil until the window has appeared.
    @State private var turn: LaunchSplash.Turn?
    /// Kept here, not in the splash's view, which SwiftUI may rebuild while
    /// it plays — see `SplashRun`.
    @State private var run = SplashRun()

    func body(content: Content) -> some View {
        content
            .overlay {
                switch turn {
                case .play:
                    LaunchSplashView(run: run) { turn = .skip }
                        .transition(.identity)
                case .wait:
                    // What the splash opens on, so coming forward doesn't
                    // show the app for a moment first.
                    Theme.background.ignoresSafeArea()
                        .accessibilityHidden(true)
                case .skip, nil:
                    EmptyView()
                }
            }
            .onAppear {
                #if os(macOS)
                if turn == nil { claim(inBackground: false) }
                #else
                if turn == nil { claim(inBackground: UIApplication.shared.applicationState == .background) }
                #endif
            }
            #if !os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                if turn == .wait { claim(inBackground: false) }
            }
            // In case the first is ever missed: a cover that stayed would
            // hide the whole app.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                if turn == .wait { claim(inBackground: false) }
            }
            #endif
    }

    private func claim(inBackground: Bool) {
        turn = LaunchSplash.claim(inBackground: inBackground)
        switch turn {
        case .play:
            Launch.mark("splash")
            // Its whole length, the wait for steady frames, a test's hold,
            // and a margin; released sooner when it ends.
            let limit = LaunchSplash.Timing.longest + LaunchSplash.testHold + 1
            Launch.holdDeferredWork(upTo: .seconds(limit))
        case .wait:
            Launch.mark("splash waits: launched in the background")
        case .skip, nil:
            break
        }
    }
}

extension View {
    /// The animated splash, once, over the first window. See `LaunchSplash`.
    func launchSplash() -> some View { modifier(LaunchSplashModifier()) }
}

/// One playing of the splash: its pieces, its times and its end.
///
/// Apart from the view, because the view doesn't last. Since the app is
/// wrapped to stay in one window (`OnlyInFirstWindow`, 2026-12-19), SwiftUI
/// rebuilds the splash's view when Home's shell comes up under it. While all
/// this was the view's own, the old copy's cancelled waits returned at once
/// and ended the splash a fraction of a second in. Every time here is render
/// server time, so a rebuilt view picks the movement up where it was.
@MainActor
@Observable
final class SplashRun {
    #if canImport(UIKit)
    /// Every piece, drawn once; nil until it has been.
    private(set) var art: SplashArt?
    /// The render-server time the icon starts rising; nil until then.
    private(set) var logoStart: CFTimeInterval?
    /// When the fish and bubbles come, and when it all leaves; nil until
    /// frames are steady.
    private(set) var school: (start: CFTimeInterval, exit: CFTimeInterval)?
    #endif
    /// Read once, with the pieces, so a rebuilt view matches them.
    private(set) var reduceMotion = false
    private(set) var exiting = false
    private(set) var done = false
    @ObservationIgnored private var begun = false
    @ObservationIgnored private var finished: () -> Void = {}

    /// Starts it, the first time only: a rebuilt view asks again.
    func begin(iconSize: CGFloat, wordmarkFont: Font, scheme: ColorScheme, scale: CGFloat,
               reduceMotion: Bool, hold: Double, finished: @escaping () -> Void) {
        guard !begun else { return }
        begun = true
        self.reduceMotion = reduceMotion
        self.finished = finished
        #if canImport(UIKit)
        // Every piece drawn once, while the screen is still the launch
        // screen's plain colour; from here on nothing is drawn again.
        art = SplashArt.make(iconName: LaunchSplash.iconImageName, iconSize: iconSize, wordmarkFont: wordmarkFont,
                             scheme: scheme, scale: scale, reduceMotion: reduceMotion)
        #endif
        // A task of its own, not the view's: nothing cancels it.
        Task { await play(hold: hold) }
    }

    private func play(hold: Double) async {
        typealias T = LaunchSplash.Timing
        #if canImport(UIKit)
        let clock = SplashFrameClock()
        clock.start()
        defer { clock.finish() }
        clock.startCounting()
        // The icon and wordmark come at once, a beat ahead so a late commit
        // of the layers doesn't land part way into the rise.
        let logo = CACurrentMediaTime() + T.startLead
        logoStart = logo
        if reduceMotion {
            try? await Task.sleep(for: .seconds(T.startLead + T.reducedHold + hold))
            guard !done else { return }
            exiting = true
            try? await Task.sleep(for: .seconds(T.reducedFade))
            finish()
            return
        }
        // The fish wait for the launch's first burst to pass: never with
        // the icon, and no longer than `steadyWaitMax` after it.
        try? await Task.sleep(for: .seconds(T.startLead + T.schoolEarliest))
        guard !done else { return }
        await clock.steady(within: max(0, T.steadyWaitMax - T.schoolEarliest))
        guard !done else { return }
        let fish = max(CACurrentMediaTime() + T.startLead, logo + T.schoolEarliest)
        let out = LaunchSplash.exitTime(logo: logo, school: fish, hold: hold)
        school = (fish, out)
        try? await Task.sleep(for: .seconds(max(0, out - CACurrentMediaTime())))
        guard !done else { return }
        exiting = true
        try? await Task.sleep(for: .seconds(T.exit))
        #endif
        finish()
    }

    /// The end, reached or tapped for. Once only.
    func finish() {
        guard !done else { return }
        done = true
        Launch.mark("splash done")
        Launch.releaseDeferredWork()
        finished()
    }
}

struct LaunchSplashView: View {
    let run: SplashRun
    /// Called when it has finished, or been tapped away.
    var finished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    #if os(tvOS)
    private let iconSize: CGFloat = 260
    private let wordmarkFont: Font = .system(size: 64)
    #else
    private let iconSize: CGFloat = 120
    private let wordmarkFont: Font = .largeTitle
    #endif

    var body: some View {
        ZStack {
            #if canImport(UIKit)
            if let art = run.art {
                SplashStage(art: art, logoStart: run.logoStart, schoolStart: run.school?.start,
                            exitTime: run.school?.exit, reduceMotion: run.reduceMotion, hold: LaunchSplash.testHold)
                    .ignoresSafeArea()
            } else {
                Theme.background.ignoresSafeArea()
            }
            #else
            Theme.background.ignoresSafeArea()
            #endif
        }
        .contentShape(Rectangle())
        .onTapGesture { run.finish() }
        .allowsHitTesting(!run.exiting)
        .accessibilityHidden(true)
        .testAnchor(TestID.Shell.splash)
        .onAppear {
            run.begin(iconSize: iconSize, wordmarkFont: wordmarkFont, scheme: colorScheme, scale: displayScale,
                      reduceMotion: reduceMotion, hold: LaunchSplash.testHold, finished: finished)
        }
    }
}

#if canImport(UIKit)
// MARK: - Drawn once

/// Every piece of the splash, drawn once into a picture before it moves:
/// the icon, the wordmark, each bubble, and each fish in three parts (tail,
/// body, side fin) so the tail can sweep and the fin paddle by turning a
/// picture, not by drawing it again.
struct SplashArt {
    struct Piece {
        let image: CGImage
        /// Its size in points.
        let size: CGSize
    }

    struct Fish {
        let fish: SplashFish
        let tail: Piece
        let body: Piece
        let fin: Piece
        /// Where the tail and the side fin turn, as fractions of the piece.
        let tailPivot: CGPoint
        let finPivot: CGPoint
    }

    let iconSize: CGFloat
    let icon: Piece?
    let wordmark: Piece?
    /// One for each of `SplashBubble.all`, in order.
    let bubbles: [Piece]
    let fish: [Fish]
    let background: CGColor

    /// Room round the fish and the icon for their shadows.
    static let fishPad: CGFloat = 8
    static func iconPad(_ iconSize: CGFloat) -> CGFloat { iconSize * 0.2 }

    @MainActor
    static func make(iconName: String, iconSize: CGFloat, wordmarkFont: Font, scheme: ColorScheme,
                     scale: CGFloat, reduceMotion: Bool) -> SplashArt {
        func picture<V: View>(_ view: V) -> Piece? {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
            renderer.scale = scale
            guard let image = renderer.cgImage else { return nil }
            return Piece(image: image, size: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        }

        let iconPad = Self.iconPad(iconSize)
        let icon = picture(
            Image(iconName)
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .shadow(color: .black.opacity(0.25), radius: iconSize * 0.08, y: iconSize * 0.04)
                .padding(iconPad)
        )
        let wordmark = picture(Wordmark(font: wordmarkFont, color: Theme.text).fixedSize())

        var bubbles: [Piece] = []
        var fish: [Fish] = []
        if !reduceMotion {
            bubbles = SplashBubble.all.compactMap { b in
                let d = iconSize * b.d
                return picture(
                    Circle()
                        .strokeBorder(Wordmark.bubbleColor.opacity(0.9), lineWidth: max(1.5, d * 0.14))
                        .background(Circle().fill(Wordmark.bubbleColor.opacity(0.18)))
                        .frame(width: d, height: d)
                )
            }
            for f in SplashFish.school {
                let look = f.kind.look
                let w = iconSize * f.length, h = w * f.kind.aspect
                let pad = fishPad
                func part(_ parts: FishDrawing.Parts, shadow: Bool) -> Piece? {
                    picture(
                        Canvas { gc, size in
                            FishDrawing(look: look, wag: 0, paddle: 0).draw(in: &gc, size: size, parts: parts)
                        }
                        .frame(width: w, height: h)
                        .shadow(color: shadow ? look.top.opacity(0.35) : .clear, radius: 4, y: 2)
                        .padding(pad)
                    )
                }
                guard let tail = part(.tail, shadow: false), let body = part(.body, shadow: true),
                      let fin = part(.sideFin, shadow: false) else { continue }
                let full = CGSize(width: w + pad * 2, height: h + pad * 2)
                let tailRoot = FishDrawing.tailRoot(in: CGSize(width: w, height: h))
                let finBase = FishDrawing.finBase(in: CGSize(width: w, height: h), look: look)
                fish.append(Fish(
                    fish: f, tail: tail, body: body, fin: fin,
                    tailPivot: CGPoint(x: (tailRoot.x + pad) / full.width, y: (tailRoot.y + pad) / full.height),
                    finPivot: CGPoint(x: (finBase.x + pad) / full.width, y: (finBase.y + pad) / full.height)
                ))
            }
        }

        #if os(tvOS)
        let style = UIUserInterfaceStyle.dark
        #else
        let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
        #endif
        let background = UIColor(Theme.background)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).cgColor
        return SplashArt(iconSize: iconSize, icon: icon, wordmark: wordmark, bubbles: bubbles, fish: fish,
                         background: background)
    }
}

// MARK: - Moved by Core Animation

/// The splash on screen: the drawn pieces in layers, every movement handed
/// to Core Animation in one go when it starts. Core Animation runs them in
/// the system's render server, so they keep their pace however busy the
/// app's main thread is with the launch going on underneath; drawn by
/// SwiftUI a frame at a time, any pause on the main thread froze them.
private struct SplashStage: UIViewRepresentable {
    let art: SplashArt
    let logoStart: CFTimeInterval?
    let schoolStart: CFTimeInterval?
    let exitTime: CFTimeInterval?
    let reduceMotion: Bool
    let hold: Double

    func makeUIView(context: Context) -> SplashStageView { SplashStageView(art: art) }

    func updateUIView(_ view: SplashStageView, context: Context) {
        if let logoStart { view.playLogo(at: logoStart, reduceMotion: reduceMotion, hold: hold) }
        if let schoolStart, let exitTime { view.playSchool(at: schoolStart, exitAt: exitTime) }
    }
}

final class SplashStageView: UIView {
    let art: SplashArt
    private let backdrop = CALayer()
    /// Zero-sized, at the icon's centre: everything else is placed round it.
    private let stage = CALayer()
    let iconLayer = CALayer()
    let wordmarkLayer = CALayer()
    let behind = CALayer()
    let front = CALayer()
    private(set) var bubbleLayers: [CALayer] = []
    /// Each fish: the layer that swims (moves and tilts), and its tail and
    /// side fin.
    private(set) var fishLayers: [(swimmer: CALayer, tail: CALayer, fin: CALayer)] = []
    private(set) var started = false
    private(set) var schoolStarted = false
    private var reducedMotion = false

    init(art: SplashArt) {
        self.art = art
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(backdrop)
        layer.addSublayer(stage)
        backdrop.backgroundColor = art.background
        stage.bounds = .zero

        stage.addSublayer(behind)
        for (i, b) in art.bubbles.enumerated() {
            let l = Self.pictureLayer(b)
            let spec = SplashBubble.all[i]
            l.position = CGPoint(x: art.iconSize * spec.x, y: art.iconSize * 0.35)
            // Hidden until they rise with the fish; their animation shows them.
            l.opacity = 0
            stage.addSublayer(l)
            bubbleLayers.append(l)
        }
        if let icon = art.icon {
            iconLayer.contents = icon.image
            iconLayer.bounds = CGRect(origin: .zero, size: icon.size)
        }
        iconLayer.opacity = 0
        stage.addSublayer(iconLayer)
        if let word = art.wordmark {
            wordmarkLayer.contents = word.image
            wordmarkLayer.bounds = CGRect(origin: .zero, size: word.size)
            wordmarkLayer.position = CGPoint(x: 0, y: art.iconSize / 2 + art.iconSize * 0.22 + word.size.height / 2)
        }
        wordmarkLayer.opacity = 0
        stage.addSublayer(wordmarkLayer)
        stage.addSublayer(front)
        behind.opacity = 0
        front.opacity = 0

        for f in art.fish {
            let swimmer = CALayer()
            swimmer.bounds = CGRect(origin: .zero, size: f.body.size)
            let pose = f.fish.pose(at: 0)
            swimmer.position = CGPoint(x: pose.x * art.iconSize, y: pose.y * art.iconSize)
            // Drawn facing right; a fish swimming left is mirrored inside the
            // layer that tilts, as the SwiftUI drawing was.
            let flip = CALayer()
            flip.frame = swimmer.bounds
            if f.fish.facesLeft { flip.transform = CATransform3DMakeScale(-1, 1, 1) }
            swimmer.addSublayer(flip)
            let tail = Self.pictureLayer(f.tail, pivot: f.tailPivot)
            let body = Self.pictureLayer(f.body, pivot: CGPoint(x: 0.5, y: 0.5))
            let fin = Self.pictureLayer(f.fin, pivot: f.finPivot)
            for part in [tail, body, fin] { flip.addSublayer(part) }
            (f.fish.layer == .front ? front : behind).addSublayer(swimmer)
            fishLayers.append((swimmer, tail, fin))
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A layer showing `piece`, turning about `pivot` (fractions of it).
    private static func pictureLayer(_ piece: SplashArt.Piece, pivot: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> CALayer {
        let l = CALayer()
        l.contents = piece.image
        l.bounds = CGRect(origin: .zero, size: piece.size)
        l.anchorPoint = pivot
        l.position = CGPoint(x: piece.size.width * pivot.x, y: piece.size.height * pivot.y)
        return l
    }

    /// Where the icon's centre goes: the icon and the wordmark under it make
    /// one column in the middle of the safe area, as the SwiftUI stack did.
    static func iconCentre(in area: CGRect, iconSize: CGFloat, wordmarkHeight: CGFloat) -> CGPoint {
        let column = iconSize + iconSize * 0.22 + wordmarkHeight
        return CGPoint(x: area.midX, y: area.midY - column / 2 + iconSize / 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = bounds
        stage.position = Self.iconCentre(in: bounds.inset(by: safeAreaInsets), iconSize: art.iconSize,
                                         wordmarkHeight: art.wordmark?.size.height ?? 0)
        CATransaction.commit()
    }

    /// Hands the icon's and wordmark's movements to Core Animation, timed
    /// from `start` (render-server time); with Reduce Motion, the whole
    /// splash. Once only. The fish and the exit come with `playSchool`.
    func playLogo(at start: CFTimeInterval, reduceMotion: Bool, hold: Double) {
        guard !started else { return }
        started = true
        reducedMotion = reduceMotion
        typealias T = LaunchSplash.Timing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if reduceMotion {
            let fadeIn = Self.basic("opacity", from: 0, to: 1, at: start, for: 0.2, .easeOut)
            iconLayer.add(fadeIn, forKey: "in")
            wordmarkLayer.add(fadeIn, forKey: "in")
            let out = start + T.reducedHold + hold
            for l in [iconLayer, wordmarkLayer] {
                l.add(Self.basic("opacity", from: 1, to: 0, at: out, for: T.reducedFade, .easeIn, exit: true), forKey: "out")
            }
            backdrop.add(Self.basic("opacity", from: 1, to: 0, at: out, for: T.reducedFade, .easeIn, exit: true), forKey: "out")
            return
        }

        // The icon rises into place on SwiftUI's spring (response 0.7,
        // damping 0.9), fading in on it too.
        for (key, from) in [("transform.scale", 0.8), ("opacity", 0.0)] {
            let spring = CASpringAnimation(keyPath: key)
            spring.mass = 1
            spring.stiffness = pow(2 * .pi / T.iconIn, 2)
            spring.damping = 4 * .pi * 0.9 / T.iconIn
            spring.fromValue = from
            spring.toValue = 1
            spring.duration = spring.settlingDuration
            spring.beginTime = start
            spring.fillMode = .both
            spring.isRemovedOnCompletion = false
            iconLayer.add(spring, forKey: "in \(key)")
        }

        // The wordmark settles in under it.
        wordmarkLayer.add(Self.basic("opacity", from: 0, to: 1, at: start + T.wordmarkAt, for: 0.6, .easeOut), forKey: "in")
        wordmarkLayer.add(Self.basic("transform.translation.y", from: 12, to: 0, at: start + T.wordmarkAt, for: 0.6, .easeOut), forKey: "settle")
    }

    /// Once frames are steady: the bubbles and fish, timed from `start`, and
    /// the exit at `out` (both render-server time). Once only, after
    /// `playLogo`; not with Reduce Motion, which has no fish.
    func playSchool(at start: CFTimeInterval, exitAt out: CFTimeInterval) {
        guard started, !reducedMotion, !schoolStarted else { return }
        schoolStarted = true
        typealias T = LaunchSplash.Timing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Bubbles drift up past the icon, staggered, fading as they go.
        for (i, l) in bubbleLayers.enumerated() {
            let b = SplashBubble.all[i]
            let at = start + T.iconIn * b.delay
            l.add(Self.basic("position.y", from: art.iconSize * 0.35, to: -art.iconSize * b.rise, at: at, for: T.bubbleRise, .easeOut), forKey: "rise")
            l.add(Self.basic("opacity", from: 1, to: 0, at: at, for: T.bubbleRise, .easeOut), forKey: "fade")
        }

        // The fish fade in as they start, and glide along their curves.
        for group in [behind, front] {
            group.add(Self.basic("opacity", from: 0, to: 1, at: start, for: T.fishFadeIn, .linear), forKey: "in")
        }
        let span = max(out - start, 0) + T.exit
        for (i, f) in art.fish.enumerated() {
            let (swimmer, tail, fin) = fishLayers[i]
            let swim = Self.swim(f.fish, iconSize: art.iconSize, over: span)
            for a in swim {
                a.beginTime = start
                swimmer.add(a, forKey: a.keyPath)
            }
            // A lazy sweep of the tail, about two beats a second, and a
            // slower paddle of the side fin; offset per fish so the school
            // doesn't beat in step.
            let phase = Double(f.fish.id) * 0.37
            tail.add(Self.sway(0.18, halfPeriod: .pi / 8, phase: phase), forKey: "wag")
            fin.add(Self.sway(0.45, halfPeriod: .pi / 5, phase: phase), forKey: "paddle")
        }

        // At the end the icon swells softly and everything fades into the app.
        iconLayer.add(Self.basic("transform.scale", from: 1, to: 1.35, at: out, for: T.exit, .easeInEaseOut, exit: true), forKey: "swell")
        for l in [iconLayer, wordmarkLayer, behind, front, backdrop] {
            l.add(Self.basic("opacity", from: 1, to: 0, at: out, for: T.exit, .easeInEaseOut, exit: true), forKey: "out")
        }
    }

    /// A plain animation that holds its end. One that enters holds its start
    /// until it begins, too; an exit mustn't, or it would cover the entrance.
    static func basic(_ key: String, from: Double, to: Double, at begin: CFTimeInterval, for duration: Double,
                      _ timing: CAMediaTimingFunctionName, exit: Bool = false) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.beginTime = begin
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: timing)
        a.fillMode = exit ? .forwards : .both
        a.isRemovedOnCompletion = false
        return a
    }

    /// A fish's glide, sampled from its curve: where it is and how its nose
    /// tips, both smoothed between samples.
    static func swim(_ fish: SplashFish, iconSize: CGFloat, over span: Double) -> [CAKeyframeAnimation] {
        let steps = max(2, Int(span * 20))
        var points: [NSValue] = [], tilts: [Double] = [], times: [NSNumber] = []
        for i in 0...steps {
            let t = span * Double(i) / Double(steps)
            let pose = fish.pose(at: t)
            points.append(NSValue(cgPoint: CGPoint(x: pose.x * iconSize, y: pose.y * iconSize)))
            tilts.append(pose.tilt)
            times.append(NSNumber(value: Double(i) / Double(steps)))
        }
        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = points
        let tilt = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        tilt.values = tilts
        for a in [move, tilt] {
            a.keyTimes = times
            a.calculationMode = .cubic
            a.duration = span
            a.fillMode = .both
            a.isRemovedOnCompletion = false
        }
        return [move, tilt]
    }

    /// A turn back and forth, `angle` either way, for ever.
    static func sway(_ angle: Double, halfPeriod: Double, phase: Double) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = -angle
        a.toValue = angle
        a.duration = halfPeriod
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timeOffset = phase
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return a
    }
}
#endif

/// The bubbles from the icon, rising past it and fading as they go: across,
/// as a fraction of the icon's width from its centre; how big, as a fraction
/// of the icon; how far up it goes; and how late it sets off, as a fraction
/// of the icon's rise.
enum SplashBubble {
    static let all: [(x: CGFloat, d: CGFloat, rise: CGFloat, delay: Double)] = [
        (-0.42, 0.10, 1.05, 0.00),
        ( 0.38, 0.07, 1.20, 0.08),
        (-0.20, 0.05, 1.35, 0.16),
        ( 0.48, 0.12, 0.95, 0.22),
        ( 0.12, 0.06, 1.25, 0.30),
        (-0.50, 0.06, 1.15, 0.36),
    ]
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
struct FishDrawing {
    /// Which parts to draw: the splash draws each into its own picture, so
    /// the tail and side fin can turn on their own.
    struct Parts: OptionSet {
        let rawValue: Int
        static let tail = Parts(rawValue: 1)
        static let body = Parts(rawValue: 2)
        static let sideFin = Parts(rawValue: 4)
        static let all: Parts = [.tail, .body, .sideFin]
    }

    /// Where the tail joins the body, which it swings about.
    static func tailRoot(in size: CGSize) -> CGPoint { CGPoint(x: size.width * 0.30, y: size.height / 2) }

    /// Where the side fin joins the body, which it paddles about.
    static func finBase(in size: CGSize, look: FishLook) -> CGPoint {
        let mid = size.height / 2
        return CGPoint(x: size.width * 0.70, y: mid + mid * look.depth * 0.25)
    }

    var look: FishLook
    /// The tail's swing, in radians.
    var wag: Double
    /// The side fin's paddle, -1 to 1.
    var paddle: Double

    func draw(in gc: inout GraphicsContext, size: CGSize, parts: Parts = .all) {
        let w = size.width, h = size.height, mid = h / 2
        // The body's half-height, and the room left above and below it for
        // the fins, which must stay inside the box: a canvas cuts off
        // whatever it draws past its edge.
        let half = mid * look.depth
        let k = half * 1.33                    // cubic control reach
        let root = Self.tailRoot(in: size)
        let finColor = look.fin.opacity(0.75)

        // Tail, swung about its root.
        if parts.contains(.tail) {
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
        }

        if parts.contains(.body) {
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
        }

        // The side fin, paddling.
        if parts.contains(.sideFin) {
        let base = Self.finBase(in: size, look: look)
        var pect = Path()
        pect.move(to: base)
        pect.addQuadCurve(to: CGPoint(x: base.x - w * 0.16, y: base.y + h * 0.10), control: CGPoint(x: base.x - w * 0.05, y: base.y - h * 0.06))
        pect.addQuadCurve(to: base, control: CGPoint(x: base.x - w * 0.08, y: base.y + h * 0.16))
        let flap = CGAffineTransform(translationX: base.x, y: base.y).rotated(by: paddle * 0.45).translatedBy(x: -base.x, y: -base.y)
        gc.fill(pect.applying(flap), with: .color(.white.opacity(0.55)))
        gc.stroke(pect.applying(flap), with: .color(look.top.opacity(0.6)), lineWidth: max(0.5, w * 0.008))
        }

        guard parts.contains(.body) else { return }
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
        if counting { Launch.mark("main thread during splash: \(tally.summary)") }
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
