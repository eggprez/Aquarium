//  What the server lets this account convert.
//
//  A Jellyfin admin can stop an account converting video, converting audio,
//  repackaging, or downloading at all. Auto quality and every smaller rung
//  are the server converting video; so is a download at anything but Original
//  quality. The first-run intro reads this once after sign-in, so it never
//  offers a choice the server would refuse, and says why with a link to
//  Jellyfin's own page on the subject.
//
//  It is the account's permission and nothing more: a server whose converter
//  is allowed but broken still reads as able (the 2026-12-12 decision was not
//  to run a trial conversion at first run).

import Foundation

struct TranscodeRights: Equatable, Sendable {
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

    /// Jellyfin's own page on transcoding, for the person who runs the server.
    static let help = URL(string: "https://jellyfin.org/docs/general/post-install/transcoding/")!

    /// Auto quality, and any streaming quality below the original, can work.
    var streamingQualityChoices: Bool { video }

    /// A download at anything but Original quality can work.
    var convertedDownloads: Bool { downloads && video }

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
    /// asked (offline, signed out): the caller then offers everything.
    @MainActor
    static func read(from client: JellyfinClient = .shared) async -> TranscodeRights? {
        #if DEBUG
        if TestRuntime.isUITest, TestLaunch.bool(TestLaunch.noTranscoding) == true {
            var none = TranscodeRights()
            none.video = false
            return none
        }
        #endif
        guard client.isSignedIn, let me = try? await client.get(Me.self, "/Users/Me", countsForOffline: false) else { return nil }
        return TranscodeRights(policy: me.Policy)
    }

    /// The download quality to use given these rights: the one asked for, or
    /// Original when the server won't convert.
    func downloadQuality(wanted label: String) -> String {
        convertedDownloads ? label : DownloadQualities.all[0].label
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
        if !downloads { return "This server doesn't let your account download. Whoever runs the server can change that." }
        if !video { return "Your account can't use transcoding on this server, so downloads are saved at their original quality. Whoever runs the server can turn it on." }
        return nil
    }
}
