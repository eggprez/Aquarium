//  Pausing a stream for a while, and coming back to it.
//
//  A transcode lives on the server only as long as somebody says it is
//  wanted. Jellyfin stops an HLS encode about a minute after the last
//  progress report or ping for it, and the progress reports ride on the
//  position ticks — which stop the moment the picture is paused. So a film
//  left paused for a few minutes came back to an encode that was gone, and
//  pressing play was a gamble: the engine might find the segments it needed,
//  wait on ones nobody was making, or give up and end the stream.
//
//  Two things fix it. While paused, a server stream keeps reporting (paused)
//  every twenty seconds, so the encode is still there when play is pressed.
//  And when that can't have worked — the device slept, the app was
//  suspended, the Apple TV's screensaver took the network away, the server
//  didn't answer, the stream failed while paused — or the pause was simply
//  very long, play reopens the stream at the paused position instead of
//  asking the engine to carry on from where it was.
//
//  A sleep is caught directly, for any server stream: the wall clock runs
//  through it and the system's uptime doesn't, so a gap between the two
//  since the pause is time the device spent asleep. After one the
//  connections are gone even for a direct stream, and a transcode's encode
//  certainly is.

import Foundation
import OSLog

extension PlayerModel {
    /// How often a paused stream tells the server it is still wanted: well
    /// inside the minute after which Jellyfin stops an unattended encode.
    static let pausedKeepAliveInterval: TimeInterval = 20
    /// How long after the last answered report an encode is still assumed to
    /// be there. Jellyfin's own limit is about sixty seconds; this leaves
    /// room for its timer and ours to disagree.
    static let encodeKeptFor: TimeInterval = 45
    /// The longest pause any server stream is resumed in place from. Past it
    /// the connection, the session and a direct stream's server side are all
    /// old enough that reopening is the surer way back, and costs a second.
    static let longestPlainResume: TimeInterval = 10 * 60
    /// Wall-clock time beyond the system's uptime, since the pause, that
    /// means the device slept: a few seconds is clock noise.
    static let sleepGap: TimeInterval = 30

    /// Whether play should reopen the stream at the paused position rather
    /// than resume the engine: after a sleep or a very long pause on any
    /// server stream, or once a transcode has gone unreported long enough to
    /// have been stopped. `slept` is how much of the pause the device spent
    /// asleep.
    nonisolated static func shouldReopen(pausedFor: TimeInterval, sinceKeepAlive: TimeInterval,
                                         transcoding: Bool, slept: TimeInterval = 0) -> Bool {
        if pausedFor >= longestPlainResume || slept >= sleepGap { return true }
        return transcoding && sinceKeepAlive >= encodeKeptFor
    }

    /// How long the device has slept since the pause: wall-clock time the
    /// system's uptime didn't see.
    var sleptSincePause: TimeInterval {
        guard let pausedAt else { return 0 }
        var slept = Date().timeIntervalSince(pausedAt) - (ProcessInfo.processInfo.systemUptime - pausedUptime)
        #if DEBUG
        // A simulator shares the Mac's clocks and can't be put to sleep on
        // its own; `aquarium.debug.slept` stands in for one.
        slept += PauseDebugHook.pretendSlept
        #endif
        return max(0, slept)
    }

    /// `isPaused` changed: start or stop the keep-alive.
    func pausedStateChanged(from was: Bool) {
        guard isPaused != was else { return }
        if isPaused {
            pausedAt = Date()
            pausedUptime = ProcessInfo.processInfo.systemUptime
            lastKeepAliveAt = Date()
            failedWhilePaused = false
            startPausedKeepAlive()
            watchPausedLine()
        } else {
            pausedClimb?.cancel()
            pausedClimb = nil
            pausedKeepAlive?.cancel()
            pausedKeepAlive = nil
        }
    }

    /// How often a paused stream is asked whether it could be a better one.
    static let pausedClimbInterval: TimeInterval = 5

    /// The climb's speed check while paused, when no position tick comes to
    /// ask for it. What it finds room for is lined up behind the picture and
    /// changed to a few seconds after play — see `AVEngine.handOver`.
    private func watchPausedLine() {
        pausedClimb?.cancel()
        guard isActive, !outgoingQuiesced, group == nil, !isLocal, !isExternal, !isLive else { return }
        pausedClimb = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.pausedClimbInterval))
                guard let self, !Task.isCancelled, self.isPaused, self.isActive else { return }
                guard self.canCheckWhilePaused else { continue }
                self.runSpeedCheck(afterNetworkChange: false)
            }
        }
    }

    var canCheckWhilePaused: Bool {
        isPaused && adaptsQuality && isActive && !isLocal && !isExternal && !isLive && !speedCheckRunning
            && !outgoingQuiesced && !isOpening && !failedWhilePaused && errorMessage == nil
            && handingOverFrom == nil && group == nil
            && adaptive.wantsPausedCheck(currentBitrate: currentBitrate)
    }

    private func startPausedKeepAlive() {
        pausedKeepAlive?.cancel()
        // Not while a reopen has the outgoing stream stopped: that pause is
        // the player's, and the new stream reports for itself.
        guard isActive, !outgoingQuiesced, !isLocal, !isExternal, !isLive else { return }
        pausedKeepAlive = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.pausedKeepAliveInterval))
                guard let self, !Task.isCancelled, self.isPaused, self.isActive else { return }
                // Not tied to the stream it began with: a quality change
                // lined up under the pause is another, and the one paused
                // needs its encode until it is made.
                guard !self.outgoingQuiesced, self.source != nil, !self.isLocal, !self.isExternal else { continue }
                if let next = self.linedUpSession { await self.client.pingPlayback(playSessionId: next) }
                do {
                    try await self.client.reportPlaybackProgressOrThrow(self.report(paused: true))
                    self.lastKeepAliveAt = Date()
                } catch {
                    // Unanswered: `lastKeepAliveAt` stays where it was, and
                    // play will reopen if the gap grows past the encode's life.
                }
            }
        }
    }

    /// How far short of its length a stream may report its end before that
    /// is read as the engine running out of segments rather than the film
    /// finishing — see `handleReachedEnd`.
    nonisolated static let earlyEndMargin: TimeInterval = 30

    /// The stream failed while paused: hold it for play. True when it is a
    /// stream play can reopen.
    func deferFailureToResume() -> Bool {
        guard isActive, !isLocal, !isExternal, !isLive, item != nil else { return false }
        Self.log.notice("stream failed while paused at \(self.position, format: .fixed(precision: 1)); reopening on play")
        failedWhilePaused = true
        isBuffering = false
        isOpening = false
        return true
    }

    /// Called by `resumeNow`: reopen the stream at the paused position when it
    /// failed while paused, or when `shouldReopen` says resuming in place may
    /// not work. True when it did.
    func reopenAfterLongPause() -> Bool {
        let slept = sleptSincePause
        defer {
            pausedAt = nil
            failedWhilePaused = false
            #if DEBUG
            PauseDebugHook.pretendSlept = 0
            #endif
        }
        // Watching together, play belongs to the group, which resumes
        // everyone at one position; a reopen here would pull this viewer out
        // of step. The keep-alive still holds the encode for the group.
        guard let pausedAt, isActive, group == nil, !isLocal, !isExternal, !isLive, let item else { return false }
        let now = Date()
        let pausedFor = now.timeIntervalSince(pausedAt)
        let sinceKeepAlive = now.timeIntervalSince(lastKeepAliveAt)
        guard failedWhilePaused || Self.shouldReopen(pausedFor: pausedFor, sinceKeepAlive: sinceKeepAlive,
                                                     transcoding: isTranscoding, slept: slept) else { return false }
        Self.log.notice("resume after \(Int(pausedFor)) s paused (asleep \(Int(slept)) s, last keep-alive \(Int(sinceKeepAlive)) s ago\(self.failedWhilePaused ? ", stream failed meanwhile" : "", privacy: .public)): reopening at \(self.position, format: .fixed(precision: 1))")
        var opts = options
        opts.startSeconds = position
        isBuffering = true
        // Play was pressed: the reopen keeps a paused stream paused, and this
        // one came back standing still until play was pressed again.
        isPaused = false
        Task { await play(item: item, options: opts, meta: StartMeta(inherited: true, quiet: true, recovering: true)) }
        return true
    }
}

#if DEBUG
/// Stands in for the device sleeping through a pause, which a simulator
/// can't do: `notifyutil -p aquarium.debug.slept` adds two minutes of
/// pretend sleep to the next resume.
@MainActor
enum PauseDebugHook {
    static var pretendSlept: TimeInterval = 0
}
#endif
