// Maintainer tool. The app contains only the public verification key.
import CryptoKit
import Foundation
import Security

struct SigningIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func signingKey(create: Bool) throws -> Curve25519.Signing.PrivateKey {
    if let path = ProcessInfo.processInfo.environment["NOTCH_UPDATE_SIGNING_KEY_FILE"] {
        let url = URL(fileURLWithPath: path)
        if create, !FileManager.default.fileExists(atPath: path) {
            let key = Curve25519.Signing.PrivateKey()
            guard FileManager.default.createFile(atPath: path, contents: key.rawRepresentation, attributes: [.posixPermissions: 0o600])
            else { throw SigningIssue("Could not save the signing key") }
            return key
        }
        return try .init(rawRepresentation: Data(contentsOf: url))
    }
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.notch.update-signing", kSecAttrAccount as String: "release"]
    var result: CFTypeRef?
    let read = query.merging([kSecReturnData as String: true]) { _, new in new }
    let status = SecItemCopyMatching(read as CFDictionary, &result)
    if status == errSecSuccess, let result = result as? Data { return try .init(rawRepresentation: result) }
    guard create, status == errSecItemNotFound else { throw SigningIssue("Release key unavailable in Keychain (\(status))") }
    let key = Curve25519.Signing.PrivateKey()
    let item = query.merging([kSecValueData as String: key.rawRepresentation,
                              kSecAttrLabel as String: "Notch release signing key"]) { _, new in new }
    guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw SigningIssue("Could not save the release key in Keychain") }
    return key
}

do {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.count == 2 && args[0] == "init" || args.count == 3 && args[0] == "sign" else {
        throw SigningIssue("Usage: sign-update.swift init PUBLIC_KEY | sign PUBLIC_KEY ARCHIVE")
    }
    let publicFile = URL(fileURLWithPath: args[1]), initialize = args[0] == "init"
    let exists = FileManager.default.fileExists(atPath: publicFile.path)
    let key = try signingKey(create: initialize && !exists)
    let encoded = key.publicKey.rawRepresentation.base64EncodedString() + "\n"
    if initialize && !exists {
        try encoded.write(to: publicFile, atomically: true, encoding: .utf8)
    } else {
        guard try String(contentsOf: publicFile, encoding: .utf8) == encoded else { throw SigningIssue("Signing key does not match the public key in Notch") }
    }
    if !initialize {
        let archive = URL(fileURLWithPath: args[2])
        let signature = try key.signature(for: Data(contentsOf: archive, options: .mappedIfSafe))
        try (signature.base64EncodedString() + "\n").write(to: archive.appendingPathExtension("sig"), atomically: true, encoding: .utf8)
    }
} catch {
    FileHandle.standardError.write(Data(("Update signing failed: " + error.localizedDescription + "\n").utf8))
    exit(1)
}
