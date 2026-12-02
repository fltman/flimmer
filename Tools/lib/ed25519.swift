// Ed25519 for the release rehearsal (Tools/release.sh --rehearsal), with CryptoKit and nothing
// else. It never touches the keychain and never prints a private key.
//
//   swift Tools/lib/ed25519.swift generate <key file>
//       makes a THROWAWAY key: writes its 32-byte seed, base64 on one line (the format
//       `sign_update --ed-key-file` reads), to <key file> with mode 600, refuses to overwrite a
//       file, and prints only the public key (base64)
//   swift Tools/lib/ed25519.swift public <key file>
//       prints the public key (base64, what goes in SUPublicEDKey) of the key in <key file>
//   swift Tools/lib/ed25519.swift verify <public key> <signature> <file>
//       exits 0 when <signature> (base64, as sign_update prints it) is valid for <file>
//
// The key file holds a 32-byte seed only. Sparkle's older 96-byte form (an expanded private key
// and the public key) is refused rather than half read: make a throwaway key with `generate`.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("ed25519: " + message + "\n").utf8))
    exit(1)
}

func readSeed(_ file: String) -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { fail("cannot read the key file \(file)") }
    guard let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        fail("the key file is not base64 (sign_update's --ed-key-file format: a 32-byte Ed25519 seed, base64)")
    }
    guard raw.count == 32 else {
        fail("the key file holds \(raw.count) bytes, not a 32-byte Ed25519 seed (sign_update's --ed-key-file format)")
    }
    guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("the key file is not an Ed25519 key") }
    return key
}

let arguments = CommandLine.arguments
switch (arguments.count > 1 ? arguments[1] : "", arguments.count) {
case ("generate", 3):
    let file = arguments[2]
    guard !FileManager.default.fileExists(atPath: file) else { fail("refusing to overwrite \(file)") }
    let key = Curve25519.Signing.PrivateKey()
    let seed = Data((key.rawRepresentation.base64EncodedString() + "\n").utf8)
    guard FileManager.default.createFile(atPath: file, contents: seed, attributes: [.posixPermissions: 0o600]) else {
        fail("cannot write \(file)")
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case ("public", 3):
    print(readSeed(arguments[2]).publicKey.rawRepresentation.base64EncodedString())
case ("verify", 5):
    guard let raw = Data(base64Encoded: arguments[2]), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
        fail("not an Ed25519 public key: \(arguments[2])")
    }
    guard let signature = Data(base64Encoded: arguments[3]) else { fail("the signature is not base64") }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: arguments[4]), options: .mappedIfSafe) else {
        fail("cannot read \(arguments[4])")
    }
    guard key.isValidSignature(signature, for: data) else { fail("the signature is NOT valid for \(arguments[4]) with that public key") }
    print("valid")
default:
    fail("usage: ed25519.swift generate <key file> | public <key file> | verify <public key> <signature> <file>")
}
