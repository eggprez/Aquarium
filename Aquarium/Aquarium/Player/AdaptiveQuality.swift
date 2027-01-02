//  Adaptive quality: move the stream down a rung when the connection or the
//  device stops keeping up, and back up when it recovers.
//
//  A direct port of adaptive.ts. The signals it watches are different — mpv
//  reported cache stalls and dropped frames over an IPC socket, AVFoundation
//  through `AVPlayerItemAccessLog` and the buffer-empty flag — but the policy
//  is the same one, thresholds included. The engine behind the player reads
//  those signals now and hands them in through `sample`, so nothing here is
//  tied to a particular one.
//
//  Three rules move it down: repeated stalls, or one long one; frames being
//  dropped, which buffering can't fix; and, before either, a read-ahead that
//  keeps shrinking while less arrives than the stream needs — caught while
//  there is still picture in hand, so the switch is handed over rather than
//  cut over. A stream opened at a rung nobody chose and no speed check
//  fitted is judged while it opens, before there is a picture to stall
//  (`judgesOpening`), and through its first seconds of picture, where a
//  stall is not waited out (`openedJudged`). Going up, where the speed check is on, a short check after a
//  clean minute and a quarter says how far the line can climb; without it a
//  long clean stretch climbs one rung blind, unless a fresh reading of the
//  line says the rung won't fit. A rung that failed on the way up is held off
//  for ten minutes, then twenty, then forty: long enough not to spend the
//  evening rediscovering it, short enough that a line that lurched once isn't
//  held at 480p for the rest of the film.

import Foundation

@MainActor
final class AdaptiveQuality {
    struct Decision: Sendable {
        var bitrate: Int?
        var message: String
        var isDrop: Bool
        /// The cause in a few words, for the badge that announces a move.
        var reason: String
        /// The connection speed a stall step-down was sized by, for the
        /// next episode to remember.
        var throughput: Double? = nil
        /// Which of its figures a step down was sized by, for the log: the
        /// engine's readings, what the read-ahead's fall showed (and the
        /// lumps that was read from), what came in while a picture stood.
        var sizing: String = ""
    }

    /// Quality.choices runs best-first: index 0 is direct play, the last entry
    /// is the smallest stream on offer. "Down" is therefore a higher index.
    private var lowest: Int { Quality.choices.count - 1 }

    /// Stalls this close together mean the stream, not a blip.
    private let stallWindow: TimeInterval = 60
    private let stallsToDrop = 2
    private let sameStall: TimeInterval = 5
    /// One stall this long is damning on its own — nobody waits it out twice.
    private let longStall: TimeInterval = 8
    /// The same, for the player's log.
    var longStallSeconds: TimeInterval { longStall }
    /// Every stream buffers as it opens; that isn't evidence of anything.
    /// (Of one opened too big it is: see `openedJudged`.)
    private let startupGrace: TimeInterval = 15
    /// After a switch of our own, say nothing until the new stream has settled.
    private let switchCooldown: TimeInterval = 45
    /// A rung the user picked by hand is left alone for this long.
    ///
    /// Switching quality makes the server open a fresh transcode and seek it to
    /// the current position, and the first stretch of one is rough however good
    /// the connection is. Judged on that, a deliberate move up the ladder was
    /// condemned almost immediately and walked back down — which is not
    /// adapting to the connection, it is overruling the person watching.
    private let manualGrace: TimeInterval = 90
    /// A seek empties the buffer, so the stall that follows is our own doing.
    /// Counted from the seek, and again from the moment the picture comes back
    /// after it: the buffer is still thin for a while once it does.
    private let seekGrace: TimeInterval = 12
    /// The refill a seek causes is not judged as a long stall unless it goes
    /// on this long. Skipping faster than the stream can buffer is ordinary
    /// use, and on a transcode every jump outside the buffer waits for the
    /// server to restart the encode at the new spot. The grace above only
    /// covered when such a stall *began*; it was then timed from its start,
    /// and as the grace ran out the same refill was read as an eight-second
    /// stall and the quality dropped.
    private let seekRefillLimit: TimeInterval = 30
    /// Position running this far ahead of the clock between two samples is a
    /// jump. Measured against elapsed time rather than as a bare delta: a
    /// stalled stream stands still while the clock moves, and that must not read
    /// as a seek — it's the very thing being watched for.
    private let seekJump: Double = 5
    /// Dropped frames are counted per window rather than in total: a handful
    /// over an hour is normal, the same number in twenty seconds is a slideshow.
    private let dropWindow: TimeInterval = 20
    private let dropsToDrop = 120
    /// Read-ahead that counts as comfortable, in seconds of video.
    private let healthyRunway: Double = 12
    /// How long it has to stay comfortable before trying a better rung.
    private let upshiftAfter: TimeInterval = 5 * 60
    /// A blind climb a fresh reading said no to is looked at again this
    /// soon: nothing was tried and nothing failed, so there is no hold to
    /// serve, only a line to look at again once it has had time to change.
    private let blindRetry: TimeInterval = 60
    /// What the line is carrying, from the last sample, where the engine's
    /// reading is fresh; nil where it has none or it has gone stale. Only
    /// ever a reason not to climb blind — see `decide`.
    private var freshReading: Double?
    /// A stall this soon after moving up means the rung is out of reach.
    private let upshiftProbation: TimeInterval = 90
    /// A top that takes more than its rung and gives ground this soon after
    /// it was opened is out of reach too, for the title: the grace a pick
    /// is given can hold the step down off for a minute and a half, so the
    /// probation's ninety seconds would miss it.
    private let heavyTopTrial: TimeInterval = 180
    /// How long a rung that failed that way is held off: longer each time.
    /// The climb is the one move nobody needs: three in one film were given
    /// up on the way, each with the line carrying two streams for most of a
    /// minute first (2026-12-11, from 300 s).
    private let holdTimes: [TimeInterval] = [600, 1200, 2400]
    /// The share of what a reading says a climb may be sized by, on top of
    /// `SpeedCheck.headroom`: while it is made the line carries the new
    /// stream beside the old, and it is what the line does for the rest of
    /// the film that counts. An opening and a step down still go by the
    /// headroom alone.
    private static let climbShare = 0.75
    private var holds = 0
    /// The best rung the climb may reach until `until`.
    private var hold: (index: Int, until: Date)?
    /// The climb last decided: the rung it left and the rung it asked for.
    /// Until its stream is off probation (or never came), the rung it left
    /// is the one known to play on this line, and is where a climb that
    /// fails goes back to.
    private var climb: (from: Int, to: Int)?
    /// A top that takes more than its rung (`topNeed`) and failed when it
    /// was climbed to: left alone for the rest of the title. A file of 87
    /// Mbps was tried again ten minutes after the first climb to it was
    /// given up, on one short speed check, and the picture stood for half
    /// a minute (an Apple TV, 2026-12-31). The rungs under it are a fifth
    /// of its size, so nothing they show says it would go better later.
    private var topGivenUp = false

    // The early step down: a read-ahead running out with the picture still
    // moving. Down by `drainBy` or more over at least `drainSettle`, less
    // arriving than `drainDeficit` of what the stream needs, and either
    // under `lowRunway` seconds or falling fast enough to be empty inside
    // `handOverRunway` — so a seek's thin buffer or a server that is merely
    // slow to start a segment doesn't count, and a line that falls off a
    // cliff is caught while a 40-second read-ahead still has enough picture
    // left to hand the switch over. Watching only under ten seconds, for
    // fifteen, a full buffer draining at nearly a second a second had gone
    // before the fifteen were up; one draining slowly on a line just short
    // of the stream was caught with three seconds left. Both were stalls.
    //
    // And a read-ahead that isn't falling but never gets off the floor:
    // under `lowRunway` for `lowStuck` straight, on a line without
    // `refillMargin` over what the stream needs to build it back up. A line
    // carrying the stream's own rate held one at four seconds for a minute,
    // and the next dip was a stall. One climbing back up isn't stuck.
    private let lowRunway: Double = 10
    /// Where the engine's read-ahead is a size in bytes, the seconds it can
    /// hold of the stream playing (`PlaybackEngine.runwayCap`): "low" and
    /// "healthy" are then no more than these shares of that. A 64 MiB cache
    /// holds six seconds of an 87 Mbps film; full, it is neither low nor
    /// short of healthy, and by the plain figures it was both for good.
    private var runwayCap: Double?
    private let lowShare = 0.6
    private let healthyShare = 0.75
    private var lowFloor: Double { runwayCap.map { min(lowRunway, $0 * lowShare) } ?? lowRunway }
    private var healthyFloor: Double { runwayCap.map { min(healthyRunway, $0 * healthyShare) } ?? healthyRunway }
    /// The read-ahead reaching to within this of the film's end is the end
    /// in hand, not a read-ahead running down: there is nothing more to
    /// fetch, and no time to line another stream up. A heavy film stepped
    /// down "Connection slowed" fourteen seconds from its end with the last
    /// of it already fetched (2027-01-01).
    private let endSlack: Double = 8
    private let drainBy: Double = 2
    private let drainSettle: TimeInterval = 5
    /// Longer for an engine whose new stream takes longer to line up: mpv's
    /// reader fetches a playlist's first two segments before the place, and
    /// on a 4 Mbps line a 480p stream took 15 s to be ready — asked for with
    /// ten seconds in hand, the picture stood for five (2026-12-11). Set as
    /// an engine becomes the one playing (`PlayerModel.configure`).
    var handOverRunway: TimeInterval = AdaptiveQuality.handOverRunwayAV
    private let drainDeficit = 1.0
    /// How steeply the read-ahead must fall, in seconds a second, to be
    /// taken for a slow line when the engine has no reading of it. Above
    /// what a hovering read-ahead wanders by, and no more: a line carrying
    /// three quarters of the file falls a quarter of a second a second,
    /// and stalls all the same.
    private let blindFall = 0.15
    /// And how far down it must have come: clear of where a plain file's
    /// read-ahead hovers on a good line (ten to twelve seconds), and far
    /// enough into the fall that its newest seconds are all fall — caught
    /// at ten, half the window was still hovering and a 4 Mbps line was
    /// read as carrying 9.8.
    private let blindFloor: Double = 8
    /// And by how much of where it stood. A file's read-ahead is so many
    /// bytes, so a heavier file hovers lower — one of 22 Mbps around eight
    /// seconds, where the hover's own wander (a second or two, and as
    /// steep as half a second a second while it lasts) would pass for a
    /// fall by the two rules above.
    private let blindShare = 0.3
    /// What the last steady fall of the read-ahead showed the line carrying.
    private var fallShowed: (at: Date, bitsPerSecond: Double)?
    /// The read-ahead over the last `trailSpan` seconds of steady play.
    private var trail: [(at: Date, runway: Double)] = []
    private let trailSpan: TimeInterval = 6
    /// And over the last `longTrailSpan`, for how soon a read-ahead with
    /// readings of the line will be empty. Long enough that a hole of a few
    /// seconds in a good line, as steep as any fall while it lasts, is
    /// spread thin; short enough that a line gone for good shows at its
    /// full slope, which the fall averaged from when it began does not —
    /// a read-ahead that had eased down for a minute first read as half as
    /// steep as it was, and the step came with half the picture left it
    /// could have had (2026-12-11, Apple TV).
    private var longTrail: [(at: Date, runway: Double)] = []
    private let longTrailSpan: TimeInterval = 20
    private let longTrailSettle: TimeInterval = 15
    private let fallShowedFor: TimeInterval = 60
    /// Where the read-ahead stood just after each of the last few lumps: a
    /// stream arrives a segment at a time, and the read-ahead counts a
    /// segment only when it is whole. Between two lumps it falls a second
    /// a second however much of the next is already in, so on a line
    /// carrying two thirds of a heavy film (six-second segments of 60 MB,
    /// two fetched side by side) it fell for seventeen seconds as if
    /// nothing were arriving, and the step down was sized at a twentieth
    /// of the film: 4K to 480p on a steady 55 Mbps (2027-01-01). What the
    /// line is short by is the fall from one lump to the next. See
    /// `fallBetweenLumps`.
    private var lumps: [(at: Date, runway: Double)] = []
    private let lumpRise: Double = 2.5
    private let lumpsKept = 3
    /// A lump this many times later than the last ones were apart is not
    /// coming like them: the line has changed, and the fall since is read
    /// as it stands.
    private let lumpOverdue = 1.5
    /// Whether `drainShowed` was read from lump to lump. Read that way it
    /// is what came in over the last two lumps, a quarter of a minute of
    /// the line, and the engine's own reading does not size the step
    /// beside it. mpv fetches the next segment beside the one it is
    /// reading and counts only the one, and its readings begin with under
    /// fifteen seconds in hand: the three it had by the step read 22 Mbps
    /// and then 13 on a line bringing in 55 from lump to lump, and 4K
    /// went to 1080p and to 720p where 1440p played (2027-01-01). A line
    /// that goes after the last lump makes the next one overdue
    /// (`lumpOverdue`), and the fall is then read as it stands.
    private var drainReadBetweenLumps = false
    private let lowStuck: TimeInterval = 20
    /// A read-ahead falls a second a second at most, twice that at double
    /// speed, give or take a segment's worth of rounding: past this it was
    /// thrown away rather than played.
    private let vanishRate: Double = 2.5
    private let vanishSlack: Double = 3
    private let refillMargin = 1.2
    private var drainSince: Date?
    /// What the line was carrying as the read-ahead ran down, worked out
    /// from how fast it fell, for sizing the step that follows. The
    /// engine's own readings come a segment at a time, and a segment of a
    /// big stream on a line that has just slowed takes most of the
    /// read-ahead to arrive: the step was sized by a figure from before the
    /// fall, went one rung down to a stream still twice what the line
    /// carried, and stalled again there (2026-12-10).
    private var drainShowed: Double?
    /// How `drainShowed` was worked out, for `Decision.sizing`.
    private var drainNote = ""
    private var drainFrom: Double = 0
    private var lowSince: Date?
    private var lowFrom: Double = 0

    // The checked climb, where the speed check is on (`checks`). A clean
    // `checkAfter` asks for a check; one that finds no room waits longer
    // each time before asking again.
    private let checkAfter: TimeInterval = 75
    private let checkBackoff: [TimeInterval] = [120, 240, 480, 600]
    private var checks = false
    private var failedChecks = 0
    private var nextCheckAt = Date.distantPast
    /// The rung a check found room for, for `decide` to climb to.
    private var climbTarget: Int?
    /// The rung a check after a network change found the line can carry.
    private var downTarget: Int?

    /// Best rung the policy may climb back to — the one the user actually asked
    /// for, lowered permanently when a climb turns out to be beyond the line.
    private var ceiling = 0
    /// The rung the device itself can afford right now, as an index into the
    /// ladder — see `notePower`. Nil when it can afford any of them.
    private var powerCap: Int?
    /// The smallest rung that still sends this stream's file untouched — see
    /// `Quality.untouchedRung`. Anything from direct play down to it is the
    /// same stream, so it is read as this rung.
    private var untouched = 0
    /// The best rung Auto may be at: the transcode at the file's own size
    /// (`Quality.autoTop`). Nothing climbs past it to the original.
    private var top = 0
    /// What the top stream takes off the line where that is more than its
    /// rung says — a heavy file whose own picture is copied
    /// (`Quality.autoTopNeed`). Nothing climbs to the top on a line that
    /// can't carry it.
    private var topNeed: Int?
    private var streamStartedAt = Date.distantPast
    private var lastSwitchAt = Date.distantPast
    /// The last switch was the policy's own climb: a stall in its cooldown
    /// is the climb failing, not a new stream settling, and counts.
    private var lastSwitchWasClimb = false
    /// The last move decided was a step down, until the stream it asked for
    /// begins (or the move turns out not to have been made).
    private var lastDecisionWasDrop = false
    /// The stream playing is one the policy stepped down to. A long stall on
    /// it counts once its start-up grace is over, cooldown or not — see
    /// `settling(forLongStall:)`.
    private var steppedDownTo = false
    /// The step down queued is for one long stall, so `decide` holds it to
    /// the same rule that queued it.
    private var wantDownForLongStall = false
    /// While this is in the future, the rung playing was chosen by hand and the
    /// policy keeps out of it.
    private var manualUntil = Date.distantPast
    private var lastSeekAt = Date.distantPast
    private var lastUpshiftAt: Date?
    private var lastPosition: Double = 0
    private var lastSampleAt: Date?
    private var stallTimes: [Date] = []
    /// When the picture last stalled, or the policy last stepped down or
    /// was told the network changed: the line was not what a speed check
    /// before then said it was. Read by the player for
    /// `ThroughputEstimator.climbable`, which lets two checks in a row
    /// outvote older readings only where none of this came between them. A
    /// seek's refill is not trouble.
    private(set) var troubledAt: Date?
    private var stallSince: Date?
    private var healthySince: Date?
    private var dropSample: (at: Date, frames: Int)?
    /// A stream this policy stepped down to that still has no picture after
    /// this long is itself too big for the connection: the step was one rung
    /// and the line needed three. Waiting it out was two minutes of black.
    private let slowOpening: TimeInterval = 25
    /// Said so once for this stream, and the step it asks for skips the
    /// cooldown the policy's own switch started.
    private var slowOpeningNoted = false

    // The first opening, judged. A stream the policy opened at a rung of
    // its own choosing, with no speed check to fit it to the line, used to
    // be left to open however long that took: on a 3 Mbps line the 1080p
    // stream showed its first picture after 35 seconds, and stalled on to
    // 480p from there. It is watched as it opens instead, two ways. What is
    // arriving is itself a reading of the line: with no picture after
    // `openingJudgedAfter`, and the bytes coming in at a rate that does not
    // carry the stream with the usual headroom, it is reopened once at the
    // rung that rate fits (`noteOpeningReading`). And with no such reading
    // to go by, `slowOpening` holds for it as it does after a step down.
    //
    // Only bytes actually arriving are a reading. A server that is slow to
    // start its encoder on a fast line sends nothing and then a burst, so a
    // look that found nothing arriving starts the count over, and
    // `openingReadingsNeeded` looks in a row must each have found some: the
    // first of a burst may have caught only its start, and reads low. The
    // best of the run says whether the line carries the stream; the middle
    // one sizes the reopen.
    //
    // A line between the two, which carries the stream at its own rate but
    // without that headroom, has the picture nearly there: the first segment
    // takes it no longer than it plays for, and has been coming in since
    // before the judging. The stream to reopen at is a new conversion with
    // no picture for `newStreamTakes`. So the opening is given that long
    // more, and given up only if it is still dark then. A 4K HDR stream
    // resumed after two hours paused was dropped at 8 s with 24 Mbps
    // arriving for a film of 17; it was ready 3 s later, and the 1080p SDR
    // one in its place showed its first picture at 24 s (2027-01-01).
    // Under the stream's own rate there is no such wait: that picture would
    // stop as soon as it had started.
    private(set) var judgesOpening = false
    /// What a stream reopened at another rung takes to show a picture:
    /// 5.5 to 7.5 s on a real server.
    private let newStreamTakes: TimeInterval = 6
    /// While a nearly ready opening is being waited for: how far into the
    /// opening the wait ends, and what the line showed when it began.
    private var nearlyReady: (until: TimeInterval, showed: Double)?
    var waitsForNearlyReady: Bool { nearlyReady != nil }
    /// Off where no stream would be reopened, and the reading itself is
    /// what is wanted (`ConnectionWatch`).
    var weighsNewStream = true
    private let openingJudgedAfter: TimeInterval = 8
    private let openingReadingsNeeded = 2
    // And through its first seconds of picture. An engine can show its
    // first frame on one short segment and stall straight after (mpv does,
    // where AVPlayer waits for more): the opening was never judged, there
    // being a picture, and the stall was then waited out for the whole
    // start-up grace, which exists because every stream buffers as it opens
    // and says nothing of one opened too big. So on a stream that showed its
    // first picture while being judged, a stall that begins inside
    // `startupGrace` is not held off by it. What is arriving is looked at as
    // it was before the picture: with the picture stopped for
    // `earlyStallJudgedAfter` and the same run of looks saying the line does
    // not carry the stream, it is reopened once at the rung that rate fits
    // (`noteEarlyStallReading`); with no reading, one long stall counts at
    // its usual `longStall`. So it does on a line that carries the stream at
    // its own rate: the next segment is sooner than a new stream would be.
    // A seek ends it, and nothing else earns it: a
    // rung picked by hand, a stream a speed check fitted and the policy's
    // own moves keep their grace.
    private var openedJudged = false
    private let earlyStallJudgedAfter: TimeInterval = 4
    /// What each look in a row found arriving, in bits per second.
    private var openingReadings: [Double] = []
    /// What the opening showed the line carrying, for sizing the reopen.
    private var openingShowed: Double?
    // What is arriving while the picture waits. AVPlayer's reading of the
    // line comes when a segment is whole, so a line that falls with little
    // read ahead has stopped the picture before there is one: with 14 s in
    // hand (Picture in Picture) and a 16 Mbps stream's 12 MB segments, a fall
    // from 40 to 4 Mbps stopped it in 14 s with the first slow segment 24 s
    // away, and the step was sized by 40 Mbps. 1080p, then 720p, then 480p,
    // each waited for in turn: 95 s of still picture (measured 2026-12-24).
    // The byte count under that reading moves every second, a segment whole
    // or not, so the player looks at it while the picture stands and while a
    // stream stepped down to is opening, and a step made for the wait is
    // sized by it where it says less than the reading does.
    //
    // It only sizes a step the other rules have asked for, and only where
    // the last `waitReadingsNeeded` looks in a row each found bytes. The
    // first and last of a burst catch part of it and read low; one between
    // them does not. A server slow with its encoder, or a good line with a
    // hole in it, sends nothing and then a burst: no run, or a fast one.
    private let waitReadingsNeeded = 3
    private var waitReadings: [(bitsPerSecond: Double, needed: Double)] = []
    /// What the wait shows the line carrying: the best of the last looks,
    /// or nil where they are too few or that carries the stream with the
    /// usual headroom, and the line is not what the picture waits for.
    private var waitShowed: Double? {
        guard waitReadings.count >= waitReadingsNeeded, let needed = waitReadings.last?.needed else { return nil }
        guard let best = waitReadings.map(\.bitsPerSecond).max(), best * SpeedCheck.headroom < needed else { return nil }
        return best
    }
    private var urgentDown = false
    /// Said "this is as low as it goes" once for this stream.
    private var floorNoted = false
    private var pendingDecision: Decision?

    private var isPaused = false
    private var isBuffering = false
    /// When the stall the player last reported began, until it ends.
    private var stallStartedAt: Date?

    /// The time, for tests to move along.
    var clock: () -> Date = { Date() }

    // Figures the player keeps for the policy, named here so they are pinned
    // with the rest (`sharedNumbers`).
    /// How young the line's reading must be to stand against a blind climb
    /// or a fall (`sample(throughputIsFresh:)`).
    static let vetoReadingFresh: TimeInterval = 45
    /// How young the stream's own reading must be to stand in for a speed
    /// check, and how long a check waits for the engine to stop fetching.
    static let freeReadingFresh: TimeInterval = 120
    static let checkQuietWait: TimeInterval = 20
    /// `handOverRunway` for the mpv engine, whose new stream is slower to
    /// line up than AVPlayer's (`PlayerModel.configure`).
    static let handOverRunwayMPV: TimeInterval = 40
    /// And for AVPlayer, which is also where the policy starts.
    static let handOverRunwayAV: TimeInterval = 20

    /// Every number here that the Linux app's port of this policy shares
    /// (`Linux/src/adaptive.ts`), by the name both apps' tests know it by:
    /// `AutoSharedNumbersTests` holds them to one table, the same table as
    /// `Linux/tests/unit/auto-shared-numbers.test.ts`, so neither app is
    /// retuned alone. Times in seconds, sizes in megabits a second
    /// (megabytes for the speed check's downloads).
    var sharedNumbers: [String: [Double]] {
        let rungs = Quality.choices.dropFirst()
        return [
            "ladderMbps": rungs.map { Double($0.maxBitrate ?? 0) / 1e6 },
            "ladderWidths": rungs.map { Double($0.maxWidth ?? 0) },
            "ladderHeights": rungs.map { Double($0.maxHeight ?? 0) },
            "copyMarginMbps": [Double(Quality.copyMargin) / 1e6],
            "copyCeilingLimitMbps": [Double(Quality.copyCeilingLimit) / 1e6],
            "headroom": [SpeedCheck.headroom],
            "climbShare": [Self.climbShare],
            "stallWindow": [stallWindow],
            "stallsToDrop": [Double(stallsToDrop)],
            "sameStall": [sameStall],
            "longStall": [longStall],
            "startupGrace": [startupGrace],
            "switchCooldown": [switchCooldown],
            "manualGrace": [manualGrace],
            "seekGrace": [seekGrace],
            "seekRefillLimit": [seekRefillLimit],
            "seekJump": [seekJump],
            "dropWindow": [dropWindow],
            "dropsToDrop": [Double(dropsToDrop)],
            "healthyRunway": [healthyRunway],
            "upshiftAfter": [upshiftAfter],
            "blindRetry": [blindRetry],
            "vetoReadingFresh": [Self.vetoReadingFresh],
            "upshiftProbation": [upshiftProbation],
            "holdTimes": holdTimes,
            "lowRunway": [lowRunway],
            "drainBy": [drainBy],
            "drainSettle": [drainSettle],
            "handOverRunwayMPV": [Self.handOverRunwayMPV],
            "drainDeficit": [drainDeficit],
            "blindFall": [blindFall],
            "blindFloor": [blindFloor],
            "blindShare": [blindShare],
            "trailSpan": [trailSpan],
            "longTrailSpan": [longTrailSpan],
            "longTrailSettle": [longTrailSettle],
            "fallShowedFor": [fallShowedFor],
            "lowStuck": [lowStuck],
            "vanishRate": [vanishRate],
            "vanishSlack": [vanishSlack],
            "refillMargin": [refillMargin],
            "checkAfter": [checkAfter],
            "checkBackoff": checkBackoff,
            "freeReadingFresh": [Self.freeReadingFresh],
            "checkQuietWait": [Self.checkQuietWait],
            "stepMemory": [SpeedCheck.stepMemory],
            "lineMemory": [SpeedCheck.memoryLifetime],
            "slowOpening": [slowOpening],
            "openingJudgedAfter": [openingJudgedAfter],
            "earlyStallJudgedAfter": [earlyStallJudgedAfter],
            "speedCheckMB": [Double(SpeedCheck.firstBytes) / 1e6],
            "speedCheckShortRead": [SpeedCheck.shortRead],
            "speedCheckLongerMB": [Double(SpeedCheck.longerBytes) / 1e6],
        ]
    }

    /// A stall that began this soon after a seek — or was under way when one
    /// came — is the seek's refill rather than the connection.
    private func isSeekRefill(startedAt start: Date) -> Bool {
        start < lastSeekAt.addingTimeInterval(seekGrace)
    }

    /// How long a stall that began at `start` has to run to count on its own.
    private func longStallLimit(startedAt start: Date) -> TimeInterval {
        isSeekRefill(startedAt: start) ? seekRefillLimit : longStall
    }

    // MARK: - Lifecycle

    /// A new stream started. `inherited` marks one whose bitrate carried over
    /// from the last rather than being chosen; only our own switches earn the
    /// cooldown, because a user who just picked a quality shouldn't wait 45
    /// seconds for the policy to start watching it.
    ///
    /// `powerCap` is the rung the device can afford as the stream opens — see
    /// `powerRung`. It used to be learnt only from the notification that the
    /// device's state had *changed*, so a phone already in Low Power Mode when
    /// playback began had no cap here at all: every five minutes the policy
    /// climbed towards the ceiling, the start capped the climb straight back
    /// to the rung that was playing, and the same stream was torn down and
    /// reopened for nothing.
    ///
    /// `checks` is whether the speed check may time the line before a climb
    /// — the player's `checksSpeed`.
    ///
    /// `chosen` is whether somebody picked this rung. A title Auto opened at
    /// what it measured is not owed the time a pick is given: a line that
    /// fell in the first minute and a half left the picture standing until
    /// that ran out (35 s, 2026-12-11).
    ///
    /// `top` is the bitrate of the best rung Auto may be at — see `top`.
    ///
    /// `newTitle` marks an inherited start that is another title under Auto:
    /// the next episode, Play Next, the queue. What earlier checks found is
    /// kept, as for any inherited start, but the line the policy climbs back
    /// to is this title's own top. Kept from the title before, a 4K film
    /// after a 1080p one could never reach 4K.
    ///
    /// `judged` marks an opening of the policy's own choosing that no speed
    /// check has just fitted to the line: Auto's top for a title started
    /// afresh, or the rung carried to the next one. It is watched while it
    /// opens — see `judgesOpening`. Never a rung picked by hand, nor one of
    /// the policy's own moves, which has `noteSlowOpening` already.
    func begin(inherited: Bool, ceiling requested: Int?, powerCap capBitrate: Int?, untouched: Int = 0,
               top topBitrate: Int? = nil, topNeed: Int? = nil, checks: Bool = false, chosen: Bool = true,
               newTitle: Bool = false, judged: Bool = false) {
        let index = rungIndex(requested)
        powerCap = capBitrate.map(rungIndex)
        self.untouched = untouched
        top = topBitrate.map(rungIndex) ?? 0
        self.topNeed = topNeed
        self.checks = checks
        resetStream()
        judgesOpening = judged
        // A title, or a rung, somebody chose starts the checks over; our own
        // switches keep what earlier checks found.
        if !inherited {
            resetChecks()
            lastSwitchWasClimb = false
            climb = nil
        }
        // Another title has a top of its own. And a top that takes only its
        // rung is not the one that was given up: an HDR title kept to the
        // server's SDR from here on (`PlayerModel.keepsSDR`) has its top
        // made by the server at the rung's bitrate, where the one given up
        // was the file's own picture at the file's weight.
        if newTitle || topNeed == nil { topGivenUp = false }
        streamStartedAt = clock()
        // A climb is on probation from when its stream is on screen: lined
        // up over a pause, that can be minutes after it was decided.
        if lastSwitchWasClimb, lastUpshiftAt != nil { lastUpshiftAt = streamStartedAt }
        lastSwitchAt = inherited ? streamStartedAt : .distantPast
        // The stream a step down of the policy's own asked for: see
        // `settling(forLongStall:)`.
        steppedDownTo = inherited && lastDecisionWasDrop
        lastDecisionWasDrop = false
        // A rung nobody chose is watched from the off; one that was chosen gets
        // long enough to prove itself first.
        manualUntil = inherited || !chosen ? .distantPast : streamStartedAt.addingTimeInterval(manualGrace)
        // Picking a quality by hand is the user redrawing the line the policy
        // climbs back to. Anything inherited keeps the line where it was, but
        // can't leave it below what's actually playing. Another title has a
        // top of its own, and the line is drawn there.
        if !inherited {
            ceiling = index
        } else if newTitle {
            ceiling = top
        } else {
            ceiling = min(ceiling, index)
        }
    }

    /// Auto switched on over a stream at a rung picked by hand. The stream
    /// stays, and is the policy's from now: the rung is neither the top of
    /// what may be climbed to nor owed the time a pick is given to prove
    /// itself, and nothing found while it was held counts.
    func takeOver() {
        resetStream()
        resetChecks()
        ceiling = 0
        manualUntil = .distantPast
        lastUpshiftAt = nil
        climb = nil
        lastSwitchWasClimb = false
        steppedDownTo = false
        lastDecisionWasDrop = false
        judgesOpening = false
    }

    /// The top of the stream playing takes its rung from now, and no more:
    /// Auto took over an HDR title on the server's SDR conversion, and its
    /// top will be made by the server too (`PlayerModel.keepsSDR`). The
    /// next stream says so itself, in `begin`.
    func topTakesItsRung() {
        topNeed = nil
        topGivenUp = false
    }

    func reset() {
        resetStream()
        resetChecks()
        ceiling = 0
        untouched = 0
        top = 0
        topNeed = nil
        lastUpshiftAt = nil
        climb = nil
        manualUntil = .distantPast
        steppedDownTo = false
        lastDecisionWasDrop = false
        judgesOpening = false
        troubledAt = nil
    }

    // MARK: - The device

    /// The rungs a device in this state is held to. Decoding and drawing a
    /// 4K stream is what heats a phone up, and the thermal manager answers by
    /// throttling the clocks — which is when frames start being dropped. The
    /// policy already catches that, a minute late and after the slideshow.
    /// Easing off at the warning instead keeps the picture smooth and the
    /// phone cooler, and the usual climb brings it back once things settle.
    ///
    /// Low Power Mode is the person asking for the battery to last; a 1080p
    /// stream at a third of the bits is a fair reading of that.
    static func powerRung(thermal: ProcessInfo.ThermalState, lowPower: Bool) -> Int? {
        var cap: Int?
        if lowPower { cap = 10_000_000 }
        switch thermal {
        case .serious: cap = min(cap ?? .max, 10_000_000)
        case .critical: cap = min(cap ?? .max, 5_000_000)
        default: break
        }
        return cap
    }

    /// The device's state changed. True when the stream playing is now above
    /// what it can afford and `decide` has a step down ready — a change the
    /// caller is expected to act on at once rather than at the next tick.
    func notePower(thermal: ProcessInfo.ThermalState, lowPower: Bool, currentBitrate: Int?) -> Bool {
        let cap = Self.powerRung(thermal: thermal, lowPower: lowPower).flatMap(rungIndex)
        powerCap = cap
        guard let cap, effectiveIndex(currentBitrate) < cap else { return false }
        powerReason = lowPower && thermal != .serious && thermal != .critical ? .lowPower : .heat
        wantPowerDrop = true
        return true
    }

    private enum PowerReason { case heat, lowPower }
    private var powerReason: PowerReason = .heat
    private var wantPowerDrop = false

    /// The stream is finally playing. The opening hold — fetching the playlist,
    /// waiting for a transcode to reach the position it was seeked to — can run
    /// to tens of seconds, and none of it says anything about whether this rung
    /// can be sustained, so the startup grace is measured from here.
    func noteOpened() {
        streamStartedAt = clock()
        // The picture is here: the opening is over, and has been judged.
        // Its first seconds of picture still are (`openedJudged`).
        openedJudged = judgesOpening
        judgesOpening = false
        nearlyReady = nil
        openingReadings = []
        openingShowed = nil
        waitReadings = []
        stallTimes = []
        stallSince = nil
        dropSample = nil
        wantDown = false
        wantUp = false
    }

    /// Everything that belongs to one stream rather than to the session.
    private func resetStream() {
        stallTimes = []
        stallSince = nil
        stallStartedAt = nil
        healthySince = nil
        freshReading = nil
        dropSample = nil
        lastPosition = 0
        lastSampleAt = nil
        lastSeekAt = .distantPast
        floorNoted = false
        slowOpeningNoted = false
        judgesOpening = false
        nearlyReady = nil
        openedJudged = false
        openingReadings = []
        openingShowed = nil
        waitReadings = []
        urgentDown = false
        wantDownForLongStall = false
        pendingDecision = nil
        drainSince = nil
        drainShowed = nil
        drainReadBetweenLumps = false
        lumps = []
        lowSince = nil
        climbTarget = nil
        downTarget = nil
    }

    private func resetChecks() {
        failedChecks = 0
        nextCheckAt = .distantPast
        hold = nil
        holds = 0
        topGivenUp = false
    }

    /// A bitrate that isn't one of ours — a rung from an older build, one
    /// synced from a device on another version — is read as the rung that
    /// `Quality.snapped` would turn it into. Read as direct play, as it was, a
    /// "step down" from 7 Mbps asked for 36.
    private func rungIndex(_ bitrate: Int?) -> Int {
        let rung = Quality.snapped(bitrate)
        return Quality.choices.firstIndex { $0.maxBitrate == rung } ?? 0
    }

    /// Where the stream playing actually sits: any rung that sends the file
    /// untouched is the same stream as the smallest of them.
    private func effectiveIndex(_ bitrate: Int?) -> Int {
        max(rungIndex(bitrate), untouched)
    }

    /// True while anything recent would make a stall someone else's fault.
    private var settling: Bool { settling(forLongStall: false) }

    /// The same, asked of one long stall where `forLongStall` is set. On a
    /// stream the policy stepped down to, the cooldown doesn't hold that
    /// off: a picture frozen for eight seconds is not a new stream settling,
    /// it is a step that wasn't big enough, and waiting the cooldown out
    /// left it frozen for up to 42 seconds. The stream's own start-up grace
    /// still does (but for a judged opening: `longStallCounts`), and a rung
    /// picked by hand and a seek as ever; and the cooldown still holds off
    /// two short stalls and everything else.
    ///
    /// Nor does the cooldown hold a long stall off while the stream a step
    /// down asked for is still being brought in (`lastDecisionWasDrop`).
    /// The picture stopped for eight seconds then is the stream being left
    /// run dry with the new one not come, on a line that can't bring it in
    /// time: an iPad's sat stopped for the 26 seconds left of the cooldown
    /// before the next step was asked for (measured 2026-12-23).
    private func settling(forLongStall: Bool) -> Bool {
        graceInForce(forLongStall: forLongStall) != nil
    }

    /// Which of those is in force, in words for the log, or nil when a
    /// stall counts. A stall that moved nothing is then explained by the
    /// log it is in, instead of by working the clocks out afterwards.
    func graceInForce(forLongStall: Bool = false) -> String? {
        let now = clock()
        func ago(_ date: Date) -> String { "\(Int(now.timeIntervalSince(date))) s ago" }
        if now < manualUntil {
            return "a quality picked by hand is left alone for \(Int(manualUntil.timeIntervalSince(now))) s more"
        }
        if now.timeIntervalSince(streamStartedAt) < startupGrace {
            return "the stream started \(ago(streamStartedAt)), within its \(Int(startupGrace)) s start-up grace"
        }
        if now.timeIntervalSince(lastSwitchAt) < switchCooldown, !lastSwitchWasClimb,
           !(forLongStall && (steppedDownTo || lastDecisionWasDrop)) {
            return "the quality changed \(ago(lastSwitchAt)), within the \(Int(switchCooldown)) s cooldown"
        }
        if now.timeIntervalSince(lastSeekAt) < seekGrace {
            return "a seek \(ago(lastSeekAt)), within its \(Int(seekGrace)) s grace"
        }
        return nil
    }

    // MARK: - Signals

    /// The player stopped the picture to refill its buffer.
    func noteStall() {
        let now = clock()
        stallStartedAt = now
        waitReadings = []
        if !isSeekRefill(startedAt: now) { troubledAt = now }
        // A stall to be judged by what arrives is judged on its own looks.
        if isEarlyStall(startedAt: now) { openingReadings = [] }
        guard !settling else { return }
        stallTimes = stallTimes.filter { now.timeIntervalSince($0) < stallWindow }
        // One hiccup, reported twice: AVPlayer stops, starts for a frame or
        // two and stops again, and half a second's wait on a 12 Mbps line
        // counted as the two stalls that give the original up (2026-12-11).
        if let last = stallTimes.last, now.timeIntervalSince(last) < sameStall { return }
        stallTimes.append(now)
        if stallTimes.count >= stallsToDrop {
            stallTimes = []
            queueStepDown(reason: .stall)
        }
    }

    func noteSeek() {
        lastSeekAt = clock()
        openedJudged = false
        waitReadings = []
    }

    /// One look at what is arriving while the picture waits, in a stall or
    /// in the opening of a stream stepped down to: the rate the stream's
    /// bytes came in at since the last look, or nil when none did or the
    /// look says nothing of the line, which starts the run over. `needed` is
    /// what that stream takes. Asks for nothing by itself: see
    /// `waitReadings`.
    func noteWaitReading(_ arriving: Double?, needed: Double?) {
        guard let arriving, arriving > 0, arriving.isFinite, let needed, needed > 0 else {
            waitReadings = []
            return
        }
        waitReadings.append((arriving, needed))
        if waitReadings.count > waitReadingsNeeded { waitReadings.removeFirst() }
    }

    /// Whether a stall that began at `start` is one in the first seconds of
    /// picture of an opening that was judged — see `openedJudged`.
    private func isEarlyStall(startedAt start: Date) -> Bool {
        openedJudged && start.timeIntervalSince(streamStartedAt) < startupGrace
    }

    /// Whether the stall the player last reported is such a one, for the
    /// player to know to look at what is arriving
    /// (`noteEarlyStallReading`).
    var judgesEarlyStall: Bool {
        stallStartedAt.map(isEarlyStall) ?? false
    }

    /// Whether one long stall that began at `start` counts now. Anything
    /// settling holds it off, except on a judged opening in its first
    /// seconds of picture: there it counts, once, and the step it asks for
    /// is not held to the grace it was let past.
    private func longStallCounts(startedAt start: Date) -> Bool {
        guard isEarlyStall(startedAt: start) else { return !settling(forLongStall: true) }
        openedJudged = false
        urgentDown = true
        return true
    }

    /// The stall reported by `noteStall` is over. One a seek caused starts the
    /// seek's grace again from here, so the thin buffer just after it isn't
    /// held against the stream either.
    func noteStallEnded() {
        if let start = stallStartedAt, isSeekRefill(startedAt: start) { lastSeekAt = clock() }
        stallStartedAt = nil
        waitReadings = []
    }

    /// A stall counted by `noteStall` is still going, `seconds` into it. Called
    /// by the player on a timer of its own: a stalled stream's clock stops, and
    /// `sample` stops with it, so the long-stall rule there could never fire
    /// for the stall that needed it most. Returns whether a step down is now
    /// queued for `decide`.
    func noteStillStalled(for seconds: TimeInterval) -> Bool {
        let start = clock().addingTimeInterval(-seconds)
        guard seconds >= longStallLimit(startedAt: start), longStallCounts(startedAt: start) else { return false }
        stallSince = nil
        stallTimes = []
        queueStepDown(reason: .stall, forLongStall: true)
        return true
    }

    /// The stream the policy last stepped down to, or a first opening it is
    /// judging (`judgesOpening`), has been opening for `seconds` with no
    /// picture yet. Returns whether a step down is now queued for `decide` —
    /// once per stream, and without waiting out the cooldown, which exists
    /// to let a new stream settle and has nothing to say about one that
    /// can't even start.
    func noteSlowOpening(for seconds: TimeInterval) -> Bool {
        guard seconds >= slowOpening, !slowOpeningNoted else { return false }
        // Slow to start, and nearly there now.
        if let nearlyReady, seconds < nearlyReady.until { return false }
        slowOpeningNoted = true
        judgesOpening = false
        urgentDown = true
        queueStepDown(reason: .stall)
        return true
    }

    /// One look at an opening being judged, `seconds` into it with no
    /// picture yet: `arriving` is the rate the stream's own bytes came in at
    /// since the last look, nil when none did, and `needed` what the stream
    /// being opened takes. Returns whether a reopen at the rung that rate
    /// fits is now queued for `decide` — once per opening; the stream it
    /// asks for is one the policy stepped down to, and is watched as such.
    /// See `judgesOpening` for the rule.
    func noteOpeningReading(_ arriving: Double?, for seconds: TimeInterval, needed: Double?) -> Bool {
        guard judgesOpening else { return false }
        let tooSmall = readsTooSmall(arriving, ready: seconds >= openingJudgedAfter, needed: needed)
        if let waited = nearlyReady {
            if carriesWithHeadroom(needed) {
                // It picked up, and is an opening the line carries.
                nearlyReady = nil
                openingShowed = nil
                return false
            }
            // Still dark when a new stream would have shown its picture:
            // given up whatever arrives now, sized by what was seen.
            guard seconds >= waited.until else { return false }
            openingShowed = openingShowed ?? waited.showed
        } else {
            guard tooSmall else { return false }
            if weighsNewStream, let showed = openingShowed, carriesAtItsOwnRate(needed) {
                nearlyReady = (seconds + newStreamTakes, showed)
                openingShowed = nil
                return false
            }
        }
        nearlyReady = nil
        openingReadings = []
        judgesOpening = false
        urgentDown = true
        queueStepDown(reason: .stall)
        return true
    }

    /// The same look, of a judged opening that showed its first picture
    /// and then stalled inside its start-up grace (`openedJudged`):
    /// `seconds` is how long the picture has been stopped. Returns whether
    /// a reopen at the rung that rate fits is now queued for `decide` —
    /// once per stream.
    func noteEarlyStallReading(_ arriving: Double?, for seconds: TimeInterval, needed: Double?) -> Bool {
        guard isEarlyStall(startedAt: clock().addingTimeInterval(-seconds)),
              readsTooSmall(arriving, ready: seconds >= earlyStallJudgedAfter, needed: needed) else { return false }
        if weighsNewStream, carriesAtItsOwnRate(needed) {
            // Left to `longStall`.
            openingShowed = nil
            return false
        }
        openingReadings = []
        openedJudged = false
        stallSince = nil
        stallTimes = []
        urgentDown = true
        queueStepDown(reason: .stall)
        return true
    }

    /// One look at what is arriving for a stream being judged, added to the
    /// run of them. True when the run is long enough, `ready` says it has
    /// been watched long enough, and the best of it does not carry a stream
    /// that takes `needed` with the usual headroom; the middle of the run
    /// is then kept for sizing the reopen (`openingShowed`). A look that
    /// found nothing arriving starts the run over.
    private func readsTooSmall(_ arriving: Double?, ready: Bool, needed: Double?) -> Bool {
        guard let arriving, arriving > 0, arriving.isFinite else {
            openingReadings = []
            return false
        }
        openingReadings.append(arriving)
        guard ready, openingReadings.count >= openingReadingsNeeded,
              let needed, needed > 0, let best = openingReadings.max(),
              best * SpeedCheck.headroom < needed else { return false }
        openingShowed = openingReadings.sorted()[openingReadings.count / 2]
        return true
    }

    /// Whether the run of looks shows the line bringing the stream in as
    /// fast as it plays, and whether with the usual headroom besides.
    private func carriesAtItsOwnRate(_ needed: Double?) -> Bool {
        guard let needed, needed > 0, let best = openingReadings.max() else { return false }
        return best >= needed
    }

    private func carriesWithHeadroom(_ needed: Double?) -> Bool {
        guard let needed, needed > 0, let best = openingReadings.max() else { return false }
        return best * SpeedCheck.headroom >= needed
    }

    /// One sample of the player's state, taken on every time tick. `paused`
    /// is the model's own intent, as distinct from a stall; `buffering` is
    /// the engine waiting on the network; `droppedFrames` is the running
    /// total the engine reports, or nil where it can't measure it.
    /// `throughput` is what the line is carrying (`ThroughputEstimator`) and
    /// `needed` what the stream playing takes; with both, a read-ahead that
    /// keeps running down is caught before it runs out.
    ///
    /// `runwayCap` is how much of this stream the engine's read-ahead can
    /// hold, where that is known to be a limit (`lowFloor`); `duration` the
    /// film's length, for telling its end in hand from a read-ahead running
    /// down (`endSlack`).
    func sample(position: Double, buffered: Double, paused: Bool, buffering: Bool, droppedFrames: Int?,
                throughput: Double? = nil, needed: Double? = nil, throughputIsFresh: Bool = true,
                runwayCap: Double? = nil, duration: Double? = nil) {
        let now = clock()
        self.runwayCap = runwayCap.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        isPaused = paused
        isBuffering = buffering

        // Seeks, spotted rather than reported: forward, the picture outruns the
        // clock; backward, it goes somewhere no amount of waiting takes it.
        // Everything in between — paused, stalled, playing — is not a seek.
        if let last = lastSampleAt {
            let elapsed = now.timeIntervalSince(last)
            let moved = position - lastPosition
            if moved - elapsed > seekJump || moved < -1 {
                lastSeekAt = now
                openedJudged = false
            }
        }
        lastPosition = position
        lastSampleAt = now

        // A single stall that never ends counts on its own — waiting for a
        // second one means waiting for this one to finish, and it may not.
        if isBuffering, !isPaused {
            if stallSince == nil {
                stallSince = now
                if !isSeekRefill(startedAt: now) { troubledAt = now }
            } else if let since = stallSince, now.timeIntervalSince(since) >= longStallLimit(startedAt: since),
                      longStallCounts(startedAt: since) {
                stallSince = nil
                stallTimes = []
                queueStepDown(reason: .stall, forLongStall: true)
            }
        } else {
            stallSince = nil
        }

        // Frames given up on. Sampled as a rate: this is the device failing to
        // decode what it's been sent, which a smaller stream fixes and a bigger
        // buffer does not. The engine reports a running total; the delta over
        // a window is what matters.
        if !isPaused, let frames = droppedFrames, frames >= 0 {
            if dropSample == nil {
                dropSample = (now, frames)
            } else if let sample = dropSample, now.timeIntervalSince(sample.at) >= dropWindow {
                let delta = frames - sample.frames
                dropSample = (now, frames)
                if delta >= dropsToDrop, !settling { queueStepDown(reason: .drops) }
            }
        }

        freshReading = throughputIsFresh ? throughput : nil
        let runway = buffered - position
        let endInHand = duration.map { $0 > 0 && buffered >= $0 - endSlack } ?? false
        noteRunway(runway, at: now, throughput: throughput, needed: endInHand ? nil : needed,
                   blind: throughput == nil || !throughputIsFresh)

        // Health, for the climb back. Paused doesn't count: a buffer that fills
        // while nothing is playing says nothing about whether it can be kept
        // full.
        let healthy = !isPaused && !isBuffering && (runway >= healthyFloor || endInHand)
        guard healthy else {
            healthySince = nil
            return
        }
        if healthySince == nil { healthySince = now }
        // With checks, the climb waits for one: see `wantsSpeedCheck`.
        if !checks, let since = healthySince, now.timeIntervalSince(since) >= upshiftAfter, !settling {
            healthySince = nil
            queueStepUp()
        }
    }

    /// The early step down — see `lowRunway`.
    private func noteRunway(_ runway: Double, at now: Date, throughput: Double?, needed: Double?,
                            blind: Bool = false) {
        guard !isPaused, !isBuffering, let needed, needed > 0 else {
            drainSince = nil
            lowSince = nil
            trail = []
            longTrail = []
            lumps = []
            return
        }
        // Gone faster than it can be played: not a line falling behind but
        // the player letting go of what it held and fetching afresh, which
        // AVPlayer does with a plain file now and then. 25 s became 1 s
        // between two samples on a steady 12 Mbps line, and the original
        // was left for 480p (2026-12-11). Watched afresh from here; a real
        // shortage goes on to stall, which has its own rule.
        if let last = trail.last,
           last.runway - runway > now.timeIntervalSince(last.at) * vanishRate + vanishSlack {
            drainSince = nil
            lowSince = nil
            trail = []
            longTrail = []
            lumps = []
        }
        // A lump: up by seconds between two samples. Where it stood once
        // the lump was all in, which can take a sample more.
        if let last = trail.last, runway - last.runway >= lumpRise {
            lumps.append((now, runway))
            if lumps.count > lumpsKept { lumps.removeFirst(lumps.count - lumpsKept) }
        } else if let newest = lumps.indices.last, now.timeIntervalSince(lumps[newest].at) <= drainBy,
                  runway > lumps[newest].runway {
            lumps[newest].runway = runway
        }
        trail.append((now, runway))
        longTrail.append((now, runway))
        longTrail.removeAll { now.timeIntervalSince($0.at) > longTrailSpan }
        trail.removeAll { now.timeIntervalSince($0.at) > trailSpan }
        if runway < lowFloor {
            // Climbing back off the floor is not stuck on it: watch afresh.
            if lowSince == nil || runway > lowFrom + drainBy {
                lowSince = now
                lowFrom = runway
            }
            if let since = lowSince, now.timeIntervalSince(since) >= lowStuck,
               let throughput, throughput < needed * refillMargin, !settling {
                lowSince = nil
                drainSince = nil
                stallTimes = []
                queueStepDown(reason: .drain)
                return
            }
        } else {
            lowSince = nil
        }
        guard let since = drainSince, runway <= drainFrom + 1 else {
            // Starting to fall, or filling again: watch from here.
            drainSince = now
            drainFrom = runway
            return
        }
        let elapsed = now.timeIntervalSince(since)
        let fell = drainFrom - runway
        // How fast it is falling now, over the last few seconds rather than
        // since it was last higher: a read-ahead that hovered at its
        // ceiling for a minute before the line went would otherwise have
        // its fall spread over the minute and read as gentle.
        var falling: Double?
        if let first = trail.first, case let span = now.timeIntervalSince(first.at), span >= drainSettle {
            falling = (first.runway - runway) / span
            // And over its newest half, the steeper of the two: the first
            // seconds of the window are often from before the line went,
            // and a fall read as gentler than it is sizes the step too
            // big (5 Mbps picked for a 4 Mbps line, 2026-12-11).
            if let mid = trail.first(where: { now.timeIntervalSince($0.at) <= trailSpan / 2 }),
               case let half = now.timeIntervalSince(mid.at), half >= trailSpan / 3 {
                falling = max(falling ?? 0, (mid.runway - runway) / half)
            }
        }
        guard elapsed >= drainSettle, fell >= drainBy else { return }
        // Only where there is nothing else to go by: with readings, a hole
        // of a few seconds in a good line falls just as steeply, and the
        // readings are what tell the two apart.
        let rate = blind ? max(falling ?? 0, fell / elapsed) : fell / elapsed
        // What the line is short by, for sizing: the fall itself, or where
        // the stream arrives in lumps the fall from one to the next.
        let short = fallBetweenLumps(at: now) ?? rate
        // A steady fall says what the line is carrying whether or not the
        // engine does: kept a while, for sizing a step a stall then asks for.
        if blind { fallShowed = (now, needed * max(1 - short, 0.05)) }
        guard !settling else { return }
        if !blind, let throughput, throughput < needed * drainDeficit {
            // The line's own readings say it is short. Fresh ones: a
            // reading kept from the stream before says nothing of this
            // one — two minutes after a climb from 480p to the file, what
            // the 480p stream had shown passed for the file's line being
            // short, and a full read-ahead resettling was taken for a
            // fall (stepped down with 66 s in hand, 2026-12-11).
        } else if blind {
            // No reading of the line to go by. A plain file is fetched in
            // one long request the engine reports nothing of: on a 15.6 Mbps
            // original the estimate stayed empty, the read-ahead (which sits
            // near eleven seconds for such a file on any line) ran out in
            // fifteen with this rule silent, and the stall's own step came
            // 33 s later, a rung at a time (2026-12-11). The fall is the
            // reading then, taken only when it is steep and already under
            // the floor — an engine easing off a full read-ahead on a good
            // line lets it fall too, but not to there.
            guard rate >= blindFall, runway < blindFloor, fell >= drainFrom * blindShare else { return }
        } else {
            return
        }
        var emptyRate = rate
        if let first = longTrail.first, case let span = now.timeIntervalSince(first.at), span >= longTrailSettle {
            emptyRate = max(rate, (first.runway - runway) / span)
        }
        let emptyIn = runway / emptyRate
        guard emptyIn < handOverRunway || runway < lowFloor else { return }
        drainSince = nil
        stallTimes = []
        // The fall is itself a reading of the line: a read-ahead losing
        // `fell` seconds in `elapsed` is being filled at that much less
        // than the stream takes.
        drainShowed = needed * max(1 - short, 0.05)
        drainReadBetweenLumps = fallBetweenLumps(at: now) != nil
        drainNote = lumps.isEmpty || short == rate
            ? String(format: "fell %.2f s/s over %.0f s", rate, elapsed)
            : String(format: "fell %.2f s/s between lumps ", short)
                + lumps.map { String(format: "%.0f s at %.0f s ago", $0.runway, now.timeIntervalSince($0.at)) }
                    .joined(separator: ", ")
                + String(format: "; %.2f s/s since the last", rate)
        queueStepDown(reason: .drain)
    }

    /// The engine's reading as it sizes a step the read-ahead's fall asked
    /// for: left out where the fall was read from lump to lump. See
    /// `drainReadBetweenLumps`.
    private func readingAgainstLumps(_ reading: Double?) -> Double? {
        lastReason == .drain && drainReadBetweenLumps ? nil : reading
    }

    /// How fast the read-ahead is falling from one lump to the next, in
    /// seconds a second, over the last few lumps: nil where the stream has
    /// not been arriving in lumps, or the next is overdue. Never under
    /// nothing: a read-ahead gaining from lump to lump is short by none.
    private func fallBetweenLumps(at now: Date) -> Double? {
        guard lumps.count >= 2, let first = lumps.first, let last = lumps.last else { return nil }
        let span = last.at.timeIntervalSince(first.at)
        guard span >= drainSettle else { return nil }
        let apart = span / Double(lumps.count - 1)
        guard now.timeIntervalSince(last.at) <= apart * lumpOverdue + drainBy else { return nil }
        return max((first.runway - last.runway) / span, 0)
    }

    // MARK: - Speed checks

    /// Whether the player should time the line now, to see how far it can
    /// climb: checks on, a clean `checkAfter`, past any wait a check that
    /// found no room left, and somewhere left to climb.
    func wantsSpeedCheck(currentBitrate: Int?) -> Bool {
        guard checks, let since = healthySince, !settling else { return false }
        let now = clock()
        guard now.timeIntervalSince(since) >= checkAfter, now >= nextCheckAt else { return false }
        return rungIndex(currentBitrate) > untouched && effectiveIndex(currentBitrate) > bestAllowed
    }

    /// The same, of a stream that is paused. The line is idle, so there is no
    /// better time to look, and a climb lined up now is made unseen once the
    /// picture moves again; but a paused picture shows nothing of how the
    /// line holds, so the stream must have played a while without a stall.
    func wantsPausedCheck(currentBitrate: Int?) -> Bool {
        let now = clock()
        guard checks, !settling, stallStartedAt == nil, now >= nextCheckAt,
              now.timeIntervalSince(streamStartedAt) >= checkAfter,
              stallTimes.allSatisfy({ now.timeIntervalSince($0) >= checkAfter }) else { return false }
        return rungIndex(currentBitrate) > untouched && effectiveIndex(currentBitrate) > bestAllowed
    }

    /// The best rung the line may climb to: the ceiling, or the device's
    /// cap or a held-off rung where either is lower.
    private var bestAllowed: Int {
        var best = max(ceiling, top, powerCap ?? 0)
        if let hold, clock() < hold.until { best = max(best, hold.index) }
        if topGivenUp { best = max(best, min(top + 1, lowest)) }
        return best
    }

    /// The rung `bitsPerSecond` carries, no better than the line allows.
    /// Anything that sends the file untouched is read as the best allowed.
    private func target(for bitsPerSecond: Double, climbing: Bool = false) -> Int {
        let bitsPerSecond = climbing ? bitsPerSecond * Self.climbShare : bitsPerSecond
        let fit = max(rungIndex(Quality.fitting(bitsPerSecond, source: nil)), bestAllowed)
        let goal = fit <= untouched ? bestAllowed : fit
        return carries(goal, bitsPerSecond) ? goal : min(goal + 1, lowest)
    }

    /// Whether a line of `bitsPerSecond` carries the stream at `index`: only
    /// ever in doubt at a top that takes more than its rung. No reading is
    /// no doubt — a blind climb is blind. (A fresh reading short of the
    /// rung itself stops a blind climb in `decide`.)
    private func carries(_ index: Int, _ bitsPerSecond: Double?) -> Bool {
        guard index == top, let need = topNeed, let bitsPerSecond else { return true }
        return bitsPerSecond * SpeedCheck.headroom >= Double(need)
    }

    /// What a speed check found. Queues a climb when there is room for one
    /// and returns true. `free` marks a reading that cost nothing — what the
    /// stream itself showed — which may save a check but never counts as a
    /// failed one. `afterNetworkChange` lets a line that can no longer carry
    /// the stream step straight down to what it can. `measured` is what the
    /// check itself read, where `bitsPerSecond` was held below it by slower
    /// readings from earlier.
    ///
    /// `sustained` marks a figure the longer test download stood behind
    /// (`wantsSustainedCheck`): without it nothing climbs to a top that
    /// takes more than its rung, only to the rung under it.
    @discardableResult
    func noteCheck(_ bitsPerSecond: Double, currentBitrate: Int?, free: Bool = false,
                   afterNetworkChange: Bool = false, measured: Double? = nil, sustained: Bool = false) -> Bool {
        let index = effectiveIndex(currentBitrate)
        let goal = target(for: bitsPerSecond)
        var climb = target(for: bitsPerSecond, climbing: true)
        // A top that takes more than its rung only on the longer test's
        // figure: anything else climbs as far as the rung under it.
        let heldUnderTop = climb == top && topNeed != nil && !sustained
        if heldUnderTop { climb = min(top + 1, lowest) }
        if climb < index, rungIndex(currentBitrate) > untouched, afterNetworkChange || !settling {
            climbTarget = climb
            failedChecks = 0
            nextCheckAt = .distantPast
            queueStepUp()
            return true
        }
        if afterNetworkChange, goal > index {
            downTarget = goal
            urgentDown = true
            queueStepDown(reason: .network)
            return true
        }
        guard !free else { return false }
        // The check itself found room and only an earlier slow spell said
        // no: ask again soon, so the climb comes when that spell is
        // forgotten and not a long wait after it. Room for a climb, with its
        // share: a reading short of that would be refused every time.
        // (Not where the room was for a top the longer test has yet to
        // stand behind: that is no room, and waits longer each time.)
        if let measured, !heldUnderTop, target(for: measured, climbing: true) < index {
            nextCheckAt = clock().addingTimeInterval(checkBackoff[0])
            return false
        }
        // No room: wait longer before asking again.
        let wait = checkBackoff[min(failedChecks, checkBackoff.count - 1)]
        failedChecks += 1
        nextCheckAt = clock().addingTimeInterval(wait)
        return false
    }

    /// Whether a check that read `bitsPerSecond` should be followed by the
    /// longer one before it is believed: it would climb to a top that takes
    /// more than its rung. The short check reads for a second and a half,
    /// and a line that does 170 Mbps for that long was twice taken for one
    /// that holds an 87 Mbps film (2026-12-31).
    func wantsSustainedCheck(_ bitsPerSecond: Double, currentBitrate: Int?) -> Bool {
        topNeed != nil && top < effectiveIndex(currentBitrate) && rungIndex(currentBitrate) > untouched
            && target(for: bitsPerSecond, climbing: true) == top
    }

    /// The longer test's answer, asked for by `wantsSustainedCheck`: the
    /// lowest the line fell to over its seconds, and no more than the short
    /// check read. With room for the top and a climb's share it climbs
    /// there. Short of that the top is held off like a climb that failed,
    /// ten minutes and longer each time, so a line that cannot carry it is
    /// not timed for it every few minutes: each such test is a hundred
    /// megabytes and more. The rung under the top is still climbed to.
    @discardableResult
    func noteSustainedCheck(_ bitsPerSecond: Double, currentBitrate: Int?) -> Bool {
        let carriesTop = target(for: bitsPerSecond, climbing: true) == top
        let moved = noteCheck(bitsPerSecond, currentBitrate: currentBitrate, sustained: true)
        if !carriesTop, topNeed != nil { holdClimb(at: min(top + 1, lowest)) }
        return moved
    }

    /// A climb to the rung at `failed` did not hold, or could not be made.
    /// The climb is held to the rung under it, longer each time, and a top
    /// that takes more than its rung is given up for the title.
    private func climbFailed(at failed: Int) {
        holdClimb(at: min(failed + 1, lowest))
        if failed <= top, topNeed != nil { topGivenUp = true }
    }

    /// The player couldn't line up the stream a climb asked for before its
    /// hand-over gave up, and stayed where it was: the line fell as the
    /// climb began, or the stream did not arrive fast enough to be taken.
    /// Held off like a climb that stalled: at the rung under the one tried,
    /// so a rung between that and the one playing may still be tried. (It
    /// was held at the rung playing, and a climb of three rungs that could
    /// not be lined up left even one rung up out of reach for the hold.)
    func noteClimbFailed(currentBitrate: Int?) {
        let playing = effectiveIndex(currentBitrate)
        if let tried = climb?.to, tried < playing {
            climbFailed(at: tried)
        } else {
            holdClimb(at: playing)
        }
        climb = nil
        lastUpshiftAt = nil
        lastSwitchWasClimb = false
    }

    /// A climb given up for something the viewer asked for: nothing was
    /// learnt about the line.
    /// A move that was never made: the server couldn't be asked for it, or
    /// by its turn the player was already on the rung it asked for. Nothing
    /// has changed, so nothing is settling: what asked for a step down may
    /// ask again as soon as it next sees cause.
    func noteMoveNotMade(wasDown: Bool) {
        guard wasDown else { return noteClimbAbandoned() }
        lastSwitchAt = .distantPast
        lastDecisionWasDrop = false
    }

    /// A move that was decided and then never asked for: something else was
    /// asked of the player first (another title, a reopen, a recovery), and
    /// the move's turn ended without it. Where no stream has begun since the
    /// decision nothing changed, as for `noteMoveNotMade`. Where one has, it
    /// took the decision's marks for its own as it began, and they are taken
    /// back: it is not the stream a step down asked for, nor one a climb put
    /// on probation.
    /// A stream that failed, was asked for again and failed again inside
    /// the recovery budget, with Auto choosing: the rung to ask for the
    /// third time, or nil at the lowest. A line too poor for a stream
    /// doesn't always stall it; AVPlayer also gives the stream up (a
    /// connection lost, a segment timed out), and the recovery asked for
    /// the same rung until its budget was spent and the error card went up,
    /// with no step down made. One rung at least, further where a reading
    /// of the line says so. Counted as a step down like any other.
    func stepDownAfterFailure(currentBitrate: Int?, measured: Double?) -> Int? {
        let index = effectiveIndex(currentBitrate)
        guard index < lowest else { return nil }
        var next = index + 1
        if let measured, measured > 0 {
            next = max(next, rungIndex(Quality.fitting(measured, source: nil)))
        }
        // The file itself failing, and a top that is the same picture at the
        // same weight: not there.
        if topNeed != nil, index < top {
            next = max(next, top + 1)
            topGivenUp = true
        }
        next = min(next, lowest)
        // The stream a climb just put up: back to the rung it left, and
        // from a top that takes more than its rung, whatever was measured.
        if let from = probationFrom(index) {
            next = index == top && topNeed != nil ? from : max(next, from)
            climbFailed(at: index)
        }
        climb = nil
        lastUpshiftAt = nil
        lastSwitchAt = clock()
        lastSwitchWasClimb = false
        lastDecisionWasDrop = true
        failedChecks = 0
        nextCheckAt = .distantPast
        return Quality.choices[next].maxBitrate
    }

    func noteMoveOvertaken(wasDown: Bool) {
        guard streamStartedAt >= lastSwitchAt else { return noteMoveNotMade(wasDown: wasDown) }
        if wasDown {
            steppedDownTo = false
        } else {
            noteClimbAbandoned()
        }
    }

    func noteClimbAbandoned() {
        lastUpshiftAt = nil
        climb = nil
        lastSwitchWasClimb = false
    }

    /// The rung the stream at `index` was climbed to from, while that climb
    /// is on probation: the one rung known to play on this line.
    private func probationFrom(_ index: Int) -> Int? {
        guard let up = lastUpshiftAt, clock().timeIntervalSince(up) < upshiftProbation,
              let climb, climb.from > index else { return nil }
        return min(climb.from, lowest)
    }

    private func holdClimb(at index: Int) {
        hold = (index, clock().addingTimeInterval(holdTimes[min(holds, holdTimes.count - 1)]))
        holds += 1
    }

    /// The check couldn't run — no answer from the server. This stream
    /// climbs the old way, blind after a long clean stretch.
    func noteCheckUnavailable() {
        checks = false
    }

    /// The device moved to another network: nothing learnt on the old one
    /// holds, and the checks start over.
    func noteNetworkChanged() {
        resetChecks()
        troubledAt = clock()
        healthySince = nil
        drainSince = nil
        lowSince = nil
    }

    // MARK: - Decisions

    private enum DropReason { case stall, drops, drain, network }

    /// `fallShowed` while it is still news.
    private var recentFall: Double? {
        guard let fallShowed, clock().timeIntervalSince(fallShowed.at) < fallShowedFor else { return nil }
        return fallShowed.bitsPerSecond
    }

    private var lastReason: DropReason = .stall
    private var lastReasonWasDrop: Bool { lastReason == .drops }
    private var wantDown = false
    private var wantUp = false

    private func queueStepDown(reason: DropReason, forLongStall: Bool = false) {
        troubledAt = clock()
        wantDown = true
        wantUp = false
        lastReason = reason
        wantDownForLongStall = forLongStall
    }

    private func queueStepUp() {
        wantUp = true
        wantDown = false
    }

    /// The move the policy wants to make, or nil. Returns at most one decision
    /// per event, and starts the cooldown as it hands it over — the caller is
    /// expected to act on it.
    ///
    /// `measured` is the connection's speed where the speed check is on and
    /// knows it. A stall then steps straight down to the rung that speed
    /// carries rather than one at a time: at 3 Mbps the original went to
    /// 720p, took over a minute to show a picture, and stalled on to 480p.
    /// Read only for that step — it is asked for on every tick.
    func decide(currentBitrate: Int?, measured: @autoclosure () -> Double? = nil) -> Decision? {
        let index = effectiveIndex(currentBitrate)

        // The device's own limit comes first and waits for nothing — not the
        // startup grace, not a rung picked by hand. A phone at its thermal
        // limit is going to drop frames whatever anyone chose.
        if wantPowerDrop {
            wantPowerDrop = false
            if let cap = powerCap, index < cap {
                lastSwitchAt = clock()
                lastSwitchWasClimb = false
                lastDecisionWasDrop = true
                lastUpshiftAt = nil
                climb = nil
                let label = Quality.choices[cap].label
                return Decision(
                    bitrate: Quality.choices[cap].maxBitrate,
                    message: powerReason == .heat
                        ? "This device is running hot — easing to \(label)"
                        : "Low Power Mode — easing to \(label)",
                    isDrop: true,
                    reason: powerReason == .heat ? "Device running hot" : "Low Power Mode"
                )
            }
        }

        if wantDown {
            wantDown = false
            let urgent = urgentDown
            urgentDown = false
            let forLongStall = wantDownForLongStall
            wantDownForLongStall = false
            guard urgent || !settling(forLongStall: forLongStall) else { return nil }
            guard index < lowest else {
                // Nothing left to give. Say so once — a picture that keeps
                // stopping with no explanation reads as a broken app rather
                // than a struggling network. Not while the lowest rung is
                // still being brought in (a long stall then is the stream
                // being left running dry): it has not been tried yet.
                guard !floorNoted, !lastDecisionWasDrop else { return nil }
                floorNoted = true
                return Decision(
                    bitrate: currentBitrate,
                    message: "Still struggling at \(Quality.choices[index].label) — the network or the server is the limit",
                    isDrop: true,
                    reason: "Lowest quality"
                )
            }
            var next = index + 1
            var sizedBy: Double?
            var sizing = ""
            // A stall straight after climbing means that rung is beyond
            // this connection, and the rung the climb left is the one known
            // to play on it: back there, and not to the rung between. From
            // a top that takes more than its rung, back there whatever the
            // stall showed: sized by what trickled in while that picture
            // stood, a climb from 1440p that froze went to 720p, and the
            // next to 480p, on a line that had carried 1440p for a quarter
            // of an hour (2026-12-31). Any other rung is still sized by the
            // reading, which is of the line: one that lurched from 40 Mbps
            // to 2 as the climb was made does not carry the rung it left.
            let failedFrom = probationFrom(index)
            if let failedFrom { next = max(next, failedFrom) }
            let backWhateverShowed = failedFrom != nil && index == top && topNeed != nil
            if let checked = downTarget {
                downTarget = nil
                next = max(next, checked)
            } else if backWhateverShowed {
                // Nothing to size it by.
            } else if let showed = openingShowed {
                // A judged opening is sized by what it showed arriving and
                // nothing else: there is no older figure about this stream.
                let fit = rungIndex(Quality.fitting(showed, source: nil))
                if fit > next { next = fit }
                sizedBy = showed
            } else if !lastReasonWasDrop,
                      let speed = [readingAgainstLumps(measured()), lastReason == .drain ? drainShowed : nil,
                                   lastReason == .stall ? waitShowed : nil, recentFall].compactMap({ $0 }).min() {
                let fit = rungIndex(Quality.fitting(speed, source: nil))
                if fit > next { next = fit }
                sizedBy = speed
                func kbps(_ name: String, _ value: Double?) -> String? { value.map { "\(name) \(Int($0 / 1000)) kbps" } }
                sizing = [kbps(readingAgainstLumps(measured()) == nil ? "readings, left out," : "readings", measured()),
                          lastReason == .drain ? kbps("the fall", drainShowed).map { "\($0) (\(drainNote))" } : nil,
                          lastReason == .stall ? kbps("the wait", waitShowed) : nil,
                          kbps("an earlier fall", recentFall)].compactMap { $0 }.joined(separator: "; ")
            }
            drainShowed = nil
            openingShowed = nil
            waitReadings = []
            if topNeed != nil, lastReason != .drops {
                if index < top {
                    // The file itself, which the line did not carry, and a
                    // top that is the same picture at the same weight: a
                    // step down to it is no step down.
                    next = max(next, top + 1)
                    topGivenUp = true
                } else if index == top, clock().timeIntervalSince(streamStartedAt) < heavyTopTrial {
                    // Given ground from so soon after it was opened.
                    topGivenUp = true
                }
            }
            next = min(next, lowest)
            // And the climb is held under the rung that failed, longer each
            // time, so the policy doesn't spend the evening rediscovering
            // it every five minutes — but not for good: a line that lurched
            // once may not lurch again. Under the rung that failed, not at
            // the rung dropped to: held there, a drop sized three rungs
            // down kept the two between out of reach as well.
            if let up = lastUpshiftAt, clock().timeIntervalSince(up) < upshiftProbation {
                climbFailed(at: index)
            }
            climb = nil
            lastUpshiftAt = nil
            lastSwitchAt = clock()
            lastSwitchWasClimb = false
            lastDecisionWasDrop = true
            // A line that just fell is a different line: the waits that
            // checks at the old rung earned don't hold, or a lurch down left
            // it ten minutes at 480p after the line came back.
            failedChecks = 0
            nextCheckAt = .distantPast
            let label = Quality.choices[next].label
            let message: String
            let reason: String
            switch lastReason {
            case .drops:
                message = "Playback can't keep up — switching to \(label)"
                reason = "Playback couldn't keep up"
            case .stall:
                message = "Buffering — switching to \(label)"
                reason = "Connection slowed"
            case .drain:
                message = "Connection slowing — switching to \(label)"
                reason = "Connection slowed"
            case .network:
                message = "Network changed — switching to \(label)"
                reason = "Network changed"
            }
            return Decision(
                bitrate: Quality.choices[next].maxBitrate,
                message: message,
                isDrop: true,
                reason: reason,
                throughput: sizedBy,
                sizing: sizing
            )
        }

        if wantUp {
            wantUp = false
            let checked = climbTarget
            climbTarget = nil
            // Already the original file: there is nothing better to climb to.
            guard rungIndex(currentBitrate) > untouched else { return nil }
            // A check says how far; blind, one rung.
            var next = checked ?? index - 1
            // Every rung from here up is the original, so climb straight to
            // the best of them the line allows rather than one at a time.
            if next <= untouched { next = bestAllowed }
            // Blind, a top that takes more than its rung is climbed to only
            // on a reading that carries it with a climb's share to spare.
            // No reading is no climb there: the rung under it is as far as
            // blind goes.
            if checked == nil, next == top, let need = topNeed {
                let reading = [measured(), freshReading].compactMap { $0 }.min()
                if reading.map({ $0 * Self.climbShare * SpeedCheck.headroom < Double(need) }) ?? true { next += 1 }
            }
            guard next < index, next >= bestAllowed, next >= 0,
                  checked != nil || !settling else { return nil }
            // Blind is for when there is nothing to go by. A fresh reading
            // of the line that doesn't carry the rung says no: at a steady
            // 3 Mbps the climb from 480p to 720p was made every time its
            // wait ran out, stalled, and was back down in 25 seconds. It
            // never says yes — that is a check's to say — and a climb it
            // stops is not one that failed: no hold, and the same clean
            // stretch asks again in `blindRetry`.
            if checked == nil, let reading = freshReading, let rung = Quality.choices[next].maxBitrate,
               reading * SpeedCheck.headroom < Double(rung) {
                healthySince = clock().addingTimeInterval(blindRetry - upshiftAfter)
                return nil
            }
            lastUpshiftAt = clock()
            climb = (index, next)
            lastSwitchAt = clock()
            lastSwitchWasClimb = true
            lastDecisionWasDrop = false
            // The climb takes some seconds to make, with the old stream
            // still playing and this policy still its judge: no check is
            // wanted until the new stream has had its own clean stretch.
            // Without this the next tick's reading asked for the same
            // climb again, and again — 48 times in one twelve-second
            // hand-over on the Apple TV (2026-12-10).
            nextCheckAt = clock().addingTimeInterval(checkAfter)
            return Decision(
                bitrate: Quality.choices[next].maxBitrate,
                message: "Connection looks steady — back to \(Quality.choices[next].label)",
                isDrop: false,
                reason: "Connection improved"
            )
        }

        return nil
    }
}

// MARK: - The power source

#if os(macOS)
import IOKit.ps
#endif

/// Whether the machine is running on its battery — a Mac's question; a phone
/// always is and an Apple TV never. `changed` is posted on the main queue
/// when a Mac is plugged in or unplugged, for the mpv engine's render profile.
enum PowerSource {
    static let changed = Notification.Name("aquarium.powerSource.changed")

    static var onBattery: Bool {
        #if os(macOS)
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        else { return false }
        return type == kIOPSBatteryPowerValue
        #elseif os(tvOS)
        return false
        #else
        return true
        #endif
    }

    #if os(macOS)
    private nonisolated(unsafe) static var source: CFRunLoopSource?

    /// Start posting `changed`. Idempotent.
    @MainActor
    static func startObserving() {
        guard source == nil else { return }
        let callback: IOPowerSourceCallbackType = { _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: PowerSource.changed, object: nil) }
        }
        guard let made = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), made, .commonModes)
        source = made
    }
    #endif
}
