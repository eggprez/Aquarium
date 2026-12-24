//  Nothing asked of the server is written to the system's network cache
//  (`Core/NetworkPrivacy.swift`). Until 2026-12-23 the sessions were made
//  from the default configuration with only a "don't read the cache" policy,
//  and the system wrote every request and answer to
//  `Library/Caches/<bundle id>/Cache.db`: the sign-in with its password, the
//  answer with its token, and the token header of everything after.

import XCTest
@testable import Aquarium

@MainActor
final class NetworkPrivacyTests: XCTestCase {
    /// The test that would have caught it: a session with a cache writes to
    /// it whatever its reading policy says.
    func testTheClientsSessionsHaveNoCache() {
        for timeout in [JellyfinClient.requestTimeout, JellyfinClient.patientTimeout] {
            let session = JellyfinClient.makeURLSession(timeout: timeout)
            XCTAssertNil(session.configuration.urlCache, "what the server is asked would be written to disk")
            session.invalidateAndCancel()
        }
    }

    func testTheSessionForSingleRequestsHasNoCache() {
        XCTAssertNil(NetworkPrivacy.session.configuration.urlCache)
        NetworkPrivacy.testAnswer(through: [StubURLProtocol.self])
        defer { NetworkPrivacy.testAnswer(through: nil) }
        XCTAssertNil(NetworkPrivacy.session.configuration.urlCache, "nor the one tests answer through")
    }

    /// The app does this first thing at launch, so the host app already has:
    /// anything still using `URLSession.shared` keeps nothing either.
    func testTheSharedCacheHasNoRoom() {
        XCTAssertEqual(URLCache.shared.diskCapacity, 0)
        XCTAssertEqual(URLCache.shared.memoryCapacity, 0)
        NetworkPrivacy.prepare()
        XCTAssertEqual(URLCache.shared.diskCapacity, 0, "and doing it again changes nothing")
    }

    func testWhatOlderVersionsWroteIsDeletedAndNothingElse() throws {
        let caches = FileManager.default.temporaryDirectory.appendingPathComponent("privacy-\(UUID().uuidString)")
        let folder = caches.appendingPathComponent("an.app", isDirectory: true)
        let records = folder.appendingPathComponent("fsCachedData", isDirectory: true)
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: caches) }
        for name in ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData/0A1B", "kept.txt"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        let beside = caches.appendingPathComponent("PictureCache", isDirectory: true)
        try FileManager.default.createDirectory(at: beside, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: beside.appendingPathComponent("Cache.db"))

        XCTAssertEqual(NetworkPrivacy.removeLeftovers(caches: caches, bundleId: "an.app"), 4)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["kept.txt"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: beside.appendingPathComponent("Cache.db").path),
                      "the pictures' own cache is not the system's")
        XCTAssertEqual(NetworkPrivacy.removeLeftovers(caches: caches, bundleId: "an.app"), 0, "nothing left to remove")
        XCTAssertEqual(NetworkPrivacy.removeLeftovers(caches: caches, bundleId: nil), 0)
        XCTAssertEqual(NetworkPrivacy.removeLeftovers(caches: caches, bundleId: ""), 0, "never the Caches folder itself")
    }

    /// The pictures keep a cache, in a folder of their own: made without
    /// one, it shared the system's file with the sign-ins.
    func testThePicturesCacheIsInItsOwnFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pictures-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let cache = NetworkPrivacy.pictureCache(in: folder, memory: 1 << 20, disk: 4 << 20)
        XCTAssertEqual(cache.diskCapacity, 4 << 20)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(ImageLoader.pictureCacheFolder.lastPathComponent, "PictureCache")
        XCTAssertTrue(ImageLoader.pictureCacheFolder.path.hasPrefix(AppDirectory.url(.cachesDirectory).path))
    }

    /// After the app has launched there is no shared cache file, and asking
    /// the server for something does not make one. (A stubbed answer is
    /// never cached, so this pins the launch clean-up and the empty shared
    /// cache; `testTheClientsSessionsHaveNoCache` is the one for the wire.)
    func testAskingTheServerLeavesNoCacheFile() async throws {
        let bundleId = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(bundleId, isDirectory: true).appendingPathComponent("Cache.db")
        ClientStub.install()
        defer { ClientStub.remove() }
        // An address nothing else asks for. The host app's own shell sees the
        // sign-in too and, when it gets a turn before this test's request is
        // answered, probes the server and loads Home (`/System/Info/Public`,
        // `/UserItems/Resume`, `/Shows/NextUp`…): counting every request, as
        // this did, counted the shell's, and failed whenever it was quick.
        let asked = "/NetworkPrivacyTests/asked"
        StubURLProtocol.stub("/System/Info/Public", json: #"{"ServerName":"Stub","Version":"10.11.0","Id":"stub-server"}"#)
        StubURLProtocol.stub(asked, json: #"{"ServerName":"Stub","Version":"10.11.0","Id":"stub-server"}"#)
        let answer = try await JellyfinClient.shared.request(asked)
        XCTAssertFalse(answer.isEmpty, "answered, by the stub")
        XCTAssertEqual(StubURLProtocol.requests.filter { $0.url?.path == asked }.count, 1, "asked once")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the system's cache file is back")
    }
}
