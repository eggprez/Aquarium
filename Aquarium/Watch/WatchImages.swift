//  Pictures on the watch: fetched with the token in a header, kept in
//  memory, and read from beside a download when there is a copy there.

import CryptoKit
import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
final class WatchImages {
    static let shared = WatchImages()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        cache.countLimit = 200
    }

    /// Where an item's cover is: the file beside its download, else the server.
    static func url(for item: BaseItem, width: Int = 200) -> URL? {
        if let raw = item.ExternalLogoURL, let local = URL(string: raw), local.isFileURL { return local }
        let art = WatchDownloads.artFile(item.Id)
        if FileManager.default.fileExists(atPath: art.path) { return art }
        if let albumId = item.AlbumId, item.isSong {
            let albumArt = WatchDownloads.artFile(albumId)
            if FileManager.default.fileExists(atPath: albumArt.path) { return albumArt }
        }
        return JellyfinClient.shared.imageURL(for: item, width: width)
    }

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url.absoluteString as NSString) }

    func load(_ url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        if let running = inFlight[url] { return await running.value }
        let task = Task<UIImage?, Never> {
            if url.isFileURL {
                return (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))
            }
            // Kept on disk too: a cover seen once is there the next time,
            // with the server out of reach or the app just launched.
            let kept = Self.keptFile(for: url)
            if let data = await Self.read(kept), let image = UIImage(data: data) { return image }
            guard let data = await JellyfinClient.shared.fetchData(url, accept: "image/*"),
                  let image = UIImage(data: data) else { return nil }
            Self.keep(data, at: kept)
            return image
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { cache.setObject(image, forKey: url.absoluteString as NSString) }
        return image
    }

    // MARK: Kept on disk

    /// The most the kept covers may weigh before the oldest go.
    nonisolated static let keptLimit: Int64 = 24 * 1024 * 1024

    nonisolated static var keptFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("WatchArt", isDirectory: true)
    }

    /// One file per address. The address names the server, the item, the
    /// size and the picture's tag, so a changed cover is a different file.
    nonisolated static func keptFile(for url: URL) -> URL {
        keptFolder.appendingPathComponent(SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    @concurrent
    private nonisolated static func read(_ file: URL) async -> Data? {
        try? Data(contentsOf: file)
    }

    private nonisolated static func keep(_ data: Data, at file: URL) {
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: keptFolder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    /// Drop the oldest kept covers until what is left fits. Run at launch.
    nonisolated static func trimKept(limit: Int64 = keptLimit) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: keptFolder, includingPropertiesForKeys: Array(keys))) ?? [])
            .compactMap { url -> (url: URL, size: Int64, at: Date)? in
                guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
                return (url, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.at > $1.at }
        var total: Int64 = 0
        for file in files {
            total += file.size
            if total > limit { try? FileManager.default.removeItem(at: file.url) }
        }
    }

    /// The copy beside a download changed or went.
    nonisolated static func forget(_ itemId: String) {
        let url = WatchDownloads.artFile(itemId)
        Task { @MainActor in shared.cache.removeObject(forKey: url.absoluteString as NSString) }
    }
}

/// A square cover with a placeholder that says what kind of thing it is.
struct Artwork: View {
    let item: BaseItem
    var size: CGFloat = 40
    var corner: CGFloat = 6

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x3B2A6B), Color(hex: 0x1B2A5B)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: item.isAudiobook ? "book.fill" : (item.isPlaylist ? "music.note.list" : "music.note"))
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: WatchImages.url(for: item, width: Int(size * 2))) {
            guard let url = WatchImages.url(for: item, width: Int(size * 2)) else { image = nil; return }
            if let hit = WatchImages.shared.cached(url) { image = hit; return }
            image = await WatchImages.shared.load(url)
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// The app's purple, restated for the watch.
enum WatchTheme {
    static let accent = Color(hex: 0x8B5CF6)
    static let link = Color(hex: 0xA78BFA)
    static let dim = Color.white.opacity(0.6)
}
