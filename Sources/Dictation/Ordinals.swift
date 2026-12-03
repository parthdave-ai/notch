import Foundation

private let months: Set = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

/// The recogniser writes "first" as "1st" and "a second" as "a 2nd". In a sentence that reads wrong, so
/// the three short ordinals become words again, except next to a month, where "March 1st" is right.
/// `previous` is the last character before `text`, which decides whether a first word gets a capital.
func spellOrdinals(_ text: String, after previous: Character?, previousWord: String? = nil) -> String {
    let words = text.split(whereSeparator: \.isWhitespace)
    func bare(_ i: Int) -> String {
        let word = i == -1 ? previousWord ?? "" : (words.indices.contains(i) ? String(words[i]) : "")
        return word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
    var result = "", start = text.startIndex
    for i in words.indices {
        let ordinal = bare(i)
        guard let word = ["1st": "first", "2nd": "second", "3rd": "third"][ordinal],
              !months.contains(bare(i - 1)), !months.contains(bare(i + 1)),
              !(bare(i + 1) == "of" && months.contains(bare(i + 2))) else { continue }
        let before = i > 0 ? words[i - 1].last : previous
        let capital = before.map { ".!?".contains($0) } ?? true   // the start of the dictation or of a sentence
        result += text[start..<words[i].startIndex]
        result += words[i].replacingOccurrences(of: ordinal, with: capital ? word.capitalized : word, options: .caseInsensitive)
        start = words[i].endIndex
    }
    return start == text.startIndex ? text : result + text[start...]
}
