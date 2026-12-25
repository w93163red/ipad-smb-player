import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import iPadPlayer

@Suite("EmbeddedSubtitles")
struct EmbeddedSubtitlesTests {
    @Test("reads text samples, preserves timing, and strips markup")
    func readsSyntheticSubtitleTrack() async throws {
        let url = try await Self.writeSubtitles([
            (0.0, 1.0, "Hello."),
            (1.0, 2.0, "<i>World</i>"),
            (2.0, 3.0, "{\\an8}Ready"),
        ])
        defer { try? FileManager.default.removeItem(at: url) }

        let asset = AVURLAsset(url: url)
        #expect(await EmbeddedSubtitles.hasTrack(in: asset))

        let cues = try await EmbeddedSubtitles.cues(in: asset)
        #expect(cues.count == 3)
        if cues.count == 3 {
            #expect(cues[0].start == 0.0)
            #expect(cues[0].end == 1.0)
            #expect(cues[0].text == "Hello.")
            #expect(cues[1].text == "World")
            #expect(cues[2].text == "Ready")
            #expect(cues.map(\.start) == [0.0, 1.0, 2.0])
        }
    }

    private static func writeSubtitles(_ samples: [(Double, Double, String)]) async throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("embedded-subtitles-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let format = try Self.subtitleFormatDescription()
        let input = AVAssetWriterInput(mediaType: .subtitle, outputSettings: nil,
                                      sourceFormatHint: format)
        guard writer.canAdd(input) else { throw TestError.cannotAddInput }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? TestError.writerFailed }
        writer.startSession(atSourceTime: .zero)

        let timescale: CMTimeScale = 1_000
        for (start, end, text) in samples {
            let timing = CMSampleTimingInfo(
                duration: CMTime(seconds: end - start, preferredTimescale: timescale),
                presentationTimeStamp: CMTime(seconds: start, preferredTimescale: timescale),
                decodeTimeStamp: .invalid
            )
            let sample = try Self.sample(text: text, format: format, timing: timing)
            guard input.append(sample) else { throw writer.error ?? TestError.appendFailed }
        }

        writer.endSession(atSourceTime: CMTime(seconds: 3, preferredTimescale: timescale))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? TestError.writerFailed }
        return url
    }

    private static func subtitleFormatDescription() throws -> CMFormatDescription {
        let description: [UInt8] = [
            0x00, 0x00, 0x00, 0x3C, 0x74, 0x65, 0x78, 0x74,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00,
        ]
        var format: CMFormatDescription?
        let status = description.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
                allocator: kCFAllocatorDefault,
                bigEndianTextDescriptionData: base,
                size: description.count,
                flavor: nil,
                mediaType: kCMMediaType_Subtitle,
                formatDescriptionOut: &format
            )
        }
        guard status == noErr, let format else { throw TestError.formatDescriptionFailed }
        return format
    }

    private static func sample(text: String, format: CMFormatDescription,
                               timing: CMSampleTimingInfo) throws -> CMSampleBuffer {
        let textData = Data(text.utf8)
        var data = Data(count: MemoryLayout<UInt16>.size + textData.count + 1)
        data[0] = UInt8((textData.count >> 8) & 0xff)
        data[1] = UInt8(textData.count & 0xff)
        data.replaceSubrange(2..<(2 + textData.count), with: textData)
        data[data.count - 1] = 0

        var block: CMBlockBuffer?
        let blockStatus = data.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: data.count,
                blockAllocator: nil,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: data.count,
                flags: 0,
                blockBufferOut: &block
            )
        }
        guard blockStatus == noErr, let block else { throw TestError.sampleFailed }
        let fillStatus = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard fillStatus == noErr else { throw TestError.sampleFailed }

        var sampleBuffer: CMSampleBuffer?
        let length = CMBlockBufferGetDataLength(block)
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: [timing],
            sampleSizeEntryCount: 1,
            sampleSizeArray: [length],
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else { throw TestError.sampleFailed }
        return sampleBuffer
    }

    private enum TestError: Error {
        case cannotAddInput
        case formatDescriptionFailed
        case writerFailed
        case appendFailed
        case sampleFailed
    }
}
