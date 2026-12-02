# What a released Flimmer must not contain, looked for in its binaries. Sourced by
# Tools/release.sh (after the archive) and by Tools/test-scripts.sh (on sample files).
#
# THE GUARDS: ONE FUNCTION, THE SAME BINARIES. Each guard is a pattern (and for the first, one
# exempt string) given to `forbidden_strings`, which reads EVERYTHING in the app's
# Contents/MacOS and SparkKit (`flimmer_code_binaries`): a Debug build keeps the app's code in
# `Flimmer.debug.dylib` beside the binary named `Flimmer`, and until 2026-11-16 the second and
# third guard read only `Flimmer` and SparkKit, so they would not have seen it there.
#
#   uitest_login_traces_in_app <Flimmer.app>       the UI-test login (below)
#   debug_operation_traces_in_app <Flimmer.app>    the agent API's debug operations
#                                                  (`/api/v1/debug/…`, debug.dropFiles,
#                                                  debug.playback, debug.sibling…): DEBUG-only
#   hidden_switch_traces_in_app <Flimmer.app>      the trial switch of "hidden until tried"
#                                                  (`-enableHidden`, FLIMMER_ENABLE_HIDDEN).
#                                                  The list and its switch were removed on
# 2026-11-17 (the series' provider rules:
#                                                  every built service is shown); the guard
#                                                  stays, so that they cannot come back
#   keychain_switch_traces_in_app <Flimmer.app>    the trial switch that keeps every secret in
#                                                  memory and never touches the keychain
#                                                  (`-ai.noKeychain`, SparkKit `KeychainSwitch`):
#                                                  DEBUG-only; a released app with it would
#                                                  forget every sign-in and key at quit
#
#   model_catalog_switch_traces_in_app <Flimmer.app>   the injected model catalog (`-debugModelCatalog`): DEBUG-only
#   status_gallery_switch_traces_in_app <Flimmer.app>  the status gallery (`-debugStatusGallery YES`, the app's
#                                                  `DebugStatusGallery`): DEBUG-only; a released app with it
#                                                  could be started showing made-up errors instead of its window
#   debug_save_switch_traces_in_app <Flimmer.app>  saving and opening without a panel (`-debugSaveName <name>`,
#                                                  `-debugOpenName <name>`, SparkKit `DebugFileNames`, the app's
#                                                  `DebugFilePanel`, the folder `debug-save`): DEBUG-only; a released
#                                                  app with it would write and read files no panel was shown for
#
# Each prints what it found, one string per line, and returns 0 when there is something
# (which must stop a release), 1 when there is nothing (like grep), 2 when a binary cannot be
# read (which must stop a release too).
#
# THE UI-TEST LOGIN. `UITestLaunch` (App/Sources/Session/AppSession.swift, inside `#if DEBUG`)
# signs the app in with an e-mail address and a password read from the environment when it is
# started with `-uiTestServer <url>`. A released app must not have it: it would sign in as
# whoever the environment names, past the sign-in window.
#
#   uitest_login_traces <binary>…    prints every string in the binaries that belongs to the
#                                    login, one per line; status 0 when there is one, 1 when
#                                    there is none (like grep), 2 when a binary cannot be
#                                    read (which must stop a release too).
#
# What it looks for, in everything in the app's Contents/MacOS AND in SparkKit
# (`flimmer_code_binaries`, `uitest_login_traces_in_app`):
#   SPARK_UITEST_     the environment variables the login reads its e-mail address and password
#                     from (SPARK_UITEST_EMAIL, SPARK_UITEST_PASSWORD). This is the login
#                     itself: nothing else in the app reads them, and each is longer than the
#                     15 bytes Swift keeps inside the code, so `strings` sees it.
#   UITestLaunch      the login's type, as its name appears in a Debug binary's symbols and
#                     type descriptions.
#   uiTestServer      the launch argument's name, anywhere but in the one string below.
#
# THE ONE STRING THAT MUST BE THERE: `-uiTestServer`, exactly and alone. It is
# `UpdatePolicy.uiTestArgument` in SparkKit (Packages/SparkKit/Sources/SparkKit/Support/
# UpdatePolicy.swift), which is in Release builds on purpose: `UpdatePolicy.decide` looks for
# the argument among the launch arguments and, when it is there, turns Sparkle's update check
# OFF for that process (so a test run never checks for, downloads or installs an update).
# AgentSplash does the same to not show the start splash. Both only switch something off;
# neither reads a server address, an e-mail address or a password, and without the `#if DEBUG`
# block nothing does. So a released app started with `-uiTestServer` is an app without
# automatic updates and without the splash for that launch, signed in as nobody.
# The exemption is for the whole string only: the same word inside a longer string (a help
# text, a log line, `-uiTestServer <url>`) is reported.
UITEST_LOGIN_PATTERN='SPARK_UITEST_|UITestLaunch|uiTestServer'
UITEST_LOGIN_EXEMPT='-uiTestServer'
# The agent API's debug operations: their paths and their names in the registry.
DEBUG_OPERATION_PATTERN='/api/v1/debug/|debug\.(dropFiles|sibling|playback)'
# The trial switch of the removed "hidden until tried" list: the variable's name and the
# argument's. Neither is in any build since 2026-11-17; a find means the list came back.
HIDDEN_SWITCH_PATTERN='enableHidden|FLIMMER_ENABLE_HIDDEN'
# The keychain switch: the argument's name (13 characters, so the optimiser may fold it into
# the code) and the log line of the Debug-only block that reads it.
KEYCHAIN_SWITCH_PATTERN='noKeychain|the keychain is not used in this run'
# The injected model catalog (`-debugModelCatalog`, SparkKit `DebugModelCatalog`): the argument's
# name and the log line of the Debug-only code that reads it. A released app with it could be
# started with made-up models and prices.
MODEL_CATALOG_SWITCH_PATTERN='debugModelCatalog|the model catalog is injected in this run'
# The status gallery (`-debugStatusGallery YES`, the app's `DebugStatusGallery`): the argument's
# name and the log line of the Debug-only code that reads it. A released app with it could be
# started showing a page of made-up errors and warnings instead of its window.
STATUS_GALLERY_SWITCH_PATTERN='debugStatusGallery|DebugStatusGallery|the status gallery is shown in this run'
# Saving and opening without a panel (`-debugSaveName`, `-debugOpenName`): the arguments' names, the
# types' names (SparkKit `DebugFileNames`, the app's `DebugFilePanel`), the folder's name and the
# log category of the Debug-only code. A released app with it would save and open files without a panel.
DEBUG_SAVE_SWITCH_PATTERN='debugSaveName|debugOpenName|DebugFileNames|DebugFilePanel|debug-save'

# THE ONE FUNCTION. Every string in the binaries that matches <pattern> (an extended regular
# expression), except lines that are exactly <exempt> (empty: none).
#
#   forbidden_strings <pattern> <exempt> <binary>…
forbidden_strings() {
  local pattern=$1 exempt=$2 file found; shift 2
  for file in "$@"; do
    # A binary that is not there must not read as "nothing found".
    [[ -f "$file" && -r "$file" ]] || { print -u2 -- "release-guard: kan inte läsa $file"; return 2; }
  done
  (( $# )) || { print -u2 -- "release-guard: inga binärer att gå igenom"; return 2; }
  # LC_ALL=C: what `strings` prints is bytes, not text in the user's language; a UTF-8 locale
  # makes grep and sort stumble on them.
  found=$(cat -- "$@" | LC_ALL=C strings -a | LC_ALL=C grep -aE -- "$pattern" || true)
  [[ -n "$exempt" && -n "$found" ]] && found=$(print -r -- "$found" | LC_ALL=C grep -avxF -- "$exempt" || true)
  [[ -n "$found" ]] || return 1
  print -r -- "$found"
}

#   forbidden_strings_in_app <pattern> <exempt> <Flimmer.app>    the same, for an app bundle.
forbidden_strings_in_app() {
  local -a binaries
  binaries=("${(@f)$(flimmer_code_binaries "$3")}")
  # The app binary and SparkKit are always in the list; fewer than two means the list failed.
  (( ${#binaries} >= 2 )) || { print -u2 -- "release-guard: kan inte läsa appens binärer i $3"; return 2; }
  forbidden_strings "$1" "$2" "${binaries[@]}"
}

uitest_login_traces() { forbidden_strings "$UITEST_LOGIN_PATTERN" "$UITEST_LOGIN_EXEMPT" "$@"; }
debug_operation_traces() { forbidden_strings "$DEBUG_OPERATION_PATTERN" "" "$@"; }
hidden_switch_traces() { forbidden_strings "$HIDDEN_SWITCH_PATTERN" "" "$@"; }
keychain_switch_traces() { forbidden_strings "$KEYCHAIN_SWITCH_PATTERN" "" "$@"; }
model_catalog_switch_traces() { forbidden_strings "$MODEL_CATALOG_SWITCH_PATTERN" "" "$@"; }
status_gallery_switch_traces() { forbidden_strings "$STATUS_GALLERY_SWITCH_PATTERN" "" "$@"; }
debug_save_switch_traces() { forbidden_strings "$DEBUG_SAVE_SWITCH_PATTERN" "" "$@"; }

# The binaries that hold Flimmer's own code in an app bundle, one per line: EVERYTHING in
# Contents/MacOS (the app binary; in a Debug build the code is not in it but in
# `Flimmer.debug.dylib` beside it, which a guard that reads only `Flimmer` would never see)
# and SparkKit. The two that must exist are always named, so that a missing one is an error in
# `uitest_login_traces` and not a shorter list.
#
#   flimmer_code_binaries <Flimmer.app>
flimmer_code_binaries() {
  local app=$1 main="$1/Contents/MacOS/Flimmer" file
  print -r -- "$main"
  # `find`, not a glob: no shell option decides what this lists.
  /usr/bin/find "$app/Contents/MacOS" -maxdepth 1 -type f 2>/dev/null | LC_ALL=C sort | while IFS= read -r file; do
    [[ "$file" == "$main" ]] || print -r -- "$file"
  done
  print -r -- "$app/Contents/Frameworks/SparkKit.framework/Versions/A/SparkKit"
}

# The guards, for an app bundle.
uitest_login_traces_in_app() { forbidden_strings_in_app "$UITEST_LOGIN_PATTERN" "$UITEST_LOGIN_EXEMPT" "$1"; }
debug_operation_traces_in_app() { forbidden_strings_in_app "$DEBUG_OPERATION_PATTERN" "" "$1"; }
hidden_switch_traces_in_app() { forbidden_strings_in_app "$HIDDEN_SWITCH_PATTERN" "" "$1"; }
keychain_switch_traces_in_app() { forbidden_strings_in_app "$KEYCHAIN_SWITCH_PATTERN" "" "$1"; }
model_catalog_switch_traces_in_app() { forbidden_strings_in_app "$MODEL_CATALOG_SWITCH_PATTERN" "" "$1"; }
status_gallery_switch_traces_in_app() { forbidden_strings_in_app "$STATUS_GALLERY_SWITCH_PATTERN" "" "$1"; }
debug_save_switch_traces_in_app() { forbidden_strings_in_app "$DEBUG_SAVE_SWITCH_PATTERN" "" "$1"; }

# All of them on one app bundle, as Tools/release.sh runs them. Prints what stops the release to
# stderr (Swedish, with what was found) and returns 1 when any guard found something or could
# not read the binaries; 0 when the app may be released.
#
#   release_guards <Flimmer.app>
release_guards() {
  local app=$1 found rc refused=0 guard what
  for guard what in \
      uitest_login_traces_in_app "UI-testinloggningen" \
      debug_operation_traces_in_app "agent-API:ts debug-operationer" \
      hidden_switch_traces_in_app "provbrytaren för ”dolt tills provat” (-enableHidden)" \
      keychain_switch_traces_in_app "nyckelringsväxeln (-ai.noKeychain)" \
      model_catalog_switch_traces_in_app "den injicerade modellkatalogen (-debugModelCatalog)" \
      status_gallery_switch_traces_in_app "statusgalleriet (-debugStatusGallery)" \
      debug_save_switch_traces_in_app "sparandet utan panel (-debugSaveName, -debugOpenName)"; do
    found=$($guard "$app") && rc=0 || rc=$?
    if (( rc == 0 )); then
      print -u2 -- "Release-bygget innehåller $what (i Contents/MacOS eller SparkKit) – avbryter. Hittat:"
      print -r -- "$found" | LC_ALL=C sort -u | head -20 | sed 's/^/  /' >&2
      refused=1
    elif (( rc != 1 )); then
      print -u2 -- "Kunde inte kontrollera att $what saknas (appens binärer gick inte att läsa) – avbryter."
      refused=1
    fi
  done
  return $refused
}
