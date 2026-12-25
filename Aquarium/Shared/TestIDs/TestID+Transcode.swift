//  "Transcode Not Available": the greyed-out words beside every choice the
//  server won't convert for this account (`Views/TranscodeUnavailable.swift`).
//  One identifier per place the words can appear, so a test can say which.

import Foundation

extension TestID {
    enum Transcode {
        /// The words in a menu nobody named a place for.
        static let menuLine = "transcode.unavailable.menu"
        /// The words under a control nobody named a place for.
        static let caption = "transcode.unavailable.caption"

        // "Download Not Available": an account the server won't let download
        /// The words in a menu nobody named a place for.
        static let downloadMenuLine = "download.unavailable.menu"
        /// In the Download menu of a film, an episode, a season or a series.
        static let detailDownloadRefused = "download.unavailable.detail"
        /// In a card's press-and-hold Download menu.
        static let itemMenuDownloadRefused = "download.unavailable.item"
        /// In a song's, an album's or a playlist's menu.
        static let musicMenuDownloadRefused = "download.unavailable.music"
        /// "Download to Apple Watch" in a song's, an album's, a playlist's
        /// or a book's menu, on a phone with a watch.
        static let musicMenuWatchRefused = "download.unavailable.music.watch"
        /// Under Download quality in Settings.
        static let settingsDownloadRefused = "download.unavailable.settings"

        // Settings
        /// Under Streaming quality (iPhone, iPad, Apple TV).
        static let settingsStreaming = "transcode.unavailable.settings.streaming"
        /// Under the Mac's two Auto quality switches.
        static let settingsAuto = "transcode.unavailable.settings.auto"
        /// Under Download quality.
        static let settingsDownloads = "transcode.unavailable.settings.downloads"
        /// Under "Transcoded downloads at a time".
        static let settingsTranscodesAtOnce = "transcode.unavailable.settings.transcodesAtOnce"
        /// Under "Stream lossless on cellular" (audio conversion).
        static let settingsLossless = "transcode.unavailable.settings.lossless"
        /// At the head of the greyed-out options on the Apple TV's choice page.
        static let tvChoiceList = "transcode.unavailable.tv.choices"

        // The first-run intro
        static let introStreaming = "transcode.unavailable.intro.streaming"
        static let introDownloads = "transcode.unavailable.intro.downloads"

        // A title's page and its press-and-hold menu
        /// In the play-quality menu ("Play at…").
        static let detailPlay = "transcode.unavailable.detail.play"
        /// In the Download menu of a film, a season or a series.
        static let detailDownload = "transcode.unavailable.detail.download"
        /// In a card's press-and-hold Download menu.
        static let itemMenuDownload = "transcode.unavailable.item.download"
        /// In the not-enough-space prompt, where the smaller rungs would be.
        static let spacePrompt = "transcode.unavailable.spacePrompt"

        // The player
        /// At the head of the Quality card's greyed-out rungs.
        static let playerQuality = "transcode.unavailable.player.quality"
        /// In the Mac's Quality menu.
        static let playerMenuQuality = "transcode.unavailable.player.menuQuality"
        /// Under the Subtitles card's rows, for subtitles the server would
        /// have to draw into the picture.
        static let playerSubtitles = "transcode.unavailable.player.subtitles"
        /// Under the Audio card's rows, for tracks that need a new stream.
        static let playerAudio = "transcode.unavailable.player.audio"
    }
}
