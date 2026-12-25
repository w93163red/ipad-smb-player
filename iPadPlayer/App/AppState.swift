import Foundation
import Observation
import AetherEngine

/// Composition root: owns settings and the active playback session.
/// Views talk to this; it wires the real adapters.
@MainActor
@Observable
final class AppState {
    let settings = AppSettings()
    let thumbnailProvider = ThumbnailProvider()
    var listingError: String?
    var activeSession: PlaybackSession?

    func list(path: String) async throws -> [LibraryEntry] {
        guard let library = settings.makeLibrary() else {
            throw LibraryError.notConfigured
        }
        return try await library.list(path)
    }

    func open(_ item: VideoItem) async {
        do {
            let engine = try AetherEngine()
            let player = Player(engine: engine)
            var timeline: CaptionTimeline?
            let extractor = AudioExtractor(item: item)
            let transcriber = settings.makeChunkTranscriber()
            if await EmbeddedSubtitles.hasTrack(in: extractor.asset) {
                do {
                    let cues = try await EmbeddedSubtitles.cues(in: extractor.asset)
                    timeline = CaptionTimeline(
                        item: item,
                        source: extractor,
                        transcriber: transcriber,
                        translator: settings.makeTranslator(),
                        clock: Self.clockStream(of: player),
                        prebuiltCues: cues
                    )
                } catch {
                    print("[AppState] embedded subtitle extraction failed: \(error)")
                }
            }
            if timeline == nil, let transcriber {
                timeline = CaptionTimeline(
                    item: item,
                    source: extractor,
                    transcriber: transcriber,
                    translator: settings.makeTranslator(),
                    clock: Self.clockStream(of: player)
                )
            }
            activeSession?.end()
            let session = PlaybackSession(item: item, player: player, timeline: timeline)
            activeSession = session
            try await player.load(item)
            session.startCaptionsIfNeeded()
        } catch {
            listingError = "打开失败：\(error)"
            activeSession?.end()
            activeSession = nil
        }
    }

    func closeSession() {
        activeSession?.end()
        activeSession = nil
    }

    /// Bridges the engine's ~10 Hz playhead clock into an AsyncStream.
    private static func clockStream(of player: Player) -> AsyncStream<Double> {
        let publisher = player.engine.clock.$currentTime
        return AsyncStream<Double> { continuation in
            let task = Task {
                for await time in publisher.values {
                    continuation.yield(time)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

@MainActor
final class PlaybackSession {
    let item: VideoItem
    let player: Player
    let timeline: CaptionTimeline?
    private var captionTask: Task<Void, Never>?

    init(item: VideoItem, player: Player, timeline: CaptionTimeline?) {
        self.item = item
        self.player = player
        self.timeline = timeline
    }

    func startCaptionsIfNeeded() {
        guard let timeline else { return }
        captionTask = Task { await timeline.run() }
    }

    func end() {
        captionTask?.cancel()
        player.stop()
    }
}
