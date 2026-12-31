import SwiftUI
import UIKit

// MARK: - Curated Liquid Glass Themes (Including App Icon Matches)
enum KomaTheme: String, CaseIterable, Identifiable {
    case prismGlass = "prism_glass"
    case prismFrost = "prism_frost"
    case midnight = "midnight"
    case oledNoir = "oled_noir"
    case sakuraVelvet = "sakura_velvet"
    case neonTokyo = "neon_tokyo"
    case emeraldZen = "emerald_zen"
    case sunsetEmber = "sunset_ember"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .prismGlass: return "Prism Glass"
        case .prismFrost: return "Prism Frost"
        case .midnight: return "Midnight Glass"
        case .oledNoir: return "OLED Noir"
        case .sakuraVelvet: return "Sakura Velvet"
        case .neonTokyo: return "Neon Tokyo"
        case .emeraldZen: return "Emerald Zen"
        case .sunsetEmber: return "Sunset Ember"
        }
    }

    var subtitle: String {
        switch self {
        case .prismGlass: return "Dark crystal icon match"
        case .prismFrost: return "Light silver icon match"
        case .midnight: return "Dynamic artwork glow"
        case .oledNoir: return "True pitch-black OLED"
        case .sakuraVelvet: return "Cherry blossom & plum"
        case .neonTokyo: return "Cyber cyan & magenta"
        case .emeraldZen: return "Calm jade & forest slate"
        case .sunsetEmber: return "Molten amber & coral"
        }
    }

    var isIconMatch: Bool {
        self == .prismGlass || self == .prismFrost
    }

    var preferredMode: AppThemeMode {
        self == .prismFrost ? .light : .dark
    }

    var usesDynamicArtwork: Bool {
        self == .midnight || self == .prismGlass
    }

    var accentColor: Color {
        switch self {
        case .prismGlass: return Color(red: 0.96, green: 0.49, blue: 0.62)
        case .prismFrost: return Color(red: 0.89, green: 0.42, blue: 0.56)
        case .midnight: return .pink
        case .oledNoir: return Color(red: 0.45, green: 0.68, blue: 1.0)
        case .sakuraVelvet: return Color(red: 1.0, green: 0.48, blue: 0.72)
        case .neonTokyo: return Color(red: 0.0, green: 0.90, blue: 0.96)
        case .emeraldZen: return Color(red: 0.24, green: 0.85, blue: 0.62)
        case .sunsetEmber: return Color(red: 1.0, green: 0.54, blue: 0.24)
        }
    }

    var secondaryColor: Color {
        switch self {
        case .prismGlass: return Color(red: 0.66, green: 0.55, blue: 0.98)
        case .prismFrost: return Color(red: 0.64, green: 0.52, blue: 0.95)
        case .midnight: return .indigo
        case .oledNoir: return Color(red: 0.28, green: 0.34, blue: 0.55)
        case .sakuraVelvet: return Color(red: 0.72, green: 0.25, blue: 0.52)
        case .neonTokyo: return Color(red: 0.96, green: 0.22, blue: 0.68)
        case .emeraldZen: return Color(red: 0.12, green: 0.54, blue: 0.46)
        case .sunsetEmber: return Color(red: 0.92, green: 0.26, blue: 0.36)
        }
    }

    var tertiaryColor: Color {
        switch self {
        case .prismGlass: return Color(red: 0.42, green: 0.88, blue: 0.96)
        case .prismFrost: return Color(red: 0.36, green: 0.82, blue: 0.94)
        case .midnight: return .purple
        case .oledNoir: return Color(red: 0.78, green: 0.86, blue: 1.0)
        case .sakuraVelvet: return Color(red: 1.0, green: 0.76, blue: 0.62)
        case .neonTokyo: return Color(red: 0.52, green: 0.24, blue: 1.0)
        case .emeraldZen: return Color(red: 0.64, green: 0.94, blue: 0.76)
        case .sunsetEmber: return Color(red: 1.0, green: 0.80, blue: 0.36)
        }
    }

    var accentGradient: LinearGradient {
        LinearGradient(
            colors: isIconMatch ? [accentColor, secondaryColor, tertiaryColor] : [accentColor, secondaryColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func baseColor(for scheme: ColorScheme) -> Color {
        switch self {
        case .prismGlass:
            return scheme == .dark ? Color(red: 0.07, green: 0.08, blue: 0.11) : Color(red: 0.88, green: 0.90, blue: 0.93)
        case .prismFrost:
            return Color(red: 0.88, green: 0.90, blue: 0.93)
        case .midnight:
            return scheme == .dark ? Color(red: 0.05, green: 0.05, blue: 0.07) : Color(red: 0.94, green: 0.95, blue: 0.98)
        case .oledNoir:
            return .black
        case .sakuraVelvet:
            return Color(red: 0.09, green: 0.04, blue: 0.08)
        case .neonTokyo:
            return Color(red: 0.04, green: 0.05, blue: 0.11)
        case .emeraldZen:
            return Color(red: 0.04, green: 0.08, blue: 0.07)
        case .sunsetEmber:
            return Color(red: 0.09, green: 0.05, blue: 0.04)
        }
    }

    func cardBorderColors(for scheme: ColorScheme) -> [Color] {
        switch self {
        case .prismGlass:
            return [
                Color.white.opacity(0.45),
                accentColor.opacity(0.48),
                secondaryColor.opacity(0.42),
                tertiaryColor.opacity(0.48)
            ]
        case .prismFrost:
            return [
                Color.white.opacity(0.95),
                accentColor.opacity(0.42),
                secondaryColor.opacity(0.38),
                tertiaryColor.opacity(0.45)
            ]
        case .oledNoir:
            return [
                Color.white.opacity(0.24),
                accentColor.opacity(0.22),
                Color.white.opacity(0.05)
            ]
        case .neonTokyo:
            return [
                accentColor.opacity(0.55),
                secondaryColor.opacity(0.45),
                tertiaryColor.opacity(0.30)
            ]
        case .sakuraVelvet, .emeraldZen, .sunsetEmber:
            return [
                accentColor.opacity(0.42),
                Color.white.opacity(0.18),
                secondaryColor.opacity(0.16)
            ]
        case .midnight:
            return [
                Color.white.opacity(scheme == .dark ? 0.32 : 0.85),
                Color.white.opacity(scheme == .dark ? 0.06 : 0.25)
            ]
        }
    }

    func cardFillColors(for scheme: ColorScheme) -> [Color] {
        switch self {
        case .prismFrost:
            return [Color.white.opacity(0.68), Color.white.opacity(0.22)]
        case .prismGlass:
            return [Color.white.opacity(0.16), tertiaryColor.opacity(0.04)]
        case .oledNoir:
            return [Color.white.opacity(0.07), Color.white.opacity(0.015)]
        default:
            return [
                Color.white.opacity(scheme == .dark ? 0.14 : 0.55),
                accentColor.opacity(scheme == .dark ? 0.04 : 0.06)
            ]
        }
    }
}

// MARK: - Offline Library Cache
enum OfflineLibraryCache {
    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("koma_library_cache_v1.json")
    }

    static func save(_ items: [MediaItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func load() -> [MediaItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([MediaItem].self, from: data) else {
            return []
        }
        return decoded
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

// MARK: - Daily Logging Streak Tracker
@MainActor
final class StreakManager {
    static let shared = StreakManager()
    private let currentKey = "koma_streak_current"
    private let bestKey = "koma_streak_best"
    private let lastDayKey = "koma_streak_last_day"

    var currentStreak: Int {
        guard let last = UserDefaults.standard.object(forKey: lastDayKey) as? Date else { return 0 }
        let cal = Calendar.current
        let diff = cal.dateComponents([.day], from: cal.startOfDay(for: last), to: cal.startOfDay(for: Date())).day ?? 99
        if diff > 1 { return 0 }
        return UserDefaults.standard.integer(forKey: currentKey)
    }

    var bestStreak: Int {
        max(UserDefaults.standard.integer(forKey: bestKey), currentStreak)
    }

    func recordActivity() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let defaults = UserDefaults.standard

        if let last = defaults.object(forKey: lastDayKey) as? Date {
            let lastDay = cal.startOfDay(for: last)
            let diff = cal.dateComponents([.day], from: lastDay, to: today).day ?? 0
            if diff == 0 {
                return
            } else if diff == 1 {
                let next = defaults.integer(forKey: currentKey) + 1
                defaults.set(next, forKey: currentKey)
                defaults.set(max(next, defaults.integer(forKey: bestKey)), forKey: bestKey)
            } else {
                defaults.set(1, forKey: currentKey)
                defaults.set(max(1, defaults.integer(forKey: bestKey)), forKey: bestKey)
            }
        } else {
            defaults.set(1, forKey: currentKey)
            defaults.set(1, forKey: bestKey)
        }
        defaults.set(today, forKey: lastDayKey)
    }
}

// MARK: - Undo Snapshot & Floating Banner
struct UndoSnapshot: Identifiable {
    let id = UUID()
    let itemId: String
    let source: MediaSource
    let anilistId: Int?
    let title: String
    let previousStatus: TrackStatus?
    let previousProgress: Int
    let previousScore: Int
    let previousSeason: Int?
    let previousEpisodeInSeason: Int?
    let summaryText: String
}

enum KomaUndoBannerPlacement: Equatable {
    case bottomTabBar
    case playerTop
}

struct KomaUndoBannerModifier: ViewModifier {
    @EnvironmentObject var store: KomaStore
    let placement: KomaUndoBannerPlacement
    let topOffset: CGFloat

    func body(content: Content) -> some View {
        let isTop = (placement == .playerTop)
        return content.overlay(alignment: isTop ? .top : .bottom) {
            if let snapshot = store.undoSnapshot {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(store.selectedTheme.accentColor)

                    Text(snapshot.summaryText)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(isTop ? Color.white : Color.primary)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.dismissUndoBanner()
                        }

                    Button {
                        Task { await store.undoLastIncrement() }
                    } label: {
                        Text("Undo")
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .background(store.selectedTheme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 9)
                .background {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    isTop ? Color.white.opacity(0.24) : Color.primary.opacity(0.16),
                                    lineWidth: 0.8
                                )
                        )
                        .shadow(color: .black.opacity(isTop ? 0.42 : 0.24), radius: 10, x: 0, y: 4)
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 16)
                .padding(.top, isTop ? topOffset : 0)
                .padding(.bottom, isTop ? 0 : 104)
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onEnded { value in
                            if isTop && value.translation.height < -8 {
                                store.dismissUndoBanner()
                            } else if !isTop && value.translation.height > 8 {
                                store.dismissUndoBanner()
                            } else if abs(value.translation.width) > 32 {
                                store.dismissUndoBanner()
                            }
                        }
                )
                .transition(.move(edge: isTop ? .top : .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: store.undoSnapshot?.id)
        .animation(.easeInOut(duration: 0.2), value: topOffset)
    }
}

extension View {
    func komaUndoBanner(
        placement: KomaUndoBannerPlacement = .bottomTabBar,
        topOffset: CGFloat = 14
    ) -> some View {
        modifier(KomaUndoBannerModifier(placement: placement, topOffset: topOffset))
    }
}

// MARK: - Custom Watch / Read Launcher
enum WatchReadLauncher {
    static let animeTemplateKey = "koma_custom_anime_url"
    static let mangaTemplateKey = "koma_custom_manga_url"
    static let tvTemplateKey = "koma_custom_tv_url"

    @MainActor
    static func open(_ item: MediaItem) {
        let encodedTitle = item.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let idStr = item.anilistId.map(String.init) ?? item.tmdbId.map(String.init) ?? ""

        let customKey: String
        switch item.category {
        case .anime: customKey = animeTemplateKey
        case .manga: customKey = mangaTemplateKey
        case .tv, .movie, .all: customKey = tvTemplateKey
        }

        let template = (UserDefaults.standard.string(forKey: customKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !template.isEmpty {
            let filled = template
                .replacingOccurrences(of: "{title}", with: encodedTitle)
                .replacingOccurrences(of: "{id}", with: idStr)
            if let url = URL(string: filled) {
                UIApplication.shared.open(url)
                return
            }
        }

        // Smart default destinations when no custom URL is configured
        let fallbackURLString: String
        switch item.category {
        case .anime:
            if let alId = item.anilistId {
                fallbackURLString = "https://anilist.co/anime/\(alId)"
            } else {
                fallbackURLString = "https://anilist.co/search/anime?search=\(encodedTitle)"
            }
        case .manga:
            fallbackURLString = "https://mangadex.org/search?q=\(encodedTitle)"
        case .tv:
            if let tmdbId = item.tmdbId {
                fallbackURLString = "https://www.themoviedb.org/tv/\(tmdbId)"
            } else {
                fallbackURLString = "https://trakt.tv/search/shows?query=\(encodedTitle)"
            }
        case .movie, .all:
            if let tmdbId = item.tmdbId {
                fallbackURLString = "https://www.themoviedb.org/movie/\(tmdbId)"
            } else {
                fallbackURLString = "https://trakt.tv/search/movies?query=\(encodedTitle)"
            }
        }

        if let url = URL(string: fallbackURLString) {
            UIApplication.shared.open(url)
        }
    }

    @MainActor
    static func openMangaDrop(_ drop: MangaDropItem) {
        let encodedTitle = drop.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let template = (UserDefaults.standard.string(forKey: mangaTemplateKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !template.isEmpty {
            let filled = template
                .replacingOccurrences(of: "{title}", with: encodedTitle)
                .replacingOccurrences(of: "{id}", with: drop.anilistId.map(String.init) ?? "")
            if let url = URL(string: filled) {
                UIApplication.shared.open(url)
                return
            }
        }

        if let url = URL(string: "https://mangadex.org/title/\(drop.mangaDexId)") {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Theme Studio, Watch/Read URLs & Cache Manager Sheet
struct KomaStudioSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage(WatchReadLauncher.animeTemplateKey) private var animeURL = ""
    @AppStorage(WatchReadLauncher.mangaTemplateKey) private var mangaURL = ""
    @AppStorage(WatchReadLauncher.tvTemplateKey) private var tvURL = ""
    @State private var cacheSizeText = ImageCacheManager.shared.formattedCacheSize()
    @State private var showAlerts = false

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: store.quickTrackItem?.coverURL,
                    accentHex: store.quickTrackItem?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        themeSection
                        launcherSection
                        storageSection
                        alertsShortcutButton
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Themes & Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showAlerts) {
                NotificationsCenterSheet()
                    .environmentObject(store)
            }
            .onAppear {
                cacheSizeText = ImageCacheManager.shared.formattedCacheSize()
            }
        }
    }

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("App Themes")
                .font(.headline.weight(.bold))

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(KomaTheme.allCases) { theme in
                    themeCard(theme)
                }
            }
        }
    }

    private func themeCard(_ theme: KomaTheme) -> some View {
        let isSelected = store.selectedTheme == theme
        let previewScheme: ColorScheme = theme.preferredMode == .light ? .light : .dark

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                store.selectedTheme = theme
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.baseColor(for: previewScheme))

                    RadialGradient(
                        colors: [theme.accentColor.opacity(0.65), .clear],
                        center: .topTrailing,
                        startRadius: 4,
                        endRadius: 90
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    RadialGradient(
                        colors: [theme.tertiaryColor.opacity(0.55), .clear],
                        center: .bottomLeading,
                        startRadius: 4,
                        endRadius: 85
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if theme.isIconMatch {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        theme.accentColor.opacity(0.22),
                                        theme.secondaryColor.opacity(0.22),
                                        theme.tertiaryColor.opacity(0.22)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }

                    // Mini glass card preview
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(theme.accentGradient)
                            .frame(width: 20, height: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule()
                                .fill(previewScheme == .dark ? Color.white.opacity(0.85) : Color.black.opacity(0.75))
                                .frame(width: 56, height: 5)
                            Capsule()
                                .fill(previewScheme == .dark ? Color.white.opacity(0.35) : Color.black.opacity(0.28))
                                .frame(width: 36, height: 4)
                        }
                        Spacer()
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: theme.cardBorderColors(for: previewScheme),
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1.2
                                    )
                            )
                    )
                    .padding(10)
                }
                .frame(height: 82)
                .overlay(alignment: .topLeading) {
                    if theme.isIconMatch {
                        Text("ICON MATCH")
                            .font(.system(size: 8, weight: .black))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(theme.accentGradient, in: Capsule())
                            .foregroundStyle(.white)
                            .padding(6)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.white, theme.accentColor)
                            .padding(6)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.displayName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(theme.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)
            }
            .padding(8)
            .liquidGlass(cornerRadius: 20)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isSelected ? theme.accentColor : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }

    private var launcherSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Watch & Read Launcher URLs", systemImage: "safari.fill")
                .font(.headline.weight(.bold))

            Text("Long-press any card to launch it. Leave blank for defaults (AniList, MangaDex, TMDB), or enter a custom URL using {title} or {id}.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                urlField("Anime URL", placeholder: "https://example.com/search?q={title}", text: $animeURL)
                urlField("Manga URL", placeholder: "https://example.com/manga?q={title}", text: $mangaURL)
                urlField("TV / Movie URL", placeholder: "https://example.com/watch?q={title}", text: $tvURL)
            }
            .padding(14)
            .liquidGlass(cornerRadius: 20)
        }
    }

    private func urlField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .keyboardType(.URL)
                .font(.footnote)
                .padding(10)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Storage & Offline Cache", systemImage: "internaldrive.fill")
                .font(.headline.weight(.bold))

            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cached Posters & Artwork")
                            .font(.subheadline.weight(.semibold))
                        Text("\(store.library.count) titles saved for instant offline launch")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(cacheSizeText)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(store.selectedTheme.accentColor)
                }

                HStack(spacing: 10) {
                    Button {
                        ImageCacheManager.shared.clearCache()
                        cacheSizeText = ImageCacheManager.shared.formattedCacheSize()
                        store.showToast("Cleared cached posters")
                    } label: {
                        Text("Clear Image Cache")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task {
                            await store.refreshAll()
                            cacheSizeText = ImageCacheManager.shared.formattedCacheSize()
                            store.showToast("Synced fresh library")
                        }
                    } label: {
                        Text("Sync Now")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .liquidGlass(cornerRadius: 20)
        }
    }

    private var alertsShortcutButton: some View {
        Button {
            showAlerts = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: store.notifications.hasAnyAlertActive ? "bell.badge.fill" : "bell.fill")
                    .font(.title3)
                    .foregroundStyle(store.selectedTheme.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alerts & Watch Reminders")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("\(store.notifications.notifiedRecords.count) followed titles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .liquidGlass(cornerRadius: 20)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Stats & Taste Dashboard Sheet
struct StatsDashboardSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    private var totalEpisodes: Int {
        store.library
            .filter { $0.category == .anime || $0.category == .tv }
            .reduce(0) { $0 + $1.progress }
    }

    private var totalChapters: Int {
        store.library
            .filter { $0.category == .manga }
            .reduce(0) { $0 + $1.progress }
    }

    private var completedMovies: Int {
        store.library.filter { $0.category == .movie && $0.status == .completed }.count
    }

    private var estimatedDays: Double {
        let animeMins = store.library.filter { $0.category == .anime }.reduce(0) { $0 + ($1.progress * 24) }
        let tvMins = store.library.filter { $0.category == .tv }.reduce(0) { $0 + ($1.progress * 42) }
        let movieMins = completedMovies * 115
        let mangaMins = totalChapters * 6
        return Double(animeMins + tvMins + movieMins + mangaMins) / 1440.0
    }

    private var meanScoreText: String {
        let scored = store.library.filter { $0.score > 0 }
        guard !scored.isEmpty else { return "—" }
        let avg = Double(scored.reduce(0) { $0 + $1.score }) / Double(scored.count) / 10.0
        return String(format: "%.1f", avg)
    }

    private var topGenres: [(String, Int)] {
        var counts: [String: Int] = [:]
        for item in store.library {
            for genre in item.genres {
                counts[genre, default: 0] += 1
            }
        }
        return counts.sorted { $0.value > $1.value }.prefix(6).map { ($0.key, $0.value) }
    }

    private var categoryCounts: [(MediaCategory, Int)] {
        let cats: [MediaCategory] = [.anime, .manga, .tv, .movie]
        return cats.map { cat in
            (cat, store.library.filter { $0.category == cat }.count)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: store.quickTrackItem?.coverURL,
                    accentHex: store.quickTrackItem?.accentHex
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        streakBanner
                        activeTimeSpentCard
                        summaryGrid
                        categoryBreakdownCard
                        if !topGenres.isEmpty {
                            topGenresCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Your Stats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var activeTimeSpentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Active Time Spent", systemImage: "hourglass")
                    .font(.headline.weight(.bold))
                Spacer()
                Text("Synced")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(store.selectedTheme.accentColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(store.selectedTheme.accentColor)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Anime Watched", systemImage: "play.tv.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(WatchTimeTracker.formatDuration(store.watchTime.totalAnimeSeconds))
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    Text("Today \(WatchTimeTracker.formatDuration(store.watchTime.todayAnimeSeconds)) · Week \(WatchTimeTracker.formatDuration(store.watchTime.thisWeekAnimeSeconds))")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Label("Manga Read", systemImage: "book.pages.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(WatchTimeTracker.formatDuration(store.watchTime.totalMangaSeconds))
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    Text("Today \(WatchTimeTracker.formatDuration(store.watchTime.todayMangaSeconds)) · Week \(WatchTimeTracker.formatDuration(store.watchTime.thisWeekMangaSeconds))")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(16)
        .liquidGlass(cornerRadius: 22)
    }

    private var streakBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "flame.fill")
                .font(.system(size: 32))
                .foregroundStyle(store.selectedTheme.accentGradient)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(StreakManager.shared.currentStreak)-Day Logging Streak")
                    .font(.headline.weight(.bold))
                Text("Best streak: \(StreakManager.shared.bestStreak) days · \(store.library.count) titles tracked")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .liquidGlass(cornerRadius: 22)
    }

    private var summaryGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: cols, spacing: 12) {
            statTile(title: "Episodes", value: "\(totalEpisodes)", icon: "play.tv.fill")
            statTile(title: "Chapters", value: "\(totalChapters)", icon: "book.closed.fill")
            statTile(title: "Days Spent", value: String(format: "%.1fd", estimatedDays), icon: "clock.fill")
            statTile(title: "Mean Score", value: meanScoreText, icon: "star.fill")
        }
    }

    private func statTile(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(store.selectedTheme.accentColor)
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .liquidGlass(cornerRadius: 20)
    }

    private var categoryBreakdownCard: some View {
        let total = max(store.library.count, 1)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Library Mix")
                .font(.headline.weight(.bold))

            ForEach(categoryCounts, id: \.0.id) { cat, count in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label(cat.rawValue, systemImage: cat.icon)
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text("\(count)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(count) / Double(total))
                        .tint(store.selectedTheme.accentColor)
                }
            }
        }
        .padding(16)
        .liquidGlass(cornerRadius: 22)
    }

    private var topGenresCard: some View {
        let maxCount = max(topGenres.first?.1 ?? 1, 1)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Top Genres")
                .font(.headline.weight(.bold))

            ForEach(topGenres, id: \.0) { genre, count in
                HStack(spacing: 10) {
                    Text(genre)
                        .font(.caption.weight(.semibold))
                        .frame(width: 96, alignment: .leading)
                        .lineLimit(1)
                    ProgressView(value: Double(count) / Double(maxCount))
                        .tint(store.selectedTheme.secondaryColor)
                    Text("\(count)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .trailing)
                }
            }
        }
        .padding(16)
        .liquidGlass(cornerRadius: 22)
    }
}

// MARK: - Pick For Me Backlog Shuffler Sheet
struct PickForMeSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss
    @State private var picked: MediaItem?

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(
                    imageURL: picked?.coverURL,
                    accentHex: picked?.accentHex
                )

                VStack(spacing: 20) {
                    if let item = picked {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 16) {
                                PosterImage(urlString: item.coverURL, cornerRadius: 22)
                                    .frame(width: 190, height: 270)
                                    .shadow(color: .black.opacity(0.35), radius: 20, y: 10)

                                VStack(spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text(item.badgeText)
                                            .font(.system(size: 10, weight: .heavy))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(store.selectedTheme.accentGradient, in: Capsule())
                                            .foregroundStyle(.white)
                                        if let year = item.year {
                                            Text(String(year))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        if let avg = item.averageScore, avg > 0 {
                                            Label("\(avg)%", systemImage: "star.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.yellow)
                                        }
                                    }

                                    Text(item.title)
                                        .font(.title2.weight(.bold))
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 16)

                                    if !item.synopsis.isEmpty {
                                        Text(item.synopsis)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(4)
                                            .multilineTextAlignment(.center)
                                            .padding(.horizontal, 20)
                                    }
                                }

                                VStack(spacing: 10) {
                                    NavigationLink(destination: MediaDetailView(item: item)) {
                                        Text("Open Details & Start")
                                            .font(.subheadline.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 13)
                                            .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                            .foregroundStyle(.white)
                                    }
                                    .buttonStyle(.plain)

                                    HStack(spacing: 10) {
                                        Button {
                                            spinAgain()
                                        } label: {
                                            Label("Spin Again", systemImage: "shuffle")
                                                .font(.subheadline.weight(.semibold))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 11)
                                                .liquidGlass(cornerRadius: 14)
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            WatchReadLauncher.open(item)
                                        } label: {
                                            Label(item.category == .manga ? "Read" : "Watch", systemImage: "safari")
                                                .font(.subheadline.weight(.semibold))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 11)
                                                .liquidGlass(cornerRadius: 14)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                            .padding(.top, 14)
                            .padding(.bottom, 30)
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "tray")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text("No titles in Plan to Watch & Read")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                            Text("Add a few titles to your Planned list and spin again.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Pick For Me")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                if picked == nil {
                    picked = store.pickRandomPlanned(excludingId: nil)
                }
            }
        }
    }

    private func spinAgain() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            picked = store.pickRandomPlanned(excludingId: picked?.id)
        }
    }
}

// MARK: - TMDB Trending Discover Service (Zero Anime Overlap)
final class DiscoverService {
    func fetchTrendingTMDB(tmdbKey: String, includeAdult: Bool = false) async -> [MediaItem] {
        let key = tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return [] }

        async let tvList = fetchEndpoint(path: "trending/tv/week", category: .tv, apiKey: key, includeAdult: includeAdult)
        async let movieList = fetchEndpoint(path: "trending/movie/week", category: .movie, apiKey: key, includeAdult: includeAdult)
        let (tvs, movies) = await (tvList, movieList)

        var merged: [MediaItem] = []
        let count = max(tvs.count, movies.count)
        for idx in 0..<count {
            if idx < tvs.count { merged.append(tvs[idx]) }
            if idx < movies.count { merged.append(movies[idx]) }
        }
        return merged
    }

    private func fetchEndpoint(path: String, category: MediaCategory, apiKey: String, includeAdult: Bool) async -> [MediaItem] {
        var comps = URLComponents(string: "https://api.themoviedb.org/3/\(path)")
        comps?.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "include_adult", value: includeAdult ? "true" : "false")
        ]
        guard let url = comps?.url else { return [] }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            let decoded = try JSONDecoder().decode(TMDBTrendingResponse.self, from: data)
            return decoded.results.compactMap { entry in
                if !includeAdult && entry.adult == true { return nil }
                let isAnime = (entry.genre_ids ?? []).contains(16) && (entry.origin_country ?? []).contains("JP")
                if isAnime { return nil }

                let title = entry.title ?? entry.name ?? "Untitled"
                let dateStr = entry.release_date ?? entry.first_air_date ?? ""
                let year = Int(dateStr.prefix(4))
                let poster = entry.poster_path.map { "https://image.tmdb.org/t/p/w500\($0)" }
                let backdrop = entry.backdrop_path.map { "https://image.tmdb.org/t/p/w780\($0)" }
                let avgScore = entry.vote_average.map { Int(($0 * 10.0).rounded()) }

                return MediaItem(
                    id: "tmdb-\(category.rawValue.lowercased())-\(entry.id)",
                    source: .trakt,
                    category: category,
                    anilistId: nil,
                    traktId: nil,
                    tmdbId: entry.id,
                    title: title,
                    subtitle: category == .tv ? "TV Series" : "Movie",
                    synopsis: entry.overview ?? "No synopsis available.",
                    coverURL: poster,
                    bannerURL: backdrop ?? poster,
                    accentHex: nil,
                    status: nil,
                    progress: 0,
                    totalCount: nil,
                    currentSeason: nil,
                    currentEpisodeInSeason: nil,
                    score: 0,
                    averageScore: avgScore,
                    year: year,
                    format: category == .tv ? "TV" : "MOVIE",
                    countryOfOrigin: entry.origin_country?.first,
                    genres: [],
                    updatedAt: Date.distantPast,
                    nextAiringEpisode: nil,
                    nextAiringAt: nil,
                    relations: [],
                    isAdult: entry.adult
                )
            }
        } catch {
            return []
        }
    }
}

private struct TMDBTrendingResponse: Decodable {
    let results: [TMDBTrendingItem]
}

private struct TMDBTrendingItem: Decodable {
    let id: Int
    let title: String?
    let name: String?
    let overview: String?
    let poster_path: String?
    let backdrop_path: String?
    let vote_average: Double?
    let release_date: String?
    let first_air_date: String?
    let genre_ids: [Int]?
    let origin_country: [String]?
    let adult: Bool?
}
