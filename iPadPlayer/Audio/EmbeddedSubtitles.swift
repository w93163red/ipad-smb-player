import AVFoundation
import Foundation

enum EmbeddedSubtitles {
    static func hasTrack(in asset: AVURLAsset) async -> Bool {
        do {
            let tracks = try await asset.loadTracks(withMediaType: .subtitle)
            return !tracks.isEmpty
        } catch {
            print("[EmbeddedSubtitles] track probe failed: \(error)")
            return false
        }
    }

    static func cues(in asset: AVURLAsset) async throws -> [Cue] {
        let tracks = try await asset.loadTracks(withMediaType: .subtitle)
        guard let track = tracks.first else { return [] }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { throw SubtitleError.readerFailed }
        reader.add(output)

        guard reader.startReading() else { throw SubtitleError.readerFailed }

        var parsed: [Cue] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 2 else { continue }
            var bytes = [UInt8](repeating: 0, count: length)
            let status = bytes.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0,
                                                  dataLength: length, destination: base)
            }
            guard status == kCMBlockBufferNoErr else { continue }

            let textLength = Int(bytes[0]) << 8 | Int(bytes[1])
            let upper = min(2 + textLength, bytes.count)
            let data = Data(bytes[2..<upper])
            let cleaned = clean(String(decoding: data, as: UTF8.self))
            guard !cleaned.isEmpty else { continue }

            var timing = CMSampleTimingInfo()
            CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
            let start = CMTimeGetSeconds(timing.presentationTimeStamp)
            let duration = CMTimeGetSeconds(timing.duration)
            guard start.isFinite, duration.isFinite else { continue }
            parsed.append(Cue(start: start, end: start + duration, text: cleaned))
        }

        if reader.status == .failed { throw SubtitleError.readerFailed }
        reader.cancelReading()
        return parsed.sorted { $0.start < $1.start }
    }

    private static func clean(_ text: String) -> String {
        var result = text
        while let range = result.range(of: "<[^>]*>", options: .regularExpression) {
            result.removeSubrange(range)
        }
        while let range = result.range(of: "\\{[^}]*\\}", options: .regularExpression) {
            result.removeSubrange(range)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum SubtitleError: Error {
        case readerFailed
    }
}
