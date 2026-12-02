# the series' site build for the gate, into a temporary folder of its own: Tools/check.sh's step
# "Site build" and Tools/commit-checked.sh --docs both run it. Sourced, not run:
#   source "$ROOT/Tools/lib/site-build.zsh"
#   site_build_checked [<site folder>]   # default $SITE_BUILDER (Tools/lib/local-env.zsh)
#
# Why: the series' site/build.mjs wrote into site/dist, one
# folder for every build, and a gate failed when two builds wrote into it at the same time.
# build.mjs now takes `--out DIR` (it empties DIR and builds there). Each call here makes a fresh
# folder (`mktemp -d` in TMPDIR, named site-build.XXXXXX: not flimmer-*, which the temp guard
# counts), runs `node build.mjs --strict --self flimmer --out <folder>/site` in the site folder, and removes
# exactly that folder afterwards, by its exact path: when the build passes, when it fails and when
# the call is stopped (an EXIT trap in the subshell the call runs in). The call's status is the
# build's. Nothing is written in the site folder: its dist/ is never touched.
#
# `--self flimmer`: this is Flimmer's gate, so build.mjs builds Flimmer's site
# from its working tree and every other app's from what that app has committed on main. Another
# app's unfinished site edits can then never fail Flimmer's gate (nor Flimmer's theirs).
site_build_checked() (
  local site=${1:-${SITE_BUILDER:-}}
  [[ -n "$site" ]] || { print -u2 -- "site build: no site folder (SITE_BUILDER is not set)"; exit 78; }
  local base=${${TMPDIR:-/tmp}%/} out=""
  site_build_cleanup() {
    [[ -n "$out" && "$out" == "$base"/site-build.?????? && -d "$out" ]] && rm -rf -- "$out"
    return 0
  }
  trap site_build_cleanup EXIT
  trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
  out=$(mktemp -d "$base/site-build.XXXXXX") || { print -u2 -- "site build: cannot make a folder in $base"; exit 1; }
  print -r -- "site build: $site, into $out/site (removed afterwards)"
  cd "$site" || exit 1
  node build.mjs --strict --self flimmer --out "$out/site"
)
