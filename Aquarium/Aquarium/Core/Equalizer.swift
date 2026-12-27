//  The equalizer: a parametric one, with profiles.
//
//  A profile is a preamp and a list of filters — peaks and shelves, each a
//  frequency, a gain and a Q. Switched on, the equalizer starts with ten
//  bands an octave apart (`EQBands`), each a slider on the settings page,
//  with presets to start from; every band is still a filter, so its
//  frequency and width can be changed and more can be added. A headphone
//  correction is the same thing, and comes as a text file in Equalizer APO's
//  format ("Filter 1: ON PK Fc 105 Hz Gain -2.5 dB Q 0.70"), which
//  `EQProfileText` reads and writes.
//
//  Three things use a profile:
//  - the music player, which runs the filters itself over each song's sound
//    (`EqualizerTap`);
//  - the mpv engine, which is handed the same curve as one FFmpeg filter
//    (`EQMath.mpvFilter`) — AVPlayer has no way to filter a stream's sound,
//    so a video is only equalized on mpv, and `EnginePolicy` sends videos
//    there while the equalizer covers them;
//  - the settings page, which draws the curve (`EQMath.response`).
//
//  The profiles are this device's and stay on it: a correction belongs to the
//  headphones in use, not to the account.

import Foundation
import Observation
import os

// MARK: - Model

/// One filter of a profile.
struct EQFilter: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case peak, lowShelf, highShelf

        var title: String {
            switch self {
            case .peak: "Peak"
            case .lowShelf: "Low shelf"
            case .highShelf: "High shelf"
            }
        }

        /// Equalizer APO's name for it.
        var code: String {
            switch self {
            case .peak: "PK"
            case .lowShelf: "LSC"
            case .highShelf: "HSC"
            }
        }
    }

    var id = UUID()
    var kind: Kind = .peak
    /// Hz.
    var frequency: Double = 1000
    /// dB.
    var gain: Double = 0
    var q: Double = 1
    var isOn = true

    /// The filter with every number inside what the maths takes. What is
    /// stored is what was typed; this is what is played and drawn.
    var clamped: EQFilter {
        var f = self
        f.frequency = EQLimits.frequency.clamp(frequency)
        f.gain = EQLimits.gain.clamp(gain)
        f.q = EQLimits.q.clamp(q)
        return f
    }

    /// "Peak · 105 Hz · −2.5 dB · Q 0.70"
    var summary: String {
        let f = clamped
        return "\(kind.title) · \(EQFormat.frequency(f.frequency)) · \(EQFormat.gain(f.gain)) · Q \(EQFormat.q(f.q))"
    }
}

struct EQProfile: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    /// dB, applied to everything; a profile that boosts anywhere comes with
    /// a negative one so the boost has room.
    var preamp: Double = 0
    var filters: [EQFilter] = []
    /// The preamp looks after itself: just low enough that the loudest
    /// point of the curve is the recording's own level. How a profile made
    /// here starts; an imported one keeps the preamp its file gave.
    var autoPreamp = false

    /// The filters that are switched on, clamped, no more than the limit.
    var activeFilters: [EQFilter] {
        Array(filters.prefix(EQLimits.maxFilters)).filter(\.isOn).map(\.clamped)
    }

    /// The preamp that is played: the fitted one, or the one set.
    var clampedPreamp: Double {
        autoPreamp ? EQMath.safePreamp(self) : EQLimits.preamp.clamp(preamp)
    }

    /// Whether the filters are the ten bands and nothing else, so a preset
    /// can be laid over them.
    var isBands: Bool {
        filters.count == EQBands.frequencies.count && zip(filters, EQBands.frequencies).allSatisfy {
            $0.kind == .peak && $0.frequency == $1 && $0.q == EQBands.q
        }
    }
}

extension EQProfile {
    private enum CodingKeys: String, CodingKey { case id, name, preamp, filters, autoPreamp }

    /// Profiles kept before `autoPreamp` have none; they set their own.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        preamp = try c.decodeIfPresent(Double.self, forKey: .preamp) ?? 0
        filters = try c.decodeIfPresent([EQFilter].self, forKey: .filters) ?? []
        autoPreamp = try c.decodeIfPresent(Bool.self, forKey: .autoPreamp) ?? false
    }
}

/// The ten bands the equalizer starts with: peaks an octave apart, each an
/// octave wide.
enum EQBands {
    static let frequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16_000]
    static let q = 1.41
    /// How far a band's slider goes either way, dB. A filter's own row
    /// goes further.
    static let reach = 12.0
    static let step = 0.5
    static let name = "My Equalizer"

    static func filters(_ gains: [Double] = []) -> [EQFilter] {
        frequencies.enumerated().map { i, hz in
            EQFilter(kind: .peak, frequency: hz, gain: i < gains.count ? gains[i] : 0, q: q)
        }
    }

    static func profile(name: String = name, gains: [Double] = []) -> EQProfile {
        EQProfile(name: name, filters: filters(gains), autoPreamp: true)
    }

    /// "32", "1k", "16k": what goes under a slider.
    static func short(_ hz: Double) -> String {
        hz >= 1000 ? "\(EQFormat.plain(hz / 1000))k" : EQFormat.plain(hz)
    }
}

/// Curves to start from, as gains for the ten bands, bass to treble.
enum EQPreset: String, CaseIterable, Identifiable, Sendable {
    case flat, bassBoost, bassCut, trebleBoost, trebleCut, vocal, loudness, warm, bright, spoken

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flat: "Flat"
        case .bassBoost: "More Bass"
        case .bassCut: "Less Bass"
        case .trebleBoost: "More Treble"
        case .trebleCut: "Less Treble"
        case .vocal: "Vocals Forward"
        case .loudness: "Low Volume"
        case .warm: "Warm"
        case .bright: "Bright"
        case .spoken: "Spoken Word"
        }
    }

    var gains: [Double] {
        switch self {
        case .flat: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        case .bassCut: [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]
        case .trebleBoost: [0, 0, 0, 0, 0, 0, 1.5, 3, 4.5, 6]
        case .trebleCut: [0, 0, 0, 0, 0, 0, -1.5, -3, -4.5, -6]
        case .vocal: [-2, -1.5, -1, 0, 1.5, 3, 3.5, 2.5, 0.5, 0]
        case .loudness: [6, 4.5, 2, 0, -1, -1, 0, 1.5, 3.5, 4.5]
        case .warm: [3, 3, 2.5, 1.5, 0.5, 0, -1, -2, -2.5, -3]
        case .bright: [-1, -1, -0.5, 0, 0, 0.5, 1.5, 3, 3.5, 3.5]
        case .spoken: [-6, -4, -2, 0, 1.5, 3, 3.5, 2.5, 0, -2]
        }
    }
}

enum EQLimits {
    static let frequency: ClosedRange<Double> = 20...20_000
    static let gain: ClosedRange<Double> = -24...24
    static let q: ClosedRange<Double> = 0.1...10
    static let preamp: ClosedRange<Double> = -24...12
    static let maxFilters = 32
    static let maxProfiles = 100
    /// The longest file read as a profile. A real one is under two
    /// kilobytes.
    static let maxTextBytes = 64 * 1024
}

private extension ClosedRange where Bound == Double {
    func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return lowerBound <= 0 && upperBound >= 0 ? 0 : lowerBound }
        return Swift.min(Swift.max(value, lowerBound), upperBound)
    }
}

enum EQFormat {
    private static func number(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static func frequency(_ hz: Double) -> String {
        hz >= 1000 ? "\(number(hz / 1000, hz.truncatingRemainder(dividingBy: 1000) == 0 ? 0 : 1)) kHz" : "\(number(hz, 0)) Hz"
    }

    static func gain(_ db: Double) -> String {
        let rounded = (db * 10).rounded() / 10
        let sign = rounded > 0 ? "+" : rounded < 0 ? "−" : ""
        return "\(sign)\(number(abs(rounded), 1)) dB"
    }

    static func q(_ q: Double) -> String { number(q, 2) }

    /// A number with no more decimals than it has: "1", "2.5".
    static func plain(_ value: Double) -> String {
        number(value, value == value.rounded() ? 0 : 1)
    }
}

// MARK: - Maths

/// One second-order section, normalised so the first feedback term is 1:
/// y = b0·x + b1·x₁ + b2·x₂ − a1·y₁ − a2·y₂.
struct Biquad: Equatable, Sendable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    static let identity = Biquad()

    /// Gain at `frequency`, as a power ratio.
    func power(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        let c1 = cos(w), c2 = cos(2 * w)
        let top = b0 * b0 + b1 * b1 + b2 * b2 + 2 * (b0 * b1 + b1 * b2) * c1 + 2 * b0 * b2 * c2
        let bottom = 1 + a1 * a1 + a2 * a2 + 2 * (a1 + a1 * a2) * c1 + 2 * a2 * c2
        guard bottom > 0, top > 0 else { return 1 }
        return top / bottom
    }
}

enum EQMath {
    /// The rate the curve is drawn and handed to mpv at. Above a few kHz a
    /// filter's shape depends a little on the rate; 48 kHz is what nearly
    /// everything plays at.
    static let referenceRate = 48_000.0

    /// The section for one filter at a sample rate, from the Audio EQ
    /// Cookbook (Robert Bristow-Johnson), which is what Equalizer APO and
    /// AutoEq use. A filter at or above half the rate cannot exist there and
    /// is left out.
    static func biquad(_ filter: EQFilter, sampleRate: Double) -> Biquad {
        let f = filter.clamped
        guard sampleRate > 0, f.frequency < sampleRate / 2 * 0.98, abs(f.gain) > 0.0001 else { return .identity }
        let a = pow(10, f.gain / 40)
        let w0 = 2 * Double.pi * f.frequency / sampleRate
        let cosw = cos(w0)
        let alpha = sin(w0) / (2 * f.q)
        let b0, b1, b2, a0, a1, a2: Double
        switch f.kind {
        case .peak:
            b0 = 1 + alpha * a
            b1 = -2 * cosw
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cosw
            a2 = 1 - alpha / a
        case .lowShelf:
            let k = 2 * a.squareRoot() * alpha
            b0 = a * ((a + 1) - (a - 1) * cosw + k)
            b1 = 2 * a * ((a - 1) - (a + 1) * cosw)
            b2 = a * ((a + 1) - (a - 1) * cosw - k)
            a0 = (a + 1) + (a - 1) * cosw + k
            a1 = -2 * ((a - 1) + (a + 1) * cosw)
            a2 = (a + 1) + (a - 1) * cosw - k
        case .highShelf:
            let k = 2 * a.squareRoot() * alpha
            b0 = a * ((a + 1) + (a - 1) * cosw + k)
            b1 = -2 * a * ((a - 1) + (a + 1) * cosw)
            b2 = a * ((a + 1) + (a - 1) * cosw - k)
            a0 = (a + 1) - (a - 1) * cosw + k
            a1 = 2 * ((a - 1) - (a + 1) * cosw)
            a2 = (a + 1) - (a - 1) * cosw - k
        }
        guard a0 != 0, a0.isFinite else { return .identity }
        return Biquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    static func biquads(_ profile: EQProfile, sampleRate: Double) -> [Biquad] {
        profile.activeFilters.map { biquad($0, sampleRate: sampleRate) }.filter { $0 != .identity }
    }

    /// `count` frequencies from 20 Hz to 20 kHz, evenly spaced to the ear.
    static func frequencies(count: Int) -> [Double] {
        guard count > 1 else { return [1000] }
        let low = log10(EQLimits.frequency.lowerBound), high = log10(EQLimits.frequency.upperBound)
        return (0..<count).map { pow(10, low + (high - low) * Double($0) / Double(count - 1)) }
    }

    /// What the profile does at each frequency, in dB, preamp included.
    static func response(_ profile: EQProfile, at frequencies: [Double], sampleRate: Double = referenceRate) -> [Double] {
        let sections = biquads(profile, sampleRate: sampleRate)
        let preamp = profile.clampedPreamp
        return frequencies.map { f in
            sections.reduce(preamp) { $0 + 10 * log10($1.power(at: f, sampleRate: sampleRate)) }
        }
    }

    /// The loudest the profile makes any frequency, in dB. Above zero, a
    /// track recorded at full level can clip.
    static func peak(_ profile: EQProfile) -> Double {
        response(profile, at: frequencies(count: 240)).max() ?? 0
    }

    /// The preamp that leaves the profile's loudest point at 0 dB, to a
    /// tenth; never above zero.
    static func safePreamp(_ profile: EQProfile) -> Double {
        var flat = profile
        flat.preamp = 0
        flat.autoPreamp = false
        let top = max(0, peak(flat))
        return EQLimits.preamp.clamp(-(top * 10).rounded(.up) / 10)
    }

    /// The profile as mpv's `af` option. The FFmpeg this app ships has a
    /// peaking filter but no shelves, so the whole curve goes to
    /// `firequalizer` as points to join: one filter for any profile.
    static func mpvFilter(_ profile: EQProfile) -> String {
        let points = frequencies(count: 72)
        let gains = response(profile, at: points)
        let entries = zip(points, gains).map { f, g in
            String(format: "entry(%.1f,%.2f)", locale: Locale(identifier: "en_US_POSIX"), f, g)
        }.joined(separator: ";")
        // A tenth of a second of filter is 10 Hz of detail, enough for a
        // bass shelf; mpv moves the picture to match.
        return "lavfi=[firequalizer=gain_entry='\(entries)':delay=0.1]"
    }
}

// MARK: - Text

/// Equalizer APO's parametric text format, which is what a headphone site's
/// "Export filters" and AutoEq's ParametricEQ.txt are.
enum EQProfileText {
    enum Failure: Error, Equatable {
        /// Nothing in the text is a filter or a preamp.
        case nothingFound
        /// A graphic equalizer's file: a list of levels, not of filters.
        case graphicEQ
        case tooLong

        var message: String {
            switch self {
            case .nothingFound:
                "No filters found. A profile is a text file with lines like “Filter 1: ON PK Fc 105 Hz Gain -2.5 dB Q 0.70”."
            case .graphicEQ:
                "That is a graphic equalizer file. Use the parametric one, a list of filters, instead."
            case .tooLong:
                "That file is too long to be an equalizer profile."
            }
        }
    }

    struct Parsed: Equatable {
        var preamp: Double = 0
        var filters: [EQFilter] = []
        /// Filter lines of a kind this equalizer has no filter for (a
        /// low-pass, a notch), or past the limit.
        var skipped = 0
    }

    static func parse(_ text: String) throws -> Parsed {
        guard text.utf8.count <= EQLimits.maxTextBytes else { throw Failure.tooLong }
        var parsed = Parsed()
        var sawPreamp = false, sawGraphic = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            if lower.hasPrefix("graphiceq") { sawGraphic = true; continue }
            if lower.hasPrefix("preamp") {
                if let db = number(after: "preamp:", in: lower) ?? number(after: "preamp", in: lower) {
                    parsed.preamp = db
                    sawPreamp = true
                }
                continue
            }
            guard lower.hasPrefix("filter"), let colon = lower.firstIndex(of: ":") else { continue }
            let words = lower[lower.index(after: colon)...].split(separator: " ").map(String.init)
            guard words.count >= 2, words[0] == "on" || words[0] == "off" else { continue }
            let kind: EQFilter.Kind
            switch words[1] {
            case "pk", "peq", "modal": kind = .peak
            case "ls", "lsc", "lsq": kind = .lowShelf
            case "hs", "hsc", "hsq": kind = .highShelf
            case "none": continue
            default:
                parsed.skipped += 1
                continue
            }
            guard let frequency = number(after: "fc", in: lower), frequency > 0 else {
                parsed.skipped += 1
                continue
            }
            guard parsed.filters.count < EQLimits.maxFilters else {
                parsed.skipped += 1
                continue
            }
            var q = number(after: " q", in: lower)
            if q == nil, let octaves = number(after: "bw oct", in: lower), octaves > 0 {
                let n = pow(2, octaves)
                q = n.squareRoot() / (n - 1)
            }
            let filter = EQFilter(
                kind: kind, frequency: frequency,
                gain: number(after: "gain", in: lower) ?? 0,
                q: q ?? (kind == .peak ? 1.41 : 0.71),
                isOn: words[0] == "on")
            parsed.filters.append(filter.clamped)
        }
        if parsed.filters.isEmpty, !sawPreamp {
            throw sawGraphic ? Failure.graphicEQ : Failure.nothingFound
        }
        parsed.preamp = EQLimits.preamp.clamp(parsed.preamp)
        return parsed
    }

    /// The first number after `word`, with a decimal comma read as a point.
    private static func number(after word: String, in line: String) -> Double? {
        guard let range = line.range(of: word) else { return nil }
        var digits = ""
        for ch in line[range.upperBound...] {
            if ch == " " || ch == "\t" || ch == ":" {
                if digits.isEmpty { continue } else { break }
            }
            if ch.isNumber || ch == "." || ch == "-" || ch == "+" {
                digits.append(ch)
            } else if ch == ",", !digits.isEmpty {
                digits.append(".")
            } else {
                break
            }
        }
        return Double(digits)
    }

    /// The profile as a file other equalizers read.
    static func export(_ profile: EQProfile) -> String {
        func n(_ value: Double, _ digits: Int) -> String {
            String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var lines = ["Preamp: \(n(profile.clampedPreamp, 1)) dB"]
        for (i, raw) in profile.filters.prefix(EQLimits.maxFilters).enumerated() {
            let f = raw.clamped
            lines.append("Filter \(i + 1): \(f.isOn ? "ON" : "OFF") \(f.kind.code) Fc \(n(f.frequency, f.frequency < 100 ? 1 : 0)) Hz Gain \(n(f.gain, 1)) dB Q \(n(f.q, 3))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A profile's name from the file it came in: the file's own name, less
    /// the ".txt" and the "Filters" such exports end with.
    static func name(fromFile fileName: String) -> String {
        var name = (fileName as NSString).deletingPathExtension
        for suffix in [" Filters", " ParametricEQ", " ParametricEq"] where name.hasSuffix(suffix) && name.count > suffix.count {
            name.removeLast(suffix.count)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name.hasPrefix(".") ? "Imported" : String(name.prefix(80))
    }
}

// MARK: - What is playing with it

/// The equalizer as the players read it: off the main thread, and from the
/// thread the sound is made on. `Equalizer` is the only writer.
final class EqualizerLive: @unchecked Sendable {
    static let shared = EqualizerLive()

    /// Posted on the main thread after any change.
    static let changed = Notification.Name("AquariumEqualizerChanged")

    struct State: Sendable {
        /// Counts changes, so a reader knows when to read again.
        var generation: UInt64 = 0
        /// The profile songs play through; nil with the equalizer off.
        var music: EQProfile?
        /// The same for videos; nil too when it is for music only.
        var video: EQProfile?
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    var state: State { lock.withLock { $0 } }

    /// mpv's `af` for a video, or nil for none.
    var videoFilter: String? { state.video.map(EQMath.mpvFilter) }

    /// For the sound thread, which must not wait: nil when the lock is held,
    /// or when nothing has changed since `generation`.
    func stateIfChanged(since generation: UInt64) -> State? {
        lock.withLockIfAvailable { $0.generation != generation ? $0 : nil } ?? nil
    }

    func set(music: EQProfile?, video: EQProfile?) {
        let changed = lock.withLock { state -> Bool in
            guard state.music != music || state.video != video else { return false }
            state.music = music
            state.video = video
            state.generation &+= 1
            return true
        }
        guard changed else { return }
        if Thread.isMainThread {
            NotificationCenter.default.post(name: Self.changed, object: nil)
        } else {
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
    }
}

// MARK: - Store

/// The equalizer's settings and profiles, kept on this device.
@MainActor
@Observable
final class Equalizer {
    static let shared = Equalizer()

    static let storageKey = "equalizer_state"

    private struct Stored: Codable {
        var isOn = false
        var musicOnly = true
        var profiles: [EQProfile] = []
        var selected: UUID?
    }

    var isOn: Bool {
        didSet {
            // Switched on, there is an equalizer to move: the profile
            // chosen, else the first, else ten flat bands made now.
            if isOn, !oldValue, !isLoading, selected == nil {
                if let first = profiles.first { selectedID = first.id } else { add(EQBands.profile()) }
            }
            changed()
        }
    }
    /// Songs and audiobooks only. Off, videos are equalized too, which
    /// plays them on the mpv engine.
    var musicOnly: Bool { didSet { changed() } }
    var profiles: [EQProfile] { didSet { changed() } }
    var selectedID: UUID? { didSet { changed() } }
    /// Basic mode: the equalizer is an advanced setting, so there it is
    /// held off, whatever its own switch says, and comes back as it was
    /// with advanced mode. `Preferences.advancedMode` sets this.
    var isHeld = false { didSet { if isHeld != oldValue { publish() } } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let live: EqualizerLive
    @ObservationIgnored private var isLoading = true

    init(defaults: UserDefaults = .standard, live: EqualizerLive = .shared) {
        self.defaults = defaults
        self.live = live
        let stored = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
        isOn = stored.isOn
        musicOnly = stored.musicOnly
        profiles = stored.profiles
        selectedID = stored.selected
        if let advanced = defaults.object(forKey: SettingsMode.modeKey) as? Bool { isHeld = !advanced }
        isLoading = false
        publish()
    }

    var selected: EQProfile? {
        profiles.first { $0.id == selectedID }
    }

    /// The profile in use, when the equalizer is on and has one.
    var active: EQProfile? { isOn && !isHeld ? selected : nil }

    /// What the Audio page's row says: Off, or the profile in use.
    var rowValue: String {
        isOn && !isHeld ? (selected?.name ?? "No profile") : "Off"
    }

    /// Whether videos are to be equalized: what sends them to mpv.
    var coversVideo: Bool { active != nil && !musicOnly }

    private func changed() {
        guard !isLoading else { return }
        let stored = Stored(isOn: isOn, musicOnly: musicOnly, profiles: profiles, selected: selectedID)
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Self.storageKey)
        }
        publish()
    }

    private func publish() {
        live.set(music: active, video: coversVideo ? active : nil)
    }

    // MARK: Profiles

    /// Adds a profile and makes it the one in use. Nil at the limit.
    @discardableResult
    func add(_ profile: EQProfile) -> EQProfile? {
        guard profiles.count < EQLimits.maxProfiles else { return nil }
        var profile = profile
        profile.name = uniqueName(profile.name)
        profiles.append(profile)
        selectedID = profile.id
        return profile
    }

    /// A new profile of ten flat bands to start from.
    @discardableResult
    func addEmpty() -> EQProfile? {
        add(EQBands.profile(name: "New Profile"))
    }

    /// Lays a preset over the profile's bands. A profile whose filters are
    /// not the ten bands (an imported correction, one with filters added)
    /// is left as it is, and the preset becomes a new profile beside it.
    /// Nil at the limit.
    @discardableResult
    func apply(_ preset: EQPreset, to id: UUID) -> EQProfile? {
        guard let profile = profiles.first(where: { $0.id == id }), profile.isBands else {
            return add(EQBands.profile(name: preset.title, gains: preset.gains))
        }
        update(id) { profile in
            for i in profile.filters.indices {
                profile.filters[i].gain = preset.gains[i]
                profile.filters[i].isOn = true
            }
        }
        return profiles.first { $0.id == id }
    }

    /// Every filter back to no change.
    func flatten(_ id: UUID) {
        update(id) { profile in
            for i in profile.filters.indices { profile.filters[i].gain = 0 }
            if !profile.autoPreamp { profile.preamp = 0 }
        }
    }

    /// Reads `text` as a profile, adds it and selects it.
    @discardableResult
    func importProfile(text: String, name: String) throws -> (profile: EQProfile, skipped: Int)? {
        let parsed = try EQProfileText.parse(text)
        guard let added = add(EQProfile(name: name, preamp: parsed.preamp, filters: parsed.filters)) else { return nil }
        return (added, parsed.skipped)
    }

    func remove(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if selectedID == id { selectedID = profiles.first?.id }
        // On with nothing left would be a switch that does nothing.
        if profiles.isEmpty, isOn { add(EQBands.profile()) }
    }

    func update(_ id: UUID, _ change: (inout EQProfile) -> Void) {
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        var profile = profiles[i]
        change(&profile)
        if profile != profiles[i] { profiles[i] = profile }
    }

    /// "Name", then "Name 2", "Name 3" while the name is taken.
    private func uniqueName(_ wanted: String) -> String {
        let base = wanted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Profile" : wanted
        let taken = Set(profiles.map(\.name))
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}
