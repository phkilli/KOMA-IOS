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

                        if store.auth.aniListToken == nil && store.auth.traktToken == nil && store.library.isEmpty {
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
                            plannedSection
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
    private var completedSection: some View {
        let completed = store.filteredItems(status: .completed)
        if !completed.isEmpty {
            sectionHeader("Recently Completed", subtitle: "\(completed.count) finished")
            horizontalPosterStrip(completed)
        }
    }

    private func headerRow(title: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Spacer()
            if store.isLoading {
                ProgressView()
                    .scaleEffect(0.85)
            }
            headerCircleButton(icon: "bookmark.fill", tint: store.visibleSavedForLater.isEmpty ? .primary : store.selectedTheme.accentColor) {
                showSavedSheet = true
            }
            headerCircleButton(icon: "chart.bar.fill", tint: .primary) { showStats = true }
            headerCircleButton(icon: "paintpalette.fill", tint: store.selectedTheme.accentColor) { showStudio = true }
            headerCircleButton(
                icon: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill",
                tint: store.notifications.hasAnyAlertActive ? store.selectedTheme.accentColor : .primary
            ) { showAlerts = true }
            headerCircleButton(icon: "gearshape.fill", tint: .primary) { showSettings = true }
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

    private var onboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Welcome to Koma", systemImage: "sparkles")
                .font(.title3.weight(.bold))
            Text("Connect AniList for Anime, Manga, Manhwa & Light Novels, and Trakt + TMDB for TV Shows & Movies—with zero overlap.")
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
    @State private var savedMediaFilter: SavedMediaType? = nil
    @State private var savedSort: SavedSortOption = .recentlyAdded
    @State private var startedSavedDestination: MediaItem? = nil
    @State private var containerWidth: CGFloat = 390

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
                        if !showSavedSegment {
                            CategoryAndSortBar()
                        }
                        statusBar
                        if showSavedSegment {
                            savedFilterBar
                        }
                        filterField
                        if showSavedSegment {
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
            .sheet(isPresented: $showSavedSheet) {
                SavedLibrarySheet().environmentObject(store)
            }
            .sheet(isPresented: $showDownloads) {
                DownloadsSheet().environmentObject(store)
            }
            .navigationDestination(item: $startedSavedDestination) { item in
                MediaDetailView(item: item)
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text("Library")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Spacer()
            if store.selectedLibraryStatus == .planning {
                Button { showPickForMe = true } label: {
                    Image(systemName: "shuffle")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(store.selectedTheme.accentGradient, in: Circle())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            Button { showDownloads = true } label: {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                    .foregroundStyle(
                        (!store.offlineChapters.downloadedChapters.isEmpty || store.offlineChapters.pendingSyncCount > 0)
                        ? store.selectedTheme.accentColor
                        : .primary
                    )
            }
            .buttonStyle(.plain)

            Button { showStats = true } label: {
                Image(systemName: "chart.bar.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
            }
            .foregroundStyle(.primary)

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
            }
            .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var statusBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showSavedSegment = true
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

                ForEach(TrackStatus.allCases) { status in
                    let active = !showSavedSegment && store.selectedLibraryStatus == status
                    let count = store.filteredItems(status: status).count
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            showSavedSegment = false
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
        let base = store.filteredItems(status: store.selectedLibraryStatus)
        guard !localFilterText.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(localFilterText) }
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
