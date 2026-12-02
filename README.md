# Flimmer

[![Support me on Patreon](https://img.shields.io/badge/Patreon-Support%20my%20work-FF424D?style=flat&logo=patreon&logoColor=white)](https://www.patreon.com/AndersBjarby)

**From script to screen, on one infinite canvas.**

Flimmer is a native Mac studio for AI film production. One project holds everything from the
first idea to the finished cut:

- an infinite **canvas** for images, video, sound, notes, sketches and 3D models;
- a **screenplay** editor in film format, with versions, branches, comments and analysis;
- a **storyboard** and a **shot list**, with status, priority, assignee and deadline per shot;
- a **timeline** with named audio tracks, which renders H.264 or ProRes or hands over to Final Cut
  Pro, Premiere or DaVinci Resolve;
- **production** planning: shoot days on a strip board, crew and call sheets;
- AI generation of images, video and voices, with **your own keys** from the AI providers you
  choose. Every paid generation shows its price and asks first.

Flimmer works entirely on your Mac, with no account and no server. When you want to work as a
team, you connect to a [Flimmer server](https://github.com/fltman/flimmer-server) that you run
yourself, and work in the same project live.

This repository is the source of the app. It is free and open source under the MIT License.

## Download

Get Flimmer from **[flimmer.brattoo.com](https://flimmer.brattoo.com)**. The releases are under
[flimmer.brattoo.com/releases/](https://flimmer.brattoo.com/releases/); the app asks before it
installs an update. It needs a Mac with Apple silicon and macOS 27 or later.

The manual is on the same site, starting with
[Getting started](https://flimmer.brattoo.com/manual/01-getting-started.html).

## Building from source

### What you need

- A Mac with Apple silicon and **macOS 27**.
- **Xcode 27** (27.2 is the version this is built with), with its command-line tools.
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**, which writes the Xcode project from
  `project.yml` (2.46.0 is the version used here): `brew install xcodegen`.
- **git**, and for the optional local mode below **GnuPG** (`brew install gnupg`) and **Node.js
  with npm** for the server's packages.

The Swift package `Packages/SparkKit` has no third-party dependencies. The Xcode project and its
targets keep the app's old working name, Spark; the scheme, the app and everything a user sees
are called Flimmer.

### 1. Sparkle, built from source (required)

Flimmer updates itself with [Sparkle](https://sparkle-project.org) 2.10.1. Sparkle's Swift
package is a prebuilt binary without an `arm64e` slice, and Flimmer is built with Enhanced
Security (pointer authentication, `arm64e`), so Sparkle is built from its source into the
git-ignored `Vendor/Sparkle/`:

```sh
Tools/build-sparkle.sh --fetch
```

`--fetch` allows the script to download: it clones
[github.com/sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle) at the tag
`2.10.1`, refuses the clone unless the tag is the pinned commit
(`ab7d71291238df6e0492143b120c9b696a35f603`), and lets Xcode resolve Sparkle's own Swift package
dependency (swift-argument-parser) once; the checkout is kept in `build/vendor-src/` so later
builds need no network. Without `--fetch` the script downloads nothing and stops if something is
missing. It builds `Sparkle.xcframework` (arm64 + arm64e) and Sparkle's command-line tools.
`xcodegen generate` stops with a message until `Vendor/Sparkle` is there.

### 2. Generate the project and build

```sh
xcodegen generate                 # writes Spark.xcodeproj from project.yml
open Spark.xcodeproj              # and build the Flimmer scheme, or:
xcodebuild build -project Spark.xcodeproj -scheme Flimmer -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath DerivedData \
  CODE_SIGNING_ALLOWED=NO
```

The project signs with the maintainer's Apple Development team. `CODE_SIGNING_ALLOWED=NO` builds
without signing, which is enough to check that everything compiles (the CI workflow does the
same). To run your build, sign it with your own identity: set `DEVELOPMENT_TEAM` to your team
(Xcode's Signing & Capabilities, or `DEVELOPMENT_TEAM=<team id>` on the `xcodebuild` line), and
change the bundle identifiers in `project.yml` if your team needs its own. A Debug build is a
separate app (`….debug`) with its own container, settings and Keychain entries, so it never
touches an installed Flimmer.

### 3. The tests

```sh
swift test --package-path Packages/SparkKit --experimental-maximum-parallelization-width 8
```

Keep the width limit: without it SwiftPM starts every test at once, the shared thread pool is
saturated, and a handful of tests that wait on the real clock miss their time limits. The unit
tests need neither a server nor the network, and no test may ever reach a paid AI
provider: tests that generate talk to local stubs or a test server whose keys are empty and whose
network is refused. The live suites only run when `SPARK_LIVE_URL` points at a server of your own. The UI tests (`UITests/`, the
`SparkUITests` target) drive the Debug app against a test server and skip when there is none.

### 4. Optional: local mode in a Debug build

In local mode ("Work on This Mac") the app runs the Flimmer server as a helper process inside its
sandbox, so the helper, Node.js and ffmpeg must be inside the app bundle. A Debug build without
them works with a server, and says that it has no local server built in when local mode is
chosen. To put them in:

```sh
Tools/fetch-node.sh               # Node.js 26.13.1 (official macOS arm64 build) into Vendor/node
Tools/build-ffmpeg.sh --fetch     # ffmpeg 8.1.3, an LGPL build, into Vendor/ffmpeg (about a minute)
git clone https://github.com/fltman/flimmer-server ../flimmer-server
(cd ../flimmer-server/server && npm ci)
Tools/stage-local-server.sh --server ../flimmer-server/server
```

- `Tools/fetch-node.sh` downloads `node-v26.13.1-darwin-arm64.tar.xz`, `SHASUMS256.txt` and its
  signature from nodejs.org, and the signing release key from the Node.js project's
  `release-keys` repository. It checks the signature against the pinned key fingerprint, and the
  tarball and the binary against pinned SHA-256 values, before anything is unpacked.
- `Tools/build-ffmpeg.sh --fetch` downloads `ffmpeg-8.1.3.tar.xz` and its signature from
  ffmpeg.org, checks the pinned SHA-256 and the signature against the release key kept in this
  repository (`Tools/keys/ffmpeg-devel.asc`), and builds ffmpeg and ffprobe with
  `--disable-gpl --disable-nonfree` and no external libraries. `Tools/build-ffmpeg.sh --check`
  checks an existing build.
- `npm ci` downloads the server's npm packages. `Tools/stage-local-server.sh` builds the server's
  standalone payload from that checkout and signs everything with the Debug app's identity, so
  the app must be signed with a real identity (step 2), not built unsigned.

Run `Tools/stage-local-server.sh` again after every build: Xcode replaces the bundle.

## The server

Flimmer needs no server. A [Flimmer server](https://github.com/fltman/flimmer-server) (MIT) is for
working together: shared workspaces, live cursors, presence, team chat, comments and roles. There
is no hosted server; you, or your team, run one. Its README has the setup, and the manual's
chapter [Running your own server](https://flimmer.brattoo.com/manual/15-running-the-server.html)
shows how the app connects to it (**Flimmer › Settings… › Way of Working**, or **Connect to a
Server** at the first start). The app's local mode runs the same server code on your Mac.

## Repository layout

| Path | What |
|---|---|
| `App/` | The app: SwiftUI and AppKit views, the canvas (AppKit and Core Animation), sessions and windows. |
| `Packages/SparkKit/` | Models, the API client, sync, the screenplay, the timeline, the local helper's control, the local agent API and most of the logic; testable without the UI. |
| `UITests/` | The XCUITest suite. |
| `Tools/` | Scripts: the Vendor builds above, the local helper's staging, the release build, the checks (`Tools/check.sh`) and their tests. |
| `site/` | The website's pages and the manual, in Markdown, with the screenshots. |
| `Licenses/`, `THIRD_PARTY_NOTICES.md` | The licences of everything a release bundles. |
| `docs/` | The glossary of the app's English terms, the app's secrets, the Xcode security settings, the icon. |

Some notes for working in the code:

- **Swedish is the development language** of the string catalogs (`Localizable.xcstrings`), with
  English beside it; `docs/GLOSSARY.md` lists the English words for Flimmer's concepts. Many
  comments and script messages are in Swedish.
- Comments sometimes refer to `docs/DEVELOPMENT.md` and `docs/RELEASE.md`. They are the
  maintainers' internal working guides and are not part of this repository; what you need to
  build and test is above.
- `Tools/check.sh` runs the checks before a commit. Some of its steps need things only the
  maintainers' Macs have (the shared site build, a running test server) and are skipped or fail
  without them; `Tools/check.sh --no-server` leaves out what needs the server.

## Contributing

Bug reports, questions and pull requests are welcome as issues and pull requests on
**[github.com/fltman/flimmer](https://github.com/fltman/flimmer)**. Please say which version of
Flimmer and of macOS you use, and for a crash what you did just before. Please don't put API
keys, passwords or private media in an issue.

## License

Flimmer is released under the [MIT License](LICENSE). A release also bundles software from
others (Sparkle, Node.js, ffmpeg, and the server's packages), each under its own licence:
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [Licenses/](Licenses/) list them, and the
app shows them under **Help › Licenses**.
