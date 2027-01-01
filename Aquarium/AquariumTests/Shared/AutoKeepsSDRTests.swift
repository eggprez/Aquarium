//  An HDR film under Auto changes colour once, not on every climb.
//
//  From the same film as `AutoHeavyTopTests` (an Apple TV, 2026-12-31): a 4K
//  HDR file whose top under Auto is the server's copy of its picture, which
//  the device shows as HDR its own way, and whose every rung under that is
//  the server's SDR conversion. The two are different pictures. The film went
//  4K, 1440p, 4K, 720p, and the colour changed at each step.
//
//  So: once Auto has shown an HDR title as the server's conversion, it keeps
//  the title to SDR. Every rung it asks for from then on says "an SDR
//  picture" to the server, the top included, which becomes a picture the
//  server makes at the rung's own bitrate: an ordinary rung to the policy,
//  climbed to on an ordinary check. Another title, a fresh start and a
//  quality picked by hand start again with HDR.

import XCTest
@testable import Aquarium

@MainActor
final class AutoKeepsSDRTests: XCTestCase {
    private var player: PlayerModel { .shared }
    private var prefs: Preferences { .shared }
    private var saved: (adaptive: Bool, bitrate: Int?, speedCheck: Bool)!
    private var now = Date(timeIntervalSinceReferenceDate: 0)
    private var position = 1000.0

    override func setUp() async throws {
        ClientStub.install()
        saved = (prefs.adaptiveQuality, prefs.defaultBitrate, prefs.speedCheck)
        prefs.adaptiveQuality = true
        prefs.defaultBitrate = nil
        prefs.speedCheck = false
        player.qualityPinned = false
        player.sdrTitleId = nil
        player.speedMemory = nil
        player.errorMessage = nil
        player.isActive = false
        player.item = nil
        player.isLocal = false
    }

    override func tearDown() async throws {
        await player.changeChain?.value
        await player.stop(reason: "test").value
        player.isActive = false
        player.item = nil
        player.currentBitrate = nil
        player.isOpening = false
        player.qualityPinned = false
        player.sdrTitleId = nil
        player.speedMemory = nil
        player.adaptive.reset()
        prefs.adaptiveQuality = saved.adaptive
        prefs.defaultBitrate = saved.bitrate
        prefs.speedCheck = saved.speedCheck
        ClientStub.remove()
    }

    // MARK: The files

    private func source(_ id: String = "s", bitrate: Int, width: Int, height: Int, codec: String = "hevc",
                        range: String? = nil, rangeType: String? = nil) -> MediaSource {
        var s = MediaSource(Container: "mkv", MediaStreams: [MediaStream(Index: 0, type: "Video", Codec: codec)])
        s.Id = id
        s.Bitrate = bitrate
        s.MediaStreams?[0].Width = width
        s.MediaStreams?[0].Height = height
        s.MediaStreams?[0].VideoRange = range
        s.MediaStreams?[0].VideoRangeType = rangeType
        return s
    }

    /// The film of the report: 4K HDR10 at 87.3 Mbps.
    private var heavyHDR: MediaSource {
        source(bitrate: 87_300_000, width: 3840, height: 2160, range: "HDR", rangeType: "HDR10")
    }

    /// A 1080p HDR file of 6 Mbps: the 16 and 10 Mbps rungs both leave it as it is.
    private var lightHDR: MediaSource {
        source(bitrate: 6_000_000, width: 1920, height: 1080, range: "HDR", rangeType: "HDR10")
    }

    private var heavySDR: MediaSource {
        source(bitrate: 87_300_000, width: 3840, height: 2160, range: "SDR", rangeType: "SDR")
    }

    private func film(_ id: String, _ source: MediaSource) -> BaseItem {
        var item = BaseItem()
        item.Id = id
        item.type = "Movie"
        var source = source
        source.Id = id
        item.MediaSources = [source]
        return item
    }

    // MARK: Which files are HDR

    func testHDR10HLGAndDolbyVisionAreHDR() {
        for type in ["HDR10", "HDR10Plus", "HLG", "DOVI", "DOVIWithHDR10", "DOVIWithSDR"] {
            XCTAssertTrue(Quality.isHDR(source(bitrate: 1, width: 1, height: 1, range: "HDR", rangeType: type)), type)
        }
    }

    func testAnSDRFileIsNot() {
        XCTAssertFalse(Quality.isHDR(heavySDR))
        XCTAssertFalse(Quality.isHDR(nil))
    }

    func testAFileThatSaysNothingIsTakenForSDR() {
        XCTAssertFalse(Quality.isHDR(source(bitrate: 1, width: 1, height: 1)))
    }

    func testAnOlderServersPlainHDRIsEnough() {
        XCTAssertTrue(Quality.isHDR(source(bitrate: 1, width: 1, height: 1, range: "HDR")))
        XCTAssertTrue(Quality.isHDR(source(bitrate: 1, width: 1, height: 1, range: "HDR", rangeType: "Unknown")))
        XCTAssertFalse(Quality.isHDR(source(bitrate: 1, width: 1, height: 1, range: "SDR", rangeType: "Unknown")))
    }

    // MARK: Which rungs are the server's picture

    func testAHeavyFilmsTopIsItsOwnPictureAndEveryRungUnderItTheServers() {
        XCTAssertFalse(Quality.autoConverts(36_000_000, source: heavyHDR))
        for rung in [20_000_000, 16_000_000, 10_000_000, 5_000_000, 2_500_000] {
            XCTAssertTrue(Quality.autoConverts(rung, source: heavyHDR), "\(rung)")
        }
    }

    func testARungThatLeavesALightFileAsItIsIsNotTheServersPicture() {
        XCTAssertFalse(Quality.autoConverts(16_000_000, source: lightHDR), "its top")
        XCTAssertFalse(Quality.autoConverts(10_000_000, source: lightHDR), "6 Mbps fits under 10")
        XCTAssertTrue(Quality.autoConverts(5_000_000, source: lightHDR))
    }

    func testTheOriginalIsNot() {
        XCTAssertFalse(Quality.autoConverts(nil, source: heavyHDR))
    }

    // MARK: The rule

    private func keeps(auto: Bool = true, live: Bool = false, held: Bool = false, _ bitrate: Int?,
                       fullEncode: Bool = false, _ source: MediaSource?) -> Bool {
        PlayerModel.keepsSDR(auto: auto, live: live, held: held, bitrate: bitrate, fullEncode: fullEncode, source: source)
    }

    func testTheTopOfAnHDRFilmIsLeftAsHDRUntilAStepDown() {
        XCTAssertFalse(keeps(36_000_000, heavyHDR))
    }

    func testAStepDownIsWhereSDRStarts() {
        XCTAssertTrue(keeps(20_000_000, heavyHDR))
        XCTAssertTrue(keeps(5_000_000, lightHDR))
    }

    func testOnceShownAsSDRTheTopIsSDRToo() {
        XCTAssertTrue(keeps(held: true, 36_000_000, heavyHDR))
        XCTAssertTrue(keeps(held: true, 16_000_000, lightHDR))
    }

    func testAFullReencodeIsTheServersPictureAtAnyRung() {
        XCTAssertTrue(keeps(36_000_000, fullEncode: true, heavyHDR))
    }

    func testAnSDRFilmIsNeverKept() {
        XCTAssertFalse(keeps(held: true, 20_000_000, heavySDR))
        XCTAssertFalse(keeps(held: true, 20_000_000, nil))
    }

    func testARungPickedByHandALiveChannelAndTheOriginalAreNot() {
        XCTAssertFalse(keeps(auto: false, held: true, 20_000_000, heavyHDR))
        XCTAssertFalse(keeps(live: true, held: true, 20_000_000, heavyHDR))
        XCTAssertFalse(keeps(held: true, nil, heavyHDR))
    }

    // MARK: What the player notes

    func testAConversionThatOpensIsNotedForItsTitleOnly() {
        let hdr = film("hdr-film", heavyHDR)
        XCTAssertFalse(player.noteSDRKept(for: hdr, options: StreamOptions(maxBitrate: 36_000_000, bitrateIsChosen: true)))
        XCTAssertNil(player.sdrTitleId, "its top is still its own HDR picture")
        XCTAssertTrue(player.noteSDRKept(for: hdr, options: StreamOptions(maxBitrate: 20_000_000, bitrateIsChosen: true)))
        XCTAssertEqual(player.sdrTitleId, "hdr-film")
        // And from here its top is kept too...
        XCTAssertTrue(player.keepsSDR(for: hdr, options: StreamOptions(maxBitrate: 36_000_000, bitrateIsChosen: true)))
        XCTAssertNil(player.autoTopCeiling(for: hdr, options: StreamOptions(maxBitrate: 36_000_000, bitrateIsChosen: true)),
                     "the file's own picture is not asked for")
        // ...but not another film's.
        let other = film("other-film", heavyHDR)
        XCTAssertFalse(player.keepsSDR(for: other, options: StreamOptions(maxBitrate: 36_000_000, bitrateIsChosen: true)))
        XCTAssertEqual(player.autoTopCeiling(for: other, options: StreamOptions(maxBitrate: 36_000_000, bitrateIsChosen: true)),
                       88_800_000)
    }

    func testAnSDRFilmNotesNothing() {
        let sdr = film("sdr-film", heavySDR)
        XCTAssertFalse(player.noteSDRKept(for: sdr, options: StreamOptions(maxBitrate: 20_000_000, bitrateIsChosen: true)))
        XCTAssertNil(player.sdrTitleId)
    }

    func testAFreshStartOfTheSameFilmHasHDRAgain() async {
        let hdr = film("hdr-film", heavyHDR)
        refuseStream("hdr-film")
        player.sdrTitleId = "hdr-film"
        await player.play(item: hdr)
        XCTAssertNil(player.sdrTitleId)
    }

    func testAnotherTitleHasHDRAgain() async {
        let hdr = film("hdr-film", heavyHDR), next = film("next-film", heavyHDR)
        refuseStream("next-film")
        player.item = hdr
        player.isActive = true
        player.sdrTitleId = "hdr-film"
        await player.play(item: next, options: StreamOptions(maxBitrate: 36_000_000, bitrateIsChosen: true),
                          meta: StartMeta(inherited: true, quiet: true))
        XCTAssertNil(player.sdrTitleId)
    }

    func testAQualityPickedByHandHasHDRAgain() async {
        let hdr = film("hdr-film", heavyHDR)
        player.item = hdr
        player.sdrTitleId = "hdr-film"
        // Not playing: the choice is remembered and nothing is reopened.
        await player.applyQualityChoice(.stream(20_000_000))
        XCTAssertNil(player.sdrTitleId)
    }

    // MARK: What the server is asked

    private func refuseStream(_ id: String) {
        StubURLProtocol.stub("/Items/\(id)/PlaybackInfo", .init(error: .notConnectedToInternet))
    }

    private func lastAsk(for id: String) -> [String: Any]? {
        StubURLProtocol.requests.last { $0.url?.path.hasSuffix("/Items/\(id)/PlaybackInfo") == true }
            .flatMap(StubURLProtocol.jsonBody(of:))
    }

    /// The conditions the profile last sent for `id` puts on `codec`.
    private func conditions(for id: String, codec: String) -> [[String: Any]] {
        let profile = lastAsk(for: id)?["DeviceProfile"] as? [String: Any]
        let codecs = profile?["CodecProfiles"] as? [[String: Any]] ?? []
        return codecs.first { $0["Codec"] as? String == codec }?["Conditions"] as? [[String: Any]] ?? []
    }

    private func asksForSDR(_ id: String) -> Bool {
        ["hevc", "h264"].allSatisfy { codec in
            conditions(for: id, codec: codec).contains {
                $0["Property"] as? String == "VideoRangeType" && $0["Value"] as? String == "SDR"
            }
        }
    }

    /// Auto's own reopen of the film playing, at `bitrate`.
    private func reopen(_ item: BaseItem, at bitrate: Int) async {
        refuseStream(item.Id)
        player.item = item
        player.isActive = true
        await player.play(item: item, options: StreamOptions(maxBitrate: bitrate, bitrateIsChosen: true),
                          meta: StartMeta(inherited: true, quiet: true))
    }

    func testTheTopIsAskedForAsTheFilesOwnPictureWhileItIsStillHDR() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        await reopen(film("hdr-film", heavyHDR), at: 36_000_000)
        XCTAssertEqual(lastAsk(for: "hdr-film")?["MaxStreamingBitrate"] as? Int, 88_800_000)
        XCTAssertFalse(asksForSDR("hdr-film"))
    }

    func testAStepDownIsAskedForAsSDR() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        await reopen(film("hdr-film", heavyHDR), at: 20_000_000)
        XCTAssertEqual(lastAsk(for: "hdr-film")?["MaxStreamingBitrate"] as? Int, 20_000_000)
        XCTAssertTrue(asksForSDR("hdr-film"))
    }

    func testKeptToSDRTheTopIsAskedForAtItsRungAndAsSDR() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        player.sdrTitleId = "hdr-film"
        await reopen(film("hdr-film", heavyHDR), at: 36_000_000)
        XCTAssertEqual(lastAsk(for: "hdr-film")?["MaxStreamingBitrate"] as? Int, 36_000_000,
                       "a 36 Mbps picture the server makes, not the file's 87")
        XCTAssertTrue(asksForSDR("hdr-film"))
    }

    func testAnSDRFilmIsAskedForAsEver() async throws {
        try XCTSkipIf(player.powerCapBitrate != nil, "this machine is holding streams down")
        player.sdrTitleId = "sdr-film"
        await reopen(film("sdr-film", heavySDR), at: 36_000_000)
        XCTAssertEqual(lastAsk(for: "sdr-film")?["MaxStreamingBitrate"] as? Int, 88_800_000)
        XCTAssertFalse(asksForSDR("sdr-film"))
        await reopen(film("sdr-film", heavySDR), at: 20_000_000)
        XCTAssertFalse(asksForSDR("sdr-film"))
    }

    func testWithAutoOffARungOfAnHDRFilmIsAskedForAsEver() async {
        prefs.adaptiveQuality = false
        player.sdrTitleId = "hdr-film"
        await reopen(film("hdr-film", heavyHDR), at: 20_000_000)
        XCTAssertEqual(lastAsk(for: "hdr-film")?["MaxStreamingBitrate"] as? Int, 20_000_000)
        XCTAssertFalse(asksForSDR("hdr-film"))
    }

    // MARK: The profiles

    private func json(_ profile: DeviceProfile) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
    }

    private func rangeConditions(_ profile: [String: Any], codec: String) -> [String] {
        let codecs = profile["CodecProfiles"] as? [[String: Any]] ?? []
        let conditions = codecs.first { $0["Codec"] as? String == codec }?["Conditions"] as? [[String: Any]] ?? []
        return conditions.filter { $0["Property"] as? String == "VideoRangeType" }.compactMap { $0["Value"] as? String }
    }

    func testTheMPVProfileSaysSDROnBothCodecsEvenWithNoSizeToCap() throws {
        let p = try json(DeviceProfile.buildMPV(forceTranscode: true, maxBitrate: nil, stereoOnly: false, sdrOnly: true))
        XCTAssertEqual(rangeConditions(p, codec: "hevc"), ["SDR"])
        XCTAssertEqual(rangeConditions(p, codec: "h264"), ["SDR"])
    }

    func testTheMPVProfileKeepsTheSizeOfTheRungBesideIt() throws {
        let p = try json(DeviceProfile.buildMPV(forceTranscode: true, maxBitrate: 20_000_000, stereoOnly: false, sdrOnly: true))
        let codecs = p["CodecProfiles"] as? [[String: Any]] ?? []
        let hevc = codecs.first { $0["Codec"] as? String == "hevc" }?["Conditions"] as? [[String: Any]] ?? []
        XCTAssertTrue(hevc.contains { $0["Property"] as? String == "Width" && $0["Value"] as? String == "2560" })
        XCTAssertEqual(rangeConditions(p, codec: "hevc"), ["SDR"])
    }

    func testTheMPVProfileSaysNothingOfRangeUnasked() throws {
        let p = try json(DeviceProfile.buildMPV(forceTranscode: true, maxBitrate: 20_000_000, stereoOnly: false))
        XCTAssertEqual(rangeConditions(p, codec: "hevc"), [])
        XCTAssertEqual(rangeConditions(p, codec: "h264"), [])
    }

    func testTheAVFoundationProfileSaysSDRAndNothingElseOfRange() throws {
        let p = try json(DeviceProfile.build(forceTranscode: true, maxBitrate: 20_000_000, stereoOnly: false, sdrOnly: true))
        // One condition: where the device has no Dolby Vision, the list of
        // HDR kinds it takes gives way to this and does not sit beside it.
        XCTAssertEqual(rangeConditions(p, codec: "hevc"), ["SDR"])
        XCTAssertEqual(rangeConditions(p, codec: "h264"), ["SDR"])
    }

    func testTheAVFoundationProfileUnaskedNeverSaysSDRAlone() throws {
        let p = try json(DeviceProfile.build(forceTranscode: true, maxBitrate: 20_000_000, stereoOnly: false))
        XCTAssertFalse(rangeConditions(p, codec: "hevc").contains("SDR"))
        XCTAssertEqual(rangeConditions(p, codec: "h264"), [])
    }

    // MARK: The policy: a kept film's top is an ordinary rung

    private let top = 36_000_000
    private let need = 88_800_000

    private func advance(_ seconds: TimeInterval) {
        now += seconds
        position += seconds
    }

    private func policy() -> AdaptiveQuality {
        let policy = AdaptiveQuality()
        policy.clock = { [unowned self] in self.now }
        policy.begin(inherited: false, ceiling: nil, powerCap: nil, top: top, topNeed: need, checks: true)
        advance(120)
        return policy
    }

    /// Our own move to `bitrate`, opened: as the file's picture at the top
    /// (`kept` false), or with the title kept to SDR.
    private func moved(_ policy: AdaptiveQuality, to bitrate: Int, kept: Bool) {
        policy.begin(inherited: true, ceiling: bitrate, powerCap: nil, top: top, topNeed: kept ? nil : need, checks: true)
        policy.noteOpened()
    }

    private func playHealthy(_ policy: AdaptiveQuality, for seconds: Int) {
        for _ in stride(from: 0, to: seconds, by: 10) {
            policy.sample(position: position, buffered: position + 30, paused: false, buffering: false, droppedFrames: nil)
            advance(10)
        }
        policy.sample(position: position, buffered: position + 30, paused: false, buffering: false, droppedFrames: nil)
    }

    /// The film opened at its top, the file's HDR picture, and two minutes
    /// in stalled twice: down to 1440p, and the heavy top given up.
    private func steppedDownFromTheHDRTop(kept: Bool) -> AdaptiveQuality {
        let policy = policy()
        advance(16)
        policy.noteStall()
        advance(6)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: top)?.bitrate, 20_000_000)
        moved(policy, to: 20_000_000, kept: kept)
        return policy
    }

    func testLeftAsHDRTheHeavyTopStaysGivenUp() {
        // What `AutoHeavyTopTests` says of any heavy top, here for contrast.
        let policy = steppedDownFromTheHDRTop(kept: false)
        playHealthy(policy, for: 5400)
        XCTAssertFalse(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
    }

    func testKeptToSDRTheTopIsClimbedToOnAnOrdinaryCheck() {
        let policy = steppedDownFromTheHDRTop(kept: true)
        playHealthy(policy, for: 5400)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
        // 80 Mbps carries a 36 Mbps rung with a climb's share to spare, and
        // is under half of what the 87 Mbps picture wanted to be climbed to.
        XCTAssertFalse(policy.wantsSustainedCheck(80_000_000, currentBitrate: 20_000_000), "no longer test for it")
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, top)
    }

    func testKeptToSDRTheTopIsTriedAgainAfterACleanStretchLikeAnyRung() {
        // A stream that gave ground by itself leaves no hold behind it: a
        // light top is back in reach a few minutes on, and so is this one.
        let policy = steppedDownFromTheHDRTop(kept: true)
        playHealthy(policy, for: 200)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, top)
    }

    func testKeptToSDRAClimbToTheTopThatFailsIsHeldOffTenMinutesAndNotGivenUp() {
        let policy = steppedDownFromTheHDRTop(kept: true)
        playHealthy(policy, for: 200)
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, top)
        moved(policy, to: top, kept: true)
        advance(16)
        policy.noteStall()
        advance(6)
        policy.noteStall()
        XCTAssertEqual(policy.decide(currentBitrate: top)?.bitrate, 20_000_000, "back to the rung it left")
        moved(policy, to: 20_000_000, kept: true)
        playHealthy(policy, for: 200)
        XCTAssertFalse(policy.noteCheck(80_000_000, currentBitrate: 20_000_000), "held off like any climb that failed")
        XCTAssertNil(policy.decide(currentBitrate: 20_000_000))
        // An hour and a half on: the 87 Mbps picture would be given up for
        // good, and this one is not.
        playHealthy(policy, for: 5400)
        XCTAssertTrue(policy.wantsSpeedCheck(currentBitrate: 20_000_000))
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 20_000_000))
    }

    func testKeptToSDRALineTooSmallForTheRungDoesNotClimbToIt() {
        let policy = steppedDownFromTheHDRTop(kept: true)
        playHealthy(policy, for: 5400)
        XCTAssertFalse(policy.noteCheck(60_000_000, currentBitrate: 20_000_000), "36 Mbps wants 69 and more to climb to")
    }

    func testTakenOverOnTheConversionTheTopIsAnOrdinaryRungAtOnce() {
        // A rung picked by hand, then Auto: the stream stays, and no new
        // one begins to say what its top takes.
        let policy = AdaptiveQuality()
        policy.clock = { [unowned self] in self.now }
        policy.begin(inherited: false, ceiling: 20_000_000, powerCap: nil, top: top, topNeed: need, checks: true)
        policy.noteOpened()
        policy.takeOver()
        policy.topTakesItsRung()
        playHealthy(policy, for: 130)
        XCTAssertFalse(policy.wantsSustainedCheck(80_000_000, currentBitrate: 20_000_000))
        XCTAssertTrue(policy.noteCheck(80_000_000, currentBitrate: 20_000_000))
        XCTAssertEqual(policy.decide(currentBitrate: 20_000_000)?.bitrate, top)
    }
}
