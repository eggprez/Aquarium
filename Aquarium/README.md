# Aquarium for iOS, iPadOS, tvOS, macOS and watchOS

A native SwiftUI Jellyfin client, ported from the original Linux client (now
retired; it lives on the `sync-linux-client-v0.1.30` branch). The Linux
comparisons below describe that build.

> Built with AI assistance (Claude), like the Linux original. Personal project,
> shared as-is, no guarantee of updates or support.

One Xcode target builds all four systems (`SDKROOT = auto` with a multiplatform
`SUPPORTED_PLATFORMS`), so the core is compiled once and only the shell differs:
a tab bar on iPhone, a sidebar on iPad and Mac, and the top tab strip on Apple
TV. A second target, `TopShelf`, is the Apple TV home screen extension; it is
built and embedded on tvOS only, through a platform filter on the dependency,
so an iPhone or Mac build never sees it. The Apple Watch app is a target of
its own, `AquariumWatch` (with `WatchWidgets` for its Smart Stack card),
embedded in the iPhone build the same way — see *Apple Watch* below.

## Building

Requires Xcode 26 or later. Open `Aquarium.xcodeproj`, pick a destination and
run. The one package dependency, [MPVKit](https://github.com/mpvkit/MPVKit)
(its LGPL build), is resolved by Xcode on first open and linked for iOS, macOS
and tvOS — see *The mpv engine* below.

```sh
xcodebuild -project Aquarium.xcodeproj -scheme Aquarium \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Tests (unit and UI, every platform) and the app's UI-test mode are described
in [TESTING.md](TESTING.md): `Tools/run-tests.sh <unit|iphone|ipad|mac|tv|watch|all>`.

Deployment targets are iOS/iPadOS 17, tvOS 17, macOS 14 and watchOS 10.

**Apple TV note:** compiling the tvOS asset catalogue needs a tvOS simulator
runtime matching the SDK installed, even for device builds. If the build stops
with *"No simulator runtime version … available to use with appletvsimulator
SDK"*, install it from Xcode → Settings → Components, or:

```sh
xcodebuild -downloadPlatform tvOS
```

## What carried over

Everything the Linux build does, with the exceptions listed further down.

- **Streaming** — direct play when this device can open the file, and Jellyfin's
  HLS otherwise, at rungs of 20 / 10 / 4 / 1.5 Mbps.
- **Adaptive quality** — the same policy as `adaptive.ts`, thresholds included:
  it drops a rung when a stream keeps stalling or frames are being dropped,
  climbs back after five clean minutes with a healthy read-ahead, never goes
  above the quality you chose, never touches downloads or Live TV, and never
  retries a rung that failed on the way up. Switchable per session from the
  player and for good in Settings.
- **Downloads** (iPhone, iPad, Mac) — original or transcoded, whole seasons and
  whole series, a concurrency limit, retry and bulk retry, resume across
  relaunches, and the disk-space check that tells you what a season would need
  and offers the rungs that would fit.
- **Offline progress sync** — watching a downloaded file records position and
  watched state locally and pushes it back to Jellyfin when the server is
  reachable, at launch, after local playback, or on demand.
- **Live TV** — the channel list with current-programme info, played through
  `PlaybackInfo` + `AutoOpenLiveStream`.
- **Detail pages** — cast (each name searches for itself), "More like this" from
  the server's own recommendations, and the line describing what the source file
  actually is (`1080p · HEVC · EAC3 · 5.1 · 8.4 GiB`).
- **Skip intro / skip credits** from Jellyfin's media segments, and the **Up
  Next** card over the closing stretch of an episode with autoplay behind it.
  The next episode's stream is asked for ninety seconds before the end — the
  server is already encoding it by the time the card appears — so autoplay
  cuts straight across rather than opening on a spinner (iPhone, iPad, Mac).
- **A queue of your own** (iPhone, iPad, Mac) — Play Next and Play Later on
  any film or episode, or a whole season, from its press-and-hold menu. What
  is queued plays ahead of whatever the series would have offered; the Up
  Next entry in the player's menu lists it, plays any row now, or clears it.
- **Lower quality when hot or in Low Power Mode** — with adaptive quality on, a
  phone that has run hot or is in Low Power Mode is held to 1080p at 10 Mbps,
  and to 720p at its thermal limit, before the frame drops start rather than
  after; it climbs back the usual way once it cools.
- **Shuffle** over a downloaded series, drawing without repeats until the pool
  is spent.
- **Basic and advanced settings.** The settings most people never touch
  (streaming quality, the engine, subtitle styling, a custom Live TV playlist,
  the library copy and the like) are marked advanced. With Advanced mode on,
  the switch at the bottom of Settings (of its General tab on a Mac), they sit
  on their pages among the others. Off, Aquarium sets them, and each page
  keeps them in an Advanced menu at its foot, greyed, showing what it uses;
  on again, they are yours as you left them. The list and the basic values are in `Aquarium/Core/SettingsMode.swift`.
- **Two engines behind one player** (iPhone, iPad, Mac). Apple's AVFoundation
  by default — hardware decode straight to the screen, Picture in Picture,
  AirPlay, Watch Together and the least battery — and libmpv when a title
  needs something AVFoundation cannot do, chosen per stream. Settings →
  Video → Playback engine pins either. Apple TV always plays through mpv.
- **Audio delay on any stream**, HLS and live included — mpv's, set in
  Settings → Audio on a Mac; the Apple TV player's Sync tab sets it over the picture
  and offers the engine switch on a stream Apple's engine cannot shift.
  **Night mode** (dynamic range compression) has its row in Settings → Video,
  but the FFmpeg inside MPVKit's LGPL build
  carries no audio compressor (`dynaudnorm` is not compiled in), so the row
  says so rather than acting until the package's FFmpeg does.
- **The player's controls** (iPhone, iPad, Mac) — a row of pills under the
  timeline: Info opens the episode and every fact about the file and the
  stream; Audio, Subtitles, Quality and Up Next (stop after this episode,
  then the next five episodes with their stills) each drop a card of the
  player's own; Fill is a switch. The "…" button's card has the speed, the
  sleep timer, the channels and Watch Together. On Auto the Quality card
  ticks Auto and badges the quality it is playing. A card stays up until you
  choose or tap the picture.
- **MKV direct play**, DTS, TrueHD and picture subtitles (PGS, VOBSUB, ASS)
  — direct from the file on mpv, chosen automatically when the video is one
  this device decodes in hardware; a Matroska download plays on mpv since
  there is no server to remux it.
- **Sleep timer** — 15/30/60/90 minutes; "stop after this episode" is at the
  top of Up Next. Not on
  Apple TV, where the television has its own.
- **Per-series track memory** — override the audio or subtitle language for one
  show and the next episode opens the same way.
- **Security** — the token lives in the keychain, is sent as a header and never
  in a URL, and the server's identity is pinned at sign-in: if the saved address
  ever answers as a different Jellyfin install, the app stops rather than signing
  in to it.
- Home, with a media bar across the top rotating through films and shows drawn
  at random from the library — a fresh draw every time you return to the Home
  tab or come back to the app — then Continue Watching, Next Up and what's new
  in each library. Plus library browsing with sorting/filtering/paging, search
  with recent terms, favourites, watched toggles, light/dark/auto theme
  (everywhere but Apple TV, which is dark and only dark), offline mode with a
  backing-off reconnect probe, and progress reported to the server every 10 s.

## The mpv engine

Every platform can play video through **libmpv** (MPVKit) as well as
AVPlayer, behind one `PlaybackEngine` protocol (`Player/Engine/`). Apple TV
plays through mpv alone; iPhone, iPad and Mac play through AVPlayer by
default and switch a title to mpv when the file or a control asks for
something AVPlayer cannot give (`EnginePolicy`, with the reasoning in
`PLAYER-OVERHAUL-PLAN.md`). On a battery mpv draws through its
`[aquarium-battery]` profile — the Linux app's bilinear, undithered chain —
and gives the picture up in the background so the sound carries on. The
Siri Remote and frame-rate parts below are tvOS only, and live in
`Player/TV/`.

- **The original file, almost always, on Apple TV.** The device profile asks
  the server for the file as it is: MKV, DTS, TrueHD, PGS subtitles and the
  rest play direct, with VideoToolbox decoding and mpv's `gpu-next` renderer
  drawing into a Metal layer. The server only transcodes when you pick a
  lower quality. On an iPhone, iPad or Mac the same profile is used whenever
  mpv is the engine chosen.
- **Siri Remote controls of its own.** With nothing open, the remote is read
  directly: swipe on the touch surface to scrub (with trickplay thumbnails
  from the server riding above the timeline), click the left or right edge to
  jump ten seconds, click to play or pause (or to skip an intro, or start the
  next episode when Up Next is showing), and Menu after a jump to go back to
  where the playhead was.
- **A panel on a swipe down**, with tabs: *Info* (the title, the episode, and
  for Live TV what's on now), *Channels* (change channel without
  leaving the player), *Audio*, *Subtitles*, *Quality*, *Speed* (0.5× to 2×)
  and *Sync*.
- **Match Frame Rate.** mpv draws into its own layer, so nobody asks tvOS to
  switch the display for it; the player does, through `AVDisplayManager`,
  before the file opens. A 23.976 fps film is shown at 24 Hz instead of
  juddering at 60 when *Match Content → Match Frame Rate* is on.
- **Audio delay, exact, per frame rate.** mpv's `audio-delay` moves the
  sound earlier or later on every stream. *Settings → Audio* keeps a delay
  for each frame rate: five presets — 24, 25, 30, 50 and 60 fps — each a
  row that plays a looping test clip at its rate (a ruler, a sweeping line
  and a beep at 0) with the Sync tab over it setting that delay by ear. The
  player reads the frame rate of whatever is playing, rounds it (23.976 is
  24, 29.97 is 30) and applies the delay kept for it; the Sync tab during a
  video moves that one, and a rate with no preset — 48, 120 — gets an entry
  of its own the first time, listed under *Other frame rates*.
  `Tools/SyncTestClip/make-sync-test.swift` renders the clips, and
  `EXCLUDED_SOURCE_FILE_NAMES` keeps them out of the iPhone and Mac bundles,
  where nothing plays them.
- **Measured by an iPhone, not by ear.** *Settings → Audio → Measure Apple
  TV sync* on the iPhone films a sync clip playing on the television and
  says what to set the Sync tab to. The clip inverts the whole picture for
  its beat frame; the phone runs its camera at its fastest rate (240
  fps on anything recent) with the shutter locked open for the whole frame,
  so how bright a half-lit frame is says how far into it the flash began,
  and reads the flash row by row across the sensor's rolling shutter to
  place it to well under a frame. A Goertzel filter at the beep's 1 kHz
  finds the tone's start in the microphone. Both are stamped on the one
  capture clock, so the gap is the room's lag, less the sound's travel time
  from a distance the page asks for and the microphone's own latency. The
  Apple TV draws a QR code over the clip (`SyncCodeOverlay`) with the rate
  on test and the delay in force, which the phone reads from the same
  picture — nothing passes between the apps, no Bonjour, no server. The
  detectors (`Player/SyncMeasure/SyncDetector.swift`) know nothing of
  AVFoundation; `Tools/SyncMeasure/main.swift` compiles them into a Mac
  command that runs them on a recording or on a simulated rolling-shutter
  camera, where they land within 0.3 ms at 240 and 120 fps and within a
  frame at 60.
- **Carried over from the AVPlayer model:** per-series track memory, progress
  reporting, skip intro and credits, Up Next with autoplay, the sleep timer,
  Live TV reopening, and the Siri Remote's Now Playing controls.
- **Default quality is per device** on every platform: what an Apple TV on
  Ethernet can stream isn't what a phone on cellular can, so it no longer
  syncs through iCloud.

## What is different on Apple TV

A remote is not a finger, and the differences that follow from that are the
whole of it — nothing here is a reduced version of a feature:

- **An episode row is one control.** A row can hold exactly one action on tvOS,
  because the focus engine gives the whole row a single focus target and a
  button drawn inside it could never be reached. Pressing a row plays the
  episode, which is what the play glyph on it promises; holding it opens the
  episode's own page.
- **Search and the channel filter have their own field** on the page, rather
  than the `searchable` box the other platforms put in a toolbar. A search is
  remembered once you open one of its results — a search that fires on every
  letter typed would otherwise fill the recent list with prefixes.
- **Screens reload when the player closes** instead of when you pull them down.
  There is nothing to pull, and a tab keeps its view alive when you switch away
  from it, so Home would otherwise still be offering the episode you just
  finished.
- **Every row on a title page leads back up.** The row of Play, Quality,
  Favorite and the rest is one focus region as wide as the page, so a season,
  a face in the cast or a title in More Like This, however far right, goes
  up to it — and landing there scrolls the page back to its artwork.
- **Focus is drawn from this app's own palette** — rows and tiles lift and take
  an accent border rather than the system's light focus background, which would
  put white text on a white field.
- **No Downloads and no theme setting**, for the reasons in the table below.
- **The home screen's top shelf is Next Up** — the same list Home shows, as
  series posters, with a progress bar on anything part-watched. Selecting one
  opens its page; pressing Play on a focused poster starts it.
- **Signing in is two presses** where the server allows it: the server from
  the list under the address field, then a Quick Connect code approved from
  a phone. The password form is a link away for a server without it.

## What Apple platforms add

None of this was possible on the Linux build, and all of it comes from using
AVFoundation rather than an embedded mpv window (a title playing through the
mpv engine hands over to AVFoundation for Picture in Picture, AirPlay and
Watch Together; Apple TV's player is mpv alone, and keeps the Now Playing and
Siri Remote parts of this list):

- **Quick Connect and finding the server.** The sign-in screen lists the
  Jellyfin servers that answer on the local network (the same UDP question
  Jellyfin's own apps ask), so the address is a press rather than a URL typed
  on a remote. A server with Quick Connect turned on offers a six-digit code
  instead of a password: the code is approved from any device already signed
  in — Settings → Server → Quick Connect in this app on a phone or a Mac, or
  the Jellyfin web app — and the screen signs itself in the moment it is. An
  Apple TV leads with the code; a phone keeps the password first and offers
  the code beside it. On a physical iPhone or Apple TV the network probe needs
  Apple's `com.apple.developer.networking.multicast` entitlement, which is
  granted on request; without it the list simply stays empty and the typed
  address works as before.
- **Spotlight, Siri and the home screen** (iPhone, iPad, Mac). Every film,
  show and episode the app has seen is in the system's search and opens its
  page from there; "Continue watching in Aquarium", "Play <title> in
  Aquarium" and "Show <title> in Aquarium" work by voice and in Shortcuts with
  nothing to set up; and the app icon's press-and-hold menu leads with
  whatever Continue Watching would. Something playing on the phone can be
  picked up on the iPad or the Mac through Handoff, at the same point.
- **The Home Screen, the Lock Screen and StandBy** (iPhone, iPad). A Now
  Playing widget with the cover and a progress bar that keeps moving between
  the app's own updates, in small and medium and as a Lock Screen row — the
  medium one is what StandBy shows on a bedside table. The app writes a small
  snapshot into the app group whenever what is playing changes; the widget
  never talks to the server (`Shared/WidgetTypes.swift`).
- **Control Centre** (iOS 18). Three buttons to add beside the flashlight:
  Continue Watching, Shuffle Music and Resume Audiobook. The two music ones
  start playback without bringing the app forward. The same three are App
  Shortcuts, so any of them can be the Action button on an iPhone 15 Pro or
  later (Settings → Action Button → Shortcut).
- **SharePlay** (iPhone, iPad, Mac, Apple TV). "Watch Together with
  SharePlay" in the player's menu (the Watch Together tab of the Apple TV's
  panel) offers the title to the FaceTime call in progress; everyone on the
  call opens their own stream from their own server and the playback
  coordinator keeps the transports in step — a pause is a pause for
  everyone, and the next thing anyone plays becomes what the call is
  watching. Everyone needs an account that can see the title. AVPlayer has
  a coordinator of its own; the Apple TV's mpv follows an
  `AVDelegatingPlaybackCoordinator` (Core/SharePlay.swift). Needs Group
  Activities on the App ID (`com.apple.developer.group-session`).
- **SyncPlay**, the Jellyfin server's own version of the same thing, beside
  it in the same menu: no call, everyone on one server, and it works with
  people watching in a browser. Join a group or start one; Settings has a
  row for joining with nothing playing (Core/SyncPlay.swift).
- Picture in Picture, and AirPlay to another device.
- The lock screen, Control Centre and Now Playing transport, plus media keys on
  a Mac keyboard and the Siri Remote on Apple TV — the counterpart to MPRIS.
- Background audio, and downloads that keep running with the app suspended.
- Hardware decoding with nothing to configure.

## Music and Audiobooks (iPhone and iPad)

A Music tab appears whenever the server has a music library, and an
Audiobooks tab whenever it has a books library. They are the Apple Music shape
in this app's palette, kept deliberately apart from each other — a book never
turns up in a music row, list or search, and the other way round — and none of
it exists on the Linux build.

- **Listen Now** — what you were in the middle of (audiobooks), the covers you
  played last, stations the server builds from the artists and genres you play
  most (Jellyfin's Instant Mix), your top songs, what was added, what you have
  starred, and a random draw from the shelves.
- **Station mix** — twenty points to spend on what stations favour, across
  seven dials: same artist, genre, era, favourites, most played, discovery
  (songs never played) and surprise. A dial can only take what the budget has
  left, so more of one is less of another. Balanced, Familiar and Discovery
  are presets; Balanced is where everyone starts. Every station, autoplay and
  offline mix reads the same points, and they travel over iCloud with the
  other settings. A dial whose tag is often missing in recent stations says
  so, since a song with no genre or year earns nothing from those points.
  Under Settings on iPhone, iPad, Mac and Apple TV.
- **Library** — playlists, artists, albums, songs, genres, favourites and
  what is downloaded, each with a filter field and a sort menu; then the
  covers most recently added.
- **Playlists** — made, renamed and deleted on the server from the app;
  songs, albums, artists and genres go in from any press-and-hold ("Add to
  Playlist", or "New Playlist…" with them in it); a playlist's Edit mode
  drags to reorder and swipes to remove, each change saved as it is made.
- **Smart playlists** — rules rather than lists: genres, artists, a year
  range, added in the last so many days, played or never played, a play-count
  floor, favourites only, an order and a limit. Jellyfin has no such thing, so
  they live in this app's settings (and travel with them over iCloud), are
  answered from the library each time they are opened, and can be frozen into
  a real playlist on the server at any moment.
- **Lyrics** — in Now Playing, where the server has an .lrc beside the file
  or words in the tags. Timed lyrics light the line being sung and keep it in
  view; tapping a line goes there.
- **Pages** — an album with its tracks by disc and "More by"; an artist with a
  backdrop, top songs, albums, "Appears On", a biography and similar artists;
  a genre; a playlist.
- **Audiobooks** — its own tab: what you are partway through with the time
  left, what was added, the authors as a row of names (the server's artist
  pictures are wrong for authors more often than not), every book by title,
  author, date added or last played, and a search of its own. A book's page
  has its chapters, resume point, speed and an author page behind it; the
  player skips fifteen and thirty seconds rather than tracks, and the mini
  player names the chapter.
- **Playing** — a mini player above the tab bar on every screen, opening into
  Now Playing: blurred cover, scrubber, previous/play/next, the system volume
  slider, AirPlay, shuffle, repeat, a reorderable Up Next, a sleep timer, and
  Play Next / Play Later / Start Station on every press-and-hold. A song's
  menu also has Song Info: its tags, your plays of it and the file's format,
  with a missing artist, genre or year called out. Tracks join
  gaplessly; when the queue runs out it carries on with songs like the last one
  unless told not to in Settings. Starting a film stops the music and the other
  way round.
- **Streaming** — the original file (FLAC, ALAC, MP3, AAC, WAV, AIFF, CAF)
  whenever this device can read it, AAC from the server when it can't (Ogg,
  WMA, and the rest). On cellular a lossless file is sent as 256 kbps AAC
  unless "Stream lossless on cellular" is on. Play counts, "recently played" and an
  audiobook's position are reported to the server the same way video is.
- **Downloads** — songs, whole albums and audiobooks, always the original
  file, through the same queue as video downloads; they play from Library →
  Downloaded with no server, and the audiobook's position syncs back later.
- **Background** — songs, audiobooks, films and Live TV all carry on with
  the screen locked or the app behind another: the video player keeps its
  sound and drops the picture, and the lock screen shows what is playing.
- **Everywhere else** — Home gains "Recently Played" and "New Music" rows, and
  the Search tab shows artists, albums, songs and audiobooks above the films.
- **CarPlay** — Listen Now, Library and Audiobooks as CarPlay lists over the
  system's Now Playing screen. The scene is declared but needs Apple's
  `com.apple.developer.carplay-audio` entitlement on the App ID and in the
  provisioning profile before a car will show it.
  CarPlay is audio only: there is no Video tab (taken out 2026-11-30), and
  the video entitlement is not used, since Apple does not allow it beside the
  audio one.

With both libraries the tab bar becomes Home, Music, Audiobooks, Search, More;
the video Library, Live TV and Downloads move into More. With one of the two
the Library keeps its place. The Mac and Apple TV hide the tabs until they get
a pass of their own.

## Apple Watch

Audiobooks and music on the wrist, from the same server, with the phone doing
the signing in. `Watch/` is the app and `WatchWidgets/` its Smart Stack card;
`Shared/WatchSyncTypes.swift` is what the two devices say to each other and is
compiled into both the iPhone app and the watch app.

- **Signing in is nothing.** The iPhone hands the watch the server, the
  account and the token over WatchConnectivity (`Core/WatchLink.swift` on the
  phone, `Watch/WatchLink.swift` on the watch) as the application context, so
  it is waiting for the watch whenever it next wakes. Signing out on the phone
  signs the watch out too. The watch keeps the token in its own keychain and
  uses a device id of its own, so the server sees it as its own session.
- **It talks to the server itself.** With Wi‑Fi, cellular or the phone's
  connection, the watch browses the library — audiobooks; music by playlist,
  album, artist, song and genre; search — and streams from it, through a
  `PlaybackInfo` with a watch-sized profile: MP3, AAC and ALAC as they are,
  anything else as an AAC transcode over HLS. `Watch/WatchClient.swift` is
  the client, small on purpose; it shares only `Core/Models.swift` and
  `Core/Formatting.swift` with the phone.
- **Downloads are AAC at 128 kbps**, one file per song or book. On Wi‑Fi of
  its own the watch fetches on a background `URLSession`, so a book keeps
  arriving with the wrist down. Through the phone's Bluetooth link a
  background session is throttled to a crawl, so there the watch asks the
  phone instead: the phone fetches the file on a background session of its
  own (`WatchLink`'s relay), measures it, and hands it across as a
  WatchConnectivity file transfer, which runs in the background on both ends
  whether or not they are in reach at the time. The server's progressive
  transcode has no length it can promise, so every file that lands is opened
  and measured against the item's runtime before it is believed, and asked
  for again if it came up short. Songs, albums, playlists and audiobooks can
  each be kept; a playlist kept is saved with its order.
- **Two things are kept on the watch without asking**: audiobooks the account
  is part-way through, and the playlists picked for the watch on the phone
  under Settings → Apple Watch. The phone sends the ids; the watch fetches
  the rest, and the phone carries them when the watch has no Wi‑Fi. Nothing
  is ever removed automatically.
- **Listening goes back the way the phone's offline sync goes.** Where a book
  was left, and each song heard to its end, is queued on the watch
  (`WatchSyncQueue`) and sent to the phone when it is in reach, which tells
  the server — a stopped report for a position, the played-items route with a
  date for a play, so play counts and "recently played" move. With the phone
  away and a network of its own, the watch tells the server directly. A
  streamed play was counted by the server when the stream started and is only
  told where it stopped.
- **Storage is managed from either end.** On the watch, On Watch lists what
  is there by book, playlist and album with a swipe to remove, and the room
  left. On the phone, Settings → Apple Watch shows the same list as the watch
  last reported it, removes any of it, and can clear the watch. Every
  album, playlist, song and book in the phone's press-and-hold menu has a
  *Download to Apple Watch*.
- **Now Playing** is the system's: the crown, the Now Playing app on the
  watch face, AirPods. Books get 15 back and 30 forward, a speed and their
  chapters; songs get previous and next. A Smart Stack widget shows what is
  playing or the book last left, and opens it.
- **Siri**, on the watch and on the phone alike: "Resume my audiobook in
  Aquarium", "Play *book* in Aquarium", "Play *album or playlist* in
  Aquarium", "Shuffle my music in Aquarium" — and on the phone, iPad and Mac
  also "Play some *genre*". `Core/MusicIntents.swift` has the phone's,
  `Watch/WatchIntents.swift` the watch's.
- **The icon** is the same mark composed for a circle — `circleIcon` in
  `Tools/IconGenerator/brand.swift` — since watchOS masks every icon into one.

The watch app is `WKRunsIndependentlyOfCompanionApp`: it runs, browses and
plays with the phone switched off, as long as it has been signed in once.

## What did not carry over, and why

The Linux build drives mpv, which can open essentially anything and exposes
every knob it has. The Apple app has mpv too now (see *The mpv engine*), so
MKV direct play is in the features list above; the picture controls
(brightness, contrast, saturation, gamma, zoom, aspect ratio) were removed
from every app on 2026-12-12, leaving Fit and Fill
(night mode is wired but waits on an FFmpeg with a compressor in it — see
there); what is still absent is what belongs to the system rather than to a
player, or has no place on a television:

| Linux | Apple | Why |
|---|---|---|
| Audio output device picker | AirPlay picker / system output | Route selection belongs to the system here. |
| `hwdec` choice, mpv binary path | — | Nothing to choose; decoding is hardware by default. |
| Subtitle position | Size and background only | `AVTextStyleRule` styles the WebVTT tracks HLS carries, but has no vertical position. |
| Downloads on Apple TV | Not offered | tvOS has no storage a large file can be kept in — the system evicts app data whenever it likes. |
| Light / dark theme on Apple TV | Always dark | A television is a dark room by definition and the focus engine assumes it, so the palette there is fixed. A control offering a light mode that the app's own colours would ignore is worse than no control. |
| Subtitle size slider on Apple TV | Six steps | There is no slider a remote can drive; the steps span the same 60–180%. |
| Downmix to stereo (client-side) | Asked of the server | Implemented through `MaxAudioChannels` in the device profile instead. |

## Layout

```
Aquarium/
  Core/        Jellyfin API, models, preferences, keychain, downloads,
               offline progress, image loading, BlurHash, shell state
  Player/      AVPlayer model, adaptive-quality policy, Now Playing, the
               player screen and its AVKit surface
    TV/        Apple TV's mpv player: the engine, its model and screen,
               remote input, the panel, Match Frame Rate, the sync clip
  Views/       Login, Home, Library, Search, Item detail, Favorites,
               Live TV, Downloads, Settings, shared components, theme
Shared/        The one file the app and the TopShelf extension both compile
TopShelf/      The Apple TV home screen extension (tvOS only)
```

`Core/` has no UI in it and no platform conditionals beyond the download
manager; `Views/` and `Player/` branch on platform where the systems genuinely
differ.

## Storage

- Session, preferences, download queue: `UserDefaults`
- Access token: the system keychain (`kSecAttrAccessibleAfterFirstUnlock`, so
  background downloads and progress sync still work with the screen locked)
- Downloads: `Application Support/Aquarium/Downloads/<itemId>/`, each with a
  `meta.json` beside the media file and excluded from backup
- Top shelf (tvOS): `group.<bundle id>/TopShelf/` — a small JSON manifest
  and one poster JPEG per Next Up entry, rewritten each time Home refreshes and
  deleted on sign-out. The extension is given no server address and no token; it
  reads these files and nothing else.

## Signing

The project is set to automatic signing. To run on your own hardware, set
`PRODUCT_BUNDLE_IDENTIFIER` and `DEVELOPMENT_TEAM` in the target's build
settings to your own; nothing else in the tree hard-codes either.

The tvOS build additionally needs a `group.<bundle id>` app group, which
the app and the `TopShelf` extension use to pass the shelf between them
(`Aquarium-tvOS.entitlements` and `TopShelf/TopShelf.entitlements`). Automatic
signing registers it the first time it builds for a device; changing the bundle
identifier means changing the group id in both files and in `TopShelfPaths` to
match. Nothing outside tvOS uses it — the other platforms keep
`Aquarium.entitlements` as it was.
