import Foundation

final class TraktTMDBService {
    private let traktBase = "https://api.trakt.tv"
    private let tmdbBase = "https://api.themoviedb.org/3"
    private let tmdbPosterBase = "https://image.tmdb.org/t/p/w500"
    private let tmdbBackdropBase = "https://image.tmdb.org/t/p/w780"

    private let isoParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private let fallbackIsoParser = ISO8601DateFormatter()

    // MARK: - Zero-Overlap Anime Filter
    private func isAnimeInTrakt(genres: [String]?, country: String?, language: String?) -> Bool {
        if let genres = genres, genres.contains(where: { $0.lowercased() == "anime" }) {
            return true
        }
        if let genres = genres,
           genres.contains(where: { $0.lowercased() == "animation" }),
           (country?.lowercased() == "jp" || language?.lowercased() == "ja") {
            return true
        }
        return false
    }

    private func isAnimeInTMDB(genreIds: [Int]?, originCountries: [String]?, originalLanguage: String?) -> Bool {
        let isAnimation = genreIds?.contains(16) == true
        let isJapanese = (originalLanguage?.lowercased() == "ja") || (originCountries?.contains("JP") == true)
        return isAnimation && isJapanese
    }

    // MARK: - Trakt Profile
    func fetchTraktUsername(clientId: String, token: String) async throws -> String {
        let data = try await traktRequest(path: "/users/settings", clientId: clientId, token: token)
        let decoded = try JSONDecoder().decode(TraktUserSettings.self, from: data)
        return decoded.user.username
    }

    // MARK: - Unified Trakt Library (TV & Movies, Zero Anime)
    func fetchLibrary(traktClientId: String, traktToken: String, tmdbKey: String) async throws -> [MediaItem] {
        async let watchedShowsData = traktRequest(path: "/sync/watched/shows?extended=full", clientId: traktClientId, token: traktToken)
        async let watchlistShowsData = traktRequest(path: "/sync/watchlist/shows?extended=full", clientId: traktClientId, token: traktToken)
        async let watchedMoviesData = traktRequest(path: "/sync/watched/movies?extended=full", clientId: traktClientId, token: traktToken)
        async let watchlistMoviesData = traktRequest(path: "/sync/watchlist/movies?extended=full", clientId: traktClientId, token: traktToken)

        let watchedShows = (try? JSONDecoder().decode([TraktWatchedShow].self, from: await watchedShowsData)) ?? []
        let watchlistShows = (try? JSONDecoder().decode([TraktWatchlistItem].self, from: await watchlistShowsData)) ?? []
        let watchedMovies = (try? JSONDecoder().decode([TraktWatchedMovie].self, from: await watchedMoviesData)) ?? []
        let watchlistMovies = (try? JSONDecoder().decode([TraktWatchlistItem].self, from: await watchlistMoviesData)) ?? []

        var itemsById: [String: MediaItem] = [:]

        for entry in watchedShows {
            let show = entry.show
            if isAnimeInTrakt(genres: show.genres, country: show.country, language: show.language) { continue }
            let id = "trakt-tv-\(show.ids.tmdb ?? show.ids.trakt)"
            let watchedCount = entry.seasons?.reduce(0) { $0 + $1.episodes.count } ?? 0
            let total = show.aired_episodes
            let lastSeason = entry.seasons?.filter { $0.number > 0 }.max(by: { $0.number < $1.number })
            let lastEp = lastSeason?.episodes.max(by: { $0.number < $1.number })?.number
            let status: TrackStatus = (total != nil && total! > 0 && watchedCount >= total!) ? .completed : .current

            itemsById[id] = MediaItem(
                id: id,
                source: .trakt,
                category: .tv,
                anilistId: nil,
                traktId: show.ids.trakt,
                tmdbId: show.ids.tmdb,
                title: show.title,
                subtitle: "TV Series",
                synopsis: show.overview ?? "No synopsis available.",
                coverURL: nil,
                bannerURL: nil,
                accentHex: "#3A7BD5",
                status: status,
                progress: watchedCount,
                totalCount: total,
                currentSeason: lastSeason?.number ?? 1,
                currentEpisodeInSeason: lastEp ?? 0,
                score: 0,
                averageScore: show.rating.map { Int($0 * 10) },
                year: show.year,
                format: "TV",
                countryOfOrigin: show.country?.uppercased(),
                genres: (show.genres ?? []).map { $0.capitalized },
                updatedAt: parseDate(entry.last_updated_at ?? entry.last_watched_at),
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: []
            )
        }

        for entry in watchlistShows {
            guard let show = entry.show else { continue }
            if isAnimeInTrakt(genres: show.genres, country: show.country, language: show.language) { continue }
            let id = "trakt-tv-\(show.ids.tmdb ?? show.ids.trakt)"
            if itemsById[id] != nil { continue }

            itemsById[id] = MediaItem(
                id: id,
                source: .trakt,
                category: .tv,
                anilistId: nil,
                traktId: show.ids.trakt,
                tmdbId: show.ids.tmdb,
                title: show.title,
                subtitle: "TV Series",
                synopsis: show.overview ?? "No synopsis available.",
                coverURL: nil,
                bannerURL: nil,
                accentHex: "#3A7BD5",
                status: .planning,
                progress: 0,
                totalCount: show.aired_episodes,
                currentSeason: 1,
                currentEpisodeInSeason: 0,
                score: 0,
                averageScore: show.rating.map { Int($0 * 10) },
                year: show.year,
                format: "TV",
                countryOfOrigin: show.country?.uppercased(),
                genres: (show.genres ?? []).map { $0.capitalized },
                updatedAt: parseDate(entry.listed_at),
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: []
            )
        }

        for entry in watchedMovies {
            let movie = entry.movie
            if isAnimeInTrakt(genres: movie.genres, country: movie.country, language: movie.language) { continue }
            let id = "trakt-movie-\(movie.ids.tmdb ?? movie.ids.trakt)"
            itemsById[id] = MediaItem(
                id: id,
                source: .trakt,
                category: .movie,
                anilistId: nil,
                traktId: movie.ids.trakt,
                tmdbId: movie.ids.tmdb,
                title: movie.title,
                subtitle: "Movie",
                synopsis: movie.overview ?? "No synopsis available.",
                coverURL: nil,
                bannerURL: nil,
                accentHex: "#D96B43",
                status: .completed,
                progress: 1,
                totalCount: 1,
                currentSeason: nil,
                currentEpisodeInSeason: nil,
                score: 0,
                averageScore: movie.rating.map { Int($0 * 10) },
                year: movie.year,
                format: "MOVIE",
                countryOfOrigin: movie.country?.uppercased(),
                genres: (movie.genres ?? []).map { $0.capitalized },
                updatedAt: parseDate(entry.last_updated_at ?? entry.last_watched_at),
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: []
            )
        }

        for entry in watchlistMovies {
            guard let movie = entry.movie else { continue }
            if isAnimeInTrakt(genres: movie.genres, country: movie.country, language: movie.language) { continue }
            let id = "trakt-movie-\(movie.ids.tmdb ?? movie.ids.trakt)"
            if itemsById[id] != nil { continue }
            itemsById[id] = MediaItem(
                id: id,
                source: .trakt,
                category: .movie,
                anilistId: nil,
                traktId: movie.ids.trakt,
                tmdbId: movie.ids.tmdb,
                title: movie.title,
                subtitle: "Movie",
                synopsis: movie.overview ?? "No synopsis available.",
                coverURL: nil,
                bannerURL: nil,
                accentHex: "#D96B43",
                status: .planning,
                progress: 0,
                totalCount: 1,
                currentSeason: nil,
                currentEpisodeInSeason: nil,
                score: 0,
                averageScore: movie.rating.map { Int($0 * 10) },
                year: movie.year,
                format: "MOVIE",
                countryOfOrigin: movie.country?.uppercased(),
                genres: (movie.genres ?? []).map { $0.capitalized },
                updatedAt: parseDate(entry.listed_at),
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: []
            )
        }

        var items = Array(itemsById.values)
        if !tmdbKey.isEmpty {
            items = await hydrateArtwork(items: items, tmdbKey: tmdbKey)
        }
        return items
    }

    // MARK: - Trakt Mutations
    func incrementTVEpisode(
        traktClientId: String,
        traktToken: String,
        item: MediaItem
    ) async throws -> (season: Int, episode: Int) {
        let nextSeason = item.currentSeason ?? 1
        let nextEpisode = (item.currentEpisodeInSeason ?? 0) + 1
        let idsPayload = makeTraktIds(item)

        let body: [String: Any] = [
            "shows": [
                [
                    "ids": idsPayload,
                    "seasons": [
                        [
                            "number": nextSeason,
                            "episodes": [["number": nextEpisode]]
                        ]
                    ]
                ]
            ]
        ]
        _ = try await traktRequest(path: "/sync/history", method: "POST", body: body, clientId: traktClientId, token: traktToken)
        return (nextSeason, nextEpisode)
    }

    func markMovieWatched(traktClientId: String, traktToken: String, item: MediaItem) async throws {
        let body: [String: Any] = ["movies": [["ids": makeTraktIds(item)]]]
        _ = try await traktRequest(path: "/sync/history", method: "POST", body: body, clientId: traktClientId, token: traktToken)
    }

    func addToWatchlist(traktClientId: String, traktToken: String, item: MediaItem) async throws {
        let key = item.category == .movie ? "movies" : "shows"
        let body: [String: Any] = [key: [["ids": makeTraktIds(item)]]]
        _ = try await traktRequest(path: "/sync/watchlist", method: "POST", body: body, clientId: traktClientId, token: traktToken)
    }

    func rateItem(traktClientId: String, traktToken: String, item: MediaItem, score100: Int) async throws {
        let rating10 = max(1, min(10, Int(round(Double(score100) / 10.0))))
        let key = item.category == .movie ? "movies" : "shows"
        let body: [String: Any] = [
            key: [["rating": rating10, "ids": makeTraktIds(item)]]
        ]
        _ = try await traktRequest(path: "/sync/ratings", method: "POST", body: body, clientId: traktClientId, token: traktToken)
    }

    // MARK: - Trakt Calendar (My Upcoming TV Episodes)
    func fetchTraktSchedule(traktClientId: String, traktToken: String, tmdbKey: String) async throws -> [ScheduleItem] {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let today = df.string(from: Date())
        let data = try await traktRequest(path: "/calendars/my/shows/\(today)/7?extended=full", clientId: traktClientId, token: traktToken)
        let entries = try JSONDecoder().decode([TraktCalendarEntry].self, from: data)

        var schedule: [ScheduleItem] = []
        for entry in entries {
            let show = entry.show
            if isAnimeInTrakt(genres: show.genres, country: show.country, language: show.language) { continue }
            var cover: String? = nil
            if let tmdbId = show.ids.tmdb, !tmdbKey.isEmpty {
                cover = await fetchTMDBArt(tmdbId: tmdbId, isMovie: false, tmdbKey: tmdbKey)?.poster
            }
            schedule.append(
                ScheduleItem(
                    id: "trakt-cal-\(show.ids.trakt)-s\(entry.episode.season)e\(entry.episode.number)",
                    anilistId: nil,
                    tmdbId: show.ids.tmdb,
                    traktId: show.ids.trakt,
                    title: show.title,
                    episodeLabel: "S\(entry.episode.season) · E\(entry.episode.number)",
                    airingAt: parseDate(entry.first_aired),
                    category: .tv,
                    coverURL: cover,
                    accentHex: "#3A7BD5"
                )
            )
        }
        return schedule
    }

    // MARK: - TMDB Search (Strict Zero-Anime Overlap)
    func searchTMDB(query: String, category: MediaCategory, tmdbKey: String, includeAdult: Bool = false) async throws -> [MediaItem] {
        guard !tmdbKey.isEmpty else { return [] }
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let endpointPath: String
        switch category {
        case .tv: endpointPath = "/search/tv"
        case .movie: endpointPath = "/search/movie"
        default: endpointPath = "/search/multi"
        }

        let adultFlag = includeAdult ? "true" : "false"
        guard let url = URL(string: "\(tmdbBase)\(endpointPath)?api_key=\(tmdbKey)&query=\(encoded)&include_adult=\(adultFlag)") else {
            return []
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let decoded = try JSONDecoder().decode(TMDBSearchResponse.self, from: data)

        return decoded.results.compactMap { res in
            if !includeAdult && res.adult == true {
                return nil
            }
            let type: MediaCategory
            if category == .tv || res.media_type == "tv" {
                type = .tv
            } else if category == .movie || res.media_type == "movie" {
                type = .movie
            } else {
                return nil
            }

            // Strictly block anime so AniList remains the sole anime source
            if isAnimeInTMDB(genreIds: res.genre_ids, originCountries: res.origin_country, originalLanguage: res.original_language) {
                return nil
            }

            let title = res.title ?? res.name ?? "Untitled"
            let dateStr = res.release_date ?? res.first_air_date ?? ""
            let year = Int(dateStr.prefix(4))

            return MediaItem(
                id: "trakt-\(type == .movie ? "movie" : "tv")-\(res.id)",
                source: .trakt,
                category: type,
                anilistId: nil,
                traktId: nil,
                tmdbId: res.id,
                title: title,
                subtitle: type == .movie ? "Movie" : "TV Series",
                synopsis: res.overview?.isEmpty == false ? res.overview! : "No synopsis available.",
                coverURL: res.poster_path.map { tmdbPosterBase + $0 },
                bannerURL: (res.backdrop_path ?? res.poster_path).map { tmdbBackdropBase + $0 },
                accentHex: type == .movie ? "#D96B43" : "#3A7BD5",
                status: nil,
                progress: 0,
                totalCount: type == .movie ? 1 : nil,
                currentSeason: type == .tv ? 1 : nil,
                currentEpisodeInSeason: type == .tv ? 0 : nil,
                score: 0,
                averageScore: res.vote_average.map { Int($0 * 10) },
                year: year,
                format: type == .movie ? "MOVIE" : "TV",
                countryOfOrigin: res.origin_country?.first,
                genres: [],
                updatedAt: Date.distantPast,
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: [],
                isAdult: res.adult
            )
        }
    }

    func searchTMDBByKeywords(
        keywords: [String],
        category: MediaCategory,
        tmdbKey: String,
        includeAdult: Bool = false
    ) async -> [MediaItem] {
        guard !tmdbKey.isEmpty else { return [] }
        let topKeywords = Array(keywords.filter { $0.count >= 3 }.prefix(2))
        guard !topKeywords.isEmpty else { return [] }

        var keywordIds: [Int] = []
        for kw in topKeywords {
            let encoded = kw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? kw
            guard let url = URL(string: "\(tmdbBase)/search/keyword?api_key=\(tmdbKey)&query=\(encoded)") else { continue }
            if let (data, _) = try? await URLSession.shared.data(from: url),
               let decoded = try? JSONDecoder().decode(TMDBKeywordSearchResponse.self, from: data) {
                keywordIds.append(contentsOf: decoded.results.prefix(2).map(\.id))
            }
        }
        let uniqueIds = Array(Set(keywordIds)).prefix(3)
        guard !uniqueIds.isEmpty else { return [] }

        let joinedIds = uniqueIds.map(String.init).joined(separator: "|")
        let adultFlag = includeAdult ? "true" : "false"
        var collected: [MediaItem] = []

        let targets: [MediaCategory]
        switch category {
        case .tv: targets = [.tv]
        case .movie: targets = [.movie]
        default: targets = [.tv, .movie]
        }

        for target in targets {
            let kind = target == .movie ? "movie" : "tv"
            guard let url = URL(string: "\(tmdbBase)/discover/\(kind)?api_key=\(tmdbKey)&with_keywords=\(joinedIds)&include_adult=\(adultFlag)&sort_by=popularity.desc") else {
                continue
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let decoded = try? JSONDecoder().decode(TMDBSearchResponse.self, from: data) else {
                continue
            }
            for res in decoded.results.prefix(12) {
                if !includeAdult && res.adult == true { continue }
                if isAnimeInTMDB(genreIds: res.genre_ids, originCountries: res.origin_country, originalLanguage: res.original_language) {
                    continue
                }
                let title = res.title ?? res.name ?? "Untitled"
                let dateStr = res.release_date ?? res.first_air_date ?? ""
                let year = Int(dateStr.prefix(4))
                collected.append(
                    MediaItem(
                        id: "trakt-\(target == .movie ? "movie" : "tv")-\(res.id)",
                        source: .trakt,
                        category: target,
                        anilistId: nil,
                        traktId: nil,
                        tmdbId: res.id,
                        title: title,
                        subtitle: target == .movie ? "Movie" : "TV Series",
                        synopsis: res.overview?.isEmpty == false ? res.overview! : "No synopsis available.",
                        coverURL: res.poster_path.map { tmdbPosterBase + $0 },
                        bannerURL: (res.backdrop_path ?? res.poster_path).map { tmdbBackdropBase + $0 },
                        accentHex: target == .movie ? "#D96B43" : "#3A7BD5",
                        status: nil,
                        progress: 0,
                        totalCount: target == .movie ? 1 : nil,
                        currentSeason: target == .tv ? 1 : nil,
                        currentEpisodeInSeason: target == .tv ? 0 : nil,
                        score: 0,
                        averageScore: res.vote_average.map { Int($0 * 10) },
                        year: year,
                        format: target == .movie ? "MOVIE" : "TV",
                        countryOfOrigin: res.origin_country?.first,
                        genres: [],
                        updatedAt: Date.distantPast,
                        nextAiringEpisode: nil,
                        nextAiringAt: nil,
                        relations: [],
                        isAdult: res.adult
                    )
                )
            }
        }
        return collected
    }

    // MARK: - Helpers
    private func hydrateArtwork(items: [MediaItem], tmdbKey: String) async -> [MediaItem] {
        await withTaskGroup(of: (Int, String?, String?).self) { group in
            for (index, item) in items.enumerated() {
                guard let tmdbId = item.tmdbId else { continue }
                let isMovie = item.category == .movie
                group.addTask {
                    let art = await self.fetchTMDBArt(tmdbId: tmdbId, isMovie: isMovie, tmdbKey: tmdbKey)
                    return (index, art?.poster, art?.backdrop)
                }
            }
            var updated = items
            for await (index, poster, backdrop) in group {
                updated[index].coverURL = poster
                updated[index].bannerURL = backdrop ?? poster
            }
            return updated
        }
    }

    private func fetchTMDBArt(tmdbId: Int, isMovie: Bool, tmdbKey: String) async -> (poster: String?, backdrop: String?)? {
        let kind = isMovie ? "movie" : "tv"
        guard let url = URL(string: "\(tmdbBase)/\(kind)/\(tmdbId)?api_key=\(tmdbKey)") else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let info = try? JSONDecoder().decode(TMDBDetailArt.self, from: data) else {
            return nil
        }
        return (
            info.poster_path.map { tmdbPosterBase + $0 },
            info.backdrop_path.map { tmdbBackdropBase + $0 }
        )
    }

    private func makeTraktIds(_ item: MediaItem) -> [String: Int] {
        var ids: [String: Int] = [:]
        if let traktId = item.traktId { ids["trakt"] = traktId }
        if let tmdbId = item.tmdbId { ids["tmdb"] = tmdbId }
        return ids
    }

    private func traktRequest(
        path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        clientId: String,
        token: String
    ) async throws -> Data {
        guard let url = URL(string: traktBase + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(clientId, forHTTPHeaderField: "trakt-api-key")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body = body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func parseDate(_ string: String?) -> Date {
        guard let string = string else { return Date.distantPast }
        return isoParser.date(from: string) ?? fallbackIsoParser.date(from: string) ?? Date.distantPast
    }
}

// MARK: - Trakt & TMDB DTOs
private struct TraktUserSettings: Decodable {
    struct User: Decodable { let username: String }
    let user: User
}

private struct TraktIds: Decodable {
    let trakt: Int
    let tmdb: Int?
}

private struct TraktShow: Decodable {
    let title: String
    let year: Int?
    let ids: TraktIds
    let overview: String?
    let rating: Double?
    let genres: [String]?
    let country: String?
    let language: String?
    let aired_episodes: Int?
}

private struct TraktMovie: Decodable {
    let title: String
    let year: Int?
    let ids: TraktIds
    let overview: String?
    let rating: Double?
    let genres: [String]?
    let country: String?
    let language: String?
}

private struct TraktWatchedShow: Decodable {
    struct Season: Decodable {
        struct Episode: Decodable { let number: Int }
        let number: Int
        let episodes: [Episode]
    }
    let last_watched_at: String?
    let last_updated_at: String?
    let show: TraktShow
    let seasons: [Season]?
}

private struct TraktWatchedMovie: Decodable {
    let last_watched_at: String?
    let last_updated_at: String?
    let movie: TraktMovie
}

private struct TraktWatchlistItem: Decodable {
    let listed_at: String?
    let show: TraktShow?
    let movie: TraktMovie?
}

private struct TraktCalendarEntry: Decodable {
    struct Episode: Decodable { let season: Int; let number: Int }
    let first_aired: String?
    let episode: Episode
    let show: TraktShow
}

private struct TMDBSearchResponse: Decodable {
    let results: [TMDBSearchResult]
}

private struct TMDBSearchResult: Decodable {
    let id: Int
    let media_type: String?
    let title: String?
    let name: String?
    let overview: String?
    let poster_path: String?
    let backdrop_path: String?
    let release_date: String?
    let first_air_date: String?
    let vote_average: Double?
    let genre_ids: [Int]?
    let origin_country: [String]?
    let original_language: String?
    let adult: Bool?
}

private struct TMDBKeywordSearchResponse: Decodable {
    struct Keyword: Decodable { let id: Int; let name: String }
    let results: [Keyword]
}

private struct TMDBDetailArt: Decodable {
    let poster_path: String?
    let backdrop_path: String?
}
