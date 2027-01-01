import SwiftUI
import UIKit

// MARK: - Redesigned Liquid Glass Direct Repo Settings View

struct DirectRepoSettingsView: View {
    @EnvironmentObject var store: KomaStore
    @State private var showAddSheet = false
    @State private var browsingModule: DirectSourceModule? = nil
    @State private var testingModule: DirectSourceModule? = nil
    @State private var repoPendingDeletion: DirectRepoRecord? = nil
    @State private var showQuickBrowsePicker = false

    private var allModules: [DirectSourceModule] {
        store.directRepos.allModules
    }

    private var activeAnimeCount: Int {
        store.directRepos.enabledAnimeModules.count
    }

    private var activeMangaCount: Int {
        store.directRepos.enabledMangaModules.count
    }

    var body: some View {
        ZStack {
            AmbientGlassBackground(
                imageURL: nil,
                accentHex: nil
            )

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    heroStatusCard
                    if let err = store.directRepos.lastError, !err.isEmpty {
                        errorBanner(err)
                    }
                    if store.directRepos.repos.isEmpty {
                        emptyStateCard
                    } else {
                        reposListSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 48)
                .frame(maxWidth: KomaLayout.isPad ? 860 : .infinity)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Add-On Sources")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddSheet) {
            DirectRepoAddSheet()
                .environmentObject(store)
        }
        .sheet(item: $browsingModule) { mod in
            DirectRepoBrowseSheet(module: mod)
                .environmentObject(store)
        }
        .sheet(item: $testingModule) { mod in
            DirectSourceTestSheet(module: mod)
                .environmentObject(store)
        }
        .confirmationDialog(
            "Browse a Source",
            isPresented: $showQuickBrowsePicker,
            titleVisibility: .visible
        ) {
            ForEach(allModules) { mod in
                Button("\(mod.name) (\(mod.mediaType == .anime ? "Anime" : "Manga"))") {
                    browsingModule = mod
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(
            "Remove Repo?",
            isPresented: Binding(
                get: { repoPendingDeletion != nil },
                set: { if !$0 { repoPendingDeletion = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { repoPendingDeletion = nil }
            Button("Remove", role: .destructive) {
                if let repo = repoPendingDeletion {
                    store.directRepos.removeRepo(urlString: repo.url)
                    store.scheduleCloudSyncPush()
                    store.showToast("Removed \(repo.name)")
                    repoPendingDeletion = nil
                }
            }
        } message: {
            Text("Removes this repo and its cached add-ons from this device.")
        }
    }

    private var heroStatusCard: some View {
        let accent: Color = store.selectedTheme.accentColor
        let dotColor: Color = store.directRepos.repos.isEmpty ? .orange : .green
        return VStack(alignment: .leading, spacing: 14) {
            heroHeaderRow(accent: accent, dotColor: dotColor)
            heroMetricsRow(accent: accent)
            heroActionsRow(accent: accent)
        }
        .padding(16)
        .komaLiquidGlass(.elevatedCard, tint: accent)
        .accessibilityIdentifier("koma_direct_repos_hero")
    }

    private func heroHeaderRow(accent: Color, dotColor: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Direct Add-On Sources")
                        .font(.headline.weight(.bold))
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                }
                Text("Stream and browse right from this device")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            KomaInfoBubble(KomaHelpTopics.directSourceSearch, tint: accent)
        }
    }

    private func heroMetricsRow(accent: Color) -> some View {
        HStack(spacing: 10) {
            metricTile(title: "Repos", value: "\(store.directRepos.repos.count)", tint: accent)
            metricTile(title: "Active Anime", value: "\(activeAnimeCount)", tint: .cyan)
            metricTile(title: "Active Manga", value: "\(activeMangaCount)", tint: .purple)
        }
    }

    private func metricTile(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.heavy).monospacedDigit())
                .foregroundStyle(tint)
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func heroActionsRow(accent: Color) -> some View {
        HStack(spacing: 8) {
            Button {
                showAddSheet = true
            } label: {
                Label("Add Repo", systemImage: "plus")
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(store.selectedTheme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                Task {
                    await store.directRepos.refreshAllReposAndScripts()
                    store.showToast("Refreshed add-on sources")
                }
            } label: {
                HStack(spacing: 5) {
                    if store.directRepos.isRefreshing {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text("Refresh")
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(accent.opacity(0.16), in: Capsule())
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(store.directRepos.repos.isEmpty || store.directRepos.isRefreshing)

            Button {
                if allModules.count == 1, let first = allModules.first {
                    browsingModule = first
                } else {
                    showQuickBrowsePicker = true
                }
            } label: {
                Label("Browse", systemImage: "square.grid.2x2")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .disabled(allModules.isEmpty)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            Spacer()
        }
        .padding(12)
        .komaEditorialCard(cornerRadius: 14)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(store.selectedTheme.accentColor)
            Text("No Repos Added Yet")
                .font(.headline.weight(.bold))
            Text("Add a source repo to unlock on-device browsing, site categories, and streaming without a laptop.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showAddSheet = true
            } label: {
                Label("Add Your First Repo", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(store.selectedTheme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .komaEditorialCard(cornerRadius: 20)
    }

    private var reposListSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(store.directRepos.repos) { repo in
                repoCard(repo)
            }
        }
    }

    private func repoCard(_ repo: DirectRepoRecord) -> some View {
        let accent: Color = store.selectedTheme.accentColor
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(String(repo.name.prefix(1)).uppercased())
                    .font(.headline.weight(.black))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.name)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    Text("\(repo.modules.count) source\(repo.modules.count == 1 ? "" : "s")")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                repoOverflowMenu(repo)
            }

            VStack(spacing: 8) {
                ForEach(repo.modules) { mod in
                    moduleCardRow(mod, accent: accent)
                }
            }
        }
        .padding(14)
        .komaEditorialCard(cornerRadius: 18)
    }

    private func repoOverflowMenu(_ repo: DirectRepoRecord) -> some View {
        Menu {
            Button {
                UIPasteboard.general.string = repo.url
                store.showToast("Copied repo link")
            } label: {
                Label("Copy Repo URL", systemImage: "doc.on.doc")
            }
            Button {
                Task {
                    await store.directRepos.refreshAllReposAndScripts()
                    store.showToast("Refreshed \(repo.name)")
                }
            } label: {
                Label("Refresh Repo", systemImage: "arrow.clockwise")
            }
            Divider()
            Button(role: .destructive) {
                repoPendingDeletion = repo
            } label: {
                Label("Delete Repo", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private func moduleCardRow(_ mod: DirectSourceModule, accent: Color) -> some View {
        let isEnabled: Bool = store.directRepos.isModuleEnabled(mod.id)
        let typeLabel: String = mod.mediaType == .anime ? "Anime" : "Manga"
        let typeColor: Color = mod.mediaType == .anime ? .cyan : .purple
        let isAdult: Bool = KomaPCBridgeService.isLikelyAdultSource(name: mod.name, id: mod.id, isNsfwFlag: mod.isNsfw)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(mod.name)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    tinyPill(typeLabel, color: typeColor)
                    if mod.supportsDub {
                        tinyPill("SUB/DUB", color: accent)
                    }
                    if isAdult {
                        tinyPill("18+", color: .red)
                    }
                    Text("v\(mod.version)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 6)

            Button {
                browsingModule = mod
            } label: {
                Text("Browse")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accent.opacity(0.16), in: Capsule())
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { isEnabled },
                set: { next in
                    store.directRepos.setModuleEnabled(mod.id, enabled: next)
                    store.scheduleCloudSyncPush()
                }
            ))
            .labelsHidden()
            .tint(accent)

            moduleMenu(mod)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func moduleMenu(_ mod: DirectSourceModule) -> some View {
        Menu {
            Button {
                browsingModule = mod
            } label: {
                Label("Browse Categories", systemImage: "square.grid.2x2")
            }
            Button {
                testingModule = mod
            } label: {
                Label("Test Source", systemImage: "bolt.horizontal.circle")
            }
            Button {
                UIPasteboard.general.string = mod.scriptURL
                store.showToast("Copied module link")
            } label: {
                Label("Copy Link", systemImage: "doc.on.doc")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 28)
        }
    }

    private func tinyPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .heavy))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }
}

// MARK: - Unified Themed Add-Repo Sheet

struct DirectRepoAddSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var urlInput = ""
    @State private var isAdding = false
    @State private var feedbackMessage: String? = nil
    @State private var feedbackIsError = false

    private var hasDefaultRepo: Bool {
        store.directRepos.repos.contains {
            $0.url.caseInsensitiveCompare(DirectRepoService.defaultKomaRepoURL) == .orderedSame
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(imageURL: nil, accentHex: nil)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        addURLCard
                        if !hasDefaultRepo {
                            presetCard
                        }
                        if let feedbackMessage {
                            feedbackBanner(feedbackMessage, isError: feedbackIsError)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Add Source Repo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var addURLCard: some View {
        let trimmed = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Paste Repo Link")
                .font(.subheadline.weight(.bold))
            TextField("https://example.com/index.json", text: $urlInput)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(12)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                Task { await addRepo(trimmed) }
            } label: {
                HStack(spacing: 8) {
                    if isAdding {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "plus.circle.fill")
                    }
                    Text(isAdding ? "Adding Repo..." : "Add Repo")
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(trimmed.isEmpty || isAdding)
        }
        .padding(16)
        .komaLiquidGlass(.elevatedCard, tint: store.selectedTheme.accentColor)
    }

    private var presetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Starter Pack", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("1-Tap")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(store.selectedTheme.accentColor)
            }
            Text("Adds the official starter collection with manga and anime support.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                Task { await addRepo(DirectRepoService.defaultKomaRepoURL) }
            } label: {
                Text("Add Koma Starter Repo")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(store.selectedTheme.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(store.selectedTheme.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(isAdding)
        }
        .padding(16)
        .komaEditorialCard(cornerRadius: 18)
    }

    private func feedbackBanner(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(12)
        .komaEditorialCard(cornerRadius: 14)
    }

    private func addRepo(_ raw: String) async {
        isAdding = true
        feedbackMessage = nil
        defer { isAdding = false }
        do {
            let record = try await store.directRepos.addRepo(urlString: raw)
            urlInput = ""
            feedbackIsError = false
            feedbackMessage = "Added \(record.name) with \(record.modules.count) source\(record.modules.count == 1 ? "" : "s")."
            store.scheduleCloudSyncPush()
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
    }
}

// MARK: - Website-Driven Direct Repo Browser & Dynamic Filter Sheet

struct DirectRepoBrowseSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let module: DirectSourceModule
    var initialCategory: DirectRepoCategory? = nil

    @State private var taxonomy: DirectRepoTaxonomy? = nil
    @State private var activeCategory: DirectRepoCategory? = nil
    @State private var selectedFilters: [String: Set<String>] = [:]
    @State private var items: [DirectMediaResult] = []
    @State private var currentPage = 1
    @State private var hasNextPage = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String? = nil
    @State private var showFilterSheet = false
    @State private var selectedRawNav: RawMediaNavigationTarget? = nil

    private var activeFilterCount: Int {
        selectedFilters.values.reduce(0) { $0 + $1.count }
    }

    private var gridColumns: [GridItem] {
        let count = KomaLayout.isPad ? 4 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(imageURL: nil, accentHex: nil)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        controlsBar
                        if let sections = taxonomy?.sections, !sections.isEmpty {
                            sectionsStrip(sections)
                        }
                        if isLoading && items.isEmpty {
                            ProgressView("Loading catalog...")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 50)
                        } else if let errorMessage, items.isEmpty {
                            browseErrorCard(errorMessage)
                        } else if items.isEmpty {
                            emptyBrowseCard
                        } else {
                            resultsGrid
                            if hasNextPage {
                                loadMoreButton
                            }
                        }
                    }
                    .padding(.vertical, 12)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle(module.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await loadTaxonomyAndFirstPage(forceRefresh: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                await loadTaxonomyAndFirstPage(forceRefresh: false)
            }
            .sheet(isPresented: $showFilterSheet) {
                if let groups = taxonomy?.filterGroups, !groups.isEmpty {
                    DirectRepoFilterSheet(
                        title: "\(module.name) Filters",
                        groups: groups,
                        selectedFilters: $selectedFilters
                    ) {
                        activeCategory = nil
                        Task { await loadPage(1, append: false) }
                    }
                    .environmentObject(store)
                }
            }
            .navigationDestination(item: $selectedRawNav) { nav in
                MediaDetailView(item: nav.item, pinnedRawSource: nav.pinnedSource)
                    .environmentObject(store)
            }
        }
    }

    private var controlsBar: some View {
        let accent: Color = store.selectedTheme.accentColor
        let hasFilters: Bool = !(taxonomy?.filterGroups.isEmpty ?? true)
        return HStack(spacing: 10) {
            if hasFilters {
                Button {
                    showFilterSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                            .font(.caption.weight(.bold))
                        Text(activeFilterCount > 0 ? "Filters (\(activeFilterCount))" : "Filters")
                            .font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        activeFilterCount > 0
                            ? AnyShapeStyle(store.selectedTheme.accentGradient)
                            : AnyShapeStyle(accent.opacity(0.16)),
                        in: Capsule()
                    )
                    .foregroundStyle(activeFilterCount > 0 ? .white : accent)
                }
                .buttonStyle(.plain)
            }

            if activeFilterCount > 0 {
                Button("Clear") {
                    selectedFilters.removeAll()
                    Task { await loadPage(1, append: false) }
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            }

            Spacer()

            if let cat = activeCategory {
                Text(cat.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
    }

    private func sectionsStrip(_ sections: [DirectRepoCategory]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sections) { sec in
                    sectionChip(sec)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func sectionChip(_ sec: DirectRepoCategory) -> some View {
        let isActive: Bool = activeCategory?.id == sec.id
        let bgStyle: AnyShapeStyle = isActive
            ? AnyShapeStyle(store.selectedTheme.accentGradient)
            : AnyShapeStyle(Color.primary.opacity(0.08))
        let fg: Color = isActive ? .white : .primary
        return Button {
            selectedFilters.removeAll()
            activeCategory = sec
            Task { await loadPage(1, append: false) }
        } label: {
            Text(sec.title)
                .font(.caption.weight(.bold))
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(bgStyle, in: Capsule())
                .foregroundStyle(fg)
        }
        .buttonStyle(.plain)
    }

    private var resultsGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
            ForEach(items) { entry in
                browseItemCard(entry)
            }
        }
        .padding(.horizontal, 16)
    }

    private func browseItemCard(_ entry: DirectMediaResult) -> some View {
        let kind: RawSourceMediaKind = module.mediaType == .anime ? .anime : .manga
        let isAdult: Bool = KomaPCBridgeService.isLikelyAdultSource(name: module.name, id: module.id, isNsfwFlag: module.isNsfw)
        return Button {
            let raw = RawSourceResultItem(
                id: "komajs:\(module.id)::\(entry.id)",
                sourceDescriptorId: "komajs:\(module.id)",
                sourceName: module.name,
                backend: .komaJS,
                mediaKind: kind,
                title: entry.title,
                coverURL: entry.coverUrl,
                subtitle: entry.badge ?? module.name,
                isNsfw: isAdult,
                payload: .komaJS(module: module, result: entry)
            )
            selectedRawNav = raw.makeNavigationTarget(store: store)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    PosterImage(urlString: entry.coverUrl, cornerRadius: 12)
                        .aspectRatio(2 / 3, contentMode: .fill)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if let badge = entry.badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(6)
                    }
                }
                Text(entry.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var loadMoreButton: some View {
        Button {
            Task { await loadPage(currentPage + 1, append: true) }
        } label: {
            HStack(spacing: 8) {
                if isLoadingMore {
                    ProgressView().scaleEffect(0.8)
                }
                Text(isLoadingMore ? "Loading..." : "Load More")
                    .font(.subheadline.weight(.bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(store.selectedTheme.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(store.selectedTheme.accentColor)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .disabled(isLoadingMore)
    }

    private func browseErrorCard(_ msg: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(msg)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .komaEditorialCard(cornerRadius: 16)
        .padding(.horizontal, 16)
    }

    private var emptyBrowseCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.grid.2x2")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("No items found for this filter")
                .font(.subheadline.weight(.semibold))
            Text("Try choosing another section or genre above.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .komaEditorialCard(cornerRadius: 16)
        .padding(.horizontal, 16)
    }

    private func loadTaxonomyAndFirstPage(forceRefresh: Bool) async {
        isLoading = true
        errorMessage = nil
        let loadedTax = await DirectRepoTaxonomyService.shared.loadTaxonomy(
            for: module,
            runtime: store.jsRuntime,
            forceRefresh: forceRefresh
        )
        taxonomy = loadedTax
        if activeCategory == nil {
            activeCategory = initialCategory ?? loadedTax.sections.first
        }
        await loadPage(1, append: false)
    }

    private func loadPage(_ page: Int, append: Bool) async {
        if append {
            isLoadingMore = true
        } else {
            isLoading = true
            errorMessage = nil
        }
        defer {
            isLoading = false
            isLoadingMore = false
        }
        do {
            let result = try await DirectRepoTaxonomyService.shared.browse(
                module: module,
                category: activeCategory,
                selectedFilters: selectedFilters,
                page: page,
                runtime: store.jsRuntime
            )
            currentPage = page
            hasNextPage = result.hasNextPage
            if append {
                let seen = Set(items.map(\.id))
                let uniqueNew = result.items.filter { !seen.contains($0.id) }
                items.append(contentsOf: uniqueNew)
            } else {
                items = result.items
            }
        } catch {
            if !append {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct DirectRepoFilterSheet: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    let title: String
    let groups: [DirectRepoFilterGroup]
    @Binding var selectedFilters: [String: Set<String>]
    let onApply: () -> Void

    @State private var filterSearch = ""

    private var chipColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 110), spacing: 8)]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientGlassBackground(imageURL: nil, accentHex: nil)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(groups) { group in
                            filterGroupCard(group)
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 80)
                }
            }
            .searchable(text: $filterSearch, prompt: "Search genres or options...")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear All", role: .destructive) {
                        selectedFilters.removeAll()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Apply") {
                        onApply()
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func filterGroupCard(_ group: DirectRepoFilterGroup) -> some View {
        let q = filterSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visibleOptions = q.isEmpty
            ? group.options
            : group.options.filter { $0.title.lowercased().contains(q) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(group.title)
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text(group.selectionMode == .single ? "Pick one" : "Multi-select")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if visibleOptions.isEmpty {
                Text("No options match \"\(filterSearch)\".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: chipColumns, spacing: 8) {
                    ForEach(visibleOptions) { option in
                        optionChip(option, group: group)
                    }
                }
            }
        }
        .padding(14)
        .komaEditorialCard(cornerRadius: 16)
    }

    private func optionChip(_ option: DirectRepoFilterOption, group: DirectRepoFilterGroup) -> some View {
        let currentSet = selectedFilters[group.id] ?? []
        let active: Bool = currentSet.contains(option.value)
        let bgStyle: AnyShapeStyle = active
            ? AnyShapeStyle(store.selectedTheme.accentGradient)
            : AnyShapeStyle(Color.primary.opacity(0.07))
        let fg: Color = active ? .white : .primary

        return Button {
            var updated = selectedFilters[group.id] ?? []
            if active {
                updated.remove(option.value)
            } else if group.selectionMode == .single {
                updated = [option.value]
            } else {
                updated.insert(option.value)
            }
            if updated.isEmpty {
                selectedFilters.removeValue(forKey: group.id)
            } else {
                selectedFilters[group.id] = updated
            }
        } label: {
            Text(option.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(bgStyle, in: Capsule())
                .foregroundStyle(fg)
        }
        .buttonStyle(.plain)
    }
}
