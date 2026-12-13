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

    /// The Apple TV's audio sync walkthrough (`AudioSyncIntroView`), shown
    /// the first time Settings → Audio sync opens.
    enum SyncIntro {
        static let root = "syncIntro.root"
        /// The card showing: one per `AudioSyncCard` raw value.
        static func card(_ card: String) -> String { "syncIntro.card.\(card)" }
        /// A card's animation slot; its value names the animation and whether it runs.
        static func art(_ card: String) -> String { "syncIntro.art.\(card)" }
        static let title = "syncIntro.title"
        static let next = "syncIntro.next"
        static let back = "syncIntro.back"
        static let skip = "syncIntro.skip"
        /// The last card's warning: loud, and flashing images.
        static let warning = "syncIntro.warning"
        /// The last card's button, on to the sync page.
        static let start = "syncIntro.start"
        /// "How it works" on the sync page: the cards again.
        static let howItWorks = "tvSettings.audioSync.howItWorks"
    }
}
