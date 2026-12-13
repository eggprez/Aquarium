//  Starts a transcode at the place it will be played from, before the player
//  is given it.
//
//  An fMP4 stream's playlist names an initialisation file, and a player may
//  ask for that before any segment. Jellyfin has none until an encode has
//  run, so it starts one at the top of the film to make it, and stops that
//  again when the segment that was wanted is asked for: two encoder starts
//  for every stream opened part-way in, seven seconds of each on a server
//  with a 4K film (2026-12-11). Pointing the stream at its place first
//  (`AVEngine.aim`) settles which segment is asked for, not whether the
//  initialisation file is asked for before it.
//
//  So the app asks for a segment itself, one byte of it, and waits for the
//  answer: the encode is then running in the right place with its
//  initialisation file written. Two segments early, because AVPlayer reads
//  from up to two before the place it is sent to, and a segment from before
//  the encode's start is the other thing that starts it over.

import Foundation

enum EncodePrimer {
    /// The server files an encode under the User-Agent that asked for it,
    /// among other things: the player has to give the same one, or it gets
    /// an encode of its own beside this one.
    static let userAgent = "Aquarium"
    /// How many segments before the place the encode is started.
    static let leadSegments = 2

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    /// Returns once the encode has the segment, or once it is plain that it
    /// can't be had: the player opens the stream either way. True when the
    /// segment was there.
    @discardableResult
    static func prime(_ url: URL, headers: [String: String], at seconds: Double,
                      session: URLSession = session) async -> Bool {
        do {
            guard let segment = try await segment(of: url, headers: headers, at: seconds, session: session, depth: 0)
            else { return false }
            var request = request(segment, headers: headers, timeout: 20)
            request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            // Answered is enough; a server that ignores the range isn't
            // left to send the whole segment.
            let (bytes, response) = try await session.bytes(for: request)
            bytes.task.cancel()
            return (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            return false
        }
    }

    private static func request(_ url: URL, headers: [String: String], timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func segment(of url: URL, headers: [String: String], at seconds: Double,
                                session: URLSession, depth: Int) async throws -> URL? {
        let (bytes, response) = try await session.bytes(for: request(url, headers: headers, timeout: 8))
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        var reader = PlaylistReader(seconds: seconds)
        // Read only as far as the place: a film's playlist is a megabyte
        // and more, on what may be a slow line.
        for try await line in bytes.lines {
            reader.read(line)
            if reader.found != nil { break }
        }
        let base = response.url ?? url
        if let found = reader.segment { return URL(string: found, relativeTo: base)?.absoluteURL }
        // More than one variant, and which the player takes is its own choice.
        guard depth == 0, reader.variants.count == 1,
              let variant = URL(string: reader.variants[0], relativeTo: base)?.absoluteURL else { return nil }
        return try await segment(of: variant, headers: headers, at: seconds, session: session, depth: 1)
    }

    /// Finds the segment to ask for, a line at a time.
    struct PlaylistReader {
        let seconds: Double
        private(set) var variants: [String] = []
        /// Set once the segment holding `seconds` has been read.
        private(set) var found: String?
        private var recent: [String] = []
        private var elapsed = 0.0
        private var length: Double?
        private var variantNext = false

        init(seconds: Double) { self.seconds = seconds }

        /// The one found, or for a place past the end the last ones there are.
        var segment: String? { found ?? recent.first }

        mutating func read(_ raw: String) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard found == nil, !line.isEmpty else { return }
            if line.hasPrefix("#EXTINF:") {
                length = Double(line.dropFirst(8).prefix { $0 != "," })
            } else if line.hasPrefix("#EXT-X-STREAM-INF") {
                variantNext = true
            } else if !line.hasPrefix("#") {
                if variantNext {
                    variants.append(line)
                    variantNext = false
                } else if let length {
                    recent.append(line)
                    if recent.count > EncodePrimer.leadSegments + 1 { recent.removeFirst() }
                    elapsed += length
                    self.length = nil
                    if elapsed > seconds { found = recent.first }
                }
            }
        }
    }
}
