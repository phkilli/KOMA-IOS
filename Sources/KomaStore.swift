import SwiftUI
import UIKit

@MainActor
final class KomaStore: ObservableObject {
    let auth = AuthManager()
    private let aniList = AniListService()
    private let traktTMDB = TraktTMDBService()

    // Data
    @Published var library: [MediaItem] = []
    @Published var schedule: [ScheduleItem] = []
    @Published var searchResults: [MediaItem] = []

    // Filters & Sorting
    @Published var selectedCategory: MediaCategory = .all
    @Published var selectedMangaSubFilter: MangaSubFilter = .all
    @Published var selectedSort: SortOption = .updated
    @Published var selectedLibraryStatus: TrackStatus = .current

    // UI State
    @Published var isLoading = false
    @Published var isSearching = false
    @Published var toastMessage: String?

    // Theme
    @Published var themeMode: AppThemeMode {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: "koma_theme_mode") }
    }

    // API Keys (Editable directly in Settings without rebuilding)
    @Published var aniListClientId: String {
        didSet { KeychainHelper.save(aniListClientId, for: "cfg_anilist_client_id") }
    }
    @Published var traktClientId: String {
        didSet { KeychainHelper.save(traktClientId, for: "cfg_trakt_client_id") }
    }
    @Published var traktClientSecret: String {
        didSet { KeychainHelper.save(traktClientSecret, for: "cfg_trakt_client_secret") }
    }
    @Published var tmdbApiKey: String {
        didSet { KeychainHelper.save(tmdbApiKey, for: "cfg_tmdb_api_key") }
    }

    init() {
        let savedTheme = UserDefaults.standard.string(forKey: "koma_theme_mode") ?? AppThemeMode.dark.rawValue
        self.themeMode = AppThemeMode(rawValue: savedTheme) ?? .dark

        self.aniListClientId = KeychainHelper.read(for: "cfg_anilist_client_id") ?? AppConfig.defaultAniListClientId
        self.traktClientId = KeychainHelper.read(for: "cfg_trakt_client_id") ?? AppConfig.defaultTraktClientId
        self.traktClientSecret = KeychainHelper.read(for: "cfg_trakt_client_secret") ?? AppConfig.defaultTraktClientSecret
        self.tmdbApiKey = KeychainHelper.read(for: "cfg_tmdb_api_key") ?? AppConfig.defaultTMDBApiKey
    }

    func bootstrap() async {
        await refreshAll()
    }

    // MARK: - Filtered & Sorted Views
    func filteredItems(status: TrackStatus? = nil, categoryOverride: MediaCategory? = nil) -> [MediaItem] {
        let activeCat = categoryOverride ?? selectedCategory
        let filtered = library.filter { item in
            if let status = status, item.status != status { return false }
            if activeCat != .all && item.category != activeCat { return false }
            if activeCat == .manga && selectedMangaSubFilter != .all {
                return item.mangaSubType == selectedMangaSubFilter
            }
            return true
        }
        return sortItems(filtered)
    }

    var activeItems: [MediaItem] {
        filteredItems(status: .current)
    }

    var quickTrackItem: MediaItem? {
        activeItems.first ?? library.filter { $0.status == .current }.sorted(by: { $0.updatedAt > $1.updatedAt }).first
    }

    var filteredSchedule: [ScheduleItem] {
        schedule.filter { entry in
            switch selectedCategory {
            case .all: return true
            case .anime: return entry.category == .anime
            case .tv: return entry.category == .tv
            default: return true
            }
        }
    }

    private func sortItems(_ list: [MediaItem]) -> [MediaItem] {
        switch selectedSort {
        case .updated:
            return list.sorted { $0.updatedAt > $1.updatedAt }
        case .score:
            return list.sorted { ($0.score > 0 ? $0.score : ($0.averageScore ?? 0)) > ($1.score > 0 ? $1.score : ($1.averageScore ?? 0)) }
        case .releaseDate:
            return list.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        case .title:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .progress:
            return list.sorted { $0.progressFraction > $1.progressFraction }
        }
    }

    // MARK: - Syncing
    func refreshAll() async {
        isLoading = true
        defer { isLoading = false }

        var combinedLibrary: [MediaItem] = []
        var combinedSchedule: [ScheduleItem] = []

        // 1. AniList Library (Anime + Manga + Manhwa + Novels)
        if let token = auth.aniListToken {
            do {
                let userId: Int
                if let cached = auth.aniListUserId {
                    userId = cached
                } else {
                    let viewer = try await aniList.fetchViewer(token: token)
                    auth.saveAniListUser(id: viewer.id, name: viewer.name)
                    userId = viewer.id
                }
                let alItems = try await aniList.fetchLibrary(userId: userId, token: token)
                combinedLibrary.append(contentsOf: alItems)
            } catch {
                showToast("Couldn't sync AniList: \(error.localizedDescription)")
            }
        }

        // 2. Trakt + TMDB Library (TV + Movies, Zero Anime)
        if let traktToken = auth.traktToken, !traktClientId.isEmpty {
            do {
                if auth.traktUsername == nil {
                    let name = try await traktTMDB.fetchTraktUsername(clientId: traktClientId, token: traktToken)
                    auth.saveTraktUsername(name)
                }
                let traktItems = try await traktTMDB.fetchLibrary(
                    traktClientId: traktClientId,
                    traktToken: traktToken,
                    tmdbKey: tmdbApiKey
                )
                combinedLibrary.append(contentsOf: traktItems)

                if let tvSchedule = try? await traktTMDB.fetchTraktSchedule(
                    traktClientId: traktClientId,
                    traktToken: traktToken,
                    tmdbKey: tmdbApiKey
                ) {
                    combinedSchedule.append(contentsOf: tvSchedule)
                }
            } catch {
                showToast("Couldn't sync Trakt: \(error.localizedDescription)")
            }
        }

        // 3. AniList Weekly Airing Schedule (Works even before logging in)
        if let animeSchedule = try? await aniList.fetchAiringSchedule(daysAhead: 7) {
            combinedSchedule.append(contentsOf: animeSchedule)
        }

        library = combinedLibrary
        schedule = combinedSchedule.sorted { $0.airingAt < $1.airingAt }
    }

    // MARK: - Quick +1 Action
    func quickIncrement(_ item: MediaItem) async {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        switch item.source {
        case .anilist:
            guard let token = auth.aniListToken, let mediaId = item.anilistId else {
                showToast("Connect AniList in Settings to track.")
                return
            }
            let nextProgress = item.progress + 1
            let isDone = item.totalCount != nil && nextProgress >= item.totalCount!
            let nextStatus: TrackStatus = isDone ? .completed : (item.status ?? .current)
            applyLocalUpdate(id: item.id, status: nextStatus, progress: nextProgress, score: item.score)

            do {
                try await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: nextStatus,
                    progress: nextProgress,
                    score: item.score
                )
                showToast("\(item.title) → \(item.unitLabel) \(nextProgress)")
            } catch {
                showToast("Failed to update AniList")
            }

        case .trakt:
            guard let token = auth.traktToken, !traktClientId.isEmpty else {
                showToast("Connect Trakt in Settings to track.")
                return
            }
            do {
                if item.category == .movie {
                    try await traktTMDB.markMovieWatched(traktClientId: traktClientId, traktToken: token, item: item)
                    applyLocalUpdate(id: item.id, status: .completed, progress: 1, score: item.score)
                    showToast("Marked \(item.title) as watched")
                } else {
                    let result = try await traktTMDB.incrementTVEpisode(traktClientId: traktClientId, traktToken: token, item: item)
                    let nextTotal = item.progress + 1
                    applyLocalUpdate(
                        id: item.id,
                        status: .current,
                        progress: nextTotal,
                        score: item.score,
                        season: result.season,
                        epInSeason: result.episode
                    )
                    showToast("\(item.title) → S\(result.season) · E\(result.episode)")
                }
            } catch {
                showToast("Failed to update Trakt")
            }
        }
    }

    // MARK: - Full Detail Update
    func saveItemUpdate(_ item: MediaItem, status: TrackStatus, progress: Int, score: Int) async {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        switch item.source {
        case .anilist:
            guard let token = auth.aniListToken, let mediaId = item.anilistId else {
                showToast("Sign in to AniList in Settings first.")
                return
            }
            upsertLocalItem(item, status: status, progress: progress, score: score)
            do {
                try await aniList.updateEntry(token: token, mediaId: mediaId, status: status, progress: progress, score: score)
                showToast("Saved to AniList")
            } catch {
                showToast("AniList save failed")
            }

        case .trakt:
            guard let token = auth.traktToken, !traktClientId.isEmpty else {
                showToast("Sign in to Trakt in Settings first.")
                return
            }
            upsertLocalItem(item, status: status, progress: progress, score: score)
            do {
                if status == .planning {
                    try await traktTMDB.addToWatchlist(traktClientId: traktClientId, traktToken: token, item: item)
                } else if item.category == .movie && status == .completed {
                    try await traktTMDB.markMovieWatched(traktClientId: traktClientId, traktToken: token, item: item)
                }
                if score > 0 {
                    try await traktTMDB.rateItem(traktClientId: traktClientId, traktToken: token, item: item, score100: score)
                }
                showToast("Saved to Trakt")
            } catch {
                showToast("Trakt save failed")
            }
        }
    }

    // MARK: - Unified Search (AniList + TMDB with Zero Overlap)
    func search(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }

        var combined: [MediaItem] = []

        if selectedCategory == .all || selectedCategory == .anime || selectedCategory == .manga {
            if let alResults = try? await aniList.search(query: trimmed, category: selectedCategory) {
                combined.append(contentsOf: alResults)
            }
        }

        if selectedCategory == .all || selectedCategory == .tv || selectedCategory == .movie {
            if !tmdbApiKey.isEmpty {
                if let tmdbResults = try? await traktTMDB.searchTMDB(query: trimmed, category: selectedCategory, tmdbKey: tmdbApiKey) {
                    combined.append(contentsOf: tmdbResults)
                }
            }
        }

        // Merge with existing library state so status/progress displays accurately
        let libraryMap = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        searchResults = combined.map { libraryMap[$0.id] ?? $0 }
    }

    func fetchAniListItem(id: Int) async -> MediaItem? {
        if let existing = library.first(where: { $0.anilistId == id }) {
            return existing
        }
        return try? await aniList.fetchMediaDetail(token: auth.aniListToken, mediaId: id)
    }

    // MARK: - Login Actions
    func connectAniList() async {
        if await auth.loginAniList(clientId: aniListClientId) {
            await refreshAll()
            showToast("Connected to AniList")
        }
    }

    func connectTrakt() async {
        if await auth.loginTrakt(clientId: traktClientId, clientSecret: traktClientSecret) {
            await refreshAll()
            showToast("Connected to Trakt")
        }
    }

    // MARK: - Local Optimistic Helpers
    private func applyLocalUpdate(
        id: String,
        status: TrackStatus,
        progress: Int,
        score: Int,
        season: Int? = nil,
        epInSeason: Int? = nil
    ) {
        if let idx = library.firstIndex(where: { $0.id == id }) {
            library[idx].status = status
            library[idx].progress = progress
            library[idx].score = score
            library[idx].updatedAt = Date()
            if let s = season { library[idx].currentSeason = s }
            if let e = epInSeason { library[idx].currentEpisodeInSeason = e }
        }
    }

    private func upsertLocalItem(_ item: MediaItem, status: TrackStatus, progress: Int, score: Int) {
        if let idx = library.firstIndex(where: { $0.id == item.id }) {
            library[idx].status = status
            library[idx].progress = progress
            library[idx].score = score
            library[idx].updatedAt = Date()
        } else {
            var copy = item
            copy.status = status
            copy.progress = progress
            copy.score = score
            copy.updatedAt = Date()
            library.insert(copy, at: 0)
        }
    }

    func showToast(_ message: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            toastMessage = message
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toastMessage == message {
                withAnimation(.easeOut) {
                    toastMessage = nil
                }
            }
        }
    }
}
