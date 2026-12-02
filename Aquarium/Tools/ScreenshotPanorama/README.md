# Screenshot panoramas

`panorama.py` draws each platform's App Store screenshots as one wide picture and cuts it into cards. Run `python3 panorama.py` to render every set, or pass `iphone`, `ipad`, `watch`, `duo`, `tv`, `header`, `header-logo` or `search` to render one. The output goes to `../../AppStore/Screenshots-Panorama/<set>/`: the numbered cards, `strip.png` (the whole canvas) and `preview.png` (the cards with the store's gaps, for checking the seams).

**Back to the full sets (2026-11-30).** The sets were cut to three cards and then restored: six cards for iPhone, iPad and Apple TV, five for the Duo. Every card stands alone, so they can be uploaded one by one: nothing crosses a cut (the iPhone player, which used to straddle cards 1–2, now stands upright inside card 2). Saving a set removes numbered cards left over from a longer render.

## iPhone captures (2026-11-29, main at e078c03, Debug build)

The iPhone set is six cards: the opening line ("A full-featured Jellyfin client for iOS." / "Transcoding, downloads, Seerr, Live TV and much more.") across cards 1–2 over Home and the player held upright (portrait), then Live TV, Downloads, Music and the Movies library. Captured on the iPhone 18 Pro Max simulator (1320×2868) signed in to the demo server as `demo`, status bar overridden to 9:41, Live TV from `iptv_fixture.py`. Every phone is shown whole, sized to fit under its headline. The Downloads capture was retaken on 2026-11-30 (launched with the Live TV fixture so the tab bar matches): the QA test download (Code Monkey, colour bars) and two failed (403) Caminandes records were moved out of the app's `Downloads` folder while the app was closed, and put back after the shot. The portrait player (`iphone-player-portrait.png`) was taken 2026-11-30 on the same simulator, playing Caminandes: Llamigos with the controls up. `simctl io … screenshot` cannot write into `~/Documents`, so capture to a temp folder and copy.

## Apple TV captures (2026-11-29, main at 6ea762e, Debug build)

The Apple TV set is six 1920×1080 cards: the opening line ("A full-featured Jellyfin client for tvOS." / "Transcoding, Live TV, automatic audio delay settings and much more.") across cards 1–2 over Home and the paused player, then the player's Quality tab, Live TV, Settings › Audio and the Movies library. tvOS has no Downloads or Music tab, so those two iPhone shots became the Quality tab and the audio delays. Captured on the "Apple TV 4K (3rd generation) (at 1080p)" simulator signed in to the demo server (Quick Connect approved with the demo token), driven with the simulator tool's arrow/return keys, and the player panel opened with `aquarium.debug.tab.quality`. The audio delays shown were written into the app's defaults for the shot with `simctl spawn … defaults write <container>/Library/Preferences/scottai.FellyJin audio_delays_by_rate -dict …` (a plain plist edit is ignored while cfprefsd holds the file) and removed afterwards. Menu does not reach pages outside the player through the debug hook; relaunch the app to get back to Home.

## iPad captures (2026-11-30, main at fd39d29, Debug build)

The iPad set is six landscape cards, 2752×2064 for 13" plus a 2732×2048 copy for 12.9": the same opening line as the iPhone with "iPadOS" across cards 1–2 over Home and the paused player, then Live TV, Downloads, Music and the Movies library. The iPads stand upright and centred in their cards, as the TV set does. Captured on the iPad Pro 13-inch (M5) simulator in landscape with the sidebar open, signed in to the demo server as `demo`, status bar at 9:41, Live TV from `iptv_fixture.py`. Home's hero carousel moves on every few seconds, so take a run of shots and keep one that isn't mid-slide. The sidebar starts collapsed after a launch; its toggle is at (45, 59) in points. While downloads are running, the sidebar's Downloads badge wraps the label onto two lines, so capture the sidebar screens after the queue is empty. For the Downloads shot, the local-QA-server QA Show folder and a failed (403) Pioneer One record were moved out of the app's `Downloads` folder while the app was closed, and put back afterwards.

## iPhone Duo captures (2026-11-30, main at fd39d29, Debug build)

The Duo set is five 2853×2007 cards, cut again at 2034×1398 (`iPhoneDuo-mixed-inner` and `-outer`): the opening line across cards 1–2 over the inside screen's Home and the player half folded like a laptop (picture on the top half, controls on the bottom), then the player open flat, Music on the front screen and Home on the front screen under "Works beautifully, inside and out". Captured on the "iPhone Duo" simulator (6409A9EA) signed in to the demo server as `demo` (added with Add Account › Use a different server › Quick Connect; the sim's other accounts were left alone), status bar at 9:41. The simulator tool's `set_posture` and `rotate` drove the hinge: open for the inside screen, `half_open` then `rotate left` for laptop. `simctl io … screenshot --display=1` captures the front screen, and a plain `simctl io … screenshot` captured the inside screen while open; the laptop shot came from the simulator tool's screenshot. Sahara's resume point was set on the demo server through `UserItems/<id>/UserData`, and the player stepped back once with −10 to land on the desert frame at 21:40. `duo_laptop()` draws the half-folded Duo by tilting the bottom half of the capture back in perspective; `duo_front()` paints the front camera in, since simctl captures leave it out. The laptop card was recaptured later the same day on Pioneer One S1E2 (resume point set to 10:00), because the half-folded player only lists Up Next for an episode or a queue, and Play Later with nothing playing starts the title at once. `duo_laptop()` now draws it in 3D: the lid standing, the base flat, the whole Duo turned 30° about the vertical axis and seen 34° from above. Close the hinge and restart the Duo sim before running `DuoPoseTests`. Card 2 (laptop) reads “Laptop” and “tent” mode ready; card 3 carries the transcoding line over `duo-player-quality.png`, the player open flat with its Quality menu up (taken 2026-11-30: paused with `notifyutil -p aquarium.debug.pause`, then the quality pill tapped, since a tap on a moving player only toggles the controls).

## Other captures (2026-10-23, main at 0a1512b, Debug build)

Everything in `captures/` comes from the public Jellyfin demo server (`https://demo.jellyfin.org/stable`, user `demo`). Each simulator signed in with Quick Connect, and the code was approved through the demo account's API.

- iPhone 18 Pro Max (1320×2868), with the status bar overridden to 9:41 and full bars.
- Apple Watch Series 12 46 mm (416×496), signed in by its paired iPhone. The simulator always shows a red "phone disconnected" glyph by the clock, so that glyph was painted out.
- iPhone Duo, the open inside screen (2853×2007), captured with `simctl io … screenshot --display=49F9A0CF-…`.
- Apple TV 4K at 1080p (1920×1080), captured from inside an XCUIRemote test probe, because `simctl` cannot screenshot tvOS.

The demo server has no Live TV. `iptv_fixture.py` writes a made-up M3U and XMLTV guide whose channel names are invented and whose programmes are the demo's own films. Serve it with `ruby -run -e httpd . -p 8790`, then launch the app with `-livetv_source custom -iptv_playlist_url http://127.0.0.1:8790/channels.m3u -iptv_guide_url http://127.0.0.1:8790/guide.xml`. The fixture's paths point at a session scratchpad, so edit them before reusing it.

The player shots use the Debug hooks: `-AquariumPlayLandscape YES -AquariumPlayMenu more` at launch, then `debug_url aquarium://play/<id>` and `notifyutil -p aquarium.debug.openurl` (iOS), or `aquarium.debug.tab.info|sync|picture` (tvOS).

The `header` set is the product page header (App Store Connect › version › Header and Search Results › Header): one 3840×1646 PNG with no alpha, written to `../../AppStore/Screenshots-Panorama/Header/header.png`, plus `header-guides.png` with Apple's art safe area (1646×661 at x 1097, y 493) outlined. The store crops the header differently on each device and orientation, and only the safe area is sure to show, so the Apple TV, iPad and iPhone Home captures sit inside it and the sea fills the rest. It has no text because the store puts the app's name over the header. Apple's spec: developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications.

`header-logo` is the other header: the app icon and the "aquarıum" wordmark side by side in the safe area, drawn here rather than captured. The icon comes from the shapes in `Linux/Aquarium.svg` (the flattened AppIcon.icon), and the wordmark is heavy SF Rounded with the purple bubble for the i's dot, as in `Shared/Wordmark.swift`. Each letter bobs and tips a little, bubbles rise off the i and the icon, and fish swim in the open water outside the safe area, where cropping can't hurt. It writes `Header/header-logo.png` and `header-logo-guides.png`.

`search` is the search results asset (the Search Results tab beside Header): 3:2, written at the 3840×2560 maximum, with Apple's safe area of 2168×1030 at x 836, y 765. Apple asks this one to make the app's purpose obvious, so it shows the app: the closed iPhone Duo, the iPad's Home, the iPhone's player held upright (`iphone-player-portrait.png`) and the Apple Watch, untilted and standing on one baseline, each overlapping the next a little (no Apple TV), and `header-logo`'s fish and bubbles in the water outside the safe area. The devices are tilted before they are placed, so their full tilted size stays inside the box. It writes `Search/search.png` and `search-guides.png`.

## App Store preview videos (2026-11-30, main at d5b1789, Debug build)

`preview.py` makes the App Store previews in `../../AppStore/App Previews/<iPhone-6.9in|iPad-13in|iPhoneDuo|AppleTV>/`:

- `preview-60fps.mp4` is a 60 fps master for the web and social.
- `preview.mp4` is the App Store file. Apple takes at most 30 fps, so it's derived from the master by blending each pair of frames (`tmix`) rather than dropping every other one, which keeps the motion fluid.
- `preview-sheet.jpg` has a frame every second.

- Each App Store file is about 27.6 s (iPad 29.5 s, Apple TV 23.9 s) at 30 fps, H.264 High 4.0 at 11 Mbps (Apple's target is 10–12), with stereo AAC at 256 kbps normalised to -16 LUFS.
- The soundtrack is original and synthesised by `music.py`, so it's free to use with nothing to license or credit:
  - 120 BPM in C major (C, G, Am, F);
  - a marimba-like lead in two answering phrases, a bouncing bass, a soft pad, and light kick, clap and hi-hat;
  - a cluster of bubble "bloops" at every bubble burst in the video;
  - a final chord ringing under the brand.

  `render` writes the track for each set's own length and burst times. Swap in other music later with `ffmpeg -i preview.mp4 -i song.m4a -map 0:v -map 1:a -c:v copy -c:a aac -b:a 256k -shortest out.mp4`.
- Sizes:
  - iPhone: 886×1920.
  - iPad: 1600×1200.
  - Duo: 1920×886. Apple's preview spec takes only 886×1920 or 1920×886 for the Duo, not its own screen shapes.
  - Apple TV: 1920×1080, the only size the store takes for tvOS.
- `/usr/bin/python3 preview.py [iphone|ipad|duo|tv]` renders. It runs under the macOS Python because that one has Pillow, and takes about 30–45 s per set.
- `/usr/bin/python3 preview.py clips <set> <folder>` re-cuts `captures/video/<set>/*.mp4` from raw takes. Every cut point, speed-up and card size is in `SETS`. The Duo's choreography is `DUO_TIMELINE` and `DUO_CAPTIONS`.
- iPhone and iPad:
  - The icon pops in and the wordmark's letters drop in and bounce ("Jellyfin, beautifully.").
  - Six footage cards spring in from alternate sides under captions whose words pop in: Home, Sahara's title page, the Live TV guide, the player, the Movies grid into a downloaded title, and Music into Now Playing.
  - On the iPhone the landscape player card arrives on its side and swings level, like turning the phone.
  - The brand comes back at the end ("Your Jellyfin, everywhere.").
- iPhone Duo: the footage plays on a drawn Duo.
  - Closed, it shows the front screen's Home.
  - It unfolds like a book onto the inside Home (`duo_book()`). The front screen is on the left half's back with the hinge down its left edge, so the left half swings open to the left in perspective, the way the hardware opens.
  - It plays a film open flat.
  - It turns upright and folds into laptop mode with the picture up top and the controls below. This reuses panorama's `duo_laptop()`, animated from face-on to 30° pitch.
  - It unfolds again and closes onto Music on the front screen.
  - The captions are the Duo screenshot cards' lines (`panorama.duo()`), coloured as on the cards: "Works beautifully, inside and out" closed, "A full-featured Jellyfin client for iOS." open, "Transcoding, downloads, Seerr, Live TV and much more." over the film, "“Laptop” and “tent” mode ready" in laptop mode, and "Music on the front screen". The outro is "Your Jellyfin, everywhere." as on the other sets.
- The fish (panorama's `fish()` with a wagging tail), the bubbles and the sea come from `panorama.py`. They stay behind the footage except for bursts at the changeovers, so the app stays clear, as Apple asks.
- Takes were recorded with `xcrun simctl io <udid> recordVideo --codec=h264`. Every simulator was signed in to the demo server as `demo`, with the status bar at 9:41 and Live TV from `iptv_fixture.py`, and was driven with the simulator tool's taps and `touch_path` swipes.
  - iPhone: the iPhone 18 Pro Max simulator.
  - iPad: the iPad Pro 13-inch (M5) simulator, landscape with the sidebar open.
  - Duo: the "iPhone Duo" simulator, posed with the simulator tool's `set_posture` and `rotate`. Films were opened with the debug link (`aquarium://play/1056b7d34f0fa0b8ce635428e8b27f37` is Caminandes: Gran Dillama on the demo server), and the laptop controls were brought up with `notifyutil -p aquarium.debug.pause`.
- Folded, `duo_book()` rounds the inside half's fold-side corners to match the cover, or that half (dimmed black) pokes out past the closed Duo's corner curve.
- simctl only writes a frame when the screen changes, and it records scrolls at about 60 fps. So `clips` resamples to 60 fps before trimming and keeps 60 throughout. Resampling to 30 before a speed-up left fast scrolls at about 15 distinct frames a second, which was the stutter.
- Everything is composited at fractional pixel positions (`paste_f`), so slow drifts don't step.
- Player windows are cut where the controls stay up for the whole clip, so they never fade and come back: iPad 26.5–30.2 s of `livetv.mov`, Duo laptop 23.5–27.2 s of `laptop.mov`. It also turns the iPhone's landscape player and the Duo's laptop take upright ("ccw").
- Duo recording traps:
  - The inside screen records only with `--display=<its UUID>` (the 2007×2853 display in `simctl io <udid> enumerate`), and the front screen is the default.
  - Before a restart the default was the inside screen and `--display=1` hung. A killed recorder then left "Host recording is already in progress" until the Duo was shut down and booted again.
- No loading frames: every cut skips skeleton pages and blurred, half-loaded art (checked with six-frames-a-second contact sheets of every clip). Re-check after any re-cut.
- iPhone: the Downloads page still holds QA leftovers (the colour-bars test file and two failed 403 records), so the iPhone's download beat is a title's "Downloaded" badge.
- iPad: the download scene browses Home on the demo server, then downloads on the QA server, because the demo server refuses downloads with a 403.
  - The QA half was recorded in test mode, signed in as `qa-ipad` through the 8098 proxy: `SIMCTL_CHILD_AQUARIUM_TEST_SERVER/USER/PASSWORD` + `SIMCTL_CHILD_AQUARIUM_TEST_LINK=aquarium://item/d2847b0e574e522c98f4b0ac9807dd35` (Big Buck Bunny) + `-AquariumUITest YES -AquariumTestReset YES`. Its Downloads folder is empty.
  - `rate.txt` was set to 22000000 so the bar fills slowly, then emptied again.
  - The QA account's sidebar (its name and Fixture libraries) is kept out of shot.
  - `download.mov` and `dlqa2.mov` are the takes. Parts may carry their own speed as a fourth value.
  - The take stopped while Big Buck Bunny's poster was still fading in, so the scene ends on `dl-done.png`, a screenshot of the finished Downloads page held as a still. A part whose take ends in `.png` is looped.
- Apple TV (`tv`, 2026-11-30, main at d5b1789, Debug build):
  - Five 1280×720 cards under one-line captions, as the iPad set: Home's hero sliding from Night of the Living Dead to Sahara and down into Continue Watching, Night of the Living Dead's title page, the Live TV guide, the player on Caminandes: Llamigos (controls up, then the panel's Quality tab) and the Movies grid. Llamigos is played because it's the demo server's highest-bitrate source (1080p, 7.4 Mbps), so the Quality tab shows the whole ladder: Auto, Original, 1080p 16 and 10 Mbps, 720p 5 Mbps and 480p 2.5 Mbps. The old films are 480p sources and only offer Auto, Original and 480p; use Llamigos (or Gran Dillama) whenever a set shows the transcode choices. It was opened from Library › Movies (fourth poster), and `player.mov` in the takes is `player2.mov` from that session. tvOS has no Music or Downloads, so there are five scenes, not six. The outro reads "Your Jellyfin, on the big screen."
  - Recorded on the "Apple TV 4K (3rd generation) (at 1080p)" simulator (61296E02) with `xcrun simctl io <udid> recordVideo --codec=h264`, which works on tvOS, signed in to the demo server as `demo` (Quick Connect approved through the API with a demo token) and launched with the Live TV fixture's arguments.
  - Driven with the simulator tool's `press_key` (arrows, `return` for select). Its live panel refuses Apple TV, but the key presses work headless. In the player, `notifyutil -p aquarium.remote.select|playPause` and `aquarium.debug.tab.quality` brought up the controls and the Quality tab. To get back to Home, relaunch the app (no Menu key).
  - simctl stops writing frames once the screen is still, so a take can be shorter than the time it was recording; keep every cut inside the take's real length.
  - Settings was recorded too but left out: as a plain list it doesn't read on video.
- Only the trimmed clips are kept (about 51 MB in all), not the raw takes.
