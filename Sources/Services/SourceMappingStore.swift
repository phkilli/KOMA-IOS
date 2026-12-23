import Foundation
import SwiftUI

struct MangaSourceMapping: Codable, Hashable, Sendable {
    var key: String
    var anilistId: Int?
    var sourceId: String
    var sourceName: String
    var suwayomiMangaId: Int
    var mangaTitle: String
    var lastChapterId: Int?
    var lastChapterNumber: Double?
    var lastPageIndex: Int
    var lastScrollOffset: Double
    var updatedAt: Date
}

struct AnimeSourceMapping: Codable, Hashable, Sendable {
    var key: String
    var anilistId: Int?
    var providerId: String
    var providerName: String
    var remoteAnimeId: String?
    var preferDub: Bool
    var lastEpisodeNumber: Int?
    var lastPositionSeconds: Double
    var updatedAt: Date
}

struct SourceMappingsSnapshot: Codable, Hashable, Sendable {
    var manga: [String: MangaSourceMapping]
    var anime: [String: AnimeSourceMapping]
}

private struct SourceMappingsDiskPayload: Codable, Sendable {
    var version: Int = 1
    var manga: [String: MangaSourceMapping]
    var anime: [String: AnimeSourceMapping]
}

private actor SourceMappingsDiskWriter {
    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func write(payload: SourceMappingsDiskPayload) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

@MainActor
final class SourceMappingStore: ObservableObject {
    @Published private(set) var mangaMappings: [String: MangaSourceMapping] = [:]
    @Published private(set) var animeMappings: [String: AnimeSourceMapping] = [:]

    @Published var prioritySuwayomiSourceIds: [String] {
        didSet { UserDefaults.standard.set(prioritySuwayomiSourceIds, forKey: Self.prioritySuwayomiKey) }
    }
    @Published var excludedSuwayomiSourceIds: Set<String> {
        didSet { UserDefaults.standard.set(Array(excludedSuwayomiSourceIds).sorted(), forKey: Self.excludedSuwayomiKey) }
    }
    @Published var prioritySeanimeProviderIds: [String] {
        didSet { UserDefaults.standard.set(prioritySeanimeProviderIds, forKey: Self.prioritySeanimeKey) }
    }
    @Published var excludedSeanimeProviderIds: Set<String> {
        didSet { UserDefaults.standard.set(Array(excludedSeanimeProviderIds).sorted(), forKey: Self.excludedSeanimeKey) }
    }

    private static let prioritySuwayomiKey = "koma_priority_suwayomi_sources_v1"
    private static let excludedSuwayomiKey = "koma_excluded_suwayomi_sources_v1"
    private static let prioritySeanimeKey = "koma_priority_seanime_providers_v1"
    private static let excludedSeanimeKey = "koma_excluded_seanime_providers_v1"

    private let fileURL: URL
    private let diskWriter: SourceMappingsDiskWriter

    init() {
        self.prioritySuwayomiSourceIds = UserDefaults.standard.stringArray(forKey: Self.prioritySuwayomiKey) ?? []
        self.excludedSuwayomiSourceIds = Set(UserDefaults.standard.stringArray(forKey: Self.excludedSuwayomiKey) ?? [])
        self.prioritySeanimeProviderIds = UserDefaults.standard.stringArray(forKey: Self.prioritySeanimeKey) ?? []
        self.excludedSeanimeProviderIds = Set(UserDefaults.standard.stringArray(forKey: Self.excludedSeanimeKey) ?? [])

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let url = appSupport.appendingPathComponent("KomaSourceMappings.json")
        self.fileURL = url
        self.diskWriter = SourceMappingsDiskWriter(fileURL: url)
        loadFromDiskSynchronouslyOnBoot()
    }

    static func key(for item: MediaItem) -> String {
        if let alId = item.anilistId {
            return "al-\(alId)"
        }
        if let tmdbId = item.tmdbId {
            return "tmdb-\(tmdbId)"
        }
        return "item-\(item.id)"
    }

    func mangaMapping(for item: MediaItem) -> MangaSourceMapping? {
        mangaMappings[Self.key(for: item)]
    }

    func animeMapping(for item: MediaItem) -> AnimeSourceMapping? {
        animeMappings[Self.key(for: item)]
    }

    func pinMangaSource(
        for item: MediaItem,
        sourceId: String,
        sourceName: String,
        suwayomiMangaId: Int,
        mangaTitle: String
    ) {
        let k = Self.key(for: item)
        let existing = mangaMappings[k]
        mangaMappings[k] = MangaSourceMapping(
            key: k,
            anilistId: item.anilistId,
            sourceId: sourceId,
            sourceName: sourceName,
            suwayomiMangaId: suwayomiMangaId,
            mangaTitle: mangaTitle,
            lastChapterId: existing?.lastChapterId,
            lastChapterNumber: existing?.lastChapterNumber,
            lastPageIndex: existing?.lastPageIndex ?? 0,
            lastScrollOffset: existing?.lastScrollOffset ?? 0,
            updatedAt: Date()
        )
        persistInBackground()
    }

    func updateMangaReadingProgress(
        for item: MediaItem,
        chapterId: Int,
        chapterNumber: Double,
        pageIndex: Int,
        scrollOffset: Double = 0
    ) {
        let k = Self.key(for: item)
        guard var existing = mangaMappings[k] else { return }
        existing.lastChapterId = chapterId
        existing.lastChapterNumber = chapterNumber
        existing.lastPageIndex = max(0, pageIndex)
        existing.lastScrollOffset = scrollOffset
        existing.updatedAt = Date()
        mangaMappings[k] = existing
        persistInBackground()
    }

    func pinAnimeSource(
        for item: MediaItem,
        providerId: String,
        providerName: String,
        preferDub: Bool,
        remoteAnimeId: String? = nil
    ) {
        let k = Self.key(for: item)
        let existing = animeMappings[k]
        animeMappings[k] = AnimeSourceMapping(
            key: k,
            anilistId: item.anilistId,
            providerId: providerId,
            providerName: providerName,
            remoteAnimeId: remoteAnimeId ?? existing?.remoteAnimeId,
            preferDub: preferDub,
            lastEpisodeNumber: existing?.lastEpisodeNumber,
            lastPositionSeconds: existing?.lastPositionSeconds ?? 0,
            updatedAt: Date()
        )
        persistInBackground()
    }

    func updateAnimePlaybackProgress(
        for item: MediaItem,
        episodeNumber: Int,
        positionSeconds: Double
    ) {
        let k = Self.key(for: item)
        guard var existing = animeMappings[k] else { return }
        existing.lastEpisodeNumber = episodeNumber
        existing.lastPositionSeconds = max(0, positionSeconds)
        existing.updatedAt = Date()
        animeMappings[k] = existing
        persistInBackground()
    }

    // MARK: - Priority & Excluded Sources
    func isPrioritySuwayomi(_ id: String) -> Bool {
        prioritySuwayomiSourceIds.contains(id)
    }

    func togglePrioritySuwayomi(_ id: String) {
        if let idx = prioritySuwayomiSourceIds.firstIndex(of: id) {
            prioritySuwayomiSourceIds.remove(at: idx)
        } else {
            prioritySuwayomiSourceIds.append(id)
            excludedSuwayomiSourceIds.remove(id)
        }
    }

    func isExcludedSuwayomi(_ id: String) -> Bool {
        excludedSuwayomiSourceIds.contains(id)
    }

    func toggleExcludedSuwayomi(_ id: String) {
        if excludedSuwayomiSourceIds.contains(id) {
            excludedSuwayomiSourceIds.remove(id)
        } else {
            excludedSuwayomiSourceIds.insert(id)
            prioritySuwayomiSourceIds.removeAll { $0 == id }
        }
    }

    func isPrioritySeanime(_ id: String) -> Bool {
        prioritySeanimeProviderIds.contains(id)
    }

    func togglePrioritySeanime(_ id: String) {
        if let idx = prioritySeanimeProviderIds.firstIndex(of: id) {
            prioritySeanimeProviderIds.remove(at: idx)
        } else {
            prioritySeanimeProviderIds.append(id)
            excludedSeanimeProviderIds.remove(id)
        }
    }

    func isExcludedSeanime(_ id: String) -> Bool {
        excludedSeanimeProviderIds.contains(id)
    }

    func toggleExcludedSeanime(_ id: String) {
        if excludedSeanimeProviderIds.contains(id) {
            excludedSeanimeProviderIds.remove(id)
        } else {
            excludedSeanimeProviderIds.insert(id)
            prioritySeanimeProviderIds.removeAll { $0 == id }
        }
    }

    // MARK: - Gist Sync Merge
    func snapshot() -> SourceMappingsSnapshot {
        SourceMappingsSnapshot(manga: mangaMappings, anime: animeMappings)
    }

    @discardableResult
    func mergeRemote(_ remote: SourceMappingsSnapshot) -> Bool {
        var changed = false

        for (k, rMap) in remote.manga {
            if let lMap = mangaMappings[k] {
                if rMap.updatedAt > lMap.updatedAt {
                    mangaMappings[k] = rMap
                    changed = true
                }
            } else {
                mangaMappings[k] = rMap
                changed = true
            }
        }

        for (k, rMap) in remote.anime {
            if let lMap = animeMappings[k] {
                if rMap.updatedAt > lMap.updatedAt {
                    animeMappings[k] = rMap
                    changed = true
                }
            } else {
                animeMappings[k] = rMap
                changed = true
            }
        }

        if changed {
            persistInBackground()
        }
        return changed
    }

    // MARK: - Disk Persistence
    private func loadFromDiskSynchronouslyOnBoot() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(SourceMappingsDiskPayload.self, from: data) {
            self.mangaMappings = decoded.manga
            self.animeMappings = decoded.anime
        }
    }

    private func persistInBackground() {
        let payload = SourceMappingsDiskPayload(
            version: 1,
            manga: mangaMappings,
            anime: animeMappings
        )
        let writer = diskWriter
        Task.detached(priority: .utility) {
            await writer.write(payload: payload)
        }
    }
}
