import Foundation
import Testing
@testable import SparkKit

// A TRIAL COPY THAT NEVER TOUCHES THE KEYCHAIN (Sources/SparkKit/Support/Keychain.swift): the
// rule, that a memory-only store keeps what it is given and gives it back, and that no code
// outside `Keychain` calls the Security framework's item functions, so the one switch covers
// every secret the app keeps.
@Suite struct KeychainSwitchTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func onOnlyInADebugBuildAndOnlyWhenTheLaunchArgumentSaysYes() {
        for yes in ["YES", "yes", "true", "1"] as [Any] + [true, NSNumber(value: 1)] {
            #expect(KeychainSwitch.memoryOnly(value: yes, debugBuild: true), "\(yes)")
            #expect(!KeychainSwitch.memoryOnly(value: yes, debugBuild: false), "a Release build ignores it")
        }
        for no in ["NO", "no", "false", "0", "", "maybe"] as [Any] + [false, NSNumber(value: 0)] {
            #expect(!KeychainSwitch.memoryOnly(value: no, debugBuild: true), "\(no)")
        }
        #expect(!KeychainSwitch.memoryOnly(value: nil, debugBuild: true))
        // The tests themselves run without the argument: the real keychain rule is what they get.
        #expect(!KeychainSwitch.memoryOnly)
        #if DEBUG
        #expect(KeychainSwitch.argument == "ai.noKeychain")
        #endif
    }

    @Test func aMemoryOnlyStoreKeepsSecretsInMemoryPerServiceAndAccount() throws {
        let service = "test.flimmer.memory.\(UUID().uuidString)"
        let store = Keychain(service: service, memoryOnly: true)
        #expect(store.get("tokens@server") == nil)
        try store.set("first", for: "tokens@server")
        try store.set("second", for: "tokens@server")
        try store.set("key", for: "openrouter")
        #expect(store.get("tokens@server") == "second" && store.get("openrouter") == "key")
        // Another service (another copy of the app) sees nothing of it.
        #expect(Keychain(service: service + ".guest", memoryOnly: true).get("tokens@server") == nil)
        store.remove("tokens@server")
        #expect(store.get("tokens@server") == nil && store.get("openrouter") == "key")
        store.remove("openrouter")
        // The same store as every user of the app has: the sign-in's tokens and the provider keys.
        let tokens = KeychainTokenStore(keychain: store, account: "tokens@test")
        tokens.save(AuthTokens(accessToken: "a", refreshToken: "r"))
        #expect(tokens.load()?.accessToken == "a")
        tokens.save(nil)
        #expect(tokens.load() == nil)
    }

    @Test func everyOperationAsksTheSwitchBeforeItTouchesTheKeychain() throws {
        let source = try String(contentsOf: Self.root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Support/Keychain.swift"), encoding: .utf8)
        let body = try #require(source.range(of: "public struct Keychain: Sendable {")).upperBound
        let keychain = String(source[body...])
        // Each of set, get and remove: the memory branch comes before any call into Security.
        for operation in ["public func set(", "public func get(", "public func remove("] {
            let start = try #require(keychain.range(of: operation), "\(operation)").lowerBound
            let rest = keychain[start...]
            let memory = try #require(rest.range(of: "if memoryOnly {"), "\(operation) does not ask the switch").lowerBound
            let security = try #require(rest.range(of: "SecItem"), "\(operation)").lowerBound
            #expect(memory < security, "\(operation) touches the keychain before it asks the switch")
        }
        // The switch's name exists only in a Debug build, and is read from the argument domain only.
        let argument = try #require(source.range(of: "public static let argument = \"ai.noKeychain\"")).lowerBound
        let before = source[..<argument]
        #expect(before.components(separatedBy: "#if DEBUG").count - 1 > before.components(separatedBy: "#endif").count - 1, "the argument's name is outside #if DEBUG")
        #expect(source.contains("volatileDomain(forName: UserDefaults.argumentDomain)[argument]"))
        #expect(!source.contains("UserDefaults.standard.bool(forKey: argument)") && !source.contains("UserDefaults.standard.string(forKey: argument)"))
    }

    @Test func noCodeOutsideTheOnePlaceCallsTheKeychain() throws {
        // Every Swift source of the app and of SparkKit: a `SecItem…(` call, a `kSecClass`, or
        // another keychain API anywhere but in Keychain.swift would be a secret that the switch
        // does not cover.
        let forbidden = ["SecItemAdd", "SecItemCopyMatching", "SecItemUpdate", "SecItemDelete", "kSecClass", "SecKeychain", "URLCredentialStorage", "SecAccessControl"]
        var found: [String] = []
        var files = 0
        for folder in ["App/Sources", "Packages/SparkKit/Sources"] {
            for file in SourceCorpus.urls(under: folder) {
                files += 1
                guard file.lastPathComponent != "Keychain.swift" else { continue }
                let text = try SourceCorpus.text(at: file)
                for (index, line) in text.components(separatedBy: "\n").enumerated() {
                    let code = line.trimmingCharacters(in: .whitespaces)
                    guard !code.hasPrefix("//") else { continue }
                    for name in forbidden where code.contains(name) { found.append("\(file.lastPathComponent):\(index + 1): \(name)") }
                }
            }
        }
        #expect(files > 200, "the sources were not found (\(files) files)")
        #expect(found == [], "the keychain is touched outside Keychain.swift")
        // The rule finds what it looks for.
        #expect(forbidden.contains { "let status = SecItemCopyMatching(query as CFDictionary, nil)".contains($0) })
    }
}
