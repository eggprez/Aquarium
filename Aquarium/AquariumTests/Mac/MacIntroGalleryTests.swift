//  Pictures of every screen of the first-run intro on the Mac, for looking
//  at the wording and the layout. Capture only, so skipped unless asked for:
//  `TEST_RUNNER_AQUARIUM_INTRO_GALLERY=1 Tools/run-tests.sh unit --only
//  AquariumTests/MacIntroGalleryTests`.
//
//  A Mac UI test's screenshot is of the whole desktop, with whatever other
//  windows are open on it. This draws the intro in a window of its own and
//  keeps only what that window drew.

#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import Aquarium

@MainActor
final class MacIntroGalleryTests: MacUnitTestCase {
    private static let size = CGSize(width: 560, height: 640)
    private var window: NSWindow!

    private func settle(_ seconds: TimeInterval = 0.6) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// A click at this place in the window (from its top left), given to the
    /// window itself: the pointer stays where it is.
    private func click(_ x: CGFloat, _ y: CGFloat) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: Self.size.height - y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
            settle(0.1)
        }
        settle()
    }

    private func capture(_ name: String) throws {
        let view = try XCTUnwrap(window.contentView)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(Self.size.width) * 2, pixelsHigh: Int(Self.size.height) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = Self.size
        view.cacheDisplay(in: view.bounds, to: rep)
        let attachment = XCTAttachment(data: try XCTUnwrap(rep.representation(using: .png, properties: [:])),
                                       uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func walk(advanced: Bool) throws {
        let prefs = Preferences.shared, mode = prefs.advancedMode
        let done = UserDefaults.standard.object(forKey: Intro.doneKey)
        defer {
            prefs.advancedMode = mode
            UserDefaults.standard.set(done, forKey: Intro.doneKey)
            window.close()
        }
        let intro = IntroView {}
            .environment(prefs)
            .environment(JellyfinClient.shared)
            .environment(AppModel.shared)
            .frame(width: Self.size.width, height: Self.size.height)
            .background(Theme.background)
        // Borderless, so it can be drawn off the edge of the screen.
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: Self.size),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: intro)
        window.orderBack(nil)
        settle(1.5)

        let path = advanced ? "advanced" : "basic"
        for (i, step) in Intro.steps(advanced: advanced).enumerated() {
            if i == 0 {
                // The second of the two cards; a new person starts on the first.
                if advanced { try click(280, 490) }
            } else {
                // Continue, in the bottom right corner.
                try click(490, 612)
            }
            try capture("mac gallery \(path) \(i + 1) \(step.rawValue)")
        }
    }

    private func onlyWhenAsked() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AQUARIUM_INTRO_GALLERY"] == "1",
                          "only when taking pictures of the intro")
    }

    func testPictureEveryBasicScreen() throws {
        try onlyWhenAsked()
        try walk(advanced: false)
    }

    func testPictureEveryAdvancedScreen() throws {
        try onlyWhenAsked()
        try walk(advanced: true)
    }
}
#endif
