//  The speed check's three judgements: what counts as home, which stream a
//  measured speed carries, and which episode may reuse the last one's speed.

import XCTest
@testable import Aquarium

final class SpeedCheckTests: XCTestCase {
    // MARK: Home

    func testPrivateLoopbackAndLinkLocalAddressesAreHome() {
        for host in ["192.168.1.20", "10.0.0.5", "172.20.1.1", "127.0.0.1", "169.254.3.4",
                     "::1", "[fe80::1]", "fd12:3456::1", "nas.local", "localhost"] {
            XCTAssertTrue(SpeedCheck.isHomeAddress(host), host)
        }
    }

    func testPublicAndTailscaleAddressesAreNotHome() {
        for host in ["8.8.8.8", "172.32.0.1", "100.101.102.103", "2001:db8::1", "jellyfin.example.com"] {
            XCTAssertFalse(SpeedCheck.isHomeAddress(host), host)
        }
    }

    // MARK: What fits

    private func source(bitrate: Int?) -> MediaSource {
        var s = MediaSource(Container: "mkv")
        s.Bitrate = bitrate
        return s
    }

    func testFileThatFitsPlaysAsItIs() {
        // 10 Mbps measured, 7 to spend: a 6 Mbps file goes untouched.
        XCTAssertNil(Quality.fitting(10_000_000, source: source(bitrate: 6_000_000)))
    }

    func testFileTooBigGetsTheHighestRungThatFits() {
        // 3.2 Mbps measured, 2.24 to spend: nothing fits, so the smallest.
        XCTAssertEqual(Quality.fitting(3_200_000, source: source(bitrate: 7_700_000)), 2_500_000)
        // 8 Mbps measured, 5.6 to spend: 720p.
        XCTAssertEqual(Quality.fitting(8_000_000, source: source(bitrate: 20_000_000)), 5_000_000)
        // 30 Mbps measured, 21 to spend: 1440p.
        XCTAssertEqual(Quality.fitting(30_000_000, source: source(bitrate: 40_000_000)), 20_000_000)
    }

    func testUnknownFileOnAFastLinkPlaysAsItIs() {
        XCTAssertNil(Quality.fitting(100_000_000, source: nil))
        XCTAssertEqual(Quality.fitting(10_000_000, source: nil), 5_000_000)
    }

    // MARK: The next episode

    private func episode(_ id: String, series: String = "s", season: Int, episode: Int) -> BaseItem {
        var item = try! JSONDecoder().decode(BaseItem.self, from: Data(#"{"Id":"\#(id)"}"#.utf8))
        item.SeriesId = series
        item.ParentIndexNumber = season
        item.IndexNumber = episode
        return item
    }

    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testNextInSeasonAndFirstOfNextSeasonFollow() {
        let memory = SpeedMemory(item: episode("a", season: 1, episode: 5), bitsPerSecond: 4e6, interface: .wifi, at: start)
        XCTAssertTrue(memory.isFollowed(by: episode("b", season: 1, episode: 6), interface: .wifi, at: start))
        XCTAssertTrue(memory.isFollowed(by: episode("c", season: 2, episode: 1), interface: .wifi, at: start))
    }

    func testAnythingElseIsCheckedAfresh() {
        let memory = SpeedMemory(item: episode("a", season: 1, episode: 5), bitsPerSecond: 4e6, interface: .wifi, at: start)
        // Skipped ahead, went back, another series.
        XCTAssertFalse(memory.isFollowed(by: episode("b", season: 1, episode: 7), interface: .wifi, at: start))
        XCTAssertFalse(memory.isFollowed(by: episode("c", season: 1, episode: 4), interface: .wifi, at: start))
        XCTAssertFalse(memory.isFollowed(by: episode("d", series: "t", season: 1, episode: 6), interface: .wifi, at: start))
        // Moved to cellular, or came back much later.
        XCTAssertFalse(memory.isFollowed(by: episode("b", season: 1, episode: 6), interface: .cellular, at: start))
        XCTAssertFalse(memory.isFollowed(by: episode("b", season: 1, episode: 6), interface: .wifi,
                                         at: start.addingTimeInterval(SpeedCheck.memoryLifetime + 1)))
    }

    func testCarriedMemoryFollowsOnFromTheNewEpisode() {
        let memory = SpeedMemory(item: episode("a", season: 1, episode: 5), bitsPerSecond: 4e6, interface: .wifi, at: start)
            .carried(to: episode("b", season: 1, episode: 6))
        XCTAssertEqual(memory.itemId, "b")
        XCTAssertEqual(memory.at, start)
        XCTAssertTrue(memory.isFollowed(by: episode("c", season: 1, episode: 7), interface: .wifi, at: start))
    }

    // MARK: Reading the test download

    /// Chunks of `bytes` every `every` seconds from `from` to `to`.
    private func chunks(_ bytes: Int, every: Double, from: Double, to: Double) -> [SpeedCheck.Chunk] {
        stride(from: from, through: to, by: every).map { SpeedCheck.Chunk(at: $0, bytes: bytes) }
    }

    func testASteadyLineReadsAsItsSpeed() {
        // 125 kB every 0.1 s is 10 Mbps.
        let rate = SpeedCheck.rate(of: chunks(125_000, every: 0.1, from: 0.1, to: 1.5))
        XCTAssertEqual(rate ?? 0, 10_000_000, accuracy: 300_000)
    }

    func testASlowStartIsLeftOutOfTheReading() {
        // A far server: the first 0.3 s trickles while the connection gets going.
        let start = chunks(10_000, every: 0.1, from: 0.1, to: 0.3)
        let rest = chunks(125_000, every: 0.1, from: 0.4, to: 1.5)
        let rate = SpeedCheck.rate(of: start + rest) ?? 0
        XCTAssertEqual(rate, 10_000_000, accuracy: 500_000)
        let average = Double((start + rest).reduce(0) { $0 + $1.bytes }) * 8 / 1.5
        XCTAssertLessThan(average, 9_000_000, "a plain average reads it low")
    }

    func testOneLumpDoesNotSwayTheMedian() {
        var all = chunks(125_000, every: 0.1, from: 0.1, to: 1.5)
        all.insert(SpeedCheck.Chunk(at: 0.95, bytes: 2_000_000), at: 9)
        XCTAssertEqual(SpeedCheck.rate(of: all) ?? 0, 10_000_000, accuracy: 1_000_000)
    }

    func testSparseChunksOnASlowLineAreSpreadAcrossTheirSlices() {
        // 64 kB every 0.4 s, about 1.3 Mbps: most slices fall between chunks.
        let rate = SpeedCheck.rate(of: chunks(64_000, every: 0.4, from: 0.4, to: 3.0)) ?? 0
        XCTAssertEqual(rate, 1_280_000, accuracy: 200_000)
    }

    func testADownloadOverTooSoonForSlicesIsOneAverage() {
        // A very fast line: all 8 MB inside 0.6 s.
        let fast = chunks(1_000_000, every: 0.075, from: 0.075, to: 0.6)
        XCTAssertNotNil(SpeedCheck.rate(of: fast))
        // Over before the warm-up was.
        let faster = chunks(1_000_000, every: 0.025, from: 0.025, to: 0.2)
        let expected = Double(faster.count * 1_000_000) * 8 / faster.last!.at
        XCTAssertEqual(SpeedCheck.rate(of: faster) ?? 0, expected, accuracy: 1)
    }

    func testNothingToGoOnIsNil() {
        XCTAssertNil(SpeedCheck.rate(of: []))
    }

    // MARK: A line too fast for the first download (2026-12-23)

    /// 8 MB read for a second and a half shows 42.7 Mbps at most. A download
    /// that was all in before then is followed by one longer one.
    func testADownloadThatFinishedEarlyIsFollowedByALongerOne() {
        XCTAssertEqual(SpeedCheck.firstBytes, 8_000_000)
        XCTAssertEqual(SpeedCheck.longerBytes, 50_000_000)
        XCTAssertTrue(SpeedCheck.wantsLongerRead(done: true, seconds: 0.4, bytes: 7_900_000, asked: SpeedCheck.firstBytes))
        XCTAssertTrue(SpeedCheck.wantsLongerRead(done: true, seconds: 1.49, bytes: 7_900_000, asked: SpeedCheck.firstBytes))
    }

    /// A slow or ordinary line is read exactly as before: it is still
    /// reading at a second and a half, or has only just finished.
    func testASlowOrOrdinaryLineIsReadOnce() {
        let first = SpeedCheck.firstBytes
        // 30 Mbps: 5.6 MB in by 1.5 s, cut off there, not done.
        XCTAssertFalse(SpeedCheck.wantsLongerRead(done: false, seconds: 1.5, bytes: 5_600_000, asked: first))
        // 3 Mbps, read for three seconds.
        XCTAssertFalse(SpeedCheck.wantsLongerRead(done: false, seconds: 3, bytes: 1_100_000, asked: first))
        // All in, but not early.
        XCTAssertFalse(SpeedCheck.wantsLongerRead(done: true, seconds: 1.5, bytes: 7_900_000, asked: first))
        XCTAssertFalse(SpeedCheck.wantsLongerRead(done: true, seconds: 2.2, bytes: 7_900_000, asked: first))
    }

    /// A download that ended early because it failed says nothing about
    /// the line, and the longer one is never itself followed by another.
    func testAFailedDownloadOrTheLongerOneIsNotFollowed() {
        XCTAssertFalse(SpeedCheck.wantsLongerRead(done: true, seconds: 0.2, bytes: 300_000, asked: SpeedCheck.firstBytes))
        XCTAssertFalse(SpeedCheck.wantsLongerRead(done: true, seconds: 0.2, bytes: 0, asked: SpeedCheck.firstBytes))
        XCTAssertFalse(SpeedCheck.wantsLongerRead(done: true, seconds: 0.5, bytes: 49_900_000, asked: SpeedCheck.longerBytes))
    }

    /// The whole check stays under about three seconds: the first download
    /// ended before `shortRead`, and the longer one is read for `shortRead`
    /// at most on a line that fast (it reads far over `slowLine`).
    func testTheTwoReadsTogetherStayUnderThreeSeconds() {
        XCTAssertLessThanOrEqual(SpeedCheck.shortRead * 2, 3)
        // The slowest line that is given the longer read still can't finish
        // it inside the read: the figure comes from a full second and a half.
        let slowestBitsPerSecond = Double(SpeedCheck.firstBytes) * 8 / SpeedCheck.shortRead
        XCTAssertGreaterThan(slowestBitsPerSecond, SpeedCheck.slowLine)
        XCTAssertLessThan(slowestBitsPerSecond * SpeedCheck.shortRead / 8, Double(SpeedCheck.longerBytes))
    }
}
