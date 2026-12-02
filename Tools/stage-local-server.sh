#!/bin/zsh
# Puts the local helper into a built DEBUG Flimmer.app, so "Arbeta på den här Macen" works
# in a development build. Debug only: the release build's bundling and signing is a later
# stage (Tools/release.sh is not involved and refuses nothing because of this script).
#
#   Tools/stage-local-server.sh [--node <node binary>] [--ffmpeg <folder> | --no-ffmpeg] [--server <videoproducer/server>] [--app <Flimmer.app>] [--rebuild]
#
#   --node    A self-contained Node binary (the official macOS arm64 tarball's bin/node; a
#             Homebrew node links to libraries outside the sandbox and will not start).
#             Default: Vendor/node/node (Tools/fetch-node.sh), else $FLIMMER_NODE_BIN.
#   --ffmpeg  A folder with ffmpeg and ffprobe built by Tools/build-ffmpeg.sh.
#             Default: Vendor/ffmpeg when it exists. Without them (or with --no-ffmpeg) the
#             helper answers needs_ffmpeg for rendering, lip sync, video thumbnails and Ogg.
#   --server  The server folder of a videoproducer checkout with `npm install` done.
#             Default: $VP/server, ../videoproducer/server, ~/Projekt/videoproducer/server.
#   --app     Default: DerivedData/Build/Products/Debug/Flimmer.app (after the Debug build).
#   --rebuild Build the payload again even if the server checkout has not changed.
#
# Why a sandboxed Debug app needs this: the helper inherits Flimmer's sandbox, so it cannot
# read a server checkout, a Node installation or an ffmpeg outside the app's container. All
# of it must be inside the bundle (Tools/embed-local-helper.sh does the copying and signing):
#   Contents/Helpers/node              signed with Tools/local-helper.entitlements
#                                      (app-sandbox + inherit + allow-jit), hardened runtime
#   Contents/Helpers/ffmpeg, ffprobe   signed with Tools/local-tool.entitlements
#                                      (app-sandbox + inherit)
#   Contents/Resources/server/         the pruned payload from the server's
#                                      scripts/build-standalone-payload.sh
#   Contents/Resources/licenses/       what Hjälp > Licenser shows beside the notices
# Everything is signed with the SAME identity as the Debug app ("Apple Development", one
# Team ID): with the hardened runtime, Node may only load add-ons (sharp, canvas, bcrypt)
# signed by its own team. Each Mach-O is signed on its own, then the app is sealed again
# with its existing entitlements. No Developer ID, no notarization.
set -euo pipefail
# npm asks the registry about npm@latest on any command (also the server's payload script and
# test runs started from here): never.
export NPM_CONFIG_UPDATE_NOTIFIER=false
ROOT=${0:A:h:h}
source "$ROOT/Tools/lib/disk-guard.zsh"
APP="$ROOT/DerivedData/Build/Products/Debug/Flimmer.app"
NODE=""
FFMPEG_DIR=""; NO_FFMPEG=0
SERVER=""
REBUILD=0
while (( $# )); do
  case $1 in
    --app) APP=$2; shift 2 ;;
    --node) NODE=$2; shift 2 ;;
    --ffmpeg) FFMPEG_DIR=$2; shift 2 ;;
    --no-ffmpeg) NO_FFMPEG=1; shift ;;
    --server) SERVER=$2; shift 2 ;;
    --rebuild) REBUILD=1; shift ;;
    *) echo "usage: $0 [--node <node>] [--ffmpeg <dir> | --no-ffmpeg] [--server <dir>] [--app <Flimmer.app>] [--rebuild]" >&2; exit 64 ;;
  esac
done
if [[ -z "$NODE" ]]; then
  if [[ -x "$ROOT/Vendor/node/node" ]]; then NODE="$ROOT/Vendor/node/node"; else NODE=${FLIMMER_NODE_BIN:-}; fi
fi
if (( NO_FFMPEG )); then FFMPEG_DIR=""; elif [[ -z "$FFMPEG_DIR" && -x "$ROOT/Vendor/ffmpeg/ffmpeg" ]]; then FFMPEG_DIR="$ROOT/Vendor/ffmpeg"; fi
if [[ -z "$SERVER" ]]; then
  for candidate in "${VP:+$VP/server}" "$ROOT/../videoproducer/server" "$HOME/Projekt/videoproducer/server"; do
    [[ -n "$candidate" && -f "$candidate/scripts/build-standalone-payload.sh" ]] && { SERVER=$candidate; break; }
  done
fi
[[ -d "$APP" ]] || { echo "error: $APP does not exist. Build the Debug app first." >&2; exit 1; }
[[ -n "$NODE" && -x "$NODE" ]] || { echo "error: no Node binary. Run Tools/fetch-node.sh, or give one with --node or FLIMMER_NODE_BIN (the official macOS tarball's bin/node)." >&2; exit 1; }
[[ -n "$SERVER" && -f "$SERVER/scripts/build-standalone-payload.sh" ]] || { echo "error: no server checkout with scripts/build-standalone-payload.sh (use --server)." >&2; exit 1; }
SERVER=${SERVER:A}; APP=${APP:A}

BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")
[[ "$BUNDLE_ID" == *.debug ]] || { echo "error: $APP is $BUNDLE_ID. This script only stages Debug builds (…​.debug)." >&2; exit 1; }
IDENTITY=$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Apple Development.*\)$/\1/p' | head -1)
[[ -n "$IDENTITY" ]] || { echo "error: $APP is not signed with an Apple Development identity." >&2; exit 1; }
if otool -L "$NODE" | grep -cE '/opt/homebrew|/usr/local/(Cellar|opt)' >/dev/null; then
  echo "error: $NODE links to libraries outside the app (Homebrew). Use the official Node tarball's bin/node." >&2; exit 1
fi

# 1. The payload, cached per server commit.
# In this repository's build/ (FLIMMER_BUILD_DIR moves it), never in the home folder.
BUILD_DIR=${FLIMMER_BUILD_DIR:-$ROOT/build}
PAYLOAD="$BUILD_DIR/local-payload"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "stage-local-server" "$PAYLOAD" "$APP" "${TMPDIR:-}"
STAMP="$(git -C "$SERVER" rev-parse HEAD 2>/dev/null || echo unknown)$(git -C "$SERVER" status --porcelain -- . 2>/dev/null | shasum | cut -c1-12)"
if (( REBUILD )) || [[ ! -f "$PAYLOAD/.stamp" || "$(cat "$PAYLOAD/.stamp" 2>/dev/null)" != "$STAMP" ]]; then
  disk_guard_before "Serverns nyttolast" "$PAYLOAD" 600 || exit 1
  mkdir -p "$BUILD_DIR"
  "$SERVER/scripts/build-standalone-payload.sh" "$PAYLOAD" | sed 's/^/  /'
  echo "$STAMP" > "$PAYLOAD/.stamp"
else
  echo "payload up to date ($PAYLOAD)"
fi

# 2. Into the bundle, and signed (every Mach-O on its own, then node, the tools, the app).
NODE_LICENSE=""; [[ -f "${NODE:h}/LICENSE" ]] && NODE_LICENSE="${NODE:h}/LICENSE"
"$ROOT/Tools/embed-local-helper.sh" --app "$APP" --identity "$IDENTITY" --payload "$PAYLOAD" --node "$NODE" \
  ${NODE_LICENSE:+--node-license} ${NODE_LICENSE:+"$NODE_LICENSE"} ${FFMPEG_DIR:+--ffmpeg} ${FFMPEG_DIR:+"$FFMPEG_DIR"} \
  --components "Debug build staged $(date -u +%Y-%m-%dT%H:%M:%SZ); server $STAMP"
[[ -n "$FFMPEG_DIR" ]] || echo "no ffmpeg staged: rendering, lip sync, video thumbnails and Ogg answer needs_ffmpeg (Tools/build-ffmpeg.sh, then run this again)"
echo "start:  $APP/Contents/MacOS/Flimmer"
echo "        a test start that must not touch the Keychain: add  -ai.noKeychain YES  (keys and sign-ins are then kept in memory for that run)"
