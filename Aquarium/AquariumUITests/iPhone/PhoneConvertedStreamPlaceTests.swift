//  A converted stream opened part-way in on mpv (2026-12-25).
//
//  mpv read the first segment a playlist lists before going to its place, so
//  the server started converting at the top of the film, stopped, and started
//  again at the place: two encoder starts, sixteen to nineteen seconds of
//  black on a real iPhone after a change of quality on a 4K film. mpv is now
//  given a playlist that begins at the place (`PlaylistFromPlace`).
//
//  What gives the old way away is a request for the stream's first segment.
//  The switch proxy counts those here, and refuses them.

#if os(iOS)
import XCTest

final class PhoneConvertedStreamPlaceTests: PhoneProxyTestCase {
    private let place = 300.0

    /// The film from five minutes in, changed to a converted quality and
    /// then to its ASS subtitles, which only mpv draws: the stream is opened
    /// again where it stands, converted, on mpv. (The simulator won't have
    /// mpv play the original, so the engine can't simply be forced.)
    /// Returns once the server says that stream plays.
    private func changeToAConvertedStream() throws -> (JellyfinAPI, Fixtures.Item) {
        let api = try self.api
        let film = try Fixtures.require().item("film.long_multitrack")
        try api.setResume(film.id, seconds: place)
        launchThroughProxy()
        openTitle(film.id, searching: film.name)
        playFromDetail()
        XCTAssertNotNil(try api.waitForPlayback(of: film.id, timeout: 60), "the server never heard the film start")
        func state() -> (method: String?, subtitle: Int?, position: Double) {
            let now = PhoneSessions.current(api, film.id)
            let play = now?.raw["PlayState"] as? [String: Any]
            return (play?["PlayMethod"] as? String, play?["SubtitleStreamIndex"] as? Int, now?.positionSeconds ?? 0)
        }
        // The server remembers a subtitle for the account: a run that died
        // with the ASS one chosen would have this one start on it, and the
        // change below would be no change.
        if (state().subtitle ?? -1) >= 0 {
            openPill("subtitles")
            app.button(TestID.Player.subtitlesOff).tapNow(10)
            XCTAssertTrue(eventually(timeout: 60) { (state().subtitle ?? -1) < 0 }, "the subtitles left on by another run would not go")
        }
        openPill("quality")
        app.button(TestID.Player.qualityOption("2500000")).tapNow(10)
        XCTAssertTrue(eventually(timeout: 60) { state().method == "Transcode" && state().position > self.place },
                      "the converted stream never played")
        // From here on, nothing should ask for the top of the film.
        PhoneProxy.fail("/hls1/main/0.mp4", status: 404)
        openPill("subtitles")
        app.button(TestID.Player.subtitleOption("9")).tapNow(10)
        XCTAssertTrue(eventually(timeout: 60) {
            let now = state()
            return now.method == "Transcode" && now.subtitle == 9 && now.position > self.place
        }, "the converted stream with mpv's subtitles never played")
        XCTAssertFalse(app.element(TestID.Player.errorCard).exists, "the stream on mpv failed: \(app.element(TestID.Player.errorMessage).label)")
        // The card takes a moment to come up when a stream fails.
        let mark = state().position
        XCTAssertTrue(eventually(timeout: 30) { state().position > mark + 4 }, "mpv's stream stands still")
        XCTAssertFalse(app.element(TestID.Player.errorCard).exists, "the stream on mpv failed: \(app.element(TestID.Player.errorMessage).label)")
        return (api, film)
    }

    func testAConvertedStreamOpenedPartWayInNeverAsksForTheTopOfTheFilm() throws {
        let (api, film) = try changeToAConvertedStream()
        func position() -> Double { PhoneSessions.current(api, film.id)?.positionSeconds ?? 0 }
        XCTAssertEqual(PhoneProxy.hits, 0, "the stream's first segment was asked for: the server converts the top of the film for it")
        let opened = position()
        XCTAssertLessThan(opened, place + 120, "the playhead is a time in the film, not one counted from the cut")
        // And it goes on moving from there.
        XCTAssertTrue(eventually(timeout: 30) { position() > opened + 3 }, "the converted stream stands still")
        showControls()
        app.button(TestID.Player.pillInfo).tapNow(10)
        let engine = app.element(TestID.Player.infoFactEngine)
        engine.waitToExist(15)
        attachScreenshot("engine: \(engine.label)")
        XCTAssertTrue(engine.label.localizedCaseInsensitiveContains("mpv"), "this test is about mpv; the engine was \(engine.label)")
        // The Info sheet has no button of its own: it is pulled down.
        let sheet = app.element(TestID.Player.infoTitle)
        for _ in 0..<3 where sheet.exists {
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            _ = eventually(timeout: 3) { !sheet.exists }
        }
        XCTAssertFalse(sheet.exists, "the Info sheet would not close")

        // The cut playlist has nothing before its place: a skip back past
        // it opens the stream again there.
        let back = app.button(TestID.Player.skipBack)
        for _ in 0..<5 {
            showControls()
            back.tapNow(10)
        }
        XCTAssertTrue(eventually(timeout: 60) { position() > 200 && position() < self.place - 5 },
                      "the skip back never landed before the place the stream was opened at (at \(position()))")
        let landed = position()
        XCTAssertTrue(eventually(timeout: 40) { position() > landed + 3 }, "after skipping back the stream stands still")
        XCTAssertFalse(app.element(TestID.Player.errorCard).exists, "the stream failed after the skip back")
        XCTAssertEqual(PhoneProxy.hits, 0, "the stream's first segment was asked for after the skip back")

        // The server remembers the subtitle for this account: leave none.
        openPill("subtitles")
        app.button(TestID.Player.subtitlesOff).tapNow(10)
        XCTAssertTrue(eventually(timeout: 60) {
            (((PhoneSessions.current(api, film.id)?.raw["PlayState"] as? [String: Any])?["SubtitleStreamIndex"] as? Int) ?? -1) < 0
        })
    }
}
#endif
