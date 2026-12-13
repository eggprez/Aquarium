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

    /// The audio sync walkthrough (`AudioSyncIntroView`), shown on an iPhone
    /// or iPad the first time Measure Apple TV sync opens, and the Apple TV's
    /// one card (`AudioSyncPhoneCard`) the first time Audio sync opens.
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
        /// "How it works" on the iPhone's Measure Apple TV sync page: the cards again.
        static let howItWorks = "syncMeasure.howItWorks"
        /// The Apple TV's one card before Audio sync, sending the person to
        /// their iPhone, and its animation slot.
        static let phoneCard = "syncIntro.phone"
        static let phoneArt = "syncIntro.phone.art"
        /// "Start on your iPhone" on the Apple TV's Audio sync page: that card again.
        static let onPhone = "tvSettings.audioSync.onPhone"
    }
}
