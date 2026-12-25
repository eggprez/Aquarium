//  Downloads on the Mac over a bad line: what the row says while a transfer
//  is slow, a download that goes on after the server has been away, and a
//  downloaded film deleted while it plays. The Mac is where a person can do
//  that last one: its player is a window beside the Downloads page.
//
//  Through the switch proxy (Shared/SwitchProxy.swift), which
//  `Tools/run-tests.sh mac` starts; without it these skip.

#if os(macOS)
import XCTest

final class MacDownloadLineUITests: MacUITestCase {
    private func fixtures() throws -> Fixtures { try Fixtures.require() }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try requireSwitchProxy()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        SwitchProxy.reset()
        try super.tearDownWithError()
    }

    /// Signed in through the proxy, the film asked for, Downloads showing.
    private func download(_ film: Fixtures.Item, choosing quality: String, held: Bool = false) {
        launch(environment: [TestLaunch.serverEnv: SwitchProxy.server])
        app.element(TestID.Home.root).waitToExist(90)
        app.activate()
        openTitle(named: film.name, id: film.id)
        if held { holdUpTheStart() }
        clickCentre(app.element(TestID.Detail.download))
        chooseInOpenMenu(typing: quality)
        showDownloads()
    }

    private func showDownloads() {
        app.typeKey("j", modifierFlags: [.command, .option])
        app.element(TestID.Downloads.root).waitToExist(20)
    }

    func testADownloadSaysHowItIsGoingAndGoesOnAfterTheLineIsCut() throws {
        let film = try fixtures().item("film.h264_hi10_mkv")
        download(film, choosing: "480p", held: true)
        slowThenCutDownload(film.id) { showDownloads() }
    }

    /// The player closes, the film goes, and no error is left behind.
    func testDeletingTheFilmThatIsPlayingClosesThePlayer() throws {
        let film = try fixtures().item("film.long_direct")
        download(film, choosing: "Original quality")
        let card = app.element(TestID.Downloads.filmCard(film.id))
        XCTAssertTrue(card.waitForExistence(timeout: 180), "the download finished")
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).rightClick()
        menuChoice(TestID.Downloads.filmCardPlay(film.id), title: "Play").click()
        playerWindow.waitToExist(45)

        mainWindow.click()
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).rightClick()
        menuChoice(TestID.Downloads.filmCardDelete(film.id), title: "Delete…").click()
        app.sheets.buttons["Delete"].firstMatch.tapWhenReady()
        XCTAssertTrue(playerWindow.waitToVanish(20), "the player stayed up on a file that is gone")
        XCTAssertTrue(card.waitToVanish(20))
        XCTAssertFalse(app.element(TestID.Player.errorCard).exists)
    }
}
#endif
