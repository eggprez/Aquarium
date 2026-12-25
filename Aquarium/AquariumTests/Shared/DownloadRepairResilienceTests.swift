//  The mending of a finished stream when things are not as it would like:
//  no server, no room, a player with the files in hand, a server that has
//  moved, a package that stops the look at it. `DownloadRepairServerTests`
//  (DownloadSidecarTests.swift) has the mending itself.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class DownloadRepairResilienceTests: DownloadTestCase {
    override var signedIn: Bool { true }

    private static let length = Int64(141 * 1024)
    private static let lost = Int64(21 * 1024)
    private var savedWaits: [Duration] = []

    override func setUp() async throws {
        try await super.setUp()
        NetworkPrivacy.testAnswer(through: [StubURLProtocol.self])
        savedWaits = DownloadRepair.askAgainAfter
        // Nothing asks again by itself unless a test wants it to.
        DownloadRepair.askAgainAfter = [.seconds(600)]
    }

    override func tearDown() async throws {
        DownloadRepair.askAgainAfter = savedWaits
        manager.freeBytesForTests = nil
        MusicPlayer.shared.heldForTests = []
        manager.setPaused(false)
        if JellyfinClient.shared.isOffline { await comeBack() }
        NetworkPrivacy.testAnswer(through: nil)
        try await super.tearDown()
    }

    // MARK: Fixtures

    private func segment(_ n: Int, short: Bool) -> Data {
        let start = Int64(n) * Self.length
        return Data(short ? StreamPackageFixture.segment(audioStart: start + Self.lost, frames: 120, picture: start..<(start + Self.length))
                          : StreamPackageFixture.segment(audioStart: start, frames: 141))
    }

    private func name(_ n: Int) -> String { "(\(n * 3))_(0)_(3.003).frag" }

    /// A package of `count` segments in the device's caches, those in
    /// `short` the first of a restarted encode, fetched from `base`.
    private func package(_ count: Int, short: Set<Int> = [], from base: String? = nil) throws -> URL {
        let package = AppDirectory.url(.cachesDirectory)
            .appendingPathComponent("DownloadRepairResilienceTests-\(UUID().uuidString).movpkg", isDirectory: true)
        let stream = package.appendingPathComponent("0-4000000-ABC")
        try FileManager.default.createDirectory(at: stream, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try Data(StreamPackageFixture.initSegment).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
        let server = try base ?? XCTUnwrap(prefs.session?.server)
        var index = "<StreamInfo><MediaSegments>"
        for n in 0..<count {
            let data = segment(n, short: short.contains(n))
            try data.write(to: stream.appendingPathComponent(name(n)))
            index += #"<SEG Dur="3.0" Len="\#(data.count)" Off="0" PATH="\#(name(n))" SeqNum="\#(n)" URL="\#(server)/Videos/abc/hls1/main/\#(n).mp4?PlaySessionId=old&amp;api_key=old"></SEG>"#
        }
        try (index + "</MediaSegments></StreamInfo>")
            .write(to: stream.appendingPathComponent(PackageIndex.fileName), atomically: true, encoding: .utf8)
        return package
    }

    /// A finished download of such a package, from the server signed in to.
    private func download(_ count: Int, short: Set<Int> = [], from base: String? = nil, type: String = "Movie",
                          owner: String? = nil) throws -> (id: String, package: URL) {
        let package = try package(count, short: short, from: base)
        let id = newId()
        let server = try XCTUnwrap(prefs.session?.server)
        seed(id, .complete, type: type) {
            $0.transport = .hls
            $0.hlsPath = DownloadManager.homeRelativePath(package)
            $0.sourceURL = "\(server)/Videos/abc/master.m3u8?VideoCodec=h264&PlaySessionId=old"
            $0.ownerUserId = owner
        }
        addTeardownBlock { @MainActor in DownloadManager.shared.delete(id) }
        return (id, package)
    }

    /// A download with a stretch there twice: an encode that ran 1.1 s past
    /// its list before another began at the list's time. Nothing the server
    /// has would help, and nothing is asked of it.
    private func repeating(type: String = "Movie") throws -> (id: String, package: URL) {
        let package = AppDirectory.url(.cachesDirectory)
            .appendingPathComponent("DownloadRepairResilienceTests-\(UUID().uuidString).movpkg", isDirectory: true)
        let stream = package.appendingPathComponent("0-4000000-ABC")
        try FileManager.default.createDirectory(at: stream, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try Data(StreamPackageFixture.initSegment).write(to: stream.appendingPathComponent("(ABC)_(0).initfrag"))
        let drift = 1.125
        var index = "<StreamInfo><MediaSegments>"
        for n in 0..<12 {
            let bytes = n < 6
                ? StreamPackageFixture.encoded(from: n == 0 ? 0 : Double(n) * 3 + drift, seconds: n == 0 ? 3 + drift : 3, mark: UInt8(n))
                : StreamPackageFixture.encoded(from: Double(n) * 3, seconds: 3, mark: UInt8(n))
            let name = "(\(n * 3))_(0)_(3.00001).frag"
            try Data(bytes).write(to: stream.appendingPathComponent(name))
            index += #"<SEG Dur="3.0" Len="\#(bytes.count)" Off="0" PATH="\#(name)" SeqNum="\#(n)" URL="http://stub.invalid/Videos/abc/hls1/main/\#(n).mp4"/>"#
        }
        try (index + "</MediaSegments></StreamInfo>")
            .write(to: stream.appendingPathComponent(PackageIndex.fileName), atomically: true, encoding: .utf8)
        let id = newId()
        seed(id, .complete, type: type) {
            $0.transport = .hls
            $0.hlsPath = DownloadManager.homeRelativePath(package)
            $0.sourceURL = "http://stub.invalid/Videos/abc/master.m3u8?PlaySessionId=old"
        }
        addTeardownBlock { @MainActor in DownloadManager.shared.delete(id) }
        return (id, package)
    }

    private func repeats(in package: URL) -> Int {
        StreamSeams.examine(package).map { StreamSeams.repeats($0).count } ?? -1
    }

    private func serve(_ range: ClosedRange<Int>) {
        for n in range {
            StubURLProtocol.stub("/Videos/abc/hls1/main/\(n).mp4", .init(body: segment(n, short: n == range.lowerBound)))
        }
    }

    private func away(_ range: ClosedRange<Int>) {
        for n in range { StubURLProtocol.stub("/Videos/abc/hls1/main/\(n).mp4", .init(error: .cannotConnectToHost)) }
    }

    private var requests: [URL] {
        StubURLProtocol.requests.compactMap(\.url).filter { $0.path.contains("/hls1/") }
    }

    private var asked: [String] {
        requests.map { String($0.lastPathComponent.dropLast(".mp4".count)) }
    }

    private func change(_ id: String, _ how: (inout DownloadRecord) -> Void) throws {
        var record = try XCTUnwrap(manager.record(for: id))
        how(&record)
        manager.seedForTests(record)
    }

    private func goOffline() async {
        StubURLProtocol.stub("/System/Info/Public", .init(error: .cannotConnectToHost))
        _ = await JellyfinClient.shared.checkOnline()
        JellyfinClient.shared.confirmOffline()
        XCTAssertTrue(JellyfinClient.shared.isOffline)
    }

    private func comeBack() async {
        stubServerIdentity()
        _ = await JellyfinClient.shared.checkOnline()
    }

    private func remove(_ segments: [Int], from package: URL) throws {
        for n in segments { try FileManager.default.removeItem(at: package.appendingPathComponent("0-4000000-ABC/\(name(n))")) }
    }

    private func isBegun(_ id: String) -> Bool {
        manager.record(for: id).map { $0.keptPath != nil || $0.remakeTries != nil || $0.remakeRounds != nil } ?? false
    }

    /// The new copy of a download being made again comes to nothing, the
    /// way a full disk ends one: failed, with the copy it was to replace
    /// still on the device.
    private func failTheNewCopy(of id: String, for fault: String) async throws {
        try change(id) {
            $0.keptPath = $0.hlsPath
            $0.hlsPath = nil
            $0.remadeFor = fault
            $0.fault = nil
            $0.fetchedAgain = true
            $0.status = .error
            $0.errorMessage = "This device is out of space"
        }
        await waitUntil("the old copy is back") { self.manager.record(for: id)?.status == .complete }
    }

    // MARK: 1. A new copy that never landed

    /// It was put down as "fetched again", and the copy that would not open
    /// was never made again. The fault stays, and it is begun again once
    /// there is room.
    func testANewCopyThatRunsOutOfRoomKeepsItsFaultAndIsBegunAgainWhenThereIsRoom() async throws {
        let (id, package) = try download(9)
        try await failTheNewCopy(of: id, for: DownloadRepair.wontOpen)
        var record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.hlsPath, DownloadManager.homeRelativePath(package), "the copy there was")
        XCTAssertEqual(record.fault, DownloadRepair.wontOpen, "still wanting")
        XCTAssertNil(record.fetchedAgain, "no second copy came")
        XCTAssertNil(record.keptAsIs)
        XCTAssertEqual(record.remakeRounds, 1)
        XCTAssertNil(record.errorMessage)
        XCTAssertEqual(manager.finishingRecords.map(\.itemId), [id], "listed as waiting to be made again")

        // Still no room: not begun, and no go spent finding that out.
        manager.freeBytesForTests = 1_000
        XCTAssertFalse(manager.downloadAgain(id))
        DownloadRepair.sweep()
        await letCallbacksLand()
        record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.status, .complete)
        XCTAssertEqual(record.fault, DownloadRepair.wontOpen)
        XCTAssertEqual(record.remakeRounds, 1)

        // Room: the next sweep begins it.
        manager.freeBytesForTests = nil
        DownloadRepair.sweep()
        for _ in 0..<50 where manager.record(for: id)?.keptPath == nil && manager.record(for: id)?.remakeTries == nil {
            await letCallbacksLand()
        }
        record = try XCTUnwrap(manager.record(for: id))
        XCTAssertTrue(record.keptPath != nil || record.remakeTries != nil, "begun again")
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
    }

    /// Not for ever: after a few goes that came to nothing the copy there
    /// is is kept, and nothing has it made again.
    func testAfterAFewGoesThatCameToNothingItIsKeptAsItIs() async throws {
        let (id, package) = try download(9)
        for round in 1...DownloadManager.mostRemakeRounds {
            try await failTheNewCopy(of: id, for: "About 12 seconds missing at 0:09")
            let record = try XCTUnwrap(manager.record(for: id))
            if round < DownloadManager.mostRemakeRounds {
                XCTAssertEqual(record.remakeRounds, round)
                XCTAssertEqual(record.fault, "About 12 seconds missing at 0:09")
                XCTAssertNil(record.keptAsIs)
            }
        }
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.status, .complete)
        XCTAssertEqual(record.keptAsIs, true)
        XCTAssertNil(record.fault)
        XCTAssertNil(record.fetchedAgain, "said only of a copy that landed")
        XCTAssertNil(record.remakeRounds)
        XCTAssertTrue(record.isNotMadeAgain)
        XCTAssertFalse(manager.downloadAgain(id))
        XCTAssertFalse(DownloadRepair.noteWontOpen(id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
        XCTAssertTrue(manager.finishingRecords.isEmpty)
    }

    func testARecordKeepsItsGoesAndThatItIsKeptAcrossALaunch() throws {
        var record = record(newId())
        record.remakeRounds = 2
        record.keptAsIs = true
        let back = try JSONDecoder().decode(DownloadRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(back.remakeRounds, 2)
        XCTAssertEqual(back.keptAsIs, true)
        let old = try JSONDecoder().decode(DownloadRecord.self, from: Data(#"{"itemId":"a","title":"t"}"#.utf8))
        XCTAssertNil(old.remakeRounds)
        XCTAssertNil(old.keptAsIs)
        XCTAssertFalse(old.isNotMadeAgain)
    }

    // MARK: 6. A new copy that is worse

    private func missing(_ segments: [Int], in package: URL) throws {
        try remove(segments, from: package)
        let indexFile = package.appendingPathComponent("0-4000000-ABC/\(PackageIndex.fileName)")
        var index = try String(contentsOf: indexFile, encoding: .utf8)
        for n in segments {
            let tag = try XCTUnwrap(index.range(of: #"<SEG [^>]*PATH="\#(NSRegularExpression.escapedPattern(for: name(n)))"[^>]*></SEG>"#,
                                                options: .regularExpression))
            index.removeSubrange(tag)
        }
        try index.write(to: indexFile, atomically: true, encoding: .utf8)
    }

    func testANewCopyIsOnlyTakenIfItReadsThroughNoWorseThanTheOld() throws {
        let whole = try package(9)
        let littleGone = try package(9), muchGone = try package(9), muchGoneToo = try package(9)
        try missing([4], in: littleGone)
        try missing([2, 3, 4, 5], in: muchGone)
        try missing([2, 3, 4, 5], in: muchGoneToo)
        let unreadable = try package(9)
        try Data("not a header".utf8).write(to: unreadable.appendingPathComponent("0-4000000-ABC/(ABC)_(0).initfrag"))

        XCTAssertNil(StreamSeams.verdict(onNewCopy: whole, replacing: littleGone, whichWontOpen: false))
        XCTAssertNil(StreamSeams.verdict(onNewCopy: muchGoneToo, replacing: muchGone, whichWontOpen: false),
                     "the same again is how the server makes it")
        XCTAssertNotNil(StreamSeams.verdict(onNewCopy: muchGone, replacing: littleGone, whichWontOpen: false), "more gone than before")
        XCTAssertNotNil(StreamSeams.verdict(onNewCopy: unreadable, replacing: littleGone, whichWontOpen: false))
        XCTAssertNotNil(StreamSeams.verdict(onNewCopy: unreadable, replacing: whole, whichWontOpen: true),
                        "one that can't be read is no better than one that won't open")
        XCTAssertNil(StreamSeams.verdict(onNewCopy: littleGone, replacing: whole, whichWontOpen: true),
                     "the old one opens in nothing: any copy that reads through is better")
        XCTAssertNil(StreamSeams.verdict(onNewCopy: unreadable, replacing: unreadable, whichWontOpen: false),
                     "a layout not read here is left to the player's word")
    }

    /// The old copy went as soon as the new one was called playable, which
    /// is said of nearly any folder: a new copy with more gone took the
    /// place of the one it was to better.
    func testAWorseNewCopyDoesNotTakeTheOldOnesPlace() async throws {
        let (id, old) = try download(9)
        try missing([4], in: old)
        let new = try package(9)
        try missing([2, 3, 4, 5], in: new)
        let fault = "About 3 seconds missing at 0:12"
        try change(id) {
            $0.keptPath = $0.hlsPath
            $0.hlsPath = DownloadManager.homeRelativePath(new)
            $0.remadeFor = fault
            $0.fetchedAgain = true
            $0.status = .downloading
        }
        await manager.finishStreamForTests(id)
        await waitUntil("the old copy is back") { self.manager.record(for: id)?.status == .complete }
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.hlsPath, DownloadManager.homeRelativePath(old))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "kept")
        XCTAssertNil(record.fetchedAgain)
        XCTAssertEqual(record.fault, fault, "still to be made again")
        XCTAssertEqual(record.remakeRounds, 1)
    }

    func testANewCopyNoWorseTakesTheOldOnesPlace() async throws {
        let (id, old) = try download(9)
        try missing([2, 3, 4, 5], in: old)
        let new = try package(9)
        try change(id) {
            $0.keptPath = $0.hlsPath
            $0.hlsPath = DownloadManager.homeRelativePath(new)
            $0.remadeFor = "About 12 seconds missing at 0:06"
            $0.remakeRounds = 1
            $0.fetchedAgain = true
            $0.status = .downloading
        }
        await manager.finishStreamForTests(id)
        let record = try XCTUnwrap(manager.record(for: id))
        XCTAssertEqual(record.status, .complete)
        XCTAssertEqual(record.hlsPath, DownloadManager.homeRelativePath(new))
        XCTAssertEqual(record.fetchedAgain, true, "a second copy landed")
        XCTAssertNil(record.keptPath)
        XCTAssertNil(record.remakeRounds)
        XCTAssertNil(record.fault)
        await waitUntil("the old copy is gone") { !FileManager.default.fileExists(atPath: old.path) }
    }

    // MARK: 2. What needs no server does not wait for one

    func testAStretchThereTwiceIsCutOutOffline() async throws {
        let (id, package) = try repeating()
        XCTAssertEqual(repeats(in: package), 1)
        await goOffline()
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended, "looked over with no server")
        XCTAssertEqual(repeats(in: package), 0)
        XCTAssertEqual(StreamSeams.examine(package).map(StreamSeams.faults), [])
        XCTAssertTrue(note.isSettled, "and that is the last of it")
        XCTAssertEqual(requests, [], "nothing asked of anybody")
    }

    /// The sweep itself was not run offline, paused or held for Wi-Fi.
    func testTheSweepCutsItOutOfflinePausedAndHeldForWiFi() async throws {
        let wiFiOnly = prefs.downloadsWiFiOnly
        defer {
            prefs.downloadsWiFiOnly = wiFiOnly
            manager.setRouteForTests(satisfied: true, cellularOnly: false)
        }
        for how in ["offline", "paused", "held for Wi-Fi"] {
            let (_, package) = try repeating()
            switch how {
            case "offline": await goOffline()
            case "paused": manager.setPaused(true)
            default:
                prefs.downloadsWiFiOnly = true
                manager.setRouteForTests(satisfied: true, cellularOnly: true)
                XCTAssertTrue(manager.heldForWiFi)
            }
            DownloadRepair.sweep()
            await waitUntil("cut out while \(how)") { self.repeats(in: package) == 0 }
            switch how {
            case "offline": await comeBack()
            case "paused": manager.setPaused(false)
            default: manager.setRouteForTests(satisfied: true, cellularOnly: false)
            }
        }
        XCTAssertEqual(requests, [])
    }

    /// What does need the server waits for it, uses up no try, and is not
    /// read through again each time it is found still away.
    func testPartsOnlyTheServerHasWaitForItOfflineAndAreFetchedWhenItIsBack() async throws {
        let (id, package) = try download(5, short: [3])
        serve(1...3)
        await goOffline()
        for _ in 0..<(DownloadRepair.Note.maxTries + 1) {
            let note = await DownloadRepair.mend(id)
            XCTAssertEqual(note?.tries, 0, "not a try")
            XCTAssertEqual(note?.left, 1)
            XCTAssertEqual(note?.isSettled, false)
        }
        XCTAssertEqual(asked, [])
        await comeBack()
        manager.connectivityChanged(online: true)
        await waitUntil("fetched once the server is back") { StreamSeams.cutShort(in: package).isEmpty }
        XCTAssertEqual(asked, ["1", "2", "3"])
    }

    // MARK: 8. Stopped between a file and its line in the index

    func testTheIndexIsPutRightOfflineAfterBeingKilledMidWay() async throws {
        let (id, package) = try download(5)
        let stream = package.appendingPathComponent("0-4000000-ABC"), indexFile = stream.appendingPathComponent(PackageIndex.fileName)
        let index = try String(contentsOf: indexFile, encoding: .utf8)
        // A whole look before it, as there is of any download that is mended.
        _ = await DownloadRepair.mend(id)
        try FileManager.default.removeItem(at: DownloadManager.folderPath(for: id).appendingPathComponent(DownloadRepair.fileName))
        try XCTUnwrap(PackageIndex.index(index, settingLengthOf: name(3), to: 12))
            .write(to: indexFile, atomically: true, encoding: .utf8)
        let left = stream.appendingPathComponent(".mending-abc")
        try Data(count: 10).write(to: left)
        await goOffline()
        DownloadRepair.sweep()
        await waitUntil("put right with no server") { (try? String(contentsOf: indexFile, encoding: .utf8)) == index }
        XCTAssertFalse(FileManager.default.fileExists(atPath: left.path))
    }

    /// A look cut off in the middle is gone back to even where the note
    /// kept from before says only the server can help and there is none.
    func testALookThatNeverEndedIsGoneBackToOffline() async throws {
        let (id, package) = try download(5, short: [3])
        await goOffline()
        _ = await DownloadRepair.mend(id)
        let folder = DownloadManager.folderPath(for: id)
        XCTAssertEqual(DownloadRepair.note(in: folder)?.left, 1)
        let indexFile = package.appendingPathComponent("0-4000000-ABC/\(PackageIndex.fileName)")
        let index = try String(contentsOf: indexFile, encoding: .utf8)
        try XCTUnwrap(PackageIndex.index(index, settingLengthOf: name(1), to: 12)).write(to: indexFile, atomically: true, encoding: .utf8)
        // Without the mark nothing is read: it is known to want the server.
        _ = await DownloadRepair.mend(id)
        XCTAssertNotEqual(try String(contentsOf: indexFile, encoding: .utf8), index)
        // As a look stopped after its reading leaves it.
        try Data("0".utf8).write(to: folder.appendingPathComponent(DownloadRepair.begunName))
        _ = await DownloadRepair.mend(id)
        XCTAssertEqual(try String(contentsOf: indexFile, encoding: .utf8), index)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(DownloadRepair.begunName).path))
    }

    // MARK: 3. The music player

    /// A song or an audiobook that came as a stream, loaded in the music
    /// player: its files are not rewritten under it, and it is not swapped
    /// for a new copy.
    func testADownloadTheMusicPlayerHasLoadedIsNotRewrittenOrMadeAgain() async throws {
        let (id, package) = try repeating(type: "Audio")
        let before = try StreamSeams.fragmentFiles(in: package).segments.map { try Data(contentsOf: $0) }
        MusicPlayer.shared.heldForTests = [id]
        XCTAssertTrue(DownloadRepair.isOpen(id))
        let looked = await DownloadRepair.mend(id)
        XCTAssertNil(looked, "not now")
        DownloadRepair.sweep()
        await letCallbacksLand()
        XCTAssertEqual(try StreamSeams.fragmentFiles(in: package).segments.map { try Data(contentsOf: $0) }, before)
        XCTAssertNil(DownloadRepair.note(in: DownloadManager.folderPath(for: id)))

        try change(id) { $0.fault = "About 12 seconds missing at 0:09" }
        XCTAssertFalse(manager.downloadAgain(id), "nor swapped for another")
        DownloadRepair.sweep()
        await letCallbacksLand()
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        XCTAssertEqual(manager.record(for: id)?.hlsPath, DownloadManager.homeRelativePath(package))
        try change(id) { $0.fault = nil }

        // Let go of, it is seen to.
        MusicPlayer.shared.heldForTests = []
        XCTAssertFalse(DownloadRepair.isOpen(id))
        let mended = await DownloadRepair.mend(id)
        XCTAssertNotNil(mended)
        XCTAssertEqual(repeats(in: package), 0)
    }

    // MARK: 4. Asking again by itself

    func testOneAskerForADownloadHoweverOftenItIsLookedAt() async throws {
        DownloadRepair.askAgainAfter = [.milliseconds(60)]
        let (id, package) = try download(5, short: [3])
        away(1...3)
        _ = await DownloadRepair.mend(id, shown: true)
        XCTAssertEqual(manager.finishingSteps[id], .waiting(parts: 1))
        XCTAssertTrue(DownloadRepair.asksAgainForTests(id))
        // Its own asks, sweeps and looks from elsewhere, all at once.
        for _ in 0..<8 {
            DownloadRepair.sweep()
            try await Task.sleep(for: .milliseconds(45))
            _ = await DownloadRepair.mend(id)
        }
        XCTAssertEqual(DownloadRepair.pollersStartedForTests[id], 1, "the one asker goes round; no other was started beside it")
        serve(1...3)
        await waitUntil("mended once the server answers") { StreamSeams.cutShort(in: package).isEmpty }
        await waitUntil("and the asking stops") { !DownloadRepair.asksAgainForTests(id) }
        XCTAssertEqual(DownloadRepair.pollersStartedForTests[id], 1)
    }

    /// A sweep comes at every launch, return to the front and change of
    /// line: it does not cut short the wait of a download that has just
    /// found the server away.
    func testASweepLeavesADownloadToItsWait() async throws {
        DownloadRepair.askAgainAfter = [.seconds(600)]
        let (id, _) = try download(5, short: [3])
        away(1...3)
        _ = await DownloadRepair.mend(id, shown: true)
        let first = requests.count
        XCTAssertEqual(first, 1)
        for _ in 0..<3 {
            DownloadRepair.sweep()
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertEqual(requests.count, first, "not asked again before its time")
        XCTAssertEqual(manager.finishingSteps[id], .waiting(parts: 1))
        XCTAssertEqual(DownloadRepair.note(in: DownloadManager.folderPath(for: id))?.tries, 0)
        manager.delete(id)
    }

    /// Two holes apart, each with a part to ask for first: with the server
    /// not reached at the first, the second is not asked for too, a minute
    /// and a half later.
    func testALookStopsAskingAtTheFirstPartNotReached() async throws {
        let (id, _) = try download(12, short: [3, 8])
        away(0...11)
        let note = await DownloadRepair.mend(id)
        XCTAssertEqual(note?.tries, 0)
        XCTAssertEqual(note?.left, 2)
        XCTAssertEqual(asked, ["1"], "one ask, and no more on this look")
        manager.delete(id)
    }

    /// Nor does a sweep go on to ask for the next download's.
    func testASweepStopsAskingAtTheFirstDownloadNotReachedAndGoesOnWhenItIs() async throws {
        DownloadRepair.askAgainAfter = [.milliseconds(300)]
        let (first, firstPackage) = try download(5, short: [3])
        let (second, secondPackage) = try download(5, short: [3])
        away(0...4)
        DownloadRepair.sweep()
        await waitUntil("both looked at") {
            [first, second].allSatisfy { DownloadRepair.note(in: DownloadManager.folderPath(for: $0)) != nil }
        }
        XCTAssertEqual(requests.count, 1, "the second was not left to find the server away for itself")
        XCTAssertEqual([first, second].filter(DownloadRepair.asksAgainForTests).count, 1, "and one download asks after it, not each of them")
        // The server answers the one that asks: the rest are gone back to.
        serve(1...3)
        await waitUntil("both mended") {
            StreamSeams.cutShort(in: firstPackage).isEmpty && StreamSeams.cutShort(in: secondPackage).isEmpty
        }
    }

    // MARK: 5. A server that has moved

    func testAnAddressIsAskedForWhereTheServerIsNow() throws {
        let old = try XCTUnwrap(URL(string: "http://192.168.1.20:8096/Videos/abc/hls1/main/7.mp4?VideoCodec=h264&api_key=old"))
        XCTAssertEqual(DownloadRepair.rebased(old, onto: try XCTUnwrap(URL(string: "https://films.example.com")))?.absoluteString,
                       "https://films.example.com/Videos/abc/hls1/main/7.mp4?VideoCodec=h264&api_key=old")
        // Served under a path, before and after.
        let under = try XCTUnwrap(URL(string: "https://home.example.com/jellyfin/videos/abc/hls1/main/7.mp4?a=b"))
        XCTAssertEqual(DownloadRepair.rebased(under, onto: try XCTUnwrap(URL(string: "http://10.0.0.2:8096/media/")))?.absoluteString,
                       "http://10.0.0.2:8096/media/videos/abc/hls1/main/7.mp4?a=b")
        XCTAssertEqual(DownloadRepair.rebased(try XCTUnwrap(URL(string: "http://a/Audio/x/hls1/main/1.mp4")),
                                              onto: try XCTUnwrap(URL(string: "http://b:1")))?.absoluteString,
                       "http://b:1/Audio/x/hls1/main/1.mp4")
        XCTAssertNil(DownloadRepair.rebased(try XCTUnwrap(URL(string: "http://a/somewhere/else.mp4")),
                                            onto: try XCTUnwrap(URL(string: "http://b:1"))), "not a segment's address")
    }

    /// The same server at a new address: asked there, and mended.
    func testPartsFetchedFromTheServersOldAddressAreAskedForAtItsNewOne() async throws {
        let (id, package) = try download(5, short: [3], from: "http://192.168.1.20:8096/old", owner: ClientStub.userId)
        serve(1...3)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.mended, 1)
        XCTAssertEqual(mended?.isSettled, true)
        XCTAssertEqual(StreamSeams.cutShort(in: package), [])
        XCTAssertEqual(asked, ["1", "2", "3"])
        XCTAssertEqual(Set(requests.compactMap(\.host)), ["stub.invalid"], "nothing sent to the old address")
        XCTAssertEqual(Set(requests.map(\.path)).count, 3)
        XCTAssertTrue(requests.allSatisfy { $0.path.hasPrefix("/Videos/abc/hls1/main/") }, "\(requests)")
    }

    /// Not known to be this server's: nothing is asked, and the download's
    /// tries are not used up by it. Three launches used to see to that.
    func testAnAddressThatIsNotKnownToBeThisServersUsesUpNoTries() async throws {
        let (id, package) = try download(5, short: [3], from: "http://other.invalid:8096", owner: nil)
        serve(1...3)
        for _ in 0..<(DownloadRepair.Note.maxTries + 2) {
            let note = await DownloadRepair.mend(id)
            XCTAssertEqual(note?.tries, 0, "not a try")
            XCTAssertEqual(note?.left, 1)
            XCTAssertEqual(note?.isSettled, false)
        }
        XCTAssertEqual(requests, [], "nothing asked of either address")
        XCTAssertEqual(StreamSeams.cutShort(in: package).count, 1)
        if case .waiting = manager.finishingSteps[id] { XCTFail("left waiting on a server that will not change") }
        XCTAssertFalse(DownloadRepair.asksAgainForTests(id))
        // A sweep does not read it through again under the same sign-in.
        let noted = try XCTUnwrap(FileManager.default.attributesOfItem(
            atPath: DownloadManager.folderPath(for: id).appendingPathComponent(DownloadRepair.fileName).path)[.modificationDate] as? Date)
        try await Task.sleep(for: .milliseconds(1100))
        DownloadRepair.sweep()
        await letCallbacksLand()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(try FileManager.default.attributesOfItem(
            atPath: DownloadManager.folderPath(for: id).appendingPathComponent(DownloadRepair.fileName).path)[.modificationDate] as? Date, noted)
    }

    // MARK: 7. Room

    /// By the measure the downloads go by. With nearly none, nothing is
    /// asked for — a good part could not be saved — and it is not a try.
    func testNothingIsAskedForWithNoRoomToPutItAndItIsNotATry() async throws {
        let (id, package) = try download(5, short: [3])
        serve(1...3)
        manager.freeBytesForTests = DownloadManager.spareRoom - 1
        let note = await DownloadRepair.mend(id)
        XCTAssertEqual(note?.tries, 0)
        XCTAssertEqual(note?.left, 1)
        XCTAssertEqual(asked, [])
        manager.freeBytesForTests = DownloadManager.spareRoom + 1
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.mended, 1)
        XCTAssertEqual(StreamSeams.cutShort(in: package), [])
    }

    // MARK: 9. A package that stops the look at it

    func testAPackageThatHasStoppedTwoLooksIsNotReadAThirdTime() async throws {
        let (id, package) = try download(5, short: [3])
        serve(1...3)
        let folder = DownloadManager.folderPath(for: id)
        let mark = folder.appendingPathComponent(DownloadRepair.begunName)
        // As two looks that never came back from reading it leave it.
        try Data("\(DownloadRepair.mostUnfinished)".utf8).write(to: mark)
        let looked = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(looked)
        XCTAssertEqual(note.unread, true)
        XCTAssertTrue(note.isSettled, "not opened at every launch")
        XCTAssertEqual(asked, [])
        XCTAssertEqual(StreamSeams.cutShort(in: package).count, 1, "as it was")
        XCTAssertNil(manager.record(for: id)?.fault, "nor made again for it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path))
        XCTAssertEqual(DownloadRepair.note(in: folder)?.isSettled, true)
    }

    func testOneLookCutOffIsTriedAgainAndAnEndedLookLeavesNoMark() async throws {
        let (id, package) = try download(5, short: [3])
        serve(1...3)
        let mark = DownloadManager.folderPath(for: id).appendingPathComponent(DownloadRepair.begunName)
        try Data("1".utf8).write(to: mark)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.mended, 1)
        XCTAssertEqual(StreamSeams.cutShort(in: package), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path))
    }

    // MARK: 10. Too many parts, and a list gone stale

    /// More parts wanting than are asked for one at a time: one encode in
    /// one go, not seventy asks.
    func testTooManyPartsMissingHasItMadeAgainRatherThanAskedForOneByOne() async throws {
        let (id, package) = try download(100)
        try remove(Array(10..<(11 + DownloadRepair.mostParts)), from: package)
        XCTAssertGreaterThan(StreamSeams.absent(in: package).count, DownloadRepair.mostParts)
        serve(0...99)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.isSettled, true)
        XCTAssertEqual(asked, [], "not a part of it asked for")
        for _ in 0..<50 where !isBegun(id) { await letCallbacksLand() }
        XCTAssertTrue(isBegun(id), "made again")
    }

    /// Segments with no sound in them by the hundred are how the title is —
    /// its sound stops before its picture. Each used to be asked for, to
    /// come back the same.
    func testATitleWithNoSoundForMinutesIsKeptAndNothingAsked() async throws {
        let (id, package) = try download(100)
        let stream = package.appendingPathComponent("0-4000000-ABC")
        for n in 20..<99 {
            let seconds = Double(Self.length) / 48000
            try Data(StreamPackageFixture.encoded(from: Double(n) * seconds, seconds: seconds, mark: UInt8(n), sound: false))
                .write(to: stream.appendingPathComponent(name(n)))
        }
        let read = try XCTUnwrap(StreamSeams.examine(package))
        try XCTSkipIf(StreamSeams.damaged(read).count <= DownloadRepair.mostParts, "the fixture's silent segments don't read as wanting")
        serve(0...99)
        let mended = await DownloadRepair.mend(id)
        XCTAssertEqual(mended?.isSettled, true)
        XCTAssertEqual(asked, [])
        XCTAssertEqual(manager.record(for: id)?.status, .complete)
        if StreamSeams.faults(read).isEmpty, StreamSeams.cutShort(read).isEmpty {
            XCTAssertNil(manager.record(for: id)?.fault, "nothing shows: kept as it is")
        }
    }

    /// A hole beside a segment out of place was put down as that segment's
    /// by a list made before the segment was put right, and never looked at.
    func testAHoleBesideASegmentPutRightIsMendedInTheSameLook() async throws {
        let (id, package) = try download(9, short: [6])
        try segment(2, short: false).write(to: package.appendingPathComponent("0-4000000-ABC/\(name(5))"))
        let read = try XCTUnwrap(StreamSeams.examine(package))
        XCTAssertEqual(StreamSeams.astray(read).map(\.file.lastPathComponent), [name(5)])
        serve(4...6)
        let mended = await DownloadRepair.mend(id)
        let note = try XCTUnwrap(mended)
        XCTAssertEqual(note.mended, 2, "the segment, and the hole it had hidden")
        XCTAssertEqual(note.left, 0)
        XCTAssertEqual(StreamSeams.cutShort(in: package), [])
        XCTAssertEqual(asked, ["4", "5", "6"])
    }

    // MARK: 11. Smaller ones

    /// Asked for while one was running, a sweep was dropped.
    func testASweepAskedForWhileOneIsRunningIsRunAfterIt() async throws {
        let (_, _) = try download(400)
        DownloadRepair.sweep()
        // Under way: it has taken its list of the downloads there are.
        for _ in 0..<5 { await Task.yield() }
        let (late, _) = try download(5)
        DownloadRepair.sweep()
        await waitUntil("the one that came after is looked over too") {
            DownloadRepair.note(in: DownloadManager.folderPath(for: late)) != nil
        }
    }

    /// What was read of a package's joins is kept in Caches by its name,
    /// and stayed there after the download had gone.
    func testDeletingADownloadForgetsWhatWasReadOfItsJoins() async throws {
        let (id, package) = try download(5, short: [3])
        let reading = await StreamSeams.seams(inPackage: package)
        XCTAssertEqual(reading?.seams.count, 1)
        let kept = AppDirectory.url(.cachesDirectory).appendingPathComponent("StreamSeams")
            .appendingPathComponent(package.deletingPathExtension().lastPathComponent + ".json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        manager.delete(id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }

    /// The times are the file's own, and `Int` stops the app on one too
    /// large to hold.
    func testJoinsAtWildTimesAreSaidWithoutStoppingTheApp() {
        let wild = [
            StreamSeam(time: 1e300, overlap: -1e300), StreamSeam(time: .infinity, overlap: .nan),
            StreamSeam(time: 12.4, overlap: 0.08),
        ]
        let said = SeamSlip.summary(wild)
        XCTAssertTrue(said.hasSuffix("12s 80 ms"), said)
    }
}
#endif
