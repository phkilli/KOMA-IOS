import SwiftUI

struct DownloadsAndCommuteView: View {
    @EnvironmentObject var store: KomaStore
    @State private var bgDownloads = BackgroundDownloadManager.shared
    @State private var cacheEngine = KomaCacheEngine.shared
    @State private var showEpisodeDownloads = false
    @State private var showMangaDownloads = false
    @State private var showScrapbook = false
    @State private var commuteMessage: String? = nil

    private var breakdown: KomaStorageBreakdown {
        cacheEngine.storageBreakdown(store: store)
    }

    var body: some View {
        List {
            // Commute Pack & Background Status Hero
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Commute Pack", systemImage: "tram.fill")
                            .font(.headline.weight(.bold))
                        Spacer()
                        HStack(spacing: 5) {
                            Circle()
                                .fill(bgDownloads.isOnline ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(bgDownloads.hasActiveOrQueuedTransfers ? "Active" : (bgDownloads.isOnWiFi ? "Wi-Fi Ready" : "Cellular"))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("Queues the next \(cacheEngine.commuteAnimeCount) unwatched episodes and \(cacheEngine.commuteMangaCount) unread chapters into offline storage.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        Task {
                            let result = await cacheEngine.buildCommutePack(store: store)
                            commuteMessage = result
                            store.showToast(result)
                        }
                    } label: {
                        HStack {
                            if cacheEngine.isBuildingCommutePack {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "bolt.fill")
                            }
                            Text(cacheEngine.isBuildingCommutePack ? "Building Commute Pack..." : "Build Commute Pack")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(store.selectedTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(cacheEngine.isBuildingCommutePack || store.isEffectivelyOffline)

                    if let commuteMessage {
                        Text(commuteMessage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            // Granular Storage Breakdown Bar
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Total Local Storage")
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        Text(EpisodeCacheManager.formatBytes(breakdown.totalBytes))
                            .font(.subheadline.weight(.heavy).monospacedDigit())
                    }

                    GeometryReader { geo in
                        let total = max(Double(breakdown.totalBytes), 1)
                        let w = max(geo.size.width, 1)
                        HStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.cyan)
                                .frame(width: max(breakdown.offlineAnimeBytes > 0 ? 6 : 0, w * Double(breakdown.offlineAnimeBytes) / total))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.purple)
                                .frame(width: max(breakdown.offlineMangaBytes > 0 ? 6 : 0, w * Double(breakdown.offlineMangaBytes) / total))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.orange)
                                .frame(width: max(breakdown.imageAndPageCacheBytes > 0 ? 6 : 0, w * Double(breakdown.imageAndPageCacheBytes) / total))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.pink)
                                .frame(width: max(breakdown.scrapbookBytes > 0 ? 6 : 0, w * Double(breakdown.scrapbookBytes) / total))
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(height: 10)
                    .background(Color.secondary.opacity(0.16), in: Capsule())

                    storageRow(color: .cyan, label: "Offline Anime", bytes: breakdown.offlineAnimeBytes) {
                        store.episodeCache.clearAutoCache()
                        store.showToast("Cleared auto-cached anime")
                    }
                    storageRow(color: .purple, label: "Offline Manga", bytes: breakdown.offlineMangaBytes) {
                        store.offlineChapters.deleteAllDownloads()
                        store.showToast("Cleared offline manga chapters")
                    }
                    storageRow(color: .orange, label: "Image & Page Cache", bytes: breakdown.imageAndPageCacheBytes) {
                        ImageCacheManager.shared.clearCache()
                        cacheEngine.clearPageAndMetaCache()
                        store.showToast("Cleared image & page cache")
                    }
                    storageRow(color: .pink, label: "Panel Scrapbook", bytes: breakdown.scrapbookBytes) {
                        KomaUserVaultStore.shared.clearAllScrapbook()
                        store.showToast("Cleared Panel Scrapbook")
                    }

                    if cacheEngine.totalBytesFreedByAutoPurge > 0 {
                        LabeledContent("Freed by Auto Cleanup") {
                            Text(EpisodeCacheManager.formatBytes(cacheEngine.totalBytesFreedByAutoPurge))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.green)
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Storage Breakdown")
            }

            // Active Background Transfers Queue
            if !bgDownloads.transfers.isEmpty || !store.episodeCache.activeDownloads.isEmpty {
                Section("Active & Background Queue") {
                    ForEach(bgDownloads.transfers) { transfer in
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .stroke(Color.secondary.opacity(0.2), lineWidth: 3)
                                Circle()
                                    .trim(from: 0, to: transfer.progress)
                                    .stroke(store.selectedTheme.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                Text("\(Int(transfer.progress * 100))%")
                                    .font(.system(size: 8, weight: .bold).monospacedDigit())
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(transfer.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(transfer.subtitle)
                                    if transfer.speedBytesPerSecond > 10_000 {
                                        Text(String(format: "· %.1f MB/s", transfer.speedBytesPerSecond / 1_048_576.0))
                                    }
                                }
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if transfer.status == .downloading {
                                Button { bgDownloads.pauseTransfer(id: transfer.id) } label: {
                                    Image(systemName: "pause.circle.fill")
                                }
                                .buttonStyle(.borderless)
                            } else if transfer.status == .paused || transfer.status == .failed {
                                Button { bgDownloads.resumeTransfer(id: transfer.id) } label: {
                                    Image(systemName: "play.circle.fill")
                                }
                                .buttonStyle(.borderless)
                            }

                            Button(role: .destructive) {
                                bgDownloads.cancelTransfer(id: transfer.id)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    ForEach(Array(store.episodeCache.activeDownloads.values), id: \.id) { prog in
                        HStack(spacing: 12) {
                            ProgressView(value: prog.fraction)
                                .frame(width: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(prog.animeTitle) · Ep. \(prog.episodeNumber)")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(prog.statusLabel)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                store.episodeCache.cancelDownload(id: prog.id)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            // Quick Managers
            Section("Offline Libraries & Tools") {
                Button { showEpisodeDownloads = true } label: {
                    HStack {
                        Label("Downloaded Anime Episodes", systemImage: "play.rectangle.fill")
                        Spacer()
                        Text("\(store.episodeCache.pinnedDownloads.count) ep")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Button { showMangaDownloads = true } label: {
                    HStack {
                        Label("Offline Manga Chapters", systemImage: "book.closed.fill")
                        Spacer()
                        Text("\(store.offlineChapters.downloadedChapters.count) ch")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Button { showScrapbook = true } label: {
                    HStack {
                        Label("Panel Scrapbook & Markup", systemImage: "photo.on.rectangle.angled")
                        Spacer()
                        Text("\(KomaUserVaultStore.shared.scrapbookClips.count) clips")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Downloads")
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: KomaLayout.isPad ? 24 : 118)
        }
        .sheet(isPresented: $showEpisodeDownloads) {
            EpisodeDownloadsManagerSheet().environmentObject(store)
        }
        .sheet(isPresented: $showMangaDownloads) {
            DownloadsSheet().environmentObject(store)
        }
        .sheet(isPresented: $showScrapbook) {
            PanelScrapbookView().environmentObject(store)
        }
    }

    private func storageRow(color: Color, label: String, bytes: Int64, onClear: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption)
            Spacer()
            Text(EpisodeCacheManager.formatBytes(bytes))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if bytes > 0 {
                Button("Clear", role: .destructive, action: onClear)
                    .font(.caption2.weight(.bold))
                    .buttonStyle(.borderless)
            }
        }
    }
}
