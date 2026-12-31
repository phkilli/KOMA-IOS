import SwiftUI
import UIKit
import Combine

struct MergedContinueWatchingItem: Identifiable, Hashable {
    var id: String { "cw-anime-\(anilistId)" }
    let anilistId: Int
    let item: MediaItem
    let localRecord: LocalAnimeWatchRecord?

    var targetEpisodeNumber: Int {
        if let localRecord {
            if localRecord.hasResumableLastEpisode {
                return localRecord.lastEpisodeNumber
            }
            let next = max(localRecord.nextTargetEpisodeNumber, item.progress + 1)
            if let total = item.totalCount ?? localRecord.totalEpisodes, total > 0 {
                return min(next, total)
            }
            return max(1, next)
        }
        let next = max(1, item.progress + 1)
        if let total = item.totalCount, total > 0 {
            return min(next, total)
        }
        return next
    }

    var subtitleText: String {
        if let localRecord {
            return localRecord.formattedResumeLabel
        }
        return item.progressText
    }

    var ctaText: String {
        if let localRecord, localRecord.hasResumableLastEpisode {
            return "Resume"
        }
        return "Ep. \(targetEpisodeNumber)"
    }

    var heroCTALabel: String {
        if let localRecord {
            return localRecord.primaryCTALabel
        }
        return "Watch Ep. \(targetEpisodeNumber)"
    }

    var progressFraction: Double {
        if let localRecord {
            return localRecord.activeProgressFraction
        }
        return item.progressFraction
    }
}

enum ServerProfileKind: String, CaseIterable, Identifiable, Codable {
    case homeWiFi = "Home Wi-Fi"
    case remoteTailscale = "Remote / Tailscale"

    var id: String { rawValue }
}

@MainActor
final class KomaStore: ObservableObject {
    let auth = AuthManager()
    let notifications = NotificationManager()
    let suwayomi = SuwayomiService()
    let seanime = SeanimeService()
    let offlineChapters = OfflineChapterStore()
    let watchHistory = LocalWatchHistoryStore()
    let sourceMappings = SourceMappingStore()
    let aiService = KomaAIService()
    let cloudSync = CloudSyncService()
    let directRepos = DirectRepoService()
    let jsRuntime = JSExtensionRuntime()
    let episodeCache = EpisodeCacheManager.shared
    let watchTime = WatchTimeTracker.shared
    let networkMonitor = NetworkMonitor.shared
    let aniList = AniListService()
    private let traktTMDB = TraktTMDBService()
    private let mangaDropsService = MangaDropsService()
    private let discoverService = DiscoverService()
    private var cancellables = Set<AnyCancellable>()

    // Data
    @Published var library: [MediaItem] = []
    @Published var schedule: [ScheduleItem] = []
    @Published var globalAnimeSchedule: [ScheduleItem] = []
    @Published var mangaDrops: [MangaDropItem] = []
    @Published var globalMangaDrops: [MangaDropItem] = []
    @Published var searchResults: [MediaItem] = []
    @Published var annotatedSearchResults: [AnnotatedSearchResult] = []
    @Published var recentSearches: [String] = []

    // Discover Feed
    @Published var seasonalAnime: [MediaItem] = []
    @Published var trendingManga: [MediaItem] = []
    @Published var trendingTVMovies: [MediaItem] = []
    @Published var isLoadingDiscover = false

    // Personalized Recommendations
    @Published var animeRecommendations: [RecommendedMediaItem] = []
    @Published var mangaRecommendations: [RecommendedMediaItem] = []
    @Published var isLoadingRecommendations = false
    @Published var aiPickedForYou: [AIDailyRecommendationItem] = []
    @Published var aiWorthARewatch: [AIDailyRecommendationItem] = []
    @Published var aiDailyWindowKey: String = ""
    @Published var isLoadingAIDailyPicks = false

    // Filters & Sorting
    @Published var selectedCategory: MediaCategory = .all
    @Published var selectedMangaSubFilter: MangaSubFilter = .all
    @Published var selectedSort: SortOption = .updated
    @Published var selectedLibraryStatus: TrackStatus = .current
    @Published var scheduleOnlyMyLibrary: Bool = true

    // AniList Search & Hub Filters
    @Published var aniListFilter = AniListSearchFilter()
    @Published var availableGenres: [String] = AniListTaxonomyCache.fallbackGenres
    @Published var availableTags: [AniListTagOption] = AniListTaxonomyCache.fallbackTags
    @Published var filteredBrowseAnime: [MediaItem] = []
    @Published var filteredBrowseManga: [MediaItem] = []
    @Published var isLoadingFilteredBrowse = false
    @Published var dubbedMalIDs: Set<Int> = []
    @Published var incompleteDubMalIDs: Set<Int> = []

    // UI State
    @Published var isLoading = false
    @Published var isLoadingDrops = false
    @Published var isSearching = false
    @Published var isSearchingSuwayomi = false
    @Published var suwayomiSearchResults: [SuwayomiManga] = []
    @Published var isSearchingDirectSources = false
    @Published var directSearchResults: [DirectMediaResult] = []
    @Published var savedForLaterRecords: [SavedMediaItem] = []
    @Published var toastMessage: String?
    @Published var undoSnapshot: UndoSnapshot?
    @Published var unreachableServers: Set<String> = []
    @Published var offlineBannerDismissed = false
    @Published var isRetryingServers = false
    private var isSwitchingProfile = false
    private var cloudPushTask: Task<Void, Never>?
    private var undoDismissTask: Task<Void, Never>?
    private var lastAutoPullAt: Date = .distantPast

    // Cross-Device GitHub Gist Sync
    @Published var githubSyncToken: String {
        didSet { KeychainHelper.save(githubSyncToken, for: "cfg_github_sync_token") }
    }
    @Published var githubSyncGistId: String {
        didSet { KeychainHelper.save(githubSyncGistId, for: "cfg_github_sync_gist_id") }
    }
    @Published var lastCloudSyncAt: Date? {
        didSet {
            if let lastCloudSyncAt {
                UserDefaults.standard.set(lastCloudSyncAt.timeIntervalSince1970, forKey: "koma_last_cloud_sync_at")
            } else {
                UserDefaults.standard.removeObject(forKey: "koma_last_cloud_sync_at")
            }
        }
    }
    @Published var isSyncingCloud = false
    @Published var cloudSyncError: String?

    // Theme & Launch
    @Published var themeMode: AppThemeMode {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: "koma_theme_mode") }
    }
    @Published var selectedTheme: KomaTheme {
        didSet {
            UserDefaults.standard.set(selectedTheme.rawValue, forKey: "koma_selected_theme")
            if themeMode != selectedTheme.preferredMode {
                themeMode = selectedTheme.preferredMode
            }
        }
    }
    @Published var animatedLaunchScreenEnabled: Bool {
        didSet { UserDefaults.standard.set(animatedLaunchScreenEnabled, forKey: "koma_animated_launch_screen") }
    }
    @Published var showNSFWContent: Bool {
        didSet {
            UserDefaults.standard.set(showNSFWContent, forKey: "koma_show_nsfw_content")
            if !showNSFWContent {
                aniListFilter.adultFilter = .safeOnly
            }
            syncNotifications()
            Task { await self.loadDiscoverIfNeeded(force: true) }
        }
    }
    @Published var sourceMode: KomaSourceMode {
        didSet {
            UserDefaults.standard.set(sourceMode.rawValue, forKey: "koma_source_mode_v1")
            if !sourceMode.allowsLocalServers {
                unreachableServers.removeAll()
                offlineBannerDismissed = false
            }
        }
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

    // Server Profiles (Home Wi-Fi vs. Remote / Tailscale)
    @Published var activeServerProfile: ServerProfileKind {
        didSet {
            UserDefaults.standard.set(activeServerProfile.rawValue, forKey: "koma_active_server_profile")
        }
    }

    // Suwayomi Server (LAN / Tailscale)
    @Published var suwayomiServerURL: String {
        didSet {
            KeychainHelper.save(suwayomiServerURL, for: "cfg_suwayomi_url")
            if !isSwitchingProfile {
                KeychainHelper.save(suwayomiServerURL, for: Self.suwayomiProfileKey(for: activeServerProfile))
            }
        }
    }
    @Published var suwayomiUsername: String {
        didSet { KeychainHelper.save(suwayomiUsername, for: "cfg_suwayomi_username") }
    }
    @Published var suwayomiPassword: String {
        didSet { KeychainHelper.save(suwayomiPassword, for: "cfg_suwayomi_password") }
    }
    @Published var suwayomiPreferredLanguages: [String] {
        didSet { UserDefaults.standard.set(suwayomiPreferredLanguages, forKey: "koma_suwayomi_preferred_langs") }
    }

    var suwayomiConfig: SuwayomiConfig {
        SuwayomiConfig(
            serverURL: suwayomiServerURL,
            username: suwayomiUsername,
            password: suwayomiPassword
        )
    }

    // Seanime Server (LAN / Tailscale)
    @Published var seanimeServerURL: String {
        didSet {
            KeychainHelper.save(seanimeServerURL, for: "cfg_seanime_url")
            if !isSwitchingProfile {
                KeychainHelper.save(seanimeServerURL, for: Self.seanimeProfileKey(for: activeServerProfile))
            }
        }
    }
    @Published var seanimeAuthToken: String {
        didSet { KeychainHelper.save(seanimeAuthToken, for: "cfg_seanime_token") }
    }
    @Published var seanimeDefaultProvider: String {
        didSet { UserDefaults.standard.set(seanimeDefaultProvider, forKey: "koma_seanime_provider") }
    }
    @Published var seanimePreferDub: Bool {
        didSet { UserDefaults.standard.set(seanimePreferDub, forKey: "koma_seanime_prefer_dub") }
    }
    @Published var defaultAnimePlayer: AnimePlayerPreference {
        didSet { UserDefaults.standard.set(defaultAnimePlayer.rawValue, forKey: "koma_default_anime_player") }
    }
    @Published var seanimeProviders: [SeanimeProvider] = []
    @Published var pendingExternalMark: ExternalPlaybackPendingMark? = nil

    var seanimeConfig: SeanimeConfig {
        SeanimeConfig(
            serverURL: seanimeServerURL,
            authToken: seanimeAuthToken
        )
    }

    // Koma AI Assistant
    @Published var aiProvider: KomaAIProvider {
        didSet { UserDefaults.standard.set(aiProvider.rawValue, forKey: "koma_ai_provider") }
    }
    @Published var geminiApiKey: String {
        didSet { KeychainHelper.save(geminiApiKey, for: "cfg_gemini_api_key") }
    }
    @Published var geminiModel: String {
        didSet { UserDefaults.standard.set(geminiModel, forKey: "koma_gemini_model") }
    }
    @Published var geminiThinkingLevel: KomaAIThinkingLevel {
        didSet { UserDefaults.standard.set(geminiThinkingLevel.rawValue, forKey: "koma_gemini_thinking_level") }
    }
    @Published var openAIBaseURL: String {
        didSet { UserDefaults.standard.set(openAIBaseURL, forKey: "koma_openai_base_url") }
    }
    @Published var openAIAPIKey: String {
        didSet { KeychainHelper.save(openAIAPIKey, for: "cfg_openai_api_key") }
    }
    @Published var openAIModel: String {
        didSet { UserDefaults.standard.set(openAIModel, forKey: "koma_openai_model") }
    }
    @Published var aiSpoilerShieldDefault: Bool {
        didSet { UserDefaults.standard.set(aiSpoilerShieldDefault, forKey: "koma_ai_spoiler_shield") }
    }

    var aiConfig: KomaAIConfig {
        KomaAIConfig(
            provider: aiProvider,
            geminiAPIKey: geminiApiKey,
            geminiModel: geminiModel,
            thinkingLevel: geminiThinkingLevel,
            openAIBaseURL: openAIBaseURL,
            openAIAPIKey: openAIAPIKey,
            openAIModel: openAIModel
        )
    }

    init() {
        let savedThemeKey = UserDefaults.standard.string(forKey: "koma_selected_theme") ?? KomaTheme.prismGlass.rawValue
        let loadedTheme = KomaTheme(rawValue: savedThemeKey) ?? .prismGlass
        self.selectedTheme = loadedTheme

        let savedMode = UserDefaults.standard.string(forKey: "koma_theme_mode") ?? loadedTheme.preferredMode.rawValue
        self.themeMode = AppThemeMode(rawValue: savedMode) ?? loadedTheme.preferredMode
        if UserDefaults.standard.object(forKey: "koma_animated_launch_screen") == nil {
            self.animatedLaunchScreenEnabled = true
        } else {
            self.animatedLaunchScreenEnabled = UserDefaults.standard.bool(forKey: "koma_animated_launch_screen")
        }
        self.showNSFWContent = UserDefaults.standard.bool(forKey: "koma_show_nsfw_content")
        let savedSourceMode = UserDefaults.standard.string(forKey: "koma_source_mode_v1") ?? KomaSourceMode.hybrid.rawValue
        self.sourceMode = KomaSourceMode(rawValue: savedSourceMode) ?? .hybrid
        self.recentSearches = UserDefaults.standard.stringArray(forKey: "koma_recent_searches_v1") ?? []

        self.aniListClientId = KeychainHelper.read(for: "cfg_anilist_client_id") ?? AppConfig.defaultAniListClientId
        self.traktClientId = KeychainHelper.read(for: "cfg_trakt_client_id") ?? AppConfig.defaultTraktClientId
        self.traktClientSecret = KeychainHelper.read(for: "cfg_trakt_client_secret") ?? AppConfig.defaultTraktClientSecret
        self.tmdbApiKey = KeychainHelper.read(for: "cfg_tmdb_api_key") ?? AppConfig.defaultTMDBApiKey
        let savedProfileRaw = UserDefaults.standard.string(forKey: "koma_active_server_profile") ?? ServerProfileKind.homeWiFi.rawValue
        let loadedProfile = ServerProfileKind(rawValue: savedProfileRaw) ?? .homeWiFi
        self.activeServerProfile = loadedProfile

        let savedLangs = UserDefaults.standard.stringArray(forKey: "koma_suwayomi_preferred_langs")
        self.suwayomiPreferredLanguages = (savedLangs?.isEmpty == false) ? savedLangs! : ["en", "all", "multi", "ar"]

        let initialSuwayomiURL = KeychainHelper.read(for: "cfg_suwayomi_url") ?? ""
        let initialSeanimeURL = KeychainHelper.read(for: "cfg_seanime_url") ?? ""
        self.suwayomiServerURL = initialSuwayomiURL
        self.suwayomiUsername = KeychainHelper.read(for: "cfg_suwayomi_username") ?? ""
        self.suwayomiPassword = KeychainHelper.read(for: "cfg_suwayomi_password") ?? ""
        self.seanimeServerURL = initialSeanimeURL

        // Migrate existing URLs into the active profile slot if empty
        if (KeychainHelper.read(for: Self.suwayomiProfileKey(for: loadedProfile)) ?? "").isEmpty && !initialSuwayomiURL.isEmpty {
            KeychainHelper.save(initialSuwayomiURL, for: Self.suwayomiProfileKey(for: loadedProfile))
        }
        if (KeychainHelper.read(for: Self.seanimeProfileKey(for: loadedProfile)) ?? "").isEmpty && !initialSeanimeURL.isEmpty {
            KeychainHelper.save(initialSeanimeURL, for: Self.seanimeProfileKey(for: loadedProfile))
        }
        self.seanimeAuthToken = KeychainHelper.read(for: "cfg_seanime_token") ?? ""
        self.seanimeDefaultProvider = UserDefaults.standard.string(forKey: "koma_seanime_provider") ?? ""
        self.seanimePreferDub = UserDefaults.standard.bool(forKey: "koma_seanime_prefer_dub")
        let savedPlayer = UserDefaults.standard.string(forKey: "koma_default_anime_player") ?? AnimePlayerPreference.koma.rawValue
        self.defaultAnimePlayer = AnimePlayerPreference(rawValue: savedPlayer) ?? .koma

        let savedAIProv = UserDefaults.standard.string(forKey: "koma_ai_provider") ?? KomaAIProvider.gemini.rawValue
        self.aiProvider = KomaAIProvider(rawValue: savedAIProv) ?? .gemini
        self.geminiApiKey = (KeychainHelper.read(for: "cfg_gemini_api_key") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let rawSavedModel = UserDefaults.standard.string(forKey: "koma_gemini_model")
        let didMigrate35 = UserDefaults.standard.bool(forKey: "koma_gemini_model_default_35")
        if !didMigrate35 {
            UserDefaults.standard.set(true, forKey: "koma_gemini_model_default_35")
            if rawSavedModel == nil || rawSavedModel == "gemini-3.8-flash" || rawSavedModel?.isEmpty == true {
                self.geminiModel = KomaAIConfig.defaultGeminiModel
                UserDefaults.standard.set(KomaAIConfig.defaultGeminiModel, forKey: "koma_gemini_model")
            } else {
                self.geminiModel = rawSavedModel ?? KomaAIConfig.defaultGeminiModel
            }
        } else {
            self.geminiModel = rawSavedModel ?? KomaAIConfig.defaultGeminiModel
        }

        let savedThink = UserDefaults.standard.string(forKey: "koma_gemini_thinking_level") ?? KomaAIThinkingLevel.minimal.rawValue
        self.geminiThinkingLevel = KomaAIThinkingLevel(rawValue: savedThink) ?? .minimal
        self.openAIBaseURL = UserDefaults.standard.string(forKey: "koma_openai_base_url") ?? ""
        self.openAIAPIKey = KeychainHelper.read(for: "cfg_openai_api_key") ?? ""
        self.openAIModel = UserDefaults.standard.string(forKey: "koma_openai_model") ?? ""
        self.githubSyncToken = (KeychainHelper.read(for: "cfg_github_sync_token") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.githubSyncGistId = (KeychainHelper.read(for: "cfg_github_sync_gist_id") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let savedSyncTs = UserDefaults.standard.double(forKey: "koma_last_cloud_sync_at")
        self.lastCloudSyncAt = savedSyncTs > 0 ? Date(timeIntervalSince1970: savedSyncTs) : nil
        if UserDefaults.standard.object(forKey: "koma_ai_spoiler_shield") == nil {
            self.aiSpoilerShieldDefault = true
        } else {
            self.aiSpoilerShieldDefault = UserDefaults.standard.bool(forKey: "koma_ai_spoiler_shield")
        }

        // Instant Launch: hydrate library from disk cache before network sync completes
        self.library = OfflineLibraryCache.load()
        self.savedForLaterRecords = Self.loadSavedForLater()
        if let persistedAI = Self.loadPersistedAIDailyPicks() {
            self.aiDailyWindowKey = persistedAI.windowKey
            self.aiPickedForYou = persistedAI.pickedForYou
            self.aiWorthARewatch = persistedAI.worthARewatch
        }

        notifications.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        offlineChapters.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        watchHistory.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        directRepos.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        sourceMappings.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        networkMonitor.onReconnect = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.flushPendingOfflineSyncs()
                await self.flushPendingOfflineAnimeScrobbles()
                await self.autoPullCloudSyncIfNeeded()
            }
        }
    }

    var isEffectivelyOffline: Bool {
        networkMonitor.isOffline
    }

    var canUseSeanime: Bool {
        sourceMode.allowsLocalServers && seanimeConfig.isConfigured && !isEffectivelyOffline
    }

    var canUseSuwayomi: Bool {
        sourceMode.allowsLocalServers && suwayomiConfig.isConfigured && !isEffectivelyOffline
    }

    var canUseDirectRepos: Bool {
        sourceMode.allowsDirectRepos && !isEffectivelyOffline
    }

    var offlineDownloadedAnimeItems: [MediaItem] {
        let grouped = episodeCache.groupedAllCachedEpisodes(showNSFW: showNSFWContent)
        let byAlId = Dictionary(
            library.compactMap { item -> (Int, MediaItem)? in
                guard let id = item.anilistId else { return nil }
                return (id, item)
            },
            uniquingKeysWith: { first, _ in first }
        )
        return grouped.map { entry in
            if let existing = byAlId[entry.anilistId] {
                return existing
            }
            return MediaItem(
                id: "anilist-\(entry.anilistId)",
                source: .anilist,
                category: .anime,
                anilistId: entry.anilistId,
                traktId: nil,
                tmdbId: nil,
                title: entry.animeTitle,
                subtitle: "\(entry.episodes.count) ep offline",
                synopsis: "Downloaded for offline playback.",
                coverURL: entry.coverURL,
                bannerURL: entry.bannerURL,
                accentHex: nil,
                status: .current,
                progress: 0,
                totalCount: nil,
                currentSeason: nil,
                currentEpisodeInSeason: nil,
                score: 0,
                averageScore: nil,
                year: nil,
                format: "TV",
                countryOfOrigin: "JP",
                genres: [],
                updatedAt: entry.episodes.map(\.lastAccessedAt).max() ?? Date(),
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: []
            )
        }
    }

    var offlineDownloadedMangaItems: [MediaItem] {
        let grouped = Dictionary(grouping: offlineChapters.downloadedChapters, by: \.mediaItemId)
        let byId = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        return grouped.compactMap { mediaId, chapters in
            if let existing = byId[mediaId] {
                return isAllowedByNSFW(existing) ? existing : nil
            }
            guard let head = chapters.first else { return nil }
            return MediaItem(
                id: mediaId,
                source: .anilist,
                category: .manga,
                anilistId: head.anilistId,
                traktId: nil,
                tmdbId: nil,
                title: head.mangaTitle,
                subtitle: "\(chapters.count) ch offline",
                synopsis: "Downloaded for offline reading.",
                coverURL: head.coverURL,
                bannerURL: nil,
                accentHex: nil,
                status: .current,
                progress: 0,
                totalCount: nil,
                currentSeason: nil,
                currentEpisodeInSeason: nil,
                score: 0,
                averageScore: nil,
                year: nil,
                format: "MANGA",
                countryOfOrigin: nil,
                genres: [],
                updatedAt: chapters.map(\.downloadedAt).max() ?? Date(),
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: []
            )
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    func bootstrap() async {
        await refreshAll()
        await autoPullCloudSyncIfNeeded()
        await loadDubCatalogIfNeeded()
    }

    func homePrewarmImageURLs() -> [String] {
        var seen = Set<String>()
        var urls: [String] = []
        func appendURL(_ raw: String?) {
            guard let raw, !raw.isEmpty, seen.insert(raw).inserted else { return }
            urls.append(raw)
        }
        appendURL(quickTrackItem?.coverURL)
        for item in filteredItems(status: .current).prefix(6) {
            appendURL(item.bannerURL ?? item.coverURL)
        }
        for item in filteredItems(status: .planning).prefix(6) {
            appendURL(item.coverURL)
        }
        for item in filteredItems(status: .completed).prefix(4) {
            appendURL(item.coverURL)
        }
        return Array(urls.prefix(14))
    }

    func loadDubCatalogIfNeeded() async {
        let snap = await DubCatalogService.shared.snapshot()
        dubbedMalIDs = snap.dubbed
        incompleteDubMalIDs = snap.incomplete
    }

    func dubAvailability(for item: MediaItem) -> DubAvailability {
        guard item.category == .anime else { return .unknown }
        if let malId = item.malId {
            if dubbedMalIDs.contains(malId) { return .dubbed }
            if incompleteDubMalIDs.contains(malId) { return .incompleteDub }
        }
        if item.hasEnglishDubSignal == true {
            return .dubbed
        }
        if item.malId != nil && (!dubbedMalIDs.isEmpty || !incompleteDubMalIDs.isEmpty) {
            return .subOnly
        }
        return .unknown
    }

    func hasEnglishDub(_ item: MediaItem) -> Bool {
        dubAvailability(for: item).hasEnglishDub
    }

    // MARK: - Filtered & Sorted Views
    func isAllowedByNSFW(_ item: MediaItem) -> Bool {
        showNSFWContent || !item.isNSFW
    }

    func filteredItems(status: TrackStatus? = nil, categoryOverride: MediaCategory? = nil) -> [MediaItem] {
        let activeCat = categoryOverride ?? selectedCategory
        let filtered = library.filter { item in
            if !isAllowedByNSFW(item) { return false }
            if let status = status, item.status != status { return false }
            if activeCat != .all && item.category != activeCat { return false }
            if activeCat == .manga && selectedMangaSubFilter != .all {
                return item.mangaSubType == selectedMangaSubFilter
            }
            return true
        }
        return sortItems(filtered)
    }

    var displayedAnnotatedSearchResults: [AnnotatedSearchResult] {
        annotatedSearchResults.filter { entry in
            let item = entry.item
            if !isAllowedByNSFW(item) { return false }
            if selectedCategory != .all && item.category != selectedCategory {
                return false
            }
            if selectedCategory == .manga && selectedMangaSubFilter != .all {
                return item.mangaSubType == selectedMangaSubFilter
            }
            return true
        }
    }

    var displayedSearchResults: [MediaItem] {
        displayedAnnotatedSearchResults.map(\.item)
    }

    var displayedTrendingManga: [MediaItem] {
        let safe = trendingManga.filter { isAllowedByNSFW($0) }
        if selectedCategory == .manga && selectedMangaSubFilter != .all {
            return safe.filter { $0.mangaSubType == selectedMangaSubFilter }
        }
        return safe
    }

    var displayedSeasonalAnime: [MediaItem] {
        seasonalAnime.filter { isAllowedByNSFW($0) }
    }

    var displayedTrendingTVMovies: [MediaItem] {
        let safe = trendingTVMovies.filter { isAllowedByNSFW($0) }
        switch selectedCategory {
        case .tv: return safe.filter { $0.category == .tv }
        case .movie: return safe.filter { $0.category == .movie }
        default: return safe
        }
    }

    var displayedAnimeRecommendations: [RecommendedMediaItem] {
        animeRecommendations.filter { isAllowedByNSFW($0.item) }
    }

    var displayedMangaRecommendations: [RecommendedMediaItem] {
        mangaRecommendations.filter { isAllowedByNSFW($0.item) }
    }

    var activeItems: [MediaItem] {
        filteredItems(status: .current)
    }

    var mergedContinueWatchingAnime: [MergedContinueWatchingItem] {
        let libraryAnimeById: [Int: MediaItem] = Dictionary(
            library.compactMap { item -> (Int, MediaItem)? in
                guard item.category == .anime, let alId = item.anilistId else { return nil }
                return (alId, item)
            },
            uniquingKeysWith: { first, _ in first }
        )

        var seenAniListIds = Set<Int>()
        var merged: [MergedContinueWatchingItem] = []

        // 1. Locally watched anime first (sorted by lastWatchedAt descending)
        for rec in watchHistory.sortedRecords {
            let libMatch = libraryAnimeById[rec.anilistId]
            if let libMatch, !isAllowedByNSFW(libMatch) { continue }
            if rec.isFullyFinishedSeries && libMatch?.status == .completed {
                continue
            }
            guard seenAniListIds.insert(rec.anilistId).inserted else { continue }
            let resolvedItem = libMatch ?? rec.toFallbackMediaItem()
            merged.append(
                MergedContinueWatchingItem(
                    anilistId: rec.anilistId,
                    item: resolvedItem,
                    localRecord: rec
                )
            )
        }

        // 2. Remaining AniList CURRENT anime
        for item in filteredItems(status: .current, categoryOverride: .anime) {
            guard let alId = item.anilistId, seenAniListIds.insert(alId).inserted else { continue }
            merged.append(
                MergedContinueWatchingItem(
                    anilistId: alId,
                    item: item,
                    localRecord: nil
                )
            )
        }

        return merged
    }

    var quickTrackItem: MediaItem? {
        activeItems.first ?? library.filter { $0.status == .current && isAllowedByNSFW($0) }.sorted(by: { $0.updatedAt > $1.updatedAt }).first
    }

    var filteredSchedule: [ScheduleItem] {
        let isSignedIn = auth.aniListToken != nil || auth.traktToken != nil
        let useLibraryOnly = scheduleOnlyMyLibrary && isSignedIn

        let base: [ScheduleItem]
        if useLibraryOnly {
            base = schedule
        } else {
            let tvOnly = schedule.filter { $0.category == .tv }
            base = (tvOnly + globalAnimeSchedule).sorted { $0.airingAt < $1.airingAt }
        }

        return base.filter { entry in
            if !showNSFWContent && entry.isAdult == true { return false }
            switch selectedCategory {
            case .all:
                return true
            case .anime:
                return entry.category == .anime
            case .tv:
                return entry.category == .tv
            case .manga, .movie:
                return false
            }
        }
    }

    var filteredMangaDrops: [MangaDropItem] {
        let hasPersonalManga = auth.aniListToken != nil || notifications.notifiedRecords.contains { $0.category == .manga }
        let source = ((scheduleOnlyMyLibrary && hasPersonalManga) ? mangaDrops : globalMangaDrops)
            .filter { showNSFWContent || $0.isAdult != true }
        if selectedMangaSubFilter == .all {
            return source
        }
        return source.filter { $0.mangaSubType == selectedMangaSubFilter }
    }

    func pickRandomPlanned(excludingId: String?) -> MediaItem? {
        var pool = filteredItems(status: .planning)
        if pool.isEmpty {
            pool = library.filter { $0.status == .planning }
        }
        if pool.count > 1, let excludingId {
            pool.removeAll { $0.id == excludingId }
        }
        return pool.randomElement()
    }

    private func sortItems(_ list: [MediaItem]) -> [MediaItem] {
        switch selectedSort {
        case .updated:
            return list.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .score:
            return list.sorted {
                let s0 = $0.score > 0 ? $0.score : ($0.averageScore ?? 0)
                let s1 = $1.score > 0 ? $1.score : ($1.averageScore ?? 0)
                if s0 != s1 { return s0 > s1 }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .releaseDate:
            return list.sorted {
                let y0 = $0.year ?? 0
                let y1 = $1.year ?? 0
                if y0 != y1 { return y0 > y1 }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .title:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .progress:
            return list.sorted {
                if $0.progressFraction != $1.progressFraction { return $0.progressFraction > $1.progressFraction }
                if $0.progress != $1.progress { return $0.progress > $1.progress }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
    }

    // MARK: - Discover Feed Loader
    func loadDiscoverIfNeeded(force: Bool = false) async {
        guard !isEffectivelyOffline else { return }
        if !force && !seasonalAnime.isEmpty && !trendingManga.isEmpty {
            return
        }
        isLoadingDiscover = true
        defer { isLoadingDiscover = false }

        async let fetchedSeasonal = try? aniList.fetchSeasonalAnime(includeAdult: showNSFWContent)
        async let fetchedManga = try? aniList.fetchTrendingManga(includeAdult: showNSFWContent)
        async let fetchedTMDB = discoverService.fetchTrendingTMDB(tmdbKey: tmdbApiKey, includeAdult: showNSFWContent)

        let (seasonal, manga, tmdb) = await (fetchedSeasonal, fetchedManga, fetchedTMDB)

        if let seasonal, !seasonal.isEmpty {
            seasonalAnime = mergeWithLibrary(seasonal)
        }
        if let manga, !manga.isEmpty {
            trendingManga = mergeWithLibrary(manga)
        }
        if !tmdb.isEmpty {
            trendingTVMovies = mergeWithLibrary(tmdb)
        }
    }

    private func mergeWithLibrary(_ items: [MediaItem]) -> [MediaItem] {
        let byId = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        let byTmdb = Dictionary(
            library.compactMap { item -> (String, MediaItem)? in
                guard let tmdbId = item.tmdbId else { return nil }
                return ("\(item.category.rawValue)-\(tmdbId)", item)
            },
            uniquingKeysWith: { first, _ in first }
        )
        return items.map { item in
            if let direct = byId[item.id] { return direct }
            if let tmdbId = item.tmdbId, let matched = byTmdb["\(item.category.rawValue)-\(tmdbId)"] {
                return matched
            }
            return item
        }
    }

    // MARK: - Notifications Actions
    func isNotifying(_ item: MediaItem) -> Bool {
        notifications.isNotifying(id: item.id) || notifications.isNotifying(anilistId: item.anilistId)
    }

    func isNotifying(anilistId: Int?) -> Bool {
        notifications.isNotifying(anilistId: anilistId)
    }

    func toggleNotifications(for item: MediaItem) async {
        let record = NotifiedTitleRecord(
            id: item.id,
            title: item.title,
            category: item.category,
            anilistId: item.anilistId,
            coverURL: item.coverURL,
            accentHex: item.accentHex
        )
        await toggleNotificationRecord(record)
    }

    func toggleNotificationRecord(_ record: NotifiedTitleRecord) async {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let wasOff = !notifications.isNotifying(id: record.id)
        if wasOff {
            let granted = await notifications.requestPermission()
            if !granted {
                showToast("Enable notifications in iOS Settings first")
                return
            }
        }

        let isNowOn = notifications.toggle(record: record)
        if isNowOn {
            showToast("Alerts ON for \(record.title)")
            if record.category == .anime, let alId = record.anilistId {
                if let fetched = try? await aniList.fetchAiringSchedule(daysAhead: 14, mediaIds: [alId]),
                   !fetched.isEmpty {
                    let existingIds = Set(schedule.map { $0.id })
                    let newOnes = fetched.filter { !existingIds.contains($0.id) }
                    schedule = (schedule + newOnes).sorted { $0.airingAt < $1.airingAt }
                }
            }
        } else {
            showToast("Alerts OFF for \(record.title)")
        }
        syncNotifications()
    }

    func syncNotifications() {
        let safeLibrary = library.filter { isAllowedByNSFW($0) }
        let safeSchedule = schedule.filter { showNSFWContent || $0.isAdult != true }
        let safeGlobalSchedule = globalAnimeSchedule.filter { showNSFWContent || $0.isAdult != true }
        let safeDrops = mangaDrops.filter { showNSFWContent || $0.isAdult != true }

        let nextAnime = safeLibrary
            .filter { $0.category == .anime && $0.status == .current }
            .sorted { $0.updatedAt > $1.updatedAt }
            .first
        notifications.syncDailyAnimeReminder(nextAnime: nextAnime)
        notifications.syncAnimeEpisodeNotifications(
            library: safeLibrary,
            schedule: safeSchedule,
            globalSchedule: safeGlobalSchedule
        )
        notifications.notifyNewMangaDrops(safeDrops)
    }

    // MARK: - Syncing
    func refreshAll() async {
        guard !isEffectivelyOffline else { return }
        isLoading = true
        defer { isLoading = false }

        var newAniListItems: [MediaItem]?
        var newTraktItems: [MediaItem]?
        var newLibraryAnimeSchedule: [ScheduleItem]?
        var newTraktSchedule: [ScheduleItem]?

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
                newAniListItems = alItems

                let trackedAnime = alItems.filter { item in
                    item.category == .anime && (item.status == .current || item.status == .planning || item.status == .paused)
                }
                let combinedIdSet = Set(trackedAnime.compactMap { $0.anilistId } + notifications.subscribedAnimeIds)
                let trackedIds = Array(combinedIdSet)
                var combinedAnimeAirings: [ScheduleItem] = []

                if !trackedIds.isEmpty,
                   let fetchedAirings = try? await aniList.fetchAiringSchedule(daysAhead: 14, mediaIds: Array(trackedIds.prefix(150)), includeAdult: showNSFWContent) {
                    combinedAnimeAirings.append(contentsOf: fetchedAirings)
                }

                let now = Date()
                for item in trackedAnime {
                    if let nextDate = item.nextAiringAt, let nextEp = item.nextAiringEpisode, nextDate > now {
                        combinedAnimeAirings.append(
                            ScheduleItem(
                                id: "al-lib-\(item.anilistId ?? 0)-ep-\(nextEp)",
                                anilistId: item.anilistId,
                                tmdbId: nil,
                                traktId: nil,
                                title: item.title,
                                episodeLabel: "Ep \(nextEp)",
                                airingAt: nextDate,
                                category: .anime,
                                coverURL: item.coverURL,
                                accentHex: item.accentHex
                            )
                        )
                    }
                }

                var seenKeys = Set<String>()
                var deduped: [ScheduleItem] = []
                for entry in combinedAnimeAirings.sorted(by: { $0.airingAt < $1.airingAt }) {
                    let key = "\(entry.anilistId ?? 0)-\(entry.episodeLabel)"
                    if seenKeys.insert(key).inserted {
                        deduped.append(entry)
                    }
                }
                newLibraryAnimeSchedule = deduped
            } catch {
                if !isCancelledError(error) {
                    showToast("Couldn't sync AniList: \(error.localizedDescription)")
                }
            }
        } else {
            newAniListItems = []
            let subIds = notifications.subscribedAnimeIds
            if !subIds.isEmpty,
               let fetched = try? await aniList.fetchAiringSchedule(daysAhead: 14, mediaIds: subIds, includeAdult: showNSFWContent) {
                newLibraryAnimeSchedule = fetched
            } else {
                newLibraryAnimeSchedule = []
            }
        }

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
                newTraktItems = traktItems

                if let tvSchedule = try? await traktTMDB.fetchTraktSchedule(
                    traktClientId: traktClientId,
                    traktToken: traktToken,
                    tmdbKey: tmdbApiKey
                ) {
                    newTraktSchedule = tvSchedule
                }
            } catch {
                if !isCancelledError(error) {
                    showToast("Couldn't sync Trakt: \(error.localizedDescription)")
                }
            }
        } else {
            newTraktItems = []
            newTraktSchedule = []
        }

        if let globalSchedule = try? await aniList.fetchAiringSchedule(daysAhead: 7, mediaIds: nil, includeAdult: showNSFWContent) {
            globalAnimeSchedule = globalSchedule.sorted { $0.airingAt < $1.airingAt }
        }

        let finalAniList = newAniListItems ?? library.filter { $0.source == .anilist }
        let finalTrakt = newTraktItems ?? library.filter { $0.source == .trakt }
        library = finalAniList + finalTrakt
        OfflineLibraryCache.save(library)

        let finalAnimeSched = newLibraryAnimeSchedule ?? schedule.filter { $0.category == .anime }
        let finalTVSched = newTraktSchedule ?? schedule.filter { $0.category == .tv }
        schedule = (finalAnimeSched + finalTVSched).sorted { $0.airingAt < $1.airingAt }

        await refreshMangaDrops()
        await flushPendingOfflineSyncs()
        await loadRecommendationsIfNeeded(force: true)
        syncNotifications()
        Task { await loadTwiceDailyAIPicksIfNeeded() }
    }

    func refreshMangaDrops() async {
        isLoadingDrops = true
        defer { isLoadingDrops = false }

        let alMap = Dictionary(
            library.compactMap { item -> (Int, MediaItem)? in
                guard let id = item.anilistId else { return nil }
                return (id, item)
            },
            uniquingKeysWith: { first, _ in first }
        )

        async let libDrops = mangaDropsService.fetchLibraryDrops(
            items: library,
            extraNotified: notifications.notifiedRecords,
            includeAdult: showNSFWContent
        )
        async let globDrops = mangaDropsService.fetchGlobalDrops(libraryByAniListId: alMap, includeAdult: showNSFWContent)

        let (fetchedLib, fetchedGlobal) = await (libDrops, globDrops)
        if !fetchedLib.isEmpty || library.filter({ $0.category == .manga }).isEmpty {
            mangaDrops = fetchedLib
        }
        if !fetchedGlobal.isEmpty {
            globalMangaDrops = fetchedGlobal
        }
    }

    private func isCancelledError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return (error as NSError).code == NSURLErrorCancelled
    }

    // MARK: - Quick +1 Action with Undo & Streak
    func quickIncrement(_ item: MediaItem) async {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        StreakManager.shared.recordActivity()

        switch item.source {
        case .anilist:
            guard let token = auth.aniListToken, let mediaId = item.anilistId else {
                showToast("Connect AniList in Settings to track.")
                return
            }
            let nextProgress = item.progress + 1
            let isDone = item.totalCount != nil && nextProgress >= item.totalCount!
            let nextStatus: TrackStatus = isDone ? .completed : (item.status ?? .current)

            let snapshot = UndoSnapshot(
                itemId: item.id,
                source: .anilist,
                anilistId: mediaId,
                title: item.title,
                previousStatus: item.status,
                previousProgress: item.progress,
                previousScore: item.score,
                previousSeason: nil,
                previousEpisodeInSeason: nil,
                summaryText: "\(item.title) → \(item.unitLabel) \(nextProgress)"
            )

            applyLocalUpdate(id: item.id, status: nextStatus, progress: nextProgress, score: item.score)

            do {
                try await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: nextStatus,
                    progress: nextProgress,
                    score: item.score
                )
                presentUndoBanner(snapshot)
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
                    let snapshot = UndoSnapshot(
                        itemId: item.id,
                        source: .trakt,
                        anilistId: nil,
                        title: item.title,
                        previousStatus: item.status,
                        previousProgress: item.progress,
                        previousScore: item.score,
                        previousSeason: item.currentSeason,
                        previousEpisodeInSeason: item.currentEpisodeInSeason,
                        summaryText: "\(item.title) → S\(result.season) · E\(result.episode)"
                    )
                    applyLocalUpdate(
                        id: item.id,
                        status: .current,
                        progress: nextTotal,
                        score: item.score,
                        season: result.season,
                        epInSeason: result.episode
                    )
                    presentUndoBanner(snapshot)
                }
            } catch {
                showToast("Failed to update Trakt")
            }
        }
    }

    func undoLastIncrement() async {
        guard let snapshot = undoSnapshot else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        undoSnapshot = nil

        let restoredStatus = snapshot.previousStatus ?? .current
        applyLocalUpdate(
            id: snapshot.itemId,
            status: restoredStatus,
            progress: snapshot.previousProgress,
            score: snapshot.previousScore,
            season: snapshot.previousSeason,
            epInSeason: snapshot.previousEpisodeInSeason
        )

        if snapshot.source == .anilist, let token = auth.aniListToken, let mediaId = snapshot.anilistId {
            do {
                try await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: restoredStatus,
                    progress: snapshot.previousProgress,
                    score: snapshot.previousScore
                )
                showToast("Undid update for \(snapshot.title)")
            } catch {
                showToast("Couldn't sync undo to AniList")
            }
        } else {
            showToast("Reverted locally (adjust Trakt history if needed)")
        }
    }

    func dismissUndoBanner() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        withAnimation(.easeOut(duration: 0.2)) {
            undoSnapshot = nil
        }
    }

    private func presentUndoBanner(_ snapshot: UndoSnapshot) {
        undoDismissTask?.cancel()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
            undoSnapshot = snapshot
        }
        let targetId = snapshot.id
        undoDismissTask = Task {
            try? await Task.sleep(nanoseconds: 3_800_000_000)
            guard !Task.isCancelled else { return }
            if undoSnapshot?.id == targetId {
                withAnimation(.easeOut(duration: 0.22)) {
                    undoSnapshot = nil
                }
            }
        }
    }

    // MARK: - Local Ratings & Full Detail Update
    private static let localRatingsKey = "koma_local_ratings"
    private static let localRatingsV2Key = "koma_local_ratings_v2"

    func timestampedRatingsMap() -> [String: TimestampedLocalRating] {
        if let data = UserDefaults.standard.data(forKey: Self.localRatingsV2Key),
           let decoded = try? JSONDecoder().decode([String: TimestampedLocalRating].self, from: data) {
            return decoded
        }
        // Migrate legacy [String: Int] ratings if present
        let legacy = (UserDefaults.standard.dictionary(forKey: Self.localRatingsKey) as? [String: Int]) ?? [:]
        var migrated: [String: TimestampedLocalRating] = [:]
        let now = Date()
        for (k, v) in legacy where v > 0 {
            migrated[k] = TimestampedLocalRating(score100: v, note: nil, updatedAt: now)
        }
        if !migrated.isEmpty {
            saveTimestampedRatingsMap(migrated)
        }
        return migrated
    }

    private func saveTimestampedRatingsMap(_ map: [String: TimestampedLocalRating]) {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: Self.localRatingsV2Key)
        }
        let legacy = map.mapValues { $0.score100 }
        UserDefaults.standard.set(legacy, forKey: Self.localRatingsKey)
    }

    func allLocalRatings() -> [String: Int] {
        timestampedRatingsMap().mapValues { $0.score100 }
    }

    func localRating(for itemId: String) -> Int? {
        timestampedRatingsMap()[itemId]?.score100
    }

    private func saveLocalRating(_ score100: Int, for itemId: String) {
        var map = timestampedRatingsMap()
        if score100 > 0 {
            let existingNote = map[itemId]?.note
            map[itemId] = TimestampedLocalRating(
                score100: min(max(score100, 0), 100),
                note: existingNote,
                updatedAt: Date()
            )
        } else {
            map[itemId] = TimestampedLocalRating(score100: 0, note: nil, updatedAt: Date())
        }
        saveTimestampedRatingsMap(map)
    }

    func saveRating(for item: MediaItem, score100: Int, statusOverride: TrackStatus? = nil) async {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let clamped = min(max(score100, 0), 100)
        let targetStatus = statusOverride ?? item.status ?? .current
        saveLocalRating(clamped, for: item.id)
        upsertLocalItem(item, status: targetStatus, progress: item.progress, score: clamped)
        scheduleCloudSyncPush()

        let ratingLabel = clamped > 0 ? String(format: "Rated %.1f / 10", Double(clamped) / 10.0) : "Rating cleared"

        switch item.source {
        case .anilist:
            guard let token = auth.aniListToken, let mediaId = item.anilistId else {
                showToast("\(ratingLabel) (saved locally)")
                return
            }
            do {
                try await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: targetStatus,
                    progress: item.progress,
                    score: clamped
                )
                showToast("\(ratingLabel) · AniList")
            } catch {
                showToast("\(ratingLabel) locally (AniList offline)")
            }

        case .trakt:
            guard let token = auth.traktToken, !traktClientId.isEmpty else {
                showToast("\(ratingLabel) (saved locally)")
                return
            }
            do {
                if clamped > 0 {
                    try await traktTMDB.rateItem(traktClientId: traktClientId, traktToken: token, item: item, score100: clamped)
                }
                showToast("\(ratingLabel) · Trakt")
            } catch {
                showToast("\(ratingLabel) locally (Trakt offline)")
            }
        }
    }

    func saveItemUpdate(_ item: MediaItem, status: TrackStatus, progress: Int, score: Int) async {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        StreakManager.shared.recordActivity()
        let clampedScore = min(max(score, 0), 100)
        saveLocalRating(clampedScore, for: item.id)
        upsertLocalItem(item, status: status, progress: progress, score: clampedScore)
        scheduleCloudSyncPush()

        switch item.source {
        case .anilist:
            guard let token = auth.aniListToken, let mediaId = item.anilistId else {
                showToast("Saved locally")
                return
            }
            do {
                try await aniList.updateEntry(token: token, mediaId: mediaId, status: status, progress: progress, score: clampedScore)
                showToast("Saved to AniList")
            } catch {
                showToast("Saved locally (AniList sync failed)")
            }

        case .trakt:
            guard let token = auth.traktToken, !traktClientId.isEmpty else {
                showToast("Saved locally")
                return
            }
            do {
                if status == .planning {
                    try await traktTMDB.addToWatchlist(traktClientId: traktClientId, traktToken: token, item: item)
                } else if item.category == .movie && status == .completed {
                    try await traktTMDB.markMovieWatched(traktClientId: traktClientId, traktToken: token, item: item)
                }
                if clampedScore > 0 {
                    try await traktTMDB.rateItem(traktClientId: traktClientId, traktToken: token, item: item, score100: clampedScore)
                }
                showToast("Saved to Trakt")
            } catch {
                showToast("Saved locally (Trakt sync failed)")
            }
        }
    }

    // MARK: - Unified Search & AniList Filters
    func loadAniListTaxonomyIfNeeded() async {
        let result = await aniList.fetchGenresAndTags()
        if !result.genres.isEmpty {
            availableGenres = result.genres
        }
        if !result.tags.isEmpty {
            availableTags = result.tags
        }
    }

    func loadFilteredHubBrowse(category: MediaCategory, filter: AniListSearchFilter) async {
        guard filter.isActive else {
            if category == .anime {
                filteredBrowseAnime = []
            } else {
                filteredBrowseManga = []
            }
            return
        }

        isLoadingFilteredBrowse = true
        defer { isLoadingFilteredBrowse = false }

        if let alResults = try? await aniList.search(query: "", category: category, filter: filter, includeAdult: showNSFWContent) {
            let merged = mergeWithLibrary(alResults).filter { isAllowedByNSFW($0) }
            if category == .anime {
                filteredBrowseAnime = merged
            } else {
                filteredBrowseManga = merged
            }
        }
    }

    func addRecentSearch(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        recentSearches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > 10 {
            recentSearches = Array(recentSearches.prefix(10))
        }
        UserDefaults.standard.set(recentSearches, forKey: "koma_recent_searches_v1")
    }

    func removeRecentSearch(_ term: String) {
        recentSearches.removeAll { $0 == term }
        UserDefaults.standard.set(recentSearches, forKey: "koma_recent_searches_v1")
    }

    func clearRecentSearches() {
        recentSearches.removeAll()
        UserDefaults.standard.removeObject(forKey: "koma_recent_searches_v1")
    }

    func instantLocalSearch(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if !aniListFilter.isActive {
                searchResults = []
                annotatedSearchResults = []
            }
            return
        }
        let localPool = (library + seasonalAnime + trendingManga + trendingTVMovies)
            .filter { isAllowedByNSFW($0) }
        let localHits = SmartSearchEngine.searchLocal(query: trimmed, items: localPool)
        annotatedSearchResults = localHits
        searchResults = localHits.map(\.item)
    }

    func search(query: String, recordHistory: Bool = false) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || aniListFilter.isActive else {
            searchResults = []
            annotatedSearchResults = []
            return
        }
        if recordHistory && !trimmed.isEmpty {
            addRecentSearch(trimmed)
        }
        isSearching = true
        defer { isSearching = false }

        let keywords = SmartSearchEngine.extractKeywords(trimmed)
        var combined: [MediaItem] = []

        // Seed with instant local library matches
        let localPool = (library + seasonalAnime + trendingManga + trendingTVMovies)
            .filter { isAllowedByNSFW($0) }
        let localHits = SmartSearchEngine.searchLocal(query: trimmed, items: localPool)
        combined.append(contentsOf: localHits.map(\.item))

        // Stage 1: Direct Title + Synonym search
        if selectedCategory == .all || selectedCategory == .anime || selectedCategory == .manga {
            if let alResults = try? await aniList.search(
                query: trimmed,
                category: selectedCategory,
                filter: aniListFilter,
                includeAdult: showNSFWContent
            ) {
                combined.append(contentsOf: alResults)
            }
        }

        if !trimmed.isEmpty && (selectedCategory == .all || selectedCategory == .tv || selectedCategory == .movie) {
            if !tmdbApiKey.isEmpty {
                if let tmdbResults = try? await traktTMDB.searchTMDB(
                    query: trimmed,
                    category: selectedCategory,
                    tmdbKey: tmdbApiKey,
                    includeAdult: showNSFWContent
                ) {
                    combined.append(contentsOf: tmdbResults)
                }
            }
        }

        let stage1Merged = mergeWithLibrary(combined).filter { isAllowedByNSFW($0) }
        var ranked = SmartSearchEngine.rankCandidates(stage1Merged, rawQuery: trimmed, keywords: keywords)
        let bestScore = ranked.first?.score ?? 0

        // Stage 2: Description & Tag Fallback for multi-word plot queries or weak/empty title hits
        if !trimmed.isEmpty && (keywords.count >= 2 || ranked.count < 3 || bestScore < 55) {
            var fallbackItems: [MediaItem] = []

            if selectedCategory == .all || selectedCategory == .anime || selectedCategory == .manga {
                await loadAniListTaxonomyIfNeeded()
                let taxMatch = SmartSearchEngine.matchTaxonomy(
                    keywords: keywords,
                    genres: availableGenres,
                    tags: availableTags,
                    includeAdult: showNSFWContent
                )
                if !taxMatch.genres.isEmpty || !taxMatch.tags.isEmpty {
                    if let tagResults = try? await aniList.searchByTagsOrGenres(
                        genres: taxMatch.genres,
                        tags: taxMatch.tags,
                        category: selectedCategory,
                        includeAdult: showNSFWContent
                    ) {
                        fallbackItems.append(contentsOf: tagResults)
                    }
                }
            }

            if (selectedCategory == .all || selectedCategory == .tv || selectedCategory == .movie) && !tmdbApiKey.isEmpty {
                let tmdbKeywordHits = await traktTMDB.searchTMDBByKeywords(
                    keywords: keywords,
                    category: selectedCategory,
                    tmdbKey: tmdbApiKey,
                    includeAdult: showNSFWContent
                )
                fallbackItems.append(contentsOf: tmdbKeywordHits)
            }

            if !fallbackItems.isEmpty {
                let allMerged = mergeWithLibrary(stage1Merged + fallbackItems).filter { isAllowedByNSFW($0) }
                ranked = SmartSearchEngine.rankCandidates(allMerged, rawQuery: trimmed, keywords: keywords)
            }
        }

        annotatedSearchResults = ranked
        searchResults = ranked.map(\.item)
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
            await KomaCloudVaultService.shared.autoHydrateAfterAniListLogin(store: self)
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
            OfflineLibraryCache.save(library)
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
        OfflineLibraryCache.save(library)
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

    // MARK: - Server Profiles & Language Preferences
    private static func seanimeProfileKey(for profile: ServerProfileKind) -> String {
        profile == .homeWiFi ? "cfg_profile_home_seanime" : "cfg_profile_remote_seanime"
    }

    private static func suwayomiProfileKey(for profile: ServerProfileKind) -> String {
        profile == .homeWiFi ? "cfg_profile_home_suwayomi" : "cfg_profile_remote_suwayomi"
    }

    func profileURLSummary(for profile: ServerProfileKind) -> (seanime: String, suwayomi: String) {
        if profile == activeServerProfile {
            return (seanimeServerURL, suwayomiServerURL)
        }
        return (
            KeychainHelper.read(for: Self.seanimeProfileKey(for: profile)) ?? "",
            KeychainHelper.read(for: Self.suwayomiProfileKey(for: profile)) ?? ""
        )
    }

    func switchServerProfile(to profile: ServerProfileKind) {
        guard profile != activeServerProfile else { return }
        KeychainHelper.save(seanimeServerURL, for: Self.seanimeProfileKey(for: activeServerProfile))
        KeychainHelper.save(suwayomiServerURL, for: Self.suwayomiProfileKey(for: activeServerProfile))

        isSwitchingProfile = true
        activeServerProfile = profile
        seanimeServerURL = KeychainHelper.read(for: Self.seanimeProfileKey(for: profile)) ?? ""
        suwayomiServerURL = KeychainHelper.read(for: Self.suwayomiProfileKey(for: profile)) ?? ""
        isSwitchingProfile = false

        seanimeProviders = []
        showToast("Switched to \(profile.rawValue)")
    }

    func toggleSuwayomiLanguage(_ code: String) {
        let lower = code.lowercased()
        if let idx = suwayomiPreferredLanguages.firstIndex(of: lower) {
            guard suwayomiPreferredLanguages.count > 1 else {
                showToast("Keep at least one search language selected.")
                return
            }
            suwayomiPreferredLanguages.remove(at: idx)
        } else {
            suwayomiPreferredLanguages.append(lower)
        }
    }

    // MARK: - Suwayomi & Offline Reader
    private static let suwayomiMapKey = "koma_suwayomi_manga_map"

    func suwayomiMangaId(for mediaItemId: String) -> Int? {
        let map = UserDefaults.standard.dictionary(forKey: Self.suwayomiMapKey) as? [String: Int]
        return map?[mediaItemId]
    }

    func saveSuwayomiMangaId(_ suwayomiId: Int?, for mediaItemId: String) {
        var map = (UserDefaults.standard.dictionary(forKey: Self.suwayomiMapKey) as? [String: Int]) ?? [:]
        if let suwayomiId {
            map[mediaItemId] = suwayomiId
        } else {
            map.removeValue(forKey: mediaItemId)
        }
        UserDefaults.standard.set(map, forKey: Self.suwayomiMapKey)
        objectWillChange.send()
    }

    func testSuwayomiConnection() async throws -> SuwayomiServerInfo {
        try await suwayomi.testConnection(config: suwayomiConfig)
    }

    func searchSuwayomiManga(query: String, alternativeQueries: [String] = []) async throws -> [SuwayomiManga] {
        do {
            let direct = try await suwayomi.searchManga(
                config: suwayomiConfig,
                query: query,
                alternativeQueries: alternativeQueries,
                preferredLanguages: suwayomiPreferredLanguages,
                includeNsfw: showNSFWContent,
                prioritySourceIds: sourceMappings.prioritySuwayomiSourceIds,
                excludedSourceIds: sourceMappings.excludedSuwayomiSourceIds
            )
            unreachableServers.remove("Suwayomi")
            if !direct.isEmpty {
                return direct
            }
            let libraryList = try await suwayomi.fetchLibraryManga(config: suwayomiConfig, includeNsfw: showNSFWContent)
            let lowered = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lowered.isEmpty else { return libraryList }
            return libraryList.filter { $0.title.lowercased().contains(lowered) }
        } catch {
            if !isCancelledError(error) {
                reportServerError(name: "Suwayomi")
            }
            throw error
        }
    }

    func searchSuwayomiSourcesStreaming(
        query: String,
        alternativeQueries: [String] = []
    ) -> AsyncStream<SuwayomiSourceSearchEvent> {
        suwayomi.searchSourcesStreaming(
            config: suwayomiConfig,
            query: query,
            alternativeQueries: alternativeQueries,
            preferredLanguages: suwayomiPreferredLanguages,
            includeNsfw: showNSFWContent,
            prioritySourceIds: sourceMappings.prioritySuwayomiSourceIds,
            excludedSourceIds: sourceMappings.excludedSuwayomiSourceIds
        )
    }

    func searchAllSuwayomiSources(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, canUseSuwayomi else {
            suwayomiSearchResults = []
            return
        }
        isSearchingSuwayomi = true
        defer { isSearchingSuwayomi = false }
        if let results = try? await searchSuwayomiManga(query: trimmed) {
            suwayomiSearchResults = results
        } else {
            suwayomiSearchResults = []
        }
    }

    func mediaItem(from suwayomiManga: SuwayomiManga) -> MediaItem {
        let itemId = "suwayomi-\(suwayomiManga.id)"
        saveSuwayomiMangaId(suwayomiManga.id, for: itemId)
        return MediaItem(
            id: itemId,
            source: .anilist,
            category: .manga,
            anilistId: nil,
            traktId: nil,
            tmdbId: nil,
            title: suwayomiManga.title,
            subtitle: suwayomiManga.sourceName,
            synopsis: suwayomiManga.sourceName.map { "Source: \($0)" } ?? "Discovered via Suwayomi",
            coverURL: suwayomiManga.thumbnailUrl,
            bannerURL: nil,
            accentHex: nil,
            status: nil,
            progress: 0,
            totalCount: suwayomiManga.chaptersCount,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: 0,
            averageScore: nil,
            year: nil,
            format: "MANGA",
            countryOfOrigin: nil,
            genres: [],
            updatedAt: Date(),
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: []
        )
    }

    func downloadChapter(item: MediaItem, suwayomiMangaId: Int, chapter: SuwayomiChapter) async {
        guard suwayomiConfig.isConfigured else {
            showToast("Configure Suwayomi server in Settings first.")
            return
        }
        do {
            _ = try await offlineChapters.downloadChapter(
                item: item,
                suwayomiMangaId: suwayomiMangaId,
                chapter: chapter,
                service: suwayomi,
                config: suwayomiConfig
            )
            showToast("Downloaded Ch \(chapter.formattedChapterNumber)")
        } catch {
            if !isCancelledError(error) {
                showToast("Download failed: \(error.localizedDescription)")
            }
        }
    }

    func completeChapter(item: MediaItem, chapter: SuwayomiChapter, pageCount: Int) async {
        StreakManager.shared.recordActivity()
        offlineChapters.markLocalRead(suwayomiChapterId: chapter.id)

        let completedChapterNum = max(1, Int(floor(chapter.chapterNumber)))
        let existingItem = library.first(where: { $0.id == item.id }) ?? item
        let shouldAdvance = completedChapterNum > existingItem.progress

        var needsAniListSync = false
        var needsSuwayomiSync = false
        var undoSnap: UndoSnapshot?

        if shouldAdvance {
            let isDone = existingItem.totalCount != nil && completedChapterNum >= existingItem.totalCount!
            let nextStatus: TrackStatus = isDone ? .completed : (existingItem.status == .planning || existingItem.status == nil ? .current : (existingItem.status ?? .current))
            undoSnap = UndoSnapshot(
                itemId: existingItem.id,
                source: .anilist,
                anilistId: existingItem.anilistId,
                title: existingItem.title,
                previousStatus: existingItem.status,
                previousProgress: existingItem.progress,
                previousScore: existingItem.score,
                previousSeason: nil,
                previousEpisodeInSeason: nil,
                summaryText: "\(existingItem.title) → Ch \(chapter.formattedChapterNumber)"
            )
            upsertLocalItem(existingItem, status: nextStatus, progress: completedChapterNum, score: existingItem.score)

            if existingItem.source == .anilist,
               let token = auth.aniListToken,
               let mediaId = existingItem.anilistId {
                do {
                    try await aniList.updateEntry(
                        token: token,
                        mediaId: mediaId,
                        status: nextStatus,
                        progress: completedChapterNum,
                        score: existingItem.score
                    )
                } catch {
                    needsAniListSync = true
                }
            }
        }

        if suwayomiConfig.isConfigured {
            do {
                try await suwayomi.markChapterRead(
                    config: suwayomiConfig,
                    chapterId: chapter.id,
                    isRead: true,
                    lastPageRead: max(0, pageCount - 1)
                )
            } catch {
                needsSuwayomiSync = true
            }
        } else {
            needsSuwayomiSync = true
        }

        if needsAniListSync || needsSuwayomiSync {
            offlineChapters.queueOfflineSync(
                mediaItemId: existingItem.id,
                anilistId: existingItem.anilistId,
                mangaTitle: existingItem.title,
                chapterNumber: completedChapterNum,
                suwayomiChapterId: chapter.id,
                needsAniListSync: needsAniListSync,
                needsSuwayomiSync: needsSuwayomiSync
            )
            if let undoSnap {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                presentUndoBanner(undoSnap)
            } else {
                showToast("Saved Ch \(chapter.formattedChapterNumber) offline — will sync later")
            }
        } else if let undoSnap {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            presentUndoBanner(undoSnap)
        } else {
            showToast("Completed Ch \(chapter.formattedChapterNumber)")
        }
    }

    // MARK: - Direct JS Sources (No-Laptop Extensions)
    struct DirectSourceBinding: Codable, Hashable, Sendable {
        let moduleId: String
        let mediaId: String
        let title: String
        let moduleName: String
    }

    private static let directMangaMapKey = "koma_direct_manga_map_v1"
    private static let directAnimeMapKey = "koma_direct_anime_map_v1"

    func directMangaBinding(for mediaItemId: String) -> DirectSourceBinding? {
        guard let data = UserDefaults.standard.data(forKey: Self.directMangaMapKey),
              let map = try? JSONDecoder().decode([String: DirectSourceBinding].self, from: data) else {
            return nil
        }
        return map[mediaItemId]
    }

    func saveDirectMangaBinding(_ binding: DirectSourceBinding?, for mediaItemId: String) {
        var map: [String: DirectSourceBinding] = [:]
        if let data = UserDefaults.standard.data(forKey: Self.directMangaMapKey),
           let decoded = try? JSONDecoder().decode([String: DirectSourceBinding].self, from: data) {
            map = decoded
        }
        if let binding {
            map[mediaItemId] = binding
        } else {
            map.removeValue(forKey: mediaItemId)
        }
        if let encoded = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(encoded, forKey: Self.directMangaMapKey)
        }
        objectWillChange.send()
    }

    func directAnimeBinding(for mediaItemId: String) -> DirectSourceBinding? {
        guard let data = UserDefaults.standard.data(forKey: Self.directAnimeMapKey),
              let map = try? JSONDecoder().decode([String: DirectSourceBinding].self, from: data) else {
            return nil
        }
        return map[mediaItemId]
    }

    func saveDirectAnimeBinding(_ binding: DirectSourceBinding?, for mediaItemId: String) {
        var map: [String: DirectSourceBinding] = [:]
        if let data = UserDefaults.standard.data(forKey: Self.directAnimeMapKey),
           let decoded = try? JSONDecoder().decode([String: DirectSourceBinding].self, from: data) {
            map = decoded
        }
        if let binding {
            map[mediaItemId] = binding
        } else {
            map.removeValue(forKey: mediaItemId)
        }
        if let encoded = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(encoded, forKey: Self.directAnimeMapKey)
        }
        objectWillChange.send()
    }

    func searchDirectModules(
        modules: [DirectSourceModule],
        query: String,
        alternativeQueries: [String] = []
    ) async -> [(module: DirectSourceModule, result: DirectMediaResult)] {
        let safeModules = showNSFWContent ? modules : modules.filter { !$0.isNsfw }
        let candidates = ([query] + alternativeQueries)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let primary = candidates.first, !safeModules.isEmpty else { return [] }

        let runtime = self.jsRuntime
        var collected: [(module: DirectSourceModule, result: DirectMediaResult)] = []

        await withTaskGroup(of: [(DirectSourceModule, DirectMediaResult)].self) { group in
            for mod in safeModules {
                group.addTask {
                    if let hits = try? await runtime.search(module: mod, query: primary), !hits.isEmpty {
                        return hits.map { (mod, $0) }
                    }
                    for alt in candidates.dropFirst().prefix(1) {
                        if let altHits = try? await runtime.search(module: mod, query: alt), !altHits.isEmpty {
                            return altHits.map { (mod, $0) }
                        }
                    }
                    return []
                }
            }
            for await batch in group {
                collected.append(contentsOf: batch)
            }
        }

        let normPrimary = SmartSearchEngine.normalize(primary)
        return collected.sorted { lhs, rhs in
            let lTitle = SmartSearchEngine.normalize(SmartSearchEngine.cleanScrapedTitle(lhs.result.title))
            let rTitle = SmartSearchEngine.normalize(SmartSearchEngine.cleanScrapedTitle(rhs.result.title))
            let lExact = lTitle == normPrimary
            let rExact = rTitle == normPrimary
            if lExact != rExact { return lExact }
            let lPrefix = lTitle.hasPrefix(normPrimary)
            let rPrefix = rTitle.hasPrefix(normPrimary)
            if lPrefix != rPrefix { return lPrefix }
            let lContains = lTitle.contains(normPrimary)
            let rContains = rTitle.contains(normPrimary)
            if lContains != rContains { return lContains }
            return lTitle < rTitle
        }
    }

    func searchAllDirectMangaSources(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let modules = directRepos.enabledMangaModules
        guard !trimmed.isEmpty, !modules.isEmpty, canUseDirectRepos else {
            directSearchResults = []
            return
        }
        isSearchingDirectSources = true
        defer { isSearchingDirectSources = false }
        let pairs = await searchDirectModules(modules: modules, query: trimmed)
        directSearchResults = pairs.map { $0.result }
    }

    func mediaItem(from directResult: DirectMediaResult, category: MediaCategory) -> MediaItem {
        let itemId = "direct-\(directResult.sourceId)-\(directResult.id)"
        let binding = DirectSourceBinding(
            moduleId: directResult.sourceId,
            mediaId: directResult.id,
            title: directResult.title,
            moduleName: directResult.moduleName ?? directResult.sourceId
        )
        if category == .manga {
            saveDirectMangaBinding(binding, for: itemId)
        } else if category == .anime {
            saveDirectAnimeBinding(binding, for: itemId)
        }

        return MediaItem(
            id: itemId,
            source: .anilist,
            category: category,
            anilistId: nil,
            traktId: nil,
            tmdbId: nil,
            title: directResult.title,
            subtitle: directResult.moduleName ?? directResult.sourceId,
            synopsis: "Direct JS Source: \(directResult.moduleName ?? directResult.sourceId)",
            coverURL: directResult.coverUrl,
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
            format: category == .manga ? "MANGA" : "TV",
            countryOfOrigin: nil,
            genres: [],
            updatedAt: Date(),
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: []
        )
    }

    func downloadDirectChapter(
        item: MediaItem,
        module: DirectSourceModule,
        mangaId: String,
        chapter: DirectChapter
    ) async {
        do {
            _ = try await offlineChapters.downloadDirectChapter(
                item: item,
                module: module,
                mangaId: mangaId,
                chapter: chapter,
                runtime: jsRuntime
            )
            showToast("Downloaded Ch \(chapter.formattedChapterNumber)")
        } catch {
            if !isCancelledError(error) {
                showToast("Download failed: \(error.localizedDescription)")
            }
        }
    }

    func completeDirectChapter(item: MediaItem, chapter: DirectChapter) async {
        StreakManager.shared.recordActivity()
        offlineChapters.markLocalRead(suwayomiChapterId: chapter.stableNegativeIntId)

        let completedChapterNum = max(1, Int(floor(chapter.number)))
        let existingItem = library.first(where: { $0.id == item.id }) ?? item
        let shouldAdvance = completedChapterNum > existingItem.progress

        var needsAniListSync = false
        var undoSnap: UndoSnapshot?
        if shouldAdvance {
            let isDone = existingItem.totalCount != nil && completedChapterNum >= existingItem.totalCount!
            let nextStatus: TrackStatus = isDone ? .completed : (existingItem.status == .planning || existingItem.status == nil ? .current : (existingItem.status ?? .current))
            undoSnap = UndoSnapshot(
                itemId: existingItem.id,
                source: .anilist,
                anilistId: existingItem.anilistId,
                title: existingItem.title,
                previousStatus: existingItem.status,
                previousProgress: existingItem.progress,
                previousScore: existingItem.score,
                previousSeason: nil,
                previousEpisodeInSeason: nil,
                summaryText: "\(existingItem.title) → Ch \(chapter.formattedChapterNumber)"
            )
            upsertLocalItem(existingItem, status: nextStatus, progress: completedChapterNum, score: existingItem.score)

            if existingItem.source == .anilist,
               let token = auth.aniListToken,
               let mediaId = existingItem.anilistId {
                do {
                    try await aniList.updateEntry(
                        token: token,
                        mediaId: mediaId,
                        status: nextStatus,
                        progress: completedChapterNum,
                        score: existingItem.score
                    )
                } catch {
                    needsAniListSync = true
                }
            }
        }

        if needsAniListSync {
            offlineChapters.queueOfflineSync(
                mediaItemId: existingItem.id,
                anilistId: existingItem.anilistId,
                mangaTitle: existingItem.title,
                chapterNumber: completedChapterNum,
                suwayomiChapterId: nil,
                needsAniListSync: true,
                needsSuwayomiSync: false
            )
            if let undoSnap {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                presentUndoBanner(undoSnap)
            } else {
                showToast("Saved Ch \(chapter.formattedChapterNumber) offline — will sync later")
            }
        } else if let undoSnap {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            presentUndoBanner(undoSnap)
        } else {
            showToast("Completed Ch \(chapter.formattedChapterNumber)")
        }
    }

    func flushPendingOfflineSyncs() async {
        let queue = offlineChapters.pendingSyncs
        guard !queue.isEmpty else { return }

        for sync in queue {
            var syncedAniList = false
            var syncedSuwayomi = false

            if sync.needsAniListSync,
               let token = auth.aniListToken,
               let mediaId = sync.anilistId {
                let libItem = library.first(where: { $0.id == sync.mediaItemId || $0.anilistId == mediaId })
                let targetProgress = max(sync.chapterNumber, libItem?.progress ?? 0)
                let isDone = libItem?.totalCount != nil && targetProgress >= (libItem?.totalCount ?? Int.max)
                let targetStatus: TrackStatus = isDone ? .completed : (libItem?.status ?? .current)
                let targetScore = libItem?.score ?? 0

                do {
                    try await aniList.updateEntry(
                        token: token,
                        mediaId: mediaId,
                        status: targetStatus,
                        progress: targetProgress,
                        score: targetScore
                    )
                    syncedAniList = true
                } catch {
                    syncedAniList = false
                }
            }

            if sync.needsSuwayomiSync,
               suwayomiConfig.isConfigured,
               let swChapterId = sync.suwayomiChapterId {
                do {
                    try await suwayomi.markChapterRead(
                        config: suwayomiConfig,
                        chapterId: swChapterId,
                        isRead: true,
                        lastPageRead: 0
                    )
                    syncedSuwayomi = true
                } catch {
                    syncedSuwayomi = false
                }
            }

            if syncedAniList || syncedSuwayomi {
                offlineChapters.markSyncCompleted(
                    syncId: sync.id,
                    syncedAniList: syncedAniList,
                    syncedSuwayomi: syncedSuwayomi
                )
            }
        }
    }

    // MARK: - Seanime Streaming & Recommendations
    func testSeanimeConnection() async throws -> (status: SeanimeServerStatus, providers: [SeanimeProvider]) {
        let status = try await seanime.testConnection(config: seanimeConfig)
        let providers = (try? await seanime.fetchProviders(config: seanimeConfig)) ?? []
        seanimeProviders = providers
        if seanimeDefaultProvider.isEmpty || !providers.contains(where: { $0.id == seanimeDefaultProvider }) {
            seanimeDefaultProvider = preferredSeanimeProviderId(from: providers)
        }
        return (status, providers)
    }

    func loadSeanimeProvidersIfNeeded(force: Bool = false) async {
        guard canUseSeanime else { return }
        if !force && !seanimeProviders.isEmpty { return }
        if let fetched = try? await seanime.fetchProviders(config: seanimeConfig) {
            seanimeProviders = fetched
            if seanimeDefaultProvider.isEmpty || !fetched.contains(where: { $0.id == seanimeDefaultProvider }) {
                seanimeDefaultProvider = preferredSeanimeProviderId(from: fetched)
            }
        }
    }

    private func preferredSeanimeProviderId(from providers: [SeanimeProvider]) -> String {
        let preferredOrder = ["aq-anizone", "animeheaven", "hianime", "miruro-v2", "animo"]
        for id in preferredOrder {
            if providers.contains(where: { $0.id == id }) {
                return id
            }
        }
        return providers.first(where: { !$0.id.contains("18") && !$0.name.contains("18+") })?.id ?? providers.first?.id ?? ""
    }

    func completeAnimeEpisode(item: MediaItem, episodeNumber: Int) async {
        StreakManager.shared.recordActivity()
        scheduleCloudSyncPush()
        let existingItem = library.first(where: { $0.id == item.id }) ?? item
        guard episodeNumber > existingItem.progress else {
            showToast("Finished Ep. \(episodeNumber)")
            return
        }

        let isDone = existingItem.totalCount != nil && episodeNumber >= existingItem.totalCount!
        let nextStatus: TrackStatus = isDone ? .completed : .current
        let undoSnap = UndoSnapshot(
            itemId: existingItem.id,
            source: existingItem.source,
            anilistId: existingItem.anilistId,
            title: existingItem.title,
            previousStatus: existingItem.status,
            previousProgress: existingItem.progress,
            previousScore: existingItem.score,
            previousSeason: existingItem.currentSeason,
            previousEpisodeInSeason: existingItem.currentEpisodeInSeason,
            summaryText: "\(existingItem.title) → Ep. \(episodeNumber)"
        )
        upsertLocalItem(existingItem, status: nextStatus, progress: episodeNumber, score: existingItem.score)

        if existingItem.source == .anilist,
           let token = auth.aniListToken,
           let mediaId = existingItem.anilistId {
            if isEffectivelyOffline {
                queueOfflineAnimeScrobble(anilistId: mediaId, episodeNumber: episodeNumber)
                showToast("Saved Ep. \(episodeNumber) offline — will sync when online")
                return
            }
            do {
                try await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: nextStatus,
                    progress: episodeNumber,
                    score: existingItem.score
                )
            } catch {
                queueOfflineAnimeScrobble(anilistId: mediaId, episodeNumber: episodeNumber)
                showToast("Saved Ep. \(episodeNumber) locally (AniList sync queued)")
                return
            }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        presentUndoBanner(undoSnap)
    }

    private static let pendingAnimeScrobblesKey = "koma_pending_anime_scrobbles_v1"

    func queueOfflineAnimeScrobble(anilistId: Int, episodeNumber: Int) {
        var map = (UserDefaults.standard.dictionary(forKey: Self.pendingAnimeScrobblesKey) as? [String: Int]) ?? [:]
        let key = String(anilistId)
        map[key] = max(map[key] ?? 0, episodeNumber)
        UserDefaults.standard.set(map, forKey: Self.pendingAnimeScrobblesKey)
    }

    func flushPendingOfflineAnimeScrobbles() async {
        guard !isEffectivelyOffline, let token = auth.aniListToken else { return }
        guard var map = UserDefaults.standard.dictionary(forKey: Self.pendingAnimeScrobblesKey) as? [String: Int],
              !map.isEmpty else { return }

        for (key, epNum) in map {
            guard let mediaId = Int(key) else {
                map.removeValue(forKey: key)
                continue
            }
            let libItem = library.first(where: { $0.anilistId == mediaId })
            let isDone = libItem?.totalCount != nil && epNum >= (libItem?.totalCount ?? Int.max)
            let targetStatus: TrackStatus = isDone ? .completed : (libItem?.status ?? .current)
            let targetScore = libItem?.score ?? 0
            do {
                try await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: targetStatus,
                    progress: epNum,
                    score: targetScore
                )
                map.removeValue(forKey: key)
            } catch {
                continue
            }
        }
        UserDefaults.standard.set(map, forKey: Self.pendingAnimeScrobblesKey)
    }

    func loadRecommendationsIfNeeded(force: Bool = false) async {
        guard !isEffectivelyOffline else { return }
        if !force && !animeRecommendations.isEmpty && !mangaRecommendations.isEmpty {
            return
        }

        let animeSeeds = library
            .filter { $0.source == .anilist && $0.category == .anime && ($0.status == .current || $0.status == .completed) }
            .sorted { $0.updatedAt > $1.updatedAt }
        let mangaSeeds = library
            .filter { $0.source == .anilist && $0.category == .manga && ($0.status == .current || $0.status == .completed) }
            .sorted { $0.updatedAt > $1.updatedAt }

        guard !animeSeeds.isEmpty || !mangaSeeds.isEmpty else { return }

        let excludingIds = Set(library.compactMap { $0.anilistId })
        isLoadingRecommendations = true
        defer { isLoadingRecommendations = false }

        async let fetchedAnime = aniList.fetchRecommendations(for: animeSeeds, category: .anime, excludingIds: excludingIds, includeAdult: showNSFWContent)
        async let fetchedManga = aniList.fetchRecommendations(for: mangaSeeds, category: .manga, excludingIds: excludingIds, includeAdult: showNSFWContent)

        let (animeRecs, mangaRecs) = await (fetchedAnime, fetchedManga)
        if !animeRecs.isEmpty {
            animeRecommendations = animeRecs
        }
        if !mangaRecs.isEmpty {
            mangaRecommendations = mangaRecs
        }
    }

    func launchExternalAnimePlayer(
        item: MediaItem,
        episodeNumber: Int,
        preferredProvider: String,
        dub: Bool,
        player: AnimePlayerPreference
    ) async {
        guard let mediaId = item.anilistId else {
            showToast("Missing AniList ID for \(item.title)")
            return
        }
        guard seanimeConfig.isConfigured else {
            showToast("Configure Seanime server in Settings first.")
            return
        }

        await loadSeanimeProvidersIfNeeded()
        let providerToUse = preferredProvider.isEmpty ? seanimeDefaultProvider : preferredProvider

        do {
            let resolved = try await seanime.fetchSourcesWithFallback(
                config: seanimeConfig,
                anilistId: mediaId,
                episodeNumber: episodeNumber,
                preferredProvider: providerToUse,
                allProviders: seanimeProviders,
                dub: dub,
                includeNsfw: showNSFWContent,
                priorityProviderIds: sourceMappings.prioritySeanimeProviderIds,
                excludedProviderIds: sourceMappings.excludedSeanimeProviderIds
            )
            guard let chosen = seanime.preferredVideoSource(from: resolved.sources.videoSources, dub: dub),
                  let proxied = seanime.proxiedStreamURL(config: seanimeConfig, source: chosen) else {
                showToast("No playable stream URL found.")
                return
            }

            let subURL: URL? = {
                guard !dub, let subs = chosen.subtitles else { return nil }
                let eng = subs.first(where: { $0.language.lowercased().contains("english") })
                    ?? subs.first(where: { $0.isDefault == true })
                    ?? subs.first
                return eng.flatMap { URL(string: $0.url) }
            }()

            let opened = ExternalPlayerLauncher.open(
                player: player,
                streamURL: proxied.url,
                subtitleURL: subURL,
                isDub: dub
            )

            if opened {
                watchHistory.recordEpisodeStart(
                    item: item,
                    episodeNumber: episodeNumber,
                    episodeTitle: resolved.episodes.first(where: { $0.number == episodeNumber })?.title,
                    isDub: dub,
                    provider: resolved.providerId
                )
                pendingExternalMark = ExternalPlaybackPendingMark(
                    item: item,
                    episodeNumber: episodeNumber,
                    playerName: player.rawValue
                )
                if !proxied.usedProxy && !(chosen.headers ?? [:]).isEmpty {
                    showToast("Opened \(player.rawValue) (stream may require custom headers)")
                }
            } else {
                showToast("Couldn't open \(player.rawValue). Make sure it is installed.")
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func copyAnimeStreamURL(
        item: MediaItem,
        episodeNumber: Int,
        preferredProvider: String,
        dub: Bool
    ) async {
        guard let mediaId = item.anilistId else {
            showToast("Missing AniList ID for \(item.title)")
            return
        }
        guard seanimeConfig.isConfigured else {
            showToast("Configure Seanime server in Settings first.")
            return
        }

        await loadSeanimeProvidersIfNeeded()
        let providerToUse = preferredProvider.isEmpty ? seanimeDefaultProvider : preferredProvider

        do {
            let resolved = try await seanime.fetchSourcesWithFallback(
                config: seanimeConfig,
                anilistId: mediaId,
                episodeNumber: episodeNumber,
                preferredProvider: providerToUse,
                allProviders: seanimeProviders,
                dub: dub,
                includeNsfw: showNSFWContent,
                priorityProviderIds: sourceMappings.prioritySeanimeProviderIds,
                excludedProviderIds: sourceMappings.excludedSeanimeProviderIds
            )
            guard let chosen = seanime.preferredVideoSource(from: resolved.sources.videoSources, dub: dub),
                  let proxied = seanime.proxiedStreamURL(config: seanimeConfig, source: chosen) else {
                showToast("No playable stream URL found.")
                return
            }
            ExternalPlayerLauncher.copyStreamURL(proxied.url)
            showToast("Copied Ep. \(episodeNumber) stream URL")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    // MARK: - Koma AI Assistant
    func testAIConnection() async throws -> String {
        try await aiService.testConnection(config: aiConfig)
    }

    func findAniListTitleForAI(_ title: String) async -> MediaItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normQuery = WatchedExclusionIndex.normalizeTitle(trimmed)
        if let local = library.first(where: { item in
            item.title.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                || WatchedExclusionIndex.allNames(for: item).contains(where: {
                    WatchedExclusionIndex.normalizeTitle($0) == normQuery && !normQuery.isEmpty
                })
        }) {
            return local
        }
        if let results = try? await aniList.search(query: trimmed, category: .all, includeAdult: showNSFWContent) {
            let merged = mergeWithLibrary(results)
            return merged.first
        }
        return nil
    }

    // MARK: - Watched Exclusion, Twice-Daily AI Recommendations & Post-Series Watch Next

    func buildWatchedExclusionIndex() -> WatchedExclusionIndex {
        WatchedExclusionIndex(
            library: library,
            watchHistory: watchHistory.sortedRecords
        )
    }

    static func currentTwiceDailyWindowKey(for date: Date = Date()) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let h = comps.hour ?? 0
        let slot = h < 18 ? "AM" : "PM"
        return String(format: "%04d-%02d-%02d-%@", y, m, d, slot)
    }

    var aiDailyRefreshSubtitle: String {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour < 18 ? "Refreshes after 6:00 PM" : "Refreshes tomorrow morning"
    }

    var visibleAIPickedForYou: [AIDailyRecommendationItem] {
        let exclusion = buildWatchedExclusionIndex()
        return aiPickedForYou.filter { entry in
            isAllowedByNSFW(entry.item) && !exclusion.isAlreadyWatched(entry.item)
        }
    }

    var visibleAIWorthARewatch: [AIDailyRecommendationItem] {
        aiWorthARewatch.filter { isAllowedByNSFW($0.item) }
    }

    private static var aiDailyPicksFileURL: URL {
        let fm = FileManager.default
        let dir = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("KomaAIDailyPicks.json", isDirectory: false)
    }

    private static func loadPersistedAIDailyPicks() -> PersistedAIDailyPicksPayload? {
        let url = aiDailyPicksFileURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PersistedAIDailyPicksPayload.self, from: data)
    }

    private static func savePersistedAIDailyPicks(_ payload: PersistedAIDailyPicksPayload) {
        let url = aiDailyPicksFileURL
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        Task.detached(priority: .utility) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    func loadTwiceDailyAIPicksIfNeeded(force: Bool = false) async {
        let targetWindowKey = Self.currentTwiceDailyWindowKey()
        if !force && aiDailyWindowKey == targetWindowKey && (!aiPickedForYou.isEmpty || !aiWorthARewatch.isEmpty) {
            // Current 00:00-17:59 (AM) or 18:00-23:59 (PM) window already cached on disk — 0 AI tokens used!
            return
        }

        guard aiConfig.isConfigured else { return }
        let aniListItems = library.filter { $0.source == .anilist }
        guard !aniListItems.isEmpty || !watchHistory.sortedRecords.isEmpty else { return }
        guard !isLoadingAIDailyPicks else { return }

        isLoadingAIDailyPicks = true
        defer { isLoadingAIDailyPicks = false }

        let ratings = allLocalRatings()
        func effectiveScore(_ item: MediaItem) -> Int {
            max(item.score, ratings[item.id] ?? 0)
        }

        let tasteSummary = KomaAIContextBuilder.buildTasteProfileSummary(
            library: library,
            watchHistory: watchHistory.sortedRecords,
            localRatings: ratings,
            preferDub: seanimePreferDub
        )

        let recentCutoff = Date().addingTimeInterval(-30 * 86_400)
        let recentlyWatchedIds = Set(
            watchHistory.sortedRecords
                .filter { $0.lastWatchedAt > recentCutoff }
                .map(\.anilistId)
        )

        let completedPool = aniListItems
            .filter {
                $0.category == .anime
                    && $0.status == .completed
                    && (effectiveScore($0) >= 75 || effectiveScore($0) == 0)
                    && !recentlyWatchedIds.contains($0.anilistId ?? -1)
            }
            .sorted { (effectiveScore($0), -$0.updatedAt.timeIntervalSince1970) > (effectiveScore($1), -$1.updatedAt.timeIntervalSince1970) }

        let rewatchCandidateLabels = completedPool.prefix(22).map { item -> String in
            let s = effectiveScore(item)
            let scoreTag = s > 0 ? String(format: " [%.1f/10]", Double(s) / 10.0) : ""
            return "\(item.title)\(scoreTag)"
        }

        do {
            let generated = try await aiService.generateTwiceDailyHomePicks(
                config: aiConfig,
                tasteSummary: tasteSummary,
                rewatchCandidates: rewatchCandidateLabels
            )

            let exclusion = buildWatchedExclusionIndex()

            // 1. Resolve & strictly hard-filter "Picked for You (AI)" so zero already-watched titles ever survive
            let prefilteredNew = generated.pickedForYou.filter { !exclusion.isTitleStringAlreadyWatched($0.title) }
            var resolvedNew: [AIDailyRecommendationItem] = []
            var seenNewIds = Set<String>()

            for candidate in prefilteredNew {
                if let resolved = await resolveUnwatchedAnimeForAI(candidate.title, exclusion: exclusion),
                   seenNewIds.insert(resolved.id).inserted {
                    resolvedNew.append(
                        AIDailyRecommendationItem(
                            item: resolved,
                            reason: candidate.reason,
                            isRewatch: false
                        )
                    )
                    if resolvedNew.count >= 8 { break }
                }
            }

            // 2. Match "Worth a Rewatch" strictly against user's COMPLETED anime pool
            var resolvedRewatch: [AIDailyRecommendationItem] = []
            var seenRewatchIds = Set<String>()
            for candidate in generated.worthARewatch {
                let normTarget = WatchedExclusionIndex.normalizeTitle(candidate.title)
                guard !normTarget.isEmpty else { continue }
                if let matchedCompleted = completedPool.first(where: { item in
                    WatchedExclusionIndex.allNames(for: item).contains {
                        let norm = WatchedExclusionIndex.normalizeTitle($0)
                        return norm == normTarget || norm.contains(normTarget) || normTarget.contains(norm)
                    }
                }), seenRewatchIds.insert(matchedCompleted.id).inserted {
                    resolvedRewatch.append(
                        AIDailyRecommendationItem(
                            item: matchedCompleted,
                            reason: candidate.reason,
                            isRewatch: true
                        )
                    )
                    if resolvedRewatch.count >= 5 { break }
                }
            }

            if !resolvedNew.isEmpty || !resolvedRewatch.isEmpty {
                aiPickedForYou = resolvedNew
                aiWorthARewatch = resolvedRewatch
                aiDailyWindowKey = targetWindowKey
                Self.savePersistedAIDailyPicks(
                    PersistedAIDailyPicksPayload(
                        windowKey: targetWindowKey,
                        generatedAt: Date(),
                        pickedForYou: resolvedNew,
                        worthARewatch: resolvedRewatch
                    )
                )
            }
        } catch {
            // Silently keep previous cached picks on transient offline/AI failure
        }
    }

    private func resolveUnwatchedAnimeForAI(_ title: String, exclusion: WatchedExclusionIndex) async -> MediaItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !exclusion.isTitleStringAlreadyWatched(trimmed) else { return nil }
        guard let results = try? await aniList.search(query: trimmed, category: .anime, includeAdult: showNSFWContent) else {
            return nil
        }
        let merged = mergeWithLibrary(results)
        return merged.first { candidate in
            candidate.category == .anime
                && !exclusion.isAlreadyWatched(candidate)
                && isAllowedByNSFW(candidate)
        }
    }

    func fetchPostSeriesWatchNextRecommendations(for item: MediaItem) async -> (sequel: MediaItem?, recommendations: [MediaItem]) {
        let exclusion = buildWatchedExclusionIndex()
        let finishedAniListId = item.anilistId

        // 1. Check for a SEQUEL in relations
        var featuredSequel: MediaItem? = nil
        if let sequelRel = item.relations.first(where: {
            $0.category == .anime
                && $0.relationType.uppercased() == "SEQUEL"
                && !exclusion.excludedAniListIds.contains($0.id)
        }) {
            if let fullSequel = await fetchAniListItem(id: sequelRel.id),
               isAllowedByNSFW(fullSequel),
               !exclusion.isAlreadyWatched(fullSequel) {
                featuredSequel = fullSequel
            }
        }

        // 2. Fetch single-media AniList recommendations + merge taste picks
        var directRecs: [MediaItem] = []
        if let alId = finishedAniListId {
            directRecs = await aniList.fetchSingleMediaRecommendations(
                mediaId: alId,
                excludingIds: exclusion.excludedAniListIds,
                includeAdult: showNSFWContent
            )
        }

        // 3. Also check non-sequel anime relations (spin-offs, side stories)
        var relatedAnime: [MediaItem] = []
        let sideRelations = item.relations.filter {
            $0.category == .anime
                && $0.relationType.uppercased() != "SEQUEL"
                && $0.id != featuredSequel?.anilistId
                && !exclusion.excludedAniListIds.contains($0.id)
        }.prefix(3)
        for rel in sideRelations {
            if let fullRel = await fetchAniListItem(id: rel.id),
               isAllowedByNSFW(fullRel),
               !exclusion.isAlreadyWatched(fullRel) {
                relatedAnime.append(fullRel)
            }
        }

        let mergedCandidates = mergeWithLibrary(relatedAnime + directRecs)
            + visibleAIPickedForYou.map(\.item)
            + displayedAnimeRecommendations.map(\.item)
            + displayedSeasonalAnime

        var seenIds = Set<String>()
        if let finishedId = finishedAniListId {
            seenIds.insert("anilist-\(finishedId)")
        }
        seenIds.insert(item.id)
        if let seq = featuredSequel {
            seenIds.insert(seq.id)
        }

        var output: [MediaItem] = []
        for candidate in mergedCandidates {
            guard candidate.category == .anime,
                  isAllowedByNSFW(candidate),
                  !exclusion.isAlreadyWatched(candidate),
                  seenIds.insert(candidate.id).inserted else {
                continue
            }
            output.append(candidate)
            if output.count >= 14 { break }
        }

        return (featuredSequel, output)
    }

    // MARK: - Episode Stream Resolver for Offline Downloads & Smart Pre-Cache

    func makeEpisodeStreamResolver(
        for item: MediaItem,
        preferredProvider: String,
        isDub: Bool,
        directModule: DirectSourceModule? = nil
    ) -> (@Sendable (Int) async throws -> ResolvedDownloadableStream) {
        let seanimeCfg = seanimeConfig
        let providersSnapshot = seanimeProviders
        let fallbackProvider = preferredProvider.isEmpty ? seanimeDefaultProvider : preferredProvider
        let allowNsfw = showNSFWContent
        let priorityIds = sourceMappings.prioritySeanimeProviderIds
        let excludedIds = sourceMappings.excludedSeanimeProviderIds
        let seanimeSvc = seanime
        let jsSvc = jsRuntime
        let enabledDirectMods = sourceMode.allowsDirectRepos
            ? directRepos.enabledAnimeModules.filter { showNSFWContent || !$0.isNsfw }
            : []
        let chosenDirectMod: DirectSourceModule?
        if sourceMode == .tailscaleOnly {
            chosenDirectMod = nil
        } else if sourceMode == .reposOnly {
            chosenDirectMod = directModule ?? enabledDirectMods.first
        } else {
            chosenDirectMod = directModule ?? (!seanimeCfg.isConfigured ? enabledDirectMods.first : nil)
        }
        let allowSeanimeFallback = sourceMode.allowsLocalServers && seanimeCfg.isConfigured
        let itemTitle = item.title
        let altTitle = item.romajiTitle
        let anilistId = item.anilistId ?? 0

        return { targetEpNum in
            if let mod = chosenDirectMod {
                var hits = (try? await jsSvc.search(module: mod, query: itemTitle)) ?? []
                if hits.isEmpty, let altTitle, !altTitle.isEmpty {
                    hits = (try? await jsSvc.search(module: mod, query: altTitle)) ?? []
                }
                guard let firstMatch = hits.first else {
                    throw SeanimeError.noSources
                }
                let jsEps = try await jsSvc.getEpisodes(module: mod, mediaId: firstMatch.id)
                guard let targetEp = jsEps.first(where: { $0.number == targetEpNum })
                        ?? (targetEpNum >= 1 && targetEpNum <= jsEps.count ? jsEps[targetEpNum - 1] : nil) else {
                    throw SeanimeError.noSources
                }
                let audioMode = (isDub && targetEp.hasDub) ? "dub" : "sub"
                let stream = try await jsSvc.getStream(module: mod, episodeId: targetEp.id, audioMode: audioMode)
                let subs = stream.subtitles.enumerated().map { idx, s in
                    SeanimeSubtitle(
                        url: s.url,
                        language: s.label.isEmpty ? s.lang : s.label,
                        isDefault: idx == 0
                    )
                }
                return ResolvedDownloadableStream(
                    streamURL: stream.url,
                    headers: stream.headers,
                    subtitles: subs,
                    providerId: "direct:\(mod.id)",
                    providerName: mod.name,
                    episodeTitle: targetEp.title
                )
            }

            guard allowSeanimeFallback else {
                throw SeanimeError.noSources
            }
            var activeProviders = providersSnapshot
            if activeProviders.isEmpty {
                activeProviders = (try? await seanimeSvc.fetchProviders(config: seanimeCfg)) ?? []
            }
            let resolved = try await seanimeSvc.fetchSourcesWithFallback(
                config: seanimeCfg,
                anilistId: anilistId,
                episodeNumber: targetEpNum,
                preferredProvider: fallbackProvider,
                allProviders: activeProviders,
                dub: isDub,
                includeNsfw: allowNsfw,
                priorityProviderIds: priorityIds,
                excludedProviderIds: excludedIds
            )
            guard let chosen = seanimeSvc.preferredVideoSource(from: resolved.sources.videoSources, dub: isDub) else {
                throw SeanimeError.noSources
            }
            let epTitle = resolved.episodes.first(where: { $0.number == targetEpNum })?.title
            return ResolvedDownloadableStream(
                streamURL: chosen.url,
                headers: chosen.headers ?? [:],
                subtitles: chosen.subtitles ?? [],
                providerId: resolved.providerId,
                providerName: resolved.providerName,
                episodeTitle: epTitle
            )
        }
    }

    // MARK: - Saved / Watch Later
    private static let savedForLaterKey = "koma_saved_for_later_v1"

    private static func loadSavedForLater() -> [SavedMediaItem] {
        guard let data = UserDefaults.standard.data(forKey: savedForLaterKey),
              let decoded = try? JSONDecoder().decode([SavedMediaItem].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistSavedForLater() {
        if let data = try? JSONEncoder().encode(savedForLaterRecords) {
            UserDefaults.standard.set(data, forKey: Self.savedForLaterKey)
        }
    }

    var visibleSavedForLater: [SavedMediaItem] {
        savedForLaterRecords
            .filter { !$0.isDeleted && (showNSFWContent || !$0.isNSFW) }
            .sorted { $0.addedAt > $1.addedAt }
    }

    func isSaved(_ item: MediaItem) -> Bool {
        isSaved(id: item.id)
    }

    func isSaved(id: String) -> Bool {
        savedForLaterRecords.contains { $0.id == id && !$0.isDeleted }
    }

    private func savedMediaType(for item: MediaItem) -> SavedMediaType {
        if item.category == .manga {
            return item.mangaSubType == .manhwa ? .manhwa : .manga
        }
        return .anime
    }

    func toggleSaved(_ item: MediaItem, sourceHint: String? = nil) {
        let now = Date()
        if let idx = savedForLaterRecords.firstIndex(where: { $0.id == item.id }), !savedForLaterRecords[idx].isDeleted {
            savedForLaterRecords[idx].isDeleted = true
            savedForLaterRecords[idx].updatedAt = now
            persistSavedForLater()
            scheduleCloudSyncPush()
            showToast("Removed from Saved")
            return
        }

        let newRecord = SavedMediaItem(
            id: item.id,
            title: item.title,
            coverURL: item.coverURL,
            mediaType: savedMediaType(for: item),
            isNSFW: item.isNSFW,
            addedAt: now,
            updatedAt: now,
            sourceHint: sourceHint ?? item.subtitle,
            note: nil,
            anilistId: item.anilistId,
            isDeleted: false
        )

        if let idx = savedForLaterRecords.firstIndex(where: { $0.id == item.id }) {
            savedForLaterRecords[idx] = newRecord
        } else {
            savedForLaterRecords.insert(newRecord, at: 0)
        }
        persistSavedForLater()
        scheduleCloudSyncPush()
        showToast("Saved to Library")

        // Sync AniList-backed items to PLANNING if signed in and not already on list
        if item.source == .anilist,
           let mediaId = item.anilistId,
           let token = auth.aniListToken,
           !library.contains(where: { $0.id == item.id && $0.status != nil }) {
            upsertLocalItem(item, status: .planning, progress: item.progress, score: item.score)
            Task {
                try? await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: .planning,
                    progress: item.progress,
                    score: item.score
                )
            }
        }
    }

    func removeSaved(id: String) {
        guard let idx = savedForLaterRecords.firstIndex(where: { $0.id == id }) else { return }
        savedForLaterRecords[idx].isDeleted = true
        savedForLaterRecords[idx].updatedAt = Date()
        persistSavedForLater()
        scheduleCloudSyncPush()
        showToast("Removed from Saved")
    }

    func resolveMediaItem(for saved: SavedMediaItem) -> MediaItem {
        if let existing = library.first(where: { $0.id == saved.id }) {
            return existing
        }
        if let alId = saved.anilistId,
           let byAl = library.first(where: { $0.anilistId == alId }) {
            return byAl
        }
        return saved.toFallbackMediaItem()
    }

    func markSavedAsStarted(_ saved: SavedMediaItem) -> MediaItem {
        let resolved = resolveMediaItem(for: saved)
        if let idx = savedForLaterRecords.firstIndex(where: { $0.id == saved.id }) {
            savedForLaterRecords[idx].isDeleted = true
            savedForLaterRecords[idx].updatedAt = Date()
            persistSavedForLater()
        }

        let targetStatus: TrackStatus = .current
        upsertLocalItem(resolved, status: targetStatus, progress: resolved.progress, score: resolved.score)
        scheduleCloudSyncPush()

        if resolved.source == .anilist,
           let mediaId = resolved.anilistId,
           let token = auth.aniListToken {
            Task {
                try? await aniList.updateEntry(
                    token: token,
                    mediaId: mediaId,
                    status: targetStatus,
                    progress: resolved.progress,
                    score: resolved.score
                )
            }
        }
        return library.first(where: { $0.id == resolved.id }) ?? resolved
    }

    // MARK: - Cross-Device GitHub Gist Sync
    func buildSyncPayload() -> KomaSyncPayload {
        let home = profileURLSummary(for: .homeWiFi)
        let remote = profileURLSummary(for: .remoteTailscale)
        return KomaSyncPayload(
            version: 1,
            exportedAt: Date(),
            watchHistory: watchHistory.allRecordsSnapshot(),
            localRatings: timestampedRatingsMap(),
            homeSeanimeURL: home.seanime.isEmpty ? nil : home.seanime,
            homeSuwayomiURL: home.suwayomi.isEmpty ? nil : home.suwayomi,
            remoteSeanimeURL: remote.seanime.isEmpty ? nil : remote.seanime,
            remoteSuwayomiURL: remote.suwayomi.isEmpty ? nil : remote.suwayomi,
            suwayomiPreferredLanguages: suwayomiPreferredLanguages,
            directRepoURLs: directRepos.savedRepoURLs(),
            enabledDirectModuleIds: Array(directRepos.enabledModuleIds).sorted(),
            sourceMappings: sourceMappings.snapshot(),
            savedForLater: savedForLaterRecords,
            watchTime: watchTime.exportSyncPayload()
        )
    }

    func applyRemoteSyncPayload(_ remote: KomaSyncPayload) {
        _ = watchHistory.mergeRemoteRecords(remote.watchHistory)

        var mergedRatings = timestampedRatingsMap()
        var ratingsChanged = false
        for (itemId, remoteRating) in remote.localRatings {
            if let localRating = mergedRatings[itemId] {
                if remoteRating.updatedAt > localRating.updatedAt {
                    mergedRatings[itemId] = remoteRating
                    ratingsChanged = true
                }
            } else {
                mergedRatings[itemId] = remoteRating
                ratingsChanged = true
            }
        }
        if ratingsChanged {
            saveTimestampedRatingsMap(mergedRatings)
            for (itemId, r) in mergedRatings {
                if let idx = library.firstIndex(where: { $0.id == itemId }), r.score100 > 0 {
                    library[idx].score = r.score100
                }
            }
            OfflineLibraryCache.save(library)
        }

        if let homeSea = remote.homeSeanimeURL, !homeSea.isEmpty,
           (KeychainHelper.read(for: Self.seanimeProfileKey(for: .homeWiFi)) ?? "").isEmpty {
            KeychainHelper.save(homeSea, for: Self.seanimeProfileKey(for: .homeWiFi))
            if activeServerProfile == .homeWiFi && seanimeServerURL.isEmpty {
                seanimeServerURL = homeSea
            }
        }
        if let homeSuw = remote.homeSuwayomiURL, !homeSuw.isEmpty,
           (KeychainHelper.read(for: Self.suwayomiProfileKey(for: .homeWiFi)) ?? "").isEmpty {
            KeychainHelper.save(homeSuw, for: Self.suwayomiProfileKey(for: .homeWiFi))
            if activeServerProfile == .homeWiFi && suwayomiServerURL.isEmpty {
                suwayomiServerURL = homeSuw
            }
        }
        if let remSea = remote.remoteSeanimeURL, !remSea.isEmpty,
           (KeychainHelper.read(for: Self.seanimeProfileKey(for: .remoteTailscale)) ?? "").isEmpty {
            KeychainHelper.save(remSea, for: Self.seanimeProfileKey(for: .remoteTailscale))
            if activeServerProfile == .remoteTailscale && seanimeServerURL.isEmpty {
                seanimeServerURL = remSea
            }
        }
        if let remSuw = remote.remoteSuwayomiURL, !remSuw.isEmpty,
           (KeychainHelper.read(for: Self.suwayomiProfileKey(for: .remoteTailscale)) ?? "").isEmpty {
            KeychainHelper.save(remSuw, for: Self.suwayomiProfileKey(for: .remoteTailscale))
            if activeServerProfile == .remoteTailscale && suwayomiServerURL.isEmpty {
                suwayomiServerURL = remSuw
            }
        }
        if let langs = remote.suwayomiPreferredLanguages, !langs.isEmpty {
            suwayomiPreferredLanguages = langs
        }
        if remote.directRepoURLs != nil || remote.enabledDirectModuleIds != nil {
            let repoURLs = remote.directRepoURLs
            let enabledIds = remote.enabledDirectModuleIds
            Task {
                await directRepos.mergeFromCloudSync(repoURLs: repoURLs, enabledIds: enabledIds)
            }
        }
        if let remoteMappings = remote.sourceMappings {
            _ = sourceMappings.mergeRemote(remoteMappings)
        }
        if let remoteSaved = remote.savedForLater {
            var byId: [String: SavedMediaItem] = Dictionary(
                savedForLaterRecords.map { ($0.id, $0) },
                uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b }
            )
            var savedChanged = false
            for remoteItem in remoteSaved {
                if let localItem = byId[remoteItem.id] {
                    if remoteItem.updatedAt > localItem.updatedAt {
                        byId[remoteItem.id] = remoteItem
                        savedChanged = true
                    }
                } else {
                    byId[remoteItem.id] = remoteItem
                    savedChanged = true
                }
            }
            if savedChanged {
                savedForLaterRecords = Array(byId.values)
                persistSavedForLater()
            }
        }
        if let remoteWatchTime = remote.watchTime {
            _ = watchTime.mergeSyncPayload(remoteWatchTime)
        }
    }

    // MARK: - Tailscale / Server Reachability Banner
    func updateServerReachability(suwayomi: Bool?, seanime: Bool?) {
        guard sourceMode.allowsLocalServers else {
            unreachableServers.removeAll()
            offlineBannerDismissed = false
            return
        }
        var next = unreachableServers
        if suwayomiConfig.isConfigured, let suwayomi {
            if suwayomi { next.remove("Suwayomi") } else { next.insert("Suwayomi") }
        } else {
            next.remove("Suwayomi")
        }
        if seanimeConfig.isConfigured, let seanime {
            if seanime { next.remove("Seanime") } else { next.insert("Seanime") }
        } else {
            next.remove("Seanime")
        }
        unreachableServers = next
        if next.isEmpty {
            offlineBannerDismissed = false
        }
    }

    func reportServerError(name: String) {
        guard sourceMode.allowsLocalServers, !isEffectivelyOffline else { return }
        if unreachableServers.insert(name).inserted {
            offlineBannerDismissed = false
        }
    }

    func retryUnreachableServers() async {
        guard !isRetryingServers else { return }
        isRetryingServers = true
        defer { isRetryingServers = false }

        async let suwOk: Bool? = suwayomiConfig.isConfigured ? ((try? await suwayomi.testConnection(config: suwayomiConfig)) != nil) : nil
        async let seaOk: Bool? = seanimeConfig.isConfigured ? ((try? await seanime.testConnection(config: seanimeConfig)) != nil) : nil
        let (s, a) = await (suwOk, seaOk)
        updateServerReachability(suwayomi: s, seanime: a)
        if unreachableServers.isEmpty {
            showToast("Server connection restored")
        } else {
            showToast("Still unreachable — check Tailscale")
        }
    }

    func autoPullCloudSyncIfNeeded(minInterval: TimeInterval = 45) async {
        if Date().timeIntervalSince(lastAutoPullAt) >= minInterval {
            lastAutoPullAt = Date()
            if KomaCloudVaultService.shared.isConfigured {
                await KomaCloudVaultService.shared.syncNow(store: self, promptOnConflict: true)
            }
            let token = githubSyncToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty {
                await syncWithGitHubGist(manual: false)
            }
        }
    }

    func pushCloudSyncImmediately() async {
        if KomaCloudVaultService.shared.isConfigured {
            await KomaCloudVaultService.shared.pushOnly(store: self)
        }
        let token = githubSyncToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        cloudPushTask?.cancel()
        cloudPushTask = nil
        await syncWithGitHubGist(manual: false)
    }

    func scheduleCloudSyncPush() {
        UserDefaults.standard.set(Double(Int64(Date().timeIntervalSince1970 * 1000)), forKey: "koma_vault_local_dirty_ms")
        KomaCloudVaultService.shared.scheduleDebouncedPush(store: self)
        let token = githubSyncToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        cloudPushTask?.cancel()
        cloudPushTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await syncWithGitHubGist(manual: false)
        }
    }

    func syncWithGitHubGist(manual: Bool = false) async {
        let token = githubSyncToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            if manual { cloudSyncError = CloudSyncError.missingToken.localizedDescription }
            return
        }
        guard !isSyncingCloud else { return }
        isSyncingCloud = true
        cloudSyncError = nil
        defer { isSyncingCloud = false }

        do {
            var gistId = githubSyncGistId.trimmingCharacters(in: .whitespacesAndNewlines)
            if gistId.isEmpty {
                if let discovered = try await cloudSync.discoverGistId(token: token) {
                    gistId = discovered
                    githubSyncGistId = discovered
                } else {
                    let created = try await cloudSync.createPrivateGist(token: token, payload: buildSyncPayload())
                    githubSyncGistId = created
                    lastCloudSyncAt = Date()
                    if manual { showToast("Created private sync Gist") }
                    return
                }
            }

            if let remote = try await cloudSync.pullPayload(token: token, gistId: gistId) {
                applyRemoteSyncPayload(remote)
            }

            try await cloudSync.pushPayload(token: token, gistId: gistId, payload: buildSyncPayload())
            lastCloudSyncAt = Date()
            if manual { showToast("Synced with GitHub Gist") }
        } catch {
            cloudSyncError = error.localizedDescription
            if manual { showToast("Sync failed: \(error.localizedDescription)") }
        }
    }

    func exportSyncJSON() -> String? {
        try? cloudSync.encodePayload(buildSyncPayload())
    }

    func importSyncJSON(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let decoded = try? cloudSync.decodePayload(from: trimmed) else {
            return false
        }
        applyRemoteSyncPayload(decoded)
        scheduleCloudSyncPush()
        showToast("Imported backup successfully")
        return true
    }
}
