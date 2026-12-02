# The temporary-folder guard: a test run may leave nothing in the user's temporary directory.
# Sourced by Tools/check.sh (around `swift test`) and tested by Tools/test-scripts.sh.
#
#   temp_guard_run <command…>
#
# runs the command with FLIMMER_TEST_ROOT set to a folder of this run's own,
# `flimmer-test-<pid>-XXXXXX` in the temporary directory (SparkKit's tests make everything
# there: Tests/SparkKitTests/TestTemp.swift; the server's tests have the same arrangement in
# scripts/run-tests.mjs). Afterwards it fails (status 1), naming what it found, when
#   1. anything is left in the run's folder: a test did not remove what it made; or
#   2. a `flimmer-*` entry is in the temporary directory that was not there before the run
#      and is still there two seconds later: something outside the run's folder, such as
#      the code under test, left it.
# The run's folder is removed either way. The command's own failure is passed on.
#
# Other runs at the same time. Their folders are `flimmer-test-<other pid>-…` and are never
# counted, and nothing they do can be in this run's folder, so check 1 is exact. Check 2
# looks at the shared directory: an entry that another program makes and removes during the
# run is not counted (it must outlive the run by two seconds), but one that another program
# leaves for good in that time would be. Tests from before this guard did that
# (`flimmer-local-tests-<uuid>`); a checkout that still has them, run at the same moment, is
# one way to a false failure here; a running Flimmer, its helper, or another test run that
# leaves something behind is another. So check 2 only FAILS when nothing else that makes
# `flimmer-*` entries was running at the start or at the end of the run (`temp_guard_others`).
# When something was, the new entries are printed as a warning that names them and what else
# was running, and the run is not failed for it: a guard that sometimes fails for no fault of
# the run would be ignored. Check 1 is unaffected.
#
# TEMP_GUARD_NOTE is set to one line for the summary: the counts before and after.

# The directory Foundation uses (it does not follow TMPDIR), without a trailing slash.
temp_guard_dir() {
  local dir=${FLIMMER_TEMP_GUARD_DIR:-$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)}
  [[ -n "$dir" ]] || dir=${TMPDIR:-/tmp}
  print -r -- "${dir%/}"
}
# The `flimmer-*` entries there, one a line, without the runs' own folders (ours and others').
temp_guard_entries() {
  local dir=$(temp_guard_dir)
  command ls -1 "$dir" 2>/dev/null | grep '^flimmer-' | grep -Ev '^flimmer-test-[0-9]+-' | sort
}
# Other things running that make `flimmer-*` entries in the same directory: another test run
# (SwiftPM's or the server's), the app, its helper. One per line, empty when there is none.
# FLIMMER_TEMP_GUARD_OTHERS overrides it (tests): a text, or "none".
temp_guard_others() {
  if [[ -n "${FLIMMER_TEMP_GUARD_OTHERS:-}" ]]; then
    [[ "$FLIMMER_TEMP_GUARD_OTHERS" == none ]] || print -r -- "$FLIMMER_TEMP_GUARD_OTHERS"
    return 0
  fi
  pgrep -fl 'swiftpm-testing-helper|swift-test|xctest|Flimmer\.app/Contents/(MacOS|Helpers)/|run-tests\.mjs|tsx.* --test' 2>/dev/null \
    | grep -v "^$$ " | cut -c1-110
}
TEMP_GUARD_NOTE=""
temp_guard_run() {
  local dir=$(temp_guard_dir) root rc left before after new still name others
  others=$(temp_guard_others)
  before=$(temp_guard_entries)
  root=$(mktemp -d "$dir/flimmer-test-$$-XXXXXX") || { print -u2 -- "temp guard: cannot make a folder in $dir"; return 1; }
  FLIMMER_TEST_ROOT="$root" "$@"; rc=$?
  left=$(command ls -A "$root" 2>/dev/null)
  # After the command: its own processes are gone, so what is found now is someone else's.
  others+=${others:+$'\n'}$(temp_guard_others)
  others=$(print -r -- "$others" | sed '/^$/d' | sort -u)
  # Only ever this run's own folder, made above.
  [[ -n "$root" && "$root" == "$dir"/flimmer-test-$$-?????? && -d "$root" ]] && rm -rf "$root"
  after=$(temp_guard_entries)
  new=$(comm -13 <(print -r -- "$before") <(print -r -- "$after") | sed '/^$/d')
  still=""
  if [[ -n "$new" ]]; then
    sleep 2
    for name in ${(f)new}; do [[ -e "$dir/$name" ]] && still+="$name"$'\n'; done
  fi
  TEMP_GUARD_NOTE="temporära mappar ($dir): $(print -r -- "$before" | sed '/^$/d' | wc -l | tr -d ' ') flimmer-* före, $(temp_guard_entries | wc -l | tr -d ' ') efter"
  print -- "temp guard: $(print -r -- "$before" | sed '/^$/d' | wc -l | tr -d ' ') flimmer-* entries in $dir before the run, $(temp_guard_entries | wc -l | tr -d ' ') after"
  if [[ -n "$left" ]]; then
    print -- "temp guard: FAIL: left in the run's folder (each test must remove what it makes; Tests/SparkKitTests/TestTemp.swift):"
    print -r -- "$left" | sed 's/^/  /'
    rc=$(( rc ? rc : 1 ))
  fi
  if [[ -e "$root" ]]; then
    print -- "temp guard: FAIL: the run's folder could not be removed: $root"
    rc=$(( rc ? rc : 1 ))
  fi
  if [[ -n "$still" && -z "$others" ]]; then
    print -- "temp guard: FAIL: new in $dir after the run, and not there before it:"
    print -rn -- "$still" | sed 's/^/  /'
    rc=$(( rc ? rc : 1 ))
  elif [[ -n "$still" ]]; then
    print -- "temp guard: WARNING (not a failure): new in $dir after the run, but something else was running that may have made them:"
    print -rn -- "$still" | sed 's/^/  /'
    print -- "temp guard: running at the start or the end of the run:"
    print -r -- "$others" | sed 's/^/  /'
    TEMP_GUARD_NOTE+="; VARNING: nya flimmer-*-mappar medan något annat körde (se utskriften)"
  fi
  return $rc
}
# No test names the temporary directory itself. The two preview suites do (they belong to
# the playback work and each removes its folder with `defer`); TestTemp.swift is the helper.
temp_guard_sources() {
  local root=$1 hits
  hits=$(grep -rnE 'temporaryDirectory\b[^(]|NSTemporaryDirectory' "$root/Packages/SparkKit/Tests" --include='*.swift' \
    | grep -Ev '/(TestTemp|PreviewRealtimeTests|PreviewRenderParityTests)\.swift:')
  [[ -z "$hits" ]] && return 0
  print -- "temp guard: FAIL: tests that name the temporary directory themselves (use TestTemp.root or TestTemp.folder):"
  print -r -- "$hits" | cut -c1-200 | sed 's/^/  /'
  return 1
}
