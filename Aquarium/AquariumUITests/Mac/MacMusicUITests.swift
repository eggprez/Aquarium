//  Music and audiobooks on the Mac (2026-12-17): the iPad's Music and
//  Audiobooks sections in the sidebar, a mini player along the foot of the
//  page column, and Now Playing as a sheet over the window.

#if os(macOS)
import XCTest

final class MacMusicUITests: MacUITestCase {
    private struct Track { let id: String; let name: String }

    private func album(_ name: String) throws -> (id: String, tracks: [Track]) {
        let fx = try Fixtures.require()
        guard let all = fx.raw["fixtures"] as? [String: Any],
              let entry = all["music"] as? [String: Any],
              let albums = entry["albums"] as? [[String: Any]],
              let album = albums.first(where: { $0["name"] as? String == name }),
              let id = album["id"] as? String else { throw XCTSkip("no album \(name)") }
        let tracks = (album["tracks"] as? [[String: Any]] ?? []).compactMap { t -> Track? in
            guard let id = t["id"] as? String else { return nil }
            return Track(id: id, name: t["name"] as? String ?? "")
        }
        return (id, tracks)
    }

    private func openMusic() {
        launchToHome()
        openSection("music")
        app.element(TestID.Music.root).waitToExist(30)
    }

    private func openLibraryPage() {
        openMusic()
        let picker = app.radioGroups[TestID.Music.pagePicker]
        if picker.waitForExistence(timeout: 10) {
            picker.radioButtons["Library"].click()
        } else {
            app.element(TestID.Music.page("library")).tapWhenReady()
        }
        app.element(TestID.Music.library).waitToExist(20)
    }

    private func openAlbum(_ name: String) throws -> (id: String, tracks: [Track]) {
        let album = try album(name)
        openLibraryPage()
        app.activate(); solid(TestID.Music.libraryDoor("albums")).click()
        app.element(TestID.Music.albums).waitToExist(20)
        solid(TestID.Music.card(album.id)).click()
        app.element(TestID.Music.album).waitToExist(30)
        return album
    }

    /// Click a song row by element, not by screen point: a point lands on
    /// whatever window is in front there, which on a Mac in use may be
    /// another app's.
    private func playTrack(_ id: String) {
        app.activate()
        let row = solid(TestID.Music.song(id))
        row.click()
    }

    func testDiscoverAndLibraryPages() {
        openMusic()
        app.element(TestID.Music.listenNow).waitToExist(30)
        attachScreenshot("music discover")
        openLibraryPage()
        for door in ["playlists", "artists", "albums", "songs", "genres", "favorites"] {
            XCTAssertTrue(app.element(TestID.Music.libraryDoor(door)).exists, "the \(door) door")
        }
        attachScreenshot("music library")
    }

    /// Playing a song brings the bar up along the foot of the page column,
    /// with the song in it; space and the menu commands then act on it.
    func testPlayingASongShowsTheMiniPlayer() throws {
        let album = try openAlbum("FX Formats")
        guard album.tracks.count > 1 else { throw XCTSkip("FX Formats has one track") }
        playTrack(album.tracks[0].id)
        let title = app.element(TestID.MiniPlayer.title)
        XCTAssertTrue(title.waitForExistence(timeout: 20), "no mini player after playing a song")
        let titleText = { (title.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? title.label }
        XCTAssertEqual(titleText(), album.tracks[0].name)
        // At the foot of the main window, right of the sidebar.
        XCTAssertGreaterThan(title.frame.minY, mainWindow.frame.midY, "the bar is not along the foot")
        XCTAssertGreaterThan(title.frame.minX, app.element(TestID.Sidebar.root).frame.maxX - 2, "the bar is under the sidebar")
        attachScreenshot("music mini player")
        // Next goes to the second track.
        app.element(TestID.MiniPlayer.next).tapWhenReady()
        XCTAssertTrue(eventually(15) { titleText() == album.tracks[1].name }, "Next did not move on: \(titleText())")
        app.element(TestID.MiniPlayer.playPause).tapWhenReady()
    }

    func testMiniPlayerOpensNowPlaying() throws {
        let album = try openAlbum("FX Formats")
        playTrack(album.tracks[0].id)
        let bar = app.element(TestID.MiniPlayer.title)
        bar.waitToExist(20)
        app.activate(); bar.click()
        app.element(TestID.NowPlaying.root).waitToExist(15)
        XCTAssertTrue(app.element(TestID.NowPlaying.playPause).exists)
        XCTAssertTrue(app.element(TestID.NowPlaying.volume).exists, "no volume slider on the Mac")
        attachScreenshot("now playing")
        app.element(TestID.NowPlaying.playPause).tapWhenReady()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(eventually(10) { !app.element(TestID.NowPlaying.root).exists }, "Escape did not close Now Playing")
    }

    /// Go to Artist and Go to Album in the player's "…" menu put the player
    /// away, so the page they open is the one on screen.
    func testNowPlayingMenuPagesPutThePlayerAway() throws {
        let album = try openAlbum("FX Formats")
        playTrack(album.tracks[0].id)
        let bar = app.element(TestID.MiniPlayer.title)
        for (item, title, page) in [(TestID.Music.menuGoToArtist, "Go to Artist", TestID.Music.artist),
                                    (TestID.Music.menuGoToAlbum, "Go to Album", TestID.Music.album)] {
            bar.waitToExist(20)
            app.activate(); bar.click()
            app.element(TestID.NowPlaying.root).waitToExist(15)
            app.element(TestID.NowPlaying.more).tapWhenReady()
            menuChoice(item, title: title).click()
            XCTAssertTrue(eventually(10) { !app.element(TestID.NowPlaying.root).exists }, "\(title) left the player up")
            app.element(page).waitToExist(20)
        }
        app.element(TestID.MiniPlayer.playPause).tapWhenReady()
    }

    /// The Music menu: disabled with nothing playing; Next and the shortcut
    /// for it move the queue on; Now Playing opens; Stop takes the bar away.
    func testMusicMenu() throws {
        launchToHome()
        let idle = menuItem("Music", id: TestID.MusicMenu.next, title: "Next")
        XCTAssertFalse(idle.isEnabled, "Next is live with nothing playing")
        dismissMenus()
        let album = try openAlbum("FX Formats")
        guard album.tracks.count > 2 else { throw XCTSkip("FX Formats has too few tracks") }
        playTrack(album.tracks[0].id)
        let title = app.element(TestID.MiniPlayer.title)
        title.waitToExist(20)
        let titleText = { (title.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? title.label }
        chooseMenu("Music", id: TestID.MusicMenu.next, title: "Next")
        XCTAssertTrue(eventually(15) { titleText() == album.tracks[1].name }, "Music ▸ Next: \(titleText())")
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        XCTAssertTrue(eventually(15) { titleText() == album.tracks[2].name }, "⌥⌘→: \(titleText())")
        chooseMenu("Music", id: TestID.MusicMenu.nowPlaying, title: "Show Now Playing")
        app.element(TestID.NowPlaying.root).waitToExist(15)
        app.typeKey(.escape, modifierFlags: [])
        chooseMenu("Music", id: TestID.MusicMenu.stop, title: "Stop")
        XCTAssertTrue(eventually(10) { !title.exists }, "Stop left the mini player up")
    }

    func testAudiobooksSection() throws {
        launchToHome()
        guard sidebarRow("books").waitForExistence(timeout: 20) else { throw XCTSkip("no audiobook library on the QA server") }
        openSection("books")
        attachScreenshot("audiobooks")
    }
}
#endif
