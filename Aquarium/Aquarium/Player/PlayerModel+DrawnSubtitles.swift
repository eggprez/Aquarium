//  PlayerModel+DrawnSubtitles.swift
//  Aquarium
//
//  Text subtitles on Apple's player, drawn by the app.
//
//  AVPlayer takes no subtitle file: a subtitle reached it as a track of the
//  stream, which meant asking the server for an HLS stream carrying it. That
//  had two faults. Jellyfin maps the WebVTT it serves beside the stream ten
//  seconds on (`X-TIMESTAMP-MAP=MPEGTS:900000`) while its fMP4 segments start
//  at zero, so every line came up ten seconds late — on every HEVC title,
//  and on any whose sound MPEG-TS can't carry, since only TS segments start
//  where the cues expect (measured on the QA server, 2026-11-29). And every
//  pick of a subtitle was a new stream, which could meet a quality or sound
//  change half-way and lose to it.
//
//  So a text subtitle of the server's is fetched as a file — the server
//  hands any text track over as SubRip, embedded ones included — and its
//  lines are drawn over the picture off the player's own clock, by the view
//  that already did this for a download's subtitle files
//  (`SubtitleFileOverlay`). The stream is left playing and is asked for
//  with no subtitle in it, so nothing about the stream changing touches the
//  subtitle, and the subtitle changing reopens nothing.
//
//  Not drawn here: picture subtitles and ASS, which the server paints in or
//  mpv renders; a track inside a file being played as it is, which the
//  player times off the file itself; a live channel; and anything while the
//  picture is on an AirPlay screen, where the app can draw nothing — there
//  the subtitle goes back into the stream.

import Foundation
import OSLog

/// A subtitle of a server title read into lines: which title and which of its
/// tracks, so it is shown over that title and no other.
struct DrawnSubtitle: Equatable, Sendable {
    var itemId: String
    var index: Int
    /// `nil` while the file is on its way.
    var cues: [SubtitleCue]?
}

extension PlayerModel {
    // MARK: The rule

    /// Whether this subtitle of a server title is one the app draws.
    nonisolated static func appDraws(
        _ stream: MediaStream, engine: PlaybackEngineKind, live: Bool, onAirPlay: Bool
    ) -> Bool {
        guard engine == .apple, !live, !onAirPlay, stream.Index != nil, !stream.isImageSubtitle else { return false }
        return !["ass", "ssa"].contains(stream.Codec?.lowercased() ?? "")
    }

    /// What to ask the server for when the viewer's subtitle is `asked`:
    /// none (-1) for one the app draws, so the stream comes without it and
    /// without one of the server's own choosing; `asked` itself otherwise.
    nonisolated static func subtitleForStream(
        _ asked: Int?, in source: MediaSource?, engine: PlaybackEngineKind, live: Bool, onAirPlay: Bool,
        refused: Set<Int> = []
    ) -> Int? {
        guard let asked, asked >= 0, !refused.contains(asked),
              let stream = source?.subtitleStreams.first(where: { $0.Index == asked }),
              appDraws(stream, engine: engine, live: live, onAirPlay: onAirPlay)
        else { return asked }
        return -1
    }

    func subtitleForStream(
        _ asked: Int?, item: BaseItem, sourceId: String?, engine kind: PlaybackEngineKind, live: Bool
    ) -> Int? {
        let prefix = "\(item.Id)|"
        let refused = Set(undrawableSubtitles.compactMap { $0.hasPrefix(prefix) ? Int($0.dropFirst(prefix.count)) : nil })
        return Self.subtitleForStream(
            asked, in: Self.version(of: item, sourceId), engine: kind, live: live,
            onAirPlay: pictureIsOnAirPlay, refused: refused)
    }

    /// Whether the app would draw this subtitle over what is playing now.
    func appWillDraw(_ stream: MediaStream) -> Bool {
        guard !isLocal, !isExternal, let item, let index = stream.Index,
              !undrawableSubtitles.contains("\(item.Id)|\(index)"),
              Self.appDraws(stream, engine: engine?.kind ?? .platformDefault, live: isLive, onAirPlay: pictureIsOnAirPlay)
        else { return false }
        // A track inside a file played as it is is the player's own: timed
        // off the file, and it follows the picture into Picture in Picture.
        return isTranscoding || engineTrack(for: stream, kind: .subtitle) == nil
    }

    // MARK: What is on

    /// The subtitle being drawn over the title that is playing, if one is.
    var currentDrawnSubtitle: DrawnSubtitle? {
        guard let drawn = drawnSubtitle, !isLocal, !isExternal, drawn.itemId == item?.Id,
              engine?.kind == .apple else { return nil }
        return drawn
    }

    /// Whether the app has lines of its own to draw over the picture.
    var drawsSubtitlesItself: Bool {
        if currentDrawnSubtitle != nil { return true }
        #if !os(tvOS)
        if overlaidSidecar != nil { return true }
        #endif
        return false
    }

    /// The moment the lines are picked for. The engine's own clock: the
    /// model's position moves twice a second, and a subtitle that late is a
    /// subtitle out of step.
    var subtitleClock: Double { engine?.clock ?? position }

    /// The lines on screen now.
    func appDrawnSubtitleText() -> String? {
        guard !isOpening else { return nil }
        if let drawn = currentDrawnSubtitle {
            return drawn.cues.flatMap { SubtitleCues.text(in: $0, at: subtitleClock) }
        }
        #if !os(tvOS)
        return overlaidSubtitleText()
        #else
        return nil
        #endif
    }

    // MARK: Putting one on

    /// Draw this subtitle: the engine's own switched off, the file fetched
    /// unless it is the one already up. `remember` for a pick, not for the
    /// player's own choice as a stream opens.
    func drawSubtitle(_ stream: MediaStream, remember: Bool) {
        guard let item, let index = stream.Index else { return }
        engine?.selectSubtitle(trackID: nil)
        setSelectedSubtitleTrack(nil)
        #if !os(tvOS)
        sidecarOverlay = nil
        #endif
        if options.subtitleStreamIndex != index {
            options.subtitleStreamIndex = index
            // No new stream to announce it, and a paused player sends no
            // progress: tell the server now.
            Task { await reportNow() }
        }
        if remember { rememberTrackChoice(subtitleLanguage: stream.Language ?? "und") }
        if let drawn = drawnSubtitle, drawn.itemId == item.Id, drawn.index == index { return }

        drawnSubtitleFetch?.cancel()
        drawnSubtitle = DrawnSubtitle(itemId: item.Id, index: index, cues: nil)
        let itemId = item.Id
        let sourceId = source.map(\.mediaSourceId).flatMap { $0.isEmpty ? nil : $0 } ?? itemId
        let path = JellyfinClient.subtitlePath(itemId: itemId, mediaSourceId: sourceId, index: index, format: "srt")
        Self.log.info("drawing subtitle \(index): fetching its file")
        drawnSubtitleFetch = Task { [weak self] in
            var cues: [SubtitleCue] = []
            // Twice: the first ask of a track inside a large file has the
            // server pull it out, which can outlast one request.
            for _ in 0..<2 where cues.isEmpty {
                if let data = try? await JellyfinClient.shared.request(path, countsForOffline: false, timeout: 60) {
                    cues = SubtitleCues.read(data, isASS: false)
                }
                if Task.isCancelled { return }
            }
            guard let self, let drawn = self.drawnSubtitle, drawn.itemId == itemId, drawn.index == index else { return }
            if cues.isEmpty {
                self.subtitleFileRefused(itemId: itemId, index: index)
            } else {
                self.drawnSubtitle?.cues = cues
                Self.log.info("drawing subtitle \(index): \(cues.count) lines")
            }
        }
    }

    func endDrawnSubtitle() {
        drawnSubtitleFetch?.cancel()
        drawnSubtitleFetch = nil
        drawnSubtitle = nil
    }

    /// The server gave no file that could be read (closed captions inside
    /// the picture, a codec it can't convert): that track is the stream's
    /// from here on, as every subtitle used to be.
    private func subtitleFileRefused(itemId: String, index: Int) {
        undrawableSubtitles.insert("\(itemId)|\(index)")
        endDrawnSubtitle()
        Self.log.notice("subtitle \(index) has no file that could be read; asking for it in the stream")
        moveSubtitleIntoStream(itemId: itemId, index: index)
    }

    /// Ask for the stream again with this subtitle in it, in turn with any
    /// other change under way.
    private func moveSubtitleIntoStream(itemId: String, index: Int) {
        queueChange("subtitle \(index) by stream") { player in
            guard player.isActive, player.item?.Id == itemId, player.options.subtitleStreamIndex == index,
                  player.currentDrawnSubtitle == nil else { return }
            player.startReopen(audio: player.audioRequest, subtitle: index, forSubtitleTheServerMustRender: true)
        }
    }

    /// The picture went to an AirPlay screen or came back. Going, a subtitle
    /// the app was drawing is put into the stream, the only way it reaches
    /// that screen.
    func pictureMoved(toAirPlay onAirPlay: Bool) {
        guard onAirPlay != pictureIsOnAirPlay else { return }
        pictureIsOnAirPlay = onAirPlay
        guard onAirPlay, let drawn = currentDrawnSubtitle else { return }
        endDrawnSubtitle()
        moveSubtitleIntoStream(itemId: drawn.itemId, index: drawn.index)
    }
}
