import SwiftUI

// MARK: - Dedicated Anime Hub
struct AnimeHubView: View {
    @EnvironmentObject var store: KomaStore
    @Binding var showSettings: Bool

    @State private var selectedStatus: TrackStatus = .current
    @State private var localSearch = ""
    @State private var showStudio = false
    @State private var showStats = false
    @State private var showAlerts = false
    @State private var showAIAssistant = false
    @State private var playerContext: AnimePlayerLaunchContext?
    @State private var isLaunchingPlayer = false
    @State private var askPlayItem: MediaItem?
    @State private var askPlayEpisode: Int = 1
    @State private var showAskPlayerDialog = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    private var continueWatching: [MediaItem] {
        store.filteredItems(status: .current, categoryOverride: .anime)
    }

    private var upcomingAnimeAirings: [ScheduleItem] {
        let now = Date()
        let base = store.schedule.filter { $0.category == .anime && $0.airingAt >= now }
        if !base.isEmpty { return Array(base.prefix(10)) }
        return Array(store.globalAnimeSchedule.filter { $0.airingAt >= now }.prefix(10))
    }

    private var libraryItems: [MediaItem] {
        let base = store.filteredItems(status: selectedStatus, categoryOverride: .anime)
        let trimmed = localSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: continueWatching.first?.coverURL ?? store.seasonalAnime.first?.coverURL,
                    accentHex: continueWatching.first?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        headerRow

                        if !continueWatching.isEmpty {
                            continueWatchingSection
                        }

                        if !store.animeRecommendations.isEmpty {
                            recommendationsSection(
                                title: "Because You Recently Watched",
                                items: store.animeRecommendations
                            )
                        }

                        if !upcomingAnimeAirings.isEmpty || !store.seasonalAnime.isEmpty {
                            airingAndTrendingSection
                        }

                        myAnimeLibrarySection
                    }
                    .padding(.bottom, 160)
                }
                .refreshable {
                    await Task { @MainActor in
                        await store.refreshAll()
                        await store.loadDiscoverIfNeeded(force: true)
                    }.value
                }

                if isLaunchingPlayer {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    ProgressView("Connecting to Seanime...")
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .komaUndoBanner()
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await store.loadDiscoverIfNeeded()
                await store.loadRecommendationsIfNeeded()
            }
            .sheet(isPresented: $showStudio) {
                KomaStudioSheet().environmentObject(store)
            }
            .sheet(isPresented: $showStats) {
                StatsDashboardSheet().environmentObject(store)
            }
            .sheet(isPresented: $showAlerts) {
                NotificationsCenterSheet().environmentObject(store)
            }
            .sheet(isPresented: $showAIAssistant) {
                KomaAIAssistantView(focusedItem: nil).environmentObject(store)
            }
            .fullScreenCover(item: $playerContext) { ctx in
                AnimePlayerView(context: ctx)
                    .environmentObject(store)
            }
            .confirmationDialog("Choose Player", isPresented: $showAskPlayerDialog, titleVisibility: .visible) {
                if let item = askPlayItem {
                    Button("Koma Player (Built-in)") {
                        Task { await openInternalHubPlayer(for: item, targetEp: askPlayEpisode) }
                    }
                    if ExternalPlayerLauncher.isInstalled(.vlc) {
                        Button("VLC") {
                            Task {
                                await store.launchExternalAnimePlayer(
                                    item: item,
                                    episodeNumber: askPlayEpisode,
                                    preferredProvider: store.seanimeDefaultProvider,
                                    dub: store.seanimePreferDub,
                                    player: .vlc
                                )
                            }
                        }
                    }
                    if ExternalPlayerLauncher.isInstalled(.infuse) {
                        Button("Infuse") {
                            Task {
                                await store.launchExternalAnimePlayer(
                                    item: item,
                                    episodeNumber: askPlayEpisode,
                                    preferredProvider: store.seanimeDefaultProvider,
                                    dub: store.seanimePreferDub,
                                    player: .infuse
                                )
                            }
                        }
                    }
                    if ExternalPlayerLauncher.isInstalled(.outplayer) {
                        Button("Outplayer") {
                            Task {
                                await store.launchExternalAnimePlayer(
                                    item: item,
                                    episodeNumber: askPlayEpisode,
                                    preferredProvider: store.seanimeDefaultProvider,
                                    dub: store.seanimePreferDub,
                                    player: .outplayer
                                )
                            }
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text("Anime")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Spacer()
            if store.isLoading {
                ProgressView().scaleEffect(0.85)
            }
            hubCircleButton(icon: "sparkles", tint: store.selectedTheme.accentColor) { showAIAssistant = true }
            hubCircleButton(icon: "chart.bar.fill", tint: .primary) { showStats = true }
            hubCircleButton(icon: "paintpalette.fill", tint: store.selectedTheme.accentColor) { showStudio = true }
            hubCircleButton(
                icon: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill",
                tint: store.notifications.hasAnyAlertActive ? store.selectedTheme.accentColor : .primary
            ) { showAlerts = true }
            hubCircleButton(icon: "gearshape.fill", tint: .primary) { showSettings = true }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            hubSectionHeader("Continue Watching", subtitle: "\(continueWatching.count) watching")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(continueWatching.prefix(15)) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            AnimeContinueCard(
                                item: item,
                                onPlay: { Task { await launchAnimePlayer(for: item) } },
                                onQuickPlus: { Task { await store.quickIncrement(item) } }
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var airingAndTrendingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            hubSectionHeader("Airing & Trending", subtitle: "Seasonal & upcoming")

            if !upcomingAnimeAirings.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(upcomingAnimeAirings.prefix(8)) { entry in
                            HStack(spacing: 10) {
                                PosterImage(urlString: entry.coverURL, cornerRadius: 10)
                                    .frame(width: 40, height: 56)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title)
                                        .font(.caption.weight(.bold))
                                        .lineLimit(1)
                                    Text(entry.episodeLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(store.selectedTheme.accentColor)
                                    Text(entry.airingAt, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(10)
                            .frame(width: 210, alignment: .leading)
                            .liquidGlass(cornerRadius: 16)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if !store.seasonalAnime.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(store.seasonalAnime.prefix(12)) { item in
                            NavigationLink(destination: MediaDetailView(item: item)) {
                                CompactPosterCard(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private var myAnimeLibrarySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("My Anime Library")
                    .font(.title3.weight(.bold))
                Spacer()
                Menu {
                    ForEach(SortOption.allCases) { option in
                        Button {
                            store.selectedSort = option
                        } label: {
                            Label(option.rawValue, systemImage: store.selectedSort == option ? "checkmark" : "")
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption.weight(.bold))
                        .frame(width: 32, height: 32)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([TrackStatus.current, .planning, .completed, .paused], id: \.self) { st in
                        let active = selectedStatus == st
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                selectedStatus = st
                            }
                        } label: {
                            Text(st.displayName(for: .anime))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    active
                                        ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                        : AnyShapeStyle(.ultraThinMaterial),
                                    in: Capsule()
                                )
                                .foregroundStyle(active ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter my anime...", text: $localSearch)
                    .textFieldStyle(.plain)
                if !localSearch.isEmpty {
                    Button { localSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .liquidGlass(cornerRadius: 16)
            .padding(.horizontal, 16)

            if libraryItems.isEmpty {
                Text("No anime in \(selectedStatus.displayName(for: .anime)).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(libraryItems) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            LibraryGridCard(item: item) {
                                Task { await store.quickIncrement(item) }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func launchAnimePlayer(for item: MediaItem) async {
        guard let mediaId = item.anilistId else {
            store.showToast("Missing AniList ID for \(item.title)")
            return
        }
        guard store.seanimeConfig.isConfigured else {
            store.showToast("Configure Seanime server in Settings to stream.")
            return
        }

        let targetEp = max(1, item.progress + 1)

        switch store.defaultAnimePlayer {
        case .koma:
            await openInternalHubPlayer(for: item, targetEp: targetEp)
        case .vlc, .infuse, .outplayer:
            isLaunchingPlayer = true
            await store.launchExternalAnimePlayer(
                item: item,
                episodeNumber: targetEp,
                preferredProvider: store.seanimeDefaultProvider,
                dub: store.seanimePreferDub,
                player: store.defaultAnimePlayer
            )
            isLaunchingPlayer = false
        case .ask:
            askPlayItem = item
            askPlayEpisode = targetEp
            showAskPlayerDialog = true
        }
    }

    private func openInternalHubPlayer(for item: MediaItem, targetEp: Int) async {
        guard let mediaId = item.anilistId else { return }
        isLaunchingPlayer = true
        defer { isLaunchingPlayer = false }

        await store.loadSeanimeProvidersIfNeeded()
        let fallbackResult = try? await store.seanime.fetchEpisodesWithFallback(
            config: store.seanimeConfig,
            anilistId: mediaId,
            preferredProvider: store.seanimeDefaultProvider,
            allProviders: store.seanimeProviders,
            dub: store.seanimePreferDub
        )

        let chosenProvider = fallbackResult?.providerId ?? store.seanimeDefaultProvider
        let episodes = (fallbackResult?.episodes.isEmpty == false)
            ? fallbackResult!.episodes
            : [SeanimeEpisode(number: targetEp, title: nil, image: nil, description: nil)]

        let resolvedEp = episodes.contains(where: { $0.number == targetEp })
            ? targetEp
            : (episodes.first?.number ?? targetEp)

        playerContext = AnimePlayerLaunchContext(
            item: item,
            episodes: episodes,
            initialEpisodeNumber: resolvedEp,
            initialProvider: chosenProvider,
            initialDub: store.seanimePreferDub,
            providers: store.seanimeProviders
        )
    }
}

// MARK: - Dedicated Manga & Manhwa Hub
struct MangaHubView: View {
    @EnvironmentObject var store: KomaStore
    @Binding var showSettings: Bool

    @State private var selectedStatus: TrackStatus = .current
    @State private var localSearch = ""
    @State private var showStudio = false
    @State private var showStats = false
    @State private var showDownloads = false
    @State private var showAIAssistant = false
    @State private var readerContext: ReaderLaunchContext?
    @State private var selectedDropItem: MediaItem?
    @State private var isLaunchingReader = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    private var continueReading: [MediaItem] {
        store.filteredItems(status: .current, categoryOverride: .manga)
    }

    private var libraryItems: [MediaItem] {
        let base = store.filteredItems(status: selectedStatus, categoryOverride: .manga)
        let trimmed = localSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: continueReading.first?.coverURL ?? store.trendingManga.first?.coverURL,
                    accentHex: continueReading.first?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        headerRow

                        if !continueReading.isEmpty {
                            continueReadingSection
                        }

                        if !store.mangaRecommendations.isEmpty {
                            recommendationsSection(
                                title: "Because You Recently Read",
                                items: store.mangaRecommendations
                            )
                        }

                        if !store.filteredMangaDrops.isEmpty || !store.displayedTrendingManga.isEmpty {
                            dropsAndTrendingSection
                        }

                        myMangaLibrarySection
                    }
                    .padding(.bottom, 160)
                }
                .refreshable {
                    await Task { @MainActor in
                        await store.refreshAll()
                        await store.loadDiscoverIfNeeded(force: true)
                    }.value
                }

                if isLaunchingReader {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    ProgressView("Opening reader...")
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .komaUndoBanner()
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await store.loadDiscoverIfNeeded()
                await store.loadRecommendationsIfNeeded()
            }
            .navigationDestination(item: $selectedDropItem) { item in
                MediaDetailView(item: item)
            }
            .sheet(isPresented: $showStudio) {
                KomaStudioSheet().environmentObject(store)
            }
            .sheet(isPresented: $showStats) {
                StatsDashboardSheet().environmentObject(store)
            }
            .sheet(isPresented: $showDownloads) {
                DownloadsSheet().environmentObject(store)
            }
            .sheet(isPresented: $showAIAssistant) {
                KomaAIAssistantView(focusedItem: nil).environmentObject(store)
            }
            .fullScreenCover(item: $readerContext) { ctx in
                MangaReaderView(context: ctx)
                    .environmentObject(store)
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text("Manga")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Spacer()
            if store.isLoading {
                ProgressView().scaleEffect(0.85)
            }
            hubCircleButton(icon: "sparkles", tint: store.selectedTheme.accentColor) { showAIAssistant = true }
            hubCircleButton(
                icon: "arrow.down.circle.fill",
                tint: (!store.offlineChapters.downloadedChapters.isEmpty || store.offlineChapters.pendingSyncCount > 0)
                    ? store.selectedTheme.accentColor
                    : .primary
            ) { showDownloads = true }
            hubCircleButton(icon: "sparkles", tint: store.selectedTheme.accentColor) { showAIAssistant = true }
            hubCircleButton(icon: "chart.bar.fill", tint: .primary) { showStats = true }
            hubCircleButton(icon: "paintpalette.fill", tint: store.selectedTheme.accentColor) { showStudio = true }
            hubCircleButton(icon: "gearshape.fill", tint: .primary) { showSettings = true }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var continueReadingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            hubSectionHeader("Continue Reading", subtitle: "\(continueReading.count) reading")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(continueReading.prefix(15)) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            MangaContinueCard(
                                item: item,
                                onRead: { Task { await launchMangaReader(for: item) } },
                                onQuickPlus: { Task { await store.quickIncrement(item) } }
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var dropsAndTrendingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            hubSectionHeader("Latest Drops & Trending", subtitle: "MangaDex & AniList")

            if !store.filteredMangaDrops.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.filteredMangaDrops.prefix(8)) { drop in
                            Button {
                                Task {
                                    if let alId = drop.anilistId,
                                       let fetched = await store.fetchAniListItem(id: alId) {
                                        selectedDropItem = fetched
                                    } else {
                                        WatchReadLauncher.openMangaDrop(drop)
                                    }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    PosterImage(urlString: drop.coverURL, cornerRadius: 10)
                                        .frame(width: 40, height: 56)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(drop.title)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(drop.chapterLabel)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                        Text(drop.publishedAt, style: .relative)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(10)
                                .frame(width: 220, alignment: .leading)
                                .liquidGlass(cornerRadius: 16)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if !store.displayedTrendingManga.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(store.displayedTrendingManga.prefix(12)) { item in
                            NavigationLink(destination: MediaDetailView(item: item)) {
                                CompactPosterCard(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private var myMangaLibrarySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("My Manga Library")
                    .font(.title3.weight(.bold))
                Spacer()
                Menu {
                    ForEach(SortOption.allCases) { option in
                        Button {
                            store.selectedSort = option
                        } label: {
                            Label(option.rawValue, systemImage: store.selectedSort == option ? "checkmark" : "")
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption.weight(.bold))
                        .frame(width: 32, height: 32)
                        .background(.ultraThinMaterial, in: Circle())
                        .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 16)

            // Manga / Manhwa / Manhua / Light Novels Sub-filter
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MangaSubFilter.allCases) { sub in
                        let isSub = store.selectedMangaSubFilter == sub
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                store.selectedMangaSubFilter = sub
                            }
                        } label: {
                            Text(sub.rawValue)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(isSub ? store.selectedTheme.accentColor.opacity(0.9) : Color.primary.opacity(0.08))
                                )
                                .foregroundStyle(isSub ? .white : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            // Status filter
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([TrackStatus.current, .planning, .completed, .paused], id: \.self) { st in
                        let active = selectedStatus == st
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                selectedStatus = st
                            }
                        } label: {
                            Text(st.displayName(for: .manga))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    active
                                        ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                        : AnyShapeStyle(.ultraThinMaterial),
                                    in: Capsule()
                                )
                                .foregroundStyle(active ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter my manga...", text: $localSearch)
                    .textFieldStyle(.plain)
                if !localSearch.isEmpty {
                    Button { localSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .liquidGlass(cornerRadius: 16)
            .padding(.horizontal, 16)

            if libraryItems.isEmpty {
                Text("No manga in \(selectedStatus.displayName(for: .manga)).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(libraryItems) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            LibraryGridCard(item: item) {
                                Task { await store.quickIncrement(item) }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func launchMangaReader(for item: MediaItem) async {
        // 1. Check offline downloaded chapters first
        let offline = store.offlineChapters.chapters(for: item.id)
        if !offline.isEmpty && !store.suwayomiConfig.isConfigured {
            let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
            let targetIdx = asc.firstIndex(where: { $0.chapterNumber > Double(item.progress) && !$0.isRead }) ?? 0
            readerContext = ReaderLaunchContext(item: item, chapters: asc, initialIndex: targetIdx)
            return
        }

        // 2. Try Suwayomi if configured
        if store.suwayomiConfig.isConfigured {
            isLaunchingReader = true
            defer { isLaunchingReader = false }

            do {
                let mangaId: Int
                if let saved = store.suwayomiMangaId(for: item.id) {
                    mangaId = saved
                } else {
                    let matches = try await store.searchSuwayomiManga(query: item.title)
                    guard let best = matches.first else {
                        if !offline.isEmpty {
                            let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
                            readerContext = ReaderLaunchContext(item: item, chapters: asc, initialIndex: 0)
                            return
                        }
                        store.showToast("No match in Suwayomi. Open detail to match manually.")
                        return
                    }
                    mangaId = best.id
                    store.saveSuwayomiMangaId(best.id, for: item.id)
                }

                let chapters = try await store.suwayomi.fetchChapters(
                    config: store.suwayomiConfig,
                    mangaId: mangaId,
                    refreshOnline: false
                )
                let asc = chapters.sorted {
                    if $0.chapterNumber != $1.chapterNumber {
                        return $0.chapterNumber < $1.chapterNumber
                    }
                    return $0.id < $1.id
                }
                if !asc.isEmpty {
                    let targetIdx = asc.firstIndex(where: { $0.chapterNumber > Double(item.progress) && !$0.isRead }) ?? 0
                    readerContext = ReaderLaunchContext(item: item, chapters: asc, initialIndex: targetIdx)
                    return
                }
            } catch {
                if !offline.isEmpty {
                    let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
                    readerContext = ReaderLaunchContext(item: item, chapters: asc, initialIndex: 0)
                    return
                }
                store.showToast("Couldn't reach Suwayomi: \(error.localizedDescription)")
                return
            }
        }

        if !offline.isEmpty {
            let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
            readerContext = ReaderLaunchContext(item: item, chapters: asc, initialIndex: 0)
        } else {
            store.showToast("Configure Suwayomi server in Settings to read.")
        }
    }
}

// MARK: - Shared Hub Components
private func hubCircleButton(icon: String, tint: Color, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: icon)
            .font(.subheadline.weight(.semibold))
            .frame(width: 36, height: 36)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
            .foregroundStyle(tint)
    }
    .buttonStyle(.plain)
}

private func hubSectionHeader(_ title: String, subtitle: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
        Text(title)
            .font(.title3.weight(.bold))
        Spacer()
        Text(subtitle)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 16)
}

@ViewBuilder
private func recommendationsSection(title: String, items: [RecommendedMediaItem]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
        hubSectionHeader(title, subtitle: "Personalized")
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(items) { rec in
                    NavigationLink(destination: MediaDetailView(item: rec.item)) {
                        RecommendationCard(rec: rec)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

private struct RecommendationCard: View {
    let rec: RecommendedMediaItem
    @EnvironmentObject var store: KomaStore

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topLeading) {
                PosterImage(urlString: rec.item.coverURL, cornerRadius: 16)
                    .frame(width: 136, height: 194)

                Text(rec.item.badgeText)
                    .font(.system(size: 9, weight: .heavy))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
                    .padding(8)
            }

            Text(rec.item.title)
                .font(.caption.weight(.bold))
                .lineLimit(2)
                .frame(width: 136, alignment: .leading)
                .foregroundStyle(.primary)

            Text(rec.reason)
                .font(.caption2.weight(.medium))
                .foregroundStyle(store.selectedTheme.accentColor)
                .lineLimit(2)
                .frame(width: 136, alignment: .leading)
        }
    }
}

private struct AnimeContinueCard: View {
    let item: MediaItem
    let onPlay: () -> Void
    let onQuickPlus: () -> Void
    @EnvironmentObject var store: KomaStore

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PosterImage(urlString: item.bannerURL ?? item.coverURL, cornerRadius: 24)
                .frame(width: 300, height: 192)

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.45), Color.black.opacity(0.9)],
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(item.badgeText)
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                    Spacer()
                    Button(action: onPlay) {
                        Label("Play Ep. \(max(1, item.progress + 1))", systemImage: "play.fill")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(store.selectedTheme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(item.progressText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    Spacer()
                    Button(action: onQuickPlus) {
                        Text("+1 Ep")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.9))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                ProgressView(value: item.progressFraction)
                    .tint(store.selectedTheme.accentColor)
            }
            .padding(14)
        }
        .frame(width: 300, height: 192)
        .shadow(color: .black.opacity(0.28), radius: 14, x: 0, y: 8)
    }
}

private struct MangaContinueCard: View {
    let item: MediaItem
    let onRead: () -> Void
    let onQuickPlus: () -> Void
    @EnvironmentObject var store: KomaStore

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PosterImage(urlString: item.bannerURL ?? item.coverURL, cornerRadius: 24)
                .frame(width: 300, height: 192)

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.45), Color.black.opacity(0.9)],
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(item.badgeText)
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                    Spacer()
                    Button(action: onRead) {
                        Label("Read Ch. \(max(1, item.progress + 1))", systemImage: "book.fill")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(store.selectedTheme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(item.progressText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    Spacer()
                    Button(action: onQuickPlus) {
                        Text("+1 Ch")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.9))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                ProgressView(value: item.progressFraction)
                    .tint(store.selectedTheme.accentColor)
            }
            .padding(14)
        }
        .frame(width: 300, height: 192)
        .shadow(color: .black.opacity(0.28), radius: 14, x: 0, y: 8)
    }
}
