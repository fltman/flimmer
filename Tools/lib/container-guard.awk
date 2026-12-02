# Used by Tools/lib/container-guard.zsh: prints file:line: text for a line that removes something
# and names the real Flimmer's data (see there). `file` is passed in with -v.
/^[[:space:]]*(#|\/\/)/ { next }
{
  line = $0
  del = (line ~ /(^|[^A-Za-z_.-])(rm|rmdir|unlink|srm)([[:space:]]|$)/ \
         || line ~ /removeItem|defaults[[:space:]]+delete|[[:space:]]-delete([[:space:]]|$)|tccutil[[:space:]]+reset|rmSync|unlinkSync|rimraf|trashItem/)
  if (!del) next
  real = 0
  ids = line
  gsub(/com\.brattoo\.flimmer(\.debug)?\.guest/, "", ids)      # the guest copy may be cleaned
  if (ids ~ /com\.brattoo\.flimmer/) real = 1
  paths = line
  gsub(/(Containers|Saved Application State)\/com\.brattoo\.flimmer(\.debug)?\.guest/, "", paths)   # the guest's own
  if (paths ~ /(\$HOME|\$\{HOME\}|~|\/Users\/[^\/[:space:]]+)\/Library\/(Containers\/|Application Support|Saved Application State\/|Preferences|Caches)/) real = 1
  if (real) print file ":" NR ": " line
}
