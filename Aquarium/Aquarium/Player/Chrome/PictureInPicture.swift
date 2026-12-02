//  Picture in Picture over the player layer, through
//  `AVPictureInPictureController`. It starts from the button in the title row
//  and, on an iPhone or iPad with `canStartPictureInPictureAutomaticallyFromInline`,
//  on its own when the app is swiped home while something plays. The chrome
//  reads `isPossible` before it draws the button and `isActive` for which
//  glyph.
//
//  On a Mac the picture floats in its own window and the player window
//  behind it would be a black rectangle, so the window is put away while the
//  picture is out and brought back when it returns — through the floating
//  window's "back to the app" button, its close button, or the stream ending.
//  AppKit has had the controller over an `AVPlayerLayer` since 10.15; this
//  is the behaviour `AVPlayerView`'s delegate used to carry.
//
//  Only an `AVPlayerLayer` or an `AVSampleBufferDisplayLayer` can be put in
//  the window. On an iPhone or iPad mpv draws into the second
//  (`MPVSampleBufferLayer`), so its picture floats as it is, with this
//  object answering the window's own play, pause and skip buttons through
//  `AVPictureInPictureSampleBufferPlaybackDelegate`. Anywhere mpv draws
//  through Metal — the Mac, or an iPhone with a picture adjustment on — the
//  stream is handed to AVPlayer first (`PlayerModel.handOverForPictureInPicture`),
//  with `startWhenPossible` starting the picture as soon as the new layer
//  plays, and goes back to mpv when the picture returns.

#if canImport(UIKit) || canImport(AppKit)

import AVKit
import Observation
import OSLog

@MainActor @Observable
final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    /// Whether the system would start it right now: a video is playing on
    /// the layer and nothing else has the window.
    private(set) var isPossible = false
    private(set) var isActive = false

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    /// Start as soon as the system allows: set while a stream is being
    /// handed from mpv to AVPlayer for the picture, and given up after a
    /// while if the layer never plays.
    @ObservationIgnored private var wantsStart = false
    @ObservationIgnored private var wantsStartExpiry: Task<Void, Never>?

    #if os(macOS)
    /// Whether the player window was put away for the floating picture and
    /// owes a return.
    @ObservationIgnored private var hiddenWindow = false
    #endif

    #if os(iOS)
    /// The window was closed with the app behind another, rather than
    /// brought back: the sound mustn't play on with nothing to show for it.
    /// AVPlayer pauses itself here; mpv is told.
    @ObservationIgnored private var restoring = false
    #endif

    /// Point the controller at the layer the picture is drawn on. Called
    /// once per layer; a new layer replaces the controller.
    func attach(to layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if let controller, controller.playerLayer === layer { return }
        observers.removeAll()
        guard let made = AVPictureInPictureController(playerLayer: layer) else { return }
        install(made)
    }

    #if os(iOS)
    /// The same, for mpv's sample layer: the window's buttons come back
    /// through the playback delegate below, and the state it reads is
    /// invalidated whenever the player's changes.
    func attach(to layer: AVSampleBufferDisplayLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if let controller, controller.contentSource?.sampleBufferDisplayLayer === layer { return }
        observers.removeAll()
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        install(AVPictureInPictureController(contentSource: source))
        watchPlaybackState()
    }

    private func watchPlaybackState() {
        guard let controller, controller.contentSource?.sampleBufferDisplayLayer != nil else { return }
        withObservationTracking {
            let player = PlayerModel.shared
            _ = (player.isPaused, player.duration, player.isLive)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.controller === controller else { return }
                controller.invalidatePlaybackState()
                self.watchPlaybackState()
            }
        }
    }
    #endif

    /// Let go of a controller properly before another takes its place.
    ///
    /// A controller made on mpv's sample layer keeps watching that layer
    /// (AVKit observes it through notifications of its own) after the app
    /// has dropped the controller. Swapping engines quickly — subtitles and
    /// sound tracks changed back to back, each a new stream on mpv or on
    /// AVPlayer — freed the layer's player controller under one of those
    /// notifications, and the app crashed inside AVKit
    /// (`avkit_sampleBufferDisplayLayerPlayerController`, 2026-11-29).
    /// Emptying the content source ends the watching while the layer is
    /// still alive.
    private func retire(_ old: AVPictureInPictureController?) {
        guard let old else { return }
        old.delegate = nil
        #if os(iOS)
        old.canStartPictureInPictureAutomaticallyFromInline = false
        #endif
        if old.contentSource?.sampleBufferDisplayLayer != nil {
            old.contentSource = nil
        }
    }

    private func install(_ made: AVPictureInPictureController) {
        retire(controller)
        made.delegate = self
        #if os(iOS)
        made.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        controller = made
        observers = [
            made.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
                let possible = controller.isPictureInPicturePossible
                // Re-captured here: the outer `weak self` is a variable, and
                // a Task may not read a captured variable from another thread.
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isPossible = possible
                    if possible, self.wantsStart {
                        self.wantsStart = false
                        self.wantsStartExpiry?.cancel()
                        controller.startPictureInPicture()
                    }
                }
            },
            made.observe(\.isPictureInPictureActive, options: [.initial, .new]) { [weak self] controller, _ in
                let active = controller.isPictureInPictureActive
                Task { @MainActor [weak self] in self?.isActive = active }
            },
        ]
    }

    func detach() {
        observers.removeAll()
        retire(controller)
        controller = nil
        isPossible = false
        isActive = false
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
        }
    }

    /// Start the moment the system would allow it — once the AVPlayer layer
    /// a hand-over is building has a picture — or give up after a while.
    func startWhenPossible() {
        if let controller, controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
            return
        }
        wantsStart = true
        wantsStartExpiry?.cancel()
        wantsStartExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.wantsStart = false
        }
    }

    // MARK: Delegate

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        #if os(iOS)
        // Before the app goes to the background, when PiP starts on its own
        // from a swipe home: mpv keeps the video track for the window.
        Task { @MainActor in PlayerModel.shared.pictureInPictureHoldsPicture = true }
        #endif
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            self.isActive = true
            #if os(macOS)
            self.putWindowAway()
            #endif
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        let sampleBuffer = controller.contentSource?.sampleBufferDisplayLayer != nil
        Task { @MainActor in
            self.isActive = false
            #if os(iOS)
            if sampleBuffer, !self.restoring, UIApplication.shared.applicationState != .active {
                PlayerModel.shared.pause()
            }
            self.restoring = false
            #endif
            #if os(macOS)
            self.restoreWindow()
            #endif
            // A stream handed over for the picture goes back to mpv.
            PlayerModel.shared.pictureInPictureEnded()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        PlayerModel.log.error("Picture in Picture failed to start: \(error.localizedDescription, privacy: .public)")
        #if os(iOS)
        Task { @MainActor in PlayerModel.shared.pictureInPictureHoldsPicture = false }
        #endif
    }

    /// The button in the floating window that means "back to the app". On an
    /// iPhone the player screen is still up underneath — the app never tears
    /// it down behind the window — so there is nothing to restore; on a Mac
    /// the window comes back.
    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        #if os(macOS)
        Task { @MainActor in
            self.restoreWindow()
            completionHandler(true)
        }
        #elseif os(iOS)
        Task { @MainActor in self.restoring = true }
        completionHandler(true)
        #else
        completionHandler(true)
        #endif
    }

    // MARK: The mpv picture's buttons

    #if os(iOS)
    /// AVKit asks these on the main thread; read through `onMain` in case
    /// it ever doesn't, since the answers are the main actor's.
    private nonisolated func onMain<T: Sendable>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }
    #endif

    // MARK: The Mac window

    #if os(macOS)
    /// The picture is in its own floating window now. A full-screen window is
    /// left where it is — there is no hiding one gracefully.
    private func putWindowAway() {
        guard let window = PlayerMacState.shared.window, !window.styleMask.contains(.fullScreen) else { return }
        hiddenWindow = true
        window.orderOut(nil)
    }

    /// A window still hidden with a stream still playing is a player nobody
    /// can reach, so it comes back however the floating picture ended.
    private func restoreWindow() {
        guard hiddenWindow else { return }
        hiddenWindow = false
        guard let window = PlayerMacState.shared.window, PlayerModel.shared.isActive else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    #endif
}

#if os(iOS)
extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        onMain { playing ? PlayerModel.shared.resume() : PlayerModel.shared.pause() }
    }

    /// In the sample layer's clock, which runs at the playhead: the whole
    /// title, or no end for a channel.
    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        onMain {
            let player = PlayerModel.shared
            if player.isLive || player.duration <= 0 {
                return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
            }
            return CMTimeRange(start: .zero, duration: CMTime(seconds: player.duration, preferredTimescale: 90_000))
        }
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        onMain { PlayerModel.shared.isPaused }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        onMain { PlayerModel.shared.seek(by: skipInterval.seconds) }
        completionHandler()
    }
}
#endif

#endif
