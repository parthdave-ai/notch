import Foundation
import CryptoKit

private final class FixtureHTTP: URLProtocol {
    static var files = [String: Data]()
    static var requests = [String]()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        Self.requests.append(url.absoluteString)
        let bytes = Self.files[url.absoluteString]
        let reply = HTTPURLResponse(url: url, statusCode: bytes == nil ? 404 : 200, httpVersion: "HTTP/1.1",
                                    headerFields: ["Content-Length": String(bytes?.count ?? 0)])!
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        if let bytes { client?.urlProtocol(self, didLoad: bytes) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main enum UpdateChecks {
    static func assertThat(_ condition: Bool, _ name: String) throws {
        guard condition else { throw UpdateIssue(name) }
        print("PASS " + name)
    }
    static func rejected(_ name: String, _ operation: () async throws -> Void) async throws {
        do { try await operation() } catch { print("PASS " + name); return }
        throw UpdateIssue(name)
    }

    static func run() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), bytes = try Data(contentsOf: root.appendingPathComponent("fixture.zip"))
        let cache = root.appendingPathComponent("cache"), keyFile = root.appendingPathComponent("key")
        let key = Curve25519.Signing.PrivateKey()
        try key.publicKey.rawRepresentation.base64EncodedData().write(to: keyFile)
        let signature = try key.signature(for: bytes).base64EncodedData()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureHTTP.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let endpoint = "https://api.github.com/repos/parthdave-ai/notch/releases/latest"
        let downloads = "https://github.com/parthdave-ai/notch/releases/download/v2.10.0/"
        let name = "Notch-2.10.0.zip"
        let digest = "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        func metadata(tag: String = "v2.10.0", prerelease: Bool = false, signed: Bool = true, hash: String = digest) throws {
            var assets: [[String: Any]] = [["name": name, "size": bytes.count, "digest": hash]]
            if signed { assets.append(["name": name + ".sig", "size": signature.count]) }
            FixtureHTTP.files[endpoint] = try JSONSerialization.data(withJSONObject: ["tag_name": tag, "draft": false, "prerelease": prerelease, "assets": assets])
        }
        func check(_ installed: String) async throws -> String? {
            try await NotchUpdate.check(installed: installed, cache: cache, key: keyFile, session: session)
        }
        try metadata()
        try assertThat(try await check("2.10.0") == nil && FixtureHTTP.requests == [endpoint], "current version makes only the metadata request")
        try assertThat(try await check("3.0.1") == nil, "a local release ahead of GitHub stays installed")
        try metadata(prerelease: true)
        try assertThat(try await check("2.9.9") == nil, "prereleases are skipped")
        try metadata(signed: false)
        try await rejected("missing release signature is rejected") { _ = try await check("2.9.9") }
        try metadata()
        FixtureHTTP.files[downloads + name] = bytes
        FixtureHTTP.files[downloads + name + ".sig"] = try Curve25519.Signing.PrivateKey().signature(for: bytes).base64EncodedData()
        try await rejected("untrusted signing key is rejected") { _ = try await check("2.9.9") }
        FixtureHTTP.files[downloads + name + ".sig"] = signature
        try metadata(hash: "sha256:wrong")
        try await rejected("bad release checksum is rejected") { _ = try await check("2.9.9") }
        try metadata()
        try assertThat(try await check("2.9.9") == "2.10.0", "newer signed GitHub assets download automatically")
        FixtureHTTP.requests = []
        try assertThat(try await check("2.9.9") == "2.10.0" && FixtureHTTP.requests == [endpoint], "a verified cached download can be reused")
        let staged = root.appendingPathComponent("staged")
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)
        try NotchUpdate.stage(version: "2.10.0", cache: cache, key: keyFile, folder: staged)
        try assertThat(FileManager.default.isExecutableFile(atPath: staged.appendingPathComponent("Notch.app/Contents/MacOS/Notch").path),
                       "signed archive and version verified before installing")
        try Data([1, 2, 3]).write(to: cache.appendingPathComponent("2.10.0/" + name))
        try await rejected("cache tampering is rejected at install time") {
            try NotchUpdate.stage(version: "2.10.0", cache: cache, key: keyFile, folder: staged)
        }
        try metadata(tag: "v2.10.beta")
        try await rejected("malformed releases are rejected") { _ = try await check("2.9.9") }
        FixtureHTTP.files = [:]
        try await rejected("offline or unavailable release reports failure") { _ = try await check("2.9.9") }
    }

    static func main() async {
        do { try await run() } catch { print("FAIL " + error.localizedDescription); exit(1) }
    }
}
