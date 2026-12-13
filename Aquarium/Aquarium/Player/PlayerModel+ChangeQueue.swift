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
    func enqueueChange(_ name: String, _ change: @escaping @MainActor (PlayerModel) async -> Void) -> Task<Void, Never> {
        let previous = changeChain
        changesWaiting += 1
        let mine = Task { @MainActor [weak self] in
            await previous?.value
            // No check that a title is still open: a change made after the
            // player closed stops itself (a reopen asks for an open player).
            guard let self else { return }
            self.changesWaiting -= 1
            await self.waitForStreamToSettle()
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

    /// The same, waiting for this change's turn to end.
    func runChange(_ name: String, _ change: @escaping @MainActor (PlayerModel) async -> Void) async {
        await enqueueChange(name, change).value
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
        while Date() < deadline, streamIsChanging {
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
    func changeQuality(to bitrate: Int?, meta: StartMeta = StartMeta(atOnce: true)) async {
        await runChange("quality \(bitrate.map(String.init) ?? "original")") { player in
            await player.switchQuality(to: bitrate, meta: meta)
        }
    }
}
