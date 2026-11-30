import Darwin
import Foundation

enum RecordingCopy {
    /// Stage large files beside the destination so an interrupted save cannot expose a partial movie.
    static func write(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let from = source.standardizedFileURL.resolvingSymlinksInPath()
        let to = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard from != to else { return }
        let exists = fm.fileExists(atPath: destination.path)
        if exists, try destination.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile != true {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let folder = destination.deletingLastPathComponent().appending(path: ".notch-export-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let staged = folder.appending(path: destination.lastPathComponent)
        try fm.copyItem(at: source, to: staged)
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
