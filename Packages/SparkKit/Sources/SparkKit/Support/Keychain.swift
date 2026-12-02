import Foundation
import Security
import os

private let log = Logger(subsystem: "com.brattoo.flimmer", category: "keychain")

/// A TRIAL COPY THAT NEVER TOUCHES THE KEYCHAIN (a launch switch, Debug builds only).
///
/// A test copy signed otherwise than the copy that saved a secret makes macOS ask for the
/// keychain's password, and the window never comes up. With the switch every secret the app
/// keeps (the sign-in's tokens, the provider keys of local mode, a custom model's key, whatever
/// else goes through `Keychain`) is held in memory for that run, and the keychain is NEVER
/// touched: not read, not written and not deleted from. A Release build has no such switch:
/// the switch's name is not in it (Tools/lib/release-guard.zsh refuses a release that has it).
///
/// ONE place: `Keychain` is the only code that calls the Security framework's item functions
/// (`KeychainSwitchTests` reads the sources and fails on such a call anywhere else), and every
/// one of its three operations asks `KeychainSwitch.memoryOnly` first.
public enum KeychainSwitch {
    /// The rule, pure: memory only in a Debug build, and only when the launch argument says yes.
    /// `value` is the argument's value from the process's ARGUMENT DOMAIN: a value stored in the
    /// app's settings under the same name does not count, so a trial run cannot leave a copy
    /// that forgets every sign-in.
    public static func memoryOnly(value: Any?, debugBuild: Bool) -> Bool {
        guard debugBuild, let value else { return false }
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String { return ["yes", "true", "1"].contains(text.lowercased()) }
        return false
    }

    #if DEBUG
    /// The launch argument's name (given as two words: the name with a dash in front, then YES).
    public static let argument = "ai.noKeychain"
    #endif

    /// Whether this run of the app keeps its secrets in memory and leaves the keychain alone.
    public static let memoryOnly: Bool = {
        #if DEBUG
        let value = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[argument]
        let on = memoryOnly(value: value, debugBuild: true)
        if on { log.notice("the keychain is not used in this run: secrets are kept in memory") }
        return on
        #else
        return false
        #endif
    }()
}

/// Where secrets are kept in a run that does not use the keychain: in memory, gone at quit.
final class MemorySecrets: @unchecked Sendable {
    static let shared = MemorySecrets()
    private let lock = NSLock()
    private var values: [String: String] = [:]
    private func key(_ service: String, _ account: String) -> String { "\(service)\u{1F}\(account)" }
    func set(_ value: String, service: String, account: String) { lock.withLock { values[key(service, account)] = value } }
    func get(service: String, account: String) -> String? { lock.withLock { values[key(service, account)] } }
    func remove(service: String, account: String) { lock.withLock { values[key(service, account)] = nil } }
}

/// Minimal generic-password Keychain wrapper for auth tokens and provider keys. THE one place
/// that touches the keychain; in a run with `KeychainSwitch.memoryOnly` it touches nothing and
/// keeps the values in memory (`memoryOnly` can be given for a test).
public struct Keychain: Sendable {
    public let service: String
    let memoryOnly: Bool

    /// `service`: by default the build's own (`com.brattoo.flimmer`, or `com.brattoo.flimmer.debug`
    /// in a debug build, which so never sees the release build's sign-ins).
    public init(service: String = AppIdentity.keychainService()) {
        self.init(service: service, memoryOnly: KeychainSwitch.memoryOnly)
    }

    init(service: String, memoryOnly: Bool) {
        self.service = service
        self.memoryOnly = memoryOnly
    }

    public func set(_ value: String, for account: String) throws {
        if memoryOnly { MemorySecrets.shared.set(value, service: service, account: account); return }
        let data = Data(value.utf8)
        let query = baseQuery(account)
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            let attrs = [kSecValueData as String: data]
            try check(SecItemUpdate(query as CFDictionary, attrs as CFDictionary))
        } else {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            try check(SecItemAdd(add as CFDictionary, nil))
        }
    }

    public func get(_ account: String) -> String? {
        if memoryOnly { return MemorySecrets.shared.get(service: service, account: account) }
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess, let data = out as? Data else {
            if status != errSecItemNotFound { log.error("read \(account, privacy: .public) failed: \(status)") }
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func remove(_ account: String) {
        if memoryOnly { MemorySecrets.shared.remove(service: service, account: account); return }
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
