import Foundation
import Observation

struct SMBConfig: Codable, Equatable {
    var host = "192.168.50.247"
    var share = ""
    var rootPath = ""
    var username = ""
    var domain = ""
}

struct ASRConfig: Codable, Equatable {
    var enabled = true
    var endpoint = "http://192.168.50.247:8000/v1/audio/transcriptions"
    var model = "cohere"
    /// Optional language hint sent as `language` (e.g. `ja`, `en`); empty means auto.
    var language = ""

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, endpoint, model, language }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? "http://192.168.50.247:8000/v1/audio/transcriptions"
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? "cohere"
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? ""
    }
}

struct TranslationConfig: Codable, Equatable {
    var enabled = true
    /// Base URL up to `/v1`, e.g. `http://host:8000/v1`. The chat-completions
    /// endpoint is derived from it.
    var baseURL = "http://192.168.50.247:8000/v1"
    var model = ""
    /// Sends `chat_template_kwargs.enable_thinking = false` so Qwen3-style
    /// thinking models answer directly instead of emitting reasoning tokens.
    var disableThinking = false

    var chatCompletionsURL: String { Self.normalizeBase(baseURL) + "/chat/completions" }

    static func normalizeBase(_ value: String) -> String {
        var base = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.hasSuffix("/chat/completions") { base.removeLast("/chat/completions".count) }
        while base.hasSuffix("/") { base.removeLast() }
        return base
    }

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, baseURL, model, disableThinking, endpoint }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        disableThinking = try c.decodeIfPresent(Bool.self, forKey: .disableThinking) ?? false
        if let base = try c.decodeIfPresent(String.self, forKey: .baseURL), !base.isEmpty {
            baseURL = base
        } else if let legacy = try c.decodeIfPresent(String.self, forKey: .endpoint), !legacy.isEmpty {
            baseURL = Self.normalizeBase(legacy)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(baseURL, forKey: .baseURL)
        try c.encode(model, forKey: .model)
        try c.encode(disableThinking, forKey: .disableThinking)
    }
}

enum CaptionDisplayMode: String, CaseIterable {
    case bilingual, translationOnly, originalOnly, hidden

    var showsOriginal: Bool { self == .bilingual || self == .originalOnly }
    var showsTranslation: Bool { self == .bilingual || self == .translationOnly }
}

/// User-facing settings. Secrets live in the Keychain, everything else in
/// UserDefaults; every write is persisted immediately.
@MainActor
@Observable
final class AppSettings {
    var smb = SMBConfig() { didSet { persist() } }
    var smbPassword = "" { didSet { KeychainStore.setSecret(smbPassword, for: "smb.password") } }
    var asr = ASRConfig() { didSet { persist() } }
    var translation = TranslationConfig() { didSet { persist() } }
    var translationAPIKey = "" { didSet { KeychainStore.setSecret(translationAPIKey, for: "translation.apiKey") } }
    var captionFontSize: Double = 30 { didSet { UserDefaults.standard.set(captionFontSize, forKey: "captionFontSize") } }
    var captionOriginalFontSize: Double = 24 { didSet { UserDefaults.standard.set(captionOriginalFontSize, forKey: "captionOriginalFontSize") } }
    var captionDisplayMode: CaptionDisplayMode = .bilingual {
        didSet { UserDefaults.standard.set(captionDisplayMode.rawValue, forKey: "captionDisplayMode") }
    }
    var captionBackgroundTransparency: Double = 0.62 {
        didSet { UserDefaults.standard.set(captionBackgroundTransparency, forKey: "captionBackgroundTransparency") }
    }

    private static let storageKey = "settings.v1"

    init() { load() }

    var isConfigured: Bool {
        !Self.normalizeHost(smb.host).isEmpty && !Self.normalizeShare(smb.share).isEmpty
    }

    func makeLibrary() -> Library? {
        guard isConfigured, let server = makeSMBServer() else { return nil }
        return SMBLibrary(endpoint: SMBEndpoint(server: server,
                                                share: Self.normalizeShare(smb.share),
                                                username: smb.username,
                                                password: smbPassword,
                                                domain: smb.domain))
    }

    func discoverShares() async -> Result<[String], Error> {
        guard !Self.normalizeHost(smb.host).isEmpty, let server = makeSMBServer() else {
            return .failure(LibraryError.notConfigured)
        }
        do {
            let shares = try await SMBLibrary.discoverShares(server: server,
                                                             username: smb.username,
                                                             password: smbPassword,
                                                             domain: smb.domain)
            return .success(shares)
        } catch {
            return .failure(error)
        }
    }

    private func makeSMBServer() -> URL? {
        let host = Self.normalizeHost(smb.host)
        guard !host.isEmpty, let server = URL(string: "smb://\(host)"), server.host != nil else {
            return nil
        }
        return server
    }

    static func normalizeHost(_ value: String) -> String {
        var host = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.lowercased().hasPrefix("smb://") {
            host.removeFirst("smb://".count)
        }
        if host.hasPrefix("\\\\") {
            host.removeFirst(2)
        }
        while host.hasSuffix("/") {
            host.removeLast()
        }
        return host
    }

    static func normalizeShare(_ value: String) -> String {
        var share = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if share.hasPrefix("\\\\") {
            share.removeFirst(2)
            if let separator = share.firstIndex(where: { $0 == "\\" || $0 == "/" }) {
                share = String(share[share.index(after: separator)...])
            }
        }
        while share.hasSuffix("/") || share.hasSuffix("\\") {
            share.removeLast()
        }
        return share
    }

    func makeChunkTranscriber() -> (any ChunkTranscriber)? {
        guard asr.enabled, let url = URL(string: asr.endpoint) else { return nil }
        return TimestampedTranscriber(endpoint: url, model: asr.model, language: asr.language)
    }

    func makeTranslator() -> (any Translator)? {
        guard translation.enabled,
              let url = URL(string: translation.chatCompletionsURL) else { return nil }
        return OpenAITranslator(endpoint: url, model: translation.model, apiKey: translationAPIKey,
                                disableThinking: translation.disableThinking)
    }

    /// Fetches the model ids from `{baseURL}/models` (OpenAI-compatible).
    func fetchTranslationModels() async -> Result<[String], Error> {
        await OpenAIModels.list(baseURL: TranslationConfig.normalizeBase(translation.baseURL),
                                apiKey: translationAPIKey)
    }

    private func persist() {
        let payload: [String: Any?] = [
            "smb": try? JSONEncoder().encode(smb),
            "asr": try? JSONEncoder().encode(asr),
            "translation": try? JSONEncoder().encode(translation),
        ]
        let flat = payload.compactMapValues { $0 }
        UserDefaults.standard.set(flat, forKey: Self.storageKey)
    }

    private func load() {
        if let raw = UserDefaults.standard.dictionary(forKey: Self.storageKey) {
            if let data = raw["smb"] as? Data, let value = try? JSONDecoder().decode(SMBConfig.self, from: data) { smb = value }
            if let data = raw["asr"] as? Data, let value = try? JSONDecoder().decode(ASRConfig.self, from: data) { asr = value }
            if let data = raw["translation"] as? Data, let value = try? JSONDecoder().decode(TranslationConfig.self, from: data) { translation = value }
        }
        smbPassword = KeychainStore.secret(for: "smb.password") ?? ""
        translationAPIKey = KeychainStore.secret(for: "translation.apiKey") ?? ""
        if let size = UserDefaults.standard.object(forKey: "captionFontSize") as? Double, size > 0 {
            captionFontSize = size
        }
        if let size = UserDefaults.standard.object(forKey: "captionOriginalFontSize") as? Double, size > 0 {
            captionOriginalFontSize = size
        }
        if let rawMode = UserDefaults.standard.string(forKey: "captionDisplayMode"),
           let mode = CaptionDisplayMode(rawValue: rawMode) {
            captionDisplayMode = mode
        }
        if let transparency = UserDefaults.standard.object(forKey: "captionBackgroundTransparency") as? Double,
           (0...1).contains(transparency) {
            captionBackgroundTransparency = transparency
        }
    }
}
