//  The equalizer: the ten bands and presets, reading a profile from its
//  text file, the filter maths,
//  the filters run over real samples, the store and what it tells the
//  players, and the rule that sends an equalized video to mpv.

import AVFoundation
import XCTest
@testable import Aquarium

final class EqualizerTests: XCTestCase {
    /// What an exported headphone correction (AutoEq's ParametricEQ.txt) looks like.
    private let sample = """
    Preamp: -6.2 dB
    Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
    Filter 2: ON PK Fc 210 Hz Gain -2.4 dB Q 0.55
    Filter 3: ON PK Fc 3200 Hz Gain 4.0 dB Q 2.10
    Filter 4: OFF PK Fc 6000 Hz Gain -3.0 dB Q 4.00
    Filter 5: ON HSC Fc 10000 Hz Gain -1.5 dB Q 0.70
    """

    // MARK: Reading and writing a profile

    func testReadsAnExportedProfile() throws {
        let parsed = try EQProfileText.parse(sample)
        XCTAssertEqual(parsed.preamp, -6.2, accuracy: 0.0001)
        XCTAssertEqual(parsed.skipped, 0)
        XCTAssertEqual(parsed.filters.map(\.kind), [.lowShelf, .peak, .peak, .peak, .highShelf])
        XCTAssertEqual(parsed.filters.map(\.frequency), [105, 210, 3200, 6000, 10_000])
        XCTAssertEqual(parsed.filters.map(\.gain), [5.5, -2.4, 4.0, -3.0, -1.5])
        XCTAssertEqual(parsed.filters.map(\.q), [0.70, 0.55, 2.10, 4.00, 0.70])
        XCTAssertEqual(parsed.filters.map(\.isOn), [true, true, true, false, true])
    }

    func testReadsDecimalCommasWindowsLineEndsAndLooseSpacing() throws {
        let text = "preamp:-3,5 dB\r\nFilter  1:  ON  PK  Fc  1000,5 Hz  Gain  -2,5 dB  Q  1,41\r\n"
        let parsed = try EQProfileText.parse(text)
        XCTAssertEqual(parsed.preamp, -3.5, accuracy: 0.0001)
        XCTAssertEqual(parsed.filters.count, 1)
        XCTAssertEqual(parsed.filters[0].frequency, 1000.5, accuracy: 0.0001)
        XCTAssertEqual(parsed.filters[0].gain, -2.5, accuracy: 0.0001)
        XCTAssertEqual(parsed.filters[0].q, 1.41, accuracy: 0.0001)
    }

    func testFiltersItHasNoFilterForAreCountedNotGuessed() throws {
        let text = """
        Filter 1: ON LP Fc 18000 Hz
        Filter 2: ON NO Fc 60 Hz
        Filter 3: ON PK Fc 1000 Hz Gain 3 dB Q 1
        Filter 4: ON None
        """
        let parsed = try EQProfileText.parse(text)
        XCTAssertEqual(parsed.filters.count, 1)
        XCTAssertEqual(parsed.skipped, 2)
    }

    func testAShelfWithNoQAndAPeakGivenAsBandwidth() throws {
        let parsed = try EQProfileText.parse("""
        Filter 1: ON LS Fc 80 Hz Gain 4 dB
        Filter 2: ON PK Fc 1000 Hz Gain 3 dB BW Oct 1
        """)
        XCTAssertEqual(parsed.filters[0].q, 0.71, accuracy: 0.0001)
        // One octave is a Q of √2.
        XCTAssertEqual(parsed.filters[1].q, 2.0.squareRoot(), accuracy: 0.001)
    }

    func testNumbersOutsideTheRangeAreBroughtIn() throws {
        let parsed = try EQProfileText.parse("Preamp: -90 dB\nFilter 1: ON PK Fc 5 Hz Gain 60 dB Q 100")
        XCTAssertEqual(parsed.preamp, EQLimits.preamp.lowerBound)
        XCTAssertEqual(parsed.filters[0].frequency, 20)
        XCTAssertEqual(parsed.filters[0].gain, 24)
        XCTAssertEqual(parsed.filters[0].q, 10)
    }

    func testNoMoreFiltersThanTheLimit() throws {
        let lines = (1...40).map { "Filter \($0): ON PK Fc \(100 * $0) Hz Gain 1 dB Q 1" }
        let parsed = try EQProfileText.parse(lines.joined(separator: "\n"))
        XCTAssertEqual(parsed.filters.count, EQLimits.maxFilters)
        XCTAssertEqual(parsed.skipped, 40 - EQLimits.maxFilters)
    }

    func testWhatIsNotAProfileIsRefusedWithAReason() {
        XCTAssertThrowsError(try EQProfileText.parse("hello\nthere")) {
            XCTAssertEqual($0 as? EQProfileText.Failure, .nothingFound)
        }
        XCTAssertThrowsError(try EQProfileText.parse("")) {
            XCTAssertEqual($0 as? EQProfileText.Failure, .nothingFound)
        }
        XCTAssertThrowsError(try EQProfileText.parse("GraphicEQ: 20 -1.2; 21 -1.3; 22 -1.3")) {
            XCTAssertEqual($0 as? EQProfileText.Failure, .graphicEQ)
        }
        XCTAssertThrowsError(try EQProfileText.parse(String(repeating: "x", count: EQLimits.maxTextBytes + 1))) {
            XCTAssertEqual($0 as? EQProfileText.Failure, .tooLong)
        }
        for failure in [EQProfileText.Failure.nothingFound, .graphicEQ, .tooLong] {
            XCTAssertTrue(failure.message.hasSuffix("."), failure.message)
        }
    }

    func testAPreampAloneIsAProfile() throws {
        let parsed = try EQProfileText.parse("Preamp: -4 dB")
        XCTAssertEqual(parsed.preamp, -4)
        XCTAssertTrue(parsed.filters.isEmpty)
    }

    func testAnExportReadsBackTheSame() throws {
        let first = try EQProfileText.parse(sample)
        let profile = EQProfile(name: "Round trip", preamp: first.preamp, filters: first.filters)
        let second = try EQProfileText.parse(EQProfileText.export(profile))
        XCTAssertEqual(second.preamp, first.preamp, accuracy: 0.05)
        XCTAssertEqual(second.filters.count, first.filters.count)
        for (a, b) in zip(first.filters, second.filters) {
            XCTAssertEqual(a.kind, b.kind)
            XCTAssertEqual(a.isOn, b.isOn)
            XCTAssertEqual(a.frequency, b.frequency, accuracy: 0.5)
            XCTAssertEqual(a.gain, b.gain, accuracy: 0.05)
            XCTAssertEqual(a.q, b.q, accuracy: 0.001)
        }
    }

    func testAProfileIsNamedForItsFile() {
        XCTAssertEqual(EQProfileText.name(fromFile: "Moondrop Aria Filters.txt"), "Moondrop Aria")
        XCTAssertEqual(EQProfileText.name(fromFile: "Sennheiser HD 600 ParametricEQ.txt"), "Sennheiser HD 600")
        XCTAssertEqual(EQProfileText.name(fromFile: "my eq.txt"), "my eq")
        XCTAssertEqual(EQProfileText.name(fromFile: ".txt"), "Imported")
        XCTAssertEqual(EQProfileText.name(fromFile: " Filters.txt"), "Filters")
    }

    // MARK: Maths

    private func gain(_ filter: EQFilter, at hz: Double, rate: Double = 48_000) -> Double {
        10 * log10(EQMath.biquad(filter, sampleRate: rate).power(at: hz, sampleRate: rate))
    }

    func testAPeakIsItsGainAtItsFrequencyAndNothingFarAway() {
        let peak = EQFilter(kind: .peak, frequency: 1000, gain: 6, q: 1.41)
        XCTAssertEqual(gain(peak, at: 1000), 6, accuracy: 0.01)
        XCTAssertEqual(gain(peak, at: 30), 0, accuracy: 0.1)
        XCTAssertEqual(gain(peak, at: 18_000), 0, accuracy: 0.1)
        let cut = EQFilter(kind: .peak, frequency: 200, gain: -9, q: 3)
        XCTAssertEqual(gain(cut, at: 200), -9, accuracy: 0.01)
    }

    func testShelvesLiftTheirOwnEndAndHalfAtTheCorner() {
        let low = EQFilter(kind: .lowShelf, frequency: 105, gain: 6, q: 0.707)
        XCTAssertEqual(gain(low, at: 20), 6, accuracy: 0.3)
        XCTAssertEqual(gain(low, at: 105), 3, accuracy: 0.05)
        XCTAssertEqual(gain(low, at: 5000), 0, accuracy: 0.05)
        let high = EQFilter(kind: .highShelf, frequency: 8000, gain: -4, q: 0.707)
        XCTAssertEqual(gain(high, at: 20_000), -4, accuracy: 0.3)
        XCTAssertEqual(gain(high, at: 8000), -2, accuracy: 0.05)
        XCTAssertEqual(gain(high, at: 100), 0, accuracy: 0.05)
    }

    func testAFilterTheSampleRateCannotHoldIsLeftOut() {
        let high = EQFilter(kind: .peak, frequency: 18_000, gain: 6, q: 1)
        XCTAssertEqual(EQMath.biquad(high, sampleRate: 32_000), .identity)
        XCTAssertNotEqual(EQMath.biquad(high, sampleRate: 48_000), .identity)
        XCTAssertEqual(EQMath.biquad(EQFilter(gain: 0), sampleRate: 48_000), .identity, "a flat filter is no filter")
    }

    func testTheCurveIsEveryFilterThatIsOnPlusThePreamp() {
        var profile = EQProfile(name: "p", preamp: -3, filters: [
            EQFilter(kind: .peak, frequency: 1000, gain: 6, q: 5),
            EQFilter(kind: .peak, frequency: 1000, gain: 4, q: 5, isOn: false),
        ])
        XCTAssertEqual(EQMath.response(profile, at: [1000])[0], 3, accuracy: 0.01)
        XCTAssertEqual(EQMath.peak(profile), 3, accuracy: 0.1)
        XCTAssertEqual(EQMath.safePreamp(profile), -6, accuracy: 0.11)
        profile.preamp = EQMath.safePreamp(profile)
        XCTAssertLessThanOrEqual(EQMath.peak(profile), 0.001, "the suggested preamp leaves no boost")
        let cutsOnly = EQProfile(name: "c", filters: [EQFilter(kind: .peak, frequency: 500, gain: -5, q: 1)])
        XCTAssertEqual(EQMath.safePreamp(cutsOnly), 0, "a profile that only cuts needs no room")
    }

    func testFrequenciesRunFromBassToTrebleEvenlyToTheEar() {
        let f = EQMath.frequencies(count: 4)
        XCTAssertEqual(f[0], 20, accuracy: 0.001)
        XCTAssertEqual(f[1], 200, accuracy: 0.01)
        XCTAssertEqual(f[2], 2000, accuracy: 0.1)
        XCTAssertEqual(f[3], 20_000, accuracy: 1)
    }

    func testTheCurveGoesToMPVAsOneFilter() throws {
        let parsed = try EQProfileText.parse(sample)
        let profile = EQProfile(name: "p", preamp: parsed.preamp, filters: parsed.filters)
        let filter = EQMath.mpvFilter(profile)
        XCTAssertTrue(filter.hasPrefix("lavfi=[firequalizer=gain_entry='entry(20.0,"), filter)
        XCTAssertTrue(filter.hasSuffix("':delay=0.1]"), filter)
        XCTAssertEqual(filter.components(separatedBy: "entry(").count - 1, 72)
        // Nothing a comma-for-point locale could have written, and nothing
        // that would end mpv's quoting early.
        let inside = filter.dropFirst("lavfi=[".count).dropLast()
        XCTAssertFalse(inside.contains("]"))
        XCTAssertFalse(inside.contains("nan"))
        // The bass shelf: 5.5 dB less the 6.2 of preamp at the bottom.
        let first = try XCTUnwrap(filter.components(separatedBy: "entry(20.0,").last?.components(separatedBy: ")").first)
        XCTAssertEqual(try XCTUnwrap(Double(first)), -0.8, accuracy: 0.3)
    }

    func testWordsForTheRows() {
        XCTAssertEqual(EQFormat.frequency(105), "105 Hz")
        XCTAssertEqual(EQFormat.frequency(1000), "1 kHz")
        XCTAssertEqual(EQFormat.frequency(3200), "3.2 kHz")
        XCTAssertEqual(EQFormat.gain(2.5), "+2.5 dB")
        XCTAssertEqual(EQFormat.gain(-2.44), "−2.4 dB")
        XCTAssertEqual(EQFormat.gain(0.01), "0.0 dB")
        XCTAssertEqual(EQFilter(kind: .lowShelf, frequency: 105, gain: 5.5, q: 0.7).summary, "Low shelf · 105 Hz · +5.5 dB · Q 0.70")
    }

    // MARK: The filters over samples

    private func sine(_ hz: Double, rate: Double = 48_000, seconds: Double = 0.5, amplitude: Float = 0.25) -> [Float] {
        (0..<Int(rate * seconds)).map { amplitude * Float(sin(2 * Double.pi * hz * Double($0) / rate)) }
    }

    /// The level of the back half, once a filter has settled.
    private func level(_ samples: [Float]) -> Double {
        let tail = samples[(samples.count / 2)...]
        return (tail.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(tail.count)).squareRoot()
    }

    private func decibels(_ after: [Float], over before: [Float]) -> Double {
        20 * log10(level(after) / level(before))
    }

    func testTheFiltersDoToSoundWhatTheCurveSays() {
        let profile = EQProfile(name: "p", preamp: -2, filters: [
            EQFilter(kind: .peak, frequency: 1000, gain: 6, q: 1.41),
            EQFilter(kind: .lowShelf, frequency: 105, gain: 5, q: 0.7),
            EQFilter(kind: .highShelf, frequency: 9000, gain: -4, q: 0.7),
        ])
        let dsp = EqualizerDSP()
        for hz in [40.0, 105, 1000, 4000, 15_000] {
            dsp.configure(profile, sampleRate: 48_000)
            dsp.reset()
            let before = sine(hz)
            var after = before
            after.withUnsafeMutableBufferPointer { dsp.process($0.baseAddress!, frames: $0.count, channel: 0) }
            let expected = EQMath.response(profile, at: [hz])[0]
            XCTAssertEqual(decibels(after, over: before), expected, accuracy: 0.05, "\(hz) Hz")
        }
    }

    func testOffOrFlatLeavesTheSoundAlone() {
        let dsp = EqualizerDSP()
        let before = sine(440)
        var after = before
        dsp.configure(nil, sampleRate: 48_000)
        XCTAssertTrue(dsp.isFlat)
        after.withUnsafeMutableBufferPointer { dsp.process($0.baseAddress!, frames: $0.count, channel: 0) }
        XCTAssertEqual(after, before)
        dsp.configure(EQProfile(name: "flat", filters: [EQFilter(gain: 0), EQFilter(gain: 5, isOn: false)]), sampleRate: 48_000)
        XCTAssertTrue(dsp.isFlat)
        dsp.configure(EQProfile(name: "preamp", preamp: -6), sampleRate: 48_000)
        XCTAssertFalse(dsp.isFlat)
        after.withUnsafeMutableBufferPointer { dsp.process($0.baseAddress!, frames: $0.count, channel: 0) }
        XCTAssertEqual(decibels(after, over: before), -6, accuracy: 0.01)
    }

    func testChannelsInOneBufferAreFilteredApart() {
        let dsp = EqualizerDSP()
        dsp.configure(EQProfile(name: "p", filters: [EQFilter(kind: .peak, frequency: 1000, gain: 6, q: 1.41)]), sampleRate: 48_000)
        let left = sine(1000), right = sine(100)
        var both = [Float](repeating: 0, count: left.count * 2)
        for i in left.indices {
            both[i * 2] = left[i]
            both[i * 2 + 1] = right[i]
        }
        both.withUnsafeMutableBufferPointer { buffer in
            dsp.process(buffer.baseAddress!, frames: left.count, stride: 2, channel: 0)
            dsp.process(buffer.baseAddress! + 1, frames: left.count, stride: 2, channel: 1)
        }
        let outLeft = stride(from: 0, to: both.count, by: 2).map { both[$0] }
        let outRight = stride(from: 1, to: both.count, by: 2).map { both[$0] }
        XCTAssertEqual(decibels(outLeft, over: left), 6, accuracy: 0.05)
        XCTAssertEqual(decibels(outRight, over: right), 0, accuracy: 0.1)
        // A channel past the last one it has memory for is left as it was.
        var extra = left
        extra.withUnsafeMutableBufferPointer { dsp.process($0.baseAddress!, frames: $0.count, channel: EqualizerDSP.maxChannels) }
        XCTAssertEqual(extra, left)
    }

    /// The whole path a song takes: a file, an audio mix with the tap on it,
    /// and the sound that comes out the other side.
    func testASongFileComesOutEqualized() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eq-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let tone = sine(1000, rate: 44_100, seconds: 1)
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(tone.count)))
            buffer.frameLength = AVAudioFrameCount(tone.count)
            for channel in 0..<2 {
                let samples = try XCTUnwrap(buffer.floatChannelData?[channel])
                for i in tone.indices { samples[i] = tone[i] }
            }
            try file.write(from: buffer)
        }

        let live = EqualizerLive()
        func read() async throws -> [Float] {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            let track = try XCTUnwrap(tracks.first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ])
            output.audioMix = try XCTUnwrap(EqualizerTap.mix(for: track, live: live))
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var left: [Float] = []
            while let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                var data = Data(count: CMBlockBufferGetDataLength(block))
                data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                data.withUnsafeBytes { raw in
                    let floats = raw.bindMemory(to: Float.self)
                    left.append(contentsOf: stride(from: 0, to: floats.count, by: 2).map { floats[$0] })
                }
            }
            XCTAssertEqual(reader.status, .completed)
            return left
        }

        let plain = try await read()
        XCTAssertGreaterThan(plain.count, 40_000)
        XCTAssertEqual(level(plain), level(tone), accuracy: 0.005, "with the equalizer off the tap changes nothing")

        let profile = EQProfile(name: "p", preamp: -1, filters: [EQFilter(kind: .peak, frequency: 1000, gain: 6, q: 1.41)])
        live.set(music: profile, video: nil)
        let equalized = try await read()
        XCTAssertEqual(decibels(equalized, over: plain), 5, accuracy: 0.1, "6 dB of peak less 1 of preamp")
    }

    @MainActor
    func testAPlayerItemTakesTheEqualizerAndAnItemWithNoAudioTrackDoesNot() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eq-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
            buffer.frameLength = 4410
            try file.write(from: buffer)
        }
        let item = AVPlayerItem(url: url)
        let attached = await EqualizerTap.attach(to: item, live: EqualizerLive())
        XCTAssertTrue(attached)
        XCTAssertEqual(item.audioMix?.inputParameters.count, 1)
        XCTAssertNotNil(item.audioMix?.inputParameters.first?.audioTapProcessor)

        // Nothing there to open, as an HLS stream has no track to hang on.
        let empty = AVPlayerItem(url: FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).wav"))
        let none = await EqualizerTap.attach(to: empty, live: EqualizerLive())
        XCTAssertFalse(none)
        XCTAssertNil(empty.audioMix)
    }

    // MARK: The store

    @MainActor
    private func store(_ name: String = UUID().uuidString) -> (Equalizer, EqualizerLive, UserDefaults) {
        let defaults = UserDefaults(suiteName: "eq-tests-\(name)")!
        let live = EqualizerLive()
        return (Equalizer(defaults: defaults, live: live), live, defaults)
    }

    @MainActor
    func testStartsOffForMusicOnlyWithNothingPlayingThroughIt() {
        let (eq, live, _) = store()
        XCTAssertFalse(eq.isOn)
        XCTAssertTrue(eq.musicOnly)
        XCTAssertTrue(eq.profiles.isEmpty)
        XCTAssertNil(eq.active)
        XCTAssertFalse(eq.coversVideo)
        XCTAssertNil(live.state.music)
        XCTAssertNil(live.videoFilter)
        XCTAssertEqual(eq.rowValue, "Off")
    }

    @MainActor
    func testThePlayersHearOnlyWhatIsSwitchedOn() throws {
        let (eq, live, _) = store()
        let imported = try XCTUnwrap(try eq.importProfile(text: sample, name: "Aria"))
        XCTAssertEqual(imported.skipped, 0)
        XCTAssertEqual(eq.selected?.name, "Aria")
        XCTAssertNil(live.state.music, "a profile alone plays nothing: the switch is off")
        XCTAssertEqual(eq.rowValue, "Off")

        eq.isOn = true
        XCTAssertEqual(live.state.music?.id, imported.profile.id)
        XCTAssertNil(live.state.video, "music only")
        XCTAssertNil(live.videoFilter)
        XCTAssertFalse(eq.coversVideo)
        XCTAssertEqual(eq.rowValue, "Aria")

        eq.musicOnly = false
        XCTAssertTrue(eq.coversVideo)
        XCTAssertEqual(live.state.video?.id, imported.profile.id)
        XCTAssertEqual(live.videoFilter, EQMath.mpvFilter(imported.profile))

        let before = live.state.generation
        eq.update(imported.profile.id) { $0.preamp = -9 }
        XCTAssertGreaterThan(live.state.generation, before, "an edit reaches what is playing")
        XCTAssertEqual(live.state.music?.preamp, -9)
        XCTAssertNil(live.stateIfChanged(since: live.state.generation), "and nothing more until the next one")

        eq.isOn = false
        XCTAssertNil(live.state.music)
        XCTAssertNil(live.state.video)
        XCTAssertFalse(eq.coversVideo)
    }

    /// The equalizer is an advanced setting: basic mode holds it off and
    /// advanced mode gives it back as it was.
    @MainActor
    func testBasicModeHoldsItOffAndAdvancedBringsItBack() throws {
        let name = UUID().uuidString
        let (eq, live, defaults) = store(name)
        try eq.importProfile(text: sample, name: "Aria")
        eq.isOn = true
        eq.musicOnly = false
        XCTAssertNotNil(live.state.music)

        eq.isHeld = true
        XCTAssertNil(eq.active)
        XCTAssertFalse(eq.coversVideo, "no video is sent to mpv for an equalizer that is held off")
        XCTAssertNil(live.state.music)
        XCTAssertNil(live.videoFilter)
        XCTAssertEqual(eq.rowValue, "Off")
        XCTAssertTrue(eq.isOn, "the person's own switch is kept")

        // A launch in basic mode starts held.
        defaults.set(false, forKey: SettingsMode.modeKey)
        let heldLive = EqualizerLive()
        let again = Equalizer(defaults: defaults, live: heldLive)
        XCTAssertTrue(again.isHeld)
        XCTAssertNil(heldLive.state.music)

        eq.isHeld = false
        XCTAssertEqual(live.state.music?.name, "Aria")
        XCTAssertNotNil(live.videoFilter)
        XCTAssertEqual(eq.rowValue, "Aria")
        defaults.removePersistentDomain(forName: "eq-tests-\(name)")
    }

    /// Switched on with nothing made yet, there is an equalizer to move:
    /// ten flat bands, an octave apart, that change nothing until moved.
    @MainActor
    func testSwitchingOnGivesTenFlatBands() throws {
        let (eq, live, _) = store()
        eq.isOn = true
        let made = try XCTUnwrap(eq.selected)
        XCTAssertEqual(made.name, "My Equalizer")
        XCTAssertEqual(made.filters.map(\.frequency), [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16_000])
        XCTAssertTrue(made.filters.allSatisfy { $0.kind == .peak && $0.gain == 0 && $0.isOn })
        XCTAssertTrue(made.isBands)
        XCTAssertTrue(made.autoPreamp)
        XCTAssertEqual(eq.rowValue, "My Equalizer")
        XCTAssertEqual(live.state.music?.id, made.id)
        XCTAssertEqual(EQMath.peak(made), 0, accuracy: 0.001)

        // Off and on again makes no second one.
        eq.isOn = false
        eq.isOn = true
        XCTAssertEqual(eq.profiles.count, 1)
    }

    @MainActor
    func testSwitchingOnWithProfilesButNoneChosenTakesTheFirst() throws {
        let (eq, _, _) = store()
        try eq.importProfile(text: sample, name: "Aria")
        eq.selectedID = nil
        eq.isOn = true
        XCTAssertEqual(eq.selected?.name, "Aria")
        XCTAssertEqual(eq.profiles.count, 1)
    }

    /// Deleting the last profile while on leaves fresh bands, not a switch
    /// that does nothing; while off it leaves nothing.
    @MainActor
    func testDeletingTheLastProfileWhileOnLeavesFreshBands() throws {
        let (eq, _, _) = store()
        eq.isOn = true
        let first = try XCTUnwrap(eq.selected)
        eq.update(first.id) { $0.filters[0].gain = 6 }
        eq.remove(first.id)
        let fresh = try XCTUnwrap(eq.selected)
        XCTAssertNotEqual(fresh.id, first.id)
        XCTAssertTrue(fresh.filters.allSatisfy { $0.gain == 0 })
        eq.isOn = false
        eq.remove(fresh.id)
        XCTAssertTrue(eq.profiles.isEmpty)
    }

    /// A preset lies over the ten bands; a profile that is not the ten
    /// bands is left alone and the preset becomes a profile of its own.
    @MainActor
    func testAPresetSetsTheBandsAndNeverOverwritesACorrection() throws {
        let (eq, _, _) = store()
        eq.isOn = true
        let bands = try XCTUnwrap(eq.selected)
        XCTAssertEqual(eq.apply(.bassBoost, to: bands.id)?.id, bands.id)
        XCTAssertEqual(eq.selected?.filters.map(\.gain), EQPreset.bassBoost.gains)
        XCTAssertEqual(eq.profiles.count, 1)

        eq.flatten(bands.id)
        XCTAssertTrue(try XCTUnwrap(eq.selected).filters.allSatisfy { $0.gain == 0 })

        let aria = try XCTUnwrap(try eq.importProfile(text: sample, name: "Aria")).profile
        XCTAssertFalse(aria.isBands)
        let made = try XCTUnwrap(eq.apply(.vocal, to: aria.id))
        XCTAssertEqual(made.name, "Vocals Forward")
        XCTAssertEqual(eq.selectedID, made.id)
        XCTAssertEqual(eq.profiles.first { $0.id == aria.id }, aria, "the correction is as it was")
        XCTAssertEqual(eq.profiles.count, 3)

        for preset in EQPreset.allCases {
            XCTAssertEqual(preset.gains.count, EQBands.frequencies.count, preset.title)
            XCTAssertTrue(preset.gains.allSatisfy { abs($0) <= EQBands.reach }, preset.title)
        }
        XCTAssertEqual(Set(EQPreset.allCases.map(\.title)).count, EQPreset.allCases.count)
    }

    /// A profile made here keeps its own level: the preamp is just low
    /// enough that nothing is louder than the recording. An imported one
    /// keeps its file's preamp, and so does one kept before this existed.
    @MainActor
    func testTheLevelFitsItselfForBandsAndAnImportKeepsItsOwn() throws {
        var bands = EQBands.profile(gains: EQPreset.bassBoost.gains)
        XCTAssertLessThan(bands.clampedPreamp, -5.9)
        XCTAssertEqual(EQMath.peak(bands), 0, accuracy: 0.11)
        XCTAssertTrue(EQMath.mpvFilter(bands).contains("firequalizer"))
        XCTAssertTrue(EQProfileText.export(bands).hasPrefix("Preamp: \(String(format: "%.1f", bands.clampedPreamp)) dB"))
        // Only cuts: nothing to make room for.
        XCTAssertEqual(EQBands.profile(gains: EQPreset.bassCut.gains).clampedPreamp, 0)
        // Switched off, the preamp is the one set.
        bands.autoPreamp = false
        bands.preamp = -2
        XCTAssertEqual(bands.clampedPreamp, -2)
        XCTAssertGreaterThan(EQMath.peak(bands), 3)

        let (eq, _, _) = store()
        let aria = try XCTUnwrap(try eq.importProfile(text: sample, name: "Aria")).profile
        XCTAssertFalse(aria.autoPreamp)
        XCTAssertEqual(aria.clampedPreamp, -6.2)

        let old = #"{"id":"6F0E3C0A-0000-4000-8000-000000000001","name":"Old","preamp":-3,"filters":[]}"#
        let read = try JSONDecoder().decode(EQProfile.self, from: Data(old.utf8))
        XCTAssertFalse(read.autoPreamp)
        XCTAssertEqual(read.clampedPreamp, -3)
        let again = try JSONDecoder().decode(EQProfile.self, from: JSONEncoder().encode(EQBands.profile()))
        XCTAssertTrue(again.autoPreamp)
    }

    func testWordsUnderTheBands() {
        XCTAssertEqual(EQBands.frequencies.map(EQBands.short), ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"])
        XCTAssertEqual(EQBands.short(2500), "2.5k")
        XCTAssertEqual(EQBands.short(105), "105")
    }

    /// Nothing the app shows names a website to get profiles from.
    func testNoWebsiteIsNamed() {
        let shown = [SettingsCopy.equalizer.text, SettingsCopy.equalizerProfiles.text, SettingsCopy.equalizerBands.text,
                     SettingsCopy.equalizerAutoLevel.text, SettingsCopy.equalizerPreamp.text, SettingsCopy.equalizerMusicOnly.text,
                     EQProfileText.Failure.graphicEQ.message, EQProfileText.Failure.nothingFound.message,
                     EQProfileText.Failure.tooLong.message]
        for text in shown {
            XCTAssertFalse(text.lowercased().contains("squig"), text)
            XCTAssertFalse(text.contains("http"), text)
        }
    }

    @MainActor
    func testEverythingIsKeptForTheNextLaunch() throws {
        let name = UUID().uuidString
        let (eq, _, defaults) = store(name)
        try eq.importProfile(text: sample, name: "Aria")
        eq.addEmpty()
        eq.isOn = true
        eq.musicOnly = false
        let chosen = eq.selectedID

        let live = EqualizerLive()
        let again = Equalizer(defaults: defaults, live: live)
        XCTAssertTrue(again.isOn)
        XCTAssertFalse(again.musicOnly)
        XCTAssertEqual(again.profiles.map(\.name), ["Aria", "New Profile"])
        XCTAssertEqual(again.selectedID, chosen)
        XCTAssertEqual(again.profiles[0].filters.count, 5)
        XCTAssertEqual(again.profiles[1].filters.count, 10, "a new profile is ten bands")
        XCTAssertEqual(live.state.music?.name, "New Profile", "and it is playing from the launch")
        defaults.removePersistentDomain(forName: "eq-tests-\(name)")
    }

    @MainActor
    func testNamesStayApartAndRemovingTheOneInUsePicksAnother() throws {
        let (eq, _, _) = store()
        let a = try XCTUnwrap(try eq.importProfile(text: sample, name: "Aria")).profile
        let b = try XCTUnwrap(try eq.importProfile(text: sample, name: "Aria")).profile
        let c = try XCTUnwrap(try eq.importProfile(text: sample, name: "Aria")).profile
        XCTAssertEqual([a.name, b.name, c.name], ["Aria", "Aria 2", "Aria 3"])
        XCTAssertEqual(eq.selectedID, c.id)
        eq.remove(c.id)
        XCTAssertEqual(eq.selectedID, a.id)
        eq.remove(b.id)
        XCTAssertEqual(eq.selectedID, a.id, "removing another leaves the choice alone")
        eq.remove(a.id)
        XCTAssertNil(eq.selectedID)
        XCTAssertNil(eq.selected)
    }

    @MainActor
    func testABadFileAddsNothing() {
        let (eq, _, _) = store()
        XCTAssertThrowsError(try eq.importProfile(text: "GraphicEQ: 20 0; 30 1", name: "x"))
        XCTAssertTrue(eq.profiles.isEmpty)
    }

    @MainActor
    func testNoMoreProfilesThanTheLimit() {
        let (eq, _, _) = store()
        for _ in 0..<EQLimits.maxProfiles { XCTAssertNotNil(eq.add(EQProfile(name: "p"))) }
        XCTAssertNil(eq.addEmpty())
        XCTAssertEqual(eq.profiles.count, EQLimits.maxProfiles)
    }

    // MARK: mpv

    /// A video's equalizer is on mpv from the moment its player is made, and
    /// follows the settings while it plays.
    @MainActor
    func testMPVCarriesTheEqualizerAndFollowsIt() throws {
        #if canImport(Libmpv)
        let live = EqualizerLive.shared
        let was = live.state
        defer { live.set(music: was.music, video: was.video) }
        let profile = EQProfile(name: "p", preamp: -3, filters: [EQFilter(kind: .lowShelf, frequency: 105, gain: 3, q: 0.7)])

        live.set(music: profile, video: nil)
        let plain = try XCTUnwrap(MPVEngine(layer: MPVMetalLayer()), "libmpv started")
        XCTAssertEqual(plain.debugValue("af") ?? "", "", "music only: nothing on a video")
        plain.shutdown()

        live.set(music: profile, video: profile)
        let engine = try XCTUnwrap(MPVEngine(layer: MPVMetalLayer()), "libmpv started")
        defer { engine.shutdown() }
        XCTAssertTrue(engine.debugValue("af")?.contains("firequalizer") == true, engine.debugValue("af") ?? "nil")
        XCTAssertTrue(engine.debugValue("af")?.contains("entry(20000.0,-3.00)") == true, "the preamp alone, away from the shelf")

        var louder = profile
        louder.preamp = 0
        live.set(music: louder, video: louder)
        XCTAssertTrue(engine.debugValue("af")?.contains("entry(20000.0,0.00)") == true, engine.debugValue("af") ?? "nil")

        live.set(music: louder, video: nil)
        XCTAssertEqual(engine.debugValue("af") ?? "", "", "switched off while playing")
        #else
        throw XCTSkip("no libmpv in this build")
        #endif
    }

    // MARK: Which engine

    func testAnEqualizedVideoIsMPVsUnlessOnlyAVPlayerWillDo() {
        var r = EnginePolicy.Request(platform: .iPhone, mpvAvailable: true)
        XCTAssertEqual(EnginePolicy.choose(r), .apple)
        r.equalizes = true
        XCTAssertEqual(EnginePolicy.choose(r), .mpv)
        r.isHLS = true
        XCTAssertEqual(EnginePolicy.choose(r), .mpv, "a converted stream too: AVPlayer cannot filter either")
        r.platform = .iPad
        XCTAssertEqual(EnginePolicy.choose(r), .mpv)
        r.platform = .mac
        XCTAssertEqual(EnginePolicy.choose(r), .mpv)

        r.requiresApple = true
        XCTAssertEqual(EnginePolicy.choose(r), .apple, "Picture in Picture, AirPlay and SharePlay play without it")
        r.requiresApple = false
        r.preference = .apple
        XCTAssertEqual(EnginePolicy.choose(r), .apple, "the engine setting is a decision already made")
        r.preference = .automatic
        r.isDownload = true
        XCTAssertEqual(EnginePolicy.choose(r), .apple, "a download saved as a stream only AVFoundation opens")
        r.isDownload = false
        r.mpvAvailable = false
        XCTAssertEqual(EnginePolicy.choose(r), .apple)
    }
}
