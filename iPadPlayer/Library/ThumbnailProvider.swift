import AVFoundation
import CryptoKit
import UIKit

/// Generates and caches video thumbnails, with at most two AVFoundation
/// generators running at once.
actor ThumbnailProvider {
    private static let maximumConcurrentGenerations = 2

    private var activeGenerations = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func thumbnail(for item: VideoItem) async -> UIImage? {
        guard let cacheURL = try? cacheFileURL(for: item) else { return nil }
        if let cached = UIImage(contentsOfFile: cacheURL.path) {
            return cached
        }

        await acquireGenerationSlot()
        defer { releaseGenerationSlot() }

        guard !Task.isCancelled else { return nil }
        // Another card may have generated the same thumbnail while this one waited.
        if let cached = UIImage(contentsOfFile: cacheURL.path) {
            return cached
        }

        guard let image = await generateThumbnail(for: item),
              let data = image.jpegData(compressionQuality: 0.7) else {
            return nil
        }
        try? data.write(to: cacheURL, options: .atomic)
        return image
    }

    private func generateThumbnail(for item: VideoItem) async -> UIImage? {
        let asset: AVURLAsset
        let proxy: SMBAssetProxy?

        if let endpoint = item.endpoint {
            let smbProxy = SMBAssetProxy()
            let url = smbProxy.register(endpoint: endpoint, path: item.path)
            let smbAsset = AVURLAsset(url: url)
            smbAsset.resourceLoader.setDelegate(smbProxy, queue: smbProxy.queue)
            asset = smbAsset
            proxy = smbProxy
        } else if let url = item.url {
            asset = AVURLAsset(url: url)
            proxy = nil
        } else {
            return nil
        }
        defer { proxy?.close() }

        let duration = try? await asset.load(.duration)
        let durationSeconds = duration.map { CMTimeGetSeconds($0) } ?? 0
        let frameSeconds: Double
        if durationSeconds.isFinite && durationSeconds > 0 {
            frameSeconds = min(durationSeconds * 0.1, 5)
        } else {
            frameSeconds = 5
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        generator.maximumSize = CGSize(width: 640, height: 360)

        let time = CMTime(seconds: frameSeconds, preferredTimescale: 600)
        return await withCheckedContinuation { continuation in
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) {
                _, cgImage, _, result, _ in
                guard result == .succeeded, let cgImage else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: UIImage(cgImage: cgImage))
            }
        }
    }

    private func cacheFileURL(for item: VideoItem) throws -> URL {
        let fileManager = FileManager.default
        let applicationSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = applicationSupport.appendingPathComponent("Thumbnails", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let size = item.sizeBytes.map { String($0) } ?? "unknown-size"
        let modifiedAt = item.modifiedAt.map { String($0.timeIntervalSince1970) } ?? "unknown-date"
        let identity = "\(item.path)\u{1F}\(size)\u{1F}\(modifiedAt)"
        let digest = SHA256.hash(data: Data(identity.utf8))
        let filename = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(filename).appendingPathExtension("jpeg")
    }

    private func acquireGenerationSlot() async {
        if activeGenerations < Self.maximumConcurrentGenerations {
            activeGenerations += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func releaseGenerationSlot() {
        if waiters.isEmpty {
            activeGenerations -= 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}
