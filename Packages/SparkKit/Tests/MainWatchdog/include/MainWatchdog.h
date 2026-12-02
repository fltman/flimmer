#ifndef FLIMMER_MAIN_WATCHDOG_H
#define FLIMMER_MAIN_WATCHDOG_H

/// The main watchdog of SparkKit's tests (MainWatchdog.c). Off unless FLIMMER_MAIN_WATCHDOG=1.

/// 1 when the watchdog runs in this process, else 0.
int flimmer_main_watchdog_enabled(void);
/// How many blocks of the main thread (no answer within the threshold) it has logged so far.
long flimmer_main_watchdog_blocks(void);

/// The aux probes: the pool probe (PoolProbe.swift) says it ran.
void flimmer_pool_beat(int which);

/// Tests only: starts `program argument` the way the watchdog starts `sample` (none of this
/// process's descriptors but standard input, output and error, on /dev/null), whether or not the
/// watchdog is on. The child's pid, or -1; the caller ends and reaps it.
int flimmer_main_watchdog_spawn_for_test(const char *program, const char *argument);

/// The test host's warm-up (TestHostWarmUp.c, block stallwidth): AppKit's one-time text-input
/// setup (+[NSTextInputContext initialize], which loads WritingToolsUI) when the bundle is loaded,
/// before the first test. Called by the constructor; once.
void flimmer_test_host_warm_up(void);
/// 1 when WritingToolsUI was loaded by the end of the warm-up, else 0.
int flimmer_test_host_warmed_up(void);

#endif
