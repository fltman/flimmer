#!/bin/zsh
# Runs a command that must not outlive its supervisor: a measurement or GUI script started by an
# agent. It ends the command when the time limit is reached or when the watched process is gone,
# so that a stopped agent cannot leave a script clicking on the screen unattended.
#
#   Tools/run-supervised.sh --timeout <seconds> [--watch <pid>] [--max-swap-mb <MB>]
#                           [--min-free-gb <GB> [--free-volume <path>]] -- <command> [args…]
#
# --timeout      required: the longest the command may run.
# --watch        the process whose disappearance ends the command (default: this script's parent).
# --max-swap-mb  ends the command when the Mac's swap in use goes above this (sysctl vm.swapusage),
#                read every 10 s: a build or a test suite that pushes a busy Mac into swap is
#                stopped before the swap files fill the home disk.
# --min-free-gb  ends the command when the free space on --free-volume (default
#                /System/Volumes/Data, the home disk, where macOS keeps its swap files) goes below
#                this, read every 10 s.
#
# THE DEFAULT IS MEANT: without --watch the command lives only as long as the process that
# started this script. Started in the background from a shell that exits at once (a tool call's
# `… &`, `zsh -c '… &'`), that parent is gone within a second, so the command is ended within a
# second (exit 125, "the watched process … is gone"), or not started when it is already gone.
# That is the guard working: nothing may go on after the one who started it. To keep something
# running after the starting shell, such as a `log stream` beside a GUI pass, give --watch the
# pid of a process that lives exactly as long as the agent (the agent's own process), never
# a pid you only guess.
#
# The command runs in its own process group. Ending it means: SIGTERM to that group and to every
# group a process of the command's tree made for itself (the series' with-gui-lock.sh and
# with-build-lock.sh put their command in a group of its own), then SIGKILL to the same groups
# three seconds later if anything is left. The groups are known by the group id this script
# created and by the tree under the command, recorded while it runs (so that a group whose
# leader is gone, its members handed to launchd, is still known), never by a name or a search;
# only processes of this user are signalled. Use it INSIDE the GUI lock (`with-gui-lock.sh
# flimmer -- Tools/run-supervised.sh …`) for a GUI script, so that the lock's wrapper sees the
# command end and releases the lock; a build or a test (`commit-checked.sh`, `check.sh`) takes
# the build lock itself and runs under this script directly.
# Exit: the command's own status; 124 on timeout; 125 when the watched process went away;
# 75 when swap or free space went past their limit; 64 on a usage error.
set -u
timeout=""; watch=$PPID; watch_given=0; max_swap_mb=""; min_free_gb=""; free_volume=/System/Volumes/Data
while [[ "${1:-}" == --* && "${1:-}" != -- ]]; do
  case "$1" in
    --timeout) timeout=${2:-}; shift 2 ;;
    --watch) watch=${2:-}; watch_given=1; shift 2 ;;
    --max-swap-mb) max_swap_mb=${2:-}; shift 2 ;;
    --min-free-gb) min_free_gb=${2:-}; shift 2 ;;
    --free-volume) free_volume=${2:-}; shift 2 ;;
    *) print -u2 -- "run-supervised: unknown option $1"; exit 64 ;;
  esac
done
if [[ "${1:-}" != -- || -z "$timeout" || "$timeout" != <-> || "$watch" != <-> || $# -lt 2 \
      || ( -n "$max_swap_mb" && "$max_swap_mb" != <-> ) || ( -n "$min_free_gb" && "$min_free_gb" != <-> ) ]]; then
  print -u2 -- "usage: $0 --timeout <seconds> [--watch <pid>] [--max-swap-mb <MB>] [--min-free-gb <GB> [--free-volume <path>]] -- <command> [args…]  (without --watch: ends when the process that started it ends)"; exit 64
fi
shift
# The parent already gone before this script read it: the parent is then launchd (pid 1), which
# would never go away. Refused the same way as a watched process that is gone.
if (( ! watch_given && watch == 1 )); then
  print -u2 -- "run-supervised: the process that started this is already gone (its shell ended at once), so there is nothing to watch; not starting. Give --watch the pid of a process that lives as long as you."
  exit 125
fi
kill -0 "$watch" 2>/dev/null || { print -u2 -- "run-supervised: the watched process $watch is not running; not starting."; exit 125; }
# The command inherits TMPDIR and the working folder, and the measurement and GUI scripts write
# their logs there: when either is on a volume under /Volumes that is gone, it is not started
# (status 74, Tools/lib/require-volume.zsh).
source "${0:A:h}/lib/require-volume.zsh" || exit 74
require_volume "run-supervised" "${TMPDIR:-}" "$PWD"

# Swap in use, in whole MB, and free space on the volume, in whole GB. FLIMMER_SUPERVISE_SWAP_MB
# and FLIMMER_SUPERVISE_FREE_GB stand in for them in Tools/test-scripts.sh (a file whose content
# is the number), so the limits are tested without filling a disk or the swap.
swap_mb() {
  if [[ -n "${FLIMMER_SUPERVISE_SWAP_MB:-}" ]]; then <"$FLIMMER_SUPERVISE_SWAP_MB"; return; fi
  sysctl -n vm.swapusage | sed -E 's/.*used = ([0-9]+)(\.[0-9]+)?M.*/\1/'
}
free_gb() {
  if [[ -n "${FLIMMER_SUPERVISE_FREE_GB:-}" ]]; then <"$FLIMMER_SUPERVISE_FREE_GB"; return; fi
  df -g "$free_volume" | awk 'NR==2 {print $4}'
}
resources_reason() {
  local v
  if [[ -n "$max_swap_mb" ]]; then
    v=$(swap_mb); [[ "$v" == <-> ]] && (( v > max_swap_mb )) && { print -- "swap in use is ${v} MB, above ${max_swap_mb} MB"; return; }
  fi
  if [[ -n "$min_free_gb" ]]; then
    v=$(free_gb); [[ "$v" == <-> ]] && (( v < min_free_gb )) && { print -- "$free_volume has ${v} GB free, below ${min_free_gb} GB"; return; }
  fi
}
if [[ -n "$max_swap_mb$min_free_gb" ]]; then
  reason=$(resources_reason)
  [[ -n "$reason" ]] && { print -u2 -- "run-supervised: $reason; not starting."; exit 75; }
fi

# The command becomes the leader of a new process group (perl ships with macOS; a script has no
# job control of its own), so its group id is its pid.
/usr/bin/perl -e 'setpgrp(0, 0) or die "setpgrp: $!"; exec { $ARGV[0] } @ARGV or die "exec: $!"' -- "$@" &
child=$!
group=$child
# Its start time at once, before anything else: perl's exec keeps it, and a command that exits at
# once is gone a moment later.
child_start=$(ps -o lstart= -p "$child" 2>/dev/null | sed -E 's/ +/ /g; s/^ //; s/ $//')
me=$(id -u)
# This script's own process group and those of the processes above it: never the command's, and
# never signalled. (The first look at the tree can come before perl's setpgrp has run, when the
# command is still in this script's group: that group must not be taken for one of the command's.)
typeset -A own
up=$$
while [[ "$up" == <-> ]] && (( up > 1 )); do
  own[$(ps -o pgid= -p "$up" 2>/dev/null | tr -d ' ')]=1
  up=$(ps -o ppid= -p "$up" 2>/dev/null | tr -d ' ')
done
unset 'own[]'
# Wait for the command to be in its group of its own (perl's setpgrp), at most 2 s.
for _ in {1..20}; do [[ "$(ps -o pgid= -p "$child" 2>/dev/null | tr -d ' ')" == "$child" ]] && break; sleep 0.1; done
# What this script has seen of the command's tree, so that a group id is only ever signalled while
# it is still the tree's: macOS gives a group id out again once all its members are gone.
#   seen[pid lstart]  every process seen in the tree, with its start time (`ps -o lstart`)
#   groups[pgid]      every process group seen in the tree
#   leader[pgid]      the start time of the group's leader (pid == pgid), when the leader was seen
typeset -A seen groups leader
snapshot() { ps -axo pid=,ppid=,pgid=,uid=,lstart= | awk -v me="$me" '$4 == me { print $1, $2, $3, $5, $6, $7, $8, $9 }'; }
groups[$group]=1
# The command's own group is this script's making: its leader counts as seen even when the command
# ended before its start time could be read (a command that leaves a child and exits at once), so
# that what it left in its group is still ended. A live process with that pid and another start
# time is then not the command, and its group is left alone.
leader[$group]=${child_start:-unknown}
[[ -n "$child_start" ]] && seen["$child $child_start"]=1
# The tree under the command (from the parent links), recorded only while the command itself is
# still the process this script started (same pid, same start time): once it is gone its pid may
# belong to anything.
record_groups() {
  local now; now=$(snapshot)
  local cur; cur=$(print -r -- "$now" | awk -v c="$child" '$1 == c { print $4, $5, $6, $7, $8 }')
  [[ -n "$child_start" && "$cur" == "$child_start" ]] || return 0
  local line pid pg start
  while read -r pid pg start; do
    [[ "$pid" == <-> && "$pg" == <-> ]] || continue
    seen["$pid $start"]=1
    (( pg > 1 && ! ${+own[$pg]} )) && groups[$pg]=1
    [[ "$pid" == "$pg" ]] && leader[$pg]=$start
  done < <(print -r -- "$now" | awk -v root="$child" '
      { parent[$1] = $2; pg[$1] = $3; st[$1] = $4 " " $5 " " $6 " " $7 " " $8 }
      END {
        inTree[root] = 1; changed = 1
        while (changed) { changed = 0; for (p in parent) if (!(p in inTree) && (parent[p] in inTree)) { inTree[p] = 1; changed = 1 } }
        for (p in inTree) if (p in pg) print p, pg[p], st[p]
      }')
}
# A group may be signalled when one of its members now is a process seen in the tree (same pid,
# same start time), or when its leader was seen and its id is not now a different process. Else
# the id has been given out again, and the group is left alone (and said so).
may_signal() {
  local g=$1 now=$2 members leader_now
  members=$(print -r -- "$now" | awk -v g="$g" '$3 == g { print $1 " " $4 " " $5 " " $6 " " $7 " " $8 }')
  [[ -n "$members" ]] || return 1
  local m; for m in ${(f)members}; do (( ${+seen[$m]} )) && return 0; done
  if (( ${+leader[$g]} )); then
    leader_now=$(print -r -- "$now" | awk -v g="$g" '$1 == g { print $4, $5, $6, $7, $8 }')
    [[ -z "$leader_now" || "$leader_now" == "${leader[$g]}" ]] && return 0
  fi
  print -u2 -- "run-supervised: process group $g is no longer the command's (its id was given out again); left alone."
  return 1
}
signal_groups() {
  local sig=$1 g now; now=$(snapshot)
  for g in ${(k)groups}; do
    if (( ${+own[$g]} )); then print -u2 -- "run-supervised: process group $g is this script's own or its caller's; never signalled."; continue; fi
    may_signal $g "$now" && kill -"$sig" -- -"$g" 2>/dev/null
  done
}
any_alive() {
  local g now; now=$(snapshot)
  for g in ${(k)groups}; do [[ -n "$(print -r -- "$now" | awk -v g="$g" '$3 == g' | head -1)" ]] && return 0; done; return 1
}
# Tools/test-scripts.sh only: a group id given as if it had been seen in the tree earlier, whose
# members have all gone since, now the id of a group that is not the command's.
# Tools/test-scripts.sh only: the race's outcome, this script's own group recorded as if it were
# the command's and with its leader's real start time, so that only the exclusion above stops it.
if [[ -n "${FLIMMER_SUPERVISE_TEST_RECORD_OWN_GROUP:-}" ]]; then
  g=$(ps -o pgid= -p $$ | tr -d ' ')
  groups[$g]=1; leader[$g]=$(ps -o lstart= -p "$g" 2>/dev/null | sed -E 's/ +/ /g; s/^ //; s/ $//')
fi
for g in ${=FLIMMER_SUPERVISE_TEST_STALE_GROUPS:-}; do [[ "$g" == <-> ]] && groups[$g]=1 && leader[$g]="Thu Jan  1 00:00:00 1970"; done
end_group() {
  record_groups
  signal_groups TERM
  local n=0
  while any_alive && (( n++ < 30 )); do sleep 0.1; done
  signal_groups KILL
}
trap 'end_group; exit 143' INT TERM HUP

deadline=$(( SECONDS + timeout ))
next_look=$SECONDS
while kill -0 "$child" 2>/dev/null; do
  if (( SECONDS >= deadline )); then
    print -u2 -- "run-supervised: time limit of ${timeout}s reached; ending the command."
    end_group; exit 124
  fi
  if ! kill -0 "$watch" 2>/dev/null; then
    print -u2 -- "run-supervised: the watched process $watch is gone; ending the command."
    end_group; exit 125
  fi
  if (( SECONDS >= next_look )); then
    next_look=$(( SECONDS + ${FLIMMER_SUPERVISE_LOOK_SECONDS:-10} ))
    record_groups
    if [[ -n "$max_swap_mb$min_free_gb" ]]; then
      reason=$(resources_reason)
      [[ -n "$reason" ]] && { print -u2 -- "run-supervised: $reason; ending the command."; end_group; exit 75; }
    fi
  fi
  sleep 1
done
wait "$child"; rc=$?
end_group                 # whatever the command left behind in its groups goes with it
exit $rc
