# No script runs a bare `npx <package>`: when the package is not installed, npx downloads it
# from the registry without asking (`npx tsc` without TypeScript installed fetched the junk
# package "tsc", 2026-01). A script names the local binary (./node_modules/.bin/tsc) and says
# clearly when it is missing, or uses `npx --no` (never installs) or `npx --offline`.
#
#   npx_guard <file>…   prints "file:line: text" for every bare use and returns 1; 0 when none.
#
# What counts: `npx` as a command word followed by anything but --no, --no-install or --offline,
# in code. A comment line (#, //, *) is not code. In a Dockerfile's or package.json's JSON form
# (["npx", "vite"]) the quotes and commas are read as spaces first.
npx_guard() {
  setopt localoptions extendedglob
  local file line n bad=0 text
  for file in "$@"; do
    [[ -f "$file" ]] || continue
    n=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      n=$(( n + 1 ))
      [[ "$line" == *npx* ]] || continue
      text=${line##[[:space:]]#}
      [[ "$text" == \#* || "$text" == //* || "$text" == \** ]] && continue
      text=${text//[\"\',\[\]]/ }
      # Every use on the line, not only the first.
      while [[ "$text" =~ '(^|[^A-Za-z0-9_./-])npx[[:space:]]+([^[:space:]]+)' ]]; do
        text=${text:$MEND}
        case "${match[2]}" in --no|--no-install|--offline) continue ;; esac
        print -r -- "$file:$n: ${line##[[:space:]]#}"
        bad=1
        break
      done
    done < "$file"
  done
  return $bad
}
