import SwiftUI
import Sparkle
import SparkKit

/// Automatic updates through Sparkle (`SPUStandardUpdaterController`), feed in Info.plist's
/// `SUFeedURL`. The controller is only created, and so the updater only started, when
/// `UpdatePolicy` allows it: never while `SUPublicEDKey` is the placeholder, never in UI-test
/// launches and never under unit tests. Then nothing is checked, downloaded or scheduled, and
/// the menu item and settings toggle are disabled with the reason as tooltip.
@MainActor @Observable
final class AppUpdater {
    static let shared = AppUpdater()

    let decision: UpdatePolicy.Decision
    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    /// Sparkle is ready for a user-started check (false while one is already running).
    private(set) var canCheck = false
    /// Inställningar > Allmänt; Sparkle stores it in the user defaults (`SUEnableAutomaticChecks`).
    var automaticallyChecks: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }

    var isEnabled: Bool { controller != nil }

    private init() {
        decision = UpdatePolicy.current
        guard decision.isEnabled else {
            controller = nil
            automaticallyChecks = false
            return
        }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        // SPUUpdater is main-actor bound and changes canCheckForUpdates on the main thread; a
        // change from another thread reaches the main actor through the hop instead of trapping
        // (key-value observing calls on the thread that changed the value). Read there.
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
            MainActorHop.run { [weak self] in
                guard let self else { return }
                self.canCheck = self.controller?.updater.canCheckForUpdates ?? false
            }
        }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

/// Flimmer > Sök efter uppdateringar…, under Om Flimmer.
struct CheckForUpdatesCommand: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
    }
}

private struct CheckForUpdatesButton: View {
    private let updater = AppUpdater.shared

    var body: some View {
        Button(L("updates.check"), systemImage: "arrow.down.circle") { updater.checkForUpdates() }
            .disabled(!updater.isEnabled || !updater.canCheck)
            .help(updater.decision.disabledHelp ?? "")
    }
}

/// Inställningar > Allmänt > Uppdateringar.
struct AutomaticUpdatesSection: View {
    @Bindable private var updater = AppUpdater.shared

    var body: some View {
        Section {
            Toggle(L("updates.automatic"), isOn: $updater.automaticallyChecks)
                .disabled(!updater.isEnabled)
                .help(updater.decision.disabledHelp ?? "")
                .accessibilityIdentifier("settings.automaticUpdates")
        } header: {
            Text(L("updates.title"))
        } footer: {
            Text(updater.decision.disabledHelp.map { L("updates.disabled.sentence", $0) }
                 ?? L("updates.footer"))
        }
    }
}
