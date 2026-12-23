# Aquarium (Apple app): efficiency, size, security and cleanup review

23 December 2026, against `main` at 8508b30 plus the uncommitted Downloads changes.

**Scope.** The Apple app only: `Aquarium/` (Core, Views, Player, Music), `Watch/`, `Shared/`, and the three extensions. About 135,000 lines of Swift. The Linux app and the tests were not reviewed.

**How it was done.** Six read-only audits ran over the code (security, UI and images, player and background work, on-device storage, bundle size, cleanup). I then rechecked the main findings against the code myself. Nothing was changed, built or run.

**What is measured and what is not.** App-size figures are measured from the archives you uploaded on 18 and 21 December. The cached-credentials finding was confirmed by counting entries in the app's cache file on this Mac. Everything else comes from reading the code: the code path is confirmed, but costs such as megabytes of memory or battery drain are estimates. Items I did not recheck personally are marked "not rechecked".

File paths are under `Aquarium/Aquarium/` unless they start with `Watch/` or `Shared/`.

---

## The short list

If only a dozen things get done, these are the ones, in order.

| # | What | Why | Size of job |
|---|---|---|---|
| 1 | **Done 2026-12-23.** Stop the network cache keeping the sign-in password and tokens on disk | The password and token sit in plain text outside the Keychain and survive sign-out. Confirmed on this Mac | Small |
| 2 | **Done 2026-12-23.** Guard four inputs that can crash the app from outside | A guide file, a SharePlay participant or a server can crash the app, in one case at every launch | Small |
| 3 | Decide how many alternate icons ship | 199 MB of the 252 MB iPhone install is the 70 alternate icons. The 37 seasonal ones are 105 MB | Medium, and a product decision |
| 4 | Watch: stop rewriting the index and messaging the phone every 5 s during an audiobook | Likely the largest avoidable battery cost on the watch | Small |
| 5 | Home: add a freshness window, slim the Next Up request, stop the double Latest fetch | Home asks the server for everything on every return, and Next Up downloads 100 full items to show 16 | Small |
| 6 | Remove the per-tick Now Playing write in the video player | 2 to 5 needless system updates a second through every film. One line | Tiny |
| 7 | Stop the paused keep-alive after 10 minutes, and cap the repair retries | Both keep the server's FFmpeg working for no benefit | Small |
| 8 | Strip the token from finished download packages, and redact URLs in the diagnostic log | The token is in plain text inside every stream download, and can reach a shared log | Medium |
| 9 | Add a launch sweep for orphaned download files, and cap the library-copy artwork folder | Lost files are currently permanent and invisible. The artwork folder has no limit | Medium |
| 10 | Replace the bundled certificate list and add a refresh step | It holds 12 expired roots and several that browsers have distrusted, and lacks newer ones | Small |
| 11 | Drop the Intel slice from the Mac app, if Intel Macs can go | Halves the Mac app (51 of 104 MB) | Tiny, and a product decision |
| 12 | One table describing each preference, then render settings from it | Each synced setting is spelled in five or six places, and every setting row is written three times | Large |

---

## 1. Security

Overall the app is careful. Debug hooks are compiled out of release builds, deep links cannot sign in or delete anything, the token only goes to the signed-in server, and nothing overrides certificate checks. The findings below are what is left.

### 1.1 The sign-in password and tokens are written to the on-disk network cache (High)

> **Fixed 2026-12-23** (`Core/NetworkPrivacy.swift`, which the watch app compiles too). The client's sessions on the phone and the watch have no cache. The shared cache is swapped at launch for one with no room, so anything still on `URLSession.shared` keeps nothing, and the five single requests that used it moved to a cache-less session. The cache file older versions wrote is deleted at every launch (deleted, not emptied: removed rows stay readable in a database file). The picture cache moved to a folder of its own, `Library/Caches/PictureCache`, because a cache made without a folder shares the system's file; pictures are fetched again once after updating. Not done: nothing extra happens at sign-out, because there is now nothing in the cache to remove. Tests: `NetworkPrivacyTests`, `WatchClientTests`. Checked end to end on the iPhone 17 test simulator after a signed-in run against the QA server: no `Cache.db` in the app's cache folder, and the picture cache held 30 entries, all pictures, none with a token, password or sign-in answer. Not checked on real hardware.

`Core/JellyfinClient.swift:262` builds the main session from `URLSessionConfiguration.default` and sets `requestCachePolicy = .reloadIgnoringLocalCacheData`. That setting stops the app reading from the cache. It does not stop the system writing to it, so requests and responses are stored in `Library/Caches/<bundle id>/Cache.db`. The watch does the same at `Watch/WatchClient.swift:128`.

I counted entries in `~/Library/Caches/scottai.FellyJin/Cache.db` on this Mac without printing any values:

| What is stored | Count |
|---|---|
| Entries in total | 227 |
| Sign-in requests | 2 |
| Stored request containing the password field | 1 |
| Stored responses containing an access token | 2 |
| Stored requests carrying the token header | 83 |

The test build's cache shows the same pattern. Anyone who can read the app's container gets the Jellyfin password and token without touching the Keychain, and the entries outlive a sign-out.

**Fix.** Set `cfg.urlCache = nil` in `makeURLSession` and in the watch's `makeSession`. Call `URLCache.shared.removeAllCachedResponses()` once at launch to clean existing installs, and again at sign-out. Move the server calls that use `URLSession.shared` onto a cache-less session: `Core/DownloadRepair.swift:1329`, `Core/Downloads.swift:5071`, `Core/TopShelfStore.swift:205`, `Core/SharePlay.swift:395`, `Core/SyncPlay.swift:404`, `Watch/WatchDownloads.swift:1815`. Add a unit test that the session has no cache.

Note that the image loader sets its own 256 MB cache on purpose; that one holds pictures only and can stay.

### 1.2 Four inputs from outside can crash the app (Medium to High)

> **Fixed 2026-12-23.** Guide episode numbers are read only from 0 to 100,000. A SharePlay report is dropped unless it is between 0 and 30 days, and `Format.clock` caps what it converts. Trickplay sizes are checked where the server's answer is read and again where a thumbnail is cut (tiles 1 to 100 a side, thumbnails up to 8,192 pixels). A box's length is checked against what is left of the file, the hole sums wrap, and the fault text converts through `Format.whole`, which never traps. The watch's "arrived short" message uses it too, so a file whose length is not a number no longer stops the watch app. Rechecking the fourth row showed two more traps beside the one listed (the hole sums and the fault text); both are fixed. Not done: the player's duration is still unchecked for size at `Player/PlayerModel.swift:831`, though `Format.clock` no longer traps on it. Tests: `OutsideNumbersTests`, `XMLTVEpisodeNumberTests`, `SharePlayProgressTests`, `PlayTrickplayStoreTests`, `StreamSeamsTests`, `WatchClientTests`.

Each is a clean crash, not memory corruption. All four are confirmed by reading the code; none was triggered.

| Input | Where | What happens | Fix |
|---|---|---|---|
| One element in a custom TV guide file | `Core/IPTVModels.swift:269-271` | An episode number of the largest integer overflows on `e + 1`. The guide loads at launch (`Views/RootView.swift:128`), so the crash repeats every launch until the URL is removed. The guide URL syncs through iCloud, so it follows to other devices | Accept only 0 to 100,000 for both parts |
| A SharePlay progress message | `Core/SharePlay.swift:631`, `Core/Formatting.swift:22-25` | A participant on a modified client sends `seconds: 1e30`. It is finite, so it passes the check, then `Int(sec / 3600)` traps in everyone else's app | Drop reports outside 0 to 30 days in `heard`; clamp inside `Format.clock` before converting |
| Trickplay with a tile width of 0 | `Core/JellyfinClient.swift:2058`, `Player/Chrome/PlayerParts.swift:95` | The server's value is passed through and `cell % info.tileWidth` divides by zero when scrubbing | Require tile counts between 1 and 100 |
| Box sizes in downloaded segments | `Player/StreamSeams.swift:551-556`, `Core/DownloadRepair.swift:509` | `at + length` can overflow on a hostile file. The repair sweep runs at launch, so it can loop. Not rechecked | Check `length` against what is left before adding |

Smaller ones of the same kind, not rechecked: `Watch/WatchDownloads.swift:1682-1699` converts a non-finite number to an integer in the branch taken when it is not finite; player duration is checked for finite but not for size at `Player/PlayerModel.swift:831`.

### 1.3 Every stream download keeps the token inside its package (Medium)

`Core/Downloads.swift:2982` hands AVFoundation a URL with `ApiKey=<token>` added, because that is the only way AVFoundation can authenticate. AVFoundation then writes that URL into three index files inside the `.movpkg`. The audit found it in all five simulator packages it checked.

The comment at `Core/Downloads.swift:1130-1134` says finished downloads "carry no credentials", which is not true for stream downloads. The comment at `Core/JellyfinClient.swift:2868` does acknowledge it, and the only protection today is that downloads are excluded from backups.

**Fix.** After a package finishes, rewrite those index files with the `ApiKey` item removed. The repair code already strips and re-adds it (`Core/DownloadRepair.swift:1319-1324`), so nothing depends on the stored copy. Also retry the sign-out call to the server later when it could not be reached, since that is what revokes the token.

### 1.4 Apple TV: every account's token is readable by every Apple TV user (Medium, by design)

`Core/Keychain.swift:87-89` copies each token into the keychain all Apple TV users share, so a second person can pick an account from "Who's watching?". A child's or guest's profile can therefore take up an administrator's Jellyfin account with no password, and tvOS has the admin pages (restart, shut down). The Seerr session cookie is shared the same way (`Core/Seerr/SeerrClient.swift:143`).

This is a deliberate feature, so it is your call. Options: a per-account "share with this Apple TV's other users" switch that defaults to off for administrators; never share the Seerr cookie; or ask for the password or a PIN the first time a profile borrows an account.

### 1.5 The diagnostic log can carry full stream URLs (Medium, likely)

`Player/Engine/MPVEngine.swift:1479` and `Player/Engine/MPVStandby.swift:191` log mpv's own error text as public. mpv's error messages include the URL it failed to open, and transcode URLs carry `ApiKey=`. IPTV channel URLs often contain a provider username and password. `Core/DiagnosticLog.swift:90-95` copies all of this into the file a user exports and shares.

The log path is confirmed end to end. That mpv prints the URL on a real failure was not observed.

**Fix.** Pass every line through one redactor in `DiagnosticLog.compose` and `Watch/WatchLog.swift`, replacing the value after `api_key=`, `ApiKey=`, `token=`, `password=`, `username=` and stripping user info from URLs. Log mpv text as private, or redact it first.

### 1.6 The bundled certificate list is stale (Low to Medium)

`Core/tls-roots.pem` is what mpv uses to check HTTPS, and mpv sends the sign-in header. I checked the file:

- 128 certificates, committed once on 4 November and never refreshed.
- 12 have already expired; 16 will have within two years.
- It still trusts TrustCor (3), E-Tugra and Camerfirma (2), which browsers and Apple have removed.
- It lacks ISRG Root X2 and the newer Sectigo roots, so a server on those would fail on mpv only.
- It is a copy of macOS's `/etc/ssl/cert.pem`, which is itself an old LibreSSL file and not Apple's real trust list. This Mac's current copy has 123 certificates.
- 135 KB of its 333 KB is human-readable text that nothing reads.

**Fix.** Switch to Mozilla's list (curl publishes it as `cacert.pem`), keep only the certificate blocks, and add a release step that refreshes it and fails when it is more than about six months old.

### 1.7 Smaller security items

| Item | Where | Fix |
|---|---|---|
| IPTV playlist and guide URLs, which often contain a username and password, are in UserDefaults and sync through iCloud | `Core/CloudSync.swift:59` | Keep them in the Keychain and sync only a marker |
| Privacy manifest lacks the system-uptime category, though `systemUptime` is used in four places | `PrivacyInfo.xcprivacy`; `Player/PlayerModel+Pause.swift:59,73`, `Player/Engine/AVEngine.swift:1895,1922` | Add `NSPrivacyAccessedAPICategorySystemBootTime`, reason `35F9.1` |
| The watch app has no privacy manifest of its own | only one exists in the tree | Add one for the watch bundle |
| Delete Download from Siri or Shortcuts asks nothing first; no intent in the app requests confirmation or authentication | `Core/LibraryIntents.swift:523-545` | `requestConfirmation` in the delete; require authentication on intents that change things |
| Repair requests put the token in the URL where a header would do | `Core/DownloadRepair.swift:1324-1329` | Use the header on a cache-less session |
| Mac entitlement for user-selected files is unused: there is no file picker or drop target anywhere | `Aquarium.entitlements` | Remove it |
| Plugin "Update" installs on one tap with no repository shown; the repository check accepts `http://`. Not rechecked | `Views/Admin/AdminPluginPages.swift:116`, `Core/AdminServerModels.swift:755` | Use the same confirmation as the catalog install; require https |
| On Apple TV, `aquarium://play/<id>` starts playback with no confirmation, and any installed app can open it. Not rechecked | `Core/AppModel.swift:1305` | Open the title page instead, as the other platforms do |
| Mac copies an API key to the clipboard with no expiry. Not rechecked | `Views/Admin/AdminPluginPages.swift:790` | Mark it concealed |

### 1.8 App Transport Security: leave it as it is

`NSAllowsArbitraryLoads` cannot be narrowed without losing features. The local-networking key alone would break plain-http servers reached by a full name (dynamic DNS, Tailscale) and nearly all IPTV. The media-only key would cover AVPlayer but not the API, playlists, guide or images. If either narrower key is added, the system ignores the broad one, so adding them is a behaviour change. The in-app protections are good: https is tried first, a failed TLS handshake is never downgraded, and the user confirms an unencrypted connection.

---

## 2. App size

### 2.1 Where the bytes are

Measured from the uploaded archives (iOS 21 December, tvOS and Mac 18 December).

| | iPhone, per device | Apple TV | Mac |
|---|---|---|---|
| **Total** | **about 252 MB** | **61.5 MB** | **104.4 MB** |
| Alternate icon bitmaps | 198.7 MB | none | none |
| Program code | 45.9 MB | 37.0 MB | 97.5 MB (Intel 50.9 + Apple silicon 46.6) |
| Other images | about 6 MB | 11.7 MB (Top Shelf art 9.4) | 6.4 MB |
| Sync test clips | none | 12.2 MB | none |
| Watch app, inside the phone app | 6.8 MB | | |

Within the code, about 21 MB on every platform is the mpv stack (FFmpeg 8.4 MB, shader compiler 3.7, MoltenVK 2.8, TLS 2.0, subtitles and fonts 1.4). The app's own Swift is 13 MB on iPhone.

### 2.2 Findings, largest first

**The 70 alternate icons are 199 MB of every iPhone install (measured).** Each costs 2.8 MB per device. The 37 seasonal icons are 105 MB; the 33 year-round ones are 91 MB. The icons do not compress, so the download is probably around 220 to 245 MB, which would be over the 200 MB point where iOS asks before downloading on mobile data. That download figure is an estimate; App Store Connect has the real one.

Options, smallest change first:

1. Ship only the seasonal icons whose window falls in the next few months, and rotate them each release. Saves about 60 MB. The generator in `Tools/IconGenerator` would write the list.
2. Drop the seasonal set. Saves 105 MB.
3. Ship alternates as ordinary small PNGs. Would save about 190 MB but loses the layered glass look and the authored dark and tinted versions. Untested.

One thing to check on a device first: what iOS does when an update removes the icon a user currently has selected.

**Half the Mac app is the Intel copy (measured).** 50.9 of 104.4 MB. The Mac App Store does not strip it. Setting `EXCLUDED_ARCHS[sdk=macosx*] = x86_64` for Release removes it, at the cost of Intel Macs getting no more updates.

**Apple TV: the five sync test clips are 12.2 MB, a fifth of the app.** They are correctly left out of the other platforms. Each is flat graphics encoded at 1.5 Mb/s. A trial re-encode took two of them from 2.4 to about 1.2 MB with no visible change, so about 6 MB is available by changing the generator's settings and re-running its beep check. Five clips cannot become one, because each measures a different display rate.

**Apple TV: Top Shelf images are 9.4 MB.** The random dither that prevents banding also makes them incompressible. An ordered dither would compress far better. The saving is a guess (5 to 8 MB) and needs checking on a television.

**Swift is compiled for speed, not size.** Release sets no `SWIFT_OPTIMIZATION_LEVEL`, so it gets `-O`. `-Osize` typically saves 10 to 20 percent of Swift code: an estimated 1.3 to 2.6 MB on iPhone. The heavy work is in the C libraries, so the risk is low.

**Smaller items.**

| Item | Saving | Note |
|---|---|---|
| Certificate list is 40% comments | 135 KB per platform | Covered by 1.6 |
| Icon picker preview tiles | about 2.3 MB if seasonal icons go | 63 KB per icon |
| Unused export table left in each program | about 0.4 MB, unconfirmed | `-Wl,-no_exported_symbols` for Release only |
| Trimming mpv's libraries (TLS, shader optimiser, LuaJIT on Mac, Blu-ray) | 2 to 5 MB | Needs rebuilding the vendored libraries on four platforms. Not worth it before the items above |

### 2.3 Already right

Dead-code stripping is on and working. Everything is statically linked with no embedded frameworks. Debug and test code is absent from the release binary. tvOS no longer compiles the icons and the Mac compiles only the primary one. Asset-catalog space optimisation is on. The extensions are tiny (0.1 to 0.4 MB) and the watch app links no mpv.

---

## 3. Space on the device

Nothing leaks gigabytes with default settings. Backups are handled well: all media is excluded. The gaps are these.

| # | Finding | Space at stake | Where | Fix |
|---|---|---|---|---|
| 1 | **Library-copy artwork folder has no cap.** Every tagged image ever fetched is kept, including things merely browsed, and it sits where the system cannot purge it. Opt-in feature, off by default | Estimated 1 to 2 GB on a large library | `Core/ImageLoader.swift:595` (`keepOnDisk`), `Core/LibraryIndex.swift:753-804` | Keep only what the copy asked for; add a byte cap with oldest-first removal; save backdrops at a fixed width |
| 2 | **Phone staging for the watch can hold about 1.5 GB indefinitely.** Rows stuck in "sending" never expire, the `Resume/` folder is never tidied, and sign-out does not clear it. Not counted in the Downloads total | Up to about 1.5 GB | `Core/WatchLink.swift:1225-1239` | Expire stalled sends after a week or when the watch is unpaired; clear on sign-out; show the staged size |
| 3 | **A finished file download parked in the temp folder is left there if the final move fails,** or if the app dies between the two steps. The item is then downloaded again beside it | One whole file, 1 to 20 GB, rarely | `Core/Downloads.swift:4574-4576` and `:4637-4657` | Stage into a folder the app owns and empty it at launch; add the missing delete in the `catch` |
| 4 | **Nothing at launch compares the disk with the records.** A folder whose record cannot be read is skipped silently, bytes and all, so any orphan is permanent and invisible | A whole title, rarely | `Core/Downloads.swift:1262-1266` | After loading, remove item folders with no record, no queue entry and no live task |
| 5 | **A remake holds two copies** with no free-space check, and the old copy drops out of the total meanwhile. Not rechecked | One extra title per remake | `Core/Downloads.swift:1899-1953` | Check free space first; count the kept copy |
| 6 | **Watch logs received on the phone are kept forever in Documents,** so they go into backups. Server logs viewed in the admin pages are written to the temp folder and never removed | Megabytes | `Core/WatchLink.swift:709-714`, `Views/Admin/AdminPages.swift:714-726` | Move watch logs to Caches and keep the newest five; clear server logs at launch |
| 7 | **Leftovers after sign-out:** the 256 MB image cache still holds the previous account's artwork, plus the offline music index and several per-account settings keys | Up to 256 MB | `Core/ImageLoader.swift:152`, `Core/AppModel.swift:1822-1932` | Clear the image cache and music index at sign-out |
| 8 | Small orphan folders from side files written before a record exists or after a delete. Not rechecked | Kilobytes each, permanent | `Music/OfflineMusic.swift:504-515`, `Core/Downloads.swift:3150-3155` | Item 4's sweep covers them |
| 9 | Watch: a delivered file can be stranded if the app dies mid-hand-over. Not rechecked | One song or book | `Watch/WatchLink.swift:772-785` | Remove `received-*` files with no record at launch |

The Downloads page under-reports in general: it leaves out artwork, subtitles, the watch staging folder, the library copy and kept copies during a remake.

---

## 4. Battery, memory, network and server load

The engine has clearly been tuned already. Most hot paths are throttled, image loading is careful, and JSON decoding is off the main thread. These are what remain, ranked by likely cost.

### 4.1 Affects everyone

**Watch: a downloaded audiobook rewrites the whole index and messages the phone every 5 seconds.** `Watch/WatchPlayer.swift:594-599` notes the position every 5 s. That calls `save`, which bumps the revision, rewrites the full records index and fires the inventory push to the phone over WatchConnectivity (`Watch/WatchDownloads.swift:1084-1102`, `:588-592`). The index write is debounced at 3 s, shorter than the 5 s cadence, so it fires every time. This runs for the whole length of a book. Fix: give position-only saves their own path that skips the revision bump, the index write and the push; consider 15 to 30 s.

**Home asks the server for everything on every return.** `Views/HomeView.swift:163-175`: `reload()` joins a pass already running but has no "loaded a few seconds ago" check. Going Home, title, back, title, back repeats Resume, Next Up, sections, one Latest request per library and two music requests each time. Fix: skip the reload when the last one finished under 30 to 60 s ago. Keep pull-to-refresh and the after-playback reloads unconditional.

**Next Up downloads 100 full items to show 16.** `Core/JellyfinClient.swift:1394` asks for 100 with the full field list, which includes the overview and every stream of every file. 84 are thrown away. Fix: ask for the 100 in the light shape for ordering, then fetch the 16 kept; or drop `MediaSources` and `Overview` from this request.

**Latest rows are probably fetched twice per Home appearance.** `Views/HomeView.swift:603` starts one pass and `load()` starts another at `:961`. The guard only joins a pass still running. Likely, not observed.

**A show's page fetches every season's episodes, with media sources, to label the Download menu.** `Views/ItemDetailView.swift:2037-2044` loops over seasons one request at a time. A 30-season show is 30 requests the first time its page opens, for a menu most visits never open. `Core/DownloadSizes.swift:22` then keeps every one of those items for the life of the app. Fix: one request for the whole series, or fetch when the menu first opens; cap the table.

**The video player writes Now Playing on every tick.** `Player/PlayerModel.swift:828` calls `NowPlaying.shared.updateElapsed` on each position event, 2 to 5 times a second. The very next line reaches `refreshNowPlayingAnchor()`, which exists to update only when the system's own clock would be wrong. The music player already removed its per-tick write for this reason. Fix: delete line 828.

**A paused film keeps the server's encode alive forever.** `Player/PlayerModel+Pause.swift:118-134` sends a paused report every 20 s with no time limit. But after 10 minutes paused, pressing play reopens the stream anyway (`:39`, `:49-53`), so every report after minute 10 protects an encode that will be discarded. This matters on Mac and Apple TV, which do not suspend. Fix: outside a watch-together group, stop the loop at 10 minutes and tell the server to stop the encode.

**Download repair retries with no cap when the server answers slowly.** `Core/DownloadRepair.swift:1316-1339` treats a timeout or a 502/503/504 as "server gone", which does not count as a try, so the limit of three never applies. It asks again at 5 s, 10 s, 20 s and on up to hourly, for as long as the app runs, and each ask starts an encode. This is a sibling of the retry bug fixed on 13 December. Fix: count "answered slowly" as a try; cap uncounted asks per launch.

**Apple TV and Mac hero carousels keep turning while hidden.** `Views/HomeView.swift:1930` and `:2010`: on Apple TV the player is a cover over Home, focus has left the hero, so the carousel animates a page of 1920-pixel backdrops every 10 s through the whole film. The Mac version (`Views/HomeView+Mac.swift:106`) has no check for a hidden or minimised window. The iPhone version was already fixed for exactly this. Fix: port the iPhone's task-based version.

**Six background holds have no expiry handler.** `BackgroundHold` exists because iOS kills an app whose hold outlasts its time, but six sites still use the raw call: `Core/WatchLink.swift:1559`, `:1726`, `:2335`; `Core/LiveActivities.swift:195`, `:499`; `Core/Downloads.swift:2412`. The one at `:2335` loops over pending watch events with up to two 20 s requests each, which can exceed the 30 s granted.

### 4.2 Affects people who turned a feature on

**Library copy: the whole library is re-listed on every return to the app, and held in memory with media sources.** `Core/LibraryIndex.swift:325-341` runs a sweep of every film, season and episode on launch and on each return 60 s or more after the last. It also keeps the overview and full media sources for every item in memory. The sweep exists because Jellyfin has no change feed for watched state, so this is a trade, not a bug. Fix: give the sweep a much longer gap (15 to 30 minutes) and keep the cheap delta at 60 s; drop media sources from what is held. Not rechecked.

**Custom IPTV: the guide is held twice, never trimmed, and downloaded in full at every launch.** `Core/LiveTVStore.swift:22-25` keeps a flat array and a by-channel dictionary of the same programmes; the flat one is only ever read for its count. Past programmes are never dropped, and the guide (up to 128 MB of XML) is fetched as the app opens whether or not Live TV is used. Fix: keep a count in place of the array; drop old programmes; cache the guide on disk and refetch only when stale.

### 4.3 Smaller items

| Item | Where | Fix |
|---|---|---|
| Stream access log copied about three times a second; mpv asked six questions five times a second from the main thread. Worth ruling out for the Duo fade stutter | `Player/PlayerModel+Events.swift:42`, `Player/Engine/AVEngine.swift:1630`, `Player/Engine/MPVEngine.swift:1327` | Cache the one number needed |
| A running stream download walks its whole package folder every 3 s | `Core/Downloads.swift:3183-3194`, `:3702` | Keep a running total, or stretch the interval |
| mpv holds up to 114 MB of buffer on phones, and two full buffers on Apple TV during a quality climb | `Player/Engine/MPVEngine.swift:333-335`, `:408` | Bound read-ahead by time; smaller back buffer on handhelds |
| Launch reads every download's record file on the main thread. Matters for big music libraries | `Core/Downloads.swift:1251-1271` | One index file, as the watch already has |
| The download queue is one blob in UserDefaults, rewritten as it drains | `Core/Downloads.swift:1448` | Write it beside `queued-items.json` |
| Low Data Mode is not respected anywhere; "Wi-Fi only" counts a personal hotspot as Wi-Fi | no use of `allowsConstrainedNetworkAccess` in the app | Set it false on download and prefetch requests |
| The audio session is never deactivated, so other apps are not told they may resume | no `setActive(false` anywhere | Deactivate when the last player stops |
| Playing a download online saves its record twice every 10 s | `Core/Downloads.swift:4325-4360` | One save |
| Now Playing screen's whole body redraws twice a second | `Music/NowPlayingView.swift:457-486` | Move the scrubber into its own view, as the mini player did |
| Admin pages poll every 5 s on a Mac nobody is looking at | `Views/Admin/AdminPages.swift:409-416` | Pause when the scene is inactive |
| SyncPlay builds a 100,002-element array to tick once a minute | `Core/SyncPlay.swift:421` | Two sleeps, then a loop |
| Download stall sweep wakes every 60 s forever, downloads or not | `Core/Downloads.swift:4110` | Start with the first transfer |
| An empty display link keeps firing while mpv is paused | `Player/Engine/MPVEngine.swift:1308-1325` | Pause it |
| Guide rows can only be skipped on the Mac; every focus move on Apple TV rebuilds them all. Suspected | `Views/TVGuideView.swift:839-853` | Make the row equatable everywhere |
| Image cache budget (192 MB, 400 images) is the same on every device | `Core/ImageLoader.swift:34-46` | Scale by device memory |
| Poster requests are a fixed double size, so a 1080p Apple TV fetches four times the pixels drawn | `Views/Components.swift:391-399` | Use the display scale |
| Three network path monitors in one process | `Core/JellyfinClient.swift:285`, `Core/Downloads.swift:745`, `Music/MusicPlayer.swift:232` | Share one |

---

## 5. Code cleanup

The code is cleaner than its pace would suggest. There are no TODO markers, no deprecated SwiftUI calls, no stray `print`, and copy-paste is about 1.5% of the code. The cost is structural.

### 5.1 Structure, by payoff

**Each synced preference is spelled in five or six places.** For `music_autoplay`: the property (`Core/Preferences.swift:1093`), the load (`:1409`), the publish (`:1532`), the adopt-from-iCloud (`:1652`), and the synced-keys list (`Core/CloudSync.swift:61`). There are 40 of these. Forgetting one place is a silent sync bug. One table describing each preference would drive all of them and remove about 250 lines.

**Every setting row is written three times.** Mac panes (`Views/SettingsView.swift:161-1082`), iPhone and iPad pages (`:1084-2267`) and Apple TV (`Views/TVSettingsView.swift:151-760`). These are the most-changed files in the repo. Rendering from the table above would remove an estimated 700 to 900 lines. The UI test identifiers make this the riskiest item here, so it should follow the preference table.

**Starting a title resets about 20 properties by hand in four places.** `Player/PlayerModel+Playback.swift` at `:315`, `:689`, `:789` and `:900`. A property added to the player must be reset in all four. One reset function removes the repetition and a recurring source of bugs.

**Three files want splitting along lines they already draw.**

| File | Lines | Split |
|---|---|---|
| `Core/Downloads.swift` | 5,292 | Ten files along its existing section marks: record, storage, queue, pump, measuring, server sync, the two delegates, artwork, test seams |
| `Views/SettingsView.swift` | 3,230 | Already three files separated by platform checks: Mac, iOS, shared, copy. A mechanical move with no behaviour change |
| `Views/ItemDetailView.swift` | 3,009 | One 2,728-line view with 26 state values, so any change redraws all of it. A model object, child views for header, episodes and cast, and one action bar in place of four layouts |

`Views/Components.swift` (3,210 lines, about 60 unrelated types) also splits along its section marks with no code change.

**The largest objects.** `PlayerModel` has 295 properties and 260 methods across 13 files. `JellyfinClient` has 295 methods. `DownloadManager` is 4,642 lines in one file. The longest functions are `play` (456 lines), `handOverBetweenPlayers` (369) and `RootView.body` (285).

### 5.2 Duplication worth removing

| What | Where | Lines |
|---|---|---|
| Download menu built twice | `Views/ItemDetailView.swift:1900-2046`, `Views/ItemContextMenu.swift:599-713` | about 100 |
| Admin sheets repeat the same form, toolbar, working flag and error row eleven times | `Views/Admin/*Pages.swift` | 150 to 200 |
| Watch Now Playing and phone-remote screens | `Watch/Views/NowPlayingScreen.swift`, `Watch/Views/PhoneRemoteViews.swift` | about 130 |
| Phone and watch helpers that are word-for-word the same | `Core/JellyfinClient+Music.swift` and `Watch/Shims.swift`, `Watch/WatchClient.swift` | about 135, movable to `Shared/` |
| A helper for inline titles exists, yet the three lines are written out 16 more times | `Views/MacStyles.swift:186` | about 60 |
| Search debounce written six times with five different delays | search views | small |
| Two byte-size styles on screen: six places print "GB" where the shared formatter prints "GiB" | `Core/WatchLink.swift:1938`, `Views/SettingsView.swift:2737` and others | small |

### 5.3 Dead code

About 150 lines are confirmed dead. I rechecked the first five.

| Where | What | Lines |
|---|---|---|
| `Player/Engine/MPVEngine.swift:121` and `:214` | `MPVVideoView`, both versions. Named nowhere else in the app or tests | 57 |
| `Player/Chrome/PlayerPanel.swift:298-320` | `panelEntryOnly` and its environment value, written but never applied | 25 |
| `Player/Engine/PlaybackEngine.swift:412-436` | `selectAudio(streamIndex:)` and `selectSubtitle(streamIndex:)`; every caller uses the other forms | 24 |
| `Core/JellyfinClient.swift:2024-2036`, `Core/Models.swift:531` | `trickplay(itemId:)` and its envelope type | 15 |
| `Player/Engine/MPVEngine.swift:784-785` | Six picture-control settings still copied on every quality hand-over, though nothing sets them since the picture controls were removed | — |
| `Views/MacStyles.swift:193`, `Player/StreamSeams.swift:226`, `Watch/WatchPlayer.swift:165` and others | Small unused functions and properties | about 30 |

Also: `PrimaryImageAspectRatio` is requested in four field lists and decoded but never read. Sixteen ordinary-named functions are called only by tests and compile into release. Ten test identifiers for removed picture controls exist only so tests can assert they are absent, which can never fail.

This was a name-based scan, so it is a floor. A tool that uses the compiler's index (Periphery) would find more, especially on the three largest objects.

### 5.4 Risky patterns

| Pattern | Count | Note |
|---|---|---|
| `try?` on file writes and moves in the download and watch stores | about 80 | A full disk shows up as state that does not match the disk, with nothing logged. Worth logging: `Core/Downloads.swift:1316`, `:4576`; `Watch/WatchDownloads.swift:437`, `:548` |
| `UIScreen.main` | 5 | `Core/LibraryIndex.swift:792`, `Player/Engine/MPVEngine.swift:1316-1320`. On the Duo or with an external display it is not the screen the window is on |
| Mutable statics that exist so tests can shorten them, live in release | 4 | `Core/JellyfinClient+AdminActions.swift:121-129`. Make them constants outside debug |
| Classes marked safe to share across threads on trust | 2 worth a look | `Player/Engine/MPVEngine.swift:240`, `Player/Engine/MPVStandby.swift:31` rely on comments for correctness |
| An observer array appended to ten times and never read | 1 | `PlayerModel.routeObservers` |
| Comment lines | 27,694, a fifth of the code | About 250 describe what the code used to do, which belongs in commit history |

Looked for and essentially absent: quadratic loops, force unwraps on network data, leaked timers and observers.

---

## What was not covered

- **Nothing was profiled.** No Instruments, memory graph, energy log or network trace. Every battery and memory statement is from the code.
- **Nothing was run on hardware.** The crash inputs in 1.2 were not triggered, and the real App Store download size was not checked.
- **Parts of the largest files were read in excerpts only:** about three quarters of `Core/Downloads.swift`, most of the phone's `Core/WatchLink.swift`, `Core/SharePlay.swift`, the SyncPlay command handling, the bodies of the two player hand-overs, and several settings and Seerr views.
- **The vendored mpv and FFmpeg binaries** were not checked for known vulnerabilities.
- **Dead-code detection was by name,** not by the compiler's index.
