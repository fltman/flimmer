# A test or script deletes only in the guest copy's own container, never in the real Flimmer's or
# its Debug build's (COMFORT f37df5a: a sibling's test script emptied the Debug build's autosaves
# and saved state, another's e2e script deleted its image library). Sourced by Tools/test-scripts.sh.
#
#   container_deletes <repo root>   prints file:line: text for every line that removes something
#                                   (rm, rmdir, unlink, removeItem, defaults delete, find -delete,
#                                   tccutil reset, rmSync, unlinkSync, rimraf, trashItem) and names
#                                   the real app's data: the bundle ids com.brattoo.flimmer and
#                                   com.brattoo.flimmer.debug (not .guest), or the user's own
#                                   Library/{Containers,Application Support,Saved Application State,
#                                   Preferences,Caches} through $HOME, ~ or /Users/<name>.
#                                   Status 1 when it printed anything.
#
# Where it looks: Tools/ and scripts/ (shell, JavaScript, Python), UITests/ and SparkKit's tests.
# Comment lines are not code. Tools/guest-clean.sh is the one script that cleans a container, and
# only the guest's: it is left out here, and its own tests prove it refuses every other id.
CONTAINER_GUARD_AWK=${${(%):-%x}:A:h}/container-guard.awk
container_deletes() {
  local root=${1:?root}
  local -a files
  files=( ${root}/Tools/**/*.(sh|zsh|mjs|js|py)(N.) ${root}/scripts/**/*(N.) \
          ${root}/UITests/**/*.swift(N.) ${root}/Packages/SparkKit/Tests/**/*.swift(N.) )
  local -a hits
  local f
  for f in $files; do
    [[ ${f:t} == guest-clean.sh && ${f:h:t} == (Tools|scripts) ]] && continue
    [[ $f == */Tools/lib/container-guard.zsh ]] && continue
    hits+=( ${(f)"$(awk -v file="${f#$root/}" -f "${CONTAINER_GUARD_AWK}" "$f")"} )
  done
  hits=( ${hits:#} )
  (( ${#hits} == 0 )) && return 0
  print -l -- $hits
  return 1
}
