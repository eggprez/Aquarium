//  The intro's animations (Core/IntroAnimation.swift, drawn by
//  Views/IntroAnimations.swift): which screen and path gets which, the beats
//  of each loop, the still moment, the debug argument that runs or pins
//  them, the Hello World languages, the channel and icon reels, the clocks
//  the drawings read, and that every one of them draws something at every
//  beat, in light and in dark.
//
//  The drawing test also saves each frame as a PNG in the app's temporary
//  folder (`IntroFrames/`, the path is printed), to look at by eye.

import XCTest
import SwiftUI
@testable import Aquarium

@MainActor
final class IntroAnimationTests: XCTestCase {

    // MARK: - Which animation a screen gets

    func testEachScreenGetsTheAnimationAgreed() {
        typealias A = IntroAnimation
        XCTAssertEqual(A.animation(for: .mode, advanced: false), .fishWelcome)
        XCTAssertEqual(A.animation(for: .mode, advanced: true), .fishWelcome)
        XCTAssertEqual(A.animation(for: .quality, advanced: false), .qualityBuffering)
        XCTAssertEqual(A.animation(for: .quality, advanced: true), .qualityHandOver)
        XCTAssertEqual(A.animation(for: .downloads, advanced: false), .downloadOffline)
        XCTAssertEqual(A.animation(for: .downloads, advanced: true), .downloadConverted)
        for advanced in [false, true] {
            XCTAssertEqual(A.animation(for: .languages, advanced: advanced), .languages)
            XCTAssertEqual(A.animation(for: .appearance, advanced: advanced), .appearance)
            XCTAssertEqual(A.animation(for: .liveTV, advanced: advanced), .channelSurfing)
            XCTAssertEqual(A.animation(for: .seerr, advanced: advanced), .seerrRequest)
            XCTAssertEqual(A.animation(for: .audioSync, advanced: advanced), .audioSync)
        }
    }

    func testThereAreFifteenAndEveryOneIsShownSomewhere() {
        // Ten on the first-run intro's screens, five on the Apple TV's audio
        // sync walkthrough.
        XCTAssertEqual(IntroAnimation.allCases.count, 15)
        var shown = Set<IntroAnimation>()
        for advanced in [false, true] {
            for step in Intro.steps(advanced: advanced, downloads: true, audioSync: true) {
                shown.insert(IntroAnimation.animation(for: step, advanced: advanced))
            }
        }
        for card in AudioSyncIntro.cards { shown.insert(IntroAnimation.animation(for: card)) }
        XCTAssertEqual(shown, Set(IntroAnimation.allCases))
    }

    // MARK: - Beats

    func testEveryLoopIsMadeOfNamedBeatsThatAddUp() {
        for a in IntroAnimation.allCases {
            XCTAssertGreaterThan(a.beats.count, 2, "\(a)")
            XCTAssertEqual(Set(a.beats.map(\.name)).count, a.beats.count, "\(a) names a beat twice")
            XCTAssertTrue(a.beats.allSatisfy { $0.length > 0 }, "\(a) has an empty beat")
            XCTAssertEqual(a.length, a.beats.reduce(0) { $0 + $1.length }, accuracy: 1e-9)
            // Long enough to read, short enough to come round while someone is on the screen.
            XCTAssertGreaterThanOrEqual(a.length, 7, "\(a)")
            XCTAssertLessThanOrEqual(a.length, 12, "\(a)")
        }
    }

    func testABeatStartsWhereTheOnesBeforeItEnd() {
        let a = IntroAnimation.qualityBuffering
        XCTAssertEqual(a.start(of: "playing"), 0)
        XCTAssertEqual(a.start(of: "slowing") ?? -1, 2.0, accuracy: 1e-9)
        XCTAssertEqual(a.start(of: "buffering") ?? -1, 3.2, accuracy: 1e-9)
        XCTAssertNil(a.start(of: "no such beat"))
    }

    func testTheLoopComesRound() {
        let a = IntroAnimation.fishWelcome
        XCTAssertEqual(a.looped(0), 0)
        XCTAssertEqual(a.looped(a.length + 1.5), 1.5, accuracy: 1e-9)
        XCTAssertEqual(a.looped(-1), a.length - 1, accuracy: 1e-9)
        XCTAssertEqual(a.looped(.infinity), 0)
        XCTAssertEqual(a.moment(at: a.length * 3 + 0.1).beat, "swimIn")
    }

    func testTheMomentIsTheBeatAndHowFarThroughIt() {
        let a = IntroAnimation.downloadOffline
        var m = a.moment(at: 0.5)
        XCTAssertEqual(m.beat, "idle")
        XCTAssertEqual(m.progress, 0.5, accuracy: 1e-9)
        m = a.moment(at: 1.5 + 1.3)
        XCTAssertEqual(m.beat, "downloading")
        XCTAssertEqual(m.progress, 0.5, accuracy: 1e-9)
        for b in a.beats {
            let start = a.start(of: b.name)!
            XCTAssertEqual(a.moment(at: start + b.length / 2).beat, b.name)
        }
    }

    func testProgressIsNothingBeforeABeatAndWholeAfterIt() {
        let a = IntroAnimation.seerrRequest
        let start = a.start(of: "waiting")!
        XCTAssertEqual(a.progress(of: "waiting", at: 0), 0)
        XCTAssertEqual(a.progress(of: "waiting", at: start + 0.9), 0.5, accuracy: 1e-9)
        XCTAssertEqual(a.progress(of: "waiting", at: start + 5), 1)
        // The next time round it is back to nothing.
        XCTAssertEqual(a.progress(of: "waiting", at: a.length + 0.1), 0)
    }

    func testTheStillMomentShowsWhatEachIsAbout() {
        let expected: [IntroAnimation: String] = [
            .fishWelcome: "settled", .qualityBuffering: "buffering", .qualityHandOver: "preparing",
            .downloadOffline: "playing", .downloadConverted: "landed", .languages: "en",
            .appearance: "toDark", .channelSurfing: "ch4", .seerrRequest: "onItsWay", .audioSync: "off",
            .syncWhy: "late", .syncSetUp: "code", .syncRun: "r24", .syncResult: "sync", .syncWarning: "beat1",
        ]
        for a in IntroAnimation.allCases {
            XCTAssertLessThan(a.stillAt, a.length, "\(a)")
            XCTAssertEqual(a.moment(at: a.stillAt).beat, expected[a], "\(a)")
        }
    }

    // MARK: - Running or still

    func testItRunsUnlessMotionIsReducedOrAUITestIsWatching() {
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: false, argument: nil), .running)
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: true, isUITest: false, argument: nil), .still(nil))
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: true, argument: nil), .still(nil))
    }

    func testTheDebugArgumentRunsItOrPinsIt() {
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: true, isUITest: true, argument: "run"), .running)
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: true, argument: "RUN"), .running)
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: false, argument: "3.5"), .still(3.5))
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: true, argument: "0"), .still(0))
        // Nonsense is ignored.
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: true, argument: "soon"), .still(nil))
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: false, argument: "-2"), .running)
        XCTAssertEqual(IntroArtPlayback.decide(reduceMotion: false, isUITest: false, argument: ""), .running)
    }

    func testWhatAUITestReadsOffTheSlot() {
        XCTAssertEqual(IntroArtPlayback.running.label, "running")
        XCTAssertEqual(IntroArtPlayback.still(nil).label, "still")
        XCTAssertEqual(IntroArtPlayback.still(3.5).label, "still 3.5")
    }

    // MARK: - Hello World

    func testTheLanguagesAreEnglishThenTheSixInOrder() {
        XCTAssertEqual(IntroHello.all.map(\.code), ["en", "zh", "hi", "es", "fr", "ar", "bn"])
        XCTAssertEqual(IntroHello.all.map(\.name), ["English", "Mandarin", "Hindi", "Spanish", "French", "Arabic", "Bengali"])
        XCTAssertEqual(IntroHello.all.first?.screen, "Hello World")
        XCTAssertEqual(IntroHello.all.filter(\.rightToLeft).map(\.code), ["ar"])
        XCTAssertEqual(Set(IntroHello.all.map(\.screen)).count, 7)
        XCTAssertEqual(Set(IntroHello.all.map(\.spoken)).count, 7)
    }

    /// Each greeting is in its own script, not a transliteration, and the
    /// bubble's word is how the screen's line starts.
    func testEachGreetingIsWrittenInItsOwnScript() {
        let scripts: [String: ClosedRange<UInt32>] = [
            "zh": 0x4E00...0x9FFF, "hi": 0x0900...0x097F, "ar": 0x0600...0x06FF, "bn": 0x0980...0x09FF,
        ]
        for hello in IntroHello.all {
            XCTAssertTrue(hello.screen.hasPrefix(hello.spoken), "\(hello.name): the bubble and the screen disagree")
            for text in [hello.screen, hello.spoken] {
                let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.nonBaseCharacters.contains($0) }
                XCTAssertFalse(letters.isEmpty)
                if let range = scripts[hello.code] {
                    XCTAssertTrue(letters.allSatisfy { range.contains($0.value) }, "\(hello.name): \(text) leaves its script")
                } else {
                    XCTAssertTrue(letters.allSatisfy { $0.value < 0x250 }, "\(hello.name): \(text) isn't Latin")
                }
            }
        }
    }

    func testTheLanguageUpChangesInStepAndComesRound() {
        XCTAssertEqual(IntroHello.showing(at: 0).index, 0)
        XCTAssertEqual(IntroHello.showing(at: IntroHello.each - 0.01).index, 0)
        XCTAssertEqual(IntroHello.showing(at: IntroHello.each + 0.01).index, 1)
        XCTAssertEqual(IntroHello.showing(at: IntroHello.each * 5.5).index, 5)
        XCTAssertEqual(IntroHello.showing(at: IntroHello.each * 5.5).progress, 0.5, accuracy: 1e-9)
        XCTAssertEqual(IntroHello.showing(at: IntroHello.each * 7 + 0.1).index, 0)
        // The animation's beats are the languages, one each.
        XCTAssertEqual(IntroAnimation.languages.beats.map(\.name), IntroHello.all.map(\.code))
        XCTAssertEqual(IntroAnimation.languages.length, IntroHello.each * 7, accuracy: 1e-9)
    }

    // MARK: - Channels and icons

    func testTheTelevisionStepsThroughItsChannelsAndComesRound() {
        XCTAssertEqual(IntroChannel.all.map(\.number), [4, 5, 6, 7])
        XCTAssertEqual(IntroChannel.showing(at: 0.1).index, 0)
        XCTAssertEqual(IntroChannel.showing(at: IntroChannel.each * 2.5).index, 2)
        XCTAssertEqual(IntroChannel.showing(at: IntroChannel.each * 4 + 0.1).index, 0)
        XCTAssertEqual(IntroAnimation.channelSurfing.length, IntroChannel.each * 4, accuracy: 1e-9)
    }

    func testTheIconReelStartsOnTheirsAndEndsBackOnIt() {
        XCTAssertEqual(IntroIconReel.names(current: "IconPreview").first, "IconPreview")
        // Someone already on one of the alternates doesn't see it twice.
        let gold = IntroIconReel.names(current: "IconPreview-Gold")
        XCTAssertEqual(gold.first, "IconPreview-Gold")
        XCTAssertEqual(Set(gold).count, gold.count)

        XCTAssertEqual(IntroIconReel.showing(at: 0, count: 5).from, 0)
        XCTAssertEqual(IntroIconReel.showing(at: 0, count: 5).flip, 0)
        let third = IntroIconReel.showing(at: 0.5, count: 5)
        XCTAssertEqual(third.from, 2)
        XCTAssertEqual(third.to, 3)
        let last = IntroIconReel.showing(at: 1, count: 5)
        XCTAssertEqual(last.from, 4)
        XCTAssertEqual(last.to, 0, "the last turn is back to the first icon")
        XCTAssertEqual(last.flip, 1)
        XCTAssertEqual(IntroIconReel.showing(at: 0.5, count: 1).to, 0)
    }

    /// Only an iPhone and an iPad can change their icon: there the
    /// appearance animation ends by turning through a few; on a Mac and an
    /// Apple TV it shows light and dark and nothing about icons.
    func testTheIconTurnsOnlyWhereItCanBeChanged() {
        let beats = IntroAnimation.appearance.beats.map(\.name)
        #if os(iOS)
        XCTAssertTrue(IntroIconReel.offered)
        XCTAssertEqual(IntroIconReel.names(current: "IconPreview").count, 5)
        XCTAssertEqual(beats.last, "icons")
        #else
        XCTAssertFalse(IntroIconReel.offered)
        XCTAssertEqual(IntroIconReel.names(current: "IconPreview"), ["IconPreview"])
        XCTAssertFalse(beats.contains("icons"))
        #endif
        XCTAssertEqual(Array(beats.prefix(4)), ["light", "toDark", "dark", "toLight"])
    }

    /// The pictures the fish gather round and the reel turns through. A Mac
    /// draws its own application icon instead (the catalog's pictures are
    /// made for iPhone, iPad and Apple TV).
    func testTheIconPicturesAreInTheApp() {
        #if canImport(UIKit)
        for name in IntroIconReel.names(current: LaunchSplash.iconImageName) {
            XCTAssertNotNil(UIImage(named: name), name)
        }
        #else
        XCTAssertEqual(IntroIconReel.names(current: LaunchSplash.iconImageName).count, 1)
        XCTAssertGreaterThan(NSApplication.shared.applicationIconImage.size.width, 0)
        #endif
    }

    // MARK: - Clocks

    func testTheBufferingFilmStopsWhileItBuffersAndTheHandOverNeverDoes() {
        let a = IntroAnimation.qualityBuffering
        let stall = a.start(of: "buffering")!, resume = a.start(of: "playingLow")!
        XCTAssertEqual(IntroClock.bufferingFilm(at: 1), 1, accuracy: 1e-9)
        XCTAssertEqual(IntroClock.bufferingFilm(at: stall + 0.5), IntroClock.bufferingFilm(at: resume - 0.1), accuracy: 1e-9)
        XCTAssertGreaterThan(IntroClock.bufferingFilm(at: resume + 1), IntroClock.bufferingFilm(at: resume))
        // What plays in a loop is a whole number of the film's 3.25 s swims,
        // so the loop ends where it began.
        let played = IntroClock.bufferingFilm(at: a.length - 1e-9)
        XCTAssertEqual(played / 3.25, (played / 3.25).rounded(), accuracy: 1e-6)

        var before = -1.0
        for t in stride(from: 0.0, to: IntroAnimation.qualityHandOver.length, by: 0.1) {
            let now = IntroClock.handOverFilm(at: t)
            XCTAssertGreaterThan(now, before, "the hand-over film stopped at \(t)")
            before = now
        }
    }

    func testTheBeepStartsLateIsBroughtInAndStaysIn() {
        let a = IntroAnimation.audioSync
        XCTAssertEqual(IntroClock.audioLag(at: 1), 0.3, accuracy: 1e-9)
        var before = 1.0
        for t in stride(from: 0.0, to: a.start(of: "reset")!, by: 0.05) {
            let lag = IntroClock.audioLag(at: t)
            XCTAssertLessThanOrEqual(lag, before + 1e-9, "the lag grew at \(t)")
            XCTAssertGreaterThanOrEqual(lag, 0)
            before = lag
        }
        XCTAssertEqual(IntroClock.audioLag(at: a.start(of: "inStep")! + 1), 0, accuracy: 1e-9)
        // It ends the loop where it starts it.
        XCTAssertEqual(IntroClock.audioLag(at: a.length - 1e-6), 0.3, accuracy: 1e-3)
    }

    func testTheDelayReadoutCountsTheNudges() {
        let a = IntroAnimation.audioSync
        let nudging = a.start(of: "nudging")!
        XCTAssertEqual(IntroClock.audioCorrectionMs(at: 1), 0)
        XCTAssertEqual(IntroClock.audioCorrectionMs(at: nudging + 0.5), 100)
        XCTAssertEqual(IntroClock.audioCorrectionMs(at: nudging + 1.5), 200)
        XCTAssertEqual(IntroClock.audioCorrectionMs(at: nudging + 2.5), 300)
        XCTAssertEqual(IntroClock.audioCorrectionMs(at: a.start(of: "inStep")! + 1), 300)
        XCTAssertEqual(IntroClock.audioCorrectionMs(at: a.length - 0.1), 0)
    }

    // MARK: - The audio sync walkthrough's clocks

    func testTheRunGoesThroughTheTVsOwnOrderDarkAtEachChange() {
        XCTAssertEqual(IntroSyncRun.rates, PlayerModel.DelayRate.runOrder.map(\.fps))
        let each = IntroSyncRun.each
        for (i, _) in IntroSyncRun.rates.enumerated() {
            let begin = Double(i) * each
            let dark = IntroSyncRun.state(at: begin + IntroSyncRun.blank / 2)
            XCTAssertEqual(dark.rate, i)
            XCTAssertTrue(dark.dark, "rate \(i) doesn't start dark")
            XCTAssertEqual(dark.counted, 0)
            let early = IntroSyncRun.state(at: begin + IntroSyncRun.blank + 0.01)
            XCTAssertFalse(early.dark)
            XCTAssertEqual(early.counted, 1)
            let late = IntroSyncRun.state(at: begin + each - 0.01)
            XCTAssertEqual(late.counted, IntroSyncRun.beatsPerRate, "rate \(i) ends short of its beats")
        }
        let done = IntroSyncRun.state(at: IntroAnimation.syncRun.start(of: "done")! + 0.1)
        XCTAssertNil(done.rate)
    }

    func testTheCountedBeatsOnlyGoUpWithinARate() {
        var last = (rate: -1, counted: 0)
        for t in stride(from: 0.0, to: IntroAnimation.syncRun.start(of: "done")!, by: 0.03) {
            let s = IntroSyncRun.state(at: t)
            guard let rate = s.rate else { continue }
            if rate == last.rate { XCTAssertGreaterThanOrEqual(s.counted, last.counted, "at \(t)") }
            last = (rate, s.counted)
        }
    }

    func testTheFirstCardsBeepIsLateWhileMeasuredThenInStep() {
        let a = IntroAnimation.syncWhy
        XCTAssertEqual(IntroClock.syncWhyLag(at: 1), IntroClock.syncWhyLagStart, accuracy: 1e-9)
        XCTAssertEqual(IntroClock.syncWhyLag(at: a.start(of: "measure")! + 1), IntroClock.syncWhyLagStart, accuracy: 1e-9)
        XCTAssertEqual(IntroClock.syncWhyLag(at: a.start(of: "inStep")! + 1.5), 0, accuracy: 1e-9)
        XCTAssertEqual(IntroClock.syncWhyLag(at: a.length - 1e-6), IntroClock.syncWhyLagStart, accuracy: 1e-3)
    }

    func testTheSyncTabIsPressedUpToThePhonesNumber() {
        let a = IntroAnimation.syncResult
        let target = IntroSyncRun.results.first { $0.fps == 24 }!.ms
        XCTAssertEqual(IntroClock.syncResultSteps.reduce(0, +), target, "the presses don't reach the 24 fps number")
        XCTAssertEqual(IntroClock.syncResultValue(at: 0.5), 0)
        var before = 0
        for t in stride(from: a.start(of: "sync")!, to: a.start(of: "reset")!, by: 0.05) {
            let v = IntroClock.syncResultValue(at: t)
            XCTAssertGreaterThanOrEqual(v, before, "the reading fell at \(t)")
            before = v
        }
        XCTAssertEqual(IntroClock.syncResultValue(at: a.start(of: "set")! + 0.5), target)
        XCTAssertEqual(IntroClock.syncResultValue(at: a.length - 0.05), 0)
        XCTAssertEqual(Set(IntroSyncRun.results.map(\.fps)), Set(IntroSyncRun.rates))
    }

    func testTheWarningBeatsOnceASecond() {
        let a = IntroAnimation.syncWarning
        XCTAssertTrue(a.beats.allSatisfy { $0.length == 1 }, "the warning's beats aren't a second each")
    }

    // MARK: - Drawn

    /// Every animation, at the middle of every beat and at its still moment,
    /// in light and dark, comes out as a picture with something in it.
    func testEveryAnimationDrawsSomethingAtEveryBeat() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("IntroFrames", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("Intro frames: \(folder.path)")

        for a in IntroAnimation.allCases {
            var moments: [(String, Double)] = [("still", a.stillAt)]
            for b in a.beats { moments.append((b.name, a.start(of: b.name)! + b.length / 2)) }
            for (name, time) in moments {
                for scheme in [ColorScheme.light, .dark] {
                    let card = ZStack {
                        Theme.background
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accent.opacity(0.14))
                        IntroAnimationFrame(animation: a, time: time, iconName: LaunchSplash.iconImageName)
                    }
                    .frame(width: 345, height: 170)
                    .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.cgImage, "\(a) \(name) drew nothing")
                    XCTAssertGreaterThan(Self.distinctColours(in: image), 12, "\(a) at \(name) (\(scheme)) is blank")
                    let file = folder.appendingPathComponent("\(a.rawValue)-\(scheme == .dark ? "dark" : "light")-\(name).png")
                    if let out = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) {
                        CGImageDestinationAddImage(out, image, nil)
                        CGImageDestinationFinalize(out)
                    }
                }
            }
        }
    }

    /// Not a check: every animation drawn frame by frame, thirty a second
    /// for one loop, into `IntroFilm/<animation>-<light|dark>/0001.png` in
    /// the temporary folder (the path is printed), to be joined into a
    /// video (`ffmpeg -framerate 30 -i %04d.png`). Skipped unless asked for:
    /// `TEST_RUNNER_AQUARIUM_FILM_INTRO=1 Tools/run-tests.sh unit --only
    /// AquariumTests/IntroAnimationTests/testFilmEveryAnimation`.
    func testFilmEveryAnimation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AQUARIUM_FILM_INTRO"] == "1",
                          "only when filming the intro's animations")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("IntroFilm", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        print("Intro film: \(folder.path)")
        // The slot's size on each platform.
        #if os(tvOS)
        let size = CGSize(width: 1100, height: 260), schemes = [ColorScheme.dark]
        #elseif os(macOS)
        let size = CGSize(width: 512, height: 170), schemes = [ColorScheme.light, .dark]
        #else
        let size = CGSize(width: 354, height: 170), schemes = [ColorScheme.light, .dark]
        #endif
        for a in IntroAnimation.allCases {
            for scheme in schemes {
                let out = folder.appendingPathComponent("\(a.rawValue)-\(scheme == .dark ? "dark" : "light")", isDirectory: true)
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                for frame in 0..<Int((a.length * 30).rounded()) {
                    let card = ZStack {
                        Theme.background
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accent.opacity(0.14))
                        IntroAnimationFrame(animation: a, time: Double(frame) / 30, iconName: LaunchSplash.iconImageName)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .frame(width: size.width, height: size.height)
                    .padding(12)
                    .background(Theme.background)
                    .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.cgImage)
                    let file = out.appendingPathComponent(String(format: "%04d.png", frame + 1))
                    if let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) {
                        CGImageDestinationAddImage(dest, image, nil)
                        CGImageDestinationFinalize(dest)
                    }
                }
            }
        }
    }

    /// How many different colours a coarse sample of the picture holds: a
    /// blank card has two or three.
    private static func distinctColours(in image: CGImage) -> Int {
        let w = 69, h = 34
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var seen = Set<UInt32>()
        for i in stride(from: 0, to: pixels.count, by: 4) {
            // To 4 bits a channel, so a gradient's every step doesn't count.
            seen.insert(UInt32(pixels[i] >> 4) << 8 | UInt32(pixels[i + 1] >> 4) << 4 | UInt32(pixels[i + 2] >> 4))
        }
        return seen.count
    }
}
