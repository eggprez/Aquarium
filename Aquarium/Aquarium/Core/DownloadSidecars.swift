//  The small files beside a finished download, fetched and caught up.
//
//  A download is whole offline only with its subtitles, the list of its
//  soundtracks, its skip markers and what the Info page says about it
//  (`DownloadSubtitles`, `DownloadAudioList`, `DownloadSegments`,
//  `DownloadItemInfo`). They were asked for once, in a task nobody waited
//  for, the moment the transfer ended — which for a season is in the
//  background, where the app is suspended before the answers come — and
//  three goes on a bad line marked the subtitles done for ever. The only
//  later try was playing the download with the server in reach: a season
//  downloaded at home and opened on a plane had no subtitles and no skip
//  buttons.
//
//  So they are fetched here, in two places:
//
//  - `fetchAfterFinish`, awaited by `DownloadManager.settle` inside the
//    background time the finished transfer already holds; and
//  - `sweep`, a catch-up over every finished download that still wants one
//    of them, run when the app comes forward and when the server answers
//    again (`DownloadManager.appBecameActive`, `connectivityChanged`).
//
//  Only the server's own word ends the job: the list fetched, or the server
//  saying there is nothing or no such item. A request that got no answer, a
//  time-out or a 5xx teaches nothing; it is tried again later, further apart
//  each time, and a pass stops at the first one rather than ask a server
//  that is away about every download in turn.
//
//  Downloads are every account's on the device. They are asked about as the
//  account signed in, on the server they came from; an item that account is
//  told does not exist is left for the one that downloaded it.

#if !os(tvOS)
import Foundation
import OSLog

/// How a go at a download's small files ended.
enum SidecarOutcome: Sendable, Equatable {
    /// Nothing more to ask.
    case settled
    /// The server answered, and something it refused is worth another go.
    case pending
    /// The server says there is no such item for this account, which did
    /// not download it: left for the account that did.
    case hidden
    /// Not asked: another server's, being fetched already, or put off.
    case skipped
    /// No answer worth the name. Nothing was learned.
    case unreached
}

@MainActor
enum DownloadSidecars {
    private static let log = Logger(subsystem: DownloadManager.bundleID, category: "downloads")

    /// What has been learned that no other file in the folder says.
    static let fileName = "sidecars.json"

    struct Note: Codable, Equatable, Sendable {
        /// The server answered about the skip markers. With none, there is
        /// no `segments.json` to say they were ever asked for.
        var segmentsAsked = false
        /// The server told the account that downloaded this that it has no
        /// such item. Nothing more is asked.
        var gone = false
        /// Accounts told the same that did not download it. Not asked again
        /// as them; the owner still is.
        var hiddenFrom: [String] = []
        /// The server described the item with no file behind it to list the
        /// streams of: no subtitles or soundtracks to ask after.
        var noStreams = false
        /// Goes in a row on which the server answered for this download with
        /// trouble of its own (a 5xx), and when the next is due. A line that
        /// gave out is not counted: the catch-up as a whole waits that out.
        var failures = 0
        var retryAfter: Date?
    }

    nonisolated static func note(in folder: URL) -> Note? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(Note.self, from: data)
    }

    /// Nothing is written once the folder has gone — the download deleted
    /// mid-fetch.
    nonisolated static func save(_ note: Note, in folder: URL) {
        guard FileManager.default.fileExists(atPath: folder.path),
              let data = try? JSONEncoder().encode(note) else { return }
        var url = folder.appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// The server answered about the markers of the download in `folder`.
    nonisolated static func noteSegmentsAsked(in folder: URL) {
        var note = note(in: folder) ?? Note()
        guard !note.segmentsAsked else { return }
        note.segmentsAsked = true
        save(note, in: folder)
    }

    // MARK: What a download still wants

    struct Wants: Sendable, Equatable {
        var subtitles = false
        var audioList = false
        var segments = false
        var info = false
        var any: Bool { subtitles || audioList || segments || info }
        /// Whether the item itself has to be asked for.
        var item: Bool { subtitles || audioList || info }
    }

    /// Read off the disk and nothing else, so the catch-up can ask it of
    /// every download away from the main thread.
    nonisolated static func wants(in folder: URL) -> Wants {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else { return Wants() }
        let note = note(in: folder)
        if note?.gone == true { return Wants() }
        var wants = Wants()
        if let index = DownloadSubtitles.index(in: folder) {
            wants.subtitles = !(index.complete && index.entries.count == DownloadSubtitles.local(in: folder).count)
        } else {
            wants.subtitles = true
        }
        wants.audioList = !DownloadAudioList.exists(in: folder)
        if note?.noStreams == true {
            wants.subtitles = false
            wants.audioList = false
        }
        wants.segments = note?.segmentsAsked != true
            && !fm.fileExists(atPath: folder.appendingPathComponent(DownloadSegments.fileName).path)
        wants.info = !fm.fileExists(atPath: folder.appendingPathComponent(DownloadItemInfo.fileName).path)
        return wants
    }

    // MARK: Whose, and where from

    /// What a failed request says. A status the server chose is its answer
    /// (`refused`). Everything else is not: a server in trouble — a 5xx, "too
    /// many requests", something unreadable — is `fault`, and no route, a
    /// time-out or a sign-in it is not honouring just now is `unreached`.
    enum Failure: Equatable { case refused, fault, unreached }

    nonisolated static func failure(_ error: any Error) -> Failure {
        switch error {
        case APIError.server(let status, _):
            switch status {
            case 401: return .unreached
            case 408, 425, 429: return .fault
            case 400..<500: return .refused
            default: return .fault
            }
        case APIError.message: return .fault
        default: return .unreached
        }
    }

    /// Whether a download came from the server the signed-in account is on.
    /// A record keeps no server of its own: the account that downloaded it
    /// says, or failing that the address it was fetched from. With one
    /// server on the device there is nothing to tell apart.
    static func isFromThisServer(
        _ record: DownloadRecord, session: SavedSession, accounts known: [SavedSession]? = nil
    ) -> Bool {
        if record.ownerUserId == session.userId { return true }
        let accounts = known ?? JellyfinClient.shared.accounts
        if let owner = record.ownerUserId, let account = accounts.first(where: { $0.userId == owner }) {
            if let theirs = account.serverId, let ours = session.serverId { return theirs == ours }
            return account.server == session.server
        }
        if Set(accounts.map { $0.serverId ?? $0.server }).subtracting([session.serverId ?? session.server]).isEmpty {
            return true
        }
        guard let from = URLComponents(string: record.sourceURL), let host = from.host,
              let here = URLComponents(string: session.server) else { return true }
        return host.lowercased() == here.host?.lowercased() && from.port == here.port
    }

    // MARK: One download

    /// Downloads found, this launch, to want nothing more.
    private static var settled: Set<String> = []
    private static var inFlight: Set<String> = []

    /// How long a download the server was in trouble over waits before it
    /// is asked about again: a quarter of an hour, doubling to a day.
    nonisolated static func delay(afterFailures failures: Int) -> TimeInterval {
        min(24 * 3600, 900 * pow(2, Double(max(0, min(failures, 12) - 1))))
    }

    /// The clock, which a test moves.
    static var now: () -> Date = { Date() }

    /// The folder has gone, or what is in it is about to change.
    static func forget(_ itemId: String) {
        settled.remove(itemId)
    }

    /// Fetch whatever the finished download `itemId` still wants. Cheap once
    /// it wants nothing; never two at once for the same download.
    @discardableResult
    static func fetch(_ itemId: String) async -> SidecarOutcome {
        let manager = DownloadManager.shared
        guard let record = manager.record(for: itemId), record.status == .complete, !record.isAudio,
              !settled.contains(itemId) else { return .settled }
        guard !inFlight.contains(itemId), let session = JellyfinClient.shared.session,
              isFromThisServer(record, session: session) else { return .skipped }
        inFlight.insert(itemId)
        defer { inFlight.remove(itemId) }

        let folder = DownloadManager.folderPath(for: itemId)
        var wants = wants(in: folder)
        guard wants.any else {
            settled.insert(itemId)
            return .settled
        }
        var note = note(in: folder) ?? Note()
        let isOwners = record.ownerUserId == nil || record.ownerUserId == session.userId
        if !isOwners, note.hiddenFrom.contains(session.userId) { return .hidden }
        if let due = note.retryAfter, due > now() { return .skipped }
        // Subtitles the server was in trouble over wait out their own time
        // (`DownloadSubtitles.Index.retryAfter`), and the item is not asked
        // for on their account meanwhile.
        if wants.subtitles, let due = DownloadSubtitles.index(in: folder)?.retryAfter, due > now() {
            wants.subtitles = false
            guard wants.any else { return .skipped }
        }

        var outcome = SidecarOutcome.settled
        /// The worse of two: no answer outweighs a refusal, which outweighs done.
        func weigh(_ other: SidecarOutcome) {
            if other == .unreached {
                outcome = .unreached
            } else if other != .settled, outcome == .settled {
                outcome = .pending
            }
        }

        if wants.item {
            let item: BaseItem
            do {
                item = try await JellyfinClient.shared.itemFromServer(itemId)
            } catch {
                guard !(error is CancellationError), !Task.isCancelled else { return .skipped }
                switch failure(error) {
                case .refused:
                    // No such item, says the server. To the account that
                    // downloaded it, that is the end of it; to another, it
                    // may only be a library they are not let into.
                    if isOwners {
                        note.gone = true
                        note.retryAfter = nil
                        save(note, in: folder)
                        settled.insert(itemId)
                        log.notice("\(itemId, privacy: .public) is no longer on the server; nothing more to fetch for it")
                        return .settled
                    }
                    note.hiddenFrom.append(session.userId)
                    save(note, in: folder)
                    return .hidden
                case .fault:
                    return faulted(itemId, note: note, in: folder, error: error)
                case .unreached:
                    return .unreached
                }
            }
            // Signed out, or switched, while the server was answering: what
            // came back is not this account's to file.
            guard JellyfinClient.shared.session?.userId == session.userId,
                  let current = manager.record(for: itemId), current.status == .complete else { return .skipped }
            if wants.info { DownloadItemInfo.save(current.inItsVersion(item), into: folder) }
            // The version that was downloaded, which its address names; the
            // first of several versions has its own, differently numbered,
            // subtitle streams.
            let source = DownloadSubtitles.downloadedSource(of: item, record: current)
            if let source, source.MediaStreams != nil {
                if wants.audioList {
                    DownloadAudioList.save(
                        source: source, sourceURL: current.sourceURL, isStream: current.hlsPath != nil, into: folder)
                }
                if wants.subtitles {
                    weigh(await DownloadSubtitles.fetch(for: item, source: source, into: folder))
                }
            } else {
                // Its answer, and there is nothing in it to fetch: asked on
                // every pass otherwise, for good.
                note.noStreams = true
                save(note, in: folder)
            }
        }

        var serverInTrouble = false
        if wants.segments, outcome != .unreached {
            // With the item just seen to be there for this account, or the
            // account the one that downloaded it, "not found" is a server
            // with no markers to give: older than 10.10, or none made.
            let itemIsThere = wants.item || isOwners
            let (_, answered) = await DownloadSegments.ask(
                itemId: manager.record(for: itemId)?.markersId ?? itemId, into: folder, countsForOffline: false, noteNone: itemIsThere)
            switch answered {
            case .list: break
            case .none:
                if !itemIsThere {
                    note = Self.note(in: folder) ?? note
                    note.hiddenFrom.append(session.userId)
                    save(note, in: folder)
                    return .hidden
                }
            case .fault:
                serverInTrouble = true
                weigh(.unreached)
            case .unreached: weigh(.unreached)
            }
        }
        // Stopped part-way (a finish that ran out of time): nothing learned,
        // and nothing held against the server.
        if Task.isCancelled { return .skipped }

        // Read again: the fetchers above write to it too.
        note = Self.note(in: folder) ?? note
        switch outcome {
        case .unreached:
            return serverInTrouble ? faulted(itemId, note: note, in: folder, error: nil) : .unreached
        case .settled:
            if note.failures != 0 || note.retryAfter != nil {
                note.failures = 0
                note.retryAfter = nil
                save(note, in: folder)
            }
            guard !Self.wants(in: folder).any else { return .pending }
            settled.insert(itemId)
            return .settled
        default:
            return outcome
        }
    }

    /// The server answered with trouble of its own: this download waits, a
    /// while longer each time, and the pass it was part of stops.
    private static func faulted(_ itemId: String, note: Note, in folder: URL, error: (any Error)?) -> SidecarOutcome {
        var note = note
        note.failures += 1
        note.retryAfter = now().addingTimeInterval(delay(afterFailures: note.failures))
        save(note, in: folder)
        log.notice("""
            the server was in trouble over the small files of \(itemId, privacy: .public) (go \(note.failures)): \
            \(error.map { String(describing: $0) } ?? "a request failed", privacy: .public)
            """)
        return .unreached
    }

    // MARK: When a download finishes

    /// How long a finished transfer is kept waiting for its small files
    /// before the rest is left to the catch-up. The system gives a wake for
    /// a finished background transfer about half a minute.
    static var finishAllowance: Duration = .seconds(20)

    /// The fetch for a download that has just finished, given up — not
    /// counted as a failure — when it has taken `finishAllowance`.
    static func fetchAfterFinish(_ itemId: String) async {
        forget(itemId)
        guard JellyfinClient.shared.session != nil else { return }
        let work = Task { await fetch(itemId) }
        let limit = Task {
            try? await Task.sleep(for: finishAllowance)
            work.cancel()
        }
        _ = await work.value
        limit.cancel()
    }

    // MARK: The catch-up

    private static var sweeping = false
    private static var passFailures = 0
    private static var passRetryAfter: Date?
    private static var artworkPass: Task<Void, Never>?

    /// How long the catch-up leaves a server that gave no answer: a minute,
    /// doubling to an hour. The server answering the app again ends the wait.
    nonisolated static func passDelay(afterFailures failures: Int) -> TimeInterval {
        min(3600, 60 * pow(2, Double(max(0, min(failures, 8) - 1))))
    }

    /// Catch up every finished download that still wants one of its small
    /// files. Cheap to call often: it does nothing while it is already
    /// running, signed out, offline or waiting out a server that failed, and
    /// a download found complete is not looked at again this launch.
    /// `serverIsBack` when the server has just answered the app: the wait is
    /// over, and the pictures are caught up too.
    static func sweep(serverIsBack: Bool = false) {
        if serverIsBack {
            passFailures = 0
            passRetryAfter = nil
            catchUpArtwork()
        }
        guard !sweeping, mayAskNow else { return }
        guard DownloadManager.shared.records.contains(where: { isCandidate($0) }) else { return }
        Task { await catchUp() }
    }

    private static var mayAskNow: Bool {
        guard JellyfinClient.shared.session != nil, !JellyfinClient.shared.isOffline else { return false }
        if let due = passRetryAfter, due > now() { return false }
        return true
    }

    private static func isCandidate(_ record: DownloadRecord) -> Bool {
        record.status == .complete && !record.isAudio && !settled.contains(record.itemId)
    }

    /// One pass, oldest download first. Returns how many downloads the
    /// server was asked about.
    @discardableResult
    static func catchUp() async -> Int {
        guard !sweeping, mayAskNow else { return 0 }
        sweeping = true
        defer { sweeping = false }
        let candidates = DownloadManager.shared.records.filter { isCandidate($0) }
            .sorted { $0.createdAt < $1.createdAt }.map(\.itemId)
        guard !candidates.isEmpty else { return 0 }
        // Two or three small reads a download, off the main thread: a
        // library of them is hundreds, at the moment the app comes forward.
        let wanting = await Task.detached(priority: .utility) {
            candidates.filter { wants(in: DownloadManager.folderPath(for: $0)).any }
        }.value
        settled.formUnion(Set(candidates).subtracting(wanting))
        var asked = 0
        for itemId in wanting {
            let outcome = await fetch(itemId)
            if outcome != .skipped { asked += 1 }
            // A server that is away, or in trouble, is not asked about the
            // rest: each would wait out its own time-out to learn the same.
            if outcome == .unreached {
                passFailures += 1
                passRetryAfter = now().addingTimeInterval(passDelay(afterFailures: passFailures))
                return asked
            }
            guard JellyfinClient.shared.session != nil else { return asked }
        }
        passFailures = 0
        passRetryAfter = nil
        return asked
    }

    /// The pictures of downloads that were started with no server to give
    /// them, or made before pictures were kept. `DownloadArtwork.cache`
    /// already counts only an answer; this is the pass that was only ever
    /// made at launch. Stopped at the first request that gets no answer.
    private static func catchUpArtwork() {
        guard artworkPass == nil else { return }
        let records = DownloadManager.shared.records
        guard !records.isEmpty else { return }
        artworkPass = Task {
            await Task.detached(priority: .background) {
                for record in records {
                    guard await DownloadArtwork.cache(record) else { break }
                }
            }.value
            artworkPass = nil
        }
    }

    #if DEBUG
    /// Unit tests only: nothing remembered from the test before.
    static func resetForTests() {
        settled = []
        inFlight = []
        passFailures = 0
        passRetryAfter = nil
        now = { Date() }
        finishAllowance = .seconds(20)
    }

    static var isWaitingOutTheServerForTests: Bool { passRetryAfter != nil }
    static var isSweepingForTests: Bool { sweeping }
    #endif
}
#endif
