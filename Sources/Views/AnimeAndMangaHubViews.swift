import SwiftUI
import UIKit

// MARK: - Dedicated Anime Hub (Editorial Showcase + Local Watch Memory + 120Hz Rails)
struct AnimeHubView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var showSettings: Bool

    @State private var selectedStatus: TrackStatus = .current
    @State private var localSearch = ""
    @State private var showStudio = false
    @State private var showStats = false
    @State private var showAlerts = false
    @State private var showAIAssistant = false
    @State private var hubFilter = AniListSearchFilter()
    @State private var showFilterSheet = false
    @State private var playerContext: AnimePlayerLaunchContext?
    @State private var detailToOpen: MediaItem?
    @State private var isLaunchingPlayer = false

    @State private var askPlayItem: MediaItem?
    @State private var askPlayEpisode: Int = 1
    @State private var askPlayProvider: String = ""
    @State private var askPlayDub: Bool = false
    @State private var showAskPlayerDialog = false
    @State private var containerWidth: CGFloat = 390

    private var gridColumns: [GridItem] {
        KomaLayout.adaptivePosterColumns(for: containerWidth)
    }

    private var continueWatching: [MergedContinueWatchingItem] {
        store.mergedContinueWatchingAnime
    }

    private var featuredAnimeEntry: MergedContinueWatchingItem? {
        continueWatching.first
    }

    private var fallbackHeroAnime: MediaItem? {
        store.displayedSeasonalAnime.first ?? store.displayedAnimeRecommendations.first?.item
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
                    imageURL: featuredAnimeEntry?.item.coverURL ?? fallbackHeroAnime?.coverURL,
                    accentHex: featuredAnimeEntry?.item.accentHex ?? fallbackHeroAnime?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        headerRow

                        MediaFilterBar(
                            filter: $hubFilter,
                            category: .anime,
                            showFilterSheet: $showFilterSheet,
                            onFilterChanged: {
                                Task { await store.loadFilteredHubBrowse(category: .anime, filter: hubFilter) }
                            }
                        )

                        if hubFilter.isActive {
                            filteredAnimeBrowseSection
                        }

                        // Editorial Hero Showcase
                        if let featured = featuredAnimeEntry {
                            KomaHeroBanner(
                                item: featured.item,
                                eyebrow: featured.localRecord != nil ? "Continue Watching" : "Up Next",
                                primaryLabel: featured.heroCTALabel,
                                primaryIcon: "play.fill",
                                subtitleInfo: featured.subtitleText,
                                onPrimaryAction: {
                                    Task { await launchMergedAnime(featured) }
                                },
                                onOpenDetail: {
                                    detailToOpen = featured.item
                                }
                            )
                        } else if let hero = fallbackHeroAnime {
                            KomaHeroBanner(
                                item: hero,
                                eyebrow: "Trending This Season",
                                primaryLabel: "Watch Ep. 1",
                                primaryIcon: "play.fill",
                                subtitleInfo: nil,
                                onPrimaryAction: {
                                    Task { await launchAnimePlayer(for: hero, episodeOverride: 1) }
                                },
                                onOpenDetail: {
                                    detailToOpen = hero
                                }
                            )
                        }

                        // Continue Watching Rail (Local Watch Memory + AniList CURRENT)
                        if !continueWatching.isEmpty {
                            continueWatchingSection
                        }

                        // Personalized Recommendations Rail
                        if !store.displayedAnimeRecommendations.isEmpty {
                            recommendationsSection(
                                title: "Because You Watched",
                                items: store.displayedAnimeRecommendations
                            )
                        } else if store.isLoadingRecommendations {
                            VStack(alignment: .leading, spacing: 12) {
                                KomaSectionHeader(title: "Because You Watched", subtitle: "Curating...")
                                KomaSkeletonPosterRail()
                            }
                        }

                        // Airing & Seasonal Trending
                        if !upcomingAnimeAirings.isEmpty || !store.displayedSeasonalAnime.isEmpty || store.isLoadingDiscover {
                            airingAndTrendingSection
                        }

                        // My Anime Library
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
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { containerWidth = geo.size.width }
                            .onChange(of: geo.size.width) { _, w in containerWidth = w }
                    }
                )

                if isLaunchingPlayer {
                    Color.black.opacity(0.38).ignoresSafeArea()
                    ProgressView("Connecting to Seanime...")
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .komaUndoBanner()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $detailToOpen) { item in
                MediaDetailView(item: item)
            }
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
            .sheet(isPresented: $showFilterSheet) {
                MediaFilterSheet(filter: $hubFilter, category: .anime) {
                    Task { await store.loadFilteredHubBrowse(category: .anime, filter: hubFilter) }
                }
                .environmentObject(store)
            }
            .fullScreenCover(item: $playerContext) { ctx in
                AnimePlayerView(context: ctx)
                    .environmentObject(store)
            }
            .confirmationDialog("Choose Player", isPresented: $showAskPlayerDialog, titleVisibility: .visible) {
                if let item = askPlayItem {
                    Button("Koma Player (Built-in)") {
                        Task {
                            await openInternalHubPlayer(
                                for: item,
                                targetEp: askPlayEpisode,
                                preferredProvider: askPlayProvider,
                                dub: askPlayDub
                            )
                        }
                    }
                    if ExternalPlayerLauncher.isInstalled(.vlc) {
                        Button("VLC") {
                            Task {
                                await store.launchExternalAnimePlayer(
                                    item: item,
                                    episodeNumber: askPlayEpisode,
                                    preferredProvider: askPlayProvider,
                                    dub: askPlayDub,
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
                                    preferredProvider: askPlayProvider,
                                    dub: askPlayDub,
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
                                    preferredProvider: askPlayProvider,
                                    dub: askPlayDub,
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
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("Anime")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                if store.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                hubCircleButton(icon: "sparkles", tint: store.selectedTheme.accentColor) { showAIAssistant = true }
                Menu {
                    Button { showStats = true } label: { Label("Your Stats", systemImage: "chart.bar.fill") }
                    Button { showStudio = true } label: { Label("Themes & Tools", systemImage: "paintpalette.fill") }
                    Button { showAlerts = true } label: {
                        Label("Alerts & Reminders", systemImage: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(.primary)
                }
                hubCircleButton(icon: "gearshape.fill", tint: .primary) { showSettings = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var filteredAnimeBrowseSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                KomaSectionHeader(title: "Filtered Anime", subtitle: "\(store.filteredBrowseAnime.count) results")
                Button("Reset") {
                    hubFilter.reset()
                    store.filteredBrowseAnime = []
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(store.selectedTheme.accentColor)
                .padding(.trailing, 16)
            }

            if store.isLoadingFilteredBrowse && store.filteredBrowseAnime.isEmpty {
                KomaSkeletonPosterRail()
            } else if store.filteredBrowseAnime.isEmpty {
                Text("No anime matched your active filters.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(store.filteredBrowseAnime) { item in
                        NavigationLink(destination: MediaDetailView(
                            item: item,
                            preferDubOverride: hubFilter.audioMode == .dub ? true : nil
                        )) {
                            KomaPosterCard(item: item, width: 162)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KomaSectionHeader(
                title: "Continue Watching",
                subtitle: "\(continueWatching.count) active"
            )

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(continueWatching.prefix(20)) { entry in
                        KomaContinueCard(
                            title: entry.item.title,
                            badgeText: entry.localRecord?.prefersDub == true ? "ANIME · DUB" : entry.item.badgeText,
                            imageURL: entry.item.bannerURL ?? entry.item.coverURL,
                            progressSubtitle: entry.subtitleText,
                            ctaText: entry.ctaText,
                            ctaIcon: "play.fill",
                            progressFraction: entry.progressFraction,
                            onPrimaryTap: {
                                Task { await launchMergedAnime(entry) }
                            },
                            onOpenDetail: {
                                detailToOpen = entry.item
                            },
                            onQuickPlus: entry.item.isInLibrary ? {
                                Task { await store.quickIncrement(entry.item) }
                            } : nil
                        )
                        .contextMenu {
                            Button {
                                detailToOpen = entry.item
                            } label: {
                                Label("Open Details", systemImage: "info.circle")
                            }

                            if entry.item.isInLibrary {
                                Button {
                                    Task { await store.quickIncrement(entry.item) }
                                } label: {
                                    Label("+1 Episode on AniList", systemImage: "plus.circle")
                                }
                            }

                            if let rec = entry.localRecord, rec.hasResumableLastEpisode {
                                Button {
                                    store.watchHistory.resetTimestamp(anilistId: entry.anilistId)
                                    store.showToast("Reset timestamp for \(entry.item.title)")
                                } label: {
                                    Label("Reset Timestamp", systemImage: "arrow.counterclockwise")
                                }
                            }

                            if entry.localRecord != nil {
                                Button(role: .destructive) {
                                    store.watchHistory.removeRecord(anilistId: entry.anilistId)
                                    store.showToast("Removed from local watch history")
                                } label: {
                                    Label("Remove from Local History", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var airingAndTrendingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KomaSectionHeader(title: "Airing & Seasonal", subtitle: "Live schedule")

            if !upcomingAnimeAirings.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(upcomingAnimeAirings.prefix(10)) { entry in
                            Button {
                                Task {
                                    if let alId = entry.anilistId,
                                       let fetched = await store.fetchAniListItem(id: alId) {
                                        detailToOpen = fetched
                                    }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    PosterImage(urlString: entry.coverURL, cornerRadius: 9)
                                        .frame(width: 42, height: 58)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(entry.episodeLabel)
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                        Text(entry.airingAt, style: .relative)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(9)
                                .frame(width: 214, alignment: .leading)
                                .komaEditorialCard(cornerRadius: 14)
                            }
                            .buttonStyle(KomaPressStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if store.isLoadingDiscover && store.displayedSeasonalAnime.isEmpty {
                KomaSkeletonPosterRail()
            } else if !store.displayedSeasonalAnime.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(store.displayedSeasonalAnime.prefix(14)) { item in
                            NavigationLink(destination: MediaDetailView(item: item)) {
                                KomaPosterCard(item: item)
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
                    .font(.system(size: 20, weight: .bold, design: .rounded))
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
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(store.selectedSort.rawValue)
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .komaEditorialCard(cornerRadius: 999)
                    .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([TrackStatus.current, .planning, .completed, .paused], id: \.self) { st in
                        let active = selectedStatus == st
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.18)) {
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
                                        : AnyShapeStyle(Color.primary.opacity(0.07)),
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
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("Search my anime...", text: $localSearch)
                    .textFieldStyle(.plain)
                if !localSearch.isEmpty {
                    Button { localSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(11)
            .komaEditorialCard(cornerRadius: 14)
            .padding(.horizontal, 16)

            if libraryItems.isEmpty {
                Text("No anime in \(selectedStatus.displayName(for: .anime)).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(libraryItems) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            KomaLibraryCell(item: item) {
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

    private func launchMergedAnime(_ entry: MergedContinueWatchingItem) async {
        let savedDub = entry.localRecord?.prefersDub
        let savedProv = entry.localRecord?.preferredProvider
        await launchAnimePlayer(
            for: entry.item,
            episodeOverride: entry.targetEpisodeNumber,
            dubOverride: savedDub,
            providerOverride: savedProv
        )
    }

    private func launchAnimePlayer(
        for item: MediaItem,
        episodeOverride: Int? = nil,
        dubOverride: Bool? = nil,
        providerOverride: String? = nil
    ) async {
        guard item.anilistId != nil else {
            store.showToast("Missing AniList ID for \(item.title)")
            return
        }
        guard store.seanimeConfig.isConfigured else {
            store.showToast("Configure Seanime server in Settings to stream.")
            return
        }

        let localRec = store.watchHistory.record(for: item.anilistId)
        let pinned = store.sourceMappings.animeMapping(for: item)
        let targetEp = episodeOverride ?? localRec?.nextTargetEpisodeNumber ?? pinned?.lastEpisodeNumber ?? max(1, item.progress + 1)
        let chosenDub = dubOverride ?? pinned?.preferDub ?? localRec?.prefersDub ?? store.seanimePreferDub
        let chosenProv = providerOverride ?? pinned?.providerId ?? localRec?.preferredProvider ?? store.seanimeDefaultProvider

        switch store.defaultAnimePlayer {
        case .koma:
            await openInternalHubPlayer(
                for: item,
                targetEp: targetEp,
                preferredProvider: chosenProv,
                dub: chosenDub
            )
        case .vlc, .infuse, .outplayer:
            isLaunchingPlayer = true
            defer { isLaunchingPlayer = false }
            await store.launchExternalAnimePlayer(
                item: item,
                episodeNumber: targetEp,
                preferredProvider: chosenProv,
                dub: chosenDub,
                player: store.defaultAnimePlayer
            )
        case .ask:
            askPlayItem = item
            askPlayEpisode = targetEp
            askPlayProvider = chosenProv
            askPlayDub = chosenDub
            showAskPlayerDialog = true
        }
    }

    private func openInternalHubPlayer(
        for item: MediaItem,
        targetEp: Int,
        preferredProvider: String,
        dub: Bool
    ) async {
        guard let mediaId = item.anilistId else { return }
        isLaunchingPlayer = true
        defer { isLaunchingPlayer = false }

        await store.loadSeanimeProvidersIfNeeded()
        let fallbackResult = try? await store.seanime.fetchEpisodesWithFallback(
            config: store.seanimeConfig,
            anilistId: mediaId,
            preferredProvider: preferredProvider.isEmpty ? store.seanimeDefaultProvider : preferredProvider,
            allProviders: store.seanimeProviders,
            dub: dub,
            includeNsfw: store.showNSFWContent,
            priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
            excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
        )

        let resolvedProvider = fallbackResult?.providerId ?? (preferredProvider.isEmpty ? store.seanimeDefaultProvider : preferredProvider)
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
            initialProvider: resolvedProvider,
            initialDub: dub,
            providers: store.seanimeProviders
        )
    }
}

// MARK: - Dedicated Manga & Manhwa Hub (Editorial Showcase + 120Hz Rails)
struct MangaHubView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var showSettings: Bool

    @State private var selectedStatus: TrackStatus = .current
    @State private var localSearch = ""
    @State private var showStudio = false
    @State private var showStats = false
    @State private var showDownloads = false
    @State private var showAIAssistant = false
    @State private var hubFilter = AniListSearchFilter()
    @State private var showFilterSheet = false
    @State private var readerContext: ReaderLaunchContext?
    @State private var detailToOpen: MediaItem?
    @State private var isLaunchingReader = false
    @State private var containerWidth: CGFloat = 390

    private var gridColumns: [GridItem] {
        KomaLayout.adaptivePosterColumns(for: containerWidth)
    }

    private var continueReading: [MediaItem] {
        store.filteredItems(status: .current, categoryOverride: .manga)
    }

    private var featuredManga: MediaItem? {
        continueReading.first ?? store.displayedTrendingManga.first ?? store.displayedMangaRecommendations.first?.item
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
                    imageURL: featuredManga?.coverURL,
                    accentHex: featuredManga?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        headerRow

                        MediaFilterBar(
                            filter: $hubFilter,
                            category: .manga,
                            showFilterSheet: $showFilterSheet,
                            onFilterChanged: {
                                Task { await store.loadFilteredHubBrowse(category: .manga, filter: hubFilter) }
                            }
                        )

                        if hubFilter.isActive {
                            filteredMangaBrowseSection
                        }

                        if let hero = featuredManga {
                            let isCurrent = hero.status == .current
                            let targetCh = max(1, hero.progress + 1)
                            KomaHeroBanner(
                                item: hero,
                                eyebrow: isCurrent ? "Continue Reading" : "Trending Manga & Manhwa",
                                primaryLabel: isCurrent ? "Continue Ch. \(targetCh)" : "Read Ch. 1",
                                primaryIcon: "book.fill",
                                subtitleInfo: isCurrent ? hero.progressText : nil,
                                onPrimaryAction: {
                                    Task { await launchMangaReader(for: hero) }
                                },
                                onOpenDetail: {
                                    detailToOpen = hero
                                }
                            )
                        }

                        if !continueReading.isEmpty {
                            continueReadingSection
                        }

                        if !store.displayedMangaRecommendations.isEmpty {
                            recommendationsSection(
                                title: "Because You Read",
                                items: store.displayedMangaRecommendations
                            )
                        } else if store.isLoadingRecommendations {
                            VStack(alignment: .leading, spacing: 12) {
                                KomaSectionHeader(title: "Because You Read", subtitle: "Curating...")
                                KomaSkeletonPosterRail()
                            }
                        }

                        if !store.filteredMangaDrops.isEmpty || !store.displayedTrendingManga.isEmpty || store.isLoadingDiscover {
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
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { containerWidth = geo.size.width }
                            .onChange(of: geo.size.width) { _, w in containerWidth = w }
                    }
                )

                if isLaunchingReader {
                    Color.black.opacity(0.38).ignoresSafeArea()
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
            .navigationDestination(item: $detailToOpen) { item in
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
            .sheet(isPresented: $showFilterSheet) {
                MediaFilterSheet(filter: $hubFilter, category: .manga) {
                    Task { await store.loadFilteredHubBrowse(category: .manga, filter: hubFilter) }
                }
                .environmentObject(store)
            }
            .fullScreenCover(item: $readerContext) { ctx in
                MangaReaderView(context: ctx)
                    .environmentObject(store)
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("Manga")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                if store.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                hubCircleButton(icon: "sparkles", tint: store.selectedTheme.accentColor) { showAIAssistant = true }
                Menu {
                    Button { showDownloads = true } label: { Label("Offline Manga Chapters", systemImage: "arrow.down.circle.fill") }
                    Button { showStats = true } label: { Label("Your Stats", systemImage: "chart.bar.fill") }
                    Button { showStudio = true } label: { Label("Themes & Tools", systemImage: "paintpalette.fill") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(.primary)
                }
                hubCircleButton(icon: "gearshape.fill", tint: .primary) { showSettings = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var continueReadingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KomaSectionHeader(title: "Continue Reading", subtitle: "\(continueReading.count) reading")

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(continueReading.prefix(20)) { item in
                        let offlineCount = store.offlineChapters.chapters(for: item.id).count
                        let subLabel = offlineCount > 0
                            ? "\(item.progressText) • \(offlineCount) offline"
                            : item.progressText

                        KomaContinueCard(
                            title: item.title,
                            badgeText: item.badgeText,
                            imageURL: item.bannerURL ?? item.coverURL,
                            progressSubtitle: subLabel,
                            ctaText: "Ch. \(max(1, item.progress + 1))",
                            ctaIcon: "book.fill",
                            progressFraction: item.progressFraction,
                            onPrimaryTap: {
                                Task { await launchMangaReader(for: item) }
                            },
                            onOpenDetail: {
                                detailToOpen = item
                            },
                            onQuickPlus: {
                                Task { await store.quickIncrement(item) }
                            }
                        )
                        .contextMenu {
                            Button {
                                detailToOpen = item
                            } label: {
                                Label("Open Details", systemImage: "info.circle")
                            }
                            Button {
                                Task { await store.quickIncrement(item) }
                            } label: {
                                Label("+1 Chapter on AniList", systemImage: "plus.circle")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var filteredMangaBrowseSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                KomaSectionHeader(title: "Filtered Manga & Manhwa", subtitle: "\(store.filteredBrowseManga.count) results")
                Button("Reset") {
                    hubFilter.reset()
                    store.filteredBrowseManga = []
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(store.selectedTheme.accentColor)
                .padding(.trailing, 16)
            }

            if store.isLoadingFilteredBrowse && store.filteredBrowseManga.isEmpty {
                KomaSkeletonPosterRail()
            } else if store.filteredBrowseManga.isEmpty {
                Text("No manga matched your active filters.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(store.filteredBrowseManga) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            KomaPosterCard(item: item, width: 162)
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
            KomaSectionHeader(title: "Latest Drops & Trending", subtitle: "MangaDex & AniList")

            if !store.filteredMangaDrops.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(store.filteredMangaDrops.prefix(10)) { drop in
                            Button {
                                Task {
                                    if let alId = drop.anilistId,
                                       let fetched = await store.fetchAniListItem(id: alId) {
                                        detailToOpen = fetched
                                    } else {
                                        WatchReadLauncher.openMangaDrop(drop)
                                    }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    PosterImage(urlString: drop.coverURL, cornerRadius: 9)
                                        .frame(width: 42, height: 58)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(drop.title)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(drop.chapterLabel)
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                        Text(drop.publishedAt, style: .relative)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(9)
                                .frame(width: 220, alignment: .leading)
                                .komaEditorialCard(cornerRadius: 14)
                            }
                            .buttonStyle(KomaPressStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if store.isLoadingDiscover && store.displayedTrendingManga.isEmpty {
                KomaSkeletonPosterRail()
            } else if !store.displayedTrendingManga.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(store.displayedTrendingManga.prefix(14)) { item in
                            NavigationLink(destination: MediaDetailView(item: item)) {
                                KomaPosterCard(item: item)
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
                    .font(.system(size: 20, weight: .bold, design: .rounded))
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
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(store.selectedSort.rawValue)
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .komaEditorialCard(cornerRadius: 999)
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
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.18)) {
                                store.selectedMangaSubFilter = sub
                            }
                        } label: {
                            Text(sub.rawValue)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(isSub ? store.selectedTheme.accentColor : Color.primary.opacity(0.07))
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
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.18)) {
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
                                        : AnyShapeStyle(Color.primary.opacity(0.07)),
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
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("Search my manga & manhwa...", text: $localSearch)
                    .textFieldStyle(.plain)
                if !localSearch.isEmpty {
                    Button { localSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(11)
            .komaEditorialCard(cornerRadius: 14)
            .padding(.horizontal, 16)

            if libraryItems.isEmpty {
                Text("No titles in \(selectedStatus.displayName(for: .manga)).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(libraryItems) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            KomaLibraryCell(item: item) {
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
        let offline = store.offlineChapters.chapters(for: item.id)
        if !offline.isEmpty && !store.suwayomiConfig.isConfigured {
            let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
            let targetIdx = asc.firstIndex(where: { $0.chapterNumber > Double(item.progress) && !$0.isRead }) ?? 0
            readerContext = ReaderLaunchContext(item: item, chapters: asc, initialIndex: targetIdx)
            return
        }

        if store.suwayomiConfig.isConfigured {
            isLaunchingReader = true
            defer { isLaunchingReader = false }

            do {
                let mangaId: Int
                let pinned = store.sourceMappings.mangaMapping(for: item)
                if let pinned {
                    mangaId = pinned.suwayomiMangaId
                } else if let saved = store.suwayomiMangaId(for: item.id) {
                    mangaId = saved
                } else {
                    let altTitles = ([item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
                    let matches = try await store.searchSuwayomiManga(query: item.title, alternativeQueries: altTitles)
                    guard let best = matches.first else {
                        if !offline.isEmpty {
                            let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
                            readerContext = ReaderLaunchContext(item: item, chapters: asc, initialIndex: 0)
                            return
                        }
                        store.showToast("No match in Suwayomi. Open Details to match manually.")
                        return
                    }
                    mangaId = best.id
                    store.saveSuwayomiMangaId(best.id, for: item.id)
                    store.sourceMappings.pinMangaSource(
                        for: item,
                        sourceId: best.sourceId ?? "suwayomi",
                        sourceName: best.sourceName ?? "Suwayomi",
                        suwayomiMangaId: best.id,
                        mangaTitle: best.title
                    )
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
                    let targetIdx: Int
                    let initialPage: Int
                    if let pinned,
                       let chId = pinned.lastChapterId,
                       let pinnedIdx = asc.firstIndex(where: { $0.id == chId }) {
                        targetIdx = pinnedIdx
                        initialPage = pinned.lastPageIndex
                    } else {
                        targetIdx = asc.firstIndex(where: { $0.chapterNumber > Double(item.progress) && !$0.isRead }) ?? 0
                        initialPage = 0
                    }
                    readerContext = ReaderLaunchContext(
                        item: item,
                        chapters: asc,
                        initialIndex: targetIdx,
                        initialPageIndex: initialPage
                    )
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

// MARK: - Shared Hub Helpers
private func hubCircleButton(icon: String, tint: Color, action: @escaping () -> Void) -> some View {
    Button {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        action()
    } label: {
        Image(systemName: icon)
            .font(.subheadline.weight(.semibold))
            .frame(width: 36, height: 36)
            .komaEditorialCard(cornerRadius: 999)
            .foregroundStyle(tint)
    }
    .buttonStyle(KomaPressStyle())
}

@ViewBuilder
private func recommendationsSection(title: String, items: [RecommendedMediaItem]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
        KomaSectionHeader(title: title, subtitle: "Personalized")
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(items) { rec in
                    NavigationLink(destination: MediaDetailView(item: rec.item)) {
                        KomaPosterCard(
                            item: rec.item,
                            captionOverride: rec.reason,
                            accentCaption: true,
                            width: 132
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
