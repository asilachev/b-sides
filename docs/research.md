# Research

What exists, and why B-Sides is built the way it is. Each claim says where it comes from.

## Why build our own

From the owner's design research on 2026-12-07: the Plex players for iPhone and Mac show a library
as lists and grids, and none lets you browse albums the way you'd flip through records. The
research itself stays in the design file, outside the repo (docs/design.md → The design file).

## Stack

- **SwiftUI, one multiplatform target (chosen).** iOS 26 brought Liquid Glass to SwiftUI, and the
  same code gives the Mac a native sidebar, toolbar and menus. AVFoundation plays FLAC, ALAC, AAC
  and MP3, so most Plex libraries can be played directly without transcoding.
- **Mac Catalyst:** the Mac gets an iPad app's controls and keyboard behaviour.
- **React Native, Flutter:** no real Liquid Glass, and audio, CarPlay and the lock screen go
  through plugins.

**Tooling, checked 2026-12-07:** Xcode 27.2 (Swift 6.4.2) with the iOS 27.2 simulators, on the
owner's Mac and on CI (#1, #2). The command-line tools alone ran `swift test` only with a
workaround for Swift Testing's macro plugin, and can't build the app.

## Plex API

Checked 2026-12-07 by reading, not yet against a real server (#3). Sources: Plex's official Media
Server API docs (developer.plex.tv/pms, API 1.2.5, with its OpenAPI spec), the community OpenAPI
spec for plex.tv (github.com/LukeHagar/plex-api-spec) and the python-plexapi client
(github.com/pkkid/python-plexapi). Confidence: high where the official docs show it, medium where
only a client does.

- **Every request** carries `X-Plex-Client-Identifier` (one per install), `X-Plex-Product`,
  `X-Plex-Version`, `X-Plex-Platform`, `X-Plex-Device` and the token, as headers or in the query
  string (how the player and images send them). `Accept: application/json`, or Plex answers XML.
  While a server starts up it answers 503 with `Retry-After`.
- **Sign-in (#5):** the PIN flow still works: `POST plex.tv/api/v2/pins?strong=true`, open
  `app.plex.tv/auth#?clientID=…&code=…`, poll `GET /api/v2/pins/{id}` until `authToken` appears.
  Plex recommends JWT device auth for new apps (an Ed25519 key, 7-day tokens), but doesn't require
  it yet.
- **Servers (#6):** `clients.plex.tv/api/v2/resources?includeHttps=1&includeRelay=1` lists devices;
  servers have `server` in `provides`, their own `accessToken`, and local, remote and relay
  connections.
- **Music (#7):** sections of type `artist`; artists, albums and tracks are types 8, 9 and 10 under
  `/library/sections/{id}/all`. Pages use `X-Plex-Container-Start` and `-Size`, and a server may
  send more or fewer items than asked, so paging stops on `totalSize`. `ratingKey` is an opaque
  string. `updatedAt>>=` finds what changed but not what was deleted, so a full sweep is still
  needed now and then.
- **Covers (#8):** `thumb` is the cover (`art` is often the artist's); `/photo/:/transcode` resizes
  it. `UltraBlurColors` gives four corner colours, sometimes as a list of one. The `thumb` path
  (`/library/metadata/<key>/thumb/<time>`) ends in a timestamp that changes when the art does, so
  `CoverCache` keys covers by it (#8); fairly sure, from the paths Plex's API documentation shows,
  still to check on a real server.
- **Playback (#9, #11):** direct play is `Part.key` plus the token; the universal transcoder is only
  for formats the system can't play. `/:/timeline` every 10 s and on every change, `/:/scrobble`
  when a track ends, `/:/rate` with 0–10. Remote music playback needs no Plex Pass.
- **Loudness levels (#79),** for the seekprint. Checked 2026-12-08 by reading, not against a real
  server. Plex's own docs say little, so most of this comes from clients and from people who
  probed real servers:
  - **Request** (high confidence): `GET /library/streams/{id}/levels?subsample=N`, where `id` is
    the audio `Stream`'s (`streamType` 2) under the track's `Media` → `Part`. `subsample` is how
    many points come back; without it, one per 100 ms. Sources: python-plexapi
    `AudioStream.levels()` (`plexapi/media.py`, whose test expects 32 back for `subSample=32`);
    the plexjs SDK generated from Plex's spec (`getStreamLevels`, "Subsample result down to
    return only the provided number of samples"); the Ensemble and Hibiki clients.
  - **Answer** (high confidence on the shape): `{"MediaContainer":{"size":128,
    "totalSamples":"1935","Level":[{"v":-20.1},…]}}`, `v` in dB ("the level in db", plexjs;
    Hibiki also takes it as a string, so `PlexServerLibrary` does too). Medium confidence on the
    units: one reverse-engineered write-up (github.com/milescoviello/music, `docs/SONIC.md`)
    measured BS.1770 momentary loudness every 100 ms with a floor near −40, and Plexamp asking
    for 128 points. `Seekprint` scales each track between its loudest moment and 30 dB below it.
  - **A track without analysis** (medium-high confidence): **404**. A server reimplementation's
    tests (debridmediamanager/rex, `tests/test_music_loudness.py`) and the Ensemble client treat
    it so; an empty container is handled the same way, though no source shows one. The audio
    `Stream` of an analysed track carries `loudness`, `gain`, `peak` and `lra`; B-Sides asks
    anyway and takes the 404, so a server that leaves those out still gets a seekprint.
  - **What decides it** (medium confidence, Plex forum threads): the library's "Analyze audio
    tracks for loudness" setting, not Sonic Analysis (which needs Plex Pass); the analysis runs
    in the server's maintenance window, so new tracks often have none yet. No source says
    loudness analysis needs Plex Pass, nor gives a minimum server version or a limit on
    `subsample`.
  - **What B-Sides does:** two requests per track the first time (the track, for its stream's id,
    since an album's track list doesn't always carry streams; then the levels with
    `subsample=128`), kept in `Caches/B-Sides/Levels/<server>` (`TrackLevelsCache`) and removed
    at sign-out. A 404 is remembered until the app quits, so the next launch asks again; without
    levels, the plain scrubber shows.
- **Format and rating (#78).** Checked 2026-12-08 by reading, not against a real server; medium
  confidence. The audio `Stream` (`streamType` 2) under `Media` → `Part` carries `codec`,
  `bitDepth` (lossless files), `samplingRate`, `channels` and `bitrate` (kbps); python-plexapi's
  `AudioStream` reads the same names (`plexapi/media.py`). `Media` has `audioCodec`, `container`
  and `bitrate` even in an album's track list, the stream only in the track's own metadata
  (`/library/metadata/{key}`), so `TrackDetailsStore` asks for that once per track shown, and the
  badge falls back to the `Media`'s codec and bitrate. Some servers send numbers as strings; they
  decode either way. A track's `userRating` is 0–10 (five stars, 2 a star), set with `/:/rate`
  (above); -1 clears it.
- **Lyrics (#80).** Checked 2026-12-08 by reading, not against a real server; medium confidence
  for the plain file, low for the XML. Sources:
  - Plex's OpenAPI (developer.plex.tv, `Stream.streamType`): "`1` for video, `2` for audio, `3`
    for subtitles, `4` for lyrics", and "Get a stream", `GET /library/streams/{streamId}.{ext}`
    with an optional `format` query.
  - python-plexapi's `LyricStream` (`plexapi/media.py`): `format` (such as `lrc`), `minLines`,
    `provider` and `timed`; a stream's `key` is `/library/streams/<id>`.
  - Plex's support article on lyrics and its forums: sidecar `.lrc` (timed) and `.txt` (plain)
    files next to the track are read by the server; only simple LRC, one stamp per line, is
    supported; LyricFind's lyrics come with Plex Pass and live on the server, not in a file.
  - Forum threads on Plexamp show it asking `/library/streams/{id}?format=xml`, answered with
    `Line` elements holding `startOffset` (milliseconds) and `Span` text, and some 404 reports
    for it. The exact shape isn't documented.

  What B-Sides does (`PlexServerLibrary.lyrics(stream:)`, `Lyrics.parse`): the track's own
  metadata (already fetched for the format badge, #78) names its lyrics stream, timed before
  plain. B-Sides asks `/library/streams/{id}` for the file as it is, and if the server answers
  anything but text (an error status), asks again with `format=xml`. `Lyrics.parse` reads LRC
  (several stamps on a line, `[offset:]`, Enhanced LRC's word stamps dropped), plain text, and
  the XML. To check on a real server: that the plain request returns the sidecar's text, and
  what LyricFind's lyrics return to each request.
- **About (#80).** An album's and an artist's `summary` come with their own metadata
  (`/library/metadata/{key}`); B-Sides reads it when the About tab opens (`PlexSummary`), so the
  library cache's format doesn't change. Compilations' "Various Artists" usually has none.
- **Genres and styles (#107).** Albums carry `Genre` and `Style` tags, `[{"tag":"Trip Hop"}]`,
  as they carry `Genre`; python-plexapi reads both from an album (`Album.styles`). Medium
  confidence that a section's album list sends styles at all: B-Sides' own sweep leaves out
  `Genre,Style,Mood` with `excludeElements`, so they are there to leave out, but a Plex forum
  thread says list answers send only the first few tags of each kind. The cache keeps whatever
  comes (schema version 2); to check on a real server.
- **Stations (#107).** Checked 2026-12-08 by reading; Plex's own API docs (developer.plex.tv/pms)
  don't describe stations, so all of this comes from clients:
  - **The list** (high confidence): `GET /hubs/sections/{id}?includeStations=1` answers the
    section's hubs; the stations are the items of the hub whose `context` is
    `hub.music.stations` (python-plexapi `MusicSection.stations()`, `plexapi/library.py`) or
    whose `hubIdentifier` is `music.stations` (a pull request to the Sillon client tested on a real
    Plex Pass server, github.com/Wifsimster/sillon/pull/14, which found Library Radio, Deep Cuts
    Radio, Time Travel Radio and Random Album Radio). Each has a `key` such as
    `/library/sections/5/stations/1` (also in a Plexamp log on forums.plex.tv, "Plexamp couldn't
    start playback", t/656577) and a `title`; they are `"type":"playlist"`, `"radio":true`.
  - **Playing one** (high confidence on the request, medium on the details): `POST /playQueues`
    with `type=audio` and `uri=server://{machineIdentifier}/com.plexapp.plugins.library{key}`
    (python-plexapi `PlayQueue.create`/`fromStationKey`; the Sillon pull request; the forum log).
    The server makes the queue; its first answer held about 20 tracks of a 460-track Library
    Radio queue (Sillon), so `GET /playQueues/{playQueueID}?window=N` asks for more. B-Sides asks
    for 200 and plays them as a plain queue: no further requests, nothing written to the library.
  - **When it fails** (medium confidence): the forum log shows a station's queue coming back empty
    when the server lacks the data it needs; B-Sides then says it couldn't start. Whether stations
    need Plex Pass isn't documented; the Sillon test ran on a Plex Pass server.
  - **Left out:** artist radio. python-plexapi finds it in
    `/library/metadata/{artist}?includeStations=1` under `Stations`, with a key like
    `/library/metadata/12855/station/<uuid>?type=10`, but no source shows the JSON's shape, and it
    depends on Plex's popular-tracks and Sonic data. Genre and mood stations: the forum log shows a
    mood station that generated 0 tracks, and no client documents how they're listed. Both wait
    for a check against a real server (#119, #120).
- **Playlists (#127).** Checked 2026-12-08 by reading, not against a real server. Sources:
  python-plexapi `PlexServer.playlists()` (`plexapi/server.py`) and `Playlist`
  (`plexapi/playlist.py`). B-Sides only reads them (AGENTS.md → Ground rules); the `POST`,
  `PUT` and `DELETE` requests that make and change playlists are not used.
  - **The list** (high confidence): `GET /playlists?playlistType=audio`, a `MediaContainer` of
    `Metadata` items with `ratingKey`, `key` (`/playlists/{id}/items`), `title`, `smart`,
    `playlistType`, `leafCount`, `duration` (ms) and `composite` (a cover drawn from the items).
    python-plexapi casts `smart` to a boolean from XML's `"1"`; JSON sends `true` or `false`, and
    `PlexPlaylist` reads all three. `sectionID` filters to one library; B-Sides lists the
    server's audio playlists unfiltered, since a playlist may mix sections.
  - **The items** (high confidence on the request, medium on paging): `GET /playlists/{id}/items`
    answers tracks as `/library/sections/{id}/all` does; `PlexServerLibrary` pages them with
    `X-Plex-Container-Start` and `-Size` (500), stopping on `totalSize`, as the library lists.
    For a smart playlist the server works the items out when asked, so Plex's smart playlists list
    and play like plain ones.
  - **Moods** (medium confidence): albums carry `Mood` tags as they carry `Style`
    (`[{"tag":"Wistful"}]`), and list answers may send only the first few or none, like styles.
    The cache keeps whatever comes; #126 fetches every album's details.
  - **Why local smart playlists, not Plex's** (#127): making a Plex smart playlist means
    `POST /playlists?smart=1&uri=…` with a filter URI, a write to the server, which the ground
    rules forbid; and its filters can't see what only the device knows. Apple's Music app is the
    model for the rules (match all or any, a limit, an order, live updating); Plexamp has no
    rule editor of its own.
- **Terms:** no developer key or registration. Plex's trademark rules allow "B-Sides" (even "for
  Plex" after it) but not "Plex" in the app's name or its icons.
- **To check on a real server:** whether album lists include `UltraBlurColors`, which field holds
  the disc number (`parentIndex` or `absoluteIndex`), and how long a PIN lasts.

## Licence

The owner wants a public repo and in-app purchases (docs/decisions.md). General understanding,
not legal advice:

| Licence | Others may | Fits |
| --- | --- | --- |
| GPLv3 (chosen) | Use and change the code, and share changes under GPLv3. They can't publish a copy on the App Store, whose terms conflict with the GPL; only the copyright holder can | Open source and sellable by the owner alone |
| FSL | Read and run the code; not sell a competing copy for two years, after which each version turns MIT | Public, but not open source |
| MIT | Anything, including selling a copy with paid features unlocked | Open, with no protection |
| None (all rights reserved) | Nothing | Needs a private repo for a portfolio to make sense |

Sources: the VLC removal from the App Store in January 2011 over GPL terms; Ice Cubes (AGPLv3), an
open-source app listed on the App Store by its author.

## Name

Checked against the iTunes Search API (iPhone and Mac apps, US store) on 2026-12-07:

| Name | Taken by |
| --- | --- |
| B-Sides (chosen) | BSides Bratislava (a conference app); close: B Sides Media and BsideApp (music) |
| Side Two, Test Pressing, Rarities, Backed With | nobody |
| Spines, Sidelong, Edgewise, Innersleeve, Sleevenote | no music app (set aside: they describe the look) |
| Gatefold, Sleeve, Side B, Flipside, Riffle, Longplay, Deep Cut, Listening Room, LinerNotes, Crate | music apps |

## Plex sign-in

What #5 built on top of Plex API → Sign-in, from the same sources:

- **PIN flow first, JWT later (#39).** Plex calls the PIN flow legacy but still documents and
  supports it, so B-Sides ships it and keeps the token behind `CredentialsStore`, where a
  refreshing 7-day JWT fits later. High confidence: Plex's own docs.
- **A PIN's lifetime isn't documented,** so B-Sides counts it from the response's `expiresIn` on
  the device clock, and a 404 for the PIN also means it expired.
- **Only a 401 from `GET plex.tv/api/v2/user`** means a stored token is invalid; any other answer,
  or none, keeps the user signed in. High confidence: Plex's own docs.
- **plex.tv rate-limits sign-in** with no published numbers, so a `429` while polling doubles the
  wait, up to 30 seconds. Medium confidence: the community OpenAPI spec.

## Plex servers

What #6 built on top of Plex API → Servers, from the same sources:

- **Each server has its own `accessToken`;** requests to a server use it, not the plex.tv token.
  On a shared server it differs. High confidence: Plex's own docs.
- **Connection order:** local before remote before relay ("relay should only be used as a last
  resort as bandwidth on relay connections is limited", Plex's docs), then https before http,
  then IPv4 before IPv6 (python-plexapi's order). B-Sides probes every candidate at once with
  `GET /identity`, checks `machineIdentifier`, and takes the best-ranked one that answers, not the
  first to answer. Medium confidence for the order beyond Plex's sentence.
- **Plain http on the LAN:** python-plexapi also tries `http://address:port` for each https
  `plex.direct` address, because routers with DNS rebinding protection block `plex.direct` names
  that point at private addresses. B-Sides does so for local connections unless `httpsRequired`;
  the app needs an App Transport Security exception for it (#48). Medium confidence.
- **Starting up:** a server that is starting or migrating its database answers every request
  with `503` and `Retry-After` (Plex's docs → Maintenance), so B-Sides says it's starting up
  rather than offline. High confidence.
- **Not yet checked on a real server:** the resources list's exact fields, `/identity` over each
  kind of connection, and whether `Retry-After` is ever an HTTP date (B-Sides reads seconds only).

## Mac shortcuts

Checked 2026-12-08 for #96, by reading Apple's pages; confidence high for what they list.

- **The Mac's Music app** (Apple Support, "Keyboard shortcuts in Music on Mac",
  support.apple.com/guide/music/mus1019): Space plays or pauses; Return plays the selected song
  from its start; ⌘L shows the current song; ⌘↑ and ⌘↓ change the volume; ⌥⌘← and ⌥⌘→ move
  within a song; ⌘F selects the search field; ⌥⌘M or ⇧⌘M opens the MiniPlayer; ⌥⌘U shows the
  queue. Checked again 2026-12-08 for #77: the page names no shortcut for shuffle or repeat
  (only ⌥Space, Genius Shuffle), nor for lyrics or ratings. Its Controls menu lists Next and Previous as ⌘→ and ⌘←, while the page names plain →
  and ←, which in a list move the selection. It names no shortcut for the sidebar or lyrics.
- **Apple's Human Interface Guidelines → Keyboards**
  (developer.apple.com/design/human-interface-guidelines/keyboards): ⌘F opens find, ⌥⌘F jumps to
  the search field, ⌘I shows an info window, ⌥⌘I an inspector, ⌥⌘M minimizes all windows,
  ⌥⌘T shows or hides a toolbar, ⌃⌘F enters full screen. For custom shortcuts: prefer ⌘, use Shift
  as a secondary modifier, Option sparingly for less-common commands, and avoid Control, which
  the system uses.
- **SwiftUI's own commands** (`SidebarCommands`, `InspectorCommands`) use ⌃⌘S and ⌃⌘I, which go
  against the HIG's advice on Control; B-Sides leaves them out and puts its own ⌥⌘S and ⌥⌘I in
  the View menu.

- **Finder's views** (Apple Support, "Mac keyboard shortcuts", support.apple.com/102650, checked
  2026-12-08 for #108): ⌘1 icons, ⌘2 list, ⌘3 columns, ⌘4 gallery. The Music app's shortcut page
  names none for its views (⌘J opens View Options), so B-Sides follows Finder: ⌘1 the shelf, ⌘2 the
  grid, ⌘3 the list. Confidence high; neither page reserves ⌘ with a digit.

**Chosen** (docs/design.md → On the Mac → Keys): plain keys act on the shelf (←, →, Return,
Space), ⌘ with an arrow controls playback, ⌘ with a letter goes somewhere (⌘F, ⌘L), and ⌥⌘ with
a letter opens and closes a pane (⌥⌘S, ⌥⌘I). Ruled out: ⌥⌘M for the mini player, which the HIG
gives to Minimize All, so it keeps Music's other shortcut, ⇧⌘M; plain ← and → for the next and
previous track, as Music's page has it, because on the shelf they roll the records.

## Audio cache

For #128, 2026-12-08: how to keep the tracks that play on disk, so they replay without the
network and play when the server can't be reached.

- **`AVAssetDownloadURLSession`** downloads HLS for offline playback (Apple's documentation and
  WWDC sessions on offline HLS). Its tasks take an HLS asset, not a plain file. B-Sides streams
  FLAC, ALAC, AAC and MP3 as files, and HLS only from the transcoder, so it doesn't fit. High
  confidence on the HLS scope; Apple's page didn't render its overview when fetched, so this is
  from Apple's sample code and WWDC, not today's text.
- **`AVAssetResourceLoaderDelegate`** with a custom URL scheme (`bsides-cache://…`) lets the app
  answer AVPlayer's byte-range requests itself, writing what it fetches to disk as it goes:
  progressive caching, one fetch per track. Sources: Apple Developer Forums thread 113063 (http
  and https never reach the delegate, so the scheme must be custom); ZPlayerCacher
  (github.com/ZhgChgLi/ZPlayerCacher) and DVAssetLoaderDelegate (github.com/vdugnist/DVAssetLoaderDelegate),
  open-source loaders; a CodeProject article, "Audio streaming and caching in iOS". The pitfalls
  they report: the content-information request needs the file's type and length up front, seeks
  ahead of what's fetched need their own range requests and bookkeeping of the gaps, and HLS
  through the delegate fails with CoreMediaErrorDomain -12881 (Forums thread 796631). Medium
  confidence: forum posts and third-party code, not Apple's guide.
- **Download-then-play:** stream as before and fetch the whole file beside it with `URLSession`,
  then play from disk once it's whole. It costs a second download of the first play of a track
  (the next tracks are fetched ahead, so they play from disk the first time), but it needs no
  player changes, gapless playback stays AVFoundation's own, and it shares one store with
  downloads (#23). Plain `URLSession` download tasks work in a background session on iOS too.

**Chosen:** download-then-play, for now (docs/design.md → Offline). Progressive caching through
the resource loader would save the second fetch: #131, to try once the cache has run against a
real server. Transcoded tracks aren't kept yet (#132).

**Fetches are serial** (#186, 2026-12-08). Against the owner's server, a lossless library
(40–220 MB a file) failed to play: the server answered `HTTP 503` and reset the player's own
stream (`-1005`, a strict content length check that got 2.6 MB of 213 MB). Each un-cached play
had started three whole-file fetches beside the stream, the playing track's and the next two, on
`URLSession.shared`, and nothing stopped the fetches of tracks the listener skipped past, so a few
skips piled up more. Plex Media Server doesn't document a per-client limit; the 503s are what it
did, so this is high confidence on the cause, low on the server's exact rule. Now:

- `CachingTrackSource` fetches one file at a time, on its own session
  (`URLSessionAudioFetcher.audioCache`, one connection per host, no `URLCache`), so the cache adds
  at most one request beside the player's and never queues ahead of the library's.
- The app follows the queue (`follow(playing:upcoming:)`): the playing track's copy comes first,
  the next `prefetchCount` tracks after it, and a fetch for any other track is cancelled when the
  queue moves.
- A failed fetch waits 15 s, doubling to at most ten minutes, before the next try, four tries in
  all; a 503, a 429 or a lost connection logs at notice level, not as an error.
- Downloads (#23) keep their own fetcher, one track at a time across albums, and a skip never
  stops them.

Playing from the copy as it downloads, one request instead of two, is #131.

**Downloads** (#23) use the same store and a background `URLSession` on the iPhone
(`URLSessionConfiguration.background(withIdentifier:)`, Apple's "Downloading files in the
background"): the system carries the transfer on while the app is suspended and wakes the app
through `application(_:handleEventsForBackgroundURLSession:completionHandler:)`. Background
sessions take delegate callbacks only, not the async `download(from:)`, and the finished file must
be moved before the delegate method returns. High confidence; from Apple's documentation as
remembered, not re-read for this change. Not yet tried on a device.

## Token in a header

For #187, 2026-12-08: the Plex token rode in the stream URL's query (`?X-Plex-Token=…`), and
when a stream or a fetch failed, Apple's networking logged the URL in its own lines
(`NSErrorFailingURLStringKey`), which `PlexToken.redacting` can't reach.

- **Fetches and downloads** (`URLSessionAudioFetcher`, `BackgroundAudioFetcher`) take a
  `URLRequest` with the `X-Plex-Token` header, as every library request does
  (`PlexClientIdentity`). A background session keeps a request's headers (Apple's
  `URLSession.downloadTask(with:)` takes a `URLRequest`). High confidence.
- **The player** opens an `AVURLAsset` with the option `"AVURLAssetHTTPHeaderFieldsKey"`, a
  dictionary of header fields. The key isn't in Apple's public headers or documentation; apps
  and open-source players have used it since iOS 8 (Stack Overflow, "Send headers with
  AVPlayer request", and many players on GitHub), and it still works. Medium confidence: it's
  folklore, not a contract. **The risk:** Apple could stop honouring it in a release, or App
  Review could object to a private key; streams would then answer 401 and fail loudly, not
  quietly leak. The documented way out is an `AVAssetResourceLoaderDelegate` with a custom
  scheme that makes the requests itself (see Audio cache, #131), which would carry the header
  too.
- **HLS from the transcoder** sends the token in the header too, with none in the URL. Reports
  online differ on whether AVFoundation sends the asset's header fields after the first
  playlist, so it was tried: a local server that logs headers, a master playlist, a variant
  playlist and 198 two-second segments made with ffmpeg, played by `AVPlayer` with the option
  on macOS 27.2. Every request, the master, the variant playlist and each segment, carried
  `X-Plex-Token`. High confidence for that macOS; the iPhone runs the same AVFoundation but
  wasn't tried, and the Plex transcoder itself hasn't been tried against a real server yet (#9).
  If a server ever refuses the segments, the fix is the token back in `transcodeURL`'s query.
- Files on disk (downloads and the cache) play from file URLs with no headers, so what was
  saved before keeps playing.
