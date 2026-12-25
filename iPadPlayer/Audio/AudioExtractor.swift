import AVFoundation
import Foundation

/// Reads a remote MP4's AAC audio track and exposes it as fixed-length 16 kHz
/// mono Int16 chunks. Video codec (AV1 / H.264) is never touched: only the
/// audio track is read and decoded to PCM.
///
/// SMB items go through `SMBAssetProxy` (custom `ipsmb://` scheme backed by
/// `SMBConnection`); direct URLs keep the HTTP-headers `AVURLAsset` path.
final class AudioExtractor: AudioChunkSource, @unchecked Sendable {
    enum AudioExtractorError: Error {
        case noAudioTrack
        case readerFailed
    }

    private static let sampleRate = 16_000
    private static let timescale: CMTimeScale = 16_000

    private static let outputSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
    ]

    private let backingAsset: AVURLAsset
    private let proxy: SMBAssetProxy?
    private let chunkSeconds: Double
    private let overlapSeconds: Double

    init(item: VideoItem, headers: [String: String] = [:],
         chunkSeconds: Double = 20, overlapSeconds: Double = 5) {
        self.chunkSeconds = chunkSeconds
        self.overlapSeconds = overlapSeconds
        if let endpoint = item.endpoint {
            let proxy = SMBAssetProxy()
            let url = proxy.register(endpoint: endpoint, path: item.path)
            let asset = AVURLAsset(url: url)
            asset.resourceLoader.setDelegate(proxy, queue: proxy.queue)
            self.proxy = proxy
            self.backingAsset = asset
        } else if let url = item.url {
            self.proxy = nil
            self.backingAsset = AVURLAsset(url: url,
                                    options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        } else {
            self.proxy = nil
            self.backingAsset = AVURLAsset(url: URL(string: "about:blank")!)
        }
    }

    var asset: AVURLAsset { backingAsset }

    deinit {
        proxy?.close()
    }

    var chunkCount: Int {
        get async {
            guard let duration = try? await backingAsset.load(.duration) else { return 0 }
            let seconds = CMTimeGetSeconds(duration)
            guard seconds.isFinite, seconds > 0 else { return 0 }
            return Int(ceil(seconds / chunkSeconds))
        }
    }

    func range(at index: Int) -> ChunkRange {
        let duration = CMTimeGetSeconds(backingAsset.duration)
        let start = max(0, Double(index) * chunkSeconds - overlapSeconds)
        let end = min(duration, Double(index + 1) * chunkSeconds + overlapSeconds)
        return ChunkRange(start: start, end: end)
    }

    func samples(at index: Int) async throws -> [Int16] {
        let tracks = try await backingAsset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else { throw AudioExtractorError.noAudioTrack }

        let reader = try AVAssetReader(asset: backingAsset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: Self.outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AudioExtractorError.readerFailed }
        reader.add(output)

        let range = range(at: index)
        let start = CMTime(seconds: range.start, preferredTimescale: Self.timescale)
        let duration = CMTime(seconds: range.end - range.start, preferredTimescale: Self.timescale)
        reader.timeRange = CMTimeRange(start: start, duration: duration)

        guard reader.startReading() else { throw AudioExtractorError.readerFailed }

        let limit = Int(((range.end - range.start) * Double(Self.sampleRate)).rounded())
        var samples: [Int16] = []
        samples.reserveCapacity(limit)

        while samples.count < limit, let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let count = length / MemoryLayout<Int16>.size
            guard count > 0 else { continue }
            var chunk = [Int16](repeating: 0, count: count)
            let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0,
                                                  dataLength: length, destination: base)
            }
            guard status == kCMBlockBufferNoErr else { throw AudioExtractorError.readerFailed }
            samples.append(contentsOf: chunk)
        }

        if reader.status == .failed { throw AudioExtractorError.readerFailed }
        reader.cancelReading()

        if samples.count > limit {
            samples.removeLast(samples.count - limit)
        }
        print("[AudioEx] chunk \(index) range=\(range) samples=\(samples.count) readerStatus=\(reader.status.rawValue)")
        return samples
    }
}
