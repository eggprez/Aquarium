//  One resolution, held, while what is playing is shared (2026-12-24): the
//  Quality card on an iPad, and a real SyncPlay group on a line too slow for
//  the quality playing. In the group nothing moves; out of it, Auto steps
//  down. The other two kinds of sharing are staged (`SharingSwitch`) and
//  really done in MANUAL.md.

#if os(iOS)
import XCTest

final class PadSharingQualityTests: PadPlayerTestCase {
    private var pill: XCUIElement { app.button(TestID.Player.pillQuality) }

    /// What the quality pill says, with the controls brought up for it.
    private func quality() -> String {
        showControls()
        return pill.waitForExistence(timeout: 5) ? pill.label : ""
    }

    func testAutoIsGreyedOutWhileOnATelevisionAndBackAfterwards() throws {
        let film = try fx.item("film.long_direct")
        launchHome()
        play(film.id)
        waitForPlaying()
        XCTAssertTrue(quality().contains("Auto"), pill.label)
        SharingSwitch.begin(.airPlay)
        XCTAssertTrue(waitUntil(20, "the pill to say the resolution") {
            let said = self.quality()
            return said.contains("Mbps") && !said.contains("Auto")
        })
        _ = openCard(pill: TestID.Player.pillQuality, card: TestID.Player.cardQuality)
        let auto = app.button(TestID.Player.qualityAuto)
        XCTAssertFalse(auto.isEnabled, "Auto can't be picked")
        XCTAssertTrue(auto.label.contains(SharingSwitch.Kind.airPlay.reason)
                      || app.staticTexts[SharingSwitch.Kind.airPlay.reason].exists, "no reason: \(auto.label)")
        attachScreenshot("held for AirPlay")
        SharingSwitch.end()
        XCTAssertTrue(waitUntil(20, "Auto to be back") { auto.isEnabled && auto.isSelected })
        closeCard()
    }

    /// Signed in through the switch proxy, a film playing under Auto.
    private func playThroughProxy(_ id: String) throws -> SyncPlayBot {
        try requireSwitchProxy()
        addTeardownBlock { SwitchProxy.reset() }
        let bot = SyncPlayBot(try api())
        addTeardownBlock { bot.leave() }
        launch(environment: [TestLaunch.serverEnv: SwitchProxy.server])
        app.element(TestID.Home.root).waitToExist(90)
        revealSidebar()
        play(id)
        waitForPlaying(60)
        XCTAssertTrue(quality().contains("Auto"), pill.label)
        return bot
    }

    private func startGroup() {
        _ = openCard(pill: TestID.Player.more, card: TestID.Player.cardMore)
        app.button(TestID.Player.syncPlayStart).padTap(10)
        let new = app.buttons[TestID.Player.syncPlayNew].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 30), "SyncPlay never asked which group")
        new.tap()
    }

    /// The real thing, through the switch proxy: a group is made mid-title,
    /// the line is cut to a fraction of what is playing, and somebody else
    /// jumps to where nothing has been read yet. The group waits for this
    /// iPad, and the quality stays. The group is left on the same line, and
    /// Auto steps down.
    func testARealSyncPlayGroupKeepsItsQualityOnASlowLine() throws {
        let bot = try playThroughProxy(fx.item("film.long_direct").id)
        startGroup()
        XCTAssertTrue(eventually(60) { bot.group()?.state == "Playing" }, "the group never played")
        waitForPlaying(60)
        // Past the one pick a group may be joined with.
        _ = eventually(10) { false }
        let held = quality()
        XCTAssertTrue(held.contains("Mbps") && !held.contains("Auto"), "not held in a group: \(held)")

        SwitchProxy.slow(700_000, matching: Self.streamPieces)
        try bot.join(try XCTUnwrap(bot.group()).id)
        try bot.seek(to: 800)
        _ = eventually(5) { false }
        try bot.unpause()
        let end = Date().addingTimeInterval(120)
        while Date() < end {
            XCTAssertEqual(quality(), held, "the quality moved in the group")
            _ = eventually(8) { false }
        }
        attachScreenshot("held in a group on a slow line")

        _ = openCard(pill: TestID.Player.more, card: TestID.Player.cardMore)
        app.button(TestID.Player.syncPlayLeave).padTap(10)
        XCTAssertTrue(eventually(30) { (bot.group()?.people ?? 0) <= 1 }, "still in the group")
        if !isPlaying() { tapControl(TestID.Player.playPause) }
        XCTAssertTrue(waitUntil(20, "Auto to be back") { self.quality().contains("Auto") })
        XCTAssertTrue(waitUntil(180, "Auto to step down from \(held)") {
            let said = self.quality()
            return said.contains("Auto") && !said.contains(held.replacingOccurrences(of: "Quality, ", with: ""))
        })
        attachScreenshot("Auto stepped down after leaving")
    }

    /// The QA library's own 4K film, twelve minutes at 6 Mbps: the fixtures'
    /// are too light for a line to matter much.
    private func bigFilm() throws -> String {
        let api = try api()
        let found = try api.json("/Items?searchTerm=Tears%20of%20Steel&IncludeItemTypes=Movie&Recursive=true") as? [String: Any]
        guard let id = (found?["Items"] as? [[String: Any]])?.first?["Id"] as? String else {
            throw XCTSkip("Tears of Steel isn't in this account's library")
        }
        try api.resetItem(id)
        addTeardownBlock { try? api.resetItem(id) }
        return id
    }

    /// A group made on a line that has fallen to `rate` since the title
    /// opened, `before` seconds after the title opened and `after` before
    /// the group. The quality is changed once, down. `stops`: the stream had
    /// run dry, which a group waits for as it always has; otherwise the
    /// group is never paused or kept waiting.
    private func assertChangedOnceInAGroup(on rate: Int, before lead: TimeInterval, after wait: TimeInterval,
                                           stops: Bool, _ name: String) throws {
        let bot = try playThroughProxy(bigFilm())
        let before = quality().replacingOccurrences(of: "Auto, playing ", with: "")
        _ = eventually(lead) { false }
        SwitchProxy.slow(rate, matching: Self.streamPieces)
        _ = eventually(wait) { false }
        try XCTSkipUnless(quality().contains(before.replacingOccurrences(of: "Quality, ", with: "")),
                          "Auto stepped down before there was a group")
        startGroup()
        XCTAssertTrue(eventually(60) { bot.group()?.state == "Playing" }, "the group never played")
        var states: [String] = [], said: [String] = []
        let end = Date().addingTimeInterval(75)
        while Date() < end {
            if let state = bot.group()?.state, state != states.last { states.append(state) }
            if pill.exists, !pill.label.contains("Auto"), pill.label != said.last { said.append(pill.label) }
            _ = eventually(0.5) { false }
        }
        if !stops { XCTAssertEqual(states, ["Playing"], "the group was stopped") }
        XCTAssertFalse(states.contains("Paused"), "the group was paused by nobody")
        XCTAssertEqual(states.last, "Playing")
        let after = quality()
        XCTAssertFalse(after.contains("Auto"), after)
        XCTAssertNotEqual(after, before, "a line this slow doesn't carry what was playing")
        XCTAssertLessThanOrEqual(said.count, 2, "changed more than once: \(said)")
        XCTAssertTrue(waitUntil(60, "playing") { self.showControls(); return self.isPlaying() })
        attachScreenshot(name)
    }

    /// The picture still playing: changed behind it.
    func testAGroupStartedOnASlowerLineChangesQualityOnceAndNeverStops() throws {
        try assertChangedOnceInAGroup(on: 12_000_000, before: 10, after: 18, stops: false,
                                       "changed behind the picture")
    }

    /// The picture already out of data as the group is joined: changed there
    /// and then, instead of held at a stream the line can't carry.
    func testAGroupStartedAsTheStreamRunsDryChangesQualityOnce() throws {
        try assertChangedOnceInAGroup(on: 4_000_000, before: 0, after: 12, stops: true,
                                       "changed after running dry")
    }
}
#endif
