//  The slow-connection badge on the iPhone: see Shared/SlowConnectionProbe.swift.

#if os(iOS)
import XCTest

final class PhoneSlowConnectionTests: PhoneUITestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try standardOnly()
        try requireSwitchProxy()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        SwitchProxy.reset()
        try super.tearDownWithError()
    }

    /// The speed test before playing finds the line short.
    func testTheSpeedTestFindsTheLineTooSlowForTheOriginal() throws {
        SwitchProxy.slow(12_000_000, matching: "")
        try playHeavyOriginal(speedCheck: true)
        assertSlowConnectionBadge(within: 60)
    }

    /// With no speed test, what the stream itself does says so.
    func testTheStreamItselfShowsTheLineIsTooSlow() throws {
        SwitchProxy.slow(7_000_000, matching: "")
        try playHeavyOriginal(speedCheck: false)
        assertSlowConnectionBadge(within: 120)
        assertNoWordedCard(for: 45)
    }

    /// A line that carries the file is not warned about.
    func testAFastLineIsNotWarnedAbout() throws {
        try playHeavyOriginal(speedCheck: true)
        assertNoSlowConnectionBadge(for: 30)
    }

    /// Auto moves the quality instead, and says that.
    func testAutoIsNotWarnedAbout() throws {
        SwitchProxy.slow(7_000_000, matching: "")
        try playHeavyOriginal(auto: true, speedCheck: true)
        assertNoSlowConnectionBadge(for: 30)
    }
}
#endif
