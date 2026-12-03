import Foundation
import CryptoKit

struct UpdateIssue: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct ReleaseVersion: Comparable {
    let parts: [Int]
    init(_ text: String) throws {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        let parts = fields.compactMap { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ $0 >= 0 }), parts.map(String.init).joined(separator: ".") == text else {
            throw UpdateIssue("Invalid release version")
        }
        self.parts = parts
    }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

struct GitHubRelease: Decodable {
    struct Asset: Decodable { let name: String; let size: Int; let digest: String? }
    let tag_name: String
    let draft: Bool, prerelease: Bool
    let assets: [Asset]

    func newer(than installed: String) throws -> String? {
        guard !draft, !prerelease else { return nil }
        guard tag_name.first == "v" else { throw UpdateIssue("Unrecognized release tag") }
        let version = String(tag_name.dropFirst())
        return try ReleaseVersion(version) > ReleaseVersion(installed) ? version : nil
    }

    func asset(_ name: String, limit: Int) throws -> Asset {
        guard let asset = assets.first(where: { $0.name == name }), (1...limit).contains(asset.size) else {
            throw UpdateIssue("This release is missing a signed update download")
        }
        return asset
    }
}

enum SignedUpdate {
    static let limit = 128 * 1024 * 1024

    static func verify(_ archive: URL, signature: URL, publicKey: URL, expected: GitHubRelease.Asset? = nil) throws {
        let size = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...limit).contains(size), expected == nil || expected?.size == size,
              let key = Data(base64Encoded: try String(contentsOf: publicKey, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)),
              let sig = Data(base64Encoded: try String(contentsOf: signature, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw UpdateIssue("Invalid update download")
        }
        let bytes = try Data(contentsOf: archive, options: .mappedIfSafe)
        if let hash = expected?.digest {
            let actual = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard hash == "sha256:" + actual else { throw UpdateIssue("Download checksum failed") }
        }
        guard try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(sig, for: bytes) else {
            throw UpdateIssue("Update signature failed")
        }
    }
}
