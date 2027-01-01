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

    @State private var selectedPCNav: RawMediaNavigationTarget? = nil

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
            .navigationDestination(item: $selectedPCNav) { nav in
                MediaDetailView(item: nav.item, pinnedRawSource: nav.pinnedSource)
                    .environmentObject(store)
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
        let src = filteredSources.first(where: { $0.id == media.sourceId })
            ?? PCBridgeSource(id: media.sourceId, name: media.sourceId, lang: "en", kind: selectedKind, isNsfw: false)
        let kind: RawSourceMediaKind = selectedKind == "anime" ? .anime : .manga
        let thumb = media.thumbnailUrl.flatMap { bridge.proxiedURL(pathOrURL: $0)?.absoluteString }
        let raw = RawSourceResultItem(
            id: "pcbridge:\(src.id)::\(media.url)",
            sourceDescriptorId: "pcbridge:\(src.id)",
            sourceName: src.name,
            backend: .pcBridge,
            mediaKind: kind,
            title: media.title,
            coverURL: thumb,
            subtitle: "PC · \(src.name)",
            isNsfw: src.isNsfw ?? false,
            payload: .pcBridge(source: src, media: media)
        )
        selectedPCNav = raw.makeNavigationTarget(store: store)
    }
}
