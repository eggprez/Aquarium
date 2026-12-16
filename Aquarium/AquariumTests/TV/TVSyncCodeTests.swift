//  The sync clip's code (`SyncCode`, drawn by Player/TV/SyncCodeOverlay.swift),
//  the per-rate delays it stands for (`PlayerModel.DelayRate`,
//  `Preferences.audioDelay(forRate:)`), and the clips the Apple TV build ships.

#if os(tvOS)
import XCTest
import CoreImage
import CoreImage.CIFilterBuiltins
import AVFoundation
@testable import Aquarium

@MainActor
final class TVSyncCodeTests: TVUnitTestCase {
    // MARK: The payload

    func testPayloadNamesVersionRateAndDelay() {
        XCTAssertEqual(SyncCode(fps: 24, delayMilliseconds: 0).payload, "AQSYNC:1:24:0")
        XCTAssertEqual(SyncCode(fps: 60, delayMilliseconds: -45).payload, "AQSYNC:1:60:-45")
        XCTAssertEqual(SyncCode(fps: 25, delayMilliseconds: 120).payload, "AQSYNC:1:25:120")
    }

    func testPayloadRoundTrips() {
        for fps in [24, 25, 30, 50, 60, 48, 120] {
            for delay in [-5000, -50, -5, 0, 5, 50, 5000] {
                let code = SyncCode(fps: fps, delayMilliseconds: delay)
                XCTAssertEqual(SyncCode(payload: code.payload), code)
            }
        }
        XCTAssertEqual(SyncCode(payload: "  AQSYNC:1:24:15\n"), SyncCode(fps: 24, delayMilliseconds: 15), "whitespace around a read")
    }

    /// Measure every rate's version 2 codes were taken out (2026-12-13):
    /// only a single clip's code is read.
    func testOnlyASingleClipsCodeIsRead() {
        XCTAssertEqual(SyncCode(fps: 24, delayMilliseconds: -35).payload, "AQSYNC:1:24:-35")
        for text in ["AQSYNC:2:24:-35:2:5", "AQSYNC:1:24:0:1:5", "AQSYNC:3:24:0"] {
            XCTAssertNil(SyncCode(payload: text), text)
        }
    }

    func testOtherTextIsNotACode() {
        for text in ["", "AQSYNC", "AQSYNC:1:24", "AQSYNC:2:24:0", "XQSYNC:1:24:0", "AQSYNC:1:0:0",
                     "AQSYNC:1:-24:0", "AQSYNC:1:24:5001", "AQSYNC:1:24:-5001", "AQSYNC:1:24:0:extra",
                     "AQSYNC:1:twentyfour:0", "https://example.com"] {
            XCTAssertNil(SyncCode(payload: text), text)
        }
    }

    /// The code drawn the way the overlay draws it, read back the way a
    /// camera would: what the iPhone's Measure screen depends on.
    func testDrawnCodeReadsBack() throws {
        try readsBack(SyncCode(fps: 24, delayMilliseconds: -35).payload)
        try readsBack(SyncCode(fps: 60, delayMilliseconds: 135).payload)
    }

    private func readsBack(_ payload: String) throws {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        let small = try XCTUnwrap(filter.outputImage)
        let scale = (300 / small.extent.width).rounded(.down)
        XCTAssertGreaterThanOrEqual(scale, 1, "a whole number of pixels per module")
        let image = small.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let read = detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(read, [payload])
    }

    // MARK: Rates

    func testPresetsAreTheFiveClipRates() {
        XCTAssertEqual(PlayerModel.DelayRate.presets.map(\.fps), [24, 25, 30, 50, 60])
        XCTAssertEqual(PlayerModel.DelayRate(fps: 30).name, "30 fps")
        XCTAssertEqual(PlayerModel.DelayRate(fps: 25).resource, "SyncTest-25")
    }

    func testFilmAndNTSCRatesRoundToTheirPreset() {
        XCTAssertEqual(PlayerModel.DelayRate(frameRate: 23.976).fps, 24)
        XCTAssertEqual(PlayerModel.DelayRate(frameRate: 29.97).fps, 30)
        XCTAssertEqual(PlayerModel.DelayRate(frameRate: 59.94).fps, 60)
        XCTAssertEqual(PlayerModel.DelayRate(frameRate: 50).fps, 50)
        XCTAssertEqual(PlayerModel.DelayRate(frameRate: nil).fps, 60, "unknown rate: the 60 fps delay")
        XCTAssertEqual(PlayerModel.DelayRate(frameRate: 0).fps, 60)
        XCTAssertEqual(PlayerModel.DelayRate(fps: 24).clipRate, 24000.0 / 1001, accuracy: 1e-9)
        XCTAssertEqual(PlayerModel.DelayRate(fps: 30).clipRate, 30000.0 / 1001, accuracy: 1e-9)
        XCTAssertEqual(PlayerModel.DelayRate(fps: 25).clipRate, 25)
        XCTAssertLessThan(PlayerModel.DelayRate(fps: 24), PlayerModel.DelayRate(fps: 25))
    }

    /// The clips beat once a second (a frame-exact, sample-exact second at
    /// each rate), so the phone has its five beats in about five seconds.
    func testEveryClipBeatsOnceASecond() async throws {
        for rate in PlayerModel.DelayRate.presets {
            let url = try XCTUnwrap(Bundle.main.url(forResource: rate.resource, withExtension: "mov"))
            let starts = try await beepStarts(url)
            XCTAssertGreaterThanOrEqual(starts.count, 10, "\(rate.name): \(starts.count) beeps")
            let beat = Double(rate.fps) / rate.clipRate   // one cycle is `fps` frames
            for (a, b) in zip(starts, starts.dropFirst()) {
                XCTAssertEqual(Double(b - a) / 48_000, beat, accuracy: 1.0 / 48_000, "\(rate.name)")
            }
        }
    }

    /// The beep is where a film's dialogue is: 5.1, in the centre alone.
    func testEveryClipBeepsInTheCentreOfFivePointOne() async throws {
        for rate in PlayerModel.DelayRate.presets {
            let url = try XCTUnwrap(Bundle.main.url(forResource: rate.resource, withExtension: "mov"))
            let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first
            let formats = try await XCTUnwrap(track).load(.formatDescriptions)
            let format = try XCTUnwrap(formats.first)
            XCTAssertEqual(format.audioStreamBasicDescription?.mChannelsPerFrame, 6, rate.name)
            var size = 0
            let layout = CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: &size)
            XCTAssertEqual(layout?.pointee.mChannelLayoutTag, kAudioChannelLayoutTag_AAC_5_1, "\(rate.name): centre first")
            let samples = try await clipSamples(url)
            for channel in 0..<6 {
                let loudest = stride(from: channel, to: samples.count, by: 6).map { abs(Int(samples[$0])) }.max() ?? 0
                if channel == 0 { XCTAssertGreaterThan(loudest, 20_000, rate.name) }
                else { XCTAssertEqual(loudest, 0, "\(rate.name), channel \(channel)") }
            }
        }
    }

    /// The first sample of every beep in a clip's centre channel, at 48 kHz.
    private func beepStarts(_ url: URL) async throws -> [Int] {
        let all = try await clipSamples(url)
        let samples = stride(from: 0, to: all.count, by: 6).map { all[$0] }
        var starts: [Int] = []
        var i = 0
        while i < samples.count {
            if samples[i] != 0 {
                starts.append(i - 1)
                i += 2002 + 1
            } else {
                i += 1
            }
        }
        return starts
    }

    /// A clip's sound as it is stored: six channels, interleaved.
    private func clipSamples(_ url: URL) async throws -> [Int16] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [Int16] = []
        while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Int16](repeating: 0, count: length / 2)
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            samples += chunk
        }
        return samples
    }

    func testEveryPresetClipShipsWithTheTVBuild() {
        for rate in PlayerModel.DelayRate.presets {
            XCTAssertNotNil(Bundle.main.url(forResource: rate.resource, withExtension: "mov"), "\(rate.resource).mov missing")
        }
    }

    // MARK: A delay per rate (the Apple TV's)

    func testDelaysAreKeptPerRateWithSixtyAsTheMainOne() {
        let prefs = Preferences.shared
        let saved = (prefs.audioDelay, prefs.audioDelaysByRate)
        defer { prefs.audioDelay = saved.0; prefs.audioDelaysByRate = saved.1 }
        prefs.audioDelay = 0
        prefs.audioDelaysByRate = [:]

        prefs.setAudioDelay(0.040, forRate: 24)
        prefs.setAudioDelay(-0.020, forRate: 60)
        prefs.setAudioDelay(0.015, forRate: 48)
        XCTAssertEqual(prefs.audioDelay(forRate: 24), 0.040, accuracy: 1e-9)
        XCTAssertEqual(prefs.audioDelay(forRate: 60), -0.020, accuracy: 1e-9)
        XCTAssertEqual(prefs.audioDelay, -0.020, accuracy: 1e-9, "60 fps is the main delay")
        XCTAssertEqual(prefs.audioDelay(forRate: 48), 0.015, accuracy: 1e-9, "a rate learned from a video")
        XCTAssertEqual(prefs.audioDelay(forRate: 25), 0, "nothing measured is in step")
        XCTAssertNil(prefs.audioDelaysByRate["60"], "60 lives in audioDelay, not the table")

        prefs.setAudioDelay(0.0001, forRate: 24)
        XCTAssertNil(prefs.audioDelaysByRate["24"], "in step is forgotten, not kept as zero")
    }

    func testDelaysStayOnThisDevice() {
        // A room's soundbar lag: not synced (`audio_delay` and
        // `audio_delays_by_rate` are plain defaults).
        let prefs = Preferences.shared
        let saved = prefs.audioDelaysByRate
        defer { prefs.audioDelaysByRate = saved }
        prefs.setAudioDelay(0.030, forRate: 25)
        XCTAssertEqual((UserDefaults.standard.dictionary(forKey: "audio_delays_by_rate") as? [String: Double])?["25"] ?? 0,
                       0.030, accuracy: 1e-9)
    }
}
#endif
