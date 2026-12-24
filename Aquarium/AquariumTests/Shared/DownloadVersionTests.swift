//  Which version of a title to download, when the server has several: what
//  there is to ask, for one title and for a batch, and the version chosen
//  carried from the queue to the finished record and through whatever starts
//  a download again.
//
//  Signed in to the stub server with the queue paused, so nothing starts
//  unless a test lets it. See Support/DownloadHarness.swift.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadVersionTests: DownloadTestCase {
    override var signedIn: Bool { true }

    override func setUp() async throws {
        try await super.setUp()
        manager.setPaused(true)
    }

    override func tearDown() async throws {
        if TestRuntime.isUITest {
            TranscodeTestHook.staged = nil
            TranscodeAccess.shared.forgetForTests()
        }
        try await super.tearDown()
    }

    // MARK: Items

    /// One version, as the server describes it. H.264 and AAC in an MP4, so
    /// the original comes down as the file it is.
    private func source(_ id: String, _ name: String, height: Int = 1080, size: Int64 = 1_000_000_000,
                        minutes: Int = 100) -> String {
        """
        {"Id":"\(id)","Name":"\(name)","Container":"mp4","Size":\(size),"Bitrate":6000000,
         "RunTimeTicks":\(Int64(minutes) * 600_000_000),"DefaultAudioStreamIndex":1,
         "MediaStreams":[
          {"Index":0,"Type":"Video","Codec":"h264","Width":\(height * 16 / 9),"Height":\(height),"BitRate":5800000},
          {"Index":1,"Type":"Audio","Codec":"aac","Channels":2,"Language":"eng","BitRate":192000}]}
        """
    }

    private func json(_ id: String, type: String = "Movie", _ sources: [String]) -> String {
        """
        {"Id":"\(id)","Name":"Film","Type":"\(type)","RunTimeTicks":60000000000,
         "MediaSources":[\(sources.joined(separator: ","))]}
        """
    }

    /// A film in 4K and in 1080p; the 4K is first and has the title's own id.
    private func twoJSON(_ id: String) -> String {
        json(id, [source(id, "4K", height: 2160, size: 40_000_000_000),
                  source("\(id)hd", "1080p", size: 9_000_000_000, minutes: 99)])
    }

    private func two(_ id: String) -> BaseItem { item(twoJSON(id)) }
    private func labels(_ items: [BaseItem]) -> [String] { DownloadVersions.choices(for: items).map(\.label) }
    private func firstIds(_ items: [BaseItem]) -> [String?] { items.map { $0.MediaSources?.first?.Id } }

    private func in1080(_ item: BaseItem) throws -> BaseItem {
        let choice = try XCTUnwrap(DownloadVersions.choices(for: [item]).first { $0.label == "1080p" })
        return try XCTUnwrap(choice.find(in: item))
    }

    // MARK: What there is to ask

    func testOneVersionAsksNothing() {
        XCTAssertEqual(labels([film(newId())]), [])
        XCTAssertEqual(labels([item(#"{"Id":"x","Type":"Movie"}"#)]), [], "nor does an item without its files")
        XCTAssertEqual(labels([film(newId()), film(newId())]), [])
    }

    func testMusicAndAudiobooksHaveNoVersions() {
        for type in ["Audio", "AudioBook"] {
            XCTAssertEqual(labels([item(json("a", type: type, [source("a", "One"), source("b", "Two")]))]), [], type)
        }
    }

    func testEachVersionIsOfferedByTheNamePlayVersionUses() {
        let film = two("f")
        XCTAssertEqual(labels([film]), ["4K", "1080p"])
        XCTAssertEqual(film.versions.map(\.versionLabel), ["4K", "1080p"])
        XCTAssertEqual(item(#"{"Id":"x","Type":"Movie","MediaSources":[{"Id":"a","Container":"mkv"},{"Id":"b"}]}"#)
            .versions.map(\.versionLabel), ["MKV", "Version"])
    }

    func testTheVersionChosenComesFirstWithItsOwnLength() throws {
        let film = two("f")
        let chosen = try in1080(film)
        XCTAssertEqual(chosen.MediaSources?.map(\.Id), ["fhd", "f"])
        XCTAssertEqual(chosen.RunTimeTicks, 99 * 600_000_000)
        XCTAssertEqual(chosen.Id, "f", "still the same title")
        XCTAssertEqual(film.MediaSources?.first?.Id, "f")
    }

    func testTwoVersionsOfOneNameAreToldApart() {
        let film = item(json("f", [source("a", "1080p"), source("b", "1080p")]))
        let choices = DownloadVersions.choices(for: [film])
        XCTAssertEqual(choices.map { $0.find(in: film)?.MediaSources?.first?.Id }, ["a", "b"])
        XCTAssertEqual(Set(choices.map(\.id)).count, 2)
    }

    // MARK: A batch

    func testABatchOffersEachNameOnceAndAnEpisodeWithoutItTakesItsFirst() {
        let episodes = [
            item(json("1", type: "Episode", [source("1a", "4K"), source("1b", "1080p")])),
            item(json("2", type: "Episode", [source("2a", "1080p"), source("2b", "4K")])),
            item(json("3", type: "Episode", [source("3a", "Only")])),
            item(json("4", type: "Episode", [source("4a", "1080p"), source("4b", "Remux")])),
        ]
        let choices = DownloadVersions.choices(for: episodes)
        XCTAssertEqual(choices.map(\.label), ["4K", "1080p", "Remux"])
        XCTAssertEqual(firstIds(episodes.map(choices[0].apply)), ["1a", "2b", "3a", "4a"])
        XCTAssertTrue(choices[0].answers(episodes))
        XCTAssertTrue(choices[0].answers([episodes[2], episodes[3]]), "settled for the whole batch, whatever is left of it")
    }

    func testNamesThatDifferByEpisodeAreOfferedAsPictureSizes() {
        let episodes = [
            item(json("1", type: "Episode", [source("1a", "Show S01E01 x265", height: 2160), source("1b", "Show S01E01 web")])),
            item(json("2", type: "Episode", [source("2a", "Show S01E02 web"), source("2b", "Show S01E02 x265", height: 2160)])),
        ]
        let choices = DownloadVersions.choices(for: episodes)
        XCTAssertEqual(choices.map(\.label), ["4K", "1080p"])
        XCTAssertEqual(firstIds(episodes.map(choices[0].apply)), ["1a", "2b"])
    }

    func testNamesAreOfferedAfterAllWhereTheSizesSayNothing() {
        let episodes = [
            item(json("1", type: "Episode", [source("1a", "A"), source("1b", "B")])),
            item(json("2", type: "Episode", [source("2a", "C"), source("2b", "D")])),
        ]
        XCTAssertEqual(labels(episodes), ["A", "B", "C", "D"])
    }

    func testAChoiceMadeForOneTitleSaysNothingOfAnother() throws {
        let choice = try XCTUnwrap(DownloadVersions.choices(for: [two("f")]).last)
        XCTAssertTrue(choice.answers([two("f")]))
        XCTAssertFalse(choice.answers([two("g")]))
        XCTAssertFalse(choice.answers([film("f")]), "the version went while the menu was open")
    }

    // MARK: Sizes, qualities and addresses

    func testSizesAndQualitiesAreThoseOfTheVersionChosen() throws {
        let film = two("f"), chosen = try in1080(film)
        XCTAssertEqual(JellyfinClient.estimateDownloadSize(item: film, quality: original), 40_000_000_000)
        XCTAssertEqual(JellyfinClient.estimateDownloadSize(item: chosen, quality: original), 9_000_000_000)
        XCTAssertLessThan(DownloadQualities.choices(for: chosen.MediaSources?.first).count,
                          DownloadQualities.choices(for: film.MediaSources?.first).count,
                          "no 4K rung for a 1080p file")
    }

    func testTheOriginalIsFetchedUnderTheVersionsOwnId() throws {
        // `/Items/{id}/Download` sends the file of the id in its path, which
        // for the title's id is always its first version.
        let film = two("f")
        let client = JellyfinClient.shared
        XCTAssertEqual(client.downloadURL(item: try in1080(film), quality: original)?.url.path, "/Items/fhd/Download")
        XCTAssertEqual(client.downloadURL(item: film, quality: original)?.url.path, "/Items/f/Download")
        XCTAssertEqual(client.downloadURL(item: self.film("one"), quality: original)?.url.path, "/Items/one/Download",
                       "one version: the title's id, as ever")
    }

    func testAConvertedCopyNamesTheVersion() throws {
        let url = try XCTUnwrap(JellyfinClient.shared.downloadURL(item: try in1080(two("f")), quality: p720)?.url)
        XCTAssertTrue(url.path.hasPrefix("/Videos/f/"), url.path)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name.caseInsensitiveCompare("MediaSourceId") == .orderedSame }?.value, "fhd")
    }

    // MARK: Carried

    func testTheQueueKeepsTheVersionAcrossARelaunch() throws {
        let id = newId()
        XCTAssertTrue(manager.enqueue(item: try in1080(two(id)), quality: original))
        manager.flushPersisted()
        let saved = DownloadManager.savedForTests()
        let kept = try XCTUnwrap(saved.queue.first { $0.itemId == id })
        XCTAssertEqual(kept.mediaSourceId, "\(id)hd")
        XCTAssertEqual(kept.version, "1080p")
        XCTAssertEqual(kept.qualityText, "1080p · \(original.label)")
        XCTAssertEqual(saved.items[id]?.MediaSources?.first?.Id, "\(id)hd")
    }

    func testATitleWithOneVersionNotesNoName() throws {
        let id = newId()
        manager.enqueue(item: film(id), quality: original)
        XCTAssertNil(try XCTUnwrap(entry(id)).version)
        XCTAssertEqual(entry(id)?.qualityText, original.label)
    }

    func testTheRecordKeepsItAndAnOldOneMeansTheFirst() throws {
        let id = newId()
        seed(id) { $0.mediaSourceId = "\(id)hd"; $0.version = "1080p" }
        let disk = try XCTUnwrap(recordOnDisk(id))
        XCTAssertEqual(disk.mediaSourceId, "\(id)hd")
        XCTAssertEqual(disk.version, "1080p")
        XCTAssertEqual(disk.qualityText, "1080p · Original quality")
        XCTAssertEqual(disk.markersId, "\(id)hd")
        XCTAssertEqual(disk.inItsVersion(two(id)).MediaSources?.first?.Id, "\(id)hd")

        let old = record(id)
        XCTAssertEqual(old.qualityText, "Original quality")
        XCTAssertEqual(old.markersId, id)
        XCTAssertEqual(old.inItsVersion(two(id)).MediaSources?.first?.Id, id)
    }

    func testARetryKeepsTheVersion() throws {
        let id = newId()
        seed(id, .error) { $0.mediaSourceId = "\(id)hd"; $0.version = "1080p" }
        manager.retry(id)
        let again = try XCTUnwrap(entry(id))
        XCTAssertTrue(again.isRetry)
        XCTAssertEqual(again.mediaSourceId, "\(id)hd")
        XCTAssertEqual(again.version, "1080p")
    }

    func testStartingOverTakesTheVersionChosenNow() throws {
        let id = newId()
        manager.enqueue(item: two(id), quality: original)
        XCTAssertEqual(entry(id)?.version, "4K")
        XCTAssertTrue(manager.restart(item: try in1080(two(id)), quality: p720))
        XCTAssertEqual(queued, [id])
        XCTAssertEqual(entry(id)?.version, "1080p")
        XCTAssertEqual(entry(id)?.mediaSourceId, "\(id)hd")
    }

    func testAnItemAskedForAgainIsPutInTheVersionNoted() {
        let film = two("f")
        XCTAssertEqual(film.withVersion(id: "fhd", name: "1080p")?.MediaSources?.first?.Id, "fhd")
        XCTAssertEqual(film.withVersion(id: "old", name: "1080p")?.MediaSources?.first?.Id, "fhd",
                       "scanned again under a new id: found by its name")
        XCTAssertEqual(film.withVersion(id: nil, name: nil)?.MediaSources?.first?.Id, "f")
        XCTAssertEqual(film.withVersion(id: "old", name: nil)?.MediaSources?.first?.Id, "f")
        XCTAssertNil(film.withVersion(id: "old", name: "Remux"), "gone, and no other is taken for it")
    }

    func testAVersionThatHasGoneIsSaidAndNotSwappedForAnother() async throws {
        let id = newId()
        StubURLProtocol.stub("/Items/\(id)", json: json(id, [source(id, "4K", height: 2160)]))
        seed(id, .error) { $0.mediaSourceId = "\(id)hd"; $0.version = "1080p" }
        manager.retry(id)
        manager.setPaused(false)
        await waitUntil("the retry is turned down") { self.manager.record(for: id)?.status == .error }
        let rec = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(rec.errorMessage, "The 1080p version is no longer on the server")
        XCTAssertEqual(rec.version, "1080p")
        XCTAssertTrue(queued.isEmpty)
    }

    func testSubtitlesAreThoseOfTheVersionNoted() {
        let film = two("f")
        XCTAssertEqual(DownloadSubtitles.downloadedSource(of: film, record: record("f") {
            $0.mediaSourceId = "fhd"; $0.version = "1080p"
        })?.Id, "fhd")
        XCTAssertNil(DownloadSubtitles.downloadedSource(of: film, record: record("f") {
            $0.mediaSourceId = "old"; $0.version = "Remux"
        }), "another version's are timed to another picture")
        XCTAssertEqual(DownloadSubtitles.downloadedSource(of: film, record: record("f"))?.Id, "f")
    }

    // MARK: Who is asked

    func testAShortcutThatNamesTheVersionIsNotAsked() {
        let choices = DownloadVersions.choices(for: [two("f")])
        XCTAssertEqual(DownloadIntent.version(named: "1080P", in: choices)?.label, "1080p")
        XCTAssertNil(DownloadIntent.version(named: nil, in: choices), "left empty, it is asked for")
        XCTAssertNil(DownloadIntent.version(named: "Remux", in: choices))
    }

    func testAnAccountThatMayNotDownloadIsOfferedNoVersions() async {
        TranscodeTestHook.staged = TranscodeTestHook.withoutDownloads
        await TranscodeAccess.shared.refresh(force: true)
        XCTAssertFalse(TranscodeAccess.shared.rights.downloads)
        XCTAssertEqual(DownloadVersions.offered(for: [two("f")]).count, 0)
        TranscodeTestHook.staged = nil
        TranscodeAccess.shared.forgetForTests()
        XCTAssertEqual(DownloadVersions.offered(for: [two("f")]).count, 2)
    }
}
#endif
