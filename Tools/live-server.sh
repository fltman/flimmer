#!/bin/zsh
# A local copy of the owner's server for live checks: the server's main as it is now, started
# without `tsx watch`, on its own port, against a COPY of his database and a CLONE of his
# uploads. Nothing of the owner's is written, and no AI provider key reaches the process.
#
#   Tools/live-server.sh setup [dump]   # database copy from a backup, uploads clone, code, build, migrate
#   Tools/live-server.sh code [--fetch] # take the server's current main again and rebuild. Never
#                                       # fetches and never runs a package's install script without
#                                       # --fetch (the owner's yes)
#   Tools/live-server.sh migrate        # run the code copy's migrations against the copy as it is
#   Tools/live-server.sh script <media:check|purge:assets|purge:structure|normalize:urls|fetch-home|scripts:repair-content> [args]
#                                       # a read-only server script against the copy (never --apply;
#                                       # fetch-home dry only counts what could be fetched back;
#                                       # scripts:repair-content dry only names the screenplays by id)
#   Tools/live-server.sh db [--force] [dump]
#                                       # recreate the database copy from a backup (default: the newest);
#                                       # not again when the copy is already restored from that very dump
#                                       # (its sha256) and still has the schema it had then (RESTORED,
#                                       # beside REF and REVISION); --force restores it anyway. After each
#                                       # restore one line says what it cost on disk
#   Tools/live-server.sh uploads        # clone the owner's uploads again (replaces the clone)
#   Tools/live-server.sh account [workspace id]
#                                       # after `db`: make the pass's test account again in the COPY and
#                                       # put it in the owner's workspace and every project in it as an
#                                       # editor (the server must run). Without an id it finds the owner's
#                                       # workspace itself: the copy's first user's, the one with most projects
#   Tools/live-server.sh start | stop | status
#   Tools/live-server.sh outside        # what the server tried to reach outside this machine (all refused)
#   Tools/live-server.sh remove         # drops the database copy, deletes the clone and the code copy
#
# What it is:
#   code      $LIVE/code            `git archive main` of the server repository (or LIVE_REF's branch;
#                                   REF and REVISION say which, and `start` and `status` print them),
#                                   the checkout's packages cloned (else `npm ci --offline --ignore-scripts`), `npm run build`
#   database  flimmer_live          in the owner's Postgres container (never `videoproducer`), restored
#                                   with pg_restore from $LIVE_BACKUPS, then `npm run db:migrate`
#   uploads   $LIVE/uploads         `cp -c -R` of server/uploads (APFS clone: takes no space until changed)
#   config    the owner's server/.env and .env are COPIED to $LIVE/code (mode 600, never printed), and
#             these are set over them in the process environment (a set variable wins over .env):
#             DATABASE_URL (the copy), PORT, UPLOADS_DIR (the clone), every provider key EMPTY,
#             and the keys STORED in the copy (workspace_settings api_key:*, custom models' keys and
#             addresses) are removed at restore; `start` refuses while any is left,
#             AUTO_ANALYZE_UPLOADS=false. PUBLIC_URL and API_URL, where the owner has them, are pointed at
#             this server's own address; where he has none, none is set, as on his server.
#   port      3990 (LIVE_PORT)
# Postgres is started and stopped only through Tools/pg-ref.sh (reference counted). `start` takes a
# reference and `stop` releases it.
#
# WHAT THE NETWORK GUARD STOPS, AND WHAT IT DOES NOT. The guard is code inside Node
# (server/test/helpers/refuse-network.mjs; its own text has the full list), not a firewall.
#   stopped: every TCP connection and name lookup of the server process to anything but this
#            machine (http, https, fetch, WebSocket, the database driver); UDP (dgram); resolvers
#            of the code's own (dns.Resolver); the same in worker threads and in Node child
#            processes (the guard follows through execArgv and NODE_OPTIONS); and a child process
#            whose COMMAND LINE names an outside address (ffmpeg -i http://…, curl https://…),
#            which is refused before it starts.
#   NOT stopped: a child process that is not Node and gets its address some other way: from a
#            file it reads (an ffmpeg concat list or playlist), from its environment or standard
#            input, or built in (git, npm, docker, a shell script); a Node child started with an
#            environment of its own that drops NODE_OPTIONS; and native add-ons that would open
#            sockets themselves (sharp, canvas and bcrypt do not).
#   So "outside: 0" means: nothing the server's own code tried to reach. It does not prove that
#   no child process reached the network. Closing that needs the operating system (a sandbox
#   profile around the process group, or packet-filter rules); neither is built
#   (docs/DEVELOPMENT.md, "Vad nätvakten inte stoppar").
set -euo pipefail
ROOT=${0:A:h:h}
# The command as the user types it, for messages. (Inside a function, zsh's own variable for the
# script's name is the FUNCTION's name: a message used to say "do_account account <workspace id>".)
SELF="Tools/live-server.sh"
# This Mac's own folders: LIVE_BACKUPS and LIVE_ACCOUNT_DIR, by default on FLIMMER_WORK_VOLUME
# (Tools/local.env or the environment; Tools/lib/local-env.zsh). The commands that need them
# stop with status 78 when they are not set.
source "$ROOT/Tools/lib/local-env.zsh"
VP=${VP:-$ROOT/../videoproducer}; [[ -d "$VP/server" ]] || VP="$HOME/Projekt/videoproducer"; VP=${VP:A}
LIVE=${LIVE:-$HOME/Projekt/flimmer-live}        # on the owner's volume, so that the uploads can be cloned
DB=flimmer_live
PORT=${LIVE_PORT:-3990}
BACKUPS=$LIVE_BACKUPS                            # the owner's database backups (`setup`, `db`)
PIDFILE="$LIVE/server.pid"; LOG="$LIVE/server.log"
PROVIDER_VARS=(OPENROUTER_API_KEY OPENAI_API_KEY ANTHROPIC_API_KEY FAL_KEY FAL_API_KEY REPLICATE_API_TOKEN
               GOOGLE_API_KEY GOOGLE_AI_API_KEY GEMINI_API_KEY ELEVENLABS_API_KEY HEDRA_API_KEY XAI_API_KEY)
source "$ROOT/Tools/lib/disk-guard.zsh"
# npm asks the registry about npm@latest (at most once a week) on any command: never from here.
export NPM_CONFIG_UPDATE_NOTIFIER=false

# The packages whose INSTALL SCRIPTS fetch or build native code (bcrypt: node-pre-gyp from
# github.com; canvas: prebuild-install, else a build with Node's headers from nodejs.org), and
# where each keeps the result. An install here never runs scripts (--ignore-scripts): these
# parts are taken from the owner's checkout instead, when it has the very same version.
# (sharp and esbuild carry their binaries in packages of their own, @img/* and @esbuild/*,
# which an install without scripts puts in place; their scripts only check or optimise.)
NATIVE_PARTS=(bcrypt:lib/binding canvas:build/Release)

# package_version <node_modules> <package>: its installed version ("" when it is not there).
package_version() {
  [[ -f "$1/$2/package.json" ]] || { print -r -- ""; return 0; }
  /usr/bin/python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version",""))' "$1/$2/package.json"
}
# native_parts_from_checkout <checkout node_modules> <copy node_modules>: for each package in
# NATIVE_PARTS that the copy has: its native part is cloned from the checkout when the checkout
# has the SAME version with the part built. Prints one line per package. Status 1, and what is
# missing, when a part cannot be had without running an install script: that needs --fetch.
native_parts_from_checkout() {
  local from=$1 to=$2 entry pkg part want have bad=0
  for entry in $NATIVE_PARTS; do
    pkg=${entry%%:*}; part=${entry#*:}
    want=$(package_version "$to" "$pkg")
    [[ -n "$want" ]] || continue                       # the copy does not use the package
    have=$(package_version "$from" "$pkg")
    if [[ "$have" != "$want" ]]; then
      print -u2 -- "live-server: $pkg $want needs its native part, and the checkout has ${have:-no $pkg} (another version): it cannot be taken from there."
      bad=1; continue
    fi
    if [[ ! -d "$from/$pkg/$part" || -z "$(ls -A "$from/$pkg/$part" 2>/dev/null)" ]]; then
      print -u2 -- "live-server: $pkg $want has no built native part in the checkout ($pkg/$part)."
      bad=1; continue
    fi
    rm -rf "$to/$pkg/$part"; mkdir -p "$to/$pkg/${part:h}"
    cp -c -R "$from/$pkg/$part" "$to/$pkg/$part" 2>/dev/null || cp -R "$from/$pkg/$part" "$to/$pkg/$part"
    print -- "  native part of $pkg $want: taken from the checkout ($part)"
  done
  return $bad
}

pg() { (cd "$VP" && docker compose exec -T postgres "$@"); }
newest_dump() { command ls -1t "$BACKUPS"/videoproducer-*.dump 2>/dev/null | head -1; }
# The copy's URL: the owner's DATABASE_URL with the database name replaced. Never printed.
live_db_url() {
  local url
  url=$(grep -h '^DATABASE_URL=' "$VP/server/.env" "$VP/.env" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'")
  url=$(print -r -- "$url" | sed -E "s#/videoproducer(\\?|\$)#/$DB\\1#")
  [[ "$url" == */$DB* ]] || { print -u2 -- "live-server: could not point DATABASE_URL at $DB; refusing to go on."; exit 1; }
  print -r -- "$url"
}
has_var() { grep -qh "^$1=." "$VP/server/.env" "$VP/.env" 2>/dev/null; }

# The copy must hold no way to reach a provider: a workspace's stored key wins over the (empty)
# environment, so the restored rows `api_key:*` would make every model list and generation in the
# owner's workspace a real call on his keys. Custom models keep their rows but lose key and address.
# Only ever run against $DB.
scrub_keys() {
  pg psql -U videoproducer -d "$DB" -v ON_ERROR_STOP=1 -Atq \
    -c "delete from workspace_settings where key like 'api_key:%'" \
    -c "update custom_models set api_key = '', base_url = 'https://disabled.invalid'"
  print -- "  provider keys removed from the copy ($(stored_keys) left)"
}
stored_keys() {
  pg psql -U videoproducer -d "$DB" -Atc "select (select count(*) from workspace_settings where key like 'api_key:%') + (select count(*) from custom_models where coalesce(api_key,'') <> '' or base_url <> 'https://disabled.invalid')"
}

# --- what the copy was restored from (`db`) ------------------------------------------------
# A restore grows the Docker disk image by about as much as the database (pass D4: 1.2 GB of the
# home volume for one `db`), and the image does not shrink by itself. So `db` does not restore
# again what is already there: $RESTORED (beside REF and REVISION) says which dump the copy was
# restored from (its sha256) and the copy's schema right after (the migrations it has, by
# version), and when both still hold, `db` says so in one line and leaves the copy as it is.
# `db --force` restores anyway (to drop what a pass wrote into the copy). `code` keeps the file.
RESTORED="$LIVE/code/RESTORED"
# Where Docker Desktop keeps its disk image. Only ever looked at (du of the file), never opened.
DOCKER_DISK_IMAGE=${DOCKER_DISK_IMAGE:-$HOME/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw}

dump_sha256() { shasum -a 256 "$1" | awk '{ print $1 }'; }
# The copy's schema: the versions of its migrations, "1,2,…,10"; "none" for a copy without the
# table; nothing (status 1) when the copy cannot be read (not there, Postgres down).
copy_schema() {
  local has out
  has=$(pg psql -U videoproducer -d "$DB" -Atc "select to_regclass('public.schema_migrations') is not null" 2>/dev/null) || return 1
  case "$has" in
    t) out=$(pg psql -U videoproducer -d "$DB" -Atc "select coalesce(string_agg(version::text, ',' order by version), 'none') from schema_migrations" 2>/dev/null) || return 1 ;;
    f) out=none ;;
    *) return 1 ;;
  esac
  [[ -n "$out" ]] || return 1
  print -r -- "$out"
}
# restored_field <key>: one line of $RESTORED ("" when it is not there).
restored_field() { [[ -f "$RESTORED" ]] || return 0; sed -n "s/^$1=//p" "$RESTORED" | head -1; }
# restore_is_current <sha256> <schema>: the copy is the restore of that dump and has its schema.
restore_is_current() {
  [[ -n "$1" && -n "$2" && "$(restored_field sha256)" == "$1" && "$(restored_field schema)" == "$2" ]]
}
# The Docker disk image's size on disk, in KB, or nothing when it cannot be read without
# changing anything (no such file, no permission).
docker_image_kb() {
  [[ -f "$DOCKER_DISK_IMAGE" && -r "$DOCKER_DISK_IMAGE" ]] || return 0
  du -k "$DOCKER_DISK_IMAGE" 2>/dev/null | awk 'NR == 1 { print $1 }'
}
# disk_line <home KB before> <home KB after> <image KB before> <image KB after>: what a restore cost.
disk_line() {
  local hb=$1 ha=$2 ib=$3 ia=$4 line
  if [[ "$hb" == <-> && "$ha" == <-> ]]; then
    line="home volume $(disk_guard_gb $hb) GB free before, $(disk_guard_gb $ha) GB after ($(disk_guard_signed_gb $(( ha - hb ))) GB)"
  else
    line="home volume: free space not readable"
  fi
  if [[ "$ib" == <-> && "$ia" == <-> ]]; then
    line+="; Docker disk image $(disk_guard_gb $ib) GB before, $(disk_guard_gb $ia) GB after ($(disk_guard_signed_gb $(( ia - ib ))) GB)"
  else
    line+="; Docker disk image: size not readable (${DOCKER_DISK_IMAGE:t})"
  fi
  print -r -- "  disk: $line"
}
disk_guard_signed_gb() { awk -v kb="$1" 'BEGIN { printf "%+.1f", kb / 1048576 }'; }

# do_db [--force] [dump]: 0 when it restored, 0 too when the copy was already that restore (it
# then sets DB_SKIPPED=1).
DB_SKIPPED=0
do_db() {
  local force=0 dump="" arg
  for arg in "$@"; do
    case "$arg" in
      --force) force=1 ;;
      "") ;;
      *) dump=$arg ;;
    esac
  done
  [[ -n "$dump" ]] || dump=$(newest_dump)
  [[ -f "$dump" ]] || { print -u2 -- "live-server: no backup found in $BACKUPS"; exit 1; }
  local sha schema home=${FLIMMER_DISK_GUARD_HOME:-$HOME} home_before image_before
  sha=$(dump_sha256 "$dump")
  [[ -n "$sha" ]] || { print -u2 -- "live-server: could not read ${dump:t} (sha256)"; exit 1; }
  "$ROOT/Tools/pg-ref.sh" up >/dev/null
  if (( ! force )) && schema=$(copy_schema) && restore_is_current "$sha" "$schema"; then
    "$ROOT/Tools/pg-ref.sh" down >/dev/null
    DB_SKIPPED=1
    print -- "▸ database $DB: already restored from ${dump:t} (sha256 ${sha[1,12]}…, schema ${schema##*,}), not restored again; '$SELF db --force' restores it anyway"
    return 0
  fi
  local how=""; (( force )) && how=" (--force)"
  print -- "▸ database $DB from ${dump:t}$how"
  home_before=$(disk_guard_free_kb "$home"); image_before=$(docker_image_kb)
  # A copy that is half restored must never pass for the dump's.
  rm -f "$RESTORED"
  pg psql -U videoproducer -d postgres -Atc "select 1 from pg_database where datname='$DB'" | grep -q 1 \
    && pg dropdb -U videoproducer "$DB"
  pg createdb -U videoproducer "$DB"
  pg pg_restore -U videoproducer -d "$DB" --no-owner < "$dump"
  print -- "  restored: $(pg psql -U videoproducer -d "$DB" -Atc "select count(*) from projects") projects, $(pg psql -U videoproducer -d "$DB" -Atc "select count(*) from assets") assets"
  scrub_keys
  [[ -d "$LIVE/code/server/node_modules" ]] && run_migrations
  schema=$(copy_schema) || schema=""
  if [[ -d "$LIVE/code" && -n "$schema" ]]; then
    print -r -- "dump=${dump:t}"$'\n'"sha256=$sha"$'\n'"schema=$schema"$'\n'"restored=$(date '+%Y-%m-%dT%H:%M:%S%z')" > "$RESTORED"
  fi
  "$ROOT/Tools/pg-ref.sh" down >/dev/null
  disk_line "$home_before" "$(disk_guard_free_kb "$home")" "$image_before" "$(docker_image_kb)"
}
# The code copy's migrations against the copy as it is (what a pass has added stays).
# `env -i` drops the NPM_CONFIG_UPDATE_NOTIFIER=false exported above, and npm then asks the
# registry about npm@latest: every `env -i` that runs npm names it again (Tools/test-scripts.sh
# runs these functions with an npm that fails without it, and checks every such line).
run_migrations() {
  print -- "▸ migrations against the copy"
  (cd "$LIVE/code/server" && env -i PATH="$PATH" HOME="$HOME" FLIMMER_NO_DOTENV=1 NPM_CONFIG_UPDATE_NOTIFIER=false DATABASE_URL="$(live_db_url)" \
     JWT_SECRET=$(printf 'm%.0s' {1..64}) JWT_REFRESH_SECRET=$(printf 'n%.0s' {1..64}) npm run db:migrate 2>&1 | tail -5)
}
# A DRY RUN of the server's address normalising script against the copy: counts only, writes nothing.
do_normalize_dry() {
  "$ROOT/Tools/pg-ref.sh" up >/dev/null
  (cd "$LIVE/code/server" && env -i PATH="$PATH" HOME="$HOME" FLIMMER_NO_DOTENV=1 NPM_CONFIG_UPDATE_NOTIFIER=false DATABASE_URL="$(live_db_url)" \
     JWT_SECRET=$(printf 'm%.0s' {1..64}) JWT_REFRESH_SECRET=$(printf 'n%.0s' {1..64}) npm run normalize:urls 2>&1 | tail -40)
  "$ROOT/Tools/pg-ref.sh" down >/dev/null
}
# Read-only server scripts against the copy and the clone: the missing-media report, the two
# purge commands, the address normalising and fetch-home as DRY runs. `--apply` is never passed
# on from here. fetch-home dry reads the assets and takes and looks at the clone's files: it
# fetches nothing (only --apply downloads), sends nothing and writes nothing. scripts:repair-content
# dry compares each screenplay's `content` with the text of its document and prints counts and ids,
# never a text (`--ids a,b` narrows it); it writes only with --apply, which never gets there.
do_readonly_script() {
  local script=$1; shift
  case "$script" in media:check|purge:assets|purge:structure|normalize:urls|fetch-home|scripts:repair-content) ;; *) print -u2 -- "live-server: $script is not one of the read-only scripts"; exit 64 ;; esac
  local a; for a in "$@"; do [[ "$a" == --apply ]] && { print -u2 -- "live-server: --apply is not passed on to the copy from here"; exit 64; }; done
  "$ROOT/Tools/pg-ref.sh" up >/dev/null
  (cd "$LIVE/code/server" && env -i PATH="$PATH" HOME="$HOME" FLIMMER_NO_DOTENV=1 NPM_CONFIG_UPDATE_NOTIFIER=false DATABASE_URL="$(live_db_url)" UPLOADS_DIR="$LIVE/uploads" \
     JWT_SECRET=$(printf 'm%.0s' {1..64}) JWT_REFRESH_SECRET=$(printf 'n%.0s' {1..64}) npm run --silent "$script" -- "$@" 2>&1 | tail -60)
  "$ROOT/Tools/pg-ref.sh" down >/dev/null
}
# Encryption at rest, tried on the COPY only: a throwaway key of the copy's own (made once, in
# $LIVE/encryption.key, mode 600, never printed and never the owner's), then the server's
# `secrets:encrypt` dry, with --apply, and dry again (it should then say 0 in plain text).
# `start` passes the same key, so the server can read what was encrypted.
do_encrypt() {
  [[ "$LIVE" == */flimmer-live ]] || { print -u2 -- "live-server: unexpected LIVE folder $LIVE"; exit 1; }
  if [[ ! -s "$LIVE/encryption.key" ]]; then
    (umask 077; openssl rand -base64 32 > "$LIVE/encryption.key") || { print -u2 -- "live-server: could not make the copy's key"; exit 1; }
    print -- "▸ a throwaway encryption key for the copy: $LIVE/encryption.key (mode 600)"
  fi
  "$ROOT/Tools/pg-ref.sh" up >/dev/null
  [[ "$(stored_keys)" == 0 ]] || { "$ROOT/Tools/pg-ref.sh" down >/dev/null; print -u2 -- "live-server: the copy holds stored keys; run db first. Nothing encrypted."; exit 1; }
  local run arg; for run in dry apply dry; do
    arg=(); [[ $run == apply ]] && arg=(--apply)
    print -- "▸ secrets:encrypt ($run)"
    (cd "$LIVE/code/server" && env -i PATH="$PATH" HOME="$HOME" FLIMMER_NO_DOTENV=1 NPM_CONFIG_UPDATE_NOTIFIER=false DATABASE_URL="$(live_db_url)" \
       SETTINGS_ENCRYPTION_KEY="$(cat "$LIVE/encryption.key")" \
       JWT_SECRET=$(printf 'm%.0s' {1..64}) JWT_REFRESH_SECRET=$(printf 'n%.0s' {1..64}) \
       npm run --silent secrets:encrypt -- $arg 2>&1 | sed 's/^/  /' | tail -20)
  done
  "$ROOT/Tools/pg-ref.sh" down >/dev/null
}
do_migrate() {
  "$ROOT/Tools/pg-ref.sh" up >/dev/null
  run_migrations
  "$ROOT/Tools/pg-ref.sh" down >/dev/null
}
do_uploads() {
  disk_guard_before "uploads clone" "$LIVE" 1000 || exit 1
  [[ "$LIVE" == */flimmer-live ]] || { print -u2 -- "live-server: unexpected LIVE folder $LIVE"; exit 1; }
  rm -rf "$LIVE/uploads"
  print -- "▸ uploads clone (cp -c)"
  cp -c -R "$VP/server/uploads" "$LIVE/uploads"
  print -- "  $(find "$LIVE/uploads" -type f | wc -l | tr -d ' ') files"
}
do_code() {
  disk_guard_before "server code copy" "$LIVE" 1500 || exit 1
  [[ "$LIVE" == */flimmer-live ]] || { print -u2 -- "live-server: unexpected LIVE folder $LIVE"; exit 1; }
  # The packages are never fetched for a refresh. The copy is `main` of the owner's checkout,
  # so where that checkout has the packages installed for the very same lock file they are
  # cloned from it (cp -c: no extra space); otherwise they are installed from npm's local
  # cache only (--offline) and WITHOUT the packages' install scripts (--ignore-scripts): a
  # script may fetch a binary or Node's headers whatever --offline says (bcrypt, canvas). The
  # native parts those scripts would have made are taken from the checkout
  # (native_parts_from_checkout), when it has the same versions. A refresh that would need the
  # network, for a package or for a native part, stops and says so: fetching is the owner's
  # decision (`code --fetch` after his yes: the registry, and the install scripts, as npm does it).
  # What the database copy was restored from is about the copy, not the code: kept (`db`).
  local restored_before=""; [[ -f "$RESTORED" ]] && restored_before=$(cat "$RESTORED")
  rm -rf "$LIVE/code"; mkdir -p "$LIVE/code"
  [[ -n "$restored_before" ]] && print -r -- "$restored_before" > "$RESTORED"
  # LIVE_REF: another branch of the server repo (a block branch that is not in main yet, tried
  # on the copy BEFORE it goes to main). The default is main.
  local ref=${LIVE_REF:-main}
  local rev dir; rev=$(git -C "$VP" rev-parse --short "$ref") || { print -u2 -- "live-server: no such ref $ref"; exit 1; }
  print -- "▸ server code: $ref at $rev"
  git -C "$VP" archive "$ref" | tar -x -C "$LIVE/code"
  print -r -- "$rev" > "$LIVE/code/REVISION"
  print -r -- "$ref" > "$LIVE/code/REF"
  for f in server/.env .env; do [[ -f "$VP/$f" ]] && { cp "$VP/$f" "$LIVE/code/$f"; chmod 600 "$LIVE/code/$f"; }; done
  local how="--offline --ignore-scripts" fetch=0; [[ "${1:-}" == --fetch ]] && { how=""; fetch=1; }
  : > "$LIVE/npm-ci.log"
  for dir in . server; do
    if [[ -d "$VP/$dir/node_modules" ]] && { [[ ! -f "$LIVE/code/$dir/package-lock.json" ]] \
         || cmp -s "$VP/$dir/package-lock.json" "$LIVE/code/$dir/package-lock.json"; } \
       && cmp -s "$VP/$dir/package.json" "$LIVE/code/$dir/package.json"; then
      cp -c -R "$VP/$dir/node_modules" "$LIVE/code/$dir/node_modules"
      print -- "  packages in ${dir}: cloned from the checkout (same package and lock files)"
    elif [[ ! -f "$LIVE/code/$dir/package-lock.json" ]]; then
      continue
    elif (cd "$LIVE/code/$dir" && npm ci --no-audit --no-fund ${=how} >> "$LIVE/npm-ci.log" 2>&1); then
      if (( fetch )); then
        print -- "  packages in ${dir}: installed from the registry, with their install scripts (--fetch)"
      else
        print -- "  packages in ${dir}: installed from the local cache, without install scripts"
        native_parts_from_checkout "$VP/$dir/node_modules" "$LIVE/code/$dir/node_modules" || {
          print -u2 -- "  Nothing was fetched and no install script was run. Fetching is the owner's decision: Tools/live-server.sh code --fetch"
          exit 1
        }
      fi
    else
      print -u2 -- "live-server: the packages in ${dir} differ from the checkout's and are not all in npm's local cache (see $LIVE/npm-ci.log)."
      print -u2 -- "  Nothing was fetched. Fetching them is the owner's decision: Tools/live-server.sh code --fetch"
      exit 1
    fi
  done
  (cd "$LIVE/code/server" && npm run build > "$LIVE/build.log" 2>&1) \
    && print -- "  built (dist/)" || { print -- "  the build failed (see $LIVE/build.log); start will run the sources with tsx, without watch"; }
}
# "fix/c at 59904be": the branch the code copy was taken from (LIVE_REF, main by default) and
# its commit, as `code` wrote them. A copy from before the branch was written says so.
code_ref() {
  local rev ref
  rev=$(cat "$LIVE/code/REVISION" 2>/dev/null) || { print -r -- "none"; return 0; }
  ref=$(cat "$LIVE/code/REF" 2>/dev/null) || ref="(branch not recorded)"
  print -r -- "$ref at $rev"
}
do_start() {
  [[ -d "$LIVE/code/server" && -d "$LIVE/uploads" ]] || { print -u2 -- "live-server: run setup first"; exit 1; }
  if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then print -- "already running (pid $(cat "$PIDFILE"))"; return 0; fi
  "$ROOT/Tools/pg-ref.sh" up >/dev/null
  if [[ "$(stored_keys)" != 0 ]]; then
    "$ROOT/Tools/pg-ref.sh" down >/dev/null
    print -u2 -- "live-server: the copy $DB holds stored provider keys; run '$SELF db' again (it removes them). Not starting."; exit 1
  fi
  local -a envs; local v
  for v in $PROVIDER_VARS; do envs+=("$v="); done
  envs+=("AUTO_ANALYZE_UPLOADS=false" "PORT=$PORT" "UPLOADS_DIR=$LIVE/uploads" "DATABASE_URL=$(live_db_url)" "NODE_ENV=production")
  # The copy's own throwaway encryption key, if `encrypt` has made one (never the owner's key).
  [[ -s "$LIVE/encryption.key" ]] && envs+=("SETTINGS_ENCRYPTION_KEY=$(cat "$LIVE/encryption.key")")
  has_var PUBLIC_URL && envs+=("PUBLIC_URL=http://localhost:$PORT")
  has_var API_URL && envs+=("API_URL=http://localhost:$PORT")
  local -a cmd
  # The suite's network guard is loaded into the server: a lookup of a name, or a socket to
  # anything but this machine and the database, is refused and written to the log as a line
  # starting "refuse-network:". So "did the pass reach a provider" is answered by the log.
  local guard=./test/helpers/refuse-network.mjs
  [[ -f "$LIVE/code/server/$guard" ]] || { print -u2 -- "live-server: the network guard $guard is missing from the code copy. Not starting."; "$ROOT/Tools/pg-ref.sh" down >/dev/null; exit 1; }
  if [[ -f "$LIVE/code/server/dist/index.js" ]]; then cmd=(node --import $guard dist/index.js); else cmd=(node --import tsx --import $guard src/index.ts); fi
  print -r -- "=== live-server start $(date '+%Y-%m-%d %H:%M:%S') $(code_ref) ===" >> "$LOG"
  (cd "$LIVE/code/server" && env $envs nohup $cmd >> "$LOG" 2>&1 & print -r -- $! > "$PIDFILE")
  local i; for i in {1..40}; do curl -sf -m 2 "http://127.0.0.1:$PORT/health" >/dev/null && break; sleep 1; done
  if curl -sf -m 2 "http://127.0.0.1:$PORT/health" >/dev/null; then
    print -- "✔ live server on http://localhost:$PORT (pid $(cat "$PIDFILE"), $(code_ref), ${cmd[1]} ${cmd[-1]}, outside network refused)"
  else
    print -u2 -- "live-server: the server did not answer on $PORT; see $LOG"; tail -5 "$LOG" >&2; exit 1
  fi
}
do_stop() {
  if [[ -f "$PIDFILE" ]]; then
    local pid; pid=$(cat "$PIDFILE")
    # Only the pid this script started, and only if it is still that server.
    if kill -0 "$pid" 2>/dev/null && ps -o command= -p "$pid" | grep -qE "dist/index.js|src/index.ts"; then
      kill "$pid"; local i; for i in {1..20}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
      print -- "stopped (pid $pid)"
    fi
    rm -f "$PIDFILE"
    "$ROOT/Tools/pg-ref.sh" down >/dev/null
  else
    print -- "not running"
  fi
}
# --- the pass's test account (`account`) -------------------------------------------------
# A restore of the copy (`db`) takes the test account with it: it is not in the owner's backup.
# `account` makes it again, from the files the first pass wrote, and puts it in the owner's
# workspace IN THE COPY as an editor:
#   $ACCOUNT_DIR/account.json           email, and the ids of the project it worked in
#   $ACCOUNT_DIR/account-password.txt   its password (made up; never printed, never on a command line)
# The account is registered through the live server's own API (so the password is hashed by
# the server, and it gets its own workspace as any new account does), and the membership is
# written to the copy's database, never to `videoproducer`. Nothing of the files is printed
# but ids. The pure parts below are tested by Tools/test-scripts.sh.
ACCOUNT_DIR=$LIVE_ACCOUNT_DIR       # default $FLIMMER_SCRATCH/live (Tools/lib/local-env.zsh)

is_uuid() { [[ "$1" =~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' ]]; }

# account_field <account.json> <key>: one top-level text value of the file ("" when it is not
# there). Refuses the keys that hold a secret.
account_field() {
  case "$2" in *oken*|*assword*|*ecret*) print -u2 -- "live-server: $2 is not read out of the account file"; return 64 ;; esac
  /usr/bin/python3 -I -c 'import json,sys
value = json.load(open(sys.argv[1])).get(sys.argv[2], "")
print(value if isinstance(value, str) else "")' "$1" "$2"
}

# account_body <account.json> <password file> [name]: the JSON body for register and login, on
# stdout. It HOLDS THE PASSWORD: only ever piped straight into curl (`--data @-`).
account_body() {
  /usr/bin/python3 -I -c 'import json,sys
account = json.load(open(sys.argv[1]))
password = open(sys.argv[2]).read().strip()
if not account.get("email") or len(password) < 8: sys.exit(3)
body = {"email": account["email"], "password": password}
if len(sys.argv) > 3: body["name"] = sys.argv[3]
print(json.dumps(body))' "$@"
}

# account_member_sql <workspace id> <user id> [project id]: the statements that make the user an
# editor of the workspace (and of the project, when one is given and it is in that workspace).
# Only ids that are UUIDs are taken (status 64 otherwise); safe to run twice.
account_member_sql() {
  local ws=$1 user=$2 project=${3:-}
  is_uuid "$ws" && is_uuid "$user" || { print -u2 -- "live-server: the workspace and the user must be ids"; return 64; }
  [[ -z "$project" ]] || is_uuid "$project" || { print -u2 -- "live-server: the project must be an id"; return 64; }
  print -r -- "insert into workspace_members (workspace_id, user_id, role) select '$ws', '$user', 'editor' where exists (select 1 from workspaces where id = '$ws') and not exists (select 1 from workspace_members where workspace_id = '$ws' and user_id = '$user');"
  # The project list goes by PROJECT membership (videoproducer server/src/routes/projects.ts),
  # so the workspace's editor is made an editor of every project in it as well: only then can a
  # pass open the owner's projects in the copy. Projects in the trash too (they come back with it).
  print -r -- "insert into project_members (project_id, user_id, role) select p.id, '$user', 'editor' from projects p where p.workspace_id = '$ws' and not exists (select 1 from project_members m where m.project_id = p.id and m.user_id = '$user');"
  print -r -- "select 'workspace_member=' || count(*) from workspace_members where workspace_id = '$ws' and user_id = '$user' and role = 'editor';"
  print -r -- "select 'projects=' || count(*) from projects where workspace_id = '$ws';"
  print -r -- "select 'project_member=' || count(*) from project_members m join projects p on p.id = m.project_id where p.workspace_id = '$ws' and m.user_id = '$user';"
}

# owner_workspace_sql [user to leave out]: the OWNER'S workspace in the copy, found without
# being told. The rule (the safe one of the two): the copy's FIRST user (the oldest account,
# which in the owner's database is the owner) and, of the workspaces that user owns, the one
# with the most projects (the oldest when they tie). Not "the workspace with the most projects
# in the whole copy": the test account's own workspace fills with a pass's projects and could
# win that count. The test account (its old id, when the file has one) is never the first user.
owner_workspace_sql() {
  local skip=${1:-}
  [[ -z "$skip" ]] || is_uuid "$skip" || { print -u2 -- "live-server: the user to leave out must be an id"; return 64; }
  print -r -- "select w.id from workspaces w where w.owner_id = (select id from users${skip:+ where id <> '$skip'} order by created_at asc, id asc limit 1) order by (select count(*) from projects p where p.workspace_id = w.id) desc, w.created_at asc, w.id asc limit 1;"
}

# account_counts <psql output>: "<workspace_member> <projects> <project_member>" from the three
# count lines of account_member_sql; fails (1) unless the account is the workspace's editor and
# a member of every project in it.
account_counts() {
  local out=$1 member projects in_projects
  member=${${(M)${(f)out}:#workspace_member=*}#*=}; projects=${${(M)${(f)out}:#projects=*}#*=}; in_projects=${${(M)${(f)out}:#project_member=*}#*=}
  print -r -- "${member:-0} ${projects:-0} ${in_projects:-0}"
  [[ "$member" == 1 && "$projects" == <-> && "$in_projects" == "$projects" ]]
}

# account_saved <old account.json> <answer of register or login> <new account.json>: the new
# file (mode 600): the old one's fields with the new user id and tokens. Prints the user id only.
account_saved() {
  ( umask 077; /usr/bin/python3 -I -c 'import json,sys
old = json.load(open(sys.argv[1])); answer = json.load(open(sys.argv[2]))
user = (answer.get("user") or {}).get("id"); tokens = answer.get("tokens") or {}
if not user or not tokens.get("accessToken"): sys.exit(3)
old["userId"] = user; old["tokens"] = tokens
json.dump(old, open(sys.argv[3], "w"), indent=2)
print(user)' "$@" )
}

do_account() {
  local file="$ACCOUNT_DIR/account.json" secret="$ACCOUNT_DIR/account-password.txt" ws=${1:-} project user code answer old counts found="given"
  [[ -f "$file" && -f "$secret" ]] || { print -u2 -- "live-server: $file and $secret must be there (the first pass wrote them)"; exit 1; }
  [[ "$DB" == flimmer_live ]] || { print -u2 -- "live-server: refusing to write to $DB"; exit 1; }
  curl -sf -m 3 "http://127.0.0.1:$PORT/health" >/dev/null \
    || { print -u2 -- "live-server: the live server is not running on $PORT; run '$SELF start' first (the account is made through its own API)"; exit 1; }
  project=$(account_field "$file" liveProject)
  "$ROOT/Tools/pg-ref.sh" up >/dev/null
  # The owner's workspace: given; else the one the pass's project is in; else found in the COPY
  # itself (owner_workspace_sql: the first user's workspace with the most projects).
  if [[ -z "$ws" ]] && is_uuid "$project"; then
    ws=$(pg psql -U videoproducer -d "$DB" -Atc "select workspace_id from projects where id = '$project'")
    found="the workspace of the pass's project"
  fi
  if ! is_uuid "$ws"; then
    old=$(account_field "$file" userId); is_uuid "$old" || old=""
    ws=$(owner_workspace_sql "$old" | pg psql -U videoproducer -d "$DB" -Atq)
    found="the first user's workspace with the most projects"
  fi
  if ! is_uuid "$ws"; then
    "$ROOT/Tools/pg-ref.sh" down >/dev/null
    print -u2 -- "live-server: could not tell which workspace is the owner's (the copy has no user who owns a workspace). Give it: $SELF account <workspace id>"; exit 1
  fi
  answer="$ACCOUNT_DIR/.account-answer.$$"
  ( umask 077; : > "$answer" )
  code=$(account_body "$file" "$secret" "Livepass Test" | curl -s -m 20 -o "$answer" -w '%{http_code}' -H 'Content-Type: application/json' --data @- "http://127.0.0.1:$PORT/api/auth/register")
  if [[ "$code" == 409 ]]; then   # it is there already (no restore since): sign in instead
    code=$(account_body "$file" "$secret" | curl -s -m 20 -o "$answer" -w '%{http_code}' -H 'Content-Type: application/json' --data @- "http://127.0.0.1:$PORT/api/auth/login")
  fi
  if [[ "$code" != 2* ]]; then
    rm -f "$answer"; "$ROOT/Tools/pg-ref.sh" down >/dev/null
    print -u2 -- "live-server: the server answered $code to the account's registration; nothing was changed"; exit 1
  fi
  user=$(account_saved "$file" "$answer" "$file.new") || { rm -f "$answer" "$file.new"; "$ROOT/Tools/pg-ref.sh" down >/dev/null; print -u2 -- "live-server: the server's answer had no user and tokens"; exit 1; }
  rm -f "$answer"
  mv "$file.new" "$file"
  counts=$(account_counts "$(account_member_sql "$ws" "$user" | pg psql -U videoproducer -d "$DB" -v ON_ERROR_STOP=1 -Atq)") \
    || { "$ROOT/Tools/pg-ref.sh" down >/dev/null; print -u2 -- "live-server: the account ($user) was made, but it is not an editor of workspace $ws and of all its projects in the copy (workspace member, projects, member of: ${counts:-nothing read}). Run '$SELF account $ws' again"; exit 1; }
  "$ROOT/Tools/pg-ref.sh" down >/dev/null
  print -- "✔ test account in the copy: user $user, editor of workspace $ws ($found) and of its ${${=counts}[2]} project(s); tokens written to ${file:t}"
}

# Sourced by the tests for the functions above: stop here.
[[ "${LIVE_SERVER_FUNCTIONS_ONLY:-}" == 1 ]] && return 0

# The backups and the account files are on the work volume, a USB disk that has gone away for a
# moment, and LIVE and TMPDIR may be moved there: each command stops with status 74, before it
# writes anything, when a volume it writes to is gone (Tools/lib/require-volume.zsh). Before
# that, a command whose folder is not set at all (no FLIMMER_WORK_VOLUME, no LIVE_BACKUPS or
# LIVE_ACCOUNT_DIR) stops with status 78 and says which setting is missing.
source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
case "${1:-}" in
  setup|db) local_env_need "live-server $1" LIVE_BACKUPS || exit $LOCAL_ENV_STATUS
            require_volume "live-server $1" "$LIVE" "$BACKUPS" "${TMPDIR:-}" ;;
  account)  local_env_need "live-server account" LIVE_ACCOUNT_DIR || exit $LOCAL_ENV_STATUS
            require_volume "live-server account" "$ACCOUNT_DIR" "${TMPDIR:-}" ;;
  code|migrate|encrypt|normalize-dry|script|uploads|start|stop|remove) require_volume "live-server $1" "$LIVE" "${TMPDIR:-}" ;;
esac

case "${1:-}" in
  setup)   mkdir -p "$LIVE"; do_uploads; do_code; do_db "${2:-}"
           print -- "  to have the pass's test account in the copy: '$SELF start', then '$SELF account'" ;;
  code)    do_stop; do_code "${2:-}" ;;
  migrate) do_stop; do_migrate ;;
  encrypt) do_stop; do_encrypt ;;
  normalize-dry) do_stop; do_normalize_dry ;;
  script)  shift; do_stop; do_readonly_script "$@" ;;
  db)      shift; do_stop; do_db "$@"
           # The restore took the pass's test account with it (it is not in the owner's backup).
           (( DB_SKIPPED )) || print -- "  the test account is gone with the old copy: run '$SELF start' and then '$SELF account' to make it again" ;;
  account) do_account "${2:-}" ;;
  uploads) do_stop; do_uploads ;;
  start)   do_start ;;
  stop)    do_stop ;;
  status)
    print -- "folder: $LIVE  code: $(code_ref)  port: $PORT"
    [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null && print -- "running (pid $(cat "$PIDFILE"))" || print -- "stopped" ;;
  outside)
    # What the server tried to reach outside this machine since the log began (refused each time).
    # Only what the guard can see: see "WHAT THE NETWORK GUARD STOPS, AND WHAT IT DOES NOT" above.
    local n; n=$(grep -c '^refuse-network:' "$LOG" 2>/dev/null || true)
    print -- "attempts to reach outside this machine, all refused: ${n:-0}"
    print -- "(counted: what the server's own code, its worker threads and its Node children tried, and child processes with an outside address on their command line. Not seen: a non-Node child that takes its address from a file, the environment or standard input.)"
    grep '^refuse-network:' "$LOG" 2>/dev/null | sed -E 's/^refuse-network: a test //' | sort | uniq -c | sort -rn | head -20 ;;
  remove)
    do_stop
    "$ROOT/Tools/pg-ref.sh" up >/dev/null
    pg psql -U videoproducer -d postgres -Atc "select 1 from pg_database where datname='$DB'" | grep -q 1 && pg dropdb -U videoproducer "$DB" && print -- "dropped $DB"
    "$ROOT/Tools/pg-ref.sh" down >/dev/null
    [[ "$LIVE" == */flimmer-live && -d "$LIVE" ]] && rm -rf "$LIVE" && print -- "removed $LIVE" ;;
  *) print -u2 -- "usage: $SELF setup [dump] | code | migrate | normalize-dry | db [--force] [dump] | uploads | start | stop | account [workspace id] | status | outside | remove"; exit 64 ;;
esac
