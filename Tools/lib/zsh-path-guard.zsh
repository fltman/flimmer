# In zsh, `path` is tied to PATH: assigning to it (path=…, local path, typeset path,
# for path in …, read path) replaces the command search path, and every later command of the
# script is "not found". On 2026-11-16 that left a GUI test's cleanup undone.
#
#   source Tools/lib/zsh-path-guard.zsh
#   zsh_path_guard <file-or-folder>…     # 0 nothing found, 1 found (each as file:line: text)
#
# The family's shared guard does the work when it is there ($APPS_TOOLS/check-zsh-path.sh,
# or $FLIMMER_ZSH_PATH_GUARD); without it `zsh_path_guard_own` looks for the same things, so
# the check is the same on a Mac that has only this repository. A line that means it says so
# with a trailing comment containing "path-ok". Run by Tools/test-scripts.sh over Tools/ and
# scripts/.

# The shared guard's file, or nothing.
zsh_path_guard_shared() {
  local tools=${APPS_TOOLS:-$(zsh -c 'source "$1"; print -r -- "$APPS_TOOLS"' zsh "${${(%):-%x}:A:h}/local-env.zsh" 2>/dev/null)}
  local shared=${FLIMMER_ZSH_PATH_GUARD-${tools:+$tools/check-zsh-path.sh}}
  [[ -n "$shared" && -x "$shared" ]] && print -r -- "$shared"
}

# The same check, here: zsh scripts (first line names zsh, or *.zsh), comment lines skipped.
zsh_path_guard_own() {
  setopt local_options extended_glob
  local -a files
  local arg f first line
  local -i n found=0
  for arg in "$@"; do
    if [[ -d "$arg" ]]; then files+=("$arg"/**/*(.N))
    elif [[ -f "$arg" ]]; then files+=("$arg")
    else print -u2 -- "zsh-path-guard: no such file or folder: $arg"; return 64
    fi
  done
  for f in $files; do
    first=""
    IFS= read -r first < "$f" 2>/dev/null
    [[ "$f" == *.zsh || "$first" == "#!"*zsh* ]] || continue
    n=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      (( n++ ))
      [[ "$line" == [[:space:]]#\#* ]] && continue
      [[ "$line" == *path-ok* ]] && continue
      if [[ "$line" =~ '(^|[;&|(]|[[:space:]])(path=|local[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*path([[:space:]=]|$)|typeset[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*path([[:space:]=]|$)|for[[:space:]]+path[[:space:]]+in|read[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*path([[:space:]]|$))' ]]; then  # path-ok
        print -r -- "$f:$n: $line"
        found=1
      fi
    done < "$f"
  done
  (( found )) && { print -u2 -- "zsh-path-guard: in zsh, 'path' is PATH. Use another name (file, target, p)."; return 1; }
  return 0
}

zsh_path_guard() {
  local shared
  if shared=$(zsh_path_guard_shared); then "$shared" "$@"; else zsh_path_guard_own "$@"; fi
}
