//  The equalizer on a song: the filters run over the sound as AVPlayer makes it.
//
//  AVFoundation lets an app sit in a player item's audio path through an
//  `MTAudioProcessingTap`: the item's audio mix names a tap, and the tap is
//  handed every buffer of decoded sound to change in place before it is
//  played. That is all this is — `EqualizerDSP` over each buffer.
//
//  A tap needs an audio track to hang on, which a file has (downloaded, or
//  streamed as it sits on the server) and an HLS stream never does. So a
//  song the server converts as HLS plays without the equalizer; so would any
//  video on AVPlayer, which is why videos go to mpv for theirs.
//
//  The callbacks run on the thread the sound is made on, where nothing may
//  wait or allocate: the DSP's memory is taken once, up front, and the
//  settings are only read when their lock is free.

import AVFoundation
import Foundation
import MediaToolbox

/// The filters themselves: a chain of second-order sections per channel.
/// Not thread-safe; one owner.
final class EqualizerDSP {
    static let maxChannels = 8

    private let coefficients: UnsafeMutablePointer<Double>
    /// Two numbers of memory per section per channel.
    private let memory: UnsafeMutablePointer<Double>
    private(set) var sections = 0
    private(set) var preamp: Float = 1

    init() {
        coefficients = .allocate(capacity: EQLimits.maxFilters * 5)
        memory = .allocate(capacity: EQLimits.maxFilters * 2 * Self.maxChannels)
        coefficients.initialize(repeating: 0, count: EQLimits.maxFilters * 5)
        memory.initialize(repeating: 0, count: EQLimits.maxFilters * 2 * Self.maxChannels)
    }

    deinit {
        coefficients.deallocate()
        memory.deallocate()
    }

    /// Whether `process` would change anything.
    var isFlat: Bool { sections == 0 && preamp == 1 }

    /// Takes a profile's filters for a sample rate; nil for none. The
    /// filters' memory is kept, so a change mid-song is a change of tone
    /// rather than a click.
    func configure(_ profile: EQProfile?, sampleRate: Double) {
        guard let profile, sampleRate > 0 else {
            sections = 0
            preamp = 1
            return
        }
        var count = 0
        for filter in profile.filters.prefix(EQLimits.maxFilters) where filter.isOn {
            let section = EQMath.biquad(filter, sampleRate: sampleRate)
            guard section != .identity else { continue }
            let at = coefficients + count * 5
            at[0] = section.b0
            at[1] = section.b1
            at[2] = section.b2
            at[3] = section.a1
            at[4] = section.a2
            count += 1
        }
        sections = count
        preamp = Float(pow(10, profile.clampedPreamp / 20))
    }

    func reset() {
        memory.update(repeating: 0, count: EQLimits.maxFilters * 2 * Self.maxChannels)
    }

    /// Filters one channel in place: `frames` samples, `stride` apart.
    func process(_ samples: UnsafeMutablePointer<Float>, frames: Int, stride: Int = 1, channel: Int) {
        guard channel >= 0, channel < Self.maxChannels, frames > 0, !isFlat else { return }
        let gain = preamp
        if gain != 1 {
            var i = 0
            while i < frames {
                samples[i * stride] *= gain
                i += 1
            }
        }
        var s = 0
        while s < sections {
            let c = coefficients + s * 5
            let b0 = c[0], b1 = c[1], b2 = c[2], a1 = c[3], a2 = c[4]
            let m = memory + (channel * EQLimits.maxFilters + s) * 2
            var z1 = m[0], z2 = m[1]
            var i = 0
            while i < frames {
                let x = Double(samples[i * stride])
                let y = b0 * x + z1
                z1 = b1 * x - a1 * y + z2
                z2 = b2 * x - a2 * y
                samples[i * stride] = Float(y)
                i += 1
            }
            // A filter left ringing at nothing would crawl through numbers
            // too small to matter.
            m[0] = abs(z1) < 1e-30 ? 0 : z1
            m[1] = abs(z2) < 1e-30 ? 0 : z2
            s += 1
        }
    }
}

enum EqualizerTap {
    /// What one tap keeps between calls.
    private final class Context {
        let dsp = EqualizerDSP()
        let live: EqualizerLive
        var generation: UInt64 = .max
        var sampleRate = 0.0
        var isFloat = false
        var isInterleaved = false

        init(live: EqualizerLive) { self.live = live }

        func refresh(waiting: Bool) {
            let state = waiting ? live.state : live.stateIfChanged(since: generation)
            guard let state, state.generation != generation else { return }
            generation = state.generation
            dsp.configure(state.music, sampleRate: sampleRate)
        }

        func run(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
            refresh(waiting: false)
            guard isFloat, !dsp.isFlat else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            for (index, buffer) in buffers.enumerated() {
                guard let data = buffer.mData else { continue }
                let samples = data.assumingMemoryBound(to: Float.self)
                if isInterleaved {
                    let channels = Int(buffer.mNumberChannels)
                    guard channels > 0 else { continue }
                    let count = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels))
                    for channel in 0..<min(channels, EqualizerDSP.maxChannels) {
                        dsp.process(samples + channel, frames: count, stride: channels, channel: channel)
                    }
                } else {
                    let count = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                    dsp.process(samples, frames: count, channel: index)
                }
            }
        }
    }

    /// Puts the equalizer on `item`'s sound. Does nothing for an item with
    /// no audio track to tap (an HLS stream), and returns whether it did.
    @discardableResult
    static func attach(to item: AVPlayerItem, live: EqualizerLive = .shared) async -> Bool {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
              let mix = mix(for: track, live: live) else { return false }
        item.audioMix = mix
        return true
    }

    /// An audio mix that runs `track` through the equalizer: what a player
    /// item plays through, and what a reader reads through just the same.
    static func mix(for track: AVAssetTrack, live: EqualizerLive = .shared) -> AVAudioMix? {
        guard let tap = makeTap(live: live) else { return nil }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    private static func makeTap(live: EqualizerLive) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(Context(live: live)).toOpaque(),
            init: { _, clientInfo, storageOut in
                // The context made above is the tap's from here to `finalize`.
                storageOut.pointee = clientInfo
            },
            finalize: { tap in
                Unmanaged<Context>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                let context = Unmanaged<Context>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let flags = format.pointee.mFormatFlags
                context.sampleRate = format.pointee.mSampleRate
                context.isFloat = format.pointee.mFormatID == kAudioFormatLinearPCM
                    && flags & kAudioFormatFlagIsFloat != 0 && format.pointee.mBitsPerChannel == 32
                context.isInterleaved = flags & kAudioFormatFlagIsNonInterleaved == 0
                context.dsp.reset()
                context.generation = .max
                context.refresh(waiting: true)
            },
            unprepare: { _ in },
            process: { tap, frames, _, bufferList, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut) == noErr else { return }
                let context = Unmanaged<Context>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                context.run(bufferList, frames: Int(framesOut.pointee))
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard status == noErr, let tap else {
            // The tap never took the context, so nothing else will let it go.
            if let info = callbacks.clientInfo { Unmanaged<Context>.fromOpaque(info).release() }
            return nil
        }
        return tap
    }
}
