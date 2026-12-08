# Plan

The build order, in milestones that unlock each other. Each issue below is filed on GitHub with the
same number; this file is where it started, and GitHub is where it lives.

The owner's words that started the project, 2026-12-07: "I'm thinking about creating iOS/MacOS app
for playing music from Plex", then, with the design done, "Now let's plan it."

## 1 · Foundations

The app builds, CI checks it, and there's demo data to build and test against.

### #1 · Set up the app project for iOS and macOS

Labels: release, enhancement

One multiplatform SwiftUI app target, `B-Sides`, in `App/`, using the local `BSidesKit` package
(docs/decisions.md → Native SwiftUI). Needs Xcode, which the owner installs first.

- [ ] Xcode project in `App/` with one target for iOS 26 and macOS 26, Swift 6 language mode, strict concurrency, warnings as errors
- [ ] Bundle id `com.silachev.bsides`; display name "B-Sides"
- [ ] The app launches on the iPhone simulator and on the Mac and shows a placeholder shelf screen
- [ ] `check` also builds the app for the iOS simulator and for macOS; AGENTS.md → Commands updated

### #2 · Run check in CI on every pull request

Labels: release, enhancement

- [ ] A GitHub Actions workflow on a macOS runner with an Xcode that has the iOS 26 SDK runs `check` on pull requests and on `master`
- [ ] The run fails on a failing test and on a warning
- [ ] Runner and Xcode version noted in AGENTS.md → Commands

### #3 · Demo library fixtures

Labels: plex, enhancement

Tests, previews and screenshots never use real Plex data (AGENTS.md → Ground rules).

- [ ] Made-up artists, albums and tracks (about 120 albums, with doubles, compilations, missing years and long titles) as Plex-shaped JSON in `BSidesKit`
- [ ] Generated covers for them: flat graphic art, no real album covers
- [ ] A fake Plex client in `BSidesKit` serves them, for tests and SwiftUI previews
- [ ] The fixtures' provenance is in the README's credits

### #4 · Number the design frames and draw the missing states

Labels: design, documentation

The design layer wants every frame numbered `N.M · Title` and every state drawn (docs/design.md).

- [ ] Every screen frame in `~/Graphics/audio-player.pen` is numbered `N.M · Title`
- [ ] New frames: sign in with Plex, choose a server, no music library, loading, couldn't reach the server, offline, settings
- [ ] Mac mini player and the CarPlay screens drawn
- [ ] docs/design.md lists the frames

## 2 · Plex core

Everything the app knows about the library and how it plays, in `BSidesKit`, tested against the
fixtures.

### #5 · Sign in with plex.tv

Labels: plex, enhancement

The PIN flow: the app gets a PIN from plex.tv, opens plex.tv's sign-in page, and polls until the
PIN carries a token.

- [ ] Sign in opens plex.tv in the system browser sheet, and the app picks up the token when the user approves
- [ ] The token and a per-install client identifier are stored in the Keychain only (on the Mac, in a credentials file since #103)
- [ ] Sign out removes the token and the cached library
- [ ] Tests cover the PIN states (waiting, approved, expired) against a fake plex.tv

### #6 · Find the servers and their music libraries

Labels: plex, enhancement

- [ ] Lists the user's servers from plex.tv, with each server's local, remote and relay connections
- [ ] Picks the fastest reachable connection (local first), and falls back when it stops answering
- [ ] Lists the music libraries; the user picks one, or several merged into one shelf
- [ ] The choice survives relaunches; a server that's offline says so in words

### #7 · Load and cache the library

Labels: plex, enhancement

- [ ] Loads albums, artists and tracks in pages, with progress
- [ ] Caches them on the device; the shelf opens from the cache without waiting for the network
- [ ] Refreshes only what changed since the last load
- [ ] Handles 10,000 albums: a test with generated data loads and sorts them within a set time

### #8 · Covers and spine colours

Labels: plex, shelf, enhancement

- [ ] Covers come from the server's photo transcoder at the size each view needs, cached on disk with a size cap
- [ ] Each album gets a spine colour: Plex's own cover colours when the server sends them, else the cover's dominant colour, computed once and cached
- [ ] Ink follows `SpineInk` (docs/design.md → The spine)
- [ ] A missing cover gets a generated one in the album's colour

### #9 · Play an album

Labels: playback, enhancement

- [ ] Plays tracks directly when the format allows (FLAC, ALAC, AAC, MP3), else asks the server to transcode
- [ ] Gapless between tracks of an album
- [ ] Keeps playing in the background and with the screen locked; lock screen and Control Center show the track and control it; headphone and AirPods controls work
- [ ] AirPlay works from the system picker

### #10 · The queue: next up, then the rest

Labels: playback, enhancement

A two-tier queue: tracks the user adds play first, then the album or list the music came from.

- [ ] "Play next" and "Add to queue" go to the first tier; the source continues after it
- [ ] Reorder and remove in both tiers
- [ ] The queue and the position survive a relaunch
- [ ] Tests cover adding, reordering, skipping and the end of the source

### #11 · Tell Plex what's playing

Labels: plex, playback, enhancement

- [ ] Sends timeline updates while playing, so Plex shows the session and resumes it
- [ ] Marks a track played when it ends, so play counts and "recently played" stay right
- [ ] Rating an album or a track writes it back to Plex
- [ ] Works offline: updates wait and are sent when the server is back

## 3 · The shelf

The signature screen (docs/design.md → The shelf).

### #12 · Shelf geometry in BSidesKit

Labels: shelf, enhancement

- [ ] A pure function gives each record's scale, position, spine width and cover angle from the middle record's height and its distance from the middle, using the numbers in docs/design.md
- [ ] Tests named after each rule: the middle stands spine-on, covers turn toward the middle, records shrink outward, outer covers pass behind inner spines
- [ ] Positions between two records (mid-swipe) interpolate smoothly

### #13 · The shelf view

Labels: shelf, ui, enhancement

Frames: `02 Shelf`, `03 Shelf · landscape` (#4 numbers them).

- [ ] SwiftUI view that draws the records from #12 with their covers and spines
- [ ] Swipe rolls the shelf with momentum and snaps a record into the middle
- [ ] Portrait and landscape layouts match the design
- [ ] Smooth with 1,000+ albums: only the visible records are built; no dropped frames on the owner's iPhone while swiping

### #14 · Sorts and the A–Z index

Labels: shelf, ui, enhancement

- [ ] Sorts: A–Z by artist (ignoring "The"), year, date added, plays, colour
- [ ] Letters under the spines in landscape; the A–Z bar in portrait and on the Mac jumps to the first album of an initial
- [ ] The sort is remembered

### #15 · Turn and open a record

Labels: shelf, ui, enhancement

- [ ] Tapping the middle spine turns the record to face you, with the album's title and actions
- [ ] Tapping it again opens the album
- [ ] Play from the turned record
- [ ] VoiceOver reads each record as "Artist, Album, Year" and swipes record by record; Reduce Motion replaces the turn with a fade

## 4 · iPhone screens

### #16 · Liquid Glass tab bar and mini player

Labels: ui, enhancement

- [ ] A floating tab bar (Listen, Shelf, Offline) with a separate search button, using the system's Liquid Glass
- [ ] The mini player sits above it as the tab bar's accessory, and opens Now Playing
- [ ] Content fades out under the controls; glass only on controls (docs/design.md → Liquid Glass)

### #17 · Listen

Labels: ui, enhancement

Frame: `01 Listen`.

- [ ] Sections from the library: continue listening, recently added, rediscover (albums not played in a long time), most played
- [ ] Each section scrolls sideways and opens albums

### #18 · Album

Labels: ui, enhancement

Frame: `04 Album`.

- [ ] Cover, title, artist, year, format, the tracks with durations, and play, shuffle and queue actions
- [ ] Discs are grouped for multi-disc albums
- [ ] The accent takes the album's colour

### #19 · Now Playing and Up Next

Labels: ui, playback, enhancement

Frames: `05 Now Playing`, `06 Up Next`.

- [ ] Now Playing: the cover, the scrubber, the controls, AirPlay and the queue button
- [ ] Up Next shows the two tiers from #10, reorderable

### #20 · Lyrics

Labels: ui, plex, enhancement

Frame: `07 Lyrics · dark`.

- [ ] Shows lyrics from Plex when the server has them, following the song when they're timed
- [ ] Says so in words when a track has none

### #21 · Artist and Search

Labels: ui, enhancement

Frames: `08 Artist`, `09 Search · browse`.

- [ ] Artist: photo, albums as a small shelf, singles and appearances
- [ ] Search across artists, albums and tracks as you type, from the cache first
- [ ] Browse by genre and mood when the search field is empty

## 5 · Mac

### #22 · The Mac window

Labels: mac, ui, enhancement

Frame: `Mac · Shelf`.

- [ ] A sidebar (Listen, Shelf, Offline, playlists), the shelf in the main area and an inspector for the selected album
- [ ] Hovering a spine shows the album; Space plays, arrow keys roll the shelf, ⌘F searches
- [ ] Menu commands for playback with standard shortcuts, and media keys
- [ ] A mini player window

## 6 · Offline

### #23 · Downloads

Labels: offline, enhancement

- [ ] Download an album or a playlist; the Offline tab lists them with their size
- [ ] A storage limit, and keep recently played albums automatically within it
- [ ] Downloads play with no network, and survive app updates (AGENTS.md → Ground rules)

## 7 · TestFlight

### #24 · Signing and the archive

Labels: release, enhancement

Needs the owner's Apple Developer Program membership (docs/decisions.md → TestFlight first).

- [ ] Signing set up for iOS and macOS with the owner's team; certificates and keys stay out of the repo
- [ ] `build` archives both apps; AGENTS.md → Commands updated

### #25 · Ship to TestFlight from CI

Labels: release, enhancement

- [ ] A workflow uploads both builds to TestFlight from `master`, with an App Store Connect API key kept in GitHub secrets
- [ ] Build numbers rise on every upload
- [ ] `live` confirms the new build is on TestFlight; the card's Live row updated

## 8 · Docs and landing page

### #26 · README

Labels: documentation

- [ ] What B-Sides is, with a screenshot from demo data
- [ ] How to build and run it
- [ ] The licence, the contributor agreement, the credits (fonts, the demo covers) and what the GPL doesn't cover: the name and the icon

### #27 · Scripted screenshots

Labels: documentation, release

- [ ] `shots` renders the main screens from the demo fixtures at fixed sizes for iPhone and Mac, in light and dark
- [ ] It fails on any other size (AGENTS.md → Public)

### #28 · Landing page at bsides.silachev.com

Labels: documentation, release

- [ ] A one-page site on GitHub Pages with the screenshots from #27 and a TestFlight or App Store link
- [ ] A privacy page: the app collects nothing and talks only to Plex
- [ ] The owner adds the DNS record; `live` checks the page

## 9 · App Store

### #29 · Decide what the in-app purchases sell

Labels: release, documentation

The owner decides anything that costs money (AGENTS.md → Core). Options to weigh: a one-time
unlock (offline, the Mac app, CarPlay), a subscription, or a tip jar with everything free.

- [ ] The owner's decision and its words in docs/decisions.md

### #30 · In-app purchases

Labels: release, enhancement

- [ ] StoreKit 2 purchases as #29 decided, shared between iPhone and Mac
- [ ] Restore purchases; the app works offline after a purchase
- [ ] Tests with a StoreKit configuration file

### #31 · CarPlay

Labels: playback, enhancement

- [ ] The owner requests Apple's CarPlay audio entitlement
- [ ] Listen, the library and Now Playing in CarPlay's audio templates

### #32 · Accessibility and polish

Labels: ui, enhancement

- [ ] VoiceOver through every screen; Dynamic Type up to the largest size; Reduce Motion and Reduce Transparency respected
- [ ] Text contrast at least 4.5:1, spines included
- [ ] Loading, empty, offline and error states use the frames from #4

### #33 · App Store listing and review

Labels: release, documentation

- [ ] Privacy label: data not collected
- [ ] Screenshots from #27 and the listing text
- [ ] A demo Plex server with demo music for App Review, since reviewers can't use the owner's
- [ ] Submitted, and the card's Live row updated when it's out
