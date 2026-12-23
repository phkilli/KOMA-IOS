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

struct RootTabView: View {
    @EnvironmentObject var store: KomaStore
    @State private var selectedTab: KomaTab = .home
    @State private var presentedQuickItem: MediaItem?
    @State private var showSettings = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ZStack(alignment: .bottom) {
            // Active Tab Content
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
                if !store.unreachableServers.isEmpty && !store.offlineBannerDismissed {
                    tailscaleOfflineBanner
                        .padding(.top, 6)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.unreachableServers)
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.offlineBannerDismissed)

            // Floating Liquid Glass Dock (Quick-Track Pill + Tab Bar)
            VStack(spacing: 10) {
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

                if let quickItem = store.quickTrackItem {
                    QuickTrackPill(
                        item: quickItem,
                        onTapCard: { presentedQuickItem = quickItem },
                        onIncrement: {
                            Task { await store.quickIncrement(quickItem) }
                        }
                    )
                }

                floatingGlassTabBar
            }
            .padding(.bottom, 6)
        }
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
        .frame(maxWidth: horizontalSizeClass == .regular ? 520 : .infinity)
        .padding(.horizontal, 18)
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
        .frame(maxWidth: horizontalSizeClass == .regular ? 560 : .infinity)
    }
}
