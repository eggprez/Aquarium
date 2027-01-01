//  A transcode's playlist, cut to begin at the place it will be played from.
//
//  mpv reads the first segment a playlist lists before it does anything else,
//  to learn what the stream is, and only then goes to where it was told to
//  start. Jellyfin makes a transcode as it is asked for, so that first read
//  starts an encode at the top of the film, and the jump to the place stops
//  it and starts another: two encoder starts for every stream opened part-way
//  in, about seven seconds each on a server with a 4K film. On a real iPhone
//  that was sixteen to nineteen seconds of black after a change of quality
//  (2026-12-25, read off the server's own log).
//
//  `EncodePrimer` cures the same waste for AVPlayer by asking for the right
//  segment first. That can't help here: mpv asks for the first one listed
//  whatever is already running. So mpv is given a playlist whose first
//  segment is the one wanted. The segments keep the film's own timestamps
//  (the server encodes with `-copyts`), and mpv is told not to shift them
//  (`rebase-start-time=no`), so every time it gives or takes is still a time
//  in the film. Only its idea of the length is short, by `begins`.
//
//  What is lost is seeking back past the start of the cut: the engine opens
//  the stream again there (`MPVEngine.seek`), which costs one encoder start,
//  as a seek outside what is buffered always did.

import Foundation

enum PlaylistFromPlace {
    /// A playlist cut to its place, written where mpv can read it.
    struct Cut {
        /// The file to give mpv. `.m3u8`, or ffmpeg won't take it for one.
        let file: URL
        /// Seconds into the film the first segment listed begins at.
        let begins: Double

        func remove() { try? FileManager.default.removeItem(at: file) }
    }

    /// The text of a cut playlist and where it begins.
    struct Trimmed: Equatable {
        var text: String
        var begins: Double
        /// How many segments were left off the front.
        var dropped: Int
    }

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    /// Whether a stream is one to cut: made by the server as it is played,
    /// and opened far enough in for there to be something to leave off.
    static func applies(_ request: EngineLoadRequest) -> Bool {
        request.primesEncode && !request.live && request.startAt > 1
            && request.url.pathExtension.lowercased() == "m3u8"
            && (request.url.scheme == "http" || request.url.scheme == "https")
    }

    /// The stream's playlist, cut at `seconds` and written to a file; nil
    /// when it can't be had or isn't one this knows how to cut, and the
    /// stream is then opened as it always was.
    static func make(_ url: URL, headers: [String: String], at seconds: Double,
                     session: URLSession = session) async -> Cut? {
        do {
            var (text, base) = try await fetch(url, headers: headers, session: session)
            if let variant = variant(of: text) {
                guard let next = URL(string: variant, relativeTo: base)?.absoluteURL else { return nil }
                (text, base) = try await fetch(next, headers: headers, session: session)
            }
            guard let trimmed = trim(text, base: base, at: seconds) else { return nil }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AquariumPlaylists", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(UUID().uuidString + ".m3u8")
            try Data(trimmed.text.utf8).write(to: file, options: .atomic)
            await start(trimmed, headers: headers, session: session)
            return Cut(file: file, begins: trimmed.begins)
        } catch {
            return nil
        }
    }

    /// Everything left from earlier streams; they are only read as a stream opens.
    static func removeAll(except keep: URL? = nil) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AquariumPlaylists", isDirectory: true)
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.lastPathComponent != keep?.lastPathComponent {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The player reads the stream's initialisation file before any
    /// segment, and the server, with no encode running yet, starts one at
    /// the top of the film to make it (see `EncodePrimer`). So the first
    /// segment of the cut is asked for here, one byte of it: by the time
    /// the player opens, the encode is running at the place. The player
    /// has to give the same User-Agent, or the server makes it an encode
    /// of its own.
    private static func start(_ trimmed: Trimmed, headers: [String: String], session: URLSession) async {
        guard let first = firstSegment(of: trimmed.text) else { return }
        var request = URLRequest(url: first, timeoutInterval: 20)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(EncodePrimer.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (bytes, _) = try? await session.bytes(for: request) else { return }
        bytes.task.cancel()
    }

    static func firstSegment(of text: String) -> URL? {
        var next = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") { next = true } else if next, !line.hasPrefix("#"), !line.isEmpty {
                return URL(string: line)
            }
        }
        return nil
    }

    private static func fetch(_ url: URL, headers: [String: String], session: URLSession) async throws -> (String, URL) {
        var request = URLRequest(url: url, timeoutInterval: 8)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = String(data: data, encoding: .utf8) else {
            throw URLError(.badServerResponse)
        }
        return (text, response.url ?? url)
    }

    /// The stream a master playlist offers: its one stream, or the first
    /// where the rest are the same stream offered again. Nil for a playlist
    /// of segments, and for a master with a real choice in it or with sound
    /// or subtitles of its own, which going straight to the segments would
    /// lose.
    ///
    /// Jellyfin lists the stream that was asked for first, and after a copy
    /// of an HDR picture the same size and rate again as SDR encodes, HEVC
    /// and H.264, for a player that can't show the first. mpv can, and of
    /// streams at one rate takes the first; but it reads the start of all
    /// three to find that out, and with more than one listed no playlist
    /// was cut, so a 4K HDR film's copy was started at the top and again at
    /// the place every time it was opened (2026-12-31).
    static func variant(of text: String) -> String? {
        var variants: [(uri: String, rate: String?, size: String?)] = []
        var info: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-MEDIA:") { return nil }
            if line.hasPrefix("#EXT-X-STREAM-INF:") { info = String(line.dropFirst(18)); continue }
            if !line.hasPrefix("#"), !line.isEmpty, let attributes = info {
                variants.append((line, attribute("BANDWIDTH", of: attributes), attribute("RESOLUTION", of: attributes)))
                info = nil
            }
        }
        guard let first = variants.first else { return nil }
        if variants.count == 1 { return first.uri }
        guard first.rate != nil, first.size != nil,
              variants.allSatisfy({ $0.rate == first.rate && $0.size == first.size }) else { return nil }
        return first.uri
    }

    /// The value of `name` in a tag's attribute list; quoted values hold
    /// commas of their own.
    static func attribute(_ name: String, of attributes: String) -> String? {
        var quoted = false
        var parts: [String] = [""]
        for character in attributes {
            if character == "\"" { quoted.toggle() }
            if character == ",", !quoted { parts.append("") } else { parts[parts.count - 1].append(character) }
        }
        for part in parts {
            let pair = part.trimmingCharacters(in: .whitespaces)
            if pair.hasPrefix(name + "=") { return String(pair.dropFirst(name.count + 1)) }
        }
        return nil
    }

    /// The playlist from the segment holding `seconds` on, every address
    /// made whole. Nil for a playlist that isn't a finished list of plain
    /// segments, and when the place is in the first segment anyway.
    static func trim(_ text: String, base: URL, at seconds: Double) -> Trimmed? {
        var header: [String] = []
        var map: String?
        var sequence = 0
        var segments: [(tags: [String], uri: String, length: Double)] = []
        var tags: [String] = []
        var length: Double?
        var ended = false

        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-STREAM-INF") || line.hasPrefix("#EXT-X-KEY")
                || line.hasPrefix("#EXT-X-BYTERANGE") || line.hasPrefix("#EXT-X-DISCONTINUITY") {
                return nil
            }
            if line.hasPrefix("#EXT-X-ENDLIST") { ended = true; continue }
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                sequence = Int(line.dropFirst(22)) ?? 0
            } else if line.hasPrefix("#EXT-X-MAP:") {
                guard let whole = absoluteMap(line, base: base) else { return nil }
                // One for the whole stream. A second would have to be kept
                // with the segments it belongs to.
                if map != nil, !segments.isEmpty { return nil }
                map = whole
            } else if line.hasPrefix("#EXTINF:") {
                length = Double(line.dropFirst(8).prefix { $0 != "," })
                tags.append(line)
            } else if line.hasPrefix("#") {
                if segments.isEmpty, length == nil { header.append(line) } else { tags.append(line) }
            } else {
                guard let seconds = length, let whole = URL(string: line, relativeTo: base)?.absoluteURL else { return nil }
                segments.append((tags, whole.absoluteString, seconds))
                tags = []
                length = nil
            }
        }
        guard ended, header.first == "#EXTM3U", !segments.isEmpty else { return nil }

        var begins = 0.0
        var first: Int?
        for (index, segment) in segments.enumerated() {
            if begins + segment.length > seconds { first = index; break }
            begins += segment.length
        }
        guard var first, first > 0 else { return nil }
        // One segment early: the player then always has the picture just
        // before the place to start from, and a short skip back costs no
        // new stream.
        if first > 1 { first -= 1; begins -= segments[first].length }

        var out = header
        out.append("#EXT-X-MEDIA-SEQUENCE:\(sequence + first)")
        if let map { out.append(map) }
        for segment in segments[first...] {
            out.append(contentsOf: segment.tags)
            out.append(segment.uri)
        }
        out.append("#EXT-X-ENDLIST")
        return Trimmed(text: out.joined(separator: "\n") + "\n", begins: begins, dropped: first)
    }

    /// `#EXT-X-MAP:URI="…"` with its address made whole.
    private static func absoluteMap(_ line: String, base: URL) -> String? {
        guard let open = line.range(of: "URI=\""),
              let close = line[open.upperBound...].firstIndex(of: "\"") else { return nil }
        let address = String(line[open.upperBound..<close])
        guard let whole = URL(string: address, relativeTo: base)?.absoluteURL else { return nil }
        return line.replacingCharacters(in: open.upperBound..<close, with: whole.absoluteString)
    }
}
