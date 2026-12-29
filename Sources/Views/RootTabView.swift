import SwiftUI

enum KomaTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case anime = "Anime"
    case manga = "Manga"
    case schedule = "Schedule"
    case search = "Search"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .anime: return "play.tv.fill"
        case .manga: return "book.closed.fill"
        case .schedule: return "calendar"
        case .search: return "magnifyingglass"
        }
    }
}

private enum IPadDestination: String, CaseIterable, Identifiable {
    case home = "Home"
    case library = "Library"
    case anime = "Anime"
    case manga = "Manga"
    case schedule = "Schedule"
    case search = "Search"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "books.vertical.fill"
        case .anime: return "play.tv.fill"
        case .manga: return "book.closed.fill"
        case .schedule: return "calendar"
        case .search: return "magnifyingglass"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootTabView: View {
    @EnvironmentObject var store: KomaStore
    @State private var selectedTab: KomaTab = .home
    @State private var iPadDestination: IPadDestination = .home
    @State private var isSidebarCollapsed = false
    @State private var showPortraitDrawer = false
    @State private var presentedQuickItem: MediaItem?
    @State private var showSettings = false
    @State private var showOfflineDownloads = false
    @State private var localSync = LocalSyncService.shared
    @State private var handoffPlayerContext: AnimePlayerLaunchContext? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if KomaLayout.isPad {
                    iPadShell
                } else {
                    iPhoneShell
                }
            }

            if let handoff = localSync.incomingHandoff {
                incomingHandoffBanner(handoff)
                    .padding(.top, 10)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: localSync.incomingHandoff)
        .sheet(item: $presentedQuickItem) { item in
            NavigationStack {
                MediaDetailView(item: item)
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
            }
        }
        .sheet(isPresented: $showOfflineDownloads) {
            EpisodeDownloadsManagerSheet()
                .environmentObject(store)
        }
        .fullScreenCover(item: $handoffPlayerContext) { ctx in
            AnimePlayerView(context: ctx)
                .environmentObject(store)
        }
    }

    private func incomingHandoffBanner(_ payload: DeviceHandoffPayload) -> some View {
        HStack(spacing: 12) {
            Image(systemName: payload.kind == .anime ? "play.tv.fill" : "book.closed.fill")
                .font(.headline)
                .foregroundStyle(store.selectedTheme.accentColor)
                .frame(width: 36, height: 36)
                .background(store.selectedTheme.accentColor.opacity(0.18), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("Handoff from \(payload.senderName)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(payload.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                if payload.kind == .anime, let ep = payload.episodeNumber {
                    let ts = Int((payload.timestampSeconds ?? 0).rounded())
                    Text(String(format: "Ep. %d · %02d:%02d (%@)", ep, ts / 60, ts % 60, payload.isDub ? "Dub" : "Sub"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if let ch = payload.chapterNumber {
                    Text(String(format: "Ch. %.1f · Page %d", ch, (payload.pageIndex ?? 0) + 1))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            Button("Resume") {
                acceptHandoff(payload)
            }
            .font(.caption.weight(.bold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(store.selectedTheme.accentColor, in: Capsule())
            .foregroundStyle(.white)
            .buttonStyle(.plain)

            Button {
                localSync.incomingHandoff = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(store.selectedTheme.accentColor.opacity(0.55), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }

    private func acceptHandoff(_ payload: DeviceHandoffPayload) {
        localSync.incomingHandoff = nil

        let matchedItem = store.library.first { item in
            if let alId = payload.anilistId, item.anilistId == alId { return true }
            return item.title.caseInsensitiveCompare(payload.title) == .orderedSame
        }

        let targetItem = matchedItem ?? MediaItem(
            id: payload.anilistId.map { "al-\($0)" } ?? "handoff-\(payload.id.uuidString)",
            source: .anilist,
            category: payload.kind == .anime ? .anime : .manga,
            anilistId: payload.anilistId,
            traktId: nil,
            tmdbId: nil,
            title: payload.title,
            subtitle: nil,
            synopsis: "",
            coverURL: payload.coverURL,
            bannerURL: payload.coverURL,
            accentHex: nil,
            status: .current,
            progress: payload.episodeNumber ?? Int(floor(payload.chapterNumber ?? 0)),
            totalCount: nil,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: 0,
            averageScore: nil,
            year: nil,
            format: payload.kind == .anime ? "TV" : "MANGA",
            countryOfOrigin: "JP",
            genres: [],
            updatedAt: Date(),
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: []
        )

        if payload.kind == .anime {
            let epNum = max(1, payload.episodeNumber ?? 1)
            let directMod = payload.providerId.flatMap { store.directRepos.module(byId: $0) }
            handoffPlayerContext = AnimePlayerLaunchContext(
                item: targetItem,
                episodes: [SeanimeEpisode(number: epNum, title: nil, image: nil, description: nil)],
                initialEpisodeNumber: epNum,
                initialProvider: payload.providerId ?? "",
                initialDub: payload.isDub,
                providers: store.seanimeProviders,
                directModule: directMod,
                initialStartSeconds: payload.timestampSeconds,
                handoffStreamURL: payload.sourceURL
            )
        } else {
            if let ch = payload.chapterNumber {
                let existingChapterId = store.sourceMappings.mangaMapping(for: targetItem)?.lastChapterId ?? 0
                store.sourceMappings.updateMangaReadingProgress(
                    for: targetItem,
                    chapterId: existingChapterId,
                    chapterNumber: ch,
                    pageIndex: payload.pageIndex ?? 0,
                    scrollOffset: 0
                )
            }
            presentedQuickItem = targetItem
            store.showToast("Loaded \(payload.title) from \(payload.senderName)")
        }
    }

    // MARK: - iPhone Shell (Unchanged)
    private var iPhoneShell: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selectedTab {
                case .home:
                    HomeView(showSettings: $showSettings)
                case .anime:
                    AnimeHubView(showSettings: $showSettings)
                case .manga:
                    MangaHubView(showSettings: $showSettings)
                case .schedule:
                    ScheduleView(showSettings: $showSettings)
                case .search:
                    SearchView(showSettings: $showSettings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if store.isEffectivelyOffline {
                    offlineModeBanner
                        .padding(.top, 6)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if store.sourceMode.allowsLocalServers && !store.unreachableServers.isEmpty && !store.offlineBannerDismissed {
                    tailscaleOfflineBanner
                        .padding(.top, 6)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.unreachableServers)
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.offlineBannerDismissed)

            VStack(spacing: 10) {
                floatingStatusPills(showQuickTrack: true)
                floatingGlassTabBar
            }
            .padding(.bottom, 6)
        }
    }

    // MARK: - Native iPadOS Adaptive Shell (Landscape Sidebar / Portrait Top Pill + Drawer)
    private var iPadShell: some View {
        GeometryReader { geo in
            let isLandscapeSidebar = geo.size.width >= 900 && geo.size.width > geo.size.height

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if isLandscapeSidebar && !isSidebarCollapsed {
                        iPadSidebar
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    ZStack(alignment: .bottom) {
                        iPadContentView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        VStack(spacing: 10) {
                            floatingStatusPills(showQuickTrack: iPadDestination != .settings)
                        }
                        .padding(.bottom, 14)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        VStack(spacing: 8) {
                            if !isLandscapeSidebar {
                                iPadPortraitTopBar
                                    .padding(.top, 6)
                                    .padding(.horizontal, 16)
                            } else if isSidebarCollapsed {
                                HStack {
                                    Button {
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                                            isSidebarCollapsed = false
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "sidebar.left")
                                            Text("KOMA")
                                                .font(.caption.weight(.black))
                                                .tracking(2)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .liquidGlass(cornerRadius: 20)
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                }
                                .padding(.top, 8)
                                .padding(.horizontal, 16)
                            }

                            if store.isEffectivelyOffline {
                                offlineModeBanner
                                    .padding(.horizontal, 16)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            } else if store.sourceMode.allowsLocalServers && !store.unreachableServers.isEmpty && !store.offlineBannerDismissed {
                                tailscaleOfflineBanner
                                    .padding(.horizontal, 16)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isLandscapeSidebar)
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isSidebarCollapsed)
                .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.unreachableServers)
                .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.offlineBannerDismissed)

                if !isLandscapeSidebar && showPortraitDrawer {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                showPortraitDrawer = false
                            }
                        }

                    iPadSidebar
                        .shadow(color: .black.opacity(0.32), radius: 24, x: 8, y: 0)
                        .transition(.move(edge: .leading))
                        .zIndex(20)
                }
            }
            .onChange(of: showSettings) { _, newValue in
                if newValue {
                    showSettings = false
                    iPadDestination = .settings
                }
            }
        }
    }

    @ViewBuilder
    private var iPadContentView: some View {
        let topPad: CGFloat = 56
        Group {
            switch iPadDestination {
            case .home:
                HomeView(showSettings: $showSettings)
            case .library:
                LibraryView(showSettings: $showSettings)
            case .anime:
                AnimeHubView(showSettings: $showSettings)
            case .manga:
                MangaHubView(showSettings: $showSettings)
            case .schedule:
                ScheduleView(showSettings: $showSettings)
            case .search:
                SearchView(showSettings: $showSettings)
            case .settings:
                NavigationStack {
                    SettingsView()
                }
            }
        }
        .safeAreaInset(edge: .top) {
            Color.clear.frame(height: showPortraitDrawer ? 0 : topPad)
        }
    }

    private var iPadSidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("コマ")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(4)
                        .foregroundStyle(store.selectedTheme.accentColor)
                    Text("KOMA")
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .tracking(4)
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        if showPortraitDrawer {
                            showPortraitDrawer = false
                        } else {
                            isSidebarCollapsed = true
                        }
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(IPadDestination.allCases) { dest in
                        let selected = iPadDestination == dest
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                iPadDestination = dest
                                showPortraitDrawer = false
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: dest.icon)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 22)
                                Text(dest.rawValue)
                                    .font(.subheadline.weight(selected ? .bold : .semibold))
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(
                                Group {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(store.selectedTheme.accentGradient)
                                    } else {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(Color.clear)
                                    }
                                }
                            )
                            .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(serverHealthColor)
                        .frame(width: 8, height: 8)
                    Text(serverHealthLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Menu {
                    ForEach(KomaSourceMode.allCases) { mode in
                        Button {
                            store.sourceMode = mode
                        } label: {
                            Label(mode.displayName, systemImage: store.sourceMode == mode ? "checkmark" : "antenna.radiowaves.left.and.right")
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption.weight(.bold))
                        Text(store.sourceMode.shortLabel)
                            .font(.caption.weight(.bold))
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.primary)
                }

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    store.showNSFWContent.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: store.showNSFWContent ? "18.circle.fill" : "eye.slash")
                            .font(.caption.weight(.bold))
                        Text(store.showNSFWContent ? "NSFW: Shown" : "NSFW: Hidden")
                            .font(.caption.weight(.bold))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        store.showNSFWContent
                            ? Color.red.opacity(0.20)
                            : Color.primary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .foregroundStyle(store.showNSFWContent ? .red : .secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
        .frame(width: 248)
        .frame(maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(KomaSurface.hairline(for: scheme))
                .frame(width: 0.5)
        }
    }

    private var iPadPortraitTopBar: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    showPortraitDrawer.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach([IPadDestination.home, .library, .anime, .manga, .schedule, .search], id: \.self) { dest in
                        let selected = iPadDestination == dest
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                iPadDestination = dest
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: dest.icon)
                                    .font(.caption.weight(.semibold))
                                Text(dest.rawValue)
                                    .font(.caption.weight(.bold))
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                selected
                                    ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                    : AnyShapeStyle(Color.clear),
                                in: Capsule()
                            )
                            .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                store.showNSFWContent.toggle()
            } label: {
                Image(systemName: store.showNSFWContent ? "18.circle.fill" : "eye.slash")
                    .font(.caption.weight(.bold))
                    .frame(width: 32, height: 32)
                    .background(store.showNSFWContent ? Color.red.opacity(0.18) : Color.primary.opacity(0.08), in: Circle())
                    .foregroundStyle(store.showNSFWContent ? .red : .secondary)
            }
            .buttonStyle(.plain)

            Button {
                iPadDestination = .settings
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.caption.weight(.bold))
                    .frame(width: 32, height: 32)
                    .background(iPadDestination == .settings ? store.selectedTheme.accentColor.opacity(0.22) : Color.primary.opacity(0.08), in: Circle())
                    .foregroundStyle(iPadDestination == .settings ? store.selectedTheme.accentColor : .primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlass(cornerRadius: 24)
        .frame(maxWidth: 740)
    }

    private var serverHealthColor: Color {
        if store.isEffectivelyOffline { return .orange }
        if !store.sourceMode.allowsLocalServers { return store.selectedTheme.accentColor }
        if !store.unreachableServers.isEmpty { return .orange }
        if store.suwayomiConfig.isConfigured || store.seanimeConfig.isConfigured { return .green }
        return .gray.opacity(0.55)
    }

    private var serverHealthLabel: String {
        if store.isEffectivelyOffline { return "Offline Mode" }
        if !store.sourceMode.allowsLocalServers { return "Direct Repos Only" }
        if !store.unreachableServers.isEmpty {
            return "Offline: \(store.unreachableServers.sorted().joined(separator: ", "))"
        }
        if store.suwayomiConfig.isConfigured || store.seanimeConfig.isConfigured {
            return "Servers Connected"
        }
        return "No Local Servers"
    }

    // MARK: - Shared Floating Pills
    @ViewBuilder
    private func floatingStatusPills(showQuickTrack: Bool) -> some View {
        if let pending = store.pendingExternalMark {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mark Ep. \(pending.episodeNumber) watched?")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    Text(pending.item.title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Mark Watched") {
                    let target = pending
                    store.pendingExternalMark = nil
                    Task {
                        await store.completeAnimeEpisode(item: target.item, episodeNumber: target.episodeNumber)
                    }
                }
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(store.selectedTheme.accentGradient, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)

                Button {
                    store.pendingExternalMark = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .padding(6)
                        .background(Color.primary.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .liquidGlass(cornerRadius: 20)
            .frame(maxWidth: KomaLayout.isPad ? 480 : .infinity)
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }

        if let toast = store.toastMessage {
            Text(toast)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }

        if showQuickTrack, let quickItem = store.quickTrackItem {
            QuickTrackPill(
                item: quickItem,
                onTapCard: { presentedQuickItem = quickItem },
                onIncrement: {
                    Task { await store.quickIncrement(quickItem) }
                }
            )
            .frame(maxWidth: KomaLayout.isPad ? 480 : .infinity)
        }
    }

    private var floatingGlassTabBar: some View {
        HStack(spacing: 0) {
            ForEach(KomaTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 18, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        Group {
                            if isSelected {
                                Capsule()
                                    .fill(Color.primary.opacity(scheme == .dark ? 0.16 : 0.10))
                                    .padding(.horizontal, 4)
                            }
                        }
                    )
                    .foregroundStyle(isSelected ? store.selectedTheme.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .liquidGlass(cornerRadius: 32)
        .padding(.horizontal, 18)
    }

    private var offlineModeBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(store.selectedTheme.accentColor)

            Text("Offline Mode — Showing Downloaded Content")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)

            Spacer(minLength: 4)

            Button {
                showOfflineDownloads = true
            } label: {
                Text("Downloads")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(store.selectedTheme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlass(cornerRadius: 18)
        .frame(maxWidth: KomaLayout.isPad ? 560 : .infinity)
    }

    private var tailscaleOfflineBanner: some View {
        let serverNames = store.unreachableServers.sorted().joined(separator: " & ")
        return HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(.orange)

            Text("\(serverNames) unreachable — check Tailscale")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)

            Spacer(minLength: 4)

            Button {
                Task { await store.retryUnreachableServers() }
            } label: {
                if store.isRetryingServers {
                    ProgressView()
                        .scaleEffect(0.7)
                } else {
                    Text("Retry")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(store.selectedTheme.accentGradient, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .disabled(store.isRetryingServers)

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    store.offlineBannerDismissed = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(5)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlass(cornerRadius: 18)
        .frame(maxWidth: KomaLayout.isPad ? 560 : .infinity)
    }
}
