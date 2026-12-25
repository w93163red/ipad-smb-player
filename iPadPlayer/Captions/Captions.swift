import Foundation

/// One currently displayed caption. The overlay renders `original` and,
/// once available, the Chinese `translation`.
struct Caption: Equatable, Sendable {
    var original: String
    var translation: String?
    var isFinal: Bool
}

/// Port for text translation into the target language.
protocol Translator: Sendable {
    func translate(_ text: String) async throws -> String
    /// Translate several cues in one round trip (numbered lines).
    func translateBatch(_ texts: [String]) async throws -> [String]
}

extension Translator {
    /// Default: one request per line, in order.
    func translateBatch(_ texts: [String]) async throws -> [String] {
        var out: [String] = []
        for text in texts { out.append(try await translate(text)) }
        return out
    }
}
