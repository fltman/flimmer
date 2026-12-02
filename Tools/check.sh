#!/bin/zsh
# Runs every automated check for Flimmer and prints a pass/fail summary (non-zero exit on failure).
#
#   usage: Tools/check.sh [--no-server] [--ui] [--keep-accounts] [--only <groups>]
#
#   (always)        the string catalogs (Tools/check-strings.py), SparkKit unit tests (swift build + swift test), app build (xcodegen + xcodebuild);
#                   the tests may leave nothing in the temporary directory (Tools/lib/temp-guard.zsh)
#   --only <groups> the targeted gate (Tools/commit-checked.sh on a plain commit, Tools/lib/gate-scope.zsh):
#                   only these groups, comma separated, with --no-server: scripts (Tools/test-scripts.sh),
#                   swift (SparkKit build, all SparkKit unit tests, app build, signed entitlements), site
# (the series' site build into a temporary folder, when it reads this tree's site/). The
#                   string catalogs and the force-unwrap ratchet always run; the summary names every step left out.
#   (server needed) the four E2E scripts and the free live SparkKit suites, against the TEST server
#                   only (Tools/test-server.sh, started by you in another terminal): the server is
#                   asked who it is first (GET /health: network guard loaded, a test database), and
#                   anything else is refused before a single request is sent
#   --ui            also the XCUITest suite (takes over the screen for a few minutes)
#   --no-server     only what needs no server (used by Tools/release.sh)
#   --keep-accounts accepted and ignored: nothing is cleaned up any more (the test server's
#                   database is its own, in memory, and goes away with the server)
#
#   env: VP               videoproducer checkout (default ../videoproducer, else ~/Projekt/videoproducer)
#        FLIMMER_TEST_WIDTH       at most this many SparkKit unit tests at once (default 8; 0 = no
#                                 limit; Tools/lib/test-width.zsh)
#        FLIMMER_TEST_SERVER_URL  the test server (default http://localhost:3998; SPARK_CHECK_URL is
#                                 the old name and still read). Only an address on this machine.
#
# NOTHING here may reach a paid API. In particular every POST /api/assets/upload starts a paid
# vision analysis, so the live suites that upload assets are left out:
#   LiveServerTests    – uploads a PNG through /api/assets/upload (paid vision analysis)
#   LiveCreativeTests  – same upload (plus palette extraction on it)
#   LiveWorld3DTests   – same upload, then starts an image→3D generation job
# LiveSettingsTests is free as long as SPARK_LIVE_FAL_KEY is unset (with it, the suite uploads
# and runs a paid fal.ai upscale), so it runs here with that variable removed from the environment.
#
# All accounts created by a run are named native-e2e-<run id>-…@spark.test (UI tests:
# native-e2e-ui-<run id>@…). They live in the test server's own database and nowhere else, so
# this script never touches the owner's Postgres (it used to count and delete rows there).
set -uo pipefail
# npm asks the registry about npm@latest on any command (also the server's payload script and
# test runs started from here): never.
export NPM_CONFIG_UPDATE_NOTIFIER=false

# One heavy build or test suite at a time across the three app sessions (the series'
# tools/with-build-lock.sh): this script takes the build lock around itself. A run that is
# already inside the lock (FLIMMER_BUILD_LOCK) does not take it again.
# This Mac's own folders (APPS_TOOLS, FLIMMER_WORK_VOLUME …): Tools/local.env or the environment.
source "${0:A:h}/lib/local-env.zsh"
BUILD_LOCK=${BUILD_LOCK_TOOL:-$APPS_TOOLS/with-build-lock.sh}
if [[ -z "${FLIMMER_BUILD_LOCK:-}" && -x "$BUILD_LOCK" ]]; then
  export FLIMMER_BUILD_LOCK=1
  exec "$BUILD_LOCK" flimmer --wait ${BUILD_LOCK_WAIT:-3600} -- "${0:A}" "$@"
fi
ROOT="${0:A:h:h}"
cd "$ROOT"
source "$ROOT/Tools/lib/disk-guard.zsh"
source "$ROOT/Tools/lib/temp-guard.zsh"
source "$ROOT/Tools/lib/test-width.zsh"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
# The repository (logs, build trees) and TMPDIR may be on the work volume, a USB disk that has
# gone away for a moment: stop with status 74 before anything is written (Tools/lib/require-volume.zsh),
# and again before each step.
require_volume "check.sh" "$ROOT" "${TMPDIR:-}"

NO_SERVER=0; UI=0; KEEP=0; ONLY=""
while (( $# )); do
  case "$1" in
    --no-server) NO_SERVER=1 ;;
    --ui) UI=1 ;;
    --keep-accounts) KEEP=1 ;;
    --only) (( $# >= 2 )) || { echo "--only behöver grupper: scripts, swift, site" >&2; exit 2; }; ONLY=$2; shift ;;
    -h|--help) sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Okänd flagga: $1" >&2; exit 2 ;;
  esac
  shift
done
(( NO_SERVER && UI )) && { echo "--ui behöver servern; kan inte kombineras med --no-server" >&2; exit 2; }
# The targeted gate's groups: known names only, and never with the server's steps (an unknown
# name must not make a check that quietly leaves something out).
typeset -a ONLY_GROUPS
if [[ -n "$ONLY" ]]; then
  ONLY_GROUPS=( ${(s:,:)ONLY} )
  for g in "${ONLY_GROUPS[@]}"; do
    [[ $g == (scripts|swift|site) ]] || { echo "--only: okänd grupp \"$g\" (scripts, swift, site)" >&2; exit 2; }
  done
  (( ${#ONLY_GROUPS} )) || { echo "--only behöver grupper: scripts, swift, site" >&2; exit 2; }
  (( NO_SERVER )) || { echo "--only gäller bara med --no-server (grindens riktade kontroll)" >&2; exit 2; }
fi
# wants <group>: does this run include the group? Every group, without --only.
wants() { [[ -z "$ONLY" ]] || (( ${ONLY_GROUPS[(Ie)$1]} )); }
ONLY_WHY="riktad grind: ingen ändrad sökväg behöver steget (Tools/lib/gate-scope.zsh); hela sviten körs vid --merge och --full"

if [[ -z "${VP:-}" ]]; then
  VP="$ROOT/../videoproducer"
  [[ -d "$VP" ]] || VP="$HOME/Projekt/videoproducer"
fi
export VP
API="${FLIMMER_TEST_SERVER_URL:-${SPARK_CHECK_URL:-http://localhost:3998}}"
API=${API%/}
RUN="chk$(uuidgen | tr 'A-Z' 'a-z' | cut -c1-8)"
LOGS="$ROOT/build/check-logs"
LASTLOG=""
rm -rf "$LOGS"; mkdir -p "$LOGS"

typeset -a SUMMARY
FAILED=0
# step <name> <command…>: runs it with output in a log file, records PASS/FAIL.
step() {
  local name="$1"; shift
  local log="$LOGS/$(( ${#SUMMARY} + 1 ))-${name//[^A-Za-z0-9]/-}.log" start=$SECONDS
  LASTLOG="$log"
  volume_guard_check "$name" "$ROOT" "${TMPDIR:-}" || { print -- "RESULTAT: AVBRUTET före $name: volymen saknas (status 74)"; exit 74; }
  print -n -- "▶ $name … "
  if "$@" > "$log" 2>&1; then
    print -- "ok ($(( SECONDS - start )) s)"
    SUMMARY+=("PASS  $name")
  else
    print -- "FEL ($(( SECONDS - start )) s) – logg: ${log#$ROOT/}"
    grep -E "FAIL|error:|✘|failed|Error" "$log" | tail -15 | cut -c1-300 | sed 's/^/    /'
    SUMMARY+=("FAIL  $name  (${log#$ROOT/})")
    FAILED=1
  fi
}
skip() { print -- "– $1: hoppas över ($2)"; SUMMARY+=("SKIP  $1  ($2)"); }

# The live suites are enabled by SPARK_LIVE_URL; make sure nothing leaks in from the caller.
unset SPARK_LIVE_URL SPARK_LIVE_EMAIL SPARK_LIVE_PASSWORD SPARK_LIVE_FAL_KEY

# ---- 1. No server needed ---------------------------------------------------------------
[[ -n "$ONLY" ]] && print -- "Riktad grind (targeted gate): --only $ONLY"
# The scripts' own behaviour (the disk guard): seconds, nothing built.
if wants scripts; then step "Script tests" Tools/test-scripts.sh; else skip "Script tests" "$ONLY_WHY"; fi
# The string catalogs against the code: both languages, placeholders, no new literal user text
# (docs/DEVELOPMENT.md, "Språk"). Seconds; nothing is built.
step "String catalogs" Tools/check-strings.py
# The force-unwrap ratchet on the real tests is one of the script tests; a targeted run that
# leaves those out runs it on its own (under a second).
[[ -n "$ONLY" ]] && step "Force unwraps (ratchet)" python3 Tools/test-force-unwraps.py
if wants swift; then
# What these steps write is in the repository (Packages/SparkKit/.build, DerivedData/), not
# in the home folder; stop before them when there is no room (Tools/lib/disk-guard.zsh).
disk_guard_before "SparkKit build" "$ROOT/Packages/SparkKit/.build" 2000 || exit 1
disk_guard_before "App build (Debug)" "$ROOT/DerivedData" 4000 || exit 1
# At most FLIMMER_TEST_WIDTH (default 8) Swift Testing tests at once (Tools/lib/test-width.zsh:
# the stall measurement, item 5): a bad value stops the run before anything is built.
test_width_args || exit 64
step "SparkKit build" swift build --package-path Packages/SparkKit
# The tests may leave nothing in the temporary directory (Tools/lib/temp-guard.zsh): the run
# gets a folder of its own, which must be empty afterwards, and no new flimmer-* entry may
# be left beside it.
sparkkit_tests() { temp_guard_sources "$ROOT" && temp_guard_run swift test --package-path Packages/SparkKit "${TEST_WIDTH_ARGS[@]}"; }
step "SparkKit unit tests" sparkkit_tests
print -- "    $TEST_WIDTH_NOTE"
[[ -n "$TEMP_GUARD_NOTE" ]] && print -- "    $TEMP_GUARD_NOTE"
xcode_action=build; (( UI )) && xcode_action=build-for-testing
# The compiler sometimes dies under load without saying why: xcodebuild then reports
# "the following command failed with exit code 0 but produced no further output" for a file that
# has no error. That is not a fault in the code, so the build is run ONCE more in that case and
# only in that case, and the summary says so. A real compile error is never retried.
APP_BUILD_NOTE=""
app_build() {
  local log rc
  mkdir -p "$ROOT/build"; log="$ROOT/build/appbuild.$$.log"
  xcodegen generate || return 1
  xcodebuild "$xcode_action" -project Spark.xcodeproj -scheme Flimmer \
    -destination 'platform=macOS' -derivedDataPath DerivedData -quiet 2>&1 | tee "$log"; rc=${pipestatus[1]}
  if (( rc != 0 )) && grep -q "failed with exit code 0 but produced no further output" "$log" \
     && ! grep -qE "^[^ ].*: error: " "$log"; then
    print -- "    kompilatorn avbröts utan felmeddelande (belastning); bygger en gång till"
    APP_BUILD_NOTE="appbygget kördes två gånger: kompilatorn avbröts utan felmeddelande första gången"
    xcodebuild "$xcode_action" -project Spark.xcodeproj -scheme Flimmer \
      -destination 'platform=macOS' -derivedDataPath DerivedData -quiet; rc=$?
  fi
  rm -f "$log"
  return $rc
}
step "App build (Debug)" app_build
[[ -n "$APP_BUILD_NOTE" ]] && print -- "    $APP_BUILD_NOTE"
disk_guard_after "App build (Debug)" "$ROOT/DerivedData" || exit 1

# The signed app's entitlements are the decided ones: read from the app that was just built,
# not from the source files (Tools/lib/entitlements-guard.zsh).
signed_entitlements() {
  source "$ROOT/Tools/lib/entitlements-guard.zsh"
  local app="$ROOT/DerivedData/Build/Products/Debug/Flimmer.app"
  [[ -d "$app" ]] || { print -- "    ingen byggd app att läsa: $app"; return 1; }
  entitlements_decide "$(entitlement_keys_of "$app")" "$(expected_app_entitlements debug)" | sed 's/^/    /'
  return ${pipestatus[1]}
}
step "Signed entitlements (Debug)" signed_entitlements
else
  for name in "SparkKit build" "SparkKit unit tests" "App build (Debug)" "Signed entitlements (Debug)"; do skip "$name" "$ONLY_WHY"; done
fi

# the series' site build (as `commit-checked.sh --docs`), only in a targeted run with site/ changed.
# It reads the folder the series' sources.json names for Flimmer: from another worktree it would
# build main's site, not this change, so it is left out there and says so. It builds into a fresh
# temporary folder that is removed afterwards, never into the series' site/dist, where two builds
# at once collided (Tools/lib/site-build.zsh).
source "$ROOT/Tools/lib/site-build.zsh"
if [[ -n "$ONLY" ]] && wants site; then
  SITE_DIR=$SITE_BUILDER
  SITE_SRC=$(python3 -c 'import json,sys; print(next((a.get("src","") for a in json.load(open(sys.argv[1])).get("apps",[]) if a.get("slug")=="flimmer"), ""))' "$SITE_DIR/sources.json" 2>/dev/null)
  if [[ -n "$SITE_SRC" && -d "$SITE_SRC" && "${SITE_SRC:A}" == "${ROOT:A}/site" ]]; then
    step "Site build" site_build_checked "$SITE_DIR"
  else
    skip "Site build" "seriens sajtbygge (SITE_BUILDER: ${SITE_DIR:-inte satt}) läser ${SITE_SRC:-(okänd mapp)}, inte $ROOT/site: det byggs från den utcheckningen"
  fi
fi

# ---- 2. Against the running server -----------------------------------------------------
server_up() { curl -s -o /dev/null -m 5 "$API/api/auth/me"; }
# The dev server restarts briefly when its sources change: wait a little before giving up.
wait_for_server() { local i; for i in {1..15}; do server_up && return 0; sleep 2; done; return 1; }
register() {  # register <email> <name> (password on stdin as JSON is built here; nothing is echoed)
  curl -s -o /dev/null -w '%{http_code}' -m 15 -H 'Content-Type: application/json' --data @- "$API/api/auth/register" <<EOF
{"email":"$1","password":"$LIVE_PASSWORD","name":"$2"}
EOF
}

SERVER_STEPS=0
if (( NO_SERVER )); then
  skip "E2E-skript och live-sviter" "--no-server"
elif ! wait_for_server; then
  print -- "✘ Testservern svarar inte på $API (starta den med Tools/test-server.sh, eller kör med --no-server)"
  SUMMARY+=("FAIL  Testservern svarar inte på $API")
  FAILED=1
elif ! TEST_SERVER_SAYS=$(node "$ROOT/Tools/lib/test-server.mjs" --check "$API" 2>&1); then
  # Not the test server (the owner's own server, a trial server, another machine): nothing is sent.
  print -- "✘ $TEST_SERVER_SAYS"
  SUMMARY+=("FAIL  Servern på $API är inte testservern: inget skickades")
  FAILED=1
else
  SERVER_STEPS=1
  print -- "  $TEST_SERVER_SAYS ($API)"
  export E2E_NS="$RUN-" FLIMMER_TEST_SERVER_URL="$API"
  for script in bridge screenplay security snapshot; do
    wait_for_server
    step "E2E $script" node "Tools/$script-e2e.mjs"
  done

  # Live SparkKit suites (free endpoints only, see the header).
  LIVE_PASSWORD="native-e2e-$(uuidgen)"
  LIVE_EMAIL="native-e2e-$RUN-live@spark.test"
  live_ready=1
  [[ "$(register "$LIVE_EMAIL" "Check live")" == 2* ]] || live_ready=0
  # LiveSettingsTests invites this fixed account: registered here, or already there (409) from
  # an earlier run against the same test server.
  SAM="native-e2e-sam@spark.test"
  sam_code=$(LIVE_PASSWORD=native-e2e-password register "$SAM" "Sam")
  [[ "$sam_code" == 2* || "$sam_code" == 409 ]] || live_ready=0
  LIVE_SUITES='Live(Collaboration|Timeline|Production|ShareAnalytics|ProductionTools|ScreenplayTools|AudioTools|Settings|ModelUpload)Tests'
  live_tests() {
    (( live_ready )) || { echo "could not register the live test accounts"; return 1; }
    local out rc
    out=$(SPARK_LIVE_URL="$API" SPARK_LIVE_EMAIL="$LIVE_EMAIL" SPARK_LIVE_PASSWORD="$LIVE_PASSWORD" \
      temp_guard_run swift test --package-path Packages/SparkKit --skip-build --filter "$LIVE_SUITES" 2>&1); rc=$?
    print -r -- "$out"
    # A filter that matches nothing also exits 0: require that the suites really ran.
    (( rc == 0 )) && print -r -- "$out" | grep -cE "Test run with [1-9][0-9]* tests in 9 suites passed" >/dev/null
  }
  wait_for_server
  step "SparkKit live suites (free)" live_tests

  if (( UI )); then
    ui_tests() {
      # TEST_RUNNER_-prefixed variables reach the test runner without the prefix.
      TEST_RUNNER_SPARK_UITEST_URL="$API" TEST_RUNNER_SPARK_UITEST_RUN="$RUN" \
        xcodebuild test-without-building -project Spark.xcodeproj -scheme Flimmer -destination 'platform=macOS' \
        -derivedDataPath DerivedData -only-testing:SparkUITests
    }
    wait_for_server
    step "UI tests" ui_tests
    # Skipped tests (server went away, automation not permitted) must not look like a pass.
    if ! grep -qE "Test Case .* passed" "$LASTLOG" || grep -qE "Test Case .* skipped" "$LASTLOG"; then
      SUMMARY+=("FAIL  UI tests: inga tester kördes eller några hoppades över (${LASTLOG#$ROOT/})"); FAILED=1
    fi
  else
    skip "UI tests" "kör med --ui"
  fi
fi

# ---- 3. No cleanup --------------------------------------------------------------------
# The accounts and projects of a run are in the test server's own database (in memory by
# default: gone when the server stops) and its own uploads folder (build/test-server/uploads,
# emptied at its next start). Tools/cleanup-test-users.sh works on the owner's Postgres and is
# never run from here.
(( SERVER_STEPS )) && skip "Städning av testkonton" "testserverns databas och uppladdningar är dess egna och försvinner med den"

print -- "\n──────── Sammanfattning ────────"
print -l -- "${SUMMARY[@]}"
if (( FAILED )); then print -- "\nRESULTAT: FEL"; exit 1; fi
print -- "\nRESULTAT: OK"
