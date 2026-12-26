import Foundation
import Testing
@testable import iPadPlayer

/// Fixed-length audio source. The chunk index is encoded in the first sample
/// so the fake transcriber can tell which chunk it received.
final class FakeChunkSource: AudioChunkSource, @unchecked Sendable {
    private let count: Int
    private let chunkSeconds: Double
    private let overlapSeconds: Double
    private let lock = NSLock()
    private var _requested: [Int] = []

    init(chunks: Int, chunkSeconds: Double = 20, overlapSeconds: Double = 5) {
        self.count = chunks
        self.chunkSeconds = chunkSeconds
        self.overlapSeconds = overlapSeconds
    }

    var chunkCount: Int {
        get async { count }
    }

    var requested: [Int] {
        lock.lock(); defer { lock.unlock() }; return _requested
    }

    func range(at index: Int) -> ChunkRange {
        let duration = Double(count) * chunkSeconds
        let start = max(0, Double(index) * chunkSeconds - overlapSeconds)
        let end = min(duration, Double(index + 1) * chunkSeconds + overlapSeconds)
        return ChunkRange(start: start, end: end)
    }

    func samples(at index: Int) async throws -> [Int16] {
        lock.lock(); _requested.append(index); lock.unlock()
        return [Int16(index), 0, 0, 0]
    }
}

/// Returns fixed words per chunk and records the order chunks were requested.
final class FakeChunkTranscriber: ChunkTranscriber, @unchecked Sendable {
    private let wordsByChunk: [Int: [Word]]
    private let lock = NSLock()
    private var _calls: [Int] = []
    var delayNanos: UInt64 = 0

    init(wordsByChunk: [Int: [Word]]) {
        self.wordsByChunk = wordsByChunk
    }

    var calls: [Int] {
        lock.lock(); defer { lock.unlock() }; return _calls
    }

    func transcribe(_ samples: [Int16]) async throws -> [Word] {
        let index = samples.first.map { Int($0) } ?? -1
        lock.lock(); _calls.append(index); lock.unlock()
        if delayNanos > 0 { try? await Task.sleep(nanoseconds: delayNanos) }
        return wordsByChunk[index] ?? []
    }
}

@Suite("CaptionTimeline")
struct CaptionTimelineTests {
    private let item = VideoItem(path: "/movies/test.mp4",
                                 url: URL(string: "http://example.com/movies/test.mp4")!,
                                 sizeBytes: nil)

    @Test("caption appears when the playhead enters a cue and clears in gaps")
    @MainActor
    func captionFollowsPlayhead() async throws {
        let source = FakeChunkSource(chunks: 1)
        let transcriber = FakeChunkTranscriber(wordsByChunk: [
            0: [
                Word(start: 0.5, end: 1.5, text: "Hello"),
                Word(start: 3.0, end: 4.0, text: "World"),
            ],
        ])
        let translator = FakeTranslator()
        let (clock, continuation) = AsyncStream<Double>.makeStream()
        let timeline = CaptionTimeline(item: item, source: source, transcriber: transcriber,
                                       translator: translator, clock: clock)
        let task = Task { await timeline.run() }

        continuation.yield(0.0)
        await waitUntil { transcriber.calls == [0] }
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(timeline.current == nil)

        continuation.yield(0.7)
        await waitUntil { timeline.current?.translation == "译:Hello" }
        #expect(timeline.current == Caption(original: "Hello", translation: "译:Hello", isFinal: true))

        continuation.yield(2.0)
        await waitUntil { timeline.current == nil }
        #expect(timeline.current == nil)

        continuation.yield(3.5)
        await waitUntil { timeline.current?.original == "World" }
        #expect(timeline.current?.original == "World")

        continuation.finish()
        await task.value
    }

    @Test("only the playhead chunk loads first; the next chunk prefetches near the chunk end")
    @MainActor
    func prefetchesNextChunkNearEnd() async throws {
        let source = FakeChunkSource(chunks: 5)
        let transcriber = FakeChunkTranscriber(wordsByChunk: [:])
        let (clock, continuation) = AsyncStream<Double>.makeStream()
        let timeline = CaptionTimeline(item: item, source: source, transcriber: transcriber,
                                       translator: nil, clock: clock,
                                       prefetchFraction: 0.7, chunkSeconds: 20, concurrency: 1)
        let task = Task { await timeline.run() }

        continuation.yield(0.0)
        await waitUntil { transcriber.calls == [0] }
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(transcriber.calls == [0])
        #expect(source.requested == [0])

        // 15 s into the 20 s chunk (>= 70%) → next chunk prefetches.
        continuation.yield(15.0)
        await waitUntil { transcriber.calls == [0, 1] }
        #expect(transcriber.calls == [0, 1])
        #expect(source.requested == [0, 1])

        continuation.finish()
        await task.value
    }

    @Test("translation arrives for the current cue and repeated text is translated once")
    @MainActor
    func translationArrivesAndIsCached() async throws {
        let source = FakeChunkSource(chunks: 2, chunkSeconds: 60)
        let transcriber = FakeChunkTranscriber(wordsByChunk: [
            0: [Word(start: 0.5, end: 1.5, text: "Hello")],
            1: [Word(start: 2.5, end: 3.5, text: "Hello")],
        ])
        let translator = FakeTranslator()
        translator.delayNanos = 150_000_000
        let (clock, continuation) = AsyncStream<Double>.makeStream()
        let timeline = CaptionTimeline(item: item, source: source, transcriber: transcriber,
                                       translator: translator, clock: clock,
                                       chunkSeconds: 60)
        let task = Task { await timeline.run() }

        continuation.yield(0.7)
        await waitUntil { timeline.current?.original == "Hello" }
        #expect(timeline.current?.translation == nil)
        await waitUntil { timeline.current?.translation == "译:Hello" }
        #expect(timeline.current == Caption(original: "Hello", translation: "译:Hello", isFinal: true))

        continuation.yield(62.7)
        await waitUntil { timeline.current?.original == "Hello" && timeline.current?.translation == "译:Hello" }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(translator.requested == ["Hello"])
        #expect(source.requested.contains(1))

        continuation.finish()
        await task.value
    }

    @Test("a word in neighbouring chunk overlap is owned once with absolute cue times")
    @MainActor
    func overlapWordIsOwnedByCoreChunk() async throws {
        let source = FakeChunkSource(chunks: 2, chunkSeconds: 60)
        let transcriber = FakeChunkTranscriber(wordsByChunk: [
            0: [Word(start: 60.2, end: 60.6, text: "Boundary")],
            1: [Word(start: 5.2, end: 5.6, text: "Boundary")],
        ])
        let (clock, continuation) = AsyncStream<Double>.makeStream()
        let timeline = CaptionTimeline(item: item, source: source, transcriber: transcriber,
                                       translator: nil, clock: clock,
                                       chunkSeconds: 60)
        let task = Task { await timeline.run() }

        continuation.yield(0.0)
        await waitUntil { transcriber.calls.sorted() == [0, 1] }
        continuation.yield(60.3)
        await waitUntil { timeline.current?.original == "Boundary" }

        #expect(timeline.current == Caption(original: "Boundary", translation: nil, isFinal: true))
        #expect(source.range(at: 0) == ChunkRange(start: 0, end: 65))
        #expect(source.range(at: 1) == ChunkRange(start: 55, end: 120))

        continuation.yield(60.7)
        await waitUntil { timeline.current == nil }
        #expect(timeline.current == nil)

        continuation.finish()
        await task.value
    }

    @Test("jumping far ahead transcribes the chunk at the new playhead")
    @MainActor
    func seekTranscribesTargetChunk() async throws {
        let source = FakeChunkSource(chunks: 20, chunkSeconds: 60)
        let transcriber = FakeChunkTranscriber(wordsByChunk: [
            10: [Word(start: 10.0, end: 11.0, text: "Jumped")],
        ])
        let (clock, continuation) = AsyncStream<Double>.makeStream()
        let timeline = CaptionTimeline(item: item, source: source, transcriber: transcriber,
                                       translator: nil, clock: clock,
                                       chunkSeconds: 60, concurrency: 1)
        let task = Task { await timeline.run() }

        continuation.yield(0.0)
        await waitUntil { transcriber.calls == [0] }

        continuation.yield(605.0)
        await waitUntil { transcriber.calls == [0, 10] }
        await waitUntil { timeline.current?.original == "Jumped" }
        #expect(timeline.current == Caption(original: "Jumped", translation: nil, isFinal: true))
        #expect(transcriber.calls == [0, 10])
        #expect(!transcriber.calls.contains(5))

        continuation.finish()
        await task.value
    }

    @MainActor
    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

@Suite("TimestampedTranscriber parsing")
struct TimestampedTranscriberParsingTests {
    @Test("parses words relative to the chunk")
    func parsesWords() throws {
        let json = #"{"duration":5.73,"text":"Hello world","words":[{"start":0.08,"end":0.4,"word":"Hello"},{"start":0.5,"end":0.9,"word":"world"}]}"#
        let words = try TimestampedTranscriber.parseWords(from: Data(json.utf8))
        #expect(words == [
            Word(start: 0.08, end: 0.4, text: "Hello"),
            Word(start: 0.5, end: 0.9, text: "world"),
        ])
    }

    @Test("falls back to a single word when words are missing")
    func fallsBackToTextAndDuration() throws {
        let json = #"{"duration":5.73,"text":"Hello world"}"#
        let words = try TimestampedTranscriber.parseWords(from: Data(json.utf8))
        #expect(words == [Word(start: 0, end: 5.73, text: "Hello world")])
    }

    @Test("returns no words for empty text")
    func emptyTextYieldsNoWords() throws {
        let json = #"{"duration":0,"text":""}"#
        #expect(try TimestampedTranscriber.parseWords(from: Data(json.utf8)).isEmpty)
    }

    @Test("detects an unsegmented Japanese chunk so it can retry with language=ja")
    func detectsUnsegmentedJapanese() {
        let ja = [Word(start: 0.08, end: 7.28, text: "もう間に合わないよ。ちょっと待って。")]
        #expect(TimestampedTranscriber.looksLikeUnsegmentedJapanese(ja))
        let paused = [
            Word(start: 0.08, end: 3.0, text: "もう間に合わないよ。"),
            Word(start: 3.5, end: 7.0, text: "ちょっと待って。"),
        ]
        #expect(TimestampedTranscriber.looksLikeUnsegmentedJapanese(paused))
        let tokenized = [
            Word(start: 0.08, end: 0.24, text: "もう"),
            Word(start: 0.24, end: 0.32, text: "間"),
        ]
        #expect(!TimestampedTranscriber.looksLikeUnsegmentedJapanese(tokenized))
        let short = [Word(start: 0.1, end: 1.2, text: "ありがとうございます")]
        #expect(!TimestampedTranscriber.looksLikeUnsegmentedJapanese(short))
        let zh = [Word(start: 0.08, end: 4.48, text: "等一下,让我想一想。")]
        #expect(!TimestampedTranscriber.looksLikeUnsegmentedJapanese(zh))
        let en = [Word(start: 0, end: 2, text: "Hold on.")]
        #expect(!TimestampedTranscriber.looksLikeUnsegmentedJapanese(en))
    }
}
