import SwiftUI
import UIKit

// MARK: - Live Multi-Provider Seanime Search Sheet
struct SeanimeProviderSearchSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem
    @State private var preferDub: Bool
    let onSelect: (SeanimeProviderMatch) -> Void

    @State private var matches: [SeanimeProviderMatch] = []
    @State private var completedCount = 0
    @State private var totalCount = 0
    @State private var currentSourceName = ""
    @State private var isSearching = true
    @State private var searchTask: Task<Void, Never>?

    init(
        item: MediaItem,
        initialDub: Bool,
        onSelect: @escaping (SeanimeProviderMatch) -> Void
    ) {
        self.item = item
        _preferDub = State(initialValue: initialDub)
        self.onSelect = onSelect
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Audio Track", selection: $preferDub) {
                        Text("Sub").tag(false)
                        Text("Dub").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: preferDub) { _, _ in
                        startSearch()
                    }
                }

                if isSearching {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .scaleEffect(0.85)
                                Text(totalCount > 0 ? "Searching \(completedCount) / \(totalCount) providers…" : "Starting provider search…")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if !currentSourceName.isEmpty {
                                    Text(currentSourceName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            if totalCount > 0 {
                                ProgressView(value: Double(completedCount), total: Double(totalCount))
                                    .tint(store.selectedTheme.accentColor)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if matches.isEmpty && !isSearching {
                    Section {
                        VStack(spacing: 8) {
                            Text("No \(preferDub ? "Dub" : "Sub") episodes found across active providers.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if preferDub {
                                Button("Try Sub Instead") {
                                    preferDub = false
                                }
                                .font(.caption.weight(.bold))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                    }
                } else if !matches.isEmpty {
                    Section("Available Sources (\(matches.count))") {
                        ForEach(matches) { match in
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                searchTask?.cancel()
                                onSelect(match)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    PosterImage(urlString: item.coverURL, cornerRadius: 8)
                                        .frame(width: 40, height: 56)

                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(match.providerName)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.primary)

                                            if match.isPCBridge {
                                                Text("PC")
                                                    .font(.system(size: 9, weight: .heavy))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.green.opacity(0.20), in: Capsule())
                                                    .foregroundStyle(.green)
                                            } else if match.isDirectRepo {
                                                Text("Direct")
                                                    .font(.system(size: 9, weight: .heavy))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(store.selectedTheme.accentColor.opacity(0.18), in: Capsule())
                                                    .foregroundStyle(store.selectedTheme.accentColor)
                                            } else {
                                                Text("Server")
                                                    .font(.system(size: 9, weight: .heavy))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.primary.opacity(0.10), in: Capsule())
                                                    .foregroundStyle(.secondary)
                                            }
                                        }

                                        HStack(spacing: 6) {
                                            Text("\(match.episodeCount) ep\(match.episodeCount == 1 ? "" : "s")")
                                                .font(.caption.weight(.semibold).monospacedDigit())
                                                .foregroundStyle(.secondary)

                                            Text(match.isDub ? "DUB" : "SUB")
                                                .font(.system(size: 9, weight: .heavy))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(
                                                    (match.isDub ? store.selectedTheme.accentColor : Color.primary.opacity(0.12)),
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(match.isDub ? .white : .primary)

                                            if match.supportsDub && !match.isDub {
                                                Text("DUB AVAILABLE")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(store.selectedTheme.accentColor.opacity(0.16), in: Capsule())
                                                    .foregroundStyle(store.selectedTheme.accentColor)
                                            }
                                        }
                                    }

                                    Spacer()

                                    if store.sourceMappings.animeMapping(for: item)?.providerId == match.providerId {
                                        Image(systemName: "pin.fill")
                                            .font(.caption)
                                            .foregroundStyle(store.selectedTheme.accentColor)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Select Anime Source")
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
                startSearch()
            }
            .onDisappear {
                searchTask?.cancel()
            }
        }
    }

    private func startSearch() {
        searchTask?.cancel()
        matches = []
        completedCount = 0
        totalCount = 0
        currentSourceName = ""
        isSearching = true

        let directModules: [DirectSourceModule]
        if store.sourceMode.allowsDirectRepos {
            directModules = store.directRepos.enabledAnimeModules.filter { mod in
                guard store.showNSFWContent || !mod.isNsfw else { return false }
                return preferDub ? mod.supportsDub : (mod.supportsSub || !mod.supportsDub)
            }
        } else {
            directModules = []
        }
        let candidateTitles: [String] = {
            var seen = Set<String>()
            var out: [String] = []
            for raw in ([item.title, item.romajiTitle, item.subtitle] + (item.synonyms ?? [])).compactMap({ $0 }) {
                let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = t.lowercased()
                guard !t.isEmpty, seen.insert(key).inserted else { continue }
                out.append(t)
            }
            return out
        }()
        let shouldSearchSeanime = store.sourceMode.allowsLocalServers && store.seanimeConfig.isConfigured && item.anilistId != nil

        searchTask = Task {
            let directTotal = directModules.count
            totalCount = directTotal

            await withTaskGroup(of: Void.self) { topGroup in
                // 1. Run Direct Repo (JavaScriptCore) modules immediately & independently in parallel
                if !directModules.isEmpty, let primaryTitle = candidateTitles.first {
                    let runtime = store.jsRuntime
                    let altTitle = candidateTitles.dropFirst().first
                    let wantDub = preferDub

                    topGroup.addTask {
                        await withTaskGroup(of: (String, SeanimeProviderMatch?).self) { modGroup in
                            for mod in directModules {
                                modGroup.addTask {
                                    guard !Task.isCancelled else { return (mod.name, nil) }
                                    var hits = (try? await runtime.search(module: mod, query: primaryTitle)) ?? []
                                    if hits.isEmpty, let altTitle, !Task.isCancelled {
                                        hits = (try? await runtime.search(module: mod, query: altTitle)) ?? []
                                    }
                                    guard let best = SmartSearchEngine.bestDirectMatch(in: hits, for: candidateTitles),
                                          !Task.isCancelled else {
                                        return (mod.name, nil)
                                    }
                                    let eps = (try? await runtime.getEpisodes(module: mod, mediaId: best.id)) ?? []
                                    guard !eps.isEmpty else { return (mod.name, nil) }

                                    let audioFiltered = eps.filter { wantDub ? $0.hasDub : $0.hasSub }
                                    let usableEps = audioFiltered.isEmpty ? eps : audioFiltered
                                    let mapped = usableEps.map {
                                        SeanimeEpisode(number: $0.number, title: $0.title, image: nil, description: nil)
                                    }
                                    let match = SeanimeProviderMatch(
                                        providerId: mod.id,
                                        providerName: mod.name,
                                        episodeCount: mapped.count,
                                        episodes: mapped,
                                        supportsDub: mod.supportsDub,
                                        isDub: wantDub,
                                        isDirectRepo: true,
                                        directModule: mod,
                                        directMediaId: best.id,
                                        directEpisodes: usableEps
                                    )
                                    return (mod.name, match)
                                }
                            }

                            for await (modName, match) in modGroup {
                                if Task.isCancelled {
                                    modGroup.cancelAll()
                                    break
                                }
                                await MainActor.run {
                                    completedCount += 1
                                    currentSourceName = modName
                                    if let match, !matches.contains(where: { $0.providerId == match.providerId }) {
                                        matches.insert(match, at: 0)
                                    }
                                }
                            }
                        }
                    }
                }

                // 2. Run Seanime streaming providers independently (never blocks Direct Repos when Tailscale is off)
                if shouldSearchSeanime, let anilistId = item.anilistId {
                    topGroup.addTask {
                        await store.loadSeanimeProvidersIfNeeded()
                        let providers = await MainActor.run { store.seanimeProviders }
                        guard !providers.isEmpty, !Task.isCancelled else { return }

                        let orderedCount = await MainActor.run {
                            store.seanime.orderedProviders(
                                from: providers,
                                preferredId: "",
                                dub: preferDub,
                                includeNsfw: store.showNSFWContent,
                                priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                                excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
                            ).count
                        }
                        await MainActor.run {
                            totalCount = directTotal + orderedCount
                        }

                        let stream = await MainActor.run {
                            store.seanime.searchProvidersStreaming(
                                config: store.seanimeConfig,
                                anilistId: anilistId,
                                providers: providers,
                                preferDub: preferDub,
                                includeNsfw: store.showNSFWContent,
                                priorityProviderIds: store.sourceMappings.prioritySeanimeProviderIds,
                                excludedProviderIds: store.sourceMappings.excludedSeanimeProviderIds
                            )
                        }
                        for await event in stream {
                            if Task.isCancelled { break }
                            await MainActor.run {
                                switch event {
                                case .progress(_, _, let name):
                                    completedCount += 1
                                    currentSourceName = name
                                case .match(let match):
                                    if !matches.contains(where: { $0.providerId == match.providerId }) {
                                        matches.append(match)
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. Query Windows PC Bridge anime sources (local folder, seanimejs, komajs, PC extensions)
                let pcBridge = KomaPCBridgeService.shared
                let targetAniListId = item.anilistId
                let allowNSFW = store.showNSFWContent
                if pcBridge.isConfiguredOrDiscovered, let primaryTitle = candidateTitles.first {
                    topGroup.addTask {
                        let cached = await pcBridge.cachedSources
                        let allPCSources: [PCBridgeSource]
                        if !cached.isEmpty {
                            allPCSources = cached
                        } else {
                            allPCSources = (try? await pcBridge.fetchSources()) ?? []
                        }
                        let pcSources = allPCSources.filter {
                            $0.kind.lowercased() == "anime"
                                && (allowNSFW || !KomaPCBridgeService.isLikelyAdultSource(name: $0.name, id: $0.id, isNsfwFlag: $0.isNsfw))
                        }
                        guard !pcSources.isEmpty, !Task.isCancelled else { return }

                        await MainActor.run {
                            totalCount += pcSources.count
                        }

                        for src in pcSources {
                            guard !Task.isCancelled else { break }
                            var pcEps: [PCBridgeEpisode] = []
                            if src.id == "local:anime" {
                                let localItems: [PCBridgeLocalItem]
                                if let fetchedLocal = try? await pcBridge.fetchLocalLibrary() {
                                    localItems = fetchedLocal
                                } else {
                                    localItems = await pcBridge.cachedLocalLibrary
                                }
                                let matchingLocal = localItems.filter { localItem in
                                    guard localItem.mediaType == "anime" else { return false }
                                    if let targetId = targetAniListId, localItem.anilistId == targetId { return true }
                                    return candidateTitles.contains(where: { localItem.title.localizedCaseInsensitiveContains($0) || $0.localizedCaseInsensitiveContains(localItem.title) })
                                }
                                if let first = matchingLocal.first {
                                    pcEps = (try? await pcBridge.fetchEpisodes(sourceId: src.id, url: first.mediaKey)) ?? []
                                }
                            } else {
                                let hits = (try? await pcBridge.search(sourceId: src.id, query: primaryTitle)) ?? []
                                if let best = hits.first {
                                    pcEps = (try? await pcBridge.fetchEpisodes(sourceId: src.id, url: best.url)) ?? []
                                }
                            }
                            let sortedEps = pcEps.sorted { $0.episodeNumber < $1.episodeNumber }
                            await MainActor.run {
                                completedCount += 1
                                currentSourceName = src.name
                                if !sortedEps.isEmpty {
                                    let mapped = sortedEps.map {
                                        SeanimeEpisode(number: max(1, Int($0.episodeNumber.rounded())), title: $0.name, image: nil, description: nil)
                                    }
                                    let providerKey = "pcbridge:\(src.id)"
                                    if !matches.contains(where: { $0.providerId == providerKey }) {
                                        matches.append(
                                            SeanimeProviderMatch(
                                                providerId: providerKey,
                                                providerName: src.name,
                                                episodeCount: mapped.count,
                                                episodes: mapped,
                                                supportsDub: false,
                                                isDub: false,
                                                isPCBridge: true,
                                                pcBridgeSourceId: src.id,
                                                pcBridgeEpisodes: sortedEps
                                            )
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            isSearching = false
        }
    }
}

// MARK: - Priority & Excluded Sources Settings Screen
struct SourcePrioritySettingsView: View {
    @EnvironmentObject var store: KomaStore

    @State private var suwayomiSources: [SuwayomiSourceInfo] = []
    @State private var isLoadingSuwayomi = false
    @State private var suwayomiError: String?

    private var visibleSeanimeProviders: [SeanimeProvider] {
        store.seanimeProviders.filter { store.showNSFWContent || !SeanimeService.isAdultProvider($0) }
    }

    var body: some View {
        List {
            if store.seanimeConfig.isConfigured {
                Section {
                    if visibleSeanimeProviders.isEmpty {
                        Text("Test your Seanime connection in Settings to load providers.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleSeanimeProviders) { prov in
                            sourcePreferenceRow(
                                name: prov.name,
                                subtitle: prov.supportsDubAudio ? "Supports Sub & Dub" : "Sub",
                                isPriority: store.sourceMappings.isPrioritySeanime(prov.id),
                                isExcluded: store.sourceMappings.isExcludedSeanime(prov.id),
                                onTogglePriority: {
                                    store.sourceMappings.togglePrioritySeanime(prov.id)
                                },
                                onToggleExcluded: {
                                    store.sourceMappings.toggleExcludedSeanime(prov.id)
                                }
                            )
                        }
                    }
                } header: {
                    Text("Seanime Anime Providers")
                } footer: {
                    Text("Star Priority providers to query them first. Exclude slow or broken providers from global search.")
                }
            }

            if store.suwayomiConfig.isConfigured {
                Section {
                    if isLoadingSuwayomi {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading Suwayomi sources…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if let suwayomiError {
                        Text(suwayomiError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if suwayomiSources.isEmpty {
                        Text("No installed Suwayomi sources found.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(suwayomiSources) { src in
                            sourcePreferenceRow(
                                name: src.displayName ?? src.name,
                                subtitle: src.lang.uppercased() + (src.isNsfw ? " · 18+" : ""),
                                isPriority: store.sourceMappings.isPrioritySuwayomi(src.id),
                                isExcluded: store.sourceMappings.isExcludedSuwayomi(src.id),
                                onTogglePriority: {
                                    store.sourceMappings.togglePrioritySuwayomi(src.id)
                                },
                                onToggleExcluded: {
                                    store.sourceMappings.toggleExcludedSuwayomi(src.id)
                                }
                            )
                        }
                    }
                } header: {
                    Text("Suwayomi Manga Sources")
                }
            }
        }
        .navigationTitle("Priority & Excluded Sources")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.loadSeanimeProvidersIfNeeded()
            if store.suwayomiConfig.isConfigured {
                isLoadingSuwayomi = true
                suwayomiError = nil
                do {
                    suwayomiSources = try await store.suwayomi.fetchInstalledSourcesPublic(
                        config: store.suwayomiConfig,
                        includeNsfw: store.showNSFWContent
                    )
                } catch {
                    suwayomiError = error.localizedDescription
                }
                isLoadingSuwayomi = false
            }
        }
    }

    private func sourcePreferenceRow(
        name: String,
        subtitle: String,
        isPriority: Bool,
        isExcluded: Bool,
        onTogglePriority: @escaping () -> Void,
        onToggleExcluded: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isExcluded ? .secondary : .primary)
                    .strikethrough(isExcluded)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onTogglePriority()
            } label: {
                Image(systemName: isPriority ? "star.fill" : "star")
                    .font(.subheadline)
                    .foregroundStyle(isPriority ? .yellow : .secondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onToggleExcluded()
            } label: {
                Image(systemName: isExcluded ? "eye.slash.fill" : "eye")
                    .font(.subheadline)
                    .foregroundStyle(isExcluded ? .red : .secondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
    }
}
