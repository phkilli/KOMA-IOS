import Foundation

struct SeanimeConfig: Codable, Hashable, Sendable {
    var serverURL: String
    var authToken: String

    var normalizedBaseURL: String {
        var trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    var isConfigured: Bool {
        guard !normalizedBaseURL.isEmpty,
              let url = URL(string: normalizedBaseURL),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return false
        }
        return true
    }
}

struct SeanimeServerStatus: Codable, Hashable, Sendable {
    let version: String
    let versionName: String?
    let serverReady: Bool?
    let serverHasPassword: Bool?
}

struct SeanimeProvider: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let lang: String?
    let episodeServers: [String]?
    let supportsDub: Bool?

    var supportsDubAudio: Bool {
        supportsDub ?? false
    }
}

struct SeanimeEpisode: Codable, Identifiable, Hashable, Sendable {
    var id: Int { number }
    let number: Int
    let title: String?
    let image: String?
    let description: String?
}

struct SeanimeSubtitle: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let language: String
    let isDefault: Bool?
}

struct SeanimeVideoSource: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(server ?? "")|\(quality ?? "")|\(url)" }
    let server: String?
    let url: String
    let quality: String?
    let type: String?
    let headers: [String: String]?
    let subtitles: [SeanimeSubtitle]?

    var displayLabel: String {
        let srv = (server?.isEmpty == false) ? server! : "Stream"
        let qual = (quality?.isEmpty == false) ? quality! : (type?.uppercased() ?? "auto")
        if srv.lowercased() == qual.lowercased() {
            return srv
        }
        return "\(srv) · \(qual)"
    }
}

struct SeanimeEpisodeSources: Codable, Hashable, Sendable {
    let number: Int
    let videoSources: [SeanimeVideoSource]
}

enum SeanimeError: LocalizedError {
    case notConfigured
    case invalidURL
    case httpError(Int)
    case emptyResponse
    case noSources

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Seanime server URL is not configured."
        case .invalidURL:
            return "Invalid Seanime server URL."
        case .httpError(let code):
            return "Seanime server returned HTTP \(code)."
        case .emptyResponse:
            return "Seanime returned an empty response."
        case .noSources:
            return "No playable video sources found for this episode."
        }
    }
}

final class SeanimeService: Sendable {
    private func makeRequest(
        config: SeanimeConfig,
        path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        timeout: TimeInterval = 25
    ) throws -> URLRequest {
        guard config.isConfigured else { throw SeanimeError.notConfigured }
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: config.normalizedBaseURL + cleanPath) else {
            throw SeanimeError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let token = config.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SeanimeError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw SeanimeError.httpError(http.statusCode)
        }
        guard !data.isEmpty else {
            throw SeanimeError.emptyResponse
        }
        return data
    }

    func testConnection(config: SeanimeConfig) async throws -> SeanimeServerStatus {
        let req = try makeRequest(config: config, path: "/api/v1/status", method: "GET", timeout: 10)
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<SeanimeServerStatus>.self, from: data)
        return decoded.data
    }

    func fetchProviders(config: SeanimeConfig) async throws -> [SeanimeProvider] {
        let req = try makeRequest(
            config: config,
            path: "/api/v1/extensions/list/onlinestream-provider",
            method: "GET",
            timeout: 15
        )
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<[SeanimeProvider]>.self, from: data)
        return decoded.data
    }

    func fetchEpisodes(
        config: SeanimeConfig,
        anilistId: Int,
        provider: String,
        dub: Bool
    ) async throws -> [SeanimeEpisode] {
        let body: [String: Any] = [
            "mediaId": anilistId,
            "provider": provider,
            "dub": dub
        ]
        let req = try makeRequest(
            config: config,
            path: "/api/v1/onlinestream/episode-list",
            method: "POST",
            body: body,
            timeout: 25
        )
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<SeanimeEpisodeListPayload>.self, from: data)
        return (decoded.data.episodes ?? []).sorted { $0.number < $1.number }
    }

    func fetchEpisodeSources(
        config: SeanimeConfig,
        anilistId: Int,
        episodeNumber: Int,
        provider: String,
        dub: Bool
    ) async throws -> SeanimeEpisodeSources {
        let body: [String: Any] = [
            "mediaId": anilistId,
            "episodeNumber": episodeNumber,
            "provider": provider,
            "dub": dub
        ]
        let req = try makeRequest(
            config: config,
            path: "/api/v1/onlinestream/episode-source",
            method: "POST",
            body: body,
            timeout: 30
        )
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<SeanimeEpisodeSources>.self, from: data)
        if decoded.data.videoSources.isEmpty {
            throw SeanimeError.noSources
        }
        return decoded.data
    }
}

private struct SeanimeEnvelope<T: Decodable>: Decodable {
    let data: T
}

private struct SeanimeEpisodeListPayload: Decodable {
    let episodes: [SeanimeEpisode]?
}
