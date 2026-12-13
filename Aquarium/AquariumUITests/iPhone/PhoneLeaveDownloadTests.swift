//  Leaving a download for a stream from the server: the picture has to come
//  with the sound. Reported 2026-12-12: from Auto (Downloaded) to another
//  quality, the sound played on under a picture that stood still until
//  playback was paused and started again. The fixtures have a clock burnt in,
//  so a picture that plays is never the same twice.
//
//  Through the switch proxy (PhoneProxySupport.swift), so the stream can be
//  made slow to open: the QA server answers at once, and then nothing showed.

#if os(iOS)
import XCTest

final class PhoneLeaveDownloadTests: PhoneProxyTestCase {
    /// `opening`: how long the stream is held up before it can start.
    private func leaveDownload(_ key: String, for quality: String, opening: TimeInterval = 0) throws {
        launchThroughProxy()
        try leave(key, for: quality, opening: opening)
        wipeDownloads()
    }

    private func leave(_ key: String, for quality: String, opening: TimeInterval = 0) throws {
        let api = try self.api
        let film = try queueFilm(key)
        openDownloads()
        let card = any(TestID.Downloads.filmCard(film.id))
        card.waitToExist(180)
        heldMenu(on: card, item: TestID.Downloads.filmCardPlay(film.id)).tap()
        app.element(TestID.Player.root).waitToExist(30)
        XCTAssertTrue(pictureMoves(within: 20), "the download's picture stands still")
        openPill("quality")
        app.button(TestID.Player.qualityOption(quality)).tapNow(10)
        let stream = any(TestID.Player.streamSwitchConfirm)
        stream.waitToExist(10)
        if opening > 0 { PhoneProxy.slow(200_000, matching: "/Videos/") }
        stream.tapNow(10)
        if opening > 0 {
            Thread.sleep(forTimeInterval: opening)
            PhoneProxy.unslow()
        } else {
            XCTAssertTrue(eventually(timeout: 60) { PhoneSessions.current(api, film.id)?.positionSeconds ?? 0 > 0 }, "the stream never started")
        }
        // Well inside the time the stream took to open: the picture used to
        // stand still for about as long again.
        let moved = pictureMoves(within: 10)
        attachScreenshot("after leaving the download (\(key), \(quality))")
        XCTAssertTrue(moved, "the stream plays with its picture standing still")
        closePlayer()
    }

    /// mpv plays the download, AVPlayer the stream.
    func testLeavingAnMKVDownloadForASmallerStreamKeepsThePictureMoving() throws {
        try leaveDownload("film.long_multitrack", for: "2500000")
    }

    /// AVPlayer plays both.
    func testLeavingAnMP4DownloadForASmallerStreamKeepsThePictureMoving() throws {
        try leaveDownload("film.long_direct", for: "2500000")
    }

    /// DTS and TrueHD are mpv's when they are streamed, and AVPlayer's as
    /// the packages they are downloaded as.
    func testLeavingADTSDownloadForASmallerStreamKeepsThePictureMoving() throws {
        try leaveDownload("film.dts_mkv", for: "2500000")
    }

    /// mpv's picture layer, and the clock its frames are stamped with, serve
    /// one title after another: what the first left running is in front of
    /// the second.
    func testLeavingASecondDownloadForAStreamKeepsThePictureMoving() throws {
        launchThroughProxy()
        try leave("film.dts_mkv", for: "2500000")
        tab("Home")
        try leave("film.truehd_mkv", for: "2500000")
        wipeDownloads()
    }

    /// What an original is more often than the plain fixtures: HEVC, ten bits
    /// and HDR, left for an ordinary H.264 stream.
    func testLeavingAnHDRDownloadForASmallerStreamKeepsThePictureMoving() throws {
        try leaveDownload("film.hdr10_mp4", for: "2500000")
    }

    func testLeavingAnHLGDownloadForASmallerStreamKeepsThePictureMoving() throws {
        try leaveDownload("film.hlg_mkv", for: "2500000")
    }

    func testLeavingAnMP4DownloadForASlowOriginalKeepsThePictureMoving() throws {
        try leaveDownload("film.long_direct", for: TestID.Player.qualityOriginalKey, opening: 25)
    }

    /// Three looks at the picture in a row, half a second apart and with the
    /// controls down, each different from the one before.
    private func pictureMoves(within timeout: TimeInterval) -> Bool {
        let controls = app.element(TestID.Player.controls)
        // They stay up some seconds after a change, which is not the
        // picture's time to be charged with.
        _ = eventually(timeout: 15) { !controls.exists }
        var last: [UInt8]?
        var changes = 0
        return eventually(timeout: timeout) {
            guard !controls.exists, let now = self.pictureSample() else { last = nil; changes = 0; return false }
            if let last {
                let different = zip(last, now).filter { abs(Int($0) - Int($1)) > 24 }.count
                changes = different > 12 ? changes + 1 : 0
            }
            last = now
            Thread.sleep(forTimeInterval: 0.5)
            return changes >= 3
        }
    }

    /// The middle of the screen, where a 16:9 picture is, in shades of grey.
    private func pictureSample() -> [UInt8]? {
        guard let shot = XCUIScreen.main.screenshot().image.cgImage else { return nil }
        let width = CGFloat(shot.width), height = CGFloat(shot.height)
        let tall = min(height, width * 9 / 16)
        guard let crop = shot.cropping(to: CGRect(x: 0, y: (height - tall) / 2, width: width, height: tall)) else { return nil }
        let size = (wide: 320, tall: 180)
        var pixels = [UInt8](repeating: 0, count: size.wide * size.tall)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: size.wide, height: size.tall, bitsPerComponent: 8, bytesPerRow: size.wide,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: size.wide, height: size.tall))
            return true
        }
        return drawn ? pixels : nil
    }
}
#endif
