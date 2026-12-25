import AVFoundation
import Network

/// Files under Documents/www, served to this phone only.
final class LoopbackServer {
    private let listener: NWListener, root: URL
    private let queue = DispatchQueue(label: "loopback")
    var asked: [String] = []

    init(root: URL, port: UInt16) throws {
        self.root = root
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        how.allowLocalEndpointReuse = true
        listener = try NWListener(using: how)
        listener.newConnectionHandler = { [weak self] c in self?.answer(c) }
        listener.start(queue: queue)
    }

    func stop() { listener.cancel() }

    private func answer(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self, let data, let line = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n").first else { return c.cancel() }
            let parts = line.components(separatedBy: " ")
            let path = parts.count > 1 ? parts[1].components(separatedBy: "?")[0] : "/"
            self.asked.append(path)
            let body = path.contains("..") ? nil : try? Data(contentsOf: self.root.appendingPathComponent(path), options: .mappedIfSafe)
            let type = path.hasSuffix("m3u8") ? "application/vnd.apple.mpegurl" : "video/mp4"
            var out = Data("HTTP/1.1 \(body == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(type)\r\nContent-Length: \(body?.count ?? 0)\r\nConnection: close\r\n\r\n".utf8)
            if let body { out.append(body) }
            c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
        }
    }
}

/// One stream made into a package by iOS, the way the app asks for it.
final class PackageDownload: NSObject, AVAssetDownloadDelegate {
    private(set) var place: URL?
    private(set) var ended = false
    private(set) var error: Error?
    private(set) var chose: [String] = []

    func start(_ url: URL) {
        let session = AVAssetDownloadURLSession(
            configuration: .background(withIdentifier: "phonehelper.\(UUID().uuidString)"),
            assetDownloadDelegate: self, delegateQueue: OperationQueue())
        session.makeAssetDownloadTask(downloadConfiguration: AVAssetDownloadConfiguration(asset: AVURLAsset(url: url), title: "Helper test")).resume()
    }

    func urlSession(_ s: URLSession, assetDownloadTask t: AVAssetDownloadTask, willDownloadTo location: URL) { place = location }
    func urlSession(_ s: URLSession, assetDownloadTask t: AVAssetDownloadTask, didFinishDownloadingTo location: URL) { place = location }
    func urlSession(_ s: URLSession, assetDownloadTask t: AVAssetDownloadTask, willDownloadVariants v: [AVAssetVariant]) {
        chose = v.map { "\($0.videoAttributes?.videoRange.rawValue ?? "?") \($0.peakBitRate ?? 0)" }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { error = e; ended = true }
}
