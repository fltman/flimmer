#!/bin/zsh
# Fetches the Node.js binary that the standalone Flimmer app bundles as its local helper
# (Contents/Helpers/node), from the official macOS arm64 tarball, into the gitignored
# Vendor/node/:
#   Vendor/node/node         the official bin/node, stripped of its symbol table (strip -x),
#                            which invalidates Node.js's own signature: Tools/release.sh and
#                            Tools/stage-local-server.sh sign it with Flimmer's identity anyway
#                            (library validation needs node and the add-ons to share one team)
#   Vendor/node/LICENSE      Node.js's licence file: its own licence and those of everything
#                            built into the binary (V8, libuv, OpenSSL, ICU, zlib, …)
#   Vendor/node/BUILD-INFO   what was fetched from where (first line: the stamp)
#
#   Tools/fetch-node.sh            # does nothing when Vendor/node matches the pins (no network)
#   Tools/fetch-node.sh --force    # fetches, verifies and unpacks again
#   Tools/fetch-node.sh --verify   # fetches and verifies only: Vendor/node is not touched
#   FLIMMER_NO_FETCH=1 Tools/fetch-node.sh …   # refuses every fetch with a clear message
#                                  # (Tools/test-scripts.sh and Tools/release.sh without --fetch set it)
#   FLIMMER_VENDOR_SRC=/big/disk Tools/fetch-node.sh   # where the download goes
#                                  # (default: build/vendor-src in this repository)
#
# What is verified, in this order, before anything from the tarball is unpacked (nothing
# from it is ever run by this script):
#   1. Node.js's own statement of the release: SHASUMS256.txt and its detached signature
#      SHASUMS256.txt.sig are fetched from nodejs.org for the pinned version, and the
#      signature must be a good one made by the release key whose FINGERPRINT is pinned
#      below. That is the key of the releaser who signed this release, one of the release
#      team's keys listed in the Node.js README ("Release keys"). The public key is fetched
#      from the Node.js project's key repository into a temporary keyring that is removed
#      afterwards; the user's own keyring is never touched. Where the key comes from does
#      not matter: a key with another fingerprint cannot make the signature pass.
#   2. The tarball's SHA-256 must be the one the verified SHASUMS256.txt gives for it,
#   3. and the one pinned below (so a release that was re-signed with other contents, or a
#      pin that was changed without the signed file agreeing, both stop here).
#   4. After unpacking, bin/node's SHA-256 against a second pin.
# gpg is required: without it the script says so and stops (it never skips the signature).
# Fails closed: a missing file, a bad signature, another key or a hash that differs all stop
# the script before Vendor/node is touched.
#
# Offline: when Vendor/node is already there and is the pinned binary, nothing is fetched and
# no network is needed. "Is the pinned binary" is: its BUILD-INFO stamp names the pinned
# version and tarball hash, and the binary's Mach-O UUID is the pinned one (stripping and
# signing change the file's hash but not its UUID; Tools/release.sh matches the bundled
# binary to this one the same way). A Homebrew node will not do: it links to libraries
# outside the sandbox.
set -euo pipefail
ROOT="${0:A:h:h}"
source "$ROOT/Tools/lib/disk-guard.zsh"

NODE_VERSION=26.13.1
NODE_ARCH=darwin-arm64
NODE_DIST=https://nodejs.org/dist/v$NODE_VERSION
NODE_URL=$NODE_DIST/node-v$NODE_VERSION-$NODE_ARCH.tar.xz
# The value in SHASUMS256.txt for this file (first pinned 2026-11-15).
NODE_TARBALL_SHA256=af6202f5370a3a5209e85dc543758dfd9f44c8726626a236730cd603a67a8559
# bin/node inside that tarball, before stripping, and its Mach-O UUID.
NODE_BINARY_SHA256=266dec4dce3a6cdcf5cdc38722a00cf5ae6a12cc51068d2a227655bbb75751ec
NODE_BINARY_UUID=B4FFFDA8-C7F4-339E-9F11-BA51A8B47F4B
# The release key that signed v26.13.1's SHASUMS256.txt (signature of 2026-11-11):
# Antoine du Hamel <duhamelantoine1995@gmail.com>, listed under "Release keys" in the
# Node.js README. A release signed by another member of the release team needs that
# member's fingerprint here (read it from the README, not from the signature).
NODE_RELEASE_KEY_FINGERPRINT=5BE8A3F6C8A5C01D106C0AD820B1A390B168D356
NODE_RELEASER="Antoine du Hamel"
NODE_RELEASE_KEY_URL=https://raw.githubusercontent.com/nodejs/release-keys/main/keys/$NODE_RELEASE_KEY_FINGERPRINT.asc

SRC_ROOT="${FLIMMER_VENDOR_SRC:-$ROOT/build/vendor-src}"
DL="$SRC_ROOT/node-v$NODE_VERSION/download"
TARBALL="$DL/node-v$NODE_VERSION-$NODE_ARCH.tar.xz"
OUT="$ROOT/Vendor/node"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "fetch-node" "$SRC_ROOT" "$OUT" "${TMPDIR:-}"
EXPECTED_STAMP="node $NODE_VERSION $NODE_ARCH $NODE_TARBALL_SHA256 strip-x"

FORCE=0; VERIFY_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    --verify) VERIFY_ONLY=1 ;;
    -h|--help) sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Okänd flagga: $arg" >&2; exit 2 ;;
  esac
done

macho_uuid() { otool -l "$1" 2>/dev/null | awk '/LC_UUID/ { found = 1 } found && /uuid/ { print $2; exit }'; }
if (( ! FORCE && ! VERIFY_ONLY )) && [[ -x "$OUT/node" && -f "$OUT/LICENSE" && -f "$OUT/BUILD-INFO" && "$(head -1 "$OUT/BUILD-INFO")" == "$EXPECTED_STAMP" ]]; then
  if [[ "$(macho_uuid "$OUT/node")" == "$NODE_BINARY_UUID" ]]; then
    echo "Node.js $NODE_VERSION finns redan i ${OUT#$ROOT/} och är den pinnade binären (Mach-O-UUID $NODE_BINARY_UUID) – inget att hämta (--force hämtar om, --verify kontrollerar signaturen igen)."
    exit 0
  fi
  echo "${OUT#$ROOT/}/node har stämpeln för Node.js $NODE_VERSION men är inte den pinnade binären (Mach-O-UUID $(macho_uuid "$OUT/node"), väntade $NODE_BINARY_UUID) – hämtar om." >&2
fi

# The signature is never skipped: no gpg, no Node.
command -v gpg >/dev/null 2>&1 || {
  echo "gpg finns inte. Node.js-releasens signatur måste kontrolleras innan något packas upp – installera GnuPG (brew install gnupg) och kör igen. Inget hämtades." >&2
  exit 1
}
# The download and the unpacked binary: about 60 MB + 150 MB, with room to spare.
disk_guard_before "Hämta Node.js" "$SRC_ROOT" 400 || exit 1
# Everything from here on fetches (the tarball unless it is cached, and always the signed
# checksums and the release key): refused outright with FLIMMER_NO_FETCH=1.
source "$ROOT/Tools/lib/fetch-guard.zsh"
fetch_guard "Node.js $NODE_VERSION (nodejs.org: arkivet, SHASUMS256.txt, signaturen och releasenyckeln)" || exit 1

fetch() { fetch_guard "$1" || return 1; curl -fsSL --proto '=https' --tlsv1.2 -o "$2" "$1"; }
sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
sha_ok() { [[ -f "$TARBALL" && "$(sha256 "$TARBALL")" == "$NODE_TARBALL_SHA256" ]]; }
if ! sha_ok; then
  rm -rf "$DL"; mkdir -p "$DL"
  echo "▸ Hämtar $NODE_URL"
  fetch "$NODE_URL" "$TARBALL"
fi
mkdir -p "$DL"
# The signed statement is fetched every time something is to be unpacked: a cached tarball
# is not trusted on its hash alone.
SUMS="$DL/SHASUMS256.txt"
echo "▸ Hämtar $NODE_DIST/SHASUMS256.txt och dess signatur"
rm -f "$SUMS" "$SUMS.sig"
fetch "$NODE_DIST/SHASUMS256.txt" "$SUMS"
fetch "$NODE_DIST/SHASUMS256.txt.sig" "$SUMS.sig"

# 1. The signature, by the pinned key, in a keyring of its own (a short path: gpg's agent
#    socket has a length limit); removed afterwards.
GNUPGHOME=$(mktemp -d /tmp/flimmer-nodegpg.XXXXXX); export GNUPGHOME; chmod 700 "$GNUPGHOME"
trap 'rm -rf "$GNUPGHOME"' EXIT
fetch "$NODE_RELEASE_KEY_URL" "$GNUPGHOME/release-key.asc" \
  || { echo "Kunde inte hämta releasenyckeln $NODE_RELEASE_KEY_FINGERPRINT från $NODE_RELEASE_KEY_URL – avbryter." >&2; exit 1; }
gpg --batch --quiet --no-autostart --import "$GNUPGHOME/release-key.asc" 2>/dev/null || true
STATUS=$(gpg --batch --no-autostart --status-fd 1 --verify "$SUMS.sig" "$SUMS" 2>/dev/null || true)
# VALIDSIG's last field is the primary key's fingerprint: it must be the pinned one.
if ! grep -qE "^\[GNUPG:\] VALIDSIG .* $NODE_RELEASE_KEY_FINGERPRINT\$" <<< "$STATUS" || ! grep -q '^\[GNUPG:\] GOODSIG ' <<< "$STATUS"; then
  echo "GPG-signaturen för SHASUMS256.txt (Node.js $NODE_VERSION) är inte giltig eller inte gjord av $NODE_RELEASE_KEY_FINGERPRINT ($NODE_RELEASER) – avbryter. Inget packades upp." >&2
  print -r -- "${STATUS:-(gpg gav inget svar)}" >&2
  exit 1
fi
GPG_RESULT="good signature on SHASUMS256.txt by $NODE_RELEASE_KEY_FINGERPRINT ($NODE_RELEASER), made $(grep -oE 'VALIDSIG [0-9A-F]+ [0-9-]+' <<< "$STATUS" | cut -d' ' -f3)"
rm -rf "$GNUPGHOME"; trap - EXIT; unset GNUPGHOME
echo "▸ GPG-signaturen stämmer: SHASUMS256.txt är signerad av $NODE_RELEASER ($NODE_RELEASE_KEY_FINGERPRINT)"

# 2. and 3. The tarball against the signed file, and against the pin.
SIGNED_SHA=$(awk -v name="${TARBALL:t}" '$2 == name { print $1 }' "$SUMS")
[[ "$SIGNED_SHA" =~ '^[0-9a-f]{64}$' ]] || { echo "Den signerade SHASUMS256.txt nämner inte ${TARBALL:t} – avbryter." >&2; exit 1; }
GOT_SHA=$(sha256 "$TARBALL")
[[ "$GOT_SHA" == "$SIGNED_SHA" ]] || { echo "SHA-256 för ${TARBALL:t} är $GOT_SHA, den signerade SHASUMS256.txt säger $SIGNED_SHA – avbryter." >&2; exit 1; }
[[ "$GOT_SHA" == "$NODE_TARBALL_SHA256" ]] || { echo "SHA-256 för ${TARBALL:t} är $GOT_SHA (som den signerade filen säger), men skriptets pinnade värde är $NODE_TARBALL_SHA256 – avbryter." >&2; exit 1; }
echo "▸ SHA-256 stämmer med den signerade filen och med det pinnade värdet: $NODE_TARBALL_SHA256"
if (( VERIFY_ONLY )); then
  echo "✔ Node.js $NODE_VERSION: signatur och kontrollsummor stämmer (--verify: ${OUT#$ROOT/} rördes inte)."
  exit 0
fi

STAGE="$SRC_ROOT/node-v$NODE_VERSION/out"
rm -rf "$STAGE"; mkdir -p "$STAGE"
PREFIX="node-v$NODE_VERSION-$NODE_ARCH"
# Only the two files that ship.
tar -xJf "$TARBALL" -C "$STAGE" --strip-components 1 "$PREFIX/bin/node" "$PREFIX/LICENSE"
mv "$STAGE/bin/node" "$STAGE/node"; rmdir "$STAGE/bin"
got=$(shasum -a 256 "$STAGE/node" | cut -d' ' -f1)
[[ "$got" == "$NODE_BINARY_SHA256" ]] || { echo "SHA-256 för bin/node är $got, väntade $NODE_BINARY_SHA256 – avbryter." >&2; exit 1; }
[[ "$(lipo -archs "$STAGE/node")" == arm64 ]] || { echo "bin/node är inte arm64." >&2; exit 1; }
[[ "$(macho_uuid "$STAGE/node")" == "$NODE_BINARY_UUID" ]] || { echo "bin/node har Mach-O-UUID $(macho_uuid "$STAGE/node"), väntade $NODE_BINARY_UUID – avbryter." >&2; exit 1; }
if otool -L "$STAGE/node" | tail -n +2 | awk '{ print $1 }' | grep -vcE '^(/usr/lib/|/System/Library/)' >/dev/null; then
  echo "bin/node länkar till annat än systembibliotek – avbryter." >&2; exit 1
fi
# The symbol table is a third of the file (147 MB → about 104 MB); the notarized probe did the same.
strip -x "$STAGE/node" 2>/dev/null
codesign --force --sign - "$STAGE/node" 2>/dev/null
{
  print -r -- "$EXPECTED_STAMP"
  print -r -- "source: $NODE_URL"
  print -r -- "tarball sha256: $NODE_TARBALL_SHA256"
  print -r -- "gpg: $GPG_RESULT"
  print -r -- "bin/node sha256 (before strip -x): $NODE_BINARY_SHA256"
  print -r -- "fetched: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$STAGE/BUILD-INFO"
disk_guard_after "Hämta Node.js" "$SRC_ROOT" || exit 1
rm -rf "$OUT"; mkdir -p "${OUT:h}"
mv "$STAGE" "$OUT"
echo "✔ ${OUT#$ROOT/}/node (Node.js $NODE_VERSION, $(( $(stat -f %z "$OUT/node") / 1024 / 1024 )) MB), LICENSE"
