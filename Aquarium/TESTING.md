# Testing the Apple app

Everything here runs headlessly from `Aquarium/` (the folder with
`Aquarium.xcodeproj`). The Linux app has its own tests; see `Linux/CLAUDE.md`.

## Quick start

```
Tools/run-tests.sh unit      # logic tests: iPhone sim, Apple TV sim, Mac, watch sim
Tools/run-tests.sh iphone    # UI tests: SE, 17, 18 Pro Max, Duo (if its runtime exists)
Tools/run-tests.sh ipad      # UI tests: iPad Air 11-inch
Tools/run-tests.sh mac       # UI tests on this Mac (quit Aquarium first)
Tools/run-tests.sh tv        # UI tests: Apple TV 4K
Tools/run-tests.sh watch     # UI tests: Apple Watch Series 12 46 mm
Tools/run-tests.sh all
Tools/run-tests.sh iphone --device duo --only AquariumUITests/PhoneSmokeTests
```

Results go to `TestResults/<timestamp>-<suite>/` (git-ignored): one `.xcresult`
and one `.log` per plan and device, and `summary.txt`. Read a result with
`xcrun xcresulttool get test-results summary --path <file>.xcresult`, or open it
in Xcode. Failure screenshots and the element tree are attached to every failed
test.

The script makes simulators of its own, named `Aquarium Test …` (created the
first time, booted when needed, never shut down). It never touches the other
simulators, which hold real sign-ins.

Before each UI suite it runs the QA folder's `suite-reset.py suite-<name>`, which
puts that suite's account back to its baseline (see `FIXTURES.md` in the QA
folder). `--no-reset` skips that.

## The test runner app

Double-click "Aquarium Tests.app" in the repository's top folder. It is built
there by `Tools/TestRunner/build-app.sh` (git-ignored, so a fresh checkout runs
the script once; `--open` opens it after, `--install` also copies it to
/Applications). The window is written for someone who does not read code: suites are named by
device, tests are called checks and shown as sentences (`testThemeSticks` reads
"Theme sticks"), and the Summary page says what to do next. All of that wording
(titles, descriptions, option help, quick picks, device names) lives in
`Tools/TestRunner/suites.json`: keep it plain when adding to it. Tick what to
test, press Start Testing, and checks appear one by one; each suite's page has
its choices, and "For the technically minded" narrows a run to some classes.
It runs `Tools/run-tests.sh` and the Linux app's commands, nothing of its own.

- **The report.** When a run ends it writes `TestResults/reports/<stamp>-report.md`
  and `.json`, and the same pair as `TestResults/latest-report.md` / `.json`:
  what ran on which commit, every failure with its message, the end of its log
  and its exported screenshot and element tree (`<run folder>/attachments/`),
  skips grouped by reason, and suites that never reached their tests with the
  compiler's errors. "Copy Report for Claude" puts the whole report on the
  clipboard.
- **The QA server.** The bottom of the sidebar shows whether the QA Jellyfin
  server answers, with Start, Stop and Open (its web page). Start and Stop load
  and unload the launch agents named in `suites.json` (`qaAgents`); the agents
  also start the server at every login. From a shell:
  `AquariumTestRunner --server start` or `--server stop`.
- **What it lists** comes from `Tools/TestRunner/suites.json` (suites, their
  commands and options) and from scanning each suite's `sources` folders for
  test classes, so new tests appear after Reload with no change to the app.
  Only `Tools/TestRunner/Sources/` needs a rebuild.
- **Switching a suite off.** An `"off": "why, in a sentence"` on a suite in
  `suites.json` keeps it in the list, greyed out, unable to be ticked or run
  (by the buttons, the quick picks or `--run`), with the sentence on its page.
  Delete the line to switch it back on. (The Mac screen tests were off this
  way from 2026-11-15 to 2026-12-17 while desktop widgets got in their way;
  keep "Show widgets on Desktop" off on the test Mac.)
- **The walk-through.** Five pages on what the window does, shown the first
  time it opens and again from the ? button or the Help menu
  (`Sources/Intro.swift`). The Start Testing button also starts the QA server
  when it is off. `--intro 2 --snapshot file.png` saves a picture of a page.
- **Without the window:** `"../Aquarium Tests.app/Contents/MacOS/AquariumTestRunner" --run unit,ipad`
  (or `--run all`) runs those suites, writes the same report, prints its path
  and exits 0 only if everything passed.
- The Linux suites need Node 20+ (`npm install` in `Linux/`) and Cargo; the app
  says so when they are missing.

## Coverage

Xcode records which lines ran in every `.xcresult`. `Tools/run-tests.sh` ends
by running `Tools/coverage-report.py` on its results folder, which writes
`coverage.md` and `coverage.json` there and adds two lines of totals to
`summary.txt`. The runner app does the same across every suite of a run and
puts the result at the end of its report and in `TestResults/latest-coverage.md`
/ `.json` (the JSON lists every file and every function no test ran).

- A function counts as reached when any run reached it, on any device, by a
  unit test or a UI test. So the figure for a whole run (`all`) is the one
  that means something; a unit-only run shows views as untested.
- Only the app's code is counted: not the test bundles, MPVKit, the identifier
  catalogue or the test and debug hooks.
- By hand, over any folders: `Tools/coverage-report.py --out /tmp/cov TestResults/<run> TestResults/<other run>`.

## What there is

| Target | Kind | Runs on | Folder (synchronized: new files need no project edit) |
|---|---|---|---|
| `AquariumTests` | unit, hosted by Aquarium.app | iOS, tvOS, macOS | `AquariumTests/` |
| `AquariumUITests` | UI | iOS (iPhone and iPad), tvOS, macOS | `AquariumUITests/{Shared,iPhone,iPad,Mac,TV}` |
| `AquariumWatchTests` | unit, hosted by AquariumWatch.app | watchOS | `WatchTests/` |
| `AquariumWatchUITests` | UI | watchOS | `WatchUITests/` (+ `AquariumUITests/Shared`) |

The identifier catalogue `Shared/TestIDs/` is compiled into the app, the watch
app and both UI-test bundles.

| Scheme | Test plans (`TestPlans/`) |
|---|---|
| `Aquarium` | `Unit` (default), `iPhone`, `iPad`, `Mac`, `TV` |
| `AquariumWatch` | `Watch` (default), `WatchUnit` |

The four UI plans run the same `AquariumUITests` bundle; each sets
`AQUARIUM_SUITE` (which server account to use). iPhone and iPad tests are told
apart at run time (their base classes skip on the other idiom); Mac and TV
tests are compiled only for their platform.

### Commands without the script

```
xcodebuild test -scheme Aquarium -testPlan Unit   -destination 'id=<iPhone sim>' CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
xcodebuild test -scheme Aquarium -testPlan iPhone -destination 'id=<iPhone sim>' CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
xcodebuild test -scheme Aquarium -testPlan iPad   -destination 'id=<iPad sim>'   CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
xcodebuild test -scheme Aquarium -testPlan TV     -destination 'id=<Apple TV sim>' CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
xcodebuild test -scheme Aquarium -testPlan Mac    -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO ENABLE_HARDENED_RUNTIME=NO
xcodebuild test -scheme AquariumWatch -testPlan Watch     -destination 'id=<watch sim>' CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
xcodebuild test -scheme AquariumWatch -testPlan WatchUnit -destination 'id=<watch sim>' CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
```

Add `-only-testing:AquariumUITests/PadSmokeTests` (or `/Class/testMethod`) to
narrow a run, and `-resultBundlePath <dir>.xcresult` to keep the result.
Environment for the test runner goes on the command line with the
`TEST_RUNNER_` prefix: `TEST_RUNNER_AQUARIUM_SUITE=spare1`.

## Test mode (the app's side)

A **Debug** build launched with `-AquariumUITest YES` (or `AQUARIUM_UITEST=1`)
runs in test mode. Release builds have none of it; a normal launch of a debug
build is unchanged. Names live in `Shared/TestIDs/TestLaunch.swift`; the app's
side is `Aquarium/Core/TestMode.swift` and `Watch/WatchTestMode.swift`.

| Switch | Effect |
|---|---|
| `-AquariumUITest YES` | test mode: state kept apart (below), `.testAnchor` elements exist |
| `-AquariumTestReset YES` | start clean: test defaults, test tokens and test folders emptied first |
| env `AQUARIUM_TEST_SERVER`, `AQUARIUM_TEST_USER`, `AQUARIUM_TEST_PASSWORD` | sign in at launch through the app's own `login` (watch: `AuthenticateByName` + the phone's install path), skipped if that user is already signed in |
| `-AquariumTestEngine automatic\|apple\|mpv` | the player engine preference (the policy still pins iPad) |
| `-AquariumTestAnimations NO` | `UIView.setAnimationsEnabled(false)` (iOS, tvOS) |
| `-AquariumTestNoTranscoding YES` | the server is read as one that won't transcode video for the account (`TranscodeTestHook`, Core/TranscodeRights.swift); no QA account is changed |
| `-AquariumTestNoDownloads YES` | the server is read as one that won't let the account download (`TranscodeTestHook`, Core/TranscodeRights.swift): every Download choice says "Download Not Available"; no QA account is changed |
| `-AquariumTestWatchPaired YES` | the phone behaves as one with an Apple Watch that has the app (`WatchLink.isAvailable`), so Download to Apple Watch can be seen in a menu on a simulator with no watch; nothing is sent, there is still no watch |
| `-AquariumTestTranscodeWatch <seconds>` | how often an open screen asks the server what it will transcode (a minute otherwise) |
| Darwin notes `…uitest.transcoding.off` / `.on` (`TestLaunch.transcodingOffNote`, `transcodingOnNote`) | what that "server" answers from now on; the app finds out when it next asks. `TranscodeSwitch` in the UI tests posts them |
| `-AquariumTestSharing shareplay\|syncplay\|airplay` | the player holds its quality as it does while sharing (`SharingTestHook`, Player/PlayerModel+Sharing.swift): Auto greyed out, the rung kept; nothing is joined or sent |
| Darwin notes `…uitest.sharing.shareplay` / `.syncplay` / `.airplay` / `.off` (`TestLaunch.sharingNote`) | the same, begun or ended while the app runs. `SharingSwitch` in the UI tests posts them |

What test mode keeps apart, so a run never reads or wipes real data (this
matters on the Mac, where the debug build shares `~/Library/Containers/scottai.FellyJin`
with the copy in real use):

- `UserDefaults.standard` and `@AppStorage` answer from the suite
  `scottai.FellyJin.uitest` (preferences, saved accounts, the device id, so a
  test run is its own device on the server).
- Tokens are kept in that suite, never the keychain (no simulator keychain, no
  iCloud Keychain, no entitlement needed: ad-hoc and unsigned builds sign in).
- Application Support, Caches and Documents each get an `AquariumUITest`
  subfolder (`AppDirectory.url`).
- iCloud key-value sync is off, Spotlight is not written or wiped, and the
  background download sessions get `.uitest` names.

Not kept apart: the app group container (widget, Top Shelf, Live Activity
snapshots — written on iOS and tvOS only, which run on the test simulators), the
watch relay session on iOS, and Handoff activities.

`TestApp.launch()` passes `-AquariumUITest YES -AquariumTestReset YES
-AquariumTestAnimations NO` (and `-ApplePersistenceIgnoreState YES` on a Mac)
and this suite's credentials. `launch(reset: false)` relaunches keeping state;
`launch(signIn: false)` stops at the sign-in screen.

The unit plans launch the host app with `-AquariumUITest YES -AquariumTestReset
YES` too, so unit tests that touch `Preferences` or `Keychain` are isolated.

Other debug hooks still work alongside: `Core/DebugLinkHook.swift` (iPhone/iPad:
`defaults write` + `notifyutil`), `Player/TV/RemoteDebugHook.swift` (Apple TV).
In test mode `defaults write scottai.FellyJin …` writes the real domain, not the
test suite: write to `scottai.FellyJin.uitest` instead.

## Accessibility identifiers

One catalogue, `Shared/TestIDs/`: `TestID.swift` (the rule), one file per area
(`TestID+Shell.swift`, `+Browse`, `+Music`, `+Player`, `+Settings`, `+Watch`).
A view never writes an identifier as a literal; it names one from there, and
tests use the same constant.

- Name: `<area>.<screen or part>.<element>[.<key>]`, lowerCamelCase segments:
  `player.pill.audio`, `home.row.nextUp`, `item.card.<jellyfin id>`.
- A screen's own anchor is `<area>.root` or `<area>.<screen>.root`.
- One of many takes a stable key last: a Jellyfin id or an enum raw value,
  never a visible title (`TestID.key(_:)` only when text is all there is).
- Controls: `.accessibilityIdentifier(TestID.X.y)` on the control itself
  (before `.tag` in a Picker). Changes nothing VoiceOver reads.
- Screens and regions: `.testAnchor(TestID.X.y)`. Never
  `.accessibilityIdentifier` on a stack or scroll view: SwiftUI hands it down
  to every child. An anchor is an extra invisible element behind the view, so
  it exists only in test mode. Find anchors with `app.element(id)` (type `.other`).

Known gaps (find these by label or by position instead): the AirPlay route list
(system UI), the Mac Live TV filter field (`.searchable`), Tab Bar settings drag
handles, the scrub preview thumbnail (inside an element that ignores its
children), and possibly Mac menu-bar items and NSAlert buttons, if SwiftUI does
not hand their identifiers to AppKit (not yet checked).

## Who owns what

Five platform agents work in parallel worktrees. Each adds files only in its
own folders; nobody needs to edit `project.pbxproj`.

| Owner | UI tests | Unit tests | Base classes |
|---|---|---|---|
| iPhone (all sizes, incl. Duo) | `AquariumUITests/iPhone/` | `AquariumTests/iPhone/` | `PhoneUITestCase`, `PhoneUnitTestCase` |
| iPad | `AquariumUITests/iPad/` | `AquariumTests/iPad/` | `PadUITestCase`, `PadUnitTestCase` |
| Mac | `AquariumUITests/Mac/` | `AquariumTests/Mac/` | `MacUITestCase`, `MacUnitTestCase` |
| Apple TV | `AquariumUITests/TV/` | `AquariumTests/TV/` | `TVUITestCase`, `TVUnitTestCase` |
| Watch | `WatchUITests/` | `WatchTests/` | `WatchUITestCase` |
| shared (change with care, tell the others) | `AquariumUITests/Shared/` | `AquariumTests/Shared/` | `AquariumUITestCase` |

- Wrap every file in a platform folder in its `#if os(...)` (iPhone and iPad:
  `#if os(iOS)`), as the base class files are: the bundles build for every
  platform they support.
- Name test classes with the platform in front (`PhoneDetailTests`,
  `PadSidebarTests`) so names never collide across folders.
- A new identifier goes in the catalogue file for its area. Two agents adding
  names to the same `TestID+*.swift` is a normal merge (append within the
  enum); a view file that still lacks an identifier is a small edit, kept to
  `.accessibilityIdentifier`/`.testAnchor` lines only.
- App changes from a platform agent: identifiers and test hooks only.

## Writing a UI test

```swift
#if os(iOS)
import XCTest

final class PhoneResumeTests: PhoneUITestCase {
    func testContinueWatchingShows() throws {
        let fx = try Fixtures.require()
        let api = try JellyfinAPI.signIn()               // the suite's account, its own device
        let film = try fx.item("film.long_direct")        // a key from fixtures.json
        try api.setResume(film.id, seconds: 300)
        launch()                                          // clean, signed in, Home
        app.element(TestID.Home.root).waitToExist(60)
        app.scroll(to: app.element(TestID.Home.shelf(TestID.Home.rowResume)))
        attachScreenshot("continue watching")
    }
}
#endif
```

Helpers in `AquariumUITests/Shared/`:

- `AquariumUITestCase`: skips when the QA server is down or the suite has no
  account; `continueAfterFailure = false`; screenshot + element tree on every
  failure; `launch(...)`, `attachScreenshot(_:)`; terminates the app after each test.
- `TestApp`: the launch arguments above.
- `QA`: server address, suite name, `QA.account()` / `account(named:)`
  (passwords from the QA folder's `suite-accounts.txt` at run time; never in the
  repo), `isReachable()`.
- `Fixtures`: `fixtures.json` (env `AQUARIUM_FIXTURES`, default the QA folder);
  `Fixtures.require()` skips when absent; `item(key)`, `libraryId(name)`.
- `JellyfinAPI`: synchronous REST as the suite user, from its own device id:
  `markPlayed/markUnplayed`, `setFavorite`, `setResume(seconds:)`,
  `resetItem`, `userData(id)`, `sessions()`, `waitForPlayback(of:)`.
- `Elements`: `app.element(id)`, `button(id)`, `elements(prefix:)`,
  `waitToExist`, `waitToVanish`, `tapWhenReady`, `app.scroll(to:)` (iOS, watchOS).
- `AdminTarget`: a stand-in session for the server dashboard's controls,
  signed in as suite-admin from its own device with a websocket, so
  messages and Pause/Stop reach it; `messages`, `playCommands`,
  `waitFor(message:)`, `customName()`.
- `AdminTestUser`: throwaway users for the Users tests (phase 3), named
  `aqtest-ui-<suite>-<time>`; `sweep` clears this suite's leftovers more than
  ten minutes old, `delete(named:)` refuses any name without the prefix,
  `canSignIn` checks a password from a device id of its own.
- `AdminTestItems`: throwaway libraries and API keys for the phase 4 tests,
  named `aqtest-ui-<suite>-lib|librn|key-<time>`; libraries point at the QA
  folder's empty `aqtest-folders/one` and `two` (`folders` makes them if
  missing); `sweep` clears this suite's leftovers more than ten minutes old;
  `removeLibrary` and `revokeKeys` refuse any name without the prefix.
- `AdminTestConfig`: the server's configuration objects for the phase 5
  tests: `object`/`shown` read them; `Guard` copies the general, encoding,
  network and livetv objects before a test and in tearDown posts back any
  that differ (and fails the test); `restoreBranding` puts the branding
  object back as it was. `freshMessage` is an `aqtest-ui-<suite>-msg-<time>`
  sign-in message.
- `Remote` (tvOS): `press(_:times:)`, `select()`, `menu()`, `focused(in:)`,
  `focus(on:in:)`.

Environment for the runner (plans set `AQUARIUM_SUITE`; the rest default):
`AQUARIUM_SUITE`, `AQUARIUM_QA_DIR`, `AQUARIUM_QA_SERVER`, `AQUARIUM_FIXTURES`,
`AQUARIUM_QA_USER` + `AQUARIUM_QA_PASSWORD`. Suite accounts: `suite-iphone`,
`suite-ipad`, `suite-mac`, `suite-tv`, `suite-watch`, plus `suite-spare1/2`,
`suite-admin` (the one administrator, for the server dashboard tests; shared
by every platform; the phase 2 action tests act only on their own stand-in
session and device, `AdminTarget`, and on harmless tasks, and never confirm
Restart or Shut Down; the phase 3 Users tests change only `aqtest-ui-` users
they make themselves; the phase 4 tests change only `aqtest-ui-` libraries and
keys they make themselves, and never install or uninstall a plugin; the
phase 5 tests only read the server's configuration, never confirm a
networking save or touch tuners and guides, and change only the branding
sign-in message, put back afterwards) and the `fx-*` accounts (limited, no transcode, no download, kid, language,
disabled…) in `suite-accounts.txt`.

## Requests (Seerr) and the stand-in server

The Requests features talk to a Seerr server, and the QA folder has none: this
Mac has no Node or Docker to run the real one. `Tools/seerr-mock.py` stands in.
It answers the parts of Seerr's API the app uses, in the shapes Seerr 3.5.0's
source gives them, and signs users in the way Seerr does, by Jellyfin Quick
Connect against the QA Jellyfin server; what is "in the library" is read from
that server. It is not Seerr: a pass here says the app does what Seerr's source
says to do, and a real Seerr is still a check for `MANUAL.md`.

- `Tools/run-tests.sh` starts it (127.0.0.1:8197) before a UI suite when it
  isn't answering and leaves it running; it resets it with each suite's account.
  By hand: `python3 -I Tools/seerr-mock.py` (`--csrf` turns on Seerr's CSRF
  protection).
- UI tests: `try SeerrQA.require()` in `setUp` (skips when it isn't answering,
  and forgets earlier requests), then `launch(environment: SeerrQA.environment)`
  so the app connects at launch through its own Quick Connect exchange
  (`TestLaunch.seerrEnv`). `SeerrQA.requests()`, `request(as:type:tmdbId:)`,
  `approve(_:)`, `expireSessions()`, `libraryId(_:tmdbId:)` read and steer it.
- Unit tests: `SeerrFixture.install()` and `SeerrStub` in
  `AquariumTests/Shared/SeerrClientTests.swift` answer for a made-up Seerr host
  with headers (the sign-in is one `Set-Cookie`), beside `StubURLProtocol` for
  the Jellyfin half of the exchange.
- Its titles: the QA library's films and shows (real TMDB ids, so Sherlock is
  partly there: 2 of 4 seasons), and a few the library lacks (The Matrix 603,
  Inception 27205, Breaking Bad 1396…). Benedict Cumberbatch (71580) has one
  credit that isn't in the library.

## Writing a unit test

`@testable import Aquarium` (or `AquariumWatch` in `WatchTests/`). For code
that talks to the server, `AquariumTests/Shared/Support`:

```swift
@MainActor
final class PhoneSomethingTests: PhoneUnitTestCase {
    override func setUp() async throws { ClientStub.install() }
    override func tearDown() async throws { ClientStub.remove() }

    func testSomething() async throws {
        StubURLProtocol.stub("/Users/\(ClientStub.userId)/Items", json: #"{"Items":[],"TotalRecordCount":0}"#)
        // call JellyfinClient.shared ...
        XCTAssertEqual(StubURLProtocol.requests.last?.url?.path, "...")
    }
}
```

`StubURLProtocol` matches by path (or `"METHOD path"`), records every request
with its body, answers 404 to anything not stubbed, and can fail with a
`URLError`. The seam is `JellyfinClient.testProtocolClasses` +
`resetConnections()` (DEBUG only); on the watch,
`JellyfinClient.shared.useTestProtocols([StubURLProtocol.self])`.
`StubURLProtocol.swift` is also compiled into `AquariumWatchTests` by a project
exception; anything else watch tests need goes in `WatchTests/`.

The single requests made outside the client (a repair fetch, a Top Shelf
poster, a download's artwork, the SharePlay poster, the watch's covers) go
through `NetworkPrivacy.session`, which keeps nothing in the system's cache.
Its seam is `NetworkPrivacy.testAnswer(through: [StubURLProtocol.self])`, and
`nil` to undo. `URLProtocol.registerClass` no longer reaches any of them: it
only reaches `URLSession.shared`, which the app has stopped using so that no
request is written to disk (`Core/NetworkPrivacy.swift`, 2026-12-23). New code
that talks to a server uses the client or that session, never
`URLSession.shared`.

Two simulator traps met that day. A watch session with no cache sends every
request past its protocol classes to the network on the watchOS 27 simulator,
so a stubbed watch session keeps the (empty) shared cache. And stopping a
`unit` run part-way leaves the test host apps running on the phone simulator;
if the watch app is then reinstalled, the two link up, the watch is answered
"signed out" mid-test and
`WatchClientTests.testATransportFailureIsOfflineAndAnAnswerIsBackOnline` fails
with `notConfigured`. `xcrun simctl uninstall <test watch> scottai.FellyJin.watchkitapp`
and a restart of that simulator before the next run put it right.

More support in `AquariumTests/Shared` for code the path stub does not fit:

- `MusicTestSupport.swift`: `MusicServer` and `MusicLibraryStub` answer by
  query (every music list is `/Items`); `MusicOnDevice` makes finished
  download records backed by a WAV of silence
  (`DownloadManager.installForTesting`, DEBUG only).
- `CoreTestSupport.swift`: `LoopbackServer`, a real listener on 127.0.0.1 for
  code that builds its own `URLSession` (`StreamResolver`, `StreamDiagnosis`,
  `IPTVSource`, `ArtworkProbe`, `ImageLoader`); `RoutedStub`, a `URLProtocol`
  for `JellyfinClient` that answers from a closure and has an `unreachable`
  switch; `CoreAccount`, a fresh user id per test with `goOffline`/`goOnline`;
  `CoreLibrary`, fill and wipe for the library copy.
- `Support/DownloadHarness.swift`: `DownloadTestCase`. Signed out, the pump is
  inert; a test `adopt`s and `finish`es transfers by hand and `run`s against
  the stub. Seams in `Downloads.swift` (DEBUG only): `seedForTests`,
  `setRouteForTests`, `sweepForTests`. No test starts a transfer on the real
  background sessions.
  `DownloadVersionTests` makes its own titles with several versions; the UI
  tests use the fixture `film.versions` (FX Versions, three files). The QA
  server has no episodes with several, so the rule for a batch is unit tested
  only.

Music and download tests are wrapped in `#if !os(tvOS)`: the Apple TV has
neither.

## Known traps

- **The hosting app is live during unit tests.** Once `ClientStub` signs in, the
  app draws its shell and makes its own requests (Home's `/Items`, the probe,
  libraries, `OfflineProgress.sync`). So never assert on "the last request" or
  on a path having had none: pick the request by its query. Any answered
  request puts the client back online, so an offline test must fail every
  request (`RoutedStub.unreachable`, `MusicServer.setOffline`). Stub
  `/System/Info/Public` or the probe fails and the client goes offline about
  2 s later. `AppModel.shared.libraries` holds whatever `/UserViews` an earlier
  test stubbed.
- **Download sweeps.** `DownloadManager` sweeps 8 s after launch and every
  minute, and requeues a seeded `.downloading` or `.queued` record with nothing
  running for it.
- **`AVURLAsset.isPlayable`** answers yes for any `.movpkg` path on the
  simulator, even junk or nothing.
- **An `NSException` in a main-actor Task** aborts the test process with "freed
  pointer was not the last allocation", not a failure. `try XCTUnwrap(await …)`
  does not compile.

- **Never `pkill`/`killall Aquarium`.** It kills every simulator's copy and the
  Mac's. Use `xcrun simctl terminate <udid> scottai.FellyJin`.
- **The Mac app in real use.** The debug build has the same bundle id: launching
  it for a test quits a running Aquarium. `MacUITestCase` skips and the script
  refuses while one is running. Test mode keeps the data apart either way.
- **Mac signing.** The team's Mac provisioning profile doesn't list this Mac
  ("doesn't include the currently selected device"), and the app's iCloud and
  SharePlay entitlements need a profile. So Mac test runs (unit and UI) are
  ad-hoc signed with no entitlements and no sandbox (the flags above, `MAC_SIGN`
  in the script). Unsandboxed, test mode's state is
  `~/Library/Preferences/scottai.FellyJin.uitest.plist` and
  `~/Library/{Application Support,Caches}/AquariumUITest`; the real app's
  container is never opened. Mac unit tests pass this way. They also have an
  app id of their own, `scottai.FellyJin.testbuild` (`AQUARIUM_TEST_ID_SUFFIX`,
  empty in every other build): under the real id macOS refused their background
  downloads whenever a TestFlight copy was installed (2026-12-17).
- **Mac UI testing needs Automation Mode.** Without it the runner stops with
  "Timed out while enabling automation mode". On 2026-11-13 the Mac's owner ran
  `sudo automationmodetool enable-automationmode-without-authentication`, so
  `/var/db/com.apple.dt.automationmode/no-auth-required` exists and runs need no
  approval. That is a security setting: the person, not an agent, changes it.
  The script refuses the Mac suite while the real app
  (`Aquarium.app/Contents/MacOS/Aquarium`) is running; simulator copies don't count.
- **QA folder in the Mac runner.** The Mac UI runner is sandboxed, so its home
  isn't yours; the script passes `TEST_RUNNER_AQUARIUM_QA_DIR`. Without it every
  Mac UI test skips. Pass it yourself when calling xcodebuild directly.
- **No recordings, no diagnostics.** UI plans set `uiTestingScreenshotsLifetime`
  to `keepNever` (otherwise each test is screen-recorded and fetching it costs
  ~2 min per test), and the script passes `-collect-test-diagnostics never`
  (otherwise a failure costs up to 10 min of `simctl diagnose`).
- **Watch pair.** The watch suites use their own pair, "Aquarium Test Watch B" +
  "Aquarium Test iPhone B". Never run phone unit tests on the watch's phone:
  that installs Aquarium there, and its signed-out context signs the watch out;
  only unpairing and erasing both clears it.
- **Sessions.** Jellyfin 12.2 returns nothing for `/Sessions?ControllableByUserId`
  for Aquarium; read `/Sessions` and pick the app's session yourself. Sessions
  left by earlier tests stay "playing", so match by session id or position.
- **Notes files.** Each platform folder's COVERAGE.md and MANUAL.md are excluded
  from the UI-test target in project.pbxproj; a new notes file in a test folder
  needs the same exception, or the build fails with "Multiple commands produce".
- **Signing on simulators.** A build with `CODE_SIGNING_ALLOWED=NO` installed on
  a simulator that has a real sign-in wipes that sign-in (keychain access goes
  with the entitlements). The script only uses its own simulators, and test mode
  needs no keychain, but don't install test builds on the other simulators.
- **Shared DerivedData.** Each checkout/worktree builds into its own DerivedData
  folder; two builds in the *same* checkout at once contend. Run one xcodebuild
  per worktree at a time.
- **iPad engine.** mpv can't be forced on iPad (the preference is pinned).
- **Watch.** `transferFile` never reaches the watch app in a simulator; the
  watch signs itself in in test mode instead of waiting for the phone.
- **Short titles.** The QA server marks anything under 5 minutes Played with
  position 0 on stop: test resume on long titles (fixtures `film.long_*`).
- **Throttle proxy.** Port 8098 can hang below ~2.6 Mbps and look like "Server
  offline"; tests use 8196 unless a test sets `AQUARIUM_QA_SERVER`.
- **Switch proxy.** The iPhone download-queue, on-device music and offline
  tests (`PhoneProxyTestCase`), the loading-width tests
  (`PhoneLoadingWidthTests`, `PadLoadingWidthTests`), the iPad's `PadDownloadLineTests` and the
  Mac's `MacDownloadLineUITests` sign the app in through
  `Tools/qa-switch-proxy.py` (8177, switched by GETs on 8178: cut, slow,
  refuse; `SwitchProxy` in `AquariumUITests/Shared`), which `run-tests.sh`
  starts and stops for `iphone`, `ipad` and `mac`; run by hand without it
  they skip. There is one proxy for the whole Mac, so don't run two of those
  suites at once. The QA server and its 8098 proxy are never touched.
- **Anchors.** `.testAnchor` elements only exist in test mode, and a view inside
  an element with `.accessibilityElement(children: .ignore)` or `.combine`
  hides its anchors; tag the outer element.
- **Duo.** The Duo simulator needs the iOS 27.1 (Duo) runtime; if it is missing
  the script reports the Duo as skipped. Hinge poses are driven by Device Hub,
  not by XCUITest.
- **A real phone.** The suites above are for simulators. `Tools/PhoneHelper`
  drives the build already installed on a phone, with its real account; see its
  README.
