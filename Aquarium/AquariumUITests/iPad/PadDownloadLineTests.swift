//  Downloads on an iPad over a bad line: what the row says while a transfer
//  is slow, a download that goes on after the server has been away, and the
//  song that is playing taken off the device.
//
//  Through the switch proxy (Shared/SwitchProxy.swift), which
//  `Tools/run-tests.sh ipad` starts; without it these skip.

#if os(iOS)
import XCTest

final class PadDownloadLineTests: PadMusicMoreTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try requireSwitchProxy()
    }

    override func tearDownWithError() throws {
        // The app first, so nothing it had under way meets the server coming back.
        app?.terminate()
        SwitchProxy.reset()
        try super.tearDownWithError()
    }

    private func launchThroughProxy() {
        launch(environment: [TestLaunch.serverEnv: SwitchProxy.server])
        app.element(TestID.Home.root).waitToExist(90)
        revealSidebar()
    }

    func testADownloadSaysHowItIsGoingAndGoesOnAfterTheLineIsCut() throws {
        let film = try fx.item("film.h264_hi10_mkv")
        launchThroughProxy()
        openItem(film.id)
        let download = app.element(TestID.Detail.download)
        XCTAssertTrue(reveal(download))
        holdUpTheStart()
        download.padTap()
        app.button(TestID.Detail.downloadQuality(Self.convertedQuality)).padTap()
        let anyway = app.button(TestID.Downloads.spacePromptAnyway)
        if anyway.waitForExistence(timeout: 2) { anyway.padTap() }
        showSection("downloads")
        slowThenCutDownload(film.id) { showSection("downloads") }
    }

    /// The downloaded song that is playing, removed from its own menu: the
    /// music carries on from where it was, from the server.
    func testRemovingTheSongThatIsPlayingCarriesOnFromTheServer() throws {
        launchThroughProxy()
        let song = try XCTUnwrap(try fixtureAlbum("FX Long Tracks").tracks.first)
        try openAlbumPage(fixtureAlbum("FX Long Tracks").id)
        let more = app.button(TestID.Music.songMore(song.id))
        let mark = app.element(TestID.Music.downloadMark(song.id))
        XCTAssertTrue(reveal(more))
        more.padTap()
        tapMenuItem(TestID.Music.menuDownload, label: "Download")
        XCTAssertTrue(waitUntil(90, "the song to arrive") { mark.exists && mark.label == "Downloaded" })

        songRow(song.id).padTap()
        waitForCard(naming: song.name)
        let toggle = app.button(TestID.Sidebar.nowPlayingPlayPause)
        XCTAssertTrue(waitUntil(30, "playing") { toggle.label == "Pause" })
        let api = try api()
        func position() -> Double { api.padPlaying(song.id)?.positionSeconds ?? 0 }
        XCTAssertTrue(waitUntil(60, "the server to hear it play") { position() >= 5 })
        let before = position()

        more.padTap()
        tapMenuItem(TestID.Music.menuRemoveDownload, label: "Remove Download")
        XCTAssertTrue(mark.waitToVanish(20), "still marked after Remove Download")
        XCTAssertTrue(waitUntil(20, "still playing") { toggle.exists && toggle.label == "Pause" })
        XCTAssertTrue(waitUntil(60, "it to carry on") { position() >= before + 12 }, "at \(position()), from \(before)")
        XCTAssertEqual(toggle.label, "Pause")
        attachScreenshot("playing on after its download was removed")
    }
}
#endif
