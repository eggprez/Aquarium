//  A second mpv, behind the one playing.
//
//  mpv has one stream at a time and a `loadfile` cuts from it to the next:
//  the picture stands still, then goes to the spinner, for as long as the new
//  stream takes to open. For a change of quality the new stream is opened
//  here instead — a handle of its own, drawing into a layer of its own laid
//  over the engine's and kept clear — while the old one plays on. Once it
//  holds a frame at the place the change is to be made, and seconds past it,
//  `MPVEngine.handOver` starts it as the picture gets there, shows its layer
//  and takes its handle as the engine's own.
//
//  It has no sound of its own until then. mpv's audio output on tvOS and iOS
//  switches the app's audio session off as it closes (`ao_audiounit`'s
//  `uninit`), which stops every other output in the app: two real outputs
//  open at once would have the old one silence the new as it went. So this
//  one plays to `ao=null` and is given the real output once the old handle
//  is gone — see `MPVEngine.adopt`.
//
//  Events are drained on a queue of its own and only counted: whether the
//  file opened, how many times playback (re)started — a frame is on the
//  layer — and whether it failed. Everything else is read as a property by
//  the hand-over as it needs it.

#if canImport(Libmpv)

import Foundation
import Libmpv
import OSLog
import QuartzCore

final class MPVStandby: @unchecked Sendable {
    private(set) var handle: OpaquePointer?
    let layer: MPVMetalLayer

    private let queue = DispatchQueue(label: "aquarium.mpv.standby", qos: .userInitiated)
    /// On `queue`.
    private var closed = false
    private var usualUserAgent: String?
    private var restartCount = 0
    private var failure: String?
    private var over = false

    /// Main thread: the layer goes into `base`, clear, at its size.
    init?(over base: MPVMetalLayer, tuning: MPVEngine.Tuning) {
        let layer = MPVMetalLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsScale = base.contentsScale
        layer.frame = base.bounds
        layer.opacity = 0
        base.addSublayer(layer)
        if base.drawableSize.width > 1, base.drawableSize.height > 1 { layer.drawableSize = base.drawableSize }
        CATransaction.commit()
        self.layer = layer

        guard let h = MPVEngine.makeHandle(drawingInto: layer, tuning: tuning, extra: [("ao", "null")]) else {
            layer.removeFromSuperlayer()
            return nil
        }
        handle = h
        mpv_set_wakeup_callback(h, { context in
            guard let context else { return }
            let standby = Unmanaged<MPVStandby>.fromOpaque(context).takeUnretainedValue()
            standby.queue.async { standby.drain() }
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit { discard() }

    /// The playlist it was opened from, where that was one cut to the place
    /// (`PlaylistFromPlace`): the engine that takes the handle takes this
    /// too, and a standby that is not wanted removes it.
    private(set) var cut: PlaylistFromPlace.Cut?

    /// Open `request` paused at `seconds`, so its first frame is the one the
    /// change is made on. From `cut`, its playlist from that place on, where
    /// there is one: opened whole, the server starts the stream at the top
    /// of the film for mpv's first read and again at the place, and the
    /// hand-over waits out both (six seconds of the ten a climb to a 4K
    /// copy took to line up, 2026-12-31). Set as `MPVEngine.open` sets them.
    func open(_ request: EngineLoadRequest, at seconds: Double, cut: PlaylistFromPlace.Cut? = nil) {
        guard let handle else { return }
        if let old = self.cut, old.file != cut?.file { old.remove() }
        self.cut = cut
        MPVEngine.run(handle, ["change-list", "http-header-fields", "clr", ""])
        for (name, value) in request.headers.sorted(by: { $0.key < $1.key }) {
            MPVEngine.run(handle, ["change-list", "http-header-fields", "append", "\(name): \(value)"])
        }
        mpv_set_property_string(handle, "rebase-start-time", cut == nil ? "yes" : "no")
        MPVEngine.run(handle, ["change-list", "demuxer-lavf-o", "remove", "protocol_whitelist"])
        if usualUserAgent == nil { usualUserAgent = string("user-agent") }
        mpv_set_property_string(handle, "user-agent", cut != nil ? EncodePrimer.userAgent : usualUserAgent ?? "libmpv")
        if cut != nil {
            MPVEngine.run(handle, ["change-list", "demuxer-lavf-o", "append",
                                   "protocol_whitelist=file,crypto,data,http,https,tcp,tls,httpproxy"])
        }
        mpv_set_property_string(handle, "start", String(format: "%.3f", seconds))
        mpv_set_property_string(handle, "audio-channels", MPVEngine.audioChannels(stereoOnly: request.stereoOnly))
        setFlag("pause", true)
        var args = ["loadfile", cut?.file.path ?? request.url.absoluteString, "replace", "-1"]
        var perFile: [String] = []
        if let audio = request.audioTrack { perFile.append("aid=\(audio)") }
        if let subtitle = request.subtitleTrack { perFile.append("sid=\(subtitle)") }
        if !perFile.isEmpty { args.append(perFile.joined(separator: ",")) }
        MPVEngine.run(handle, args)
    }

    /// How many times a frame has been put up after an open or a seek.
    var restarts: Int { queue.sync { restartCount } }
    /// The stream failed or ended; nothing more will come of it.
    var failed: Bool { queue.sync { failure != nil || over } }
    var failureMessage: String? { queue.sync { failure } }

    func seek(to seconds: Double) {
        guard let handle else { return }
        MPVEngine.run(handle, ["seek", String(format: "%.3f", max(0, seconds)), "absolute+exact"])
    }

    func double(_ name: String) -> Double? {
        guard let handle else { return nil }
        var value = 0.0
        guard mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &value) >= 0, value.isFinite else { return nil }
        return value
    }

    func flag(_ name: String) -> Bool {
        guard let handle else { return false }
        var value: Int32 = 0
        mpv_get_property(handle, name, MPV_FORMAT_FLAG, &value)
        return value != 0
    }

    func string(_ name: String) -> String? {
        guard let handle, let raw = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(raw) }
        return String(cString: raw)
    }

    func setFlag(_ name: String, _ flag: Bool) {
        guard let handle else { return }
        var value: Int32 = flag ? 1 : 0
        mpv_set_property(handle, name, MPV_FORMAT_FLAG, &value)
    }

    func set(_ name: String, _ value: String) {
        guard let handle else { return }
        mpv_set_property_string(handle, name, value)
    }

    /// How far it can be moved without fetching anything again.
    var seekableEnd: Double? {
        guard let handle, let at = double("time-pos") else { return nil }
        return MPVCache.read(handle).seekableEnd(from: at)
    }

    /// Seconds the cache holds past the frame it stands on.
    var ahead: Double { double("demuxer-cache-duration") ?? 0 }
    /// The whole of what is left is in the cache, or the reader has stopped
    /// with its read-ahead full: more seconds are not coming.
    var hasAllItWillRead: Bool { string("demuxer-cache-idle") == "yes" }

    /// The cut playlist goes to the engine with the handle.
    func takeCut() -> PlaylistFromPlace.Cut? {
        defer { cut = nil }
        return cut
    }

    /// Stop listening and give the handle up to the engine, which owns it
    /// from here. The layer stays where it is: it is the engine's too.
    func release() -> OpaquePointer? {
        guard let h = handle else { return nil }
        mpv_set_wakeup_callback(h, nil, nil)
        queue.sync { closed = true }
        handle = nil
        return h
    }

    /// Not wanted after all: the layer comes out and the handle is destroyed,
    /// off the main thread — destroying one waits on its output and its
    /// network reads.
    func discard() {
        cut?.remove()
        cut = nil
        guard let h = release() else { return }
        let layer = self.layer
        if Thread.isMainThread {
            layer.removeFromSuperlayer()
        } else {
            DispatchQueue.main.async { layer.removeFromSuperlayer() }
        }
        DispatchQueue.global(qos: .utility).async {
            mpv_terminate_destroy(h)
            // Held until the handle that drew into it is gone.
            _ = layer
        }
    }

    private func drain() {
        while !closed, let handle {
            guard let event = mpv_wait_event(handle, 0)?.pointee else { return }
            switch event.event_id {
            case MPV_EVENT_NONE:
                return
            case MPV_EVENT_PLAYBACK_RESTART:
                restartCount += 1
            case MPV_EVENT_END_FILE:
                if let data = event.data {
                    let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    if end.reason == MPV_END_FILE_REASON_ERROR {
                        failure = String(cString: mpv_error_string(end.error))
                    } else {
                        over = true
                    }
                }
            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.data {
                    let message = data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                    let prefix = message.prefix.map { String(cString: $0) } ?? ""
                    let text = message.text.map { String(cString: $0) } ?? ""
                    MPVEngine.log.notice("[standby \(prefix, privacy: .public)] \(text.trimmingCharacters(in: .newlines), privacy: .public)")
                }
            case MPV_EVENT_SHUTDOWN:
                return
            default:
                break
            }
        }
    }
}

/// What a handle's packet cache holds, from `demuxer-cache-state`.
struct MPVCache {
    /// The stretches that can be sought in without a fetch. Each ends at
    /// the last keyframe read, which is short of the last packet by up to
    /// a segment: a seek to between the two is a seek on the network.
    var seekable: [ClosedRange<Double>] = []
    /// Bytes held ahead of the picture.
    var forwardBytes: Int64?

    /// The end of the stretch `position` is in.
    func seekableEnd(from position: Double) -> Double? {
        seekable.first { $0.lowerBound - 0.5 <= position && position <= $0.upperBound + 0.5 }?.upperBound
    }

    static func read(_ handle: OpaquePointer) -> MPVCache {
        var cache = MPVCache()
        var node = mpv_node()
        guard mpv_get_property(handle, "demuxer-cache-state", MPV_FORMAT_NODE, &node) >= 0 else { return cache }
        defer { mpv_free_node_contents(&node) }
        guard node.format == MPV_FORMAT_NODE_MAP, let map = node.u.list?.pointee else { return cache }
        for i in 0..<Int(map.num) {
            guard let key = map.keys?[i], let values = map.values else { continue }
            let value = values[i]
            switch String(cString: key) {
            case "fw-bytes":
                if value.format == MPV_FORMAT_INT64 { cache.forwardBytes = value.u.int64 }
            case "seekable-ranges":
                guard value.format == MPV_FORMAT_NODE_ARRAY, let ranges = value.u.list?.pointee else { continue }
                for r in 0..<Int(ranges.num) {
                    guard let entry = ranges.values?[r], entry.format == MPV_FORMAT_NODE_MAP,
                          let fields = entry.u.list?.pointee else { continue }
                    var start: Double?
                    var end: Double?
                    for f in 0..<Int(fields.num) {
                        guard let name = fields.keys?[f], let field = fields.values?[f],
                              field.format == MPV_FORMAT_DOUBLE else { continue }
                        switch String(cString: name) {
                        case "start": start = field.u.double_
                        case "end": end = field.u.double_
                        default: break
                        }
                    }
                    if let start, let end, end >= start { cache.seekable.append(start...end) }
                }
            default:
                break
            }
        }
        return cache
    }
}

#endif
