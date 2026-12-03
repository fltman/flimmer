#!/bin/zsh
# Puts the local helper into a built Flimmer.app and signs it, in the order docs/RELEASE.md
# gives ("Standalone: the embedded server helper"). Used by Tools/release.sh (Developer ID,
# secure timestamps) and by Tools/stage-local-server.sh (a Debug build, Apple Development).
#
#   Tools/embed-local-helper.sh --app <Flimmer.app> --identity <codesign identity> --payload <folder>
#       --node <node binary> [--node-license <file>] [--ffmpeg <folder with ffmpeg, ffprobe, …>]
#       [--timestamp] [--components <text>]
#
#   Contents/Helpers/node                  the Node binary; Tools/local-helper.entitlements
#                                          (app-sandbox, inherit, allow-jit)
#   Contents/Helpers/ffmpeg, ffprobe       from --ffmpeg (Tools/build-ffmpeg.sh's Vendor/ffmpeg);
#                                          Tools/local-tool.entitlements (app-sandbox, inherit)
#   Contents/Resources/server/             the payload (videoproducer's build-standalone-payload.sh)
#   Contents/Resources/licenses/           ffmpeg's LGPL text and build, Node.js's licence file,
#                                          the texts in Licenses/, native/ (the licence files
#                                          of the libraries of canvas and Skia) with all of
#                                          them joined in NATIVE-LIBRARIES.txt, and
#                                          COMPONENTS.txt (what was bundled from what);
#                                          Hjälp > Licenser shows them
#
# Signing: every Mach-O in the payload is found by its content, not its name, and signed on
# its own with the hardened runtime and no entitlements; then node, then ffmpeg and ffprobe,
# then the app again with the entitlements it already had. Never --deep. With --timestamp
# each signature gets a secure timestamp (a release); without, none (a Debug build).
# Nothing is uploaded.
set -euo pipefail
ROOT=${0:A:h:h}
source "$ROOT/Tools/lib/disk-guard.zsh"
APP=""; IDENTITY=""; PAYLOAD=""; NODE=""; NODE_LICENSE=""; FFMPEG_DIR=""; TIMESTAMP=(--timestamp=none); COMPONENTS=""
while (( $# )); do
  case $1 in
    --app) APP=$2; shift 2 ;;
    --identity) IDENTITY=$2; shift 2 ;;
    --payload) PAYLOAD=$2; shift 2 ;;
    --node) NODE=$2; shift 2 ;;
    --node-license) NODE_LICENSE=$2; shift 2 ;;
    --ffmpeg) FFMPEG_DIR=$2; shift 2 ;;
    --timestamp) TIMESTAMP=(--timestamp); shift ;;
    --components) COMPONENTS=$2; shift 2 ;;
    *) echo "usage: $0 --app <Flimmer.app> --identity <identity> --payload <folder> --node <node> [--node-license <file>] [--ffmpeg <folder>] [--timestamp] [--components <text>]" >&2; exit 64 ;;
  esac
done
[[ -d "$APP/Contents/MacOS" ]] || { echo "error: $APP is not an app bundle." >&2; exit 1; }
[[ -n "$IDENTITY" ]] || { echo "error: no signing identity (--identity)." >&2; exit 1; }
[[ -f "$PAYLOAD/dist/local/main.js" && -d "$PAYLOAD/node_modules" ]] || { echo "error: $PAYLOAD is not a server payload (dist/local/main.js, node_modules)." >&2; exit 1; }
[[ -x "$NODE" ]] || { echo "error: no Node binary at $NODE." >&2; exit 1; }
if otool -L "$NODE" | tail -n +2 | awk '{ print $1 }' | grep -vcE '^(/usr/lib/|/System/Library/)' >/dev/null; then
  echo "error: $NODE links to libraries outside the system (a Homebrew node?). Use Tools/fetch-node.sh." >&2; exit 1
fi
if [[ -n "$FFMPEG_DIR" ]]; then
  [[ -x "$FFMPEG_DIR/ffmpeg" && -x "$FFMPEG_DIR/ffprobe" ]] || { echo "error: no ffmpeg and ffprobe in $FFMPEG_DIR (Tools/build-ffmpeg.sh)." >&2; exit 1; }
fi
APP=${APP:A}
HELPERS="$APP/Contents/Helpers"; RESOURCES="$APP/Contents/Resources"; SERVER="$RESOURCES/server"; LICENSES="$RESOURCES/licenses"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "embed-local-helper" "$APP" "${TMPDIR:-}"

# The app's entitlements, as it is signed now: it is sealed again with exactly these.
ENTITLEMENTS=$(mktemp -t flimmer-app-entitlements)
MACHOS=$(mktemp -t flimmer-machos)
trap 'rm -f "$ENTITLEMENTS" "$MACHOS"' EXIT
codesign -d --entitlements - --xml "$APP" > "$ENTITLEMENTS" 2>/dev/null
[[ -s "$ENTITLEMENTS" ]] || { echo "error: $APP has no entitlements to keep (is it signed?)." >&2; exit 1; }

# The payload, Node, ffmpeg and ffprobe are copied into the bundle (cloned where the volume
# can): up to about 300 MB on the app's volume. The two temporary files above are a few kB.
disk_guard_before "Hjälparen in i bunten" "$APP" 400 || exit 1

# 1. Into the bundle.
rm -rf "$SERVER" "$LICENSES" "$HELPERS/node" "$HELPERS/ffmpeg" "$HELPERS/ffprobe"
mkdir -p "$HELPERS" "$RESOURCES" "$LICENSES/node"
cp -c "$NODE" "$HELPERS/node" 2>/dev/null || cp "$NODE" "$HELPERS/node"
cp -Rc "$PAYLOAD" "$SERVER" 2>/dev/null || cp -R "$PAYLOAD" "$SERVER"
rm -f "$SERVER/.stamp" "$SERVER/.flimmer-payload"
find "$SERVER" -name .DS_Store -delete
[[ -n "$NODE_LICENSE" && -f "$NODE_LICENSE" ]] && cp "$NODE_LICENSE" "$LICENSES/node/LICENSE"
if [[ -n "$FFMPEG_DIR" ]]; then
  cp "$FFMPEG_DIR/ffmpeg" "$FFMPEG_DIR/ffprobe" "$HELPERS/"
  mkdir -p "$LICENSES/ffmpeg"
  cp "$FFMPEG_DIR/COPYING.LGPLv2.1" "$FFMPEG_DIR/LICENSE.md" "$LICENSES/ffmpeg/"
  {
    echo "ffmpeg and ffprobe in this copy of Flimmer (Contents/Helpers)"
    echo "==============================================================="
    echo
    echo "Licence: GNU Lesser General Public License, version 2.1 or later (COPYING.LGPLv2.1 beside this file)."
    echo "They are separate programs that Flimmer runs; nothing of ffmpeg is linked into Flimmer."
    echo "Source: the unmodified official release named below, from https://ffmpeg.org/releases/."
    echo "Brattoo AB publishes the same tarball beside the download, under"
    echo "https://flimmer.brattoo.com/releases/lgpl-sources/ (THIRD_PARTY_NOTICES.md names each file),"
    echo "and sends it on request for three years: open an issue at https://github.com/fltman/flimmer."
    echo "To build the same binaries, or your own replacement: Tools/build-ffmpeg.sh in Flimmer's"
    echo "source (https://github.com/fltman/flimmer) runs exactly the configure line below."
    echo
    cat "$FFMPEG_DIR/BUILD-INFO"; echo
    cat "$FFMPEG_DIR/CONFIGURE"; echo
    for list in buildconf encoders decoders muxers demuxers filters; do
      echo "---- ffmpeg -$list"; cat "$FFMPEG_DIR/$list.txt"; echo
    done
  } > "$LICENSES/ffmpeg/BUILD.txt"
fi
# The GNU texts (LGPL 2.1: ffmpeg, cairo, glib…; LGPL 2.0: pango; LGPL 3.0 and the GPL 3.0 it
# refers to: libvips), MPL 1.1 (cairo's other licence), MPL 2.0 (the Rust crates in librsvg
# and the Skia add-on: cssparser and others) and Apache 2.0.
cp "$ROOT"/Licenses/*.txt "$LICENSES/"
# The licence files of the native libraries of canvas and Skia (Licenses/native/), as they
# are, and joined into one document for Hjälp > Licenser.
mkdir -p "$LICENSES/native"
cp "$ROOT"/Licenses/native/*.txt "$LICENSES/native/"
{
  echo "Licences of the native libraries in this copy of Flimmer"
  echo "========================================================="
  echo
  echo "The libraries that node-canvas ships beside its add-on, and what is built into the Skia"
  echo "add-on of @napi-rs/canvas (Contents/Resources/server/node_modules). THIRD_PARTY_NOTICES.md"
  echo "(Översikt) says which library is which file, in which version and under which licence."
  echo "The GNU LGPL 2.0, 2.1 and 3.0, MPL 1.1, MPL 2.0 and Apache 2.0 are documents of their own."
  echo
  cat "$ROOT/Licenses/native/SOURCES.txt"
  for text in "$ROOT"/Licenses/native/*.txt; do
    [[ "${text:t}" == SOURCES.txt ]] && continue
    echo; echo
    echo "==============================================================================="
    echo "${text:t:r}"
    echo "==============================================================================="
    echo
    cat "$text"
  done
} > "$LICENSES/NATIVE-LIBRARIES.txt"
[[ -n "$COMPONENTS" ]] && print -r -- "$COMPONENTS" > "$LICENSES/COMPONENTS.txt"
true

# 2. Every Mach-O in the payload, by content. `file` is asked about every file at once.
find "$SERVER" -type f -print0 | xargs -0 file --no-pad --separator '|' | awk -F'|' '$2 ~ /Mach-O/ { print $1 }' | sort -u > "$MACHOS"
count=$(wc -l < "$MACHOS" | tr -d ' ')
(( count > 0 )) || { echo "error: no Mach-O files in the payload: sharp, canvas and bcrypt should be there." >&2; exit 1; }

# 3. Sign inside-out, each file on its own.
while IFS= read -r file; do
  codesign --force --sign "$IDENTITY" --options runtime $TIMESTAMP "$file" 2>/dev/null \
    || { echo "error: could not sign ${file#$APP/}" >&2; codesign --force --sign "$IDENTITY" --options runtime $TIMESTAMP "$file"; exit 1; }
done < "$MACHOS"
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")
# codesign says "replacing existing signature" for each of these; anything else it says is shown.
quiet() {
  local out
  out=$("$@" 2>&1) || { print -r -- "$out" >&2; return 1; }
  print -r -- "$out" | grep -v 'replacing existing signature' >&2 || true
}
quiet codesign --force --sign "$IDENTITY" --options runtime $TIMESTAMP --identifier "$BUNDLE_ID.helper.node" \
  --entitlements "$ROOT/Tools/local-helper.entitlements" "$HELPERS/node"
if [[ -n "$FFMPEG_DIR" ]]; then
  for tool in ffmpeg ffprobe; do
    quiet codesign --force --sign "$IDENTITY" --options runtime $TIMESTAMP --identifier "$BUNDLE_ID.helper.$tool" \
      --entitlements "$ROOT/Tools/local-tool.entitlements" "$HELPERS/$tool"
  done
fi
quiet codesign --force --sign "$IDENTITY" --options runtime $TIMESTAMP --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict "$APP"

echo "embedded: node $("$NODE" --version 2>/dev/null || echo '?'), $count add-ons and libraries signed${FFMPEG_DIR:+, ffmpeg and ffprobe}, payload $(du -sh "$SERVER" | cut -f1)"
echo "signed as: $IDENTITY"
