# The volume guard: a script that writes under /Volumes/<name> first makes sure that the volume
# is there, is a mounted volume, and takes a write. Sourced, not run:
#   source "$ROOT/Tools/lib/require-volume.zsh"
#   require_volume "<what is about to write>" <path>…     # exits 74 when a volume is gone
#   volume_guard_check "<what>" <path>…                   # the same, but returns 74
#
# Why: the work volume (FLIMMER_WORK_VOLUME, Tools/lib/local-env.zsh) is a USB disk, and it has
# gone away for a moment twice. A script that went on writing then would leave half a log, half
# a build tree or half a commit, or, with the folder gone, write into a folder of the same name
# on another volume. So every script in Tools/ and scripts/ that writes under /Volumes (its own
# tree, TMPDIR, build trees, logs, test media, backups) asks this guard before
# it writes, and stops cleanly with its own status, 74, and one line that says which volume is
# missing. Nothing has been written then.
#
# For each path given (empty ones are skipped, and so is every path not under /Volumes):
#   1. /Volumes/<name> must exist;
#   2. it must be a volume of its own, not a folder left in /Volumes (its device must differ from
#      the device of /Volumes itself);
#   3. the nearest existing folder of the path must take a write: a probe file is made there with
#      mktemp and removed again (only that file, by the name mktemp gave).
# A path that does not exist yet is fine as long as its volume passes: the script makes it.
#
# The exit status 74 (EX_IOERR in sysexits.h) is used for nothing else in these scripts, so a
# caller can tell "the disk is gone, try again when it is back" from a failed check.
# FLIMMER_VOLUME_GUARD_ROOT replaces /Volumes, for this guard's own tests only
# (Tools/test-scripts.sh): no real volume is unmounted to test it.
VOLUME_GUARD_STATUS=74

volume_guard_mounts() { print -r -- "${FLIMMER_VOLUME_GUARD_ROOT:-/Volumes}"; }

# volume_guard_root <absolute path>: "/Volumes/<name>" for a path on a volume under /Volumes,
# else nothing.
volume_guard_root() {
  local mounts=$(volume_guard_mounts) target=$1 rest
  [[ "$target" == /private/Volumes/* && "$mounts" == /Volumes ]] && target=${target#/private}
  [[ "$target" == "$mounts"/?* ]] || return 0
  rest=${target#$mounts/}
  print -r -- "$mounts/${rest%%/*}"
}

volume_guard_device() { /usr/bin/stat -f %d "$1" 2>/dev/null; }

volume_guard_check() {
  local what=$1; shift
  local target vol dir probe mounts=$(volume_guard_mounts)
  for target in "$@"; do
    [[ -n "$target" ]] || continue
    target=${target:A}
    vol=$(volume_guard_root "$target")
    [[ -n "$vol" ]] || continue
    if [[ ! -d "$vol" ]]; then
      print -u2 -- "✘ $what: volymen $vol är inte monterad (behövs för $target) – avbryter innan något skrivs. Anslut disken och kör igen (status $VOLUME_GUARD_STATUS)."
      return $VOLUME_GUARD_STATUS
    fi
    if [[ "$(volume_guard_device "$vol")" == "$(volume_guard_device "$mounts")" ]]; then
      print -u2 -- "✘ $what: $vol är ingen monterad volym, bara en mapp som ligger kvar i $mounts (behövs för $target) – avbryter innan något skrivs. Anslut disken och kör igen (status $VOLUME_GUARD_STATUS)."
      return $VOLUME_GUARD_STATUS
    fi
    dir=$target
    while [[ ! -d "$dir" && "$dir" != "$vol" && "$dir" != / ]]; do dir=${dir:h}; done
    probe=$(mktemp "$dir/.flimmer-volume-probe.XXXXXX" 2>/dev/null) || probe=""
    if [[ -z "$probe" ]]; then
      print -u2 -- "✘ $what: $dir på $vol tar inte emot en skrivning (skrivskyddad, eller disken håller på att försvinna) – avbryter innan något skrivs (status $VOLUME_GUARD_STATUS)."
      return $VOLUME_GUARD_STATUS
    fi
    [[ "$probe" == "$dir"/.flimmer-volume-probe.?????? ]] && rm -f -- "$probe"
  done
  return 0
}

require_volume() {
  volume_guard_check "$@" || exit $VOLUME_GUARD_STATUS
}
