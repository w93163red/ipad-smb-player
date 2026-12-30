import Foundation
import Observation
import AetherEngine

/// Composition root: owns settings and the active playback session.
/// Views talk to this; it wires the real adapters.
@MainActor
@Observable
final class AppState {
    let settings = AppSettings()
    let progressStore: WatchProgressStore
    let thumbnailProvider: ThumbnailProvider
    private let libraryOverride: (any Library)?
    var listingError: String?
    var activeSession: PlaybackSession?

    init() {
        let progressStore = WatchProgressStore()
        self.progressStore = progressStore
        self.thumbnailProvider = ThumbnailProvider(progressStore: progressStore)
        self.libraryOverride = ProcessInfo.processInfo.arguments.contains("--ui-test-library")
            ? UITestLibrary()
            : nil
    }

    func list(path: String) async throws -> [LibraryEntry] {
        if let libraryOverride {
            return try await libraryOverride.list(path)
        }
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
            let sidecarCues = await SidecarSubtitles.cues(for: item)
            if !sidecarCues.isEmpty {
                timeline = CaptionTimeline(
                    item: item,
                    source: extractor,
                    transcriber: transcriber,
                    translator: settings.makeTranslator(),
                    clock: Self.clockStream(of: player),
                    prebuiltCues: sidecarCues
                )
            }
            if timeline == nil, await EmbeddedSubtitles.hasTrack(in: extractor.asset) {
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
            let session = PlaybackSession(item: item, player: player,
                                          timeline: timeline,
                                          progressStore: progressStore)
            activeSession = session
            let progress = progressStore.progress(for: item)
            let startPosition = WatchProgressPolicy.resumePosition(
                position: progress?.position,
                duration: progress?.duration ?? 0
            )
            try await player.load(item, startPosition: startPosition)
            session.startCaptionsIfNeeded()
            session.startProgressTrackingIfNeeded()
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
    private let progressStore: WatchProgressStore
    private var captionTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?

    init(item: VideoItem,
         player: Player,
         timeline: CaptionTimeline?,
         progressStore: WatchProgressStore) {
        self.item = item
        self.player = player
        self.timeline = timeline
        self.progressStore = progressStore
    }

    func startCaptionsIfNeeded() {
        guard let timeline else { return }
        captionTask = Task { await timeline.run() }
    }

    func startProgressTrackingIfNeeded() {
        guard progressTask == nil else { return }
        progressTask = Task { [weak self] in
            guard let self else { return }
            for await time in self.player.engine.clock.$currentTime.values {
                guard !Task.isCancelled else { return }
                self.progressStore.record(
                    item: self.item,
                    position: time,
                    duration: self.player.engine.duration
                )
            }
        }
    }

    func end() {
        captionTask?.cancel()
        progressTask?.cancel()
        progressStore.record(
            item: item,
            position: player.engine.clock.currentTime,
            duration: player.engine.duration,
            force: true
        )
        player.stop()
    }
}
