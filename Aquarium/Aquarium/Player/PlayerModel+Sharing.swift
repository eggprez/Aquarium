//  PlayerModel+Sharing.swift
//  Aquarium
//
//  One resolution, held, while what is playing is shared: a SharePlay
//  session or a SyncPlay group is on, or the picture is on a television over
//  AirPlay.
//
//  Auto changes quality by handing over between two players (`AVEngine.handOver`),
//  which SharePlay and AirPlay don't allow: each holds the player itself, so
//  every move of Auto's is a reopen in place and a visible stop, in SharePlay
//  for everybody. A SyncPlay group stops for everybody too when one device
//  has to open its stream again. So Auto still picks what a title opens at,
//  and then leaves it. Sharing that begins mid-title has one look at what is
//  already known of the line, makes one change if that says so, and holds.
//  A rung picked by hand is for as long as the sharing lasts; the saved
//  setting stays on Auto, and Auto carries on from the rung playing once the
//  sharing is over.
//
//  Two questions, then, where there was one: `autoChoosesOpening` (what a
//  title opens at) and `adaptsQuality` (whether it may be moved from there).

import Foundation
import os

/// What holds the quality still, and the words for it.
enum Sharing: Equatable, Sendable {
    case sharePlay, syncPlay, airPlay

    /// Beside the greyed-out Auto row.
    var autoReason: String {
        switch self {
        case .sharePlay: "Not during SharePlay"
        case .syncPlay: "Not during SyncPlay"
        case .airPlay: "Not during AirPlay"
        }
    }

    /// Under the notice of the one change made as sharing begins.
    var pickDetail: String {
        switch self {
        case .sharePlay: "Kept for SharePlay"
        case .syncPlay: "Kept for SyncPlay"
        case .airPlay: "Kept for AirPlay"
        }
    }
}

extension PlayerModel {
    /// How long sharing has to have been over before it is: AirPlay says it
    /// has stopped, and then that it is on again, as one title follows
    /// another, and SharePlay's session is let go of and taken up in the
    /// same way.
    static let sharingSettle: TimeInterval = 3
    /// How long after sharing begins the resolution is picked: the reopen
    /// that starting it can cause has set out by then.
    static let sharingPickDelay: TimeInterval = 2
    /// A pick made just before sharing began, on the reopen that led to it
    /// (`prepareForSharePlay`), is not made again within this.
    static let sharingPickLasts: TimeInterval = 120
    /// How long the pick waits for a group to be playing, before the rung
    /// playing is simply kept.
    static let sharingPickPatience: TimeInterval = 120
    /// A stall or a slow line this recently, and nothing is raised.
    static let sharingCalm: TimeInterval = 300

    /// What shares the picture right now, as the system says it. AirPlay is
    /// the picture being on the television and not the sound's route: a
    /// HomePod is AirPlay too, with the picture still here. SharePlay first:
    /// taking it up leaves SyncPlay, and for a moment both are on.
    var sharingNow: Sharing? {
        #if DEBUG
        if let staged = SharingTestHook.staged { return staged }
        #endif
        if SharePlayCoordinator.shared.isActive { return .sharePlay }
        if SyncPlayCoordinator.shared.isActive { return .syncPlay }
        if pictureIsExternal { return .airPlay }
        return nil
    }

    /// Sharing is on and Auto is what would otherwise steer this title.
    /// A download too: it plays on as it is, but a quality picked over it
    /// is for the sharing only.
    var sharingHoldsQuality: Bool {
        sharedAs != nil && autoChoosesOpening && !isLive && !isExternal
    }

    /// Auto's stream is held at the rung it is at.
    var qualityIsHeld: Bool { sharingHoldsQuality && !isLocal }

    /// Why the Auto row can't be picked, or nil when it can.
    var autoHeldReason: String? { qualityIsHeld ? sharedAs?.autoReason : nil }

    // MARK: - Beginning and ending

    /// SharePlay, SyncPlay or AirPlay began or ended. One following another
    /// is one sharing, with one pick.
    func sharingChanged() {
        if let now = sharingNow {
            sharingEnd?.cancel()
            sharingEnd = nil
            guard sharedAs != now else { return }
            let begins = sharedAs == nil
            sharedAs = now
            if begins { sharingBegan(now) }
        } else if sharedAs != nil, sharingEnd == nil {
            sharingEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.sharingSettle))
                guard !Task.isCancelled else { return }
                self?.sharingEnded()
            }
        }
    }

    private func sharingBegan(_ sharing: Sharing) {
        sharingPickDue = false
        guard qualityIsHeld, isActive, let item else { return }
        Self.log.notice("auto: held at \(Quality.label(for: self.currentBitrate), privacy: .public), \(sharing.autoReason, privacy: .public)")
        if let made = sharingPickMade, made.itemId == item.Id,
           Date().timeIntervalSince(made.at) < Self.sharingPickLasts { return }
        sharingPickDue = true
        sharingDryFor = 0
        sharingDryRate = nil
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.sharingPickDelay))
            let giveUp = Date().addingTimeInterval(Self.sharingPickPatience)
            while let self, self.sharingPickDue, self.sharedAs != nil {
                guard Date() < giveUp else { return self.sharingPickDue = false }
                self.lookWhilePickWaits()
                if self.canPickNow {
                    await self.runChange("resolution to share") { await $0.pickForSharing() }
                }
                if self.sharingPickDue { try? await Task.sleep(for: .milliseconds(500)) }
            }
        }
    }

    private func sharingEnded() {
        sharingEnd = nil
        let wasHeld = qualityIsHeld
        sharedAs = nil
        sharingPickDue = false
        rungPickedWhileShared = false
        guard wasHeld, isActive, errorMessage == nil else { return }
        // As when Auto is picked over a rung: what is playing plays on, and
        // Auto goes from there.
        Self.log.notice("sharing over; auto carries on from \(Quality.label(for: self.currentBitrate), privacy: .public)")
        adaptive.takeOver()
        // A stream still being asked for starts its own watch.
        if resolvingGeneration == nil { watchProgress() }
        // The device may have warmed up meanwhile, with nothing done of it.
        powerStateChanged()
    }

    // MARK: - The one pick

    /// Whether the change can be made now without anybody else noticing. A
    /// group has the transport of a stream (SyncPlay, and SharePlay on the
    /// Apple TV), and waits for a device that is opening one: the change is
    /// made as a hand-over, behind a picture the group has playing. The
    /// order the group last gave stands through it. SharePlay on Apple's
    /// player and AirPlay have no such moment to wait for.
    var canPickNow: Bool {
        guard group != nil, !ranDryWhenShared else { return true }
        return isSettledForGroup && groupOrder?.playing == true
            && !isPaused && !isBuffering && engine?.transport == .playing
    }

    /// In a group with a stream that has stopped for want of data: there is
    /// no picture to change behind, and none to lose by opening another at
    /// once. Left for it to play again, a stream far too big for the line
    /// would be the one held (seen on a 4 Mbps line, 2026-12-24).
    /// A jump still landing counts: on a line like that it doesn't land.
    var ranDryWhenShared: Bool {
        group != nil && sharingDryFor >= 2 && isBuffering && isActive && !isOpening && !awaitingLoad
    }

    /// One look, half a second after the last, at whether the stream has
    /// data, while the pick waits. With none, what is arriving is measured
    /// every two seconds, as in a stall: the line has no other reading until
    /// a whole segment is in, which for a 4K one can be most of a minute.
    func lookWhilePickWaits() {
        guard group != nil, isBuffering, !isOpening, !awaitingLoad else {
            sharingDryFor = 0
            sharingDryRate = nil
            return
        }
        if sharingDryFor == 0 { markWait() }
        sharingDryFor += 0.5
        guard sharingDryFor.truncatingRemainder(dividingBy: 2) == 0, let arriving = lookAtWait(needed: neededBitrate) else { return }
        // The best of them: the first can have caught only the start.
        sharingDryRate = max(sharingDryRate ?? 0, arriving)
    }

    /// The change of quality sharing began with, in its turn: at most one,
    /// and none where the rung playing is the one to hold.
    func pickForSharing() async {
        guard sharingPickDue, canPickNow else { return }
        // Out of data with nothing known of the line yet: looked at longer.
        if ranDryWhenShared, lineToShare == nil { return }
        sharingPickDue = false
        guard let sharing = sharedAs, qualityIsHeld, isActive, errorMessage == nil, let item else { return }
        // SharePlay is about to open something else, which picks for itself.
        if let watching = SharePlayCoordinator.shared.watchingItemId, watching != item.Id { return }
        let dry = ranDryWhenShared
        guard let rung = rungToShare, rung != currentBitrate,
              !dry || Quality.rungIndex(rung) > Quality.rungIndex(currentBitrate) else {
            Self.log.notice("sharing: keeping \(Quality.label(for: self.currentBitrate), privacy: .public)")
            return
        }
        Self.log.notice("sharing: \(Quality.label(for: rung), privacy: .public) from \(Quality.label(for: self.currentBitrate), privacy: .public), and held")
        let notice = BitrateNotice(
            isUp: Quality.rungIndex(rung) < Quality.rungIndex(currentBitrate),
            headline: Quality.shortLabel(for: rung), detail: sharing.pickDetail)
        await switchQuality(to: rung, meta: StartMeta(inherited: true, quiet: true, atOnce: dry, forSharing: true, notice: notice))
    }

    /// The same pick, for a stream about to be reopened to be shared: made
    /// on that reopen, it costs nothing. Nil keeps the rung.
    func pickOnReopenToShare() -> Int? {
        guard autoChoosesOpening, isActive, !isLocal, !isLive, !isExternal, !rungPickedWhileShared,
              let item else { return nil }
        // Shared some other way already, and picked for that: SyncPlay left
        // for SharePlay is one sharing.
        if sharedAs != nil, !sharingPickDue { return nil }
        sharingPickDue = false
        sharingPickMade = (item.Id, Date())
        return rungToShare
    }

    /// What is known of the line now, for the pick.
    var lineToShare: Double? {
        guard let item else { return nil }
        let memory = speedMemory.flatMap {
            $0.itemId == item.Id && $0.interface == client.lastInterface ? $0 : nil
        }
        let reading = throughput.estimate.flatMap { estimate in
            throughput.lastReadingAt.map { (bitsPerSecond: estimate, at: $0) }
        }
        // Not the engine's own figure, which `knownThroughput` falls back
        // on: over a full buffer it can be the stream's rate, not the line's.
        let known = Self.knownThroughput(remembered: memory, reading: reading, engine: nil)
        guard ranDryWhenShared, sharingDryFor >= 4, let seen = sharingDryRate else {
            // From before the stream ran out, it says nothing of a line that
            // has fallen since.
            return ranDryWhenShared && (known ?? .infinity) >= Double(neededBitrate ?? 0) ? nil : known
        }
        return min(known ?? seen, seen)
    }

    /// The rung to move to before holding, from what is known of the line
    /// now; nil to stay.
    var rungToShare: Int? {
        guard let item else { return nil }
        let line = lineToShare
        let troubled = adaptive.troubledAt.map { Date().timeIntervalSince($0) < Self.sharingCalm } ?? false
        return Self.rungToShare(
            playing: currentBitrate, line: line,
            dependable: troubled ? nil : line.map { throughput.climbable($0, troubledAt: adaptive.troubledAt) },
            powerCap: powerCapBitrate,
            source: source?.mediaSource ?? Self.version(of: item, options.mediaSourceId))
    }

    /// `line` is what the connection is known to carry, and `dependable`
    /// what it can be counted on for, nil when it has been in trouble.
    /// Down to what Auto would open at on that line, since nothing will step
    /// down later; up only on the dependable figure, and no higher than the
    /// device can afford.
    nonisolated static func rungToShare(
        playing: Int?, line: Double?, dependable: Double?, powerCap: Int?, source: MediaSource?
    ) -> Int? {
        guard let line, line > 0 else { return nil }
        // The original, picked by hand before Auto was: left where the line
        // carries it.
        if playing == nil, Quality.fitting(line, source: source) == nil { return nil }
        let now = Quality.rungIndex(playing)
        let fit = Quality.autoFitting(line, source: source)
        if Quality.rungIndex(fit) > now { return fit }
        guard let dependable, dependable > 0 else { return nil }
        var up = Quality.rungIndex(Quality.autoFitting(dependable, source: source))
        if let powerCap { up = max(up, Quality.rungIndex(powerCap)) }
        return up < now ? Quality.choices[up].maxBitrate : nil
    }
}

#if DEBUG
/// Debug builds only: a SharePlay session, a SyncPlay group or an AirPlay
/// television that isn't there, since a simulator can have neither the first
/// nor the last. `-AquariumTestSharing
/// shareplay|syncplay|airplay` from the launch, or a Darwin notification
/// while the app runs (`TestLaunch.sharingNote`), in test mode; set outright
/// by the unit tests. Only the quality is held: nothing joins or sends anything.
@MainActor
enum SharingTestHook {
    static var staged: Sharing? = TestRuntime.isUITest ? named(TestLaunch.argument(TestLaunch.sharing)) : nil

    static func named(_ name: String?) -> Sharing? {
        switch name {
        case "shareplay": .sharePlay
        case "syncplay": .syncPlay
        case "airplay": .airPlay
        default: nil
        }
    }

    /// Listen for the test's notifications. Test mode only, once.
    static func install() {
        guard TestRuntime.isUITest else { return }
        let centre = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(centre, nil, { _, _, _, _, _ in
            Task { @MainActor in SharingTestHook.stage(.sharePlay) }
        }, TestLaunch.sharingNote("shareplay") as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(centre, nil, { _, _, _, _, _ in
            Task { @MainActor in SharingTestHook.stage(.syncPlay) }
        }, TestLaunch.sharingNote("syncplay") as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(centre, nil, { _, _, _, _, _ in
            Task { @MainActor in SharingTestHook.stage(.airPlay) }
        }, TestLaunch.sharingNote("airplay") as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(centre, nil, { _, _, _, _, _ in
            Task { @MainActor in SharingTestHook.stage(nil) }
        }, TestLaunch.sharingNote("off") as CFString, nil, .deliverImmediately)
        if staged != nil { PlayerModel.shared.sharingChanged() }
    }

    static func stage(_ sharing: Sharing?) {
        staged = sharing
        PlayerModel.shared.sharingChanged()
    }
}
#endif
