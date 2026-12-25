# PhoneHelper

Drives the Aquarium that is **already installed** on a real phone: the shipped
build, the real account. It is a UI-test runner without an app of its own, so
Aquarium is not rebuilt, reinstalled or put in test mode. The suites in
`TESTING.md` do the opposite and are for simulators.

    ./phone build                      # once, and after changing Sources/
    ./phone snapshot                   # before a session: what is downloaded
    ./phone checked                    # every converted download and its check
    ./phone start
    ./phone do "play <item id>; pos; seek 240; until 280"
    ./phone stop
    ./phone package <item id>          # copy a download off (cable)
    ./phone log 30m                    # the phone's own log (cable, password)

`PHONE=<udid>` picks another phone or a simulator; the usual
phone's udid goes in `phone.udid` in the output folder below.
`WAIT=<seconds>` is how long `do` waits for its answer (90). Everything lands in
`~/Library/Application Support/AquariumQA/phone-helper`, outside iCloud: records
and packages hold the server's key.

Commands for `do`: `play`/`item <id>`, `pos`, `seek <s>`, `until <s>` (says so at
once if the player closes), `moves` (is the picture moving? prints the numbers),
`quality auto|downloaded|original|<bitrate>`, `close`, `download <id> <quality>`
(never replaces a copy), `across <s>` (plays over a place: longest still, and a
sheet of frames), `held <id> <s>` (Download menu held open while it comes down,
then one tap on Stop: only for a download the test began), `downloads`, `rows`, `tap <identifier>`, `label <text>`,
`names [filter]`, `shot <name>`, `home`, `activate`, `wait <s>`, `state`, `quit`.

## The tests, in order

On a build from c43e7a9 (2026-12-21) or later. `snapshot` and `checked`
first, and note the resume point of every title to be played.

1. **The update re-examines every download.** `checked` before updating; update,
   open the app with nothing playing and the server in reach, leave it in front
   until the striped bar goes; `checked` again. Every line goes from an older
   `check v…` to `check v5`, none `UNREAD`; those with `left` above 0 before are
   the ones to look at. A drifted conversion (dozens left) must not have dozens
   fetched again: it is left alone, or `MADE AGAIN` once. In `log`: "stretches
   there twice, cut out", "mended N of N", "downloading it again —".
2. **A title that closes the player part-way** (reported at 4:26; its id is in
   `titles.txt` in the output folder). `play <id>; seek 240; until 280`, streamed
   and downloaded; then the `finish:` line in `log`.
3. **Sound and picture across a cut.** For titles whose log line says a stretch
   was cut out, H.264 and HEVC, converted and Original quality: `play <id>;
   across <second>`. Look at the sheet for green or smeared frames; no still
   longer than a blink unless the shot itself is still. A person listens for the
   sound staying with the picture after it.
4. **The Download menu takes the first tap.** `download` something long, then
   `held <id> 12`: "first tap counted". Three times.
5. **Frozen picture leaving a download.** `play <id>; pos; quality <bitrate>;
   moves; quality original; moves; close`, several times and titles.
6. **A copy made again survives the server going.** Only if step 1 left a title
   saying "Part of the first copy was missing — downloading it again". Note
   `names <id>` on Downloads; Wi-Fi off by hand for a minute (the helper talks
   over the cable); `play <id>; moves; close` plays the old copy; Wi-Fi on, app in
   front: it goes on from where it was, not from 0%. Again with
   `tap downloads.pause`, twice.
7. **Six converted downloads while locked.** `download` six; `stop` (the helper
   keeps the phone awake); unplug, lock 15 min, look at the two cards; plug in;
   `log 30m`, `snapshot`. "time behind: awake" each minute, no "nothing ran for".

## HDR and filming the screen

XCUITest films the screen by default, and iOS counts that as the screen being
recorded: every HDR download then fails with "Cannot open" (-11868). That made
five good 4K HDR downloads look broken on 2026-12-21. `project.yml` asks for
screenshots instead of a film. Keep it so, and after any change to it check
that `avdl` says `captured false`.

`avopen <name>` opens a package pushed into the helper's Documents with
Apple's player. `avdl <folder>/master.m3u8` has iOS download a stream pushed to
Documents/www, opens it plain and then on a screen layer, the way the app does.
A package of the app's own can't be copied off the phone.

## Left to do

*Fallout* S2E8's last 5½ minutes may be silent (listen); tests 6 and 7 above;
and, on a build that has it, "HDR downloads and screen recording" in
`AquariumUITests/iPhone/MANUAL.md`.

Do Not Disturb on and Auto-Lock at Never for the session, and both put back
after. `front` checks that Aquarium is in front and touches nothing; `scroll`
moves a page.

## Traps

- A command that trips XCUITest ends that batch ("TRIPPED"); the helper starts
  itself again and takes the next one.
- XCUITest's wait for the app to go quiet is switched off (Home's hero never
  does), so a command must wait for what it needs.
- A release build has no `.testAnchor` elements: only names on real controls.
- Relaunching Aquarium under a running helper costs the next command a minute:
  open the app first, then `start`.
- `play` moves the resume point on the real server: note it first, put it back.
- `seek` can miss on an hour-long title, and `until` then waits for the rest of
  it, deaf to `stop`: end its xcodebuild by process id. The next `start` may
  obey the leftover `quit`; start it again.
- The app keeps its own place in a download: setting it on the server does not
  move it.
