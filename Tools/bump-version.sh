#!/bin/zsh
# Bumps the app version in project.yml (the source of truth; the Xcode project is generated).
#
#   usage: Tools/bump-version.sh <major|minor|patch|x.y.z>
#
# Sets MARKETING_VERSION and increments CURRENT_PROJECT_VERSION (the build number) by one.
# Changes project.yml only – commit it before running Tools/release.sh.
set -euo pipefail
cd "${0:A:h}/.."
FILE=project.yml
source "$PWD/Tools/lib/require-volume.zsh" || exit 74
require_volume "bump-version" "$PWD/$FILE"
kind="${1:-}"
[[ -n "$kind" && $# -eq 1 ]] || { echo "usage: Tools/bump-version.sh <major|minor|patch|x.y.z>" >&2; exit 2; }

current=$(sed -nE 's/^[[:space:]]+MARKETING_VERSION:[[:space:]]*"([^"]+)".*/\1/p' "$FILE" | head -1)
build=$(sed -nE 's/^[[:space:]]+CURRENT_PROJECT_VERSION:[[:space:]]*"([0-9]+)".*/\1/p' "$FILE" | head -1)
[[ "$current" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && -n "$build" ]] || {
  echo "Hittar inte MARKETING_VERSION (x.y.z) och CURRENT_PROJECT_VERSION i $FILE" >&2; exit 1; }
parts=("${(@s:.:)current}")
case "$kind" in
  major) next="$(( parts[1] + 1 )).0.0" ;;
  minor) next="${parts[1]}.$(( parts[2] + 1 )).0" ;;
  patch) next="${parts[1]}.${parts[2]}.$(( parts[3] + 1 ))" ;;
  *) [[ "$kind" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "Ogiltig version: $kind (major|minor|patch|x.y.z)" >&2; exit 2; }
     next="$kind" ;;
esac
[[ "$next" != "$current" ]] || { echo "Versionen är redan $current" >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/v$next" >/dev/null 2>&1; then
  echo "Taggen v$next finns redan" >&2; exit 1
fi
next_build=$(( build + 1 ))

sed -i '' -E \
  -e "s/^([[:space:]]+MARKETING_VERSION:[[:space:]]*)\"[^\"]+\"/\1\"$next\"/" \
  -e "s/^([[:space:]]+CURRENT_PROJECT_VERSION:[[:space:]]*)\"[0-9]+\"/\1\"$next_build\"/" "$FILE"
echo "Version $current ($build) → $next ($next_build)"
echo "Nästa steg: git commit -am \"Version $next\" && Tools/release.sh"
