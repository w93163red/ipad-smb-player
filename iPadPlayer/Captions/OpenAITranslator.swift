import Foundation

/// Translation backed by any OpenAI-compatible chat-completions server.
struct OpenAITranslator: Translator {
    var endpoint: URL
    var model: String
    var apiKey: String?
    var disableThinking = false
    var timeout: TimeInterval = 60

    private static let singleSystem = "You are a live subtitle translator. Translate the user's text into Simplified Chinese. Respond with the translation only, no explanations, no quotes."
    private static let batchSystem = "You are a live subtitle translator. The user sends numbered subtitle lines. Translate every line into Simplified Chinese. Respond with the same numbering, one line per input line, no explanations, no quotes."

    func translate(_ text: String) async throws -> String {
        try await chat(system: Self.singleSystem, user: text)
    }

    /// One request for a whole chunk: numbered lines in, numbered lines out.
    /// Falls back to per-line requests when the reply does not parse.
    func translateBatch(_ texts: [String]) async throws -> [String] {
        if texts.count <= 1 {
            var single: [String] = []
            for text in texts { single.append(try await translate(text)) }
            return single
        }
        let numbered = texts.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let raw = try await chat(system: Self.batchSystem, user: numbered)
        if let parsed = Self.parseNumbered(raw, count: texts.count) { return parsed }
        print("[Translate] batch reply did not parse, falling back per line: \(raw.prefix(120))")
        var out: [String] = []
        for text in texts { out.append(try await translate(text)) }
        return out
    }

    static func parseNumbered(_ raw: String, count: Int) -> [String]? {
        var result = [String](repeating: "", count: count)
        for line in raw.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let sep = trimmed.firstIndex(where: { $0 == "." || $0 == "、" || $0 == ":" || $0 == ")" || $0 == "）" }) else { continue }
            guard let number = Int(trimmed[..<sep].trimmingCharacters(in: .whitespaces)),
                  number >= 1, number <= count else { continue }
            let text = trimmed[trimmed.index(after: sep)...].trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { result[number - 1] = text }
        }
        return result.allSatisfy { !$0.isEmpty } ? result : nil
    }

    private func chat(system: String, user: String) async throws -> String {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "stream": false,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
        ]
        if disableThinking {
            body["chat_template_kwargs"] = ["enable_thinking": false]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            print("[Translate] request failed after \(String(format: "%.1f", Date().timeIntervalSince(started)))s: \(error)")
            throw error
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
            print("[Translate] HTTP \(http.statusCode) after \(String(format: "%.1f", Date().timeIntervalSince(started)))s: \(body)")
            throw TranslatorError.server(status: http.statusCode, body: body)
        }
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = root["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw TranslatorError.unexpectedResponse
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslatorError.emptyTranslation }
        return trimmed
    }
}

enum OpenAIModels {
    /// GET `{baseURL}/models` → `data[].id`, sorted.
    static func list(baseURL: String, apiKey: String) async -> Result<[String], Error> {
        guard let url = URL(string: baseURL + "/models") else {
            return .failure(TranslatorError.server(status: -1, body: "bad base url"))
        }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "GET"
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .failure(TranslatorError.server(status: http.statusCode,
                                                       body: String(data: data.prefix(200), encoding: .utf8) ?? ""))
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entries = root["data"] as? [[String: Any]] else {
                return .failure(TranslatorError.unexpectedResponse)
            }
            let ids = entries.compactMap { $0["id"] as? String }.sorted()
            return .success(ids)
        } catch {
            return .failure(error)
        }
    }
}

enum TranslatorError: Error {
    case server(status: Int, body: String)
    case unexpectedResponse
    case emptyTranslation

    /// One-line reason for the latency chip, e.g. "HTTP 404 模型不存在" from a vLLM error body.
    var shortDescription: String {
        switch self {
        case .server(let status, let body):
            if let data = body.data(using: .utf8),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = root["error"] as? [String: Any],
               let message = error["message"] as? String {
                return "HTTP \(status) \(message.prefix(80))"
            }
            return "HTTP \(status)"
        case .unexpectedResponse:
            return "响应格式异常"
        case .emptyTranslation:
            return "空译文"
        }
    }
}
