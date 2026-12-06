//  A session for the server dashboard's controls to act on (phase 2), so no
//  test ever messages, pauses or stops another suite's app.
//
//      let target = try AdminTarget.start(playing: true)   // its own device
//      defer { target.stop() }
//      ... message it, pause it, rename its device in the app ...
//      XCTAssertTrue(target.waitFor(message: "Hello"))
//
//  It signs in as suite-admin from a device of its own
//  ("aquarium-admin-target-<suite>", shown as "Admin Target <suite>"), says
//  it shows messages and takes media control, and holds the websocket that
//  Jellyfin delivers commands over: without one the server reports
//  `SupportsRemoteControl` false and drops what is sent (checked 2026-12-05).
//  With `playing`, it reports Big Buck Bunny playing, and answers Pause,
//  Unpause and Stop as a player would, so the dashboard's row follows.
//
//  Everything it receives is kept in `received`, in order.

import Foundation
import XCTest

final class AdminTarget: @unchecked Sendable {
    let server: String
    let token: String
    let sessionId: String
    let deviceId: String
    let deviceName: String
    private let socket: URLSessionWebSocketTask
    private let lock = NSLock()
    private var log: [[String: Any]] = []
    private var itemId: String?
    private var paused = false
    private var stopped = false
    private var keepAlive: DispatchSourceTimer?

    static func deviceId(for suite: String = QA.suite) -> String { "aquarium-admin-target-\(suite)" }
    static func deviceName(for suite: String = QA.suite) -> String { "Admin Target \(suite)" }

    private init(server: String, token: String, sessionId: String, deviceId: String, deviceName: String) {
        self.server = server
        self.token = token
        self.sessionId = sessionId
        self.deviceId = deviceId
        self.deviceName = deviceName
        var req = URLRequest(url: URL(string: server.replacingOccurrences(of: "http", with: "ws", options: .anchored) + "/socket")!)
        req.setValue(Self.header(deviceId: deviceId, deviceName: deviceName, token: token), forHTTPHeaderField: "Authorization")
        socket = URLSession.shared.webSocketTask(with: req)
    }

    /// Signs in, connects, and (with `playing`) starts reporting playback.
    /// Skips when there is no suite-admin to sign in as.
    static func start(playing: Bool = false, server: String = QA.server) throws -> AdminTarget {
        guard let account = QA.account(named: "suite-admin") else {
            throw XCTSkip("no suite-admin (an administrator) in suite-accounts.txt")
        }
        let id = deviceId(), name = deviceName()
        let auth = try call(server: server, header: header(deviceId: id, deviceName: name, token: nil), "POST",
                            "/Users/AuthenticateByName", body: ["Username": account.name, "Pw": account.password])
        let json = (try JSONSerialization.jsonObject(with: auth)) as? [String: Any] ?? [:]
        guard let token = json["AccessToken"] as? String,
              let session = (json["SessionInfo"] as? [String: Any])?["Id"] as? String
        else { throw JellyfinAPI.Failure.noAnswer("/Users/AuthenticateByName") }
        let target = AdminTarget(server: server, token: token, sessionId: session, deviceId: id, deviceName: name)
        try target.request("POST", "/Sessions/Capabilities/Full", body: [
            "PlayableMediaTypes": ["Video", "Audio"],
            "SupportedCommands": ["DisplayMessage"],
            "SupportsMediaControl": true,
        ])
        target.socket.resume()
        target.receive()
        target.startKeepAlive()
        if playing {
            let items = try JSONSerialization.jsonObject(with: target.request(
                "GET", "/Items?Recursive=true&IncludeItemTypes=Movie&SearchTerm=Big%20Buck%20Bunny&Limit=1")) as? [String: Any]
            guard let item = (items?["Items"] as? [[String: Any]])?.first?["Id"] as? String else {
                throw XCTSkip("Big Buck Bunny isn't on the QA server")
            }
            target.lock.withLock { target.itemId = item }
            try target.request("POST", "/Sessions/Playing", body: [
                "ItemId": item, "PositionTicks": 600_000_000, "CanSeek": true, "PlayMethod": "DirectPlay", "IsPaused": false,
            ])
        }
        // The server marks the session controllable once the socket is up.
        let end = Date().addingTimeInterval(10)
        while Date() < end {
            if target.isControllable() { break }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return target
    }

    /// Signs the target out and closes its socket. Its device stays (it is
    /// this suite's own, reused next run).
    func stop() {
        if lock.withLock({ itemId != nil && !stopped }) { reportStopped() }
        keepAlive?.cancel()
        try? request("POST", "/Sessions/Logout")
        socket.cancel(with: .goingAway, reason: nil)
    }

    // MARK: - What it was sent

    /// Every message received over the socket, oldest first.
    var received: [[String: Any]] { lock.withLock { log } }

    /// The text of every DisplayMessage received.
    var messages: [String] {
        received.compactMap { m in
            guard m["MessageType"] as? String == "GeneralCommand",
                  let data = m["Data"] as? [String: Any], data["Name"] as? String == "DisplayMessage",
                  let args = data["Arguments"] as? [String: Any] else { return nil }
            return args["Text"] as? String
        }
    }

    /// The play-state commands received, in order ("Pause", "Unpause", "Stop").
    var playCommands: [String] {
        received.compactMap { m in
            guard m["MessageType"] as? String == "Playstate" else { return nil }
            return (m["Data"] as? [String: Any])?["Command"] as? String
        }
    }

    func waitFor(message text: String, timeout: TimeInterval = 15) -> Bool {
        wait(timeout) { self.messages.contains(text) }
    }

    func waitFor(command: String, timeout: TimeInterval = 15) -> Bool {
        wait(timeout) { self.playCommands.contains(command) }
    }

    /// Whether the server now lists this session as taking commands.
    func isControllable() -> Bool {
        guard let data = try? request("GET", "/Sessions?activeWithinSeconds=960"),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
              let me = list.first(where: { $0["Id"] as? String == sessionId }) else { return false }
        return me["SupportsRemoteControl"] as? Bool == true
    }

    /// The device's custom name as the server holds it, nil for none.
    func customName() throws -> String? {
        let data = try request("GET", "/Devices/Options?id=\(deviceId)")
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let name = json?["CustomName"] as? String
        return name?.isEmpty == true ? nil : name
    }

    /// Puts the device's own name back (no custom one).
    func clearCustomName() {
        _ = try? request("POST", "/Devices/Options?id=\(deviceId)", body: ["CustomName": NSNull()])
    }

    // MARK: - Plumbing

    /// Jellyfin closes a socket that stays quiet past the keep-alive it
    /// announces (`ForceKeepAlive`, 60 s on 12.x); the session then stops
    /// taking commands mid-test. A KeepAlive every 20 s, as its clients send.
    private func startKeepAlive() {
        let send: @Sendable () -> Void = { [weak self] in
            self?.socket.send(.string(#"{"MessageType":"KeepAlive"}"#)) { _ in }
        }
        // On a queue of its own: the test's main thread is often blocked
        // waiting, and a run-loop timer there wouldn't fire.
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: 20)
        timer.setEventHandler(handler: send)
        timer.resume()
        keepAlive = timer
    }

    private func receive() {
        socket.receive { [weak self] result in
            guard let self else { return }
            guard case .success(let message) = result else { return }
            if case .string(let text) = message,
               let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] {
                self.lock.withLock { self.log.append(json) }
                self.answer(json)
            }
            self.receive()
        }
    }

    /// Plays along: a paused player reports itself paused, a stopped one
    /// reports it stopped, so the dashboard's next refresh shows it.
    private func answer(_ message: [String: Any]) {
        guard message["MessageType"] as? String == "Playstate",
              let command = (message["Data"] as? [String: Any])?["Command"] as? String,
              let item = lock.withLock({ itemId }) else { return }
        switch command {
        case "Pause", "Unpause", "PlayPause":
            let isPaused = lock.withLock { () -> Bool in
                paused = command == "Pause" ? true : command == "Unpause" ? false : !paused
                return paused
            }
            try? request("POST", "/Sessions/Playing/Progress", body: [
                "ItemId": item, "PositionTicks": 600_000_000, "IsPaused": isPaused, "CanSeek": true, "PlayMethod": "DirectPlay",
            ])
        case "Stop":
            reportStopped()
        default:
            break
        }
    }

    private func reportStopped() {
        guard let item = lock.withLock({ itemId }) else { return }
        lock.withLock { stopped = true }
        try? request("POST", "/Sessions/Playing/Stopped", body: ["ItemId": item, "PositionTicks": 600_000_000])
    }

    private func wait(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }

    private static func header(deviceId: String, deviceName: String, token: String?) -> String {
        var h = "MediaBrowser Client=\"Aquarium Admin Target\", Device=\"\(deviceName)\", DeviceId=\"\(deviceId)\", Version=\"1.0\""
        if let token { h += ", Token=\"\(token)\"" }
        return h
    }

    @discardableResult
    func request(_ method: String, _ path: String, body: Any? = nil) throws -> Data {
        try Self.call(server: server, header: Self.header(deviceId: deviceId, deviceName: deviceName, token: token),
                      method, path, body: body)
    }

    @discardableResult
    private static func call(server: String, header: String, _ method: String, _ path: String,
                             body: Any? = nil, timeout: TimeInterval = 15) throws -> Data {
        guard let url = URL(string: server + path) else { throw JellyfinAPI.Failure.noAnswer(path) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(header, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (Data?, URLResponse?) = (nil, nil)
        URLSession.shared.dataTask(with: req) { data, response, _ in
            result = (data, response)
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 2)
        guard let http = result.1 as? HTTPURLResponse else { throw JellyfinAPI.Failure.noAnswer(path) }
        guard (200..<300).contains(http.statusCode) else { throw JellyfinAPI.Failure.status(http.statusCode, path) }
        return result.0 ?? Data()
    }
}
