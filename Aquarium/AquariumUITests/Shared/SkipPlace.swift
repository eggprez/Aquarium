//  Where Skip Intro and Skip Credits stand: just above the scrubber,
//  at its trailing end (2026-12-31; they floated a good way over it before).

import XCTest

extension AquariumUITestCase {
    /// With the controls up: the button's foot is just above the scrubber's
    /// bar, which runs through the middle of the scrubber's frame, and clear
    /// of it. A photograph goes in the results.
    func assertJustAboveScrubber(_ skip: XCUIElement, _ name: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let scrubber = app.element(TestID.Player.scrubber)
        scrubber.waitToExist(10, file: file, line: line)
        let button = skip.frame, bar = scrubber.frame.midY
        #if !os(macOS)   // there it is the whole desktop
        attachScreenshot("\(name) above the scrubber")
        #endif
        #if os(tvOS)
        let most: CGFloat = 45
        #else
        let most: CGFloat = 24
        #endif
        let gap = bar - button.maxY
        // A television keeps it inside the safe area, short of the bar's end.
        let end = scrubber.frame.maxX - button.maxX
        #if os(tvOS)
        let inset: CGFloat = 100
        #else
        let inset: CGFloat = 4
        #endif
        XCTAssertTrue((-4...inset).contains(end), "\(name) \(button) is not at the trailing end of \(scrubber.frame)",
                      file: file, line: line)
        XCTAssertGreaterThan(gap, 8, "\(name) \(button) is on the scrubber's bar at \(bar)", file: file, line: line)
        XCTAssertLessThan(gap, most, "\(name) \(button) floats over the scrubber's bar at \(bar)", file: file, line: line)
    }
}
