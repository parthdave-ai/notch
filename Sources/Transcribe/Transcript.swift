import Darwin
import Foundation

/// What Scribe hands back for one recording, and the text file Notch makes of it: the same file Scribe itself writes.
struct Transcript: Decodable, Equatable {
    /// Everything one speaker says until someone else speaks, as paragraphs.
    struct Turn: Decodable, Equatable {
        struct Paragraph: Decodable, Equatable {
            let text: String
        }
        let speaker: Int?   // 1, 2 and so on, in the order they first speak; nil when one voice is heard, or SPEAKERS is off
        let paragraphs: [Paragraph]
    }

    let title: String       // the recording's name: a video's title, or a file's name without its ending
    let fullText: String    // every word, as one run of text
    let turns: [Turn]

    /// The text as it is saved: paragraphs with an empty line between them, each speaker's turn under a line that
    /// names them ("Speaker 2") when more than one is heard.
    var text: String {
        guard !turns.isEmpty else { return fullText }
        return turns.map { turn in
            (turn.speaker.map { "Speaker \($0)\n" } ?? "") + turn.paragraphs.map(\.text).joined(separator: "\n\n")
        }.joined(separator: "\n\n")
    }

    /// How many words were heard. None means the recording holds no speech.
    var words: Int {
        var count = 0, insideWord = false
        for character in fullText {
            if character.isWhitespace { insideWord = false }
            else if !insideWord { count += 1; insideWord = true }
        }
        return count
    }

    /// A file name made of a recording's title: no slash, colon or line break, 110 characters at most, never empty
    /// and never hidden (a name that starts with a full stop). As Scribe names its files.
    static func fileName(_ title: String) -> String {
        let clean = String(title.map { "/:\\".contains($0) || $0.isNewline || $0 == "\0" ? "-" : $0 })
        var name = "", bytes = 0
        for character in clean.trimmingCharacters(in: .whitespaces).prefix(110) {
            let size = character.utf8.count
            guard bytes + size <= 224 else { break }   // leave room for playlist numbers, duplicate suffixes and .txt
            name.append(character)
            bytes += size
        }
        return name.isEmpty || name.hasPrefix(".") ? "Untitled" : name
    }

    /// Where `name` goes inside `folder`, as a `.txt` file: numbered (`name 2.txt`, `name 3.txt`) when a file of that
    /// name is already there, so an existing transcript on the Desktop is never overwritten.
    static func target(in folder: URL, name: String, taken: (URL) throws -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) rethrows -> URL {
        var file = folder.appendingPathComponent(name + ".txt"), number = 2
        while try taken(file) {
            file = folder.appendingPathComponent("\(name) \(number).txt")
            number += 1
        }
        return file
    }

    /// Build long texts and write them off the UI thread. A file appears only once its contents are complete.
    func save(in folder: URL, prefix: String) async throws -> (file: URL, text: String, words: Int)? {
        try Task.checkCancellation()
        let count = words
        guard count > 0 else { return nil }
        let content = text, name = prefix + Self.fileName(title)
        let data = Data(content.utf8)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".notch-" + UUID().uuidString)
        try data.write(to: staging, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: staging) }
        let file = try Self.target(in: folder, name: name) { candidate in
            try Task.checkCancellation()
            if renamex_np(staging.path, candidate.path, UInt32(RENAME_EXCL)) == 0 { return false }
            let status = errno
            if status == EEXIST { return true }
            if status == ENOTSUP {
                // Some external file systems lack exclusive renames. Still reserve the destination exclusively.
                do { try data.write(to: candidate, options: .withoutOverwriting); return false }
                catch let error as CocoaError where error.code == .fileWriteFileExists { return true }
            }
            throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO)
        }
        return (file, content, count)
    }

    /// A folder as the card names it: "DESKTOP", "DOCUMENTS / SCRIBE". Inside the home folder it is the way from
    /// there; anywhere else, the last two folders of the path.
    static func place(_ folder: String, home: String) -> String {
        let inside = folder.hasPrefix(home + "/")
        let names = (inside ? String(folder.dropFirst(home.count)) : folder).split(separator: "/")
        return (inside ? names : names.suffix(2)).map { $0.uppercased() }.joined(separator: " / ")
    }

    /// Several recordings can come from different playlists or from the Desktop itself.
    static func batchFolder(for files: [URL]) -> URL? {
        guard let folder = files.first?.deletingLastPathComponent(),
              files.allSatisfy({ $0.deletingLastPathComponent() == folder }) else { return nil }
        return folder
    }

    /// A count as the notch and the card write it: "1 WORD", "2,431 WORDS", "10 FILES". The comma is written here,
    /// so it is the same on every Mac, whatever its region.
    static func count(_ number: Int, _ unit: String) -> String {
        var digits = ""
        for (place, digit) in String(number).reversed().enumerated() {
            if place > 0, place % 3 == 0 { digits.append(",") }
            digits.append(digit)
        }
        return String(digits.reversed()) + " " + unit + (number == 1 ? "" : "S")
    }

    /// What went wrong, as the notch says it: Scribe's own sentence up to its first full stop or colon, in capitals.
    /// "That video is private." is THAT VIDEO IS PRIVATE; "File not found: …" is FILE NOT FOUND, without the path.
    static func line(for sentence: String) -> String {
        var line = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        for stop in [". ", ": "] {
            if let end = line.range(of: stop) { line = String(line[..<end.lowerBound]) }
        }
        if line.hasSuffix(".") { line.removeLast() }
        return line.isEmpty ? "NOT TRANSCRIBED" : line.uppercased()
    }
}
