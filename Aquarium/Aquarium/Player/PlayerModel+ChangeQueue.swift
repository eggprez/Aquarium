//  PlayerModel+ChangeQueue.swift
//  Aquarium
//
//  Subtitle, sound track and quality changes, one at a time.
//
//  Each of these can mean a new stream: a subtitle the server has to put in
//  the manifest or paint in, a sound track the file doesn't carry, a
//  quality. Started side by side they tripped each other up — the second
//  change was put on the stream that the first was in the middle of
//  replacing, its choice was lost when the new stream opened, or the menu
//  ticked one thing over another (reported on every iOS device, 2026-11-29;
//  the stress runs on the iPad crashed the app inside AVKit). Now a change
//  waits for the one before it to have opened its stream and put its tracks
//  on, then makes its own; and it decides what to do only when its turn
//  comes, so a pick that the change before it already made does nothing.

import Foundation
import os

extension PlayerModel {
    /// Puts `change` at the back of the line, now — in the order asked,
    /// which a task started per change would not promise — and hands back
    /// its turn, which ends when the change has run and its stream settled.
    @discardableResult
    func enqueueChange(_ name: String, givesUpOpening: Bool = false, givesWay: Bool = false,
                       _ change: @escaping @MainActor (PlayerModel) async -> Void) -> Task<Void, Never> {
        let previous = changeChain
        changesWaiting += 1
        if givesWay { dropsWaiting += 1 }
        let mine = Task { @MainActor [weak self] in
            await previous?.value
            // No check that a title is still open: a change made after the
            // player closed stops itself (a reopen asks for an open player).
            guard let self else { return }
            self.changesWaiting -= 1
            // A change that gives up on the stream being opened is not kept
            // waiting for that stream to open: Auto, 8 or 25 seconds into an
            // opening the line can't carry, waited out the 20 more of
            // `changeSettleLimit` before asking for a smaller one. Nor is a
            // step down kept behind the opening of the stream it steps down
            // from, whenever that opening began: decided with the picture
            // held for a hand-over, it had its turn once the hand-over had
            // given up and cut over, and waited the 20 seconds then.
            if !((givesUpOpening || givesWay) && self.isOpening) { await self.waitForStreamToSettle() }
            // Counted until here, so the wait above still sees it.
            if givesWay { self.dropsWaiting -= 1 }
            Self.log.info("change: \(name, privacy: .public)")
            await change(self)
            await self.waitForStreamToSettle()
        }
        changeChain = mine
        return mine
    }

    /// Whether a stream being lined up should make way. One lined up under a
    /// pause waits for play, however long that is, and a subtitle picked
    /// meanwhile would have waited with it.
    var handOverShouldYield: Bool { isPaused && changesWaiting > 0 }

    /// Whether a move of Auto's own being lined up should make way: a step
    /// down has been decided since. The stream being lined up is then one
    /// the line has just been found too slow for. On an iPad whose line
    /// fell from 40 to 4 Mbps the 720p stream was still being brought in,
    /// the picture held for it, when the policy asked for 480p; the 720p
    /// one was waited out for its half minute, cut over to, and waited 40
    /// seconds more for, with the picture stopped for 82 seconds in all
    /// (measured 2026-12-23). A quality somebody picked is not given up
    /// this way.
    var autoMoveShouldYield: Bool { dropsWaiting > 0 }

    /// How long the picture may stand held for a step down being lined up
    /// before the hand-over is given up for a plain reopen. Held, the
    /// hand-over has already lost what it was for, and it is slow to end:
    /// the stream being left has run dry and goes on fetching its big
    /// segments over the line the small stream needs. On a 4 Mbps line the
    /// picture stood 18 to 34 seconds for the hand-over to finish or run
    /// out its half minute, where reopening at the smaller rung showed a
    /// picture in 7 (measured 2026-12-23). A few seconds, for the hand-over
    /// that was only just short.
    static let heldHandOverPatience: TimeInterval = 4

    /// The same, waiting for this change's turn to end.
    func runChange(_ name: String, givesUpOpening: Bool = false, givesWay: Bool = false,
                   _ change: @escaping @MainActor (PlayerModel) async -> Void) async {
        await enqueueChange(name, givesUpOpening: givesUpOpening, givesWay: givesWay, change).value
    }

    /// The same, for a caller that doesn't wait.
    func queueChange(_ name: String, _ change: @escaping @MainActor (PlayerModel) async -> Void) {
        enqueueChange(name, change)
    }

    /// Until the stream being opened has its first frame and the tracks it
    /// was opened for, or a while has passed: a stream that never comes is
    /// not a reason to hold every later change for good.
    func waitForStreamToSettle() async {
        let deadline = Date().addingTimeInterval(Self.changeSettleLimit)
        // Not with a step down of Auto's waiting behind an opening: the
        // stream being waited for is the one it steps down from.
        while Date() < deadline, streamIsChanging, !(dropsWaiting > 0 && isOpening) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        // An engine reports a track switch a moment after it is asked —
        // AVFoundation's selection is read back on a task of its own.
        try? await Task.sleep(for: .milliseconds(200))
    }

    /// A stream being asked for, loaded or given its tracks.
    var streamIsChanging: Bool {
        guard errorMessage == nil else { return false }
        return resolvingGeneration != nil || awaitingLoad || isOpening
            || pendingTrackChoice != nil || (engine != nil && !tracksApplied)
    }

    /// How long a change waits for the one before it.
    static let changeSettleLimit: TimeInterval = 20

    // MARK: The changes

    /// A quality, from a menu, a prompt or Auto: in turn with the rest.
    /// `givesUpOpening` is Auto stepping down from a stream that has yet to
    /// show a picture: it does not wait for that stream. `givesWay` is any
    /// step down of Auto's: a stream being lined up ahead of it makes way
    /// (`autoMoveShouldYield`).
    func changeQuality(to bitrate: Int?, meta: StartMeta = StartMeta(atOnce: true),
                       givesUpOpening: Bool = false, givesWay: Bool = false) async {
        await runChange("quality \(bitrate.map(String.init) ?? "original")", givesUpOpening: givesUpOpening,
                        givesWay: givesWay) { player in
            await player.switchQuality(to: bitrate, meta: meta)
        }
    }
}
