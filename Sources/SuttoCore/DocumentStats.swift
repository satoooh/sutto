import Foundation

/// Single-pass O(N) document statistics tailored for mixed Japanese and English writing.
/// - Trailing final newline does not inflate line count (`"a\n"` -> 1 line, `""` -> 0 lines).
/// - Supports LF, CRLF, CR, U+2028, and U+2029 line breaks.
/// - Counts CJK ideographs/kana (including half-width katakana, excluding CJK punctuation like `・`)
///   alongside Western alphanumeric words (keeping contractions, hyphens, and decimals like `3.14` intact).
public struct DocumentStats: Sendable, Equatable {
    public let characters: Int
    public let charactersExcludingNewlines: Int
    public let words: Int
    public let lines: Int
    public let estimatedReadingMinutes: Int

    public init(
        characters: Int,
        charactersExcludingNewlines: Int,
        words: Int,
        lines: Int,
        estimatedReadingMinutes: Int
    ) {
        self.characters = characters
        self.charactersExcludingNewlines = charactersExcludingNewlines
        self.words = words
        self.lines = lines
        self.estimatedReadingMinutes = estimatedReadingMinutes
    }

    public static let empty = DocumentStats(
        characters: 0,
        charactersExcludingNewlines: 0,
        words: 0,
        lines: 0,
        estimatedReadingMinutes: 0
    )

    public static func compute(for text: String) -> DocumentStats {
        guard !text.isEmpty else { return .empty }

        var totalChars = 0
        var nonNewlineChars = 0
        var lineBreaks = 0
        var lastWasLineBreak = false
        var cjkUnits = 0
        var westernWords = 0
        var inWesternWord = false
        var prevWasDigit = false

        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            let nextIdx = text.index(after: idx)
            totalChars += 1

            if isLineBreak(ch) {
                lineBreaks += 1
                lastWasLineBreak = true
                inWesternWord = false
                prevWasDigit = false
                idx = nextIdx
                continue
            }

            lastWasLineBreak = false
            nonNewlineChars += 1

            guard let firstScalar = ch.unicodeScalars.first else {
                inWesternWord = false
                prevWasDigit = false
                idx = nextIdx
                continue
            }

            if isCJKUnit(firstScalar) {
                cjkUnits += 1
                inWesternWord = false
                prevWasDigit = false
            } else if isWesternWordScalar(firstScalar) {
                if !inWesternWord {
                    westernWords += 1
                    inWesternWord = true
                }
                prevWasDigit = (firstScalar.value >= 0x30 && firstScalar.value <= 0x39)
            } else if inWesternWord && (firstScalar == "'" || firstScalar == "\u{2019}" || firstScalar == "-") {
                // Keep contractions and hyphenated words joined inside an active word
                prevWasDigit = false
            } else if inWesternWord && prevWasDigit && firstScalar == "." && nextIdx < text.endIndex,
                      let nextScalar = text[nextIdx].unicodeScalars.first,
                      nextScalar.value >= 0x30 && nextScalar.value <= 0x39
            {
                // Keep decimal numbers like `3.14` as a single word token
                prevWasDigit = false
            } else {
                inWesternWord = false
                prevWasDigit = false
            }

            idx = nextIdx
        }

        // Standard editor convention: a final trailing newline ends the last line rather than starting an extra empty line
        let lines = lastWasLineBreak ? lineBreaks : (lineBreaks + 1)
        let words = cjkUnits + westernWords
        let minutesFloat = (Double(cjkUnits) / 500.0) + (Double(westernWords) / 220.0)
        let readingMinutes = (nonNewlineChars == 0) ? 0 : max(1, Int(ceil(minutesFloat)))

        return DocumentStats(
            characters: totalChars,
            charactersExcludingNewlines: nonNewlineChars,
            words: words,
            lines: lines,
            estimatedReadingMinutes: readingMinutes
        )
    }

    private static func isLineBreak(_ ch: Character) -> Bool {
        ch == "\n" || ch == "\r\n" || ch == "\r" || ch == "\u{2028}" || ch == "\u{2029}"
    }

    private static func isCJKUnit(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        // Exclude Katakana Middle Dot (U+30FB) and prolonged punctuation from word counts
        if v == 0x30FB || v == 0x30A0 { return false }
        return (v >= 0x3041 && v <= 0x3096)   // Hiragana letters
            || (v >= 0x30A1 && v <= 0x30FA)   // Katakana letters
            || (v >= 0x30FC && v <= 0x30FF)   // Katakana prolonged sound mark & digraph
            || (v >= 0x31F0 && v <= 0x31FF)   // Katakana Phonetic Extensions
            || (v >= 0xFF66 && v <= 0xFF9F)   // Half-width Katakana
            || (v >= 0x3400 && v <= 0x4DBF)   // CJK Unified Ideographs Extension A
            || (v >= 0x4E00 && v <= 0x9FFF)   // CJK Unified Ideographs
            || (v >= 0xF900 && v <= 0xFAFF)   // CJK Compatibility Ideographs
            || (v >= 0xAC00 && v <= 0xD7AF)   // Hangul Syllables
            || (v >= 0x20000 && v <= 0x323AF) // CJK Extensions B..I
    }

    private static func isWesternWordScalar(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        if (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || v == 0x5F {
            return true
        }
        return scalar.properties.isAlphabetic && !isCJKUnit(scalar)
    }
}
