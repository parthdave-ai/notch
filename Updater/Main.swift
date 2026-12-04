import Foundation

private final class ReleaseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let hosts = ["github.com", "api.github.com", "release-assets.githubusercontent.com",
                     "objects.githubusercontent.com", "github-releases.githubusercontent.com"]
        let url = request.url
        let allowed = url?.scheme == "https" && hosts.contains(url?.host ?? "") && url?.user == nil && url?.password == nil && url?.port == nil
        completionHandler(allowed ? request : nil)
    }
}

#if !UPDATE_TESTS
@main
#endif
enum NotchUpdate {
    private static let fm = FileManager.default
    private static let repository = "parthdave-ai/notch"
    private static let releases = "https://github.com/" + repository + "/releases"

    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.count >= 4 else { throw UpdateIssue("Invalid update arguments") }
            let version = args[1], cache = URL(fileURLWithPath: args[2]), key = URL(fileURLWithPath: args[3])
            _ = try ReleaseVersion(version)
            switch (args[0], args.count) {
            case ("check", 4): print(try await check(installed: version, cache: cache, key: key) ?? "current")
            case ("stage", 5):
                try stage(version: version, cache: cache, key: key, folder: URL(fileURLWithPath: args[4]))
            default: throw UpdateIssue("Invalid update command")
            }
        } catch {
            print((error as? UpdateIssue)?.errorDescription ?? "Could not complete the update. Try again.")
            exit(1)
        }
    }

    static func check(installed: String, cache: URL, key: URL, session injected: URLSession? = nil) async throws -> String? {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 240
        config.httpAdditionalHeaders = ["User-Agent": "Notch-Updater"]
        let session = injected ?? URLSession(configuration: config, delegate: ReleaseRedirects(), delegateQueue: nil)
        defer { if injected == nil { session.invalidateAndCancel() } }
        let release = try await latestRelease(session: session)
        guard let version = try release.newer(than: installed) else { return nil }
        let name = "Notch-" + version + ".zip"
        let archive = try release.asset(name, limit: SignedUpdate.limit)
        let signature = try release.asset(name + ".sig", limit: 256)
        let folder = cache.appendingPathComponent(version, isDirectory: true)
        let zip = folder.appendingPathComponent(name), sig = zip.appendingPathExtension("sig")
        if (try? SignedUpdate.verify(zip, signature: sig, publicKey: key, expected: archive)) != nil { return version }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temporary) }
        func download(_ asset: GitHubRelease.Asset) async throws -> URL {
            let source = URL(string: releases + "/download/" + release.tag_name + "/" + asset.name)!
            let file = try await downloadFile(source, session: session, name: asset.name)
            defer { try? fm.removeItem(at: file) }
            guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == asset.size else { throw UpdateIssue("Incomplete download of " + asset.name) }
            let destination = temporary.appendingPathComponent(asset.name)
            try fm.moveItem(at: file, to: destination)
            return destination
        }
        let downloadedSig = try await download(signature)
        let downloadedZip = try await download(archive)
        try SignedUpdate.verify(downloadedZip, signature: downloadedSig, publicKey: key, expected: archive)
        // Staging revalidates the pair even after an interrupted cache write.
        for (src, dst) in [(downloadedZip, zip), (downloadedSig, sig)] {
            if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: src) }
            else { try fm.moveItem(at: src, to: dst) }
        }
        return version
    }

    // The small index is published with each stable release. Older releases and networks that
    // cannot reach this asset can still use GitHub's original metadata endpoint.
    private static func latestRelease(session: URLSession) async throws -> GitHubRelease {
        func metadata(_ url: URL, name: String) async throws -> GitHubRelease {
            let data: Data, response: URLResponse
            do { (data, response) = try await session.data(from: url) }
            catch let error as URLError { throw UpdateIssue("Could not reach " + name + ". " + error.localizedDescription) }
            try validate(response, name: name)
            guard data.count <= 2_000_000 else { throw UpdateIssue("Unexpected release metadata") }
            do { return try JSONDecoder().decode(GitHubRelease.self, from: data) }
            catch { throw UpdateIssue("Could not read " + name) }
        }
        let index = URL(string: releases + "/latest/download/Notch-update.json")!
        do { return try await metadata(index, name: "the release index") }
        catch {
            try Task.checkCancellation()
            let first = error.localizedDescription
            let api = URL(string: "https://api.github.com/repos/" + repository + "/releases/latest")!
            do { return try await metadata(api, name: "the release API") }
            catch { throw UpdateIssue(first + " " + error.localizedDescription) }
        }
    }

    private static func downloadFile(_ url: URL, session: URLSession, name: String) async throws -> URL {
        var request = URLRequest(url: url)
        for attempt in 0...1 {
            do {
                let (file, response) = try await session.download(for: request)
                if attempt == 0, let http = response as? HTTPURLResponse, http.value(forHTTPHeaderField: "Retry-After") == nil,
                   [408, 500, 502, 503, 504, 618].contains(http.statusCode) {
                    try? fm.removeItem(at: file)
                } else {
                    do { try validate(response, name: name) }
                    catch { try? fm.removeItem(at: file); throw error }
                    return file
                }
            } catch let error as URLError {
                guard attempt == 0, [.networkConnectionLost, .timedOut].contains(error.code) else {
                    throw UpdateIssue("Could not download " + name + ". " + error.localizedDescription)
                }
            }
            try Task.checkCancellation()
            // The CDN redirect is time-limited. Request a fresh one for the same versioned asset.
            request = URLRequest(url: url.appending(queryItems: [URLQueryItem(name: "retry", value: UUID().uuidString)]),
                                 cachePolicy: .reloadIgnoringLocalCacheData)
        }
        throw UpdateIssue("Could not download " + name)
    }

    private static func validate(_ response: URLResponse, name: String) throws {
        guard let http = response as? HTTPURLResponse else { throw UpdateIssue("No HTTP response for " + name + ".") }
        guard http.statusCode != 200 else { return }
        if http.statusCode == 429 || (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
            throw UpdateIssue("GitHub rate-limited " + name + " (HTTP " + String(http.statusCode) + ").")
        }
        throw UpdateIssue("GitHub returned HTTP " + String(http.statusCode) + " for " + name + ".")
    }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateIssue("The downloaded app could not be verified") }
    }

    static func stage(version: String, cache: URL, key: URL, folder: URL) throws {
        let file = cache.appendingPathComponent(version).appendingPathComponent("Notch-" + version + ".zip")
        try SignedUpdate.verify(file, signature: file.appendingPathExtension("sig"), publicKey: key)
        try run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path])
        let app = folder.appendingPathComponent("Notch.app"), plist = app.appendingPathComponent("Contents/Info.plist")
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        guard info?["CFBundleIdentifier"] as? String == "local.notch", info?["CFBundleShortVersionString"] as? String == version,
              let minimum = info?["LSMinimumSystemVersion"] as? String else { throw UpdateIssue("Release identity or version mismatch") }
        let parts = minimum.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: parts.count > 2 ? parts[2] : 0))
        else { throw UpdateIssue("This update needs a newer macOS") }
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "-R=identifier \"local.notch\"", app.path])
    }
}
