import Foundation
import Observation
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Multi-Provider AI Profile Models

enum KomaAIProviderType: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleOnDevice = "Apple On-Device"
    case lanOpenAICompatible = "LAN LLM (OpenAI-Compat)"
    case googleGemini = "Google Gemini"
    case cloudOpenAICompatible = "Cloud OpenAI-Compat"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appleOnDevice: return "apple.intelligence"
        case .lanOpenAICompatible: return "desktopcomputer"
        case .googleGemini: return "sparkles"
        case .cloudOpenAICompatible: return "cloud.fill"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .appleOnDevice: return ""
        case .lanOpenAICompatible: return "http://192.168.1.100:5001/v1"
        case .googleGemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .cloudOpenAICompatible: return "https://openrouter.ai/api/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .appleOnDevice: return "apple-foundation-ondevice"
        case .lanOpenAICompatible: return "local-model"
        case .googleGemini: return "gemini-2.5-flash"
        case .cloudOpenAICompatible: return "gpt-4o-mini"
        }
    }

    var supportsVision: Bool {
        self == .googleGemini || self == .cloudOpenAICompatible || self == .lanOpenAICompatible
    }
}

enum KomaAIPersona: String, Codable, CaseIterable, Identifiable, Sendable {
    case conciseOtaku = "Concise Otaku"
    case detailedLoreMaster = "Detailed Lore Master"
    case casualFriend = "Casual Friend"

    var id: String { rawValue }

    var instructionPrompt: String {
        switch self {
        case .conciseOtaku:
            return "Be sharp, concise, enthusiastic, and direct. Use bullet points and avoid fluff."
        case .detailedLoreMaster:
            return "Provide rich, structured explanations of worldbuilding, character relationships, and power systems with crystal clarity."
        case .casualFriend:
            return "Respond warmly and conversationally like a knowledgeable anime/manga friend chatting on the couch."
        }
    }
}

struct KomaAIProfile: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var provider: KomaAIProviderType
    var baseURL: String
    var modelName: String
    var keychainKeyId: String
}

struct KomaLoreChatMessage: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let isUser: Bool
    var text: String
    var engineBadge: String?
    let timestamp: Date
}

enum KomaAIEngineError: LocalizedError {
    case noProfileConfigured
    case missingAPIKey(String)
    case invalidEndpoint(String)
    case appleModelUnavailable
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .noProfileConfigured:
            return "Configure an AI profile in Settings → Koma AI Hub first."
        case .missingAPIKey(let name):
            return "Missing API key for \(name). Add it in Settings → Koma AI Hub."
        case .invalidEndpoint(let url):
            return "Invalid AI endpoint URL: \(url)"
        case .appleModelUnavailable:
            return "Apple On-Device Foundation Models require iOS 26+ with Apple Intelligence enabled."
        case .serverError(let detail):
            return detail
        }
    }
}

// MARK: - Unified Streaming Koma AI Engine (Multi-Provider + 2.5s Wi-Fi->Away Auto-Fallback)

@MainActor
@Observable
final class KomaAIEngine {
    static let shared = KomaAIEngine()

    var profiles: [KomaAIProfile] = []
    var primaryProfileId: UUID? {
        didSet {
            UserDefaults.standard.set(primaryProfileId?.uuidString, forKey: "koma_ai_primary_profile_id")
        }
    }
    var fallbackProfileId: UUID? {
        didSet {
            UserDefaults.standard.set(fallbackProfileId?.uuidString, forKey: "koma_ai_fallback_profile_id")
        }
    }
    var persona: KomaAIPersona {
        didSet { UserDefaults.standard.set(persona.rawValue, forKey: "koma_ai_persona") }
    }
    var temperature: Double {
        didSet { UserDefaults.standard.set(temperature, forKey: "koma_ai_temperature") }
    }
    var strictSpoilerShield: Bool {
        didSet { UserDefaults.standard.set(strictSpoilerShield, forKey: "koma_ai_strict_spoiler") }
    }
    var enableWelcomeBackCards: Bool {
        didSet { UserDefaults.standard.set(enableWelcomeBackCards, forKey: "koma_ai_welcome_back") }
    }
    var enableSubtitleSlangExplainer: Bool {
        didSet { UserDefaults.standard.set(enableSubtitleSlangExplainer, forKey: "koma_ai_subtitle_slang") }
    }

    private(set) var activeEngineBadge: String = ""
    private(set) var lastLatencyMs: Int = 0
    private(set) var lastTokensPerSecond: Double = 0
    private(set) var discoveredLANModels: [String] = []

    @ObservationIgnored private let profilesURL: URL
    @ObservationIgnored private let loreChatsURL: URL
    @ObservationIgnored private var loreChatsByKey: [String: [KomaLoreChatMessage]] = [:]

    private init() {
        let d = UserDefaults.standard
        let pRaw = d.string(forKey: "koma_ai_persona") ?? KomaAIPersona.conciseOtaku.rawValue
        self.persona = KomaAIPersona(rawValue: pRaw) ?? .conciseOtaku
        let savedTemp = d.object(forKey: "koma_ai_temperature") == nil ? 0.65 : d.double(forKey: "koma_ai_temperature")
        self.temperature = min(max(savedTemp, 0.0), 1.4)
        self.strictSpoilerShield = d.object(forKey: "koma_ai_strict_spoiler") == nil ? true : d.bool(forKey: "koma_ai_strict_spoiler")
        self.enableWelcomeBackCards = d.object(forKey: "koma_ai_welcome_back") == nil ? true : d.bool(forKey: "koma_ai_welcome_back")
        self.enableSubtitleSlangExplainer = d.object(forKey: "koma_ai_subtitle_slang") == nil ? true : d.bool(forKey: "koma_ai_subtitle_slang")

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.profilesURL = appSupport.appendingPathComponent("KomaAIProfiles.json")
        self.loreChatsURL = appSupport.appendingPathComponent("KomaAILoreChats.json")

        loadProfiles()
        loadLoreChats()

        if let pId = d.string(forKey: "koma_ai_primary_profile_id").flatMap(UUID.init),
           profiles.contains(where: { $0.id == pId }) {
            primaryProfileId = pId
        } else {
            primaryProfileId = profiles.first?.id
        }
        if let fId = d.string(forKey: "koma_ai_fallback_profile_id").flatMap(UUID.init),
           profiles.contains(where: { $0.id == fId }) {
            fallbackProfileId = fId
        } else {
            fallbackProfileId = profiles.dropFirst().first?.id
        }
    }

    var primaryProfile: KomaAIProfile? {
        profiles.first(where: { $0.id == primaryProfileId }) ?? profiles.first
    }

    var fallbackProfile: KomaAIProfile? {
        guard let fallbackProfileId, fallbackProfileId != primaryProfile?.id else { return nil }
        return profiles.first(where: { $0.id == fallbackProfileId })
    }

    var isAppleFoundationModelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    // MARK: - Profile & Keychain Management

    func apiKey(for profile: KomaAIProfile) -> String {
        if let stored = KeychainHelper.read(for: profile.keychainKeyId), !stored.isEmpty {
            return stored
        }
        if profile.provider == .googleGemini {
            return KeychainHelper.read(for: "gemini_api_key") ?? ""
        }
        return ""
    }

    func setAPIKey(_ key: String, for profile: KomaAIProfile) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            KeychainHelper.delete(for: profile.keychainKeyId)
        } else {
            KeychainHelper.save(trimmed, for: profile.keychainKeyId)
        }
    }

    func upsertProfile(_ profile: KomaAIProfile) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        if primaryProfileId == nil {
            primaryProfileId = profile.id
        }
        saveProfiles()
    }

    func deleteProfile(id: UUID) {
        if let p = profiles.first(where: { $0.id == id }) {
            KeychainHelper.delete(for: p.keychainKeyId)
        }
        profiles.removeAll { $0.id == id }
        if primaryProfileId == id { primaryProfileId = profiles.first?.id }
        if fallbackProfileId == id { fallbackProfileId = nil }
        saveProfiles()
    }

    // MARK: - Live LAN /models Discovery

    func discoverModels(baseURL: String, apiKey: String = "") async -> [String] {
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/models") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.0
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]] else {
            return []
        }
        let ids = list.compactMap { $0["id"] as? String }.sorted()
        discoveredLANModels = ids
        return ids
    }

    // MARK: - Persistent Per-Title Spoiler-Safe Lore Chats

    func loreMessages(forKey key: String) -> [KomaLoreChatMessage] {
        loreChatsByKey[key] ?? []
    }

    func appendLoreMessage(_ msg: KomaLoreChatMessage, forKey key: String) {
        var list = loreChatsByKey[key] ?? []
        list.append(msg)
        if list.count > 40 { list.removeFirst(list.count - 40) }
        loreChatsByKey[key] = list
        saveLoreChats()
    }

    func clearLoreMessages(forKey key: String) {
        loreChatsByKey.removeValue(forKey: key)
        saveLoreChats()
    }

    // MARK: - Core Streaming Completion with 2.5s Wi-Fi->Away Auto-Fallback

    func streamResponse(
        systemPrompt: String,
        userPrompt: String,
        imageJPEGData: Data? = nil,
        onToken: @escaping @MainActor (String) -> Void
    ) async throws -> (fullText: String, engineBadge: String) {
        guard let primary = primaryProfile else {
            throw KomaAIEngineError.noProfileConfigured
        }

        let combinedSystem = """
        \(systemPrompt)
        Style instruction: \(persona.instructionPrompt)
        """

        let start = Date()
        do {
            // Fast 2.5s connection timeout for LAN endpoints so away-from-home seamlessly falls back!
            let connectTimeout: TimeInterval = (primary.provider == .lanOpenAICompatible && fallbackProfile != nil) ? 2.5 : 18.0
            let text = try await executeProfile(
                primary,
                systemPrompt: combinedSystem,
                userPrompt: userPrompt,
                imageJPEGData: imageJPEGData,
                connectTimeout: connectTimeout,
                onToken: onToken
            )
            let badge = "\(primary.name) · \(primary.provider.rawValue)"
            recordMetrics(start: start, text: text, badge: badge)
            return (text, badge)
        } catch {
            if let fallback = fallbackProfile {
                let text = try await executeProfile(
                    fallback,
                    systemPrompt: combinedSystem,
                    userPrompt: userPrompt,
                    imageJPEGData: imageJPEGData,
                    connectTimeout: 20.0,
                    onToken: onToken
                )
                let badge = "Fallback: \(fallback.name)"
                recordMetrics(start: start, text: text, badge: badge)
                return (text, badge)
            }
            throw error
        }
    }

    private func recordMetrics(start: Date, text: String, badge: String) {
        let elapsed = max(Date().timeIntervalSince(start), 0.05)
        lastLatencyMs = Int((elapsed * 1000).rounded())
        let approxTokens = max(1.0, Double(text.count) / 4.0)
        lastTokensPerSecond = approxTokens / elapsed
        activeEngineBadge = badge
    }

    private func executeProfile(
        _ profile: KomaAIProfile,
        systemPrompt: String,
        userPrompt: String,
        imageJPEGData: Data?,
        connectTimeout: TimeInterval,
        onToken: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        switch profile.provider {
        case .appleOnDevice:
            return try await runAppleOnDevice(systemPrompt: systemPrompt, userPrompt: userPrompt, onToken: onToken)
        case .googleGemini:
            let key = apiKey(for: profile)
            guard !key.isEmpty else { throw KomaAIEngineError.missingAPIKey(profile.name) }
            return try await runGeminiSSE(
                model: profile.modelName,
                apiKey: key,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                imageJPEGData: imageJPEGData,
                timeout: connectTimeout,
                onToken: onToken
            )
        case .lanOpenAICompatible, .cloudOpenAICompatible:
            let key = apiKey(for: profile)
            if profile.provider == .cloudOpenAICompatible && key.isEmpty {
                throw KomaAIEngineError.missingAPIKey(profile.name)
            }
            return try await runOpenAICompatibleSSE(
                baseURL: profile.baseURL,
                model: profile.modelName,
                apiKey: key,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                imageJPEGData: imageJPEGData,
                connectTimeout: connectTimeout,
                onToken: onToken
            )
        }
    }

    private func runAppleOnDevice(
        systemPrompt: String,
        userPrompt: String,
        onToken: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else {
                throw KomaAIEngineError.appleModelUnavailable
            }
            let session = LanguageModelSession(instructions: systemPrompt)
            var latest = ""
            let stream = session.streamResponse(to: userPrompt)
            for try await partial in stream {
                let text = partial.content
                if text.count > latest.count {
                    let delta = String(text.dropFirst(latest.count))
                    latest = text
                    onToken(delta)
                }
            }
            return latest
        }
        #endif
        throw KomaAIEngineError.appleModelUnavailable
    }

    private func runOpenAICompatibleSSE(
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        imageJPEGData: Data?,
        connectTimeout: TimeInterval,
        onToken: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/chat/completions") else {
            throw KomaAIEngineError.invalidEndpoint(baseURL)
        }

        let userMessageContent: Any
        if let imageJPEGData {
            let b64 = imageJPEGData.base64EncodedString()
            userMessageContent = [
                ["type": "text", "text": userPrompt],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
            ]
        } else {
            userMessageContent = userPrompt
        }

        let body: [String: Any] = [
            "model": model.isEmpty ? "local-model" : model,
            "stream": true,
            "temperature": temperature,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessageContent]
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = connectTimeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = connectTimeout
        config.timeoutIntervalForResource = 90
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw KomaAIEngineError.serverError("AI server returned HTTP \(http.statusCode)")
        }

        var full = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let token = delta["content"] as? String, !token.isEmpty else {
                continue
            }
            full += token
            onToken(token)
        }
        return full
    }

    private func runGeminiSSE(
        model: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        imageJPEGData: Data?,
        timeout: TimeInterval,
        onToken: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let modelId = model.isEmpty ? "gemini-2.5-flash" : model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modelId):streamGenerateContent?alt=sse&key=\(apiKey)") else {
            throw KomaAIEngineError.invalidEndpoint(modelId)
        }

        var parts: [[String: Any]] = [["text": userPrompt]]
        if let imageJPEGData {
            parts.append([
                "inline_data": [
                    "mime_type": "image/jpeg",
                    "data": imageJPEGData.base64EncodedString()
                ]
            ])
        }

        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["temperature": temperature]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw KomaAIEngineError.serverError("Gemini API returned HTTP \(http.statusCode)")
        }

        var full = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = obj["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let resParts = content["parts"] as? [[String: Any]] else {
                continue
            }
            for p in resParts {
                if let token = p["text"] as? String, !token.isEmpty {
                    full += token
                    onToken(token)
                }
            }
        }
        return full
    }

    // MARK: - High-Level Spoiler-Safe Helpers

    func buildSpoilerSafeSystemPrompt(title: String, isManga: Bool, unitNumber: Int) -> String {
        let unitLabel = isManga ? "Chapter \(unitNumber)" : "Episode \(unitNumber)"
        let shield = strictSpoilerShield
            ? "HARD ZERO-SPOILER RULE: You MUST NEVER reveal, hint at, or foreshadow ANY plot event, twist, character death, or reveal that occurs AFTER \(unitLabel) of \"\(title)\". Treat \(unitLabel) as the absolute end of known history."
            : "Avoid major spoilers beyond \(unitLabel) of \"\(title)\"."
        return """
        You are Koma's spoiler-safe anime & manga lore companion.
        Active Title: "\(title)"
        User Progress Boundary: \(unitLabel).
        \(shield)
        """
    }

    // MARK: - Persistence

    private func loadProfiles() {
        if let data = try? Data(contentsOf: profilesURL),
           let decoded = try? JSONDecoder().decode([KomaAIProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
            return
        }
        // Seed sensible default profiles
        profiles = [
            KomaAIProfile(
                id: UUID(),
                name: "Google Gemini",
                provider: .googleGemini,
                baseURL: KomaAIProviderType.googleGemini.defaultBaseURL,
                modelName: "gemini-2.5-flash",
                keychainKeyId: "koma_ai_key_gemini_default"
            ),
            KomaAIProfile(
                id: UUID(),
                name: "Home PC LAN LLM",
                provider: .lanOpenAICompatible,
                baseURL: "http://192.168.1.100:5001/v1",
                modelName: "local-model",
                keychainKeyId: "koma_ai_key_lan_default"
            ),
            KomaAIProfile(
                id: UUID(),
                name: "Apple On-Device",
                provider: .appleOnDevice,
                baseURL: "",
                modelName: "apple-foundation-ondevice",
                keychainKeyId: "koma_ai_key_apple"
            )
        ]
        saveProfiles()
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: profilesURL, options: [.atomic])
        }
    }

    private func loadLoreChats() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: loreChatsURL),
           let decoded = try? dec.decode([String: [KomaLoreChatMessage]].self, from: data) {
            loreChatsByKey = decoded
        }
    }

    private func saveLoreChats() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(loreChatsByKey) {
            try? data.write(to: loreChatsURL, options: [.atomic])
        }
    }
}
