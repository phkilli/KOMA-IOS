import SwiftUI

struct StorageManagerView: View {
    @EnvironmentObject var store: KomaStore
    @Environment(\.dismiss) private var dismiss

    @State private var imageCacheBytesLabel: String = "0 MB"

    private var cachedAnimeSeries: [(anilistId: Int, animeTitle: String, coverURL: String?, bannerURL: String?, episodes: [CachedEpisodeRecord])] {
        store.episodeCache.groupedAllCachedEpisodes(showNSFW: store.showNSFWContent)
    }

    private var offlineMangaSeries: [(mediaItemId: String, title: String, chapters: [DownloadedChapterRecord], totalBytes: Int64)] {
        store.offlineChapters.groupedDownloadedSeries()
    }

    private var totalMediaBytes: Int64 {
        store.episodeCache.autoCacheBytes
            + store.episodeCache.manualDownloadsBytes
            + store.offlineChapters.totalStorageBytes
    }

    var body: some View {
        NavigationStack {
            List {
                summarySection
                controlsSection
                cachedAnimeSection
                offlineMangaSection
            }
            .navigationTitle("Storage & Cache")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                imageCacheBytesLabel = ImageCacheManager.shared.formattedCacheSize()
            }
        }
    }

    private var summarySection: some View {
        Section("Overview") {
            LabeledContent("Total Offline Media") {
                Text(EpisodeCacheManager.formatBytes(totalMediaBytes))
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
            LabeledContent("Cached Anime (Auto)") {
                Text(store.episodeCache.formattedAutoCacheSize)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Downloaded Anime (Pinned)") {
                Text(store.episodeCache.formattedManualDownloadsSize)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Offline Manga Chapters") {
                Text(store.offlineChapters.formattedTotalSize)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Image Cache") {
                Text(imageCacheBytesLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var controlsSection: some View {
        Section {
            Picker(
                "Auto-Cap Limit",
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

            Button {
                let removed = store.episodeCache.clearWatchedEpisodes(watchHistory: store.watchHistory)
                if removed > 0 {
                    store.showToast("Cleared \(removed) watched episode\(removed == 1 ? "" : "s")")
                } else {
                    store.showToast("No watched cached episodes found")
                }
            } label: {
                Label("Clear Watched Episodes", systemImage: "checkmark.circle.badge.xmark")
            }

            if store.episodeCache.autoCacheBytes > 0 {
                Button(role: .destructive) {
                    store.episodeCache.clearAutoCache()
                    store.showToast("Cleared auto-cached episodes")
                } label: {
                    Label("Clear Auto-Cache", systemImage: "bolt.slash")
                }
            }

            Button {
                ImageCacheManager.shared.clearCache()
                imageCacheBytesLabel = ImageCacheManager.shared.formattedCacheSize()
                store.showToast("Cleared image cache")
            } label: {
                Label("Clear Image Cache", systemImage: "photo.stack")
            }
        } header: {
            Text("Cache Controls")
        } footer: {
            Text("When Auto-Cache exceeds the selected cap, the oldest non-pinned episodes are removed automatically.")
        }
    }

    private var cachedAnimeSection: some View {
        Section("Cached Anime by Series") {
            if cachedAnimeSeries.isEmpty {
                Text("No cached or downloaded anime episodes.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(cachedAnimeSeries, id: \.anilistId) { group in
                    let totalBytes = group.episodes.reduce(Int64(0)) { $0 + $1.byteSize }
                    HStack(spacing: 12) {
                        PosterImage(urlString: group.coverURL, cornerRadius: 8)
                            .frame(width: 40, height: 56)
                            .clipped()

                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.animeTitle)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                            Text("\(group.episodes.count) ep · \(EpisodeCacheManager.formatBytes(totalBytes))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button(role: .destructive) {
                            store.episodeCache.deleteAllCachedEpisodes(for: group.anilistId)
                            store.showToast("Deleted cached episodes for \(group.animeTitle)")
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            store.episodeCache.deleteAllCachedEpisodes(for: group.anilistId)
                            store.showToast("Deleted cached episodes for \(group.animeTitle)")
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private var offlineMangaSection: some View {
        Section("Offline Manga by Series") {
            if offlineMangaSeries.isEmpty {
                Text("No offline manga chapters downloaded.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(offlineMangaSeries, id: \.mediaItemId) { group in
                    HStack(spacing: 12) {
                        Image(systemName: "book.closed.fill")
                            .font(.title3)
                            .foregroundStyle(store.selectedTheme.accentColor)
                            .frame(width: 40, height: 56)
                            .background(store.selectedTheme.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                            Text("\(group.chapters.count) ch · \(ByteCountFormatter.string(fromByteCount: group.totalBytes, countStyle: .file))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button(role: .destructive) {
                            store.offlineChapters.deleteAllChapters(for: group.mediaItemId)
                            store.showToast("Deleted offline chapters for \(group.title)")
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            store.offlineChapters.deleteAllChapters(for: group.mediaItemId)
                            store.showToast("Deleted offline chapters for \(group.title)")
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }
}
