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
}
