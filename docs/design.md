# Design

## The design file

`~/Graphics/audio-player.pen` (Pencil), with its images in `~/Graphics/audio-player-images/` and
its shaders in `~/Graphics/audio-player-shaders/`. It stays outside the repo because it holds real
album covers. Change it only through the Pencil MCP tools, passing that exact path (AGENTS.md →
Design).

| Page | Holds |
| --- | --- |
| 00 · Research | The design research and the principles |
| 01 · Look & feel | Palette, type, the shelf's anatomy (at rest and swipe; sorted by colour), Liquid Glass rules, components |
| 02 · iPhone | 01 Listen, 02 Shelf, 03 Shelf · landscape, 04 Album, 05 Now Playing, 06 Up Next, 07 Lyrics · dark, 08 Artist, 09 Search · browse |
| 03 · Mac | Mac · Shelf: sidebar, the shelf with a hover tip, the album grid, the inspector as Now Playing; Mac · Shelf · Album pane: the inspector's Album pane and the sidebar's now-playing strip; Mac · Mini Player playing, with nothing playing, and on hover with Go to Current Song; Mac · Album card (#151): Space's card over the shelf; Mac · Album menu, download (#150): a record's menu with Download, and its states; Mac · Shelf · inspector hidden (#152): the button that brings the inspector back; Mac · Now Playing · compact (#193): the inspector with one slim transport row and the album's songs filling the rest |
| 04 · Mac · Translucent (#191) | Proposed, awaiting the owner's review. `1.0 · The translucent window · anatomy`; the window with the inspector shown and hidden in each view, `1.1`–`1.2` Shelf, `1.3`–`1.4` Grid, `1.5`–`1.6` List, `1.7`–`1.8` Columns; the column browser's states, `2.1 · Columns · nothing chosen`, `2.2 · artist chosen`, `2.3 · album chosen`, `2.4 · track playing`, `2.5 · keyboard focus moving`, `2.6 · search narrowing`, `2.7 · genres & styles path`, `2.8 · offline`, `2.9 · empty`, each with notes on its keys, clicks and inspector, and `2.0 · Column browser · keys and the inspector`. The inspector's show/hide button is its own capsule beside the view switch (#197). The columns are plain text divided by Finder's hairlines. Off to the right, `2.V · Column browser · variants, not chosen (#191)`: `A · Ambient`, `B · Cover-led` and `C · Album stage`, kept for the record |
| 05 · Journeys (#191) | One board per flow, each step a small window numbered `N.M · Title (#191)` with arrows between steps, a numbered mark for every press and what it leads to; each step tagged built, partly proposed, proposed or hidden for now: `3 · First launch & sign-in`, `4 · Choosing a server and library`, `5 · The first sync`, `6 · Browsing: shelf, grid, list, columns`, `7 · Artists, genres & styles, stations`, `8 · Playlists & smart playlists`, `9 · Search & find`, `10 · Playing`, `11 · The queue`, `12 · The inspector`, `13 · The album card`, `14 · Downloads & offline`, `15 · Last.fm & statistics`, `16 · Settings & sign-out`, `17 · When something goes wrong`. Each board ends with its keyboard path, the same flow with no mouse (#197) |
| 06 · Keyboard, Help, Settings, Dark (#197–#199) | Proposed. `K.1 · Keyboard Shortcuts sheet (#197)`; Help pages `H.1 · Getting started`, `H.2 · Using the keyboard`, `H.3 · Playing music`; Settings in six panes after Apple's HIG, `S.1 · General`, `S.2 · Playback`, `S.3 · Library`, `S.4 · Downloads`, `S.5 · Accounts`, `S.6 · Advanced` (#198), each row tagged built or proposed; dark versions `D.1 · Dark · Shelf and Now Playing`, `D.2 · Dark · Columns`, `D.3 · Dark · Settings · General`, `D.4 · Dark · Keyboard Shortcuts` (#199) |

Pages 00–03 aren't numbered `N.M · Title` yet (04 and 05 are, #191), and some states aren't drawn: sign-in, offline,
empty, loading and error states, settings and CarPlay (#4). Each changed frame's name cites its
issue, such as `Mac · Shelf (#104)`. Since #87 the frames match the app as built: the facing
middle cover (#85), no floor shadow (#95), the grayscale look (#102, the file's `accent` variable
is ink), and on the Mac what isn't built yet hidden rather than drawn.

## The shelf

The app's signature: the library as a row of record sleeves, the way you'd flip through records.
The owner chose this geometry over three alternatives (Taste).

- **The middle record faces you, its whole cover showing** (#85). It's the selected album; its
  spine is turned away out of sight, a dot in ink (#102) sits under it, and its title,
  artist, year and track count sit below the shelf. Nothing overlaps its cover.
- **Its neighbours turn their covers toward the middle,** more the further out they are, each cover
  hinged at its spine's inner edge. Outer records pass behind inner ones.
- **Rolling, the middle record turns away toward its side** while the next one turns in to face
  you: its cover narrows toward its spine, and its spine turns into view. The two keep at least
  the first gap (`0.04 h`) between them all the way, and nothing jolts at whole records.
- **The row curves away:** records shrink toward the edges, so the middle reads as closest.
- **Same shelf everywhere:** iPhone portrait (record height 270 pt) with an A–Z bar below it,
  landscape (200 pt) with letters under the spines where each initial starts, and the Mac (from
  232 pt, growing with the window, #95) with its A–Z bar.
- **No shadow under the records** (#95): they stand on the background, with the accent dot under
  the middle one. The long elliptical floor shadow is gone, from the frames too (#87); the owner
  found it looked bad (Taste).

**Geometry,** with `h` the middle record's height and `k` the distance from the middle in records.
`ShelfGeometry` in `BSidesKit` holds it, with a test for each rule at whole and in-between
positions (#12, #85):

| Quantity | Value |
| --- | --- |
| Scale of record `k` | `1 / (1 + 0.0045 k²)`; a wide window may use 0.0024 |
| Spine width | `0.05 h` (0.06 in small previews) |
| The middle record | its cover, `h` wide and square to you, centred; its spine turned away to nothing |
| Spacing between spine centres | `0.22 h`, times the average scale of the two records; `BSidesKit` integrates the scale, `x(k) = 0.22 h · atan(√c k) / √c` with `c` the scale's falloff (0.0045, or 0.0024 in a wide window), which keeps mid-swipe motion smooth; each step is within 0.1 pt of the pairwise average, and the landscape frame's spines within 0.2 pt (#12) |
| Room for the facing cover | from the first record out, every record moves out by `(h − 0.05 h) / 2`, half a cover less half a spine, from where it stood beside a spine-on middle record (#85) |
| Gap between the facing cover and the first cover | `0.04 h` |
| Visible cover, as a share of its own width | 1 in the middle; from the first record out `r = min(0.42, (0.22 − 0.05 − 0.04) + 0.035 (k − 1))` |
| Mid-swipe, between the middle and the first record | The record's outer edge (its spine's) follows the spacing; its cover's inner edge follows a cubic from the facing cover's far edge, `−h/2`, to the first record's, matching both their speeds, so the cover turns away as it rolls out and in as it rolls in. Its spine shows `3k² − 2k³` of its width, so the turn starts from rest. Covers crossing the middle turn on through facing you, like a card on a turntable (#85) |
| Mid-swipe, further out | `r` eases into the 0.42 cap over a quarter record either side. Covers turn without a jolt, and whole positions keep the values above (#12) |
| Fitting the window | the record height is the layout's (270, 200 or 232 pt), or less when the window is too narrow for the facing cover and the first record either side, spines and all (`ShelfGeometry.recordHeight(preferred:fittingWidth:)`, #85). On the Mac it keeps the frame's 232 pt, and the album grid under it takes the rest of the height (On the Mac → The grid, #104) |
| Perspective distance | 1.8 times the record's size |
| Cover angle `a` | solves `r = d cos a / (d + sin a)`, with `d` = 1.8 |
| Vertical | every record is centred on the same line |

**The spine:**

- the cover's colour (`SpineColour` in `BSidesKit`, #8):
  - Plex's `UltraBlurColors` when the server sends them, the top-left corner alone: it is the
    sleeve's background where its lettering usually starts, and a blend of corners that differ
    (a navy sleeve with an orange sun) gives a brown that is nowhere on the cover;
  - else the cover's dominant colour: the cover drawn at 24 × 24, its pixels sorted into 512
    boxes (three bits a channel), the average of the fullest box. Measured once per cover and
    kept beside the cached covers;
  - an album with no cover, or one the server lost, gets a sleeve drawn in its colour (a
    printed-sleeve palette picked by its key when Plex has no colour), with a motif and the
    artist and title at its foot (`GeneratedCover`);
  - grey only until the cover loads;
- the artist in capitals (bold), then the title (regular, 80% opacity), reading top to bottom;
  text size `min(8.2, 0.56 × spine width)`, the title cut with an ellipsis when it doesn't fit;
- the year in the mono face at the foot, at 55% opacity;
- ink `#0E0F12` on spines with a luma above 0.58, white below (`SpineInk` in `BSidesKit`);
- a hairline edge and a soft light-to-shade gradient across its width.

**Interaction:**

- swipe to roll the shelf; it snaps so a record always stands in the middle. Records near the
  middle follow the finger; a fast release glides on and slows onto the whole record nearest
  where it would coast, a slow one settles on the nearest record, and past either end the
  shelf gives with resistance (`ShelfDrag` and `ShelfFling` in `BSidesKit`, #13);
- the middle record already faces you (#85); a tap on it opens the album (#15);
- Reduce Motion: the shelf doesn't roll on its own. A jump, an arrow key, a click or a fling lands
  on its record at once; only a finger or the trackpad turns the records as it moves (#85);
- the A–Z bar and the letters jump to the first album of an initial;
- sorts: A–Z, year, date added, plays and colour (the colour sort makes the shelf a spectrum).
  `AlbumOrder` in `BSidesKit` sorts; ties always fall back to A–Z. The choice is remembered across
  launches (#14).

**The sort control** (#14): in portrait on the iPhone, the glass sort button at the header's right
opens a menu of the sorts; in landscape, glass chips over the shelf's top-left corner (A–Z, Year,
Added, Colour, Plays, the chosen one on a white pill); on the Mac, the same chips in the header.
The header's line reads the sort, such as `120 ALBUMS · BY COLOUR`. Changing the sort keeps the
middle album in the middle. Shuffle, drawn beside the sort button, has no issue yet.

**Colour sort** (`SpectrumPlace` in `BSidesKit`, #14):

- the colour is the spine's own (`SpineColour.of`), so the spectrum matches the spines;
- colours first, by hue, from orange (20°) through yellow, green, cyan, blue, violet and magenta
  round to red, so the reds either side of 0° stand together, next to the whites, as in the
  design's colour-sorted shelf;
- then the greys, white to black: a chroma under 0.12, or a strongest channel under 0.16 (a
  near-black of any tint), reads as grey on a spine;
- then albums with no Plex colour: their spines take the cover's dominant colour only once the
  cover loads (#8), which the library doesn't keep yet, so they sort last.

**The A–Z index** (`ShelfIndex` in `BSidesKit`, #14):

- initials follow the A–Z sort's key: a leading "The" is ignored ("The Paper Moths" under P),
  accents are folded, and anything else, digits, symbols or another script, files under `#`;
- the bar runs A to Z, then `#`, in the mono face at 9 pt; the middle album's initial is bold in
  ink (#102), and letters no album files under are quieter (ink 3), a step beyond the
  frame, which draws them all alike;
- a tap, or a finger sliding along the bar, rolls the shelf to the first album of the letter, in
  0.3 s for a near one and never more than 0.7 s (`ShelfJump`); a letter with no albums goes to
  the next one that has some;
- in landscape, a letter sits under the spine where each initial starts, on the accent dot's line,
  and rolls with the shelf; near the middle it steps left of the dot. A tap jumps to it;
- **only for A–Z.** The design draws no index for year, date added, plays or colour, so for those
  the bar and the letters hide and the bar's row stays empty, so nothing below moves.

**On the Mac** (frame `Mac · Shelf`, #22; `ShelfStep`, `ShelfWheel`, `ShelfSearch` and
`ShelfGeometry.record(atX:y:…)` in `BSidesKit`):

- **The window** follows the frame `Mac · Shelf` (#104): the system's sidebar (the search
  field, "Search" with ⌘K, then Listen, Shelf with its count, Artists with its count, Genres &
  styles, Stations, Offline, then Playlists, with the server and library at its foot, which open
  the settings); in the main area the kicker
  ("120 ALBUMS · A–Z BY ARTIST"), the "Shelf" title and the sort chips (white well, mono
  capitals, the chosen one filled in ink), the shelf, the A–Z rail and the album grid; the
  inspector on the right. The frame draws the facing middle cover (#85) and the grayscale look
  (Look, #102). The frame's Artists, Genres & styles and Stations rows are built (#107) but still
  hidden in the frame, which has no frames for their views yet; so are its playlist rows, now
  built (#127), while the frame shows "No playlists yet".
- **The window's smallest** (`MacWindowSize`, #201; Apple's HIG → Windows): 960 × 680 pt. At
  the 900 × 600 it had before, the sort chips were squeezed into a blank pill and the album grid
  had no room for a card. The chips and the view switch keep their width; when the main area
  can't hold them beside the title with 120 pt to spare, they go under it (`headerStacks`), and
  the grid still shows a row. A floor the split view can't meet beside the inspector on a 1,024
  pt screen sent AppKit's layout into a loop that aborted the app, so the floor is the window's
  own, not the main area's.
  A second window (File → New Window, or the Dock bringing a closed one back) opens on the same
  library: the app restores its session once per launch, where each window used to start it
  again and leave the demo (#201).
- **The views** (frame `Mac · Shelf` → Mac Views, #108; `ShelfViewMode`, `AlbumGridLayout`,
  `AlbumGridSection` and `AlbumListSort` in `BSidesKit`): the view switch sits right of the sort
  chips, styled like them: a white well with a hairline, an icon per view (the shelf, a grid, a
  list), the chosen one on a grey well (#E7E9EC) in ink, the others in ink 3. ⌘1, ⌘2 and ⌘3 in
  the View menu do the same, ticked like Finder's. The choice is saved (`StorageLocation.defaults`,
  so an isolated run keeps its own). All three share one selection, the shelf's middle album, which
  the inspector shows: switching views keeps it selected and in view.
  - **Shelf:** the shelf, the A–Z rail and the album grid under it (below).
  - **Grid:** every album as a card of the grid's style (cover, title, artist; the selected one
    marked in ink), in the current sort, cards near the frame's 146 pt filling the width. On an
    A–Z shelf a head per initial, the letter large in the display face and "12 ALBUMS" in mono,
    pinned while its cards scroll by; in the other sorts no heads. A click selects, a double click
    or Return plays; ← and → step a card, ↑ and ↓ a row in the same column. Only the rows on screen
    are built.
  - **List:** the Mac's own table: Title, Artist, Year, Genre, Tracks, Added and Plays, the
    numbers in the mono face. It follows the sort chips until a click on a column's head sorts by
    that column (a second click turns it round; names start A to Z, the date added and plays
    newest and most first), and the header's line reads it ("BY PLAYS ↓"); no chip is filled
    then, and a click on one goes back to the chips' order. Ties keep the chips' order and empty
    values go last. A click selects, a double click, Return or the row's menu plays; the arrows
    move as in any Mac table. The column sort is saved too.
  - **Big libraries:** both are lazy (`LazyVStack`, the table), and `BSidesKit` shapes the data:
    10,000 albums become rows, sections and seven column sorts in about 0.25 s in a debug build
    (the test "10,000 albums become rows, sections and a sorted list quickly"). A debug run takes
    `-BSidesDemoCopies 84` for a 10,080-album demo, and `-BSidesView`, `-BSidesListSort` and
    `-BSidesSelect` to open a view, a column sort and a selection without a click.
- **Artists and Genres & styles** (#107; `LibraryBrowse` in BSidesKit): a list 240 pt wide
  beside a shelf of what's chosen, under its name in the display face, with the usual sort chips,
  A–Z rail, grid and inspector. Artists go A–Z as the shelf sorts names, with their album count in
  the mono face; Genres & styles lists the genres, then the styles, each with its album count, a
  tag counted once per album whatever its case or accents. Both come from the cached albums, so
  they open offline and send nothing; the first entry is chosen until the user picks one, and the
  choice stays while the sidebar is elsewhere. The shelf's keys and the view switch work there as on the Shelf: the
  chosen view is the same everywhere, so ⌘2 shows an artist's albums as a grid too.
- **Stations** (#107): shown only when the server makes some, as Plex does for a music section
  (Library, Deep Cuts, Time Travel and Random Album Radio). Tiles in the style of `01 Listen`: 112
  pt high, radius 14, four covers from the library side by side (the same four every time, picked
  by the station's key, since Plex sends no art) under an ink shade from 25 % to 94 %, the name in
  white at 15 pt semibold and a line in mono capitals at 70 % white. A click asks the server for
  the station's tracks, up to 200, and plays them in place of the queue; the line says "ASKING THE
  SERVER…" meanwhile and "COULDN'T START: TRY AGAIN" if it fails. Artist, genre and mood radio
  are left out (docs/research.md → Plex API → Stations).
- **Playlists** (#127; frame `Mac · Shelf` → Side Head PLAYLISTS; `SmartPlaylist`,
  `SmartPlaylistEvaluator` and `SmartPlaylistStore` in BSidesKit): the sidebar's last section
  lists the user's smart playlists, then the server's own, each row a label at 13 pt with a tag in
  mono capitals at 9.5 pt on the right, as the frame's hidden rows draw them: "SMART" for the
  user's, "PLEX" or "PLEX · SMART" for the server's. The header's + makes a smart playlist; with
  none at all the section offers "New Smart Playlist…". A smart playlist's menu has Edit Rules…,
  Rename… and Delete… (which asks first, and says the music stays). A playlist's page has the
  kind and the count and length in mono capitals, the name in the display face, a smart
  playlist's rules in a sentence, Play (ink) and Edit Rules…, and the tracks as a list: number,
  title, artist — album, length. A double click or Return plays from a track, as does its menu's
  Play from Here.
  - **The editor** is a sheet: a mono kicker, the name in the display face, "Match all/any of
    these rules", one row per rule (field, comparison, a value editor that suits the field: text
    with the library's names to pick from, numbers, a decade, stars, minutes, "in the last 3
    months" or a date), + and − on each row, a limit in tracks or albums, an order (artist,
    album, year, date added, most played, last played, rating or random, any of them reversed),
    and a mono line with how many albums match as the rules change. A new playlist can start
    from a template (Recently added, Never played, Most played, Top rated, The 1990s, Long
    tracks); the user starts with no playlists, and none is made for them.
  - **Fields:** artist, album, genre, style, mood, label, year, decade, date added, album plays,
    last played and album rating belong to the album, and are always known from the cached
    library; track rating, track plays and track length belong to tracks. Text compares without
    case or accents; tags match when any of the album's does; an empty value matches everything;
    half stars count as halves (3½ is not "at least 4") and unrated as no stars; never played is "not in the last" anything. Play counts and dates are Plex's (`viewCount`,
    `lastViewedAt`) until the app keeps its own history (#130).
  - **Rules on tracks** look at the tracks known: the library cache holds an album's tracks once
    it was opened (only tracks cached since the album last changed count: older ones may name
    files the server no longer has), so an album whose album rules don't settle it waits until its tracks are
    listed. Opening or playing the playlist lists them, up to 300 albums at a time, and keeps
    them for the session (for that server only: rating keys belong to a server), so the playlist fills in as it's used; the editor counts "more to
    check" and the page notes albums it couldn't list (offline). Without a limit a playlist lists
    at most 2,000 tracks.
  - **Live:** a playlist is worked out again whenever the library changes (each refresh) or its
    rules do; 10,000 albums and 100,000 tracks evaluate in about 0.1 s after a 0.4 s index, in a
    debug build (the test "10,000 albums and 100,000 cached tracks evaluate quickly").
  - **Kept on the device,** never on the server (AGENTS.md → read-only on the library), in
    `Application Support/Playlists/smart-playlists.json`, versioned like the cache and migrated,
    never wiped; it is backed up, it isn't tied to a server, and sign-out leaves it. When the
    file can't be opened, or a newer build wrote it, the sidebar says playlists can't be saved
    and New, Edit, Rename and Delete are off, so nothing the user makes is lost. Plex's own
    playlists, smart ones too, are read and played only (docs/research.md → Plex API →
    Playlists).
  - A debug run takes `-BSidesSection playlist -BSidesPlaylist <name>` to open a playlist,
    `-BSidesPlayPlaylist YES` to play it and `-BSidesEditPlaylist YES` to open its editor.
- **No toolbar** (#95): the content runs under a transparent title bar that holds only the
  window's buttons; there's no title, no sidebar button and no bar. The owner asked "Do we need a
  top navbar?": everything it held has a better place. The search field sits at the top of the
  sidebar, as in the Mac's Music app; the View menu opens and closes the sidebar (⌥⌘S) and the
  inspector (⌥⌘I), and the inspector's head has its own Hide; the transport is in Now Playing or
  in the sidebar's strip. The window's name ("Shelf") shows only in the Window menu.
- **The grid** (frame `Mac · Shelf` → Mac Grid, #104; `ShelfGrid` in `BSidesKit`): under the
  A–Z rail, the current letter large (A–Z only), the range of artists shown ("ARTIST A → ARTIST
  B"), then cards of the albums from the middle album's row on, each with its cover, title and
  artist. The middle album's card is marked with an ink border; a click rolls the shelf to an
  album and a double click plays it; the grid follows the shelf as it rolls. The cards fill the
  width, and their size (96–200 pt, near the frame's 146) is picked so the rows fill the height:
  the window has no empty band under the shelf (#95, "it's empty!"). A short window shows one row
  of smaller cards. The grid replaces the caption and Play button under the shelf, which the
  frame doesn't draw on the Mac: the middle album shows in its card, the hover tip and the
  inspector.
- **The shelf stays inside the main area:** records further out are clipped, so they don't pass
  under the sidebar's glass and blur there (#95). The translucent window (#191, below) proposes the
  opposite: the outer records pass under the glass sidebar and inspector, blurred.
- **No focus rings** (#95): the window's controls, the seekprint, the volume slider, the
  inspector and the mini player draw none.
  The keyboard focus still moves (the shelf, the seekprint, the sidebar's list), for the keys,
  Full Keyboard Access and VoiceOver.
- **The inspector** has two panes, switched by "NOW PLAYING" and "ALBUM" in its head, next to
  AirPlay, the mini player and Hide (`MacInspectorPane`, #70):
  - **Now Playing** shows while something is loaded, on the frame's wash (a neutral grey,
    fading to white halfway down, #102). It's compact (#193): the controls sit in a fixed band at
    the top and the album's songs fill the rest of the inspector, scrolling on their own, so they
    get over two thirds of its height at the default window size (570 of 828 pt in a 1360 × 860
    window). The band, top to bottom: the playing album's cover, 88 pt, beside the title in the
    display face at 22 pt (two lines at most), artist · album in grey (a click on the cover or
    the title goes to the album, #86), and under them on one row the format badge
    and the rating (#78, `TrackDetails`): "● FLAC 16/44.1 · DIRECT" in grey mono capitals, lossy
    files by bitrate ("MP3 320 KBPS"), the dot filled for direct play and hollow for transcoded
    (the frame's green dot, grey since #102), and five small stars on the right, ink for the rating and
    grey for the rest, halves shown when Plex holds one; a badge too long for the row puts the
    stars under it. A click on a star rates the track with
    that many, a click on its own rating clears it; the server hears it through the reporter, the
    demo keeps it until it quits. Then the seekprint (#79) on one line with elapsed on its left
    and "−remaining" on its right, 26 pt high. Then one slim transport row, 32 pt high: shuffle,
    previous, play or pause in a 32 pt black circle, next and repeat (#77; ink with a dot under
    it when on, a quiet grey when off; repeat one shows its "1"), and the volume, a mini slider
    between a quiet and a loud speaker, in the rest of the row. Then the tabs (#80): TRACKS ·
    LYRICS · ABOUT in mono capitals in a white
    well with a hairline, the chosen one filled in ink, as the shelf's sort chips; Tracks at
    each launch. **Lyrics** shows the track's lyrics from Plex: synced ones in a box 340 pt high
    whose edges fade, the current line in ink semibold and the rest grey, the box scrolling to keep
    the current line in its middle and a click on a line seeking there; a pause between verses
    shows as a grey ♪. Plain lyrics show as text in ink, selectable; without lyrics, "No Lyrics"
    and "Plex has no lyrics for this track." **About** shows ALBUM, its title in the display face,
    year · label · genres in mono capitals and Plex's summary, then ARTIST with its name and
    summary; "Plex has no notes about this album" (or artist) when there's none. **Tracks**: the
    whole album, every track in its order with its number (#98, `NowPlayingList`), with no header,
    since the title above names the album: the played ones
    at 45% opacity, the current one with a speaker in the accent instead of its number and its
    title in the accent, the rest as before. Under the last song a total row over a hairline,
    "11 SONGS" on its left and "49 MIN" on its right in grey mono capitals (`NowPlayingList.total`,
    #193). What the user queued isn't listed, and there's no
    Clear (#193: "no queue, just songs of current album"); the queue's up next still plays first
    (The queue), and while a queued track plays, none is marked. A click
    on any row plays it, a played one too; the menu of a track still to come removes it or moves
    it up or down. A track still to come drags onto another still to come to take its place,
    after it going down and before it going up, the row under the drag shaded grey; the current
    track and the played ones stay put (#81, `PlayQueue.move`). When the
    current track changes, the list scrolls just enough to show it. Playing something new brings Now Playing up; otherwise the
    user's choice holds, and rolling the shelf doesn't take it away.
  - **Album** shows the album in the middle of the shelf, and always when nothing is loaded: its
    cover, title, artist, year, genre, label, a Play button and its tracks; a click on a track
    plays the album from it, and the playing track shows a speaker. The tracks come from the
    library cache straight away when it has them; when the server can't be reached they stay,
    under a quiet "OFFLINE — FROM THE LIBRARY CACHE" in the mono face, and an album whose tracks
    were never fetched says they aren't cached yet (#69). The design file doesn't draw these
    two states yet (#114).
  - Built, and still hidden in the frame (#87): shuffle and repeat (#77), the format badge and
    the rating (#78), and the Lyrics and About tabs (#80). The frame `Mac · Shelf · Album pane (#82)` draws the Album pane, and both
    frames the switch.
- **The seekprint** (frame → Inspector Seekprint, #79) is the scrubber drawn from the track's
  loudness, refined in #97: fine bars 2 pt wide and 1.5 pt apart with round ends, as many as fit
  (86 in the inspector), 30 pt high and mirrored about the row's middle, so the track reads as one
  soft envelope rather than a row of blocks. Centred rather than standing on a baseline: mirrored,
  the quiet parts shrink to dots on the midline and the shape stays balanced under the title. The
  played part is dark grey (#3B3F47, #102) and the rest a quiet grey (#D9DCE1); the bar under the playhead
  fills partway, so the played part glides instead of jumping a bar at a time (`SeekprintLayout`).
  Every track's levels, the server's and the demo's, are spread over the bars, smoothed with a
  Gaussian about a bar wide (wider for wider rows, so the shape holds at any width), and eased
  into heights from the track's loudest moment down to 30 dB below it, raised to the power 1.6 so
  verses and choruses differ in height instead of all reaching the top; the shortest bar is a
  tenth of the height (`Seekprint`). A click seeks there; a drag shows where it lands and seeks
  when let go; ← and → move ten seconds once it has focus, and VoiceOver adjusts it the same way.
  Without levels (a track the server hasn't analysed, docs/research.md → Plex API) it is the
  plain slider. The demo makes up levels shaped like a song from each track's key
  (`DemoTrackLevels`): intro, verses, choruses, maybe a pre-chorus, an instrumental break, a
  bridge or breakdown, and an outro, with lengths and loudness drawn per track, slow swells at
  unrelated rates, a random walk, grain, the odd accent or drop, and a fade in and out, so no two
  tracks look alike and none repeats a pattern. The mini player shows it too, 22 pt high, under
  its row.
- **The sidebar's now-playing strip** (#95) sits at its foot, above the server, while something
  is loaded and the inspector is hidden or shows the album: the cover (36 pt), the title and
  artist, and play or pause. A click on the cover or the title goes to the current song (⌘L). It
  replaces the toolbar's transport (#43), so the window always has one transport and never two
  (#70).
- **The hidden inspector's button** (#152; frame `Mac · Shelf · inspector hidden (#152)`): the
  owner: "once right panel is minimized we should have an option to bring it back." While the
  inspector is hidden, a 28 pt circle of Liquid Glass with the `sidebar.trailing` symbol floats
  at the top right of the main area, 6 pt down and on the 28 pt margin, above the sort chips and
  the view switch and clear of the title. Its help reads "Show Inspector (⌥⌘I)"; a click shows
  the inspector and the button goes. It floats over the content rather than sitting in a bar, so
  there's still no toolbar, and it has no focus ring. The album card's scrim covers it.
- **Hover:** the album under the pointer shows in a tip 18 pt right of and 14 pt below it, on the
  ink colour: the title in the display face, then artist, year and "RETURN TO PLAY" for the
  middle record (#151), "CLICK TO SELECT" for the others. A record covers its spine and the part of its
  cover that shows, all of it for the middle record; where two overlap, the one nearer the middle
  wins.
- **A click** on a record that isn't in the middle rolls it there; a drag rolls the shelf as a
  finger does.
- **The album card** (#151; frame `Mac · Album card (#151)`): Space on the focused shelf or grid
  opens the middle album's card over the main area, as Space opens Quick Look in Finder. A white
  card with an 18 pt corner and a soft shadow on a light scrim, as large as the area allows up to
  520 pt tall (`AlbumCardSize`), and in a narrow main area smaller, down to a 100 pt cover and a
  200 pt column, so it and its close button stay inside the area (#201): the cover as tall as the card's inside on the left; on the right a mono kicker
  ("ALBUM · 2 DISCS · 14 TRACKS · 1 HR 12 MIN"), the title in the display face at 36 pt, the
  artist in grey mono capitals, then year, genre, label and format ("1980 · ELECTRONIC ·
  TIDEWATER SOUND · MP3 320 KBPS", `AlbumCardFacts`); Play (an ink capsule), Shuffle (a grey
  capsule) and the download button; a heavy ink rule; then every track, by disc when there are
  several, the playing one marked with a speaker in ink on a grey well. A click on a track plays
  from it. Space or Esc closes it, as does the close button or a click on the scrim; ← and →
  roll the shelf under it and the card follows; Return plays the album. It's content, so it's
  solid, not Liquid Glass, and it closes when the sidebar goes elsewhere or ⌘K opens the search.
- **Keys** (#96; `MacCommand` in `BSidesKit`): one scheme, modelled on the Mac's Music app and
  Apple's HIG (docs/research.md → Mac shortcuts), and every shortcut is in a menu:

  | Keys | Command | Menu |
  | --- | --- | --- |
  | ← → | Previous Album, Next Album: roll the shelf a record, with the A–Z bar's roll (`ShelfJump`); pressed again before it lands, one further | Controls |
  | Return | Play Album: plays the middle album from its first track, wherever the focus is while a shelf shows (#151) | Controls |
  | Space | On the focused shelf or grid, or with the card open: Show or Hide Album Card (#151) | Controls |
  | Space | Elsewhere: Play or Pause; with nothing loaded, plays the middle album | Controls |
  | ⌘← ⌘→ | Previous, Next track | Controls |
  | ⌥⌘← ⌥⌘→ | Back 10 Seconds, Forward 10 Seconds | Controls |
  | ⌘↑ ⌘↓ | Volume Up, Volume Down, a tenth a step | Controls |
  | ⌘L | Go to Current Song | Controls |
  | ⌘K | Search: the sidebar's search field, as the frame shows it | Edit |
  | ⌘F | Find Album: the same, the Mac's standard Find | Edit |
  | ⌥⌘S | Show or Hide Sidebar | View |
  | ⌥⌘I | Show or Hide Inspector | View |
  | ⌘1 ⌘2 ⌘3 | as Shelf, as Grid, as List: the main area's view, as Finder's ⌘1 to ⌘4 pick its views (#108) | View |
  | ↑ ↓ | In the grid, the card a row up or down; in the list, the row (the table's own) | none: the grid's and the table's arrows |
  | ⇧⌘M | Mini Player | Window |

  **Shuffle and Repeat** (#77) sit in Controls without a shortcut: a check mark for Shuffle, and
  Off, All and One under Repeat. The Music app gives them none either (docs/research.md → Mac
  shortcuts), ⌘S and ⌘R as some players use them would break the scheme's "⌘ with a letter goes
  somewhere" (and ⌘S is the HIG's Save), and the buttons are one click away in Now Playing and
  the mini player.

  Artists, Genres & styles and Stations add no keys (#107): their lists take ↑ ↓ as any list
  does, and their shelves the shelf's keys above.

  The pattern: plain keys act on the shelf, ⌘ with an arrow controls playback, ⌘ with a letter
  goes somewhere, ⌘ with a digit picks the view, and ⌥⌘ with a letter opens and closes a pane.
  In the grid, ←, → and Space act as on the shelf; in the list the table keeps its own arrows, so
  the menu's ← and → stand aside there, and Return plays the selected row either way.

  **Space is shared** (#151), as in Finder, where it opens Quick Look on the selection: the
  focused shelf, or an open card, gives it to Show or Hide Album Card, and everywhere else it's
  Play or Pause. Both stay in the Controls menu; the menu moves the Space shortcut to whichever
  holds it (`MacCommand.shortcut(in:)`), so Play or Pause is still a click away with the shelf
  focused, and no two items ever hold the same key at once. The mini player keeps ⇧⌘M, the
  Music app's other shortcut for it, because the HIG gives ⌥⌘M to Minimize All. No shortcut
  uses Control, which the HIG keeps for the system, so the system's ⌃⌘S and ⌃⌘I sidebar and
  inspector items are left out. The inspector's tabs (#80) have no keys yet: the Music app's
  ⌥⌘U (Playing Next) and ⌥⌘L (Lyrics) would fit the pane pattern, filed as their own issue.

  **While the search field is typed in,** every plain key and every arrow shortcut stands aside
  (the menu item is disabled), so the keys type and move the caret; ⌘K, ⌘F, ⌘L and the panes still
  work. Return in the field hands the keys back to the shelf. **← and → act on the shelf only
  while it has the focus or its card is open,** so a focused seekprint keeps its arrows; a click
  or a drag on the shelf gives it the focus, and so does the window opening. **Return plays the
  middle album whenever a shelf shows** (the Shelf, an artist's or a genre's, as shelf, grid or
  list), wherever the focus is. Until #151 it also needed the shelf to hold the focus, so
  wherever something else held it, Return went nowhere; the owner found it didn't play, by
  steps not yet known. Space reaches Play or Pause where nothing focused takes the key itself,
  such as the mini player; a focused list or table (the sidebar, the list view) keeps Space, as
  it does on every Mac, and the Controls menu's Play or Pause is a click away (UI tests, #151).
- **Find:** ⌘K or ⌘F goes to the search field at the top of the sidebar, which rolls the shelf to the
  best match as you type (artist prefix, then title prefix, then a word, then anywhere; case and
  accents ignored), showing the shelf if the sidebar was elsewhere. The full search is #21.
- **Scrolling:** a trackpad drags the shelf while the fingers move and flings it when they lift
  (the system's momentum is left out, so it lands on a whole record); a mouse wheel rolls a
  record a notch.
- **Go to Current Song** (#86): ⌘L in the Controls menu, as in the Mac's Music app, a click on
  Now Playing's cover or title, and a click on the mini player's cover or title roll the shelf
  back to the album that plays, with the A–Z bar's roll (`ShelfJump`), in whatever sort the shelf
  is in, and leave it in the middle, selected (`ShelfPlaying`). It shows the shelf first if the
  sidebar was elsewhere, and from the mini player the library window comes to the front. With
  nothing playing, or an album that isn't on the shelf, the menu item is disabled and the cover
  and title aren't buttons.
- **Menus:** the shortcuts above, in Edit, View, Controls and Window. The Help menu has only
  the system's search of the menus until #197 writes the help: its "B-Sides Help" item only said
  help isn't available (#201). About B-Sides shows the copyright and the licence
  (`NSHumanReadableCopyright`, checked by `scripts/check`). The volume is the player's
  own, in steps of a tenth, kept between launches (#70); the settings are in the Settings window
  (⌘,); the mini player (⇧⌘M) is a small window with the cover, track, artist and transport, shuffle
  and repeat at its ends (#77), and the seekprint under them. The connect
  screens are cards of 520 pt in the middle of the window, with their buttons in them.

## The translucent Mac window and the column browser (proposed, #191)

Drawn on the design file's pages 04 and 05 for the owner's review, not built yet. The owner: "I
need more modern design with less of panels and more liquid and translucency. Also want to have
panels view (like a finder in mac) artist - album - tracks, etc."

- **Fewer panels** (`1.0 · The translucent window · anatomy`): the content runs edge to edge
  under a transparent title bar, and the sidebar and the inspector float over it as rounded glass
  layers (22 pt corners, a white rim, a soft shadow), inset 10 pt from the window's edges. The
  shelf is centred in the space between them, and its outer records pass under the glass,
  blurred. The hairlines, the boxed search field and the server's card go: the search field and
  the server line sit straight on the sidebar's glass, and the selected place is a grey well.
  Still grayscale, no toolbar and no focus rings (#95, #102).
- **Glass controls:** the sort chips, the view switch and the path bar are glass capsules
  floating over the content. The inspector's show/hide button sits in the same row, in its own
  small glass capsule right of the view switch, the same height and a small gap apart, pressed
  while the inspector shows; nothing floats on its own, and the inspector's head drops its Hide
  (#197: "floating in a wierd way button to open side panel looks strange. Place it in the same
  row as other buttons", then "show last button in a separate group"). Covers, the shelf, the
  grid, lists, lyrics and the album card stay solid.
- **The views** (`1.1`–`1.8`): Shelf, Grid, List and a fourth, Columns (⌘4, a fourth icon in the
  view switch), each drawn with the inspector shown and hidden. All four share the one selection.
- **The column browser** (`2.0`–`2.9`), like Finder's column view: Artists → Albums → Tracks, the
  first column following the sidebar's place (Shelf and Artists start at artists; Genres &
  styles at genres, then artists, albums and tracks, `2.7`). It opens on the shared selection.
  The columns stay simple text on the window's background, with no boxes or cards: a 1 pt
  hairline in `line` (#E1E3E7, #44464C in dark) divides each column from the next, as in
  Finder, running from under the column headings to the foot, with 16 pt either side (#191:
  "It shall be very simple. Maybe add vetical lines?").
  The row with the keys sits on an ink well and the path to it on grey wells; a glass path bar at
  the foot reads where you are ("Marble Atlas › Northern Hours › Coastline"). ← and → move between
  columns, ↑ and ↓ within one, Return plays what's chosen (an album from its first track, a track
  with its album), Space is Play or Pause, a click chooses and a double click plays. With the
  inspector hidden, a preview column at the end shows the chosen album (cover, title, Play,
  Download) in its place; with the inspector shown, the inspector's Album pane does that and
  there's no preview column. Typing in the search field narrows every column to what matches
  (`2.6`, with #21); offline, what isn't downloaded is dimmed under the cache's banner (`2.8`);
  an empty library or search says so in one quiet line (`2.9`). The demo library's made-up
  artists and albums fill these frames.
- **Variants, none chosen** (`2.V · Column browser · variants, not chosen (#191)`): after the
  owner's "feels like I want something apart from colums of text on default background", three
  faces were drawn: `A · Ambient` (the cover blurred behind glass cards), `B · Cover-led` (artist
  portraits, 72 pt covers, an album head) and `C · Album stage` (a stage washed in the cover's
  colour). The owner: "Don't like any. It shall be very simple. Maybe add vetical lines?" So the
  columns stay text, with hairlines; the variants stay in the file, set aside, for the record.
- **The journeys** (page 05): every flow from the first launch to sign-out and errors, step by
  step, from the code as built (ConnectView, ConnectProblem, MacShortcuts, the inspector, Settings,
  Last.fm), with proposed steps marked: full search results (`9.3`, #21), Play Next and Add to
  Queue in the Mac's menus (`11.3`), Listen (`7.4`), Esc in the search field (`9.2`).
- **The compact Now Playing** (#193; frame `Mac · Now Playing · compact (#193)`, and in `1.1`,
  `1.3`, `1.5` and journey `12`): the owner: "controls are taking way too many space and overall
  songs liks takes 2/5 of the height. LEt's start simple - no queue, just songs of current
  album". An 88 pt cover beside the title (display face, 22 pt), "artist · album", and under it
  the format badge and the stars on one row (#197: "flac, direct, starts could be moved up, below
  album title"); the seekprint on one line with the elapsed time before it and
  "−remaining" after; one transport row (shuffle, previous, play or pause in a 32 pt ink circle,
  next, repeat, then the volume filling the rest); TRACKS · LYRICS · ABOUT; then the playing
  album's songs, the played ones dimmed and the current one marked, filling about two thirds of
  the inspector and scrolling under the fixed controls, and under the last one a total row, "11
  SONGS" and "49 MIN" in grey mono capitals. No "FROM · album" head: the album is named above
  ("from Dummy? Why?"). No "YOUR QUEUE" and no
  Clear: Up Next is hidden in the inspector for now (journey `11`), though the queue keeps working.

## Keyboard (#197, proposed)

The owner: "let's make sure application could be controled from keyboard, let's make help section,
settings, and make hotkeys as common as possible to other similar apps." Drawn on page 06
(`K.1 · Keyboard Shortcuts sheet`, `H.1`–`H.3` Help pages, `S.6 · Settings · Advanced`) and as a
keyboard path at the foot of every journey board (page 05).

- **Every screen works without a mouse.** Tab and Shift-Tab move between the sidebar, the content
  and the inspector; the part with the keys shows a soft grey well, never a focus ring (#95).
  Every button has a key or a menu item; a menu item without a key is reachable from Help's search.
- **Shortcuts follow the Mac's players and Finder where they agree.** The owner's two choices stay:
  Return plays (#153) and Space opens the album card on the shelf or grid (#151); Help and the
  sheet say so.
- **Help → Keyboard Shortcuts (⌘/)** opens the sheet, four groups in columns with a search field;
  Help (⇧⌘?) has short pages for the main journeys. A shortcut changes in System Settings → Keyboard →
  Keyboard Shortcuts → App Shortcuts, as on any Mac app; B-Sides doesn't repeat that in its own
  Settings (Apple's HIG, below).

| Keys | Action | Today | Follows |
| --- | --- | --- | --- |
| **Playback** | | | |
| Space | Play or Pause | built | Music, Spotify; on the focused shelf or grid it opens the album card instead (#151), as Space opens Quick Look in Finder |
| Return | Play the chosen album or track | built | Music (#153) |
| ⌘→ ⌘← | Next · previous track | built | Music's Controls menu |
| ⌥⌘→ ⌥⌘← | Forward · back 10 seconds | built | Music |
| ⌥→ ⌥← | Play the next · previous album | proposed | Music |
| ⌘↑ ⌘↓ | Volume up · down | built | Music |
| ⌘. | Stop | proposed | Music |
| ⌃⌘S ⌃⌘R | Shuffle · repeat | proposed | none in Music; Spotify's ⌥S ⌥R would type characters in a text field |
| ⌘L | Go to Current Song | built | Music |
| **Moving around** | | | |
| ← → | Roll the shelf · move in a grid · between columns | built | Finder's column view, for columns |
| ↑ ↓ | Move in a list, a grid's rows, a column | built | Finder |
| ⌘↓ ⌘↑ | Columns: open the chosen · go back up | proposed | Finder |
| Tab ⇧Tab | Sidebar → content → inspector | proposed | macOS keyboard navigation |
| A–Z | Type a name to jump to it | proposed | Finder's type-select |
| ⌘[ ⌘] | Back · forward between places | proposed | Finder, Music |
| ⌘F ⌘K | Search field | built | Music ⌘F, Spotify ⌘K; ⌘F stops being Find Album and both go to the field |
| Esc | Close the card · clear the search | proposed | macOS |
| **Views and panes** | | | |
| ⌘1 ⌘2 ⌘3 | As Shelf · Grid · List | built | Finder's ⌘1–⌘4 pattern (#108) |
| ⌘4 | As Columns | proposed | Finder's pattern; Finder's own order puts columns at ⌘3 |
| ⌘I | The chosen album in the inspector | proposed | Music's Get Info |
| ⌥⌘S | Show or hide the sidebar | built | Finder |
| ⌥⌘I | Show or hide the inspector | built | Finder's Show Inspector |
| ⇧⌘M | Mini Player | built | Music |
| ⌃⌘F | Full screen | proposed | macOS |
| **Library and app** | | | |
| ⌘N | New playlist | proposed | Music |
| ⌥⌘N | New smart playlist | proposed | Music |
| ⌫ | Remove from the playlist | proposed | Music |
| ⌥⌘U | Up Next, when the inspector shows it again (#193) | proposed | Music's Show the queue |
| ⌘R | Refresh the library · check the server | proposed | Music's Refresh |
| ⌘, | Settings | built | macOS |
| ⌘/ | Keyboard Shortcuts | proposed | Spotify |
| ⇧⌘? | Help | proposed | macOS |
| ⌘0 | The library window | proposed | Music |

Sources, read 2026-12-08: Apple's "Keyboard shortcuts in Music on Mac"
(support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac); Apple's "Mac keyboard shortcuts"
for Finder (support.apple.com/en-us/102650); Spotify's "Keyboard shortcuts"
(support.spotify.com/us/article/keyboard-shortcuts/). Music's guide lists → and ← for the next
song in a list, while its Controls menu shows ⌘→ and ⌘← for Next and Previous (from the app, not
the guide); B-Sides keeps the menu's, since plain arrows move the shelf. Finder's views run icons,
list, columns, gallery on ⌘1–⌘4; B-Sides keeps ⌘1–⌘3 as built (#108) and adds Columns at ⌘4.

## Settings (#198, proposed)

The owner: "Think about settings allowing to configure lot in app" and then "Organize settings
according to apple guidelines." Drawn on page 06 (`S.1`–`S.6`), each row tagged built (in
Settings today) or proposed. Every setting goes through `StorageLocation.defaults` and survives
updates.

**Following Apple's Human Interface Guidelines → Settings**
(developer.apple.com/design/human-interface-guidelines/settings, read 2026-12-08):

- Settings… in the app menu, ⌘,; never a settings button in a window's toolbar.
- A toolbar of panes that can't be customised and always shows the active one, General first and
  Advanced last; the window's title is the pane's name.
- Minimise and zoom dimmed. The window keeps a fixed width (680 pt), and its height follows the
  pane. It opens on the last pane used.
- Few settings, good defaults. The HIG says "Minimize the number of settings you offer" and
  "Respect people's systemwide settings and avoid including redundant versions of them". So there
  is no Appearance, text size, audio output or shortcut editor of our own: the Mac's own settings
  hold those. Thin panes were merged, eight drafts down to six.
- Each pane is a grouped form, as SwiftUI's `Form` with `.formStyle(.grouped)`: section headers,
  labels on the left, controls on the right, and footnotes under a section. Changes take effect
  at once, with no OK, Cancel or Apply.
- Destructive actions are plain buttons ending in "…" that ask first: Sign Out…, Remove…,
  Reset….

| Pane | Setting | Default | Today |
| --- | --- | --- | --- |
| General | Open at launch | Where I left off | proposed |
| General | Start new places as | Shelf | proposed |
| General | Return on a chosen album or track | Plays the album | fixed (#153) |
| General | Space on the shelf or grid | Opens the album card | fixed (#151) |
| General | Shelf density | Regular | proposed |
| General | Album grid under the shelf | On | proposed |
| Playback | Crossfade, only between albums | Off | proposed; albums always gapless (#9) |
| Playback | Volume levelling (Plex's loudness) | Album | proposed |
| Playback | Streaming quality | Original | proposed |
| Playback | Shuffle albums, not tracks | Off | proposed |
| Library | Server and library, Choose Another Library… | — | built |
| Library | Refresh automatically (Refresh Library ⌘R in Controls) | Every hour | proposed |
| Library | Ignore "The" and "A" in names | On | proposed |
| Library | Group compilations as Various Artists | On | proposed |
| Downloads | Recently played: on this Mac, keep up to, Remove… | 5 GB | built |
| Downloads | Downloaded albums, Remove… | — | built |
| Downloads | Download quality | Original | proposed |
| Accounts | Plex account, Sign Out… (Leave the Demo in the demo) | — | built |
| Accounts | Last.fm, Disconnect | — | built (#130) |
| Accounts | Scrobble what I play | On | proposed |
| Advanced | Allow Plex's relay | On | proposed |
| Advanced | Keyboard Shortcuts: Show All… (⌘/) | — | proposed (#197) |
| Advanced | Reset All Settings… (keeps the sign-in, library and downloads) | — | proposed |

## Dark appearance (#199, proposed)

The owner: "Add dark mode (but not blackish black)", then "make dark mode a little less dark."
Drawn on page 06 (`D.1`–`D.4`). The design file's colour variables carry a light and a dark
value. The dark ones are graphite, a step above the first draft and never black: `bg` #2B2C30,
`surface` #323338, `panel` #3B3D42, `panel-2` #47494F, `line` #44464C, `ink` #F0F1F3, `ink-2`
#B6BAC1, `ink-3` #9096A0, `on-ink` #2B2C30. The glass layers sit lighter still, about #3E–#46 at
the glass's opacity. Text keeps at least 4.5:1 on `bg`: `ink` about 12:1, `ink-2` about 7.2:1,
`ink-3` about 4.7:1. The grayscale look holds (#102). The selected row is a light well with dark
text, the seekprint plays light grey over dark grey, and only the covers bring colour. B-Sides
follows the Mac's Light or Dark appearance; it has no setting of its own (Settings, above).

## The queue

What plays next, in two tiers (`PlayQueue` in `BSidesKit`, #10); the Up Next screen shows both.

- **Up next:** what the user queued. "Play next" puts tracks at its front, "Add to queue" at its
  end. It always plays first.
- **The source:** the album or list the music came from. It continues where it left off once up
  next is empty, and the queue stops at its end.
- **Playing a new album keeps up next:** the user queued those tracks on purpose.
- **Back** restarts the track when it's more than 3 seconds in. Otherwise it steps through the
  source; from a queued track it returns to the source track that played before it (#9).
- **Tapping a track** in up next plays it and drops the queued tracks before it; tapping one in the
  source jumps there, and up next still plays after it. The source shows whole, played tracks
  included and dimmed, so any of them can be played again (#98).
- Both tiers can be reordered and edited; the current track and what already played can't. The
  queue, and how far into the track playback is, survive a relaunch.
- **Shuffle** (#77) reorders the rest of the source at random; the current track keeps playing,
  what already played keeps its place, and up next keeps the order the user gave it. Turning it
  off puts what's left of the source back in its own order. While shuffled, playing an album
  starts from a random track (from the chosen one, for a click on a track) and the others follow
  shuffled, so the whole album plays, as in the Music app.
- **Repeat** (#77) cycles off → all → one, as in the Music app. All: once up next and the source
  are done, the source starts again from its top (in the same order, shuffled or not), and Back
  on its first track goes round to its last. One: a track that ends plays again, gapless, and
  counts as a new play for Plex; Next and Back still move on.
- Shuffle and repeat are saved with the queue, and stay as they are when the queue empties or
  another library opens; a queue saved before them loads with both off.
- **Playing** (#9): `Player` in `BSidesKit` drives the queue through an `AudioEngine`
  (`AVQueuePlayer`), keeping the next track loaded so an album plays gapless. FLAC, ALAC, AAC and
  MP3 play as stored; anything else streams from the server's transcoder as HLS with AAC, which
  isn't gapless. The queue stops at its end. The lock screen, Control Center, the Mac's Now
  Playing and headphone buttons control it, shuffle and repeat included (`NowPlaying`, #77); AirPlay comes from the system picker.
- **One player per app** (#43): `PlaybackSession` points it at the library on the shelf. The saved
  queue comes back at launch only into the library it was saved from; opening another library
  empties it, since rating keys belong to one server. The demo plays made-up audio, quiet ticks
  as long as each track, written on first play to the cache folder.
- **Reporting** (#58): one `PlexReporter` per chosen server, next to the player, sends waiting
  updates when the app comes back to the foreground and when the network returns. Switching
  server keeps the old server's outbox for when it's chosen again; sign-out deletes them all
  (docs/decisions.md). The demo reports nothing.

## Offline

Music stays on the device so it plays again without the network, and when the server can't be
reached (#128). The design file draws the download menu and button in `Mac · Album menu, download (#150)`; the rest isn't drawn yet (#133).

- **The audio cache** (`AudioStore`, `CachingTrackSource` in `BSidesKit`): every track that
  plays, and the two queued after it, is kept on disk, up to the limit set in Settings → Storage
  (1 to 50 GB, 5 GB to start). Past the limit the least recently played go first, never the
  tracks playing, just played or loaded next. A track that isn't on disk streams as before while
  its whole file is fetched beside it; from then on it plays from disk, so a replay or a skip back
  uses no network. Transcoded tracks (HLS) aren't kept yet (#132). Why download-then-play rather than
  caching the stream itself: docs/research.md → Audio cache.
- **Where it lives:** `Application Support/B-Sides/Audio/<server>/`, excluded from backup, with
  `manifest.json` (versioned, relative paths only) and `files/<rating key>.<ext>`. Never in
  Caches, which the system may empty: it survives every update and migrates (AGENTS.md → Ground
  rules). Sign-out removes it with the library cache; Settings → Storage → Remove Music From
  This Device removes it but for the tracks playing.
- **Offline mode:** when the shelf opens from the cache and the server hasn't answered, the player
  plays only what's on disk. Albums with no track on disk are dimmed to 30 % on the shelf, in the
  grid and in the list; playing a dimmed album does nothing, and playing one that's partly on disk
  queues the tracks that are. Play reports wait in the server's outbox (#11) and go out when it
  answers. Until the server answers, the seekprint shows no levels.
- **Downloads** (#23, `DownloadedAlbum` in the same store): a download button beside Play, in the
  Mac's Album pane, on the album card (#151) and under the iPhone's shelf; an arrow, then a ring
  in ink that fills as the tracks arrive (a click cancels), then a tick (a click offers to remove
  it). **Every album offers it** (#150; the owner: "no download option"): a right-click on a
  record on the shelf (the one under the pointer), a card in the grid under the shelf or in the
  grid view, or a row in the list opens Play, then Download, Cancel Download while it comes, or
  Remove Download once it's on disk (`AlbumDownloadMenuItem`); Now Playing's cover and title
  have the same menu for the playing album, with Go to Album. A menu's Remove asks nothing more,
  as the Offline view's doesn't; the button's tick still asks first. A download needs
  the server, to list the album's tracks; it's saved at once, so it survives a relaunch, and what
  it misses is fetched when the server next answers. Downloaded tracks never count toward the
  limit and are never evicted; removing a download deletes its files. On the iPhone downloads go
  through a background `URLSession`, so they go on while the app is suspended; a file that lands
  while the app isn't running waits in the store's `inbox/` until it next opens.
- **The Offline view** (the Mac sidebar's Offline, with a count): the kicker ("2 ALBUMS ·
  340 MB"), the "Offline" title, then each download newest first with its cover, title, artist,
  its size or how far it got, and a button to remove or cancel it; a double click plays it. With
  none, "No Downloads". The iPhone lists them in Settings → Storage until it has an Offline tab
  (#4). Settings → Storage shows Recently Played (the cache) and Downloads apart, each with its
  Remove button.
- **The demo** keeps its made-up tracks the same way, so all of this works without an account;
  `-BSidesOffline YES` in a debug build plays as if the server were away, and with
  `-BSidesAutoplay YES`, `-BSidesDownload <n>` downloads the n albums after the one it plays.

## Statistics

The Mac's Statistics screen (sidebar → Statistics, #130), from the listening history. Its look
comes from the owner's other designs' statistics pages: a report rather than a dashboard. Not
drawn in the design file yet (#136); the iPhone's comes later (#137).

- **A report:** each section has a mono kicker, a sentence headline in the display face that says
  what the numbers found ("Sundays at 2 pm", "Mostly ambient"), a one-line lede, then a heavy rule.
- **The key band:** big display numerals with a small mono unit and a mono label beneath,
  separated by hairlines: hours, plays, artists, albums, the share heard out, the day streak.
- **Small multiples:** charts sit in cells between hairline rules, each with a mono label above
  and a mono note below. Swift Charts, no chart chrome beyond dotted grid lines and mono ticks.
- **Grayscale:** heatmaps run from the panel grey to ink; bars are grey with the leader in ink;
  genres stack in greys from ink down. The covers in On repeat and On this day are the only
  colour.
- **Period pills** in the mono face (7 days, 30 days, 12 months, all time), the chosen one ink,
  kept between launches. They change the key band, the rankings and the hour heatmap; the
  calendar, months and genres always cover the last year.
- **Sections:** On repeat (the top five covers, then artists and tracks with bars), Rhythm (hour
  × weekday, hours per month, a year of listening days), Taste (genres by month), On this day
  (earlier years' albums on today's date).

## Liquid Glass

On iOS; the Mac uses the system's own glass in its sidebar, has no toolbar (#95), and one
floating glass control of its own: the button that brings back the hidden inspector (#152).

On the Mac, the translucent window (#191, proposed) widens it: the sidebar and the inspector
become floating glass layers over the content, and the sort chips, the view switch, the column
browser's path bar glass capsules; the inspector's show/hide button is a capsule of its own
beside the view switch (#197). Content may pass under the
glass, blurred; the glass itself never goes on covers, the shelf, the grid, lists, lyrics or the
album card, and no wash of the cover's colours sits behind it (Look, #102).

- Glass is for controls: the floating tab bar (Listen, Shelf, Offline) with a separate search
  circle, the mini player as an accessory above it, navigation buttons and segmented controls.
- Never on content: covers, the shelf, lists and lyrics stay solid.
- Content fades out under the controls at the bottom edge.

## Look

- **Grayscale** (#102): the interface has no colour of its own; colour comes only from the
  covers. What the design once drew in its Dummy blue `#1F45C2` is ink `#0E0F12` (the dot under the
  middle record, the A–Z bar's letter, the middle album's card, the playing track), the app's
  accent colour is grey, and Now Playing's wash is a neutral grey. The seekprint plays in dark
  grey `#3B3F47` over light grey `#D9DCE1`. The artist line under the shelf and in the album
  inspector is grey, in the mono face in capitals like the kicker, so the title carries the
  weight; in Now Playing and the mini player it's grey in the UI face at regular weight.
- **Type:** display Fira Sans Extra Condensed 800 (OFL, bundled), UI San Francisco (Inter in the
  design), metadata IBM Plex Mono (OFL, bundled). The app bundles Fira's ExtraBold and Plex Mono's
  Regular and Medium (`App/B-Sides/Fonts/`, #51); bolder mono weights take Medium. Captions and
  titles scale with Dynamic Type; text sized by the shelf's geometry (spine years, the A–Z bar,
  the spine letters) keeps its size.
- **Surface:** a calm light grey; the dark scheme starts with the Lyrics screen.

## Taste

The owner's visual feedback, so later screens don't repeat a mistake.

- 2026-12-07: "I don't really need that vinyl vibe, but I like visual part of selecting albums."
  No turntables or discs; the sleeves stayed (see below).
- 2026-12-07: Our own palette, type, names and details throughout; nothing copied.
- 2026-12-07: "Let's do shelf view and scroll through items better. […] Also for iOS use new
  liquid design." The shelf replaced my cover-slice lens; Liquid Glass on iOS.
- 2026-12-07: "That doesn't look like CD sides" and "carousel shall have reversed curvature."
  The row curves away from the viewer, the middle closest.
- 2026-12-07: "Looks not great. […] with vinyl spines." CD jewel cases were dropped for record
  sleeves. When the owner likes a geometry, build it faithfully and put our own look on it.
- 2026-12-07: "That looks sweet," on the record-sleeve shelf.
- 2026-12-08: "album in center should be visible in full and nicely turning away on scrolling."
  The middle record faces you with its whole cover, and turns away toward its side as the shelf
  rolls, instead of standing spine-on (#85).
- 2026-12-08: "Track wave pattern shall be more elegant and less repetative." The seekprint's
  bars became fine and smoothed into an envelope, and the demo's levels shaped like songs that
  never repeat (#97).
- 2026-12-08: "Elements don't need to have a focus ring. Do we need a top navbar? Shdow beneath
  albums looks bad. Empty space below carousel." No focus rings on the Mac; no toolbar, with
  search in the sidebar and the transport in Now Playing or the sidebar's strip; no shadow under
  the records; the space under the Mac's shelf filled, first by a taller shelf, now by the album
  grid (#95, #104).
- 2026-12-08: "Not a solid pattern on hotkeys." One scheme for the Mac's shortcuts, every one in
  a menu: plain keys for the shelf, ⌘ and an arrow for playback, ⌘ and a letter to go somewhere,
  ⌥⌘ and a letter for the panes (On the Mac → Keys, #96).
- 2026-12-08: "weveform shall be shades of gray" and, of the blue artist line, "don't like this
  color (use grayscale) weight and font." The interface went grayscale: no blue anywhere, the
  seekprint dark grey over light grey, the artist line grey in the mono face (Look, #102).
- 2026-12-08: "why do keep adding it? IT's barely used," of the toolbar, and "it's empty!" of
  the band under the shelf. No toolbar at all, not even the system's sidebar and inspector
  buttons (#95).
- 2026-12-08: "this is a much better design," of the frame `Mac · Shelf`: the Mac window follows
  it, with the album grid under the shelf filling the window's height (#104).
- 2026-12-08: "don't like how songs got hidden. Shall display full album." Now Playing lists the
  whole album, the played tracks dimmed and the current one marked, instead of only what's left
  (#98).
- 2026-12-08: "let's have another iteration on design in pen. I need more modern design with less
  of panels and more liquid and translucency. Also want to have panels view (like a finder in
  mac) artist - album - tracks, etc. And let's think about the flow and user journey." The Mac
  window drawn translucent, the sidebar and inspector as floating glass over edge-to-edge content,
  a Finder-like column browser (⌘4), and a journey board for every flow (pages 04 and 05, #191).
- 2026-12-08: "controls are taking way too many space and overall songs liks takes 2/5 of the
  height. LEt's start simple - no queue, just songs of current album." Now Playing went compact:
  a small cover beside the title, the times on the seekprint's line, one slim transport row with
  the volume in it, and the album's songs in the rest, two thirds of the height; the queue's
  section and its Clear left the inspector (#193).
- 2026-12-08: "flac, direct, starts could be moved up, below album title. WDYT?", "from Dummy?
  Why?" and "[11 songs · 49 min] shall be below songs, like total row." The format badge and the
  stars share a row under the title and artist, the list lost its "FROM · album" header, and the
  count and length close the list as a total row (#193).
- 2026-12-08: "floating in a wierd way button to open side panel looks strange. Place it in the
  same row as other buttons / flac, direct, starts could be moved up, below album title. WDYT? /
  from Dummy? Why? / [11 songs · 49 min] shall be below songs, like total row. Here and on
  journeys let's make sure application could be controled from keyboard, let's make help section,
  settings, and make hotkeys as common as possible to other similar apps. Think about settings
  allowing to configure lot in app. Add dark mode (but not blackish black)". The inspector's
  button joined the view switch; the badge and stars moved under the title; the "FROM" head went
  and the song count became a total row; every journey gained its keyboard path; shortcuts follow
  Music and Finder; a Help section, Settings in tabs and a graphite dark appearance were
  drawn (#197, #198, #199).
- 2026-12-08: "show last button in a separate group." The inspector's show/hide button became a
  small glass capsule of its own beside the view switch, not a fifth segment inside it (#197).
- 2026-12-08: "make dark mode a little less dark. Organize settings according to apple guidelines."
  Every dark grey went up a step, from about #1D to #2B for the window, with the glass lighter
  still. Settings became six panes after Apple's HIG, with no settings that repeat the system's
  (#198, #199).
- 2026-12-08: "feels like I want something apart from colums of text on default background", on
  the column browser. Three variants were drawn for the owner to pick from (`2.V`, #191): an
  ambient cover backdrop, cover-led columns and an album stage in the cover's colour.
- 2026-12-09: "Don't like any. It shall be very simple. Maybe add vetical lines?", on the three
  variants. The column browser stays plain text columns, with a 1 pt hairline between them as in
  Finder; no backdrop, portraits, stage or colour wash (#191).
