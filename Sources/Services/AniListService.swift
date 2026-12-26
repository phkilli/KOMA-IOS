import Foundation

enum AdultContentFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case safeOnly = "Safe"
    case includeAdult = "All + 18+"
    case adultOnly = "18+ Only"

    var id: String { rawValue }
}

enum AudioFilterMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case all = "All"
    case dub = "Dub"
    case sub = "Sub Only"

    var id: String { rawValue }
}

enum AniListBrowseSort: String, CaseIterable, Identifiable, Codable, Sendable {
    case trending = "TRENDING_DESC"
    case popularity = "POPULARITY_DESC"
    case score = "SCORE_DESC"
    case newest = "START_DATE_DESC"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .trending: return "Trending"
        case .popularity: return "Popular"
        case .score: return "Top Rated"
        case .newest: return "Newest"
        }
    }
}

struct AniListTagOption: Hashable, Identifiable, Codable, Sendable {
    var id: String { name }
    let name: String
    let category: String?
    let isAdult: Bool
}

struct AniListSearchFilter: Equatable, Hashable, Sendable {
    var adultFilter: AdultContentFilter = .safeOnly
    var audioMode: AudioFilterMode = .all
    var genres: Set<String> = []
    var tags: Set<String> = []
    var formats: Set<String> = []
    var countryOfOrigin: String? = nil
    var sort: AniListBrowseSort = .popularity

    var activeCount: Int {
        var count = genres.count + tags.count + formats.count
        if adultFilter != .safeOnly { count += 1 }
        if audioMode != .all { count += 1 }
        if countryOfOrigin != nil { count += 1 }
        if sort != .popularity { count += 1 }
        return count
    }

    var isActive: Bool {
        adultFilter != .safeOnly
            || audioMode != .all
            || !genres.isEmpty
            || !tags.isEmpty
            || !formats.isEmpty
            || countryOfOrigin != nil
            || sort != .popularity
    }

    mutating func reset() {
        adultFilter = .safeOnly
        audioMode = .all
        genres.removeAll()
        tags.removeAll()
        formats.removeAll()
        countryOfOrigin = nil
        sort = .popularity
    }
}

actor AniListTaxonomyCache {
    static let shared = AniListTaxonomyCache()

    static let fallbackGenres: [String] = [
        "Action", "Adventure", "Comedy", "Drama", "Ecchi", "Fantasy",
        "Hentai", "Horror", "Mahou Shoujo", "Mecha", "Music", "Mystery",
        "Psychological", "Romance", "Sci-Fi", "Slice of Life", "Sports",
        "Supernatural", "Thriller"
    ]

    static let fallbackTags: [AniListTagOption] = [
        AniListTagOption(name: "Isekai", category: "Setting-Fantasy", isAdult: false),
        AniListTagOption(name: "Reincarnation", category: "Theme-Fantasy", isAdult: false),
        AniListTagOption(name: "Villainess", category: "Cast-Traits", isAdult: false),
        AniListTagOption(name: "Harem", category: "Theme-Romance", isAdult: false),
        AniListTagOption(name: "Overpowered Protagonist", category: "Cast-Traits", isAdult: false),
        AniListTagOption(name: "Male Protagonist", category: "Cast-Main Cast", isAdult: false),
        AniListTagOption(name: "Female Protagonist", category: "Cast-Main Cast", isAdult: false),
        AniListTagOption(name: "Dungeon", category: "Setting-Scene", isAdult: false),
        AniListTagOption(name: "Magic", category: "Theme-Fantasy", isAdult: false),
        AniListTagOption(name: "Martial Arts", category: "Theme-Action", isAdult: false),
        AniListTagOption(name: "School", category: "Setting-Scene", isAdult: false),
        AniListTagOption(name: "Time Skip", category: "Theme-Other", isAdult: false),
        AniListTagOption(name: "Regression", category: "Theme-Fantasy", isAdult: false),
        AniListTagOption(name: "Revenge", category: "Theme-Drama", isAdult: false),
        AniListTagOption(name: "Cultivation", category: "Theme-Action", isAdult: false),
        AniListTagOption(name: "Full Color", category: "Technical", isAdult: false),
        AniListTagOption(name: "Nudity", category: "Sexual Content", isAdult: true),
        AniListTagOption(name: "Borderline H", category: "Sexual Content", isAdult: true)
    ]

    private var cachedGenres: [String]?
    private var cachedTags: [AniListTagOption]?
    private var loadedDisk = false

    private struct DiskPayload: Codable {
        let genres: [String]
        let tags: [AniListTagOption]
    }

    private var diskURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("anilist_taxonomy_v1.json")
    }

    func cached() -> (genres: [String], tags: [AniListTagOption])? {
        if let cachedGenres, let cachedTags {
            return (cachedGenres, cachedTags)
        }
        if !loadedDisk {
            loadedDisk = true
            if let data = try? Data(contentsOf: diskURL),
               let decoded = try? JSONDecoder().decode(DiskPayload.self, from: data),
               !decoded.genres.isEmpty || !decoded.tags.isEmpty {
                cachedGenres = decoded.genres
                cachedTags = decoded.tags
                return (decoded.genres, decoded.tags)
            }
        }
        return nil
    }

    func store(genres: [String], tags: [AniListTagOption]) {
        if !genres.isEmpty { cachedGenres = genres }
        if !tags.isEmpty { cachedTags = tags }
        let payload = DiskPayload(genres: cachedGenres ?? genres, tags: cachedTags ?? tags)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: diskURL, options: .atomic)
        }
    }
}

final class AniListService {
    private let endpoint = URL(string: "https://graphql.anilist.co")!

    private let mediaFields = """
    id
    idMal
    type
    format
    countryOfOrigin
    isAdult
    episodes
    chapters
    averageScore
    seasonYear
    startDate { year }
    description(asHtml: false)
    genres
    synonyms
    tags { name }
    studios(isMain: true) { nodes { name } }
    title { romaji english native }
    coverImage { extraLarge large color }
    bannerImage
    nextAiringEpisode { airingAt episode }
    characters(role: MAIN, perPage: 2) {
      edges {
        voiceActors(language: ENGLISH) {
          id
        }
      }
    }
    relations {
      edges {
        relationType
        node {
          id
          type
          format
          countryOfOrigin
          title { romaji english }
          coverImage { large }
        }
      }
    }
    """

    func fetchViewer(token: String) async throws -> (id: Int, name: String) {
        let query = "query { Viewer { id name } }"
        let data = try await execute(query: query, variables: [:], token: token)
        let decoded = try JSONDecoder().decode(ALViewerResponse.self, from: data)
        return (decoded.data.Viewer.id, decoded.data.Viewer.name)
    }

    func fetchLibrary(userId: Int, token: String) async throws -> [MediaItem] {
        async let animeItems = fetchListCollection(userId: userId, type: "ANIME", token: token)
        async let mangaItems = fetchListCollection(userId: userId, type: "MANGA", token: token)
        return try await (animeItems + mangaItems)
    }

    private func fetchListCollection(userId: Int, type: String, token: String) async throws -> [MediaItem] {
        let query = """
        query ($userId: Int, $type: MediaType) {
          MediaListCollection(userId: $userId, type: $type) {
            lists {
              entries {
                status
                progress
                score(format: POINT_100)
                updatedAt
                media {
                  \(mediaFields)
                }
              }
            }
          }
        }
        """
        let data = try await execute(
            query: query,
            variables: ["userId": userId, "type": type],
            token: token
        )
        let decoded = try JSONDecoder().decode(ALCollectionResponse.self, from: data)
        let fallbackCategory: MediaCategory = type == "MANGA" ? .manga : .anime
        var seenIds = Set<Int>()
        var results: [MediaItem] = []

        for list in decoded.data.MediaListCollection.lists {
            for entry in list.entries {
                guard !seenIds.contains(entry.media.id) else { continue }
                seenIds.insert(entry.media.id)
                results.append(mapMedia(entry.media, entry: entry.summary, fallbackCategory: fallbackCategory))
            }
        }
        return results
    }

    func updateEntry(
        token: String,
        mediaId: Int,
        status: TrackStatus,
        progress: Int,
        score: Int
    ) async throws {
        let mutation = """
        mutation ($mediaId: Int, $status: MediaListStatus, $progress: Int, $scoreRaw: Int) {
          SaveMediaListEntry(mediaId: $mediaId, status: $status, progress: $progress, scoreRaw: $scoreRaw) {
            id
            status
            progress
            score(format: POINT_100)
          }
        }
        """
        let variables: [String: Any] = [
            "mediaId": mediaId,
            "status": status.rawValue,
            "progress": max(0, progress),
            "scoreRaw": min(max(score, 0), 100)
        ]
        _ = try await execute(query: mutation, variables: variables, token: token)
    }

    func fetchMediaDetail(token: String?, mediaId: Int) async throws -> MediaItem {
        let query = """
        query ($id: Int) {
          Media(id: $id) {
            \(mediaFields)
            mediaListEntry {
              status
              progress
              score(format: POINT_100)
              updatedAt
            }
          }
        }
        """
        let data = try await execute(query: query, variables: ["id": mediaId], token: token)
        let decoded = try JSONDecoder().decode(ALSingleMediaResponse.self, from: data)
        let media = decoded.data.Media
        return mapMedia(media, entry: media.mediaListEntry)
    }

    func fetchGenresAndTags() async -> (genres: [String], tags: [AniListTagOption]) {
        if let cached = await AniListTaxonomyCache.shared.cached() {
            return cached
        }

        let query = """
        query {
          GenreCollection
          MediaTagCollection {
            name
            category
            isAdult
          }
        }
        """

        if let data = try? await execute(query: query, variables: [:], token: nil),
           let decoded = try? JSONDecoder().decode(ALTaxonomyResponse.self, from: data) {
            let genres = (decoded.data.GenreCollection ?? []).filter { !$0.isEmpty }
            let tags = (decoded.data.MediaTagCollection ?? [])
                .filter { !$0.name.isEmpty }
                .map { AniListTagOption(name: $0.name, category: $0.category, isAdult: $0.isAdult ?? false) }
            if !genres.isEmpty || !tags.isEmpty {
                let finalGenres = genres.isEmpty ? AniListTaxonomyCache.fallbackGenres : genres
                let finalTags = tags.isEmpty ? AniListTaxonomyCache.fallbackTags : tags
                await AniListTaxonomyCache.shared.store(genres: finalGenres, tags: finalTags)
                return (finalGenres, finalTags)
            }
        }

        return (AniListTaxonomyCache.fallbackGenres, AniListTaxonomyCache.fallbackTags)
    }

    func search(
        query text: String,
        category: MediaCategory,
        filter: AniListSearchFilter = AniListSearchFilter(),
        includeAdult: Bool = false
    ) async throws -> [MediaItem] {
        let trimmedQuery = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let needsAudioFilter = (category == .anime || category == .all) && filter.audioMode != .all
        if needsAudioFilter {
            await DubCatalogService.shared.ensureLoaded()
        }

        var varDecls: [String] = ["$page: Int"]
        var mediaArgs: [String] = ["sort: [\(filter.sort.rawValue)]"]
        var baseVariables: [String: Any] = [:]

        if !trimmedQuery.isEmpty {
            varDecls.append("$search: String")
            mediaArgs.append("search: $search")
            baseVariables["search"] = trimmedQuery
        }

        if category == .anime || (category == .all && filter.audioMode != .all) {
            mediaArgs.append("type: ANIME")
        } else if category == .manga {
            mediaArgs.append("type: MANGA")
        }

        let effectiveAdultFilter: AdultContentFilter = includeAdult ? filter.adultFilter : .safeOnly
        switch effectiveAdultFilter {
        case .safeOnly:
            mediaArgs.append("isAdult: false")
        case .includeAdult:
            break // Omit isAdult so AniList returns both Safe and 18+ titles
        case .adultOnly:
            mediaArgs.append("isAdult: true")
        }

        if !filter.genres.isEmpty {
            varDecls.append("$genres: [String]")
            mediaArgs.append("genre_in: $genres")
            baseVariables["genres"] = Array(filter.genres).sorted()
        }

        if !filter.tags.isEmpty {
            varDecls.append("$tags: [String]")
            mediaArgs.append("tag_in: $tags")
            baseVariables["tags"] = Array(filter.tags).sorted()
        }

        let allowedFormats: Set<String> = [
            "TV", "TV_SHORT", "MOVIE", "SPECIAL", "OVA", "ONA", "MUSIC", "MANGA", "NOVEL", "ONE_SHOT"
        ]
        let validFormats = filter.formats
            .map { $0.uppercased() }
            .filter { allowedFormats.contains($0) }
            .sorted()
        if !validFormats.isEmpty {
            mediaArgs.append("format_in: [\(validFormats.joined(separator: ", "))]")
        }

        if let country = filter.countryOfOrigin?.uppercased(), !country.isEmpty {
            varDecls.append("$country: CountryCode")
            mediaArgs.append("countryOfOrigin: $country")
            baseVariables["country"] = country
        }

        let perPage = needsAudioFilter ? 50 : 30
        let maxPages = needsAudioFilter ? 3 : 1
        let headerVars = "(\(varDecls.joined(separator: ", ")))"
        let query = """
        query \(headerVars) {
          Page(page: $page, perPage: \(perPage)) {
            pageInfo {
              hasNextPage
            }
            media(\(mediaArgs.joined(separator: ", "))) {
              \(mediaFields)
            }
          }
        }
        """

        let fallback: MediaCategory = category == .manga ? .manga : .anime
        var collected: [MediaItem] = []
        var seenIds = Set<String>()

        for page in 1...maxPages {
            var pageVars = baseVariables
            pageVars["page"] = page
            let data = try await execute(query: query, variables: pageVars, token: nil)
            let decoded = try JSONDecoder().decode(ALSearchResponse.self, from: data)
            let mapped = decoded.data.Page.media.map { mapMedia($0, entry: nil, fallbackCategory: fallback) }

            for var item in mapped {
                guard seenIds.insert(item.id).inserted else { continue }
                if !includeAdult && item.isNSFW { continue }
                if needsAudioFilter {
                    guard item.category == .anime else { continue }
                    let avail = await DubCatalogService.shared.availability(
                        for: item.malId,
                        hasEnglishVA: item.hasEnglishDubSignal == true
                    )
                    switch filter.audioMode {
                    case .all:
                        collected.append(item)
                    case .dub:
                        if avail.hasEnglishDub {
                            item.hasEnglishDubSignal = true
                            collected.append(item)
                        }
                    case .sub:
                        if !avail.hasEnglishDub {
                            collected.append(item)
                        }
                    }
                } else {
                    collected.append(item)
                }
            }

            let hasNext = decoded.data.Page.pageInfo?.hasNextPage ?? false
            if !needsAudioFilter || collected.count >= 15 || !hasNext {
                break
            }
        }

        return collected
    }

    func searchByTagsOrGenres(
        genres: [String],
        tags: [String],
        category: MediaCategory,
        includeAdult: Bool = false
    ) async throws -> [MediaItem] {
        guard !genres.isEmpty || !tags.isEmpty else { return [] }
        var filter = AniListSearchFilter()
        filter.genres = Set(genres.prefix(3))
        filter.tags = Set(tags.prefix(3))
        filter.sort = .popularity
        filter.adultFilter = includeAdult ? .includeAdult : .safeOnly
        return try await search(query: "", category: category, filter: filter, includeAdult: includeAdult)
    }

    func fetchSeasonalAnime(includeAdult: Bool = false) async throws -> [MediaItem] {
        let now = Date()
        let cal = Calendar.current
        let month = cal.component(.month, from: now)
        let year = cal.component(.year, from: now)
        let season: String
        switch month {
        case 1...3: season = "WINTER"
        case 4...6: season = "SPRING"
        case 7...9: season = "SUMMER"
        default: season = "FALL"
        }

        let adultArg = includeAdult ? "" : ", isAdult: false"
        let query = """
        query ($season: MediaSeason, $seasonYear: Int) {
          Page(page: 1, perPage: 16) {
            media(type: ANIME, season: $season, seasonYear: $seasonYear, sort: POPULARITY_DESC\(adultArg)) {
              \(mediaFields)
            }
          }
        }
        """
        let data = try await execute(
            query: query,
            variables: ["season": season, "seasonYear": year],
            token: nil
        )
        let decoded = try JSONDecoder().decode(ALSearchResponse.self, from: data)
        let mapped = decoded.data.Page.media.map { mapMedia($0, entry: nil, fallbackCategory: .anime) }
        return includeAdult ? mapped : mapped.filter { !$0.isNSFW }
    }

    func fetchTrendingManga(includeAdult: Bool = false) async throws -> [MediaItem] {
        let adultArg = includeAdult ? "" : ", isAdult: false"
        let query = """
        query {
          Page(page: 1, perPage: 16) {
            media(type: MANGA, sort: TRENDING_DESC\(adultArg)) {
              \(mediaFields)
            }
          }
        }
        """
        let data = try await execute(query: query, variables: [:], token: nil)
        let decoded = try JSONDecoder().decode(ALSearchResponse.self, from: data)
        let mapped = decoded.data.Page.media.map { mapMedia($0, entry: nil, fallbackCategory: .manga) }
        return includeAdult ? mapped : mapped.filter { !$0.isNSFW }
    }

    func fetchAiringSchedule(daysAhead: Int = 7, mediaIds: [Int]? = nil, includeAdult: Bool = false) async throws -> [ScheduleItem] {
        if let mediaIds = mediaIds, mediaIds.isEmpty {
            return []
        }

        let now = Int(Date().timeIntervalSince1970)
        let end = now + (daysAhead * 86_400)

        var variables: [String: Any] = ["start": now, "end": end]
        let query: String

        if let mediaIds = mediaIds {
            variables["mediaIds"] = mediaIds
            query = """
            query ($start: Int, $end: Int, $mediaIds: [Int]) {
              Page(page: 1, perPage: 50) {
                airingSchedules(airingAt_greater: $start, airingAt_lesser: $end, mediaId_in: $mediaIds, sort: TIME) {
                  id
                  airingAt
                  episode
                  media {
                    id
                    title { romaji english }
                    coverImage { large color }
                    isAdult
                  }
                }
              }
            }
            """
        } else {
            query = """
            query ($start: Int, $end: Int) {
              Page(page: 1, perPage: 50) {
                airingSchedules(airingAt_greater: $start, airingAt_lesser: $end, sort: TIME) {
                  id
                  airingAt
                  episode
                  media {
                    id
                    title { romaji english }
                    coverImage { large color }
                    isAdult
                  }
                }
              }
            }
            """
        }

        let data = try await execute(query: query, variables: variables, token: nil)
        let decoded = try JSONDecoder().decode(ALAiringResponse.self, from: data)

        return decoded.data.Page.airingSchedules.compactMap { item in
            if !includeAdult && item.media.isAdult == true { return nil }
            let title = item.media.title.english ?? item.media.title.romaji ?? "Unknown"
            return ScheduleItem(
                id: "al-air-\(item.id)",
                anilistId: item.media.id,
                tmdbId: nil,
                traktId: nil,
                title: title,
                episodeLabel: "Ep \(item.episode)",
                airingAt: Date(timeIntervalSince1970: TimeInterval(item.airingAt)),
                category: .anime,
                coverURL: item.media.coverImage?.large,
                accentHex: item.media.coverImage?.color,
                isAdult: item.media.isAdult
            )
        }
    }

    func fetchRecommendations(
        for seeds: [MediaItem],
        category: MediaCategory,
        excludingIds: Set<Int>,
        includeAdult: Bool = false
    ) async -> [RecommendedMediaItem] {
        let validSeeds = Array(seeds.filter { $0.anilistId != nil }.prefix(4))
        guard !validSeeds.isEmpty else { return [] }

        var collected: [Int: RecommendedMediaItem] = [:]

        await withTaskGroup(of: [RecommendedMediaItem].self) { group in
            for seed in validSeeds {
                guard let seedId = seed.anilistId else { continue }
                let seedTitle = seed.title
                group.addTask {
                    let query = """
                    query ($id: Int) {
                      Media(id: $id) {
                        id
                        recommendations(sort: RATING_DESC, perPage: 10) {
                          nodes {
                            rating
                            mediaRecommendation {
                              \(self.mediaFields)
                            }
                          }
                        }
                      }
                    }
                    """
                    guard let data = try? await self.execute(query: query, variables: ["id": seedId], token: nil),
                          let decoded = try? JSONDecoder().decode(ALRecommendationsResponse.self, from: data),
                          let nodes = decoded.data.Media.recommendations?.nodes else {
                        return []
                    }

                    let reason = category == .anime
                        ? "Because you watched \(seedTitle)"
                        : "Because you read \(seedTitle)"

                    return nodes.compactMap { node in
                        guard let recMedia = node.mediaRecommendation else { return nil }
                        if !includeAdult && recMedia.isAdult == true { return nil }
                        if excludingIds.contains(recMedia.id) { return nil }

                        let mapped = self.mapMedia(recMedia, entry: nil, fallbackCategory: category)
                        if !includeAdult && mapped.isNSFW { return nil }
                        guard mapped.category == category else { return nil }

                        return RecommendedMediaItem(
                            item: mapped,
                            reason: reason,
                            sourceTitle: seedTitle,
                            rating: node.rating ?? 0
                        )
                    }
                }
            }

            for await batch in group {
                for rec in batch {
                    guard let recId = rec.item.anilistId else { continue }
                    if let existing = collected[recId] {
                        if rec.rating > existing.rating {
                            collected[recId] = rec
                        }
                    } else {
                        collected[recId] = rec
                    }
                }
            }
        }

        return collected.values
            .sorted { $0.rating > $1.rating }
            .prefix(20)
            .map { $0 }
    }

    func fetchSingleMediaRecommendations(
        mediaId: Int,
        excludingIds: Set<Int> = [],
        includeAdult: Bool = false
    ) async -> [MediaItem] {
        let query = """
        query ($id: Int) {
          Media(id: $id) {
            id
            recommendations(sort: RATING_DESC, perPage: 20) {
              nodes {
                rating
                mediaRecommendation {
                  \(self.mediaFields)
                }
              }
            }
          }
        }
        """
        guard let data = try? await execute(query: query, variables: ["id": mediaId], token: nil),
              let decoded = try? JSONDecoder().decode(ALRecommendationsResponse.self, from: data),
              let nodes = decoded.data.Media.recommendations?.nodes else {
            return []
        }

        var seen = Set<Int>()
        return nodes.compactMap { node in
            guard let recMedia = node.mediaRecommendation else { return nil }
            if !includeAdult && recMedia.isAdult == true { return nil }
            if excludingIds.contains(recMedia.id) || recMedia.id == mediaId { return nil }
            guard seen.insert(recMedia.id).inserted else { return nil }
            let mapped = mapMedia(recMedia, entry: nil, fallbackCategory: .anime)
            if !includeAdult && mapped.isNSFW { return nil }
            guard mapped.category == .anime else { return nil }
            return mapped
        }
    }

    private func execute(query: String, variables: [String: Any], token: String?) async throws -> Data {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = ["query": query, "variables": variables]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func mapMedia(
        _ media: ALMedia,
        entry: ALEntrySummary?,
        fallbackCategory: MediaCategory = .anime
    ) -> MediaItem {
        let category: MediaCategory
        switch media.type?.uppercased() {
        case "MANGA": category = .manga
        case "ANIME": category = .anime
        default: category = fallbackCategory
        }

        let title = media.title.english ?? media.title.romaji ?? media.title.native ?? "Untitled"
        let total = category == .manga ? media.chapters : media.episodes
        let status: TrackStatus?
        if entry?.status?.uppercased() == "REPEATING" {
            status = .current
        } else {
            status = entry?.status.flatMap { TrackStatus(rawValue: $0.uppercased()) }
        }
        let updated = entry?.updatedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? Date.distantPast
        let nextAirDate = media.nextAiringEpisode.map { Date(timeIntervalSince1970: TimeInterval($0.airingAt)) }

        let relations: [RelatedMedia] = (media.relations?.edges ?? []).compactMap { edge in
            guard let node = edge.node else { return nil }
            let relCat: MediaCategory = node.type?.uppercased() == "MANGA" ? .manga : .anime
            let relTitle = node.title.english ?? node.title.romaji ?? "Related"
            return RelatedMedia(
                id: node.id,
                title: relTitle,
                relationType: edge.relationType ?? "RELATED",
                category: relCat,
                format: node.format,
                coverURL: node.coverImage?.large
            )
        }

        let cleanSynopsis = (media.description ?? "No synopsis available.")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let hasEnglishVA = (media.characters?.edges ?? []).contains { !($0.voiceActors ?? []).isEmpty }

        return MediaItem(
            id: "anilist-\(media.id)",
            source: .anilist,
            category: category,
            anilistId: media.id,
            traktId: nil,
            tmdbId: nil,
            title: title,
            subtitle: media.format?.replacingOccurrences(of: "_", with: " "),
            synopsis: cleanSynopsis,
            coverURL: media.coverImage?.extraLarge ?? media.coverImage?.large,
            bannerURL: media.bannerImage ?? media.coverImage?.extraLarge,
            accentHex: media.coverImage?.color,
            status: status,
            progress: entry?.progress ?? 0,
            totalCount: total,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: Int(entry?.score ?? 0),
            averageScore: media.averageScore,
            year: media.seasonYear ?? media.startDate?.year,
            format: media.format,
            countryOfOrigin: media.countryOfOrigin,
            genres: media.genres ?? [],
            updatedAt: updated,
            nextAiringEpisode: media.nextAiringEpisode?.episode,
            nextAiringAt: nextAirDate,
            relations: relations,
            malId: media.idMal,
            hasEnglishDubSignal: hasEnglishVA ? true : nil,
            isAdult: media.isAdult,
            romajiTitle: media.title.romaji,
            nativeTitle: media.title.native,
            synonyms: media.synonyms,
            tags: media.tags?.compactMap { $0.name },
            studios: media.studios?.nodes?.compactMap { $0.name }
        )
    }
}

// MARK: - AniList DTOs
private struct ALTaxonomyResponse: Decodable {
    let data: ALTaxonomyData
}

private struct ALTaxonomyData: Decodable {
    let GenreCollection: [String]?
    let MediaTagCollection: [ALMediaTagDTO]?
}

private struct ALMediaTagDTO: Decodable {
    let name: String
    let category: String?
    let isAdult: Bool?
}

private struct ALViewerResponse: Decodable {
    struct Payload: Decodable { let Viewer: Viewer }
    struct Viewer: Decodable { let id: Int; let name: String }
    let data: Payload
}

private struct ALCollectionResponse: Decodable {
    struct Payload: Decodable { let MediaListCollection: Collection }
    struct Collection: Decodable { let lists: [ALList] }
    struct ALList: Decodable { let entries: [ALEntry] }
    let data: Payload
}

private struct ALSingleMediaResponse: Decodable {
    struct Payload: Decodable { let Media: ALMedia }
    let data: Payload
}

private struct ALSearchResponse: Decodable {
    struct Payload: Decodable { let Page: ALPage }
    struct ALPage: Decodable {
        let pageInfo: ALPageInfo?
        let media: [ALMedia]
    }
    struct ALPageInfo: Decodable {
        let hasNextPage: Bool?
    }
    let data: Payload
}

private struct ALAiringResponse: Decodable {
    struct Payload: Decodable { let Page: ALAirPage }
    struct ALAirPage: Decodable { let airingSchedules: [ALAirItem] }
    struct ALAirItem: Decodable {
        let id: Int
        let airingAt: Int
        let episode: Int
        let media: ALAirMedia
    }
    struct ALAirMedia: Decodable {
        let id: Int
        let title: ALTitle
        let coverImage: ALCover?
        let isAdult: Bool?
    }
    let data: Payload
}

private struct ALEntrySummary: Decodable {
    let status: String?
    let progress: Int?
    let score: Double?
    let updatedAt: Int?
}

private struct ALEntry: Decodable {
    let status: String?
    let progress: Int?
    let score: Double?
    let updatedAt: Int?
    let media: ALMedia

    var summary: ALEntrySummary {
        ALEntrySummary(status: status, progress: progress, score: score, updatedAt: updatedAt)
    }
}

private struct ALMedia: Decodable {
    let id: Int
    let idMal: Int?
    let type: String?
    let format: String?
    let countryOfOrigin: String?
    let isAdult: Bool?
    let episodes: Int?
    let chapters: Int?
    let averageScore: Int?
    let seasonYear: Int?
    let startDate: ALDate?
    let description: String?
    let genres: [String]?
    let synonyms: [String]?
    let tags: [ALTagName]?
    let studios: ALStudioConnection?
    let title: ALTitle
    let coverImage: ALCover?
    let bannerImage: String?
    let nextAiringEpisode: ALNextAiring?
    let characters: ALCharacterConnection?
    let relations: ALRelations?
    let mediaListEntry: ALEntrySummary?
}

private struct ALCharacterConnection: Decodable {
    let edges: [ALCharacterEdge]?
}

private struct ALCharacterEdge: Decodable {
    let voiceActors: [ALVoiceActor]?
}

private struct ALVoiceActor: Decodable {
    let id: Int
}

private struct ALTagName: Decodable { let name: String? }
private struct ALStudioConnection: Decodable { let nodes: [ALStudioNode]? }
private struct ALStudioNode: Decodable { let name: String? }
private struct ALDate: Decodable { let year: Int? }
private struct ALTitle: Decodable { let romaji: String?; let english: String?; let native: String? }
private struct ALCover: Decodable { let extraLarge: String?; let large: String?; let color: String? }
private struct ALNextAiring: Decodable { let airingAt: Int; let episode: Int }
private struct ALRelations: Decodable { let edges: [ALRelationEdge]? }
private struct ALRelationEdge: Decodable { let relationType: String?; let node: ALRelationNode? }
private struct ALRelationNode: Decodable {
    let id: Int
    let type: String?
    let format: String?
    let countryOfOrigin: String?
    let title: ALTitle
    let coverImage: ALCover?
}

private struct ALRecommendationsResponse: Decodable {
    struct Payload: Decodable { let Media: ALRecommendationMedia }
    struct ALRecommendationMedia: Decodable {
        let id: Int
        let recommendations: ALRecommendationConnection?
    }
    struct ALRecommendationConnection: Decodable {
        let nodes: [ALRecommendationNode]
    }
    struct ALRecommendationNode: Decodable {
        let rating: Int?
        let mediaRecommendation: ALMedia?
    }
    let data: Payload
}
