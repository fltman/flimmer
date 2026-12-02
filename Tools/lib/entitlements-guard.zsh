# The entitlements a SIGNED Flimmer.app carries, compared with what is decided.
#
# A right can be in a source file and still be missing from the build (a generated file that is
# regenerated, a build setting that is dropped), and nothing says so until the feature that needs
# it fails. So the check reads the signed app itself, and the list must match exactly: a missing
# key fails, and so does one nobody decided on.
#
#   entitlement_keys_of <app or binary>      → the keys, sorted, one per line
#   entitlements_decide <got> <expected>     → 0 when the two lists are the same; else 1 and
#                                              one line per missing and per unexpected key
#   expected_app_entitlements debug|release  → the decided list

entitlement_keys_of() {
  codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null \
    | python3 -I -c 'import json,sys; print("\n".join(sorted(json.load(sys.stdin))))' 2>/dev/null
}

expected_app_entitlements() {
  local keys=(
    com.apple.security.app-sandbox
    com.apple.security.files.bookmarks.app-scope
    com.apple.security.files.user-selected.read-write
    com.apple.security.hardened-process
    com.apple.security.hardened-process.checked-allocations
    com.apple.security.hardened-process.checked-allocations.soft-mode
    com.apple.security.hardened-process.dyld-ro
    com.apple.security.hardened-process.enhanced-security-version-string
    com.apple.security.hardened-process.hardened-heap
    com.apple.security.hardened-process.platform-restrictions-string
    com.apple.security.network.client
    com.apple.security.network.server
    com.apple.security.temporary-exception.mach-lookup.global-name
  )
  # A debug build can be attached to; a release build never can.
  [[ "$1" == debug ]] && keys+=(com.apple.security.get-task-allow)
  print -l -- ${(o)keys}
}

entitlements_decide() {
  local got=$1 expected=$2 key rc=0
  [[ -n "$got" ]] || { print -- "kan inte läsa några rättigheter ur den signerade appen"; return 1; }
  for key in ${(f)expected}; do
    [[ $'\n'"$got"$'\n' == *$'\n'"$key"$'\n'* ]] || { print -- "saknas i den signerade appen: $key"; rc=1; }
  done
  for key in ${(f)got}; do
    [[ $'\n'"$expected"$'\n' == *$'\n'"$key"$'\n'* ]] || { print -- "finns i den signerade appen men är inte beslutad: $key"; rc=1; }
  done
  return $rc
}
