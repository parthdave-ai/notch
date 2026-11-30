import Foundation
import Testing
@testable import Logic

@Test func recordingCopyPreservesTheSourceAndReplacesOnlyACompletedFile() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appending(path: "clip.mp4"), destination = folder.appending(path: "export.mp4")
    let original = Data([1, 2, 3]), replacement = Data([4, 5, 6, 7])
    try original.write(to: source)
    try RecordingCopy.write(from: source, to: destination)
    #expect(try Data(contentsOf: destination) == original)
    try replacement.write(to: source)
    try RecordingCopy.write(from: source, to: destination)
    #expect(try Data(contentsOf: destination) == replacement)
    try RecordingCopy.write(from: source, to: source)
    #expect(try Data(contentsOf: source) == replacement)
    #expect(throws: (any Error).self) { try RecordingCopy.write(from: folder.appending(path: "gone.mp4"), to: destination) }
    #expect(try Data(contentsOf: destination) == replacement)
}

@Test func concurrentCapturesPublishCompleteDistinctFiles() async throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let preferred = folder.appending(path: "Shot.png")
    // A dangling link also occupies a filename, even though fileExists(atPath:) says otherwise.
    try fm.createSymbolicLink(at: preferred, withDestinationURL: folder.appending(path: "absent"))
    try await withThrowingTaskGroup(of: Void.self) { jobs in
        for number in 0..<12 {
            jobs.addTask {
                let data = Data(repeating: UInt8(number), count: 2048)
                let staged = folder.appending(path: UUID().uuidString)
                try data.write(to: staged)
                let output = try RecordingCopy.publish(staged, as: preferred)
                #expect(try Data(contentsOf: output) == data)
            }
        }
        try await jobs.waitForAll()
    }
    let contents = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    #expect(contents.count == 13)
    #expect(try fm.destinationOfSymbolicLink(atPath: preferred.path).hasSuffix("absent"))
    let payloads = try Set(contents.filter { $0.lastPathComponent != preferred.lastPathComponent }.map { try Data(contentsOf: $0) })
    #expect(payloads.count == 12)
}
