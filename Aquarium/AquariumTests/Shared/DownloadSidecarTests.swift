//  The small files kept beside a download so it is whole with no server to
//  ask: its subtitles, the list of its soundtracks, its skip markers, what
//  the Info page says about it, and the note of whether its stream has been
//  looked over for holes. Signed in to the stub server; every answer is
//  `StubURLProtocol`'s. See Support/DownloadHarness.swift.

#if !os(tvOS)
import AVFoundation
import XCTest
@testable import Aquarium

@MainActor
final class DownloadSidecarTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private nonisolated static let streams = """
    {"Index":0,"Type":"Video","Codec":"h264"},
    {"Index":1,"Type":"Audio","Codec":"aac","Language":"eng","DisplayTitle":"English AAC"},
    {"Index":2,"Type":"Subtitle","Codec":"subrip","Language":"eng","DisplayTitle":"English","IsDefault":true},
    {"Index":3,"Type":"Subtitle","Codec":"ass","Language":"jpn","IsForced":true,"DisplayTitle":"Japanese (Forced)"},
    {"Index":4,"Type":"Subtitle","Codec":"pgssub","Language":"eng","DisplayTitle":"English (PGS)"},
    {"Index":5,"Type":"Subtitle","Codec":"subrip","Language":"pt-BR","IsExternal":true,"DisplayTitle":"Português"},
    {"Index":6,"Type":"Subtitle","Codec":"mov_text","DisplayTitle":"Unlabelled"}
    """

    private func episode(_ id: String, streams: String? = DownloadSidecarTests.streams) -> BaseItem {
        let media = streams.map { #","MediaStreams":[\#($0)]"# } ?? ""
        return item("""
        {"Id":"\(id)","Name":"Episode","Type":"Episode","People":[{"Name":"Someone","Type":"Actor"}],
         "Overview":"What happens.","Genres":["Drama"],"Chapters":[{"Name":"One","StartPositionTicks":0}],
         "MediaSources":[{"Id":"src","Container":"mkv","DefaultSubtitleStreamIndex":2\(media)}]}
        """)
    }

    private func subtitle(_ index: Int, of id: String, source: String = "src", format: String = "srt") -> String {
        "/Videos/\(id)/\(source)/Subtitles/\(index)/0/Stream.\(format)"
    }

    private func stubSubtitles(_ indexes: [Int], of id: String) {
        for index in indexes {
            let format = index == 3 ? "ass" : "srt"
            StubURLProtocol.stub(subtitle(index, of: id, format: format),
                                 .init(headers: ["Content-Type": "text/plain"], body: Data("subtitle \(index)".utf8)))
        }
    }

    private var subtitleRequests: [String] {
        StubURLProtocol.requests.compactMap { $0.url?.path }.filter { $0.contains("/Subtitles/") }
    }

    private func requests(to path: String) -> Int {
        StubURLProtocol.requests.filter { $0.url?.path == path }.count
    }

    /// How many times the server has been asked to describe `id` afresh. The
    /// app's own pages ask `/Items` for things of their own meanwhile.
    private func descriptionsAsked(of id: String) -> Int {
        StubURLProtocol.requests.filter {
            guard $0.url?.path == "/Items", let query = $0.url?.query else { return false }
            return query.contains(id) && query.contains("Fields=")
        }.count
    }

    /// A finished download's own folder.
    private func folder(_ id: String, _ configure: (inout DownloadRecord) -> Void = { _ in }) -> URL {
        seed(id, .complete, type: "Episode", configure)
        return DownloadManager.folder(for: id)
    }

    private func names(in folder: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    // MARK: Subtitles

    func testEveryTextSubtitleIsFetchedAndListed() async throws {
        let id = newId()
        let folder = folder(id)
        stubSubtitles([2, 3, 5, 6], of: id)
        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)

        XCTAssertEqual(Set(subtitleRequests), [
            subtitle(2, of: id), subtitle(3, of: id, format: "ass"), subtitle(5, of: id), subtitle(6, of: id),
        ], "picture subtitles have no text to fetch; ASS keeps its styling")
        let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertTrue(index.complete)
        XCTAssertEqual(index.attempts, 1)
        XCTAssertEqual(index.mediaSourceId, "src")
        XCTAssertEqual(index.defaultIndex, 2, "what the server would have shown with nothing asked for")
        XCTAssertEqual(index.entries.map(\.index), [2, 3, 5, 6])
        XCTAssertEqual(index.entries.map(\.fileName), [
            "subtitle-2.eng.srt", "subtitle-3.jpn.forced.ass", "subtitle-5.ptbr.srt", "subtitle-6.und.srt",
        ], "plain ASCII, so the name reads back out of an engine's track list as it went in")
        XCTAssertEqual(index.entries.map(\.title), ["English", "Japanese (Forced)", "Português", "Unlabelled"])
        XCTAssertEqual(index.entries.map(\.isDefault), [true, false, false, false])
        XCTAssertEqual(index.entries.map(\.isForced), [false, true, false, false])
        XCTAssertEqual(index.entries.map(\.isExternal), [false, false, true, false])
        XCTAssertEqual(index.entries.map(\.codec), ["subrip", "ass", "subrip", "mov_text"])
        XCTAssertEqual(index.entries.first?.language, "eng")

        XCTAssertEqual(DownloadSubtitles.local(in: folder), index.entries)
        let file = folder.appendingPathComponent("subtitle-3.jpn.forced.ass")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "subtitle 3")
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        // Done: asked again, it ends before the network.
        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        XCTAssertEqual(subtitleRequests.count, 4)
        XCTAssertEqual(DownloadSubtitles.index(in: folder)?.attempts, 1)
    }

    func testAStreamTheServerRefusesIsTriedThreeTimesThenLeft() async throws {
        // Closed captions, a codec it can't convert: left incomplete for
        // good, every play asked for the item and that stream again.
        let id = newId()
        let folder = folder(id)
        stubSubtitles([2, 5, 6], of: id)   // 3 is answered 404
        let refused = subtitle(3, of: id, format: "ass")

        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        var index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertFalse(index.complete)
        XCTAssertEqual(index.attempts, 1)
        XCTAssertEqual(index.entries.map(\.index), [2, 5, 6], "the rest are still worth having")

        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertFalse(index.complete)
        XCTAssertEqual(index.attempts, 2)
        XCTAssertEqual(requests(to: subtitle(2, of: id)), 1, "a file already here is not fetched twice")
        XCTAssertEqual(requests(to: refused), 2)

        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertTrue(index.complete, "three goes: left as it is")
        XCTAssertEqual(index.attempts, 3)

        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        XCTAssertEqual(requests(to: refused), 3)
        XCTAssertEqual(DownloadSubtitles.index(in: folder)?.entries.count, 3)
    }

    func testAnEmptyAnswerIsNotASubtitle() async throws {
        let id = newId()
        let folder = folder(id)
        stubSubtitles([3, 5, 6], of: id)
        StubURLProtocol.stub(subtitle(2, of: id), .init(body: Data()))
        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertFalse(index.complete)
        XCTAssertEqual(index.entries.map(\.index), [3, 5, 6])
        XCTAssertFalse(names(in: folder).contains("subtitle-2.eng.srt"))
    }

    func testASubtitleFileThatHasGoneIsFetchedAgain() async throws {
        let id = newId()
        let folder = folder(id)
        stubSubtitles([2, 3, 5, 6], of: id)
        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("subtitle-5.ptbr.srt"))
        XCTAssertEqual(DownloadSubtitles.local(in: folder).map(\.index), [2, 3, 6], "only the files that are actually there")

        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: folder)
        XCTAssertEqual(DownloadSubtitles.local(in: folder).map(\.index), [2, 3, 5, 6])
        XCTAssertEqual(requests(to: subtitle(5, of: id)), 2)
        XCTAssertEqual(requests(to: subtitle(2, of: id)), 1)
    }

    func testAListItemWithoutItsStreamsIsLookedUpFirst() async throws {
        let id = newId()
        let folder = folder(id)
        StubURLProtocol.stub("/Items/\(id)", .init(body: try JSONEncoder().encode(episode(id))))
        stubSubtitles([2, 3, 5, 6], of: id)
        await DownloadSubtitles.fetch(for: episode(id, streams: nil), source: nil, into: folder)
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)
        XCTAssertEqual(DownloadSubtitles.index(in: folder)?.entries.count, 4)
    }

    func testNoSubtitlesForASongOrADownloadThatHasGone() async {
        let songId = newId()
        let songFolder = folder(songId)
        await DownloadSubtitles.fetch(for: song(songId), source: nil, into: songFolder)
        XCTAssertNil(DownloadSubtitles.index(in: songFolder))
        XCTAssertTrue(DownloadSubtitles.local(in: songFolder).isEmpty)

        // Deleted mid-fetch: nothing is written that would bring the folder back.
        let id = newId()
        let gone = DownloadManager.folderPath(for: id)
        stubSubtitles([2, 3, 5, 6], of: id)
        await DownloadSubtitles.fetch(for: episode(id), source: nil, into: gone)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
    }

    func testAVideoWithNoTextSubtitlesIsCompleteWithNone() async throws {
        let id = newId()
        let folder = folder(id)
        let pictureOnly = #"{"Index":0,"Type":"Video","Codec":"h264"},{"Index":4,"Type":"Subtitle","Codec":"pgssub"}"#
        await DownloadSubtitles.fetch(for: episode(id, streams: pictureOnly), source: nil, into: folder)
        let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertTrue(index.complete)
        XCTAssertTrue(index.entries.isEmpty)
        XCTAssertTrue(subtitleRequests.isEmpty)
    }

    // MARK: A download known only by its id

    func testTheVersionThatWasDownloadedIsTheOneAskedAbout() async throws {
        // The first of several versions has its own, differently numbered,
        // streams; the download's address names the one it is.
        let id = newId()
        let folder = folder(id) {
            $0.transport = .hls
            $0.hlsPath = "tmp/DownloadSidecarTests-\(id).movpkg"
            $0.sourceURL = "\(Self.host)/Videos/\(id)/master.m3u8?mediasourceid=v2&AudioStreamIndex=2&PlaySessionId=p"
        }
        StubURLProtocol.stub("/Items/\(id)", json: """
        {"Id":"\(id)","Name":"Film","Type":"Movie","MediaSources":[
          {"Id":"v1","MediaStreams":[{"Index":0,"Type":"Video","Codec":"h264"},
            {"Index":2,"Type":"Subtitle","Codec":"subrip","Language":"eng"}]},
          {"Id":"v2","DefaultAudioStreamIndex":1,"MediaStreams":[{"Index":0,"Type":"Video","Codec":"h264"},
            {"Index":1,"Type":"Audio","Codec":"dts","Language":"eng","DisplayTitle":"English DTS"},
            {"Index":2,"Type":"Audio","Codec":"aac","Language":"fra","DisplayTitle":"Français"},
            {"Index":3,"Type":"Subtitle","Codec":"subrip","Language":"deu"}]}]}
        """)
        StubURLProtocol.stub(subtitle(3, of: id, source: "v2"), .init(body: Data("drei".utf8)))

        await DownloadSubtitles.fetch(itemId: id, into: folder)
        let index = try XCTUnwrap(DownloadSubtitles.index(in: folder))
        XCTAssertEqual(index.mediaSourceId, "v2")
        XCTAssertEqual(index.entries.map(\.fileName), ["subtitle-3.deu.srt"])
        XCTAssertEqual(subtitleRequests, [subtitle(3, of: id, source: "v2")])

        // The list of its soundtracks rides on the same look-up.
        let audio = try XCTUnwrap(DownloadAudioList.index(in: folder))
        XCTAssertEqual(audio.mediaSourceId, "v2")
        XCTAssertEqual(audio.main?.index, 2, "the one the address asked for, not the default")
        XCTAssertEqual(audio.main?.title, "Français")
        XCTAssertEqual(audio.others.map(\.index), [1])

        // Both there: nothing more is asked.
        await DownloadSubtitles.fetch(itemId: id, into: folder)
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)
    }

    func testAnItemTheServerNoLongerHasLeavesTheDownloadAsItIs() async {
        let id = newId()
        let folder = folder(id)
        await DownloadSubtitles.fetch(itemId: id, into: folder)
        XCTAssertNil(DownloadSubtitles.index(in: folder))
        XCTAssertFalse(DownloadAudioList.exists(in: folder))
        XCTAssertEqual(requests(to: "/Items/\(id)"), 1)
    }

    // MARK: The soundtrack list

    func testAStreamDownloadListsTheSoundtracksItLeftBehind() throws {
        let id = newId()
        let folder = folder(id)
        let source = try JSONDecoder().decode(MediaSource.self, from: Data("""
        {"Id":"src","DefaultAudioStreamIndex":2,"MediaStreams":[
          {"Index":0,"Type":"Video","Codec":"h264"},
          {"Index":1,"Type":"Audio","Codec":"aac","Language":"eng","DisplayTitle":"English"},
          {"Index":2,"Type":"Audio","Codec":"ac3","Language":"spa","DisplayTitle":"Español"},
          {"Index":3,"Type":"Audio","Codec":"aac","Language":"eng","DisplayTitle":"Commentary"}]}
        """.utf8))
        XCTAssertFalse(DownloadAudioList.exists(in: folder))

        DownloadAudioList.save(source: source, sourceURL: "http://h/master.m3u8?audiostreamindex=3", isStream: true, into: folder)
        var index = try XCTUnwrap(DownloadAudioList.index(in: folder))
        XCTAssertTrue(DownloadAudioList.exists(in: folder))
        XCTAssertEqual(index.main, .init(index: 3, language: "eng", title: "Commentary"))
        XCTAssertEqual(index.others.map(\.title), ["English", "Español"])

        // Nothing asked for: the server's default is what came down.
        DownloadAudioList.save(source: source, sourceURL: "http://h/master.m3u8", isStream: true, into: folder)
        index = try XCTUnwrap(DownloadAudioList.index(in: folder))
        XCTAssertEqual(index.main?.index, 2)
        XCTAssertEqual(index.others.map(\.index), [1, 3])

        // The file itself has every track in it: an empty list says so.
        DownloadAudioList.save(source: source, sourceURL: "http://h/Items/x/Download", isStream: false, into: folder)
        index = try XCTUnwrap(DownloadAudioList.index(in: folder))
        XCTAssertNil(index.main)
        XCTAssertTrue(index.others.isEmpty)
        XCTAssertEqual(index.mediaSourceId, "src")

        let gone = DownloadManager.folderPath(for: newId())
        DownloadAudioList.save(source: source, sourceURL: "", isStream: true, into: gone)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
        XCTAssertNil(DownloadAudioList.index(in: gone))
    }

    // MARK: Skip markers

    func testSkipMarkersAreKeptAndNeverReplacedByAnEmptyAnswer() async {
        let id = newId()
        let folder = folder(id)
        XCTAssertTrue(DownloadSegments.local(in: folder).isEmpty)
        StubURLProtocol.stub("/MediaSegments/\(id)", json: #"{"Items":[{"Type":"Intro","StartTicks":100000000,"EndTicks":400000000}]}"#)
        let first = await DownloadSegments.fetch(itemId: id, into: folder)
        XCTAssertEqual(first.map(\.type), ["Intro"])
        XCTAssertEqual(DownloadSegments.local(in: folder), first)
        XCTAssertEqual(first.first?.start, 10)
        XCTAssertEqual(first.first?.end, 40)

        // Offline, or a server that has forgotten: what is kept is answered.
        StubURLProtocol.stub("/MediaSegments/\(id)", status: 500)
        let second = await DownloadSegments.fetch(itemId: id, into: folder)
        XCTAssertEqual(second, first)

        // Deleted mid-fetch: the answer is passed on and nothing is written.
        let goneId = newId()
        let gone = DownloadManager.folderPath(for: goneId)
        StubURLProtocol.stub("/MediaSegments/\(goneId)", json: #"{"Items":[{"Type":"Outro","StartTicks":0,"EndTicks":10000000}]}"#)
        let third = await DownloadSegments.fetch(itemId: goneId, into: gone)
        XCTAssertEqual(third.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
    }

    // MARK: The Info page

    func testWhatTheItemIsIsKeptWithoutItsBulk() async throws {
        let id = newId()
        let folder = folder(id)
        XCTAssertNil(DownloadItemInfo.local(in: folder))
        StubURLProtocol.stub("/Items/\(id)", .init(body: try JSONEncoder().encode(episode(id))))

        let fetched = await DownloadItemInfo.fetch(itemId: id, into: folder)
        XCTAssertEqual(fetched?.Overview, "What happens.")
        let kept = try XCTUnwrap(DownloadItemInfo.local(in: folder))
        XCTAssertEqual(kept.Id, id)
        XCTAssertEqual(kept.Overview, "What happens.")
        XCTAssertEqual(kept.Genres, ["Drama"])
        XCTAssertNil(kept.People, "nothing the Info page draws, and the bulk of the answer")
        XCTAssertNil(kept.Chapters)
        XCTAssertEqual(kept.MediaSources?.first?.streams.count, 7, "the file the server holds is what the page describes")

        // The server gone: what is on disk stays as it was.
        StubURLProtocol.stub("/Items/\(id)", status: 500)
        let again = await DownloadItemInfo.fetch(itemId: id, into: folder)
        XCTAssertNil(again)
        XCTAssertEqual(DownloadItemInfo.local(in: folder)?.Overview, "What happens.")
    }

    func testNoInfoIsKeptForASongOrForSomethingNotDownloaded() async {
        let songId = newId()
        seed(songId, .complete, type: "Audio")
        let song = await DownloadItemInfo.fetch(itemId: songId, into: DownloadManager.folder(for: songId))
        XCTAssertNil(song)
        let unknownId = newId()
        let unknown = await DownloadItemInfo.fetch(itemId: unknownId, into: DownloadManager.folderPath(for: unknownId))
        XCTAssertNil(unknown)
        XCTAssertEqual(requests(to: "/Items/\(songId)") + requests(to: "/Items/\(unknownId)"), 0, "not even asked")
    }

    // MARK: Keeping finished downloads' descriptions up to date

    func testFinishedFilmsAndEpisodesAreDescribedAfreshFromTheServer() async throws {
        let renamed = newId(), dropped = newId(), track = newId(), arriving = newId()
        seed(renamed, .complete, name: "Old Name")
        seed(dropped, .complete, name: "No Longer On The Server")
        seed(track, .complete, type: "Audio", name: "Song")
        seed(arriving, .error, name: "Arriving")
        StubURLProtocol.stub("/Items", json: #"{"Items":[{"Id":"\#(renamed)","Name":"New Name","Type":"Movie","ProductionYear":1995}]}"#)

        await manager.refreshDescriptions(force: true)
        XCTAssertEqual(manager.record(for: renamed)?.name, "New Name")
        XCTAssertEqual(manager.record(for: renamed)?.year, 1995)
        XCTAssertEqual(manager.record(for: dropped)?.name, "No Longer On The Server",
                       "not in the answer: left exactly as it was, still here and still playable")
        let asked = try XCTUnwrap(StubURLProtocol.requests.first {
            $0.url?.path == "/Items" && $0.url?.query?.contains(renamed) == true
        }?.url?.query)
        XCTAssertTrue(asked.contains(dropped))
        XCTAssertFalse(asked.contains(track), "songs are asked about by the music index, not here")
        XCTAssertFalse(asked.contains(arriving), "described seconds ago, from the same item")

        // A few times a day at most.
        await manager.refreshDescriptions()
        XCTAssertEqual(descriptionsAsked(of: renamed), 1)
        await manager.refreshDescriptions(force: true)
        XCTAssertEqual(descriptionsAsked(of: renamed), 2)
    }

    func testDescribeAnswersWithWhatTheServerSaidAndThrowsWhenItCannotBeAsked() async throws {
        let id = newId()
        seed(id, .complete, name: "Old Name")
        let none = try await manager.describe(ids: [])
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(descriptionsAsked(of: id), 0)

        StubURLProtocol.stub("/Items", json: #"{"Items":[{"Id":"\#(id)","Name":"New Name","Type":"Movie"}]}"#)
        let items = try await manager.describe(ids: [id, newId()])
        XCTAssertEqual(items.map(\.Id), [id])
        XCTAssertEqual(manager.record(for: id)?.name, "New Name")

        StubURLProtocol.stub("/Items", status: 500)
        do {
            _ = try await manager.describe(ids: [id])
            XCTFail("a server that could not be asked is not an empty answer")
        } catch {}
        XCTAssertEqual(manager.record(for: id)?.name, "New Name")
    }

    // MARK: Looked over for holes

    private func emptyPackage() throws -> String {
        let url = AppDirectory.url(.cachesDirectory)
            .appendingPathComponent("DownloadSidecarTests-\(UUID().uuidString).movpkg", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return DownloadManager.homeRelativePath(url)
    }

    /// The same with three whole segments in it.
    private func wholePackage() throws -> String {
        let path = try emptyPackage()
        let stream = DownloadManager.hlsURL(forRelativePath: path).appendingPathComponent("0-4000000-ABC")
        try FileManager.default.createDirectory(at: stream, withIntermediateDirectories: true)
        try Data(StreamPackageFixture.initSegment).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
        for n in 0..<3 {
            try Data(StreamPackageFixture.segment(audioStart: Int64(n) * 141 * 1024, frames: 141))
                .write(to: stream.appendingPathComponent("(\(n * 3))_(0)_(3.003).frag"))
        }
        return path
    }

    /// It was noted as whole, and never looked at again.
    func testAStreamThatCannotBeReadIsNotCalledWhole() async throws {
        let id = newId()
        let path = try emptyPackage()
        let folder = folder(id) {
            $0.transport = .hls
            $0.hlsPath = path
        }
        for n in 1...DownloadRepair.Note.maxTries {
            let looked = await DownloadRepair.mend(id)
            let note = try XCTUnwrap(looked)
            XCTAssertEqual(note.unread, true)
            XCTAssertEqual(note.tries, n)
            XCTAssertEqual(note.isSettled, n == DownloadRepair.Note.maxTries, "looked at again, and not for ever")
        }
        XCTAssertEqual(DownloadRepair.note(in: folder)?.unread, true)
        XCTAssertNil(manager.record(for: id)?.fault, "not a reason to have it made again")
    }

    func testAStreamWithNothingMissingIsNotedAsLookedOver() async throws {
        let id = newId()
        let path = try wholePackage()
        let folder = folder(id) {
            $0.transport = .hls
            $0.hlsPath = path
        }
        XCTAssertNil(DownloadRepair.note(in: folder))
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.version, DownloadRepair.version)
        XCTAssertEqual(note.mended, 0)
        XCTAssertEqual(note.left, 0)
        XCTAssertNil(note.unread)
        XCTAssertTrue(note.isSettled)
        let kept = try XCTUnwrap(DownloadRepair.note(in: folder), "kept beside it, so it is looked over once")
        XCTAssertEqual(kept.left, 0)
        XCTAssertEqual(kept.version, DownloadRepair.version)
        XCTAssertTrue(names(in: folder).contains(DownloadRepair.fileName))
    }

    func testOnlyAFinishedStreamOfThisAccountIsLookedOver() async throws {
        let path = try emptyPackage()
        let file = newId(), unfinished = newId(), theirs = newId()
        seed(file, .complete) { $0.fileName = "Film.mp4" }
        seed(unfinished, .error) { $0.hlsPath = path }
        seed(theirs, .complete) {
            $0.hlsPath = path
            $0.ownerUserId = "someone-else"
        }
        for id in [file, unfinished, theirs, newId()] {
            let note = await DownloadRepair.mend(id)
            XCTAssertNil(note, "worth another try some other time, and nothing written now")
            XCTAssertNil(DownloadRepair.note(in: DownloadManager.folderPath(for: id)))
        }
    }

    func testTheSweepLooksOverEachFinishedStreamOnce() async throws {
        let first = newId(), second = newId(), film = newId()
        for id in [first, second] {
            let path = try emptyPackage()
            seed(id, .complete) {
                $0.transport = .hls
                $0.hlsPath = path
            }
        }
        seed(film, .complete) { $0.fileName = "Film.mp4" }
        DownloadRepair.sweep()
        DownloadRepair.sweep()   // waits for the one that is running
        await waitUntil("both streams have been looked over") {
            [first, second].allSatisfy { DownloadRepair.note(in: DownloadManager.folderPath(for: $0)) != nil }
        }
        XCTAssertNil(DownloadRepair.note(in: DownloadManager.folderPath(for: film)), "a file download has no segments to mend")
    }

    func testANoteFromBeforeTriesWereCountedIsNotTriedAgain() throws {
        let old = Data(#"{"version":1,"mended":0,"left":1}"#.utf8)
        let note = try JSONDecoder().decode(DownloadRepair.Note.self, from: old)
        XCTAssertEqual(note.tries, DownloadRepair.Note.maxTries, "those builds tried on every launch")
        XCTAssertFalse(note.worthAnotherTry)
    }

    func testOnlyASegmentTheServerCouldNotBeAskedForIsTriedAgainAndOnlyAFewTimes() {
        typealias Note = DownloadRepair.Note
        let v = DownloadRepair.version
        XCTAssertFalse(Note(version: v, mended: 0, left: 0, tries: 1).worthAnotherTry, "nothing missing")
        XCTAssertFalse(Note(version: v, mended: 0, left: 1, noBetter: 1, tries: 1).worthAnotherTry,
                       "the server sent it again no better; another encode would say the same")
        XCTAssertTrue(Note(version: v, mended: 0, left: 1, noBetter: 0, tries: 1).worthAnotherTry,
                      "the server could not be asked")
        XCTAssertFalse(Note(version: v, mended: 0, left: 1, noBetter: 0, tries: Note.maxTries).worthAnotherTry)
    }

    func testTheSweepLeavesAStreamAlreadyGivenUpOn() async throws {
        let givenUp = newId(), fresh = newId()
        for id in [givenUp, fresh] {
            let path = try emptyPackage()
            seed(id, .complete) {
                $0.transport = .hls
                $0.hlsPath = path
            }
        }
        let folder = DownloadManager.folderPath(for: givenUp)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"version":\#(DownloadRepair.version),"mended":0,"left":1,"noBetter":1,"tries":1}"#.utf8)
            .write(to: folder.appendingPathComponent(DownloadRepair.fileName))
        DownloadRepair.sweep()
        await waitUntil("the other stream has been looked over") {
            DownloadRepair.note(in: DownloadManager.folderPath(for: fresh)) != nil
        }
        // Whichever order the two came in, the sweep has reached both by now.
        // Looked over again, the empty package would have been noted as whole.
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(DownloadRepair.note(in: folder)?.left, 1, "not asked for again")
    }

    func testAHoleLeftByTheOlderMendingIsLookedOverAgainAndAWholeStreamIsNot() throws {
        func note(_ json: String) throws -> DownloadRepair.Note {
            try JSONDecoder().decode(DownloadRepair.Note.self, from: Data(json.utf8))
        }
        XCTAssertFalse(try note(#"{"version":1,"mended":0,"left":2,"noBetter":2,"tries":1}"#).isSettled,
                       "version 1 only asked for the segment before the hole")
        XCTAssertFalse(try note(#"{"version":2,"mended":0,"left":0,"noBetter":0,"tries":1}"#).isSettled,
                       "called whole by a check that did not read the segments through")
        let now = DownloadRepair.version
        XCTAssertTrue(try note(#"{"version":\#(now),"mended":0,"left":2,"noBetter":2,"tries":1}"#).isSettled)
        XCTAssertFalse(try note(#"{"version":\#(now),"mended":0,"left":2,"noBetter":0,"tries":1}"#).isSettled)
    }
}

// MARK: - Mended from the server

/// The whole of a mend: what is asked for, in what order, and what the
/// package holds afterwards. The server here answers as Jellyfin was measured
/// to: the first segment of an encode has no sound for its first half second,
/// the ones after it are whole.
@MainActor
final class DownloadRepairServerTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private static let length = Int64(141 * 1024)
    private static let lost = Int64(21 * 1024)

    override func setUp() async throws {
        try await super.setUp()
        // The mend fetches through the session for single requests, which
        // keeps nothing (Core/NetworkPrivacy.swift).
        NetworkPrivacy.testAnswer(through: [StubURLProtocol.self])
    }

    override func tearDown() async throws {
        NetworkPrivacy.testAnswer(through: nil)
        try await super.tearDown()
    }

    private func segment(_ n: Int, short: Bool) -> Data {
        let start = Int64(n) * Self.length
        // The picture is all there, as it is in the server's.
        return Data(short ? StreamPackageFixture.segment(audioStart: start + Self.lost, frames: 120, picture: start..<(start + Self.length))
                          : StreamPackageFixture.segment(audioStart: start, frames: 141))
    }

    /// A finished download of `count` segments, those in `short` the first of
    /// a restarted encode, from the server the test is signed in to.
    private func download(_ count: Int, short: Set<Int>) throws -> (id: String, package: URL) {
        let package = AppDirectory.url(.cachesDirectory)
            .appendingPathComponent("DownloadRepairServerTests-\(UUID().uuidString).movpkg", isDirectory: true)
        let stream = package.appendingPathComponent("0-4000000-ABC")
        try FileManager.default.createDirectory(at: stream, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try Data(StreamPackageFixture.initSegment).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
        let server = try XCTUnwrap(prefs.session?.server)
        var index = "<StreamInfo><MediaSegments>"
        for n in 0..<count {
            let data = segment(n, short: short.contains(n)), name = "(\(n * 3))_(0)_(3.003).frag"
            try data.write(to: stream.appendingPathComponent(name))
            index += #"<SEG Dur="3.0" Len="\#(data.count)" Off="0" PATH="\#(name)" SeqNum="\#(n)" URL="\#(server)/hls1/main/\#(n).mp4?PlaySessionId=old&amp;api_key=old"></SEG>"#
        }
        try (index + "</MediaSegments></StreamInfo>")
            .write(to: stream.appendingPathComponent(PackageIndex.fileName), atomically: true, encoding: .utf8)
        let id = newId()
        seed(id, .complete) {
            $0.transport = .hls
            $0.hlsPath = DownloadManager.homeRelativePath(package)
        }
        return (id, package)
    }

    private func serve(_ range: ClosedRange<Int>) {
        for n in range {
            StubURLProtocol.stub("/hls1/main/\(n).mp4", .init(body: segment(n, short: n == range.lowerBound)))
        }
    }

    private var asked: [String] {
        StubURLProtocol.requests.compactMap { $0.url?.path }.filter { $0.hasPrefix("/hls1/") }
            .map { String($0.dropFirst("/hls1/main/".count).dropLast(".mp4".count)) }
    }

    func testTwoRestartsInARowAreMendedFromOneEncodeStartedASegmentEarly() async throws {
        // "Dad Weed", 2026-12-18: killed at one segment, refused at the next.
        let (id, package) = try download(7, short: [3, 4])
        XCTAssertEqual(StreamSeams.cutShort(in: package).count, 2)
        serve(1...4)
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.mended, 2)
        XCTAssertEqual(note.left, 0)
        XCTAssertEqual(StreamSeams.cutShort(in: package), [])
        XCTAssertEqual(asked, ["1", "2", "3", "4"], "in order, each once, from a segment before the one that may be short")
        let sessions = Set(StubURLProtocol.requests.filter { $0.url?.path.hasPrefix("/hls1/") == true }.compactMap {
            URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "PlaySessionId" }?.value
        })
        XCTAssertEqual(sessions.count, 1)
        XCTAssertFalse(sessions.contains("old"))
    }

    /// Cut off part-way, and saved with no sound: neither shows where the
    /// segments meet, and each is fetched again from one segment early.
    func testDamagedSegmentsAreFetchedAgain() async throws {
        let (id, package) = try download(9, short: [])
        let stream = package.appendingPathComponent("0-4000000-ABC")
        let whole = segment(3, short: false)
        try whole.prefix(whole.count - 1000).write(to: stream.appendingPathComponent("(9)_(0)_(3.003).frag"))
        try Data(whole.prefix(40)).write(to: stream.appendingPathComponent("(18)_(0)_(3.003).frag"))
        XCTAssertEqual(StreamSeams.damaged(in: package).count, 2)
        XCTAssertEqual(StreamSeams.cutShort(in: package), [], "nothing to see where they meet")
        serve(2...3)
        serve(5...6)
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.mended, 2)
        XCTAssertEqual(note.left, 0)
        XCTAssertTrue(note.isSettled)
        XCTAssertEqual(StreamSeams.damaged(in: package), [])
        XCTAssertEqual(asked, ["2", "3", "5", "6"])
    }

    /// The server sends the same damage again: kept as it was, and not asked
    /// for on every launch.
    func testADamagedCopyDoesNotReplaceADamagedSegment() async throws {
        let (id, package) = try download(5, short: [])
        let file = package.appendingPathComponent("0-4000000-ABC/(9)_(0)_(3.003).frag")
        let cut = segment(3, short: false).dropLast(1000)
        try Data(cut).write(to: file)
        serve(2...2)
        StubURLProtocol.stub("/hls1/main/3.mp4", .init(body: Data(cut.dropLast(10))))
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.left, 1)
        XCTAssertEqual(note.noBetter, 1)
        XCTAssertTrue(note.isSettled)
        XCTAssertEqual(try Data(contentsOf: file), Data(cut))
    }

    func testFinishingAndTheSweepTogetherMendItOnce() async throws {
        let (id, _) = try download(5, short: [3])
        serve(1...3)
        async let first = DownloadRepair.mend(id)
        async let second = DownloadRepair.mend(id)
        DownloadRepair.sweep()
        let notes = await [first, second]
        XCTAssertEqual(notes.compactMap { $0?.tries }, [1, 1], "one look, and both told of it")
        XCTAssertEqual(notes.compactMap { $0?.mended }, [1, 1])
        await letCallbacksLand()
        XCTAssertEqual(asked, ["1", "2", "3"])
    }

    private func change(_ id: String, _ how: (inout DownloadRecord) -> Void) throws {
        var record = try XCTUnwrap(manager.record(for: id))
        how(&record)
        manager.seedForTests(record)
    }

    /// Take segments out of a package as if the system had never saved them.
    private func remove(_ segments: [Int], from package: URL) throws {
        for n in segments {
            try FileManager.default.removeItem(at: package.appendingPathComponent("0-4000000-ABC/(\(n * 3))_(0)_(3.003).frag"))
        }
    }

    /// A copy for the new encode to be asked under, as a real download has.
    private func giveSource(_ id: String) throws {
        let server = try XCTUnwrap(prefs.session?.server)
        try change(id) { $0.sourceURL = "\(server)/Videos/x/master.m3u8?VideoCodec=h264&PlaySessionId=old" }
    }

    /// Segments never saved and never listed either: the server's list
    /// skips their stretch, so there is no address to ask a segment at a
    /// time. Only that has the download made again.
    private func unlist(_ segments: [Int], from package: URL) throws {
        try remove(segments, from: package)
        let indexFile = package.appendingPathComponent("0-4000000-ABC/\(PackageIndex.fileName)")
        var index = try String(contentsOf: indexFile, encoding: .utf8)
        for n in segments {
            let path = "(\(n * 3))_(0)_(3.003).frag"
            let tag = try XCTUnwrap(index.range(of: #"<SEG [^>]*PATH="\#(NSRegularExpression.escapedPattern(for: path))"[^>]*></SEG>"#,
                                                options: .regularExpression))
            index.removeSubrange(tag)
        }
        try index.write(to: indexFile, atomically: true, encoding: .utf8)
    }

    /// AVPlayer refuses it though every check reads it as whole ("Cannot
    /// open", 2026-12-21): put down to be made again, and reading it through
    /// once more does not take that back.
    func testADownloadThatWontOpenIsPutDownToBeMadeAgain() async throws {
        let (id, _) = try download(9, short: [])
        XCTAssertTrue(DownloadRepair.noteWontOpen(id))
        XCTAssertEqual(manager.record(for: id)?.fault, DownloadRepair.wontOpen)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.left, 0, "whole, as far as can be read")
        XCTAssertEqual(manager.record(for: id)?.fault, DownloadRepair.wontOpen)
        XCTAssertEqual(manager.record(for: id)?.status, .complete, "kept until there is another")
    }

    /// One more copy, not one after another for as long as it is tapped.
    func testASecondCopyThatWontOpenIsNotMadeAgain() {
        let id = newId()
        seed(id, .complete) {
            $0.transport = .hls
            $0.fetchedAgain = true
        }
        XCTAssertFalse(DownloadRepair.noteWontOpen(id))
        XCTAssertNil(manager.record(for: id)?.fault)
    }

    /// A plain file has a way of its own (`verifyAndComplete`).
    func testAPlainFileThatWontOpenIsLeftToItsOwnWay() {
        let id = newId()
        seed(id, .complete)
        XCTAssertFalse(DownloadRepair.noteWontOpen(id))
        XCTAssertNil(manager.record(for: id)?.fault)
    }

    func testWhyItIsDownloadedAgainIsSaid() {
        var record = record(newId())
        record.fetchedAgain = true
        XCTAssertEqual(record.fixingNote, "Part of the first copy was missing — downloading it again")
        record.remadeFor = DownloadRepair.wontOpen
        XCTAssertEqual(record.fixingNote, "The first copy wouldn\u{2019}t open — downloading it again")
    }

    /// An HDR download opened while the screen is recorded is refused with
    /// the same "Cannot open", and the copy is a good one: it was thrown away
    /// and downloaded again (2026-12-21).
    func testAnHDRDownloadTheScreenCantBeGivenIsKept() throws {
        let (id, _) = try download(9, short: [])
        XCTAssertFalse(DownloadRepair.noteWontOpen(id, displayRefused: true))
        XCTAssertNil(manager.record(for: id)?.fault)
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
    }

    func testARefusalForTheScreenIsToldFromABadCopy() {
        // As the phone gave it.
        let under = NSError(domain: "CoreMediaErrorDomain", code: -17223)
        let screen = NSError(domain: AVFoundationErrorDomain, code: -11868, userInfo: [NSUnderlyingErrorKey: under])
        XCTAssertTrue(AVEngine.isDisplayRefusal(screen))
        XCTAssertTrue(AVEngine.isDisplayRefusal(NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: screen])))
        XCTAssertFalse(AVEngine.isDisplayRefusal(NSError(domain: AVFoundationErrorDomain, code: -11829)))
        XCTAssertFalse(AVEngine.isDisplayRefusal(NSError(domain: "CoreMediaErrorDomain", code: -11868)))
        XCTAssertFalse(AVEngine.isDisplayRefusal(nil))
    }

    #if !os(tvOS)
    func testWhatIsSaidOfADownloadThatWontOpen() {
        let bad = EngineFailure(message: "Cannot open", duringPlayback: false, isSessionLoss: false)
        XCTAssertTrue(PlayerModel.wontOpenWords(bad, again: true).error.contains("downloaded again when the server"))
        XCTAssertEqual(PlayerModel.wontOpenWords(bad, again: false).error, "Cannot open")
        var screen = bad
        screen.isDisplayRefusal = true
        let words = PlayerModel.wontOpenWords(screen, again: false)
        for said in [words.error, words.toast] {
            XCTAssertTrue(said.contains("recorded or mirrored"), said)
            XCTAssertFalse(said.contains("downloaded again"), said)
        }
        XCTAssertTrue(words.toast.contains("playing from the server"))
    }
    #endif

    /// "Cannot open" alone left nothing to go on.
    func testAFailureIsLoggedWithTheCodesUnderIt() {
        let under = NSError(domain: "CoreMediaErrorDomain", code: -16913)
        let error = NSError(domain: "AVFoundationErrorDomain", code: -11829, userInfo: [NSUnderlyingErrorKey: under])
        XCTAssertEqual(AVEngine.codes(of: error), "AVFoundationErrorDomain -11829 < CoreMediaErrorDomain -16913")
        XCTAssertEqual(AVEngine.codes(of: nil), "none")
    }

    /// Segments the index names that were never saved are fetched from the
    /// addresses it kept for them, in order from one early, and put in.
    func testSegmentsNeverSavedAreFetchedFromTheirAddresses() async throws {
        let (id, package) = try download(9, short: [])
        try remove([3, 4, 5, 6], from: package)
        XCTAssertEqual(StreamSeams.absent(in: package).count, 4)
        XCTAssertEqual(StreamSeams.examine(package).map(StreamSeams.unaskable), 0, "the index names them")
        serve(2...6)
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.mended, 4)
        XCTAssertEqual(note.left, 0)
        XCTAssertEqual(asked, ["2", "3", "4", "5", "6"])
        XCTAssertEqual(StreamSeams.absent(in: package), [])
        XCTAssertEqual(StreamSeams.examine(package).map(StreamSeams.faults), [])
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.status, .complete, "fixed in place, not made again")
        XCTAssertNil(record.fault)
        XCTAssertNil(record.fetchedAgain)
    }

    /// A segment from an encode that had the time wrong — what plays as a
    /// stretch twice over — is fetched again and put where it belongs.
    func testASegmentOutOfPlaceIsFetchedAgainAndPutRight() async throws {
        let (id, package) = try download(9, short: [])
        try segment(2, short: false).write(to: package.appendingPathComponent("0-4000000-ABC/(15)_(0)_(3.003).frag"))
        let read = try XCTUnwrap(StreamSeams.examine(package))
        XCTAssertEqual(StreamSeams.astray(read).map(\.file.lastPathComponent), ["(15)_(0)_(3.003).frag"])
        XCTAssertTrue(StreamSeams.faults(read).contains { if case .repeated = $0 { true } else { false } })
        XCTAssertEqual(StreamSeams.unaskable(read), 0)
        serve(4...5)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.mended, 1)
        XCTAssertEqual(asked, ["4", "5"])
        XCTAssertEqual(StreamSeams.examine(package).map(StreamSeams.faults), [])
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        XCTAssertNil(manager.record(for: id)?.fault)
    }

    /// A film sent without re-encoding is cut at its own key frames, two
    /// seconds from where the list says at some joins. Nothing is missing, so
    /// nothing is fetched; one of the pair replaced by a copy cut at its named
    /// place took two seconds of film out ("FX Long Remux Multitrack",
    /// 2026-12-20).
    func testACutMadeElsewhereWithNothingMissingIsLeftAlone() async throws {
        let (id, package) = try download(9, short: [])
        let stream = package.appendingPathComponent("0-4000000-ABC")
        let early: Int64 = 94 * 1024
        let four = Data(StreamPackageFixture.segment(audioStart: 4 * Self.length, frames: 141 - 94))
        let five = Data(StreamPackageFixture.segment(audioStart: 5 * Self.length - early, frames: 141 + 94))
        let file = stream.appendingPathComponent("(15)_(0)_(3.003).frag")
        try four.write(to: stream.appendingPathComponent("(12)_(0)_(3.003).frag"))
        try five.write(to: file)
        let read = try XCTUnwrap(StreamSeams.examine(package))
        XCTAssertEqual(StreamSeams.astray(read), [])
        XCTAssertEqual(StreamSeams.faults(read), [])
        serve(0...8)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.isSettled, true)
        XCTAssertEqual(asked, [], "nothing is wrong with it")
        // And were one ever asked for, it is not torn from its neighbours.
        XCTAssertFalse(StreamSeams.place(file, with: segment(5, short: false)))
        XCTAssertEqual(try Data(contentsOf: file), five)
    }

    /// Several side by side from an encode with the time wrong join each
    /// other without a gap: every one is still put right.
    func testARunOfSegmentsOutOfPlaceIsAllPutRight() async throws {
        let (id, package) = try download(12, short: [])
        let stream = package.appendingPathComponent("0-4000000-ABC")
        for n in 5...7 { try segment(n - 3, short: false).write(to: stream.appendingPathComponent("(\(n * 3))_(0)_(3.003).frag")) }
        XCTAssertEqual(StreamSeams.examine(package).map { StreamSeams.astray($0).count }, 3)
        serve(4...7)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.mended, 3)
        XCTAssertEqual(StreamSeams.examine(package).map(StreamSeams.faults), [])
    }

    /// The server sends the same again: that is how it makes it. Kept, and
    /// not made again.
    func testASegmentOutOfPlaceThatComesBackTheSameIsKept() async throws {
        let (id, package) = try download(9, short: [])
        let wrong = segment(2, short: false)
        try wrong.write(to: package.appendingPathComponent("0-4000000-ABC/(15)_(0)_(3.003).frag"))
        serve(4...4)
        StubURLProtocol.stub("/hls1/main/5.mp4", .init(body: wrong))
        try giveSource(id)
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.noBetter, 1)
        XCTAssertTrue(note.isSettled)
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        XCTAssertNil(manager.record(for: id)?.fault)
    }

    /// A copy that sits no nearer its place is refused, and one that is
    /// itself cut off.
    func testACopyIsPutInOnlyWhereItBelongs() throws {
        let (_, package) = try download(9, short: [])
        let file = package.appendingPathComponent("0-4000000-ABC/(15)_(0)_(3.003).frag")
        let wrong = segment(2, short: false)
        try wrong.write(to: file)
        XCTAssertFalse(StreamSeams.place(file, with: segment(3, short: false)), "still a second off")
        XCTAssertFalse(StreamSeams.place(file, with: segment(5, short: false).dropLast(500)), "cut off")
        XCTAssertEqual(try Data(contentsOf: file), wrong)
        XCTAssertTrue(StreamSeams.place(file, with: segment(5, short: false)))
    }

    func testAStretchNoPartIsNamedForIsDownloadedAgain() async throws {
        let (id, package) = try download(9, short: [])
        try giveSource(id)
        defer { manager.delete(id) }
        try unlist([3, 4, 5, 6], from: package)
        XCTAssertEqual(StreamSeams.absent(in: package), [])
        XCTAssertEqual(StreamSeams.examine(package).map(StreamSeams.unaskable), 1)
        let kept = manager.record(for: id)?.hlsPath
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.isSettled, true)
        XCTAssertEqual(asked, [], "nothing to be had a segment at a time")
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertNotEqual(record.status, .complete)
        XCTAssertTrue(manager.isQueuedOrRunning(id))
        XCTAssertEqual(record.fetchedAgain, true)
        XCTAssertTrue(record.isFixing)
        XCTAssertEqual(record.fixingNote, "Part of the first copy was missing — downloading it again")
        XCTAssertNil(record.fault)
        XCTAssertNil(record.hlsPath)
        XCTAssertFalse(record.sourceURL.contains("PlaySessionId=old"))
        XCTAssertTrue(record.sourceURL.contains("PlaySessionId="))
        XCTAssertEqual(record.keptPath, kept)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path), "the only copy, until the new one is in")
        XCTAssertNil(DownloadRepair.note(in: DownloadManager.folderPath(for: id)), "the new copy is checked in its turn")
    }

    /// Being made again, the damaged copy still here beside it.
    private func beingMadeAgain() async throws -> (id: String, package: URL) {
        let (id, package) = try download(9, short: [])
        try giveSource(id)
        try unlist([3, 4, 5, 6], from: package)
        _ = await DownloadRepair.mend(id)
        // This server has no stream to send, so a new copy begun may already
        // have been put off and the old one put back. Begun again here,
        // nothing has had the time to.
        if manager.record(for: id)?.status == .complete { manager.downloadAgain(id) }
        XCTAssertNotEqual(manager.record(for: id)?.status, .complete)
        return (id, package)
    }

    private func assertIsBack(_ id: String, _ package: URL, file: StaticString = #filePath, line: UInt = #line) {
        let record = manager.record(for: id)
        XCTAssertEqual(record?.status, .complete, file: file, line: line)
        XCTAssertEqual(record?.hlsPath, DownloadManager.homeRelativePath(package), file: file, line: line)
        XCTAssertNil(record?.keptPath, file: file, line: line)
        XCTAssertFalse(manager.isQueuedOrRunning(id), file: file, line: line)
        XCTAssertNotNil(record.flatMap(manager.mediaURL(for:)), "and it plays", file: file, line: line)
    }

    func testStoppingTheNewCopyBringsBackTheOld() async throws {
        let (id, package) = try await beingMadeAgain()
        manager.cancel(id)
        assertIsBack(id, package)
        XCTAssertNil(manager.record(for: id)?.fetchedAgain, "no second copy came")
        XCTAssertEqual(manager.record(for: id)?.keptAsIs, true, "stopped by hand: kept as it is")
        XCTAssertNil(manager.record(for: id)?.fault)
        XCTAssertFalse(manager.downloadAgain(id), "and not begun again behind their back")
        let (other, second) = try await beingMadeAgain()
        manager.cancelQueued(other)
        assertIsBack(other, second)
    }

    func testANewCopyThatFailsBringsBackTheOld() async throws {
        let (id, package) = try download(5, short: [])
        try change(id) {
            $0.keptPath = $0.hlsPath
            $0.hlsPath = nil
            $0.fetchedAgain = true
            $0.remadeFor = "About 12 seconds missing at 0:09"
            $0.status = .error
            $0.errorMessage = "This device is out of space"
        }
        await waitUntil("the old copy is back") { self.manager.record(for: id)?.status == .complete }
        assertIsBack(id, package)
        XCTAssertNil(manager.record(for: id)?.errorMessage)
        // Not "fetched again": none was. Its fault stays, to be begun again
        // (DownloadRepairResilienceTests).
        XCTAssertNil(manager.record(for: id)?.fetchedAgain)
        XCTAssertEqual(manager.record(for: id)?.fault, "About 12 seconds missing at 0:09")
    }

    /// The server gone part-way through: the old copy is there to watch
    /// meanwhile, and may be made again another time.
    func testTheServerGoingBringsBackTheOldAndItMayBeMadeAgain() async throws {
        let (id, package) = try await beingMadeAgain()
        manager.connectivityChanged(online: false)
        assertIsBack(id, package)
        XCTAssertNil(manager.record(for: id)?.fetchedAgain)
    }

    /// What a new copy has fetched so far: a package of its own, on the
    /// record as the system tells of it when the transfer starts.
    private func begun(_ id: String, fraction: Double) throws -> String {
        let partial = AppDirectory.url(.cachesDirectory)
            .appendingPathComponent("DownloadRepairServerTests-new-\(UUID().uuidString).movpkg", isDirectory: true)
        try FileManager.default.createDirectory(at: partial.appendingPathComponent("0-4000000-NEW"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: partial) }
        let path = DownloadManager.homeRelativePath(partial)
        try change(id) {
            $0.partialPath = path
            $0.loadedFraction = fraction
        }
        return path
    }

    private func isOnDisk(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: DownloadManager.hlsURL(forRelativePath: path).path)
    }

    /// The server gone twice in the middle of a film: each time the old copy
    /// is there to watch, and the new one goes on from what it had — started
    /// from nothing each time, on a line that comes and goes it never ended.
    func testTheServerGoingTwiceCarriesOnFromWhatWasFetched() async throws {
        let (id, package) = try await beingMadeAgain()
        let partial = try begun(id, fraction: 0.4)
        manager.connectivityChanged(online: false)
        assertIsBack(id, package)
        var record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.remadePath, partial)
        XCTAssertTrue(isOnDisk(partial), "what it had fetched is kept")
        XCTAssertNotNil(record.fault, "still to be made again, with no need to read the old copy through for it")
        XCTAssertEqual(record.remakeTries, 1)

        XCTAssertTrue(manager.downloadAgain(id))
        record = try XCTUnwrap(manager.record(for: id))
        XCTAssertNotEqual(record.status, .complete)
        XCTAssertEqual(record.partialPath, partial, "from where it was")
        XCTAssertEqual(record.keptPath, DownloadManager.homeRelativePath(package))
        XCTAssertTrue(record.sourceURL.contains("PlaySessionId="))
        let session = record.sourceURL

        try change(id) { $0.loadedFraction = 0.7 }
        manager.connectivityChanged(online: false)
        assertIsBack(id, package)
        record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.remadePath, partial)
        XCTAssertEqual(record.remakeTries, 1, "further on than last time: not the same try again")
        XCTAssertTrue(manager.downloadAgain(id))
        XCTAssertEqual(manager.record(for: id)?.partialPath, partial)
        XCTAssertEqual(manager.record(for: id)?.sourceURL, session, "the same encode's, to go on from")
    }

    /// Put off again and again with nothing more fetched, that go at it is
    /// given up: the old copy back, what the new one had thrown away. The
    /// fault stays for another go from the start, a few times at most.
    func testANewCopyThatGetsNoFurtherIsGivenUp() async throws {
        let (id, package) = try await beingMadeAgain()
        let partial = try begun(id, fraction: 0.4)
        for n in 1..<DownloadManager.mostRemakes {
            manager.connectivityChanged(online: false)
            XCTAssertEqual(manager.record(for: id)?.remakeTries, n)
            XCTAssertTrue(manager.downloadAgain(id), "try \(n)")
            try change(id) { $0.loadedFraction = 0.4 }
        }
        manager.connectivityChanged(online: false)
        assertIsBack(id, package)
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertNil(record.fetchedAgain, "no second copy came of it")
        XCTAssertNotNil(record.fault, "still wanting")
        XCTAssertEqual(record.remakeRounds, 1)
        XCTAssertNil(record.keptAsIs)
        XCTAssertNil(record.remadePath)
        XCTAssertNil(record.remakeTries)
        XCTAssertFalse(isOnDisk(partial))
    }

    /// Downloads paused while a film is being made again: the old copy can
    /// be watched for as long as the pause lasts, and the new one goes on
    /// after it. Left in the queue it was neither, and nothing played.
    func testPausingBringsBackTheOldAndTheNewGoesOnAfter() async throws {
        let (id, package) = try await beingMadeAgain()
        let partial = try begun(id, fraction: 0.3)
        manager.setPaused(true)
        defer { manager.setPaused(false) }
        assertIsBack(id, package)
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.remadePath, partial)
        XCTAssertEqual(record.remakeTries ?? 0, 0, "nobody's failure")
        XCTAssertNotNil(record.fault)
        XCTAssertFalse(manager.downloadAgain(id), "not while paused")
        assertIsBack(id, package)

        manager.setPaused(false)
        XCTAssertTrue(manager.downloadAgain(id))
        XCTAssertEqual(manager.record(for: id)?.partialPath, partial)
    }

    /// The same on cellular with downloads kept to Wi-Fi.
    func testLosingWiFiBringsBackTheOldAndTheNewGoesOnAfter() async throws {
        let wiFiOnly = prefs.downloadsWiFiOnly
        defer {
            prefs.downloadsWiFiOnly = wiFiOnly
            manager.setRouteForTests(satisfied: true, cellularOnly: false)
        }
        prefs.downloadsWiFiOnly = true
        manager.setRouteForTests(satisfied: true, cellularOnly: false)
        let (id, package) = try await beingMadeAgain()
        let partial = try begun(id, fraction: 0.3)
        manager.setRouteForTests(satisfied: true, cellularOnly: true)
        assertIsBack(id, package)
        XCTAssertEqual(manager.record(for: id)?.remadePath, partial)
        XCTAssertEqual(manager.record(for: id)?.remakeTries ?? 0, 0)
        XCTAssertFalse(manager.downloadAgain(id))

        manager.setRouteForTests(satisfied: true, cellularOnly: false)
        XCTAssertTrue(manager.downloadAgain(id))
        XCTAssertEqual(manager.record(for: id)?.partialPath, partial)
    }

    /// With no room to start at once it is not begun: waiting its turn it
    /// was not the old copy any more, and could not be watched.
    func testItIsNotMadeAgainWhileItWouldOnlyWaitItsTurn() async throws {
        let limit = prefs.downloadConcurrency
        defer { prefs.downloadConcurrency = limit }
        prefs.downloadConcurrency = 1
        let (id, package) = try download(9, short: [])
        try giveSource(id)
        try change(id) { $0.fault = "About 12 seconds missing at 0:09" }
        let other = newId()
        seed(other, .error, type: "Movie")
        manager.retry(other)
        XCTAssertTrue(manager.isQueuedOrRunning(other))

        XCTAssertFalse(manager.downloadAgain(id))
        assertIsBack(id, package)
        XCTAssertFalse(isBegun(id))
        // Room: it is begun without anything else asking.
        manager.cancel(other)
        for _ in 0..<50 where !isBegun(id) { await letCallbacksLand() }
        XCTAssertTrue(isBegun(id))
        manager.cancel(id)
    }

    /// Kept: nothing is to be made again, and what a new copy had fetched
    /// has nothing to wait for.
    func testKeepingItAsItIsThrowsAwayTheNewCopyBegun() async throws {
        let (id, package) = try await beingMadeAgain()
        let partial = try begun(id, fraction: 0.4)
        manager.connectivityChanged(online: false)
        manager.noteFault(nil, in: id)
        assertIsBack(id, package)
        XCTAssertNil(manager.record(for: id)?.remadePath)
        XCTAssertFalse(isOnDisk(partial))
    }

    /// Deleted while the old copy is back: what the new one had goes too.
    func testDeletingTakesTheNewCopyBegun() async throws {
        let (id, package) = try await beingMadeAgain()
        let partial = try begun(id, fraction: 0.4)
        manager.connectivityChanged(online: false)
        manager.delete(id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
        XCTAssertFalse(isOnDisk(partial))
    }

    /// Started afresh while being made again — its stored request was for
    /// another sign-in — the record is built anew, and still knows of the
    /// copy it replaces: dropped, that copy sat on the device with nothing
    /// pointing at it and a failure had nothing to go back to.
    func testARecordBuiltAfreshStillHasTheCopyItReplaces() async throws {
        let (id, package) = try download(9, short: [])
        let kept = DownloadManager.homeRelativePath(package)
        try change(id) {
            $0.keptPath = kept
            $0.keptBytes = 1234
            $0.hlsPath = nil
            $0.fetchedAgain = true
            $0.status = .queued
        }
        XCTAssertTrue(manager.enqueue(item: film(id), quality: original))
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.status, .downloading)
        XCTAssertEqual(record.keptPath, kept)
        XCTAssertEqual(record.keptBytes, 1234)
        XCTAssertEqual(record.fetchedAgain, true)
        manager.cancel(id)
        assertIsBack(id, package)
    }

    /// "Fallout" S2E8, 2026-12-21: a conversion of 1,083 segments that had
    /// drifted three seconds from its list, and one piece an older build had
    /// fetched to the list's time — 2.9 s there twice before it, 2.9 s
    /// missing after. With the repeat cut out, the 110 good segments after
    /// the hole were each "out of place" beside a break, and were to be
    /// fetched one at a time; none of them has the missing stretch. It is
    /// made again, once.
    func testOneBreakInADriftedConversionHasItMadeAgainNotFetchedPieceByPiece() async throws {
        let (id, package) = try download(420, short: [])
        try giveSource(id)
        let stream = package.appendingPathComponent("0-4000000-ABC")
        // Every segment runs 0.008 s over its three: 2.4 s on by the 300th.
        let named: Int64 = 300 * 3 * 48000
        try Data(StreamPackageFixture.segment(audioStart: named, frames: 141))
            .write(to: stream.appendingPathComponent("(900)_(0)_(3.003).frag"))
        // The one before it as cutting the repeat out leaves it.
        let before = 299 * Self.length
        try Data(StreamPackageFixture.segment(audioStart: before, frames: UInt32((named - before) / 1024)))
            .write(to: stream.appendingPathComponent("(897)_(0)_(3.003).frag"))

        let read = try XCTUnwrap(StreamSeams.examine(package))
        XCTAssertEqual(StreamSeams.astray(read).count, 0, "not one of its good segments is to be fetched")
        XCTAssertEqual(StreamSeams.adrift(read), 1)
        XCTAssertTrue(StreamSeams.faults(read).contains { if case .missing(_, let seconds) = $0 { abs(seconds - 2.4) < 0.1 } else { false } })

        serve(295...305)
        for _ in 0..<DownloadRepair.Note.maxTries where !isBegun(id) {
            _ = await DownloadRepair.mend(id)
        }
        XCTAssertLessThan(asked.count, 12, "only what is beside the hole was asked for: \(asked)")
        // Begun at once, or as soon as there is room for it.
        for _ in 0..<50 where !isBegun(id) { await letCallbacksLand() }
        XCTAssertTrue(isBegun(id), "made again: \(manager.records.map { "\($0.status) \($0.fault ?? "-")" }), \(manager.queue.count) waiting")
    }

    /// A few segments out of place are still a piece gone astray; more than
    /// `longestRun` are how the title was made.
    func testOnlyAShortRunOutOfPlaceIsFetchedPieceByPiece() throws {
        for (count, fetched) in [(StreamSeams.longestRun, StreamSeams.longestRun), (StreamSeams.longestRun + 1, 0)] {
            let (_, package) = try download(30, short: [])
            let stream = package.appendingPathComponent("0-4000000-ABC")
            for n in 5..<(5 + count) {
                try segment(n - 3, short: false).write(to: stream.appendingPathComponent("(\(n * 3))_(0)_(3.003).frag"))
            }
            let read = try XCTUnwrap(StreamSeams.examine(package))
            XCTAssertEqual(StreamSeams.astray(read).count, fetched)
            XCTAssertEqual(StreamSeams.adrift(read), fetched == 0 ? 1 : 0)
        }
    }

    /// What build 28 cut wrongly can't be had a segment at a time — the
    /// frames either side were cut to fit each other — so it is made again.
    func testADownloadBuild28CutWronglyIsMadeAgain() async throws {
        let (id, package) = try download(9, short: [])
        try giveSource(id)
        // Segment 4's stretch, 12.032 s to 15.04 s, in 25 frames a second of
        // 1/16000 s: frames stored out of order, one taken from among them.
        let stored = StreamPackageFixture.stored(301..<376, mark: 1)
        var frames: [(frame: StreamPackageFixture.Frame, offset: Int32)] = []
        for (n, frame) in stored.enumerated() where frame.shown != 370 {
            let late: Int = frame.shown + 2 - 301 - n
            frames.append((frame, Int32(late * 640)))
        }
        let harmed = StreamPackageFixture.cutByBuild28(frames, decodedFrom: 301)
        // Ahead of what the segment had, whose sound is as good as any.
        let file = package.appendingPathComponent("0-4000000-ABC/(12)_(0)_(3.003).frag")
        try (Data(harmed) + (try Data(contentsOf: file))).write(to: file)
        let read = try XCTUnwrap(StreamSeams.examine(package))
        XCTAssertTrue(StreamSeams.faults(read).contains { if case .miscut = $0 { true } else { false } }, "\(StreamSeams.faults(read))")
        serve(0...8)
        for _ in 0..<DownloadRepair.Note.maxTries where !isBegun(id) {
            _ = await DownloadRepair.mend(id)
        }
        for _ in 0..<50 where !isBegun(id) { await letCallbacksLand() }
        XCTAssertTrue(isBegun(id), "made again")
    }

    func testDeletingWhileItIsMadeAgainTakesBoth() async throws {
        let (id, package) = try await beingMadeAgain()
        manager.delete(id)
        XCTAssertNil(manager.record(for: id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
    }

    /// Paused, or on cellular with Wi-Fi only, nothing is made again and
    /// nothing is asked for; it is seen to once that is over.
    func testNothingIsFetchedWhilePausedOrHeldForWiFi() async throws {
        let (id, package) = try download(5, short: [3])
        serve(1...3)
        let (gone, _) = try download(9, short: [])
        try giveSource(gone)
        try unlist([3, 4, 5, 6], from: DownloadManager.hlsURL(forRelativePath: try XCTUnwrap(manager.record(for: gone)?.hlsPath)))
        let wiFiOnly = prefs.downloadsWiFiOnly
        defer {
            prefs.downloadsWiFiOnly = wiFiOnly
            manager.setRouteForTests(satisfied: true, cellularOnly: false)
            manager.setPaused(false)
            manager.delete(gone)
        }
        prefs.downloadsWiFiOnly = true
        for held in [true, false] {
            if held { manager.setRouteForTests(satisfied: true, cellularOnly: true) } else { manager.setPaused(true) }
            let note = await DownloadRepair.mend(id)
            XCTAssertEqual(note?.tries, 0, "not a try")
            XCTAssertEqual(asked, [])
            XCTAssertFalse(manager.downloadAgain(gone))
            XCTAssertEqual(manager.record(for: gone)?.status, .complete)
            if held { manager.setRouteForTests(satisfied: true, cellularOnly: false) }
        }
        manager.setPaused(false)
        await waitUntil("fixed once let go") { StreamSeams.cutShort(in: package).isEmpty }
        XCTAssertEqual(asked, ["1", "2", "3"])
    }

    /// A package nothing can be read of opened when it finished. That it
    /// can't be read here is no reason to throw it away, at any try.
    func testAPackageThatCannotBeReadAtAnyTryIsKept() async throws {
        let (id, package) = try download(5, short: [])
        try giveSource(id)
        try Data("not a header".utf8).write(to: package.appendingPathComponent("0-4000000-ABC/(ABC)_(0).initfrag"))
        for _ in 0...DownloadRepair.Note.maxTries {
            let note = await DownloadRepair.mend(id)
            XCTAssertEqual(note?.unread, true)
            XCTAssertEqual(manager.record(for: id)?.status, .complete)
            XCTAssertNil(manager.record(for: id)?.fault)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
    }

    /// Damaged, with no list of its parts to ask by: that is made again.
    func testADamagedPackageWithNoListOfItsPartsIsDownloadedAgain() async throws {
        let (id, package) = try download(9, short: [])
        try giveSource(id)
        defer { manager.delete(id) }
        try remove([4], from: package)
        try Data("nothing".utf8).write(to: package.appendingPathComponent("0-4000000-ABC/\(PackageIndex.fileName)"))
        for _ in 0..<DownloadRepair.Note.maxTries { _ = await DownloadRepair.mend(id) }
        XCTAssertEqual(manager.record(for: id)?.fetchedAgain, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
    }

    /// Played before it was fixed, the joins kept from then had the player
    /// step over a hole that is no longer there.
    func testTheJoinsAreReadAgainOnceASegmentIsReplaced() async throws {
        let (id, package) = try download(5, short: [3])
        let before = await StreamSeams.seams(inPackage: package)
        XCTAssertEqual(before?.seams.count, 1)
        // As if killed right after the segment went in: nothing said to forget.
        let file = package.appendingPathComponent("0-4000000-ABC/(9)_(0)_(3.003).frag")
        try? await Task.sleep(for: .milliseconds(20))
        let hole = try XCTUnwrap(StreamSeams.cutShort(in: package).first)
        XCTAssertEqual(hole.next.lastPathComponent, file.lastPathComponent)
        XCTAssertTrue(StreamSeams.replaceNext(hole, with: segment(3, short: false)))
        let after = await StreamSeams.seams(inPackage: package)
        XCTAssertEqual(after?.seams.filter { $0.overlap < 0 }.count, 0)
        _ = id
    }

    /// The server makes it with other settings now: its segments fall on the
    /// same times and would not decode. None is put in.
    func testAPartFromADifferentEncodeIsTurnedDown() async throws {
        let (id, package) = try download(5, short: [3])
        let stream = package.appendingPathComponent("0-4000000-ABC"), server = try XCTUnwrap(prefs.session?.server)
        try Data(StreamPackageFixture.header(codec: "avc1", settings: [1, 2, 3])).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
        let indexFile = stream.appendingPathComponent(PackageIndex.fileName)
        let index = try String(contentsOf: indexFile, encoding: .utf8).replacingOccurrences(
            of: "<MediaSegments>",
            with: #"<ISEG Len="1" Off="0" PATH="(ABC)_(0).initfrag" SeqNum="0" URL="\#(server)/hls1/main/-1.mp4?PlaySessionId=old&amp;api_key=old"/><MediaSegments>"#)
        try index.write(to: indexFile, atomically: true, encoding: .utf8)
        serve(1...3)
        let before = try Data(contentsOf: stream.appendingPathComponent("(9)_(0)_(3.003).frag"))
        StubURLProtocol.stub("/hls1/main/-1.mp4", .init(body: Data(StreamPackageFixture.header(codec: "avc1", settings: [9, 9, 9]))))
        let note = await DownloadRepair.mend(id)
        XCTAssertEqual(note?.mended, 0)
        XCTAssertEqual(note?.noBetter, 1)
        XCTAssertEqual(try Data(contentsOf: stream.appendingPathComponent("(9)_(0)_(3.003).frag")), before)
        XCTAssertEqual(asked, ["1", "2", "-1"], "asked for only once the encode is under way")
        // The same way as before: in it goes.
        try FileManager.default.removeItem(at: DownloadManager.folderPath(for: id).appendingPathComponent(DownloadRepair.fileName))
        StubURLProtocol.stub("/hls1/main/-1.mp4", .init(body: Data(StreamPackageFixture.header(codec: "avc1", settings: [1, 2, 3], rate: 77))))
        let again = await DownloadRepair.mend(id)
        XCTAssertEqual(again?.mended, 1, "only its bit rate is another")
    }

    /// Killed between a segment and its line in the index.
    func testTheIndexIsPutRightAfterBeingKilledMidWay() async throws {
        let (id, package) = try download(5, short: [])
        let stream = package.appendingPathComponent("0-4000000-ABC"), indexFile = stream.appendingPathComponent(PackageIndex.fileName)
        let index = try String(contentsOf: indexFile, encoding: .utf8)
        let name = "(9)_(0)_(3.003).frag"
        let wrong = try XCTUnwrap(PackageIndex.index(index, settingLengthOf: name, to: 12))
        try wrong.write(to: indexFile, atomically: true, encoding: .utf8)
        let left = stream.appendingPathComponent(".mending-abc")
        try Data(count: 10).write(to: left)
        _ = await DownloadRepair.mend(id)
        XCTAssertEqual(try String(contentsOf: indexFile, encoding: .utf8), index)
        XCTAssertFalse(FileManager.default.fileExists(atPath: left.path))
    }

    /// Someone else's download first in the list says nothing of the rest.
    func testTheSweepGoesOnPastAnotherAccountsDownload() async throws {
        let (id, _) = try download(5, short: [])
        let (theirs, _) = try download(5, short: [])
        try change(theirs) { $0.ownerUserId = "someone-else" }
        DownloadRepair.sweep()
        await waitUntil("looked over") { DownloadRepair.note(in: DownloadManager.folderPath(for: id)) != nil }
        XCTAssertNil(DownloadRepair.note(in: DownloadManager.folderPath(for: theirs)))
    }

    /// A proxy answering for a server that is starting up is the server away.
    func testAServerStartingUpIsNotATry() async throws {
        let (id, _) = try download(5, short: [3])
        for status in [502, 503, 504] {
            for n in 1...3 { StubURLProtocol.stub("/hls1/main/\(n).mp4", .init(status: status)) }
            let note = await DownloadRepair.mend(id)
            XCTAssertEqual(note?.tries, 0)
        }
    }

    func testASecondCopyWithTheSameFaultIsNotMadeAgain() async throws {
        let (id, package) = try download(9, short: [])
        try giveSource(id)
        try change(id) { $0.fetchedAgain = true }
        try unlist([3, 4, 5, 6], from: package)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.isSettled, true)
        XCTAssertNil(manager.record(for: id)?.fault)
        XCTAssertEqual(manager.record(for: id)?.status, .complete, "kept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
    }

    /// Found wanting when it can't be made again: the fault waits on the
    /// record, the copy is kept, and the next sweep makes it again.
    func testAFaultThatCannotBeActedOnNowWaitsForTheSweep() async throws {
        let (id, package) = try download(9, short: [])
        // No address to ask a new encode of — as good as no server.
        try unlist([3, 4, 5, 6], from: package)
        _ = await DownloadRepair.mend(id)
        XCTAssertEqual(manager.record(for: id)?.fault, "About 12 seconds missing at 0:09")
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
        XCTAssertEqual(manager.finishingRecords.map(\.itemId), [id], "listed as waiting to be made again")
        XCTAssertEqual(FinishingRow.status(nil, fault: manager.record(for: id)?.fault),
                       "About 12 seconds missing at 0:09 — it will download again as soon as it can")

        try giveSource(id)
        defer { manager.delete(id) }
        DownloadRepair.sweep()
        // Begun. This server has no stream to send, so it may already have
        // been put off, the old copy back in its place (`putBackKept`).
        for _ in 0..<50 where !isBegun(id) { await letCallbacksLand() }
        XCTAssertTrue(isBegun(id))
    }

    /// A new copy was started: still on its way, or put off since.
    private func isBegun(_ id: String) -> Bool {
        manager.record(for: id).map { $0.keptPath != nil || $0.remakeTries != nil || $0.remakeRounds != nil } ?? false
    }

    /// With no server in reach the damaged copy is the only one there is.
    func testDownloadAgainTouchesNothingOffline() async throws {
        let (id, package) = try download(9, short: [])
        try unlist([3, 4, 5, 6], from: package)
        _ = await DownloadRepair.mend(id)
        try giveSource(id)
        StubURLProtocol.stub("/System/Info/Public", .init(error: .cannotConnectToHost))
        _ = await JellyfinClient.shared.checkOnline()
        JellyfinClient.shared.confirmOffline()
        XCTAssertTrue(JellyfinClient.shared.isOffline)
        XCTAssertFalse(manager.downloadAgain(id))
        XCTAssertNotNil(manager.record(for: id)?.fault)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
    }

    /// A download that has just finished is shown being checked, under
    /// Downloading, for long enough to be seen — and then goes.
    func testAFinishedDownloadIsShownBeingChecked() async throws {
        let (id, _) = try download(5, short: [])
        let mended = await DownloadRepair.mend(id, shown: true)
        XCTAssertNotNil(mended)
        XCTAssertEqual(manager.finishingSteps[id], .checking, "held up to be seen")
        XCTAssertEqual(manager.finishingRecords.map(\.itemId), [id])
        for _ in 0..<100 where manager.finishingSteps[id] != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(manager.finishingSteps[id])
        XCTAssertTrue(manager.finishingRecords.isEmpty)
    }

    /// The sweep's look at an older, whole download shows nothing.
    func testTheSweepsLookAtAWholeDownloadIsNotShown() async throws {
        let (id, _) = try download(5, short: [])
        _ = await DownloadRepair.mend(id)
        XCTAssertNil(manager.finishingSteps[id])
    }

    /// Fixing shows how many parts, and stays up while it is under way.
    func testFixingIsShownWithItsParts() async throws {
        let (id, _) = try download(7, short: [3, 4])
        serve(1...4)
        var seen: [DownloadManager.Finishing] = []
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                if let phase = manager.finishingSteps[id], seen.last != phase { seen.append(phase) }
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        _ = await DownloadRepair.mend(id, shown: true)
        watcher.cancel()
        XCTAssertEqual(seen.first, .checking)
        XCTAssertTrue(seen.contains(.fixing(parts: 2)), "\(seen)")
    }

    /// The server's own end is short of its list: asked for once, and nobody
    /// is sent to download a title that would come out the same.
    func testAnEndTheServerHasNoMoreOfIsNotOffered() async throws {
        let (id, package) = try download(5, short: [])
        let stub = Data(StreamPackageFixture.segment(audioStart: 2 * Self.length, frames: 30))
        for n in [3, 4] { try stub.write(to: package.appendingPathComponent("0-4000000-ABC/(\(n * 3))_(0)_(3.003).frag")) }
        XCTAssertNotNil(StreamSeams.examine(package)?.shortfall)
        // The stub in 3's place is out of place as well: fetched again first.
        serve(2...3)
        StubURLProtocol.stub("/hls1/main/4.mp4", .init(body: stub))
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.mended, 1)
        XCTAssertEqual(note.noBetter, 1)
        XCTAssertEqual(asked, ["2", "3", "4"], "forward through the encode, each once")
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        XCTAssertFalse(manager.record(for: id)?.fault?.contains("last") ?? false)
    }

    /// The server not reached in the middle of the fixing is the server
    /// gone, not an answer: it uses up none of the download's tries, and is
    /// asked again however many times that happens.
    func testAServerNotReachedIsNotATry() async throws {
        let (id, _) = try download(5, short: [3])
        for n in 1...3 { StubURLProtocol.stub("/hls1/main/\(n).mp4", .init(error: .cannotConnectToHost)) }
        for _ in 0..<(DownloadRepair.Note.maxTries + 1) {
            let note = await DownloadRepair.mend(id)
            XCTAssertEqual(note?.tries, 0)
            XCTAssertEqual(note?.isSettled, false)
        }
        serve(1...3)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.mended, 1)
        XCTAssertEqual(mended?.isSettled, true)
    }

    /// Stopped short with parts still to fetch, a download stays on the
    /// Downloads page as waiting, and is asked for again by itself once the
    /// server answers — not only at the next launch. Its row goes only when
    /// it is whole.
    func testAServerOutOfReachIsAskedAgainByItself() async throws {
        let saved = DownloadRepair.askAgainAfter
        DownloadRepair.askAgainAfter = [.milliseconds(100)]
        defer { DownloadRepair.askAgainAfter = saved }
        let (id, _) = try download(5, short: [3])
        for n in 1...3 { StubURLProtocol.stub("/hls1/main/\(n).mp4", .init(error: .cannotConnectToHost)) }
        _ = await DownloadRepair.mend(id, shown: true)
        XCTAssertEqual(manager.finishingSteps[id], .waiting(parts: 1))
        // Still out of reach a few times over: still waiting, no try spent.
        try await Task.sleep(for: .milliseconds(450))
        // In the middle of one of those goes it says so: the wait comes after.
        let back = Date().addingTimeInterval(3)
        while manager.finishingSteps[id] != .waiting(parts: 1), Date() < back { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(manager.finishingSteps[id], .waiting(parts: 1))
        serve(1...3)
        let end = Date().addingTimeInterval(10)
        while manager.finishingSteps[id] != nil, Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(manager.finishingSteps[id], "never fixed once the server was back")
        let note = await DownloadRepair.mend(id)
        XCTAssertEqual(note?.isSettled, true)
        XCTAssertEqual(note?.left, 0)
    }

    /// A server that answers, if only with an error, has had its try: not
    /// asked for ever.
    func testAServerThatAnswersWithAnErrorHasItsTries() async throws {
        let (id, _) = try download(5, short: [3])
        for n in 1...3 { StubURLProtocol.stub("/hls1/main/\(n).mp4", .init(status: 500)) }
        for n in 1...DownloadRepair.Note.maxTries {
            let note = await DownloadRepair.mend(id)
            XCTAssertEqual(note?.tries, n)
            XCTAssertEqual(note?.isSettled, n == DownloadRepair.Note.maxTries)
        }
        XCTAssertEqual(manager.record(for: id)?.status, .complete, "kept as it is")
    }

    func testAServerThatCannotBeAskedLeavesItForAnotherTry() async throws {
        let (id, package) = try download(5, short: [3])
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.left, 1)
        XCTAssertEqual(note.noBetter, 0)
        XCTAssertFalse(note.isSettled)
        XCTAssertEqual(StreamSeams.cutShort(in: package).count, 1, "and the package is as it was")
        XCTAssertNil(manager.record(for: id)?.fault, "it may yet be mended")
    }
}
#endif
