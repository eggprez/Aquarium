# Feature list

Things the apps should gain, one entry each, with what is there today so a
session can start from the gap rather than rediscover it. Started 2026-11-05.
Each entry names the Apple files it touches; the Linux app follows later
unless the entry says otherwise.

## Music

### Music search, online and offline, from three places

**Wanted:** one music search that works whether or not the server is in
reach, and that is offered in three places:

1. The main Search tab (the search the whole app shares).
2. The Music tab.
3. The music section under Downloads.

Offline it searches what is downloaded; online it searches the server and
shows what is downloaded when the server drops out mid-search. Same results
layout everywhere: artists, albums, songs.

**Today:**

- The Music tab already has this: `MusicSearchView` in
  `Aquarium/Aquarium/Music/MusicTabView.swift` searches the server, falls
  back to `OfflineMusic.search` when the server is unreachable, and keeps
  the local hits if the server dies during a search.
- The main Search tab (`Aquarium/Aquarium/Views/SearchView.swift`) asks the
  server for music above the video grid but has no offline path at all: with
  the server away it finds nothing, downloaded music included.
- The Downloads page's Music door opens `OnDeviceLibraryView(isDownloadedPage:
  true)` in `Aquarium/Aquarium/Music/OnDeviceViews.swift`, which has no
  search field.

**Built 2026-11-06** (branch `claude/music-search-grid`): one engine and one
results view in `Aquarium/Aquarium/Music/MusicSearch.swift`, used by all
three. The Search tab answers from the downloads when the server is out of
reach or stops answering mid-search, and says so under the field. The
Downloaded page (Downloads → Music, and Library → Downloaded) has its own
field that searches the downloads alone, even online, and opens the
on-device pages. The Music tab keeps its field, now on the shared engine.
Not yet: the Apple TV has no music results at all. (The Mac has them since
2026-12-17 — see "Mac catch-up" below.)

**Follow-up 2026-11-06** (branch `claude/music-search-field`): the field
was the system's `.searchable` drawer, which stays folded under an inline
title until the list is pulled down and is not drawn at all on the Duo's
inside screen, so neither the Music tab nor the Downloaded page had a search
anyone could see. Both now draw their own field under the bar
(`MusicSearchField` in `MusicSearch.swift`), in view at every width, with
Cancel beside it while a search is up.

### Artist page: top songs, then every album in a grid, then the rest

**Wanted:** the artist page in this order:

1. Top songs.
2. All albums, as a grid that wraps (not a sideways carousel), so a
   prolific artist's whole discography is on the page.
3. Everything else underneath: Appears On, biography, similar artists.

**Built 2026-11-06** (same branch): `ArtistDetailView` in
`Aquarium/Aquarium/Music/MusicDetails.swift` now draws its albums with
`AlbumGrid` (two across on a phone, as many as fit on an iPad) under Top
Songs, and asks for up to 500 albums rather than 100. The on-device artist
page in `Aquarium/Aquarium/Music/OnDeviceViews.swift` does the same; its
genre page keeps the shelf. Appears On, About and Similar Artists follow,
unchanged.

## Mac catch-up (2026-12-17)

**Wanted:** the Mac app at parity with iPhone and iPad. The audit of
2026-12-17 found three gaps: no Music or Audiobooks; no widgets or Control
Center buttons; and smaller items (SyncPlay in the Playback menu, starting
SharePlay with no call, an app icon choice, sidebar order).

**Today (2026-12-17, step 1, Music):** Music and Audiobooks are sections in
the Mac sidebar's Libraries group, as on the iPad (`AppModel.hasMusic` /
`hasBooks`; the Music screens build for macOS). What is playing is a bar
along the foot of each page (`macPageMiniPlayer`: one wrapped round the
page column is never drawn on a Mac); Now Playing opens as a
sheet over the window, with the music player's own volume slider and an
AirPlay route picker. A Music menu in the menu bar (`MusicCommands+Mac.swift`)
has play/pause ⌥⌘P, next/previous ⌥⌘→ ⌥⌘←, shuffle, repeat, Now Playing ⌥⌘N
and Stop. Home has the music rows, Search the music results, Downloads a
"Music & Audiobooks" section. The A–Z strip is left out on the Mac
(type-select instead). Mac Settings already had its Music pane, shown now.

**Today (2026-12-17, step 3, small items):** the Playback menu has Watch
Together with SyncPlay… (the same "which group?" question as the "…" card)
and, in a group, Leave SyncPlay. Watch Together with SharePlay with no
FaceTime call opens the Mac share picker, whose SharePlay starts the call with
the title offered (`SharePlayCoordinator.invite`, through
`NSItemProvider.registerGroupActivity`). Settings ▸ General ▸ Dock Icon
opens the iPhone's icon shelves in a sheet; the pick is kept and put in the
Dock at every launch (`MacDockIcon`). A Mac app can only change its icon
while it runs, so Finder, Launchpad and the Dock with Aquarium closed keep
the original.

**To do:** step 2, widgets and Control Center buttons (a macOS widget
extension; needs an App Group on the Mac App ID); later, sidebar order, mpv
in Picture in Picture, the audio-sync tool. Now Playing as its own window
rather than a sheet is still open.

## Linux parity audit (2026-11-20)

What the Apple app (iPad and Mac layouts) does or shows that the Linux app
does not. Read from both sources, area by area, with a sample of the claims
re-checked by search; nothing here was compared on screen, and sizes,
spacing and the glass look still need Apple screenshots beside the Linux
app. Apple-only work is left out: SharePlay, AirPlay, CarPlay, the Watch,
widgets, Siri, iCloud, alternate icons, the foldable layouts, tvOS.
S / M / L is the rough size of the Linux work. Grouped into the phases the
work is planned in.

Already at parity: sign-in (discovery, saved servers, user list, Quick
Connect, accounts), the dark palette, sidebar width, Next Up and playback
settings, IPTV settings, the speed check before a stream (Linux always runs
it), keyboard and pointer basics in the player.

### Phase 1 — the player over the picture

Apple draws its controls over the video; Linux has one opaque 72 px bar
under it with twelve icon buttons. Files: `Player/Chrome/*.swift` against
`Linux/src/main.ts` (`pb-*`) and `styles.css`.

- **L** Three zones over the picture with scrims: title row (Back, title,
  PiP, "…"), centre skip / play / skip, bottom band (timeline, times,
  pills).
- **M** Labelled pills in order Info, Audio, Subtitles, Quality (showing
  Auto / Direct / rung / Downloaded), Up Next · N, Fill; Quality and Up
  Next hidden when they do not apply.
- **L** Cards (340 pt, header, vertical rows with a detail line and a tick)
  in place of the horizontal strip of buttons.
- **M** "…" card joining Speed, Sleep timer, Stop after this episode and
  Change channel; Linux has three separate buttons.
- **M** Quality card: Auto as the first row, then Downloaded, Direct,
  rungs, a note. Ladders differ: Apple 36/20/16/10/5/2.5 Mbps, Linux
  35/18/10/5/2.5.
- **M** Audio and Subtitles cards list the server's tracks, with the ones
  that reopen the stream marked; Linux lists mpv's current tracks only.
- **M** Info popover: poster, facts, overview, Coming Up ×3 on live, then
  the stream facts in three groups; Linux has a 12-cell fact strip.
- **M** Timeline: intro and credits spans marked, a larger trickplay
  preview riding above the thumb with time and chapter.
- **M** Live: programme progress, start, "N min left · ends HH:MM", a red
  LIVE capsule by the title.
- **M** Skip intro and the Up Next card float over the picture; a bitrate
  badge at the top says when quality moved (Linux toasts may sit under
  fullscreen video — unverified).
- **M** Error card over the picture with the diagnosed cause, and a "No
  picture in this stream" banner (`StreamDiagnosis.swift`).
- **S** Title is the episode name with "Series · S/E" above; Fill is
  remembered; running "+30 s" skip total; spinner in the play button;
  controls stay up while paused; right-click menu gains Quality, Up Next,
  Sleep, Stop After This Episode, Fill; a Stop key; Esc answers Up Next.
- **S** Track memory applied before the stream is asked for; Auto with a
  90 s grace after a manual choice; Up Next lists downloaded episodes when
  offline.

**Built 2026-11-21** (uncommitted, branch `linux-tiers`), within the bar:
the layering was left alone, so nothing is drawn over the picture. The bar
is two rows beside the title (timeline, then transport and labelled pills:
Info, Audio, Subtitles, Quality with its state, Up Next · N, Fill, "…").
A pill opens a card of rows in a band above the bar; the backend clips the
video off that band (`player_set_card_band`) without moving the picture.
Done: the Quality card with Auto first, Audio and Subtitles cards with
codec and layout, the "…" card (speed, sleep, stop after this episode,
change channel, and the ways into chapters, picture and delays), the Info
card (poster, facts, overview, on now / coming up, three fact groups),
intro and credits marked on the timeline, the live programme timeline and
LIVE capsule, the episode name as the title, Fill remembered, a running
skip total, controls up while paused, the right-click entries, Esc
answering Up Next, adaptive changes said in the bar.
Not done: controls over the picture and the centre cluster (needs the
video below a transparent page), server-side track lists that reopen the
stream, the 36/20/16 ladder, the larger trickplay preview, the error card
and no-picture diagnosis, track memory before the stream opens, Auto's 90 s
grace, downloaded episodes in Up Next offline, a Stop key.
Checked in the app on a local clip and on a server episode (Quality card,
pill states, Up Next count, intro mark, the card band windowed and
fullscreen). A live channel and the X11 backend were not run.

Linux keeps what Apple's chrome lacks: Stop, volume and mute on the bar,
Chapters, the Picture panel, subtitle and audio delay, the whole-season Up
Next strip, channel tiles with progress, the `?` sheet.

### Phase 2 — browsing

Files: `Views/{HomeView,LibraryView,SearchView,FavoritesView,ItemDetailView,
PersonView,ItemContextMenu,Components}.swift` against
`Linux/src/views/{home,library,favorites,item}.ts` and `ui.ts`.

- **L** Person page (portrait, dates, bio, Films and Shows); Linux searches
  the name.
- **M** Home hero: a random draw of six with FEATURED / NEXT UP / CONTINUE
  WATCHING, backdrop thumbnails, chevrons, arrow keys; Linux shows the
  first five Next Up with dots.
- **M** Home: Recently Played and New Music shelves; abandoned episodes
  cleared from Continue Watching (and its setting); a Refresh key.
- **M** Library: a name filter field; Runtime sort and Reverse Order;
  multi-select with batch watched / favourite; thumbnail size; a sticky
  header; paging without a button; a list (table) view; the A–Z index.
- **M** Search: scope All / Films / Shows / Episodes, music and audiobook
  results above the films, client-side ranking, Return opens an exact
  match.
- **M** Item page: Favorite button, Trailer button, a season page with its
  episodes and a Show › Season breadcrumb, tagline and studios, a Download
  button that shows its state, "N episodes · M watched".
- **M** Item page look: poster on a blurred wash of the backdrop, one
  accent capsule plus icon discs; Cast & Crew with directors and writers
  as tiles; compact episode rows.
- **S** Cards: year · runtime · rating, unplayed count as a badge.
- **S** Context menu: Play Next Episode, Go to Season, Copy Title, a
  download entry that follows state; Favorites gains two sorts.

**Built 2026-11-21** (uncommitted): the person page (`views/person.ts`,
cast and crew tiles open it); the Home spotlight as a random draw of six
marked Featured, with chevrons and arrow keys; the library name filter,
Runtime sort and Reverse, and "N films / shows"; search scopes and music
results above the films; on the title page a Favorite button, tagline and
studios, Cast & Crew with directors and writers, "N episodes · M watched",
and a season's address opening its show on that season; cards with year ·
runtime · rating and an unplayed badge; Play Next Episode, Go to Season
and Copy Title in the menu.
Not done: Recently Played and New Music on Home, abandoned-episode
clearing, a Refresh key, multi-select, thumbnail size, the sticky header,
the list view, the A–Z index, client-side search ranking, the Trailer
button (the app has no way to open a link or play a remote trailer), the
Download button's state, the blurred-wash header and compact episode rows.

### Phase 3 — music and audiobooks

Files: `Music/*.swift` against `Linux/src/views/{music,musicCommon,
musicPlayer,musicDownloads,books}.ts`, `stations.ts`, `audio.ts`.

- **L** Music with no server: offline Listen Now, on-device artist, album,
  genre and playlist pages, stations from downloads, saved playlists,
  favourites queued for sync. Linux allows only the flat Downloaded page.
- **L** Stations learn during a session (finished, skipped and removed
  songs re-deal the queue), the "What's leading in the mix" sheet, and
  Surprise Me's mood memory.
- **L** Now Playing as one column: source line, cover, title with a star,
  scrubber, transport, volume, a foot row; lyrics replace the cover, the
  queue slides over. Linux is two columns.
- **M** Library landing page of doors over Recently Added; a Favorites
  page; the A–Z index; Play / Shuffle on Songs.
- **M** Download state on every song row and book cover; menus that say
  Remove Download or Downloading…; Download on a playlist; a "Downloading
  N songs" banner.
- **M** Listen Now: greeting title, station cards with the seed's cover
  and a reason, more station kinds (favourite artists, Rediscover, Deep
  Cuts), a ranked Top Songs.
- **M** Search field always in view above Listen Now and Library; offline
  hits grouped as artists, albums, songs, playlists.
- **M** Audiobooks as one page with a Year sort; "42% · 5h 12m left";
  Pause / Resume on the book page; previous / next chapter; an offline
  Audiobooks tab and book page.
- **M** Page headers: colour wash, wide Play plus round Shuffle; artist
  hero with the name over the backdrop; About clamped with More.
- **S** Lyrics kept with downloads; floating mini player card; grouped
  Song Info; smart playlist Refresh and offline answer; genre Artists
  shelf.

**Built 2026-11-21** (uncommitted): downloaded music as a library of its
own (`#/music/downloaded/album/…` and `…/artist/…`, with Artists, Albums
and Songs on the Downloaded page and in offline search); with no server
the Music and Audiobooks sections show what is downloaded instead of the
offline screen; a download mark on song rows and on album and book
covers, and menus that say Download, Downloading… or Remove Download
(playlists can be downloaded); a Favorites tab; Play and Shuffle on Songs;
the greeting title, ranked Top Songs and See all on Listen Now; "47% · 4h
19m left", a Year sort, Pause / Resume on the book page and previous /
next chapter; About clamped with More; a star on Now Playing; an Artists
shelf on the genre page.
Not done: the one-column Now Playing, station learning with its "leading
in the mix" sheet and mood memory, the library landing page of doors, the
A–Z index, the "Downloading N songs" banner, more station kinds and the
station cards, lyrics kept with downloads, the floating mini player.
Checked in the app online: Listen Now, Favorites, Songs, a genre, an
artist, Audiobooks and a book page. Nothing that needs a downloaded song
or the server out of reach was run (this machine has no music downloads).

### Phase 4 — downloads and Live TV

Files: `Views/{DownloadsView,DownloadsView+Mac,DownloadedSeriesView,
TVGuideView,TVGuide+Mac}.swift`, `Core/DownloadSegments.swift` against
`Linux/src/views/{downloads,livetv}.ts`, `src-tauri/src/downloads.rs`.

- **M** Intro and credits markers kept with a download, so Skip works
  offline.
- **M** Picture subtitles burned into a transcoded download when chosen.
- **L** Downloads as one page (Downloading, Up Next, Failed, then Shows
  and Films) with "42 items · 120 GB · 310 GB free"; Linux has three tabs
  and no totals.
- **M** A downloaded show as one episode list under season headers with
  sizes; every delete confirmed with a count and bytes; multi-selection.
- **S** Show the downloads folder; Sync only when something waits; the
  "waiting for the server to encode" hint.
- **M** Guide: click selects, a popover follows, double-click tunes; a
  right-click menu; Linux opens a dialog on a programme and plays on a
  channel click.
- **S** Guide: Refresh on the page, channel count in the subtitle, filter
  matches what is on now, a failed fetch keeps the grid, the schedule
  extends itself, Earlier / Later move three hours, back to now after 30
  minutes away, zebra rows, genres in programme info.

**Built 2026-11-21** (uncommitted): intro and credits markers kept per
download (localStorage `aquarium-dl-segments:<id>`, written when a
download starts and when one is played online, read when the server gives
none, removed with the download); the storage line "268 items · 393 GiB ·
606 GiB free"; sizes on show and season headers; every delete of finished
files confirmed with its count and size; Show in Files for the downloads
folder; in the guide a Refresh button, "Today · 11 channels" and "1 of
11 channels" while filtering, a filter that also matches what is on now,
Earlier / Later by three hours, a banner with Retry on a failed fetch,
zebra rows, genres in programme info, back to now after 30 minutes away,
a right-click menu (Play Channel / Show Info / Copy Title) and
double-click to tune.
Not done: Downloads as one page, multi-selection, picture subtitles
burned into a transcode, the per-channel artwork report.
Checked in the app: the Downloads header and a show's page, the guide's
head, filter by channel name and right-click menu. Not run: Skip offline
from stored markers, a delete and its confirmation, Show in Files, the
fetch banner, double-click to tune, the 30-minute return.

### Phase 5 — settings and the shell

Files: `Views/{SettingsView,MacSidebar,PadSidebar,MacCommands,Theme}.swift`
against `Linux/src/views/settings.ts`, `main.ts`, `index.html`,
`styles.css`.

- **L** Settings in eight panes (General, Account, Video, Audio,
  Subtitles, Music, Live TV, Storage) with switches and segmented
  controls; Linux is one long page of selects.
- **M** Missing settings: power-aware quality, the speed check as a
  choice, Fit / Fill default, audio delay, "Forced only" subtitles, a
  Music pane (autoplay, normalize, romanize, Station Mix), download
  default quality and simultaneous count, a server status row, sign-out
  confirmation. Ranges differ for subtitle size, picture sliders, zoom and
  aspect choices.
- **L** Library Copy: the library kept on the device with Sync Now and
  Delete (`Core/LibraryIndex.swift`); Linux has only its screen cache.
- **M** Sidebar: groups Home / Libraries (Music and Audiobooks among
  them) / Live / You; an account menu with sync status; a now-playing
  strip at the foot; a badge on Downloads; row menus; collapsible.
- **M** Keys: sections by number, Refresh, Home, Live TV, Downloads, Play,
  favourite, watched, thumbnail size. Linux has `/`, `?`, Esc, Alt+←.
- **M** Offline: the sidebar reduces to Downloads and every page carries
  an "Offline — showing downloads" strip with Retry.
- **M** A title, a library or the player in its own window.
- **S** Look: radius 14 against 12; a sidebar colour of its own; 40 pt
  rows with a neutral selected fill and only the icon in accent; the
  light theme's accent and status colours differ from Apple's.

Linux keeps: hardware acceleration and audio device pickers, subtitle
position, Smooth motion, the unmetered / keep-awake download toggles.

**Built 2026-11-21** (uncommitted). Settings: eight panes at
`#/settings/<pane>` (General, Account, Video, Audio, Subtitles, Music,
Live TV, Storage) with the last one remembered, switches for on/off and
segmented controls for Theme and Fit / Fill, in `src/settings.css`; a
sign-out confirmation, a server Status row, the Fit / Fill default, an
audio delay picker, "Forced only" subtitles, the speed check as a switch,
Normalize volume and Station Mix under Music, simultaneous downloads and
Show in Files under Storage; subtitle size as 60–180 %, two more aspect
ratios. Shell: the sidebar as Home / Libraries (Music and Audiobooks
among them) / Live / You, an account control at its foot with a menu
(switch account, Add Account, Settings, Sign Out), a count on Downloads,
an offline strip with Retry over a reduced sidebar, Ctrl shortcuts
(1–9, R / F5, [, Shift+H, F, Shift+L, Alt+J, comma), radius 14, a sidebar
colour of its own, 40 px rows with a neutral selected fill.
Not done: power-aware quality, romanize names, a default download
quality, the Library Copy, separate windows, a collapsible sidebar, row
menus, a now-playing strip in the sidebar, thumbnail-size keys. The light
theme keeps its darker accent and status colours for text (Apple's fail
4.5:1 on white); Apple's values are used for marks only.
Checked in the app: the sidebar groups and metrics, the account menu, the
shortcuts, the panes, the sign-out dialog (cancelled). Not run: the
offline strip and reduced sidebar, the Downloads badge with a transfer in
flight, account switching, "Forced only" against a file, any setting
actually changed.

### Phase 6 — the desktop

No Apple source; these are the Linux counterparts to Spotlight, Siri and
the icon's menu: a GNOME Shell search provider, and launcher actions for
Continue Watching, Shuffle Music and Resume Audiobook.

**Built 2026-11-21** (uncommitted), in `Linux/src-tauri/src/desktop.rs`,
`Linux/src/desktop.ts` and `Linux/src-tauri/desktop/`:

- Launcher actions in the `.desktop` file: Continue Watching, Shuffle
  Music, Resume Audiobook, each `aquarium --action=<name>`. A running app
  takes the action over D-Bus (`dev.aquarium.app`, `Activate`) and comes
  to the front, so no second window opens; with none running the app
  starts and its page takes the action.
- GNOME Shell search: `aquarium --search-provider`, started by D-Bus
  activation, answers `org.gnome.Shell.SearchProvider2` from
  `~/.local/share/aquarium/search-index.json` — the names of the
  library's films and shows, written by the app at most every six hours
  and removed at sign-out. No server and no token in the provider. A
  result opens the title's page; "show more" opens the app's search.

Checked with the built binary: an action at launch, a second launch
handing its action to the running app, the provider's answers over D-Bus,
the files inside the `.deb`. Not seen: the shell itself showing results
or the launcher menu, which need the `.deb` installed; Continue Watching,
Shuffle Music and Resume Audiobook were not run (they start playback).
Episodes, music and audiobooks are not in the index.

### Where it stands (2026-12-17)

Every "Not done" above re-checked against the Linux code, plus the Apple
work since 2026-11-21. Read from source only; neither app was run.

**Closed since the phases above:** Auto quality's 90 s grace after a manual
pick (`src/adaptive.ts` `MANUAL_GRACE`, 1.4.3); downloaded episodes in Up
Next offline (`findNextLocalEpisode`); a Refresh key (Ctrl+R, F5);
romanized names (`src/romanize.ts`); a default download quality
(`api.ts` `defaultDownloadQuality`). Also on Linux now: Delete from Server,
release years, downloading again or stopping while a download runs.

**Partly there:**

- Server-side tracks: audio reopens the transcode (`switchStreamAudio`);
  subtitles have no equivalent.
- Track memory: audio is chosen before the stream is asked for
  (`savedSeriesAudio`); subtitles only after mpv's first track list
  (`applyFirstTracks`).
- "Downloading N songs": a toast, not a banner.
- Power-aware quality: battery and power-saver change the picture chain
  (`power.rs`) but not the stream's quality cap.
- Collapsible sidebar: folds to an icon rail by itself under 760 px; no
  toggle.

**Still missing, by phase:**

- Player: the 36/20/16 ladder (still 35/18/10/5/2.5, `QUALITY_CHOICES`;
  waiting on a decision).
- Music: one-column Now Playing; station learning, "leading in the mix",
  Surprise Me's mood memory; more station kinds and station cards; the
  library landing page; A–Z index; lyrics kept with downloads; the floating
  mini player; offline genre and playlist pages, saved playlists and
  favourites queued for sync.
- Downloads: picture subtitles burned into a transcode
  (`download_extras.rs` leaves them out).

**Apple work since 2026-11-21 with no Linux counterpart:** the server
dashboard (all five phases; planned that way), SyncPlay, and the launch splash (not on the Mac either, so likely not wanted).

**Apple work that landed after this was written** (pulled 2026-12-17): the
first-run intro, Settings' basic and advanced modes, the audio-sync
calibration, the picture controls' removal and Auto as transcode-only with
a signal meter. The removal (184d6e9) and transcode-only Auto (8ec2633)
were already on Linux; the meter is parity batch 12, the modes batch 13,
the intro batch 14 and the sync test batch 19.

**Parity batch 1, built 2026-12-17** (`Linux/TESTING.md`
manual item 32):

- Ctrl+. stops playback (the Mac's ⌘.), in the `?` sheet and on the Stop
  button's tooltip.
- A title page's Download button says Download, Downloading…, Downloaded or
  Download Failed, and follows the queue and the backend while the page is
  up (`views/item.ts` `downloadButtonState`, `watchDownloadButton`).
- Search ranked as the Apple app ranks it (`views/library.ts` `rankSearch`,
  a port of `SearchView.ranked`, within each page), and Return opens the one
  title called exactly the term, now or once the results land
  (`openExactMatch`).

**Parity batch 2, built 2026-12-17** (`Linux/TESTING.md` manual item 33):

- Home ends with Recently Played and New Music where there is a music
  library (`views/home.ts` `fetchMusicRows`). On the Apple app these rows
  are the iPhone's and iPad's (`#if os(iOS)`); Linux has them because its
  Music section is there to open them into.
- Settings → Home → "Clear old unfinished episodes" (`home_clear_abandoned`,
  off by default): `continueWatching.ts` `abandonedEpisodes` is
  `HomeRows.abandoned` ported, and each Home load has the server forget
  those positions (`api.clearProgress`) and says how many went.
- A Trailer button on a film's and a show's page: a trailer file on the
  server plays in the player (`api.localTrailers`); otherwise the web one
  opens in the browser through `open_web_link` (`lib.rs`), which takes
  only http(s) and passes it to `xdg-open` as one argument.

**Parity batch 3, built 2026-12-17** (`Linux/TESTING.md` manual item 34):

- Poster size for every grid, the Mac's View ▸ Bigger / Smaller / Actual
  Size (`src/thumbSize.ts`, same 0.6–1.6 range and 0.15 steps), with
  Smaller, a slider and Bigger at the end of a library's filter bar and
  Ctrl+= / Ctrl+− / Ctrl+0 (not while playing, when those are the audio
  delay). Kept on this machine.
- A library's name, count and filter bar stay under the top bar while the
  grid scrolls (`.lib-sticky`).

**Parity batch 4, built 2026-12-17** (`Linux/TESTING.md` manual item 35):

- A library as a list, the Mac's `LibraryTable` (`src/libraryList.ts`):
  poster, title, favourite star, year, runtime, rating, score, watched.
  Title, Year, Runtime and Score headings sort through the server, the same
  sorts as the menu; Grid / List is kept for every library.
- Several titles at once, the Mac's selection and `LibrarySelectionMenu`
  (`src/selection.ts`): Ctrl-click and Shift-click (a plain click still
  opens, as everywhere in the Linux app), Ctrl+A, Esc; "N Selected" in the
  filter bar and a right-click on a selected title offer Mark as Watched /
  Unwatched and Add to / Remove from Favourites, whichever would change
  something, one server call per title.

**Parity batch 5, built 2026-12-17** (`Linux/TESTING.md` manual item 36):
Favourites gets what the Mac's has: the list layout (kept apart from the
library's), selection with its menu, Reverse, and the Release date and
Runtime sorts. The library's selection and Grid / List wiring is now shared
(`attachSelection`, `layoutSwitch`).

**Parity batch 6, built 2026-12-17** (`Linux/TESTING.md` manual item 37),
which closes Browsing:

- A title page's header sits on a wash of the backdrop's colours, as on the
  Mac and iPad. Linux draws it from the image's BlurHash stretched from 32 px:
  no download, no blur filter, and still. It replaces the moving 1600 px
  backdrop, whose parallax repainted the page on every scroll frame.
- A season's episodes are the Mac's compact rows: a 100 × 56 still, the name,
  then runtime, air date and the start of the overview on one line; rows
  alternate; Play and Download only under the pointer; a double-click plays.
  Several can be selected and marked watched or unwatched together.

**Parity batch 7, built 2026-12-17** (`Linux/TESTING.md` manual item 38):
Downloads is one page, as on the Apple app: Downloading, Up next and Failed
when there are any, then Shows, then Films, under the totals line Linux
already had. Shows and films can be selected together (Ctrl-click,
Shift-click, Ctrl+A, Esc); the "N Selected" menu, a right-click on the
selection and the Delete key delete them after one confirmation with the
files and bytes, or show them in Files.

**Parity batch 8, built 2026-12-17** (`Linux/TESTING.md` manual item 39): a
downloaded show opens as one list of its episodes under season headers (size,
Shuffle, Delete season…), as on the Mac, instead of a grid of seasons to open.
Rows can be selected across seasons; the menu has one watched verb for the
lot, Show in Files and Delete, and the Delete key asks once.

**Parity batch 9, built 2026-12-17** (`Linux/TESTING.md` manual item 40):
the no-picture diagnosis. mpv's `vo-configured` now reaches the page; a video
that plays 8 s of sound with no picture is asked for again as a transcode
when the server is sending the original, and otherwise gets a "No picture in
this stream" card above the bar saying whether there is no video track or
naming the codec that wouldn't decode. Downloads and M3U channels that fail
to open get the "This didn't play" card that server streams already had,
in place of a toast. (The scrubber's hover readout already named the chapter.)

**Parity batch 10, built 2026-12-17** (`Linux/TESTING.md` manual item 41):
the sidebar rows' menus (Refresh, Refresh Library, Refresh Guide, as on the
Mac) and a Now Playing strip above the account while the picture is in its
corner window, with play/pause and a click to bring it back. (The Mac shows
it whenever the player window is elsewhere; on Linux the picture is only
elsewhere in picture in picture.)

**Parity batch 11, built 2026-12-17** (`Linux/TESTING.md` manual item 42):
the Library Copy (`Linux/src/libraryCopy.ts`, after `Core/LibraryIndex.swift`)
for the video libraries: Settings → Storage turns it on, with Sync Now and
Delete Copy; the first sync keeps everything, later ones fetch what changed
(`MinDateLastSaved`) and sweep user data, additions and deletions. With no
server, library grids, a show's seasons and episodes and the item lookup
answer from it, and the offline sidebar keeps those libraries. Differences
from Apple: the cursor uses this computer's clock wound back ten minutes
(the Apple app reads the server's); artwork isn't saved alongside (WebKit's
own image cache is all there is); the copy answers only when the server
can't, since Linux's screens already paint at once from their own cache.

**Parity batch 12, built 2026-12-17** (`Linux/TESTING.md` manual item 43):
Auto's quality change as a signal meter in the bar's state badge: four bars
filling 2 → 3 → 4 going up (green) or emptying 4 → 3 → 2 going down
(orange), then the quality's short name ("1080p", "Original",
"Downloaded"); the long sentence stays in the tooltip and the toast. One-shot
steps at 350 and 300 ms, none under reduced motion.

**Parity batch 13, built 2026-12-17** (`Linux/TESTING.md` manual item 44):
Settings' basic and advanced modes (`Linux/src/settingsMode.ts`). The switch is
the last block of General; basic keeps the person's own values and sets each
advanced one to its basic value (mostly the app's default, Auto and the
Library Copy on), and each pane's advanced rows sit greyed under a closed
"Advanced" at its foot. Advanced until switched (the intro will ask).

**Parity batch 14, built 2026-12-17** (`Linux/TESTING.md` manual item 45):
the first-run intro (`Linux/src/views/intro.ts`), laid out as the Mac's:
basic or advanced first, then quality (with what the account may transcode,
from `/Users/Me`), languages, Seerr and downloads in basic; downloads,
appearance and Live TV too in advanced. Once per computer (`intro_done`);
Settings › General › Run Setup Again reopens it.

**Parity batch 15, built 2026-12-17** (`Linux/TESTING.md` manual item 46):
Music's sections as the Apple app's (Listen Now, Library, Search,
Downloaded), the Library landing page of doors over Recently Added with the
doors as a row on each library page, and the floating mini player card.

**Parity batch 16, built 2026-12-17** (`Linux/TESTING.md` manual item 47):
music with no server goes past the flat Downloaded page: saved playlists
(names and songs, kept every six hours while online) and the songs' genres
open as on-device pages, and a favourite set offline is queued and sent
when the server is back (`Linux/src/musicOffline.ts`). Offline Listen Now
and stations from downloads are still Apple-only.

**Parity batch 17, built 2026-12-17** (`Linux/TESTING.md` manual item 48):
stations learn during a session (finished, heard most, skipped mid-way or
early, removed; each fading the ones before) and re-deal what they dealt
after the next song, with Up Next's "What's leading in the mix" sheet; Listen
Now's station kinds in the Apple app's order (artists played most, recent,
favourites, genre mixes, Rediscover, Deep Cuts) on 280 × 92 cards with the
seed's cover and a reason. Surprise Me's mood memory was removed from the
Apple app (77b0f7c), so there is nothing to match.

**Parity batch 18, built 2026-12-17** (`Linux/TESTING.md` manual item 49):
Now Playing as one column, lyrics and chapters in the cover's place and Up
Next as a card sliding over; a downloaded song's lyrics kept beside its
file (`lyrics.json`) and read from there. Still Apple-only in music: the
A–Z index, the "Downloading N songs" banner, offline Listen Now and
stations from downloads beyond the offline mix.

**Parity batch 19, built 2026-12-17** (`Linux/TESTING.md` manual item 50):
the audio sync test. Settings › Audio › Test audio sync plays the Apple
app's own sync clips (24, 25, 30, 50, 60 fps; shipped in the .deb under
`/usr/share/aquarium/sync`, about 12 MB) on a loop, with a card under the
picture that moves the audio delay as it plays and gives the rate and delay
for the iPhone's Measure page. Differences, both from the invariant or the
platform: the code is written in the card, not drawn over the clip as a
picture code, so the phone takes it in its manual fields; and Linux keeps
one audio delay where the Apple TV keeps one per rate.

**Parity batch 20, built 2026-12-17** (`Linux/TESTING.md` manual item 51):
separate windows. "Open in New Window" on a library's, Collections' and
Favourites' sidebar rows and on every title's menu (tiles, list rows, the
detail page's own menu) opens that page in a second window (`browse-N`,
`open_route_window` in lib.rs) named after it, with its own Back and
search and no sidebar or player bar, as the Mac's title and library
windows are. Anything played, queued or downloaded there runs in the main
window, which comes forward for a video (`src/windows.ts`,
`src/browseServe.ts`); the second window wires none of the player, music,
download-queue, MPRIS or desktop integration. Closing it leaves the main
window as it was; closing the main window, signing out or switching
account closes the others. Differences: a station started in a second
window plays its first deal without learning (its source can't cross
windows); settings changed in one window reach another when it is next
focused; Linux opens a new window each time where the Mac brings an open
window for the same page forward; the player is not one of the pages a
window can hold.
Checked in the app (`AQUARIUM_TEST_EVAL` and the new
`AQUARIUM_TEST_EVAL_BROWSE`): the row menu opening a library in a second
window with no sidebar; a channel clicked in a second window playing in
the main one; closing the second window with playback untouched; closing
the main window with a second open ending the process. Not seen: whether
Mutter lets the main window come forward (`setFocus` was asked; the page
reported no focus) and a music or download start from a second window.

Left out on purpose, because nothing can be drawn over the video on Linux
(the video surface sits above the webview; see `Linux/CLAUDE.md`): controls
over the picture with the centre cluster, and a larger scrub preview floating
over it. Both stay in the bar.

Left out on purpose: the A–Z index. On the Apple app it is iPhone and iPad
only (`Views/LetterIndex.swift`: "The Mac has a keyboard"), and the Linux
app follows the Mac's layout.

Left out on purpose: the 36/20/16 ladder. The comment over Linux's
`QUALITY_CHOICES` gives its reason (rungs about 2× apart, so a step-down
gets somewhere), and a new ladder would turn a saved 35 or 18 Mbps default
into Direct (`defaultBitrate` accepts only listed rungs). Needs a decision,
and a migration of saved choices if it goes ahead.

**To check:** asked for a transcode, Linux names no subtitle
(`api.ts` `PlaybackInfo` body), so the server may burn in the account's
remembered subtitle unasked, the case Apple fixed on 2026-11-29
(`PlaybackSource.burnedInSubtitle`). Not reproduced on Linux.

## Requests

### Asking for films and shows through Seerr

**Wanted:** Seerr fully part of the app, not a web page inside it, and held
to the same security as the Jellyfin connection.

**Built 2026-11-16** (branch `claude/seerr-requests`), Apple app and Linux
app. `Aquarium/Aquarium/Core/Seerr/` is the client (its header comment has
the security rules: Quick Connect sign-in with the app's own Jellyfin
session, no password kept, no admin API key, session in the keychain, cookie
to one origin, posters through Seerr only). `Aquarium/Aquarium/Views/Seerr/`
is the screens: a "Not in Your Library" row in Search, a request page per
title, a Seerr page (called Requests until 2026-11-16; your requests as one carousel, then Trending /
Popular / Upcoming; a notice when Seerr's Cache Images is off, since Seerr
then serves no posters), a missing-seasons banner on a show, missing films on a collection
and on a person, "Like This, Not in Your Library" on a film's, show's,
season's and episode's page, and Settings → Account → Requests. Linux: `Linux/src/seerr.ts`,
`Linux/src/views/requests.ts`, `Linux/src-tauri/src/seerr.rs`.

**To do:**

- Check against a real Seerr server (the tests use a stand-in; see
  `Aquarium/TESTING.md` and each platform's `MANUAL.md`).
- Build and run the Linux side on the Linux machine: it was written on a Mac
  with no Node or Cargo and has never been compiled.
- Not built, by choice: approving or declining as an administrator, reporting
  a problem with a title, a Home row of requests, notifications, the Watch.
- Apple TV: after Request is pressed, focus goes to the tab strip instead of
  Cancel Request.

## Watching together

### SharePlay: start from whose progress

**Wanted:** on a SharePlay call where each person has their own account
(same Jellyfin server or not), a question asking whose saved spot everyone
starts from.

**Built 2026-11-18**, iPhone, iPad and Mac (`Aquarium/Aquarium/Core/SharePlay.swift`,
the alert in `Player/PlayerScreen.swift`, rows in `Player/Chrome/PlayerMenus.swift`
and `Player/PlayerMacMenus.swift`). Each device sends its account's saved
spot (`SharedProgress`) over the session; the person who put the title on is
asked "Start from whose progress?" (you, each friend with a spot, From the
Beginning); the pick is a seek, which the coordinator makes everyone's.
"…" → Start From Someone's Progress… asks again. A device that joins now
opens at the start and is placed by the coordinator, instead of seeking to
its own spot (which would have moved everyone).

**To do:**

- Try it on a real FaceTime call (iPhone MANUAL.md); no simulator can.
- Fixed the same day: "Start Only for Me" no longer shows an error; no
  `aquarium://` fallback link (the App Store is offered instead); the
  invitation carries the poster; streams are matched by the item id in the
  address (no main-actor read, which could trap); a joiner whose server or
  account can't open the title is told and leaves; an mpv joiner switches
  engine even with Settings set to mpv, and only for the session's title;
  closing the player leaves SharePlay; End SharePlay for Everyone; "Alex
  paused / played / jumped to 23:10" toasts; with no call on, iPhone and iPad
  open the system's SharePlay sheet to start one.
- Linux: no SharePlay (Apple only).

### SharePlay on the Apple TV

**Wanted:** SharePlay on the Apple TV as well.

**Built 2026-11-18** (`Core/SharePlay.swift`, the part at the end;
`Player/PlayerModel+Group.swift`; `Aquarium-tvOS.entitlements`). The Apple
TV's player is mpv, so its session is joined through an
`AVDelegatingPlaybackCoordinator`: the coordinator's orders (play from here
at this moment, pause, seek) are carried out on mpv, and the remote's
play/pause and jumps are asked of the coordinator. Swipe down in the player
→ Watch Together tab. An Apple TV and an iPhone can be in the same session.

**To do:**

- Never run in a real session: no simulator has FaceTime. Check on the Apple
  TV with a call on it, or one moved to it from an iPhone (TV MANUAL.md).
  What SyncPlay shares with it (the player's group seam) is tested.
- The Apple TV has no system sheet to start a call from: with no call on it
  says to start one first.

### "TV shows don't have SharePlay" (reported 2026-11-18)

**Fixed 2026-11-18**, two causes found:

- Watch Together was last in the "…" card, under Speed, Sleep timer and
  After this. An episode is the title with all three, so on a phone held
  sideways it was below the fold. It is first in the card now.
- An episode that is downloaded plays from the download, and Watch Together
  was never offered on a download. It is now: choosing it leaves the
  download for the server's stream at the same moment. A device joining a
  session also opens the server's stream rather than its own download,
  which the coordinator could not match to anyone else's.

**To do:** confirm on the phone which of the two it was.

### SyncPlay (Jellyfin's own watch-together)

**Wanted:** the Jellyfin equivalent, under SharePlay, on iOS and tvOS.

**Built 2026-11-18**, iPhone, iPad, Mac ("…" card) and Apple TV (Watch
Together tab): `Core/SyncPlay.swift`, `Core/SyncPlayWire.swift`,
`Player/Chrome/WatchTogether.swift`, `Player/PlayerModel+Group.swift`.
"Watch Together with SyncPlay" asks which of the server's groups to join, or
starts one named for you with what is playing put on. Everyone in the group
is on the same server; pause, play and jumps are everyone's; a device that
runs dry holds the rest; the next thing anyone plays is put on for the
group. No FaceTime call, and it works with people in a browser or another
Jellyfin client. Settings has a SyncPlay row (Account page on the Apple TV)
for joining with nothing playing. One of SharePlay and SyncPlay at a time.

**To do:**

- Tested against the QA server with a scripted second person
  (`PhoneSyncPlayTests`, `TVSyncPlayTests`). Not yet tried with two real
  devices side by side, or with Jellyfin's web client in the group.
- The group plays at normal speed (the speed chips are hidden in a group).
- Not built: the group's queue beyond one title (add next, reorder), who
  pressed pause (the server doesn't say), a SyncPlay item in the Mac's
  Playback menu (it is in the "…" card), Linux.

## Brand

### One-word wordmark ("aquarium" with a bubble for the i's dot)

**Wanted:** the name drawn as one word. "Aqua·rium", with its two weights and
two colours, came from FellyJin, where the split joined two real words.
Option 03 of the sixty on the wordmark page was picked on 2026-11-20.

**Built 2026-11-20**, every platform. The Apple app has `Shared/Wordmark.swift`
(SF Rounded heavy, lowercase, a dotless i with a purple `WordmarkBubble`
over it, read as "Aquarium"). It is compiled into the app, the watch app and
the watch widgets, and drawn in `BrandMark`, both sign-in headers
(`LoginView`), the tent idle screen, and the watch widget's empty state. The
tvOS Top Shelf images are redrawn by `Tools/IconGenerator` (`drawWordmark`).
Linux has `wordmark()` in `src/ui.ts` and `.wordmark .wm-i::after` in
`styles.css`, used in the sidebar (`index.html`), the sign-in card and
Settings → About.

**To do:**

- Linux has no bundled rounded face, so it uses one only if the system has
  one, otherwise Inter. Bundle Nunito (`@fontsource-variable/nunito`) if Inter
  looks too square next to the Apple app.
- The watch's navigation title and the "Aquarium" storage label stay plain
  text (system title, data label).
- Check the bubble by eye on hardware (iPhone MANUAL.md "The wordmark", Linux
  TESTING.md 29, the Top Shelf in TV MANUAL.md §4).

### Animated launch splash (2026-12-08)

**Wanted:** the short animation many apps play as they open: the icon on
screen for a moment, moving, then the app.

**Built 2026-12-08**, iPhone, iPad and Apple TV. `Views/LaunchSplash.swift`
lays it over the first window: the icon the person picked (its Settings → App
Icon picture) rises gently into place, bubbles drift up past it, five fish
of three kinds (drawn in SwiftUI: shading, scales or bands, fins, an eye, a
lazily sweeping tail) glide round it both ways, each along one smooth curve, two of them
behind the icon, the wordmark comes in under it, and at about 2 s the icon
swells softly and fades through into the app; 2.5 s in all, calm rather than
showy (the first version, with darting fish, was 1.45 s and asked to be
calmer on 2026-12-08; the fish then rode sine waves, and their noses swinging back at a crest read as a glitch, so each now follows one unbroken curve). The system launch screen is painted the app's
background colour
(`LaunchBackground`, named in Info.plist's `UILaunchScreen`) so the hand-over
is seamless. The app loads underneath and a tap ends it early. Once per
process: not on a second iPad window or a return from the background. Reduce
Motion gets a hold and a fade, with no fish or bubbles. Not on the Mac (Mac apps open straight to their
window) or the Watch. UI tests skip it unless launched with
`-AquariumTestSplash YES`.

**To do:**

- Watch it on hardware with a few different icons, light and dark (iPhone,
  iPad and TV MANUAL.md, "Launch splash").
- The launch screen follows the system's light or dark setting, the app's
  own Appearance setting can differ, so a person who forces the other one
  sees the colour change as the splash starts.

## Phone layout

### A top bar that floats over the artwork

**Wanted:** the iPhone's solid band at the top looked clunky. Something
modern that fades, or sits on the posters, and hides as little of them as
possible. Ten mock-ups on 2026-11-20; option 6 (a progressive blur) was
picked and then cut down three times until only the clock strip was blurred.

**Built 2026-11-20**, iPhone (`Views/PhoneHeroBar.swift`, used by `HomeView`
and `ItemDetailView`). The hero and a title's artwork run to the top of the
screen; the wordmark with Search and Refresh, or Back, float on it in white.
Behind the clock is a blur with no tint of its own, so it takes the
poster's colours, and it ends at the bottom of the status bar. Once the
artwork has scrolled away the blur reaches past the bar's row, the glyphs
turn the page's colour, and a title page shows its name beside Back.

**Built 2026-11-20, iPad and Mac** (`Views/HeroBarBlur.swift`). The iPad's
floating bar used to gain a tinted band with a hairline once the page scrolled;
it now has the same untinted blur, thin under the clock over artwork and
deeper once the page is under it. On the Mac, Home's hero and a title page's
wash now run up under the window toolbar instead of starting below a band, and
the same two-step blur sits pinned beneath the toolbar (the window-colour wash
across the top of the hero is gone).

**Built 2026-11-21, every solid bar** (`BarBlur` in `Views/HeroBarBlur.swift`,
`TopBarFrame` in `Views/Components.swift`). No page draws a solid band any
more. The iPhone Duo floats `PhoneHeroBar` on Home and title pages too, on
both screens, in the frame its solid bar took — below the front screen's
dead touch strip, on the inside screen's status strip when held upright —
with the artwork reaching up by that much. Search and Live TV keep
`AppTopBar` with the blur under it instead of the band and hairline (Live
TV's header stands above the guide rather than over it, so there the blur
has only the page under it).

**Fixed 2026-11-21, no blur on the Duo until the page scrolled.** Over
artwork the blur covered only what the status bar took above the bar, and on
the Duo's front screen and its inside screen held sideways that is nothing
(the safe area's top is zero), so the bar had no blur until the page had
scrolled past the hero. The blur over artwork is now never shorter than 47
points (`BarBlur.least`, what an iPhone 17 has): there it starts at the top
of the screen and eases out behind the bar's row. Phones with a shorter
status bar come up to the same 47: an iPhone SE had 8 points of blur, a
notched iPhone 35, an iPhone 15 or 16 42. An iPhone 17 and the Pros are
unchanged.

**Changed 2026-11-21, the thin blur is for the top of the page only, and it
grows instead of crossfading.** The blur kept to the strip under the clock
until the hero had scrolled right out from under the bar (420 points on
Home, 330 on a title; 180 and 80 on an iPad; a hero's height on a Mac), and
then crossfaded to the whole one, which stuttered: a system blur that is
partly transparent stops blurring, so the fade passed through a moment of
no blur. Now it is one blur whose reach and strength follow the first 32
points of scrolling (`BarScroll`), under the finger and back again, on
iPhone, the Duo, iPad and Mac. The glyphs still turn from white to the
page's colour, and the wordmark or title still arrives, where they did.
With the strong blur now over artwork, its view also fades out at the foot:
the filter leaves what it does not blur slightly soft, which drew a line
across the picture where the view stopped. Seen on the Duo simulator; the
iPad and the Mac were built and unit-tested but not looked at.

**Changed 2026-11-22, iPhone and Duo: bare at the top, glass discs on
scroll, no blur.** The user first asked for no blur at all (just the logo,
wordmark and buttons); built, uploaded as 1.6 (14) and rejected on sight,
because the bare bar was unreadable once rows scrolled under it. Of five
ideas they picked this one: at the top of the page the bar is bare and white
on the artwork; as the page moves the wordmark fades out and Search, Refresh
and Back each take a disc of the system's glass, the tab bar's material. A
title's name no longer comes into the bar. The system's own scroll-edge blur
under the clock is switched off on these two pages. The iPad, the Mac, Search
and Live TV keep the blur bar for now.

**To do:**

- Decide whether the iPad and the Mac (and Search / Live TV) follow the
  phone's bare-then-discs bar or keep the blur.
- The clock sits straight on whatever scrolls under it on Home and a title.
- The untinted blur is the backdrop's `variableBlur` filter, which UIKit
  does not publish (looked up by name, with a paler masked blur if it ever
  stops answering); on the Mac it goes on `NSVisualEffectView`'s backdrop
  layer, which AppKit builds only after the first layout. Watch App Review.
- Check dark mode and a real iPhone by eye (iPhone MANUAL.md, "The floating
  top bar"), and the Duo's inside screen held upright on hardware (the
  simulator's hinge was checked closed, half-open and open, sideways).

## Delete from Server (2026-11-26)

**Wanted:** a Delete option in the press-and-hold / context menu that asks
which way: delete the file through Jellyfin, or remove the title through Seerr
(Radarr for a film, Sonarr for a show) along with its request. Seerr's way only
when Seerr really has Radarr/Sonarr set up.

**Today:** "Delete from Server…" on films, shows, seasons and episodes, on
iPhone, iPad, Mac, Apple TV and Linux (`Views/ServerDelete.swift`, Linux
`src/ui.ts`). Jellyfin's way follows the server's `CanDelete` for the item.
Seerr's way needs Manage Requests or Admin, a Radarr/Sonarr server in Seerr for
that kind of title, and Seerr's record of the title on one; it removes the
title there (files too), then its requests and Seerr's record. Whole films and
shows only. Downloaded copies are kept.
The dialog's buttons are "Delete from Jellyfin", "Delete from Seerr" and, when
both are open, "Delete from Both" (Seerr's way first, then Jellyfin's; if Seerr
refuses, nothing is deleted).

**To do:**

- Tried against a real Seerr 3.5.2, Radarr 7 and Sonarr 4 on 2026-11-26
  (`AquariumQA/arr`; `PhoneServerDeleteLiveTests`, then the iPad, Mac and
  Apple TV classes and Linux's `tests/integration/seerr-real.test.ts`). That
  found two faults, both fixed: the title page had no entry at all (only the
  press-and-hold menu), and Seerr's way was hidden unless Seerr's record
  linked the title to Radarr/Sonarr, which Seerr itself does not need (it
  removes by TMDB/TVDB id from its default server). All four Apple
  platforms pass, both from the title page and the press-and-hold menu.
  Linux's Seerr code passes against the real Seerr; the Linux app itself
  (Rust, the window) is still never built or run on the Mac.
- After Seerr's way, Jellyfin keeps listing the title until its next library
  scan; the app only hides it from its own copy of the library.
- Music, collections and playlists are not covered.

## Player

### Auto quality that reacts sooner (1.7, 2026-12-01)

**Wanted:** Auto steps down before the picture stops, climbs back in about
a minute and a half instead of five, only as far as the line has been shown
to carry, and reacts at once to a change of network.

**Today (Apple app, 1.7):**

- `Player/ThroughputEstimator.swift`: what the line carries, from the
  engines' own downloads (`takeLinkReading`: AVPlayer's bytes over transfer
  time, mpv's cache speed while filling).
- `Player/AdaptiveQuality.swift`: early step down while the line carries
  less than the stream needs and the read-ahead has fallen 2 s over at least
  5 s, once it is under 10 s or will be empty within 20 s; also a read-ahead
  stuck under 10 s for 20 s on a line with no room to refill it. Checked
  climb after 75 clean seconds, waits of 2/4/8/10 minutes after a check with
  no room, started over by a step down or a network change. A climb that
  stalls within 90 s is held off for 5, then 10, then 20 minutes (it used to
  be for the whole session), and stalls in the cooldown after the policy's
  own climb count.
- `ThroughputEstimator.climbable`: a climb goes by the low end (35th
  percentile) of the last 90 s of readings, or of the last 15 minutes where
  mpv, which reads only while filling, has few.
- `AquariumTests/Shared/AutoQualitySimulation.swift`: a seeded second-by-second
  model of the line, read-ahead and switches driving the real policy;
  `AutoQualityScenarioTests` runs half an hour each of lines wobbling around
  10 and 14 Mbps, lurching between 2 and 40 Mbps, drifting, and with short
  holes, on AVPlayer's and mpv's read-aheads.
- `Player/PlayerModel+Session.swift`: the mid-stream check
  (`maybeCheckSpeed`, `runSpeedCheck`) and `networkChanged`. Checks follow
  "Test connection speed before playing" on iPhone, iPad and Mac; always on with Auto
  on the Apple TV.
- `Core/SpeedCheck.swift` + `JellyfinClient.measureThroughput`: the test
  download is read as the median of 0.25 s slices after a 0.3 s warm-up, and
  for up to 3 s on a line under 5 Mbps.
- Linux (2026-12-10): the same policy in `src/adaptive.ts` and
  `src/throughput.ts`; mpv's cache speed comes over `player-status` as
  `link_bps` (`player.rs` `link_reading`), the speed check is
  `server.rs` `bitrate_test`/`speed_rate`, and a change of network is
  GNetworkMonitor's `network-changed`. Not ported: the power cap (Linux has
  no per-device quality cap) and the failed hand-over hold (Linux switches by
  reopening, with no hand-over). A rung picked in the player gets the 90 s
  grace; a fresh title doesn't.
- Linux (later on 2026-12-10), from the Apple 2026-12-09/10 changes: a
  move's note is held in the bar (`src/barNote.ts`) until the new stream's
  picture moves, for at least 3 s (a cut, so it goes up at once rather than
  3 s before a swap); a drain step is sized by how fast the read-ahead
  fell; no check for 75 s after a climb. The two-player hand-over and the
  "already playing" drop don't apply to a cut-over.

**To do:**

- Hardware checks in `AquariumUITests/iPhone/MANUAL.md` ("Auto quality on a
  changing line") and the TV manual.
- If early step-downs still show a pause, consider a warm standby stream one
  rung down (two encodes on the server).

### Sound drifts out of step after a subtitle change (reported 2026-11-29)

**Wanted:** when subtitles are turned on or switched mid-title, the picture and
the sound stay in step. On the iPad (maybe elsewhere too), adding subtitles and
then switching between tracks left the audio's timing off from the picture.

**Today:** choosing a subtitle the player can't show on its own reopens the
server's stream at the same spot (`PlayerModel+Tracks.swift`, `StartMeta.forTracks`),
and with HLS subtitles on an H.264 stream it asks Jellyfin for TS segments
instead of fMP4 (`JellyfinClient.subtitleTimedSegments`) to stop cues landing
10 s late. Either of those (a new encode starting off a keyframe, or the switch
of segment type) could shift the sound against the picture; not yet looked at.

**To do:**

- Reproduce on the iPad sim against the QA server (the forced-subs test item
  and a long title), noting the engine (AVFoundation or mpv), whether the title
  was streamed or downloaded, direct play or transcode, and which track change
  set it off.
- Measure the offset with the click-track rig in `AquariumQA/av-sync`.
- Fix, and add a test that would have caught it; check iPhone, Mac and Apple TV
  as well.

### Subtitles on and off: the menu and the picture disagree (reported 2026-11-29)

**Wanted:** whatever the subtitle menu ticks is what is on the screen, and Off
always takes the subtitle away, on every mix of transcoding, audio track and
subtitle kind. Reported on the iPad: subtitles turned off, the menu still said
on, and none were showing.

**Sweep on the iPad Pro 13 sim, QA server, 2026-11-29** (cues every 10 s, so
each step was checked against a line that should or shouldn't be there):

| Title, route | On | Switch | Audio change | Quality change | Off |
|---|---|---|---|---|---|
| Big Buck Bunny, download, sidecar SRTs drawn by the app | ok | ok | — | — | ok |
| Big Buck Bunny, stream at 5 Mbps (AVFoundation, subtitles in the manifest) | ok | — | — | — | ok |
| Sherlock episode, remux (AVFoundation, SRT in the manifest) | ok | — | — | ok, kept on | ok |
| Spring, transcode, embedded ASS (moves to mpv) | ok | — | ok, kept on | — | ok |
| Spring, transcode, opened with nothing chosen | **failed** | | | | **failed** |

**Found and fixed:** asked for no subtitle, the app leaves the choice to
Jellyfin, which uses the account's subtitle mode or the track it remembers was
last picked for that title ("Remember subtitle selections"). On a transcode
an ASS track then comes burnt into the picture. The app never read that back:
the menu said Off over a visible subtitle, and Off did nothing because it was
"already off". The player now reads the stream's address
(`PlaybackSource.burnedInSubtitle`) and takes the server's burn-in as the
choice, so the menu ticks it and Off reopens the stream without it. Checked on
the sim; `PlaybackSourceSubtitleTests`.

**Stress runs, 2026-11-29** (a scripted XCUITest driver on the iPad Pro 13
sim, each check reading the menu's tick, the words on the screen by OCR at a
cue, and the server's ffmpeg command): fixed sequences of fast on/off,
subtitle-to-subtitle, audio and quality changes on Spring and Big Buck Bunny
(29 checks, all pass after the fixes below), then randomised runs of six
changes 0.1–0.5 s apart. Found and fixed:

- **Crash.** Changing subtitles and the sound track back to back swaps the
  engine (mpv ↔ AVPlayer) each time; the Picture in Picture controller made
  on mpv's sample layer was dropped without being let go, and AVKit's own
  notification about that layer crashed the app
  (`avkit_sampleBufferDisplayLayerPlayerController`). The old controller is
  now emptied before another replaces it (`PictureInPicture.retire`).
- **Menu ticks nothing over a showing subtitle.** Picked on and off quickly on
  mpv, the same subtitle file could be added twice; the menu matched the first
  copy while mpv showed the second. The copy on screen is now the one matched
  (`PlayerModel.addedSubtitle`).

**Also seen, not changed:** on AVFoundation a subtitle turned on while paused
shows only once playback moves (at once on mpv). The server remembers the last
sound track picked for a title (the account's "Remember audio selections") and
the app follows it on the next play.

**To do:**

- The exact report (menu on, nothing showing) was not reproduced on the sim.
  Try the user's own server and account, whose subtitle mode and remembered
  picks may differ, and a title AVFoundation plays as the original file.
- iPhone, Mac and Apple TV share this code but were not driven by hand.

## Reported on the iPad, 2026-11-29

### Music player leaves a blur behind when it collapses

**Wanted:** collapsing the full music player into the bar at the bottom
leaves nothing behind. **Today:** reproduced on the iPad Air 11 sim
(2026-11-29, light mode, sidebar put away): after Now Playing's cover slides
away, a dark, see-through gradient lies over the bottom third of the page and
the music bar for 0.4–0.8 s, then goes at once. The text under it stays sharp,
so it is a dark layer, not a blur; its colour is Now Playing's own near-black
(#0E0E14) at about half strength. Ruled out: iOS 26's bottom scroll-edge blur
(hidden, no change), `preferredColorScheme(.dark)` on the cover (scoped to the
view instead, no change). Taking the cover's `presentationBackground` away
shortened it to about 0.4 s but did not remove it. **To do:** find the layer
(view debugger on the dismissal), fix, add a check.

### Leaving the app and coming back blurs the hero and posters away

Hero: **fixed 2026-11-29.** Coming back to the app after a minute or more drew
a new set of hero titles, each arriving as a blur. The return now brings the
shelves up to date and keeps the hero's set (`HomeView.reload(keepHero:)`);
Refresh and a new launch still draw again. `PadHomeTests.testComingBackToTheAppKeepsTheHero`.
Posters: not seen on the sim. **To do:** watch for it on the device.


### The sidebar should start collapsed

**Done 2026-11-29.** The iPad starts with the sidebar put away
(`RootView.sidebarVisibility`); the toggle in the page's bar brings it out, and
a window that passes through phone width comes back with the sidebar as the
person last left it. The Mac is unchanged. `PadSidebarTests.testSidebarStartsCollapsed`;
the iPad UI helper `launchHome` brings it out for the other tests.

### Bringing the sidebar out changes the hero

**Fixed 2026-11-29.** The music bar's modifier (`withShellMusic`) was two
different views for "sidebar out" and "sidebar away", so each toggle built the
whole page column again and Home came back with a new hero draw. It is one
view now. The hero also holds its page through the width change
(`HeroCarousel`). Checked on the iPad Air 11 sim: 10 toggles on the third page,
same title every time. `PadHomeTests.testTheSidebarLeavesTheHeroAlone`.

### Changing subtitles, sound and quality at once (reported 2026-11-29, every iOS device)

**Wanted:** subtitle, sound track and quality changes made in quick succession
all land, in the order made, with the menus showing what is playing.

**Today (fixed 2026-11-29):** each of these can mean a new stream, and they ran
side by side: the second was put on the stream the first was replacing, its
choice was lost when the new stream opened, or the menu disagreed with the
picture. They now run one at a time (`PlayerModel+ChangeQueue`): a change waits
until the stream before it has opened and its tracks are on, then decides what
to do — so a pick already made by the change before it does nothing. Menus,
the leave-the-download prompt, Siri, the Mac menus and Auto's own quality
steps all go through it; the player's own choices while a stream opens do not.
A failed stream holds nothing up. `PlayerChangeQueueTests`; stress runs fire
three to five changes in the same instant through the debug hooks.

Also found by the runs and fixed: on AVFoundation, a reading of the tracks that
began before a subtitle switch could finish after it and report the old track
as still on, so turning subtitles off right after a sound-track change left
the menu on English over a picture with none (the reported "says on, isn't").
A reading overtaken by a switch is now dropped (`AVEngine.trackSwitches`).

### Subtitles very late on Apple's player, and upset by other changes (reported 2026-11-29, iOS at least)

**Wanted:** a subtitle line is on screen when it is spoken, and a subtitle
stays right while the quality or the sound track changes around it.

**Cause, measured on the QA server:** on AVPlayer a subtitle was a track of
the server's HLS stream. Jellyfin maps the WebVTT it serves beside the stream
ten seconds on (`X-TIMESTAMP-MAP=MPEGTS:900000`), which only MPEG-TS segments
match (they start at 10 s); its fMP4 segments start at 0, so every line came
up 10 s late. The app asked for TS only where TS can carry the stream (H.264
picture with AAC, AC-3 or MP3 sound), so every HEVC title, and any other
sound, was late. And every pick of a subtitle was a new stream, which is what
a quality or sound change made beside it tripped over.

**Today (fixed 2026-11-29):** on Apple's player a text subtitle of the
server's is fetched as a file (the server hands any text track over as
SubRip, embedded ones too) and its lines are drawn by the app off the
player's clock (`PlayerModel+DrawnSubtitles`, `SubtitleFileOverlay`, the
view that already drew a download's subtitle files). The stream is asked for
with no subtitle in it. So lines are on time whatever the segments are,
picking or changing a subtitle reopens nothing, and a quality or sound change
reopens a stream the subtitle is no part of. Not drawn by the app: picture
subtitles and ASS (painted in by the server, or mpv), a track inside a file
played as it is (the player's own, timed off the file), live channels, and
anything while the sound is on an AirPlay route, where the subtitle goes back
into the stream so it reaches the television. A file the server won't hand
over (closed captions) falls back to the stream as well.

**Not done / to check on a device:**

- A subtitle the app draws does not follow the picture into Picture in
  Picture (the window shows the player's layer only).
- Over AirPlay the subtitle is still the stream's own track, so the 10 s
  delay remains there for streams that can't use TS segments.
- "Sound drifts out of step after a subtitle change" above: a text subtitle
  no longer reopens the stream or changes its segment type, which were the
  two suspects; not measured.

### Download → stream starts again from the beginning (reported 2026-11-29)

**Today:** not reproduced on the sim against the QA server: from a download of
QA Show S01E01 at 1:28, 5 Mbps, Direct, back to the download and Auto all kept
the position, and so did the server's saved position. Where it can still
happen is a stream asked to start part-way that doesn't (a seek a slow server
drops). Guarded 2026-11-29: a stream opened part-way that comes up more than
8 s short of where it was asked to start is moved there, once, just after its
first frame (`PlayerModel.holdStartingPoint`). **To do:** confirm on the
device; if it still happens, note the title, its route (direct, remux,
transcode) and the engine.

### Release year on every kind of item (asked 2026-12-02)

**Wanted:** the year a thing came out on the item page and the player's Info
card, whatever it is: film, show, season, episode, album, song, audiobook,
music video.

**Today:** every place that shows a year reads `BaseItem.releaseYear` — the
production year, or the year of the premiere date where the server has none
(common for episodes, seasons and songs). The Info card no longer leaves an
episode's year off. Tested in `AquariumTests/Shared/ReleaseYearTests.swift`.

The Linux app does the same through `api.releaseYear` (`Linux/src/api.ts`), tested in `api-media`, `views-item` and `main-panels`. **To do:** nothing known.

### Downloading again while a download runs (asked 2026-12-05)

**Wanted:** going back to Download on something already downloading — forgotten,
or wanted at another quality — offers a red Stop Downloading along with the
qualities, and a warning that choosing one stops the current download and
downloads it again. Seasons and whole series too.

**Today:** on the Apple app, a film or episode's page and its poster menu, each
season in a show's menu, Whole Series and a season's own page all show, while
anything of them is on its way: Stop Downloading (red, first, so a long list of
qualities never hides it), the warning (counting the episodes for a season or
series), then the qualities with sizes that count what starts over. A quality
stops what was coming down, deletes its part and queues it again at the new
rung (`DownloadManager.restart`); episodes not asked for yet are queued, ones
already here are left. Music has one quality, so a song, book, album or playlist
on its way gets Stop Downloading only. Tested in `DownloadRedoTests`,
`DownloadSizeTests`, and iPhone UI tests in `PhoneDownloadQueueTests` and
`PhoneOnDeviceMusicTests`.

The Linux app does the same (`redownload`, `stopDownloads` in
`Linux/src/playback.ts`, `startOverChoices` in `Linux/src/views/item.ts`): it
waits for the backend to end a cancelled transfer before starting it again.
Tested in `playback-downloads`, `views-item`, `views-item-series` and
`views-musicDownloads`.

**To do:** iPad and Mac menus are checked by hand (their MANUAL.md, "Downloading
again"): their suites have no slow line to hold a download in flight. A
playlist's Stop needs its songs known, which they are once its page has been
opened. Linux has no Stop for a playlist (its downloads aren't tracked by
playlist).
## Server dashboard (administrators)

### A native Jellyfin admin dashboard, in five phases (started 2026-12-05)

**Wanted:** someone who runs the server can look after it from the app,
without the web dashboard: see how it is doing and who is watching, then
act on it, then manage users, libraries and settings. It lives at the foot
of Settings › Account and only an administrator sees it. iPhone, iPad and
Mac get every phase; the Apple TV gets phases 1 and 2; the Watch and the
Linux app get none for now.

1. **Overview, Active Sessions, Activity, Logs** (read-only).
2. **Acting on the server:** stop or message a session, scheduled tasks
   (run, stop, see progress), library scans, restart and shut down,
   devices (rename, remove).
3. **Users:** list, create, delete, password, policy (administrator,
   libraries, playback and download rights, parental limits).
4. **Libraries, plugins, API keys, backups.**
5. **Server configuration** (general, playback/transcoding, networking).

**Today (phase 1 built, 2026-12-05):** whether the signed-in account is an
administrator comes from `/Users/Me` (`Policy.IsAdministrator`), kept per
account and asked again at sign-in, on an account switch and when the app
comes back to the foreground. A 401 or 403 from any admin call drops the
flag, closes the dashboard with a plain message and stops asking. Pages:
Overview (`/System/Info`, `/System/Info/Storage`: version, paths, disks
and free space), Active Sessions (`/Sessions?activeWithinSeconds=960`,
refreshed every 5 s: who, device, what's playing, where, and Direct Play,
Direct Stream or Transcoding with the server's reasons, codecs and
hardware encoder), Activity (`/System/ActivityLog/Entries`, 50 at a time,
with severity), Logs (`/System/Logs`, then `/System/Logs/Log?name=`: the
last 50,000 lines, filterable, opening at the newest, with Share and Save of
the whole file on iPhone, iPad and Mac). On the Mac each page opens in a
window of its own. Files: `Core/JellyfinClient+Admin.swift`,
`Core/AdminModels.swift`, `Views/Admin/` (`AdminPages.swift` for
iPhone/iPad/Mac, `AdminTVPages.swift` for the Apple TV, `AdminState.swift`),
the `SettingsRoute.admin`/`.adminLog` routes. Tested in
`AquariumTests/Shared/AdminDashboardTests.swift` and the
`*AdminDashboardTests` UI tests (QA server account `suite-admin`).

**Today (phase 2 built, 2026-12-05):** the everyday actions, on iPhone,
iPad, Mac and Apple TV.

- *Active Sessions:* a session that takes commands (one holding a live
  connection to the server) gets Message, Pause/Resume and Stop; Stop asks
  first. On the TV the row opens a menu of the same.
- *Scheduled Tasks:* tasks by category with their state, last run and
  result, and a bar while one runs (refreshed every second then); run and
  stop. On iPhone, iPad and Mac a task's page edits its triggers (daily,
  weekly, interval, at startup, each with an optional time limit); on the
  TV a press runs or stops a task.
- *Overview:* Scan All Libraries, with the scan task's progress; Restart and
  Shut Down, each asking first and naming the server. After a restart the
  app waits for the server to go and come back (up to three minutes)
  without falling into the offline screen, then says it's back; after a
  shut down the offline screen and strip say plainly that it was shut down.
- *Devices:* every device, newest first, with its last user, app and when
  it was last seen, searchable, 100 at a time; rename (a name of your own,
  or back to its own) and delete, which asks first; this device is marked
  and can't be deleted. The TV lists the 200 most recent, read-only.

Files: `Core/JellyfinClient+AdminActions.swift`, `Core/AdminActionModels.swift`,
`Views/Admin/AdminActionPages.swift` (iPhone/iPad/Mac), additions to
`AdminTVPages.swift`, `AdminPages.swift`, the `SettingsRoute.adminTask`
route, and `JellyfinClient.serverPower`. Tested in
`AquariumTests/Shared/AdminActionsTests.swift` (requests and bodies, the
trigger model, restart and shut down against a stub transport) and the
`*AdminActionsTests` UI tests, which act only on their own stand-in session
and device (`AquariumUITests/Shared/AdminTarget.swift`). Restart and shut
down are never confirmed against the shared QA server; MANUAL.md has that
check.

**Today (phase 3 built, 2026-12-05):** Users, on iPhone, iPad and Mac (not
the Apple TV).

- *Users:* everyone with their picture, Administrator / Disabled / Hidden
  marks, "You" on this account, and when they were last active. Add User:
  a name, an optional password, and all libraries or chosen ones.
- *A user's page* has four parts, grouped as the web dashboard groups them,
  each with its own Save: **Profile** (name; administrator, disabled, hidden
  from the sign-in screen; playback, conversion, remote control, downloads,
  deletion, Live TV and management permissions; SyncPlay; remote access and
  its bitrate limit; sign-in attempts; sessions at once), **Access** (all
  libraries or chosen ones; all devices or chosen ones; channels when the
  server has any), **Parental Control** (highest rating, blocked unrated
  kinds, allowed and blocked tags, the times they may watch) and
  **Password** (set a new one in secure fields, or take it away, which asks
  first). Passwords go only into the request body.
- *Delete User* asks for the user's name to be typed.
- *Guards:* an administrator can't delete, disable or take Administrator
  away from their own account here, or from the last enabled administrator;
  an administrator can't be disabled (turn Administrator off and save
  first), since the server answers that with a 403. A save sends the whole
  policy the server sent with only the changed fields altered, so fields this
  app doesn't model are kept. Saving your own policy reads the
  administrator flag again; renaming yourself renames the saved account.

Files: `Core/AdminUserModels.swift` (a JSON value type for the round trip,
users, policy, guards, bodies), `Core/JellyfinClient+AdminUsers.swift`,
`Views/Admin/AdminUserPages.swift`, the `SettingsRoute.adminUser` /
`.adminUserPart` routes. Tested in `AquariumTests/Shared/AdminUsersTests.swift`
and the `*AdminUsersTests` UI tests on iPhone, iPad and Mac, which act only
on a throwaway user they make (`AquariumUITests/Shared/AdminTestUser.swift`).

**Today (phase 4 built, 2026-12-05):** Libraries, Plugins, API Keys and
Backups, on iPhone, iPad and Mac (not the Apple TV).

- *Libraries:* each with its kind, folders and what it holds ("9 films").
  Add Library: a kind, a name, folders, and the common options (metadata
  language and country, real-time monitoring, chapter and trickplay
  images); the whole options object is built from the server's own defaults
  for that kind, as the web dashboard does. A library's page renames it,
  adds and removes folders, scans it or fetches all its metadata again
  (asks first), and removes it once its name is typed (the files stay).
  Folders are chosen in the server's own folder browser (its drives, then
  folders, or a typed path the server checks), never this device's files.
- *A library's options:* enabled, real-time monitoring, metadata language
  and country, automatic refresh, chapter and trickplay images (and whether
  during scans), subtitle download languages, internet metadata, and the
  metadata and image fetchers for each kind of item (on or off, in order).
  A save sends back the whole options object the server sent with only the
  changes made.
- *Plugins:* installed ones with version and state (active, disabled,
  restart needed, not working), updates from the catalog, enable/disable,
  uninstall (asks first; not for the server's own). The catalog, searched
  and grouped, with each plugin's repository and a warning that plugins run
  on the server with full access; install asks first. Repositories: add
  (address checked) and remove. A plugin's own settings open in the web
  dashboard in the browser. When a change waits for a restart, the pages
  say so and offer phase 2's Restart.
- *API Keys:* app name and creation date; New Key (an app name); a key is
  masked to its last four until revealed (a new one is shown once), Copy
  puts it on the clipboard (on iPhone and iPad for this device only, for two
  minutes), Revoke asks first. Keys are never written to the request log.
- *Backups:* date, server version and contents; Create Backup with the
  server's content choices (the database always). No restore: the footer
  says restoring is done from the web dashboard.

Files: `Core/AdminServerModels.swift`, `Core/JellyfinClient+AdminServer.swift`,
`Views/Admin/AdminLibraryPages.swift`, `Views/Admin/AdminPluginPages.swift`,
the `SettingsRoute.adminLibrary` / `.adminLibraryOptions` / `.adminPlugin` /
`.adminCatalog` / `.adminPackage` / `.adminRepositories` routes, and
`JellyfinClient.loggablePath`. Tested in
`AquariumTests/Shared/AdminServerTests.swift` and the `*AdminServerTests` UI
tests on iPhone, iPad and Mac, which act only on a throwaway library and key
they make (`AquariumUITests/Shared/AdminTestItems.swift`); plugin install and
uninstall are stubbed, with the real check in MANUAL.md.

**Today (phase 5 built, 2026-12-05):** server configuration, on iPhone, iPad
and Mac (not the Apple TV). Every dashboard phase is now built.

- *General:* server name, display language, metadata language and country,
  cache, metadata and transcode paths (from the server's folder browser,
  checked by the server before saving), library scan and image parallelism,
  Quick Connect, and the other General toggles the web has.
- *Playback:* hardware acceleration and its device, per-codec decoding,
  hardware encoding, tone mapping and its parameters, threads, transcode
  path, preset, CRF, audio boost, throttling, segment deletion, subtitle
  extraction, resume percentages and duration, remote streaming bitrate
  limit, trickplay; rarely touched values under Show Advanced.
- *Networking:* HTTP/HTTPS ports (local and public), HTTPS and certificate
  path, base URL, bind addresses, LAN networks, known proxies, remote access
  and IP filter, IPv4/IPv6, auto discovery. Save shows exactly what will
  change and asks first, warning when Aquarium's own address would stop
  working ("will" or "may"); a change bound at start-up says the server needs
  a restart and offers phase 2's Restart.
- *Branding:* sign-in message, custom CSS (monospaced, with a note that only
  the web client uses it), splash screen on/off.
- *Live TV setup:* tuners (add M3U or HDHomeRun with address, name, streams
  at once and options, or from Find Tuners; remove, asking first), XMLTV
  guides (a server path or URL, read by the server before adding; remove),
  Refresh Guide Data (runs the RefreshGuide task), recording paths and
  padding, and a link to the web dashboard's Live TV page.

Every page loads the object, lists each change in a sentence (a password
only as None/Set), validates before sending (ports 1–65535 and different,
addresses, CIDR networks, hosts, base URL, HTTPS needs a certificate,
resume minimum below maximum, number ranges), and saves by fetching the
object again and changing only the edited fields on it, so fields the app
doesn't show (the plugin catalog, published server URIs, anything newer)
and changes made elsewhere meanwhile are kept. Files:
`Core/AdminConfigModels.swift` (objects, field catalogue, diff, merge,
validation, cut-off warnings, tuner and guide models),
`Core/JellyfinClient+AdminConfig.swift`, `Views/Admin/AdminConfigPages.swift`.
Tested in `AquariumTests/Shared/AdminConfigTests.swift` (stub transport) and
the `*AdminConfigTests` UI tests on iPhone, iPad and Mac, which only read the
QA server's configuration and change only the branding sign-in message.

**Not in the app, on purpose (done in the web dashboard):**

- *Backup restore*: replacing the server's database from a phone is too easy
  to get badly wrong; backups are listed and created only.
- *Plugin settings pages*: each plugin draws its own web page; Open in Web
  Dashboard goes there.
- *The first-run wizard*: a new server is set up in its web page.
- *Schedules Direct*: a paid account, a two-step sign-in and a lineup
  choice that can't be checked here; the Live TV page says so and links to
  the web.
- *Channel mapping* (guide channels to tuner channels): left to the web
  dashboard, linked from Live TV.
- *Published server URIs, splash image upload*, and any configuration field
  the pages don't list: kept as they are on every save.

**To do:** nothing planned for the dashboard. What phases 1–5 found about the
API (Jellyfin 12.2.0):

- `/System/Info` and `/Sessions` answer an ordinary user too (Sessions with
  only their own), so they can't tell who is an administrator; the policy
  can. `/System/Info/Storage`, `/System/ActivityLog/Entries`,
  `/System/Logs` and `/System/Logs/Log` answer 403.
- `/Sessions` without `activeWithinSeconds` lists every device that ever
  connected (hundreds of KB on the QA server); the web uses 960.
- `OperatingSystem` / `OperatingSystemDisplayName` are empty on 12.x.
- A remux is reported as `PlayMethod: Transcode` with `IsVideoDirect` and
  `IsAudioDirect` both true; the app calls that Direct Stream.
- Commands to a session without a live connection answer 204 and go
  nowhere; only `SupportsRemoteControl` tells.
- `/Devices` has no paging (11,000 devices on the QA server: 4 MB, ten
  seconds). Deleting a device signs it out.
- The library scan doesn't honour Stop; stopping an idle task answers 500.
- Users (phase 3): `POST /Users/{id}/Policy` takes the whole policy and
  resets anything left out to its default; disabling an administrator is a
  403. `POST /Users?userId=` (rename) also saves the `Configuration` it is
  sent. `POST /Users/Password` without `userId` changes the caller's own
  password. The server lets an administrator delete or demote themselves;
  only the app stops it. `HasPassword` is true for everyone on 12.x.
- Libraries (phase 4) are named, not numbered; a name already taken is not
  refused but quietly suffixed ("Movies2"), and the same folder can be added
  twice, so the app refuses both. `ItemId` goes after a rename until the next
  scan. Library options, like policies, reset anything left out; a library
  made with no options gets internet metadata and fetchers off.
- `POST /Repositories` replaces the whole list and takes any text as an
  address. `POST /Auth/Keys` answers nothing (the new key is found by
  listing), every key's `Id` is 0, and revoking an unknown key is a 204.
  `/Backup/Create` answers the new backup; there is no delete.
- Configuration (phase 5): `POST /System/Configuration[/{key}]` (`encoding`,
  `network`, `branding`, `livetv`) replaces the whole object and resets
  anything left out to its default; the server leaves null fields out when it
  sends, so the app keeps the raw object. `HasPendingRestart` stays false
  after a network change that only takes effect on a restart, so the app
  decides which fields need one. Any signed-in user can read every
  configuration object, the network one's certificate password included.
  The branding object is saved as the named `branding` configuration (the
  web does the same); its file appears on the server's first save. Tuners are
  `POST /LiveTv/TunerHosts` (the web's whole TunerHostInfo) and
  `DELETE ?id=`; XMLTV guides `POST /LiveTv/ListingProviders?validateListings=true`
  built on `/LiveTv/ListingProviders/Default`; there is no guide-refresh
  endpoint, only the RefreshGuide scheduled task. Folders are checked with
  `POST /Environment/ValidatePath`.

## Transcode Not Available (2026-12-21)

### Choices the server won't convert are greyed out, and come back by themselves

**Wanted:** everywhere a transcode can be chosen or set off, and the server
won't convert for the account, the choice stays where it is, greyed out and
unable to be picked, with the words "Transcode Not Available" (exactly those,
capitals included). The original stays usable. A screen that is open changes
when the server starts allowing it, with no relaunch and no sign-out.

**Today (Apple app):** built for iPhone, iPad, Mac and Apple TV.

- *What is known.* `TranscodeRights` (`Aquarium/Aquarium/Core/TranscodeRights.swift`)
  is the account's `/Users/Me` policy: `EnableVideoPlaybackTranscoding`,
  `EnableAudioPlaybackTranscoding`, `EnablePlaybackRemuxing`,
  `EnableContentDownloading`. `TranscodeAccess` in the same file is the one
  observable answer every screen reads, kept per account ("server|user id") and
  saved, so the next launch draws what this one knew. An account nobody could
  ask about reads as allowed, and a failed read leaves the last answer alone.
  It is the account's permission only: a server whose converter is broken
  still reads as able.
- *When it is asked.* With every connection check (launch, sign-in, account
  switch, return to the foreground, back online: `refreshAdministrator` in
  `Core/JellyfinClient+Admin.swift` already reads `/Users/Me`, and hands the
  policy over); when a screen that shows such a choice opens and once a minute
  while it stays open (`watchesTranscodeRights` in
  `Views/TranscodeUnavailable.swift`: Settings, the intro, a title's page, the
  player); every five minutes at the shell, for the cards' Download menus.
  Never more than once in 15 seconds, and askers at the same moment share one
  request. There is no socket: the app only opens Jellyfin's for SyncPlay.
- *What is greyed out.* Streaming quality in Settings and the intro (Auto and
  the rungs), the Mac's two Auto switches, the speed-check switch, Download
  quality and "transcoded downloads at a time", a title's Download and
  play-at-a-quality menus, a card's Download menu, the not-enough-space
  prompt's smaller sizes, the player's Quality card/tab/menu, "Re-encode for
  sync", "Try a smaller stream" on the error card and the slow-stream notice;
  an audio track or subtitle the server would have to make a new stream for;
  lossless-on-cellular (audio conversion). Shared pieces are in
  `Views/TranscodeUnavailable.swift`; identifiers in
  `Aquarium/Shared/TestIDs/TestID+Transcode.swift`.
- *What is kept.* Nothing is written to the person's settings. Settings shows
  what is in force (Direct Play, Original quality) and the saved choice comes
  back when the server allows it (`TranscodeChoice`). The intro used to
  rewrite the settings for good (`Intro.apply`, removed). New downloads are
  queued as Original (`DownloadManager.append`); Siri's Download says so
  (`DownloadIntent.queuedDialog`). The player opens the original, Auto does
  not adapt, and a rung reaching it another way is refused
  (`PlayerModel+Playback.swift`, `+Session.swift`, `+Chrome.swift`).
- *Left alone on purpose.* Live TV (the server converted channels for an
  account with every switch off, so nothing there is greyed out or blocked);
  the watch (it has no quality choice); music downloads and the all-music
  plan (always the original).
- Tests: `TranscodeAccessTests`, `TranscodeRightsTests`, `IntroTests` (unit);
  `PhoneTranscodeUnavailableTests`, `PadTranscodeUnavailableTests`,
  `TVTranscodeUnavailableTests`, `MacTranscodeUnavailableUITests` (UI), which
  take transcoding away and give it back with `TranscodeSwitch`
  (`-AquariumTestNoTranscoding YES`, two Darwin notifications) rather than
  changing a QA account.

Traps worth knowing: a menu inside a menu on iOS gives its rows no
accessibility identifiers (find them by their words); a picker's option is
greyed out with `selectionDisabled`, a menu's with a disabled button; which
switch stops which stream (rungs and burnt-in subtitles: video; another
sound track or a text subtitle: any of the three; lossless on cellular: audio)
was reasoned from Jellyfin's behaviour and checked only against an account
with all three off.

**To do (Apple):** by hand on a real server (each platform's MANUAL.md,
"Transcode Not Available"). Downloads already queued at a converted quality
are not changed when the right goes. An "Original" download of a VP9/AV1 file
is still an encode on the server and is not greyed out.

**Linux, to do later** (nothing built; no Linux code was changed). Read in the
source on 2026-12-21, not run. Paths are under `Linux/`.

Today the Linux app reads the policy in one place, `transcodeRights()` in
`src/views/intro.ts:50` (only `EnableVideoPlaybackTranscoding`, once, while the
intro is up), and the intro's quality screen says in a sentence that the
account can't transcode (`intro.ts:143–155`). Nothing else looks at it.

Where a transcode can be chosen or set off, and what it shows now:

| Place | File and line | Today | Depends on |
|---|---|---|---|
| Settings › Video › Streaming quality (Auto, rungs, Direct) | `src/views/settings.ts:988–1015` | every option can be picked | video |
| Settings › Video › speed check | `src/views/settings.ts:984`, `:1005` | off only when quality isn't Auto | video |
| Settings › Storage › Download quality | `src/views/settings.ts:474–483` | every quality can be picked | video |
| Settings › Storage › one conversion at a time | `src/views/settings.ts:487–493`; also the Downloads page's own control, `src/views/downloads.ts:679–691` | always live | video |
| Intro, Streaming quality (advanced) | `src/views/intro.ts:163–185` | every option can be picked, under the sentence | video |
| Intro, Download quality (advanced) | `src/views/intro.ts:196–209` | every quality can be picked | video |
| Title page, Quality menu | `src/views/item.ts:315–330` | every rung plays (`playItem` with `maxBitrate`) | video |
| Title page, Download menus (film/episode, season, whole series) | `src/views/item.ts:350`, `:586`, `:703`, `:738`, `:814` (`api.downloadQualityChoices`, `src/api.ts:1762`) | every quality can be picked | video |
| Player, Quality card and its pill | `src/main.ts:1452–1513` (`toggleQualityPicker`, `qualityPillText`) | Auto and every rung can be picked | video |
| Player, another soundtrack while a transcode plays | `src/playback.ts:613–645` | restarts the transcode on that track | any of video, audio, remux |
| "A smaller stream" on the playback error card | `src/playback.ts:329–354` (`smallerStream`, `:363`) | offered whenever a smaller rung exists | video |
| No picture: asked again as a transcode, quietly | `src/playback.ts:476–487`; the words in `src/noPicture.ts:37` | automatic | video |
| Where a stream opens (Auto never opens the file) | `src/playback.ts:751–764`, `:882–891` | Auto opens a transcode at the file's size | video |
| Auto stepping down and up | `src/adaptive.ts` (`registerAdaptiveQuality`) | automatic | video |
| Next-episode stream opened early | `src/playback.ts:294–305` | carries the current rung | video |
| The request itself | `src/api.ts:1639–1709` (`EnableTranscoding: true`, `forceTranscode`) | asks whatever it is told | — |
| Starting a download | `src/playback.ts:1411` (`startDownload`), `src/api.ts:1940` (`effectiveDownloadQuality`) | queues the quality given | video |
| Live TV | `src/api.ts:1707–1709` | plays the server's transcode | leave alone, as on Apple |

No transcode was found in the music code (`src/musicApi.ts`,
`src/musicOffline.ts`, `src/audio.ts`: no mention of one), so nothing to grey
out there unless that changes.

What to build:

1. A rights module (say `src/transcodeRights.ts`): the four switches from
   `/Users/Me`, kept per server and user id, unknown reading as allowed, a
   failed read leaving the last answer; a `aquarium-transcode-rights` document
   event when the answer changes, the way `aquarium-connectivity` and
   `aquarium-adaptive-changed` are sent now. Move `intro.ts`'s
   `transcodeRights()` onto it. **S**
2. Asking: at sign-in and account switch, on `aquarium-connectivity` going
   online (`src/api.ts:79`, listeners at `src/main.ts:3856`, `:4207`), when
   the window regains focus, when Settings, a title page, the intro or the
   Quality card opens, and once a minute while one of them is open; no more
   often than every 15 seconds. The Linux app has no Jellyfin socket either
   (none found in `src/`), so it polls as the Apple app does. **S**
3. Effective values without touching what is saved: `isAdaptiveEnabled()`,
   `defaultBitrate()` (`src/playback.ts:2405`, `:2422`) and
   `api.defaultDownloadQuality()` (`src/api.ts:1755`) get "in force" twins
   that return off / Direct / Original without rights; `holdQuality` and
   `saveConfig({download_quality})` are not called while greyed out. `playItem`
   drops `maxBitrate` and the probe; `startDownload` queues Original;
   `adaptive.ts` and the no-picture retry stand down. **M**
4. The words: each `<select>` keeps its options with `disabled` on the
   converting ones and a dim "Transcode Not Available" line under the row;
   each menu (`item.ts`, the Quality card) keeps its rows, disabled
   (`aria-disabled`), under one disabled "Transcode Not Available" row; the
   pill reads Direct. Every one redraws on `aquarium-transcode-rights`. The
   intro's sentence can stay above the greyed-out select. **M**
5. Tests, per `Linux/TESTING.md`: unit (`tests/unit/`, a new
   `transcodeRights.test.ts`: per-account answers, unknown allowed, the gap,
   the event; `playback-prefs` and `playback-downloads` for the in-force
   values and Original downloads; `adaptive` standing down); DOM
   (`views-settings`, `views-intro`, `views-item`, `views-item-series`,
   `main-player`: the words, `disabled` options, and the open page changing
   when `mockJellyfin`'s `/Users/Me` answer changes and the event fires);
   integration (`api-state` or a new file reading `/Users/Me` for
   `fx-notranscode` on the QA server, which has all three switches off;
   read-only, no account changed); a line in the manual checklist for a real
   desktop. **M**

Whole job: **M** (about the size of the Apple work without the four
platforms' layouts). Untested: all of it; the line numbers above are from
reading the files at this commit.

## Equalizer (2026-12-27)

### An equalizer: ten bands to drag, presets, and parametric profiles

**Wanted.** An equalizer under Settings › Audio: parametric (peaks and
shelves, each a frequency, a gain and a Q, with a preamp), with headphone
corrections brought in as text files the way Poweramp takes them on
Android, and a switch to keep it to music. Switched on, there is an
equalizer to move at once, more useful than Apple's list of fixed presets
(Scott, 2026-12-27).

**Today.** iPhone, iPad and Mac (2026-12-27).
- `Core/Equalizer.swift`: profiles, the filter maths (Audio EQ Cookbook
  biquads, as Equalizer APO and AutoEq use), the reader and writer for
  Equalizer APO's text format (AutoEq's ParametricEQ.txt), and the store. Profiles stay on the device.
- Music and audiobooks: `Music/EqualizerTap.swift` runs the filters over
  each song through an audio tap on the player item. Works on files
  (downloads, songs streamed as they are); a song the server converts as HLS
  has no track to tap and plays without it.
- Videos, with Music only off: AVPlayer cannot filter a stream, so
  `EnginePolicy` sends them to mpv, which is given the curve as one
  `firequalizer` filter (the FFmpeg shipped has no shelf filters). Picture
  in Picture, AirPlay and SharePlay are AVPlayer's and play without it.
- `Views/EqualizerSettingsView.swift`: the switch, Music only (on to begin
  with), Import from File, Paste Profile, New Profile, the curve, the
  band sliders and presets, the level, each filter editable, Export,
  Delete. A sheet from the Audio tab on the Mac.
- An advanced setting (Scott, 2026-12-27): on the Audio page in advanced
  mode; in basic mode held off, whatever its own switch says, and greyed in
  the Audio page's Advanced menu. Its own switch and profiles come back with
  advanced mode.
- Text files only (Scott, 2026-12-27): nothing fetched from a website, no
  graphic-EQ files. A correction is imported as a file or pasted text;
  other people's measurements are theirs, and App Review guideline 5.2.2
  wants permission to use them.
- No website is named anywhere in the app (Scott, 2026-12-27): no link, no
  site in the notes or messages. `EqualizerTests.testNoWebsiteIsNamed`.
- Something to move from the moment it is on (Scott, 2026-12-27): the
  switch makes "My Equalizer", ten bands an octave apart (32 Hz to 16 kHz),
  each a slider dragged by its knob (±12 dB, double-tap for zero; anywhere
  else on a band the page scrolls, so passing over moves nothing) under the
  curve, which follows. Presets (Flat, More/Less Bass, More/Less Treble,
  Vocals Forward, Low Volume, Warm, Bright, Spoken Word) lie over the bands;
  on a profile that is not the ten bands a preset is added beside it, never
  over it. Reset to Flat. "Prevent distortion" (on for profiles made here)
  keeps the preamp just low enough for the boosts; off, the preamp is set by
  hand with the warning as before. Every band is still a filter whose
  frequency, width and kind can be changed, and any profile's filters get
  sliders, an imported correction's too. On the Mac the sheet comes up when
  the switch goes on. Deleting the last profile while on leaves fresh bands.

**To do.**
- Hear it on real hardware: `AquariumUITests/iPhone/MANUAL.md`, Equalizer.
- Apple TV: no page (the settings are compiled in and off). A television's
  speakers are not what a headphone correction is for; add a page if wanted.
- Linux: nothing built. mpv is the only player there, so it is the same
  `af` string from the same maths, a settings page, and the profile reader
  in TypeScript. **M**
- Converted (HLS) songs are not equalized. Asking the server for those as a
  progressive file instead would fix it and lose seeking in them.
