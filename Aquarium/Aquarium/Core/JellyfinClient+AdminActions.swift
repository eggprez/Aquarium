//  The server dashboard's actions (phase 2): session controls, scheduled
//  tasks, a library scan, restart and shut down, and devices.
//
//  Every call goes through `adminRequest`, so a refusal closes the dashboard
//  the same way a read does. Endpoints, verbs and bodies were checked against
//  Jellyfin 12.2.0 on 2026-12-05; what they answer is noted in
//  `AdminActionModels.swift`.

import Foundation

/// An action the app won't send.
enum AdminActionError: LocalizedError, Equatable {
    /// Deleting the device this app is signed in from would sign it out.
    case ownDevice

    var errorDescription: String? {
        switch self {
        case .ownDevice: "This is the device you're using. Deleting it would sign Aquarium out, so it can't be deleted from here."
        }
    }
}

extension JellyfinClient {
    // MARK: - Sessions

    // Messages and playback commands also need the account's own "Control
    // other people's sessions": an administrator without it is refused with
    // a 403 (QA 12.2.0, 2026-12-05), which says so rather than "try again".

    /// Show a message on a session's screen.
    func adminSendMessage(to sessionId: String, header: String, text: String,
                          timeoutMs: Int? = AdminMessage.defaultTimeout) async throws {
        try await adminRequest("/Sessions/\(Self.pathId(sessionId))/Message", method: "POST",
                               body: AdminMessage(Header: header, Text: text, TimeoutMs: timeoutMs),
                               stillAdministrator: AdminCopy.remoteControlRefused)
    }

    /// Pause, resume or stop what a session is playing.
    func adminPlayback(_ command: AdminPlayCommand, session sessionId: String) async throws {
        try await adminRequest("/Sessions/\(Self.pathId(sessionId))/Playing/\(command.path)", method: "POST",
                               stillAdministrator: AdminCopy.remoteControlRefused)
    }

    // MARK: - Scheduled tasks

    /// The tasks the web dashboard lists (hidden ones left out).
    func adminTasks() async throws -> [AdminTask] {
        try await adminGet([AdminTask].self, "/ScheduledTasks?isHidden=false")
    }

    func adminTask(_ id: String) async throws -> AdminTask {
        try await adminGet(AdminTask.self, "/ScheduledTasks/\(Self.pathId(id))")
    }

    func adminRunTask(_ id: String) async throws {
        try await adminRequest("/ScheduledTasks/Running/\(Self.pathId(id))", method: "POST")
    }

    /// Ask a running task to stop. The server answers 500 for one that has
    /// already finished; that is not worth an error on screen.
    func adminStopTask(_ id: String) async throws {
        do {
            try await adminRequest("/ScheduledTasks/Running/\(Self.pathId(id))", method: "DELETE")
        } catch APIError.server(let status, _) where status == 500 {
            return
        }
    }

    /// Replace a task's triggers with these (an empty list leaves it to be
    /// run by hand).
    func adminSetTriggers(_ triggers: [AdminTaskTrigger], task id: String) async throws {
        try await adminRequest("/ScheduledTasks/\(Self.pathId(id))/Triggers", method: "POST", body: triggers)
    }

    /// Scan every library. Its progress is the "Scan Media Library" task's
    /// (`AdminTask.libraryScanKey`).
    func adminScanLibraries() async throws {
        try await adminRequest("/Library/Refresh", method: "POST")
    }

    /// The library scan task, or nil on a server that names it otherwise.
    func adminLibraryScanTask() async throws -> AdminTask? {
        try await adminTasks().first { $0.Key == AdminTask.libraryScanKey }
    }

    // MARK: - Devices

    /// Every device the server knows, newest first. No paging on the server
    /// (thousands on a busy one), so a long wait is allowed.
    func adminDevices() async throws -> [AdminDevice] {
        let page = try await adminGet(AdminDevicePage.self, "/Devices", timeout: 90)
        return AdminDevice.ordered(page.Items ?? [])
    }

    /// This app's own device id, as the server knows it.
    var ownDeviceId: String { prefs.deviceId }

    /// Give a device a name of the administrator's own; blank takes it away.
    func adminRenameDevice(_ id: String, to name: String) async throws {
        try await adminRequest("/Devices/Options?\(Self.query(["id": id]))", method: "POST",
                               body: AdminDeviceOptions(name: name))
    }

    /// Forget a device: the server revokes its sign-in. Never this app's own.
    func adminDeleteDevice(_ id: String) async throws {
        guard id != ownDeviceId else { throw AdminActionError.ownDevice }
        try await adminRequest("/Devices?\(Self.query(["id": id]))", method: "DELETE")
    }

    nonisolated static func query(_ items: [String: String]) -> String {
        var comps = URLComponents()
        comps.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // `+` survives URLComponents as itself and a server reads it as a space.
        return (comps.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
    }

    // MARK: - Restart and shut down

    /// How often a restart is checked on, and how long it is given. Vars so
    /// the unit tests can make them short.
    nonisolated(unsafe) static var restartPollEvery: Duration = .seconds(2)
    nonisolated(unsafe) static var restartLimit: TimeInterval = 180
    /// A server that answers throughout for this long after a restart was
    /// asked for restarted too quickly to see go, or didn't restart at all;
    /// either way it is there.
    nonisolated(unsafe) static var restartSettle: TimeInterval = 30
    /// How long after a shut down an answer is taken to mean it was started
    /// again, rather than one last answer on the way down.
    nonisolated(unsafe) static var shutdownSettle: TimeInterval = 20

    /// Whether a restart of the signed-in server is being waited out.
    var isWaitingOutRestart: Bool {
        guard let power = serverPower, power.isRestarting else { return false }
        return power.server == session?.server
    }

    /// What the app has done to this server's power, if anything; another
    /// server's (an account switched since) is none of this one's business.
    var currentServerPower: ServerPower? {
        guard let power = serverPower, power.server == session?.server else { return nil }
        return power
    }

    /// Restart the server, then wait for it to come back without the app
    /// treating the gap as the server being lost. `name` is what to call it.
    func adminRestart(name: String) async throws {
        guard let base = session?.server else { throw APIError.notConfigured }
        try await adminRequest("/System/Restart", method: "POST")
        serverPower = .restarting(server: base, name: name, since: .now)
        restartWatch?.cancel()
        restartWatch = Task { [weak self] in await self?.waitOutRestart(server: base, name: name) }
    }

    /// Shut the server down. The app then says plainly that it is off.
    func adminShutdown(name: String) async throws {
        guard let base = session?.server else { throw APIError.notConfigured }
        try await adminRequest("/System/Shutdown", method: "POST")
        restartWatch?.cancel()
        serverPower = .shutDown(server: base, name: name, since: .now)
    }

    /// Forget a finished restart's outcome (the page has shown it).
    func clearServerPower() {
        guard let power = serverPower, !power.isRestarting else { return }
        serverPower = nil
    }

    /// Any answer from the server. A shut-down server that answers some
    /// while later has been started again.
    func serverAnswered() {
        guard case .shutDown(let server, _, let since)? = serverPower, server == session?.server,
              Date().timeIntervalSince(since) > Self.shutdownSettle else { return }
        serverPower = nil
    }

    /// Ask the server whether it's up, every `restartPollEvery`, until it has
    /// been seen gone and back, or has answered throughout for
    /// `restartSettle`, or `restartLimit` runs out.
    func waitOutRestart(server: String, name: String) async {
        let started = Date()
        var wentAway = false
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.restartPollEvery)
            guard !Task.isCancelled, serverPower?.isRestarting == true else { return }
            let up = await restartProbe(server)
            let elapsed = Date().timeIntervalSince(started)
            if !up {
                wentAway = true
            } else if wentAway || elapsed >= Self.restartSettle {
                serverPower = .restarted(server: server, name: name)
                onServerRestarted?()
                return
            }
            if elapsed >= Self.restartLimit {
                serverPower = .restartTimedOut(server: server, name: name)
                // Back to the ordinary rules, and asked at once.
                onRequestUnreachable?()
                return
            }
        }
    }

    /// Whether the server answers its public info with a 200. A starting
    /// Jellyfin answers 503 for a while; that isn't up.
    private func restartProbe(_ server: String) async -> Bool {
        do {
            _ = try await request("/System/Info/Public", server: server, token: "", countsForOffline: false, timeout: 4)
            return true
        } catch {
            return false
        }
    }
}
