//  The watch's side of the conversation with the phone, and the queue of
//  listening waiting to be told to somebody.
//
//  The phone hands over the sign-in and the mirror plan as the application
//  context; the watch hands back what it has on it the same way. Listening —
//  where a book was left, a song heard to its end — is queued here and sent
//  the way the phone's own offline sync works: to the phone first when it is
//  in reach, which forwards it to the server; straight to the server when the
//  phone is away and the watch has a network of its own; and kept until one
//  of those works.

import Foundation
import Observation
import UIKit
import WatchConnectivity
import os

// MARK: - The queue

@MainActor
@Observable
final class WatchSyncQueue {
    static let shared = WatchSyncQueue()

    private(set) var pending: [WatchProgressEvent] = []
    private(set) var lastFlushedAt: Date?
    private(set) var lastRoute: String?
    private var isFlushing = false
    /// Something was queued while a flush was under way: go round again.
    private var flushAgain = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: "watch_pending_events"),
           let saved = try? JSONDecoder().decode([WatchProgressEvent].self, from: data) {
            pending = saved
        }
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(pending), forKey: "watch_pending_events")
    }

    /// Queue one event. A position for an item replaces the position waiting
    /// for it — a book paused ten times is one resume point, not ten.
    func add(_ event: WatchProgressEvent) {
        let event = stamped(event)
        if !event.played {
            pending.removeAll { $0.accountKey == event.accountKey && $0.itemId == event.itemId && !$0.played }
        }
        pending.append(event)
        persist()
        Task { await flush() }
    }

    /// Whether listening of the signed-in account's is waiting for this
    /// item. Another account's, held here until they are back, says nothing
    /// about where this one left the book.
    func hasPending(for itemId: String) -> Bool {
        pending.contains { $0.itemId == itemId && $0.belongs(to: currentAccountKey) }
    }

    private var currentAccountKey: String? {
        JellyfinClient.shared.account.map { "\($0.server)|\($0.userId)" }
    }

    /// Marked with whoever is signed in now, while that's still who heard
    /// it — or, signed out, with whoever the records' listening belongs to:
    /// an event with no name on it goes to the server under whichever
    /// account is signed in when it is sent.
    private func stamped(_ event: WatchProgressEvent) -> WatchProgressEvent {
        var event = event
        event.accountKey = event.accountKey ?? currentAccountKey ?? WatchDownloads.shared.listeningAccount
        return event
    }

    /// Try to send everything waiting. Phone first, server second.
    func flush() async {
        guard !isFlushing else {
            flushAgain = true
            return
        }
        isFlushing = true
        defer { isFlushing = false }
        repeat {
            flushAgain = false
            // A book noted and never queued — the app put away between the
            // two — goes too, from its record.
            let mine = pending.filter { $0.belongs(to: currentAccountKey) }
            let unsent = WatchDownloads.shared.unsentBookEvents(except: Set(mine.map(\.itemId)))
            if !unsent.isEmpty {
                pending += unsent.map(stamped)
                persist()
            }
            guard !pending.isEmpty else { return }
            await flushOnce()
        } while flushAgain
    }

    private func flushOnce() async {
        let batch = pending
        if WatchLink.shared.isPhoneReachable, let reply = await WatchLink.shared.send(events: batch), reply.ok {
            // A phone that names what reached the server keeps the rest and
            // sends it when it can; they stay here too, so the watch's place
            // in a book isn't overwritten by the server's older one, and are
            // asked about again next time. An older phone took the lot.
            let delivered = reply.delivered.map(Set.init) ?? Set(batch.map(\.id))
            let settled = batch.filter { delivered.contains($0.id) }
            settle(settled)
            if !settled.isEmpty {
                lastRoute = "iPhone"
                lastFlushedAt = Date()
            }
            return
        }
        let client = JellyfinClient.shared
        // The watch's own route, asked and not assumed: the path monitor
        // says "down" all day on a real watch, and a list read through the
        // phone says nothing about whether a report would get through.
        guard client.isSignedIn, await client.checkDirect() else { return }
        // Another account's events wait for the phone, or for that account.
        for event in batch where event.belongs(to: currentAccountKey) {
            do {
                try await client.send(event)
                settle([event])
            } catch is CancellationError {
                return
            } catch APIError.server(let status, _) where (400..<500).contains(status) && ![401, 403, 408, 429].contains(status) {
                // The server won't ever take this one — the item is gone —
                // and keeping it would hold up everything behind it.
                WatchLog.error("link", "server refused an event for \(event.itemId) with \(status); dropping it")
                settle([event])
            } catch {
                // Whatever stopped this one stops the rest for now.
                WatchLink.log.error("direct sync failed: \(error.localizedDescription)")
                return
            }
        }
        lastRoute = "server"
        lastFlushedAt = Date()
    }

    #if DEBUG
    /// Unit tests only: nothing waiting, nothing sent.
    func testReset() {
        pending = []
        lastFlushedAt = nil
        lastRoute = nil
        persist()
    }
    #endif

    /// These have reached the server, or been found older than what it has.
    private func settle(_ done: [WatchProgressEvent]) {
        guard !done.isEmpty else { return }
        let ids = Set(done.map(\.id))
        pending.removeAll { ids.contains($0.id) }
        persist()
        // Only the signed-in account's: the records hold their listening,
        // and another account's event reaching the server says nothing of it.
        for event in done where event.isAudiobook && event.belongs(to: currentAccountKey) {
            WatchDownloads.shared.markSynced(itemId: event.itemId, through: event.at)
        }
    }
}

// MARK: - The link

@MainActor
@Observable
final class WatchLink: NSObject {
    static let shared = WatchLink()

    nonisolated static let log = Logger(subsystem: "scottai.FellyJin.watchkitapp", category: "link")

    private(set) var isActivated = false
    private(set) var isPhoneReachable = false
    /// A phone with Aquarium on it is paired: it can fetch for the watch,
    /// in reach or not — a queued transfer waits for it.
    private(set) var hasCompanion = false
    private(set) var lastPhoneContextAt: Date?
    private(set) var lastInventorySentAt: Date?

    // The remote — see Views/PhoneRemoteViews.swift.

    /// What the phone says it is playing, nil for nothing; `phonePlaybackAt`
    /// is when it last said. Nil too until the phone has answered at all.
    private(set) var phonePlayback: PhonePlaybackState?
    private(set) var phonePlaybackAt: Date?
    /// The cover of `phonePlayback`'s item, from the last state that
    /// carried one.
    private(set) var phoneArtwork: (itemId: String, image: UIImage)?
    /// A command on its way, or an ask for the state: the phone takes a
    /// moment to answer, and the buttons shouldn't look dead meanwhile.
    private(set) var remoteBusy = false
    /// Counts each ask that sets `remoteBusy`, so a timeout only ends its own.
    @ObservationIgnored private var busyAsk = 0
    private(set) var remoteError: String?
    /// The item whose cover has been asked for once already: an item with
    /// no cover at all would otherwise be asked for without end.
    private var artworkAskedFor: String?

    private var inventoryTask: Task<Void, Never>?
    private var revision = 0

    #if DEBUG
    /// Unit tests only: while non-nil, `send(_:)`, `remote(_:)` and
    /// `requestPlayback()` keep each message here instead of handing it to
    /// WatchConnectivity, and take the phone's reach from `testSetPhone`.
    @ObservationIgnored var testOutbox: [WatchMessage]?
    /// Unit tests only: the phone's answer to `send(events:)`, in place of
    /// WatchConnectivity's.
    @ObservationIgnored var testEventReply: (([WatchProgressEvent]) -> WatchReply?)?
    #endif
    /// When the newest context applied was built. The phone's revision
    /// restarts with each launch, so its clock is what orders them: the
    /// context the system kept from last time can land after a fresh one.
    private var lastContextSentAt = UserDefaults.standard.object(forKey: "phone_context_sent_at") as? Date

    private override init() {
        super.init()
    }

    func start() {
        wireClient()
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        WatchDownloads.shared.onChange = { [weak self] in self?.publishInventory() }
    }

    /// The client's two ways to the phone: a list read through it when the
    /// watch's own requests fail, and the sign-in asked for again when the
    /// server refuses the one it has.
    func wireClient() {
        JellyfinClient.shared.phoneRelay = { [weak self] path, account in
            await self?.relayGet(path, account: account)
        }
        JellyfinClient.shared.onSignInRefused = { [weak self] in
            WatchLog.note("link", "sign-in refused: asking the phone for it again")
            self?.requestContext()
        }
    }

    // MARK: Reading the server through the phone

    #if DEBUG
    /// Unit tests only: answers a relayed read in place of the phone — the
    /// message that would have gone, and the reply to it.
    @ObservationIgnored var testRelay: ((WatchMessage) async -> WatchReply?)?
    #endif
    /// Relayed reads that failed in a row. After a few the phone is left
    /// alone for a while: each is a wait somebody is looking at.
    @ObservationIgnored private var relayFailures = 0
    @ObservationIgnored private var relayRestsUntil = Date.distantPast
    #if DEBUG
    /// Unit tests only: a time for a context that is newer than any taken
    /// so far, and no further ahead than it has to be — a context dated
    /// well into the future would make every later test's look old.
    func testLaterThanAnyContext() -> Date {
        max(lastContextSentAt ?? .distantPast, Date()).addingTimeInterval(1)
    }

    /// Unit tests only: no relayed read has failed, and nothing answers one.
    func testResetRelay() {
        testRelay = nil
        relayFailures = 0
        relayRestsUntil = .distantPast
        wireClient()
    }
    #endif

    /// Read a path from the server through the phone, or nil when the phone
    /// is away, too old to do it, or couldn't either.
    func relayGet(_ path: String, account: WatchAccount) async -> Data? {
        guard WatchRelay.allows(path), Date() >= relayRestsUntil else { return nil }
        let id = UUID().uuidString
        var packed = Data()
        var piece = 0
        var count = 1
        while piece < count {
            let message = WatchMessage.relayGet(path: path, server: account.server, userId: account.userId, id: id, piece: piece)
            guard let reply = await ask(message, patience: piece == 0 ? 15 : 8), reply.ok, let body = reply.body else {
                relayFailures += 1
                if relayFailures >= 3 {
                    relayFailures = 0
                    relayRestsUntil = Date().addingTimeInterval(120)
                    WatchLog.note("link", "the phone couldn't read for the watch three times; leaving it be for two minutes")
                }
                return nil
            }
            packed.append(body)
            count = min(reply.pieces ?? 1, WatchRelay.mostPieces)
            piece += 1
        }
        relayFailures = 0
        return WatchRelay.unpack(packed)
    }

    /// One message that wants an answer, and the answer or nil.
    private func ask(_ message: WatchMessage, patience: TimeInterval) async -> WatchReply? {
        #if DEBUG
        if let testRelay { return await testRelay(message) }
        #endif
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<WatchReply?, Never>) in
            let done = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ reply: WatchReply?) {
                if done.withLock({ was in if was { return false }; was = true; return true }) { continuation.resume(returning: reply) }
            }
            WCSession.default.sendMessage(WatchSync.pack(message), replyHandler: { reply in
                finish(WatchSync.unpack(WatchReply.self, from: reply))
            }, errorHandler: { error in
                WatchLog.error("link", "the phone didn't answer a read: \(error.localizedDescription)")
                finish(nil)
            })
            Task {
                try? await Task.sleep(for: .seconds(patience))
                finish(nil)
            }
        }
    }

    // MARK: Phone → watch

    private func apply(_ dictionary: [String: Any]) {
        guard let context = WatchSync.unpack(PhoneContext.self, from: dictionary) else { return }
        apply(context)
    }

    /// Ask the phone for the sign-in and the plan now. The application
    /// context is what normally carries them; this covers a watch that
    /// missed it, and a phone that couldn't send it.
    func requestContext() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(WatchSync.pack(WatchMessage.requestContext), replyHandler: { reply in
            guard let answer = WatchSync.unpack(WatchReply.self, from: reply), let context = answer.context else { return }
            Task { @MainActor in self.apply(context) }
        }, errorHandler: { error in
            WatchLog.error("link", "context request failed: \(error.localizedDescription)")
        })
    }

    func apply(_ context: PhoneContext) {
        if let last = lastContextSentAt, context.sentAt < last {
            WatchLog.note("link", "ignoring an older context from the phone: revision \(context.revision), built \(context.sentAt.formatted(.iso8601))")
            return
        }
        lastContextSentAt = context.sentAt
        UserDefaults.standard.set(context.sentAt, forKey: "phone_context_sent_at")
        lastPhoneContextAt = Date()
        WatchLog.note("link", "context from the phone: revision \(context.revision), \(context.credentials == nil ? "signed out" : "signed in"), \(context.mirror.bookIds.count) books, \(context.mirror.playlistIds.count) playlists")
        let client = JellyfinClient.shared
        if let credentials = context.credentials {
            // What is playing is the last account's listening: stopped, and
            // noted as theirs, while they are still who is signed in.
            if WatchPlayer.shared.isActive, let listener = WatchDownloads.shared.listeningAccount,
               listener != "\(credentials.server)|\(credentials.userId)" {
                WatchLog.note("link", "another account signed in: what was playing is stopped")
                WatchPlayer.shared.stop()
            }
            client.install(credentials)
            // Before anything below starts a fetch.
            WatchDownloads.shared.notePermission(
                mayDownload: context.mayDownload, account: "\(credentials.server)|\(credentials.userId)"
            )
            // Somebody else's sign-in: the listening changes hands before
            // the plan, the queue or the server's places are acted on.
            WatchDownloads.shared.accountChanged()
        } else if client.isSignedIn {
            client.signOut()
        }
        WatchDownloads.shared.apply(plan: context.mirror)
        Task {
            await WatchSyncQueue.shared.flush()
            await WatchActions.refreshBookPositions()
        }
        publishInventory()
    }

    func handle(_ message: WatchMessage) {
        let downloads = WatchDownloads.shared
        switch message {
        case .deleteGroup(let kind, let id):
            downloads.delete(group: kind, id: id)
        case .deleteAll:
            downloads.deleteEverything()
        case .download(let request):
            Task { await downloads.download(request) }
        case .requestInventory:
            publishInventory(now: true)
        case .requestLogs:
            Task { await sendLogs() }
        case .fetchProgress(let itemId, let fraction):
            downloads.notePhoneProgress(itemId: itemId, fraction: fraction)
        case .fetchFailed(let itemId, let reason):
            downloads.phoneFailed(itemId: itemId, reason: reason)
        case .deleteWant(let request):
            downloads.deleteWant(request)
        case .cancelled(let itemId):
            // Cancelled by hand on the phone: the same as Cancel here.
            WatchLog.note("downloads", "\(itemId) cancelled on the phone")
            downloads.cancel(itemId)
        case .phonePlayback(let state):
            take(playback: state)
        case .progress, .fetch, .fetchMany, .cancelFetch, .playlistRemoved, .wantRemoved, .landed, .arrivedBad, .requestContext, .logs, .requestPlayback, .remote, .relayGet:
            break
        }
    }

    // MARK: The remote

    func take(playback state: PhonePlaybackState?) {
        phonePlaybackAt = Date()
        remoteError = nil
        guard let state else {
            phonePlayback = nil
            return
        }
        if let data = state.artwork, let image = UIImage(data: data) {
            phoneArtwork = (state.itemId, image)
        }
        var kept = state
        kept.artwork = nil
        phonePlayback = kept
        // A new item whose cover didn't come with it: ask for the lot, once.
        if phoneArtwork?.itemId != state.itemId, state.artwork == nil, artworkAskedFor != state.itemId {
            artworkAskedFor = state.itemId
            requestPlayback()
        }
    }

    /// Ask the phone what it is playing, now, in the reply.
    func requestPlayback() {
        #if DEBUG
        if testOutbox != nil {
            guard isPhoneReachable else { remoteError = "iPhone out of reach"; return }
            testOutbox?.append(.requestPlayback)
            return
        }
        #endif
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        guard WCSession.default.isReachable else {
            remoteError = "iPhone out of reach"
            return
        }
        remoteBusy = true
        endRemoteBusyIfUnanswered()
        WCSession.default.sendMessage(WatchSync.pack(WatchMessage.requestPlayback), replyHandler: { reply in
            let answer = WatchSync.unpack(WatchReply.self, from: reply)
            Task { @MainActor in
                self.remoteBusy = false
                guard let answer else { return }
                self.take(playback: answer.playback)
            }
        }, errorHandler: { error in
            WatchLog.error("link", "playback request failed: \(error.localizedDescription)")
            Task { @MainActor in
                self.remoteBusy = false
                self.remoteError = "The iPhone didn't answer"
            }
        })
    }

    /// WatchConnectivity may neither reply nor fail. Check Again doesn't wait
    /// on it past this.
    private func endRemoteBusyIfUnanswered() {
        busyAsk &+= 1
        let ask = busyAsk
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(15))
            guard remoteBusy, busyAsk == ask else { return }
            remoteBusy = false
            remoteError = "The iPhone didn't answer"
        }
    }

    /// Tell the phone's player to do something. Only ever a live message: a
    /// pause that arrived an hour late would be a surprise.
    func remote(_ command: RemoteCommand) {
        guard phoneTakesLiveMessages else {
            remoteError = "iPhone out of reach"
            return
        }
        remoteBusy = true
        busyAsk &+= 1
        remoteError = nil
        // What the phone will do, drawn now rather than when it says so.
        if var guess = phonePlayback {
            // Carried forward to now first. `at` moves to now below, and a
            // guess that kept the old position wound the clock back by
            // however long the track had played since the phone last said.
            let now = Date()
            guess.position = guess.position(now: now)
            switch command {
            case .play: guess.isPlaying = true
            case .pause: guess.isPlaying = false
            case .togglePlayPause: guess.isPlaying.toggle()
            case .seekTo(let seconds): guess.position = seconds
            case .seekBy(let delta): guess.position = max(0, guess.position + delta)
            case .setSpeed(let speed): guess.speed = speed
            case .next, .previous, .instantMix: break
            }
            guess.at = now
            phonePlayback = guess
        }
        #if DEBUG
        if testOutbox != nil {
            testOutbox?.append(.remote(command))
            remoteBusy = false
            return
        }
        #endif
        WCSession.default.sendMessage(WatchSync.pack(WatchMessage.remote(command)), replyHandler: { _ in
            Task { @MainActor in self.remoteBusy = false }
        }, errorHandler: { error in
            WatchLog.error("link", "remote command failed: \(error.localizedDescription)")
            Task { @MainActor in
                self.remoteBusy = false
                self.remoteError = "The iPhone didn't answer"
            }
        })
    }

    /// A live message can go now: the session is up and the phone in reach.
    /// (Unit tests: the reach `testSetPhone` gave.)
    private var phoneTakesLiveMessages: Bool {
        #if DEBUG
        if testOutbox != nil { return isPhoneReachable }
        #endif
        return WCSession.isSupported() && WCSession.default.activationState == .activated && WCSession.default.isReachable
    }

    /// The watch's log, as a file transfer: it goes in the background, in
    /// reach or not, and the phone keeps it under Settings → Apple Watch.
    private(set) var logsSentAt: Date?
    private(set) var logsSending = false

    func sendLogs() async {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, !logsSending else { return }
        logsSending = true
        defer { logsSending = false }
        WatchLog.note("link", "sending the log to the phone")
        guard let file = await WatchLog.export() else { return }
        // In reach, the log goes now, in pieces, and the phone answers each
        // one; away, or if a piece is refused, it goes as a file transfer,
        // which waits for the phone.
        if WCSession.default.isReachable, await sendLogsInline(file) {
            logsSentAt = Date()
            return
        }
        WCSession.default.transferFile(file, metadata: [WatchFileTransfer.kindKey: WatchFileTransfer.logsKind])
        logsSentAt = Date()
    }

    private func sendLogsInline(_ file: URL) async -> Bool {
        guard let raw = try? Data(contentsOf: file),
              let packed = try? (raw as NSData).compressed(using: .lzfse) as Data else { return false }
        let piece = 40 * 1024
        let count = max(1, (packed.count + piece - 1) / piece)
        let id = UUID().uuidString
        for index in 0..<count {
            let slice = packed.subdata(in: index * piece ..< min((index + 1) * piece, packed.count))
            let chunk = WatchLogChunk(id: id, name: file.lastPathComponent, index: index, count: count, data: slice)
            let ok = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                let done = OSAllocatedUnfairLock(initialState: false)
                func finish(_ ok: Bool) {
                    if done.withLock({ was in if was { return false }; was = true; return true }) { continuation.resume(returning: ok) }
                }
                WCSession.default.sendMessage(WatchSync.pack(WatchMessage.logs(chunk)), replyHandler: { reply in
                    finish(WatchSync.unpack(WatchReply.self, from: reply)?.ok ?? false)
                }, errorHandler: { error in
                    WatchLog.error("link", "log piece \(index + 1) of \(count) refused: \(error.localizedDescription)")
                    finish(false)
                })
                Task {
                    try? await Task.sleep(for: .seconds(20))
                    finish(false)
                }
            }
            guard ok else { return false }
        }
        WatchLog.note("link", "log sent in \(count) piece\(count == 1 ? "" : "s"), \(packed.count / 1024)KB packed from \(raw.count / 1024)KB")
        return true
    }

    /// A message for the phone: now when it is in reach, queued for its
    /// next wake otherwise. A fetch is always queued, so it survives both
    /// apps being put away.
    func send(_ message: WatchMessage) {
        #if DEBUG
        if testOutbox != nil { testOutbox?.append(message); return }
        #endif
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let payload = WatchSync.pack(message)
        // In reach, a message lands at once; away, a queued transfer waits
        // for the phone — and a message that fails on the way becomes one.
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil) { _ in WCSession.default.transferUserInfo(payload) }
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    // MARK: Watch → phone

    /// What is on the watch, as the application context: the latest is the
    /// only one that matters. Debounced, since a download landing writes
    /// the record twice and the cover once.
    func publishInventory(now: Bool = false) {
        inventoryTask?.cancel()
        inventoryTask = Task {
            if !now { try? await Task.sleep(for: .seconds(1.5)) }
            guard !Task.isCancelled else { return }
            guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
            revision += 1
            let context = WatchContext(
                revision: revision,
                inventory: WatchDownloads.shared.inventory(),
                awaitingPhone: WatchDownloads.shared.awaitingPhone,
                playlistIds: WatchDownloads.shared.playlists.map(\.id),
                wants: WatchDownloads.shared.wantStates(),
                partials: WatchDownloads.shared.partialsHeld,
                signedIn: JellyfinClient.shared.isSignedIn
            )
            do {
                try WCSession.default.updateApplicationContext(WatchSync.pack(context))
                lastInventorySentAt = Date()
            } catch {
                WatchLog.error("link", "inventory not sent: \(error.localizedDescription)")
            }
        }
    }

    /// Hand the phone these events and wait for its answer: which of them
    /// reached the server. Nil when it didn't answer.
    func send(events: [WatchProgressEvent]) async -> WatchReply? {
        #if DEBUG
        if let testEventReply { return testEventReply(events) }
        #endif
        guard WCSession.isSupported(), WCSession.default.isReachable else { return nil }
        let payload = WatchSync.pack(WatchMessage.progress(events))
        return await withCheckedContinuation { continuation in
            let done = OSAllocatedUnfairLock(initialState: false)
            func finish(_ reply: WatchReply?) {
                let first = done.withLock { was in
                    if was { return false }
                    was = true
                    return true
                }
                if first { continuation.resume(returning: reply) }
            }
            WCSession.default.sendMessage(payload, replyHandler: { reply in
                finish(WatchSync.unpack(WatchReply.self, from: reply))
            }, errorHandler: { error in
                WatchLog.error("link", "phone did not take events: \(error.localizedDescription)")
                finish(nil)
            })
            // WatchConnectivity times a reply out on its own, but not quickly.
            // The phone answers once the server has the events, or after
            // about ten seconds of trying.
            Task {
                try? await Task.sleep(for: .seconds(15))
                finish(nil)
            }
        }
    }
}

#if DEBUG
// MARK: - Unit-test seams (DEBUG only; nothing here runs unless a test sets it)

extension WatchLink {
    /// Unit tests only: the phone's reach and its app, as if WatchConnectivity
    /// had said so. See WatchTests.
    func testSetPhone(reachable: Bool, companion: Bool) {
        isPhoneReachable = reachable
        hasCompanion = companion
    }
}
#endif

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        let reachable = session.isReachable
        let companion = session.isCompanionAppInstalled
        WatchLog.note("link", "session \(activationState == .activated ? "activated" : "not activated (\(activationState.rawValue))")\(error.map { ": \($0.localizedDescription)" } ?? ""), phone \(reachable ? "in reach" : "away"), companion \(companion ? "installed" : "missing")")
        Task { @MainActor in
            isActivated = activationState == .activated
            isPhoneReachable = reachable
            hasCompanion = companion && !WatchTestMode.ignoresCompanion
            if !context.isEmpty { apply(context) }
            if reachable { requestContext() }
            publishInventory(now: true)
            WatchDownloads.shared.pump()
        }
    }

    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        let companion = session.isCompanionAppInstalled
        Task { @MainActor in
            hasCompanion = companion && !WatchTestMode.ignoresCompanion
            WatchDownloads.shared.pump()
        }
    }

    /// A file from the phone: an item it fetched for the watch. Moved into
    /// the item's folder here and now — the system deletes it when this
    /// returns — and then measured before it is believed.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        if file.metadata?[WatchFileTransfer.kindKey] as? String == WatchFileTransfer.playlistKind {
            // Read now: the system deletes the file when this returns.
            guard let data = try? Data(contentsOf: file.fileURL),
                  let contents = try? JSONDecoder().decode(WatchPlaylistContents.self, from: data) else {
                WatchLog.error("link", "a playlist from the phone would not read")
                return
            }
            WatchLog.note("link", "playlist \(contents.id) from the phone: \(contents.songs.count) songs")
            Task { @MainActor in WatchDownloads.shared.receivedFromPhone(playlist: contents) }
            return
        }
        if file.metadata?[WatchFileTransfer.kindKey] as? String == WatchFileTransfer.downloadKind {
            guard let data = try? Data(contentsOf: file.fileURL),
                  let contents = try? JSONDecoder().decode(WatchDownloadContents.self, from: data) else {
                WatchLog.error("link", "a download from the phone would not read")
                return
            }
            WatchLog.note("link", "download of \(contents.request.kind.rawValue) \(contents.request.id) from the phone: \(contents.items.count) items")
            Task { @MainActor in WatchDownloads.shared.keep(contents.request, items: contents.items) }
            return
        }
        if file.metadata?[WatchFileTransfer.kindKey] as? String == WatchFileTransfer.booksKind {
            guard let data = try? Data(contentsOf: file.fileURL),
                  let contents = try? JSONDecoder().decode(WatchBooksContents.self, from: data) else {
                WatchLog.error("link", "the books from the phone would not read")
                return
            }
            WatchLog.note("link", "\(contents.books.count) books in progress from the phone")
            Task { @MainActor in WatchDownloads.shared.receivedFromPhone(books: contents) }
            return
        }
        guard let itemId = file.metadata?[WatchFileTransfer.itemKey] as? String else {
            WatchLog.error("link", "a file with no item id arrived from the phone: \(String(describing: file.metadata))")
            return
        }
        switch Self.receive(file.fileURL, metadata: file.metadata, itemId: itemId, folder: WatchDownloads.folder(itemId)) {
        case .whole(let destination, let bytes):
            Task { @MainActor in
                await WatchDownloads.shared.receivedFromPhone(itemId: itemId, at: destination, bytes: bytes)
            }
        case .waiting(let partial):
            Task { @MainActor in WatchDownloads.shared.phoneStillAtIt(itemId, partial: partial) }
        case .bad(let send, let piece, let reason):
            // Said at once, so the phone sends that much again while the
            // rest of the send is still coming.
            Task { @MainActor in
                WatchDownloads.shared.phoneStillAtIt(itemId)
                WatchLink.shared.send(.arrivedBad(itemId: itemId, send: send, piece: piece, reason: reason))
            }
        }
    }

    /// What became of a file the phone handed over.
    enum Arrival: Equatable {
        /// All of it is here, set down in the item's folder under a name of
        /// its own, for the store to measure.
        case whole(URL, bytes: Int64)
        /// A piece, kept; more are to come.
        case waiting(WatchPartial?)
        /// It didn't survive: the wrong checksum, or it couldn't be kept.
        case bad(send: String?, piece: Int?, reason: String)
    }

    /// Take one transfer's file — a whole item, or a piece of one — into
    /// the item's folder. Its checksum is checked first when the phone sent
    /// one: a piece that changed on the way is refused here, alone, rather
    /// than joined into a file that then measures wrong and is thrown away
    /// whole. Apart from the session's delegate so the tests can hand files
    /// in any order, twice, or spoiled.
    nonisolated static func receive(_ file: URL, metadata m: [String: Any]?, itemId: String, folder: URL) -> Arrival {
        pieceLock.lock()
        defer { pieceLock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let send = m?[WatchFileTransfer.sendKey] as? String
        let index = m?[WatchFileTransfer.pieceKey] as? Int
        if let expected = m?[WatchFileTransfer.shaKey] as? String, !expected.isEmpty {
            let found = WatchFileTransfer.sha256(of: file)
            if found != expected {
                WatchLog.error("link", "\(index.map { "piece \($0 + 1)" } ?? "the file") for \(itemId) arrived changed: checksum \(found?.prefix(8) ?? "unread") not \(expected.prefix(8))")
                try? fm.removeItem(at: file)
                // A small file that went whole is piece 0 of one, with no
                // send: that much goes again. No piece at all is kept for a
                // whole file that measured short — see `WatchMessage.arrivedBad`.
                return .bad(send: send, piece: index ?? 0, reason: "It arrived changed")
            }
        }
        // The server's own file keeps its type: an .mp3 named .m4a won't open.
        let ext = (m?[WatchFileTransfer.extensionKey] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "m4a"
        // Set down beside whatever is already here, not over it: the store
        // decides whether it is wanted, and a song already complete keeps
        // the file it has. Cleared out first, it was left with none.
        // A name of its own, so two deliveries of the same item at once don't
        // remove each other's file before it is moved.
        let destination = folder.appendingPathComponent("\(receivedPrefix)\(UUID().uuidString).\(ext)")
        // Noted before the file is there: launch's sweep of files left
        // unfiled by an earlier run must not take this one for one of them.
        noteReceived(destination)
        let source: URL
        if let send {
            switch takePiece(file, metadata: m, send: send, itemId: itemId, folder: folder) {
            case .whole(let whole): source = whole
            case .partial(let partial): return .waiting(partial)
            case .refused(let reason): return .bad(send: send, piece: index ?? 0, reason: reason)
            }
        } else {
            WatchLog.note("link", "file for \(itemId) arrived from the phone")
            source = file
        }
        do {
            try fm.moveItem(at: source, to: destination)
        } catch {
            WatchLog.error("link", "couldn't keep the phone's file: \(error.localizedDescription), \(WatchLog.disk)")
            return .bad(send: send, piece: index ?? 0, reason: "The watch couldn't keep it")
        }
        removeIncoming(in: folder)
        let bytes = ((try? fm.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return .whole(destination, bytes: bytes)
    }

    /// What a whole file is called until the store files it. One still
    /// under this name at the next launch was never filed — see
    /// `WatchDownloads.adopt`.
    nonisolated static let receivedPrefix = "received-"
    /// The whole files set down in this run, by path.
    private nonisolated static let receivedNow = OSAllocatedUnfairLock(initialState: Set<String>())
    /// One transfer's file at a time is taken into a folder: the session
    /// hands them over one by one, but a parked piece is also joined from
    /// the store — see `joinParked`.
    private nonisolated static let pieceLock = NSLock()

    private nonisolated static func noteReceived(_ url: URL) {
        receivedNow.withLock { _ = $0.insert(url.standardizedFileURL.path) }
    }

    /// Whether a whole file was set down by this run, and so is on its way
    /// to the store already.
    nonisolated static func receivedThisRun(_ url: URL) -> Bool {
        receivedNow.withLock { $0.contains(url.standardizedFileURL.path) }
    }

    #if DEBUG
    /// Unit tests only: as if the app had been started again.
    nonisolated static func testForgetReceived() { receivedNow.withLock { $0 = [] } }
    #endif

    enum PieceResult: Equatable {
        case whole(URL)
        case partial(WatchPartial?)
        case refused(String)
    }

    /// One piece of a file the phone sent in pieces. It joins the send's
    /// partial file when its turn comes — pieces mostly arrive in order,
    /// and one that doesn't waits beside it — so nothing is copied whole at
    /// the end. The finished file, once the last piece is in.
    ///
    /// A send's name is the same each time the phone sends the same file,
    /// so a send started again carries on into the partial already here: a
    /// piece that is in place already is dropped, and only what was missing
    /// has to cross.
    nonisolated static func takePiece(_ file: URL, metadata m: [String: Any]?, send: String, itemId: String, folder: URL) -> PieceResult {
        guard let index = m?[WatchFileTransfer.pieceKey] as? Int,
              let count = m?[WatchFileTransfer.piecesKey] as? Int, count > 0, index >= 0, index < count,
              let pieceBytes = (m?[WatchFileTransfer.pieceBytesKey] as? NSNumber)?.int64Value, pieceBytes > 0 else {
            WatchLog.error("link", "a piece for \(itemId) arrived without its place: \(String(describing: m))")
            return .refused("A piece arrived without its place")
        }
        let total = (m?[WatchFileTransfer.bytesKey] as? NSNumber)?.int64Value ?? 0
        let fm = FileManager.default
        let incoming = folder.appendingPathComponent("incoming-\(send)", isDirectory: true)
        // A send left behind — cancelled, or overtaken by another — goes
        // once it has sat for an hour.
        for other in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where other.lastPathComponent.hasPrefix("incoming-") && other.lastPathComponent != incoming.lastPathComponent {
            let at = (try? other.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(at) > 60 * 60 { try? fm.removeItem(at: other) }
        }
        try? fm.createDirectory(at: incoming, withIntermediateDirectories: true)
        // The send's shape, kept beside it: what is held can then be told
        // from the folder alone, after a relaunch.
        // The file's type goes last, and is not a number: `held` reads the
        // three numbers and is the same with it or without.
        let shape = incoming.appendingPathComponent("shape")
        if !fm.fileExists(atPath: shape.path) {
            let ext = (m?[WatchFileTransfer.extensionKey] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "m4a"
            try? Data("\(pieceBytes) \(count) \(total) \(ext)".utf8).write(to: shape, options: .atomic)
        }
        let partial = incoming.appendingPathComponent("partial")
        if !fm.fileExists(atPath: partial.path) { fm.createFile(atPath: partial.path, contents: nil) }
        guard let out = try? FileHandle(forWritingTo: partial) else {
            return .refused("The watch couldn't keep it")
        }
        defer { try? out.close() }
        // What is in already: whole pieces only. A write cut short by a
        // kill is trimmed back and done again from its piece, which is
        // removed only once it is in.
        var size = Int64((try? out.seekToEnd()) ?? 0)
        var next: Int
        if total > 0, size == total {
            next = count
        } else {
            if size % pieceBytes != 0 {
                size -= size % pieceBytes
                try? out.truncate(atOffset: UInt64(size))
            }
            next = Int(size / pieceBytes)
        }
        if index < next {
            // In place already: this send was started again, or the piece
            // was sent twice.
            try? fm.removeItem(at: file)
        } else {
            let piece = incoming.appendingPathComponent("\(index).part")
            try? fm.removeItem(at: piece)
            do {
                try fm.moveItem(at: file, to: piece)
            } catch {
                WatchLog.error("link", "couldn't keep piece \(index + 1) of \(count) for \(itemId): \(error.localizedDescription), \(WatchLog.disk)")
                return .refused("The watch couldn't keep it")
            }
        }
        guard joinWaiting(in: incoming, onto: out, from: &next, count: count, pieceBytes: pieceBytes, itemId: itemId) else {
            // The piece is still here, parked; it joins when there is
            // room — see `joinParked`. Nothing for the phone to send again.
            return .partial(held(in: incoming, itemId: itemId))
        }
        WatchLog.note("link", "piece \(index + 1) of \(count) for \(itemId) arrived, \(next) in place, \(WatchLog.memory)")
        return next == count ? .whole(partial) : .partial(held(in: incoming, itemId: itemId))
    }

    /// Join the pieces waiting beside a send onto its partial file, in
    /// order from `next`, as far as they go. False when one couldn't be
    /// written — the disk is full — and it is left parked, the partial cut
    /// back to whole pieces.
    private nonisolated static func joinWaiting(in incoming: URL, onto out: FileHandle, from next: inout Int, count: Int, pieceBytes: Int64, itemId: String) -> Bool {
        let fm = FileManager.default
        while next < count {
            let waiting = incoming.appendingPathComponent("\(next).part")
            guard fm.fileExists(atPath: waiting.path), let input = try? FileHandle(forReadingFrom: waiting) else { break }
            var ok = true
            while let data = try? input.read(upToCount: 1024 * 1024), !data.isEmpty {
                guard (try? out.write(contentsOf: data)) != nil else { ok = false; break }
            }
            try? input.close()
            guard ok else {
                try? out.truncate(atOffset: UInt64(Int64(next) * pieceBytes))
                WatchLog.error("link", "couldn't add piece \(next + 1) of \(count) for \(itemId), \(WatchLog.disk)")
                return false
            }
            try? fm.removeItem(at: waiting)
            next += 1
        }
        return true
    }

    /// The pieces parked beside an item's newest send, joined now that
    /// there may be room. `.whole` when that completed the file, set down
    /// as `receive` would have; `.waiting` with what is held when it
    /// didn't; nil when there is no send to look at.
    ///
    /// A piece is parked when its turn came with the disk full. It used to
    /// join only as another piece of the send arrived, so one parked last —
    /// every piece across, the phone waiting to hear the file had landed —
    /// was never joined at all.
    nonisolated static func joinParked(itemId: String, folder: URL) -> Arrival? {
        pieceLock.lock()
        defer { pieceLock.unlock() }
        let fm = FileManager.default
        let dirs = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("incoming-") }
        let newest = dirs.max { a, b in
            let x = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let y = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return x < y
        }
        guard let incoming = newest,
              let shape = try? String(contentsOf: incoming.appendingPathComponent("shape"), encoding: .utf8) else { return nil }
        let words = shape.split(separator: " ").map(String.init)
        let numbers = words.compactMap { Int64($0) }
        guard numbers.count == 3, numbers[0] > 0, numbers[1] > 0 else { return nil }
        let (pieceBytes, count, total) = (numbers[0], Int(numbers[1]), numbers[2])
        // A send begun by a build that didn't write the type down was an
        // .m4a far more often than not.
        let ext = words.count > 3 ? words[3] : "m4a"
        let partial = incoming.appendingPathComponent("partial")
        guard let out = try? FileHandle(forWritingTo: partial) else { return nil }
        var size = Int64((try? out.seekToEnd()) ?? 0)
        var next: Int
        if total > 0, size == total {
            next = count
        } else {
            if size % pieceBytes != 0 {
                size -= size % pieceBytes
                try? out.truncate(atOffset: UInt64(size))
            }
            next = Int(size / pieceBytes)
        }
        let joined = joinWaiting(in: incoming, onto: out, from: &next, count: count, pieceBytes: pieceBytes, itemId: itemId)
        try? out.close()
        guard joined, next == count else { return .waiting(held(in: incoming, itemId: itemId)) }
        let destination = folder.appendingPathComponent("\(receivedPrefix)\(UUID().uuidString).\(ext)")
        noteReceived(destination)
        do {
            try fm.moveItem(at: partial, to: destination)
        } catch {
            WatchLog.error("link", "couldn't keep the joined file for \(itemId): \(error.localizedDescription), \(WatchLog.disk)")
            return .waiting(held(in: incoming, itemId: itemId))
        }
        removeIncoming(in: folder)
        let bytes = ((try? fm.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? 0
        WatchLog.note("link", "the parked pieces for \(itemId) are joined: \(count) in place")
        return .whole(destination, bytes: bytes)
    }

    /// What a send's folder holds, read from the folder alone.
    nonisolated static func held(in incoming: URL, itemId: String) -> WatchPartial? {
        let name = incoming.lastPathComponent
        guard name.hasPrefix("incoming-") else { return nil }
        let fm = FileManager.default
        guard let shape = try? String(contentsOf: incoming.appendingPathComponent("shape"), encoding: .utf8) else { return nil }
        let numbers = shape.split(separator: " ").compactMap { Int64($0) }
        guard numbers.count == 3, numbers[0] > 0 else { return nil }
        let size = ((try? fm.attributesOfItem(atPath: incoming.appendingPathComponent("partial").path))?[.size] as? NSNumber)?.int64Value ?? 0
        let inPlace = numbers[2] > 0 && size == numbers[2] ? Int(numbers[1]) : Int(size / numbers[0])
        let parked = ((try? fm.contentsOfDirectory(atPath: incoming.path)) ?? [])
            .filter { $0.hasSuffix(".part") }
            .compactMap { Int($0.dropLast(5)) }
            .filter { $0 >= inPlace }
            .sorted()
        return WatchPartial(itemId: itemId, send: String(name.dropFirst("incoming-".count)), inPlace: inPlace, parked: parked)
    }

    /// The newest send in pieces an item's folder holds part of, if any.
    nonisolated static func heldSend(in folder: URL, itemId: String) -> WatchPartial? {
        let dirs = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("incoming-") }
        let newest = dirs.max { a, b in
            let x = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let y = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return x < y
        }
        return newest.flatMap { held(in: $0, itemId: itemId) }
    }

    /// Whatever sends in pieces an item still has on the go.
    nonisolated static func removeIncoming(in folder: URL) {
        for other in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where other.lastPathComponent.hasPrefix("incoming-") {
            try? FileManager.default.removeItem(at: other)
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in
            isPhoneReachable = reachable
            if reachable {
                remoteError = nil
                if WatchMode.shared.source == .phone { requestPlayback() }
                requestContext()
                WatchDownloads.shared.pump()
                await WatchSyncQueue.shared.flush()
                await WatchActions.refreshBookPositions()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in apply(applicationContext) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let message = WatchSync.unpack(WatchMessage.self, from: userInfo) else { return }
        Task { @MainActor in handle(message) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let decoded = WatchSync.unpack(WatchMessage.self, from: message) else { return }
        Task { @MainActor in handle(decoded) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let decoded = WatchSync.unpack(WatchMessage.self, from: message) else {
            replyHandler(WatchSync.pack(WatchReply(ok: false, note: "unreadable")))
            return
        }
        Task { @MainActor in
            handle(decoded)
            replyHandler(WatchSync.pack(WatchReply(ok: true)))
        }
    }
}
