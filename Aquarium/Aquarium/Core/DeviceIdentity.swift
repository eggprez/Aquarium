//  The id Jellyfin knows this device by.
//
//  Kept in the keychain, in an item that is never synchronised and is marked
//  this-device-only: iCloud doesn't carry it to another device, and an
//  encrypted backup restored onto other hardware doesn't bring it along. It
//  outlives an app update, and on iOS and tvOS today a delete and reinstall
//  too. It used to live in the defaults, where a backup, a migration or (in
//  builds before the rename) iCloud copied it to other hardware, and where a
//  reinstall or another Apple TV user lost it. Two devices with one id are
//  one device to Jellyfin; one device with many ids fills its device list.
//
//  On the Apple TV it sits in the keychain every user of the box shares, so
//  the box is one device whoever is watching. Where that keychain can't be
//  had (a build without the entitlement, the Simulator) the user's own is
//  used.
//
//  Compiled into the Apple Watch app as well.

import Foundation
import Security

enum DeviceIdentity {
    /// The app's keychain service from before it was Aquarium — see `Keychain`.
    static let service = "FellyJin"
    static let account = "device-id"

    /// Where to look, in order. True is the Apple TV's shared keychain.
    private static var places: [Bool] {
        #if os(tvOS)
        [true, false]
        #else
        [false]
        #endif
    }

    private static func query(sharedAcrossUsers: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
        #if os(tvOS)
        if sharedAcrossUsers { q[kSecUseUserIndependentKeychain as String] = kCFBooleanTrue as Any }
        #else
        _ = sharedAcrossUsers
        #endif
        return q
    }

    /// The id kept in the keychain, if there is one.
    static func read() -> String? {
        for shared in places {
            var q = query(sharedAcrossUsers: shared)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
               let data = out as? Data, let id = String(data: data, encoding: .utf8), !id.isEmpty {
                return id
            }
        }
        return nil
    }

    /// Adds the id; never replaces one. An id once kept is the device's for
    /// good. A duplicate means one is already there, which is success.
    @discardableResult
    static func store(_ id: String) -> Bool {
        for shared in places {
            var q = query(sharedAcrossUsers: shared)
            q[kSecValueData as String] = Data(id.utf8)
            // Background downloads and progress reports run with the screen
            // locked, so after first unlock; this-device-only so a backup
            // never takes it elsewhere.
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let status = SecItemAdd(q as CFDictionary, nil)
            if status == errSecSuccess || status == errSecDuplicateItem { return true }
        }
        return false
    }

    /// This device's id: the kept one, or one made now and kept.
    ///
    /// The id the defaults held under `legacyKey` is not carried over: it may
    /// be a copy of another device's. A device moving to this build is one new
    /// entry on the server, once. The defaults are only the fallback for a
    /// process with no keychain to use, and `useKeychain` false (test mode)
    /// keeps to them altogether.
    static func resolve(
        legacyKey: String,
        defaults d: UserDefaults = .standard,
        useKeychain: Bool = true,
        keychain: (read: () -> String?, store: (String) -> Bool) = (DeviceIdentity.read, DeviceIdentity.store)
    ) -> String {
        if useKeychain {
            if let kept = keychain.read() { return kept }
            let id = UUID().uuidString
            // Another process (a widget, the share sheet) may have added one
            // in between; whichever is there now is the one.
            if keychain.store(id) { return keychain.read() ?? id }
        }
        if let existing = d.string(forKey: legacyKey), !existing.isEmpty { return existing }
        let id = UUID().uuidString
        d.set(id, forKey: legacyKey)
        return id
    }
}
