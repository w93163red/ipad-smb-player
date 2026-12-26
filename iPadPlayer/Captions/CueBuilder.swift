import Foundation

/// Turns chunk-relative recognized words into absolute-time subtitle cues.
/// Pure and synchronous: breaks on sentence punctuation, long pauses,
/// line length, or cue duration.
struct CueBuilder: Sendable {
    var maxCharacters: Int = 70
    var maxDuration: Double = 6
    var maxGap: Double = 0.8

    private static let sentenceEndings: Set<Character> = [".", "?", "!", "。", "？", "！", "…"]

    func build(from words: [Word], chunkStart: Double) -> [Cue] {
        build(words, chunkStart: chunkStart)
    }

    func build(_ words: [Word], chunkStart: Double) -> [Cue] {
        var cues: [Cue] = []
        var current: [Word] = []
        var currentText = ""

        func flush() {
            defer {
                current = []
                currentText = ""
            }
            guard let first = current.first, let last = current.last else { return }
            let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let start = first.start + chunkStart
            var end = last.end + chunkStart
            if end <= start { end = start + 0.3 }
            cues.append(Cue(start: start, end: end, text: text))
        }

        for raw in words.flatMap(Self.splitCJK) {
            let text = raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let word = Word(start: raw.start, end: raw.end, text: text)

            if let last = current.last, let first = current.first {
                let candidate = Self.join(currentText, text)
                let endsSentence = Self.endsSentence(currentText)
                let gapTooLong = word.start - last.end > maxGap
                let tooLong = candidate.count > maxCharacters
                let tooSlow = word.end - first.start > maxDuration
                if endsSentence || gapTooLong || tooLong || tooSlow {
                    flush()
                }
            }

            current.append(word)
            currentText = Self.join(currentText, text)
        }

        flush()
        return cues
    }

    /// Joins two caption pieces: no space between CJK pieces (Cohere returns a
    /// whole Japanese chunk as one word, and splitting it must not add spaces),
    /// a single space between Latin words.
    static func join(_ left: String, _ right: String) -> String {
        guard let l = left.last, let r = right.first else { return left + right }
        if isCJK(l) || isCJK(r) { return left + right }
        return left + " " + right
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3000...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    /// Splits a word that contains CJK text into sentence pieces at CJK
    /// sentence punctuation, sharing its time span by character count. Cohere's
    /// word timestamps return a whole Chinese chunk as a single word, which
    /// would otherwise become one cue per chunk. ASCII `.` `?` `!` are left
    /// alone so decimals and versions inside CJK text stay intact.
    static func splitCJK(_ word: Word) -> [Word] {
        let text = word.text
        guard text.contains(where: isCJK) else { return [word] }
        var pieces: [String] = []
        var piece = ""
        var chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            piece.append(ch)
            if cjkSentenceEndings.contains(ch) {
                // Keep runs like "……" or "！？" and closing marks "」』）" with the sentence.
                var j = i + 1
                while j < chars.count, cjkSentenceEndings.contains(chars[j]) || closingMarks.contains(chars[j]) {
                    piece.append(chars[j])
                    j += 1
                }
                i = j
                let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { pieces.append(trimmed) }
                piece = ""
                continue
            }
            i += 1
        }
        let tail = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { pieces.append(tail) }
        guard pieces.count > 1 else { return [word] }
        let weights = pieces.map { Double($0.count) }
        let total = weights.reduce(0, +)
        var cursor = word.start
        let span = word.end - word.start
        return zip(pieces, weights).map { text, weight in
            let start = cursor
            let end = cursor + span * weight / total
            cursor = end
            return Word(start: start, end: end, text: text)
        }
    }

    /// True when the text ends a sentence, possibly followed by closing marks.
    private static func endsSentence(_ text: String) -> Bool {
        var index = text.endIndex
        while index > text.startIndex {
            index = text.index(before: index)
            let ch = text[index]
            if closingMarks.contains(ch) { continue }
            return sentenceEndings.contains(ch)
        }
        return false
    }

    private static let cjkSentenceEndings: Set<Character> = ["。", "？", "！", "…", "｡"]
    private static let closingMarks: Set<Character> = ["」", "』", "】", "）", "》", "〉", "”", "’", ")", "]", "}"]
}