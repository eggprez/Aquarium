//  The phone's camera and microphone, run for one audio sync measurement.
//
//  One capture session carries both, so every frame and every audio buffer
//  is stamped on the same clock; the detectors in `SyncDetector.swift` do
//  the timing and this file does the camera.
//
//  The camera is set up for timing rather than for a picture. The format
//  with the highest frame rate is chosen — 240 fps on any recent iPhone —
//  because a frame is the coarsest the flash can be placed to before the
//  partial-frame reading refines it. The shutter is then locked open for
//  the whole frame: the reading rests on how much of a frame's exposure the
//  flash covered, which only means something when exposures touch end to
//  end with no gap between. Auto exposure is let settle first, so the ISO
//  that goes with the long shutter is the one the room wants, then the
//  brightest part of the picture is checked against the top of the range
//  and the ISO brought down until the television's white isn't clipped —
//  a clipped flash can't be half bright. Focus and white balance are locked
//  as well so nothing drifts under the baseline.
//
//  Frames and audio are handed to a worker on a serial queue; the QR code
//  is looked for on another, since Vision takes longer than a frame. The
//  code is read throughout, not once: in the Apple TV's Measure every rate
//  it changes with each clip, and the beats are filed under the code on
//  screen when they happened (`SyncTally`).

#if os(iOS)

import Accelerate
@preconcurrency import AVFoundation
import Foundation
import Observation
import os
@preconcurrency import Vision

@MainActor
@Observable
final class SyncCapture {
    enum Phase: Equatable {
        case idle
        /// No permission, or no camera.
        case unavailable(String)
        case starting
        /// Letting the exposure settle, then locking it.
        case settling
        /// Running: timing flashes against beeps, and looking for the code
        /// on screen until it is read.
        case measuring
        case done
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// What the television says now, once read — or what was typed in.
    private(set) var code: SyncCode?
    /// Each rate timed so far, in the run's order: one for a single clip.
    private(set) var rates: [SyncTally.Rate] = []
    /// Beats timed with no code ever read, waiting for one typed in.
    private(set) var unlabelled: SyncResult?
    private(set) var flashes = 0
    private(set) var beeps = 0
    /// Beats lined up for the code on screen now.
    private(set) var pairs = 0
    private(set) var droppedFrames = 0
    /// How the camera was set, for the details.
    private(set) var camera = ""
    /// The microphone's own lag, in seconds, as the audio session reports it.
    private(set) var microphoneLatency = 0.0
    /// When measuring began, for the UI's sense of how long it has been
    /// looking for the code.
    private(set) var measuringSince: Date?

    /// How many flash–beep pairs a rate is done at: a beat a second, so
    /// about five seconds of holding still.
    let targetPairs = 5
    /// How long to try for before stopping with what there is: one clip, or
    /// a run through every rate (five clips of ten seconds, each with a
    /// display switch that can take several).
    var timeLimit: TimeInterval = 30
    var runTimeLimit: TimeInterval = 110
    /// When the code was last read, for noticing that a run has ended.
    private var codeSeen: Date?

    nonisolated let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "aquarium.sync-capture")
    private var worker: Worker?
    private var run: Task<Void, Never>?

    nonisolated static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "sync")

    var isRunning: Bool {
        switch phase {
        case .starting, .settling, .measuring: true
        default: false
        }
    }

    /// The rate and delay typed in by hand, for when the code can't be
    /// read; applied at once so the flash length is known from here on.
    func useManualCode(_ manual: SyncCode) {
        code = manual
        #if DEBUG
        if let script {
            script.saw(manual, at: nil)
            script.wrapUp()
            rates = script.rates
            unlabelled = nil
            return
        }
        #endif
        let worker = worker
        let finished = phase == .done
        queue.async {
            worker?.set(code: manual)
            if finished { worker?.tally.wrapUp() }
            let filed = worker?.tally.rates ?? []
            Task { @MainActor in
                self.rates = filed
                if finished, !filed.isEmpty { self.unlabelled = nil }
            }
        }
    }

    func start() {
        guard !isRunning else { return }
        rates = []
        unlabelled = nil
        code = nil
        codeSeen = nil
        flashes = 0
        beeps = 0
        pairs = 0
        droppedFrames = 0
        measuringSince = nil
        phase = .starting
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: TestLaunch.syncMeasureScript) {
            run = Task { await self.play(script: name) }
            return
        }
        #endif
        run = Task { await self.perform() }
    }

    func stop() {
        run?.cancel()
        run = nil
        #if DEBUG
        script = nil
        #endif
        let session = session
        let worker = worker
        queue.async {
            worker?.detecting = false
            if session.isRunning { session.stopRunning() }
            Self.restoreCamera(session)
        }
        if isRunning { phase = .idle }
    }

    // MARK: - The run

    private func perform() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            phase = .unavailable("Aquarium needs the camera to see the flash. Allow it in Settings → Apps → Aquarium.")
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            phase = .unavailable("Aquarium needs the microphone to hear the beep. Allow it in Settings → Apps → Aquarium.")
            return
        }
        guard !Task.isCancelled else { return }
        let queue = queue
        let session = session
        let worker = Worker(queue: queue) { [weak self] event in
            Task { @MainActor in self?.take(event) }
        }
        self.worker = worker

        let setup: Result<Setup, SetupError> = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: Self.configure(session, worker: worker, queue: queue)) }
        }
        let device: AVCaptureDevice
        let frameDuration: Double
        switch setup {
        case .failure(let error):
            phase = .unavailable(error.message)
            return
        case .success(let made):
            device = made.device
            frameDuration = made.frameDuration
        }
        guard !Task.isCancelled else { return }

        phase = .settling
        // Let auto exposure, focus and white balance find the room.
        try? await Task.sleep(for: .seconds(1.0))
        guard !Task.isCancelled else { return }
        var exposure = Self.lockExposure(device, frameDuration: frameDuration)
        for _ in 0..<3 {
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            let brightest = await brightestLevel(worker)
            if brightest >= 248 {
                exposure = Self.adjustExposure(device, by: 0.6, frameDuration: frameDuration)
            } else if brightest < 140 {
                exposure = Self.adjustExposure(device, by: 1.6, frameDuration: frameDuration)
            } else {
                break
            }
        }
        Self.lockFocus(device)
        microphoneLatency = AVAudioSession.sharedInstance().inputLatency
        camera = Self.describe(device, frameDuration: frameDuration)
        Self.log.info("camera \(self.camera, privacy: .public), microphone latency \(self.microphoneLatency * 1000, format: .fixed(precision: 1)) ms")

        queue.async { worker.begin(frameDuration: frameDuration, exposure: exposure) }
        phase = .measuring
        measuringSince = .now

        while !Task.isCancelled, phase == .measuring {
            try? await Task.sleep(for: .milliseconds(250))
            if shouldStop(at: .now) { finish() }
        }
    }

    /// Out of time, or a run whose last clip has been timed and gone.
    private func shouldStop(at now: Date) -> Bool {
        guard let since = measuringSince else { return false }
        let limit = code?.isRun == true ? runTimeLimit : timeLimit
        if now.timeIntervalSince(since) > limit { return true }
        if let code, code.isRun, code.isLastStep, let codeSeen, now.timeIntervalSince(codeSeen) > 4,
           rates.contains(where: { $0.code.step == code.step }) {
            return true
        }
        return false
    }

    private func take(_ event: Worker.Event) {
        switch event {
        case .flash: flashes += 1
        case .beep: beeps += 1
        case .pairs(let count): pairs = count
        case .code(let found):
            code = found
            codeSeen = .now
        case .codeSeen: codeSeen = .now
        case .filed(let filed): rates = filed
        case .complete: finish()
        case .dropped(let count): droppedFrames = count
        }
    }

    private func finish() {
        guard phase == .measuring, let worker else { return }
        run?.cancel()
        run = nil
        let session = session
        queue.async {
            worker.detecting = false
            worker.tally.wrapUp()
            let filed = worker.tally.rates
            let unlabelled = worker.tally.code == nil ? worker.tally.measurement.result() : nil
            session.stopRunning()
            Self.restoreCamera(session)
            Task { @MainActor in
                self.rates = filed
                self.unlabelled = unlabelled
                if !filed.isEmpty || unlabelled != nil {
                    self.phase = .done
                } else {
                    self.phase = .failed(self.flashes == 0
                        ? "No flash was seen. Keep the whole television in the picture, and make sure a sync clip is playing."
                        : self.beeps == 0
                        ? "No beep was heard. Turn the sound up, or bring the phone nearer."
                        : "Only \(self.pairs) beat\(self.pairs == 1 ? "" : "s") lined up. Hold the phone still and try again.")
                }
            }
        }
    }

    #if DEBUG
    /// The tally a script fills, in place of the camera's.
    private var script: SyncTally?

    /// Made-up timings, played as the camera would find them, for the UI
    /// tests (a simulator has no camera): `single` is one 24 fps clip with
    /// the sound 65 ms late; `run` is Measure every rate, each rate later by
    /// its own amount; `nocode` is beats timed with no code ever read.
    private func play(script name: String) async {
        let tally = SyncTally()
        tally.target = targetPairs
        script = tally
        microphoneLatency = 0
        camera = "Script: \(name)"
        phase = .settling
        try? await Task.sleep(for: .milliseconds(300))
        phase = .measuring
        measuringSince = .now
        let lateness: [(fps: Int, late: Double)] = switch name {
        case "run": [(60, 0.040), (24, 0.085), (50, 0.040), (25, 0.080), (30, 0.045)]
        default: [(24, 0.065)]
        }
        var clock = 100.0
        for (index, rate) in lateness.enumerated() {
            if name != "nocode" {
                let found = SyncCode(fps: rate.fps, delayMilliseconds: 0, step: index + 1,
                                     steps: name == "run" ? lateness.count : 1)
                tally.saw(found, at: clock)
                code = found
            }
            for _ in 0..<targetPairs {
                guard !Task.isCancelled else { return }
                clock += 1
                tally.add(SyncFlash(onset: clock, bands: [], frames: 2, strength: 100))
                tally.add(SyncBeep(onset: clock + rate.late, amplitude: 0.3, held: 0.042))
                tally.settle()
                flashes += 1
                beeps += 1
                pairs = tally.pairs
                rates = tally.rates
                try? await Task.sleep(for: .milliseconds(120))
            }
            if name != "nocode" { tally.saw(code!, at: clock + 0.6) }
            clock += 3
        }
        tally.wrapUp()
        rates = tally.rates
        unlabelled = tally.code == nil ? tally.measurement.result() : nil
        phase = .done
    }
    #endif

    private func brightestLevel(_ worker: Worker) async -> Int {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: worker.brightest) }
        }
    }

    // MARK: - The camera

    private struct Setup {
        let device: AVCaptureDevice
        let frameDuration: Double
    }

    private struct SetupError: Error {
        let message: String
    }

    /// Builds the session — the back camera at its fastest frame rate, the
    /// microphone, both outputs on the worker — and starts it. On the
    /// capture queue.
    private nonisolated static func configure(_ session: AVCaptureSession, worker: Worker, queue: DispatchQueue) -> Result<Setup, SetupError> {
        session.beginConfiguration()
        let made = build(session, worker: worker, queue: queue)
        session.commitConfiguration()
        if case .success = made {
            session.startRunning()
        }
        return made
    }

    private nonisolated static func build(_ session: AVCaptureSession, worker: Worker, queue: DispatchQueue) -> Result<Setup, SetupError> {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else {
            return .failure(SetupError(message: "This device has no camera to measure with."))
        }
        guard let format = fastestFormat(of: device) else {
            return .failure(SetupError(message: "The camera has no format the measurement can use."))
        }
        let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        let frameDuration = 1 / fps

        session.sessionPreset = .inputPriority
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }

        do {
            let cameraInput = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(cameraInput) else { return .failure(SetupError(message: "The camera couldn't be opened.")) }
            session.addInput(cameraInput)
            if let microphone = AVCaptureDevice.default(for: .audio) {
                let audioInput = try AVCaptureDeviceInput(device: microphone)
                if session.canAddInput(audioInput) { session.addInput(audioInput) }
            }
        } catch {
            return .failure(SetupError(message: "The camera couldn't be opened: \(error.localizedDescription)"))
        }

        let video = AVCaptureVideoDataOutput()
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        // Every frame matters: a late one is still a timed one.
        video.alwaysDiscardsLateVideoFrames = false
        video.setSampleBufferDelegate(worker, queue: queue)
        guard session.canAddOutput(video) else { return .failure(SetupError(message: "The camera couldn't be read.")) }
        session.addOutput(video)
        if let connection = video.connection(with: .video), connection.isVideoStabilizationSupported {
            connection.preferredVideoStabilizationMode = .off
        }

        let audio = AVCaptureAudioDataOutput()
        audio.setSampleBufferDelegate(worker, queue: queue)
        if session.canAddOutput(audio) { session.addOutput(audio) }

        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let duration = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            // Televisions are the bright thing in the room: start a stop
            // under what the meter would pick.
            device.setExposureTargetBias(max(device.minExposureTargetBias, -1), completionHandler: nil)
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.unlockForConfiguration()
        } catch {
            return .failure(SetupError(message: "The camera couldn't be set up: \(error.localizedDescription)"))
        }
        return .success(Setup(device: device, frameDuration: frameDuration))
    }

    /// The format with the highest frame rate that delivers the luma plane
    /// the detector reads; among those, the largest up to 1080p — a bigger
    /// picture only costs time.
    private nonisolated static func fastestFormat(of device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let usable = device.formats.filter { format in
            let type = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return (type == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
                && dims.width <= 1920 && dims.height <= 1080
        }
        func rate(_ f: AVCaptureDevice.Format) -> Double { f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        func pixels(_ f: AVCaptureDevice.Format) -> Int32 {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return d.width * d.height
        }
        return usable.max { a, b in
            rate(a) != rate(b) ? rate(a) < rate(b) : pixels(a) < pixels(b)
        }
    }

    /// Locks the shutter open for the whole frame at the ISO that keeps the
    /// exposure auto settled on. Returns the exposure in force, seconds.
    private nonisolated static func lockExposure(_ device: AVCaptureDevice, frameDuration: Double) -> Double {
        guard device.isExposureModeSupported(.custom) else { return device.exposureDuration.seconds }
        let format = device.activeFormat
        let wanted = min(frameDuration, format.maxExposureDuration.seconds)
        let duration = max(wanted, format.minExposureDuration.seconds)
        let had = device.exposureDuration.seconds
        let iso = min(max(device.iso * Float(had / duration), format.minISO), format.maxISO)
        do {
            try device.lockForConfiguration()
            device.setExposureModeCustom(duration: CMTime(seconds: duration, preferredTimescale: 1_000_000), iso: iso, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            log.error("exposure lock: \(error.localizedDescription, privacy: .public)")
        }
        return duration
    }

    /// Scales the ISO by `factor`, and the shutter instead once the ISO is
    /// at the end of its range. Returns the exposure in force.
    private nonisolated static func adjustExposure(_ device: AVCaptureDevice, by factor: Float, frameDuration: Double) -> Double {
        guard device.isExposureModeSupported(.custom) else { return device.exposureDuration.seconds }
        let format = device.activeFormat
        var iso = device.iso * factor
        var duration = device.exposureDuration.seconds
        if iso < format.minISO {
            duration *= Double(iso / format.minISO)
            iso = format.minISO
        } else if iso > format.maxISO {
            iso = format.maxISO
        }
        duration = min(max(duration, format.minExposureDuration.seconds), min(frameDuration, format.maxExposureDuration.seconds))
        do {
            try device.lockForConfiguration()
            device.setExposureModeCustom(duration: CMTime(seconds: duration, preferredTimescale: 1_000_000), iso: iso, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            log.error("exposure adjust: \(error.localizedDescription, privacy: .public)")
        }
        return duration
    }

    private nonisolated static func lockFocus(_ device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
            if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
            device.unlockForConfiguration()
        } catch {
            log.error("focus lock: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Hands the camera back to its automatic modes once the session has
    /// stopped, so nothing else that opens it inherits a locked shutter.
    private nonisolated static func restoreCamera(_ session: AVCaptureSession) {
        for input in session.inputs {
            guard let input = input as? AVCaptureDeviceInput, input.device.hasMediaType(.video) else { continue }
            let device = input.device
            guard (try? device.lockForConfiguration()) != nil else { continue }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.setExposureTargetBias(0, completionHandler: nil)
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.unlockForConfiguration()
        }
    }

    private nonisolated static func describe(_ device: AVCaptureDevice, frameDuration: Double) -> String {
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return String(format: "%.0f fps · %d×%d · %.2f ms shutter · ISO %.0f",
                      1 / frameDuration, dims.width, dims.height, device.exposureDuration.seconds * 1000, device.iso)
    }

    // MARK: - The worker

    /// Takes every frame and every audio buffer on the capture queue. Its
    /// state is only ever touched there, which is what `@unchecked` stands
    /// for: the owner reaches it through `queue.async` and nowhere else.
    final class Worker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
        enum Event {
            case flash
            case beep
            /// Beats lined up for the code on screen now.
            case pairs(Int)
            /// A new code on screen.
            case code(SyncCode)
            /// The same code, read again.
            case codeSeen
            /// What has been filed, rate by rate.
            case filed([SyncTally.Rate])
            /// Every rate there is to time has its beats.
            case complete
            case dropped(Int)
        }

        let tally = SyncTally()
        /// Whether flashes and beeps are being timed yet: not until the
        /// exposure is locked.
        var detecting = false
        /// The brightest luma seen lately, 0–255: the 99.9th percentile of
        /// the last sampled frame, for the exposure check.
        private(set) var brightest = 0

        private let queue: DispatchQueue
        private let onEvent: (Event) -> Void
        private var flashDetector: SyncFlashDetector?
        private var beepDetector: SyncBeepDetector?
        private var frameDuration = 1.0 / 30
        private var exposure = 1.0 / 30
        private var frames = 0
        private var dropped = 0
        private var scanning = false
        private var lastScan = -1.0
        private let scanQueue = DispatchQueue(label: "aquarium.sync-scan", qos: .userInitiated)
        private var histogram = [vImagePixelCount](repeating: 0, count: 256)
        private var mono: [Float] = []

        init(queue: DispatchQueue, onEvent: @escaping (Event) -> Void) {
            self.queue = queue
            self.onEvent = onEvent
        }

        func begin(frameDuration: Double, exposure: Double) {
            self.frameDuration = frameDuration
            self.exposure = exposure
            flashDetector = nil
            detecting = true
        }

        /// A code typed in by hand.
        func set(code: SyncCode) {
            tally.saw(code, at: nil)
            flashDetector?.flashDuration = Self.flashDuration(for: code)
            report()
        }

        /// Tells the owner where the tally stands after a change.
        private func report() {
            onEvent(.pairs(tally.pairs))
            onEvent(.filed(tally.rates))
            if detecting, tally.isComplete { onEvent(.complete) }
        }

        /// One television frame: the NTSC rate for 24 and 30, as the clips
        /// are.
        private static func flashDuration(for code: SyncCode) -> Double {
            switch code.fps {
            case 24: 1001.0 / 24000
            case 30: 1001.0 / 30000
            default: 1 / Double(code.fps)
            }
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            if output is AVCaptureVideoDataOutput {
                video(sampleBuffer)
            } else {
                audio(sampleBuffer)
            }
        }

        func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard output is AVCaptureVideoDataOutput, detecting else { return }
            dropped += 1
            onEvent(.dropped(dropped))
        }

        private func video(_ sample: CMSampleBuffer) {
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            frames += 1

            if !scanning, time - lastScan > 0.4 {
                scan(pixels, at: time)
            }

            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return }
            let width = CVPixelBufferGetWidthOfPlane(pixels, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixels, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)

            if !detecting || frames % 10 == 0 {
                measureBrightest(base, width: width, height: height, bytesPerRow: bytesPerRow)
            }
            guard detecting else { return }

            if flashDetector == nil {
                let fullRange = CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                let detector = SyncFlashDetector(width: width, height: height, frameDuration: frameDuration,
                                                 exposure: exposure, fullRange: fullRange)
                detector.flashDuration = tally.code.map(Self.flashDuration(for:))
                flashDetector = detector
            }
            if let flash = flashDetector!.process(luma: base.assumingMemoryBound(to: UInt8.self), bytesPerRow: bytesPerRow, time: time) {
                tally.add(flash)
                tally.settle()
                onEvent(.flash)
                report()
            }
        }

        private func measureBrightest(_ base: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) {
            var buffer = vImage_Buffer(data: base, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
            histogram.withUnsafeMutableBufferPointer { bins in
                _ = vImageHistogramCalculation_Planar8(&buffer, bins.baseAddress!, vImage_Flags(kvImageNoFlags))
            }
            let total = histogram.reduce(0, +)
            var run: vImagePixelCount = 0
            let cut = total / 1000
            var level = 255
            while level > 0 {
                run += histogram[level]
                if run > cut { break }
                level -= 1
            }
            brightest = level
        }

        /// Looks for the code on another queue — Vision takes longer than a
        /// frame — and comes back to this one with what it found.
        private func scan(_ pixels: CVPixelBuffer, at time: Double) {
            scanning = true
            lastScan = time
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            // The buffer is read on the scan queue and only read: the camera
            // hands out a fresh one per frame.
            nonisolated(unsafe) let frame = pixels
            scanQueue.async { [weak self] in
                let handler = VNImageRequestHandler(cvPixelBuffer: frame, options: [:])
                try? handler.perform([request])
                let found = (request.results ?? []).compactMap(\.payloadStringValue).compactMap(SyncCode.init(payload:)).first
                guard let self else { return }
                self.queue.async {
                    self.scanning = false
                    guard let found else { return }
                    if self.tally.saw(found, at: time) {
                        self.flashDetector?.flashDuration = Self.flashDuration(for: found)
                        self.onEvent(.code(found))
                        self.report()
                    } else {
                        self.onEvent(.codeSeen)
                    }
                }
            }
        }

        private func audio(_ sample: CMSampleBuffer) {
            guard detecting,
                  let format = CMSampleBufferGetFormatDescription(sample),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return }
            if beepDetector == nil || beepDetector!.sampleRate != asbd.mSampleRate {
                beepDetector = SyncBeepDetector(sampleRate: asbd.mSampleRate)
            }
            var needed = 0
            CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, bufferListSizeNeededOut: &needed, bufferListOut: nil,
                                                                    bufferListSize: 0, blockBufferAllocator: nil,
                                                                    blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
            guard needed > 0 else { return }
            let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { raw.deallocate() }
            let list = raw.assumingMemoryBound(to: AudioBufferList.self)
            var block: CMBlockBuffer?
            guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, bufferListSizeNeededOut: nil, bufferListOut: list,
                                                                          bufferListSize: needed, blockBufferAllocator: nil,
                                                                          blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block) == noErr else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard let first = buffers.first, let data = first.mData else { return }
            let channels = Int(asbd.mChannelsPerFrame)
            let interleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
            let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
            let bytesPerSample = Int(asbd.mBitsPerChannel) / 8
            guard bytesPerSample > 0 else { return }
            // One channel is enough: the beep is the same in all of them.
            let step = interleaved ? channels : 1
            let frames = Int(first.mDataByteSize) / bytesPerSample / step
            guard frames > 0 else { return }
            if mono.count < frames { mono = [Float](repeating: 0, count: frames) }

            if isFloat, bytesPerSample == 4 {
                let floats = data.assumingMemoryBound(to: Float.self)
                for i in 0..<frames { mono[i] = floats[i * step] }
            } else if !isFloat, bytesPerSample == 2 {
                let ints = data.assumingMemoryBound(to: Int16.self)
                for i in 0..<frames { mono[i] = Float(ints[i * step]) / 32768 }
            } else if !isFloat, bytesPerSample == 4 {
                let ints = data.assumingMemoryBound(to: Int32.self)
                for i in 0..<frames { mono[i] = Float(ints[i * step]) / 2_147_483_648 }
            } else {
                return
            }

            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let found = mono.withUnsafeBufferPointer { all in
                beepDetector!.process(UnsafeBufferPointer(rebasing: all[0..<frames]), time: time)
            }
            for beep in found {
                tally.add(beep)
                onEvent(.beep)
            }
            if !found.isEmpty {
                tally.settle()
                report()
            }
        }
    }
}

#endif
