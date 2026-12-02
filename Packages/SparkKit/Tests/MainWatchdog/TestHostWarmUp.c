// The test host's warm-up: AppKit's text input is set up once, when the test
// bundle is loaded, so that its one-time load does not fall on the main actor among the tests.
//
// The first time a first responder changes in a process, AppKit runs +[NSTextInputContext
// initialize], which loads the WritingToolsUI framework (dyld). In the after-measurement on main
// 4bb847d that was the longest unintended main block: 1055 ms at rel 4.05 s, about 550 ms of it
// dyld, with the main-actor tests waiting behind it. A message to the class runs the same
// +initialize; here it costs ~100 ms at the bundle's load (~10 ms once the framework is in the
// cache), before the first test and before the watchdog starts.
//
// Called first thing by the bundle's one constructor (MainWatchdog.c, whether or not the watchdog
// is on): a constructor of its own would run before or after that one by link order, which
// Darwin does not let a priority change. Only on the main thread, where AppKit expects it and
// where the bundle is loaded, and only when AppKit is in the process. With FLIMMER_MAIN_WATCHDOG=1
// its time goes to standard error, "[test-warm-up] …", for the measurement.
#include "MainWatchdog.h"

#include <mach-o/dyld.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int warmed_up = 0;   // written once, in the constructor, before any test runs

static int writing_tools_loaded(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "/WritingToolsUI.framework/")) return 1;
    }
    return 0;
}

void flimmer_test_host_warm_up(void) {
    static int done = 0;
    if (done || !pthread_main_np()) return;
    done = 1;
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    Class context = objc_getClass("NSTextInputContext");
    if (context) ((Class (*)(Class, SEL))objc_msgSend)(context, sel_registerName("class"));
    warmed_up = writing_tools_loaded();
    const char *on = getenv("FLIMMER_MAIN_WATCHDOG");
    if (on && strcmp(on, "1") == 0)
        fprintf(stderr, "[test-warm-up] NSTextInputContext initialize: %.0f ms, WritingToolsUI loaded: %s\n",
                (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6, warmed_up ? "yes" : "no");
}

int flimmer_test_host_warmed_up(void) { return warmed_up; }
