//  The iPhone's side of the Apple Watch app.
//
//  Three jobs. It hands the watch the sign-in and the mirror plan — the
//  audiobooks in progress and the playlists picked for the watch — as the
//  application context, so the watch has them whenever it next wakes. It
//  takes the watch's listening and tells the server, exactly the way the
//  phone's own offline sync does, and keeps what it couldn't send until the
//  server is back. And it keeps the watch's storage list, so Settings can
//  show what is on the watch and take things off it from here.
//
//  See Shared/WatchSyncTypes.swift for the vocabulary. iPhone only: an iPad
//  and a Mac have no watch.

#if os(iOS)

import AVFoundation
import BackgroundTasks
import Foundation
import Observation
import WatchConnectivity
import os
import OSLog
import UIKit

@MainActor
@Observable
final class WatchLink: NSObject {
    static let shared = WatchLink()

    nonisolated static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "watch")

    private(set) var isPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var isReachable = false
    private(set) var isActivated = false
    /// What the watch last said it holds.
    private(set) var inventory: WatchInventory?
    /// The playlists the watch keeps, however they were asked for — on the
    /// watch, from here, or by the plan. Kept across launches.
    private(set) var watchPlaylistIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "watch_kept_playlists") ?? [])
    private(set) var inventoryAt: Date?
    /// Everything "Download to Apple Watch" was tapped for and not since
    /// taken off: the list the watch is checked against — see
    /// `WatchMirrorPlan.wants`. Kept across launches, sent with every plan.
    private(set) var wants: [WatchWant] = []
    /// Where each want stands, as the watch last said, by its key.
    private(set) var wantStates: [String: WatchWantState] = [:]
    private(set) var wantsReportedAt: Date?
    private var inventoryAskedAt: Date?
    private(set) var watchSignedIn = false
    private(set) var lastContextSentAt: Date?
    /// Listening the watch handed over that the server hasn't taken yet.
    private(set) var pendingEvents: [WatchProgressEvent] = []
    private(set) var lastForwardedAt: Date?
    /// The last few hundred events settled — sent, or found older than what
    /// the server had — so one the watch sends again, having not heard, is
    /// answered as done rather than sent twice.
    private var settledIds: [UUID] = UserDefaults.standard.array(forKey: "watch_forward_settled")?
        .compactMap { ($0 as? String).flatMap(UUID.init(uuidString:)) } ?? []
    /// When the newest position sent for each book was heard: an older one
    /// arriving late isn't sent over it.
    private var lastSentAt: [String: Date] = (UserDefaults.standard.dictionary(forKey: "watch_forward_last_sent") as? [String: Date]) ?? [:]
    private var forwardRetry: Task<Void, Never>?

    /// Items the watch has asked for, in the order asked, waiting their
    /// turn. Kept across launches.
    private(set) var fetchQueue: [String] = []
    /// The fetches running now, oldest first: up to `fetchWindow` of them,
    /// and at most one long item — a book — among them.
    private(set) var fetching: [String] = []
    /// Files fetched and handed to WatchConnectivity, still on their way.
    private(set) var transferring: [String] = []
    /// Everything the watch asked the phone for, as Settings shows it: the
    /// download from the server, then the send to the watch. Kept across
    /// launches; finished rows go after a day.
    private(set) var relayItems: [RelayItem] = []

    /// The Transfers page in a line, counted in its rows: "4 on the way ·
    /// 1 failed". Every place that sums up the watch says it this way, so
    /// the number can be checked against the page it leads to. Nil when the
    /// page would be empty.
    var transfersSummary: String? {
        let moving = relayItems.filter { !$0.stage.isFinished }.count
        let stuck = relayItems.filter(\.isStuck).count
        let failed = relayItems.filter { $0.stage == .failed }.count
        var parts: [String] = []
        if moving > 0 { parts.append("\(moving.formatted()) on the way") }
        if stuck > 0 { parts.append("\(stuck.formatted()) not moving") }
        if failed > 0 { parts.append("\(failed.formatted()) failed") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var started = false
    /// Kept across launches, so the watch's log reads in the order sent.
    private var revision = UserDefaults.standard.integer(forKey: "watch_context_revision")
    private var contextTask: Task<Void, Never>?
    private var forwardTask: Task<Void, Never>?
    @ObservationIgnored nonisolated private let taskMap = OSAllocatedUnfairLock(initialState: [Int: String]())
    /// Made when first asked for, not in init: a background session is a
    /// round trip to the download daemon and the replay of every event it
    /// held, and init runs inside the app's own. Every use is on the main
    /// actor; the delegate callbacks are handed the session.
    @ObservationIgnored private lazy var fetchSession: URLSession = {
        // A background session: a ten-hour book is minutes of transcode,
        // and the phone is in a pocket for most of them.
        let config = URLSessionConfiguration.background(withIdentifier: Self.fetchSessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.timeoutIntervalForResource = 6 * 60 * 60
        config.httpMaximumConnectionsPerHost = Self.fetchWindow
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()
    /// One per wake the system is waiting to hear is done.
    private var fetchCompletions: [() -> Void] = []
    /// From `start` until the relay session's live tasks have been placed
    /// (`rejoinFetches`): nothing is started meanwhile. A fetch still
    /// running in the session is in neither `fetching` nor the queue until
    /// then, and the watch asking for it in that moment — it asks again
    /// whenever the phone comes into reach — started a second download of
    /// the same item beside the first.
    private var awaitingRejoin = false
    /// Fetched and being measured. After a relaunch such an item is in
    /// neither `fetching` nor the queue, and must not be fetched again.
    private var landing: Set<String> = []
    /// When each item's progress last went to the watch.
    private var lastProgressSentAt: [String: Date] = [:]
    /// Which start of `fetching` is current: a cancel, or a second ask for
    /// the same item, leaves an earlier start's lookup nothing to do.
    private var fetchTokens: [String: UUID] = [:]
    /// The items the running and deferred fetches are for, as the server
    /// described them: a book put back to wait for another is known to be
    /// one without asking again.
    private var fetchItems: [String: BaseItem] = [:]
    /// The long item being fetched, if one is.
    private var longFetch: String?
    /// Landings being measured and fetches being started: a background wake
    /// is held until they are done, or the app is put back to sleep with the
    /// next download never started.
    private var settling = 0
    /// Expected bytes by item, for a transcode that comes with no length.
    private var fetchEstimates: [String: Int64] = [:]
    /// The send in pieces running for each item, so a piece of an earlier
    /// one, cancelled or overtaken, can't finish or fail the current one.
    private var currentSend: [String: String] = [:]
    /// Tries at each piece that failed on its way, by "item#piece". A piece
    /// is sent again alone; only when it keeps failing is the send restarted.
    private var pieceTries: [String: Int] = [:]
    private static let pieceTryLimit = 3
    /// When the watch was last known to be awake: the clock on its newest
    /// context, or a message from it arriving. A send that hasn't moved
    /// since before then isn't waiting for a watch out of reach.
    private(set) var watchHeardAt: Date?
    /// What the watch says it holds of sends in pieces, by item.
    private var watchPartials: [String: WatchPartial] = [:]
    /// Wakes the queue when the next retry falls due.
    private var retryWake: Task<Void, Never>?
    /// A send with nothing new for `RelayItem.stuckAfter`, then twice that
    /// each time it is started again, up to this.
    private static let stuckLongest: TimeInterval = 2 * 60 * 60
    /// A send this quiet is started again whether or not the watch has
    /// been heard from.
    private static let stuckWhatever: TimeInterval = 12 * 60 * 60
    /// How many times a fetch that failed for a passing reason — a stall,
    /// a dropped line, a server error — is tried again before the watch is
    /// told the phone has given up.
    private static let fetchRetryLimit = 6
    /// Files fetched and not yet confirmed on the watch are kept; past
    /// this many bytes of them, nothing more is fetched until some land.
    /// A long playlist asked for with the watch away would otherwise fill
    /// the phone with every song of it.
    private static let stagingCap: Int64 = 1536 * 1024 * 1024
    private var saidStagingFull = false
    /// A row sent and never confirmed is let go after this long.
    private static let confirmPatience: TimeInterval = 48 * 60 * 60
    private var catchUpRegistered = false
    nonisolated static let catchUpIdentifier = "scottai.FellyJin.watchrelay.catchup"
    /// Phone-only metadata on a transfer: which start of the send it
    /// belongs to. The send's own name is the same every time a file is
    /// sent, so the watch can carry on from what it holds; this tells a
    /// piece of an earlier start, cancelled, from the current one.
    nonisolated private static let attemptKey = "attempt"

    #if DEBUG
    /// Unit tests only: while non-nil, files that would be handed to
    /// WatchConnectivity are kept here instead, to be finished or failed
    /// by `testFinish`, and sends don't wait for a session.
    @ObservationIgnored var testTransfers: [(file: URL, metadata: [String: Any])]?
    /// Unit tests only: messages for the watch, kept instead of sent.
    @ObservationIgnored var testOutbox: [WatchMessage]?
    #endif

    /// How long before try `tries + 1`: a minute, doubling, up to an hour.
    static func backoff(_ tries: Int) -> TimeInterval {
        min(60 * 60, 60 * pow(2, Double(max(0, tries - 1))))
    }
    /// Reports how far the files handed to WatchConnectivity have got.
    private var transferProgressTask: Task<Void, Never>?
    /// Watches the running fetch for a download that has stopped moving.
    private var stallTask: Task<Void, Never>?
    /// The running fetch's byte count when it last moved.
    private var lastMovement: [String: (bytes: Int64, at: Date)] = [:]
    /// The last tenth of a download written to the log, by item.
    private var loggedTenth: [String: Int] = [:]
    /// Restarts after a stall, by item; the third stall fails it.
    private var stallRestarts: [String: Int] = [:]
    /// Pick-ups after an interruption, by item: a dropped connection, the
    /// app closed from the switcher. Each carries on from where the last
    /// stopped when the server allows it; the sixth fails the item.
    private var resumes: [String: Int] = [:]
    private static let resumeLimit = 5
    /// When the stall watch last looked. A gap means the app was asleep and
    /// nothing was watching: the bytes' clock starts again rather than
    /// reading the sleep as a stall.
    private var stallCheckedAt: Date?
    /// A download with no new bytes for this long is started again.
    private static let stallLimit: TimeInterval = 3 * 60
    /// How many fetches run at once. All of them are the background
    /// session's, so they carry on with the app asleep; one at a time, the
    /// app had to be woken between each, and iOS wakes an app for its
    /// downloads less and less often the more it asks — the queue stalled
    /// whenever the app wasn't open.
    private static let fetchWindow = 6
    /// An item this long is a book, or like one: the server encodes it for
    /// minutes, and only one goes at a time.
    private static let longSeconds: Double = 20 * 60

    private static func isLong(_ item: BaseItem) -> Bool { item.runtimeSeconds >= longSeconds }

    /// The watch sees one bar for an item it asked the phone for: the
    /// server's download fills the first half, the send to the watch the rest.
    private static let fetchShare = 0.5

    nonisolated static let fetchSessionIdentifier = "scottai.FellyJin.watchrelay"

    var isAvailable: Bool {
        #if DEBUG
        if TestRuntime.isUITest, TestLaunch.bool(TestLaunch.watchPaired) == true { return true }
        #endif
        return WCSession.isSupported() && isPaired && isWatchAppInstalled
    }

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: "watch_forward_pending"),
           let saved = try? JSONDecoder().decode([WatchProgressEvent].self, from: data) {
            pendingEvents = saved
        }
        fetchQueue = UserDefaults.standard.stringArray(forKey: "watch_fetch_queue") ?? []
        if let data = UserDefaults.standard.data(forKey: "watch_wants"),
           let saved = try? JSONDecoder().decode([WatchWant].self, from: data) {
            wants = saved
        }
        if let data = UserDefaults.standard.data(forKey: "watch_want_states"),
           let saved = try? JSONDecoder().decode([String: WatchWantState].self, from: data) {
            wantStates = saved
        }
        if let data = UserDefaults.standard.data(forKey: "watch_relay_items"),
           let saved = try? JSONDecoder().decode([RelayItem].self, from: data) {
            relayItems = saved.filter { $0.stage != .delivered && (!$0.stage.isFinished || Date().timeIntervalSince($0.updatedAt) < 24 * 60 * 60) }
        }
        if let data = UserDefaults.standard.data(forKey: "watch_fetch_tasks"),
           let saved = try? JSONDecoder().decode([Int: String].self, from: data) {
            taskMap.withLock { $0 = saved }
        }
    }

    /// Called once at launch.
    func start() {
        guard !started, WCSession.isSupported() else { return }
        started = true
        Launch.mark("watch start")
        let session = WCSession.default
        session.delegate = self
        session.activate()
        // After the first frame — this is what makes the relay session, see
        // `fetchSession`. A fetch the last run left is picked up a moment
        // later than it was; the watch's own session is already activating.
        awaitingRejoin = true
        Launch.afterFirstFrame { [self] in
            Launch.mark("watch fetches rejoined")
            rejoinFetches()
        }
        // The watch's remote — see Core/WatchRemote.swift.
        WatchRemote.shared.start()
        registerCatchUp()
        Launch.mark("watch started")
    }

    /// The system woke the app for the relay session's events.
    func handleFetchEvents(completion: @escaping () -> Void) {
        fetchCompletions.append(completion)
        _ = fetchSession
    }

    /// The session's events are in. The system is told only once what they
    /// set going has settled — the files measured and handed to the watch,
    /// the next fetches started — so the queue keeps moving while the app
    /// is asleep.
    private func releaseFetchWake() {
        guard !fetchCompletions.isEmpty else { return }
        let completions = fetchCompletions
        fetchCompletions = []
        let completion = { for done in completions { done() } }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            for _ in 0..<80 where settling > 0 { try? await Task.sleep(for: .milliseconds(250)) }
            if settling > 0 { Self.log.notice("relay wake let go with \(self.settling) things unsettled") }
            completion()
        }
    }

    /// Coming forward: anything waiting starts now, while tasks started are
    /// the app's own and not the system's to put off.
    func resumeFetches() {
        pumpFetches()
    }

    /// Coming forward, and at launch: the watch is sent the plan again,
    /// which it checks itself against, and asked what it holds, so the
    /// list here is brought up to date and anything it reports missing is
    /// sent again — see `reconcileWants`. A watch asleep gets both at its
    /// next wake. Asked at most every few minutes.
    func checkWatch() {
        // Not held for `isAvailable`: at launch the session hasn't said yet
        // whether a watch is there, and each send below checks for itself.
        sendContext()
        if inventoryAskedAt.map({ Date().timeIntervalSince($0) > 3 * 60 }) ?? true {
            inventoryAskedAt = Date()
            requestInventory()
        }
        // What the watch reported last time it spoke, acted on now in case
        // it says nothing new: a want it had no contents for is sent again.
        reconcileWants()
        resumeIdleSends()
        checkStuckSends()
    }

    // MARK: - Phone → watch

    /// Send the sign-in and the plan. Debounced: a sign-in writes the
    /// session and the accounts list in one breath.
    func sendContext(now: Bool = false) {
        contextTask?.cancel()
        contextTask = Task {
            if !now { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            await pushContext()
        }
    }

    private func pushContext() async {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        // Whoever is signed in now may be who a held fetch was waiting for.
        pumpFetches()
        guard let context = await buildContext() else {
            Self.log.notice("context not sent: the sign-in can't be read just now")
            return
        }
        do {
            try WCSession.default.updateApplicationContext(WatchSync.pack(context))
            lastContextSentAt = Date()
        } catch {
            Self.log.error("context not sent: \(error.localizedDescription, privacy: .public)")
        }
        await sendPlaylists(context.mirror.playlistIds)
        await sendBooks(context.mirror.bookIds)
    }

    /// What each kept playlist, and the books, were last sent as, so an
    /// unchanged one isn't sent again with every context.
    private var sentPlaylists: [String: Data] = [:]
    private var sentBooks: Data?

    /// Encoded so that the same contents are always the same bytes. A plain
    /// `JSONEncoder` writes its keys in a different order each time, so an
    /// unchanged playlist never matched what was last sent and went over
    /// again with every context (2026-12-19: 1.7 MB, five times in 90 s).
    nonisolated static func comparable(_ contents: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(contents)
    }

    /// Put together and encoded off the main thread: a long playlist is
    /// megabytes, this runs every minute or so while a film plays, and the
    /// player's controls fade on the main thread.
    @concurrent
    nonisolated private static func packed<T: Encodable & Sendable>(
        _ make: @Sendable () -> T
    ) async throws -> (contents: T, data: Data) {
        let contents = make()
        return (contents, try comparable(contents))
    }
    /// Kept playlists Sync Now asked for and that haven't gone over yet:
    /// sent marked, so the watch matches them in full.
    private var forcedPlaylists: Set<String> = []

    /// The songs of each kept playlist, looked up here and handed over as a
    /// file. The watch's own way to the server can fail for good — timeouts
    /// and TLS errors on every request, on a watch lying next to the phone —
    /// and with nothing else to go on, a playlist switched on queued nothing.
    private func sendPlaylists(_ ids: [String]) async {
        let client = JellyfinClient.shared
        guard client.session != nil, !client.isOffline else { return }
        for id in ids {
            guard let songs = try? await client.playlistItems(playlistId: id) else {
                Self.log.error("playlist \(id, privacy: .public) not looked up for the watch")
                continue
            }
            let named = try? await client.item(id)
            // Compared without Sync Now's mark, so a marked list isn't
            // taken for a changed one and sent again unmarked.
            let name = named?.title ?? "Playlist", tag = named?.ImageTags?["Primary"]
            guard let (contents, data) = try? await Self.packed({
                WatchPlaylistContents(id: id, name: name, imageTag: tag, songs: songs.filter(\.isAudio).map(\.forWatch))
            }), sentPlaylists[id] != data else { continue }
            var marked = data
            if forcedPlaylists.contains(id) {
                guard let forced = try? await Self.packed({
                    var forced = contents
                    forced.syncNow = true
                    return forced
                }) else { continue }
                marked = forced.data
            }
            guard handOver(marked, metadata: [
                WatchFileTransfer.kindKey: WatchFileTransfer.playlistKind,
                WatchFileTransfer.playlistKey: id,
            ]) else { continue }
            sentPlaylists[id] = data
            forcedPlaylists.remove(id)
            Self.log.notice("playlist \(id, privacy: .public) sent to the watch: \(contents.songs.count) songs, \(data.count) bytes")
        }
    }

    /// The books in progress, looked up here with their chapters and handed
    /// over as a file, for the same reason as the playlists.
    private func sendBooks(_ ids: [String]) async {
        let client = JellyfinClient.shared
        guard !ids.isEmpty, client.session != nil, !client.isOffline else { return }
        guard let books = try? await client.songs(ids: ids, detail: true) else {
            Self.log.error("books in progress not looked up for the watch")
            return
        }
        guard let (contents, data) = try? await Self.packed({
            WatchBooksContents(books: books.filter(\.isAudiobook).map(\.forWatch))
        }), sentBooks != data else { return }
        guard handOver(data, metadata: [WatchFileTransfer.kindKey: WatchFileTransfer.booksKind]) else { return }
        sentBooks = data
        Self.log.notice("books in progress sent to the watch: \(contents.books.count), \(data.count) bytes")
    }

    /// A list for the watch, as a file: no size limit, and delivered in the
    /// background with the watch app asleep. An older one of the same kind
    /// and name still on its way is superseded.
    private func handOver(_ data: Data, metadata: [String: String]) -> Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return false }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("watch-list-\(UUID().uuidString).json")
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            Self.log.error("a list for the watch wasn't written: \(error.localizedDescription, privacy: .public)")
            return false
        }
        // Downloads add up rather than supersede one another.
        for transfer in WCSession.default.outstandingFileTransfers where metadata[WatchFileTransfer.kindKey] != WatchFileTransfer.downloadKind {
            let m = transfer.file.metadata
            guard m?[WatchFileTransfer.kindKey] as? String == metadata[WatchFileTransfer.kindKey],
                  m?[WatchFileTransfer.playlistKey] as? String == metadata[WatchFileTransfer.playlistKey] else { continue }
            transfer.cancel()
        }
        WCSession.default.transferFile(file, metadata: metadata)
        return true
    }

    /// Sync Now, from the phone: the plan goes over again with every kept
    /// list and every want's contents, whatever was sent before; the watch
    /// is asked what it holds; anything left failed or stuck here is
    /// started again; and listening waiting for the server goes on.
    func syncNow() {
        sentPlaylists = [:]
        forcedPlaylists = Set(Preferences.shared.watchPlaylistIds)
        sentBooks = nil
        for i in wants.indices { wants[i].lastSentAt = nil }
        persistWants()
        inventoryAskedAt = Date()
        sendContext(now: true)
        requestInventory()
        let again = currentWants
        Task {
            for want in again { await sendDownload(want.request) }
        }
        for r in relayItems where r.stage == .failed {
            Self.log.notice("sync now: \(r.id, privacy: .public) had failed; asking again")
            relayItems.removeAll { $0.id == r.id }
            enqueueFetch(r.id, pumping: false)
        }
        // Whatever is waiting out a retry goes now.
        for i in relayItems.indices where relayItems[i].retryAt != nil { relayItems[i].retryAt = nil }
        persistRelay()
        persistFetches()
        pumpFetches()
        resumeIdleSends(force: true)
        // A send that has sat is started again now, whatever the watchdog's
        // patience says.
        for r in relayItems where r.isStuck && transferring.contains(r.id) {
            restartSend(r.id, reason: "Started again by Sync Now", after: 0)
        }
        forward()
        Self.log.notice("sync now: \(self.wants.count) wants, \(Preferences.shared.watchPlaylistIds.count) playlists sent again")
    }

    /// Whether the plan names the books in progress: kept, and this
    /// account's to download. Named for one that may not, each would be
    /// asked for, refused, and shown on the watch as failed.
    var sendsBooks: Bool { Preferences.shared.watchKeepsBooks && TranscodeAccess.shared.rights.downloads }

    /// What the watch is to be told about the sign-in.
    enum SignIn: Equatable {
        case signedOut
        case signedIn(WatchCredentials)
        /// Somebody is signed in and their token can't be read: the
        /// keychain is shut until the phone is first unlocked after a
        /// restart, and the app can be woken before then — by the watch,
        /// by a download finishing. Not the same as signed out.
        case unreadable
    }

    nonisolated static func signIn(session: SavedSession?, token: String?) -> SignIn {
        guard let s = session else { return .signedOut }
        guard let token, !token.isEmpty else { return .unreadable }
        return .signedIn(WatchCredentials(server: s.server, userId: s.userId, userName: s.userName, serverId: s.serverId, token: token))
    }

    /// The sign-in and the plan as they stand. Nil when there is a sign-in
    /// and its token can't be read: a context with no credentials means
    /// "signed out" to the watch, which then forgets its own token, stops
    /// its downloads and shows the sign-in page — and that was sent
    /// whenever the keychain didn't answer. Nothing is sent instead; the
    /// watch keeps what it has until the next context.
    private func buildContext() async -> PhoneContext? {
        let client = JellyfinClient.shared
        var credentials: WatchCredentials?
        switch Self.signIn(session: client.session, token: client.session.flatMap { Keychain.token(server: $0.server, userId: $0.userId) }) {
        case .signedOut: break
        case .signedIn(let found): credentials = found
        case .unreadable: return nil
        }
        // A list from before wants had a name on them is whoever's is
        // signed in now.
        if let key = currentAccountKey, wants.contains(where: { $0.account == nil }) {
            for i in wants.indices where wants[i].account == nil { wants[i].account = key }
            persistWants()
        }
        var plan = WatchMirrorPlan()
        plan.playlistIds = Preferences.shared.watchPlaylistIds
        // Only what this account asked for: another's waits for them.
        plan.wants = currentWants.map(\.request)
        if !sendsBooks {
            plan.bookIds = []
        } else if credentials != nil, !client.isOffline {
            do {
                let books = try await client.resumeAudio(limit: 12)
                plan.bookIds = books.filter(\.isAudiobook).map(\.Id)
            } catch {
                // A failed ask is not an empty shelf: the watch cancels
                // whatever the plan stops naming.
                Self.log.error("books in progress unavailable, keeping the last plan: \(error.localizedDescription, privacy: .public)")
                plan.bookIds = lastPlan?.bookIds ?? []
            }
        } else if let last = lastPlan {
            plan.bookIds = last.bookIds
        }
        lastPlan = plan
        revision += 1
        UserDefaults.standard.set(revision, forKey: "watch_context_revision")
        // The answer of the account whose sign-in goes with it: the one
        // signed in may have changed while the books were asked for.
        let mayDownload = credentials.flatMap { TranscodeAccess.shared.answers["\($0.server)|\($0.userId)"]?.downloads }
        return PhoneContext(revision: revision, credentials: credentials, mirror: plan, mayDownload: mayDownload)
    }

    private var lastPlan: WatchMirrorPlan? {
        get {
            UserDefaults.standard.data(forKey: "watch_last_plan").flatMap { try? JSONDecoder().decode(WatchMirrorPlan.self, from: $0) }
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "watch_last_plan")
        }
    }

    /// A message for the watch: delivered now when it is in reach, queued
    /// for its next wake otherwise.
    func send(_ message: WatchMessage) {
        #if DEBUG
        if testOutbox != nil { testOutbox?.append(message); return }
        #endif
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let payload = WatchSync.pack(message)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil) { _ in
                WCSession.default.transferUserInfo(payload)
            }
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    /// A message that is only worth anything now — what is playing this
    /// second. Sent when the watch is in reach, dropped when it isn't: a
    /// queued copy would arrive stale.
    func sendLive(_ message: WatchMessage) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(WatchSync.pack(message), replyHandler: nil) { error in
            Self.log.notice("live message not delivered: \(error.localizedDescription, privacy: .public)")
        }
    }

    func deleteFromWatch(_ group: WatchStorageGroup) {
        if group.kind == .playlist {
            setKeepsOnWatch(group.id, false)
            return
        }
        send(.deleteGroup(kind: group.kind, id: group.id))
        // Shown gone at once; the watch's next inventory confirms it.
        inventory?.groups.removeAll { $0.id == group.id && $0.kind == group.kind }
        // Wanted as this album or book: not any more, or it would come back.
        // The watch does the same for the artist or genre it may be part of
        // and says so — see `WatchDownloads.deleteAlbum`.
        switch group.kind {
        case .album: forgetWant(key: "album:\(group.id)")
        case .book: forgetWant(key: "book:\(group.id)")
        case .playlist, .songs: break
        }
    }

    func deleteEverythingOnWatch() {
        send(.deleteAll)
        inventory?.groups = []
        inventory?.itemCount = 0
        inventory?.totalBytes = 0
        // Playlists kept there go from the plan too, or they'd come back.
        watchPlaylistIds = []
        UserDefaults.standard.set([String](), forKey: "watch_kept_playlists")
        if !Preferences.shared.watchPlaylistIds.isEmpty {
            Preferences.shared.watchPlaylistIds = []
        }
        // And so does everything on the list.
        wants = []
        wantStates = [:]
        persistWants()
        sendContext()
    }

    /// Ask the watch to keep this: an album, a playlist, a book, a song, an
    /// artist's songs, a genre. Written down on the list first — a playlist
    /// on the kept list, anything else as a want — so it is checked for
    /// and sent again until it is there, however many times the link drops
    /// or either app is killed on the way; then what it comes to is looked
    /// up and sent over.
    func download(_ item: BaseItem) {
        // The menu doesn't offer it to an account the server won't let
        // download; nor does anything else that ends up here.
        guard TranscodeAccess.shared.rights.downloads else {
            Self.log.notice("not sent to the watch: this account may not download")
            return
        }
        let kind: WatchDownloadRequest.Kind
        if item.isAudiobook { kind = .book }
        else if item.isAlbum { kind = .album }
        else if item.isPlaylist { kind = .playlist }
        else if item.isArtist { kind = .artist }
        else if item.isMusicGenre { kind = .genre }
        else { kind = .song }
        if kind == .playlist {
            setKeepsOnWatch(item.Id, true)
            return
        }
        let request = WatchDownloadRequest(kind: kind, id: item.Id, title: item.title)
        wants.removeAll { $0.id == request.key }
        // Marked sent now, ahead of the send below: a report from the watch
        // landing in between would otherwise have it sent twice.
        wants.insert(WatchWant(request: request, lastSentAt: Date(), account: currentAccountKey), at: 0)
        wantStates[request.key] = nil
        persistWants()
        sendContext()
        Task { await sendDownload(request) }
    }

    /// Taken off the list here: the watch lets go of what was there for it
    /// alone, and the plan stops naming it.
    func removeWant(_ want: WatchWant) {
        forgetWant(key: want.id)
        send(.deleteWant(want.request))
    }

    /// The watch took it off, or a delete here covered it: the list lets
    /// it go without a word to the watch.
    private func forgetWant(key: String) {
        guard wants.contains(where: { $0.id == key }) else { return }
        wants.removeAll { $0.id == key }
        wantStates[key] = nil
        persistWants()
        Self.log.notice("want \(key, privacy: .public) off the list")
        sendContext()
    }

    // MARK: Whose it is

    #if DEBUG
    /// Unit tests only: the account signed in, in place of the client's.
    @ObservationIgnored var testAccountKey: String?
    #endif

    /// The account signed in on this phone (`SavedSession.accountKey`).
    private var currentAccountKey: String? {
        #if DEBUG
        if let testAccountKey { return testAccountKey }
        #endif
        return JellyfinClient.shared.session?.accountKey
    }

    /// Asked for by an account that isn't the one signed in. The phone's
    /// own downloads are kept across a change of account and held for the
    /// account that asked; the watch's are the same. Its files are
    /// anybody's once they are there, but a fetch goes to the server under
    /// whoever is signed in, and a want is one person's list.
    private func isHeld(_ account: String?) -> Bool {
        guard let account, let now = currentAccountKey else { return false }
        return account != now
    }

    /// The wants of the account signed in: what the plan names, what
    /// Settings lists, what is sent again.
    var currentWants: [WatchWant] { wants.filter { !isHeld($0.account) } }

    /// The relay rows a pump may start now: in the queue, not waiting out
    /// a retry, and not another account's.
    func fetchable(now: Date = Date()) -> [String] {
        let rows = Dictionary(relayItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return fetchQueue.filter { id in
            guard let row = rows[id] else { return true }
            return (row.retryAt ?? .distantPast) <= now && !isHeld(row.account) && !landing.contains(id)
        }
    }

    private func persistWants() {
        UserDefaults.standard.set(try? JSONEncoder().encode(wants), forKey: "watch_wants")
        UserDefaults.standard.set(try? JSONEncoder().encode(wantStates), forKey: "watch_want_states")
    }

    /// How long the watch is given with a want's contents before the phone
    /// sends them again on being told they never came.
    private static let resendInterval: TimeInterval = 30 * 60

    /// The list against what the watch said: a want the watch knows nothing
    /// of, or has no contents for, is looked up and sent again — once every
    /// half hour at most, since a send on its way is not a send lost. What
    /// the watch does have on the list it fetches for itself, asking this
    /// phone for the files; nothing to do here for that.
    private func reconcileWants() {
        guard isAvailable, wantsReportedAt != nil else { return }
        let now = Date()
        var again: [WatchWant] = []
        for i in wants.indices where !isHeld(wants[i].account) {
            let state = wantStates[wants[i].id]
            guard state == nil || state!.needsContents else { continue }
            if let sent = wants[i].lastSentAt, now.timeIntervalSince(sent) < Self.resendInterval { continue }
            wants[i].lastSentAt = now
            again.append(wants[i])
        }
        guard !again.isEmpty else { return }
        persistWants()
        Self.log.notice("\(again.count) want(s) the watch has no contents for; sending them again")
        Task {
            for want in again { await sendDownload(want.request, marking: false) }
        }
    }

    /// What a download comes to, looked up here and handed over as a file,
    /// for the same reason as the playlists. When this phone can't ask the
    /// server either, the watch is sent the bare request and tries itself.
    private func sendDownload(_ request: WatchDownloadRequest, marking: Bool = true) async {
        if marking, let i = wants.firstIndex(where: { $0.id == request.key }) {
            wants[i].lastSentAt = Date()
            persistWants()
        }
        let client = JellyfinClient.shared
        var items: [BaseItem]?
        switch request.kind {
        case .song, .book: items = try? await client.songs(ids: [request.id], detail: true)
        case .album: items = try? await client.albumTracks(albumId: request.id)
        case .playlist: items = try? await client.playlistItems(playlistId: request.id)
        case .artist: items = try? await client.allSongs(artistId: request.id)
        case .genre: items = try? await client.songs(genreId: request.id, limit: 200)
        }
        let contents = items.map { WatchDownloadContents(request: request, items: $0.filter(\.isAudio).map(\.forWatch)) }
        guard let contents, !contents.items.isEmpty,
              let data = try? JSONEncoder().encode(contents),
              handOver(data, metadata: [WatchFileTransfer.kindKey: WatchFileTransfer.downloadKind]) else {
            Self.log.error("\(request.kind.rawValue, privacy: .public) \(request.id, privacy: .public) not looked up here; the watch is asked to")
            send(.download(request))
            return
        }
        Self.log.notice("\(request.kind.rawValue, privacy: .public) \(request.id, privacy: .public) sent to the watch: \(contents.items.count) items, \(data.count) bytes")
    }

    func requestInventory() { send(.requestInventory) }

    // MARK: - Logs from the watch

    /// Logs the watch has sent, newest first. Kept in Documents/WatchLogs;
    /// the share sheet is how they leave.
    private(set) var watchLogs: [URL] = []
    private(set) var logsRequestedAt: Date?

    nonisolated static var logsFolder: URL {
        let url = AppDirectory.url(.documentDirectory)
            .appendingPathComponent("WatchLogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func requestWatchLogs() {
        logsRequestedAt = Date()
        send(.requestLogs)
    }

    func reloadWatchLogs() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.logsFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        watchLogs = files
            .filter { $0.pathExtension == "log" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return da > db
            }
    }

    func deleteWatchLog(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reloadWatchLogs()
    }

    // MARK: - Watch → phone

    func apply(_ dictionary: [String: Any]) {
        guard let context = WatchSync.unpack(WatchContext.self, from: dictionary) else { return }
        inventory = context.inventory
        inventoryAt = context.sentAt
        watchSignedIn = context.signedIn
        let lists = context.playlistIds.map(Set.init)
            ?? Set(context.inventory.groups.filter { $0.kind == .playlist }.map(\.id))
        if lists != watchPlaylistIds {
            watchPlaylistIds = lists
            UserDefaults.standard.set(Array(lists), forKey: "watch_kept_playlists")
        }
        if watchHeardAt.map({ $0 < context.sentAt }) ?? true { watchHeardAt = context.sentAt }
        if let partials = context.partials {
            watchPartials = Dictionary(partials.map { ($0.itemId, $0) }, uniquingKeysWith: { a, _ in a })
        }
        if let awaiting = context.awaitingPhone { keepOnly(Set(awaiting), saidAt: context.sentAt) }
        if let states = context.wants {
            wantStates = Dictionary(states.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            wantsReportedAt = context.sentAt
            persistWants()
            reconcileWants()
        }
        // The watch has spoken: a send held for room may fit now, and one
        // that hasn't moved while the watch was awake is started again.
        resumeIdleSends()
        checkStuckSends()
    }

    /// Whether a playlist is kept on the watch, as Settings' switch shows
    /// it: picked here, or on the watch however it got there.
    func keepsOnWatch(_ playlistId: String) -> Bool {
        Preferences.shared.watchPlaylistIds.contains(playlistId) || watchPlaylistIds.contains(playlistId)
    }

    /// Settings' switch. On, the plan names it and the watch fetches it;
    /// off, the plan stops naming it and the watch lets it go — the switch
    /// is what is on the watch, so off can't leave it there.
    func setKeepsOnWatch(_ playlistId: String, _ on: Bool) {
        var ids = Preferences.shared.watchPlaylistIds
        if on {
            if !ids.contains(playlistId) { ids.append(playlistId) }
        } else {
            ids.removeAll { $0 == playlistId }
            send(.deleteGroup(kind: .playlist, id: playlistId))
            watchPlaylistIds.remove(playlistId)
            UserDefaults.standard.set(Array(watchPlaylistIds), forKey: "watch_kept_playlists")
            inventory?.groups.removeAll { $0.kind == .playlist && $0.id == playlistId }
        }
        Preferences.shared.watchPlaylistIds = ids
        sendContext()
    }

    /// Taken off on the watch: the plan stops naming it, or the watch would
    /// fetch it all again.
    private func playlistRemovedOnWatch(_ playlistId: String) {
        watchPlaylistIds.remove(playlistId)
        UserDefaults.standard.set(Array(watchPlaylistIds), forKey: "watch_kept_playlists")
        var ids = Preferences.shared.watchPlaylistIds
        guard ids.contains(playlistId) else { return }
        ids.removeAll { $0 == playlistId }
        Preferences.shared.watchPlaylistIds = ids
        Self.log.notice("playlist \(playlistId, privacy: .public) taken off on the watch; no longer kept there")
        sendContext()
    }

    /// The watch says what it is still waiting on; everything else queued
    /// for it goes. Only what was asked before the watch said so: an ask
    /// that crossed with this report stands.
    private func keepOnly(_ awaiting: Set<String>, saidAt: Date) {
        var held = Set(fetchQueue)
        held.formUnion(fetching)
        held.formUnion(transferring)
        held.formUnion(relayItems.filter { !$0.stage.isFinished }.map(\.id))
        for id in held where !awaiting.contains(id) {
            let askedAt = relayItems.first { $0.id == id }?.askedAt ?? .distantPast
            guard askedAt < saidAt else { continue }
            if relayItems.first(where: { $0.id == id })?.stage == .confirming {
                // Sent, and no longer awaited: it landed. This is the
                // word of a watch too old to say so outright, and of one
                // whose `landed` went astray.
                delivered(id, why: "the watch no longer awaits it")
                continue
            }
            Self.log.notice("the watch isn't waiting on \(id, privacy: .public); dropping it")
            cancelFetch(id)
        }
    }

    /// Answers being handed to the watch in pieces, by the watch's id for
    /// the request.
    private var relayBodies: [String: (pieces: [Data], at: Date)] = [:]

    /// Read a path from the server for a watch whose own requests are
    /// failing. Only a GET, only a library path, and only for the account
    /// this phone is signed in to: the watch says whose it is asking as,
    /// and anything else is refused.
    func relay(path: String, server: String, userId: String, id: String, piece: Int) async -> WatchReply {
        relayBodies = relayBodies.filter { Date().timeIntervalSince($0.value.at) < 120 }
        if piece > 0 {
            guard let held = relayBodies[id], held.pieces.indices.contains(piece) else {
                return WatchReply(ok: false, note: "that answer is gone")
            }
            if piece == held.pieces.count - 1 { relayBodies[id] = nil }
            return WatchReply(ok: true, body: held.pieces[piece], pieces: held.pieces.count)
        }
        let client = JellyfinClient.shared
        guard let session = client.session, session.server == server, session.userId == userId else {
            return WatchReply(ok: false, note: "another account")
        }
        guard WatchRelay.allows(path) else { return WatchReply(ok: false, note: "not a path the phone reads for a watch") }
        let raw: Data
        do {
            raw = try await client.request(path, countsForOffline: false, timeout: 12)
        } catch {
            return WatchReply(ok: false, note: error.localizedDescription)
        }
        // The phone may have changed accounts while the server was asked.
        guard client.session?.server == server, client.session?.userId == userId else {
            return WatchReply(ok: false, note: "another account")
        }
        guard let packed = WatchRelay.pack(raw) else { return WatchReply(ok: false, note: "couldn't pack the answer") }
        let size = WatchRelay.pieceBytes
        let count = max(1, (packed.count + size - 1) / size)
        guard count <= WatchRelay.mostPieces else { return WatchReply(ok: false, note: "too large to hand over") }
        let pieces = (0..<count).map { packed.subdata(in: $0 * size ..< min(($0 + 1) * size, packed.count)) }
        if count > 1 { relayBodies[id] = (pieces, Date()) }
        Self.log.notice("read for the watch: \(path.components(separatedBy: "?")[0], privacy: .public), \(packed.count / 1024)KB packed in \(count)")
        return WatchReply(ok: true, body: pieces[0], pieces: count)
    }

    /// Listening from the watch: queued, then told to the server in order.
    private func handle(_ message: WatchMessage) {
        Self.log.notice("from the watch: \(String(describing: message).prefix(80), privacy: .public)")
        watchHeardAt = Date()
        switch message {
        case .progress(let events): take(events)
        case .fetch(let itemId): enqueueFetch(itemId)
        case .fetchMany(let itemIds): for id in itemIds { enqueueFetch(id, pumping: false) }; persistFetches(); pumpFetches()
        case .cancelFetch(let itemId): cancelFetch(itemId)
        case .playlistRemoved(let id): playlistRemovedOnWatch(id)
        case .wantRemoved(let key): forgetWant(key: key)
        case .landed(let itemId): delivered(itemId, why: "the watch says it landed")
        case .arrivedBad(let itemId, let send, let piece, let reason): arrivedBad(itemId, send: send, piece: piece, reason: reason)
        case .logs(let chunk): take(chunk)
        case .remote(let command): WatchRemote.shared.handle(command)
        case .requestPlayback: WatchRemote.shared.send(force: true)
        default: break
        }
    }

    /// Pieces of a log on their way, by export id.
    private var logPieces: [String: [Int: Data]] = [:]

    func take(_ chunk: WatchLogChunk) {
        var pieces = logPieces[chunk.id] ?? [:]
        pieces[chunk.index] = chunk.data
        guard pieces.count == chunk.count else { logPieces[chunk.id] = pieces; return }
        logPieces[chunk.id] = nil
        var packed = Data()
        for i in 0..<chunk.count { packed.append(pieces[i] ?? Data()) }
        guard let raw = try? (packed as NSData).decompressed(using: .lzfse) as Data else {
            Self.log.error("the watch's log would not unpack")
            return
        }
        let safeName = chunk.name.components(separatedBy: "/").last ?? "AquariumWatch.log"
        let destination = Self.logsFolder.appendingPathComponent(safeName)
        do {
            try raw.write(to: destination, options: .atomic)
            Self.log.notice("the watch's log arrived in \(chunk.count) pieces: \(safeName, privacy: .public)")
        } catch {
            Self.log.error("couldn't keep the watch's log: \(error.localizedDescription, privacy: .public)")
        }
        reloadWatchLogs()
    }

    // MARK: - Fetching for the watch

    /// Where a fetched file waits for its transfer, and then for the watch
    /// to say it landed. Under Application Support, kept out of backups:
    /// it was under tmp, which iOS clears when it likes while the app
    /// isn't running — a book fetched for a watch that was away for the
    /// night could be gone by morning, with the row still saying sending.
    nonisolated static let relayFolder: URL = {
        let fm = FileManager.default
        var url = AppDirectory.url(.applicationSupportDirectory).appendingPathComponent("WatchRelay", isDirectory: true)
        let old = fm.temporaryDirectory.appendingPathComponent("WatchRelay", isDirectory: true)
        // What an earlier build left under tmp comes along. A transfer
        // WatchConnectivity still holds by the old path fails and is sent
        // again from here.
        if !fm.fileExists(atPath: url.path), fm.fileExists(atPath: old.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.moveItem(at: old, to: url)
        }
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    nonisolated private static func relayFile(_ itemId: String, ext: String) -> URL {
        relayFolder.appendingPathComponent("\(JellyfinClient.pathId(itemId)).\(ext)")
    }

    /// Where an interrupted fetch's resume data waits: apart from the relay
    /// files, which are found by their name alone.
    nonisolated private static func resumeFile(_ itemId: String) -> URL {
        let folder = relayFolder.appendingPathComponent("Resume", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(JellyfinClient.pathId(itemId))
    }

    nonisolated private static func saveResumeData(_ data: Data, for itemId: String) {
        try? data.write(to: resumeFile(itemId), options: .atomic)
    }

    /// The resume data kept for an item, used up by taking it.
    nonisolated private static func takeResumeData(_ itemId: String) -> Data? {
        let file = resumeFile(itemId)
        defer { try? FileManager.default.removeItem(at: file) }
        return try? Data(contentsOf: file)
    }

    /// A task's description: the file's extension, then the item it is
    /// for, so a task the map has lost can still be placed.
    nonisolated private static func taskInfo(_ task: URLSessionTask) -> (ext: String, itemId: String?) {
        let parts = (task.taskDescription ?? "").split(separator: " ", maxSplits: 1).map(String.init)
        return (parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "m4a", parts.count > 1 ? parts[1] : nil)
    }

    /// A file already fetched for this item, whatever its type.
    nonisolated private static func existingRelayFile(_ itemId: String) -> URL? {
        let stem = JellyfinClient.pathId(itemId)
        return ((try? FileManager.default.contentsOfDirectory(at: relayFolder, includingPropertiesForKeys: nil)) ?? [])
            .first { $0.deletingPathExtension().lastPathComponent == stem }
    }

    private func persistFetches() {
        UserDefaults.standard.set(fetchQueue, forKey: "watch_fetch_queue")
        UserDefaults.standard.set(try? JSONEncoder().encode(taskMap.withLock { $0 }), forKey: "watch_fetch_tasks")
    }

    private func enqueueFetch(_ itemId: String, pumping: Bool = true) {
        guard !landing.contains(itemId) else { return }
        guard !fetchQueue.contains(itemId), !fetching.contains(itemId), !transferring.contains(itemId) else {
            let stage = transferring.contains(itemId) ? "sending" : fetching.contains(itemId) ? "downloading" : "waiting"
            Self.log.notice("fetch of \(itemId, privacy: .public) already under way: \(stage, privacy: .public)")
            // Asked again: a download that has stopped moving starts over
            // now rather than at the next stall check.
            // Only on what the stall watch saw for itself: a phone app just
            // woken hasn't been looking, and its clock says nothing yet.
            if fetching.contains(itemId), let last = lastMovement[itemId], Date().timeIntervalSince(last.at) > 60,
               let checked = stallCheckedAt, Date().timeIntervalSince(checked) < 60 {
                restartFetch(itemId, reason: "asked again with nothing new for \(Int(Date().timeIntervalSince(last.at)))s")
            }
            // Waiting for another account, and asked for now: the watch
            // asks only for what the account signed in on it wants, so it
            // is this account's to fetch.
            if fetchQueue.contains(itemId), let row = relayItems.first(where: { $0.id == itemId }), isHeld(row.account) {
                updateRelay(itemId) { $0.account = currentAccountKey }
                persistRelay()
                if pumping { pumpFetches() }
            }
            // Waiting out a retry: the watch asking is reason to try now,
            // unless it only just failed.
            if fetchQueue.contains(itemId), let row = relayItems.first(where: { $0.id == itemId }), row.retryAt != nil,
               Date().timeIntervalSince(row.updatedAt) > 60 {
                updateRelay(itemId) { $0.retryAt = nil }
                if pumping { pumpFetches() }
            }
            return
        }
        // Sent, or held, and asked for again: the watch hasn't got it. The
        // file is still here and goes again — what the watch says it holds
        // is left out the first time, and all of it sent after that.
        if let row = relayItems.first(where: { $0.id == itemId }), row.stage == .confirming || row.stage == .sending,
           let file = Self.existingRelayFile(itemId) {
            let again = (row.sendTries ?? 0) + 1
            Self.log.notice("\(itemId, privacy: .public) asked for again while \(row.stage.rawValue, privacy: .public); sending it again, try \(again + 1)")
            updateRelay(itemId) { r in
                r.sendTries = again
                r.retryAt = nil
            }
            handOver(itemId: itemId, file: file, fresh: again >= 2)
            return
        }
        updateRelay(itemId) { r in
            r.stage = .waiting
            r.failure = nil
            r.downloadFraction = nil
            r.transferFraction = nil
            r.askedAt = Date()
            r.account = currentAccountKey ?? r.account
        }
        // The server has said this account downloads nothing. The watch's
        // fetch is the playback address, which the server would answer;
        // the app doesn't go round the switch that way.
        guard TranscodeAccess.shared.rights.downloads else {
            fetchFailed(itemId, reason: TranscodeRights.downloadRefusedNote, permanent: true)
            return
        }
        nameRelayItem(itemId)
        // Already fetched and waiting: hand it over again.
        if let file = Self.existingRelayFile(itemId) {
            updateRelay(itemId) { $0.downloadFraction = 1 }
            handOver(itemId: itemId, file: file)
            return
        }
        fetchQueue.append(itemId)
        if pumping {
            persistFetches()
            pumpFetches()
        }
    }

    private func cancelFetch(_ itemId: String) {
        fetchQueue.removeAll { $0 == itemId }
        fetchEstimates[itemId] = nil
        stallRestarts[itemId] = nil
        fetchItems[itemId] = nil
        lastProgressSentAt[itemId] = nil
        relayItems.removeAll { $0.id == itemId }
        persistRelay()
        if fetching.contains(itemId) { stopFetching(itemId) }
        cancelTransfers(itemId)
        transferring.removeAll { $0 == itemId }
        currentSend[itemId] = nil
        forgetPieceTries(itemId)
        watchPartials[itemId] = nil
        resumes[itemId] = nil
        Self.removePieces(itemId)
        _ = Self.takeResumeData(itemId)
        if let file = Self.existingRelayFile(itemId) { try? FileManager.default.removeItem(at: file) }
        persistFetches()
        pumpFetches()
    }

    /// Drop the running fetch at once. Cleared here, not when the task
    /// reports back: a cancel can land while the item is still being looked
    /// up, before there is a task to cancel, and the lookup must then find
    /// it gone.
    ///
    /// Keeping resume data, the download is cancelled so that it can carry
    /// on where it stopped, and `then` runs once that data is written.
    private func stopFetching(_ itemId: String, keepingResumeData: Bool = false, then: (@MainActor () -> Void)? = nil) {
        fetching.removeAll { $0 == itemId }
        if longFetch == itemId { longFetch = nil }
        fetchTokens[itemId] = nil
        lastMovement[itemId] = nil
        let taskIds = taskMap.withLock { map in
            let ids = Set(map.filter { $0.value == itemId }.keys)
            map = map.filter { $0.value != itemId }
            return ids
        }
        fetchSession.getAllTasks { tasks in
            let mine = tasks.filter { taskIds.contains($0.taskIdentifier) }
            guard keepingResumeData, let task = mine.first as? URLSessionDownloadTask else {
                for task in mine { task.cancel() }
                if let then { Task { @MainActor in then() } }
                return
            }
            for other in mine where other !== task { other.cancel() }
            task.cancel { data in
                if let data { Self.saveResumeData(data, for: itemId) }
                if let then { Task { @MainActor in then() } }
            }
        }
    }

    /// A download that stopped moving goes back to the head of the queue
    /// and starts over; the third time, the watch is told it failed.
    private func restartFetch(_ itemId: String, reason: String) {
        let restarts = (stallRestarts[itemId] ?? 0) + 1
        stallRestarts[itemId] = restarts
        guard restarts < 3 else {
            Self.log.error("fetch of \(itemId, privacy: .public) stalled again (\(reason, privacy: .public)); giving up")
            stopFetching(itemId)
            stallRestarts[itemId] = nil
            fetchFailed(itemId, reason: "The server stopped sending it")
            return
        }
        Self.log.error("fetch of \(itemId, privacy: .public) stalled (\(reason, privacy: .public)); starting it again from where it stopped, try \(restarts + 1)")
        stopFetching(itemId, keepingResumeData: true) {
            // Queued only now, with the resume data written: queued at once,
            // another pump could start it from nothing first.
            if !self.fetching.contains(itemId), !self.fetchQueue.contains(itemId) { self.fetchQueue.insert(itemId, at: 0) }
            self.persistFetches()
            self.pumpFetches()
        }
    }

    /// While a fetch runs, look at its task every half minute: bytes that
    /// stop coming for `stallLimit` restart it. A background download can
    /// otherwise sit for hours with nothing arriving and nothing reported,
    /// and the one-at-a-time queue waits behind it.
    private func watchForStall() {
        guard stallTask == nil else { return }
        stallTask = Task {
            defer { stallTask = nil }
            while !fetching.isEmpty, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                let tasks = await fetchSession.allTasks
                let now = Date()
                let asleep = stallCheckedAt.map { now.timeIntervalSince($0) > 90 } ?? true
                stallCheckedAt = now
                for itemId in fetching {
                    let task = tasks.first { taskItem($0) == itemId }
                    let bytes = task?.countOfBytesReceived ?? 0
                    guard !asleep, let last = lastMovement[itemId] else {
                        lastMovement[itemId] = (bytes, Date())
                        continue
                    }
                    if bytes > last.bytes {
                        lastMovement[itemId] = (bytes, Date())
                    } else if Date().timeIntervalSince(last.at) > Self.stallLimit {
                        let idle = Int(Date().timeIntervalSince(last.at))
                        let state = task.map { Self.describe($0.state) } ?? "no task"
                        restartFetch(itemId, reason: "\(state), \(max(bytes, last.bytes) / 1024)KB, nothing new for \(idle)s")
                    }
                }
            }
        }
    }

    nonisolated private static func describe(_ state: URLSessionTask.State) -> String {
        switch state {
        case .running: "running"
        case .suspended: "suspended"
        case .canceling: "canceling"
        case .completed: "completed"
        @unknown default: "state \(state.rawValue)"
        }
    }

    /// At launch: a fetch the session is still running stands; a queue
    /// head with no task behind it is started again.
    private func rejoinFetches() {
        fetchSession.getAllTasks { live in
            // A task the session still lists can be finished: a completed
            // download whose events never reached the app. Taken for running,
            // it held the queue for hours with nothing arriving.
            let dead = live.filter { $0.state == .completed || $0.state == .canceling }
            for task in dead { task.cancel() }
            let alive = live.filter { $0.state == .running || $0.state == .suspended }
            let found = alive.compactMap { task in
                self.taskItem(task).map { ($0, Self.describe(task.state), task.countOfBytesReceived) }
            }
            let deadItems = dead.compactMap { task in self.taskItem(task).map { ($0, task.countOfBytesReceived) } }
            let deadIds = Set(dead.map(\.taskIdentifier))
            self.taskMap.withLock { map in map = map.filter { !deadIds.contains($0.key) } }
            let strays = alive.count - found.count
            Task { @MainActor in
                self.rejoined(found: found, dead: deadItems, strays: strays)
            }
        }
    }

    /// The relay session's tasks, placed: `found` are running (item, state,
    /// bytes so far), `dead` finished without the app hearing. From here on
    /// the queue may start things.
    private func rejoined(found: [(String, String, Int64)], dead deadItems: [(String, Int64)], strays: Int) {
        awaitingRejoin = false
        for (id, bytes) in deadItems {
            Self.log.notice("dropping a finished task for \(id, privacy: .public) (\(bytes / 1024)KB): it goes back in the queue")
            if !self.fetchQueue.contains(id) { self.fetchQueue.insert(id, at: 0) }
        }
        for (id, state, bytes) in found {
            Self.log.notice("rejoining fetch of \(id, privacy: .public): \(state, privacy: .public), \(bytes / 1024)KB so far")
        }
        if strays > 0 { Self.log.notice("\(strays) relay task(s) with no item; left to finish") }
        for (id, _, _) in found where !self.fetching.contains(id) {
            self.fetching.append(id)
            self.fetchQueue.removeAll { $0 == id }
            self.updateRelay(id) { $0.stage = .downloading }
            self.nameRelayItem(id)
            self.lookUpEstimate(id)
        }
        if found.isEmpty {
            self.taskMap.withLock { $0 = [:] }
        } else {
            self.watchForStall()
        }
        // A fetch running when the app was killed, with no task left
        // and none on its way back: it goes at the head of the queue.
        for r in self.relayItems where r.stage == .downloading && !self.fetching.contains(r.id)
            && !self.fetchQueue.contains(r.id) && !self.transferring.contains(r.id) && !self.landing.contains(r.id) {
            Self.log.notice("fetch of \(r.id, privacy: .public) was cut off with the app; picking it up again")
            self.fetchQueue.insert(r.id, at: 0)
        }
        Self.log.notice("relay at launch: \(self.fetchQueue.count) waiting")
        self.tidyRelay()
        self.persistFetches()
        self.pumpFetches()
    }

    /// After a relaunch the estimate is gone; ask for the item again.
    private func lookUpEstimate(_ itemId: String) {
        guard fetchEstimates[itemId] == nil else { return }
        Task {
            guard let item = try? await JellyfinClient.shared.musicItem(itemId) else { return }
            fetchEstimates[itemId] = Self.estimatedBytes(for: item)
            fetchItems[itemId] = item
            if Self.isLong(item), fetching.contains(itemId), longFetch == nil { longFetch = itemId }
        }
    }

    // MARK: - Catching up in the background

    /// Rows sent and never confirmed for two days are let go, and files
    /// in the staging folder that no row accounts for are removed: a row
    /// cancelled while the app was being ended can leave its file behind.
    func tidyRelay(now: Date = Date()) {
        for r in relayItems where r.stage == .confirming && now.timeIntervalSince(r.updatedAt) > Self.confirmPatience {
            Self.log.notice("\(r.id, privacy: .public) was sent and never confirmed; letting it go")
            cancelFetch(r.id)
        }
        var known = Set(relayItems.map { JellyfinClient.pathId($0.id) })
        known.formUnion(fetchQueue.map { JellyfinClient.pathId($0) })
        known.formUnion(fetching.map { JellyfinClient.pathId($0) })
        let folder = Self.relayFolder
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
                guard (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true,
                      !known.contains(file.deletingPathExtension().lastPathComponent) else { continue }
                try? fm.removeItem(at: file)
            }
            let pieces = folder.appendingPathComponent("Pieces", isDirectory: true)
            for dir in (try? fm.contentsOfDirectory(at: pieces, includingPropertiesForKeys: nil)) ?? []
            where !known.contains(dir.lastPathComponent) {
                try? fm.removeItem(at: dir)
            }
        }
    }

    /// Whether anything is still owed to the watch.
    var hasRelayWork: Bool {
        relayItems.contains { !$0.stage.isFinished } || !fetchQueue.isEmpty || !pendingEvents.isEmpty
            || currentWants.contains { !$0.status(wantStates[$0.id]).done }
    }

    /// The system's background processing, asked for whenever the app is
    /// put away with something owed to the watch. The relay otherwise
    /// moves only when something wakes the app — a download finishing, a
    /// message from the watch — and a retry that fell due at three in the
    /// morning, or a send that needed starting again, waited for someone
    /// to open the app. iOS runs these when the phone is idle, mostly on
    /// its charger at night, which is when a watch is on its charger too.
    private func registerCatchUp() {
        // Registering a name the Info.plist doesn't permit is a crash.
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard permitted.contains(Self.catchUpIdentifier) else { return }
        catchUpRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.catchUpIdentifier, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated { WatchLink.shared.runCatchUp(task) }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WatchLink.shared.scheduleCatchUp() }
        }
    }

    func scheduleCatchUp() {
        guard catchUpRegistered, isAvailable, hasRelayWork else { return }
        let request = BGProcessingTaskRequest(identifier: Self.catchUpIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Self.log.notice("background catch-up not booked: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func runCatchUp(_ task: BGTask) {
        Self.log.notice("background catch-up: \(self.relayItems.filter { !$0.stage.isFinished }.count) rows, \(self.fetchQueue.count) waiting")
        scheduleCatchUp()
        var finished = false
        let work = Task {
            await catchUp()
            guard !finished else { return }
            finished = true
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            MainActor.assumeIsolated {
                work.cancel()
                guard !finished else { return }
                finished = true
                task.setTaskCompleted(success: false)
            }
        }
    }

    /// Everything that keeps the relay honest, in one pass: retries that
    /// have fallen due, sends with nothing in flight, sends that have
    /// stopped, the plan and the wants sent again, listening forwarded.
    /// Held until what it started has settled.
    func catchUp() async {
        tidyRelay()
        checkWatch()
        pumpFetches()
        resumeIdleSends()
        checkStuckSends()
        forward()
        try? await Task.sleep(for: .seconds(2))
        for _ in 0..<160 where settling > 0 && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(250)) }
    }

    #if DEBUG
    // MARK: - Unit-test seams (nothing here runs unless a test calls it)

    /// Forget every relay row, queue and staged file, and keep transfers
    /// and messages in `testTransfers` and `testOutbox` from here on.
    func testResetRelay() {
        retryWake?.cancel()
        retryWake = nil
        testTransfers = []
        testOutbox = []
        for id in Set(relayItems.map(\.id)).union(fetchQueue).union(fetching).union(transferring) { cancelFetch(id) }
        relayItems = []
        fetchQueue = []
        fetching = []
        transferring = []
        currentSend = [:]
        pieceTries = [:]
        watchPartials = [:]
        watchHeardAt = nil
        inventory = nil
        inventoryAt = nil
        saidStagingFull = false
        awaitingRejoin = false
        landing = []
        testAccountKey = nil
        try? FileManager.default.removeItem(at: Self.relayFolder)
        try? FileManager.default.createDirectory(at: Self.relayFolder, withIntermediateDirectories: true)
        var folder = Self.relayFolder
        var kept = URLResourceValues()
        kept.isExcludedFromBackup = true
        try? folder.setResourceValues(kept)
        persistRelay()
        persistFetches()
        testTransfers = []
        testOutbox = []
    }

    /// Stop keeping transfers and messages.
    func testEndRelay() {
        testResetRelay()
        testTransfers = nil
        testOutbox = nil
    }

    /// A file as if just fetched for `itemId`, handed over as `fetched` would.
    @discardableResult
    func testStage(_ itemId: String, data: Data, ext: String = "m4a", fresh: Bool = false) -> URL {
        let file = Self.relayFile(itemId, ext: ext)
        try? data.write(to: file)
        updateRelay(itemId) { r in
            r.stage = .downloading
            r.downloadFraction = 1
            r.askedAt = Date().addingTimeInterval(-60)
        }
        handOver(itemId: itemId, file: file, fresh: fresh)
        return file
    }

    /// The transfer at `index` of `testTransfers` finishes, with `error` or
    /// without, as WatchConnectivity would report it.
    func testFinish(_ index: Int, error: Error? = nil) {
        guard let done = testTransfers?.remove(at: index) else { return }
        let itemId = done.metadata[WatchFileTransfer.itemKey] as? String
        let attempt = done.metadata[Self.attemptKey] as? String
        let others = testTransfers?.contains {
            $0.metadata[WatchFileTransfer.itemKey] as? String == itemId && $0.metadata[Self.attemptKey] as? String == attempt
        } ?? false
        finishedTransfer(metadata: done.metadata, file: done.file, error: error, othersHeld: others)
    }

    /// A message as if from the watch.
    func testHear(_ message: WatchMessage) { handle(message) }

    /// As in the first moments of a launch: the relay session's tasks not
    /// yet placed.
    func testAwaitRejoin() { awaitingRejoin = true }

    /// The relay session has said what it is running: these items.
    func testRejoin(running: [String]) {
        rejoined(found: running.map { ($0, "running", 0) }, dead: [], strays: 0)
    }

    /// A fetch the last run left: the row says downloading, and nothing in
    /// memory knows of it.
    func testForgetFetching(_ itemId: String) {
        forget(itemId)
        updateRelay(itemId) { $0.stage = .downloading }
    }

    /// A fetched file that is being measured.
    func testSetLanding(_ itemId: String) { landing.insert(itemId) }

    /// The wants list, set as a launch would find it.
    func testSetWants(_ list: [WatchWant]) {
        wants = list
        wantStates = [:]
    }

    /// The plan as the next context would carry it.
    func testPlan() async -> WatchMirrorPlan? { await buildContext()?.mirror }

    /// The next context itself.
    func testContext() async -> PhoneContext? { await buildContext() }

    /// How many background wakes are waiting to be let go, and the
    /// session saying its events are in.
    var testWakesHeld: Int { fetchCompletions.count }
    func testFinishEvents() { releaseFetchWake() }

    /// A fetch as if it had failed.
    func testFailFetch(_ itemId: String, reason: String, permanent: Bool = false) {
        updateRelay(itemId) { $0.stage = .downloading }
        fetchFailed(itemId, reason: reason, permanent: permanent)
    }

    /// Change a row as time would have.
    func testUpdateRelay(_ itemId: String, _ change: (inout RelayItem) -> Void) { updateRelay(itemId, change) }

    func testStagedFile(_ itemId: String) -> URL? { Self.existingRelayFile(itemId) }
    #endif

    // MARK: - What Settings shows

    private func updateRelay(_ itemId: String, _ change: (inout RelayItem) -> Void) {
        let index = relayItems.firstIndex { $0.id == itemId }
        var item = index.map { relayItems[$0] } ?? RelayItem(id: itemId)
        let stage = item.stage
        change(&item)
        item.updatedAt = Date()
        if let index { relayItems[index] = item } else { relayItems.append(item) }
        // Progress alone isn't written down: it comes many times a second.
        if index == nil || item.stage != stage { persistRelay() }
    }

    private func persistRelay() {
        UserDefaults.standard.set(try? JSONEncoder().encode(relayItems), forKey: "watch_relay_items")
    }

    /// A row with only an id gets the item's name from the server.
    private func nameRelayItem(_ itemId: String) {
        guard relayItems.first(where: { $0.id == itemId })?.title == nil else { return }
        Task {
            guard let item = try? await JellyfinClient.shared.musicItem(itemId) else { return }
            updateRelay(itemId) { $0.title = item.title }
            persistRelay()
        }
    }

    /// Cancelled by hand on the Transfers page. The download or the send
    /// stops and the row goes; the watch is told, so it stops waiting and
    /// declines the item for any want that names it, the way its own
    /// Cancel does — otherwise its next pass would ask for it all over
    /// again. A song or a book wanted on its own *is* the want: off the
    /// list here too, in the same breath.
    ///
    /// Before this there was no way to stop a send by hand at all: a
    /// transfer WatchConnectivity never finished sat on the page for days,
    /// and the only thing that cleared it was the watch's own Cancel, on a
    /// row the watch might not even show.
    func cancelRelay(_ itemId: String) {
        Self.log.notice("cancelled by hand: \(itemId, privacy: .public)")
        cancelFetch(itemId)
        for key in ["song:\(itemId)", "book:\(itemId)"] where wants.contains(where: { $0.id == key }) {
            forgetWant(key: key)
        }
        send(.cancelled(itemId: itemId))
    }

    /// Every row still on its way, cancelled. Returns how many.
    @discardableResult
    func cancelAllRelays() -> Int {
        let ids = relayItems.filter { !$0.stage.isFinished }.map(\.id)
        for id in ids { cancelRelay(id) }
        return ids.count
    }

    #if DEBUG
    /// QA only — see `DebugLinkHook`: two sends that stopped hours ago and
    /// one row waiting its turn, so the Transfers page can be looked at on
    /// a simulator. Rows with nothing behind them: Cancel takes them off
    /// the way it would a real one.
    ///
    /// The ids come from the `debug_relay_ids` default (comma-separated),
    /// and should be items the watch is waiting on: the watch's next
    /// context drops every row it isn't, the way it would a stale ask.
    func debugSeedRelayRows() {
        let now = Date()
        let ids = (UserDefaults.standard.string(forKey: "debug_relay_ids") ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard ids.count >= 3 else {
            Self.log.error("debug: debug_relay_ids needs three item ids the watch is waiting on")
            return
        }
        let seeded = [
            RelayItem(id: ids[0], stage: .sending, downloadFraction: 1, transferFraction: 0.42,
                      askedAt: now.addingTimeInterval(-4 * 3600), movedAt: now.addingTimeInterval(-3 * 3600)),
            RelayItem(id: ids[1], stage: .sending, downloadFraction: 1, transferFraction: 0,
                      askedAt: now.addingTimeInterval(-26 * 3600), movedAt: now.addingTimeInterval(-26 * 3600)),
            RelayItem(id: ids[2], stage: .waiting, askedAt: now),
        ]
        relayItems.removeAll { row in seeded.contains { $0.id == row.id } }
        relayItems += seeded
        persistRelay()
        for id in ids.prefix(3) { nameRelayItem(id) }
        Self.log.notice("debug: seeded \(seeded.count) relay rows")
    }
    #endif

    /// Settings' "Clear": the failed rows go. Delivered ones go by
    /// themselves, the moment the watch has the file.
    func clearFinishedRelayItems() {
        relayItems.removeAll { $0.stage.isFinished }
        persistRelay()
    }

    /// A few at a time, all handed to the background session, which runs
    /// them with the app asleep. A long item goes with no other long one:
    /// a book waiting behind another holds its place at the head of the
    /// queue, and what is behind it waits too.
    private func pumpFetches() {
        let client = JellyfinClient.shared
        // Not before the session's own tasks are known — see `awaitingRejoin`.
        guard !awaitingRejoin else { return }
        guard client.isSignedIn else {
            if !fetchQueue.isEmpty { Self.log.notice("fetch waits: not signed in") }
            return
        }
        // Enough is already fetched and waiting on the watch: no more until
        // some of it lands, unless nothing at all is on its way.
        let staged = relayItems.filter { $0.stage == .sending || $0.stage == .confirming }
        if staged.reduce(Int64(0), { $0 + ($1.bytes ?? 0) }) > Self.stagingCap, !staged.isEmpty {
            if !saidStagingFull, !fetchQueue.isEmpty {
                saidStagingFull = true
                Self.log.notice("fetch waits: \(staged.count) files are already waiting on the watch; \(self.fetchQueue.count) more once some land")
            }
            return
        }
        saidStagingFull = false
        // What failed a moment ago waits out its retry; the rest go round it.
        let now = Date()
        let notDue = Set(relayItems.filter { ($0.retryAt ?? .distantPast) > now }.map(\.id))
        // What another account asked for waits for that account: fetched
        // now, it would be asked of the server under this one's name.
        let ready = Set(fetchable(now: now))
        while fetching.count < Self.fetchWindow, let index = fetchQueue.firstIndex(where: { ready.contains($0) }) {
            let next = fetchQueue[index]
            if longFetch != nil, let known = fetchItems[next], Self.isLong(known) { break }
            fetchQueue.remove(at: index)
            startFetch(next)
        }
        persistFetches()
        if !notDue.isEmpty { scheduleRetryWake() }
    }

    /// Wake the queue when the next retry falls due — a fetch waiting out
    /// a failure, or a send waiting to be started again.
    private func scheduleRetryWake() {
        retryWake?.cancel()
        retryWake = nil
        let due = relayItems.compactMap { r -> Date? in
            guard r.stage == .waiting || (r.stage == .sending && !transferring.contains(r.id)) else { return nil }
            return r.retryAt
        }.min()
        guard let due else { return }
        retryWake = Task {
            try? await Task.sleep(for: .seconds(max(1, due.timeIntervalSinceNow + 1)))
            guard !Task.isCancelled else { return }
            retryWake = nil
            pumpFetches()
            resumeIdleSends()
        }
    }

    private func startFetch(_ next: String) {
        let client = JellyfinClient.shared
        fetching.append(next)
        let token = UUID()
        fetchTokens[next] = token
        // Woken in the background, the app has seconds; the lookup and the
        // task's start are held awake until they are done.
        let hold = UIApplication.shared.beginBackgroundTask(withName: "WatchRelayStart")
        settling += 1
        Task {
            defer {
                settling -= 1
                if hold != .invalid { UIApplication.shared.endBackgroundTask(hold) }
            }
            var item = fetchItems[next]
            if item == nil, !client.isOffline { item = try? await client.musicItem(next) }
            guard fetching.contains(next), fetchTokens[next] == token else { return }
            guard let item, let (request, ext) = Self.fetchRequest(for: item, client: client) else {
                // Not told apart from a lookup that failed on a bad line:
                // tried again a few times either way.
                fetchFailed(next, reason: client.isOffline ? "The phone can't reach the server" : "The server doesn't have this item")
                return
            }
            fetchItems[next] = item
            if Self.isLong(item) {
                if let other = longFetch, other != next {
                    // Another book is on its way: this one waits its turn at
                    // the head of the queue.
                    fetching.removeAll { $0 == next }
                    fetchTokens[next] = nil
                    if !fetchQueue.contains(next) { fetchQueue.insert(next, at: 0) }
                    persistFetches()
                    return
                }
                longFetch = next
            }
            fetchEstimates[next] = ext == "m4a" ? Self.estimatedBytes(for: item) : (item.MediaSources?.first?.Size ?? Self.estimatedBytes(for: item))
            updateRelay(next) { r in
                r.title = item.title
                r.stage = .downloading
                r.downloadFraction = 0
            }
            let resumeData = Self.takeResumeData(next)
            let task = resumeData.map { fetchSession.downloadTask(withResumeData: $0) } ?? fetchSession.downloadTask(with: request)
            if resumeData != nil { Self.log.notice("picking up \(next, privacy: .public) where it stopped") }
            // Kept on the task, so it survives a relaunch with it.
            task.taskDescription = "\(ext) \(next)"
            taskMap.withLock { $0[task.taskIdentifier] = next }
            persistFetches()
            task.resume()
            lastMovement[next] = (0, Date())
            watchForStall()
            Self.log.notice("fetching \(next, privacy: .public) for the watch (\(self.fetching.count) running): \(item.title, privacy: .public), \(ext == "m4a" && WatchDownloadSource.originalExtension(for: item, encodedBytes: Self.estimatedBytes(for: item)) == nil ? "encoded, about \(Self.estimatedBytes(for: item) / (1024 * 1024))MB" : "the server's .\(ext), \((item.MediaSources?.first?.Size ?? 0) / (1024 * 1024))MB", privacy: .public)")
        }
    }

    /// The same choice the watch makes for itself: the server's own file
    /// when the watch can play it, otherwise AAC at 128 kbps in an MP4
    /// wrapper, one file. The token goes in a header.
    private static func fetchRequest(for item: BaseItem, client: JellyfinClient) -> (URLRequest, String)? {
        guard let s = client.session else { return nil }
        if let ext = WatchDownloadSource.originalExtension(for: item, encodedBytes: estimatedBytes(for: item)) {
            let q = WatchDownloadSource.originalQuery(for: item, deviceId: s.deviceId)
            guard let url = URL(string: "\(s.server)/Audio/\(JellyfinClient.pathId(item.Id))/stream.\(ext)?\(JellyfinClient.encode(q))") else { return nil }
            var req = URLRequest(url: url)
            req.timeoutInterval = 120
            for (k, v) in client.authHeaders() { req.setValue(v, forHTTPHeaderField: k) }
            return (req, ext)
        }
        var q = [
            URLQueryItem(name: "static", value: "false"),
            URLQueryItem(name: "deviceId", value: s.deviceId),
            URLQueryItem(name: "Context", value: "Static"),
            URLQueryItem(name: "audioCodec", value: "aac"),
            URLQueryItem(name: "audioBitRate", value: "128000"),
            URLQueryItem(name: "maxAudioChannels", value: "2"),
        ]
        if let id = item.MediaSources?.first?.Id { q.append(URLQueryItem(name: "mediaSourceId", value: id)) }
        guard let url = URL(string: "\(s.server)/Audio/\(JellyfinClient.pathId(item.Id))/stream.m4a?\(JellyfinClient.encode(q))") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 120
        for (k, v) in client.authHeaders() { req.setValue(v, forHTTPHeaderField: k) }
        return (req, "m4a")
    }

    /// What the AAC transcode should come to: the runtime at 128 kbps,
    /// plus the container's few percent.
    private static func estimatedBytes(for item: BaseItem) -> Int64 {
        let seconds = item.runtimeSeconds
        guard seconds > 0 else { return 0 }
        return Int64(seconds * 128_000 / 8 * 1.03)
    }

    /// How far along an item the watch asked for is, sent while it is in reach.
    private func reportProgress(_ itemId: String, _ fraction: Double) {
        guard WCSession.default.isReachable, Date().timeIntervalSince(lastProgressSentAt[itemId] ?? .distantPast) > 2 else { return }
        lastProgressSentAt[itemId] = Date()
        WCSession.default.sendMessage(WatchSync.pack(WatchMessage.fetchProgress(itemId: itemId, fraction: min(0.99, fraction))), replyHandler: nil, errorHandler: nil)
    }

    /// While files are on their way over, their progress goes to the watch:
    /// a book is hundreds of megabytes over Bluetooth, and minutes of it.
    private func watchTransfers() {
        guard transferProgressTask == nil, !isTestingTransfers else { return }
        transferProgressTask = Task {
            defer { transferProgressTask = nil }
            while !transferring.isEmpty, !Task.isCancelled {
                checkStuckSends()
                for (itemId, sent) in Self.sentFractions(WCSession.default.outstandingFileTransfers) {
                    updateRelay(itemId) { r in
                        if abs((r.transferFraction ?? -1) - sent) > 0.0005 || r.movedAt == nil { r.movedAt = Date() }
                        r.transferFraction = sent
                    }
                    reportProgress(itemId, Self.fetchShare + (1 - Self.fetchShare) * sent)
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    nonisolated private func taskItem(_ task: URLSessionTask) -> String? {
        taskMap.withLock { $0[task.taskIdentifier] }
    }

    /// A fetch has failed. For a reason that passes — a stall, a dropped
    /// line, a server error, a file that came short — it goes to the back
    /// of the queue and is tried again after a minute, then two, then four,
    /// the watch none the wiser: told at the first failure, a real watch,
    /// which can seldom fetch for itself, showed an error and waited an
    /// hour to ask again. Only when the tries run out, or the reason is one
    /// that won't pass (the server refusing the sign-in, or not having the
    /// item), is the watch told the phone has given up.
    private func fetchFailed(_ itemId: String, reason: String, permanent: Bool = false) {
        let tries = (relayItems.first { $0.id == itemId }?.tries ?? 0) + 1
        forget(itemId)
        fetchEstimates[itemId] = nil
        resumes[itemId] = nil
        stallRestarts[itemId] = nil
        _ = Self.takeResumeData(itemId)
        taskMap.withLock { map in map = map.filter { $0.value != itemId } }
        if !permanent, tries <= Self.fetchRetryLimit {
            let wait = Self.backoff(tries)
            Self.log.error("fetch for the watch failed, try \(tries): \(itemId, privacy: .public) \(reason, privacy: .public); again in \(Int(wait / 60)) min")
            updateRelay(itemId) { r in
                r.stage = .waiting
                r.failure = reason
                r.tries = tries
                r.retryAt = Date().addingTimeInterval(wait)
                r.downloadFraction = nil
                r.transferFraction = nil
            }
            persistRelay()
            if !fetchQueue.contains(itemId) { fetchQueue.append(itemId) }
            persistFetches()
            pumpFetches()
            scheduleRetryWake()
            return
        }
        Self.log.error("fetch for the watch failed for good: \(itemId, privacy: .public) \(reason, privacy: .public)")
        updateRelay(itemId) { r in
            r.stage = .failed
            r.failure = reason
            r.tries = nil
            r.retryAt = nil
        }
        persistFetches()
        send(.fetchFailed(itemId: itemId, reason: reason))
        pumpFetches()
    }

    /// A file has landed. Measured before it goes to the watch: the server
    /// cannot promise a transcode's length, and a short file sent across
    /// would only be measured and thrown away there.
    private func fetched(itemId: String, at url: URL, expectedSeconds: Double?) async {
        let hold = UIApplication.shared.beginBackgroundTask(withName: "WatchRelayLanded")
        settling += 1
        landing.insert(itemId)
        defer {
            landing.remove(itemId)
            settling -= 1
            if hold != .invalid { UIApplication.shared.endBackgroundTask(hold) }
        }
        let asset = AVURLAsset(url: url)
        let seconds = (try? await asset.load(.duration))?.seconds ?? 0
        // Against the item's own length when it is known: the watch
        // measures the same way, and a file it would throw away is better
        // thrown away here than sent across first.
        let expected = expectedSeconds ?? fetchItems[itemId].map(\.runtimeSeconds).flatMap { $0 > 0 ? $0 : nil }
        guard Self.isWhole(seconds: seconds, expected: expected, lastShort: relayItems.first { $0.id == itemId }?.shortSeconds) else {
            try? FileManager.default.removeItem(at: url)
            // Remembered: the same length next time is the file's own.
            updateRelay(itemId) { $0.shortSeconds = seconds.isFinite && seconds > 0 ? seconds : nil }
            fetchFailed(itemId, reason: "The file arrived incomplete")
            return
        }
        Self.log.notice("fetched \(itemId, privacy: .public): \(Int(seconds))s of audio")
        forget(itemId)
        // Asked for in the first moments of a launch, before this was known.
        fetchQueue.removeAll { $0 == itemId }
        stallRestarts[itemId] = nil
        resumes[itemId] = nil
        loggedTenth[itemId] = nil
        updateRelay(itemId) { r in
            r.downloadFraction = 1
            r.tries = nil
            r.retryAt = nil
            r.failure = nil
        }
        fetchEstimates[itemId] = nil
        taskMap.withLock { map in map = map.filter { $0.value != itemId } }
        persistFetches()
        handOver(itemId: itemId, file: url, seconds: seconds)
        pumpFetches()
    }

    /// Whether a fetched file is all of it: it opens, and is as long as the
    /// item — or short of that, but exactly as long as the last fetch of
    /// it was. A stream cut off stops somewhere different each time; the
    /// same length twice is the length of the file, and the server's
    /// runtime is what is wrong. Held only to the runtime, a file whose
    /// runtime the server overstates by more than three percent could
    /// never be fetched: thrown away every time, on the phone and again on
    /// the watch. The watch measures the same way (`WatchDownloads.landed`).
    nonisolated static func isWhole(seconds: Double, expected: Double?, lastShort: Double?) -> Bool {
        guard seconds.isFinite, seconds > 0 else { return false }
        guard let expected, expected > 0, seconds < expected * 0.97 else { return true }
        guard let lastShort, lastShort > 0 else { return false }
        return abs(seconds - lastShort) <= max(1, seconds * 0.005)
    }

    /// A fetch that has finished, one way or the other, is no longer running.
    private func forget(_ itemId: String) {
        fetching.removeAll { $0 == itemId }
        if longFetch == itemId { longFetch = nil }
        fetchTokens[itemId] = nil
        fetchItems[itemId] = nil
        lastMovement[itemId] = nil
    }

    /// Hand a fetched file to WatchConnectivity.
    ///
    /// Every transfer carries the SHA-256 of what it holds, checked on the
    /// watch before it is believed. A file past `pieceBytes` goes in
    /// pieces, under a name that is the same each time this file is sent:
    /// the watch carries on into what it already holds of that send, and
    /// unless `fresh`, the pieces it says it holds are not sent again.
    private func handOver(itemId: String, file: URL, seconds: Double? = nil, fresh: Bool = false) {
        guard WCSession.isSupported() || isTestingTransfers else { return }
        guard WCSession.default.activationState == .activated || isTestingTransfers else {
            // Nothing can be queued before the session is up. The row reads
            // as sending with nothing in flight, which is what activation
            // looks for: the file goes over then.
            Self.log.notice("\(itemId, privacy: .public) waits for the watch session to hand over")
            updateRelay(itemId) { r in
                r.stage = .sending
                r.transferFraction = 0
            }
            return
        }
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        if let reason = watchCantTake(bytes) {
            // Held here rather than handed to a transfer that would sit, or
            // fail, with nothing to say why. Looked at again whenever the
            // watch says what it has free.
            Self.log.notice("\(itemId, privacy: .public) waits: \(reason, privacy: .public)")
            updateRelay(itemId) { r in
                r.stage = .sending
                r.transferFraction = 0
                r.bytes = bytes
                r.note = reason
                r.movedAt = nil
            }
            persistRelay()
            return
        }
        let send = Self.sendId(file, bytes: bytes)
        let attempt = UUID().uuidString
        let held: Set<Int> = fresh ? [] : watchPartials[itemId].flatMap { p in
            p.send == send ? Set(0..<p.inPlace).union(p.parked) : nil
        } ?? []
        updateRelay(itemId) { r in
            r.stage = .sending
            r.transferFraction = 0
            r.movedAt = Date()
            r.bytes = bytes
            // A send started again keeps saying why until it is across.
            if (r.sendTries ?? 0) == 0 { r.note = nil }
        }
        persistRelay()
        if !transferring.contains(itemId) { transferring.append(itemId) }
        currentSend[itemId] = attempt
        // Cutting a book takes seconds the app may not have once it is put
        // away or was woken for the download; held awake until every piece
        // is queued, or it is suspended halfway with the row left sending.
        let hold = BackgroundHold("WatchRelayHandOver")
        settling += 1
        Task {
            defer {
                settling -= 1
                hold.end()
            }
            let folder = Self.piecesFolder(itemId, send: attempt)
            let prepared = await Task.detached(priority: .utility) {
                Self.prepare(file, bytes: bytes, into: folder, skipping: held)
            }.value
            // Cancelled, or asked again, while it was being cut.
            guard currentSend[itemId] == attempt, transferring.contains(itemId),
                  Self.existingRelayFile(itemId)?.lastPathComponent == file.lastPathComponent else {
                try? FileManager.default.removeItem(at: folder)
                return
            }
            guard let prepared else {
                sendFailed(itemId, reason: "The file couldn't be read for the watch")
                return
            }
            guard !prepared.isEmpty else {
                // The watch says it holds every piece and still awaits the
                // file: its word is out of date. All of it, then.
                Self.log.notice("\(itemId, privacy: .public): the watch claims every piece; sending it all")
                handOver(itemId: itemId, file: file, seconds: seconds, fresh: true)
                return
            }
            for outgoing in prepared {
                transfer(outgoing.file, metadata: Self.transferMetadata(itemId: itemId, file: file, bytes: bytes, seconds: seconds, attempt: attempt, outgoing: outgoing))
            }
            watchTransfers()
            let count = prepared[0].count
            Self.log.notice("handing \(itemId, privacy: .public) to the watch, \(bytes) bytes\(count > 1 ? " in \(prepared.count) of \(count) pieces" : "", privacy: .public)")
        }
    }

    private var isTestingTransfers: Bool {
        #if DEBUG
        return testTransfers != nil
        #else
        return false
        #endif
    }

    /// One file on its way to WatchConnectivity.
    struct Outgoing: Sendable, Equatable {
        var file: URL
        /// Its place, for a piece; nil for a file that goes whole.
        var piece: Int?
        var count: Int
        var sha: String
    }

    /// A send's name: the same for the same file however often it is sent,
    /// and new when the file is fetched again.
    nonisolated static func sendId(_ file: URL, bytes: Int64) -> String {
        // Asked of the file system each time: a URL remembers the values it
        // was last asked for, and a file fetched again would read as the old one.
        let written = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date) ?? .distantPast
        return "\(bytes)-\(Int(written.timeIntervalSince1970))"
    }

    private static func transferMetadata(itemId: String, file: URL, bytes: Int64, seconds: Double?, attempt: String, outgoing: Outgoing) -> [String: Any] {
        var m: [String: Any] = [
            WatchFileTransfer.itemKey: itemId,
            WatchFileTransfer.bytesKey: bytes,
            WatchFileTransfer.extensionKey: file.pathExtension,
            WatchFileTransfer.shaKey: outgoing.sha,
            attemptKey: attempt,
        ]
        if let seconds { m[WatchFileTransfer.secondsKey] = seconds }
        if let piece = outgoing.piece {
            m[WatchFileTransfer.sendKey] = sendId(file, bytes: bytes)
            m[WatchFileTransfer.pieceKey] = piece
            m[WatchFileTransfer.piecesKey] = outgoing.count
            m[WatchFileTransfer.pieceBytesKey] = WatchFileTransfer.pieceBytes
        }
        return m
    }

    /// Hand one file to WatchConnectivity.
    private func transfer(_ file: URL, metadata: [String: Any]) {
        #if DEBUG
        if testTransfers != nil { testTransfers?.append((file, metadata)); return }
        #endif
        WCSession.default.transferFile(file, metadata: metadata)
    }

    private func cancelTransfers(_ itemId: String) {
        #if DEBUG
        if testTransfers != nil {
            testTransfers?.removeAll { $0.metadata[WatchFileTransfer.itemKey] as? String == itemId }
            return
        }
        #endif
        guard WCSession.isSupported() else { return }
        for transfer in WCSession.default.outstandingFileTransfers
        where transfer.file.metadata?[WatchFileTransfer.itemKey] as? String == itemId {
            transfer.cancel()
        }
    }

    private func forgetPieceTries(_ itemId: String) {
        pieceTries = pieceTries.filter { !$0.key.hasPrefix("\(itemId)#") }
    }

    /// Why the watch can't be sent this many bytes now, if it can't: it
    /// has said, lately, that it hasn't the room.
    private func watchCantTake(_ bytes: Int64) -> String? {
        guard let free = inventory?.freeBytes, let at = inventoryAt, Date().timeIntervalSince(at) < 6 * 60 * 60,
              free < bytes + Self.watchSpareBytes else { return nil }
        return "The watch is out of room: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free"
    }

    /// Room left on the watch beyond the file itself: a file in pieces is
    /// there twice for a moment as it is joined.
    private static let watchSpareBytes: Int64 = 100 * 1024 * 1024

    // MARK: Keeping a send going

    /// Sends with nothing in flight — held for room, waiting out a retry,
    /// left over from a launch — handed over again when they may be.
    func resumeIdleSends(force: Bool = false) {
        guard isActivated || isTestingTransfers else { return }
        let now = Date()
        for r in relayItems where r.stage == .sending && !transferring.contains(r.id) {
            if !force, let at = r.retryAt, at > now { continue }
            if let file = Self.existingRelayFile(r.id) {
                if r.retryAt != nil { updateRelay(r.id) { $0.retryAt = nil } }
                handOver(itemId: r.id, file: file, fresh: (r.sendTries ?? 0) >= 2)
            } else {
                Self.log.notice("send of \(r.id, privacy: .public) has no file left; fetching it again")
                relayItems.removeAll { $0.id == r.id }
                enqueueFetch(r.id)
            }
        }
        scheduleRetryWake()
    }

    /// The watchdog. A send with nothing new for ten minutes was only ever
    /// labelled: WatchConnectivity never says why a transfer has stopped,
    /// and one it had dropped sat on the page until somebody pressed Sync
    /// Now. Now it is cancelled and handed over again — the pieces the
    /// watch holds left out — when the watch has been heard from since the
    /// send last moved, which rules out a watch merely out of reach, or
    /// after half a day whatever. Each restart doubles the wait before the
    /// next.
    func checkStuckSends(now: Date = Date()) {
        for r in relayItems where r.stage == .sending && transferring.contains(r.id) {
            guard let moved = r.movedAt else { continue }
            let quiet = now.timeIntervalSince(moved)
            let limit = min(Self.stuckLongest, RelayItem.stuckAfter * pow(2, Double(r.sendTries ?? 0)))
            guard quiet > limit else { continue }
            let awake = watchHeardAt.map { $0 > moved.addingTimeInterval(60) } ?? false
            guard awake || quiet > Self.stuckWhatever else { continue }
            if let reason = watchCantTake(r.bytes ?? 0) {
                if r.note != reason { updateRelay(r.id) { $0.note = reason } }
                continue
            }
            restartSend(r.id, reason: "Nothing reached the watch for \(Int(quiet / 60)) min; sent again", after: 0)
        }
    }

    /// Cancel what is in flight of a send and hand it over again, now or
    /// after a wait. Never a failure: the file is here, and the watch
    /// still wants it.
    private func restartSend(_ itemId: String, reason: String, after delay: TimeInterval) {
        cancelTransfers(itemId)
        transferring.removeAll { $0 == itemId }
        currentSend[itemId] = nil
        forgetPieceTries(itemId)
        Self.removePieces(itemId)
        let tries = (relayItems.first { $0.id == itemId }?.sendTries ?? 0) + 1
        Self.log.error("send of \(itemId, privacy: .public) to the watch started again, try \(tries + 1): \(reason, privacy: .public)")
        updateRelay(itemId) { r in
            r.stage = .sending
            r.sendTries = tries
            r.note = reason
            r.movedAt = Date()
            r.retryAt = delay > 0 ? Date().addingTimeInterval(delay) : nil
        }
        persistRelay()
        if delay > 0 { scheduleRetryWake() } else { resumeIdleSends() }
    }

    /// One transfer has finished, or failed. A piece that arrived goes
    /// from here; the whole file stays until the watch says it landed.
    func finishedTransfer(metadata: [String: Any]?, file: URL, error: Error?, othersHeld: Bool) {
        guard let itemId = metadata?[WatchFileTransfer.itemKey] as? String else {
            // A list: a playlist's songs, the books in progress.
            try? FileManager.default.removeItem(at: file)
            return
        }
        let piece = metadata?[WatchFileTransfer.pieceKey] as? Int
        let attempt = metadata?[Self.attemptKey] as? String
        // After a relaunch nothing is known of the send: whatever
        // WatchConnectivity still holds is the current one.
        let stale = attempt != nil && currentSend[itemId] != nil && currentSend[itemId] != attempt
        guard !stale, transferring.contains(itemId) else {
            if piece != nil { try? FileManager.default.removeItem(at: file) }
            return
        }
        if let error {
            pieceFailed(itemId, piece: piece, file: file, metadata: metadata ?? [:], error: error)
            return
        }
        if piece != nil { try? FileManager.default.removeItem(at: file) }
        pieceTries["\(itemId)#\(piece ?? 0)"] = nil
        if othersHeld {
            updateRelay(itemId) { $0.movedAt = Date() }
            if let piece, let count = metadata?[WatchFileTransfer.piecesKey] as? Int, piece == 0 || piece == count - 1 {
                Self.log.notice("piece \(piece + 1) of \(count) of \(itemId, privacy: .public) delivered")
            }
            return
        }
        transferring.removeAll { $0 == itemId }
        currentSend[itemId] = nil
        forgetPieceTries(itemId)
        Self.removePieces(itemId)
        Self.log.notice("\(itemId, privacy: .public) is across; kept here until the watch says it landed")
        updateRelay(itemId) { r in
            r.stage = .confirming
            r.transferFraction = 1
            r.movedAt = Date()
            r.note = nil
        }
        lastProgressSentAt[itemId] = nil
        persistRelay()
    }

    /// One transfer failed on its way. That much goes again by itself, a
    /// few times; past that, or with the watch out of room, the send is
    /// put down and started again later. It used to end the whole send,
    /// throw the fetched file away and tell the watch the phone had failed.
    private func pieceFailed(_ itemId: String, piece: Int?, file: URL, metadata: [String: Any], error: Error) {
        let key = "\(itemId)#\(piece ?? 0)"
        let tries = (pieceTries[key] ?? 0) + 1
        pieceTries[key] = tries
        let ns = error as NSError
        let what = piece.map { "piece \($0 + 1)" } ?? "the file"
        Self.log.error("\(what, privacy: .public) of \(itemId, privacy: .public) failed on its way, try \(tries): \(ns.localizedDescription, privacy: .public)")
        if ns.domain == WCErrorDomain, ns.code == WCError.Code.insufficientSpace.rawValue {
            restartSend(itemId, reason: "The watch is out of room", after: 30 * 60)
            return
        }
        guard tries <= Self.pieceTryLimit else {
            let sendTries = (relayItems.first { $0.id == itemId }?.sendTries ?? 0) + 1
            restartSend(itemId, reason: "The send kept failing: \(ns.localizedDescription)", after: Self.backoff(sendTries))
            return
        }
        let attempt = metadata[Self.attemptKey] as? String
        let testing = isTestingTransfers
        Task {
            if !testing { try? await Task.sleep(for: .seconds(Double(tries) * 2)) }
            guard transferring.contains(itemId), currentSend[itemId] == nil || currentSend[itemId] == attempt else { return }
            var again = file
            if !FileManager.default.fileExists(atPath: file.path) {
                // The piece has gone; cut from the whole file again.
                guard let piece, let count = metadata[WatchFileTransfer.piecesKey] as? Int,
                      let whole = Self.existingRelayFile(itemId) else {
                    Self.log.error("send of \(itemId, privacy: .public) has no file left; fetching it again")
                    transferring.removeAll { $0 == itemId }
                    relayItems.removeAll { $0.id == itemId }
                    enqueueFetch(itemId)
                    return
                }
                let folder = Self.piecesFolder(itemId, send: attempt ?? "again")
                guard let cut = await Task.detached(priority: .utility, operation: {
                    Self.writePiece(of: whole, index: piece, count: count, into: folder)
                }).value else {
                    restartSend(itemId, reason: "A piece couldn't be cut again", after: Self.backoff(1))
                    return
                }
                again = cut.file
            }
            transfer(again, metadata: metadata)
            updateRelay(itemId) { $0.movedAt = Date() }
        }
    }

    /// The watch has the file: the phone's copy goes, and the row with it.
    private func delivered(_ itemId: String, why: String) {
        guard relayItems.contains(where: { $0.id == itemId }) || Self.existingRelayFile(itemId) != nil else { return }
        Self.log.notice("\(itemId, privacy: .public) delivered to the watch: \(why, privacy: .public)")
        // Everything a cancel clears, and the queue moves on: room in the
        // staging folder may be what it was waiting for.
        cancelFetch(itemId)
    }

    /// The watch says something from the phone didn't survive the trip.
    ///
    /// A piece — or a small file that went whole, which the watch reports
    /// as piece 0 with no send — failed its checksum or couldn't be kept:
    /// that much is sent again. No piece at all means the whole file,
    /// every piece of which passed, measured short on the watch: it was
    /// short when the phone had it, so the phone's copy goes and the item
    /// is fetched again.
    private func arrivedBad(_ itemId: String, send: String?, piece: Int?, reason: String) {
        guard let row = relayItems.first(where: { $0.id == itemId }), row.stage == .sending || row.stage == .confirming else { return }
        guard let piece else {
            cancelTransfers(itemId)
            transferring.removeAll { $0 == itemId }
            currentSend[itemId] = nil
            forgetPieceTries(itemId)
            Self.removePieces(itemId)
            if let file = Self.existingRelayFile(itemId) { try? FileManager.default.removeItem(at: file) }
            fetchFailed(itemId, reason: "It arrived incomplete on the watch")
            return
        }
        guard let whole = Self.existingRelayFile(itemId) else {
            transferring.removeAll { $0 == itemId }
            relayItems.removeAll { $0.id == itemId }
            enqueueFetch(itemId)
            return
        }
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: whole.path))?[.size] as? NSNumber)?.int64Value ?? 0
        // Of a send this file is no longer part of: nothing to send again.
        if let send, send != Self.sendId(whole, bytes: bytes) { return }
        let key = "\(itemId)#\(piece)"
        let tries = (pieceTries[key] ?? 0) + 1
        pieceTries[key] = tries
        guard tries <= Self.pieceTryLimit else {
            restartSend(itemId, reason: "The watch couldn't keep it: \(reason)", after: Self.backoff((row.sendTries ?? 0) + 1))
            return
        }
        let attempt = currentSend[itemId] ?? UUID().uuidString
        currentSend[itemId] = attempt
        if !transferring.contains(itemId) { transferring.append(itemId) }
        updateRelay(itemId) { r in
            r.stage = .sending
            r.movedAt = Date()
            r.note = nil
        }
        let folder = Self.piecesFolder(itemId, send: attempt)
        let count = Int((bytes + WatchFileTransfer.pieceBytes - 1) / WatchFileTransfer.pieceBytes)
        Task {
            let again: Outgoing? = await Task.detached(priority: .utility) {
                guard bytes > WatchFileTransfer.pieceBytes else {
                    return WatchFileTransfer.sha256(of: whole).map { Outgoing(file: whole, piece: nil, count: 1, sha: $0) }
                }
                return piece < count ? Self.writePiece(of: whole, index: piece, count: count, into: folder) : nil
            }.value
            guard transferring.contains(itemId), currentSend[itemId] == attempt else { return }
            guard let again else {
                restartSend(itemId, reason: "A piece couldn't be cut again", after: Self.backoff(1))
                return
            }
            Self.log.notice("sending \(again.piece.map { "piece \($0 + 1)" } ?? "the file", privacy: .public) of \(itemId, privacy: .public) again: \(reason, privacy: .public)")
            transfer(again.file, metadata: Self.transferMetadata(itemId: itemId, file: whole, bytes: bytes, seconds: nil, attempt: attempt, outgoing: again))
            watchTransfers()
        }
    }

    /// Where a send's pieces wait for their transfers.
    nonisolated private static func piecesFolder(_ itemId: String, send: String) -> URL {
        relayFolder.appendingPathComponent("Pieces", isDirectory: true)
            .appendingPathComponent(JellyfinClient.pathId(itemId), isDirectory: true)
            .appendingPathComponent(send, isDirectory: true)
    }

    nonisolated private static func removePieces(_ itemId: String) {
        let folder = relayFolder.appendingPathComponent("Pieces", isDirectory: true)
            .appendingPathComponent(JellyfinClient.pathId(itemId), isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }

    /// What goes to WatchConnectivity for a file: the file itself when it
    /// is small enough to go whole, otherwise its pieces of
    /// `WatchFileTransfer.pieceBytes`, in order, less those `held` on the
    /// watch already. Each with its checksum. Nil if any of it couldn't be
    /// read or written.
    nonisolated static func prepare(_ file: URL, bytes: Int64, into folder: URL, skipping held: Set<Int> = []) -> [Outgoing]? {
        guard bytes > WatchFileTransfer.pieceBytes else {
            return WatchFileTransfer.sha256(of: file).map { [Outgoing(file: file, piece: nil, count: 1, sha: $0)] }
        }
        let count = Int((bytes + WatchFileTransfer.pieceBytes - 1) / WatchFileTransfer.pieceBytes)
        try? FileManager.default.removeItem(at: folder)
        var pieces: [Outgoing] = []
        for index in 0..<count where !held.contains(index) {
            guard let piece = writePiece(of: file, index: index, count: count, into: folder) else { return nil }
            pieces.append(piece)
        }
        return pieces
    }

    /// One piece of a file, cut from its place: for the first send, and
    /// for a piece that has to go again after its own file has gone.
    nonisolated static func writePiece(of file: URL, index: Int, count: Int, into folder: URL) -> Outgoing? {
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              let input = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? input.close() }
        guard (try? input.seek(toOffset: UInt64(Int64(index) * WatchFileTransfer.pieceBytes))) != nil else { return nil }
        let piece = folder.appendingPathComponent("\(index).part")
        try? fm.removeItem(at: piece)
        guard fm.createFile(atPath: piece.path, contents: nil), let output = try? FileHandle(forWritingTo: piece) else { return nil }
        var written: Int64 = 0
        while written < WatchFileTransfer.pieceBytes {
            let want = Int(min(Int64(1024 * 1024), WatchFileTransfer.pieceBytes - written))
            guard let data = try? input.read(upToCount: want), !data.isEmpty else { break }
            guard (try? output.write(contentsOf: data)) != nil else { try? output.close(); return nil }
            written += Int64(data.count)
        }
        try? output.close()
        guard written > 0, let sha = WatchFileTransfer.sha256(of: piece) else {
            try? fm.removeItem(at: piece)
            return nil
        }
        return Outgoing(file: piece, piece: index, count: count, sha: sha)
    }

    /// How far each item's send has got, from what WatchConnectivity still
    /// holds: pieces no longer held have arrived, and count whole.
    private static func sentFractions(_ transfers: [WCSessionFileTransfer]) -> [String: Double] {
        var sends: [String: (count: Int, held: Int, sent: Double)] = [:]
        var result: [String: Double] = [:]
        for transfer in transfers {
            let m = transfer.file.metadata
            guard let itemId = m?[WatchFileTransfer.itemKey] as? String else { continue }
            guard let count = m?[WatchFileTransfer.piecesKey] as? Int, count > 0 else {
                result[itemId] = transfer.progress.fractionCompleted
                continue
            }
            var s = sends[itemId] ?? (count, 0, 0)
            s.held += 1
            s.sent += transfer.progress.fractionCompleted
            sends[itemId] = s
        }
        for (itemId, s) in sends {
            result[itemId] = min(1, max(0, (Double(s.count - s.held) + s.sent) / Double(s.count)))
        }
        return result
    }

    /// The send to the watch has failed: what is left of it goes, and the
    /// watch is told, which asks again or fetches for itself.
    private func sendFailed(_ itemId: String, reason: String) {
        guard transferring.contains(itemId) else { return }
        Self.log.error("transfer to the watch failed: \(itemId, privacy: .public) \(reason, privacy: .public)")
        transferring.removeAll { $0 == itemId }
        currentSend[itemId] = nil
        cancelTransfers(itemId)
        forgetPieceTries(itemId)
        Self.removePieces(itemId)
        if let file = Self.existingRelayFile(itemId) { try? FileManager.default.removeItem(at: file) }
        updateRelay(itemId) { r in
            r.stage = .failed
            r.failure = reason
        }
        send(.fetchFailed(itemId: itemId, reason: "The transfer to the watch failed"))
    }

    func take(_ events: [WatchProgressEvent]) {
        let known = Set(pendingEvents.map(\.id)).union(settledIds)
        for event in events where !known.contains(event.id) {
            // A book's newer position makes an older one still waiting moot.
            if !event.played {
                for older in pendingEvents where older.accountKey == event.accountKey && older.itemId == event.itemId && !older.played && older.at <= event.at {
                    settle(older)
                }
                if pendingEvents.contains(where: { $0.accountKey == event.accountKey && $0.itemId == event.itemId && !$0.played && $0.at > event.at }) {
                    settle(event)
                    continue
                }
            }
            pendingEvents.append(event)
        }
        persistPending()
        forward()
    }

    /// Take the watch's events and answer once the server has them, or
    /// after `limit`: the watch keeps whatever isn't named, so its place in
    /// a book isn't overwritten by the server's older one meanwhile.
    private func takeAndAnswer(_ events: [WatchProgressEvent], within limit: Duration) async -> [UUID] {
        take(events)
        let ids = Set(events.map(\.id))
        let deadline = ContinuousClock.now + limit
        while forwardTask != nil, pendingEvents.contains(where: { ids.contains($0.id) }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(150))
        }
        let settled = Set(settledIds)
        return events.map(\.id).filter { settled.contains($0) }
    }

    private func persistPending() {
        UserDefaults.standard.set(try? JSONEncoder().encode(pendingEvents), forKey: "watch_forward_pending")
    }

    private func settle(_ event: WatchProgressEvent) {
        pendingEvents.removeAll { $0.id == event.id }
        persistPending()
        settledIds.append(event.id)
        if settledIds.count > 400 { settledIds.removeFirst(settledIds.count - 400) }
        UserDefaults.standard.set(settledIds.map(\.uuidString), forKey: "watch_forward_settled")
    }

    /// Send what the watch handed over, oldest first, including what
    /// arrives on the way. Each event lands or stays; a server blip keeps
    /// the rest, and they are tried again in a minute while the app is up,
    /// when the server comes back, and when the app comes forward.
    func forward() {
        guard forwardTask == nil, !pendingEvents.isEmpty else { return }
        forwardRetry?.cancel()
        forwardRetry = nil
        forwardTask = Task {
            // Woken by the watch in the background, the app has seconds;
            // this asks for enough to finish what it started.
            let hold = UIApplication.shared.beginBackgroundTask(withName: "WatchForward")
            defer {
                forwardTask = nil
                if hold != .invalid { UIApplication.shared.endBackgroundTask(hold) }
            }
            let client = JellyfinClient.shared
            guard client.isSignedIn, !client.isOffline else { return }
            // Another account's events wait for that account to be signed in
            // again. Once it has been removed from this phone they never can go.
            let saved = Set(client.accounts.map(\.accountKey))
            for event in pendingEvents where !event.belongs(to: client.session?.accountKey) {
                if let key = event.accountKey, !saved.contains(key) { settle(event) }
            }
            while let event = pendingEvents.first(where: { $0.belongs(to: client.session?.accountKey) }) {
                do {
                    if try await deliver(event, with: client) { lastForwardedAt = Date() }
                    settle(event)
                } catch is CancellationError {
                    return
                } catch APIError.server(let status, _) where (400..<500).contains(status) && ![401, 403, 408, 429].contains(status) {
                    // Never going to land — the item is gone — and it would
                    // hold up everything behind it.
                    Self.log.error("server refused a watch event for \(event.itemId, privacy: .public) with \(status); dropping it")
                    settle(event)
                } catch {
                    Self.log.error("forward failed: \(error.localizedDescription, privacy: .public)")
                    retryForward()
                    return
                }
            }
        }
    }

    private func retryForward() {
        guard forwardRetry == nil else { return }
        forwardRetry = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            forwardRetry = nil
            forward()
        }
    }

    /// The same two routes the phone's own offline sync uses. A play that
    /// the watch streamed was counted by the server when the stream began,
    /// so it is told as a stopped report at the end; a play from the
    /// watch's own copy is counted here with the played-items route.
    ///
    /// A book's event is weighed first. One heard before the book was last
    /// started anywhere else — here, on the web — or older than a position
    /// already sent, is dropped: the newer listening wins. A position for a
    /// book the server has as finished is someone starting it again, and
    /// says so first, since a stopped report leaves the tick where it is.
    /// False when dropped.
    private func deliver(_ event: WatchProgressEvent, with client: JellyfinClient) async throws -> Bool {
        var server: UserData?
        var runTimeTicks: Int64 = 0
        if event.isAudiobook {
            if !event.played, let sent = lastSentAt[event.itemId], sent.timeIntervalSince(event.at) > 0 {
                Self.log.notice("watch position for \(event.itemId, privacy: .public) is older than one already sent; dropping it")
                return false
            }
            let item = try await client.itemsByIds([event.itemId]).first
            server = item?.UserData
            runTimeTicks = item?.RunTimeTicks ?? 0
            if BookProgress.isStale(eventAt: event.at, serverLastPlayed: BookProgress.date(fromServer: server?.LastPlayedDate)) {
                Self.log.notice("watch position for \(event.itemId, privacy: .public) predates the book's last play; dropping it")
                return false
            }
        }
        if event.played, !event.streamed {
            try await client.markPlayed(event.itemId, played: true, at: event.at)
        } else {
            if event.isAudiobook, !event.played, server?.Played == true,
               !BookProgress.isFinished(positionTicks: event.positionTicks, runTimeTicks: runTimeTicks) {
                try await client.markPlayed(event.itemId, played: false)
            }
            try await client.reportPlaybackStoppedOrThrow(PlaybackReport(
                itemId: event.itemId, mediaSourceId: nil, playSessionId: nil,
                positionSeconds: Double(max(0, event.positionTicks)) / 10_000_000,
                isPaused: true, isTranscode: false
            ))
        }
        if event.isAudiobook {
            lastSentAt[event.itemId] = max(lastSentAt[event.itemId] ?? .distantPast, event.at)
            UserDefaults.standard.set(lastSentAt, forKey: "watch_forward_last_sent")
        }
        // The phone's own copy of the book, if it has one, moves too — as the
        // server's word, since the server has just been told.
        DownloadManager.shared.applyServerState(
            itemId: event.itemId,
            positionTicks: event.played ? 0 : event.positionTicks,
            played: event.played
        )
        LibraryIndex.shared.patchUserData(event.itemId) {
            if event.played { $0.Played = true; $0.PlaybackPositionTicks = 0 } else { $0.PlaybackPositionTicks = event.positionTicks }
        }
        ItemMutations.shared.changed()
        return true
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let paired = session.isPaired
        let installed = session.isWatchAppInstalled
        let reachable = session.isReachable
        let context = session.receivedApplicationContext
        // Only an activated session knows its outstanding transfers; read
        // before this, the list is empty and a send in flight is forgotten.
        let transfers = session.outstandingFileTransfers
        Task { @MainActor in
            for (id, sent) in Self.sentFractions(transfers) {
                Self.log.notice("send of \(id, privacy: .public) to the watch still under way, \(Int(sent * 100))%")
                if !transferring.contains(id) { transferring.append(id) }
                // The clock starts again: nothing was watching while the app
                // was gone, and a send that moved then would read as stuck.
                updateRelay(id) { $0.stage = .sending; $0.transferFraction = sent; $0.movedAt = Date() }
            }
            if !transferring.isEmpty { watchTransfers() }
            // A row left sending with nothing in WatchConnectivity: the app
            // was killed before its pieces were queued, or the session wasn't
            // up when the file landed. The file goes over again, or is
            // fetched again if it is gone; left alone, it waits forever.
            //
            // After a few seconds, not at once: a send that finished while
            // the app was gone reports so just after activation, and a row
            // still marked sending in that moment had a whole book sent again.
            if activationState == .activated {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(10))
                    let idle = relayItems.filter { $0.stage == .sending && !transferring.contains($0.id) }.count
                    if idle > 0 { Self.log.notice("\(idle) send(s) to the watch with nothing in flight; handing over again") }
                    resumeIdleSends()
                }
            }
            isActivated = activationState == .activated
            isPaired = paired
            isWatchAppInstalled = installed
            isReachable = reachable
            if !context.isEmpty { apply(context) }
            if installed { sendContext(now: true) }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // A new watch: the session is re-activated for it.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let paired = session.isPaired
        let installed = session.isWatchAppInstalled
        Task { @MainActor in
            isPaired = paired
            isWatchAppInstalled = installed
            if installed { sendContext(now: true) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in isReachable = reachable }
    }

    /// A file from the watch: its log. Moved at once — the system deletes
    /// it when this returns — into Documents/WatchLogs under its own name.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?[WatchFileTransfer.kindKey] as? String == WatchFileTransfer.logsKind else {
            Self.log.error("a file of no known kind arrived from the watch: \(String(describing: file.metadata), privacy: .public)")
            return
        }
        let destination = Self.logsFolder.appendingPathComponent(file.fileURL.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: file.fileURL, to: destination)
            Self.log.notice("the watch's log arrived: \(destination.lastPathComponent, privacy: .public)")
        } catch {
            Self.log.error("couldn't keep the watch's log: \(error.localizedDescription, privacy: .public)")
        }
        Task { @MainActor in reloadWatchLogs() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in apply(applicationContext) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let decoded = WatchSync.unpack(WatchMessage.self, from: message) else {
            replyHandler(WatchSync.pack(WatchReply(ok: false, note: "unreadable")))
            return
        }
        Task { @MainActor in
            if case .requestContext = decoded {
                // No context when the sign-in can't be read: the watch
                // keeps the one it has.
                guard let context = await buildContext() else {
                    replyHandler(WatchSync.pack(WatchReply(ok: false, note: "the sign-in can't be read just now")))
                    return
                }
                lastContextSentAt = Date()
                replyHandler(WatchSync.pack(WatchReply(ok: true, context: context)))
                return
            }
            if case .requestPlayback = decoded {
                let playback = await WatchRemote.shared.state(withArtwork: true)
                replyHandler(WatchSync.pack(WatchReply(ok: true, playback: playback)))
                return
            }
            if case .relayGet(let path, let server, let userId, let id, let piece) = decoded {
                watchHeardAt = Date()
                replyHandler(WatchSync.pack(await relay(path: path, server: server, userId: userId, id: id, piece: piece)))
                return
            }
            // Listening is answered once it has reached the server, well
            // inside the watch's fifteen-second patience.
            if case .progress(let events) = decoded {
                Self.log.notice("from the watch: \(events.count) listening event\(events.count == 1 ? "" : "s")")
                let settled = await takeAndAnswer(events, within: .seconds(9))
                replyHandler(WatchSync.pack(WatchReply(ok: true, delivered: settled)))
                return
            }
            handle(decoded)
            replyHandler(WatchSync.pack(WatchReply(ok: true)))
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let decoded = WatchSync.unpack(WatchMessage.self, from: message) else { return }
        Task { @MainActor in handle(decoded) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let decoded = WatchSync.unpack(WatchMessage.self, from: userInfo) else {
            Self.log.error("unreadable transfer from the watch: \(userInfo.keys.joined(separator: ","), privacy: .public)")
            return
        }
        Task { @MainActor in handle(decoded) }
    }

    /// A file handed to the watch has crossed, or not — see
    /// `finishedTransfer`. A piece is one of many: the send is across when
    /// WatchConnectivity holds no other transfer of the same start of it.
    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let metadata = fileTransfer.file.metadata
        let itemId = metadata?[WatchFileTransfer.itemKey] as? String
        let attempt = metadata?[Self.attemptKey] as? String
        let file = fileTransfer.file.fileURL
        let othersHeld = itemId.map { id in
            session.outstandingFileTransfers.contains {
                $0 !== fileTransfer && $0.file.metadata?[WatchFileTransfer.itemKey] as? String == id
                    && $0.file.metadata?[Self.attemptKey] as? String == attempt
            }
        } ?? false
        nonisolated(unsafe) let sent = metadata
        Task { @MainActor in
            finishedTransfer(metadata: sent, file: file, error: error, othersHeld: othersHeld)
        }
    }
}

// MARK: - The relay session

extension WatchLink: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let itemId = taskItem(downloadTask) else { return }
        Task { @MainActor in
            if fetching.contains(itemId), totalBytesWritten > (lastMovement[itemId]?.bytes ?? -1) {
                lastMovement[itemId] = (totalBytesWritten, Date())
            }
            // The server sends a transcode with no length; then the estimate
            // is the item's runtime at the bitrate.
            let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (fetchEstimates[itemId] ?? 0)
            guard expected > 0 else { return }
            let fraction = min(0.99, Double(totalBytesWritten) / Double(expected))
            updateRelay(itemId) { $0.downloadFraction = fraction }
            let tenth = Int(fraction * 10)
            if tenth > (loggedTenth[itemId] ?? 0) {
                loggedTenth[itemId] = tenth
                Self.log.notice("fetching \(itemId, privacy: .public): \(tenth * 10)%, \(totalBytesWritten / (1024 * 1024))MB")
            }
            reportProgress(itemId, fraction * Self.fetchShare)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let itemId = taskItem(downloadTask) else {
            try? FileManager.default.removeItem(at: location)
            return
        }
        if let old = Self.existingRelayFile(itemId) { try? FileManager.default.removeItem(at: old) }
        let destination = Self.relayFile(itemId, ext: Self.taskInfo(downloadTask).ext)
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        var moved = false
        if (200..<300).contains(status) {
            moved = (try? FileManager.default.moveItem(at: location, to: destination)) != nil
        }
        Task { @MainActor in
            if moved {
                await fetched(itemId: itemId, at: destination, expectedSeconds: nil)
            } else {
                // A refusal or a missing item won't pass; a 5xx may.
                fetchFailed(itemId, reason: status == 401 ? "The server refused the sign-in" : "Server error \(status)",
                            permanent: [401, 403, 404].contains(status))
            }
        }
    }

    /// A download that ended short. Cut off — the connection dropped, the
    /// app was closed from the switcher, the phone slept through it — it is
    /// picked up again here, from where it stopped when the server allows
    /// it. Told to the watch as a failure, it was asked for again and
    /// started over from nothing: an hour of a long book, lost each time.
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let info = (error as NSError).userInfo
        let code = (error as? URLError)?.code
        // Cancelled by the system rather than by this app: this app's own
        // cancels take the task out of the map first. The map may be gone
        // by the time a closed app hears of it, so the task says whose.
        let bySystem = code == .cancelled && info[NSURLErrorBackgroundTaskCancelledReasonKey] != nil
        let mapped = taskItem(task)
        guard let itemId = mapped ?? (bySystem ? Self.taskInfo(task).itemId : nil) else { return }
        let taskId = task.taskIdentifier
        let resumeData = info[NSURLSessionDownloadTaskResumeData] as? Data
        let transient: Set<URLError.Code> = [.networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .callIsActive, .backgroundSessionWasDisconnected]
        let cutOff = bySystem || resumeData != nil || code.map(transient.contains) == true
        Task { @MainActor in
            // Placed by its description, not the map: a task from before a
            // kill, whose item launch may already have started again.
            if mapped == nil, fetching.contains(itemId) || fetchQueue.contains(itemId) { return }
            if cutOff, let resumeData { Self.saveResumeData(resumeData, for: itemId) }
            taskMap.withLock { map in map[taskId] = nil }
            if fetching.contains(itemId) {
                // Cut off, it goes back to the head of the queue with what
                // was learned of it; failed or cancelled, all of it goes.
                let item = fetchItems[itemId]
                forget(itemId)
                if cutOff { fetchItems[itemId] = item }
            }
            if code == .cancelled, !bySystem {
                persistFetches()
                pumpFetches()
                return
            }
            guard cutOff else {
                fetchFailed(itemId, reason: error.localizedDescription)
                return
            }
            let tries = (resumes[itemId] ?? 0) + 1
            resumes[itemId] = tries
            guard tries <= Self.resumeLimit else {
                Self.log.error("fetch of \(itemId, privacy: .public) cut off \(tries) times; giving up")
                fetchFailed(itemId, reason: error.localizedDescription)
                return
            }
            Self.log.error("fetch of \(itemId, privacy: .public) cut off (\(error.localizedDescription, privacy: .public)); picking it up again \(resumeData == nil ? "from the start" : "from where it stopped", privacy: .public), try \(tries + 1)")
            if !fetchQueue.contains(itemId) { fetchQueue.insert(itemId, at: 0) }
            persistFetches()
            pumpFetches()
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in releaseFetchWake() }
    }
}

/// One item fetched for the watch, for Settings.
/// One thing "Download to Apple Watch" was tapped for, on the list until it
/// is taken off — see `WatchLink.wants`.
struct WatchWant: Codable, Hashable, Identifiable, Sendable {
    var request: WatchDownloadRequest
    var addedAt = Date()
    /// When its contents were last sent to the watch.
    var lastSentAt: Date?
    /// Who asked (`SavedSession.accountKey`): the plan names it only while
    /// they are signed in. Nil from a build before this, until the next
    /// context gives it to whoever is signed in then.
    var account: String?

    var id: String { request.key }

    /// Its standing, from what the watch last said of it.
    func status(_ state: WatchWantState?) -> (text: String, done: Bool) {
        guard let state else { return ("Waiting for the watch", false) }
        if state.needsContents { return ("Being looked up", false) }
        if state.count == 0 { return ("Nothing to fetch", true) }
        let whole = request.kind == .book || request.kind == .song
        if state.complete >= state.count { return ("On the watch", true) }
        var text = whole ? "Arriving" : "\(state.complete) of \(state.count) on the watch"
        if state.failed > 0 { text += whole ? ", failed for now" : " · \(state.failed) failed for now" }
        return (text, false)
    }
}

struct RelayItem: Codable, Hashable, Identifiable, Sendable {
    enum Stage: String, Codable, Sendable {
        /// `confirming`: every byte has crossed, and the phone keeps its
        /// copy until the watch says the file landed.
        case waiting, downloading, sending, confirming, delivered, failed
        var isFinished: Bool { self == .delivered || self == .failed }
    }

    var id: String
    var title: String?
    var stage: Stage = .waiting
    /// From the server to the phone; nil before it starts.
    var downloadFraction: Double?
    /// From the phone to the watch; nil before it starts.
    var transferFraction: Double?
    var failure: String?
    var updatedAt = Date()
    /// When the watch asked; nil for a row older than the field.
    var askedAt: Date?
    /// When the send to the watch last got anywhere: the moment it was
    /// handed over, and each time WatchConnectivity reported more of it
    /// across. A send that sits for long is said so on its row, since
    /// WatchConnectivity itself never says why one has stopped — a watch
    /// out of reach, locked, or out of room all look the same from here.
    var movedAt: Date?
    /// The fetched file's size, once there is one.
    var bytes: Int64?
    /// Fetches that failed for a passing reason, and when the next try is
    /// due — for a send put down to be started again, when that is.
    var tries: Int?
    var retryAt: Date?
    /// How many times the send has been started again.
    var sendTries: Int?
    /// Why a send is being held or was started again, for its row.
    var note: String?
    /// Who was signed in when the watch asked: the fetch waits while
    /// somebody else is. Nil for a row older than the field.
    var account: String?
    /// What the last fetch of this that measured short came to, in
    /// seconds — see `WatchLink.isWhole`.
    var shortSeconds: Double?

    /// A send that hasn't got anywhere for this long is called stuck.
    static let stuckAfter: TimeInterval = 10 * 60

    /// Whether this is a send to the watch that has stopped moving, as of
    /// `now` — a page that stays open passes the clock it is drawn with.
    func isStuck(at now: Date = Date()) -> Bool {
        guard stage == .sending, let movedAt else { return false }
        return now.timeIntervalSince(movedAt) > Self.stuckAfter
    }

    var isStuck: Bool { isStuck() }
}

#endif
