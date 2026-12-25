import Foundation
import Observation

/// Pre-transcribes audio chunks ahead of the playhead and exposes the cue
/// under the playhead as `current`. The clock drives everything: each tick
/// schedules chunk transcription within the lookahead window, and chunk
/// completions merge cues and kick off cached translations.
@MainActor
@Observable
final class CaptionTimeline {
    private(set) var current: Caption?
    /// Round-trip time of the most recent chunk transcription request (seconds).
    private(set) var lastTranscribeLatency: Double?
    /// Round-trip time of the most recent successful translation request (seconds).
    private(set) var lastTranslationLatency: Double?
    /// Short reason the most recent translation request failed; nil once one succeeds.
    private(set) var lastTranslationError: String?
    /// End time of the furthest cue built so far; > playhead means captions are ready ahead.
    private(set) var readyUntil: Double = 0

    private let item: VideoItem
    private let source: any AudioChunkSource
    private let transcriber: (any ChunkTranscriber)?
    private let translator: (any Translator)?
    private let clock: AsyncStream<Double>
    private let prefetchFraction: Double
    private let chunkSeconds: Double
    private let concurrency: Int

    private var chunkCount = 0
    private var completed: Set<Int> = []
    private var inFlight: [Int: Task<Void, Never>] = [:]
    private var cues: [Cue] = []
    private var translations: [String: String] = [:]
    private var translating: Set<String> = []
    private var pendingTranslationBatches: [[String]] = []
    private var activeTranslations = 0
    private let translationConcurrency = 1
    private var prebuiltTranslationRequests: Set<String> = []
    private var translationTasks: [Task<Void, Never>] = []
    private var lastTick: Double?
    private var prebuiltCues: [Cue]?

    init(item: VideoItem,
         source: any AudioChunkSource,
         transcriber: (any ChunkTranscriber)?,
         translator: (any Translator)?,
         clock: AsyncStream<Double>,
         prefetchFraction: Double = 0.7,
         chunkSeconds: Double = 20,
         concurrency: Int = 5,
         prebuiltCues: [Cue]? = nil) {
        self.item = item
        self.source = source
        self.transcriber = transcriber
        self.translator = translator
        self.clock = clock
        self.prefetchFraction = prefetchFraction
        self.chunkSeconds = chunkSeconds
        self.concurrency = concurrency
        if let prebuiltCues, !prebuiltCues.isEmpty {
            self.prebuiltCues = prebuiltCues
        }
    }

    func run() async {
        defer { cancelAll() }
        if let prebuiltCues {
            cues = prebuiltCues.sorted { $0.start < $1.start }
            readyUntil = cues.map(\.end).max() ?? 0
            for await t in clock {
                if Task.isCancelled { break }
                lastTick = t
                applyCurrent(at: t)
            }
            return
        }

        chunkCount = await source.chunkCount
        for await t in clock {
            if Task.isCancelled { break }
            lastTick = t
            await schedule(upTo: t)
            applyCurrent(at: t)
        }
    }

    /// Schedules the playhead's chunk, plus the next one once the playhead is
    /// in the last stretch of the current chunk. In-flight chunks outside the
    /// window are cancelled so rapid seeking cannot pile up work.
    private func schedule(upTo t: Double) async {
        guard chunkCount > 0 else { return }
        let first = min(max(Int(t / chunkSeconds), 0), chunkCount - 1)
        let within = t - Double(first) * chunkSeconds
        let last = within >= chunkSeconds * prefetchFraction
            ? min(first + 1, chunkCount - 1)
            : first

        let window: Set<Int> = [first, last]
        for (index, task) in inFlight where !window.contains(index) {
            task.cancel()
            inFlight[index] = nil
        }

        for index in first...last {
            guard inFlight.count < concurrency else { break }
            guard !completed.contains(index), inFlight[index] == nil else { continue }
            inFlight[index] = Task { [weak self] in
                await self?.transcribeChunk(index)
            }
            await Task.yield()
        }
    }

    private func transcribeChunk(_ index: Int) async {
        defer { inFlight[index] = nil }
        do {
            let samples = try await source.samples(at: index)
            guard !Task.isCancelled else { return }
            guard let transcriber else { return }
            let started = Date()
            let words = try await transcriber.transcribe(samples)
            guard !Task.isCancelled else { return }
            lastTranscribeLatency = Date().timeIntervalSince(started)
            completed.insert(index)
            let r = source.range(at: index)
            print("[Timeline] chunk \(index) range=\(r) words=\(words.count)")
            let coreStart = Double(index) * chunkSeconds
            let coreEnd = Double(index + 1) * chunkSeconds
            let keptWords = words.filter { word in
                let absStart = r.start + word.start
                let absEnd = r.start + word.end
                let midpoint = (absStart + absEnd) / 2
                return midpoint >= coreStart && midpoint < coreEnd
            }
            let built = CueBuilder().build(from: keptWords, chunkStart: r.start)
            print("[Timeline] chunk \(index) kept=\(keptWords.count) cues=\(built.count) first=\(built.first.map { "\($0.start)-\($0.end) \($0.text)" } ?? "-")")
            merge(built)
            if let last = built.last { readyUntil = max(readyUntil, last.end) }
            scheduleTranslations(for: built)
            if let lastTick { applyCurrent(at: lastTick) }
        } catch {
            print("[Timeline] chunk \(index) failed: \(error)")
        }
    }

    private func merge(_ built: [Cue]) {
        guard !built.isEmpty else { return }
        cues.append(contentsOf: built)
        cues.sort { $0.start < $1.start }
    }

    /// One translation request per chunk: all new cue texts of the chunk go
    /// out together as numbered lines (llama.cpp has a single slot; per-cue
    /// requests queued up and timed out).
    private func scheduleTranslations(for built: [Cue]) {
        guard let translator else { return }
        var texts: [String] = []
        for cue in built {
            let text = cue.text
            guard translations[text] == nil, !translating.contains(text), !texts.contains(text) else { continue }
            texts.append(text)
        }
        guard !texts.isEmpty else { return }
        for text in texts { translating.insert(text) }
        pendingTranslationBatches.append(texts)
        pumpTranslations(translator: translator)
    }

    private func scheduleTranslation(_ text: String, translator: any Translator) {
        guard translations[text] == nil, !translating.contains(text) else { return }
        translating.insert(text)
        pendingTranslationBatches.append([text])
        pumpTranslations(translator: translator)
    }

    /// Serializes translation requests.
    private func pumpTranslations(translator: any Translator) {
        while activeTranslations < translationConcurrency, !pendingTranslationBatches.isEmpty {
            let batch = pendingTranslationBatches.removeFirst()
            activeTranslations += 1
            translationTasks.append(Task { [weak self] in
                let started = Date()
                var results: [String] = []
                var failure: String?
                do {
                    results = try await translator.translateBatch(batch)
                } catch {
                    failure = (error as? TranslatorError)?.shortDescription ?? "\(error)"
                    print("[Timeline] translate failed: \(error)")
                }
                guard let self else { return }
                self.activeTranslations -= 1
                self.lastTranslationError = failure
                if failure == nil {
                    self.lastTranslationLatency = Date().timeIntervalSince(started)
                }
                for (index, text) in batch.enumerated() {
                    self.translating.remove(text)
                    if index < results.count, !results[index].isEmpty, !Task.isCancelled {
                        self.translations[text] = results[index]
                    }
                }
                if let lastTick = self.lastTick { self.applyCurrent(at: lastTick) }
                self.pumpTranslations(translator: translator)
            })
        }
    }

    /// Caption for `time` from the already-transcribed cache, or nil when the
    /// time falls in an untranscribed chunk or a gap. Used for scrub previews.
    func cachedCaption(at time: Double) -> Caption? {
        guard let cue = cues.first(where: { $0.start <= time && time < $0.end }) else { return nil }
        return Caption(original: cue.text, translation: translations[cue.text], isFinal: true)
    }

    private func applyCurrent(at t: Double) {
        guard let cue = cues.first(where: { $0.start <= t && t < $0.end }) else {
            if current != nil { current = nil }
            return
        }
        if prebuiltCues != nil, let translator, translations[cue.text] == nil,
           !prebuiltTranslationRequests.contains(cue.text) {
            prebuiltTranslationRequests.insert(cue.text)
            scheduleTranslation(cue.text, translator: translator)
        }
        let caption = Caption(original: cue.text, translation: translations[cue.text], isFinal: true)
        if current != caption {
            print("[Timeline] current@\(t) -> \(caption.original)")
            current = caption
        }
    }

    private func cancelAll() {
        for task in inFlight.values { task.cancel() }
        inFlight = [:]
        for task in translationTasks { task.cancel() }
        translationTasks = []
        pendingTranslationBatches = []
        translating = []
        activeTranslations = 0
    }
}
