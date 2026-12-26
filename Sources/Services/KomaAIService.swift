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

    // MARK: - Twice-Daily Home Recommendations & Worth a Rewatch Generator
    struct TwiceDailyPickCandidate: Codable, Sendable {
        let title: String
        let reason: String
    }

    private struct TwiceDailyJSONResponse: Decodable {
        let pickedForYou: [TwiceDailyPickCandidate]?
        let worthARewatch: [TwiceDailyPickCandidate]?
    }

    func generateTwiceDailyHomePicks(
        config: KomaAIConfig,
        tasteSummary: String,
        rewatchCandidates: [String]
    ) async throws -> (pickedForYou: [TwiceDailyPickCandidate], worthARewatch: [TwiceDailyPickCandidate]) {
        guard config.isConfigured else { throw KomaAIError.notConfigured }

        let rewatchSection: String
        if rewatchCandidates.isEmpty {
            rewatchSection = "User has no eligible completed anime for rewatch yet; return an empty array [] for \"worthARewatch\"."
        } else {
            rewatchSection = """
            Eligible COMPLETED anime for "worthARewatch" (ONLY pick 3 to 5 titles verbatim from this list, never invent outside titles for worthARewatch):
            \(rewatchCandidates.joined(separator: " | "))
            """
        }

        let prompt = """
        Analyze the user's AniList taste profile below and return ONLY valid JSON (no markdown commentary) with two arrays:
        1. "pickedForYou": 10 brand-new anime recommendations tailored to the specific themes, tags, genres, and studios they rate 8-10/10, while strictly avoiding EVERY title in their watched/active/paused/dropped lists and avoiding tropes from their dropped/low-rated shows. Each entry needs "title" (official English or Romaji AniList title) and "reason" (one punchy sentence <= 110 chars explaining why it fits their taste).
        2. "worthARewatch": 3 to 5 anime selected ONLY from the Eligible COMPLETED list below that hold up best for a rewatch, with a tailored 1-line "reason" (<= 110 chars).

        JSON Schema:
        {"pickedForYou":[{"title":"...","reason":"..."}],"worthARewatch":[{"title":"...","reason":"..."}]}

        --- USER TASTE PROFILE ---
        \(tasteSummary)

        --- REWATCH POOL ---
        \(rewatchSection)
        """

        let history = [KomaAIChatMessage(role: .user, displayText: prompt)]
        let reply = try await sendMessage(
            config: config,
            systemInstruction: "You are Koma's anime recommendation engine. Output strictly valid JSON matching the requested schema.",
            history: history
        )

        let raw = reply.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let jsonSlice = Self.extractJSONObjectString(from: raw),
              let data = jsonSlice.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(TwiceDailyJSONResponse.self, from: data) else {
            throw KomaAIError.emptyResponse
        }

        let cleanNew = (decoded.pickedForYou ?? []).compactMap { entry -> TwiceDailyPickCandidate? in
            let t = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "[[", with: "")
                .replacingOccurrences(of: "]]", with: "")
            let r = entry.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            return TwiceDailyPickCandidate(title: t, reason: r.isEmpty ? "Matched to your top-rated anime" : r)
        }

        let cleanRewatch = (decoded.worthARewatch ?? []).compactMap { entry -> TwiceDailyPickCandidate? in
            let t = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "[[", with: "")
                .replacingOccurrences(of: "]]", with: "")
            let r = entry.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            return TwiceDailyPickCandidate(title: t, reason: r.isEmpty ? "High-rated favorite worth revisiting" : r)
        }

        return (cleanNew, cleanRewatch)
    }

    private static func extractJSONObjectString(from raw: String) -> String? {
        var cleaned = raw
        if cleaned.contains("```") {
            cleaned = cleaned
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```JSON", with: "")
                .replacingOccurrences(of: "```", with: "")
        }
        guard let firstBrace = cleaned.firstIndex(of: "{"),
              let lastBrace = cleaned.lastIndex(of: "}"),
              firstBrace <= lastBrace else {
            return nil
        }
        return String(cleaned[firstBrace...lastBrace])
    }
}

// MARK: - Hard Code-Level Watched Exclusion Filter

struct WatchedExclusionIndex: Sendable {
    let excludedAniListIds: Set<Int>
    let excludedNormalizedTitles: Set<String>

    init(library: [MediaItem], watchHistory: [LocalAnimeWatchRecord]) {
        var ids = Set<Int>()
        var titles = Set<String>()

        for item in library {
            guard let status = item.status else { continue }
            // Exclude COMPLETED, CURRENT, PAUSED, and DROPPED (keep PLANNING eligible when browsing/chatting if needed)
            guard status == .completed || status == .current || status == .paused || status == .dropped else {
                continue
            }
            if let alId = item.anilistId {
                ids.insert(alId)
            }
            for candidate in Self.allNames(for: item) {
                let norm = Self.normalizeTitle(candidate)
                if norm.count >= 2 {
                    titles.insert(norm)
                }
            }
        }

        for rec in watchHistory {
            ids.insert(rec.anilistId)
            let norm = Self.normalizeTitle(rec.title)
            if norm.count >= 2 {
                titles.insert(norm)
            }
        }

        self.excludedAniListIds = ids
        self.excludedNormalizedTitles = titles
    }

    func isAlreadyWatched(_ item: MediaItem) -> Bool {
        if let status = item.status,
           (status == .completed || status == .current || status == .paused || status == .dropped) {
            return true
        }
        if let alId = item.anilistId, excludedAniListIds.contains(alId) {
            return true
        }
        for name in Self.allNames(for: item) {
            let norm = Self.normalizeTitle(name)
            if norm.count >= 2 && excludedNormalizedTitles.contains(norm) {
                return true
            }
        }
        return false
    }

    func isTitleStringAlreadyWatched(_ rawTitle: String) -> Bool {
        let norm = Self.normalizeTitle(rawTitle)
        guard norm.count >= 2 else { return false }
        return excludedNormalizedTitles.contains(norm)
    }

    static func userPromptRequestsRewatch(_ prompt: String) -> Bool {
        let lower = prompt.lowercased()
        return lower.contains("rewatch")
            || lower.contains("re-watch")
            || lower.contains("watch again")
            || lower.contains("already watched")
            || lower.contains("from my completed")
            || lower.contains("revisit")
    }

    static func allNames(for item: MediaItem) -> [String] {
        var names: [String] = [item.title]
        if let r = item.romajiTitle, !r.isEmpty { names.append(r) }
        if let n = item.nativeTitle, !n.isEmpty { names.append(n) }
        if let syns = item.synonyms { names.append(contentsOf: syns) }
        return names
    }

    static func normalizeTitle(_ raw: String) -> String {
        let lowered = raw.lowercased()
            .replacingOccurrences(of: "[[", with: "")
            .replacingOccurrences(of: "]]", with: "")
        let scalars = lowered.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }
}

// MARK: - AniList Taste Profile & Watch-History Context Builder

enum KomaAIContextBuilder {
    static func buildTasteProfileSummary(
        library: [MediaItem],
        watchHistory: [LocalAnimeWatchRecord] = [],
        localRatings: [String: Int] = [:],
        preferDub: Bool = false
    ) -> String {
        var lines: [String] = []
        let aniListItems = library.filter { $0.source == .anilist }

        func effectiveScore(_ item: MediaItem) -> Int {
            let local = localRatings[item.id] ?? 0
            return max(item.score, local)
        }

        // 1. Live On-Device Watch Memory
        let recentWatch = watchHistory.prefix(12)
        if !recentWatch.isEmpty {
            let summary = recentWatch.map { rec in
                "\(rec.title) (\(rec.formattedResumeLabel), \(rec.prefersDub ? "Dub" : "Sub"))"
            }.joined(separator: "; ")
            lines.append("Recently watched on-device: \(summary).")
        }

        let dubCount = watchHistory.filter(\.prefersDub).count
        let audioPrefLabel = (preferDub || (watchHistory.count > 0 && dubCount > watchHistory.count / 2))
            ? "English Dub"
            : "Japanese Sub"
        lines.append("Preferred anime audio: \(audioPrefLabel).")

        // 2. Currently watching / reading on AniList
        let currentItems = aniListItems
            .filter { $0.status == .current }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(14)
        if !currentItems.isEmpty {
            let summary = currentItems.map { "\($0.title) (\($0.unitLabel) \($0.progress)\($0.totalCount.map { "/\($0)" } ?? ""))" }
                .joined(separator: "; ")
            lines.append("Currently Watching/Reading (DO NOT recommend): \(summary).")
        }

        // 3. Top-Rated & Favorites (8-10/10)
        let highRatedPool = aniListItems
            .filter { effectiveScore($0) >= 80 || ($0.status == .completed && effectiveScore($0) == 0) }
            .sorted { (effectiveScore($0), $0.updatedAt) > (effectiveScore($1), $1.updatedAt) }
        let topFavorites = highRatedPool.prefix(24)
        if !topFavorites.isEmpty {
            let summary = topFavorites.map { item in
                let s = effectiveScore(item)
                return s > 0 ? "\(item.title) [\(String(format: "%.1f", Double(s) / 10.0))/10]" : item.title
            }.joined(separator: ", ")
            lines.append("Top-rated favorites (8-10/10 — analyze these for taste, DO NOT recommend them as new shows): \(summary).")
        }

        // 4. Recurring Favorite Genres, AniList Tags/Themes, and Preferred Studios
        var genreWeights: [String: Int] = [:]
        var tagWeights: [String: Int] = [:]
        var studioWeights: [String: Int] = [:]

        for item in aniListItems where item.status == .completed || item.status == .current || effectiveScore(item) >= 75 {
            let weight = effectiveScore(item) >= 90 ? 3 : (effectiveScore(item) >= 80 ? 2 : 1)
            for g in item.genres {
                genreWeights[g, default: 0] += weight
            }
            for tag in (item.tags ?? []).prefix(10) {
                tagWeights[tag, default: 0] += weight
            }
            for studio in (item.studios ?? []) {
                studioWeights[studio, default: 0] += weight
            }
        }

        let topGenres = genreWeights.sorted { $0.value > $1.value }.prefix(7).map(\.key)
        if !topGenres.isEmpty {
            lines.append("Favorite genres: \(topGenres.joined(separator: ", ")).")
        }

        let topTags = tagWeights.sorted { $0.value > $1.value }.prefix(12).map(\.key)
        if !topTags.isEmpty {
            lines.append("Loved AniList themes & tropes: \(topTags.joined(separator: ", ")).")
        }

        let topStudios = studioWeights.sorted { $0.value > $1.value }.prefix(6).map(\.key)
        if !topStudios.isEmpty {
            lines.append("Preferred studios: \(topStudios.joined(separator: ", ")).")
        }

        // 5. Low-Rated (<= 5/10) & Dropped Titles + Avoided Tags/Genres
        let dislikedPool = aniListItems.filter {
            $0.status == .dropped || (effectiveScore($0) > 0 && effectiveScore($0) <= 55)
        }
        if !dislikedPool.isEmpty {
            let dislikedNames = dislikedPool.prefix(20).map { item in
                let s = effectiveScore(item)
                let label = item.status == .dropped ? "Dropped" : "\(String(format: "%.1f", Double(s) / 10.0))/10"
                return "\(item.title) (\(label))"
            }.joined(separator: ", ")
            lines.append("Low-rated or Dropped (NEVER recommend, actively avoid similar execution): \(dislikedNames).")

            let lovedTagSet = Set(topTags)
            var dislikedTagCounts: [String: Int] = [:]
            for item in dislikedPool {
                for tag in (item.tags ?? []).prefix(8) where !lovedTagSet.contains(tag) {
                    dislikedTagCounts[tag, default: 0] += 1
                }
            }
            let avoidTags = dislikedTagCounts.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(6).map(\.key)
            if !avoidTags.isEmpty {
                lines.append("Common tags in dropped/disliked shows to avoid: \(avoidTags.joined(separator: ", ")).")
            }
        }

        // 6. Plan to Watch / Read Awareness
        let planningTitles = aniListItems
            .filter { $0.status == .planning }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(25)
            .map(\.title)
        if !planningTitles.isEmpty {
            lines.append("On user's Plan-to-Watch/Read list (only mention if helping them pick from Backlog/Planning): \(planningTitles.joined(separator: ", ")).")
        }

        // 7. Complete Watched / Paused / Dropped Exclusion Set
        let alreadyListedIds = Set(topFavorites.map(\.id) + currentItems.map(\.id) + dislikedPool.prefix(20).map(\.id))
        var excludedNames = aniListItems
            .filter {
                !alreadyListedIds.contains($0.id)
                    && ($0.status == .completed || $0.status == .paused || $0.status == .dropped)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(160)
            .map(\.title)

        let lowerExcluded = Set(
            excludedNames.map { $0.lowercased() }
                + topFavorites.map { $0.title.lowercased() }
                + currentItems.map { $0.title.lowercased() }
                + recentWatch.map { $0.title.lowercased() }
        )
        for rec in watchHistory.dropFirst(12).prefix(25) where !lowerExcluded.contains(rec.title.lowercased()) {
            excludedNames.append(rec.title)
        }
        if !excludedNames.isEmpty {
            lines.append("Other completed/paused/watched titles (STRICTLY DO NOT RECOMMEND unless asked for a rewatch): \(excludedNames.joined(separator: ", ")).")
        }

        return lines.joined(separator: "\n")
    }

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
            "STRICT GUARDRAIL: NEVER recommend any anime or manga from the user's COMPLETED, CURRENT, PAUSED, or DROPPED lists (or on-device watch history) unless the user explicitly asks for a rewatch!",
            "Ground recommendations in the specific genres, AniList tags/themes, and animation studios from their 8-10/10 favorites while steering clear of patterns in their dropped/low-rated titles."
        ]

        let tasteProfile = buildTasteProfileSummary(
            library: library,
            watchHistory: watchHistory,
            localRatings: localRatings,
            preferDub: preferDub
        )
        if !tasteProfile.isEmpty {
            lines.append(tasteProfile)
        }

        if let focused = focusedItem {
            let unit = focused.category == .manga ? "Chapter" : "Episode"
            let totalStr = focused.totalCount.map { " of \($0)" } ?? ""
            lines.append("--- FOCUSED TITLE ---")
            lines.append("Title: \(focused.title) (\(focused.badgeText))")
            if !focused.genres.isEmpty {
                lines.append("Genres: \(focused.genres.joined(separator: ", "))")
            }
            if let tags = focused.tags, !tags.isEmpty {
                lines.append("Themes/Tags: \(tags.prefix(8).joined(separator: ", "))")
            }
            if let studios = focused.studios, !studios.isEmpty {
                lines.append("Studio: \(studios.joined(separator: ", "))")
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
