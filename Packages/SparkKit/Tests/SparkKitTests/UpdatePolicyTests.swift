import Foundation
import Testing
@testable import SparkKit

@Suite struct UpdatePolicyTests {
    /// Base64 of 32 bytes: shaped like a key from Sparkle's generate_keys, but not a real key.
    private let wellFormedKey = Data(repeating: 7, count: 32).base64EncodedString()
    private let appArguments = ["/Applications/Flimmer.app/Contents/MacOS/Flimmer"]

    @Test func aReleaseBuildWithARealKeyUpdates() {
        let decision = UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:])
        #expect(decision == .enabled)
        #expect(decision.isEnabled)
        #expect(decision.disabledHelp == nil)
    }

    @Test func thePlaceholderKeyKeepsUpdatesOff() {
        let decision = UpdatePolicy.decide(publicKey: UpdatePolicy.placeholderPublicKey, arguments: appArguments, environment: [:])
        #expect(decision == .disabled(.noPublicKey))
        #expect(!decision.isEnabled)
        #expect(decision.disabledHelp == L("updates.disabled.noKey"))
    }

    @Test func theProjectShipsFlimmersRealKey() throws {
        // Since 0.9.0 project.yml carries the public half of Flimmer's own Sparkle key (keychain
        // account "flimmer"), never the placeholder and never Glimmer's.
        let project = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../project.yml").standardized
        let text = try String(contentsOf: project, encoding: .utf8)
        #expect(!text.contains("SUPublicEDKey: \(UpdatePolicy.placeholderPublicKey)"))
        #expect(text.contains("SUPublicEDKey: pCvWuUgRbWqT/CLWNO6+MhSDU7cYDGsliUuHpEoquOA="))
        #expect(!UpdatePolicy.isPlaceholder("pCvWuUgRbWqT/CLWNO6+MhSDU7cYDGsliUuHpEoquOA="))
    }

    @Test func missingBlankOrMalformedKeysCountAsNoKey() {
        for key: String? in [nil, "", "   ", "$(SPARKLE_PUBLIC_KEY)", "not base64!",
                             Data(repeating: 1, count: 31).base64EncodedString(),
                             Data(repeating: 1, count: 64).base64EncodedString()] {
            #expect(UpdatePolicy.isPlaceholder(key), "\(String(describing: key))")
            #expect(UpdatePolicy.decide(publicKey: key, arguments: appArguments, environment: [:]) == .disabled(.noPublicKey))
        }
        #expect(!UpdatePolicy.isPlaceholder(wellFormedKey))
        #expect(!UpdatePolicy.isPlaceholder(" \(wellFormedKey)\n"))
    }

    @Test func uiTestLaunchesNeverUpdate() {
        let arguments = appArguments + ["-uiTestServer", "http://localhost:3001"]
        let decision = UpdatePolicy.decide(publicKey: wellFormedKey, arguments: arguments, environment: [:])
        #expect(decision == .disabled(.uiTestLaunch))
        #expect(decision.disabledHelp == L("updates.disabled.tests"))
    }

    @Test func unitTestProcessesNeverUpdate() {
        for key in UpdatePolicy.testEnvironmentKeys {
            #expect(UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [key: "1"])
                    == .disabled(.unitTests), "\(key)")
        }
        #expect(UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:],
                                    testFrameworkLoaded: true) == .disabled(.unitTests))
    }

    @Test func thisTestProcessIsDisabled() {
        // `swift test` itself: never enabled, whatever the reason.
        #expect(!UpdatePolicy.current.isEnabled)
    }

    /// Series rule: a build that is not the released one never asks the appcast, whatever key it has.
    @Test func aDebugBuildNeverUpdatesWhateverTheKey() {
        // The real key in place, an ordinary launch, nothing of a test in the environment.
        for id in ["com.brattoo.flimmer.debug", "com.brattoo.glimmer.debug", "anything.debug"] {
            #expect(UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:], bundleIdentifier: id)
                    == .disabled(.debugBuild), "\(id)")
        }
        // Compiled as Debug, also under the release id (a Debug build someone renamed).
        #expect(UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:],
                                    bundleIdentifier: AppIdentity.releaseBundleIdentifier, debugBuild: true) == .disabled(.debugBuild))
        #expect(UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:], debugBuild: true) == .disabled(.debugBuild))
        #expect(UpdatePolicy.Decision.disabled(.debugBuild).disabledHelp == L("updates.disabled.debug"))
    }

    @Test func aGuestCopyNeverUpdatesWhateverTheKey() {
        for debugBuild in [true, false] {
            let decision = UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:],
                                               bundleIdentifier: AppIdentity.guestBundleIdentifier, debugBuild: debugBuild)
            #expect(decision == .disabled(.guestCopy))
            #expect(!decision.isEnabled)
        }
        #expect(UpdatePolicy.Decision.disabled(.guestCopy).disabledHelp == L("updates.disabled.guest"))
    }

    @Test func debugAndGuestAreDecidedBeforeTheKey() {
        // With the placeholder too: the answer is about the build, so it does not change the day the key does.
        #expect(UpdatePolicy.decide(publicKey: UpdatePolicy.placeholderPublicKey, arguments: appArguments, environment: [:],
                                    bundleIdentifier: "com.brattoo.flimmer.debug") == .disabled(.debugBuild))
        #expect(UpdatePolicy.decide(publicKey: nil, arguments: appArguments + ["-uiTestServer", "x"], environment: [:],
                                    bundleIdentifier: AppIdentity.guestBundleIdentifier) == .disabled(.guestCopy))
    }

    @Test func onlyTheReleasedBuildUpdates() {
        #expect(UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:],
                                    bundleIdentifier: AppIdentity.releaseBundleIdentifier, debugBuild: false) == .enabled)
        // `.guest` alone is no flavour: there is no guest of a release build, and it is not Flimmer's guest id.
        #expect(UpdatePolicy.decide(publicKey: wellFormedKey, arguments: appArguments, environment: [:],
                                    bundleIdentifier: "com.brattoo.flimmer.guest") == .enabled)
    }

    @Test func theProcessFeedsItsOwnIdAndBuildKind() throws {
        // `current` must pass both, or the rule above is never reached in the app.
        let source = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/SparkKit/Support/UpdatePolicy.swift").standardized, encoding: .utf8)
        #expect(source.contains("bundleIdentifier: Bundle.main.bundleIdentifier, debugBuild: compiledAsDebug"))
    }

    @Test func theKeyIsCheckedFirst() {
        // Before the first release the tooltip is about the release, also in a test launch.
        let decision = UpdatePolicy.decide(publicKey: UpdatePolicy.placeholderPublicKey,
                                           arguments: appArguments + ["-uiTestServer", "x"],
                                           environment: ["XCTestConfigurationFilePath": "/x"])
        #expect(decision == .disabled(.noPublicKey))
    }
}
