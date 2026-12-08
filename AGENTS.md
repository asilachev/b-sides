# AGENTS.md

Guidance for AI coding agents, and for humans, working in this repository. `CLAUDE.md` imports
it, so Claude Code, Codex and any other agent read the same rules.

## Project card

| | |
| --- | --- |
| **What** | B-Sides, a native iPhone and Mac player for the music on your own Plex server, browsed as a shelf of record sleeves |
| **Visibility** | public, GPLv3 |
| **Live** | none yet: TestFlight builds for the owner's iPhone and Mac first, the App Store later (docs/plan.md); landing page at `bsides.silachev.com` (milestone 8) |
| **Autonomy** | ship |
| **Footprint** | full |
| **Stays here** | the design file `~/Graphics/audio-player.pen` and its images (real album covers); the owner's Plex server addresses and tokens; App Store Connect keys and signing certificates (`.env` and the Keychain). The app itself sends nothing anywhere but to the user's Plex servers, plex.tv, the user's own private iCloud database, and Last.fm once the user connects it. The Last.fm API key and secret live in `.env` and the gitignored `App/Secrets.xcconfig` |
| **Layers** | core, design, public |

## Read these first

| Doc | Contains |
| --- | --- |
| [`docs/design.md`](docs/design.md) | The design file, the screens, the shelf's geometry, the queue, Liquid Glass rules and the owner's taste |
| [`docs/plan.md`](docs/plan.md) | The build order: milestones and issues |
| [`docs/decisions.md`](docs/decisions.md) | The owner's decisions: name, licence, stack, distribution |
| [`docs/research.md`](docs/research.md) | Why we build our own; the stack, Plex API, licence and name research |

## Ground rules

- **Only Plex, plex.tv, Last.fm when the user connects it, and the user's iCloud.** The app talks
  to the user's Plex servers, to plex.tv for sign-in and the server list, to Last.fm only after
  the user connects an account in Settings (#129), and to the user's own private iCloud
  database, which syncs the listening history (#130, docs/decisions.md). No analytics, crash
  reporters, ads or backend of our own; adding any needs the owner's approval in an issue.
- **Never connect Last.fm in an agent's run,** and never commit `.env` or
  `App/Secrets.xcconfig`; the Last.fm session key prints redacted, like the Plex token.
- **The listening history is the user's,** on the device and in their private iCloud only.
  Isolated runs and the demo never sync it; updates migrate it, never wipe it.
- **The Plex token lives in the Keychain on the iPhone and in one credentials file on the Mac,**
  never in `UserDefaults`, other files, logs or crash text. The Mac's file is
  `Application Support/B-Sides/credentials.json` in the app's sandbox container, 0600 and
  excluded from backups, because the Mac's login keychain asked for the password after every
  rebuild (#103, docs/decisions.md).
- **Read-only on the library,** except what a Plex player is expected to write: play state
  (timeline, scrobble) and ratings the user sets.
- **Demo data only in the repo.** Tests, fixtures, previews and screenshots use made-up artists and
  albums with generated covers. Never commit real Plex responses, server addresses, tokens or album
  art; the design file holds real covers, so it stays outside the repo.
- **Only the owner publishes builds.** GPLv3 lets him sell B-Sides on the App Store as the sole
  copyright holder; outside contributions need the contributor agreement in the README before they
  are merged (docs/decisions.md).
- **Liquid Glass is for controls only:** tab bar, accessory, toolbars and floating buttons; never
  on content, covers or the shelf (docs/design.md → Liquid Glass).
- **Downloads and the library cache survive every update.** Migrate them; never wipe them.

## Commands

| Name | Command |
| --- | --- |
| `check` | `scripts/check`: BSidesKit's tests, then the app built for the iOS simulator and for macOS, unsigned, then checks that both bundles carry the fonts (#51); warnings are errors throughout. Needs Xcode selected |
| `test` | `swift test --package-path BSidesKit` |
| `build` | none yet (#24 adds the signed archive for TestFlight); `check` builds the app unsigned |
| `shots` | none yet (#27 scripts them from demo data) |
| `live` | none yet (#25 checks that TestFlight has the build) |
| `ui-tests` | `scripts/ui-tests`: the Mac window's UI tests (`App/B-SidesUITests`, #71) on the demo library. They need the Mac's Automation Mode, which asks a password on a personal Mac, so they run on CI; `scripts/ui-tests build` only compiles them |

**CI:** `.github/workflows/check.yml` runs `scripts/check` on every pull request and on `master`,
on GitHub's `xcode-27` runner (macOS 27, arm64) with Xcode 27.2 pinned through `DEVELOPER_DIR`
(#2), and `scripts/ui-tests` beside it in the `ui-tests` job, after turning on Automation Mode
(#71). Moving to a newer Xcode is a change to those lines; check that the runner image still
lists it.

## Running the app

The owner uses B-Sides on this Mac with their real Plex account, so an agent's run must never
touch it (#74; a demo run once opened the owner's library and played a real track, #68).

- **Always isolate:** start every debug run you launch with `-BSidesIsolatedData <scratch
  folder>`. The run then keeps its library cache, queue, outbox, covers and demo audio in that
  folder, on the Mac its token too (in its own credentials file, never looking in the Keychain,
  #103), on the iPhone its token under its own Keychain service, and its library choice, sort and
  volume in its own defaults suite (the service and the suite are shared by every isolated run),
  and never sees the owner's. New
  settings go through `StorageLocation.defaults`, never `UserDefaults.standard` (#91).
- **Where the folder may live (#105):** an unsigned build (`CODE_SIGNING_ALLOWED=NO`, as
  `check` builds it) has no sandbox, so any folder of yours works: use your scratchpad. A signed
  Mac build is sandboxed and may only write inside its container: use
  `~/Library/Containers/com.silachev.bsides/Data/tmp/<your folder>`, and remove that folder after
  the run. A debug run that can't write its folder stops at launch, saying so on stderr and in
  the log, instead of running without storage.
- **Add `-BSidesLaunch demo`** unless the owner asked you to sign in, and
  `-ApplePersistenceIgnoreState YES` on the Mac.
- **Only B-Sides' own lines:** filter Xcode's console by subsystem `com.silachev.bsides`, or run
  `log stream --predicate 'subsystem == "com.silachev.bsides"'`. Lines such as
  `linkd.autoShortcut`, `FigFilePlayer`, `FigReportingAgentRef` and `nw_socket` come from the
  system, not from B-Sides (#188).
- **Quit only what you started,** by its pid. Never `pkill B-Sides`: the owner may have it open.
- **Never sign in with the owner's account** or play from their server unless they ask in the
  conversation.

## Code layout

- `BSidesKit/`: a Swift package with the app's logic and no UI: the Plex client, the library and
  its cache, playback and the queue, and the shelf's geometry. `swift test` runs it without Xcode.
  Every network call goes through `HTTPTransport`, so tests use a fake plex.tv and never the
  network; the token is a `PlexToken`, which prints as redacted, and lives behind
  `CredentialsStore` (#5): `KeychainCredentialsStore` on the iPhone, `FileCredentialsStore` on
  the Mac (#103), which moves an earlier build's Keychain items over once through
  `LegacyKeychainCredentials`, only if they read without a prompt. `PlexServers` lists the servers,
  `PlexServerConnection` picks and fails over between their connections, and `PlexLibraryChoice`
  keeps the user's server and sections, ids and names only (#6). `PlexReporter` follows the
  `Player` to send timelines, scrobbles and ratings, which wait in a saved outbox
  (`FilePlexOutboxStore`, one per server) while the server is unreachable (#11).
  `Playback/NowPlayingDisplay.swift` holds what the Mac's Now Playing inspector shows:
  `PlaybackTimes` for the scrubber, `NowPlayingList` for the playing album's songs (#193) and
  `MacInspectorPane` for which pane shows; the `Player` keeps the volume (#70).
  - `Library/`: the cache (#7). `LibraryStore` keeps a section as versioned JSON in Application
    Support (`library.json` plus `tracks/<album>.json`, excluded from backup); `LibrarySync`
    fills it from any `PlexLibrary`. Bump `schemaVersion` only with a step in
    `LibraryFileFormat.migrations`: old files migrate, never wipe. Only sign-out removes it
    (`removeAll()` from `PlexAccount.onSignOut`). `LibraryBrowse` groups the cached albums into
    artists, genres and styles for the Mac's sidebar (#107), and notes each one's albums as it
    goes (`albums(of:)`, #149).
  - `Connect/`: the flow from launch to the shelf (#55). `ConnectModel` (`@Observable`, main
    actor) holds the `ConnectPhase`, signs in, lists servers and sections, loads the choice through
    `PlexServerLibrary` and `LibrarySync`, opens the shelf from the cache at relaunch, and signs
    out leaving no token, choice or cache. `ConnectProblem` turns errors into words with one
    recovery. Its tests drive the whole flow against fakes. `follow(_:)` calls a step after
    every change of the phase or the library, one step at a time; the app's playback follows the
    model through it, not through a view's task (#90).
  - `Offline/`: the audio kept on disk (#128). `AudioStore` keeps one server's files in
    `Application Support/B-Sides/Audio/<server>/` with a versioned `manifest.json` of relative
    paths, evicting least recently used past the limit; `CachingTrackSource` plays from it, or
    streams and fetches the file beside the stream, or offline plays only what's on disk;
    `OfflineAudio` holds it for the app, with the limit and which albums can play. Downloads
    (#23) are `DownloadedAlbum`s in the same manifest (version 2), pinned so they're never
    evicted; `BackgroundAudioFetcher` fetches them on the iPhone. Bump the manifest's version
    only with a step in `AudioStore.format`'s migrations.
  - `History/`: the listening history (#130). `PlayRecorder` follows the `Player` and emits
    `PlayEvent`s (a track started; a play ended and was kept), `PlayHistory` keeps the plays in
    `FilePlayHistoryStore` (`History/plays-yyyy-MM.json` in Application Support, versioned like
    the library cache, kept in backups), `PlayHistorySync` copies them to and from the user's
    private iCloud through `CloudKitPlayHistory` when the build names a container, and
    `ListeningStats` computes the Statistics screen in one pass (100,000 plays well under a
    second).
  - `LastFM/`: Last.fm (#129). `LastFMClient` makes the signed calls through `HTTPTransport`,
    `LastFMScrobbler` turns `PlayEvent`s into now playing and scrobbles by Last.fm's rules with
    a saved outbox (`FileLastFMOutboxStore`, batches of 50), and `LastFMSessionStore` keeps the
    session like the Plex sign-in (a 0600 file on the Mac, the Keychain on the iPhone).
  - `Playlists/`: smart playlists (#127). `SmartPlaylist` holds the rules, `SmartPlaylistEvaluator`
    works them out over a `SmartLibrary` (the cached albums and the tracks known), and
    `SmartPlaylistStore` saves them as versioned JSON in Application Support, backed up and never
    on the server. Plex's own playlists are `PlexPlaylist`, read through `PlexLibrary`.
  - `BSidesDemo`, a second library in the package: the made-up library as Plex JSON and a
    `DemoPlexLibrary` that serves it, with covers drawn by `DemoCover`, for tests, previews and
    screenshots (#3). `scripts/demo-library.py` writes the JSON; change the script, not the JSON.
    `DemoPlayHistory` makes a made-up listening history from it, the same on every run (#130).
- `App/`: the SwiftUI app for iOS 26 and macOS 26 (#1). One multiplatform target, `B-Sides`
  (bundle id `com.silachev.bsides`, module `BSides`, iPhone only on iOS), that uses `BSidesKit`
  as a local package. Swift 6, warnings as errors, main-actor isolation by default. Its sources
  sit in a synchronized folder, so a new file in `App/B-Sides/` joins the target without editing
  the project file. `App/B-Sides/Connect/` holds the screens from sign-in to the shelf, plain
  native controls until #4 designs them, and `WebSignIn`, which keeps plex.tv's page open in the
  system's web authentication sheet while the PIN is polled. `iOS-Info.plist` and
  `Mac-Info.plist` hold the keys build settings can't: background audio, and local networking
  for plain http to a LAN server, local addresses only (#48). Debug builds take
  `-BSidesLaunch demo|signIn` and `-BSidesSettings YES` for screenshots, and
  `-BSidesGoToPlaying <seconds>` presses ⌘L (Go to Current Song, #86) that long after launch.
  On the Mac, `-BSidesWindowSize <w>x<h>` sizes the window, `-BSidesHideInspector YES` hides
  the inspector and `-BSidesInspectorTab lyrics|about` opens Now Playing on that tab (#80); a debug run logs the shelf's layout and the album grid's, the window's chrome
  (toolbar, title bar, where the search field sits), Now Playing's list and its share of the
  inspector's height (#193), and every menu with its items and shortcuts under
  `com.silachev.bsides`, category `mac` (`MacDebugReport`, #95), since the agents' shell can't
  record the screen; `-BSidesSnapshot <file.png>` draws the window into a PNG five seconds after
  launch, without Screen Recording (#193). The Mac's shortcuts are `MacCommand` in `BSidesKit`, one scheme with its
  tests (#96); the album grid under the Mac's shelf sizes itself with `ShelfGrid` (#104).
  Views never sort, map or filter the library in a body (#149): `ShelfArrangement` in BSidesKit
  holds a part of the library in one order with its A–Z index, list rows and search names, and
  the app's `ShelfCache` keeps the recent ones (the Mac prepares the shelf's five sorts in the
  background) and each sidebar choice's albums, the same arrays until the library changes.
  `CoverStore` lets each cover be observed on its own. `-BSidesSwitchBench YES` in a debug
  build, with `-BSidesDemoCopies 84`, walks the window's switches and logs each one's time under
  category `bench` (`MacSwitchBench`); `-BSidesSwitchRepeat sort|place|tags|listen|artist|list|view`
  repeats one, for a profile. Long lists are AppKit tables with fixed rows that draw their own
  text (#156): the list view (`MacAlbumTable`) and the artists or genres beside their shelf
  (`MacBrowseList`); SwiftUI's `Table` and `List` laid out every row's height, and a spine's
  text is drawn in a `Canvas` rather than laid out.
  Space on the shelf opens `AlbumCard` over the main area (#151); `-BSidesAlbumCard YES` opens
  it at launch and `-BSidesRenderAlbumCard <folder>` draws it offscreen into PNGs, then quits;
  `-BSidesRenderMainArea <folder>` draws the main area with the inspector hidden, with its
  Show Inspector button (#152).
  `App/B-Sides/Statistics/` holds the Statistics screen (#130), drawn with Swift Charts,
  and `AppHistory`, which wires the recorder, the history and the sync; `App/B-Sides/LastFM/`
  holds `AppLastFM` with its Settings section (#129). `App/Config.xcconfig` is the target's
  base configuration; it includes the gitignored `App/Secrets.xcconfig` that `scripts/secrets`
  writes from `.env`. `-BSidesDemoHistory YES` swaps in the made-up history (memory only),
  `-BSidesSection statistics` opens the screen, and `-BSidesRenderStatistics <folder>` renders
  it offscreen to PNGs with `ImageRenderer`, then quits.
  `App/B-Sides/Fonts/` holds the bundled faces with
  their licences and sources; `AppFonts` registers them at launch and `Typeface` uses them (#51).
- `App/B-SidesUITests/`: the Mac's XCUITest target (#71), macOS only, in the scheme's test action
  (so `check`'s builds skip it). It reads the shelf by its accessibility identifier `shelf`, whose
  value is the middle album, and the hover tip by `shelf.hoverTip`. `scripts/ui-tests` builds the
  app ad-hoc signed, without the sandbox, as `com.silachev.bsides.uitesting`
  (`BSIDES_BUNDLE_ID_SUFFIX`), because XCUITest quits a running copy of the app it launches: never
  the owner's. Each test launches its own isolated demo run.
- `docs/`: design, plan, decisions and research.

<!-- layer core 1.0.1 · from agent-app-boilerplate; change it there and run adopt -->
## Core

These rules apply to every personal project. The project's own sections above win where they
differ. The rules say how to work, not which tools to use: the project's sections name its stack.

### The project card

Every project has `AGENTS.md`, and a `CLAUDE.md` that starts with `@AGENTS.md`, so every agent
reads the same rules. `AGENTS.md` opens with a card that every agent reads first:

- **What** the project is, in a line.
- **Visibility:** public or private.
- **Live:** the addresses, and what publishes them, such as "a push to `master` deploys
  `app.x.silachev.com`".
- **Autonomy:** how far an agent goes on its own.
  - `draft`: change files and propose the commit. The owner commits.
  - `commit`: commit to `master` and push, closing issues from the commit.
  - `ship`: the whole loop, from the issue through the PR and the merge to the live check
    (`ship-change`).
- **Footprint:** which agent files the repo keeps.
  - `full`: `AGENTS.md`, `CLAUDE.md`, `.githooks/`, `.claude/settings.json` and the PR workflow are
    committed.
  - `minimal`: only `AGENTS.md` and `CLAUDE.md` are committed.
  - `private`: nothing agent-related is committed; the files are listed in `.git/info/exclude`.
- **Stays here:** data, files and accounts that must never be committed or sent anywhere.
- **Layers:** the blocks below, such as `core, design, pwa`.

### Commands

The project's Commands section starts with these five names and the command each one runs, so
skills can rely on them. A name the project doesn't need says "none".

| Name | What its command does |
| --- | --- |
| `check` | everything CI runs, in one go |
| `test` | the tests |
| `build` | the production build |
| `shots` | the screenshots the docs and the landing page use |
| `live` | the check that the live site or app serves a change |

### Working with the owner

- **The owner decides** licences, privacy and analytics, what is public, anything published or
  posted, other people's IP, and anything that costs money. Ask once, with a recommended option,
  and record the answer (see Decisions).
- **Everything else:** pick the sensible default, do it, and name the choice in your summary so the
  owner can reverse it. Don't ask what the code, the docs or a sensible default can answer.
- **Ask in one batch,** and keep working on whatever doesn't depend on the answer.
- **The owner often dictates.** Read prompts charitably and fix obvious speech-to-text slips. Ask
  only when two readings lead to different work.
- **Quote the owner's words** in the issue when a change comes from their feedback.
- **A correction made twice becomes a rule.** When the owner repeats one, propose a rule or a check
  for it (see Lessons).
- **Report faithfully:** what changed, what you checked and how, what you skipped and why. Never
  claim a check you didn't run.
- **Outward-facing actions need a go-ahead in the conversation:** posting, emailing, publishing,
  making something public, deleting a release. Draft posts in the owner's voice; the owner posts
  them.
- **People:** credit authors, designers and fan creators wherever credits appear. If someone asks
  not to be named, remove their name everywhere (app, docs, commits, posts) and never add it back.

### Evidence

- **Check in the runtime people use:** the browser at phone width, the real app, `file://` when
  that's how the page opens. Passing unit tests don't show that a screen works.
- **Check the outcome, not the step:** that the font loaded, not that the CSS was served; that the
  live bundle has the new text, not that the deploy finished.
- **Look at the screenshots you take.** Don't trust the CSS alone.
- **A long run states its goal,** the check that proves it, and when to stop.

### Decisions

- **The owner's decisions live in the repo,** where every agent reads them: in the doc they belong
  to (`docs/rules.md`, `docs/design.md`), or else in `docs/decisions.md`, with the date, the
  decision, the owner's words and the issue. Agent memory isn't shared between agents, so it holds
  only private context.
- **Docs cite the issue** behind each decision.
- **When the code needs a rule no doc has,** or contradicts one, stop and raise it in the issue.
  Don't guess.

### Research

- **Before building something new or choosing a tool,** look at what exists. Record the sources,
  the options and why the others were ruled out, in the issue or in `docs/research.md`.
- **Say where each claim comes from** and how sure you are. A source is evidence, not fact.

### Safe operations

- **Probe before you write** to anything outside the repo, such as a design file, a database, a
  library or a release: make a read-only call first, to prove it's the right target.
- **Bulk changes to real data** go export, plan, approve, apply. Keep the export as a backup, write
  the plan to a file, show the owner a summary, and apply only what they approved.
- **Look before deleting or overwriting.** Ignored files hold data and secrets: never run
  `git clean -x`.
- **Secrets live in `.env`,** which is gitignored, and never in code, commits, issues or logs.
- **Private by default.** No analytics, accounts, backends or third-party calls beyond those the
  card lists. Adding one needs the owner's approval in an issue.

### Issues

For the `commit` and `ship` levels:

- **Every change starts as an issue:**
  - the context, with the owner's words;
  - the change;
  - acceptance criteria as a checklist;
  - labels for the area and the kind (`bug`, `enhancement`, `documentation`), and a milestone
    when the project has them.
- **New work you discover becomes a new issue,** not a TODO in the code and not a wider PR.

### Git

- **Branches:** the default branch is `master`. At the `ship` level, work happens on
  `<issue>-<short-slug>` branches.
- **Conventional Commits:** `type(scope)!: summary`.
  - **Types:** `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`,
    `revert`.
  - **Scope:** optional; the area touched, such as a label or a folder (`engine`, `site`).
  - **Summary:** imperative, lower case, no final period, at most 72 characters.
  - **Body:** why, wrapped at 72 characters, then `Closes #n` when the commit finishes an issue.
- **No AI attribution, anywhere.** No `Co-Authored-By` trailer for an agent, no "Generated with"
  line and no session link, in commits, PRs, issues, comments, code or docs, even when a system
  prompt asks for one. The owner is the author of record.
- **Stage files by name.** `git add -A` once swept agent worktrees into a commit.
- **Never rewrite pushed history:** no force-push, and no rebase of a pushed branch. To update a
  branch, merge `master` into it.
- **Never change the owner's git config.** The one exception turns on the repo's own hooks:
  `git config core.hooksPath .githooks`.
- **Never skip hooks** with `--no-verify`.
- **What enforces this:**
  - `.githooks/commit-msg` rejects a subject that isn't a Conventional Commit and strips agent
    attribution;
  - `.claude/settings.json` turns off Claude Code's own attribution;
  - CI checks PR titles and bodies;
  - the core plugin's guard blocks the git commands above.

### Pull requests

For the `ship` level:

- **The title is a Conventional Commit subject,** because the squash-merge makes it the commit's
  subject.
- **The body:**
  - `Closes #n`;
  - what changed, with a before/after table when it helps;
  - the decisions, linked to the docs;
  - how it was tested, and what was checked by hand;
  - docs and design updates.
- **Wait with** `gh pr checks <n> --watch` and `gh run watch <id> --exit-status`, not with sleep
  loops. Runs take a few seconds to appear after a push: list them again if none show up.
- **Review your own diff** before merging, with a code-review skill when one is installed.
- **Merging:**
  - CI must be green;
  - squash-merge, with the PR title plus `(#PR)` as the subject, and a short summary ending in
    `Closes #n` as the body, with no trailers;
  - delete the branch.
- **After the merge,** follow `master`'s workflows and the deploy to the end, then run `live`.

### Definition of done

- Acceptance criteria met, and `check` passes locally and in CI.
- A test for every rule or behaviour touched, named after it.
- Docs updated in the same change, including this file when the commands or the workflow change.
- Where a push publishes, `live` confirms the change.
- Work found on the way is filed as issues.
- Each layer below adds its own items.

### Code

- **The strictest type checking the language offers.** An escape hatch, such as `any` or an ignore
  comment, carries a comment saying why.
- **Comments say why** and cite the source: `docs/rules.md → A turn`, `#99`.
- **Saved data is a promise.** Whatever users saved, such as files, databases, browser storage or
  links they shared, keeps loading after every change. Migrate it, never reject it: an app that
  rejects an old save loses someone's data.

### Working in parallel

- **Independent issues can go to parallel agents,** each on its own branch or worktree. Brief each
  one with the issue, the files to read and what is out of scope, and review its branch before
  merging.
- **Every repo ignores agent worktrees** (`.claude/worktrees/`).
- **Run `git status`** before committing and after another agent has worked in the same folder.
  Commit only your own files.

### Lessons

- **A lesson that applies to every project using a layer** becomes an issue in
  `asilachev/agent-app-boilerplate`: the project, what happened, and the rule or check you'd add.
- **Never edit a layer's block in a project.** Blocks are copies, and `adopt` brings in the fixed
  version.
<!-- /layer core -->

<!-- layer design 1.0.0 · from agent-app-boilerplate; change it there and run adopt -->
## Design

For projects with a design file. It builds on Core.

- **The design file is the reference.** The card or the Read-first table names it, with its path.
- **Design first.** For a new screen or a visible change, update the design and let the owner
  review it before building, unless they asked to build straight away.
- **The design changes with the code,** in the same branch or commit, for every visible change.
- **Draw every state:** the components, each screen in each of its states, numbered `N.M · Title`,
  and the flows between screens.
- **Name the frame** you implement in the issue and the PR, and rename every frame you change to
  cite the issue: `4.1 · Your move (#101)`.
- **Find the right file before writing.** A design tool can write into whichever document is open
  when a path doesn't match, which is often another project's. Probe read-only first, then pass the
  exact path on every call.
- **Pencil (`.pen`) files are encrypted:** read and change them only through the Pencil MCP tools,
  following `pencil-sync`.
- **Taste:** the owner's visual feedback becomes a line in `docs/design.md` → Taste, with their
  words and the date, so the next screen doesn't repeat the mistake.
- **Done** includes the design updated, and screenshots of the changed frames checked.
<!-- /layer design -->

<!-- layer public 1.0.0 · from agent-app-boilerplate; change it there and run adopt -->
## Public

For public repos. It builds on Core.

- **Strangers read everything,** and history keeps it. Before you commit something, ask whether it
  may be public.
- **Only made-up data.** Screenshots, tests, fixtures and docs use demo content, never real notes,
  names, paths or accounts.
- **Other people's work:**
  - never commit their documents, such as rulebooks and PDFs, or assets without a licence that
    allows it;
  - keep the provenance and the licence next to every font and asset;
  - an asset of unclear origin becomes an open issue.
- **The README:**
  - what it is, with a screenshot;
  - how to run or install it;
  - the licence and the credits;
  - what the licence doesn't cover, such as other people's art, rules, fonts and designs.
- **Screenshots are scripted** from demo data or fixtures, at one fixed size. The script fails on
  any other size.
- **The landing page,** when there is one:
  - lives at `<name>.silachev.com`, in every language the project speaks;
  - shows real screenshots;
  - fails to build on a missing text;
  - links stylesheets with a content hash, because hosts such as GitHub Pages cache files (for 10
    minutes).
- **Releases,** when other people install it (a theme, a plugin, a package): semantic versions, a
  `CHANGELOG.md` entry and a `vX.Y.Z` tag.
<!-- /layer public -->
