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

Read on 2026-12-07 from Plex's API docs (developer.plex.tv/pms, "Authenticating with Plex"),
checked against python-plexapi's client (#5).

- **PIN flow (chosen for now).** `POST https://plex.tv/api/v2/pins?strong=true` gives an `id` and
  a long `code`; the user approves it at `https://app.plex.tv/auth#?clientID=…&code=…&context%5Bdevice%5D%5Bproduct%5D=B-Sides`;
  the app polls `GET /api/v2/pins/<id>` about once a second until `authToken` is set. The PIN's
  lifetime isn't documented, so B-Sides reads `expiresIn`. Only a 401 from `GET /api/v2/user` means
  a stored token is invalid; any other answer keeps it. **High** confidence: Plex's own docs.
- **JWT device auth (follow-up, #39).** Plex calls the PIN flow legacy and recommends JWTs for new
  apps: an Ed25519 key per device and 7-day tokens refreshed with a signed nonce. The legacy flow is
  still documented and supported, so B-Sides ships it first and keeps the token behind
  `CredentialsStore`, where a refreshing JWT fits later.
- **Rate limits:** plex.tv's sign-in endpoints are rate-limited with no published numbers, so a
  `429` while polling doubles the wait, up to 30 seconds. **Medium** confidence: the community
  OpenAPI spec (LukeHagar/plex-api-spec).
