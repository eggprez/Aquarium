//  Tracks, subtitles and the audio offset: which of a file's tracks to ask
//  for, the menus built from the server's list and the engine's, choosing one,
//  remembering the choice for the series, and moving the sound against the
//  picture.
//
//  One shape on every platform and either engine: the menus are built on
//  `PlayerTrack` lists made from the engine's own `EngineTrack` list, indexed
//  by the engine's track id, and a server stream is lined up with an engine
//  track by `EngineTrack.fileIndex`, which the engine fills in — mpv from the
//  file's own numbering, AVPlayer from the hints the model hands it. A
//  sidecar subtitle the server lists is matched by the URL it was added from
//  on an engine that takes external subtitles, and fetched when chosen.

import Foundation
import OSLog

extension PlayerModel {
    // MARK: - What to ask the server for

    /// Which of the file's tracks to ask for, from the file's own list. See
    /// `TrackPreference.preferredStreams`.
    /// The subtitle "forced only" picks from the menu as it stands, for the
    /// pickers that change the preference mid-play.
    var forcedOnlySubtitle: TrackOption? {
        let audio = audioOptions.first { $0.id == selectedAudioOption }
        return TrackPreference.forcedPick(
            subtitleOptions, audioLanguage: audio?.language, language: \.language, isForced: \.isForced
        )
    }

    func preferredStreams(in source: MediaSource, seriesId: String?) -> (audio: Int?, subtitle: Int?) {
        TrackPreference.preferredStreams(
            in: source,
            saved: seriesId.flatMap { prefs.trackChoice(seriesId: $0) },
            settings: TrackPreference.Settings(
                audioLanguage: prefs.audioLanguage,
                subtitleLanguage: prefs.subtitleLanguage,
                forcedSubtitlesOnly: prefs.forcedSubtitlesOnly))
    }

    /// What the server said this file contains, when there is a server and
    /// the file is its.
    var serverStreams: MediaSource? {
        guard !isLocal, !isExternal else { return nil }
        return source?.mediaSource
    }

    // MARK: - Appearance

    /// Size and background from Settings, applied live so a slider dragged in
    /// Settings can be judged against the picture.
    func refreshSubtitleStyling() {
        engine?.subtitleStyle = SubtitleStyle(
            size: prefs.subtitleSize, background: prefs.subtitleBackground, raised: subtitlesRaised)
    }

    /// Fit or Fill, from Settings.
    func applyFraming() {
        var framing = preferredFraming
        #if os(iOS)
        // mpv's Picture in Picture window is the sample layer itself. Filled,
        // the system gave it the screen's shape rather than the film's: a
        // portrait window with a slice of the picture at the top. The window
        // always shows the whole frame, as AVPlayer's does.
        if pictureInPictureHoldsPicture, engine?.kind == .mpv, framing == .fill { framing = .fit }
        #endif
        engine?.framing = framing
        #if os(iOS) && canImport(Libmpv)
        applyMPVOutput()
        #endif
    }

    /// Lift subtitles clear of the bar while it is up, and put them back at
    /// the foot of the picture when it goes.
    func raiseSubtitles(_ raised: Bool) {
        guard raised != subtitlesRaised else { return }
        subtitlesRaised = raised
        refreshSubtitleStyling()
    }

    // MARK: - The offsets the menus offer

    /// In milliseconds: fifty at a time either side of zero. Positive means
    /// the sound plays later than the picture.
    static let audioDelays: [Int] = Array(stride(from: -500, through: 500, by: 50))
    /// The furthest the Sync tab goes either way on an engine that moves
    /// the sound live; a rebuilt stream is kept to half of it.
    static let audioDelayReach = 1000

    static func audioDelayName(_ milliseconds: Int) -> String {
        if milliseconds == 0 { return "In step" }
        return milliseconds < 0 ? "Sound \(-milliseconds) ms earlier" : "Sound \(milliseconds) ms later"
    }

    static func audioDelayShortName(_ milliseconds: Int) -> String {
        if milliseconds == 0 { return "in step" }
        return milliseconds < 0 ? "\(-milliseconds) ms earlier" : "\(milliseconds) ms later"
    }

    var audioDelayMilliseconds: Int { Int((audioDelay * 1000).rounded()) }

    // MARK: - Remembering a choice for the series

    func rememberTrackChoice(
        audioLanguage: String? = nil, subtitleLanguage: String? = nil, subtitleOff: Bool = false
    ) {
        guard let seriesId = item?.SeriesId else { return }
        var choice = prefs.trackChoice(seriesId: seriesId) ?? .init(audio: nil, sub: nil)
        if let audioLanguage { choice.audio = audioLanguage }
        if let subtitleLanguage { choice.sub = subtitleLanguage }
        if subtitleOff { choice.sub = "off" }
        prefs.setTrackChoice(choice, seriesId: seriesId)
    }
}

// MARK: - The engine's list

extension PlayerModel {
    func onTracks(_ list: [EngineTrack]) {
        // A file the server says has no sound has no tracks to offer, though
        // the transcode Auto plays carries one: AVPlayer lists it as
        // "Unknown" (2026-12-16).
        let list = Self.silentFile(source?.mediaSource) ? list.filter { $0.kind != .audio } : list
        setAudioTracks(list.filter { $0.kind == .audio }.map {
            PlayerTrack(id: $0.id, label: $0.title ?? $0.label, language: $0.language, isForced: false)
        })
        setSubtitleTracks(list.filter { $0.kind == .subtitle }.map {
            PlayerTrack(id: $0.id, label: $0.title ?? $0.label, language: $0.language, isForced: $0.isForced)
        })
        setSelectedAudioTrack(list.first { $0.kind == .audio && $0.isSelected }?.id)
        setSelectedSubtitleTrack(list.first { $0.kind == .subtitle && $0.isSelected }?.id)
        // The first list of a file is the engine's own choice, and the only
        // one worth overriding rather than recording. mpv lists the video
        // track first and the rest a moment later; wait for a sound track.
        if !tracksApplied, list.contains(where: { $0.kind == .audio || $0.kind == .video }) {
            tracksApplied = true
            applyPreferredTracks()
        }
    }

    /// Whether the server's record of the file lists streams and none of
    /// them is sound. Nothing known is not silence.
    nonisolated static func silentFile(_ source: MediaSource?) -> Bool {
        guard let streams = source?.MediaStreams, !streams.isEmpty else { return false }
        return !streams.contains { $0.type == "Audio" }
    }

    func onChapters(_ list: [EngineChapter]) {
        // An engine with nothing to say doesn't clear the server's list.
        guard !list.isEmpty else { return }
        setChapters(list.map { Chapter(id: $0.id, start: $0.start, title: $0.title) })
    }

    /// The chapter containing `seconds`, for the scrubber's readout.
    func chapterName(at seconds: Double) -> String? {
        var found: String?
        for c in chapters {
            if c.start > seconds { break }
            found = c.title
        }
        return found
    }

    func selectAudioTrack(_ index: Int) {
        guard audioTracks.contains(where: { $0.id == index }) else { return }
        if audioDelayIsApplied {
            // The composition carries one audio track; another means building
            // it again around that one.
            guard selectedAudioTrack != index else { return }
            setSelectedAudioTrack(index)
            rememberTrackChoiceFromSelection()
            rebuildForAudioDelay()
            return
        }
        engine?.selectAudio(trackID: index)
        setSelectedAudioTrack(index)
        rememberTrackChoiceFromSelection()
    }

    /// `nil` turns subtitles off.
    func selectSubtitleTrack(_ index: Int?) {
        if let index, !subtitleTracks.contains(where: { $0.id == index }) { return }
        endDrawnSubtitle()
        #if !os(tvOS)
        sidecarOverlay = nil
        #endif
        if audioDelayIsApplied {
            guard selectedSubtitleTrack != index else { return }
            setSelectedSubtitleTrack(index)
            rememberTrackChoiceFromSelection()
            rebuildForAudioDelay()
            return
        }
        engine?.selectSubtitle(trackID: index)
        setSelectedSubtitleTrack(index)
        rememberTrackChoiceFromSelection()
    }

    /// Put on the tracks this stream was opened for, then whatever the
    /// series or Settings prefer where the stream has them.
    private func applyPreferredTracks() {
        if applyChosenTracks() { return }
        if applyWantedTracks() { return }
        #if !os(tvOS)
        if isLocal {
            applyPreferredLocalTracks()
            return
        }
        #endif

        if let seriesId = item?.SeriesId, let saved = prefs.trackChoice(seriesId: seriesId) {
            if let wantAudio = saved.audio,
               let match = audioTracks.first(where: { Languages.matches(preference: wantAudio, tag: $0.language) }) {
                selectAudioTrack(match.id)
            }
            if saved.sub == "off" {
                selectSubtitleTrack(nil)
                return
            } else if let wantSub = saved.sub,
                      let match = subtitleTracks.first(where: { Languages.matches(preference: wantSub, tag: $0.language) }) {
                selectSubtitleTrack(match.id)
                return
            }
        }

        if !prefs.audioLanguage.isEmpty,
           let match = audioTracks.first(where: { Languages.matches(preference: prefs.audioLanguage, tag: $0.language) }) {
            selectAudioTrack(match.id)
        }

        switch prefs.subtitleLanguage {
        case "":
            break
        case "off":
            selectSubtitleTrack(nil)
        case TrackPreference.forcedOnly:
            let audio = selectedAudioTrack.flatMap { id in audioTracks.first { $0.id == id } }
            let pick = TrackPreference.forcedPick(
                subtitleTracks, audioLanguage: audio?.language, language: \.language, isForced: \.isForced
            )
            selectSubtitleTrack(pick?.id)
        case let wanted:
            let audioMatches = selectedAudioTrack
                .flatMap { id in audioTracks.first { $0.id == id } }
                .map { Languages.matches(preference: prefs.audioLanguage, tag: $0.language) } ?? false
            let candidates = subtitleTracks.filter { Languages.matches(preference: wanted, tag: $0.language) }
            if prefs.forcedSubtitlesOnly, audioMatches {
                if let forced = candidates.first(where: { $0.isForced }) {
                    selectSubtitleTrack(forced.id)
                } else {
                    selectSubtitleTrack(nil)
                }
            } else if let first = candidates.first(where: { !$0.isForced }) ?? candidates.first {
                selectSubtitleTrack(first.id)
            }
        }
    }

    /// The tracks the stream was asked for, in the server's numbering — the
    /// ones `preferredStreams` resolved from the saved choice and Settings —
    /// put on where the stream carries them. Lifted from the Apple TV model.
    /// True when the stream had something to say about it.
    private func applyWantedTracks() -> Bool {
        guard let engine, let streams = serverStreams else { return false }
        var applied = false
        let audioIndex = wantedTracks.audio ?? streams.DefaultAudioStreamIndex
        if let index = audioIndex, let stream = streams.audioStreams.first(where: { $0.Index == index }),
           let id = engineTrack(for: stream, kind: .audio) {
            if id != selectedAudioTrack { engine.selectAudio(trackID: id) }
            setSelectedAudioTrack(id)
            applied = true
        }
        let subtitleIndex = wantedTracks.subtitle
            ?? streams.DefaultSubtitleStreamIndex.flatMap { $0 >= 0 ? $0 : nil }
        guard let subtitleIndex else { return applied }
        guard subtitleIndex >= 0 else {
            if selectedSubtitleTrack != nil { engine.selectSubtitle(trackID: nil) }
            setSelectedSubtitleTrack(nil)
            endDrawnSubtitle()
            return true
        }
        if drawnSubtitle?.index != subtitleIndex { endDrawnSubtitle() }
        guard let stream = streams.subtitleStreams.first(where: { $0.Index == subtitleIndex }) else { return applied }
        if appWillDraw(stream) {
            drawSubtitle(stream, remember: false)
            return true
        }
        if let id = engineTrack(for: stream, kind: .subtitle) {
            if id != selectedSubtitleTrack { engine.selectSubtitle(trackID: id) }
            setSelectedSubtitleTrack(id)
            return true
        }
        if stream.isSidecar, addExternalSubtitle(stream) { return true }
        return applied
    }

    /// Record what is selected now against the series.
    private func rememberTrackChoiceFromSelection() {
        guard let seriesId = item?.SeriesId else { return }
        let audio = selectedAudioTrack.flatMap { id in audioTracks.first { $0.id == id }?.language }
        let sub: String? = {
            if let id = selectedSubtitleTrack, let track = subtitleTracks.first(where: { $0.id == id }) {
                return track.language ?? "und"
            }
            if let drawn = currentDrawnSubtitle,
               let option = subtitleOptions.first(where: { $0.serverIndex == drawn.index }) {
                return option.language ?? "und"
            }
            // A subtitle the server painted into the picture is no track
            // here, but it is the choice to remember.
            if let burned = burnedInSubtitle,
               let option = subtitleOptions.first(where: { $0.serverIndex == burned }) {
                return option.language ?? "und"
            }
            return "off"
        }()
        prefs.setTrackChoice(.init(audio: audio, sub: sub), seriesId: seriesId)
    }

    // MARK: The menus

    /// Whether the engine's `fileIndex` is the file's own numbering for this
    /// stream. mpv reads it off whatever it opens, so on a transcode it
    /// numbers the server's HLS rendition, not the file; AVPlayer takes it
    /// from the hints the model hands it, which are the file's whichever
    /// stream is playing.
    private var fileIndexIsTheFiles: Bool {
        !isTranscoding || engine?.kind == .apple
    }

    /// The engine's id for the server's track, when it is in the stream:
    /// embedded ones by their index in the file, sidecars by the URL they
    /// were added from.
    func engineTrack(for stream: MediaStream, kind: EngineTrack.Kind) -> Int? {
        if kind == .subtitle, stream.isSidecar {
            // The one on screen if the file went in more than once, else the
            // latest. Picked on and off quickly, the same file could be added
            // twice; the first copy was taken as the track, mpv showed the
            // second, and the menu ticked nothing over a subtitle on the
            // screen (stress run, 2026-11-29).
            if let url = externalSubtitleURL(for: stream)?.absoluteString,
               let id = Self.addedSubtitle(in: tracks, url: url) {
                return id
            }
            // AVPlayer takes no file by URL: a sidecar reaches it in the HLS
            // manifest, the server having been asked to put it there, as a
            // track like any other, lined up by name. Without this the track
            // was in the stream and never switched on — the stream reopened
            // for the subtitle and showed nothing.
            guard engine?.kind == .apple, let index = stream.Index else { return nil }
            return tracks.first { $0.kind == .subtitle && !$0.isExternal && $0.fileIndex == index }?.id
        }
        guard fileIndexIsTheFiles, let index = stream.Index else { return nil }
        return tracks.first { $0.kind == kind && !$0.isExternal && $0.fileIndex == index }?.id
    }

    /// The engine's track for a subtitle file added by `url`: the one
    /// showing if the file went in more than once, else the latest.
    nonisolated static func addedSubtitle(in tracks: [EngineTrack], url: String) -> Int? {
        let added = tracks.filter { $0.kind == .subtitle && $0.isExternal && $0.externalURL == url }
        return (added.first(where: \.isSelected) ?? added.last)?.id
    }

    var audioOptions: [TrackOption] {
        #if !os(tvOS)
        if isLocal { return localAudioOptions }
        #endif
        guard let streams = serverStreams?.audioStreams, !streams.isEmpty else {
            return audioTracks.map {
                TrackOption(serverIndex: nil, avIndex: $0.id, label: $0.label, language: $0.language, isForced: false)
            }
        }
        return streams.map { stream in
            TrackOption(
                serverIndex: stream.Index, avIndex: engineTrack(for: stream, kind: .audio),
                label: stream.menuLabel, language: stream.Language, isForced: false)
        }
    }

    var subtitleOptions: [TrackOption] {
        #if !os(tvOS)
        if isLocal { return localSubtitleOptions }
        #endif
        guard let streams = serverStreams?.subtitleStreams, !streams.isEmpty else {
            return subtitleTracks.map {
                TrackOption(serverIndex: nil, avIndex: $0.id, label: $0.label, language: $0.language, isForced: $0.isForced)
            }
        }
        let takesFiles = engine?.capabilities.contains(.externalSubtitles) == true
        return streams.map { stream in
            TrackOption(
                serverIndex: stream.Index,
                avIndex: engineTrack(for: stream, kind: .subtitle),
                label: MediaStream.subtitleName(stream.menuLabel), language: stream.Language, isForced: stream.isForced,
                addedAsFile: stream.isSidecar && takesFiles, drawnByApp: appWillDraw(stream))
        }
    }

    /// The one line a Subtitles card shows under its rows when some pick asks
    /// the server for a new stream. Said once: on every row it made the card
    /// very tall, and it said "Drawn by the server" of tracks that weren't.
    /// Not on a download, where picking one asks before it streams.
    nonisolated static func subtitleReopenNote(_ options: [TrackOption], isLocal: Bool) -> String? {
        guard !isLocal, options.contains(where: \.reopensStream) else { return nil }
        return "Some of these reopen the stream at this spot."
    }

    /// What an Audio menu says under a track that isn't in what is playing.
    func audioDetail(for option: TrackOption) -> String? {
        guard option.needsNewStream else { return nil }
        // Online, a download's missing tracks are rows like any other: the
        // question asked on picking one says what it takes.
        if isLocal { return JellyfinClient.shared.isOffline ? "Not in the download: needs a connection" : nil }
        return "Reopens the stream with this track"
    }

    var selectedAudioOption: TrackOption.ID? {
        let choices = audioOptions
        if let av = selectedAudioTrack, let match = choices.first(where: { $0.avIndex == av }) {
            return match.id
        }
        let asked = options.audioStreamIndex ?? serverStreams?.DefaultAudioStreamIndex
        if let asked, let match = choices.first(where: { $0.serverIndex == asked }) { return match.id }
        return choices.first?.id
    }

    var selectedSubtitleOption: TrackOption.ID? {
        let choices = subtitleOptions
        if let index = currentDrawnSubtitle?.index, let match = choices.first(where: { $0.serverIndex == index }) {
            return match.id
        }
        #if !os(tvOS)
        if let index = overlaidSidecar?.index, let match = choices.first(where: { $0.serverIndex == index }) {
            return match.id
        }
        #endif
        if let av = selectedSubtitleTrack, let match = choices.first(where: { $0.avIndex == av }) {
            return match.id
        }
        if let burned = burnedInSubtitle, let match = choices.first(where: { $0.serverIndex == burned }) {
            return match.id
        }
        return nil
    }

    /// The subtitle the server painted into the picture, if it did: one was
    /// asked for and no selectable track came back for it.
    private var burnedInSubtitle: Int? {
        guard let asked = options.subtitleStreamIndex, asked >= 0 else { return nil }
        // One the app draws is in no stream, and painted into none either.
        if let stream = serverStreams?.subtitleStreams.first(where: { $0.Index == asked }), appWillDraw(stream) {
            return nil
        }
        guard !subtitleOptions.contains(where: { $0.serverIndex == asked && $0.avIndex != nil }) else { return nil }
        return asked
    }

    /// Pick a sound track, in turn with any other change under way — see
    /// `PlayerModel+ChangeQueue`.
    func selectAudio(_ option: TrackOption) {
        queuedAudio = option.id
        let title = item?.Id
        queueChange("audio \(option.label)") { player in
            // Picked for a title that has since given way to another.
            if player.item?.Id == title { player.applyAudio(option) }
            if player.queuedAudio == option.id { player.queuedAudio = nil }
        }
    }

    /// What the sound menu ticks: the pick waiting its turn, else what plays.
    var shownAudioOption: TrackOption.ID? { queuedAudio ?? selectedAudioOption }

    /// What the subtitle menu ticks: the pick waiting its turn, else what
    /// is on.
    var shownSubtitleOption: TrackOption.ID? {
        if case .some(let queued) = queuedSubtitle { return queued }
        return selectedSubtitleOption
    }

    /// The pick itself, now: for what is already running a change, and for
    /// the player's own choices while a stream opens.
    func applyAudio(_ option: TrackOption) {
        guard option.id != selectedAudioOption else { return }
        if let av = option.avIndex {
            selectAudioTrack(av)
            // So the progress reports carry the track that is playing.
            if let index = option.serverIndex { options.audioStreamIndex = index }
            return
        }
        guard let index = option.serverIndex else { return }
        #if !os(tvOS)
        // A download has no server to ask and doesn't carry this track. It
        // is the server's stream or nothing, and that is asked first: it
        // needs a connection the download didn't.
        if isLocal {
            streamSwitchRequest = .audio(option)
            return
        }
        #endif
        startReopen(audio: index, subtitle: subtitleRequest)
    }

    /// Pick a subtitle, or none, in turn with any other change under way —
    /// see `PlayerModel+ChangeQueue`.
    func selectSubtitles(_ option: TrackOption?) {
        let id = option?.id
        queuedSubtitle = .some(id)
        let title = item?.Id
        queueChange("subtitle \(option?.label ?? "off")") { player in
            if player.item?.Id == title { player.applySubtitles(option) }
            if case .some(let queued) = player.queuedSubtitle, queued == id { player.queuedSubtitle = nil }
        }
    }

    /// The pick itself, now — see `applyAudio`.
    func applySubtitles(_ option: TrackOption?) {
        guard option?.id != selectedSubtitleOption else { return }
        guard let option else {
            if burnedInSubtitle != nil {
                startReopen(audio: audioRequest, subtitle: -1)
            } else {
                selectSubtitleTrack(nil)
                if options.subtitleStreamIndex != nil {
                    options.subtitleStreamIndex = -1
                    // No new stream to announce it, and a paused player
                    // sends no progress: tell the server now.
                    Task { await reportNow() }
                }
            }
            return
        }
        // A text subtitle on Apple's player is drawn by the app, the stream
        // left as it is — see `PlayerModel+DrawnSubtitles`.
        if let index = option.serverIndex,
           let stream = serverStreams?.subtitleStreams.first(where: { $0.Index == index }), appWillDraw(stream) {
            if burnedInSubtitle != nil {
                // The one before is painted into this picture: a stream
                // without it first, and the lines over that.
                startReopen(audio: audioRequest, subtitle: index)
            } else {
                drawSubtitle(stream, remember: true)
            }
            return
        }
        if let av = option.avIndex {
            selectSubtitleTrack(av)
            if let index = option.serverIndex, index != options.subtitleStreamIndex {
                options.subtitleStreamIndex = index
                Task { await reportNow() }
            }
            return
        }
        guard let index = option.serverIndex else { return }
        #if !os(tvOS)
        // A download has no server to ask; its subtitles are the files saved
        // beside it — or, for one only the server can draw, its stream.
        if isLocal {
            if option.streamOnly {
                streamSwitchRequest = .subtitle(option)
            } else if let entry = localSidecars.first(where: { $0.index == index }) {
                loadSidecar(entry)
            }
            return
        }
        #endif
        // A sidecar file the engine can take is fetched and shown, with no
        // new stream.
        if let stream = serverStreams?.subtitleStreams.first(where: { $0.Index == index }), stream.isSidecar,
           addExternalSubtitle(stream) {
            options.subtitleStreamIndex = index
            rememberTrackChoice(subtitleLanguage: option.language ?? "und")
            return
        }
        startReopen(audio: audioRequest, subtitle: index, forSubtitleTheServerMustRender: true)
    }

    var audioRequest: Int? {
        if let av = selectedAudioTrack, let match = audioOptions.first(where: { $0.avIndex == av }) {
            return match.serverIndex
        }
        return options.audioStreamIndex
    }

    private var subtitleRequest: Int? {
        if let drawn = currentDrawnSubtitle { return drawn.index }
        if let av = selectedSubtitleTrack, let match = subtitleOptions.first(where: { $0.avIndex == av }) {
            return match.serverIndex
        }
        if let burned = burnedInSubtitle { return burned }
        return options.subtitleStreamIndex == nil ? nil : -1
    }

    /// `reopen`, marked as under way at once: a change that waits for the
    /// stream to settle sees it before the task has run — see
    /// `PlayerModel+ChangeQueue`.
    func startReopen(audio: Int?, subtitle: Int?, forSubtitleTheServerMustRender: Bool = false) {
        // Lines the app was drawing for another subtitle go now, not when
        // the new stream is up.
        if let subtitle, drawnSubtitle?.index != subtitle { endDrawnSubtitle() }
        pendingTrackChoice = (audio: audio, subtitle: subtitle)
        Task { await reopen(audio: audio, subtitle: subtitle, forSubtitleTheServerMustRender: forSubtitleTheServerMustRender) }
    }

    /// Ask for this stream again, carrying different tracks.
    private func reopen(audio: Int?, subtitle: Int?, forSubtitleTheServerMustRender: Bool = false) async {
        guard let item, isActive, !isLocal, !isExternal else {
            pendingTrackChoice = nil
            return
        }
        var opts = options
        opts.audioStreamIndex = audio
        opts.subtitleStreamIndex = subtitle
        if forSubtitleTheServerMustRender, !opts.forceTranscode {
            opts.forceTranscode = true
            transcodingForSubtitle = true
        } else if transcodingForSubtitle, let subtitle,
                  subtitle < 0 || serverStreams?.subtitleStreams.first(where: { $0.Index == subtitle }).map(appWillDraw) == true {
            // Off, or one the app draws: nothing for the server to render
            // any more, so the direct play is handed back.
            opts.forceTranscode = false
            transcodingForSubtitle = false
        }
        opts.startSeconds = isLive ? nil : position
        pendingTrackChoice = (audio: audio, subtitle: subtitle)
        await play(item: item, options: opts, meta: StartMeta(inherited: true, quiet: true, forTracks: true))
    }

    /// Put the just-chosen tracks back on the stream that was opened for them.
    private func applyChosenTracks() -> Bool {
        guard let wanted = pendingTrackChoice else { return false }
        pendingTrackChoice = nil
        guard wanted.audio != nil || wanted.subtitle != nil else { return false }
        if let audio = wanted.audio,
           let match = audioOptions.first(where: { $0.serverIndex == audio }), let av = match.avIndex {
            selectAudioTrack(av)
        }
        guard let subtitle = wanted.subtitle else { return true }
        if drawnSubtitle?.index != subtitle { endDrawnSubtitle() }
        if subtitle < 0 {
            selectSubtitleTrack(nil)
        } else if let stream = serverStreams?.subtitleStreams.first(where: { $0.Index == subtitle }),
                  appWillDraw(stream) {
            drawSubtitle(stream, remember: true)
        } else if let match = subtitleOptions.first(where: { $0.serverIndex == subtitle }), let av = match.avIndex {
            selectSubtitleTrack(av)
        } else if let stream = serverStreams?.subtitleStreams.first(where: { $0.Index == subtitle }),
                  stream.isSidecar, addExternalSubtitle(stream) {
            // Not in the stream and not painted into it either: the server
            // hands it over as a file of its own, which is how a track inside
            // the original reaches mpv once the picture is being transcoded.
            // Without this the reopen came back with no subtitle at all under
            // a menu that had it ticked.
            rememberTrackChoice(subtitleLanguage: stream.Language ?? "und")
        } else {
            rememberTrackChoiceFromSelection()
        }
        return true
    }

    // MARK: Sidecar subtitles

    /// Where the server serves one of its sidecar subtitle files from, when
    /// it is the server this session is signed in to.
    private func externalSubtitleURL(for stream: MediaStream) -> URL? {
        guard let path = stream.DeliveryUrl, !path.isEmpty, let server = prefs.session?.server else { return nil }
        if path.hasPrefix("http"), let url = URL(string: path), client.isSessionOrigin(url) { return url }
        guard path.hasPrefix("/"), let url = URL(string: server + path), client.isSessionOrigin(url) else { return nil }
        return url
    }

    /// Show a sidecar subtitle on an engine that takes one: selected if it
    /// is already in, fetched and added if not. False when the engine
    /// cannot, or the file has no address.
    @discardableResult
    private func addExternalSubtitle(_ stream: MediaStream) -> Bool {
        guard let engine, engine.capabilities.contains(.externalSubtitles) else { return false }
        if let id = engineTrack(for: stream, kind: .subtitle) {
            engine.selectSubtitle(trackID: id)
            setSelectedSubtitleTrack(id)
            return true
        }
        guard let url = externalSubtitleURL(for: stream) else { return false }
        engine.addExternalSubtitle(url: url, language: stream.Language, title: stream.menuLabel)
        return true
    }

    // MARK: A download's subtitle files

    #if !os(tvOS)
    /// The disk read behind `localSidecars`, kept until the index changes:
    /// the menus are rebuilt on every draw.
    @MainActor private static var sidecarCache: (key: String, entries: [DownloadSubtitles.Entry])?

    /// The download's folder, while one is playing.
    private var localFolder: URL? {
        guard isLocal, let id = localRecordId else { return nil }
        return DownloadManager.folderPath(for: id)
    }

    /// The subtitle files saved beside the download that is playing (see
    /// `DownloadSubtitles`).
    var localSidecars: [DownloadSubtitles.Entry] {
        guard let folder = localFolder else { return [] }
        let indexPath = folder.appendingPathComponent(DownloadSubtitles.indexName).path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: indexPath)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let key = "\(indexPath)|\(stamp)"
        if let cached = Self.sidecarCache, cached.key == key { return cached.entries }
        let entries = DownloadSubtitles.local(in: folder)
        Self.sidecarCache = (key, entries)
        return entries
    }

    // MARK: A download's other soundtracks

    /// The disk read behind `localAudioList`, kept until the list changes.
    @MainActor private static var audioListCache: (key: String, index: DownloadAudioList.Index?)?

    /// What soundtracks the title playing from a download has on the server
    /// (see `DownloadAudioList`).
    private var localAudioList: DownloadAudioList.Index? {
        guard let folder = localFolder else { return nil }
        let path = folder.appendingPathComponent(DownloadAudioList.indexName).path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let key = "\(path)|\(stamp)"
        if let cached = Self.audioListCache, cached.key == key { return cached.index }
        let index = DownloadAudioList.index(in: folder)
        Self.audioListCache = (key, index)
        return index
    }

    /// The download's own soundtracks, then the ones it left on the server,
    /// which can be had only by streaming. A stream download's one track is
    /// nameless inside the package, so it takes the name the server gave it.
    private var localAudioOptions: [TrackOption] {
        var out = audioTracks.map {
            TrackOption(serverIndex: nil, avIndex: $0.id, label: $0.label, language: $0.language, isForced: false)
        }
        guard let list = localAudioList else { return out }
        if out.count == 1, let main = list.main {
            out[0].label = main.title
            out[0].language = main.language ?? out[0].language
        }
        for track in list.others {
            out.append(TrackOption(
                serverIndex: track.index, avIndex: nil, label: track.title, language: track.language, isForced: false))
        }
        return out
    }

    /// The answer was yes: leave the download for the server's stream of the
    /// same title, with that soundtrack, from the same moment.
    func confirmStreamSwitch(_ request: StreamSwitch) async {
        streamSwitchRequest = nil
        await runChange("leave the download") { await $0.applyStreamSwitch(request) }
    }

    /// The switch itself — in turn, from `confirmStreamSwitch`.
    private func applyStreamSwitch(_ request: StreamSwitch) async {
        switch request {
        case .quality(let bitrate):
            // A quality somebody picked is kept, as it is on a stream; left
            // on Auto, the stream would be traded straight back.
            // Not over Auto while sharing: the pick is for the sharing.
            if canConvertVideo, !sharingHoldsQuality {
                prefs.adaptiveQuality = false
                prefs.defaultBitrate = bitrate
            }
            await switchQuality(to: bitrate)
        case .audio(let option):
            await streamForTrack(audio: option.serverIndex, subtitle: nil)
        case .subtitle(let option):
            await streamForTrack(audio: nil, subtitle: option.serverIndex)
        }
    }

    private func streamForTrack(audio: Int?, subtitle: Int?) async {
        guard isLocal, let id = localRecordId, audio != nil || subtitle != nil else { return }
        let resume = position
        guard let streamed = try? await JellyfinClient.shared.item(id) else {
            AppModel.shared.toast("The server can't be reached, so the download plays on", tone: .error)
            return
        }
        guard isLocal, localRecordId == id else { return }
        var opts = StreamOptions()
        opts.audioStreamIndex = audio
        opts.subtitleStreamIndex = subtitle
        opts.startSeconds = resume
        opts.mediaSourceId = Self.versionDownloaded(id, in: streamed)
        await play(item: streamed, options: opts, meta: StartMeta(forTracks: true, leavingDownloadForTrack: true))
    }

    /// The subtitle file the app is drawing over the download that is
    /// playing, if it is.
    var overlaidSidecar: SidecarOverlay? {
        guard isLocal, let overlay = sidecarOverlay, overlay.recordId == localRecordId else { return nil }
        return overlay
    }

    /// The lines of that file on screen now. Read off the engine's own
    /// clock: the model's position moves twice a second, and a subtitle that
    /// late is a subtitle out of step.
    func overlaidSubtitleText() -> String? {
        guard let overlay = overlaidSidecar, !isOpening else { return nil }
        return SubtitleCues.text(in: overlay.cues, at: engine?.clock ?? position)
    }

    /// Draw one of the download's subtitle files over the picture. False
    /// when the file has no lines that can be read.
    private func overlaySidecar(_ entry: DownloadSubtitles.Entry, at url: URL, recordId: String) -> Bool {
        let cues = SubtitleCues.load(url)
        guard !cues.isEmpty else {
            Self.log.notice("subtitle file \(entry.fileName, privacy: .public) has no lines that could be read")
            return false
        }
        if selectedSubtitleTrack != nil { engine?.selectSubtitle(trackID: nil) }
        setSelectedSubtitleTrack(nil)
        sidecarOverlay = SidecarOverlay(recordId: recordId, index: entry.index, cues: cues)
        Self.log.info("drawing subtitle file \(entry.fileName, privacy: .public): \(cues.count) lines")
        return true
    }

    /// The engine's id for a subtitle file once it has been added. mpv lists
    /// it under the URL it was given, which ends in the file's name.
    private func engineTrack(forSidecar entry: DownloadSubtitles.Entry) -> Int? {
        tracks.first {
            $0.kind == .subtitle && $0.isExternal && ($0.externalURL?.hasSuffix(entry.fileName) ?? false)
        }?.id
    }

    /// The download's own subtitle tracks, then the files beside it. A file
    /// is left out where it is a copy of a track already in the file, which
    /// is what an embedded subtitle of a file download is: matched by the
    /// file's numbering where the engine reads it, by language where it
    /// doesn't. A file the engine has taken in is listed once, as the file,
    /// keeping its id whether or not it has been loaded yet.
    private var localSubtitleOptions: [TrackOption] {
        let sidecars = localSidecars
        let loaded = Set(sidecars.compactMap { engineTrack(forSidecar: $0) })
        let inFile = tracks.filter { $0.kind == .subtitle && !loaded.contains($0.id) }
        let fileNumbered = inFile.contains { !$0.isExternal && $0.fileIndex != nil }
        var out = subtitleTracks.filter { !loaded.contains($0.id) }.map {
            TrackOption(serverIndex: nil, avIndex: $0.id, label: $0.label, language: $0.language, isForced: $0.isForced)
        }
        for entry in sidecars {
            if !entry.isExternal, inFile.contains(where: { track in
                guard !track.isExternal else { return false }
                if fileNumbered { return track.fileIndex == entry.index }
                return Languages.matches(preference: entry.language ?? "", tag: track.language)
                    && track.isForced == entry.isForced
            }) { continue }
            out.append(TrackOption(
                serverIndex: entry.index, avIndex: engineTrack(forSidecar: entry),
                label: MediaStream.subtitleName(entry.title), language: entry.language, isForced: entry.isForced))
        }
        // Then the ones with no file to save: picture subtitles, which only
        // the server can draw, into a stream. Listed while there is a server
        // to ask, and not where the download's own file already holds them.
        if !JellyfinClient.shared.isOffline, let sources = fullItem?.MediaSources {
            let saved = localAudioList?.mediaSourceId
            let source = sources.first { $0.Id == saved } ?? sources.first
            for stream in source?.subtitleStreams ?? [] where stream.isImageSubtitle {
                guard let index = stream.Index, !out.contains(where: { $0.serverIndex == index }),
                      !inFile.contains(where: { !$0.isExternal && $0.fileIndex == index }) else { continue }
                out.append(TrackOption(
                    serverIndex: index, avIndex: nil, label: stream.menuLabel, language: stream.Language,
                    isForced: stream.isForced, streamOnly: true))
            }
        }
        return out
    }

    /// A subtitle file chosen on an engine that can't take one, carried
    /// across the reopen on mpv by the download it was chosen for.
    @MainActor private static var pendingSidecar: (recordId: String, index: Int)?

    /// Show one of the download's subtitle files. mpv adds it. AVPlayer has
    /// no way to take a file in, so there the app reads the file and draws
    /// its lines over the picture itself (`SubtitleFileOverlay`) — the only
    /// way at all for a download saved as a stream, which mpv can't open,
    /// and it was being handed to mpv regardless, which is the "unrecognized
    /// file format" a subtitle on a download used to end in. The one file
    /// still worth a reopen on mpv is an ASS one beside a file mpv can play,
    /// for the styling a plain drawing of the words would lose. False when
    /// there is no way to show it here.
    @discardableResult
    private func loadSidecar(_ entry: DownloadSubtitles.Entry) -> Bool {
        guard let engine, let folder = localFolder, let recordId = localRecordId else { return false }
        if let id = engineTrack(forSidecar: entry) {
            sidecarOverlay = nil
            engine.selectSubtitle(trackID: id)
            setSelectedSubtitleTrack(id)
            return true
        }
        let url = folder.appendingPathComponent(entry.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if engine.capabilities.contains(.externalSubtitles) {
            sidecarOverlay = nil
            engine.addExternalSubtitle(url: url, language: entry.language, title: entry.title)
            return true
        }
        let styled = ["ass", "ssa"].contains(url.pathExtension.lowercased())
        let worthMPV = styled && !Self.pickingAutomatically && canSwitchEngine(to: .mpv)
        if !worthMPV, overlaySidecar(entry, at: url, recordId: recordId) { return true }
        // Only for a file someone picked from the menu. Done for a Settings
        // preference, every episode opened twice, and a hand-over to Apple's
        // player for picture in picture or AirPlay re-applied it and went
        // straight back.
        guard !Self.pickingAutomatically else {
            Self.log.notice("subtitle file \(entry.fileName, privacy: .public) needs mpv; not switching for a preference")
            return false
        }
        guard canSwitchEngine(to: .mpv) else {
            Self.log.notice("subtitle file \(entry.fileName, privacy: .public) needs mpv: \(self.engineSwitchUnavailableReason(to: .mpv) ?? "", privacy: .public)")
            return false
        }
        Self.pendingSidecar = (recordId, entry.index)
        Task { await switchEngine(to: .mpv, reason: "a downloaded subtitle file") }
        return true
    }

    /// `applyPreferredTracks` for a download, which has no server to have
    /// asked: the saved choice for the series, then Settings, over the
    /// download's own tracks and the subtitle files beside it, the file's
    /// tracks first since they need nothing loaded.
    /// Set while `applyPreferredLocalTracks` picks, so a pick it makes never
    /// changes the engine. See `loadSidecar`.
    @MainActor private static var pickingAutomatically = false

    private func applyPreferredLocalTracks() {
        Self.pickingAutomatically = true
        defer { Self.pickingAutomatically = false }
        let recordId = localRecordId
        let seriesId = recordId.flatMap { DownloadManager.shared.record(for: $0)?.seriesId }
        let saved = seriesId.flatMap { prefs.trackChoice(seriesId: $0) }

        for want in [saved?.audio, prefs.audioLanguage] {
            guard let want, !want.isEmpty,
                  let match = audioTracks.first(where: { Languages.matches(preference: want, tag: $0.language) })
            else { continue }
            if match.id != selectedAudioTrack { selectAudioTrack(match.id) }
            break
        }

        let choices = localSubtitleOptions
        if let pending = Self.pendingSidecar, pending.recordId == recordId {
            Self.pendingSidecar = nil
            if let option = choices.first(where: { $0.serverIndex == pending.index }) {
                applySubtitles(option)
                return
            }
        }

        // A file already being drawn over this download was chosen for it,
        // and this is the same download reopened: a hand-over for Picture in
        // Picture, or played again.
        if overlaidSidecar != nil { return }

        let audioMatches = selectedAudioTrack
            .flatMap { id in audioTracks.first { $0.id == id } }
            .map { Languages.matches(preference: prefs.audioLanguage, tag: $0.language) } ?? false
        for (want, fromSettings) in [(saved?.sub, false), (prefs.subtitleLanguage, true)] {
            guard let want, !want.isEmpty else { continue }
            if want == "off" {
                selectSubtitleTrack(nil)
                return
            }
            if want == TrackPreference.forcedOnly {
                let audio = selectedAudioTrack.flatMap { id in audioTracks.first { $0.id == id } }
                if let pick = TrackPreference.forcedPick(
                    choices, audioLanguage: audio?.language, language: \.language, isForced: \.isForced
                ) {
                    applySubtitles(pick)
                } else {
                    selectSubtitleTrack(nil)
                }
                return
            }
            let candidates = choices.filter { Languages.matches(preference: want, tag: $0.language) }
            if fromSettings, prefs.forcedSubtitlesOnly, audioMatches {
                if let forced = candidates.first(where: \.isForced) {
                    applySubtitles(forced)
                } else {
                    selectSubtitleTrack(nil)
                }
                return
            }
            if let pick = candidates.first(where: { !$0.isForced }) ?? candidates.first {
                applySubtitles(pick)
                return
            }
        }

        // Neither says: what the file would show. The engine has already
        // put on a track the file marks as default; a file beside it is put
        // on where the server would have sent that one.
        guard selectedSubtitleTrack == nil, let folder = localFolder,
              let index = DownloadSubtitles.index(in: folder)?.defaultIndex, index >= 0,
              let option = choices.first(where: { $0.serverIndex == index })
        else { return }
        applySubtitles(option)
    }
    #endif

    // MARK: The audio offset

    /// The offset in force, from Settings: one for everything on an iPhone,
    /// iPad or Mac; on the Apple TV one per frame rate of what is playing,
    /// because a television's HDMI chain converts a 24 fps film differently
    /// from a 60 fps show — see `delayRate`.
    var audioDelay: Double {
        #if os(tvOS)
        prefs.audioDelay(forRate: delayRate.fps)
        #else
        prefs.audioDelay
        #endif
    }

    var appliedAudioDelay: Double { airPlayHoldsDelay ? 0 : audioDelay }
    var appliedAudioDelayMilliseconds: Int { Int((appliedAudioDelay * 1000).rounded()) }

    /// What the Sync tab says the offset it is moving is for, where there is
    /// one offset per frame rate; nil where there is one for everything.
    var audioDelayScope: String? {
        #if os(tvOS)
        var parts = ["\(delayRate.name) delay"]
        if let rate = videoFrameRate { parts.append(Self.frameRateName(rate)) }
        return parts.joined(separator: " · ")
        #else
        return nil
        #endif
    }

    /// Whether the stream being set up is one an offset can be built into: a
    /// file, which the engine will hand over whole. Everything HLS is refused.
    var streamCarriesDelay: Bool {
        if engine?.capabilities.contains(.audioDelayOnAnyStream) == true { return true }
        guard !isExternal, !isLive else { return false }
        if isLocal { return true }
        guard let source else { return false }
        return !source.isTranscode
    }

    /// How far the Sync tab reaches either way on this engine.
    var audioDelayReach: Int {
        engine?.capabilities.contains(.audioDelayOnAnyStream) == true ? Self.audioDelayReach : Self.audioDelayReach / 2
    }

    func setAudioDelay(milliseconds: Int) {
        guard isActive else { return }
        let seconds = Double(min(max(milliseconds, -audioDelayReach), audioDelayReach)) / 1000
        guard abs(seconds - audioDelay) > 0.0005 else { return }
        // Kept for when AirPlay is over; nothing to rebuild meanwhile.
        if airPlayHoldsDelay {
            storeAudioDelay(seconds)
            return
        }
        if !streamCarriesDelay {
            // An HLS stream on AVPlayer: the offset reaches it only through
            // mpv, which moves the sound on anything. Reopened there.
            guard canSwitchEngine(to: .mpv) else { return }
            storeAudioDelay(seconds)
            Task { await switchEngine(to: .mpv, reason: "audio delay on an HLS stream") }
            return
        }
        storeAudioDelay(seconds)
        if engine?.capabilities.contains(.audioDelayOnAnyStream) == true {
            engine?.audioDelay = seconds
        } else {
            rebuildForAudioDelay()
        }
    }

    private func storeAudioDelay(_ seconds: Double) {
        #if os(tvOS)
        prefs.setAudioDelay(seconds, forRate: delayRate.fps)
        #else
        prefs.audioDelay = seconds
        #endif
    }

    /// Whether the Sync tab can be used at all on this stream: directly, or
    /// by handing the stream to mpv first.
    var canDelayAudioBySwitching: Bool {
        isActive && !isOpening && !streamCarriesDelay && canSwitchEngine(to: .mpv)
    }

    /// Open the current stream again at whatever offset now applies, holding
    /// the position and whether it was paused.
    func rebuildForAudioDelay() {
        guard resolvingGeneration != generation, let url = currentStreamURL, let engine else { return }
        isBuffering = true
        generation &+= 1
        engine.audioDelay = appliedAudioDelay
        var request = EngineLoadRequest(
            url: url, headers: isLocal ? [:] : client.authHeaders(for: url),
            startAt: position, paused: isPaused, live: isLive)
        request.hints = serverStreams.map { hints(for: $0) } ?? []
        request.audioTrack = selectedAudioTrack
        request.subtitleTrack = selectedSubtitleTrack
        request.stereoOnly = prefs.stereoDownmix
        engine.load(request)
    }

    func hints(for source: MediaSource) -> [EngineTrackHint] {
        source.streams.compactMap { stream in
            guard let index = stream.Index, let type = stream.type else { return nil }
            let kind: EngineTrack.Kind
            switch type {
            case "Audio": kind = .audio
            case "Subtitle": kind = .subtitle
            default: return nil
            }
            return EngineTrackHint(
                fileIndex: index, kind: kind, title: stream.DisplayTitle, language: stream.Language,
                isForced: stream.isForced, isExternal: stream.IsExternal ?? false, isImage: stream.isImageSubtitle)
        }
    }

    // MARK: The audio offset, per frame rate

    /// A frame rate the app keeps a delay for on the Apple TV: any rate,
    /// rounded to a whole number. Five are presets with a sync clip in
    /// Settings; any other is learned the first time the Sync tab is used
    /// over a video at it.
    struct DelayRate: Hashable, Comparable, Identifiable {
        let fps: Int

        init(frameRate: Double?) {
            fps = frameRate.map { $0 > 0 ? Int($0.rounded()) : 60 } ?? 60
        }

        init(fps: Int) { self.fps = fps }

        static let presets = [24, 25, 30, 50, 60].map(DelayRate.init(fps:))

        var id: Int { fps }
        var name: String { "\(fps) fps" }
        var resource: String { "SyncTest-\(fps)" }

        var clipRate: Double {
            switch fps {
            case 24: 24000.0 / 1001
            case 30: 30000.0 / 1001
            default: Double(fps)
            }
        }

        static func < (a: DelayRate, b: DelayRate) -> Bool { a.fps < b.fps }
    }

    var videoFrameRate: Double? {
        if let video = source?.mediaSource.streams.first(where: { $0.type == "Video" }),
           let rate = video.RealFrameRate ?? video.AverageFrameRate, rate > 0 {
            return rate
        }
        if let syncTest { return syncTest.clipRate }
        return frameRate
    }

    var delayRate: DelayRate { DelayRate(frameRate: videoFrameRate) }

    #if DEBUG
    var debugEngineAudioDelay: Double { engine?.audioDelay ?? .nan }
    var debugAVSync: String {
        #if canImport(Libmpv)
        (engine as? MPVEngine)?.get("avsync") ?? "none"
        #else
        "none"
        #endif
    }
    #endif
}

private extension MediaStream {
    /// A subtitle file beside the video rather than a track inside it.
    var isSidecar: Bool { IsExternal == true || DeliveryMethod == "External" }
}
