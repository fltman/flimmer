# The width of SparkKit's unit run: at most this many Swift Testing tests run at once.
# Sourced by Tools/check.sh (the step "SparkKit unit tests", the same in the targeted gate and at
# --merge and --full) and tested by Tools/test-scripts.sh.
#
#   test_width_args     # sets TEST_WIDTH_ARGS (the arguments for `swift test`) and TEST_WIDTH_NOTE
#                       # (one line for the summary); status 64, and a message, on a bad value
#
#   env: FLIMMER_TEST_WIDTH   at most this many tests at once (default 8); 0 = no limit, Swift
#                             Testing's own, where every test of the run starts at once
#
# Why (the stall measurement, item 5; block stallwidth 2026-11-30): without a limit Swift Testing
# starts the whole suite at once, some 2100 tests within half a second (672 of them on the main
# actor). The after-measurement on main 4bb847d, after items 1-4 and 6, still found all ten
# threads of the cooperative pool busy for 0.6-4.6 s at the start, a pool task waiting 4.0 s for
# a thread and GCD's default queue 4.5 s, a trivial pool test taking 3.6 s and the main-actor
# tests ending in a cluster with a median of 5.45 s: the tests waited for each other, not for
# their own work, and the tests with 5 s limits started inside that wait. 8 is below the pool's
# ten threads. The limit costs wall time and hides the queueing rather than removing it, which is
# why it came last.
#
# How: SwiftPM's hidden `swift test --experimental-maximum-parallelization-width <n>`, which it
# passes on to Swift Testing (Swift 6.4.2; a probe of 48 tests of 0.4 s each ran at most 8 at once
# with the flag, all 48 without it). Swift Testing reads the same setting from
# SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH; the flag is used because SwiftPM lists it
# (--help-hidden) and refuses it when a toolchain no longer has it, so the gate then fails and
# says so instead of quietly running without a limit.
# The width counts the tests' bodies: Swift Testing still reports every test as started at once
# ("Test … started"), and the time it gives a test ("passed after …") includes its wait for a
# place. It limits Swift Testing only; the XCTest tests run in their own process as before.

typeset -ga TEST_WIDTH_ARGS
typeset -g TEST_WIDTH_NOTE=""

test_width_args() {
  local width=${FLIMMER_TEST_WIDTH:-8}
  TEST_WIDTH_ARGS=()
  TEST_WIDTH_NOTE=""
  if [[ "$width" != <0-> ]]; then
    print -u2 -- "FLIMMER_TEST_WIDTH måste vara ett heltal, 0 eller större (0 = ingen gräns), inte \"$width\""
    return 64
  fi
  width=$(( 10#$width ))
  if (( width == 0 )); then
    TEST_WIDTH_NOTE="bredd: ingen gräns (FLIMMER_TEST_WIDTH=0)"
    return 0
  fi
  TEST_WIDTH_ARGS=(--experimental-maximum-parallelization-width "$width")
  TEST_WIDTH_NOTE="bredd: högst $width tester åt gången (FLIMMER_TEST_WIDTH, standard 8)"
  return 0
}
