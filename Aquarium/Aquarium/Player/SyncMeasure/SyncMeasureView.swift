//  Settings → Audio → Measure Apple TV sync.
//
//  Point the phone at a television playing one of the Apple TV's sync clips
//  and it says what to set the Sync tab to — or, for the Apple TV's Measure
//  every rate, what to set each rate's to. The camera and microphone are
//  `SyncCapture`'s; the timing is `SyncDetector.swift`'s; this is the page:
//  a live picture with what is happening written over it, the one number
//  that matters when it is done, and the readings behind it for anyone
//  wondering whether to believe it.

#if os(iOS)

import AVFoundation
import SwiftUI

struct SyncMeasureView: View {
    @State private var capture = SyncCapture()
    @State private var manualFps = 24
    @State private var manualTab = 0
    @State private var showsManual = false

    var body: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets())
            }
            if capture.rates.count > 1 || capture.rates.first?.code.isRun == true {
                runSection(capture.rates)
            } else if let rate = capture.rates.first {
                resultSection(rate.result, code: rate.code)
            } else if capture.unlabelled != nil {
                Section {
                    Text("The beats were timed, but the phone never read the code on the screen, so it doesn't know which rate this is or what the Apple TV has set. Fill those in below and the answer appears.")
                        .font(.callout)
                        .accessibilityIdentifier(TestID.Player.syncMeasureNoCode)
                    manualFields
                }
            }
            if case .failed(let message) = capture.phase {
                Section { Text(message).font(.callout).accessibilityIdentifier(TestID.Player.syncMeasureMessage) }
            }
            if case .unavailable(let message) = capture.phase {
                Section { Text(message).font(.callout).accessibilityIdentifier(TestID.Player.syncMeasureMessage) }
            }
            Section {
                Button(capture.isRunning ? "Stop" : "Measure") {
                    if capture.isRunning { capture.stop() } else { capture.start() }
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(TestID.Player.syncMeasureStart)
            } footer: {
                Text("On the Apple TV, open Settings → Audio and press Measure every rate, or one rate. Hold your iPhone where you sit, with the whole television in the picture, and keep it still: about eight seconds for one rate, a minute or so for every rate.")
            }
            if showsManual || (capture.phase == .measuring && lookingTooLong && capture.code == nil) {
                Section {
                    manualFields
                } header: {
                    Text("Can't read the code?")
                } footer: {
                    Text("The Apple TV draws a square code in the corner of the clip. If the phone can't make it out, say which rate is playing and what the Sync tab reads on the television now, and the measurement carries on.")
                }
            }
            if !capture.rates.isEmpty || capture.unlabelled != nil || capture.isRunning {
                detailsSection
            }
        }
        .navigationTitle("Measure Apple TV sync")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { capture.stop() }
        .onChange(of: capture.isRunning) { _, running in
            UIApplication.shared.isIdleTimerDisabled = running
        }
        .testAnchor(TestID.Player.syncMeasure)
    }

    private var lookingTooLong: Bool {
        guard let since = capture.measuringSince else { return false }
        return Date.now.timeIntervalSince(since) > 8
    }

    // MARK: - The picture

    private var preview: some View {
        ZStack(alignment: .bottomLeading) {
            SyncPreview(session: capture.session)
                .aspectRatio(4 / 3, contentMode: .fit)
                .background(Color.black)
            if !status.isEmpty {
                Text(status)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier(TestID.Player.syncMeasureStatus)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(10)
            }
        }
        .frame(maxWidth: .infinity)
        .testAnchor(TestID.Player.syncMeasurePreview)
    }

    private var status: String {
        switch capture.phase {
        case .idle: ""
        case .unavailable: "Camera unavailable"
        case .starting: "Starting the camera…"
        case .settling: "Setting the exposure…"
        case .measuring:
            if let code = capture.code, code.isRun {
                "Rate \(code.step) of \(code.steps) · \(code.fps) fps · \(min(capture.pairs, capture.targetPairs)) of \(capture.targetPairs) beats"
            } else if let code = capture.code {
                "\(code.fps) fps · \(min(capture.pairs, capture.targetPairs)) of \(capture.targetPairs) beats"
            } else {
                "Looking for the code on screen… \(capture.pairs) beat\(capture.pairs == 1 ? "" : "s")"
            }
        case .done: "Done"
        case .failed: "Stopped"
        }
    }

    // MARK: - The answer

    private func resultSection(_ result: SyncResult, code: SyncCode) -> some View {
        let advice = SyncAdvice(code: code, late: late(result))
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Set \(code.fps) fps to")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(TestID.Player.syncMeasureResultRate)
                Text(SyncAdvice.tabText(advice.tabMilliseconds))
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .accessibilityIdentifier(TestID.Player.syncMeasureResultValue)
                Text(advice.tabMilliseconds == advice.tabNowMilliseconds
                     ? "That is what the Sync tab reads now: the room is in step."
                     : "The Sync tab reads \(SyncAdvice.tabText(advice.tabNowMilliseconds)) now. Swipe down on the clip and press \(advice.tabMilliseconds > advice.tabNowMilliseconds ? "+" : "−") until it reads this.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(TestID.Player.syncMeasureResultAdvice)
            }
            .padding(.vertical, 6)
            if result.spread > 0.005 {
                Label("The beats disagreed by ±\(Self.ms(result.spread)). Hold the phone still, keep the television filling the picture, and measure again.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .accessibilityIdentifier(TestID.Player.syncMeasureResultWarning)
            }
        } header: {
            Text("Result")
        } footer: {
            Text("The sound reached the phone \(Self.signedMs(late(result))) \(late(result) >= 0 ? "after" : "before") the flash, over \(result.count) beats. Plus brings the sound forward, as on the Sync tab.")
        }
    }

    /// How late the sound really was where the phone was held: what it
    /// heard, less the microphone's own lag. The sound's trip across the
    /// room is left in on purpose: the phone is held where the viewer sits,
    /// so the answer is in step at their ears (3–13 ms for 3–15 ft, under
    /// one or two of the tab's steps, and what a viewer's ear expects).
    private func late(_ result: SyncResult) -> Double {
        result.residual - capture.microphoneLatency
    }

    // MARK: - Every rate

    /// Measure every rate's answer: a row a rate, in the run's order, with
    /// the number to set its Sync tab to.
    private func runSection(_ rates: [SyncTally.Rate]) -> some View {
        Section {
            ForEach(rates, id: \.code.step) { rate in
                let advice = SyncAdvice(code: rate.code, late: late(rate.result))
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.rateName(rate.code.fps))
                            .accessibilityIdentifier(TestID.Player.syncMeasureRunRow(rate.code.fps))
                        Text("\(rate.code.fps) fps · now \(SyncAdvice.tabText(advice.tabNowMilliseconds))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(SyncAdvice.tabText(advice.tabMilliseconds))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(advice.tabMilliseconds == advice.tabNowMilliseconds ? .secondary : .primary)
                        .accessibilityIdentifier(TestID.Player.syncMeasureRunValue(rate.code.fps))
                }
            }
            if let steps = rates.first?.code.steps, rates.count < steps, !capture.isRunning {
                Label("\(steps - rates.count) of \(steps) rates weren't timed. Measure again, or measure those rates one at a time.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .accessibilityIdentifier(TestID.Player.syncMeasureResultWarning)
            }
        } header: {
            Text("Set each rate's Sync tab to")
        } footer: {
            Text("On the Apple TV, open Settings → Audio, press each rate, swipe down on its clip, and press + or − until the Sync tab reads its number here. Plus brings the sound forward.")
        }
    }

    private static func rateName(_ fps: Int) -> String {
        switch fps {
        case 24: "Films"
        case 25: "European TV"
        case 30: "American TV"
        case 50: "European sport and Live TV"
        case 60: "Sport, Live TV and the rest"
        default: "\(fps) fps"
        }
    }

    private var manualFields: some View {
        Group {
            Picker("Rate playing", selection: $manualFps) {
                ForEach([24, 25, 30, 50, 60], id: \.self) { Text("\($0) fps").tag($0) }
            }
            .accessibilityIdentifier(TestID.Player.syncMeasureManualRate)
            Stepper(value: $manualTab, in: -1000...1000, step: 5) {
                LabeledContent("Sync tab reads", value: SyncAdvice.tabText(manualTab))
            }
            .accessibilityIdentifier(TestID.Player.syncMeasureManualOffset)
            Button("Use these") {
                capture.useManualCode(SyncCode(fps: manualFps, delayMilliseconds: -manualTab))
                showsManual = false
            }
            .accessibilityIdentifier(TestID.Player.syncMeasureManualUse)
        }
    }

    // MARK: - Behind the number

    private var detailsSection: some View {
        Section("Readings") {
            if let code = capture.code {
                LabeledContent("Code on screen", value: "\(code.fps) fps, Sync tab \(SyncAdvice.tabText(-code.delayMilliseconds))")
                    .accessibilityIdentifier(TestID.Player.syncMeasureReading("code"))
            }
            LabeledContent("Flashes seen", value: "\(capture.flashes)")
                .accessibilityIdentifier(TestID.Player.syncMeasureReading("flashes"))
            LabeledContent("Beeps heard", value: "\(capture.beeps)")
                .accessibilityIdentifier(TestID.Player.syncMeasureReading("beeps"))
            if !capture.camera.isEmpty {
                LabeledContent("Camera", value: capture.camera)
                    .accessibilityIdentifier(TestID.Player.syncMeasureReading("camera"))
            }
            LabeledContent("Microphone lag", value: Self.ms(capture.microphoneLatency))
                .accessibilityIdentifier(TestID.Player.syncMeasureReading("microphoneLag"))
            if capture.droppedFrames > 0 {
                LabeledContent("Frames dropped", value: "\(capture.droppedFrames)")
                    .accessibilityIdentifier(TestID.Player.syncMeasureReading("framesDropped"))
            }
            if let result = capture.rates.last?.result ?? capture.unlabelled {
                LabeledContent("Median", value: Self.signedMs(result.residual))
                    .accessibilityIdentifier(TestID.Player.syncMeasureReading("median"))
                LabeledContent("Spread", value: "±\(Self.ms(result.spread))")
                    .accessibilityIdentifier(TestID.Player.syncMeasureReading("spread"))
                if let readout = result.readoutPerBand {
                    LabeledContent("Sensor readout", value: "\(Self.ms(abs(readout) * 8)) a frame")
                        .accessibilityIdentifier(TestID.Player.syncMeasureReading("sensorReadout"))
                }
                ForEach(Array(result.pairs.enumerated()), id: \.offset) { index, pair in
                    LabeledContent("Beat \(index + 1)", value: Self.signedMs(pair.residual))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(TestID.Player.syncMeasureReading("beat\(index + 1)"))
                }
            }
        }
    }

    private static func ms(_ seconds: Double) -> String {
        String(format: "%.1f ms", seconds * 1000)
    }

    private static func signedMs(_ seconds: Double) -> String {
        String(format: "%@%.1f ms", seconds < 0 ? "−" : "+", abs(seconds) * 1000)
    }
}

/// The camera's picture, turned the way the phone is held.
private struct SyncPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let connection = previewLayer.connection,
                  let orientation = window?.windowScene?.interfaceOrientation else { return }
            let angle: CGFloat = switch orientation {
            case .landscapeLeft: 180
            case .landscapeRight: 0
            case .portraitUpsideDown: 270
            default: 90
            }
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }
}

#endif
