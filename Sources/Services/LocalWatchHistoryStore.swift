import Foundation
import SwiftUI

struct LocalEpisodeProgress: Codable, Hashable, Sendable {
    var positionSeconds: Double
    var durationSeconds: Double
    var isCompleted: Bool
    var updatedAt: Date

    var progressFraction: Double {
        if isCompleted { return 1.0 }
        guard durationSeconds > 0 else { return positionSeconds > 5 ? 0.15 : 0.0 }
        return min(max(positionSeconds / durationSeconds, 0.0), 1.0)
    }

    var hasResumableOffset: Bool {
        guard !isCompleted, positionSeconds > 5 else { return false }
        if durationSeconds > 0 {
            return positionSeconds < (durationSeconds * 0.90)
        }
        return true
    }
}

struct LocalAnimeWatchRecord: Codable, Hashable, Sendable, Identifiable {
    var id: Int { anilistId }
    var anilistId: Int
    var malId: Int?
    var title: String
    var coverImageURL: String?
    var bannerImageURL: String?
    var accentHex: String?
    var totalEpisodes: Int?

    var lastEpisodeNumber: Int
    var lastEpisodeTitle: String?
    var lastPositionSeconds: Double
    var durationSeconds: Double
    var lastWatchedAt: Date

    var preferredAudio: String // "sub" or "dub"
    var preferredProvider: String?
    var episodes: [Int: LocalEpisodeProgress]

    var prefersDub: Bool {
        preferredAudio.lowercased() == "dub"
    }

    var lastEpisodeIsCompleted: Bool {
        episodes[lastEpisodeNumber]?.isCompleted ?? false
    }

    var hasResumableLastEpisode: Bool {
        if let ep = episodes[lastEpisodeNumber] {
            return ep.hasResumableOffset
        }
        guard !lastEpisodeIsCompleted, lastPositionSeconds > 5 else { return false }
        if durationSeconds > 0 {
            return lastPositionSeconds < (durationSeconds * 0.90)
        }
        return true
    }

    var nextTargetEpisodeNumber: Int {
        if lastEpisodeIsCompleted {
            if let total = totalEpisodes, total > 0, lastEpisodeNumber >= total {
                return lastEpisodeNumber
            }
            return lastEpisodeNumber + 1
        }
        return max(1, lastEpisodeNumber)
    }

    var isFullyFinishedSeries: Bool {
        guard lastEpisodeIsCompleted, let total = totalEpisodes, total > 0 else {
            return false
        }
        return lastEpisodeNumber >= total
    }

    func resumablePosition(for episodeNumber: Int) -> Double? {
        if let ep = episodes[episodeNumber], ep.hasResumableOffset {
            return ep.positionSeconds
        }
        if episodeNumber == lastEpisodeNumber && hasResumableLastEpisode {
            return lastPositionSeconds
        }
        return nil
    }

    var formattedResumeLabel: String {
        if hasResumableLastEpisode {
            let pos = Self.formatTimestamp(lastPositionSeconds)
            if durationSeconds > 0 {
                return "Ep. \(lastEpisodeNumber) • \(pos) / \(Self.formatTimestamp(durationSeconds))"
            }
            return "Ep. \(lastEpisodeNumber) • \(pos)"
        }
        if lastEpisodeIsCompleted {
            if isFullyFinishedSeries {
                return "Ep. \(lastEpisodeNumber) • Completed"
            }
            return "Ep. \(nextTargetEpisodeNumber) • Up Next"
        }
        if durationSeconds > 0 && lastPositionSeconds > 0 {
            return "Ep. \(lastEpisodeNumber) • \(Self.formatTimestamp(lastPositionSeconds)) / \(Self.formatTimestamp(durationSeconds))"
        }
        return "Ep. \(lastEpisodeNumber) • Started"
    }

    var primaryCTALabel: String {
        if hasResumableLastEpisode {
            return "Resume Ep. \(lastEpisodeNumber) • \(Self.formatTimestamp(lastPositionSeconds))"
        }
        return "Watch Ep. \(nextTargetEpisodeNumber)"
    }

    var activeProgressFraction: Double {
        if hasResumableLastEpisode, durationSeconds > 0 {
            return min(max(lastPositionSeconds / durationSeconds, 0.04), 1.0)
        }
        if let ep = episodes[lastEpisodeNumber] {
            return max(ep.progressFraction, 0.05)
        }
        if let total = totalEpisodes, total > 0 {
            return min(max(Double(lastEpisodeNumber) / Double(total), 0.05), 1.0)
        }
        return 0.15
    }

    static func formatTimestamp(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    func toFallbackMediaItem() -> MediaItem {
        let completedCount = episodes.values.filter(\.isCompleted).count
        let inferredProgress = lastEpisodeIsCompleted ? lastEpisodeNumber : max(0, max(completedCount, lastEpisodeNumber - 1))
        return MediaItem(
            id: "anilist-\(anilistId)",
            source: .anilist,
            category: .anime,
            anilistId: anilistId,
            traktId: nil,
            tmdbId: nil,
            title: title,
            subtitle: "ANIME",
            synopsis: "",
            coverURL: coverImageURL,
            bannerURL: bannerImageURL ?? coverImageURL,
            accentHex: accentHex,
            status: nil,
            progress: inferredProgress,
            totalCount: totalEpisodes,
            currentSeason: nil,
            currentEpisodeInSeason: nil,
            score: 0,
            averageScore: nil,
            year: nil,
            format: "TV",
            countryOfOrigin: "JP",
            genres: [],
            updatedAt: lastWatchedAt,
            nextAiringEpisode: nil,
            nextAiringAt: nil,
            relations: [],
            malId: malId
        )
    }
}

private struct WatchHistoryDiskPayload: Codable, Sendable {
    var version: Int = 1
    var records: [LocalAnimeWatchRecord]
}

private actor WatchHistoryDiskWriter {
    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func write(records: [LocalAnimeWatchRecord]) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = WatchHistoryDiskPayload(version: 1, records: records)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

@MainActor
final class LocalWatchHistoryStore: ObservableObject {
    @Published private(set) var recordsByAniListId: [Int: LocalAnimeWatchRecord] = [:]

    private let fileURL: URL
    private let diskWriter: WatchHistoryDiskWriter

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let url = appSupport.appendingPathComponent("KomaWatchHistory.json")
        self.fileURL = url
        self.diskWriter = WatchHistoryDiskWriter(fileURL: url)
        loadFromDiskSynchronouslyOnBoot()
    }

    var sortedRecords: [LocalAnimeWatchRecord] {
        recordsByAniListId.values.sorted { $0.lastWatchedAt > $1.lastWatchedAt }
    }

    var trackedCount: Int {
        recordsByAniListId.count
    }

    func record(for anilistId: Int?) -> LocalAnimeWatchRecord? {
        guard let anilistId else { return nil }
        return recordsByAniListId[anilistId]
    }

    func episodeProgress(anilistId: Int?, episodeNumber: Int) -> LocalEpisodeProgress? {
        guard let anilistId else { return nil }
        return recordsByAniListId[anilistId]?.episodes[episodeNumber]
    }

    func recordEpisodeStart(
        item: MediaItem,
        episodeNumber: Int,
        episodeTitle: String?,
        isDub: Bool,
        provider: String
    ) {
        guard let anilistId = item.anilistId, episodeNumber > 0 else { return }
        let now = Date()
        var rec = recordsByAniListId[anilistId] ?? makeBaseRecord(
            from: item,
            anilistId: anilistId,
            episodeNumber: episodeNumber,
            episodeTitle: episodeTitle,
            isDub: isDub,
            provider: provider,
            now: now
        )

        refreshMetadata(&rec, from: item, isDub: isDub, provider: provider)
        let existingEp = rec.episodes[episodeNumber]
        let preservedPos = (existingEp?.isCompleted == true) ? 0 : (existingEp?.positionSeconds ?? 0)
        let preservedDur = existingEp?.durationSeconds ?? 0

        rec.lastEpisodeNumber = episodeNumber
        if let episodeTitle, !episodeTitle.isEmpty {
            rec.lastEpisodeTitle = episodeTitle
        }
        rec.lastPositionSeconds = preservedPos
        rec.durationSeconds = preservedDur
        rec.lastWatchedAt = now

        if existingEp == nil {
            rec.episodes[episodeNumber] = LocalEpisodeProgress(
                positionSeconds: 0,
                durationSeconds: 0,
                isCompleted: false,
                updatedAt: now
            )
        }

        recordsByAniListId[anilistId] = rec
        persistInBackground()
    }

    func updatePlaybackPosition(
        item: MediaItem,
        episodeNumber: Int,
        episodeTitle: String?,
        positionSeconds: Double,
        durationSeconds: Double,
        isDub: Bool,
        provider: String
    ) {
        guard let anilistId = item.anilistId,
              episodeNumber > 0,
              positionSeconds.isFinite,
              positionSeconds >= 0 else { return }

        let safeDuration = (durationSeconds.isFinite && durationSeconds > 0) ? durationSeconds : 0
        let now = Date()

        var rec = recordsByAniListId[anilistId] ?? makeBaseRecord(
            from: item,
            anilistId: anilistId,
            episodeNumber: episodeNumber,
            episodeTitle: episodeTitle,
            isDub: isDub,
            provider: provider,
            now: now
        )

        refreshMetadata(&rec, from: item, isDub: isDub, provider: provider)

        let wasCompleted = rec.episodes[episodeNumber]?.isCompleted ?? false
        if wasCompleted && safeDuration > 0 && positionSeconds >= safeDuration * 0.85 {
            // Already marked completed; keep clean 0 offset
            return
        }

        rec.lastEpisodeNumber = episodeNumber
        if let episodeTitle, !episodeTitle.isEmpty {
            rec.lastEpisodeTitle = episodeTitle
        }
        rec.lastPositionSeconds = positionSeconds
        if safeDuration > 0 {
            rec.durationSeconds = safeDuration
        }
        rec.lastWatchedAt = now

        rec.episodes[episodeNumber] = LocalEpisodeProgress(
            positionSeconds: positionSeconds,
            durationSeconds: safeDuration > 0 ? safeDuration : (rec.episodes[episodeNumber]?.durationSeconds ?? 0),
            isCompleted: false,
            updatedAt: now
        )

        recordsByAniListId[anilistId] = rec
        persistInBackground()
    }

    func markEpisodeCompleted(
        item: MediaItem,
        episodeNumber: Int,
        episodeTitle: String?,
        durationSeconds: Double,
        isDub: Bool,
        provider: String
    ) {
        guard let anilistId = item.anilistId, episodeNumber > 0 else { return }
        let safeDuration = (durationSeconds.isFinite && durationSeconds > 0) ? durationSeconds : 0
        let now = Date()

        var rec = recordsByAniListId[anilistId] ?? makeBaseRecord(
            from: item,
            anilistId: anilistId,
            episodeNumber: episodeNumber,
            episodeTitle: episodeTitle,
            isDub: isDub,
            provider: provider,
            now: now
        )

        refreshMetadata(&rec, from: item, isDub: isDub, provider: provider)
        rec.lastEpisodeNumber = episodeNumber
        if let episodeTitle, !episodeTitle.isEmpty {
            rec.lastEpisodeTitle = episodeTitle
        }
        // Clear partial resume offset so rewatches start cleanly at 0:00
        rec.lastPositionSeconds = 0
        if safeDuration > 0 {
            rec.durationSeconds = safeDuration
        }
        rec.lastWatchedAt = now

        rec.episodes[episodeNumber] = LocalEpisodeProgress(
            positionSeconds: 0,
            durationSeconds: safeDuration > 0 ? safeDuration : (rec.episodes[episodeNumber]?.durationSeconds ?? 0),
            isCompleted: true,
            updatedAt: now
        )

        recordsByAniListId[anilistId] = rec
        persistInBackground()
    }

    func setPreferredAudio(item: MediaItem, isDub: Bool, provider: String?) {
        guard let anilistId = item.anilistId else { return }
        let audio = isDub ? "dub" : "sub"
        let now = Date()
        if var rec = recordsByAniListId[anilistId] {
            rec.preferredAudio = audio
            if let provider, !provider.isEmpty {
                rec.preferredProvider = provider
            }
            recordsByAniListId[anilistId] = rec
        } else {
            let ep = max(1, item.progress)
            let rec = makeBaseRecord(
                from: item,
                anilistId: anilistId,
                episodeNumber: ep,
                episodeTitle: nil,
                isDub: isDub,
                provider: provider ?? "",
                now: now
            )
            recordsByAniListId[anilistId] = rec
        }
        persistInBackground()
    }

    func resetTimestamp(anilistId: Int, episodeNumber: Int? = nil) {
        guard var rec = recordsByAniListId[anilistId] else { return }
        let targetEp = episodeNumber ?? rec.lastEpisodeNumber
        if var ep = rec.episodes[targetEp] {
            ep.positionSeconds = 0
            ep.updatedAt = Date()
            rec.episodes[targetEp] = ep
        }
        if rec.lastEpisodeNumber == targetEp {
            rec.lastPositionSeconds = 0
        }
        recordsByAniListId[anilistId] = rec
        persistInBackground()
    }

    func removeRecord(anilistId: Int) {
        recordsByAniListId.removeValue(forKey: anilistId)
        persistInBackground()
    }

    func clearAll() {
        recordsByAniListId.removeAll()
        persistInBackground()
    }

    func allRecordsSnapshot() -> [Int: LocalAnimeWatchRecord] {
        recordsByAniListId
    }

    @discardableResult
    func mergeRemoteRecords(_ remote: [Int: LocalAnimeWatchRecord]) -> Bool {
        var didChange = false

        for (anilistId, remoteRec) in remote {
            guard var localRec = recordsByAniListId[anilistId] else {
                recordsByAniListId[anilistId] = remoteRec
                didChange = true
                continue
            }

            // Merge per-episode progress using last-write-wins by updatedAt
            var mergedEpisodes = localRec.episodes
            var episodesChanged = false
            for (epNum, remoteEp) in remoteRec.episodes {
                if let localEp = mergedEpisodes[epNum] {
                    if remoteEp.updatedAt > localEp.updatedAt {
                        mergedEpisodes[epNum] = remoteEp
                        episodesChanged = true
                    }
                } else {
                    mergedEpisodes[epNum] = remoteEp
                    episodesChanged = true
                }
            }

            if remoteRec.lastWatchedAt > localRec.lastWatchedAt {
                localRec = remoteRec
                localRec.episodes = mergedEpisodes
                recordsByAniListId[anilistId] = localRec
                didChange = true
            } else if episodesChanged {
                localRec.episodes = mergedEpisodes
                recordsByAniListId[anilistId] = localRec
                didChange = true
            }
        }

        if didChange {
            persistInBackground()
        }
        return didChange
    }

    // MARK: - Private Helpers
    private func makeBaseRecord(
        from item: MediaItem,
        anilistId: Int,
        episodeNumber: Int,
        episodeTitle: String?,
        isDub: Bool,
        provider: String,
        now: Date
    ) -> LocalAnimeWatchRecord {
        LocalAnimeWatchRecord(
            anilistId: anilistId,
            malId: item.malId,
            title: item.title,
            coverImageURL: item.coverURL,
            bannerImageURL: item.bannerURL,
            accentHex: item.accentHex,
            totalEpisodes: item.totalCount,
            lastEpisodeNumber: episodeNumber,
            lastEpisodeTitle: episodeTitle,
            lastPositionSeconds: 0,
            durationSeconds: 0,
            lastWatchedAt: now,
            preferredAudio: isDub ? "dub" : "sub",
            preferredProvider: provider.isEmpty ? nil : provider,
            episodes: [:]
        )
    }

    private func refreshMetadata(
        _ rec: inout LocalAnimeWatchRecord,
        from item: MediaItem,
        isDub: Bool,
        provider: String
    ) {
        if !item.title.isEmpty { rec.title = item.title }
        if let cover = item.coverURL { rec.coverImageURL = cover }
        if let banner = item.bannerURL { rec.bannerImageURL = banner }
        if let accent = item.accentHex { rec.accentHex = accent }
        if let total = item.totalCount, total > 0 { rec.totalEpisodes = total }
        if let malId = item.malId { rec.malId = malId }
        rec.preferredAudio = isDub ? "dub" : "sub"
        if !provider.isEmpty {
            rec.preferredProvider = provider
        }
    }

    private func loadFromDiskSynchronouslyOnBoot() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(WatchHistoryDiskPayload.self, from: data) {
            var dict: [Int: LocalAnimeWatchRecord] = [:]
            for r in decoded.records {
                dict[r.anilistId] = r
            }
            recordsByAniListId = dict
        }
    }

    private func persistInBackground() {
        let snapshot = Array(recordsByAniListId.values)
        let writer = diskWriter
        Task.detached(priority: .utility) {
            await writer.write(records: snapshot)
        }
    }
}
