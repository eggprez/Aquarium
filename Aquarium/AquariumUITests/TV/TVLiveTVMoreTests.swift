//  Live TV beyond the guide grid (`TVLiveTVTests`): the Info tab over a
//  channel, which says what is on (PlayerPanel `InfoTab.live`), the Up Next
//  tab beside it, which is the channel's row of the guide from now on
//  (`UpNextTab`), and the Live TV tab with a custom playlist
//  source and no playlist, which says so in place of an empty guide
//  (Views/LiveTVView.swift, `LiveTV.empty`).

#if os(tvOS)
import XCTest

final class TVLiveTVMoreTests: TVSettingsPagesCase {
    /// Tunes the first channel from the guide and waits for the server to
    /// hear it.
    private func tuneFirstChannel() throws {
        let channels = try Fixtures.require().liveChannels
        guard !channels.isEmpty else { throw XCTSkip("the QA server has no live channels in fixtures.json") }
        launchHome()
        openTab("livetv", title: "Live TV", anchor: TestID.LiveTV.root)
        app.element(TestID.Guide.root).waitToExist(30)
        Remote.press(.down)
        let channel = app.element(TestID.Guide.channel(channels[0]))
        XCTAssertTrue(Remote.focus(on: channel, in: app), "can't reach the first channel")
        Remote.select()
        app.element(TestID.Player.root).waitToExist(30)
        XCTAssertNotNil(try api().tvWaitForPlayback(of: nil, timeout: 60), "the server never heard the channel play")
    }

    func testInfoOverAChannelNamesTheProgrammeAndLeavesWhatComesNextToUpNext() throws {
        try tuneFirstChannel()
        openPanel("info")
        let title = app.element(TestID.Player.infoTitle)
        XCTAssertTrue(title.waitForExistence(timeout: 15), "Info names nothing over a channel")
        XCTAssertFalse(title.label.isEmpty)
        XCTAssertTrue(app.element(TestID.Player.panelTab("upNext")).exists, "no Up Next tab over a channel")
        XCTAssertEqual(app.elements(prefix: "player.programmes.row.").count, 0, "the programmes coming up are still on Info")
        XCTAssertFalse(app.element(TestID.Player.stopAfterThis).exists, "a channel offers Autoplay")
        attachScreenshot("info over a channel")
    }

    func testUpNextOverAChannelIsItsRowOfTheGuide() throws {
        try tuneFirstChannel()
        openPanel("upNext")
        waitUntil("the channel's programmes", timeout: 30) { [weak self] in
            (self?.app.elements(prefix: "player.programmes.row.").count ?? 0) >= 2
        }
        let rows = app.elements(prefix: "player.programmes.row.")
        // What is on leads the row, and says so; each card has its times.
        let first = try XCTUnwrap(rows.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX })
        XCTAssertTrue(first.label.contains("On now"), first.label)
        XCTAssertTrue(first.label.contains("–"), "no times on the card: \(first.label)")
        // The selector goes down into the row and along it.
        Remote.press(.down)
        waitUntil("focus on a programme", timeout: 10) { [weak self] in
            self?.focusedID.hasPrefix("player.programmes.row.") ?? false
        }
        let started = focusedID
        Remote.press(.right)
        waitUntil("focus on the next programme", timeout: 10) { [weak self] in
            guard let id = self?.focusedID else { return false }
            return id.hasPrefix("player.programmes.row.") && id != started
        }
        attachScreenshot("up next over a channel")
    }

    func testACustomSourceWithNoPlaylistSaysThereAreNoChannels() {
        openSettings()
        openPage("advanced")
        pick(TestID.Settings.liveTVSource, option: "custom", backOn: TestID.Settings.pageRoot("advanced"))
        back(to: TestID.Settings.root)
        XCTAssertTrue(focusTabStrip(max: 25))
        openTab("livetv", title: "Live TV", anchor: TestID.LiveTV.root)
        let empty = app.element(TestID.LiveTV.empty)
        let error = app.element(TestID.LiveTV.error)
        waitUntil("Live TV to say it has no channels", timeout: 30) { empty.exists || error.exists }
        XCTAssertFalse(app.element(TestID.Guide.root).exists, "a guide drawn with no channels")
        if empty.exists {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'playlist'")).firstMatch.exists,
                          "the empty page doesn't point at the playlist setting")
        }
        attachScreenshot("live tv, no playlist")
        XCTAssertTrue(focusTabStrip(max: 15), "focus trapped on the empty Live TV page")
    }
}
#endif
