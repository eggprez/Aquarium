# Aquarium

## iPhone, iPad and Apple TV

Aquarium is also on the App Store for iPhone, iPad and Apple TV, as a native
SwiftUI app that shares its behaviour with this Linux build but not its code. Its source
is in [`../Aquarium/`](../Aquarium/).
It was written with AI assistance (Anthropic's Claude), directed and tested by
the developer, and is shared as-is. **Support:** open an issue on this
repository. **Privacy policy:** [PRIVACY.md](../PRIVACY.md) — the app collects
nothing and talks only to your own Jellyfin server (plus your own iCloud, if
you enable sync).

A lightweight, modern Jellyfin client for Linux, packaged as a Debian package.

> **Note:** This app was built with AI assistance (Claude). It's a personal
> project shared as-is, with no guarantee of ongoing updates, support, or
> maintenance. Use at your own risk — review the code before running it
> against your Jellyfin server.

- **UI**: Tauri 2 (Rust + system WebKitGTK) — tiny footprint compared to Electron.
- **Playback**: [mpv](https://mpv.io)'s libmpv, linked directly into the process
  and driven through its render API rather than run as a separate binary — no
  IPC socket, no external mpv window. Video renders **embedded inside the app
  window** and mpv never owns a window of its own: on Wayland it draws from a
  thread of its own into a `wl_subsurface` of the app window, so the GTK main
  thread does nothing per video frame; on X11 it draws into a `GtkGLArea`
  overlaid on the webview. The app runs as a native client on whichever
  backend GDK picks, with hardware decode intact on both. On-screen controls are provided by a bundled
  [uosc](https://github.com/tomasklaen/uosc) layout: −30s / play-pause / +30s,
  subtitle and audio-track menus, a transcode-quality menu, and an episode
  queue — the last two are app-driven via mpv script-messages. Keyboard: Space
  pause, ←/→ seek, `f` fullscreen, `p` picture-in-picture, Esc exit.
  Picture-in-picture moves the running video widget into a small always-on-top
  window, so the stream never restarts and the player bar goes on driving it
  while you browse.

## Server compatibility

Jellyfin **10.9 through 12.x**. The client speaks only the current API: the
`MediaBrowser` scheme in the standard `Authorization` header (never the
Emby-era `X-Emby-Token` / `X-Emby-Authorization` headers or an `api_key=`
query parameter, all of which Jellyfin 12 disables by default), and the
`userId=`-query routes (`/Items`, `/UserViews`, `/UserItems/Resume`,
`/UserPlayedItems`, `/UserFavoriteItems`) that replaced `/Users/{id}/…` in
10.9 — the old ones still answer on 12.0 but are marked obsolete there.

## Features

- **Signing in** — servers you've signed in to before and any Jellyfin server
  that answers on the local network (the UDP 7359 broadcast, asked on every
  interface) are listed under the address field. Once connected, the server's
  users are offered under "Who's signing in?" (typing narrows them), and where
  the server has Quick Connect a code sits beside the password form, signing
  in by itself once approved on another device.
- **Several accounts** — keep accounts on several servers, each with its own
  keyring token; switch without a password, add one, or sign one out of this
  device from Settings → Accounts. Settings → Quick Connect approves a code
  shown by another device.
- **Updates** — Settings → General → About checks this repository's releases,
  downloads a newer package, compares it with the release's checksum and installs
  it through the system's password prompt. A daily check can be turned on; until
  then GitHub is only asked when you press the button.
- **Up Next queue** — Play Next / Play Later on films, episodes and seasons.
  Queued titles play ahead of the series' next episode and lead the in-player
  Up next strip (Clear Up Next empties it). About 90 s before the end the next
  title's stream is opened on the server, so autoplay starts straight away.
- **Player** — skip interval (10/15/30 s), hide-controls delay, time remaining
  (click the time to flip it), autoplay and resume, all in Settings → Playback;
  audio delay (saved), a stream info panel (`i`, Ctrl+I), a chapter list, and a
  "This didn't play" card with Try Again / Try a Smaller Stream. Over the
  picture: wheel for volume, a sideways wheel to scrub, right-click for the
  player menu, `c` for subtitles, `s` to skip intro or credits; on a
  touchscreen, double-tap to skip, pinch for Fit/Fill, hold for 2×.
- **Next Up** — Remove from Next Up and Add to Next Up (from the last watched
  episode, or from the first with the show marked unwatched) write to the
  server, so Jellyfin's other apps agree. Settings → Next Up: how long shows
  stay, episodes in progress, rewatching.
- **Home** — rows follow the account's Jellyfin home-screen order (Jellyfin's
  default when it was never set), with library chips and an On Now row of
  what's airing on Live TV.
- **Direct streaming** — original quality, remux-free `static=true` streams.
- **Transcoded streaming** — pick a bitrate (35/18/10/5/2.5 Mbps); the server is
  asked via `PlaybackInfo` with an HLS h264/aac device profile and mpv plays the
  returned HLS transcode.
- **Adaptive quality** — when a stream keeps stalling for cache, or the machine
  starts dropping frames because it can't decode what it's been sent, the player
  drops a rung by itself and picks up where it left off; after five clean
  minutes with a healthy read-ahead it climbs back, and a rung that fails on the
  way up isn't tried again. It never goes above the quality you chose, never
  touches downloaded files or Live TV. That is Auto, the default; Settings →
  Video → Streaming quality (or a rung picked in the player's Quality card)
  holds every stream on one rung, or the original, instead.
- **Downloads** — original-quality direct download or transcoded downloads
  (4K/1440p/1080p/720p/480p) via the progressive transcode endpoint, stored under
  `~/.local/share/aquarium/downloads`. Settings → Storage → Download quality
  puts one of them first in every Download menu, and a transcoded download
  carries the track in your Audio language (or the one last chosen for that
  series) where the file has it. A transcode that would come out *larger*
  than the source file is silently replaced by the direct download — an
  efficiently encoded original is the smaller file and the better picture, so
  re-encoding it is a loss twice over. Before anything is queued the estimated
  size is checked against the free space on that volume; a season that won't fit
  says so, with the numbers, and offers the quality rungs that would.
  - Every download, single or season, goes through one queue: **Pause all** /
    **Resume all** stops transfers where they are (the `.part` file is kept and
    resumed with an HTTP Range request), and a pause holds across a restart.
  - A dropped connection, a stall or a server error puts the download back in
    the queue by itself after 5 s, 15 s, 45 s, 2 min and 5 min, then leaves it in
    Failed; an attempt that fetched 4 MB or more resets the count. Retry and
    Retry all still work at any time. A 4xx answer isn't retried unasked.
  - **Integrity check:** a direct file must match its Content-Length, and a
    transcode (chunked, no length, no duration in the header) must reach the
    item's runtime, read from the timestamp of its last Matroska cluster. A
    short copy is thrown away and fetched once more ("The first copy arrived
    incomplete — fetching it again").
  - Settings → Downloads: **Only download on unmetered connections** (GNOME's
    metered flag via GNetworkMonitor; running transfers are set aside and the
    queue says what it's waiting for), **Transcode one at a time** (originals
    still run in parallel up to the Parallel limit), and **Keep the laptop
    awake while downloading** (a gnome-session suspend inhibitor, or logind's
    sleep lock elsewhere; the screen still blanks).
  - Text subtitles are saved next to the video (`sub.<index>.<lang>.srt|ass`,
    indexed in `subtitles.json`) and handed to mpv with the file. A transcode
    gets every text track; an original gets the server's external files (its
    embedded tracks are already inside it). Picture subtitles are skipped.
  - Names, overviews and artwork of downloaded items are refreshed from the
    server at most every six hours when the Downloads page opens; watched state
    is reconciled on every visit.
  - The page's tools are one group of icons: pause or resume all, Show in
    Files, Sync now (with a dot while watch state is waiting), the limits
    (Parallel, Conversions) and the **Manage** menu: Retry All Failed, Clear Queue, Delete Watched Downloads,
    Delete All Downloads, each confirmed. Series and seasons offer Play Next
    (the next unwatched episode), Shuffle this season and **Show in Files**
    (FileManager1 `ShowItems`, or the folder via `xdg-open`). The Delete key
    removes the selected card or episode row, after asking.
- **Detail pages** — cast (each name searches for itself), "More like this" from
  the server's own recommendations, and a line describing what the source file
  actually is (`1080p · HEVC · EAC3 · 5.1 · 8.4 GiB`) beside the quality menu.
- **Offline progress sync** — watching a downloaded item records position/watched
  state locally and syncs it back to Jellyfin (resume points via playback-stopped
  reports, watched flags via the played-items endpoint) whenever the server is
  reachable — automatically at app start, after local playback, or manually from
  the Downloads view.
- **Live TV** — a TV guide (six hours at a time, with More hours to extend it
  to a day, Earlier / Now / Later, a day-and-time jump, Today / Tomorrow /
  Yesterday labels and a channel filter), or a channel list when there's no
  guide data. Jellyfin channels play through `PlaybackInfo` +
  `AutoOpenLiveStream`; a custom M3U playlist with an optional XMLTV guide
  (Settings → Live TV) plays straight from the provider. The line-up loads in
  the background at launch, so the guide opens without a wait.
  - **Keyboard** — the guide is one Tab stop with a selection separate from
    what's playing: arrows walk programmes, Enter watches the channel, Space
    shows the programme, letters jump to a channel, Esc clears.
    Ctrl+← / Ctrl+→ / Ctrl+T move Earlier / Later / Now.
  - **In the player** — the Channels button in the player bar lists the
    line-up (logo, number, what's on and how far through) and changes channel
    without leaving the player; Page Up / Page Down step through channels. The
    title shows what's on now and what's coming up.
  - **Custom playlist settings** — a User-Agent (default
    `VLC/3.0.20 LibVLC/3.0.20`) for the playlist, guide and streams, mpv
    included; a guide refresh interval (default 3 hours, or Never) with
    Refresh now and a "Last read" summary; and Check artwork, which loads
    every channel logo and says how many came back.
- **Power** — while the video covers the page, the app freezes the page's
  animations and stops GTK repainting the web view underneath, and WebKit is
  told to render to shared memory (see `webkit_defaults` in
  `src-tauri/src/main.rs`). On Wayland the video bypasses GTK's paint path
  altogether (a subsurface, see
  [`WAYLAND-SUBSURFACE-PLAN.md`](WAYLAND-SUBSURFACE-PLAN.md)), which is what
  takes the main thread from half a core to idle during playback.
- **Battery saver** — Settings → Video swaps mpv's default
  scaler chain for bilinear with 8-bit intermediates, which on a HiDPI panel
  is the difference between the GPU idling and not. Off by default.
- **Light / dark theme** — Settings → Appearance, with an Auto option that
  follows the desktop's colour scheme (read from the XDG desktop portal, so it
  tracks GNOME/KDE's dark-style toggle rather than the GTK theme name) and
  updates live when it changes.
- **Music** — a sidebar section whenever the server has a music library,
  modelled on the iPhone/iPad app's Music tab. **Listen Now**: Recently Played,
  stations built from the artists and genres you play most, Your Top Songs,
  New in Your Library, favourite albums and artists, a random draw, and
  **Surprise Me**. **Library**: playlists, artists, albums, songs and genres,
  each with a filter field and a sort; album, artist (top songs, albums,
  Appears On, about, similar artists), genre and playlist pages; a music
  search; and Downloaded, which plays with no server. Click selects a song,
  double-click plays it, Ctrl/Shift-click selects more for Play Next or
  **New Playlist…**.
- **Playing music** — a mini player along the bottom of every page, opening
  into Now Playing: cover, scrubber, shuffle, repeat (all / one), volume, a
  sleep timer (minutes, or the end of the song), Sound Check (ReplayGain),
  an Up Next you can drag to reorder, and timed lyrics that light the line
  being sung (click a line to go there). Every song, album, artist and
  playlist menu has Play Next, Play Later, Start Station, Add to Playlist and,
  for a song, **Song Info** (tags, plays, format, bitrate; a missing artist,
  genre or year is called out). Songs join gaplessly: music plays in an
  audio-only mpv core of its own (`src-tauri/src/audio.rs`, with
  `gapless-audio` and `prefetch-playlist`), holding the current song and the
  next. Plays are reported to Jellyfin as video's are. Starting a video stops
  the music and the other way round. The desktop's media controls (MPRIS)
  show title, artist, album and cover art, and Next/Previous and the track
  list follow the queue.
- **Stations** — Jellyfin's Instant Mix of the seed, of its artist and of
  similar artists, scored the way the Apple app scores them: twenty points
  across seven dials (same artist, genre, era, favourites, most played,
  discovery, surprise), with Balanced, Familiar and Discovery presets
  (Listen Now → Station Mix…). Dealt so one artist or album doesn't come back
  to back, and topped up as the queue runs low.
  When an album or playlist reaches its last song, a mix of that song is
  lined up behind it so the music carries on (Settings → Music → Keep playing
  at the end). A station named after an artist written in another script is
  named in Latin letters, from the server's sort name or spelled out for
  kana, hangul, Cyrillic and Greek (Settings → Music → Station names in Latin letters).
- **Playlists** — create, rename and delete on the server; add songs, albums,
  artists or genres from any menu; Edit drags to reorder and removes, each
  change saved as it's made. **Smart playlists** are rules (genres, artists,
  years, added in the last N days, played/never played, a play-count floor,
  favourites, an order and a limit) kept in `config.json`, answered from the
  library every time they're opened, and saveable to the server as a real
  playlist.
- **Audiobooks** — a sidebar entry when the server has a books library, kept
  apart from music: Continue Listening with time left, Recently Added,
  Authors, All Books (by title, author, date added or last played), its own
  search, and a book page with chapters, resume point and speed. The player
  skips 15 s back and 30 s forward, and the mini player names the chapter.
- **Music downloads** — songs, whole albums and audiobooks, always the
  original file, through the same throttled queue as video. A downloaded song
  plays from disk wherever it's started from; an audiobook's position played
  offline syncs back like a film's.
- Home (Continue Watching / Next Up / Latest), library browsing with sorting and
  paging, series → season → episode navigation, search, watched toggles, and
  playback progress reported to the server every 10 s like any first-class client.

## Building

Requirements: Rust (stable), Node 20+, and the GTK3/WebKitGTK 4.1 + libmpv dev
headers (`libmpv-dev`) — mpv is linked in at build time, not just installed
alongside the app. On a machine without root, run `.build-deps/setup-deps.sh`
to fetch and extract the headers locally, then `source .build-deps/env.sh`
before building.

```sh
npm install
./build-deb.sh   # compiles frontend + Rust, bundles, writes ./aquarium.deb
```

Final artifact: `aquarium.deb` in the project root (also left at
`src-tauri/target/release/bundle/deb/`). Install it with:

```sh
sudo apt install ./aquarium.deb
```

The package depends on `libmpv2`, `libwebkit2gtk-4.1-0` and `libgtk-3-0` rather
than carrying them, so apt resolves them from the distro.

## Development

```sh
source .build-deps/env.sh
npm run tauri dev
```

The uosc layout and mpv config install to `/usr/share/aquarium/mpv`, found at
runtime relative to the executable; `$AQUARIUM_MPV_CONFIG` overrides it.

## Storage

- Config: `~/.config/aquarium/config.json` (server, saved accounts, device id,
  prefs; tokens only when there is no desktop keyring)
- Downloads + offline progress queue: `~/.local/share/aquarium/`

## Releases & updating

Pushing a `v*` tag (e.g. `git tag v0.1.0 && git push --tags`) triggers a GitHub
Actions build that publishes `aquarium.deb` to [Releases](https://github.com/eggprez/Aquarium/releases).

An installed app updates itself from there: Settings → General → About → Check for
Updates (see `src-tauri/src/updates.rs`). Installing a downloaded package over the
installed version with `sudo apt install ./aquarium.deb` does the same thing.
