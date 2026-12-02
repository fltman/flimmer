#!/bin/zsh
# Builds a signed, notarized Flimmer release for distribution outside the App Store, in one command:
#   1. refuses to run on a dirty working tree, or when the tag v<version> already exists
#   2. runs the checks (Tools/check.sh --no-server; with --full-checks also the server suites)
#   3. Sparkle: builds Sparkle.xcframework if needed (Tools/build-sparkle.sh), checks the update key
#   4. archive (Release) → export with Developer ID (local export, nothing uploaded)
#   4b. the local helper: the server payload, Node, ffmpeg and ffprobe go into the bundle, every
#      Mach-O is signed on its own, the app is sealed again (Tools/embed-local-helper.sh), and
#      the bundle is verified locally: signatures, entitlements, the ffmpeg build, the notices
#   4c. the app is notarized (notarytool, NOTARY_PROFILE), stapled and checked with spctl
#   5. writes build/Flimmer-<version>.zip (+ .sha256), signs it for Sparkle (sign_update)
#   6. builds build/Flimmer-<version>.dmg, notarizes and staples it (notarytool, NOTARY_PROFILE)
#   7. writes build/appcast.xml (the Sparkle feed, signed entry for the zip)
#   8. tags the commit v<version> (annotated, local only – publish with: git push origin v<version>)
# Nothing is uploaded to the site and nothing is pushed: see docs/RELEASE.md for release day.
#
# Version: set it first with Tools/bump-version.sh <major|minor|patch|x.y.z> and commit.
#
#   usage: Tools/release.sh [--full-checks] [--preflight-only] [--profile <notarytool profile>] [--server <videoproducer/server>]
#          Tools/release.sh --dry-run [--server <videoproducer/server>]
#          … --fetch   lets the vendor steps (Node.js, ffmpeg, Sparkle) fetch from the network when
#                      Vendor/ does not match the pins. WITHOUT it nothing is fetched in any mode,
#                      --dry-run and --preflight-only included: the step stops and says what is missing.
#
# --preflight-only stops after steps 1–3 (nothing is archived, uploaded or tagged).
# --dry-run builds Release, exports with Developer ID (destination export: no upload), bundles
#   and signs the local helper, runs every local verification, and writes the zip, the DMG and
#   an UNSIGNED local appcast to build/dry-run/. No notarization, no notarytool, no stapler, no
#   Sparkle key (generate_keys/sign_update never run, the keychain is never read), no checks,
#   no tag, no push. Works on a dirty tree. The appcast is marked unsigned and Sparkle would
#   reject it; it only shows what the real one will look like.
# --server <dir> is the server folder of the videoproducer checkout the helper is built from
#   (with `npm ci` done). Default: $VP/server, ../videoproducer/server, ~/Projekt/videoproducer/server.
#   A real release refuses a server checkout with uncommitted changes.
#
# Where things are written. Everything large stays on the repository's own volume, never in
# the home folder (twice on 2026-11-15 a build filled the home volume):
#   FLIMMER_BUILD_DIR     the archive, the export, the payload, the zip and the DMG
#                         (default: build/ in this repository; a dry run uses its dry-run/)
#   FLIMMER_DERIVED_DATA  Xcode's intermediates, module cache and package cache for the
#                         archive (default: $FLIMMER_BUILD_DIR/DerivedData-release; never
#                         ~/Library/Developer/Xcode/DerivedData)
#   FLIMMER_VENDOR_SRC    the downloads and build trees of Node.js, ffmpeg and Sparkle
#                         (default: build/vendor-src; see those scripts)
# Before and after each large step the free space is checked (Tools/lib/disk-guard.zsh): the
# script stops when the home volume has 6 GB free or less, or when the output volume has
# less than the step needs. What still lands on the home volume, whatever is set here, is
# listed in docs/RELEASE.md ("Disk space").
#
# The local helper (standalone mode; docs/RELEASE.md, "Standalone"). Three things are bundled
# besides the app itself, each from a pinned source and checked before it goes in:
#   - the server payload: scripts/build-standalone-payload.sh in the server checkout;
#   - Node.js: Tools/fetch-node.sh (official arm64 tarball, pinned version and SHA-256);
#   - ffmpeg and ffprobe: Tools/build-ffmpeg.sh (LGPL build from the official source, pinned
#     SHA-256 and release signature) and its `--check`; the copies in the bundle are matched
#     against the checked ones.
# THIRD_PARTY_NOTICES.md must list exactly the npm packages in the payload
# (Tools/third-party-notices.mjs --check), and nothing GPL or without a licence may be in it.
#
# Notarization. The bundle has to be complete and signed before Apple sees it, so the app is
# exported locally, the helper is embedded and signed, and then the app is notarized with
# notarytool (a zip of the app), stapled, and only then zipped for Sparkle and put in the DMG
# (stapling changes the bundle). Xcode's own notary upload cannot be used: it uploads the app
# as Xcode exported it, before the helper is in it. Gatekeeper also rejects an unnotarized
# Developer ID DMG (`spctl -t install`: "source=Unnotarized Developer ID"), so the DMG is
# notarized on its own:
#   xcrun notarytool submit <zip or dmg> --keychain-profile "$NOTARY_PROFILE" --wait; xcrun stapler staple <app or dmg>
# NOTARY_PROFILE defaults to brattoo-notary, the notarytool keychain profile shared by Flimmer,
# Glimmer and Jämmer. The owner creates it once (this script never does):
#   xcrun notarytool store-credentials brattoo-notary --apple-id <apple-id> --team-id V783A2L763
# --profile <name> uses that profile instead.
# The zip is made from the stapled app and needs no notarization of its own; Sparkle uses it.
#
# Sparkle (automatic updates). Flimmer's EdDSA key lives in the login keychain under its own
# account "flimmer". NEVER use Sparkle's default account "ed25519": it holds Glimmer's key, and
# the apps must not share one. Every generate_keys/sign_update call below passes --account flimmer.
#   - A real release is refused while SUPublicEDKey in project.yml is the placeholder.
#   - A real release is refused when the key is not in the keychain. CREATE_SPARKLE_KEY=1 creates
#     it (generate_keys --account flimmer), prints the public key for SUPublicEDKey and stops:
#     put it in project.yml, commit, and run again. Only ever for the first release.
#   - The public key in project.yml must match the keychain's.
set -euo pipefail
# One heavy build at a time across the app sessions (the series' tools/with-build-lock.sh): this
# script takes the build lock around itself, like Tools/check.sh. A run already inside the lock
# (FLIMMER_BUILD_LOCK) does not take it again.
# This Mac's own folders (APPS_TOOLS, FLIMMER_WORK_VOLUME …): Tools/local.env or the environment.
source "${0:A:h}/lib/local-env.zsh"
BUILD_LOCK=${BUILD_LOCK_TOOL:-$APPS_TOOLS/with-build-lock.sh}
if [[ -z "${FLIMMER_BUILD_LOCK:-}" && -x "$BUILD_LOCK" ]]; then
  export FLIMMER_BUILD_LOCK=1
  exec "$BUILD_LOCK" flimmer --wait ${BUILD_LOCK_WAIT:-3600} -- "${0:A}" "$@"
fi
# npm asks the registry about npm@latest on any command (also the server's payload script and
# test runs started from here): never.
export NPM_CONFIG_UPDATE_NOTIFIER=false
cd "${0:A:h}/.."
ROOT=$PWD
source "$ROOT/Tools/lib/disk-guard.zsh"
source "$ROOT/Tools/lib/release-guard.zsh"
TEAM=V783A2L763
IDENTITY="Developer ID Application: Brattoo AB ($TEAM)"
NOTARY_PROFILE="${NOTARY_PROFILE:-brattoo-notary}"
SPARKLE_ACCOUNT=flimmer            # never "ed25519" (Glimmer's key)
PLACEHOLDER_KEY=FLIMMER_SPARKLE_PUBLIC_KEY_NOT_SET
FEED_URL=https://flimmer.brattoo.com/appcast.xml
# Where the zip is published: releases/ on the app's own domain, beside the site, as the series'
# site contract says and the series' tools/publish-site.sh uploads it (Glimmer and Jämmer the same).
DOWNLOAD_PREFIX="${DOWNLOAD_PREFIX:-https://flimmer.brattoo.com/releases/}"

CHECK_ARGS=(--no-server); PREFLIGHT_ONLY=0; DRY_RUN=0; SERVER=""; FETCH=0
while (( $# )); do
  case "$1" in
    --profile) NOTARY_PROFILE=${2:?notarytool keychain profile}; shift ;;
    --server) SERVER=${2:?the server folder of a videoproducer checkout}; shift ;;
    --full-checks) CHECK_ARGS=() ;;
    --preflight-only) PREFLIGHT_ONLY=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --fetch) FETCH=1 ;;
    *) echo "Okänd flagga: $1" >&2; exit 2 ;;
  esac
  shift
done
VERSION=$(grep -E '^\s+MARKETING_VERSION:' project.yml | head -1 | sed -E 's/.*"(.*)".*/\1/')
BUILD=$(grep -E '^\s+CURRENT_PROJECT_VERSION:' project.yml | head -1 | sed -E 's/.*"(.*)".*/\1/')
PUBLIC_KEY=$(sed -nE 's/^[[:space:]]+SUPublicEDKey:[[:space:]]*([^[:space:]#]+).*/\1/p' project.yml | head -1)
TAG="v$VERSION"
SPARKLE_BIN="$ROOT/Vendor/Sparkle/bin"
# Absolute, and on the repository's volume unless the variables say otherwise.
BUILD_DIR=${FLIMMER_BUILD_DIR:-$ROOT/build}
[[ "$BUILD_DIR" == /* ]] || BUILD_DIR="$ROOT/$BUILD_DIR"
if (( DRY_RUN )); then OUT="$BUILD_DIR/dry-run"; else OUT="$BUILD_DIR"; fi
DERIVED_DATA=${FLIMMER_DERIVED_DATA:-$BUILD_DIR/DerivedData-release}
[[ "$DERIVED_DATA" == /* ]] || DERIVED_DATA="$ROOT/$DERIVED_DATA"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "release" "$ROOT" "$OUT" "$DERIVED_DATA" "${TMPDIR:-}"
# guard <step> <folder> <MB needed there>: stops the release when there is no room.
guard() { disk_guard_before "$@" || exit 1; }
guard_after() { disk_guard_after "$@" || exit 1; }

# ---- Preflight ------------------------------------------------------------------------
if (( DRY_RUN )); then
  echo "TORRKÖRNING av Flimmer $VERSION ($BUILD) från $(git rev-parse --short HEAD)$([[ -n "$(git status --porcelain)" ]] && echo ' + ändringar som inte är incheckade')"
  echo "  Ingen notarisering, ingen Sparkle-nyckel, inga kontroller, ingen tagg, ingen push. Utdata: $OUT/"
  echo "  Xcodes mellanfiler: $DERIVED_DATA/"
else
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "Arbetskatalogen har ändringar som inte är incheckade – checka in eller ta bort dem först:" >&2
    git status --short >&2
    exit 1
  fi
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "Taggen $TAG finns redan – höj versionen med Tools/bump-version.sh och checka in." >&2
    exit 1
  fi
  echo "Släpper Flimmer $VERSION ($BUILD) från $(git rev-parse --short HEAD)"
fi

# The server checkout the local helper is built from.
if [[ -z "$SERVER" ]]; then
  for candidate in "${VP:+$VP/server}" "$ROOT/../videoproducer/server" "$HOME/Projekt/videoproducer/server"; do
    [[ -n "$candidate" && -f "$candidate/scripts/build-standalone-payload.sh" ]] && { SERVER=$candidate; break; }
  done
fi
[[ -n "$SERVER" && -f "$SERVER/scripts/build-standalone-payload.sh" && -d "$SERVER/node_modules" ]] \
  || { echo "Hittar ingen serverkatalog med scripts/build-standalone-payload.sh och node_modules (npm ci) – ange den med --server." >&2; exit 1; }
SERVER=${SERVER:A}
SERVER_COMMIT=$(git -C "$SERVER" rev-parse --short HEAD 2>/dev/null || echo okänd)
SERVER_DIRTY=$(git -C "$SERVER" status --porcelain -- . 2>/dev/null || true)
if (( ! DRY_RUN )) && [[ -n "$SERVER_DIRTY" ]]; then
  echo "Serverkatalogen $SERVER har ändringar som inte är incheckade – en release byggs bara från en incheckad server:" >&2
  print -r -- "$SERVER_DIRTY" >&2
  exit 1
fi
echo "▸ Server för den lokala hjälparen: $SERVER ($SERVER_COMMIT${SERVER_DIRTY:+ + ändringar som inte är incheckade})"

disk_guard_report "$BUILD_DIR"
guard "Förberedelser" "$BUILD_DIR" 200

# Node.js and ffmpeg for the local helper, from pinned and verified sources (nothing is
# fetched or built when Vendor/ already matches the pins). Each script guards its own space.
#
# NOTHING IS FETCHED FROM THE NETWORK HERE WITHOUT --fetch, in any mode (a dry run and
# --preflight-only included): FLIMMER_NO_FETCH=1 makes the three scripts refuse every download
# with a clear message, so a run with a Vendor/ that does not match the pins stops and says what
# it would have fetched. `--fetch` (the owner's yes) lets them fetch, and it is said here first.
VENDOR_FLAGS=()
if (( FETCH )); then
  unset FLIMMER_NO_FETCH
  VENDOR_FLAGS=(--fetch)
  echo "▸ --fetch: de här stegen FÅR hämta från nätet om Vendor/ inte stämmer med pinningarna: Node.js (nodejs.org), ffmpegs källkod (ffmpeg.org), Sparkles källkod och paket (github.com)."
else
  export FLIMMER_NO_FETCH=1
  echo "▸ Inga hämtningar från nätet i den här körningen (FLIMMER_NO_FETCH=1): Vendor/ måste redan stämma med pinningarna. Annars stannar steget och säger vad som saknas; kör då om med --fetch efter ägarens ja."
fi
Tools/fetch-node.sh || { echo "Node.js kunde inte hämtas – kör Tools/fetch-node.sh och se felet." >&2; exit 1; }
Tools/build-ffmpeg.sh "${VENDOR_FLAGS[@]}" || { echo "ffmpeg kunde inte byggas – kör Tools/build-ffmpeg.sh och se loggen." >&2; exit 1; }
Tools/build-ffmpeg.sh --check || { echo "ffmpeg-bygget i Vendor/ffmpeg får inte följa med – ingen release." >&2; exit 1; }

# Sparkle.xcframework (arm64 + arm64e) and its tools; skips the build when it is up to date.
Tools/build-sparkle.sh "${VENDOR_FLAGS[@]}" || { echo "Sparkle kunde inte byggas – kör Tools/build-sparkle.sh och se loggen." >&2; exit 1; }
[[ -d Vendor/Sparkle/Sparkle.xcframework && -x "$SPARKLE_BIN/sign_update" && -x "$SPARKLE_BIN/generate_keys" ]] \
  || { echo "Vendor/Sparkle saknas eller är ofullständig – kör Tools/build-sparkle.sh." >&2; exit 1; }

if (( ! DRY_RUN )); then
  # -- Sparkle key: account "flimmer" only (never the default "ed25519", which is Glimmer's). --
  KEYCHAIN_KEY=$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p 2>/dev/null) || KEYCHAIN_KEY=""
  if [[ -z "$KEYCHAIN_KEY" ]]; then
    if [[ "${CREATE_SPARKLE_KEY:-0}" != 1 ]]; then
      echo "Flimmers Sparkle-nyckel (nyckelringskonto \"$SPARKLE_ACCOUNT\") finns inte i inloggningsnyckelringen." >&2
      echo "Första releasen: skapa den en gång med  CREATE_SPARKLE_KEY=1 Tools/release.sh" >&2
      echo "Annars: importera den befintliga nyckeln (generate_keys --account $SPARKLE_ACCOUNT -f <fil>), skapa ingen ny." >&2
      exit 1
    fi
    echo "▸ Skapar Flimmers Sparkle-nyckel (nyckelringskonto \"$SPARKLE_ACCOUNT\")"
    "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" >/dev/null
    KEYCHAIN_KEY=$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p)
    echo "Nyckeln är skapad. Den publika nyckeln (inte hemlig):"
    echo "  $KEYCHAIN_KEY"
    echo "Sätt  SUPublicEDKey: $KEYCHAIN_KEY  i project.yml, checka in och kör Tools/release.sh igen."
    echo "Säkerhetskopiera den privata nyckeln: generate_keys --account $SPARKLE_ACCOUNT -x <fil> (förvara säkert)."
    exit 0
  fi
  [[ "$KEYCHAIN_KEY" =~ '^[A-Za-z0-9+/]{43}=$' ]] || { echo "Oväntat format på Sparkle-nyckeln i nyckelringen – avbryter." >&2; exit 1; }
  if [[ -z "$PUBLIC_KEY" || "$PUBLIC_KEY" == "$PLACEHOLDER_KEY" ]]; then
    echo "SUPublicEDKey i project.yml är fortfarande platshållaren ($PLACEHOLDER_KEY) – ingen riktig release." >&2
    echo "Sätt den publika nyckeln från  generate_keys --account $SPARKLE_ACCOUNT -p  och checka in." >&2
    exit 1
  fi
  if [[ "$PUBLIC_KEY" != "$KEYCHAIN_KEY" ]]; then
    echo "SUPublicEDKey i project.yml matchar inte nyckeln i nyckelringskontot \"$SPARKLE_ACCOUNT\" – avbryter." >&2
    echo "(Användarna kan då inte verifiera uppdateringen.)" >&2
    exit 1
  fi
  echo "▸ Sparkle-nyckel: konto \"$SPARKLE_ACCOUNT\", matchar SUPublicEDKey"

  # -- notarytool profile (for the DMG; with --profile also for the app). Never created here. --
  if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "notarytool-profilen \"$NOTARY_PROFILE\" finns inte i nyckelringen (eller Apple svarar inte), så DMG:n kan inte notariseras." >&2
    echo "Ägaren skapar den en gång (Apple-ID, team $TEAM, appspecifikt lösenord från appleid.apple.com):" >&2
    echo "  xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <apple-id> --team-id $TEAM" >&2
    exit 1
  fi
  echo "▸ notarytool-profil: $NOTARY_PROFILE"

  Tools/check.sh "${CHECK_ARGS[@]}" || { echo "Kontrollerna misslyckades – ingen release." >&2; exit 1; }
  if (( PREFLIGHT_ONLY )); then
    echo "Preflight OK (--preflight-only: inget arkiverat, notariserat eller taggat)"
    exit 0
  fi
fi

# ---- Archive ---------------------------------------------------------------------------
ARCHIVE="$OUT/Flimmer.xcarchive"
rm -rf "$ARCHIVE" "$OUT/export" "$OUT/notarized" "$OUT/dmg"
mkdir -p "$OUT"
xcodegen generate >/dev/null
# Xcode's intermediates, its module cache and its package caches all go under DERIVED_DATA
# (default build/DerivedData-release), never ~/Library/Developer/Xcode/DerivedData: the
# archive writes about 1 GB there, and a full home volume fails it with "No space left on
# device". -derivedDataPath moves the intermediates, the index and ModuleCache.noindex;
# -clonedSourcePackagesDirPath and -packageCachePath move what Swift packages would fetch
# (the project has none today; the flags keep it so).
DERIVED=(-derivedDataPath "$DERIVED_DATA"
  -clonedSourcePackagesDirPath "$DERIVED_DATA/SourcePackages" -packageCachePath "$DERIVED_DATA/PackageCache")
guard "Arkivering (Release)" "$DERIVED_DATA" 4000
guard "Arkivering (Release)" "$OUT" 600
xcodebuild -project Spark.xcodeproj -scheme Flimmer -configuration Release $DERIVED \
  -archivePath "$ARCHIVE" archive | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)"
guard_after "Arkivering (Release)" "$DERIVED_DATA"
ARCHIVED_APP="$ARCHIVE/Products/Applications/Flimmer.app"
[[ -d "$ARCHIVED_APP" ]] || { echo "Arkiveringen gav ingen Flimmer.app" >&2; exit 1; }
# Only the Release build is Flimmer: Debug builds are com.brattoo.flimmer.debug (own container,
# settings and Keychain items) and must never ship.
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$ARCHIVED_APP/Contents/Info.plist")
[[ "$BUNDLE_ID" == com.brattoo.flimmer ]] || { echo "Appen är $BUNDLE_ID, inte com.brattoo.flimmer – bara Release-byggen släpps." >&2; exit 1; }
echo "▸ Bundle-id: $BUNDLE_ID"

# Three things are DEBUG-only and must never be in a shipped binary: the UI-test login
# (`UITestLaunch`: -uiTestServer with SPARK_UITEST_EMAIL/PASSWORD), the agent API's debug
# operations (/api/v1/debug/…), and the trial switch of "hidden until tried" (-enableHidden,
# FLIMMER_ENABLE_HIDDEN; the list was removed on 2026-11-17, and the guard keeps it from coming back). All three are looked for by the same function in the same binaries:
# everything in Contents/MacOS, and SparkKit (Tools/lib/release-guard.zsh says what each looks
# for, and why the one exempt string, `-uiTestServer` alone, is harmless; Tools/test-scripts.sh
# tests the matching on sample bundles). Until 2026-11-16 the second and third read only the
# binary named `Flimmer` and SparkKit, and a Debug build keeps the app's code in
# Flimmer.debug.dylib beside it.
# Verified 2026-11-16 on an unsigned Release build (all three: nothing found) and on a Debug
# build (each of the three refuses it); docs/RELEASE.md has the commands and what was found.
release_guards "$ARCHIVED_APP" || exit 1
APP_KEY=$(/usr/libexec/PlistBuddy -c "Print SUPublicEDKey" "$ARCHIVED_APP/Contents/Info.plist")
if (( ! DRY_RUN )) && [[ "$APP_KEY" != "$PUBLIC_KEY" ]]; then
  echo "Appens SUPublicEDKey ($APP_KEY) är inte den i project.yml – avbryter." >&2
  exit 1
fi

# Always a local export: the helper is embedded and signed before anything goes to Apple.
DESTINATION=export
cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>$DESTINATION</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
EOF
guard "Export (Developer ID)" "$OUT" 600
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -allowProvisioningUpdates | grep -E "error:|Uploaded|EXPORT (SUCCEEDED|FAILED)"

APP="$OUT/export/Flimmer.app"
[[ -d "$APP" ]] || { echo "Exporten gav ingen Flimmer.app" >&2; exit 1; }
guard_after "Export (Developer ID)" "$OUT"

# ---- The local helper: payload, Node, ffmpeg (docs/RELEASE.md, "Standalone") ---------------
# 1. The pruned payload, built from the server checkout (cached per commit and working tree).
PAYLOAD="$BUILD_DIR/local-payload"
PAYLOAD_STAMP="$(git -C "$SERVER" rev-parse HEAD 2>/dev/null || echo unknown)$(git -C "$SERVER" status --porcelain -- . 2>/dev/null | shasum | cut -c1-12)"
if [[ ! -f "$PAYLOAD/.stamp" || "$(cat "$PAYLOAD/.stamp" 2>/dev/null)" != "$PAYLOAD_STAMP" || -n "$SERVER_DIRTY" ]]; then
  echo "▸ Bygger serverns nyttolast ur $SERVER"
  guard "Serverns nyttolast" "$PAYLOAD" 600
  "$SERVER/scripts/build-standalone-payload.sh" "$PAYLOAD" > "$OUT/payload.log" 2>&1 \
    || { tail -20 "$OUT/payload.log" >&2; echo "Nyttolasten kunde inte byggas – se $OUT/payload.log" >&2; exit 1; }
  echo "$PAYLOAD_STAMP" > "$PAYLOAD/.stamp"
else
  echo "▸ Serverns nyttolast är aktuell ($PAYLOAD)"
fi
# Nothing that must not ship: test data, source maps, other platforms' binaries.
LEFTOVERS=$(find "$PAYLOAD" \( -type d \( -name test -o -name tests -o -name __tests__ -o -name test-data \) -not -path '*/lib/*' -not -path '*/dist/*' -not -path '*/src/*' \) \
  -o \( -type f \( -name '*.map' -o -name '*.exe' -o -name '*.dll' -o -name '*.so' -o -name '*.zip' \) \) | head -20)
[[ -z "$LEFTOVERS" ]] || { echo "Nyttolasten innehåller sådant som inte ska följa med (testdata, källkartor, andra plattformars binärer):" >&2; print -r -- "$LEFTOVERS" >&2; exit 1; }
# 2. The notices list exactly these packages, none of them is GPL or without a licence, and
#    every native library and add-on in the payload is named in the notices.
Vendor/node/node Tools/third-party-notices.mjs "$PAYLOAD" --check \
  || { echo "THIRD_PARTY_NOTICES.md stämmer inte med nyttolasten, eller något får inte följa med – ingen release." >&2; exit 1; }
# 3. Into the bundle and signed: add-ons and libraries, node, ffmpeg and ffprobe, then the app.
guard "Hjälparen in i bunten" "$APP" 500
Tools/embed-local-helper.sh --app "$APP" --identity "$IDENTITY" --timestamp \
  --payload "$PAYLOAD" --node Vendor/node/node --node-license Vendor/node/LICENSE --ffmpeg Vendor/ffmpeg \
  --components "Flimmer $VERSION ($BUILD), $(git rev-parse --short HEAD)
server: videoproducer $SERVER_COMMIT${SERVER_DIRTY:+ + uncommitted changes (DRY RUN)}
$(head -3 Vendor/node/BUILD-INFO)
$(head -4 Vendor/ffmpeg/BUILD-INFO)"

guard_after "Hjälparen in i bunten" "$APP"

# ---- Local verification: the whole bundle, before anything leaves this Mac -------------------
echo "▸ Lokal verifiering av $APP"
codesign --verify --deep --strict "$APP"        # --deep only ever to VERIFY, never to sign
HELPERS="$APP/Contents/Helpers"
SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"

# Every Mach-O in the bundle, found by content: Developer ID, our team, hardened runtime, timestamp.
ALL_MACHOS=("${(@f)$(find "$APP" -type f -print0 | xargs -0 file --no-pad --separator '|' | awk -F'|' '$2 ~ /Mach-O/ { print $1 }' | sort -u)}")
PAYLOAD_MACHOS=(${(M)ALL_MACHOS:#$APP/Contents/Resources/server/*})
(( ${#PAYLOAD_MACHOS} >= 30 )) || { echo "Bara ${#PAYLOAD_MACHOS} Mach-O-filer i nyttolasten – sharp, canvas (30 bibliotek), bcrypt och @napi-rs/canvas ska finnas." >&2; exit 1; }
for file in $ALL_MACHOS; do
  info=$(codesign -dvv "$file" 2>&1)
  if ! grep -qF "Authority=$IDENTITY" <<< "$info" || ! grep -q "^TeamIdentifier=$TEAM\$" <<< "$info" \
      || ! grep -q "flags=.*runtime" <<< "$info" || ! grep -q "^Timestamp=" <<< "$info"; then
    echo "Fel signatur på ${file#$APP/} (väntade $IDENTITY, hardened runtime och tidsstämpel):" >&2
    print -r -- "$info" >&2
    exit 1
  fi
done
echo "  ${#ALL_MACHOS} Mach-O-filer, alla: $IDENTITY, hardened runtime, tidsstämpel (${#PAYLOAD_MACHOS} i serverns nyttolast)"

# Entitlements: exactly the expected set for each kind of binary.
entitlement_keys() { codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null | python3 -I -c 'import json,sys; print(" ".join(sorted(k for k,v in json.load(sys.stdin).items() if v is not False)))' 2>/dev/null || true; }
expect_entitlements() {   # <file> <expected keys, sorted, space separated>
  local got; got=$(entitlement_keys "$1")
  if [[ "$got" != "$2" ]]; then
    echo "Fel entitlements på ${1#$APP/}:" >&2; echo "  har:    ${got:-(inga)}" >&2; echo "  väntat: ${2:-(inga)}" >&2; exit 1
  fi
  echo "  ${1#$APP/}: ${got:-(inga entitlements)}"
}
expect_entitlements "$HELPERS/node" "com.apple.security.app-sandbox com.apple.security.cs.allow-jit com.apple.security.inherit"
expect_entitlements "$HELPERS/ffmpeg" "com.apple.security.app-sandbox com.apple.security.inherit"
expect_entitlements "$HELPERS/ffprobe" "com.apple.security.app-sandbox com.apple.security.inherit"
for file in $PAYLOAD_MACHOS; do
  [[ -z "$(entitlement_keys "$file")" ]] || { echo "${file#$APP/} har entitlements; tillägg och bibliotek ska inte ha några." >&2; exit 1; }
done
echo "  ${#PAYLOAD_MACHOS} tillägg och bibliotek i nyttolasten: inga entitlements"
APP_ENTITLEMENTS=$(entitlement_keys "$APP")
echo "  Flimmer.app: $APP_ENTITLEMENTS"
for needed in com.apple.security.app-sandbox com.apple.security.network.client com.apple.security.network.server com.apple.security.hardened-process; do
  [[ " $APP_ENTITLEMENTS " == *" $needed "* ]] || { echo "Appen saknar $needed." >&2; exit 1; }
done
for forbidden in com.apple.security.cs.allow-jit com.apple.security.cs.disable-library-validation com.apple.security.cs.allow-unsigned-executable-memory com.apple.security.get-task-allow com.apple.security.inherit; do
  [[ " $APP_ENTITLEMENTS " != *" $forbidden "* ]] || { echo "Appen har $forbidden, som den inte ska ha." >&2; exit 1; }
done

# ffmpeg and node: the copies in the bundle are the ones that were checked. They cannot be run
# from here (a binary signed with `inherit` only starts inside a sandbox), so they are matched
# by their Mach-O UUID, which signing does not change, against Vendor/, where
# `Tools/build-ffmpeg.sh --check` just passed and whose node is the pinned download.
macho_uuid() { otool -l "$1" | awk '/LC_UUID/ { found = 1 } found && /uuid/ { print $2; exit }'; }
for pair in "ffmpeg:Vendor/ffmpeg/ffmpeg" "ffprobe:Vendor/ffmpeg/ffprobe" "node:Vendor/node/node"; do
  bundled="$HELPERS/${pair%%:*}"; source="${pair#*:}"
  [[ -n "$(macho_uuid "$bundled")" && "$(macho_uuid "$bundled")" == "$(macho_uuid "$source")" ]] \
    || { echo "Contents/Helpers/${pair%%:*} är inte samma binär som $source." >&2; exit 1; }
  [[ "$(lipo -archs "$bundled")" == arm64 ]] || { echo "Contents/Helpers/${pair%%:*} är inte arm64." >&2; exit 1; }
done
echo "  node, ffmpeg och ffprobe i bunten är binärerna i Vendor/ (samma Mach-O-UUID); ffmpeg-bygget där klarade --check"
echo "  otool -L Contents/Helpers/ffmpeg:"
otool -L "$HELPERS/ffmpeg" | tail -n +2 | sed 's/^[[:space:]]*/    /'
if otool -L "$HELPERS/ffmpeg" "$HELPERS/ffprobe" "$HELPERS/node" | grep -E '^\s' | awk '{ print $1 }' | grep -vcE '^(/usr/lib/|/System/Library/)' >/dev/null; then
  echo "En binär i Contents/Helpers länkar till annat än systembibliotek." >&2; exit 1
fi
for doc in THIRD_PARTY_NOTICES.md licenses/ffmpeg/COPYING.LGPLv2.1 licenses/ffmpeg/BUILD.txt licenses/LGPL-2.1.txt licenses/LGPL-2.0.txt licenses/LGPL-3.0.txt licenses/GPL-3.0.txt licenses/MPL-1.1.txt licenses/Apache-2.0.txt licenses/NATIVE-LIBRARIES.txt licenses/native/SOURCES.txt licenses/native/freetype-FTL.txt licenses/native/skia-LICENSE.txt licenses/node/LICENSE licenses/COMPONENTS.txt server/dist/local/main.js server/migrations; do
  [[ -e "$APP/Contents/Resources/$doc" ]] || { echo "Contents/Resources/$doc saknas i bunten." >&2; exit 1; }
done
cmp -s THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md" || { echo "Buntens THIRD_PARTY_NOTICES.md är inte den incheckade." >&2; exit 1; }

# The parts Xcode signed, as before.
SIGNED_PARTS=("$APP" "$APP/Contents/Frameworks/SparkKit.framework" "$SPARKLE_FW"
  "$SPARKLE_FW/Versions/B/Autoupdate" "$SPARKLE_FW/Versions/B/Updater.app"
  "$SPARKLE_FW/Versions/B/XPCServices/Installer.xpc" "$SPARKLE_FW/Versions/B/XPCServices/Downloader.xpc")
for part in "${SIGNED_PARTS[@]}"; do
  info=$(codesign -dvv "$part" 2>&1)
  if ! grep -qF "Authority=$IDENTITY" <<< "$info" || ! grep -q "flags=.*runtime" <<< "$info" \
      || ! grep -q "^Timestamp=" <<< "$info"; then
    echo "Fel signatur på ${part#$OUT/} (väntade $IDENTITY, hardened runtime och tidsstämpel):" >&2
    print -r -- "$info" >&2
    exit 1
  fi
done
echo "▸ Signaturer OK: appen, SparkKit, Sparkle.framework, Autoupdate, Updater.app, Installer.xpc, Downloader.xpc, node, ffmpeg, ffprobe och ${#PAYLOAD_MACHOS} tillägg och bibliotek"
echo "▸ Buntens storlek: $(du -sh "$APP" | cut -f1). Störst:"
du -sk "$APP"/Contents/* "$APP"/Contents/Helpers/* "$APP"/Contents/Resources/server/node_modules/* "$APP"/Contents/Resources/server/node_modules/@*/* 2>/dev/null \
  | sort -rn | head -12 | awk -v app="$APP/" '{ size = $1; $1 = ""; sub(/^ /, ""); sub(app, ""); printf "    %6.1f MB  %s\n", size / 1024, $0 }'

# ---- Notarize the app (the complete, signed bundle), staple, check -----------------------
if (( ! DRY_RUN )); then
  echo "▸ Notariserar appen (notarytool, profil $NOTARY_PROFILE)"
  ditto -c -k --keepParent "$APP" "$OUT/upload.zip"
  xcrun notarytool submit "$OUT/upload.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  rm "$OUT/upload.zip"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

# ---- Zip (what Sparkle downloads) ------------------------------------------------------
ZIP="$OUT/Flimmer-$VERSION.zip"
rm -f "$ZIP" "$ZIP.sha256"
# The zip, a copy of the app for the DMG, and the DMG.
guard "Zip och DMG" "$OUT" 900
ditto -c -k --keepParent "$APP" "$ZIP"
(cd "$OUT" && shasum -a 256 "Flimmer-$VERSION.zip" > "Flimmer-$VERSION.zip.sha256")
ZIP_LENGTH=$(stat -f %z "$ZIP")
if (( DRY_RUN )); then
  ED_SIGNATURE=""
else
  # Account "flimmer" only – the default "ed25519" account is Glimmer's key.
  SIGN_OUTPUT=$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" "$ZIP")
  ED_SIGNATURE=$(sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p' <<< "$SIGN_OUTPUT")
  [[ -n "$ED_SIGNATURE" ]] || { echo "sign_update gav ingen signatur – avbryter." >&2; exit 1; }
fi

# ---- DMG (what people download from the site) ------------------------------------------
DMG="$OUT/Flimmer-$VERSION.dmg"
rm -f "$DMG"
mkdir -p "$OUT/dmg"
ditto "$APP" "$OUT/dmg/Flimmer.app"
# The link to /Applications under its standard name, as Glimmer's DMG and almost every Mac DMG has it.
ln -s /Applications "$OUT/dmg/Applications"
hdiutil create -volname "Flimmer $VERSION" -srcfolder "$OUT/dmg" -ov -format ULFO "$DMG" >/dev/null
rm -rf "$OUT/dmg"
codesign --sign "$IDENTITY" --timestamp "$DMG"
codesign --verify --verbose=2 "$DMG"
if (( ! DRY_RUN )); then
  echo "▸ Notariserar DMG:n (notarytool, profil $NOTARY_PROFILE)"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type install --verbose=2 "$DMG"
fi
(cd "$OUT" && shasum -a 256 "Flimmer-$VERSION.dmg" > "Flimmer-$VERSION.dmg.sha256")
guard_after "Zip och DMG" "$OUT"

# ---- Appcast (Sparkle's feed, hosted at SUFeedURL) -------------------------------------
if (( DRY_RUN )); then
  APPCAST="$OUT/appcast-UNSIGNED.xml"
  SIGNATURE_ATTR=""
  NOTE="<!-- OSIGNERAD TORRKÖRNING: ingen sparkle:edSignature. Sparkle avvisar det här flödet; publicera det aldrig. -->"
  TITLE_SUFFIX=" (OSIGNERAD TORRKÖRNING)"
else
  APPCAST="$OUT/appcast.xml"
  SIGNATURE_ATTR=" sparkle:edSignature=\"$ED_SIGNATURE\""
  NOTE=""
  TITLE_SUFFIX=""
fi
MIN_SYSTEM=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$APP/Contents/Info.plist")
cat > "$APPCAST" <<EOF
<?xml version="1.0" encoding="utf-8"?>
$NOTE
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Flimmer$TITLE_SUFFIX</title>
    <link>$FEED_URL</link>
    <language>en</language>
    <item>
      <title>Flimmer $VERSION$TITLE_SUFFIX</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_SYSTEM</sparkle:minimumSystemVersion>
      <enclosure url="${DOWNLOAD_PREFIX}Flimmer-$VERSION.zip" length="$ZIP_LENGTH" type="application/octet-stream"$SIGNATURE_ATTR/>
    </item>
  </channel>
</rss>
EOF
xmllint --noout "$APPCAST"

if (( DRY_RUN )); then
  echo "Torrkörningen klar (inget notariserat, signerat för Sparkle, taggat eller uppladdat):"
  echo "  app:     $APP  ($(du -sh "$APP" | cut -f1), Developer ID-signerad med hjälparen, INTE notariserad)"
  echo "  zip:     $ZIP  ($(cut -d' ' -f1 "$ZIP.sha256"))"
  echo "  dmg:     $DMG  (Developer ID-signerad, INTE notariserad – Gatekeeper avvisar den)"
  echo "  appcast: $APPCAST  (OSIGNERAD)"
  echo "  SUPublicEDKey i appen: $APP_KEY"
  disk_guard_report "$BUILD_DIR"
  exit 0
fi

git tag -a "$TAG" -m "Flimmer $VERSION ($BUILD)"
echo "Klar:"
echo "  zip:     $ZIP  (SHA-256 $(cut -d' ' -f1 "$ZIP.sha256"), Sparkle-signerad med kontot $SPARKLE_ACCOUNT)"
echo "  dmg:     $DMG  (notariserad och häftad)"
echo "  appcast: $APPCAST  (publiceras på $FEED_URL, zip:en under $DOWNLOAD_PREFIX)"
echo "Taggad $TAG lokalt – publicera med: git push origin $TAG"
