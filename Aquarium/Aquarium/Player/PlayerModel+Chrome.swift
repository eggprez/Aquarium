//  What the shared chrome asks of the model, on every platform: the channel
//  being watched and the lineup around it, which tabs a stream has something
//  to show in, why a tab's controls are quiet, and the chapter marks for the
//  timeline.

import Foundation

extension PlayerModel {
    // MARK: - Live

    var currentChannel: BaseItem? {
        guard isLive else { return nil }
        return externalChannel?.item ?? item
    }

    var channelLineup: [BaseItem] { LiveTVStore.shared.channels }

    /// The episode on screen, when that is what is playing: the chrome sets
    /// its show, its name and which one it is apart — see `TitleRole`.
    var playingEpisode: BaseItem? {
        guard !isLive, let item, item.isEpisode else { return nil }
        return item
    }

    /// Whether there is a channel either side of this one to step to: the
    /// television's up and down clicks, the buttons beside play elsewhere.
    var canStepChannel: Bool {
        guard let current = currentChannel else { return false }
        let lineup = channelLineup
        return lineup.count > 1 && lineup.contains { $0.Id == current.Id }
    }

    func switchChannel(by offset: Int) {
        let lineup = channelLineup
        guard let current = currentChannel, !lineup.isEmpty,
              let index = lineup.firstIndex(where: { $0.Id == current.Id }) else { return }
        let next = lineup[((index + offset) % lineup.count + lineup.count) % lineup.count]
        playChannel(next)
    }

    func playChannel(_ channel: BaseItem) {
        guard channel.Id != currentChannel?.Id else { return }
        if let raw = channel.ExternalStreamURL, let url = URL(string: raw) {
            playExternal(
                title: channel.title,
                subtitle: channel.ChannelNumber.map { "Channel \($0)" } ?? "",
                artworkURL: Artwork.channelLogo(channel, width: 600),
                streamURL: url, channel: channel)
        } else {
            Task { await play(item: channel, options: StreamOptions(resume: false, live: true)) }
        }
    }

    // MARK: - What the chrome may offer

    /// Whether the quality rungs mean anything for this stream: only a
    /// Jellyfin item being streamed, not a download or a playlist channel.
    var offersQuality: Bool { item != nil && !isLocal && !isExternal && !isLive }

    /// The download's row in the quality card: its quality when the record
    /// knows it.
    var downloadedTitle: String {
        #if !os(tvOS)
        if let download = downloadedCopy, !download.quality.isEmpty { return "Downloaded · \(download.quality)" }
        #endif
        return "Downloaded"
    }

    /// Why the quality rungs are not offered, when they aren't. A download
    /// has no reason to give: its card holds the one row and nothing else.
    var qualityUnavailableReason: String? {
        if isExternal { return "This channel comes straight from its playlist; the server isn't encoding it." }
        if isLive { return "A live channel plays as the tuner sends it." }
        return nil
    }

    // MARK: - What the server won't convert
    //
    // The account's switches, read live from `TranscodeAccess`. A choice
    // that needs a conversion the server refuses is shown greyed out, as
    // "Transcode Not Available". Live TV is left out of all of it: the
    // server converts a channel whatever the switches say (seen 2026-12-21).

    /// Whether "Try a smaller stream" can do anything.
    var canTrySmallerStream: Bool { isLive || canConvertVideo }

    /// An audio track that isn't in what is playing comes as a new stream of
    /// the same picture, which the server refuses only when it may neither
    /// convert nor repackage anything.
    func transcodeBlocks(audio option: TrackOption) -> Bool {
        guard !isLocal, !isLive, !isExternal else { return false }
        return Self.transcodeBlocks(reopens: option.reopensStream, drawnIntoPicture: false,
                                    rights: TranscodeAccess.shared.rights)
    }

    /// A subtitle that isn't in what is playing and that neither the app
    /// nor the engine can draw comes from the server: text rides a new
    /// stream beside the picture, and a picture subtitle (or styled ASS) is
    /// drawn into it, which is the server converting video.
    func transcodeBlocks(subtitle option: TrackOption) -> Bool {
        guard !isLocal, !isLive, !isExternal, option.reopensStream else { return false }
        let stream = option.serverIndex.flatMap { index in serverStreams?.subtitleStreams.first { $0.Index == index } }
        let drawn = stream.map { $0.isImageSubtitle || ["ass", "ssa"].contains(($0.Codec ?? "").lowercased()) } ?? false
        return Self.transcodeBlocks(reopens: true, drawnIntoPicture: drawn, rights: TranscodeAccess.shared.rights)
    }

    nonisolated static func transcodeBlocks(reopens: Bool, drawnIntoPicture: Bool, rights: TranscodeRights) -> Bool {
        guard reopens else { return false }
        return drawnIntoPicture ? !rights.video : !rights.repackaging
    }

    /// Where the chapters start, for the timeline's ticks.
    var chapterStarts: [Double] { chapters.map(\.start) }

    /// The tabs this stream has something to show in. On an iPhone, an iPad
    /// or a Mac the panel has no row of tabs: each is its own page, opened
    /// by its own button, and the tracks, speed, quality and sync
    /// are cards or not offered at all — see `PlayerTransport`.
    var panelTabs: [PlayerTab] {
        var out: [PlayerTab] = [.info]
        if isLive, channelLineup.count > 1 { out.append(.channels) }
        // What the channel shows next, from the guide.
        if isLive { out.append(.upNext) }
        #if os(tvOS)
        out.append(.audio)
        out.append(.subtitles)
        if !isExternal, !isLive, !isLocal { out.append(.quality) }
        // A group's speed is normal — see PlayerModel+Group.swift.
        if !isLive, !isInGroup { out.append(.speed) }
        out.append(.sync)
        if offersWatchTogether { out.append(.together) }
        #endif
        return out
    }

    /// Why the sound cannot be moved against the picture on this stream,
    /// or nil when it can.
    var audioDelayUnavailableReason: String? {
        if !isActive || isOpening { return "Once the stream has opened." }
        if airPlayHoldsDelay { return "The sound isn't shifted over AirPlay: the television keeps it in step itself." }
        if streamCarriesDelay { return nil }
        let fix = canDelayAudioBySwitching
            ? " The mpv engine moves the sound on any stream — switch for this title?"
            : ""
        if isExternal { return "This channel comes straight from its playlist as a live stream, and the sound of a live stream can't be shifted on Apple's engine." + fix }
        if isLive { return "A live channel's sound can't be shifted on Apple's engine." + fix }
        return "Apple's engine can only shift the sound of a file the server sends untouched. This stream is being transcoded, so the picture and sound arrive already mixed." + fix
    }

    /// The title behind the Up Next card, where it is a server item: what is
    /// queued by hand first, then the one the series offers.
    var upNextItem: BaseItem? { queue.first ?? upNext }

    /// What the Up Next list shows for a server item: the hand-made queue
    /// when there is one, else the episodes the series has left, at most
    /// `upNextLimit` of them.
    var upNextList: [BaseItem] {
        queue.isEmpty ? Array(upcoming.prefix(Self.upNextLimit)) : queue
    }

    #if !os(tvOS)
    /// The same list for a download: the episodes of its series on this
    /// device that come after it, at most `upNextLimit`.
    var upNextLocal: [DownloadRecord] {
        // Shuffling, what the shuffle will play, not what follows in order.
        if isShuffling { return shuffledUpcoming(limit: Self.upNextLimit) }
        // Online, the server's list is the one: it holds the downloaded
        // episodes too, which were otherwise listed twice.
        guard upcoming.isEmpty else { return [] }
        guard isLocal, let id = localRecordId, let record = DownloadManager.shared.record(for: id),
              record.isEpisode else { return [] }
        let siblings = DownloadManager.shared.episodes(ofSeries: record.seriesId, seriesName: record.series)
        guard let i = siblings.firstIndex(where: { $0.itemId == id }) else { return [] }
        return Array(siblings.dropFirst(i + 1).prefix(Self.upNextLimit))
    }
    #endif

    /// How many titles wait behind this one: the hand-made queue, the
    /// episodes the series has left, or the downloads after this one.
    var upNextCount: Int {
        if !queue.isEmpty { return queue.count }
        if !upcoming.isEmpty { return min(upcoming.count, Self.upNextLimit) }
        #if !os(tvOS)
        if upNextLocalId != nil { return max(1, upNextLocal.count) }
        #endif
        return 0
    }

    /// A row of the Up Next list: the episode's number and name, the series
    /// being the one playing.
    static func upNextRowTitle(_ item: BaseItem) -> String {
        guard item.isEpisode else { return displayTitle(item) }
        return [item.episodeLabel, item.title].compactMap { $0 }.joined(separator: " · ")
    }
}
