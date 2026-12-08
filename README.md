# B-Sides

A native iPhone and Mac player for the music on your own Plex server, browsed as a shelf of record
sleeves: the album in the middle faces you, and the ones beside it turn their covers toward it.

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
Demo" opens a made-up library with no account.

## Privacy

B-Sides talks only to your Plex servers, to plex.tv for sign-in, and to your own private iCloud
database. It has no analytics, no accounts of its own and no backend. Your plex.tv sign-in stays on the device: in the Keychain on
the iPhone, and on the Mac in a file only your user can read, inside the app's sandbox container
and left out of backups (#103).

Your listening history (what you played, when and for how long) stays on the device and, when
you're signed in to iCloud, syncs between your devices through your private iCloud database. Only
your iCloud account can read it; nobody else, the developer included, ever sees it (#130).

## iCloud

The listening history syncs through CloudKit once the build is set up for it; until then it stays
on each device. To turn it on, with a paid developer team:

1. In the developer portal, create the iCloud container `iCloud.com.silachev.bsides` and add it to
   the app id `com.silachev.bsides`.
2. In the `B-Sides` target's build settings, set `CODE_SIGN_ENTITLEMENTS` to
   `B-Sides-iCloud.entitlements` and `BSIDES_ICLOUD_CONTAINER` to `iCloud.com.silachev.bsides`,
   and sign with the team.
3. After the first sync from a development build, deploy the `Play` record type's schema to
   production in the CloudKit console, before a TestFlight build syncs.

## Licence

The code is licensed under the [GNU General Public License v3.0](LICENSE).

Not covered by the licence: the B-Sides name and icon. Plex is a trademark of Plex, Inc.; B-Sides
is an independent app and isn't affiliated with or endorsed by Plex.

**Contributing:** by opening a pull request you agree that your contribution may be distributed
under the GPLv3 and, as part of B-Sides, through Apple's App Store under its terms.

## Credits

- Fonts, bundled unmodified in `App/B-Sides/Fonts/` with their licences, sources and versions
  ([README](App/B-Sides/Fonts/README.md)):
  - [Fira Sans Extra Condensed](https://github.com/google/fonts/tree/main/ofl/firasansextracondensed)
    by The Mozilla Foundation and Telefonica S.A., under the SIL Open Font License 1.1
    ([licence](App/B-Sides/Fonts/FiraSansExtraCondensed-OFL.txt));
  - [IBM Plex Mono](https://github.com/IBM/plex) by IBM Corp., under the SIL Open Font License 1.1,
    Reserved Font Name "Plex" ([licence](App/B-Sides/Fonts/IBMPlexMono-OFL.txt)).
  The fonts stay under their own licence, not the GPLv3.
- Demo library: every artist, album and track in the tests, previews and screenshots is made up by
  `scripts/demo-library.py`, and every demo cover is drawn in code (`DemoCover`). No real music
  data or album art is in the repo.
