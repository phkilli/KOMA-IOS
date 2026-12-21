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
        variables: [String: Any] = [:],
        timeout: TimeInterval = 25
    ) async throws -> Data {
        guard config.isConfigured else { throw SuwayomiError.notConfigured }
        guard let url = resolveURL(config: config, path: "/api/graphql") else {
            throw SuwayomiError.invalidURL
        }

        var request = makeRequest(config: config, url: url, method: "POST", timeout: timeout)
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
        let trimmed = searchTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // 1. Check Suwayomi's local DB first (fast and also verifies server connectivity).
        let localResults = try await searchLocalManga(config: config, query: trimmed)

        // 2. Run live remote search across installed Suwayomi sources so any manga can be found directly from iPhone.
        let remoteResults = await searchRemoteSources(config: config, query: trimmed)

        // 3. Merge and deduplicate by manga ID, preserving library state and richer metadata.
        var mergedById: [Int: SuwayomiManga] = [:]
        for manga in localResults {
            mergedById[manga.id] = manga
        }
        for manga in remoteResults {
            if let existing = mergedById[manga.id] {
                let bestChapters: Int?
                if let a = existing.chaptersCount, let b = manga.chaptersCount {
                    bestChapters = max(a, b)
                } else {
                    bestChapters = existing.chaptersCount ?? manga.chaptersCount
                }
                mergedById[manga.id] = SuwayomiManga(
                    id: existing.id,
                    title: existing.title.isEmpty ? manga.title : existing.title,
                    thumbnailUrl: existing.thumbnailUrl ?? manga.thumbnailUrl,
                    inLibrary: existing.inLibrary || manga.inLibrary,
                    sourceName: existing.sourceName ?? manga.sourceName,
                    chaptersCount: bestChapters
                )
            } else {
                mergedById[manga.id] = manga
            }
        }

        return rankSearchResults(Array(mergedById.values), for: trimmed)
    }

    func fetchChapters(
        config: SuwayomiConfig,
        mangaId: Int,
        refreshOnline: Bool = false
    ) async throws -> [SuwayomiChapter] {
        if refreshOnline {
            if let remote = try? await fetchChaptersOnline(config: config, mangaId: mangaId),
               !remote.isEmpty {
                return remote
            }
        }

        let local = try await fetchChaptersLocal(config: config, mangaId: mangaId)
        if !local.isEmpty || refreshOnline {
            return local
        }

        // Newly discovered remote mangas have 0 cached chapters locally—pull them online automatically.
        if let remote = try? await fetchChaptersOnline(config: config, mangaId: mangaId),
           !remote.isEmpty {
            return remote
        }

        return local
    }

    func fetchChapterPages(config: SuwayomiConfig, chapterId: Int) async throws -> [String] {
        let mutation = """
        mutation ($chapterId: Int!) {
          fetchChapterPages(input: { chapterId: $chapterId }) {
            pages
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: mutation, variables: ["chapterId": chapterId], timeout: 35)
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

    // MARK: - Private Search & Chapter Helpers

    private func searchLocalManga(config: SuwayomiConfig, query searchTerm: String) async throws -> [SuwayomiManga] {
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

    private func fetchInstalledSources(config: SuwayomiConfig) async throws -> [SWSourceItem] {
        let gql = """
        query {
          sources {
            nodes {
              id
              name
              displayName
              lang
              isNsfw
            }
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: gql, timeout: 15)
        let decoded = try JSONDecoder().decode(SWSourcesResponse.self, from: data)
        return decoded.data.sources.nodes.filter { $0.id != "0" }
    }

    private func searchRemoteSources(config: SuwayomiConfig, query searchTerm: String) async -> [SuwayomiManga] {
        guard let allSources = try? await fetchInstalledSources(config: config), !allSources.isEmpty else {
            return []
        }

        let preferredLangs: Set<String> = ["en", "all", "multi", "other", "ar"]
        let filteredSources: [SWSourceItem]
        if allSources.count > 16 {
            let preferred = allSources.filter { preferredLangs.contains($0.lang.lowercased()) }
            filteredSources = Array((preferred.isEmpty ? allSources : preferred).prefix(20))
        } else {
            filteredSources = allSources
        }

        let maxConcurrent = 6
        var results: [SuwayomiManga] = []

        await withTaskGroup(of: [SuwayomiManga].self) { group in
            var iterator = filteredSources.makeIterator()

            for _ in 0..<min(maxConcurrent, filteredSources.count) {
                if let source = iterator.next() {
                    group.addTask {
                        await self.searchSingleSource(config: config, source: source, query: searchTerm)
                    }
                }
            }

            while let batch = await group.next() {
                results.append(contentsOf: batch)
                if let nextSource = iterator.next() {
                    group.addTask {
                        await self.searchSingleSource(config: config, source: nextSource, query: searchTerm)
                    }
                }
            }
        }

        return results
    }

    private func searchSingleSource(
        config: SuwayomiConfig,
        source: SWSourceItem,
        query searchTerm: String
    ) async -> [SuwayomiManga] {
        let mutation = """
        mutation ($source: LongString!, $query: String!) {
          fetchSourceManga(input: { source: $source, type: SEARCH, query: $query, page: 1 }) {
            mangas {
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
        let variables: [String: Any] = [
            "source": source.id,
            "query": searchTerm
        ]

        guard let data = try? await executeGraphQL(
            config: config,
            query: mutation,
            variables: variables,
            timeout: 15
        ),
        let decoded = try? JSONDecoder().decode(SWFetchSourceMangaResponse.self, from: data),
        let mangas = decoded.data.fetchSourceManga?.mangas else {
            return []
        }

        let fallbackName = source.displayName ?? source.name
        return mangas.map { $0.toModel(config: config, service: self, fallbackSourceName: fallbackName) }
    }

    private func fetchChaptersOnline(config: SuwayomiConfig, mangaId: Int) async throws -> [SuwayomiChapter] {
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
        let data = try await executeGraphQL(
            config: config,
            query: mutation,
            variables: ["mangaId": mangaId],
            timeout: 35
        )
        let decoded = try JSONDecoder().decode(SWFetchChaptersMutationResponse.self, from: data)
        let fetched = decoded.data.fetchChapters?.chapters ?? []
        return sortChaptersDescending(fetched.map { $0.toModel() })
    }

    private func fetchChaptersLocal(config: SuwayomiConfig, mangaId: Int) async throws -> [SuwayomiChapter] {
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

    private func rankSearchResults(_ mangas: [SuwayomiManga], for query: String) -> [SuwayomiManga] {
        let normalizedQuery = normalizeTitle(query)
        let queryTokens = Set(normalizedQuery.split(separator: " ").map(String.init))

        func matchTier(_ title: String) -> Int {
            let norm = normalizeTitle(title)
            if norm == normalizedQuery { return 0 }
            if norm.hasPrefix(normalizedQuery) { return 1 }
            if norm.contains(normalizedQuery) { return 2 }
            if !queryTokens.isEmpty {
                let titleTokens = Set(norm.split(separator: " ").map(String.init))
                if queryTokens.isSubset(of: titleTokens) { return 3 }
            }
            return 4
        }

        return mangas.sorted { lhs, rhs in
            let lTier = matchTier(lhs.title)
            let rTier = matchTier(rhs.title)
            if lTier != rTier { return lTier < rTier }
            if lhs.inLibrary != rhs.inLibrary { return lhs.inLibrary && !rhs.inLibrary }
            let lCount = lhs.chaptersCount ?? -1
            let rCount = rhs.chaptersCount ?? -1
            if lCount != rCount { return lCount > rCount }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private func normalizeTitle(_ value: String) -> String {
        let folded = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let parts = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return parts.joined(separator: " ")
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

private struct SWSourcesResponse: Decodable {
    let data: SWSourcesData
}

private struct SWSourcesData: Decodable {
    let sources: SWSourceConnection
}

private struct SWSourceConnection: Decodable {
    let nodes: [SWSourceItem]
}

private struct SWSourceItem: Decodable, Sendable {
    let id: String
    let name: String
    let displayName: String?
    let lang: String
    let isNsfw: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, displayName, lang, isNsfw
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let strId = try? c.decode(String.self, forKey: .id) {
            id = strId
        } else {
            id = String(try c.decode(Int64.self, forKey: .id))
        }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? "en"
        isNsfw = try c.decodeIfPresent(Bool.self, forKey: .isNsfw) ?? false
    }
}

private struct SWFetchSourceMangaResponse: Decodable {
    let data: SWFetchSourceMangaData
}

private struct SWFetchSourceMangaData: Decodable {
    let fetchSourceManga: SWFetchSourceMangaPayload?
}

private struct SWFetchSourceMangaPayload: Decodable {
    let mangas: [SWMangaNode]?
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

    func toModel(
        config: SuwayomiConfig,
        service: SuwayomiService,
        fallbackSourceName: String? = nil
    ) -> SuwayomiManga {
        let resolvedThumb = thumbnailUrl.flatMap { service.resolveURL(config: config, path: $0)?.absoluteString }
        return SuwayomiManga(
            id: id,
            title: title,
            thumbnailUrl: resolvedThumb,
            inLibrary: inLibrary ?? false,
            sourceName: source?.displayName ?? fallbackSourceName,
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