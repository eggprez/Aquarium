//  The slow-connection warning for the original file, Auto off: what feeds
//  `ConnectionWatch`, and the badge it puts up. Nothing here changes the
//  stream.

import Foundation
import OSLog

extension PlayerModel {
    /// How long the badge stays once there is a picture under it.
    static let slowLineShownFor: Double = 4

    /// Whether what is playing is the server's original with Auto not
    /// choosing: the only stream the warning is for.
    var playsOriginalByChoice: Bool {
        !adaptsQuality && isActive && currentBitrate == nil && !isLive && !isLocal && !isExternal
    }

    /// What the original takes, in bits per second.
    private var originalNeeds: Double? {
        neededBitrate ?? source?.mediaSource.Bitrate.flatMap { $0 > 0 ? Double($0) : nil }
    }

    /// The speed check before the original opens, by Auto's rules: with the
    /// setting on, away from home, and the last episode's answer reused.
    /// Only for a title opened afresh: a viewer changing quality or a track
    /// is not kept waiting for it, nor is the next episode playing by itself
    /// (`inherited`), which goes by the last one's answer or none. Nil when
    /// there is no answer.
    func lineCheckedOpening(for item: BaseItem, fresh: Bool, inherited: Bool) async -> Double? {
        guard fresh, playsOriginalByChoice, checksSpeed else { return nil }
        let interface = client.lastInterface
        if let memory = speedMemory, memory.isFollowed(by: item, interface: interface) {
            speedMemory = memory.carried(to: item)
            return memory.bitsPerSecond
        }
        guard !inherited else { return nil }
        guard await !SpeedCheck.serverIsHome(prefs.session?.server, interface: interface) else { return nil }
        let mine = generation
        isCheckingSpeed = true
        defer { isCheckingSpeed = false }
        guard let measured = await client.measureThroughput(), generation == mine else { return nil }
        speedMemory = SpeedMemory(item: item, bitsPerSecond: measured, interface: interface)
        Self.log.info("speed check: \(Int(measured / 1000)) kbps, for the original")
        return measured
    }

    /// A stream is in, or about to be: watched if it is the original by
    /// choice, and nothing is if it isn't.
    func beginLineWatch(measured: Double? = nil) {
        endLineWatch()
        guard playsOriginalByChoice else { return }
        lineWatch.begin(opening: isOpening, handOverRunway: adaptive.handOverRunway)
        if let measured, lineWatch.noteMeasured(measured, needed: originalNeeds) { showSlowLineWarning() }
        watchLine()
    }

    func endLineWatch() {
        lineWatchTask?.cancel()
        lineWatchTask = nil
        lineStalledSince = nil
        lineWatch.end()
        clearSlowLineWarning()
    }

    /// From the position tick.
    func sampleLineWatch(at seconds: Double) {
        guard lineWatch.isWatching, playsOriginalByChoice else { return }
        if lineWatch.sample(position: seconds, buffered: buffered, paused: isPaused, buffering: isBuffering,
                            needed: originalNeeds) { showSlowLineWarning() }
    }

    /// The engine waiting on the network, or done waiting.
    func noteLineStall(_ waiting: Bool) {
        guard lineWatch.isWatching else { return }
        guard waiting else {
            if lineStalledSince != nil { lineWatch.noteStallEnded() }
            lineStalledSince = nil
            return
        }
        guard lineStalledSince == nil, !isOpening, !isPaused, playsOriginalByChoice else { return }
        lineStalledSince = Date()
        markWait()
        if lineWatch.noteStall() { showSlowLineWarning() }
    }

    /// What the position tick can't see, every two seconds: an opening, a
    /// stall going on, and a picture stopped with nothing said (see
    /// `watchProgress`, which does the same for Auto).
    private func watchLine() {
        let mine = generation
        let began = Date()
        if isOpening { markWait() }
        lineWatchTask = Task { [weak self] in
            var last: Double = -1
            var stillSince: Date?
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self, self.generation == mine, self.playsOriginalByChoice else { return }
                guard self.errorMessage == nil else { continue }
                if self.isPaused {
                    self.lastWaitLookAt = nil
                    stillSince = nil
                    // The wait the viewer sits through starts over.
                    if self.lineStalledSince != nil { self.lineStalledSince = Date() }
                    continue
                }
                var warns = false
                if self.isOpening {
                    let arriving = self.lookAtWait(needed: self.originalNeeds)
                    warns = self.lineWatch.noteStillOpening(
                        for: Date().timeIntervalSince(began), arriving: arriving, needed: self.originalNeeds)
                } else if let since = self.lineStalledSince ?? stillSince {
                    self.collectLinkReading()
                    let moved = self.lineStalledSince == nil && abs(self.position - last) >= 0.05
                    if moved {
                        stillSince = nil
                    } else {
                        let arriving = self.lookAtWait(needed: self.originalNeeds)
                        warns = self.lineWatch.noteStillStalled(
                            for: Date().timeIntervalSince(since), arriving: arriving, needed: self.originalNeeds)
                    }
                } else if self.duration == 0 || self.duration - self.position > 2,
                          abs(self.position - last) < 0.05 {
                    // The length may not be known, nor the wait reported: on
                    // a Mac the first picture of a file the line can't carry
                    // sat at 0 with no tick and no flag (2026-12-31).
                    stillSince = Date()
                    self.markWait()
                }
                last = self.position
                if warns { self.showSlowLineWarning() }
            }
        }
    }

    /// The network changed under the original: judged afresh, and timed at
    /// once where the speed check is on, as Auto does.
    func lineWatchNetworkChanged() {
        guard lineWatch.isWatching, playsOriginalByChoice else { return }
        lineWatch.noteNetworkChanged()
        guard checksSpeed, !speedCheckRunning, buffered - position >= 8 else { return }
        speedCheckRunning = true
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            let measured = await self.client.measureThroughput()
            self.speedCheckRunning = false
            guard let measured, self.generation == mine, self.playsOriginalByChoice, let item = self.item else { return }
            self.speedMemory = SpeedMemory(item: item, bitsPerSecond: measured, interface: self.client.lastInterface)
            if self.lineWatch.noteMeasured(measured, needed: self.originalNeeds) { self.showSlowLineWarning() }
        }
    }

    // MARK: - The badge

    /// Up now, and gone a few seconds after there is a picture to see it on.
    func showSlowLineWarning() {
        Self.log.notice("the connection looks too slow for the original; saying so")
        slowLineWarning = true
        slowLineDismissal?.cancel()
        slowLineDismissal = Task { [weak self] in
            while let self, self.isOpening, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
            }
            try? await Task.sleep(for: .seconds(Self.slowLineShownFor))
            guard !Task.isCancelled else { return }
            self?.slowLineWarning = false
        }
    }

    func clearSlowLineWarning() {
        slowLineDismissal?.cancel()
        slowLineDismissal = nil
        if slowLineWarning { slowLineWarning = false }
    }
}
