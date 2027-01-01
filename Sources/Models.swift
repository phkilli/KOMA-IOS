import SwiftUI

enum AppThemeMode: String, CaseIterable, Identifiable {
    case system = "System"
    case dark = "Dark Glass"
    case light = "Light Glass"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

enum MediaCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case all = "All"
    case anime = "Anime"
    case manga = "Manga"
    case tv = "TV"
    case movie = "Movies"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "sparkles"
        case .anime: return "play.tv"
        case .manga: return "book.closed"
        case .tv: return "tv"
        case .movie: return "film"
        }
    }
}

enum MangaSubFilter: String, CaseIterable, Identifiable {
    case all = "All Reading"
    case manga = "Manga (JP)"
    case manhwa = "Manhwa (KR)"
    case manhua = "Manhua (CN)"
    case novel = "Light Novels"

    var id: String { rawValue }
}

enum TrackStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case current = "CURRENT"
    case planning = "PLANNING"
    case completed = "COMPLETED"
    case paused = "PAUSED"
    case dropped = "DROPPED"

    var id: String { rawValue }

    func displayName(for category: MediaCategory) -> String {
        switch self {
        case .current:
            return category == .manga ? "Reading" : "Watching"
        case .planning:
            return category == .manga ? "Plan to Read" : "Plan to Watch"
        case .completed:
            return "Completed"
        case .paused:
            return "Paused"
        case .dropped:
            return "Dropped"
        }
    }

    var shortLabel: String {
        switch self {
        case .current: return "Active"
        case .planning: return "Planned"
        case .completed: return "Completed"
        case .paused: return "Paused"
        case .dropped: return "Dropped"
        }
    }

    var icon: String {
        switch self {
        case .current: return "play.fill"
        case .planning: return "bookmark.fill"
        case .completed: return "checkmark.circle.fill"
        case .paused: return "pause.circle.fill"
        case .dropped: return "xmark.circle.fill"
        }
    }
}

enum SortOption: String, CaseIterable, Identifiable {
    case updated = "Recently Updated"
    case score = "Highest Rated"
    case releaseDate = "Release Year"
    case title = "Title (A–Z)"
    case progress = "Progress %"

    var id: String { rawValue }
}

enum MediaSource: String, Codable, Hashable, Sendable {
    case anilist
    case trakt
}

enum KomaSourceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case tailscaleOnly = "tailscale_only"
    case hybrid = "hybrid"
    case reposOnly = "repos_only"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tailscaleOnly: return "Servers Only"
        case .hybrid: return "Hybrid (Auto)"
        case .reposOnly: return "Direct Sources"
        }
    }

    var shortLabel: String {
        switch self {
        case .tailscaleOnly: return "Servers"
        case .hybrid: return "Hybrid"
        case .reposOnly: return "Direct"
        }
    }

    var allowsDirectRepos: Bool {
        self == .hybrid || self == .reposOnly
    }

    var allowsLocalServers: Bool {
        self == .tailscaleOnly || self == .hybrid
    }
}

struct RelatedMedia: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let title: String
    let relationType: String
    let category: MediaCategory
    let format: String?
    let coverURL: String?

    var formattedRelation: String {
        relationType
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }
}

struct MediaItem: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let source: MediaSource
    let category: MediaCategory
    let anilistId: Int?
    let traktId: Int?
    let tmdbId: Int?

    var title: String
    var subtitle: String?
    var synopsis: String
    var coverURL: String?
    var bannerURL: String?
    var accentHex: String?

    var status: TrackStatus?
    var progress: Int
    var totalCount: Int?
    var currentSeason: Int?
    var currentEpisodeInSeason: Int?

    var score: Int // Normalized 0-100
    var averageScore: Int?
    var year: Int?
    var format: String?
    var countryOfOrigin: String?
    var genres: [String]
    var updatedAt: Date

    var nextAiringEpisode: Int?
    var nextAiringAt: Date?
    var relations: [RelatedMedia]
    var malId: Int? = nil
    var hasEnglishDubSignal: Bool? = nil
    var isAdult: Bool? = nil
    var romajiTitle: String? = nil
    var nativeTitle: String? = nil
    var synonyms: [String]? = nil
    var tags: [String]? = nil
    var studios: [String]? = nil

    var isNSFW: Bool {
        if isAdult == true { return true }
        return genres.contains { $0.caseInsensitiveCompare("Hentai") == .orderedSame }
    }

    var isInLibrary: Bool { status != nil }

    var unitLabel: String {
        switch category {
        case .anime, .tv: return "Ep"
        case .manga: return "Ch"
        case .movie, .all: return ""
        }
    }

    var quickActionLabel: String {
        switch category {
        case .anime, .tv: return "+1 Ep"
        case .manga: return "+1 Ch"
        case .movie: return status == .completed ? "Watched" : "Watch"
        case .all: return "+1"
        }
    }

    var progressText: String {
        switch category {
        case .movie:
            return status == .completed ? "Watched" : (year.map { "\($0)" } ?? "Movie")
        case .tv:
            if let s = currentSeason, let e = currentEpisodeInSeason {
                if let total = totalCount, total > 0 {
                    return "S\(s) · E\(e) (\(progress)/\(total))"
                }
                return "S\(s) · E\(e)"
            }
            if let total = totalCount, total > 0 {
                return "Ep \(progress) / \(total)"
            }
            return "Ep \(progress)"
        case .anime, .manga, .all:
            if let total = totalCount, total > 0 {
                return "\(unitLabel) \(progress) / \(total)"
            }
            return "\(unitLabel) \(progress)"
        }
    }

    var progressFraction: Double {
        if category == .movie {
            return status == .completed ? 1.0 : 0.0
        }
        guard let total = totalCount, total > 0 else {
            return progress > 0 ? 0.35 : 0.0
        }
        return min(max(Double(progress) / Double(total), 0.0), 1.0)
    }

    var mangaSubType: MangaSubFilter {
        if format?.uppercased() == "NOVEL" { return .novel }
        switch countryOfOrigin?.uppercased() {
        case "KR": return .manhwa
        case "CN", "TW": return .manhua
        default: return .manga
        }
    }

    var badgeText: String {
        switch category {
        case .manga:
            if format?.uppercased() == "NOVEL" { return "NOVEL" }
            if countryOfOrigin?.uppercased() == "KR" { return "MANHWA" }
            if countryOfOrigin?.uppercased() == "CN" || countryOfOrigin?.uppercased() == "TW" { return "MANHUA" }
            return "MANGA"
        case .anime:
            switch format?.uppercased() {
            case "MOVIE": return "ANIME MOVIE"
            case "OVA": return "ANIME · OVA"
            case "ONA": return "ANIME · ONA"
            case "SPECIAL": return "ANIME · SPECIAL"
            default: return "ANIME"
            }
        case .tv:
            return "TV"
        case .movie:
            return "MOVIE"
        case .all:
            return ""
        }
    }
}

struct ScheduleItem: Identifiable, Hashable {
    let id: String
    let anilistId: Int?
    let tmdbId: Int?
    let traktId: Int?
    let title: String
    let episodeLabel: String
    let airingAt: Date
    let category: MediaCategory
    let coverURL: String?
    let accentHex: String?
    var isAdult: Bool? = nil
}

struct MangaDropItem: Identifiable, Hashable {
    let id: String
    let anilistId: Int?
    let mangaDexId: String
    let title: String
    let chapterNumber: Double?
    let chapterLabel: String
    let chapterTitle: String?
    let publishedAt: Date
    let coverURL: String?
    let accentHex: String?
    let mangaSubType: MangaSubFilter
    let badgeText: String
    let userProgress: Int?
    var isAdult: Bool? = nil

    var isNewForUser: Bool {
        guard let ch = chapterNumber, let prog = userProgress else { return false }
        return ch > Double(prog)
    }
}

struct RecommendedMediaItem: Identifiable, Hashable, Codable {
    var id: String { item.id }
    let item: MediaItem
    let reason: String
    let sourceTitle: String
    let rating: Int
}

enum SavedMediaType: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case anime = "anime"
    case manga = "manga"
    case manhwa = "manhwa"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .anime: return "Anime"
        case .manga: return "Manga"
        case .manhwa: return "Manhwa"
        }
    }

    var mediaCategory: MediaCategory {
        self == .anime ? .anime : .manga
    }

    var countryOfOrigin: String? {
        self == .manhwa ? "KR" : nil
    }
}

enum SavedSortOption: String, CaseIterable, Identifiable {
    case recentlyAdded = "Recently Added"
    case titleAZ = "Title A–Z"

    var id: String { rawValue }
}

struct SavedMediaItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    var title: String
    var coverURL: String?
    var mediaType: SavedMediaType
    var isNSFW: Bool
    var addedAt: Date
    var updatedAt: Date
    var sourceHint: String? = nil
    var note: String? = nil
    var anilistId: Int? = nil
    var isDeleted: Bool = false

    func toFallbackMediaItem() -> MediaItem {
        let inferredAniListId: Int? = anilistId ?? {
            if id.hasPrefix("anilist-") {
                return Int(id.dropFirst("anilist-".count))
            }
            return nil
        }()

        return MediaItem(
            id: id,
            source: .anilist,
            category: mediaType.mediaCategory,
            anilistId: inferredAniListId,
            traktId: nil,
            tmdbId: nil,
            title: title,
            subtitle: sourceHint,
            synopsis: note ?? (sourceHint.map { "Saved from \($0)" } ?? "Saved for later"),
            coverURL: coverURL,
            bannerURL: nil,
            accentHex: nil,
            status: nil,
            progress: 0,
            totalCount: nil,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: 0,
            averageScore: nil,
            year: nil,
            format: mediaType == .anime ? "TV" : "MANGA",
            countryOfOrigin: mediaType.countryOfOrigin,
            genres: [],
            updatedAt: updatedAt,
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: [],
            malId: nil,
            hasEnglishDubSignal: nil,
            isAdult: isNSFW
        )
    }
}

struct AIDailyRecommendationItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String { item.id }
    var item: MediaItem
    var reason: String
    var isRewatch: Bool
}

struct PersistedAIDailyPicksPayload: Codable, Sendable {
    var windowKey: String
    var generatedAt: Date
    var pickedForYou: [AIDailyRecommendationItem]
    var worthARewatch: [AIDailyRecommendationItem]
}

enum PinnedRawSourceKind: String, Codable, Hashable, Sendable {
    case directAddon
    case seanime
    case suwayomi
    case pcBridge
}

struct PinnedRawSourceContext: Hashable, Sendable {
    let sourceId: String
    let sourceName: String
    let sourceType: PinnedRawSourceKind
    let rawMediaId: String
    let rawUrl: String
    let mediaCategory: MediaCategory
    let isNsfw: Bool
    var genres: [String] = []
    var categoryLinks: [DirectRepoCategory] = []
    var suwayomiMangaId: Int? = nil
    var preloadedSeanimeEpisodes: [SeanimeEpisode] = []
}
