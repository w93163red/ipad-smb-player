import Foundation
import AetherEngine
import AetherEngineSMB
import Observation

/// Thin, deep wrapper around AetherEngine: the app's only playback surface.
/// Status is mirrored from the engine, time lives on `engine.clock`.
@MainActor
@Observable
final class Player {
    enum Status: Equatable {
        case idle, loading, playing, paused, ended, error(String)
    }

    private(set) var status: Status = .idle
    private(set) var current: VideoItem?
    private(set) var rate: Double = 1.0

    let engine: AetherEngine

    init(engine: AetherEngine) {
        self.engine = engine
        engine.nativeAudioSessionActivationEnabled = true
    }

    /// Loads SMB items through an engine-owned byte reader, or direct URL items
    /// through the engine's URL loader.
    func load(_ item: VideoItem, startPosition: Double? = nil) async throws {
        current = item
        status = .loading
        let options = LoadOptions()
        do {
            if let endpoint = item.endpoint {
                let connection = try await SMBConnection.connect(
                    server: endpoint.server,
                    share: endpoint.share,
                    path: item.path,
                    user: endpoint.username,
                    password: endpoint.password,
                    domain: endpoint.domain
                )
                let reader = SMBIOReader(source: connection, discImageProbeEnabled: false)
                try await engine.load(
                    source: .custom(reader, formatHint: "mp4"),
                    startPosition: startPosition,
                    options: options
                )
            } else if let url = item.url {
                try await engine.load(url: url, startPosition: startPosition, options: options)
            } else {
                throw URLError(.badURL)
            }
            status = .playing
            observeState()
        } catch {
            status = .error(String(describing: error))
            throw error
        }
    }

    func play() { engine.play() }
    func pause() { engine.pause() }
    func stop() {
        observationTask?.cancel()
        observationTask = nil
        engine.stop()
        current = nil
        status = .idle
    }
    func seek(to seconds: Double) async { await engine.seek(to: seconds) }
    func setRate(_ value: Double) { rate = value; engine.setRate(Float(value)) }

    private var observationTask: Task<Void, Never>?
    private func observeState() {
        guard observationTask == nil else { return }
        let engine = self.engine
        observationTask = Task { [weak self] in
            for await state in engine.$state.values {
                guard let self else { return }
                switch state {
                case .idle: self.status = .idle
                case .loading: self.status = .loading
                case .playing: self.status = .playing
                case .paused: self.status = .paused
                case .seeking: break
                case .ended: self.status = .ended
                case .error(let message): self.status = .error(message)
                }
            }
        }
    }
}
