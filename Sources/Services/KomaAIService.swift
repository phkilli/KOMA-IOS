import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum KomaAIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case gemini = "Google Gemini"
    case openAICompatible = "OpenAI-Compatible"
    case appleOnDevice = "Apple On-Device"

    var id: String { rawValue }
}

enum KomaAIThinkingLevel: String, CaseIterable, Identifiable, Codable, Sendable {
    case low = "LOW"
    case medium = "MEDIUM"
    case high = "HIGH"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

struct KomaAIConfig: Codable, Hashable, Sendable {
    var provider: KomaAIProvider
    var geminiAPIKey: String
    var geminiModel: String
    var thinkingLevel: KomaAIThinkingLevel
    var openAIBaseURL: String
    var openAIAPIKey: String
    var openAIModel: String

    var trimmedGeminiModel: String {
        let m = geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? "gemini-3.8-flash" : m
    }

    var isConfigured: Bool {
        switch provider {
        case .gemini:
            return !geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .openAICompatible:
            let base = openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return !base.isEmpty && !model.isEmpty && URL(string: base) != nil
        case .appleOnDevice:
            return true
        }
    }

    var activeModelDisplay: String {
        switch provider {
        case .gemini: return trimmedGeminiModel
        case .openAICompatible:
            let m = openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return m.isEmpty ? "OpenAI-Compatible" : m
        case .appleOnDevice: return "Apple Foundation Models"
        }
    }
}

enum KomaAIMessageRole: String, Codable, Sendable {
    case user
    case assistant
}

struct KomaAIChatMessage: Identifiable, Hashable, Sendable {
    let id: UUID
    let role: KomaAIMessageRole
    let displayText: String
    let recommendedTitles: [String]
    let rawGeminiPartsJSON: Data?

    init(
        id: UUID = UUID(),
        role: KomaAIMessageRole,
        displayText: String,
        recommendedTitles: [String] = [],
        rawGeminiPartsJSON: Data? = nil
    ) {
        self.id = id
        self.role = role
        self.displayText = displayText
        self.recommendedTitles = recommendedTitles
        self.rawGeminiPartsJSON = rawGeminiPartsJSON
    }
}

enum KomaAIError: LocalizedError {
    case notConfigured
    case invalidURL
    case emptyPrompt
    case http401
    case http429
    case http503
    case httpError(Int, String?)
    case emptyResponse
    case appleOnDeviceUnavailable

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Configure your Koma AI API key or endpoint in Settings first."
        case .invalidURL:
            return "Invalid AI endpoint URL."
        case .emptyPrompt:
            return "Enter a message before sending."
        case .http401:
            return "Invalid key — if you just created this key in AI Studio, wait 60 seconds and try again."
        case .http429:
            return "Free-tier rate limit reached. Wait a few seconds and try again."
        case .http503:
            return "AI service is temporarily at capacity. Please retry in a moment."
        case .httpError(let code, let detail):
            if let detail, !detail.isEmpty {
                return "AI error (HTTP \(code)): \(detail)"
            }
            return "AI server returned HTTP \(code)."
        case .emptyResponse:
            return "AI returned an empty response."
        case .appleOnDeviceUnavailable:
            return "Apple On-Device Foundation Models require iOS 26+ on a supported Apple Intelligence device."
        }
    }
}

final class KomaAIService: Sendable {
    func testConnection(config: KomaAIConfig) async throws -> String {
        let testTurn = KomaAIChatMessage(role: .user, displayText: "Reply with: Connected")
        let reply = try await sendMessage(
            config: config,
            systemInstruction: "You are a connectivity check. Reply concisely.",
            history: [testTurn]
        )
        return reply.displayText
    }

    func sendMessage(
        config: KomaAIConfig,
        systemInstruction: String,
        history: [KomaAIChatMessage]
    ) async throws -> KomaAIChatMessage {
        guard config.isConfigured else { throw KomaAIError.notConfigured }

        let cleanedHistory = sanitizedHistory(history)
        guard let last = cleanedHistory.last, last.role == .user else {
            throw KomaAIError.emptyPrompt
        }

        switch config.provider {
        case .gemini:
            return try await sendGemini(config: config, systemInstruction: systemInstruction, history: cleanedHistory)
        case .openAICompatible:
            return try await sendOpenAICompatible(config: config, systemInstruction: systemInstruction, history: cleanedHistory)
        case .appleOnDevice:
            return try await sendAppleOnDevice(systemInstruction: systemInstruction, history: cleanedHistory)
        }
    }

    private func sanitizedHistory(_ history: [KomaAIChatMessage]) -> [KomaAIChatMessage] {
        var filtered = history.filter {
            !$0.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        while let first = filtered.first, first.role != .user {
            filtered.removeFirst()
        }
        while let last = filtered.last, last.role != .user {
            filtered.removeLast()
        }
        return filtered
    }

    // MARK: - Google Gemini REST API (Strict gemini-3.8-flash Compliance)
    private func sendGemini(
        config: KomaAIConfig,
        systemInstruction: String,
        history: [KomaAIChatMessage]
    ) async throws -> KomaAIChatMessage {
        let apiKey = config.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw KomaAIError.notConfigured }

        let model = config.trimmedGeminiModel
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent") else {
            throw KomaAIError.invalidURL
        }

        var contents: [[String: Any]] = []
        for msg in history {
            let roleStr = msg.role == .user ? "user" : "model"
            if msg.role == .assistant,
               let rawData = msg.rawGeminiPartsJSON,
               let rawParts = try? JSONSerialization.jsonObject(with: rawData) as? [[String: Any]],
               !rawParts.isEmpty {
                contents.append(["role": roleStr, "parts": rawParts])
            } else {
                contents.append(["role": roleStr, "parts": [["text": msg.displayText]]])
            }
        }

        // Strict gemini-3.8-flash generationConfig: NO temperature/topP/topK/penalties/thinkingBudget/MINIMAL
        let generationConfig: [String: Any] = [
            "maxOutputTokens": 4096,
            "thinkingConfig": [
                "thinkingLevel": config.thinkingLevel.rawValue
            ]
        ]

        var payload: [String: Any] = [
            "contents": contents,
            "generationConfig": generationConfig
        ]
        if !systemInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["systemInstruction"] = [
                "parts": [["text": systemInstruction]]
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KomaAIError.emptyResponse
        }

        switch http.statusCode {
        case 200...299:
            break
        case 401:
            throw KomaAIError.http401
        case 429:
            throw KomaAIError.http429
        case 503:
            throw KomaAIError.http503
        default:
            let detail = extractGeminiErrorMessage(from: data)
            throw KomaAIError.httpError(http.statusCode, detail)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let firstCandidate = candidates.first,
              let content = firstCandidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              !parts.isEmpty else {
            throw KomaAIError.emptyResponse
        }

        let rawPartsData = try? JSONSerialization.data(withJSONObject: parts)
        let visibleTexts: [String] = parts.compactMap { part in
            if let isThought = part["thought"] as? Bool, isThought {
                return nil
            }
            return part["text"] as? String
        }

        let combinedRaw = visibleTexts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combinedRaw.isEmpty else {
            throw KomaAIError.emptyResponse
        }

        let parsed = parseRecommendedTitles(from: combinedRaw)
        return KomaAIChatMessage(
            role: .assistant,
            displayText: parsed.cleanText,
            recommendedTitles: parsed.titles,
            rawGeminiPartsJSON: rawPartsData
        )
    }

    private func extractGeminiErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let err = json["error"] as? [String: Any] else {
            return nil
        }
        return err["message"] as? String
    }

    // MARK: - OpenAI-Compatible Endpoint (Ollama / Local / Custom)
    private func sendOpenAICompatible(
        config: KomaAIConfig,
        systemInstruction: String,
        history: [KomaAIChatMessage]
    ) async throws -> KomaAIChatMessage {
        var base = config.openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let endpointStr: String
        if base.hasSuffix("/chat/completions") {
            endpointStr = base
        } else if base.hasSuffix("/v1") {
            endpointStr = base + "/chat/completions"
        } else {
            endpointStr = base + "/v1/chat/completions"
        }
        guard let url = URL(string: endpointStr) else {
            throw KomaAIError.invalidURL
        }

        var messagesPayload: [[String: String]] = []
        if !systemInstruction.isEmpty {
            messagesPayload.append(["role": "system", "content": systemInstruction])
        }
        for msg in history {
            messagesPayload.append([
                "role": msg.role == .user ? "user" : "assistant",
                "content": msg.displayText
            ])
        }

        let payload: [String: Any] = [
            "model": config.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": messagesPayload,
            "max_tokens": 4096
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KomaAIError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 401 { throw KomaAIError.http401 }
            if http.statusCode == 429 { throw KomaAIError.http429 }
            if http.statusCode == 503 { throw KomaAIError.http503 }
            throw KomaAIError.httpError(http.statusCode, nil)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw KomaAIError.emptyResponse
        }

        let parsed = parseRecommendedTitles(from: content.trimmingCharacters(in: .whitespacesAndNewlines))
        return KomaAIChatMessage(
            role: .assistant,
            displayText: parsed.cleanText,
            recommendedTitles: parsed.titles
        )
    }

    // MARK: - Apple On-Device (FoundationModels)
    private func sendAppleOnDevice(
        systemInstruction: String,
        history: [KomaAIChatMessage]
    ) async throws -> KomaAIChatMessage {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: systemInstruction)
            let prompt = history.map { "\($0.role == .user ? "User" : "Assistant"): \($0.displayText)" }
                .joined(separator: "\n")
            let response = try await session.respond(to: prompt)
            let parsed = parseRecommendedTitles(from: response.content)
            return KomaAIChatMessage(
                role: .assistant,
                displayText: parsed.cleanText,
                recommendedTitles: parsed.titles
            )
        }
        #endif
        throw KomaAIError.appleOnDeviceUnavailable
    }

    // MARK: - [[Title Name]] Parser
    func parseRecommendedTitles(from rawText: String) -> (cleanText: String, titles: [String]) {
        guard let regex = try? NSRegularExpression(pattern: "\\[\\[([^\\]]+)\\]\\]") else {
            return (rawText, [])
        }
        let ns = rawText as NSString
        let matches = regex.matches(in: rawText, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var titles: [String] = []
        for match in matches where match.numberOfRanges > 1 {
            let title = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty && seen.insert(title.lowercased()).inserted {
                titles.append(title)
            }
        }
        let cleaned = regex.stringByReplacingMatches(
            in: rawText,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: "**$1**"
        )
        return (cleaned, titles)
    }
}

// MARK: - Live AniList Context & Spoiler Shield Builder
enum KomaAIContextBuilder {
    static func buildSystemPrompt(
        library: [MediaItem],
        focusedItem: MediaItem?,
        spoilerShield: Bool
    ) -> String {
        var lines: [String] = [
            "You are Koma AI, a concise, knowledgeable anime, manga, and manhwa companion inside the Koma iOS app.",
            "Whenever you recommend an anime, manga, manhwa, or light novel title, wrap its exact title in double brackets like [[Title Name]] so the user can tap it in the app.",
            "NEVER recommend titles that are already in the user's library or dropped list below."
        ]

        let aniListItems = library.filter { $0.source == .anilist }

        let currentItems = aniListItems
            .filter { $0.status == .current }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(12)
        if !currentItems.isEmpty {
            let summary = currentItems.map { "\($0.title) (\($0.badgeText), \($0.progressText))" }.joined(separator: "; ")
            lines.append("Currently watching/reading: \(summary).")
        }

        let topAnime = aniListItems
            .filter { $0.category == .anime && $0.status == .completed }
            .sorted { ($0.score, $0.updatedAt) > ($1.score, $1.updatedAt) }
            .prefix(8)
        if !topAnime.isEmpty {
            let summary = topAnime.map { item in
                item.score > 0 ? "\(item.title) (\(item.score)/100)" : item.title
            }.joined(separator: ", ")
            lines.append("Top completed anime: \(summary).")
        }

        let topManga = aniListItems
            .filter { $0.category == .manga && $0.status == .completed }
            .sorted { ($0.score, $0.updatedAt) > ($1.score, $1.updatedAt) }
            .prefix(8)
        if !topManga.isEmpty {
            let summary = topManga.map { item in
                item.score > 0 ? "\(item.title) (\(item.score)/100)" : item.title
            }.joined(separator: ", ")
            lines.append("Top completed manga/manhwa: \(summary).")
        }

        var genreCounts: [String: Int] = [:]
        for item in aniListItems where item.status == .completed || item.status == .current {
            for g in item.genres {
                genreCounts[g, default: 0] += 1
            }
        }
        let topGenres = genreCounts.sorted { $0.value > $1.value }.prefix(6).map(\.key)
        if !topGenres.isEmpty {
            lines.append("Favorite genres: \(topGenres.joined(separator: ", ")).")
        }

        let dropped = aniListItems.filter { $0.status == .dropped }.prefix(12).map(\.title)
        if !dropped.isEmpty {
            lines.append("Dropped titles (do not recommend): \(dropped.joined(separator: ", ")).")
        }

        if let focused = focusedItem {
            let unit = focused.category == .manga ? "Chapter" : "Episode"
            let totalStr = focused.totalCount.map { " of \($0)" } ?? ""
            lines.append("--- FOCUSED TITLE ---")
            lines.append("Title: \(focused.title) (\(focused.badgeText))")
            if !focused.genres.isEmpty {
                lines.append("Genres: \(focused.genres.joined(separator: ", "))")
            }
            if !focused.synopsis.isEmpty {
                lines.append("Synopsis: \(String(focused.synopsis.prefix(500)))")
            }
            lines.append("User's exact progress: \(unit) \(focused.progress)\(totalStr).")
            if spoilerShield {
                lines.append("SPOILER SHIELD ACTIVE: STRICTLY DO NOT spoil any plot points, twists, character deaths, or reveals past \(unit) \(focused.progress). Only discuss events up to \(unit) \(focused.progress).")
            } else {
                lines.append("Spoiler Shield is OFF: You may discuss the full story if the user asks.")
            }
        }

        return lines.joined(separator: "\n")
    }
}
