//  The audio sync walkthrough on the iPhone (Views/AudioSyncIntroView.swift,
//  plan in Core/AudioSyncIntro.swift): the five cards the first time
//  Settings › Audio › Measure Apple TV sync opens, each with its own
//  animation, the warning last, then the measuring page; not again on the
//  second open or after a relaunch; Back a card; leaving early keeps it due;
//  Skip to the warning, not past it; How it works bringing the cards back.
//
//  Test mode only shows the walkthrough when asked (`TestLaunch.syncIntro`),
//  so every other test goes straight to the measuring page.

#if os(iOS)
import XCTest

final class PhoneSyncIntroTests: PhoneSettingsDriverCase {
    private let cards: [(card: String, art: String)] = [
        ("why", "syncWhy"), ("setUp", "syncSetUp"), ("run", "syncRun"), ("result", "syncResult"), ("warning", "syncWarning"),
    ]
    private let asked = ["-\(TestLaunch.syncIntro)", "YES"]

    private func openMeasure(file: StaticString = #filePath, line: UInt = #line) {
        openSettings(page: "audio", file: file, line: line)
        tapMeasureLink(file: file, line: line)
    }

    private func tapMeasureLink(file: StaticString = #filePath, line: UInt = #line) {
        let link = any(TestID.Settings.audioMeasureSync)
        bring(link)
        settle(link)
        link.tapNow(15, file: file, line: line)
    }

    private func onCard(_ card: String, art: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(TestID.SyncIntro.card(card)).waitForExistence(timeout: 15),
                      "the walkthrough isn't on its \(card) card", file: file, line: line)
        XCTAssertEqual(any(TestID.SyncIntro.art(card)).value as? String, "\(art) still",
                       "the wrong animation on \(card)", file: file, line: line)
        XCTAssertTrue(any(TestID.SyncIntro.title).exists, "no title on \(card)", file: file, line: line)
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        any(id).tapNow(10, file: file, line: line)
    }

    // MARK: -

    func testTheFirstOpenWalksTheCardsThenTheMeasurePageAndNeverAgain() {
        launch(arguments: asked)
        openMeasure()
        app.element(TestID.SyncIntro.root).waitToExist(15)
        XCTAssertFalse(any(TestID.Player.syncMeasure).exists, "the measuring page is up under the walkthrough")
        for (i, step) in cards.enumerated() {
            onCard(step.card, art: step.art)
            attachScreenshot("phone sync intro \(i + 1) \(step.card)")
            if i < cards.count - 1 { tap(TestID.SyncIntro.next) }
        }
        // The last card: the warning, and no way round it.
        let warning = any(TestID.SyncIntro.warning)
        XCTAssertTrue(warning.exists, "no warning on the last card")
        XCTAssertTrue(warning.label.localizedCaseInsensitiveContains("beep"), warning.label)
        XCTAssertTrue(warning.label.localizedCaseInsensitiveContains("flash"), warning.label)
        XCTAssertFalse(any(TestID.SyncIntro.skip).exists, "Skip on the warning card")
        tap(TestID.SyncIntro.start)

        app.element(TestID.Player.syncMeasure).waitToExist(15)
        XCTAssertTrue(app.element(TestID.SyncIntro.root).waitToVanish(10))
        XCTAssertTrue(any(TestID.Player.syncMeasureStart).exists, "no Measure button")
        let howItWorks = any(TestID.SyncIntro.howItWorks)
        bring(howItWorks)
        XCTAssertTrue(howItWorks.exists, "no How it works on the measuring page")

        // The second time: straight to the page.
        goBack()
        app.element(TestID.Settings.pageRoot("audio")).waitToExist(15)
        tapMeasureLink()
        app.element(TestID.Player.syncMeasure).waitToExist(15)
        XCTAssertFalse(app.element(TestID.SyncIntro.root).exists, "the walkthrough came back on the second open")

        // Kept over a relaunch on this device.
        launch(reset: false, arguments: asked)
        openMeasure()
        app.element(TestID.Player.syncMeasure).waitToExist(15)
        XCTAssertFalse(app.element(TestID.SyncIntro.root).exists, "the walkthrough came back after a relaunch")
    }

    func testBackGoesACardAndLeavingEarlyKeepsItDue() {
        launch(arguments: asked)
        openMeasure()
        onCard("why", art: "syncWhy")
        XCTAssertFalse(any(TestID.SyncIntro.back).exists, "Back on the first card")
        tap(TestID.SyncIntro.next)
        onCard("setUp", art: "syncSetUp")
        tap(TestID.SyncIntro.back)
        onCard("why", art: "syncWhy")
        // Out through the navigation bar before the end: still due.
        goBack()
        app.element(TestID.Settings.pageRoot("audio")).waitToExist(15)
        tapMeasureLink()
        onCard("why", art: "syncWhy")
    }

    func testSkipGoesToTheWarningNotPastIt() {
        launch(arguments: asked)
        openMeasure()
        onCard("why", art: "syncWhy")
        tap(TestID.SyncIntro.skip)
        onCard("warning", art: "syncWarning")
        XCTAssertFalse(any(TestID.Player.syncMeasure).exists, "Skip went past the warning")
        tap(TestID.SyncIntro.back)
        onCard("result", art: "syncResult")
    }

    func testHowItWorksShowsTheCardsAgain() {
        // Not asked for: the page opens straight away, as in every other test.
        launch()
        openMeasure()
        app.element(TestID.Player.syncMeasure).waitToExist(15)
        XCTAssertFalse(app.element(TestID.SyncIntro.root).exists)
        let howItWorks = any(TestID.SyncIntro.howItWorks)
        bring(howItWorks)
        settle(howItWorks)
        howItWorks.tapNow(10)
        onCard("why", art: "syncWhy")
        tap(TestID.SyncIntro.skip)
        onCard("warning", art: "syncWarning")
        tap(TestID.SyncIntro.start)
        app.element(TestID.Player.syncMeasure).waitToExist(15)
    }
}
#endif
