//  The small looping animations at the top of each intro screen: which one a
//  screen gets, how long each part of it lasts, and whether it runs or holds
//  still. `Views/IntroAnimations.swift` draws them; this file is the part
//  that can be reasoned about (and tested) without drawing anything.
//
//  Each animation is a short story told in beats, one after another, and
//  then it starts again. A drawing is a pure function of the time into the
//  loop, so any moment can be drawn on its own: the still frame under Reduce
//  Motion and in UI tests is just the animation at `stillAt`.

import Foundation

/// One named part of an animation's loop.
struct IntroBeat: Equatable, Sendable {
    let name: String
    let length: Double
}

enum IntroAnimation: String, CaseIterable, Identifiable, Sendable {
    /// The splash's fish swim in and settle round the app icon.
    case fishWelcome
    /// A stream stalls on a slow connection, then steps down and plays.
    case qualityBuffering
    /// The connection slows, nothing stalls, and a lower-quality clip slots
    /// in behind the one playing.
    case qualityHandOver
    /// Download tapped, the ring fills, aeroplane mode, the film still plays.
    case downloadOffline
    /// The original arrives big; the converted one is squeezed first.
    case downloadConverted
    /// "Hello World" on a screen and in a speech bubble, language by language.
    case languages
    /// A small Home changes from light to dark and back, each spreading out
    /// from its theme button, then (where the icon can
    /// be changed) the icon flips through a few alternates.
    case appearance
    /// A small TV flips through channels over a scrolling guide.
    case channelSurfing
    /// A missing film is found, requested, and drops into the library.
    case seerrRequest
    /// A flash and a beep out of step, nudged until they line up.
    case audioSync
    // The Apple TV's audio sync walkthrough (Core/AudioSyncIntro.swift), a
    // card each.
    /// The TV flashes, the soundbar's beep arrives late; the Apple TV can't
    /// hear it, so an iPhone times the gap; then the two are in step.
    case syncWhy
    /// The phone is carried to the seat and raised, the TV comes into its
    /// frame, and the code in the screen's corner is read.
    case syncSetUp
    /// The TV steps through 60, 24, 50, 25 and 30 fps, dark for a moment at
    /// each change, while the phone ticks off five beats a rate.
    case syncRun
    /// The phone lists a number a rate; one is set on the TV's Sync tab.
    case syncResult
    /// A beep and a flash once a second, under a warning sign.
    case syncWarning

    var id: String { rawValue }

    /// The animation for a screen. Streaming quality and downloads tell a
    /// different story on each path; the rest are the same on both.
    static func animation(for step: IntroStep, advanced: Bool) -> IntroAnimation {
        switch step {
        case .mode: .fishWelcome
        case .quality: advanced ? .qualityHandOver : .qualityBuffering
        case .downloads: advanced ? .downloadConverted : .downloadOffline
        case .languages: .languages
        case .appearance: .appearance
        case .liveTV: .channelSurfing
        case .seerr: .seerrRequest
        case .audioSync: .audioSync
        }
    }

    /// The animation for a card of the audio sync walkthrough.
    static func animation(for card: AudioSyncCard) -> IntroAnimation {
        switch card {
        case .why: .syncWhy
        case .setUp: .syncSetUp
        case .run: .syncRun
        case .result: .syncResult
        case .warning: .syncWarning
        }
    }

    /// The loop, in order.
    var beats: [IntroBeat] {
        func b(_ name: String, _ length: Double) -> IntroBeat { IntroBeat(name: name, length: length) }
        switch self {
        case .fishWelcome:
            return [b("swimIn", 2.6), b("settled", 4.4), b("swimOff", 2.0)]
        case .qualityBuffering:
            return [b("playing", 2.0), b("slowing", 1.2), b("buffering", 2.6), b("stepDown", 0.9),
                    b("playingLow", 2.5), b("recover", 0.8)]
        case .qualityHandOver:
            return [b("playing", 2.0), b("slowing", 1.2), b("preparing", 2.4), b("handOver", 1.2),
                    b("playingNew", 2.4), b("recover", 0.8)]
        case .downloadOffline:
            return [b("idle", 1.0), b("tap", 0.5), b("downloading", 2.6), b("done", 0.7),
                    b("aeroplane", 1.4), b("playing", 3.0), b("reset", 0.8)]
        case .downloadConverted:
            return [b("ready", 0.8), b("squeeze", 1.8), b("travel", 1.8), b("landed", 2.8), b("reset", 0.8)]
        case .languages:
            return IntroHello.all.map { b($0.code, IntroHello.each) }
        case .appearance:
            // Only an iPhone and an iPad have other icons to turn through.
            return IntroIconReel.offered
                ? [b("light", 1.0), b("toDark", 1.4), b("dark", 1.2), b("toLight", 1.4), b("icons", 4.0)]
                : [b("light", 1.6), b("toDark", 1.6), b("dark", 2.2), b("toLight", 1.6)]
        case .channelSurfing:
            return IntroChannel.all.map { b("ch\($0.number)", IntroChannel.each) }
        case .seerrRequest:
            return [b("typing", 1.6), b("found", 1.0), b("tap", 0.5), b("waiting", 1.8), b("onItsWay", 1.8),
                    b("drop", 1.4), b("inLibrary", 2.1), b("reset", 0.8)]
        case .audioSync:
            return [b("off", 3.0), b("nudging", 3.0), b("inStep", 3.0), b("reset", 1.0)]
        case .syncWhy:
            return [b("late", 3.6), b("measure", 3.0), b("inStep", 2.6), b("reset", 0.8)]
        case .syncSetUp:
            return [b("carry", 2.2), b("frame", 2.4), b("code", 2.6), b("steady", 1.6), b("reset", 0.8)]
        case .syncRun:
            return IntroSyncRun.rates.map { b("r\($0)", IntroSyncRun.each) } + [b("done", 1.0)]
        case .syncResult:
            return [b("list", 2.4), b("choose", 1.2), b("sync", 3.2), b("set", 1.6), b("reset", 0.8)]
        case .syncWarning:
            return (1...8).map { b("beat\($0)", 1.0) }
        }
    }

    /// The whole loop, in seconds.
    var length: Double { beats.reduce(0) { $0 + $1.length } }

    /// The moment that best shows what the animation is about: what is drawn
    /// when it can't move (Reduce Motion, a UI test).
    var stillAt: Double {
        switch self {
        case .fishWelcome: 4.6
        case .qualityBuffering: 4.4
        case .qualityHandOver: 5.5
        case .downloadOffline: 7.4
        case .downloadConverted: 5.6
        case .languages: 0.8
        // Part way through the change, so both themes are in the picture.
        case .appearance: IntroIconReel.offered ? 1.66 : 2.35
        case .channelSurfing: 1.2
        case .seerrRequest: 6.0
        case .audioSync: 1.32
        // Mid-beep, the gap between flash and sound in view.
        case .syncWhy: 1.32
        case .syncSetUp: 5.6
        // Part way through the second rate, the first ticked off.
        case .syncRun: IntroSyncRun.each * 1.75
        case .syncResult: 5.0
        case .syncWarning: 0.26
        }
    }

    /// When a beat starts, in seconds into the loop; nil for a name the
    /// animation doesn't have.
    func start(of beat: String) -> Double? {
        var at = 0.0
        for b in beats {
            if b.name == beat { return at }
            at += b.length
        }
        return nil
    }

    /// `time` folded into one loop: the animation repeats for ever.
    func looped(_ time: Double) -> Double {
        let total = length
        guard total > 0, time.isFinite else { return 0 }
        let r = time.truncatingRemainder(dividingBy: total)
        return r < 0 ? r + total : r
    }

    /// The beat playing at `time`, and how far through it (0 up to 1).
    func moment(at time: Double) -> (beat: String, progress: Double) {
        var t = looped(time)
        for b in beats {
            if t < b.length { return (b.name, b.length > 0 ? t / b.length : 0) }
            t -= b.length
        }
        return (beats.last?.name ?? "", 1)
    }

    /// How far through a beat the loop is at `time`: 0 before it, rising to
    /// 1 across it, 1 after. The drawings are built from these ramps.
    func progress(of beat: String, at time: Double) -> Double {
        guard let begin = start(of: beat), let b = beats.first(where: { $0.name == beat }) else {
            assertionFailure("\(rawValue) has no beat called \(beat)")
            return 0
        }
        let t = looped(time)
        guard b.length > 0 else { return t >= begin ? 1 : 0 }
        return min(1, max(0, (t - begin) / b.length))
    }
}

// MARK: - Running or still

/// Whether an animation moves, or holds one moment.
enum IntroArtPlayback: Equatable, Sendable {
    case running
    /// Held at this many seconds into the loop; nil is the animation's own
    /// `stillAt`.
    case still(Double?)

    /// What to do. Reduce Motion and a UI test hold the animation at its
    /// still moment. The debug launch argument `TestLaunch.introArt`
    /// (`-AquariumTestIntroArt run`, or a number of seconds to pin every
    /// animation at) overrides both, and is never read in a release build.
    static func decide(reduceMotion: Bool, isUITest: Bool, argument: String?) -> IntroArtPlayback {
        if let raw = argument?.trimmingCharacters(in: .whitespaces).lowercased(), !raw.isEmpty {
            if raw == "run" { return .running }
            if let at = Double(raw), at.isFinite, at >= 0 { return .still(at) }
        }
        return reduceMotion || isUITest ? .still(nil) : .running
    }

    /// `decide`, with the debug argument read from this launch.
    static func now(reduceMotion: Bool) -> IntroArtPlayback {
        #if DEBUG
        return decide(reduceMotion: reduceMotion, isUITest: TestRuntime.isUITest,
                      argument: TestLaunch.argument(TestLaunch.introArt))
        #else
        return decide(reduceMotion: reduceMotion, isUITest: false, argument: nil)
        #endif
    }

    /// For a UI test to read off the slot: "still", "still 3.5" or "running".
    var label: String {
        switch self {
        case .running: "running"
        case .still(nil): "still"
        case .still(let at?): "still \(at)"
        }
    }
}

// MARK: - Hello World

/// "Hello World" in one language: the words on the screen (the subtitles)
/// and the greeting in the speech bubble (the sound).
struct IntroHello: Equatable, Sendable {
    /// ISO 639-1.
    let code: String
    let name: String
    /// On the screen.
    let screen: String
    /// In the bubble.
    let spoken: String
    let rightToLeft: Bool

    /// Seconds each language stays up.
    static let each: Double = 1.6

    /// English first, then the six most spoken languages after it, in the
    /// order Scott gave: Mandarin, Hindi, Spanish, French, Arabic, Bengali.
    static let all: [IntroHello] = [
        IntroHello(code: "en", name: "English", screen: "Hello World", spoken: "Hello", rightToLeft: false),
        IntroHello(code: "zh", name: "Mandarin", screen: "你好，世界", spoken: "你好", rightToLeft: false),
        IntroHello(code: "hi", name: "Hindi", screen: "नमस्ते दुनिया", spoken: "नमस्ते", rightToLeft: false),
        IntroHello(code: "es", name: "Spanish", screen: "Hola Mundo", spoken: "Hola", rightToLeft: false),
        IntroHello(code: "fr", name: "French", screen: "Bonjour le monde", spoken: "Bonjour", rightToLeft: false),
        IntroHello(code: "ar", name: "Arabic", screen: "مرحبا بالعالم", spoken: "مرحبا", rightToLeft: true),
        IntroHello(code: "bn", name: "Bengali", screen: "হ্যালো ওয়ার্ল্ড", spoken: "হ্যালো", rightToLeft: false),
    ]

    /// Which language is up at `time`, looping, and how far through its turn.
    static func showing(at time: Double) -> (index: Int, progress: Double) {
        let total = each * Double(all.count)
        guard time.isFinite else { return (0, 0) }
        var t = time.truncatingRemainder(dividingBy: total)
        if t < 0 { t += total }
        let index = min(all.count - 1, Int(t / each))
        return (index, (t - Double(index) * each) / each)
    }
}

// MARK: - Channels

/// One channel the little television lands on.
struct IntroChannel: Equatable, Sendable {
    enum Picture: Sendable { case reef, sunset, match, weather }
    let number: Int
    let picture: Picture

    /// Seconds on each channel.
    static let each: Double = 2.25
    static let all: [IntroChannel] = [
        IntroChannel(number: 4, picture: .reef),
        IntroChannel(number: 5, picture: .sunset),
        IntroChannel(number: 6, picture: .match),
        IntroChannel(number: 7, picture: .weather),
    ]

    static func showing(at time: Double) -> (index: Int, progress: Double) {
        let total = each * Double(all.count)
        guard time.isFinite else { return (0, 0) }
        var t = time.truncatingRemainder(dividingBy: total)
        if t < 0 { t += total }
        let index = min(all.count - 1, Int(t / each))
        return (index, (t - Double(index) * each) / each)
    }
}

// MARK: - The icon reel

/// The icons the appearance animation turns through: the one on the Home
/// Screen now, a few of the alternates, and back.
enum IntroIconReel {
    /// Whether this device can change its icon at all: an iPhone and an
    /// iPad can; a Mac and an Apple TV can't, so their animation leaves the
    /// icon out and shows only light and dark.
    static var offered: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// Asset-catalog pictures (the Settings › App Icon previews).
    static var alternates: [String] {
        offered ? ["IconPreview-Gold", "IconPreview-Neon", "IconPreview-Jelly", "IconPreview-Popcorn"] : []
    }

    static func names(current: String) -> [String] {
        [current] + alternates.filter { $0 != current }
    }

    /// Where the reel is, `progress` (0 to 1) through its beat: the icon it
    /// is turning from, the one it is turning to, and how far over (0 to 1;
    /// each turn is quick, then the new icon rests). The last turn is back
    /// to the first, so the loop closes.
    static func showing(at progress: Double, count: Int) -> (from: Int, to: Int, flip: Double) {
        guard count > 1 else { return (0, 0, 0) }
        let x = min(max(progress, 0), 0.999_999) * Double(count)
        let i = Int(x)
        return (i, (i + 1) % count, min(1, (x - Double(i)) / 0.55))
    }
}

// MARK: - Clocks the drawings read

enum IntroClock {
    /// How many seconds of film have played by `time` in the buffering
    /// story: the film runs, stops dead while it buffers and while the
    /// quality steps down, and runs again.
    static func bufferingFilm(at time: Double) -> Double {
        let a = IntroAnimation.qualityBuffering
        let t = a.looped(time)
        let stall = a.start(of: "buffering") ?? 0
        let resume = a.start(of: "playingLow") ?? 0
        if t <= stall { return t }
        if t <= resume { return stall }
        return stall + (t - resume)
    }

    /// The same for the hand-over story, where it never stops.
    static func handOverFilm(at time: Double) -> Double {
        IntroAnimation.qualityHandOver.looped(time)
    }

    /// How late the beep is behind the flash at `time`, in seconds: 0.3 out
    /// of step, brought in a tenth at a time, held at nothing, then let go.
    static func audioLag(at time: Double) -> Double {
        let a = IntroAnimation.audioSync
        let (beat, p) = a.moment(at: time)
        func slide(_ x: Double) -> Double {
            let c = min(1, max(0, x))
            return c * c * (3 - 2 * c)
        }
        switch beat {
        case "off": return audioLagStart
        case "nudging":
            // Three nudges, each a quick slide then a rest.
            let step = min(2, Int(p * 3))
            let within = p * 3 - Double(step)
            let from = audioLagStart - Double(step) * 0.1
            return max(0, from - 0.1 * slide(within / 0.35))
        case "inStep": return 0
        default: return audioLagStart * slide(p)
        }
    }

    static let audioLagStart = 0.3
    /// When in each second the picture flashes.
    static let flashAt = 0.2

    /// The correction the mock's readout shows at `time`, in milliseconds:
    /// what has been taken off the lag so far, to the nearest nudge.
    static func audioCorrectionMs(at time: Double) -> Int {
        let a = IntroAnimation.audioSync
        let (beat, p) = a.moment(at: time)
        switch beat {
        case "off": return 0
        case "nudging": return (min(2, Int(p * 3)) + 1) * 100
        case "inStep": return 300
        default: return p < 0.5 ? 300 : 0
        }
    }
}

// MARK: - The audio sync walkthrough

/// The run through every rate as the walkthrough's third card draws it: the
/// TV's own order (`PlayerModel.DelayRate.runOrder`), each rate a short
/// turn here where the real one is about ten seconds.
enum IntroSyncRun {
    static let rates = [60, 24, 50, 25, 30]
    /// Seconds each rate is up.
    static let each: Double = 1.9
    /// The dark moment at the start of each, as the TV changes rate.
    static let blank: Double = 0.22
    /// The beats the phone counts for each rate, as it does for real.
    static let beatsPerRate = 5

    /// Where the run is at `time` into the loop: which rate (nil once it
    /// has finished), whether the screen is dark for the change, and how
    /// many of that rate's beats the phone has counted.
    static func state(at time: Double) -> (rate: Int?, dark: Bool, counted: Int) {
        let t = IntroAnimation.syncRun.looped(time)
        let index = Int(t / each)
        guard index < rates.count else { return (nil, false, beatsPerRate) }
        let within = t - Double(index) * each
        if within < blank { return (index, true, 0) }
        let gap = (each - blank) / Double(beatsPerRate)
        return (index, false, min(beatsPerRate, Int((within - blank) / gap) + 1))
    }

    /// The number the result card's phone lists for each rate, in
    /// milliseconds. Made up, but the kind a soundbar gives: a different
    /// lag at each rate.
    static let results: [(fps: Int, ms: Int)] = [(60, 40), (24, 120), (50, 60), (25, 80), (30, 45)]
}

extension IntroClock {
    /// How late the soundbar's beep is behind the TV's flash on the first
    /// card: late while the phone measures, brought in, then let go.
    static func syncWhyLag(at time: Double) -> Double {
        let a = IntroAnimation.syncWhy
        let (beat, p) = a.moment(at: time)
        func slide(_ x: Double) -> Double {
            let c = min(1, max(0, x))
            return c * c * (3 - 2 * c)
        }
        switch beat {
        case "late", "measure": return syncWhyLagStart
        case "inStep": return syncWhyLagStart * (1 - slide(p / 0.35))
        default: return syncWhyLagStart * slide(p)
        }
    }

    static let syncWhyLagStart = 0.28

    /// The Sync tab's reading on the result card, in milliseconds: the
    /// presses that bring it to the 24 fps number, +50 twice then +5 four
    /// times, and back to nothing on the reset.
    static func syncResultValue(at time: Double) -> Int {
        let a = IntroAnimation.syncResult
        let (beat, p) = a.moment(at: time)
        switch beat {
        case "list", "choose": return 0
        case "sync":
            let steps = syncResultSteps
            let done = min(steps.count, Int(p * Double(steps.count + 1)))
            return steps.prefix(done).reduce(0, +)
        case "set": return syncResultSteps.reduce(0, +)
        default: return p < 0.5 ? syncResultSteps.reduce(0, +) : 0
        }
    }

    /// The presses on the result card's Sync tab.
    static let syncResultSteps = [50, 50, 5, 5, 5, 5]
}
