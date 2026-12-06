//  The server dashboard (phase 2): session controls, scheduled tasks and
//  their triggers, the library scan, devices, and restart / shut down. Runs
//  on iPhone, iPad, Mac and Apple TV.
//
//  Every request is checked for its verb, path and body against what the QA
//  server (Jellyfin 12.2.0) took on 2026-12-05. Restart and shut down are
//  only ever tested here, against the stub transport: never against the
//  shared QA server (its check is in each platform's MANUAL.md).

import XCTest
@testable import Aquarium

@MainActor
final class AdminActionsTests: XCTestCase {
    private var savedPoll: Duration = .seconds(2)
    private var savedLimit: TimeInterval = 0
    private var savedSettle: TimeInterval = 0
    private var savedShutdownSettle: TimeInterval = 0
    private var savedUnreachable: (@MainActor () -> Void)?
    private var savedRestarted: (@MainActor () -> Void)?

    override func setUp() async throws {
        ClientStub.install()
        savedPoll = JellyfinClient.restartPollEvery
        savedLimit = JellyfinClient.restartLimit
        savedSettle = JellyfinClient.restartSettle
        savedShutdownSettle = JellyfinClient.shutdownSettle
        savedUnreachable = client.onRequestUnreachable
        savedRestarted = client.onServerRestarted
        client.serverPower = nil
    }

    override func tearDown() async throws {
        client.restartWatch?.cancel()
        client.restartWatch = nil
        client.serverPower = nil
        JellyfinClient.restartPollEvery = savedPoll
        JellyfinClient.restartLimit = savedLimit
        JellyfinClient.restartSettle = savedSettle
        JellyfinClient.shutdownSettle = savedShutdownSettle
        client.onRequestUnreachable = savedUnreachable
        client.onServerRestarted = savedRestarted
        for key in client.administratorAccounts { client.setAdministrator(false, for: key) }
        ClientStub.remove()
    }

    private var client: JellyfinClient { JellyfinClient.shared }

    private func last(_ method: String, _ path: String) -> URLRequest? {
        StubURLProtocol.requests.last { $0.httpMethod == method && $0.url?.path == path }
    }

    private func jsonArray(_ request: URLRequest?) -> [[String: Any]]? {
        guard let data = request?.httpBody else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }

    // MARK: - Sessions

    private static func session(remote: Bool, commands: [String] = [], playing: Bool = false, paused: Bool = false) throws -> AdminSession {
        let item = playing ? #","NowPlayingItem":{"Id":"i","Name":"Big Buck Bunny","Type":"Movie","RunTimeTicks":5960000000}"# : ""
        let json = """
        {"Id":"s1","UserName":"suite-admin","DeviceName":"Admin Target","SupportsRemoteControl":\(remote),
         "SupportsMediaControl":\(remote),"SupportedCommands":\(commands.description),
         "PlayState":{"IsPaused":\(paused),"PositionTicks":0}\(item)}
        """
        return try JSONDecoder().decode(AdminSession.self, from: Data(json.utf8))
    }

    func testOnlyAConnectedSessionTakesCommands() throws {
        // Capabilities reported but no live connection: the server answers
        // 204 to commands and delivers nothing, so nothing is offered.
        let unconnected = try Self.session(remote: false, commands: ["DisplayMessage"], playing: true)
        XCTAssertFalse(unconnected.canMessage)
        XCTAssertFalse(unconnected.canControlPlayback)

        let idle = try Self.session(remote: true, commands: ["DisplayMessage"])
        XCTAssertTrue(idle.canMessage)
        XCTAssertFalse(idle.canControlPlayback, "nothing playing to pause")

        let silent = try Self.session(remote: true, commands: [], playing: true)
        XCTAssertFalse(silent.canMessage, "a client that doesn't show messages")
        XCTAssertTrue(silent.canControlPlayback)
    }

    func testPauseOrResumeFollowsThePlayState() throws {
        XCTAssertEqual(try Self.session(remote: true, playing: true, paused: false).pauseCommand, .pause)
        XCTAssertEqual(try Self.session(remote: true, playing: true, paused: true).pauseCommand, .unpause)
    }

    func testMessageRequest() async throws {
        StubURLProtocol.stub("/Sessions/abc123/Message", method: "POST", status: 204)
        try await client.adminSendMessage(to: "abc123", header: "Message from stub", text: "Back in five")
        let sent = try XCTUnwrap(last("POST", "/Sessions/abc123/Message"))
        let body = try XCTUnwrap(StubURLProtocol.jsonBody(of: sent))
        XCTAssertEqual(body["Header"] as? String, "Message from stub")
        XCTAssertEqual(body["Text"] as? String, "Back in five")
        XCTAssertEqual(body["TimeoutMs"] as? Int, AdminMessage.defaultTimeout)
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testPlaybackCommands() async throws {
        for command in AdminPlayCommand.allCases {
            StubURLProtocol.stub("/Sessions/abc123/Playing/\(command.rawValue)", method: "POST", status: 204)
            try await client.adminPlayback(command, session: "abc123")
            let sent = try XCTUnwrap(last("POST", "/Sessions/abc123/Playing/\(command.rawValue)"), "\(command)")
            XCTAssertNil(sent.httpBody, "no body for \(command)")
        }
        XCTAssertEqual(AdminPlayCommand.allCases.map(\.rawValue), ["Pause", "Unpause", "Stop"])
    }

    /// An administrator without "Control other people's sessions" is
    /// refused Message, Pause and Stop with a 403 (QA 12.2.0): the dashboard
    /// stays and the words say what to change.
    func testRemoteControlRefusalForAnAdministratorSaysWhy() async throws {
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":true}}"#)
        StubURLProtocol.stub("/Sessions/abc/Playing/Pause", method: "POST", status: 403)
        StubURLProtocol.stub("/Sessions/abc/Message", method: "POST", status: 403)
        for call in [{ try await self.client.adminPlayback(.pause, session: "abc") },
                     { try await self.client.adminSendMessage(to: "abc", header: "", text: "hi") }] as [() async throws -> Void] {
            do {
                try await call()
                XCTFail("refused")
            } catch {
                XCTAssertEqual(error.localizedDescription, AdminCopy.remoteControlRefused)
            }
        }
        XCTAssertTrue(client.isAdministrator)
    }

    func testRefusedActionDropsTheFlag() async throws {
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Sessions/abc/Playing/Stop", method: "POST", status: 403)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#) // the server says so
        do {
            try await client.adminPlayback(.stop, session: "abc")
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertFalse(client.isAdministrator)
    }

    // MARK: - Scheduled tasks

    /// Cut down from the QA server's `/ScheduledTasks?isHidden=false`.
    static let tasksJSON = """
    [{"Name":"Scan Media Library","State":"Running","CurrentProgressPercentage":42.4,"Id":"7738148ffcd07979c7ceb148e06b3aed",
      "LastExecutionResult":{"StartTimeUtc":"2026-12-05T15:56:50.409519Z","EndTimeUtc":"2026-12-05T15:56:52.507511Z","Status":"Completed",
        "Name":"Scan Media Library","Key":"RefreshLibrary","Id":"7738148ffcd07979c7ceb148e06b3aed"},
      "Triggers":[{"Type":"IntervalTrigger","IntervalTicks":432000000000}],
      "Description":"Scans your media library for new files and refreshes metadata.","Category":"Library","IsHidden":false,"Key":"RefreshLibrary"},
     {"Name":"Clean Activity Log","State":"Idle","Id":"b461ef918ab28520928183e794350e3c","Triggers":[],
      "Description":"Deletes activity log entries older than the configured age.","Category":"Maintenance","IsHidden":false,"Key":"CleanActivityLog"},
     {"Name":"Extract Chapter Images","State":"Idle","Id":"4e6637c832ed644d1af3370a2506e80a",
      "LastExecutionResult":{"StartTimeUtc":"2026-12-05T07:00:00.297117Z","EndTimeUtc":"2026-12-05T07:00:00.373382Z","Status":"Failed",
        "Name":"Extract Chapter Images","Key":"RefreshChapterImages","Id":"4e6637c832ed644d1af3370a2506e80a","ErrorMessage":"ffmpeg exited"},
      "Triggers":[{"Type":"DailyTrigger","TimeOfDayTicks":72000000000,"MaxRuntimeTicks":144000000000}],
      "Category":"Library","IsHidden":false,"Key":"RefreshChapterImages"},
     {"Name":"Update Plugins","State":"Cancelling","CurrentProgressPercentage":10,"Id":"f9b057c054e9e6daee4a88ffd146a403",
      "Triggers":[{"Type":"StartupTrigger"},{"Type":"IntervalTrigger","IntervalTicks":864000000000}],
      "Category":"Application","IsHidden":false,"Key":"PluginUpdates"}]
    """

    func testTasksDecodeAndGroup() async throws {
        StubURLProtocol.stub("/ScheduledTasks", json: Self.tasksJSON)
        let tasks = try await client.adminTasks()
        XCTAssertEqual(last("GET", "/ScheduledTasks")?.url?.query, "isHidden=false")
        XCTAssertEqual(tasks.count, 4)
        let groups = AdminTask.grouped(tasks)
        XCTAssertEqual(groups.map(\.category), ["Application", "Library", "Maintenance"])
        XCTAssertEqual(groups[1].tasks.map(\.name), ["Extract Chapter Images", "Scan Media Library"])

        let scan = try XCTUnwrap(tasks.first { $0.Key == AdminTask.libraryScanKey })
        XCTAssertEqual(scan.state, .running)
        XCTAssertEqual(try XCTUnwrap(scan.progress), 0.424, accuracy: 0.0001)
        XCTAssertEqual(scan.statusLine, "Running · 42%")
        XCTAssertEqual(scan.LastExecutionResult?.duration ?? 0, 2.098, accuracy: 0.01)

        let never = try XCTUnwrap(tasks.first { $0.Key == "CleanActivityLog" })
        XCTAssertEqual(never.statusLine, "Never run")
        XCTAssertEqual(never.scheduleLine, "Run by hand only")
        XCTAssertNil(never.progress)

        let failed = try XCTUnwrap(tasks.first { $0.Key == "RefreshChapterImages" })
        XCTAssertEqual(failed.LastExecutionResult?.status, .failed)
        XCTAssertTrue(failed.statusLine.hasPrefix("Failed"), failed.statusLine)
        XCTAssertEqual(failed.LastExecutionResult?.status.tone, .bad)

        let stopping = try XCTUnwrap(tasks.first { $0.Key == "PluginUpdates" })
        XCTAssertEqual(stopping.state, .cancelling)
        XCTAssertEqual(stopping.statusLine, "Stopping…")
        XCTAssertEqual(stopping.scheduleLine, "When the server starts; Every 24 hours")
    }

    func testTaskOutcomes() {
        XCTAssertEqual(AdminTaskOutcome(raw: "Completed"), .completed)
        XCTAssertEqual(AdminTaskOutcome(raw: "Cancelled").title, "Stopped")
        XCTAssertEqual(AdminTaskOutcome(raw: "Aborted").tone, .bad)
        XCTAssertEqual(AdminTaskOutcome(raw: "SomethingNew"), .unknown)
        XCTAssertEqual(AdminTaskState(raw: "Running"), .running)
        XCTAssertEqual(AdminTaskState(raw: nil), .idle)
    }

    func testRunAndStopTask() async throws {
        StubURLProtocol.stub("/ScheduledTasks/Running/t1", method: "POST", status: 204)
        try await client.adminRunTask("t1")
        XCTAssertNotNil(last("POST", "/ScheduledTasks/Running/t1"))

        StubURLProtocol.stub("/ScheduledTasks/Running/t1", method: "DELETE", status: 204)
        try await client.adminStopTask("t1")
        XCTAssertNotNil(last("DELETE", "/ScheduledTasks/Running/t1"))

        // Stopping a task that has just finished: the server says 500, which
        // is no news to put on screen.
        StubURLProtocol.stub("/ScheduledTasks/Running/t1", method: "DELETE", status: 500)
        try await client.adminStopTask("t1")

        StubURLProtocol.stub("/ScheduledTasks/Running/t1", method: "POST", status: 404)
        do {
            try await client.adminRunTask("t1")
            XCTFail("an unknown task is an error")
        } catch {}
    }

    func testSetTriggersSendsTheWholeList() async throws {
        StubURLProtocol.stub("/ScheduledTasks/t1/Triggers", method: "POST", status: 204)
        var weekly = AdminTriggerDraft(kind: .weekly)
        weekly.weekday = 2
        weekly.minuteOfDay = 5 * 60
        weekly.limitHours = 2
        try await client.adminSetTriggers([AdminTriggerDraft(kind: .startup).trigger, weekly.trigger], task: "t1")
        let body = try XCTUnwrap(jsonArray(last("POST", "/ScheduledTasks/t1/Triggers")))
        XCTAssertEqual(body.count, 2)
        XCTAssertEqual(body[0] as NSDictionary, ["Type": "StartupTrigger"] as NSDictionary)
        XCTAssertEqual(body[1] as NSDictionary, ["Type": "WeeklyTrigger", "TimeOfDayTicks": 180_000_000_000,
                                                 "DayOfWeek": "Monday", "MaxRuntimeTicks": 72_000_000_000] as NSDictionary)

        try await client.adminSetTriggers([], task: "t1")
        XCTAssertEqual(jsonArray(last("POST", "/ScheduledTasks/t1/Triggers"))?.count, 0, "an empty list clears them")
    }

    // MARK: - The trigger model

    func testTriggersRoundTripFromTheServer() throws {
        // What the QA server holds, read and written back unchanged.
        let json = """
        [{"Type":"DailyTrigger","TimeOfDayTicks":72000000000,"MaxRuntimeTicks":144000000000},
         {"Type":"WeeklyTrigger","TimeOfDayTicks":18000000000,"DayOfWeek":"Saturday"},
         {"Type":"IntervalTrigger","IntervalTicks":9000000000},
         {"Type":"StartupTrigger"}]
        """
        let triggers = try JSONDecoder().decode([AdminTaskTrigger].self, from: Data(json.utf8))
        let drafts = triggers.map(AdminTriggerDraft.init(trigger:))
        XCTAssertEqual(drafts.map(\.kind), [.daily, .weekly, .interval, .startup])
        XCTAssertEqual(drafts[0].minuteOfDay, 2 * 60)
        XCTAssertEqual(drafts[0].limitHours, 4)
        XCTAssertEqual(drafts[1].weekday, 7, "Saturday, Sunday being 1")
        XCTAssertEqual(drafts[1].minuteOfDay, 30)
        XCTAssertEqual(drafts[2].intervalMinutes, 15)
        XCTAssertEqual(drafts.map(\.trigger), triggers, "nothing changed in the round trip")
    }

    func testTriggerSendsOnlyWhatItsKindUses() throws {
        var draft = AdminTriggerDraft(kind: .weekly)
        draft.intervalMinutes = 90
        draft.weekday = 4
        draft.minuteOfDay = 23 * 60 + 30
        XCTAssertNil(draft.trigger.IntervalTicks, "a weekly trigger has no interval")
        XCTAssertEqual(draft.trigger.DayOfWeek, "Wednesday")
        XCTAssertEqual(draft.trigger.TimeOfDayTicks, 846_000_000_000)

        draft.kind = .interval
        XCTAssertNil(draft.trigger.TimeOfDayTicks)
        XCTAssertNil(draft.trigger.DayOfWeek)
        XCTAssertEqual(draft.trigger.IntervalTicks, 54_000_000_000)

        draft.kind = .startup
        let data = try JSONEncoder().encode(draft.trigger)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"Type":"StartupTrigger"}"#, "nil fields are left out")

        draft.kind = .daily
        draft.limitHours = 0.5
        XCTAssertEqual(draft.trigger.MaxRuntimeTicks, 18_000_000_000)
        draft.limitHours = nil
        XCTAssertNil(draft.trigger.MaxRuntimeTicks, "no limit")
    }

    func testTriggerSummaries() {
        var draft = AdminTriggerDraft(kind: .interval)
        draft.intervalMinutes = 60
        XCTAssertEqual(draft.summary, "Every hour")
        draft.intervalMinutes = 1440
        XCTAssertEqual(draft.summary, "Every 24 hours")
        draft.intervalMinutes = 45
        draft.limitHours = 1
        XCTAssertEqual(draft.summary, "Every 45 minutes · up to 1 hour")
        draft.kind = .startup
        draft.limitHours = 1.5
        XCTAssertEqual(draft.summary, "When the server starts · up to 1.5 hours")
        draft.kind = .weekly
        draft.weekday = 1
        draft.limitHours = nil
        XCTAssertTrue(draft.summary.hasPrefix("Every Sunday at "), draft.summary)
        draft.kind = .daily
        XCTAssertTrue(draft.summary.hasPrefix("Every day at "), draft.summary)
    }

    func testUnknownTriggerTypeReadsAsStartupWithoutCrashing() {
        let draft = AdminTriggerDraft(trigger: AdminTaskTrigger(Type: "SomeFutureTrigger"))
        XCTAssertEqual(draft.kind, .startup)
    }

    // MARK: - Library scan

    func testScanAllLibraries() async throws {
        StubURLProtocol.stub("/Library/Refresh", method: "POST", status: 204)
        try await client.adminScanLibraries()
        XCTAssertNotNil(last("POST", "/Library/Refresh"))
        StubURLProtocol.stub("/ScheduledTasks", json: Self.tasksJSON)
        let scan = try await client.adminLibraryScanTask()
        XCTAssertEqual(scan?.name, "Scan Media Library", "progress is read from the scan task")
    }

    // MARK: - Devices

    static let devicesJSON = """
    {"Items":[
      {"Name":"Old iPad","Id":"dev-old","LastUserName":"suite-ipad","AppName":"Aquarium","AppVersion":"1.6","DateLastActivity":"2026-11-02T14:04:55.07Z",
       "Capabilities":{"PlayableMediaTypes":[],"SupportedCommands":[],"SupportsMediaControl":false,"SupportsPersistentIdentifier":true}},
      {"Name":"Aquarium Test iPhone 17","CustomName":"Kitchen phone","Id":"dev-new","LastUserName":"suite-admin","AppName":"Aquarium","AppVersion":"1.7",
       "DateLastActivity":"2026-12-05T16:56:30.789595Z"},
      {"Name":"Living Room","CustomName":"","Id":"dev-mid","LastUserName":"autoqa","AppName":"Jellyfin Web","AppVersion":"10.11",
       "DateLastActivity":"2026-12-01T10:00:00Z"}],
     "TotalRecordCount":3,"StartIndex":0}
    """

    func testDevicesDecodeNewestFirst() async throws {
        StubURLProtocol.stub("/Devices", json: Self.devicesJSON)
        let devices = try await client.adminDevices()
        XCTAssertEqual(devices.map(\.Id), ["dev-new", "dev-mid", "dev-old"])
        XCTAssertEqual(devices[0].displayName, "Kitchen phone")
        XCTAssertTrue(devices[0].hasCustomName)
        XCTAssertEqual(devices[1].displayName, "Living Room", "an empty custom name is no name")
        XCTAssertFalse(devices[1].hasCustomName)
        XCTAssertEqual(devices[2].clientLine, "Aquarium 1.6")
        XCTAssertEqual(AdminDevice.matching(devices, "kitchen").map(\.Id), ["dev-new"])
        XCTAssertEqual(AdminDevice.matching(devices, "SUITE-IPAD").map(\.Id), ["dev-old"])
        XCTAssertEqual(AdminDevice.matching(devices, "jellyfin web").map(\.Id), ["dev-mid"])
        XCTAssertEqual(AdminDevice.matching(devices, "  ").count, 3)
    }

    func testRenameDevice() async throws {
        StubURLProtocol.stub("/Devices/Options", method: "POST", status: 204)
        try await client.adminRenameDevice("A B+C", to: "  Kitchen phone ")
        let sent = try XCTUnwrap(last("POST", "/Devices/Options"))
        XCTAssertEqual(sent.url?.query, "id=A%20B%2BC", "the id is encoded, + included")
        XCTAssertEqual(String(decoding: sent.httpBody ?? Data(), as: UTF8.self), #"{"CustomName":"Kitchen phone"}"#)

        // Blank takes the name away: null, written out, since a missing key
        // would leave the old one.
        try await client.adminRenameDevice("dev", to: "   ")
        let cleared = try XCTUnwrap(last("POST", "/Devices/Options"))
        XCTAssertEqual(String(decoding: cleared.httpBody ?? Data(), as: UTF8.self), #"{"CustomName":null}"#)
    }

    func testDeleteDevice() async throws {
        StubURLProtocol.stub("/Devices", method: "DELETE", status: 204)
        try await client.adminDeleteDevice("dev-old")
        XCTAssertEqual(last("DELETE", "/Devices")?.url?.query, "id=dev-old")
    }

    func testThisDeviceIsNeverDeleted() async {
        do {
            try await client.adminDeleteDevice(client.ownDeviceId)
            XCTFail("deleting this device would sign the app out")
        } catch {
            XCTAssertEqual(error as? AdminActionError, .ownDevice)
        }
        // (The host app's own requests may come and go meanwhile.)
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.httpMethod == "DELETE" }, "nothing was deleted")
    }

    // MARK: - Restart and shut down (stub transport only)

    func testRestartIsWaitedOutAndNotTakenForTheServerGone() async throws {
        JellyfinClient.restartPollEvery = .milliseconds(30)
        JellyfinClient.restartSettle = 60
        JellyfinClient.restartLimit = 60
        var unreachable = 0
        var restarted = 0
        client.onRequestUnreachable = { unreachable += 1 }
        client.onServerRestarted = { restarted += 1 }

        StubURLProtocol.stub("/System/Restart", method: "POST", status: 204)
        StubURLProtocol.stub("/System/Info/Public", StubURLProtocol.Response(error: .cannotConnectToHost))
        StubURLProtocol.stub("/Items", StubURLProtocol.Response(error: .cannotConnectToHost))
        try await client.adminRestart(name: "Mac-mini")
        XCTAssertTrue(client.isWaitingOutRestart)
        XCTAssertEqual(client.currentServerPower, .restarting(server: ClientStub.server, name: "Mac-mini",
                                                                since: try XCTUnwrap(Self.since(client.serverPower))))

        // A page's request finds nobody there while the server restarts.
        _ = try? await client.request("/Items")
        client.confirmOffline()
        XCTAssertFalse(client.isOffline, "a restart isn't the server being lost")
        XCTAssertEqual(unreachable, 0, "and nothing asks whether it is")

        // The server goes away (the probe fails), then answers.
        try await waitFor { StubURLProtocol.requests.contains { $0.url?.path == "/System/Info/Public" } }
        StubURLProtocol.stub("/System/Info/Public", json: #"{"Id":"x","ServerName":"Mac-mini"}"#)
        await client.restartWatch?.value
        XCTAssertEqual(client.serverPower, .restarted(server: ClientStub.server, name: "Mac-mini"))
        XCTAssertFalse(client.isWaitingOutRestart)
        XCTAssertEqual(restarted, 1, "the app is told the server is back")
        XCTAssertFalse(client.isOffline)
        XCTAssertNotNil(last("POST", "/System/Restart"))
    }

    func testWithoutARestartTheSameFailureGoesOffline() async throws {
        // The control for the test above: the same failed request, no restart.
        client.onRequestUnreachable = {}
        StubURLProtocol.stub("/Items", StubURLProtocol.Response(error: .cannotConnectToHost))
        _ = try? await client.request("/Items")
        client.confirmOffline()
        XCTAssertTrue(client.isOffline)
        StubURLProtocol.stub("/Items", json: "{}")
        _ = try? await client.request("/Items")
        XCTAssertFalse(client.isOffline)
    }

    func testRestartThatNeverComesBackFallsBackToTheOrdinaryRules() async throws {
        JellyfinClient.restartPollEvery = .milliseconds(20)
        JellyfinClient.restartLimit = 0.15
        var unreachable = 0
        client.onRequestUnreachable = { unreachable += 1 }
        StubURLProtocol.stub("/System/Restart", method: "POST", status: 204)
        StubURLProtocol.stub("/System/Info/Public", StubURLProtocol.Response(error: .cannotConnectToHost))
        try await client.adminRestart(name: "Mac-mini")
        await client.restartWatch?.value
        XCTAssertEqual(client.serverPower, .restartTimedOut(server: ClientStub.server, name: "Mac-mini"))
        XCTAssertFalse(client.isWaitingOutRestart)
        XCTAssertEqual(unreachable, 1, "the connection is asked about at once")
        XCTAssertTrue(client.serverPower?.sentence.contains("hasn't come back") == true)
    }

    func testRestartTooQuickToSeeSettles() async throws {
        JellyfinClient.restartPollEvery = .milliseconds(20)
        JellyfinClient.restartSettle = 0.1
        client.onServerRestarted = {}
        StubURLProtocol.stub("/System/Restart", method: "POST", status: 204)
        StubURLProtocol.stub("/System/Info/Public", json: #"{"Id":"x"}"#)
        try await client.adminRestart(name: "Mac-mini")
        await client.restartWatch?.value
        XCTAssertEqual(client.serverPower, .restarted(server: ClientStub.server, name: "Mac-mini"))
    }

    func testStartingServerAnswering503IsNotBack() async throws {
        JellyfinClient.restartPollEvery = .milliseconds(20)
        JellyfinClient.restartLimit = 0.2
        client.onRequestUnreachable = {}
        StubURLProtocol.stub("/System/Restart", method: "POST", status: 204)
        StubURLProtocol.stub("/System/Info/Public", status: 503)
        try await client.adminRestart(name: "Mac-mini")
        await client.restartWatch?.value
        XCTAssertEqual(client.serverPower, .restartTimedOut(server: ClientStub.server, name: "Mac-mini"))
    }

    func testRefusedRestartChangesNothing() async throws {
        StubURLProtocol.stub("/System/Restart", method: "POST", status: 403)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#) // the server says so
        do {
            try await client.adminRestart(name: "Mac-mini")
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertNil(client.serverPower)
        XCTAssertFalse(client.isWaitingOutRestart)
    }

    func testShutDownIsSaidPlainly() async throws {
        JellyfinClient.shutdownSettle = 60
        StubURLProtocol.stub("/System/Shutdown", method: "POST", status: 204)
        try await client.adminShutdown(name: "Mac-mini")
        XCTAssertNotNil(last("POST", "/System/Shutdown"))
        let power = try XCTUnwrap(client.currentServerPower)
        XCTAssertTrue(power.isShutDown)
        XCTAssertTrue(power.sentence.contains("You shut down Mac-mini"), power.sentence)
        XCTAssertFalse(client.isWaitingOutRestart, "a shut down isn't waited out")

        // One last answer on the way down doesn't undo it...
        StubURLProtocol.stub("/Items", json: "{}")
        _ = try? await client.request("/Items")
        XCTAssertTrue(client.currentServerPower?.isShutDown == true)

        // ...but answering well after does: someone started it again.
        JellyfinClient.shutdownSettle = 0
        _ = try? await client.request("/Items")
        XCTAssertNil(client.serverPower)
    }

    func testAnotherServersPowerIsNotThisOnes() {
        client.serverPower = .shutDown(server: "http://elsewhere.invalid", name: "Other", since: .now)
        XCTAssertNil(client.currentServerPower)
        client.serverPower = .restarting(server: "http://elsewhere.invalid", name: "Other", since: .now)
        XCTAssertFalse(client.isWaitingOutRestart)
    }

    // MARK: - Helpers

    private static func since(_ power: ServerPower?) -> Date? {
        if case .restarting(_, _, let since)? = power { return since }
        return nil
    }

    private func waitFor(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { XCTFail("timed out"); return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
