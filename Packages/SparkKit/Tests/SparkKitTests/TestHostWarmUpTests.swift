import MainWatchdog
import Testing

/// The test host's warm-up (Tests/MainWatchdog/TestHostWarmUp.c, block stallwidth): AppKit's
/// one-time text-input setup, which loads WritingToolsUI and held the main thread 1055 ms among
/// the main-actor tests in the after-measurement, is done when the bundle is loaded, before the
/// first test, not by the first test that changes a first responder.
@Suite struct TestHostWarmUpTests {
    @Test func appKitsTextInputIsSetUpBeforeTheFirstTest() {
        #expect(flimmer_test_host_warmed_up() == 1, "WritingToolsUI was not loaded by the bundle's constructor: the first first-responder change in a test will load it on the main thread")
    }
}
