//  What the server lets the account convert, kept for every screen to read:
//  the answer per account, when it is asked again, and what is used in place
//  of a choice the server won't make ("Transcode Not Available").

import XCTest
@testable import Aquarium

@MainActor
final class TranscodeAccessTests: XCTestCase {
    private static let suite = "scottai.FellyJin.unittest.transcodeAccess"
    private var defaults: UserDefaults!
    private var access: TranscodeAccess!
    private var saved: (adaptive: Bool, bitrate: Int?, download: String)!

    private static let noVideo = #"{"Id":"x","Policy":{"IsAdministrator":false,"EnableVideoPlaybackTranscoding":false,"EnableAudioPlaybackTranscoding":true,"EnablePlaybackRemuxing":true,"EnableContentDownloading":true}}"#
    private static let everything = #"{"Id":"x","Policy":{"IsAdministrator":false,"EnableVideoPlaybackTranscoding":true,"EnableAudioPlaybackTranscoding":true,"EnablePlaybackRemuxing":true,"EnableContentDownloading":true}}"#

    private var key: String { "\(ClientStub.server)|\(ClientStub.userId)" }

    override func setUp() async throws {
        ClientStub.install()
        // The host app asks the server things too; keep it online.
        StubURLProtocol.stub("/System/Info/Public", json: #"{"Id":"stub-server","ServerName":"Stub","Version":"10.11.0"}"#)
        UserDefaults.standard.removePersistentDomain(forName: Self.suite)
        defaults = UserDefaults(suiteName: Self.suite)
        access = TranscodeAccess(client: .shared, defaults: defaults)
        TranscodeAccess.shared.forgetForTests()
        let prefs = Preferences.shared
        saved = (prefs.adaptiveQuality, prefs.defaultBitrate, prefs.downloadQuality)
    }

    override func tearDown() async throws {
        let prefs = Preferences.shared
        prefs.adaptiveQuality = saved.adaptive
        prefs.defaultBitrate = saved.bitrate
        prefs.downloadQuality = saved.download
        TranscodeAccess.shared.forgetForTests()
        UserDefaults.standard.removePersistentDomain(forName: Self.suite)
        ClientStub.remove()
    }

    private var withoutVideo: TranscodeRights {
        var rights = TranscodeRights.all
        rights.video = false
        return rights
    }

    // MARK: - The answer

    func testAnAccountNobodyHasAskedAboutMayDoEverything() {
        XCTAssertEqual(access.rights, .all)
        XCTAssertFalse(access.isKnown)
    }

    func testAskingRecordsWhatTheServerSays() async {
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        await access.refresh(force: true)
        XCTAssertTrue(access.isKnown)
        XCTAssertFalse(access.rights.video)
        XCTAssertFalse(access.rights.streamingQualityChoices)
        XCTAssertFalse(access.rights.convertedDownloads)
        XCTAssertTrue(access.rights.audio)
    }

    func testTheAnswerFollowsTheServerBothWays() async {
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        await access.refresh(force: true)
        XCTAssertFalse(access.rights.video)
        StubURLProtocol.stub("/Users/Me", json: Self.everything)
        await access.refresh(force: true)
        XCTAssertEqual(access.rights, .all, "transcoding arrived: offered again")
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        await access.refresh(force: true)
        XCTAssertFalse(access.rights.video, "and taken away again")
    }

    func testAServerThatCannotBeAskedLeavesTheLastAnswer() async {
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        await access.refresh(force: true)
        StubURLProtocol.stub("/Users/Me", StubURLProtocol.Response(error: .notConnectedToInternet))
        await access.refresh(force: true)
        XCTAssertFalse(access.rights.video, "no answer is not a yes")
        StubURLProtocol.stub("/Users/Me", status: 500)
        await access.refresh(force: true)
        XCTAssertFalse(access.rights.video)
    }

    func testAServerThatCannotBeAskedAndNeverWasReadsAsAllowed() async {
        StubURLProtocol.stub("/Users/Me", status: 500)
        await access.refresh(force: true)
        XCTAssertEqual(access.rights, .all)
        XCTAssertFalse(access.isKnown)
    }

    // MARK: - Not hammering the server

    func testAQuestionJustAskedIsNotAskedAgainUnlessForced() async {
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        await access.refresh(force: true)
        StubURLProtocol.stub("/Users/Me", json: Self.everything)
        await access.refresh()
        XCTAssertFalse(access.rights.video, "inside the gap: the last answer stands")
        access.ageLastQuestionForTests(by: TranscodeAccess.minimumGap + 1)
        await access.refresh()
        XCTAssertEqual(access.rights, .all, "past the gap it is asked again")
    }

    func testTwoAskersShareOneQuestion() async {
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        async let first: Void = access.refresh(force: true)
        async let second: Void = access.refresh(force: true)
        _ = await (first, second)
        XCTAssertFalse(access.rights.video)
    }

    func testTheWatchIsAMinuteAndTheGapShorter() {
        XCTAssertEqual(TranscodeAccess.watchInterval, 60)
        XCTAssertLessThan(TranscodeAccess.minimumGap, TranscodeAccess.watchInterval)
        XCTAssertLessThanOrEqual(TranscodeAccess.gap, TranscodeAccess.watch / 2)
    }

    // MARK: - One account's answer is never another's

    private func switchTo(userId: String) {
        let prefs = JellyfinClient.shared.prefs
        _ = Keychain.store(token: "other-token", server: ClientStub.server, userId: userId)
        prefs.session = SavedSession(server: ClientStub.server, userId: userId, userName: "other",
                                     deviceId: prefs.deviceId, serverId: nil)
    }

    func testAnotherAccountStartsFromNothingKnown() async {
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        await access.refresh(force: true)
        XCTAssertFalse(access.rights.video)

        let other = "fedcba9876543210fedcba9876543210"
        switchTo(userId: other)
        defer { Keychain.delete(server: ClientStub.server, userId: other) }
        XCTAssertEqual(access.rights, .all, "the first account's refusal is not this one's")
        XCTAssertFalse(access.isKnown)

        switchTo(userId: ClientStub.userId)
        XCTAssertFalse(access.rights.video, "and it is still the first account's on the way back")
    }

    func testAnAnswerThatArrivesAfterASwitchIsDropped() {
        let other = "fedcba9876543210fedcba9876543210"
        access.record(withoutVideo, for: "\(ClientStub.server)|\(other)")
        XCTAssertEqual(access.rights, .all)
        XCTAssertNil(access.answers["\(ClientStub.server)|\(other)"], "nobody signed in as that account: not kept")
    }

    func testNobodySignedInMayDoEverything() {
        access.record(withoutVideo, for: key)
        XCTAssertFalse(access.rights.video)
        let prefs = JellyfinClient.shared.prefs
        let session = prefs.session
        prefs.session = nil
        XCTAssertEqual(access.rights, .all)
        prefs.session = session
    }

    func testTheAnswerIsKeptAcrossLaunches() {
        access.record(withoutVideo, for: key)
        let next = TranscodeAccess(client: .shared, defaults: defaults)
        XCTAssertFalse(next.rights.video, "the next launch draws what this one did")
        XCTAssertTrue(next.isKnown)
    }

    func testTheConnectionChecksOwnReadOfTheAccountIsUsed() async {
        StubURLProtocol.stub("/Users/Me", json: Self.noVideo)
        await JellyfinClient.shared.refreshAdministrator()
        XCTAssertFalse(TranscodeAccess.shared.rights.video, "one read of /Users/Me serves both")
        StubURLProtocol.stub("/Users/Me", json: Self.everything)
        await JellyfinClient.shared.refreshAdministrator()
        XCTAssertEqual(TranscodeAccess.shared.rights, .all)
    }

    // MARK: - What is used, and what is kept

    func testWithoutVideoConversionEveryStreamIsTheOriginal() {
        let none = withoutVideo
        XCTAssertNil(none.streamBitrate(wanted: 2_500_000))
        XCTAssertEqual(TranscodeRights.all.streamBitrate(wanted: 2_500_000), 2_500_000)
        XCTAssertEqual(TranscodeChoice.streamingQuality(adaptive: true, bitrate: nil, rights: none), .stream(nil))
        XCTAssertEqual(TranscodeChoice.streamingQuality(adaptive: false, bitrate: 5_000_000, rights: none), .stream(nil))
        XCTAssertEqual(TranscodeChoice.streamingQuality(adaptive: true, bitrate: nil, rights: .all), .auto)
        XCTAssertEqual(TranscodeChoice.streamingQuality(adaptive: false, bitrate: 5_000_000, rights: .all), .stream(5_000_000))
    }

    func testWithoutVideoConversionANewDownloadIsTheOriginal() {
        let rung = DownloadQualities.all[5]
        XCTAssertEqual(withoutVideo.downloadQuality(wanted: rung), DownloadQualities.all[0])
        XCTAssertEqual(withoutVideo.downloadQuality(wanted: DownloadQualities.all[0]), DownloadQualities.all[0])
        XCTAssertEqual(TranscodeRights.all.downloadQuality(wanted: rung), rung)
    }

    func testWhatWasChosenIsKeptAndComesBack() {
        let prefs = Preferences.shared
        prefs.adaptiveQuality = true
        prefs.defaultBitrate = nil
        prefs.downloadQuality = DownloadQualities.all[3].label

        TranscodeAccess.shared.record(withoutVideo, for: key)
        XCTAssertEqual(TranscodeChoice.streamingQuality.wrappedValue, .stream(nil), "Settings shows what plays")
        XCTAssertEqual(TranscodeChoice.downloadQuality.wrappedValue, DownloadQualities.all[0].label)
        XCTAssertEqual(TranscodeAccess.shared.downloadQuality(DownloadQualities.all[3]), DownloadQualities.all[0])
        // Nothing can be chosen meanwhile, so nothing is written.
        TranscodeChoice.streamingQuality.wrappedValue = .stream(2_500_000)
        TranscodeChoice.streamingQuality.wrappedValue = .stream(nil)
        TranscodeChoice.downloadQuality.wrappedValue = DownloadQualities.all[0].label
        XCTAssertTrue(prefs.adaptiveQuality, "Auto is still the person's setting")
        XCTAssertNil(prefs.defaultBitrate)
        XCTAssertEqual(prefs.downloadQuality, DownloadQualities.all[3].label)

        TranscodeAccess.shared.record(.all, for: key)
        XCTAssertEqual(TranscodeChoice.streamingQuality.wrappedValue, .auto, "back the moment the server allows it")
        XCTAssertEqual(TranscodeChoice.downloadQuality.wrappedValue, DownloadQualities.all[3].label)
        TranscodeChoice.downloadQuality.wrappedValue = DownloadQualities.all[4].label
        XCTAssertEqual(prefs.downloadQuality, DownloadQualities.all[4].label, "and can be changed again")
    }

    func testThePlayerSaysOriginalAndDoesNotAdapt() async {
        let prefs = Preferences.shared
        let player = PlayerModel.shared
        prefs.adaptiveQuality = true
        prefs.defaultBitrate = nil

        TranscodeAccess.shared.record(withoutVideo, for: key)
        XCTAssertFalse(player.canConvertVideo)
        XCTAssertFalse(player.autoQualityOn)
        XCTAssertFalse(player.adaptsQuality)
        XCTAssertNotEqual(player.qualitySelection, .auto, "not Auto on the pill while nothing adapts")
        XCTAssertFalse(player.canTrySmallerStream)
        // A rung, or Auto, reaching the player some other way changes nothing.
        await player.applyQualityChoice(.stream(2_500_000))
        await player.applyQualityChoice(.auto)
        XCTAssertTrue(prefs.adaptiveQuality)
        XCTAssertNil(prefs.defaultBitrate)

        TranscodeAccess.shared.record(.all, for: key)
        XCTAssertTrue(player.canConvertVideo)
        XCTAssertTrue(player.adaptsQuality)
        XCTAssertEqual(player.qualitySelection, .auto)
    }

    // MARK: - Which switch a choice depends on

    func testATrackThatNeedsANewStream() {
        var none = TranscodeRights.all
        none.video = false
        none.audio = false
        none.remux = false
        var audioOnly = none
        audioOnly.audio = true
        XCTAssertTrue(TranscodeRights.all.repackaging)
        XCTAssertTrue(withoutVideo.repackaging, "the picture copied, the sound changed: still allowed")
        XCTAssertTrue(audioOnly.repackaging)
        XCTAssertFalse(none.repackaging)

        // Already in the stream: nothing asked of the server.
        XCTAssertFalse(PlayerModel.transcodeBlocks(reopens: false, drawnIntoPicture: true, rights: none))
        // Another sound track, or text beside the picture: a repackaging.
        XCTAssertFalse(PlayerModel.transcodeBlocks(reopens: true, drawnIntoPicture: false, rights: withoutVideo))
        XCTAssertTrue(PlayerModel.transcodeBlocks(reopens: true, drawnIntoPicture: false, rights: none))
        // A subtitle drawn into the picture is the server converting video.
        XCTAssertTrue(PlayerModel.transcodeBlocks(reopens: true, drawnIntoPicture: true, rights: withoutVideo))
        XCTAssertFalse(PlayerModel.transcodeBlocks(reopens: true, drawnIntoPicture: true, rights: audioOff))
    }

    private var audioOff: TranscodeRights {
        var rights = TranscodeRights.all
        rights.audio = false
        return rights
    }

    func testTheWordsAreExact() {
        XCTAssertEqual(TranscodeRights.unavailable, "Transcode Not Available")
    }

    #if !os(tvOS)
    func testASiriDownloadSaysWhenItIsTheOriginalInstead() {
        let original = DownloadQualities.all[0], small = DownloadQualities.all[5]
        XCTAssertEqual(DownloadIntent.queuedDialog("Big Buck Bunny", asked: small, used: small), "Queued Big Buck Bunny.")
        let said = DownloadIntent.queuedDialog("Big Buck Bunny", asked: small, used: original)
        XCTAssertTrue(said.contains("original quality"), said)
        XCTAssertTrue(said.contains("Transcode Not Available"), said)
        XCTAssertTrue(said.contains("480p"), said)
    }
    #endif
}
