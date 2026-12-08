#!/usr/bin/env python3
"""Writes the made-up demo library as Plex-shaped JSON (#3).

Tests, previews and screenshots never use real Plex data (AGENTS.md → Ground rules), so every
artist, album and track here is invented from the word lists below, and the output is the same on
every run. Run it from the repo root after changing it, and commit the JSON it writes:

    scripts/demo-library.py

The shapes follow Plex Media Server's JSON (docs/research.md → Plex API): a `MediaContainer` with
`Directory` for library sections and `Metadata` for artists, albums and tracks.
"""

import json
import random
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "BSidesKit/Sources/BSidesDemo/DemoLibrary"
SECTION = "7"
ALBUM_COUNT = 120
# 2023-11-14, so "added" dates look plausible and stay fixed.
EPOCH = 1_700_000_000

rng = random.Random(20261207)

# Artist names: two invented words, or "The" and a plural. Unlikely pairs on purpose, so none is
# a real act.
FIRST = [
    "Velvet", "Paper", "Copper", "Quiet", "Lantern", "Marble", "Saffron", "Hollow", "Static",
    "Juniper", "Neon", "Pale", "Orchard", "Tin", "Glass", "Cobalt", "Amber", "Northern", "Slow",
    "Wild", "Silver", "Dusk", "Linen", "Clay",
]
SECOND = [
    "Harbor", "Moths", "Engines", "Atlas", "Ferns", "Signals", "Radios", "Gardens", "Comets",
    "Tides", "Kites", "Herons", "Rooms", "Stations", "Ribbons", "Owls", "Rivers", "Parades",
]
SOLO_FIRST = ["Mara", "Otis", "Ines", "Teo", "Lumi", "Cass", "Rafe", "Noor", "Elio", "Vera"]
SOLO_LAST = ["Quill", "Ashgrove", "Delacroix-Finn", "Ostrander", "Vale", "Brightwater", "Kessel"]

TITLE_WORDS = [
    "Morning", "Static", "Blue", "Hours", "Weather", "Small", "Lights", "Cities", "Summer",
    "Machines", "Echo", "Northern", "Gold", "Paper", "Rooms", "Drift", "Signal", "Field",
    "Night", "Swim", "Harvest", "Window", "Satellite", "Orange", "Low", "Tide", "Second",
    "Glass", "Avenue", "Fever", "Waves", "Velvet", "Ghost", "Spring", "Radio", "Island",
]
LONG_TITLES = [
    "Everything We Said in the Car on the Way Back From the Coast That Summer",
    "A Short Collection of Songs About Long Distances and the People Who Drive Them",
    "Notes Toward an Understanding of Weather, Recorded Mostly at Night",
    "If the Lights Go Out Again Tonight, Meet Me Where the River Bends",
]
TRACK_WORDS = [
    "Intro", "Coastline", "Low Light", "Paper Planes", "Undertow", "Halfway", "Signal Fire",
    "Slow Burn", "Afterglow", "Northbound", "Glasshouse", "Overpass", "Lullaby", "Static Bloom",
    "Long Way Home", "Daybreak", "Sleepwalker", "Echo Park", "Satellites", "Outro",
]
GENRES = ["Indie", "Electronic", "Jazz", "Folk", "Ambient", "Soul", "Rock", "Pop"]
# Plex's styles narrow a genre (docs/research.md → Plex API → Genres and styles, #107). Generic
# style names, a few per genre; an album gets up to two of its genre's.
STYLES = {
    "Indie": ["Dream pop", "Slowcore", "Jangle pop"],
    "Electronic": ["Downtempo", "Trip hop", "House", "IDM"],
    "Jazz": ["Cool jazz", "Hard bop", "Modal"],
    "Folk": ["Chamber folk", "Folk rock"],
    "Ambient": ["Drone", "Downtempo", "Field recordings"],
    "Soul": ["Neo-soul", "Northern soul"],
    "Rock": ["Post-rock", "Shoegaze", "Folk rock"],
    "Pop": ["Synth-pop", "Chamber pop", "Dream pop"],
}
# The music section's stations, as `/hubs/sections/{id}?includeStations=1` lists them in the
# hub `music.stations` (docs/research.md → Plex API → Stations, #107): the four Plex makes for
# every music library. The demo's server plays them from the made-up tracks (`DemoPlexLibrary`).
STATIONS = [
    ("1", "Library Radio"), ("2", "Deep Cuts Radio"), ("3", "Time Travel Radio"),
    ("4", "Random Album Radio"),
]
# Plex's moods (#127). Generic words; an album gets up to two.
MOODS = ["Calm", "Brooding", "Playful", "Wistful", "Warm", "Restless", "Dreamy", "Intense"]
# The server's own playlists, as `/playlists?playlistType=audio` lists them (docs/research.md →
# Plex API → Playlists, #127): a plain one and a smart one, which B-Sides only reads.
PLAYLISTS = [("9001", "Rainy Sundays", False), ("9002", "Five Stars", True)]
LABELS = ["Lantern Records", "Small Hours", "Tidewater Sound", "Copperline", "Field Notes Music"]
# Collections, countries and similar artists (#126; docs/research.md → Plex API → Artist and
# album details); the albums' moods are #127's, above. Collections are named the way an owner
# might name theirs.
COLLECTIONS = ["Desert Island", "Sunday Morning", "Rainy Days", "Road Trips"]
COUNTRIES = ["Iceland", "Portugal", "Canada", "New Zealand", "Japan", "Chile", "Ireland"]
CODECS = [("flac", "flac", 1011), ("alac", "m4a", 980), ("aac", "m4a", 256), ("mp3", "mp3", 320)]

# Made-up words for the About tab's summaries and the Lyrics tab (#80). Every text is drawn from
# its own item's generator, seeded by its rating key, so the shared generator, and every name
# and number drawn from it, stays as it was.
SUMMARY_OPENINGS = [
    "Recorded over {n} winters in a converted boathouse,",
    "Written mostly on night buses between two small towns,",
    "Pieced together from {n} years of voice memos,",
    "Made in a borrowed church hall with one good microphone,",
    "Tracked live to tape across {n} long weekends,",
]
SUMMARY_MIDDLES = [
    "it trades the band's early noise for patient, wide-open arrangements.",
    "it leans on brushed drums, warm organ and close harmonies.",
    "it sets small domestic stories against slow, rolling synths.",
    "it is the sound of a group learning to leave space.",
    "it keeps the songs short and the melodies stubborn.",
]
SUMMARY_CLOSINGS = [
    "Fans still argue about the closing track.",
    "It was pressed in a small run and sold out at shows.",
    "The cover was painted by a friend of the band.",
    "Critics called it quietly confident.",
    "Several songs became staples of their live set.",
]
ARTIST_OPENINGS = [
    "Formed in a coastal town that only has one venue,",
    "Started as a bedroom project and grew into a touring band,",
    "Met at a community choir and never quite left,",
    "Began by playing covers at weddings,",
]
ARTIST_MIDDLES = [
    "they write about weather, distance and the people in between.",
    "they mix folk songwriting with patient electronic textures.",
    "they are known for long, slowly building live shows.",
    "they release music on small labels and hand-printed sleeves.",
]
LYRIC_LINES = [
    "We left the lights on in the hall", "The radio hums a song we used to know",
    "Count the windows on the morning train", "Hold the line until the weather turns",
    "Paper boats along the gutter", "Every signal fading into blue",
    "I kept your letters in a coat I never wear", "The tide comes in and takes the names away",
    "Meet me where the streetlights end", "Slow down, the night is long enough",
    "Static on the overpass tonight", "We were only halfway home",
    "Someone's singing two floors down", "Turn the dial until it sounds like you",
    "All the clocks are running late", "Golden hour on the parking lot",
]


def summary(seed, openings, middles, closings=None):
    r = random.Random(seed)
    text = r.choice(openings).format(n=r.randrange(2, 6)) + " " + r.choice(middles)
    if closings:
        text += " " + r.choice(closings)
    return text


def lyrics(seed, duration_ms):
    """Made-up lyrics for a track: synced LRC for about half, plain text for the rest."""
    r = random.Random(seed)
    verse = r.sample(LYRIC_LINES, 4)
    chorus = r.sample(LYRIC_LINES, 2)
    lines = verse[:2] + [""] + chorus + [""] + verse[2:] + [""] + chorus
    timed = r.random() < 0.5
    if not timed:
        return False, "\n".join(lines) + "\n"
    start, end = 8.0 + r.random() * 6, duration_ms / 1000 - 10
    step = max((end - start) / len(lines), 2.5)
    out = []
    for index, line in enumerate(lines):
        at = start + index * step
        out.append(f"[{int(at // 60):02d}:{at % 60:05.2f}]{line}")
    return True, "\n".join(out) + "\n"


def add_details(artists, albums):
    """Collections on the albums; genres, styles, moods, countries and similar artists on the
    artists (#126). From its own generator, so every other value stays as it was. An artist's
    tags are its albums' most common ones, as Plex's agent would roughly agree; its similar
    artists mix names in the library with invented ones that aren't, as Plex's do."""
    detail_rng = random.Random(20261209)
    for album in albums:
        if detail_rng.random() < 0.25:
            album["Collection"] = [{"tag": detail_rng.choice(COLLECTIONS)}]

    in_library = [a["title"] for a in artists if a["title"] != "Various Artists"]
    for artist in artists:
        if artist["title"] == "Various Artists":
            continue
        own = [a for a in albums if a["parentRatingKey"] == artist["ratingKey"]]

        def common(key, limit):
            counts = {}
            for album in own:
                for tag in album.get(key, []):
                    counts[tag["tag"]] = counts.get(tag["tag"], 0) + 1
            ranked = sorted(counts, key=lambda tag: (-counts[tag], tag))[:limit]
            return [{"tag": tag} for tag in ranked]

        for key, limit in (("Genre", 2), ("Style", 3), ("Mood", 3)):
            tags = common(key, limit)
            if tags:
                artist[key] = tags
        artist["Country"] = [{"tag": detail_rng.choice(COUNTRIES)}]
        others = [name for name in in_library if name != artist["title"]]
        similar = detail_rng.sample(others, detail_rng.choice([1, 2, 3]))
        # Names that aren't in the library: Plex's list comes from its online agent.
        while len(similar) < 5:
            name = f"{detail_rng.choice(FIRST)} {detail_rng.choice(SECOND)}"
            if name not in in_library and name not in similar:
                similar.append(name)
        artist["Similar"] = [{"tag": name} for name in similar]


def artist_names():
    names = set()
    while len(names) < 30:
        if rng.random() < 0.25:
            names.add(f"The {rng.choice(FIRST)} {rng.choice(SECOND)}")
        else:
            names.add(f"{rng.choice(FIRST)} {rng.choice(SECOND)}")
    while len(names) < 40:
        names.add(f"{rng.choice(SOLO_FIRST)} {rng.choice(SOLO_LAST)}")
    return sorted(names)


def title():
    words = rng.sample(TITLE_WORDS, rng.choice([1, 2, 2, 3]))
    return " ".join(words)


def sort_title(text):
    """Plex drops a leading article in titleSort."""
    for article in ("The ", "A ", "An "):
        if text.startswith(article):
            return text[len(article):]
    return text


# Cover palettes: background, ink, accent and a fourth corner, picked to look like printed sleeves
# rather than random colours. Plex's own cover colours (`UltraBlurColors`) carry them.
PALETTES = [
    ("1f45c2", "eeeeef", "f2b33d", "0e0f12"), ("e8dcc8", "c2412d", "1d3b53", "8a7f6c"),
    ("0e0f12", "f2b33d", "e8dcc8", "3a3d45"), ("2f5d50", "e9c46a", "f4f1de", "1b3a32"),
    ("f4f1de", "e07a5f", "3d405b", "81b29a"), ("6d2e46", "d5b9b2", "a26769", "ece2d0"),
    ("264653", "2a9d8f", "e9c46a", "f4a261"), ("faf3dd", "5f0f40", "fb8b24", "9a031e"),
    ("3d5a80", "98c1d9", "e0fbfc", "ee6c4d"), ("ffe8d6", "6b705c", "cb997e", "3f4238"),
    ("14213d", "fca311", "e5e5e5", "000000"), ("bc4749", "f2e8cf", "386641", "6a994e"),
    ("edede9", "d6ccc2", "1f45c2", "52525b"), ("8d99ae", "2b2d42", "ef233c", "edf2f4"),
    ("ffcdb2", "b5838d", "6d6875", "e5989b"), ("003049", "d62828", "f77f00", "fcbf49"),
]


def palette():
    return rng.choice(PALETTES)


def container(key, items, **extra):
    body = {"size": len(items), "totalSize": len(items), "offset": 0}
    body.update(extra)
    body[key] = items
    return {"MediaContainer": body}


def dump(body):
    """One item per line: small diffs, and no deeper indentation than that."""
    inner = body["MediaContainer"]
    items_key = "Metadata" if "Metadata" in inner else "Directory"
    head = {k: v for k, v in inner.items() if k != items_key}
    lines = [json.dumps(item, ensure_ascii=False, separators=(",", ":")) for item in inner[items_key]]
    header = json.dumps(head, ensure_ascii=False, separators=(",", ":"))[:-1]
    return ('{"MediaContainer":' + header + f',"{items_key}":[\n' + ",\n".join(lines) + "\n]}}\n")


def main():
    names = artist_names()
    next_key = 1000

    def key():
        nonlocal next_key
        next_key += 1
        return str(next_key)

    artists = []
    for name in names:
        artists.append({
            "ratingKey": key(), "key": None, "type": "artist", "title": name,
            "titleSort": sort_title(name), "addedAt": EPOCH, "updatedAt": EPOCH,
        })
        artists[-1]["summary"] = summary(int(artists[-1]["ratingKey"]), ARTIST_OPENINGS, ARTIST_MIDDLES)
    for artist in artists:
        artist["key"] = f"/library/metadata/{artist['ratingKey']}/children"
        artist["thumb"] = f"/library/metadata/{artist['ratingKey']}/thumb/{EPOCH}"

    # A compilation's tracks have their own artists; Plex files the album under "Various Artists".
    various = {
        "ratingKey": key(), "type": "artist", "title": "Various Artists",
        "titleSort": "Various Artists", "addedAt": EPOCH, "updatedAt": EPOCH,
    }
    various["key"] = f"/library/metadata/{various['ratingKey']}/children"
    artists.append(various)

    plan = []  # (artist, title, compilation)
    for index in range(ALBUM_COUNT):
        if index < 6:
            plan.append((various, f"{rng.choice(['Late Night', 'Sunday', 'Coastal', 'Neon'])} "
                         f"{rng.choice(['Sessions', 'Mixtape', 'Selections'])} Vol. {index % 3 + 1}",
                         True))
        elif index < 10:
            plan.append((rng.choice(artists[:-1]), LONG_TITLES[index - 6], False))
        else:
            plan.append((rng.choice(artists[:-1]), title(), False))
    # Doubles: the same title by two artists, and one artist with an album and its deluxe edition.
    plan[20] = (plan[20][0], "Second Nature", False)
    plan[21] = (next(a for a in artists[:-1] if a is not plan[20][0]), "Second Nature", False)
    plan[30] = (plan[31][0], plan[31][1] + " (Deluxe Edition)", False)

    albums, tracks, lyric_texts = [], [], {}
    # Styles draw from their own generator, so adding them left every other value as it was.
    style_rng = random.Random(20261208)
    # Moods, and the tracks' own plays, likewise (#127).
    mood_rng = random.Random(20261209)
    for index, (artist, album_title, compilation) in enumerate(plan):
        album_key = key()
        added = EPOCH + index * 86_400 * 3 + rng.randrange(86_400)
        year = None if index % 17 == 5 else rng.randrange(1968, 2026)
        album = {
            "ratingKey": album_key,
            "key": f"/library/metadata/{album_key}/children",
            "type": "album",
            "title": album_title,
            "titleSort": sort_title(album_title),
            "parentRatingKey": artist["ratingKey"],
            "parentKey": f"/library/metadata/{artist['ratingKey']}",
            "parentTitle": artist["title"],
            "studio": rng.choice(LABELS),
            "thumb": f"/library/metadata/{album_key}/thumb/{added}",
            "addedAt": added,
            "updatedAt": added,
            "Genre": [{"tag": rng.choice(GENRES)}],
            "UltraBlurColors": dict(zip(
                ("topLeft", "bottomRight", "topRight", "bottomLeft"), palette())),
        }
        # Not every server sends cover colours in album lists (docs/research.md → Plex API), and
        # some albums have no cover: a few demo albums lack each, so the shelf's fallbacks show
        # (#8): the cover's dominant colour, and a sleeve drawn for a missing cover.
        genre = album["Genre"][0]["tag"]
        styles = style_rng.sample(STYLES[genre], style_rng.choice([0, 1, 1, 2]))
        if styles:
            album["Style"] = [{"tag": style} for style in styles]
        moods = mood_rng.sample(MOODS, mood_rng.choice([0, 1, 1, 2]))
        if moods:
            album["Mood"] = [{"tag": mood} for mood in moods]
        if index % 10 == 6:
            del album["UltraBlurColors"]
        if index % 40 == 13:
            del album["thumb"]
        if year is not None:
            album["year"] = year
            album["originallyAvailableAt"] = f"{year}-{rng.randrange(1, 13):02d}-{rng.randrange(1, 29):02d}"
        if rng.random() < 0.4:
            album["viewCount"] = rng.randrange(1, 40)
            album["lastViewedAt"] = added + rng.randrange(1, 300) * 86_400
        if rng.random() < 0.2:
            album["userRating"] = float(rng.randrange(1, 6) * 2)

        # Every album has a summary for the About tab (#80), but a few, as a server's may not.
        if index % 9 != 3:
            album["summary"] = summary(
                int(album_key), SUMMARY_OPENINGS, SUMMARY_MIDDLES, SUMMARY_CLOSINGS)

        discs = 2 if index % 23 == 4 else 1
        per_disc = rng.randrange(4, 12)
        album["leafCount"] = discs * per_disc
        codec, container_name, bitrate = rng.choice(CODECS)
        # The audio stream's details for the format badge (#78), from the album's own generator
        # so the shared one, and every name and number drawn after it, stays as it was.
        album_rng = random.Random(int(album_key))
        if codec in ("flac", "alac"):
            bit_depth, sampling_rate = album_rng.choice(
                [(16, 44100), (16, 44100), (24, 96000), (24, 48000), (16, 48000)])
        else:
            bit_depth, sampling_rate = None, 44100
        for disc in range(1, discs + 1):
            for number in range(1, per_disc + 1):
                track_key = key()
                part_id = int(track_key) + 500_000
                duration = rng.randrange(95, 420) * 1000 + rng.randrange(1000)
                # Lyrics on some tracks (#80): a lyrics `Stream` (type 4), its text in lyrics.json.
                lyric_streams = []
                if random.Random(int(track_key) * 7 + 1).random() < 0.35:
                    timed, text = lyrics(int(track_key), duration)
                    lyric_id = part_id + 1_000_000
                    lyric_streams.append({
                        "id": lyric_id, "streamType": 4, "codec": "lrc" if timed else "txt",
                        "format": "lrc" if timed else "txt", "timed": "1" if timed else "0",
                        "key": f"/library/streams/{lyric_id}", "provider": "file",
                    })
                    lyric_texts[str(lyric_id)] = text
                stream = {
                    "id": part_id + 500_000, "streamType": 2, "codec": codec, "channels": 2,
                    "bitrate": bitrate, "samplingRate": sampling_rate,
                }
                if bit_depth is not None:
                    stream["bitDepth"] = bit_depth
                track = {
                    "ratingKey": track_key,
                    "key": f"/library/metadata/{track_key}",
                    "type": "track",
                    "title": rng.choice(TRACK_WORDS) if number > 1 or disc > 1 else "Intro",
                    "index": number,
                    "parentIndex": disc,
                    "parentRatingKey": album_key,
                    "parentKey": f"/library/metadata/{album_key}",
                    "parentTitle": album_title,
                    "parentThumb": album.get("thumb"),
                    "grandparentRatingKey": artist["ratingKey"],
                    "grandparentKey": f"/library/metadata/{artist['ratingKey']}",
                    "grandparentTitle": artist["title"],
                    "duration": duration,
                    "addedAt": added,
                    "updatedAt": added,
                    "Media": [{
                        "id": part_id - 1, "duration": duration, "bitrate": bitrate,
                        "audioChannels": 2, "audioCodec": codec, "container": container_name,
                        "Part": [{
                            "id": part_id,
                            "key": f"/library/parts/{part_id}/{added}/file.{container_name}",
                            "duration": duration, "container": container_name,
                            "Stream": [stream] + lyric_streams,
                        }],
                    }],
                }
                # The user's rating on some tracks (#78), from the track's own generator.
                track_rng = random.Random(int(track_key))
                if track_rng.random() < 0.15:
                    track["userRating"] = float(track_rng.randrange(1, 6) * 2)
                if album.get("viewCount") and mood_rng.random() < 0.7:
                    track["viewCount"] = mood_rng.randrange(1, album["viewCount"] + 1)
                if compilation:
                    track["originalTitle"] = rng.choice(artists[:-1])["title"]
                if track["parentThumb"] is None:
                    del track["parentThumb"]
                tracks.append(track)
        albums.append(album)

    add_details(artists, albums)

    sections = container("Directory", [
        {"key": SECTION, "type": "artist", "title": "Demo Music", "agent": "tv.plex.agents.music",
         "scanner": "Plex Music", "updatedAt": EPOCH, "scannedAt": EPOCH},
        {"key": "8", "type": "movie", "title": "Demo Films", "agent": "tv.plex.agents.movie",
         "scanner": "Plex Movie", "updatedAt": EPOCH, "scannedAt": EPOCH},
    ], title1="Plex Library")
    meta = {"librarySectionID": int(SECTION), "librarySectionTitle": "Demo Music",
            "identifier": "com.plexapp.plugins.library"}

    # The section's hubs with its stations; another hub first, as a server lists several.
    hubs = {"MediaContainer": {"size": 2, "librarySectionID": int(SECTION), "Hub": [
        {"hubIdentifier": "music.recent.added", "context": "hub.music.recent.added",
         "title": "Recently Added", "type": "album", "size": 0, "Metadata": []},
        {"hubIdentifier": "music.stations", "context": "hub.music.stations", "title": "Stations",
         "type": "playlist", "size": len(STATIONS), "Metadata": [
             {"key": f"/library/sections/{SECTION}/stations/{number}", "type": "playlist",
              "playlistType": "audio", "radio": True, "title": name}
             for number, name in STATIONS]},
    ]}}

    # Plex's playlists: a plain one of tracks picked from across the library, and a smart one
    # that Plex itself would fill with the five-star tracks. `playlist-items.json` maps each to
    # its tracks' rating keys, which `DemoPlexLibrary` answers `/playlists/{id}/items` from.
    playlist_rng = random.Random(20261210)
    five_stars = [t["ratingKey"] for t in tracks if t.get("userRating") == 10.0]
    items = {
        "9001": [t["ratingKey"] for t in playlist_rng.sample(tracks, 14)],
        "9002": five_stars,
    }
    by_key = {t["ratingKey"]: t for t in tracks}
    playlists = []
    for number, name, smart in PLAYLISTS:
        keys = items[number]
        playlists.append({
            "ratingKey": number, "key": f"/playlists/{number}/items", "type": "playlist",
            "title": name, "smart": smart, "playlistType": "audio", "leafCount": len(keys),
            "duration": sum(by_key[k]["duration"] for k in keys),
            "composite": f"/playlists/{number}/composite/{EPOCH}",
            "addedAt": EPOCH, "updatedAt": EPOCH,
        })

    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "playlist-items.json").write_text(json.dumps(items, indent=1) + "\n")
    (OUT / "hubs.json").write_text(json.dumps(hubs, ensure_ascii=False, indent=1) + "\n")
    for name, body in {
        "sections.json": sections,
        "artists.json": container("Metadata", artists, viewGroup="artist", **meta),
        "albums.json": container("Metadata", albums, viewGroup="album", **meta),
        "tracks.json": container("Metadata", tracks, viewGroup="track", **meta),
        "playlists.json": container("Metadata", playlists),
    }.items():
        (OUT / name).write_text(dump(body))
    # The lyrics' text by stream id, as `/library/streams/{id}` would serve it (#80).
    (OUT / "lyrics.json").write_text(json.dumps(lyric_texts, indent=1, sort_keys=True, ensure_ascii=False) + "\n")
    print(f"{len(artists)} artists, {len(albums)} albums, {len(tracks)} tracks → {OUT}")


if __name__ == "__main__":
    main()
