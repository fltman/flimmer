#!/bin/zsh
# Cleans up after a visit to Flimmer's GUEST copy (the series' shared rules "Gästkopior för prov": after
# the visit the visitor cleans the guest's own container with the owner's script). A guest that
# was started without window restoration otherwise leaves unsaved documents and saved windows
# behind for the next visitor.
#
#   Tools/guest-clean.sh             removes what the guest copy left, and prints each thing
#   Tools/guest-clean.sh --dry-run   prints what it would remove, removes nothing
#   scripts/guest-clean.sh           the same (where the family looks for it)
#
# It touches ONLY what belongs to the guest copy's bundle id, com.brattoo.flimmer.debug.guest:
#   ~/Library/Containers/com.brattoo.flimmer.debug.guest
#       the sandbox container: its settings, its autosaved documents
#       (Data/Library/Autosave Information), its saved window state
#       (Data/Library/Saved Application State), its local-mode data, linked-edit copies and caches
#   ~/Library/Saved Application State/com.brattoo.flimmer.debug.guest.savedState
#       saved window state outside the container, where the system has put one
# Nothing else: not the Debug build's container (com.brattoo.flimmer.debug), not the release
# build's, not the guest copy itself (build/guest), not the Keychain (a guest is started with
# -ai.noKeychain YES and has nothing there), and nothing by pattern: the two paths are exact.
#
# It REFUSES while a process with that bundle id is running (stop the guest first, with the pid
# you started), and it refuses every other bundle id: the id is not an argument.
# macOS may ask whether the terminal may change another app's data the first time; without
# that permission nothing is removed and the script says so.
set -euo pipefail
GUEST_ID="com.brattoo.flimmer.debug.guest"

# --- the pure parts (tested by Tools/test-scripts.sh on planted folders) ----------------------

# guest_clean_paths <bundle id> <home>: the paths that belong to the guest id, one per line.
# Any id but the guest copy's is refused (status 64): this script never cleans another app.
guest_clean_paths() {
  local id=$1 home=$2
  [[ "$id" == "$GUEST_ID" ]] || { print -u2 -- "guest-clean: \"$id\" is not Flimmer's guest copy ($GUEST_ID); nothing else is ever cleaned."; return 64; }
  [[ -n "$home" && "$home" == /* ]] || { print -u2 -- "guest-clean: no home folder"; return 64; }
  print -r -- "$home/Library/Containers/$id"
  print -r -- "$home/Library/Saved Application State/$id.savedState"
}

# guest_running <bundle id>: status 0 when a process with that bundle id is running.
# FLIMMER_GUEST_CLEAN_RUNNING=0|1 answers instead (the tests).
guest_running() {
  if [[ -n "${FLIMMER_GUEST_CLEAN_RUNNING:-}" ]]; then [[ "$FLIMMER_GUEST_CLEAN_RUNNING" == 1 ]]; return; fi
  /usr/bin/lsappinfo list 2>/dev/null | grep -qF "bundleID=\"$1\""
}

# guest_clean <bundle id> <home> <dry: 0|1>: removes (or lists) the guest's things. Prints one
# line per thing. Status 0 also when there was nothing; 1 when something could not be removed.
guest_clean() {
  local id=$1 home=$2 dry=$3 target size failed=0 found=0
  local -a targets
  targets=("${(@f)$(guest_clean_paths "$id" "$home")}") || return 64
  if guest_running "$id"; then
    print -u2 -- "guest-clean: a process with the bundle id $id is running. Stop the guest first (with the pid you started); nothing was removed."
    return 1
  fi
  for target in $targets; do
    # Exactly this id's folder, directly under the two Library folders: never anything else.
    [[ "$target" == "$home/Library/Containers/$id" || "$target" == "$home/Library/Saved Application State/$id.savedState" ]] || { print -u2 -- "guest-clean: unexpected path $target"; return 64; }
    [[ -e "$target" || -L "$target" ]] || continue
    found=1
    size=$(du -sk "$target" 2>/dev/null | cut -f1); size=${size:-0}
    if (( dry )); then
      print -- "would remove: $target ($size KB)"
    elif rm -rf -- "$target" 2>/dev/null && [[ ! -e "$target" && ! -L "$target" ]]; then
      print -- "removed: $target ($size KB)"
    else
      print -u2 -- "guest-clean: could NOT remove $target (macOS did not allow this terminal to change the app's data, or a file is in use). It is still there."
      failed=1
    fi
  done
  (( found )) || print -- "nothing to remove: the guest copy ($id) has left nothing in $home/Library"
  return $failed
}

# Sourced by the tests for the functions above: stop here.
[[ "${GUEST_CLEAN_FUNCTIONS_ONLY:-}" == 1 ]] && return 0

DRY=0
while (( $# )); do
  case $1 in
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) print -u2 -- "guest-clean: unknown argument: $1 (the bundle id is not an argument: only $GUEST_ID is cleaned)"; exit 64 ;;
  esac
done
guest_clean "$GUEST_ID" "${FLIMMER_GUEST_CLEAN_HOME:-$HOME}" $DRY
