//  What the server lets this account convert.
//
//  A Jellyfin admin can stop an account converting video, converting audio,
//  repackaging, or downloading at all. Auto quality and every smaller rung
//  are the server converting video; so is a download at anything but Original
//  quality. `TranscodeAccess` (below the model) keeps the answer for the
//  signed-in account and asks again as the app is used, so every place that
//  offers a converted choice can show it greyed out, as "Transcode Not
//  Available", while the server won't make it, and offer it again the moment
//  the server will. What a person chose is never rewritten: only what is
//  used changes (`downloadQuality(wanted:)`, `adaptiveQuality(wanted:)`).
//
//  It is the account's permission and nothing more: a server whose converter
//  is allowed but broken still reads as able (the 2026-12-12 decision was not
//  to run a trial conversion at first run).

import Foundation

struct TranscodeRights: Equatable, Sendable, Codable {
    /// The server may convert video for this account.
    var video = true
    /// The server may convert audio for this account.
    var audio = true
    /// The server may change the container without converting.
    var remux = true
    /// The account may download at all.
    var downloads = true

    /// Everything allowed: what is assumed when the server could not be asked.
    static let all = TranscodeRights()

    /// The words every greyed-out choice carries.
    static let unavailable = "Transcode Not Available"

    /// The words a download carries while the account may not download.
    static let downloadUnavailable = "Download Not Available"

    /// The sentence behind those words: whose switch it is.
    /// (Kept in Shared: the watch is told it too.)
    static let downloadRefusedNote = WatchFileTransfer.mayNotDownload

    /// Jellyfin's own page on transcoding, for the person who runs the server.
    static let help = URL(string: "https://jellyfin.org/docs/general/post-install/transcoding/")!

    /// Auto quality, and any streaming quality below the original, can work.
    var streamingQualityChoices: Bool { video }

    /// A download of the file as the server holds it can work. That is
    /// `/Items/{id}/Download`, which a server answers 403 to for an account
    /// whose "allow media downloads" is off (checked against Jellyfin 12.2
    /// on 2026-12-23). Songs come down the same way.
    var originalDownloads: Bool { downloads }

    /// A download at anything but Original quality can work. It needs both
    /// switches. The server itself would still hand a converted stream to an
    /// account that may not download (it is the address playback uses, and
    /// 12.2 answers it), but the person who runs the server has said this
    /// account downloads nothing, and the app does not go round that.
    var convertedDownloads: Bool { downloads && video }

    /// The words for a download choice the account may not use, or nil when
    /// it may: no downloads at all, or (for anything but the original) no
    /// converting.
    func downloadRefusal(original: Bool) -> String? {
        if !downloads { return Self.downloadUnavailable }
        if !original, !video { return Self.unavailable }
        return nil
    }

    /// A new stream of the same picture with another sound track in it: the
    /// server refuses that only when it may neither convert nor repackage
    /// anything (it then answers every request with the file as it is).
    var repackaging: Bool { video || audio || remux }

    init() {}

    /// From the `Policy` of `/Users/Me`. A switch the server left out is
    /// read as allowed, which is Jellyfin's own default.
    init(policy: Policy?) {
        video = policy?.EnableVideoPlaybackTranscoding ?? true
        audio = policy?.EnableAudioPlaybackTranscoding ?? true
        remux = policy?.EnablePlaybackRemuxing ?? true
        downloads = policy?.EnableContentDownloading ?? true
    }

    struct Policy: Decodable, Sendable {
        var EnableVideoPlaybackTranscoding: Bool?
        var EnableAudioPlaybackTranscoding: Bool?
        var EnablePlaybackRemuxing: Bool?
        var EnableContentDownloading: Bool?
    }

    struct Me: Decodable, Sendable {
        var Policy: Policy?
    }

    /// Ask the server about the signed-in account. `nil` when it could not be
    /// asked (offline, signed out): the caller then keeps what it had.
    @MainActor
    static func read(from client: JellyfinClient = .shared) async -> TranscodeRights? {
        #if DEBUG
        if let staged = TranscodeTestHook.staged { return staged }
        #endif
        guard client.isSignedIn, let me = try? await client.get(Me.self, "/Users/Me", countsForOffline: false) else { return nil }
        return TranscodeRights(policy: me.Policy)
    }

    /// The download quality to use given these rights: the one asked for, or
    /// Original when the server won't convert.
    func downloadQuality(wanted label: String) -> String {
        convertedDownloads ? label : DownloadQualities.all[0].label
    }

    /// The same for a rung in hand: what a new download is asked for at.
    func downloadQuality(wanted quality: DownloadQuality) -> DownloadQuality {
        convertedDownloads || quality.original ? quality : DownloadQualities.all[0]
    }

    /// The bitrate a stream may be asked for at: the one wanted, or the
    /// original (`nil`) when the server won't convert video.
    func streamBitrate(wanted bitrate: Int?) -> Int? {
        streamingQualityChoices ? bitrate : nil
    }

    /// Whether Auto streaming quality can be on given these rights.
    func adaptiveQuality(wanted: Bool) -> Bool {
        streamingQualityChoices && wanted
    }

    /// The sentence the intro and Settings say when a choice is not offered,
    /// or nil when everything is.
    var streamingNote: String? {
        streamingQualityChoices ? nil
            : "Your account can't use transcoding on this server, so everything plays at its original quality. Whoever runs the server can turn it on."
    }

    var downloadNote: String? {
        if !downloads { return Self.downloadRefusedNote }
        if !video { return "Your account can't use transcoding on this server, so downloads are saved at their original quality. Whoever runs the server can turn it on." }
        return nil
    }
}

// MARK: - The answer, kept and kept fresh

/// What the server lets the signed-in account convert, for everything that
/// offers a converted choice to read.
///
/// One answer per account (server and user), never one account's for
/// another. An account nobody has an answer for reads as allowed, which is
/// Jellyfin's default; once the server has answered, that answer stands
/// until the next one, kept on disk so a launch draws the same choices the
/// last one did, and so an hour offline doesn't offer what the server last
/// refused.
///
/// It is asked again:
/// - with every connection check (`JellyfinClient.refreshAdministrator`,
///   which reads the same `/Users/Me`): launch, sign-in, a switch of
///   account, coming back to the foreground, coming back online;
/// - when a page that offers a converted choice opens, and once a minute
///   while it stays open (`View.watchesTranscodeRights`);
/// - when the player's quality choices are opened.
/// Never more often than every `minimumGap` unless forced, and two askers
/// share one request. The app keeps no socket open to the server outside a
/// SyncPlay group, so there is nothing to be told by; it asks.
@MainActor
@Observable
final class TranscodeAccess {
    static let shared = TranscodeAccess()

    static let storeKey = "transcodeRights"
    /// The least time between two unforced questions.
    static let minimumGap: TimeInterval = 15
    /// How often an open page asks again.
    static let watchInterval: TimeInterval = 60

    /// The last answer for each account, by `SavedSession.accountKey`.
    private(set) var answers: [String: TranscodeRights]

    @ObservationIgnored private let client: JellyfinClient
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var lastAsked: (key: String, at: Date)?
    @ObservationIgnored private var asking: (key: String, task: Task<Void, Never>)?

    init(client: JellyfinClient = .shared, defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        answers = Self.load(defaults)
    }

    /// What the signed-in account may convert: the server's last answer for
    /// it, or everything when it has never answered (or nobody is signed in).
    var rights: TranscodeRights {
        guard let key = client.session?.accountKey else { return .all }
        return answers[key] ?? .all
    }

    /// The server has answered for the signed-in account.
    var isKnown: Bool {
        guard let key = client.session?.accountKey else { return false }
        return answers[key] != nil
    }

    /// Ask the server again. Unforced, it is skipped while offline and when
    /// the last question for this account was under `minimumGap` ago.
    func refresh(force: Bool = false) async {
        guard let key = client.session?.accountKey else { return }
        if let asking, asking.key == key {
            await asking.task.value
            return
        }
        if !force {
            if client.isOffline { return }
            if let last = lastAsked, last.key == key, Date().timeIntervalSince(last.at) < Self.gap { return }
        }
        lastAsked = (key, Date())
        let task = Task { [weak self] in
            guard let self, let read = await TranscodeRights.read(from: self.client) else { return }
            self.record(read, for: key)
        }
        asking = (key, task)
        await task.value
        if asking?.key == key { asking = nil }
    }

    /// The server's answer for one account, from whoever asked. Dropped when
    /// that account is no longer the one signed in: an answer that arrives
    /// after a switch belongs to nobody on screen.
    func record(_ rights: TranscodeRights, for key: String) {
        guard client.session?.accountKey == key else { return }
        lastAsked = (key, Date())
        guard answers[key] != rights else { return }
        #if os(iOS)
        // The watch goes by the phone's word on this when it fetches for
        // itself (`PhoneContext.mayDownload`).
        if (answers[key]?.downloads ?? true) != rights.downloads { WatchLink.shared.sendContext() }
        #endif
        var next = answers
        next[key] = rights
        // Only for accounts still on this device.
        let kept = Set(client.prefs.accounts.map(\.accountKey)).union([key])
        next = next.filter { kept.contains($0.key) }
        answers = next
        Self.save(next, defaults)
    }

    /// `record`, from a `/Users/Me` somebody else read. A UI test's staged
    /// answer stands in for the server's here too.
    func record(policy: TranscodeRights.Policy?, for key: String) {
        #if DEBUG
        if let staged = TranscodeTestHook.staged { return record(staged, for: key) }
        #endif
        record(TranscodeRights(policy: policy), for: key)
    }

    // MARK: Effective values

    /// The download quality a new download is asked for at.
    func downloadQuality(_ wanted: DownloadQuality) -> DownloadQuality { rights.downloadQuality(wanted: wanted) }

    // MARK: Timing

    /// `minimumGap`, or less when a UI test has shortened the watch.
    static var gap: TimeInterval { min(minimumGap, watch / 2) }

    /// `watchInterval`, or what a UI test asked for.
    static var watch: TimeInterval {
        #if DEBUG
        if TestRuntime.isUITest, let raw = TestLaunch.argument(TestLaunch.transcodeWatch), let seconds = Double(raw), seconds > 0 {
            return seconds
        }
        #endif
        return watchInterval
    }

    // MARK: Disk

    private static func load(_ defaults: UserDefaults) -> [String: TranscodeRights] {
        guard let data = defaults.data(forKey: storeKey) else { return [:] }
        return (try? JSONDecoder().decode([String: TranscodeRights].self, from: data)) ?? [:]
    }

    private static func save(_ answers: [String: TranscodeRights], _ defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(answers), forKey: storeKey)
    }

    #if DEBUG
    /// Unit tests: start from nothing known.
    func forgetForTests() {
        answers = [:]
        lastAsked = nil
        asking = nil
        defaults.removeObject(forKey: Self.storeKey)
    }

    /// Unit tests: as if the last question was this long ago.
    func ageLastQuestionForTests(by seconds: TimeInterval) {
        if let last = lastAsked { lastAsked = (last.key, last.at.addingTimeInterval(-seconds)) }
    }
    #endif
}

#if DEBUG
/// A UI test's stand-in for the server's answer, so a test can take
/// transcoding away and give it back while a screen is open without touching
/// any account on the QA server, which every other test shares.
///
/// `-AquariumTestNoTranscoding YES` starts the launch with video conversion
/// refused, `-AquariumTestNoDownloads YES` with downloading refused. After that a Darwin notification (`TestLaunch.transcodingOffNote`,
/// `TestLaunch.transcodingOnNote`), posted by the test, changes what "the
/// server" says. It changes only that: the app still has to ask to find out,
/// by its own timing, which is what the tests are there to see.
enum TranscodeTestHook {
    /// What the server is made to answer, or nil to ask the real one.
    @MainActor static var staged: TranscodeRights? = {
        guard TestRuntime.isUITest else { return nil }
        if TestLaunch.bool(TestLaunch.noDownloads) == true { return withoutDownloads }
        guard TestLaunch.bool(TestLaunch.noTranscoding) == true else { return nil }
        return withoutVideo
    }()

    /// `-AquariumTestNoDownloads YES`: the account may not download.
    static var withoutDownloads: TranscodeRights {
        var none = TranscodeRights()
        none.downloads = false
        return none
    }

    static var withoutVideo: TranscodeRights {
        var none = TranscodeRights()
        none.video = false
        return none
    }

    /// Listen for the test's notifications. Test mode only, once.
    @MainActor
    static func install() {
        guard TestRuntime.isUITest else { return }
        let centre = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(centre, nil, { _, _, _, _, _ in
            Task { @MainActor in TranscodeTestHook.staged = TranscodeTestHook.withoutVideo }
        }, TestLaunch.transcodingOffNote as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(centre, nil, { _, _, _, _, _ in
            Task { @MainActor in TranscodeTestHook.staged = .all }
        }, TestLaunch.transcodingOnNote as CFString, nil, .deliverImmediately)
    }
}
#endif
