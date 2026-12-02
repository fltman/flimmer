#!/bin/zsh
# Measures what the timeline preview does in real time: when each clip's first sound comes, how
# far sound and picture are from the playhead while they play, drift, fade lengths and level.
#
# Runs SparkKit's opt-in suite PreviewRealtimeTests (see its header for what is measured and
# how). It takes about a minute, in real time, and plays a 1 kHz tone at -48 dBFS on the default
# output (practically inaudible). Needs no server. The numbers depend on the machine and its
# load, so this is not part of Tools/check.sh; the suite fails when a tolerance is exceeded
# (one frame at 24 fps for onsets and offsets).
#
# It also runs PreviewRealtimeTests.Cuts (PreviewCutTests.swift): cuts from one film to the next with films that have sound and
# no audio clip (the main thread's longest gap at each cut, the picture after it, the film
# prepared before its cut, how many films are loaded, the output kept alive and let go).
#
# And PreviewRealtimeTests.Starts (PreviewStartTests.swift): starts from pause with an audio
# clip under the playhead, 0.1 s and 0.5 s after it (each clip's first sound, the picture in
# step, the main thread's longest gap from the Play command).
#
#   usage: Tools/preview-timing.sh [--taps] [--release] [--cuts|--starts] [output folder]
#
#   --taps         also put a processing tap on every clip and count the samples rendered
#                  (the taps slow the players' start; timing is best read without them)
#   --release      build and run the tests optimized (swift test -c release); the suites that
#                  need the debug read-out are not part of this
#   --cuts         only the cuts (about half a minute)
#   --starts       only the starts from pause (about a minute); alone, its first start is
#                  also the process's first use of the output
#   output folder  where preview-timing.json, preview-cuts-<configuration>.json,
#                  preview-starts-<configuration>.json and the raw
#                  readings go (default build/preview-timing)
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
ROOT=${0:A:h:h}
TAPS=""; CONFIG=(); FILTER='PreviewRealtimeTests'
while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --taps) TAPS=1 ;;
    --release) CONFIG=(-c release -Xswiftc -enable-testing) ;;
    --cuts) FILTER='PreviewRealtimeTests.Cuts' ;;
    --starts) FILTER='PreviewRealtimeTests.Starts' ;;
    *) print -u2 -- "unknown option: $1"; exit 64 ;;
  esac
  shift
done
OUT=${1:-$ROOT/build/preview-timing}
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
require_volume "preview-timing" "$OUT" "$ROOT/Packages/SparkKit/.build" "${TMPDIR:-}"
mkdir -p "$OUT"
OUT=${OUT:A}

cd "$ROOT/Packages/SparkKit"
set +e
FLIMMER_PREVIEW_TIMING=1 FLIMMER_PREVIEW_TIMING_TAP=$TAPS FLIMMER_PREVIEW_TIMING_OUT="$OUT" \
  swift test $CONFIG --filter "$FILTER" 2>&1 | tee "$OUT/swift-test.log" \
  | grep -E 'PREVIEW-TIMING|recorded an issue|Test run|error:'
code=${pipestatus[1]}
set -e
print -- "Rådata: $OUT"
exit $code
