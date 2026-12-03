import Darwin
import Foundation

enum RecordingCopy {
    /// Keep the live writer off the public Desktop filename until it has a complete movie.
    final class PendingRecording {
        let file: URL
        private let destination: URL
        private let folder: URL
        private var keepFinishedFile = false

        init(for destination: URL) throws {
            self.destination = destination
            folder = destination.deletingLastPathComponent().appending(path: ".notch-recording-" + UUID().uuidString)
            file = folder.appending(path: destination.lastPathComponent)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }

        func publish() throws -> URL {
            // If the volume stops accepting renames, leave the completed movie available to save or reveal.
            do { return try RecordingCopy.publish(file, as: destination) }
            catch { keepFinishedFile = true; throw error }
        }

        deinit { if !keepFinishedFile { try? FileManager.default.removeItem(at: folder) } }
    }

    /// Stage large files beside the destination so an interrupted save cannot expose a partial movie.
    static func write(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let from = source.standardizedFileURL.resolvingSymlinksInPath()
        let to = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard try from.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        guard from != to else { return }
        let exists = fm.fileExists(atPath: destination.path)
        if exists, try destination.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile != true {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let folder = destination.deletingLastPathComponent().appending(path: ".notch-export-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let staged = folder.appending(path: destination.lastPathComponent)
        try fm.copyItem(at: from, to: staged)
        try move(staged, to: destination, replacing: exists)
    }

    /// Competing jobs may select the same name. Publish a completed file without ever replacing another job's output.
    static func publish(_ staged: URL, as preferred: URL) throws -> URL {
        var number = 1
        while true {
            let destination = numbered(preferred, number)
            do {
                try move(staged, to: destination, replacing: false)
                return destination
            } catch let error as POSIXError where error.code == .EEXIST { number += 1 }
        }
    }

    static func numbered(_ file: URL, _ number: Int) -> URL {
        guard number > 1 else { return file }
        let name = file.deletingPathExtension().lastPathComponent + " " + String(number)
        return file.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(file.pathExtension)
    }

    private static func move(_ staged: URL, to destination: URL, replacing: Bool) throws {
        let result = staged.withUnsafeFileSystemRepresentation { src in
            destination.withUnsafeFileSystemRepresentation { dst in
                renamex_np(src!, dst!, replacing ? 0 : UInt32(RENAME_EXCL))
            }
        }
        if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
