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
    static let refusedAnyway = "The server turned this down, though this account is still an administrator. Try again in a moment; if it keeps happening, this account's own permissions on the server may not allow it."
    static let remoteControlRefused = "This account isn't allowed to control other people's sessions. Turn on “Control other people's sessions” for it in Users."
    static let scanNotGiven = "This account can't see this library, so the server won't scan it from here. Scan All Libraries does, or give this account the library in Users."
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

    // Phase 4.
    static let libraryListFooter = "Choose a library to scan it, change its folders and options, rename it or remove it."
    static let librariesEmpty = "The server has no libraries."
    static let newLibraryFoldersFooter = "Folders on the server, not on this device. Choose them from the server's own drives."
    static let newLibraryOptionsFooter = "More options, and the order metadata is fetched in, are on the library's page once it's made."
    static let foldersFooter = "Removing a folder takes its items out of the library. The files stay on the server's disk."
    static let libraryRenamedNote = "Renamed: the library's counts and Scan come back after the server's scan."
    static let scanStarted = "Scan started"
    static let refreshMetadataQuestion = "Refresh all metadata?"
    static let refreshMetadataNote = "Every item's details are fetched again from the internet, replacing what the server has. On a big library it takes a long time."
    static func removeFolderQuestion(_ path: String) -> String { "Remove \((path as NSString).lastPathComponent)?" }
    static let removeFolderNote = "Its items leave the library. The folder and its files stay on the server."
    static func deleteLibraryQuestion(_ name: String) -> String { "Remove \(name)?" }
    static func deleteLibraryNote(_ name: String) -> String {
        "\(name) and everything the server knows about its items (watch history, metadata, pictures) are removed from the server. The files stay on its disk. Type \(name) to confirm."
    }
    static let optionsFooter = "Saved to the server for everyone. The whole set of options is sent back as the server sent it, with only your changes."
    static let realtimeNote = "Notice new and changed files as soon as they appear. Some network drives can't tell the server."
    static let enabledNote = "Turned off, the library is hidden from everyone and not scanned."
    static let chapterImagesNote = "Pictures for each chapter, shown when skipping through."
    static let trickplayNote = "Small pictures shown while scrubbing. They take time and space to make."
    static let duringScanNote = "Make them as part of each library scan, rather than only in the nightly task."
    static let subtitleLanguagesFooter = "Subtitles in these languages are downloaded when a subtitle plugin is installed."
    static let fetchersFooter = "On and in order: the server asks the first for each detail, then the next for what's missing."
    static let folderPickerFooter = "These are the server's folders. Type a path, or go into a folder and choose it."
    static let pluginsFooter = "Plugins run on the server. Choose one to turn it off, remove it or change its settings."
    static let pluginsEmpty = "No plugins are installed."
    static let restartNeeded = "The server needs a restart for plugin changes to take effect."
    static let pluginBundledNote = "Comes with the server: it can't be removed."
    static let pluginSettingsNote = "This plugin's settings are a page of the web dashboard. It opens in your browser."
    static func uninstallQuestion(_ name: String) -> String { "Uninstall \(name)?" }
    static let uninstallNote = "It's removed when the server next restarts. Its settings may stay on the server."
    static let catalogWarning = "Plugins run on the server with full access to it, its files and its users. Install only from repositories you trust."
    static let catalogEmpty = "The catalog is empty. Check the repositories."
    static func installQuestion(_ name: String, _ version: String) -> String { "Install \(name) \(version)?" }
    static func installNote(_ repository: String) -> String {
        "From \(repository). It runs on the server with full access to it, and starts after a restart."
    }
    static let repositoriesFooter = "The catalog lists the plugins in these repositories. Add only repositories you trust."
    static func removeRepositoryQuestion(_ name: String) -> String { "Remove \(name)?" }
    static let removeRepositoryNote = "Its plugins leave the catalog. Plugins already installed from it stay."
    static let apiKeysFooter = "A key lets an app use the whole server as an administrator, with no password. Revoke one an app no longer needs."
    static let apiKeysEmpty = "There are no API keys."
    static let newKeyFooter = "The name is only for you: it says which app has the key."
    static func revokeQuestion(_ app: String) -> String { "Revoke \(app)'s key?" }
    static let revokeNote = "Anything using it is refused from now on. This can't be undone."
    static let keyCopied = "Key copied"
    static let backupsFooter = "Backups are kept on the server, in its data folder. Restoring one is done from the web dashboard: it replaces everything on the server."
    static let backupsEmpty = "No backups yet."
    static let backupOptionsFooter = "The database and settings are always included. The rest can make a backup much bigger."
    static let backupCreated = "Backup made"

    // Phase 5.
    static let configChangesFooter = "Only these values are sent. Everything else stays as the server has it."
    static let configNoChanges = "No changes yet."
    static let configRestartNeeded = "The server needs a restart before some of these changes take effect."
    static let configSaved = "Saved"
    static let configAdvancedNote = "Values most servers never need to change."
    static let networkConfirmTitle = "Save Networking Changes?"
    static let networkConfirmNote = "A wrong value here can make the server unreachable for every app, Aquarium included, until it's put right on the computer the server runs on."
    static let networkCutOff = "Aquarium will lose the server"
    static let networkMayCutOff = "Aquarium may lose the server"
    static let networkNoWarning = "Aquarium's own connection doesn't depend on these values."
    static let liveTVTunersFooter = "Tuners bring in the channels. An M3U playlist is a file on the server or a URL; an HDHomeRun is an address on the server's network."
    static let liveTVProvidersFooter = "Guide data says what's on. An XMLTV guide is a file on the server or a URL."
    static let liveTVWebNote = "Schedules Direct and matching guide channels to tuner channels are set up in the web dashboard: Schedules Direct's sign-in and lineup choice need its account, and mapping is a long side-by-side list. It opens in your browser."
    static let tunersEmpty = "No tuners. Add one to watch live TV."
    static let providersEmpty = "No guide data. Add a guide to see what's on."
    static func removeTunerQuestion(_ name: String) -> String { "Remove \(name)?" }
    static let removeTunerNote = "Its channels leave Live TV for everyone, with their guide and any recordings scheduled on them."
    static func removeProviderQuestion(_ name: String) -> String { "Remove the \(name) guide?" }
    static let removeProviderNote = "Channels lose the programme details it gave them until another guide is added."
    static let tunerSheetFooter = "Streams at once: how many channels it can send together. 0 is no limit."
    static let discoverNote = "Looks for HDHomeRun tuners on the server's network."
    static let discoverNone = "No new tuners found on the server's network."
    static let providerSheetFooter = "The full path of an XMLTV file on the server, or its http(s) address. The server reads it before adding it."
    static let guideRefreshStarted = "Guide refresh started"
    static let cssNote = "Only the web client uses this. Aquarium and other apps ignore it."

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
        if let refusal = error as? AdminServerRefusal { return refusal.errorDescription ?? "Not allowed." }
        if let refusal = error as? AdminConfigRefusal { return refusal.errorDescription ?? "Not allowed." }
        return "Couldn't do that: \(error.localizedDescription)"
    }
}
