//  Apple TV profiles, 2026-12-16: when an account from iCloud is taken up
//  (`Preferences.adoptsCloudSession` — never another profile's account on
//  a profile that was never signed in to it). Whose the stored accounts
//  are is TVProfilesTests.

#if os(tvOS)
import XCTest
@testable import Aquarium

final class TVProfileAndAirPlayTests: TVUnitTestCase {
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
}
#endif
