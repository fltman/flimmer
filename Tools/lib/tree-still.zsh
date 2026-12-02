# The tree stands still during the check: Tools/commit-checked.sh saves only the tree that was
# checked. Sourced, not run:
#   source "$ROOT/Tools/lib/tree-still.zsh"
#   tree_still_begin <repo> <path>…   # at the start of the check (after a --merge has been started)
#   tree_still_end                    # before `git add`: returns 1, naming the files, when it moved
#   tree_still_cleanup                # removes the marker (the gate's EXIT trap)
#
# Why: the gate used to commit whatever the paths held when the check ended. A file changed
# while the check ran, and perhaps changed back, was saved without having been checked (the
# 2026-11-27, from Jämmer).
#
# At the start two things are recorded, in this order:
#   1. a marker file in TMPDIR (never in the tree), named for the worktree and the pid, so that
#      gates running at the same time in other worktrees never share one;
#   2. the tree's state: `git ls-files -s` (the index), the content hash of every tracked file,
#      of every untracked file that is not ignored, and of every path given to commit.
# Before `git add` the gate refuses when
#   - a tracked file, an untracked one that is not ignored, or a given path, has a modification
#     time after the marker's (a change that was made and undone again is caught here, though its
#     content hash is the same as at the start), or
#   - the state differs (a file gone, a new file with an old time, the index changed).
# Ignored files (DerivedData/, build/, .build/, the server's node_modules) and everything outside
# the tree (TMPDIR, the build lock's files) do not count. Only regular files and links are timed:
# a folder's time changes when an ignored file in it comes or goes.
# Everything works on <repo> alone (the gate's $repo: this worktree, or the server's checkout).

typeset -g TREE_STILL_REPO="" TREE_STILL_MARKER="" TREE_STILL_STATE=""
typeset -ga TREE_STILL_GIVEN

# tree_still_entries <kind> <file>…: one line per file, "<kind> <what it is>\t<file>", in the
# current folder; a regular file's content is its git blob hash.
tree_still_entries() {
  local kind=$1 f i; shift
  local -a files hashes
  for f in "$@"; do
    if [[ -L "$f" ]]; then print -r -- "$kind link:$(readlink -- "$f")"$'\t'"$f"
    elif [[ -f "$f" ]]; then files+=("$f")
    elif [[ -d "$f" ]]; then print -r -- "$kind folder"$'\t'"$f"
    else print -r -- "$kind missing"$'\t'"$f"; fi
  done
  (( ${#files} )) || return 0
  hashes=( ${(f)"$(print -rl -- "${files[@]}" | git hash-object --stdin-paths 2>/dev/null)"} )
  if (( ${#hashes} != ${#files} )); then
    # A file went away between the look and the hash: the tree is moving (tree_still_end
    # counts every unreadable entry as changed, at the start or at the end).
    for f in "${files[@]}"; do print -r -- "$kind unreadable"$'\t'"$f"; done
    return 0
  fi
  for (( i = 1; i <= ${#files}; i++ )); do print -r -- "$kind ${hashes[i]}"$'\t'"${files[i]}"; done
}

# tree_still_state <path>…: the state of the tree in the current folder.
tree_still_state() {
  local -a index tracked untracked
  index=( ${(0)"$(git ls-files -s -z)"} )
  tracked=( ${(u)${(0)"$(git ls-files -z)"}} )
  untracked=( ${(0)"$(git ls-files -z -o --exclude-standard)"} )
  (( ${#index} )) && print -rl -- "index "${^index}
  tree_still_entries tracked "${tracked[@]}"
  tree_still_entries new "${untracked[@]}"
  tree_still_entries given "$@"
}

# tree_still_newer <marker> <path>…: the tracked, new (not ignored) and given files in the
# current folder whose modification time is after the marker's (nanoseconds, lstat).
tree_still_newer() {
  local marker=$1 f mark; shift
  local -a files
  for f in ${(u)${(0)"$(git ls-files -z; git ls-files -z -o --exclude-standard)"}} "$@"; do
    [[ -f "$f" || -L "$f" ]] && files+=("$f")
  done
  (( ${#files} )) || return 0
  mark=$(/usr/bin/stat -f %Fm -- "$marker") || { print -r -- "$marker (the marker is gone)"; return 0; }
  print -rN -- "${(u)files[@]}" | xargs -0 /usr/bin/stat -f '%Fm%t%N' -- 2>/dev/null | awk -F '\t' -v m="$mark" '
    BEGIN { split(m, a, "."); ms = a[1] + 0; mn = a[2] + 0 }
    { split($1, b, "."); s = b[1] + 0; n = b[2] + 0
      if (s > ms || (s == ms && n > mn)) { sub(/^[^\t]*\t/, ""); print } }' || true
}

tree_still_begin() {
  local repo=${1:A} tag tmp=${TMPDIR:-/tmp}; shift
  TREE_STILL_REPO=$repo; TREE_STILL_GIVEN=("$@")
  tag=${${repo:t}//[^A-Za-z0-9._-]/_}.$(print -rn -- "$repo" | /usr/bin/shasum | cut -c1-8)
  TREE_STILL_MARKER=$(mktemp "${tmp%/}/commit-checked.$tag.$$.XXXXXX") \
    || { print -u2 -- "commit-checked: could not make the marker in ${tmp%/}; nothing committed."; return 1; }
  # The marker first, then the state: a change between the two is after the marker.
  TREE_STILL_STATE=$(cd "$repo" && tree_still_state "$@") \
    || { print -u2 -- "commit-checked: could not read the state of $repo; nothing committed."; return 1; }
}

tree_still_end() {
  local after f
  local -a before_lines after_lines newer changed named
  after=$(cd "$TREE_STILL_REPO" && tree_still_state "${TREE_STILL_GIVEN[@]}") || after="state unreadable"$'\t'"(the tree's state could not be read)"
  newer=( ${(f)"$(cd "$TREE_STILL_REPO" && tree_still_newer "$TREE_STILL_MARKER" "${TREE_STILL_GIVEN[@]}")"} )
  before_lines=( ${(f)TREE_STILL_STATE} ); after_lines=( ${(f)after} )
  changed=( ${(u)${${before_lines:|after_lines}#*$'\t'}} ${(u)${${after_lines:|before_lines}#*$'\t'}} )
  changed+=( ${${(M)before_lines:#* unreadable$'\t'*}#*$'\t'} ${${(M)after_lines:#* unreadable$'\t'*}#*$'\t'} )
  (( ${#newer} == 0 && ${#changed} == 0 )) && return 0
  print -u2 -- "commit-checked: the tree changed while the check ran, so what passed is not what would be saved; nothing staged, nothing committed. In $TREE_STILL_REPO:"
  for f in ${(u)newer}; do print -u2 -r -- "  $f (written after the check started)"; named+=("$f"); done
  for f in ${(u)changed}; do
    (( ${named[(Ie)$f]} )) || print -u2 -r -- "  $f (its content, presence or index entry differs from the start)"
  done
  print -u2 -- "Let the tree stand still during the check (no edits, no other tool writing in it) and run the same command again."
  return 1
}

tree_still_cleanup() { [[ -n "$TREE_STILL_MARKER" ]] && rm -f -- "$TREE_STILL_MARKER"; return 0; }
