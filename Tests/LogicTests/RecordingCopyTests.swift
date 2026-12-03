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

@Test func recordingCopyRequiresAMovieAndExportsIndependentBytes() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let movie = folder.appending(path: "clip.mp4"), link = folder.appending(path: "linked.mp4")
    let copy = folder.appending(path: "copy.mp4"), payload = Data([7, 8, 9])
    #expect(throws: (any Error).self) { try RecordingCopy.write(from: movie, to: movie) }
    #expect(throws: (any Error).self) { try RecordingCopy.write(from: folder, to: folder) }
    try payload.write(to: movie)
    try fm.createSymbolicLink(at: link, withDestinationURL: movie)
    try RecordingCopy.write(from: link, to: copy)
    try fm.removeItem(at: movie)
    #expect(try Data(contentsOf: copy) == payload)
    #expect(try copy.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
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

@Test func recordingPublishesOnlyAtFinishAndLeavesOtherFilesUntouched() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let preferred = folder.appending(path: "Rec.mp4"), missing = folder.appending(path: "missing.mp4")
    do {
        let pending = try RecordingCopy.PendingRecording(for: preferred)
        try Data([1, 2, 3]).write(to: pending.file)
        #expect(!fm.fileExists(atPath: preferred.path))
        try fm.createSymbolicLink(at: preferred, withDestinationURL: missing)
        let occupied = folder.appending(path: "Rec 2.mp4")
        try Data([7]).write(to: occupied)
        let finished = try pending.publish()
        #expect(finished.lastPathComponent == "Rec 3.mp4")
        #expect(try Data(contentsOf: finished) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: occupied) == Data([7]))
        #expect(!fm.fileExists(atPath: missing.path))
    }
    #expect(try fm.contentsOfDirectory(atPath: folder.path).sorted() == ["Rec 2.mp4", "Rec 3.mp4", "Rec.mp4"])
    do {
        let pending = try RecordingCopy.PendingRecording(for: preferred)
        try Data([4]).write(to: pending.file)
    }
    #expect(try fm.contentsOfDirectory(atPath: folder.path).count == 3)
}

@Test func finishedRecordingSurvivesIfTheNumberedNameCannotBePublished() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let destination = folder.appending(path: String(repeating: "x", count: 251) + ".mp4")
    try Data([1]).write(to: destination)
    let recovery: URL
    do {
        let pending = try RecordingCopy.PendingRecording(for: destination)
        recovery = pending.file
        try Data([2, 3]).write(to: recovery)
        #expect(throws: (any Error).self) { try pending.publish() }
    }
    #expect(try Data(contentsOf: recovery) == Data([2, 3]))
    #expect(try Data(contentsOf: destination) == Data([1]))
}
