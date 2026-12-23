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
    case minimal = "MINIMAL"
    case low = "LOW"
    case medium = "MEDIUM"
    case high = "HIGH"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .minimal: return "Minimal"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    /// Clamps `"MINIMAL"` up to `"LOW"` on models that do not support `"MINIMAL"` (such as `gemini-3.8-flash` and `gemini-4-hydrogen`).
    func effectiveLevel(for model: String) -> String {
        if self != .minimal {
            return rawValue
        }
        let lower = model.lowercased()
        let supportsMinimal = lower.contains("gemini-3.5-flash-lite")
            || lower.contains("gemini-3.6-flash")
            || lower.contains("gemini-3.1-flash-lite")
        return supportsMinimal ? "MINIMAL" : "LOW"
    }
}

struct KomaAIConfig: Codable, Hashable, Sendable {
    static let defaultGeminiModel = "gemini-3.5-flash-lite"

    var provider: KomaAIProvider
    var geminiAPIKey: String
    var geminiModel: String
    var thinkingLevel: KomaAIThinkingLevel
    var openAIBaseURL: String
    var openAIAPIKey: String
    var openAIModel: String

    var sanitizedGeminiKey: String {
        geminiAPIKey.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    var trimmedGeminiModel: String {
        let cleaned = geminiModel.components(separatedBy: .whitespacesAndNewlines).joined()
        return cleaned.isEmpty ? Self.defaultGeminiModel : cleaned
    }

    var isConfigured: Bool {
        switch provider {
        case .gemini:
            return !sanitizedGeminiKey.isEmpty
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
        case .gemini:
            return trimmedGeminiModel
        case .openAICompatible:
            let m = openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return m.isEmpty ? "OpenAI-Compatible" : m
        case .appleOnDevice:
            return "Apple Foundation Models"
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
    var displayText: String
    var recommendedTitles: [String]
    var rawGeminiPartsJSON: Data?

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
    case http401(String?)
    case http429(String?)
    case http503(String?)
    case httpError(Int, String?)
    case networkError(Int, String)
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
        case .http401(let detail):
            let base = "HTTP 401 Unauthorized — Invalid API key (if just created in AI Studio, wait 60s and retry)."
            return detail.map { "\(base) [\($0)]" } ?? base
        case .http429(let detail):
            let base = "HTTP 429 Rate Limited — Free-tier quota reached. Wait a moment and retry."
            return detail.map { "\(base) [\($0)]" } ?? base
        case .http503(let detail):
            let base = "HTTP 503 ServiceUnavailable — Model temporarily overloaded after retries."
            return detail.map { "\(base) [\($0)]" } ?? base
        case .httpError(let code, let detail):
            if let detail, !detail.isEmpty {
                return "HTTP \(code): \(detail)"
            }
            return "AI server returned HTTP \(code)."
        case .networkError(let code, let description):
            return "Network error (URLError \(code)): \(description)"
        case .emptyResponse:
            return "AI returned an empty response."
        case .appleOnDeviceUnavailable:
            return "Apple On-Device Foundation Models require iOS 26+ on a supported Apple Intelligence device."
        }
    }
}

final class KomaAIService: @unchecked Sendable {
    private let chatSession: URLSession
    private let testSession: URLSession

    init() {
        let chatCfg = URLSessionConfiguration.ephemeral
        chatCfg.timeoutIntervalForRequest = 25
        chatCfg.timeoutIntervalForResource = 75
        chatCfg.waitsForConnectivity = false
        self.chatSession = URLSession(configuration: chatCfg)

        let testCfg = URLSessionConfiguration.ephemeral
        testCfg.timeoutIntervalForRequest = 15
        testCfg.timeoutIntervalForResource = 25
        testCfg.waitsForConnectivity = false
        self.testSession = URLSession(configuration: testCfg)
    }

    // MARK: - Ultra-Lightweight Connection Test (No Library Context, 15s Timeout, 64 Max Tokens)
    func testConnection(config: KomaAIConfig) async throws -> String {
        guard config.isConfigured else { throw KomaAIError.notConfigured }

        switch config.provider {
        case .gemini:
            return try await testGeminiConnection(config: config)
        case .openAICompatible:
            let turn = KomaAIChatMessage(role: .user, displayText: "Reply OK")
            let reply = try await sendOpenAICompatible(
                config: config,
                systemInstruction: "",
                history: [turn],
                maxTokens: 64,
                session: testSession
            )
            return reply.displayText
        case .appleOnDevice:
            let turn = KomaAIChatMessage(role: .user, displayText: "Reply OK")
            let reply = try await sendAppleOnDevice(systemInstruction: "", history: [turn])
            return reply.displayText
        }
    }

    private func testGeminiConnection(config: KomaAIConfig) async throws -> String {
        let apiKey = config.sanitizedGeminiKey
        guard !apiKey.isEmpty else { throw KomaAIError.notConfigured }

        let primaryModel = config.trimmedGeminiModel
        do {
            let text = try await executeGeminiSingleShotWith503Retry(
                apiKey: apiKey,
                model: primaryModel,
                thinkingLevel: KomaAIThinkingLevel.minimal,
                prompt: "Reply OK",
                maxOutputTokens: 64,
                session: testSession
            )
            return "\(text) (\(primaryModel))"
        } catch KomaAIError.http503(let detail) {
            if primaryModel.lowercased() != KomaAIConfig.defaultGeminiModel {
                let fallbackText = try await executeGeminiSingleShotWith503Retry(
                    apiKey: apiKey,
                    model: KomaAIConfig.defaultGeminiModel,
                    thinkingLevel: .minimal,
                    prompt: "Reply OK",
                    maxOutputTokens: 64,
                    session: testSession,
                    maxRetries: 1
                )
                return "\(fallbackText) (fallback: \(KomaAIConfig.defaultGeminiModel); \(primaryModel) was 503)"
            }
            throw KomaAIError.http503(detail)
        }
    }

    private func executeGeminiSingleShotWith503Retry(
        apiKey: String,
        model: String,
        thinkingLevel: KomaAIThinkingLevel,
        prompt: String,
        maxOutputTokens: Int,
        session: URLSession,
        maxRetries: Int = 2
    ) async throws -> String {
        let backoffs: [UInt64] = [1_500_000_000, 3_000_000_000]
        var last503Detail: String?

        for attempt in 0...maxRetries {
            try Task.checkCancellation()
            let request = try buildGeminiRequest(
                apiKey: apiKey,
                model: model,
                streaming: false,
                systemInstruction: "",
                contents: [["role": "user", "parts": [["text": prompt]]]],
                thinkingLevel: thinkingLevel,
                maxOutputTokens: maxOutputTokens,
                timeout: 15
            )

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                throw mapTransportError(error)
            }

            guard let http = response as? HTTPURLResponse else {
                throw KomaAIError.emptyResponse
            }

            if (200...299).contains(http.statusCode) {
                let parsed = try decodeGeminiResponseData(data)
                return parsed.displayText
            }

            let detail = extractGeminiErrorMessage(from: data)
            if http.statusCode == 503 {
                last503Detail = detail
                if attempt < maxRetries {
                    let delay = backoffs[min(attempt, backoffs.count - 1)]
                    try await Task.sleep(nanoseconds: delay)
                    continue
                }
                throw KomaAIError.http503(detail)
            }
            throw mapHTTPStatus(http.statusCode, detail: detail)
        }

        throw KomaAIError.http503(last503Detail)
    }

    // MARK: - Live Streaming Chat (SSE for Gemini + 503 Retry & Fallback)
    func streamMessage(
        config: KomaAIConfig,
        systemInstruction: String,
        history: [KomaAIChatMessage],
        onPartialText: @escaping @Sendable (String) async -> Void
    ) async throws -> KomaAIChatMessage {
        guard config.isConfigured else { throw KomaAIError.notConfigured }

        let cleanedHistory = sanitizedHistory(history)
        guard let last = cleanedHistory.last, last.role == .user else {
            throw KomaAIError.emptyPrompt
        }

        switch config.provider {
        case .gemini:
            return try await streamGeminiWithRecovery(
                config: config,
                systemInstruction: systemInstruction,
                history: cleanedHistory,
                onPartialText: onPartialText
            )
        case .openAICompatible:
            let reply = try await sendOpenAICompatible(
                config: config,
                systemInstruction: systemInstruction,
                history: cleanedHistory,
                maxTokens: 4096,
                session: chatSession
            )
            await onPartialText(reply.displayText)
            return reply
        case .appleOnDevice:
            let reply = try await sendAppleOnDevice(
                systemInstruction: systemInstruction,
                history: cleanedHistory
            )
            await onPartialText(reply.displayText)
            return reply
        }
    }

    func sendMessage(
        config: KomaAIConfig,
        systemInstruction: String,
        history: [KomaAIChatMessage]
    ) async throws -> KomaAIChatMessage {
        try await streamMessage(
            config: config,
            systemInstruction: systemInstruction,
            history: history,
            onPartialText: { _ in }
        )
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

    private func buildGeminiContents(from history: [KomaAIChatMessage]) -> [[String: Any]] {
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
        return contents
    }

    private func buildGeminiRequest(
        apiKey: String,
        model: String,
        streaming: Bool,
        systemInstruction: String,
        contents: [[String: Any]],
        thinkingLevel: KomaAIThinkingLevel,
        maxOutputTokens: Int,
        timeout: TimeInterval
    ) throws -> URLRequest {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let action = streaming ? "streamGenerateContent?alt=sse" : "generateContent"
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):\(action)") else {
            throw KomaAIError.invalidURL
        }

        // Strict model-safe generationConfig: NO temperature/topP/topK/penalties/thinkingBudget
        let safeThinking = thinkingLevel.effectiveLevel(for: model)
        let generationConfig: [String: Any] = [
            "maxOutputTokens": maxOutputTokens,
            "thinkingConfig": [
                "thinkingLevel": safeThinking
            ]
        ]

        var payload: [String: Any] = [
            "contents": contents,
            "generationConfig": generationConfig
        ]
        let trimmedSystem = systemInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSystem.isEmpty {
            payload["systemInstruction"] = [
                "parts": [["text": trimmedSystem]]
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(streaming ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    private func streamGeminiWithRecovery(
        config: KomaAIConfig,
        systemInstruction: String,
        history: [KomaAIChatMessage],
        onPartialText: @escaping @Sendable (String) async -> Void
    ) async throws -> KomaAIChatMessage {
        let apiKey = config.sanitizedGeminiKey
        guard !apiKey.isEmpty else { throw KomaAIError.notConfigured }

        let primaryModel = config.trimmedGeminiModel
        let contents = buildGeminiContents(from: history)

        do {
            return try await streamGeminiAttemptLoop(
                apiKey: apiKey,
                model: primaryModel,
                thinkingLevel: config.thinkingLevel,
                systemInstruction: systemInstruction,
                contents: contents,
                maxRetries: 2,
                onPartialText: onPartialText
            )
        } catch KomaAIError.http503(let detail) {
            if primaryModel.lowercased() != KomaAIConfig.defaultGeminiModel {
                return try await streamGeminiAttemptLoop(
                    apiKey: apiKey,
                    model: KomaAIConfig.defaultGeminiModel,
                    thinkingLevel: config.thinkingLevel,
                    systemInstruction: systemInstruction,
                    contents: contents,
                    maxRetries: 1,
                    onPartialText: onPartialText
                )
            }
            throw KomaAIError.http503(detail)
        }
    }

    private func streamGeminiAttemptLoop(
        apiKey: String,
        model: String,
        thinkingLevel: KomaAIThinkingLevel,
        systemInstruction: String,
        contents: [[String: Any]],
        maxRetries: Int,
        onPartialText: @escaping @Sendable (String) async -> Void
    ) async throws -> KomaAIChatMessage {
        let backoffs: [UInt64] = [1_500_000_000, 3_000_000_000]
        var last503Detail: String?

        for attempt in 0...maxRetries {
            try Task.checkCancellation()
            let request = try buildGeminiRequest(
                apiKey: apiKey,
                model: model,
                streaming: true,
                systemInstruction: systemInstruction,
                contents: contents,
                thinkingLevel: thinkingLevel,
                maxOutputTokens: 4096,
                timeout: 25
            )

            let bytes: URLSession.AsyncBytes
            let response: URLResponse
            do {
                (bytes, response) = try await chatSession.bytes(for: request)
            } catch {
                throw mapTransportError(error)
            }

            guard let http = response as? HTTPURLResponse else {
                throw KomaAIError.emptyResponse
            }

            if !(200...299).contains(http.statusCode) {
                var errorData = Data()
                do {
                    for try await b in bytes {
                        errorData.append(b)
                        if errorData.count >= 16_384 { break }
                    }
                } catch {}

                let detail = extractGeminiErrorMessage(from: errorData)
                if http.statusCode == 503 {
                    last503Detail = detail
                    if attempt < maxRetries {
                        let delay = backoffs[min(attempt, backoffs.count - 1)]
                        try await Task.sleep(nanoseconds: delay)
                        continue
                    }
                    throw KomaAIError.http503(detail)
                }
                throw mapHTTPStatus(http.statusCode, detail: detail)
            }

            var accumulatedVisible = ""
            var accumulatedRawParts: [[String: Any]] = []

            do {
                for try await rawLine in bytes.lines {
                    try Task.checkCancellation()
                    let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.hasPrefix("data:") else { continue }
                    let jsonSlice = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if jsonSlice.isEmpty || jsonSlice == "[DONE]" { continue }

                    guard let chunkData = jsonSlice.data(using: .utf8),
                          let json = try? JSONSerialization.jsonObject(with: chunkData) as? [String: Any],
                          let candidates = json["candidates"] as? [[String: Any]],
                          let first = candidates.first,
                          let content = first["content"] as? [String: Any],
                          let parts = content["parts"] as? [[String: Any]] else {
                        continue
                    }

                    var didAppendVisible = false
                    for part in parts {
                        accumulatedRawParts.append(part)
                        if let isThought = part["thought"] as? Bool, isThought {
                            continue
                        }
                        if let textChunk = part["text"] as? String, !textChunk.isEmpty {
                            accumulatedVisible += textChunk
                            didAppendVisible = true
                        }
                    }

                    if didAppendVisible {
                        let preview = parseRecommendedTitles(from: accumulatedVisible).cleanText
                        await onPartialText(preview)
                    }
                }
            } catch is CancellationError {
                if !accumulatedVisible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let parsed = parseRecommendedTitles(from: accumulatedVisible)
                    let rawData = try? JSONSerialization.data(withJSONObject: accumulatedRawParts)
                    return KomaAIChatMessage(
                        role: .assistant,
                        displayText: parsed.cleanText,
                        recommendedTitles: parsed.titles,
                        rawGeminiPartsJSON: rawData
                    )
                }
                throw CancellationError()
            } catch {
                if (error as NSError).code == NSURLErrorCancelled,
                   !accumulatedVisible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let parsed = parseRecommendedTitles(from: accumulatedVisible)
                    let rawData = try? JSONSerialization.data(withJSONObject: accumulatedRawParts)
                    return KomaAIChatMessage(
                        role: .assistant,
                        displayText: parsed.cleanText,
                        recommendedTitles: parsed.titles,
                        rawGeminiPartsJSON: rawData
                    )
                }
                throw mapTransportError(error)
            }

            let finalVisible = accumulatedVisible.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !finalVisible.isEmpty else {
                throw KomaAIError.emptyResponse
            }

            let parsed = parseRecommendedTitles(from: finalVisible)
            let rawData = accumulatedRawParts.isEmpty ? nil : (try? JSONSerialization.data(withJSONObject: accumulatedRawParts))
            return KomaAIChatMessage(
                role: .assistant,
                displayText: parsed.cleanText,
                recommendedTitles: parsed.titles,
                rawGeminiPartsJSON: rawData
            )
        }

        throw KomaAIError.http503(last503Detail)
    }

    private func decodeGeminiResponseData(_ data: Data) throws -> KomaAIChatMessage {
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

    private func mapHTTPStatus(_ code: Int, detail: String?) -> KomaAIError {
        switch code {
        case 401: return .http401(detail)
        case 429: return .http429(detail)
        case 503: return .http503(detail)
        default: return .httpError(code, detail)
        }
    }

    private func mapTransportError(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let aiErr = error as? KomaAIError { return aiErr }
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return CancellationError() }
        return KomaAIError.networkError(ns.code, error.localizedDescription)
    }

    private func extractGeminiErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = json["error"] as? [String: Any],
           let msg = err["message"] as? String {
            let status = err["status"] as? String
            return status.map { "\($0): \(msg)" } ?? msg
        }
        if let rawStr = String(data: data.prefix(240), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawStr.isEmpty {
            return rawStr
        }
        return nil
    }

    // MARK: - OpenAI-Compatible Endpoint (Ollama / Local / Custom)
    private func sendOpenAICompatible(
        config: KomaAIConfig,
        systemInstruction: String,
        history: [KomaAIChatMessage],
        maxTokens: Int,
        session: URLSession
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
            "max_tokens": maxTokens
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = maxTokens <= 64 ? 15 : 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw mapTransportError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw KomaAIError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = extractGeminiErrorMessage(from: data)
            throw mapHTTPStatus(http.statusCode, detail: detail)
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
    private static let bracketRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "\\[\\[([^\\]]+)\\]\\]")
    }()

    func parseRecommendedTitles(from rawText: String) -> (cleanText: String, titles: [String]) {
        guard let regex = Self.bracketRegex else {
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

// MARK: - Trimmed Token-Efficient AniList & Watch-History Context Builder
enum KomaAIContextBuilder {
    static func buildSystemPrompt(
        library: [MediaItem],
        watchHistory: [LocalAnimeWatchRecord] = [],
        localRatings: [String: Int] = [:],
        preferDub: Bool = false,
        focusedItem: MediaItem?,
        spoilerShield: Bool
    ) -> String {
        var lines: [String] = [
            "You are Koma AI, a sharp, concise anime, manga, and manhwa companion inside the Koma iOS app.",
            "Wrap every recommended anime, manga, manhwa, or light novel title in double brackets like [[Title Name]] so Koma renders tappable cards.",
            "NEVER recommend any title listed below as recently watched, active, seen, or dropped."
        ]

        let aniListItems = library.filter { $0.source == .anilist }
        func effectiveScore(_ item: MediaItem) -> Int {
            let local = localRatings[item.id] ?? 0
            return max(item.score, local)
        }

        // 1. Live On-Device Watch Memory (most recently watched episodes & timestamps)
        let recentWatch = watchHistory.prefix(12)
        if !recentWatch.isEmpty {
            let summary = recentWatch.map { rec in
                "\(rec.title) (\(rec.formattedResumeLabel), \(rec.prefersDub ? "Dub" : "Sub"))"
            }.joined(separator: "; ")
            lines.append("Recently watched on-device: \(summary).")
        }

        let dubCount = watchHistory.filter(\.prefersDub).count
        let audioPrefLabel = (preferDub || dubCount > watchHistory.count / 2) ? "English Dub" : "Japanese Sub"
        lines.append("Preferred anime audio: \(audioPrefLabel).")

        // 2. Currently watching / reading on AniList
        let currentItems = aniListItems
            .filter { $0.status == .current }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(14)
        if !currentItems.isEmpty {
            let summary = currentItems.map { "\($0.title) (\($0.unitLabel) \($0.progress)\($0.totalCount.map { "/\($0)" } ?? ""))" }
                .joined(separator: "; ")
            lines.append("Active on AniList: \(summary).")
        }

        // 3. Top favorites (8-10★ merging AniList + local ratings)
        let topFavorites = aniListItems
            .filter { $0.status == .completed || effectiveScore($0) >= 80 }
            .sorted { (effectiveScore($0), $0.updatedAt) > (effectiveScore($1), $1.updatedAt) }
            .prefix(20)
        if !topFavorites.isEmpty {
            let summary = topFavorites.map { item in
                let s = effectiveScore(item)
                return s > 0 ? "\(item.title) [\(String(format: "%.1f", Double(s) / 10.0))★]" : item.title
            }.joined(separator: ", ")
            lines.append("Top-rated favorites: \(summary).")
        }

        // 4. Favorite genres
        var genreCounts: [String: Int] = [:]
        for item in aniListItems where item.status == .completed || item.status == .current || effectiveScore(item) >= 75 {
            for g in item.genres {
                genreCounts[g, default: 0] += 1
            }
        }
        let topGenres = genreCounts.sorted { $0.value > $1.value }.prefix(6).map(\.key)
        if !topGenres.isEmpty {
            lines.append("Favorite genres: \(topGenres.joined(separator: ", ")).")
        }

        // 5. Low-rated (<=5★) & Dropped titles (avoid similar tropes)
        let dislikedOrDropped = aniListItems
            .filter { $0.status == .dropped || (effectiveScore($0) > 0 && effectiveScore($0) <= 50) }
            .prefix(20)
            .map(\.title)
        if !dislikedOrDropped.isEmpty {
            lines.append("Dropped or low-rated (avoid similar tropes): \(dislikedOrDropped.joined(separator: ", ")).")
        }

        // 6. Compact exclusion list (library + local watch history)
        let excludedInTop = Set(topFavorites.map(\.id) + currentItems.map(\.id))
        var seenNames = aniListItems
            .filter { !excludedInTop.contains($0.id) && ($0.status == .completed || $0.status == .paused || $0.status == .planning) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(135)
            .map(\.title)
        let existingTitleSet = Set(seenNames.map { $0.lowercased() } + recentWatch.map { $0.title.lowercased() })
        for rec in watchHistory.dropFirst(12).prefix(15) where !existingTitleSet.contains(rec.title.lowercased()) {
            seenNames.append(rec.title)
        }
        if !seenNames.isEmpty {
            lines.append("Already seen/in library (do not recommend): \(seenNames.joined(separator: ", ")).")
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
                lines.append("Synopsis: \(String(focused.synopsis.prefix(340)))")
            }
            lines.append("User's exact progress: \(unit) \(focused.progress)\(totalStr).")
            if spoilerShield {
                lines.append("SPOILER SHIELD ACTIVE: STRICTLY DO NOT spoil any plot points, twists, character deaths, or reveals past \(unit) \(focused.progress).")
            } else {
                lines.append("Spoiler Shield OFF: Full story discussion permitted if asked.")
            }
        }

        return lines.joined(separator: "\n")
    }
}
