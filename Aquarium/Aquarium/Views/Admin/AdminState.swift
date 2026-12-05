//  Where a dashboard page stands: loading, loaded, failed, or refused because
//  the account isn't an administrator. Shared by the phone, iPad and Mac
//  pages (`AdminPages.swift`) and the Apple TV's (`AdminTVPages.swift`).

import Foundation

enum AdminState<Value> {
    case loading
    case loaded(Value)
    case failed(String)
    /// The server refused this account. Final: a page in this state stops
    /// asking (no refresh loop, no retry), and the dashboard rows have left
    /// the Account page.
    case notAllowed

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }

    var isNotAllowed: Bool {
        if case .notAllowed = self { return true }
        return false
    }

    /// The outcome of `work` as a state, or nil when it was cancelled (the
    /// page went away), which changes nothing.
    ///
    /// `keeping` is what is on screen already: a refresh that fails for any
    /// reason but a refusal keeps it rather than blanking the page, so a
    /// server that misses one beat of the sessions refresh doesn't flash.
    @MainActor
    static func load(keeping current: AdminState<Value>? = nil,
                     _ work: () async throws -> Value) async -> AdminState<Value>? {
        do {
            return .loaded(try await work())
        } catch is CancellationError {
            return nil
        } catch AdminError.notAdministrator {
            return .notAllowed
        } catch {
            if (error as? URLError)?.code == .cancelled { return nil }
            if let current, case .loaded = current { return current }
            return .failed(error.localizedDescription)
        }
    }
}

/// The dashboard's words for what isn't a page of facts.
enum AdminCopy {
    static let sectionTitle = "Server Dashboard"
    static let sectionFooter = "You're an administrator on this server. What you see here is live from the server."
    static let notAllowedTitle = "Not an Administrator"
    static let notAllowed = AdminError.notAdministrator.errorDescription ?? ""
    static let sessionsFooter = "Everyone active in the last 16 minutes. Updates every few seconds."
    static let sessionsEmpty = "Nobody has used the server in the last 16 minutes."
    static let activityEmpty = "The server hasn't logged any activity."
    static let logsEmpty = "The server has no log files."
    static func logTruncated(_ count: Int) -> String {
        #if os(tvOS)
        "A long file: only its last \(count.formatted()) lines are shown."
        #else
        "A long file: only its last \(count.formatted()) lines are shown. Share or save it for the whole file."
        #endif
    }
    static let storageMissing = "This server doesn't report its storage."
}
