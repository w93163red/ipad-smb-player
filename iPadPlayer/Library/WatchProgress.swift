import Foundation

extension VideoItem {
    /// Stable key for playback history across launches.
    var progressID: String {
        if let endpoint {
            return [
                "smb",
                endpoint.server.absoluteString,
                endpoint.share,
                path,
            ].joined(separator: "\u{1F}")
        }
        if let url {
            return ["url", url.absoluteString].joined(separator: "\u{1F}")
        }
        return ["path", path].joined(separator: "\u{1F}")
    }
}

struct WatchProgress: Codable, Equatable, Sendable {
    var position: Double
    var duration: Double
    var updatedAt: Date
}

enum WatchProgressPolicy {
    static let minimumResumePosition: Double = 1

    /// Preview frame: last watched position when known, midpoint for unseen videos.
    static func thumbnailTime(position: Double?, duration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        if let position, position.isFinite, position > 0 {
            return min(max(position, 0), max(duration - 0.5, 0))
        }
        return duration / 2
    }

    /// Resume from the saved position unless it is still at the start or already finished.
    static func resumePosition(position: Double?, duration: Double) -> Double? {
        guard let position, position.isFinite, position > minimumResumePosition else {
            return nil
        }
        guard duration.isFinite, duration > 0 else { return position }
        let completionWindow = max(2, min(30, duration * 0.02))
        guard position < duration - completionWindow else { return nil }
        return position
    }
}

@MainActor
final class WatchProgressStore {
    private struct Payload: Codable {
        var items: [String: WatchProgress]
    }

    private let fileURL: URL
    private var items: [String: WatchProgress]
    private var lastPersistAt: [String: Date] = [:]
    private let persistInterval: TimeInterval = 5

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.items = Self.load(from: self.fileURL)
    }

    func progress(for item: VideoItem) -> WatchProgress? {
        items[item.progressID]
    }

    func record(item: VideoItem,
                position: Double,
                duration: Double,
                now: Date = Date(),
                force: Bool = false) {
        guard position.isFinite, duration.isFinite, duration > 0,
              position > WatchProgressPolicy.minimumResumePosition else { return }
        let clamped = min(max(position, 0), duration)
        let key = item.progressID
        items[key] = WatchProgress(position: clamped, duration: duration, updatedAt: now)
        let shouldPersist = force
            || lastPersistAt[key].map { now.timeIntervalSince($0) >= persistInterval } ?? true
        if shouldPersist {
            persist()
            lastPersistAt[key] = now
        }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(Payload(items: items))
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("[WatchProgress] persist failed: \(error)")
        }
    }

    private static func load(from url: URL) -> [String: WatchProgress] {
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return [:]
        }
        return payload.items
    }

    private static func defaultFileURL() -> URL {
        let fileManager = FileManager.default
        let base = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("PlaybackProgress", isDirectory: true)
            .appendingPathComponent("progress.json")
    }
}
