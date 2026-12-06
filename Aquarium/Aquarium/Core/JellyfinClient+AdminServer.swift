//  The server dashboard's phase 4: libraries, plugins, API keys and backups.
//
//  Every call goes through `adminRequest`. Endpoints, verbs and bodies were
//  checked against Jellyfin 12.2.0 on 2026-12-05; what they answer is noted
//  in `AdminServerModels.swift`. The guards in `AdminServerGuard` are checked
//  here as well as on the pages, so no screen can send what they refuse,
//  and no call goes out with a blank library name, key or plugin id (a blank
//  one in a query or path means something else to the server, or nothing).
//
//  API keys go in a path (`DELETE /Auth/Keys/{key}`), which the request log
//  writes without it (`JellyfinClient.loggablePath`).

import Foundation

extension JellyfinClient {
    // MARK: - Libraries

    /// Every library, by name.
    func adminVirtualFolders() async throws -> [AdminVirtualFolder] {
        AdminVirtualFolder.ordered(try await adminGet([AdminVirtualFolder].self, "/Library/VirtualFolders"))
    }

    /// One library, by name; a plain error when it has gone.
    func adminVirtualFolder(named name: String) async throws -> (AdminVirtualFolder, [AdminVirtualFolder]) {
        let all = try await adminVirtualFolders()
        guard let library = all.first(where: { $0.Name == name }) else {
            throw APIError.message("This library is no longer on the server.")
        }
        return (library, all)
    }

    /// How many of each counted kind a library holds, in words ("9 films").
    /// Empty when the library has no item yet (just renamed or created), or
    /// when this account can't see it.
    ///
    /// Not an admin call: `/Items` answers for the signed-in account's own
    /// libraries, and an administrator need not be given them all. A refusal
    /// for one the account isn't given used to go through `adminRequest` and
    /// close the whole dashboard (2026-12-05, a Recordings library).
    func adminLibraryCounts(_ library: AdminVirtualFolder) async -> [String] {
        guard let itemId = library.ItemId else { return [] }
        var out: [String] = []
        for counted in library.type.counted {
            let q = Self.query(["ParentId": itemId, "Recursive": "true", "IncludeItemTypes": counted.type, "Limit": "0"])
            guard let page = try? await get(AdminItemCount.self, "/Items?\(q)", countsForOffline: false),
                  let n = page.TotalRecordCount else { continue }
            if n == 0, !out.isEmpty || library.type.counted.count > 1 { continue }
            out.append("\(n.formatted()) \(n == 1 ? counted.one : counted.many)")
        }
        return out
    }

    /// Make a library: kind, name, folders and the whole options object.
    func adminCreateLibrary(name: String, type: AdminLibraryType, folders: [String],
                            options: AdminLibraryOptions, among libraries: [AdminVirtualFolder]) async throws {
        if let refusal = AdminServerGuard.libraryNameRefusal(name, in: libraries) { throw refusal }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var query = ["name": trimmed, "refreshLibrary": "true"]
        if let type = type.serverValue { query["collectionType"] = type }
        // The folders go both in the query and in the options' `PathInfos`,
        // as the web dashboard sends them; the server adds each once.
        var q = Self.query(query)
        for folder in folders { q += "&" + Self.query(["paths": folder]) }
        try await adminRequest("/Library/VirtualFolders?\(q)", method: "POST",
                               body: AdminNewLibraryBody(LibraryOptions: options), timeout: 60)
    }

    /// Rename a library. Its `ItemId` goes until the scan this starts.
    func adminRenameLibrary(_ library: AdminVirtualFolder, to name: String, among libraries: [AdminVirtualFolder]) async throws {
        guard !AdminServerGuard.isBlank(library.Name) else { throw AdminServerRefusal.noLibrary }
        if let refusal = AdminServerGuard.libraryNameRefusal(name, in: libraries, except: library.Name) { throw refusal }
        let q = Self.query(["name": library.Name, "newName": name.trimmingCharacters(in: .whitespacesAndNewlines),
                            "refreshLibrary": "true"])
        try await adminRequest("/Library/VirtualFolders/Name?\(q)", method: "POST", timeout: 60)
    }

    /// Remove a library from the server. Its files stay where they are.
    func adminRemoveLibrary(_ library: AdminVirtualFolder) async throws {
        guard !AdminServerGuard.isBlank(library.Name) else { throw AdminServerRefusal.noLibrary }
        let q = Self.query(["name": library.Name, "refreshLibrary": "true"])
        try await adminRequest("/Library/VirtualFolders?\(q)", method: "DELETE", timeout: 60)
    }

    func adminAddFolder(_ path: String, to library: AdminVirtualFolder) async throws {
        guard !AdminServerGuard.isBlank(library.Name) else { throw AdminServerRefusal.noLibrary }
        if let refusal = AdminServerGuard.addFolderRefusal(path, to: library) { throw refusal }
        let body = AdminLibraryPathBody(Name: library.Name, Path: path.trimmingCharacters(in: .whitespacesAndNewlines))
        try await adminRequest("/Library/VirtualFolders/Paths?refreshLibrary=true", method: "POST", body: body, timeout: 60)
    }

    func adminRemoveFolder(_ path: String, from library: AdminVirtualFolder) async throws {
        guard !AdminServerGuard.isBlank(library.Name) else { throw AdminServerRefusal.noLibrary }
        guard !AdminServerGuard.isBlank(path) else { throw AdminServerRefusal.noFolder }
        if library.Locations.count <= 1 { throw AdminServerRefusal.lastFolder }
        let q = Self.query(["name": library.Name, "path": path, "refreshLibrary": "true"])
        try await adminRequest("/Library/VirtualFolders/Paths?\(q)", method: "DELETE", timeout: 60)
    }

    /// Save a library's options: `options` is what the server sent with the
    /// page's changes made, so every field goes back.
    func adminSaveLibraryOptions(_ options: AdminLibraryOptions, for library: AdminVirtualFolder) async throws {
        guard let id = library.ItemId, !AdminServerGuard.isBlank(id) else { throw AdminServerRefusal.noLibrary }
        try await adminRequest("/Library/VirtualFolders/LibraryOptions", method: "POST",
                               body: AdminLibraryOptionsBody(Id: id, LibraryOptions: options))
    }

    /// Scan one library for new and changed files, or (`replaceMetadata`)
    /// fetch all of its metadata again.
    func adminScanLibrary(_ library: AdminVirtualFolder, replaceMetadata: Bool = false) async throws {
        guard let id = library.ItemId, !AdminServerGuard.isBlank(id) else { throw AdminServerRefusal.noLibrary }
        let q = Self.query([
            "metadataRefreshMode": replaceMetadata ? "FullRefresh" : "Default",
            "imageRefreshMode": replaceMetadata ? "FullRefresh" : "Default",
            "replaceAllMetadata": replaceMetadata ? "true" : "false",
            "replaceAllImages": "false",
        ])
        do {
            try await adminRequest("/Items/\(Self.pathId(id))/Refresh?\(q)", method: "POST")
        } catch APIError.server(let status, _) where status == 404 {
            // The server looks the library up as this account: one it isn't
            // given answers 404 even to an administrator (QA 12.2.0).
            throw APIError.message(AdminCopy.scanNotGiven)
        }
    }

    /// What the server can fetch for a kind of library, with its defaults.
    func adminAvailableOptions(for type: AdminLibraryType, isNew: Bool) async throws -> AdminAvailableOptions {
        var query = ["isNewLibrary": isNew ? "true" : "false"]
        if let kind = type.optionsQuery { query["libraryContentType"] = kind }
        return try await adminGet(AdminAvailableOptions.self, "/Libraries/AvailableOptions?\(Self.query(query))")
    }

    /// Languages with a two-letter code, by name.
    func adminCultures() async throws -> [AdminCulture] {
        try await adminGet([AdminCulture].self, "/Localization/Cultures")
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func adminCountries() async throws -> [AdminCountry] {
        try await adminGet([AdminCountry].self, "/Localization/Countries")
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: The server's folders

    /// The server's drives: on a Mac or Linux, "/" and every volume.
    func adminDrives() async throws -> [AdminFileEntry] {
        try await adminGet([AdminFileEntry].self, "/Environment/Drives")
    }

    /// The folders in a folder on the server.
    func adminFolders(in path: String) async throws -> [AdminFileEntry] {
        guard !AdminServerGuard.isBlank(path) else { return try await adminDrives() }
        let q = Self.query(["path": path, "includeDirectories": "true", "includeFiles": "false"])
        return try await adminGet([AdminFileEntry].self, "/Environment/DirectoryContents?\(q)")
            .sorted { $0.Name.localizedStandardCompare($1.Name) == .orderedAscending }
    }

    /// The folder above `path`, or nil at the top.
    func adminParentFolder(of path: String) async throws -> String? {
        let data = try await adminRequest("/Environment/ParentPath?\(Self.query(["path": path]))")
        return (try? JSONDecoder().decode(String?.self, from: data)) ?? nil
    }

    /// Whether `path` is a folder the server can see.
    func adminFolderExists(_ path: String) async throws -> Bool {
        guard !AdminServerGuard.isBlank(path) else { return false }
        do {
            try await adminRequest("/Environment/ValidatePath", method: "POST", body: AdminValidatePathBody(Path: path))
            return true
        } catch APIError.server(let status, _) where status == 404 || status == 400 {
            return false
        }
    }

    // MARK: - Plugins

    func adminPlugins() async throws -> [AdminPlugin] {
        AdminPlugin.ordered(try await adminGet([AdminPlugin].self, "/Plugins"))
    }

    /// The catalog from every enabled repository. Slow when a repository is.
    func adminCatalog() async throws -> [AdminPackage] {
        try await adminGet([AdminPackage].self, "/Packages", timeout: 60)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func adminSetPlugin(_ plugin: AdminPlugin, enabled: Bool) async throws {
        guard !AdminServerGuard.isBlank(plugin.Id), !AdminServerGuard.isBlank(plugin.Version) else { throw AdminServerRefusal.noPlugin }
        try await adminRequest("/Plugins/\(Self.pathId(plugin.Id))/\(Self.pathId(plugin.Version))/\(enabled ? "Enable" : "Disable")",
                               method: "POST")
    }

    /// Uninstall a plugin; it goes at the next restart.
    func adminUninstallPlugin(_ plugin: AdminPlugin) async throws {
        guard !AdminServerGuard.isBlank(plugin.Id), !AdminServerGuard.isBlank(plugin.Version) else { throw AdminServerRefusal.noPlugin }
        try await adminRequest("/Plugins/\(Self.pathId(plugin.Id))/\(Self.pathId(plugin.Version))", method: "DELETE")
    }

    /// Install (or update to) one version of a catalog package; it starts
    /// at the next restart.
    func adminInstall(_ package: AdminPackage, version: AdminPackageVersion) async throws {
        guard !AdminServerGuard.isBlank(package.name), !AdminServerGuard.isBlank(package.guid) else { throw AdminServerRefusal.noPlugin }
        var query = ["assemblyGuid": package.guid, "version": version.version]
        if let url = version.repositoryUrl, !url.isEmpty { query["repositoryUrl"] = url }
        let name = package.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? ""
        try await adminRequest("/Packages/Installed/\(name)?\(Self.query(query))", method: "POST", timeout: 120)
    }

    /// The web client's settings page for a plugin, or nil when it has none.
    func adminPluginSettingsURL(_ plugin: AdminPlugin, pages: [AdminConfigurationPage]) -> URL? {
        guard let server = session?.server else { return nil }
        let id = AdminPluginIds.normal(plugin.Id)
        let own = pages.filter { AdminPluginIds.normal($0.PluginId ?? "") == id }
        // A plugin can list several pages (a notice, a second tab); the one
        // named for the plugin, or else the first, is its settings.
        guard let page = own.first(where: { $0.Name == plugin.Name }) ?? own.first else { return nil }
        let name = page.Name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))) ?? page.Name
        return URL(string: "\(server)/web/#/configurationpage?name=\(name)")
    }

    func adminConfigurationPages() async throws -> [AdminConfigurationPage] {
        try await adminGet([AdminConfigurationPage].self, "/web/ConfigurationPages")
    }

    func adminRepositories() async throws -> [AdminRepository] {
        try await adminGet([AdminRepository].self, "/Repositories")
    }

    /// Add a repository: the server takes the whole list back.
    func adminAddRepository(name: String, url: String, to list: [AdminRepository]) async throws {
        if let refusal = AdminServerGuard.repositoryRefusal(name: name, url: url, in: list) { throw refusal }
        let entry = AdminRepository(Name: name.trimmingCharacters(in: .whitespaces),
                                    Url: url.trimmingCharacters(in: .whitespaces), Enabled: true)
        try await adminRequest("/Repositories", method: "POST", body: list + [entry])
    }

    func adminRemoveRepository(_ repository: AdminRepository, from list: [AdminRepository]) async throws {
        try await adminRequest("/Repositories", method: "POST", body: list.filter { $0.Url != repository.Url })
    }

    // MARK: - API keys

    func adminApiKeys() async throws -> [AdminApiKey] {
        AdminApiKey.ordered(try await adminGet(AdminApiKeyPage.self, "/Auth/Keys").Items ?? [])
    }

    /// Make a key for `app`. The server answers nothing, so the new key is
    /// the one that wasn't there before; nil if it can't be told apart.
    @discardableResult
    func adminCreateApiKey(app: String) async throws -> AdminApiKey? {
        let name = app.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AdminServerRefusal.noAppName }
        let before = Set(try await adminApiKeys().map(\.AccessToken))
        try await adminRequest("/Auth/Keys?\(Self.query(["app": name]))", method: "POST")
        return try await adminApiKeys().first { !before.contains($0.AccessToken) && $0.AppName == name }
    }

    /// Revoke a key: anything using it is refused from now on.
    func adminRevokeApiKey(_ key: AdminApiKey) async throws {
        guard !AdminServerGuard.isBlank(key.AccessToken) else { throw AdminServerRefusal.noKey }
        try await adminRequest("/Auth/Keys/\(Self.pathId(key.AccessToken))", method: "DELETE")
    }

    // MARK: - Backups

    func adminBackups() async throws -> [AdminBackup] {
        AdminBackup.ordered(try await adminGet([AdminBackup].self, "/Backup"))
    }

    /// Make a backup on the server, holding the database and what `options`
    /// adds. Answers the new backup.
    @discardableResult
    func adminCreateBackup(_ options: AdminBackupOptions) async throws -> AdminBackup {
        var options = options
        options.Database = true
        let data = try await adminRequest("/Backup/Create", method: "POST", body: options, timeout: 600)
        return try await Self.decode(AdminBackup.self, from: data)
    }
}
