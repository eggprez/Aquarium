//  Which Jellyfin accounts belong to which of this Apple TV's users.
//
//  tvOS gives each Apple TV user their own defaults and keychain and
//  relaunches the app when the user changes (the User Management entitlement),
//  so each one's `Preferences.session` is already their own. What the system
//  doesn't say is whether what is *in* there was put there by that person: a
//  user who hadn't opened the app since storage was split came up signed in as
//  the first user (Scott, 2026-12-16), and nothing in the stored account tells
//  it from a sign-in of their own.
//
//  So it is written down. Each user's own keychain holds an id made for them,
//  and the keychain they all share holds a ledger: the accounts each id signed
//  in to or chose. At launch an account the ledger doesn't give to this user is
//  left off, and they get the sign-in screen. Two users may claim the same
//  account, and then one signing out leaves the other signed in.
//
//  An install from before the ledger has no id. With one Apple TV user, what is
//  stored is theirs. With several there is no telling whose it is, so each is
//  asked once, on the sign-in screen, by picking themselves.

#if os(tvOS)
import Foundation
import Security
import TVServices
import os

enum TVProfiles {
    /// Accounts (`SavedSession.accountKey`) by Apple TV user.
    struct Ledger: Codable, Equatable {
        var claims: [String: Set<String>] = [:]

        /// Whether an Apple TV user other than `profile` has the account.
        func othersHave(_ account: String, besides profile: String?) -> Bool {
            claims.contains { $0.key != profile && $0.value.contains(account) }
        }
    }

    enum Verdict: Equatable {
        /// These accounts are this user's; anything else stored is not.
        case keep(Set<String>)
        /// There is no telling whose the stored accounts are: ask.
        case ask
    }

    /// What to do with the accounts found in this user's storage at launch.
    /// `severalUsers` is asked for only when the answer turns on it.
    static func verdict(profile: String?, ledger: Ledger, stored: Set<String>,
                        severalUsers: () -> Bool) -> Verdict {
        if let profile, let own = ledger.claims[profile] { return .keep(stored.intersection(own)) }
        if stored.isEmpty { return .keep([]) }
        // Somebody else's claims on a box that says it has one user: a user
        // removed since, or one the system hasn't counted yet. Ask.
        return !ledger.claims.isEmpty || severalUsers() ? .ask : .keep(stored)
    }

    // MARK: - On this Apple TV

    private static let log = Logger(subsystem: "scottai.FellyJin", category: "profiles")

    /// The launch's decision. A keychain that can't be read or written (a
    /// build without the entitlement, the Simulator) keeps everything: there
    /// are no users to tell apart there, and signing someone out over a failed
    /// read would be worse than what this guards against.
    static func settle(stored: Set<String>) -> Verdict {
        #if DEBUG
        if TestLaunch.bool(TestLaunch.tvProfileOldBuild) == true { forgetEverythingForTests() }
        #endif
        // Not `try?`: that makes "no id yet", which is every install's first
        // launch with the ledger, look like a keychain that can't be read.
        let profile: String?, ledger: Ledger
        do {
            profile = try Store.profile()
            ledger = try Store.ledger()
        } catch {
            log.error("no shared keychain, profiles are not told apart: \(String(describing: error), privacy: .public)")
            return .keep(stored)
        }
        let verdict = verdict(profile: profile, ledger: ledger, stored: stored, severalUsers: { severalUsers })
        if case .keep(let accounts) = verdict {
            // Also lets go of claims whose accounts are no longer here: the
            // keychain outlives a delete and reinstall, the defaults don't.
            write(accounts)
        }
        log.notice("launch: \(stored.count) stored, \(verdict == .ask ? "asking" : "settled", privacy: .public)")
        return verdict
    }

    /// This user signed in to the account, or chose it.
    static func claim(_ account: String) {
        guard let ledger = try? Store.ledger() else { return }
        let own = (try? Store.profile()).flatMap { ledger.claims[$0] } ?? []
        guard !own.contains(account) else { return }
        write(own.union([account]))
    }

    /// This user is no longer signed in to it.
    static func release(_ account: String) {
        guard let ledger = try? Store.ledger(), let profile = try? Store.profile(),
              let own = ledger.claims[profile], own.contains(account) else { return }
        write(own.subtracting([account]))
    }

    /// Whether another of this Apple TV's users is signed in to it too.
    static func othersHave(_ account: String) -> Bool {
        do {
            return try Store.ledger().othersHave(account, besides: Store.profile())
        } catch {
            return false
        }
    }

    private static func write(_ accounts: Set<String>) {
        do {
            let profile = try Store.profile() ?? Store.makeProfile()
            var ledger = try Store.ledger()
            guard ledger.claims[profile] != accounts else { return }
            ledger.claims[profile] = accounts
            try Store.save(ledger)
        } catch {
            log.error("could not write who uses this account: \(String(describing: error), privacy: .public)")
        }
    }

    /// More than one user is set up on this Apple TV. The system's own answer:
    /// false "if there is only one Apple TV user".
    private static var severalUsers: Bool {
        #if DEBUG
        if TestRuntime.isUITest {
            return TestLaunch.argument(TestLaunch.tvProfile) != nil || TestLaunch.bool(TestLaunch.tvProfileOldBuild) == true
        }
        #endif
        return TVUserManager().shouldStorePreferencesForCurrentUser
    }

    #if DEBUG
    /// `TestLaunch.tvProfileOldBuild`: this launch is the first after an
    /// update from a build with no ledger, and a second user's storage is
    /// the first's, as that build left it.
    private static func forgetEverythingForTests() {
        guard TestRuntime.isUITest else { return }
        UserDefaults.standard.removeObject(forKey: Store.testProfileKey)
        Keychain.Household.delete(Store.ledgerAccount)
    }
    #endif

    /// The two keychain items. Reads throw on anything but "there" and "not
    /// there", which the callers must not take for each other.
    private enum Store {
        struct Failure: Error { let status: OSStatus }
        static let ledgerAccount = "household-profiles"
        static let profileAccount = "tv-profile-id"
        static let testProfileKey = "uitest_tv_profile_id"

        private static func query(_ account: String, shared: Bool) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: DeviceIdentity.service,
                kSecAttrAccount as String: account,
                // Never through iCloud: two users can share one, and an id
                // that followed it would make them the same person again.
                kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
                kSecUseUserIndependentKeychain as String: (shared ? kCFBooleanTrue : kCFBooleanFalse) as Any,
            ]
        }

        private static func read(_ account: String, shared: Bool) throws -> Data? {
            var q = query(account, shared: shared)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &out)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = out as? Data else { throw Failure(status: status) }
            return data
        }

        private static func write(_ data: Data, _ account: String, shared: Bool) throws {
            let q = query(account, shared: shared)
            // Updated in place, so a failure leaves the old one standing.
            var status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                var item = q
                item[kSecValueData as String] = data
                item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                status = SecItemAdd(item as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw Failure(status: status) }
        }

        static func profile() throws -> String? {
            #if DEBUG
            if TestRuntime.isUITest { return UserDefaults.standard.string(forKey: testProfileKey) }
            #endif
            return try read(profileAccount, shared: false).flatMap { String(data: $0, encoding: .utf8) }
        }

        static func makeProfile() throws -> String {
            let id = UUID().uuidString
            #if DEBUG
            if TestRuntime.isUITest { UserDefaults.standard.set(id, forKey: testProfileKey); return id }
            #endif
            try write(Data(id.utf8), profileAccount, shared: false)
            return id
        }

        static func ledger() throws -> Ledger {
            #if DEBUG
            if TestRuntime.isUITest { return decode(Keychain.Household.read(ledgerAccount)) }
            #endif
            return decode(try read(ledgerAccount, shared: true))
        }

        private static func decode(_ data: Data?) -> Ledger {
            data.flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) } ?? Ledger()
        }

        static func save(_ ledger: Ledger) throws {
            let data = try JSONEncoder().encode(ledger)
            #if DEBUG
            if TestRuntime.isUITest { Keychain.Household.store(data, ledgerAccount); return }
            #endif
            try write(data, ledgerAccount, shared: true)
        }
    }
}
#endif
