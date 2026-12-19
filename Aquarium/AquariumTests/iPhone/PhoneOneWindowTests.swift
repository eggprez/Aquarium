//  One window only. Two windows share one player, and backing out of the
//  player in one closed it in both (a Duo, 2026-12-19). A second window is
//  really asked for here, as iPadOS and an iPhone Duo do.

#if os(iOS)
import UIKit
import XCTest
@testable import Aquarium

@MainActor
final class PhoneOneWindowTests: XCTestCase {
    private var windows: [UIScene] {
        UIApplication.shared.connectedScenes.filter { $0.session.role == .windowApplication }
    }

    /// Whether a window holds the page that stands in for the app.
    private func saysOpenElsewhere(_ scene: UIScene) -> Bool {
        func holds(_ view: UIView) -> Bool { view is WindowSessionReader.Probe || view.subviews.contains(where: holds) }
        return (scene as? UIWindowScene)?.windows.contains(where: holds) ?? false
    }

    func testWhichWindowIsKept() {
        XCTAssertEqual(OneWindow.kept(current: nil, connecting: "a", open: ["a"]), "a")
        XCTAssertEqual(OneWindow.kept(current: "a", connecting: "b", open: ["a", "b"]), "a")
        XCTAssertEqual(OneWindow.kept(current: "a", connecting: "b", open: ["b"]), "b", "the first one has gone")
    }

    func testASecondWindowIsSentAwayAndTheFirstStays() async throws {
        // Not on a Duo: it will not close a window, so each run left one more
        // behind, and the UI tests then met the system's window switcher
        // (2026-12-19). Passed there by hand that day; see MANUAL.md.
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "leaves a window behind on an iPhone Duo")
        try XCTSkipUnless(UIApplication.shared.supportsMultipleScenes, "this device has one window per app")
        let first = try XCTUnwrap(windows.first)
        XCTAssertEqual(windows.count, 1)

        var connected = 0
        let token = NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { connected += 1 }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        var refused: Error?
        UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(role: .windowApplication)) { refused = $0 }

        let asked = Date()
        while connected == 0, refused == nil, Date().timeIntervalSince(asked) < 10 { try await Task.sleep(for: .milliseconds(50)) }
        try XCTSkipIf(connected == 0, "the system opened no second window: \(String(describing: refused))")
        let extra = try XCTUnwrap(windows.first { $0 !== first })
        XCTAssertEqual(OneWindow.shared.keptId, first.session.persistentIdentifier, "the app stays in the first window, and the other is drawn nothing")
        XCTAssertNotEqual(OneWindow.shared.keptId, extra.session.persistentIdentifier)
        let opened = Date()
        while windows.count > 1, Date().timeIntervalSince(opened) < 8 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(OneWindow.shared.keptId, first.session.persistentIdentifier)
        XCTAssertTrue(windows.contains { $0 === first }, "the window that was there first is the one kept")
        XCTAssertFalse(saysOpenElsewhere(first), "the app is still drawn in the first")
        XCTAssertEqual(windows.count, 1, "the second window was left open")
    }
}
#endif
