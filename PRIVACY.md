# Aquarium Privacy Policy

_Last updated: 18 December 2026_

Aquarium is a client application for Jellyfin media servers, available for
iPhone, iPad, Mac, Apple TV and Apple Watch. This policy describes what the app
does with your information. The short version: **the developer collects
nothing.**

## What the app stores on your device

- **Your server address, user name and session details**, so you stay signed
  in between launches.
- **Your access token** for that server, in the device's system keychain.
- **If you connect a Seerr server** (optional, in Settings): its address and
  the session it gave you, in the same keychain. No password is stored.
- **A random identifier for this device**, in the keychain, so your server
  lists it as one device. It is not your device's serial number or
  advertising identifier, and it is not shared with your other devices.
- **Your settings** (playback quality, subtitle preferences, theme, and so on).
- **Downloads** you have chosen to keep for offline viewing, together with
  your playback position for them.
- **A copy of your library's titles and artwork**, so the app opens quickly
  and works offline. On iPhone, iPad and Mac, film, show and episode titles
  are also added to the device's own Spotlight search.

All of this stays on the device, except as described under "What the app sends,
and to whom" below. Signing out deletes the session and token and stops any
downloads in progress. Deleting the app removes its settings, downloads and
library copy. The system can keep keychain items after an app is deleted, so
sign out first if you want the token gone; the random device identifier may
remain.

## Camera and microphone

On iPhone and iPad, Aquarium can measure how far the sound lags the picture on
your Apple TV (Settings, Audio, Measure Apple TV sync). Only while you run that
measurement, it uses the camera and microphone to time a flash against a beep.
The picture and sound are analysed on the device as they arrive. They are not
recorded, saved or sent anywhere. The app asks for permission first, and
everything else works without it.

## What the app sends, and to whom

Aquarium talks to **the Jellyfin server you entered at sign-in** and, only if
you set them up, **a Seerr server** and **a Live TV playlist and guide** of
your own. It sends the Jellyfin server your sign-in credentials, requests for
your library and media, and playback progress (so the server can show what you
have watched). If you are an administrator and use the server dashboard, the
changes you make there go to that server too. What the server does with this
information is governed by whoever operates it — usually you.

A Seerr server takes requests for films and shows the library doesn't have.
Aquarium signs in to it with your Jellyfin account (by approving a one-time
Quick Connect code, or with your Jellyfin user name and password if the server
has no Quick Connect), or with the email and password of a Seerr account if you
choose that (sent once to your Seerr server and not kept), and sends it your
searches, the requests you make, and requests for the posters of the titles it
lists. Posters are fetched through the Seerr server itself, not from the film
database it draws on, so no other party hears from your device. As with
Jellyfin, what that server does with this information is governed by whoever
operates it.

If you add your own Live TV playlist or guide, Aquarium fetches them, and the
channels and channel logos they list, from the addresses they give. Whoever
runs those addresses sees the request, as with any web address you open.

**Watching together.** SharePlay uses Apple's FaceTime. The others in the
session receive the title you are watching, its identifier on your server, your
Jellyfin user name and your saved position in the title. Each person streams
from their own server. SyncPlay goes through your Jellyfin server, which shares
the group's playback with its members.

**Apple Watch.** Your iPhone passes the watch what it needs to sign in, and the
music and audiobooks you send to it. The watch then talks to your Jellyfin
server directly or through the iPhone.

**Trailers.** Opening a trailer that lives on the web hands its address to
YouTube's app or your browser, and that service's own privacy policy applies.

If you have iCloud enabled, the app synchronises between **your own devices**:
your settings (including smart playlists), your server address and user name,
and the addresses of any Live TV playlist and guide you entered (through
Apple's iCloud Key-Value Store), and your access token (through iCloud
Keychain, so it is end-to-end encrypted by Apple). None of this is visible to
the developer. Apple's privacy policy applies to that transport, and turning
iCloud off for the app stops it.

Aquarium has **no server of its own**. It contains **no analytics, no crash
reporting, no advertising, and no tracking**. The developer receives no
information from the app itself, and the app gives no way to see who uses it or
how. (Apple offers developers its own App Store and TestFlight statistics,
under Apple's privacy policy and your device's settings.)

You can save a diagnostic log in Settings. It names your downloads and may name
your server. It stays on your device unless you choose to share it.

## Third parties

The app includes no third-party analytics, advertising or tracking code. It
plays some video with open-source software (mpv and FFmpeg), which runs on your
device and sends nothing to its authors.

## Children

The app does not knowingly collect information from anyone, of any age.

## Changes

If this policy changes, the new version will be published at the same address
with an updated date.

## Contact

Questions about this policy can be sent to the support address listed on the
App Store page.
