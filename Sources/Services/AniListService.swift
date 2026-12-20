import Foundation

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
    title { romaji english native }
    coverImage { extraLarge large color }
    bannerImage
    nextAiringEpisode { airingAt episode }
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

    func search(query text: String, category: MediaCategory) async throws -> [MediaItem] {
        var typeClause = ""
        let variables: [String: Any] = ["search": text]
        if category == .anime {
            typeClause = ", type: ANIME"
        } else if category == .manga {
            typeClause = ", type: MANGA"
        }

        let query = """
        query ($search: String) {
          Page(page: 1, perPage: 30) {
            media(search: $search\(typeClause), sort: POPULARITY_DESC) {
              \(mediaFields)
            }
          }
        }
        """
        let data = try await execute(query: query, variables: variables, token: nil)
        let decoded = try JSONDecoder().decode(ALSearchResponse.self, from: data)
        let fallback: MediaCategory = category == .manga ? .manga : .anime
        return decoded.data.Page.media.map { mapMedia($0, entry: nil, fallbackCategory: fallback) }
    }

    func fetchSeasonalAnime() async throws -> [MediaItem] {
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

        let query = """
        query ($season: MediaSeason, $seasonYear: Int) {
          Page(page: 1, perPage: 16) {
            media(type: ANIME, season: $season, seasonYear: $seasonYear, sort: POPULARITY_DESC, isAdult: false) {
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
        return decoded.data.Page.media.map { mapMedia($0, entry: nil, fallbackCategory: .anime) }
    }

    func fetchTrendingManga() async throws -> [MediaItem] {
        let query = """
        query {
          Page(page: 1, perPage: 16) {
            media(type: MANGA, sort: TRENDING_DESC, isAdult: false) {
              \(mediaFields)
            }
          }
        }
        """
        let data = try await execute(query: query, variables: [:], token: nil)
        let decoded = try JSONDecoder().decode(ALSearchResponse.self, from: data)
        return decoded.data.Page.media.map { mapMedia($0, entry: nil, fallbackCategory: .manga) }
    }

    func fetchAiringSchedule(daysAhead: Int = 7, mediaIds: [Int]? = nil) async throws -> [ScheduleItem] {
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
            if mediaIds == nil && item.media.isAdult == true { return nil }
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
                accentHex: item.media.coverImage?.color
            )
        }
    }

    func fetchRecommendations(
        for seeds: [MediaItem],
        category: MediaCategory,
        excludingIds: Set<Int>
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
                        if recMedia.isAdult == true { return nil }
                        if excludingIds.contains(recMedia.id) { return nil }

                        let mapped = self.mapMedia(recMedia, entry: nil, fallbackCategory: category)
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
            malId: media.idMal
        )
    }
}

// MARK: - AniList DTOs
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
    struct ALPage: Decodable { let media: [ALMedia] }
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
    let title: ALTitle
    let coverImage: ALCover?
    let bannerImage: String?
    let nextAiringEpisode: ALNextAiring?
    let relations: ALRelations?
    let mediaListEntry: ALEntrySummary?
}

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
