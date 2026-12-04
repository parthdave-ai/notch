import AppKit
import Observation

/// The release helper downloads and verifies updates. AppKit owns the restart so capture work can finish first.
@MainActor @Observable final class AppUpdates {
    private let settings: UserDefaults
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("local.notch/Updates", isDirectory: true)
    private(set) var automatic: Bool
    private(set) var busy = false
    private(set) var ready: String?
    private(set) var message: String?
    private(set) var offersManualDownload = false
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var child: Process?
    @ObservationIgnored private var idle: () -> Bool = { false }
    private var handingOff = false
    private var background = false

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        automatic = settings.object(forKey: Prefs.automaticUpdates) as? Bool ?? true
        if let saved = settings.string(forKey: Prefs.downloadedUpdate), saved.compare(AppInfo.version, options: .numeric) == .orderedDescending {
            ready = saved
            message = "Update " + saved + " is ready"
        } else if let saved = settings.string(forKey: Prefs.downloadedUpdate) {
            settings.removeObject(forKey: Prefs.downloadedUpdate)
            settings.removeObject(forKey: Prefs.updateInstallAttempt)
            if saved.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil {
                try? FileManager.default.removeItem(at: cache.appendingPathComponent(saved))
            }
        }
    }

    func start(idle: @escaping () -> Bool) {
        self.idle = idle
        guard polling == nil, AppInfo.inApplications else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    func stop() {
        polling?.cancel()
        job?.cancel()
        if !handingOff, let child, child.isRunning { child.terminate() }
    }

    func setAutomatic(_ enabled: Bool) {
        automatic = enabled
        settings.set(enabled, forKey: Prefs.automaticUpdates)
        if enabled {
            settings.removeObject(forKey: Prefs.updateInstallAttempt)
            settings.removeObject(forKey: Prefs.nextUpdateCheck)
            tick()
        } else if background, !handingOff {
            job?.cancel()
            if let child, child.isRunning { child.terminate() }
        }
    }

    private func tick() {
        guard automatic, !busy else { return }
        if let ready {
            if settings.string(forKey: Prefs.updateInstallAttempt) != ready && mayRestart(true) { install(automatically: true) }
        } else if (settings.object(forKey: Prefs.nextUpdateCheck) as? Date ?? .distantPast) <= Date() {
            check(automatically: true)
        }
    }

    func check(automatically: Bool = false) {
        guard !busy else { return }
        begin(automatically: automatically)
        message = "Checking GitHub and downloading any update…"
        job = Task {
            defer { finish() }
            do {
                let result = try await helper("check", version: AppInfo.version)
                try Task.checkCancellation()
                settings.set(Date().addingTimeInterval(86_400), forKey: Prefs.nextUpdateCheck)
                if result == "current" {
                    ready = nil
                    settings.removeObject(forKey: Prefs.downloadedUpdate)
                    message = "You’re up to date"
                } else {
                    ready = result
                    settings.set(result, forKey: Prefs.downloadedUpdate)
                    message = "Downloaded " + result + (automatic ? " · installs when idle" : " · ready to install")
                }
            } catch {
                if Task.isCancelled { message = nil; return }
                settings.set(Date().addingTimeInterval(3600), forKey: Prefs.nextUpdateCheck)
                message = error.localizedDescription
                offersManualDownload = true
            }
        }
    }

    func install(automatically: Bool = false) {
        guard let version = ready, !busy else { return }
        guard AppInfo.inApplications else { message = "Move Notch to Applications to install updates"; return }
        guard mayRestart(automatically) else { message = "Update ready · finish the current task to restart"; return }
        begin(automatically: automatically)
        message = "Verifying " + version + " before restart…"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notch-update-" + UUID().uuidString, isDirectory: true)
        job = Task {
            defer { try? FileManager.default.removeItem(at: folder); finish() }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                _ = try await helper("stage", version: version, folder: folder)
                try Task.checkCancellation()
                guard mayRestart(automatically) else { message = "Update ready · waiting for current work to finish"; return }
                guard let installer = Bundle.main.url(forResource: "install-update", withExtension: "sh") else { throw issue("Update installer unavailable") }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                                       "TMPDIR": FileManager.default.temporaryDirectory.path]
                process.arguments = [installer.path, "--update", folder.appendingPathComponent("Notch.app").path,
                                     Bundle.main.bundlePath, AppInfo.version, String(getpid()), version]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                child = process
                let deadline = ContinuousClock.now + .seconds(30)
                let handoff = folder.appendingPathComponent("ready")
                while !FileManager.default.fileExists(atPath: handoff.path) {
                    guard process.isRunning, ContinuousClock.now < deadline else { throw issue("Install failed · check Applications folder access") }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try Task.checkCancellation()
                guard mayRestart(automatically) else { process.terminate(); message = "Update ready · waiting for current work to finish"; return }
                // The installer has its own verified copy and holds the installation lock. It waits for our exit.
                settings.set(version, forKey: Prefs.updateInstallAttempt)
                handingOff = true
                try? FileManager.default.removeItem(at: folder)
                NSApp.terminate(nil)
            } catch {
                if let child, child.isRunning { child.terminate() }
                if Task.isCancelled { message = "Update ready"; return }
                settings.set(version, forKey: Prefs.updateInstallAttempt)
                message = error.localizedDescription
                offersManualDownload = true
                // A manual recheck downloads a fresh copy if the cache was removed or damaged.
                ready = nil
                settings.removeObject(forKey: Prefs.downloadedUpdate)
            }
        }
    }

    private func mayRestart(_ automatically: Bool) -> Bool { idle() && (!automatically || !NSApp.isActive) }

    private func begin(automatically: Bool) { busy = true; background = automatically; offersManualDownload = false }
    private func finish() { busy = false; background = false; child = nil; job = nil }
    private func issue(_ message: String) -> NSError {
        NSError(domain: "NotchUpdates", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func helper(_ command: String, version: String, folder: URL? = nil) async throws -> String {
        guard let tool = Bundle.main.url(forAuxiliaryExecutable: "NotchUpdate"),
              let key = Bundle.main.url(forResource: "UpdatePublicKey", withExtension: "txt") else { throw issue("Update helper unavailable") }
        let process = Process(), pipe = Pipe()
        process.executableURL = tool
        process.arguments = [command, version, cache.path, key.path] + (folder.map { [$0.path] } ?? [])
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        child = process
        let code: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        child = nil
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        guard code == 0 else { throw issue(output.isEmpty ? "Update check failed · try again" : output) }
        return output
    }
}
