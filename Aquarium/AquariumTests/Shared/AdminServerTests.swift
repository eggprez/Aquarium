//  The server dashboard (phase 4): libraries, plugins, API keys and backups.
//  Decoding, the library options round trip (fields this app doesn't model
//  go back untouched), what each call sends, key masking and the request
//  log's redaction, and the guards: no blank library, key or plugin, no
//  library name the server would quietly suffix, no folder added twice.
//
//  Requests are checked against what the QA server (Jellyfin 12.2.0) took on
//  2026-12-05. Plugin install and uninstall are only ever stubbed here: the
//  real check is in MANUAL.md. Runs on iPhone, iPad, Mac and Apple TV (the
//  models are shared; only the pages are iPhone, iPad and Mac).

import XCTest
@testable import Aquarium

@MainActor
final class AdminServerTests: XCTestCase {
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

    private func query(_ request: URLRequest?, _ name: String) -> [String] {
        guard let url = request?.url else { return [] }
        return (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { $0.name == name }.compactMap(\.value)
    }

    private func count(_ path: String) -> Int {
        StubURLProtocol.requests.filter { $0.url?.path == path }.count
    }

    // MARK: - Fixtures

    /// Options as 12.2.0 sends them, plus a field no version of this app
    /// knows (`FutureField`) and a type with image limits of its own.
    static let optionsJSON = """
    {"Enabled":true,"EnablePhotos":true,"EnableRealtimeMonitor":true,"EnableLUFSScan":true,
     "EnableChapterImageExtraction":true,"ExtractChapterImagesDuringLibraryScan":true,
     "EnableTrickplayImageExtraction":false,"ExtractTrickplayImagesDuringLibraryScan":false,
     "PathInfos":[{"Path":"/media/movies"}],"SaveLocalMetadata":false,"EnableInternetProviders":true,
     "AutomaticRefreshIntervalDays":0,"PreferredMetadataLanguage":"en","MetadataCountryCode":"US",
     "SeasonZeroDisplayName":"Specials","DisabledSubtitleFetchers":[],"SubtitleFetcherOrder":[],
     "CustomTagDelimiters":["/","|",";","\\\\"],"AllowEmbeddedSubtitles":"AllowAll",
     "TypeOptions":[{"Type":"Movie","MetadataFetchers":["TheMovieDb"],"MetadataFetcherOrder":["TheMovieDb","The Open Movie Database"],
       "ImageFetchers":["TheMovieDb"],"ImageFetcherOrder":["TheMovieDb"],
       "ImageOptions":[{"Type":"Backdrop","Limit":3,"MinWidth":1280}],"SimilarItemProviders":[],"SimilarItemProviderOrder":[]}],
     "FutureField":{"Nested":[1,2.5,"x",null,true]}}
    """

    static func folderJSON(name: String, type: String? = "movies", itemId: String? = "lib1",
                           locations: [String] = ["/media/movies"]) -> String {
        let locs = locations.map { "\"\($0)\"" }.joined(separator: ",")
        return """
        {"Name":"\(name)",\(type.map { "\"CollectionType\":\"\($0)\"," } ?? "")"Locations":[\(locs)],
         \(itemId.map { "\"ItemId\":\"\($0)\"," } ?? "")"RefreshStatus":"Idle","LibraryOptions":\(optionsJSON)}
        """
    }

    static let availableJSON = """
    {"MetadataSavers":[{"Name":"Nfo","DefaultEnabled":false}],"MetadataReaders":[{"Name":"Nfo","DefaultEnabled":true}],
     "SubtitleFetchers":[],"LyricFetchers":[],"MediaSegmentProviders":[{"Name":"Chapter Segments Provider","DefaultEnabled":true}],
     "TypeOptions":[{"Type":"Movie",
       "MetadataFetchers":[{"Name":"TheMovieDb","DefaultEnabled":true},{"Name":"The Open Movie Database","DefaultEnabled":false}],
       "ImageFetchers":[{"Name":"TheMovieDb","DefaultEnabled":true},{"Name":"Embedded Image Extractor","DefaultEnabled":false},{"Name":"Screen Grabber","DefaultEnabled":true}],
       "SupportedImageTypes":["Primary","Backdrop"],"DefaultImageOptions":[{"Type":"Backdrop","Limit":1,"MinWidth":1280}]}]}
    """

    private func library(_ name: String = "Movies", locations: [String] = ["/media/movies"], itemId: String? = "lib1") throws -> AdminVirtualFolder {
        try JSONDecoder().decode(AdminVirtualFolder.self, from: Data(Self.folderJSON(name: name, itemId: itemId, locations: locations).utf8))
    }

    private func json(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }

    // MARK: - Libraries: decoding

    func testVirtualFoldersDecodeAndOrder() async throws {
        StubURLProtocol.stub("/Library/VirtualFolders", json: "[" + [
            Self.folderJSON(name: "TV Shows", type: "tvshows", itemId: "t"),
            Self.folderJSON(name: "aqtest renamed", type: nil, itemId: nil, locations: []),
            Self.folderJSON(name: "Movies"),
        ].joined(separator: ",") + "]")
        let list = try await client.adminVirtualFolders()
        XCTAssertEqual(list.map(\.Name), ["aqtest renamed", "Movies", "TV Shows"])
        XCTAssertEqual(list[0].type, .mixed, "no collection type is a mixed library")
        XCTAssertNil(list[0].ItemId, "a just-renamed library has no item until the next scan")
        XCTAssertEqual(list[2].type, .tvshows)
        XCTAssertEqual(list[1].options.metadataLanguage, "en")
        XCTAssertTrue(list[1].options.realtimeMonitor)
        XCTAssertFalse(list[1].isScanning)
    }

    func testLibraryTypes() {
        XCTAssertNil(AdminLibraryType.mixed.serverValue, "mixed is sent as no type at all")
        XCTAssertEqual(AdminLibraryType.movies.serverValue, "movies")
        XCTAssertEqual(AdminLibraryType(server: "nonsense"), .mixed)
        XCTAssertFalse(AdminLibraryType.creatable.contains(.boxsets), "collections are the server's own")
    }

    func testCountsAskPerKindAndSkipALibraryWithoutAnItem() async throws {
        StubURLProtocol.stub("/Items", json: #"{"Items":[],"TotalRecordCount":9,"StartIndex":0}"#)
        let counts = await client.adminLibraryCounts(try library())
        XCTAssertEqual(counts, ["9 films"])
        // The host app asks for /Items itself; this is the one with the library.
        let asked = try XCTUnwrap(StubURLProtocol.requests.last { $0.url?.path == "/Items" && query($0, "ParentId") == ["lib1"] })
        XCTAssertEqual(query(asked, "ParentId"), ["lib1"])
        XCTAssertEqual(query(asked, "IncludeItemTypes"), ["Movie"])
        XCTAssertEqual(query(asked, "Limit"), ["0"])

        let none = await client.adminLibraryCounts(try library(itemId: nil))
        XCTAssertTrue(none.isEmpty, "no ParentId-less question for a library without an item")
    }

    /// An administrator who isn't given every library (the Recordings one,
    /// on a real 12.4.0 server) was turned out of the dashboard by that
    /// library's count. A count is the account's own question, not an
    /// admin one: a refusal leaves it out and nothing else.
    /// The server looks a library up as this account before scanning it:
    /// one the account isn't given answers 404, even to an administrator.
    func testScanningALibraryNotGivenSaysWhy() async throws {
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Items/lib1/Refresh", method: "POST", status: 404)
        do {
            try await client.adminScanLibrary(try library())
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error.localizedDescription, AdminCopy.scanNotGiven)
        }
        XCTAssertTrue(client.isAdministrator)
    }

    func testARefusedCountLeavesTheDashboardOpen() async throws {
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Items", status: 403)
        // No answer from /Users/Me (the host app asks it too, so it can't be
        // a "no" here without racing the test).
        StubURLProtocol.stub("/Users/Me", status: 500)
        let counts = await client.adminLibraryCounts(try library())
        XCTAssertTrue(counts.isEmpty, "no count for a library this account can't see")
        XCTAssertTrue(client.isAdministrator, "a count is never taken for the server's verdict")
        XCTAssertNotNil(client.session)
    }

    // MARK: - Libraries: the options round trip

    func testOptionsRoundTripKeepsEverythingNotChanged() throws {
        let original = try JSONDecoder().decode(AdminLibraryOptions.self, from: Data(Self.optionsJSON.utf8))
        var edited = original
        edited.realtimeMonitor = false
        edited.metadataLanguage = "fr"
        edited.refreshIntervalDays = 30
        edited.subtitleLanguages = ["eng", "fra"]

        let sent = try json(JSONEncoder().encode(edited))
        let came = try json(Data(Self.optionsJSON.utf8))
        XCTAssertEqual(Set(sent.keys), Set(came.keys).union(["SubtitleDownloadLanguages"]), "nothing lost, one field added")
        XCTAssertEqual(sent["EnableRealtimeMonitor"] as? Bool, false)
        XCTAssertEqual(sent["PreferredMetadataLanguage"] as? String, "fr")
        XCTAssertEqual(sent["AutomaticRefreshIntervalDays"] as? Int, 30)
        XCTAssertEqual(sent["SubtitleDownloadLanguages"] as? [String], ["eng", "fra"])
        XCTAssertEqual(sent["MetadataCountryCode"] as? String, "US", "untouched fields as they came")
        XCTAssertEqual(sent["PathInfos"] as? [[String: String]], [["Path": "/media/movies"]], "folders go back too")
        XCTAssertEqual(sent["CustomTagDelimiters"] as? [String], ["/", "|", ";", "\\"])
        let future = try XCTUnwrap(sent["FutureField"] as? [String: Any])
        XCTAssertEqual((future["Nested"] as? [Any])?.count, 5, "an unknown field goes back whole")
        let types = try XCTUnwrap(sent["TypeOptions"] as? [[String: Any]])
        XCTAssertEqual((types[0]["ImageOptions"] as? [[String: Any]])?.first?["Limit"] as? Int, 3)

        // Nothing edited is nothing changed.
        let again = try JSONDecoder().decode(AdminLibraryOptions.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(again, original)
    }

    func testClearingWhatWasNeverSetIsNoChange() throws {
        let original = try JSONDecoder().decode(AdminLibraryOptions.self, from: Data(Self.optionsJSON.utf8))
        var edited = original
        edited.subtitleLanguages = []
        XCTAssertEqual(edited, original, "no subtitle languages on the server, none chosen: no field added")
        var none = AdminLibraryOptions(raw: [:])
        none.metadataCountry = ""
        XCTAssertEqual(none, AdminLibraryOptions(raw: [:]))
        edited.metadataLanguage = ""
        XCTAssertEqual(edited.raw["PreferredMetadataLanguage"], .string(""), "clearing a set language sends it cleared")
    }

    func testFetchersKeepTheLibrarysOrderAndFallBackToDefaults() throws {
        let options = try JSONDecoder().decode(AdminLibraryOptions.self, from: Data(Self.optionsJSON.utf8))
        let available = try JSONDecoder().decode(AdminAvailableOptions.self, from: Data(Self.availableJSON.utf8))
        let movie = try XCTUnwrap(available.TypeOptions?.first)

        let metadata = options.fetchers(.metadata, for: "Movie", available: movie.offered(.metadata))
        XCTAssertEqual(metadata, [AdminFetcher(name: "TheMovieDb", isOn: true), AdminFetcher(name: "The Open Movie Database", isOn: false)])

        // The library lists only TheMovieDb for images: the others follow, off.
        let images = options.fetchers(.images, for: "Movie", available: movie.offered(.images))
        XCTAssertEqual(images.map(\.name), ["TheMovieDb", "Embedded Image Extractor", "Screen Grabber"])
        XCTAssertEqual(images.map(\.isOn), [true, false, false])

        // A type the library has nothing for takes the server's defaults.
        let fresh = AdminLibraryOptions(raw: [:]).fetchers(.images, for: "Movie", available: movie.offered(.images))
        XCTAssertEqual(fresh.map(\.isOn), [true, false, true])
    }

    func testSettingFetchersChangesOnlyThatList() throws {
        var options = try JSONDecoder().decode(AdminLibraryOptions.self, from: Data(Self.optionsJSON.utf8))
        options.setFetchers([AdminFetcher(name: "The Open Movie Database", isOn: true), AdminFetcher(name: "TheMovieDb", isOn: false)],
                            kind: .metadata, for: "Movie", defaultImageOptions: [])
        let movie = try XCTUnwrap(options.typeOptions("Movie"))
        XCTAssertEqual(movie["MetadataFetchers"]?.strings, ["The Open Movie Database"])
        XCTAssertEqual(movie["MetadataFetcherOrder"]?.strings, ["The Open Movie Database", "TheMovieDb"])
        XCTAssertEqual(movie["ImageFetchers"]?.strings, ["TheMovieDb"], "the other list as it was")
        XCTAssertEqual(movie["ImageOptions"]?.array?.count, 1, "the type's image limits as they were")

        // A type without options of its own gets the server's image defaults.
        let defaults: [JSONValue] = [.object(["Type": .string("Primary"), "Limit": .number(1), "MinWidth": .number(0)])]
        options.setFetchers([AdminFetcher(name: "MusicBrainz", isOn: true)], kind: .metadata, for: "MusicAlbum", defaultImageOptions: defaults)
        let album = try XCTUnwrap(options.typeOptions("MusicAlbum"))
        XCTAssertEqual(album["MetadataFetchers"]?.strings, ["MusicBrainz"])
        XCTAssertEqual(album["ImageOptions"]?.array, defaults)
        XCTAssertEqual(options.raw["TypeOptions"]?.array?.count, 2)
    }

    func testNewLibraryOptionsAreWhole() throws {
        let available = try JSONDecoder().decode(AdminAvailableOptions.self, from: Data(Self.availableJSON.utf8))
        let options = AdminLibraryOptions.newLibrary(available: available, folders: ["/a", "/b"], language: "de", country: "",
                                                     realtime: true, chapterImages: false, trickplay: true)
        XCTAssertTrue(options.internetMetadata, "left out, the server would turn internet metadata off")
        XCTAssertTrue(options.realtimeMonitor)
        XCTAssertTrue(options.trickplay)
        XCTAssertTrue(options.trickplayDuringScan)
        XCTAssertFalse(options.chapterImages)
        XCTAssertEqual(options.metadataLanguage, "de")
        XCTAssertNil(options.raw["MetadataCountryCode"], "no country chosen: the server's own")
        XCTAssertEqual(options.raw["PathInfos"]?.array?.count, 2)
        XCTAssertEqual(options.raw["MetadataSavers"]?.strings, [], "Nfo isn't on by default")
        XCTAssertEqual(options.raw["DisabledMediaSegmentProviders"]?.strings, [])
        let movie = try XCTUnwrap(options.typeOptions("Movie"))
        XCTAssertEqual(movie["MetadataFetchers"]?.strings, ["TheMovieDb"])
        XCTAssertEqual(movie["ImageFetchers"]?.strings, ["TheMovieDb", "Screen Grabber"])
        XCTAssertEqual(movie["ImageFetcherOrder"]?.strings, ["TheMovieDb", "Embedded Image Extractor", "Screen Grabber"])
    }

    // MARK: - Libraries: requests

    func testCreateLibrarySendsTheNameKindFoldersAndWholeOptions() async throws {
        StubURLProtocol.stub("/Library/VirtualFolders", method: "POST", status: 204)
        let available = try JSONDecoder().decode(AdminAvailableOptions.self, from: Data(Self.availableJSON.utf8))
        let options = AdminLibraryOptions.newLibrary(available: available, folders: ["/srv/a b", "/srv/c"], language: "", country: "",
                                                     realtime: false, chapterImages: false, trickplay: false)
        try await client.adminCreateLibrary(name: " aqtest+one ", type: .movies, folders: ["/srv/a b", "/srv/c"],
                                            options: options, among: [try library()])
        let sent = try XCTUnwrap(last("POST", "/Library/VirtualFolders"))
        XCTAssertEqual(query(sent, "name"), ["aqtest+one"], "trimmed, and + is not a space")
        XCTAssertEqual(query(sent, "collectionType"), ["movies"])
        XCTAssertEqual(query(sent, "paths"), ["/srv/a b", "/srv/c"])
        XCTAssertEqual(query(sent, "refreshLibrary"), ["true"])
        let body = try json(sent.httpBody)
        let sentOptions = try XCTUnwrap(body["LibraryOptions"] as? [String: Any])
        XCTAssertEqual(sentOptions["EnableRealtimeMonitor"] as? Bool, false)
        XCTAssertEqual((sentOptions["PathInfos"] as? [[String: String]])?.map { $0["Path"] }, ["/srv/a b", "/srv/c"])

        try await client.adminCreateLibrary(name: "Mixed", type: .mixed, folders: ["/srv/x"], options: options, among: [])
        XCTAssertEqual(query(last("POST", "/Library/VirtualFolders"), "collectionType"), [], "mixed sends no type")
    }

    func testLibraryNameGuards() throws {
        let all = [try library("Movies"), try library("TV Shows")]
        XCTAssertNotNil(AdminServerGuard.libraryNameRefusal("  ", in: all))
        XCTAssertNotNil(AdminServerGuard.libraryNameRefusal("movies", in: all), "the server would quietly make it movies2")
        XCTAssertNotNil(AdminServerGuard.libraryNameRefusal("A/B", in: all))
        XCTAssertNil(AdminServerGuard.libraryNameRefusal("Films", in: all))
        XCTAssertNil(AdminServerGuard.libraryNameRefusal("MOVIES", in: all, except: "Movies"), "a rename may change the case")
        XCTAssertNotNil(AdminServerGuard.libraryNameRefusal("tv shows", in: all, except: "Movies"))
        let movies = all[0]
        XCTAssertFalse(AdminServerGuard.deleteConfirmed("movies", library: movies), "the name exactly")
        XCTAssertFalse(AdminServerGuard.deleteConfirmed("", library: movies))
        XCTAssertTrue(AdminServerGuard.deleteConfirmed(" Movies ", library: movies))
    }

    func testDuplicateNameIsRefusedBeforeAnythingIsSent() async throws {
        let before = count("/Library/VirtualFolders")
        do {
            try await client.adminCreateLibrary(name: "MOVIES", type: .movies, folders: ["/x"],
                                                options: AdminLibraryOptions(raw: [:]), among: [try library()])
            XCTFail("created a library whose name is taken")
        } catch {
            XCTAssertNotNil(error as? AdminServerRefusal)
        }
        XCTAssertEqual(count("/Library/VirtualFolders"), before)
    }

    func testRenameRemoveAndFolders() async throws {
        let movies = try library(locations: ["/media/movies", "/media/more"])
        StubURLProtocol.stub("/Library/VirtualFolders/Name", method: "POST", status: 204)
        try await client.adminRenameLibrary(movies, to: " Films ", among: [movies])
        let rename = try XCTUnwrap(last("POST", "/Library/VirtualFolders/Name"))
        XCTAssertEqual(query(rename, "name"), ["Movies"])
        XCTAssertEqual(query(rename, "newName"), ["Films"])

        StubURLProtocol.stub("/Library/VirtualFolders/Paths", method: "POST", status: 204)
        try await client.adminAddFolder("/media/new/", to: movies)
        let add = try json(last("POST", "/Library/VirtualFolders/Paths")?.httpBody)
        XCTAssertEqual(add["Name"] as? String, "Movies")
        XCTAssertEqual(add["Path"] as? String, "/media/new/")

        do {
            try await client.adminAddFolder("/media/movies/", to: movies)
            XCTFail("the server would list the same folder twice")
        } catch {
            XCTAssertEqual(error as? AdminServerRefusal, .folderAlreadyThere)
        }

        StubURLProtocol.stub("/Library/VirtualFolders/Paths", method: "DELETE", status: 204)
        try await client.adminRemoveFolder("/media/more", from: movies)
        let remove = try XCTUnwrap(last("DELETE", "/Library/VirtualFolders/Paths"))
        XCTAssertEqual(query(remove, "name"), ["Movies"])
        XCTAssertEqual(query(remove, "path"), ["/media/more"])
        do {
            try await client.adminRemoveFolder("/media/movies", from: try library())
            XCTFail("removed a library's only folder")
        } catch {
            XCTAssertEqual(error as? AdminServerRefusal, .lastFolder)
        }

        StubURLProtocol.stub("/Library/VirtualFolders", method: "DELETE", status: 204)
        try await client.adminRemoveLibrary(movies)
        XCTAssertEqual(query(last("DELETE", "/Library/VirtualFolders"), "name"), ["Movies"])
    }

    func testNoCallGoesOutWithoutALibrary() async throws {
        let blank = AdminVirtualFolder(name: " ", type: "movies", locations: ["/a", "/b"], itemId: nil, options: AdminLibraryOptions(raw: [:]))
        // The host app makes requests of its own; only the library calls count.
        func libraryCalls() -> Int {
            StubURLProtocol.requests.filter { ($0.url?.path ?? "").hasPrefix("/Library/") || ($0.url?.path ?? "").hasSuffix("/Refresh") }.count
        }
        let before = libraryCalls()
        for work in [
            { try await self.client.adminRemoveLibrary(blank) },
            { try await self.client.adminRenameLibrary(blank, to: "x", among: []) },
            { try await self.client.adminAddFolder("/c", to: blank) },
            { try await self.client.adminRemoveFolder("/a", from: blank) },
            { try await self.client.adminSaveLibraryOptions(AdminLibraryOptions(raw: [:]), for: blank) },
            { try await self.client.adminScanLibrary(blank) },
        ] as [() async throws -> Void] {
            do {
                try await work()
                XCTFail("a call went out with a blank library")
            } catch {
                XCTAssertEqual(error as? AdminServerRefusal, .noLibrary)
            }
        }
        XCTAssertEqual(libraryCalls(), before, "nothing was sent")
    }

    func testSaveOptionsSendsTheWholeObjectWithTheLibrarysId() async throws {
        StubURLProtocol.stub("/Library/VirtualFolders/LibraryOptions", method: "POST", status: 204)
        let movies = try library()
        var options = movies.options
        options.trickplay = true
        try await client.adminSaveLibraryOptions(options, for: movies)
        let body = try json(last("POST", "/Library/VirtualFolders/LibraryOptions")?.httpBody)
        XCTAssertEqual(body["Id"] as? String, "lib1")
        let sent = try XCTUnwrap(body["LibraryOptions"] as? [String: Any])
        XCTAssertEqual(sent["EnableTrickplayImageExtraction"] as? Bool, true)
        XCTAssertEqual(sent["PreferredMetadataLanguage"] as? String, "en", "everything else goes back")
        XCTAssertNotNil(sent["FutureField"])
        XCTAssertNotNil(sent["TypeOptions"])
    }

    func testScanOneLibrary() async throws {
        StubURLProtocol.stub("/Items/lib1/Refresh", method: "POST", status: 204)
        try await client.adminScanLibrary(try library())
        let scan = try XCTUnwrap(last("POST", "/Items/lib1/Refresh"))
        XCTAssertEqual(query(scan, "metadataRefreshMode"), ["Default"])
        XCTAssertEqual(query(scan, "replaceAllMetadata"), ["false"])
        try await client.adminScanLibrary(try library(), replaceMetadata: true)
        let full = try XCTUnwrap(last("POST", "/Items/lib1/Refresh"))
        XCTAssertEqual(query(full, "metadataRefreshMode"), ["FullRefresh"])
        XCTAssertEqual(query(full, "replaceAllMetadata"), ["true"])
        XCTAssertEqual(query(full, "replaceAllImages"), ["false"], "pictures someone chose stay")
    }

    func testDirectoryBrowser() async throws {
        StubURLProtocol.stub("/Environment/Drives", json: #"[{"Name":"/","Path":"/","Type":"Directory"}]"#)
        StubURLProtocol.stub("/Environment/DirectoryContents", json: """
        [{"Name":"zed","Path":"/srv/zed","Type":"Directory"},{"Name":"Alpha","Path":"/srv/Alpha","Type":"Directory"}]
        """)
        StubURLProtocol.stub("/Environment/ParentPath", json: #""/srv""#)
        let drives = try await client.adminFolders(in: "")
        XCTAssertEqual(drives.map(\.Path), ["/"], "no path is the drives")
        let folders = try await client.adminFolders(in: "/srv")
        XCTAssertEqual(folders.map(\.Name), ["Alpha", "zed"])
        let asked = try XCTUnwrap(last("GET", "/Environment/DirectoryContents"))
        XCTAssertEqual(query(asked, "path"), ["/srv"])
        XCTAssertEqual(query(asked, "includeFiles"), ["false"], "folders only")
        let parent = try await client.adminParentFolder(of: "/srv/zed")
        XCTAssertEqual(parent, "/srv")
        StubURLProtocol.stub("/Environment/ParentPath", json: "null")
        let top = try await client.adminParentFolder(of: "/")
        XCTAssertNil(top)

        StubURLProtocol.stub("/Environment/ValidatePath", method: "POST", status: 204)
        let exists = try await client.adminFolderExists("/srv")
        XCTAssertTrue(exists)
        XCTAssertEqual(try json(last("POST", "/Environment/ValidatePath")?.httpBody)["Path"] as? String, "/srv")
        StubURLProtocol.stub("/Environment/ValidatePath", method: "POST", status: 404)
        let missing = try await client.adminFolderExists("/nope")
        XCTAssertFalse(missing)
    }

    // MARK: - Plugins

    static let pluginsJSON = """
    [{"Name":"TMDb","Version":"12.2.0.0","Id":"b8715ed16c4745289ad3f72deb539cd4","CanUninstall":false,"HasImage":true,"Status":"Active"},
     {"Name":"Chapter Segments Provider","Version":"4.0.0.0","Id":"698b6f3314ca49b59d79fc3c0ab941f5","CanUninstall":true,"Status":"Active"},
     {"Name":"Broken","Version":"1.0.0.0","Id":"00000000000000000000000000000abc","CanUninstall":true,"Status":"Malfunctioned"},
     {"Name":"Gone","Version":"2.0.0.0","Id":"00000000000000000000000000000def","CanUninstall":true,"Status":"Deleted"}]
    """

    static let catalogJSON = """
    [{"name":"Chapter Segments Provider","guid":"698b6f33-14ca-49b5-9d79-fc3c0ab941f5","owner":"jellyfin","category":"General",
      "overview":"Create media segments based on chapters.","versions":[
       {"version":"5.0.0.0","targetAbi":"10.11.0.0","repositoryName":"Jellyfin Stable","repositoryUrl":"https://repo.jellyfin.org/files/plugin/manifest.json"},
       {"version":"4.0.0.0","repositoryName":"Jellyfin Stable","repositoryUrl":"https://repo.jellyfin.org/files/plugin/manifest.json"}]},
     {"name":"Gone","guid":"00000000000000000000000000000def","versions":[{"version":"3.0.0.0"}]},
     {"name":"Trakt","guid":"4fe3201ed6ae4f2e8917e12bda571281","category":"General","versions":[{"version":"26.0.0.0"},{"version":"9.0.0.0"}]}]
    """

    func testPluginsDecodeWithStatus() async throws {
        StubURLProtocol.stub("/Plugins", json: Self.pluginsJSON)
        let plugins = try await client.adminPlugins()
        XCTAssertEqual(plugins.map(\.Name), ["Broken", "Chapter Segments Provider", "Gone", "TMDb"])
        XCTAssertEqual(plugins[0].status, .malfunctioned)
        XCTAssertTrue(plugins[0].status.isProblem)
        XCTAssertTrue(plugins[2].status.needsRestart, "removed at the next restart")
        XCTAssertTrue(plugins[3].isBundled)
        XCTAssertEqual(AdminPluginStatus(server: "Superceded"), .superseded, "the server's old spelling")
        XCTAssertEqual(AdminPluginStatus(server: "Restart").needsRestart, true)
    }

    func testVersionsCompareNumberByNumber() {
        XCTAssertLessThan(AdminVersion("5.0.0.0"), AdminVersion("10.0.0.0"))
        XCTAssertEqual(AdminVersion("5.0"), AdminVersion("5.0.0.0"))
        XCTAssertLessThan(AdminVersion("12.2.0.0"), AdminVersion("12.10"))
    }

    func testUpdatesComeFromTheCatalogByGuid() throws {
        let plugins = try JSONDecoder().decode([AdminPlugin].self, from: Data(Self.pluginsJSON.utf8))
        let catalog = try JSONDecoder().decode([AdminPackage].self, from: Data(Self.catalogJSON.utf8))
        let updates = AdminPluginUpdate.find(plugins, in: catalog)
        XCTAssertEqual(updates.map(\.plugin.Name), ["Chapter Segments Provider"], "a plugin being removed isn't offered an update")
        XCTAssertEqual(updates.first?.version.version, "5.0.0.0")
        XCTAssertEqual(catalog[2].latest?.version, "26.0.0.0")
        XCTAssertTrue(catalog[0].matches("segments"))
        XCTAssertTrue(catalog[0].matches("JELLYFIN"), "the owner is searched too")
        XCTAssertFalse(catalog[0].matches("lyrics"))
    }

    func testPluginActionsAndInstallGoToTheRightPlaces() async throws {
        let plugins = try JSONDecoder().decode([AdminPlugin].self, from: Data(Self.pluginsJSON.utf8))
        let segments = plugins[1]
        StubURLProtocol.stub("/Plugins/698b6f3314ca49b59d79fc3c0ab941f5/4.0.0.0/Disable", method: "POST", status: 204)
        StubURLProtocol.stub("/Plugins/698b6f3314ca49b59d79fc3c0ab941f5/4.0.0.0/Enable", method: "POST", status: 204)
        StubURLProtocol.stub("/Plugins/698b6f3314ca49b59d79fc3c0ab941f5/4.0.0.0", method: "DELETE", status: 204)
        try await client.adminSetPlugin(segments, enabled: false)
        try await client.adminSetPlugin(segments, enabled: true)
        try await client.adminUninstallPlugin(segments)
        XCTAssertNotNil(last("POST", "/Plugins/698b6f3314ca49b59d79fc3c0ab941f5/4.0.0.0/Disable"))
        XCTAssertNotNil(last("POST", "/Plugins/698b6f3314ca49b59d79fc3c0ab941f5/4.0.0.0/Enable"))
        XCTAssertNotNil(last("DELETE", "/Plugins/698b6f3314ca49b59d79fc3c0ab941f5/4.0.0.0"))

        let catalog = try JSONDecoder().decode([AdminPackage].self, from: Data(Self.catalogJSON.utf8))
        StubURLProtocol.stub("/Packages/Installed/Chapter Segments Provider", method: "POST", status: 204)
        try await client.adminInstall(catalog[0], version: try XCTUnwrap(catalog[0].latest))
        let install = try XCTUnwrap(last("POST", "/Packages/Installed/Chapter Segments Provider"))
        XCTAssertEqual(query(install, "assemblyGuid"), ["698b6f33-14ca-49b5-9d79-fc3c0ab941f5"])
        XCTAssertEqual(query(install, "version"), ["5.0.0.0"])
        XCTAssertEqual(query(install, "repositoryUrl"), ["https://repo.jellyfin.org/files/plugin/manifest.json"])

        let blank = AdminPlugin(Name: "x", Version: "1", Id: " ")
        let pluginCalls = { StubURLProtocol.requests.filter { ($0.url?.path ?? "").hasPrefix("/Plugins/") }.count }
        let before = pluginCalls()
        do {
            try await client.adminUninstallPlugin(blank)
            XCTFail("uninstalled a plugin with no id")
        } catch {
            XCTAssertEqual(error as? AdminServerRefusal, .noPlugin)
        }
        XCTAssertEqual(pluginCalls(), before)
    }

    func testPluginSettingsOpenInTheWebDashboard() throws {
        let plugins = try JSONDecoder().decode([AdminPlugin].self, from: Data(Self.pluginsJSON.utf8))
        let pages = try JSONDecoder().decode([AdminConfigurationPage].self, from: Data("""
        [{"Name":"Chapter Segments ProviderNotice","PluginId":"698b6f3314ca49b59d79fc3c0ab941f5"},
         {"Name":"Chapter Segments Provider","PluginId":"698b6f3314ca49b59d79fc3c0ab941f5"},
         {"Name":"TMDb","PluginId":"b8715ed16c4745289ad3f72deb539cd4"}]
        """.utf8))
        let url = try XCTUnwrap(client.adminPluginSettingsURL(plugins[1], pages: pages))
        XCTAssertEqual(url.absoluteString, "\(ClientStub.server)/web/#/configurationpage?name=Chapter%20Segments%20Provider",
                       "the page named for the plugin, not its notice")
        XCTAssertNotNil(client.adminPluginSettingsURL(plugins[0], pages: pages), "TMDb has one")
        XCTAssertNil(client.adminPluginSettingsURL(plugins[2], pages: pages), "no page, no link")
    }

    func testRepositoriesAreSentBackWhole() async throws {
        let stable = AdminRepository(Name: "Jellyfin Stable", Url: "https://repo.jellyfin.org/files/plugin/manifest.json", Enabled: true)
        StubURLProtocol.stub("/Repositories", method: "POST", status: 204)
        try await client.adminAddRepository(name: " aqtest ", url: "https://example.invalid/manifest.json", to: [stable])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(last("POST", "/Repositories")?.httpBody)) as? [[String: Any]])
        XCTAssertEqual(sent.map { $0["Name"] as? String }, ["Jellyfin Stable", "aqtest"], "the server replaces the list: send all of it")
        XCTAssertEqual(sent.last?["Enabled"] as? Bool, true)

        try await client.adminRemoveRepository(AdminRepository(Name: "aqtest", Url: "https://example.invalid/manifest.json"),
                                               from: [stable, AdminRepository(Name: "aqtest", Url: "https://example.invalid/manifest.json")])
        let left = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(last("POST", "/Repositories")?.httpBody)) as? [[String: Any]])
        XCTAssertEqual(left.map { $0["Url"] as? String }, [stable.Url])

        XCTAssertNotNil(AdminServerGuard.repositoryRefusal(name: "x", url: "not a url", in: []), "the server takes anything")
        XCTAssertNotNil(AdminServerGuard.repositoryRefusal(name: "x", url: "ftp://a/b.json", in: []))
        XCTAssertNotNil(AdminServerGuard.repositoryRefusal(name: "", url: "https://a/b.json", in: []))
        XCTAssertNotNil(AdminServerGuard.repositoryRefusal(name: "x", url: stable.Url.uppercased(), in: [stable]))
        XCTAssertNil(AdminServerGuard.repositoryRefusal(name: "x", url: "https://a.example/manifest.json", in: [stable]))
    }

    // MARK: - API keys

    func testKeysAreMasked() {
        XCTAssertEqual(AdminApiKey.mask("0123456789abcdef0123456789abcd99"), "••••••••cd99")
        XCTAssertEqual(AdminApiKey.mask("abc"), "••••", "a short key shows none of itself")
        XCTAssertFalse(AdminApiKey.mask("0123456789abcdef0123456789abcd99").contains("0123"))
    }

    func testKeysAreNeverLogged() {
        XCTAssertEqual(JellyfinClient.loggablePath("/Auth/Keys/0123456789abcdef0123456789abcd99"), "/Auth/Keys/…")
        XCTAssertEqual(JellyfinClient.loggablePath("/auth/keys/secret?x=1"), "/Auth/Keys/…")
        XCTAssertEqual(JellyfinClient.loggablePath("/Auth/Keys?app=x"), "/Auth/Keys")
        XCTAssertEqual(JellyfinClient.loggablePath("/Users/Me?x=1"), "/Users/Me")
    }

    func testARefusedRevokeDoesNotCarryTheKey() async throws {
        let key = "0123456789abcdef0123456789abcd99"
        StubURLProtocol.stub("/Auth/Keys/\(key)", method: "DELETE", status: 500)
        do {
            try await client.adminRevokeApiKey(AdminApiKey(AccessToken: key))
            XCTFail("a 500 should throw")
        } catch {
            let said = "\(error) \(error.localizedDescription) \((error as? APIError)?.technicalDescription ?? "")"
            XCTAssertFalse(said.contains(key), said)
        }
    }

    func testCreateFindsTheNewKeyAndRevokeSendsIt() async throws {
        let old = #"{"Id":0,"AccessToken":"aaaa1111","AppName":"Seerr","DateCreated":"2026-11-27T00:30:32.098875Z","DateLastActivity":"0001-01-01T00:00:00.0000000Z"}"#
        StubURLProtocol.stub("/Auth/Keys", method: "GET", json: #"{"Items":[\#(old)],"TotalRecordCount":1,"StartIndex":0}"#)
        StubURLProtocol.stub("/Auth/Keys", method: "POST", status: 204)
        let new = #"{"Id":0,"AccessToken":"bbbb2222","AppName":"aqtest","DateCreated":"2026-12-05T20:25:25.520831Z"}"#
        StubURLProtocol.stub("/Auth/Keys", method: "GET", json: #"{"Items":[\#(old),\#(new)],"TotalRecordCount":2,"StartIndex":0}"#)
        let keys = try await client.adminApiKeys()
        XCTAssertEqual(keys.map(\.appName), ["aqtest", "Seerr"], "newest first")
        XCTAssertNil(keys[1].lastUsed, "year one is never")

        StubURLProtocol.stub("/Auth/Keys", method: "GET", json: #"{"Items":[\#(old)],"TotalRecordCount":1,"StartIndex":0}"#)
        _ = try await client.adminCreateApiKey(app: " aqtest ")
        XCTAssertEqual(query(last("POST", "/Auth/Keys"), "app"), ["aqtest"])

        StubURLProtocol.stub("/Auth/Keys/bbbb2222", method: "DELETE", status: 204)
        try await client.adminRevokeApiKey(keys[0])
        XCTAssertNotNil(last("DELETE", "/Auth/Keys/bbbb2222"))

        let keyCalls = { StubURLProtocol.requests.filter { ($0.url?.path ?? "").hasPrefix("/Auth/Keys") }.count }
        let before = keyCalls()
        do {
            try await client.adminRevokeApiKey(AdminApiKey(AccessToken: "  "))
            XCTFail("revoked with no key")
        } catch {
            XCTAssertEqual(error as? AdminServerRefusal, .noKey)
        }
        do {
            try await client.adminCreateApiKey(app: "   ")
            XCTFail("made a key with no app name")
        } catch {
            XCTAssertEqual(error as? AdminServerRefusal, .noAppName)
        }
        XCTAssertEqual(keyCalls(), before, "nothing was sent")
    }

    // MARK: - Backups

    func testBackupsDecodeAndCreateAlwaysHoldsTheDatabase() async throws {
        StubURLProtocol.stub("/Backup", json: """
        [{"ServerVersion":"12.2.0.0","BackupEngineVersion":"0.2.0","DateCreated":"2026-12-05T20:25:38.071437+00:00",
          "Path":"/jf/data/backups/jellyfin-backup-20261205152538.zip","Options":{"Metadata":false,"Trickplay":false,"Subtitles":true,"Database":true}},
         {"DateCreated":"2026-11-01T10:00:00Z","Path":"/jf/data/backups/old.zip"}]
        """)
        let backups = try await client.adminBackups()
        XCTAssertEqual(backups.map(\.fileName), ["jellyfin-backup-20261205152538.zip", "old.zip"], "newest first")
        XCTAssertEqual(backups[0].Options?.contents, "Database and Subtitles")

        StubURLProtocol.stub("/Backup/Create", method: "POST", json: """
        {"ServerVersion":"12.2.0.0","DateCreated":"2026-12-05T21:00:00Z","Path":"/jf/data/backups/new.zip",
         "Options":{"Metadata":true,"Trickplay":false,"Subtitles":false,"Database":true}}
        """)
        var options = AdminBackupOptions()
        options.Metadata = true
        options.Database = false
        let made = try await client.adminCreateBackup(options)
        XCTAssertEqual(made.fileName, "new.zip")
        let body = try json(last("POST", "/Backup/Create")?.httpBody)
        XCTAssertEqual(body["Database"] as? Bool, true, "a backup without the database is no backup")
        XCTAssertEqual(body["Metadata"] as? Bool, true)
        XCTAssertEqual(body["Trickplay"] as? Bool, false)
        XCTAssertNil(StubURLProtocol.requests.first { $0.url?.path == "/Backup/Restore" }, "the app never restores")
    }

    // MARK: - Refusals and platforms

    func testARefusalClosesTheDashboard() async throws {
        let key = try XCTUnwrap(client.session?.accountKey)
        client.setAdministrator(true, for: key)
        StubURLProtocol.stub("/Library/VirtualFolders", status: 403)
        StubURLProtocol.stub("/Users/Me", json: #"{"Id":"x","Policy":{"IsAdministrator":false}}"#) // the server says so
        do {
            _ = try await client.adminVirtualFolders()
            XCTFail("a refusal should throw")
        } catch {
            XCTAssertEqual(error as? AdminError, .notAdministrator)
        }
        XCTAssertFalse(client.isAdministrator)
    }

    func testPhaseFourPagesAreNotOnAppleTV() {
        let pages = AdminPage.groups.flatMap { $0 }
        #if os(tvOS)
        XCTAssertFalse(pages.contains(.libraries))
        XCTAssertFalse(pages.contains(.apiKeys))
        #else
        XCTAssertTrue(AdminPage.groups.contains([.libraries, .plugins, .apiKeys, .backups]))
        #endif
    }
}
