#!/bin/zsh
# A copy of the Debug build for a visiting test (another app's session trying its round trip
# against Flimmer; the series' shared rules "Gästkopior för prov"): the same program under a bundle id
# of its own, so it has its own sandbox container. Nothing of the visitor's lands in the saved
# windows, settings, offline cache, local-mode data or Keychain items of the copy Flimmer's
# own work uses, and nothing of ours is seen by it.
#
#   Tools/guest-copy.sh [--from <Flimmer.app>]     → prints the copy's path (build/guest/Flimmer.app)
#   scripts/guest-copy.sh                          the same (where the family looks for it)
#   Tools/guest-copy.sh --verify [--expect [<commit>]] [--from <Flimmer.app>]
#                                                  is the copy the Debug build there? (before every GUI pass)
#
# BUILD STAMP. The copy carries the stamp of the build it was made of, in
# Contents/Resources/guest-build-stamp.txt (written before signing, so the signature covers it):
# the app tree's HEAD commit, whether the tree had changes (the untracked Vendor link aside),
# when the build was made (the newest of its two binaries) and the SHA-256 of the main binary
# and of Flimmer.debug.dylib as they are in the Debug build. The stamp is printed (on stderr; the
# last line on stdout is still the copy's path). `--verify` fails, with a sentence that says why,
# when there is no copy or it has no stamp (made before stamps), when it is not the Debug build
# there now (its hashes are not the stamp's: an older copy, or a newer build), when the copy was
# changed after it was made, or with `--expect` when it is not of that commit (`--expect` alone:
# the tree's HEAD now; a copy of a tree with changes is no commit's). (Pass 10 ran a copy from
# 00:02 without the fixes of that night, and nothing said so.)
#
# Bundle id: com.brattoo.flimmer.debug.guest, and the invite links' URL scheme flimmer-guest://
# (the Debug build's flimmer-debug:// is replaced: the series' shared rules). The source is the newest Debug build: of
# DerivedData/Build/Products/Debug/Flimmer.app (Tools/check.sh, Xcode with this repository's
# DerivedData) or FLIMMER_GUEST_SOURCE, or --from. Make the copy again after every rebuild.
#
# Start it silently, without restored windows:
#   open -n <path> --args -ApplePersistenceIgnoreState YES -muteAllPlayback YES -ai.noKeychain YES
#   (-ai.noKeychain YES, ALWAYS for a guest or a test start: the copy then never touches the
#    Keychain, not to read, write or delete; sign-ins and keys are kept in memory for that run)
#   (+ -uiTestServer <address> with SPARK_UITEST_EMAIL/SPARK_UITEST_PASSWORD in the
#    environment when the visitor has a server and a test account: the sign-in is then kept in
#    memory only, and updates are off)
# It takes the first free port of 9002, 9201–9219; GET /api/v1/status says its bundle id, its
# pid and its port. Talk to the pid you started, and stop it with that pid.
#
# SIGNING. Ad hoc (no team), never --deep, WITH THE DEBUG BUILD'S ENTITLEMENTS UNTOUCHED:
#   - the entitlements are the Debug build's own, read from it and given to the copy exactly
#     as they are: the sandbox, the network, get-task-allow, the Debug build's Sparkle service
#     names and the `com.apple.security.hardened-process*` keys. Nothing is added, renamed or
#     left out, so the copy is the Debug build in everything but its bundle id and who signed
#     it. (Until 2026-11-16 the hardened-process keys were dropped and the Sparkle names
#     renamed; a live pass started both forms, each with a container of its own, port 9201 and
#     no Keychain question, and this is the one that is most like the Debug build.)
#   - THE SANDBOX MUST BE THERE, and this script checks it three times: in the entitlements it
#     read, in the entitlements of the signed copy (which must be the same as the ones read),
#     and it refuses to go on without `com.apple.security.app-sandbox = true`. A copy without a
#     sandbox would share files, settings and the Keychain with everything;
#   - the app is signed again WITHOUT the hardened runtime, so that it loads the frameworks
#     and the debug dylib the Debug build signed with the team's certificate (library
#     validation would refuse them under an ad hoc main program). The Debug build has the
#     hardened runtime; an ad hoc copy WITH it (`--options runtime`) is untried;
#   - the Debug build has no entitlement that needs a team (no keychain-access-groups, no
#     application-identifier); if one is ever added this script stops and says so rather than
#     make a copy that cannot start;
#   - the embedded local helper, when the Debug build was staged with one
#     (Tools/stage-local-server.sh: Contents/Helpers/node, ffmpeg, ffprobe), keeps its
#     entitlements (app-sandbox + inherit) and is signed ad hoc too, each file on its own:
#     a sandboxed helper that inherits must be signed like its parent's sandbox expects;
#   - Sparkle's own programs keep the signatures they have. The copy never updates and never
#     asks the appcast, whatever key the build has: the app refuses to start the updater in a
#     Debug build and under the guest id (SparkKit `UpdatePolicy`, checked before the key).
#
# KEYCHAIN. An ad hoc copy has no team, so its Keychain items (service
# com.brattoo.flimmer.debug.guest, its own) are tied to this exact copy's signature. A copy
# made again after a rebuild is another program to the Keychain: reading the OLD copy's item
# brings up the system's question for the keychain's password, and the window never comes up.
# So a guest is ALWAYS started with `-ai.noKeychain YES` (Debug builds only; SparkKit
# `KeychainSwitch`): every secret is then kept in memory and the Keychain is never touched.
# With -uiTestServer the sign-in is in memory as well. This script never touches the Keychain.
set -euo pipefail
ROOT=${0:A:h:h}
GUEST_ID="com.brattoo.flimmer.debug.guest"
DEBUG_ID="com.brattoo.flimmer.debug"
SRC="${FLIMMER_GUEST_SOURCE:-$ROOT/DerivedData/Build/Products/Debug/Flimmer.app}"
OUT_DIR="${FLIMMER_GUEST_OUT:-$ROOT/build/guest}"
VERIFY=0; EXPECT=""
while (( $# )); do
  case $1 in
    --from) SRC=${2:?--from needs a path}; shift 2 ;;
    --verify) VERIFY=1; shift ;;
    # --expect alone (or followed by another option): the tree's HEAD.
    --expect) if [[ -n "${2:-}" && "$2" != --* ]]; then EXPECT=$2; shift 2; else EXPECT=HEAD; shift; fi ;;
    -h|--help) sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) print -u2 -- "guest-copy: unknown argument: $1"; exit 64 ;;
  esac
done
[[ -z "$EXPECT" || $VERIFY == 1 ]] || { print -u2 -- "guest-copy: --expect goes with --verify."; exit 64; }
OUT="$OUT_DIR/Flimmer.app"

# --- the pure parts (tested by Tools/test-scripts.sh without a build) -----------------------

# guest_entitlements <plist in> <plist out>: the Debug build's entitlements for the copy,
# UNTOUCHED (the out file is a byte copy). Fails (status 3) on an entitlement that only a team's
# signature can carry, and (status 4) when there is no sandbox in them.
guest_entitlements() {
  local in=$1 out=$2 key
  for key in keychain-access-groups com.apple.application-identifier com.apple.developer.team-identifier \
             com.apple.security.application-groups; do
    if /usr/libexec/PlistBuddy -c "Print :$key" "$in" >/dev/null 2>&1; then
      print -u2 -- "guest-copy: the Debug build has the entitlement $key, which needs a team's signature; an ad hoc copy with it does not start. Decide what the guest should have instead."
      return 3
    fi
  done
  guest_sandboxed "$in" || { print -u2 -- "guest-copy: the entitlements have no app-sandbox: the copy would share files with everything."; return 4; }
  cp "$in" "$out"
}

# guest_url_scheme <Info.plist>: the copy's invite links are the guest's own, flimmer-guest://
# (the series' shared rules: a guest is a sort of its own, and opens only its own sort's links). Every
# scheme of every URL type becomes it; status 0 only when, read back, nothing else is left.
GUEST_URL_SCHEME="flimmer-guest"
guest_url_scheme() {
  local plist=$1 t=0 s
  [[ -s "$plist" ]] || return 2
  while /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:$t" "$plist" >/dev/null 2>&1; do
    s=0
    while /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:$t:CFBundleURLSchemes:$s" "$plist" >/dev/null 2>&1; do
      /usr/libexec/PlistBuddy -c "Set :CFBundleURLTypes:$t:CFBundleURLSchemes:$s $GUEST_URL_SCHEME" "$plist" || return 1
      s=$(( s + 1 ))
    done
    t=$(( t + 1 ))
  done
  guest_url_schemes_are_guest "$plist"
}

# guest_url_schemes_are_guest <Info.plist>: status 0 when the plist has URL schemes and every one is the guest's.
guest_url_schemes_are_guest() {
  local plist=$1 t=0 s found=0 value
  while /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:$t" "$plist" >/dev/null 2>&1; do
    s=0
    while value=$(/usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:$t:CFBundleURLSchemes:$s" "$plist" 2>/dev/null); do
      [[ "$value" == "$GUEST_URL_SCHEME" ]] || return 1
      found=1; s=$(( s + 1 ))
    done
    t=$(( t + 1 ))
  done
  (( found ))
}

# guest_sandboxed <entitlements plist>: status 0 only when app-sandbox is there and true.
guest_sandboxed() {
  [[ -s "$1" ]] || return 1
  [[ "$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.app-sandbox" "$1" 2>/dev/null)" == true ]]
}

# guest_same_entitlements <plist a> <plist b>: status 0 when the two say the same (compared as
# what they hold, not byte by byte: codesign writes them back in its own form).
guest_same_entitlements() {
  local a b
  # (PlistBuddy would make a file that is not there.)
  [[ -s "$1" && -s "$2" ]] || return 2
  a=$(/usr/libexec/PlistBuddy -c Print "$1" 2>/dev/null) || return 2
  b=$(/usr/libexec/PlistBuddy -c Print "$2" 2>/dev/null) || return 2
  [[ -n "$a" && "$a" == "$b" ]]
}

# guest_old_name <out dir> <stamp>: where a copy that is being replaced is moved to.
guest_old_name() { print -- "$1/old-$2.app"; }

# --- the build stamp ----------------------------------------------------------------------

STAMP_PATH="Contents/Resources/guest-build-stamp.txt"

# guest_tree <Debug build>: the app tree it was built in: the folder above its DerivedData when
# that is a git work tree, else this script's (FLIMMER_GUEST_TREE decides when set).
guest_tree() {
  if [[ -n "${FLIMMER_GUEST_TREE:-}" ]]; then print -- "$FLIMMER_GUEST_TREE"; return; fi
  local src=${1:A} tree
  if [[ "$src" == */DerivedData/* ]]; then
    tree=${src%%/DerivedData/*}
    if git -C "$tree" rev-parse --is-inside-work-tree >/dev/null 2>&1; then print -- "$tree"; return; fi
  fi
  print -- "$ROOT"
}

# guest_sha <file>: its SHA-256, or "none" when it is not there.
guest_sha() { [[ -f "$1" ]] && print -- "sha256:$(shasum -a 256 "$1" | cut -d' ' -f1)" || print -- none; }

# guest_dirty <tree>: "yes" when git reports anything but the untracked Vendor link, else "no".
guest_dirty() {
  local changes
  changes=$(git -C "$1" status --porcelain --untracked-files=normal 2>/dev/null | grep -vxE '\?\? Vendor/?' || true)
  [[ -n "$changes" ]] && print -- yes || print -- no
}

# guest_stamp <Debug build> <tree>: the stamp's lines for a copy of that build.
guest_stamp() {
  local src=$1 tree=$2 commit newest f
  commit=$(git -C "$tree" rev-parse HEAD 2>/dev/null) || commit=unknown
  newest=""
  for f in "$src/Contents/MacOS/Flimmer" "$src/Contents/MacOS/Flimmer.debug.dylib"; do
    [[ -f "$f" ]] || continue
    [[ -z "$newest" || "$f" -nt "$newest" ]] && newest=$f
  done
  print -- "commit=$commit"
  print -- "dirty=$(guest_dirty "$tree")"
  print -- "built=$([[ -n "$newest" ]] && stat -f %Sm -t %Y-%m-%dT%H:%M:%S%z "$newest" || print -- unknown)"
  print -- "binary=$(guest_sha "$src/Contents/MacOS/Flimmer")"
  print -- "debugDylib=$(guest_sha "$src/Contents/MacOS/Flimmer.debug.dylib")"
  print -- "source=${src:A}"
  print -- "tree=${tree:A}"
}

# guest_stamp_value <stamp file> <key>
guest_stamp_value() { sed -n "s/^$2=//p" "$1" | head -1; }

# guest_verify <copy> <Debug build> <tree> [<commit>]: status 0 when the copy is that build (and of
# that commit), else a sentence on stderr: 1 nothing to compare, 2 no stamp, 3 not that build
# (or changed since), 4 not that commit.
guest_verify() {
  local copy=$1 src=$2 tree=$3 expect=${4:-} stamp key want have short wanted
  [[ -d "$copy" ]] || { print -u2 -- "guest-copy: there is no guest copy at $copy. Make it with Tools/guest-copy.sh."; return 1; }
  stamp="$copy/$STAMP_PATH"
  [[ -s "$stamp" ]] || { print -u2 -- "guest-copy: the guest copy at $copy has no build stamp, so nothing tells which build it is (it was made before copies were stamped). Make it again with Tools/guest-copy.sh."; return 2; }
  [[ -d "$src" ]] || { print -u2 -- "guest-copy: there is no Debug build at $src to compare the guest copy with."; return 1; }
  for key in binary debugDylib; do
    want=$(guest_stamp_value "$stamp" "$key")
    case $key in binary) have=$(guest_sha "$src/Contents/MacOS/Flimmer") ;; *) have=$(guest_sha "$src/Contents/MacOS/Flimmer.debug.dylib") ;; esac
    if [[ "$want" != "$have" ]]; then
      print -u2 -- "guest-copy: the guest copy is NOT the Debug build in $src: it was made of the build from $(guest_stamp_value "$stamp" built) (commit $(guest_stamp_value "$stamp" commit | cut -c1-7)), and the build there now is another one (its ${key} differs). Make the copy again with Tools/guest-copy.sh."
      return 3
    fi
  done
  # The copy itself: the debug library it holds is the stamp's, and nothing was changed since it was signed.
  if [[ "$(guest_stamp_value "$stamp" debugDylib)" != "$(guest_sha "$copy/Contents/MacOS/Flimmer.debug.dylib")" ]]; then
    print -u2 -- "guest-copy: the guest copy's Flimmer.debug.dylib is not the one its stamp names: the copy was changed after it was made. Make it again with Tools/guest-copy.sh."
    return 3
  fi
  if ! codesign --verify --deep --strict "$copy" >/dev/null 2>&1; then
    print -u2 -- "guest-copy: the guest copy's signature does not verify: it was changed after it was made. Make it again with Tools/guest-copy.sh."
    return 3
  fi
  if [[ -n "$expect" ]]; then
    wanted=$(git -C "$tree" rev-parse --verify --quiet "$expect^{commit}" 2>/dev/null) \
      || { print -u2 -- "guest-copy: $expect is no commit in $tree."; return 4; }
    have=$(guest_stamp_value "$stamp" commit)
    short=${have[1,7]}
    if [[ "$have" != "$wanted" ]]; then
      print -u2 -- "guest-copy: the guest copy is of commit $short, not of $expect ($(print -- $wanted | cut -c1-7)). Build $expect and make the copy again."
      return 4
    fi
    if [[ "$(guest_stamp_value "$stamp" dirty)" != no ]]; then
      print -u2 -- "guest-copy: the guest copy was made while the tree had changes not committed on top of $short, so it is not exactly $expect. Commit or put the changes away, build and make the copy again."
      return 4
    fi
  fi
  return 0
}

# Sourced by the tests for the functions above: stop here.
[[ "${GUEST_COPY_FUNCTIONS_ONLY:-}" == 1 ]] && return 0

# --- --verify ------------------------------------------------------------------------------
if (( VERIFY )); then
  TREE=$(guest_tree "$SRC")
  guest_verify "$OUT" "$SRC" "$TREE" "$EXPECT" || exit $?
  print -u2 -- "guest-copy: the guest copy is the Debug build in $SRC${EXPECT:+, of $EXPECT}:"
  sed 's/^/  /' "$OUT/$STAMP_PATH" >&2
  print -- "$OUT"
  exit 0
fi

# --- the copy ---------------------------------------------------------------------------
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "guest-copy" "$OUT_DIR" "${TMPDIR:-}"
[[ -d "$SRC" ]] || { print -u2 -- "guest-copy: no Debug build at $SRC. Build first (Tools/check.sh --no-server), or give --from <Flimmer.app>."; exit 1; }
SRC_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$SRC/Contents/Info.plist")
[[ "$SRC_ID" == "$DEBUG_ID" ]] || { print -u2 -- "guest-copy: $SRC is $SRC_ID, not a Debug build ($DEBUG_ID). A guest is never made of a release build."; exit 1; }
[[ "$OUT" == */guest/Flimmer.app ]] || { print -u2 -- "guest-copy: refusing to write to $OUT"; exit 1; }
mkdir -p "$OUT_DIR"
# Replaced, not deleted in place: the old copy is moved aside under a name of its own.
if [[ -e "$OUT" ]]; then mv "$OUT" "$(guest_old_name "$OUT_DIR" "$(date +%Y%m%d-%H%M%S)-$$")"; fi
cp -R "$SRC" "$OUT"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $GUEST_ID" "$OUT/Contents/Info.plist"
# With the bundle id, the invite links' scheme: the guest's own (flimmer-guest://).
guest_url_scheme "$OUT/Contents/Info.plist" || { print -u2 -- "guest-copy: the copy's URL scheme could not be made $GUEST_URL_SCHEME."; exit 1; }
# The build stamp, before signing: the signature covers it.
mkdir -p "$OUT/Contents/Resources"
guest_stamp "$SRC" "$(guest_tree "$SRC")" > "$OUT/$STAMP_PATH"

SRC_ENT="$OUT_DIR/debug.entitlements"
ENT="$OUT_DIR/guest.entitlements"
codesign -d --entitlements - --xml "$SRC" 2>/dev/null > "$SRC_ENT"
[[ -s "$SRC_ENT" ]] || { print -u2 -- "guest-copy: could not read the Debug build's entitlements."; exit 1; }
guest_entitlements "$SRC_ENT" "$ENT"

# The embedded helper (only in a Debug build staged with Tools/stage-local-server.sh): each
# program on its own, inside out, with the entitlements it had.
if [[ -d "$OUT/Contents/Helpers" ]]; then
  for tool in "$OUT"/Contents/Helpers/*(N.); do
    tool_ent="$OUT_DIR/helper-${tool:t}.entitlements"
    codesign -d --entitlements - --xml "$tool" 2>/dev/null > "$tool_ent" || true
    if [[ -s "$tool_ent" ]]; then codesign --force --sign - --entitlements "$tool_ent" "$tool" >/dev/null 2>&1
    else codesign --force --sign - "$tool" >/dev/null 2>&1; fi
  done
fi
codesign --force --sign - --entitlements "$ENT" "$OUT" >/dev/null 2>&1 \
  || { print -u2 -- "guest-copy: signing the copy failed."; exit 1; }

# What can be checked without starting it.
codesign --verify --deep --strict "$OUT" 2>/dev/null || { print -u2 -- "guest-copy: the copy's signature does not verify: $(codesign --verify --deep --strict "$OUT" 2>&1 | head -3)"; exit 1; }
# The signed copy's entitlements, read back: the sandbox is there, and they are the Debug build's, untouched.
SIGNED_ENT="$OUT_DIR/signed.entitlements"
codesign -d --entitlements - --xml "$OUT" 2>/dev/null > "$SIGNED_ENT"
guest_sandboxed "$SIGNED_ENT" || { print -u2 -- "guest-copy: the copy is not sandboxed: it would share files with everything. Not usable: $OUT"; exit 1; }
guest_same_entitlements "$SRC_ENT" "$SIGNED_ENT" || { print -u2 -- "guest-copy: the copy's entitlements are not the Debug build's own (compare $SRC_ENT and $SIGNED_ENT). Not usable: $OUT"; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$OUT/Contents/Info.plist")" == "$GUEST_ID" ]] || { print -u2 -- "guest-copy: the copy has the wrong bundle id."; exit 1; }
guest_url_schemes_are_guest "$OUT/Contents/Info.plist" || { print -u2 -- "guest-copy: the copy registers another URL scheme than $GUEST_URL_SCHEME."; exit 1; }
print -u2 -- "guest-copy: build stamp of the copy (Tools/guest-copy.sh --verify checks it):"
sed 's/^/  /' "$OUT/$STAMP_PATH" >&2
print -- "$OUT"
