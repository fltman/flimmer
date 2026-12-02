#!/bin/zsh
# The guest copy of the Debug build, where the family looks for it (the series' shared rules:
# `scripts/guest-copy.sh` in each app's repository prints the copy's path). The script itself
# is Tools/guest-copy.sh; see there for what the copy is, how it is signed and how to start it:
#   open -n <path> --args -ApplePersistenceIgnoreState YES -muteAllPlayback YES -ai.noKeychain YES
exec "${0:A:h:h}/Tools/guest-copy.sh" "$@"
