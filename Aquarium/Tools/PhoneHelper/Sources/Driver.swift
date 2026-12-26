//  Taps through the Aquarium that is already installed on a phone. It is a
//  UI-test runner with no app of its own, so nothing about Aquarium is
//  rebuilt, reinstalled or launched in test mode: it is the real app with the
//  real account.
//
//  It reads command files from its own Documents folder and writes the
//  answers beside them; `phone` on the Mac carries them over the cable.
//  A release build has no test anchors (TestAnchor.swift), so only names on
//  real controls are used here.

import AVFoundation
import AVKit
import CallKit
import VideoToolbox
import XCTest

final class Driver: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "scottai.FellyJin")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var out = ""
    private var stopping = false
    private lazy var folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private func say(_ line: String) {
        let time = Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
        out += "\(time)  \(line)\n"
        save()
    }

    /// The answer so far is kept as it grows: a tap XCUITest can't make ends
    /// the test there and then, whatever `continueAfterFailure` says. `phone`
    /// has it run again, and the next go hands in what this one had.
    private var answering: URL?
    private func save() {
        if let answering { try? out.write(to: answering, atomically: true, encoding: .utf8) }
    }

    override func record(_ issue: XCTIssue) {
        say("TRIPPED: \(issue.compactDescription)")
        super.record(issue)
    }

    /// XCUITest holds every tap until the app stops animating, up to a minute,
    /// and Home's hero never stops. Its own wait is made to return at once;
    /// each command here waits for what it needs instead.
    private static var quietened: String = {
        guard let process = NSClassFromString("XCUIApplicationProcess") else { return "no such class" }
        var count: UInt32 = 0, names: [String] = []
        guard let methods = class_copyMethodList(process, &count) else { return "no methods" }
        defer { free(methods) }
        for i in 0..<Int(count) {
            let name = NSStringFromSelector(method_getName(methods[i]))
            guard name.hasPrefix("waitForQuiescenceIncludingAnimationsIdle:") else { continue }
            let nothing: @convention(block) (AnyObject) -> Void = { _ in }
            method_setImplementation(methods[i], imp_implementationWithBlock(nothing))
            names.append(name)
        }
        return names.isEmpty ? "nothing found to switch off" : names.joined(separator: ", ")
    }()
    private static func stopWaitingForQuiet() { print("quiet wait: \(quietened)") }

    /// The package opened again with one of the things the app's player has
    /// round it, or all of them.
    private func openLikeTheApp(_ url: URL, _ way: String) {
        let all = way == "all"
        let window = UIWindow(windowScene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!)
        window.rootViewController = UIViewController(); window.makeKeyAndVisible()
        let players = [AVPlayer(), AVPlayer()]
        var layers: [AVPlayerLayer] = [], pip: AVPictureInPictureController?
        if all || way != "session" && way != "rule" && way != "seek" {
            layers = players.prefix(all || way == "two layers" ? 2 : 1).map { AVPlayerLayer(player: $0) }
            for l in layers { l.frame = window.bounds; window.layer.addSublayer(l) }
        }
        if all || way == "pip", let l = layers.first { pip = AVPictureInPictureController(playerLayer: l) }
        if all || way == "session" {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        if all || way == "rule" { item.textStyleRules = [AVTextStyleRule(textMarkupAttributes: [kCMTextMarkupAttribute_RelativeFontSize as String: 100])!] }
        if all || way == "seek" { item.seek(to: CMTime(seconds: 3, preferredTimescale: 600), completionHandler: nil) }
        if way.contains("no external") { players.forEach { $0.allowsExternalPlayback = false } }
        if #available(iOS 26.0, *), way.contains("kept to standard") { layers.forEach { $0.preferredDynamicRange = .standard } }
        players[0].audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        players[0].replaceCurrentItem(with: item); players[0].play()
        let end = Date().addingTimeInterval(2.5)
        while item.status != .failed, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        let e = item.error.map { $0 as NSError }
        say("   WAY \(way): status \(item.status.rawValue) at \(players[0].currentTime().seconds), drawn \(layers.first?.isReadyForDisplay ?? false), \(e.map { "\($0.code) under \($0.userInfo[NSUnderlyingErrorKey] ?? "-")" } ?? "no error")")
        players[0].replaceCurrentItem(with: nil); _ = pip; window.isHidden = true
    }

    /// Have iOS make a package of Documents/www/<arg>, then open it. The
    /// package is this helper's own and is thrown away.
    private func downloadWithIOS(_ arg: String) {
        guard let server = try? LoopbackServer(root: folder.appendingPathComponent("www"), port: 8990) else { say("no server"); return }
        defer { server.stop() }
        XCUIApplication(bundleIdentifier: Bundle.main.bundleIdentifier ?? "").activate()
        let one = PackageDownload()
        one.start(URL(string: "http://127.0.0.1:8990/\(arg)")!)
        let end = Date().addingTimeInterval(25)
        while !one.ended, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        say("\(arg): \(one.ended ? "ended" : "NOT ENDED"), took \(one.chose), error \(one.error.map { "\($0 as NSError)" } ?? "none")")
        say("   asked for: \(server.asked.joined(separator: " "))")
        guard let place = one.place else { return }
        for case let f as URL in FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil) ?? .init() where ["xml", "m3u8"].contains(f.pathExtension) {
            let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            say("   [\(f.lastPathComponent)] \(text.prefix(arg.hasPrefix("m3/") ? 2500 : 0))")
        }
        server.stop()
        openWithApplesPlayer(place.absoluteString)
        say("screens \(UIScreen.screens.count), captured \(UIScreen.main.isCaptured), low power \(ProcessInfo.processInfo.isLowPowerModeEnabled), modes \(AVPlayer.availableHDRModes.rawValue)")
        openLikeTheApp(place, "layer")
        let data = place.appendingPathComponent("Data")
        guard let list = try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil).first(where: { $0.lastPathComponent.hasSuffix("master.m3u8") }), let was = try? String(contentsOf: list, encoding: .utf8) else { return }
        for (what, edit) in [
            ("no external playback", { $0 }),
            ("layer kept to standard range", { $0 }),
            ("only the one held", { t in let l = t.components(separatedBy: "\n"); return l.prefix(3).joined(separator: "\n") + "\n" }),
            ("range not said", { $0.replacingOccurrences(of: "VIDEO-RANGE=PQ,", with: "") }),
            ("only the one held, range not said", { t in let l = t.components(separatedBy: "\n"); return (l.prefix(3).joined(separator: "\n") + "\n").replacingOccurrences(of: "VIDEO-RANGE=PQ,", with: "") }),
            ("said to be SDR", { $0.replacingOccurrences(of: "VIDEO-RANGE=PQ", with: "VIDEO-RANGE=SDR") }),
        ] as [(String, (String) -> String)] {
            try? edit(was).write(to: list, atomically: true, encoding: .utf8)
            openLikeTheApp(place, "layer, " + what)
        }
        try? FileManager.default.removeItem(at: place)
    }

    /// Opens a package put in the helper's own folder with Apple's player,
    /// here in the helper, and gives the codes the app keeps to itself.
    private func openWithApplesPlayer(_ name: String) {
        let url = name.hasPrefix("http") || name.hasPrefix("file:") ? URL(string: name)! : folder.appendingPathComponent(name)
        // In front, or iOS holds the player still.
        let own = XCUIApplication(bundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        own.activate()
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset), player = AVPlayer(playerItem: item)
        say("HDR: eligible \(AVPlayer.eligibleForHDRPlayback), modes \(AVPlayer.availableHDRModes.rawValue), headroom \(UIScreen.main.potentialEDRHeadroom), helper in front: \(UIApplication.shared.applicationState == .active)")
        for v in asset.variants { say("   offered: \(v.videoAttributes?.videoRange.rawValue ?? "?") \(v.videoAttributes?.codecTypes.map { String(format: "%08x", $0) } ?? []) \(v.peakBitRate ?? 0)") }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        player.isMuted = true
        player.play()
        var frames = 0
        let end = Date().addingTimeInterval(12)
        while Date() < end, item.status != .failed, player.currentTime().seconds < 4 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            if output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) != nil { frames += 1 }
        }
        var codes: [String] = [], error = item.error as NSError?
        while let this = error, codes.count < 6 { codes.append("\(this.domain) \(this.code)"); error = this.userInfo[NSUnderlyingErrorKey] as? NSError }
        let at = player.currentTime().seconds, rate = player.rate, waiting = player.reasonForWaitingToPlay?.rawValue ?? ""
        let state = item.status == .failed ? "FAILED" : item.status == .readyToPlay ? "ready" : "unknown"
        say("\(name): \(state) at \(at) s, rate \(rate) \(waiting), \(frames) frames, \(item.presentationSize) \(codes.joined(separator: " < "))")
        for e in item.errorLog()?.events ?? [] { say("   log: \(e.errorDomain) \(e.errorStatusCode) \(e.errorComment ?? "")") }
        for e in item.accessLog()?.events ?? [] { say("   chose: \(e.indicatedBitrate) \(e.uri?.components(separatedBy: "?").first ?? "") \(e.playbackType ?? "")") }
        player.replaceCurrentItem(with: nil)
    }

    /// Answers `cmd-<n>.txt` with `out-<n>.txt`, until told to quit or three
    /// hours have gone by.
    func testDrive() throws {
        continueAfterFailure = true
        Self.stopWaitingForQuiet()
        let files = FileManager.default
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let name = old.lastPathComponent
            if name.hasPrefix("doing-") {
                let text = (try? String(contentsOf: old, encoding: .utf8)) ?? ""
                try? (text + "the rest of this batch was not run\nEND\n").write(
                    to: folder.appendingPathComponent(name.replacingOccurrences(of: "doing-", with: "out-")), atomically: true, encoding: .utf8)
                try? files.removeItem(at: old)
            }
        }
        try "ready".write(to: folder.appendingPathComponent("ready.txt"), atomically: true, encoding: .utf8)
        let end = Date().addingTimeInterval(3 * 3600)
        while Date() < end, !stopping {
            let waiting = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix("cmd-") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for file in waiting {
                // A file still being copied over has no last line yet.
                guard let text = try? String(contentsOf: file, encoding: .utf8), text.hasSuffix("END\n") else { continue }
                try? files.removeItem(at: file)
                out = ""
                let doing = folder.appendingPathComponent(file.lastPathComponent.replacingOccurrences(of: "cmd-", with: "doing-"))
                answering = doing
                save()
                for line in text.split(separator: "\n").map(String.init) where line != "END" {
                    if !run(line) { say("STOPPED at: \(line)"); break }
                }
                let answer = file.lastPathComponent.replacingOccurrences(of: "cmd-", with: "out-")
                try? (out + "END\n").write(to: folder.appendingPathComponent(answer), atomically: true, encoding: .utf8)
                answering = nil
                try? files.removeItem(at: doing)
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    // MARK: Commands

    /// The phone's calls, ringing ones included, as iOS tells any app.
    private let calls = CXCallObserver()
    private var onCall: Bool { calls.calls.contains { !$0.hasEnded } }

    /// False stops the rest of the batch.
    private func run(_ line: String) -> Bool {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        if parts[0] == "call" { say(onCall ? "ON A CALL" : "no call"); return true }
        if onCall, !["quit", "wait", "state"].contains(parts[0]) { say("A PHONE CALL IS ON: nothing done"); return false }
        switch parts[0] {
        case "trip": guard clear() else { return false }; app.buttons.matching(NSPredicate(format: "label != ''")).element.tap(); return true
        case "quit": stopping = true; return true
        case "activate": app.activate(); return true
        case "home": XCUIDevice.shared.press(.home); return true
        case "wait": Thread.sleep(forTimeInterval: Double(arg) ?? 1); return true
        case "state": say("app state \(app.state.rawValue) (4 is in front)"); return true
        case "shot": shoot(arg); return true
        case "names": names(arg); return true
        case "scroll": guard clear() else { return false }
            let w = app.windows.firstMatch
            w.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: arg == "up" ? 0.35 : 0.75))
                .press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: arg == "up" ? 0.75 : 0.25)))
            return true
        case "front": say(clear() ? "Aquarium fills the screen" : "refused, as it should when it does not"); say("windows \(app.windows.allElementsBoundByIndex.map { Int($0.frame.width) }), screen \(Int(springboard.frame.width)), hittable \(app.windows.firstMatch.isHittable), home icons \(springboard.icons.firstMatch.isHittable)"); return true
        case "tap": return tap(any(arg), arg)
        case "label": return tap(app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", arg)).firstMatch, arg)
        case "item": return openItem(arg)
        case "play": return openItem(arg) && startPlaying()
        case "downloads": return open("aquarium://downloads")
        case "rows": rows(); return true
        case "pos": return position()
        case "seek": return seek(to: Double(arg) ?? 0)
        case "until": return watch(until: Double(arg) ?? 0)
        case "moves": return moves(arg.isEmpty ? "picture" : arg)
        case "quality": return chooseQuality(arg)
        case "across": return across(Double(arg) ?? 0)
        case "held": return heldMenu(arg)
        case "close": return closePlayer()
        case "avopen": openWithApplesPlayer(arg); return true
        case "avdl": downloadWithIOS(arg); return true
        case "download": return download(arg)
        default: say("no such command: \(parts[0])"); return false
        }
    }

    /// Asked before every touch. This is somebody's own phone: a banner that
    /// drops over a button takes the tap and opens its app (it did, on the
    /// first day), and with the player in picture in picture Aquarium still
    /// counts as in front. So wait banners out, and touch nothing unless
    /// Aquarium fills the screen.
    private func clear() -> Bool {
        let banner = springboard.descendants(matching: .any).matching(identifier: "NotificationShortLookView").firstMatch
        for _ in 0..<40 {
            // A call's banner is not one of those, and its buttons end the call.
            if onCall { say("A PHONE CALL IS ON: nothing touched"); return false }
            if banner.exists { Thread.sleep(forTimeInterval: 0.4); continue }
            let wide = springboard.frame.width * 0.8
            if app.state == .runningForeground, app.windows.allElementsBoundByIndex.contains(where: { $0.frame.width >= wide }) { return true }
            say("ANOTHER APP IS IN FRONT: nothing touched"); return false
        }
        say("a banner stayed over the screen: nothing touched"); return false
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tap(_ element: XCUIElement, _ name: String, within timeout: TimeInterval = 10) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { say("not there: \(name)"); return false }
        guard clear() else { return false }
        // The middle of its frame: a tab bar button's own tap lands on its neighbour.
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        say("tapped \(name)")
        return true
    }

    private func shoot(_ name: String) {
        let data = XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.7)
        let file = "\(name.isEmpty ? "shot" : name).jpg"
        try? data?.write(to: folder.appendingPathComponent(file))
        say("picture \(file)")
    }

    /// Everything on screen with a name or a label, or those holding `filter`.
    private func names(_ filter: String) {
        guard let top = try? app.snapshot() else { say("nothing to read"); return }
        func walk(_ e: XCUIElementSnapshot) {
            let value = e.value.map { "\($0)" } ?? ""
            let text = "\(e.identifier) [\(e.label)]\(value.isEmpty ? "" : " = \(value)")"
            if !(e.identifier + e.label + value).isEmpty, filter.isEmpty || text.localizedCaseInsensitiveContains(filter) {
                out += "  \(text) @\(Int(e.frame.midX)),\(Int(e.frame.midY))\n"
            }
            e.children.forEach(walk)
        }
        walk(top)
    }

    private func open(_ link: String) -> Bool {
        guard let url = URL(string: link) else { say("bad link"); return false }
        XCUIDevice.shared.system.open(url)
        // iOS may ask whether to open the link in Aquarium.
        let ask = springboard.buttons["Open"].firstMatch
        if ask.waitForExistence(timeout: 2), clear() { ask.tap() }
        guard app.wait(for: .runningForeground, timeout: 15) else { say("Aquarium did not come to the front"); return false }
        say("opened \(link)")
        return true
    }

    private func openItem(_ id: String) -> Bool {
        if picture.exists, !closePlayer() { return false }
        guard open("aquarium://item/\(id)") else { return false }
        guard any(Self.playName).waitForExistence(timeout: 20) else { say("the title page did not open"); return false }
        Thread.sleep(forTimeInterval: 1)
        return true
    }

    // MARK: The player

    private var picture: XCUIElement { any("player.video") }
    private var timeline: XCUIElement { any("player.timeline.scrubber") }

    private func startPlaying() -> Bool {
        guard tap(any(Self.playName), "Play", within: 20) else { return false }
        guard picture.waitForExistence(timeout: 40) else { say("the player did not open"); return false }
        return true
    }

    static let playName = "detail.action.play"

    /// "4 minutes 26 seconds" in seconds.
    static func seconds(_ spoken: String) -> Double? {
        var total = 0.0, found = false, number = 0.0
        for word in spoken.split(separator: " ") {
            if let n = Double(word) { number = n; continue }
            if word.hasPrefix("hour") { total += number * 3600; found = true }
            if word.hasPrefix("minute") { total += number * 60; found = true }
            if word.hasPrefix("second") { total += number; found = true }
        }
        return found ? total : nil
    }

    private func showControls() -> Bool {
        for _ in 0..<4 {
            if timeline.exists, timeline.isHittable { return true }
            guard picture.exists else { say("no player on screen"); return false }
            guard clear() else { return false }
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
            Thread.sleep(forTimeInterval: 0.9)
        }
        if timeline.exists { return true }
        say("the controls did not come up"); return false
    }

    /// Where it is and how long it is, read off the timeline.
    private func clock() -> (at: Double, of: Double)? {
        // A title still opening has a bar and no length yet.
        var said = "nothing"
        for _ in 0..<20 {
            guard showControls() else { return nil }
            said = timeline.exists ? timeline.value as? String ?? "nothing" : "nothing"
            let halves = said.components(separatedBy: " of ")
            if halves.count == 2, let at = Self.seconds(halves[0]), let of = Self.seconds(halves[1]), of > 0 { return (at, of) }
            Thread.sleep(forTimeInterval: 1)
        }
        say("no clock to read; the timeline says: \(said)")
        return nil
    }

    private func position() -> Bool {
        guard let c = clock() else { return false }
        say("at \(Int(c.at)) s of \(Int(c.of)) s, \(any("player.transport.playPause").label), \(any("player.pill.quality").label)")
        return true
    }

    private func seek(to target: Double) -> Bool {
        guard let c = clock(), c.of > 0 else { return false }
        guard clear() else { return false }
        timeline.coordinate(withNormalizedOffset: CGVector(dx: min(max(c.at / c.of, 0.001), 0.999), dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: timeline.coordinate(withNormalizedOffset: CGVector(dx: min(max(target / c.of, 0.001), 0.999), dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 3)
        // A point of the bar is many seconds of a film: the skip buttons
        // bring it the rest of the way.
        for _ in 0..<4 {
            guard let now = clock() else { return false }
            let off = target - now.at
            if abs(off) <= 8 { break }
            let skip = any(off > 0 ? "player.transport.skipForward" : "player.transport.skipBack")
            guard skip.exists else { break }
            for _ in 0..<min(6, max(1, Int(abs(off) / 10))) {
                guard clear() else { return false }
                skip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                Thread.sleep(forTimeInterval: 0.25)
            }
            Thread.sleep(forTimeInterval: 2)
        }
        guard let now = clock() else { return false }
        say("sought \(Int(target)) s, landed at \(Int(now.at)) s")
        return true
    }

    /// Plays on to `end`, saying at once if the player goes. Reads the clock
    /// seldom: bringing the controls up is itself something that could
    /// disturb what is being watched.
    private func watch(until end: Double) -> Bool {
        guard let start = clock() else { return false }
        say("watching from \(Int(start.at)) s to \(Int(end)) s")
        let began = Date(), needed = end - start.at
        while Date().timeIntervalSince(began) < needed + 3 {
            if !picture.exists {
                let at = start.at + Date().timeIntervalSince(began)
                say("PLAYER CLOSED at about \(Int(at)) s (app state \(app.state.rawValue))")
                shoot("closed")
                return false
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard let now = clock() else { return false }
        say("still playing at \(Int(now.at)) s")
        if now.at < end - 10 { say("BEHIND: \(Int(end - now.at)) s short, it stalled on the way") }
        return true
    }

    /// Twelve looks at the middle of the screen over about six seconds, with
    /// the controls down. The numbers are how many of 14,400 points changed
    /// between one look and the next: all noughts is a picture standing still.
    private func moves(_ what: String) -> Bool {
        Thread.sleep(forTimeInterval: 5)
        var last: [UInt8]?, changes: [Int] = []
        for _ in 0..<12 {
            let now = sample()
            if let last, let now { changes.append(zip(last, now).filter { abs(Int($0) - Int($1)) > 12 }.count) }
            last = now
            Thread.sleep(forTimeInterval: 0.4)
        }
        let moving = changes.filter { $0 > 12 }.count
        say("\(moving >= 3 ? "moving" : "STANDING STILL"): \(what) \(changes)")
        if moving < 3 { shoot("still-\(Int(Date().timeIntervalSince1970))") }
        return true
    }

    /// Plays across a place in the title, looking as fast as pictures of the
    /// screen can be had: the longest it stood still, and a sheet of what was
    /// seen, for smeared or green frames. A film with a still shot there
    /// stands still by itself, so compare it with the sheet.
    private func across(_ place: Double) -> Bool {
        guard seek(to: max(0, place - 14)), let from = clock() else { return false }
        let asked = Date()
        let lead = place - from.at
        guard lead > 0, lead < 60 else { say("landed \(Int(lead)) s before it: not waiting"); return false }
        Thread.sleep(forTimeInterval: max(0, lead - 3))
        var last: [UInt8]?, moved = Date(), longest = 0.0, longestAt = 0.0, looks = 0
        var kept: [UIImage] = []
        let began = Date()
        while Date().timeIntervalSince(asked) < lead + 5 {
            let image = XCUIScreen.main.screenshot().image
            let at = from.at + Date().timeIntervalSince(asked)
            looks += 1
            if let now = image.cgImage.flatMap(sample(from:)) {
                if let last, zip(last, now).filter({ abs(Int($0) - Int($1)) > 12 }).count <= 12 {
                    let still = Date().timeIntervalSince(moved)
                    if still > longest { longest = still; longestAt = at }
                } else { moved = Date() }
                last = now
            }
            if Double(kept.count) < Date().timeIntervalSince(began) * 3, kept.count < 24,
               let small = image.preparingThumbnail(of: CGSize(width: image.size.width / 2, height: image.size.height / 2)) { kept.append(small) }
        }
        say(String(format: "across %.0f s: %d looks, longest still %.2f s at about %.0f s", place, looks, longest, longestAt))
        if let one = kept.first {
            let columns = 6, w = one.size.width, h = one.size.height
            let sheet = UIGraphicsImageRenderer(size: CGSize(width: w * CGFloat(columns), height: h * CGFloat((kept.count + columns - 1) / columns)))
                .jpegData(withCompressionQuality: 0.7) { _ in
                    for (i, image) in kept.enumerated() { image.draw(at: CGPoint(x: w * CGFloat(i % columns), y: h * CGFloat(i / columns))) }
                }
            let file = "across-\(Int(place)).jpg"
            try? sheet.write(to: folder.appendingPathComponent(file))
            say("picture \(file)")
        }
        return true
    }

    private func sample() -> [UInt8]? {
        XCUIScreen.main.screenshot().image.cgImage.flatMap(sample(from:))
    }

    private func sample(from shot: CGImage) -> [UInt8]? {
        let size = (wide: 160, tall: 90)
        let w = CGFloat(shot.width), h = CGFloat(shot.height)
        // A band across the middle, inside a 16:9 or wider picture either way up.
        let tall = min(h * 0.7, w * 9 / 16 * 0.7)
        guard let crop = shot.cropping(to: CGRect(x: w * 0.1, y: (h - tall) / 2, width: w * 0.8, height: tall)) else { return nil }
        var points = [UInt8](repeating: 0, count: size.wide * size.tall)
        let drawn = points.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: size.wide, height: size.tall, bitsPerComponent: 8,
                                          bytesPerRow: size.wide, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: size.wide, height: size.tall))
            return true
        }
        return drawn ? points : nil
    }

    /// `auto`, `downloaded`, `original`, or a bitrate. Says yes to "Switch to
    /// streaming?" when leaving a download.
    private func chooseQuality(_ key: String) -> Bool {
        let option = any("player.quality.option.\(key)")
        guard openCard("player.pill.quality", showing: any("player.quality.option.auto")), option.waitForExistence(timeout: 2) else {
            say("no \(key) in the card; it has:"); names("player.quality.option"); return false
        }
        if !option.isHittable, clear() { any("player.card.close").swipeUp() }
        guard tap(option, "quality \(key)") else { return false }
        // An alert's button is in the tree twice, once inside the other.
        let stream = app.alerts.buttons.matching(NSPredicate(format: "label == 'Stream'")).firstMatch
        if stream.waitForExistence(timeout: 2) { return tap(stream, "Stream, in Switch to streaming?") }
        return true
    }

    /// Faded controls are still in the tree in a release build, and nothing
    /// says they are faded: a tap on one goes to the picture and brings them
    /// up. So when nothing opens, the same tap again straight away.
    private func openCard(_ button: String, showing thing: XCUIElement) -> Bool {
        guard showControls() else { return false }
        for _ in 0..<3 {
            guard tap(any(button), button) else { return false }
            if thing.waitForExistence(timeout: 1.2) { return true }
        }
        say("nothing opened"); return false
    }

    private func closePlayer() -> Bool {
        // The controls can fade between being seen and being tapped.
        for _ in 0..<5 {
            guard showControls(), tap(any("player.top.back"), "Close") else { return !picture.exists }
            for _ in 0..<4 where picture.exists { Thread.sleep(forTimeInterval: 0.4) }
            if !picture.exists { return true }
        }
        say("the player did not close"); return false
    }

    // MARK: Downloads

    /// `<item id> <quality as the menu says it>`. Never answers a question
    /// about space, and never replaces a copy that is already there.
    private func download(_ arg: String) -> Bool {
        let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { say("download <item id> <quality>"); return false }
        guard openItem(parts[0]) else { return false }
        let button = any(Self.downloadName)
        guard button.waitForExistence(timeout: 15) else { say("no Download button"); return false }
        guard button.label.localizedCaseInsensitiveCompare("Download") == .orderedSame else {
            say("left alone, the button says \(button.label)"); return true
        }
        guard tap(button, "Download") else { return false }
        let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", parts[1])).firstMatch
        guard choice.waitForExistence(timeout: 5) else { say("no \(parts[1]) in the menu; it has:"); names("Mbps"); return false }
        say("choosing \(choice.label)")
        guard clear() else { return false }
        choice.tap()
        return true
    }

    /// `<item id> <seconds>`: the Download menu held open while the title
    /// comes down, then one tap on Stop Downloading, which has to count.
    /// It ends the download, so only for one a test began.
    private func heldMenu(_ arg: String) -> Bool {
        let parts = arg.split(separator: " ").map(String.init)
        guard let id = parts.first else { say("held <item id> <seconds>"); return false }
        guard openItem(id) else { return false }
        let button = any(Self.downloadName)
        guard button.waitForExistence(timeout: 10), button.label.hasPrefix("Downloading") else {
            say("not downloading, so nothing to hold open: \(button.exists ? button.label : "no button")"); return false
        }
        let stop = app.buttons.matching(NSPredicate(format: "label == 'Stop Downloading'")).firstMatch
        guard tap(button, "the Download menu"), stop.waitForExistence(timeout: 5) else { say("the menu did not open"); return false }
        let hold = parts.count > 1 ? Double(parts[1]) ?? 12 : 12
        Thread.sleep(forTimeInterval: hold)
        guard stop.exists, button.label.hasPrefix("Downloading") || !button.exists else { say("it finished before the tap: use a longer title"); return false }
        guard clear() else { return false }
        stop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        for _ in 0..<20 where stop.exists { Thread.sleep(forTimeInterval: 0.25) }
        say(stop.exists ? "FIRST TAP LOST after \(Int(hold)) s" : "first tap counted after \(Int(hold)) s")
        return true
    }

    static let downloadName = "detail.action.download"

    private func rows() {
        names("downloads.")
    }
}
