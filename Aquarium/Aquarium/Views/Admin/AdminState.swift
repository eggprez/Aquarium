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

    // Phase 2.
    static let actionsFooter = "A scan looks for new and changed files in every library. Restarting or shutting down stops playback for everyone."
    static func restartQuestion(_ name: String) -> String { "Restart \(name)?" }
    static let restartNote = "Everyone watching or listening is stopped, and the server is gone for a minute or so. Aquarium waits for it and carries on when it's back."
    static func shutdownQuestion(_ name: String) -> String { "Shut down \(name)?" }
    static let shutdownNote = "Everyone watching or listening is stopped, and the server stays off until someone starts it again on the computer it runs on. Aquarium can't start it."
    static func stopQuestion(_ session: AdminSession) -> String {
        "Stop playback for \(session.who) on \(session.DeviceName ?? "their device")?"
    }
    static let stopNote = "What they're watching or listening to stops on their screen."
    static let tasksEmpty = "The server lists no scheduled tasks."
    static let triggersFooter = "When the server runs this task by itself. A time limit stops a run that goes on too long."
    static let devicesEmpty = "No devices have signed in to this server."
    static func devicesFooter(_ count: Int) -> String {
        "\(count.formatted()) \(count == 1 ? "device" : "devices"), most recently seen first. Choose one to rename or delete it."
    }
    static func deleteDeviceQuestion(_ name: String) -> String { "Delete \(name)?" }
    static let deleteDeviceNote = "Deleting a device signs it out of the server. It appears again the next time it signs in."

    // Phase 3.
    static let usersFooter = "Choose someone to change what they may do and see, set their password or delete them."
    static let usersEmpty = "The server has no users."
    static let newUserFooter = "A password can be added later. Without one, they sign in with the name alone."
    static let newUserLibrariesFooter = "They can see only the libraries chosen here. Change it later under Access."
    static let policyRefused = "The server refused the change."
    static let saved = "Saved"
    static func deleteUserQuestion(_ name: String) -> String { "Delete \(name)?" }
    static func deleteUserNote(_ name: String) -> String {
        "\(name)'s account, watch history and settings are removed from the server for good. Type \(name) to confirm."
    }
    static let hiddenNote = "Not listed on the server's sign-in screen; they type their name to sign in."
    static let disabledNote = "They can't sign in or use the server."
    static let administratorNote = "Can manage the server, including this dashboard."
    static let remoteAccessNote = "Sign in from outside the server's own network."
    static let bitrateNote = "The most the server sends to a device outside its network."
    static let attemptsNote = "Wrong passwords before the account is locked. The server's default is three, five for an administrator."
    static let sessionsNote = "How many devices may play at once."
    static let syncPlayNote = "Watching together, in time, with other people."
    static let librariesFooter = "Libraries they can see. New libraries are included when All Libraries is on."
    static let devicesFooter = "Devices they can sign in from. Listed: the ones they used last, and any already allowed."
    static let channelsFooter = "The server's channels they can see."
    static let ratingFooter = "The highest rating they can see. Unrated items follow the switches below."
    static let unratedFooter = "Items without a rating are hidden from them for the kinds turned on here."
    static let allowedTagsFooter = "When there are any, they see only items with one of these tags."
    static let blockedTagsFooter = "Items with any of these tags are hidden from them."
    static let schedulesFooter = "With no times, they can use the server at any time. With times, only then."
    static let passwordFooter = "They sign in with the new password from now on. Devices already signed in stay signed in."
    static let ownPasswordFooter = "This is your account: sign in with the new password next time. This device stays signed in."
    static let resetPasswordQuestion = "Take the password away?"
    static let resetPasswordNote = "They can then sign in with their name alone, with no password."

    static let tvSessionPress = "Press to send a message, or to pause or stop what's playing."
    static let tvTasksNote = "Press a task to run it, or to stop it while it runs. Change when tasks run on an iPhone, an iPad or a Mac."
    static let tvDevicesNote = "Rename or delete devices on an iPhone, an iPad or a Mac."

    /// The header of a message sent to a session: who it's from.
    @MainActor
    static func messageHeader(_ client: JellyfinClient) -> String {
        if let user = client.session?.userName, !user.isEmpty { return "Message from \(user)" }
        return "Message from the server administrator"
    }

    /// An action's failure, in a sentence.
    static func failure(_ error: any Error) -> String {
        if let admin = error as? AdminError { return admin.errorDescription ?? "Not allowed." }
        if let refusal = error as? AdminUserRefusal { return refusal.errorDescription ?? "Not allowed." }
        return "Couldn't do that: \(error.localizedDescription)"
    }
}
