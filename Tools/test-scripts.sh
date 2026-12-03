#!/bin/zsh
# Tests of the scripts' own behaviour (not of the app): the free-space guard in
# Tools/lib/disk-guard.zsh, the wording check of Tools/third-party-notices.mjs, the
# temporary-folder guard in Tools/lib/temp-guard.zsh, the release guard's matching in
# Tools/lib/release-guard.zsh, the guest copy's pure parts and its build stamp (Tools/guest-copy.sh) and the guard
# against `path` as a variable in zsh scripts (Tools/lib/zsh-path-guard.zsh) and the string catalogs'
# check (Tools/check-strings.py) and the force-unwrap count of the tests against its ratchet
# (Tools/test-force-unwraps.py, Tools/test-force-unwraps.txt), and the commit gate
# (Tools/commit-checked.sh) with its guard that the tree stood still during the check
# (Tools/lib/tree-still.zsh) and its choice of what a plain commit checks (Tools/lib/gate-scope.zsh),
# in sample repositories of its own, and its site build into a temporary folder (Tools/lib/site-build.zsh), and the width of SparkKit's unit run (Tools/lib/test-width.zsh), and this Mac's
# own settings (Tools/lib/local-env.zsh) with no home or volume path in a tracked file, and, where the file
# Tools/test-public-export.zsh is there, the exports of the public repositories on made-up repositories. Run by Tools/check.sh; some
# fifteen seconds, nothing is built and nothing is downloaded.
#
#   Tools/test-scripts.sh                  # everything
#   Tools/test-scripts.sh --no-disk-image  # only the tests on injected numbers
#
# 1. The decision on injected numbers (`disk_guard_decide`): no volume is involved.
# 2. A real step against a volume that is too small: a 50 MB disk image is created in this
#    repository's build/ folder, attached (under /Volumes, not shown in Finder), and Tools/fetch-node.sh
#    --verify is pointed at it, first as the output volume and then as the "home" volume.
#    Both must stop before anything is fetched. The image is detached and deleted
#    afterwards. No real volume is ever filled.
set -uo pipefail
ROOT="${0:A:h:h}"
# These tests build nothing: the calls to Tools/commit-checked.sh below run in a throwaway
# repo with an injected check, so they must not wait for the sessions' shared build lock.
export FLIMMER_BUILD_LOCK=1
# Nothing here may fetch from the network: the scripts under test that can (fetch-node,
# build-ffmpeg, build-sparkle) refuse every download while this is set (Tools/lib/fetch-guard.zsh).
# The `--verify` runs below used to be kept from a real download by the disk guard alone.
export FLIMMER_NO_FETCH=1
source "$ROOT/Tools/lib/disk-guard.zsh"
source "$ROOT/Tools/lib/release-guard.zsh"
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
# Everything these tests make is in build/ (and TMPDIR): stop with status 74 when that volume is gone.
require_volume "test-scripts" "$ROOT/build" "${TMPDIR:-}"

DISK_IMAGE=1
for arg in "$@"; do
  case "$arg" in
    --no-disk-image) DISK_IMAGE=0 ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Okänd flagga: $arg" >&2; exit 2 ;;
  esac
done

PASSED=0; FAILED=0
ok() { PASSED=$(( PASSED + 1 )); print -- "  ✔ $1"; }
fail() { FAILED=$(( FAILED + 1 )); print -- "  ✘ $1"; [[ -n "${2:-}" ]] && print -- "      $2"; }
# expect <name> <expected status> <text the message must contain, or ""> <command…>
expect() {
  local name=$1 want=$2 text=$3; shift 3
  local out rc
  out=$("$@" 2>&1); rc=$?
  if (( rc != want )); then fail "$name" "status $rc, väntade $want: $out"; return; fi
  if [[ -n "$text" && "$out" != *"$text"* ]]; then fail "$name" "meddelandet saknar \"$text\": $out"; return; fi
  ok "$name"
}

GB=1048576                    # KB in a GB
LIMIT=$(( 6 * GB ))

print -- "Diskvakten, på insatta tal:"
# disk_guard_decide <step> <home free KB> <output free KB> <needed KB> <same volume> <limit KB> [<where>]
expect "gott om plats på båda: steget får köras" 0 "" \
  disk_guard_decide Steg $(( 40 * GB )) $(( 20 * GB )) $(( 4 * GB )) 0 $LIMIT /ut
expect "hemvolymen precis på gränsen (6,0 GB): avbryter" 1 "hemvolymen har 6.0 GB ledigt, gränsen är 6.0 GB" \
  disk_guard_decide Steg $LIMIT $(( 100 * GB )) $(( 1 * GB )) 0 $LIMIT /ut
expect "hemvolymen under gränsen (1,5 GB, som 2026-11-15): avbryter och säger talen" 1 "hemvolymen har 1.5 GB ledigt" \
  disk_guard_decide Steg $(( GB * 3 / 2 )) $(( 100 * GB )) $(( 1 * GB )) 0 $LIMIT /ut
expect "hemvolymen en kilobyte över gränsen: får köras" 0 "" \
  disk_guard_decide Steg $(( LIMIT + 1 )) $(( 100 * GB )) $(( 1 * GB )) 0 $LIMIT /ut
expect "utdatavolymen har mindre än steget behöver: avbryter och säger talen" 1 "behöver 4.0 GB i /ut, där finns 3.0 GB ledigt" \
  disk_guard_decide Steg $(( 40 * GB )) $(( 3 * GB )) $(( 4 * GB )) 0 $LIMIT /ut
expect "utdatavolymen har precis vad steget behöver: får köras" 0 "" \
  disk_guard_decide Steg $(( 40 * GB )) $(( 4 * GB )) $(( 4 * GB )) 0 $LIMIT /ut
expect "utdata på hemvolymen och steget skulle ta den under gränsen: avbryter" 1 "ligger på hemvolymen" \
  disk_guard_decide Steg $(( 9 * GB )) $(( 9 * GB )) $(( 4 * GB )) 1 $LIMIT /hem/ut
expect "utdata på hemvolymen med marginal kvar: får köras" 0 "" \
  disk_guard_decide Steg $(( 20 * GB )) $(( 20 * GB )) $(( 4 * GB )) 1 $LIMIT /hem/ut
expect "df gav inget tal: avbryter hellre än att chansa" 1 "kan inte läsa ledigt utrymme" \
  disk_guard_decide Steg "" $(( 20 * GB )) $(( 4 * GB )) 0 $LIMIT /ut
expect "df gav skräp: avbryter" 1 "kan inte läsa ledigt utrymme" \
  disk_guard_decide Steg $(( 20 * GB )) "Avail" $(( 4 * GB )) 0 $LIMIT /ut
# The limit comes from the environment, in GB (testing only), default 6.
[[ "$(disk_guard_limit_kb)" == $LIMIT ]] && ok "gränsen är 6 GB när inget annat sägs" || fail "gränsen är 6 GB när inget annat sägs" "$(disk_guard_limit_kb)"
[[ "$(FLIMMER_MIN_HOME_FREE_GB=0.5 disk_guard_limit_kb)" == $(( GB / 2 )) ]] && ok "FLIMMER_MIN_HOME_FREE_GB=0.5 ger en halv GB" || fail "FLIMMER_MIN_HOME_FREE_GB=0.5 ger en halv GB"
# A folder that does not exist yet is measured on its nearest existing parent.
# (Not by comparing two free-space readings: other work on the volume changes the number between
# them, which failed this check once. The volume is what must match, and a number must come back.)
[[ "$(disk_guard_device "$ROOT/build/finns/inte/än")" == "$(disk_guard_device "$ROOT")" && "$(disk_guard_free_kb "$ROOT/build/finns/inte/än")" == <-> ]] && ok "en mapp som inte finns än mäts på sin närmaste förälder" || fail "en mapp som inte finns än mäts på sin närmaste förälder" "$(disk_guard_device "$ROOT/build/finns/inte/än") $(disk_guard_free_kb "$ROOT/build/finns/inte/än")"
[[ "$(disk_guard_device "$ROOT/Tools")" == "$(disk_guard_device "$ROOT")" ]] && ok "två mappar i repot ligger på samma volym" || fail "två mappar i repot ligger på samma volym"
# With an absurd limit the real home volume is "full": before and after both refuse.
expect "före ett steg: verklig df, omöjligt hög gräns, avbryter" 1 "hemvolymen har" \
  env FLIMMER_MIN_HOME_FREE_GB=100000000 zsh -c "source '$ROOT/Tools/lib/disk-guard.zsh'; disk_guard_before Steg '$ROOT/build' 1"
expect "efter ett steg: verklig df, omöjligt hög gräns, avbryter" 1 "avbryter innan nästa steg" \
  env FLIMMER_MIN_HOME_FREE_GB=100000000 zsh -c "source '$ROOT/Tools/lib/disk-guard.zsh'; disk_guard_after Steg '$ROOT/build'"

print -- "Ordvalet i licenstexten (Tools/third-party-notices.mjs --words):"
NODE_BIN="$ROOT/Vendor/node/node"; [[ -x "$NODE_BIN" ]] || NODE_BIN=$(command -v node || true)
if [[ -n "$NODE_BIN" ]]; then
  WORDS="$ROOT/build/notices-words-test.$$"
  mkdir -p "$WORDS"
  print -- "The version is the one the file states." > "$WORDS/plain.md"
  print -- "The version is 1.2.3; probable." > "$WORDS/probable.md"
  print -- "It is probably built in." > "$WORDS/probably.md"
  print -- "Versionen är troligen 1.2.3." > "$WORDS/troligen.md"
  print -- "Our own words.\n\n\`\`\`text\nthe program is probably free software\n\`\`\`\n\n> a quoted licence that says probably\n\nImprobable is another word." > "$WORDS/quoted.md"
  expect "licenstexten som den är: inget \"probably\", \"probable\" eller \"troligen\"" 0 "wording: no" "$NODE_BIN" "$ROOT/Tools/third-party-notices.mjs" --words
  expect "en text utan gissningar godkänns" 0 "" "$NODE_BIN" "$ROOT/Tools/third-party-notices.mjs" --words "$WORDS/plain.md"
  expect "\"probable\" i egen text: fel, med rad" 1 "probable.md:1" "$NODE_BIN" "$ROOT/Tools/third-party-notices.mjs" --words "$WORDS/probable.md"
  expect "\"probably\" i egen text: fel" 1 "\"probably\"" "$NODE_BIN" "$ROOT/Tools/third-party-notices.mjs" --words "$WORDS/probably.md"
  expect "\"troligen\" i egen text: fel" 1 "\"troligen\"" "$NODE_BIN" "$ROOT/Tools/third-party-notices.mjs" --words "$WORDS/troligen.md"
  expect "ordet i en citerad licenstext (kodblock, blockcitat) godkänns" 0 "" "$NODE_BIN" "$ROOT/Tools/third-party-notices.mjs" --words "$WORDS/quoted.md"
  rm -rf "$WORDS"
else
  fail "node saknas (Vendor/node/node eller på PATH): ordvalet kan inte prövas"
fi

print -- "Kontroll och commit i ett (Tools/commit-checked.sh), i ett eget repo i build/:"
CC="$ROOT/build/commit-checked-test.$$"
mkdir -p "$CC" && git -C "$CC" init -q && git -C "$CC" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m start
# The mark that lets the injected check run in this repository (Tools/commit-checked.sh, injected_check_allowed).
: > "$CC/.git/flimmer-sample-repo"
print -- "en ändring" > "$CC/a.txt"; print -- "meddelande" > "$CC/msg"
cc() { FLIMMER_COMMIT_REPO="$CC" FLIMMER_COMMIT_CHECK="$1" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid "$ROOT/Tools/commit-checked.sh" "$CC/msg" a.txt; }
expect "kontrollen faller: ingen commit" 1 "nothing committed" cc "exit 1"
[[ "$(git -C "$CC" rev-list --count HEAD)" == 1 && -z "$(git -C "$CC" diff --cached --name-only)" ]] && ok "… och inget är varken sparat eller köat" || fail "… och inget är varken sparat eller köat" "$(git -C "$CC" status --short)"
expect "kontrollen går igenom: commit av just de angivna sökvägarna" 0 "committed:" cc "true"
[[ "$(git -C "$CC" rev-list --count HEAD)" == 2 ]] && ok "… och den finns i historiken" || fail "… och den finns i historiken" "$(git -C "$CC" log --oneline)"
expect "--docs vägrar en sökväg som inte är dokumentation" 64 "not documentation" "$ROOT/Tools/commit-checked.sh" --docs "$CC/msg" Tools/check.sh
expect "utan meddelandefil: användningsfel" 64 "message file" "$ROOT/Tools/commit-checked.sh" /nonexistent/msg a.txt
# --merge: the merge is committed only when the check passed on the merged tree.
G=(git -C "$CC" -c user.name=t -c user.email=t@example.invalid)
$G checkout -q -b gren && print -- "från grenen" > "$CC/b.txt" && $G add b.txt && $G commit -q -m "på grenen" && $G checkout -q -
ccm() { FLIMMER_COMMIT_REPO="$CC" FLIMMER_COMMIT_CHECK="$1" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid "$ROOT/Tools/commit-checked.sh" --merge gren; }
before=$(git -C "$CC" rev-parse HEAD)
expect "--merge, kontrollen faller: sammanslagningen sparas inte" 1 "nothing committed" ccm "exit 1"
[[ "$(git -C "$CC" rev-parse HEAD)" == "$before" && -f "$CC/.git/MERGE_HEAD" ]] && ok "… HEAD är orörd och sammanslagningen ligger kvar att rätta" || fail "… HEAD är orörd och sammanslagningen ligger kvar att rätta" "$(git -C "$CC" status --short)"
expect "--merge igen efter rättning: fortsätter den påbörjade och sparar" 0 "committed:" ccm "test -f b.txt"
[[ "$(git -C "$CC" rev-list --count --merges HEAD)" == 1 && ! -f "$CC/.git/MERGE_HEAD" ]] && ok "… som en sammanslagning i historiken" || fail "… som en sammanslagning i historiken" "$(git -C "$CC" log --oneline)"
expect "--merge av något som redan är inslaget: inget att göra" 0 "already merged" ccm "exit 1"
print -- "ospard" >> "$CC/a.txt"
$G checkout -q -b gren2 2>/dev/null; $G checkout -q - 2>/dev/null
expect "--merge med osparade ändringar i repot: vägrar" 1 "uncommitted changes" env FLIMMER_COMMIT_REPO="$CC" FLIMMER_COMMIT_CHECK=true "$ROOT/Tools/commit-checked.sh" --merge gren2
rm -rf "$CC"

print -- "Grinden sparar bara ett träd som stod still under kontrollen (Tools/lib/tree-still.zsh), i egna provrepon i TMPDIR:"
# Sample repositories of the tests' own, in a folder of their own that is removed afterwards. The
# injected check (FLIMMER_COMMIT_CHECK) is obeyed only in a repository with the file
# flimmer-sample-repo in its git folder, and every check here runs inside its sample.
TSBASE=${${TMPDIR:-/tmp}%/}
TS=$(mktemp -d "$TSBASE/flimmer-tree-still.XXXXXX")
TSID=(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid)
print -- "meddelande" > "$TS/msg"
# sample_repo <dir> [server]: a.txt (the path committed) and c.txt (another tracked file), an
# ignored folder and node_modules, and the mark that lets the injected check run there.
sample_repo() {
  local d=$1
  mkdir -p "$d" && git -C "$d" init -q && : > "$d/.git/flimmer-sample-repo" || return 1
  print -l -- "ignored/" "node_modules/" > "$d/.gitignore"; print -- start > "$d/a.txt"; print -- kvar > "$d/c.txt"
  [[ "${2:-}" == server ]] && { mkdir -p "$d/server"; print -- "{}" > "$d/server/package.json"; }
  git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@example.invalid commit -q -m start
}
# gate <app|server> <repo> <check>: a new change in a.txt (kept in $TS/wrote), then the gate
# with the injected check, in the app's mode or the server's. The change is a line added, so
# it always differs from HEAD ($RANDOM is the same in every subshell `expect` starts).
gate() {
  local how=$1 r=$2 c=$3
  print -- "ändring" >> "$r/a.txt"; cp "$r/a.txt" "$TS/wrote"
  if [[ $how == server ]]; then
    env "${TSID[@]}" VP="$r" FLIMMER_COMMIT_CHECK="$c" "$ROOT/Tools/commit-checked.sh" --server "$TS/msg" a.txt
  else
    env "${TSID[@]}" FLIMMER_COMMIT_REPO="$r" FLIMMER_COMMIT_CHECK="$c" "$ROOT/Tools/commit-checked.sh" "$TS/msg" a.txt
  fi
}
# unmoved <repo> <HEAD before>: HEAD is where it was, and nothing is staged.
unmoved() { [[ "$(git -C "$1" rev-parse HEAD)" == "$2" && -z "$(git -C "$1" diff --cached --name-only)" ]]; }
commits() { git -C "$1" rev-list --count HEAD; }
SA="$TS/app"; SS="$TS/vp"
sample_repo "$SA" && sample_repo "$SS" server || fail "provrepona kunde inte göras i $TS"
for how in app server; do
  r=$SA; [[ $how == server ]] && r=$SS
  h=$(git -C "$r" rev-parse HEAD)
  expect "$how: en spårad fil ändras och återställs under kontrollen: vägrar (tiden ser det, innehållet är detsamma)" 1 "a.txt (written after the check started)" \
    gate $how "$r" 'c=$(<a.txt); print -- ändrad > a.txt; print -r -- "$c" > a.txt'
  unmoved "$r" "$h" && cmp -s "$r/a.txt" "$TS/wrote" && ok "… inget sparat eller köat, och a.txt har samma innehåll som när kontrollen började" \
    || fail "… inget sparat eller köat, och a.txt har samma innehåll som när kontrollen började" "$(git -C "$r" status --short)"
  expect "$how: bara tiden ändras, på en annan spårad fil än den som sparas: vägrar" 1 "c.txt (written after the check started)" gate $how "$r" 'touch c.txt'
  unmoved "$r" "$h" && ok "… inget sparat eller köat" || fail "… inget sparat eller köat" "$(git -C "$r" status --short)"
  expect "$how: en ny fil som inte är ignorerad: vägrar" 1 "ny.txt (written after the check started)" gate $how "$r" 'print -- ny > ny.txt'
  unmoved "$r" "$h" && ok "… inget sparat eller köat" || fail "… inget sparat eller köat" "$(git -C "$r" status --short)"
  rm -f "$r/ny.txt"
  # What only the state sees: no file in the tree has a time after the marker.
  expect "$how: en ny fil med gammal tid (bara tillståndet ser den): vägrar" 1 "gammal.txt (its content, presence or index entry differs from the start)" \
    gate $how "$r" 'print -- ny > gammal.txt && touch -t 202001010000 gammal.txt'
  unmoved "$r" "$h" && ok "… inget sparat eller köat" || fail "… inget sparat eller köat" "$(git -C "$r" status --short)"
  rm -f "$r/gammal.txt"
  expect "$how: en spårad fil tas bort under kontrollen (bara tillståndet ser det): vägrar" 1 "c.txt (its content, presence or index entry differs from the start)" \
    gate $how "$r" 'rm c.txt'
  unmoved "$r" "$h" && ok "… inget sparat eller köat" || fail "… inget sparat eller köat" "$(git -C "$r" status --short)"
  git -C "$r" checkout -q -- c.txt
  n=$(commits "$r")
  expect "$how: kontrollen skriver bara ignorerade filer (ignored/, node_modules/): commit" 0 "committed:" \
    gate $how "$r" 'mkdir -p ignored node_modules/paket && print -- logg > ignored/run.log && print -- x > node_modules/paket/index.js'
  expect "$how: ingen ändring under kontrollen: commit" 0 "committed:" gate $how "$r" true
  [[ "$(commits "$r")" == $(( n + 2 )) && -z "$(git -C "$r" status --porcelain)" ]] && ok "… båda finns i historiken, och trädet är rent" \
    || fail "… båda finns i historiken, och trädet är rent" "$(git -C "$r" log --oneline | head -3; git -C "$r" status --short)"
done

# --merge: the merge's own writes are made before the marker; a person's edit of a file whose
# conflict was resolved, while the check runs, is caught.
G=(git -C "$SA" -c user.name=t -c user.email=t@example.invalid)
mm() { env "${TSID[@]}" FLIMMER_COMMIT_REPO="$SA" FLIMMER_COMMIT_CHECK="$2" "$ROOT/Tools/commit-checked.sh" --merge "$1"; }
$G checkout -q -b ren && print -- "från ren" > "$SA/r.txt" && $G add r.txt && $G commit -q -m ren && $G checkout -q -
expect "--merge: sammanslagningens egna skrivningar görs före markören och räknas inte: sparas" 0 "committed:" mm ren true
$G checkout -q -b krock && print -- grenens > "$SA/c.txt" && $G commit -q -am krock && $G checkout -q -
print -- huvudets > "$SA/c.txt" && $G commit -q -am huvud
expect "--merge med en konflikt: stannar före kontrollen" 1 "has conflicts" mm krock true
print -- löst > "$SA/c.txt" && $G add c.txt
h=$(git -C "$SA" rev-parse HEAD)
expect "--merge: konfliktfilen redigeras under kontrollen: vägrar, sammanslagningen ligger kvar" 1 "c.txt (written after the check started)" \
  mm krock 'print -- redigerad >> c.txt'
[[ "$(git -C "$SA" rev-parse HEAD)" == "$h" && -f "$SA/.git/MERGE_HEAD" ]] && ok "… HEAD är orörd och sammanslagningen ligger kvar osparad" \
  || fail "… HEAD är orörd och sammanslagningen ligger kvar osparad" "$(git -C "$SA" status --short)"
$G checkout -q -- c.txt
expect "--merge igen med trädet stilla: sparas" 0 "committed:" mm krock true
[[ "$(git -C "$SA" show HEAD:c.txt)" == löst && ! -f "$SA/.git/MERGE_HEAD" ]] && ok "… med den lösta filen" || fail "… med den lösta filen" "$(git -C "$SA" log --oneline | head -3)"

# Two worktrees of one sample, their gates running at the same time with the same TMPDIR: the one
# whose tree changes refuses, the other commits, and each has a marker of its own.
W="$TS/wt"; sample_repo "$W/main"
git -C "$W/main" worktree add -q -b wa "$W/a" && git -C "$W/main" worktree add -q -b wb "$W/b"
mkdir -p "$TS/tmp"
wt_gate() {
  print -- "ändring" > "$1/a.txt"
  env "${TSID[@]}" TMPDIR="$TS/tmp" FLIMMER_COMMIT_REPO="$1" FLIMMER_COMMIT_CHECK="$2" "$ROOT/Tools/commit-checked.sh" "$TS/msg" a.txt > "$TS/out.${1:t}" 2>&1
  print -- $? > "$TS/rc.${1:t}"
}
wt_gate "$W/a" 'sleep 1; touch c.txt; sleep 1' & wa_pid=$!
wt_gate "$W/b" "sleep 1; command ls '$TS/tmp' > '$TS/markers'; sleep 1" & wb_pid=$!
wait $wa_pid $wb_pid
[[ "$(<"$TS/rc.a")" == 1 && "$(<"$TS/rc.b")" == 0 ]] && grep -q "c.txt (written after the check started)" "$TS/out.a" \
  && ok "två worktrees samtidigt: bara den vars eget träd ändrades vägrar" \
  || fail "två worktrees samtidigt: bara den vars eget träd ändrades vägrar" "a: $(<"$TS/rc.a") $(<"$TS/out.a") | b: $(<"$TS/rc.b") $(<"$TS/out.b")"
[[ "$(commits "$W/a")" == 1 && "$(commits "$W/b")" == 2 ]] && ok "… a har ingen ny commit, b har sin" || fail "… a har ingen ny commit, b har sin" "a: $(commits "$W/a"), b: $(commits "$W/b")"
[[ "$(grep -cE '^commit-checked\.a\.[0-9a-f]{8}\.[0-9]+\.' "$TS/markers")" == 1 && "$(grep -cE '^commit-checked\.b\.[0-9a-f]{8}\.[0-9]+\.' "$TS/markers")" == 1 ]] \
  && ok "… varsin markör i TMPDIR, med worktreens namn och pid" || fail "… varsin markör i TMPDIR, med worktreens namn och pid" "$(<"$TS/markers")"
[[ -z "$(command ls -A "$TS/tmp")" ]] && ok "… och båda markörerna är borta efteråt" || fail "… och båda markörerna är borta efteråt" "$(command ls -A "$TS/tmp")"

# The seam never skips the real check: a copy of the gate in a sample tree of its own, with a
# Tools/check.sh that only writes down that it ran, and a sample server with its own tsc.
RC="$TS/kopia"; sample_repo "$RC"
mkdir -p "$RC/Tools/lib" && cp "$ROOT/Tools/commit-checked.sh" "$RC/Tools/" && cp "$ROOT/Tools/lib/require-volume.zsh" "$ROOT/Tools/lib/tree-still.zsh" "$ROOT/Tools/lib/gate-scope.zsh" "$ROOT/Tools/lib/local-env.zsh" "$ROOT/Tools/lib/site-build.zsh" "$RC/Tools/lib/"
print -r -- '#!/bin/zsh
print -r -- "$*" > "${0:A:h:h}/.git/real-check-ran"' > "$RC/Tools/check.sh" && chmod +x "$RC/Tools/check.sh"
git -C "$RC" add Tools && git -C "$RC" -c user.name=t -c user.email=t@example.invalid commit -q -m gate
print -- "ändring" > "$RC/a.txt"; h=$(git -C "$RC" rev-parse HEAD)
expect "FLIMMER_COMMIT_CHECK i grindens eget träd (även med provmärket): vägras, status 64" 64 "the real check always runs" \
  env "${TSID[@]}" FLIMMER_COMMIT_CHECK=true "$RC/Tools/commit-checked.sh" "$TS/msg" a.txt
[[ ! -e "$RC/.git/real-check-ran" ]] && unmoved "$RC" "$h" && ok "… ingen kontroll kördes, inget sparat" || fail "… ingen kontroll kördes, inget sparat" "$(git -C "$RC" status --short)"
expect "FLIMMER_COMMIT_REPO utan FLIMMER_COMMIT_CHECK: vägras, status 64" 64 "only for the tests" \
  env -u FLIMMER_COMMIT_CHECK "${TSID[@]}" FLIMMER_COMMIT_REPO="$SA" "$RC/Tools/commit-checked.sh" "$TS/msg" a.txt
expect "utan variablerna körs trädets riktiga Tools/check.sh, och sedan sparas det" 0 "committed:" \
  env -u FLIMMER_COMMIT_CHECK -u FLIMMER_COMMIT_REPO "${TSID[@]}" "$RC/Tools/commit-checked.sh" "$TS/msg" a.txt
[[ "$(<"$RC/.git/real-check-ran")" == "--no-server" && "$(commits "$RC")" == 3 ]] && ok "… check.sh --no-server kördes, och commiten finns" \
  || fail "… check.sh --no-server kördes, och commiten finns" "$(cat "$RC/.git/real-check-ran" 2>&1)"
print -- skript > "$RC/Tools/x.sh"
expect "en vanlig commit av bara Tools/: trädets riktiga check.sh får --only scripts" 0 "targeted gate" \
  env -u FLIMMER_COMMIT_CHECK -u FLIMMER_COMMIT_REPO "${TSID[@]}" "$RC/Tools/commit-checked.sh" "$TS/msg" Tools/x.sh
[[ "$(<"$RC/.git/real-check-ran")" == "--no-server --only scripts" ]] && ok "… check.sh --no-server --only scripts kördes" \
  || fail "… check.sh --no-server --only scripts kördes" "$(cat "$RC/.git/real-check-ran" 2>&1)"
print -- "ändring igen" > "$RC/a.txt"
expect "FLIMMER_GATE_SCOPE utifrån är ingen inmatning: en sökväg i roten kör ändå allt" 0 "full gate (a path needs everything)" \
  env -u FLIMMER_COMMIT_CHECK -u FLIMMER_COMMIT_REPO "${TSID[@]}" FLIMMER_GATE_SCOPE=scripts "$RC/Tools/commit-checked.sh" "$TS/msg" a.txt
[[ "$(<"$RC/.git/real-check-ran")" == "--no-server" ]] && ok "… check.sh --no-server kördes, utan --only" || fail "… check.sh --no-server kördes, utan --only" "$(cat "$RC/.git/real-check-ran" 2>&1)"
print -- "en gång till" > "$RC/Tools/x.sh"
expect "--full i grindens eget träd: trädets riktiga check.sh får allt" 0 "full gate (--full)" \
  env -u FLIMMER_COMMIT_CHECK -u FLIMMER_COMMIT_REPO "${TSID[@]}" "$RC/Tools/commit-checked.sh" --full "$TS/msg" Tools/x.sh
[[ "$(<"$RC/.git/real-check-ran")" == "--no-server" ]] && ok "… check.sh --no-server kördes, utan --only" || fail "… check.sh --no-server kördes, utan --only" "$(cat "$RC/.git/real-check-ran" 2>&1)"
UM="$TS/omarkt"; sample_repo "$UM" server; rm -f "$UM/.git/flimmer-sample-repo"
expect "ett repo utan provmärket: den injicerade kontrollen vägras, status 64" 64 "sample repositories only" gate app "$UM" 'touch "$PWD/.git/ran"'
expect "… också i --server" 64 "sample repositories only" gate server "$UM" 'touch "$PWD/.git/ran"'
[[ ! -e "$UM/.git/ran" && "$(commits "$UM")" == 1 ]] && ok "… ingen kontroll kördes, inget sparat" || fail "… ingen kontroll kördes, inget sparat"
SR="$TS/vp-riktig"; sample_repo "$SR" server; mkdir -p "$SR/server/node_modules/.bin"
print -r -- '#!/bin/zsh
print -r -- "$*" > "${0:A:h:h:h:h}/.git/real-tsc-ran"; exit 1' > "$SR/server/node_modules/.bin/tsc" && chmod +x "$SR/server/node_modules/.bin/tsc"
print -- "gammal logg" > "$SR/server/.test-bare.log"; print -- "ändring" > "$SR/a.txt"
expect "--server utan FLIMMER_COMMIT_CHECK: serverns egen tsc körs (här faller den), ingen commit" 1 "server checks FAILED" \
  env -u FLIMMER_COMMIT_CHECK "${TSID[@]}" VP="$SR" "$ROOT/Tools/commit-checked.sh" --server "$TS/msg" a.txt
[[ "$(<"$SR/.git/real-tsc-ran")" == "--noEmit" && ! -e "$SR/server/.test-bare.log" && "$(commits "$SR")" == 1 ]] \
  && ok "… tsc --noEmit kördes, den gamla loggen var borta innan trädet togs, inget sparat" \
  || fail "… tsc --noEmit kördes, den gamla loggen var borta innan trädet togs, inget sparat" "$(cat "$SR/.git/real-tsc-ran" 2>&1)"
print -- "Den riktade grinden (Tools/lib/gate-scope.zsh): en vanlig commit kontrollerar det sökvägarna ändrar, --merge och --full allt:"
# A sample with the folders the gate knows, a SparkKit test that reads one script by name and
# mentions another only in a comment. The injected check writes down the scope it was given.
GS="$TS/riktad"; sample_repo "$GS"
mkdir -p "$GS/Tools" "$GS/scripts" "$GS/docs" "$GS/site" "$GS/App/Sources" "$GS/Packages/SparkKit/Sources/SparkKit/Agent" "$GS/Packages/SparkKit/Tests/SparkKitTests"
for f in Tools/x.sh Tools/named.sh docs/d.md site/s.md App/Sources/A.swift Packages/SparkKit/Sources/SparkKit/Agent/K.swift; do print -- start > "$GS/$f"; done
print -l -- '// Tools/x.sh in a comment reads nothing' 'let s = repo.appendingPathComponent("Tools/named.sh")' > "$GS/Packages/SparkKit/Tests/SparkKitTests/T.swift"
git -C "$GS" add -A && git -C "$GS" -c user.name=t -c user.email=t@example.invalid commit -q -m mappar
GS_CHECK='print -r -- "$FLIMMER_GATE_SCOPE" > .git/scope'
# sg [--full] <path>…: each path gets a line, then the gate with the injected check.
sg() {
  local -a flag; [[ "$1" == --full ]] && { flag=(--full); shift; }
  local f; for f in "$@"; do print -- ändring >> "$GS/$f"; done
  rm -f "$GS/.git/scope"
  env "${TSID[@]}" FLIMMER_COMMIT_REPO="$GS" FLIMMER_COMMIT_CHECK="$GS_CHECK" "$ROOT/Tools/commit-checked.sh" "${flag[@]}" "$TS/msg" "$@"
}
scope() { [[ -f "$GS/.git/scope" ]] && print -r -- "$(<"$GS/.git/scope")"; }
expect "bara Tools/: riktad grind, inget Swift-bygge" 0 "left out: SparkKit build, SparkKit unit tests, App build (Debug), Signed entitlements (Debug)" sg Tools/x.sh
[[ "$(scope)" == scripts ]] && ok "… kontrollen fick scripts (skripttesterna, katalogerna och spärren)" || fail "… kontrollen fick scripts (skripttesterna, katalogerna och spärren)" "$(scope)"
expect "… och sammanfattningen säger att den var riktad" 0 "targeted gate; ran: String catalogs, Force unwraps (ratchet), Script tests;" sg Tools/x.sh
expect "en SparkKit-källa: SparkKit-stegen och appbygget, inte skripttesterna" 0 "left out: Script tests" sg Packages/SparkKit/Sources/SparkKit/Agent/K.swift
[[ "$(scope)" == swift ]] && ok "… kontrollen fick swift (SparkKit-bygget, alla SparkKit-tester, appbygget, rättigheterna)" || fail "… kontrollen fick swift (SparkKit-bygget, alla SparkKit-tester, appbygget, rättigheterna)" "$(scope)"
expect "en appkälla: appbygget och källtesterna (SparkKit-sviten), inte skripttesterna" 0 "App/Sources/A.swift: swift (the app, and the SparkKit source tests that read it)" sg App/Sources/A.swift
[[ "$(scope)" == swift ]] && ok "… kontrollen fick swift" || fail "… kontrollen fick swift" "$(scope)"
expect "ett skript som ett SparkKit-test läser vid namn: också Swift-stegen" 0 "Tools/named.sh: scripts,swift (a script, named by a SparkKit test)" sg Tools/named.sh
[[ "$(scope)" == scripts,swift ]] && ok "… kontrollen fick scripts,swift (ett namn i en kommentar räknas inte: Tools/x.sh fick bara scripts)" || fail "… kontrollen fick scripts,swift" "$(scope)"
expect "site/: skripttesterna och sajtbygget" 0 "site/s.md: scripts,site" sg site/s.md
[[ "$(scope)" == scripts,site ]] && ok "… kontrollen fick scripts,site" || fail "… kontrollen fick scripts,site" "$(scope)"
expect "docs/ och en SparkKit-källa: grupperna läggs ihop" 0 "targeted gate" sg docs/d.md Packages/SparkKit/Sources/SparkKit/Agent/K.swift
[[ "$(scope)" == scripts,swift ]] && ok "… kontrollen fick scripts,swift" || fail "… kontrollen fick scripts,swift" "$(scope)"
expect "en okänd sökväg (en fil i roten): hela kontrollen (felsäkert)" 0 "full gate (a path needs everything)" sg Tools/x.sh c.txt
[[ "$(scope)" == full ]] && ok "… kontrollen fick full" || fail "… kontrollen fick full" "$(scope)"
print -- start > "$GS/Tools/check.sh"; git -C "$GS" add Tools/check.sh && git -C "$GS" -c user.name=t -c user.email=t@example.invalid commit -q -m check
expect "grindens egna filer (Tools/check.sh): hela kontrollen" 0 "Tools/check.sh: full (the gate itself" sg Tools/check.sh
[[ "$(scope)" == full ]] && ok "… kontrollen fick full" || fail "… kontrollen fick full" "$(scope)"
expect "--full på en vanlig commit: hela kontrollen" 0 "full gate (--full); ran: everything in Tools/check.sh --no-server; left out: nothing" sg --full Tools/x.sh
[[ "$(scope)" == full ]] && ok "… kontrollen fick full" || fail "… kontrollen fick full" "$(scope)"
G=(git -C "$GS" -c user.name=t -c user.email=t@example.invalid)
$G checkout -q -b skriptgren && print -- grenen >> "$GS/Tools/x.sh" && $G commit -q -am skript && $G checkout -q -
rm -f "$GS/.git/scope"
expect "--merge av en gren som bara ändrar Tools/: hela kontrollen" 0 "full gate (--merge)" \
  env "${TSID[@]}" FLIMMER_COMMIT_REPO="$GS" FLIMMER_COMMIT_CHECK="$GS_CHECK" "$ROOT/Tools/commit-checked.sh" --merge skriptgren
[[ "$(scope)" == full ]] && ok "… kontrollen fick full" || fail "… kontrollen fick full" "$(scope)"
expect "--full med --merge: användningsfel, inget körs" 64 "--merge always runs everything" "$ROOT/Tools/commit-checked.sh" --full --merge skriptgren
expect "--full med --server: användningsfel" 64 "only for a plain commit" "$ROOT/Tools/commit-checked.sh" --server --full "$TS/msg" a.txt
expect "en kontroll som faller i den riktade grinden: ingen commit" 1 "check.sh FAILED (targeted gate)" \
  env "${TSID[@]}" FLIMMER_COMMIT_REPO="$GS" FLIMMER_COMMIT_CHECK="exit 1" "$ROOT/Tools/commit-checked.sh" "$TS/msg" Tools/x.sh
git -C "$GS" checkout -q -- Tools/x.sh 2>/dev/null
# What the classifier cannot see: a SparkKit test that reads into Tools/, scripts/, docs/ or
# site/ without naming the file. The real tests have none; planted ones are found.
source "$ROOT/Tools/lib/gate-scope.zsh"
unnamed=$(gate_scope_unnamed_reads "$ROOT")
[[ -z "$unnamed" ]] && ok "inget SparkKit-test läser i Tools/, scripts/, docs/ eller site/ utan att nämna filen" || fail "inget SparkKit-test läser i Tools/, scripts/, docs/ eller site/ utan att nämna filen" "$unnamed"
print -rl -- '    let a = repo.appendingPathComponent("Tools/\(name)")' '    let b = repo.appendingPathComponent("docs")' '    for folder in ["App/Sources", "scripts"] { }' \
  '    // "site/\(page)" in a comment' '    #expect(x == "docs/SERVER-SETUP.md is missing in \(checkout.path)")' > "$GS/Packages/SparkKit/Tests/SparkKitTests/U.swift"
unnamed=( ${(f)"$(gate_scope_unnamed_reads "$GS")"} )
[[ ${#unnamed} == 3 && "${unnamed[*]}" == *'U.swift:1:'*'U.swift:2:'*'U.swift:3:'* ]] \
  && ok "… och vakten hittar en interpolerad sökväg, en hel mapp och en lista av mappar, men inte en kommentar eller ett felmeddelande" \
  || fail "… och vakten hittar en interpolerad sökväg, en hel mapp och en lista av mappar, men inte en kommentar eller ett felmeddelande" "${(F)unnamed}"
rm -f "$GS/Packages/SparkKit/Tests/SparkKitTests/U.swift"
expect "check.sh --only med en okänd grupp: vägras innan något körs" 2 "okänd grupp" "$ROOT/Tools/check.sh" --no-server --only scripts,allt
expect "check.sh --only utan --no-server: vägras" 2 "bara med --no-server" "$ROOT/Tools/check.sh" --only scripts
[[ "$TS" == "$TSBASE"/flimmer-tree-still.* ]] && rm -rf "$TS"

print -- "Sajtbygget i en egen temporär mapp (Tools/lib/site-build.zsh), med ett eget build.mjs och en egen TMPDIR:"
# the series' site/dist was one folder for every build, and a gate failed when two builds wrote into
# it at once. A site folder of the tests' own (SITE_BUILDER) whose build.mjs writes down its
# arguments and where it built, builds where --out says (else in its own dist/, as the series' did)
# and fails with status 3 when told to; a TMPDIR of its own, so that what is left there shows.
SBBASE=${${TMPDIR:-/tmp}%/}
SB=$(mktemp -d "$SBBASE/flimmer-site-build-test.XXXXXX")
mkdir -p "$SB/site" "$SB/tmp" && print -- "meddelande" > "$SB/msg"
print -r -- 'import fs from "node:fs";
import path from "node:path";
const root = path.dirname(new URL(import.meta.url).pathname);
const i = process.argv.indexOf("--out");
const dist = i > 0 && process.argv[i + 1] ? path.resolve(process.argv[i + 1]) : path.join(root, "dist");
fs.writeFileSync(path.join(root, "args"), process.argv.slice(2).join(" "));
fs.mkdirSync(path.join(dist, "flimmer"), { recursive: true });
fs.writeFileSync(path.join(dist, "flimmer", "index.html"), "<p>prov</p>\n");
fs.writeFileSync(path.join(root, "built-in"), fs.existsSync(path.join(dist, "flimmer", "index.html")) ? dist : "");
process.exit(process.env.SITE_BUILD_FAIL ? 3 : 0);' > "$SB/site/build.mjs"
SB_ENV=(TMPDIR="$SB/tmp" SITE_BUILDER="$SB/site" PATH="${NODE_BIN:h}:$PATH")
# sb [fail]: the lib's call as the gate makes it, with the site folder from SITE_BUILDER.
sb() {
  rm -f "$SB/site/args" "$SB/site/built-in"
  env "${SB_ENV[@]}" ${1:+SITE_BUILD_FAIL=1} zsh -c "source '$ROOT/Tools/lib/site-build.zsh'; site_build_checked"
}
# built_outside <what>: the build got --strict, --self flimmer (Flimmer's own site from the working
# tree) and --out <a site-build.XXXXXX
# folder in TMPDIR>/site, built there, not in the site's own dist/, and nothing is left in TMPDIR afterwards.
built_outside() {
  local args=$(<"$SB/site/args") built=$(<"$SB/site/built-in")
  if [[ "$args" == "--strict --self flimmer --out $SB/tmp/site-build."??????"/site" && "$built" == "${args#--strict --self flimmer --out }" && ! -e "$SB/site/dist" ]]; then
    ok "… build.mjs fick --strict --self flimmer --out <en ny mapp i TMPDIR>/site och byggde där, inte i sajtens dist/"
  else
    fail "… build.mjs fick --strict --self flimmer --out <en ny mapp i TMPDIR>/site och byggde där, inte i sajtens dist/" "argument: $args; byggde i: $built; dist/: $(command ls -A "$SB/site/dist" 2>&1)"
  fi
  [[ -z "$(command ls -A "$SB/tmp")" ]] && ok "… och mappen är borta efteråt ($1)" || fail "… och mappen är borta efteråt ($1)" "kvar i TMPDIR: $(command ls -A "$SB/tmp")"
}
if [[ -n "$NODE_BIN" ]]; then
  expect "bygget går igenom: status 0, och raden säger vart det byggs" 0 "into $SB/tmp/site-build." sb
  built_outside "bygget gick igenom"
  expect "bygget faller: stegets status är byggets (3)" 3 "" sb fail
  built_outside "också när bygget föll"
  # The whole gate: commit-checked.sh --docs with a build that fails. The path does not exist, so
  # nothing could be committed even if the failure were missed (git add would refuse it).
  h=$(git -C "$ROOT" rev-parse HEAD)
  rm -f "$SB/site/args" "$SB/site/built-in"
  expect "commit-checked.sh --docs med ett sajtbygge som faller: ingen commit" 1 "the site build FAILED; nothing committed" \
    env "${SB_ENV[@]}" SITE_BUILD_FAIL=1 "$ROOT/Tools/commit-checked.sh" --docs "$SB/msg" docs/flimmer-site-build-prov-finns-inte.md
  [[ "$(git -C "$ROOT" rev-parse HEAD)" == "$h" ]] && ok "… HEAD är orörd" || fail "… HEAD är orörd" "$(git -C "$ROOT" log --oneline -1)"
  built_outside "grinden, när bygget föll"
else
  fail "node saknas (Vendor/node/node eller på PATH): sajtbygget kan inte prövas"
fi
# Without a site build (no SITE_BUILDER, as in a tree without the series' defaults): no commit.
h=$(git -C "$ROOT" rev-parse HEAD)
expect "commit-checked.sh --docs utan SITE_BUILDER: stopp med status 78, ingen commit" 78 "SITE_BUILDER is not set" \
  env -u SITE_BUILDER FLIMMER_SERIES_ENV= FLIMMER_LOCAL_ENV= TMPDIR="$SB/tmp" "$ROOT/Tools/commit-checked.sh" --docs "$SB/msg" docs/flimmer-site-build-prov-finns-inte.md
[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$h" ]] && ok "… HEAD är orörd" || fail "… HEAD är orörd" "$(git -C "$ROOT" log --oneline -1)"
[[ "$SB" == "$SBBASE"/flimmer-site-build-test.?????? ]] && rm -rf "$SB"
# Both gate steps build through the lib, and no other script runs build.mjs itself.
own_builds=( ${(f)"$(grep -rnI --exclude=test-scripts.sh 'build\.mjs' "$ROOT/Tools" "$ROOT/scripts" 2>/dev/null | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//)' | grep -vF "$ROOT/Tools/lib/site-build.zsh:")"} )
if (( ${#own_builds} == 0 )) && grep -qE '^[[:space:]]*step "Site build" site_build_checked ' "$ROOT/Tools/check.sh" \
   && grep -qE '^[[:space:]]*site_build_checked ' "$ROOT/Tools/commit-checked.sh"; then
  ok "check.sh:s steg \"Site build\" och commit-checked.sh --docs bygger genom site_build_checked, och inget annat skript kör build.mjs själv"
else
  fail "check.sh:s steg \"Site build\" och commit-checked.sh --docs bygger genom site_build_checked, och inget annat skript kör build.mjs själv" "${(F)own_builds}"
fi

print -- "Volymvakten (Tools/lib/require-volume.zsh): en volym under /Volumes som saknas ger ett rent stopp, status 74:"
# The work volume is a USB disk that has gone away for a moment. No real volume is unmounted here:
# a volume that is gone is a path under /Volumes that does not exist, and a folder left in
# /Volumes without a volume is simulated under build/ (FLIMMER_VOLUME_GUARD_ROOT).
GONE="/Volumes/flimmer-saknad-volym-$$"
VG="$ROOT/build/volume-guard-test.$$"; mkdir -p "$VG/mounts/work2"
if [[ -e "$GONE" ]]; then fail "provvolymen $GONE finns (väntade att den inte gjorde det)"; else
[[ "$(volume_guard_root /Volumes/disk/Projekt/x)" == /Volumes/disk && -z "$(volume_guard_root "$HOME/x")" && -z "$(volume_guard_root /tmp/x)" ]] \
  && ok "volymen för en sökväg är /Volumes/<namn>, och en sökväg utanför /Volumes har ingen" || fail "volymen för en sökväg är /Volumes/<namn>, och en sökväg utanför /Volumes har ingen"
expect "en sökväg på en volym som saknas: stopp med status 74, och vilken volym det gäller" 74 "volymen $GONE är inte monterad" volume_guard_check Prov "$GONE/rapporter/logg.txt"
expect "flera sökvägar: den saknade fälls också när de andra finns" 74 "är inte monterad" volume_guard_check Prov "$ROOT/build" "$GONE/tmp"
expect "sökvägar utanför /Volumes (och tomma) rörs inte" 0 "" volume_guard_check Prov /tmp/x "$HOME/x" ""
expect "require_volume avslutar skriptet med status 74" 74 "är inte monterad" zsh -c "source '$ROOT/Tools/lib/require-volume.zsh'; require_volume Prov '$GONE/x'; print -- fortsatte"
expect "en mapp som ligger kvar i /Volumes utan volym under sig: stopp" 74 "ingen monterad volym" \
  env FLIMMER_VOLUME_GUARD_ROOT="$VG/mounts" zsh -c "source '$ROOT/Tools/lib/require-volume.zsh'; volume_guard_check Prov '$VG/mounts/work2/x'"
if [[ -n "$(volume_guard_root "$ROOT")" ]]; then
  expect "repots egen volym är monterad och tar en skrivning: godkänd" 0 "" volume_guard_check Prov "$ROOT/build/finns/inte/än"
  [[ -z "$(command ls -A "$ROOT/build" | grep '^\.flimmer-volume-probe')" ]] && ok "… och provfilen är borttagen" || fail "… och provfilen är borttagen" "$(command ls -A "$ROOT/build" | grep '^\.flimmer-volume-probe')"
  mkdir -p "$VG/ro"; chmod 555 "$VG/ro"
  expect "en mapp på volymen som inte tar en skrivning: stopp" 74 "tar inte emot en skrivning" volume_guard_check Prov "$VG/ro/logg.txt"
  chmod 755 "$VG/ro"
fi
# The scripts themselves stop before they write or start anything.
expect "run-supervised.sh med TMPDIR på en volym som saknas: startar inte kommandot, status 74" 74 "är inte monterad" \
  env TMPDIR="$GONE/tmp" "$ROOT/Tools/run-supervised.sh" --timeout 5 -- touch "$VG/started"
[[ ! -e "$VG/started" ]] && ok "… och kommandot kördes inte" || fail "… och kommandot kördes inte"
CV="$VG/repo"
mkdir -p "$CV" && git -C "$CV" init -q && git -C "$CV" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m start
: > "$CV/.git/flimmer-sample-repo"
print -- "en ändring" > "$CV/a.txt"; print -- "meddelande" > "$CV/msg"
expect "commit-checked.sh med TMPDIR på en volym som saknas: ingen kontroll och ingen commit, status 74" 74 "är inte monterad" \
  env TMPDIR="$GONE/tmp" FLIMMER_COMMIT_REPO="$CV" FLIMMER_COMMIT_CHECK="touch '$VG/checked'" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid \
  "$ROOT/Tools/commit-checked.sh" "$CV/msg" a.txt
[[ ! -e "$VG/checked" && "$(git -C "$CV" rev-list --count HEAD)" == 1 && -z "$(git -C "$CV" diff --cached --name-only)" ]] \
  && ok "… och inget är varken kontrollerat, köat eller sparat" || fail "… och inget är varken kontrollerat, köat eller sparat" "$(git -C "$CV" status --short)"
expect "guest-copy.sh med kopians mapp på en volym som saknas: stopp, status 74" 74 "är inte monterad" \
  env FLIMMER_GUEST_OUT="$GONE/guest" "$ROOT/Tools/guest-copy.sh" --from "$VG/finns-inte.app"
missing=()
for script in check.sh commit-checked.sh test-server.sh live-server.sh run-supervised.sh guest-copy.sh test-scripts.sh \
              build-ffmpeg.sh build-sparkle.sh fetch-node.sh stage-local-server.sh embed-local-helper.sh release.sh preview-timing.sh bump-version.sh; do
  grep -q 'lib/require-volume.zsh" || exit 74' "$ROOT/Tools/$script" && grep -qE '(^|[ ;)])(require_volume|volume_guard_check) ' <(grep -v '^ *#' "$ROOT/Tools/$script") || missing+=($script)
done
(( ${#missing} == 0 )) && ok "varje skript som skriver i ett träd, en logg eller TMPDIR frågar vakten först" || fail "varje skript som skriver i ett träd, en logg eller TMPDIR frågar vakten först" "saknas i: $missing"
grep -q 'exec "${0:A:h:h}/Tools/guest-copy.sh"' "$ROOT/scripts/guest-copy.sh" && ok "scripts/guest-copy.sh går genom Tools/guest-copy.sh och dess vakt" || fail "scripts/guest-copy.sh går genom Tools/guest-copy.sh och dess vakt"
fi
chmod -R u+w "$VG" 2>/dev/null; rm -rf "$VG"

print -- "Lokala inställningar och inga absoluta sökvägar i spårade filer (Tools/lib/local-env.zsh, Tools/local.env):"
# The repository may become public: no tracked file names a home folder (/Users/<name>) or a
# volume (/Volumes/<name>). This Mac's own folders are in Tools/local.env (git-ignored) or the
# environment. The allow-list is of NAMES, not of files: the made-up homes and volumes of the
# examples and the tests (an example that names a real home is still caught).
HARD_USERS_ALLOWED=(a anna me someone x.flimmerproject)
HARD_VOLUMES_ALLOWED=(Data disk flimmer-saknad-volym- prov)
# hard_paths <repo>: each tracked file:line:match that names another home or volume than those.
hard_paths() {
  local line name
  git -C "$1" grep -n -o -I -E '/(Users|Volumes)/[A-Za-z0-9_.-]+' 2>/dev/null | while IFS= read -r line; do
    name=${line##*/}
    case "${line##*:}" in
      /Users/*)   (( ${HARD_USERS_ALLOWED[(Ie)$name]} )) || print -r -- "$line" ;;
      /Volumes/*) (( ${HARD_VOLUMES_ALLOWED[(Ie)$name]} )) || print -r -- "$line" ;;
    esac
  done
}
found=$(hard_paths "$ROOT")
[[ -z "$found" ]] && ok "ingen spårad fil nämner en hemkatalog eller en volym (utom testernas påhittade)" \
  || fail "ingen spårad fil nämner en hemkatalog eller en volym (utom testernas påhittade)" "${(j: | :)${(f)found}}"
LE=$(mktemp -d "${TMPDIR:-/tmp}/flimmer-local-env.XXXXXX")
git init -q "$LE/prov"
# The real home's name and a volume's are put together here, so that this file names neither.
# The tests' own volumes below are /Volumes/prov and names made from it ($V-…).
V=/Volumes/prov; OTHER=/Volumes/; OTHER+=arbete9
print -r -- "BUILD_LOCK=\${BUILD_LOCK_TOOL:-/Users/${HOME:t}/Projekt/delat/verktyg/with-build-lock.sh}" > "$LE/prov/a.sh"
print -r -- "BACKUPS=$OTHER/backups" > "$LE/prov/b.md"
print -r -- "ett exempel: /Users/me/flimmer och /System/Volumes/Data" > "$LE/prov/c.md"
print -r -- "$OTHER/ospårad" > "$LE/prov/ospårad.txt"
git -C "$LE/prov" add a.sh b.md c.md
found=$(hard_paths "$LE/prov")
[[ "$found" == *"a.sh:1:/Users/${HOME:t}"* && "$found" == *"b.md:1:$OTHER"* && "$found" != *c.md* && "$found" != *ospårad* ]] \
  && ok "… och regeln fäller hemkatalogen och en volym i spårade filer, inte de påhittade och inte en ospårad fil" \
  || fail "… och regeln fäller hemkatalogen och en volym i spårade filer, inte de påhittade och inte en ospårad fil" "fick: $found"
grep -qxF '/Tools/local.env' "$ROOT/.gitignore" && ok "Tools/local.env är git-ignorerad" || fail "Tools/local.env är git-ignorerad"
[[ -z "$(git -C "$ROOT" ls-files Tools/local.env)" ]] && ok "… och inte spårad" || fail "… och inte spårad"
# The library on its own, with a file of the tests (FLIMMER_LOCAL_ENV) and without one, and with
# the series' defaults of the tests (FLIMMER_SERIES_ENV, made-up folders) and without any.
LE_ENV=(env -u FLIMMER_LOCAL_ENV -u FLIMMER_SERIES_ENV -u FLIMMER_WORK_VOLUME -u FLIMMER_SCRATCH -u APPS_TOOLS -u SITE_BUILDER -u LIVE_BACKUPS -u LIVE_ACCOUNT_DIR)
le_show() { "${LE_ENV[@]}" "$@" zsh -c "source '$ROOT/Tools/lib/local-env.zsh'; print -r -- \"\$FLIMMER_WORK_VOLUME|\$FLIMMER_SCRATCH|\$LIVE_BACKUPS|\$LIVE_ACCOUNT_DIR|\$APPS_TOOLS|\$SITE_BUILDER\""; }
print -r -- "FLIMMER_WORK_VOLUME=$V" > "$LE/local.env"
print -r -- 'APPS_TOOLS_DEFAULT=$HOME/delat/verktyg
SITE_BUILDER_DEFAULT=$HOME/delat/sajt
FLIMMER_SCRATCH_FOLDER=rapporter' > "$LE/series.env"
LE_SERIES=(FLIMMER_SERIES_ENV="$LE/series.env")
[[ "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env")" == "$V|$V/rapporter|$V/backups|$V/rapporter/live|$HOME/delat/verktyg|$HOME/delat/sajt" ]] \
  && ok "med local.env: volymen ur filen, och scratch, backuper och kontomappen tas från den" || fail "med local.env: volymen ur filen, och resten tas från den" "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env")"
[[ "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/finns-inte.env")" == "||||$HOME/delat/verktyg|$HOME/delat/sajt" ]] \
  && ok "utan local.env: ingen volym och inga mappar på den, verktygen och sajtbygget ur seriens standardvärden" || fail "utan local.env: ingen volym och inga mappar på den" "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/finns-inte.env")"
[[ "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env" FLIMMER_WORK_VOLUME=$V-annan LIVE_BACKUPS=/b)" == "$V-annan|$V-annan/rapporter|/b|$V-annan/rapporter/live|"* ]] \
  && ok "miljön går före filen" || fail "miljön går före filen" "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env" FLIMMER_WORK_VOLUME=$V-annan LIVE_BACKUPS=/b)"
[[ "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env" FLIMMER_WORK_VOLUME=)" == "||||"* ]] \
  && ok "… också ett tomt värde: som om volymen inte vore satt" || fail "… också ett tomt värde" "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env" FLIMMER_WORK_VOLUME=)"
print -r -- "APPS_TOOLS=/egna/verktyg" >> "$LE/local.env"
[[ "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env")" == *"|/egna/verktyg|$HOME/delat/sajt" && "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env" APPS_TOOLS=)" == *"|$HOME/delat/verktyg|$HOME/delat/sajt" ]] \
  && ok "local.env går före seriens standardvärden, och ett tomt värde i miljön ger standardvärdet" || fail "local.env går före seriens standardvärden" "$(le_show $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env")"
print -r -- "FLIMMER_WORK_VOLUME=$V" > "$LE/local.env"
[[ "$(le_show FLIMMER_SERIES_ENV="$LE/finns-inte.env" FLIMMER_LOCAL_ENV="$LE/local.env")" == "$V||$V/backups|||" ]] \
  && ok "utan seriens standardvärden (som i det publika repot): ingen scratchmapp, inga verktyg och inget sajtbygge, backuperna på volymen" \
  || fail "utan seriens standardvärden: ingen scratchmapp, inga verktyg och inget sajtbygge" "$(le_show FLIMMER_SERIES_ENV="$LE/finns-inte.env" FLIMMER_LOCAL_ENV="$LE/local.env")"
[[ -f "$ROOT/Tools/series-folders.env" && "$("${LE_ENV[@]}" zsh -c "source '$ROOT/Tools/lib/local-env.zsh'; print -r -- \$LOCAL_ENV_SERIES_FILE")" == "$ROOT/Tools/series-folders.env" ]] \
  && ok "seriens standardvärden läses ur Tools/series-folders.env" || fail "seriens standardvärden läses ur Tools/series-folders.env"
# A worktree has no local.env of its own: the main checkout's is read; the tree's own wins.
mkdir -p "$LE/huvud/Tools/lib" && git init -q "$LE/huvud" && cp "$ROOT/Tools/lib/local-env.zsh" "$LE/huvud/Tools/lib/"
git -C "$LE/huvud" add Tools && git -C "$LE/huvud" -c user.name=t -c user.email=t@example.invalid commit -q -m start
print -r -- "FLIMMER_WORK_VOLUME=$V-huvudet" > "$LE/huvud/Tools/local.env"
git -C "$LE/huvud" worktree add -q -b gren "$LE/gren" 2>/dev/null
le_tree() { "${LE_ENV[@]}" zsh -c "source '$1/Tools/lib/local-env.zsh'; print -r -- \"\$FLIMMER_WORK_VOLUME \$LOCAL_ENV_FILE\""; }
[[ "$(le_tree "$LE/gren")" == "$V-huvudet ${LE:A}/huvud/Tools/local.env" ]] \
  && ok "en worktree utan egen local.env läser huvudutcheckningens" || fail "en worktree utan egen local.env läser huvudutcheckningens" "$(le_tree "$LE/gren")"
print -r -- "FLIMMER_WORK_VOLUME=$V-grenen" > "$LE/gren/Tools/local.env"
[[ "$(le_tree "$LE/gren")" == "$V-grenen ${LE:A}/gren/Tools/local.env" ]] \
  && ok "… och trädets egen går före" || fail "… och trädets egen går före" "$(le_tree "$LE/gren")"
# The scripts: the build lock from APPS_TOOLS (a fake lock that only says how it was called),
# from local.env and from the environment; live-server's folders from the volume, and a clear
# stop with status 78 where a command needs the volume and it is not set.
mkdir -p "$LE/verktyg"
print -r -- '#!/bin/zsh
print -r -- "låset: $1 $2 $3 $4 ${5:t}"' > "$LE/verktyg/with-build-lock.sh"; chmod +x "$LE/verktyg/with-build-lock.sh"
print -r -- "APPS_TOOLS=$LE/verktyg" > "$LE/verktyg.env"
# First the text: a script that does not take the lock from $APPS_TOOLS is never run below (it
# would take the sessions' real build lock, and then run for real).
missing=(); lockers=()
for script in ${ROOT}/Tools/*.sh(N.); do
  grep -q '^BUILD_LOCK=' "$script" || continue
  if [[ "$(grep -m1 -n 'lib/local-env.zsh"$' "$script" | cut -d: -f1)" -lt "$(grep -m1 -n '^BUILD_LOCK=' "$script" | cut -d: -f1)" ]] \
     && grep -qxF 'BUILD_LOCK=${BUILD_LOCK_TOOL:-$APPS_TOOLS/with-build-lock.sh}' "$script"; then lockers+=(${script:t}); else missing+=(${script:t}); fi
done
(( ${#missing} == 0 )) && ok "varje skript med bygglåset läser local.env först och tar låset ur \$APPS_TOOLS" || fail "varje skript med bygglåset läser local.env först och tar låset ur \$APPS_TOOLS (körs inte nedan)" "saknas i: $missing"
locked=()
for script in $lockers; do
  out=$("${LE_ENV[@]}" -u FLIMMER_BUILD_LOCK -u BUILD_LOCK_TOOL -u BUILD_LOCK_WAIT FLIMMER_LOCAL_ENV="$LE/verktyg.env" "$ROOT/Tools/$script" 2>&1)
  [[ "$out" == "låset: flimmer --wait 3600 -- $script" ]] || locked+=("$script: $out")
done
(( ${#lockers} == 6 && ${#locked} == 0 )) && ok "bygglåset tas från APPS_TOOLS i local.env, i alla sex skript som tar det" || fail "bygglåset tas från APPS_TOOLS i local.env, i alla sex skript som tar det" "körda: $lockers; fel: ${(j: | :)locked}"
if (( ${lockers[(Ie)check.sh]} )); then
  out=$("${LE_ENV[@]}" -u FLIMMER_BUILD_LOCK -u BUILD_LOCK_TOOL -u BUILD_LOCK_WAIT FLIMMER_LOCAL_ENV="$LE/finns-inte.env" APPS_TOOLS="$LE/verktyg" "$ROOT/Tools/check.sh" 2>&1)
  [[ "$out" == "låset: flimmer --wait 3600 -- check.sh" ]] && ok "… och från APPS_TOOLS i miljön, utan local.env" || fail "… och från APPS_TOOLS i miljön, utan local.env" "$out"
fi
live_dirs() { "${LE_ENV[@]}" "$@" zsh -c "LIVE_SERVER_FUNCTIONS_ONLY=1 source '$ROOT/Tools/live-server.sh'; print -r -- \"\$BACKUPS|\$ACCOUNT_DIR\""; }
[[ "$(live_dirs $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env")" == "$V/backups|$V/rapporter/live" ]] \
  && ok "live-server med local.env: backuperna och kontofilerna på volymen, som förut" || fail "live-server med local.env: backuperna och kontofilerna på volymen" "$(live_dirs $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env")"
[[ "$(live_dirs $LE_SERIES FLIMMER_LOCAL_ENV="$LE/local.env" LIVE_ACCOUNT_DIR=/k)" == "$V/backups|/k" ]] \
  && ok "… LIVE_ACCOUNT_DIR i miljön går före, som förut" || fail "… LIVE_ACCOUNT_DIR i miljön går före" "$(live_dirs FLIMMER_LOCAL_ENV="$LE/local.env" LIVE_ACCOUNT_DIR=/k)"
for cmd in db setup; do
  expect "live-server $cmd utan volym: stopp med status 78, och vilken inställning som saknas" 78 "LIVE_BACKUPS är inte satt" \
    "${LE_ENV[@]}" FLIMMER_LOCAL_ENV="$LE/finns-inte.env" LIVE="$LE/live" "$ROOT/Tools/live-server.sh" $cmd
done
expect "live-server account utan volym: stopp med status 78" 78 "LIVE_ACCOUNT_DIR är inte satt" \
  "${LE_ENV[@]}" FLIMMER_LOCAL_ENV="$LE/finns-inte.env" LIVE="$LE/live" "$ROOT/Tools/live-server.sh" account
[[ ! -e "$LE/live" ]] && ok "… och inget är skrivet" || fail "… och inget är skrivet" "$(command ls -A "$LE/live")"
expect "live-server status utan volym: går som förut (behöver den inte)" 0 "" \
  "${LE_ENV[@]}" FLIMMER_LOCAL_ENV="$LE/finns-inte.env" LIVE="$LE/live" "$ROOT/Tools/live-server.sh" status
[[ "$LE" == "${TMPDIR:-/tmp}"/flimmer-local-env.* ]] && rm -rf "$LE"

print -- "Bygglåset (seriens with-build-lock.sh i APPS_TOOLS):"
# Every script that builds or runs the tests (swift build/test, xcodebuild, make -j) takes the
# build lock around itself, as Tools/check.sh does, so that no build of Flimmer's runs beside
# another app's (Glimmer's finding, 2026-11-26). Comment lines and `xcodebuild -version` are not
# builds. builds_without_lock <dir> prints each such script under <dir>/Tools and <dir>/scripts.
builds_without_lock() {
  local dir=$1 f
  for f in ${dir}/Tools/**/*.(sh|zsh)(N.) ${dir}/scripts/**/*(N.); do
    grep -v '^[[:space:]]*#' "$f" | grep -v 'xcodebuild -version' \
      | grep -qE '(^|[[:space:];|&(`])(swift[[:space:]]+(test|build)([^[:alnum:]-]|$)|xcodebuild([[:space:]]|$)|make[[:space:]].*-j)' || continue
    grep -q 'exec "$BUILD_LOCK"' "$f" || print -r -- "${f#$dir/}"
  done
}
unlocked=( ${(f)"$(builds_without_lock "$ROOT")"} )
(( ${#unlocked} == 0 )) && ok "varje skript som bygger eller testar tar bygglåset själv" || fail "varje skript som bygger eller testar tar bygglåset själv" "saknas i: $unlocked"
BL=$(mktemp -d "${TMPDIR:-/tmp}/flimmer-buildlock.XXXXXX")
mkdir -p "$BL/Tools" "$BL/scripts"
print -r -- 'swift test --package-path Packages/SparkKit' > "$BL/Tools/unlocked.sh"
print -r -- '# swift build in a comment' > "$BL/Tools/comment.sh"
print -r -- 'echo "$(xcodebuild -version)"' > "$BL/Tools/version.sh"
print -r -- 'make -C "$WORK" -j8 ffmpeg' > "$BL/scripts/make-it"
{ print -r -- 'exec "$BUILD_LOCK" flimmer -- "${0:A}"'; print -r -- 'xcodebuild build'; } > "$BL/Tools/locked.sh"
found=( ${(f)"$(builds_without_lock "$BL")"} )
[[ "${(j: :)${(o)found}}" == "Tools/unlocked.sh scripts/make-it" ]] \
  && ok "… och regeln fäller ett bygge utan lås men inte en kommentar, -version eller ett skript med lås" \
  || fail "… och regeln fäller ett bygge utan lås men inte en kommentar, -version eller ett skript med lås" "fick: $found"
rm -rf "$BL"

print -- "Övervakad körning (Tools/run-supervised.sh):"
RS="$ROOT/Tools/run-supervised.sh"
# This run's own mark on every sleep it starts (its pid and a random number, in the sleep's length:
# `sleep 30071.<mark>`, so the length stays some 8 hours), so that a count of what is left sees only this run's processes, never
# another run's or anything else on the Mac. The inner shells read it from the environment.
export FLIMMER_TEST_MARK="$$$(( RANDOM % 9000 + 1000 ))"
left() { ps -axo command | grep -cE "^sleep ${1}\\.${FLIMMER_TEST_MARK}\$"; }   # an exact command line of this run's own
# Something else on the Mac with the same command line but without this run's mark (another run of
# these tests, or anything at all) is never counted as this run's.
sleep 30090 & OTHER=$!
sleep 0.3
[[ "$(left 30090)" == 0 ]] && ok "en främmande process med samma kommandorad men utan körningens märke räknas inte" \
  || fail "en främmande process med samma kommandorad men utan körningens märke räknas inte" "$(left 30090)"
kill $OTHER 2>/dev/null; wait $OTHER 2>/dev/null
expect "kommandots eget avslut förs vidare" 7 "" "$RS" --timeout 20 -- zsh -c 'exit 7'
expect "tidsgränsen: kommandot avslutas, status 124" 124 "time limit of 2s reached" "$RS" --timeout 2 -- zsh -c 'sleep 30071.$FLIMMER_TEST_MARK & sleep 30071.$FLIMMER_TEST_MARK'
sleep 1; [[ "$(left 30071)" == 0 ]] && ok "… och inget av det som kommandot startade är kvar" || fail "… och inget av det som kommandot startade är kvar" "$(left 30071) kvar"
# A watched process that goes away after two seconds (a stopped agent).
( sleep 2 ) & WATCHED=$!
expect "den bevakade processen försvinner: kommandot avslutas, status 125" 125 "is gone; ending the command" "$RS" --timeout 60 --watch $WATCHED -- zsh -c 'sleep 30072.$FLIMMER_TEST_MARK & sleep 30072.$FLIMMER_TEST_MARK'
sleep 1; [[ "$(left 30072)" == 0 ]] && ok "… och inget är kvar" || fail "… och inget är kvar" "$(left 30072) kvar"
expect "normalt slut: det kommandot lämnade i bakgrunden avslutas också" 0 "" "$RS" --timeout 20 -- zsh -c 'sleep 30073.$FLIMMER_TEST_MARK & exit 0'
sleep 1; [[ "$(left 30073)" == 0 ]] && ok "… inget är kvar" || fail "… inget är kvar" "$(left 30073) kvar"
expect "en bevakad process som inte finns: startar inte" 125 "not running; not starting" "$RS" --timeout 5 --watch 999999 -- zsh -c 'exit 0'
expect "utan tidsgräns: användningsfel" 64 "usage:" "$RS" -- zsh -c 'exit 0'
# Without --watch the parent is watched, ON PURPOSE: started in the background from a shell that
# ends half a second later, the command is ended and nothing is left; from one that ends at once
# (the parent is already launchd when the script reads it), it is not even started.
RSO="$ROOT/build/run-supervised-test.$$.out"
zsh -c "'$RS' --timeout 30 -- sleep 30074.$FLIMMER_TEST_MARK > '$RSO' 2>&1 & sleep 0.5"
for _ in {1..40}; do [[ -s "$RSO" ]] && break; sleep 0.25; done
sleep 1
[[ "$(<"$RSO")" == *"is gone; ending the command"* && "$(left 30074)" == 0 ]] \
  && ok "utan --watch, startat från ett kortlivat skal: kommandot avslutas (avsiktligt) och inget är kvar" \
  || fail "utan --watch, startat från ett kortlivat skal: kommandot avslutas (avsiktligt) och inget är kvar" "$(cat "$RSO" 2>&1); $(left 30074) kvar"
rm -f "$RSO"
zsh -c "'$RS' --timeout 30 -- sleep 30076.$FLIMMER_TEST_MARK > '$RSO' 2>&1 &"
for _ in {1..40}; do [[ -s "$RSO" ]] && break; sleep 0.25; done
sleep 1
[[ ( "$(<"$RSO")" == *"already gone"*"not starting"* || "$(<"$RSO")" == *"is gone; ending the command"* ) && "$(left 30076)" == 0 ]] \
  && ok "… från ett skal som slutar direkt: startar inte (föräldern är redan launchd) eller avslutas, och inget är kvar" \
  || fail "… från ett skal som slutar direkt: startar inte (föräldern är redan launchd) eller avslutas, och inget är kvar" "$(cat "$RSO" 2>&1); $(left 30076) kvar"
rm -f "$RSO"

print -- "Övervakad körning med gränser för swap och ledigt utrymme (Tools/run-supervised.sh), på injicerade tal:"
RL="$ROOT/build/run-supervised-limits.$$"; mkdir -p "$RL"
print -- 1000 > "$RL/swap"; print -- 50 > "$RL/free"
lim() { env FLIMMER_SUPERVISE_SWAP_MB="$RL/swap" FLIMMER_SUPERVISE_FREE_GB="$RL/free" FLIMMER_SUPERVISE_LOOK_SECONDS=1 "$RS" "$@"; }
print -- 23000 > "$RL/swap"
expect "swap över gränsen redan före start: startar inte, status 75" 75 "above 22000 MB; not starting" lim --timeout 20 --max-swap-mb 22000 -- touch "$RL/started"
[[ ! -e "$RL/started" ]] && ok "… och kommandot kördes inte" || fail "… och kommandot kördes inte"
print -- 1000 > "$RL/swap"
expect "under gränserna: kommandot körs och dess status förs vidare" 7 "" lim --timeout 20 --max-swap-mb 22000 --min-free-gb 6 -- zsh -c 'exit 7'
( sleep 2; print -- 23000 > "$RL/swap" ) &
expect "swap som stiger över gränsen under körningen: kommandot avslutas, status 75" 75 "above 22000 MB; ending the command" lim --timeout 60 --max-swap-mb 22000 -- zsh -c 'sleep 30077.$FLIMMER_TEST_MARK & sleep 30077.$FLIMMER_TEST_MARK'
sleep 1; [[ "$(left 30077)" == 0 ]] && ok "… och inget av det som kommandot startade är kvar" || fail "… och inget av det som kommandot startade är kvar" "$(left 30077) kvar"
print -- 1000 > "$RL/swap"
# The way the build lock runs its command: in a process group of its own under the command
# (the series' with-gui-lock.sh), with a child that ignores SIGTERM, as an npm that is busy. Its output
# goes to /dev/null so that a survivor fails the count below instead of holding this test's pipe open.
( sleep 2; print -- 3 > "$RL/free" ) &
expect "för lite ledigt utrymme under körningen: avslutas, status 75" 75 "below 6 GB; ending the command" \
  lim --timeout 60 --min-free-gb 6 -- zsh -c "/usr/bin/perl -e 'setpgrp(0,0); exec @ARGV' zsh -c 'print -- \$\$ > $RL/nested.pgid; trap \"\" TERM; sleep 30078.$FLIMMER_TEST_MARK & sleep 30078.$FLIMMER_TEST_MARK; wait' > /dev/null 2>&1 & sleep 30079.$FLIMMER_TEST_MARK"
sleep 1; if [[ "$(left 30078)" == 0 && "$(left 30079)" == 0 ]]; then
  ok "… också det som låg i en egen processgrupp och struntade i TERM är borta (KILL efter 3 s)"
else
  fail "… också det som låg i en egen processgrupp och struntade i TERM är borta (KILL efter 3 s)" "$(left 30078) + $(left 30079) kvar"
  # This test's own leftovers, by the group id the nested shell wrote (its pid, the group's leader).
  [[ "$(<"$RL/nested.pgid")" == <-> ]] && kill -KILL -- -"$(<"$RL/nested.pgid")" 2>/dev/null
fi
# A group id the guard saw in the tree once, whose members have all gone since, and which macOS
# has given to a group that is not the command's: here a group of this test's own, outside the
# command, handed to the guard as such (FLIMMER_SUPERVISE_TEST_STALE_GROUPS). It is left alone.
/usr/bin/perl -e 'setpgrp(0,0); exec @ARGV' sleep 30080.$FLIMMER_TEST_MARK & DECOY=$!
sleep 0.5
( sleep 2; print -- 23000 > "$RL/swap" ) &
expect "en grupp-id som inte längre är kommandots: lämnas, och det sägs" 75 "process group $DECOY is no longer the command's" \
  env FLIMMER_SUPERVISE_TEST_STALE_GROUPS=$DECOY FLIMMER_SUPERVISE_SWAP_MB="$RL/swap" FLIMMER_SUPERVISE_FREE_GB="$RL/free" FLIMMER_SUPERVISE_LOOK_SECONDS=1 \
  "$RS" --timeout 60 --max-swap-mb 22000 -- zsh -c 'sleep 30081.$FLIMMER_TEST_MARK & sleep 30081.$FLIMMER_TEST_MARK'
sleep 1
kill -0 $DECOY 2>/dev/null && ok "… den främmande gruppen lever, och kommandots är borta" || fail "… den främmande gruppen lever, och kommandots är borta" "gruppen $DECOY fick en signal"
[[ "$(left 30081)" == 0 ]] || fail "… kommandots egna är borta" "$(left 30081) kvar"
kill -KILL -- -$DECOY 2>/dev/null; wait $DECOY 2>/dev/null
print -- 1000 > "$RL/swap"
# The first look at the tree can come before the command has its own group, while it is still in
# the caller's. The caller's group is never taken for the command's, nor signalled: here it is
# recorded as such on purpose (FLIMMER_SUPERVISE_TEST_RECORD_OWN_GROUP), from a caller that runs
# in a group of its own, and the caller lives on to write its line after the stop.
( sleep 2; print -- 23000 > "$RL/swap" ) &
/usr/bin/perl -e 'setpgrp(0,0); exec @ARGV' zsh -c "FLIMMER_SUPERVISE_TEST_RECORD_OWN_GROUP=1 FLIMMER_SUPERVISE_SWAP_MB='$RL/swap' FLIMMER_SUPERVISE_FREE_GB='$RL/free' FLIMMER_SUPERVISE_LOOK_SECONDS=1 '$RS' --timeout 60 --max-swap-mb 22000 -- sleep 30086.$FLIMMER_TEST_MARK 2> '$RL/own.err'; print -- \$? > '$RL/own.rc'; print -- levde > '$RL/own.after'"
[[ "$(<"$RL/own.after" 2>/dev/null)" == levde && "$(<"$RL/own.rc")" == 75 && "$(<"$RL/own.err")" == *"this script's own or its caller's; never signalled"* && "$(left 30086)" == 0 ]] \
  && ok "anroparens egen processgrupp tas aldrig för kommandots och får ingen signal: anroparen lever vidare" \
  || fail "anroparens egen processgrupp tas aldrig för kommandots och får ingen signal: anroparen lever vidare" "after=$(<"$RL/own.after" 2>/dev/null) rc=$(<"$RL/own.rc" 2>/dev/null) err=$(<"$RL/own.err" 2>/dev/null) kvar=$(left 30086)"
print -- 1000 > "$RL/swap"
expect "en gräns som inte är ett heltal: användningsfel" 64 "usage:" "$RS" --timeout 5 --max-swap-mb mycket -- true
rm -rf "$RL"

print -- "Temporära mappar (Tools/lib/temp-guard.zsh), i en egen mapp i build/:"
source "$ROOT/Tools/lib/temp-guard.zsh"
GUARD="$ROOT/build/temp-guard-test.$$"
mkdir -p "$GUARD/tmp"
# "none": as if nothing else were running, whatever really is on this Mac right now.
guard() { FLIMMER_TEMP_GUARD_DIR="$GUARD/tmp" FLIMMER_TEMP_GUARD_OTHERS=none temp_guard_run "$@"; }
guard_busy() { FLIMMER_TEMP_GUARD_DIR="$GUARD/tmp" FLIMMER_TEMP_GUARD_OTHERS="123 swift-test (en annan körning)" temp_guard_run "$@"; }
expect "ett kommando som inte lämnar något: godkänt" 0 "0 flimmer-* entries" guard zsh -c 'mkdir "$FLIMMER_TEST_ROOT/x" && rmdir "$FLIMMER_TEST_ROOT/x"'
expect "körningen får en egen mapp, flimmer-test-<pid>-…, som finns under körningen" 0 "" guard zsh -c '[[ -d "$FLIMMER_TEST_ROOT" && "${FLIMMER_TEST_ROOT:t}" == flimmer-test-[0-9]*-?????? ]]'
expect "något kvar i körningens mapp: fel, och det som låg kvar nämns" 1 "  kvar-efter-testet" guard zsh -c 'mkdir "$FLIMMER_TEST_ROOT/kvar-efter-testet"'
[[ -z "$(ls -A "$GUARD/tmp")" ]] && ok "körningens mapp är borttagen även då" || fail "körningens mapp är borttagen även då" "$(ls -A "$GUARD/tmp")"
expect "en ny flimmer-mapp bredvid körningens mapp: fel, och den nämns" 1 "  flimmer-kvar-utanfor" guard zsh -c 'mkdir "${FLIMMER_TEST_ROOT:h}/flimmer-kvar-utanfor"'
expect "samma mapp fanns redan före nästa körning: inget fel för den" 0 "1 flimmer-* entries" guard true
expect "en annan körnings mapp (flimmer-test-<annat pid>-…) räknas inte" 0 "" guard zsh -c 'mkdir "${FLIMMER_TEST_ROOT:h}/flimmer-test-1-abcdef"'
expect "en mapp som skapas och tas bort under körningen räknas inte" 0 "" guard zsh -c 'mkdir "${FLIMMER_TEST_ROOT:h}/flimmer-tillfallig" && rmdir "${FLIMMER_TEST_ROOT:h}/flimmer-tillfallig"'
expect "kommandots eget fel förs vidare" 3 "" guard zsh -c 'exit 3'
expect "en ny flimmer-mapp medan något annat körde: varning som nämner mappen och det andra, inget fel" 0 "WARNING (not a failure)" guard_busy zsh -c 'mkdir "${FLIMMER_TEST_ROOT:h}/flimmer-kvar-andras"'
expect "… och varningen namnger det som körde" 0 "123 swift-test (en annan körning)" guard_busy zsh -c 'mkdir "${FLIMMER_TEST_ROOT:h}/flimmer-kvar-andras-2"'
expect "något kvar i körningens EGEN mapp är fel även när något annat körde" 1 "  kvar-i-egen-mapp" guard_busy zsh -c 'mkdir "$FLIMMER_TEST_ROOT/kvar-i-egen-mapp"'
expect "inget test i SparkKit namnger den temporära mappen själv" 0 "" temp_guard_sources "$ROOT"
mkdir -p "$GUARD/repo/Packages/SparkKit/Tests/SparkKitTests"
print -- 'let dir = FileManager.default.temporaryDirectory.appendingPathComponent("x")' > "$GUARD/repo/Packages/SparkKit/Tests/SparkKitTests/BadTests.swift"
print -- 'private func temporaryDirectory() -> URL { TestTemp.root }\nlet d = temporaryDirectory()' > "$GUARD/repo/Packages/SparkKit/Tests/SparkKitTests/GoodTests.swift"
expect "ett test som gör det: fel, med fil och rad" 1 "BadTests.swift:1" temp_guard_sources "$GUARD/repo"
rm -f "$GUARD/repo/Packages/SparkKit/Tests/SparkKitTests/BadTests.swift"
expect "en egen funktion som heter temporaryDirectory() är inte den temporära mappen" 0 "" temp_guard_sources "$GUARD/repo"
rm -rf "$GUARD"

print -- "Bredden i SparkKits enhetskörning (Tools/lib/test-width.zsh, stallmätningen punkt 5):"
# width <value or "unset">: the arguments test_width_args gives, or its status and message.
width() {
  local v=$1
  if [[ $v == unset ]]; then zsh -c "unset FLIMMER_TEST_WIDTH; source '$ROOT/Tools/lib/test-width.zsh'; test_width_args && print -r -- \"[\${TEST_WIDTH_ARGS[*]}] \$TEST_WIDTH_NOTE\""
  else FLIMMER_TEST_WIDTH=$v zsh -c "source '$ROOT/Tools/lib/test-width.zsh'; test_width_args && print -r -- \"[\${TEST_WIDTH_ARGS[*]}] \$TEST_WIDTH_NOTE\""; fi
}
[[ "$(width unset)" == "[--experimental-maximum-parallelization-width 8] "* ]] && ok "utan FLIMMER_TEST_WIDTH: högst 8 åt gången" || fail "utan FLIMMER_TEST_WIDTH: högst 8 åt gången" "$(width unset 2>&1)"
[[ "$(width "")" == "[--experimental-maximum-parallelization-width 8] "* ]] && ok "… och likaså med en tom FLIMMER_TEST_WIDTH" || fail "… och likaså med en tom FLIMMER_TEST_WIDTH" "$(width "" 2>&1)"
[[ "$(width 4)" == "[--experimental-maximum-parallelization-width 4] bredd: högst 4 tester"* ]] && ok "FLIMMER_TEST_WIDTH=4: högst 4, och sammanfattningen säger det" || fail "FLIMMER_TEST_WIDTH=4: högst 4, och sammanfattningen säger det" "$(width 4 2>&1)"
[[ "$(width 08)" == "[--experimental-maximum-parallelization-width 8] "* ]] && ok "FLIMMER_TEST_WIDTH=08 är 8" || fail "FLIMMER_TEST_WIDTH=08 är 8" "$(width 08 2>&1)"
[[ "$(width 0)" == "[] bredd: ingen gräns (FLIMMER_TEST_WIDTH=0)" ]] && ok "FLIMMER_TEST_WIDTH=0: ingen gräns, inget argument, och sammanfattningen säger det" || fail "FLIMMER_TEST_WIDTH=0: ingen gräns, inget argument, och sammanfattningen säger det" "$(width 0 2>&1)"
expect "FLIMMER_TEST_WIDTH=åtta: användningsfel, ingen körning utan gräns" 64 "måste vara ett heltal" width åtta
expect "FLIMMER_TEST_WIDTH=-1: användningsfel" 64 "måste vara ett heltal" width -1
# The gate's unit run passes the width: every line of check.sh (outside comments) that runs the
# SparkKit unit tests (`swift test --package-path Packages/SparkKit` without --filter; the live
# suites are filtered) gives it TEST_WIDTH_ARGS, after check.sh has sourced the library and asked
# it. commit-checked.sh runs its check through check.sh, in the targeted gate and at --merge and --full.
cs_code=$(grep -v '^[[:space:]]*#' "$ROOT/Tools/check.sh")
unit_runs=( ${(f)"$(print -r -- "$cs_code" | grep -F 'swift test --package-path Packages/SparkKit' | grep -vF -- '--filter')"} )
unwidthed=( ${(f)"$(print -rl -- "${unit_runs[@]}" | grep -vF '"${TEST_WIDTH_ARGS[@]}"')"} )
if (( ${#unit_runs} >= 1 && ${#unwidthed} == 0 )) && print -r -- "$cs_code" | grep -qF 'source "$ROOT/Tools/lib/test-width.zsh"' \
   && print -r -- "$cs_code" | grep -qE '^[[:space:]]*test_width_args \|\| exit 64'; then
  ok "grindens enhetskörning (Tools/check.sh) får bredden från Tools/lib/test-width.zsh"
else
  fail "grindens enhetskörning (Tools/check.sh) får bredden från Tools/lib/test-width.zsh" "körningar: ${#unit_runs}; utan bredd: ${unwidthed[*]:-inga}"
fi
# Every library check.sh sources is one of the gate's own files (Tools/lib/gate-scope.zsh): a
# change to it runs everything.
source "$ROOT/Tools/lib/gate-scope.zsh"
not_own=()
for lib in ${(f)"$(print -r -- "$cs_code" | grep -oE 'source "(\$ROOT/Tools|\$\{0:A:h\})/lib/[a-z-]+\.zsh"' | sed -E 's#source "(\$ROOT/Tools|\$\{0:A:h\})/#Tools/#; s|"$||')"}; do
  (( ${GATE_SCOPE_OWN[(Ie)$lib]} )) || not_own+=($lib)
done
(( ${#not_own} == 0 )) && ok "varje bibliotek som check.sh läser in är grindens eget (hela kontrollen när det ändras)" || fail "varje bibliotek som check.sh läser in är grindens eget (hela kontrollen när det ändras)" "saknas i GATE_SCOPE_OWN: $not_own"

print -- "Inga raderingar i den riktiga appens behållare (Tools/lib/container-guard.zsh), på provfiler:"
source "$ROOT/Tools/lib/container-guard.zsh"
expect "inget skript, UI-test eller SparkKit-test raderar i com.brattoo.flimmer eller .debug, eller i användarens Library" 0 "" container_deletes "$ROOT"
CG="$ROOT/build/container-guard-test.$$"; mkdir -p "$CG/Tools" "$CG/UITests"
# Built from pieces, so that this file never holds the lines it plants.
CGID="com.brattoo.flim""mer"; CGLIB="Lib""rary"
print -r -- "rm -rf ~/$CGLIB/Containers/$CGID.debug" > "$CG/Tools/bad-container.sh"
print -r -- "defaults delete $CGID" > "$CG/Tools/bad-defaults.sh"
print -r -- "find \"\$HOME/$CGLIB/Caches/$CGID\" -delete" > "$CG/Tools/bad-find.sh"
print -r -- "rm -rf \"\$HOME/$CGLIB/Application Support/Flimmer\"" > "$CG/Tools/bad-support.sh"
print -r -- "try FileManager.default.removeItem(at: home.appendingPathComponent(\"$CGLIB/Containers/$CGID.debug\"))" > "$CG/UITests/BadTests.swift"
expect "en radering i Debug-byggets behållare fälls, med fil och rad" 1 "Tools/bad-container.sh:1" container_deletes "$CG"
expect "… defaults delete för appens id fälls" 1 "Tools/bad-defaults.sh:1" container_deletes "$CG"
expect "… find -delete i appens cache fälls" 1 "Tools/bad-find.sh:1" container_deletes "$CG"
expect "… en radering i Application Support via \$HOME fälls" 1 "Tools/bad-support.sh:1" container_deletes "$CG"
expect "… removeItem i ett UI-test fälls" 1 "UITests/BadTests.swift:1" container_deletes "$CG"
rm -f "$CG/Tools/"bad-*.sh "$CG/UITests/BadTests.swift"
print -r -- "rm -rf ~/$CGLIB/Containers/$CGID.debug.guest" > "$CG/Tools/guest.sh"
print -r -- "# rm -rf ~/$CGLIB/Containers/$CGID" > "$CG/Tools/comment.sh"
print -r -- "rm -rf \"\$ROOT/build/x\"" > "$CG/Tools/own-build.sh"
expect "gästkopians behållare, en kommentar och repots egen build/ fälls inte" 0 "" container_deletes "$CG"
rm -rf "$CG"

print -- "Releasevakten för UI-testinloggningen (Tools/lib/release-guard.zsh), på provfiler:"
# Sample "binaries": bytes with strings between NULs, as `strings` finds them in a Mach-O.
RG="$ROOT/build/release-guard-test.$$"
mkdir -p "$RG"
sample() { local file=$1; shift; : > "$file"; local s; for s in "$@"; do printf '\x01\x02\x00%s\x00\xff\xfe' "$s" >> "$file"; done; }
sample "$RG/app-release" "Flimmer" "com.brattoo.flimmer" "uiTestLaunch"
sample "$RG/kit-release" "SparkKit" "-uiTestServer" "uiTestLaunch" "Uppdateringar är avstängda när Flimmer körs av tester"
sample "$RG/app-debug" "Flimmer" "SPARK_UITEST_EMAIL" "SPARK_UITEST_PASSWORD" "-uiTestServer" "7Flimmer12UITestLaunchV"
sample "$RG/kit-with-login" "SparkKit" "-uiTestServer" "SPARK_UITEST_PASSWORD"
sample "$RG/app-help-text" "Flimmer" "Start with -uiTestServer <url> to sign in"
sample "$RG/app-argument-twice" "Flimmer" "-uiTestServer" "-uiTestServer"
sample "$RG/app-other-case" "Flimmer" "-uitestserver" "spark_uitest_email"
sample "$RG/app-argument-only-in-app" "Flimmer" "-uiTestServer"
expect "ett Release-bygge (SparkKit har bara strängen -uiTestServer, UpdatePolicy): godkänt" 1 "" \
  uitest_login_traces "$RG/app-release" "$RG/kit-release"
expect "ett Debug-bygge av appen: vägras, och variablerna som inloggningen läser namnges" 0 "SPARK_UITEST_EMAIL" \
  uitest_login_traces "$RG/app-debug" "$RG/kit-release"
expect "… liksom inloggningens typ" 0 "UITestLaunch" uitest_login_traces "$RG/app-debug" "$RG/kit-release"
[[ "$(uitest_login_traces "$RG/app-debug" "$RG/kit-release" | grep -cxF -- '-uiTestServer')" == 0 ]] \
  && ok "den undantagna strängen räknas inte upp bland fynden" || fail "den undantagna strängen räknas inte upp bland fynden"
expect "inloggningen i SparkKit i stället för i appen: vägras (båda binärerna gås igenom)" 0 "SPARK_UITEST_PASSWORD" \
  uitest_login_traces "$RG/app-release" "$RG/kit-with-login"
expect "argumentets namn inuti en längre sträng är inte undantaget" 0 "Start with -uiTestServer <url>" \
  uitest_login_traces "$RG/app-help-text" "$RG/kit-release"
# A big binary: `strings` over it prints far more than a pipe holds, which is where a reader that
# quits at the first hit (grep -q under pipefail) makes the pipeline fail and a guard read
# "not there" about text that is there. The string is planted at the start and at the end.
head -c 8000000 /dev/urandom > "$RG/app-big"
cp "$RG/app-big" "$RG/app-big-early"; printf '\0SPARK_UITEST_EMAIL\0' | dd of="$RG/app-big-early" bs=1 seek=1000 conv=notrunc 2>/dev/null
cp "$RG/app-big" "$RG/app-big-late"; printf '\0SPARK_UITEST_EMAIL\0' | dd of="$RG/app-big-late" bs=1 seek=7900000 conv=notrunc 2>/dev/null
expect "en stor binär (8 MB) med strängen i början: vägras" 0 "SPARK_UITEST_EMAIL" uitest_login_traces "$RG/app-big-early" "$RG/kit-release"
expect "en stor binär med strängen i slutet: vägras" 0 "SPARK_UITEST_EMAIL" uitest_login_traces "$RG/app-big-late" "$RG/kit-release"
expect "samma stora binär utan strängen: godkänd" 1 "" uitest_login_traces "$RG/app-big" "$RG/kit-release"
expect "undantaget gäller exakt den strängen, var den än står och hur många gånger" 1 "" \
  uitest_login_traces "$RG/app-argument-twice" "$RG/app-argument-only-in-app"
expect "andra skiftlägen är andra strängar: inget fynd" 1 "" uitest_login_traces "$RG/app-other-case" "$RG/kit-release"
expect "en binär som saknas är ett fel, inte ”inget hittat”" 2 "kan inte läsa" \
  uitest_login_traces "$RG/app-release" "$RG/finns-inte"
# An app bundle: everything in Contents/MacOS is gone through, not only the binary named Flimmer
# (a Debug build keeps the app's code in Flimmer.debug.dylib beside it).
bundle() {   # bundle <name> <strings of Flimmer> -- <strings of the dylib, or none> -- <strings of SparkKit>
  local app="$RG/$1.app"; shift
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks/SparkKit.framework/Versions/A"
  local -a main dylib kit; local part=main
  for arg in "$@"; do
    if [[ "$arg" == -- ]]; then [[ $part == main ]] && part=dylib || part=kit; continue; fi
    case $part in main) main+=("$arg") ;; dylib) dylib+=("$arg") ;; kit) kit+=("$arg") ;; esac
  done
  sample "$app/Contents/MacOS/Flimmer" "${main[@]}"
  (( ${#dylib} )) && sample "$app/Contents/MacOS/Flimmer.debug.dylib" "${dylib[@]}"
  sample "$app/Contents/Frameworks/SparkKit.framework/Versions/A/SparkKit" "${kit[@]}"
}
bundle release "Flimmer" -- -- "SparkKit" "-uiTestServer"
bundle debug "Flimmer" -- "SPARK_UITEST_EMAIL" "-uiTestServer" "UITestLaunch" -- "SparkKit" "-uiTestServer"
bundle no-kit "Flimmer" -- -- "SparkKit"; rm "$RG/no-kit.app/Contents/Frameworks/SparkKit.framework/Versions/A/SparkKit"
expect "en Release-app (bunt): godkänd" 1 "" uitest_login_traces_in_app "$RG/release.app"
expect "en Debug-app, där koden ligger i Flimmer.debug.dylib och inte i Flimmer: vägras" 0 "SPARK_UITEST_EMAIL" \
  uitest_login_traces_in_app "$RG/debug.app"
expect "… medan bara binären Flimmer och SparkKit ur samma Debug-app inte visar något (därför hela Contents/MacOS)" 1 "" \
  uitest_login_traces "$RG/debug.app/Contents/MacOS/Flimmer" "$RG/debug.app/Contents/Frameworks/SparkKit.framework/Versions/A/SparkKit"
expect "en app utan SparkKit-binär är ett fel" 2 "kan inte läsa" uitest_login_traces_in_app "$RG/no-kit.app"
expect "en mapp som inte är en app är ett fel" 2 "kan inte läsa" uitest_login_traces_in_app "$RG/finns-inte.app"

print -- "De två andra releasevakterna läser samma binärer (allt i Contents/MacOS och SparkKit):"
# The agent API's debug operations and the trial switch, in each of the three places code can be.
bundle debugops-main "Flimmer" "/api/v1/debug/dropFiles" -- -- "SparkKit" "-uiTestServer"
bundle debugops-dylib "Flimmer" -- "debug.playback" "Flimmer" -- "SparkKit" "-uiTestServer"
bundle debugops-kit "Flimmer" -- -- "SparkKit" "debug.siblingRoundTrip"
bundle hidden-main "Flimmer" "FLIMMER_ENABLE_HIDDEN" -- -- "SparkKit"
bundle hidden-dylib "Flimmer" -- "-enableHidden visar dolda vägar" -- "SparkKit"
bundle hidden-kit "Flimmer" -- -- "SparkKit" "FLIMMER_ENABLE_HIDDEN"
bundle lookalike "Flimmer" "debugPlayback" "/api/v1/debugger" "enablehidden" "flimmer_enable_hidden" -- -- "SparkKit" "debug_dropFiles"
expect "debug-operationerna: en Release-app är godkänd" 1 "" debug_operation_traces_in_app "$RG/release.app"
expect "debug-operationerna i binären Flimmer: vägras, med sökvägen" 0 "/api/v1/debug/dropFiles" debug_operation_traces_in_app "$RG/debugops-main.app"
expect "debug-operationerna i Flimmer.debug.dylib (ett Debug-bygge): vägras" 0 "debug.playback" debug_operation_traces_in_app "$RG/debugops-dylib.app"
expect "… där bara Flimmer och SparkKit, som vakten läste förut, inte visar något" 1 "" \
  debug_operation_traces "$RG/debugops-dylib.app/Contents/MacOS/Flimmer" "$RG/debugops-dylib.app/Contents/Frameworks/SparkKit.framework/Versions/A/SparkKit"
expect "debug-operationerna i SparkKit: vägras" 0 "debug.siblingRoundTrip" debug_operation_traces_in_app "$RG/debugops-kit.app"
expect "provbrytaren: en Release-app är godkänd" 1 "" hidden_switch_traces_in_app "$RG/release.app"
expect "provbrytaren i binären Flimmer: vägras" 0 "FLIMMER_ENABLE_HIDDEN" hidden_switch_traces_in_app "$RG/hidden-main.app"
expect "provbrytaren i Flimmer.debug.dylib (ett Debug-bygge): vägras" 0 "enableHidden" hidden_switch_traces_in_app "$RG/hidden-dylib.app"
expect "… där bara Flimmer och SparkKit, som vakten läste förut, inte visar något" 1 "" \
  hidden_switch_traces "$RG/hidden-dylib.app/Contents/MacOS/Flimmer" "$RG/hidden-dylib.app/Contents/Frameworks/SparkKit.framework/Versions/A/SparkKit"
expect "provbrytaren i SparkKit: vägras" 0 "FLIMMER_ENABLE_HIDDEN" hidden_switch_traces_in_app "$RG/hidden-kit.app"
expect "liknande strängar är inte fynd, för någon av de två" 1 "" debug_operation_traces_in_app "$RG/lookalike.app"
expect "liknande strängar är inte fynd (provbrytaren)" 1 "" hidden_switch_traces_in_app "$RG/lookalike.app"
expect "en vakt utan undantag undantar inget: -uiTestServer är inget fynd för debug-vakten, och inget skydd heller" 1 "" debug_operation_traces_in_app "$RG/release.app"
expect "en app utan SparkKit-binär är ett fel för båda" 2 "kan inte läsa" debug_operation_traces_in_app "$RG/no-kit.app"
expect "… och för provbrytaren" 2 "kan inte läsa" hidden_switch_traces_in_app "$RG/no-kit.app"
# The keychain switch (`-ai.noKeychain`, Debug only).
bundle nokeychain-kit "Flimmer" -- -- "SparkKit" "ai.noKeychain"
bundle nokeychain-log "Flimmer" -- "the keychain is not used in this run: secrets are kept in memory" -- "SparkKit" "-uiTestServer"
bundle nokeychain-lookalike "Flimmer" "nokeychain" "KeychainTokenStore" "no keychain" -- -- "SparkKit" "keychainService"
expect "nyckelringsväxeln: en Release-app är godkänd" 1 "" keychain_switch_traces_in_app "$RG/release.app"
expect "nyckelringsväxeln i SparkKit: vägras, med namnet" 0 "ai.noKeychain" keychain_switch_traces_in_app "$RG/nokeychain-kit.app"
expect "nyckelringsväxelns loggrad i Flimmer.debug.dylib: vägras" 0 "the keychain is not used" keychain_switch_traces_in_app "$RG/nokeychain-log.app"
expect "liknande strängar är inte fynd (nyckelringsväxeln)" 1 "" keychain_switch_traces_in_app "$RG/nokeychain-lookalike.app"
expect "… och en app utan SparkKit-binär är ett fel" 2 "kan inte läsa" keychain_switch_traces_in_app "$RG/no-kit.app"
expect "alla fyra: bara nyckelringsväxeln räcker för att vägra" 1 "nyckelringsväxeln" release_guards "$RG/nokeychain-kit.app"
# The injected model catalog (-debugModelCatalog): the argument's name, or the Debug block's log line.
bundle catalog-kit "Flimmer" -- -- "SparkKit" "debugModelCatalog"
bundle catalog-log "Flimmer" -- "the model catalog is injected in this run (3 image, 2 video models): nothing paid reaches the server" -- "SparkKit" "-uiTestServer"
bundle catalog-lookalike "Flimmer" "ModelCatalog" "modelCatalog(workspaceId:)" "the model catalog" -- -- "SparkKit" "DebugModelCatalogue"
expect "modellkatalogsväxeln: en Release-app är godkänd" 1 "" model_catalog_switch_traces_in_app "$RG/release.app"
expect "modellkatalogsväxeln i SparkKit: vägras, med namnet" 0 "debugModelCatalog" model_catalog_switch_traces_in_app "$RG/catalog-kit.app"
expect "modellkatalogsväxelns loggrad i Flimmer.debug.dylib: vägras" 0 "the model catalog is injected" model_catalog_switch_traces_in_app "$RG/catalog-log.app"
expect "liknande strängar är inte fynd (modellkatalogen)" 1 "" model_catalog_switch_traces_in_app "$RG/catalog-lookalike.app"
expect "alla fem: bara modellkatalogsväxeln räcker för att vägra" 1 "den injicerade modellkatalogen" release_guards "$RG/catalog-kit.app"
# The status gallery (-debugStatusGallery YES): the argument's name, the type's, or the Debug block's log line.
bundle gallery-main "Flimmer" "debugStatusGallery" -- -- "SparkKit" "-uiTestServer"
bundle gallery-log "Flimmer" -- "the status gallery is shown in this run instead of the app's own window" -- "SparkKit" "-uiTestServer"
bundle gallery-type "Flimmer" -- "5Spark18DebugStatusGalleryO" -- "SparkKit" "-uiTestServer"
bundle gallery-lookalike "Flimmer" "statusGallery.title" "StatusKind" "the status gallery" "debugStatus" -- -- "SparkKit" "StatusGallery"
expect "statusgalleriet: en Release-app är godkänd" 1 "" status_gallery_switch_traces_in_app "$RG/release.app"
expect "statusgalleriets växel i Flimmer: vägras, med namnet" 0 "debugStatusGallery" status_gallery_switch_traces_in_app "$RG/gallery-main.app"
expect "statusgalleriets loggrad i Flimmer.debug.dylib: vägras" 0 "the status gallery is shown" status_gallery_switch_traces_in_app "$RG/gallery-log.app"
expect "statusgalleriets typ i Flimmer.debug.dylib: vägras" 0 "DebugStatusGallery" status_gallery_switch_traces_in_app "$RG/gallery-type.app"
expect "liknande strängar är inte fynd (statusgalleriet)" 1 "" status_gallery_switch_traces_in_app "$RG/gallery-lookalike.app"
expect "alla sex: bara statusgalleriet räcker för att vägra" 1 "statusgalleriet (-debugStatusGallery)" release_guards "$RG/gallery-main.app"
# Saving and opening without a panel (-debugSaveName, -debugOpenName): the arguments' names, the types', the folder's.
bundle save-main "Flimmer" "debugSaveName" -- -- "SparkKit" "-uiTestServer"
bundle save-open "Flimmer" -- "debugOpenName" -- "SparkKit" "-uiTestServer"
bundle save-kit "Flimmer" -- -- "SparkKit" "8SparkKit14DebugFileNamesO"
bundle save-panel "Flimmer" -- "5Spark14DebugFilePanelO" -- "SparkKit" "-uiTestServer"
bundle save-folder "Flimmer" -- "/Data/tmp/debug-save/" -- "SparkKit" "-uiTestServer"
bundle save-lookalike "Flimmer" "chosenURL" "NSSavePanel" "debugSave" "saveName" "debug save" -- -- "SparkKit" "FileNames"
expect "sparandet utan panel: en Release-app är godkänd" 1 "" debug_save_switch_traces_in_app "$RG/release.app"
expect "sparandets växel i Flimmer: vägras, med namnet" 0 "debugSaveName" debug_save_switch_traces_in_app "$RG/save-main.app"
expect "öppnandets växel i Flimmer.debug.dylib: vägras" 0 "debugOpenName" debug_save_switch_traces_in_app "$RG/save-open.app"
expect "sparandets typ i SparkKit: vägras" 0 "DebugFileNames" debug_save_switch_traces_in_app "$RG/save-kit.app"
expect "panelens typ i Flimmer.debug.dylib: vägras" 0 "DebugFilePanel" debug_save_switch_traces_in_app "$RG/save-panel.app"
expect "mappens namn i Flimmer.debug.dylib: vägras" 0 "debug-save" debug_save_switch_traces_in_app "$RG/save-folder.app"
expect "liknande strängar är inte fynd (sparandet utan panel)" 1 "" debug_save_switch_traces_in_app "$RG/save-lookalike.app"
expect "alla sju: bara sparandet utan panel räcker för att vägra" 1 "sparandet utan panel (-debugSaveName, -debugOpenName)" release_guards "$RG/save-main.app"
# All of them together, as Tools/release.sh runs them.
expect "alla tre på en Release-app: får släppas" 0 "" release_guards "$RG/release.app"
expect "alla tre på en Debug-app: vägras för inloggningen" 1 "UI-testinloggningen" release_guards "$RG/debug.app"
bundle debug-all "Flimmer" -- "SPARK_UITEST_EMAIL" "debug.dropFiles" "FLIMMER_ENABLE_HIDDEN" -- "SparkKit" "-uiTestServer"
for what in "UI-testinloggningen" "debug-operationer" "provbrytaren"; do
  expect "alla tre på ett Debug-bygge med allt i dylib:en: var och en säger sitt ($what)" 1 "$what" release_guards "$RG/debug-all.app"
done
expect "alla tre: bara debug-operationerna räcker för att vägra" 1 "agent-API:ts debug-operationer" release_guards "$RG/debugops-dylib.app"
expect "alla tre: bara provbrytaren räcker för att vägra" 1 "provbrytaren" release_guards "$RG/hidden-dylib.app"
expect "alla tre: en app vars binärer inte går att läsa får inte släppas" 1 "Kunde inte kontrollera" release_guards "$RG/no-kit.app"
rm -rf "$RG"

print -- "\nProvserverns testkonto (Tools/live-server.sh account), de delar som inte behöver en server:"
LA="$ROOT/build/live-account-test.$$"
rm -rf "$LA"; mkdir -p "$LA"
live_fn() { zsh -c "LIVE_SERVER_FUNCTIONS_ONLY=1 LIVE_ACCOUNT_DIR='$LA' source '$ROOT/Tools/live-server.sh'; $1"; }
U1=11111111-2222-4333-8444-555555555555; U2=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee; U3=99999999-8888-4777-8666-555555555555
print -r -- '{"email":"prov@example.test","userId":"'$U1'","tokens":{"accessToken":"GAMMAL-HEMLIG-TOKEN","refreshToken":"GAMMAL-REFRESH"},"liveProject":"'$U3'","ownWorkspace":"'$U2'"}' > "$LA/account.json"
print -r -- 'ett-påhittat-lösenord-123' > "$LA/account-password.txt"
expect "ett fält ur kontofilen: projektets id" 0 "$U3" live_fn "account_field '$LA/account.json' liveProject"
expect "ett fält som saknas är tomt, inget fel" 0 "" live_fn "account_field '$LA/account.json' finnsInte"
expect "token läses aldrig ut ur kontofilen" 64 "is not read out" live_fn "account_field '$LA/account.json' tokens"
[[ "$(live_fn "account_field '$LA/account.json' accessToken" 2>&1)" != *HEMLIG* ]] && ok "… och inget hemligt skrivs" || fail "… och inget hemligt skrivs"
BODY=$(live_fn "account_body '$LA/account.json' '$LA/account-password.txt' 'Livepass Test'")
[[ "$BODY" == *'"email": "prov@example.test"'* && "$BODY" == *'"name": "Livepass Test"'* && "$BODY" == *'ett-p'*'123'* && "$BODY" != *TOKEN* ]] \
  && ok "registreringens kropp har e-post, lösenord och namn, inga token" || fail "registreringens kropp har e-post, lösenord och namn, inga token"
[[ "$(live_fn "account_body '$LA/account.json' '$LA/account-password.txt'")" != *'"name"'* ]] && ok "inloggningens kropp har inget namn" || fail "inloggningens kropp har inget namn"
print -r -- 'kort' > "$LA/short.txt"
expect "ett för kort lösenord skickas aldrig" 3 "" live_fn "account_body '$LA/account.json' '$LA/short.txt' x"
SQL=$(live_fn "account_member_sql $U2 $U1 $U3")
[[ "$SQL" == *"insert into workspace_members (workspace_id, user_id, role) select '$U2', '$U1', 'editor'"* && "$SQL" == *"not exists (select 1 from workspace_members where workspace_id = '$U2' and user_id = '$U1')"* ]] \
  && ok "medlemskapet: redaktör i arbetsytan, och går att köra två gånger" || fail "medlemskapet: redaktör i arbetsytan, och går att köra två gånger" "$SQL"
[[ "$SQL" == *"insert into project_members (project_id, user_id, role) select p.id, '$U1', 'editor' from projects p where p.workspace_id = '$U2' and not exists (select 1 from project_members m where m.project_id = p.id and m.user_id = '$U1')"* ]] \
  && ok "redigerare i VARJE projekt i arbetsytan (projektlistan går på projektmedlemskap), och går att köra två gånger" || fail "redigerare i varje projekt i arbetsytan" "$SQL"
[[ "$SQL" != *"owner"* && "$SQL" != *"admin"* && "$SQL" != *"delete"* && "$SQL" != *"update "* ]] && ok "bara redaktör, och inget ändras eller tas bort" || fail "bara redaktör, och inget ändras eller tas bort" "$SQL"
[[ "$(live_fn "account_member_sql $U2 $U1")" == "$SQL" ]] && ok "projekten tas med också utan ett namngivet projekt (samma SQL)" || fail "projekten tas med också utan ett namngivet projekt"
[[ "$SQL" == *"select 'workspace_member=' || count(*)"* && "$SQL" == *"select 'projects=' || count(*) from projects where workspace_id = '$U2'"* && "$SQL" == *"select 'project_member=' || count(*)"* ]] \
  && ok "tre räkningar läses tillbaka: arbetsytan, projekten, medlemskapen" || fail "tre räkningar läses tillbaka" "$SQL"
expect "räkningarna: redaktör i arbetsytan och i alla fem projekt" 0 "1 5 5" live_fn "account_counts \$'workspace_member=1\nprojects=5\nproject_member=5'"
expect "… en arbetsyta utan projekt är också rätt" 0 "1 0 0" live_fn "account_counts \$'workspace_member=1\nprojects=0\nproject_member=0'"
expect "… ett projekt saknas: fel" 1 "1 5 4" live_fn "account_counts \$'workspace_member=1\nprojects=5\nproject_member=4'"
expect "… inte medlem i arbetsytan: fel" 1 "0 5 5" live_fn "account_counts \$'workspace_member=0\nprojects=5\nproject_member=5'"
expect "… inget svar alls: fel" 1 "0 0 0" live_fn "account_counts ''"
OWN=$(live_fn "owner_workspace_sql")
[[ "$OWN" == "select w.id from workspaces w where w.owner_id = (select id from users order by created_at asc, id asc limit 1) order by (select count(*) from projects p where p.workspace_id = w.id) desc, w.created_at asc, w.id asc limit 1;" ]] \
  && ok "ägarens arbetsyta: kopians FÖRSTA användares arbetsyta med flest projekt" || fail "ägarens arbetsyta: kopians första användares arbetsyta med flest projekt" "$OWN"
[[ "$(live_fn "owner_workspace_sql $U1")" == *"from users where id <> '$U1' order by created_at asc"* ]] && ok "… testkontots gamla id räknas aldrig som första användaren" || fail "… testkontots gamla id räknas aldrig som första användaren"
[[ "$OWN" != *"insert"* && "$OWN" != *"update"* && "$OWN" != *"delete"* ]] && ok "… och frågan läser bara" || fail "… och frågan läser bara"
expect "… ett id som inte är ett id vägras" 64 "must be an id" live_fn "owner_workspace_sql \"x' or 1=1 --\""
[[ "$(grep -c '\$0' "$ROOT/Tools/live-server.sh")" == 0 && "$(grep -c 'do_account account' "$ROOT/Tools/live-server.sh")" == 1 ]] \
  && ok "felraderna nämner kommandot (\$SELF), aldrig \$0, som i en funktion är funktionens namn" || fail "felraderna nämner kommandot, aldrig \$0"
[[ "$(live_fn 'print -r -- $SELF')" == "Tools/live-server.sh" ]] && ok "… och kommandot heter Tools/live-server.sh" || fail "… och kommandot heter Tools/live-server.sh"
expect "ett id som inte är ett id vägras (ingen SQL byggs av annat)" 64 "must be ids" live_fn "account_member_sql \"x'; drop table users; --\" $U1"
expect "… också för projektet" 64 "must be an id" live_fn "account_member_sql $U2 $U1 'p1 or 1=1'"
print -r -- '{"user":{"id":"'$U2'","email":"prov@example.test"},"tokens":{"accessToken":"NY-TOKEN","refreshToken":"NY-REFRESH"}}' > "$LA/answer.json"
expect "det nya kontots id skrivs ut, inget annat" 0 "$U2" live_fn "account_saved '$LA/account.json' '$LA/answer.json' '$LA/new.json'"
[[ "$(live_fn "account_saved '$LA/account.json' '$LA/answer.json' '$LA/new.json'")" == "$U2" ]] && ok "… bara id:t" || fail "… bara id:t"
NEW=$(cat "$LA/new.json")
[[ "$NEW" == *'"userId": "'$U2'"'* && "$NEW" == *NY-TOKEN* && "$NEW" != *GAMMAL* && "$NEW" == *"$U3"* && "$NEW" == *prov@example.test* ]] \
  && ok "kontofilen får nytt id och nya token och behåller resten" || fail "kontofilen får nytt id och nya token och behåller resten"
[[ "$(stat -f %Lp "$LA/new.json")" == 600 ]] && ok "kontofilen är bara läsbar för ägaren (600)" || fail "kontofilen är bara läsbar för ägaren (600)" "$(stat -f %Lp "$LA/new.json")"
print -r -- '{"error":"Email already registered"}' > "$LA/refused.json"
expect "ett svar utan användare och token ger ingen kontofil" 3 "" live_fn "account_saved '$LA/account.json' '$LA/refused.json' '$LA/none.json'"
expect "utan kontofil: säger det och gör ingenting" 1 "must be there" env LIVE_ACCOUNT_DIR="$LA/finns-inte" LIVE="$LA/flimmer-live" "$ROOT/Tools/live-server.sh" account
grep -q "the test account is gone with the old copy" "$ROOT/Tools/live-server.sh" && ok "'db' säger efteråt att kontot ska göras om" || fail "'db' säger efteråt att kontot ska göras om"
# `script`: bara de läsande skripten, och aldrig --apply (båda vägras innan databasen startas).
expect "script: fetch-home får köras torrt men aldrig med --apply" 64 "--apply is not passed on" live_fn "do_readonly_script fetch-home --json --apply"
expect "script: ett skript som inte är läsande vägras" 64 "is not one of the read-only scripts" live_fn "do_readonly_script secrets:encrypt"
grep -q 'media:check|purge:assets|purge:structure|normalize:urls|fetch-home|scripts:repair-content)' "$ROOT/Tools/live-server.sh" \
  && ok "script: fetch-home och scripts:repair-content står bland de läsande skripten" || fail "script: fetch-home och scripts:repair-content står bland de läsande skripten"
expect "script: scripts:repair-content får köras torrt men aldrig med --apply" 64 "--apply is not passed on" live_fn "do_readonly_script scripts:repair-content --ids 30f273fe-803c-4f2a-bd6c-ec009dd0fdc8 --apply"
# Startraden (och status och loggens rad) säger grenen koden togs från (LIVE_REF), inte alltid "main".
mkdir -p "$LA/live/code"; print -r -- 59904be > "$LA/live/code/REVISION"; print -r -- fix/c > "$LA/live/code/REF"
expect "startraden: grenen koden togs från och dess commit" 0 "fix/c at 59904be" live_fn "LIVE='$LA/live'; code_ref"
print -r -- main > "$LA/live/code/REF"
expect "… main när ingen gren angavs" 0 "main at 59904be" live_fn "LIVE='$LA/live'; code_ref"
rm -f "$LA/live/code/REF"
expect "… en kopia från innan grenen skrevs säger det, inte main" 0 "(branch not recorded) at 59904be" live_fn "LIVE='$LA/live'; code_ref"
expect "… utan kodkopia: none" 0 "none" live_fn "LIVE='$LA/finns-inte'; code_ref"
grep -qF 'print -r -- "$ref" > "$LIVE/code/REF"' "$ROOT/Tools/live-server.sh" && ok "code skriver grenen bredvid commit:en" || fail "code skriver grenen bredvid commit:en"
[[ "$(grep -c 'main at\|start $(date.*) main ' "$ROOT/Tools/live-server.sh")" == 0 && "$(grep -c '$(code_ref)' "$ROOT/Tools/live-server.sh")" == 3 ]] \
  && ok "startraden, loggens rad och status tar grenen ur code_ref, ingen säger main fast" || fail "startraden, loggens rad och status tar grenen ur code_ref"
rm -rf "$LA"

print -- "\nGästkopian (Tools/guest-copy.sh), de delar som inte behöver ett bygge:"
GC="$ROOT/build/guest-copy-test.$$"
rm -rf "$GC"; mkdir -p "$GC"
cat > "$GC/debug.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.files.user-selected.read-write</key><true/>
<key>com.apple.security.get-task-allow</key><true/>
<key>com.apple.security.hardened-process</key><true/>
<key>com.apple.security.hardened-process.checked-allocations</key><true/>
<key>com.apple.security.hardened-process.enhanced-security-version-string</key><string>2</string>
<key>com.apple.security.network.client</key><true/>
<key>com.apple.security.network.server</key><true/>
<key>com.apple.security.temporary-exception.mach-lookup.global-name</key>
<array><string>com.brattoo.flimmer.debug-spks</string><string>com.brattoo.flimmer.debug-spki</string><string>com.example.other</string></array>
</dict></plist>
PLIST
guest_fn() { zsh -c "GUEST_COPY_FUNCTIONS_ONLY=1 source '$ROOT/Tools/guest-copy.sh'; $1"; }
# The invite links' scheme: the Debug build's flimmer-debug:// becomes the guest's flimmer-guest:// (the series' shared rules).
cat > "$GC/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.brattoo.flimmer.debug</string>
<key>CFBundleURLTypes</key>
<array><dict><key>CFBundleTypeRole</key><string>Viewer</string><key>CFBundleURLName</key><string>com.brattoo.flimmer.invite</string>
<key>CFBundleURLSchemes</key><array><string>flimmer-debug</string></array></dict></array>
</dict></plist>
PLIST
expect "Debug-byggets schema är inte gästens" 1 "" guest_fn "guest_url_schemes_are_guest '$GC/Info.plist'"
expect "gästkopians länkar får schemat flimmer-guest" 0 "" guest_fn "guest_url_scheme '$GC/Info.plist'"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLSchemes:0' "$GC/Info.plist")" == flimmer-guest ]] \
  && ok "… och det står i Info.plist" || fail "… och det står i Info.plist"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLName' "$GC/Info.plist")" == com.brattoo.flimmer.invite ]] \
  && ok "… utan att något annat ändras" || fail "… utan att något annat ändras"
/usr/libexec/PlistBuddy -c 'Delete :CFBundleURLTypes' "$GC/Info.plist"
expect "en kopia utan schema räknas inte som gästens" 1 "" guest_fn "guest_url_schemes_are_guest '$GC/Info.plist'"
expect "rättigheterna tas som de är" 0 "" guest_fn "guest_entitlements '$GC/debug.entitlements' '$GC/guest.entitlements'"
cmp -s "$GC/debug.entitlements" "$GC/guest.entitlements" && ok "Debug-byggets rättigheter är ORÖRDA i kopian (samma byte)" || fail "Debug-byggets rättigheter är ORÖRDA i kopian (samma byte)"
GUEST_ENT=$(/usr/libexec/PlistBuddy -c Print "$GC/guest.entitlements" 2>/dev/null)
[[ "$GUEST_ENT" == *"hardened-process"* && "$GUEST_ENT" == *"com.brattoo.flimmer.debug-spks"* && "$GUEST_ENT" != *"debug.guest-spk"* ]] \
  && ok "hardened-process-nycklarna och Debug-byggets Sparkle-namn står kvar" || fail "hardened-process-nycklarna och Debug-byggets Sparkle-namn står kvar" "$GUEST_ENT"
expect "sandlådan finns i rättigheterna: godkänt" 0 "" guest_fn "guest_sandboxed '$GC/guest.entitlements'"
sed 's|<key>com.apple.security.app-sandbox</key><true/>|<key>com.apple.security.app-sandbox</key><false/>|' "$GC/debug.entitlements" > "$GC/off.entitlements"
expect "en sandlåda som är avslagen räknas inte som sandlåda" 1 "" guest_fn "guest_sandboxed '$GC/off.entitlements'"
expect "… och stoppar kopian" 4 "no app-sandbox" guest_fn "guest_entitlements '$GC/off.entitlements' '$GC/out.entitlements'"
# The signed copy's entitlements are compared with the ones read: the same content in another
# form is the same, anything added or left out is not.
plutil -convert binary1 -o "$GC/same.entitlements" "$GC/debug.entitlements"
expect "samma rättigheter i en annan form är samma" 0 "" guest_fn "guest_same_entitlements '$GC/debug.entitlements' '$GC/same.entitlements'"
sed 's|<key>com.apple.security.network.server</key><true/>||' "$GC/debug.entitlements" > "$GC/less.entitlements"
expect "en rättighet som fallit bort upptäcks" 1 "" guest_fn "guest_same_entitlements '$GC/debug.entitlements' '$GC/less.entitlements'"
expect "en fil som inte går att läsa är inte 'samma'" 2 "" guest_fn "guest_same_entitlements '$GC/debug.entitlements' '$GC/finns-inte.entitlements'"
# An entitlement that only a team's signature can carry: refused, by name.
sed 's|<key>com.apple.security.network.client</key><true/>|<key>com.apple.security.network.client</key><true/><key>keychain-access-groups</key><array><string>TEAM.com.brattoo.flimmer</string></array>|' "$GC/debug.entitlements" > "$GC/team.entitlements"
expect "en rättighet som kräver ett team-id stoppar kopian och nämns" 3 "keychain-access-groups" guest_fn "guest_entitlements '$GC/team.entitlements' '$GC/out.entitlements'"
sed 's|<key>com.apple.security.app-sandbox</key><true/>||' "$GC/debug.entitlements" > "$GC/open.entitlements"
expect "utan sandlåda görs ingen kopia" 4 "no app-sandbox" guest_fn "guest_entitlements '$GC/open.entitlements' '$GC/out.entitlements'"
expect "en ersatt kopia flyttas undan under eget namn" 0 "$GC/old-20261116-1.app" guest_fn "guest_old_name '$GC' 20261116-1"
expect "utan Debug-bygge: säger det och gör ingenting" 1 "no Debug build" env FLIMMER_GUEST_OUT="$GC/out" "$ROOT/Tools/guest-copy.sh" --from "$GC/finns-inte.app"
[[ ! -e "$GC/out" ]] && ok "…och inget skrevs" || fail "…och inget skrevs" "$(ls "$GC/out")"
# A release build is never made a guest of.
mkdir -p "$GC/Release.app/Contents"
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.brattoo.flimmer" "$GC/Release.app/Contents/Info.plist" >/dev/null 2>&1
expect "ett releasebygge blir aldrig gäst" 1 "not a Debug build" env FLIMMER_GUEST_OUT="$GC/out" "$ROOT/Tools/guest-copy.sh" --from "$GC/Release.app"
expect "scripts/guest-copy.sh är samma skript" 1 "no Debug build" env FLIMMER_GUEST_OUT="$GC/out" "$ROOT/scripts/guest-copy.sh" --from "$GC/finns-inte.app"
git -C "$ROOT" check-ignore -q build/guest/Flimmer.app && ok "build/guest/ är ignorerad av git" || fail "build/guest/ är ignorerad av git"

# The build stamp and --verify, with made-up apps (signed ad hoc, as the copy is) in a made-up
# app tree with its own git history: a fresh copy, an old copy, the wrong commit, no stamp.
print -- "  Byggstämpeln och --verify, med låtsasappar i ett låtsat appträd:"
GT="$GC/tree"; GDD="$GT/DerivedData/Build/Products/Debug/Flimmer.app"; GOUT="$GC/guest"
gitt() { GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid git -C "$GT" "$@"; }
# fake_build <program for the debug library>: a Debug build in the tree's DerivedData.
fake_build() {
  rm -rf "$GDD"; mkdir -p "$GDD/Contents/MacOS"
  cp /usr/bin/true "$GDD/Contents/MacOS/Flimmer"; cp "$1" "$GDD/Contents/MacOS/Flimmer.debug.dylib"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.brattoo.flimmer.debug" -c "Add :CFBundleExecutable string Flimmer" \
    -c "Add :CFBundlePackageType string APPL" \
    -c "Add :CFBundleURLTypes array" -c "Add :CFBundleURLTypes:0 dict" -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes array" \
    -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string flimmer-debug" "$GDD/Contents/Info.plist" >/dev/null
  codesign --force --sign - "$GDD/Contents/MacOS/Flimmer.debug.dylib" >/dev/null 2>&1
  codesign --force --sign - --entitlements "$GC/sandbox.entitlements" "$GDD" >/dev/null 2>&1
}
gcopy() { env FLIMMER_GUEST_SOURCE="$GDD" FLIMMER_GUEST_OUT="$GOUT" "$ROOT/Tools/guest-copy.sh" "$@"; }
mkdir -p "$GT"; git init -q "$GT"; print -- "DerivedData/" > "$GT/.gitignore"; print -- a > "$GT/a.txt"
gitt add .gitignore a.txt; gitt commit -q -m första
ln -s "$GONE/finns-inte" "$GT/Vendor"     # the untracked Vendor link, as in the app tree
cat > "$GC/sandbox.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
PLIST
fake_build /usr/bin/true
FIRST=$(gitt rev-parse HEAD)
GOUT_TEXT=$(gcopy 2>&1); GRC=$?
GSTAMP="$GOUT/Flimmer.app/Contents/Resources/guest-build-stamp.txt"
if (( GRC == 0 )) && [[ "$GOUT_TEXT" == *"commit=$FIRST"* && "$GOUT_TEXT" == *"dirty=no"* && "$GOUT_TEXT" == *"built=20"* \
      && "${GOUT_TEXT##*$'\n'}" == "$GOUT/Flimmer.app" ]]; then
  ok "en färsk kopia: stämpeln skrivs ut (commit, rent träd trots Vendor-länken, byggtid) och sista raden är kopians sökväg"
else fail "en färsk kopia: stämpeln skrivs ut (commit, rent träd trots Vendor-länken, byggtid) och sista raden är kopians sökväg" "status $GRC: $GOUT_TEXT"; fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLSchemes:0' "$GOUT/Flimmer.app/Contents/Info.plist" 2>/dev/null)" == flimmer-guest ]] \
  && ok "… och kopian registrerar flimmer-guest://, inte Debug-byggets flimmer-debug://" || fail "… och kopian registrerar flimmer-guest://, inte Debug-byggets flimmer-debug://"
[[ "$(sed -n 's/^debugDylib=//p' "$GSTAMP")" == "sha256:$(shasum -a 256 "$GDD/Contents/MacOS/Flimmer.debug.dylib" | cut -d' ' -f1)" \
   && "$(sed -n 's/^binary=//p' "$GSTAMP")" == "sha256:$(shasum -a 256 "$GDD/Contents/MacOS/Flimmer" | cut -d' ' -f1)" ]] \
  && ok "… med hashvärdet av huvudbinären och Flimmer.debug.dylib i Debug-bygget" || fail "… med hashvärdet av huvudbinären och Flimmer.debug.dylib i Debug-bygget" "$(cat "$GSTAMP" 2>&1)"
codesign --verify --deep --strict "$GOUT/Flimmer.app" 2>/dev/null && ok "… och stämpeln ligger under kopians signatur" || fail "… och stämpeln ligger under kopians signatur"
expect "--verify av en färsk kopia: godkänd" 0 "is the Debug build" gcopy --verify
expect "--verify --expect (HEAD): godkänd" 0 "commit=$FIRST" gcopy --verify --expect
expect "--verify --expect <commit>: godkänd" 0 "" gcopy --verify --expect "${FIRST[1,7]}"
expect "--expect utan --verify: användningsfel" 64 "goes with --verify" gcopy --expect HEAD
# The wrong commit: the tree has moved on since the copy was made.
print -- b > "$GT/a.txt"; gitt commit -q -am andra
expect "fel commit: --expect (HEAD är nu en annan) fäller och säger vilken" 4 "is of commit ${FIRST[1,7]}, not of HEAD" gcopy --verify --expect
expect "fel commit: --expect <första> godkänns fortfarande" 0 "" gcopy --verify --expect "$FIRST"
expect "en commit som inte finns fäller" 4 "is no commit" gcopy --verify --expect deadbeef1234
# An old copy: the Debug build was built again after the copy was made.
fake_build /usr/bin/false
expect "en gammal kopia (Debug-bygget är byggt igen): fäller" 3 "is NOT the Debug build" gcopy --verify
# A copy of a tree with changes is no commit's.
print -- c > "$GT/a.txt"
gcopy >/dev/null 2>&1
grep -qx 'dirty=yes' "$GSTAMP" && ok "ett smutsigt träd står i stämpeln" || fail "ett smutsigt träd står i stämpeln" "$(cat "$GSTAMP")"
expect "… och --verify utan --expect godkänner kopian av bygget" 0 "" gcopy --verify
expect "… men --expect fäller: ändringar som inte är sparade" 4 "changes not committed" gcopy --verify --expect
gitt checkout -q -- a.txt
# The copy changed after it was made, and a copy without a stamp (made before stamps).
gcopy >/dev/null 2>&1
cp /usr/bin/true "$GOUT/Flimmer.app/Contents/MacOS/Flimmer.debug.dylib"
expect "en kopia som ändrats efteråt: fäller" 3 "changed after it was made" gcopy --verify
gcopy >/dev/null 2>&1
rm -f "$GSTAMP"
expect "ingen stämpel: fäller och säger att den måste göras om" 2 "has no build stamp" gcopy --verify
rm -rf "$GOUT/Flimmer.app"
expect "ingen kopia: fäller" 1 "there is no guest copy" gcopy --verify
rm -rf "$GC"

print -- "\n\`path\` som variabel i zsh-skript (Tools/lib/zsh-path-guard.zsh):"
source "$ROOT/Tools/lib/zsh-path-guard.zsh"
PG="$ROOT/build/zsh-path-guard-test.$$"
rm -rf "$PG"; mkdir -p "$PG/bad" "$PG/good"
# One script per form that replaces PATH, and scripts that must not be caught. The word is put
# together here ($W), so that this file is not itself what the guard looks for.
W=path
print -r -- "#!/bin/zsh
$W=/somewhere/file.txt
ls \"\$$W\"" > "$PG/bad/assign.sh"
print -r -- "#!/bin/zsh
copy() { local $W=\$1; cat \"\$$W\"; }" > "$PG/bad/local.sh"
print -r -- "#!/usr/bin/env zsh
typeset -g $W
$W+=(/x)" > "$PG/bad/typeset.sh"
print -r -- "for $W in a b; do print \$$W; done" > "$PG/bad/loop.zsh"
print -r -- "#!/bin/zsh
print a | while read -r $W
do print \$$W; done" > "$PG/bad/read.sh"
print -r -- "#!/bin/zsh
# $W=/a comment says it, nothing does it
file=/somewhere; my$W=/x; print \"\${file:h}\"
$W=(/usr/bin \$$W)  # $W-ok: this one means PATH
print -- \"--$W=\$file\"" > "$PG/good/fine.sh"
print -r -- "#!/bin/bash
$W=/in/bash/it/is/an/ordinary/name" > "$PG/good/bash.sh"
for form in assign.sh local.sh typeset.sh loop.zsh read.sh; do
  expect "den egna kontrollen fäller $form" 1 "$PG/bad/$form:" zsh_path_guard_own "$PG/bad/$form"
done
expect "den egna kontrollen släpper kommentarer, andra namn, path-ok och bash" 0 "" zsh_path_guard_own "$PG/good"
expect "en mapp med ett fynd fälls, med fil och rad" 1 "bad/assign.sh:2: $W=/somewhere/file.txt" zsh_path_guard_own "$PG"
if SHARED=$(zsh_path_guard_shared); then
  expect "seriens gemensamma vakt fäller samma skript" 1 "bad/local.sh:2:" "$SHARED" "$PG/bad"
  expect "seriens gemensamma vakt släpper de andra" 0 "" "$SHARED" "$PG/good"
  expect "utan den gemensamma vakten används den egna" 1 "bad/read.sh:2:" env FLIMMER_ZSH_PATH_GUARD= zsh -c "source '$ROOT/Tools/lib/zsh-path-guard.zsh'; zsh_path_guard '$PG/bad/read.sh'"
else
  print -- "  – seriens gemensamma vakt finns inte här (APPS_TOOLS/check-zsh-path.sh): den egna kontrollen används"
fi
rm -rf "$PG"
# The real thing: no script of this repository uses `path` as a variable.
GUARDED=("$ROOT/Tools"); [[ -d "$ROOT/scripts" ]] && GUARDED+=("$ROOT/scripts")
expect "inget skript under Tools/ och scripts/ tilldelar path" 0 "" zsh_path_guard $GUARDED
expect "…och inte enligt den egna kontrollen heller" 0 "" zsh_path_guard_own $GUARDED

if (( DISK_IMAGE )); then
  print -- "Ett verkligt steg mot en volym som är för liten (50 MB diskavbild i build/):"
  WORK="$ROOT/build/disk-guard-test.$$"
  IMAGE="$WORK/small.dmg"; MOUNT=""; VOLUME="FlimmerGuardTest-$$"
  ATTACHED=0
  cleanup() {
    (( ATTACHED )) && hdiutil detach "$MOUNT" -force >/dev/null 2>&1
    rm -rf "$WORK"
  }
  trap cleanup EXIT INT TERM
  mkdir -p "$WORK"
  # The image file is in build/ on the repository's volume; the system mounts it under
  # /Volumes (a mount point inside the repository is refused), hidden from Finder.
  hdiutil create -size 50m -fs APFS -volname "$VOLUME" "$IMAGE" >/dev/null 2>&1 \
    && MOUNT=$(hdiutil attach "$IMAGE" -nobrowse 2>/dev/null | awk -F'\t' -v name="$VOLUME" '$NF ~ name { print $NF }')
  if [[ -n "$MOUNT" && -d "$MOUNT" && "$MOUNT" == */"$VOLUME" ]]; then
    ATTACHED=1
    [[ "$(disk_guard_device "$MOUNT")" != "$(disk_guard_device "$ROOT")" ]] && ok "diskavbilden är en egen volym ($(disk_guard_gb $(disk_guard_free_kb "$MOUNT")) GB ledigt)" || fail "diskavbilden är en egen volym"
    # As the OUTPUT volume: fetch-node needs 400 MB for the download and the unpacked binary.
    expect "Tools/fetch-node.sh --verify med nedladdningen på den lilla volymen: avbryter före hämtning" 1 "behöver 0.4 GB" \
      env FLIMMER_VENDOR_SRC="$MOUNT/vendor-src" "$ROOT/Tools/fetch-node.sh" --verify
    [[ -z "$(ls -A "$MOUNT" 2>/dev/null | grep -v '^\.')" ]] && ok "inget skrevs till den lilla volymen" || fail "inget skrevs till den lilla volymen" "$(ls -A "$MOUNT")"
    # As the HOME volume: 50 MB free is under any limit, whatever the output volume has.
    expect "samma steg med den lilla volymen som hemvolym: avbryter" 1 "hemvolymen har 0.0 GB ledigt, gränsen är 6.0 GB" \
      env FLIMMER_DISK_GUARD_HOME="$MOUNT" FLIMMER_VENDOR_SRC="$WORK/vendor-src" "$ROOT/Tools/fetch-node.sh" --verify
    [[ ! -e "$WORK/vendor-src" ]] && ok "inget hämtades" || fail "inget hämtades" "$(ls -A "$WORK/vendor-src")"
    expect "efter ett steg, med den lilla volymen som hemvolym: avbryter" 1 "avbryter innan nästa steg" \
      env FLIMMER_DISK_GUARD_HOME="$MOUNT" zsh -c "source '$ROOT/Tools/lib/disk-guard.zsh'; disk_guard_after Steg '$ROOT/build'"
    # Really full: write until the volume refuses (APFS keeps a couple of MB back), then a
    # step that needs 5 MB there is refused too.
    dd if=/dev/zero of="$MOUNT/fill" bs=1m count=64 >/dev/null 2>&1
    expect "den lilla volymen fylld tills den tar stopp: ett steg som behöver 5 MB avbryter" 1 "där finns 0.0 GB ledigt" \
      zsh -c "source '$ROOT/Tools/lib/disk-guard.zsh'; disk_guard_before Steg '$MOUNT/ut' 5"
  else
    fail "kunde inte skapa eller ansluta diskavbilden (hdiutil)"
  fi
  cleanup; trap - EXIT INT TERM
  [[ ! -e "$WORK" && ( -z "$MOUNT" || ! -e "$MOUNT" ) ]] && ok "diskavbilden är frånkopplad och borttagen" || fail "diskavbilden är frånkopplad och borttagen"
else
  print -- "– diskavbildstestet hoppas över (--no-disk-image)"
fi

# ---- The signed app's entitlements (Tools/lib/entitlements-guard.zsh) --------------------
# The decision on injected lists, and then a real signed binary with a planted gap: a copy
# of /usr/bin/true signed ad hoc with every decided key but one, read back through codesign.
print -- "\nSignerade rättigheter:"
source "$ROOT/Tools/lib/entitlements-guard.zsh"
EXPECTED_DEBUG=$(expected_app_entitlements debug)
expect "alla beslutade nycklar och inga andra: godkänt" 0 "" entitlements_decide "$EXPECTED_DEBUG" "$EXPECTED_DEBUG"
expect "en nyckel saknas: faller och säger vilken" 1 "saknas i den signerade appen: com.apple.security.network.client" \
  entitlements_decide "$(print -r -- "$EXPECTED_DEBUG" | grep -v '^com.apple.security.network.client$')" "$EXPECTED_DEBUG"
expect "en nyckel ingen har beslutat: faller och säger vilken" 1 "inte beslutad: com.apple.security.files.downloads.read-write" \
  entitlements_decide "$EXPECTED_DEBUG"$'\n'"com.apple.security.files.downloads.read-write" "$EXPECTED_DEBUG"
expect "inga rättigheter gick att läsa: faller" 1 "kan inte läsa" entitlements_decide "" "$EXPECTED_DEBUG"
expect "ett releasebygge med get-task-allow: faller" 1 "inte beslutad: com.apple.security.get-task-allow" \
  entitlements_decide "$EXPECTED_DEBUG" "$(expected_app_entitlements release)"
ENT_WORK="$ROOT/build/entitlements-test.$$"
mkdir -p "$ENT_WORK" && cp /usr/bin/true "$ENT_WORK/planted"
{ print -- '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
  for key in ${(f)EXPECTED_DEBUG}; do
    [[ $key == com.apple.security.network.server ]] && continue      # the planted gap
    print -- "<key>$key</key><true/>"
  done
  print -- '</dict></plist>'; } > "$ENT_WORK/planted.entitlements"
if codesign --force --sign - --entitlements "$ENT_WORK/planted.entitlements" "$ENT_WORK/planted" >/dev/null 2>&1; then
  expect "en riktig signerad fil med en planterad lucka: faller på just den nyckeln" 1 \
    "saknas i den signerade appen: com.apple.security.network.server" \
    zsh -c "source '$ROOT/Tools/lib/entitlements-guard.zsh'; entitlements_decide \"\$(entitlement_keys_of '$ENT_WORK/planted')\" \"\$(expected_app_entitlements debug)\""
else
  fail "kunde inte signera provfilen (codesign)"
fi
rm -rf "$ENT_WORK"

# ---- The string catalogs and the code (Tools/check-strings.py) --------------------------
# Planted trees in build/: a catalog for the app and one for SparkKit, one or two Swift files,
# and the list of files that still have literal text. Nothing is built.
print -- "\nSträngkatalogerna (Tools/check-strings.py), på planterade fall:"
STR_WORK="$ROOT/build/strings-test.$$"
# strings_tree <app entries> <app Swift source> [<pending list>] [<SparkKit Swift source>]
strings_tree() {
  rm -rf "$STR_WORK"; mkdir -p "$STR_WORK/App/Sources" "$STR_WORK/Packages/SparkKit/Sources/SparkKit" "$STR_WORK/Tools"
  print -r -- "$1" > "$STR_WORK/app.txt"
  "$ROOT/Tools/catalog-add.py" --root "$STR_WORK" app "$STR_WORK/app.txt" >/dev/null
  print -r -- $'kit.hello\nsv: Hej\nen: Hello' > "$STR_WORK/kit.txt"
  "$ROOT/Tools/catalog-add.py" --root "$STR_WORK" kit "$STR_WORK/kit.txt" >/dev/null
  print -r -- "$2" > "$STR_WORK/App/Sources/View.swift"
  print -r -- "${4:-let hello = L(\"kit.hello\")}" > "$STR_WORK/Packages/SparkKit/Sources/SparkKit/Kit.swift"
  print -r -- "${3:-}" > "$STR_WORK/Tools/i18n-pending.txt"
}
strings_check() { "$ROOT/Tools/check-strings.py" --root "$STR_WORK" "$@"; }
GOOD_ENTRIES=$'login.title\nsv: Logga in\nen: Sign In\n\nshare.sent\nsv: %1$@ skickades till %2$@\nen: %2$@ was sent %1$@\n\ntrash.count\nsv.one: Ett objekt i %2$@\nsv.other: %1$lld objekt i %2$@\nen.one: %1$lld item in %2$@\nen.other: %1$lld items in %2$@'
GOOD_SOURCE=$'// En kommentar på svenska är inte text i appen.\nText(L("login.title"))\nlet a = L("share.sent", name, who)\nlet b = L("trash.count", count: n, place)\nText(verbatim: "MP4")\nText("\\(n)")'
strings_tree "$GOOD_ENTRIES" "$GOOD_SOURCE"
expect "båda språken, numrerade platshållare i olika ordning, plural utan talet i ental: går igenom" 0 "app 3, SparkKit 1 keys" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in' 'Text(L("login.title"))'
expect "en nyckel utan engelska: faller" 1 "login.title: no en" strings_check --no-baseline
strings_tree $'a.b\nsv: %@ och %@\nen: %@ only' 'let a = L("a.b", x, y)'
expect "olika antal platshållare mellan språken: faller" 1 "placeholders differ" strings_check --no-baseline
strings_tree $'a.b\nsv: %lld av %@\nen: %@ of %lld' 'let a = L("a.b", count: n, x)'
expect "samma platshållare i annan ordning utan nummer (typerna byter plats): faller" 1 "placeholders differ" strings_check --no-baseline
strings_tree $'a.b\nsv: %1$@ av %@\nen: %1$@ of %2$@' 'let a = L("a.b", x, y)'
expect "numrerade och enkla platshållare i samma text: faller" 1 "numbered (%1\$@) and plain (%@)" strings_check --no-baseline
strings_tree $'a.b\nsv: %d filer\nen: %d files' 'let a = L("a.b", count: n)'
expect "en annan platshållare än %@ och %lld: faller" 1 "only %@ and %lld" strings_check --no-baseline
# Glimmer's finding: the catalog has "%1$@ … %2$@" as the KEY, the code looks up "%@ … %@".
strings_tree $'%1$@ skickades till %2$@\nsv: %1$@ skickades till %2$@\nen: %1$@ was sent to %2$@' 'let a = String(localized: "\(name) skickades till \(who)")'
expect "nyckeln skriven med %1\$@ när koden slår upp %@: faller (hittas aldrig vid körning)" 1 "never found at run time" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in\nen: Sign In' $'Text(L("login.title"))\nText(L("login.subtitle"))'
expect "koden slår upp en nyckel som inte finns i katalogen: faller" 1 "login.subtitle is not in the app catalog" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in\nen: Sign In\n\nlogin.old\nsv: Gammal\nen: Old' 'Text(L("login.title"))'
expect "en nyckel i katalogen som koden inte använder: faller" 1 "login.old is not used" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in\nen: Sign In' 'Text(L("login.title"))' "" 'let hello = L("kit.hello") + L("login.title")'
expect "SparkKit slår upp en nyckel som bara finns i appens katalog: faller" 1 "login.title is not in the SparkKit catalog" strings_check --no-baseline
strings_tree "$GOOD_ENTRIES" $'Text(L("login.title"))\nlet a = L("share.sent", name)\nlet b = L("trash.count", count: n, place)'
expect "ett värde för lite i anropet: faller" 1 "share.sent: the call gives 1 value(s), the text has 2" strings_check --no-baseline
strings_tree "$GOOD_ENTRIES" $'Text(L("login.title"))\nlet a = L("share.sent", name, who)\nlet b = L("trash.count", n, place)'
expect "plural utan count: i anropet: faller" 1 "trash.count: the text has %lld, so the call needs count:" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in\nen: Sign In' $'Text(L("login.title"))\nlet t = L(key)\nlet u = L("login.\\(kind)")'
expect "L(…) med en variabel eller ett insatt värde i nyckeln: faller" 1 "needs a literal key" strings_check --no-baseline
LITERALS=$'Text(L("login.title"))\nText("Spara")\nButton("Avbryt") {}\n.help("Visar mer")\nLabel("Dela", systemImage: "x")\n.accessibilityLabel("Meny")\nField(placeholder: "Adress")\nlet s = "Det går inte"\nlet t = "Allt finns redan"'
strings_tree $'login.title\nsv: Logga in\nen: Sign In' "$LITERALS"
expect "bokstavlig text i Text, Button, .help, Label, .accessibilityLabel, placeholder: och i en vanlig sträng: faller med raderna" 1 \
  "App/Sources/View.swift: literal user text in the code (line 2, 3, 4, 5, 6, 7 …)" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in\nen: Sign In' "$LITERALS" "App/Sources/View.swift"
expect "samma fil när den står i undantagslistan: går igenom" 0 "1 file(s) still have literal text" strings_check --no-baseline
print -r -- "" > "$STR_WORK/before.txt"
expect "en fil som lagts till i listan (fanns inte i den sparade listan): faller" 1 "App/Sources/View.swift was added. The list can only shrink" \
  strings_check --baseline "$STR_WORK/before.txt"
print -r -- "App/Sources/View.swift" > "$STR_WORK/before.txt"
expect "samma fil när den redan stod i den sparade listan: går igenom" 0 "" strings_check --baseline "$STR_WORK/before.txt"
strings_tree $'login.title\nsv: Logga in\nen: Sign In' 'Text(L("login.title"))' "App/Sources/View.swift"
expect "en fil som står kvar i listan utan bokstavlig text: faller" 1 "App/Sources/View.swift has no literal user text any more" strings_check --no-baseline
strings_tree "$GOOD_ENTRIES" $'let a = "\\(L("login.title")) · \\(L("share.sent", name, who)) · \\(L("trash.count", count: n, place))"'
expect "ett uppslag inne i en sträng (\\(L(…))) räknas som använt, med sina värden" 0 "app 3, SparkKit 1 keys" strings_check --no-baseline
strings_tree "$GOOD_ENTRIES" $'let a = "\\(L("login.title")) · \\(L("share.sent", name)) · \\(L("trash.count", count: n, place))"'
expect "fel antal värden i ett uppslag inne i en sträng: faller" 1 "share.sent: the call gives 1 value(s)" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in\nen: Sign In' $'Text(L("login.title"))\nText("Dolby Atmos") // i18n:ok a product name'
expect "en rad som säger varför den får stå (i18n:ok): går igenom" 0 "" strings_check --no-baseline
# Rule 6: no logic compares against a text the user sees (the findings of 17 November 2026:
# "the status line begins with Laddar upp", "the kind is Film").
CMP_ENTRIES=$'login.title\nsv: Logga in\nen: Sign In\n\nkind.film\nsv: Film\nen: Movie\n\nupload.status\nsv: Laddar upp %@\nen: Uploading %@'
CMP_USES=$'Text(L("login.title"))\nText(L("kind.film"))\nText(L("upload.status", name))'
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif status.hasPrefix(L("login.title")) { quit() }'
expect "hasPrefix mot ett uppslag ur katalogen: faller, med raden" 1 "App/Sources/View.swift:4: logic compares against a catalog text (L(…))" strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif title == L("login.title") { quit() }'
expect "== mot ett uppslag ur katalogen: faller" 1 "View.swift:4: logic compares against a catalog text" strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nswitch title {\ncase L("login.title"): quit()\ndefault: break\n}'
expect "switch med ett fall ur katalogen: faller" 1 "View.swift:5: logic compares against a catalog text" strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif name.contains(L("kind.film")) || name.hasSuffix(L("kind.film")) { quit() }'
expect "contains och hasSuffix mot katalogen: faller" 1 "logic compares against a catalog text" strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif kind == "Film" { quit() }'
expect "== mot en bokstavlig text som står i katalogen (\"Film\"): faller, med texten" 1 'View.swift:4: logic compares against the user text "Film"' strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif status.hasPrefix("Laddar upp") { quit() }'
expect "hasPrefix mot början av en katalogtext på svenska (\"Laddar upp\"): faller" 1 'logic compares against the user text "Laddar upp"' strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif status.hasPrefix("Uploading") { quit() }'
expect "… och på engelska (\"Uploading\", början av \"Uploading %@\"): faller" 1 'logic compares against the user text "Uploading"' strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nswitch kind {\ncase "image", "Film": quit()\ndefault: break\n}'
expect "switch med ett fall som är en katalogtext: faller" 1 'View.swift:5: logic compares against the user text "Film"' strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif kind == "image" || method == "GET" || name.hasSuffix(".png") || id.hasPrefix("fal-ai/") || code == "not_found" { quit() }\nswitch state {\ncase "done", "failed": quit()\ndefault: break\n}'
expect "jämförelser mot värden (image, GET, .png, fal-ai/, not_found, done): går igenom" 0 "" strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif words.contains("Sign In") { quit() } // i18n:ok the server\'s own English words'
expect "en jämförelse som säger varför den får stå (i18n:ok): går igenom" 0 "" strings_check --no-baseline
strings_tree "$CMP_ENTRIES" "$CMP_USES"$'\nif words.contains("Sign In") { quit() }' "App/Sources/View.swift"
expect "regeln gäller också en fil i undantagslistan" 1 'logic compares against the user text "Sign In"' strings_check --no-baseline
# Rule 7: the English is American.
strings_tree $'a.b\nsv: Färg\nen: Colour' 'Text(L("a.b"))'
expect "brittisk stavning i ett engelskt värde (Colour): faller, med ordet och den amerikanska formen" 1 'a.b: en: "Colour" is British spelling; the English is American (color)' strings_check --no-baseline
strings_tree $'a.b\nsv: Jobbet avbröts\nen: The job was cancelled' 'Text(L("a.b"))'
expect "cancelled: faller" 1 '"cancelled" is British spelling' strings_check --no-baseline
strings_tree $'a.b\nsv: Ordna mitten\nen: Organise the Centre' 'Text(L("a.b"))'
expect "organise och centre i samma text: båda sägs" 1 '"Centre" is British spelling' strings_check --no-baseline
expect "… också organise" 1 '"Organise" is British spelling; the English is American (-ize)' strings_check --no-baseline
strings_tree $'a.b\nsv.one: %lld grå bild\nsv.other: %lld grå bilder\nen.one: %lld grey image\nen.other: %lld grey images' 'Text(L("a.b", count: n))'
expect "brittisk stavning i en pluralform: faller, med formen" 1 'a.b: en other: "grey" is British spelling' strings_check --no-baseline
for word in behaviour favourite licence catalogue whilst normalisation analyse labelled programme; do
  strings_tree $'a.b\nsv: Ett ord\nen: A '"$word"' here' 'Text(L("a.b"))'
  expect "$word: faller" 1 "\"$word\" is British spelling" strings_check --no-baseline
done
strings_tree $'a.b\nsv: Analyser och improvisation\nen: Analyses, an Improvisation, a Dialogue, Color, Center, Gray, Canceled, Organize, License, Catalog, a Premise, Advertise, Exercise' 'Text(L("a.b"))'
expect "amerikansk stavning och ord som bara ser brittiska ut (analyses, improvisation, exercise): går igenom" 0 "" strings_check --no-baseline
strings_tree $'a.b\nsv: Colour och centre\nen: Color and center' 'Text(L("a.b"))'
expect "brittiska ord i det SVENSKA värdet är inte den här regelns sak" 0 "" strings_check --no-baseline
# Rule 10: an English start shows no Swedish.
strings_tree $'a.b\nsv: Ändra bilden\nen: Ändra the image' 'Text(L("a.b"))'
expect "regel 10: å, ä eller ö i ett engelskt värde: faller" 1 'a.b: en: "Ändra" has å, ä or ö' strings_check --no-baseline
strings_tree $'a.b\nsv: Tagen från Jämmer\nen: Take from Jämmer' 'Text(L("a.b"))'
expect "regel 10: ett namn med ä (Jämmer, Tools/english-words.txt) i ett engelskt värde: går igenom" 0 "" strings_check --no-baseline
strings_tree $'a.b\nsv: Spara inte\nen: Do not spara' 'Text(L("a.b"))'
expect "regel 10: ett svenskt ord i ett engelskt värde: faller" 1 'a.b: en: "spara" is a Swedish word' strings_check --no-baseline
strings_tree $'a.b\nsv: Fetstil\nen: Fetstil' 'Text(L("a.b"))'
expect "regel 10: engelskan är den svenska texten: faller" 1 'a.b: en: the English text is the Swedish one ("Fetstil")' strings_check --no-baseline
strings_tree $'a.b\nsv: Shot %@\nen: Shot %@\n\na.c\nsv: %1$@ · %2$@\nen: %1$@ · %2$@' $'Text(L("a.b", x))\nText(L("a.c", x, y))'
expect "regel 10: samma ord i båda språken (shot, Tools/same-in-both-languages.txt) och en text utan ord: går igenom" 0 "" strings_check --no-baseline
# Rule 5: Swedish without å, ä or ö, in a literal shaped like a text.
strings_tree $'login.title\nsv: Logga in\nen: Sign In' $'Text(L("login.title"))\nlet t = isHeaded ? heading : "Inledning"'
expect "regel 5: en svensk text utan å, ä, ö och utan ord ur listan (\"Inledning\"): faller" 1 "App/Sources/View.swift: literal user text in the code (line 2)" strings_check --no-baseline
strings_tree $'login.title\nsv: Logga in\nen: Sign In' $'Text(L("login.title"))\nlet h = "Authorization"\nlet f = "Helvetica Neue"\nlet m = "The request was canceled."'
expect "regel 5: engelska ord och namn formade som text (Authorization, Helvetica Neue): går igenom" 0 "" strings_check --no-baseline
# Rule 8: a state has one colour and one symbol (StatusKind). A loose .red, .orange, .yellow or
# .green fails, and the triangle or the octagon written as a literal; a category says so with
# status:ok and its reason, and the list of such lines can only shrink.
ST_ENTRIES=$'login.title\nsv: Logga in\nen: Sign In'
ST_USE='Text(L("login.title"))'
# status_tree <app Swift source> [<allowed list>]
status_tree() { strings_tree "$ST_ENTRIES" "$ST_USE"$'\n'"$1"; print -r -- "${2:-}" > "$STR_WORK/Tools/status-colours-allowed.txt"; }
status_tree $'StatusLabel(.error, message)\nlet c = StatusKind.warning.color\nlet s = StatusKind.errorSymbol\nlet v = SRGBColor(red: rgb.red, green: rgb.green, blue: 0)\nImage(systemName: "xmark.circle") // remove'
expect "tillstånd genom typen, och färgkomponenter (rgb.red, red:): går igenom" 0 "0 line(s) in 0 file(s) keep a category colour" strings_check --no-baseline
for colour in red orange yellow green; do
  status_tree "Text(x).foregroundStyle(.$colour)"
  expect "lös .$colour i en vy: faller, med raden" 1 "App/Sources/View.swift:2: a loose status colour (.$colour)" strings_check --no-baseline
done
status_tree 'Circle().fill(ok ? Color.green : Color.orange)'
expect "Color.green: faller" 1 "View.swift:2: a loose status colour (Color.green)" strings_check --no-baseline
status_tree 'let c = NSColor.systemRed.cgColor'
expect "NSColor.systemRed: faller" 1 "View.swift:2: a loose status colour (NSColor.systemRed)" strings_check --no-baseline
status_tree 'layer.borderColor = dark ? .systemOrange : .black'
expect ".systemOrange: faller" 1 "View.swift:2: a loose status colour" strings_check --no-baseline
status_tree '.background(.red.opacity(0.1))'
expect ".red.opacity(…): faller" 1 "View.swift:2: a loose status colour (.red)" strings_check --no-baseline
status_tree $'// .red i en kommentar\nlet name = "the .green one"'
expect "färgord i en kommentar och i en sträng: går igenom" 0 "" strings_check --no-baseline
status_tree 'Label(m, systemImage: "exclamationmark.triangle.fill")'
expect "triangeln skriven som bokstavlig symbol: faller (den nås bara genom varningen)" 1 'View.swift:2: "exclamationmark.triangle.fill" written as a literal; the triangle is a warning' strings_check --no-baseline
status_tree 'Image(systemName: "xmark.square.fill")'
expect "felets kryss i kvadrat skrivet som bokstavlig symbol: faller (det nås bara genom felet)" 1 'View.swift:2: "xmark.square.fill" written as a literal; the error symbol (a cross in a square) is reached through the type' strings_check --no-baseline
status_tree 'Image(systemName: "xmark.octagon")'
expect "den gamla åttkanten skriven som bokstavlig symbol: faller också" 1 'View.swift:2: "xmark.octagon" written as a literal; the error symbol' strings_check --no-baseline
status_tree 'let palette: [Color] = [.red, .green] // status:ok identity: a person'"'"'s colour'
expect "en kategorifärg med markören men utan plats i listan: faller" 1 "App/Sources/View.swift has 1 line(s) marked status:ok, the list says 0" strings_check --no-baseline
status_tree 'let palette: [Color] = [.red, .green] // status:ok identity: a person'"'"'s colour' 'App/Sources/View.swift 1'
expect "samma rad när den står i listan: går igenom" 0 "1 line(s) in 1 file(s) keep a category colour" strings_check --no-baseline
status_tree 'let palette: [Color] = [.red, .green] // status:ok' 'App/Sources/View.swift 1'
expect "markören utan skäl: faller" 1 "View.swift:2: status:ok needs its reason" strings_check --no-baseline
status_tree 'let c = StatusKind.error.color' 'App/Sources/View.swift 1'
expect "en fil som står kvar i listan utan markerad rad: faller" 1 "App/Sources/View.swift has 0 line(s) marked status:ok, the list says 1: take the number down" strings_check --no-baseline
status_tree $'let a: Color = .red // status:ok category: a\nlet b: Color = .green // status:ok category: b' 'App/Sources/View.swift 2'
print -r -- "App/Sources/View.swift 1" > "$STR_WORK/status-before.txt"
expect "listan har vuxit mot den sparade (1 → 2): faller" 1 "App/Sources/View.swift went from 1 to 2. The list can only shrink" strings_check --no-baseline --status-baseline "$STR_WORK/status-before.txt"
print -r -- "" > "$STR_WORK/status-before.txt"
expect "en fil som inte fanns i den sparade listan: faller" 1 "App/Sources/View.swift went from 0 to 2" strings_check --no-baseline --status-baseline "$STR_WORK/status-before.txt"
print -r -- "App/Sources/View.swift 3" > "$STR_WORK/status-before.txt"
expect "listan har krympt mot den sparade (3 → 2): går igenom" 0 "" strings_check --no-baseline --status-baseline "$STR_WORK/status-before.txt"
status_tree 'StatusLabel(.error, "Kunde inte spara")'
expect "bokstavlig text i en statusvy: faller som annan bokstavlig text" 1 "App/Sources/View.swift: literal user text in the code (line 2)" strings_check --no-baseline
# Rule 9: Flimmer's accent is asked for by name. System blue, the system's accent
# and what it derives, .tint as a colour, and links in the system's blue fail; a blue category says
# so with accent:ok (or status:ok) and its reason, and the list of accent:ok lines can only shrink.
# accent_tree <app Swift source> [<allowed list>]
accent_tree() { strings_tree "$ST_ENTRIES" "$ST_USE"$'\n'"$1"; print -r -- "${2:-}" > "$STR_WORK/Tools/accent-colours-allowed.txt"; }
accent_tree $'Text(x).foregroundStyle(Color.sparkAccent)\nlet c = NSColor.sparkAccent.cgColor\n.background(Color.sparkAccentFill.opacity(0.1))\nButton(t) {}.sparkLinkButton()\nSparkLink(t, destination: u)\nlet v = SRGBColor(red: 0, green: 0, blue: rgb.blue)\nlet n = GraphLayout.Link(source: a, target: b)\nToggle(t, isOn: $on).tint(Color.sparkOrange)'
expect "färgen med namn, länkarna genom SparkLink och sparkLinkButton, .tint(…) som modifierare: går igenom" 0 "0 blue line(s) in 0 file(s) are a category" strings_check --no-baseline
for hit in 'Text(x).foregroundStyle(.blue)' 'Circle().fill(Color.blue)' 'let c = NSColor.systemBlue' 'layer.borderColor = on ? .systemBlue : .clear' \
           'Text(x).foregroundStyle(Color.accentColor)' 'Text(x).foregroundStyle(.accentColor)' 'let c = NSColor.controlAccentColor' \
           'let c = NSColor.selectedContentBackgroundColor' 'let c = NSColor.keyboardFocusIndicatorColor' 'let c = NSColor.alternateSelectedControlColor' \
           'let c = NSColor.selectedTextBackgroundColor' 'button.contentTintColor = .linkColor' '.background(AnyShapeStyle(.tint.opacity(0.1)))' \
           'Text(x).foregroundStyle(.tint)' 'Button(t) {}.buttonStyle(.link)' 'Link(title, destination: url)' 'Link(L("a.b"), destination: URL(string: s)!)'; do
  accent_tree "$hit"
  expect "regel 9: $hit faller, med raden" 1 "App/Sources/View.swift:2: system blue or the system's accent" strings_check --no-baseline
done
accent_tree $'// .blue och controlAccentColor i en kommentar\nlet s = "Link(x, destination: y) .buttonStyle(.link)"'
expect "regel 9: blått och länkar i en kommentar och i en sträng: går igenom" 0 "" strings_check --no-baseline
accent_tree 'case "blue": .blue; case "pink": .pink // status:ok category: revision colours'; print -r -- "App/Sources/View.swift 1" > "$STR_WORK/Tools/status-colours-allowed.txt"
expect "regel 9: en blå kategori på en rad som redan har status:ok med skäl: går igenom" 0 "" strings_check --no-baseline
accent_tree 'case 1: .blue // accent:ok category: the act'"'"'s colour'
expect "regel 9: en blå kategori med markören men utan plats i listan: faller" 1 "App/Sources/View.swift has 1 line(s) marked accent:ok, the list says 0" strings_check --no-baseline
accent_tree 'case 1: .blue // accent:ok category: the act'"'"'s colour' 'App/Sources/View.swift 1'
expect "regel 9: samma rad när den står i listan: går igenom" 0 "1 blue line(s) in 1 file(s) are a category" strings_check --no-baseline
accent_tree 'case 1: .blue // accent:ok' 'App/Sources/View.swift 1'
expect "regel 9: markören utan skäl: faller" 1 "View.swift:2: accent:ok needs its reason" strings_check --no-baseline
accent_tree $'let a: Color = .blue // accent:ok category: a\nlet b: Color = .blue // accent:ok category: b' 'App/Sources/View.swift 2'
print -r -- "App/Sources/View.swift 1" > "$STR_WORK/accent-before.txt"
expect "regel 9: listan har vuxit mot den sparade (1 → 2): faller" 1 "App/Sources/View.swift went from 1 to 2. The list can only shrink" strings_check --no-baseline --accent-baseline "$STR_WORK/accent-before.txt"
accent_tree 'Text(x)'; mkdir -p "$STR_WORK/App/Sources/Support"; print -r -- 'func sparkLinkButton() -> some View { buttonStyle(.link).foregroundStyle(Color.sparkAccent) }' > "$STR_WORK/App/Sources/Support/SparkTheme.swift"
expect "regel 9: SparkTheme.swift, där tokens och länkhjälparna bor, får använda systemets länkstil" 0 "" strings_check --no-baseline
# The tree as it is: no loose status colour, and the list agrees with the marked lines.
expect "det riktiga trädet: inga lösa statusfärger, och listan stämmer med de markerade raderna" 0 "keep a category colour" "$ROOT/Tools/check-strings.py" --no-baseline
expect "det riktiga trädet: inget systemblått och ingen systemaccent (regel 9), och listan stämmer" 0 "blue line(s) in" "$ROOT/Tools/check-strings.py" --no-baseline
rm -rf "$STR_WORK"

print -- "\nTestservern (Tools/test-server.sh) och skripten som bara talar med den, utan att något startas:"
TS_VP=${VP:-$ROOT/../videoproducer}; [[ -d "$TS_VP/server" ]] || TS_VP="$HOME/Projekt/videoproducer"; TS_VP=${TS_VP:A}
ts_fn() { zsh -c "TEST_SERVER_FUNCTIONS_ONLY=1 source '$ROOT/Tools/test-server.sh'; set +e; $1"; }
expect "ingen adress alls är den inbyggda databasen: går igenom" 0 "" ts_fn 'test_database_refusal ""'
expect "en databas som heter flimmer_test: går igenom" 0 "" ts_fn 'test_database_refusal postgresql://u:hemligt@localhost:5432/flimmer_test'
expect "flimmer_test_2 med frågedel: går igenom" 0 "" ts_fn 'test_database_refusal "postgres://u:hemligt@localhost/flimmer_test_2?sslmode=disable"'
expect "DATABASE_URL mot videoproducer: vägras, med namnet" 1 "the database is videoproducer" ts_fn 'test_database_refusal postgresql://u:hemligt@localhost:5432/videoproducer'
expect "… och provserverns kopia flimmer_live: vägras" 1 "the database is flimmer_live" ts_fn 'test_database_refusal postgresql://u:hemligt@localhost/flimmer_live'
expect "… och ett namn som bara slutar på flimmer_test: vägras" 1 "never anything else" ts_fn 'test_database_refusal postgresql://u:hemligt@localhost/my_flimmer_test'
expect "… och en adress utan databasnamn: vägras" 1 "not named" ts_fn 'test_database_refusal postgresql://u:hemligt@localhost/'
out=$(ts_fn 'test_database_refusal postgresql://u:hemligt@localhost:5432/videoproducer' 2>&1)
[[ "$out" != *hemligt* && "$out" != *"u:"* ]] && ok "vägran skriver aldrig ut adressen" || fail "vägran skriver aldrig ut adressen" "$out"
expect "miljön som skriptet bygger: går igenom sin egen kontroll" 0 "" ts_fn 'test_server_env_refusal "$(test_server_env 3998 /u)"'
expect "samma miljö med DATABASE_URL mot videoproducer: skriptet faller" 1 "the database is videoproducer" \
  ts_fn 'test_server_env_refusal "$(test_server_env 3998 /u postgresql://u:p@localhost/videoproducer)"'
expect "… utan FLIMMER_NO_DOTENV=1: faller" 1 "FLIMMER_NO_DOTENV=1 is not in" ts_fn 'e=$(test_server_env 3998 /u); test_server_env_refusal "${e/FLIMMER_NO_DOTENV=1/X=1}"'
expect "… utan testläget: faller" 1 "FLIMMER_TEST_SERVER=1 is not in" ts_fn 'e=$(test_server_env 3998 /u); test_server_env_refusal "${e/FLIMMER_TEST_SERVER=1/X=1}"'
expect "… med en leverantörsnyckel satt: faller" 1 "FAL_KEY is not empty" ts_fn 'e=$(test_server_env 3998 /u); test_server_env_refusal "${e/FAL_KEY=/FAL_KEY=abc}"'
expect "… utan egen uppladdningsmapp: faller" 1 "UPLOADS_DIR is not set" ts_fn 'e=$(test_server_env 3998 ""); test_server_env_refusal "$e"'
out=$(DATABASE_URL=postgresql://u:hemligt@localhost/videoproducer FAL_KEY=abc ts_fn 'test_server_env 3998 /u')
[[ "$out" != *DATABASE_URL* && "$out" == *$'\nFAL_KEY=\n'* && "$out" != *abc* ]] \
  && ok "anroparens DATABASE_URL och nycklar följer inte med in i serverns miljö" || fail "anroparens DATABASE_URL och nycklar följer inte med in i serverns miljö"
if [[ -d "$TS_VP/server" ]]; then
  expect "--check med TEST_DATABASE_URL mot videoproducer: faller, startar inget" 1 "the database is videoproducer" \
    env VP="$TS_VP" TEST_DATABASE_URL=postgresql://u:p@localhost/videoproducer "$ROOT/Tools/test-server.sh" --check
  expect "--check med anroparens DATABASE_URL mot videoproducer: den inbyggda databasen ändå" 0 "the embedded database, in memory" \
    env VP="$TS_VP" DATABASE_URL=postgresql://u:p@localhost/videoproducer "$ROOT/Tools/test-server.sh" --check
  # The server's own rule (src/lib/test-server.ts), on injected values: nothing is started,
  # no database is opened.
  ts_rule() { (cd "$TS_VP/server" && node --import tsx -e "import('./src/lib/test-server.ts').then((m) => { const r = m.testServerRefusal({ guardLoaded: true, noDotenv: true, ownUploads: true, driver: 'pglite', storedKeys: 0, ...$1 }); if (r) { console.error(r); process.exit(1); } })"); }
  expect "serverns regel: inga lagrade nycklar, nätvakten laddad: får starta" 0 "" ts_rule '{}'
  expect "serverns regel: EN lagrad nyckel: start vägras" 1 "holds 1 stored provider key" ts_rule '{ storedKeys: 1 }'
  expect "serverns regel: tre lagrade nycklar: start vägras" 1 "holds 3 stored provider key" ts_rule '{ storedKeys: 3 }'
  expect "serverns regel: utan nätvakt: start vägras" 1 "network guard" ts_rule '{ guardLoaded: false }'
  expect "serverns regel: Postgres mot videoproducer: start vägras" 1 'the database is "videoproducer"' ts_rule "{ driver: 'postgres', databaseUrl: 'postgresql://u:p@localhost/videoproducer' }"
else
  fail "servern finns inte i $TS_VP: serverns regel för testservern kunde inte provas (sätt VP=…)"
fi
ts_problem() { node --input-type=module -e "import { testServerProblem } from '$ROOT/Tools/lib/test-server.mjs'; const p = testServerProblem(process.argv[1], JSON.parse(process.argv[2])); if (p) { console.error(p); process.exit(1); }" "$1" "$2"; }
TS_OK='{"name":"flimmer-server","testServer":{"networkGuard":true,"database":"pglite:memory","uploadsDir":"/x/uploads"}}'
expect "E2E-skripten: en testserver på den här Macen godtas" 0 "" ts_problem http://localhost:3998 "$TS_OK"
expect "… en server som inte säger testServer (ägarens egen): vägras" 1 'does not say it is a test server' ts_problem http://localhost:3001 '{"name":"flimmer-server","status":"ok"}'
expect "… utan nätvakt: vägras" 1 "does not have the network guard loaded" ts_problem http://localhost:3998 '{"name":"flimmer-server","testServer":{"networkGuard":false,"database":"pglite:memory","uploadsDir":"/x"}}'
expect "… databasen videoproducer: vägras" 1 'runs against the database "videoproducer"' ts_problem http://localhost:3998 '{"name":"flimmer-server","testServer":{"networkGuard":true,"database":"videoproducer","uploadsDir":"/x"}}'
expect "… en adress utanför den här Macen: vägras" 1 "is not a server on this machine" ts_problem https://flimmer.example "$TS_OK"
expect "… 169.254.169.254 som serveradress: vägras" 1 "is not a server on this machine" ts_problem http://169.254.169.254 "$TS_OK"
for script in bridge screenplay security snapshot; do
  f="$ROOT/Tools/$script-e2e.mjs"
  [[ "$(grep -c 'await requireTestServer()' "$f")" == 1 ]] && ! grep -qE "localhost:[0-9]+|server/\.env|server/uploads" "$f" \
    && [[ "$(grep -n 'requireTestServer()' "$f" | head -1 | cut -d: -f1)" -lt "$(grep -n 'await fetch(\|new WebSocket(' "$f" | head -1 | cut -d: -f1)" ]] \
    && ok "$script-e2e.mjs: frågar vem servern är före första anropet, ingen fast port, läser inte serverns .env eller uploads" \
    || fail "$script-e2e.mjs: frågar vem servern är före första anropet, ingen fast port, läser inte serverns .env eller uploads"
done
grep -q 'node "$ROOT/Tools/lib/test-server.mjs" --check' "$ROOT/Tools/check.sh" && ! grep -q 'docker compose exec' "$ROOT/Tools/check.sh" && ! grep -q 'cleanup-test-users.sh "\$CLEANUP_REGEX"$' "$ROOT/Tools/check.sh" \
  && ok "check.sh: kontrollerar testservern före serverstegen och rör aldrig ägarens databas" || fail "check.sh: kontrollerar testservern före serverstegen och rör aldrig ägarens databas"
! grep -qE "npm run dev|tsx watch" <(grep -v '^#' "$ROOT/Tools/test-server.sh") && grep -q 'exec env -i' "$ROOT/Tools/test-server.sh" && grep -q -- '--import "./\$GUARD"' "$ROOT/Tools/test-server.sh" \
  && ok "test-server.sh: startar med env -i och nätvakten, aldrig npm run dev" || fail "test-server.sh: startar med env -i och nätvakten, aldrig npm run dev"

print -- "\nInget naket npx i skripten (Tools/lib/npx-guard.zsh):"
source "$ROOT/Tools/lib/npx-guard.zsh"
NPX="$ROOT/build/npx-guard-test.$$"
rm -rf "$NPX"; mkdir -p "$NPX"
print -r -- $'#!/bin/zsh\ncd server && npx tsc --noEmit' > "$NPX/bare.sh"
expect "planterat: npx tsc i ett skript: faller, med fil och rad" 1 "bare.sh:2: cd server && npx tsc --noEmit" npx_guard "$NPX/bare.sh"
print -r -- $'(cd "$OUT" && npx drizzle-kit push)' > "$NPX/sub.sh"
expect "planterat: npx drizzle-kit i ett underskal: faller" 1 "sub.sh:1:" npx_guard "$NPX/sub.sh"
print -r -- $'{ "scripts": { "build": "npx tsc", "ok": "tsc" } }' > "$NPX/package.json"
expect "planterat: npx tsc i ett package.json-skript: faller" 1 "package.json:1:" npx_guard "$NPX/package.json"
print -r -- $'FROM node\nCMD ["npx", "vite", "--host"]' > "$NPX/Dockerfile"
expect "planterat: CMD [\"npx\", \"vite\"] i en Dockerfile: faller" 1 "Dockerfile:2:" npx_guard "$NPX/Dockerfile"
print -r -- $'#!/bin/zsh\n# Run: npx tsx scripts/x.ts\n./node_modules/.bin/tsc --noEmit\nnpx --no tsc --noEmit\nnpx --offline tsc\nnpx --no-install tsc\necho "$(sips -g pixelWidth x)" snpx tsc' > "$NPX/fine.sh"
expect "lokal binär, npx --no, --offline, --no-install och en kommentar: går igenom" 0 "" npx_guard "$NPX/fine.sh"
print -r -- $'CMD ["npx", "--no", "vite", "--host"]' > "$NPX/Dockerfile.ok"
expect "CMD [\"npx\", \"--no\", \"vite\"]: går igenom" 0 "" npx_guard "$NPX/Dockerfile.ok"
rm -rf "$NPX"
# The real scripts: this repository's Tools/ and scripts/, and the server's scripts, package
# files and Dockerfiles. (This file and the guard itself only name npx in patterns and plants.)
npx_own=("$ROOT"/Tools/*.sh(N) "$ROOT"/Tools/*.mjs(N) "$ROOT"/Tools/*.py(N) "$ROOT"/Tools/lib/*(N.) "$ROOT"/scripts/*(N.) "$ROOT"/.github/workflows/*(N.))
npx_own=(${npx_own:#*/Tools/test-scripts.sh}); npx_own=(${npx_own:#*/Tools/lib/npx-guard.zsh})
expect "appens skript (Tools/, scripts/, CI): inget naket npx" 0 "" npx_guard $npx_own
NPX_VP=${VP:-$ROOT/../videoproducer}; [[ -d "$NPX_VP/server" ]] || NPX_VP="$HOME/Projekt/videoproducer"; NPX_VP=${NPX_VP:A}
if [[ -d "$NPX_VP/server" ]]; then
  npx_server=("$NPX_VP"/scripts/*(N.) "$NPX_VP"/server/scripts/*(N.) "$NPX_VP"/package.json "$NPX_VP"/{server,client,shared}/package.json(N) "$NPX_VP"/{server,client}/Dockerfile(N) "$NPX_VP"/docker-compose.yml(N) "$NPX_VP"/.github/workflows/*(N.))
  expect "serverns skript, package.json och Dockerfiler (${NPX_VP:t}): inget naket npx" 0 "" npx_guard $npx_server
else
  fail "servern finns inte i $NPX_VP: dess skript kunde inte kontrolleras (sätt VP=…)"
fi
[[ -x "$ROOT/Tools/commit-checked.sh" ]] && grep -q './node_modules/.bin/tsc --noEmit' "$ROOT/Tools/commit-checked.sh" && grep -q 'node_modules/.bin/tsc is missing' "$ROOT/Tools/commit-checked.sh" \
  && ok "commit-checked.sh --server: den lokala tsc, med ett tydligt fel när den saknas" || fail "commit-checked.sh --server: den lokala tsc, med ett tydligt fel när den saknas"

print -- "\nInstallationsskript och npm:s versionskoll (Tools/live-server.sh code, alla skript som kör npm):"
NP="$ROOT/build/native-parts-test.$$"
rm -rf "$NP"; mkdir -p "$NP"/{checkout,copy,copy-old,copy-none,checkout-unbuilt}/node_modules
np_pkg() { mkdir -p "$1/$2"; print -r -- "{\"name\":\"$2\",\"version\":\"$3\"}" > "$1/$2/package.json"; }
np_pkg "$NP/checkout/node_modules" bcrypt 5.1.1; mkdir -p "$NP/checkout/node_modules/bcrypt/lib/binding/napi-v3"; print built > "$NP/checkout/node_modules/bcrypt/lib/binding/napi-v3/bcrypt_lib.node"
np_pkg "$NP/checkout/node_modules" canvas 3.2.1; mkdir -p "$NP/checkout/node_modules/canvas/build/Release"; print built > "$NP/checkout/node_modules/canvas/build/Release/canvas.node"
np_pkg "$NP/copy/node_modules" bcrypt 5.1.1; np_pkg "$NP/copy/node_modules" canvas 3.2.1
np_fn() { zsh -c "LIVE_SERVER_FUNCTIONS_ONLY=1 source '$ROOT/Tools/live-server.sh'; set +e; $1"; }
expect "samma versioner: de inbyggda delarna tas ur checkouten" 0 "native part of canvas 3.2.1: taken from the checkout" \
  np_fn "native_parts_from_checkout '$NP/checkout/node_modules' '$NP/copy/node_modules'"
[[ "$(cat "$NP/copy/node_modules/bcrypt/lib/binding/napi-v3/bcrypt_lib.node" 2>/dev/null)" == built && -f "$NP/copy/node_modules/canvas/build/Release/canvas.node" ]] \
  && ok "… och ligger sedan i kopian (bcrypt_lib.node, canvas.node)" || fail "… och ligger sedan i kopian (bcrypt_lib.node, canvas.node)"
np_pkg "$NP/copy-old/node_modules" bcrypt 6.0.0; np_pkg "$NP/copy-old/node_modules" canvas 3.2.1
expect "en annan version av bcrypt i kopian: stannar och säger det" 1 "bcrypt 6.0.0 needs its native part, and the checkout has 5.1.1" \
  np_fn "native_parts_from_checkout '$NP/checkout/node_modules' '$NP/copy-old/node_modules'"
[[ ! -e "$NP/copy-old/node_modules/bcrypt/lib" ]] && ok "… och lägger ingen del av fel version i kopian" || fail "… och lägger ingen del av fel version i kopian"
expect "en kopia utan paketen: inget att ta, går igenom" 0 "" np_fn "native_parts_from_checkout '$NP/checkout/node_modules' '$NP/copy-none/node_modules'"
np_pkg "$NP/checkout-unbuilt/node_modules" bcrypt 5.1.1; np_pkg "$NP/checkout-unbuilt/node_modules" canvas 3.2.1
expect "checkouten har paketet men inte den byggda delen: stannar" 1 "has no built native part in the checkout" \
  np_fn "native_parts_from_checkout '$NP/checkout-unbuilt/node_modules' '$NP/copy/node_modules'"
rm -rf "$NP"
LS="$ROOT/Tools/live-server.sh"
grep -q 'local how="--offline --ignore-scripts" fetch=0' "$LS" && [[ "$(grep -c 'npm ci ' <(grep -v '^ *#' "$LS"))" == 1 ]] && grep -q 'npm ci --no-audit --no-fund ${=how}' "$LS" \
  && ok "live-server code: det enda npm ci körs med --offline --ignore-scripts utan --fetch" || fail "live-server code: det enda npm ci körs med --offline --ignore-scripts utan --fetch"
! grep -vE '^ *#' "$ROOT"/Tools/*.sh "$ROOT"/scripts/*.sh | grep -v "test-scripts.sh" | grep -qE 'npm (install|i|add|update|exec)( |$)' \
  && ok "inget skript kör npm install, add, update eller exec" || fail "inget skript kör npm install, add, update eller exec"
for f in "$ROOT"/Tools/*.sh "$ROOT"/scripts/*.sh; do
  [[ "${f:t}" == test-scripts.sh ]] && continue
  # A script that runs npm or npx itself, or the server's payload script (which runs npm prune).
  grep -vE '^ *#' "$f" | grep -qE '(^|[^A-Za-z0-9_.-])(npm|npx) |build-standalone-payload\.sh"? ' || continue
  if [[ "${f:t}" == test-server.sh ]]; then
    grep -q 'print -r -- "NPM_CONFIG_UPDATE_NOTIFIER=false"' "$f" && ok "${f:t}: NPM_CONFIG_UPDATE_NOTIFIER=false i serverns miljö" || fail "${f:t}: NPM_CONFIG_UPDATE_NOTIFIER=false i serverns miljö"
  else
    grep -q '^export NPM_CONFIG_UPDATE_NOTIFIER=false$' "$f" && ok "${f:t}: exporterar NPM_CONFIG_UPDATE_NOTIFIER=false" || fail "${f:t}: kör npm eller npx utan att exportera NPM_CONFIG_UPDATE_NOTIFIER=false"
  fi
done

# `env -i` drops what the script exported: an npm run under it asked the registry about
# npm@latest (pass 9, live-server.sh db:migrate). Statically: every command that starts with
# `env -i` (its continuation lines joined) and runs npm or npx names NPM_CONFIG_UPDATE_NOTIFIER=false
# itself. Then live-server.sh's functions that run npm under `env -i` are run with an npm of
# the test's own first in PATH, which fails when the variable is not false: nothing is asked.
npm_env_guard() {
  /usr/bin/python3 -I - "$@" <<'PY'
import re, sys
bad = []
for name in sys.argv[1:]:
    lines = open(name, encoding="utf-8").read().split("\n")
    n = 0
    while n < len(lines):
        start, text = n, lines[n]
        while text.endswith("\\") and n + 1 < len(lines):
            n += 1
            text = text[:-1] + " " + lines[n]
        n += 1
        if text.lstrip().startswith("#"):
            continue
        for part in re.split(r"(?<![\\])(?:&&|\|\||;|\|)", text):
            if re.search(r"(^|[\s(])env\s+-i(\s|$)", part) and re.search(r"(^|[\s(])(npm|npx)\s", part) \
               and "NPM_CONFIG_UPDATE_NOTIFIER=false" not in part:
                bad.append(f"{name.split('/')[-1]}:{start + 1}: env -i runs npm without NPM_CONFIG_UPDATE_NOTIFIER=false")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
}
NE="$ROOT/build/npm-env-test.$$"
rm -rf "$NE"; mkdir -p "$NE"
print -r -- $'#!/bin/zsh\nexport NPM_CONFIG_UPDATE_NOTIFIER=false\n(cd x && env -i PATH="$PATH" HOME="$HOME" \\\n   FOO=1 npm run db:migrate 2>&1 | tail -5)' > "$NE/bad.sh"
expect "planterat: env -i före npm utan variabeln, över två rader: faller, med fil och rad" 1 "bad.sh:3: env -i runs npm without NPM_CONFIG_UPDATE_NOTIFIER=false" npm_env_guard "$NE/bad.sh"
print -r -- $'#!/bin/zsh\n(cd x && env -i PATH="$PATH" NPM_CONFIG_UPDATE_NOTIFIER=false \\\n   npm run build)\nexec env -i "${(@f)environment}" node src/index.ts\n# env -i PATH=x npm run y\nnpm run z' > "$NE/fine.sh"
expect "env -i med variabeln, env -i som kör node, en kommentar, npm utan env -i: går igenom" 0 "" npm_env_guard "$NE/fine.sh"
# (This file only names `env -i` with npm in its plants.)
NE_FILES=("$ROOT"/Tools/*.sh(N) "$ROOT"/Tools/lib/*.zsh(N) "$ROOT"/scripts/*.sh(N))
NE_FILES=(${NE_FILES:#*/test-scripts.sh})
expect "varje env -i i Tools/ och scripts/ som kör npm har NPM_CONFIG_UPDATE_NOTIFIER=false" 0 "" npm_env_guard $NE_FILES
# The fake npm: refuses (status 97, and says so) unless NPM_CONFIG_UPDATE_NOTIFIER is false.
mkdir -p "$NE/bin" "$NE/root/Tools" "$NE/flimmer-live/code/server" "$NE/vp/server"
print -r -- $'#!/bin/sh\n[ "$NPM_CONFIG_UPDATE_NOTIFIER" = false ] || { echo "fake npm: NPM_CONFIG_UPDATE_NOTIFIER is \\"${NPM_CONFIG_UPDATE_NOTIFIER:-unset}\\": npm would ask the registry about npm@latest ($*)"; exit 97; }\necho "fake npm ran: $*"' > "$NE/bin/npm"
print -r -- $'#!/bin/sh\nexit 0' > "$NE/root/Tools/pg-ref.sh"
chmod +x "$NE/bin/npm" "$NE/root/Tools/pg-ref.sh"
# live-server.sh's functions with everything that would reach something real replaced: the
# database url (never read from a .env), pg (no docker), pg-ref.sh, the stored keys, and LIVE.
ne_fn() {
  env PATH="$NE/bin:$PATH" VP="$NE/vp" LIVE="$NE/flimmer-live" zsh -c "LIVE_SERVER_FUNCTIONS_ONLY=1 source '$ROOT/Tools/live-server.sh'; set +e
    ROOT='$NE/root'; LIVE='$NE/flimmer-live'
    live_db_url() { print -r -- postgresql://fake.invalid/flimmer_live; }
    pg() { print -u2 -- 'pg called'; return 1; }
    stored_keys() { print -r -- 0; }
    $1"
}
expect "låtsas-npm: utan variabeln faller den (så att provet kan falla)" 97 "npm would ask the registry" env -u NPM_CONFIG_UPDATE_NOTIFIER "$NE/bin/npm" run x
expect "live-server migrations (db, migrate): npm under env -i har variabeln" 0 "fake npm ran: run db:migrate" ne_fn run_migrations
expect "live-server normalize-dry: npm under env -i har variabeln" 0 "fake npm ran: run normalize:urls" ne_fn do_normalize_dry
expect "live-server script media:check: npm under env -i har variabeln" 0 "fake npm ran: run --silent media:check" ne_fn "do_readonly_script media:check"
expect "live-server script scripts:repair-content: torrt, med --ids vidare" 0 "fake npm ran: run --silent scripts:repair-content -- --ids 30f273fe-803c-4f2a-bd6c-ec009dd0fdc8" ne_fn "do_readonly_script scripts:repair-content --ids 30f273fe-803c-4f2a-bd6c-ec009dd0fdc8"
expect "live-server encrypt: npm under env -i har variabeln, alla tre körningarna" 0 "fake npm ran: run --silent secrets:encrypt -- --apply" ne_fn do_encrypt
out=$(ne_fn "do_encrypt; do_normalize_dry; run_migrations; do_readonly_script purge:assets" 2>&1)
[[ "$out" != *"fake npm: NPM_CONFIG"* && "$(print -r -- "$out" | grep -c 'fake npm ran')" == 6 ]] \
  && ok "… sex npm-körningar under env -i, ingen utan variabeln" || fail "… sex npm-körningar under env -i, ingen utan variabeln" "$out"
rm -rf "$NE"

print -- "\nProvserverns databaskopia (Tools/live-server.sh db): inte igen från samma dump, --force, diskraden:"
# live-server.sh's functions against a made-up Postgres (pg: a function of this test that keeps
# the "copy" as files: whether it is there, its schema, what was restored into it) and made-up
# dumps; pg-ref.sh, npm and Docker's disk image are the test's own, and a docker that refuses
# (and says so in its log) is first in PATH, so nothing here can reach the owner's Postgres.
DR="$ROOT/build/live-db-test.$$"
rm -rf "$DR"; mkdir -p "$DR"/{bin,root/Tools,backups,flimmer-live/code/server/node_modules,vp/server,pg}
print -r -- $'#!/bin/sh\necho "docker $*" >> "'"$DR"$'/docker.log"\nexit 99' > "$DR/bin/docker"
print -r -- $'#!/bin/sh\necho "fake npm ran: $*"' > "$DR/bin/npm"
print -r -- $'#!/bin/sh\necho "pg-ref $*" >> "'"$DR"$'/pg-ref.log"\nexit 0' > "$DR/root/Tools/pg-ref.sh"
chmod +x "$DR/bin/docker" "$DR/bin/npm" "$DR/root/Tools/pg-ref.sh"
print -r -- "fix/d" > "$DR/flimmer-live/code/REF"; print -r -- "0c623d6" > "$DR/flimmer-live/code/REVISION"
print -r -- "schema=1,2,3 dump A" > "$DR/backups/videoproducer-a.dump"
print -r -- "schema=1,2,3 dump B" > "$DR/backups/videoproducer-b.dump"
head -c 204800 /dev/zero > "$DR/Docker.raw"
cat > "$DR/fake-pg.zsh" <<'FAKE'
# The made-up Postgres: $PGD/exists (the copy is there), $PGD/schema, $PGD/restores (one line per pg_restore).
pg() {
  local all="$*"
  print -r -- "pg $all" >> "$PGD/calls"
  case "$all" in
    *pg_restore*) [[ -f "$PGD/fail-restore" ]] && return 1
                  local body; body=$(cat); print -r -- "$body" >> "$PGD/restores"
                  print -r -- "${${body#schema=}%% *}" > "$PGD/schema"; return 0 ;;
    *dropdb*)     rm -f "$PGD/exists" "$PGD/schema"; return 0 ;;
    *createdb*)   : > "$PGD/exists"; return 0 ;;
    *"from pg_database"*) [[ -f "$PGD/exists" ]] && print 1; return 0 ;;
    *to_regclass*) [[ -f "$PGD/exists" ]] || return 2; [[ -f "$PGD/schema" ]] && print t || print f; return 0 ;;
    *string_agg*) [[ -f "$PGD/exists" ]] || return 2; cat "$PGD/schema"; return 0 ;;
    *"count(*)"*) print 3; return 0 ;;
    *) return 0 ;;
  esac
}
live_db_url() { print -r -- postgresql://fake.invalid/flimmer_live; }
stored_keys() { print -r -- 0; }
FAKE
# dr_db <args…>: do_db as `db` runs it (set -e kept: not on the left of && or ||, where zsh
# would not stop on an error), then whether it was skipped.
dr_db() {
  env PATH="$DR/bin:$PATH" VP="$DR/vp" LIVE="$DR/flimmer-live" PGD="$DR/pg" DOCKER_DISK_IMAGE="${DR_IMAGE-$DR/Docker.raw}" FLIMMER_DISK_GUARD_HOME="$DR" \
    zsh -c "LIVE_SERVER_FUNCTIONS_ONLY=1 source '$ROOT/Tools/live-server.sh'; ROOT='$DR/root'; BACKUPS='$DR/backups'; source '$DR/fake-pg.zsh'
      do_db $*; print -r -- \"skipped=\$DB_SKIPPED\""
}
dr_restores() { [[ -f "$DR/pg/restores" ]] && grep -c '^schema=' "$DR/pg/restores" || print 0; }
DA="$DR/backups/videoproducer-a.dump"; DB_B="$DR/backups/videoproducer-b.dump"
SHA_A=$(shasum -a 256 "$DA" | awk '{print $1}')
out=$(dr_db "'$DA'" 2>&1); rc=$?
[[ $rc == 0 && "$out" == *"▸ database flimmer_live from videoproducer-a.dump"* && "$out" == *"restored: 3 projects, 3 assets"* && "$out" == *"fake npm ran: run db:migrate"* && "$out" == *"skipped=0"* && "$(dr_restores)" == 1 ]] \
  && ok "första gången: kopian återställs ur dumpen och migreras" || fail "första gången: kopian återställs ur dumpen och migreras" "$rc $out"
RF="$DR/flimmer-live/code/RESTORED"
[[ -f "$RF" && "$(sed -n 's/^sha256=//p' "$RF")" == "$SHA_A" && "$(sed -n 's/^schema=//p' "$RF")" == "1,2,3" && "$(sed -n 's/^dump=//p' "$RF")" == videoproducer-a.dump && -f "$DR/flimmer-live/code/REF" ]] \
  && ok "… och RESTORED bredvid REF och REVISION har dumpens sha256, kopians schema och dumpens namn" || fail "… och RESTORED har dumpens sha256 och kopians schema" "$(cat "$RF" 2>&1)"
[[ "$out" == *"  disk: home volume "*" GB free before, "*" GB after ("*" GB); Docker disk image 0.0 GB before, 0.0 GB after (+0.0 GB)"* ]] \
  && ok "… med en rad om diskåtgången: hemvolymen före och efter, Docker-avbildens storlek" || fail "… med en rad om diskåtgången" "$out"
out=$(dr_db "'$DA'" 2>&1); rc=$?
[[ $rc == 0 && "$out" == *"already restored from videoproducer-a.dump (sha256 ${SHA_A[1,12]}…, schema 3), not restored again; 'Tools/live-server.sh db --force' restores it anyway"* && "$out" == *"skipped=1"* \
   && "$(dr_restores)" == 1 && "$out" != *"dropdb"* && "$out" != *"disk:"* && "$out" != *"fake npm"* ]] \
  && ok "samma dump, samma schema: hoppar över, säger det på en rad, återställer och migrerar inget" || fail "samma dump, samma schema: hoppar över" "$rc $out"
[[ "$(print -r -- "$out" | grep -c .)" == 2 ]] && ok "… en rad (och provets egen)" || fail "… en rad" "$out"
out=$(dr_db --force "'$DA'" 2>&1); rc=$?
[[ $rc == 0 && "$out" == *"from videoproducer-a.dump (--force)"* && "$(dr_restores)" == 2 && "$out" == *"disk:"* && "$out" == *"skipped=0"* ]] \
  && ok "--force återställer ändå" || fail "--force återställer ändå" "$rc $out"
out=$(dr_db "'$DA'" --force 2>&1)
[[ "$(dr_restores)" == 3 ]] && ok "… också efter dumpen" || fail "… också efter dumpen" "$out"
out=$(dr_db "'$DB_B'" 2>&1)
[[ "$out" == *"from videoproducer-b.dump"* && "$(dr_restores)" == 4 && "$(sed -n 's/^dump=//p' "$RF")" == videoproducer-b.dump ]] \
  && ok "en annan dump: återställs" || fail "en annan dump: återställs" "$out"
print -r -- "1,2,3,4" > "$DR/pg/schema"
out=$(dr_db "'$DB_B'" 2>&1)
[[ "$(dr_restores)" == 5 && "$out" != *"already restored"* ]] && ok "samma dump men kopians schema har ändrats sedan (migrate): återställs" || fail "kopians schema har ändrats: återställs" "$out"
rm -f "$DR/pg/exists"
out=$(dr_db "'$DB_B'" 2>&1)
[[ "$(dr_restores)" == 6 ]] && ok "samma dump men kopian finns inte (eller går inte att läsa): återställs" || fail "kopian finns inte: återställs" "$out"
cp "$DB_B" "$DR/backups/videoproducer-b2.dump"; print -r -- "ändrad" >> "$DB_B"
out=$(dr_db "'$DB_B'" 2>&1)
[[ "$(dr_restores)" == 7 ]] && ok "samma namn, annat innehåll (annan sha256): återställs" || fail "samma namn, annat innehåll: återställs" "$out"
: > "$DR/pg/fail-restore"
out=$(dr_db --force "'$DB_B'" 2>&1); rc=$?
rm -f "$DR/pg/fail-restore"
[[ $rc != 0 && ! -f "$RF" ]] && ok "en återställning som faller halvvägs: RESTORED är borta (en halv kopia räknas aldrig som dumpens)" || fail "en återställning som faller halvvägs: RESTORED är borta" "$rc $(cat "$RF" 2>&1)"
out=$(dr_db "'$DB_B'" 2>&1)
[[ "$out" != *"already restored"* && "$(dr_restores)" == 8 ]] && ok "… och nästa db återställer" || fail "… och nästa db återställer" "$out"
out=$(DR_IMAGE="$DR/finns-inte.raw" dr_db --force "'$DB_B'" 2>&1)
[[ "$out" == *"Docker disk image: size not readable (finns-inte.raw)"* && "$out" == *"home volume "*" GB free before"* ]] \
  && ok "Docker-avbilden går inte att läsa: raden säger det, hemvolymen står ändå" || fail "Docker-avbilden går inte att läsa" "$out"
[[ ! -s "$DR/docker.log" ]] && ok "docker anropades aldrig (allt gick genom låtsas-pg)" || fail "docker anropades aldrig" "$(cat "$DR/docker.log")"
# (The restore that failed above stops at the error, as before, and keeps its reference: one up more.)
[[ "$(grep -c 'pg-ref up' "$DR/pg-ref.log")" == "$(( $(grep -c 'pg-ref down' "$DR/pg-ref.log") + 1 ))" ]] \
  && ok "pg-ref up och down i par, också när db hoppar över (utom den som föll, som förut)" || fail "pg-ref up och down i par" "$(sort "$DR/pg-ref.log" | uniq -c)"
grep -q 'local restored_before=""; \[\[ -f "$RESTORED" \]\] && restored_before=$(cat "$RESTORED")' "$LS" && grep -q '\[\[ -n "$restored_before" \]\] && print -r -- "$restored_before" > "$RESTORED"' "$LS" \
  && ok "code behåller RESTORED när kodkopian byts" || fail "code behåller RESTORED när kodkopian byts"
grep -q '(( DB_SKIPPED )) || print -- "  the test account is gone with the old copy' "$LS" && ok "'db' som hoppar över säger inte att testkontot är borta" || fail "'db' som hoppar över säger inte att testkontot är borta"
rm -rf "$DR"

print -- "\nInga hämtningar utan ägarens ja (Tools/lib/fetch-guard.zsh, byggskripten, release.sh):"
[[ "${FLIMMER_NO_FETCH:-}" == 1 ]] && ok "skripttesterna kör med FLIMMER_NO_FETCH=1" || fail "skripttesterna kör med FLIMMER_NO_FETCH=1"
fg_fn() { zsh -c "source '$ROOT/Tools/lib/fetch-guard.zsh'; $1"; }
expect "FLIMMER_NO_FETCH=1: varje hämtning vägras, med vad som inte hämtades" 1 "FLIMMER_NO_FETCH=1: vägrar hämta arkivet från nätet. Inget hämtades." env FLIMMER_NO_FETCH=1 zsh -c "source '$ROOT/Tools/lib/fetch-guard.zsh'; fetch_guard arkivet"
expect "utan FLIMMER_NO_FETCH: vakten släpper igenom" 0 "" env -u FLIMMER_NO_FETCH zsh -c "source '$ROOT/Tools/lib/fetch-guard.zsh'; fetch_guard arkivet"
expect "utan --fetch: en hämtning vägras och --fetch nämns" 1 "kör igen med --fetch" env -u FLIMMER_NO_FETCH zsh -c "source '$ROOT/Tools/lib/fetch-guard.zsh'; fetch_needs_flag 0 källkoden"
expect "med --fetch: hämtningen får göras" 0 "" env -u FLIMMER_NO_FETCH zsh -c "source '$ROOT/Tools/lib/fetch-guard.zsh'; fetch_needs_flag 1 källkoden"
expect "med --fetch men FLIMMER_NO_FETCH=1: vägras ändå" 1 "FLIMMER_NO_FETCH=1" env FLIMMER_NO_FETCH=1 zsh -c "source '$ROOT/Tools/lib/fetch-guard.zsh'; fetch_needs_flag 1 källkoden"
NF="$ROOT/build/no-fetch-test.$$"
rm -rf "$NF"; mkdir -p "$NF"
if command -v gpg >/dev/null 2>&1; then
  expect "fetch-node.sh --verify med FLIMMER_NO_FETCH=1 och gott om plats: vägrar, hämtar inget" 1 "FLIMMER_NO_FETCH=1: vägrar hämta Node.js" \
    env FLIMMER_NO_FETCH=1 FLIMMER_VENDOR_SRC="$NF/node" "$ROOT/Tools/fetch-node.sh" --verify
  expect "fetch-node.sh --force med FLIMMER_NO_FETCH=1: vägrar" 1 "FLIMMER_NO_FETCH=1: vägrar hämta Node.js" \
    env FLIMMER_NO_FETCH=1 FLIMMER_VENDOR_SRC="$NF/node" "$ROOT/Tools/fetch-node.sh" --force
  [[ -z "$(find "$NF/node" -type f 2>/dev/null)" ]] && ok "… och ingen fil skrevs i nedladdningsmappen" || fail "… och ingen fil skrevs i nedladdningsmappen" "$(find "$NF/node" -type f)"
else
  ok "gpg finns inte här: fetch-node stannar redan på det (hämtar inget)"
fi
expect "build-ffmpeg.sh --force utan källkod på plats: vägrar hämta" 1 "FLIMMER_NO_FETCH=1: vägrar hämta ffmpeg" \
  env FLIMMER_NO_FETCH=1 FLIMMER_VENDOR_SRC="$NF/ffmpeg" "$ROOT/Tools/build-ffmpeg.sh" --force
expect "build-ffmpeg.sh --force --fetch med FLIMMER_NO_FETCH=1: vägrar ändå" 1 "FLIMMER_NO_FETCH=1: vägrar hämta ffmpeg" \
  env FLIMMER_NO_FETCH=1 FLIMMER_VENDOR_SRC="$NF/ffmpeg" "$ROOT/Tools/build-ffmpeg.sh" --force --fetch
expect "build-sparkle.sh --force utan källkod på plats: vägrar klona" 1 "FLIMMER_NO_FETCH=1: vägrar hämta Sparkle" \
  env FLIMMER_NO_FETCH=1 FLIMMER_VENDOR_SRC="$NF/sparkle" "$ROOT/Tools/build-sparkle.sh" --force
expect "build-sparkle.sh --force --fetch med FLIMMER_NO_FETCH=1: vägrar ändå" 1 "FLIMMER_NO_FETCH=1: vägrar hämta Sparkle" \
  env FLIMMER_NO_FETCH=1 FLIMMER_VENDOR_SRC="$NF/sparkle" "$ROOT/Tools/build-sparkle.sh" --force --fetch
[[ -z "$(find "$NF" -type f 2>/dev/null)" ]] && ok "inget hämtades: mapparna är tomma" || fail "inget hämtades: mapparna är tomma" "$(find "$NF" -type f | head -5)"
rm -rf "$NF"
expect "build-ffmpeg.sh: okänd flagga vägras" 2 "Okänd flagga" "$ROOT/Tools/build-ffmpeg.sh" --download
expect "build-sparkle.sh: okänd flagga vägras" 2 "Okänd flagga" "$ROOT/Tools/build-sparkle.sh" --download
FF="$ROOT/Tools/build-ffmpeg.sh"
# ffmpeg's signature: always checked, against a key file in the repository, never a fetched key.
! grep -v '^ *#' "$FF" | grep -q 'FFMPEG_KEY_URL"' && ! grep -v '^ *#' "$FF" | grep -q 'REQUIRE_GPG' \
  && [[ "$(grep -c 'gpg --batch --quiet --no-autostart --import "\$FFMPEG_KEY_FILE"' "$FF")" == 1 ]] \
  && ok "build-ffmpeg.sh: nyckeln importeras ur repots fil och hämtas aldrig; GPG är inte valfri" || fail "build-ffmpeg.sh: nyckeln importeras ur repots fil och hämtas aldrig; GPG är inte valfri"
ff_line() { grep -n "$1" "$FF" | head -1 | cut -d: -f1; }
[[ "$(ff_line 'gpg finns inte. ffmpeg-källkodens signatur')" -lt "$(ff_line 'tar -xJf')" && "$(ff_line 'releasenyckel finns inte i repot')" -lt "$(ff_line 'tar -xJf')" \
   && "$(ff_line 'inte giltig eller inte gjord av')" -lt "$(ff_line 'tar -xJf')" ]] \
  && ok "build-ffmpeg.sh: utan gpg, utan nyckelfil eller med fel signatur packas inget upp" || fail "build-ffmpeg.sh: utan gpg, utan nyckelfil eller med fel signatur packas inget upp"
[[ "$(grep -c 'curl ' <(grep -v '^ *#' "$FF"))" == 3 ]] && ! grep -B3 'curl ' <(grep -v '^ *#' "$FF") | grep -q 'ffmpeg-devel' \
  && ok "build-ffmpeg.sh: bara arkivet och dess signatur kan hämtas, och bara bakom --fetch" || fail "build-ffmpeg.sh: bara arkivet och dess signatur kan hämtas, och bara bakom --fetch"
if [[ -f "$ROOT/Tools/keys/ffmpeg-devel.asc" ]]; then
  ok "ffmpegs releasenyckel finns i repot (Tools/keys/ffmpeg-devel.asc)"
  # The file's own fingerprint against the one the script pins. No network, and nothing of the user's is
  # touched: `--show-keys` only reads the file, and gpg's home is a folder in build/, removed after.
  if command -v gpg >/dev/null 2>&1; then
    FF_PINNED=$(sed -n 's/^FFMPEG_KEY_FINGERPRINT=//p' "$FF")
    FF_GPGHOME="$ROOT/build/ffkey-test.$$"; rm -rf "$FF_GPGHOME"; mkdir -p "$FF_GPGHOME"; chmod 700 "$FF_GPGHOME"
    FF_PRIMARY=$(GNUPGHOME="$FF_GPGHOME" gpg --batch --no-autostart --show-keys --with-colons "$ROOT/Tools/keys/ffmpeg-devel.asc" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')
    rm -rf "$FF_GPGHOME"
    [[ -n "$FF_PINNED" && "$FF_PRIMARY" == "$FF_PINNED" ]] \
      && ok "… och dess fingeravtryck är det build-ffmpeg.sh pinnar ($FF_PINNED)" \
      || fail "… och dess fingeravtryck är det build-ffmpeg.sh pinnar" "filen: ${FF_PRIMARY:-(gick inte att läsa)}, pinnat: ${FF_PINNED:-(saknas)}"
  else
    print -- "  – gpg finns inte här: nyckelfilens fingeravtryck kontrollerades inte"
  fi
else
  print -- "  – ffmpegs releasenyckel finns INTE i repot (Tools/keys/ffmpeg-devel.asc): build-ffmpeg.sh vägrar bygga tills ägaren lagt dit den"
fi
BS="$ROOT/Tools/build-sparkle.sh"
grep -q 'PACKAGE_FLAGS+=(-disableAutomaticPackageResolution -skipPackageUpdates)' "$BS" && [[ "$(grep -c '"${PACKAGE_FLAGS\[@\]}"' "$BS")" == 2 ]] \
  && [[ "$(grep -c 'git .*clone' <(grep -v '^ *#' "$BS"))" == 1 ]] && grep -B4 'git .*clone' "$BS" | grep -q 'fetch_needs_flag \$FETCH' \
  && ok "build-sparkle.sh: paketen löses ur den behållna mappen utan nät; klon bara bakom --fetch" || fail "build-sparkle.sh: paketen löses ur den behållna mappen utan nät; klon bara bakom --fetch"
RS="$ROOT/Tools/release.sh"
grep -q '^  export FLIMMER_NO_FETCH=1$' "$RS" && grep -q 'Tools/build-ffmpeg.sh "${VENDOR_FLAGS\[@\]}"' "$RS" && grep -q 'Tools/build-sparkle.sh "${VENDOR_FLAGS\[@\]}"' "$RS" \
  && [[ "$(grep -n 'export FLIMMER_NO_FETCH=1' "$RS" | cut -d: -f1)" -lt "$(grep -n '^Tools/fetch-node.sh' "$RS" | cut -d: -f1)" ]] \
  && ok "release.sh: inga hämtningar i något läge utan --fetch, och det sägs före stegen" || fail "release.sh: inga hämtningar i något läge utan --fetch, och det sägs före stegen"
# Where the zip goes and what the DMG's link is called: the series' site contract puts each app's
# downloads under releases/ on its own domain (the publish tool uploads them there, Glimmer and
# Jämmer ship from there), and the link to /Applications has its standard name, as in Glimmer's DMG.
grep -qx 'DOWNLOAD_PREFIX="${DOWNLOAD_PREFIX:-https://flimmer.brattoo.com/releases/}"' "$RS" \
  && grep -q '"${DOWNLOAD_PREFIX}Flimmer-$VERSION.zip"' "$RS" && ! grep -q '\.com/download/' "$RS" \
  && ok "release.sh: appcastens zip ligger under https://flimmer.brattoo.com/releases/ (seriens kontrakt)" \
  || fail "release.sh: appcastens zip ligger under https://flimmer.brattoo.com/releases/ (seriens kontrakt)" "$(grep -n 'DOWNLOAD_PREFIX=' "$RS")"
# The Xcode scheme is named Flimmer (Organizer and the archive are named after it), and every
# script and document that builds the app names that scheme, never the old Spark.
spark_schemes=( ${(f)"$(git -C "$ROOT" grep -n -E -- '-scheme +"?Spark"?([^a-zA-Z]|$)' -- Tools docs README.md project.yml UITests 2>/dev/null)"} )
grep -qx '  Flimmer:' <(sed -n '/^schemes:/,$p' "$ROOT/project.yml") && ! grep -qx '  Spark:' <(sed -n '/^schemes:/,$p' "$ROOT/project.yml") \
  && (( ${#spark_schemes} == 0 )) && grep -q -- '-scheme Flimmer -configuration Release' "$RS" && grep -q 'ARCHIVE="$OUT/Flimmer.xcarchive"' "$RS" \
  && ok "Xcode-schemat heter Flimmer i project.yml, check.sh, release.sh och dokumenten" \
  || fail "Xcode-schemat heter Flimmer i project.yml, check.sh, release.sh och dokumenten" "${(F)spark_schemes}"
# The appcast's language is the public release's, English (an English Mac and every Mac without
# Swedish gets English; block fixes-b, P2), and there is one.
[[ "$(grep -c '<language>' "$ROOT/Tools/lib/release-steps.zsh")" == 1 ]] && grep -qx '    <language>en</language>' "$ROOT/Tools/lib/release-steps.zsh" \
  && ok "release.sh: appcastens språk är en (Tools/lib/release-steps.zsh)" || fail "release.sh: appcastens språk är en (Tools/lib/release-steps.zsh)" "$(grep -n '<language>' "$ROOT/Tools/lib/release-steps.zsh")"
dmg_links=( ${(f)"$(grep -E '^[[:space:]]*ln -s /Applications ' "$RS")"} )
[[ ${#dmg_links} == 1 && "${dmg_links[1]}" == 'ln -s /Applications "$OUT/dmg/Applications"' ]] \
  && ok "release.sh: DMG:ns länk till /Applications heter Applications" \
  || fail "release.sh: DMG:ns länk till /Applications heter Applications" "${(F)dmg_links}"

print -- "\nReleaseskriptets steg och repetitionsläget (Tools/lib/release-steps.zsh, release.sh --rehearsal), utan bygge:"
RSL="$ROOT/Tools/lib/release-steps.zsh"
RT="$ROOT/build/release-steps-test.$$"
rm -rf "$RT"; mkdir -p "$RT"
rs_fn() { zsh -c "source '$RSL'; set +e; $1"; }

# -- The appcast: the channel's <link> is the site, never the feed's own address. --
expect "appcasten skrivs och klarar xmllint" 0 "" \
  rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.3 1001 27.0 'http://127.0.0.1:8765/releases/Flimmer-1.2.3.zip' 1234 'U0lHTkFUVVJF' '<!-- prov -->' ' (rehearsal)'"
ac_read() { xmllint --xpath "$1" "$RT/appcast.xml" 2>/dev/null; }
[[ "$(ac_read 'string(/rss/channel/link)')" == "https://flimmer.brattoo.com/" ]] \
  && ok "appcastens <link> är sajten, https://flimmer.brattoo.com/" || fail "appcastens <link> är sajten, https://flimmer.brattoo.com/" "$(ac_read 'string(/rss/channel/link)')"
[[ "$(ac_read 'string(/rss/channel/language)')" == en && "$(ac_read 'string(/rss/channel/item/*[local-name()="version"])')" == 1001 \
   && "$(ac_read 'string(/rss/channel/item/*[local-name()="shortVersionString"])')" == 1.2.3 \
   && "$(ac_read 'string(/rss/channel/item/*[local-name()="minimumSystemVersion"])')" == 27.0 \
   && "$(ac_read 'string(/rss/channel/item/enclosure/@url)')" == "http://127.0.0.1:8765/releases/Flimmer-1.2.3.zip" \
   && "$(ac_read 'string(/rss/channel/item/enclosure/@length)')" == 1234 \
   && "$(ac_read 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])')" == U0lHTkFUVVJF \
   && "$(ac_read 'string(/rss/channel/title)')" == "Flimmer (rehearsal)" ]] && grep -qx '<!-- prov -->' "$RT/appcast.xml" \
  && ok "… språket en, version, build, lägsta system, zip:ens adress och längd, signaturen, titeln och kommentaren" \
  || fail "… språket en, version, build, lägsta system, zip:ens adress och längd, signaturen, titeln och kommentaren" "$(cat "$RT/appcast.xml")"
rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.3 1001 27.0 'https://x.example/releases/Flimmer-1.2.3.zip' 1 '' '' ''" >/dev/null 2>&1
! grep -q 'edSignature' "$RT/appcast.xml" && xmllint --noout "$RT/appcast.xml" 2>/dev/null \
  && ok "utan signatur (torrkörningen): ingen edSignature, och flödet är ändå giltig XML" || fail "utan signatur (torrkörningen): ingen edSignature, och flödet är ändå giltig XML" "$(cat "$RT/appcast.xml")"
! grep -q 'releaseNotesLink' "$RT/appcast.xml" \
  && ok "utan versionsnyheter: ingen releaseNotesLink" || fail "utan versionsnyheter: ingen releaseNotesLink" "$(cat "$RT/appcast.xml")"
rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.3 1001 27.0 'https://x.example/releases/Flimmer-1.2.3.zip' 1 'U0lHTkFUVVJF' '' '' 'https://x.example/releases/notes/1.2.3'" >/dev/null 2>&1
xmllint --noout "$RT/appcast.xml" 2>/dev/null \
   && [[ "$(ac_read 'string(/rss/channel/item/*[local-name()="releaseNotesLink" and not(@xml:lang)])')" == https://x.example/releases/notes/1.2.3.en.html \
   && "$(ac_read 'string(/rss/channel/item/*[local-name()="releaseNotesLink" and @xml:lang="sv"])')" == https://x.example/releases/notes/1.2.3.sv.html ]] \
  && ok "med versionsnyheter: den engelska sidan, och den svenska med xml:lang=\"sv\"" \
  || fail "med versionsnyheter: den engelska sidan, och den svenska med xml:lang=\"sv\"" "$(cat "$RT/appcast.xml")"
grep -q '"$ZIP_LENGTH" "$ED_SIGNATURE" "$NOTE" "$TITLE_SUFFIX" "$NOTES_URL" "$PREVIOUS_APPCAST"$' "$RS" && grep -qF 'NOTES_URL="${DOWNLOAD_PREFIX}notes/$VERSION"' "$RS" \
  && ok "release.sh länkar docs/release-notes/<version>.en.html och .sv.html under releases/notes/" \
  || fail "release.sh länkar docs/release-notes/<version>.en.html och .sv.html under releases/notes/"
! grep -v '^ *#' "$RS" | grep -q '<link>' && grep -q '^release_write_appcast "$APPCAST" ' "$RS" \
  && ok "release.sh skriver appcasten bara genom release_write_appcast (inget eget <link>)" || fail "release.sh skriver appcasten bara genom release_write_appcast (inget eget <link>)"

# -- The earlier releases stay in the feed (PREVIOUS_APPCAST): the new item first, then the
#    published items verbatim, line for line. The sample is shaped as 0.9.0's published feed
#    (a blank line where the comment would be, the enclosure's signature last), with made-up values. --
cat > "$RT/published.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>

<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Flimmer</title>
    <link>https://flimmer.brattoo.com/</link>
    <language>en</language>
    <item>
      <title>Flimmer 1.2.2</title>
      <pubDate>Wed, 02 Dec 2026 20:05:39 +0000</pubDate>
      <sparkle:version>1000</sparkle:version>
      <sparkle:shortVersionString>1.2.2</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>27.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://x.example/releases/notes/1.2.2.en.html</sparkle:releaseNotesLink>
      <sparkle:releaseNotesLink xml:lang="sv">https://x.example/releases/notes/1.2.2.sv.html</sparkle:releaseNotesLink>
      <enclosure url="https://x.example/releases/Flimmer-1.2.2.zip" length="133229933" type="application/octet-stream" sparkle:edSignature="UFVCTElTSEVEIFNJR05BVFVSRQ=="/>
    </item>
  </channel>
</rss>
EOF
ac_items() { awk '/^[[:space:]]*<item>[[:space:]]*$/ { on = 1 } on { print } /^[[:space:]]*<\/item>[[:space:]]*$/ { on = 0 }' "$1"; }
ac_builds() { local f=$1 n i; n=$(xmllint --xpath 'count(/rss/channel/item)' "$f" 2>/dev/null); for (( i = 1; i <= n; i++ )); do print -r -- "$(xmllint --xpath "string(/rss/channel/item[$i]/*[local-name()='version'])" "$f")"; done; }
# ac_kept <earlier feed> <new feed>: the earlier feed's items are the new feed's last lines of items, unchanged.
ac_kept() { diff <(ac_items "$1") <(ac_items "$2" | tail -n "$(ac_items "$1" | wc -l | tr -d ' ')"); }
expect "med det tidigare flödet: appcasten skrivs och klarar xmllint" 0 "" \
  rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.3 1001 27.0 'https://x.example/releases/Flimmer-1.2.3.zip' 1 'TkVX' '' '' 'https://x.example/releases/notes/1.2.3' '$RT/published.xml'"
[[ "$(ac_builds "$RT/appcast.xml")" == $'1001\n1000' && "$(ac_read 'string(/rss/channel/item[1]/*[local-name()="shortVersionString"])')" == 1.2.3 \
   && "$(ac_read 'string(/rss/channel/item[1]/enclosure/@*[local-name()="edSignature"])')" == TkVX ]] \
  && ok "… den nya releasen först (1001), den publicerade efter (1000)" || fail "… den nya releasen först (1001), den publicerade efter (1000)" "$(cat "$RT/appcast.xml")"
ac_kept "$RT/published.xml" "$RT/appcast.xml" >/dev/null \
  && ok "… den publicerade releasens item är ordagrant kvar, rad för rad (signatur, längd, datum, versionsnyheter)" \
  || fail "… den publicerade releasens item är ordagrant kvar, rad för rad (signatur, längd, datum, versionsnyheter)" "$(ac_kept "$RT/published.xml" "$RT/appcast.xml")"
cp "$RT/appcast.xml" "$RT/published-2.xml"
rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.4 1002 27.0 'https://x.example/releases/Flimmer-1.2.4.zip' 1 'TkVYVA==' '' '' '' '$RT/published-2.xml'" >/dev/null 2>&1
[[ "$(ac_builds "$RT/appcast.xml")" == $'1002\n1001\n1000' ]] && ac_kept "$RT/published-2.xml" "$RT/appcast.xml" >/dev/null \
  && ok "… och nästa release behåller båda: 1002, 1001, 1000, de två äldre ordagrant" || fail "… och nästa release behåller båda: 1002, 1001, 1000, de två äldre ordagrant" "$(cat "$RT/appcast.xml")"
expect "det tidigare flödet har redan den nya versionen: vägras" 2 "samma som den nya" \
  rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.2 1001 27.0 'https://x.example/releases/Flimmer-1.2.2.zip' 1 'TkVX' '' '' '' '$RT/published.xml'"
expect "det tidigare flödet har redan det nya byggnumret: vägras" 2 "samma som den nya" \
  rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.3 1000 27.0 'https://x.example/releases/Flimmer-1.2.3.zip' 1 'TkVX' '' '' '' '$RT/published.xml'"
expect "det tidigare flödet har ett högre byggnummer: vägras" 2 "högre än den nya" \
  rs_fn "release_write_appcast '$RT/appcast.xml' 1.2.3 999 27.0 'https://x.example/releases/Flimmer-1.2.3.zip' 1 'TkVX' '' '' '' '$RT/published.xml'"
print -r -- '<rss><channel><item>' > "$RT/broken.xml"
expect "det tidigare flödet är ingen välformad XML: vägras" 2 "välformad" rs_fn "release_check_previous '$RT/broken.xml' 1.2.3 1001"
expect "det tidigare flödet finns inte: vägras" 2 "finns inte" rs_fn "release_check_previous '$RT/missing.xml' 1.2.3 1001"
print -r -- '<?xml version="1.0"?><rss version="2.0"><channel><title>Flimmer</title></channel></rss>' > "$RT/empty.xml"
expect "det tidigare flödet har ingen item: vägras" 2 "ingen <item>" rs_fn "release_check_previous '$RT/empty.xml' 1.2.3 1001"
print -r -- '<?xml version="1.0"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
<item><sparkle:version>1000</sparkle:version></item>
</channel></rss>' > "$RT/oneline.xml"
expect "det tidigare flödets item står inte på egna rader: vägras (inget kopieras utan att tolkas)" 2 "egna rader" rs_fn "release_check_previous '$RT/oneline.xml' 1.2.3 1001"
rs_fn "release_write_appcast '$RT/appcast-refused.xml' 1.2.2 1001 27.0 'https://x.example/releases/Flimmer-1.2.2.zip' 1 'TkVX' '' '' '' '$RT/published.xml'" >/dev/null 2>&1
[[ ! -e "$RT/appcast-refused.xml" ]] && ok "… och en vägran skriver ingen appcast" || fail "… och en vägran skriver ingen appcast" "$(cat "$RT/appcast-refused.xml")"
# release.sh: a real release requires PREVIOUS_APPCAST (or PREVIOUS_APPCAST=none), and checks it
# before the vendor steps, the checks and the archive, so a wrong feed stops the preflight.
prev_line=$(grep -n '^  release_check_previous "$PREVIOUS_APPCAST" "$VERSION" "$BUILD" || exit 2$' "$RS" | cut -d: -f1)
[[ -n "$prev_line" ]] && (( prev_line < $(grep -n '^Tools/fetch-node.sh' "$RS" | cut -d: -f1) )) \
  && (( prev_line < $(grep -n '^  Tools/check.sh ' "$RS" | cut -d: -f1) )) \
  && grep -q '^elif (( REAL )); then$' <(sed -n "$prev_line,$(( prev_line + 3 ))p" "$RS") \
  && grep -qx '  PREVIOUS_APPCAST=""' "$RS" && grep -q '"$PREVIOUS_APPCAST" == none' "$RS" \
  && ok "release.sh: en riktig release kräver PREVIOUS_APPCAST (eller none) och prövar flödet före bygget" \
  || fail "release.sh: en riktig release kräver PREVIOUS_APPCAST (eller none) och prövar flödet före bygget" "$(grep -n 'PREVIOUS_APPCAST' "$RS")"

# -- The DMG: diskutil image create from, not the deprecated hdiutil create. --
! grep -v '^ *#' "$RS" | grep -q 'hdiutil' && grep -q '^release_make_dmg "$OUT/dmg" "Flimmer $VERSION" "$DMG"' "$RS" \
  && ok "release.sh gör DMG:n med release_make_dmg (diskutil image create), inte hdiutil" || fail "release.sh gör DMG:n med release_make_dmg (diskutil image create), inte hdiutil" "$(grep -n 'hdiutil\|release_make_dmg' "$RS")"
if (( DISK_IMAGE )); then
  # Every disk-image call here runs under a time limit (Tools/run-supervised.sh): a disk image
  # operation that waits for something (an authorization the system asks for on screen) must
  # fail the test, never hang the gate. The image is mounted the way the disk-guard test above
  # mounts its own, `hdiutil attach -nobrowse` under /Volumes, never with `diskutil image attach
  # --mountPoint`: that mounts through storagekitd, which asked for an administrator's
  # authorization for a mount point on the work volume (2026-12-02).
  DMG_VOL="flimmer-dmg-prov-$$"
  mkdir -p "$RT/dmg/Flimmer.app/Contents"
  print -- "flimmer-dmg-prov" > "$RT/dmg/Flimmer.app/Contents/proof.txt"
  ln -s /Applications "$RT/dmg/Applications"
  expect "release_make_dmg gör en DMG av en provmapp (inom 120 s)" 0 "" \
    "$ROOT/Tools/run-supervised.sh" --timeout 120 -- zsh -c "source '$RSL'; release_make_dmg '$RT/dmg' '$DMG_VOL' '$RT/Flimmer.dmg'"
  if [[ -s "$RT/Flimmer.dmg" ]]; then
    info=$("$ROOT/Tools/run-supervised.sh" --timeout 60 -- diskutil image info "$RT/Flimmer.dmg" 2>&1)
    [[ "$info" == *"Image Format: ULFO"* && "$info" == *"read-only compressed"* ]] \
      && ok "… ULFO, komprimerad och skrivskyddad" || fail "… ULFO, komprimerad och skrivskyddad" "$info"
    mounted=$("$ROOT/Tools/run-supervised.sh" --timeout 60 -- hdiutil attach -readonly -nobrowse -noautoopen "$RT/Flimmer.dmg" 2>/dev/null)
    dmg_dev=$(print -r -- "$mounted" | awk '$1 ~ /^\/dev\/disk[0-9]+$/ { print $1; exit }')
    dmg_mnt=$(print -r -- "$mounted" | awk -F'\t' -v name="$DMG_VOL" '$NF ~ name { print $NF; exit }' | sed 's/[[:space:]]*$//')
    if [[ -n "$dmg_dev" && -n "$dmg_mnt" && -d "$dmg_mnt" ]]; then
      [[ -L "$dmg_mnt/Applications" && "$(readlink "$dmg_mnt/Applications")" == /Applications ]] \
        && ok "… monterad skrivskyddad: Applications är en länk till /Applications" || fail "… monterad skrivskyddad: Applications är en länk till /Applications" "$(ls -la "$dmg_mnt")"
      [[ "$(cat "$dmg_mnt/Flimmer.app/Contents/proof.txt" 2>/dev/null)" == flimmer-dmg-prov ]] \
        && ok "… och appen i den är provmappens" || fail "… och appen i den är provmappens" "$(ls -laR "$dmg_mnt" | head -20)"
      ! touch "$dmg_mnt/skrivprov" 2>/dev/null && ok "… volymen ($DMG_VOL) går inte att skriva i" || fail "… volymen ($DMG_VOL) går inte att skriva i"
      "$ROOT/Tools/run-supervised.sh" --timeout 60 -- hdiutil detach "$dmg_dev" >/dev/null 2>&1
      [[ ! -e "$dmg_mnt/Applications" ]] && ok "… och avmonterad med sin enhet ($dmg_dev)" || fail "… och avmonterad med sin enhet ($dmg_dev)" "$dmg_mnt"
    else
      fail "provets DMG gick inte att montera (hdiutil attach)" "$mounted"
      [[ -n "$dmg_dev" ]] && hdiutil detach "$dmg_dev" >/dev/null 2>&1
    fi
  fi
fi

# -- The rehearsal's feed, version and key. --
for good in http://127.0.0.1:8765/appcast.xml https://rehearsal.example.org/flimmer/appcast.xml; do
  expect "repetitionsflödet $good godtas" 0 "" rs_fn "rehearsal_check_feed_url '$good'"
done
for bad in https://flimmer.brattoo.com/appcast.xml https://www.brattoo.com/appcast.xml http://brattoo.com:8080/appcast.xml; do
  expect "repetitionsflödet $bad (brattoo.com) vägras" 2 "aldrig ligga på brattoo.com" rs_fn "rehearsal_check_feed_url '$bad'"
done
for bad in ftp://127.0.0.1/appcast.xml file:///tmp/appcast.xml http://127.0.0.1:8765 'http://127.0.0.1:8765/a"b.xml' 'http://127.0.0.1:8765/a<b' ''; do
  expect "repetitionsflödet \"$bad\" (fel form) vägras" 2 "http- eller https-adress" rs_fn "rehearsal_check_feed_url '$bad'"
done
[[ "$(rs_fn "rehearsal_download_prefix http://127.0.0.1:8765/appcast.xml")" == http://127.0.0.1:8765/releases/ \
   && "$(rs_fn "rehearsal_download_prefix https://h.example/sub/feed.xml")" == https://h.example/sub/releases/ ]] \
  && ok "zip:en ligger under releases/ bredvid flödet" || fail "zip:en ligger under releases/ bredvid flödet"
expect "version 0.9.0-rehearsal-a, build 1000: godtas" 0 "" rs_fn "rehearsal_check_version 0.9.0-rehearsal-a 1000"
expect "en version med tecken som inte hör hemma i XML vägras" 2 "--version" rs_fn "rehearsal_check_version '1.0<x' 1000"
expect "ett byggnummer som inte är ett tal vägras" 2 "--build" rs_fn "rehearsal_check_version 1.0 abc"

ED="$ROOT/Tools/lib/ed25519.swift"
ED_PUBLIC=$(swift "$ED" generate "$RT/key" 2>&1)
[[ "$ED_PUBLIC" =~ '^[A-Za-z0-9+/]{43}=$' && "$(stat -f %Lp "$RT/key")" == 600 ]] \
  && ok "ed25519.swift generate: en engångsnyckel i en fil (läge 600), bara den publika halvan skrivs ut" || fail "ed25519.swift generate: en engångsnyckel i en fil (läge 600), bara den publika halvan skrivs ut" "$ED_PUBLIC"
expect "… och skriver aldrig över en fil" 1 "refusing to overwrite" swift "$ED" generate "$RT/key"
[[ "$(rs_fn "rehearsal_public_key '$RT/key' ''")" == "$ED_PUBLIC" ]] \
  && ok "rehearsal_public_key: nyckelfilens publika halva" || fail "rehearsal_public_key: nyckelfilens publika halva" "$(rs_fn "rehearsal_public_key '$RT/key' ''" 2>&1)"
expect "… vägrar Flimmers riktiga nyckel (samma publika nyckel som project.yml)" 2 "RIKTIGA Sparkle-nyckel" rs_fn "rehearsal_public_key '$RT/key' '$ED_PUBLIC'"
expect "… vägrar en nyckelfil som saknas" 2 "finns inte" rs_fn "rehearsal_public_key '$RT/finns-inte' ''"
print -- "inte en nyckel" > "$RT/garbage-key"; print -- "AAAAAAAAAAAAAAAAAAAAAA==" > "$RT/short-key"
expect "… vägrar en fil som inte är base64" 2 "ingen Ed25519-nyckel" rs_fn "rehearsal_public_key '$RT/garbage-key' ''"
expect "… vägrar en nyckel som inte är 32 byte" 2 "ingen Ed25519-nyckel" rs_fn "rehearsal_public_key '$RT/short-key' ''"
if [[ -x "$ROOT/Vendor/Sparkle/bin/sign_update" ]]; then
  print -- "zip-prov" > "$RT/update.zip"
  ED_SIG=$(rs_fn "REHEARSAL=1 SPARKLE_BIN='$ROOT/Vendor/Sparkle/bin' sparkle_tool sign_update --ed-key-file '$RT/key' -p '$RT/update.zip'" 2>&1)
  swift "$ED" verify "$ED_PUBLIC" "$ED_SIG" "$RT/update.zip" >/dev/null 2>&1 \
    && ok "sign_update --ed-key-file signerar, och signaturen stämmer med den härledda publika nyckeln (det appen bär)" \
    || fail "sign_update --ed-key-file signerar, och signaturen stämmer med den härledda publika nyckeln (det appen bär)" "$ED_SIG"
  print -- "något annat" > "$RT/other.zip"
  expect "… och stämmer inte för en annan fil" 1 "NOT valid" swift "$ED" verify "$ED_PUBLIC" "$ED_SIG" "$RT/other.zip"
else
  print -- "  – Vendor/Sparkle saknas: sign_update provas inte mot den härledda nyckeln"
fi

# -- The fences: Sparkle's tools, and every tool that could reach the keychain, Apple or the net. --
mkdir -p "$RT/stubs" "$RT/sparkle"
for tool in security xcrun notarytool stapler altool spctl curl scp sftp ftp rsync codesign xcodebuild git xcodegen; do
  print -r -- "#!/bin/zsh
print -r -- \"$tool \$*\" >> '$RT/stub.log'
exit 0" > "$RT/stubs/$tool"
done
for tool in generate_keys sign_update; do
  print -r -- "#!/bin/zsh
print -r -- \"$tool \$*\" >> '$RT/stub.log'
exit 0" > "$RT/sparkle/$tool"
done
chmod +x "$RT/stubs/"* "$RT/sparkle/"*
: > "$RT/stub.log"
sk() { rs_fn "REHEARSAL=$1 SPARKLE_BIN='$RT/sparkle' sparkle_tool ${(j: :)${(q)@[2,-1]}}"; }
expect "repetitionen: generate_keys vägras (nyckelringen)" 70 "vägrar generate_keys" sk 1 generate_keys --account flimmer -p
expect "repetitionen: sign_update --account vägras" 70 "vägrar sign_update" sk 1 sign_update --account flimmer "$RT/update.zip"
expect "repetitionen: sign_update utan --ed-key-file vägras (läser annars nyckelringen)" 70 "vägrar sign_update" sk 1 sign_update "$RT/update.zip"
expect "repetitionen: sign_update med både nyckelfil och --account vägras" 70 "vägrar" sk 1 sign_update --ed-key-file "$RT/key" --account x "$RT/update.zip"
[[ ! -s "$RT/stub.log" ]] && ok "… och ingen av dem nådde Sparkles verktyg" || fail "… och ingen av dem nådde Sparkles verktyg" "$(cat "$RT/stub.log")"
expect "repetitionen: sign_update --ed-key-file körs" 0 "" sk 1 sign_update --ed-key-file "$RT/key" -p "$RT/update.zip"
expect "en riktig release: generate_keys körs (spärren gäller bara repetitionen)" 0 "" sk 0 generate_keys --account flimmer -p
[[ "$(cat "$RT/stub.log")" == "sign_update --ed-key-file $RT/key -p $RT/update.zip"$'\n'"generate_keys --account flimmer -p" ]] \
  && ok "… bara de två nådde verktygen" || fail "… bara de två nådde verktygen" "$(cat "$RT/stub.log")"
[[ "$(grep -v '^ *#' "$RS" | grep -c '\$SPARKLE_BIN/')" == 1 ]] && grep -q '^\[\[ -d Vendor/Sparkle/Sparkle.xcframework && -x "$SPARKLE_BIN/sign_update"' "$RS" \
  && ! grep -v '^ *#' "$RS" | grep -E '(generate_keys|sign_update) ' | grep -v 'sparkle_tool\|echo' | grep -q . \
  && ok "release.sh kör Sparkles verktyg bara genom sparkle_tool (och spärren)" || fail "release.sh kör Sparkles verktyg bara genom sparkle_tool (och spärren)" "$(grep -n 'SPARKLE_BIN/\|generate_keys \|sign_update ' "$RS")"

: > "$RT/stub.log"
cat > "$RT/fence.zsh" <<'FENCE'
source "$1"; rehearsal_forbid_tools
forbidden=(
  "security list-keychains" "notarytool history" "stapler staple x.app" "altool --list"
  "spctl --assess x.app" "xcrun notarytool submit x.zip --keychain-profile p" "xcrun stapler staple x.dmg" "xcrun altool --list"
  "codesign --sign 'Developer ID Application: X (T)' x" "codesign -s ABCDEF x" "codesign --sign=ABCDEF x"
  "codesign --sign - --timestamp x" "codesign --timestamp=http://ts.example --sign - x"
  "git tag -a v1 -m x" "git push origin v1" "curl -T x https://example.org/" "scp x h:" "sftp h" "ftp h" "rsync x h:"
)
allowed=("codesign --force --sign - x" "codesign -dvv x" "codesign --sign - --timestamp=none x" "codesign --verify --deep --strict x"
  "git status --short" "xcrun --find clang")
for c in $forbidden; do eval "$c" 2>/dev/null; rc=$?; (( rc == 70 )) || print -r -- "NOT REFUSED ($rc): $c"; done
for c in $allowed; do eval "$c" 2>/dev/null || print -r -- "REFUSED: $c"; done
FENCE
fence_out=$(PATH="$RT/stubs:$PATH" zsh "$RT/fence.zsh" "$RSL" 2>&1)
[[ -z "$fence_out" ]] && ok "spärren: nyckelringen, notarytool, stapler, altool, spctl, en identitet, tidsstämplar, git tag/push och varje uppladdning vägras med status 70; ad hoc, verifiering och git status går igenom" \
  || fail "spärren: nyckelringen, notarytool, stapler, altool, spctl, en identitet, tidsstämplar, git tag/push och varje uppladdning vägras med status 70; ad hoc, verifiering och git status går igenom" "$fence_out"
[[ "$(cat "$RT/stub.log")" == "codesign --force --sign - x"$'\n'"codesign -dvv x"$'\n'"codesign --sign - --timestamp=none x"$'\n'"codesign --verify --deep --strict x"$'\n'"git status --short"$'\n'"xcrun --find clang" ]] \
  && ok "… de vägrade verktygen kördes aldrig (bara de tillåtna nådde verktygen på PATH)" || fail "… de vägrade verktygen kördes aldrig (bara de tillåtna nådde verktygen på PATH)" "$(cat "$RT/stub.log")"
# The Developer ID export is refused by release.sh itself, where xcodebuild runs under the build
# lock (the library decides, rehearsal_export_refused, and builds nothing). The guard is the line in
# release.sh's rehearsal branch, read out of it and tried with a stand-in xcodebuild on PATH.
expect "rehearsal_export_refused: -exportArchive vägras" 0 "Developer ID-exporten" rs_fn "rehearsal_export_refused -exportArchive -archivePath a"
expect "rehearsal_export_refused: -allowProvisioningUpdates vägras" 0 "Developer ID-exporten" rs_fn "rehearsal_export_refused archive -allowProvisioningUpdates"
expect "rehearsal_export_refused: ett vanligt arkiv vägras inte" 1 "" rs_fn "rehearsal_export_refused -project P -scheme Flimmer archive"
xb_guard=$(grep -A3 '^  rehearsal_forbid_tools$' "$RS" | grep -E '^  xcodebuild\(\) \{ rehearsal_export_refused "\$@" && return 70; command xcodebuild "\$@"; \}$')
if [[ -n "$xb_guard" ]]; then
  : > "$RT/stub.log"
  xb_out=$(PATH="$RT/stubs:$PATH" zsh -c "source '$RSL'; $xb_guard
    xcodebuild -exportArchive -archivePath a 2>/dev/null; print -r -- \"export=\$?\"
    xcodebuild archive -allowProvisioningUpdates 2>/dev/null; print -r -- \"provisioning=\$?\"
    xcodebuild -project P archive; print -r -- \"archive=\$?\"" 2>&1)
  [[ "$xb_out" == *"export=70"* && "$xb_out" == *"provisioning=70"* && "$xb_out" == *"archive=0"* && "$(cat "$RT/stub.log")" == "xcodebuild -project P archive" ]] \
    && ok "release.sh i repetitionen: Developer ID-exporten och -allowProvisioningUpdates vägras (70) och når aldrig xcodebuild; arkivet går igenom" \
    || fail "release.sh i repetitionen: Developer ID-exporten och -allowProvisioningUpdates vägras (70) och når aldrig xcodebuild; arkivet går igenom" "$xb_out / $(cat "$RT/stub.log")"
else
  fail "release.sh: xcodebuild-spärren saknas direkt efter rehearsal_forbid_tools" "$(grep -n -A3 'rehearsal_forbid_tools' "$RS")"
fi

# -- The signature check of the rehearsal, on its own. --
expect "rehearsal_signature_problem: en ad hoc-signatur utan runtime och tidsstämpel är rätt" 0 "" \
  rs_fn "[[ -z \"\$(rehearsal_signature_problem \$'Executable=/x\nCodeDirectory v=20500 size=1 flags=0x2(adhoc) hashes=1\nSignature=adhoc\nTeamIdentifier=not set')\" ]]"
sig_out=$(rs_fn "rehearsal_signature_problem \$'Executable=/x\nCodeDirectory v=20500 size=1 flags=0x10000(runtime) hashes=1\nAuthority=Developer ID Application: X\nTimestamp=1 Dec 2026\nTeamIdentifier=V783A2L763'")
[[ "$sig_out" == *"inte ad hoc"* && "$sig_out" == *"Team ID"* && "$sig_out" == *"hardened runtime"* && "$sig_out" == *"tidsstämpel"* && "$sig_out" == *"certifikat"* ]] \
  && ok "… en Developer ID-signatur med runtime och tidsstämpel: alla fem fel sägs" || fail "… en Developer ID-signatur med runtime och tidsstämpel: alla fem fel sägs" "$sig_out"

# -- The copy becomes the rehearsal's own, and is signed again without the runtime: on a sample
#    bundle of /usr/bin/true, signed as the archive and embed-local-helper.sh leave it. --
SA="$RT/sample/Flimmer.app"
mkdir -p "$SA/Contents/MacOS" "$SA/Contents/Helpers"
cp /usr/bin/true "$SA/Contents/MacOS/Flimmer"; cp /usr/bin/true "$SA/Contents/Helpers/node"
cat > "$SA/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.brattoo.flimmer</string>
<key>CFBundleExecutable</key><string>Flimmer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>SUFeedURL</key><string>https://flimmer.brattoo.com/appcast.xml</string>
<key>SUPublicEDKey</key><string>FLIMMER_SPARKLE_PUBLIC_KEY_NOT_SET</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array><string>flimmer</string></array></dict></array>
</dict></plist>
PLIST
cat > "$RT/sample/app.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.network.client</key><true/>
<key>com.apple.security.temporary-exception.mach-lookup.global-name</key><array><string>com.brattoo.flimmer-spks</string><string>com.brattoo.flimmer-spki</string></array>
</dict></plist>
PLIST
if codesign --force --sign - --options runtime --entitlements "$ROOT/Tools/local-tool.entitlements" --identifier com.brattoo.flimmer.rehearsal.helper.node "$SA/Contents/Helpers/node" >/dev/null 2>&1 \
   && codesign --force --sign - --options runtime --entitlements "$RT/sample/app.entitlements" "$SA" >/dev/null 2>&1; then
  expect "rehearsal_rebrand_app: provappen blir repetitionens" 0 "" rs_fn "rehearsal_rebrand_app '$SA' http://127.0.0.1:8765/appcast.xml '$ED_PUBLIC'"
  sp() { /usr/libexec/PlistBuddy -c "Print :$1" "$SA/Contents/Info.plist" 2>/dev/null; }
  [[ "$(sp CFBundleIdentifier)" == com.brattoo.flimmer.rehearsal && "$(sp SUFeedURL)" == http://127.0.0.1:8765/appcast.xml \
     && "$(sp SUPublicEDKey)" == "$ED_PUBLIC" && "$(sp CFBundleURLTypes:0:CFBundleURLSchemes:0)" == flimmer-rehearsal ]] \
    && ok "… Info.plist: bundle-id, flöde, publik nyckel och länkschema" || fail "… Info.plist: bundle-id, flöde, publik nyckel och länkschema" "$(/usr/libexec/PlistBuddy -c Print "$SA/Contents/Info.plist")"
  expect "rehearsal_resign_without_runtime: allt signeras om" 0 "" rs_fn "rehearsal_resign_without_runtime '$SA'"
  probs=""
  for f in "$SA" "$SA/Contents/Helpers/node"; do probs+=$(rs_fn "rehearsal_signature_problem \"\$(codesign -dvv '$f' 2>&1)\""); done
  [[ -z "$probs" ]] && ok "… appen och hjälparen: ad hoc, utan hardened runtime och tidsstämpel" || fail "… appen och hjälparen: ad hoc, utan hardened runtime och tidsstämpel" "$probs"
  [[ "$(codesign -dv "$SA" 2>&1 | sed -n 's/^Identifier=//p')" == com.brattoo.flimmer.rehearsal \
     && "$(codesign -dv "$SA/Contents/Helpers/node" 2>&1 | sed -n 's/^Identifier=//p')" == com.brattoo.flimmer.rehearsal.helper.node ]] \
    && ok "… signaturens identifierare är repetitionens (behållaren följer den), hjälparens är kvar" || fail "… signaturens identifierare är repetitionens (behållaren följer den), hjälparens är kvar" "$(codesign -dv "$SA" 2>&1 | grep Identifier)"
  [[ "$(rs_fn "app_sparkle_names '$SA'")" == "com.brattoo.flimmer.rehearsal-spks com.brattoo.flimmer.rehearsal-spki" ]] \
    && ok "… Sparkle-namnen i appens entitlements är repetitionens egna" || fail "… Sparkle-namnen i appens entitlements är repetitionens egna" "$(rs_fn "app_sparkle_names '$SA'")"
  app_ents=$(codesign -d --entitlements - --xml "$SA" 2>/dev/null | plutil -convert json -o - - 2>/dev/null)
  node_ents=$(codesign -d --entitlements - --xml "$SA/Contents/Helpers/node" 2>/dev/null | plutil -convert json -o - - 2>/dev/null)
  [[ "$app_ents" == *'"com.apple.security.app-sandbox":true'* && "$app_ents" == *'"com.apple.security.network.client":true'* \
     && "$node_ents" == *'"com.apple.security.app-sandbox":true'* && "$node_ents" == *'"com.apple.security.inherit":true'* ]] \
    && ok "… övriga entitlements är orörda (appens sandlåda och nätverk, hjälparens sandlåda och inherit)" || fail "… övriga entitlements är orörda (appens sandlåda och nätverk, hjälparens sandlåda och inherit)" "$app_ents / $node_ents"
  codesign --verify --deep --strict "$SA" 2>/dev/null && ok "… och bunten klarar codesign --verify --deep --strict" || fail "… och bunten klarar codesign --verify --deep --strict"
  expect "rehearsal_rebrand_app vägrar en app som inte är com.brattoo.flimmer (en gång till)" 1 "not com.brattoo.flimmer" \
    rs_fn "rehearsal_rebrand_app '$SA' http://127.0.0.1:8765/appcast.xml '$ED_PUBLIC'"
else
  fail "kunde inte signera provappen (codesign)"
fi

# -- release.sh --rehearsal itself: the refusals, before anything is built or written. --
rsr() { env -u CREATE_SPARKLE_KEY FLIMMER_BUILD_DIR="$RT/out" "$RS" "$@"; }
FEED=http://127.0.0.1:8765/appcast.xml
expect "--rehearsal utan nyckelfil och flöde: användningsfel" 2 "användning:" rsr --rehearsal
expect "--rehearsal med bara nyckelfilen: användningsfel" 2 "användning:" rsr --rehearsal "$RT/key"
for flag in --dry-run --full-checks --preflight-only "--profile x"; do
  expect "--rehearsal med $flag: vägras" 2 "--rehearsal tar inte ${flag%% *}" rsr --rehearsal "$RT/key" $FEED ${(z)flag}
done
expect "--rehearsal med CREATE_SPARKLE_KEY=1: vägras" 2 "skapar aldrig en Sparkle-nyckel" env CREATE_SPARKLE_KEY=1 FLIMMER_BUILD_DIR="$RT/out" "$RS" --rehearsal "$RT/key" $FEED
expect "--rehearsal mot den riktiga sajtens flöde: vägras" 2 "brattoo.com" rsr --rehearsal "$RT/key" https://flimmer.brattoo.com/appcast.xml
expect "--rehearsal med en nyckelfil som saknas: vägras" 2 "finns inte" rsr --rehearsal "$RT/finns-inte" $FEED
expect "--rehearsal med en fil som inte är en nyckel: vägras" 2 "ingen Ed25519-nyckel" rsr --rehearsal "$RT/garbage-key" $FEED
expect "--rehearsal med en felaktig --version: vägras" 2 "--version" rsr --rehearsal "$RT/key" $FEED --version '1<2'
expect "--version utan --rehearsal: vägras (en release tar versionen ur project.yml)" 2 "gäller bara --rehearsal" rsr --version 1.0 --dry-run
[[ ! -e "$RT/out" ]] && ok "… och ingen av dem skrev något" || fail "… och ingen av dem skrev något" "$(ls -R "$RT/out" | head)"

# A rehearsal run through the preflight, with every tool that could reach the keychain, Apple
# or the network replaced on PATH by one that only writes down that it was called. It stops at
# xcodegen (a stub that fails), the step before the archive, so nothing is built and the tree is
# not touched; the vendor steps check Vendor/ and fetch nothing (FLIMMER_NO_FETCH=1).
if [[ -x "$ROOT/Vendor/Sparkle/bin/sign_update" && -x "$ROOT/Vendor/node/node" && -x "$ROOT/Vendor/ffmpeg/ffmpeg" ]]; then
  mkdir -p "$RT/server/scripts" "$RT/server/node_modules"
  print -r -- '#!/bin/zsh
exit 1' > "$RT/server/scripts/build-standalone-payload.sh"; chmod +x "$RT/server/scripts/build-standalone-payload.sh"
  for tool in git codesign; do   # written down, then the real one
    print -r -- "#!/bin/zsh
print -r -- \"$tool \$*\" >> '$RT/stub.log'
exec /usr/bin/$tool \"\$@\"" > "$RT/stubs/$tool"
  done
  print -r -- "#!/bin/zsh
print -r -- \"xcodegen \$*\" >> '$RT/stub.log'
exit 3" > "$RT/stubs/xcodegen"
  : > "$RT/stub.log"
  tree_before=$(git -C "$ROOT" status --porcelain 2>/dev/null | shasum)
  out=$(env -u CREATE_SPARKLE_KEY PATH="$RT/stubs:$PATH" FLIMMER_BUILD_DIR="$RT/out" "$RS" --rehearsal "$RT/key" $FEED \
    --version 9.9.9-rehearsal --build 9999 --server "$RT/server" 2>&1); rc=$?
  [[ $rc == 3 && "$out" == *"REPETITION av Flimmer 9.9.9-rehearsal (9999)"* && "$out" == *"$ED_PUBLIC"* \
     && "$out" == *"zip under http://127.0.0.1:8765/releases/"* && "$(grep -c '^xcodegen generate' "$RT/stub.log")" == 1 ]] \
    && ok "en repetition går genom förberedelserna och vendorstegen fram till xcodegen, med versionen, flödet och engångsnyckeln" \
    || fail "en repetition går genom förberedelserna och vendorstegen fram till xcodegen, med versionen, flödet och engångsnyckeln" "status $rc: $(print -r -- "$out" | tail -8)"
  never=$(grep -E '^(security|xcrun|notarytool|stapler|altool|spctl|curl|scp|sftp|ftp|rsync|xcodebuild) |^git (.* )?(tag|push)( |$)' "$RT/stub.log")
  [[ -z "$never" ]] && ok "… och nyckelringen, notarytool, stapler, spctl, xcodebuild, git tag/push och uppladdningarna anropades aldrig" \
    || fail "… och nyckelringen, notarytool, stapler, spctl, xcodebuild, git tag/push och uppladdningarna anropades aldrig" "$never"
  ! grep -E '^codesign ' "$RT/stub.log" | grep -vE -- '--sign -( |$)|^codesign -d|^codesign --verify' | grep -q . \
    && ok "… och codesign, där det kördes, bara ad hoc eller för att läsa" || fail "… och codesign, där det kördes, bara ad hoc eller för att läsa" "$(grep '^codesign ' "$RT/stub.log")"
  [[ "$(git -C "$ROOT" status --porcelain 2>/dev/null | shasum)" == "$tree_before" ]] \
    && ok "… och trädet är orört" || fail "… och trädet är orört" "$(git -C "$ROOT" status --short)"
else
  print -- "  – Vendor/ saknas: repetitionens körning genom förberedelserna provas inte"
fi
rm -rf "$RT"

print -- "\nStädning efter gästkopian (Tools/guest-clean.sh), på planterade mappar under build/:"
GCL="$ROOT/build/guest-clean-test.$$"
GUESTID="com.brattoo.flimmer.debug.guest"
rm -rf "$GCL"
gcl_plant() {
  rm -rf "$GCL"; mkdir -p "$GCL/Library/Containers" "$GCL/Library/Saved Application State"
  local id
  for id in "$GUESTID" com.brattoo.flimmer.debug com.brattoo.flimmer com.brattoo.glimmer.debug.guest; do
    mkdir -p "$GCL/Library/Containers/$id/Data/Library/Autosave Information" "$GCL/Library/Saved Application State/$id.savedState"
    print keep > "$GCL/Library/Containers/$id/Data/Library/Autosave Information/Unsaved.flimmer"
    print keep > "$GCL/Library/Saved Application State/$id.savedState/windows.plist"
  done
  mkdir -p "$GCL/Library/Application Support/Flimmer"; print keep > "$GCL/Library/Application Support/Flimmer/own.txt"
}
gcl_fn() { zsh -c "GUEST_CLEAN_FUNCTIONS_ONLY=1 source '$ROOT/Tools/guest-clean.sh'; set +e; $1"; }
gcl_run() { env FLIMMER_GUEST_CLEAN_HOME="$GCL" FLIMMER_GUEST_CLEAN_RUNNING="${GCL_RUNNING:-0}" "$ROOT/Tools/guest-clean.sh" "$@"; }
gcl_others_untouched() {
  local id
  for id in com.brattoo.flimmer.debug com.brattoo.flimmer com.brattoo.glimmer.debug.guest; do
    [[ -f "$GCL/Library/Containers/$id/Data/Library/Autosave Information/Unsaved.flimmer" && -f "$GCL/Library/Saved Application State/$id.savedState/windows.plist" ]] || return 1
  done
  [[ -f "$GCL/Library/Application Support/Flimmer/own.txt" ]]
}
expect "sökvägarna är gäst-id:ts behållare och sparade fönstertillstånd, inget annat" 0 "$GCL/Library/Containers/$GUESTID" gcl_fn "guest_clean_paths '$GUESTID' '$GCL'"
[[ "$(gcl_fn "guest_clean_paths '$GUESTID' '$GCL'" | wc -l | tr -d ' ')" == 2 ]] && ok "… exakt två sökvägar" || fail "… exakt två sökvägar"
for other in com.brattoo.flimmer.debug com.brattoo.flimmer com.brattoo.glimmer.debug.guest com.brattoo.jammer.debug.guest "$GUESTID.other" "" "*"; do
  expect "ett annat id (\"$other\") vägras" 64 "nothing else is ever cleaned" gcl_fn "guest_clean_paths '$other' '$GCL'"
  expect "… också av själva städningen" 64 "" gcl_fn "guest_clean '$other' '$GCL' 0"
done
expect "utan hemmapp vägras" 64 "no home folder" gcl_fn "guest_clean_paths '$GUESTID' ''"
gcl_plant
expect "--dry-run listar båda sakerna" 0 "would remove: $GCL/Library/Saved Application State/$GUESTID.savedState" gcl_run --dry-run
[[ -d "$GCL/Library/Containers/$GUESTID" && -d "$GCL/Library/Saved Application State/$GUESTID.savedState" ]] && gcl_others_untouched \
  && ok "… och tar inte bort något" || fail "… och tar inte bort något"
GCL_RUNNING=1 expect "en process med gäst-id:t kör: vägrar" 1 "is running. Stop the guest first" gcl_run
[[ -d "$GCL/Library/Containers/$GUESTID" ]] && ok "… och inget togs bort" || fail "… och inget togs bort"
out=$(gcl_run 2>&1); rc=$?
[[ $rc == 0 && "$out" == *"removed: $GCL/Library/Containers/$GUESTID ("* && "$out" == *"removed: $GCL/Library/Saved Application State/$GUESTID.savedState ("* ]] \
  && ok "städningen skriver ut varje sak den tog bort" || fail "städningen skriver ut varje sak den tog bort" "$rc $out"
[[ ! -e "$GCL/Library/Containers/$GUESTID" && ! -e "$GCL/Library/Saved Application State/$GUESTID.savedState" ]] && ok "… och gästens behållare och fönstertillstånd är borta" || fail "… och gästens behållare och fönstertillstånd är borta"
gcl_others_untouched && ok "Debug-byggets, releasebyggets och Glimmers gästs mappar är ORÖRDA, liksom Application Support" || fail "Debug-byggets, releasebyggets och Glimmers gästs mappar är ORÖRDA, liksom Application Support"
expect "en gång till: inget kvar att ta bort, och det sägs" 0 "nothing to remove" gcl_run
expect "ett bundle-id som argument vägras (id:t är inget argument)" 64 "the bundle id is not an argument" gcl_run com.brattoo.flimmer.debug
[[ "$(cat "$ROOT/scripts/guest-clean.sh" | grep -c 'exec "${0:A:h:h}/Tools/guest-clean.sh" "$@"')" == 1 && -x "$ROOT/scripts/guest-clean.sh" ]] \
  && ok "scripts/guest-clean.sh är tunn och anropar Tools/guest-clean.sh" || fail "scripts/guest-clean.sh är tunn och anropar Tools/guest-clean.sh"
[[ "$(grep -c 'rm -rf' <(grep -v '^ *#' "$ROOT/Tools/guest-clean.sh"))" == 1 ]] && ! grep -v '^ *#' "$ROOT/Tools/guest-clean.sh" | grep -qE 'pkill|killall|kill -|rm [^"]*\*' \
  && ok "skriptet har EN borttagning, utan jokertecken, och stoppar aldrig en process" || fail "skriptet har EN borttagning, utan jokertecken, och stoppar aldrig en process"
rm -rf "$GCL"

print -- "\nForce unwraps i testerna (Tools/test-force-unwraps.py), på provfiler under build/:"
FU="$ROOT/build/force-unwrap-tests"
[[ "$FU" == "$ROOT/build/force-unwrap-tests" ]] && rm -rf "$FU"
mkdir -p "$FU/repo/Packages/SparkKit/Tests/SparkKitTests" "$FU/repo/Tools"
fu_tool=(python3 "$ROOT/Tools/test-force-unwraps.py")
cat > "$FU/NotCounted.swift" <<'SWIFT'
// x! in a comment, try! and as! too
/* block x! /* nested y! */ still z! */
let s = "x! f()! try! as! a[0]!"
let m = """
  a[0]! and "quoted" x! try!
  """
let r = #"raw "x!" \(notInterp!)"#
let r2 = ##"two "# x!"##
if x != y, !flag, a!==b, c!=d { }
let n = !x
let re = /[a-z]!+\.x/
let u = URL(string: "http://127.0.0.1:\(port)/api")!
let v = "abc".data(using: .utf8)!
let w = Kind.allCases.firstIndex(of: .one)!
let z = Kind.allCases.first!
let t = x ? y : z
SWIFT
cat > "$FU/Counted.swift" <<'SWIFT'
let a = x!
let b = f()!
let c = a[0]!
let d = try! load()
let e = y as! Int
let f = "port \(value!)"
SWIFT
out=$("${fu_tool[@]}" --list "$FU/NotCounted.swift" 2>&1)
[[ -z "$out" ]] && ok "strängar, kommentarer, != och !==, negation, råsträngar, flerradiga strängar, regex och fasta värden räknas inte" \
  || fail "strängar, kommentarer, != och !==, negation, råsträngar, flerradiga strängar, regex och fasta värden räknas inte" "$out"
out=$("${fu_tool[@]}" --list "$FU/Counted.swift" 2>&1 | sed 's|.*/Counted.swift:||' | tr '\n' ';')
[[ "$out" == "1:10: !;2:12: !;3:13: !;4:12: try!;5:13: as!;6:22: !;" ]] && ok "x!, f()!, a[0]!, try!, as! och en ! i en interpolation räknas, med rad och kolumn" \
  || fail "x!, f()!, a[0]!, try!, as! och en ! i en interpolation räknas, med rad och kolumn" "$out"
cp "$FU/Counted.swift" "$FU/repo/Packages/SparkKit/Tests/SparkKitTests/A.swift"
print -- "6 Packages/SparkKit/Tests/SparkKitTests/A.swift" > "$FU/repo/Tools/test-force-unwraps.txt"
fu_check() { "${fu_tool[@]}" --root "$FU/repo" --dirs Packages/SparkKit/Tests/SparkKitTests "$@"; }
expect "så många som spärrfilen tillåter: godkänt" 0 "none above the ratchet" fu_check
print -- 'let g = h!' >> "$FU/repo/Packages/SparkKit/Tests/SparkKitTests/A.swift"
expect "en ny force unwrap fäller kontrollen, med fil och rad" 1 "Packages/SparkKit/Tests/SparkKitTests/A.swift:7:10: !" fu_check
print -- "8 Packages/SparkKit/Tests/SparkKitTests/A.swift" > "$FU/repo/Tools/test-force-unwraps.txt"
expect "färre än raden tillåter: raden ska sänkas" 1 "lower its line to 7" fu_check
print -- "7 Packages/SparkKit/Tests/SparkKitTests/A.swift" > "$FU/repo/Tools/test-force-unwraps.txt"
print -- 'let k = try! j()' > "$FU/repo/Packages/SparkKit/Tests/SparkKitTests/B.swift"
expect "en ny fil med en force unwrap fäller kontrollen" 1 "Packages/SparkKit/Tests/SparkKitTests/B.swift:1:12: try!" fu_check
rm -f "$FU/repo/Packages/SparkKit/Tests/SparkKitTests/B.swift"
( cd "$FU/repo" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm ratchet ) >/dev/null 2>&1
expect "med spärrfilen som i HEAD: godkänt" 0 "none above the ratchet" fu_check
print -- 'let l = m!' >> "$FU/repo/Packages/SparkKit/Tests/SparkKitTests/A.swift"
print -- "8 Packages/SparkKit/Tests/SparkKitTests/A.swift" > "$FU/repo/Tools/test-force-unwraps.txt"
expect "en rad som höjts över HEAD:s fäller kontrollen" 1 "it may only go down" fu_check
[[ "$FU" == "$ROOT/build/force-unwrap-tests" ]] && rm -rf "$FU"
expect "testerna har inga force unwraps utöver spärrfilen (Tools/test-force-unwraps.txt)" 0 "none above the ratchet" "${fu_tool[@]}"

# The exports of the public repositories (Tools/export-public-server.sh, Tools/export-public-app.sh)
# are tested in a file of their own, sourced here with these helpers: only the private repository
# has it, since the exports leave it out together with the scripts it tests.
if [[ -r "$ROOT/Tools/test-public-export.zsh" ]]; then source "$ROOT/Tools/test-public-export.zsh"; fi

print -- "\n$PASSED klarade, $FAILED fel"
(( FAILED == 0 ))
