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
    static func segment(audioStart start: Int64, frames: UInt32,
                        long: (frame: UInt32, length: UInt32)? = nil) -> [UInt8] {
        let video = box("traf",
                        box("tfhd", be32(0x02_0000) + be32(1))
                        + box("tfdt", be32(0x0100_0000) + be64(0))
                        + box("trun", be32(0x100) + be32(1) + be32(48048)))
        // Per-sample durations, each beside a size, the way ffmpeg writes them.
        var samples: [UInt8] = []
        for n in 0..<frames { samples += be32(long?.frame == n ? long!.length : 1024) + be32(300) }
        let audio = box("traf",
                        box("tfhd", be32(0x02_0000) + be32(2))
                        + box("tfdt", be32(0x0100_0000) + be64(start))
                        + box("trun", be32(0x301) + be32(frames) + be32(0) + samples))
        return box("moof", box("mfhd", be32(0) + be32(1)) + video + audio)
            + box("mdat", [UInt8](repeating: 7, count: 4096))
    }
}
