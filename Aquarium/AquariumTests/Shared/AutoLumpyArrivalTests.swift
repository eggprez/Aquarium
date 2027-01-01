//  A stream arrives in lumps, and a step down is sized by the fall from one
//  lump to the next.
//
//  Seen on the Apple TV simulator (2027-01-01): a 76 Mbps 4K stream on a line
//  held to a steady 55 Mbps. The player counts a segment into its read-ahead
//  only when the segment is whole, and a six-second segment of that film is
//  60 MB: fetched two at a time on that line, a pair takes seventeen seconds
//  to come in. For those seventeen seconds the read-ahead fell a second a
//  second, exactly as if nothing were arriving, and the step down was sized
//  by that: a twentieth of the film, 3.8 Mbps, and 4K went to 480p on a line
//  that carries 1440p twice over. The same arithmetic fits the real Apple TV
//  of 2026-12-31, whose steps went to 720p and 480p.
//
//  So where the read-ahead has been coming in lumps, what the line is short by
//  is read from one lump's top to the next, not inside one. A lump that is
//  overdue is a line that has changed, and the fall is read as it stands.

import XCTest
@testable import Aquarium

@MainActor
final class AutoLumpyArrivalTests: XCTestCase {
    private var now = Date(timeIntervalSinceReferenceDate: 0)

    /// A stream of `needed` bits a second in segments of `segment` seconds,
    /// `side` of them fetched side by side, played a second at a time. The
    /// read-ahead counts a segment when the whole of it is in.
    private struct Stream {
        var needed: Double
        var segment: Double = 6
        var side = 1
        /// The most the player holds ahead: past it, it fetches at the pace
        /// the picture plays.
        var most: Double = 30
        /// Seconds of the stream fetched, and played.
        var fetched: Double = 0
        var played: Double = 0

        /// What is whole: fetched in groups of `side` segments.
        var whole: Double {
            let group = segment * Double(side)
            return (fetched / group).rounded(.down) * group
        }

        var runway: Double { max(whole - played, 0) }

        /// One second on a line carrying `share` of the stream.
        mutating func tick(share: Double) {
            let room = max(played + most + segment * Double(side) - fetched, 0)
            fetched += min(share, room)
            played += 1
        }
    }

    private func policy(top: Int, topNeed: Int? = nil, mpv: Bool) -> AdaptiveQuality {
        let policy = AdaptiveQuality()
        policy.clock = { [unowned self] in self.now }
        policy.handOverRunway = mpv ? AdaptiveQuality.handOverRunwayMPV : AdaptiveQuality.handOverRunwayAV
        policy.begin(inherited: false, ceiling: nil, powerCap: nil, top: top, topNeed: topNeed, checks: true)
        policy.noteOpened()
        return policy
    }

    /// Plays `stream` for up to `seconds` on a line carrying `share` of it,
    /// and returns the first move the policy makes. `reads` is whether the
    /// engine says what the line carries: mpv's way for a playlist, only
    /// with under fifteen seconds in hand.
    private func play(_ policy: AdaptiveQuality, _ stream: inout Stream, at bitrate: Int, share: Double,
                      for seconds: Int, reads: Bool, readingShare: Double = 1) -> AdaptiveQuality.Decision? {
        for _ in 0..<seconds {
            stream.tick(share: share)
            now += 1
            let reading: Double? = reads && share < 1 && stream.runway < 15
                ? stream.needed * share * readingShare : nil
            policy.sample(position: stream.played, buffered: stream.played + stream.runway, paused: false,
                          buffering: false, droppedFrames: nil, throughput: reading, needed: stream.needed,
                          throughputIsFresh: reading != nil, runwayCap: stream.most)
            if let decision = policy.decide(currentBitrate: bitrate, measured: reading) { return decision }
        }
        return nil
    }

    // MARK: The film of the report

    /// 76 Mbps, two segments fetched side by side, up to thirty seconds held.
    private var heavy: Stream { Stream(needed: 76_000_000, side: 2) }

    func testASteadyLineTwoThirdsOfAHeavyFilmStepsDownOneRungAndNotFive() throws {
        let policy = policy(top: 36_000_000, topNeed: 88_800_000, mpv: true)
        var stream = heavy
        // Four minutes on an open line: it fills, and sits there.
        XCTAssertNil(play(policy, &stream, at: 36_000_000, share: 3, for: 240, reads: true))
        // The line falls to 55 Mbps and stays there.
        let decision = try XCTUnwrap(play(policy, &stream, at: 36_000_000, share: 55.0 / 76, for: 240, reads: true))
        XCTAssertTrue(decision.isDrop)
        XCTAssertEqual(decision.bitrate, 20_000_000, "1440p: the line carries it twice over")
        let sizedBy = try XCTUnwrap(decision.throughput)
        XCTAssertGreaterThan(sizedBy, 40_000_000, "by what the line carries, not by the fall inside one lump")
        XCTAssertLessThan(sizedBy, 60_000_000)
    }

    func testAReadingOfOneSegmentDoesNotSizeAStepTheLumpsHaveMeasured() throws {
        // mpv reads one segment and fetches the next beside it: its reading
        // is of the one. 13 Mbps, on a line bringing in 55.
        let policy = policy(top: 36_000_000, topNeed: 88_800_000, mpv: true)
        var stream = heavy
        XCTAssertNil(play(policy, &stream, at: 36_000_000, share: 3, for: 240, reads: true))
        let decision = try XCTUnwrap(play(policy, &stream, at: 36_000_000, share: 55.0 / 76, for: 240, reads: true,
                                          readingShare: 0.25))
        XCTAssertEqual(decision.bitrate, 20_000_000)
        XCTAssertGreaterThan(try XCTUnwrap(decision.throughput), 40_000_000)
        XCTAssertTrue(decision.sizing.contains("between lumps"), decision.sizing)
        XCTAssertTrue(decision.sizing.contains("left out"), decision.sizing)
    }

    func testTheSameFilmOnALineThatAllButDiesStillGoesAllTheWayDown() throws {
        let policy = policy(top: 36_000_000, topNeed: 88_800_000, mpv: true)
        var stream = heavy
        XCTAssertNil(play(policy, &stream, at: 36_000_000, share: 3, for: 240, reads: true))
        // A twentieth of the film: the next lump is minutes away.
        let decision = try XCTUnwrap(play(policy, &stream, at: 36_000_000, share: 0.05, for: 240, reads: true))
        XCTAssertTrue(decision.isDrop)
        XCTAssertEqual(decision.bitrate, 2_500_000)
    }

    // MARK: An engine that says nothing of the line

    func testWithNoReadingALineCarryingHalfIsSizedAtHalfAndNotATwentieth() throws {
        // A 16 Mbps 1080p stream, a segment at a time, on 8 Mbps.
        let policy = policy(top: 16_000_000, mpv: false)
        var stream = Stream(needed: 16_000_000)
        XCTAssertNil(play(policy, &stream, at: 16_000_000, share: 3, for: 240, reads: false))
        let decision = try XCTUnwrap(play(policy, &stream, at: 16_000_000, share: 0.5, for: 240, reads: false))
        XCTAssertTrue(decision.isDrop)
        XCTAssertEqual(decision.bitrate, 5_000_000, "8 Mbps carries 720p")
    }

    func testWithNoReadingALineThatDiesIsStillSizedByTheFallItself() throws {
        let policy = policy(top: 16_000_000, mpv: false)
        var stream = Stream(needed: 16_000_000)
        XCTAssertNil(play(policy, &stream, at: 16_000_000, share: 3, for: 240, reads: false))
        let decision = try XCTUnwrap(play(policy, &stream, at: 16_000_000, share: 0.02, for: 240, reads: false))
        XCTAssertTrue(decision.isDrop)
        XCTAssertEqual(decision.bitrate, 2_500_000)
    }

    // MARK: A stream that does not come in lumps

    func testAReadAheadThatFallsSmoothlyIsReadAsItAlwaysWas() throws {
        // A plain file: bytes, not segments. Half a second a second.
        let policy = policy(top: 16_000_000, mpv: false)
        var runway = 30.0, position = 0.0
        var decision: AdaptiveQuality.Decision?
        for second in 0..<400 where decision == nil {
            now += 1
            position += 1
            if second >= 240 { runway = max(runway - 0.5, 0) }
            policy.sample(position: position, buffered: position + runway, paused: false, buffering: false,
                          droppedFrames: nil, throughput: nil, needed: 16_000_000, throughputIsFresh: false)
            decision = policy.decide(currentBitrate: 16_000_000)
        }
        let made = try XCTUnwrap(decision)
        XCTAssertTrue(made.isDrop)
        XCTAssertEqual(made.bitrate, 5_000_000, "half of 16 Mbps, as before")
    }
}
