# Decisions

The owner's decisions about this project, newest first. A decision that belongs to another doc,
such as a screen or the shelf in `docs/design.md`, lives there instead.

## 2026-12-08 · Last.fm, when the user connects it

> integration with last fm

B-Sides scrobbles to Last.fm (#129): "now playing" when a track starts, and a scrobble when a
track longer than 30 seconds was heard for half its length or 4 minutes, Last.fm's own rule. It
is the third service the app talks to, approved by the owner in #129 (AGENTS.md → Ground rules),
and it sends nothing until the user connects an account in Settings.

- **Web authentication:** `auth.getToken`, Last.fm's page in the system's web authentication
  sheet, then `auth.getSession`. The session key is kept like the Plex sign-in (#103): a 0600
  file on the Mac (`Application Support/B-Sides/lastfm.json`, out of backups), the Keychain on
  the iPhone. Disconnecting deletes it; Plex sign-out leaves it, since it's another account.
- **The same plays as the history:** scrobbles come from the `PlayEvent`s the listening history
  records (#130), so both count the same seconds heard. Seeking to the end doesn't scrobble.
- **Offline:** scrobbles and loves wait in a saved, versioned outbox and go in batches of up to
  50. "Now playing" isn't kept. A revoked session stops sending and keeps what waits.
- **Loves from ratings,** off by default: with it on, five stars loves a track on Last.fm and a
  lower rating unloves it.
- **The key and secret** come from `.env` through the gitignored `App/Secrets.xcconfig`
  (`scripts/secrets`) into the Info.plist; a build without them hides Last.fm. A desktop app's
  key and secret can be read from the app bundle by anyone who has it, as Last.fm's desktop
  authentication expects; they are kept out of the public repo, not out of the app.
- The demo's plays are never sent.

Ruled out: Last.fm's mobile authentication (`auth.getMobileSession`, which would have the app
handle the user's Last.fm password) and a scrobbling library (none we found is maintained for
Swift 6; the API is four calls).

## 2026-12-08 · Listening history in the user's iCloud

> integration with last fm (and collecting statistics withing the app (using apple account), find
> nice/good lookign ways to show statistics (see plain hockey, board games pan files)

B-Sides records every play (track, album, artist, genre, when it started, how long it was heard,
and whether it was heard out or skipped) and shows what they add up to on a Statistics screen
(#130). "Using apple account" means the history syncs through the user's own private iCloud
database (CloudKit, container `iCloud.com.silachev.bsides`): only the user's iCloud account can
read it, never the developer or anyone else. It is the second place the app sends data, after the
user's Plex servers and plex.tv, approved by the owner in #130 (AGENTS.md → Ground rules).

- **On the device first:** the history is versioned JSON in Application Support
  (`History/plays-yyyy-MM.json`, one file per month), kept in backups since it can't be fetched
  again, and migrated, never wiped, by updates. It works without iCloud; iCloud only copies it.
- **Sign-out keeps it.** The history is the listener's, not the Plex account's, and spans servers
  and devices; sign-out removes the token, the choice and the caches as before. Decided by the
  agent for #130; the owner can reverse it (a control to clear it is #135).
- **The demo's plays never sync** and never count with real ones; the demo's shelf shows only
  the demo's plays.
- **Isolated debug runs never sync** (#74), so an agent's run can't write into the owner's iCloud.
- **Off until the container exists.** A build syncs only when its Info.plist names the container
  (`BSIDES_ICLOUD_CONTAINER`) and it is signed with the iCloud entitlement
  (`App/B-Sides-iCloud.entitlements`); creating a `CKContainer` without the entitlement crashes.
  The owner creates the container in the developer portal (README → iCloud, #138).

Ruled out: SwiftData or Core Data with CloudKit mirroring (a store the app couldn't version as
plainly as the library cache, and harder to keep apart in isolated runs), and the iCloud key-value
store (1 MB in all, far too small for years of plays).

## 2026-12-08 · The Mac keeps the sign-in in a file, not the Keychain

> Don't use keychain - it's annoying … use other way to save password

On the Mac, the plex.tv token and the client identifier live in
`Application Support/B-Sides/credentials.json` (`FileCredentialsStore`, #103), not the Keychain.
A Mac build without a team falls back to the login keychain (#61), which ties each item to the
build's code signature, so macOS asked for the login password after every rebuild.

The trade-off: the file is protected by the app's sandbox container and its permissions (0600,
the user only), not by encryption. Any process running as the user outside the sandbox could
read it, which a Keychain item would refuse. It is excluded from backups, versioned JSON so it can
migrate, and sign-out removes the token from it (the client identifier stays, as before, so plex.tv
doesn't list the Mac twice). The token is still a `PlexToken`, redacted when printed, and never
logged.

Once, when there is no file yet, the Mac reads the old Keychain items with every prompt turned
off. What reads cleanly moves into the file and is deleted from the Keychain; an item that would
have needed a prompt stays where it is and the user signs in again. The file remembers that the
Keychain was looked at, so later launches never touch it. An isolated run (#74) never looks.

The iPhone keeps the Keychain, which never prompts there. Ruled out: the data protection keychain
on the Mac (it needs a team-signed build, so local builds still couldn't use it) and encrypting the
file (the key would have to live somewhere too, which brings back the Keychain).

## 2026-12-07 · Sign-out drops waiting play reports

#58 asks:

> Sign-out decides what happens to a waiting outbox (keep it with the library cache, or delete
> the outbox files)

Sign-out deletes every server's outbox (`plex-outbox-*.json` in Application Support), along with
the token, the saved choice, the library cache and the saved queue. Plays, positions and ratings
that a server hadn't taken yet are lost; while signed in they wait as long as it takes. Sign-out
already promises to leave nothing of the account behind (#55), and sending them later would need
the account that was just removed. Switching server keeps the old server's outbox, which goes out
when that server is chosen again. Ruled out: keeping the outbox with the cache, since the cache
goes too, and a last send before sign-out, which can't finish while the server is away. Decided
by the agent for #58, the owner can reverse it.

## 2026-12-07 · No named inspirations

> Remove references to any sources of inspiration

The repo, its history, its issues and its pull requests don't name the apps that inspired B-Sides'
design or features, and the credits name only what B-Sides ships, such as fonts and demo art. The
design research stays in the design file, outside the repo. To keep the history clean, the GitHub
repo was started again on 2026-12-07 with the same issues and numbers; the earlier copy is
private.

## 2026-12-07 · Layers: core, design and public

The owner's usual defaults: autonomy `ship`, footprint `full`. The `look` layer is left out: its
Nord house style is for internal tools and dashboards, and B-Sides has its own design
(docs/design.md). English first; more languages would add the `languages` layer.

## 2026-12-07 · TestFlight first, the App Store later

> TestFlight first, App Store later

Builds reach the owner's iPhone and Mac through TestFlight, which needs the Apple Developer
Program. The App Store release is the last milestone. Ruled out: the App Store from day one (review
work before the app is any good) and free personal signing (builds expire every 7 days).

## 2026-12-07 · Public repo under GPLv3, with in-app purchases

> I want to have repo public (to build my portfolio)

The owner also wants to sell in-app purchases. Any licence lets the copyright holder sell; the
licence decides what others may do. GPLv3 keeps the code open source for the portfolio, while App
Store terms conflict with the GPL, so nobody but the copyright holder can legally publish a copy
there (VLC was pulled from the App Store in 2011 over this). Open-source apps that their own
authors list on the App Store work the same way. Outside contributions need a contributor agreement
that lets the owner ship them under App Store terms. Ruled out: MIT (anyone may sell a copy, even
with paid features unlocked), FSL (public but not open source) and a private repo (no portfolio).

## 2026-12-07 · Native SwiftUI for iOS 26 and macOS 26

One multiplatform SwiftUI target in Swift 6, deploying to iOS 26 and macOS 26 and later. Liquid
Glass, background audio, the lock screen, CarPlay and a real Mac sidebar come from the system.
The logic lives in the `BSidesKit` package, which tests without Xcode. No third-party packages to
start. Ruled out: Mac Catalyst (an iPad app on the Mac) and React Native or Flutter (no real Liquid
Glass). See docs/research.md → Stack.

## 2026-12-07 · The name is B-Sides

> Don't focus on visual

> Maybe B sides or something like this?

Names that describe the shelf (Spines, Sidelong, Edgewise, Stacks) were set aside: the name says
what the app is about, not how it looks. B-Sides is the other side of the record, the music you dig
for. Repo `asilachev/b-sides`, landing page `bsides.silachev.com`. Names checked against the App
Store are in docs/research.md → Name.
