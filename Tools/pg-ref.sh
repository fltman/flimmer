#!/bin/zsh
# Reference-counted start/stop of the videoproducer Postgres container for test runs, so one agent
# never stops a database another agent (or the owner) is using.
#
#   Tools/pg-ref.sh up     # start postgres if needed; take one reference
#   Tools/pg-ref.sh down   # drop one reference; stop postgres only when the last reference goes
#                          #   AND this script was the one that started it
#   Tools/pg-ref.sh status
#
# State lives in /tmp/flimmer-pg.lock/ (a mkdir lock guards every change):
#   refs        – number of live references
#   started-by-us – present when postgres was NOT running before the first `up`
# Never runs `docker compose stop` for anything but the postgres service, never quits Docker Desktop.
set -euo pipefail
VP=${VP:-"${0:A:h}/../../videoproducer"}; [[ -d "$VP" ]] || VP="$HOME/Projekt/videoproducer"
STATE=/tmp/flimmer-pg.lock; GUARD=/tmp/flimmer-pg.guard
mkdir -p "$STATE"

with_guard() {
  local n=0
  until mkdir "$GUARD" 2>/dev/null; do (( ++n > 120 )) && { echo "pg-ref: guard busy" >&2; exit 75; }; sleep 0.5; done
  trap 'rmdir "$GUARD" 2>/dev/null' EXIT
  "$@"
  rmdir "$GUARD" 2>/dev/null; trap - EXIT
}
running() { (cd "$VP" && docker compose ps postgres --format '{{.State}}' 2>/dev/null) | grep -q running; }
refs() { cat "$STATE/refs" 2>/dev/null || echo 0; }

do_up() {
  local r=$(refs)
  if (( r == 0 )); then
    if running; then rm -f "$STATE/started-by-us"
    else (cd "$VP" && docker compose start postgres >/dev/null) && touch "$STATE/started-by-us"; fi
  fi
  echo $(( r + 1 )) > "$STATE/refs"
  for i in {1..30}; do (cd "$VP" && docker compose exec -T postgres pg_isready -U videoproducer >/dev/null 2>&1) && break; sleep 1; done
  echo "pg-ref: up (refs=$(refs))"
}
do_down() {
  local r=$(refs); (( r > 0 )) && r=$(( r - 1 ))
  echo $r > "$STATE/refs"
  if (( r == 0 )) && [[ -f "$STATE/started-by-us" ]]; then
    (cd "$VP" && docker compose stop postgres >/dev/null) && rm -f "$STATE/started-by-us"
    echo "pg-ref: last reference gone – stopped postgres (we started it)"
  else
    echo "pg-ref: down (refs=$r; postgres left $( [[ -f $STATE/started-by-us ]] && echo running-for-others || echo as-it-was ))"
  fi
}
case "${1:-}" in
  up) with_guard do_up ;;
  down) with_guard do_down ;;
  status) echo "refs=$(refs) started-by-us=$([[ -f $STATE/started-by-us ]] && echo yes || echo no) running=$(running && echo yes || echo no)" ;;
  *) echo "usage: $0 up|down|status" >&2; exit 64 ;;
esac
