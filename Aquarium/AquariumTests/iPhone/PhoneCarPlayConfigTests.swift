//  CarPlay's switches. The scene itself is CPTemplates and can't be driven
//  from a test (MANUAL.md, "CarPlay"), but what a car or Apple HomeView is
//  allowed to show is decided by the entitlements, and CarPlay is audio
//  only (the Video tab was taken out 2026-11-30). Apple's CarPlay Developer
//  Guide (2026-10-13): "Multiple CarPlay entitlements may not be combined in
//  a single app" — so the audio entitlement stands alone. A build signed
//  with both (1.6 build 6, 2026-11-19) did not appear on HomeView.
//
//  Read from the source tree, which the simulator shares with the Mac: a
//  simulator build isn't signed with the real entitlements.

#if os(iOS)
import XCTest
@testable import Aquarium

@MainActor
final class PhoneCarPlayConfigTests: PhoneUnitTestCase {
    /// Aquarium/ — two folders up from AquariumTests/iPhone/.
    private var projectFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func plist(_ name: String) throws -> [String: Any] {
        let url = projectFolder.appendingPathComponent(name)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "source tree not reachable from this device")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// Regression (2026-11-19): audio and video entitlements together are
    /// against Apple's rules, whatever the flag says.
    func testCarPlayEntitlementsAreNotCombined() throws {
        let keys = try plist("Aquarium-iOS.entitlements").keys.filter { $0.hasPrefix("com.apple.developer.carplay-") }
        XCTAssertEqual(keys, ["com.apple.developer.carplay-audio"])
    }

    /// CarPlay is audio only (2026-11-30): the switch that turned on the
    /// Video tab is gone from the source and from the app the tests run in.
    func testCarPlayHasNoVideoSwitch() throws {
        XCTAssertNil(try plist("Info.plist")["FJCarPlayVideo"])
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "FJCarPlayVideo"))
    }

    /// Apple's "Preparing your iOS app for CarPlay development" has a CarPlay
    /// app name its provisioning profile itself rather than leave it to
    /// Xcode. The App Store export does that: signed by hand, with a profile
    /// named for the app and for everything it carries inside it.
    func testAppStoreExportNamesAProfileForEveryBundle() throws {
        let options = try plist("Tools/Signing/ExportOptions-iOS-AppStore.plist")
        XCTAssertEqual(options["signingStyle"] as? String, "manual")
        XCTAssertEqual(options["signingCertificate"] as? String, "Apple Distribution")
        let profiles = try XCTUnwrap(options["provisioningProfiles"] as? [String: String])
        XCTAssertEqual(Set(profiles.keys), [
            "scottai.FellyJin",
            "scottai.FellyJin.LiveActivities",
            "scottai.FellyJin.watchkitapp",
            "scottai.FellyJin.watchkitapp.widgets",
        ])
        XCTAssertFalse(profiles.values.contains { $0.isEmpty })
    }

    // MARK: Instant Mix in the car

    /// A mix that was made opens the queue it made: the Now Playing screen
    /// looks no different with a mix behind it, and the car has no toast.
    func testInstantMixThatWorkedOpensTheQueue() {
        let feedback = CarPlaySceneDelegate.MixFeedback(started: true, isLocal: false, offlineFallback: false, hasUpNext: true)
        XCTAssertTrue(feedback.showsQueue)
        XCTAssertNil(feedback.alert)
    }

    /// Offline the queue still opens, and the car says where the mix came from.
    func testOfflineInstantMixOpensTheQueueAndSaysSo() {
        let feedback = CarPlaySceneDelegate.MixFeedback(started: true, isLocal: true, offlineFallback: true, hasUpNext: true)
        XCTAssertTrue(feedback.showsQueue)
        XCTAssertEqual(feedback.alert?.title, "Offline")
    }

    /// No mix, no queue: an alert says why, by where the mix was asked for.
    func testInstantMixThatFailedSaysWhyAndOpensNothing() {
        let server = CarPlaySceneDelegate.MixFeedback(started: false, isLocal: false, offlineFallback: false, hasUpNext: true)
        XCTAssertFalse(server.showsQueue)
        XCTAssertEqual(server.alert?.title, "Couldn't build a mix")
        XCTAssertEqual(server.alert?.detail, "The server didn't send a mix for this song.")
        let local = CarPlaySceneDelegate.MixFeedback(started: false, isLocal: true, offlineFallback: false, hasUpNext: false)
        XCTAssertFalse(local.showsQueue)
        XCTAssertEqual(local.alert?.detail, "Nothing on this device goes with this song.")
    }

    /// Nothing after the song playing: an empty list is not opened.
    func testInstantMixWithNothingQueuedOpensNoList() {
        let feedback = CarPlaySceneDelegate.MixFeedback(started: true, isLocal: false, offlineFallback: false, hasUpNext: false)
        XCTAssertFalse(feedback.showsQueue)
    }

    /// The Mac's entitlements stay free of CarPlay: App Store Connect refuses
    /// a Mac upload that carries those keys.
    func testMacEntitlementsCarryNoCarPlay() throws {
        let keys = try plist("Aquarium.entitlements").keys.filter { $0.contains("carplay") }
        XCTAssertEqual(keys, [])
    }
}
#endif
