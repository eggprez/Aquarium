//  Settings (every platform), sign-in, Quick Connect, Live TV and the guide.
//
//  Keys used here:
//  - a settings page: `SettingsPage.rawValue` — "account", "appearance",
//    "video", "audio", "music", "liveTV", "downloads",
//    "libraryCopy", "watch", "about" — plus the pages a page opens,
//    "stationMix" and "customPlaylist", and the Mac's two tabs with no page of
//    their own, "general" and "storage" (`MacSettingsPane.rawValue`).
//  - an account: `SavedSession.accountKey` ("<server>|<user id>").
//  - a server on the sign-in screen: its address as listed.
//  - a channel, a programme: its Jellyfin (or playlist) id.
//
//  A settings row is named for the preference it controls and the page of the
//  shared map (`SettingsPage`) that preference belongs to, wherever a platform
//  happens to draw it: `settings.audio.language` is on the Video tab on a Mac
//  and the Video page on an Apple TV, and is still `settings.audio.language`.
//  The Apple TV's rows reuse these names; `TVSettings` holds only what a
//  television alone has.

import Foundation

extension TestID {
    // MARK: - Settings

    enum Settings {
        /// The first page: the list of pages on a phone, an iPad and an Apple
        /// TV; the whole form on a Mac when it is not drawn as tabs.
        static let root = "settings.root"
        /// The Mac's Settings window (the tab view).
        static let window = "settings.window.root"
        /// One page (or Mac tab) of settings, by page key.
        static func pageRoot(_ page: String) -> String { "settings.\(page).root" }
        /// The first page's row that opens a page, by page key.
        static func pageLink(_ page: String) -> String { "settings.page.\(page)" }
        /// The Basic/Advanced switch: the last thing on the first page (on a
        /// Mac, on the General tab).
        static let advancedMode = "settings.advanced.mode"
        /// In basic mode, the row at the foot of a page (or Mac tab) that
        /// opens its advanced settings, by page key; what it opens (a page
        /// on a phone, an iPad and an Apple TV); and the line there saying
        /// where to turn advanced mode on.
        static func advancedMenu(_ page: String) -> String { "settings.\(page).advanced" }
        static func advancedMenuRoot(_ page: String) -> String { "settings.\(page).advanced.root" }
        static let advancedMenuNote = "settings.advanced.note"
        /// One option of a picker row: the row's own name, then the option's
        /// raw value — `settings.appearance.theme.dark`. An empty raw value
        /// (the "file's choice" language) is `<row>.`.
        static func option(_ row: String, _ key: String) -> String { "\(row).\(key)" }
        /// The text beside a slider or stepper row that shows what is set.
        static func value(_ row: String) -> String { "\(row).value" }

        /// iPad, two columns: the list of pages, and the heading over the
        /// page beside it.
        static let splitList = "settings.split.list"
        static let splitPageTitle = "settings.split.pageTitle"

        // General
        static let cloudSync = "settings.general.cloudSync"
        /// What stands in for the iCloud switch's sentence when iCloud can't
        /// be used (the Apple TV's row; the footer elsewhere).
        static let cloudUnavailable = "settings.general.cloudUnavailable"

        // Account: the facts about the connection. Each is the value shown.
        static let accountSignedInAs = "settings.account.signedInAs"
        static let accountServer = "settings.account.server"
        static let accountConnection = "settings.account.connection"
        static let accountIdentity = "settings.account.identity"
        static let accountAccessToken = "settings.account.accessToken"
        static let accountStatus = "settings.account.status"
        static let accountNotConnected = "settings.account.notConnected"
        static let signOut = "settings.account.signOut"
        static let signOutBusy = "settings.account.signOutBusy"
        /// The confirmation dialog's two buttons.
        static let signOutConfirm = "settings.account.signOutConfirm"
        static let signOutCancel = "settings.account.signOutCancel"

        // Accounts on this device
        /// The Mac's table of accounts.
        static let accountsList = "settings.accounts.list"
        /// An account's row: tap (or select, on a Mac) to switch to it.
        static func account(_ key: String) -> String { "settings.accounts.account.\(key)" }
        /// The Mac's "Signed In" beside the account in use.
        static func accountSignedInMark(_ key: String) -> String { "settings.accounts.signedInMark.\(key)" }
        static func accountSwitching(_ key: String) -> String { "settings.accounts.switching.\(key)" }
        /// "Switch to <name>": the Mac's context menu, the Apple TV's dialog.
        static func accountSwitch(_ key: String) -> String { "settings.accounts.switch.\(key)" }
        /// "Sign Out of This Device": context menu, swipe action, the Apple
        /// TV's dialog.
        static func accountRemove(_ key: String) -> String { "settings.accounts.remove.\(key)" }
        static let addAccount = "settings.accounts.add"
        /// SyncPlay: asks which of the server's groups to join.
        static let syncPlay = "settings.syncPlay"
        /// The Mac's − and Switch buttons, which act on the selected row.
        static let removeSelectedAccount = "settings.accounts.removeSelected"
        static let switchSelectedAccount = "settings.accounts.switchSelected"
        static let removeAccountConfirm = "settings.accounts.removeConfirm"
        static let removeAccountCancel = "settings.accounts.removeCancel"

        // Appearance (General on a Mac and an Apple TV)
        static let theme = "settings.appearance.theme"
        static let appIcon = "settings.appearance.appIcon"
        /// The icon in use, under the Mac's Dock Icon row.
        static let appIconValue = "settings.appearance.appIconValue"
        static let tabBar = "settings.appearance.tabBar"
        static let hideContinueMovies = "settings.appearance.hideContinueMovies"
        static let hideContinueShows = "settings.appearance.hideContinueShows"
        static let clearAbandoned = "settings.appearance.clearAbandoned"
        static let nextUpDays = "settings.appearance.nextUpDays"
        static let nextUpInProgress = "settings.appearance.nextUpInProgress"
        static let nextUpRewatching = "settings.appearance.nextUpRewatching"

        // Video
        /// Default quality. Options: "auto", "0" (Direct Play), or the rung's
        /// bitrate.
        static let videoQuality = "settings.video.quality"
        static let videoPowerAwareQuality = "settings.video.powerAwareQuality"
        static let videoSpeedCheck = "settings.video.speedCheck"
        /// Options: "fit", "fill".
        static let videoFraming = "settings.video.framing"
        // The picture controls were removed on 2026-12-12. Their ids stay so
        // tests can check the rows are gone.
        static let videoBrightness = "settings.video.brightness"
        static let videoContrast = "settings.video.contrast"
        static let videoSaturation = "settings.video.saturation"
        static let videoGamma = "settings.video.gamma"
        static let videoZoom = "settings.video.zoom"
        /// Options keyed by the ratio ("0.0" is the file's own).
        static let videoAspect = "settings.video.aspect"
        static let videoResetPicture = "settings.video.resetPicture"
        static let videoNightMode = "settings.video.nightMode"
        static let videoEngine = "settings.video.engine"
        static let videoBatterySaver = "settings.video.batterySaver"
        static let videoSkipInterval = "settings.video.skipInterval"
        static let videoHideControlsAfter = "settings.video.hideControlsAfter"
        static let videoShowsRemainingTime = "settings.video.showsRemainingTime"
        static let videoResume = "settings.video.resume"
        static let videoAutoplayNext = "settings.video.autoplayNext"

        // Audio
        /// Options keyed by language code.
        static let audioLanguage = "settings.audio.language"
        static let audioDownmix = "settings.audio.downmix"
        /// The Mac's one delay, options keyed by milliseconds. The Apple TV
        /// has a row a frame rate: `TVSettings.audioDelay`.
        static let audioDelay = "settings.audio.delay"
        /// The phone's "Measure Apple TV sync" link.
        static let audioMeasureSync = "settings.audio.measureSync"
        /// The Equalizer row (a link on a phone and an iPad, a button on a
        /// Mac) and what it opens: page key "equalizer".
        static let equalizer = "settings.audio.equalizer"
        static let equalizerOn = "settings.equalizer.on"
        static let equalizerMusicOnly = "settings.equalizer.musicOnly"
        /// The profile in use, options keyed by `TestID.key(name)`.
        static let equalizerProfile = "settings.equalizer.profile"
        static let equalizerEmpty = "settings.equalizer.noProfiles"
        static let equalizerImport = "settings.equalizer.import"
        static let equalizerPaste = "settings.equalizer.paste"
        static let equalizerNew = "settings.equalizer.new"
        /// A band's slider, by its place from 0 (bass first); its value is
        /// its gain in words. Presets, and the button that flattens.
        static func equalizerBand(_ index: Int) -> String { "settings.equalizer.band.\(index)" }
        static let equalizerPresets = "settings.equalizer.presets"
        static func equalizerPreset(_ key: String) -> String { "settings.equalizer.preset.\(key)" }
        static let equalizerReset = "settings.equalizer.reset"
        /// The switch that lets the preamp look after itself.
        static let equalizerAutoLevel = "settings.equalizer.autoLevel"
        /// The drawn curve; its value is the profile's summary in words.
        static let equalizerCurve = "settings.equalizer.curve"
        static let equalizerName = "settings.equalizer.name"
        static let equalizerPreamp = "settings.equalizer.preamp"
        /// Shown while the profile makes anything louder than it was, and
        /// the button there that lowers the preamp to fit.
        static let equalizerClipWarning = "settings.equalizer.clipWarning"
        static let equalizerFitPreamp = "settings.equalizer.fitPreamp"
        /// A filter's row, by its place in the list from 0, and the controls
        /// inside it once it is open.
        static func equalizerFilter(_ index: Int) -> String { "settings.equalizer.filter.\(index)" }
        static func equalizerFilterOn(_ index: Int) -> String { "settings.equalizer.filter.\(index).on" }
        static func equalizerFilterKind(_ index: Int) -> String { "settings.equalizer.filter.\(index).kind" }
        static func equalizerFilterFrequency(_ index: Int) -> String { "settings.equalizer.filter.\(index).frequency" }
        static func equalizerFilterGain(_ index: Int) -> String { "settings.equalizer.filter.\(index).gain" }
        static func equalizerFilterQ(_ index: Int) -> String { "settings.equalizer.filter.\(index).q" }
        static func equalizerFilterRemove(_ index: Int) -> String { "settings.equalizer.filter.\(index).remove" }
        static let equalizerAddFilter = "settings.equalizer.addFilter"
        static let equalizerExport = "settings.equalizer.export"
        static let equalizerDelete = "settings.equalizer.delete"
        /// The Mac sheet's Done.
        static let equalizerDone = "settings.equalizer.done"

        // Subtitles
        /// Options: a language code, "off", the forced-only value, or empty.
        static let subtitlesLanguage = "settings.subtitles.language"
        static let subtitlesForcedOnly = "settings.subtitles.forcedOnly"
        static let subtitlesSize = "settings.subtitles.size"
        static let subtitlesBackground = "settings.subtitles.background"

        // Music
        static let musicAutoplay = "settings.music.autoplay"
        static let musicNormalizeVolume = "settings.music.normalizeVolume"
        static let musicLosslessOnCellular = "settings.music.losslessOnCellular"
        static let musicMixSource = "settings.music.mixSource"
        static let musicRomanize = "settings.music.romanize"
        /// The row that opens the Station mix page.
        static let musicStationMix = "settings.music.stationMix"

        // Station mix (a section of Music on a Mac, a page elsewhere)
        /// Options keyed by `TestID.key(<preset name>)`.
        static let stationMixPreset = "settings.stationMix.preset"
        /// A dial's stepper (a list of numbers on an Apple TV), by
        /// `MixPoints.Dial.rawValue`.
        static func stationMixDial(_ dial: String) -> String { "settings.stationMix.dial.\(dial)" }
        /// The warning under a dial the library's tags can't serve.
        static func stationMixDialWarning(_ dial: String) -> String { "settings.stationMix.dialWarning.\(dial)" }
        /// "N of M points left".
        static let stationMixPointsLeft = "settings.stationMix.pointsLeft"

        // Live TV
        static let liveTVSource = "settings.liveTV.source"
        /// The phone's row that opens the Custom playlist page.
        static let liveTVCustomPlaylist = "settings.liveTV.customPlaylist"
        static let liveTVPlaylistURL = "settings.liveTV.playlistURL"
        static let liveTVGuideURL = "settings.liveTV.guideURL"
        static let liveTVUserAgent = "settings.liveTV.userAgent"
        /// Options keyed by minutes.
        static let liveTVRefreshInterval = "settings.liveTV.refreshInterval"
        static let liveTVRefreshNow = "settings.liveTV.refreshNow"
        /// "Last read: …", what the playlist produced.
        static let liveTVPlaylistSummary = "settings.liveTV.playlistSummary"
        /// The channel-artwork check: its button, spinner, the "no channels
        /// yet" line, and a line of its report by `TestID.key(<channel>)`.
        static let liveTVArtworkCheck = "settings.liveTV.artworkCheck"
        static let liveTVArtworkBusy = "settings.liveTV.artworkBusy"
        static let liveTVArtworkEmpty = "settings.liveTV.artworkEmpty"
        static func liveTVArtworkResult(_ channel: String) -> String { "settings.liveTV.artworkResult.\(channel)" }

        // Downloads (Storage on a Mac)
        /// Options keyed by `TestID.key(<quality label>)`.
        static let downloadsQuality = "settings.downloads.quality"
        static let downloadsConcurrency = "settings.downloads.concurrency"
        static let downloadsWifiOnly = "settings.downloads.wifiOnly"
        static let downloadsShowInFinder = "settings.downloads.showInFinder"
        /// Options keyed by the language code; `same` is Same as playback.
        static let downloadsAudioLanguage = "settings.downloads.audioLanguage"

        // Library copy (Storage on a Mac)
        static let libraryCopyKeep = "settings.libraryCopy.keep"
        static let libraryCopyStatus = "settings.libraryCopy.status"
        static let libraryCopyContents = "settings.libraryCopy.contents"
        static let libraryCopySyncNow = "settings.libraryCopy.syncNow"
        static let libraryCopySyncBusy = "settings.libraryCopy.syncBusy"
        static let libraryCopyDelete = "settings.libraryCopy.delete"
        static let libraryCopyDeleteConfirm = "settings.libraryCopy.deleteConfirm"
        static let libraryCopyDeleteCancel = "settings.libraryCopy.deleteCancel"

        // About
        static let aboutVersion = "settings.about.version"
        static let aboutEngine = "settings.about.engine"
        static let aboutText = "settings.about.text"
        static let aboutSaveLog = "settings.about.saveLog"
        static let aboutSaveLogBusy = "settings.about.saveLogBusy"
        static let aboutShareLog = "settings.about.shareLog"
    }

    // MARK: - TVSettings

    /// What only the Apple TV's Settings has. Its rows are otherwise the
    /// `Settings` names, and its pages `Settings.pageRoot(<page>)`.
    enum TVSettings {
        /// The panel on the left: the title of whatever the selector is on.
        static let panel = "tvSettings.panel.root"
        static let panelTitle = "tvSettings.panel.title"
        /// The heading over a pushed page's rows.
        static let pageTitle = "tvSettings.page.title"

        /// Audio sync: what to set before measuring.
        static let syncBefore = "tvSettings.audioSync.before"

        /// The list a choice row opens.
        static let choiceList = "tvSettings.choice.root"
        /// One option in that list, by `String(describing:)` of its value:
        /// an enum's case name, a number ("30", "1.5"), "true"/"false", a
        /// language code, or "Optional(…)"/"nil" for the quality's bitrate.
        static func choiceOption(_ value: String) -> String { "tvSettings.choice.option.\(value)" }

        /// The audio delay row for one frame rate (24, 25, 30, 50, 60); it
        /// opens the sync test.
        static func audioDelay(_ fps: Int) -> String { "tvSettings.audio.delay.\(fps)" }
        /// The flashing-images warning before the sync test: Play the test.
        static let syncTestPlay = "tvSettings.syncTest.play"
        /// The flashing-images warning before the sync test: Cancel.
        static let syncTestCancel = "tvSettings.syncTest.cancel"

        /// The alert a text row (a playlist address, a user agent) opens: its
        /// field, Save and Cancel. The row itself is its `Settings` name.
        static let textEntryField = "tvSettings.textEntry.field"
        static let textEntrySave = "tvSettings.textEntry.save"
        static let textEntryCancel = "tvSettings.textEntry.cancel"

        /// The dialog a press on another account opens: its Cancel. Switch
        /// and Sign Out are `Settings.accountSwitch` / `accountRemove`.
        static let accountActionsCancel = "tvSettings.accounts.actionsCancel"
    }

    // MARK: - WatchSettings

    /// Settings → Apple Watch on the phone, and the pages it opens.
    enum WatchSettings {
        static let root = "watchSettings.root"
        /// The card at the top: one combined element (title, detail, reach).
        static let statusCard = "watchSettings.status.card"
        static let kept = "watchSettings.row.kept"
        static let storage = "watchSettings.row.storage"
        static let transfers = "watchSettings.row.transfers"
        static let diagnostics = "watchSettings.row.diagnostics"
        static let syncNow = "watchSettings.sync.now"
        static let pendingEvents = "watchSettings.history.pending"
        static let lastForwarded = "watchSettings.history.lastForwarded"
        static let forwardNow = "watchSettings.history.forwardNow"
        static let sendSignIn = "watchSettings.support.sendSignIn"

        // Kept on the watch
        static let keptRoot = "watchSettings.kept.root"
        /// "Download Not Available", for an account that may not download.
        static let keptRefused = "watchSettings.kept.refused"
        /// A row of the Sent list, by want id; its swipe action.
        static func want(_ id: String) -> String { "watchSettings.kept.want.\(id)" }
        static func wantRemove(_ id: String) -> String { "watchSettings.kept.wantRemove.\(id)" }
        static let keptSyncNow = "watchSettings.kept.syncNow"
        static let keepsBooks = "watchSettings.kept.books"
        /// "Loading playlists…" / "No playlists on this server."
        static let playlistsEmpty = "watchSettings.kept.playlistsEmpty"
        static func playlist(_ id: String) -> String { "watchSettings.kept.playlist.\(id)" }

        // Storage on the watch
        static let storageRoot = "watchSettings.storage.root"
        static let storageTotal = "watchSettings.storage.total"
        static let storageFree = "watchSettings.storage.free"
        static let storageInFlight = "watchSettings.storage.inFlight"
        /// One thing on the watch, by group id; its swipe action.
        static func storageGroup(_ id: String) -> String { "watchSettings.storage.group.\(id)" }
        static func storageGroupRemove(_ id: String) -> String { "watchSettings.storage.groupRemove.\(id)" }
        static let storageRemoveAll = "watchSettings.storage.removeAll"
        static let storageRemoveAllConfirm = "watchSettings.storage.removeAllConfirm"
        static let storageWaiting = "watchSettings.storage.waiting"

        // Transfers
        static let transfersRoot = "watchSettings.transfers.root"
        static let transfersEmpty = "watchSettings.transfers.empty"
        /// One transfer's row (a combined element), by relay item id, and
        /// its Cancel: the button in the row and the swipe action.
        static func transfer(_ id: String) -> String { "watchSettings.transfers.item.\(id)" }
        static func transferCancel(_ id: String) -> String { "watchSettings.transfers.cancel.\(id)" }
        static let transfersCancelAll = "watchSettings.transfers.cancelAll"
        static let transfersCancelAllConfirm = "watchSettings.transfers.cancelAllConfirm"
        static let transfersClearFailed = "watchSettings.transfers.clearFailed"

        // Diagnostics
        static let diagnosticsRoot = "watchSettings.diagnostics.root"
        static let fetchWatchLog = "watchSettings.diagnostics.fetchWatchLog"
        /// A saved log's share row, by file name; its swipe action.
        static func log(_ fileName: String) -> String { "watchSettings.diagnostics.log.\(fileName)" }
        static func logDelete(_ fileName: String) -> String { "watchSettings.diagnostics.logDelete.\(fileName)" }
    }

    // MARK: - TabBarSettings

    /// Settings → Tab Bar (Sidebar on an iPad).
    enum TabBarSettings {
        static let root = "tabBarSettings.root"
        /// Home, which is always first and can't be moved.
        static let home = "tabBarSettings.row.home"
        /// A section's row, by `AppSection.id`. Drag it to reorder.
        static func row(_ section: String) -> String { "tabBarSettings.row.\(section)" }
        /// "Tab bar" or "More" at the end of that row.
        static func placement(_ section: String) -> String { "tabBarSettings.placement.\(section)" }
        static let reset = "tabBarSettings.toolbar.reset"
    }

    // MARK: - AppIconSettings

    /// Settings → App Icon.
    enum AppIconSettings {
        static let root = "appIconSettings.root"
        /// A shelf of icons, by `TestID.key(<its heading>)`.
        static func shelf(_ key: String) -> String { "appIconSettings.shelf.\(key)" }
        /// An icon's tile, by `AppIconChoice.id` (the icon's name; "AppIcon"
        /// for the original). Selected when it is the one in use.
        static func icon(_ name: String) -> String { "appIconSettings.icon.\(name)" }
        /// The Mac sheet's Done button.
        static let done = "appIconSettings.done"
    }

    // MARK: - Login

    /// The sign-in screen, as the whole window or as the add-account sheet.
    enum Login {
        static let root = "login.root"
        /// The card (the Mac's form) holding the fields.
        static let form = "login.form.root"
        /// The "aquarium" wordmark (bubble for the dot on the i) over the form.
        static let wordmark = "login.wordmark"

        // The server
        static let serverField = "login.server.field"
        static let connect = "login.server.connect"
        /// A server found on the network, by address. On a Mac the row's name
        /// carries it: click to fill the field, double-click to connect.
        static func discoveredServer(_ address: String) -> String { "login.server.discovered.\(address)" }
        /// A server signed in to before, by address.
        static func knownServer(_ address: String) -> String { "login.server.known.\(address)" }
        /// The spinner shown while the network is still being searched.
        static let discovering = "login.server.discovering"
        /// The Mac's context-menu Connect on a server row.
        static let serverMenuConnect = "login.server.menuConnect"

        // What the server answered
        static let serverBanner = "login.banner.root"
        static let serverName = "login.banner.name"
        /// "Jellyfin <version> · <address>".
        static let serverDetail = "login.banner.detail"
        /// HTTPS/HTTP (Encrypted/Not Encrypted on a Mac).
        static let serverSecurity = "login.banner.security"
        static let serverInsecureWarning = "login.banner.insecureWarning"
        /// "Use a different server": back to the address field.
        static let differentServer = "login.banner.differentServer"

        // Signing in
        static let username = "login.credentials.username"
        static let password = "login.credentials.password"
        static let signIn = "login.credentials.signIn"
        /// One of the server's users, by user id: fills the name in (and
        /// signs straight in where there is no password).
        static func user(_ id: String) -> String { "login.users.user.\(id)" }
        /// The Mac's context-menu "Sign In as …" on a user row.
        static let userMenuSignIn = "login.users.menuSignIn"
        static let error = "login.status.error"
        /// The Mac's spinner beside the buttons.
        static let busy = "login.status.busy"
        /// The add-account sheet's Cancel.
        static let cancel = "login.sheet.cancel"

        // Quick Connect
        /// "Sign in with a Quick Connect code instead" and its way back, on
        /// a phone, an iPad and an Apple TV: one button that flips.
        static let modeSwitch = "login.mode.switch"
        /// The Mac's Password / Quick Connect segmented control, and its
        /// segments ("password", "quickConnect").
        static let modePicker = "login.mode.picker"
        static func modeOption(_ mode: String) -> String { "login.mode.option.\(mode)" }
        static let quickConnectPanel = "login.quickConnect.root"
        /// The six-digit code. Its label reads the digits apart.
        static let quickConnectCode = "login.quickConnect.code"
        /// The spinner while a code is being asked for.
        static let quickConnectLoading = "login.quickConnect.loading"
        static let quickConnectWaiting = "login.quickConnect.waiting"
        static let quickConnectExpired = "login.quickConnect.expired"
        static let quickConnectNewCode = "login.quickConnect.newCode"
        /// The Mac's Copy Code.
        static let quickConnectCopy = "login.quickConnect.copy"

        // Accounts already on this device ("Who's watching?")
        static let accounts = "login.accounts.root"
        /// Apple TV: why an account is being asked for after the update.
        static let whoIsThis = "login.accounts.whoIsThis"
        /// A saved account, by account key: continue as them.
        static func account(_ key: String) -> String { "login.accounts.account.\(key)" }
        /// The Mac's Continue button and context-menu "Continue as …".
        static let accountContinue = "login.accounts.continue"
        static let accountMenuContinue = "login.accounts.menuContinue"
    }

    // MARK: - QuickConnect

    /// Settings → Account → Quick Connect: approving another device's code.
    enum QuickConnect {
        static let codeField = "quickConnect.approve.code"
        static let approve = "quickConnect.approve.button"
        static let busy = "quickConnect.approve.busy"
        /// The confirmation dialog's two buttons.
        static let confirm = "quickConnect.approve.confirm"
        static let cancel = "quickConnect.approve.cancel"
        /// What came of it: the pill (Approved / Not approved) and the line.
        static let outcome = "quickConnect.outcome.pill"
        static let outcomeText = "quickConnect.outcome.text"
    }

    // MARK: - LiveTV

    /// The Live TV screen around the guide. Channels and programmes are the
    /// guide's: `Guide.channel`, `Guide.programme`.
    enum LiveTV {
        static let root = "liveTV.root"
        /// The phone's and iPad's own heading.
        static let title = "liveTV.header.title"
        static let loading = "liveTV.state.loading"
        static let error = "liveTV.state.error"
        static let empty = "liveTV.state.empty"
        /// The Mac's toolbar Refresh.
        static let refresh = "liveTV.toolbar.refresh"
    }

    // MARK: - Guide

    enum Guide {
        static let root = "guide.root"
        /// The spinner while programmes load.
        static let loading = "guide.status.loading"
        /// A channel's cell in the column down the left: press to tune.
        static func channel(_ id: String) -> String { "guide.channel.cell.\(id)" }
        /// A programme's cell, by programme id: press to tune its channel.
        static func programme(_ id: String) -> String { "guide.programme.cell.\(id)" }
        /// The one cell a channel with no guide data has, by channel id.
        static func noProgramme(_ channelId: String) -> String { "guide.programme.none.\(channelId)" }
        /// A half-hour mark on the time ruler, by position (0 = the left).
        static func timeMark(_ index: Int) -> String { "guide.ruler.mark.\(index)" }

        /// "Guide unavailable": the strip over the grid, its message, Retry.
        static let errorBanner = "guide.error.banner"
        static let errorMessage = "guide.error.message"
        static let errorRetry = "guide.error.retry"
        /// The Mac's whole-grid "Guide Unavailable" and its Retry.
        static let unavailable = "guide.error.unavailable"
        static let unavailableRetry = "guide.error.unavailableRetry"
        /// Nothing in the channel list matches the Mac's filter.
        static let noMatches = "guide.state.noMatches"

        // The Mac's toolbar and header
        static let earlier = "guide.toolbar.earlier"
        static let now = "guide.toolbar.now"
        static let later = "guide.toolbar.later"
        /// The date-and-time picker the toolbar used to carry (removed
        /// 2026-12-17); kept so a test can say it is gone.
        static let datePicker = "guide.toolbar.date"
        /// "More Hours" at the end of the ruler.
        static let moreHours = "guide.ruler.moreHours"

        // The Mac's programme popover (Show Info, or the space bar)
        static let info = "guide.info.root"
        static let infoTitle = "guide.info.title"
        static let infoEpisode = "guide.info.episode"
        static let infoTime = "guide.info.time"
        static let infoChannel = "guide.info.channel"
        static let infoOverview = "guide.info.overview"
        static let infoPlay = "guide.info.play"

        // The Mac's context menu on a cell
        static let menuPlay = "guide.menu.play"
        static let menuInfo = "guide.menu.info"
        static let menuCopyTitle = "guide.menu.copyTitle"
    }
}

// MARK: - The server dashboard
//
//  Settings → Account's dashboard rows and the pages they open (iPhone, iPad,
//  Mac, Apple TV). Keys: a page is `AdminPage.rawValue` ("overview",
//  "sessions", "activity", "logs"; later phases add theirs), a session its
//  Jellyfin session id, an activity entry its numeric id, a log file its file
//  name as the server lists it.

extension TestID {
    enum Admin {
        /// A row on the Account page that opens a dashboard page, by page
        /// key. Absent for an account that isn't an administrator.
        static func pageLink(_ page: String) -> String { "admin.page.\(page)" }
        /// A dashboard page, by page key.
        static func pageRoot(_ page: String) -> String { "admin.\(page).root" }

        /// The sentence a page shows when the server refuses this account.
        static let notAllowed = "admin.notAllowed"
        /// A page's load failure, and its Try Again button.
        static let failed = "admin.failed"
        static let retry = "admin.retry"

        // Overview: the value of each fact.
        static let overviewServerName = "admin.overview.serverName"
        static let overviewVersion = "admin.overview.version"
        static let overviewOS = "admin.overview.os"
        static let overviewStatus = "admin.overview.status"
        /// One of the server's folders, by `TestID.key` of its name.
        static func overviewPath(_ key: String) -> String { "admin.overview.path.\(key)" }
        /// The storage group (anchor); absent on a server without storage.
        static let overviewStorage = "admin.overview.storage"

        // Active sessions.
        static func session(_ id: String) -> String { "admin.sessions.session.\(id)" }
        /// The sentence shown when nobody has been active.
        static let sessionsEmpty = "admin.sessions.empty"

        // Activity.
        static func activityEntry(_ id: Int64) -> String { "admin.activity.entry.\(id)" }
        static let activityEmpty = "admin.activity.empty"
        /// The row at the foot that loads the next page.
        static let activityMore = "admin.activity.more"

        // Logs.
        static func logFile(_ name: String) -> String { "admin.logs.file.\(name)" }
        static let logsEmpty = "admin.logs.empty"
        /// The reader for one file (anchor), its lines, filter, share and save.
        static let logReader = "admin.log.root"
        static func logLine(_ index: Int) -> String { "admin.log.line.\(index)" }
        static let logShare = "admin.log.share"
        static let logSave = "admin.log.save"
        static let logToEnd = "admin.log.toEnd"
        static let logTruncated = "admin.log.truncated"

        // Phase 2. Pages "tasks" and "devices" use `pageLink`/`pageRoot`.

        // Session controls, by session id: shown only for a session that
        // takes commands. The message alert's field and Send; Stop's
        // confirmation.
        static func sessionMessage(_ id: String) -> String { "admin.sessions.message.\(id)" }
        static func sessionPause(_ id: String) -> String { "admin.sessions.pause.\(id)" }
        static func sessionStop(_ id: String) -> String { "admin.sessions.stop.\(id)" }
        static let sessionStopConfirm = "admin.sessions.stopConfirm"
        static let messageField = "admin.message.field"
        static let messageSend = "admin.message.send"

        // Overview actions; the confirmations' destructive buttons; the
        // restart / shut-down banner and its OK.
        static let overviewScan = "admin.overview.scan"
        static let overviewScanStatus = "admin.overview.scanStatus"
        static let overviewScanProgress = "admin.overview.scanProgress"
        static let overviewRestart = "admin.overview.restart"
        static let overviewShutdown = "admin.overview.shutdown"
        static let restartConfirm = "admin.overview.restartConfirm"
        static let shutdownConfirm = "admin.overview.shutdownConfirm"
        static let powerBanner = "admin.overview.power"
        static let powerDismiss = "admin.overview.powerDismiss"

        // Scheduled tasks: a row by the task's Key ("RefreshLibrary",
        // "KeyframeExtraction"; its id when it has none). The task page
        // (anchor), its state, bar, Run and Stop, its triggers by position,
        // Add, and the trigger editor (anchor) with its pickers, summary,
        // Save and Delete.
        static func task(_ key: String) -> String { "admin.tasks.task.\(key)" }
        static let tasksEmpty = "admin.tasks.empty"
        static let taskRoot = "admin.task.root"
        static let taskStatus = "admin.task.status"
        static let taskProgress = "admin.task.progress"
        static let taskRun = "admin.task.run"
        static let taskStop = "admin.task.stop"
        static func taskTrigger(_ index: Int) -> String { "admin.task.trigger.\(index)" }
        static let taskNoTriggers = "admin.task.noTriggers"
        static let taskAddTrigger = "admin.task.addTrigger"
        static let triggerEditor = "admin.trigger.root"
        static let triggerKind = "admin.trigger.kind"
        static let triggerDay = "admin.trigger.day"
        static let triggerTime = "admin.trigger.time"
        static let triggerInterval = "admin.trigger.interval"
        static let triggerLimit = "admin.trigger.limit"
        static let triggerSummary = "admin.trigger.summary"
        static let triggerSave = "admin.trigger.save"
        static let triggerDelete = "admin.trigger.delete"

        // Devices: a row by device id; "This device" on the app's own; the
        // row that shows more; the device sheet (anchor), its name field,
        // Save, Cancel, Delete and Delete's confirmation.
        static func device(_ id: String) -> String { "admin.devices.device.\(id)" }
        static let deviceThis = "admin.devices.this"
        static let devicesEmpty = "admin.devices.empty"
        static let devicesMore = "admin.devices.more"
        static let deviceSheet = "admin.device.root"
        static let deviceName = "admin.device.name"
        static let deviceSave = "admin.device.save"
        static let deviceCancel = "admin.device.cancel"
        static let deviceDelete = "admin.device.delete"
        static let deviceDeleteConfirm = "admin.device.deleteConfirm"

        // Phase 3 (iPhone, iPad, Mac). Page "users" uses `pageLink`/`pageRoot`.
        // A user row by user id; Add; the add sheet (anchor) with its name,
        // password, all-libraries switch, a library by id, Create and Cancel.
        static func user(_ id: String) -> String { "admin.users.user.\(id)" }
        static let userAdd = "admin.users.add"
        static let newUserSheet = "admin.newUser.root"
        static let newUserName = "admin.newUser.name"
        static let newUserPassword = "admin.newUser.password"
        static let newUserAllLibraries = "admin.newUser.allLibraries"
        static func newUserLibrary(_ id: String) -> String { "admin.newUser.library.\(id)" }
        static let newUserCreate = "admin.newUser.create"
        static let newUserCancel = "admin.newUser.cancel"
        static let newUserError = "admin.newUser.error"

        // A user's page (anchor): its marks, a link to each part by
        // `AdminUserPart.rawValue` ("profile", "access", "parental",
        // "password"), Delete, and the typed confirmation's field and button.
        static let userRoot = "admin.user.root"
        static let userAdminMark = "admin.user.adminMark"
        static let userDisabledMark = "admin.user.disabledMark"
        static func userPart(_ part: String) -> String { "admin.user.part.\(part)" }
        static let userDelete = "admin.user.delete"
        static let userDeleteSheet = "admin.user.deleteSheet"
        static let userDeleteField = "admin.user.deleteField"
        static let userDeleteConfirm = "admin.user.deleteConfirm"
        static let userDeleteCancel = "admin.user.deleteCancel"
        /// Why an action isn't offered (own account, last administrator).
        static let userGuardNote = "admin.user.guardNote"

        // A part's page (anchor, by part), its Save, the error line, and the
        // controls: profile's name, switches by policy key ("IsAdministrator",
        // "EnableContentDownloading"…), SyncPlay, bitrate, sign-in attempts and
        // sessions; access's all-libraries / all-devices / all-channels
        // switches and a library, device or channel by id; parental's rating,
        // tags (field, Add, a tag by text), unrated kinds by `UnratedItem`, and
        // schedules; password's two fields, Set and Reset with its confirm.
        static func userPartRoot(_ part: String) -> String { "admin.userPart.\(part).root" }
        static let userSave = "admin.userPart.save"
        static let userError = "admin.userPart.error"
        static let userSaved = "admin.userPart.saved"
        static let userName = "admin.userPart.name"
        static func userFlag(_ key: String) -> String { "admin.userPart.flag.\(key)" }
        static let userSyncPlay = "admin.userPart.syncPlay"
        static let userBitrate = "admin.userPart.bitrate"
        static let userLoginAttempts = "admin.userPart.loginAttempts"
        static let userSessions = "admin.userPart.sessions"
        static let userAllLibraries = "admin.userPart.allLibraries"
        static func userLibrary(_ id: String) -> String { "admin.userPart.library.\(id)" }
        static let userAllDevices = "admin.userPart.allDevices"
        static func userDevice(_ id: String) -> String { "admin.userPart.device.\(id)" }
        static let userAllChannels = "admin.userPart.allChannels"
        static func userChannel(_ id: String) -> String { "admin.userPart.channel.\(id)" }
        static let userRating = "admin.userPart.rating"
        static func userTagField(_ list: String) -> String { "admin.userPart.tagField.\(list)" }
        static func userTagAdd(_ list: String) -> String { "admin.userPart.tagAdd.\(list)" }
        static func userTag(_ list: String, _ tag: String) -> String { "admin.userPart.tag.\(list).\(tag)" }
        static func userUnrated(_ kind: String) -> String { "admin.userPart.unrated.\(kind)" }
        static func userSchedule(_ index: Int) -> String { "admin.userPart.schedule.\(index)" }
        static let userScheduleAdd = "admin.userPart.scheduleAdd"
        static let scheduleEditor = "admin.schedule.root"
        static let scheduleDay = "admin.schedule.day"
        static let scheduleStart = "admin.schedule.start"
        static let scheduleEnd = "admin.schedule.end"
        static let scheduleSave = "admin.schedule.save"
        static let scheduleDelete = "admin.schedule.delete"
        static let passwordNew = "admin.userPart.passwordNew"
        static let passwordAgain = "admin.userPart.passwordAgain"
        static let passwordSet = "admin.userPart.passwordSet"
        static let passwordReset = "admin.userPart.passwordReset"
        static let passwordResetConfirm = "admin.userPart.passwordResetConfirm"

        // Phase 4 (iPhone, iPad, Mac). Pages "libraries", "plugins", "apiKeys"
        // and "backups" use `pageLink`/`pageRoot`. A "restart needed" row with
        // its Restart button (confirmed with `restartConfirm`), shown on the
        // plugins pages when a change waits for one.
        static let restartNeeded = "admin.restartNeeded"
        static let restartNeededButton = "admin.restartNeeded.restart"

        // Libraries: a library row by name; Add; the new-library sheet
        // (anchor) with its kind picker, name, Add Folder, a chosen folder by
        // path, the common options by key, Create, Cancel and the error line.
        static func library(_ name: String) -> String { "admin.libraries.library.\(name)" }
        static let libraryAdd = "admin.libraries.add"
        static let newLibrarySheet = "admin.newLibrary.root"
        static let newLibraryType = "admin.newLibrary.type"
        static let newLibraryName = "admin.newLibrary.name"
        static let newLibraryAddFolder = "admin.newLibrary.addFolder"
        static func newLibraryFolder(_ path: String) -> String { "admin.newLibrary.folder.\(path)" }
        static func newLibraryOption(_ key: String) -> String { "admin.newLibrary.option.\(key)" }
        static let newLibraryCreate = "admin.newLibrary.create"
        static let newLibraryCancel = "admin.newLibrary.cancel"
        static let newLibraryError = "admin.newLibrary.error"

        // The server's folder browser (anchor): the folder it is in, a typed
        // path with Go, Up, a folder by name, Choose and Cancel.
        static let folderPicker = "admin.folderPicker.root"
        static let folderPickerCurrent = "admin.folderPicker.current"
        static let folderPickerPath = "admin.folderPicker.path"
        static let folderPickerGo = "admin.folderPicker.go"
        static let folderPickerUp = "admin.folderPicker.up"
        static func folderPickerEntry(_ name: String) -> String { "admin.folderPicker.entry.\(name)" }
        static let folderPickerChoose = "admin.folderPicker.choose"
        static let folderPickerCancel = "admin.folderPicker.cancel"
        static let folderPickerError = "admin.folderPicker.error"

        // A library's page (anchor): its kind and counts, name with Rename, a
        // folder by path and its remove button, Add Folder, Scan, Refresh
        // Metadata (confirmed), the options link, Delete and the typed
        // confirmation's field and button, and the error line.
        static let libraryRoot = "admin.library.root"
        static let libraryName = "admin.library.name"
        static let libraryRename = "admin.library.rename"
        static func libraryFolder(_ path: String) -> String { "admin.library.folder.\(path)" }
        static func libraryFolderRemove(_ path: String) -> String { "admin.library.folderRemove.\(path)" }
        static let libraryFolderRemoveConfirm = "admin.library.folderRemoveConfirm"
        static let libraryAddFolder = "admin.library.addFolder"
        static let libraryScan = "admin.library.scan"
        static let libraryRefreshMetadata = "admin.library.refreshMetadata"
        static let libraryRefreshMetadataConfirm = "admin.library.refreshMetadataConfirm"
        static let libraryOptions = "admin.library.options"
        static let libraryDelete = "admin.library.delete"
        static let libraryDeleteSheet = "admin.library.deleteSheet"
        static let libraryDeleteField = "admin.library.deleteField"
        static let libraryDeleteConfirm = "admin.library.deleteConfirm"
        static let libraryDeleteCancel = "admin.library.deleteCancel"
        static let libraryError = "admin.library.error"

        // A library's options (anchor): Save (its value says "Saved"), a
        // switch by options key ("Enabled", "EnableRealtimeMonitor"…), the
        // language, country and refresh pickers, subtitle languages, and a
        // type's fetchers by type and kind ("Movie", "metadata").
        static let libraryOptionsRoot = "admin.libraryOptions.root"
        static let libraryOptionsSave = "admin.libraryOptions.save"
        static let libraryOptionsError = "admin.libraryOptions.error"
        static func libraryOption(_ key: String) -> String { "admin.libraryOptions.option.\(key)" }
        static let libraryLanguage = "admin.libraryOptions.language"
        static let libraryCountry = "admin.libraryOptions.country"
        static let libraryRefreshInterval = "admin.libraryOptions.refreshInterval"
        static let librarySubtitleLanguages = "admin.libraryOptions.subtitleLanguages"
        static func librarySubtitleLanguage(_ code: String) -> String { "admin.libraryOptions.subtitleLanguage.\(code)" }
        static func libraryFetchers(_ type: String, _ kind: String) -> String { "admin.libraryOptions.fetchers.\(type).\(kind)" }
        static func libraryFetcher(_ name: String) -> String { "admin.libraryOptions.fetcher.\(name)" }
        static let libraryFetchersDone = "admin.libraryOptions.fetchersDone"

        // Plugins: an installed plugin by id, an update by plugin id with its
        // Update button, the catalog and repositories links. A plugin's page
        // (anchor) with Enable/Disable, Uninstall (confirmed) and Open in
        // Web Dashboard. The catalog (anchor) with its search field and a
        // package by guid; a package's page (anchor) with Install (confirmed)
        // and its repository line. Repositories (anchor): a repository by URL
        // with its remove button, Add and the add sheet's fields.
        static func plugin(_ id: String) -> String { "admin.plugins.plugin.\(id)" }
        static func pluginUpdate(_ id: String) -> String { "admin.plugins.update.\(id)" }
        static let pluginsCatalog = "admin.plugins.catalog"
        static let pluginsRepositories = "admin.plugins.repositories"
        static let pluginRoot = "admin.plugin.root"
        static let pluginStatus = "admin.plugin.status"
        static let pluginToggle = "admin.plugin.toggle"
        static let pluginUninstall = "admin.plugin.uninstall"
        static let pluginUninstallConfirm = "admin.plugin.uninstallConfirm"
        static let pluginSettings = "admin.plugin.settings"
        static let catalogRoot = "admin.catalog.root"
        static let catalogSearch = "admin.catalog.search"
        static func package(_ guid: String) -> String { "admin.catalog.package.\(guid)" }
        static let packageRoot = "admin.package.root"
        static let packageRepository = "admin.package.repository"
        static let packageInstall = "admin.package.install"
        static let packageInstallConfirm = "admin.package.installConfirm"
        static let repositoriesRoot = "admin.repositories.root"
        static func repository(_ url: String) -> String { "admin.repositories.repository.\(url)" }
        static func repositoryRemove(_ url: String) -> String { "admin.repositories.remove.\(url)" }
        static let repositoryRemoveConfirm = "admin.repositories.removeConfirm"
        static let repositoryAdd = "admin.repositories.add"
        static let repositorySheet = "admin.repositories.sheet"
        static let repositoryName = "admin.repositories.name"
        static let repositoryUrl = "admin.repositories.url"
        static let repositorySave = "admin.repositories.save"
        static let repositoryError = "admin.repositories.error"

        // API keys: a key by app name (its masked value, Reveal, Copy and
        // Revoke, confirmed), New Key and its sheet's app name and Create.
        static func apiKey(_ app: String) -> String { "admin.apiKeys.key.\(app)" }
        static func apiKeyValue(_ app: String) -> String { "admin.apiKeys.value.\(app)" }
        static func apiKeyReveal(_ app: String) -> String { "admin.apiKeys.reveal.\(app)" }
        static func apiKeyCopy(_ app: String) -> String { "admin.apiKeys.copy.\(app)" }
        static func apiKeyRevoke(_ app: String) -> String { "admin.apiKeys.revoke.\(app)" }
        static let apiKeyRevokeConfirm = "admin.apiKeys.revokeConfirm"
        static let apiKeyAdd = "admin.apiKeys.add"
        static let apiKeySheet = "admin.apiKeys.sheet"
        static let apiKeyAppName = "admin.apiKeys.appName"
        static let apiKeyCreate = "admin.apiKeys.create"
        static let apiKeyError = "admin.apiKeys.error"

        // Backups: a backup by file name, Create Backup and its sheet's
        // content switches by key ("Metadata", "Subtitles", "Trickplay") and
        // Create.
        static func backup(_ file: String) -> String { "admin.backups.backup.\(file)" }
        static let backupCreate = "admin.backups.create"
        static let backupSheet = "admin.backups.sheet"
        static func backupOption(_ key: String) -> String { "admin.backups.option.\(key)" }
        static let backupCreateConfirm = "admin.backups.createConfirm"
        static let backupError = "admin.backups.error"

        // Phase 5 (iPhone, iPad, Mac): the server's configuration. Pages
        // "general", "playback", "networking", "branding" and "liveTV" use
        // `pageLink`/`pageRoot`. Every value is a field by its path in the
        // server's object, dots between ("InternalHttpPort",
        // "TrickplayOptions.Interval", "HardwareDecodingCodecs.vp9"); a
        // field's problem is shown under it.
        static func configField(_ id: String) -> String { "admin.config.field.\(id)" }
        static func configProblem(_ id: String) -> String { "admin.config.problem.\(id)" }
        static func configChoose(_ id: String) -> String { "admin.config.choose.\(id)" }
        /// The list of what changed (each by field), Undo, Save (its value
        /// "Saved" once saved, "Invalid" while a value is refused), and an
        /// error from the server.
        static let configChanges = "admin.config.changes"
        static func configChange(_ id: String) -> String { "admin.config.change.\(id)" }
        static let configUndo = "admin.config.undo"
        static let configSave = "admin.config.save"
        static let configError = "admin.config.error"
        static let configAdvanced = "admin.config.advanced"
        /// Networking's check before saving: the changes, each warning, and
        /// Save Changes / Cancel.
        static let configConfirm = "admin.config.confirm"
        static let configWarning = "admin.config.warning"
        static let configConfirmSave = "admin.config.confirmSave"
        static let configConfirmCancel = "admin.config.confirmCancel"

        // Live TV setup: tuners and guide providers by id, their Remove (and
        // its confirmation), the add sheets, Refresh Guide and the web link.
        static func tuner(_ id: String) -> String { "admin.liveTV.tuner.\(id)" }
        static func tunerRemove(_ id: String) -> String { "admin.liveTV.tunerRemove.\(id)" }
        static let tunerRemoveConfirm = "admin.liveTV.tunerRemoveConfirm"
        static let tunerAdd = "admin.liveTV.tunerAdd"
        static let tunerSheet = "admin.liveTV.tunerSheet"
        static let tunerType = "admin.liveTV.tunerType"
        static let tunerAddress = "admin.liveTV.tunerAddress"
        static let tunerName = "admin.liveTV.tunerName"
        static let tunerCount = "admin.liveTV.tunerCount"
        static let tunerDiscover = "admin.liveTV.tunerDiscover"
        static func tunerFound(_ address: String) -> String { "admin.liveTV.tunerFound.\(address)" }
        static let tunerCreate = "admin.liveTV.tunerCreate"
        static let tunerError = "admin.liveTV.tunerError"
        static func provider(_ id: String) -> String { "admin.liveTV.provider.\(id)" }
        static func providerRemove(_ id: String) -> String { "admin.liveTV.providerRemove.\(id)" }
        static let providerRemoveConfirm = "admin.liveTV.providerRemoveConfirm"
        static let providerAdd = "admin.liveTV.providerAdd"
        static let providerSheet = "admin.liveTV.providerSheet"
        static let providerPath = "admin.liveTV.providerPath"
        static let providerCreate = "admin.liveTV.providerCreate"
        static let providerError = "admin.liveTV.providerError"
        static let refreshGuide = "admin.liveTV.refreshGuide"
        static let liveTVWeb = "admin.liveTV.web"
    }
}
