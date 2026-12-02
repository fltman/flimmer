#!/bin/zsh
# Builds the ffmpeg and ffprobe that the standalone Flimmer app bundles, from an official
# release tarball, as an LGPL build without any encoder of its own for a patent-encumbered
# format. Output (gitignored, like Vendor/Sparkle):
#   Vendor/ffmpeg/ffmpeg, ffprobe     arm64, static, linked to system libraries only, unsigned
#                                     (Tools/release.sh signs them with sandbox + inherit)
#   Vendor/ffmpeg/BUILD-INFO          what was built from what (first line: the stamp)
#   Vendor/ffmpeg/CONFIGURE           the exact configure line
#   Vendor/ffmpeg/buildconf.txt, encoders.txt, decoders.txt, muxers.txt, demuxers.txt, filters.txt
#   Vendor/ffmpeg/COPYING.LGPLv2.1, LICENSE.md   ffmpeg's licence files
#
#   Tools/build-ffmpeg.sh            # skips the build when the output matches the pins
#   Tools/build-ffmpeg.sh --force    # rebuilds anyway, from the source tarball already downloaded
#   Tools/build-ffmpeg.sh --fetch    # the owner's yes to DOWNLOADING the source tarball and its
#                                    # signature from ffmpeg.org when they are not here already.
#                                    # Without it nothing is fetched: the script stops and says so.
#                                    # (FLIMMER_NO_FETCH=1 refuses every fetch, also with --fetch.)
#   The signature is ALWAYS checked (gpg is required), against the release key kept in this
#   repository, Tools/keys/ffmpeg-devel.asc; the key is never fetched by a build.
#   Tools/build-ffmpeg.sh --check [<folder>]   # checks an existing build (default Vendor/ffmpeg);
#                                    # builds and downloads nothing
#   FLIMMER_VENDOR_SRC=/big/disk Tools/build-ffmpeg.sh   # where the download and build go
#                                    # (default: build/vendor-src in this repository; the
#                                    # free space there and on the home volume is checked
#                                    # before and after, Tools/lib/disk-guard.zsh)
#
# What is verified before anything from the tarball is unpacked or run:
#   1. its SHA-256, pinned below (always);
#   2. the release's detached GPG signature, made by ffmpeg's release key, whose fingerprint
#      is pinned below (ALWAYS: without gpg nothing is unpacked; the key is the file
#      Tools/keys/ffmpeg-devel.asc in this repository, imported into a temporary keyring, the
#      user's own keyring is never touched; no key is fetched).
# The tarball lives in a folder of its own; this script lives in Tools/.
#
# Licence: `--disable-gpl --disable-nonfree --disable-version3` gives LGPL 2.1 or later. No
# external libraries (`--disable-autodetect`; zlib is the system's /usr/lib/libz, needed for
# PNG). H.264 and HEVC are encoded by the system (VideoToolbox), AAC by the system
# (AudioToolbox); ffmpeg's own AAC encoder is disabled by name so it can never be picked.
# The build DOES contain ffmpeg's own software DECODERS for H.264, HEVC, AAC and MP3 (LGPL
# code; see docs/RELEASE.md, "Known legal points"). The lists below are everything in it.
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
source "$ROOT/Tools/lib/disk-guard.zsh"

FFMPEG_VERSION=8.1.3
FFMPEG_URL=https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz
# SHA-256 of ffmpeg-8.1.3.tar.xz as served by ffmpeg.org on 2026-11-15.
FFMPEG_SHA256=7138d28c96d9d3e3af4ee3d8cad72741f8ffb40da90c1112235dea3ecd3178a3
# "FFmpeg release signing key <ffmpeg-devel@ffmpeg.org>", https://ffmpeg.org/ffmpeg-devel.asc
# Where the release key comes from (for the person who puts it in the repository; no build fetches it).
FFMPEG_KEY_URL=https://ffmpeg.org/ffmpeg-devel.asc
FFMPEG_KEY_FINGERPRINT=FCF986EA15E6E293A5644F10B4322F04D67658D8
ARCH=arm64
# The app's deployment target (project.yml, deploymentTarget.macOS).
DEPLOYMENT_TARGET=$(sed -nE 's/^[[:space:]]+macOS:[[:space:]]*"([0-9.]+)".*/\1/p' "$ROOT/project.yml" | head -1)
[[ -n "$DEPLOYMENT_TARGET" ]] || { echo "Hittar inte deploymentTarget.macOS i project.yml." >&2; exit 1; }

# ---- What the build contains (everything else is off) ------------------------------------
# Encoders. System encoders for the patent-encumbered formats; ffmpeg's own only for ProRes
# (prores_ks), PCM, PNG, MJPEG (stills) and raw video.
ENCODERS=(h264_videotoolbox hevc_videotoolbox aac_at prores_ks pcm_s16le pcm_s24le pcm_f32le png mjpeg rawvideo wrapped_avframe)
# Decoders: what people import and what the providers return.
DECODERS=(h264 hevc vp8 vp9 mpeg4 prores mjpeg png webp gif bmp tiff rawvideo wrapped_avframe
  aac aac_latm mp3 mp3float flac vorbis opus alac 'pcm_*' adpcm_ima_wav adpcm_ms adpcm_ima_qt)
# The image_*_pipe demuxers recognise a still by its content, so a JPEG or WebP that was saved
# with the name .png (providers do that) is still read.
DEMUXERS=(mov matroska avi wav w64 mp3 flac aiff ogg aac caf gif image2 image2pipe image_png_pipe image_jpeg_pipe
  image_webp_pipe image_bmp_pipe image_tiff_pipe image_gif_pipe yuv4mpegpipe)
MUXERS=(mov mp4 wav image2 image2pipe null md5 framemd5 yuv4mpegpipe rawvideo pcm_s16le)
# Filters: the render graph (nle-render.ts, render-filters.ts), lip sync's trims, the
# thumbnail, and what the ffmpeg program inserts itself (format conversion, rotation).
FILTERS=(scale pad setsar fps tpad trim setpts format concat color null copy crop transpose hflip vflip rotate
  atrim asetpts afade adelay volume amix acopy aresample apad anull aformat
  testsrc2 sine anullsrc)
PROTOCOLS=(file pipe)
INDEVS=(lavfi)

CONFIGURE=(
  --arch=$ARCH --target-os=darwin --cc=clang --enable-cross-compile
  --extra-cflags="-arch $ARCH -mmacosx-version-min=$DEPLOYMENT_TARGET"
  --extra-ldflags="-arch $ARCH -mmacosx-version-min=$DEPLOYMENT_TARGET"
  --extra-version=flimmer-lgpl
  --disable-gpl --disable-nonfree --disable-version3
  --disable-autodetect --enable-videotoolbox --enable-audiotoolbox --enable-zlib
  --enable-static --disable-shared
  --disable-doc --disable-debug --disable-ffplay --disable-network
  --disable-encoders --disable-decoders --disable-hwaccels --disable-muxers --disable-demuxers
  --disable-filters --disable-protocols --disable-devices
  --disable-encoder=aac
  --enable-encoder=${(j:,:)ENCODERS}
  --enable-decoder=${(j:,:)DECODERS}
  --enable-demuxer=${(j:,:)DEMUXERS}
  --enable-muxer=${(j:,:)MUXERS}
  --enable-filter=${(j:,:)FILTERS}
  --enable-protocol=${(j:,:)PROTOCOLS}
  --enable-indev=${(j:,:)INDEVS}
)
CONFIGURE_HASH=$(print -r -- "${CONFIGURE[@]}" | shasum -a 256 | cut -c1-16)
EXPECTED_STAMP="ffmpeg $FFMPEG_VERSION $FFMPEG_SHA256 $ARCH macOS$DEPLOYMENT_TARGET configure=$CONFIGURE_HASH"

SRC_ROOT="${FLIMMER_VENDOR_SRC:-$ROOT/build/vendor-src}"
OUT="$ROOT/Vendor/ffmpeg"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "build-ffmpeg" "$SRC_ROOT" "$OUT" "${TMPDIR:-}"
# The release key, in the repository (FFMPEG_KEY_FILE is for this script's own test only).
FFMPEG_KEY_FILE=${FFMPEG_KEY_FILE:-$ROOT/Tools/keys/ffmpeg-devel.asc}
source "$ROOT/Tools/lib/fetch-guard.zsh"
MODE=build; FORCE=0; FETCH=0; CHECK_DIR=""
while (( $# )); do
  case "$1" in
    --force) FORCE=1 ;;
    --fetch) FETCH=1 ;;
    --check) MODE=check; if [[ -n "${2:-}" && "$2" != --* ]]; then CHECK_DIR=$2; shift; fi ;;
    -h|--help) sed -n '2,33p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Okänd flagga: $1" >&2; exit 2 ;;
  esac
  shift
done

# ---- --check: is this build what may ship? ------------------------------------------------
# check_build <folder with ffmpeg and ffprobe>: prints what it finds, returns 1 on any fault.
check_build() {
  local dir=$1 bad=0 bin name libs foreign minos
  local ffmpeg="$dir/ffmpeg" ffprobe="$dir/ffprobe"
  for bin in "$ffmpeg" "$ffprobe"; do
    [[ -x "$bin" ]] || { echo "✘ saknas: $bin" >&2; return 1; }
  done
  local buildconf encoders
  buildconf=$("$ffmpeg" -hide_banner -buildconf 2>&1)
  encoders=$("$ffmpeg" -hide_banner -encoders 2>&1 | awk 'seen { print $2 } /^ -+$/ { seen = 1 }')
  local version; version=$("$ffmpeg" -hide_banner -version | head -1)
  echo "  $version"
  local licence; licence=$("$ffmpeg" -hide_banner -L 2>&1 | tr '\n' ' ')
  if [[ "$licence" != *"GNU Lesser General Public License"*"version 2.1 of the License, or (at your option) any later version"* ]]; then
    echo "✘ licensen är inte LGPL 2.1 eller senare (ffmpeg -L)" >&2; bad=1
  fi
  for name in --enable-gpl --enable-nonfree --enable-version3 --enable-libx264 --enable-libx265 --enable-libfdk-aac --enable-libfdk_aac; do
    if grep -qE -- "(^|[[:space:]])${name}([[:space:]]|\$)" <<< "$buildconf"; then echo "✘ buildconf har $name" >&2; bad=1; fi
  done
  # No external library at all: every --enable-lib… is one.
  if grep -qE -- '--enable-lib' <<< "$buildconf"; then echo "✘ buildconf har externa bibliotek: $(grep -oE -- '--enable-lib[a-z0-9_-]+' <<< "$buildconf" | tr '\n' ' ')" >&2; bad=1; fi
  for name in --disable-gpl --disable-nonfree --disable-autodetect; do
    grep -qE -- "(^|[[:space:]])${name}([[:space:]]|\$)" <<< "$buildconf" || { echo "✘ buildconf saknar $name" >&2; bad=1; }
  done
  for name in libx264 libx264rgb libx265 libfdk_aac aac libmp3lame; do
    if grep -qxF "$name" <<< "$encoders"; then echo "✘ kodaren $name finns i bygget" >&2; bad=1; fi
  done
  for name in aac_at h264_videotoolbox hevc_videotoolbox prores_ks; do
    grep -qxF "$name" <<< "$encoders" || { echo "✘ kodaren $name saknas" >&2; bad=1; }
  done
  # The render ends an AAC track on the film's last sample with these two bitstream filters
  # and sets the movie timescale (videoproducer, server/src/lib/render-filters.ts). They are
  # in the build by default; without them the server falls back to a track that can be an
  # AAC frame too long, so their absence is a fault here, not a surprise there.
  local bsfs; bsfs=$("$ffmpeg" -hide_banner -bsfs 2>&1)
  for name in setts noise; do
    grep -qxF "$name" <<< "$bsfs" || { echo "✘ bitströmsfiltret $name saknas" >&2; bad=1; }
  done
  "$ffmpeg" -hide_banner -h bsf=noise 2>&1 | grep -qE '^[[:space:]]*-drop[[:space:]]' || { echo "✘ bitströmsfiltret noise saknar drop" >&2; bad=1; }
  "$ffmpeg" -hide_banner -h muxer=mp4 2>&1 | grep -qE '^[[:space:]]*-movie_timescale[[:space:]]' || { echo "✘ mp4-muxern saknar movie_timescale" >&2; bad=1; }
  # Exactly the encoders this script asks for: a new one must be a decision, not an accident.
  local extra; extra=$(comm -13 <(print -l $ENCODERS | sort) <(sort <<< "$encoders") | tr '\n' ' ')
  [[ -z "${extra// /}" ]] || { echo "✘ kodare utöver listan i build-ffmpeg.sh: $extra" >&2; bad=1; }
  for bin in "$ffmpeg" "$ffprobe"; do
    libs=$(otool -L "$bin" | tail -n +2 | awk '{ print $1 }')
    foreign=$(grep -vE '^(/usr/lib/|/System/Library/)' <<< "$libs" || true)
    [[ -z "$foreign" ]] || { echo "✘ ${bin:t} länkar till annat än systembibliotek:" >&2; print -r -- "$foreign" >&2; bad=1; }
    [[ "$(lipo -archs "$bin")" == "$ARCH" ]] || { echo "✘ ${bin:t} är $(lipo -archs "$bin"), inte $ARCH" >&2; bad=1; }
    minos=$(vtool -show-build "$bin" 2>/dev/null | awk '/minos/ { print $2 }' | head -1)
    [[ "$minos" == "$DEPLOYMENT_TARGET" ]] || { echo "✘ ${bin:t} har minos ${minos:-okänd}, appen $DEPLOYMENT_TARGET" >&2; bad=1; }
    echo "  ${bin:t}: $(lipo -archs "$bin"), minos $minos, $(wc -l <<< "$libs" | tr -d ' ') systembibliotek, $(( $(stat -f %z "$bin") / 1024 / 1024 )) MB"
  done
  if (( bad )); then echo "✘ ffmpeg-bygget i $dir får inte följa med." >&2; return 1; fi
  echo "✔ ffmpeg-bygget i ${dir#$ROOT/}: LGPL, inga externa bibliotek, kodare: $(tr '\n' ' ' <<< "$encoders")"
}

if [[ $MODE == check ]]; then
  check_build "${CHECK_DIR:-$OUT}"
  exit $?
fi

if (( ! FORCE )) && [[ -f "$OUT/BUILD-INFO" && "$(head -1 "$OUT/BUILD-INFO")" == "$EXPECTED_STAMP" ]] \
    && check_build "$OUT" >/dev/null 2>&1; then
  echo "ffmpeg $FFMPEG_VERSION finns redan i ${OUT#$ROOT/} – inget att bygga (--force bygger om)."
  exit 0
fi

# The tarball (11 MB), the unpacked source (about 100 MB) and the build tree (about 400 MB).
disk_guard_before "Bygga ffmpeg" "$SRC_ROOT" 1500 || exit 1

# ---- Download into a folder of its own, verify, and only then unpack ----------------------
BASE="$SRC_ROOT/ffmpeg-$FFMPEG_VERSION"
DL="$BASE/download"; SRC="$BASE/src"; WORK="$BASE/build"
TARBALL="$DL/ffmpeg-$FFMPEG_VERSION.tar.xz"
sha_ok() { [[ -f "$TARBALL" && "$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)" == "$FFMPEG_SHA256" ]]; }
if ! sha_ok; then
  fetch_needs_flag $FETCH "ffmpeg $FFMPEG_VERSION:s källkod ($FFMPEG_URL) och dess signatur; den finns inte i ${DL#$ROOT/}" || exit 1
  rm -rf "$DL"; mkdir -p "$DL"
  echo "▸ Hämtar $FFMPEG_URL"
  curl -fsSL --proto '=https' --tlsv1.2 -o "$TARBALL" "$FFMPEG_URL"
  curl -fsSL --proto '=https' --tlsv1.2 -o "$TARBALL.asc" "$FFMPEG_URL.asc"
fi
sha_ok || { echo "SHA-256 för ${TARBALL:t} är $(shasum -a 256 "$TARBALL" | cut -d' ' -f1), väntade $FFMPEG_SHA256 – avbryter." >&2; exit 1; }
echo "▸ SHA-256 stämmer: $FFMPEG_SHA256"
# The signature is never skipped, and the key it is checked against is a file IN THIS
# REPOSITORY (Tools/keys/ffmpeg-devel.asc), never fetched per build: a key fetched from the
# same site as the tarball says nothing a hash does not. The file's key must be the pinned one.
command -v gpg >/dev/null 2>&1 || {
  echo "gpg finns inte. ffmpeg-källkodens signatur måste kontrolleras innan något packas upp – installera GnuPG (ägarens beslut) och kör igen. Inget packades upp." >&2
  exit 1
}
[[ -f "$FFMPEG_KEY_FILE" ]] || {
  echo "ffmpegs releasenyckel finns inte i repot (${FFMPEG_KEY_FILE#$ROOT/}). Signaturen kontrolleras bara mot den filen, och nyckeln hämtas aldrig per bygge. Lägg dit nyckeln $FFMPEG_KEY_FINGERPRINT (från $FFMPEG_KEY_URL, efter ägarens ja) och spara den i repot. Inget packades upp." >&2
  exit 1
}
[[ -f "$TARBALL.asc" ]] || {
  fetch_needs_flag $FETCH "signaturen $FFMPEG_URL.asc" || exit 1
  curl -fsSL --proto '=https' --tlsv1.2 -o "$TARBALL.asc" "$FFMPEG_URL.asc"
}
# A keyring of its own, in a short path (gpg's agent socket has a length limit); removed afterwards.
GNUPGHOME=$(mktemp -d /tmp/flimmer-ffgpg.XXXXXX); export GNUPGHOME; chmod 700 "$GNUPGHOME"
trap 'rm -rf "$GNUPGHOME"' EXIT
gpg --batch --quiet --no-autostart --import "$FFMPEG_KEY_FILE" 2>/dev/null || true
STATUS=$(gpg --batch --no-autostart --status-fd 1 --verify "$TARBALL.asc" "$TARBALL" 2>/dev/null || true)
# VALIDSIG's last field is the primary key's fingerprint: it must be the pinned one.
if ! grep -qE "^\[GNUPG:\] VALIDSIG .* $FFMPEG_KEY_FINGERPRINT\$" <<< "$STATUS" || ! grep -q '^\[GNUPG:\] GOODSIG ' <<< "$STATUS"; then
  echo "GPG-signaturen för ${TARBALL:t} är inte giltig eller inte gjord av $FFMPEG_KEY_FINGERPRINT (nyckeln i ${FFMPEG_KEY_FILE#$ROOT/}) – avbryter. Inget packades upp." >&2
  print -r -- "${STATUS:-(gpg gav inget svar)}" >&2
  exit 1
fi
GPG_RESULT="good signature by $FFMPEG_KEY_FINGERPRINT ($(grep -oE 'VALIDSIG [0-9A-F]+ [0-9-]+' <<< "$STATUS" | cut -d' ' -f3)), key from ${FFMPEG_KEY_FILE#$ROOT/}"
rm -rf "$GNUPGHOME"; trap - EXIT; unset GNUPGHOME
echo "▸ GPG-signaturen stämmer: ffmpegs releasenyckel $FFMPEG_KEY_FINGERPRINT (${FFMPEG_KEY_FILE#$ROOT/})"

rm -rf "$SRC" "$WORK"; mkdir -p "$SRC" "$WORK"
tar -xJf "$TARBALL" -C "$SRC" --strip-components 1

# ---- Configure and build (out of tree) ------------------------------------------------------
LOG="$WORK/build.log"
echo "▸ Bygger ffmpeg $FFMPEG_VERSION ($ARCH, macOS $DEPLOYMENT_TARGET) – logg: $LOG"
( cd "$WORK" && "$SRC/configure" "${CONFIGURE[@]}" ) > "$LOG" 2>&1 \
  || { tail -20 "$LOG" >&2; echo "configure misslyckades – se $LOG och $WORK/ffbuild/config.log" >&2; exit 1; }
make -C "$WORK" -j"$(sysctl -n hw.ncpu)" ffmpeg ffprobe >> "$LOG" 2>&1 \
  || { grep -E "error:" "$LOG" | tail -20 >&2; echo "ffmpeg-bygget misslyckades – se $LOG" >&2; exit 1; }

STAGE="$WORK/out"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp "$WORK/ffmpeg" "$WORK/ffprobe" "$STAGE/"
strip "$STAGE/ffmpeg" "$STAGE/ffprobe" 2>/dev/null
# Stripping invalidates the linker's ad hoc signature; arm64 runs nothing unsigned.
codesign --force --sign - "$STAGE/ffmpeg" "$STAGE/ffprobe"
cp "$SRC/COPYING.LGPLv2.1" "$SRC/LICENSE.md" "$STAGE/"
{
  print -r -- "$EXPECTED_STAMP"
  print -r -- "source: $FFMPEG_URL"
  print -r -- "sha256: $FFMPEG_SHA256"
  print -r -- "gpg: $GPG_RESULT"
  print -r -- "licence: LGPL version 2.1 or later"
  print -r -- "built: $(date -u +%Y-%m-%dT%H:%M:%SZ) with $(xcodebuild -version | tr '\n' ' ')"
} > "$STAGE/BUILD-INFO"
{ print -rn -- "configure"; printf ' %q' "${CONFIGURE[@]}"; print; } > "$STAGE/CONFIGURE"
"$STAGE/ffmpeg" -hide_banner -buildconf > "$STAGE/buildconf.txt" 2>&1
for list in encoders decoders muxers demuxers filters; do
  "$STAGE/ffmpeg" -hide_banner -$list > "$STAGE/$list.txt" 2>&1
done

# configure ignores a name it does not know. Everything that was asked for must be in the build.
listed() { awk 'seen { print $2 } /^ -+$/ { seen = 1 }' "$STAGE/$1.txt"; }                        # codecs
formats() { sed -nE '1,/^ -+$/d; s/^ .{3} ([^ ]+).*/\1/p' "$STAGE/$1.txt" | tr ',' '\n'; }       # (de)muxers
missing=()
for name in $ENCODERS; do grep -qxF "$name" <(listed encoders) || missing+=("encoder $name"); done
for name in ${DECODERS:#*\**}; do grep -qxF "$name" <(listed decoders) || missing+=("decoder $name"); done
# ffmpeg lists the raw PCM muxer as "s16le", the image pipes as "png_pipe", mov as "mov,mp4,m4a,…".
for name in $MUXERS; do grep -qxF "${name#pcm_}" <(formats muxers) || missing+=("muxer $name"); done
for name in $DEMUXERS $INDEVS; do grep -qxF "${name#image_}" <(formats demuxers) || missing+=("demuxer $name"); done
for name in $FILTERS; do grep -qE "^ [T.][S.]?[C.]? +$name " "$STAGE/filters.txt" || missing+=("filter $name"); done
(( ${#missing} == 0 )) || { echo "Bygget saknar det som begärdes (fel namn i listorna?): ${(j:, :)missing}" >&2; exit 1; }

check_build "$STAGE"
disk_guard_after "Bygga ffmpeg" "$SRC_ROOT" || exit 1
rm -rf "$OUT"; mkdir -p "${OUT:h}"
mv "$STAGE" "$OUT"
echo "✔ ${OUT#$ROOT/}/ffmpeg, ffprobe"
echo "  Källkod och byggträd: $BASE (kan tas bort; tarbollen i $DL räcker för att bygga om)"
