//  A stream's segments as the server writes them, for tests that need a
//  downloaded package with real timestamps in it.

import Foundation

enum StreamPackageFixture {
    private static func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        be32(UInt32(body.count + 8)) + Array(type.utf8) + body
    }
    private static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    private static func be64(_ v: Int64) -> [UInt8] {
        let u = UInt64(bitPattern: v)
        return be32(UInt32(u >> 32)) + be32(UInt32(u & 0xFFFF_FFFF))
    }

    private static func track(id: UInt32, handler: String, timescale: UInt32) -> [UInt8] {
        box("trak",
            box("tkhd", be32(0) + be32(0) + be32(0) + be32(id) + [UInt8](repeating: 0, count: 60))
            + box("mdia",
                  box("mdhd", be32(0) + be32(0) + be32(0) + be32(timescale) + be32(0) + be32(0))
                  + box("hdlr", be32(0) + be32(0) + Array(handler.utf8) + [UInt8](repeating: 0, count: 13))))
    }

    /// A header whose picture is coded with `settings`, at a bit rate of
    /// `rate`: the same segments' times, and another decoder set-up.
    static func header(codec: String, settings: [UInt8], rate: UInt32 = 1) -> [UInt8] {
        func described(_ id: UInt32, _ handler: String, _ timescale: UInt32, _ entry: [UInt8]) -> [UInt8] {
            box("trak",
                box("tkhd", be32(0) + be32(0) + be32(0) + be32(id) + [UInt8](repeating: 0, count: 60))
                + box("mdia",
                      box("mdhd", be32(0) + be32(0) + be32(0) + be32(timescale) + be32(0) + be32(0))
                      + box("hdlr", be32(0) + be32(0) + Array(handler.utf8) + [UInt8](repeating: 0, count: 13))
                      + box("minf", box("stbl", box("stsd", be32(0) + be32(1) + entry)))))
        }
        return box("ftyp", Array("iso5".utf8) + be32(0))
            + box("moov",
                  described(1, "vide", 16000, box(codec, [UInt8](repeating: 0, count: 78) + box("avcC", settings)
                                                  + box("btrt", be32(0) + be32(rate) + be32(rate))))
                  + described(2, "soun", 48000, box("mp4a", [UInt8](repeating: 0, count: 28)))
                  + box("mvex", box("trex", be32(0) + be32(1) + be32(1) + be32(0) + be32(0) + be32(0))
                              + box("trex", be32(0) + be32(2) + be32(1) + be32(0) + be32(0) + be32(0))))
    }

    /// Video on track 1, 48 kHz sound on track 2, as the server writes it.
    static var initSegment: [UInt8] {
        box("ftyp", Array("iso5".utf8) + be32(0))
        + box("moov",
              track(id: 1, handler: "vide", timescale: 16000)
              + track(id: 2, handler: "soun", timescale: 48000)
              + box("mvex", box("trex", be32(0) + be32(1) + be32(1) + be32(0) + be32(0) + be32(0))
                          + box("trex", be32(0) + be32(2) + be32(1) + be32(0) + be32(0) + be32(0))))
    }

    /// A segment whose audio starts at `start` (in 1/48000 s) and runs for
    /// `frames` AAC frames, behind a video fragment and some media to skip.
    /// `long` names a frame written as lasting longer than its sound: how the
    /// encoder records a stretch of the title with no sound in it.
    /// The picture runs beside the sound, unless `picture` says (in 1/48000 s
    /// too) where it is instead; `noPicture` leaves it out.
    static func segment(audioStart start: Int64, frames: UInt32,
                        long: (frame: UInt32, length: UInt32)? = nil,
                        picture: Range<Int64>? = nil, noPicture: Bool = false) -> [UInt8] {
        // Per-sample durations, each beside a size, the way ffmpeg writes them.
        var samples: [UInt8] = []
        var length: Int64 = 0
        for n in 0..<frames {
            let frame = long?.frame == n ? long!.length : 1024
            samples += be32(frame) + be32(300)
            length += Int64(frame)
        }
        let seen = picture ?? start..<(start + length)
        let video = noPicture ? [] : box("traf",
                        box("tfhd", be32(0x02_0000) + be32(1))
                        + box("tfdt", be32(0x0100_0000) + be64(seen.lowerBound / 3))
                        + box("trun", be32(0x100) + be32(1) + be32(UInt32(seen.count / 3))))
        let audio = box("traf",
                        box("tfhd", be32(0x02_0000) + be32(2))
                        + box("tfdt", be32(0x0100_0000) + be64(start))
                        + box("trun", be32(0x301) + be32(frames) + be32(0) + samples))
        return box("moof", box("mfhd", be32(0) + be32(1)) + video + audio)
            + box("mdat", [UInt8](repeating: 7, count: 4096))
    }

    /// A segment laid out the way the server's ffmpeg writes one: 25 pictures
    /// a second and 48 kHz sound from `start`, both for `seconds`, every
    /// sample with bytes of its own — `mark`, then its number — so a test can
    /// tell which are left. Without `sound`, none at all, as the server sends
    /// a stretch the title is silent for.
    static func encoded(from start: Double, seconds: Double, mark: UInt8, sound: Bool = true,
                        shortTimes: Bool = false, picture: Bool = true) -> [UInt8] {
        let pictures = picture ? UInt32((seconds * 25).rounded()) : 0, sounds = UInt32((seconds * 48000 / 1024).rounded())
        // The older, four-byte way of writing when a run starts, which some
        // servers' ffmpeg still uses for a short title.
        func starts(_ at: Double, _ scale: Double) -> [UInt8] {
            shortTimes ? be32(0) + be32(UInt32((at * scale).rounded())) : be32(0x0100_0000) + be64(Int64((at * scale).rounded()))
        }
        func media(_ count: UInt32, _ size: Int) -> [UInt8] {
            (0..<count).flatMap { [mark, UInt8($0 & 0xFF)] + [UInt8](repeating: 0, count: size - 2) }
        }
        func moof(_ at: UInt32) -> [UInt8] {
            // Length and flags usual, size a row each; the first picture a
            // key frame, said once ahead of the rows.
            let video = box("traf",
                box("tfhd", be32(0x02_0038) + be32(1) + be32(16000 / 25) + be32(10) + be32(0x101_0000))
                + box("tfdt", starts(start, 16000))
                + box("trun", be32(0x205) + be32(pictures) + be32(at) + be32(0x200_0000)
                      + (0..<pictures).flatMap { _ in be32(10) }))
            let audio = box("traf",
                box("tfhd", be32(0x02_0038) + be32(2) + be32(1024) + be32(6) + be32(0x200_0000))
                + box("tfdt", starts(start, 48000))
                + box("trun", be32(0x201) + be32(sounds) + be32(at + pictures * 10)
                      + (0..<sounds).flatMap { _ in be32(6) }))
            return box("moof", box("mfhd", be32(0) + be32(1)) + (picture ? video : []) + (sound ? audio : []))
        }
        return box("styp", Array("msdh".utf8) + be32(0) + Array("msdhmsix".utf8))
            + moof(UInt32(moof(0).count + 8))
            + box("mdat", media(pictures, 10) + (sound ? media(sounds, 6) : []))
    }

    /// A header for a title with sound and no picture: a song, a radio play.
    static var soundOnlyInitSegment: [UInt8] {
        box("ftyp", Array("iso5".utf8) + be32(0))
        + box("moov",
              track(id: 2, handler: "soun", timescale: 48000)
              + box("mvex", box("trex", be32(0) + be32(2) + be32(1) + be32(0) + be32(0) + be32(0))))
    }

    /// One picture of a film whose frames are stored in another order than
    /// they are shown — most films: a frame drawn from the ones either side
    /// of it is stored after both. `shown` is its number in the order shown.
    struct Frame: Equatable {
        var shown: Int
        var isKey = false
        var mark: UInt8 = 0

        /// Twenty bytes of its own: which frame, of which telling.
        var bytes: [UInt8] {
            [mark, UInt8(shown & 0xFF), UInt8(shown >> 8 & 0xFF), isKey ? 1 : 0] + [UInt8](repeating: 0xAB, count: 16)
        }
    }

    /// Frames `range` in the order an encoder stores them: a key frame, then
    /// in threes, the third first and the two drawn from it after. `leading`
    /// (an "open" group, as a film's own often are) stores the two shown
    /// just before the key frame after it: they need the group before.
    static func stored(_ range: Range<Int>, mark: UInt8 = 0, leading: Bool = false, run: Int = 3) -> [Frame] {
        var out = [Frame(shown: range.lowerBound, isKey: true, mark: mark)]
        if leading {
            out += (max(0, range.lowerBound - 2)..<range.lowerBound).map { Frame(shown: $0, mark: mark) }
        }
        var next = range.lowerBound + 1
        let end = leading ? range.upperBound - 2 : range.upperBound
        while next < end {
            let last = min(next + run - 1, end - 1)
            out.append(Frame(shown: last, mark: mark))
            out += (next..<last).map { Frame(shown: $0, mark: mark) }
            next = last + 1
        }
        return out
    }

    /// The ticks one picture of `coded` lasts: 25 a second.
    static let frameTicks: Int64 = 640

    /// A segment of `frames` in the order given, the first decoded at
    /// `decodedFrom` (a frame number), each a frame after the last, and shown
    /// `delay` frames after its number — the head start an encoder gives
    /// itself so that none is shown before it is decoded. Sound beside it
    /// for the same stretch, from `soundFrom` seconds.
    static func coded(_ frames: [Frame], decodedFrom first: Int, delay: Int = 2,
                      soundFrom: Double, soundSeconds: Double) -> [UInt8] {
        let sounds = UInt32((soundSeconds * 48000 / 1024).rounded())
        func moof(_ at: UInt32) -> [UInt8] {
            var rows: [UInt8] = []
            for (n, frame) in frames.enumerated() {
                let offset = Int32((frame.shown + delay - (first + n)) * Int(frameTicks))
                rows += be32(UInt32(frame.bytes.count)) + be32(frame.isKey ? 0x200_0000 : 0x101_0000) + be32(UInt32(bitPattern: offset))
            }
            let video = box("traf",
                box("tfhd", be32(0x02_0008) + be32(1) + be32(UInt32(frameTicks)))
                + box("tfdt", be32(0x0100_0000) + be64(Int64(first) * frameTicks))
                + box("trun", be32(0x0100_0E01) + be32(UInt32(frames.count)) + be32(at) + rows))
            let audio = box("traf",
                box("tfhd", be32(0x02_0038) + be32(2) + be32(1024) + be32(6) + be32(0x200_0000))
                + box("tfdt", be32(0x0100_0000) + be64(Int64((soundFrom * 48000).rounded())))
                + box("trun", be32(0x201) + be32(sounds) + be32(at + UInt32(frames.count * 20))
                      + (0..<sounds).flatMap { _ in be32(6) }))
            return box("moof", box("mfhd", be32(0) + be32(1)) + video + audio)
        }
        return box("styp", Array("msdh".utf8) + be32(0) + Array("msdhmsix".utf8))
            + moof(UInt32(moof(0).count + 8))
            + box("mdat", frames.flatMap(\.bytes) + (0..<sounds).flatMap { [0xEE, UInt8($0 & 0xFF), 0, 0, 0, 0] })
    }

    /// A picture run written the way build 28 wrote one when it cut a repeat
    /// out: every field beside every sample, numbered 1, each sample's length
    /// as it was — whatever had been taken out from among them.
    static func cutByBuild28(_ frames: [(frame: Frame, offset: Int32)], decodedFrom first: Int) -> [UInt8] {
        func moof(_ at: UInt32) -> [UInt8] {
            let rows = frames.flatMap {
                be32(UInt32(frameTicks)) + be32(UInt32($0.frame.bytes.count))
                    + be32($0.frame.isKey ? 0x200_0000 : 0x101_0000) + be32(UInt32(bitPattern: $0.offset))
            }
            return box("moof", box("mfhd", be32(0) + be32(1))
                       + box("traf", box("tfhd", be32(0x2_0000) + be32(1))
                             + box("tfdt", be32(0x100_0000) + be64(Int64(first) * frameTicks))
                             + box("trun", be32(0x100_0F01) + be32(UInt32(frames.count)) + be32(at) + rows)))
        }
        return box("styp", Array("msdh".utf8) + be32(0) + Array("msdhmsix".utf8))
            + moof(UInt32(moof(0).count + 8))
            + box("mdat", frames.flatMap(\.frame.bytes))
    }
}
