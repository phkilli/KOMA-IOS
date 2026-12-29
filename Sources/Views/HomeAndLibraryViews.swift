import SwiftUI

// MARK: - Home Screen
struct HomeView: View {
    @EnvironmentObject var store: KomaStore
    @Binding var showSettings: Bool
    @State private var showStudio = false
    @State private var showStats = false
    @State private var showAlerts = false
    @State private var showPickForMe = false
    @State private var showSavedSheet = false
    @State private var heroDetailItem: MediaItem?
    @State private var localSync = LocalSyncService.shared
    @State private var overlayCoordinator = GlobalOverlayCoordinator.shared

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: store.quickTrackItem?.coverURL,
                    accentHex: store.quickTrackItem?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        headerRow(title: "Koma")
                        CategoryAndSortBar()

                        if store.isEffectivelyOffline {
                            offlineDownloadedHomeContent
                        } else if store.auth.aniListToken == nil && store.auth.traktToken == nil && store.library.isEmpty {
                            onboardingCard
                        } else {
                            if KomaLayout.isPad, let featured = store.filteredItems(status: .current).first {
                                KomaHeroBanner(
                                    item: featured,
                                    eyebrow: "Up Next",
                                    primaryLabel: featured.quickActionLabel,
                                    primaryIcon: "plus.circle.fill",
                                    subtitleInfo: featured.progressText,
                                    onPrimaryAction: {
                                        Task { await store.quickIncrement(featured) }
                                    },
                                    onOpenDetail: {
                                        heroDetailItem = featured
                                    }
                                )
                            }
                            activeSection
                            aiPickedForYouSection
                            plannedSection
                            aiWorthARewatchSection
                            completedSection
                        }
                    }
                    .padding(.bottom, 160)
                }
                .refreshable {
                    await Task { @MainActor in
                        await store.refreshAll()
                    }.value
                }
            }
            .task {
                await store.loadTwiceDailyAIPicksIfNeeded()
            }
            .komaUndoBanner()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $heroDetailItem) { item in
                MediaDetailView(item: item)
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
            .sheet(isPresented: $showPickForMe) {
                PickForMeSheet().environmentObject(store)
            }
            .sheet(isPresented: $showSavedSheet) {
                SavedLibrarySheet().environmentObject(store)
            }
        }
    }

    @ViewBuilder
    private var activeSection: some View {
        let active = store.filteredItems(status: .current)
        if !active.isEmpty {
            sectionHeader("Up Next", subtitle: "\(active.count) active")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(active.prefix(12)) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            HeroMediaCard(item: item) {
                                Task { await store.quickIncrement(item) }
                            }
                        }
                        .buttonStyle(.plain)
                        .contentShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous))
                        .contextMenu { itemContextMenu(item) }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var plannedSection: some View {
        let planned = store.filteredItems(status: .planning)
        if !planned.isEmpty {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Plan to Watch & Read")
                        .font(.title3.weight(.bold))
                    Text("\(planned.count) queued")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showPickForMe = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "shuffle")
                        Text("Pick For Me")
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(store.selectedTheme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            horizontalPosterStrip(planned)
        }
    }

    @ViewBuilder
    private var aiPickedForYouSection: some View {
        let picks = store.visibleAIPickedForYou
        if (store.selectedCategory == .all || store.selectedCategory == .anime) && (!picks.isEmpty || store.isLoadingAIDailyPicks) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(store.selectedTheme.accentColor)
                        Text("Picked for You")
                            .font(.title3.weight(.bold))
                    }
                    Spacer()
                    Text(store.aiDailyRefreshSubtitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)

                if picks.isEmpty && store.isLoadingAIDailyPicks {
                    HStack(spacing: 10) {
                        ProgressView()
                            .scaleEffect(0.85)
                        Text("Analyzing your AniList favorites & taste...")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(picks) { pick in
                                NavigationLink(destination: MediaDetailView(item: pick.item)) {
                                    AIDailyPickCard(pick: pick)
                                }
                                .buttonStyle(.plain)
                                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .contextMenu { itemContextMenu(pick.item) }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var aiWorthARewatchSection: some View {
        let rewatches = store.visibleAIWorthARewatch
        if (store.selectedCategory == .all || store.selectedCategory == .anime) && !rewatches.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.counterclockwise.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(store.selectedTheme.accentColor)
                        Text("Worth a Rewatch")
                            .font(.title3.weight(.bold))
                    }
                    Spacer()
                    Text("From your Completed favorites")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(rewatches) { pick in
                            NavigationLink(destination: MediaDetailView(item: pick.item)) {
                                AIDailyPickCard(pick: pick)
                            }
                            .buttonStyle(.plain)
                            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .contextMenu { itemContextMenu(pick.item) }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder
    private var completedSection: some View {
        let completed = store.filteredItems(status: .completed)
        if !completed.isEmpty {
            sectionHeader("Recently Completed", subtitle: "\(completed.count) finished")
            horizontalPosterStrip(completed)
        }
    }

    private func headerRow(title: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)

                if store.isLoading && !store.isEffectivelyOffline {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            HStack(spacing: 10) {
                headerCircleButton(icon: "sparkles", tint: store.selectedTheme.accentColor) {
                    overlayCoordinator.showAIConcierge = true
                }
                .accessibilityLabel("Koma AI")

                Menu {
                    Button {
                        overlayCoordinator.showCommandPalette = true
                    } label: {
                        Label("Quick Jump", systemImage: "command")
                    }

                    Button {
                        overlayCoordinator.showWatchPartyHub = true
                    } label: {
                        Label(
                            localSync.hasLiveNearbyHost ? "Watch Party (Live Nearby)" : "Watch Party",
                            systemImage: "person.2.wave.2.fill"
                        )
                    }

                    Divider()

                    Button {
                        showSavedSheet = true
                    } label: {
                        Label(
                            store.visibleSavedForLater.isEmpty
                                ? "Saved Titles"
                                : "Saved Titles (\(store.visibleSavedForLater.count))",
                            systemImage: "bookmark.fill"
                        )
                    }

                    Button {
                        overlayCoordinator.showWrapped = true
                    } label: {
                        Label("Koma Wrapped", systemImage: "chart.bar.xaxis")
                    }

                    Button {
                        showStats = true
                    } label: {
                        Label("Your Stats", systemImage: "chart.bar.fill")
                    }

                    Button {
                        showStudio = true
                    } label: {
                        Label("Themes & Tools", systemImage: "paintpalette.fill")
                    }

                    Button {
                        showAlerts = true
                    } label: {
                        Label(
                            "Alerts & Reminders",
                            systemImage: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill"
                        )
                    }

                    Divider()

                    Button {
                        overlayCoordinator.showRoulette = true
                    } label: {
                        Label("Pick For Me", systemImage: "dice.fill")
                    }

                    Button {
                        overlayCoordinator.showSceneFinder = true
                    } label: {
                        Label("Scene Finder", systemImage: "viewfinder.circle.fill")
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "ellipsis")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                            .foregroundStyle(.primary)

                        if localSync.hasLiveNearbyHost {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 8, height: 8)
                                .offset(x: -1, y: 1)
                        }
                    }
                }
                .accessibilityLabel("More Actions")

                headerCircleButton(icon: "gearshape.fill", tint: .primary) {
                    showSettings = true
                }
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private func headerCircleButton(icon: String, tint: Color, action: @escaping () -> Void) -> some View {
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

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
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

    private func horizontalPosterStrip(_ items: [MediaItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(items.prefix(15)) { item in
                    NavigationLink(destination: MediaDetailView(item: item)) {
                        CompactPosterCard(item: item)
                    }
                    .buttonStyle(.plain)
                    .contentShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.poster, style: .continuous))
                    .contextMenu { itemContextMenu(item) }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func itemContextMenu(_ item: MediaItem) -> some View {
        Button {
            WatchReadLauncher.open(item)
        } label: {
            Label(item.category == .manga ? "Read Now" : "Watch Now", systemImage: "safari")
        }
        Button {
            Task { await store.quickIncrement(item) }
        } label: {
            Label(item.quickActionLabel, systemImage: "plus.circle")
        }
        let isBookmarked = store.isSaved(item)
        Button {
            store.toggleSaved(item)
        } label: {
            Label(
                isBookmarked ? "Remove from Saved" : (item.category == .manga ? "Add to Read Later" : "Add to Watch Later"),
                systemImage: isBookmarked ? "bookmark.slash" : "bookmark"
            )
        }
        if item.category == .anime || item.category == .manga {
            Button {
                Task { await store.toggleNotifications(for: item) }
            } label: {
                Label(
                    store.isNotifying(item) ? "Mute Alerts" : "Notify on New Drops",
                    systemImage: store.isNotifying(item) ? "bell.slash" : "bell"
                )
            }
        }
    }

    @ViewBuilder
    private var offlineDownloadedHomeContent: some View {
        let offlineAnime = (store.selectedCategory == .all || store.selectedCategory == .anime)
            ? store.offlineDownloadedAnimeItems
            : []
        let offlineManga = (store.selectedCategory == .all || store.selectedCategory == .manga)
            ? store.offlineDownloadedMangaItems
            : []

        if offlineAnime.isEmpty && offlineManga.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.circle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("No Downloaded Content Available")
                    .font(.headline)
                Text("Download episodes or manga chapters while online to watch and read offline.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if store.networkMonitor.forceOfflineMode {
                    Button("Disable Force Offline Mode") {
                        store.networkMonitor.forceOfflineMode = false
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(store.selectedTheme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .liquidGlass(cornerRadius: 22)
            .padding(.horizontal, 16)
        } else {
            if !offlineAnime.isEmpty {
                sectionHeader("Downloaded Anime", subtitle: "\(offlineAnime.count) available offline")
                horizontalPosterStrip(offlineAnime)
            }
            if !offlineManga.isEmpty {
                sectionHeader("Downloaded Manga", subtitle: "\(offlineManga.count) available offline")
                horizontalPosterStrip(offlineManga)
            }
        }
    }

    private var onboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            KomaSignInAndSyncCard()

            VStack(alignment: .leading, spacing: 10) {
                Label("Welcome to Koma", systemImage: "sparkles")
                    .font(.title3.weight(.bold))
                Text("Connect AniList for Anime, Manga, Manhwa & Light Novels, and Trakt + TMDB for TV Shows & Movies.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    showSettings = true
                } label: {
                    Text("Connect Trackers in Settings")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(.white)
                }
            }
            .padding(20)
            .liquidGlass(cornerRadius: 24)
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - Library Screen
struct LibraryView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var showSettings: Bool
    @State private var localFilterText = ""
    @State private var showStudio = false
    @State private var showStats = false
    @State private var showPickForMe = false
    @State private var showDownloads = false
    @State private var showSavedSegment = false
    @State private var showEpisodeDownloadsSegment = false
    @State private var offlinePlayerContext: AnimePlayerLaunchContext? = nil
    @State private var savedMediaFilter: SavedMediaType? = nil
    @State private var savedSort: SavedSortOption = .recentlyAdded
    @State private var startedSavedDestination: MediaItem? = nil
    @State private var containerWidth: CGFloat = 390
    @State private var overlayCoordinator = GlobalOverlayCoordinator.shared

    private var gridColumns: [GridItem] {
        KomaLayout.adaptivePosterColumns(for: containerWidth)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: displayedItems.first?.coverURL,
                    accentHex: displayedItems.first?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        headerRow
                        if !showSavedSegment && !showEpisodeDownloadsSegment {
                            CategoryAndSortBar()
                        }
                        statusBar
                        if showSavedSegment {
                            savedFilterBar
                        }
                        filterField
                        if showEpisodeDownloadsSegment {
                            episodeDownloadsContent
                        } else if showSavedSegment {
                            savedGridContent
                        } else {
                            gridContent
                        }
                    }
                    .padding(.bottom, 160)
                }
                .refreshable {
                    await Task { @MainActor in
                        await store.refreshAll()
                    }.value
                }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { containerWidth = geo.size.width }
                            .onChange(of: geo.size.width) { _, w in containerWidth = w }
                    }
                )
            }
            .komaUndoBanner()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showStudio) {
                KomaStudioSheet().environmentObject(store)
            }
            .sheet(isPresented: $showStats) {
                StatsDashboardSheet().environmentObject(store)
            }
            .sheet(isPresented: $showPickForMe) {
                PickForMeSheet().environmentObject(store)
            }
            .sheet(isPresented: $showDownloads) {
                DownloadsSheet().environmentObject(store)
            }
            .navigationDestination(item: $startedSavedDestination) { item in
                MediaDetailView(item: item)
            }
            .fullScreenCover(item: $offlinePlayerContext) { ctx in
                AnimePlayerView(context: ctx)
                    .environmentObject(store)
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Text("Library")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)

            Spacer(minLength: 12)

            HStack(spacing: 10) {
                if store.selectedLibraryStatus == .planning {
                    Button { showPickForMe = true } label: {
                        Image(systemName: "shuffle")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(store.selectedTheme.accentGradient, in: Circle())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pick For Me")
                }

                Menu {
                    Button {
                        overlayCoordinator.showCommandPalette = true
                    } label: {
                        Label("Quick Jump", systemImage: "command")
                    }

                    Button {
                        overlayCoordinator.showAIConcierge = true
                    } label: {
                        Label("Koma AI", systemImage: "sparkles")
                    }

                    Button {
                        overlayCoordinator.showWatchPartyHub = true
                    } label: {
                        Label("Watch Party", systemImage: "person.2.wave.2.fill")
                    }

                    Divider()

                    Button {
                        showDownloads = true
                    } label: {
                        Label("Offline Manga Chapters", systemImage: "arrow.down.circle.fill")
                    }

                    Button {
                        showStats = true
                    } label: {
                        Label("Your Stats", systemImage: "chart.bar.fill")
                    }

                    Button {
                        overlayCoordinator.showWrapped = true
                    } label: {
                        Label("Koma Wrapped", systemImage: "chart.bar.xaxis")
                    }

                    Button {
                        showStudio = true
                    } label: {
                        Label("Themes & Tools", systemImage: "paintpalette.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel("More Actions")

                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var statusBar: some View {
        let epDownloadsCount = store.episodeCache.visiblePinnedDownloads(showNSFW: store.showNSFWContent).count
            + store.episodeCache.activeDownloads.values.filter(\.isPinned).count

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showSavedSegment = true
                        showEpisodeDownloadsSegment = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption2)
                        Text("Saved (\(store.visibleSavedForLater.count))")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        showSavedSegment
                            ? AnyShapeStyle(store.selectedTheme.accentGradient)
                            : AnyShapeStyle(Color.primary.opacity(0.08)),
                        in: Capsule()
                    )
                    .foregroundStyle(showSavedSegment ? .white : .primary)
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showEpisodeDownloadsSegment = true
                        showSavedSegment = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.caption2)
                        Text("Downloads (\(epDownloadsCount))")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        showEpisodeDownloadsSegment
                            ? AnyShapeStyle(store.selectedTheme.accentGradient)
                            : AnyShapeStyle(Color.primary.opacity(0.08)),
                        in: Capsule()
                    )
                    .foregroundStyle(showEpisodeDownloadsSegment ? .white : .primary)
                }
                .buttonStyle(.plain)

                ForEach(TrackStatus.allCases) { status in
                    let active = !showSavedSegment && !showEpisodeDownloadsSegment && store.selectedLibraryStatus == status
                    let count = store.filteredItems(status: status).count
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            showSavedSegment = false
                            showEpisodeDownloadsSegment = false
                            store.selectedLibraryStatus = status
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: status.icon)
                                .font(.caption2)
                            Text("\(status.shortLabel) (\(count))")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            active
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: Capsule()
                        )
                        .foregroundStyle(active ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var savedFilterBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    savedFilterPill(title: "All", type: nil)
                    ForEach(SavedMediaType.allCases) { type in
                        savedFilterPill(title: type.displayName, type: type)
                    }
                }
                .padding(.leading, 16)
            }

            Menu {
                ForEach(SavedSortOption.allCases) { option in
                    Button {
                        savedSort = option
                    } label: {
                        Label(option.rawValue, systemImage: savedSort == option ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption2.weight(.bold))
                    Text(savedSort.rawValue)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .foregroundStyle(.primary)
            }
            .padding(.trailing, 16)
        }
    }

    private func savedFilterPill(title: String, type: SavedMediaType?) -> some View {
        let active = savedMediaFilter == type
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                savedMediaFilter = type
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    active
                        ? AnyShapeStyle(store.selectedTheme.accentGradient)
                        : AnyShapeStyle(Color.primary.opacity(0.08)),
                    in: Capsule()
                )
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private var displayedSavedItems: [SavedMediaItem] {
        var list = store.visibleSavedForLater
        if let savedMediaFilter {
            list = list.filter { $0.mediaType == savedMediaFilter }
        }
        let trimmed = localFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
        }
        switch savedSort {
        case .recentlyAdded:
            return list.sorted { $0.addedAt > $1.addedAt }
        case .titleAZ:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    @ViewBuilder
    private var savedGridContent: some View {
        if displayedSavedItems.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "bookmark")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("No saved titles yet")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Tap the bookmark icon on any Anime, Manga, or Manhwa to save it for later.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 50)
        } else {
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(displayedSavedItems) { saved in
                    let resolved = store.resolveMediaItem(for: saved)
                    NavigationLink(destination: MediaDetailView(item: resolved)) {
                        SavedMediaGridCard(
                            saved: saved,
                            onStart: {
                                startedSavedDestination = store.markSavedAsStarted(saved)
                            },
                            onRemove: {
                                store.removeSaved(id: saved.id)
                            }
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            startedSavedDestination = store.markSavedAsStarted(saved)
                        } label: {
                            Label("Mark as Started", systemImage: "play.fill")
                        }
                        Button(role: .destructive) {
                            store.removeSaved(id: saved.id)
                        } label: {
                            Label("Remove from Saved", systemImage: "bookmark.slash")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var filterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .foregroundStyle(.secondary)
            TextField("Filter your library...", text: $localFilterText)
                .textFieldStyle(.plain)
            if !localFilterText.isEmpty {
                Button { localFilterText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .komaEditorialCard(cornerRadius: 16)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var gridContent: some View {
        if displayedItems.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "tray")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Nothing here yet")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 50)
        } else {
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(displayedItems) { item in
                    NavigationLink(destination: MediaDetailView(item: item)) {
                        LibraryGridCard(item: item) {
                            Task { await store.quickIncrement(item) }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            WatchReadLauncher.open(item)
                        } label: {
                            Label(item.category == .manga ? "Read Now" : "Watch Now", systemImage: "safari")
                        }
                        Button {
                            Task { await store.quickIncrement(item) }
                        } label: {
                            Label(item.quickActionLabel, systemImage: "plus.circle")
                        }
                        let isBookmarked = store.isSaved(item)
                        Button {
                            store.toggleSaved(item)
                        } label: {
                            Label(
                                isBookmarked ? "Remove from Saved" : (item.category == .manga ? "Add to Read Later" : "Add to Watch Later"),
                                systemImage: isBookmarked ? "bookmark.slash" : "bookmark"
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var displayedItems: [MediaItem] {
        let base: [MediaItem]
        if store.isEffectivelyOffline {
            let offlinePool = store.offlineDownloadedAnimeItems + store.offlineDownloadedMangaItems
            base = offlinePool.filter { item in
                if store.selectedCategory != .all && item.category != store.selectedCategory {
                    return false
                }
                return true
            }
        } else {
            base = store.filteredItems(status: store.selectedLibraryStatus)
        }
        guard !localFilterText.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(localFilterText) }
    }

    @ViewBuilder
    private var episodeDownloadsContent: some View {
        let trimmed = localFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeJobs = store.episodeCache.activeDownloads.values
            .filter { $0.isPinned && (trimmed.isEmpty || $0.animeTitle.localizedCaseInsensitiveContains(trimmed)) }
            .sorted { $0.episodeNumber < $1.episodeNumber }

        let groups = store.episodeCache.groupedPinnedDownloads(showNSFW: store.showNSFWContent)
            .filter { trimmed.isEmpty || $0.animeTitle.localizedCaseInsensitiveContains(trimmed) }

        if activeJobs.isEmpty && groups.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("No downloaded episodes yet")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Tap the download button on any anime episode to save it for 100% offline playback.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)

                if !store.offlineChapters.downloadedChapters.isEmpty {
                    Button {
                        showDownloads = true
                    } label: {
                        Label("Open Offline Manga Chapters (\(store.offlineChapters.downloadedChapters.count))", systemImage: "book.closed.fill")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                if !activeJobs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ACTIVE DOWNLOADS (\(activeJobs.count))")
                            .font(.system(size: 11, weight: .heavy, design: .rounded))
                            .foregroundStyle(.secondary)

                        ForEach(activeJobs) { job in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(job.animeTitle) · Ep \(job.episodeNumber)")
                                        .font(.subheadline.weight(.bold))
                                        .lineLimit(1)
                                    ProgressView(value: job.fraction)
                                        .tint(store.selectedTheme.accentColor)
                                    Text("\(job.isDub ? "DUB" : "SUB") · \(job.statusLabel)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                Button {
                                    store.episodeCache.togglePauseDownload(id: job.id)
                                } label: {
                                    Image(systemName: job.isPaused ? "play.fill" : "pause.fill")
                                        .font(.caption.weight(.bold))
                                        .frame(width: 32, height: 32)
                                        .background(Color.primary.opacity(0.08), in: Circle())
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    store.episodeCache.cancelDownload(id: job.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.weight(.bold))
                                        .frame(width: 32, height: 32)
                                        .background(Color.red.opacity(0.14), in: Circle())
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .komaEditorialCard(cornerRadius: 14)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                ForEach(groups, id: \.anilistId) { group in
                    let totalBytes = group.episodes.reduce(Int64(0)) { $0 + $1.byteSize }
                    let resolvedAnime = store.library.first(where: { $0.anilistId == group.anilistId })
                        ?? MediaItem(
                            id: "anilist-\(group.anilistId)",
                            source: .anilist,
                            category: .anime,
                            anilistId: group.anilistId,
                            traktId: nil,
                            tmdbId: nil,
                            title: group.animeTitle,
                            subtitle: "Offline Anime",
                            synopsis: "",
                            coverURL: group.coverURL,
                            bannerURL: group.episodes.first?.bannerURL,
                            accentHex: nil,
                            status: nil,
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
                            updatedAt: Date(),
                            nextAiringEpisode: nil,
                            nextAiringAt: nil,
                            relations: []
                        )

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            NavigationLink(destination: MediaDetailView(item: resolvedAnime)) {
                                HStack(spacing: 12) {
                                    PosterImage(urlString: group.coverURL, cornerRadius: 10)
                                        .frame(width: 48, height: 68)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(group.animeTitle)
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("\(group.episodes.count) episode(s) · \(EpisodeCacheManager.formatBytes(totalBytes))")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Menu {
                                Button(role: .destructive) {
                                    store.episodeCache.deleteAllForAnime(anilistId: group.anilistId, pinnedOnly: true)
                                    store.showToast("Deleted downloads for \(group.animeTitle)")
                                } label: {
                                    Label("Delete All (\(group.episodes.count))", systemImage: "trash")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider()

                        ForEach(group.episodes) { rec in
                            HStack(spacing: 12) {
                                Button {
                                    launchOfflineDownloadedEpisode(rec, groupEpisodes: group.episodes, anime: resolvedAnime)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(store.selectedTheme.accentColor)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("E\(rec.episodeNumber)" + (rec.episodeTitle.map { " · \($0)" } ?? ""))
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)

                                            HStack(spacing: 6) {
                                                Text(rec.isDub ? "DUB" : "SUB")
                                                    .font(.system(size: 9, weight: .heavy))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(store.selectedTheme.accentColor.opacity(0.16), in: Capsule())
                                                    .foregroundStyle(store.selectedTheme.accentColor)

                                                Text(rec.formattedSize)
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)

                                                if !rec.providerName.isEmpty {
                                                    Text("· \(rec.providerName)")
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    store.episodeCache.deleteCachedEpisode(id: rec.id)
                                    store.showToast("Deleted Ep \(rec.episodeNumber)")
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 30, height: 30)
                                        .background(Color.red.opacity(0.12), in: Circle())
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .padding(14)
                    .komaEditorialCard(cornerRadius: 18)
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func launchOfflineDownloadedEpisode(
        _ rec: CachedEpisodeRecord,
        groupEpisodes: [CachedEpisodeRecord],
        anime: MediaItem
    ) {
        let epList = groupEpisodes.map {
            SeanimeEpisode(number: $0.episodeNumber, title: $0.episodeTitle, image: nil, description: nil)
        }
        offlinePlayerContext = AnimePlayerLaunchContext(
            item: anime,
            episodes: epList,
            initialEpisodeNumber: rec.episodeNumber,
            initialProvider: rec.providerId,
            initialDub: rec.isDub,
            providers: store.seanimeProviders
        )
    }
}

// MARK: - AI Daily Recommendation Card (Picked for You & Worth a Rewatch)
private struct AIDailyPickCard: View {
    let pick: AIDailyRecommendationItem
    @EnvironmentObject var store: KomaStore

    var body: some View {
        let item = pick.item
        let isBookmarked = store.isSaved(item)
        let hasDub = store.hasEnglishDub(item)

        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .top) {
                PosterImage(urlString: item.coverURL, cornerRadius: KomaTokens.Radius.poster)
                    .frame(width: 158, height: 222)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.poster, style: .continuous))

                HStack {
                    if pick.isRewatch, item.score > 0 {
                        Text(String(format: "★ %.1f", Double(item.score) / 10.0))
                            .font(.system(size: 9.5, weight: .heavy).monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.76), in: Capsule())
                            .foregroundStyle(.yellow)
                    } else if hasDub {
                        Text("DUB")
                            .font(.system(size: 9.5, weight: .heavy))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.76), in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        store.toggleSaved(item)
                    } label: {
                        Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(Color.black.opacity(0.72), in: Circle())
                            .foregroundStyle(isBookmarked ? store.selectedTheme.accentColor : .white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
            }
            .frame(width: 158, height: 222)

            Text(item.title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            HStack(spacing: 5) {
                if let avg = item.averageScore, avg > 0 {
                    Text("★ \(avg)%")
                        .fontWeight(.bold)
                        .foregroundStyle(store.selectedTheme.accentColor)
                }
                if !item.genres.isEmpty {
                    Text(item.genres.prefix(2).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 10, weight: .medium))

            Text(pick.reason)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(height: 28, alignment: .topLeading)
        }
        .frame(width: 158, alignment: .leading)
    }
}

// MARK: - Reusable Cards (120Hz Scroll-Safe Editorial Surfaces)
struct HeroMediaCard: View {
    let item: MediaItem
    let onQuickPlus: () -> Void
    @EnvironmentObject var store: KomaStore

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PosterImage(urlString: item.bannerURL ?? item.coverURL, cornerRadius: KomaTokens.Radius.landscape)
                .frame(width: 288, height: 174)
                .clipped()

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.45), Color.black.opacity(0.90)],
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(item.badgeText)
                        .font(.system(size: 9.5, weight: .heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .foregroundStyle(.white)
                    Spacer()
                    if let nextAir = item.nextAiringAt, let nextEp = item.nextAiringEpisode {
                        Text("Ep \(nextEp) \(nextAir, style: .relative)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(store.selectedTheme.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }

                Spacer()

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(item.progressText)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    Spacer()
                    Button(action: onQuickPlus) {
                        Text(item.quickActionLabel)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                GeometryReader { geo in
                    let clamped = min(max(item.progressFraction, 0.03), 1.0)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.22)).frame(height: 3.5)
                        Capsule().fill(store.selectedTheme.accentColor).frame(width: geo.size.width * clamped, height: 3.5)
                    }
                }
                .frame(height: 3.5)
            }
            .padding(13)
        }
        .frame(width: 288, height: 174)
        .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KomaTokens.Radius.landscape, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
    }
}

struct CompactPosterCard: View {
    let item: MediaItem

    var body: some View {
        KomaPosterCard(item: item)
    }
}

struct LibraryGridCard: View {
    let item: MediaItem
    let onQuickPlus: () -> Void

    var body: some View {
        KomaLibraryCell(item: item, onQuickPlus: onQuickPlus)
    }
}

struct SavedMediaGridCard: View {
    let saved: SavedMediaItem
    let onStart: () -> Void
    let onRemove: () -> Void

    @EnvironmentObject var store: KomaStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                PosterImage(urlString: saved.coverURL, cornerRadius: KomaTokens.Radius.poster)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipped()

                HStack {
                    Text(saved.mediaType.displayName.uppercased())
                        .font(.system(size: 8.5, weight: .heavy))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .foregroundStyle(.white)

                    Spacer()

                    Button(action: onRemove) {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 26, height: 26)
                            .background(Color.black.opacity(0.72), in: Circle())
                            .foregroundStyle(store.selectedTheme.accentColor)
                    }
                    .buttonStyle(.plain)
                }
                .padding(7)
            }
            .overlay(
                RoundedRectangle(cornerRadius: KomaTokens.Radius.poster, style: .continuous)
                    .strokeBorder(KomaSurface.hairline(for: scheme), lineWidth: 0.5)
            )

            Text(saved.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.primary)

            HStack(spacing: 6) {
                if let hint = saved.sourceHint, !hint.isEmpty {
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Button(action: onStart) {
                    Text("Start")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(store.selectedTheme.accentGradient, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.poster, style: .continuous))
    }
}

struct SavedLibrarySheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var mediaFilter: SavedMediaType? = nil
    @State private var sortOption: SavedSortOption = .recentlyAdded
    @State private var searchText = ""
    @State private var containerWidth: CGFloat = 390
    @State private var startedDestination: MediaItem? = nil

    private var displayed: [SavedMediaItem] {
        var list = store.visibleSavedForLater
        if let mediaFilter {
            list = list.filter { $0.mediaType == mediaFilter }
        }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
        }
        switch sortOption {
        case .recentlyAdded:
            return list.sorted { $0.addedAt > $1.addedAt }
        case .titleAZ:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                filterChip("All", type: nil)
                                ForEach(SavedMediaType.allCases) { type in
                                    filterChip(type.displayName, type: type)
                                }
                            }
                            .padding(.leading, 16)
                        }

                        Menu {
                            ForEach(SavedSortOption.allCases) { opt in
                                Button {
                                    sortOption = opt
                                } label: {
                                    Label(opt.rawValue, systemImage: sortOption == opt ? "checkmark" : "")
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.caption.weight(.bold))
                                .frame(width: 32, height: 32)
                                .background(Color.primary.opacity(0.08), in: Circle())
                        }
                        .padding(.trailing, 16)
                    }

                    if displayed.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bookmark")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text("No saved titles")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    } else {
                        LazyVGrid(columns: KomaLayout.adaptivePosterColumns(for: containerWidth), spacing: 16) {
                            ForEach(displayed) { saved in
                                NavigationLink(destination: MediaDetailView(item: store.resolveMediaItem(for: saved))) {
                                    SavedMediaGridCard(
                                        saved: saved,
                                        onStart: {
                                            startedDestination = store.markSavedAsStarted(saved)
                                        },
                                        onRemove: {
                                            store.removeSaved(id: saved.id)
                                        }
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.vertical, 12)
            }
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { containerWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, w in containerWidth = w }
                }
            )
            .searchable(text: $searchText, prompt: "Filter saved titles...")
            .navigationTitle("Saved / Watch Later")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .navigationDestination(item: $startedDestination) { item in
                MediaDetailView(item: item)
            }
        }
    }

    private func filterChip(_ title: String, type: SavedMediaType?) -> some View {
        let active = mediaFilter == type
        return Button {
            mediaFilter = type
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    active
                        ? AnyShapeStyle(store.selectedTheme.accentGradient)
                        : AnyShapeStyle(Color.primary.opacity(0.08)),
                    in: Capsule()
                )
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
