import SwiftUI
import UIKit

// MARK: - Editorial Media Detail Screen (Stretching Artwork Header + Local Timestamp Resume)
struct MediaDetailView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let item: MediaItem
    let preferDubOverride: Bool?
    let pinnedRawSource: PinnedRawSourceContext?

    @State private var status: TrackStatus
    @State private var progress: Int
    @State private var score: Double // 0...100
    @State private var relatedToOpen: MediaItem?
    @State private var showAIAssistant = false
    @State private var titlePalette: TitleThemePalette
    @State private var showRatingSheet = false
    @State private var showCompletionRatePrompt = false
    @State private var dismissedRatePrompt = false
    @State private var showCastSheet = false
    @State private var showLoreSheet = false
    @State private var showOPEDSheet = false
    @State private var showShelfPickerSheet = false
    @State private var showRemapAlert = false
    @State private var remapInput = ""
    @State private var dismissedWelcomeBack = false
    @State private var rawSynopsis: String?
    @State private var rawGenres: [DirectRepoCategory] = []
    @State private var browsingGenreCategory: DirectRepoCategory?
    @State private var showAniListLinker = false
    @State private var linkSearchQuery = ""
    @State private var linkSearchResults: [MediaItem] = []
    @State private var isSearchingAniListLink = false
    @State private var linkedAniListItem: MediaItem?

    // Direct Hero Resume Launchers
    @State private var heroPlayerContext: AnimePlayerLaunchContext?
    @State private var heroReaderContext: ReaderLaunchContext?
    @State private var isLaunchingHeroMedia = false
    @State private var showHeroAskPlayer = false
    @State private var heroAskEpisode = 1

    init(
        item: MediaItem,
        preferDubOverride: Bool? = nil,
        pinnedRawSource: PinnedRawSourceContext? = nil
    ) {
        self.item = item
        self.preferDubOverride = preferDubOverride
        self.pinnedRawSource = pinnedRawSource
        _status = State(initialValue: item.status ?? .planning)
        _progress = State(initialValue: item.progress)
        _score = State(initialValue: Double(item.score))
        _titlePalette = State(initialValue: TitleThemePalette.fromHex(item.accentHex, fallback: .pink))
        _rawGenres = State(initialValue: pinnedRawSource?.categoryLinks ?? [])
    }

    private var liveItem: MediaItem {
        store.library.first(where: { $0.id == item.id }) ?? item
    }

    private var localWatchRecord: LocalAnimeWatchRecord? {
        store.watchHistory.record(for: item.anilistId)
    }

    private var primaryHeroCTA: (label: String, icon: String) {
        switch item.category {
        case .anime:
            if let rec = localWatchRecord {
                return (rec.primaryCTALabel, "play.fill")
            }
            return ("Watch Ep. \(max(1, progress + 1))", "play.fill")
        case .manga:
            return (progress > 0 ? "Continue Ch. \(progress + 1)" : "Read Ch. 1", "book.fill")
        case .tv, .movie, .all:
            return ("Watch Now", "play.tv.fill")
        }
    }

    var body: some View {
        let canvasColor = KomaSurface.canvas(for: scheme, theme: store.selectedTheme)

        GeometryReader { geo in
            let isPadLandscape = KomaLayout.isPad && geo.size.width >= 900 && geo.size.width > geo.size.height

            ZStack {
                canvasColor.ignoresSafeArea()

                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [titlePalette.ambientTint(for: scheme), canvasColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 460)
                    Spacer()
                }
                .ignoresSafeArea(edges: .top)

                if isPadLandscape {
                    iPadLandscapeDetailLayout(totalWidth: geo.size.width, canvasColor: canvasColor)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 20) {
                            stretchingHeroHeader(canvasColor: canvasColor)

                            primaryActionBlock
                                .padding(.horizontal, 16)

                            // v2.0.0 Sticky Liquid Glass Power Action Strip (Commute Pack, Shelf, Cast, Remap, AI Lore, Vault)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    Button {
                                        Task {
                                            let msg = await KomaCacheEngine.shared.buildCommutePack(for: liveItem, store: store)
                                            store.showToast(msg)
                                        }
                                    } label: {
                                        Label("Commute Pack", systemImage: "tram.fill")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .komaLiquidGlass(.floatingPill, tint: titlePalette.accent)
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        showShelfPickerSheet = true
                                    } label: {
                                        Label("Shelf", systemImage: "folder.badge.plus")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .komaLiquidGlass(.floatingPill)
                                    }
                                    .buttonStyle(.plain)

                                    if item.category == .anime {
                                        Button {
                                            showCastSheet = true
                                        } label: {
                                            Label("Cast / VA", systemImage: "person.wave.2.fill")
                                                .font(.caption.weight(.bold))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .komaLiquidGlass(.floatingPill)
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            showOPEDSheet = true
                                        } label: {
                                            Label("OP / ED", systemImage: "music.note")
                                                .font(.caption.weight(.bold))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .komaLiquidGlass(.floatingPill)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Button {
                                        remapInput = KomaUserVaultStore.shared.customTitle(for: item.anilistId) ?? item.title
                                        showRemapAlert = true
                                    } label: {
                                        Label("Remap", systemImage: "arrow.triangle.swap")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .komaLiquidGlass(.floatingPill)
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        showLoreSheet = true
                                    } label: {
                                        Label("AI Lore", systemImage: "sparkles")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .komaLiquidGlass(.floatingPill, tint: .purple)
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        PrivacyVaultManager.shared.togglePrivateVault(for: item.id)
                                        let locked = PrivacyVaultManager.shared.isInPrivateVault(item.id)
                                        store.showToast(locked ? "Moved to Face ID Private Vault" : "Removed from Private Vault")
                                    } label: {
                                        let locked = PrivacyVaultManager.shared.isInPrivateVault(item.id)
                                        Label(locked ? "Vaulted" : "Vault", systemImage: locked ? "lock.fill" : "lock.open")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .komaLiquidGlass(.floatingPill, tint: locked ? .orange : nil)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 16)
                            }

                            // Welcome Back 14-Day AI Memory Card
                            if !dismissedWelcomeBack,
                               KomaAIEngine.shared.enableWelcomeBackCards,
                               progress > 0,
                               Date().timeIntervalSince(liveItem.updatedAt) >= 14 * 86400 {
                                let daysAway = max(14, Int(Date().timeIntervalSince(liveItem.updatedAt) / 86400))
                                WelcomeBackRecapCard(
                                    item: liveItem,
                                    daysAway: daysAway,
                                    accentColor: titlePalette.accent,
                                    onDismiss: { dismissedWelcomeBack = true }
                                )
                                .padding(.horizontal, 16)
                            }

                            if showCompletionRatePrompt && score == 0 && !dismissedRatePrompt {
                                completionRatePromptCard
                                    .padding(.horizontal, 16)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }

                            if item.category == .anime {
                                SeanimeAnimeSection(
                                    item: liveItem,
                                    preferDubOverride: preferDubOverride,
                                    pinnedRawSource: pinnedRawSource
                                )
                                    .padding(.horizontal, 16)
                            }

                            if item.category == .manga {
                                SuwayomiMangaSection(
                                    item: liveItem,
                                    pinnedRawSource: pinnedRawSource
                                )
                                    .padding(.horizontal, 16)
                            }

                            trackingControlsCard
                                .padding(.horizontal, 16)

                            synopsisAndGenresCard
                                .padding(.horizontal, 16)

                            if !item.relations.isEmpty {
                                relationsSection
                            }
                        }
                        .frame(maxWidth: horizontalSizeClass == .regular ? 860 : .infinity)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 160)
                    }
                    .ignoresSafeArea(edges: .top)
                }

                if isLaunchingHeroMedia {
                    Color.black.opacity(0.38).ignoresSafeArea()
                    ProgressView("Preparing playback...")
                        .padding(18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: status)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 8) {
                    if item.category == .anime || item.category == .manga {
                        let notifying = store.isNotifying(liveItem)
                        Button {
                            Task { await store.toggleNotifications(for: liveItem) }
                        } label: {
                            Image(systemName: notifying ? "bell.fill" : "bell")
                                .font(.caption.weight(.bold))
                        }
                    }

                    Button {
                        showAIAssistant = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                            Text("Ask AI")
                        }
                        .font(.caption.weight(.bold))
                    }
                }
            }
        }
        .sheet(isPresented: $showAIAssistant) {
            KomaAIAssistantView(focusedItem: liveItem)
                .environmentObject(store)
        }
        .sheet(isPresented: $showCastSheet) {
            VoiceActorCastSheet(animeTitle: item.title, anilistId: item.anilistId, accentColor: titlePalette.accent)
                .environmentObject(store)
        }
        .sheet(isPresented: $showLoreSheet) {
            SpoilerSafeLoreCompanionSheet(
                title: item.title,
                isManga: item.category == .manga,
                currentUnitNumber: max(1, progress),
                accentColor: titlePalette.accent
            )
        }
        .sheet(isPresented: $showOPEDSheet) {
            OPEDSongFinderSheet(animeTitle: item.title, accentColor: titlePalette.accent)
        }
        .sheet(isPresented: $showShelfPickerSheet) {
            CustomShelfPickerSheet(item: liveItem, accentColor: titlePalette.accent)
                .environmentObject(store)
        }
        .sheet(isPresented: $showAniListLinker) {
            aniListLinkerSheet
        }
        .sheet(item: $browsingGenreCategory) { genreCat in
            if let pinned = pinnedRawSource,
               pinned.sourceType == .directAddon,
               let mod = store.directRepos.module(byId: pinned.sourceId) {
                DirectRepoBrowseSheet(module: mod, initialCategory: genreCat)
                    .environmentObject(store)
            }
        }
        .navigationDestination(item: $linkedAniListItem) { linked in
            MediaDetailView(item: linked, pinnedRawSource: pinnedRawSource)
                .environmentObject(store)
        }
        .task(id: item.id) {
            await loadPinnedRawMetadataIfNeeded()
        }
        .alert("Remap Source Title", isPresented: $showRemapAlert) {
            TextField("Custom Seanime / Suwayomi / KomaJS title", text: $remapInput)
            Button("Save Override") {
                if let alId = item.anilistId {
                    KomaUserVaultStore.shared.setTitleOverride(
                        anilistId: alId,
                        anilistTitle: item.title,
                        customSearchTitle: remapInput
                    )
                    store.showToast("Saved source title override")
                }
            }
            Button("Clear", role: .destructive) {
                if let alId = item.anilistId {
                    KomaUserVaultStore.shared.removeTitleOverride(anilistId: alId)
                    store.showToast("Cleared source title override")
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Bind a custom search title locally for \"\(item.title)\" across Seanime, Suwayomi, and KomaJS repos.")
        }
        .sheet(isPresented: $showRatingSheet) {
            TitleRatingSheet(
                title: item.title,
                currentScore100: Int(score),
                accent: titlePalette.accent,
                accentGradient: titlePalette.accentGradient
            ) { newScore100 in
                score = Double(newScore100)
                showCompletionRatePrompt = false
                Task {
                    await store.saveRating(for: liveItem, score100: newScore100, statusOverride: status)
                }
            }
            .presentationDetents([.medium])
        }
        .task(id: item.id) {
            if score == 0, let local = store.localRating(for: item.id), local > 0 {
                score = Double(local)
            }
            let resolved = await TitleThemePaletteCache.shared.palette(
                for: item,
                fallback: store.selectedTheme.accentColor
            )
            withAnimation(.easeInOut(duration: 0.35)) {
                titlePalette = resolved
            }
        }
        .fullScreenCover(item: $heroPlayerContext) { ctx in
            AnimePlayerView(context: ctx)
                .environmentObject(store)
        }
        .fullScreenCover(item: $heroReaderContext) { ctx in
            MangaReaderView(context: ctx)
                .environmentObject(store)
        }
        .confirmationDialog("Choose Player", isPresented: $showHeroAskPlayer, titleVisibility: .visible) {
            let dub = localWatchRecord?.prefersDub ?? preferDubOverride ?? store.seanimePreferDub
            let prov = localWatchRecord?.preferredProvider ?? store.seanimeDefaultProvider
            Button("Koma Player (Built-in)") {
                Task { await launchHeroInternalAnime(episodeNumber: heroAskEpisode, dub: dub, provider: prov) }
            }
            if ExternalPlayerLauncher.isInstalled(.vlc) {
                Button("VLC") {
                    Task {
                        await store.launchExternalAnimePlayer(
                            item: liveItem,
                            episodeNumber: heroAskEpisode,
                            preferredProvider: prov,
                            dub: dub,
                            player: .vlc
                        )
                    }
                }
            }
            if ExternalPlayerLauncher.isInstalled(.infuse) {
                Button("Infuse") {
                    Task {
                        await store.launchExternalAnimePlayer(
                            item: liveItem,
                            episodeNumber: heroAskEpisode,
                            preferredProvider: prov,
                            dub: dub,
                            player: .infuse
                        )
                    }
                }
            }
            if ExternalPlayerLauncher.isInstalled(.outplayer) {
                Button("Outplayer") {
                    Task {
                        await store.launchExternalAnimePlayer(
                            item: liveItem,
                            episodeNumber: heroAskEpisode,
                            preferredProvider: prov,
                            dub: dub,
                            player: .outplayer
                        )
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .navigationDestination(item: $relatedToOpen) { nextItem in
            MediaDetailView(item: nextItem)
        }
        .onChange(of: store.library.first(where: { $0.id == item.id })?.progress) { _, newProgress in
            if let newProgress {
                progress = newProgress
            }
        }
        .onChange(of: store.library.first(where: { $0.id == item.id })?.status) { _, newStatus in
            if let newStatus {
                status = newStatus
            }
        }
        .onChange(of: status) { _, newStatus in
            if newStatus == .completed && score == 0 && !dismissedRatePrompt {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                    showCompletionRatePrompt = true
                }
            } else if newStatus != .completed {
                showCompletionRatePrompt = false
            }
        }
    }

    // MARK: - iPad Landscape 2-Column Split Detail Layout
    private func iPadLandscapeDetailLayout(totalWidth: CGFloat, canvasColor: Color) -> some View {
        let leftWidth = max(300, totalWidth * 0.35)
        let rightWidth = max(380, totalWidth - leftWidth - 48)

        return HStack(alignment: .top, spacing: 20) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 14) {
                        PosterImage(urlString: item.coverURL, cornerRadius: KomaTokens.Radius.poster)
                            .frame(width: 112, height: 164)
                            .shadow(color: titlePalette.posterGlow, radius: 16, x: 0, y: 6)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.badgeText)
                                .font(.system(size: 9.5, weight: .heavy))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(titlePalette.accent, in: Capsule())
                                .foregroundStyle(.white)

                            Text(item.title)
                                .font(.title3.weight(.bold))
                                .lineLimit(4)

                            if let year = item.year {
                                Text(String(year))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let avg = item.averageScore, avg > 0 {
                                Label("\(avg)%", systemImage: "star.fill")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.yellow)
                            }
                            Text("\(status.displayName(for: item.category)) · \(liveItem.progressText)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(titlePalette.accent)
                        }
                    }

                    primaryActionBlock

                    if showCompletionRatePrompt && score == 0 && !dismissedRatePrompt {
                        completionRatePromptCard
                    }

                    trackingControlsCard
                }
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
            .frame(width: leftWidth)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    ZStack(alignment: .bottomLeading) {
                        PosterImage(urlString: item.bannerURL ?? item.coverURL, cornerRadius: KomaTokens.Radius.hero)
                            .frame(height: 210)
                            .frame(maxWidth: .infinity)
                            .clipped()

                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.65), canvasColor.opacity(0.95)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .clipShape(RoundedRectangle(cornerRadius: KomaTokens.Radius.hero, style: .continuous))
                    }

                    if item.category == .anime {
                        SeanimeAnimeSection(
                            item: liveItem,
                            preferDubOverride: preferDubOverride,
                            pinnedRawSource: pinnedRawSource
                        )
                    }

                    if item.category == .manga {
                        SuwayomiMangaSection(
                            item: liveItem,
                            pinnedRawSource: pinnedRawSource
                        )
                    }

                    synopsisAndGenresCard

                    if !item.relations.isEmpty {
                        relationsSection
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
            .frame(width: rightWidth)
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Full-Bleed Stretching Parallax Header (Zero Blur, Pure 120Hz GPU Transform)
    private func stretchingHeroHeader(canvasColor: Color) -> some View {
        GeometryReader { geo in
            let minY = geo.frame(in: .global).minY
            let baseHeight: CGFloat = 340
            let stretchedHeight = minY > 0 ? baseHeight + minY : baseHeight
            let offsetY = minY > 0 ? -minY : 0

            ZStack(alignment: .bottomLeading) {
                PosterImage(urlString: item.bannerURL ?? item.coverURL, cornerRadius: 0)
                    .frame(width: geo.size.width, height: stretchedHeight)

                LinearGradient(
                    colors: [
                        titlePalette.ambientTint(for: scheme).opacity(0.45),
                        Color.black.opacity(0.32),
                        Color.black.opacity(0.84),
                        canvasColor
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: geo.size.width, height: stretchedHeight)

                HStack(alignment: .bottom, spacing: 14) {
                    PosterImage(urlString: item.coverURL, cornerRadius: KomaTokens.Radius.poster)
                        .frame(width: 96, height: 142)
                        .shadow(color: titlePalette.posterGlow, radius: 18, x: 0, y: 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: KomaTokens.Radius.poster, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                        )

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Text(item.badgeText)
                                .font(.system(size: 9.5, weight: .heavy))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(titlePalette.accent, in: Capsule())
                                .foregroundStyle(.white)

                            if liveItem.category == .anime && store.hasEnglishDub(liveItem) {
                                Text("DUB")
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3.5)
                                    .background(Color.white.opacity(0.22), in: Capsule())
                                    .foregroundStyle(.white)
                            }

                            if let year = item.year {
                                Text(String(year))
                                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3.5)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.white)
                            }

                            if let avg = item.averageScore, avg > 0 {
                                HStack(spacing: 3) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.yellow)
                                    Text("\(avg)%")
                                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(Color.white.opacity(0.14), in: Capsule())
                            }

                            if let pinned = pinnedRawSource {
                                Text(pinned.sourceName)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3.5)
                                    .background(Color.white.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                        }

                        Text(item.title)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(3)

                        HStack(spacing: 8) {
                            Text(status.displayName(for: item.category))
                                .foregroundStyle(titlePalette.accent)
                            Text("•")
                                .foregroundStyle(.white.opacity(0.45))
                            Text(liveItem.progressText)
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .offset(y: offsetY)
        }
        .frame(height: 340)
        .accessibilityIdentifier("koma_media_detail_hero")
    }

    // MARK: - Primary CTA & Quick Actions
    private var primaryActionBlock: some View {
        let bookmarked = store.isSaved(liveItem)
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task { await handlePrimaryHeroAction() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: primaryHeroCTA.icon)
                            .font(.subheadline.weight(.bold))
                        Text(primaryHeroCTA.label)
                            .font(.subheadline.weight(.bold).monospacedDigit())
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .opacity(0.85)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(titlePalette.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(KomaPressStyle())

                Button {
                    store.toggleSaved(liveItem)
                } label: {
                    Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 50, height: 50)
                        .background(
                            bookmarked
                                ? AnyShapeStyle(titlePalette.pillFill)
                                : AnyShapeStyle(.ultraThinMaterial),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    bookmarked ? titlePalette.accent.opacity(0.65) : Color.primary.opacity(0.14),
                                    lineWidth: 0.8
                                )
                        )
                        .foregroundStyle(bookmarked ? titlePalette.accent : .primary)
                }
                .buttonStyle(KomaPressStyle())
                .sensoryFeedback(.impact(weight: .light), trigger: bookmarked)
                .accessibilityLabel(bookmarked ? "Remove from Saved" : "Save for Later")
            }

            HStack(spacing: 8) {
                if item.category != .movie {
                    Button {
                        Task { await store.quickIncrement(liveItem) }
                    } label: {
                        Label(liveItem.quickActionLabel, systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .komaEditorialCard(cornerRadius: 12)
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(KomaPressStyle())
                }

                Button {
                    showRatingSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: score > 0 ? "star.fill" : "star")
                            .foregroundStyle(score > 0 ? .yellow : titlePalette.accent)
                        Text(score > 0 ? String(format: "%.1f", score / 10.0) : "Rate")
                    }
                    .font(.caption.weight(.bold).monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(titlePalette.pillFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(titlePalette.accent.opacity(0.32), lineWidth: 0.6)
                    )
                    .foregroundStyle(.primary)
                }
                .buttonStyle(KomaPressStyle())

                Button {
                    showAIAssistant = true
                } label: {
                    Label("Ask AI", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .komaEditorialCard(cornerRadius: 12)
                        .foregroundStyle(titlePalette.accent)
                }
                .buttonStyle(KomaPressStyle())

                Menu {
                    ForEach(TrackStatus.allCases) { st in
                        Button {
                            status = st
                            Task {
                                await store.saveItemUpdate(
                                    liveItem,
                                    status: st,
                                    progress: progress,
                                    score: Int(score)
                                )
                            }
                        } label: {
                            Label(st.displayName(for: item.category), systemImage: status == st ? "checkmark" : st.icon)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: status.icon)
                        Text(status.shortLabel)
                    }
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .komaEditorialCard(cornerRadius: 12)
                    .foregroundStyle(.primary)
                }
            }
        }
    }

    // MARK: - Inline Completion Rating Prompt
    private var completionRatePromptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Finished! Rate this title?", systemImage: "star.bubble.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(titlePalette.accent)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        dismissedRatePrompt = true
                        showCompletionRatePrompt = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                ForEach([7, 8, 9, 10], id: \.self) { val in
                    Button {
                        let newScore100 = val * 10
                        score = Double(newScore100)
                        showCompletionRatePrompt = false
                        Task {
                            await store.saveRating(for: liveItem, score100: newScore100, statusOverride: .completed)
                        }
                    } label: {
                        Text("\(val)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(titlePalette.pillFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(KomaPressStyle())
                }

                Button {
                    showRatingSheet = true
                } label: {
                    Text("More")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(titlePalette.accentGradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(KomaPressStyle())
            }
        }
        .padding(14)
        .komaEditorialCard(cornerRadius: 16)
    }

    // MARK: - Tracking Controls Card
    private var trackingControlsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Tracker & Score")
                    .font(.headline)
                Spacer()
                Text(item.source == .anilist ? "AniList" : "Trakt · TMDB")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if item.category != .movie {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.category == .manga ? "Chapters Read" : "Episodes Watched")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(progress)" + (item.totalCount.map { " / \($0)" } ?? ""))
                            .font(.title3.weight(.bold).monospacedDigit())
                    }
                    Spacer()
                    HStack(spacing: 10) {
                        Button {
                            if progress > 0 { progress -= 1 }
                        } label: {
                            Image(systemName: "minus")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 38, height: 38)
                                .background(Color.primary.opacity(0.08), in: Circle())
                        }
                        Button {
                            progress += 1
                            if let total = item.totalCount, progress >= total {
                                status = .completed
                            } else if status == .planning {
                                status = .current
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 38, height: 38)
                                .background(titlePalette.accent, in: Circle())
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Your Rating")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let avg = item.averageScore, avg > 0 {
                        Text("· Community \(avg)%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(score > 0 ? String(format: "%.1f / 10", score / 10.0) : "Not rated")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                }
                HStack(spacing: 10) {
                    Button {
                        score = max(0, score - 5)
                    } label: {
                        Image(systemName: "minus")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Slider(value: $score, in: 0...100, step: 5)
                        .tint(titlePalette.accent)

                    Button {
                        score = min(100, score + 5)
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(titlePalette.pillFill, in: Circle())
                            .foregroundStyle(titlePalette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                Task {
                    await store.saveItemUpdate(
                        liveItem,
                        status: status,
                        progress: progress,
                        score: Int(score)
                    )
                }
            } label: {
                Text("Save to \(item.source == .anilist ? "AniList" : "Trakt")")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(KomaPressStyle())
        }
        .padding(16)
        .komaEditorialCard(cornerRadius: 18)
    }

    private var synopsisAndGenresCard: some View {
        let displayedSynopsis: String = {
            if let rawSynopsis, !rawSynopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return rawSynopsis
            }
            return item.synopsis
        }()
        return VStack(alignment: .leading, spacing: 12) {
            Text("Synopsis")
                .font(.headline)
            Text(displayedSynopsis)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !rawGenres.isEmpty {
                clickableRawGenresStrip
            } else if !item.genres.isEmpty {
                staticGenresStrip
            }

            if item.anilistId == nil {
                Button {
                    linkSearchQuery = item.title
                    showAniListLinker = true
                    Task { await searchAniListForLink() }
                } label: {
                    Label("Link to AniList", systemImage: "link")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(titlePalette.accent.opacity(0.18), in: Capsule())
                        .foregroundStyle(titlePalette.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .komaEditorialCard(cornerRadius: 18)
    }

    private var clickableRawGenresStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(rawGenres.prefix(16)) { cat in
                    Button {
                        if pinnedRawSource?.sourceType == .directAddon {
                            browsingGenreCategory = cat
                        }
                    } label: {
                        Text(cat.title)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(titlePalette.accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(titlePalette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var staticGenresStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(item.genres, id: \.self) { genre in
                    Text(genre)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
            }
        }
    }

    private var aniListLinkerSheet: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Search AniList...", text: $linkSearchQuery)
                            .submitLabel(.search)
                            .onSubmit { Task { await searchAniListForLink() } }
                        Button("Search") {
                            Task { await searchAniListForLink() }
                        }
                        .fontWeight(.semibold)
                    }
                }
                if isSearchingAniListLink {
                    Section { ProgressView("Searching AniList...") }
                } else {
                    Section("Matches (\(linkSearchResults.count))") {
                        ForEach(linkSearchResults) { match in
                            Button {
                                showAniListLinker = false
                                linkedAniListItem = match
                            } label: {
                                HStack(spacing: 12) {
                                    PosterImage(urlString: match.coverURL, cornerRadius: 8)
                                        .frame(width: 40, height: 56)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(match.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text([match.format, match.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Link to AniList")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { showAniListLinker = false }
                }
            }
        }
    }

    private func loadPinnedRawMetadataIfNeeded() async {
        guard let pinned = pinnedRawSource else { return }
        if pinned.sourceType == .directAddon,
           let mod = store.directRepos.module(byId: pinned.sourceId) {
            let meta = await DirectRepoTaxonomyService.shared.fetchItemGenres(
                itemURL: pinned.rawUrl.isEmpty ? pinned.rawMediaId : pinned.rawUrl,
                module: mod,
                runtime: store.jsRuntime
            )
            if let desc = meta.synopsis, !desc.isEmpty {
                rawSynopsis = desc
            }
            if !meta.genres.isEmpty {
                rawGenres = meta.genres
            }
        } else if pinned.sourceType == .pcBridge {
            if let detail = try? await KomaPCBridgeService.shared.fetchDetails(sourceId: pinned.sourceId, url: pinned.rawUrl) {
                if let desc = detail.description, !desc.isEmpty {
                    rawSynopsis = desc
                }
                if let g = detail.genres, !g.isEmpty {
                    rawGenres = g.map { DirectRepoCategory(id: $0.lowercased(), title: $0, url: $0, kind: .genre) }
                }
            }
        }
    }

    private func searchAniListForLink() async {
        let q = linkSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchingAniListLink = true
        defer { isSearchingAniListLink = false }
        let cat: MediaCategory = item.category == .manga ? .manga : .anime
        linkSearchResults = (try? await store.aniList.search(query: q, category: cat, includeAdult: store.showNSFWContent)) ?? []
    }

    private var relationsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KomaSectionHeader(title: "Related & Source")

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(item.relations) { rel in
                        Button {
                            Task {
                                if let fetched = await store.fetchAniListItem(id: rel.id) {
                                    relatedToOpen = fetched
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                PosterImage(urlString: rel.coverURL, cornerRadius: KomaTokens.Radius.poster)
                                    .frame(width: 112, height: 164)
                                Text(rel.formattedRelation.uppercased())
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .foregroundStyle(store.selectedTheme.accentColor)
                                Text(rel.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(2)
                                    .frame(width: 112, alignment: .leading)
                                    .foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Primary Hero Launchers
    private func handlePrimaryHeroAction() async {
        switch item.category {
        case .anime:
            if store.isEffectivelyOffline {
                let cached = store.episodeCache.cachedEpisodes(for: item.anilistId)
                guard !cached.isEmpty else {
                    store.showToast("No downloaded episodes available offline.")
                    return
                }
                let eps = cached.map { SeanimeEpisode(number: $0.episodeNumber, title: $0.episodeTitle, image: nil, description: nil) }
                let targetEp = eps.first(where: { $0.number > progress })?.number ?? eps.first!.number
                heroPlayerContext = AnimePlayerLaunchContext(
                    item: liveItem,
                    episodes: eps,
                    initialEpisodeNumber: targetEp,
                    initialProvider: cached.first?.providerId ?? "",
                    initialDub: cached.first?.isDub ?? store.seanimePreferDub,
                    providers: store.seanimeProviders
                )
                return
            }
            let hasDirectAnime = store.sourceMode.allowsDirectRepos && !store.directRepos.enabledAnimeModules.isEmpty
            let hasSeanime = store.sourceMode.allowsLocalServers && store.seanimeConfig.isConfigured
            let hasPCBridge = KomaPCBridgeService.shared.canAutoFallbackToPC
            guard hasSeanime || hasDirectAnime || hasPCBridge else {
                store.showToast("Add an add-on source, connect a server, or open Koma on your PC.")
                return
            }
            let pinnedAnime = store.sourceMappings.animeMapping(for: liveItem)
            let targetEp: Int
            if let rec = localWatchRecord {
                targetEp = rec.hasResumableLastEpisode ? rec.lastEpisodeNumber : rec.nextTargetEpisodeNumber
            } else if let pinnedEp = pinnedAnime?.lastEpisodeNumber {
                targetEp = max(1, pinnedEp)
            } else {
                targetEp = max(1, progress + 1)
            }
            let dub = pinnedAnime?.preferDub ?? localWatchRecord?.prefersDub ?? preferDubOverride ?? store.seanimePreferDub
            let prov = pinnedAnime?.providerId ?? localWatchRecord?.preferredProvider ?? store.seanimeDefaultProvider

            switch store.defaultAnimePlayer {
            case .koma:
                await launchHeroInternalAnime(episodeNumber: targetEp, dub: dub, provider: prov)
            case .vlc, .infuse, .outplayer:
                isLaunchingHeroMedia = true
                defer { isLaunchingHeroMedia = false }
                await store.launchExternalAnimePlayer(
                    item: liveItem,
                    episodeNumber: targetEp,
                    preferredProvider: prov,
                    dub: dub,
                    player: store.defaultAnimePlayer
                )
            case .ask:
                heroAskEpisode = targetEp
                showHeroAskPlayer = true
            }

        case .manga:
            await launchHeroMangaReader()

        case .tv, .movie, .all:
            WatchReadLauncher.open(liveItem)
        }
    }

    private func launchHeroInternalAnime(episodeNumber: Int, dub: Bool, provider: String) async {
        isLaunchingHeroMedia = true
        defer { isLaunchingHeroMedia = false }

        if let pinned = pinnedRawSource, pinned.mediaCategory == .anime {
            if pinned.sourceType == .directAddon,
               let mod = store.directRepos.module(byId: pinned.sourceId) {
                let directEps = (try? await store.jsRuntime.getEpisodes(module: mod, mediaId: pinned.rawMediaId)) ?? []
                let mappedEps = directEps.map { SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil) }
                let eps = mappedEps.isEmpty
                    ? [SeanimeEpisode(number: episodeNumber, title: nil, image: nil, description: nil)]
                    : mappedEps
                heroPlayerContext = AnimePlayerLaunchContext(
                    item: liveItem,
                    episodes: eps,
                    initialEpisodeNumber: episodeNumber,
                    initialProvider: mod.id,
                    initialDub: dub,
                    providers: store.seanimeProviders,
                    directModule: mod,
                    directMediaId: pinned.rawMediaId,
                    directEpisodes: directEps
                )
                return
            } else if pinned.sourceType == .pcBridge {
                let pcEps = (try? await KomaPCBridgeService.shared.fetchEpisodes(sourceId: pinned.sourceId, url: pinned.rawUrl))?
                    .sorted { $0.episodeNumber < $1.episodeNumber } ?? []
                let mappedEps = pcEps.map {
                    SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
                }
                heroPlayerContext = AnimePlayerLaunchContext(
                    item: liveItem,
                    episodes: mappedEps.isEmpty ? [SeanimeEpisode(number: episodeNumber, title: nil, image: nil, description: nil)] : mappedEps,
                    initialEpisodeNumber: episodeNumber,
                    initialProvider: pinned.sourceId,
                    initialDub: false,
                    providers: [],
                    pcBridgeSourceId: pinned.sourceId,
                    pcBridgeEpisodes: pcEps
                )
                return
            }
        }

        let boundDirect = store.sourceMode.allowsDirectRepos ? store.directAnimeBinding(for: item.id) : nil
        let explicitDirectMod = store.sourceMode.allowsDirectRepos
            ? (store.directRepos.module(byId: provider) ?? boundDirect.flatMap { store.directRepos.module(byId: $0.moduleId) })
            : nil
        let shouldUseDirect = store.sourceMode.allowsDirectRepos
            && (explicitDirectMod != nil || ((!store.sourceMode.allowsLocalServers || !store.seanimeConfig.isConfigured) && !store.directRepos.enabledAnimeModules.isEmpty))

        if shouldUseDirect {
            let candidateModules: [DirectSourceModule]
            if let explicitDirectMod {
                candidateModules = [explicitDirectMod]
            } else {
                candidateModules = store.directRepos.enabledAnimeModules
            }

            if let firstMod = candidateModules.first {
                var resolvedMod = firstMod
                var resolvedMediaId = boundDirect?.moduleId == firstMod.id ? boundDirect?.mediaId : nil
                if resolvedMediaId == nil {
                    let hits = await store.searchDirectModules(
                        modules: candidateModules,
                        query: item.title,
                        alternativeQueries: [item.subtitle].compactMap { $0 }
                    )
                    if let best = hits.first {
                        resolvedMod = best.module
                        resolvedMediaId = best.result.id
                        store.saveDirectAnimeBinding(
                            KomaStore.DirectSourceBinding(
                                moduleId: best.module.id,
                                mediaId: best.result.id,
                                title: best.result.title,
                                moduleName: best.module.name
                            ),
                            for: item.id
                        )
                    }
                }

                if let mediaIdStr = resolvedMediaId {
                    let directEps = (try? await store.jsRuntime.getEpisodes(module: resolvedMod, mediaId: mediaIdStr)) ?? []
                    let mappedEps = directEps.map { SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil) }
                    let eps = mappedEps.isEmpty
                        ? [SeanimeEpisode(number: episodeNumber, title: nil, image: nil, description: nil)]
                        : mappedEps
                    heroPlayerContext = AnimePlayerLaunchContext(
                        item: liveItem,
                        episodes: eps,
                        initialEpisodeNumber: episodeNumber,
                        initialProvider: resolvedMod.id,
                        initialDub: dub,
                        providers: store.seanimeProviders,
                        directModule: resolvedMod,
                        directMediaId: mediaIdStr,
                        directEpisodes: directEps
                    )
                    return
                }
            }
        }

        if let mediaId = item.anilistId, store.canUseSeanime {
            await store.loadSeanimeProvidersIfNeeded()
            if let fallback = try? await store.seanime.fetchEpisodesWithFallback(
                config: store.seanimeConfig,
                anilistId: mediaId,
                preferredProvider: provider.isEmpty ? store.seanimeDefaultProvider : provider,
                allProviders: store.seanimeProviders,
                dub: dub,
                includeNsfw: store.showNSFWContent,
                priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
            ), !fallback.episodes.isEmpty {
                heroPlayerContext = AnimePlayerLaunchContext(
                    item: liveItem,
                    episodes: fallback.episodes,
                    initialEpisodeNumber: episodeNumber,
                    initialProvider: fallback.providerId,
                    initialDub: dub,
                    providers: store.seanimeProviders
                )
                return
            }
        }

        // Automatic Windows PC Wi-Fi fallback (runs even when sourceMode is Direct Only if servers/direct failed!)
        let pcBridge = KomaPCBridgeService.shared
        if pcBridge.canAutoFallbackToPC {
            let titles = ([item.title, item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
            if let matched = await pcBridge.autoMatchAnimeOnPC(
                titles: titles,
                anilistId: item.anilistId,
                includeNsfw: store.showNSFWContent
            ) {
                let mappedEps = matched.episodes.map {
                    SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
                }
                let localSubCount = matched.localItems.first?.subtitleCount ?? 0
                heroPlayerContext = AnimePlayerLaunchContext(
                    item: liveItem,
                    episodes: mappedEps,
                    initialEpisodeNumber: episodeNumber,
                    initialProvider: matched.source.id,
                    initialDub: false,
                    providers: [],
                    pcBridgeSourceId: matched.source.id,
                    pcBridgeEpisodes: matched.episodes,
                    pcBridgeLocalItemId: matched.localItems.first?.id,
                    pcBridgeLocalSubtitleCount: localSubCount
                )
                store.showToast("Playing via PC: \(matched.source.name)")
                return
            }
        }

        guard let mediaId = item.anilistId else {
            store.showToast("No playable source found for this anime.")
            return
        }

        let eps = [SeanimeEpisode(number: episodeNumber, title: nil, image: nil, description: nil)]
        heroPlayerContext = AnimePlayerLaunchContext(
            item: liveItem,
            episodes: eps,
            initialEpisodeNumber: episodeNumber,
            initialProvider: provider.isEmpty ? store.seanimeDefaultProvider : provider,
            initialDub: dub,
            providers: store.seanimeProviders
        )
    }

    private func launchHeroMangaReader() async {
        if let pinned = pinnedRawSource, pinned.mediaCategory == .manga {
            isLaunchingHeroMedia = true
            defer { isLaunchingHeroMedia = false }
            if pinned.sourceType == .directAddon,
               let mod = store.directRepos.module(byId: pinned.sourceId),
               let fetched = try? await store.jsRuntime.getChapters(module: mod, mediaId: pinned.rawMediaId),
               !fetched.isEmpty {
                let ascDirect = fetched.sorted { $0.number < $1.number }
                let mapped = ascDirect.map { $0.asSuwayomiChapter() }
                heroReaderContext = ReaderLaunchContext(
                    item: liveItem,
                    chapters: mapped,
                    initialIndex: 0,
                    directModule: mod,
                    directChapters: ascDirect,
                    directMangaId: pinned.rawMediaId
                )
                return
            } else if pinned.sourceType == .pcBridge,
                      let fetched = try? await KomaPCBridgeService.shared.fetchChapters(sourceId: pinned.sourceId, url: pinned.rawUrl),
                      !fetched.isEmpty {
                let asc = fetched.sorted { $0.chapterNumber < $1.chapterNumber }
                let mapped = asc.enumerated().map { offset, ch in
                    SuwayomiChapter(
                        id: -(offset + 1),
                        mangaId: 0,
                        name: ch.name,
                        chapterNumber: ch.chapterNumber,
                        isRead: false,
                        isDownloaded: false,
                        pageCount: 0,
                        scanlator: pinned.sourceName,
                        uploadDate: nil,
                        lastPageRead: 0
                    )
                }
                heroReaderContext = ReaderLaunchContext(
                    item: liveItem,
                    chapters: mapped,
                    initialIndex: 0,
                    pcBridgeSourceId: pinned.sourceId,
                    pcBridgeChapterURLs: asc.map(\.url)
                )
                return
            } else if pinned.sourceType == .suwayomi,
                      let swId = pinned.suwayomiMangaId,
                      let fetched = try? await store.suwayomi.fetchChapters(config: store.suwayomiConfig, mangaId: swId, refreshOnline: true),
                      !fetched.isEmpty {
                let asc = fetched.sorted { $0.chapterNumber < $1.chapterNumber }
                heroReaderContext = ReaderLaunchContext(item: liveItem, chapters: asc, initialIndex: 0)
                return
            }
        }

        let offline = store.offlineChapters.chapters(for: item.id)
        let hasDirectManga = !store.directRepos.enabledMangaModules.isEmpty

        if store.isEffectivelyOffline {
            if !offline.isEmpty {
                let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
                let idx = asc.firstIndex(where: { $0.chapterNumber > Double(progress) && !$0.isRead }) ?? 0
                heroReaderContext = ReaderLaunchContext(item: liveItem, chapters: asc, initialIndex: idx)
            } else {
                store.showToast("No downloaded chapters available offline.")
            }
            return
        }

        if !offline.isEmpty && !store.canUseSuwayomi && !hasDirectManga {
            let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
            let idx = asc.firstIndex(where: { $0.chapterNumber > Double(progress) && !$0.isRead }) ?? 0
            heroReaderContext = ReaderLaunchContext(item: liveItem, chapters: asc, initialIndex: idx)
            return
        }

        if let bound = store.directMangaBinding(for: item.id),
           let mod = store.directRepos.module(byId: bound.moduleId) {
            isLaunchingHeroMedia = true
            defer { isLaunchingHeroMedia = false }
            if let fetched = try? await store.jsRuntime.getChapters(module: mod, mediaId: bound.mediaId),
               !fetched.isEmpty {
                let ascDirect = fetched.sorted { $0.number < $1.number }
                let ascSuw = ascDirect.map { $0.asSuwayomiChapter() }
                let idx = ascSuw.firstIndex(where: { $0.chapterNumber > Double(progress) }) ?? 0
                heroReaderContext = ReaderLaunchContext(
                    item: liveItem,
                    chapters: ascSuw,
                    initialIndex: idx,
                    directModule: mod,
                    directChapters: ascDirect,
                    directMangaId: bound.mediaId
                )
                return
            }
        }

        if store.suwayomiConfig.isConfigured {
            isLaunchingHeroMedia = true
            defer { isLaunchingHeroMedia = false }

            let pinned = store.sourceMappings.mangaMapping(for: liveItem)
            if let mangaId = pinned?.suwayomiMangaId ?? store.suwayomiMangaId(for: item.id),
               let fetched = try? await store.suwayomi.fetchChapters(config: store.suwayomiConfig, mangaId: mangaId, refreshOnline: false),
               !fetched.isEmpty {
                let asc = fetched.sorted { $0.chapterNumber < $1.chapterNumber }
                let idx: Int
                let initialPage: Int
                if let pinned,
                   let chId = pinned.lastChapterId,
                   let pinnedIdx = asc.firstIndex(where: { $0.id == chId }) {
                    idx = pinnedIdx
                    initialPage = pinned.lastPageIndex
                } else {
                    idx = asc.firstIndex(where: { $0.chapterNumber > Double(progress) && !$0.isRead }) ?? 0
                    initialPage = 0
                }
                heroReaderContext = ReaderLaunchContext(
                    item: liveItem,
                    chapters: asc,
                    initialIndex: idx,
                    initialPageIndex: initialPage
                )
                return
            }

            let altTitles = ([item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
            if let matches = try? await store.searchSuwayomiManga(
                query: item.title,
                alternativeQueries: altTitles
            ),
               let best = matches.first,
               let fetched = try? await store.suwayomi.fetchChapters(config: store.suwayomiConfig, mangaId: best.id, refreshOnline: false),
               !fetched.isEmpty {
                store.saveSuwayomiMangaId(best.id, for: item.id)
                store.sourceMappings.pinMangaSource(
                    for: liveItem,
                    sourceId: best.sourceId ?? "suwayomi",
                    sourceName: best.sourceName ?? "Suwayomi",
                    suwayomiMangaId: best.id,
                    mangaTitle: best.title
                )
                let asc = fetched.sorted { $0.chapterNumber < $1.chapterNumber }
                let idx = asc.firstIndex(where: { $0.chapterNumber > Double(progress) && !$0.isRead }) ?? 0
                heroReaderContext = ReaderLaunchContext(item: liveItem, chapters: asc, initialIndex: idx)
                return
            }
        }

        if hasDirectManga {
            isLaunchingHeroMedia = true
            defer { isLaunchingHeroMedia = false }
            let hits = await store.searchDirectModules(
                modules: store.directRepos.enabledMangaModules,
                query: item.title,
                alternativeQueries: [item.subtitle].compactMap { $0 }
            )
            if let best = hits.first,
               let fetched = try? await store.jsRuntime.getChapters(module: best.module, mediaId: best.result.id),
               !fetched.isEmpty {
                store.saveDirectMangaBinding(
                    KomaStore.DirectSourceBinding(
                        moduleId: best.module.id,
                        mediaId: best.result.id,
                        title: best.result.title,
                        moduleName: best.module.name
                    ),
                    for: item.id
                )
                let ascDirect = fetched.sorted { $0.number < $1.number }
                let ascSuw = ascDirect.map { $0.asSuwayomiChapter() }
                let idx = ascSuw.firstIndex(where: { $0.chapterNumber > Double(progress) }) ?? 0
                heroReaderContext = ReaderLaunchContext(
                    item: liveItem,
                    chapters: ascSuw,
                    initialIndex: idx,
                    directModule: best.module,
                    directChapters: ascDirect,
                    directMangaId: best.result.id
                )
                return
            }
        }

        // Automatic Windows PC Wi-Fi fallback for Manga
        let pcBridge = KomaPCBridgeService.shared
        if pcBridge.canAutoFallbackToPC {
            isLaunchingHeroMedia = true
            defer { isLaunchingHeroMedia = false }
            let titles = ([item.title, item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
            if let matched = await pcBridge.autoMatchMangaOnPC(
                titles: titles,
                anilistId: item.anilistId,
                includeNsfw: store.showNSFWContent
            ) {
                let ascChs = matched.chapters.sorted { $0.chapterNumber < $1.chapterNumber }
                let mappedChs = ascChs.enumerated().map { idx, ch in
                    SuwayomiChapter(
                        id: -(idx + 1),
                        mangaId: 0,
                        name: ch.name,
                        chapterNumber: ch.chapterNumber,
                        isRead: false,
                        isDownloaded: false,
                        pageCount: 0,
                        scanlator: matched.source.name,
                        uploadDate: nil,
                        lastPageRead: 0
                    )
                }
                let startIdx = mappedChs.firstIndex(where: { $0.chapterNumber > Double(progress) }) ?? 0
                heroReaderContext = ReaderLaunchContext(
                    item: liveItem,
                    chapters: mappedChs,
                    initialIndex: startIdx,
                    pcBridgeSourceId: matched.source.id,
                    pcBridgeChapterURLs: ascChs.map(\.url)
                )
                store.showToast("Reading via PC: \(matched.source.name)")
                return
            }
        }

        if !offline.isEmpty {
            let asc = offline.sorted { $0.chapterNumber < $1.chapterNumber }.map { $0.asSuwayomiChapter }
            heroReaderContext = ReaderLaunchContext(item: liveItem, chapters: asc, initialIndex: 0)
        } else {
            store.showToast("Add an add-on source, connect Suwayomi, or open Koma on your PC.")
        }
    }
}

// MARK: - Import JSON Backup Sheet
private struct ImportSyncJSONSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss
    @State private var rawJSON = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Paste a Koma JSON backup exported from another device:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: $rawJSON)
                    .font(.system(.caption, design: .monospaced))
                    .padding(8)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Button("Restore Backup") {
                    if store.importSyncJSON(rawJSON) {
                        dismiss()
                    } else {
                        errorMessage = "Invalid Koma sync JSON payload."
                    }
                }
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(.white)
                .buttonStyle(.plain)
                .disabled(rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
            .navigationTitle("Import JSON Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Interactive 0.5-Step Title Rating Sheet
private struct TitleRatingSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let accent: Color
    let accentGradient: LinearGradient
    let onSave: (Int) -> Void

    @State private var score100: Double

    init(
        title: String,
        currentScore100: Int,
        accent: Color,
        accentGradient: LinearGradient,
        onSave: @escaping (Int) -> Void
    ) {
        self.title = title
        self.accent = accent
        self.accentGradient = accentGradient
        self.onSave = onSave
        let rounded = (Double(min(max(currentScore100, 0), 100)) / 5.0).rounded() * 5.0
        _score100 = State(initialValue: rounded > 0 ? rounded : 80)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                VStack(spacing: 6) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Text(score100 > 0 ? String(format: "%.1f / 10", score100 / 10.0) : "Not Rated")
                        .font(.system(size: 38, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                }

                HStack(spacing: 12) {
                    Button {
                        score100 = max(10, score100 - 5)
                    } label: {
                        Image(systemName: "minus")
                            .font(.headline.weight(.bold))
                            .frame(width: 40, height: 40)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Slider(value: $score100, in: 10...100, step: 5)
                        .tint(accent)

                    Button {
                        score100 = min(100, score100 + 5)
                    } label: {
                        Image(systemName: "plus")
                            .font(.headline.weight(.bold))
                            .frame(width: 40, height: 40)
                            .background(accent.opacity(0.18), in: Circle())
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                    ForEach(1...10, id: \.self) { num in
                        let val100 = Double(num * 10)
                        let selected = Int(score100) == Int(val100)
                        Button {
                            score100 = val100
                        } label: {
                            Text("\(num)")
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected
                                        ? AnyShapeStyle(accentGradient)
                                        : AnyShapeStyle(Color.primary.opacity(0.07)),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 12) {
                    Button("Clear") {
                        onSave(0)
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.secondary)

                    Button("Save Rating") {
                        onSave(Int(score100))
                        dismiss()
                    }
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .navigationTitle("Rate Title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Settings Screen (Multi-Layer v2.0.0 Wrapper + Legacy Form Content Bridge)
struct SettingsView: View {
    var body: some View {
        MultiLayerSettingsView()
    }
}

struct CustomShelfPickerSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem
    let accentColor: Color
    @State private var vault = KomaUserVaultStore.shared
    @State private var newShelfName = ""
    @State private var selectedSymbol = "sparkles"
    private let symbolChoices = ["sparkles", "flame.fill", "heart.fill", "star.fill", "bolt.fill", "moon.stars.fill", "bookmark.fill"]

    var body: some View {
        NavigationStack {
            List {
                Section("Assign to Custom Shelves") {
                    if vault.shelves.isEmpty {
                        Text("Create your first custom shelf below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(vault.shelves) { shelf in
                            let contains = shelf.itemIds.contains(item.id)
                            Button {
                                vault.toggleItem(item.id, inShelf: shelf.id)
                            } label: {
                                HStack {
                                    Label(shelf.name, systemImage: shelf.symbolName)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if contains {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(accentColor)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Create New Shelf") {
                    TextField("Shelf name (e.g. Cozy Comfort, Peak Action)", text: $newShelfName)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(symbolChoices, id: \.self) { sym in
                                Button {
                                    selectedSymbol = sym
                                } label: {
                                    Image(systemName: sym)
                                        .frame(width: 34, height: 34)
                                        .background(selectedSymbol == sym ? accentColor : Color.secondary.opacity(0.16), in: Circle())
                                        .foregroundStyle(selectedSymbol == sym ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    Button {
                        vault.createShelf(name: newShelfName, symbolName: selectedSymbol)
                        if let created = vault.shelves.last {
                            vault.toggleItem(item.id, inShelf: created.id)
                        }
                        newShelfName = ""
                    } label: {
                        Label("Create & Add Title", systemImage: "plus.circle.fill")
                            .fontWeight(.bold)
                            .foregroundStyle(accentColor)
                    }
                    .disabled(newShelfName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Custom Shelves")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct LegacySettingsFormContent: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var isTestingAI = false
    @State private var aiTestMessage: String?
    @State private var aiTestSuccess = false
    @State private var isTestingSeanime = false
    @State private var seanimeTestMessage: String?
    @State private var seanimeTestSuccess = false
    @State private var isTestingSuwayomi = false
    @State private var suwayomiTestMessage: String?
    @State private var suwayomiTestSuccess = false
    @State private var showDownloads = false
    @State private var showEpisodeDownloads = false
    @State private var showStorageManager = false
    @AppStorage("koma_auto_skip_oped") private var autoSkipOPED = false
    @AppStorage(KomaMetalVideoEngine.sharedDefaultsModeKey) private var upscalerModeRaw = KomaUpscalerMode.off.rawValue
    @AppStorage(KomaMetalVideoEngine.sharedDefaultsAmbientKey) private var ambientGlowEnabled = false
    @State private var showSuwayomiRepos = false
    @State private var showClearHistoryConfirm = false
    @State private var showImportSyncSheet = false
    @State private var directRepoURLInput = ""
    @State private var isAddingDirectRepo = false
    @State private var directRepoStatusMessage: String?
    @State private var directRepoStatusSuccess = false
    @State private var testingDirectModule: DirectSourceModule?
    @State private var imageCacheSizeText = ImageCacheManager.shared.formattedCacheSize()
    @State private var isTestingAllServers = false
    @State private var serverHealthReport: String?
    @State private var repoPendingDeletion: DirectRepoRecord? = nil

    private var aniListHealth: KomaHealthState {
        store.auth.aniListToken != nil ? .connected : .inactive
    }

    private var traktHealth: KomaHealthState {
        if store.auth.traktToken != nil { return .connected }
        if !store.tmdbApiKey.isEmpty { return .warning }
        return .inactive
    }

    private var aiHealth: KomaHealthState {
        if let msg = aiTestMessage, !msg.isEmpty {
            return aiTestSuccess ? .connected : .warning
        }
        return store.aiConfig.isConfigured ? .connected : .warning
    }

    private var seanimeHealth: KomaHealthState {
        if let msg = seanimeTestMessage, !msg.isEmpty {
            return seanimeTestSuccess ? .connected : .warning
        }
        return store.seanimeConfig.isConfigured ? .connected : .inactive
    }

    private var suwayomiHealth: KomaHealthState {
        if let msg = suwayomiTestMessage, !msg.isEmpty {
            return suwayomiTestSuccess ? .connected : .warning
        }
        return store.suwayomiConfig.isConfigured ? .connected : .inactive
    }

    var body: some View {
        ZStack {
            if KomaLayout.isPad {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
            }
            settingsForm
                .frame(maxWidth: KomaLayout.isPad ? 760 : .infinity)
        }
    }

    private var settingsForm: some View {
        Form {
            Section {
                Toggle("Show NSFW Content", isOn: $store.showNSFWContent)
                    .sensoryFeedback(.selection, trigger: store.showNSFWContent)

                Picker("Theme Mode", selection: $store.themeMode) {
                    ForEach(AppThemeMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Animated Launch Screen", isOn: $store.animatedLaunchScreenEnabled)
                    .sensoryFeedback(.selection, trigger: store.animatedLaunchScreenEnabled)

                Toggle("Force Offline Mode", isOn: Binding(
                    get: { store.networkMonitor.forceOfflineMode },
                    set: { store.networkMonitor.forceOfflineMode = $0 }
                ))
                .sensoryFeedback(.selection, trigger: store.networkMonitor.forceOfflineMode)
            } header: {
                Text("Appearance & Content")
            } footer: {
                Text("Force Offline Mode filters Home and Library to downloaded content and queues progress until online.")
            }

            Section {
                Picker("Where to Load Shows From", selection: $store.sourceMode) {
                    ForEach(KomaSourceMode.allCases) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: store.sourceMode)
            } header: {
                KomaInfoSectionHeader(title: "Where to Load Shows From", info: KomaHelpTopics.whereToLoadShows)
            }

            // AniList Connection
            Section {
                TextField("AniList Client ID", text: $store.aniListClientId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if store.auth.aniListToken != nil {
                    HStack {
                        Label(store.auth.aniListUsername ?? "Connected", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("Sign Out", role: .destructive) {
                            store.auth.logoutAniList()
                            Task { await store.refreshAll() }
                        }
                    }
                } else {
                    Button {
                        Task { await store.connectAniList() }
                    } label: {
                        Label("Sign in with AniList", systemImage: "person.badge.key.fill")
                            .font(.headline)
                    }
                }
            } header: {
                sectionHeaderWithDot("AniList (Anime & Manga)", state: aniListHealth)
            }

            // Koma AI Assistant
            Section {
                Picker("Provider", selection: $store.aiProvider) {
                    ForEach(KomaAIProvider.allCases) { prov in
                        Text(prov.rawValue).tag(prov)
                    }
                }

                switch store.aiProvider {
                case .gemini:
                    SecureField("Gemini API Key (AI Studio)", text: $store.geminiApiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        TextField("Model (e.g. gemini-3.5-flash-lite)", text: $store.geminiModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Menu("Presets") {
                            Button("gemini-3.5-flash-lite (Fast · Default)") {
                                store.geminiModel = "gemini-3.5-flash-lite"
                            }
                            Button("gemini-3.8-flash") {
                                store.geminiModel = "gemini-3.8-flash"
                            }
                            Button("gemini-4-hydrogen") {
                                store.geminiModel = "gemini-4-hydrogen"
                            }
                        }
                        .font(.caption.weight(.bold))
                    }

                    Picker("Thinking Level", selection: $store.geminiThinkingLevel) {
                        ForEach(KomaAIThinkingLevel.allCases) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)

                case .openAICompatible:
                    TextField("Base URL (e.g. http://100.x.y.z:11434)", text: $store.openAIBaseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("API Key (Optional)", text: $store.openAIAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("Model Name", text: $store.openAIModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                case .appleOnDevice:
                    Text("Uses Apple Foundation Models on iOS 26+ when available on your device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Spoiler Shield by Default", isOn: $store.aiSpoilerShieldDefault)

                Button {
                    Task {
                        isTestingAI = true
                        aiTestMessage = nil
                        let started = Date()
                        defer { isTestingAI = false }
                        do {
                            let reply = try await store.testAIConnection()
                            let ms = Int(Date().timeIntervalSince(started) * 1000)
                            aiTestSuccess = true
                            aiTestMessage = "Connected in \(ms)ms: \(reply)"
                        } catch {
                            aiTestSuccess = false
                            aiTestMessage = error.localizedDescription
                        }
                    }
                } label: {
                    HStack {
                        Label("Test AI Connection", systemImage: "sparkles")
                        Spacer()
                        if isTestingAI {
                            ProgressView()
                        }
                    }
                }
                .disabled(!store.aiConfig.isConfigured || isTestingAI)

                if let aiTestMessage {
                    Text(aiTestMessage)
                        .font(.caption)
                        .foregroundStyle(aiTestSuccess ? .green : .red)
                        .textSelection(.enabled)
                }
            } header: {
                sectionHeaderWithDot("Koma AI Assistant", state: aiHealth)
            }

            // Direct Repos (No Laptop)
            directReposSection

            // Server Profiles (Home Wi-Fi vs. Remote)
            Section {
                Picker("Active Profile", selection: Binding(
                    get: { store.activeServerProfile },
                    set: { store.switchServerProfile(to: $0) }
                )) {
                    ForEach(ServerProfileKind.allCases) { profile in
                        Text(profile.rawValue).tag(profile)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                KomaInfoSectionHeader(title: "Server Profiles", info: KomaHelpTopics.whereToLoadShows)
            }

            // Seanime Server
            Section {
                TextField("Server URL (e.g. http://100.x.y.z:43211)", text: $store.seanimeServerURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("Password / Auth Token (Optional)", text: $store.seanimeAuthToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Picker("Default Anime Audio", selection: $store.seanimePreferDub) {
                    Text("Sub").tag(false)
                    Text("Dub").tag(true)
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: store.seanimePreferDub)

                Picker("Default Anime Player", selection: $store.defaultAnimePlayer) {
                    ForEach(AnimePlayerPreference.allCases) { pref in
                        Text(pref.rawValue).tag(pref)
                    }
                }

                if !store.seanimeProviders.isEmpty {
                    Picker("Default Provider", selection: $store.seanimeDefaultProvider) {
                        ForEach(store.seanimeProviders.filter { store.showNSFWContent || !SeanimeService.isAdultProvider($0) }) { prov in
                            Text(prov.supportsDubAudio ? "\(prov.name) · DUB" : prov.name)
                                .tag(prov.id)
                        }
                    }
                }

                NavigationLink {
                    SourcePrioritySettingsView()
                        .environmentObject(store)
                } label: {
                    Label("Priority & Excluded Sources", systemImage: "star.leadinghalf.filled")
                }

                Button {
                    Task {
                        isTestingSeanime = true
                        seanimeTestMessage = nil
                        defer { isTestingSeanime = false }
                        do {
                            let res = try await store.testSeanimeConnection()
                            seanimeTestSuccess = true
                            seanimeTestMessage = "Connected to Seanime v\(res.status.version) · \(res.providers.count) providers"
                        } catch {
                            seanimeTestSuccess = false
                            seanimeTestMessage = error.localizedDescription
                        }
                    }
                } label: {
                    HStack {
                        Label("Test Seanime Connection", systemImage: "play.tv")
                        Spacer()
                        if isTestingSeanime {
                            ProgressView()
                        }
                    }
                }
                .disabled(!store.seanimeConfig.isConfigured || isTestingSeanime)

                if let seanimeTestMessage {
                    Text(seanimeTestMessage)
                        .font(.caption)
                        .foregroundStyle(seanimeTestSuccess ? .green : .red)
                }
            } header: {
                sectionHeaderWithDot("Seanime Server (Anime Streaming)", state: seanimeHealth)
            }

            // Suwayomi Server
            Section {
                TextField("Server URL (e.g. http://100.x.y.z:4567)", text: $store.suwayomiServerURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Username (Optional)", text: $store.suwayomiUsername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("Password (Optional)", text: $store.suwayomiPassword)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button {
                    Task {
                        isTestingSuwayomi = true
                        suwayomiTestMessage = nil
                        defer { isTestingSuwayomi = false }
                        do {
                            let info = try await store.testSuwayomiConnection()
                            suwayomiTestSuccess = true
                            suwayomiTestMessage = "Connected to \(info.name) v\(info.version)"
                        } catch {
                            suwayomiTestSuccess = false
                            suwayomiTestMessage = error.localizedDescription
                        }
                    }
                } label: {
                    HStack {
                        Label("Test Suwayomi Connection", systemImage: "antenna.radiowaves.left.and.right")
                        Spacer()
                        if isTestingSuwayomi {
                            ProgressView()
                        }
                    }
                }
                .disabled(!store.suwayomiConfig.isConfigured || isTestingSuwayomi)

                if let suwayomiTestMessage {
                    Text(suwayomiTestMessage)
                        .font(.caption)
                        .foregroundStyle(suwayomiTestSuccess ? .green : .red)
                }

                Button {
                    showDownloads = true
                } label: {
                    HStack {
                        Label("Offline Manga Downloads", systemImage: "arrow.down.circle.fill")
                        Spacer()
                        Text("\(store.offlineChapters.downloadedChapters.count) ch · \(store.offlineChapters.formattedTotalSize)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                NavigationLink {
                    SuwayomiLanguagesPickerView()
                        .environmentObject(store)
                } label: {
                    HStack {
                        Label("Preferred Search Languages", systemImage: "globe")
                        Spacer()
                        Text(store.suwayomiPreferredLanguages.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Button {
                    showSuwayomiRepos = true
                } label: {
                    HStack {
                        Label("Repos & Extensions", systemImage: "puzzlepiece.extension.fill")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .disabled(!store.suwayomiConfig.isConfigured)

                NavigationLink {
                    SourcePrioritySettingsView()
                        .environmentObject(store)
                } label: {
                    Label("Priority & Excluded Sources", systemImage: "star.leadinghalf.filled")
                }
            } header: {
                sectionHeaderWithDot("Suwayomi Server (Reader & Downloads)", state: suwayomiHealth)
            }

            // Local Watch History
            Section("Local Watch Memory") {
                HStack {
                    Label("Local Watch History", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Text("\(store.watchHistory.trackedCount) anime")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if store.watchHistory.trackedCount > 0 {
                    Button("Clear Watch History", role: .destructive) {
                        showClearHistoryConfirm = true
                    }
                }
            }

            // Active Anime Watch Time & Manga Reading Time Stats
            watchTimeStatsSection

            // Cross-Device Sync (Private GitHub Gist)
            crossDeviceSyncSection

            // Storage & Sync Health
            storageAndHealthSection

            // Trakt + TMDB Connection
            Section {
                TextField("Trakt Client ID", text: $store.traktClientId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("Trakt Client Secret", text: $store.traktClientSecret)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("TMDB API Key (v3)", text: $store.tmdbApiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if store.auth.traktToken != nil {
                    HStack {
                        Label(store.auth.traktUsername ?? "Connected", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("Sign Out", role: .destructive) {
                            store.auth.logoutTrakt()
                            Task { await store.refreshAll() }
                        }
                    }
                } else {
                    Button {
                        Task { await store.connectTrakt() }
                    } label: {
                        Label("Sign in with Trakt", systemImage: "tv.fill")
                            .font(.headline)
                    }
                }
            } header: {
                sectionHeaderWithDot("Trakt & TMDB (TV Shows & Movies)", state: traktHealth)
            }

            if let err = store.auth.authError {
                Section("Auth Status") {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Redirect URIs (Developer Dashboards)") {
                LabeledContent("AniList", value: AppConfig.aniListRedirectURI)
                LabeledContent("Trakt", value: AppConfig.traktRedirectURI)
            }
        }
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
            }
        }
        .sheet(isPresented: $showDownloads) {
            DownloadsSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showEpisodeDownloads) {
            EpisodeDownloadsManagerSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showStorageManager) {
            StorageManagerView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showSuwayomiRepos) {
            SuwayomiReposAndExtensionsSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showImportSyncSheet) {
            ImportSyncJSONSheet()
                .environmentObject(store)
        }
        .sheet(item: $testingDirectModule) { mod in
            DirectSourceTestSheet(module: mod)
                .environmentObject(store)
        }
        .confirmationDialog(
            "Clear all local episode timestamps and watch history on this iPhone?",
            isPresented: $showClearHistoryConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear Local Watch History", role: .destructive) {
                store.watchHistory.clearAll()
                store.showToast("Cleared local watch history")
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(
            "Remove \(repoPendingDeletion?.name ?? "Repo")?",
            isPresented: Binding(
                get: { repoPendingDeletion != nil },
                set: { if !$0 { repoPendingDeletion = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                repoPendingDeletion = nil
            }
            Button("Remove", role: .destructive) {
                if let repo = repoPendingDeletion {
                    store.directRepos.removeRepo(urlString: repo.url)
                    store.scheduleCloudSyncPush()
                    store.showToast("Removed \(repo.name)")
                    repoPendingDeletion = nil
                }
            }
        } message: {
            Text("This deletes the repo and its cached JavaScript modules from this device.")
        }
    }

    private var directReposSection: some View {
        Section {
            NavigationLink {
                DirectRepoSettingsView()
                    .environmentObject(store)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Manage Add-On Sources")
                            .font(.subheadline.weight(.semibold))
                        Text("\(store.directRepos.repos.count) repo\(store.directRepos.repos.count == 1 ? "" : "s") · \(store.directRepos.enabledAnimeModules.count + store.directRepos.enabledMangaModules.count) active")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            HStack(spacing: 6) {
                sectionHeaderWithDot(
                    "Add-On Sources",
                    state: store.directRepos.repos.isEmpty ? .inactive : .connected
                )
                KomaInfoBubble(KomaHelpTopics.directSourceSearch)
            }
        }
    }

    private func addDirectRepo(url: String) async {
        isAddingDirectRepo = true
        directRepoStatusMessage = nil
        defer { isAddingDirectRepo = false }
        do {
            let record = try await store.directRepos.addRepo(urlString: url)
            directRepoURLInput = ""
            directRepoStatusSuccess = true
            directRepoStatusMessage = "Added \(record.name) (\(record.modules.count) module(s))"
            store.scheduleCloudSyncPush()
        } catch {
            directRepoStatusSuccess = false
            directRepoStatusMessage = error.localizedDescription
        }
    }

    private var crossDeviceSyncSection: some View {
        Section {
            SecureField("GitHub Token (gist scope)", text: $store.githubSyncToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            HStack {
                TextField("Gist ID (auto-discovered if blank)", text: $store.githubSyncGistId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if !store.githubSyncGistId.isEmpty {
                    Button {
                        UIPasteboard.general.string = store.githubSyncGistId
                        store.showToast("Copied Gist ID")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let lastSync = store.lastCloudSyncAt {
                HStack {
                    Text("Last Synced")
                    Spacer()
                    Text(lastSync, style: .relative)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task { await store.syncWithGitHubGist(manual: true) }
            } label: {
                HStack {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if store.isSyncingCloud {
                        ProgressView()
                    }
                }
            }
            .disabled(store.githubSyncToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isSyncingCloud)

            if let syncErr = store.cloudSyncError {
                Text(syncErr)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                if let json = store.exportSyncJSON() {
                    UIPasteboard.general.string = json
                    store.showToast("Copied JSON backup to clipboard")
                }
            } label: {
                Label("Export JSON Backup", systemImage: "square.and.arrow.up")
            }

            Button {
                showImportSyncSheet = true
            } label: {
                Label("Import JSON Backup", systemImage: "square.and.arrow.down")
            }
        } header: {
            HStack(spacing: 6) {
                sectionHeaderWithDot(
                    "Device Sync (iPhone & iPad)",
                    state: store.githubSyncToken.isEmpty ? .inactive : (store.cloudSyncError == nil ? .connected : .warning)
                )
                KomaInfoBubble(KomaHelpTopics.cloudSyncAndTrackers)
            }
        }
    }

    private var watchTimeStatsSection: some View {
        Section {
            HStack {
                Label("Anime Watch Time", systemImage: "play.tv.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(WatchTimeTracker.formatDuration(store.watchTime.totalAnimeSeconds))
                    .font(.headline.weight(.bold).monospacedDigit())
                    .foregroundStyle(store.selectedTheme.accentColor)
            }

            HStack {
                Text("Today · This Week (Anime)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(WatchTimeTracker.formatDuration(store.watchTime.todayAnimeSeconds)) · \(WatchTimeTracker.formatDuration(store.watchTime.thisWeekAnimeSeconds))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack {
                Label("Manga Reading Time", systemImage: "book.pages.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(WatchTimeTracker.formatDuration(store.watchTime.totalMangaSeconds))
                    .font(.headline.weight(.bold).monospacedDigit())
                    .foregroundStyle(store.selectedTheme.accentColor)
            }

            HStack {
                Text("Today · This Week (Manga)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(WatchTimeTracker.formatDuration(store.watchTime.todayMangaSeconds)) · \(WatchTimeTracker.formatDuration(store.watchTime.thisWeekMangaSeconds))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Time Spent")
        } footer: {
            Text("Counts active video playback and reading (auto-pauses when idle) and syncs across your devices.")
        }
    }

    private var storageAndHealthSection: some View {
        Section {
            Toggle("Skip OP, ED & Recap Automatically", isOn: $autoSkipOPED)

            Picker("Picture Sharpness", selection: $upscalerModeRaw) {
                ForEach(KomaUpscalerMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode.rawValue)
                }
            }

            Toggle("Ambient Cinema Glow (Player)", isOn: $ambientGlowEnabled)

            Button {
                showStorageManager = true
            } label: {
                HStack {
                    Label("Storage & Cache", systemImage: "externaldrive.fill")
                    Spacer()
                    Text(
                        EpisodeCacheManager.formatBytes(
                            store.episodeCache.autoCacheBytes
                                + store.episodeCache.manualDownloadsBytes
                                + store.offlineChapters.totalStorageBytes
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            Toggle(
                "Smart Episode Pre-Cache",
                isOn: Binding(
                    get: { store.episodeCache.smartPreCacheEnabled },
                    set: { store.episodeCache.smartPreCacheEnabled = $0 }
                )
            )

            Picker(
                "Episodes to Cache Ahead",
                selection: Binding(
                    get: { store.episodeCache.episodesToCacheAhead },
                    set: { store.episodeCache.episodesToCacheAhead = $0 }
                )
            ) {
                Text("Off").tag(0)
                Text("1 Episode").tag(1)
                Text("2 Episodes").tag(2)
                Text("3 Episodes").tag(3)
            }

            Toggle(
                "Wi-Fi Only Downloads",
                isOn: Binding(
                    get: { store.episodeCache.wifiOnly },
                    set: { store.episodeCache.wifiOnly = $0 }
                )
            )

            Picker(
                "After Watching Cached Episode",
                selection: Binding(
                    get: { store.episodeCache.postWatchPolicy },
                    set: { store.episodeCache.postWatchPolicy = $0 }
                )
            ) {
                ForEach(PostWatchCleanupPolicy.allCases) { policy in
                    Text(policy.rawValue).tag(policy)
                }
            }

            Picker(
                "Cache Size Limit",
                selection: Binding(
                    get: { store.episodeCache.maxAutoCacheGB },
                    set: { store.episodeCache.maxAutoCacheGB = $0 }
                )
            ) {
                Text("Off").tag(0)
                Text("2 GB").tag(2)
                Text("5 GB").tag(5)
                Text("10 GB").tag(10)
            }

            HStack {
                Label("Auto Cache Size", systemImage: "bolt.horizontal.circle")
                Spacer()
                Text(store.episodeCache.formattedAutoCacheSize)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if store.episodeCache.autoCacheBytes > 0 {
                Button(role: .destructive) {
                    store.episodeCache.clearAutoCache()
                    store.showToast("Cleared cached episodes")
                } label: {
                    Label("Clear Auto Cache", systemImage: "trash")
                }
            }

            Button {
                showEpisodeDownloads = true
            } label: {
                HStack {
                    Label("Manual Episode Downloads", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    Text("\(store.episodeCache.pinnedDownloads.count) ep · \(store.episodeCache.formattedManualDownloadsSize)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Label("Image Cache", systemImage: "photo.stack")
                Spacer()
                Text(imageCacheSizeText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                ImageCacheManager.shared.clearCache()
                imageCacheSizeText = ImageCacheManager.shared.formattedCacheSize()
                store.showToast("Cleared image cache")
            } label: {
                Label("Clear Image Cache", systemImage: "trash")
            }

            HStack {
                Label("Last Cloud Sync", systemImage: "icloud.and.arrow.up")
                Spacer()
                if let lastSync = store.lastCloudSyncAt {
                    Text(lastSync, style: .relative)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("Never")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task { await store.syncWithGitHubGist(manual: true) }
            } label: {
                HStack {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if store.isSyncingCloud {
                        ProgressView()
                    }
                }
            }
            .disabled(store.githubSyncToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isSyncingCloud)

            Button {
                Task { await runAllServerHealthCheck() }
            } label: {
                HStack {
                    Label("Test Server Connection", systemImage: "antenna.radiowaves.left.and.right")
                    Spacer()
                    if isTestingAllServers {
                        ProgressView()
                    }
                }
            }
            .disabled(isTestingAllServers || (!store.suwayomiConfig.isConfigured && !store.seanimeConfig.isConfigured))

            if let serverHealthReport {
                Text(serverHealthReport)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            KomaInfoSectionHeader(title: "Storage & Sync", info: KomaHelpTopics.offlineDownloadsAndCommute)
        }
        .onAppear {
            imageCacheSizeText = ImageCacheManager.shared.formattedCacheSize()
        }
    }

    private func runAllServerHealthCheck() async {
        isTestingAllServers = true
        defer { isTestingAllServers = false }
        var lines: [String] = []
        var suwOk: Bool? = nil
        var seaOk: Bool? = nil

        if store.suwayomiConfig.isConfigured {
            let start = Date()
            do {
                let info = try await store.testSuwayomiConnection()
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                suwOk = true
                lines.append("Suwayomi: Online (\(ms)ms · v\(info.version))")
            } catch {
                suwOk = false
                lines.append("Suwayomi: Offline (\(error.localizedDescription))")
            }
        }

        if store.seanimeConfig.isConfigured {
            let start = Date()
            do {
                let res = try await store.testSeanimeConnection()
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                seaOk = true
                lines.append("Seanime: Online (\(ms)ms · v\(res.status.version))")
            } catch {
                seaOk = false
                lines.append("Seanime: Offline (\(error.localizedDescription))")
            }
        }

        store.updateServerReachability(suwayomi: suwOk, seanime: seaOk)
        serverHealthReport = lines.joined(separator: "\n")
    }

    private func sectionHeaderWithDot(_ title: String, state: KomaHealthState) -> some View {
        HStack(spacing: 6) {
            KomaStatusDot(state: state)
            Text(title)
        }
    }
}

// MARK: - Seanime Anime Streaming Section (16:9 Stills + Local Timestamp Progress Overlay)
private struct SeanimeAnimeSection: View {
    @EnvironmentObject var store: KomaStore
    let item: MediaItem
    var preferDubOverride: Bool? = nil
    var pinnedRawSource: PinnedRawSourceContext? = nil

    @State private var selectedProvider: String = ""
    @State private var isDub: Bool = false
    @State private var episodes: [SeanimeEpisode] = []
    @State private var richMetadata: [Int: RichEpisodeMetadata] = [:]
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var episodeSearch = ""
    @State private var selectedRangeIndex = 0
    @State private var sortDescending = false
    @State private var blurUnwatchedThumbnails = false
    @State private var playerContext: AnimePlayerLaunchContext?
    @State private var askEpisodeNumber: Int?
    @State private var showPlayerPicker = false
    @State private var showProviderSearch = false
    @State private var hasInitializedPreferences = false
    @State private var episodeLoadTask: Task<Void, Never>?
    @State private var activeDirectModule: DirectSourceModule?
    @State private var activeDirectMediaId: String?
    @State private var directEpisodes: [DirectEpisode] = []
    @State private var activePCBridgeSourceId: String?
    @State private var activePCBridgeSourceName: String?
    @State private var pcBridgeEpisodes: [PCBridgeEpisode] = []
    @State private var pcBridgeLocalSubtitleCount: Int = 0

    private var currentProgress: Int {
        store.library.first(where: { $0.id == item.id })?.progress ?? item.progress
    }

    private var localWatchRecord: LocalAnimeWatchRecord? {
        store.watchHistory.record(for: item.anilistId)
    }

    private var nextEpisodeNumber: Int {
        if let rec = localWatchRecord {
            return rec.hasResumableLastEpisode ? rec.lastEpisodeNumber : rec.nextTargetEpisodeNumber
        }
        let target = currentProgress + 1
        if episodes.contains(where: { $0.number == target }) {
            return target
        }
        return episodes.first?.number ?? max(1, target)
    }

    private var activeProviderName: String {
        if let bridgeName = activePCBridgeSourceName, activePCBridgeSourceId != nil {
            return "PC · \(bridgeName)"
        }
        if let directMod = activeDirectModule {
            return directMod.name
        }
        return store.seanimeProviders.first(where: { $0.id == selectedProvider })?.name
            ?? store.directRepos.module(byId: selectedProvider)?.name
            ?? selectedProvider
    }

    private var effectiveEpisodes: [SeanimeEpisode] {
        if store.isEffectivelyOffline {
            return store.episodeCache.cachedEpisodes(for: item.anilistId)
                .map { SeanimeEpisode(number: $0.episodeNumber, title: $0.episodeTitle, image: nil, description: nil) }
        }
        if !episodes.isEmpty {
            return episodes
        }
        guard let alId = item.anilistId else { return [] }
        return store.episodeCache.records.values
            .filter { $0.anilistId == alId }
            .sorted { $0.episodeNumber < $1.episodeNumber }
            .map { SeanimeEpisode(number: $0.episodeNumber, title: $0.episodeTitle, image: nil, description: nil) }
    }

    private var episodeRanges: [(label: String, range: ClosedRange<Int>)] {
        let maxNum = effectiveEpisodes.map(\.number).max() ?? 0
        guard maxNum > 24 else { return [] }
        var ranges: [(String, ClosedRange<Int>)] = []
        var start = 1
        while start <= maxNum {
            let end = min(start + 24, maxNum)
            ranges.append(("\(start)–\(end)", start...end))
            start += 25
        }
        return ranges
    }

    private var filteredEpisodes: [SeanimeEpisode] {
        var list = effectiveEpisodes
        let trimmed = episodeSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            list = list.filter { ep in
                let richTitle = richMetadata[ep.number]?.title ?? ep.title ?? ""
                return String(ep.number).contains(trimmed)
                    || richTitle.localizedCaseInsensitiveContains(trimmed)
            }
        } else if !episodeRanges.isEmpty, episodeRanges.indices.contains(selectedRangeIndex) {
            let r = episodeRanges[selectedRangeIndex].range
            list = list.filter { r.contains($0.number) }
        }
        return sortDescending ? list.sorted { $0.number > $1.number } : list.sorted { $0.number < $1.number }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Episodes")
                            .font(.headline)
                        if store.isEffectivelyOffline {
                            Text("OFFLINE")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.22), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }
                    if store.isEffectivelyOffline {
                        Text("\(effectiveEpisodes.count) episode(s) available offline")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !selectedProvider.isEmpty {
                        let sourceKind = activeDirectModule != nil ? "Direct" : "Seanime"
                        Text("\(sourceKind) · \(activeProviderName) (\(isDub ? "Dub" : "Sub"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if !store.isEffectivelyOffline && (store.canUseSeanime || (store.sourceMode.allowsDirectRepos && !store.directRepos.enabledAnimeModules.isEmpty)) {
                    Button {
                        let prevDub = isDub
                        let prevProv = selectedProvider
                        isDub.toggle()
                        store.watchHistory.setPreferredAudio(item: item, isDub: isDub, provider: selectedProvider)
                        episodes = []
                        triggerEpisodeLoad(revertDubOnEmpty: prevDub, revertProviderOnEmpty: prevProv)
                    } label: {
                        Text(isDub ? "DUB" : "SUB")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                isDub
                                    ? AnyShapeStyle(store.selectedTheme.accentGradient)
                                    : AnyShapeStyle(Color.primary.opacity(0.08)),
                                in: Capsule()
                            )
                            .foregroundStyle(isDub ? .white : .primary)
                    }
                    .buttonStyle(.plain)

                    if !store.seanimeProviders.isEmpty || !store.directRepos.enabledAnimeModules.isEmpty || KomaPCBridgeService.shared.isConfiguredOrDiscovered {
                        Button {
                            showProviderSearch = true
                        } label: {
                            HStack(spacing: 4) {
                                Text("Source: \(activeProviderName.isEmpty ? "Auto" : activeProviderName)")
                                    .lineLimit(1)
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.6))
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                    }

                    if !effectiveEpisodes.isEmpty {
                        Menu {
                            let ascending = effectiveEpisodes.sorted { $0.number < $1.number }
                            let unwatched = ascending.filter { ep in
                                let loc = store.watchHistory.episodeProgress(anilistId: item.anilistId, episodeNumber: ep.number)
                                return ep.number > currentProgress && loc?.isCompleted != true
                            }
                            let nextPool = unwatched.isEmpty ? ascending : unwatched

                            Button {
                                enqueueBatchDownload(Array(nextPool.prefix(3)))
                            } label: {
                                Label("Download Next 3 Episodes", systemImage: "arrow.down.circle")
                            }

                            Button {
                                enqueueBatchDownload(Array(nextPool.prefix(5)))
                            } label: {
                                Label("Download Next 5 Episodes", systemImage: "arrow.down.circle")
                            }

                            if !unwatched.isEmpty {
                                Button {
                                    enqueueBatchDownload(unwatched)
                                } label: {
                                    Label("Download Unwatched (\(unwatched.count))", systemImage: "arrow.down.to.line")
                                }
                            }

                            Button {
                                enqueueBatchDownload(filteredEpisodes.sorted { $0.number < $1.number })
                            } label: {
                                Label(
                                    episodeRanges.isEmpty
                                        ? "Download Season (\(effectiveEpisodes.count))"
                                        : "Download Current Range (\(filteredEpisodes.count))",
                                    systemImage: "square.and.arrow.down.on.square"
                                )
                            }

                            if let alId = item.anilistId,
                               store.episodeCache.activeDownloads.values.contains(where: { $0.anilistId == alId }) {
                                Divider()
                                Button(role: .destructive) {
                                    let ids = store.episodeCache.activeDownloads.values
                                        .filter { $0.anilistId == alId }
                                        .map(\.id)
                                    for id in ids {
                                        store.episodeCache.cancelDownload(id: id)
                                    }
                                    store.showToast("Cancelled active downloads")
                                } label: {
                                    Label("Cancel Active Downloads", systemImage: "xmark.circle")
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.down.to.line.circle")
                                .font(.caption.weight(.bold))
                                .frame(width: 28, height: 28)
                                .background(Color.primary.opacity(0.08), in: Circle())
                        }
                    }

                    Button {
                        triggerEpisodeLoad(forceRefresh: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .disabled(isLoading)
                }
            }

            if isLoading && effectiveEpisodes.isEmpty {
                KomaSkeletonEpisodeList(count: 4)
            } else if !store.seanimeConfig.isConfigured && store.directRepos.enabledAnimeModules.isEmpty && !KomaPCBridgeService.shared.isConfiguredOrDiscovered && effectiveEpisodes.isEmpty {
                Text("Add an add-on source, connect a server, or open Koma on your PC on home Wi-Fi.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let errorMessage, effectiveEpisodes.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !effectiveEpisodes.isEmpty {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Filter episodes...", text: $episodeSearch)
                            .font(.caption)
                            .textFieldStyle(.plain)
                        if !episodeSearch.isEmpty {
                            Button { episodeSearch = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            blurUnwatchedThumbnails.toggle()
                        }
                    } label: {
                        Image(systemName: blurUnwatchedThumbnails ? "eye.slash.fill" : "eye.fill")
                            .font(.caption.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(blurUnwatchedThumbnails ? store.selectedTheme.accentColor.opacity(0.22) : Color.primary.opacity(0.06), in: Circle())
                            .foregroundStyle(blurUnwatchedThumbnails ? store.selectedTheme.accentColor : .primary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            sortDescending.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(Color.primary.opacity(0.06), in: Circle())
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }

                if !episodeRanges.isEmpty && episodeSearch.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(episodeRanges.indices, id: \.self) { idx in
                                let active = selectedRangeIndex == idx
                                Button {
                                    selectedRangeIndex = idx
                                } label: {
                                    Text(episodeRanges[idx].label)
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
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
                    }
                }

                LazyVStack(spacing: 10) {
                    ForEach(filteredEpisodes) { ep in
                        episodeRow(ep)
                    }
                }
            }
        }
        .padding(16)
        .komaEditorialCard(cornerRadius: 18)
        .task(id: item.id) {
            if !hasInitializedPreferences {
                hasInitializedPreferences = true
                if let pinned = store.sourceMappings.animeMapping(for: item) {
                    isDub = pinned.preferDub
                    selectedProvider = pinned.providerId
                } else if let saved = store.watchHistory.record(for: item.anilistId) {
                    isDub = saved.prefersDub
                    if let savedProv = saved.preferredProvider, !savedProv.isEmpty {
                        selectedProvider = savedProv
                    }
                } else {
                    isDub = preferDubOverride ?? store.seanimePreferDub
                }
            }
            await store.loadSeanimeProvidersIfNeeded()
            if selectedProvider.isEmpty {
                selectedProvider = store.seanimeDefaultProvider
            }
            let hasDirect = !store.directRepos.enabledAnimeModules.isEmpty || store.directAnimeBinding(for: item.id) != nil
            let hasPC = KomaPCBridgeService.shared.canAutoFallbackToPC
            if (store.seanimeConfig.isConfigured || hasDirect || hasPC) && episodes.isEmpty {
                await loadEpisodes()
            }
        }
        .sheet(isPresented: $showProviderSearch) {
            SeanimeProviderSearchSheet(item: item, initialDub: isDub) { match in
                selectedProvider = match.providerId
                isDub = match.isDub
                episodes = match.episodes
                errorMessage = nil
                if match.isPCBridge, let bridgeSrcId = match.pcBridgeSourceId {
                    activePCBridgeSourceId = bridgeSrcId
                    activePCBridgeSourceName = match.providerName
                    pcBridgeEpisodes = match.pcBridgeEpisodes
                    activeDirectModule = nil
                    activeDirectMediaId = nil
                    directEpisodes = []
                } else if match.isDirectRepo, let mod = match.directModule, let mediaId = match.directMediaId {
                    activePCBridgeSourceId = nil
                    activePCBridgeSourceName = nil
                    pcBridgeEpisodes = []
                    activeDirectModule = mod
                    activeDirectMediaId = mediaId
                    directEpisodes = match.directEpisodes
                    store.saveDirectAnimeBinding(
                        KomaStore.DirectSourceBinding(
                            moduleId: mod.id,
                            mediaId: mediaId,
                            title: item.title,
                            moduleName: mod.name
                        ),
                        for: item.id
                    )
                } else {
                    activePCBridgeSourceId = nil
                    activePCBridgeSourceName = nil
                    pcBridgeEpisodes = []
                    activeDirectModule = nil
                    activeDirectMediaId = nil
                    directEpisodes = []
                }
                store.sourceMappings.pinAnimeSource(
                    for: item,
                    providerId: match.providerId,
                    providerName: match.providerName,
                    preferDub: match.isDub,
                    remoteAnimeId: match.directMediaId
                )
                store.watchHistory.setPreferredAudio(item: item, isDub: match.isDub, provider: match.providerId)
                store.scheduleCloudSyncPush()
                store.showToast("Pinned \(match.providerName)")
            }
            .environmentObject(store)
        }
        .onDisappear {
            episodeLoadTask?.cancel()
        }
        .fullScreenCover(item: $playerContext, onDismiss: {
            if let saved = store.watchHistory.record(for: item.anilistId) {
                let changed = (saved.prefersDub != isDub)
                    || (saved.preferredProvider != nil && saved.preferredProvider != selectedProvider)
                isDub = saved.prefersDub
                if let savedProv = saved.preferredProvider, !savedProv.isEmpty {
                    selectedProvider = savedProv
                }
                if changed {
                    episodes = []
                    triggerEpisodeLoad()
                }
            }
        }) { ctx in
            AnimePlayerView(context: ctx)
                .environmentObject(store)
        }
        .confirmationDialog("Choose Player", isPresented: $showPlayerPicker, titleVisibility: .visible) {
            let ep = askEpisodeNumber ?? nextEpisodeNumber
            Button("Koma Player (Built-in)") {
                openInternalPlayer(episodeNumber: ep)
            }
            if ExternalPlayerLauncher.isInstalled(.vlc) {
                Button("VLC") {
                    Task { await openExternal(.vlc, episodeNumber: ep) }
                }
            }
            if ExternalPlayerLauncher.isInstalled(.infuse) {
                Button("Infuse") {
                    Task { await openExternal(.infuse, episodeNumber: ep) }
                }
            }
            if ExternalPlayerLauncher.isInstalled(.outplayer) {
                Button("Outplayer") {
                    Task { await openExternal(.outplayer, episodeNumber: ep) }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func episodeRow(_ ep: SeanimeEpisode) -> some View {
        let localEp = store.watchHistory.episodeProgress(anilistId: item.anilistId, episodeNumber: ep.number)
        let watched = ep.number <= currentProgress || (localEp?.isCompleted == true)
        let rich = richMetadata[ep.number]
        let thumbURL = rich?.thumbnailURL ?? ep.image ?? item.bannerURL ?? item.coverURL
        let epTitle = SeanimeService.formattedEpisodeTitle(
            number: ep.number,
            rawTitle: (rich?.title?.isEmpty == false) ? rich?.title : ep.title
        )
        let shouldBlur = blurUnwatchedThumbnails && !watched

        return HStack(spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                launchPlayer(episodeNumber: ep.number)
            } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomLeading) {
                        Group {
                            if shouldBlur {
                                PosterImage(urlString: thumbURL, cornerRadius: 10)
                                    .frame(width: 116, height: 66)
                                    .blur(radius: 8)
                            } else {
                                PosterImage(urlString: thumbURL, cornerRadius: 10)
                                    .frame(width: 116, height: 66)
                            }
                        }
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        HStack(spacing: 4) {
                            Text("E\(ep.number)")
                                .font(.system(size: 10, weight: .heavy).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.76), in: Capsule())
                                .foregroundStyle(.white)

                            Spacer(minLength: 2)

                            if let localEp, localEp.hasResumableOffset {
                                Text(LocalAnimeWatchRecord.formatTimestamp(localEp.positionSeconds))
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(store.selectedTheme.accentColor, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.bottom, (localEp != nil && localEp!.progressFraction > 0) ? 6 : 5)

                        if let localEp, localEp.progressFraction > 0 {
                            VStack {
                                Spacer()
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Rectangle()
                                            .fill(Color.black.opacity(0.5))
                                        Rectangle()
                                            .fill(watched ? Color.green : store.selectedTheme.accentColor)
                                            .frame(width: geo.size.width * localEp.progressFraction)
                                    }
                                }
                                .frame(height: 3)
                            }
                            .frame(width: 116, height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(epTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(watched ? .secondary : .primary)
                                .lineLimit(2)
                            if watched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            }
                        }

                        HStack(spacing: 6) {
                            if let localEp, localEp.hasResumableOffset {
                                Text("Resume at \(LocalAnimeWatchRecord.formatTimestamp(localEp.positionSeconds))")
                                    .foregroundStyle(store.selectedTheme.accentColor)
                                    .fontWeight(.semibold)
                            } else {
                                if let mins = rich?.runtimeMinutes, mins > 0 {
                                    Text("\(mins)m")
                                }
                                if let air = rich?.airDate, !air.isEmpty {
                                    Text(air)
                                }
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            episodeDownloadControl(for: ep, title: epTitle)

            Menu {
                Button {
                    openInternalPlayer(episodeNumber: ep.number)
                } label: {
                    Label("Play in Koma Player", systemImage: "play.rectangle.fill")
                }
                Button {
                    Task { await openExternal(.vlc, episodeNumber: ep.number) }
                } label: {
                    Label("Open in VLC", systemImage: "play.circle")
                }
                Button {
                    Task { await openExternal(.infuse, episodeNumber: ep.number) }
                } label: {
                    Label("Open in Infuse", systemImage: "film")
                }
                Button {
                    Task { await openExternal(.outplayer, episodeNumber: ep.number) }
                } label: {
                    Label("Open in Outplayer", systemImage: "play.tv")
                }
                Divider()
                Button {
                    Task {
                        let prov = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
                        await store.copyAnimeStreamURL(
                            item: item,
                            episodeNumber: ep.number,
                            preferredProvider: prov,
                            dub: isDub
                        )
                    }
                } label: {
                    Label("Copy Stream URL", systemImage: "doc.on.doc")
                }
                if let localEp, localEp.hasResumableOffset, let alId = item.anilistId {
                    Button {
                        store.watchHistory.resetTimestamp(anilistId: alId, episodeNumber: ep.number)
                        store.showToast("Reset Ep. \(ep.number) timestamp")
                    } label: {
                        Label("Reset Timestamp", systemImage: "arrow.counterclockwise")
                    }
                }
                Button {
                    store.watchHistory.markEpisodeCompleted(
                        item: item,
                        episodeNumber: ep.number,
                        episodeTitle: ep.title,
                        durationSeconds: localEp?.durationSeconds ?? 0,
                        isDub: isDub,
                        provider: selectedProvider
                    )
                    Task { await store.completeAnimeEpisode(item: item, episodeNumber: ep.number) }
                } label: {
                    Label("Mark Watched", systemImage: "checkmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func episodeDownloadControl(for ep: SeanimeEpisode, title: String) -> some View {
        let dlProgress = store.episodeCache.downloadProgress(
            anilistId: item.anilistId,
            episodeNumber: ep.number,
            isDub: isDub
        )
        let cachedRecord = store.episodeCache.record(
            anilistId: item.anilistId,
            episodeNumber: ep.number,
            isDub: isDub
        )

        if let prog = dlProgress {
            Menu {
                Button {
                    store.episodeCache.togglePauseDownload(id: prog.id)
                } label: {
                    Label(prog.isPaused ? "Resume Download" : "Pause Download", systemImage: prog.isPaused ? "play.fill" : "pause.fill")
                }
                Button(role: .destructive) {
                    store.episodeCache.cancelDownload(id: prog.id)
                    store.showToast("Cancelled Ep. \(ep.number) download")
                } label: {
                    Label("Cancel Download", systemImage: "xmark.circle")
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.14), lineWidth: 2.6)
                    Circle()
                        .trim(from: 0, to: min(max(prog.fraction, 0.04), 1.0))
                        .stroke(
                            prog.isPaused ? Color.orange : store.selectedTheme.accentColor,
                            style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Image(systemName: prog.isPaused ? "pause.fill" : "stop.fill")
                        .font(.system(size: 8.5, weight: .black))
                        .foregroundStyle(prog.isPaused ? .orange : store.selectedTheme.accentColor)
                }
                .frame(width: 28, height: 28)
            }
        } else if let rec = cachedRecord, rec.isPinnedDownload {
            Menu {
                Button {
                    openInternalPlayer(episodeNumber: ep.number)
                } label: {
                    Label("Play Offline (\(rec.formattedSize))", systemImage: "play.circle.fill")
                }
                Button(role: .destructive) {
                    store.episodeCache.deleteCachedEpisode(id: rec.id)
                    store.showToast("Deleted Ep. \(ep.number) (\(rec.formattedSize))")
                } label: {
                    Label("Delete Download (\(rec.formattedSize))", systemImage: "trash")
                }
            } label: {
                VStack(spacing: 1) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.green)
                    Text(rec.formattedSize)
                        .font(.system(size: 8, weight: .bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(minWidth: 34)
            }
        } else {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                startSingleEpisodeDownload(ep, title: title)
            } label: {
                Image(systemName: cachedRecord != nil ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(cachedRecord != nil ? store.selectedTheme.accentColor : .secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private func startSingleEpisodeDownload(_ ep: SeanimeEpisode, title: String) {
        let prov = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
        let wasAutoCached = store.episodeCache.record(
            anilistId: item.anilistId,
            episodeNumber: ep.number,
            isDub: isDub
        ) != nil
        let resolver = store.makeEpisodeStreamResolver(
            for: item,
            preferredProvider: prov,
            isDub: isDub
        )
        let started = store.episodeCache.downloadEpisodeManually(
            item: item,
            episodeNumber: ep.number,
            episodeTitle: title,
            isDub: isDub,
            streamResolver: resolver
        )
        if started {
            store.showToast(wasAutoCached ? "Pinned Ep. \(ep.number) from Smart Cache" : "Downloading Ep. \(ep.number)")
        } else if store.episodeCache.wifiOnly && !store.episodeCache.isOnWiFi {
            store.showToast("Wi-Fi Only is enabled in Settings")
        }
    }

    private func enqueueBatchDownload(_ list: [SeanimeEpisode]) {
        guard !list.isEmpty else { return }
        let prov = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
        let resolver = store.makeEpisodeStreamResolver(
            for: item,
            preferredProvider: prov,
            isDub: isDub
        )
        let pairs = list.map { ep -> (number: Int, title: String?) in
            let richTitle = richMetadata[ep.number]?.title ?? ep.title
            return (ep.number, richTitle)
        }
        let count = store.episodeCache.downloadEpisodeBatch(
            item: item,
            episodes: pairs,
            isDub: isDub,
            streamResolver: resolver
        )
        if count > 0 {
            store.showToast("Queued \(count) episode(s) for offline download")
        } else if store.episodeCache.wifiOnly && !store.episodeCache.isOnWiFi {
            store.showToast("Wi-Fi Only is enabled in Settings")
        }
    }

    private func launchPlayer(episodeNumber: Int) {
        switch store.defaultAnimePlayer {
        case .koma:
            openInternalPlayer(episodeNumber: episodeNumber)
        case .vlc, .infuse, .outplayer:
            let target = store.defaultAnimePlayer
            Task { await openExternal(target, episodeNumber: episodeNumber) }
        case .ask:
            askEpisodeNumber = episodeNumber
            showPlayerPicker = true
        }
    }

    private func openInternalPlayer(episodeNumber: Int) {
        let provider = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
        let baseList = effectiveEpisodes
        let epList = baseList.isEmpty
            ? [SeanimeEpisode(number: episodeNumber, title: nil, image: nil, description: nil)]
            : baseList

        playerContext = AnimePlayerLaunchContext(
            item: item,
            episodes: epList,
            initialEpisodeNumber: episodeNumber,
            initialProvider: provider,
            initialDub: isDub,
            providers: store.seanimeProviders,
            directModule: activeDirectModule,
            directMediaId: activeDirectMediaId,
            directEpisodes: directEpisodes,
            pcBridgeSourceId: activePCBridgeSourceId,
            pcBridgeEpisodes: pcBridgeEpisodes,
            pcBridgeLocalSubtitleCount: pcBridgeLocalSubtitleCount
        )
    }

    private func openExternal(_ target: AnimePlayerPreference, episodeNumber: Int) async {
        let provider = selectedProvider.isEmpty ? store.seanimeDefaultProvider : selectedProvider
        await store.launchExternalAnimePlayer(
            item: item,
            episodeNumber: episodeNumber,
            preferredProvider: provider,
            dub: isDub,
            player: target
        )
    }

    private func triggerEpisodeLoad(
        forceRefresh: Bool = false,
        revertDubOnEmpty: Bool? = nil,
        revertProviderOnEmpty: String? = nil
    ) {
        episodeLoadTask?.cancel()
        episodeLoadTask = Task {
            await loadEpisodes(
                forceRefresh: forceRefresh,
                revertDubOnEmpty: revertDubOnEmpty,
                revertProviderOnEmpty: revertProviderOnEmpty
            )
        }
    }

    private func loadEpisodes(
        forceRefresh: Bool = false,
        revertDubOnEmpty: Bool? = nil,
        revertProviderOnEmpty: String? = nil
    ) async {
        guard !store.isEffectivelyOffline else { return }

        if let pinned = pinnedRawSource, pinned.mediaCategory == .anime {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            if pinned.sourceType == .directAddon,
               let mod = store.directRepos.module(byId: pinned.sourceId) {
                do {
                    let fetched = try await store.jsRuntime.getEpisodes(module: mod, mediaId: pinned.rawMediaId)
                    activeDirectModule = mod
                    activeDirectMediaId = pinned.rawMediaId
                    directEpisodes = fetched
                    selectedProvider = mod.id
                    episodes = fetched.map { SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil) }
                    if fetched.isEmpty {
                        errorMessage = "No episodes returned by \(mod.name)."
                    }
                } catch {
                    errorMessage = error.localizedDescription
                }
                return
            } else if pinned.sourceType == .pcBridge {
                do {
                    let pcEps = try await KomaPCBridgeService.shared.fetchEpisodes(sourceId: pinned.sourceId, url: pinned.rawUrl)
                        .sorted { $0.episodeNumber < $1.episodeNumber }
                    activePCBridgeSourceId = pinned.sourceId
                    activePCBridgeSourceName = pinned.sourceName
                    pcBridgeEpisodes = pcEps
                    selectedProvider = "pcbridge:\(pinned.sourceId)"
                    episodes = pcEps.map {
                        SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
                    }
                    if pcEps.isEmpty {
                        errorMessage = "No episodes returned by \(pinned.sourceName)."
                    }
                } catch {
                    errorMessage = error.localizedDescription
                }
                return
            } else if pinned.sourceType == .seanime, !pinned.preloadedSeanimeEpisodes.isEmpty {
                selectedProvider = pinned.sourceId
                episodes = pinned.preloadedSeanimeEpisodes
                return
            }
        }

        let boundDirect = store.sourceMode.allowsDirectRepos ? store.directAnimeBinding(for: item.id) : nil
        let explicitDirectMod = store.sourceMode.allowsDirectRepos
            ? (activeDirectModule
                ?? store.directRepos.module(byId: selectedProvider)
                ?? boundDirect.flatMap { store.directRepos.module(byId: $0.moduleId) })
            : nil
        let enabledDirectModules = store.sourceMode.allowsDirectRepos
            ? store.directRepos.enabledAnimeModules.filter { store.showNSFWContent || !$0.isNsfw }
            : []

        // 1. Direct Repo (JavaScriptCore) path if pinned/bound or when Seanime is unconfigured
        if let directMod = explicitDirectMod {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            let candidateTitles = ([item.title, item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
            var mediaIdStr = (boundDirect?.moduleId == directMod.id ? boundDirect?.mediaId : nil)
                ?? (activeDirectModule?.id == directMod.id ? activeDirectMediaId : nil)
            if mediaIdStr == nil {
                let hits = await store.searchDirectModules(modules: [directMod], query: item.title, alternativeQueries: Array(candidateTitles.dropFirst()))
                if let best = SmartSearchEngine.bestDirectMatch(in: hits.map(\.result), for: candidateTitles) {
                    mediaIdStr = best.id
                    store.saveDirectAnimeBinding(
                        KomaStore.DirectSourceBinding(moduleId: directMod.id, mediaId: best.id, title: best.title, moduleName: directMod.name),
                        for: item.id
                    )
                }
            }
            if let mediaIdStr,
               let fetched = try? await store.jsRuntime.getEpisodes(module: directMod, mediaId: mediaIdStr),
               !fetched.isEmpty {
                activeDirectModule = directMod
                activeDirectMediaId = mediaIdStr
                directEpisodes = fetched
                selectedProvider = directMod.id
                episodes = fetched.map { SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil) }
                if let mediaId = item.anilistId {
                    richMetadata = await EpisodeMetadataService.shared.fetchMetadata(anilistId: mediaId)
                }
                return
            }
        }

        if !store.canUseSeanime && !enabledDirectModules.isEmpty {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            let candidateTitles = ([item.title, item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
            let hits = await store.searchDirectModules(modules: enabledDirectModules, query: item.title, alternativeQueries: Array(candidateTitles.dropFirst()))
            if let firstHit = hits.first,
               let fetched = try? await store.jsRuntime.getEpisodes(module: firstHit.module, mediaId: firstHit.result.id),
               !fetched.isEmpty {
                activeDirectModule = firstHit.module
                activeDirectMediaId = firstHit.result.id
                directEpisodes = fetched
                selectedProvider = firstHit.module.id
                episodes = fetched.map { SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil) }
                store.saveDirectAnimeBinding(
                    KomaStore.DirectSourceBinding(moduleId: firstHit.module.id, mediaId: firstHit.result.id, title: firstHit.result.title, moduleName: firstHit.module.name),
                    for: item.id
                )
            } else if await tryFallbackToPCBridgeAnime() {
                return
            } else {
                errorMessage = "No matching episodes found. Tap Source to pick another source."
            }
            if let mediaId = item.anilistId {
                richMetadata = await EpisodeMetadataService.shared.fetchMetadata(anilistId: mediaId)
            }
            return
        }

        if !store.canUseSeanime {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            let ok = await tryFallbackToPCBridgeAnime()
            if !ok {
                errorMessage = "No matching episodes found on your PC."
            }
            return
        }

        guard store.canUseSeanime,
              let mediaId = item.anilistId else { return }
        if forceRefresh {
            await store.seanime.invalidateCache(for: mediaId)
        }
        await store.loadSeanimeProvidersIfNeeded()
        if selectedProvider.isEmpty {
            selectedProvider = store.seanimeDefaultProvider
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        async let metaTask = EpisodeMetadataService.shared.fetchMetadata(anilistId: mediaId)

        do {
            let result = try await store.seanime.fetchEpisodesWithFallback(
                config: store.seanimeConfig,
                anilistId: mediaId,
                preferredProvider: selectedProvider,
                allProviders: store.seanimeProviders,
                dub: isDub,
                includeNsfw: store.showNSFWContent,
                priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
            )
            guard !Task.isCancelled else { return }
            episodes = result.episodes
            if selectedProvider != result.providerId {
                selectedProvider = result.providerId
                store.watchHistory.setPreferredAudio(item: item, isDub: isDub, provider: result.providerId)
            }

            // Auto-jump range filter to user's next episode
            if !episodeRanges.isEmpty {
                let nextEp = nextEpisodeNumber
                if let rIdx = episodeRanges.firstIndex(where: { $0.range.contains(nextEp) }) {
                    selectedRangeIndex = rIdx
                }
            }
        } catch is CancellationError {
            return
        } catch {
            if let prevDub = revertDubOnEmpty {
                let requestedLabel = isDub ? "English Dub" : "Sub"
                let prevLabel = prevDub ? "Dub" : "Sub"
                isDub = prevDub
                if let prevProv = revertProviderOnEmpty, !prevProv.isEmpty {
                    selectedProvider = prevProv
                }
                store.watchHistory.setPreferredAudio(item: item, isDub: prevDub, provider: selectedProvider)
                store.showToast("No \(requestedLabel) found across providers — staying on \(prevLabel)")
                if let fallback = try? await store.seanime.fetchEpisodesWithFallback(
                    config: store.seanimeConfig,
                    anilistId: mediaId,
                    preferredProvider: selectedProvider,
                    allProviders: store.seanimeProviders,
                    dub: prevDub,
                    includeNsfw: store.showNSFWContent,
                    priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                    excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
                ) {
                    episodes = fallback.episodes
                    selectedProvider = fallback.providerId
                    errorMessage = nil
                } else if await tryFallbackToPCBridgeAnime() {
                    errorMessage = nil
                } else {
                    episodes = []
                    errorMessage = error.localizedDescription
                }
            } else if await tryFallbackToPCBridgeAnime() {
                errorMessage = nil
            } else {
                episodes = []
                errorMessage = error.localizedDescription
            }
        }

        richMetadata = await metaTask
    }

    private func tryFallbackToPCBridgeAnime() async -> Bool {
        let pcBridge = KomaPCBridgeService.shared
        guard pcBridge.canAutoFallbackToPC else { return false }
        let candidateTitles = ([item.title, item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
        guard let matched = await pcBridge.autoMatchAnimeOnPC(
            titles: candidateTitles,
            anilistId: item.anilistId,
            includeNsfw: store.showNSFWContent
        ) else {
            return false
        }
        activePCBridgeSourceId = matched.source.id
        activePCBridgeSourceName = matched.source.name
        pcBridgeEpisodes = matched.episodes
        pcBridgeLocalSubtitleCount = matched.localItems.first?.subtitleCount ?? 0
        activeDirectModule = nil
        activeDirectMediaId = nil
        directEpisodes = []
        selectedProvider = "pcbridge:\(matched.source.id)"
        episodes = matched.episodes.map {
            SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
        }
        if let mediaId = item.anilistId {
            richMetadata = await EpisodeMetadataService.shared.fetchMetadata(anilistId: mediaId)
        }
        return true
    }
}

// MARK: - Suwayomi Reader & Chapters Section (120Hz Typographic Cards)
private struct SuwayomiMangaSection: View {
    @EnvironmentObject var store: KomaStore
    let item: MediaItem
    var pinnedRawSource: PinnedRawSourceContext? = nil

    @State private var matchedManga: SuwayomiManga?
    @State private var chapters: [SuwayomiChapter] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var sortDescending = true
    @State private var selectedRangeIndex = 0
    @State private var showMatchPicker = false
    @State private var readerContext: ReaderLaunchContext?
    @State private var activePCBridgeSourceId: String?
    @State private var activePCBridgeSourceName: String?
    @State private var pcBridgeChapters: [PCBridgeChapter] = []
    @State private var activeDirectModule: DirectSourceModule?
    @State private var activeDirectChapters: [DirectChapter] = []
    @State private var activeDirectMangaId: String?

    private var offlineRecords: [DownloadedChapterRecord] {
        store.offlineChapters.chapters(for: item.id)
    }

    private var effectiveChaptersDescending: [SuwayomiChapter] {
        if store.isEffectivelyOffline {
            return offlineRecords.map { $0.asSuwayomiChapter }
        }
        if !chapters.isEmpty {
            return chapters
        }
        return offlineRecords.map { $0.asSuwayomiChapter }
    }

    private var ascendingChapters: [SuwayomiChapter] {
        effectiveChaptersDescending.sorted {
            if $0.chapterNumber != $1.chapterNumber {
                return $0.chapterNumber < $1.chapterNumber
            }
            return $0.id < $1.id
        }
    }

    private var chapterRanges: [(label: String, slice: ArraySlice<SuwayomiChapter>)] {
        let sorted = sortDescending ? effectiveChaptersDescending : ascendingChapters
        guard sorted.count > 30 else { return [] }
        var ranges: [(String, ArraySlice<SuwayomiChapter>)] = []
        var idx = 0
        while idx < sorted.count {
            let end = min(idx + 30, sorted.count)
            let slice = sorted[idx..<end]
            let firstNum = slice.first?.formattedChapterNumber ?? ""
            let lastNum = slice.last?.formattedChapterNumber ?? ""
            ranges.append(("\(firstNum)–\(lastNum)", slice))
            idx += 30
        }
        return ranges
    }

    private var displayedChapters: [SuwayomiChapter] {
        let sorted = sortDescending ? effectiveChaptersDescending : ascendingChapters
        if !chapterRanges.isEmpty, chapterRanges.indices.contains(selectedRangeIndex) {
            return Array(chapterRanges[selectedRangeIndex].slice)
        }
        return sorted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerView
            statusView
            chaptersListView
        }
        .padding(16)
        .komaEditorialCard(cornerRadius: 18)
        .task(id: item.id) {
            if chapters.isEmpty && (store.canUseSuwayomi || !store.directRepos.enabledMangaModules.isEmpty || KomaPCBridgeService.shared.canAutoFallbackToPC) {
                await loadChapters(refreshOnline: false)
            }
        }
        .sheet(isPresented: $showMatchPicker) {
            matchPickerSheetView
        }
        .fullScreenCover(item: $readerContext) { ctx in
            MangaReaderView(context: ctx)
                .environmentObject(store)
        }
    }

    private var hasAnyMangaSource: Bool {
        if store.canUseSuwayomi { return true }
        if KomaPCBridgeService.shared.isConfiguredOrDiscovered { return true }
        return !store.directRepos.enabledMangaModules.isEmpty
    }

    private var isUnconfiguredAndEmpty: Bool {
        if store.suwayomiConfig.isConfigured { return false }
        if !store.directRepos.enabledMangaModules.isEmpty { return false }
        if KomaPCBridgeService.shared.isConfiguredOrDiscovered { return false }
        return offlineRecords.isEmpty
    }

    private var headerSubtitle: (text: String, isOffline: Bool)? {
        if let bridgeName = activePCBridgeSourceName, activePCBridgeSourceId != nil {
            return ("PC · \(bridgeName)", false)
        }
        if let directMod = activeDirectModule {
            return (directMod.name, false)
        }
        if let matchedManga {
            if let sourceName = matchedManga.sourceName, !sourceName.isEmpty {
                return ("\(matchedManga.title) · \(sourceName)", false)
            }
            return (matchedManga.title, false)
        }
        if !offlineRecords.isEmpty {
            return ("\(offlineRecords.count) chapter(s) downloaded offline", true)
        }
        return nil
    }

    private var sourceChipLabel: String {
        if let bridgeName = activePCBridgeSourceName, !bridgeName.isEmpty {
            return "PC · \(bridgeName)"
        }
        if let directName = activeDirectModule?.name, !directName.isEmpty {
            return directName
        }
        if let mappedName = store.sourceMappings.mangaMapping(for: item)?.sourceName, !mappedName.isEmpty {
            return mappedName
        }
        if let matchedName = matchedManga?.sourceName, !matchedName.isEmpty {
            return matchedName
        }
        return "Auto"
    }

    private var headerView: some View {
        HStack {
            headerTitleStack
            Spacer()
            if hasAnyMangaSource {
                sourceActionButtons
            }
        }
    }

    private var headerTitleStack: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Chapters")
                .font(.headline)
            if let subtitle = headerSubtitle {
                Text(subtitle.text)
                    .font(.caption)
                    .foregroundStyle(subtitle.isOffline ? Color.green : Color.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var sourceActionButtons: some View {
        let chipText: String = "Source: \(sourceChipLabel)"
        Button {
            showMatchPicker = true
        } label: {
            HStack(spacing: 4) {
                Text(chipText)
                    .lineLimit(1)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 9, weight: .bold))
            }
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.6))
        }
        .buttonStyle(.plain)

        Button {
            Task { await loadChapters(refreshOnline: true) }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.caption.weight(.bold))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.08), in: Circle())
        }
        .disabled(isLoading)
    }

    @ViewBuilder
    private var statusView: some View {
        if isLoading {
            VStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { _ in
                    KomaShimmerBlock(height: 46, cornerRadius: 12)
                }
            }
        } else if isUnconfiguredAndEmpty {
            Text("Add an add-on source, connect Suwayomi, or open Koma on your PC on home Wi-Fi.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let errorMessage, effectiveChaptersDescending.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                if store.suwayomiConfig.isConfigured {
                    Button("Search Suwayomi Manually") {
                        showMatchPicker = true
                    }
                    .font(.caption.weight(.bold))
                }
            }
        }
    }

    @ViewBuilder
    private var chaptersListView: some View {
        if !effectiveChaptersDescending.isEmpty {
            HStack {
                Text("\(effectiveChaptersDescending.count) Chapters")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        sortDescending.toggle()
                        selectedRangeIndex = 0
                    }
                } label: {
                    Label(sortDescending ? "Newest" : "Oldest", systemImage: "arrow.up.arrow.down")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !chapterRanges.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chapterRanges.indices, id: \.self) { idx in
                            chapterRangeChip(index: idx, label: chapterRanges[idx].label)
                        }
                    }
                }
            }

            LazyVStack(spacing: 8) {
                ForEach(displayedChapters) { ch in
                    chapterRow(ch)
                }
            }
        }
    }

    private func chapterRangeChip(index: Int, label: String) -> some View {
        let active: Bool = selectedRangeIndex == index
        let bgStyle: AnyShapeStyle = active
            ? AnyShapeStyle(store.selectedTheme.accentGradient)
            : AnyShapeStyle(Color.primary.opacity(0.07))
        let fgColor: Color = active ? .white : .primary
        return Button {
            selectedRangeIndex = index
        } label: {
            Text(label)
                .font(.caption2.weight(.bold).monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(bgStyle, in: Capsule())
                .foregroundStyle(fgColor)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var matchPickerSheetView: some View {
        let altTitles = ([item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
        SuwayomiMatchPickerSheet(
            initialQuery: item.title,
            alternativeTitles: altTitles,
            onSelect: { selected in
                handleSuwayomiSelection(selected)
            },
            onSelectPCBridge: { source, media in
                handlePCBridgeSelection(source: source, media: media)
            }
        )
        .environmentObject(store)
    }

    private func handleSuwayomiSelection(_ selected: SuwayomiManga) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        activePCBridgeSourceId = nil
        activePCBridgeSourceName = nil
        pcBridgeChapters = []
        activeDirectModule = nil
        activeDirectChapters = []
        store.saveSuwayomiMangaId(selected.id, for: item.id)
        store.sourceMappings.pinMangaSource(
            for: item,
            sourceId: selected.sourceId ?? "suwayomi",
            sourceName: selected.sourceName ?? "Suwayomi",
            suwayomiMangaId: selected.id,
            mangaTitle: selected.title
        )
        store.scheduleCloudSyncPush()
        matchedManga = selected
        Task { await loadChapters(refreshOnline: true) }
    }

    private func handlePCBridgeSelection(source: PCBridgeSource, media: PCBridgeMediaItem) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isLoading = true
        errorMessage = nil
        Task {
            defer { isLoading = false }
            do {
                let chs = try await KomaPCBridgeService.shared.fetchChapters(sourceId: source.id, url: media.url)
                    .sorted { $0.chapterNumber > $1.chapterNumber }
                activePCBridgeSourceId = source.id
                activePCBridgeSourceName = source.name
                pcBridgeChapters = chs
                activeDirectModule = nil
                activeDirectChapters = []
                chapters = chs.enumerated().map { idx, ch in
                    SuwayomiChapter(
                        id: -(idx + 1),
                        mangaId: 0,
                        name: ch.name,
                        chapterNumber: ch.chapterNumber,
                        isRead: false,
                        isDownloaded: false,
                        pageCount: 0,
                        scanlator: source.name,
                        uploadDate: nil,
                        lastPageRead: 0
                    )
                }
                if chs.isEmpty {
                    errorMessage = "No chapters found on \(source.name)."
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func chapterRow(_ ch: SuwayomiChapter) -> some View {
        let isOffline = store.offlineChapters.isDownloaded(suwayomiChapterId: ch.id)
        let dlProgress = store.offlineChapters.activeDownloads[ch.id]

        HStack(spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                openChapter(ch)
            } label: {
                HStack(spacing: 10) {
                    Text(ch.formattedChapterNumber)
                        .font(.caption.weight(.heavy).monospacedDigit())
                        .frame(minWidth: 38)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(
                            ch.isRead
                                ? Color.primary.opacity(0.06)
                                : store.selectedTheme.accentColor.opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .foregroundStyle(ch.isRead ? Color.secondary : store.selectedTheme.accentColor)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(ch.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ch.isRead ? .secondary : .primary)
                                .lineLimit(1)
                            if ch.isRead {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            }
                        }

                        HStack(spacing: 6) {
                            if let scan = ch.scanlator, !scan.isEmpty {
                                Text(scan)
                            }
                            if ch.pageCount > 0 {
                                Text("· \(ch.pageCount)p")
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let dlProgress {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: dlProgress.fraction)
                        .stroke(store.selectedTheme.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 24, height: 24)
            } else if isOffline {
                Image(systemName: "checkmark.icloud.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
                    .contextMenu {
                        if let rec = store.offlineChapters.record(for: ch.id) {
                            Button("Delete Offline Chapter", role: .destructive) {
                                store.offlineChapters.deleteChapter(recordId: rec.id)
                            }
                        }
                    }
            } else if store.suwayomiConfig.isConfigured {
                Button {
                    Task {
                        await store.downloadChapter(item: item, suwayomiMangaId: ch.mangaId, chapter: ch)
                    }
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.subheadline)
                        .foregroundStyle(store.selectedTheme.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contextMenu {
            Button {
                openChapter(ch)
            } label: {
                Label("Read Chapter", systemImage: "book.fill")
            }
            if !isOffline && store.suwayomiConfig.isConfigured {
                Button {
                    Task {
                        await store.downloadChapter(item: item, suwayomiMangaId: ch.mangaId, chapter: ch)
                    }
                } label: {
                    Label("Download Offline", systemImage: "arrow.down.circle")
                }
            }
            if isOffline, let rec = store.offlineChapters.record(for: ch.id) {
                Button("Delete Offline Chapter", role: .destructive) {
                    store.offlineChapters.deleteChapter(recordId: rec.id)
                }
            }
        }
    }

    private func openChapter(_ chapter: SuwayomiChapter) {
        let asc = ascendingChapters
        let idx = asc.firstIndex(where: { $0.id == chapter.id }) ?? 0
        if let bridgeSourceId = activePCBridgeSourceId, !pcBridgeChapters.isEmpty {
            let ascBridge = pcBridgeChapters.sorted { $0.chapterNumber < $1.chapterNumber }
            let mappedIdx = ascBridge.firstIndex(where: { $0.chapterNumber == chapter.chapterNumber }) ?? idx
            readerContext = ReaderLaunchContext(
                item: item,
                chapters: asc,
                initialIndex: mappedIdx,
                pcBridgeSourceId: bridgeSourceId,
                pcBridgeChapterURLs: ascBridge.map(\.url)
            )
            return
        }
        if let directMod = activeDirectModule, !activeDirectChapters.isEmpty {
            let ascDirect = activeDirectChapters.sorted { $0.number < $1.number }
            readerContext = ReaderLaunchContext(
                item: item,
                chapters: asc,
                initialIndex: idx,
                directModule: directMod,
                directChapters: ascDirect,
                directMangaId: activeDirectMangaId
            )
            return
        }
        let pinned = store.sourceMappings.mangaMapping(for: item)
        let startPage = (pinned?.lastChapterId == chapter.id) ? (pinned?.lastPageIndex ?? 0) : 0
        readerContext = ReaderLaunchContext(
            item: item,
            chapters: asc,
            initialIndex: idx,
            initialPageIndex: startPage
        )
    }

    private func loadChapters(refreshOnline: Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        if let pinned = pinnedRawSource, pinned.mediaCategory == .manga {
            if pinned.sourceType == .directAddon,
               let mod = store.directRepos.module(byId: pinned.sourceId),
               let fetched = try? await store.jsRuntime.getChapters(module: mod, mediaId: pinned.rawMediaId),
               !fetched.isEmpty {
                let descDirect = fetched.sorted { $0.number > $1.number }
                activeDirectModule = mod
                activeDirectChapters = descDirect
                activeDirectMangaId = pinned.rawMediaId
                activePCBridgeSourceId = nil
                activePCBridgeSourceName = nil
                pcBridgeChapters = []
                chapters = descDirect.map { $0.asSuwayomiChapter() }
                return
            } else if pinned.sourceType == .pcBridge,
                      let fetched = try? await KomaPCBridgeService.shared.fetchChapters(sourceId: pinned.sourceId, url: pinned.rawUrl),
                      !fetched.isEmpty {
                let descChs = fetched.sorted { $0.chapterNumber > $1.chapterNumber }
                activePCBridgeSourceId = pinned.sourceId
                activePCBridgeSourceName = pinned.sourceName
                pcBridgeChapters = descChs
                activeDirectModule = nil
                activeDirectChapters = []
                chapters = descChs.enumerated().map { idx, ch in
                    SuwayomiChapter(
                        id: -(idx + 1),
                        mangaId: 0,
                        name: ch.name,
                        chapterNumber: ch.chapterNumber,
                        isRead: false,
                        isDownloaded: false,
                        pageCount: 0,
                        scanlator: pinned.sourceName,
                        uploadDate: nil,
                        lastPageRead: 0
                    )
                }
                return
            } else if pinned.sourceType == .suwayomi,
                      let swId = pinned.suwayomiMangaId,
                      let fetched = try? await store.suwayomi.fetchChapters(config: store.suwayomiConfig, mangaId: swId, refreshOnline: true),
                      !fetched.isEmpty {
                chapters = fetched
                return
            }
        }

        if store.canUseSuwayomi {
            do {
                let mangaId: Int
                if let pinned = store.sourceMappings.mangaMapping(for: item) {
                    mangaId = pinned.suwayomiMangaId
                } else if let savedId = store.suwayomiMangaId(for: item.id) {
                    mangaId = savedId
                } else {
                    let altTitles = ([item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
                    let matches = try await store.searchSuwayomiManga(
                        query: item.title,
                        alternativeQueries: altTitles
                    )
                    guard let best = matches.first else {
                        throw SuwayomiError.notConfigured
                    }
                    matchedManga = best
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

                let fetched = try await store.suwayomi.fetchChapters(
                    config: store.suwayomiConfig,
                    mangaId: mangaId,
                    refreshOnline: refreshOnline
                )
                if !fetched.isEmpty {
                    activePCBridgeSourceId = nil
                    activePCBridgeSourceName = nil
                    pcBridgeChapters = []
                    activeDirectModule = nil
                    activeDirectChapters = []
                    chapters = fetched
                    return
                }
            } catch {
                // Fall through to Direct JS / Windows PC Bridge
            }
        }

        // Direct JS manga fallback
        if store.sourceMode.allowsDirectRepos && !store.directRepos.enabledMangaModules.isEmpty {
            let altTitles = ([item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
            let hits = await store.searchDirectModules(
                modules: store.directRepos.enabledMangaModules,
                query: item.title,
                alternativeQueries: altTitles
            )
            if let best = hits.first,
               let fetched = try? await store.jsRuntime.getChapters(module: best.module, mediaId: best.result.id),
               !fetched.isEmpty {
                let descDirect = fetched.sorted { $0.number > $1.number }
                activeDirectModule = best.module
                activeDirectChapters = descDirect
                activeDirectMangaId = best.result.id
                activePCBridgeSourceId = nil
                activePCBridgeSourceName = nil
                pcBridgeChapters = []
                chapters = descDirect.map { $0.asSuwayomiChapter() }
                return
            }
        }

        // Automatic Windows PC Bridge Wi-Fi fallback
        let pcBridge = KomaPCBridgeService.shared
        if pcBridge.canAutoFallbackToPC {
            let titles = ([item.title, item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap { $0 }
            if let matched = await pcBridge.autoMatchMangaOnPC(
                titles: titles,
                anilistId: item.anilistId,
                includeNsfw: store.showNSFWContent
            ) {
                let descChs = matched.chapters.sorted { $0.chapterNumber > $1.chapterNumber }
                activePCBridgeSourceId = matched.source.id
                activePCBridgeSourceName = matched.source.name
                pcBridgeChapters = descChs
                activeDirectModule = nil
                activeDirectChapters = []
                chapters = descChs.enumerated().map { idx, ch in
                    SuwayomiChapter(
                        id: -(idx + 1),
                        mangaId: 0,
                        name: ch.name,
                        chapterNumber: ch.chapterNumber,
                        isRead: false,
                        isDownloaded: false,
                        pageCount: 0,
                        scanlator: matched.source.name,
                        uploadDate: nil,
                        lastPageRead: 0
                    )
                }
                return
            }
        }

        if chapters.isEmpty {
            errorMessage = "No matching chapters found across your active sources."
        }
    }
}

private struct SuwayomiMatchPickerSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    @State private var groupedResults: [(sourceName: String, mangas: [SuwayomiManga])] = []
    @State private var pcBridgeResults: [(source: PCBridgeSource, items: [PCBridgeMediaItem])] = []
    @State private var completedSources = 0
    @State private var totalSources = 0
    @State private var currentSourceName = ""
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    let initialTitle: String
    let alternativeTitles: [String]
    let onSelect: (SuwayomiManga) -> Void
    let onSelectPCBridge: ((PCBridgeSource, PCBridgeMediaItem) -> Void)?

    init(
        initialQuery: String,
        alternativeTitles: [String] = [],
        onSelect: @escaping (SuwayomiManga) -> Void,
        onSelectPCBridge: ((PCBridgeSource, PCBridgeMediaItem) -> Void)? = nil
    ) {
        _query = State(initialValue: initialQuery)
        self.initialTitle = initialQuery
        self.alternativeTitles = alternativeTitles
        self.onSelect = onSelect
        self.onSelectPCBridge = onSelectPCBridge
    }

    private var uniqueTitleChips: [String] {
        var seen = Set<String>()
        var chips: [String] = []
        for raw in ([initialTitle] + alternativeTitles) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmed.lowercased()
            guard !trimmed.isEmpty, seen.insert(key).inserted else { continue }
            chips.append(trimmed)
        }
        return Array(chips.prefix(4))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Search all Suwayomi sources...", text: $query)
                            .submitLabel(.search)
                            .onSubmit { startStreamingSearch(useAlternatives: false) }
                        Button("Search") {
                            startStreamingSearch(useAlternatives: false)
                        }
                        .fontWeight(.semibold)
                    }

                    if uniqueTitleChips.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(uniqueTitleChips, id: \.self) { chip in
                                    Button(chip) {
                                        query = chip
                                        startStreamingSearch(useAlternatives: false)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isSearching {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .scaleEffect(0.85)
                                Text(totalSources > 0 ? "Searching \(completedSources) / \(totalSources) sources…" : "Starting multi-source search…")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if !currentSourceName.isEmpty {
                                    Text(currentSourceName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            if totalSources > 0 {
                                ProgressView(value: Double(completedSources), total: Double(totalSources))
                                    .tint(store.selectedTheme.accentColor)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } else if groupedResults.isEmpty && pcBridgeResults.isEmpty && !isSearching {
                    Section {
                        Text("No matches found across active sources.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    if !pcBridgeResults.isEmpty, let onSelectPCBridge {
                        ForEach(pcBridgeResults, id: \.source.id) { group in
                            Section("PC · \(group.source.name) (\(group.items.count))") {
                                ForEach(group.items) { media in
                                    Button {
                                        searchTask?.cancel()
                                        onSelectPCBridge(group.source, media)
                                        dismiss()
                                    } label: {
                                        HStack(spacing: 12) {
                                            PosterImage(
                                                urlString: media.thumbnailUrl.flatMap { KomaPCBridgeService.shared.proxiedURL(pathOrURL: $0)?.absoluteString },
                                                cornerRadius: 8
                                            )
                                            .frame(width: 40, height: 56)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(media.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(2)
                                                Text("Windows PC · \(group.source.lang.uppercased())")
                                                    .font(.caption)
                                                    .foregroundStyle(store.selectedTheme.accentColor)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    ForEach(groupedResults, id: \.sourceName) { group in
                        Section("\(group.sourceName) (\(group.mangas.count))") {
                            ForEach(group.mangas) { manga in
                                Button {
                                    searchTask?.cancel()
                                    onSelect(manga)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        PosterImage(urlString: manga.thumbnailUrl, cornerRadius: 8)
                                            .frame(width: 40, height: 56)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(manga.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            HStack(spacing: 6) {
                                                if let count = manga.chaptersCount {
                                                    Text("\(count) ch")
                                                }
                                                if manga.inLibrary {
                                                    Text("· In Library")
                                                        .foregroundStyle(.green)
                                                }
                                            }
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Switch Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") {
                        searchTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear {
                startStreamingSearch(useAlternatives: true)
            }
            .onDisappear {
                searchTask?.cancel()
            }
        }
    }

    private func startStreamingSearch(useAlternatives: Bool) {
        searchTask?.cancel()
        groupedResults = []
        pcBridgeResults = []
        completedSources = 0
        totalSources = 0
        currentSourceName = ""
        errorMessage = nil
        isSearching = true

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isSearching = false
            return
        }
        let alts = useAlternatives ? alternativeTitles : []
        let includeNsfw = store.showNSFWContent
        let canQueryPC = onSelectPCBridge != nil && KomaPCBridgeService.shared.isConfiguredOrDiscovered
        let canQuerySuwayomi = store.canUseSuwayomi

        searchTask = Task {
            await withTaskGroup(of: Void.self) { group in
                if canQueryPC {
                    group.addTask { @MainActor in
                        let pcBridge = KomaPCBridgeService.shared
                        let allSources: [PCBridgeSource]
                        if let fetched = try? await pcBridge.fetchSources() {
                            allSources = fetched
                        } else {
                            allSources = pcBridge.cachedSources
                        }
                        let mangaSources = allSources.filter {
                            $0.kind.lowercased() == "manga"
                                && (includeNsfw || !KomaPCBridgeService.isLikelyAdultSource(name: $0.name, id: $0.id, isNsfwFlag: $0.isNsfw))
                        }
                        for src in mangaSources.prefix(6) {
                            if Task.isCancelled { break }
                            let hits = (try? await pcBridge.search(sourceId: src.id, query: trimmed)) ?? []
                            guard !hits.isEmpty, !Task.isCancelled else { continue }
                            pcBridgeResults.append((src, hits))
                        }
                    }
                }

                if canQuerySuwayomi {
                    group.addTask { @MainActor in
                        let stream = store.searchSuwayomiSourcesStreaming(
                            query: trimmed,
                            alternativeQueries: alts
                        )
                        for await event in stream {
                            if Task.isCancelled { break }
                            switch event {
                            case .progress(let completed, let total, let srcName):
                                completedSources = completed
                                totalSources = total
                                currentSourceName = srcName
                            case .sourceMatches(_, let srcName, let mangas):
                                if let idx = groupedResults.firstIndex(where: { $0.sourceName == srcName }) {
                                    var existing = groupedResults[idx].mangas
                                    let existingIds = Set(existing.map(\.id))
                                    for m in mangas where !existingIds.contains(m.id) {
                                        existing.append(m)
                                    }
                                    groupedResults[idx] = (srcName, existing)
                                } else {
                                    groupedResults.append((srcName, mangas))
                                }
                            }
                        }
                    }
                }
            }
            if !Task.isCancelled {
                isSearching = false
            }
        }
    }
}

// MARK: - Suwayomi Preferred Languages Picker
private struct SuwayomiLanguagesPickerView: View {
    @EnvironmentObject var store: KomaStore

    private let languages: [(code: String, name: String)] = [
        ("en", "English"),
        ("all", "All / Multi-site"),
        ("multi", "Multi-language"),
        ("ar", "Arabic"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
        ("zh", "Chinese"),
        ("es", "Spanish"),
        ("fr", "French"),
        ("pt", "Portuguese"),
        ("de", "German"),
        ("id", "Indonesian"),
        ("ru", "Russian")
    ]

    var body: some View {
        List {
            Section {
                ForEach(languages, id: \.code) { lang in
                    let active = store.suwayomiPreferredLanguages.contains(lang.code)
                    Button {
                        store.toggleSuwayomiLanguage(lang.code)
                    } label: {
                        HStack {
                            Text("\(lang.name) (\(lang.code))")
                                .foregroundStyle(.primary)
                            Spacer()
                            if active {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(store.selectedTheme.accentColor)
                                    .fontWeight(.bold)
                            }
                        }
                    }
                }
            } footer: {
                Text("Live manga search queries only installed Suwayomi sources matching these languages so searches stay fast.")
            }
        }
        .navigationTitle("Search Languages")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Suwayomi Repos & Extensions Manager
private struct SuwayomiReposAndExtensionsSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var repos: [String] = []
    @State private var extensions: [SuwayomiExtension] = []
    @State private var newRepoURL = ""
    @State private var searchQuery = ""
    @State private var selectedLang = "all_langs"
    @State private var installedOnly = false
    @State private var showNSFW = false

    @State private var isLoading = false
    @State private var isAddingRepo = false
    @State private var isRefreshingExtensions = false
    @State private var updatingPkgNames: Set<String> = []
    @State private var errorMessage: String?

    private var availableLanguages: [String] {
        let langs = Set(extensions.map { $0.lang.lowercased() }.filter { !$0.isEmpty })
        return langs.sorted()
    }

    private var filteredExtensions: [SuwayomiExtension] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return extensions.filter { ext in
            if (!store.showNSFWContent || !showNSFW) && ext.isNsfw { return false }
            if installedOnly && !ext.isInstalled { return false }
            if selectedLang != "all_langs" && ext.lang.lowercased() != selectedLang { return false }
            if !q.isEmpty {
                return ext.name.localizedCaseInsensitiveContains(q)
                    || ext.pkgName.localizedCaseInsensitiveContains(q)
            }
            return true
        }
        .sorted { a, b in
            if a.hasUpdate != b.hasUpdate { return a.hasUpdate && !b.hasUpdate }
            if a.isInstalled != b.isInstalled { return a.isInstalled && !b.isInstalled }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Repos Section
                Section {
                    HStack(spacing: 8) {
                        TextField("https://.../index.min.json", text: $newRepoURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            Task { await addRepo() }
                        } label: {
                            if isAddingRepo {
                                ProgressView()
                            } else {
                                Text("Add")
                                    .fontWeight(.semibold)
                            }
                        }
                        .disabled(newRepoURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAddingRepo)
                    }

                    ForEach(repos, id: \.self) { repo in
                        Text(repo)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .onDelete { offsets in
                        let targets = offsets.map { repos[$0] }
                        Task {
                            for url in targets {
                                await removeRepo(url)
                            }
                        }
                    }
                } header: {
                    Text("Extension Repos (\(repos.count))")
                } footer: {
                    Text("Swipe left on a repo to remove it. Adding a repo automatically refreshes your extension catalog.")
                }

                // Controls & Filters
                Section("Extensions") {
                    Button {
                        Task { await refreshExtensions(remote: true) }
                    } label: {
                        HStack {
                            Label("Refresh Extensions from Repos", systemImage: "arrow.clockwise")
                            Spacer()
                            if isRefreshingExtensions {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isRefreshingExtensions)

                    TextField("Filter extensions...", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Picker("Language", selection: $selectedLang) {
                        Text("All Languages").tag("all_langs")
                        ForEach(availableLanguages, id: \.self) { lang in
                            Text(lang.uppercased()).tag(lang)
                        }
                    }

                    Toggle("Installed Only", isOn: $installedOnly)
                    if store.showNSFWContent {
                        Toggle("Show 18+ / NSFW", isOn: $showNSFW)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                if isLoading && extensions.isEmpty {
                    Section {
                        HStack {
                            ProgressView()
                            Text("Loading Suwayomi extensions...")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Section("Catalog (\(filteredExtensions.count))") {
                        ForEach(Array(filteredExtensions.prefix(150))) { ext in
                            extensionRow(ext)
                        }
                    }
                }
            }
            .navigationTitle("Repos & Extensions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                await loadInitial()
            }
        }
    }

    private func extensionRow(_ ext: SuwayomiExtension) -> some View {
        HStack(spacing: 12) {
            PosterImage(urlString: ext.iconUrl, cornerRadius: 8)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(ext.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if ext.isNsfw {
                        Text("18+")
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.18), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }

                Text("\(ext.lang.uppercased()) · v\(ext.versionName)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if updatingPkgNames.contains(ext.pkgName) {
                ProgressView()
                    .scaleEffect(0.8)
            } else if ext.hasUpdate {
                Button("Update") {
                    Task { await performExtensionAction(ext, install: false, update: true, uninstall: false) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if ext.isInstalled {
                Button("Uninstall", role: .destructive) {
                    Task { await performExtensionAction(ext, install: false, update: false, uninstall: true) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("Install") {
                    Task { await performExtensionAction(ext, install: true, update: false, uninstall: false) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private func loadInitial() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let rTask = store.suwayomi.fetchExtensionRepos(config: store.suwayomiConfig)
            async let eTask = store.suwayomi.fetchExtensions(config: store.suwayomiConfig, refreshRemote: false)
            let (loadedRepos, loadedExts) = try await (rTask, eTask)
            repos = loadedRepos
            extensions = loadedExts
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addRepo() async {
        let candidate = newRepoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        isAddingRepo = true
        errorMessage = nil
        defer { isAddingRepo = false }
        do {
            repos = try await store.suwayomi.addExtensionRepo(config: store.suwayomiConfig, repoURL: candidate)
            newRepoURL = ""
            store.showToast("Repo added. Refreshing extensions...")
            await refreshExtensions(remote: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeRepo(_ url: String) async {
        errorMessage = nil
        do {
            repos = try await store.suwayomi.removeExtensionRepo(config: store.suwayomiConfig, repoURL: url)
            store.showToast("Repo removed")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshExtensions(remote: Bool) async {
        isRefreshingExtensions = true
        errorMessage = nil
        defer { isRefreshingExtensions = false }
        do {
            extensions = try await store.suwayomi.fetchExtensions(config: store.suwayomiConfig, refreshRemote: remote)
            if remote {
                store.showToast("Extensions refreshed (\(extensions.count))")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performExtensionAction(
        _ ext: SuwayomiExtension,
        install: Bool,
        update: Bool,
        uninstall: Bool
    ) async {
        updatingPkgNames.insert(ext.pkgName)
        errorMessage = nil
        defer { updatingPkgNames.remove(ext.pkgName) }
        do {
            if let updated = try await store.suwayomi.updateExtension(
                config: store.suwayomiConfig,
                pkgName: ext.pkgName,
                install: install,
                update: update,
                uninstall: uninstall
            ),
            let idx = extensions.firstIndex(where: { $0.pkgName == ext.pkgName }) {
                extensions[idx] = updated
            } else {
                extensions = try await store.suwayomi.fetchExtensions(config: store.suwayomiConfig, refreshRemote: false)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Direct JS Source Test Sheet
struct DirectSourceTestSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let module: DirectSourceModule

    @State private var query = "Solo Leveling"
    @State private var isRunning = false
    @State private var results: [DirectMediaResult] = []
    @State private var errorMessage: String?

    @State private var selectedHit: DirectMediaResult?
    @State private var isTestingDetail = false
    @State private var detailSteps: [String] = []
    @State private var detailError: String?
    @State private var detailLogs: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Module") {
                    LabeledContent("Name", value: module.name)
                    LabeledContent("Type", value: module.mediaType.rawValue.uppercased())
                    LabeledContent("Version", value: module.version)
                    if module.mediaType == .anime {
                        LabeledContent("Audio", value: module.audioModes.isEmpty ? "sub" : module.audioModes.joined(separator: ", "))
                    }
                }

                Section("Test Search") {
                    HStack {
                        TextField("Search query...", text: $query)
                            .submitLabel(.search)
                            .onSubmit { Task { await runTest() } }
                        Button("Run") {
                            Task { await runTest() }
                        }
                        .fontWeight(.semibold)
                        .disabled(isRunning || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let selectedHit {
                    Section("End-to-End Test: \(selectedHit.title)") {
                        if isTestingDetail {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(module.mediaType == .anime ? "Testing getEpisodes() & getStream()..." : "Testing getChapters() & getPages()...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ForEach(detailSteps, id: \.self) { step in
                            Text(step)
                                .font(.caption.monospaced())
                                .foregroundStyle(.green)
                                .textSelection(.enabled)
                        }
                        if let detailError {
                            Text(detailError)
                                .font(.caption.monospaced())
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                        }
                        if !detailLogs.isEmpty {
                            DisclosureGroup("JS Console Logs (\(detailLogs.count))") {
                                ForEach(detailLogs.indices, id: \.self) { idx in
                                    Text(detailLogs[idx])
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }

                if isRunning {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Running JS search...")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let errorMessage {
                    Section("Error") {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                } else {
                    Section {
                        if results.isEmpty {
                            Text("No results returned for \"\(query)\".")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(results.prefix(20)) { hit in
                                Button {
                                    Task { await testSelectedHit(hit) }
                                } label: {
                                    HStack(spacing: 12) {
                                        PosterImage(urlString: hit.coverUrl, cornerRadius: 8)
                                            .frame(width: 40, height: 56)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(hit.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                            Text(hit.id)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "play.circle")
                                            .font(.subheadline)
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text("Sample Results (\(results.count))")
                    } footer: {
                        if !results.isEmpty {
                            Text("Tap any result to test \(module.mediaType == .anime ? "getEpisodes() & getStream()" : "getChapters() & getPages()") on-device.")
                        }
                    }
                }
            }
            .navigationTitle("Test Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                await runTest()
            }
        }
    }

    private func runTest() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isRunning = true
        errorMessage = nil
        selectedHit = nil
        detailSteps = []
        detailError = nil
        detailLogs = []
        defer { isRunning = false }
        let res = await store.jsRuntime.testSearch(module: module, query: trimmed)
        results = res.results
        errorMessage = res.error
        if let err = res.error, !res.logs.isEmpty {
            errorMessage = err + "\n\n" + res.logs.joined(separator: "\n")
        }
    }

    private func testSelectedHit(_ hit: DirectMediaResult) async {
        selectedHit = hit
        isTestingDetail = true
        detailSteps = []
        detailError = nil
        detailLogs = []
        defer { isTestingDetail = false }

        if module.mediaType == .anime {
            do {
                let eps = try await store.jsRuntime.getEpisodes(module: module, mediaId: hit.id)
                detailSteps.append("getEpisodes(): \(eps.count) episode(s) found")
                guard let firstEp = eps.first else {
                    detailError = "getEpisodes() returned 0 episodes."
                    return
                }
                let audioMode = module.supportsSub ? "sub" : "dub"
                let streams = try await store.jsRuntime.getStreams(module: module, episodeId: firstEp.id, audioMode: audioMode)
                if let firstStream = streams.first {
                    detailSteps.append("getStream(Ep \(firstEp.number), \(audioMode)): \(streams.count) stream(s) · \(firstStream.quality)")
                    detailSteps.append(firstStream.url)
                } else {
                    detailError = "getStream(Ep \(firstEp.number)) returned 0 streams."
                }
            } catch let jsErr as JSExtensionError {
                detailError = jsErr.localizedDescription
                detailLogs = jsErr.logs
            } catch {
                detailError = error.localizedDescription
            }
        } else {
            do {
                let chapters = try await store.jsRuntime.getChapters(module: module, mediaId: hit.id)
                detailSteps.append("getChapters(): \(chapters.count) chapter(s) found")
                guard let firstCh = chapters.first else {
                    detailError = "getChapters() returned 0 chapters."
                    return
                }
                let pages = try await store.jsRuntime.getPages(module: module, chapterId: firstCh.id)
                detailSteps.append("getPages(Ch \(firstCh.formattedChapterNumber)): \(pages.count) page(s) found")
            } catch let jsErr as JSExtensionError {
                detailError = jsErr.localizedDescription
                detailLogs = jsErr.logs
            } catch {
                detailError = error.localizedDescription
            }
        }
    }
}

// MARK: - Episode Downloads Manager Sheet (Settings & Offline Management)
struct EpisodeDownloadsManagerSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss
    @State private var playerContext: AnimePlayerLaunchContext? = nil

    var body: some View {
        NavigationStack {
            List {
                let activeJobs = Array(store.episodeCache.activeDownloads.values).sorted { $0.episodeNumber < $1.episodeNumber }
                if !activeJobs.isEmpty {
                    Section("Active Downloads (\(activeJobs.count))") {
                        ForEach(activeJobs) { job in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(job.animeTitle) · Ep \(job.episodeNumber)")
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    ProgressView(value: job.fraction)
                                        .tint(store.selectedTheme.accentColor)
                                    Text("\(job.isPinned ? "Pinned" : "Pre-Cache") · \(job.isDub ? "DUB" : "SUB") · \(job.statusLabel)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                Button {
                                    store.episodeCache.togglePauseDownload(id: job.id)
                                } label: {
                                    Image(systemName: job.isPaused ? "play.circle.fill" : "pause.circle.fill")
                                        .font(.title3)
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    store.episodeCache.cancelDownload(id: job.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                let groups = store.episodeCache.groupedPinnedDownloads(showNSFW: store.showNSFWContent)
                if groups.isEmpty {
                    Section("Pinned Episode Downloads") {
                        Text("No manually downloaded anime episodes yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(groups, id: \.anilistId) { group in
                        Section(group.animeTitle) {
                            ForEach(group.episodes) { rec in
                                HStack {
                                    Button {
                                        let anime = store.library.first(where: { $0.anilistId == group.anilistId })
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
                                                bannerURL: rec.bannerURL,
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
                                        let epList = group.episodes.map {
                                            SeanimeEpisode(number: $0.episodeNumber, title: $0.episodeTitle, image: nil, description: nil)
                                        }
                                        playerContext = AnimePlayerLaunchContext(
                                            item: anime,
                                            episodes: epList,
                                            initialEpisodeNumber: rec.episodeNumber,
                                            initialProvider: rec.providerId,
                                            initialDub: rec.isDub,
                                            providers: store.seanimeProviders
                                        )
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "play.circle.fill")
                                                .foregroundStyle(store.selectedTheme.accentColor)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("Episode \(rec.episodeNumber)" + (rec.episodeTitle.map { " · \($0)" } ?? ""))
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Text("\(rec.isDub ? "DUB" : "SUB") · \(rec.formattedSize)")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)

                                    Spacer()
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        store.episodeCache.deleteCachedEpisode(id: rec.id)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }

                if store.episodeCache.manualDownloadsBytes > 0 {
                    Section {
                        Button("Delete All Downloaded Episodes (\(store.episodeCache.formattedManualDownloadsSize))", role: .destructive) {
                            store.episodeCache.clearAllManualDownloads()
                            store.showToast("Deleted all downloaded episodes")
                        }
                    }
                }
            }
            .navigationTitle("Episode Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .fullScreenCover(item: $playerContext) { ctx in
                AnimePlayerView(context: ctx)
                    .environmentObject(store)
            }
        }
    }
}
