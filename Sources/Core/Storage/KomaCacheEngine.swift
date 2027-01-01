import Foundation
import Observation
import UIKit

enum KomaDiskCacheCapOption: Int, CaseIterable, Identifiable, Sendable {
    case mb500 = 500
    case gb1 = 1024
    case gb2 = 2048
    case gb5 = 5120
    case gb10 = 10240

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .mb500: return "500 MB"
        case .gb1: return "1 GB"
        case .gb2: return "2 GB"
        case .gb5: return "5 GB"
        case .gb10: return "10 GB"
        }
    }

    var maxBytes: Int64 {
        Int64(rawValue) * 1_048_576
    }
}

struct KomaStorageBreakdown: Sendable {
    let offlineAnimeBytes: Int64
    let offlineMangaBytes: Int64
    let imageAndPageCacheBytes: Int64
    let scrapbookBytes: Int64

    var totalBytes: Int64 {
        max(1, offlineAnimeBytes + offlineMangaBytes + imageAndPageCacheBytes + scrapbookBytes)
    }
}

@MainActor
@Observable
final class KomaCacheEngine {
    static let shared = KomaCacheEngine()

    var diskCacheCapMB: Int {
        didSet {
            UserDefaults.standard.set(diskCacheCapMB, forKey: "koma_cache_engine_cap_mb")
            enforceDiskLRULimit()
        }
    }

    var mangaPrefetchChapterDepth: Int {
        didSet { UserDefaults.standard.set(min(max(mangaPrefetchChapterDepth, 0), 2), forKey: "koma_cache_manga_prefetch_depth") }
    }

    var commuteAnimeCount: Int {
        didSet { UserDefaults.standard.set(min(max(commuteAnimeCount, 1), 10), forKey: "koma_commute_anime_count") }
    }

    var commuteMangaCount: Int {
        didSet { UserDefaults.standard.set(min(max(commuteMangaCount, 1), 30), forKey: "koma_commute_manga_count") }
    }

    var autoPurgeAt90Percent: Bool {
        didSet { UserDefaults.standard.set(autoPurgeAt90Percent, forKey: "koma_cache_autopurge_90") }
    }

    private(set) var totalBytesFreedByAutoPurge: Int64 = 0
    private(set) var pinnedEpisodeIds: Set<String> = []
    private(set) var isBuildingCommutePack: Bool = false

    @ObservationIgnored private let memoryCache = NSCache<NSString, NSData>()
    @ObservationIgnored private let offlineCacheRoot: URL
    @ObservationIgnored private let diskLRURoot: URL
    @ObservationIgnored private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        let d = UserDefaults.standard
        let savedCap = d.integer(forKey: "koma_cache_engine_cap_mb")
        self.diskCacheCapMB = savedCap > 0 ? savedCap : KomaDiskCacheCapOption.gb2.rawValue
        let savedPrefetch = d.object(forKey: "koma_cache_manga_prefetch_depth") == nil ? 2 : d.integer(forKey: "koma_cache_manga_prefetch_depth")
        self.mangaPrefetchChapterDepth = min(max(savedPrefetch, 0), 2)
        let savedAnime = d.integer(forKey: "koma_commute_anime_count")
        self.commuteAnimeCount = savedAnime > 0 ? savedAnime : 3
        let savedManga = d.integer(forKey: "koma_commute_manga_count")
        self.commuteMangaCount = savedManga > 0 ? savedManga : 15
        if d.object(forKey: "koma_cache_autopurge_90") == nil {
            self.autoPurgeAt90Percent = true
        } else {
            self.autoPurgeAt90Percent = d.bool(forKey: "koma_cache_autopurge_90")
        }
        self.totalBytesFreedByAutoPurge = Int64(d.integer(forKey: "koma_cache_freed_bytes"))
        self.pinnedEpisodeIds = Set(d.stringArray(forKey: "koma_cache_pinned_ep_ids") ?? [])

        self.memoryCache.countLimit = 120
        self.memoryCache.totalCostLimit = 48 * 1_048_576

        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        var offlineRoot = appSupport.appendingPathComponent("KomaOfflineCache", isDirectory: true)
        var lruRoot = offlineRoot.appendingPathComponent("PageAndMetaLRU", isDirectory: true)
        try? fm.createDirectory(at: offlineRoot, withIntermediateDirectories: true)
        try? fm.createDirectory(at: lruRoot, withIntermediateDirectories: true)

        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? offlineRoot.setResourceValues(rv)
        try? lruRoot.setResourceValues(rv)

        self.offlineCacheRoot = offlineRoot
        self.diskLRURoot = lruRoot

        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.memoryCache.removeAllObjects()
            }
        }
    }

    // MARK: - Two-Tier Memory + Disk LRU Cache

    func cachedData(forKey key: String) -> Data? {
        let nsKey = key as NSString
        if let mem = memoryCache.object(forKey: nsKey) {
            return mem as Data
        }
        let file = diskFileURL(forKey: key)
        guard let data = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        memoryCache.setObject(data as NSData, forKey: nsKey, cost: data.count)
        return data
    }

    func storeData(_ data: Data, forKey key: String) {
        let nsKey = key as NSString
        memoryCache.setObject(data as NSData, forKey: nsKey, cost: data.count)
        let file = diskFileURL(forKey: key)
        try? data.write(to: file, options: [.atomic])
        enforceDiskLRULimit()
    }

    func clearPageAndMetaCache() {
        memoryCache.removeAllObjects()
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: diskLRURoot, includingPropertiesForKeys: nil) {
            for f in files {
                try? fm.removeItem(at: f)
            }
        }
    }

    var pageAndMetaCacheBytes: Int64 {
        directorySize(diskLRURoot)
    }

    func storageBreakdown(store: KomaStore) -> KomaStorageBreakdown {
        let animeBytes = store.episodeCache.autoCacheBytes + store.episodeCache.manualDownloadsBytes
        let mangaBytes = store.offlineChapters.totalStorageBytes
        let imageBytes = pageAndMetaCacheBytes + ImageCacheManager.shared.currentDiskCacheBytes()
        let scrapbookBytes = KomaUserVaultStore.shared.scrapbookTotalBytes
        return KomaStorageBreakdown(
            offlineAnimeBytes: animeBytes,
            offlineMangaBytes: mangaBytes,
            imageAndPageCacheBytes: imageBytes,
            scrapbookBytes: scrapbookBytes
        )
    }

    // MARK: - Per-Episode Pin & 90% Auto-Purge

    func isPinnedKeep(episodeKey: String) -> Bool {
        pinnedEpisodeIds.contains(episodeKey)
    }

    func togglePinKeep(episodeKey: String) {
        if pinnedEpisodeIds.contains(episodeKey) {
            pinnedEpisodeIds.remove(episodeKey)
        } else {
            pinnedEpisodeIds.insert(episodeKey)
        }
        UserDefaults.standard.set(Array(pinnedEpisodeIds), forKey: "koma_cache_pinned_ep_ids")
    }

    func handlePlaybackReached90Percent(episodeKey: String, store: KomaStore) {
        guard autoPurgeAt90Percent, !pinnedEpisodeIds.contains(episodeKey) else { return }
        if let rec = store.episodeCache.records[episodeKey] {
            let freed = rec.byteSize
            store.episodeCache.deleteCachedEpisode(id: episodeKey)
            totalBytesFreedByAutoPurge += freed
            UserDefaults.standard.set(Int(totalBytesFreedByAutoPurge), forKey: "koma_cache_freed_bytes")
        }
    }

    // MARK: - Smart Offline Commute Pack (Next N Unwatched Episodes + Next M Unread Chapters)

    func buildCommutePack(for singleItem: MediaItem? = nil, store: KomaStore) async -> String {
        guard !isBuildingCommutePack else { return "Commute Pack already building..." }
        isBuildingCommutePack = true
        defer { isBuildingCommutePack = false }

        var queuedEpisodes = 0
        var queuedChapters = 0

        let animeTargets: [MediaItem]
        let mangaTargets: [MediaItem]

        if let singleItem {
            animeTargets = singleItem.category == .anime ? [singleItem] : []
            mangaTargets = singleItem.category == .manga ? [singleItem] : []
        } else {
            animeTargets = Array(store.library.filter { $0.category == .anime && $0.status == .current }.prefix(3))
            mangaTargets = Array(store.library.filter { $0.category == .manga && $0.status == .current }.prefix(2))
        }

        for anime in animeTargets {
            let startEp = max(1, anime.progress + 1)
            let maxEp = anime.totalCount ?? (startEp + commuteAnimeCount - 1)
            let upper = min(maxEp, startEp + commuteAnimeCount - 1)
            guard upper >= startEp else { continue }
            let preferDub = store.watchHistory.record(for: anime.anilistId)?.prefersDub ?? store.seanimePreferDub
            let provider = store.sourceMappings.animeMapping(for: anime)?.providerId ?? ""
            let directMod = store.directRepos.module(byId: provider)
            let resolver = store.makeEpisodeStreamResolver(
                for: anime,
                preferredProvider: provider,
                isDub: preferDub,
                directModule: directMod
            )
            for ep in startEp...upper {
                if store.episodeCache.downloadEpisodeManually(
                    item: anime,
                    episodeNumber: ep,
                    episodeTitle: "Episode \(ep)",
                    isDub: preferDub,
                    streamResolver: resolver
                ) {
                    queuedEpisodes += 1
                }
            }
        }

        for manga in mangaTargets {
            if let pinned = store.sourceMappings.mangaMapping(for: manga),
               store.suwayomiConfig.isConfigured {
                if let chapters = try? await store.suwayomi.fetchChapters(config: store.suwayomiConfig, mangaId: pinned.suwayomiMangaId) {
                    let unread = chapters
                        .filter { !$0.isRead && Int(floor($0.chapterNumber)) > manga.progress }
                        .sorted { $0.chapterNumber < $1.chapterNumber }
                        .prefix(commuteMangaCount)
                    for ch in unread {
                        if !store.offlineChapters.isDownloaded(suwayomiChapterId: ch.id) {
                            await store.downloadChapter(item: manga, suwayomiMangaId: pinned.suwayomiMangaId, chapter: ch)
                            queuedChapters += 1
                        }
                    }
                }
            }
        }

        if queuedEpisodes == 0 && queuedChapters == 0 {
            return "Commute Pack: all active episodes & chapters are already cached or need a configured source."
        }
        return "Commute Pack queued \(queuedEpisodes) ep · \(queuedChapters) ch"
    }

    // MARK: - Disk Utilities

    private func diskFileURL(forKey key: String) -> URL {
        var hash: UInt64 = 14695981039346656037
        for b in key.utf8 {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return diskLRURoot.appendingPathComponent("\(String(hash, radix: 16)).cache")
    }

    private func enforceDiskLRULimit() {
        let capBytes = Int64(max(100, diskCacheCapMB)) * 1_048_576
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: diskLRURoot,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }

        struct Entry { let url: URL; let size: Int64; let date: Date }
        var entries: [Entry] = urls.compactMap { url in
            guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return Entry(url: url, size: Int64(vals.fileSize ?? 0), date: vals.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > capBytes else { return }

        entries.sort { $0.date < $1.date }
        for e in entries {
            guard total > capBytes else { break }
            try? fm.removeItem(at: e.url)
            total -= e.size
        }
    }

    private func directorySize(_ dir: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var sum: Int64 = 0
        for case let url as URL in enumerator {
            sum += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return sum
    }
}
