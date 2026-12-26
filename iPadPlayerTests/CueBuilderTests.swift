import Testing
@testable import iPadPlayer

@Suite("CueBuilder")
struct CueBuilderTests {
    private let builder = CueBuilder()

    @Test("sentence-ending punctuation closes the cue")
    func sentencePunctuationBreak() {
        let words = [
            Word(start: 0.0, end: 0.4, text: "Hello"),
            Word(start: 0.5, end: 1.0, text: "world."),
            Word(start: 1.1, end: 1.6, text: "Next"),
            Word(start: 1.7, end: 2.0, text: "sentence"),
        ]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.count == 2)
        #expect(cues[0].text == "Hello world.")
        #expect(cues[1].text == "Next sentence")
    }

    @Test("gap longer than 0.8s starts a new cue")
    func gapBreak() {
        let words = [
            Word(start: 0.0, end: 0.5, text: "Before"),
            Word(start: 1.5, end: 2.0, text: "After"),
        ]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.count == 2)
        #expect(cues[0].text == "Before")
        #expect(cues[1].text == "After")
        #expect(cues[0].start == 0.0)
        #expect(cues[0].end == 0.5)
        #expect(cues[1].start == 1.5)
    }

    @Test("adding a word past 70 characters starts a new cue")
    func maxCharactersBreak() {
        let long = String(repeating: "a", count: 40)
        let words = [
            Word(start: 0.0, end: 0.5, text: long),
            Word(start: 0.6, end: 1.0, text: long),
            Word(start: 1.1, end: 1.5, text: "tail"),
        ]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.count == 2)
        #expect(cues[0].text == long)
        #expect(cues[1].text == long + " tail")
        #expect(cues[0].text.count <= 70)
        #expect(cues[1].text.count <= 70)
    }

    @Test("cue longer than 6 seconds starts a new cue")
    func maxDurationBreak() {
        let words = [
            Word(start: 0.0, end: 1.0, text: "one"),
            Word(start: 1.0, end: 2.0, text: "two"),
            Word(start: 2.0, end: 3.0, text: "three"),
            Word(start: 3.0, end: 4.0, text: "four"),
            Word(start: 4.0, end: 5.0, text: "five"),
            Word(start: 5.0, end: 6.0, text: "six"),
            Word(start: 6.0, end: 7.0, text: "seven"),
        ]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.count == 2)
        #expect(cues[0].text == "one two three four five six")
        #expect(cues[0].end - cues[0].start <= 6.0)
        #expect(cues[1].text == "seven")
    }

    @Test("chunkStart offsets cue times into absolute video time")
    func chunkStartOffset() {
        let words = [
            Word(start: 0.5, end: 1.2, text: "Later"),
        ]
        let cues = builder.build(words, chunkStart: 60)
        #expect(cues.count == 1)
        #expect(cues[0].start == 60.5)
        #expect(cues[0].end == 61.2)
        #expect(cues[0].text == "Later")
    }

    @Test("a CJK word holding several sentences splits into one cue per sentence")
    func cjkSentenceSplit() {
        let words = [
            Word(start: 0.08, end: 7.28, text: "もう間に合わないよ。ちょっと待って。電車は6時15分発で、駅は3つ先のブロックだよ。"),
        ]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.count == 3)
        #expect(cues[0].text == "もう間に合わないよ。")
        #expect(cues[1].text == "ちょっと待って。")
        #expect(cues[2].text == "電車は6時15分発で、駅は3つ先のブロックだよ。")
        #expect(cues[0].start == 0.08)
        #expect(abs(cues.last!.end - 7.28) < 0.0001)
        #expect(cues[0].end <= cues[1].start && cues[1].end <= cues[2].start)
    }

    @Test("a single-sentence CJK word keeps its timing")
    func cjkSingleSentence() {
        let words = [Word(start: 0.1, end: 2.0, text: "お金の問題じゃないんだ、マーカス。")]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.count == 1)
        #expect(cues[0].text == "お金の問題じゃないんだ、マーカス。")
        #expect(cues[0].start == 0.1)
        #expect(cues[0].end == 2.0)
    }

    @Test("CJK split keeps ellipses, closing quotes and decimals together")
    func cjkPunctuationRuns() {
        let words = [Word(start: 0.0, end: 4.0, text: "えっと……そうだ。値は3.14です。")]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.map(\.text) == ["えっと……", "そうだ。", "値は3.14です。"])
        let quoted = [Word(start: 0.0, end: 3.0, text: "「行くよ。」と言った。")]
        let quotedCues = builder.build(quoted, chunkStart: 0)
        #expect(quotedCues.map(\.text) == ["「行くよ。」", "と言った。"])
    }

    @Test("Latin words keep their spaces")
    func latinSpacing() {
        let words = [
            Word(start: 0.0, end: 0.4, text: "It's"),
            Word(start: 0.5, end: 1.0, text: "6:15"),
            Word(start: 1.1, end: 1.6, text: "now."),
        ]
        let cues = builder.build(words, chunkStart: 0)
        #expect(cues.count == 1)
        #expect(cues[0].text == "It's 6:15 now.")
    }
}
