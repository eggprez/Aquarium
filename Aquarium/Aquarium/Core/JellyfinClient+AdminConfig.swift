//  The server dashboard's phase 5 calls: the server's configuration objects
//  and Live TV setup. See AdminConfigModels.swift for what the server does.

import Foundation

extension JellyfinClient {
    // MARK: Configuration

    func adminConfig(_ kind: AdminConfigKind) async throws -> AdminConfig {
        try await adminGet(AdminConfig.self, kind.path)
    }

    /// The objects a page edits, read together.
    func adminConfigs(_ kinds: [AdminConfigKind]) async throws -> AdminConfigSet {
        var set = AdminConfigSet()
        for kind in kinds { set[kind] = try await adminConfig(kind) }
        return set
    }

    /// Save what the person changed: each object with a change is read again
    /// as it is now, the changed fields (and only those) are put on it, and
    /// the whole of it goes back. Returns the objects as the server then has
    /// them. Nothing is sent when a change is invalid.
    @discardableResult
    func adminSaveConfig(_ fields: [AdminConfigField], from original: AdminConfigSet,
                         to draft: AdminConfigSet) async throws -> AdminConfigSet {
        if let problem = AdminConfigValidation.problems(fields, from: original, to: draft).first {
            throw AdminConfigRefusal.invalid(problem.message)
        }
        var saved = draft
        for kind in AdminConfigDiff.changedKinds(fields, from: original, to: draft) {
            var fresh = AdminConfigSet()
            fresh[kind] = try await adminConfig(kind)
            let own = fields.filter { $0.object == kind }
            let merged = AdminConfigDiff.merged(own, from: original, to: draft, onto: fresh)
            try await adminRequest(kind.path, method: "POST", body: merged[kind])
            saved[kind] = (try? await adminConfig(kind)) ?? merged[kind]
        }
        return saved
    }

    /// Whether every changed folder exists on the server; the first that
    /// doesn't is the refusal. Saving a missing cache or metadata folder is
    /// refused by the server with a bare error, so the app asks first.
    func adminCheckFolders(_ fields: [AdminConfigField], from original: AdminConfigSet,
                           to draft: AdminConfigSet) async throws {
        for field in fields where AdminConfigDiff.isChanged(field, from: original, to: draft) {
            guard case .path(let file) = field.kind else { continue }
            let path = draft.text(field)
            if path.isEmpty { continue }
            do {
                try await adminRequest("/Environment/ValidatePath", method: "POST",
                                       body: AdminValidatePathBody(Path: path, IsFile: file))
            } catch APIError.server(let status, _) where status == 404 || status == 400 {
                throw AdminConfigRefusal.folderMissing(path)
            }
        }
    }

    // MARK: Live TV

    func adminTunerTypes() async throws -> [AdminTunerType] {
        try await adminGet([AdminTunerType].self, "/LiveTv/TunerHosts/Types")
    }

    /// Tuners the server finds on its own network that it doesn't have yet.
    func adminDiscoverTuners() async throws -> [AdminTunerHost] {
        try await adminGet([AdminTunerHost].self, "/LiveTv/Tuners/Discover?newDevicesOnly=true", timeout: 45)
    }

    func adminAddTuner(_ draft: AdminTunerDraft) async throws {
        if let refusal = draft.refusal { throw refusal }
        try await adminRequest("/LiveTv/TunerHosts", method: "POST", body: draft.body, timeout: 60)
    }

    func adminRemoveTuner(_ tuner: AdminTunerHost) async throws {
        guard !tuner.id.isEmpty else { throw AdminConfigRefusal.noId }
        try await adminRequest("/LiveTv/TunerHosts?\(Self.query(["id": tuner.id]))", method: "DELETE")
    }

    func adminDefaultListingProvider() async throws -> AdminListingProvider {
        try await adminGet(AdminListingProvider.self, "/LiveTv/ListingProviders/Default")
    }

    /// Add an XMLTV guide, from a file on the server or a URL. The server
    /// reads it before keeping it, as the web dashboard asks.
    func adminAddXmltv(_ path: String) async throws {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw AdminConfigRefusal.noGuidePath }
        let provider = AdminListingProvider.xmltv(trimmed, defaults: try await adminDefaultListingProvider())
        try await adminRequest("/LiveTv/ListingProviders?validateListings=true", method: "POST", body: provider, timeout: 120)
    }

    func adminRemoveListingProvider(_ provider: AdminListingProvider) async throws {
        guard !provider.id.isEmpty else { throw AdminConfigRefusal.noId }
        try await adminRequest("/LiveTv/ListingProviders?\(Self.query(["id": provider.id]))", method: "DELETE")
    }

    /// Run the server's Refresh Guide task.
    func adminRefreshGuide() async throws {
        let tasks = try await adminGet([AdminTaskKey].self, "/ScheduledTasks?isHidden=false")
        guard let task = tasks.first(where: { $0.Key == "RefreshGuide" }) else { throw AdminConfigRefusal.noGuideTask }
        try await adminRunTask(task.Id)
    }

    /// A page of the web dashboard, for what this app leaves to it.
    func adminWebDashboardURL(_ page: String) -> URL? {
        guard let server = session?.server else { return nil }
        return URL(string: "\(server)/web/#/dashboard/\(page)")
    }
}

extension JellyfinClient {
    func adminLocalizationOptions() async throws -> [AdminLocalizationOption] {
        try await adminGet([AdminLocalizationOption].self, "/Localization/Options")
    }
}
