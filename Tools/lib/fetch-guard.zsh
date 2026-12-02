# Nothing is fetched from the network unless the owner has said yes to that fetch
# (docs/DEVELOPMENT.md, "Hämta inget från nätet utan att fråga"). Two switches, used by the
# scripts that can fetch (Tools/fetch-node.sh, Tools/build-ffmpeg.sh, Tools/build-sparkle.sh):
#
#   FLIMMER_NO_FETCH=1   refuses EVERY fetch, also one asked for with --fetch. Tools/test-scripts.sh
#                        and Tools/release.sh (without --fetch) set it, so a check or a dry run
#                        can never turn into a download.
#   --fetch              (build-ffmpeg, build-sparkle) the owner's yes: without it those scripts
#                        use only what is already on this machine and stop when that is not enough.
#
#   fetch_guard <what>            status 1 and a clear message when FLIMMER_NO_FETCH=1
#   fetch_needs_flag <0|1> <what> status 1 and a clear message when --fetch was not given (0)
fetch_guard() {
  [[ "${FLIMMER_NO_FETCH:-}" == 1 ]] || return 0
  print -u2 -- "FLIMMER_NO_FETCH=1: vägrar hämta $1 från nätet. Inget hämtades."
  return 1
}
fetch_needs_flag() {
  fetch_guard "$2" || return 1
  [[ "$1" == 1 ]] && return 0
  print -u2 -- "Det här kräver en hämtning från nätet: $2. Inget hämtades. Hämtningar görs bara efter ägarens ja: kör igen med --fetch."
  return 1
}
