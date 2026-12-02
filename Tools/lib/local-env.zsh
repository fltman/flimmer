# This Mac's own settings: the folders that differ from one Mac to another (the work volume, the
# sibling tools) are never written into a tracked file, but read from Tools/local.env, a file
# that is git-ignored and never committed, or from the environment. Sourced, not run, before
# anything else in a script (the library finds the tree from its own place):
#   source "${0:A:h}/lib/local-env.zsh"            # from a script in Tools/
#   local_env_need "<what>" <NAME>…                 # status 78 and one line when a NAME is empty
#
# The settings (docs/DEVELOPMENT.md, "Lokala inställningar"):
#   FLIMMER_WORK_VOLUME  the work volume (a disk under /Volumes): no default. Only what is kept
#                        there needs it (live-server's backups and account files); a script
#                        that needs it and finds it unset stops with status 78 and says so.
#   FLIMMER_SCRATCH      reports, measurements and account files; default
#                        $FLIMMER_WORK_VOLUME/<the scratch folder's name> (none without the
#                        volume, or without a name).
#   APPS_TOOLS           the sibling apps' shared tools (with-build-lock.sh, check-zsh-path.sh,
#                        with-gui-lock.sh), all optional: without them each script runs alone.
#   SITE_BUILDER         the folder of the series' site build (build.mjs, sources.json), which
#                        Tools/check.sh and Tools/commit-checked.sh --docs run.
#   LIVE_BACKUPS         the server's database backups (Tools/live-server.sh setup and db);
#                        default $FLIMMER_WORK_VOLUME/backups.
#   LIVE_ACCOUNT_DIR     the live pass's test account files (Tools/live-server.sh account);
#                        default $FLIMMER_SCRATCH/live.
#
# Which file: $FLIMMER_LOCAL_ENV when it is set (the tests point it at a file of their own, or
# at one that does not exist), else this tree's Tools/local.env, else the main checkout's
# Tools/local.env (a worktree has no untracked files of its own, and the blocks' worktrees use
# the same Mac's settings). The file is zsh, sourced: plain NAME=value lines. A setting already
# in the environment wins over the file, also an empty one (`FLIMMER_WORK_VOLUME= …` runs as if
# the volume were not set; an empty setting otherwise means its default). Nothing is exported,
# and nothing of the file is printed.
#
# The defaults of APPS_TOOLS and SITE_BUILDER, and the scratch folder's name, are the series'
# folders on the owner's Macs: they are in Tools/series-folders.env (APPS_TOOLS_DEFAULT,
# SITE_BUILDER_DEFAULT, FLIMMER_SCRATCH_FOLDER), sourced before Tools/local.env, so that the file
# and the environment go before them. A tree without that file (the public repository has none)
# has no defaults for them: the lock tools are then not used, and a script that needs the site
# build or the scratch folder says what to set. $FLIMMER_SERIES_ENV names another file instead
# (the tests' own, or one that does not exist).
#
# The exit status 78 (EX_CONFIG in sysexits.h) is used for nothing else in these scripts.
LOCAL_ENV_STATUS=78
typeset -ga LOCAL_ENV_NAMES=(FLIMMER_WORK_VOLUME FLIMMER_SCRATCH APPS_TOOLS SITE_BUILDER LIVE_BACKUPS LIVE_ACCOUNT_DIR)
typeset -g LOCAL_ENV_ROOT=${${(%):-%x}:A:h:h:h}
typeset -g LOCAL_ENV_FILE=""
typeset -g LOCAL_ENV_SERIES_FILE=""

# local_env_series_file: the series' defaults that are read, or nothing when there are none.
local_env_series_file() {
  if [[ -n "${FLIMMER_SERIES_ENV+x}" ]]; then
    [[ -n "$FLIMMER_SERIES_ENV" && -f "$FLIMMER_SERIES_ENV" ]] && print -r -- "${FLIMMER_SERIES_ENV:A}"
    return 0
  fi
  [[ -f "$LOCAL_ENV_ROOT/Tools/series-folders.env" ]] && print -r -- "$LOCAL_ENV_ROOT/Tools/series-folders.env"
  return 0
}

# local_env_file: the file that is read, or nothing when there is none.
local_env_file() {
  local _le_common
  if [[ -n "${FLIMMER_LOCAL_ENV+x}" ]]; then
    [[ -n "$FLIMMER_LOCAL_ENV" && -f "$FLIMMER_LOCAL_ENV" ]] && print -r -- "${FLIMMER_LOCAL_ENV:A}"
    return 0
  fi
  if [[ -f "$LOCAL_ENV_ROOT/Tools/local.env" ]]; then print -r -- "$LOCAL_ENV_ROOT/Tools/local.env"; return 0; fi
  _le_common=$(git -C "$LOCAL_ENV_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 0
  [[ "${_le_common:t}" == .git && -f "${_le_common:h}/Tools/local.env" ]] && print -r -- "${_le_common:h}/Tools/local.env"
  return 0
}

local_env_load() {
  local _le_name
  local -A _le_given
  local APPS_TOOLS_DEFAULT="" SITE_BUILDER_DEFAULT="" FLIMMER_SCRATCH_FOLDER=""
  for _le_name in $LOCAL_ENV_NAMES; do
    [[ -n "${(P)_le_name+x}" ]] && _le_given[$_le_name]=${(P)_le_name}
  done
  LOCAL_ENV_SERIES_FILE=$(local_env_series_file)
  [[ -n "$LOCAL_ENV_SERIES_FILE" ]] && source "$LOCAL_ENV_SERIES_FILE"
  LOCAL_ENV_FILE=$(local_env_file)
  [[ -n "$LOCAL_ENV_FILE" ]] && source "$LOCAL_ENV_FILE"
  for _le_name in ${(k)_le_given}; do typeset -g "$_le_name=${_le_given[$_le_name]}"; done
  # The defaults: only from $HOME, the repository or the work volume, never a name of a disk.
  # An empty setting is the same as none: its default.
  typeset -g APPS_TOOLS=${APPS_TOOLS:-$APPS_TOOLS_DEFAULT}
  typeset -g SITE_BUILDER=${SITE_BUILDER:-$SITE_BUILDER_DEFAULT}
  typeset -g FLIMMER_WORK_VOLUME=${FLIMMER_WORK_VOLUME:-}
  typeset -g FLIMMER_SCRATCH=${FLIMMER_SCRATCH:-${FLIMMER_WORK_VOLUME:+${FLIMMER_SCRATCH_FOLDER:+$FLIMMER_WORK_VOLUME/$FLIMMER_SCRATCH_FOLDER}}}
  typeset -g LIVE_BACKUPS=${LIVE_BACKUPS:-${FLIMMER_WORK_VOLUME:+$FLIMMER_WORK_VOLUME/backups}}
  typeset -g LIVE_ACCOUNT_DIR=${LIVE_ACCOUNT_DIR:-${FLIMMER_SCRATCH:+$FLIMMER_SCRATCH/live}}
}

# local_env_need <what> <NAME>…: status 78, and one line per empty setting, when one is empty.
local_env_need() {
  local what=$1 name from bad=0; shift
  for name in "$@"; do
    [[ -n "${(P)name:-}" ]] && continue
    from=""; [[ $name == FLIMMER_WORK_VOLUME ]] || from=" (inte heller FLIMMER_WORK_VOLUME, som den annars tas från)"
    print -u2 -- "✘ $what: $name är inte satt$from. Sätt den i Tools/local.env eller i miljön (docs/DEVELOPMENT.md, \"Lokala inställningar\") – avbryter innan något skrivs (status $LOCAL_ENV_STATUS)."
    bad=1
  done
  (( bad )) && return $LOCAL_ENV_STATUS
  return 0
}

local_env_load
