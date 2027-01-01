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
    var sourceId: String? = nil
    var isNsfwSource: Bool = false
}

enum SuwayomiSourceSearchEvent: Sendable {
    case progress(completed: Int, total: Int, sourceName: String)
    case sourceMatches(sourceId: String, sourceName: String, mangas: [SuwayomiManga])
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

struct SuwayomiSourceInfo: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let displayName: String?
    let lang: String
    let isNsfw: Bool
}

struct SuwayomiExtension: Codable, Identifiable, Hashable, Sendable {
    var id: String { pkgName }
    let pkgName: String
    let name: String
    let lang: String
    let versionName: String
    let isInstalled: Bool
    let hasUpdate: Bool
    let isObsolete: Bool
    let isNsfw: Bool
    let iconUrl: String?
    let repo: String?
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

private actor SuwayomiSourceHealthCache {
    private var failedSourceIds: Set<String> = []

    func markFailed(_ id: String) {
        failedSourceIds.insert(id)
    }

    func markSucceeded(_ id: String) {
        failedSourceIds.remove(id)
    }

    func isFailed(_ id: String) -> Bool {
        failedSourceIds.contains(id)
    }
}

final class SuwayomiService: Sendable {
    private let sourceHealth = SuwayomiSourceHealthCache()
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

    func fetchLibraryManga(config: SuwayomiConfig, includeNsfw: Bool = false) async throws -> [SuwayomiManga] {
        let query = """
        query {
          mangas(condition: { inLibrary: true }) {
            nodes {
              id
              title
              thumbnailUrl
              inLibrary
              source { id displayName isNsfw }
              chapters { totalCount }
            }
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: query)
        let decoded = try JSONDecoder().decode(SWMangasResponse.self, from: data)
        let mapped = decoded.data.mangas.nodes.map { $0.toModel(config: config, service: self) }
        return includeNsfw ? mapped : mapped.filter { !$0.isNsfwSource }
    }

    func fetchInstalledSourcesPublic(config: SuwayomiConfig, includeNsfw: Bool = false) async throws -> [SuwayomiSourceInfo] {
        let nodes = try await fetchInstalledSources(config: config)
        return nodes
            .filter { includeNsfw || !$0.isNsfw }
            .map { SuwayomiSourceInfo(id: $0.id, name: $0.name, displayName: $0.displayName, lang: $0.lang, isNsfw: $0.isNsfw) }
    }

    func searchManga(
        config: SuwayomiConfig,
        query searchTerm: String,
        alternativeQueries: [String] = [],
        preferredLanguages: [String] = ["en", "all", "multi", "ar"],
        includeNsfw: Bool = false,
        prioritySourceIds: [String] = [],
        excludedSourceIds: Set<String> = []
    ) async throws -> [SuwayomiManga] {
        let rawCandidates = [searchTerm] + alternativeQueries
        var seenNorm = Set<String>()
        var uniqueQueries: [String] = []
        for candidate in rawCandidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = normalizeTitle(trimmed)
            guard !trimmed.isEmpty, !norm.isEmpty, seenNorm.insert(norm).inserted else { continue }
            uniqueQueries.append(trimmed)
        }
        guard let primaryQuery = uniqueQueries.first else { return [] }

        // 1. Check Suwayomi's local DB first (fast and also verifies server connectivity).
        var localResults = try await searchLocalManga(config: config, query: primaryQuery, includeNsfw: includeNsfw)
        if uniqueQueries.count > 1 {
            for alt in uniqueQueries.dropFirst().prefix(2) {
                if let extraLocal = try? await searchLocalManga(config: config, query: alt, includeNsfw: includeNsfw) {
                    localResults.append(contentsOf: extraLocal)
                }
            }
        }

        // 2. Run live remote search across installed Suwayomi sources so any manga can be found directly from iPhone.
        var remoteResults = await searchRemoteSources(
            config: config,
            query: primaryQuery,
            preferredLanguages: preferredLanguages,
            includeNsfw: includeNsfw,
            prioritySourceIds: prioritySourceIds,
            excludedSourceIds: excludedSourceIds
        )

        // If primary query (e.g. English) had no exact/prefix hit, try the Romaji/alternate title remotely.
        if !hasStrongMatch(localResults + remoteResults, for: primaryQuery),
           let altQuery = uniqueQueries.dropFirst().first {
            let altRemote = await searchRemoteSources(
                config: config,
                query: altQuery,
                preferredLanguages: preferredLanguages,
                includeNsfw: includeNsfw,
                prioritySourceIds: prioritySourceIds,
                excludedSourceIds: excludedSourceIds
            )
            remoteResults.append(contentsOf: altRemote)
        }

        // 3. Merge and deduplicate by manga ID, preserving library state and richer metadata.
        var mergedById: [Int: SuwayomiManga] = [:]
        for manga in localResults + remoteResults {
            if !includeNsfw && manga.isNsfwSource { continue }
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
                    chaptersCount: bestChapters,
                    sourceId: existing.sourceId ?? manga.sourceId,
                    isNsfwSource: existing.isNsfwSource || manga.isNsfwSource
                )
            } else {
                mergedById[manga.id] = manga
            }
        }

        return rankSearchResults(Array(mergedById.values), for: uniqueQueries)
    }

    func searchSourcesStreaming(
        config: SuwayomiConfig,
        query searchTerm: String,
        alternativeQueries: [String] = [],
        preferredLanguages: [String] = ["en", "all", "multi", "ar"],
        includeNsfw: Bool = false,
        prioritySourceIds: [String] = [],
        excludedSourceIds: Set<String> = []
    ) -> AsyncStream<SuwayomiSourceSearchEvent> {
        let rawCandidates = [searchTerm] + alternativeQueries
        var seenNorm = Set<String>()
        var uniqueQueries: [String] = []
        for candidate in rawCandidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = normalizeTitle(trimmed)
            guard !trimmed.isEmpty, !norm.isEmpty, seenNorm.insert(norm).inserted else { continue }
            uniqueQueries.append(trimmed)
        }

        return AsyncStream { continuation in
            let task = Task {
                guard let primaryQuery = uniqueQueries.first, config.isConfigured else {
                    continuation.finish()
                    return
                }

                // Yield local DB matches immediately if any
                if let local = try? await self.searchLocalManga(config: config, query: primaryQuery, includeNsfw: includeNsfw),
                   !local.isEmpty {
                    let grouped = Dictionary(grouping: local) { $0.sourceId ?? "local" }
                    for (srcId, items) in grouped {
                        let name = items.first?.sourceName ?? "Library"
                        continuation.yield(.sourceMatches(sourceId: srcId, sourceName: name, mangas: items))
                    }
                }

                guard let allSources = try? await self.fetchInstalledSources(config: config), !allSources.isEmpty else {
                    continuation.finish()
                    return
                }

                let targetSources = await self.selectTargetSources(
                    from: allSources,
                    preferredLanguages: preferredLanguages,
                    includeNsfw: includeNsfw,
                    prioritySourceIds: prioritySourceIds,
                    excludedSourceIds: excludedSourceIds,
                    limit: 28
                )

                guard !targetSources.isEmpty else {
                    continuation.finish()
                    return
                }

                let total = targetSources.count
                let maxConcurrent = 3
                let altQuery = uniqueQueries.dropFirst().first
                var completed = 0

                await withTaskGroup(of: (SWSourceItem, [SuwayomiManga]).self) { group in
                    var iterator = targetSources.makeIterator()

                    func enqueueNext() {
                        guard !Task.isCancelled, let src = iterator.next() else { return }
                        group.addTask {
                            var hits = await self.searchSingleSource(config: config, source: src, query: primaryQuery, timeout: 7)
                            if hits.isEmpty, let altQuery, !Task.isCancelled {
                                hits = await self.searchSingleSource(config: config, source: src, query: altQuery, timeout: 7)
                            }
                            return (src, hits)
                        }
                    }

                    for _ in 0..<min(maxConcurrent, total) {
                        enqueueNext()
                    }

                    for await (src, hits) in group {
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        completed += 1
                        let srcName = src.displayName ?? src.name
                        if !hits.isEmpty {
                            continuation.yield(.sourceMatches(sourceId: src.id, sourceName: srcName, mangas: hits))
                        }
                        continuation.yield(.progress(completed: completed, total: total, sourceName: srcName))
                        enqueueNext()
                    }
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Repo & Extension Management
    func fetchExtensionRepos(config: SuwayomiConfig) async throws -> [String] {
        let query = """
        query {
          settings {
            extensionRepos
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: query, timeout: 15)
        let decoded = try JSONDecoder().decode(SWSettingsReposResponse.self, from: data)
        return decoded.data.settings.extensionRepos
    }

    func setExtensionRepos(config: SuwayomiConfig, repos: [String]) async throws -> [String] {
        let mutation = """
        mutation ($repos: [String!]!) {
          setSettings(input: { settings: { extensionRepos: $repos } }) {
            settings {
              extensionRepos
            }
          }
        }
        """
        let data = try await executeGraphQL(
            config: config,
            query: mutation,
            variables: ["repos": repos],
            timeout: 20
        )
        let decoded = try JSONDecoder().decode(SWSetSettingsReposResponse.self, from: data)
        return decoded.data.setSettings?.settings.extensionRepos ?? repos
    }

    func addExtensionRepo(config: SuwayomiConfig, repoURL: String) async throws -> [String] {
        let trimmed = repoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              parsed.host != nil else {
            throw SuwayomiError.graphQLError("Enter a valid http:// or https:// repo URL.")
        }

        var current = try await fetchExtensionRepos(config: config)
        if current.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return current
        }
        current.append(trimmed)
        return try await setExtensionRepos(config: config, repos: current)
    }

    func removeExtensionRepo(config: SuwayomiConfig, repoURL: String) async throws -> [String] {
        let current = try await fetchExtensionRepos(config: config)
        let updated = current.filter { $0.caseInsensitiveCompare(repoURL) != .orderedSame }
        return try await setExtensionRepos(config: config, repos: updated)
    }

    func fetchExtensions(config: SuwayomiConfig, refreshRemote: Bool = false) async throws -> [SuwayomiExtension] {
        if refreshRemote {
            let mutation = """
            mutation {
              fetchExtensions(input: {}) {
                extensions {
                  pkgName
                  name
                  lang
                  versionName
                  isInstalled
                  hasUpdate
                  isObsolete
                  isNsfw
                  iconUrl
                  repo
                }
              }
            }
            """
            let data = try await executeGraphQL(config: config, query: mutation, timeout: 45)
            let decoded = try JSONDecoder().decode(SWFetchExtensionsResponse.self, from: data)
            let list = decoded.data.fetchExtensions?.extensions ?? []
            return list.map { $0.toModel(config: config, service: self) }
        } else {
            let query = """
            query {
              extensions {
                nodes {
                  pkgName
                  name
                  lang
                  versionName
                  isInstalled
                  hasUpdate
                  isObsolete
                  isNsfw
                  iconUrl
                  repo
                }
              }
            }
            """
            let data = try await executeGraphQL(config: config, query: query, timeout: 20)
            let decoded = try JSONDecoder().decode(SWExtensionsResponse.self, from: data)
            return decoded.data.extensions.nodes.map { $0.toModel(config: config, service: self) }
        }
    }

    func updateExtension(
        config: SuwayomiConfig,
        pkgName: String,
        install: Bool = false,
        update: Bool = false,
        uninstall: Bool = false
    ) async throws -> SuwayomiExtension? {
        let mutation = """
        mutation ($id: String!, $install: Boolean, $update: Boolean, $uninstall: Boolean) {
          updateExtension(input: { id: $id, patch: { install: $install, update: $update, uninstall: $uninstall } }) {
            extension {
              pkgName
              name
              lang
              versionName
              isInstalled
              hasUpdate
              isObsolete
              isNsfw
              iconUrl
              repo
            }
          }
        }
        """
        let variables: [String: Any] = [
            "id": pkgName,
            "install": install,
            "update": update,
            "uninstall": uninstall
        ]
        let data = try await executeGraphQL(config: config, query: mutation, variables: variables, timeout: 45)
        let decoded = try JSONDecoder().decode(SWUpdateExtensionResponse.self, from: data)
        return decoded.data.updateExtension?.updatedExtension?.toModel(config: config, service: self)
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

    private func searchLocalManga(config: SuwayomiConfig, query searchTerm: String, includeNsfw: Bool = false) async throws -> [SuwayomiManga] {
        let gql = """
        query ($q: String!) {
          mangas(filter: { title: { includesInsensitive: $q } }) {
            nodes {
              id
              title
              thumbnailUrl
              inLibrary
              source { id displayName isNsfw }
              chapters { totalCount }
            }
          }
        }
        """
        let data = try await executeGraphQL(config: config, query: gql, variables: ["q": searchTerm])
        let decoded = try JSONDecoder().decode(SWMangasResponse.self, from: data)
        let mapped = decoded.data.mangas.nodes.map { $0.toModel(config: config, service: self) }
        return includeNsfw ? mapped : mapped.filter { !$0.isNsfwSource }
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

    private func selectTargetSources(
        from allSources: [SWSourceItem],
        preferredLanguages: [String],
        includeNsfw: Bool,
        prioritySourceIds: [String],
        excludedSourceIds: Set<String>,
        limit: Int = 20
    ) async -> [SWSourceItem] {
        let safeFiltered = allSources.filter { src in
            if !includeNsfw && src.isNsfw { return false }
            if excludedSourceIds.contains(src.id) { return false }
            return true
        }

        let langSet = Set(preferredLanguages.map { $0.lowercased() }.filter { !$0.isEmpty })
        let langFiltered: [SWSourceItem]
        if langSet.isEmpty {
            langFiltered = safeFiltered
        } else {
            let matching = safeFiltered.filter { langSet.contains($0.lang.lowercased()) }
            langFiltered = matching.isEmpty ? safeFiltered : matching
        }

        // Skip sources that already failed during this app session so dead extensions never stall searches.
        var healthySources: [SWSourceItem] = []
        healthySources.reserveCapacity(langFiltered.count)
        for src in langFiltered {
            if !(await sourceHealth.isFailed(src.id)) {
                healthySources.append(src)
            }
        }
        let pool = healthySources.isEmpty ? langFiltered : healthySources
        let priorityOrder = Dictionary(uniqueKeysWithValues: prioritySourceIds.enumerated().map { ($1, $0) })
        let sorted = pool.sorted { lhs, rhs in
            let lPri = priorityOrder[lhs.id] ?? Int.max
            let rPri = priorityOrder[rhs.id] ?? Int.max
            if lPri != rPri { return lPri < rPri }
            return (lhs.displayName ?? lhs.name).localizedCaseInsensitiveCompare(rhs.displayName ?? rhs.name) == .orderedAscending
        }
        return Array(sorted.prefix(limit))
    }

    private func searchRemoteSources(
        config: SuwayomiConfig,
        query searchTerm: String,
        preferredLanguages: [String],
        includeNsfw: Bool = false,
        prioritySourceIds: [String] = [],
        excludedSourceIds: Set<String> = []
    ) async -> [SuwayomiManga] {
        guard let allSources = try? await fetchInstalledSources(config: config), !allSources.isEmpty else {
            return []
        }

        let targetSources = await selectTargetSources(
            from: allSources,
            preferredLanguages: preferredLanguages,
            includeNsfw: includeNsfw,
            prioritySourceIds: prioritySourceIds,
            excludedSourceIds: excludedSourceIds,
            limit: 20
        )

        let maxConcurrent = 3
        var results: [SuwayomiManga] = []

        await withTaskGroup(of: [SuwayomiManga].self) { group in
            var iterator = targetSources.makeIterator()

            for _ in 0..<min(maxConcurrent, targetSources.count) {
                if let source = iterator.next() {
                    group.addTask {
                        await self.searchSingleSource(config: config, source: source, query: searchTerm, timeout: 7)
                    }
                }
            }

            while let batch = await group.next() {
                results.append(contentsOf: batch)
                if let nextSource = iterator.next() {
                    group.addTask {
                        await self.searchSingleSource(config: config, source: nextSource, query: searchTerm, timeout: 7)
                    }
                }
            }
        }

        return results
    }

    func searchSingleSourcePublic(
        config: SuwayomiConfig,
        sourceId: String,
        sourceName: String,
        lang: String = "en",
        isNsfw: Bool = false,
        query searchTerm: String,
        timeout: TimeInterval = 12
    ) async throws -> [SuwayomiManga] {
        let mutation = """
        mutation ($source: LongString!, $query: String!) {
          fetchSourceManga(input: { source: $source, type: SEARCH, query: $query, page: 1 }) {
            mangas {
              id
              title
              thumbnailUrl
              inLibrary
              source { id displayName isNsfw }
              chapters { totalCount }
            }
          }
        }
        """
        let variables: [String: Any] = [
            "source": sourceId,
            "query": searchTerm
        ]
        let data = try await executeGraphQL(
            config: config,
            query: mutation,
            variables: variables,
            timeout: timeout
        )
        await sourceHealth.markSucceeded(sourceId)
        guard let decoded = try? JSONDecoder().decode(SWFetchSourceMangaResponse.self, from: data),
              let mangas = decoded.data.fetchSourceManga?.mangas else {
            return []
        }
        return mangas.map {
            $0.toModel(
                config: config,
                service: self,
                fallbackSourceId: sourceId,
                fallbackSourceName: sourceName,
                fallbackNsfw: isNsfw
            )
        }
    }

    private func searchSingleSource(
        config: SuwayomiConfig,
        source: SWSourceItem,
        query searchTerm: String,
        timeout: TimeInterval = 7
    ) async -> [SuwayomiManga] {
        let mutation = """
        mutation ($source: LongString!, $query: String!) {
          fetchSourceManga(input: { source: $source, type: SEARCH, query: $query, page: 1 }) {
            mangas {
              id
              title
              thumbnailUrl
              inLibrary
              source { id displayName isNsfw }
              chapters { totalCount }
            }
          }
        }
        """
        let variables: [String: Any] = [
            "source": source.id,
            "query": searchTerm
        ]

        do {
            let data = try await executeGraphQL(
                config: config,
                query: mutation,
                variables: variables,
                timeout: timeout
            )
            await sourceHealth.markSucceeded(source.id)
            guard let decoded = try? JSONDecoder().decode(SWFetchSourceMangaResponse.self, from: data),
                  let mangas = decoded.data.fetchSourceManga?.mangas else {
                return []
            }
            let fallbackName = source.displayName ?? source.name
            return mangas.map {
                $0.toModel(
                    config: config,
                    service: self,
                    fallbackSourceId: source.id,
                    fallbackSourceName: fallbackName,
                    fallbackNsfw: source.isNsfw
                )
            }
        } catch {
            await sourceHealth.markFailed(source.id)
            return []
        }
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

    private func hasStrongMatch(_ mangas: [SuwayomiManga], for query: String) -> Bool {
        let normalizedQuery = normalizeTitle(query)
        guard !normalizedQuery.isEmpty else { return false }
        return mangas.contains { manga in
            let norm = normalizeTitle(manga.title)
            return norm == normalizedQuery || norm.hasPrefix(normalizedQuery)
        }
    }

    private func rankSearchResults(_ mangas: [SuwayomiManga], for queries: [String]) -> [SuwayomiManga] {
        let normalizedQueries = queries.map { normalizeTitle($0) }.filter { !$0.isEmpty }

        func matchTier(_ title: String) -> Int {
            let norm = normalizeTitle(title)
            var best = 4
            for nq in normalizedQueries {
                if norm == nq { return 0 }
                if norm.hasPrefix(nq) { best = min(best, 1) }
                if norm.contains(nq) { best = min(best, 2) }
                let queryTokens = Set(nq.split(separator: " ").map(String.init))
                if !queryTokens.isEmpty {
                    let titleTokens = Set(norm.split(separator: " ").map(String.init))
                    if queryTokens.isSubset(of: titleTokens) {
                        best = min(best, 3)
                    }
                }
            }
            return best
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
        fallbackSourceId: String? = nil,
        fallbackSourceName: String? = nil,
        fallbackNsfw: Bool = false
    ) -> SuwayomiManga {
        let resolvedThumb = thumbnailUrl.flatMap { service.resolveURL(config: config, path: $0)?.absoluteString }
        return SuwayomiManga(
            id: id,
            title: title,
            thumbnailUrl: resolvedThumb,
            inLibrary: inLibrary ?? false,
            sourceName: source?.displayName ?? fallbackSourceName,
            chaptersCount: chapters?.totalCount,
            sourceId: source?.id ?? fallbackSourceId,
            isNsfwSource: source?.isNsfw ?? fallbackNsfw
        )
    }
}

private struct SWSourceRef: Decodable {
    let id: String?
    let displayName: String?
    let isNsfw: Bool?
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

private struct SWSettingsReposResponse: Decodable {
    let data: SWSettingsReposData
}

private struct SWSettingsReposData: Decodable {
    let settings: SWSettingsReposPayload
}

private struct SWSetSettingsReposResponse: Decodable {
    let data: SWSetSettingsReposData
}

private struct SWSetSettingsReposData: Decodable {
    let setSettings: SWSetSettingsReposWrapper?
}

private struct SWSetSettingsReposWrapper: Decodable {
    let settings: SWSettingsReposPayload
}

private struct SWSettingsReposPayload: Decodable {
    let extensionRepos: [String]
}

private struct SWExtensionsResponse: Decodable {
    let data: SWExtensionsData
}

private struct SWExtensionsData: Decodable {
    let extensions: SWExtensionConnection
}

private struct SWExtensionConnection: Decodable {
    let nodes: [SWExtensionNode]
}

private struct SWFetchExtensionsResponse: Decodable {
    let data: SWFetchExtensionsData
}

private struct SWFetchExtensionsData: Decodable {
    let fetchExtensions: SWFetchExtensionsPayload?
}

private struct SWFetchExtensionsPayload: Decodable {
    let extensions: [SWExtensionNode]?
}

private struct SWUpdateExtensionResponse: Decodable {
    let data: SWUpdateExtensionData
}

private struct SWUpdateExtensionData: Decodable {
    let updateExtension: SWUpdateExtensionPayload?
}

private struct SWUpdateExtensionPayload: Decodable {
    let updatedExtension: SWExtensionNode?

    enum CodingKeys: String, CodingKey {
        case updatedExtension = "extension"
    }
}

private struct SWExtensionNode: Decodable {
    let pkgName: String
    let name: String
    let lang: String
    let versionName: String
    let isInstalled: Bool
    let hasUpdate: Bool
    let isObsolete: Bool
    let isNsfw: Bool
    let iconUrl: String?
    let repo: String?

    func toModel(config: SuwayomiConfig, service: SuwayomiService) -> SuwayomiExtension {
        let resolvedIcon = iconUrl.flatMap { service.resolveURL(config: config, path: $0)?.absoluteString }
        return SuwayomiExtension(
            pkgName: pkgName,
            name: name,
            lang: lang,
            versionName: versionName,
            isInstalled: isInstalled,
            hasUpdate: hasUpdate,
            isObsolete: isObsolete,
            isNsfw: isNsfw,
            iconUrl: resolvedIcon,
            repo: repo
        )
    }
}