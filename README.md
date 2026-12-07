# B-Sides

A native iPhone and Mac player for the music on your own Plex server, browsed as a shelf of record
sleeves: the album in the middle stands spine-on, and the ones beside it turn their covers toward
it.

**Status:** early. The app signs in with plex.tv, loads a music library and opens the shelf; the
build order is in [docs/plan.md](docs/plan.md).
Screenshots come with the app (#26, #27).

## Build

B-Sides is one SwiftUI app for iOS 26 and macOS 26, in `App/B-Sides.xcodeproj`; its logic lives
in the `BSidesKit` Swift package. With Xcode 27.2 or later selected (`xcode-select -p`), this runs
what CI runs on every pull request: the package's tests, then the app built for the iPhone
simulator and for the Mac.

```sh
scripts/check
```

To run it, open `App/B-Sides.xcodeproj` in Xcode and pick an iPhone simulator or My Mac. The
first screen signs in with plex.tv, then lists your servers and their music libraries; "Try the
Demo" opens a made-up library with no account. On the Mac, signing in needs a build signed with a
development team, because the token lives in the Keychain (#61).

## Privacy

B-Sides talks only to your Plex servers and to plex.tv for sign-in. It has no analytics, no
accounts of its own and no backend.

## Licence

The code is licensed under the [GNU General Public License v3.0](LICENSE).

Not covered by the licence: the B-Sides name and icon. Plex is a trademark of Plex, Inc.; B-Sides
is an independent app and isn't affiliated with or endorsed by Plex.

**Contributing:** by opening a pull request you agree that your contribution may be distributed
under the GPLv3 and, as part of B-Sides, through Apple's App Store under its terms.

## Credits

- Fonts: Fira Sans Extra Condensed and IBM Plex Mono, both under the SIL Open Font License.
- Demo library: every artist, album and track in the tests, previews and screenshots is made up by
  `scripts/demo-library.py`, and every demo cover is drawn in code (`DemoCover`). No real music
  data or album art is in the repo.
