//  One window only, on an iPad and an iPhone Duo.
//
//  The app model, the player and the navigation paths are single instances.
//  A second window drew the same app again over the same player: the film was
//  presented twice, and backing out of it in one window closed it in both
//  (a Duo, 2026-12-19). The window that was there first is kept. An iPad
//  closes any other. An iPhone Duo opens one but refuses to close it ("not
//  supported for this device idiom"), so there it stays, with a page saying
//  where the app is instead of the app (`OnlyInFirstWindow`).
//
//  Info.plist still says the app takes several scenes, which is what lets a
//  second window be opened at all: with it off "UIKit never creates more
//  than one scene", and CarPlay's screen is a scene. It isn't a window, and
//  is never counted here.

#if os(iOS)
import OSLog
import SwiftUI
import UIKit

@MainActor
@Observable
final class OneWindow {
    static let shared = OneWindow()

    nonisolated private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Aquarium", category: "window")

    /// The session of the window the app is in. Nil until one connects.
    private(set) var keptId: String?
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: UIScene.didDisconnectNotification, object: nil, queue: .main
        ) { note in
            let gone = note.object as? UIScene
            MainActor.assumeIsolated { OneWindow.shared.disconnected(gone) }
        }
    }

    private static var windows: [UIScene] {
        UIApplication.shared.connectedScenes.filter { $0.session.role == .windowApplication }
    }

    /// A window is connecting. The first is kept; another is closed, and the
    /// first brought forward in its place.
    func connecting(_ scene: UIScene) {
        let id = scene.session.persistentIdentifier
        let open = Self.windows.map(\.session.persistentIdentifier)
        keptId = Self.kept(current: keptId, connecting: id, open: open)
        guard keptId != id else { return }
        Self.log.notice("second window: closing it")
        close(scene.session)
    }

    /// Which window is the app's: the one that already was, while it is
    /// still open, else the one connecting.
    nonisolated static func kept(current: String?, connecting: String, open: [String]) -> String {
        guard let current, open.contains(current) else { return connecting }
        return current
    }

    /// The scene the app is in: the one to ask about size and orientation.
    var scene: UIWindowScene? {
        Self.windows.first { $0.session.persistentIdentifier == keptId } as? UIWindowScene
    }

    /// Asked to close at once, while it is connecting, and nothing else asked
    /// with it: with the first window brought forward in the same breath, an
    /// iPad silently left the second open behind it. An iPhone Duo refuses,
    /// and there the first is brought forward instead.
    private func close(_ session: UISceneSession) {
        UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { error in
            Self.log.notice("second window not closed; it says where the app is: \(error.localizedDescription, privacy: .public)")
            Task { @MainActor in OneWindow.shared.bringForward() }
        }
    }

    /// Show the window the app is in.
    func bringForward() {
        guard let scene else { return }
        UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(session: scene.session)) { error in
            Self.log.notice("first window not brought forward: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The app's window was closed. If another is still open, the app moves
    /// into it.
    private func disconnected(_ scene: UIScene?) {
        guard let scene, scene.session.persistentIdentifier == keptId else { return }
        keptId = Self.windows.first { $0 !== scene }?.session.persistentIdentifier
    }
}

/// Draws the app in its own window and nothing in any other, so a second
/// window never mounts the shell: no second player cover to close the first,
/// and no second run of the launch's work.
struct OnlyInFirstWindow<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var id: String?

    var body: some View {
        if let id, id == OneWindow.shared.keptId {
            content
        } else {
            ZStack {
                Theme.background.ignoresSafeArea()
                if id != nil { OpenElsewhere() }
            }
                .background { WindowSessionReader { if id != $0 { id = $0 } } }
        }
    }
}

/// What a second window says.
private struct OpenElsewhere: View {
    var body: some View {
        ContentUnavailableView {
            Label("Aquarium Is Already Open", systemImage: "macwindow.on.rectangle")
        } description: {
            Text("It works in one window at a time. You can close this one.")
        } actions: {
            Button("Show Aquarium") { OneWindow.shared.bringForward() }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// Which window a view is in. Told as the view is put into the window, ahead
/// of the first frame.
struct WindowSessionReader: UIViewRepresentable {
    let found: @MainActor (String) -> Void

    final class Probe: UIView {
        var found: (@MainActor (String) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let id = window?.windowScene?.session.persistentIdentifier { found?(id) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.found = found
        return view
    }

    func updateUIView(_ view: Probe, context: Context) { view.found = found }
}
#endif
