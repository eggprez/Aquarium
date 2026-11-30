//  Which engine plays a stream, and handing a stream from one engine to the
//  other. The choice itself is `EnginePolicy.choose`, a pure function with
//  tests; this file builds its request from the item, the options and the
//  preferences, and acts on the answer. Consulted when a stream is asked for
//  and again when the viewer changes something only the other engine can do:
//  the Picture tab on AVPlayer, an audio delay on an HLS stream, Picture in
//  Picture, AirPlay or Watch Together on mpv.
//
//  A hand-over is a reopen at the same position through the model's own
//  `play` path, with `engineOverride` carrying the viewer's wish through the
//  reopens of the title and dropped when the title changes.

import Foundation
import OSLog
#if os(iOS)
import AVFoundation
#endif

#if canImport(UIKit)
import UIKit
#endif

extension PlayerModel {
    /// Whether libmpv is in this build at all.
    static var mpvAvailable: Bool {
        #if canImport(Libmpv)
        true
        #else
        false
        #endif
    }

    var platform: EnginePolicy.Platform { .current }

    #if canImport(Libmpv)
    /// How much mpv reads ahead on this device.
    var mpvTuning: MPVEngine.Tuning {
        switch platform {
        case .iPhone, .iPad: .handheld
        case .mac, .appleTV: .plugged
        }
    }
    #endif

    // MARK: - Choosing

    /// The parts of the request that come from the preferences and the
    /// player's state rather than from the stream.
    private func baseRequest() -> EnginePolicy.Request {
        var request = EnginePolicy.Request(platform: platform, mpvAvailable: Self.mpvAvailable)
        request.preference = prefs.playbackEngine
        request.picture = prefs.picture
        request.framing = preferredFraming
        request.audioDelay = audioDelay
        request.decodesAV1 = EnginePolicy.decodesAV1InHardware
        #if !os(tvOS)
        // A Watch Together session is AVPlayer's for its length.
        if SharePlayCoordinator.shared.isActive { request.requiresApple = true }
        #endif
        switch engineOverride {
        case .apple: request.requiresApple = true
        case .mpv: request.preference = .mpv
        case nil: break
        }
        return request
    }

    /// The engine for a Jellyfin item, asked for with `options`.
    func chooseEngine(for item: BaseItem, options: StreamOptions) -> PlaybackEngineKind {
        var request = baseRequest()
        request.source = item.MediaSources?.first
        request.audioStreamIndex = options.audioStreamIndex
        request.subtitleStreamIndex = options.subtitleStreamIndex
        request.isLive = options.live
        request.isHLS = options.live || options.forceTranscode || options.forceFullEncode || options.maxBitrate != nil
        return EnginePolicy.choose(request)
    }

    /// The engine for an address with no Jellyfin server behind it: a
    /// playlist channel, or the debug URL.
    func chooseEngine(forExternal url: URL) -> PlaybackEngineKind {
        var request = baseRequest()
        request.isExternalFile = true
        request.fileContainer = EnginePolicy.fileContainer(of: url)
        request.isLive = true
        request.isHLS = request.fileContainer == "m3u8" || request.fileContainer == "m3u"
        return EnginePolicy.choose(request)
    }

    #if !os(tvOS)
    /// The engine for a download played from disk.
    func chooseEngine(forLocal record: DownloadRecord) -> PlaybackEngineKind {
        var request = baseRequest()
        request.isDownload = true
        // A file AVFoundation refused when it arrived — see
        // `DownloadRecord.needsMPV`. Kept on that understanding.
        if record.needsMPV == true { request.preference = .mpv }
        if record.hlsPath != nil {
            request.isHLS = true
        } else {
            request.fileContainer = EnginePolicy.fileContainer(of: URL(fileURLWithPath: record.fileName))
        }
        return EnginePolicy.choose(request)
    }
    #endif

    /// The server is sending the file's own picture in a new wrapper: a
    /// transcode by its name, but nothing is being re-encoded. The server says
    /// why it isn't sending the file in the stream's address; any reason to do
    /// with the picture means it is being encoded.
    var isRewrapping: Bool {
        Self.isRewrapping(transcoding: isTranscoding, bitrate: currentBitrate,
                          forceFullEncode: options.forceFullEncode, streamURL: source?.url)
    }

    nonisolated static func isRewrapping(transcoding: Bool, bitrate: Int?, forceFullEncode: Bool, streamURL: URL?) -> Bool {
        guard transcoding, bitrate == nil, !forceFullEncode, let url = streamURL,
              let reasons = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name.caseInsensitiveCompare("TranscodeReasons") == .orderedSame })?.value
        else { return false }
        let encoding = ["Video", "RefFrames", "Anamorphic", "Interlaced", "Subtitle", "ContainerBitrate"]
        return !reasons.split(separator: ",").contains { reason in encoding.contains { reason.hasPrefix($0) } }
    }

    /// How the stream is reaching the player, in the words the quality card
    /// and the Info panel share.
    var deliveryWords: String {
        Self.deliveryWords(transcoding: isTranscoding, bitrate: currentBitrate, rewrapping: isRewrapping)
    }

    nonisolated static func deliveryWords(transcoding: Bool, bitrate: Int?, rewrapping: Bool) -> String {
        guard transcoding else { return "Direct" }
        if rewrapping { return "Original, rewrapped" }
        return bitrate == nil ? "Original, transcoding" : "\(Quality.shortLabel(for: bitrate)), transcoding"
    }

    /// Which engine is playing, for the About row and the Info tab.
    var engineKind: PlaybackEngineKind? { isActive ? engine?.kind : nil }

    /// What Settings → About says the engine is: the one playing while
    /// something plays, the setting otherwise.
    var engineDescription: String {
        if let engineKind { return "\(engineKind.title), playing now" }
        #if os(tvOS)
        return "mpv"
        #else
        switch prefs.playbackEngine {
        case .automatic: return "Automatic: AVFoundation, mpv when a title needs it"
        case .apple: return "AVFoundation"
        case .mpv: return Self.mpvAvailable ? "mpv" : "AVFoundation (mpv is not in this build)"
        }
        #endif
    }

    // MARK: - Switching

    /// Whether the stream playing can be reopened on `kind`.
    func canSwitchEngine(to kind: PlaybackEngineKind) -> Bool {
        engineSwitchUnavailableReason(to: kind) == nil
    }

    /// Why it cannot, or nil when it can.
    func engineSwitchUnavailableReason(to kind: PlaybackEngineKind) -> String? {
        #if os(tvOS)
        return "The Apple TV plays through mpv alone."
        #else
        guard isActive else { return "Nothing is playing." }
        if errorMessage != nil { return "Once the stream is playing again." }
        if engine?.kind == kind { return nil }
        switch kind {
        case .mpv:
            if !Self.mpvAvailable { return "The mpv engine is not in this build." }
            if isLocal, let id = localRecordId, DownloadManager.shared.record(for: id)?.hlsPath != nil {
                return "A download saved as a stream plays through Apple's engine alone."
            }
            if SharePlayCoordinator.shared.isActive { return "Watch Together plays through Apple's engine for the length of the session." }
            if prefs.playbackEngine == .apple { return "Settings → Video → Playback engine is set to Apple." }
        case .apple:
            if prefs.playbackEngine == .mpv, engineOverride != .apple {
                return "Settings → Video → Playback engine is set to mpv."
            }
            // A file with nothing to remux it — a download, a bare address —
            // in a container AVFoundation won't open: handing it over would
            // only reach the error card. A server item is remuxed on the way.
            if let container = fileContainerWithNothingToRemux,
               !EnginePolicy.fileContainersAVFoundationOpens.contains(container) {
                return "Apple's engine can't open a .\(container) file on its own; Picture in Picture and AirPlay need a stream the server remuxes."
            }
        }
        return nil
        #endif
    }

    /// The container of what is playing when it is a file no server stands
    /// behind — a download, a playlist entry or debug URL that is a file —
    /// else nil.
    private var fileContainerWithNothingToRemux: String? {
        #if !os(tvOS)
        if isLocal, let id = localRecordId, let record = DownloadManager.shared.record(for: id) {
            return record.hlsPath != nil ? nil : EnginePolicy.fileContainer(of: URL(fileURLWithPath: record.fileName))
        }
        #endif
        if isExternal, let url = externalChannel?.streamURL {
            let container = EnginePolicy.fileContainer(of: url)
            return container == "m3u8" || container == "m3u" ? nil : container
        }
        return nil
    }

    /// Reopen whatever is playing on `kind` at the same position, and keep
    /// to `kind` for this title. The reopen is the model's own `play` path —
    /// the stream is asked for again with the other engine's profile, so a
    /// Matroska that was being remuxed for AVPlayer reaches mpv as the file.
    func switchEngine(to kind: PlaybackEngineKind, reason: String) async {
        guard isActive, engine?.kind != kind else { return }
        if let why = engineSwitchUnavailableReason(to: kind) {
            Self.log.notice("engine switch to \(kind.title, privacy: .public) for \(reason, privacy: .public) refused: \(why, privacy: .public)")
            return
        }
        Self.log.notice("switching to \(kind.title, privacy: .public) for \(reason, privacy: .public) at \(self.position, format: .fixed(precision: 1))")
        engineOverride = kind
        let resume = isLive ? 0 : position
        let wasPaused = isPaused
        #if !os(tvOS)
        if isLocal, let id = localRecordId, let record = DownloadManager.shared.record(for: id) {
            playLocal(record, keepShuffle: true, startAt: resume, paused: wasPaused)
            return
        }
        #endif
        if let channel = externalChannel {
            let wasLive = isLive
            playExternal(
                title: channel.title, subtitle: channel.subtitle, artworkURL: channel.artworkURL,
                streamURL: channel.streamURL, channel: channel.item, reopening: true,
                startAt: resume, paused: wasPaused)
            if !wasLive { isLive = false; options.live = false }
            return
        }
        guard let item else { return }
        var opts = options
        opts.startSeconds = isLive ? nil : resume
        let mine = generation &+ 1
        await play(item: item, options: opts, meta: StartMeta(inherited: true, quiet: true))
        // A paused title stays paused on the other engine.
        if wasPaused, generation == mine, isActive, errorMessage == nil { pause() }
    }

    // MARK: - Hand-over for Picture in Picture, AirPlay and Watch Together
    //
    // Never on the Apple TV, where `canSwitchEngine(to: .apple)` is false and
    // each of these is a no-op.

    /// Whether the Picture in Picture button has anything to do on mpv:
    /// hand the stream to AVPlayer, whose layer the system can lift out.
    var canHandOverForPictureInPicture: Bool {
        #if os(iOS) && canImport(Libmpv)
        // Drawn into the sample layer, the picture floats as it is.
        if mpvOutput == .sampleBuffer { return false }
        #endif
        return engine?.kind == .mpv && canSwitchEngine(to: .apple)
    }

    /// Reopen on AVPlayer and start Picture in Picture as soon as its layer
    /// is playing. When the picture comes back the stream returns to mpv.
    func handOverForPictureInPicture(_ pictureInPicture: PictureInPicture) {
        guard canHandOverForPictureInPicture else { return }
        returnsToMPV = true
        pictureInPicture.startWhenPossible()
        Task { await switchEngine(to: .apple, reason: "Picture in Picture") }
    }

    /// The AirPlay picker is opening: AirPlay video is AVPlayer's, so the
    /// stream is handed to it before a television can be chosen.
    func handOverForAirPlay() {
        guard engine?.kind == .mpv, canSwitchEngine(to: .apple) else { return }
        Task { await switchEngine(to: .apple, reason: "AirPlay") }
    }

    /// The player's AirPlay picker has opened or closed.
    func airPlayPicker(open: Bool) {
        airPlayPickerOpen = open
        // Before the hand-over, so the stream reopens on AVPlayer without
        // the offset rather than with it and then again without.
        refreshAirPlayHold()
        if open { handOverForAirPlay() }
    }

    /// Whether the saved audio offset has to be left out for AirPlay.
    ///
    /// AVPlayer shifts the sound by playing a composition, and a
    /// composition cannot be sent to a television: with an offset saved,
    /// AirPlay carried the sound and no picture. So while the picker is
    /// open or the sound is going to an AirPlay device the stream plays as
    /// it is, and the offset comes back when AirPlay is over. A speaker
    /// loses the offset too: nothing says which kind of device is about to
    /// be chosen.
    nonisolated static func airPlayHoldsDelay(pickerOpen: Bool, routeIsAirPlay: Bool) -> Bool {
        pickerOpen || routeIsAirPlay
    }

    /// Whether a change of that answer means opening the stream again: only
    /// on AVPlayer, with an offset saved, when the item is a composition
    /// that has to go or a file that can take one back.
    nonisolated static func airPlayHoldRebuilds(
        holds: Bool, isActive: Bool, onApple: Bool, delay: Double, composed: Bool, carriesDelay: Bool
    ) -> Bool {
        guard isActive, onApple, delay != 0 else { return false }
        return holds ? composed : carriesDelay
    }

    /// Called when the picker opens or closes, when the audio route changes
    /// and before a stream is opened.
    /// True when it opened the stream again.
    @discardableResult
    func refreshAirPlayHold(rebuilding: Bool = true) -> Bool {
        #if os(iOS)
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
        pictureMoved(toAirPlay: route)
        let holds = Self.airPlayHoldsDelay(pickerOpen: airPlayPickerOpen, routeIsAirPlay: route)
        guard holds != airPlayHoldsDelay else { return false }
        airPlayHoldsDelay = holds
        Self.log.notice("AirPlay \(holds ? "holds" : "releases") the audio offset")
        guard rebuilding, Self.airPlayHoldRebuilds(
            holds: holds, isActive: isActive, onApple: engine?.kind == .apple, delay: audioDelay,
            composed: audioDelayIsApplied, carriesDelay: streamCarriesDelay) else { return false }
        rebuildForAudioDelay()
        return true
        #else
        return false
        #endif
    }

    /// Watch Together is AVPlayer's; the stream goes there first — even with
    /// Settings set to mpv, which is otherwise what `switchEngine` refuses
    /// on (setting the override first is what it asks for).
    func prepareForSharePlay() async {
        // The Apple TV stays on mpv: its session asks instead (Core/SharePlay.swift).
        #if !os(tvOS)
        guard engine?.kind == .mpv else { return }
        engineOverride = .apple
        await switchEngine(to: .apple, reason: "Watch Together")
        #endif
    }

    /// Whether "Watch Together" is offered for what is playing: a server
    /// title (not a download, not live) that is on AVPlayer or can be handed
    /// to it. The mpv setting doesn't take it away (`prepareForSharePlay`).
    /// On the Apple TV the session follows mpv, so any server title will do.
    var canWatchTogether: Bool {
        guard canSyncPlay else { return false }
        #if os(tvOS)
        return true
        #else
        // A download is left for the server's stream first (`streamForGroup`).
        if isLocal { return true }
        if engine?.capabilities.contains(.sharePlay) == true { return true }
        return engine?.kind == .mpv && fileContainerWithNothingToRemux == nil
        #endif
    }

    /// Whether what is playing can be put on for a SyncPlay group: a title
    /// everyone can open from the server, on either engine.
    var canSyncPlay: Bool {
        guard item != nil || isLocal, !isLive, !isExternal, errorMessage == nil else { return false }
        // A download can be left for the server's stream (`streamForGroup`),
        // while there is a server to leave it for.
        return !isLocal || !JellyfinClient.shared.isOffline
    }

    /// Picture in Picture ended on a stream that was handed over for it: back
    /// to mpv, which is what the title was on.
    func pictureInPictureEnded() {
        #if os(iOS)
        pictureInPictureHoldsPicture = false
        #endif
        guard returnsToMPV else { return }
        returnsToMPV = false
        guard isActive, engine?.kind == .apple else { return }
        engineOverride = nil
        Task { await switchEngine(to: .mpv, reason: "Picture in Picture ended") }
    }

    // MARK: - The picture

    /// Fit, Fill, a zoom or an aspect override, from Settings.
    var preferredFraming: Framing {
        if prefs.aspectOverride > 0 { return .aspect(prefs.aspectOverride) }
        if abs(prefs.pictureZoom - 1) > 0.001 { return .zoom(prefs.pictureZoom) }
        return prefs.fillScreen ? .fill : .fit
    }

    /// Brightness, contrast, saturation and gamma, from Settings, applied
    /// live. On an engine without them, `switchingIfNeeded` reopens on mpv
    /// when any is off neutral.
    func applyPicture(switchingIfNeeded: Bool = false) {
        engine?.picture = prefs.picture
        #if os(iOS) && canImport(Libmpv)
        applyMPVOutput()
        #endif
        guard switchingIfNeeded, isActive, engine?.capabilities.contains(.pictureAdjust) == false,
              prefs.pictureIsAdjusted, canSwitchEngine(to: .mpv) else { return }
        Task { await switchEngine(to: .mpv, reason: "picture adjusted") }
    }

    #if os(iOS) && canImport(Libmpv)
    /// Which layer mpv draws into on an iPhone or iPad. The sample layer,
    /// which Picture in Picture can lift out, unless the picture needs one
    /// of gpu-next's shaders: an adjustment, a zoom or an aspect override, or
    /// Dolby Vision profile 5. Changed on the running stream. Left alone
    /// while the picture is floating, which only the sample layer can do.
    func applyMPVOutput() {
        guard let mpvEngine, !pictureInPictureHoldsPicture else { return }
        let needsShaders: Bool
        switch preferredFraming {
        case .zoom, .aspect: needsShaders = true
        case .fit, .fill: needsShaders = prefs.pictureIsAdjusted || mpvEngine.requiresMetal
        }
        mpvEngine.setOutput(needsShaders ? .metal : .sampleBuffer)
        if mpvOutput != mpvEngine.output { mpvOutput = mpvEngine.output }
    }
    #endif

    // MARK: - Night mode

    /// Dynamic range compression on the sound, from Settings, on an engine
    /// that has it. Apple's engine has no such filter and is left alone: the
    /// row that sets this says so rather than switching the engine, since a
    /// quieter film is not worth a reopen.
    func applyNightMode() {
        guard let engine, engine.capabilities.contains(.nightMode) else { return }
        if engine.nightMode != prefs.nightMode {
            Self.log.info("night mode \(self.prefs.nightMode ? "on" : "off", privacy: .public)")
        }
        engine.nightMode = prefs.nightMode
    }

    /// Why the Night mode row cannot act on what is playing, or nil.
    var nightModeUnavailableReason: String? {
        guard let engine else { return "Once the stream has opened." }
        if engine.capabilities.contains(.nightMode) { return engine.nightModeUnavailableReason }
        if !isActive || isOpening { return "Once the stream has opened." }
        return (engine.nightModeUnavailableReason ?? "Night mode needs the mpv engine.")
            + " Switch from the Picture tab's sliders or Settings → Video → Playback engine."
    }

    // MARK: - Power

    /// How much of mpv's rendering budget to spend, from Settings and the
    /// device's state: on a battery, in Low Power Mode, or running hot.
    func refreshPowerProfile() {
        guard let engine else { return }
        let power = devicePower
        let profile = EnginePolicy.powerProfile(
            platform: platform, saver: prefs.batterySaver, onBattery: power.onBattery,
            lowPower: power.lowPower, thermal: power.thermal)
        if engine.powerProfile != profile {
            Self.log.info("render profile: \(profile == .battery ? "battery" : "quality", privacy: .public)")
        }
        engine.powerProfile = profile
    }

    // MARK: - The decoder

    /// mpv said which decoder it is using. Software decode on a phone is a
    /// hand-warmer, and the server can send something the hardware takes: the
    /// stream is reopened on AVPlayer with the server transcoding.
    func onDecoder(_ name: String) {
        guard engine?.kind == .mpv, name == "no", !softwareDecodeHandled else { return }
        softwareDecodeHandled = true
        #if os(iOS)
        guard let item, !isExternal, !isLocal else {
            Self.log.notice("mpv is decoding in software and there is no server to ask for a transcode")
            return
        }
        guard canSwitchEngine(to: .apple) else { return }
        Self.log.notice("mpv is decoding \(self.title, privacy: .public) in software on this device; reopening on AVPlayer with the server transcoding")
        engineOverride = .apple
        var opts = options
        opts.forceTranscode = true
        opts.startSeconds = isLive ? nil : position
        Task { await play(item: item, options: opts, meta: StartMeta(inherited: true, quiet: true, recovering: true)) }
        #else
        Self.log.notice("mpv is decoding in software")
        #endif
    }
}
