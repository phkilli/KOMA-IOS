import SwiftUI
import UIKit

// MARK: - Weekly Airing Schedule & Latest Manga Drops Screen
struct ScheduleView: View {
    @EnvironmentObject var store: KomaStore
    @Binding var showSettings: Bool
    @State private var selectedItemToOpen: MediaItem?
    @State private var showNotifications = false
    @State private var showStudio = false

    private var groupedDays: [(Date, [ScheduleItem])] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: store.filteredSchedule) { entry in
            cal.startOfDay(for: entry.airingAt)
        }
        return grouped.sorted { $0.key < $1.key }
    }

    private var groupedMangaDays: [(Date, [MangaDropItem])] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: store.filteredMangaDrops) { drop in
            cal.startOfDay(for: drop.publishedAt)
        }
        return grouped.sorted { $0.key > $1.key }
    }

    private var activeBackdropURL: String? {
        if store.selectedCategory == .manga {
            return store.filteredMangaDrops.first?.coverURL
        }
        return store.filteredSchedule.first?.coverURL
    }

    private var activeBackdropHex: String? {
        if store.selectedCategory == .manga {
            return store.filteredMangaDrops.first?.accentHex
        }
        return store.filteredSchedule.first?.accentHex
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: activeBackdropURL,
                    accentHex: activeBackdropHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        headerView
                        scopePicker
                        CategoryAndSortBar(showSort: false)

                        if store.selectedCategory == .manga {
                            mangaDropsContent
                        } else if groupedDays.isEmpty {
                            emptyStateView
                        } else {
                            ForEach(groupedDays, id: \.0) { day, entries in
                                daySection(day: day, entries: entries)
                            }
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
            .komaUndoBanner()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedItemToOpen) { item in
                MediaDetailView(item: item)
            }
            .sheet(isPresented: $showNotifications) {
                NotificationsCenterSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showStudio) {
                KomaStudioSheet()
                    .environmentObject(store)
            }
        }
    }

    private var headerView: some View {
        HStack(spacing: 10) {
            Text(store.selectedCategory == .manga ? "Latest Drops" : "Schedule")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                Button { showNotifications = true } label: {
                    Image(systemName: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(store.notifications.hasAnyAlertActive ? store.selectedTheme.accentColor : .primary)
                }
                .buttonStyle(.plain)

                Button { showStudio = true } label: {
                    Image(systemName: "paintpalette.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(store.selectedTheme.accentColor)
                }
                .buttonStyle(.plain)

                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    @ViewBuilder
    private var scopePicker: some View {
        if store.auth.aniListToken != nil || store.auth.traktToken != nil || !store.notifications.notifiedRecords.isEmpty {
            Picker("Schedule Scope", selection: $store.scheduleOnlyMyLibrary) {
                Text("My Library").tag(true)
                Text(store.selectedCategory == .manga ? "Global Drops" : "All Airing").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var mangaDropsContent: some View {
        if store.isLoadingDrops && groupedMangaDays.isEmpty {
            ProgressView("Checking latest chapters...")
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        } else if groupedMangaDays.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "book.closed")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(store.scheduleOnlyMyLibrary ? "No recent chapter drops matched your library" : "No chapter drops loaded yet")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                if store.scheduleOnlyMyLibrary {
                    Button {
                        withAnimation { store.scheduleOnlyMyLibrary = false }
                    } label: {
                        Text("Browse Global Drops")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(store.selectedTheme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 50)
        } else {
            ForEach(groupedMangaDays, id: \.0) { day, drops in
                VStack(alignment: .leading, spacing: 10) {
                    Text(dropDayHeader(day))
                        .font(.headline.weight(.bold))
                        .padding(.horizontal, 16)

                    VStack(spacing: 10) {
                        if KomaLayout.isPad {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                                ForEach(drops) { drop in
                                    mangaDropRow(drop)
                                }
                            }
                        } else {
                            ForEach(drops) { drop in
                                mangaDropRow(drop)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func mangaDropRow(_ drop: MangaDropItem) -> some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    if let alId = drop.anilistId,
                       let fetched = await store.fetchAniListItem(id: alId) {
                        selectedItemToOpen = fetched
                    } else {
                        WatchReadLauncher.openMangaDrop(drop)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    PosterImage(urlString: drop.coverURL, cornerRadius: 12)
                        .frame(width: 52, height: 72)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(drop.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(.primary)

                        HStack(spacing: 6) {
                            Text(drop.badgeText)
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(store.selectedTheme.accentColor.opacity(0.22), in: Capsule())
                                .foregroundStyle(store.selectedTheme.accentColor)

                            Text(drop.chapterLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)

                            if drop.isNewForUser {
                                Text("NEW")
                                    .font(.system(size: 9, weight: .black))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(store.selectedTheme.accentGradient, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        }

                        HStack(spacing: 6) {
                            if let chTitle = drop.chapterTitle {
                                Text(chTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Text(drop.publishedAt, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(.plain)

            if let alId = drop.anilistId {
                let isBellOn = store.isNotifying(anilistId: alId)
                Button {
                    let rec = NotifiedTitleRecord(
                        id: "anilist-\(alId)",
                        title: drop.title,
                        category: .manga,
                        anilistId: alId,
                        coverURL: drop.coverURL,
                        accentHex: drop.accentHex
                    )
                    Task { await store.toggleNotificationRecord(rec) }
                } label: {
                    Image(systemName: isBellOn ? "bell.fill" : "bell")
                        .font(.caption.weight(.bold))
                        .frame(width: 32, height: 32)
                        .background(
                            isBellOn
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: Circle()
                        )
                        .foregroundStyle(isBellOn ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .komaEditorialCard(cornerRadius: 16)
        .contextMenu {
            Button {
                WatchReadLauncher.openMangaDrop(drop)
            } label: {
                Label("Read Chapter", systemImage: "safari")
            }
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            if store.selectedCategory == .movie {
                Text("Schedule tracks episodes & chapters")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Switch to All, Anime, Manga, or TV to see upcoming episodes and latest chapter drops.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            } else {
                Text(store.scheduleOnlyMyLibrary ? "No upcoming episodes in your library" : "No upcoming releases found")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if store.scheduleOnlyMyLibrary {
                    Button {
                        withAnimation { store.scheduleOnlyMyLibrary = false }
                    } label: {
                        Text("Browse All Airing Anime")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(store.selectedTheme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func daySection(day: Date, entries: [ScheduleItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(dayHeader(day))
                .font(.headline.weight(.bold))
                .padding(.horizontal, 16)

            VStack(spacing: 10) {
                if KomaLayout.isPad {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                        ForEach(entries) { entry in
                            scheduleRow(entry)
                        }
                    }
                } else {
                    ForEach(entries) { entry in
                        scheduleRow(entry)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func scheduleRow(_ entry: ScheduleItem) -> some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    if let alId = entry.anilistId,
                       let fetched = await store.fetchAniListItem(id: alId) {
                        selectedItemToOpen = fetched
                    } else if let existing = store.library.first(where: { $0.traktId == entry.traktId && entry.traktId != nil }) {
                        selectedItemToOpen = existing
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    PosterImage(urlString: entry.coverURL, cornerRadius: 12)
                        .frame(width: 52, height: 72)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(.primary)
                        HStack(spacing: 6) {
                            Text(entry.category.rawValue.uppercased())
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(store.selectedTheme.accentColor.opacity(0.22), in: Capsule())
                                .foregroundStyle(store.selectedTheme.accentColor)
                            Text(entry.episodeLabel)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(entry.airingAt, style: .time)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if entry.category == .anime, let alId = entry.anilistId {
                let isBellOn = store.isNotifying(anilistId: alId)
                Button {
                    let rec = NotifiedTitleRecord(
                        id: "anilist-\(alId)",
                        title: entry.title,
                        category: .anime,
                        anilistId: alId,
                        coverURL: entry.coverURL,
                        accentHex: entry.accentHex
                    )
                    Task { await store.toggleNotificationRecord(rec) }
                } label: {
                    Image(systemName: isBellOn ? "bell.fill" : "bell")
                        .font(.caption.weight(.bold))
                        .frame(width: 32, height: 32)
                        .background(
                            isBellOn
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: Circle()
                        )
                        .foregroundStyle(isBellOn ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .komaEditorialCard(cornerRadius: 16)
    }

    private func dayHeader(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d"
        return f.string(from: date)
    }

    private func dropDayHeader(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Dropped Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d"
        return f.string(from: date)
    }
}

// MARK: - Unified Search & Discover Screen
private enum SearchMode: String, CaseIterable, Identifiable {
    case catalog = "Catalog"
    case directSources = "Direct Sources"

    var id: String { rawValue }
}

struct SearchView: View {
    @EnvironmentObject var store: KomaStore
    @Binding var showSettings: Bool
    @State private var query = ""
    @State private var searchMode: SearchMode = .catalog
    @State private var searchSuwayomiSources = false
    @State private var showFilterSheet = false
    @State private var showNotifications = false
    @State private var showStudio = false
    @State private var showPCBridgeBrowser = false
    @State private var showRawSourcePicker = false
    @State private var selectedRawNav: RawMediaNavigationTarget? = nil
    @State private var rawController = RawSourceSearchController()
    @State private var browsingDirectModule: DirectSourceModule? = nil
    @State private var browsingInitialCategory: DirectRepoCategory? = nil
    @State private var inlineDirectTaxonomy: DirectRepoTaxonomy? = nil
    @State private var pcSortAlphabetical = false
    @State private var pcTypeFilter: RawSourceMediaKind = .all
    @State private var pcBridge = KomaPCBridgeService.shared
    @State private var overlayCoordinator = GlobalOverlayCoordinator.shared
    @State private var searchDebounceTask: Task<Void, Never>?

    private var backdropItem: MediaItem? {
        store.displayedSearchResults.first ?? store.displayedSeasonalAnime.first ?? store.displayedTrendingManga.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: backdropItem?.coverURL,
                    accentHex: backdropItem?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        headerView
                        searchBar

                        Picker("Search Mode", selection: $searchMode) {
                            ForEach(SearchMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("koma_search_mode_picker")
                        .padding(.horizontal, 16)
                        .onChange(of: searchMode) { _, newMode in
                            if newMode == .directSources {
                                Task {
                                    await rawController.refreshAvailableSources(store: store)
                                    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !trimmed.isEmpty {
                                        rawController.runRawSearch(query: trimmed, store: store)
                                    }
                                }
                            }
                        }
                        .onChange(of: store.showNSFWContent) { _, _ in
                            if searchMode == .directSources {
                                Task {
                                    await rawController.refreshAvailableSources(store: store)
                                }
                            }
                        }

                        if searchMode == .directSources {
                            directSourcesControlBar
                            directWebsiteSectionsBar
                            directSourcesResultsContent
                        } else {
                            CategoryAndSortBar(showSort: false)
                                .onChange(of: store.selectedCategory) { _, _ in
                                    if !query.isEmpty || store.aniListFilter.isActive {
                                        Task { await runActiveSearch() }
                                    }
                                }

                            if store.selectedCategory == .all || store.selectedCategory == .anime || store.selectedCategory == .manga {
                                MediaFilterBar(
                                    filter: $store.aniListFilter,
                                    category: store.selectedCategory,
                                    showFilterSheet: $showFilterSheet,
                                    onFilterChanged: {
                                        Task { await runActiveSearch() }
                                    }
                                )
                            }

                            if pcBridge.isConfiguredOrDiscovered {
                                Button {
                                    showPCBridgeBrowser = true
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "desktopcomputer")
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Koma PC Connected")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.primary)
                                            Text(pcBridge.activeDisplayLabel)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text("Browse")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(store.selectedTheme.accentColor.opacity(0.18), in: Capsule())
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .komaLiquidGlass(.elevatedCard, tint: store.selectedTheme.accentColor)
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 16)
                            }

                            if ((store.sourceMode.allowsLocalServers && store.suwayomiConfig.isConfigured)
                                || (store.sourceMode.allowsDirectRepos && !store.directRepos.enabledMangaModules.isEmpty))
                                && (store.selectedCategory == .all || store.selectedCategory == .manga) {
                                suwayomiSourceToggleBar
                            }

                            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.aniListFilter.isActive {
                                if store.isSearching && store.displayedSearchResults.isEmpty {
                                    ProgressView("Searching trackers...")
                                        .frame(maxWidth: .infinity)
                                        .padding(.top, 40)
                                } else {
                                    searchResultsContent
                                }
                            } else {
                                if !store.recentSearches.isEmpty {
                                    recentSearchesStrip
                                }
                                discoverFeedContent
                            }
                        }
                    }
                    .padding(.bottom, 160)
                }
                .refreshable {
                    await Task { @MainActor in
                        await store.loadDiscoverIfNeeded(force: true)
                    }.value
                }
            }
            .komaUndoBanner()
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await store.loadDiscoverIfNeeded()
            }
            .sheet(isPresented: $showNotifications) {
                NotificationsCenterSheet().environmentObject(store)
            }
            .sheet(isPresented: $showStudio) {
                KomaStudioSheet().environmentObject(store)
            }
            .sheet(isPresented: $showPCBridgeBrowser) {
                PCBridgeBrowserSheet().environmentObject(store)
            }
            .sheet(isPresented: $showFilterSheet) {
                MediaFilterSheet(
                    filter: $store.aniListFilter,
                    category: store.selectedCategory
                ) {
                    Task { await runActiveSearch() }
                }
                .environmentObject(store)
            }
            .sheet(isPresented: $showRawSourcePicker) {
                RawSourcePickerSheet(controller: rawController) {
                    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        rawController.runRawSearch(query: trimmed, store: store)
                    }
                }
                .environmentObject(store)
            }
            .navigationDestination(item: $selectedRawNav) { nav in
                MediaDetailView(item: nav.item, pinnedRawSource: nav.pinnedSource)
                    .environmentObject(store)
            }
            .sheet(item: $browsingDirectModule) { mod in
                DirectRepoBrowseSheet(module: mod, initialCategory: browsingInitialCategory)
                    .environmentObject(store)
            }
        }
    }

    private var selectedSingleDirectModule: DirectSourceModule? {
        let selected = rawController.selectedDescriptors.filter { $0.backend == .komaJS }
        guard selected.count == 1, let first = selected.first else { return nil }
        return store.directRepos.module(byId: first.nativeId)
    }

    private var hasAnySelectedDirectModule: Bool {
        rawController.selectedDescriptors.contains { $0.backend == .komaJS }
    }

    private var isOnlyPCBridgeSelected: Bool {
        let selected = rawController.selectedDescriptors
        return !selected.isEmpty && selected.allSatisfy { $0.backend == .pcBridge }
    }

    private var directSourcesControlBar: some View {
        let accent: Color = store.selectedTheme.accentColor
        return HStack(spacing: 8) {
            Button {
                showRawSourcePicker = true
                if rawController.availableSources.isEmpty {
                    Task { await rawController.refreshAvailableSources(store: store) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .font(.caption.weight(.bold))
                    Text("Sources (\(rawController.selectedSourceIds.count))")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(accent.opacity(0.18), in: Capsule())
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)

            if hasAnySelectedDirectModule {
                Button {
                    if let single = selectedSingleDirectModule {
                        browsingInitialCategory = nil
                        browsingDirectModule = single
                    } else if let firstDesc = rawController.selectedDescriptors.first(where: { $0.backend == .komaJS }),
                              let firstMod = store.directRepos.module(byId: firstDesc.nativeId) {
                        browsingInitialCategory = nil
                        browsingDirectModule = firstMod
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.caption2.weight(.bold))
                        Text("Browse & Filters")
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(store.selectedTheme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            Button {
                Task {
                    await rawController.refreshAvailableSources(store: store)
                    await refreshInlineDirectTaxonomy()
                    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        rawController.runRawSearch(query: trimmed, store: store)
                    }
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(rawController.isLoadingSources || rawController.isSearching)

            KomaInfoBubble(KomaHelpTopics.directSourceSearch)
            Spacer()
        }
        .padding(.horizontal, 16)
        .accessibilityIdentifier("koma_direct_sources_bar")
        .task(id: selectedSingleDirectModule?.id ?? "") {
            await refreshInlineDirectTaxonomy()
        }
    }

    @ViewBuilder
    private var directWebsiteSectionsBar: some View {
        if let mod = selectedSingleDirectModule, let sections = inlineDirectTaxonomy?.sections, !sections.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sections) { sec in
                        Button {
                            browsingInitialCategory = sec
                            browsingDirectModule = mod
                        } label: {
                            Text(sec.title)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        } else if isOnlyPCBridgeSelected {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RawSourceMediaKind.allCases) { kind in
                        let active = pcTypeFilter == kind
                        Button {
                            pcTypeFilter = kind
                        } label: {
                            Text(kind.rawValue)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    active ? AnyShapeStyle(store.selectedTheme.accentGradient) : AnyShapeStyle(Color.primary.opacity(0.08)),
                                    in: Capsule()
                                )
                                .foregroundStyle(active ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        pcSortAlphabetical.toggle()
                    } label: {
                        Label("A–Z", systemImage: "arrow.up.arrow.down")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                pcSortAlphabetical ? AnyShapeStyle(store.selectedTheme.accentColor.opacity(0.22)) : AnyShapeStyle(Color.primary.opacity(0.08)),
                                in: Capsule()
                            )
                            .foregroundStyle(pcSortAlphabetical ? store.selectedTheme.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func refreshInlineDirectTaxonomy() async {
        guard let mod = selectedSingleDirectModule else {
            inlineDirectTaxonomy = nil
            return
        }
        inlineDirectTaxonomy = await DirectRepoTaxonomyService.shared.loadTaxonomy(
            for: mod,
            runtime: store.jsRuntime
        )
    }

    @ViewBuilder
    private var directSourcesResultsContent: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawController.selectedSourceIds.isEmpty {
            KomaStateCard(
                icon: "antenna.radiowaves.left.and.right",
                title: "No Sources Selected",
                subtitle: "Tap Sources above to pick which anime or manga sources to search directly.",
                accentColor: store.selectedTheme.accentColor
            )
            .padding(.horizontal, 16)
        } else if trimmed.isEmpty {
            KomaStateCard(
                icon: "magnifyingglass",
                title: "Search Directly",
                subtitle: "Type any title above, or tap Browse & Filters to explore a site's categories.",
                accentColor: store.selectedTheme.accentColor
            )
            .padding(.horizontal, 16)
        } else {
            directResultsList
        }
    }

    private var filteredRawSections: [RawSourceSectionState] {
        var list = rawController.sections
        if isOnlyPCBridgeSelected && pcTypeFilter != .all {
            list = list.filter { $0.descriptor.mediaKind == pcTypeFilter }
        }
        return list
    }

    private var directResultsList: some View {
        let sections = filteredRawSections
        let matched = sections
            .filter { !$0.items.isEmpty }
            .sorted { $0.items.count > $1.items.count }
        let loading = sections.filter { $0.isLoading }
        let empty = sections.filter { !$0.isLoading && $0.items.isEmpty }
        let foldEmpty = !matched.isEmpty || empty.count > 3

        return LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(matched) { section in
                rawSourceSectionCard(section)
            }

            if loading.count > 3 {
                HStack(spacing: 10) {
                    ProgressView().scaleEffect(0.85)
                    Text("Searching \(loading.count) more sources…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14)
                .komaEditorialCard(cornerRadius: 16)
            } else {
                ForEach(loading) { section in
                    rawSourceSectionCard(section)
                }
            }

            if !rawController.isSearching && matched.isEmpty && !empty.isEmpty {
                noDirectMatchesCard
            }

            if foldEmpty && !empty.isEmpty {
                foldedEmptySourcesCard(empty)
            } else {
                ForEach(empty) { section in
                    rawSourceSectionCard(section)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var noDirectMatchesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("No matches found in the selected sources", systemImage: "magnifyingglass")
                .font(.subheadline.weight(.bold))
            Text("Try picking more sources or tapping Browse & Filters on a Direct Add-On.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                showRawSourcePicker = true
            } label: {
                Label("Pick Sources", systemImage: "line.3.horizontal.decrease.circle.fill")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(store.selectedTheme.accentColor.opacity(0.18), in: Capsule())
                    .foregroundStyle(store.selectedTheme.accentColor)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .komaEditorialCard(cornerRadius: 16)
    }

    private func foldedEmptySourcesCard(_ empty: [RawSourceSectionState]) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(empty) { sec in
                    HStack(spacing: 8) {
                        Image(systemName: sec.descriptor.backend.icon)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(sec.descriptor.displayName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(sec.descriptor.backend.rawValue)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Spacer()
                        if let err = sec.errorMessage {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        } else if let ms = sec.latencyMs {
                            Text("\(ms)ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Text("\(empty.count) source\(empty.count == 1 ? "" : "s") had no matches")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .komaEditorialCard(cornerRadius: 16)
    }

    private func rawSourceSectionCard(_ section: RawSourceSectionState) -> some View {
        let displayedItems: [RawSourceResultItem] = (isOnlyPCBridgeSelected && pcSortAlphabetical)
            ? section.items.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            : section.items
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    rawController.toggleSectionExpanded(id: section.id)
                }
            } label: {
                rawSectionHeaderRow(section)
            }
            .buttonStyle(.plain)

            if section.isExpanded {
                if let err = section.errorMessage {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if !section.isLoading && displayedItems.isEmpty {
                    Text("No results from this source.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(displayedItems) { rawItem in
                        rawResultRow(rawItem)
                    }
                }
            }
        }
        .padding(14)
        .komaEditorialCard(cornerRadius: 16)
    }

    private func rawSectionHeaderRow(_ section: RawSourceSectionState) -> some View {
        HStack(spacing: 8) {
            Image(systemName: section.descriptor.backend.icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(store.selectedTheme.accentColor)
            Text(section.descriptor.displayName)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(section.descriptor.backend.rawValue)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .foregroundStyle(.secondary)
            Spacer()
            if section.isLoading {
                ProgressView().scaleEffect(0.75)
            } else {
                HStack(spacing: 6) {
                    if section.errorMessage == nil {
                        Text("\(section.items.count)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let ms = section.latencyMs {
                        Text("\(ms)ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: section.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func rawResultRow(_ rawItem: RawSourceResultItem) -> some View {
        Button {
            selectedRawNav = rawItem.makeNavigationTarget(store: store)
        } label: {
            HStack(spacing: 12) {
                PosterImage(urlString: rawItem.coverURL, cornerRadius: 8)
                    .frame(width: 44, height: 62)
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(rawItem.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(rawItem.mediaKind.rawValue)
                        if let sub = rawItem.subtitle, !sub.isEmpty {
                            Text("· \(sub)")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: rawItem.mediaKind == .anime ? "play.circle" : "book.circle")
                    .foregroundStyle(store.selectedTheme.accentColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var headerView: some View {
        HStack(spacing: 10) {
            Text(query.isEmpty ? "Discover" : "Search")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                Button {
                    overlayCoordinator.showAIConcierge = true
                } label: {
                    Image(systemName: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                        .foregroundStyle(store.selectedTheme.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Koma AI")

                Menu {
                    Button {
                        overlayCoordinator.showSceneFinder = true
                    } label: {
                        Label("Scene Finder", systemImage: "viewfinder.circle.fill")
                    }

                    Button {
                        overlayCoordinator.showCommandPalette = true
                    } label: {
                        Label("Quick Jump", systemImage: "command")
                    }

                    Button {
                        overlayCoordinator.showWatchPartyHub = true
                    } label: {
                        Label("Watch Party", systemImage: "person.2.wave.2.fill")
                    }

                    Divider()

                    Button {
                        showStudio = true
                    } label: {
                        Label("Themes & Tools", systemImage: "paintpalette.fill")
                    }

                    Button {
                        showNotifications = true
                    } label: {
                        Label(
                            "Alerts & Reminders",
                            systemImage: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill"
                        )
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

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                searchMode == .directSources ? "Search chosen sources directly..." : "Anime, Manga, Manhwa, TV, Movies...",
                text: $query
            )
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .onChange(of: query) { _, newValue in
                    searchDebounceTask?.cancel()
                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if searchMode == .directSources {
                        guard !trimmed.isEmpty else {
                            rawController.sections = []
                            return
                        }
                        searchDebounceTask = Task {
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            guard !Task.isCancelled else { return }
                            rawController.runRawSearch(query: trimmed, store: store)
                        }
                        return
                    }
                    store.instantLocalSearch(query: trimmed)
                    guard !trimmed.isEmpty || store.aniListFilter.isActive else {
                        store.suwayomiSearchResults = []
                        store.directSearchResults = []
                        return
                    }
                    searchDebounceTask = Task {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        guard !Task.isCancelled else { return }
                        await runActiveSearch(recordHistory: false)
                    }
                }
                .onSubmit {
                    searchDebounceTask?.cancel()
                    if searchMode == .directSources {
                        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        rawController.runRawSearch(query: trimmed, store: store)
                    } else {
                        Task { await runActiveSearch(recordHistory: true) }
                    }
                }
            if !query.isEmpty {
                Button {
                    searchDebounceTask?.cancel()
                    query = ""
                    store.searchResults = []
                    store.annotatedSearchResults = []
                    store.suwayomiSearchResults = []
                    store.directSearchResults = []
                    rawController.sections = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(13)
        .komaEditorialCard(cornerRadius: 16)
        .frame(maxWidth: KomaLayout.isPad ? 720 : .infinity)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }

    private var suwayomiSourceToggleBar: some View {
        let hasSuwayomi = store.sourceMode.allowsLocalServers && store.suwayomiConfig.isConfigured
        let hasDirect = store.sourceMode.allowsDirectRepos && !store.directRepos.enabledMangaModules.isEmpty
        let labelText: String = {
            if hasDirect && hasSuwayomi { return "Search Direct & Suwayomi Sources" }
            if hasDirect { return "Search Direct JS Sources" }
            return "Search All Suwayomi Sources"
        }()

        return HStack {
            Button {
                searchSuwayomiSources.toggle()
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if searchSuwayomiSources && !trimmed.isEmpty {
                    Task {
                        if hasSuwayomi {
                            await store.searchAllSuwayomiSources(query: trimmed)
                        }
                        if hasDirect {
                            await store.searchAllDirectMangaSources(query: trimmed)
                        }
                    }
                } else if !searchSuwayomiSources {
                    store.suwayomiSearchResults = []
                    store.directSearchResults = []
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: hasDirect && !hasSuwayomi ? "puzzlepiece.extension.fill" : "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.bold))
                    Text(labelText)
                        .font(.caption.weight(.semibold))
                    if store.isSearchingSuwayomi || store.isSearchingDirectSources {
                        ProgressView()
                            .scaleEffect(0.7)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    searchSuwayomiSources
                        ? AnyShapeStyle(store.selectedTheme.accentGradient)
                        : AnyShapeStyle(Color.primary.opacity(0.08)),
                    in: Capsule()
                )
                .foregroundStyle(searchSuwayomiSources ? .white : .primary)
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var recentSearchesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Searches")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") {
                    store.clearRecentSearches()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(store.selectedTheme.accentColor)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.recentSearches, id: \.self) { term in
                        HStack(spacing: 6) {
                            Button {
                                query = term
                                searchDebounceTask?.cancel()
                                Task { await runActiveSearch(recordHistory: true) }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.caption2)
                                    Text(term)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.removeRecentSearch(term)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .komaEditorialCard(cornerRadius: 999)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func runActiveSearch(recordHistory: Bool = false) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || store.aniListFilter.isActive else {
            store.searchResults = []
            store.annotatedSearchResults = []
            return
        }
        let canSearchSources = !trimmed.isEmpty && searchSuwayomiSources && (store.selectedCategory == .all || store.selectedCategory == .manga)
        if canSearchSources {
            let useSuwayomi = store.canUseSuwayomi
            let useDirect = store.canUseDirectRepos && !store.directRepos.enabledMangaModules.isEmpty
            async let trackerTask: Void = store.search(query: trimmed, recordHistory: recordHistory)
            async let suwayomiTask: Void = useSuwayomi ? store.searchAllSuwayomiSources(query: trimmed) : ()
            async let directTask: Void = useDirect ? store.searchAllDirectMangaSources(query: trimmed) : ()
            _ = await (trackerTask, suwayomiTask, directTask)
        } else {
            await store.search(query: trimmed, recordHistory: recordHistory)
        }
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        let showSourceSection = searchSuwayomiSources && (store.selectedCategory == .all || store.selectedCategory == .manga)
        let showSuwayomiSection = showSourceSection && store.suwayomiConfig.isConfigured
        let showDirectSection = showSourceSection && !store.directRepos.enabledMangaModules.isEmpty
        let noSuwayomiResults = !showSuwayomiSection || (store.suwayomiSearchResults.isEmpty && !store.isSearchingSuwayomi)
        let noDirectResults = !showDirectSection || (store.directSearchResults.isEmpty && !store.isSearchingDirectSources)

        if store.displayedSearchResults.isEmpty && noSuwayomiResults && noDirectResults {
            VStack(spacing: 8) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("No results found")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 50)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                if !store.displayedAnnotatedSearchResults.isEmpty {
                    let cols = KomaLayout.isPad
                        ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                        : [GridItem(.flexible(), spacing: 12)]
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(store.displayedAnnotatedSearchResults) { entry in
                            searchResultRow(entry.item, badge: entry.badge)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if showDirectSection {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Direct JS Sources")
                                .font(.headline.weight(.bold))
                            Spacer()
                            if store.isSearchingDirectSources {
                                ProgressView()
                                    .scaleEffect(0.8)
                            } else {
                                Text("\(store.directSearchResults.count) found")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)

                        if store.directSearchResults.isEmpty && !store.isSearchingDirectSources {
                            Text("No matching manga returned by enabled Direct JS modules.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                        } else {
                            let cols = KomaLayout.isPad
                                ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                                : [GridItem(.flexible(), spacing: 12)]
                            LazyVGrid(columns: cols, spacing: 10) {
                                ForEach(store.directSearchResults, id: \.uniqueKey) { result in
                                    directSearchRow(result)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }

                if showSuwayomiSection {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Suwayomi Sources")
                                .font(.headline.weight(.bold))
                            Spacer()
                            if store.isSearchingSuwayomi {
                                ProgressView()
                                    .scaleEffect(0.8)
                            } else {
                                Text("\(store.suwayomiSearchResults.count) found")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)

                        if store.suwayomiSearchResults.isEmpty && !store.isSearchingSuwayomi {
                            Text("No matching manga returned by installed Suwayomi sources.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                        } else {
                            let cols = KomaLayout.isPad
                                ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                                : [GridItem(.flexible(), spacing: 12)]
                            LazyVGrid(columns: cols, spacing: 10) {
                                ForEach(store.suwayomiSearchResults) { manga in
                                    suwayomiSearchRow(manga)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
    }

    private func directSearchRow(_ result: DirectMediaResult) -> some View {
        NavigationLink(destination: MediaDetailView(item: store.mediaItem(from: result, category: .manga))) {
            HStack(spacing: 12) {
                PosterImage(urlString: result.coverUrl, cornerRadius: 12)
                    .frame(width: 56, height: 80)

                VStack(alignment: .leading, spacing: 5) {
                    Text(result.title)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)

                    HStack(spacing: 6) {
                        Text(result.moduleName ?? result.sourceId)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(store.selectedTheme.accentColor.opacity(0.20), in: Capsule())
                            .foregroundStyle(store.selectedTheme.accentColor)
                        Text("JS")
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .komaEditorialCard(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    private func suwayomiSearchRow(_ manga: SuwayomiManga) -> some View {
        NavigationLink(destination: MediaDetailView(item: store.mediaItem(from: manga))) {
            HStack(spacing: 12) {
                PosterImage(urlString: manga.thumbnailUrl, cornerRadius: 12)
                    .frame(width: 56, height: 80)

                VStack(alignment: .leading, spacing: 5) {
                    Text(manga.title)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)

                    HStack(spacing: 6) {
                        if let src = manga.sourceName, !src.isEmpty {
                            Text(src)
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(store.selectedTheme.accentColor.opacity(0.20), in: Capsule())
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }
                        if let count = manga.chaptersCount, count > 0 {
                            Text("\(count) ch")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if manga.inLibrary {
                            Text("In Library")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .komaEditorialCard(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var discoverFeedContent: some View {
        if store.isLoadingDiscover && store.displayedSeasonalAnime.isEmpty && store.displayedTrendingManga.isEmpty {
            ProgressView("Loading trending picks...")
                .frame(maxWidth: .infinity)
                .padding(.top, 50)
        } else {
            if (store.selectedCategory == .all || store.selectedCategory == .anime) && !store.displayedSeasonalAnime.isEmpty {
                discoverCarousel(title: "Airing This Season", items: store.displayedSeasonalAnime)
            }

            if (store.selectedCategory == .all || store.selectedCategory == .manga) && !store.displayedTrendingManga.isEmpty {
                discoverCarousel(title: "Trending Manga & Manhwa", items: store.displayedTrendingManga)
            }

            if (store.selectedCategory == .all || store.selectedCategory == .tv || store.selectedCategory == .movie)
                && !store.displayedTrendingTVMovies.isEmpty {
                discoverCarousel(title: "Trending TV & Movies", items: store.displayedTrendingTVMovies)
            }

            if store.tmdbApiKey.isEmpty && (store.selectedCategory == .tv || store.selectedCategory == .movie) {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Add your free TMDB key in Settings to browse trending TV & Movies.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            }
        }
    }

    private func discoverCarousel(title: String, items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.weight(.bold))
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(items) { item in
                        NavigationLink(destination: MediaDetailView(item: item)) {
                            DiscoverPosterCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                WatchReadLauncher.open(item)
                            } label: {
                                Label(item.category == .manga ? "Read Now" : "Watch Now", systemImage: "safari")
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
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func searchResultRow(_ item: MediaItem, badge: SearchMatchBadge? = nil) -> some View {
        HStack(spacing: 10) {
            NavigationLink(destination: MediaDetailView(
                item: item,
                preferDubOverride: store.aniListFilter.audioMode == .dub ? true : nil
            )) {
                HStack(spacing: 12) {
                    PosterImage(urlString: item.coverURL, cornerRadius: 12)
                        .frame(width: 60, height: 86)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(.primary)

                        HStack(spacing: 6) {
                            Text(item.badgeText)
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(store.selectedTheme.accentColor.opacity(0.22), in: Capsule())
                                .foregroundStyle(store.selectedTheme.accentColor)

                            if item.category == .anime && store.hasEnglishDub(item) {
                                Text("DUB")
                                    .font(.system(size: 9, weight: .heavy))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(store.selectedTheme.accentColor, in: Capsule())
                                    .foregroundStyle(.white)
                            }

                            if let year = item.year {
                                Text(String(year))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let avg = item.averageScore, avg > 0 {
                                Label("\(avg)%", systemImage: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(.yellow)
                            }
                        }

                        if let status = item.status {
                            Text(status.displayName(for: item.category))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }

                        if let badge {
                            HStack(spacing: 4) {
                                Image(systemName: badge.icon)
                                    .font(.system(size: 9, weight: .bold))
                                Text(badge.displayText)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(store.selectedTheme.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(store.selectedTheme.accentColor)
                        }
                    }
                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(.plain)

            let isBookmarked = store.isSaved(item)
            Button {
                store.toggleSaved(item, sourceHint: badge?.displayText)
            } label: {
                Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                    .font(.caption.weight(.bold))
                    .frame(width: 34, height: 34)
                    .background(
                        isBookmarked
                            ? AnyShapeStyle(store.selectedTheme.accentColor.opacity(0.18))
                            : AnyShapeStyle(Color.primary.opacity(0.08)),
                        in: Circle()
                    )
                    .foregroundStyle(isBookmarked ? store.selectedTheme.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .light), trigger: isBookmarked)

            if item.category == .anime || item.category == .manga {
                let isBellOn = store.isNotifying(item)
                Button {
                    Task { await store.toggleNotifications(for: item) }
                } label: {
                    Image(systemName: isBellOn ? "bell.fill" : "bell")
                        .font(.caption.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(
                            isBellOn
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: Circle()
                        )
                        .foregroundStyle(isBellOn ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .komaEditorialCard(cornerRadius: 16)
    }
}

private struct DiscoverPosterCard: View {
    let item: MediaItem

    var body: some View {
        KomaPosterCard(
            item: item,
            captionOverride: item.status?.displayName(for: item.category) ?? item.year.map(String.init),
            accentCaption: item.status != nil,
            width: 128
        )
    }
}

// MARK: - Shared AniList Filter Bar & Searchable Filter Sheet
struct MediaFilterBar: View {
    @EnvironmentObject var store: KomaStore
    @Binding var filter: AniListSearchFilter
    let category: MediaCategory
    @Binding var showFilterSheet: Bool
    let onFilterChanged: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showFilterSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                            .font(.caption.weight(.bold))
                        Text("Filters")
                            .font(.caption.weight(.bold))
                        if filter.activeCount > 0 {
                            Text("\(filter.activeCount)")
                                .font(.system(size: 10, weight: .heavy).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.24), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        filter.isActive
                            ? AnyShapeStyle(store.selectedTheme.accentGradient)
                            : AnyShapeStyle(Color.primary.opacity(0.08)),
                        in: Capsule()
                    )
                    .foregroundStyle(filter.isActive ? .white : .primary)
                }
                .buttonStyle(.plain)

                // Quick Dub / Sub pill for Anime / All
                if category == .anime || category == .all {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        switch filter.audioMode {
                        case .all: filter.audioMode = .dub
                        case .dub: filter.audioMode = .sub
                        case .sub: filter.audioMode = .all
                        }
                        onFilterChanged()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "waveform")
                                .font(.caption2.weight(.bold))
                            Text(filter.audioMode == .all ? "Dub / Sub" : filter.audioMode.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            filter.audioMode != .all
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: Capsule()
                        )
                        .foregroundStyle(filter.audioMode != .all ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }

                // Quick 18+ / NSFW cycle chip (only when global NSFW toggle is ON)
                if store.showNSFWContent {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        switch filter.adultFilter {
                        case .safeOnly: filter.adultFilter = .includeAdult
                        case .includeAdult: filter.adultFilter = .adultOnly
                        case .adultOnly: filter.adultFilter = .safeOnly
                        }
                        onFilterChanged()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: filter.adultFilter == .safeOnly ? "eye.slash" : "18.circle.fill")
                                .font(.caption2.weight(.bold))
                            Text(filter.adultFilter.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            filter.adultFilter != .safeOnly
                                ? AnyShapeStyle(Color.red.opacity(0.85))
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: Capsule()
                        )
                        .foregroundStyle(filter.adultFilter != .safeOnly ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }

                // Quick Isekai tag toggle
                let isIsekai = filter.tags.contains("Isekai")
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    if isIsekai {
                        filter.tags.remove("Isekai")
                    } else {
                        filter.tags.insert("Isekai")
                    }
                    onFilterChanged()
                } label: {
                    Text("Isekai")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            isIsekai
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                            in: Capsule()
                        )
                        .foregroundStyle(isIsekai ? .white : .primary)
                }
                .buttonStyle(.plain)

                // Quick Manhwa (KR) toggle for Manga / All
                if category == .all || category == .manga {
                    let isManhwa = filter.countryOfOrigin == "KR"
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        filter.countryOfOrigin = isManhwa ? nil : "KR"
                        onFilterChanged()
                    } label: {
                        Text("Manhwa")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                isManhwa
                                    ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                    : AnyShapeStyle(Color.primary.opacity(0.08)),
                                in: Capsule()
                            )
                            .foregroundStyle(isManhwa ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }

                // Quick Sort Menu
                Menu {
                    ForEach(AniListBrowseSort.allCases) { option in
                        Button {
                            filter.sort = option
                            onFilterChanged()
                        } label: {
                            Label(option.displayName, systemImage: filter.sort == option ? "checkmark" : "arrow.up.arrow.down")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption2.weight(.bold))
                        Text(filter.sort.displayName)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct MediaFilterSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @Binding var filter: AniListSearchFilter
    let category: MediaCategory
    let onApply: () -> Void

    @State private var draft: AniListSearchFilter
    @State private var filterSearchText = ""

    init(
        filter: Binding<AniListSearchFilter>,
        category: MediaCategory,
        onApply: @escaping () -> Void
    ) {
        _filter = filter
        self.category = category
        self.onApply = onApply
        _draft = State(initialValue: filter.wrappedValue)
    }

    private var isAudioSearchMatch: Bool {
        let q = filterSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return false }
        return ["dub", "dubbed", "english", "sub", "audio"].contains { $0.contains(q) || q.contains($0) }
    }

    private var matchingGenres: [String] {
        let q = filterSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = store.showNSFWContent
            ? store.availableGenres
            : store.availableGenres.filter { $0.caseInsensitiveCompare("Hentai") != .orderedSame }
        guard !q.isEmpty else { return base }
        return base.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    private var matchingTags: [AniListTagOption] {
        let q = filterSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = store.availableTags.filter { tag in
            if (!store.showNSFWContent || draft.adultFilter == .safeOnly) && tag.isAdult {
                return false
            }
            return true
        }
        guard !q.isEmpty else {
            return Array(pool.prefix(40))
        }
        return Array(pool.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || ($0.category?.localizedCaseInsensitiveContains(q) ?? false)
        }.prefix(60))
    }

    private var formatOptions: [(label: String, format: String?, country: String?)] {
        if category == .anime {
            return [
                ("TV", "TV", nil),
                ("Movie", "MOVIE", nil),
                ("OVA", "OVA", nil),
                ("ONA", "ONA", nil)
            ]
        } else if category == .manga {
            return [
                ("Manga (JP)", nil, "JP"),
                ("Manhwa (KR)", nil, "KR"),
                ("Manhua (CN)", nil, "CN"),
                ("Light Novel", "NOVEL", nil),
                ("One Shot", "ONE_SHOT", nil)
            ]
        } else {
            return [
                ("TV", "TV", nil),
                ("Movie", "MOVIE", nil),
                ("Manga (JP)", nil, "JP"),
                ("Manhwa (KR)", nil, "KR"),
                ("Manhua (CN)", nil, "CN"),
                ("Light Novel", "NOVEL", nil)
            ]
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Dedicated Filter Search Bar
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search filters, genres, or tags (e.g. isekai, adult, ecchi)...", text: $filterSearchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !filterSearchText.isEmpty {
                            Button { filterSearchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // Surface Audio filter right under the search bar when searching "dub" or "sub"
                if (category == .anime || category == .all) && isAudioSearchMatch {
                    audioFilterSection
                }

                // Content Rating (3-state isAdult — only shown when global NSFW toggle is ON)
                if store.showNSFWContent {
                    Section("Content Rating") {
                        Picker("Content Rating", selection: $draft.adultFilter) {
                            ForEach(AdultContentFilter.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                if (category == .anime || category == .all) && !isAudioSearchMatch {
                    audioFilterSection
                }

                // Sort
                Section("Sort By") {
                    Picker("Sort", selection: $draft.sort) {
                        ForEach(AniListBrowseSort.allCases) { sortOption in
                            Text(sortOption.displayName).tag(sortOption)
                        }
                    }
                }

                // Format / Origin
                Section("Format & Origin") {
                    chipGrid(items: formatOptions.map(\.label)) { label in
                        guard let opt = formatOptions.first(where: { $0.label == label }) else { return false }
                        if let fmt = opt.format { return draft.formats.contains(fmt) }
                        if let c = opt.country { return draft.countryOfOrigin == c }
                        return false
                    } onTap: { label in
                        guard let opt = formatOptions.first(where: { $0.label == label }) else { return }
                        if let fmt = opt.format {
                            if draft.formats.contains(fmt) { draft.formats.remove(fmt) } else { draft.formats.insert(fmt) }
                        } else if let c = opt.country {
                            draft.countryOfOrigin = (draft.countryOfOrigin == c) ? nil : c
                        }
                    }
                }

                // Genres
                if !matchingGenres.isEmpty {
                    Section("Genres (\(matchingGenres.count))") {
                        chipGrid(items: matchingGenres) { genre in
                            draft.genres.contains(genre)
                        } onTap: { genre in
                            if draft.genres.contains(genre) {
                                draft.genres.remove(genre)
                            } else {
                                draft.genres.insert(genre)
                            }
                        }
                    }
                }

                // Tags
                if !matchingTags.isEmpty {
                    Section("Tags (\(matchingTags.count))") {
                        chipGrid(items: matchingTags.map(\.name)) { tagName in
                            draft.tags.contains(tagName)
                        } onTap: { tagName in
                            if draft.tags.contains(tagName) {
                                draft.tags.remove(tagName)
                            } else {
                                draft.tags.insert(tagName)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") {
                        draft.reset()
                    }
                    .foregroundStyle(.red)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Apply") {
                        filter = draft
                        onApply()
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .task {
                await store.loadAniListTaxonomyIfNeeded()
            }
        }
    }

    private func chipGrid(
        items: [String],
        isSelected: @escaping (String) -> Bool,
        onTap: @escaping (String) -> Void
    ) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { label in
                let selected = isSelected(label)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onTap(label)
                } label: {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            selected
                                ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                : AnyShapeStyle(Color.primary.opacity(0.07)),
                            in: Capsule()
                        )
                        .foregroundStyle(selected ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private var audioFilterSection: some View {
        Section {
            Picker("Audio", selection: $draft.audioMode) {
                ForEach(AudioFilterMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Audio (Anime)")
        } footer: {
            Text("Dub includes complete and ongoing English dubs (MAL-Dubs + AniList English VA fallback).")
        }
    }
}
