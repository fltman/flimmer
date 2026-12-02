#!/bin/zsh
# Starts the Flimmer TEST server: the only server the E2E scripts (Tools/*-e2e.mjs) and
# Tools/check.sh talk to. Those scripts register throwaway accounts and send addresses like
# 169.254.169.254, so this process is made unable to reach anything of the owner's:
#
#   network    the server's network guard (server/test/helpers/refuse-network.mjs) is loaded with
#              `node --import`: a name lookup, or a socket to anything but this machine, is refused
#              and logged as "refuse-network: …". The server itself refuses to start without it.
#   database   the EMBEDDED database (DB_DRIVER=pglite) in memory: empty and migrated at every
#              start, gone when the server stops. No Postgres, never the database `videoproducer`.
#              A DATABASE_URL in the caller's environment is NOT passed on. (TEST_DATABASE_URL=… is
#              taken instead of the embedded one only when its database name starts with
#              `flimmer_test`; the script does not create or migrate that database.)
#   keys       every provider variable is empty, and the server exits at start when its database
#              holds a stored key (workspace_settings api_key:*, custom_models.api_key): a stored
#              key wins over the empty environment.
#   .env       not read at all (FLIMMER_NO_DOTENV=1); the environment is built from nothing
#              (`env -i`) with made-up token secrets.
#   uploads    a folder of this repository's own (build/test-server/uploads), emptied at every
#              start; never the server's uploads folder.
#   port       3998 (the owner's own server is on 3001, and the scripts never talk to that).
#
# The server then says so in `GET /health` ("testServer": {"networkGuard": true, "database":
# "pglite:memory", …}), and the E2E scripts and check.sh refuse a server that does not
# (Tools/lib/test-server.mjs).
#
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
#   Closing that needs the operating system (a sandbox
#   profile around the process group, or packet-filter rules); neither is built
#   (docs/DEVELOPMENT.md, "Vad nätvakten inte stoppar").
#
#   usage: Tools/test-server.sh            # foreground, on port 3998
#          PORT=3997 Tools/test-server.sh  # another port (then FLIMMER_TEST_SERVER_URL for the scripts)
#          Tools/test-server.sh --check    # says what it would start with, starts nothing
#
# The server repo is ../videoproducer next to this repo, else ~/Projekt/videoproducer, or $VP.
# Its packages must be installed already: nothing is fetched here.
set -euo pipefail
ROOT=${0:A:h:h}
GUARD=test/helpers/refuse-network.mjs
PROVIDER_VARS=(OPENROUTER_API_KEY OPENAI_API_KEY ANTHROPIC_API_KEY FAL_KEY FAL_API_KEY REPLICATE_API_TOKEN
               GOOGLE_API_KEY GOOGLE_AI_API_KEY GEMINI_API_KEY ELEVENLABS_API_KEY HEDRA_API_KEY XAI_API_KEY)

# test_database_name <url>: the database's name in a PostgreSQL connection string ("" if none).
test_database_name() {
  [[ "$1" =~ '^postgres(ql)?://[^/]*/([^?#]*)' ]] && print -r -- "${match[2]}" || print -r -- ""
}
# test_database_refusal <url>: status 1 and the reason when the address is not a test database.
# An empty address is the embedded database. The address itself is never printed.
test_database_refusal() {
  [[ -z "$1" ]] && return 0
  local name; name=$(test_database_name "$1")
  [[ "$name" == flimmer_test* ]] && return 0
  print -u2 -- "test-server: the database is ${name:-not named}; a test server runs against the embedded database or one named flimmer_test…, never anything else. Not starting."
  return 1
}
# test_server_env <port> <uploads> [test database url]: the WHOLE environment of the server,
# one NAME=value per line. Nothing of the caller's environment is in it but PATH, HOME and TMPDIR.
test_server_env() {
  local v
  print -r -- "PATH=$PATH"; print -r -- "HOME=$HOME"; print -r -- "TMPDIR=${TMPDIR:-/tmp}"
  print -r -- "FLIMMER_TEST_SERVER=1"; print -r -- "FLIMMER_NO_DOTENV=1"
  print -r -- "NPM_CONFIG_UPDATE_NOTIFIER=false"
  if [[ -n "${3:-}" ]]; then print -r -- "DATABASE_URL=$3"; else print -r -- "DB_DRIVER=pglite"; fi
  print -r -- "PORT=$1"; print -r -- "UPLOADS_DIR=$2"; print -r -- "AUTO_ANALYZE_UPLOADS=false"
  print -r -- "JWT_SECRET=$(uuidgen)$(uuidgen)"; print -r -- "JWT_REFRESH_SECRET=$(uuidgen)$(uuidgen)"
  for v in $PROVIDER_VARS; do print -r -- "$v="; done
}
# test_server_env_refusal <environment, one per line>: the last check before the start, on the
# environment as it will be: the database is a test database, .env is off, the test mode is on.
test_server_env_refusal() {
  local -A vars; local line v
  for line in "${(@f)1}"; do [[ "$line" == *=* ]] && vars[${line%%=*}]=${line#*=}; done
  test_database_refusal "${vars[DATABASE_URL]:-}" || return 1
  [[ -n "${vars[DATABASE_URL]:-}" || "${vars[DB_DRIVER]:-}" == pglite ]] || { print -u2 -- "test-server: no database is chosen. Not starting."; return 1; }
  for v in FLIMMER_TEST_SERVER FLIMMER_NO_DOTENV; do
    [[ "${vars[$v]:-}" == 1 ]] || { print -u2 -- "test-server: $v=1 is not in the server's environment. Not starting."; return 1; }
  done
  [[ -n "${vars[UPLOADS_DIR]:-}" ]] || { print -u2 -- "test-server: UPLOADS_DIR is not set. Not starting."; return 1; }
  for v in $PROVIDER_VARS; do
    [[ -n "${(k)vars[(I)$v]}" && -z "${vars[$v]}" ]] || { print -u2 -- "test-server: $v is not empty in the server's environment. Not starting."; return 1; }
  done
}

# Sourced by the tests for the functions above: stop here.
[[ "${TEST_SERVER_FUNCTIONS_ONLY:-}" == 1 ]] && return 0

if [[ -z "${VP:-}" ]]; then
  VP="$ROOT/../videoproducer"
  [[ -d "$VP" ]] || VP="$HOME/Projekt/videoproducer"
fi
VP=${VP:A}
[[ -d "$VP/server" ]] || { print -u2 -- "Hittar inte servern i $VP (sätt VP=…)"; exit 2; }
PORT=${PORT:-3998}
UPLOADS="$ROOT/build/test-server/uploads"

# The guard must be there, and be the one that marks the process (the server checks the mark).
[[ -f "$VP/server/$GUARD" ]] && grep -q "flimmer.networkGuard" "$VP/server/$GUARD" \
  || { print -u2 -- "test-server: the network guard $GUARD is missing from $VP/server, or is an older one that does not mark the process. Not starting."; exit 1; }
grep -q "test-server-guard" "$VP/server/src/index.ts" 2>/dev/null \
  || { print -u2 -- "test-server: this server does not check itself as a test server (src/lib/test-server-guard.ts is not loaded by src/index.ts). Not starting."; exit 1; }
[[ -e "$VP/server/node_modules/tsx" ]] \
  || { print -u2 -- "test-server: the server's packages are not installed ($VP/server/node_modules/tsx). Nothing is fetched from here; install them first (the owner's decision)."; exit 1; }

environment=$(test_server_env "$PORT" "$UPLOADS" "${TEST_DATABASE_URL:-}")
test_server_env_refusal "$environment" || exit 1
database="the embedded database, in memory"; [[ -n "${TEST_DATABASE_URL:-}" ]] && database="PostgreSQL database $(test_database_name "$TEST_DATABASE_URL")"

if [[ "${1:-}" == --check ]]; then
  print -- "test-server would start $VP/server on port $PORT: $database, uploads in ${UPLOADS#$ROOT/}, network guard $GUARD"
  names=(); for line in "${(@f)environment}"; do names+=("${line%%=*}"); done
  print -- "environment (names only): $names"
  exit 0
fi
[[ -z "${1:-}" ]] || { print -u2 -- "usage: $0 [--check]"; exit 64; }

source "$ROOT/Tools/lib/require-volume.zsh" || exit 74
# The uploads folder is in this tree, and the server gets TMPDIR: both may be on the work volume.
require_volume "test-server" "$UPLOADS" "${TMPDIR:-}"
[[ "$UPLOADS" == */build/test-server/uploads ]] && rm -rf "$UPLOADS"
mkdir -p "$UPLOADS"
print -- "Flimmer-testserver på port $PORT: $database, nätvakten laddad, inga nycklar, ingen .env ($VP/server)"
cd "$VP/server"
# No `tsx watch`: a restart in the middle of a run would empty the database in memory.
exec env -i "${(@f)environment}" node --import tsx --import "./$GUARD" src/index.ts
