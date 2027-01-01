import SwiftUI
import Observation

// MARK: - Direct / Raw Source Search Models

enum RawSourceBackendKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case komaJS = "Direct Add-On"
    case seanime = "Seanime"
    case suwayomi = "Suwayomi"
    case pcBridge = "Windows PC"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .komaJS: return "puzzlepiece.extension.fill"
        case .seanime: return "play.rectangle.on.rectangle.fill"
        case .suwayomi: return "books.vertical.fill"
        case .pcBridge: return "desktopcomputer"
        }
    }
}

enum RawSourceMediaKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all = "All"
    case anime = "Anime"
    case manga = "Manga"

    var id: String { rawValue }
}

struct RawSearchSourceDescriptor: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let backend: RawSourceBackendKind
    let mediaKind: RawSourceMediaKind
    let lang: String
    let isNsfw: Bool
    let nativeId: String
}

enum RawResultPayload: Hashable, Sendable {
    case komaJS(module: DirectSourceModule, result: DirectMediaResult)
    case seanime(provider: SeanimeProvider, anilistItem: MediaItem, episodes: [SeanimeEpisode])
    case suwayomi(manga: SuwayomiManga, sourceId: String, sourceName: String)
    case pcBridge(source: PCBridgeSource, media: PCBridgeMediaItem)
}

struct RawSourceResultItem: Identifiable, Hashable, Sendable {
    let id: String
    let sourceDescriptorId: String
    let sourceName: String
    let backend: RawSourceBackendKind
    let mediaKind: RawSourceMediaKind
    let title: String
    let coverURL: String?
    let subtitle: String?
    let isNsfw: Bool
    let payload: RawResultPayload

    var asTemporaryMediaItem: MediaItem {
        let cat: MediaCategory = mediaKind == .anime ? .anime : .manga
        switch payload {
        case .seanime(_, let anilistItem, _):
            return anilistItem
        default:
            return MediaItem(
                id: "raw-\(id)",
                source: .anilist,
                category: cat,
                anilistId: nil,
                traktId: nil,
                tmdbId: nil,
                title: title,
                subtitle: subtitle ?? sourceName,
                synopsis: "From \(sourceName)",
                coverURL: coverURL,
                bannerURL: nil,
                accentHex: nil,
                status: nil,
                progress: 0,
                totalCount: nil,
                currentSeason: nil,
                currentEpisodeInSeason: nil,
                score: 0,
                averageScore: nil,
                year: nil,
                format: cat == .anime ? "TV" : "MANGA",
                countryOfOrigin: nil,
                genres: [],
                updatedAt: Date(),
                nextAiringEpisode: nil,
                nextAiringAt: nil,
                relations: []
            )
        }
    }
}

struct RawSourceSectionState: Identifiable, Hashable, Sendable {
    var id: String { descriptor.id }
    let descriptor: RawSearchSourceDescriptor
    var isLoading: Bool = false
    var latencyMs: Int? = nil
    var errorMessage: String? = nil
    var items: [RawSourceResultItem] = []
    var isExpanded: Bool = true
}

// MARK: - Concurrent Per-Source Search Controller

@MainActor
@Observable
final class RawSourceSearchController {
    private static let selectionDefaultsKey = "koma_raw_search_selected_source_ids_v1"

    var availableSources: [RawSearchSourceDescriptor] = []
    var selectedSourceIds: Set<String> = []
    var sections: [RawSourceSectionState] = []
    var isLoadingSources = false
    var isSearching = false
    var lastQuery = ""

    private var activeSearchTask: Task<Void, Never>?

    init() {
        if let saved = UserDefaults.standard.array(forKey: Self.selectionDefaultsKey) as? [String] {
            selectedSourceIds = Set(saved)
        }
    }

    var selectedDescriptors: [RawSearchSourceDescriptor] {
        availableSources.filter { selectedSourceIds.contains($0.id) }
    }

    func toggleSource(_ id: String) {
        if selectedSourceIds.contains(id) {
            selectedSourceIds.remove(id)
        } else {
            selectedSourceIds.insert(id)
        }
        persistSelection()
    }

    func selectAll(matching ids: [String]) {
        selectedSourceIds.formUnion(ids)
        persistSelection()
    }

    func clearSelection() {
        selectedSourceIds.removeAll()
        persistSelection()
    }

    func toggleSectionExpanded(id: String) {
        if let idx = sections.firstIndex(where: { $0.id == id }) {
            sections[idx].isExpanded.toggle()
        }
    }

    private func persistSelection() {
        UserDefaults.standard.set(Array(selectedSourceIds).sorted(), forKey: Self.selectionDefaultsKey)
    }

    func refreshAvailableSources(store: KomaStore) async {
        isLoadingSources = true
        defer { isLoadingSources = false }

        var list: [RawSearchSourceDescriptor] = []
        let allowNsfw = store.showNSFWContent

        // 1. Direct JS add-on modules
        for mod in store.directRepos.allModules {
            let adult = KomaPCBridgeService.isLikelyAdultSource(name: mod.name, id: mod.id, isNsfwFlag: mod.isNsfw)
            if !allowNsfw && adult { continue }
            let kind: RawSourceMediaKind = mod.mediaType == .anime ? .anime : .manga
            list.append(
                RawSearchSourceDescriptor(
                    id: "komajs:\(mod.id)",
                    displayName: mod.name,
                    backend: .komaJS,
                    mediaKind: kind,
                    lang: mod.lang.isEmpty ? "en" : mod.lang,
                    isNsfw: adult,
                    nativeId: mod.id
                )
            )
        }

        // 2-4. Fetch Seanime, Suwayomi, and Windows PC Bridge sources concurrently
        let canUseSeanime = store.canUseSeanime
        let canUseSuwayomi = store.canUseSuwayomi
        let seanimeConfig = store.seanimeConfig
        let suwayomiConfig = store.suwayomiConfig
        let pcBridge = KomaPCBridgeService.shared
        let canUsePC = pcBridge.isConfiguredOrDiscovered

        async let seanimeTask: [SeanimeProvider] = {
            guard canUseSeanime else { return [] }
            await store.loadSeanimeProvidersIfNeeded()
            let loaded = await store.seanimeProviders
            if !loaded.isEmpty {
                return loaded
            }
            return (try? await store.seanime.fetchProviders(config: seanimeConfig)) ?? []
        }()

        async let suwayomiTask: [SuwayomiSourceInfo] = {
            guard canUseSuwayomi else { return [] }
            return (try? await store.suwayomi.fetchInstalledSourcesPublic(
                config: suwayomiConfig,
                includeNsfw: allowNsfw
            )) ?? []
        }()

        async let pcTask: [PCBridgeSource] = {
            guard canUsePC else { return [] }
            if let fetched = try? await pcBridge.fetchSources() {
                return fetched
            }
            return await pcBridge.cachedSources
        }()

        let (seanimeProviders, swSources, pcSources) = await (seanimeTask, suwayomiTask, pcTask)

        for prov in seanimeProviders {
            let adult = KomaPCBridgeService.isLikelyAdultSource(name: prov.name, id: prov.id, isNsfwFlag: false)
            if !allowNsfw && adult { continue }
            list.append(
                RawSearchSourceDescriptor(
                    id: "seanime:\(prov.id)",
                    displayName: prov.name,
                    backend: .seanime,
                    mediaKind: .anime,
                    lang: prov.lang ?? "en",
                    isNsfw: adult,
                    nativeId: prov.id
                )
            )
        }

        for src in swSources {
            let displayName = src.displayName ?? src.name
            let adult = KomaPCBridgeService.isLikelyAdultSource(name: displayName, id: src.id, isNsfwFlag: src.isNsfw)
            if !allowNsfw && adult { continue }
            list.append(
                RawSearchSourceDescriptor(
                    id: "suwayomi:\(src.id)",
                    displayName: displayName,
                    backend: .suwayomi,
                    mediaKind: .manga,
                    lang: src.lang,
                    isNsfw: adult,
                    nativeId: src.id
                )
            )
        }

        let sortedPCSources = pcSources.sorted { a, b in
            func rank(_ id: String) -> Int {
                if id.hasPrefix("local:") { return 0 }
                if id.hasPrefix("seanimejs:") { return 1 }
                if id.hasPrefix("komajs:") { return 2 }
                return 3
            }
            let ra = rank(a.id)
            let rb = rank(b.id)
            if ra != rb { return ra < rb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }

        for src in sortedPCSources {
            let adult = KomaPCBridgeService.isLikelyAdultSource(name: src.name, id: src.id, isNsfwFlag: src.isNsfw)
            if !allowNsfw && adult { continue }
            let kind: RawSourceMediaKind = src.kind.lowercased() == "anime" ? .anime : .manga
            list.append(
                RawSearchSourceDescriptor(
                    id: "pcbridge:\(src.id)",
                    displayName: src.name,
                    backend: .pcBridge,
                    mediaKind: kind,
                    lang: src.lang,
                    isNsfw: adult,
                    nativeId: src.id
                )
            )
        }

        availableSources = list

        // Drop stale selected IDs no longer present; auto-pick first few on first launch
        let validIds = Set(list.map(\.id))
        selectedSourceIds = selectedSourceIds.intersection(validIds)
        if selectedSourceIds.isEmpty && !list.isEmpty {
            let defaults = list.prefix(4).map(\.id)
            selectedSourceIds = Set(defaults)
        }
        persistSelection()
    }

    func runRawSearch(query: String, store: KomaStore) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        activeSearchTask?.cancel()
        lastQuery = trimmed

        guard !trimmed.isEmpty else {
            sections = []
            isSearching = false
            return
        }

        let targets = selectedDescriptors
        guard !targets.isEmpty else {
            sections = []
            isSearching = false
            return
        }

        sections = targets.map {
            RawSourceSectionState(descriptor: $0, isLoading: true, latencyMs: nil, errorMessage: nil, items: [], isExpanded: true)
        }
        isSearching = true

        let seanimeConfig = store.seanimeConfig
        let suwayomiConfig = store.suwayomiConfig
        let allowNsfw = store.showNSFWContent
        let seanimeProviders = store.seanimeProviders
        let directModulesById = Dictionary(
            store.directRepos.allModules.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        activeSearchTask = Task { @MainActor [weak self] in
            guard let self else { return }

            // Pre-fetch AniList anime candidates once if any Seanime provider is selected
            let needsAniListForSeanime = targets.contains { $0.backend == .seanime }
            let aniListAnimeCandidates: [MediaItem]
            if needsAniListForSeanime {
                aniListAnimeCandidates = Array(
                    ((try? await store.aniList.search(
                        query: trimmed,
                        category: .anime,
                        includeAdult: allowNsfw
                    )) ?? []).prefix(6)
                )
            } else {
                aniListAnimeCandidates = []
            }

            guard !Task.isCancelled else { return }

            await withTaskGroup(of: (String, [RawSourceResultItem], Int, String?).self) { group in
                for target in targets {
                    group.addTask { @MainActor in
                        let start = Date()
                        do {
                            let items: [RawSourceResultItem]
                            switch target.backend {
                            case .komaJS:
                                guard let module = directModulesById[target.nativeId] else {
                                    throw NSError(domain: "KomaRawSearch", code: 404, userInfo: [NSLocalizedDescriptionKey: "Add-on is no longer available."])
                                }
                                let hits = try await store.jsRuntime.search(module: module, query: trimmed)
                                items = hits.map { hit in
                                    RawSourceResultItem(
                                        id: "komajs:\(module.id)::\(hit.id)",
                                        sourceDescriptorId: target.id,
                                        sourceName: module.name,
                                        backend: .komaJS,
                                        mediaKind: target.mediaKind,
                                        title: hit.title,
                                        coverURL: hit.coverUrl,
                                        subtitle: module.name,
                                        isNsfw: module.isNsfw,
                                        payload: .komaJS(module: module, result: hit)
                                    )
                                }

                            case .seanime:
                                let provider = seanimeProviders.first(where: { $0.id == target.nativeId })
                                    ?? SeanimeProvider(
                                        id: target.nativeId,
                                        name: target.displayName,
                                        lang: target.lang,
                                        episodeServers: nil,
                                        supportsDub: nil
                                    )
                                var matchedItems: [RawSourceResultItem] = []
                                for candidate in aniListAnimeCandidates {
                                    guard let alId = candidate.anilistId else { continue }
                                    if Task.isCancelled { break }
                                    if let eps = try? await store.seanime.fetchEpisodes(
                                        config: seanimeConfig,
                                        anilistId: alId,
                                        provider: provider.id,
                                        dub: false,
                                        timeout: 8
                                    ), !eps.isEmpty {
                                        matchedItems.append(
                                            RawSourceResultItem(
                                                id: "seanime:\(provider.id)::\(alId)",
                                                sourceDescriptorId: target.id,
                                                sourceName: provider.name,
                                                backend: .seanime,
                                                mediaKind: .anime,
                                                title: candidate.title,
                                                coverURL: candidate.coverURL,
                                                subtitle: "\(eps.count) ep(s)",
                                                isNsfw: false,
                                                payload: .seanime(provider: provider, anilistItem: candidate, episodes: eps)
                                            )
                                        )
                                    }
                                }
                                items = matchedItems

                            case .suwayomi:
                                let hits = try await store.suwayomi.searchSingleSourcePublic(
                                    config: suwayomiConfig,
                                    sourceId: target.nativeId,
                                    sourceName: target.displayName,
                                    lang: target.lang,
                                    isNsfw: target.isNsfw,
                                    query: trimmed,
                                    timeout: 12
                                )
                                items = hits.map { manga in
                                    RawSourceResultItem(
                                        id: "suwayomi:\(target.nativeId)::\(manga.id)",
                                        sourceDescriptorId: target.id,
                                        sourceName: target.displayName,
                                        backend: .suwayomi,
                                        mediaKind: .manga,
                                        title: manga.title,
                                        coverURL: manga.thumbnailUrl,
                                        subtitle: manga.chaptersCount.map { "\($0) ch" },
                                        isNsfw: target.isNsfw || manga.isNsfwSource,
                                        payload: .suwayomi(manga: manga, sourceId: target.nativeId, sourceName: target.displayName)
                                    )
                                }

                            case .pcBridge:
                                let pcBridge = KomaPCBridgeService.shared
                                let src = PCBridgeSource(
                                    id: target.nativeId,
                                    name: target.displayName,
                                    lang: target.lang,
                                    kind: target.mediaKind == .anime ? "anime" : "manga",
                                    isNsfw: target.isNsfw
                                )
                                let hits = try await pcBridge.search(sourceId: src.id, query: trimmed)
                                items = hits.map { media in
                                    let thumb = media.thumbnailUrl.flatMap { pcBridge.proxiedURL(pathOrURL: $0)?.absoluteString }
                                    return RawSourceResultItem(
                                        id: "pcbridge:\(src.id)::\(media.url)",
                                        sourceDescriptorId: target.id,
                                        sourceName: src.name,
                                        backend: .pcBridge,
                                        mediaKind: target.mediaKind,
                                        title: media.title,
                                        coverURL: thumb,
                                        subtitle: "PC · \(src.name)",
                                        isNsfw: target.isNsfw,
                                        payload: .pcBridge(source: src, media: media)
                                    )
                                }
                            }
                            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
                            return (target.id, items, ms, nil)
                        } catch {
                            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
                            return (target.id, [], ms, Self.friendlyError(error))
                        }
                    }
                }

                for await (sourceId, items, ms, errMsg) in group {
                    if Task.isCancelled { break }
                    if let idx = self.sections.firstIndex(where: { $0.id == sourceId }) {
                        self.sections[idx].isLoading = false
                        self.sections[idx].latencyMs = ms
                        self.sections[idx].items = items
                        self.sections[idx].errorMessage = errMsg
                        if items.isEmpty {
                            self.sections[idx].isExpanded = false
                        }
                    }
                }
            }

            if !Task.isCancelled {
                self.isSearching = false
            }
        }
    }

    nonisolated private static func friendlyError(_ error: Error) -> String {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .timedOut: return "Timed out waiting for this source."
            case .cannotConnectToHost, .cannotFindHost: return "Could not reach this source right now."
            case .notConnectedToInternet: return "No internet connection."
            default: break
            }
        }
        let msg = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return msg.isEmpty ? "Source returned an error." : msg
    }
}

// MARK: - Multi-Source Picker Sheet

struct RawSourcePickerSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @Bindable var controller: RawSourceSearchController
    var onDone: (() -> Void)? = nil

    @State private var filterKind: RawSourceMediaKind = .all
    @State private var filterText = ""

    private var filteredSources: [RawSearchSourceDescriptor] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return controller.availableSources.filter { src in
            if filterKind != .all && src.mediaKind != filterKind { return false }
            if !q.isEmpty && !src.displayName.lowercased().contains(q) && !src.backend.rawValue.lowercased().contains(q) {
                return false
            }
            return true
        }
    }

    private var directSources: [RawSearchSourceDescriptor] {
        filteredSources.filter { $0.backend == .komaJS }
    }

    private var serverSources: [RawSearchSourceDescriptor] {
        filteredSources.filter { $0.backend == .seanime || $0.backend == .suwayomi }
    }

    private var pcSources: [RawSearchSourceDescriptor] {
        filteredSources.filter { $0.backend == .pcBridge }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(imageURL: nil, accentHex: nil)
                pickerListContent
            }
            .searchable(text: $filterText, prompt: "Filter sources...")
            .navigationTitle("Pick Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await controller.refreshAvailableSources(store: store) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(controller.isLoadingSources)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done (\(controller.selectedSourceIds.count))") {
                        onDone?()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var pickerListContent: some View {
        List {
            Section {
                Picker("Type", selection: $filterKind) {
                    ForEach(RawSourceMediaKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Button("Select All Shown") {
                        controller.selectAll(matching: filteredSources.map(\.id))
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(store.selectedTheme.accentColor)
                    Spacer()
                    Button("Clear All", role: .destructive) {
                        controller.clearSelection()
                    }
                    .font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
            }
            .listRowBackground(Color.primary.opacity(0.045))

            if controller.isLoadingSources && controller.availableSources.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading available sources...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.primary.opacity(0.045))
            } else if filteredSources.isEmpty {
                Section {
                    Text("No matching sources found. Add sources in Settings or connect Koma on your PC.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.primary.opacity(0.045))
            } else {
                sourceGroupSections
            }
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var sourceGroupSections: some View {
        if !directSources.isEmpty {
            Section("Direct iOS Add-Ons") {
                ForEach(directSources) { src in
                    sourceRow(src)
                }
            }
            .listRowBackground(Color.primary.opacity(0.045))
        }
        if !serverSources.isEmpty {
            Section("Server Sources") {
                ForEach(serverSources) { src in
                    sourceRow(src)
                }
            }
            .listRowBackground(Color.primary.opacity(0.045))
        }
        if !pcSources.isEmpty {
            Section("Windows PC Sources") {
                ForEach(pcSources) { src in
                    sourceRow(src)
                }
            }
            .listRowBackground(Color.primary.opacity(0.045))
        }
    }

    private func sourceRow(_ src: RawSearchSourceDescriptor) -> some View {
        let selected = controller.selectedSourceIds.contains(src.id)
        return Button {
            controller.toggleSource(src.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? store.selectedTheme.accentColor : Color.secondary.opacity(0.6))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(src.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if src.isNsfw {
                            Text("18+")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.16), in: Capsule())
                                .foregroundStyle(.red)
                        }
                    }
                    Text("\(src.backend.rawValue) · \(src.mediaKind.rawValue) · \(src.lang.uppercased())")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Direct Raw Media Detail Sheet (Watch/Read Immediately + Optional AniList Link)

struct RawMediaDetailSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let item: RawSourceResultItem

    @State private var isLoading = true
    @State private var errorMessage: String? = nil
    @State private var synopsis: String? = nil
    @State private var genres: [String] = []
    @State private var clickableGenres: [DirectRepoCategory] = []
    @State private var browsingCategory: DirectRepoCategory? = nil

    @State private var directEpisodes: [DirectEpisode] = []
    @State private var seanimeEpisodes: [SeanimeEpisode] = []
    @State private var pcEpisodes: [PCBridgeEpisode] = []

    @State private var directChapters: [DirectChapter] = []
    @State private var suwayomiChapters: [SuwayomiChapter] = []
    @State private var pcChapters: [PCBridgeChapter] = []

    @State private var playerContext: AnimePlayerLaunchContext? = nil
    @State private var readerContext: ReaderLaunchContext? = nil

    @State private var showAniListLinker = false
    @State private var linkSearchQuery = ""
    @State private var linkResults: [MediaItem] = []
    @State private var isSearchingLink = false
    @State private var linkedMediaItem: MediaItem? = nil

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        PosterImage(urlString: item.coverURL, cornerRadius: 12)
                            .frame(width: 82, height: 118)
                            .clipped()

                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title)
                                .font(.headline.weight(.bold))
                                .lineLimit(3)

                            Label("\(item.sourceName) · \(item.backend.rawValue)", systemImage: item.backend.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(store.selectedTheme.accentColor)

                            if !clickableGenres.isEmpty {
                                clickableGenresStrip
                            } else if !genres.isEmpty {
                                Text(genres.prefix(4).joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }

                            Button {
                                linkSearchQuery = item.title
                                showAniListLinker = true
                                Task { await searchAniListForLink() }
                            } label: {
                                Label("Link to AniList", systemImage: "link")
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)

                    if let synopsis, !synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(synopsis)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading from \(item.sourceName)...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } else if item.mediaKind == .anime {
                    episodesSection
                } else {
                    chaptersSection
                }
            }
            .navigationTitle(item.mediaKind == .anime ? "Episodes" : "Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                await loadItems()
            }
            .fullScreenCover(item: $playerContext) { ctx in
                AnimePlayerView(context: ctx).environmentObject(store)
            }
            .fullScreenCover(item: $readerContext) { ctx in
                MangaReaderView(context: ctx).environmentObject(store)
            }
            .sheet(isPresented: $showAniListLinker) {
                aniListLinkSheet
            }
            .sheet(item: $linkedMediaItem) { linked in
                NavigationStack {
                    MediaDetailView(item: linked)
                        .environmentObject(store)
                }
            }
            .sheet(item: $browsingCategory) { genreCat in
                if case .komaJS(let module, _) = item.payload {
                    DirectRepoBrowseSheet(module: module, initialCategory: genreCat)
                        .environmentObject(store)
                }
            }
        }
    }

    private var clickableGenresStrip: some View {
        let accent: Color = store.selectedTheme.accentColor
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(clickableGenres.prefix(12)) { cat in
                    Button {
                        if case .komaJS = item.payload {
                            browsingCategory = cat
                        }
                    } label: {
                        Text(cat.title)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var episodesSection: some View {
        switch item.payload {
        case .komaJS(let module, let result):
            Section("Episodes (\(directEpisodes.count))") {
                ForEach(directEpisodes) { ep in
                    Button {
                        let mapped = directEpisodes.map { SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil) }
                        playerContext = AnimePlayerLaunchContext(
                            item: item.asTemporaryMediaItem,
                            episodes: mapped,
                            initialEpisodeNumber: ep.number,
                            initialProvider: module.id,
                            initialDub: !ep.hasSub && ep.hasDub,
                            providers: [],
                            directModule: module,
                            directMediaId: result.id,
                            directEpisodes: directEpisodes
                        )
                    } label: {
                        HStack {
                            Text("Episode \(ep.number)" + (ep.title.map { " · \($0)" } ?? ""))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            if ep.hasDub {
                                Text("DUB")
                                    .font(.system(size: 9, weight: .heavy))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }
                    }
                }
            }

        case .seanime(let provider, let anilistItem, _):
            Section("Episodes (\(seanimeEpisodes.count))") {
                ForEach(seanimeEpisodes) { ep in
                    Button {
                        playerContext = AnimePlayerLaunchContext(
                            item: anilistItem,
                            episodes: seanimeEpisodes,
                            initialEpisodeNumber: ep.number,
                            initialProvider: provider.id,
                            initialDub: false,
                            providers: store.seanimeProviders
                        )
                    } label: {
                        HStack {
                            Text("Episode \(ep.number)" + (ep.title.map { " · \($0)" } ?? ""))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }
                    }
                }
            }

        case .pcBridge(let source, _):
            Section("Episodes (\(pcEpisodes.count))") {
                ForEach(pcEpisodes) { ep in
                    Button {
                        launchPCEpisode(source: source, episode: ep)
                    } label: {
                        HStack {
                            Text(ep.name.isEmpty ? "Episode \(Int(ep.episodeNumber))" : ep.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }
                    }
                }
            }

        case .suwayomi:
            EmptyView()
        }
    }

    @ViewBuilder
    private var chaptersSection: some View {
        switch item.payload {
        case .komaJS(let module, let result):
            Section("Chapters (\(directChapters.count))") {
                ForEach(Array(directChapters.enumerated()), id: \.element.id) { idx, ch in
                    HStack {
                        Button {
                            let ascDirect = directChapters.sorted { $0.number < $1.number }
                            let mapped = ascDirect.map { $0.asSuwayomiChapter() }
                            let ascIdx = ascDirect.firstIndex(where: { $0.id == ch.id }) ?? idx
                            readerContext = ReaderLaunchContext(
                                item: item.asTemporaryMediaItem,
                                chapters: mapped,
                                initialIndex: ascIdx,
                                directModule: module,
                                directChapters: ascDirect,
                                directMangaId: result.id
                            )
                        } label: {
                            HStack {
                                Text(ch.name.isEmpty ? "Chapter \(ch.formattedChapterNumber)" : ch.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task {
                                _ = try? await store.offlineChapters.downloadDirectChapter(
                                    item: item.asTemporaryMediaItem,
                                    module: module,
                                    mangaId: result.id,
                                    chapter: ch,
                                    runtime: store.jsRuntime
                                )
                                store.showToast("Saved Chapter \(ch.formattedChapterNumber)")
                            }
                        } label: {
                            Image(systemName: "arrow.down.circle")
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

        case .suwayomi(let manga, _, _):
            Section("Chapters (\(suwayomiChapters.count))") {
                ForEach(suwayomiChapters) { ch in
                    HStack {
                        Button {
                            let asc = suwayomiChapters.sorted { $0.chapterNumber < $1.chapterNumber }
                            let idx = asc.firstIndex(where: { $0.id == ch.id }) ?? 0
                            readerContext = ReaderLaunchContext(
                                item: item.asTemporaryMediaItem,
                                chapters: asc,
                                initialIndex: idx
                            )
                        } label: {
                            HStack {
                                Text(ch.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if store.suwayomiConfig.isConfigured {
                            Button {
                                Task {
                                    await store.downloadChapter(item: item.asTemporaryMediaItem, suwayomiMangaId: manga.id, chapter: ch)
                                }
                            } label: {
                                Image(systemName: "arrow.down.circle")
                                    .foregroundStyle(store.selectedTheme.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

        case .pcBridge(let source, _):
            Section("Chapters (\(pcChapters.count))") {
                ForEach(Array(pcChapters.enumerated()), id: \.element.id) { idx, ch in
                    Button {
                        let asc = pcChapters.sorted { $0.chapterNumber < $1.chapterNumber }
                        let mapped = asc.enumerated().map { offset, c in
                            SuwayomiChapter(
                                id: -(offset + 1),
                                mangaId: 0,
                                name: c.name,
                                chapterNumber: c.chapterNumber,
                                isRead: false,
                                isDownloaded: false,
                                pageCount: 0,
                                scanlator: source.name,
                                uploadDate: nil,
                                lastPageRead: 0
                            )
                        }
                        let ascIdx = asc.firstIndex(where: { $0.id == ch.id }) ?? idx
                        readerContext = ReaderLaunchContext(
                            item: item.asTemporaryMediaItem,
                            chapters: mapped,
                            initialIndex: ascIdx,
                            pcBridgeSourceId: source.id,
                            pcBridgeChapterURLs: asc.map(\.url)
                        )
                    } label: {
                        HStack {
                            Text(ch.name.isEmpty ? "Chapter \(ch.chapterNumber)" : ch.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "book.circle.fill")
                                .foregroundStyle(store.selectedTheme.accentColor)
                        }
                    }
                }
            }

        case .seanime:
            EmptyView()
        }
    }

    private var aniListLinkSheet: some View {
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
                if isSearchingLink {
                    Section { ProgressView("Searching AniList...") }
                } else {
                    Section("Matches (\(linkResults.count))") {
                        ForEach(linkResults) { match in
                            Button {
                                showAniListLinker = false
                                linkedMediaItem = match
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

    private func loadItems() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            switch item.payload {
            case .komaJS(let module, let result):
                if !result.genres.isEmpty {
                    genres = result.genres
                    clickableGenres = result.genres.map {
                        DirectRepoCategory(id: $0.lowercased(), title: $0, url: $0, kind: .genre)
                    }
                }
                Task { @MainActor in
                    let meta = await DirectRepoTaxonomyService.shared.fetchItemGenres(
                        itemURL: result.id,
                        module: module,
                        runtime: store.jsRuntime
                    )
                    if synopsis == nil, let desc = meta.synopsis, !desc.isEmpty {
                        synopsis = desc
                    }
                    if !meta.genres.isEmpty {
                        clickableGenres = meta.genres
                    }
                }
                if module.mediaType == .anime {
                    directEpisodes = try await store.jsRuntime.getEpisodes(module: module, mediaId: result.id)
                } else {
                    directChapters = try await store.jsRuntime.getChapters(module: module, mediaId: result.id)
                        .sorted { $0.number > $1.number }
                }
            case .seanime(_, _, let eps):
                seanimeEpisodes = eps
            case .suwayomi(let manga, _, _):
                suwayomiChapters = try await store.suwayomi.fetchChapters(
                    config: store.suwayomiConfig,
                    mangaId: manga.id,
                    refreshOnline: true
                )
            case .pcBridge(let source, let media):
                if let detail = try? await KomaPCBridgeService.shared.fetchDetails(sourceId: source.id, url: media.url) {
                    synopsis = detail.description
                    genres = detail.genres ?? []
                }
                if source.kind.lowercased() == "anime" {
                    pcEpisodes = try await KomaPCBridgeService.shared.fetchEpisodes(sourceId: source.id, url: media.url)
                        .sorted { $0.episodeNumber < $1.episodeNumber }
                } else {
                    pcChapters = try await KomaPCBridgeService.shared.fetchChapters(sourceId: source.id, url: media.url)
                        .sorted { $0.chapterNumber > $1.chapterNumber }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func launchPCEpisode(source: PCBridgeSource, episode: PCBridgeEpisode) {
        Task {
            do {
                let pcBridge = KomaPCBridgeService.shared
                let videos = try await pcBridge.fetchVideos(sourceId: source.id, url: episode.url)
                guard let first = videos.first,
                      let proxied = pcBridge.proxiedURL(pathOrURL: first.url)?.absoluteString else {
                    errorMessage = "No video stream returned by this PC source."
                    return
                }
                let mapped = pcEpisodes.map {
                    SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
                }
                playerContext = AnimePlayerLaunchContext(
                    item: item.asTemporaryMediaItem,
                    episodes: mapped,
                    initialEpisodeNumber: max(1, Int(episode.episodeNumber.rounded())),
                    initialProvider: source.id,
                    initialDub: false,
                    providers: [],
                    handoffStreamURL: proxied,
                    pcBridgeSourceId: source.id,
                    pcBridgeEpisodes: pcEpisodes
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func searchAniListForLink() async {
        let q = linkSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchingLink = true
        defer { isSearchingLink = false }
        let cat: MediaCategory = item.mediaKind == .anime ? .anime : .manga
        linkResults = (try? await store.aniList.search(query: q, category: cat, includeAdult: store.showNSFWContent)) ?? []
    }
}
