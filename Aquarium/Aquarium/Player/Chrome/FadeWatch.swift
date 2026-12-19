//  Late frames while the player's controls fade, written to the log.
//
//  "Sometimes the fade stutters" on a Duo has been answered three times from
//  reading the code (2026-12-09, -13, -19), and a simulator never shows it.
//  A saved diagnostic log now says whether the main thread was late during a
//  fade, by how much and when, to set beside whatever else was logged then.
//  It sees the main thread only: a fade that is late with nothing written
//  here is late in drawing.

#if os(iOS)
import os
import QuartzCore
import UIKit

@MainActor
final class FadeWatch: NSObject {
    nonisolated private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "fade")
    /// Two frames at 60 a second and a little: a gap anyone could see.
    nonisolated static let lateAfter: Double = 0.036

    private var link: CADisplayLink?
    private var started: Double = 0
    private var ticks: [Double] = []
    private var length: Double = 0
    private var showing = false

    /// Watch the fade that is starting now.
    func begin(showing: Bool, length: Double) {
        link?.invalidate()
        self.showing = showing
        self.length = length
        started = CACurrentMediaTime()
        ticks = []
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        ticks.append(now)
        guard now - started >= length else { return }
        link?.invalidate()
        link = nil
        guard let late = Self.worstGap(from: started, ticks: ticks), late.gap > Self.lateAfter else { return }
        Self.log.notice("controls fading \(self.showing ? "in" : "out", privacy: .public): \(Int(late.gap * 1000)) ms without a frame, \(Int(late.at * 1000)) ms in; \(self.ticks.count) frames")
    }

    /// The longest wait between frames, the one before the first included,
    /// and how far in it began.
    nonisolated static func worstGap(from start: Double, ticks: [Double]) -> (gap: Double, at: Double)? {
        var last = start
        var worst: (gap: Double, at: Double)?
        for tick in ticks {
            if tick - last > (worst?.gap ?? 0) { worst = (tick - last, last - start) }
            last = tick
        }
        return worst
    }
}
#endif
