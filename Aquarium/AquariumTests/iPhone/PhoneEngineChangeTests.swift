//  What passes between two streams, and between two engines, when one gives
//  way to the other.

#if os(iOS) && canImport(Libmpv)
import CoreMedia
import XCTest
@testable import Aquarium

@MainActor
final class PhoneEngineChangeTests: PhoneUnitTestCase {
    /// Looked for after a report (2026-12-12) of sound under a still picture on
    /// leaving a download, which no test has reproduced: one way to it. The
    /// clock frames are stamped with
    /// ran on while the stream opened, and was then set back behind them.
    func testThePictureClockStartsAgainWithTheNextFile() {
        let layer = MPVSampleBufferLayer()
        layer.follow(position: 1_200, running: true)
        XCTAssertEqual(CMTimebaseGetRate(layer.clock), 1)
        layer.rewind()
        XCTAssertEqual(CMTimebaseGetRate(layer.clock), 0, "the clock runs on while the next file opens")
        let stamp = CMTimebaseGetTime(layer.clock).seconds
        XCTAssertEqual(stamp, 0, accuracy: 0.001)
        // The new file's first playhead, a little before the old one's.
        layer.follow(position: 1_195, running: true)
        XCTAssertGreaterThanOrEqual(CMTimebaseGetTime(layer.clock).seconds, stamp, "set back behind the frames already handed over")
        XCTAssertEqual(CMTimebaseGetTime(layer.clock).seconds, 1_195, accuracy: 0.5)
        XCTAssertEqual(CMTimebaseGetRate(layer.clock), 1)
    }

    /// Going from mpv to AVPlayer, the speed and the volume go too.
    func testAVPlayerIsToldTheSpeedWhenItTakesOverFromMPV() throws {
        let player = PlayerModel.shared
        try XCTSkipIf(player.isActive, "something is playing in the host")
        let speed = player.speed
        defer {
            _ = player.makeEngine(.apple)
            player.speed = speed
        }
        _ = try XCTUnwrap(player.makeEngine(.mpv), "libmpv started")
        player.speed = 1.5
        let apple = try XCTUnwrap(player.makeEngine(.apple))
        XCTAssertEqual(apple.rate, 1.5, accuracy: 0.001)
    }
}
#endif
