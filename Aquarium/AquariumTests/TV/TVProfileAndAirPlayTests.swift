//  Two Apple TV fixes of 2026-12-16: which mpv audio output a route gets
//  (`MPVEngine.audioOutput(routeIsAirPlay:)` — AirPlay speakers on the
//  synchronised one), and when an account from iCloud is taken up
//  (`Preferences.adoptsCloudSession` — never another profile's account on
//  a profile that was never signed in to it).

#if os(tvOS)
import XCTest
@testable import Aquarium

final class TVProfileAndAirPlayTests: TVUnitTestCase {
    // MARK: AirPlay speakers

    func testAirPlayRoutePlaysThroughAVFoundation() {
        XCTAssertEqual(MPVEngine.audioOutput(routeIsAirPlay: true), "avfoundation")
    }

    func testWiredRouteKeepsAudioUnit() {
        // HDMI and eARC: the output every per-rate offset was measured on.
        XCTAssertEqual(MPVEngine.audioOutput(routeIsAirPlay: false), "audiounit")
    }

    func testForcedOutputWinsOnlyWhenItIsOneOfTheTwo() {
        XCTAssertEqual(MPVEngine.audioOutput(routeIsAirPlay: false, forced: "avfoundation"), "avfoundation")
        XCTAssertEqual(MPVEngine.audioOutput(routeIsAirPlay: true, forced: "audiounit"), "audiounit")
        XCTAssertEqual(MPVEngine.audioOutput(routeIsAirPlay: true, forced: "pulse"), "avfoundation")
        XCTAssertEqual(MPVEngine.audioOutput(routeIsAirPlay: false, forced: ""), "audiounit")
    }

    // MARK: Profiles

    func testANewAppleTVTakesUpTheAccountFromICloud() {
        XCTAssertTrue(Preferences.adoptsCloudSession(account: "s|a", ownAccounts: [], householdAccounts: []))
    }

    func testAnAccountOfThisPersonsOwnIsTakenUp() {
        // From their phone, with someone else signed in on another profile.
        XCTAssertTrue(Preferences.adoptsCloudSession(account: "s|b", ownAccounts: [], householdAccounts: ["s|a"]))
        XCTAssertTrue(Preferences.adoptsCloudSession(account: "s|a", ownAccounts: ["s|a"], householdAccounts: ["s|a"]))
    }

    func testANewProfileIsNotSignedInAsAnotherProfilesAccount() {
        // A shared iCloud carries profile A's account; the household keychain
        // has its token. Profile B gets "Who's watching?" instead.
        XCTAssertFalse(Preferences.adoptsCloudSession(account: "s|a", ownAccounts: [], householdAccounts: ["s|a"]))
    }

    // MARK: Another profile's account in this profile's storage

    func testAnAccountOnlyInTheHouseholdKeychainIsBorrowed() {
        // Scott's profile B: the first profile's account in B's defaults,
        // its token only in the keychain every profile shares.
        XCTAssertTrue(Preferences.isBorrowed(ownToken: false, householdToken: true))
    }

    func testAnAccountSignedInOrChosenHereIsNotBorrowed() {
        XCTAssertFalse(Preferences.isBorrowed(ownToken: true, householdToken: true))
        XCTAssertFalse(Preferences.isBorrowed(ownToken: true, householdToken: false))
    }

    func testAnAccountWithNoTokenAnywhereIsLeftToTheSignedOutPath() {
        XCTAssertFalse(Preferences.isBorrowed(ownToken: false, householdToken: false))
    }
}
#endif
