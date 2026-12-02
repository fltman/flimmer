import Foundation
import MainWatchdog

/// The main watchdog's pool probe (kept in block stall fix): two tasks on Swift's
/// cooperative pool, at priority high and medium, that beat every 20 ms. The watchdog's aux
/// thread (MainWatchdog.c) calls this once when FLIMMER_MAIN_WATCHDOG=1 and logs every stretch a
/// probe did not beat (POOL lines): a pool whose threads are all blocked, or whose queue is
/// thousands of jobs long, shows here. Without the watchdog nothing calls it.
@_cdecl("flimmer_pool_probe_start")
public func flimmerPoolProbeStart() {
    for (which, priority) in [(Int32(0), TaskPriority.high), (Int32(1), TaskPriority.medium)] {
        Task.detached(priority: priority) {
            while true {
                flimmer_pool_beat(which)
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }
}
