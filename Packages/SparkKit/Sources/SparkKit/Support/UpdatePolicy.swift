import Foundation

/// Whether Flimmer's automatic updates (Sparkle) may run in this process.
///
/// The updater is only created and started when this says `.enabled`. It never runs:
/// - in a DEBUG build, or under a debug or guest bundle id (`com.brattoo.flimmer.debug`,
///   `com.brattoo.flimmer.debug.guest`), WHATEVER KEY IS THERE: a build that is not the released
///   one never asks the appcast, never downloads and never installs an update over itself. This
///   is checked first, so it still holds the day the real key is put in `project.yml`
///   (a series rule: the same in Glimmer and Jämmer);
/// - while `SUPublicEDKey` in Info.plist is still the placeholder (every build before the first
///   real release, see docs/RELEASE.md): there is no key to verify updates with;
/// - in UI-test launches (`-uiTestServer`), so a test run never checks for, downloads or
///   installs an update;
/// - under unit tests (XCTest or Swift Testing), for the same reason.
public enum UpdatePolicy {
    /// What `project.yml` puts in `SUPublicEDKey` until the owner creates Flimmer's Sparkle key.
    /// Tools/release.sh refuses a real release while it is still there.
    public static let placeholderPublicKey = "FLIMMER_SPARKLE_PUBLIC_KEY_NOT_SET"
    /// The launch argument of the DEBUG-only UI-test login (`UITestLaunch`).
    public static let uiTestArgument = "-uiTestServer"
    /// Environment variables that XCTest and Swift Testing set in the process they run in.
    public static let testEnvironmentKeys = ["XCTestConfigurationFilePath", "XCTestBundlePath",
                                             "XCTestSessionIdentifier", "SWIFT_TESTING_ENABLED"]

    public enum Reason: Sendable, Equatable {
        /// `SUPublicEDKey` is missing, empty, unexpanded or still the placeholder.
        case noPublicKey
        /// A Debug build (compiled as one, or under the debug bundle id).
        case debugBuild
        /// The guest copy of the Debug build (`com.brattoo.flimmer.debug.guest`).
        case guestCopy
        case uiTestLaunch
        case unitTests
    }

    public enum Decision: Sendable, Equatable {
        case enabled
        case disabled(Reason)

        public var isEnabled: Bool { self == .enabled }

        /// Tooltip for the disabled "Sök efter uppdateringar…" item and settings toggle.
        public var disabledHelp: String? {
            switch self {
            case .enabled: nil
            case .disabled(.noPublicKey): L("updates.disabled.noKey")
            case .disabled(.debugBuild): L("updates.disabled.debug")
            case .disabled(.guestCopy): L("updates.disabled.guest")
            case .disabled(.uiTestLaunch), .disabled(.unitTests): L("updates.disabled.tests")
            }
        }
    }

    /// True when `key` can't be a real EdDSA public key: nil, blank, the placeholder, a build
    /// setting reference that was never expanded (`$(SPARKLE_PUBLIC_KEY)`), or anything else that
    /// isn't what Sparkle's `generate_keys` prints (base64 of a 32-byte Ed25519 public key).
    public static func isPlaceholder(_ key: String?) -> Bool {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
              key != placeholderPublicKey,
              let raw = Data(base64Encoded: key), raw.count == 32
        else { return true }
        return false
    }

    /// The decision for given inputs; `current` feeds it this process's values.
    /// `testFrameworkLoaded`: XCTest's classes are in the process (a hosted unit-test bundle).
    /// `bundleIdentifier`: the running program's own id. `debugBuild`: the program was compiled
    /// as a Debug build. Either makes it a build that never updates, before the key is even
    /// looked at: a guest copy is said to be one, anything else of the debug flavour a Debug build.
    public static func decide(publicKey: String?, arguments: [String], environment: [String: String],
                              testFrameworkLoaded: Bool = false,
                              bundleIdentifier: String? = nil, debugBuild: Bool = false) -> Decision {
        if AppIdentity.isGuest(bundleIdentifier: bundleIdentifier) { return .disabled(.guestCopy) }
        if debugBuild || AppFlavor(bundleIdentifier: bundleIdentifier) == .debug { return .disabled(.debugBuild) }
        if isPlaceholder(publicKey) { return .disabled(.noPublicKey) }
        if arguments.contains(uiTestArgument) { return .disabled(.uiTestLaunch) }
        if testFrameworkLoaded || testEnvironmentKeys.contains(where: { environment[$0] != nil }) {
            return .disabled(.unitTests)
        }
        return .enabled
    }

    /// Whether this copy of SparkKit was compiled as a Debug build (the app and the package are
    /// built with the same configuration).
    public static var compiledAsDebug: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// The decision for this process, from the main bundle's Info.plist and its own bundle id.
    public static var current: Decision {
        let process = ProcessInfo.processInfo
        return decide(publicKey: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                      arguments: process.arguments, environment: process.environment,
                      testFrameworkLoaded: NSClassFromString("XCTestCase") != nil,
                      bundleIdentifier: Bundle.main.bundleIdentifier, debugBuild: compiledAsDebug)
    }
}
