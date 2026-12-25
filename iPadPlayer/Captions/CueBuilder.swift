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

        for raw in words {
            let text = raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let word = Word(start: raw.start, end: raw.end, text: text)

            if let last = current.last, let first = current.first {
                let candidate = currentText.isEmpty ? text : currentText + " " + text
                let endsSentence = currentText.last.map { Self.sentenceEndings.contains($0) } ?? false
                let gapTooLong = word.start - last.end > maxGap
                let tooLong = candidate.count > maxCharacters
                let tooSlow = word.end - first.start > maxDuration
                if endsSentence || gapTooLong || tooLong || tooSlow {
                    flush()
                }
            }

            current.append(word)
            currentText = currentText.isEmpty ? text : currentText + " " + text
        }

        flush()
        return cues
    }
}
