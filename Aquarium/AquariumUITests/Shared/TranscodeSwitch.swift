//  Taking transcoding away from the app under test, and giving it back,
//  while it runs: the tests of "Transcode Not Available".
//
//  No account on the QA server is touched (every other test shares them).
//  The app is launched reading its server as one that won't transcode video
//  (`TestLaunch.noTranscoding`) and asking again every two seconds, not once
//  a minute (`TestLaunch.transcodeWatch`); `arrive()` and `leave()` then
//  change what that "server" answers, by a Darwin notification, and the app
//  finds out the way it would of a real one: the next time it asks.

#if !os(watchOS)
import XCTest

enum TranscodeSwitch {
    /// Launch arguments: no transcoding to begin with, asked about often.
    static let off = ["-\(TestLaunch.noTranscoding)", "YES", "-\(TestLaunch.transcodeWatch)", "2"]
    /// Launch arguments: transcoding there to begin with, asked about often.
    static let on = ["-\(TestLaunch.transcodeWatch)", "2"]

    /// The words, exactly.
    static let words = "Transcode Not Available"

    /// The server starts transcoding for the account.
    static func arrive() { post(TestLaunch.transcodingOnNote) }

    /// The server stops transcoding for the account.
    static func leave() { post(TestLaunch.transcodingOffNote) }

    private static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Keep a picture of the screen where `TNA_SHOTS` says (a folder on the
    /// Mac running the simulator), for a person to look at. Nothing when
    /// the variable isn't set, and never on a Mac: its screenshots are the
    /// whole desktop.
    static func keep(_ name: String) {
        #if !os(macOS)
        guard let folder = ProcessInfo.processInfo.environment["TNA_SHOTS"], !folder.isEmpty else { return }
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        #endif
    }
}
#endif
