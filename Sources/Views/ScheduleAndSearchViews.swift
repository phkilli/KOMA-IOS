import SwiftUI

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
        HStack(spacing: 8) {
            Text(store.selectedCategory == .manga ? "Latest Drops" : "Schedule")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Spacer()
            Button { showStudio = true } label: {
                Image(systemName: "paintpalette.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                    .foregroundStyle(store.selectedTheme.accentColor)
            }
            .buttonStyle(.plain)

            Button { showNotifications = true } label: {
                Image(systemName: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                    .foregroundStyle(store.notifications.hasAnyAlertActive ? store.selectedTheme.accentColor : .primary)
            }
            .buttonStyle(.plain)

            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
            }
            .foregroundStyle(.primary)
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
                        ForEach(drops) { drop in
                            mangaDropRow(drop)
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
                ForEach(entries) { entry in
                    scheduleRow(entry)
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
struct SearchView: View {
    @EnvironmentObject var store: KomaStore
    @Binding var showSettings: Bool
    @State private var query = ""
    @State private var searchSuwayomiSources = false
    @State private var showNotifications = false
    @State private var showStudio = false

    private var backdropItem: MediaItem? {
        store.displayedSearchResults.first ?? store.seasonalAnime.first ?? store.trendingManga.first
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

                        CategoryAndSortBar(showSort: false)
                            .onChange(of: store.selectedCategory) { _, _ in
                                if !query.isEmpty {
                                    Task { await runActiveSearch() }
                                }
                            }

                        if store.suwayomiConfig.isConfigured && (store.selectedCategory == .all || store.selectedCategory == .manga) {
                            suwayomiSourceToggleBar
                        }

                        if store.isSearching && (!searchSuwayomiSources || store.displayedSearchResults.isEmpty) {
                            ProgressView("Searching trackers...")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            searchResultsContent
                        } else {
                            discoverFeedContent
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
        }
    }

    private var headerView: some View {
        HStack(spacing: 8) {
            Text(query.isEmpty ? "Discover" : "Search")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Spacer()
            Button { showStudio = true } label: {
                Image(systemName: "paintpalette.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                    .foregroundStyle(store.selectedTheme.accentColor)
            }
            .buttonStyle(.plain)

            Button { showNotifications = true } label: {
                Image(systemName: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                    .foregroundStyle(store.notifications.hasAnyAlertActive ? store.selectedTheme.accentColor : .primary)
            }
            .buttonStyle(.plain)

            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
            }
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Anime, Manga, Manhwa, TV, Movies...", text: $query)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .onSubmit {
                    Task { await runActiveSearch() }
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    store.searchResults = []
                    store.suwayomiSearchResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(13)
        .komaEditorialCard(cornerRadius: 16)
        .padding(.horizontal, 16)
    }

    private var suwayomiSourceToggleBar: some View {
        HStack {
            Button {
                searchSuwayomiSources.toggle()
                if searchSuwayomiSources && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Task { await store.searchAllSuwayomiSources(query: query) }
                } else if !searchSuwayomiSources {
                    store.suwayomiSearchResults = []
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.bold))
                    Text("Search All Suwayomi Sources")
                        .font(.caption.weight(.semibold))
                    if store.isSearchingSuwayomi {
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

    private func runActiveSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if searchSuwayomiSources && store.suwayomiConfig.isConfigured && (store.selectedCategory == .all || store.selectedCategory == .manga) {
            async let trackerTask: Void = store.search(query: trimmed)
            async let suwayomiTask: Void = store.searchAllSuwayomiSources(query: trimmed)
            _ = await (trackerTask, suwayomiTask)
        } else {
            await store.search(query: trimmed)
        }
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        let showSuwayomiSection = searchSuwayomiSources && (store.selectedCategory == .all || store.selectedCategory == .manga)

        if store.displayedSearchResults.isEmpty && (!showSuwayomiSection || (store.suwayomiSearchResults.isEmpty && !store.isSearchingSuwayomi)) {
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
                if !store.displayedSearchResults.isEmpty {
                    LazyVStack(spacing: 12) {
                        ForEach(store.displayedSearchResults) { item in
                            searchResultRow(item)
                        }
                    }
                    .padding(.horizontal, 16)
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
                            LazyVStack(spacing: 10) {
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
        if store.isLoadingDiscover && store.seasonalAnime.isEmpty && store.trendingManga.isEmpty {
            ProgressView("Loading trending picks...")
                .frame(maxWidth: .infinity)
                .padding(.top, 50)
        } else {
            if (store.selectedCategory == .all || store.selectedCategory == .anime) && !store.seasonalAnime.isEmpty {
                discoverCarousel(title: "Airing This Season", items: store.seasonalAnime)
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

    private func searchResultRow(_ item: MediaItem) -> some View {
        HStack(spacing: 10) {
            NavigationLink(destination: MediaDetailView(item: item)) {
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
                    }
                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(.plain)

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
