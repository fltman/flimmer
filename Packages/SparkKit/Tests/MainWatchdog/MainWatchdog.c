// The main watchdog of SparkKit's tests: how long the main thread (and so the main actor, which
// every @MainActor suite shares) goes without answering, and what it is doing meanwhile.
//
//   FLIMMER_MAIN_WATCHDOG=1 swift test --package-path Packages/SparkKit
//
// Off unless FLIMMER_MAIN_WATCHDOG is 1: nothing starts, nothing is written. On, a thread of its
// own puts a ping on the main queue every 50 ms and waits for it to run. A ping that has not run
// within FLIMMER_MAIN_WATCHDOG_MS (default 250) is a block:
//   - every FLIMMER_MAIN_WATCHDOG_STACK_MS (default 50) of the block, at most 200 times, the main
//     thread is stopped for a moment (thread_suspend), its frame chain is read and it goes on; the
//     stack is written (symbolised) after it goes on. A block is often not one long job but many
//     jobs queued on the main queue one after the other: the stacks show each of them, and the
//     report counts how much of the block each one had;
//   - at 1 s, once per block and at most 25 times a run, `/usr/bin/sample <own pid> 1` is started
//     (macOS may refuse it for a test helper signed with the hardened runtime; the log says so);
//   - when the ping runs, the block's length is written.
// The log is FLIMMER_MAIN_WATCHDOG_DIR (default TMPDIR)/main-watchdog-<pid>.log, never inside
// the tests' own temporary root, which must be empty at the end. One line per block also goes to
// standard error, "[main-watchdog] …", so that it falls among the tests' own start and end lines
// and shows which tests were running. Tools/main-watchdog-report.py lists the longest blocks.
//
// A constructor, because Swift Testing has no hook that runs before every suite; it lives in a
// C target because a Swift file cannot have one.
#include "MainWatchdog.h"

#include <dispatch/dispatch.h>
#include <execinfo.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <pthread.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

static _Atomic int enabled = 0;
static _Atomic long blocks = 0;
static _Atomic uint64_t acked = 0;
static _Atomic int main_known = 0;
static pthread_t main_pthread;
static mach_port_t main_port = MACH_PORT_NULL;
static uintptr_t stack_low = 0, stack_high = 0;
static int log_fd = -1;
static char log_dir[900];
static long threshold_ms = 250;
static long stack_every_ms = 50;
static _Atomic int samples_started = 0;
static uint64_t started_ns = 0;   // the constructor: the run's start, for rel=

static uint64_t uptime_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static double wall_seconds(void) { return (double)clock_gettime_nsec_np(CLOCK_REALTIME) / 1e9; }
static double rel_seconds(void) { return (double)(uptime_ns() - started_ns) / 1e9; }

static void know_main(void) {
    main_pthread = pthread_self();
    main_port = pthread_mach_thread_np(main_pthread);
    stack_high = (uintptr_t)pthread_get_stackaddr_np(main_pthread);
    stack_low = stack_high - pthread_get_stacksize_np(main_pthread);
    atomic_store(&main_known, 1);
}

static void ack(void *context) {
    if (!atomic_load(&main_known)) know_main();
    atomic_store(&acked, (uint64_t)(uintptr_t)context);
}

static uintptr_t strip(uintptr_t address) {
#if defined(__arm64__)
    return address & 0x0000000FFFFFFFFFULL;   // pointer authentication bits, if any
#else
    return address;
#endif
}

// The main thread's return addresses, read while it is stopped. Nothing here allocates or takes
// a lock (the main thread may hold malloc's): the frames are only read, and symbolised later.
static int walk_main(uintptr_t *pcs, int max) {
    int count = 0;
#if defined(__arm64__)
    if (thread_suspend(main_port) != KERN_SUCCESS) return 0;
    arm_thread_state64_t state;
    mach_msg_type_number_t state_count = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(main_port, ARM_THREAD_STATE64, (thread_state_t)&state, &state_count) == KERN_SUCCESS) {
        uintptr_t pc = strip((uintptr_t)arm_thread_state64_get_pc(state));
        uintptr_t lr = strip((uintptr_t)arm_thread_state64_get_lr(state));
        uintptr_t fp = (uintptr_t)arm_thread_state64_get_fp(state);
        pcs[count++] = pc;
        int first = 1;
        while (count < max && fp >= stack_low && fp + 16 <= stack_high && (fp & 7) == 0) {
            uintptr_t next = ((uintptr_t *)fp)[0];
            uintptr_t ret = strip(((uintptr_t *)fp)[1]);
            if (first && ret != lr && lr != 0 && count < max) pcs[count++] = lr;   // a leaf without a frame
            first = 0;
            if (ret == 0) break;
            pcs[count++] = ret;
            next &= ~(1ULL << 60);   // a Swift async frame: its context is not on this stack, so the walk ends
            if (next <= fp) break;
            fp = next;
        }
    }
    thread_resume(main_port);
#endif
    return count;
}

static void *reap(void *pid) {
    int status;
    waitpid((pid_t)(intptr_t)pid, &status, 0);
    return NULL;
}

// The watchdog's children (`sample`) get none of this process's descriptors: only standard
// input, output and error, each opened on /dev/null for the child. Without
// POSIX_SPAWN_CLOEXEC_DEFAULT a child inherits every descriptor the tests have open, a script
// journal's flock'ed log among them, and holds its lock for as long as it runs
// (ScriptJournalTests failed under the watchdog).
static int spawn_quiet(char *const argv[], pid_t *child) {
    posix_spawnattr_t attr;
    int rc = posix_spawnattr_init(&attr);
    if (rc != 0) return rc;
    posix_spawn_file_actions_t actions;
    rc = posix_spawn_file_actions_init(&actions);
    if (rc != 0) { posix_spawnattr_destroy(&attr); return rc; }
    rc = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (rc == 0) rc = posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0);
    if (rc == 0) rc = posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0);
    if (rc == 0) rc = posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0);
    if (rc == 0) rc = posix_spawn(child, argv[0], &actions, &attr, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    return rc;
}

int flimmer_main_watchdog_spawn_for_test(const char *program, const char *argument) {
    char *argv[] = { (char *)program, (char *)argument, NULL };
    pid_t child;
    return spawn_quiet(argv, &child) == 0 ? (int)child : -1;
}

static void start_sample(uint64_t seq) {
    if (atomic_fetch_add(&samples_started, 1) >= 25) { dprintf(log_fd, "SAMPLE seq=%llu skipped (25 already this run)\n", seq); return; }
    char pid_text[24], file[1024];
    snprintf(pid_text, sizeof pid_text, "%d", getpid());
    snprintf(file, sizeof file, "%s/main-watchdog-%d-sample-%llu.txt", log_dir, getpid(), seq);
    char *argv[] = { "/usr/bin/sample", pid_text, "1", "-mayDie", "-file", file, NULL };
    pid_t child;
    int rc = spawn_quiet(argv, &child);
    if (rc != 0) { dprintf(log_fd, "SAMPLE seq=%llu could not start (%d)\n", seq, rc); return; }
    dprintf(log_fd, "SAMPLE seq=%llu pid=%d file=%s rel=%.3f\n", seq, child, file, rel_seconds());
    pthread_t waiter;
    if (pthread_create(&waiter, NULL, reap, (void *)(intptr_t)child) == 0) pthread_detach(waiter);
}

static void *watch(void *unused) {
    (void)unused;
    dispatch_queue_t main_queue = dispatch_get_main_queue();
    uint64_t seq = 0;
    for (;;) {
        seq++;
        uint64_t sent = uptime_ns();
        double sent_wall = wall_seconds();
        double sent_rel = rel_seconds();
        dispatch_async_f(main_queue, (void *)(uintptr_t)seq, ack);
        int stacks = 0, sampled = 0;
        while (atomic_load(&acked) < seq) {
            usleep(10000);
            uint64_t waited_ms = (uptime_ns() - sent) / 1000000;
            if (waited_ms >= (uint64_t)threshold_ms + (uint64_t)stack_every_ms * (uint64_t)stacks && stacks < 200 && atomic_load(&main_known)) {
                uintptr_t pcs[128];
                int count = walk_main(pcs, 128);
                stacks++;
                dprintf(log_fd, "STACK seq=%llu at=%llums frames=%d rel=%.3f\n", seq, waited_ms, count, rel_seconds());
                backtrace_symbols_fd((void **)pcs, count, log_fd);
            }
            if (waited_ms >= 1000 && !sampled) { sampled = 1; start_sample(seq); }
        }
        uint64_t length_ms = (uptime_ns() - sent) / 1000000;
        if (length_ms >= (uint64_t)threshold_ms) {
            atomic_fetch_add(&blocks, 1);
            dprintf(log_fd, "BLOCK seq=%llu start=%.3f ms=%llu stacks=%d rel=%.3f\n", seq, sent_wall, length_ms, stacks, sent_rel);
            dprintf(2, "[main-watchdog] block seq=%llu start=%.3f ms=%llu rel=%.3f\n", seq, sent_wall, length_ms, sent_rel);
        }
        usleep(50000);
    }
    return NULL;
}


// ---- The aux probes (kept in block stall fix): main, the whole process, GCD or the pool? ----
// A thread of its own ticks every 10 ms and logs
//   SELFLAG  a tick that came >= 150 ms late: this thread did not run (the process descheduled,
//            paging, or the machine starved);
//   GCD      a job on the default global queue that had not run after >= 250 ms;
//   POOL     a probe task on Swift's cooperative pool (PoolProbe.swift, priority high and medium)
//            that had not beaten for >= 250 ms;
// and starts one `sample` per stall of GCD or the pool at 1 s, as for main.
#define POOL_PROBES 2
static _Atomic uint64_t pool_beat[POOL_PROBES];
static _Atomic uint64_t gcd_acked = 0;
extern void flimmer_pool_probe_start(void) __attribute__((weak));

void flimmer_pool_beat(int which) {
    if (which >= 0 && which < POOL_PROBES) atomic_store(&pool_beat[which], uptime_ns());
}

static void gcd_ack(void *context) { atomic_store(&gcd_acked, (uint64_t)(uintptr_t)context); }

static void *aux_watch(void *unused) {
    (void)unused;
    while (!atomic_load(&main_known)) usleep(10000);
    int probe_started = 0;
    if (flimmer_pool_probe_start) { flimmer_pool_probe_start(); probe_started = 1; }
    dprintf(log_fd, "AUX on rel=%.3f pool-probe=%d\n", rel_seconds(), probe_started);
    dispatch_queue_t global = dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0);
    uint64_t gseq = 0, gsent = 0, last = uptime_ns();
    int gsampled = 0;
    uint64_t stall_since[POOL_PROBES] = {0};
    int stall_sampled[POOL_PROBES] = {0};
    for (;;) {
        usleep(10000);
        uint64_t now = uptime_ns();
        uint64_t tick_ms = (now - last) / 1000000;
        if (tick_ms >= 150) dprintf(log_fd, "SELFLAG rel=%.3f ms=%llu\n", (double)(last - started_ns) / 1e9, tick_ms);
        last = now;
        // GCD
        if (atomic_load(&gcd_acked) >= gseq) {
            if (gseq > 0) {
                uint64_t ms = (now - gsent) / 1000000;
                if (ms >= 250) dprintf(log_fd, "GCD rel=%.3f ms=%llu\n", (double)(gsent - started_ns) / 1e9, ms);
            }
            if (gseq == 0 || (now - gsent) / 1000000 >= 50) {
                gseq++; gsent = now; gsampled = 0;
                dispatch_async_f(global, (void *)(uintptr_t)gseq, gcd_ack);
            }
        } else if ((now - gsent) / 1000000 >= 1000 && !gsampled) {
            gsampled = 1; dprintf(log_fd, "GCDSTALL rel=%.3f\n", (double)(gsent - started_ns) / 1e9); start_sample(1000000 + gseq);
        }
        // The pool
        for (int i = 0; i < POOL_PROBES && probe_started; i++) {
            uint64_t beat = atomic_load(&pool_beat[i]);
            if (beat == 0) continue;
            uint64_t gap_ms = now > beat ? (now - beat) / 1000000 : 0;
            if (gap_ms >= 250 && !stall_since[i]) stall_since[i] = beat;
            if (stall_since[i] && gap_ms >= 1000 && !stall_sampled[i]) {
                stall_sampled[i] = 1;
                dprintf(log_fd, "POOLSTALL probe=%d rel=%.3f\n", i, (double)(stall_since[i] - started_ns) / 1e9);
                start_sample(2000000 + i * 100000 + (uint64_t)((stall_since[i] - started_ns) / 1000000));
            }
            if (stall_since[i] && beat > stall_since[i]) {
                dprintf(log_fd, "POOL probe=%d rel=%.3f ms=%llu\n", i, (double)(stall_since[i] - started_ns) / 1e9,
                        (beat - stall_since[i]) / 1000000);
                stall_since[i] = 0; stall_sampled[i] = 0;
            }
        }
    }
    return NULL;
}

__attribute__((constructor)) static void start_main_watchdog(void) {
    // The test host's warm-up first, on or off (TestHostWarmUp.c): before rel 0 and every test.
    flimmer_test_host_warm_up();
    const char *on = getenv("FLIMMER_MAIN_WATCHDOG");
    if (!on || strcmp(on, "1") != 0) return;
    started_ns = uptime_ns();
    const char *given = getenv("FLIMMER_MAIN_WATCHDOG_MS");
    if (given && atol(given) > 0) threshold_ms = atol(given);
    const char *every = getenv("FLIMMER_MAIN_WATCHDOG_STACK_MS");
    if (every && atol(every) >= 10) stack_every_ms = atol(every);
    const char *dir = getenv("FLIMMER_MAIN_WATCHDOG_DIR");
    if (!dir || !*dir) dir = getenv("TMPDIR");
    if (!dir || !*dir) dir = "/tmp";
    snprintf(log_dir, sizeof log_dir, "%s", dir);
    size_t length = strlen(log_dir);
    while (length > 1 && log_dir[length - 1] == '/') log_dir[--length] = 0;
    char file[1024];
    snprintf(file, sizeof file, "%s/main-watchdog-%d.log", log_dir, getpid());
    log_fd = open(file, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
    if (log_fd < 0) { dprintf(2, "[main-watchdog] cannot write %s; not started\n", file); return; }
    if (pthread_main_np()) know_main();
    dprintf(log_fd, "START pid=%d threshold=%ldms stacks-every=%ldms at=%.3f\n", getpid(), threshold_ms, stack_every_ms, wall_seconds());
    pthread_t aux;
    if (pthread_create(&aux, NULL, aux_watch, NULL) == 0) pthread_detach(aux);
    pthread_t thread;
    if (pthread_create(&thread, NULL, watch, NULL) != 0) { dprintf(2, "[main-watchdog] no thread; not started\n"); return; }
    pthread_detach(thread);
    atomic_store(&enabled, 1);
    dprintf(2, "[main-watchdog] on, pid %d, log %s\n", getpid(), file);
}

int flimmer_main_watchdog_enabled(void) { return atomic_load(&enabled); }
long flimmer_main_watchdog_blocks(void) { return atomic_load(&blocks); }
