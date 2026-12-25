import Foundation

/// Batch ASR over an OpenAI-compatible `/v1/audio/transcriptions` endpoint
/// configured for word timestamps. One request per 60 s audio chunk; returns
/// words timed relative to the start of that chunk.
struct TimestampedTranscriber: ChunkTranscriber {
    var endpoint: URL
    var model: String
    /// Optional language hint (e.g. `ja`, `en`); empty lets the server detect.
    var language: String = ""
    var timeout: TimeInterval = 20

    func transcribe(_ samples: [Int16]) async throws -> [Word] {
        let wav = Self.makeWAV(from: samples)
        let data = try await Self.post(endpoint: endpoint, model: model, wav: wav, language: language, timeout: timeout)
        var words = try Self.parseWords(from: data)
        // Without a language hint Cohere's Japanese output collapses to one
        // word per chunk; asking again with `language=ja` yields token-level
        // timestamps (Chinese stays one word either way).
        if language.isEmpty, Self.looksLikeUnsegmentedJapanese(words) {
            let retry = try await Self.post(endpoint: endpoint, model: model, wav: wav, language: "ja", timeout: timeout)
            let jaWords = try Self.parseWords(from: retry)
            if jaWords.count > words.count { words = jaWords }
        }
        print("[ASR] bytes=\(wav.count) parsedWords=\(words.count) first=\(words.first?.text ?? "-")")
        return words
    }

    /// One word holding a whole chunk of kana-bearing text.
    static func looksLikeUnsegmentedJapanese(_ words: [Word]) -> Bool {
        guard words.count == 1, let text = words.first?.text else { return false }
        return text.unicodeScalars.contains { scalar in
            (0x3040...0x309F).contains(scalar.value) || (0x30A0...0x30FF).contains(scalar.value)
        }
    }

    /// 16 kHz mono PCM16 WAV container around raw Int16 samples.
    static func makeWAV(from samples: [Int16]) -> Data {
        let dataSize = samples.count * 2
        var data = Data(capacity: 44 + dataSize)
        func append(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        func append(_ value: UInt16) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))            // PCM
        append(UInt16(1))            // mono
        append(UInt32(16_000))       // sample rate
        append(UInt32(32_000))       // byte rate
        append(UInt16(2))            // block align
        append(UInt16(16))           // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(dataSize))
        samples.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
        return data
    }

    static func post(endpoint: URL, model: String, wav: Data, language: String = "", timeout: TimeInterval) async throws -> Data {
        let boundary = "----iPadPlayer\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        field("response_format", "verbose_json")
        field("timestamp_granularities[]", "word")
        if !language.isEmpty { field("language", language) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw TimestampedTranscriberError.server(status: http.statusCode)
        }
        return data
    }

    /// Parses `verbose_json` into chunk-relative words. Falls back to one word
    /// spanning the whole chunk when the server omits word timestamps.
    static func parseWords(from data: Data) throws -> [Word] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TimestampedTranscriberError.unexpectedResponse
        }
        if let entries = root["words"] as? [[String: Any]] {
            let words = entries.compactMap { entry -> Word? in
                guard let raw = entry["word"] as? String else { return nil }
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let start = entry["start"] as? Double ?? 0
                let end = entry["end"] as? Double ?? start
                return Word(start: start, end: max(end, start), text: text)
            }
            if !words.isEmpty { return words }
        }
        let text = (root["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return [] }
        let duration = root["duration"] as? Double ?? 0
        return [Word(start: 0, end: max(duration, 0), text: text)]
    }
}

enum TimestampedTranscriberError: Error {
    case server(status: Int)
    case unexpectedResponse
}
