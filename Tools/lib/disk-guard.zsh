# Free-space guard, shared by the scripts that write large things: Tools/release.sh,
# Tools/check.sh, Tools/stage-local-server.sh, Tools/embed-local-helper.sh,
# Tools/build-ffmpeg.sh, Tools/build-sparkle.sh and Tools/fetch-node.sh. Sourced, not run:
#   source "${0:A:h}/lib/disk-guard.zsh"
#
# Why: twice on 2026-11-15 a build filled the home volume (1.5 GB left). Everything large
# these scripts write goes to the repository's own volume (`build/`, `DerivedData/`), and
# before and after each large step the guard looks at two volumes:
#   - the HOME volume (where Xcode, SwiftPM and the system keep caches whatever we do):
#     the step is refused, or the script stops after it, when it has FLIMMER_MIN_HOME_FREE_GB
#     (default 6) GB free or less;
#   - the OUTPUT volume: the step is refused when it has less free than the step needs.
#     When the output folder is on the home volume itself, the step must also leave the
#     home volume above its limit.
#
#   disk_guard_before <step> <output folder> <MB the step needs there>
#   disk_guard_after  <step> <output folder>
#
# Both print one line to stderr and return 1 when the step must not run (or must not be
# followed by another). Callers stop: `disk_guard_before … || exit 1`.
#
# FLIMMER_MIN_HOME_FREE_GB is for testing the guard only: a release is never run with a
# lower limit. FLIMMER_DISK_GUARD_HOME (a folder) replaces $HOME as the folder whose volume
# is the home volume; also for tests only (Tools/test-scripts.sh).

# Free space, in KB, of the volume that holds <path> (the nearest existing parent folder).
disk_guard_free_kb() {
  local dir=$1
  while [[ ! -e "$dir" && "$dir" != / && -n "$dir" ]]; do dir=${dir:h}; done
  df -k "$dir" 2>/dev/null | awk 'NR == 2 { print $4 }'
}

# The device of the volume that holds <path>: two folders are on one volume when these match.
disk_guard_device() {
  local dir=$1
  while [[ ! -e "$dir" && "$dir" != / && -n "$dir" ]]; do dir=${dir:h}; done
  df -k "$dir" 2>/dev/null | awk 'NR == 2 { print $1 }'
}

disk_guard_gb() { awk -v kb="$1" 'BEGIN { printf "%.1f", kb / 1048576 }'; }

# The decision, on numbers alone (this is what the unit tests call):
#   disk_guard_decide <step> <home free KB> <output free KB> <needed KB> <same volume: 0|1> <limit KB> [<output folder>]
# Returns 0 and prints nothing when the step may run; else prints why and returns 1.
disk_guard_decide() {
  local step=$1 home_kb=$2 out_kb=$3 need_kb=$4 same=$5 limit_kb=$6 where=${7:-utdatavolymen}
  if [[ -z "$home_kb" || -z "$out_kb" || "$home_kb" != <-> || "$out_kb" != <-> ]]; then
    print -u2 -- "✘ $step: kan inte läsa ledigt utrymme (df) – avbryter hellre än att chansa."
    return 1
  fi
  if (( home_kb <= limit_kb )); then
    print -u2 -- "✘ $step: hemvolymen har $(disk_guard_gb $home_kb) GB ledigt, gränsen är $(disk_guard_gb $limit_kb) GB – avbryter. Frigör utrymme på hemvolymen och kör igen."
    return 1
  fi
  if (( out_kb < need_kb )); then
    print -u2 -- "✘ $step: behöver $(disk_guard_gb $need_kb) GB i $where, där finns $(disk_guard_gb $out_kb) GB ledigt – avbryter."
    return 1
  fi
  if (( same )) && (( home_kb - need_kb <= limit_kb )); then
    print -u2 -- "✘ $step: $where ligger på hemvolymen; steget behöver $(disk_guard_gb $need_kb) GB och skulle lämna $(disk_guard_gb $(( home_kb - need_kb ))) GB ledigt där, gränsen är $(disk_guard_gb $limit_kb) GB – avbryter. Lägg utdata på en annan volym."
    return 1
  fi
  return 0
}

disk_guard_limit_kb() { awk -v gb="${FLIMMER_MIN_HOME_FREE_GB:-6}" 'BEGIN { printf "%d", gb * 1048576 }'; }

disk_guard_before() {
  local step=$1 out=$2 need_mb=${3:-0}
  local home=${FLIMMER_DISK_GUARD_HOME:-$HOME}
  local same=0; [[ "$(disk_guard_device "$home")" == "$(disk_guard_device "$out")" ]] && same=1
  disk_guard_decide "$step" "$(disk_guard_free_kb "$home")" "$(disk_guard_free_kb "$out")" $(( need_mb * 1024 )) $same "$(disk_guard_limit_kb)" "$out"
}

# After a step: nothing more is needed on the output volume, but the home volume must still
# be above its limit (a step can fill it through caches we do not control).
disk_guard_after() {
  local step=$1 out=$2
  local home=${FLIMMER_DISK_GUARD_HOME:-$HOME}
  local home_kb; home_kb=$(disk_guard_free_kb "$home")
  if [[ "$home_kb" != <-> ]] || (( home_kb <= $(disk_guard_limit_kb) )); then
    print -u2 -- "✘ efter $step: hemvolymen har $(disk_guard_gb ${home_kb:-0}) GB ledigt, gränsen är $(disk_guard_gb $(disk_guard_limit_kb)) GB – avbryter innan nästa steg. Det som steget skrev ligger kvar i $out."
    return 1
  fi
  return 0
}

# One line for the log: what is free where.
disk_guard_report() {
  local out=$1 home=${FLIMMER_DISK_GUARD_HOME:-$HOME}
  print -- "  ledigt: hemvolymen $(disk_guard_gb $(disk_guard_free_kb "$home")) GB, ${out} $(disk_guard_gb $(disk_guard_free_kb "$out")) GB (gräns för hemvolymen: ${FLIMMER_MIN_HOME_FREE_GB:-6} GB)"
}
