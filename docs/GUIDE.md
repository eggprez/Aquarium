# Using Aquarium on iPhone, iPad and Apple TV

Aquarium plays the films, shows, music, audiobooks and Live TV on your own
[Jellyfin](https://jellyfin.org) server. This guide explains how to do things
in the app on **iPhone and iPad** (iOS) and on **Apple TV** (tvOS). Where the
two work differently, look for the 📱 (iPhone and iPad) and 📺 (Apple TV) marks.

You need a Jellyfin server (version 10.9 or later) that you run or have an
account on. Aquarium has no content of its own and no account of its own.

![Aquarium on iPhone](../Aquarium/AppStore/Screenshots-Panorama/iPhone-6.9in/preview.png)

![Aquarium on Apple TV](../Aquarium/AppStore/Screenshots-Panorama/AppleTV/preview.png)

## Contents

1. [Signing in](#1-signing-in)
2. [Getting around](#2-getting-around)
3. [Finding something to watch](#3-finding-something-to-watch)
4. [Watching on iPhone and iPad](#4-watching-on-iphone-and-ipad)
5. [Watching on Apple TV](#5-watching-on-apple-tv)
6. [Live TV and the guide](#6-live-tv-and-the-guide)
7. [Music and audiobooks (iPhone and iPad)](#7-music-and-audiobooks-iphone-and-ipad)
8. [CarPlay (iPhone)](#8-carplay-iphone)
9. [Downloads and offline use (iPhone and iPad)](#9-downloads-and-offline-use-iphone-and-ipad)
10. [Requesting films and shows with Seerr](#10-requesting-films-and-shows-with-seerr)
11. [Watching together](#11-watching-together)
12. [Settings worth knowing about](#12-settings-worth-knowing-about)
13. [App icons (iPhone and iPad)](#13-app-icons-iphone-and-ipad)
14. [Top Shelf (Apple TV)](#14-top-shelf-apple-tv)
15. [Siri, Shortcuts, widgets and Control Center](#15-siri-shortcuts-widgets-and-control-center)
16. [When the server can't be reached](#16-when-the-server-cant-be-reached)

---

## 1. Signing in

### Connect to your server

1. Open Aquarium. Below the **Server address** field, servers found on your
   home network are listed under **On your network**. Tap or select yours.
2. Or type the address you use for Jellyfin in a web browser, for example
   `http://192.168.1.10:8096` or `https://jellyfin.example.com`, and choose
   **Connect**.
3. The server's name appears with an **HTTPS** or **HTTP** label. HTTP means
   the connection isn't encrypted. That's fine at home, but worth fixing if
   your server can be reached from the internet.

If the address only answers over plain HTTP from outside your home, Aquarium
asks first (**No secure connection**). Choose **Connect without encryption**
only if you know the server has no HTTPS.

### Sign in with a password

1. Pick your name under **Who's signing in?**, or type a **Username**.
2. Enter your **Password** and choose **Sign in**.

### Sign in with Quick Connect (no password)

If your server has Quick Connect turned on, you can sign in with a six-digit
code instead of a password:

- 📺 The Apple TV shows the code straight away.
- 📱 On iPhone and iPad, choose **Sign in with a Quick Connect code instead**.

Approve the code on a device that's already signed in: in Aquarium on an
iPhone or iPad, go to **Settings → Account → Quick Connect**, or use the Quick
Connect page in Jellyfin's web app. The screen signs itself in as soon as the
code is approved. Codes expire after a while; choose **Get a new code** if
yours does.

### Approve a code for another device (iPhone and iPad)

1. Go to **Settings → Account**, section **Quick Connect**.
2. Type the **6-digit code** shown on the other device and choose **Approve**.
3. Confirm. Only approve a code you can see on your own device's screen right
   now: whoever holds that device gets full access to your account.

### More than one account

Everyone in the house can be signed in on the same device. Switching needs no
password.

- 📱 **Settings → Account**, section **Accounts**: tap an account to switch to
  it, or choose **Add Account…** to sign in to another user or another server.
  To remove an account that isn't in use, swipe it and choose **Sign Out**.
- 📺 **Settings → Account**, under **Accounts**: select an account and choose
  **Switch to …** or **Sign Out of This Apple TV**, or choose
  **Add Account…**.
- When accounts are already saved, the sign-in screen opens with
  **Who's watching?** so you can pick one.

Downloads stay on the device and are shared between accounts.

### Signing out

**Settings → Account → Sign out**. If your settings sync through iCloud,
signing out on one device signs you out on your other devices too.

---

## 2. Getting around

### 📱 iPhone

The tab bar holds **Home** and three more tabs, then **More**. Which three
depends on your server: **Music** and **Audiobooks** appear when it has those
libraries, then **Library**, **Live TV** and **Downloads**. Everything else
(each library, **Favorites**, **Collections**, **Seerr**, **Settings**) is
under **More**.

**Search** isn't a tab: it's the magnifying-glass button at the top of
**Home**.

To change the tabs, go to **Settings → Appearance → Tab Bar**. **Home** is
always first; drag the others into the order you want. The first three go in
the tab bar and the rest are listed under **More**. **Reset** puts the
original order back.

### 📱 iPad

A sidebar, in groups:

- **Browse**: Home, Search
- **Libraries**: Music, Audiobooks, each library, Collections
- **Live**: Live TV
- **You**: Favorites, Seerr, Downloads

Settings is the gear at the foot of the sidebar. Reorder the sidebar under
**Settings → Appearance → Sidebar**. In a narrow window the iPad uses the
iPhone's tab bar instead.

### 📺 Apple TV

The tabs run across the top: **Home**, **Library**, **Search**, **Seerr**
(only once you connect Seerr), **Live TV** (only if your server has it) and
**Settings**. The Apple TV has no Music, Audiobooks or Downloads.

---

## 3. Finding something to watch

### Home

At the top, a banner rotates through films and shows picked at random from
your libraries, with **Play** (or **Resume**) and **Details**. **Play** on a
show starts its next episode.

Below the banner are rows such as **My Media** (your libraries),
**Continue Watching**, **Next Up**, **Latest in …** (one per library) and
**On Now** (Live TV channels). They follow the order you set for your Home
screen in Jellyfin. 📱 With a music library, Home also shows
**Recently Played** and **New Music**.

Home refreshes whenever you come back to it. There's also a **Refresh**
button: at the top of the screen on iPhone and iPad, and in the banner's
corner on Apple TV.

### Next Up and Continue Watching

- To put a show on Next Up, press and hold it and choose **Add to Next Up**
  (on a season or episode, **Add Show to Next Up**). You can also use the
  **Add to Next Up** button (a symbol) on the show's page. Then choose
  **Add from Last Watched Episode** or **Add from First Episode**. Starting
  from the first episode marks every episode unwatched on the server.
- To take a show off, press and hold it in the **Next Up** row and choose
  **Remove from Next Up**.
- Settings control how long shows stay on Next Up and whether
  **Continue Watching** shows at all. See [Settings](#12-settings-worth-knowing-about).

### Libraries

Open a library from **Library** (📱 iPhone, 📺 Apple TV), from the sidebar
(📱 iPad), or from **My Media** on Home. A library is a grid of posters.

📱 On iPhone and iPad, the buttons above the grid let you:

- **Sort**: Name, Recently Added, Release Date, Rating, Runtime or Random.
- Show only **Unwatched** titles, or only **Favorites**.
- Pick a **Genre**.
- Jump to a letter with the **A–Z** strip down the edge. The strip appears
  when sorting by name in a library of 20 titles or more.
- 📱 iPad only: search inside the library with the **Search …** field.

📺 On Apple TV a library is a plain grid. Use **Search** to find something
by name.

### Collections

Collections (box sets) open as a grid of their films and shows.

- 📱 Find them under **Collections** (in **More** on iPhone, in the sidebar
  on iPad).
- 📺 Find them as a tile after your libraries in the **Library** tab.

Collections also turn up in search results.

### Search

Search finds films, shows, episodes, collections and people. Results appear
as you type.

- 📱 Search also finds artists, albums, songs, playlists and audiobooks when
  your server has them.
- 📺 Type in the field at the top of the **Search** tab.
- **Recent searches** are listed when the field is empty. Use **Clear** to
  forget them.

With [Seerr](#10-requesting-films-and-shows-with-seerr) connected, titles
you don't have yet appear under **Not in Your Library**.

### Favorites

- To favorite a title, use **Favorite** on its page (📱 on iPhone, the star
  button) or **Add to Favorites** in its press-and-hold menu.
- 📱 The **Favorites** screen sorts them into **Everything**, **Films**,
  **Shows** and **Episodes**.
- 📺 The Apple TV has no Favorites screen, but you can still mark favorites.

### A title's page

A title's page shows the artwork, the year, length and rating, the overview,
and a line describing the file itself (for example
`1080p · HEVC · EAC3 · 5.1 · 8.4 GiB`). Below that are the seasons and
episodes, **Cast & Crew** and **More Like This**.

The buttons on the page:

- **Play** or **Resume**.
- **Quality**: start playback at a chosen quality.
- **Version**: choose which file to play, when there's more than one.
- **Favorite**.
- **Mark watched**.
- **Add to Next Up** (shows only).
- **Trailer**, when there is one.
- 📱 **Download**.
- **Delete from Server…**, if your account is allowed to delete.

📱 On iPhone, the less common buttons are in the **More** (…) menu:
**Watch trailer**, **Play at a set quality**, **Mark watched** and so on.

Episodes:

- 📱 Tap an episode to open its page; tap its play symbol to play it. On
  iPad, all episodes are in one list, with a button for each season.
- 📺 Selecting an episode plays it straight away. Press and hold it, then
  choose **Episode Details**, to open its page.

Select a name under **Cast & Crew** to see that person's page: their
biography, and the films and shows in your libraries that credit them.

### The press-and-hold menu

Press and hold any poster or episode for a menu. What's in it depends on the
item:

- **Play** or **Resume**; **Play from Beginning** (on something partly
  watched); **Play Next Episode** (on a show).
- 📱 **Play Next** and **Play Later**: queue a film, an episode or a whole
  season to play next or after what's already queued.
- **Go to Show** and **Go to Season …** (on an episode).
- **Add to Favorites** or **Remove from Favorites**.
- **Mark as Watched** or **Mark as Unwatched** (**Mark All as Watched** on a
  show, season or collection).
- **Add to Next Up** or **Remove from Next Up**.
- 📱 **Download**, **Show Download Progress** or **Delete Download**.
- **Delete from Server…**.

### Deleting from the server

**Delete from Server…** appears only if your Jellyfin account is allowed to
delete, or if Seerr is connected with permission to manage requests. It works
on films, shows, seasons and episodes.

Choose **Delete from Jellyfin**, **Delete from Seerr** or **Delete from Both**:

- **Jellyfin** deletes the file from the server.
- **Seerr** removes the title from Radarr or Sonarr, which deletes its files
  and clears its requests.
- **Both** removes it now and stops it being fetched again.

This can't be undone. Copies you've downloaded to your devices are kept.

---

## 4. Watching on iPhone and iPad

Tap the picture to show or hide the controls. They hide by themselves after a
few seconds while something plays, but never while paused or while a card is
open.

### The controls

- **Top**: the back arrow, the title, **AirPlay**, **Picture in Picture** and
  **More** (…).
- **Middle**: skip back, play/pause and skip forward, 10 seconds at a time.
- **Timeline**: drag to move through the title. Chapters show as ticks, and
  intros and credits are marked. While you drag, a thumbnail shows the time
  and chapter. Tap the time on the right to switch between time remaining and
  total length.
- **Buttons under the timeline**:
  - **Info**: the episode and the full story of the file and the stream.
  - **Audio** and **Subtitles**: choose a track.
  - **Quality**: the button's label shows the current quality.
  - **Up Next**: the next episodes, or what you queued with Play Next.
  - **Fill**: crop a wide film to fill the screen. Tap again to see the
    whole frame.

Tap the picture or the **×** to close a card.

### Gestures

- **Double-tap** the left or right side of the picture to skip back or
  forward. Taps in a row add up.
- **Press and hold** the picture to play at double speed. Let go to return to
  normal.
- **Pinch** out to fill the screen, and in to fit.

### Audio and subtitles

1. Tap **Audio** or **Subtitles**.
2. Pick a track. For subtitles, **Off** turns them off.

Some choices reopen the stream at the same spot. If you change tracks during
an episode, Aquarium remembers your choice for that series, and the next
episode opens the same way.

Set the languages videos start with in **Settings → Audio → Audio language**
and **Settings → Subtitles → Language**. The subtitle options are
**File's choice**, **Never**, **Forced only** (just the signs and foreign
lines) or a language.

### Quality

Tap the quality button to choose:

- **Auto**: plays your downloaded copy if you have one, then the original
  file. It steps down to a smaller stream when the connection struggles, and
  climbs back once it's steady.
- **Downloaded**: your copy on this device, when there is one.
- **Direct (original)**: the file exactly as it is on the server.
- A fixed stream, from **36 Mbps · 4K** down to **2.5 Mbps · 480p**. Choosing
  one keeps playback at that quality.

On Auto, a small **Auto** badge marks the quality playing now.

If the connection can't keep up, a card offers **Try a smaller stream**.

**Settings → Video → Streaming quality** sets where every stream starts.
**Test connection speed before playing** (with Auto) times a short download before a
stream opens away from home, and starts at the quality the connection can
carry. After a step down it checks again once playback is steady, and climbs
back as far as the connection allows, and it checks straight away when you
move between Wi-Fi and mobile data. On Apple TV this is always on with Auto.

Auto also steps down *before* the picture stops when it sees less arriving
than the stream needs, so most changes happen without a pause. On a line
that keeps swinging, it settles on a quality the line's slower moments can
carry rather than chasing the fast ones, and if a climb doesn't hold it
waits a few minutes before trying that quality again.

### More (…): speed, chapters, sleep timer

- **Speed**: 0.5×, 0.75×, Normal, 1.25×, 1.5×, 1.75× or 2×.
- **Chapters**: tap one to jump to it.
- **Sleep timer**: 15, 30, 60 or 90 minutes. A moon with the minutes left
  shows at the top while it runs. Tap the timer again to cancel it.
- **Watch Together**: see [Watching together](#11-watching-together).

### Skip intro, credits and Up Next

When the server has marked an intro or the credits, a **Skip intro** or
**Skip credits** button appears. Near the end of an episode, an **Up next**
card counts down to the next one. Tap **Play now** to start it at once, or
**Not now** to stay. To stop after the one you're watching, choose
**Stop after this episode** at the top of the **Up Next** menu. To stop it
always, turn off **Settings → Video → Autoplay next episode**.

### Picture in Picture, AirPlay and the lock screen

- **Picture in Picture**: tap its button, or go to the Home Screen while a
  video plays. The video keeps playing in a small window.
- **AirPlay**: tap the AirPlay button to send the video to an Apple TV or
  AirPlay TV.
- Sound keeps playing with the screen locked. The lock screen and Control
  Center show what's playing, with play/pause and skip buttons.

### iPhone Duo

On the foldable iPhone Duo, fold the phone halfway and stand it on a table.
The picture plays on the top half. The bottom half holds the controls,
chapters, Up Next and the season's episodes, or the TV guide when you're
watching a channel.

### If something won't play

A **This didn't play** card explains what went wrong. It offers
**Try again**, **Try a smaller stream** or **Close**.

---

## 5. Watching on Apple TV

### Siri Remote

| To… | Do this |
| --- | --- |
| Play or pause | Click the centre of the touch surface, or press Play/Pause |
| Jump back or forward 10 seconds | Click the left or right edge |
| Move through the title | Pause, then swipe sideways. A thumbnail shows where you'll land. Click to jump there, or press Back to cancel. |
| Go back to where you were before a jump | Press Back. The player shows **Menu to go back to …** |
| Skip an intro or credits | Click when **Skip Intro** or **Skip Credits** shows |
| Start the next episode | Click when the **Up Next** card shows; press Back to stop it |
| Open the panel | Swipe down |
| Hide the controls | Swipe up |
| Leave the player | Press Back (it closes the panel or controls first) |

### The panel

Swipe down to open a row of tabs:

- **Info**: the title, the episode, and whether autoplay is on. On a channel,
  what's on now and coming up.
- **Channels**: change channel without leaving the player (Live TV only).
- **Audio** and **Subtitles**: choose a track. **Off** turns subtitles off.
- **Quality**: **Auto**, **Original**, or a fixed stream from 4K / 36 Mbps
  down to 480p / 2.5 Mbps.
- **Speed**: 0.5× to 2×.
- **Sync**: move the sound earlier or later (see below).
- **Watch Together**: SharePlay and SyncPlay.

The Apple TV has no sleep timer (use your TV's own) and no Picture in
Picture.

### Getting sound and picture in step (audio delay)

A TV or soundbar often makes the sound arrive a little late.

1. While something plays, swipe down and open **Sync**.
2. Use **−50**, **−5**, **+5** and **+50** to move the sound in milliseconds.
   **+** makes the sound earlier, **−** later. **Reset** goes back to
   **In step**.

The delay is saved for that frame rate and applied to everything else you
watch at that rate.

To set each frame rate precisely, go to **Settings → Audio**. There's a row
for each rate (**24 fps delay**, **25 fps delay**, **30 fps delay**,
**50 fps delay**, **60 fps delay**). Selecting one plays a looping test clip:
a line sweeps across a ruler, the screen flashes and a beep sounds at 0. If
the beep comes before the flash, press −; if after it, press +.

> ⚠️ The test clip flashes brightly about once a second. Don't play it if you
> or anyone watching is sensitive to flashing light.

**Before you measure**, turn on **Match Frame Rate** in the Apple TV's own
settings (Video and Audio → Match Content), and keep it on while you watch. Turn
off motion clarity or smoothing on the TV. Each delay is only right for the
settings it was measured with.

**Let your iPhone measure it.** While the test clip plays:

1. On the iPhone, open **Settings → Audio → Measure Apple TV sync**.
2. Turn the sound up and hold the phone so the whole TV is in the picture.
3. Choose **Measure** and keep still for about eight seconds.
4. The iPhone tells you what the Sync tab should read. On the Apple TV, swipe
   down on the clip and press + or − until it matches.

If **Match Frame Rate** is on in the Apple TV's own settings (Video and
Audio → Match Content), Aquarium switches your TV to the film's frame rate
before it plays. A 24 fps film then plays at 24 Hz instead of juddering.

### Picture settings

**Settings → Video** on the Apple TV has:

- **Framing**: Fit or Fill.
- **Brightness**, **Contrast**, **Saturation** and **Gamma**.
- **Zoom** and **Aspect ratio**.
- **Reset picture**, to undo all of these.

---

## 6. Live TV and the guide

Live TV appears when your Jellyfin server has a tuner and guide set up, or
when you add your own playlist (see below). It's a **Live TV** tab (📱 it may
be under **More**, 📱 iPad: the **Live** group in the sidebar), and Home has
an **On Now** row.

### The guide

The guide is a grid: channels down the side, times across the top, and a red
line at the current time. It opens at the current time. Scroll sideways to
see further ahead: up to 24 hours, six hours at a time.

- Tap or select any programme, or the channel itself, to watch that channel
  live.
- Press and hold a channel to **Add to Favorites**.

The app doesn't schedule or play recordings.

### Watching a channel

- 📱 **Previous channel** and **Next channel** replace the skip buttons, and
  the **Channels** button lists the whole line-up.
- 📺 Click up on the touch surface for the next channel and down for the
  previous one. The panel has a **Channels** tab.
- Live channels play as the tuner sends them, so they have no Quality or
  Speed choice and can't be scrubbed.

### Your own channel playlist

You can use an M3U playlist and XMLTV guide instead of Jellyfin's own Live TV:

1. Go to **Settings → Live TV → Source** and choose
   **Custom playlist (M3U + XMLTV)**.
2. Enter the **M3U playlist URL**. The **XMLTV guide URL** is optional:
   without it, channels still play but the guide shows no programmes.
3. Optionally, set a **User agent** and set **Auto-refresh**.
4. Use **Refresh channels and guide now** to load it straight away. If
   channel logos don't show, **Check channel artwork** reports what came back.

---

## 7. Music and audiobooks (iPhone and iPad)

The **Music** and **Audiobooks** tabs appear when your server has those
libraries. They aren't on Apple TV.

### Discover

The Music tab has two parts, **Discover** and **Library**, with a search
field above them.

**Discover** shows:

- A greeting with **Shuffle All**.
- **Recently Played**.
- **Your Stations** (built from what you play).
- **Your Top Songs**.
- **New in Your Library**.
- **Favorite Albums** and **Favorite Artists**.
- **Something Different**: a random draw from your shelves.

### Library

**Library** has **Playlists**, **Artists**, **Albums**, **Songs**,
**Genres**, **Favorites** and **Downloaded**, then **Recently Added**. Each
list has a filter field and a **Sort** menu. Sorted by title, long lists get
an A–Z strip.

### Now Playing

A mini player sits above the tabs on every screen. Tap it to open Now
Playing, which has:

- **Shuffle**, previous, play/pause, next, **Repeat** and the volume slider.
- The star, to favorite the song. Tap the artist's name to go to the artist.
- **Lyrics**, when the server has them. Timed lyrics follow along; tap a
  line to jump there.
- **Instant Mix**: queue up songs like the one playing.
- **AirPlay**.
- The **sleep timer**: 15, 30, 45, 60 or 90 minutes.
- **Queue** (**Up Next**): drag songs to reorder them, swipe to remove one,
  or **Clear** the queue.

When the queue runs out, playback carries on with songs like the last one.
To stop that, turn off **Settings → Music → Keep playing when the queue ends**.

### Stations and mixes

Stations are built from the artists and genres you play most, for example
"*Artist* Station" or "*Genre* Mix". There are also two special stations:

- **Rediscover**: favorites you haven't played lately.
- **Deep Cuts**: songs you haven't heard by artists you love.

To start a station from any song, album or artist, press and hold it and
choose **Start Station**.

**Settings → Music** has:

- **Mixes made by**: **Aquarium** (the app's own mix, which adapts as you skip) or
  **Jellyfin Instant Mix**.
- **Station mix**: 20 points to share between seven dials: Same artist,
  Same genre, Same era, Favourites, Most played, Never played and Surprise. Or pick a
  preset: **Balanced**, **Familiar** or **Discovery**.
- **Sound check**: plays quiet and loud tracks at a similar level.
- **Stream lossless on cellular**: off, lossless files are sent as 256 kbps AAC on
  cellular data. Wi-Fi always gets the original.

### Press-and-hold menu (songs, albums, artists, playlists)

The menu offers **Play**, **Shuffle**, **Play Next**, **Play Later**,
**Start Station**, **Go to Album**, **Go to Artist**, **Song Info**,
**Add to Playlist**, **Add to Favorites**, **Download** and
**Download to Apple Watch**.

**Song Info** shows the song's tags, how often you've played it and details
of the file.

### Playlists

- **New playlist**: on **Playlists**, tap **+**. Or choose
  **Add to Playlist → New Playlist…** from any press-and-hold menu.
- **Add to a playlist**: **Add to Playlist** from a press-and-hold menu.
- **Rename or delete**: press and hold the playlist.
- **Edit**: open the playlist, then **…** → **Edit Songs**. Drag to reorder,
  swipe to remove, then choose **Done**.

**Smart Playlists** are built from rules rather than picked by hand. Tap
**New**, then set the rules:

- genres, artists and years;
- when songs were added, and whether they've been played and how often;
- favorites only;
- an order and a limit.

A smart playlist updates each time you open it. It lives in the app's
settings, not on the server. **Save as Playlist on Server** turns it into an
ordinary playlist.

### Audiobooks

The **Audiobooks** tab has **Continue Listening**, **Recently Added**,
**Authors** and **All Books**, and its own search.

A book's page has **Play** or **Resume**, **Start Over** and its
**Chapters**. While a book plays:

- The skip buttons go back 15 seconds and forward 30.
- **Speed** offers 0.75× to 2×.
- **Previous Chapter** and **Next Chapter** buttons appear.

Your place is saved to the server.

---

## 8. CarPlay (iPhone)

With your iPhone connected to CarPlay, Aquarium appears on the car's screen
for **music and audiobooks** (there's no video in CarPlay). You need to be
signed in on the iPhone first.

- **Discover**: **Continue Listening**, **Recently Played**, **Stations**
  (including **Shuffle All**) and **Playlists**.
- **Playlists**: its own tab when the car has room, otherwise a row in
  Library.
- **Library**: **Artists**, **Albums**, **Songs**, **Genres** and
  **Downloaded**.
- **Audiobooks**: **Continue Listening** and **All Audiobooks**.

The Now Playing screen adds **Shuffle** and **Repeat** (a speed button for
audiobooks), a star for favorites, a **Sleep Timer**, **Instant Mix** and
**Up Next**. With no connection, CarPlay plays what you've downloaded.

---

## 9. Downloads and offline use (iPhone and iPad)

The Apple TV doesn't keep downloads.

### Downloading films and shows

1. On a title's page, tap **Download**.
2. Choose a quality. **Original quality** keeps the file exactly as it is.
   The other choices (4K down to 480p) are converted by the server to a
   smaller size. Each option shows about how much space it needs.
3. On a show, choose **Whole Series** or a single season. On a season's page,
   choose **This Season**.

You can also download a single film or episode from its press-and-hold menu.

Aquarium checks the space first. If there isn't room, it offers a smaller
quality or **Download anyway**. Downloads include their text subtitles and
the skip-intro and credits markers.

### The Downloads screen

Open **Downloads** (📱 a tab or under **More** on iPhone; in the sidebar on
iPad). It shows:

- What's on the device and how much space is free, with **Pause** and
  **Resume**.
- **Downloading**, with progress and **Cancel**.
- **Up next**, the queue, with **Remove** and **Clear the queue**.
- **Failed**, with **Retry** or **Retry all**.
- Your downloaded **Shows** and **Movies**, plus **Music** and
  **Audiobooks**.

Press and hold a downloaded title to play it, mark it watched or delete it.
A downloaded show opens its own page with **Play next**, **Shuffle** and
**Delete** choices: a season, the watched episodes, or the whole show. To
clear space in bulk, use **Manage downloads**, which offers
**Delete watched** and **Delete all downloads**.

### Downloads in the background

Downloads keep going while you use other apps or lock the phone. If you
swipe Aquarium away in the app switcher, iOS stops the transfers. They pick
up again the next time you open the app.

**Settings → Downloads** has two options:

- **Downloads at once**: how many transfers run at once.
- **Only download on Wi-Fi**.

### Playing downloads and offline progress

A downloaded title always plays from the device, even when you're online. If
you change to an audio or subtitle track that isn't in the download, Aquarium
offers to **Stream** instead.

What you watch offline is remembered and sent to your server once it can be
reached again. This happens by itself, or you can tap **Sync** on the
Downloads screen.

### Music and audiobooks offline

Press and hold a song, album, playlist or audiobook and choose **Download**.
Downloaded music lives in **Music → Library → Downloaded** and on the
Downloads screen. With no connection, the Music tab switches to what's on
the device, including stations built from your downloads.

---

## 10. Requesting films and shows with Seerr

If someone in your house runs [Seerr](https://docs.seerr.dev) for your
Jellyfin server, you can ask for films and shows you don't have yet.

### Connect

1. Go to **Settings → Account → Connect to Seerr…** (the same on iPhone,
   iPad and Apple TV).
2. Enter the Seerr address and choose **Connect**.

Aquarium signs in with the Jellyfin account you're already using, so there's
no password to type.

A **Seerr** tab then appears: under **More** on iPhone, in the sidebar on
iPad, and in the top tabs on Apple TV. It lists **Your Requests**, then
**Trending**, **Popular** and **Upcoming** films and shows.

### Make a request

Titles you can request turn up in several places:

- **Search**, under **Not in Your Library**.
- A title's page, under **Like This, Not in Your Library**.
- A show with missing seasons shows a banner (for example
  "1 more season exists"); choose **Request…**.
- A collection's **Missing From This Collection**.
- A person's page.

Open one and choose **Request**. For a show, choose
**Request All Seasons**, or tick the seasons you want if the server allows
that. **Ask for the 4K version** appears when your account can request 4K.

A request's status shows as **Waiting for approval**, **On its way**,
**In your library** or **Declined**. To cancel a request that's still
waiting, open its title and choose **Cancel Request**.

To disconnect, go to **Settings → Account → Disconnect from Seerr**. Your
requests stay on the server.

---

## 11. Watching together

### SyncPlay: with people on your Jellyfin server

SyncPlay is Jellyfin's own way of watching together. Everyone pauses, plays
and jumps together, with no call needed, and it works with people using
Jellyfin in a web browser.

1. Start playing something.
2. 📱 Open **More** (…) → **Watch Together with SyncPlay**.
   📺 Swipe down → **Watch Together** → **Watch Together with SyncPlay**.
3. Choose **Join** for a group that's already going, or
   **Start a New Group**.

Whatever anyone in the group plays next becomes what the group watches.
Speed stays at normal while you're in a group. To leave, choose
**Leave SyncPlay**.

You can also join a group with nothing playing:

- 📱 **Settings → SyncPlay**.
- 📺 **Settings → Account → SyncPlay…**.

Your server's administrator has to allow SyncPlay for your account.

### SharePlay: over FaceTime

1. While on a FaceTime call (📺 on the Apple TV, start the call there or move
   it over from your iPhone), play something.
2. Choose **Watch Together with SharePlay**.

Everyone on the call opens the same title from their own server account. If
someone already has a saved spot in it, you're asked
**Start from whose progress?**: pick a person or **From the Beginning**.
Pauses and jumps are shared. To end it, choose **Leave SharePlay** or
**End SharePlay for Everyone**.

### Good to know

- You can use SyncPlay or SharePlay, not both at once.
- Neither works with Live TV.
- A downloaded title switches to the server's stream when you start watching
  together.

---

## 12. Settings worth knowing about

📱 On iPhone and iPad, Settings is a list of pages. 📺 On Apple TV, each
setting's explanation shows beside it when you select it.

### Settings on all devices

| Setting | Where | What it does |
| --- | --- | --- |
| Streaming quality | Video | The quality every stream starts at. |
| Resume where I left off | Video | Opens something you've started at the point you stopped. |
| Autoplay next episode | Video | Lets the Up Next card start the next episode by itself. |
| Audio language | Audio (📺 Video) | The spoken language videos open with. |
| Subtitles language | Video | **File's choice**, **Never**, **Forced only** or a language. |
| Hide movies in Continue Watching | 📱 Appearance · 📺 General | Leaves part-watched movies off the row. You can still resume. |
| Hide TV shows in Continue Watching | 📱 Appearance · 📺 General | Leaves part-watched episodes off the row; Next Up still has your shows. Both on, the row is gone. |
| Keep shows on Next Up for | 📱 Appearance · 📺 General | How long a show stays on Next Up after you last watched it: from a week to **Forever**. |
| Show part-watched episodes | 📱 Appearance · 📺 General | Lets Next Up offer an episode you're partway through. |
| Show rewatches | 📱 Appearance · 📺 General | Keeps a show you're watching again on Next Up. |
| Save library on this device | Library copy | Saves your library's details and posters on the device, so pages open straight away. |
| Sync settings with iCloud | General | Your server, sign-in and settings follow you to your other Apple devices. |

### iPhone and iPad only

| Setting | Where | What it does |
| --- | --- | --- |
| Test connection speed before playing | Video | Away from home, starts streams at the quality your connection can carry. |
| Theme | Appearance | **Match system**, **Light** or **Dark**. The player is always dark. |
| App Icon | Appearance | See [App icons](#13-app-icons-iphone-and-ipad). |
| Tab Bar / Sidebar | Appearance | Choose and order your tabs. |
| Music settings | Music | Stations, mixes, sound check and lossless on cellular. |
| Download settings | Downloads | Downloads at once and Wi-Fi only. |
| Download audio language | Downloads | The soundtrack a download is made with: **Same as playback**, **File's choice** or a language. A transcoded download holds one soundtrack, so choose before downloading. |
| Save Diagnostic Log | About | Saves what the app has logged since it was opened, with the device, settings and downloads, as a file to share when reporting a problem. |
| Apple Watch | Apple Watch | What's kept on your watch (iPhone only). |

### Apple TV only

| Setting | Where | What it does |
| --- | --- | --- |
| Clear old unfinished episodes | General | Clears the saved spot of an episode Next Up has moved well past. |
| Picture | Video | Framing, brightness, contrast, saturation, gamma, zoom and aspect ratio. |
| Audio delay per frame rate | Audio | See [audio delay](#getting-sound-and-picture-in-step-audio-delay). |
| Convert surround to stereo | Audio | Asks for two channels. Helps when dialogue is too quiet on a stereo setup. |
| Forced subtitles only | Video | Shows only signs and foreign lines when the audio is already in your language. |
| Subtitle size and background | Video | Six sizes, and **Outline**, **Drop shadow** or **Solid strip**. |

iCloud sync carries your settings but not your volume, your audio delay or
each device's default quality, since those depend on the room and the
network.

---

## 13. App icons (iPhone and iPad)

Go to **Settings → Appearance → App Icon** to choose from over thirty icons,
in groups such as **Finishes**, **Colourful**, **Throwbacks**,
**At the Movies**, **Under the Sea** and **After Dark**.

Holiday icons (New Year, Lunar New Year, Halloween, Diwali, Hanukkah,
Christmas and more) appear on an **In Season** shelf from a month before the
day until a month after. If you're still using one once its season ends, the
app goes back to the original icon. Every icon has a dark look and follows
the Home Screen tint you choose.

---

## 14. Top Shelf (Apple TV)

Move Aquarium to the top row of your Apple TV Home Screen to see your
**Next Up** posters above it, with a progress bar on anything part-watched.

- Select a poster to open its page.
- Press Play on a poster to start it straight away.

---

## 15. Siri, Shortcuts, widgets and Control Center

### Siri and Shortcuts

Say these with "in Aquarium" at the end:

- "Continue watching in Aquarium"
- "Play *title* in Aquarium"
- "Show *title* in Aquarium"
- "Surprise me in Aquarium"
- "What's new in Aquarium"
- "Next episode in Aquarium"
- "Set a sleep timer in Aquarium"
- "Resume my audiobook in Aquarium"
- "Play *album or playlist* in Aquarium"
- "Shuffle my music in Aquarium"

The Shortcuts app has more actions, such as Mark as Watched, Add to
Favorites, Skip Intro or Credits and Set Playback Speed.

### Also on iPhone and iPad

- **Spotlight**: films, shows and episodes appear in system search and open
  in Aquarium.
- **Home Screen**: press and hold the app icon to continue what you were
  watching, or to search.
- **Widgets**:
  - **Follow a Title** shows a film or show you're in the middle of.
  - **Now Playing** shows what you're watching or listening to.
  - Both come in small and medium sizes, and on the Lock Screen.
- **Control Center**: add Continue Watching, Shuffle Music, Resume Audiobook,
  Play or Pause, Skip Intro or Next Episode.
- **Handoff**: something playing on your iPhone can be picked up on your iPad
  or Mac at the same point.

---

## 16. When the server can't be reached

- 📱 On iPhone and iPad, Aquarium switches to what's on the device:
  **Downloads**, plus **Settings**. A strip along the bottom says
  **Offline — showing downloads** and has a **Retry** button. The app keeps
  checking by itself and says **Back online** when the server answers again.
  Music and audiobooks you've downloaded still play.
- 📺 On Apple TV, each tab shows **Server offline** with
  **Retry connection**. Everything comes back as soon as the server answers.

If a message says your sign-in has ended, sign in again. If Aquarium says
**This isn't the server you signed in to**, the address now answers as a
different Jellyfin server. The app stops rather than sign in to it; check
the address with whoever runs your server.

---

*Questions or problems? [Open an issue](https://github.com/eggprez/Aquarium/issues)
on this repository.*
