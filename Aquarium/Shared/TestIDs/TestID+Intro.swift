//  The first-run intro's identifiers (`IntroView`).

import Foundation

extension TestID {
    enum Intro {
        static let root = "intro.root"
        /// The screen showing: one per `IntroStep` raw value.
        static func step(_ step: String) -> String { "intro.step.\(step)" }
        /// The slot for a step's video or animation.
        static func art(_ step: String) -> String { "intro.art.\(step)" }
        static let title = "intro.title"
        static let skip = "intro.skip"
        static let back = "intro.back"
        static let next = "intro.next"
        static let basic = "intro.mode.basic"
        static let advanced = "intro.mode.advanced"
        static let language = "intro.language"
        static let qualityValue = "intro.quality.value"
        static let streamingNote = "intro.quality.note"
        static let transcodingWorks = "intro.quality.works"
        static let speedCheckNote = "intro.quality.speedCheckNote"
        static let transcodesNote = "intro.downloads.transcodesNote"
        static let downloadNote = "intro.downloads.note"
        static let transcodeHelp = "intro.transcodeHelp"
        static let seerrConnect = "intro.seerr.connect"
        static let seerrConnected = "intro.seerr.connected"
        static let seerrAskOwner = "intro.seerr.askOwner"
        static let appIcon = "intro.appearance.icon"
        /// "Run setup again" in Settings.
        static let runAgain = "settings.intro.runAgain"
    }
}
