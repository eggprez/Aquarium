//  Staying awake behind a stream download.
//
//  A download that the server rewraps or encodes is fetched by the system
//  with or without the app, but the encode it is fetched from lives only as
//  long as somebody pings it: Jellyfin stops one a minute after its last
//  ping, and a suspended app pings nothing. The server then starts a new
//  encode at the next segment asked for, which leaves a hole in the sound, and
//  now and then answers 404 in between (see `DownloadRepair`).
//
//  iOS 26 has a kind of background task for this: work a person started,
//  carried on after they leave, with its progress shown in a Live Activity
//  for as long as it runs (`BGContinuedProcessingTask`). It is asked for as
//  the app leaves the front with a stream arriving, which is the last moment
//  it may be, and kept until no stream is — coming back to the app does not
//  end it, so a look at Control Centre doesn't put up one card after another.
//  While it runs the app does, and `DownloadManager` pings as it does in
//  front.
//
//  Everything here may be refused or taken away: by the system when it is
//  busy or the work looks stalled, or by the person, from the card. Nothing
//  depends on it. The transfers are the system's own and carry on, as they
//  did before this existed; only the pinging stops. Taken away once, it is
//  not asked for again until these downloads are done.

#if os(iOS)
import BackgroundTasks
import Foundation
import os

/// What the card says and how far along it is.
struct DownloadContinuationStatus: Equatable {
    var title: String
    var subtitle: String
    /// Thousandths of a download, done and in all.
    var done: Int64
    var total: Int64

    /// `fractions` is what has arrived of each download that is running or
    /// waiting, `finished` how many have landed since the card went up.
    ///
    /// From iOS 27 the system puts up a card of its own beside this one, and
    /// there is no turning it off that leaves the downloads running (see
    /// `Downloads.makeAssetSession`). That one has the whole: the batch and
    /// its progress, or the title of a single download. So this one has the
    /// parts: what is arriving now, and what comes after.
    init(fractions: [Double], finished: Int, now: [Arriving] = []) {
        let count = fractions.count + finished
        let next = max(0, fractions.count - now.count)
        let after = next == 0 ? "Last of the batch" : "\(next) more next"
        let series = Set(now.map(\.series))
        let episodes = now.compactMap(\.episode).sorted()
        if count == 1 {
            title = "Getting it ready to watch"
            subtitle = "Carries on while you’re away"
        } else if now.isEmpty {
            title = "Getting the next one ready"
            subtitle = "\(next) to go"
        } else if series.count == 1, let show = now[0].series, episodes.count == now.count {
            title = show
            subtitle = "\(episodes.count == 1 ? "Episode" : "Episodes") \(Self.list(episodes.map(String.init))) · \(after)"
        } else {
            title = now.count == 1 ? now[0].name : "\(now[0].name) and \(now.count - 1) more"
            subtitle = after
        }
        total = Int64(count) * 1000
        done = Int64(finished) * 1000 + fractions.reduce(0) { $0 + Int64(min(1, max(0, $1)) * 1000) }
    }

    /// A download under way, as the card names it.
    struct Arriving: Equatable {
        var name: String
        var series: String?
        var episode: Int?
    }

    private static func list(_ parts: [String]) -> String {
        parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
    }
}

/// Time granted behind, from whoever grants it: the system, or a test.
@MainActor
protocol DownloadContinuationGrant: AnyObject {
    func show(_ status: DownloadContinuationStatus)
    func end(success: Bool)
}

@MainActor
final class DownloadContinuation {
    static let shared = DownloadContinuation()

    /// Asks for the time. Answers once, with a grant or with nil, and calls
    /// `takenAway` if a grant is withdrawn.
    typealias Ask = (
        _ status: DownloadContinuationStatus,
        _ answer: @escaping @MainActor (DownloadContinuationGrant?) -> Void,
        _ takenAway: @escaping @MainActor () -> Void
    ) -> Void

    private enum State {
        case idle
        case asked
        case running(DownloadContinuationGrant)
        /// Withdrawn with downloads still arriving.
        case takenAway
    }

    private var state = State.idle
    private let ask: Ask
    /// Downloads seen since the card went up, so the ones that land count.
    private var batch: Set<String> = []
    private var latest: DownloadContinuationStatus?
    private static let log = Logger(subsystem: "scottai.FellyJin", category: "downloads")

    init(ask: Ask? = nil) { self.ask = ask ?? Self.askSystem }

    /// The app is leaving the front. `downloads` is everything running or
    /// waiting, by how much of it has arrived; `streaming` whether any of it
    /// needs the server pinged.
    func appIsLeaving(
        _ downloads: [String: Double], streaming: Bool, now arriving: [DownloadContinuationStatus.Arriving] = []
    ) {
        guard streaming else { return update(downloads, streaming: false) }
        guard case .idle = state else { return update(downloads, streaming: true, now: arriving) }
        batch = Set(downloads.keys)
        let status = DownloadContinuationStatus(fractions: Array(downloads.values), finished: 0, now: arriving)
        latest = status
        state = .asked
        ask(status, { [weak self] in self?.answered($0) }, { [weak self] in self?.wasTakenAway() })
    }

    /// Where the downloads have got to. Called every few seconds while a
    /// stream is running: work that reports nothing is taken for stalled.
    ///
    /// `begun` is whether any stream is under way. With none, there is no
    /// encode to ping and nothing to show moving, and in half a minute the
    /// system calls it stuck and the card says the task failed (2026-12-20).
    /// Given back first, it just goes; leaving the app again asks again.
    func update(
        _ downloads: [String: Double], streaming: Bool, begun: Bool = true,
        now arriving: [DownloadContinuationStatus.Arriving] = [], at now: Date = Date()
    ) {
        guard streaming else { return finish() }
        guard latest != nil else { return }
        if begun {
            idleSince = nil
            hasBegun = true
        } else if case .running = state {
            let since = idleSince ?? now
            idleSince = since
            if now.timeIntervalSince(since) >= (hasBegun ? Self.idleLimit : Self.firstLimit) { return finish("nothing under way to keep going") }
        }
        batch.formUnion(downloads.keys)
        let status = DownloadContinuationStatus(
            fractions: Array(downloads.values), finished: batch.subtracting(downloads.keys).count, now: arriving)
        latest = status
        if case .running(let grant) = state {
            noteAwake(status)
            grant.show(status)
        }
    }

    /// When the running grant was last heard from, and last written about.
    private var awakeAt: Date?
    private var notedAt = Date.distantPast

    /// Whether the time granted is time the app really had: a line a minute
    /// while it runs, and one for a gap, which is the app suspended with the
    /// grant still in hand. Without them a saved log couldn't tell the two
    /// apart (2026-12-20).
    private func noteAwake(_ status: DownloadContinuationStatus) {
        let now = Date()
        if let gap = Self.gap(from: awakeAt, to: now) {
            Self.log.notice("time behind: nothing ran for \(Int(gap)) s")
        }
        awakeAt = now
        guard now.timeIntervalSince(notedAt) >= 60 else { return }
        notedAt = now
        Self.log.notice("time behind: awake, \(status.done, privacy: .public) of \(status.total, privacy: .public) thousandths arrived")
    }

    /// The silence between two updates, when it is longer than they are ever
    /// apart while the app runs: they come every three seconds.
    static func gap(from last: Date?, to now: Date) -> TimeInterval? {
        guard let last else { return nil }
        let gap = now.timeIntervalSince(last)
        return gap > 20 ? gap : nil
    }

    private func answered(_ grant: DownloadContinuationGrant?) {
        guard case .asked = state else {
            // Everything landed while the question was out.
            grant?.end(success: true)
            return
        }
        guard let grant else {
            // Refused this time; the next time the app leaves may go better.
            finish()
            return
        }
        state = .running(grant)
        awakeAt = Date()
        notedAt = .distantPast
        if let latest { grant.show(latest) }
    }

    /// How long with no stream under way before the time is given back:
    /// long enough for the next to begin, short of the system's patience.
    private static let idleLimit: TimeInterval = 15
    /// The same before the first has begun, which on a slow line takes a
    /// while: given back then, the whole batch would go unpinged. The one
    /// time the system was seen to call it stuck was after 34 s.
    private static let firstLimit: TimeInterval = 25
    private var idleSince: Date?
    private var hasBegun = false

    private func wasTakenAway() {
        guard case .running(let grant) = state else { return }
        state = .takenAway
        // Not a failure: the downloads carry on, and a card saying the task
        // failed reads as the downloads having.
        grant.end(success: true)
        Self.log.notice("time behind for downloads was taken away; the transfers carry on unpinged")
    }

    private func finish(_ why: String = "downloads done") {
        if case .running(let grant) = state {
            grant.end(success: true)
            Self.log.notice("\(why, privacy: .public); time behind given back")
        }
        state = .idle
        idleSince = nil
        hasBegun = false
        latest = nil
        batch = []
    }
}

// MARK: - The system's

extension DownloadContinuation {
    /// Permitted in Info.plist as `<this>.*`.
    nonisolated static let identifierPrefix = "scottai.FellyJin.downloads.continue"

    static let askSystem: Ask = { status, answer, takenAway in
        guard #available(iOS 26.0, *) else { return answer(nil) }
        // A new name every time: registering one twice is a crash, and this
        // kind of task is registered as it is asked for, not at launch.
        let identifier = "\(identifierPrefix).\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return answer(nil)
                }
                task.expirationHandler = { Task { @MainActor in takenAway() } }
                log.notice("time behind granted for downloads")
                answer(SystemGrant(task))
            }
        }
        guard registered else {
            log.error("time behind not asked for: the identifier isn't permitted")
            return answer(nil)
        }
        Task {
            do {
                try await submit(identifier, title: status.title, subtitle: status.subtitle)
            } catch {
                log.notice("no time behind for downloads: \(error.localizedDescription, privacy: .public)")
                answer(nil)
            }
        }
    }

    /// Off the main thread, where the system asks for it to be.
    @available(iOS 26.0, *)
    @concurrent
    private nonisolated static func submit(_ identifier: String, title: String, subtitle: String) async throws {
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        // Now or not at all: granted later, the encodes have been stopped.
        request.strategy = .fail
        if #available(iOS 27.0, *) {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } else {
            try BGTaskScheduler.shared.submit(request)
        }
    }

    @available(iOS 26.0, *)
    private final class SystemGrant: DownloadContinuationGrant {
        private let task: BGContinuedProcessingTask
        private var words: [String]

        init(_ task: BGContinuedProcessingTask) {
            self.task = task
            words = [task.title, task.subtitle]
        }

        func show(_ status: DownloadContinuationStatus) {
            task.progress.totalUnitCount = status.total
            task.progress.completedUnitCount = status.done
            guard words != [status.title, status.subtitle] else { return }
            words = [status.title, status.subtitle]
            task.updateTitle(status.title, subtitle: status.subtitle)
        }

        func end(success: Bool) { task.setTaskCompleted(success: success) }
    }
}
#endif
