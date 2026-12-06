//  The server dashboard (phase 1): reading the admin endpoints, and the
//  administrator flag the dashboard is shown on. Runs on iPhone, iPad, Mac
//  and Apple TV.
//
//  The JSON here is cut down from what the QA server (Jellyfin 12.2.0)
//  answered on 2026-12-05, with its field names and shapes unchanged.

import XCTest
@testable import Aquarium

@MainActor
final class AdminDashboardTests: XCTestCase {
    override func setUp() async throws {
        ClientStub.install()
        clearFlags()
    }

    override func tearDown() async throws {
        clearFlags()
        ClientStub.remove()
    }

    private var client: JellyfinClient { JellyfinClient.shared }
    private var key: String { client.session?.accountKey ?? "" }

    private func clearFlags() {
        let client = JellyfinClient.shared
        for key in client.administratorAccounts { client.setAdministrator(false, for: key) }
    }

    private static func me(admin: Bool) -> String {
        #"{"Name":"stub","Id":"\#(ClientStub.userId)","Policy":{"IsAdministrator":\#(admin),"IsDisabled":false,"EnableAllFolders":true}}"#
    }

    // MARK: - The administrator flag

    func testAdministratorFromPolicy() async {
        StubURLProtocol.stub("/Users/Me", json: Self.me(admin: true))
        XCTAssertFalse(client.isAdministrator, "nothing known yet")
        await client.refreshAdministrator()
        XCTAssertTrue(client.isAdministrator)
        XCTAssertTrue(AdminFlags.load().contains(key), "kept between launches")
    }

    func testOrdinaryAccountIsNotAdministrator() async {
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users/Me", json: Self.me(admin: false))
        await client.refreshAdministrator()
        XCTAssertFalse(client.isAdministrator, "the server's answer replaces the kept one")
        XCTAssertFalse(AdminFlags.load().contains(key))
    }

    func testMissingPolicyIsNotAdministrator() async {
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users/Me", json: #"{"Name":"stub","Id":"x"}"#)
        await client.refreshAdministrator()
        XCTAssertFalse(client.isAdministrator)
    }

    func testNoAnswerKeepsTheFlag() async {
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users/Me", status: 500)
        await client.refreshAdministrator()
        XCTAssertTrue(client.isAdministrator, "a server error says nothing about the account")
        StubURLProtocol.stub("/Users/Me", StubURLProtocol.Response(error: .notConnectedToInternet))
        await client.refreshAdministrator()
        XCTAssertTrue(client.isAdministrator, "nor does no answer")
    }

    func testFlagIsPerAccount() {
        client.setAdministrator(true, for: "http://other.invalid|someone")
        XCTAssertFalse(client.isAdministrator, "another account's flag isn't this one's")
        client.setAdministrator(true, for: key)
        XCTAssertTrue(client.isAdministrator)
    }

    func testForbiddenDropsTheFlag() async {
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/System/Logs", status: 403)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#) // the server says so
        do {
            _ = try await client.adminLogFiles()
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertFalse(client.isAdministrator, "the server is the authority")
        XCTAssertFalse(AdminFlags.load().contains(key))
        XCTAssertNotNil(client.session, "a refusal is not a sign-out")
    }

    func testUnauthorizedWithLiveTokenDropsTheFlag() async {
        // A 401 whose token /Users/Me still accepts is a refusal of the call,
        // not of the session.
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/System/ActivityLog/Entries", status: 401)
        StubURLProtocol.stub("/Users/Me", json: Self.me(admin: false))
        do {
            _ = try await client.adminActivity(start: 0)
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertFalse(client.isAdministrator)
        XCTAssertNotNil(client.session)
    }

    /// An administrator was turned out of Users on a real server (12.4.0,
    /// 2026-12-05) by one refused call: a refusal is only believed when
    /// `/Users/Me` agrees.
    func testRefusalWhileStillAnAdministratorKeepsTheDashboard() async {
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users", status: 403)
        StubURLProtocol.stub("/Users/Me", json: Self.me(admin: true))
        do {
            _ = try await client.adminUsers()
            XCTFail("the call itself still fails")
        } catch {
            XCTAssertNotEqual(error as? AdminError, .notAdministrator)
            XCTAssertEqual(error.localizedDescription, AdminCopy.refusedAnyway)
        }
        XCTAssertTrue(client.isAdministrator, "the server still says administrator")
        XCTAssertTrue(AdminFlags.load().contains(key))

        // A 401 the token survives, the same.
        StubURLProtocol.stub("/Users", status: 401)
        _ = try? await client.adminUsers()
        XCTAssertTrue(client.isAdministrator)
    }

    func testRefusalWithNoAnswerFromMeKeepsTheDashboard() async {
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Users", status: 403)
        StubURLProtocol.stub("/Users/Me", status: 502)
        do {
            _ = try await client.adminUsers()
            XCTFail("should throw")
        } catch {
            XCTAssertNotEqual(error as? AdminError, .notAdministrator)
            if case APIError.server(let status, _)? = error as? APIError {
                XCTAssertEqual(status, 403, "the refusal as it came")
            } else {
                XCTFail("expected the server's refusal, got \(error)")
            }
        }
        XCTAssertTrue(client.isAdministrator, "no answer says nothing about the account")
    }

    func testAQuietCallsRefusalKeepsTheDashboard() async {
        // A user's Access page reads channels with try?: a refusal there used
        // to drop the flag with nothing on screen to say why.
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Channels", status: 403)
        StubURLProtocol.stub("/Users/Me", json: Self.me(admin: true))
        let channels = (try? await client.adminChannels()) ?? []
        XCTAssertTrue(channels.isEmpty)
        XCTAssertTrue(client.isAdministrator)
    }

    func testServerErrorKeepsTheFlag() async {
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/System/Logs", status: 500)
        do {
            _ = try await client.adminLogFiles()
            XCTFail("should throw")
        } catch {
            XCTAssertNotEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertTrue(client.isAdministrator, "a server error isn't a refusal")
    }

    func testRefusalBecomesNotAllowedState() async {
        let state = await AdminState<Int>.load { throw AdminError.notAdministrator }
        XCTAssertEqual(state?.isNotAllowed, true)
        let failed = await AdminState<Int>.load { throw APIError.message("boom") }
        if case .failed(let message) = failed { XCTAssertEqual(message, "boom") } else { XCTFail("expected failed") }
        let kept = await AdminState<Int>.load(keeping: .loaded(3)) { throw APIError.message("blip") }
        XCTAssertEqual(kept?.value, 3, "a refresh that fails keeps what is on screen")
        let refusedEvenSo = await AdminState<Int>.load(keeping: .loaded(3)) { throw AdminError.notAdministrator }
        XCTAssertEqual(refusedEvenSo?.isNotAllowed, true, "but a refusal never does")
        let cancelled = await AdminState<Int>.load { throw CancellationError() }
        XCTAssertNil(cancelled)
    }

    // MARK: - Calls and decoding

    func testSystemInfo() async throws {
        StubURLProtocol.stub("/System/Info", json: """
        {"OperatingSystemDisplayName":"","HasPendingRestart":true,"IsShuttingDown":false,"SupportsLibraryMonitor":true,
         "WebSocketPortNumber":8196,"CompletedInstallations":[],"CanSelfRestart":true,"CanLaunchWebBrowser":false,
         "ProgramDataPath":"/srv/jf","WebPath":"/opt/jellyfin-web","ItemsByNamePath":"/srv/jf/metadata",
         "CachePath":"/srv/jf/cache","LogPath":"/srv/jf/log","InternalMetadataPath":"/srv/jf/metadata",
         "TranscodingTempPath":"/srv/jf/cache/transcodes","CastReceiverApplications":[{"Id":"F007D354","Name":"Stable"}],
         "HasUpdateAvailable":false,"EncoderLocation":"System","SystemArchitecture":"X64",
         "LocalAddress":"http://127.0.0.1:8196","ServerName":"Mac-mini","Version":"12.2.0",
         "ProductName":"Jellyfin Server","OperatingSystem":"","Id":"58502ec87f6c4629bfeafa2999840d0f","StartupWizardCompleted":true}
        """)
        let info = try await client.adminSystemInfo()
        XCTAssertEqual(info.ServerName, "Mac-mini")
        XCTAssertEqual(info.Version, "12.2.0")
        XCTAssertNil(info.operatingSystem, "12.x leaves both names empty")
        XCTAssertEqual(info.attention, ["Restart needed"])
        XCTAssertEqual(info.paths.map(\.name), ["Data", "Cache", "Logs", "Metadata", "People and genres", "Transcodes", "Web client"])
        XCTAssertEqual(info.paths.first?.path, "/srv/jf")
    }

    func testOperatingSystemFromOlderServer() throws {
        let info = try JSONDecoder().decode(AdminSystemInfo.self, from: Data(#"{"OperatingSystem":"Linux","OperatingSystemDisplayName":"Debian GNU/Linux 12"}"#.utf8))
        XCTAssertEqual(info.operatingSystem, "Debian GNU/Linux 12")
        let bare = try JSONDecoder().decode(AdminSystemInfo.self, from: Data(#"{"OperatingSystem":"Linux"}"#.utf8))
        XCTAssertEqual(bare.operatingSystem, "Linux")
        XCTAssertEqual(bare.attention, [])
    }

    func testStorageGroupsByDisk() async throws {
        StubURLProtocol.stub("/System/Info/Storage", json: """
        {"ProgramDataFolder":{"Path":"/srv/jf","FreeSpace":250,"UsedSpace":750,"StorageType":"Fixed","DeviceId":"/"},
         "WebFolder":{"Path":"/opt/web","FreeSpace":250,"UsedSpace":750,"StorageType":"Fixed","DeviceId":"/"},
         "CacheFolder":{"Path":"/srv/jf/cache","FreeSpace":250,"UsedSpace":750,"StorageType":"Fixed","DeviceId":"/"},
         "Libraries":[{"Id":"7e64","Name":"Music","Folders":[{"Path":"/mnt/media/music","FreeSpace":100,"UsedSpace":900,"StorageType":"Network","DeviceId":"/mnt/media"}]},
                      {"Id":"5c4d","Name":"Films","Folders":[{"Path":"/mnt/media/films","FreeSpace":100,"UsedSpace":900,"StorageType":"Network","DeviceId":"/mnt/media"}]}]}
        """)
        let storage = try await client.adminStorage()
        let disks = try XCTUnwrap(storage).disks
        XCTAssertEqual(disks.count, 2, "one row per disk")
        XCTAssertEqual(disks[0].names, ["Data", "Cache", "Web client"])
        XCTAssertEqual(disks[1].names, ["Music", "Films"])
        XCTAssertEqual(disks[1].storage.fractionUsed ?? 0, 0.9, accuracy: 0.0001)
    }

    func testStorageMissingOnOlderServer() async throws {
        StubURLProtocol.stub("/System/Info/Storage", status: 404)
        let storage = try await client.adminStorage()
        XCTAssertNil(storage, "a server before 10.11 has no storage endpoint")
    }

    func testSessionsAskForTheRecentWindowAndPutPlayingFirst() async throws {
        StubURLProtocol.stub("/Sessions", json: """
        [{"Id":"idle","UserName":"suite-ipad","Client":"Aquarium","ApplicationVersion":"1.7","DeviceName":"iPad",
          "LastActivityDate":"2026-12-05T16:20:37.931238Z","PlayState":{"CanSeek":false,"IsPaused":false}},
         {"Id":"older-idle","UserName":"suite-tv","Client":"Aquarium","DeviceName":"Apple TV",
          "LastActivityDate":"2026-12-05T15:00:00.0000000Z"},
         {"Id":"tx","UserId":"u1","UserName":"suite-tv","Client":"Aquarium","ApplicationVersion":"1.7","DeviceName":"Apple TV",
          "LastActivityDate":"2026-12-05T14:00:00Z",
          "NowPlayingItem":{"Name":"Our Mrs. Reynolds","Id":"ep3","Type":"Episode","SeriesName":"Firefly","ParentIndexNumber":1,"IndexNumber":3,"RunTimeTicks":26000000000},
          "PlayState":{"PositionTicks":2790419999,"CanSeek":true,"IsPaused":true,"PlayMethod":"Transcode","RepeatMode":"RepeatNone"},
          "TranscodingInfo":{"AudioCodec":"aac","VideoCodec":"h264","Container":"mp4","IsVideoDirect":false,"IsAudioDirect":false,
            "Bitrate":8200000,"Framerate":23.976,"CompletionPercentage":12.5,"Width":1920,"Height":1080,"AudioChannels":2,
            "HardwareAccelerationType":"videotoolbox","TranscodeReasons":["VideoCodecNotSupported","AudioChannelsNotSupported"]}}]
        """)
        let sessions = try await client.adminSessions()
        let asked = StubURLProtocol.requests.last { $0.url?.path == "/Sessions" }
        XCTAssertEqual(asked?.url?.query, "activeWithinSeconds=960", "without it the server lists every device ever seen")
        XCTAssertEqual(sessions.map(\.Id), ["tx", "idle", "older-idle"], "playing first, then most recent")

        let playing = sessions[0]
        XCTAssertEqual(playing.who, "suite-tv")
        XCTAssertEqual(playing.deviceLine, "Apple TV · Aquarium 1.7")
        XCTAssertEqual(playing.nowPlayingLine, "Firefly · S1E3 · Our Mrs. Reynolds")
        XCTAssertEqual(playing.positionLine, "4:39 of 43:20")
        XCTAssertEqual(playing.progress ?? 0, 0.1073, accuracy: 0.001)
        XCTAssertEqual(playing.method, .transcode)
        XCTAssertEqual(playing.TranscodingInfo?.reasons, ["Video codec not supported", "Too many audio channels"])
        XCTAssertEqual(playing.TranscodingInfo?.summary, "H264 1920×1080 · AAC 2ch · 8.2 Mbps · VideoToolbox")

        XCTAssertNil(sessions[1].method, "an idle session has no play method")
        XCTAssertNil(sessions[1].positionLine)
    }

    func testPlayMethods() {
        XCTAssertEqual(AdminPlayMethod(playMethod: "DirectPlay", transcoding: nil), .directPlay)
        XCTAssertEqual(AdminPlayMethod(playMethod: "DirectStream", transcoding: nil), .directStream)
        let remux = AdminTranscodingInfo(IsVideoDirect: true, IsAudioDirect: true)
        XCTAssertEqual(AdminPlayMethod(playMethod: "Transcode", transcoding: remux), .directStream,
                       "both streams copied is a remux, which Jellyfin calls a transcode")
        let audioOnly = AdminTranscodingInfo(AudioCodec: "aac", IsVideoDirect: true, IsAudioDirect: false)
        XCTAssertEqual(AdminPlayMethod(playMethod: "Transcode", transcoding: audioOnly), .transcode)
        XCTAssertEqual(audioOnly.summary, "Video copied · AAC")
        XCTAssertEqual(AdminPlayMethod(playMethod: nil, transcoding: audioOnly), .transcode)
    }

    func testTranscodeReasonWords() {
        XCTAssertEqual(AdminPlayMethod.reasonWords("ContainerBitrateExceedsLimit"), "Bitrate over the limit")
        XCTAssertEqual(AdminPlayMethod.reasonWords("SubtitleCodecNotSupported"), "Subtitles need burning in")
        XCTAssertEqual(AdminPlayMethod.reasonWords("SomeFutureReason"), "Some future reason", "a reason this list predates still reads")
    }

    func testActivityPage() async throws {
        StubURLProtocol.stub("/System/ActivityLog/Entries", json: """
        {"Items":[{"Id":59160,"Name":"suite-ipad successfully authenticated","ShortOverview":"IP address: 127.0.0.1",
                   "Type":"AuthenticationSucceeded","Date":"2026-12-05T16:20:34.21323Z","UserId":"05ee","Severity":"Information"},
                  {"Id":59159,"Name":"Scan media library failed","Overview":"Disk not found","Type":"TaskFailed",
                   "Date":"2026-12-05T16:20:34.212825Z","Severity":"Error"},
                  {"Id":59158,"Name":"Failed login","Type":"AuthenticationFailed","Date":"2026-12-05T16:20:31Z","Severity":"Warning"}],
         "TotalRecordCount":59160,"StartIndex":50}
        """)
        let page = try await client.adminActivity(start: 50, limit: 25)
        let asked = StubURLProtocol.requests.last { $0.url?.path == "/System/ActivityLog/Entries" }
        XCTAssertEqual(asked?.url?.query, "startIndex=50&limit=25")
        XCTAssertEqual(page.TotalRecordCount, 59160)
        let items = try XCTUnwrap(page.Items)
        XCTAssertEqual(items.map(\.severity), [.information, .error, .warning])
        XCTAssertEqual(items.map(\.severity.tone), [.neutral, .bad, .warn])
        XCTAssertNotNil(items[0].date, "seven-digit fractions and none both parse")
        XCTAssertNotNil(items[2].date)
        XCTAssertEqual(AdminSeverity(raw: nil), .information)
        XCTAssertEqual(AdminSeverity(raw: "Critical"), .critical)
    }

    func testLogFilesNewestFirst() async throws {
        StubURLProtocol.stub("/System/Logs", json: """
        [{"DateCreated":"2026-12-04T07:00:00.4632421Z","DateModified":"2026-12-05T04:58:34.423713Z","Size":119353,"Name":"log_20261204.log"},
         {"DateCreated":"2026-12-05T05:01:51.6027045Z","DateModified":"2026-12-05T16:20:34.2108757Z","Size":105848,"Name":"log_20261205.log"},
         {"DateCreated":"2026-12-05T16:20:26Z","DateModified":"2026-12-05T16:20:26.4684747Z","Size":18919,"Name":"FFmpeg.Remux-2026-12-05.log"}]
        """)
        let files = try await client.adminLogFiles()
        XCTAssertEqual(files.map(\.Name), ["log_20261205.log", "FFmpeg.Remux-2026-12-05.log", "log_20261204.log"])
        XCTAssertEqual(files[0].sizeText, Format.bytes(105848))
    }

    func testLogFileIsAskedForByEncodedName() async throws {
        StubURLProtocol.stub("/System/Logs/Log", StubURLProtocol.Response(headers: ["Content-Type": "text/plain"], body: Data("one\ntwo\n".utf8)))
        let data = try await client.adminLog(named: "FFmpeg.Transcode-2026 12&x.log")
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "one\ntwo\n")
        let asked = StubURLProtocol.requests.last { $0.url?.path == "/System/Logs/Log" }
        XCTAssertEqual(asked?.url?.query, "name=FFmpeg.Transcode-2026%2012%26x.log")
    }

    // MARK: - The log reader's text

    func testLogTextSplitsAndKeepsTheEnd() {
        let text = AdminLogText(data: Data("a\nb\r\nc\n".utf8))
        XCTAssertEqual(text.lines, ["a", "b", "c"])
        XCTAssertFalse(text.isTruncated)

        let many = (1...10).map { "line \($0)" }.joined(separator: "\n")
        let cut = AdminLogText(data: Data(many.utf8), limit: 4)
        XCTAssertTrue(cut.isTruncated)
        XCTAssertEqual(cut.lines, ["line 7", "line 8", "line 9", "line 10"], "the end of a log is the part read")
    }

    func testLogTextFilterAndSeverity() {
        let log = """
        [2026-12-05 00:01:51.595 -05:00] [INF] [44] UserManager: Authentication request for "suite-watch" has succeeded.
        [2026-12-05 00:01:52.001 -05:00] [WRN] [12] Slow response from metadata provider
        [2026-12-05 00:01:53.100 -05:00] [ERR] [7] Error processing request
        """
        let text = AdminLogText(data: Data(log.utf8))
        XCTAssertEqual(text.matching("").count, 3)
        XCTAssertEqual(text.matching("ERROR").map(\.index), [2], "case ignored, original line numbers kept")
        XCTAssertEqual(text.lines.map(AdminLogText.severity), [.information, .warning, .error])
    }
}
