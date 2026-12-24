//  Sharing begun and ended from a test: the player takes it that a SharePlay
//  session, a SyncPlay group or an AirPlay television is on, and holds its
//  quality (`PlayerModel+Sharing`; the app's end is `SharingTestHook`). A
//  simulator can have neither a FaceTime call nor a television. A real
//  SyncPlay group it can have: see the platforms' SyncPlay tests.

#if !os(watchOS)
import XCTest

enum SharingSwitch {
    enum Kind: String {
        case sharePlay = "shareplay", syncPlay = "syncplay", airPlay = "airplay"

        /// What the greyed-out Auto row says.
        var reason: String {
            switch self {
            case .sharePlay: "Not during SharePlay"
            case .syncPlay: "Not during SyncPlay"
            case .airPlay: "Not during AirPlay"
            }
        }
    }

    /// Launch arguments: shared from the start.
    static func on(_ kind: Kind) -> [String] { ["-\(TestLaunch.sharing)", kind.rawValue] }
    static func begin(_ kind: Kind) { post(TestLaunch.sharingNote(kind.rawValue)) }
    static func end() { post(TestLaunch.sharingNote("off")) }

    private static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }
}
#endif
