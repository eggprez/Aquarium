//  The device id (Core/DeviceIdentity.swift): made once, kept in this
//  device's keychain, never made again while one is kept, and never taken
//  from the defaults, where a backup, a migration or an old build's iCloud
//  sync may have put another device's.

import XCTest
@testable import Aquarium

final class DeviceIdentityTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "DeviceIdentityTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// A keychain of one item, as the real one behaves: an add over an
    /// existing item leaves the existing one.
    private final class FakeKeychain {
        var item: String?
        var refuses = false
        var adds = 0
        func read() -> String? { item }
        func store(_ id: String) -> Bool {
            adds += 1
            if refuses { return false }
            if item == nil { item = id }
            return true
        }
    }

    private func resolve(_ k: FakeKeychain, useKeychain: Bool = true) -> String {
        DeviceIdentity.resolve(legacyKey: "device_id", defaults: defaults, useKeychain: useKeychain,
                               keychain: (k.read, k.store))
    }

    func testMadeOnceThenReadEveryTime() {
        let k = FakeKeychain()
        let first = resolve(k)
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(resolve(k), first)
        XCTAssertEqual(resolve(k), first)
        XCTAssertEqual(k.adds, 1, "a kept id was made again")
    }

    /// The bug: the id lived in the defaults, which travel in backups and
    /// device migrations, so two devices could share one.
    func testAnIdInTheDefaultsIsNotCarriedIntoTheKeychain() {
        defaults.set("C5553779-87F3-4291-B927-3D09DB86D2E0", forKey: "device_id")
        let k = FakeKeychain()
        let id = resolve(k)
        XCTAssertNotEqual(id, "C5553779-87F3-4291-B927-3D09DB86D2E0")
        XCTAssertEqual(k.item, id)
    }

    func testAKeptIdWinsOverTheDefaults() {
        defaults.set("old", forKey: "device_id")
        let k = FakeKeychain()
        k.item = "kept"
        XCTAssertEqual(resolve(k), "kept")
    }

    /// Another process adding first: the one in the keychain is the id.
    func testARacingAddEndsOnTheKeptId() {
        var reads = 0
        let id = DeviceIdentity.resolve(
            legacyKey: "device_id", defaults: defaults,
            keychain: ({ reads += 1; return reads == 1 ? nil : "theirs" }, { _ in true }))
        XCTAssertEqual(id, "theirs")
    }

    /// No keychain to be had: the defaults, made once and then kept.
    func testNoKeychainFallsBackToOneIdInTheDefaults() {
        let k = FakeKeychain()
        k.refuses = true
        let first = resolve(k)
        XCTAssertEqual(defaults.string(forKey: "device_id"), first)
        XCTAssertEqual(resolve(k), first)
    }

    func testTestModeKeepsOffTheKeychain() {
        let k = FakeKeychain()
        let id = resolve(k, useKeychain: false)
        XCTAssertEqual(k.adds, 0)
        XCTAssertEqual(defaults.string(forKey: "device_id"), id)
    }

    /// What the app is running with is what is kept. In test mode that is the
    /// test defaults, and the real keychain is left alone: on a Mac it holds the
    /// installed copy's id, and asking for it can wait on a permission prompt
    /// nobody answers (hung for 10 minutes, 2026-12-17).
    func testTheAppsIdIsTheKeptOne() {
        let id = Preferences.shared.deviceId
        XCTAssertFalse(id.isEmpty)
        #if DEBUG
        if TestRuntime.isUITest {
            XCTAssertEqual(UserDefaults.standard.string(forKey: "device_id"), id)
            return
        }
        #endif
        if let kept = DeviceIdentity.read() { XCTAssertEqual(kept, id) }
    }
}
