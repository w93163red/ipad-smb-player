import Foundation

/// A recognized word with timestamps relative to the start of its audio chunk.
struct Word: Equatable, Sendable {
    var start: Double
    var end: Double
    var text: String
}

/// A subtitle line on the video timeline (seconds from the start of the video).
struct Cue: Equatable, Sendable {
    var start: Double
    var end: Double
    var text: String
}

struct ChunkRange: Equatable, Sendable {
    var start: Double
    var end: Double
}

/// Transcribes one 16 kHz mono Int16 audio chunk into timestamped words.
protocol ChunkTranscriber: Sendable {
    func transcribe(_ samples: [Int16]) async throws -> [Word]
}

/// Supplies a video's audio as fixed-length 16 kHz mono Int16 chunks.
protocol AudioChunkSource: Sendable {
    var chunkCount: Int { get async }
    func range(at index: Int) -> ChunkRange
    func samples(at index: Int) async throws -> [Int16]
}
