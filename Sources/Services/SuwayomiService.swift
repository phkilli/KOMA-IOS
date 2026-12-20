import Foundation

struct SuwayomiConfig: Codable, Hashable, Sendable {
    var serverURL: String
    var username: String
    var password: String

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

    var basicAuthHeader: String? {
        guard !username.isEmpty || !password.isEmpty else { return nil }
        let raw = "\(username):\(password)"
        guard let data = raw.data(using: .utf8) else { return nil }
        return "Basic \(data.base64EncodedString())"
    }
}

struct SuwayomiServerInfo: Codable, Hashable, Sendable {
    let name: String
    let version: String
    let revision: String?
}

struct SuwayomiManga: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let thumbnailUrl: String?
    let inLibrary: Bool
    let sourceName: String?
    let chaptersCount: Int?
}

struct SuwayomiChapter: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let mangaId: Int
    let name: String
    let chapterNumber: Double
    let isRead: Bool
    let isDownloaded: Bool
    let pageCount: Int
    let scanlator: String?
    let uploadDate: String?
    let lastPageRead: Int

    var formattedChapterNumber: String {
        if chapterNumber.rounded() == chapterNumber {
            return String(Int(chapterNumber))
        }
        return String(format: "%.1f", chapterNumber)
    }

    var sanitizedFolderNumber: String {
        formattedChapterNumber
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
    }
}

enum SuwayomiError: LocalizedError {
    case notConfigured
    case invalidURL
    case httpError(Int)
    case graphQLError(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Suwayomi server URL is not configured."
        case .invalidURL:
            return "Invalid Suwayomi URL."
        case .httpError(let code):
            return "Suwayomi server returned HTTP \(code)."
        case .graphQLError(let message):
            return "Suwayomi error: \(message)"
        case .emptyResponse:
            return "Suwayomi returned an empty response."
        }
    }
}

final class SuwayomiService: Sendable {
    func resolveURL(config: SuwayomiConfig, path: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        guard config.isConfigured else { return nil }
        let cleanPath = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
        return URL(string: config.normalizedBaseURL + cleanPath)
    }

    func makeRequest(
        config: SuwayomiConfig,
        url: URL,
        method: String = "GET",
        timeout: TimeInterval = 25
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let auth = config.basicAuthHeader {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    func executeGraphQL(
        config: SuwayomiConfig,
        query: String,
        variables: [String: Any] = [:]
    ) async throws -> Data {
        guard config.isConfigured else { throw SuwayomiError.notConfigured }
        guard let url = resolveURL(config: config, path: "/api/graphql") else {
            throw SuwayomiError.invalidURL
        }

        var request = makeRequest(config: config, url: url, method: "POST", timeout: 25)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let payload: [String: Any] = [
            "query": query,
            "variables": variables
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SuwayomiError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw SuwayomiError.httpError(http.statusCode)
        }

        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errors = json["errors"] as? [[String: Any]],
           let firstMessage = errors.first?["message"] as? String {
            throw SuwayomiError.graphQLError(firstMessage)
        }

        return data
    }

    func testConnection(config: SuwayomiConfig) async throws -> SuwayomiServerInfo {
        let query = """
        query {
          aboutServer {
            name
            version
            revision
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: query)
        let decoded = try JSONDecoder().decode(SWAboutServerResponse.self, from: data)
        return decoded.data.aboutServer
    }

    func fetchLibraryManga(config: SuwayomiConfig) async throws -> [SuwayomiManga] {
        let query = """
        query {
          mangas(condition: { inLibrary: true }) {
            nodes {
              id
              title
              thumbnailUrl
              inLibrary
              source { displayName }
              chapters { totalCount }
            }
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: query)
        let decoded = try JSONDecoder().decode(SWMangasResponse.self, from: data)
        return decoded.data.mangas.nodes.map { $0.toModel(config: config, service: self) }
    }

    func searchManga(config: SuwayomiConfig, query searchTerm: String) async throws -> [SuwayomiManga] {
        let gql = """
        query ($q: String!) {
          mangas(filter: { title: { includesInsensitive: $q } }) {
            nodes {
              id
              title
              thumbnailUrl
              inLibrary
              source { displayName }
              chapters { totalCount }
            }
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: gql, variables: ["q": searchTerm])
        let decoded = try JSONDecoder().decode(SWMangasResponse.self, from: data)
        return decoded.data.mangas.nodes.map { $0.toModel(config: config, service: self) }
    }

    func fetchChapters(
        config: SuwayomiConfig,
        mangaId: Int,
        refreshOnline: Bool = false
    ) async throws -> [SuwayomiChapter] {
        if refreshOnline {
            let mutation = """
            mutation ($mangaId: Int!) {
              fetchChapters(input: { mangaId: $mangaId }) {
                chapters {
                  id
                  mangaId
                  name
                  chapterNumber
                  isRead
                  isDownloaded
                  pageCount
                  scanlator
                  uploadDate
                  lastPageRead
                }
              }
            }
            """
            if let data = try? await executeGraphQL(config: config, query: mutation, variables: ["mangaId": mangaId]),
               let decoded = try? JSONDecoder().decode(SWFetchChaptersMutationResponse.self, from: data),
               let fetched = decoded.data.fetchChapters?.chapters,
               !fetched.isEmpty {
                return sortChaptersDescending(fetched.map { $0.toModel() })
            }
        }

        let query = """
        query ($mangaId: Int!) {
          chapters(condition: { mangaId: $mangaId }, orderBy: SOURCE_ORDER, orderByType: DESC) {
            nodes {
              id
              mangaId
              name
              chapterNumber
              isRead
              isDownloaded
              pageCount
              scanlator
              uploadDate
              lastPageRead
            }
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: query, variables: ["mangaId": mangaId])
        let decoded = try JSONDecoder().decode(SWChaptersResponse.self, from: data)
        return sortChaptersDescending(decoded.data.chapters.nodes.map { $0.toModel() })
    }

    func fetchChapterPages(config: SuwayomiConfig, chapterId: Int) async throws -> [String] {
        let mutation = """
        mutation ($chapterId: Int!) {
          fetchChapterPages(input: { chapterId: $chapterId }) {
            pages
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: mutation, variables: ["chapterId": chapterId])
        let decoded = try JSONDecoder().decode(SWFetchPagesResponse.self, from: data)
        let rawPages = decoded.data.fetchChapterPages?.pages ?? []
        let resolved = rawPages.compactMap { resolveURL(config: config, path: $0)?.absoluteString }
        if resolved.isEmpty {
            throw SuwayomiError.emptyResponse
        }
        return resolved
    }

    func markChapterRead(
        config: SuwayomiConfig,
        chapterId: Int,
        isRead: Bool = true,
        lastPageRead: Int = 0
    ) async throws {
        let mutation = """
        mutation ($id: Int!, $isRead: Boolean!, $lastPageRead: Int!) {
          updateChapter(input: { id: $id, patch: { isRead: $isRead, lastPageRead: $lastPageRead } }) {
            chapter {
              id
              isRead
              lastPageRead
            }
          }
        }
        """
        let variables: [String: Any] = [
            "id": chapterId,
            "isRead": isRead,
            "lastPageRead": max(0, lastPageRead)
        ]
        _ = try await executeGraphQL(config: config, query: mutation, variables: variables)
    }

    func downloadImageData(config: SuwayomiConfig, urlString: String) async throws -> Data {
        guard let url = resolveURL(config: config, path: urlString) else {
            throw SuwayomiError.invalidURL
        }
        let request = makeRequest(config: config, url: url, method: "GET", timeout: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SuwayomiError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw SuwayomiError.httpError(http.statusCode)
        }
        guard !data.isEmpty else {
            throw SuwayomiError.emptyResponse
        }
        return data
    }

    private func sortChaptersDescending(_ chapters: [SuwayomiChapter]) -> [SuwayomiChapter] {
        chapters.sorted {
            if $0.chapterNumber != $1.chapterNumber {
                return $0.chapterNumber > $1.chapterNumber
            }
            return $0.id > $1.id
        }
    }
}

// MARK: - GraphQL Decodable Models
private struct SWAboutServerResponse: Decodable {
    let data: SWAboutServerData
}

private struct SWAboutServerData: Decodable {
    let aboutServer: SuwayomiServerInfo
}

private struct SWMangasResponse: Decodable {
    let data: SWMangasData
}

private struct SWMangasData: Decodable {
    let mangas: SWMangaConnection
}

private struct SWMangaConnection: Decodable {
    let nodes: [SWMangaNode]
}

private struct SWMangaNode: Decodable {
    let id: Int
    let title: String
    let thumbnailUrl: String?
    let inLibrary: Bool?
    let source: SWSourceRef?
    let chapters: SWChapterCountRef?

    func toModel(config: SuwayomiConfig, service: SuwayomiService) -> SuwayomiManga {
        let resolvedThumb = thumbnailUrl.flatMap { service.resolveURL(config: config, path: $0)?.absoluteString }
        return SuwayomiManga(
            id: id,
            title: title,
            thumbnailUrl: resolvedThumb,
            inLibrary: inLibrary ?? false,
            sourceName: source?.displayName,
            chaptersCount: chapters?.totalCount
        )
    }
}

private struct SWSourceRef: Decodable {
    let displayName: String?
}

private struct SWChapterCountRef: Decodable {
    let totalCount: Int?
}

private struct SWChaptersResponse: Decodable {
    let data: SWChaptersData
}

private struct SWChaptersData: Decodable {
    let chapters: SWChapterConnection
}

private struct SWChapterConnection: Decodable {
    let nodes: [SWChapterNode]
}

private struct SWFetchChaptersMutationResponse: Decodable {
    let data: SWFetchChaptersMutationData
}

private struct SWFetchChaptersMutationData: Decodable {
    let fetchChapters: SWFetchChaptersPayload?
}

private struct SWFetchChaptersPayload: Decodable {
    let chapters: [SWChapterNode]
}

private struct SWChapterNode: Decodable {
    let id: Int
    let mangaId: Int
    let name: String
    let chapterNumber: Double
    let isRead: Bool?
    let isDownloaded: Bool?
    let pageCount: Int?
    let scanlator: String?
    let uploadDate: String?
    let lastPageRead: Int?

    enum CodingKeys: String, CodingKey {
        case id, mangaId, name, chapterNumber, isRead, isDownloaded, pageCount, scanlator, uploadDate, lastPageRead
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        mangaId = try c.decode(Int.self, forKey: .mangaId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Chapter"
        chapterNumber = try c.decodeIfPresent(Double.self, forKey: .chapterNumber) ?? 0
        isRead = try c.decodeIfPresent(Bool.self, forKey: .isRead)
        isDownloaded = try c.decodeIfPresent(Bool.self, forKey: .isDownloaded)
        pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount)
        scanlator = try c.decodeIfPresent(String.self, forKey: .scanlator)
        lastPageRead = try c.decodeIfPresent(Int.self, forKey: .lastPageRead)

        if let str = try? c.decodeIfPresent(String.self, forKey: .uploadDate) {
            uploadDate = str
        } else if let num = try? c.decodeIfPresent(Int64.self, forKey: .uploadDate) {
            uploadDate = String(num)
        } else {
            uploadDate = nil
        }
    }

    func toModel() -> SuwayomiChapter {
        SuwayomiChapter(
            id: id,
            mangaId: mangaId,
            name: name,
            chapterNumber: chapterNumber,
            isRead: isRead ?? false,
            isDownloaded: isDownloaded ?? false,
            pageCount: pageCount ?? 0,
            scanlator: scanlator,
            uploadDate: uploadDate,
            lastPageRead: lastPageRead ?? 0
        )
    }
}

private struct SWFetchPagesResponse: Decodable {
    let data: SWFetchPagesData
}

private struct SWFetchPagesData: Decodable {
    let fetchChapterPages: SWFetchPagesPayload?
}

private struct SWFetchPagesPayload: Decodable {
    let pages: [String]?
}
