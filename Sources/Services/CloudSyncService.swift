import Foundation

struct TimestampedLocalRating: Codable, Hashable, Sendable {
    var score100: Int
    var note: String?
    var updatedAt: Date
}

struct KomaSyncPayload: Codable, Sendable {
    var version: Int = 1
    var exportedAt: Date
    var watchHistory: [Int: LocalAnimeWatchRecord]
    var localRatings: [String: TimestampedLocalRating]
    var homeSeanimeURL: String?
    var homeSuwayomiURL: String?
    var remoteSeanimeURL: String?
    var remoteSuwayomiURL: String?
    var suwayomiPreferredLanguages: [String]?
    var directRepoURLs: [String]? = nil
    var enabledDirectModuleIds: [String]? = nil
    var sourceMappings: SourceMappingsSnapshot? = nil
    var savedForLater: [SavedMediaItem]? = nil
    var watchTime: WatchTimeSyncPayload? = nil
}

enum CloudSyncError: LocalizedError {
    case missingToken
    case invalidResponse
    case httpError(Int, String?)
    case gistNotFound
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Add a GitHub Personal Access Token (gist scope) in Settings first."
        case .invalidResponse:
            return "Invalid response from GitHub Gist API."
        case .httpError(let code, let detail):
            if let detail, !detail.isEmpty {
                return "GitHub HTTP \(code): \(detail)"
            }
            return "GitHub Gist API returned HTTP \(code)."
        case .gistNotFound:
            return "Sync Gist not found. Clear Gist ID to auto-create a new private Gist."
        case .decodingFailed:
            return "Sync payload JSON could not be decoded."
        }
    }
}

final class CloudSyncService: Sendable {
    static let syncFilename = "koma_sync_v1.json"

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func encodePayload(_ payload: KomaSyncPayload) throws -> String {
        let data = try Self.makeEncoder().encode(payload)
        guard let str = String(data: data, encoding: .utf8) else {
            throw CloudSyncError.decodingFailed
        }
        return str
    }

    func decodePayload(from jsonString: String) throws -> KomaSyncPayload {
        guard let data = jsonString.data(using: .utf8) else {
            throw CloudSyncError.decodingFailed
        }
        return try Self.makeDecoder().decode(KomaSyncPayload.self, from: data)
    }

    func discoverGistId(token: String) async throws -> String? {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw CloudSyncError.missingToken }

        let url = URL(string: "https://api.github.com/gists?per_page=100")!
        let req = makeRequest(url: url, method: "GET", token: cleanToken)
        let data = try await perform(req)

        guard let gists = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CloudSyncError.invalidResponse
        }

        for gist in gists {
            if let files = gist["files"] as? [String: Any],
               files[Self.syncFilename] != nil,
               let id = gist["id"] as? String {
                return id
            }
        }
        return nil
    }

    func createPrivateGist(token: String, payload: KomaSyncPayload) async throws -> String {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw CloudSyncError.missingToken }

        let content = try encodePayload(payload)
        let body: [String: Any] = [
            "description": "Koma iOS/iPadOS Watch Memory & Sync",
            "public": false,
            "files": [
                Self.syncFilename: [
                    "content": content
                ]
            ]
        ]

        let url = URL(string: "https://api.github.com/gists")!
        var req = makeRequest(url: url, method: "POST", token: cleanToken)
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await perform(req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String else {
            throw CloudSyncError.invalidResponse
        }
        return id
    }

    func pullPayload(token: String, gistId: String) async throws -> KomaSyncPayload? {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw CloudSyncError.missingToken }
        guard !cleanId.isEmpty else { return nil }

        let url = URL(string: "https://api.github.com/gists/\(cleanId)")!
        let req = makeRequest(url: url, method: "GET", token: cleanToken)
        let data = try await perform(req)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = json["files"] as? [String: Any],
              let fileObj = files[Self.syncFilename] as? [String: Any],
              let content = fileObj["content"] as? String else {
            return nil
        }

        return try decodePayload(from: content)
    }

    func pushPayload(token: String, gistId: String, payload: KomaSyncPayload) async throws {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw CloudSyncError.missingToken }
        guard !cleanId.isEmpty else { throw CloudSyncError.gistNotFound }

        let content = try encodePayload(payload)
        let body: [String: Any] = [
            "files": [
                Self.syncFilename: [
                    "content": content
                ]
            ]
        ]

        let url = URL(string: "https://api.github.com/gists/\(cleanId)")!
        var req = makeRequest(url: url, method: "PATCH", token: cleanToken)
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await perform(req)
    }

    private func makeRequest(url: URL, method: String, token: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("Koma-iOS", forHTTPHeaderField: "User-Agent")
        if method == "POST" || method == "PATCH" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CloudSyncError.invalidResponse
        }
        if http.statusCode == 404 {
            throw CloudSyncError.gistNotFound
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw CloudSyncError.httpError(http.statusCode, msg)
        }
        return data
    }
}
