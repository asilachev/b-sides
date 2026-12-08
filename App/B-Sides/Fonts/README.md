# Fonts

The design's two bundled faces (docs/design.md → Look, #51). Both are under the SIL Open Font
License 1.1, which lets us bundle and sell them with the app as long as each copy carries the
copyright notice and the licence; the licence texts sit next to the fonts and ship in the app.
The files are unmodified copies of upstream's.

`AppFonts` registers them at launch; `Typeface` uses them by PostScript name.

| File | PostScript name | Version | Source | Licence |
| --- | --- | --- | --- | --- |
| `FiraSansExtraCondensed-ExtraBold.ttf` | `FiraSansExtraCondensed-ExtraBold` | 4.203 | [google/fonts](https://github.com/google/fonts/tree/58a09d2cacf62eb6322bb3bbc890fd4d5cdfd816/ofl/firasansextracondensed) at commit `58a09d2`, `ofl/firasansextracondensed/` | [`FiraSansExtraCondensed-OFL.txt`](FiraSansExtraCondensed-OFL.txt): OFL 1.1, copyright 2012-2015 The Mozilla Foundation and Telefonica S.A. |
| `IBMPlexMono-Regular.ttf` | `IBMPlexMono` | 2.005 | [IBM/plex release `@ibm/plex-mono@2.5.0`](https://github.com/IBM/plex/releases/tag/%40ibm%2Fplex-mono%402.5.0), `ibm-plex-mono.zip` → `fonts/complete/ttf/` | [`IBMPlexMono-OFL.txt`](IBMPlexMono-OFL.txt): OFL 1.1, copyright 2017 IBM Corp., Reserved Font Name "Plex" |
| `IBMPlexMono-Medium.ttf` | `IBMPlexMono-Medm` | 2.005 | as above | as above |

`IBMPlexMono-OFL.txt` is the release's `LICENSE.txt`; `FiraSansExtraCondensed-OFL.txt` is
google/fonts' `OFL.txt` for the family. They are renamed only because the app bundle keeps its
resources in one folder.

SHA-256, to check a copy against upstream's:

```
056cad28b3697bf0a093eb49e55d02e873b1de1eb4ed64467c8c80b10c6750e9  FiraSansExtraCondensed-ExtraBold.ttf
7c6fbddca4b700be918f5f6183d9bd4464fa427fe435f0b480d77fe2bb8c5a43  IBMPlexMono-Regular.ttf
98fbd727aae340b236955879dabed4d991aac9e8e90b3b2a67ce4a59221cc97c  IBMPlexMono-Medium.ttf
```

To update a face, download it from the same source, replace the file, and update its row and
hash here.
