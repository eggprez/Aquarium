//  Renders the Apple TV's audio sync test clips, one for each preset frame
//  rate the app keeps a delay for — 24, 25, 30, 50 and 60:
//
//      for r in 24 25 30 50 60; do
//          swift Tools/SyncTestClip/make-sync-test.swift $r Aquarium/Player/TV/SyncTest-$r.mov
//      done
//
//  A ruler of milliseconds, −300 to +300, with a line sweeping across it in
//  real time: the line crosses 0 on the frame the beep starts on, so where the
//  line is when the beep is heard is how far out the sound is. Four dots count
//  in to each beat, and a bar and a disc flash on the beat frame alone. A beat
//  comes once a second: often enough that the phone has five in about five
//  seconds, rarely enough to stay well under three flashes a second.
//
//  On the beat frame the whole picture inverts — white where it was blue,
//  blue where it was white — for that one frame. That is for the iPhone
//  app's camera (Settings → Audio → Measure Apple TV sync), which times the
//  flash against the beep: a flash across the whole screen is seen however
//  little of the frame the television fills, and a camera's sensor reads
//  its rows one after another, so a flash in every row lets the phone see
//  it arrive row by row and work out when it began to better than one of
//  its own frames; see `SyncFlashDetector`. The Apple TV draws a code in
//  the top-right corner over the clip saying which rate it is and the delay
//  in force, which the phone reads from the same picture (`SyncCode`), so
//  nothing has to pass between the two devices.
//
//  The player picks a delay by the frame rate of what is playing, and each
//  clip is played the way a video at its rate is: the 60 fps clip leaves the
//  display as the Home screen has it and measures the lag of that mode; the
//  23.976 fps one is the rate films are, so with Match Frame Rate on the
//  television switches to 24 Hz for it as it does for a film, and the test
//  measures the lag of a film-rate picture — a television does different work
//  on one, and is often later with it. 24 and 30 are rendered at their NTSC
//  rates, 23.976 and 29.97, which is what the files at those rates are.
//  The beat is always on a frame boundary and a whole sample (a 29.97 frame
//  is 1601.6 samples at 48 kHz, so a beat must fall on every fifth frame,
//  which the fifteenth of every thirty does), so
//  picture and sound agree to the sample. The audio
//  is ALAC, not AAC: AAC's encoder priming would move the beep ~21 ms against
//  the picture in any player that ignored the edit list, and a sync test
//  can't carry an error of its own.
//
//  The sound is 5.1 with the beep in the centre channel alone, because that
//  is where a film's dialogue is: a soundbar or receiver may run stereo
//  through an upmixer and discrete channels through something else, and the
//  two can come out tens of milliseconds apart. On a stereo output mpv folds
//  the centre into both sides, 3 dB down, which the beep's level allows for.
//
//  After writing, the clip is read back and every beep's first sample checked
//  against its beat frame's time.

import AVFoundation
import CoreGraphics
import CoreText
import Foundation

/// Frame duration in 1/120000 s, and frames a cycle (a beat every second
/// or so, mid-cycle, away from the loop point), per rate. 24 and 30 are
/// their NTSC rates, 24000/1001 and 30000/1001.
let rates: [String: (ticks: Int64, framesPerCycle: Int, shown: String)] = [
    "24": (5005, 24, "23.976"),
    "25": (4800, 25, "25"),
    "30": (4004, 30, "29.97"),
    "50": (2400, 50, "50"),
    "60": (2000, 60, "60"),
]
guard CommandLine.arguments.count == 3, let rate = rates[CommandLine.arguments[1]] else {
    print("usage: make-sync-test.swift <24|25|30|50|60> <output.mov>")
    exit(1)
}
let rateName = CommandLine.arguments[1]
let outURL = URL(fileURLWithPath: CommandLine.arguments[2])
try? FileManager.default.removeItem(at: outURL)

let width = 1920, height = 1080
let timescale: CMTimeScale = 120_000
let frameTicks = rate.ticks
let framesPerCycle = rate.framesPerCycle
let beatFrame = framesPerCycle / 2       // mid-cycle, away from the loop point
let cycles = 15                          // ~15 s, then mpv loops it
let totalFrames = framesPerCycle * cycles
let sampleRate = 48000
/// The sample `n` frames in begins on. Exact for every frame at the whole
/// rates and for every fifth at 29.97, which the beats and the end all are.
func sample(atFrame n: Int) -> Int {
    let ticks = n * Int(frameTicks) * sampleRate
    precondition(ticks % Int(timescale) == 0, "frame \(n) is not on a sample")
    return ticks / Int(timescale)
}
/// One 23.976 frame long, whichever clip: long enough to hear at 60 fps,
/// where a frame is 17 ms.
let beepLength = 2002
let beepHz = 1000.0
let modeName = "\(rateName) fps delay · this clip is \(rate.shown) fps"

// MARK: - Drawing

let blue = CGColor(srgbRed: 0.20, green: 0.45, blue: 0.74, alpha: 1)
let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let dim = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55)
let dimBlue = CGColor(srgbRed: 0.20, green: 0.45, blue: 0.74, alpha: 0.55)

let rulerLeft = 200.0, rulerRight = 1720.0
let rulerY = 560.0                      // from the top
let centreX = (rulerLeft + rulerRight) / 2
let pxPerMs = (rulerRight - rulerLeft) / 600

/// CoreGraphics counts up from the bottom; everything here is laid out from
/// the top, like the screen.
func y(_ top: Double) -> Double { Double(height) - top }

func font(_ size: CGFloat, bold: Bool = false) -> CTFont {
    let base = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)!
    return base
}

func text(_ ctx: CGContext, _ string: String, size: CGFloat, bold: Bool = false,
          colour: CGColor = white, x: Double, top: Double, align: Double = 0.5) {
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font(size, bold: bold),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    ctx.textPosition = CGPoint(x: x - bounds.width * align, y: y(top) - Double(size) * 0.75)
    CTLineDraw(line, ctx)
}

func draw(frame n: Int, into ctx: CGContext) {
    let f = n % framesPerCycle
    let fromBeat = f - beatFrame
    let ms = Double(fromBeat) * Double(frameTicks) / Double(timescale) * 1000
    // The beat: the whole picture inverts for exactly one frame.
    let onBeat = fromBeat == 0
    let back = onBeat ? white : blue
    let fore = onBeat ? blue : white
    let dimFore = onBeat ? dimBlue : dim

    ctx.setFillColor(back)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    text(ctx, "Audio Sync", size: 96, bold: true, colour: fore, x: Double(width) / 2, top: 110)
    text(ctx, modeName, size: 40, colour: dimFore, x: Double(width) / 2, top: 236)
    // The player's Sync tab is one swipe down from the picture, and its
    // steps are what the line under the dots means by − and +.
    text(ctx, "Swipe down to adjust audio sync", size: 44, bold: true, colour: fore, x: Double(width) / 2, top: 392)

    // The ruler: a tick every 10 ms, longer every 50, labelled every 100.
    ctx.setFillColor(fore)
    ctx.fill(CGRect(x: rulerLeft, y: y(rulerY) - 2, width: rulerRight - rulerLeft, height: 4))
    for tick in stride(from: -300, through: 300, by: 10) {
        let x = centreX + Double(tick) * pxPerMs
        let long = tick % 50 == 0
        let h = tick == 0 ? 90.0 : long ? 50.0 : 26.0
        ctx.fill(CGRect(x: x - (long ? 2 : 1.5), y: y(rulerY) - h / 2, width: long ? 4 : 3, height: h))
        if tick % 100 == 0 {
            let label = tick == 0 ? "0 ms" : tick < 0 ? "−\(-tick)" : "+\(tick)"
            text(ctx, label, size: 30, colour: dimFore, x: x, top: rulerY + 56)
        }
    }

    // The line, where it is against the beat — only while within the ruler.
    if abs(ms) <= 300.5 {
        let x = centreX + ms * pxPerMs
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.85, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(x: x - 5, y: y(rulerY) - 70, width: 10, height: 140))
    }

    // Four dots counting in, filled an eighth of a beat apart, cleared on the beat.
    let dotTop = 800.0
    for k in 0..<4 {
        let rect = CGRect(x: 250 + Double(k) * 110 - 36, y: y(dotTop) - 36, width: 72, height: 72)
        let filled = f < beatFrame && Double(f) >= Double(k * framesPerCycle) / 8
        ctx.setStrokeColor(fore)
        ctx.setLineWidth(10)
        if filled {
            ctx.setFillColor(fore)
            ctx.fillEllipse(in: rect)
        } else {
            ctx.strokeEllipse(in: rect.insetBy(dx: 5, dy: 5))
        }
    }

    // The bar and the disc fill on the beat frame as well.
    ctx.setFillColor(fore)
    let barHeight = onBeat ? 240.0 : 36.0
    ctx.fill(CGRect(x: centreX - 22, y: y(dotTop) - barHeight / 2, width: 44, height: barHeight))
    let disc = CGRect(x: 1560 - 110, y: y(dotTop) - 110, width: 220, height: 220)
    if onBeat {
        ctx.fillEllipse(in: disc)
    } else {
        ctx.setStrokeColor(dimFore)
        ctx.setLineWidth(8)
        ctx.strokeEllipse(in: disc.insetBy(dx: 4, dy: 4))
    }

    text(ctx, "The beep should land on the flash. Heard before it: press −. After it: press +.",
         size: 34, colour: dimFore, x: Double(width) / 2, top: 985)
    text(ctx, "Or let the iPhone app measure it: Settings › Audio › Measure Apple TV sync",
         size: 30, colour: dimFore, x: Double(width) / 2, top: 1032)
}

// MARK: - Sound

/// C L R Ls Rs LFE: the order Apple Lossless keeps 5.1 in.
let channels = 6
let centre = 0
let layoutTag = kAudioChannelLayoutTag_AAC_5_1

/// The whole track, 5.1 Int16: a 1 kHz beep `beepLength` samples long in the
/// centre channel on every beat, with 2 ms ramps so it clicks on neither
/// edge. The ramp-in starts on the beat's first sample.
func beepSamples() -> [Int16] {
    var out = [Int16](repeating: 0, count: sample(atFrame: totalFrames) * channels)
    let ramp = sampleRate / 500
    for cycle in 0..<cycles {
        let start = sample(atFrame: cycle * framesPerCycle + beatFrame)
        for i in 0..<beepLength {
            let envelope = min(1, Double(min(i, beepLength - 1 - i)) / Double(ramp))
            let value = sin(2 * .pi * beepHz * Double(i) / Double(sampleRate)) * envelope * 0.7
            let sample = Int16(value * Double(Int16.max))
            out[(start + i) * channels + centre] = sample
        }
    }
    return out
}

// MARK: - Writing

let writer = try AVAssetWriter(outputURL: outURL, fileType: .mov)

let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height,
    AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ],
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 1_500_000,
        // A keyframe every other beat: every beat doubled the file.
        AVVideoMaxKeyFrameIntervalKey: framesPerCycle * 2,
        AVVideoExpectedSourceFrameRateKey: Int(rateName)!,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoAllowFrameReorderingKey: false,
    ],
])
videoInput.expectsMediaDataInRealTime = false
// QuickTime's default of 600 can't hold 1001/24000 s: every frame time would
// be rounded, up to 0.8 ms either way.
videoInput.mediaTimeScale = timescale
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: width,
    kCVPixelBufferHeightKey as String: height,
])

var layout = AudioChannelLayout()
layout.mChannelLayoutTag = layoutTag
let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
    AVFormatIDKey: kAudioFormatAppleLossless,
    AVSampleRateKey: sampleRate,
    AVNumberOfChannelsKey: channels,
    AVEncoderBitDepthHintKey: 16,
    AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
])
audioInput.expectsMediaDataInRealTime = false

writer.add(videoInput)
writer.add(audioInput)
guard writer.startWriting() else { fatalError("start: \(writer.error!)") }
writer.startSession(atSourceTime: .zero)

let queue = DispatchQueue(label: "write")
let group = DispatchGroup()

group.enter()
var nextFrame = 0
videoInput.requestMediaDataWhenReady(on: queue) {
    while videoInput.isReadyForMoreMediaData {
        guard nextFrame < totalFrames else {
            videoInput.markAsFinished()
            group.leave()
            return
        }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        let pixels = buffer!
        CVPixelBufferLockBaseAddress(pixels, [])
        let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        draw(frame: nextFrame, into: ctx)
        CVPixelBufferUnlockBaseAddress(pixels, [])
        let time = CMTime(value: Int64(nextFrame) * frameTicks, timescale: timescale)
        adaptor.append(pixels, withPresentationTime: time)
        nextFrame += 1
    }
}

let samples = beepSamples()
var asbd = AudioStreamBasicDescription(
    mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
    mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
    mBytesPerPacket: UInt32(channels * 2), mFramesPerPacket: 1, mBytesPerFrame: UInt32(channels * 2),
    mChannelsPerFrame: UInt32(channels),
    mBitsPerChannel: 16, mReserved: 0
)
var pcmFormat: CMAudioFormatDescription?
CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd,
                               layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: &layout,
                               magicCookieSize: 0, magicCookie: nil, extensions: nil,
                               formatDescriptionOut: &pcmFormat)

group.enter()
let chunk = 4800
var nextSample = 0
let totalSamples = samples.count / channels
audioInput.requestMediaDataWhenReady(on: queue) {
    while audioInput.isReadyForMoreMediaData {
        guard nextSample < totalSamples else {
            audioInput.markAsFinished()
            group.leave()
            return
        }
        let count = min(chunk, totalSamples - nextSample)
        let bytes = count * channels * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes,
                                           blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                           dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
                                           blockBufferOut: &block)
        samples.withUnsafeBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress! + nextSample * channels * 2, blockBuffer: block!,
                                              offsetIntoDestination: 0, dataLength: bytes)
        }
        var sampleBuffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block!, formatDescription: pcmFormat!, sampleCount: count,
            presentationTimeStamp: CMTime(value: Int64(nextSample), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sampleBuffer
        )
        audioInput.append(sampleBuffer!)
        nextSample += count
    }
}

group.wait()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
guard writer.status == .completed else { fatalError("write: \(String(describing: writer.error))") }

// MARK: - Checking

/// Read the sound back as a player would, and find where each beep begins.
let asset = AVURLAsset(url: outURL)
let reader = try AVAssetReader(asset: asset)
let track = asset.tracks(withMediaType: .audio)[0]
let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
    AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
    AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
])
reader.add(output)
reader.startReading()
var decoded: [Int16] = []
while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
    let length = CMBlockBufferGetDataLength(block)
    var chunk = [Int16](repeating: 0, count: length / 2)
    chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
    decoded += chunk
}
var worst = 0
var found = 0
var strays = 0
var i = 0
while i < decoded.count / channels {
    let frame = decoded[i * channels..<(i + 1) * channels]
    if frame.contains(where: { $0 != 0 }) {
        // Nothing but the centre may carry sound.
        if frame.enumerated().contains(where: { $0.offset != centre && $0.element != 0 }) { strays += 1 }
        // The ramp's first sample is 0 by construction, so the beep starts
        // one sample before the first one that isn't.
        let start = i - 1
        let expected = sample(atFrame: found * framesPerCycle + beatFrame)
        worst = max(worst, abs(start - expected))
        found += 1
        i = start + beepLength + 1
    } else {
        i += 1
    }
}
let size = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int) ?? 0
print("wrote \(outURL.lastPathComponent): \(totalFrames) frames, \(found)/\(cycles) beeps, worst offset \(worst) samples, \(size / 1024) KB")
if found != cycles || worst > 1 || strays > 0 { exit(2) }
