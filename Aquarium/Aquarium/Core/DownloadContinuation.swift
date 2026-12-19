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
    init(fractions: [Double], finished: Int) {
        let count = fractions.count + finished
        title = count == 1 ? "Downloading 1 item" : "Downloading \(count) items"
        subtitle = count == 1 ? "Keeps going while you’re away" : "\(finished) of \(count) done"
        total = Int64(count) * 1000
        done = Int64(finished) * 1000 + fractions.reduce(0) { $0 + Int64(min(1, max(0, $1)) * 1000) }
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
    func appIsLeaving(_ downloads: [String: Double], streaming: Bool) {
        guard streaming else { return update(downloads, streaming: false) }
        guard case .idle = state else { return update(downloads, streaming: true) }
        batch = Set(downloads.keys)
        let status = DownloadContinuationStatus(fractions: Array(downloads.values), finished: 0)
        latest = status
        state = .asked
        ask(status, { [weak self] in self?.answered($0) }, { [weak self] in self?.wasTakenAway() })
    }

    /// Where the downloads have got to. Called every few seconds while a
    /// stream is running: work that reports nothing is taken for stalled.
    func update(_ downloads: [String: Double], streaming: Bool) {
        guard streaming else { return finish() }
        guard latest != nil else { return }
        batch.formUnion(downloads.keys)
        let status = DownloadContinuationStatus(
            fractions: Array(downloads.values), finished: batch.subtracting(downloads.keys).count)
        latest = status
        if case .running(let grant) = state { grant.show(status) }
    }

    private func answered(_ grant: DownloadContinuationGrant?) {
        guard case .asked = state else {
            // Everything landed while the question was out.
            grant?.end(success: true)
            return
        }
        guard let grant else {
            // Refused this time; the next time the app leaves may go better.
            state = .idle
            latest = nil
            return
        }
        state = .running(grant)
        if let latest { grant.show(latest) }
    }

    private func wasTakenAway() {
        guard case .running(let grant) = state else { return }
        state = .takenAway
        grant.end(success: false)
        Self.log.notice("time behind for downloads was taken away; the transfers carry on unpinged")
    }

    private func finish() {
        if case .running(let grant) = state {
            grant.end(success: true)
            Self.log.notice("downloads done; time behind given back")
        }
        state = .idle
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
