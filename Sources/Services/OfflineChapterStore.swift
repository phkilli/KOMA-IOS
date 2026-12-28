import Foundation
import SwiftUI

struct DownloadedChapterRecord: Codable, Identifiable, Hashable {
    let id: String // folderName
    let folderName: String
    let mediaItemId: String
    let anilistId: Int?
    let mangaTitle: String
    let coverURL: String?
    let mangaSubTypeRaw: String
    let suwayomiMangaId: Int
    let suwayomiChapterId: Int
    let chapterNumber: Double
    let chapterName: String
    let pageFilenames: [String]
    let totalBytes: Int64
    let downloadedAt: Date
    var isRead: Bool
    var needsAniListSync: Bool
    var needsSuwayomiSync: Bool

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    var formattedChapterNumber: String {
        if chapterNumber.rounded() == chapterNumber {
            return String(Int(chapterNumber))
        }
        return String(format: "%.1f", chapterNumber)
    }

    var asSuwayomiChapter: SuwayomiChapter {
        SuwayomiChapter(
            id: suwayomiChapterId,
            mangaId: suwayomiMangaId,
            name: chapterName,
            chapterNumber: chapterNumber,
            isRead: isRead,
            isDownloaded: true,
            pageCount: pageFilenames.count,
            scanlator: nil,
            uploadDate: nil,
            lastPageRead: 0
        )
    }
}

struct PendingOfflineSync: Codable, Identifiable, Hashable {
    let id: String
    let mediaItemId: String
    let anilistId: Int?
    let mangaTitle: String
    var chapterNumber: Int
    var suwayomiChapterId: Int?
    var needsAniListSync: Bool
    var needsSuwayomiSync: Bool
    var createdAt: Date
}

struct OfflineChaptersManifest: Codable {
    var chapters: [DownloadedChapterRecord]
    var pendingSyncs: [PendingOfflineSync]
}

struct ChapterDownloadProgress: Equatable {
    let chapterId: Int
    var completedPages: Int
    var totalPages: Int

    var fraction: Double {
        guard totalPages > 0 else { return 0 }
        return min(max(Double(completedPages) / Double(totalPages), 0), 1)
    }
}

@MainActor
final class OfflineChapterStore: ObservableObject {
    @Published private(set) var downloadedChapters: [DownloadedChapterRecord] = []
    @Published private(set) var pendingSyncs: [PendingOfflineSync] = []
    @Published private(set) var activeDownloads: [Int: ChapterDownloadProgress] = [:]

    private let fileManager = FileManager.default
    private let rootDirectory: URL
    private let manifestURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = appSupport.appendingPathComponent("KomaChapters", isDirectory: true)
        self.rootDirectory = root
        self.manifestURL = root.appendingPathComponent("manifest.json")

        ensureDirectoryExcludedFromBackup(root)
        loadManifest()
    }

    var totalStorageBytes: Int64 {
        downloadedChapters.reduce(0) { $0 + $1.totalBytes }
    }

    func groupedDownloadedSeries() -> [(mediaItemId: String, title: String, chapters: [DownloadedChapterRecord], totalBytes: Int64)] {
        let grouped = Dictionary(grouping: downloadedChapters, by: \.mediaItemId)
        return grouped.map { (itemId, list) in
            let sorted = list.sorted { $0.chapterNumber < $1.chapterNumber }
            let total = sorted.reduce(Int64(0)) { $0 + $1.totalBytes }
            return (
                mediaItemId: itemId,
                title: sorted.first?.mangaTitle ?? "Manga",
                chapters: sorted,
                totalBytes: total
            )
        }
        .sorted { $0.totalBytes > $1.totalBytes }
    }

    func deleteAllChapters(for mediaItemId: String) {
        deleteAllForManga(mediaItemId: mediaItemId)
    }

    var formattedTotalSize: String {
        ByteCountFormatter.string(fromByteCount: totalStorageBytes, countStyle: .file)
    }

    var pendingSyncCount: Int {
        pendingSyncs.count
    }

    func isDownloaded(suwayomiChapterId: Int) -> Bool {
        downloadedChapters.contains { $0.suwayomiChapterId == suwayomiChapterId }
    }

    func record(for suwayomiChapterId: Int) -> DownloadedChapterRecord? {
        downloadedChapters.first { $0.suwayomiChapterId == suwayomiChapterId }
    }

    func chapters(for mediaItemId: String) -> [DownloadedChapterRecord] {
        downloadedChapters
            .filter { $0.mediaItemId == mediaItemId }
            .sorted {
                if $0.chapterNumber != $1.chapterNumber {
                    return $0.chapterNumber > $1.chapterNumber
                }
                return $0.suwayomiChapterId > $1.suwayomiChapterId
            }
    }

    func localPageURLs(for record: DownloadedChapterRecord) -> [URL]? {
        let folderURL = rootDirectory.appendingPathComponent(record.folderName, isDirectory: true)
        let urls = record.pageFilenames.map { folderURL.appendingPathComponent($0) }
        guard !urls.isEmpty, urls.allSatisfy({ fileManager.fileExists(atPath: $0.path) }) else {
            return nil
        }
        return urls
    }

    func localPageURLs(suwayomiChapterId: Int) -> [URL]? {
        guard let rec = record(for: suwayomiChapterId) else { return nil }
        return localPageURLs(for: rec)
    }

    func downloadChapter(
        item: MediaItem,
        suwayomiMangaId: Int,
        chapter: SuwayomiChapter,
        service: SuwayomiService,
        config: SuwayomiConfig
    ) async throws -> DownloadedChapterRecord {
        let pageURLStrings = try await service.fetchChapterPages(config: config, chapterId: chapter.id)
        let folderName = "\(suwayomiMangaId)-\(chapter.sanitizedFolderNumber)"
        let chapterDir = rootDirectory.appendingPathComponent(folderName, isDirectory: true)

        if fileManager.fileExists(atPath: chapterDir.path) {
            try? fileManager.removeItem(at: chapterDir)
        }
        ensureDirectoryExcludedFromBackup(chapterDir)

        activeDownloads[chapter.id] = ChapterDownloadProgress(
            chapterId: chapter.id,
            completedPages: 0,
            totalPages: pageURLStrings.count
        )
        defer {
            activeDownloads.removeValue(forKey: chapter.id)
        }

        var savedFilenames: [String] = []
        var totalBytes: Int64 = 0

        for (index, urlStr) in pageURLStrings.enumerated() {
            try Task.checkCancellation()
            let data = try await service.downloadImageData(config: config, urlString: urlStr)
            let ext = sanitizedExtension(from: urlStr)
            let filename = String(format: "page_%03d.%@", index, ext)
            let fileURL = chapterDir.appendingPathComponent(filename)
            try data.write(to: fileURL, options: .atomic)
            savedFilenames.append(filename)
            totalBytes += Int64(data.count)

            activeDownloads[chapter.id] = ChapterDownloadProgress(
                chapterId: chapter.id,
                completedPages: index + 1,
                totalPages: pageURLStrings.count
            )
        }

        let record = DownloadedChapterRecord(
            id: folderName,
            folderName: folderName,
            mediaItemId: item.id,
            anilistId: item.anilistId,
            mangaTitle: item.title,
            coverURL: item.coverURL,
            mangaSubTypeRaw: item.mangaSubType.rawValue,
            suwayomiMangaId: suwayomiMangaId,
            suwayomiChapterId: chapter.id,
            chapterNumber: chapter.chapterNumber,
            chapterName: chapter.name,
            pageFilenames: savedFilenames,
            totalBytes: totalBytes,
            downloadedAt: Date(),
            isRead: chapter.isRead,
            needsAniListSync: false,
            needsSuwayomiSync: false
        )

        downloadedChapters.removeAll { $0.suwayomiChapterId == chapter.id || $0.folderName == folderName }
        downloadedChapters.insert(record, at: 0)
        saveManifest()
        return record
    }

    func downloadDirectChapter(
        item: MediaItem,
        module: DirectSourceModule,
        mangaId: String,
        chapter: DirectChapter,
        runtime: JSExtensionRuntime
    ) async throws -> DownloadedChapterRecord {
        let pages = try await runtime.getPages(module: module, chapterId: chapter.id)
        guard !pages.isEmpty else {
            throw JSExtensionError.invalidReturnValue("No pages returned for chapter \(chapter.formattedChapterNumber).", logs: [])
        }

        let safeManga = mangaId.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        let folderName = "direct-\(module.id)-\(safeManga)-\(chapter.sanitizedFolderNumber)"
        let chapterDir = rootDirectory.appendingPathComponent(folderName, isDirectory: true)

        if fileManager.fileExists(atPath: chapterDir.path) {
            try? fileManager.removeItem(at: chapterDir)
        }
        ensureDirectoryExcludedFromBackup(chapterDir)

        let chapterKey = chapter.stableNegativeIntId
        activeDownloads[chapterKey] = ChapterDownloadProgress(
            chapterId: chapterKey,
            completedPages: 0,
            totalPages: pages.count
        )
        defer {
            activeDownloads.removeValue(forKey: chapterKey)
        }

        var savedFilenames: [String] = []
        var totalBytes: Int64 = 0

        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            guard let pageURL = URL(string: page.url) else {
                throw DirectRepoError.invalidURL
            }
            var req = URLRequest(url: pageURL)
            req.timeoutInterval = 30
            for (k, v) in page.headers {
                req.setValue(v, forHTTPHeaderField: k)
            }

            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw DirectRepoError.httpError(http.statusCode)
            }
            guard !data.isEmpty else {
                throw JSExtensionError.invalidReturnValue("Empty image data for page \(index + 1).", logs: [])
            }

            let ext = sanitizedExtension(from: page.url)
            let filename = String(format: "page_%03d.%@", index, ext)
            let fileURL = chapterDir.appendingPathComponent(filename)
            try data.write(to: fileURL, options: .atomic)
            savedFilenames.append(filename)
            totalBytes += Int64(data.count)

            activeDownloads[chapterKey] = ChapterDownloadProgress(
                chapterId: chapterKey,
                completedPages: index + 1,
                totalPages: pages.count
            )
        }

        let record = DownloadedChapterRecord(
            id: folderName,
            folderName: folderName,
            mediaItemId: item.id,
            anilistId: item.anilistId,
            mangaTitle: item.title,
            coverURL: item.coverURL,
            mangaSubTypeRaw: item.mangaSubType.rawValue,
            suwayomiMangaId: -1,
            suwayomiChapterId: chapterKey,
            chapterNumber: chapter.number,
            chapterName: chapter.name,
            pageFilenames: savedFilenames,
            totalBytes: totalBytes,
            downloadedAt: Date(),
            isRead: false,
            needsAniListSync: false,
            needsSuwayomiSync: false
        )

        downloadedChapters.removeAll { $0.suwayomiChapterId == chapterKey || $0.folderName == folderName }
        downloadedChapters.insert(record, at: 0)
        saveManifest()
        return record
    }

    func deleteChapter(recordId: String) {
        guard let idx = downloadedChapters.firstIndex(where: { $0.id == recordId }) else { return }
        let rec = downloadedChapters.remove(at: idx)
        let folderURL = rootDirectory.appendingPathComponent(rec.folderName, isDirectory: true)
        try? fileManager.removeItem(at: folderURL)
        saveManifest()
    }

    func deleteAllForManga(mediaItemId: String) {
        let matching = downloadedChapters.filter { $0.mediaItemId == mediaItemId }
        for rec in matching {
            let folderURL = rootDirectory.appendingPathComponent(rec.folderName, isDirectory: true)
            try? fileManager.removeItem(at: folderURL)
        }
        downloadedChapters.removeAll { $0.mediaItemId == mediaItemId }
        saveManifest()
    }

    func deleteAllDownloads() {
        for rec in downloadedChapters {
            let folderURL = rootDirectory.appendingPathComponent(rec.folderName, isDirectory: true)
            try? fileManager.removeItem(at: folderURL)
        }
        downloadedChapters.removeAll()
        saveManifest()
    }

    func markLocalRead(suwayomiChapterId: Int) {
        if let idx = downloadedChapters.firstIndex(where: { $0.suwayomiChapterId == suwayomiChapterId }) {
            downloadedChapters[idx].isRead = true
            saveManifest()
        }
    }

    func queueOfflineSync(
        mediaItemId: String,
        anilistId: Int?,
        mangaTitle: String,
        chapterNumber: Int,
        suwayomiChapterId: Int?,
        needsAniListSync: Bool,
        needsSuwayomiSync: Bool
    ) {
        guard needsAniListSync || needsSuwayomiSync else { return }

        if let suwayomiChapterId,
           let recIdx = downloadedChapters.firstIndex(where: { $0.suwayomiChapterId == suwayomiChapterId }) {
            if needsAniListSync { downloadedChapters[recIdx].needsAniListSync = true }
            if needsSuwayomiSync { downloadedChapters[recIdx].needsSuwayomiSync = true }
        }

        let syncId = suwayomiChapterId.map { "sw-\($0)" } ?? "\(mediaItemId)-ch-\(chapterNumber)"
        if let existingIdx = pendingSyncs.firstIndex(where: { $0.id == syncId }) {
            pendingSyncs[existingIdx].chapterNumber = max(pendingSyncs[existingIdx].chapterNumber, chapterNumber)
            pendingSyncs[existingIdx].needsAniListSync = pendingSyncs[existingIdx].needsAniListSync || needsAniListSync
            pendingSyncs[existingIdx].needsSuwayomiSync = pendingSyncs[existingIdx].needsSuwayomiSync || needsSuwayomiSync
        } else {
            let entry = PendingOfflineSync(
                id: syncId,
                mediaItemId: mediaItemId,
                anilistId: anilistId,
                mangaTitle: mangaTitle,
                chapterNumber: chapterNumber,
                suwayomiChapterId: suwayomiChapterId,
                needsAniListSync: needsAniListSync,
                needsSuwayomiSync: needsSuwayomiSync,
                createdAt: Date()
            )
            pendingSyncs.append(entry)
        }
        saveManifest()
    }

    func markSyncCompleted(syncId: String, syncedAniList: Bool, syncedSuwayomi: Bool) {
        guard let idx = pendingSyncs.firstIndex(where: { $0.id == syncId }) else { return }
        if syncedAniList {
            pendingSyncs[idx].needsAniListSync = false
        }
        if syncedSuwayomi {
            pendingSyncs[idx].needsSuwayomiSync = false
        }

        if let swChId = pendingSyncs[idx].suwayomiChapterId,
           let recIdx = downloadedChapters.firstIndex(where: { $0.suwayomiChapterId == swChId }) {
            if syncedAniList { downloadedChapters[recIdx].needsAniListSync = false }
            if syncedSuwayomi { downloadedChapters[recIdx].needsSuwayomiSync = false }
        }

        if !pendingSyncs[idx].needsAniListSync && !pendingSyncs[idx].needsSuwayomiSync {
            pendingSyncs.remove(at: idx)
        }
        saveManifest()
    }

    // MARK: - Persistence & Backup Exclusion
    private func ensureDirectoryExcludedFromBackup(_ url: URL) {
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private func sanitizedExtension(from urlString: String) -> String {
        guard let url = URL(string: urlString) else { return "img" }
        let ext = url.pathExtension.lowercased()
        let allowed = ["jpg", "jpeg", "png", "webp", "gif", "avif"]
        return allowed.contains(ext) ? ext : "img"
    }

    private func loadManifest() {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode(OfflineChaptersManifest.self, from: data) else {
            return
        }
        downloadedChapters = decoded.chapters
        pendingSyncs = decoded.pendingSyncs
    }

    private func saveManifest() {
        ensureDirectoryExcludedFromBackup(rootDirectory)
        let manifest = OfflineChaptersManifest(
            chapters: downloadedChapters,
            pendingSyncs: pendingSyncs
        )
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }
}
