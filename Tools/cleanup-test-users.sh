#!/bin/zsh
# Removes throwaway test accounts (native-e2e-*@spark.test) and everything they own, through
# Tools/cleanup-test-users.sql in the server's Postgres container.
#
#   usage: Tools/cleanup-test-users.sh              # ALL native-e2e-* accounts
#          Tools/cleanup-test-users.sh '<regex>'    # only emails matching the POSIX regex,
#                                                   # e.g. '^native-e2e-ui-' (standalone UI-test runs)
#   env:   VP  path to the videoproducer checkout (default: ../videoproducer next to this repo,
#              else ~/Projekt/videoproducer)
#
# Files under /uploads that belonged to the removed accounts are PRINTED, never deleted:
# asset rows can point at files that existed before the tests. Delete only exact, date-checked
# test files by hand.
set -euo pipefail
ROOT="${0:A:h}/.."
if [[ -z "${VP:-}" ]]; then
  VP="$ROOT/../videoproducer"
  [[ -d "$VP" ]] || VP="$HOME/Projekt/videoproducer"
fi
[[ -f "$VP/docker-compose.yml" ]] || { echo "Hittar inte videoproducer (sätt VP=…)" >&2; exit 2; }

args=(-U videoproducer -v ON_ERROR_STOP=1 -At -F ' ')
[[ -n "${1:-}" ]] && args+=(-v "emails=$1")
out=$(cd "$VP" && docker compose exec -T postgres psql "${args[@]}" < "$ROOT/Tools/cleanup-test-users.sql")

files=$(print -r -- "$out" | grep -E '^(asset|avatar|version|audio|world3d) ' | grep -oE '/uploads/[^ ]+' | sort -u || true)
if [[ -n "$files" ]]; then
  echo "Filer under uploads som hörde till de raderade testkontona (raderas INTE automatiskt):"
  print -r -- "$files" | sed 's/^/  /'
fi
remaining=$(print -r -- "$out" | sed -n 's/^remaining test users //p' | tail -1)
echo "Testkonton kvar som matchar${1:+ $1}: ${remaining:-?}"
[[ "$remaining" == 0 ]]
