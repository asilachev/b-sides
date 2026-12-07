# B-Sides

A native iPhone and Mac player for the music on your own Plex server, browsed as a shelf of record
sleeves: the album in the middle stands spine-on, and the ones beside it turn their covers toward
it.

**Status:** planning. The design is done; the build order is in [docs/plan.md](docs/plan.md).
Screenshots come with the app (#26, #27).

## Build

The app's logic lives in the `BSidesKit` Swift package. With Swift 6.2 or later, this runs what
CI runs on every pull request:

```sh
scripts/check
```

The app itself (iOS 26 and macOS 26, SwiftUI) arrives with #1 and needs Xcode.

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
