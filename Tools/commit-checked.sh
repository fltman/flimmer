#!/bin/zsh
# Commits only what has just passed the checks: the check and the commit are one command, and
# a failing check means no commit. Use it for every change to code, tests or scripts.
#
#   Tools/commit-checked.sh <message file> <path>…          # this repo: the targeted gate (below)
#   Tools/commit-checked.sh --full <message file> <path>…   # this repo: all of Tools/check.sh --no-server
#   Tools/commit-checked.sh --server <message file> <path>… # the server repo: tsc + npm run test:bare
#   Tools/commit-checked.sh --docs <message file> <path>…   # only .md files and site/: the site build
#                                                            # (into a temporary folder, Tools/lib/site-build.zsh)
#   Tools/commit-checked.sh --merge <branch>                # merge it into the current branch, checked
#   Tools/commit-checked.sh --server --merge <branch>       # the same in the server repo
#
# The targeted gate (the owner's decision of 2026-11-30, the series' shared rules): a plain commit in this repo runs
# the build and the tests for what the given paths change, chosen by Tools/lib/gate-scope.zsh
# and run as Tools/check.sh --no-server --only <groups>: a SparkKit or app path runs the SparkKit
# build, all SparkKit unit tests, the app build and the signed entitlements; a path under Tools/,
# scripts/, docs/ or site/ the script tests (and the site build for site/, and the Swift steps
# too when a SparkKit test names the file); the string catalogs and the force-unwrap ratchet
# always. Any other path, or the gate's own files, runs everything (fail safe). `--merge` and
# `--full` always run all of check.sh --no-server: the whole suite runs when a block is merged
# into main, and before every release (Tools/release.sh runs check.sh itself). The gate prints
# which mode ran, what ran and what was left out, before the check and with the commit.
#
# `--merge` merges without committing, runs the check on the merged tree, and commits the merge
# only when it passed. When the check fails, or the merge has conflicts, the merge is left in
# progress and uncommitted: fix it and run the same command again (it continues the merge in
# progress), or give it up with `git merge --abort`.
#
# The paths are added and committed explicitly (never `git add -A`). The message comes from a
# file so that it can have several lines. `--docs` refuses any path that is not documentation.
#
# The tree must stand still during the check (Tools/lib/tree-still.zsh): the app and `--server`
# runs, with or without `--merge`, record the tree when the check starts (after the merge has
# been started) and refuse to commit, with status 1 and the files named, when a file in it was
# written, or the tree's state changed, while the check ran. `--docs` builds the site of another
# repository and is not covered.
# The server repo is ../videoproducer next to this one, else ~/Projekt/videoproducer, or $VP.
set -euo pipefail
# npm asks the registry about npm@latest (at most once a week) on any command: never from here.
export NPM_CONFIG_UPDATE_NOTIFIER=false

# One heavy build or test suite at a time across the three app sessions (the series'
# tools/with-build-lock.sh): this script takes the build lock around itself. A run that is
# already inside the lock (FLIMMER_BUILD_LOCK) does not take it again.
# This Mac's own folders (APPS_TOOLS, FLIMMER_WORK_VOLUME …): Tools/local.env or the environment.
source "${0:A:h}/lib/local-env.zsh"
BUILD_LOCK=${BUILD_LOCK_TOOL:-$APPS_TOOLS/with-build-lock.sh}
if [[ -z "${FLIMMER_BUILD_LOCK:-}" && -x "$BUILD_LOCK" && "${1:-}" != --docs ]]; then
  export FLIMMER_BUILD_LOCK=1
  exec "$BUILD_LOCK" flimmer --wait ${BUILD_LOCK_WAIT:-3600} -- "${0:A}" "$@"
fi
ROOT=${0:A:h:h}
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
source "$ROOT/Tools/lib/tree-still.zsh" || exit 1
source "$ROOT/Tools/lib/gate-scope.zsh" || exit 1
source "$ROOT/Tools/lib/site-build.zsh" || exit 1
trap tree_still_cleanup EXIT
# The tree (and so .git) and TMPDIR may be on the work volume, a USB disk that has gone away for
# a moment: stop with status 74 before the check, and again before `git add` (no half commit).
require_volume "commit-checked" "$ROOT" "${FLIMMER_COMMIT_REPO:-}" "${TMPDIR:-}"
mode=app; merge=""; given=(); full=0
case "${1:-}" in --server) mode=server; shift ;; --docs) mode=docs; shift ;; --full) full=1; shift ;; esac
[[ "${1:-}" == --full ]] && { print -u2 -- "usage: --full is only for a plain commit in this repo: $0 --full <message file> <path>…"; exit 64; }
(( full )) && [[ "${1:-}" == (--merge|--server|--docs) ]] && { print -u2 -- "usage: --full is only for a plain commit in this repo ($1 has its own check; --merge always runs everything)"; exit 64; }
if [[ "${1:-}" == --merge ]]; then
  [[ $mode != docs && -n "${2:-}" && $# == 2 ]] || { print -u2 -- "usage: $0 [--server] --merge <branch>"; exit 64; }
  merge=$2
else
  (( $# >= 2 )) || { print -u2 -- "usage: $0 [--server|--docs|--full] <message file> <path>…   |   $0 [--server] --merge <branch>"; exit 64; }
  msg=${1:A}; shift
  [[ -s "$msg" ]] || { print -u2 -- "commit-checked: the message file is missing or empty: $msg"; exit 64; }
  given=("$@")
fi

# FLIMMER_COMMIT_CHECK (another check command) and FLIMMER_COMMIT_REPO (another repository) are
# for this script's own tests only (Tools/test-scripts.sh). The injected check is obeyed only in
# a sample repository the tests made (a file flimmer-sample-repo in its git folder) that is not
# this tree's own repository or one of its worktrees, so it can never skip the real check here.
injected_check_allowed() {
  local repo=$1 common own
  common=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  own=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || own=""
  [[ "${common:A}" != "${own:A}" && -f "$common/flimmer-sample-repo" ]]
}
refuse_injected() {
  print -u2 -- "commit-checked: FLIMMER_COMMIT_CHECK is for Tools/test-scripts.sh's sample repositories only; $1 is not one, and here the real check always runs. Nothing checked, nothing committed."
  exit 64
}

# Starts the merge (or continues one already in progress for the same branch), without committing.
start_merge() {
  local repo=$1 head
  cd "$repo"
  if [[ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]]; then
    head=$(git rev-parse MERGE_HEAD)
    [[ "$head" == "$(git rev-parse "$merge^{commit}")" ]] \
      || { print -u2 -- "commit-checked: another merge is in progress in $repo; finish or abort it first."; exit 1; }
    print -- "▸ commit-checked: continuing the merge of $merge in progress"
  else
    [[ -z "$(git status --porcelain --untracked-files=no)" ]] \
      || { print -u2 -- "commit-checked: $repo has uncommitted changes; commit or stash them before merging."; exit 1; }
    git merge-base --is-ancestor "$merge" HEAD && { print -- "✔ $merge is already merged."; exit 0; }
    git merge --no-ff --no-commit "$merge" >/dev/null 2>&1 || true
  fi
  [[ -z "$(git diff --name-only --diff-filter=U)" ]] \
    || { print -u2 -- "commit-checked: the merge of $merge has conflicts; resolve them, 'git add' the files, and run this again:"; git diff --name-only --diff-filter=U >&2; exit 1; }
}

if [[ $mode == server ]]; then
  repo=${VP:-$ROOT/../videoproducer}; [[ -d "$repo/server" ]] || repo="$HOME/Projekt/videoproducer"
  repo=${repo:A}
  [[ -z "${FLIMMER_COMMIT_CHECK:-}" ]] || injected_check_allowed "$repo" || refuse_injected "$repo"
  [[ -n "$merge" ]] && start_merge "$repo"
  # This script's own log from an earlier run that failed: gone before the tree is recorded (the
  # run writes it again, and removes it again when the checks pass).
  rm -f -- "$repo/server/.test-bare.log"
  tree_still_begin "$repo" "${given[@]}" || exit 1
  if [[ -n "${FLIMMER_COMMIT_CHECK:-}" ]]; then
    print -- "▸ commit-checked: $repo (the tests' injected check, a sample repository)"
    (cd "$repo" && zsh -c "$FLIMMER_COMMIT_CHECK") \
      || { print -u2 -- "commit-checked: the server checks FAILED; nothing committed."; exit 1; }
  else
    print -- "▸ commit-checked: $repo (tsc, npm run test:bare)"
    # The checkout's own TypeScript, never `npx tsc`: without TypeScript installed npx fetches the
    # package "tsc" from the registry (not TypeScript) without asking.
    [[ -x "$repo/server/node_modules/.bin/tsc" ]] \
      || { print -u2 -- "commit-checked: $repo/server/node_modules/.bin/tsc is missing: the server's packages are not installed in this checkout. Nothing is fetched from here (link or install node_modules first; installing is the owner's decision). Nothing committed."; exit 1; }
    # FLIMMER_SERVER_TEST_CONCURRENCY=N runs at most N test files at once (`node --test
    # --test-concurrency`, passed on by scripts/run-tests.mjs): the whole suite in parallel starts
    # several real helpers at a time and has pushed swap past the build guard's limit on a busy Mac.
    local_bare=()
    if [[ -n "${FLIMMER_SERVER_TEST_CONCURRENCY:-}" ]]; then
      [[ "$FLIMMER_SERVER_TEST_CONCURRENCY" == <1-64> ]] \
        || { print -u2 -- "commit-checked: FLIMMER_SERVER_TEST_CONCURRENCY must be a number from 1 to 64."; exit 64; }
      local_bare=(-- "--test-concurrency=$FLIMMER_SERVER_TEST_CONCURRENCY")
      print -- "▸ commit-checked: at most $FLIMMER_SERVER_TEST_CONCURRENCY server test files at once"
    fi
    (cd "$repo/server" && ./node_modules/.bin/tsc --noEmit && npm run test:bare "${local_bare[@]}" > "$repo/server/.test-bare.log" 2>&1) \
      || { print -u2 -- "commit-checked: the server checks FAILED; nothing committed. See server/.test-bare.log"; tail -15 "$repo/server/.test-bare.log" >&2 2>/dev/null; exit 1; }
    rm -f "$repo/server/.test-bare.log"
  fi
else
  repo=$ROOT
  if [[ $mode == docs ]]; then
    for p in "$@"; do
      [[ "$p" == *.md || "$p" == site/* ]] || { print -u2 -- "commit-checked --docs: not documentation: $p (use the full check)"; exit 64; }
    done
    print -- "▸ commit-checked: documentation only (site build --strict)"
    # Into a fresh temporary folder, removed afterwards (Tools/lib/site-build.zsh), never site/dist.
    [[ -n "${SITE_BUILDER:-}" ]] || { print -u2 -- "commit-checked --docs: SITE_BUILDER is not set (Tools/local.env or the environment): no site build, nothing committed."; exit 78; }
    site_build_checked "$SITE_BUILDER" || { print -u2 -- "commit-checked: the site build FAILED; nothing committed."; exit 1; }
  else
    # The tests' seam (see injected_check_allowed): both or neither. Another repository without
    # the injected check would commit there what was checked here.
    repo=${FLIMMER_COMMIT_REPO:-$ROOT}
    [[ -n "${FLIMMER_COMMIT_REPO:-}" && -z "${FLIMMER_COMMIT_CHECK:-}" ]] \
      && { print -u2 -- "commit-checked: FLIMMER_COMMIT_REPO is only for the tests, with FLIMMER_COMMIT_CHECK; nothing committed."; exit 64; }
    [[ -z "${FLIMMER_COMMIT_CHECK:-}" ]] || injected_check_allowed "$repo" || refuse_injected "$repo"
    [[ -n "$merge" ]] && start_merge "$repo"
    tree_still_begin "$repo" "${given[@]}" || exit 1
    # What the check covers: everything at --merge and --full, else what the paths need.
    if [[ -n "$merge" ]]; then GATE_SCOPE=full; GATE_SCOPE_WHY=("--merge: the whole suite"); gate_mode="full gate (--merge)"
    elif (( full )); then GATE_SCOPE=full; GATE_SCOPE_WHY=("--full: the whole suite"); gate_mode="full gate (--full)"
    else
      gate_scope "$repo" "${given[@]}"
      if [[ "$GATE_SCOPE" == full ]]; then gate_mode="full gate (a path needs everything)"; else gate_mode="targeted gate"; fi
    fi
    check_args=(--no-server); [[ "$GATE_SCOPE" == full ]] || check_args+=(--only "$GATE_SCOPE")
    print -- "▸ commit-checked: $repo, $gate_mode: Tools/check.sh ${check_args[*]}"
    print -rl -- "    "${^GATE_SCOPE_WHY}
    print -r -- "    runs: $(gate_scope_ran)"
    print -r -- "    left out: $(gate_scope_skipped)"
    # The injected check (a sample repository only) is told the scope it would have been given.
    if [[ -n "${FLIMMER_COMMIT_CHECK:-}" ]]; then (cd "$repo" && FLIMMER_GATE_SCOPE="$GATE_SCOPE" zsh -c "$FLIMMER_COMMIT_CHECK"); else "$ROOT/Tools/check.sh" "${check_args[@]}"; fi \
      || { print -u2 -- "commit-checked: check.sh FAILED ($gate_mode); nothing committed. Logs: build/check-logs/"; exit 1; }
  fi
fi
require_volume "commit-checked (före git commit)" "$repo"
# The tree that passed is the tree that is saved: nothing in it was written while the check ran.
if [[ $mode != docs ]] && ! tree_still_end; then
  [[ -n "$merge" ]] && print -u2 -- "The merge of $merge is left in progress, uncommitted."
  exit 1
fi
cd "$repo"
if [[ -n "$merge" ]]; then
  git commit -q --no-edit
else
  git add -- "$@"
  git commit -q -F "$msg" -- "$@"
fi
print -- "✔ committed: $(git log --oneline -1)"
[[ $mode == app ]] && print -r -- "  $gate_mode; ran: $(gate_scope_ran); left out: $(gate_scope_skipped)"
exit 0
