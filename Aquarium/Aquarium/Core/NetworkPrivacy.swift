//  What the app asks the server stays out of the system's network cache.
//
//  A URLSession made from the default configuration writes every request and
//  answer it can to `Library/Caches/<bundle id>/Cache.db`, and
//  `.reloadIgnoringLocalCacheData` only stops it reading them back. Until
//  2026-12-23 that file held the sign-in request (with the password), the
//  answer (with the access token) and every request's token header, in plain
//  text, outside the keychain, and they stayed after signing out.
//
//  Three things keep it empty now:
//
//  - the sessions that talk to the server have no cache at all (`keepNothing`,
//    and `session` for the odd request that used `URLSession.shared`);
//  - the shared cache itself is swapped for one with no room, so a
//    `URLSession.shared` added later keeps nothing either;
//  - the file older versions left is deleted at launch.
//
//  Pictures are the one thing worth keeping, and they have a cache of their
//  own in a folder of their own (`pictureCache`), which holds no sign-in.
//
//  Compiled into the watch app too.

import Foundation

enum NetworkPrivacy {
    /// `URLSession.shared` in everything but that it keeps nothing it
    /// fetched. For the single requests made outside the client's sessions.
    static var session: URLSession {
        #if DEBUG
        if let stubbed = testSession { return stubbed }
        #endif
        return plain
    }

    private static let plain = make(protocols: nil)

    private static func make(protocols: [AnyClass]?) -> URLSession {
        let cfg = URLSessionConfiguration.default
        keepNothing(cfg)
        if let protocols { cfg.protocolClasses = protocols + (cfg.protocolClasses ?? []) }
        return URLSession(configuration: cfg)
    }

    #if DEBUG
    nonisolated(unsafe) private static var testSession: URLSession?

    /// Unit tests only: answer `session`'s requests through these
    /// `URLProtocol` classes (canned answers) from now on; nil puts the
    /// plain session back. `URLProtocol.registerClass` reaches only
    /// `URLSession.shared`, which nothing here uses any more.
    static func testAnswer(through protocols: [AnyClass]?) {
        testSession = protocols.map { make(protocols: $0) }
    }
    #endif

    /// No cache for the sessions made from this configuration.
    static func keepNothing(_ configuration: URLSessionConfiguration) {
        configuration.urlCache = nil
    }

    /// Once, first thing at launch, before anything has asked the network
    /// for anything: the shared cache gets no room, and what older versions
    /// wrote is removed.
    static func prepare() {
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)
        removeLeftovers()
    }

    /// The names the system gives the shared cache's files, inside
    /// `Library/Caches/<bundle id>/`.
    static let leftovers = ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"]

    /// Delete the shared cache's files. Deleted rather than emptied: rows
    /// removed from a database stay readable in the file until it is
    /// rewritten. Nothing else in the folder is touched.
    @discardableResult
    static func removeLeftovers(
        caches: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0],
        bundleId: String? = Bundle.main.bundleIdentifier
    ) -> Int {
        guard let bundleId, !bundleId.isEmpty else { return 0 }
        let folder = caches.appendingPathComponent(bundleId, isDirectory: true)
        var removed = 0
        for name in leftovers {
            let file = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            if (try? FileManager.default.removeItem(at: file)) != nil { removed += 1 }
        }
        return removed
    }

    /// A cache for pictures, in `folder` and nowhere else. One made without
    /// a folder shares the shared cache's file, which is how posters and
    /// sign-ins came to sit in the same database.
    static func pictureCache(in folder: URL, memory: Int, disk: Int) -> URLCache {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return URLCache(memoryCapacity: memory, diskCapacity: disk, directory: folder)
    }
}
