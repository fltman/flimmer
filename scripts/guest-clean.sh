#!/bin/zsh
# Cleans up after a visit to Flimmer's guest copy, where the family looks for it (the series' shared rules
# §1: after the visit the visitor runs `scripts/guest-clean.sh` in the owner's repository). The
# script itself is Tools/guest-clean.sh; see there for exactly what it touches (only the guest
# id's container and saved window state) and when it refuses.
#   scripts/guest-clean.sh --dry-run   lists what it would remove
#   scripts/guest-clean.sh             removes it, and prints each thing
exec "${0:A:h:h}/Tools/guest-clean.sh" "$@"
