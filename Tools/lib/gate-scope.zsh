# What the commit gate checks for a plain commit: Tools/commit-checked.sh asks this which groups
# of Tools/check.sh the given paths need. Sourced, not run:
#   source "$ROOT/Tools/lib/gate-scope.zsh"
#   gate_scope <repo> <path>…   # sets GATE_SCOPE ("full", or groups joined by commas) and
#                               # GATE_SCOPE_WHY (one line per path: what it needs and why)
#   gate_scope_ran / gate_scope_skipped   # the steps of check.sh that run / are left out
#
# Why: the owner's decision of 2026-11-30 (the series' shared rules): at every
# commit the gate builds and runs the tests for what changed (the target or package, what
# depends on it directly, and the fast source tests and checks). The whole suite runs when a
# block is merged into main (`--merge`) and before every release, or with `--full`.
#
# The groups (Tools/check.sh --only <groups>; the string catalogs and the force-unwrap ratchet
# run in every targeted check):
#   scripts  the script tests (Tools/test-scripts.sh)
#   swift    the SparkKit build, ALL SparkKit unit tests, the app build, the signed entitlements
# site the series' site build (`node build.mjs --strict --out <a temporary folder>`, Tools/lib/
#            site-build.zsh), when it reads this tree's site/
# Every path decides on its own, and the groups of all paths are joined:
#   Packages/SparkKit/…, App/…, project.yml   swift. The app depends on SparkKit directly, and
#       the source tests that read App/ are SparkKit tests, so both run all of swift. The SparkKit
#       unit tests are never filtered: the run is ~31 s of a ~90 s step whose rest is building
#       the tests, which a filter does not save, and a filter could miss a changed file's test.
#   Tools/…, scripts/…, docs/…               scripts (docs: the brief puts them with the scripts)
#   site/…                                   scripts and site
#   … and a file under Tools/, scripts/, docs/ or site/ whose name a SparkKit test names (the
#       source tests read Tools/i18n-pending.txt, site/agents.md, docs/SECRETS.md and others by
#       name): swift too. The test-scripts.sh self-test fails if a SparkKit test reads one of
#       those folders without naming the file (an interpolated path, or a whole folder).
#   the gate itself and what check.sh's Swift steps run through (GATE_SCOPE_OWN)   full
#   anything else (a root file, Licenses/, UITests/, a path outside the tree, `..`)   full
# A path is fail safe: when in doubt, it is "full".

typeset -g GATE_SCOPE=""
typeset -ga GATE_SCOPE_WHY
# The gate's own files, and the libraries check.sh's Swift steps run through: a change to them
# can change what any step checks, so it runs everything.
typeset -ga GATE_SCOPE_OWN=(
  Tools/check.sh Tools/commit-checked.sh
  Tools/lib/gate-scope.zsh Tools/lib/tree-still.zsh Tools/lib/require-volume.zsh
  Tools/lib/disk-guard.zsh Tools/lib/temp-guard.zsh Tools/lib/entitlements-guard.zsh
  Tools/lib/test-width.zsh Tools/lib/local-env.zsh Tools/lib/site-build.zsh
  Tools/series-folders.env
)

# gate_scope_named <repo> <file>: does a SparkKit test name the file (its last component) on a
# line that is not a comment? A name in a comment reads nothing; a name anywhere else counts,
# also where it reads nothing either (more tests, never fewer).
gate_scope_named() {
  local tests=$1/Packages/SparkKit/Tests name=${2:t}
  [[ -n "$name" && -d "$tests" ]] || return 1
  grep -rhF -- "$name" "$tests" 2>/dev/null | grep -qvE '^[[:space:]]*(//|/\*|\*)'
}

# gate_scope_of <repo> <path>: one line, "<groups or full>\t<why>".
gate_scope_of() {
  local repo=${1:A} p=$2 extra=""
  if [[ "$p" == /* ]]; then
    [[ "${p:A}" == "$repo"/* ]] || { print -r -- "full"$'\t'"outside the tree"; return; }
    p=${${p:A}#$repo/}
  fi
  p=${p#./}
  if [[ -z "$p" || "/$p/" == */../* ]]; then print -r -- "full"$'\t'"a path the gate does not place"; return; fi
  if (( ${GATE_SCOPE_OWN[(Ie)$p]} )); then print -r -- "full"$'\t'"the gate itself, or what its Swift steps run through"; return; fi
  case "$p" in
    Packages/SparkKit/*) print -r -- "swift"$'\t'"SparkKit, and the app that depends on it" ;;
    App/*|project.yml)   print -r -- "swift"$'\t'"the app, and the SparkKit source tests that read it" ;;
    Tools/*|scripts/*|docs/*|site/*)
      gate_scope_named "$repo" "$p" && extra=",swift"
      case "$p" in
        site/*) print -r -- "scripts,site$extra"$'\t'"the site${extra:+, named by a SparkKit test}" ;;
        docs/*) print -r -- "scripts$extra"$'\t'"documentation${extra:+, named by a SparkKit test}" ;;
        *)      print -r -- "scripts$extra"$'\t'"a script${extra:+, named by a SparkKit test}" ;;
      esac ;;
    *) print -r -- "full"$'\t'"not a folder the targeted gate knows" ;;
  esac
}

gate_scope() {
  local repo=$1 p line g
  shift
  local -a groups
  GATE_SCOPE_WHY=()
  GATE_SCOPE=""
  (( $# )) || { GATE_SCOPE=full; GATE_SCOPE_WHY=("(no paths): full"); return 0; }
  for p in "$@"; do
    line=$(gate_scope_of "$repo" "$p")
    GATE_SCOPE_WHY+=("$p: ${line%%$'\t'*} (${line#*$'\t'})")
    for g in ${(s:,:)${line%%$'\t'*}}; do groups+=("$g"); done
  done
  if (( ${groups[(Ie)full]} )); then GATE_SCOPE=full; return 0; fi
  # A fixed order, so that the same paths always give the same scope.
  for g in scripts swift site; do (( ${groups[(Ie)$g]} )) && GATE_SCOPE+=${GATE_SCOPE:+,}$g; done
  return 0
}

# The steps of Tools/check.sh --no-server, by group (the names its summary uses).
gate_scope_steps() {
  case "$1" in
    always)  print -r -- "String catalogs, Force unwraps (ratchet)" ;;
    scripts) print -r -- "Script tests" ;;
    swift)   print -r -- "SparkKit build, SparkKit unit tests, App build (Debug), Signed entitlements (Debug)" ;;
    site)    print -r -- "Site build (when the series' site build reads this tree's site/)" ;;
  esac
}
gate_scope_ran() {
  local g out
  [[ "$GATE_SCOPE" == full ]] && { print -r -- "everything in Tools/check.sh --no-server"; return; }
  out=$(gate_scope_steps always)
  for g in ${(s:,:)GATE_SCOPE}; do out+=", $(gate_scope_steps $g)"; done
  print -r -- "$out"
}
gate_scope_skipped() {
  local g out=""
  [[ "$GATE_SCOPE" == full ]] && { print -r -- "nothing"; return; }
  for g in scripts swift; do
    (( ${${(s:,:)GATE_SCOPE}[(Ie)$g]} )) || out+=${out:+, }$(gate_scope_steps $g)
  done
  print -r -- "${out:-nothing}"
}

# gate_scope_unnamed_reads <repo>: the lines of the SparkKit tests that read a file under Tools/,
# scripts/, docs/ or site/ without naming it (a path into one of them built with an
# interpolation, or the whole folder as a path component or in a list of folders). The rule
# "named by a SparkKit test" cannot see such a read, so Tools/test-scripts.sh requires none.
gate_scope_unnamed_reads() {
  local tests=$1/Packages/SparkKit/Tests
  [[ -d "$tests" ]] || return 0
  grep -rnE '"(Tools|scripts|docs|site)/[^" ]*\\\(|(appendingPathComponent\(|appending\(path:|appending\(component:)[[:space:]]*"(Tools|scripts|docs|site)/?"|in \[[^]]*"(Tools|scripts|docs|site)/?"' "$tests" 2>/dev/null \
    | grep -vE ':[0-9]+:[[:space:]]*(//|/\*|\*)' || true
}
