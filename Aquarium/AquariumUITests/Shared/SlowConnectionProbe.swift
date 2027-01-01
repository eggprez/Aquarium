//  The slow-connection badge: an original file, picked by hand, over a line
//  too slow for it. The same on every platform, so the test is here and each
//  platform's class calls it.
//
//  Through the switch proxy (Shared/SwitchProxy.swift), which
//  `Tools/run-tests.sh` starts; without it these skip. The film is QA Show
//  S01E20, a 15.6 Mbps MP4 both engines play as it is.

#if !os(watchOS)
import XCTest

extension AquariumUITestCase {
    static var heavyOriginal: String { "638d0a75018a59da80f1480c99fe52ed" }

    /// Plays the heavy file through the proxy. `auto` off is the original
    /// by choice; `speedCheck` times the line first, as it would away from
    /// home.
    func playHeavyOriginal(auto: Bool = false, speedCheck: Bool, engine: String? = nil,
                           file: StaticString = #filePath, line: UInt = #line) throws {
        let api = try JellyfinAPI.signIn()
        try api.setResume(Self.heavyOriginal, seconds: 0)
        launch(engine: engine,
               arguments: ["-settings_advanced_mode", "YES", "-adaptive", auto ? "YES" : "NO",
                           "-speed_check", speedCheck ? "YES" : "NO",
                           "-AquariumSpeedCheckAway", speedCheck ? "YES" : "NO"],
               environment: [TestLaunch.serverEnv: SwitchProxy.server,
                             TestLaunch.linkEnv: "aquarium://play/\(Self.heavyOriginal)"])
        app.element(TestID.Player.root).waitToExist(90, file: file, line: line)
    }

    /// The badge comes up within `timeout`, icon only, at the top left, and
    /// goes by itself. The stream is left as it was.
    func assertSlowConnectionBadge(within timeout: TimeInterval,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let badge = app.element(TestID.Player.slowConnectionBadge)
        XCTAssertTrue(badge.waitForExistence(timeout: timeout), "no slow-connection badge", file: file, line: line)
        let frame = badge.frame, screen = app.element(TestID.Player.root).frame
        XCTAssertEqual(badge.label, "Slow connection", "what VoiceOver says", file: file, line: line)
        #if !os(macOS)   // there it is the whole desktop
        attachScreenshot("slow connection badge")
        #endif
        #if os(tvOS)
        let widest: CGFloat = 140
        #else
        let widest: CGFloat = 70
        #endif
        XCTAssertLessThan(frame.width, widest, "more than an icon: \(frame)", file: file, line: line)
        XCTAssertLessThan(frame.midX, screen.midX, "not at the left: \(frame) in \(screen)", file: file, line: line)
        XCTAssertLessThan(frame.midY, screen.midY, "not at the top: \(frame) in \(screen)", file: file, line: line)
        XCTAssertFalse(app.staticTexts["Slow connection"].exists, "words on the screen", file: file, line: line)
        XCTAssertTrue(badge.waitToVanish(45), "the badge stayed up", file: file, line: line)
        XCTAssertFalse(app.element(TestID.Player.bitrateBadge).exists, "the quality was changed", file: file, line: line)
    }

    /// The line stays too slow and the picture keeps stopping, and still
    /// only the icon has spoken: the worded card stays away.
    func assertNoWordedCard(for seconds: TimeInterval,
                            file: StaticString = #filePath, line: UInt = #line) {
        let card = app.element(TestID.Player.slowStreamNotice)
        XCTAssertFalse(card.waitForExistence(timeout: seconds), "the worded card came up too", file: file, line: line)
        #if !os(macOS)
        attachScreenshot("still stalling")
        #endif
    }

    /// Nothing is said for `seconds`.
    func assertNoSlowConnectionBadge(for seconds: TimeInterval,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(app.element(TestID.Player.slowConnectionBadge).waitForExistence(timeout: seconds),
                       "warned of a slow connection", file: file, line: line)
    }
}
#endif
