//  On the iPhone, the climb's speed checks follow Settings → Video →
//  "Check the connection first", like the check before a stream opens. (The
//  Apple TV has no row for it and always checks: `TVQualityEngineTests`.)

#if os(iOS)
import XCTest
@testable import Aquarium

@MainActor
final class PhoneQualityCheckTests: PhoneUnitTestCase {
    private var prefs: Preferences { Preferences.shared }
    private var saved: (adaptive: Bool, speed: Bool)!

    override func setUp() async throws {
        saved = (prefs.adaptiveQuality, prefs.speedCheck)
        prefs.adaptiveQuality = true
    }

    override func tearDown() async throws {
        prefs.adaptiveQuality = saved.adaptive
        prefs.speedCheck = saved.speed
    }

    func testMidStreamChecksFollowTheSetting() {
        prefs.speedCheck = false
        XCTAssertFalse(PlayerModel.shared.checksSpeed)
        prefs.speedCheck = true
        XCTAssertTrue(PlayerModel.shared.checksSpeed)
    }

    func testNoCheckIsAskedForWithNothingPlaying() {
        prefs.speedCheck = true
        let player = PlayerModel.shared
        guard !player.isActive else { return }
        player.maybeCheckSpeed()
        XCTAssertFalse(player.speedCheckRunning)
    }
}
#endif
