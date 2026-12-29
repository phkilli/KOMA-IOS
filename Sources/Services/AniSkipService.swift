import Foundation
import SwiftUI

struct AniSkipInterval: Codable, Hashable, Sendable, Identifiable {
    var id: String { "\(skipType)-\(Int(startTime.rounded()))-\(Int(endTime.rounded()))" }
    let skipType: String
    let startTime: Double
    let endTime: Double

    var normalizedType: String {
        skipType.lowercased()
    }

    var label: String {
        switch normalizedType {
        case "op", "mixed-op": return "Skip Opening"
        case "ed", "mixed-ed": return "Skip Ending"
        case "recap": return "Skip Recap"
        default: return "Skip"
        }
    }

    var chapterName: String {
        switch normalizedType {
        case "op", "mixed-op": return "Opening"
        case "ed", "mixed-ed": return "Ending"
        case "recap": return "Recap"
        default: return "Segment"
        }
    }

    var skippedToast: String {
        switch normalizedType {
        case "op", "mixed-op": return "Skipped Opening"
        case "ed", "mixed-ed": return "Skipped Ending"
        case "recap": return "Skipped Recap"
        default: return "Skipped"
        }
    }

    var segmentColor: Color {
        switch normalizedType {
        case "op", "mixed-op": return .cyan
        case "ed", "mixed-ed": return .purple
        case "recap": return .orange
        default: return .cyan
        }
    }

    func progress(at currentTime: Double) -> Double {
        let span = max(endTime - startTime, 0.1)
        return min(max((currentTime - startTime) / span, 0.0), 1.0)
    }
}

actor AniSkipCacheStore {
    static let shared = AniSkipCacheStore()

    private struct CachePayload: Codable {
        var malIdByAniListId: [String: Int] = [:]
        var skipIntervalsByKey: [String: [AniSkipInterval]] = [:]
    }

    private var payload: CachePayload
    private var negativeCacheKeys: Set<String> = []
    private let cacheURL: URL
    private var didLoad = false

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.cacheURL = caches.appendingPathComponent("KomaAniSkipCache.json")
        self.payload = CachePayload()
    }

    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode(CachePayload.self, from: data) else {
            return
        }
        payload = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: cacheURL, options: [.atomic])
    }

    func malId(forAniListId anilistId: Int) -> Int? {
        loadIfNeeded()
        return payload.malIdByAniListId[String(anilistId)]
    }

    func storeMalId(_ malId: Int, forAniListId anilistId: Int) {
        loadIfNeeded()
        payload.malIdByAniListId[String(anilistId)] = malId
        save()
    }

    func intervals(forKey key: String) -> [AniSkipInterval]? {
        loadIfNeeded()
        return payload.skipIntervalsByKey[key]
    }

    func isKnownMissing(forKey key: String) -> Bool {
        negativeCacheKeys.contains(key)
    }

    func markMissing(forKey key: String) {
        negativeCacheKeys.insert(key)
    }

    func storeIntervals(_ intervals: [AniSkipInterval], forKey key: String) {
        loadIfNeeded()
        negativeCacheKeys.remove(key)
        guard !intervals.isEmpty else { return }
        payload.skipIntervalsByKey[key] = intervals
        save()
    }
}

enum AniSkipService {
    static func fetchSkipTimes(
        malId: Int?,
        anilistId: Int? = nil,
        episodeNumber: Int,
        episodeLength: Double = 0
    ) async -> [AniSkipInterval] {
        guard episodeNumber > 0 else { return [] }

        var resolvedMalId = (malId ?? 0) > 0 ? malId : nil
        if resolvedMalId == nil, let anilistId, anilistId > 0 {
            resolvedMalId = await resolveMalId(fromAniListId: anilistId)
        }
        guard let finalMalId = resolvedMalId, finalMalId > 0 else {
            return []
        }

        let lengthParam = Int(max(0, episodeLength.rounded()))
        let cacheKey = "\(finalMalId)-ep\(episodeNumber)"
        if let cached = await AniSkipCacheStore.shared.intervals(forKey: cacheKey), !cached.isEmpty {
            return cached
        }

        let negativeKey = "\(cacheKey)-len\(lengthParam > 0 ? 1 : 0)"
        if await AniSkipCacheStore.shared.isKnownMissing(forKey: negativeKey) {
            return []
        }

        var components = URLComponents(string: "https://api.aniskip.com/v2/skip-times/\(finalMalId)/\(episodeNumber)")
        components?.queryItems = [
            URLQueryItem(name: "types[]", value: "op"),
            URLQueryItem(name: "types[]", value: "ed"),
            URLQueryItem(name: "types[]", value: "recap"),
            URLQueryItem(name: "types[]", value: "mixed-op"),
            URLQueryItem(name: "types[]", value: "mixed-ed"),
            URLQueryItem(name: "episodeLength", value: "\(lengthParam)")
        ]
        guard let url = components?.url else {
            return []
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return []
        }

        if http.statusCode == 404 {
            await AniSkipCacheStore.shared.markMissing(forKey: negativeKey)
            return []
        }

        guard (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(AniSkipResponse.self, from: data),
              decoded.found == true else {
            return []
        }

        let intervals: [AniSkipInterval] = (decoded.results ?? []).compactMap { item in
            guard let interval = item.interval,
                  interval.endTime > interval.startTime else { return nil }
            return AniSkipInterval(
                skipType: item.skipType ?? "op",
                startTime: interval.startTime,
                endTime: interval.endTime
            )
        }
        .sorted { $0.startTime < $1.startTime }

        if !intervals.isEmpty {
            await AniSkipCacheStore.shared.storeIntervals(intervals, forKey: cacheKey)
        } else {
            await AniSkipCacheStore.shared.markMissing(forKey: negativeKey)
        }
        return intervals
    }

    private static func resolveMalId(fromAniListId anilistId: Int) async -> Int? {
        if let cached = await AniSkipCacheStore.shared.malId(forAniListId: anilistId) {
            return cached
        }
        guard let url = URL(string: "https://graphql.anilist.co") else { return nil }
        let query = "query ($id: Int) { Media(id: $id, type: ANIME) { idMal } }"
        let body: [String: Any] = ["query": query, "variables": ["id": anilistId]]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = jsonData

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataDict = parsed["data"] as? [String: Any],
              let mediaDict = dataDict["Media"] as? [String: Any],
              let idMal = mediaDict["idMal"] as? Int,
              idMal > 0 else {
            return nil
        }

        await AniSkipCacheStore.shared.storeMalId(idMal, forAniListId: anilistId)
        return idMal
    }
}

private struct AniSkipResponse: Decodable {
    let found: Bool?
    let results: [AniSkipResult]?
}

private struct AniSkipResult: Decodable {
    let interval: AniSkipIntervalDTO?
    let skipType: String?
}

private struct AniSkipIntervalDTO: Decodable {
    let startTime: Double
    let endTime: Double
}
