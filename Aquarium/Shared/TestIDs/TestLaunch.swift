//  How a UI test launches the app, and what the app does differently then.
//
//  Compiled into the apps (iPhone, iPad, Mac, Apple TV, Watch) and into the
//  UI-test bundles, so the launcher and the app agree on every name.
//
//  Test mode exists only in a DEBUG build, and only when the launch says so
//  (`-AquariumUITest YES`, or `AQUARIUM_UITEST=1` in the environment). In any
//  other launch, and in every release build, nothing here changes anything:
//  `TestRuntime.isUITest` is false and every helper below returns what the
//  app would have used anyway.
//
//  In test mode the app keeps its own state apart from the real one, which
//  matters on the Mac, where the debug build shares a container with the
//  copy the developer actually uses:
//
//  - `UserDefaults.standard` is redirected to the suite `TestLaunch.defaultsSuite`
//    (preferences, saved sessions, the device id: a test run is its own device
//    on the server).
//  - Tokens are kept in that suite instead of the keychain (`TestKeychain`):
//    no simulator keychain, no iCloud Keychain, no entitlement needed.
//  - Application Support, Caches and Documents get an `AquariumUITest`
//    folder of their own (`AppDirectory`).
//  - iCloud key-value sync, Spotlight and background download sessions are
//    kept off the real ones (see Core/TestMode.swift).
//
//  Starting clean (`-AquariumTestReset YES`) only ever removes that suite and
//  those folders.

import Foundation

enum TestLaunch {
    /// The switch: launch argument `-AquariumUITest YES`.
    static let flag = "AquariumUITest"
    /// The same switch as an environment variable, "1".
    static let flagEnv = "AQUARIUM_UITEST"

    /// `-AquariumTestReset YES`: forget everything test mode kept last time
    /// (defaults suite, test tokens, test folders) before anything reads it.
    static let reset = "AquariumTestReset"

    /// Sign in at launch, without the sign-in screen. All three, or none.
    /// Environment variables, so a password never sits in a scheme or a
    /// launch argument list. Skipped when that user is already signed in
    /// (a relaunch within a test that did not reset).
    static let serverEnv = "AQUARIUM_TEST_SERVER"
    static let userEnv = "AQUARIUM_TEST_USER"
    static let passwordEnv = "AQUARIUM_TEST_PASSWORD"

    /// Environment: a Seerr server to connect once the launch sign-in is
    /// done, with the app's own Quick Connect exchange (`SeerrClient`), so a
    /// test starts with Requests set up. Skipped when already connected.
    static let seerrEnv = "AQUARIUM_TEST_SEERR"

    /// Environment, "Name:seconds,…": play a title and the SharePlay
    /// "start from whose progress?" question is asked as if those people
    /// were on the call (no FaceTime in a simulator). Debug builds only.
    static let sharePlayProgressEnv = "AQUARIUM_TEST_SHAREPLAY_PROGRESS"

    /// `-AquariumTestEngine automatic|apple|mpv`: the player engine
    /// preference, as Settings would set it (iPhone, iPad, Mac, Apple TV).
    /// The engine policy still has the last word where it pins one (iPad).
    static let engine = "AquariumTestEngine"

    /// `-AquariumSyncMeasureScript single|nocode`: Measure Apple TV sync
    /// on the phone plays back made-up timings instead of opening the camera
    /// (a simulator has none), so its pages can be driven. Debug builds only.
    static let syncMeasureScript = "AquariumSyncMeasureScript"

    /// `-AquariumTestDownloadFault "About 12 seconds missing at 14:03"`: every
    /// finished stream download is found to have this wrong with it, until it
    /// has been downloaded again (iPhone, iPad, Mac). No server can be asked
    /// for a broken one to order. Debug builds only.
    static let downloadFault = "AquariumTestDownloadFault"

    /// `-AquariumTestDownloadDamage "cut:2,drop:4,move:7,unlist:9"`: each
    /// finished stream download is damaged the moment it lands, before its
    /// check, the way a transfer can leave one — segment 2 (counted from 0)
    /// cut off half-way, 4 never saved, 7 holding another segment's stretch,
    /// 9 never saved nor listed; `header`, the header blanked, which no
    /// player opens. Once per download; a copy made again is left
    /// alone. So the stress tests break real downloads and the real server
    /// mends them. Debug builds only.
    static let downloadDamage = "AquariumTestDownloadDamage"

    /// Environment: an `aquarium://item/<id>` or `aquarium://play/<id>` link
    /// to open once the launch sign-in is done, through the app's own
    /// `AppModel.handle` (what a Top Shelf cell or a Siri request does). For
    /// the Apple TV, where `XCUIApplication.open` doesn't reach the app.
    static let linkEnv = "AQUARIUM_TEST_LINK"

    /// `-AquariumTestAnimations NO`: UIKit animations off (iOS, tvOS). On by
    /// default even in test mode; the launcher turns them off.
    static let animations = "AquariumTestAnimations"

    /// `-AquariumTestSplash YES`: play the launch splash (iPhone, iPad,
    /// Apple TV), which test mode otherwise skips. See Views/LaunchSplash.swift.
    static let splash = "AquariumTestSplash"
    /// `-AquariumTestIntro YES`: show the first-run intro after sign-in, which
    /// test mode otherwise never does. See Core/Intro.swift.
    static let intro = "AquariumTestIntro"
    /// `-AquariumTestSyncIntro YES`: show the audio sync walkthrough the
    /// first time Measure Apple TV sync opens on an iPhone or iPad, and the
    /// Apple TV's "Start on your iPhone" card the first time Audio sync
    /// opens, which test mode otherwise never does. See Core/AudioSyncIntro.swift.
    static let syncIntro = "AquariumTestSyncIntro"
    /// `-AquariumTestIntroReturning YES`: the intro treats the person as one
    /// who had the app before this build, not as new.
    static let introReturning = "AquariumTestIntroReturning"
    /// `-AquariumTestNoTranscoding YES`: the server is read as one that won't
    /// transcode video for this account. See Core/TranscodeRights.swift.
    static let noTranscoding = "AquariumTestNoTranscoding"
    /// `-AquariumTestNoDownloads YES`: the server is read as one that won't
    /// let the account download (`TranscodeTestHook`). No QA account is changed.
    static let noDownloads = "AquariumTestNoDownloads"
    /// `-AquariumTestWatchPaired YES`: the phone behaves as one with an Apple
    /// Watch that has the app, so what is offered only then (Download to
    /// Apple Watch) can be seen on a simulator with no watch. Nothing is
    /// sent anywhere: there is still no watch. See `WatchLink.isAvailable`.
    static let watchPaired = "AquariumTestWatchPaired"
    /// Darwin notifications a UI test posts to change that answer while the
    /// app runs: the server stops, or starts, transcoding video for the
    /// account. The app finds out when it next asks, as it would of a real
    /// server. See `TranscodeTestHook`.
    static let transcodingOffNote = "scottai.FellyJin.uitest.transcoding.off"
    static let transcodingOnNote = "scottai.FellyJin.uitest.transcoding.on"
    /// `-AquariumTestTranscodeWatch 2`: an open page asks the server what the
    /// account may transcode every this many seconds, not once a minute, so a
    /// test sees the page change without waiting a minute for it.
    static let transcodeWatch = "AquariumTestTranscodeWatch"
    /// `-AquariumTestIntroArt run` or `-AquariumTestIntroArt 3.5`: let the
    /// intro's animations run (test mode otherwise holds each at its still
    /// moment, so the app goes idle), or pin every one at that many seconds
    /// into its loop to capture a frame. Read in any debug launch. See
    /// Core/IntroAnimation.swift.
    static let introArt = "AquariumTestIntroArt"

    /// `-AquariumTestSplashHold 6`: the splash stays this many seconds longer
    /// before it goes, so a test sees it: XCUITest's launch only returns once
    /// the app is idle, after the 1.35 s splash has long gone.
    static let splashHold = "AquariumTestSplashHold"

    /// `-AquariumTestTVProfile B`: the app runs as a second Apple TV user,
    /// with preferences and tokens of its own and the household's in common.
    /// Left out, it is the first. A simulator has only one user, and tvOS
    /// relaunches the app on a change of user, so a test relaunches it too.
    static let tvProfile = "AquariumTestTVProfile"
    /// `-AquariumTestTVProfileOldBuild YES`: this launch is the first after an
    /// update from a build that didn't record whose account is whose. The
    /// second user's storage starts as a copy of the first's.
    static let tvProfileOldBuild = "AquariumTestTVProfileOldBuild"

    /// Where test mode keeps its preferences.
    static let defaultsSuite = "scottai.FellyJin.uitest"
    /// The folder test mode keeps its files in, inside each of Application
    /// Support, Caches and Documents.
    static let folder = "AquariumUITest"

    /// The launch argument `-name value`, read straight from the process
    /// rather than from defaults, so it can be read before the defaults
    /// are redirected.
    static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-" + name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func bool(_ name: String) -> Bool? {
        guard let raw = argument(name)?.lowercased() else { return nil }
        return ["yes", "true", "1"].contains(raw)
    }

    static func env(_ name: String) -> String? {
        guard let v = ProcessInfo.processInfo.environment[name], !v.isEmpty else { return nil }
        return v
    }
}

enum TestRuntime {
    /// A debug build, launched by a UI test. Read once.
    static let isUITest: Bool = {
        #if DEBUG
        return TestLaunch.bool(TestLaunch.flag) == true || TestLaunch.env(TestLaunch.flagEnv) == "1"
        #else
        return false
        #endif
    }()
}

/// Where the app keeps its files: the system's folder, or in test mode a
/// folder of test mode's own inside it.
enum AppDirectory {
    static func url(_ directory: FileManager.SearchPathDirectory) -> URL {
        let base = FileManager.default.urls(for: directory, in: .userDomainMask)[0]
        #if DEBUG
        if TestRuntime.isUITest {
            let own = base.appendingPathComponent(TestLaunch.folder, isDirectory: true)
            try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            return own
        }
        #endif
        return base
    }
}

#if DEBUG
import ObjectiveC

/// Test mode's preferences, and how the app is pointed at them.
enum TestDefaults {
    /// Kept alive for as long as the redirect stands.
    private static var suite: UserDefaults?
    #if os(tvOS)
    /// What every Apple TV user shares: the suite itself, whichever user the
    /// app is running as (`TestLaunch.tvProfile`).
    private(set) static var household = UserDefaults.standard
    #endif

    /// Make `UserDefaults.standard` (and `@AppStorage`, which reads it) answer
    /// with the test suite for the rest of the process. Called once, first
    /// thing, in test mode only. With `reset`, the suite is emptied first.
    static func redirect(reset: Bool) {
        guard suite == nil, var defaults = UserDefaults(suiteName: TestLaunch.defaultsSuite) else { return }
        if reset { defaults.removePersistentDomain(forName: TestLaunch.defaultsSuite) }
        #if os(tvOS)
        household = defaults
        let second = TestLaunch.defaultsSuite + ".B"
        if reset { defaults.removePersistentDomain(forName: second) }
        if TestLaunch.argument(TestLaunch.tvProfile) == "B", let own = UserDefaults(suiteName: second) {
            if TestLaunch.bool(TestLaunch.tvProfileOldBuild) == true {
                for (key, value) in defaults.persistentDomain(forName: TestLaunch.defaultsSuite) ?? [:]
                where !key.hasPrefix("uitest_household.") {
                    own.set(value, forKey: key)
                }
            }
            defaults = own
        }
        #endif
        suite = defaults
        guard let method = class_getClassMethod(UserDefaults.self, #selector(getter: UserDefaults.standard)) else { return }
        let redirected = defaults
        let block: @convention(block) (AnyObject) -> UserDefaults = { _ in redirected }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// The test folders, emptied. Only ever the `AquariumUITest` folders.
    static func removeFolders() {
        for directory: FileManager.SearchPathDirectory in [.applicationSupportDirectory, .cachesDirectory, .documentDirectory] {
            let base = FileManager.default.urls(for: directory, in: .userDomainMask)[0]
            try? FileManager.default.removeItem(at: base.appendingPathComponent(TestLaunch.folder, isDirectory: true))
        }
    }
}

/// Tokens in test mode: in the test suite, not the keychain.
enum TestKeychain {
    private static func key(_ account: String) -> String { "uitest_token.\(account)" }
    static func store(_ token: String, account: String) { UserDefaults.standard.set(token, forKey: key(account)) }
    static func token(account: String) -> String? { UserDefaults.standard.string(forKey: key(account)) }
    static func delete(account: String) { UserDefaults.standard.removeObject(forKey: key(account)) }
}
#endif
