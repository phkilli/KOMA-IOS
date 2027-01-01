import SwiftUI

// MARK: - Koma PC Aniyomi Bridge Browser Sheet

struct PCBridgeBrowserSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var bridge = KomaPCBridgeService.shared
    @State private var sources: [PCBridgeSource] = []
    @State private var selectedKind = "anime"
    @State private var selectedSourceId = ""
    @State private var query = ""
    @State private var results: [PCBridgeMediaItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String? = nil

    @State private var selectedMedia: PCBridgeMediaItem? = nil
    @State private var episodes: [PCBridgeEpisode] = []
    @State private var chapters: [PCBridgeChapter] = []
    @State private var isLoadingItems = false

    @State private var playerContext: AnimePlayerLaunchContext? = nil
    @State private var readerContext: ReaderLaunchContext? = nil

    private var filteredSources: [PCBridgeSource] {
        sources.filter {
            $0.kind.lowercased() == selectedKind
                && (store.showNSFWContent || !KomaPCBridgeService.isLikelyAdultSource(name: $0.name, id: $0.id, isNsfwFlag: $0.isNsfw))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if !bridge.isConfiguredOrDiscovered {
                    Section {
                        KomaStateCard(
                            icon: "desktopcomputer.trianglebadge.exclamationmark",
                            title: "No Koma PC Bridge Found",
                            subtitle: "Enable PC Aniyomi Bridge in Koma Desktop on Windows, or enter its IP:Port in Settings → Sources & Health.",
                            accentColor: store.selectedTheme.accentColor
                        )
                    }
                } else {
                    Section {
                        Picker("Kind", selection: $selectedKind) {
                            Text("Anime").tag("anime")
                            Text("Manga").tag("manga")
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: selectedKind) { _, _ in
                            selectedSourceId = filteredSources.first?.id ?? ""
                            results = []
                        }

                        if !filteredSources.isEmpty {
                            Picker("PC Extension", selection: $selectedSourceId) {
                                ForEach(filteredSources) { src in
                                    Text("\(src.name) (\(src.lang.uppercased()))").tag(src.id)
                                }
                            }
                        }

                        HStack {
                            TextField("Search PC extensions...", text: $query)
                                .submitLabel(.search)
                                .onSubmit { Task { await runSearch() } }
                            Button {
                                Task { await runSearch() }
                            } label: {
                                Image(systemName: "magnifyingglass.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(store.selectedTheme.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage).font(.caption).foregroundStyle(.orange)
                        }
                    }

                    if isLoading {
                        Section {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Querying Koma PC Bridge...").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else if !results.isEmpty {
                        Section("Results (\(results.count))") {
                            ForEach(results) { item in
                                Button {
                                    openMedia(item)
                                } label: {
                                    HStack(spacing: 12) {
                                        PosterImage(
                                            urlString: item.thumbnailUrl.flatMap { bridge.proxiedURL(pathOrURL: $0)?.absoluteString },
                                            cornerRadius: 8
                                        )
                                        .frame(width: 44, height: 62)
                                        .clipped()
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.title)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                            Text(selectedKind.uppercased())
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(store.selectedTheme.accentColor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("PC Aniyomi Bridge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadSources()
            }
            .sheet(item: $selectedMedia) { media in
                mediaDetailSheet(media)
            }
            .fullScreenCover(item: $playerContext) { ctx in
                AnimePlayerView(context: ctx).environmentObject(store)
            }
            .fullScreenCover(item: $readerContext) { ctx in
                MangaReaderView(context: ctx).environmentObject(store)
            }
        }
    }

    private func loadSources() async {
        guard bridge.isConfiguredOrDiscovered else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            sources = try await bridge.fetchSources()
            if selectedSourceId.isEmpty {
                selectedSourceId = filteredSources.first?.id ?? ""
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !selectedSourceId.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            results = try await bridge.search(sourceId: selectedSourceId, query: q)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openMedia(_ media: PCBridgeMediaItem) {
        selectedMedia = media
        episodes = []
        chapters = []
        isLoadingItems = true
        Task {
            defer { isLoadingItems = false }
            do {
                if selectedKind == "anime" {
                    episodes = try await bridge.fetchEpisodes(sourceId: media.sourceId, url: media.url)
                        .sorted { $0.episodeNumber < $1.episodeNumber }
                } else {
                    chapters = try await bridge.fetchChapters(sourceId: media.sourceId, url: media.url)
                        .sorted { $0.chapterNumber < $1.chapterNumber }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func mediaDetailSheet(_ media: PCBridgeMediaItem) -> some View {
        NavigationStack {
            List {
                if isLoadingItems {
                    ProgressView("Loading from PC...")
                } else if selectedKind == "anime" {
                    ForEach(episodes) { ep in
                        Button {
                            launchAnimeEpisode(media: media, episode: ep)
                        } label: {
                            HStack {
                                Text(ep.name.isEmpty ? "Episode \(Int(ep.episodeNumber))" : ep.name)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .foregroundStyle(store.selectedTheme.accentColor)
                            }
                        }
                    }
                } else {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { idx, ch in
                        Button {
                            launchMangaChapter(media: media, index: idx)
                        } label: {
                            HStack {
                                Text(ch.name.isEmpty ? "Chapter \(ch.chapterNumber)" : ch.name)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "book.circle.fill")
                                    .foregroundStyle(store.selectedTheme.accentColor)
                            }
                        }
                    }
                }
            }
            .navigationTitle(media.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { selectedMedia = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func launchAnimeEpisode(media: PCBridgeMediaItem, episode: PCBridgeEpisode) {
        Task {
            do {
                let videos = try await bridge.fetchVideos(sourceId: media.sourceId, url: episode.url)
                guard let first = videos.first,
                      let proxied = bridge.proxiedURL(pathOrURL: first.url)?.absoluteString else {
                    errorMessage = "No playable video stream returned by PC extension."
                    return
                }
                let item = MediaItem(
                    id: "pcbridge-\(media.id)",
                    source: .anilist,
                    category: .anime,
                    anilistId: nil,
                    traktId: nil,
                    tmdbId: nil,
                    title: media.title,
                    subtitle: "PC Bridge",
                    synopsis: "",
                    coverURL: media.thumbnailUrl.flatMap { bridge.proxiedURL(pathOrURL: $0)?.absoluteString },
                    bannerURL: nil,
                    accentHex: nil,
                    status: .current,
                    progress: max(0, Int(episode.episodeNumber) - 1),
                    totalCount: episodes.count,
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
                let mappedEps = episodes.map {
                    SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
                }
                selectedMedia = nil
                playerContext = AnimePlayerLaunchContext(
                    item: item,
                    episodes: mappedEps,
                    initialEpisodeNumber: max(1, Int(episode.episodeNumber.rounded())),
                    initialProvider: media.sourceId,
                    initialDub: false,
                    providers: [],
                    handoffStreamURL: proxied,
                    pcBridgeSourceId: media.sourceId,
                    pcBridgeEpisodes: episodes
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func launchMangaChapter(media: PCBridgeMediaItem, index: Int) {
        let item = MediaItem(
            id: "pcbridge-\(media.id)",
            source: .anilist,
            category: .manga,
            anilistId: nil,
            traktId: nil,
            tmdbId: nil,
            title: media.title,
            subtitle: "PC Bridge",
            synopsis: "",
            coverURL: media.thumbnailUrl.flatMap { bridge.proxiedURL(pathOrURL: $0)?.absoluteString },
            bannerURL: nil,
            accentHex: nil,
            status: .current,
            progress: index,
            totalCount: chapters.count,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: 0,
            averageScore: nil,
            year: nil,
            format: "MANGA",
            countryOfOrigin: "JP",
            genres: [],
            updatedAt: Date(),
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: []
        )
        let mappedChs = chapters.enumerated().map { idx, ch in
            SuwayomiChapter(
                id: idx + 1,
                mangaId: 0,
                name: ch.name,
                chapterNumber: ch.chapterNumber,
                isRead: false,
                isDownloaded: false,
                pageCount: 0,
                scanlator: nil,
                uploadDate: nil,
                lastPageRead: 0
            )
        }
        selectedMedia = nil
        readerContext = ReaderLaunchContext(
            item: item,
            chapters: mappedChs,
            initialIndex: index,
            pcBridgeSourceId: media.sourceId,
            pcBridgeChapterURLs: chapters.map(\.url)
        )
    }
}
