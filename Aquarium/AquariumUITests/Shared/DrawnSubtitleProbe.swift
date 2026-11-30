//  Reading the subtitle the app draws over the picture.
//
//  In a UI-test run the overlay carries one element
//  (`TestID.Player.subtitleLine`) whose label is the line on screen and whose
//  value is the player's clock at that moment. The fixtures' subtitle lines
//  end in the time they belong at ("Sidecar Espanol 00:00:05", three seconds
//  long), so a line can be checked against the clock it was drawn at.

import XCTest

struct DrawnSubtitleSample {
    var text: String
    /// Where the line belongs, read off its own words.
    var start: Double
    /// The player's clock when it was on screen.
    var clock: Double
}

extension XCUIApplication {
    /// Watches the drawn subtitle until `count` different lines containing
    /// `word` have been seen, or `timeout` passes.
    func drawnSubtitleLines(containing word: String, count: Int, timeout: TimeInterval) -> [DrawnSubtitleSample] {
        let line = descendants(matching: .any).matching(identifier: TestID.Player.subtitleLine).firstMatch
        var seen: [DrawnSubtitleSample] = []
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, seen.count < count {
            if line.exists {
                // The clock first: read after the words, a line caught as it
                // left would look late.
                let clock = Double(line.value as? String ?? "") ?? -1
                let text = line.label
                if text.contains(word), let start = Self.stamp(in: text), clock >= 0,
                   !seen.contains(where: { $0.start == start }) {
                    seen.append(DrawnSubtitleSample(text: text, start: start, clock: clock))
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return seen
    }

    /// "… 00:01:05" at the end of a fixture line, in seconds.
    static func stamp(in text: String) -> Double? {
        guard let last = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).last else { return nil }
        let parts = last.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 3 else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }
}

extension XCTestCase {
    /// Each line was on screen inside its own three seconds, give or take
    /// the time it takes to read the screen. Ten seconds late — what the
    /// stream's own subtitle track was — fails by a wide margin.
    func assertOnTime(_ samples: [DrawnSubtitleSample], atLeast count: Int, _ what: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(samples.count, count, "\(what): saw \(samples.map(\.text))", file: file, line: line)
        for sample in samples {
            XCTAssertGreaterThanOrEqual(sample.clock, sample.start - 0.5,
                                        "\(what): \"\(sample.text)\" was up early, at \(sample.clock)", file: file, line: line)
            XCTAssertLessThanOrEqual(sample.clock, sample.start + 3 + 1,
                                     "\(what): \"\(sample.text)\" was up late, at \(sample.clock)", file: file, line: line)
        }
    }
}
