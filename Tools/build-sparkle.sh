#!/bin/zsh
# Builds Sparkle (MIT, automatic updates) from a pinned source tag into Vendor/Sparkle/:
#   Vendor/Sparkle/Sparkle.xcframework   macOS, arm64 + arm64e: the framework with Autoupdate,
#                                        Updater.app and the Installer and Downloader XPC services
#   Vendor/Sparkle/bin/                  generate_keys, sign_update, generate_appcast (arm64),
#                                        used by Tools/release.sh
#   Vendor/Sparkle/LICENSE, BUILD-INFO   Sparkle's license and what was built from what
#
# Why from source: Sparkle's SwiftPM package is a prebuilt binary without an arm64e slice, and
# Flimmer is built with Enhanced Security (arm64e, pointer authentication), which needs every
# library loaded into the app to be arm64e. Nothing here is committed (Vendor/ is gitignored);
# run this once per checkout, before building the app:
#   Tools/build-sparkle.sh            # skips the build when the output matches the pins
#   Tools/build-sparkle.sh --force    # rebuilds anyway, from the source and packages already here
#   Tools/build-sparkle.sh --fetch    # the owner's yes to FETCHING: the clone of Sparkle's source
#                                     # when it is not here, and Sparkle's own remote package
#                                     # (swift-argument-parser) when it is not in the kept
#                                     # SourcePackages folder. Without it nothing is fetched: the
#                                     # build resolves the package from that folder only
#                                     # (-disableAutomaticPackageResolution, -skipPackageUpdates),
#                                     # and the script stops when source or package is missing.
#                                     # (FLIMMER_NO_FETCH=1 refuses every fetch, also with --fetch.)
#   FLIMMER_VENDOR_SRC=/big/disk Tools/build-sparkle.sh   # where the source and build go
#
# The products are signed ad hoc (Sparkle's own default); Xcode re-signs the embedded framework
# and everything in it with the app's identity (Apple Development for Debug, Developer ID on
# export). The command-line tools stay ad hoc signed and only run on this Mac.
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
ROOT="${0:A:h:h}"

SPARKLE_REPO=https://github.com/sparkle-project/Sparkle
SPARKLE_TAG=2.10.1
# The commit that tag points to ("Update Package management files for version 2.10.1",
# 2026-10-25). The clone is refused if the tag ever resolves to anything else.
SPARKLE_COMMIT=ab7d71291238df6e0492143b120c9b696a35f603
FRAMEWORK_ARCHS="arm64 arm64e"
TOOLS_ARCHS="arm64"
TOOLS=(generate_keys sign_update generate_appcast)

SRC_ROOT="${FLIMMER_VENDOR_SRC:-$ROOT/build/vendor-src}"
SRC="$SRC_ROOT/Sparkle-$SPARKLE_TAG"
WORK="$SRC_ROOT/sparkle-build"
OUT="$ROOT/Vendor/Sparkle"
XCF="$OUT/Sparkle.xcframework"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "build-sparkle" "$SRC_ROOT" "$OUT" "${TMPDIR:-}"
# Sparkle's project has a remote Swift package (swift-argument-parser, for its command-line
# tools). Xcode would resolve it from the network at EVERY build of Sparkle, so its checkout is
# kept here, outside the build folder that is emptied each time, and the build is told to use
# only what is in it.
PACKAGES="$SRC_ROOT/sparkle-packages"
STAMP="$OUT/BUILD-INFO"
EXPECTED_STAMP="Sparkle $SPARKLE_TAG $SPARKLE_COMMIT framework=$FRAMEWORK_ARCHS tools=$TOOLS_ARCHS"

source "$ROOT/Tools/lib/fetch-guard.zsh"
FORCE=0; FETCH=0
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    --fetch) FETCH=1 ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Okänd flagga: $arg" >&2; exit 2 ;;
  esac
done

# The framework binary inside the xcframework (macos-arm64_arm64e/Sparkle.framework).
framework_binary() {
  local f
  for f in "$XCF"/macos-*/Sparkle.framework/Versions/B/Sparkle(N); do print -r -- "$f"; return 0; done
  return 1
}
# has_archs <binary> <archs…>: the binary has exactly these architectures.
has_archs() {
  local bin="$1"; shift
  [[ -f "$bin" ]] || return 1
  local have=(${(o)$(lipo -archs "$bin" 2>/dev/null)}) want=(${(o)@})
  [[ "${have[*]}" == "${want[*]}" ]]
}
up_to_date() {
  [[ -f "$STAMP" && "$(head -1 "$STAMP")" == "$EXPECTED_STAMP" ]] || return 1
  local fw; fw=$(framework_binary) || return 1
  local base="${fw:h}"
  has_archs "$fw" ${=FRAMEWORK_ARCHS} || return 1
  has_archs "$base/Autoupdate" ${=FRAMEWORK_ARCHS} || return 1
  has_archs "$base/Updater.app/Contents/MacOS/Updater" ${=FRAMEWORK_ARCHS} || return 1
  has_archs "$base/XPCServices/Installer.xpc/Contents/MacOS/Installer" ${=FRAMEWORK_ARCHS} || return 1
  has_archs "$base/XPCServices/Downloader.xpc/Contents/MacOS/Downloader" ${=FRAMEWORK_ARCHS} || return 1
  local tool
  for tool in $TOOLS; do [[ -x "$OUT/bin/$tool" ]] || return 1; done
}

if (( ! FORCE )) && up_to_date; then
  echo "Sparkle $SPARKLE_TAG ($SPARKLE_COMMIT) finns redan i ${OUT#$ROOT/} – inget att bygga (--force bygger om)."
  exit 0
fi

# ---- Source: a shallow clone of exactly the pinned tag -----------------------------------
# Sparkle's source (about 40 MB) and two derived-data folders (about 750 MB), all under
# FLIMMER_VENDOR_SRC (default build/vendor-src), never ~/Library/Developer/Xcode/DerivedData.
source "$ROOT/Tools/lib/disk-guard.zsh"
disk_guard_before "Bygga Sparkle" "$SRC_ROOT" 2000 || exit 1
mkdir -p "$SRC_ROOT"
src_ok() {
  [[ -d "$SRC/.git" ]] || return 1
  [[ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null)" == "$SPARKLE_COMMIT" ]] || return 1
  [[ -z "$(git -C "$SRC" status --porcelain 2>/dev/null)" ]]
}
if ! src_ok; then
  fetch_needs_flag $FETCH "Sparkle $SPARKLE_TAG:s källkod ($SPARKLE_REPO); den finns inte (eller är ändrad) i ${SRC#$ROOT/}" || exit 1
  rm -rf "$SRC"
  echo "▸ Hämtar Sparkle $SPARKLE_TAG från $SPARKLE_REPO"
  git -c advice.detachedHead=false clone --quiet --depth 1 --single-branch --branch "$SPARKLE_TAG" \
    "$SPARKLE_REPO" "$SRC"
fi
head_commit=$(git -C "$SRC" rev-parse HEAD)
tag_commit=$(git -C "$SRC" rev-parse "refs/tags/$SPARKLE_TAG^{commit}")
if [[ "$head_commit" != "$SPARKLE_COMMIT" || "$tag_commit" != "$SPARKLE_COMMIT" ]]; then
  echo "Taggen $SPARKLE_TAG pekar på $tag_commit (utcheckat: $head_commit), väntade $SPARKLE_COMMIT – avbryter." >&2
  echo "Ändra inte pinningen utan att granska vad som ändrats i Sparkle." >&2
  rm -rf "$SRC"
  exit 1
fi
echo "▸ Källkod: Sparkle $SPARKLE_TAG = $SPARKLE_COMMIT (verifierad)"

# ---- Framework: Sparkle's own xcframework recipe (Configurations/make-xcframework.sh) ------
# archive of the Sparkle scheme with BUILD_LIBRARY_FOR_DISTRIBUTION, then -create-xcframework
# with the dSYMs of the framework and its helpers. Only ARCHS differs: arm64 + arm64e.
# The kept packages: seeded once from an earlier build's derived data (where Xcode put them
# before this folder existed), then used as they are.
packages_here() { [[ -n "$(ls -A "$PACKAGES/checkouts" 2>/dev/null)" ]]; }
if ! packages_here; then
  for old in "$WORK/DerivedData/SourcePackages" "$WORK/DerivedData-tools/SourcePackages"; do
    [[ -n "$(ls -A "$old/checkouts" 2>/dev/null)" ]] || continue
    rm -rf "$PACKAGES"; cp -c -R "$old" "$PACKAGES" 2>/dev/null || cp -R "$old" "$PACKAGES"
    echo "▸ Sparkles paket (swift-argument-parser) behålls i ${PACKAGES#$ROOT/} (tagna ur ett tidigare bygge)"
    break
  done
fi
PACKAGE_FLAGS=(-clonedSourcePackagesDirPath "$PACKAGES")
if packages_here && (( ! FETCH )); then
  # Nothing is resolved or updated from the network: only what the folder has, at the versions
  # in Sparkle's own Package.resolved.
  PACKAGE_FLAGS+=(-disableAutomaticPackageResolution -skipPackageUpdates)
  echo "▸ Sparkles paket: ur ${PACKAGES#$ROOT/}, ingen upplösning mot nätet"
elif ! packages_here; then
  fetch_needs_flag $FETCH "Sparkles fjärrpaket swift-argument-parser (github.com); det finns inte i ${PACKAGES#$ROOT/}" || exit 1
  echo "▸ Sparkles paket hämtas till ${PACKAGES#$ROOT/} (--fetch)"
else
  fetch_guard "Sparkles fjärrpaket (upplösning mot nätet med --fetch)" || exit 1
  echo "▸ Sparkles paket: ${PACKAGES#$ROOT/}, upplösning mot nätet tillåten (--fetch)"
fi
rm -rf "$WORK"
mkdir -p "$WORK"
LOG="$WORK/build.log"
echo "▸ Bygger Sparkle.framework ($FRAMEWORK_ARCHS) – logg: $LOG"
xcodebuild archive -project "$SRC/Sparkle.xcodeproj" -scheme Sparkle -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$WORK/Sparkle.xcarchive" \
  -derivedDataPath "$WORK/DerivedData" "${PACKAGE_FLAGS[@]}" \
  ARCHS="$FRAMEWORK_ARCHS" ONLY_ACTIVE_ARCH=NO BUILD_LIBRARY_FOR_DISTRIBUTION=YES SKIP_INSTALL=NO \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= > "$LOG" 2>&1 \
  || { grep -E "error:" "$LOG" | head -20 >&2; echo "Sparkle-bygget misslyckades – se $LOG" >&2; exit 1; }

ARCHIVE="$WORK/Sparkle.xcarchive"
DSYMS="$ARCHIVE/dSYMs"
debug_symbols=()
for d in Sparkle.framework Autoupdate Updater.app Installer.xpc Downloader.xpc; do
  [[ -d "$DSYMS/$d.dSYM" ]] && debug_symbols+=(-debug-symbols "$DSYMS/$d.dSYM")
done
STAGE="$WORK/out"
rm -rf "$STAGE"; mkdir -p "$STAGE/bin"
xcodebuild -create-xcframework -framework "$ARCHIVE/Products/Library/Frameworks/Sparkle.framework" \
  "${debug_symbols[@]}" -output "$STAGE/Sparkle.xcframework" >> "$LOG" 2>&1 \
  || { echo "xcodebuild -create-xcframework misslyckades – se $LOG" >&2; exit 1; }

# ---- Command-line tools (release.sh: keys, update signatures, appcast) --------------------
echo "▸ Bygger ${TOOLS[*]} ($TOOLS_ARCHS)"
for tool in $TOOLS; do
  xcodebuild build -project "$SRC/Sparkle.xcodeproj" -scheme "$tool" -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$WORK/DerivedData-tools" "${PACKAGE_FLAGS[@]}" \
    ARCHS="$TOOLS_ARCHS" ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    >> "$LOG" 2>&1 \
    || { grep -E "error:" "$LOG" | tail -20 >&2; echo "$tool kunde inte byggas – se $LOG" >&2; exit 1; }
  cp "$WORK/DerivedData-tools/Build/Products/Release/$tool" "$STAGE/bin/"
done

cp "$SRC/LICENSE" "$STAGE/LICENSE"
{
  print -r -- "$EXPECTED_STAMP"
  print -r -- "source: $SPARKLE_REPO tag $SPARKLE_TAG"
  print -r -- "built: $(date -u +%Y-%m-%dT%H:%M:%SZ) with $(xcodebuild -version | tr '\n' ' ')"
} > "$STAGE/BUILD-INFO"

# Replace the output only now that everything built.
rm -rf "$OUT"; mkdir -p "${OUT:h}"
mv "$STAGE" "$OUT"
up_to_date || { echo "Utdata saknar något eller har fel arkitekturer – se $LOG" >&2; exit 1; }
fw=$(framework_binary)
echo "✔ ${XCF#$ROOT/}"
for bin in "$fw" "${fw:h}/Autoupdate" "${fw:h}/Updater.app/Contents/MacOS/Updater" \
    "${fw:h}/XPCServices/Installer.xpc/Contents/MacOS/Installer" \
    "${fw:h}/XPCServices/Downloader.xpc/Contents/MacOS/Downloader" "$OUT"/bin/*; do
  echo "  ${bin#$OUT/}: $(lipo -archs "$bin")"
done
