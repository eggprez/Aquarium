//  The server dashboard (phase 5): the server's configuration objects.
//  Decoding, the whole-object round trip for every object (fields this app
//  doesn't model and `PluginRepositories` go back untouched), saving only
//  what changed onto the object as it is now, validation, what a
//  networking change would do to this app's own connection, and which
//  changes need a restart. Live TV's tuner and guide calls.
//
//  Fixtures are the QA server's own objects (Jellyfin 12.2.0, 2026-12-05)
//  plus a field no version of this app knows. Every save here goes to a
//  stub: the QA server's transcoding, network, general and Live TV objects
//  are never changed by a test (real checks in MANUAL.md). Runs on iPhone,
//  iPad, Mac and Apple TV (the models are shared; only the pages are
//  iPhone, iPad and Mac).

import XCTest
@testable import Aquarium

@MainActor
final class AdminConfigTests: XCTestCase {
    override func setUp() async throws {
        ClientStub.install()
    }

    override func tearDown() async throws {
        for key in client.administratorAccounts { client.setAdministrator(false, for: key) }
        ClientStub.remove()
    }

    private var client: JellyfinClient { JellyfinClient.shared }

    private func last(_ method: String, _ path: String) -> URLRequest? {
        StubURLProtocol.requests.last { $0.httpMethod == method && $0.url?.path == path }
    }

    private func count(_ method: String, _ path: String) -> Int {
        StubURLProtocol.requests.filter { $0.httpMethod == method && $0.url?.path == path }.count
    }

    private func query(_ request: URLRequest?, _ name: String) -> [String] {
        guard let url = request?.url else { return [] }
        return (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { $0.name == name }.compactMap(\.value)
    }

    private func json(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }

    private func config(_ text: String) throws -> AdminConfig {
        try JSONDecoder().decode(AdminConfig.self, from: Data(text.utf8))
    }

    private func set(_ kind: AdminConfigKind, _ text: String) throws -> AdminConfigSet {
        var s = AdminConfigSet()
        s[kind] = try config(text)
        return s
    }

    private func field(_ groups: [AdminConfigGroup], _ id: String, file: StaticString = #filePath, line: UInt = #line) throws -> AdminConfigField {
        try XCTUnwrap(groups.flatMap(\.fields).first { $0.id == id }, "no field \(id)", file: file, line: line)
    }

    // MARK: - Fixtures (the QA server's, trimmed, plus `FutureField`)

    static let generalJSON = """
    {"EnableMetrics":false,"IsPortAuthorized":true,"QuickConnectAvailable":true,"MetadataPath":"",
     "PreferredMetadataLanguage":"en","MetadataCountryCode":"US","SortRemoveWords":["the","a","an"],
     "MinResumePct":5,"MaxResumePct":90,"MinResumeDurationSeconds":300,"MinAudiobookResume":5,"MaxAudiobookResume":5,
     "LibraryMonitorDelay":60,"ImageSavingConvention":"Legacy",
     "MetadataOptions":[{"ItemType":"MusicVideo","DisabledMetadataFetchers":["The Open Movie Database"]}],
     "ServerName":"","UICulture":"en-US","RemoteClientBitrateLimit":0,"EnableFolderView":false,
     "PluginRepositories":[{"Name":"Jellyfin Stable","Url":"https://repo.jellyfin.org/files/plugin/manifest.json","Enabled":true}],
     "CorsHosts":["*"],"ActivityLogRetentionDays":30,"LibraryScanFanoutConcurrency":0,"ParallelImageEncodingLimit":0,
     "CastReceiverApplications":[{"Id":"F007D354","Name":"Stable"}],
     "TrickplayOptions":{"EnableHwAcceleration":false,"ScanBehavior":"NonBlocking","Interval":10000,"WidthResolutions":[320],
       "TileWidth":10,"TileHeight":10,"Qscale":4,"JpegQuality":90,"ProcessThreads":1},
     "IsStartupWizardCompleted":true,"FutureField":{"Nested":[1,2.5,"x",null,true]}}
    """

    static let encodingJSON = """
    {"EncodingThreadCount":-1,"DownMixAudioBoost":2,"MaxMuxingQueueSize":2048,"EnableThrottling":false,
     "ThrottleDelaySeconds":180,"EnableSegmentDeletion":false,"SegmentKeepSeconds":720,
     "HardwareAccelerationType":"videotoolbox","EncoderAppPathDisplay":"/Applications/Jellyfin.app/Contents/MacOS/ffmpeg",
     "VaapiDevice":"/dev/dri/renderD128","EnableTonemapping":true,"EnableVideoToolboxTonemapping":true,
     "TonemappingAlgorithm":"bt2390","TonemappingPeak":100,"H264Crf":23,"H265Crf":28,"EncoderPreset":"auto",
     "EnableHardwareEncoding":true,"HardwareDecodingCodecs":["h264","hevc","mpeg2video","vp9","av1"],
     "AllowOnDemandMetadataBasedKeyframeExtractionForExtensions":["mkv"],"FutureField":7}
    """

    static let networkJSON = """
    {"BaseUrl":"","EnableHttps":false,"RequireHttps":false,"CertificatePath":"","CertificatePassword":"",
     "InternalHttpPort":8196,"InternalHttpsPort":8930,"PublicHttpPort":8196,"PublicHttpsPort":8930,
     "AutoDiscovery":false,"EnableUPnP":false,"EnableIPv4":true,"EnableIPv6":false,"EnableRemoteAccess":true,
     "LocalNetworkSubnets":[],"LocalNetworkAddresses":[],"KnownProxies":[],"IgnoreVirtualInterfaces":true,
     "VirtualInterfaceNames":["veth"],"PublishedServerUriBySubnet":["all=https://example.test"],
     "RemoteIPFilter":[],"IsRemoteIPFilterBlacklist":false,"FutureField":"keep"}
    """

    static let livetvJSON = """
    {"EnableRecordingSubfolders":false,
     "TunerHosts":[{"Id":"b026c584","Url":"/qa/livetv/channels.m3u","Type":"m3u","FriendlyName":"QA Tuner","TunerCount":0}],
     "ListingProviders":[{"Id":"30726a12","Type":"xmltv","Path":"/qa/livetv/guide.xml","EnableAllTuners":true,"ChannelMappings":[]}],
     "PrePaddingSeconds":0,"PostPaddingSeconds":0,"RecordingPostProcessorArguments":"\\"{path}\\"",
     "SaveRecordingNFO":true,"SaveRecordingImages":true,"FutureField":[1]}
    """

    // MARK: - The objects

    func testEveryObjectGoesBackExactlyAsItCame() throws {
        for text in [Self.generalJSON, Self.encodingJSON, Self.networkJSON, Self.livetvJSON, #"{"SplashscreenEnabled":false}"#] {
            let decoded = try config(text)
            let again = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? NSDictionary
            let original = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary
            XCTAssertEqual(again, original, "a round trip changed \(text.prefix(40))")
        }
    }

    func testPathsAndNestedValues() throws {
        var general = try config(Self.generalJSON)
        XCTAssertEqual(general[["TrickplayOptions", "Interval"]], .number(10000))
        XCTAssertNil(general[["CachePath"]], "an unset path isn't sent by the server at all")
        general[["TrickplayOptions", "Interval"]] = .number(5000)
        XCTAssertEqual(general.raw["TrickplayOptions"]?.object?["JpegQuality"], .number(90), "the rest of the nested object stays")
        general[["Brand", "New"]] = .bool(true)
        XCTAssertEqual(general.raw["Brand"], .object(["New": .bool(true)]))
        XCTAssertEqual(AdminConfigKind.general.path, "/System/Configuration")
        XCTAssertEqual(AdminConfigKind.network.path, "/System/Configuration/network")
        XCTAssertEqual(AdminConfigKind.livetv.path, "/System/Configuration/livetv")
    }

    func testEveryFieldIdIsUniqueOnItsPage() {
        for groups in [AdminConfigFields.general, AdminConfigFields.playback, AdminConfigFields.network,
                       AdminConfigFields.branding, AdminConfigFields.liveTV] {
            let ids = groups.flatMap(\.fields).map(\.id)
            // The transcode folder sits on two pages and once on each.
            XCTAssertEqual(Set(ids).count, ids.count, "a field twice: \(ids)")
        }
        XCTAssertEqual(AdminConfigFields.kinds(AdminConfigFields.playback), [.general, .encoding])
        XCTAssertEqual(AdminConfigFields.kinds(AdminConfigFields.network), [.network])
    }

    // MARK: - Saving whole

    func testGeneralSaveSendsTheWholeObjectWithThePluginCatalog() async throws {
        StubURLProtocol.stub("/System/Configuration", method: "GET", json: Self.generalJSON)
        StubURLProtocol.stub("/System/Configuration", method: "POST", status: 204)
        let original = try set(.general, Self.generalJSON)
        var draft = original
        let name = try field(AdminConfigFields.general, "ServerName")
        draft.setText(name, "Living Room")
        try await client.adminSaveConfig(AdminConfigFields.general.flatMap(\.fields), from: original, to: draft)

        let body = try json(last("POST", "/System/Configuration")?.httpBody)
        XCTAssertEqual(body["ServerName"] as? String, "Living Room")
        let repos = try XCTUnwrap(body["PluginRepositories"] as? [[String: Any]], "the plugin catalog would be wiped")
        XCTAssertEqual(repos.first?["Url"] as? String, "https://repo.jellyfin.org/files/plugin/manifest.json")
        XCTAssertNotNil(body["FutureField"], "a field this app doesn't know goes back")
        XCTAssertNotNil(body["MetadataOptions"])
        XCTAssertNotNil(body["CastReceiverApplications"])
        XCTAssertEqual(body["IsStartupWizardCompleted"] as? Bool, true)
        XCTAssertEqual((body["TrickplayOptions"] as? [String: Any])?["Interval"] as? Int, 10000)
        let sent = try JSONSerialization.jsonObject(with: XCTUnwrap(last("POST", "/System/Configuration")?.httpBody)) as? NSDictionary
        let expected = try JSONSerialization.jsonObject(with: Data(Self.generalJSON.utf8), options: .mutableContainers) as? NSMutableDictionary
        expected?["ServerName"] = "Living Room"
        XCTAssertEqual(sent, expected, "only the server name changed")
    }

    func testASaveGoesOntoTheObjectAsItIsNow() async throws {
        // Someone changed the retention meanwhile; this page only changes the name.
        let fresh = Self.generalJSON.replacingOccurrences(of: #""ActivityLogRetentionDays":30"#, with: #""ActivityLogRetentionDays":60"#)
        StubURLProtocol.stub("/System/Configuration", method: "GET", json: fresh)
        StubURLProtocol.stub("/System/Configuration", method: "POST", status: 204)
        let original = try set(.general, Self.generalJSON)
        var draft = original
        draft.setText(try field(AdminConfigFields.general, "ServerName"), "Den")
        try await client.adminSaveConfig(AdminConfigFields.general.flatMap(\.fields), from: original, to: draft)
        let body = try json(last("POST", "/System/Configuration")?.httpBody)
        XCTAssertEqual(body["ActivityLogRetentionDays"] as? Int, 60, "the other change was put back")
        XCTAssertEqual(body["ServerName"] as? String, "Den")
        XCTAssertEqual(count("GET", "/System/Configuration"), 2, "read before the save and after it")
    }

    func testPlaybackSavesOnlyTheObjectsItChanged() async throws {
        StubURLProtocol.stub("/System/Configuration/encoding", method: "GET", json: Self.encodingJSON)
        StubURLProtocol.stub("/System/Configuration/encoding", method: "POST", status: 204)
        StubURLProtocol.stub("/System/Configuration", method: "GET", json: Self.generalJSON)
        var original = try set(.encoding, Self.encodingJSON)
        original[.general] = try config(Self.generalJSON)
        var draft = original
        draft.setNumberText(try field(AdminConfigFields.playback, "H264Crf"), "20")
        try await client.adminSaveConfig(AdminConfigFields.playback.flatMap(\.fields), from: original, to: draft)
        let body = try json(last("POST", "/System/Configuration/encoding")?.httpBody)
        XCTAssertEqual(body["H264Crf"] as? Int, 20)
        XCTAssertEqual(body["HardwareDecodingCodecs"] as? [String], ["h264", "hevc", "mpeg2video", "vp9", "av1"])
        XCTAssertEqual(body["EncoderAppPathDisplay"] as? String, "/Applications/Jellyfin.app/Contents/MacOS/ffmpeg")
        XCTAssertEqual(body["FutureField"] as? Int, 7)
        XCTAssertEqual(count("POST", "/System/Configuration"), 0, "the general object wasn't changed, so it isn't sent")
    }

    func testACodecToggleChangesOnlyThatCodec() throws {
        let decodeVP8 = try field(AdminConfigFields.playback, "HardwareDecodingCodecs.vp8")
        let decodeAV1 = try field(AdminConfigFields.playback, "HardwareDecodingCodecs.av1")
        let original = try set(.encoding, Self.encodingJSON)
        var draft = original
        draft.setMember(decodeVP8, true)
        draft.setMember(decodeAV1, false)
        XCTAssertEqual(draft[.encoding].raw["HardwareDecodingCodecs"]?.strings, ["h264", "hevc", "mpeg2video", "vp9", "vp8"])
        // Meanwhile the server lost MPEG-2: the save keeps that, and changes VP8 and AV1 only.
        var fresh = original
        fresh[.encoding].raw["HardwareDecodingCodecs"] = .array([.string("h264"), .string("hevc"), .string("av1")])
        let merged = AdminConfigDiff.merged(AdminConfigFields.playback.flatMap(\.fields), from: original, to: draft, onto: fresh)
        XCTAssertEqual(merged[.encoding].raw["HardwareDecodingCodecs"]?.strings, ["h264", "hevc", "vp8"])
        let changes = AdminConfigDiff.changes(AdminConfigFields.playback.flatMap(\.fields), from: original, to: draft)
        XCTAssertEqual(changes.map(\.sentence), ["Decode VP8: Off → On", "Decode AV1: On → Off"])
    }

    func testNetworkSaveIsWholeAndKeepsWhatTheAppDoesntShow() async throws {
        StubURLProtocol.stub("/System/Configuration/network", method: "GET", json: Self.networkJSON)
        StubURLProtocol.stub("/System/Configuration/network", method: "POST", status: 204)
        let original = try set(.network, Self.networkJSON)
        var draft = original
        draft.setListText(try field(AdminConfigFields.network, "KnownProxies"), "10.0.0.2, proxy.lan")
        try await client.adminSaveConfig(AdminConfigFields.network.flatMap(\.fields), from: original, to: draft)
        let body = try json(last("POST", "/System/Configuration/network")?.httpBody)
        XCTAssertEqual(body["KnownProxies"] as? [String], ["10.0.0.2", "proxy.lan"])
        XCTAssertEqual(body["PublishedServerUriBySubnet"] as? [String], ["all=https://example.test"], "left to the web, kept")
        XCTAssertEqual(body["InternalHttpPort"] as? Int, 8196)
        XCTAssertEqual(body["CertificatePassword"] as? String, "")
        XCTAssertEqual(body["FutureField"] as? String, "keep")
    }

    func testBrandingSave() async throws {
        let stored = #"{"SplashscreenEnabled":false}"#
        StubURLProtocol.stub("/System/Configuration/branding", method: "GET", json: stored)
        StubURLProtocol.stub("/System/Configuration/branding", method: "POST", status: 204)
        let original = try set(.branding, stored)
        var draft = original
        draft.setText(AdminConfigFields.loginDisclaimer, "Ask Sam for an account.")
        draft.setText(AdminConfigFields.customCss, ".skinHeader { display: none; }")
        try await client.adminSaveConfig(AdminConfigFields.branding.flatMap(\.fields), from: original, to: draft)
        let body = try json(last("POST", "/System/Configuration/branding")?.httpBody)
        XCTAssertEqual(body["LoginDisclaimer"] as? String, "Ask Sam for an account.")
        XCTAssertEqual(body["CustomCss"] as? String, ".skinHeader { display: none; }")
        XCTAssertEqual(body["SplashscreenEnabled"] as? Bool, false)
    }

    func testRecordingSettingsKeepTunersAndGuides() async throws {
        StubURLProtocol.stub("/System/Configuration/livetv", method: "GET", json: Self.livetvJSON)
        StubURLProtocol.stub("/System/Configuration/livetv", method: "POST", status: 204)
        let original = try set(.livetv, Self.livetvJSON)
        var draft = original
        let early = try field(AdminConfigFields.liveTV, "PrePaddingSeconds")
        draft.setNumberText(early, "2")
        XCTAssertEqual(draft[.livetv].raw["PrePaddingSeconds"], .number(120), "minutes are kept as seconds")
        try await client.adminSaveConfig(AdminConfigFields.liveTV.flatMap(\.fields), from: original, to: draft)
        let body = try json(last("POST", "/System/Configuration/livetv")?.httpBody)
        XCTAssertEqual(body["PrePaddingSeconds"] as? Int, 120)
        XCTAssertEqual((body["TunerHosts"] as? [[String: Any]])?.first?["Id"] as? String, "b026c584")
        XCTAssertEqual((body["ListingProviders"] as? [[String: Any]])?.first?["Path"] as? String, "/qa/livetv/guide.xml")
        XCTAssertEqual(body["RecordingPostProcessorArguments"] as? String, "\"{path}\"")
    }

    func testNothingIsSentWhenAValueIsRefused() async throws {
        StubURLProtocol.stub("/System/Configuration/network", method: "GET", json: Self.networkJSON)
        let original = try set(.network, Self.networkJSON)
        var draft = original
        draft.setNumberText(try field(AdminConfigFields.network, "InternalHttpPort"), "70000")
        do {
            try await client.adminSaveConfig(AdminConfigFields.network.flatMap(\.fields), from: original, to: draft)
            XCTFail("a port past 65535 was sent")
        } catch {
            XCTAssertEqual(error as? AdminConfigRefusal, .invalid("Enter a number from 1 to 65535."))
        }
        XCTAssertTrue(StubURLProtocol.requests.filter { $0.url?.path.hasPrefix("/System/Configuration") == true }.isEmpty)
    }

    func testAMissingFolderIsCaughtBeforeSaving() async throws {
        StubURLProtocol.stub("/Environment/ValidatePath", method: "POST", status: 404)
        let original = try set(.general, Self.generalJSON)
        var draft = original
        let cache = try field(AdminConfigFields.general, "CachePath")
        draft.setText(cache, "/nowhere")
        do {
            try await client.adminCheckFolders(AdminConfigFields.general.flatMap(\.fields), from: original, to: draft)
            XCTFail("a missing folder passed")
        } catch {
            XCTAssertEqual(error as? AdminConfigRefusal, .folderMissing("/nowhere"))
        }
        let body = try json(last("POST", "/Environment/ValidatePath")?.httpBody)
        XCTAssertEqual(body["Path"] as? String, "/nowhere")
        XCTAssertEqual(body["IsFile"] as? Bool, false)
    }

    func testARefusedSaveClosesTheDashboard() async throws {
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/System/Configuration/branding", method: "GET", json: "{}")
        StubURLProtocol.stub("/System/Configuration/branding", method: "POST", status: 403)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#) // the server says so
        let original = try set(.branding, "{}")
        var draft = original
        draft.setFlag(try field(AdminConfigFields.branding, "SplashscreenEnabled"), true)
        do {
            try await client.adminSaveConfig(AdminConfigFields.branding.flatMap(\.fields), from: original, to: draft)
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertFalse(client.isAdministrator)
    }

    // MARK: - Changes, in words

    func testChangesAreSaidPlainlyAndAPasswordNeverShows() throws {
        let original = try set(.network, Self.networkJSON)
        var draft = original
        let fields = AdminConfigFields.network.flatMap(\.fields)
        draft.setText(try field(AdminConfigFields.network, "CertificatePassword"), "hunter2")
        draft.setFlag(try field(AdminConfigFields.network, "EnableRemoteAccess"), false)
        draft.setListText(try field(AdminConfigFields.network, "LocalNetworkSubnets"), "192.168.1.0/24\n10.0.0.0/8")
        let changes = AdminConfigDiff.changes(fields, from: original, to: draft)
        XCTAssertEqual(changes.map(\.sentence), [
            "Certificate Password: None → Set",
            "LAN Networks: None → 192.168.1.0/24, 10.0.0.0/8",
            "Remote Access: On → Off",
        ])
        XCTAssertFalse(changes.map(\.sentence).joined().contains("hunter2"))
    }

    func testUnitsAreShownAndKeptInTheServersOwn() throws {
        let original = try set(.general, Self.generalJSON)
        var draft = original
        let limit = try field(AdminConfigFields.playback, "RemoteClientBitrateLimit")
        draft.setNumberText(limit, "1.5")
        XCTAssertEqual(draft[.general].raw["RemoteClientBitrateLimit"], .number(1_500_000))
        XCTAssertEqual(draft.numberText(limit), "1.5")
        let interval = try field(AdminConfigFields.playback, "TrickplayOptions.Interval")
        XCTAssertEqual(original.numberText(interval), "10", "kept in milliseconds, shown in seconds")
        let changes = AdminConfigDiff.changes([limit], from: original, to: draft)
        XCTAssertEqual(changes.first?.sentence, "Internet Limit: 0 Mbps → 1.5 Mbps")
    }

    func testTypingANumberBackIsNoChange() throws {
        let original = try set(.general, Self.generalJSON)
        var draft = original
        let delay = try field(AdminConfigFields.general, "LibraryMonitorDelay")
        draft.setNumberText(delay, "6")
        draft.setNumberText(delay, "60")
        XCTAssertTrue(AdminConfigDiff.changes([delay], from: original, to: draft).isEmpty)
        let name = try field(AdminConfigFields.general, "CachePath")
        draft.setText(name, "")
        XCTAssertNil(draft[.general].raw["CachePath"], "clearing a field the server never had isn't a change")
    }

    func testABoolChoiceIsSentAsABool() throws {
        let original = try set(.network, Self.networkJSON)
        var draft = original
        let mode = try field(AdminConfigFields.network, "IsRemoteIPFilterBlacklist")
        XCTAssertEqual(draft.choice(mode), "false")
        draft.setChoice(mode, "true")
        XCTAssertEqual(draft[.network].raw["IsRemoteIPFilterBlacklist"], .bool(true))
        XCTAssertEqual(AdminConfigDiff.changes([mode], from: original, to: draft).first?.sentence,
                       "Filter Mode: Allow only these → Block these")
    }

    // MARK: - Validation

    private func problems(_ groups: [AdminConfigGroup], _ kind: AdminConfigKind, _ json: String,
                          _ change: (inout AdminConfigSet) throws -> Void) throws -> [String: String] {
        let original = try set(kind, json)
        var draft = original
        try change(&draft)
        return Dictionary(uniqueKeysWithValues: AdminConfigValidation.problems(groups.flatMap(\.fields), from: original, to: draft)
            .map { ($0.fieldId, $0.message) })
    }

    func testPortsMustBeInRangeAndDifferent() throws {
        let port = try field(AdminConfigFields.network, "InternalHttpPort")
        XCTAssertEqual(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setNumberText(port, "0") }["InternalHttpPort"],
                       "Enter a number from 1 to 65535.")
        XCTAssertEqual(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setNumberText(port, "80a") }["InternalHttpPort"],
                       "Enter a whole number.")
        XCTAssertEqual(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setNumberText(port, "") }["InternalHttpPort"],
                       "Enter a number.")
        XCTAssertEqual(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setNumberText(port, "8930") }["InternalHttpPort"],
                       "HTTP and HTTPS need different ports.")
        XCTAssertTrue(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setNumberText(port, "8096") }.isEmpty)
    }

    func testAddressesAndNetworksMustBeWellFormed() throws {
        let lan = try field(AdminConfigFields.network, "LocalNetworkSubnets")
        let proxies = try field(AdminConfigFields.network, "KnownProxies")
        let binds = try field(AdminConfigFields.network, "LocalNetworkAddresses")
        func lanProblem(_ text: String) throws -> String? {
            try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setListText(lan, text) }["LocalNetworkSubnets"]
        }
        XCTAssertNil(try lanProblem("192.168.1.0/24, 10.0.0.0/8, fd00::/8, 172.16.4.4"))
        XCTAssertEqual(try lanProblem("192.168.1.0/33"), "“192.168.1.0/33” isn't an IP address or a network such as 192.168.1.0/24.")
        XCTAssertNotNil(try lanProblem("192.168.1"))
        XCTAssertNotNil(try lanProblem("home"))
        XCTAssertNil(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setListText(proxies, "proxy.lan, 10.0.0.2, ::1") }["KnownProxies"])
        XCTAssertNotNil(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setListText(proxies, "bad host!") }["KnownProxies"])
        XCTAssertNil(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setListText(binds, "en0, 192.168.1.5") }["LocalNetworkAddresses"])
        XCTAssertNotNil(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setListText(binds, "192.168.1.0/24") }["LocalNetworkAddresses"])
    }

    func testBaseURLHTTPSAndPaths() throws {
        let base = try field(AdminConfigFields.network, "BaseUrl")
        XCTAssertNil(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setText(base, "/jellyfin") }["BaseUrl"])
        XCTAssertNotNil(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setText(base, "http://x/jf") }["BaseUrl"])
        let https = try field(AdminConfigFields.network, "EnableHttps")
        XCTAssertEqual(try problems(AdminConfigFields.network, .network, Self.networkJSON) { $0.setFlag(https, true) }["EnableHttps"],
                       "HTTPS needs a certificate: choose its file first.")
        let cert = try field(AdminConfigFields.network, "CertificatePath")
        XCTAssertTrue(try problems(AdminConfigFields.network, .network, Self.networkJSON) {
            $0.setFlag(https, true); $0.setText(cert, "/etc/jellyfin/cert.pfx")
        }.isEmpty)
        let cache = try field(AdminConfigFields.general, "CachePath")
        XCTAssertNotNil(try problems(AdminConfigFields.general, .general, Self.generalJSON) { $0.setText(cache, "cache") }["CachePath"])
        XCTAssertNil(try problems(AdminConfigFields.general, .general, Self.generalJSON) { $0.setText(cache, #"D:\Jellyfin\cache"#) }["CachePath"])
    }

    func testResumePercentagesInOrder() throws {
        let minimum = try field(AdminConfigFields.playback, "MinResumePct")
        let maximum = try field(AdminConfigFields.playback, "MaxResumePct")
        XCTAssertEqual(try problems(AdminConfigFields.playback, .general, Self.generalJSON) { $0.setNumberText(minimum, "95") }["MinResumePct"],
                       "The minimum has to be below the maximum.")
        XCTAssertEqual(try problems(AdminConfigFields.playback, .general, Self.generalJSON) { $0.setNumberText(maximum, "5") }["MaxResumePct"],
                       "The minimum has to be below the maximum.")
        XCTAssertEqual(try problems(AdminConfigFields.playback, .general, Self.generalJSON) { $0.setNumberText(maximum, "101") }["MaxResumePct"],
                       "Enter a number from 1 to 100.")
        XCTAssertTrue(try problems(AdminConfigFields.playback, .general, Self.generalJSON) { $0.setNumberText(minimum, "10") }.isEmpty)
    }

    func testOtherNumbers() throws {
        let crf = try field(AdminConfigFields.playback, "H264Crf")
        XCTAssertNotNil(try problems(AdminConfigFields.playback, .encoding, Self.encodingJSON) { $0.setNumberText(crf, "52") }["H264Crf"])
        let boost = try field(AdminConfigFields.playback, "DownMixAudioBoost")
        XCTAssertNil(try problems(AdminConfigFields.playback, .encoding, Self.encodingJSON) { $0.setNumberText(boost, "1,5") }["DownMixAudioBoost"],
                     "a decimal comma is read")
        XCTAssertNotNil(try problems(AdminConfigFields.playback, .encoding, Self.encodingJSON) { $0.setNumberText(boost, "0.1") }["DownMixAudioBoost"])
        let early = try field(AdminConfigFields.liveTV, "PrePaddingSeconds")
        XCTAssertEqual(try problems(AdminConfigFields.liveTV, .livetv, Self.livetvJSON) { $0.setNumberText(early, "1.5") }["PrePaddingSeconds"],
                       "Enter a whole number.")
        let widths = try field(AdminConfigFields.playback, "TrickplayOptions.WidthResolutions")
        let ok = try problems(AdminConfigFields.playback, .general, Self.generalJSON) { $0.setListText(widths, "320, 640") }
        XCTAssertNil(ok["TrickplayOptions.WidthResolutions"])
        XCTAssertNotNil(try problems(AdminConfigFields.playback, .general, Self.generalJSON) { $0.setListText(widths, "wide") }["TrickplayOptions.WidthResolutions"])
        var draft = try set(.general, Self.generalJSON)
        draft.setListText(widths, "320, 640")
        XCTAssertEqual(draft[.general][["TrickplayOptions", "WidthResolutions"]], .array([.number(320), .number(640)]), "sent as numbers")
    }

    func testAnOddValueAlreadyThereNeverBlocksAnotherChange() throws {
        let odd = Self.generalJSON.replacingOccurrences(of: #""MinResumePct":5"#, with: #""MinResumePct":95"#)
        let name = try field(AdminConfigFields.general, "ServerName")
        XCTAssertTrue(try problems(AdminConfigFields.playback + AdminConfigFields.general, .general, odd) { $0.setText(name, "Den") }.isEmpty)
    }

    func testAddresses() {
        XCTAssertEqual(AdminAddress.ip("192.168.1.5"), [192, 168, 1, 5])
        XCTAssertEqual(AdminAddress.ip("[::1]")?.count, 16)
        XCTAssertNil(AdminAddress.ip("192.168.1"))
        XCTAssertTrue(AdminAddress.contains("192.168.0.0/16", [192, 168, 4, 9]))
        XCTAssertFalse(AdminAddress.contains("192.168.0.0/24", [192, 168, 4, 9]))
        XCTAssertTrue(AdminAddress.contains("10.0.0.0/8", [10, 200, 1, 1]))
        XCTAssertTrue(AdminAddress.contains("0.0.0.0/0", [8, 8, 8, 8]))
        XCTAssertTrue(AdminAddress.isPrivate([172, 20, 0, 1]))
        XCTAssertFalse(AdminAddress.isPrivate([172, 32, 0, 1]))
        XCTAssertTrue(AdminAddress.isHostName("jellyfin.example.com"))
        XCTAssertFalse(AdminAddress.isHostName("-bad.example"))
        XCTAssertEqual(AdminAddress.normalBase("jellyfin/"), "/jellyfin")
        XCTAssertEqual(AdminAddress.normalBase("/"), "")
    }

    // MARK: - Would this cut the app off?

    private func warnings(_ server: String, _ change: (inout AdminConfig) -> Void) throws -> [AdminNetworkWarning] {
        let original = try config(Self.networkJSON)
        var draft = original
        change(&draft)
        return AdminNetworkImpact.warnings(original: original, draft: draft, server: server)
    }

    func testMovingTheAppsPortCutsItOff() throws {
        let moved = try warnings("http://127.0.0.1:8196") { $0.raw["InternalHttpPort"] = .number(8197) }
        XCTAssertEqual(moved.count, 1)
        XCTAssertTrue(moved[0].certain)
        XCTAssertTrue(moved[0].text.contains("port 8196"))
        XCTAssertTrue(try warnings("http://127.0.0.1:8098") { $0.raw["InternalHttpPort"] = .number(8197) }.isEmpty,
                      "through a proxy on another port, the server's port isn't the app's")
        XCTAssertTrue(try warnings("http://127.0.0.1:8196") { $0.raw["InternalHttpsPort"] = .number(9000) }.isEmpty,
                      "the HTTPS port isn't the one an HTTP address uses")
        let viaRouter = try warnings("http://203.0.113.9:8196") {
            $0.raw["InternalHttpPort"] = .number(8096); $0.raw["PublicHttpPort"] = .number(8196)
        }
        XCTAssertEqual(viaRouter.filter(\.certain).count, 1)
    }

    func testBaseURLHTTPSAndRemoteAccess() throws {
        let base = try warnings("http://192.168.1.5:8196") { $0.raw["BaseUrl"] = .string("/jellyfin") }
        XCTAssertEqual(base.map(\.certain), [true])
        XCTAssertEqual(try warnings("http://192.168.1.5:8196/jellyfin") { $0.raw["BaseUrl"] = .string("/jf") }.map(\.certain), [false],
                       "an address with a path the server doesn't have may be a proxy's")

        let required = try warnings("http://192.168.1.5:8196") {
            $0.raw["EnableHttps"] = .bool(true); $0.raw["RequireHttps"] = .bool(true); $0.raw["CertificatePath"] = .string("/c.pfx")
        }
        XCTAssertTrue(required.contains { $0.text.contains("Requiring HTTPS") })

        var https = try config(Self.networkJSON)
        https.raw["EnableHttps"] = .bool(true)
        var off = https
        off.raw["EnableHttps"] = .bool(false)
        XCTAssertEqual(AdminNetworkImpact.warnings(original: https, draft: off, server: "https://192.168.1.5:8930").map(\.certain), [true])
        XCTAssertTrue(AdminNetworkImpact.warnings(original: https, draft: off, server: "https://jf.example.com").isEmpty,
                      "HTTPS on 443 is a proxy's, not the server's")

        let remote = try warnings("http://203.0.113.9:8196") { $0.raw["EnableRemoteAccess"] = .bool(false) }
        XCTAssertEqual(remote.map(\.certain), [true])
        XCTAssertTrue(try warnings("http://192.168.1.5:8196") { $0.raw["EnableRemoteAccess"] = .bool(false) }.isEmpty)
        XCTAssertTrue(try warnings("http://127.0.0.1:8196") { $0.raw["EnableRemoteAccess"] = .bool(false) }.isEmpty)
        XCTAssertEqual(try warnings("http://jf.example.com:8196") { $0.raw["EnableRemoteAccess"] = .bool(false) }.map(\.certain), [false],
                       "a host name may be outside")
        XCTAssertTrue(try warnings("http://nas.local:8196") { $0.raw["EnableRemoteAccess"] = .bool(false) }.isEmpty)
        let lanOnly = try warnings("http://192.168.1.5:8196") {
            $0.raw["EnableRemoteAccess"] = .bool(false); $0.raw["LocalNetworkSubnets"] = .array([.string("10.0.0.0/8")])
        }
        XCTAssertEqual(lanOnly.map(\.certain), [true], "the LAN list leaves this address out")
    }

    func testBindingAndIPVersions() throws {
        let bound = try warnings("http://192.168.1.5:8196") { $0.raw["LocalNetworkAddresses"] = .array([.string("192.168.1.6")]) }
        XCTAssertEqual(bound.map(\.certain), [true])
        XCTAssertTrue(try warnings("http://192.168.1.5:8196") { $0.raw["LocalNetworkAddresses"] = .array([.string("192.168.1.5")]) }.isEmpty)
        XCTAssertEqual(try warnings("http://192.168.1.5:8196") { $0.raw["LocalNetworkAddresses"] = .array([.string("en0")]) }.map(\.certain), [false])
        XCTAssertEqual(try warnings("http://192.168.1.5:8196") { $0.raw["EnableIPv4"] = .bool(false) }.map(\.certain), [true])
        XCTAssertTrue(try warnings("http://[fd00::5]:8196") { $0.raw["EnableIPv4"] = .bool(false) }.isEmpty)
    }

    func testHarmlessChangesWarnOfNothing() throws {
        XCTAssertTrue(try warnings("http://192.168.1.5:8196") {
            $0.raw["KnownProxies"] = .array([.string("10.0.0.2")]); $0.raw["AutoDiscovery"] = .bool(true)
        }.isEmpty)
    }

    // MARK: - Restarts

    func testWhichChangesNeedARestart() throws {
        let original = try set(.network, Self.networkJSON)
        var draft = original
        draft.setFlag(try field(AdminConfigFields.network, "EnableRemoteAccess"), false)
        XCTAssertFalse(AdminConfigDiff.needsRestart(AdminConfigDiff.changes(AdminConfigFields.network.flatMap(\.fields), from: original, to: draft)))
        draft.setNumberText(try field(AdminConfigFields.network, "InternalHttpPort"), "8096")
        XCTAssertTrue(AdminConfigDiff.needsRestart(AdminConfigDiff.changes(AdminConfigFields.network.flatMap(\.fields), from: original, to: draft)))
        for id in ["InternalHttpPort", "InternalHttpsPort", "EnableHttps", "CertificatePath", "BaseUrl", "LocalNetworkAddresses", "KnownProxies"] {
            XCTAssertTrue(try field(AdminConfigFields.network, id).restart, "\(id) is bound when the server starts")
        }
        for groups in [AdminConfigFields.general, AdminConfigFields.playback, AdminConfigFields.branding, AdminConfigFields.liveTV] {
            XCTAssertFalse(groups.flatMap(\.fields).contains(where: \.restart), "only networking waits for a restart")
        }
    }

    // MARK: - Live TV

    func testTunersAndGuidesFromTheObject() throws {
        let livetv = try config(Self.livetvJSON)
        XCTAssertEqual(livetv.tuners.map(\.id), ["b026c584"])
        XCTAssertEqual(livetv.tuners.first?.title, "QA Tuner")
        XCTAssertEqual(livetv.listingProviders.first?.title, "XMLTV")
        XCTAssertEqual(livetv.listingProviders.first?.detail, "/qa/livetv/guide.xml")
    }

    func testAddingATunerSendsTheWholeInfo() async throws {
        StubURLProtocol.stub("/LiveTv/TunerHosts", method: "POST", json: "{}")
        var draft = AdminTunerDraft()
        draft.url = " http://example.test/channels.m3u "
        draft.name = "Cable"
        draft.tunerCount = 2
        try await client.adminAddTuner(draft)
        let body = try json(last("POST", "/LiveTv/TunerHosts")?.httpBody)
        XCTAssertEqual(body["Type"] as? String, "m3u")
        XCTAssertEqual(body["Url"] as? String, "http://example.test/channels.m3u")
        XCTAssertEqual(body["FriendlyName"] as? String, "Cable")
        XCTAssertEqual(body["TunerCount"] as? Int, 2)
        XCTAssertEqual(body["AllowStreamSharing"] as? Bool, true)
        XCTAssertEqual(body["FallbackMaxStreamingBitrate"] as? Int, 30_000_000)
        XCTAssertNil(body["Id"], "a new tuner has no id")
    }

    func testTunerRefusals() async throws {
        var draft = AdminTunerDraft()
        do {
            try await client.adminAddTuner(draft)
            XCTFail("no address")
        } catch {
            XCTAssertEqual(error as? AdminConfigRefusal, .noTunerAddress)
        }
        draft.type = "hdhomerun"
        draft.url = "not an address!"
        XCTAssertEqual(draft.refusal, .badTunerAddress)
        draft.url = "192.168.1.40"
        XCTAssertNil(draft.refusal)
        do {
            try await client.adminRemoveTuner(AdminTunerHost(raw: [:]))
            XCTFail("a blank id was sent")
        } catch {
            XCTAssertEqual(error as? AdminConfigRefusal, .noId)
        }
        XCTAssertEqual(count("POST", "/LiveTv/TunerHosts") + count("DELETE", "/LiveTv/TunerHosts"), 0)
    }

    func testRemoveTunerAndGuideSendTheirIds() async throws {
        StubURLProtocol.stub("/LiveTv/TunerHosts", method: "DELETE", status: 204)
        StubURLProtocol.stub("/LiveTv/ListingProviders", method: "DELETE", status: 204)
        let livetv = try config(Self.livetvJSON)
        try await client.adminRemoveTuner(try XCTUnwrap(livetv.tuners.first))
        XCTAssertEqual(query(last("DELETE", "/LiveTv/TunerHosts"), "id"), ["b026c584"])
        try await client.adminRemoveListingProvider(try XCTUnwrap(livetv.listingProviders.first))
        XCTAssertEqual(query(last("DELETE", "/LiveTv/ListingProviders"), "id"), ["30726a12"])
    }

    func testDiscoveryFillsTheForm() async throws {
        StubURLProtocol.stub("/LiveTv/Tuners/Discover", json: #"[{"Type":"hdhomerun","Url":"http://192.168.1.40","DeviceId":"1053ABCD","FriendlyName":"HDHomeRun FLEX","TunerCount":4}]"#)
        let found = try await client.adminDiscoverTuners()
        XCTAssertEqual(query(last("GET", "/LiveTv/Tuners/Discover"), "newDevicesOnly"), ["true"])
        let draft = AdminTunerDraft(found: try XCTUnwrap(found.first))
        XCTAssertEqual(draft.type, "hdhomerun")
        XCTAssertEqual(draft.deviceId, "1053ABCD")
        XCTAssertEqual(draft.tunerCount, 4)
    }

    func testAddingAnXmltvGuideStartsFromTheServersDefault() async throws {
        StubURLProtocol.stub("/LiveTv/ListingProviders/Default", json: #"{"Id":"x","EnabledTuners":[],"EnableAllTuners":true,"NewsCategories":["news"],"MovieCategories":["movie"]}"#)
        StubURLProtocol.stub("/LiveTv/ListingProviders", method: "POST", json: "{}")
        try await client.adminAddXmltv(" https://example.test/guide.xml ")
        let request = try XCTUnwrap(last("POST", "/LiveTv/ListingProviders"))
        XCTAssertEqual(query(request, "validateListings"), ["true"])
        let body = try json(request.httpBody)
        XCTAssertEqual(body["Type"] as? String, "xmltv")
        XCTAssertEqual(body["Path"] as? String, "https://example.test/guide.xml")
        XCTAssertEqual(body["NewsCategories"] as? [String], ["news"])
        XCTAssertNil(body["Id"], "a new guide has no id")
        do {
            try await client.adminAddXmltv("  ")
            XCTFail("an empty guide was sent")
        } catch {
            XCTAssertEqual(error as? AdminConfigRefusal, .noGuidePath)
        }
    }

    func testRefreshGuideRunsTheTask() async throws {
        StubURLProtocol.stub("/ScheduledTasks", json: #"[{"Id":"scan","Key":"RefreshLibrary"},{"Id":"guide1","Key":"RefreshGuide"}]"#)
        StubURLProtocol.stub("/ScheduledTasks/Running/guide1", method: "POST", status: 204)
        try await client.adminRefreshGuide()
        XCTAssertNotNil(last("POST", "/ScheduledTasks/Running/guide1"))
        StubURLProtocol.stub("/ScheduledTasks", json: #"[{"Id":"scan","Key":"RefreshLibrary"}]"#)
        do {
            try await client.adminRefreshGuide()
            XCTFail("no task, no refresh")
        } catch {
            XCTAssertEqual(error as? AdminConfigRefusal, .noGuideTask)
        }
    }

    func testTheWebDashboardLink() throws {
        let server = try XCTUnwrap(client.session?.server)
        XCTAssertEqual(client.adminWebDashboardURL("livetv")?.absoluteString, "\(server)/web/#/dashboard/livetv")
    }

    // MARK: - Platforms

    func testPhaseFivePagesAreNotOnAppleTV() {
        let pages = AdminPage.groups.flatMap { $0 }
        #if os(tvOS)
        XCTAssertFalse(pages.contains(.general))
        XCTAssertFalse(pages.contains(.networking))
        #else
        XCTAssertEqual(AdminPage.groups.last, [.general, .playback, .networking, .branding, .liveTV])
        #endif
    }
}
