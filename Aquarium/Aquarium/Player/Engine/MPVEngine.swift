//  libmpv, behind `PlaybackEngine`.
//
//  The Apple TV plays video through mpv rather than AVPlayer. AVPlayer could
//  not open Matroska, DTS or TrueHD, so most of a library reached it as a
//  server transcode — and a transcode is where the sound drifted from the
//  picture. It could only move the sound against the picture on a file it had
//  been handed whole, which every stream the server built was not. mpv reads
//  the original file, whatever it is, and `audio-delay` moves the sound either
//  way to the millisecond on everything.
//
//  This file is only the engine: a handle, the options it is created with,
//  the properties it reports and the commands it takes. What any of it means
//  for Jellyfin — which stream to ask for, what to report, what comes next —
//  is `PlayerModel`'s business.
//
//  mpv's API is thread-safe. Its events are drained on a private serial queue,
//  turned into `EngineEvent` values there, and handed to the model through
//  `events`; commands and property writes are made from the main thread
//  directly. The handle is only destroyed once the queue has been told to stop
//  reading it — see `shutdown`.
//
//  The picture is drawn by mpv itself (`vo=gpu-next`, Vulkan through MoltenVK)
//  into `layer`, a CAMetalLayer, the way MPVKit's own tvOS demo does it.
//  Decoding is VideoToolbox where the hardware takes the codec and software
//  where it doesn't.
//
//  On an iPhone or iPad mpv draws instead, by default, into an
//  `AVSampleBufferDisplayLayer` (`vo=avfoundation`, a patch of our own in
//  `Vendor/MPVKit`). Picture in Picture takes only that layer or an
//  `AVPlayerLayer`, never a Metal one, so this is what lets mpv's picture
//  float without the stream being reopened on AVPlayer. The frames go
//  straight from VideoToolbox to the layer, so gpu-next's shaders don't run:
//  a picture adjustment, a zoom or an aspect override, and Dolby Vision
//  profile 5 — whose colours only libplacebo puts right — draw through
//  gpu-next instead. The two are swapped on the running stream (`setOutput`).
//
//  Compiled wherever MPVKit is linked: iPhone, iPad, Mac and Apple TV since
//  phase 4 of the overhaul opened the package's platform filter. The two view
//  classes at the top are the only parts tied to a platform rather than to the
//  library; the engine itself only ever sees a `CAMetalLayer`.
//
//  On a battery the engine is told to draw cheaply (`powerProfile`): the
//  `[aquarium-battery]` profile below is the Linux app's, applied with
//  `apply-profile` and taken off again with `profile-restore=copy`, so mpv
//  itself puts every option back as it was. The handle is made for a stream
//  and destroyed when the player comes down, so nothing of mpv runs while
//  the app browses.

#if canImport(Libmpv)

import Foundation
import Libmpv
import OSLog
import QuartzCore
#if os(iOS)
import AVFoundation
import CoreMedia
#endif

#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// The surface mpv draws into.
///
/// MoltenVK forces a presentation to finish by setting the drawable to 1×1,
/// which flickers and can leave the drawable stuck at that size; refusing any
/// drawable that small is the workaround mpv itself uses.
/// https://github.com/mpv-player/mpv/pull/13651
///
/// Two drawables rather than the default three: mpv presents one frame at a
/// time and a third buffer is memory held for nothing. Presentation is not
/// tied to a Core Animation transaction, which would make every frame wait
/// on the main thread's layout.
final class MPVMetalLayer: CAMetalLayer {
    override init() {
        super.init()
        configure()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        framebufferOnly = true
        maximumDrawableCount = 2
        presentsWithTransaction = false
        backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    /// Called by the view hosting the layer when the drawable has been
    /// given a new size — a rotation, a window resize, the first layout —
    /// so the engine can have mpv's output configured for it; see
    /// `MPVEngine.surfaceResized`.
    var onResize: (() -> Void)?

    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1, Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }
}

#if canImport(UIKit)
/// A view whose layer is the one mpv draws into, so it is sized by the view
/// hierarchy like anything else. The Apple TV's player holds one for the life
/// of the app; on an iPhone or iPad the layer is hosted by `VideoSurface`
/// instead, and this view goes unused.
final class MPVVideoView: UIView {
    override class var layerClass: AnyClass { MPVMetalLayer.self }

    var metalLayer: MPVMetalLayer {
        // Cannot fail: `layerClass` above is what made the layer.
        layer as! MPVMetalLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.windowScene?.screen {
            metalLayer.contentsScale = screen.nativeScale
        }
    }
}
#endif

#if os(iOS)
/// Which layer mpv draws into on an iPhone or iPad.
enum MPVOutput: Sendable {
    /// gpu-next into `MPVMetalLayer`: every shader, no Picture in Picture.
    case metal
    /// `vo=avfoundation` into `MPVSampleBufferLayer`: what Picture in
    /// Picture can lift out.
    case sampleBuffer
}

/// The layer mpv's `avfoundation` output enqueues frames on. Each frame is
/// stamped with the layer's clock as it is drawn, so it shows at once; the
/// clock is kept at the playhead and stopped while paused only so that
/// Picture in Picture has a time to show and a rate to read.
final class MPVSampleBufferLayer: AVSampleBufferDisplayLayer, @unchecked Sendable {
    let clock: CMTimebase

    override init() {
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        // Cannot fail with the host clock.
        clock = timebase!
        super.init()
        CMTimebaseSetTime(clock, time: .zero)
        CMTimebaseSetRate(clock, rate: 0)
        controlTimebase = clock
        videoGravity = .resizeAspect
        backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    /// Core Animation's copies for presentation share the original's clock.
    override init(layer: Any) {
        // Cannot fail: Core Animation copies a layer as its own class.
        clock = (layer as! MPVSampleBufferLayer).clock
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    /// Keep the clock at the playhead. Moved only when it has drifted, since
    /// setting it back would hold the frame just enqueued until the clock
    /// caught up with its stamp. Any thread: a timebase is thread-safe.
    func follow(position: Double, running: Bool) {
        let rate = running ? 1.0 : 0.0
        if CMTimebaseGetRate(clock) != rate { CMTimebaseSetRate(clock, rate: rate) }
        let now = CMTimebaseGetTime(clock).seconds
        if !now.isFinite || abs(now - position) > 0.5 {
            CMTimebaseSetTime(clock, time: CMTime(seconds: position, preferredTimescale: 90_000))
        }
    }

    /// Back to nought and stopped, as it was made: one file has given way to
    /// another. Left running while the next one opens, the clock gets ahead
    /// of where that one starts by as long as the opening takes; its first
    /// frames would be stamped with that, and held once the first playhead
    /// set the clock back. Found by reading, not seen happen.
    func rewind() {
        CMTimebaseSetRate(clock, rate: 0)
        CMTimebaseSetTime(clock, time: .zero)
    }

    /// Take the last frame off the screen: the player has closed.
    func forgetPicture() {
        sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }
}
#endif

#if canImport(AppKit) && !canImport(UIKit)
/// The AppKit twin: a layer-backed view whose backing layer is the Metal
/// layer mpv draws into, given the window's backing scale so it draws at
/// Retina size. Takes no clicks of its own; the chrome above it does.
final class MPVVideoView: NSView {
    let metalLayer = MPVMetalLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = metalLayer
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
    }
}
#endif

final class MPVEngine: @unchecked Sendable {
    nonisolated static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "mpv")

    let kind: PlaybackEngineKind = .mpv

    let capabilities: EngineCapabilities = [
        .audioDelayOnAnyStream, .externalSubtitles,
        .playsOnWhileReloading, .restartsAudioOutput, .displaySync,
    ]

    let directContainers: Set<String> = [
        "mkv", "matroska", "webm", "mp4", "m4v", "mov", "avi", "ts", "mpegts", "m2ts", "flv",
        "ogm", "ogv", "wmv", "asf", "3gp",
    ]

    let events: AsyncStream<EngineEvent>
    private let continuation: AsyncStream<EngineEvent>.Continuation

    private var handle: OpaquePointer?
    /// `Tuning.readaheadSeconds`, kept for `takeLinkReading`.
    private let readaheadSeconds: Int
    private let tuning: Tuning
    private let queue = DispatchQueue(label: "aquarium.mpv.events", qos: .userInitiated)
    /// Read and written only on `queue`. Set before the handle is destroyed so
    /// a wakeup already in flight doesn't read a dead handle.
    private var closed = false
    /// The last position delivered, and when — see `deliverPosition`.
    private var lastPosition: (value: Double, at: CFTimeInterval) = (-1, 0)
    /// The last track list read, for `tracks`.
    private var lastTracks: [EngineTrack] = []
    /// Whether the file now loaded is open, and whether it is a live stream
    /// — read on `queue` when a file ends, written from the main thread.
    private var fileIsOpen = false
    private var sawFirstFrame = false
    private var loadedLive = false
    private var loadedFromNetwork = false
    /// A file read as it is, rather than a playlist the server is encoding.
    /// Main thread.
    private var loadedIsFile = false
    /// The stream last asked for, so a seek back past the start of a cut
    /// playlist can open it again there. Main thread.
    private var lastRequest: EngineLoadRequest?
    /// How far into the film the playlist given to mpv begins: more than 0
    /// for one cut to its place (`PlaylistFromPlace`). mpv's times are still
    /// times in the film; only its length is short by this. Main thread,
    /// with `placeBeginsOnQueue` the copy read where events are.
    private var placeBegins: Double = 0
    private var placeBeginsOnQueue: Double = 0
    private var placeFile: URL?
    /// A cut stream's first position has yet to be seen to be a time in the
    /// film. On `queue`.
    private var placeUnchecked = false
    /// mpv's own name to servers, kept to go back to after a cut stream.
    private var usualUserAgent: String?
    /// A cut stream came up with times of its own rather than the film's, so
    /// this engine opens streams whole from here on. Main thread.
    private var placeDistrusted = false
    /// Counts loads and stops, so a playlist that arrives after the stream
    /// it was for has been replaced is dropped. Main thread.
    private var loadTicket = 0
    /// The last load's wait for its cut playlist, while the stream before it
    /// is still being read: see `outgoingLetGo`.
    private var fetchingCut: Task<Void, Never>?
    /// A playlist is being fetched and the stream before is playing on: what
    /// that one says is not the new stream's news. On `queue`.
    private var betweenStreams = false
    /// Play or pause pressed while the playlist was being fetched. Main thread.
    private var pauseWhileFetching: Bool?
    /// The stream's length as mpv last gave it, to tell an end from a drop.
    private var lastDuration: Double = 0
    /// The layer mpv draws into, kept so a load can wait for it to have a
    /// size — see `load`.
    private let layer: MPVMetalLayer
    #if os(iOS)
    /// The other surface, and which of the two mpv is drawing into.
    private let sampleLayer: MPVSampleBufferLayer?
    private(set) var output: MPVOutput = .metal
    /// Something about the stream itself needs gpu-next — Dolby Vision
    /// profile 5 — whatever the viewer has set. `onRequirementsChanged`
    /// is called on the main thread when it changes.
    private(set) var requiresMetal = false
    var onRequirementsChanged: (() -> Void)?
    /// Whether mpv is paused or waiting on the cache, on `queue`: the
    /// sample layer's clock runs only while neither.
    private var clockHeld = (paused: false, buffering: false)
    #endif
    /// A `loadfile` held back until the layer has a size, and the resize
    /// nudge waiting to run; both on the main thread.
    private var pendingLoad: [String]?
    private var resizeNudge: DispatchWorkItem?
    /// The profile applied last, so the next can restore it first.
    private var appliedProfile: PowerProfile?
    /// The layer the handle draws into once a hand-over has been made: the
    /// standby's, laid over `layer` — see `handOver`. Nil until then.
    private var overlay: MPVMetalLayer?
    /// The stream playing ran dry while its replacement was being lined up
    /// and has been paused where it stands (`handOver`). That pause is the
    /// engine's own: neither it nor the wait ending is reported. On `queue`.
    private var heldDry = false
    /// The viewer's own pause, which mpv's flag doesn't tell from that one.
    /// Main thread.
    private var viewerPaused = false
    /// Counts every stream asked for, stopped, sought in or taken over, so a hand-over
    /// still lining its stream up knows it has been overtaken. Main thread.
    private var streamCount = 0

    /// What differs between a phone and a box on mains: how much of a stream
    /// is read ahead. Bigger, less frequent reads let a phone's radio sleep
    /// between bursts; the ceiling is the phone's memory.
    struct Tuning: Sendable, Hashable {
        var demuxerMaxBytes: String
        var readaheadSeconds: Int

        /// `demuxerMaxBytes` as a number.
        var demuxerMaxByteCount: Int64 {
            let digits = demuxerMaxBytes.prefix { $0.isNumber }
            let unit: Int64 = demuxerMaxBytes.hasSuffix("GiB") ? 1 << 30 : demuxerMaxBytes.hasSuffix("KiB") ? 1 << 10 : 1 << 20
            return (Int64(digits) ?? 0) * unit
        }

        /// Seconds of the stream the cache is to hold ahead whatever the
        /// stream weighs, and the most it may grow to for that; nought
        /// leaves it at `demuxerMaxBytes`. The size in bytes is the limit
        /// that counts (mpv reads ahead until it is full), and 150 MiB of
        /// an 87 Mbps film is fourteen seconds: under the ten the Auto
        /// rules call low whenever the picture gets busy, on a stream with
        /// nothing wrong with it (2026-12-31).
        var holdSeconds: Double = 0
        var mostBytes: Int64 = 0

        /// iPhone and iPad.
        static let handheld = Tuning(demuxerMaxBytes: "64MiB", readaheadSeconds: 60)
        /// Mac and Apple TV.
        static let plugged = Tuning(demuxerMaxBytes: "150MiB", readaheadSeconds: 20,
                                    holdSeconds: 30, mostBytes: 400 << 20)

        /// A bigger size for a cache of `current` bytes that `heldBytes`
        /// ahead of the picture nearly fill and that come to only
        /// `heldSeconds` of it; nil to leave it. Whole mebibytes, a tenth
        /// over for a busier stretch, and never a small step.
        func grown(from current: Int64, heldBytes: Int64, heldSeconds: Double) -> Int64? {
            guard holdSeconds > 0, current < mostBytes, heldSeconds >= Self.measuredOver,
                  heldSeconds < holdSeconds, Double(heldBytes) >= Double(current) * Self.nearlyFull else { return nil }
            let aSecond = Double(heldBytes) / heldSeconds
            let wanted = Int64((aSecond * holdSeconds * 1.1 / Double(1 << 20)).rounded(.up)) << 20
            let size = min(mostBytes, wanted)
            return size >= current + (16 << 20) ? size : nil
        }

        /// How many seconds a cache of `bytes` holds of a stream that
        /// `heldBytes` are `heldSeconds` of; nil for too little to say.
        static func holds(_ bytes: Int64, heldBytes: Int64, heldSeconds: Double) -> Double? {
            guard heldSeconds >= measuredOver, heldBytes > 0, bytes > 0 else { return nil }
            return Double(bytes) * heldSeconds / Double(heldBytes)
        }

        /// The least read-ahead a stream's weight is told from.
        static let measuredOver: Double = 3
        /// The share of the cache that is the cache stopping the reading,
        /// not the line: see `takeLinkReading`.
        static let nearlyFull = 0.75
    }

    /// The cache's size where it has been grown for the stream playing
    /// (`Tuning.grown`); nought is the tuning's own. Back to that with every
    /// stream opened.
    private var cacheBytes: Int64 = 0
    /// The old stream of a hand-over has been told to stop reading ahead.
    private var cacheHeldBack = false
    private var cacheSize: Int64 { cacheBytes > 0 ? cacheBytes : tuning.demuxerMaxByteCount }
    /// How many seconds of the stream playing the cache can hold, once
    /// enough of it is in hand to tell; nil until then.
    private(set) var runwayCap: Double?

    /// The cache sized to the stream: once a second, from `takeLinkReading`.
    private func tendCache(held: Int64?, ahead: Double) {
        guard let held, !cacheHeldBack else { return }
        if let size = tuning.grown(from: cacheSize, heldBytes: held, heldSeconds: ahead) {
            Self.log.notice("cache: \(held >> 20) MiB is \(ahead, format: .fixed(precision: 1)) s of this stream; \(self.cacheSize >> 20) MiB grown to \(size >> 20)")
            cacheBytes = size
            setString("demuxer-max-bytes", "\(size >> 20)MiB")
        }
        if let holds = Tuning.holds(cacheSize, heldBytes: held, heldSeconds: ahead) { runwayCap = holds }
    }

    /// A new stream on this handle: the cache is the tuning's again.
    private func resetCache() {
        if cacheBytes > 0 { setString("demuxer-max-bytes", tuning.demuxerMaxBytes) }
        cacheBytes = 0
        cacheHeldBack = false
        runwayCap = nil
    }

    /// Create the handle and point it at `layer`. Returns nil if libmpv
    /// couldn't be started at all. `sampleLayer`, an `MPVSampleBufferLayer`
    /// on an iPhone or iPad (typed loosely so the signature is the same on
    /// every platform), is the layer `setOutput` can move the picture to.
    init?(layer: MPVMetalLayer, sampleLayer: Any? = nil, tuning: Tuning = .plugged) {
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
        #if os(iOS)
        let composites = sampleLayer is MPVSampleBufferLayer
        #else
        let composites = false
        #endif
        guard let h = Self.makeHandle(drawingInto: layer, tuning: tuning, compositesSubtitles: composites) else { return nil }
        handle = h
        self.tuning = tuning
        readaheadSeconds = tuning.readaheadSeconds
        self.layer = layer
        #if os(iOS)
        self.sampleLayer = sampleLayer as? MPVSampleBufferLayer
        #endif
        layer.onResize = { [weak self] in self?.surfaceResized() }

        listen()
    }

    /// A handle with every option the app plays with, drawing into `layer`
    /// and started. `extra` goes on after the rest. Nil if libmpv couldn't
    /// be started at all.
    static func makeHandle(
        drawingInto layer: MPVMetalLayer, tuning: Tuning, compositesSubtitles: Bool = false,
        extra: [(String, String)] = []
    ) -> OpaquePointer? {
        guard let h = mpv_create() else { return nil }
        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(h, "wid", MPV_FORMAT_INT64, &wid)

        // The two profiles, from a file of this app's own, so they can be put
        // on and taken off with `apply-profile` exactly as the Linux app does.
        if let profiles = Self.profilesFile() {
            let status = mpv_set_option_string(h, "include", profiles.path)
            if status < 0 {
                Self.log.error("mpv profiles could not be read: \(String(cString: mpv_error_string(status)), privacy: .public)")
            }
        }

        let options: [(String, String)] = [
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            ("hwdec", "videotoolbox"),
            ("video-rotate", "no"),
            // Nothing of mpv's own on screen: the player draws its own
            // controls and mpv's would sit on top of them.
            ("osc", "no"),
            ("osd-level", "0"),
            ("osd-bar", "no"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("terminal", "no"),
            ("config", "no"),
            ("ytdl", "no"),
            ("load-scripts", "no"),
            // The player decides what happens at the end — up next, back to
            // the library — so mpv just says the file ended.
            ("keep-open", "no"),
            ("idle", "yes"),
            // Every seek lands where it was asked to, not on the keyframe
            // before: a ten-second skip that goes back four is not a skip.
            ("hr-seek", "yes"),
            ("cache", "yes"),
            ("demuxer-max-bytes", tuning.demuxerMaxBytes),
            ("demuxer-max-back-bytes", "50MiB"),
            ("demuxer-readahead-secs", String(tuning.readaheadSeconds)),
            // As many channels as the route takes. mpv decodes Dolby and DTS
            // itself and sends PCM, so a soundbar gets 5.1 or 7.1 PCM rather
            // than a bitstream to decode on its own time.
            ("audio-channels", "auto"),
            // A new audio output for every file. mpv's default keeps the one
            // it has when the next file's format matches — which, for a
            // library of 5.1 at 48 kHz, is every file for the life of the
            // app — and that output has lived through the television
            // switching 24 Hz → 60 → 24 around each title. It came out of
            // each switch a little later than it thought it was, so the
            // offset a film needed grew with every film opened. One opened
            // after the switch knows where it is.
            ("gapless-audio", "no"),
            // Subtitles in the file are chosen by the player from the
            // viewer's preferences, not by mpv from the file's flags.
            ("sid", "no"),
            ("sub-auto", "no"),
            ("audio-file-auto", "no"),
            ("network-timeout", "30"),
            // Left to itself this mpv accepts any certificate and sends the
            // Authorization header to whatever answered. GnuTLS has no system
            // store to read on iOS or tvOS, so it gets a root list of its own.
            ("tls-verify", "yes"),
        ]
        if let roots = Bundle.main.path(forResource: "tls-roots", ofType: "pem") {
            mpv_set_option_string(h, "tls-ca-file", roots)
        } else {
            Self.log.error("tls-roots.pem is missing from the app, so HTTPS streams may not open")
        }
        #if os(iOS) || os(tvOS)
        // mpv's AudioUnit output sets the audio session's category itself,
        // every time it opens — which, with `gapless-audio=no`, is every
        // file — and without this it asks for `mixWithOthers`. A session that
        // mixes is not the device's media player: other apps' sound plays on
        // under the film, nothing is ducked, and the lock screen and Control
        // Centre show no card. Exclusive here means only "don't mix"; on a
        // Mac the same option would hog the output device, so it stays off
        // there.
        mpv_set_option_string(h, "audio-exclusive", "yes")
        #endif
        #if os(iOS)
        // Subtitles drawn into each frame rather than on a layer of their
        // own above it: Picture in Picture shows the frames and nothing else.
        if compositesSubtitles {
            mpv_set_option_string(h, "avfoundation-composite-osd", "yes")
        }
        #endif
        for (name, value) in options + extra {
            let status = mpv_set_option_string(h, name, value)
            if status < 0 {
                Self.log.error("mpv option \(name, privacy: .public)=\(value, privacy: .public): \(String(cString: mpv_error_string(status)), privacy: .public)")
            }
        }
        #if DEBUG
        // `-AquariumMPVLog v` (or `debug`, `trace`) for mpv's own account of a
        // stream, in the app's log under the mpv category.
        mpv_request_log_messages(h, UserDefaults.standard.string(forKey: "AquariumMPVLog") ?? "warn")
        #else
        mpv_request_log_messages(h, "error")
        #endif

        guard mpv_initialize(h) >= 0 else {
            mpv_terminate_destroy(h)
            return nil
        }
        return h
    }

    /// Ask for the properties the model is told of, and have events drained
    /// as they come. On a handle just made, and again on one taken over.
    private func listen() {
        guard let h = handle else { return }
        observe("time-pos", MPV_FORMAT_DOUBLE)
        observe("duration", MPV_FORMAT_DOUBLE)
        observe("pause", MPV_FORMAT_FLAG)
        observe("paused-for-cache", MPV_FORMAT_FLAG)
        observe("seeking", MPV_FORMAT_FLAG)
        observe("demuxer-cache-time", MPV_FORMAT_DOUBLE)
        observe("track-list", MPV_FORMAT_NONE)
        observe("dwidth", MPV_FORMAT_INT64)
        observe("dheight", MPV_FORMAT_INT64)
        observe("container-fps", MPV_FORMAT_DOUBLE)
        observe("hwdec-current", MPV_FORMAT_STRING)
        observe("frame-drop-count", MPV_FORMAT_INT64)

        mpv_set_wakeup_callback(h, { context in
            guard let context else { return }
            let engine = Unmanaged<MPVEngine>.fromOpaque(context).takeUnretainedValue()
            engine.queue.async { engine.drain() }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        shutdown()
    }

    #if DEBUG
    /// An option or property as mpv holds it now, for the unit tests (the TLS
    /// settings, say). Nil once shut down or for a name mpv doesn't know.
    func debugValue(_ name: String) -> String? {
        guard let h = handle, let raw = mpv_get_property_string(h, name) else { return nil }
        defer { mpv_free(raw) }
        return String(cString: raw)
    }
    #endif

    /// Stop reading events and destroy the handle. Safe to call twice.
    func shutdown() {
        guard let h = handle else { return }
        pendingLoad = nil
        fetchingCut?.cancel()
        streamCount &+= 1
        loadTicket &+= 1
        if placeFile != nil { PlaylistFromPlace.removeAll() }
        placeFile = nil
        resizeNudge?.cancel()
        layer.onResize = nil
        // The next engine draws into `layer` itself, under anything left on it.
        let over = overlay
        overlay = nil
        if Thread.isMainThread { over?.removeFromSuperlayer() } else { DispatchQueue.main.async { over?.removeFromSuperlayer() } }
        #if os(iOS)
        pacing?.invalidate()
        pacing = nil
        #endif
        mpv_set_wakeup_callback(h, nil, nil)
        queue.sync { closed = true }
        handle = nil
        mpv_terminate_destroy(h)
        continuation.finish()
    }

    // MARK: - The profiles

    /// What `[aquarium-battery]` turns off, and what it is set to: the cheapest
    /// draw that still looks right, from the Linux app's measured profile
    /// (`Linux/src-tauri/mpv-config/mpv.conf`), plus no interpolation and
    /// frames timed to the audio clock rather than resampled to the display.
    static let batteryProfile: [(String, String)] = [
        ("scale", "bilinear"),
        ("cscale", "bilinear"),
        ("dscale", "bilinear"),
        ("dither", "no"),
        ("deband", "no"),
        ("correct-downscaling", "no"),
        ("linear-downscaling", "no"),
        ("sigmoid-upscaling", "no"),
        ("hdr-compute-peak", "no"),
        ("fbo-format", "rgba8"),
        ("interpolation", "no"),
        ("video-sync", "audio"),
    ]

    /// `[aquarium-quality]`: mpv's own defaults, with frames resampled to the
    /// display's refresh — a Mac on mains and the Apple TV, where the display
    /// has already been matched to the film.
    static let qualityProfile: [(String, String)] = [
        ("video-sync", "display-resample"),
    ]

    /// The two profiles as an mpv config file, written once per launch into
    /// the caches and handed to the handle with `include`. `profile-restore=copy`
    /// is what makes `apply-profile <name> restore` put the options back.
    nonisolated static func profilesFile() -> URL? {
        let text = """
        # Written by Aquarium at launch; not read by anything else.
        [aquarium-battery]
        profile-restore=copy
        \(batteryProfile.map { "\($0.0)=\($0.1)" }.joined(separator: "\n"))

        [aquarium-quality]
        profile-restore=copy
        \(qualityProfile.map { "\($0.0)=\($0.1)" }.joined(separator: "\n"))

        """
        guard let caches = Optional(AppDirectory.url(.cachesDirectory)) else { return nil }
        let folder = caches.appendingPathComponent("mpv", isDirectory: true)
        let file = folder.appendingPathComponent("aquarium-profiles.conf")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? String(contentsOf: file, encoding: .utf8)) != text {
                try text.write(to: file, atomically: true, encoding: .utf8)
            }
            return file
        } catch {
            log.error("mpv profiles file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - Streams

    /// mpv's `audio-channels` for a stream. `auto` is as many as the route
    /// takes; `stereo` folds 5.1 and 7.1 down here, so Downmix surround to
    /// stereo holds for a file played as it is, not only for one the server
    /// transcodes (where the device profile's channel cap does it).
    static func audioChannels(stereoOnly: Bool) -> String {
        stereoOnly ? "stereo" : "auto"
    }

    func load(_ request: EngineLoadRequest) {
        guard handle != nil else { return }
        streamCount &+= 1
        loadTicket &+= 1
        lastRequest = request
        pendingLoad = nil
        pauseWhileFetching = nil
        guard !placeDistrusted, PlaylistFromPlace.applies(request) else {
            open(request, cut: nil)
            return
        }
        // A stream the server makes as it is played, opened part-way in: mpv
        // is given a playlist that begins there, or the server starts its
        // encode twice — see `PlaylistFromPlace`. The stream before plays on
        // meanwhile, as it does through the load itself.
        let mine = loadTicket
        queue.sync { betweenStreams = true }
        fetchingCut = Task { @MainActor [weak self] in
            let cut = await PlaylistFromPlace.make(request.url, headers: request.headers, at: request.startAt)
            guard let self, self.loadTicket == mine, self.handle != nil else {
                cut?.remove()
                return
            }
            if cut == nil { Self.log.notice("no playlist cut to \(request.startAt, format: .fixed(precision: 1)); opening the stream whole") }
            var request = request
            if let pressed = self.pauseWhileFetching { request.paused = pressed }
            self.open(request, cut: cut)
        }
    }

    func outgoingLetGo() async { await fetchingCut?.value }

    /// Give mpv the stream: the whole of it, or `cut`, its playlist from the
    /// place on.
    private func open(_ request: EngineLoadRequest, cut: PlaylistFromPlace.Cut?) {
        guard handle != nil else { return }
        pauseWhileFetching = nil
        let begins = cut?.begins ?? 0
        if let cut {
            Self.log.notice("opening from a playlist that begins at \(begins, format: .fixed(precision: 1)) for \(request.startAt, format: .fixed(precision: 1))")
            PlaylistFromPlace.removeAll(except: cut.file)
        } else if placeFile != nil {
            PlaylistFromPlace.removeAll()
        }
        placeFile = cut?.file
        placeBegins = begins
        command(["change-list", "http-header-fields", "clr", ""])
        for (name, value) in request.headers.sorted(by: { $0.key < $1.key }) {
            // `append` takes the whole string as one element, where setting the
            // option would split it on the commas inside Jellyfin's
            // Authorization header.
            command(["change-list", "http-header-fields", "append", "\(name): \(value)"])
        }
        // A property rather than a per-file option, because it is simplest to
        // set it every time: `none` for the top.
        // With a cut playlist the timestamps are left as the film's.
        // With `rebase-start-time` off the times are the film's own, and
        // so is the place to start at (measured 2026-12-25: counted from
        // the cut instead, playback began on a segment's edge, up to three
        // seconds out).
        let startAt = request.startAt
        setString("rebase-start-time", cut == nil ? "yes" : "no")
        // ffmpeg lets a playlist that is a file on disk name only other
        // files: "Protocol 'http' not on whitelist 'file,crypto,data'".
        // `append` takes the whole string as one entry, commas and all.
        command(["change-list", "demuxer-lavf-o", "remove", "protocol_whitelist"])
        // The encode was started under this name (`PlaylistFromPlace.start`).
        if usualUserAgent == nil { usualUserAgent = getString("user-agent") }
        setString("user-agent", cut != nil ? EncodePrimer.userAgent : usualUserAgent ?? "libmpv")
        if cut != nil {
            command(["change-list", "demuxer-lavf-o", "append",
                     "protocol_whitelist=file,crypto,data,http,https,tcp,tls,httpproxy"])
        }
        setString("start", startAt > 0.5 ? String(format: "%.3f", startAt) : "none")
        setString("audio-channels", Self.audioChannels(stereoOnly: request.stereoOnly))
        // `pause` outlives the file: a stream opened over a paused one would
        // start paused, and the model — which begins every stream playing —
        // would never hear otherwise, since the property didn't change.
        setFlag("pause", request.paused)
        loadedIsFile = request.url.pathExtension.lowercased() != "m3u8"
        queue.sync {
            fileIsOpen = false
            sawFirstFrame = false
            loadedLive = request.live
            loadedFromNetwork = !request.url.isFileURL
            betweenStreams = false
            placeBeginsOnQueue = begins
            placeUnchecked = cut != nil
        }
        // Per-file options go after the index (-1: not placed in a playlist)
        // and lapse with the file.
        resetCache()
        var args = ["loadfile", cut?.file.path ?? request.url.absoluteString, "replace", "-1"]
        var perFile: [String] = []
        if request.loop { perFile.append("loop-file=inf") }
        if let audio = request.audioTrack { perFile.append("aid=\(audio)") }
        if let subtitle = request.subtitleTrack { perFile.append("sid=\(subtitle)") }
        if !perFile.isEmpty { args.append(perFile.joined(separator: ",")) }
        // mpv's MoltenVK context reads the layer's drawable size as the
        // output is configured and again only at a reconfigure. A file
        // opened before the layer has been laid out — the debug URL at
        // launch, a download — met a 1×1 drawable and drew into it, black,
        // for as long as it played. So the open waits, briefly, for the
        // layer to be hosted and sized; the resize nudge below is the
        // second line.
        pendingLoad = nil
        if layerIsSized {
            command(args)
        } else {
            pendingLoad = args
            loadWhenSized(deadline: .now + .milliseconds(1500))
        }
    }

    private var layerIsSized: Bool {
        let surface = drawingLayer
        // An overlay is always in `layer`; it is `layer` that has to be hosted.
        let hosted = surface === overlay ? layer.superlayer != nil : surface.superlayer != nil
        return hosted && surface.bounds.width >= 2 && surface.bounds.height >= 2
    }

    /// The layer mpv is drawing into now.
    var drawingLayer: CALayer {
        #if os(iOS)
        if output == .sampleBuffer, let sampleLayer { return sampleLayer }
        #endif
        return overlay ?? layer
    }

    /// Every layer laid over `layer` — the one a hand-over left the handle
    /// drawing into, and a standby's while it is being lined up — kept at
    /// its size.
    private func fitOverlays() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for case let over as MPVMetalLayer in layer.sublayers ?? [] {
            over.contentsScale = layer.contentsScale
            if over.frame != layer.bounds { over.frame = layer.bounds }
            if layer.drawableSize.width > 1, over.drawableSize != layer.drawableSize {
                over.drawableSize = layer.drawableSize
            }
        }
        CATransaction.commit()
    }

    private func loadWhenSized(deadline: ContinuousClock.Instant) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
            guard let self, let args = self.pendingLoad else { return }
            if self.layerIsSized || ContinuousClock.now >= deadline {
                if !self.layerIsSized { Self.log.notice("opening with the layer still unsized") }
                self.pendingLoad = nil
                self.command(args)
            } else {
                self.loadWhenSized(deadline: deadline)
            }
        }
    }

    /// The layer's drawable was given a new size. mpv's MoltenVK context
    /// only learns the size when the output is configured, so the picture
    /// would otherwise stay drawn for the old one — stretched across the
    /// new frame after a rotation, or 1×1 and black after an open that beat
    /// the layout. A reconfigure is had by changing the decoded picture's
    /// parameters: a crop two rows short, then none, each of which the
    /// output is configured for as the next frame goes through — and while
    /// paused no frame would, so a seek to where it is pushes one. Settled
    /// a moment, since a live resize lays out every frame.
    func surfaceResized() {
        fitOverlays()
        resizeNudge?.cancel()
        let nudge = DispatchWorkItem { [weak self] in self?.reconfigureOutput() }
        resizeNudge = nudge
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120), execute: nudge)
    }

    private func reconfigureOutput() {
        #if os(iOS)
        // The sample layer scales what it is given to its bounds itself.
        if output == .sampleBuffer { return }
        #endif
        guard handle != nil, queue.sync(execute: { fileIsOpen }),
              let w = getInt("width"), let h = getInt("height"), w > 2, h > 2 else { return }
        Self.log.info("surface resized to \(Int(self.layer.bounds.width), privacy: .public)×\(Int(self.layer.bounds.height), privacy: .public); reconfiguring the output")
        let paused = getFlag("pause")
        setString("video-crop", "\(w)x\(h - 2)+0+0")
        if paused { command(["seek", "0", "relative+exact"]) }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
            guard let self, self.handle != nil, self.queue.sync(execute: { self.fileIsOpen }) else { return }
            self.setString("video-crop", "")
            if self.getFlag("pause") { self.command(["seek", "0", "relative+exact"]) }
        }
    }

    func stop() {
        pendingLoad = nil
        streamCount &+= 1
        loadTicket &+= 1
        queue.sync { betweenStreams = false }
        command(["stop"])
    }

    /// Nothing: a `loadfile … replace` cuts straight from the old file to the
    /// new, so the old one is left playing — see `.playsOnWhileReloading`.
    /// The model drops what it reports meanwhile.
    func quiesce() {}

    // MARK: - Handing over between two handles

    /// Whether a change of stream is made between two handles. The Apple TV,
    /// where mpv is the only engine and always draws through Metal; on an
    /// iPhone or iPad the picture may be in the sample layer for Picture in
    /// Picture, and a Mac has not been tried.
    static var handsOverBetweenHandles: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    /// How long before the place the standby is told to play, so that it is
    /// moving as the picture gets there: what the last change showed it
    /// takes to start, corrected by how far apart the two were found. Below
    /// nothing where it starts a frame or two on from where it stood.
    nonisolated(unsafe) private static var startLead: Double = 0.01
    /// Seconds the standby must hold past its first frame to be taken: a few
    /// for a step down, which is leaving a stream the line doesn't carry;
    /// more for a climb, which is not taken unless it can be seen to keep up.
    private static let handoverEagerAhead: Double = 3
    private static let handoverClimbAhead: Double = 8
    /// And for a step down whose place has been missed, or whose picture
    /// has stopped: every second waited then is a second seen.
    private static let handoverLateAhead: Double = 1.5
    /// How much of the old stream is left when it is stopped where it is.
    private static let handoverHoldAt: Double = 0.4
    /// How long a stream is given to line up.
    private static let handoverLimit: TimeInterval = 30
    private static let handoverEagerLimit: TimeInterval = 45

    /// Options and properties the model has set on the handle playing, which
    /// a handle taking over from it has to have too.
    private static let carriedOver = [
        "speed", "volume", "mute", "audio-delay",
        "sub-scale", "sub-font", "sub-color", "sub-border-style", "sub-outline-size", "sub-outline-color",
        "sub-shadow-offset", "sub-shadow-color", "sub-back-color", "sub-pos",
        "panscan", "video-zoom", "video-aspect-override",
        "brightness", "contrast", "saturation", "gamma",
        "display-fps-override", "video-sync",
    ]

    /// mpv has one stream at a time and cuts from it to the next, so the new
    /// stream is opened on a second handle behind this one — `MPVStandby` —
    /// which plays on meanwhile. Once the standby holds a frame at `target`
    /// and seconds past it, it is started as the picture gets there, its
    /// layer is shown, and its handle becomes the engine's own.
    ///
    /// A standby ready only after the picture has passed its frame is moved
    /// to a little ahead of the picture — inside what it has cached, so the
    /// move is quick — and changed there; one the picture has run dry in
    /// front of is changed where the picture stands. Paused, the standby
    /// waits where it is lined up, however long the pause, and the change is
    /// made once the picture has played up to it.
    ///
    /// The picture changes hands with no stop. The sound has a gap: only one
    /// handle can hold the real audio output (see `MPVStandby`), so the new
    /// one opens it once the old is gone.
    ///
    /// Opening still costs what it did: ffmpeg's HLS reader fetches a
    /// playlist's first two segments whatever the start (measured
    /// 2026-12-10, 3.0 s on a good line). Here that is paid behind the
    /// picture rather than in front of it.
    @MainActor
    func handOver(to request: EngineLoadRequest, at target: Double) async -> EngineHandOver {
        guard Self.handsOverBetweenHandles else { return .ready }
        #if os(iOS)
        guard output == .metal else { return .ready }
        #endif
        guard let old = handle, queue.sync(execute: { fileIsOpen }), pendingLoad == nil else { return .ready }
        guard let standby = MPVStandby(over: layer, tuning: tuning) else { return .ready }

        streamCount &+= 1
        let mine = streamCount
        func stillMine() -> Bool { streamCount == mine && handle == old }

        if let appliedProfile { Self.run(standby.handle, ["apply-profile", Self.profileName(appliedProfile)]) }
        for name in Self.carriedOver {
            if let value = getString(name) { standby.set(name, value) }
        }
        // From a playlist that begins at the place, like any stream the
        // server makes as it is played (`load`): one encoder start, not two.
        var cut: PlaylistFromPlace.Cut?
        var placed = request
        placed.startAt = target
        if !placeDistrusted, PlaylistFromPlace.applies(placed) {
            cut = await PlaylistFromPlace.make(request.url, headers: request.headers, at: target)
            guard stillMine(), request.isAbandoned?() != true else {
                cut?.remove()
                standby.discard()
                return .failed
            }
            if let cut {
                Self.log.notice("hand-over: opening from a playlist that begins at \(cut.begins, format: .fixed(precision: 1)) for \(target, format: .fixed(precision: 1))")
            } else {
                Self.log.notice("hand-over: no playlist cut to \(target, format: .fixed(precision: 1)); opening the stream whole")
            }
        }
        standby.open(request, at: target, cut: cut)

        // The line is the new stream's: the old one plays on from what it
        // holds. Only for a step down — a climb is made on a line with room
        // for both, and may yet not be made at all. With the cache on mpv
        // reads ahead until `demuxer-max-bytes` is full, whatever
        // `demuxer-readahead-secs` says, so that is the limit that stops
        // it. What it already holds is kept.
        if request.eager {
            cacheHeldBack = true
            setString("demuxer-max-bytes", "64KiB")
        }
        // About to run dry, it is paused rather than left to: dry, mpv reads
        // on whatever the limit — a third of a 4 Mbps line, with the new
        // stream waiting on the rest — and starts again on every few frames
        // that trickle in, so the picture stuttered for thirteen seconds in
        // front of a stream still lining up (2026-12-11). The model is not
        // told of that pause — see `heldDry` — and the change is made where
        // the picture stands.
        var held = false
        var made = false
        defer {
            if !made {
                standby.discard()
                if handle == old {
                    if request.eager {
                        cacheHeldBack = false
                        setString("demuxer-max-bytes", "\(cacheSize >> 20)MiB")
                    }
                    if held, !viewerPaused { setFlag("pause", false) }
                }
            }
            if held { queue.sync { heldDry = false } }
        }

        let isFile = request.url.pathExtension.lowercased() != "m3u8"
        let began = Date()
        var deadline = began.addingTimeInterval(request.eager ? Self.handoverEagerLimit : Self.handoverLimit)
        var parkedAt = target
        var settledAfter = 1
        var linedUp = false
        var missed = false
        var catchUp = 1.0

        while true {
            guard stillMine(), request.isAbandoned?() != true else { return .failed }
            if standby.failed {
                Self.log.notice("hand-over: the new stream failed to open (\(standby.failureMessage ?? "ended", privacy: .public))")
                return .failed
            }
            guard Date() < deadline else {
                Self.log.notice("hand-over: the new stream was not ready in \(Int(Date().timeIntervalSince(began)), privacy: .public) s")
                return .failed
            }
            let now = getDouble("time-pos")
            guard now.isFinite else { return .failed }
            if request.eager, !held, !getFlag("pause"),
               getFlag("paused-for-cache") || getDouble("demuxer-cache-duration") < Self.handoverHoldAt {
                held = true
                viewerPaused = false
                queue.sync { heldDry = true }
                setFlag("pause", true)
                Self.log.info("hand-over: the old stream has run out at \(now, format: .fixed(precision: 2), privacy: .public); held there")
            }
            let paused = !held && getFlag("pause")
            let standing = held
            if paused { deadline = max(deadline, Date().addingTimeInterval(Self.handoverLimit)) }

            // What the standby holds, and how far past a place it has to
            // hold to be started there: less once the first place has been
            // missed, when every second waited is a second stood still.
            let settled = standby.restarts >= settledAfter
            // A cut stream that came up well before its cut: the server
            // took no notice of where the segments belong in the film.
            // Opened whole instead, here and from now on (as `load` does).
            if settled, let cut = standby.cut, let came = standby.double("time-pos"), came < cut.begins - 10 {
                Self.log.error("hand-over: a stream cut to \(cut.begins, format: .fixed(precision: 1)) came up at \(came, format: .fixed(precision: 1)); opening it whole")
                placeDistrusted = true
                settledAfter = standby.restarts + 1
                parkedAt = max(target, now.isFinite ? now + 1 : target)
                standby.open(request, at: parkedAt)
                continue
            }
            let reaches = standby.double("demuxer-cache-time") ?? 0
            let all = standby.hasAllItWillRead
            let margin = request.eager ? (missed || held ? Self.handoverLateAhead : Self.handoverEagerAhead) : Self.handoverClimbAhead
            // And it has to be able to get there without a fetch: a seek
            // past the last keyframe it has read goes back to the network
            // (two segments fetched again, seven seconds at 4 Mbps).
            let seekEnd = standby.seekableEnd ?? parkedAt
            func holds(_ place: Double) -> Bool {
                guard settled, reaches >= place + margin || (all && reaches > place + 0.5) else { return false }
                return abs(place - parkedAt) < 0.25 || place <= seekEnd
            }

            // Where the change would be made now: where the picture stands,
            // the place it was opened at, or — that one passed — a little
            // ahead of the picture. Moved only inside what the standby has
            // read: a seek past it starts the fetch again from there.
            var place = parkedAt
            if standing {
                place = now
            } else if now > parkedAt + 0.25 {
                place = now + catchUp
            }
            guard holds(place) else {
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }
            if !linedUp {
                linedUp = true
                request.onLinedUp?(standing ? nil : place)
            }
            if paused, place == parkedAt {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            if abs(place - parkedAt) > (standing ? 0.25 : 0.001) {
                if !standing {
                    missed = true
                    catchUp = min(catchUp * 1.5, 4)
                }
                Self.log.info("hand-over: the picture is at \(now, format: .fixed(precision: 2), privacy: .public)\(standing ? ", standing" : ", past the place", privacy: .public); moving the new stream to \(place, format: .fixed(precision: 2), privacy: .public) of the \(reaches, format: .fixed(precision: 1), privacy: .public) it has")
                parkedAt = place
                settledAfter = standby.restarts + 1
                standby.seek(to: place)
                continue
            }

            if standing {
                guard await change(to: standby, from: old, paused: viewerPaused, standing: true, isFile: isFile, stillMine: stillMine) else { return .failed }
                made = true
                lastRequest = request
                Self.log.info("hand-over: changed with the picture run dry at \(now, format: .fixed(precision: 2), privacy: .public)")
                return .made
            }
            let rate = max(getDouble("speed"), 0.1)
            let left = (parkedAt - now) / rate
            if left <= Self.startLead {
                guard await change(to: standby, from: old, paused: false, isFile: isFile, stillMine: stillMine) else { return .failed }
                made = true
                lastRequest = request
                return .made
            }
            // Fine steps only for the last of it.
            let nap = left - Self.startLead > 0.3 ? 50.0 : max(min((left - Self.startLead) * 1000 * 0.6, 20), 2)
            try? await Task.sleep(for: .milliseconds(Int(nap)))
        }
    }

    /// Start the standby, show it and take its handle. False if the engine
    /// was given something else to do meanwhile; nothing is changed then.
    @MainActor
    private func change(
        to standby: MPVStandby, from old: OpaquePointer, paused: Bool, standing: Bool = false, isFile: Bool,
        stillMine: () -> Bool
    ) async -> Bool {
        let began = CACurrentMediaTime()
        var newClock = standby.double("time-pos") ?? 0
        if !paused {
            let from = newClock
            standby.setFlag("pause", false)
            // Shown once it is moving, so the picture never stands on a frame.
            while CACurrentMediaTime() - began < 0.6 {
                newClock = standby.double("time-pos") ?? from
                if newClock > from + 0.001 { break }
                try? await Task.sleep(for: .milliseconds(3))
            }
            guard stillMine() else { return false }
            // Paused in the moment it took: the new stream stays so too.
            if !standing && getFlag("pause") || standing && viewerPaused { standby.setFlag("pause", true) }
        }
        let oldClock = getDouble("time-pos")
        let took = CACurrentMediaTime() - began
        if !paused {
            // Behind the old picture, it should have been started sooner.
            // Nothing to learn from a picture that was standing still.
            let apart = oldClock - newClock
            if !standing { Self.startLead = min(max(Self.startLead + apart * 0.7, -0.15), 0.5) }
            Self.log.info("hand-over: changed with the old stream at \(oldClock, format: .fixed(precision: 3), privacy: .public) and the new at \(newClock, format: .fixed(precision: 3), privacy: .public) (\(Int((apart * 1000).rounded()), privacy: .public) ms apart), started in \(Int(took * 1000), privacy: .public) ms; next lead \(Int(Self.startLead * 1000), privacy: .public) ms")
        }
        adopt(standby, replacing: old)
        loadedIsFile = isFile
        return true
    }

    /// The standby's handle becomes the one the engine plays, reports and
    /// commands; the old one is silenced and destroyed, and the real audio
    /// output goes to the new one when it has gone.
    @MainActor
    private func adopt(_ standby: MPVStandby, replacing old: OpaquePointer) {
        let audioOutput = getString("current-ao") ?? ""
        let underneath = overlay
        // Silent and still from here; what it would have said is not news.
        mpv_set_wakeup_callback(old, nil, nil)
        var yes: Int32 = 1
        mpv_set_property(old, "mute", MPV_FORMAT_FLAG, &yes)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        standby.layer.opacity = 1
        CATransaction.commit()
        CATransaction.flush()

        // Its playlist, where it was opened from one cut to the place: the
        // film's times are mpv's still, and only the length is short.
        let cut = standby.takeCut()
        guard let new = standby.release() else {
            cut?.remove()
            return
        }
        let begins = cut?.begins ?? 0
        if let cut {
            PlaylistFromPlace.removeAll(except: cut.file)
        } else if placeFile != nil {
            PlaylistFromPlace.removeAll()
        }
        placeFile = cut?.file
        // The new handle's cache is the tuning's, whatever the old one grew to.
        cacheBytes = 0
        cacheHeldBack = false
        runwayCap = nil
        streamCount &+= 1
        pendingLoad = nil
        queue.sync {
            handle = new
            heldDry = false
            fileIsOpen = true
            sawFirstFrame = true
            loadedLive = false
            loadedFromNetwork = true
            lastPosition = (-1, 0)
            lastDuration = 0
            lastTracks = []
            betweenStreams = false
            placeBeginsOnQueue = begins
            // Checked as it was lined up (`handOver`).
            placeUnchecked = false
        }
        placeBegins = begins
        overlay = standby.layer
        listen()
        queue.async { [weak self] in self?.drain() }

        let began = CACurrentMediaTime()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            Self.run(old, ["stop"])
            mpv_terminate_destroy(old)
            DispatchQueue.main.async {
                // Under the new picture all this while; gone with its handle.
                underneath?.removeFromSuperlayer()
                guard let self, self.handle == new else { return }
                if !audioOutput.isEmpty, audioOutput != "null" { self.setString("ao", audioOutput) }
                self.command(["ao-reload"])
                Self.log.info("hand-over: the sound is the new stream's \(Int((CACurrentMediaTime() - began) * 1000), privacy: .public) ms after the picture")
            }
        }
    }

    func prepare(url: URL, headers: [String: String]) -> (any PreparedStream)? { nil }

    // MARK: - Transport

    func play() {
        viewerPaused = false
        if queue.sync(execute: { betweenStreams }) { pauseWhileFetching = false }
        // Held dry for a hand-over, it goes on once the new stream is in.
        if queue.sync(execute: { heldDry }) { return }
        setFlag("pause", false)
    }

    func pause() {
        viewerPaused = true
        if queue.sync(execute: { betweenStreams }) { pauseWhileFetching = true }
        setFlag("pause", true)
    }

    @discardableResult
    func seek(to seconds: Double) -> Bool {
        guard queue.sync(execute: { fileIsOpen }) else { return false }
        if reopens(for: seconds) { return true }
        streamCount &+= 1
        command(["seek", String(format: "%.3f", max(0, seconds)), "absolute"])
        return true
    }

    @discardableResult
    func seek(by seconds: Double) -> Bool {
        guard queue.sync(execute: { fileIsOpen }) else { return false }
        if placeBegins > 0 {
            let now = getDouble("time-pos")
            if now.isFinite, reopens(for: now + seconds) { return true }
        }
        streamCount &+= 1
        command(["seek", String(format: "%.3f", seconds), "relative"])
        return true
    }

    /// A playlist cut to its place has nothing before that place: a seek
    /// back past it opens the stream again where it was sent. One encoder
    /// start, which is what a seek outside what is buffered costs anyway.
    private func reopens(for seconds: Double) -> Bool {
        guard placeBegins > 0, seconds < placeBegins - 0.25, var request = lastRequest else { return false }
        Self.log.notice("seek to \(seconds, format: .fixed(precision: 1)) is before the playlist's start at \(self.placeBegins, format: .fixed(precision: 1)); opening the stream there")
        request.startAt = max(0, seconds)
        request.paused = getFlag("pause")
        request.onLinedUp = nil
        request.isAbandoned = nil
        deliver(.buffering(true))
        load(request)
        return true
    }

    var rate: Double {
        get { getDouble("speed") }
        set { setDouble("speed", newValue) }
    }

    /// 0…1 here; mpv's own scale is 0…100.
    var volume: Double {
        get { getDouble("volume") / 100 }
        set { setDouble("volume", min(max(newValue, 0), 1) * 100) }
    }

    var isMuted: Bool {
        get { getFlag("mute") }
        set { setFlag("mute", newValue) }
    }

    var transport: EngineTransport {
        if queue.sync(execute: { heldDry }) { return .waiting }
        if getFlag("pause") { return .paused }
        if getFlag("paused-for-cache") || !queue.sync(execute: { sawFirstFrame }) { return .waiting }
        return .playing
    }

    var clock: Double? {
        guard queue.sync(execute: { fileIsOpen }) else { return nil }
        let value = getDouble("time-pos")
        return value.isFinite ? value : nil
    }

    func jumpToLiveEdge(margin: Double) -> Bool { false }

    /// Open the audio output afresh against the route that exists now.
    func rebuildAudio() async {
        command(["ao-reload"])
    }

    // MARK: - Tracks

    var tracks: [EngineTrack] { queue.sync { lastTracks } }

    /// The audio track, by mpv id; nil for none.
    func selectAudio(trackID: Int?) { setString("aid", trackID.map(String.init) ?? "no") }
    /// The subtitle track, by mpv id; nil for none.
    func selectSubtitle(trackID: Int?) { setString("sid", trackID.map(String.init) ?? "no") }

    /// Add a subtitle file by URL and make it the one shown.
    func addExternalSubtitle(url: URL, language: String?, title: String?) {
        var args = ["sub-add", url.absoluteString, "select"]
        if title != nil || language != nil { args.append(title ?? "") }
        if let language { args.append(language) }
        command(args)
    }

    // MARK: - The picture and the sound

    /// Seconds; positive plays the sound later than the picture. Applied to
    /// whatever is playing, at once.
    var audioDelay: Double {
        get { getDouble("audio-delay") }
        set { setDouble("audio-delay", newValue) }
    }

    var subtitleStyle = SubtitleStyle() {
        didSet { applySubtitleStyle() }
    }

    /// Size and background from Settings, as mpv's subtitle options; the
    /// position lifts the words clear of a bar while one is up.
    private func applySubtitleStyle() {
        let scale = max(0.5, min(2.0, subtitleStyle.size / 100))
        setString("sub-scale", String(format: "%.2f", scale))
        setString("sub-font", "Helvetica Neue")
        setString("sub-color", "#FFFFFFFF")
        switch subtitleStyle.background {
        case .outline:
            setString("sub-border-style", "outline-and-shadow")
            setString("sub-outline-size", "2.5")
            setString("sub-outline-color", "#FF000000")
            setString("sub-shadow-offset", "0")
        case .shadow:
            setString("sub-border-style", "outline-and-shadow")
            setString("sub-outline-size", "0")
            setString("sub-shadow-offset", "2")
            setString("sub-shadow-color", "#C0000000")
        case .box:
            setString("sub-border-style", "background-box")
            setString("sub-back-color", "#BF000000")
            setString("sub-outline-size", "0")
            setString("sub-shadow-offset", "0")
        }
        // Where the bottom of a subtitle sits, as a percentage of the
        // picture's height: 100 is mpv's own place at the foot of it.
        setDouble("sub-pos", subtitleStyle.raised ? 70 : 100)
    }

    /// `panscan` at 1 grows a picture whose shape isn't the screen's until it
    /// covers it, cropping what spills over, and at 0 shows the whole frame.
    /// A property of the player rather than of a file, so it holds for
    /// everything opened after.
    var framing: Framing = .fit {
        didSet {
            #if os(iOS)
            // Fit and Fill on the sample layer are its gravity.
            let gravity: AVLayerVideoGravity = framing == .fill ? .resizeAspectFill : .resizeAspect
            if let sampleLayer, sampleLayer.videoGravity != gravity { sampleLayer.videoGravity = gravity }
            #endif
            switch framing {
            case .fit:
                setDouble("panscan", 0)
            case .fill:
                setDouble("panscan", 1)
            }
        }
    }

    /// Which profile is on. Applied on every set, not only on a change: a
    /// fresh handle has neither on, and the model's first set is what puts
    /// one there. The profile on is restored before the other goes on, so
    /// every option ends up as mpv's own default plus the one profile.
    var powerProfile: PowerProfile = .quality {
        didSet { applyPowerProfile() }
    }

    private func applyPowerProfile() {
        guard appliedProfile != powerProfile else { return }
        if let appliedProfile {
            command(["apply-profile", Self.profileName(appliedProfile), "restore"])
        }
        command(["apply-profile", Self.profileName(powerProfile)])
        appliedProfile = powerProfile
        Self.log.info("profile \(Self.profileName(self.powerProfile), privacy: .public) applied")
    }

    private static func profileName(_ profile: PowerProfile) -> String {
        switch profile {
        case .battery: "aquarium-battery"
        case .quality: "aquarium-quality"
        }
    }

    /// Off, the video track is let go of: decode and draw stop, the sound
    /// carries on. What keeps the picture from coming back black after the
    /// background is picking the track up again on the way in.
    var pictureDecode = true {
        didSet {
            #if os(iOS)
            // A sample layer that was handed frames as the app went behind
            // another is left failed, and shows nothing more until flushed.
            if pictureDecode, let sampleLayer, sampleLayer.status == .failed || sampleLayer.requiresFlushToResumeDecoding {
                sampleLayer.flush()
            }
            #endif
            setString("vid", pictureDecode ? "auto" : "no")
        }
    }

    #if os(iOS)
    /// Draw into the other layer, on the running stream. mpv remakes its
    /// output when `vo` or `wid` changes, so the video track is let go of
    /// first — with it gone there is no output to remake against the wrong
    /// layer — and picked up again once both are set, which seeks to where
    /// it was. The sound plays on throughout. Main thread.
    func setOutput(_ wanted: MPVOutput) {
        guard wanted != output, let sampleLayer, let handle else { return }
        let track = getString("vid") ?? "auto"
        let restore = queue.sync(execute: { fileIsOpen }) && pictureDecode && track != "no"
        if restore { setString("vid", "no") }
        let driver = wanted == .sampleBuffer ? "avfoundation" : "gpu-next"
        let status = mpv_set_property_string(handle, "vo", driver)
        if status < 0 {
            // A libmpv without the patch: stay on gpu-next for good.
            Self.log.error("mpv vo=\(driver, privacy: .public): \(String(cString: mpv_error_string(status)), privacy: .public)")
            if restore { setString("vid", track) }
            return
        }
        let surface: AnyObject = wanted == .sampleBuffer ? sampleLayer : layer
        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(surface).toOpaque()))
        mpv_set_property(handle, "wid", MPV_FORMAT_INT64, &wid)
        output = wanted
        if wanted == .sampleBuffer { sampleLayer.flush() }
        if restore { setString("vid", track) }
        Self.log.info("drawing into the \(wanted == .sampleBuffer ? "sample-buffer" : "Metal", privacy: .public) layer")
    }

    /// The selected video track's Dolby Vision profile, read on `queue` as
    /// the track list changes. Profile 5 has no HDR10 base: its colours are
    /// right only after libplacebo's reshaping, which only gpu-next does.
    private func checkDolbyVision() {
        let count = getInt("track-list/count") ?? 0
        var profile: Int?
        for i in 0..<count where getString("track-list/\(i)/type") == "video" && getFlag("track-list/\(i)/selected") {
            profile = getInt("track-list/\(i)/dolby-vision-profile")
        }
        let needs = profile == 5
        DispatchQueue.main.async { [weak self] in
            guard let self, self.requiresMetal != needs else { return }
            self.requiresMetal = needs
            if needs { Self.log.info("Dolby Vision profile 5: drawing through gpu-next") }
            self.onRequirementsChanged?()
        }
    }

    /// The sample layer's clock follows the playhead; see `MPVSampleBufferLayer`.
    private func moveClock(position: Double? = nil) {
        guard let sampleLayer else { return }
        let at = position ?? lastPosition.value
        guard at >= 0 else { return }
        sampleLayer.follow(position: at, running: !clockHeld.paused && !clockHeld.buffering)
    }
    #endif

    /// How frames are timed. Given the rate the display is known to be
    /// running at, `display-resample` times them to its refreshes and nudges
    /// the audio to keep up — no frame held for an extra refresh or dropped
    /// to catch the sound up. Without one, whatever the profile on says:
    /// `display-resample` against the display mpv detects under
    /// `[aquarium-quality]`, the audio clock under `[aquarium-battery]`.
    func setDisplayRefreshRate(_ hertz: Double?) {
        if let hertz {
            setString("display-fps-override", String(format: "%.6f", hertz))
            setString("video-sync", "display-resample")
        } else {
            setString("display-fps-override", "0")
            setString("video-sync", powerProfile == .battery ? "audio" : "display-resample")
        }
    }

    #if os(iOS)
    /// A display link that draws nothing, kept only for its frame-rate
    /// preference: on a ProMotion panel it is how an app says what refresh
    /// it would like, and a 24 fps film has no use for 120 Hz.
    private var pacing: CADisplayLink?

    /// Ask the display to run at the content's frame rate while this handle
    /// draws; nil lets it go. Does nothing on a panel that is fixed at 60.
    @MainActor
    func hintContentFrameRate(_ fps: Double?) {
        pacing?.invalidate()
        pacing = nil
        guard let fps, fps > 0, UIScreen.main.maximumFramesPerSecond > 60 else { return }
        let wanted = Float(min(max(fps.rounded(), 10), Double(UIScreen.main.maximumFramesPerSecond)))
        let link = CADisplayLink(target: self, selector: #selector(pacingTick))
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: wanted, maximum: Float(UIScreen.main.maximumFramesPerSecond), preferred: wanted)
        link.add(to: .main, forMode: .common)
        pacing = link
    }

    @objc private func pacingTick() {}
    #endif

    var streamFacts: EngineStreamFacts {
        var facts = EngineStreamFacts()
        if let w = getInt("dwidth"), let h = getInt("dheight"), w > 0, h > 0 {
            facts.width = w
            facts.height = h
        }
        if let bitrate = getInt("video-bitrate"), bitrate > 0 { facts.indicatedBitrate = Double(bitrate) }
        // Bytes a second the cache is reading in. Zero once it is full,
        // which says nothing about the link, so only a reading counts.
        if let speed = getInt("cache-speed"), speed > 0 { facts.observedBitrate = Double(speed) * 8 }
        facts.droppedFrames = getInt("frame-drop-count")
        facts.decoder = getString("hwdec-current")
        return facts
    }

    /// The cache's read speed, but only while it is filling flat out. Near
    /// its read-ahead target mpv sips at the pace the picture plays, and an
    /// idle cache reads nothing; neither is the line's speed. On a transcode
    /// the server's encoder can be the slower of the two, which reads low —
    /// a lower bound, which is the safe side for every use of it.
    ///
    /// Also the reading for a stream with no picture yet
    /// (`takeOpeningReading`): it answers from when mpv has the stream open
    /// and bytes are coming in. While mpv is still opening a playlist there
    /// is no cache to ask, and no reading.
    func takeLinkReading() -> Double? {
        let ahead = getDouble("demuxer-cache-duration")
        let held = handle.flatMap { MPVCache.read($0).forwardBytes }
        tendCache(held: held, ahead: ahead)
        guard isFetching, let speed = getInt("cache-speed"), speed > 0 else { return nil }
        // A cache full by its bytes is read at the pace the picture plays,
        // however few seconds that is: fourteen of an 87 Mbps film, which
        // passed for a line carrying no more than the film (2026-12-31).
        if let held, Double(held) >= Double(cacheSize) * Tuning.nearlyFull { return nil }
        if ahead < Double(readaheadSeconds) * 0.75 { return Double(speed) * 8 }
        // With the cache on, what stops mpv reading ahead is the cache's
        // size in bytes, not those seconds: a 15.6 Mbps file sits at 77 s,
        // and gave no reading until it had fallen to 15 — which is when
        // the step down came, too late to line the new stream up behind
        // the picture (2026-12-11). Well short of full it is reading flat
        // out. Only for a file: a playlist is never near full, and fills
        // at the pace of the server's encoder.
        guard loadedIsFile, held != nil else { return nil }
        return Double(speed) * 8
    }

    var isFetching: Bool {
        getString("demuxer-cache-idle") == "no"
    }

    /// Anything else, by name — for the debug hook.
    func get(_ name: String) -> String? { getString(name) }

    // MARK: - Low-level access

    private func observe(_ name: String, _ format: mpv_format) {
        guard let handle else { return }
        mpv_observe_property(handle, 0, name, format)
    }

    @discardableResult
    func command(_ args: [String]) -> Int32 {
        guard let handle else { return -1 }
        return Self.run(handle, args)
    }

    /// A command on any handle: the engine's own, or a standby's.
    @discardableResult
    static func run(_ handle: OpaquePointer?, _ args: [String]) -> Int32 {
        guard let handle else { return -1 }
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        defer { for pointer in cargs where pointer != nil { free(UnsafeMutablePointer(mutating: pointer)) } }
        let status = mpv_command(handle, &cargs)
        if status < 0 {
            log.error("mpv \(args.first ?? "", privacy: .public) failed: \(String(cString: mpv_error_string(status)), privacy: .public)")
        }
        return status
    }

    private func getDouble(_ name: String) -> Double {
        guard let handle else { return 0 }
        var value = 0.0
        mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &value)
        return value
    }

    private func setDouble(_ name: String, _ value: Double) {
        guard let handle else { return }
        var value = value
        mpv_set_property(handle, name, MPV_FORMAT_DOUBLE, &value)
    }

    private func getFlag(_ name: String) -> Bool {
        guard let handle else { return false }
        var value: Int32 = 0
        mpv_get_property(handle, name, MPV_FORMAT_FLAG, &value)
        return value != 0
    }

    private func setFlag(_ name: String, _ flag: Bool) {
        guard let handle else { return }
        var value: Int32 = flag ? 1 : 0
        mpv_set_property(handle, name, MPV_FORMAT_FLAG, &value)
    }

    private func getInt(_ name: String) -> Int? {
        guard let handle else { return nil }
        var value: Int64 = 0
        guard mpv_get_property(handle, name, MPV_FORMAT_INT64, &value) >= 0 else { return nil }
        return Int(value)
    }

    private func getString(_ name: String) -> String? {
        guard let handle, let cstring = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(cstring) }
        return String(cString: cstring)
    }

    private func setString(_ name: String, _ value: String) {
        guard let handle else { return }
        let status = mpv_set_property_string(handle, name, value)
        if status < 0 {
            Self.log.error("mpv set \(name, privacy: .public)=\(value, privacy: .public): \(String(cString: mpv_error_string(status)), privacy: .public)")
        }
    }

    // MARK: - Events

    /// Read every event waiting. On `queue` only.
    private func drain() {
        while !closed, let handle {
            guard let event = mpv_wait_event(handle, 0)?.pointee else { return }
            switch event.event_id {
            case MPV_EVENT_NONE:
                return
            case MPV_EVENT_PROPERTY_CHANGE:
                if let data = event.data {
                    property(data.assumingMemoryBound(to: mpv_event_property.self).pointee)
                }
            case MPV_EVENT_START_FILE:
                #if os(iOS)
                sampleLayer?.rewind()
                #endif
            case MPV_EVENT_FILE_LOADED:
                fileIsOpen = true
                deliver(.fileLoaded)
                deliver(.chapters(readChapters()))
            case MPV_EVENT_PLAYBACK_RESTART:
                sawFirstFrame = true
                deliver(.firstFrame)
            case MPV_EVENT_END_FILE:
                if let data = event.data {
                    let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    endFile(end)
                }
            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.data {
                    let message = data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                    let prefix = message.prefix.map { String(cString: $0) } ?? ""
                    let text = message.text.map { String(cString: $0) } ?? ""
                    Self.log.notice("[\(prefix, privacy: .public)] \(text.trimmingCharacters(in: .newlines), privacy: .public)")
                }
            case MPV_EVENT_SHUTDOWN:
                return
            default:
                break
            }
        }
    }

    private func property(_ p: mpv_event_property) {
        let name = String(cString: p.name)
        switch (name, p.format) {
        case ("time-pos", MPV_FORMAT_DOUBLE):
            deliverPosition(double(p))
        case ("duration", MPV_FORMAT_DOUBLE):
            // A playlist cut to its place is short by what was left off.
            let length = double(p)
            let whole = length > 0 ? length + placeBeginsOnQueue : length
            lastDuration = whole
            deliver(.duration(whole))
        case ("pause", MPV_FORMAT_FLAG):
            #if os(iOS)
            clockHeld.paused = flag(p)
            moveClock()
            #endif
            if !heldDry { deliver(.paused(flag(p))) }
        case ("paused-for-cache", MPV_FORMAT_FLAG):
            #if os(iOS)
            clockHeld.buffering = flag(p)
            moveClock()
            #endif
            if !heldDry || flag(p) { deliver(.buffering(flag(p))) }
        case ("seeking", MPV_FORMAT_FLAG):
            deliver(.seeking(flag(p)))
        case ("demuxer-cache-time", MPV_FORMAT_DOUBLE):
            deliver(.cachedUntil(double(p)))
        case ("track-list", _):
            let list = readTracks()
            lastTracks = list
            #if os(iOS)
            if sampleLayer != nil { checkDolbyVision() }
            #endif
            deliver(.tracks(list))
        case ("dwidth", MPV_FORMAT_INT64), ("dheight", MPV_FORMAT_INT64):
            if let w = getInt("dwidth"), let h = getInt("dheight"), w > 0, h > 0 {
                deliver(.videoSize(CGSize(width: w, height: h)))
            }
        case ("container-fps", MPV_FORMAT_DOUBLE):
            deliver(.frameRate(double(p)))
        case ("hwdec-current", MPV_FORMAT_STRING):
            if let data = p.data, let cstring = data.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee {
                deliver(.decoder(String(cString: cstring)))
            }
        case ("frame-drop-count", MPV_FORMAT_INT64):
            if let data = p.data {
                deliver(.droppedFrames(Int(data.assumingMemoryBound(to: Int64.self).pointee)))
            }
        default:
            break
        }
    }

    /// The playhead moves every frame, and the screen needs it four or five
    /// times a second. A jump — a seek landing — goes through at once.
    private func deliverPosition(_ value: Double) {
        // Before the first frame the playhead reads the place asked for,
        // not a time out of the stream.
        if placeUnchecked, sawFirstFrame, value.isFinite {
            placeUnchecked = false
            Self.log.notice("a stream cut to \(self.placeBeginsOnQueue, format: .fixed(precision: 1)) came up at \(value, format: .fixed(precision: 1))")
            // The server is taken to keep the film's timestamps in what it
            // encodes. One that numbers each encode from nothing would have
            // the playhead minutes out: that stream is opened whole instead.
            if value < placeBeginsOnQueue - 10 {
                let begins = placeBeginsOnQueue
                Self.log.error("a stream cut to \(begins, format: .fixed(precision: 1)) came up at \(value, format: .fixed(precision: 1)); opening it whole")
                betweenStreams = true
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.placeBegins == begins, let request = self.lastRequest else { return }
                    self.placeDistrusted = true
                    self.load(request)
                }
                return
            }
        }
        #if os(iOS)
        moveClock(position: value)
        #endif
        let now = CACurrentMediaTime()
        let jumped = abs(value - lastPosition.value) > 1
        guard jumped || now - lastPosition.at >= 0.2 else { return }
        lastPosition = (value, now)
        deliver(.position(value))
    }

    private func endFile(_ end: mpv_event_end_file) {
        let error = end.error < 0 ? String(cString: mpv_error_string(end.error)) : nil
        let reachedPosition = lastPosition.value
        let reachedDuration = lastDuration
        lastPosition = (-1, 0)
        lastDuration = 0
        let wasOpen = fileIsOpen
        let hadFrame = sawFirstFrame
        fileIsOpen = false
        sawFirstFrame = false
        switch end.reason {
        case MPV_END_FILE_REASON_EOF:
            // mpv reports a connection lost mid-read as the end of the file,
            // once what it had buffered has played. A stream that stops well
            // short of its own length has not finished, and moving on from it
            // would mark it watched and start the next episode.
            if !loadedLive, loadedFromNetwork, hadFrame,
               StreamEnd.stoppedShort(at: reachedPosition, of: reachedDuration) {
                Self.log.notice("stream ended at \(reachedPosition, format: .fixed(precision: 1)) of \(reachedDuration, format: .fixed(precision: 1)); treating it as a lost connection")
                deliver(.failed(EngineFailure(
                    message: "The connection to the server dropped before the end of this stream.",
                    duringPlayback: true, isSessionLoss: true
                )))
            } else {
                deliver(.ended(.finished))
            }
        case MPV_END_FILE_REASON_ERROR where placeBeginsOnQueue > 0 && !hadFrame:
            // The cut playlist would not open. The stream is opened whole,
            // the way it always was, and this engine cuts no more.
            let begins = placeBeginsOnQueue
            Self.log.error("a stream cut to \(begins, format: .fixed(precision: 1)) would not open (\(error ?? "no reason given", privacy: .public)); opening it whole")
            betweenStreams = true
            placeUnchecked = false
            DispatchQueue.main.async { [weak self] in
                guard let self, self.placeBegins == begins, let request = self.lastRequest else { return }
                self.placeDistrusted = true
                self.load(request)
            }
        case MPV_END_FILE_REASON_ERROR:
            // A channel that fails to open is reopened as it always was on
            // the Apple TV, where there is no reading of the stream to
            // explain it; everything else says whether it had been playing.
            // "Loading failed" on a stream from the server is the connection,
            // not the media: mpv gives it when the playlist or a segment
            // can't be read — on a poor line, a TLS read cut off ("tls: Error
            // in the pull function"). Media it can't play is another error
            // (an unknown format, nothing to decode). Asked again, it opens.
            let lostConnection = loadedFromNetwork && !loadedLive
                && end.error == MPV_ERROR_LOADING_FAILED.rawValue
            deliver(.failed(EngineFailure(
                message: error, duringPlayback: loadedLive || (wasOpen && hadFrame), isSessionLoss: lostConnection
            )))
        default:
            // A `loadfile … replace` ends the file before it; that is not the
            // stream ending.
            deliver(.ended(.stopped))
        }
    }

    private func double(_ p: mpv_event_property) -> Double {
        guard let data = p.data else { return 0 }
        return data.assumingMemoryBound(to: Double.self).pointee
    }

    private func flag(_ p: mpv_event_property) -> Bool {
        guard let data = p.data else { return false }
        return data.assumingMemoryBound(to: Int32.self).pointee != 0
    }

    private func readTracks() -> [EngineTrack] {
        let count = getInt("track-list/count") ?? 0
        return (0..<count).compactMap { i in
            let base = "track-list/\(i)/"
            guard let id = getInt(base + "id"), let type = getString(base + "type") else { return nil }
            let kind: EngineTrack.Kind
            switch type {
            case "audio": kind = .audio
            case "video": kind = .video
            case "sub": kind = .subtitle
            default: return nil
            }
            return EngineTrack(
                id: id,
                kind: kind,
                title: getString(base + "title"),
                language: getString(base + "lang"),
                codec: getString(base + "codec"),
                isDefault: getFlag(base + "default"),
                isForced: getFlag(base + "forced"),
                isExternal: getFlag(base + "external"),
                isSelected: getFlag(base + "selected"),
                channels: getInt(base + "demux-channel-count"),
                // The stream's index inside the file — what ffprobe, and so
                // Jellyfin, numbers it by. Nil for an external track.
                fileIndex: getInt(base + "ff-index"),
                externalURL: getString(base + "external-filename")
            )
        }
    }

    private func readChapters() -> [EngineChapter] {
        let count = getInt("chapter-list/count") ?? 0
        return (0..<count).map { i in
            let base = "chapter-list/\(i)/"
            let title = getString(base + "title").flatMap { $0.isEmpty ? nil : $0 }
            return EngineChapter(id: i, start: getDouble(base + "time"), title: title ?? "Chapter \(i + 1)")
        }
    }

    private func deliver(_ event: EngineEvent) {
        if betweenStreams { return }
        continuation.yield(event)
    }
}

extension MPVEngine: PlaybackEngine {}

#endif
